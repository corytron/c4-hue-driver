-- The Lua side of the keypad Monte Carlo (#641, docs/keypad-latency-design.md
-- §6): one case of tests/fixtures/gpu/keypad.lua (or of a hand-worked file)
-- replayed against the real Hue Light driver and the real bridge command
-- queues, on one virtual clock, with Director's per-host FIFO emulated.
--
--   local replay = require("helpers.keypad_replay").replay
--   local out = replay(case)   -- { puts = { { t, q, rid, body }, ... }, levels = { ... } }
--
-- What runs, and how it is wired:
--   * The light: src/hue_light/driver.lua under tests/helpers/fake_c4.lua, its
--     source patched first for the stop knobs (STOP_MODE, STOP_GLIDE_MS), as a
--     dimmable white light (no colour, so no blend rides on a target) or as a
--     zone light (kind "group") of `lamps` lamps; its rates persisted before
--     late init; its hello answered with HUE_CONFIGURE and HUE_STATE at the
--     case's level; every setup timer run out before t = 0.
--   * The bridge, for a single light: what src/hue_bridge/driver.lua HUE_SET
--     and HUE_DIM do once a light is linked and not streaming, and nothing
--     else: load_groups.set_fields / dim_fields, then the light queue's set().
--     For a zone light: bridge.zone_lights:set / dim with bridge.group_hold,
--     the grouped_light queue (rate 1, burst 3) and the light queue, wired as
--     tests/spec/zone_light_roundtrip_spec.lua wires them.
--   * Director: every queue's send() goes into one FIFO for the bridge's host;
--     one transfer at a time, the k-th to start answered `service[k]` ms after
--     it starts (200, ok). A put's `t` is the moment it leaves the FIFO.
--   * The bridge's report of a PUT: `reports[k]` ms after it applies, which
--     is APPLY_FRAC (0.6, the model's "at 60 % of the service time"; a case
--     may carry `apply_frac`) of its service time after it starts. An
--     absolute PUT reports its target (on, brightness); a dimming_delta stop
--     reports the level the entry carries ({ ms, level } or { ms = , level = });
--     false, or a plain number on a stop, is no report (the light's fallback
--     then assumes its estimate). A missing entry is 50 ms for an absolute PUT
--     and none otherwise. A dimming_delta start (up/down) never reports. The
--     bridge's lamp levels follow the reports, and a zone light hears the
--     average of its lit lamps (Hue's grouped_light rule).
--   * The clock: both runtimes' c4.now_ms move together. The next thing due
--     runs first, a timer of either runtime or a scheduled item (a case event,
--     a transfer's answer, a report); at the same instant timers run before
--     scheduled items, and both kinds in the order they were armed. After
--     every step the SendToDevice messages are delivered at once (Director's
--     own latency is folded into the case's times).
--
-- The case (§6): { knobs = { debounce_ms, stop_glide_ms, stop_mode },
--   device = { kind = "light"|"zone", lamps, level, on, click_up, click_down,
--   hold_up, hold_down }, route = "proxy"|"link", events = { { t, button,
--   action } }, service = { ms, ... }, reports = { ... } }. `action` 1 press,
--   2 click, 0 release after a hold; route "proxy" sends BUTTON_ACTION on
--   5001, "link" DO_PUSH / DO_CLICK / DO_RELEASE on 200 + button.
--
-- The result:
--   puts    every PUT in the order it left the FIFO: { t (ms after the case's
--           zero), q = "light"|"group", rid = "lamp1".."lampN"|"group1",
--           body (the JSON text of commands.body's table) }
--   levels  what the proxy heard: { t, kind = "changing"|"changed", level,
--           target (changing), rate (changing) }
--   service_missing  how many PUTs found no `service` entry (40 ms used)
--
-- Each replay loads fresh driver and bridge modules (fake.load_driver drops
-- the cached ones), and puts commands.DEBOUNCE_MS back when it ends.

local fake = require("helpers.fake_c4")
local log = require("common.log")
local json = require("dkjson")

local M = {}

M.root = "."               -- the repository; the CLI sets HUE_REPO's
M.APPLY_FRAC = 0.6         -- §2: the bridge applies a PUT at 60 % of its service time
M.DEFAULT_SERVICE_MS = 40  -- a PUT beyond the case's `service` list
M.DEFAULT_REPORT_MS = 50   -- §2: an absolute PUT's report, when the case has no entry
M.SETUP_MS = 70000         -- the setup runs this long before t = 0 (the binding re-checks end at 60 s)
M.SETTLE_MS = 20000        -- the replay runs this long past the last event
M.MAX_STEPS = 500000

local T0 = 2000000         -- both clocks at t = 0
local LIGHT_ID, BRIDGE_ID = 2001, 15
local PROXY_BINDING = 5001
local LINK_COMMAND = { [1] = "DO_PUSH", [2] = "DO_CLICK", [0] = "DO_RELEASE" }

-- Resource ids. The bridge's registry and group cache take only real
-- resource ids, so a zone's lamps and groups are UUIDs inside the replay and
-- the case's names (lamp1.., group1) outside it. A single light needs no
-- registry: its rid is the case's name.
local ZONE_RID = "5e1f0000-0000-4000-8000-00000000a001"
local GROUPED_RID = "5e1f0000-0000-4000-8000-00000000b001"
local function lamp_uuid(i)
	return string.format("5e1f0000-0000-4000-8000-%012d", i)
end

local function read_file(path)
	local f = assert(io.open(path, "rb"), "cannot read " .. path)
	local text = f:read("*a")
	f:close()
	return text
end

-- Replace exactly one line `pattern` (a plain string) in `src`.
local function substitute(src, plain, replacement)
	local i, j = src:find(plain, 1, true)
	assert(i, "keypad_replay: the light driver no longer has the line: " .. plain)
	return src:sub(1, i - 1) .. replacement .. src:sub(j + 1)
end

-- §6 last paragraph: the stop knobs patch the two `local` lines of the light
-- driver before it is loaded.
local function light_source(knobs)
	local src = read_file(M.root .. "/src/hue_light/driver.lua")
	if knobs.stop_mode ~= nil then
		assert(knobs.stop_mode == "level" or knobs.stop_mode == "stop", "stop_mode is level or stop")
		src = substitute(src, 'local STOP_MODE = "level"', string.format("local STOP_MODE = %q", knobs.stop_mode))
	end
	if knobs.stop_glide_ms ~= nil then
		local glide = assert(tonumber(knobs.stop_glide_ms), "stop_glide_ms is a number")
		local line = src:match("local STOP_GLIDE_MS = %d+")
		assert(line, "keypad_replay: the light driver no longer has its STOP_GLIDE_MS line")
		src = substitute(src, line, string.format("local STOP_GLIDE_MS = %s", tostring(glide)))
	end
	return src
end

-- fake.load_driver with the light's chunk taken from `src`: it reads the
-- file through the global loadfile, which is swapped for the call only.
local function load_light(src)
	for _, d in ipairs({ "hue_light", "hue_bridge" }) do
		fake.set_driver_xml(d, read_file(M.root .. "/src/" .. d .. "/driver.xml"))
	end
	local real = loadfile
	rawset(_G, "loadfile", function(path)
		if path == "src/hue_light/driver.lua" then
			return loadstring(src, "@" .. M.root .. "/src/hue_light/driver.lua")
		end
		return real(path)
	end)
	local ok, env = pcall(fake.load_driver, "hue_light", {}, { device_id = LIGHT_ID })
	rawset(_G, "loadfile", real)
	if not ok then
		error(env, 0)
	end
	return env
end

-- The scheduler ---------------------------------------------------------------

local function t_now(S)
	return S.light.C4.now_ms - T0
end

local function set_clock(S, ms)
	S.light.C4.now_ms = ms
	S.bridge.C4.now_ms = ms
end

-- A scheduled item: fn() at case time t (ms).
local function at(S, t, fn)
	S.seq = S.seq + 1
	S.agenda[#S.agenda + 1] = { t = t, seq = S.seq, fn = fn }
end

-- The earliest active timer of one runtime (ties: the one armed first).
local function first_timer(c4)
	local first = c4.replay_from or 1
	while c4.timers[first] and not c4.timers[first].active do first = first + 1 end
	c4.replay_from = first
	local best
	for i = first, #c4.timers do
		local timer = c4.timers[i]
		if timer.active and (best == nil or timer.due < best.due) then
			best = timer
		end
	end
	return best
end

local function first_item(S)
	local best, index
	for i, item in ipairs(S.agenda) do
		if best == nil or item.t < best.t or (item.t == best.t and item.seq < best.seq) then
			best, index = item, i
		end
	end
	return best, index
end

-- Run everything due by case time `until_t`. Returns how many steps ran.
local function run_until(S, until_t)
	local steps = 0
	while true do
		local lt, bt = first_timer(S.light.C4), first_timer(S.bridge.C4)
		local timer, env = lt, S.light
		if bt and (timer == nil or bt.due < timer.due) then
			timer, env = bt, S.bridge
		end
		local item, index = first_item(S)
		local timer_t = timer and (timer.due - T0) or nil
		local run_timer = timer_t ~= nil and timer_t <= until_t and (item == nil or timer_t <= item.t)
		local run_item = not run_timer and item ~= nil and item.t <= until_t
		if not (run_timer or run_item) then
			break
		end
		steps = steps + 1
		S.steps = S.steps + 1
		assert(S.steps <= M.MAX_STEPS, "keypad_replay: too many steps (a timer re-arming itself without end?)")
		if run_timer then
			set_clock(S, math.max(S.light.C4.now_ms, timer.due))
			if timer.repeating then
				timer.due = timer.due + timer.delay
			else
				timer.active = false
			end
			fake.as(env, timer.callback, timer, 0)
		else
			table.remove(S.agenda, index)
			set_clock(S, math.max(S.light.C4.now_ms, T0 + item.t))
			item.fn()
		end
		fake.pump()
	end
	if T0 + until_t > S.light.C4.now_ms then
		set_clock(S, T0 + until_t)
	end
	return steps
end

-- Director's FIFO and the bridge's reports --------------------------------------

local function round2(n)
	return math.floor(n * 100 + 0.5) / 100
end

-- The level a zone light hears: on while any lamp is on, the average of the
-- lit lamps' levels (Hue's grouped_light rule, bridge/zone_lights.lua).
local function zone_state(S)
	local sum, lit = 0, 0
	for i = 1, S.lamps do
		local lamp = S.model[lamp_uuid(i)]
		if lamp.on then
			sum, lit = sum + lamp.brightness, lit + 1
		end
	end
	if lit == 0 then
		return { on = "false" }
	end
	return { on = "true", brightness = string.format("%.2f", round2(sum / lit)) }
end

-- HUE_STATE to the light, as the bridge's event fan-out sends it.
local function tell_light(S, fields)
	local params = { rid = S.light_rid, reason = "event" }
	for k, v in pairs(fields) do params[k] = v end
	fake.as(S.light, S.light.ExecuteCommand, "HUE_STATE", params)
end

-- The report of one PUT that applied: the bridge's models follow it, then
-- the device hears it. `level` is a stop's reported level, else nil.
local function report(S, tr, level)
	local body = tr.body
	local targets = {}
	if tr.q == "group" then
		for i = 1, S.lamps do targets[#targets + 1] = lamp_uuid(i) end
	else
		targets[1] = tr.rid
	end
	for _, rid in ipairs(targets) do
		local lamp = S.model[rid]
		if lamp then
			if level then
				lamp.on, lamp.brightness = true, level
			else
				if body.on then lamp.on = body.on.on == true end
				if body.dimming then lamp.on, lamp.brightness = true, body.dimming.brightness end
			end
		end
	end
	if S.zone then
		return tell_light(S, zone_state(S))
	end
	local lamp = S.model[tr.rid]
	tell_light(S, { on = lamp.on and "true" or "false", brightness = tostring(lamp.brightness) })
end

-- When and what the k-th PUT reports (module header): ms after it applies,
-- and a stop's level; nil for no report.
local function report_plan(S, k, body)
	local entry = S.case.reports and S.case.reports[k]
	local delta = body.dimming_delta
	if delta and delta.action ~= "stop" then
		return nil
	end
	if delta then
		if type(entry) ~= "table" then
			return nil
		end
		local ms, level = entry.ms or entry[1], entry.level or entry[2]
		if tonumber(ms) == nil or tonumber(level) == nil then
			return nil
		end
		return tonumber(ms), tonumber(level)
	end
	if entry == false then
		return nil
	end
	if entry == nil then
		return M.DEFAULT_REPORT_MS
	end
	if type(entry) == "table" then
		return tonumber(entry.ms or entry[1])
	end
	return tonumber(entry)
end

local start_next

-- The transfer at the head of the FIFO starts now.
start_next = function(S)
	if S.busy or #S.fifo == 0 then
		return
	end
	local tr = table.remove(S.fifo, 1)
	S.busy = tr
	S.k = S.k + 1
	local k = S.k
	local service = S.case.service and tonumber(S.case.service[k])
	if not service then
		service = M.DEFAULT_SERVICE_MS
		S.service_missing = S.service_missing + 1
	end
	local t = t_now(S)
	S.puts[#S.puts + 1] = { t = t, q = tr.q, rid = S.names[tr.rid] or tr.rid, body = json.encode(tr.body) }
	local delay, level = report_plan(S, k, tr.body)
	if delay then
		at(S, t + (S.case.apply_frac or M.APPLY_FRAC) * service + delay, function() report(S, tr, level) end)
	end
	at(S, t + service, function()
		S.busy = nil
		fake.as(S.bridge, tr.done, { ok = true, code = 200, json = { data = {}, errors = {} } })
		start_next(S)
	end)
end

-- A queue's send(): into Director's FIFO for the bridge's host.
local function sender(S, q)
	return function(rid, body, done)
		S.fifo[#S.fifo + 1] = { q = q, rid = rid, body = body, done = done }
		start_next(S)
	end
end

-- The bridge side ---------------------------------------------------------------

local function fresh_bridge_modules()
	for _, m in ipairs({ "bridge.commands", "bridge.group_hold", "bridge.zone_lights", "bridge.groups",
		"bridge.load_groups", "bridge.hue_model", "bridge.registry" }) do
		package.loaded[m] = nil
	end
end

-- A single light: HUE_SET / HUE_DIM as src/hue_bridge/driver.lua maps them
-- for a linked light that does not stream (no load group in a case).
local function wire_light(S, commands)
	local load_groups = require("bridge.load_groups")
	S.LQ = commands.new({ send = sender(S, "light") })
	S.handle = function(command, params)
		if command == "HUE_SET" then
			S.LQ:set(params.rid, load_groups.set_fields(params))
		elseif command == "HUE_DIM" then
			local fields = load_groups.dim_fields(params)
			if fields then
				S.LQ:set(params.rid, fields)
			end
		end
	end
end

-- A zone light of S.lamps lamps: bridge.zone_lights with a group cache of
-- one zone, the lamps' models, and the hooks of src/hue_bridge/driver.lua.
local function wire_zone(S, commands)
	local groups = require("bridge.groups")
	local zone_lights = require("bridge.zone_lights")
	local group_hold = require("bridge.group_hold")
	local children = {}
	for i = 1, S.lamps do
		children[i] = { rid = lamp_uuid(i), rtype = "light" }
	end
	local cache = groups.new()
	cache:absorb({ { id = ZONE_RID, type = "zone", metadata = { name = "Replay Zone" }, children = children,
		services = { { rid = GROUPED_RID, rtype = "grouped_light" } } } })
	local registry = { [ZONE_RID] = { device_id = LIGHT_ID, name = "Replay Zone", group_type = "zone",
		light_count = S.lamps, state = "linked" } }
	S.Q = commands.new({ label = "grouped_light", rate_per_sec = 1, burst = 3, send = sender(S, "group") })
	S.LQ = commands.new({ send = sender(S, "light") })
	local Z
	Z = zone_lights.new({
		http = function() end,
		groups = cache,
		models = S.model,
		persist_get = function(name) return name == zone_lights.REGISTRY_KEY and registry or nil end,
		persist_set = function() end,
		log = log,
		group_set = function(rid, fields)
			local limits = Z:limits(rid)
			if limits then
				S.Q:limits(rid, limits)
			end
			S.Q:set(rid, fields)
			return true
		end,
		group_dim = function(rid, body, level)
			return S.GH:dim(rid, body, level) == true
		end,
	})
	Z:load()
	S.GH = group_hold.new({
		members = function(rid) return Z:lights_of_grouped_light(rid) end,
		is_on = function(rid) return S.model[rid] ~= nil and S.model[rid].on == true end,
		light_set = function(rid, fields) S.LQ:set(rid, fields) return true end,
		group_set = function(rid, fields) S.Q:set(rid, fields) return true end,
		set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end,
		keep_group = function() return false end,
		log = log,
	})
	S.Z = Z
	S.handle = function(command, params)
		if command == "HUE_SET" then
			Z:set(params)
		elseif command == "HUE_DIM" then
			Z:dim(params)
		end
	end
end

-- The hello's answer: the configure, then the state at the case's level.
local function answer_hello(S)
	local d = S.case.device
	local conf = { rid = S.light_rid, name = "Replay", model = "Hue white lamp", has_color = "false",
		has_cct = "false", min_dim = "1" }
	if S.zone then
		conf.kind, conf.group_type, conf.light_count, conf.no_lights = "group", "zone", tostring(S.lamps), "false"
		conf.model, conf.hue_room = "Hue zone", "Replay Zone (zone)"
	end
	local light = S.light
	fake.as(light, light.ExecuteCommand, "HUE_CONFIGURE", conf)
	local on = d.on ~= false
	fake.as(light, light.ExecuteCommand, "HUE_STATE", { rid = S.light_rid, on = on and "true" or "false",
		brightness = tostring(tonumber(d.level) or 100), online = "true", reason = "hello" })
end

-- One case event at the light driver, by the case's route.
local function press(S, ev)
	local button, action = tonumber(ev.button), tonumber(ev.action)
	local light = S.light
	if S.case.route == "link" then
		local command = assert(LINK_COMMAND[action], "event action is 0, 1 or 2")
		fake.as(light, light.ReceivedFromProxy, 200 + button, command, {})
	else
		fake.as(light, light.ReceivedFromProxy, PROXY_BINDING, "BUTTON_ACTION",
			{ BUTTON_ID = tostring(button), ACTION = tostring(action) })
	end
end

-- What the proxy hears about the level, from now on.
local function capture_levels(S)
	local c4 = S.light.C4
	local original = c4.SendToProxy
	c4.SendToProxy = function(self, binding, command, params, ...)
		if binding == PROXY_BINDING and S.recording then
			if command == "LIGHT_BRIGHTNESS_CHANGING" then
				S.levels[#S.levels + 1] = { t = t_now(S), kind = "changing", level = params.LIGHT_BRIGHTNESS_CURRENT,
					target = params.LIGHT_BRIGHTNESS_TARGET, rate = params.RATE }
			elseif command == "LIGHT_BRIGHTNESS_CHANGED" then
				S.levels[#S.levels + 1] = { t = t_now(S), kind = "changed", level = params.LIGHT_BRIGHTNESS_CURRENT }
			end
		end
		return original(self, binding, command, params, ...)
	end
end

-- The replay ----------------------------------------------------------------------

function M.replay(case)
	assert(type(case) == "table" and type(case.device) == "table", "keypad_replay: a case with a device")
	local saved_sink = log.sink
	log.sink = function() end
	local knobs = case.knobs or {}
	local d = case.device
	local S = { case = case, agenda = {}, seq = 0, steps = 0, fifo = {}, busy = nil, k = 0, puts = {}, levels = {},
		service_missing = 0, model = {}, names = {}, recording = false }
	S.zone = d.kind == "zone"
	S.lamps = S.zone and assert(tonumber(d.lamps), "a zone device needs lamps") or 1
	local level = tonumber(d.level) or 100
	if S.zone then
		S.light_rid = ZONE_RID
		S.names[GROUPED_RID] = "group1"
		for i = 1, S.lamps do
			S.names[lamp_uuid(i)] = "lamp" .. i
			S.model[lamp_uuid(i)] = { rid = lamp_uuid(i), on = d.on ~= false, brightness = level }
		end
	else
		S.light_rid = "lamp1"
		S.model.lamp1 = { rid = "lamp1", on = d.on ~= false, brightness = level }
	end

	local ok, err = pcall(function()
		S.light = load_light(light_source(knobs))
		local _, benv = fake.install_c4()
		S.bridge = benv
		benv.C4.device_id = BRIDGE_ID
		fresh_bridge_modules()
		local commands = require("bridge.commands")
		S.commands, S.debounce_was = commands, commands.DEBOUNCE_MS
		if knobs.debounce_ms ~= nil then
			commands.DEBOUNCE_MS = assert(tonumber(knobs.debounce_ms), "debounce_ms is a number")
		end
		set_clock(S, T0 - M.SETUP_MS)
		fake.as(S.bridge, function()
			if S.zone then
				wire_zone(S, commands)
			else
				wire_light(S, commands)
			end
		end)
		benv.ExecuteCommand = function(command, params)
			if command == "HUE_HELLO" then
				-- After this message's delivery: the light's own hello is done.
				at(S, t_now(S), function() answer_hello(S) end)
			elseif S.handle then
				S.handle(command, params)
			end
		end
		fake.pair(S.bridge, S.light, { light_id = LIGHT_ID })
		local lc4 = S.light.C4
		lc4.persist.hue_rid = S.light_rid
		if S.zone then
			lc4.persist.hue_kind = "group"
		end
		for key, name in pairs({ click_rate_up = "click_up", click_rate_down = "click_down", hold_rate_up = "hold_up",
			hold_rate_down = "hold_down" }) do
			if d[name] ~= nil then
				lc4.persist[key] = tonumber(d[name])
			end
		end
		capture_levels(S)
		fake.as(S.light, S.light.OnDriverLateInit, "DIT_STARTUP")
		fake.pump()
		run_until(S, -1)
		assert(#S.puts == 0, "keypad_replay: the setup sent a PUT")
		S.k = 0
		S.recording = true
		local last = 0
		for _, ev in ipairs(case.events or {}) do
			local t = assert(tonumber(ev.t), "every event has a time")
			at(S, t, function() press(S, ev) end)
			if t > last then last = t end
		end
		run_until(S, last + (case.settle_ms or M.SETTLE_MS))
	end)
	log.sink = saved_sink
	if S.commands then
		S.commands.DEBOUNCE_MS = S.debounce_was -- a module a later require may share
	end
	if not ok then
		error(err, 0)
	end
	return { puts = S.puts, levels = S.levels, service_missing = S.service_missing }
end

return M
