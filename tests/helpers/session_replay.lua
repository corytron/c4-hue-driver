-- The room session's replay (#613, docs/syncbox-restore-design.md 2.2, 2.3,
-- 5; docs/gpu-checks-design.md §2 row session): one trace of
-- gpu_toolkit.sessionsim replayed through the real modules: the sync box's
-- syncbox/triggers.lua (one per box, with a stub of #603's levels), the
-- bridge's session.accept (the glue of bridge/syncboxes.lua's room_event:
-- the rate, then accept), and the bridge's bridge/entertainment.lua built as
-- tests/spec/entertainment_spec.lua builds it (ctx stubs, a fake clock, the
-- real bridge/session.lua and bridge/restore.lua). Used by
-- tests/spec/gpu_session_spec.lua (the committed fixture, in CI) and by
-- tests/gpu/sessionsim_replay.lua (the tool's --check, on the VM).
--
-- replay(trace, debug) returns the output lines of one trace (the shape of
-- a trace is sessionsim.py's trace_json):
--   T <id>                                   the trace begins
--   P <t> <phase> <lamp> <kind> <on> <bri> <streaming>
--                                            a light PUT: phase 0 a session's return
--                                            (kind 0 own, 1 own with late notes, 2 off,
--                                            3 warm white), phase 1 #602's put-back (kind
--                                            0 before, 1 late); streaming 1 when the lamp
--                                            streamed at that moment (I3)
--   C <t> <room> <streaming>                 a Hue scene recall over a room (2.4)
--   S <t> <digest>                           with debug: the state after each step
--   X <id> <message>                         the trace raised (a finding or a harness bug)
--   E <id>                                   the trace ends
--
-- The world (the same in the model, sessionsim.py): lamps 1..8, one or two
-- areas (area b is box b's), one or two Hue rooms with one scene each, every
-- lamp colour temperature 370 mirek. The bridge's own PUTs and recalls are not
-- echoed back (the views keep what the people and the scenes set), the light
-- queue is always empty, no dynamic scene runs, no area is kept (#586), the
-- Advanced Lighting agent is off (als.ENABLED false), After A Sync Ends is
-- "Put the lights back" or "Put each lamp back only", the dealer's settings
-- are up 10 s, away 5 s, warm white 40 %. Times are whole seconds.

local fake = require("helpers.fake_c4")
fake.install_c4()
local log = require("common.log")
log.sink = function() end
log.set_debug(false)
local hue_model = require("bridge.hue_model")
local session = require("bridge.session")
local restore = require("bridge.restore")
local entertainment = require("bridge.entertainment")
local triggers = require("syncbox.triggers")

local DEBUG = false

-- The event kinds of a trace (sessionsim.py's EVENTS, in this order).
local K = {
	power_on = 0, power_off = 1, nav_enable = 2, nav_disable = 3, prog_enable = 4, prog_disable = 5,
	sync_start = 6, sync_stop = 7, c4_cmd = 8, hue_change = 9, hue_scene = 10, hello = 11,
	bridge_restart = 12, box_restart = 13, resync = 14, app_start = 15, app_stop = 16,
}
local AMBIENT = { [1] = "bright", [2] = "dim" }
local KIND_CODE = { before = 0, late = 1, off = 2, warm = 3 }
local SETTINGS = { up_ms = 10000, away_ms = 5000, warm_level = 40 }
local MIREK = 370
local ROOM_RATE, ROOM_RATE_S = 4, 10  -- bridge/syncboxes.lua's ROOM_RATE, ROOM_RATE_S
local HUE_ID = "001788fffe123abc"     -- CLAUDE.md's placeholder bridge id

local function rid(prefix, n)
	return string.format("%s-0000-4000-8000-%012d", prefix, n)
end

local LAMP, AREA, ROOMRID, SCENE, DEVICE = {}, {}, {}, {}, {}
for i = 1, 8 do
	LAMP[i] = rid("4e5d6c7b", i)
	DEVICE[i] = rid("3d4c5b6a", i)
end
for i = 1, 2 do
	AREA[i] = rid("6a7b8c9d", i)
	ROOMRID[i] = rid("8c9daeb0", i)
	SCENE[i] = rid("9dae0fa1", i)
end

local out = {}
local function emit(line)
	out[#out + 1] = line
end

-- One trace -------------------------------------------------------------------------------------

local function run(W)
	local now = W.t0
	local L, NA, NR = W.L, #W.areas, W.R
	local lamp_index, area_index = {}, {}
	for i = 1, L do
		lamp_index[LAMP[i]] = i
	end
	for a = 1, NA do
		area_index[AREA[a]] = a
	end
	local room_of = {}      -- lamp index -> room index (1-based)
	local room_set = {}     -- room index -> { [lamp rid] = true }
	local room_list = {}    -- room index -> { lamp rid, ... } sorted
	for r = 1, NR do
		room_set[r], room_list[r] = {}, {}
	end
	for i = 1, L do
		local r = W.room[i] + 1
		room_of[i] = r
		room_set[r][LAMP[i]] = true
		room_list[r][#room_list[r] + 1] = LAMP[i]
	end
	local members = {}      -- area index -> { lamp index, ... }
	for a = 1, NA do
		members[a] = {}
		for _, i in ipairs(W.areas[a]) do
			members[a][#members[a] + 1] = i + 1
		end
		table.sort(members[a])
	end

	-- Timers: the bridge's (C4:SetTimer, killed with the driver) and the world's, one queue.
	local timers, tseq = {}, 0
	local function add_timer(delay_s, fn, owner)
		tseq = tseq + 1
		local t = { due = now + delay_s, seq = tseq, fn = fn, active = true, owner = owner }
		t.Cancel = function()
			t.active = false
		end
		timers[#timers + 1] = t
		return t
	end
	local function set_timer(ms, fn)
		return add_timer(ms / 1000, fn, "bridge")
	end

	-- The world -----------------------------------------------------------------------------------
	local status, mode_on, streaming = {}, {}, {}
	for a = 1, NA do
		status[a], mode_on[a] = "inactive", false
	end
	local function light_item(i, on, level)
		return {
			id = LAMP[i], id_v1 = "/lights/" .. (40 + i), owner = { rid = DEVICE[i], rtype = "device" },
			metadata = { name = "Lamp " .. i, archetype = "classic_bulb" }, on = { on = on },
			dimming = { brightness = level, min_dim_level = 0.2 },
			color_temperature = { mirek = MIREK, mirek_valid = true,
				mirek_schema = { mirek_minimum = 153, mirek_maximum = 454 } },
			color = { xy = { x = 0.4, y = 0.4 } }, mode = "normal", type = "light",
		}
	end
	local lights = { models = {}, devices = {} }
	for i = 1, L do
		local v = W.view[i]
		lights.models[LAMP[i]] = hue_model.light(light_item(i, v[1] == 1, v[2]))
		streaming[i] = false
	end
	-- The scenes' trails: the world's (never reset) and the bridge's (scenes.lua's
	-- memory, seeded from = 0 at a start): { { from, to }, ... } per room.
	local trail = {}
	for r = 1, NR do
		trail[r] = {}
		if W.trail0[r] == 1 then
			trail[r][1] = { from = 0 }
		end
	end
	local function trail_open(r)
		for _, rec in ipairs(trail[r]) do
			if rec.to == nil then
				rec.to = math.max(now, rec.from)
			end
		end
		trail[r][#trail[r] + 1] = { from = now }
	end
	local function trail_close(r)
		for _, rec in ipairs(trail[r]) do
			if rec.to == nil then
				rec.to = math.max(now, rec.from)
			end
		end
	end
	local function trail_as_of(r, t)
		local best
		for _, rec in ipairs(trail[r]) do
			if rec.from <= t and (rec.to == nil or rec.to > t) then
				if not best or rec.from >= best.from then
					best = rec
				end
			end
		end
		return best
	end
	local function trail_seed()
		for r = 1, NR do
			local open = false
			for _, rec in ipairs(trail[r]) do
				open = open or rec.to == nil
			end
			trail[r] = open and { { from = 0 } } or {}
		end
	end

	-- The bridge ----------------------------------------------------------------------------------
	local store = {}
	local phase, plan_kinds, last_kind = nil, {}, {}
	local box_room = {}      -- box -> the room its last HELLO or STATE said (syncboxes' box.room)
	local box_known = {}     -- box -> a HELLO since the bridge's start
	local e

	local function area_items()
		local items = {}
		for a = 1, NA do
			local services = {}
			for _, i in ipairs(members[a]) do
				services[#services + 1] = { rid = LAMP[i], rtype = "light" }
			end
			items[a] = { id = AREA[a], id_v1 = "/groups/" .. (199 + a), type = "entertainment_configuration",
				metadata = { name = "Area " .. a }, configuration_type = "screen", status = status[a],
				light_services = services }
		end
		return items
	end
	local function http(req, cb)
		if req.path == "/clip/v2/resource/entertainment_configuration" then
			cb({ ok = true, code = 200, json = { data = area_items() } })
		else
			cb({ ok = true, code = 200, json = { data = {} } })
		end
	end

	local function streaming_now(rid_)
		local i = lamp_index[rid_]
		return i and streaming[i] and 1 or 0
	end

	local ctx = {
		http = http,
		log = log,
		now = function() return now end,
		set_timer = set_timer,
		lights = function() return lights end,
		after_sync = function() return W.after == 1 and entertainment.LAMPS_ONLY or entertainment.PUT_BACK end,
		put_back = function(r, body)
			local i = lamp_index[r]
			local on = type(body) == "table" and type(body.on) == "table" and body.on.on == true
			local bri = on and type(body.dimming) == "table" and tonumber(body.dimming.brightness) or 0
			local kind
			if phase == "602" then
				kind = (last_kind[r] == "late") and 1 or 0
				emit(string.format("P %d 1 %d %d %d %d %d", now, i - 1, kind, on and 1 or 0, math.floor(bri + 0.5),
					streaming_now(r)))
			else
				kind = KIND_CODE[plan_kinds[r] or "before"] or 0
				emit(string.format("P %d 0 %d %d %d %d %d", now, i - 1, kind, on and 1 or 0, math.floor(bri + 0.5),
					streaming_now(r)))
			end
			return true
		end,
		recall = function() return false end,
		bound = function() return true end,
		keeping = function() return false end,
		label_for = function(id) return area_index[id] and ("Box " .. area_index[id]) or nil end,
		session = function(id)
			local a = area_index[id]
			if not a or not box_known[a] then
				return nil
			end
			return { managed = true, room = box_room[a] }
		end,
		scene_before = function(lamps, t_cap, busy)
			local facts = {}
			for _, r in ipairs(lamps) do
				local i = lamp_index[r]
				local room = i and room_of[i]
				if room and trail_as_of(room, t_cap) then
					local drop = false
					if type(busy) == "function" then
						for _, m in ipairs(room_list[room]) do
							drop = drop or busy(m) == true
						end
					end
					if not drop then
						facts[r] = { scene = SCENE[room], smart = false, name = "Scene " .. room, action = "static",
							group_rid = ROOMRID[room], group_type = "room" }
					end
				end
			end
			return facts
		end,
		scene_now = function(sid)
			for r = 1, NR do
				if SCENE[r] == sid then
					local set = {}
					for m in pairs(room_set[r]) do
						set[m] = true
					end
					return { exists = true, smart = false, name = "Scene " .. r, group_rid = ROOMRID[r],
						group_type = "room", group_name = "Room " .. r,
						scope = { set = set, n = #room_list[r], complete = true } }
				end
			end
			return nil
		end,
		recall_scene = function(sid, _, done)
			local room
			for r = 1, NR do
				if SCENE[r] == sid then
					room = r
				end
			end
			local any = 0
			for _, m in ipairs(room_list[room] or {}) do
				any = math.max(any, streaming_now(m))
			end
			emit(string.format("C %d %d %d", now, (room or 0) - 1, any))
			done("ok")
			return true
		end,
		bright = function(_, _, ambient)
			if ambient == "bright" then
				return { bright = true, source = "wall sensor", sensor = false }
			elseif ambient == "dim" then
				return { bright = false, source = "wall sensor", sensor = false }
			end
			return { bright = W.sun_bright == 1, source = "sun", sensor = false }
		end,
		dynamic_over = function() return false end,
		room_lamps = function(r)
			local i = lamp_index[r]
			if not i then
				return nil
			end
			local set = {}
			for m in pairs(room_set[room_of[i]]) do
				set[m] = true
			end
			return ROOMRID[room_of[i]], set
		end,
		settings = function() return { up_ms = SETTINGS.up_ms, away_ms = SETTINGS.away_ms,
			warm_level = SETTINGS.warm_level } end,
		queued = function() return nil, nil end,
		persist_get = function(k) return store[k] end,
		persist_set = function(k, v) store[k] = v end,
		persist_delete = function(k) store[k] = nil end,
		hue_bridge_id = function() return HUE_ID end,
	}

	-- What the lights module does with a container, then the entertainment module (the driver's order).
	local function deliver(container)
		for _, item in ipairs(container.data) do
			local model = item.type == "light" and lights.models[item.id] or nil
			if model then
				local before = {}
				for k, v in pairs(model) do
					before[k] = v
				end
				local changed = hue_model.update(model, item)
				e:lamp_changed(item.id, changed)
				if model.streaming ~= before.streaming then
					e:lamp_mode(item.id, model.streaming, before)
				end
			end
		end
		e:settle()
		e:on_container(container)
	end

	local function new_bridge()
		e = entertainment.new(ctx)
		e:fetch_all(function() end)
	end

	-- The boxes -----------------------------------------------------------------------------------
	local levels_off, trig, box_seq, cur_amb, cur_net, held = {}, {}, {}, {}, {}, {}
	local accept_state, rate_times = {}, {}

	local function bridge_room(b, msg)
		-- bridge/syncboxes.lua room_event: the rate, then session.accept, then the entertainment module.
		local nowms = now * 1000
		local kept = {}
		for _, t in ipairs(rate_times[b]) do
			if nowms - t < ROOM_RATE_S * 1000 and t <= nowms then
				kept[#kept + 1] = t
			end
		end
		rate_times[b] = kept
		if #kept >= ROOM_RATE then
			return
		end
		kept[#kept + 1] = nowms
		local ok = session.accept(accept_state[b], { event = msg.event, area_id = AREA[b], at = msg.at, seq = msg.seq,
			via = msg.via, device_id = 100 + b }, nowms)
		if ok then
			e:session_event(AREA[b], msg.event, { at = msg.at, via = msg.via, seq = msg.seq, ambient = msg.ambient })
		end
	end

	local function wire(b, event, info)
		box_seq[b] = box_seq[b] + 1
		local msg = { event = event, at = info.at, via = info.via, ambient = info.ambient, seq = box_seq[b] }
		if cur_net[b] == 1 then
			return true  -- lost on the way
		end
		if cur_net[b] == 2 and held[b] == nil then
			local h = { msg = msg }
			h.timer = add_timer(5, function()
				if held[b] == h then
					held[b] = nil
					bridge_room(b, msg)
				end
			end, "world")
			held[b] = h
			return true
		end
		bridge_room(b, msg)
		local h = held[b]
		if h then
			held[b] = nil
			h.timer.Cancel()
			bridge_room(b, h.msg)
		end
		return true
	end

	local function new_box(b)
		box_seq[b] = 0
		trig[b] = triggers.new({
			send = function(event, info) return wire(b, event, info) end,
			area = function() return AREA[b] end,
			bound = function() return true end,
			now_ms = function() return now * 1000 end,
			ambient = function() return cur_amb[b] end,
			levels = {
				edge = function() return true end,
				off_prior = function() return levels_off[b] end,
			},
			log = log,
		})
	end

	local function hello(b)
		accept_state[b] = {}
		box_room[b] = trig[b]:view()
		box_known[b] = true
		e:session_hello(AREA[b], box_room[b])
	end

	local modes_timer = {}
	local function modes(a)
		mode_on[a] = status[a] == "active"
		local items = {}
		for i = 1, L do
			local s = false
			for x = 1, NA do
				if mode_on[x] then
					for _, m in ipairs(members[x]) do
						s = s or m == i
					end
				end
			end
			if s ~= streaming[i] then
				streaming[i] = s
				items[#items + 1] = { id = LAMP[i], owner = { rid = DEVICE[i], rtype = "device" },
					mode = s and "streaming" or "normal", type = "light" }
			end
		end
		if #items > 0 then
			deliver({ type = "update", data = items })
		end
	end
	local function set_status(a, value)
		if status[a] == value then
			return
		end
		status[a] = value
		deliver({ type = "update", data = { { id = AREA[a], id_v1 = "/groups/" .. (199 + a), status = value,
			type = "entertainment_configuration" } } })
		if modes_timer[a] then
			modes_timer[a].Cancel()
		end
		modes_timer[a] = add_timer(1, function()
			modes_timer[a] = nil
			modes(a)
		end, "world")
	end

	local function view_change(i, on, level)
		local item = { id = LAMP[i], on = { on = on }, type = "light" }
		if on then
			item.dimming = { brightness = level }
		end
		deliver({ type = "update", data = { item } })
	end

	local function digest()
		local parts = {}
		for a = 1, NA do
			local s = e.sessions[AREA[a]]
			local r = e.restores[AREA[a]]
			parts[#parts + 1] = string.format("a%d:%s:%s:%s", a - 1, s and "s" or "-",
				s and s.armed and tostring(s.armed) or "-",
				r and ((r.session and "R" or "r") .. (r.timer and tostring(r.timer.due) or "")) or "-")
		end
		for i = 1, L do
			local cap = e.pre[LAMP[i]]
			local who = "n"
			if cap then
				who = cap.session and tostring(area_index[cap.session] - 1) or "x"
				who = who .. (cap.streamed and "S" or "") .. (cap.scene and "f" or "")
			end
			parts[#parts + 1] = string.format("l%d:%s", i - 1, who)
		end
		return table.concat(parts, " ")
	end

	local function step_done(what)
		if DEBUG then
			emit(string.format("S %d %s %s", now, what, digest()))
		end
	end

	local function run_timers(until_t)
		while true do
			local best
			for _, t in ipairs(timers) do
				if t.active and t.due <= until_t and (not best or t.due < best.due
						or (t.due == best.due and t.seq < best.seq)) then
					best = t
				end
			end
			if not best then
				return
			end
			best.active = false
			now = best.due
			best.fn()
			step_done("timer")
		end
	end

	-- The restore plan's kinds per lamp (for the PUT lines) and #602's kind, read
	-- through wrappers of the module functions (nothing under src/ is changed).
	local real_plan = restore.plan
	restore.plan = function(input)
		local plan = real_plan(input)
		plan_kinds = {}
		for _, put in ipairs(plan.puts or {}) do
			plan_kinds[put.rid] = put.kind
		end
		return plan
	end
	local real_back = entertainment.put_lamps_back
	entertainment.put_lamps_back = function(self, ...)
		phase = "602"
		local ok, err = pcall(real_back, self, ...)
		phase = nil
		if not ok then
			error(err, 0)
		end
	end
	local real_body = entertainment.put_back_body
	entertainment.put_back_body = function(self, r, ...)
		local body, word, kind, scene = real_body(self, r, ...)
		last_kind[r] = kind
		return body, word, kind, scene
	end

	local ok, err = pcall(function()
		-- Start: the boxes and the bridge, the boxes' first hello.
		for b = 1, NA do
			levels_off[b] = W.power0[b] == 0
			cur_amb[b], cur_net[b] = nil, 0
			accept_state[b], rate_times[b] = {}, {}
			new_box(b)
		end
		new_bridge()
		for b = 1, NA do
			hello(b)
		end
		step_done("start")
		for _, ev in ipairs(W.ev) do
			local t, k, x, v, net, amb = ev[1], ev[2], ev[3] + 1, ev[4], ev[5], ev[6]
			run_timers(t)
			now = t
			local name = "?"
			if k == K.power_on or k == K.power_off or (k >= K.nav_enable and k <= K.prog_disable) then
				local b = x
				if b <= NA then
					cur_amb[b], cur_net[b] = AMBIENT[amb], net
					if k == K.power_on then
						for _ = 1, math.max(1, v) do
							trig[b]:room("on", "director")
							levels_off[b] = false
						end
					elseif k == K.power_off then
						trig[b]:room("off", "director")
						levels_off[b] = true
					else
						local kind = (k == K.nav_enable or k == K.prog_enable) and "enable" or "disable"
						trig[b]:user(kind, (k == K.nav_enable or k == K.nav_disable) and "navigator" or "programming")
					end
					cur_amb[b], cur_net[b] = nil, 0
					box_room[b] = trig[b]:view()  -- the STATE that follows
				end
				name = "box"
			elseif k == K.sync_start or k == K.app_start or k == K.sync_stop or k == K.app_stop then
				if x <= NA then
					set_status(x, (k == K.sync_start or k == K.app_start) and "active" or "inactive")
				end
				name = "area"
			elseif k == K.c4_cmd or k == K.hue_change then
				local i = x
				if i <= L then
					local m = lights.models[LAMP[i]]
					if k == K.c4_cmd and streaming[i] then
						local word = v > 0 and { on = true, brightness = v } or { on = false }
						e:asked(LAMP[i], word, "refused")
					else
						local on = m.on ~= true
						local level = on and math.max(1, v) or nil
						if k == K.c4_cmd then
							e:asked(LAMP[i], on and { on = true, brightness = level } or { on = false }, nil)
						end
						view_change(i, on, level)
						trail_close(room_of[i])
					end
				end
				name = "lamp"
			elseif k == K.hue_scene then
				local r = x
				if r <= NR then
					local items = {}
					for _, m in ipairs(room_list[r]) do
						local model = lights.models[m]
						if model.on ~= true or model.brightness ~= W.scene_lvl[r] then
							items[#items + 1] = { id = m, on = { on = true }, dimming = { brightness = W.scene_lvl[r] },
								type = "light" }
						end
					end
					trail_open(r)
					if #items > 0 then
						deliver({ type = "update", data = items })
					end
					e:scene_word(room_list[r], SCENE[r])
				end
				name = "scene"
			elseif k == K.hello then
				if x <= NA then
					hello(x)
				end
				name = "hello"
			elseif k == K.bridge_restart then
				e:stop()
				for _, tm in ipairs(timers) do
					if tm.owner == "bridge" then
						tm.active = false
					end
				end
				for b = 1, NA do
					if held[b] then
						held[b].timer.Cancel()
						held[b] = nil
					end
					accept_state[b], rate_times[b], box_known[b] = {}, {}, nil
				end
				trail_seed()
				new_bridge()
				for b = 1, NA do
					hello(b)
				end
				name = "restart"
			elseif k == K.box_restart then
				local b = x
				if b <= NA then
					if held[b] then
						held[b].timer.Cancel()
						held[b] = nil
					end
					new_box(b)
					hello(b)
				end
				name = "boxrestart"
			elseif k == K.resync then
				e:fetch_all(function() end, "quick")
				name = "resync"
			end
			step_done(name)
		end
		run_timers(W.t_end)
		now = W.t_end
		if DEBUG then
			emit(string.format("S %d end %s", now, digest()))
		end
	end)
	restore.plan = real_plan
	entertainment.put_lamps_back = real_back
	entertainment.put_back_body = real_body
	if not ok then
		emit(string.format("X %d %s", W.id, tostring(err):gsub("\n", " ")))
	end
end

-- The module -----------------------------------------------------------------------------------

local M = {}

-- The output lines of one trace (a decoded table): T, then P, C, S (with debug) and X, then E.
function M.replay(W, debug)
	DEBUG = debug and true or false
	out = {}
	emit("T " .. tostring(W.id))
	run(W)
	emit("E " .. tostring(W.id))
	local lines = out
	out = {}
	return lines
end

return M
