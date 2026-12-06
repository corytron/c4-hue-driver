-- Hue Bridge driver: owns the connection to one Hue bridge and serves the
-- Hue Light drivers bound to it: pairing, the event stream (on its own
-- address spelling, see choose_stream_address), the light registry and
-- import, state fan-out to the light drivers, and the coalesced command
-- queue. docs/lights-design.md is the contract with the light driver.

local log = require("common.log")
local dispatch = require("common.dispatch")
local config = require("bridge.config")
local altaddr = require("bridge.altaddr")
local http = require("bridge.http")
local credentials = require("bridge.credentials")
local pairing = require("bridge.pairing")
local stream = require("bridge.stream")
local netstream = require("bridge.netstream")
local lights_mod = require("bridge.lights")
local scenes_mod = require("bridge.scenes")
local zone_lights_mod = require("bridge.zone_lights")
local motion_mod = require("bridge.motion")
local motion_diag_mod = require("bridge.motion_diag")
local automations_mod = require("bridge.automations")
local commands = require("bridge.commands")
local netcheck = require("bridge.netcheck")
local project_mod = require("bridge.project")
local util = require("bridge.util")
local housekeeping = require("bridge.housekeeping")
local discovery_mod = require("bridge.discovery")
local actions_mod = require("bridge.actions")
local names_mod = require("bridge.names")
local group_hold_mod = require("bridge.group_hold")
local rows_mod = require("bridge.rows")
local bridges_found_mod = require("bridge.bridges_found")
local away_mod = require("bridge.away")
local link_mod = require("bridge.link")
local identity_mod = require("bridge.identity")
local tasks_mod = require("bridge.tasks")
local netgate_mod = require("bridge.netgate")
local pair_window_mod = require("bridge.pair_window")
local load_groups_mod = require("bridge.load_groups")

-- What kind of build this is (security review 2026-11-13 I-4 to I-6, #492):
-- tools/build.sh writes common/build_kind.lua into every package, "dev" in a
-- --dev build and "release" otherwise; the specs have none, and then `kind`
-- is nil, neither. It is read afresh from the package: an answer cached in
-- package.loaded could be an earlier install's, should Director keep a Lua
-- state across an install. A release build never requires the dev loop, so
-- whatever of the development surface such a state still holds stays unused,
-- and OnDriverInit says so (I-6).
local build = {
	kind = (function()
		package.loaded["common.build_kind"] = nil
		local ok, kind = pcall(require, "common.build_kind")
		return ok and (kind == "dev" or kind == "release") and kind or nil
	end)(),
	-- The modules only a dev build ships (tools/build.sh), as package.loaded names.
	DEV_MODULES = { "common.devloop", "common.devkey", "bridge.devtools", "bridge.conntest", "bridge.pinning",
		"bridge.probe12" },
}

-- Dev builds only (tools/build.sh --dev ships common/devloop.lua): the
-- driver fetches its code from a server on the LAN and reloads itself.
-- See docs/dev-loop.md. Release builds have no such module, so this is nil.
local devloop_ok, devloop = true, nil
if build.kind ~= "release" then
	devloop_ok, devloop = pcall(require, "common.devloop")
end
if not devloop_ok then
	-- Absent in release builds (expected); anything else is a real error
	-- that must be visible, since the loop is how the controller gets tested.
	-- A missing module reads "not found" under busted and "An unknown error
	-- occurred" on the controller [hardware 2026-10-24].
	local reason = tostring(devloop):lower()
	if not (reason:find("not found", 1, true) or reason:find("unknown error", 1, true)) then
		print("[ERROR] Hue Bridge: dev loop failed to load: " .. tostring(devloop))
	end
	devloop = nil
end

-- The development handlers (the dev loop's property, the request and project
-- probes, the connection experiment, the CA pinning check, ...) live in
-- bridge/devtools.lua, which tools/build.sh ships in dev builds only; a
-- release build carries none of that code [code analysis 2026-10-22, M4].
local devtools = devloop and require("bridge.devtools") or nil

local state = {
	ip = nil,            -- validated Bridge IP Address property
	creds = nil,         -- what pairing produced; loaded from the store at startup
	stream = nil,        -- bridge.stream instance, created in OnDriverLateInit
	stream_ip = nil,     -- spelling of the bridge address the stream uses, see choose_stream_address
	stream_family = nil, -- spellings the stream rotates over (altaddr.stream_family); nil in single-queue mode
	last_stream_ip = nil, -- spelling of the previous stream transfer, so the next one differs
	lights = nil,        -- bridge.lights registry, created in OnDriverLateInit
	scenes = nil,        -- bridge.scenes (docs/scenes-design.md), created in OnDriverLateInit
	zone_lights = nil,   -- bridge.zone_lights (docs/zone-light-design.md), created in OnDriverLateInit
	motion = nil,        -- bridge.motion (docs/motion-design.md), created in OnDriverLateInit
	automations = nil,   -- bridge.automations (docs/hue-automation-audit-design.md, #280), created in OnDriverLateInit
	motion_diag = nil,   -- bridge.motion_diag, Log Motion Diagnostics
	queue = nil,         -- bridge.commands coalescer, created in OnDriverLateInit
	group_queue = nil,   -- the same for grouped_light (scene OFF)
	group_hold = nil,    -- bridge.group_hold (docs/group-hold-design.md, #249), created in OnDriverLateInit
	load_groups = nil,   -- bridge.load_groups (docs/load-groups-design.md, #435), created in OnDriverLateInit
	late_init_done = false,
	destroyed = false,   -- OnDriverDestroyed ran: what this code still has in flight starts nothing
	address_gen = 0,     -- bumped at every Bridge IP Address change; late results of an older one are ignored
	key_rejected = nil,  -- HTTP code (401/403) once the bridge refused the key; cleared by Pair Bridge or a new address
	tls_verdict = nil,   -- the TLS self-check's answer for this start and address (bridge/tlscheck.lua)
	net_check = nil,     -- the network connection's TLS check for this run (net_gate): pinned, accepted, not_pinned
	identity_ok = nil,  -- true once the identity check (with the TLS check) passed for this address; false when it failed
	identity_text = nil, -- the Status text of the identity check's failure, kept for refresh_status (#236)
	attention_sent = nil, -- the Attention text last written, so an unchanged one is not written again
	limits_sent = {},    -- light rid -> the limits last given to the command queue
	stream_started_at = nil, -- "MM-DD HH:MM" of the stream's first connect since the driver started
	stream_abandoned = {}, -- abandoned stream transfers that may still be open, across stream rebuilds (stream.lua)
	-- The outage and "away" measures (bridge/away.lua; ms since the epoch, nil when the condition does not hold):
	stream_down_ms = nil, -- since when the event stream is not connected
	unreachable_ms = nil, -- since when the identity check finds nothing answering at this address
	away_ms = nil,        -- since when the identity check fails at this address (nothing, or another bridge)
	away_other = nil,     -- the id another bridge answered with at this address, when that was the last answer
	find_missed_ms = nil, -- when the follow-up search (D5, D12) last ended without the paired bridge
	moved = nil,          -- { from, to, text, at }: the last address change the follow-up made (away.MOVED_KEY)
	-- Created as the chunk loads (below), so they exist whatever runs first:
	bridges_found = nil,  -- bridge/bridges_found.lua, the Bridges Found row
	away = nil,           -- bridge/away.lua, the measures above and what they lead to
	identity = nil,       -- bridge/identity.lua, the identity check (with the TLS self-check)
}

-- Milliseconds since the epoch [verified: SDK 34_timer/_2-GetTime, OS 3.2.3 on]: the clock of
-- the outage and "away" measures (bridge/away.lua, bridge/tasks.lua), so the specs' fake clock
-- (c4.advance) moves them too.
local function now_ms()
	return C4:GetTime()
end

-- Stream timeout in single-queue mode: commands wait for the stream to
-- end, so it must end often.
local SINGLE_QUEUE_TIMEOUT = 60

-- Persisted spelling of the last stream transfer, so a reloaded driver does
-- not reuse the one its predecessor's abandoned transfer still holds.
local STREAM_SPELLING_KEY = "hue_stream_spelling"

-- The owner-facing rows (bridge/rows.lua): plain rows, the rows the stream
-- rewrites per event, list rows, and texts word-wrapped onto continuation
-- rows (Attention, Last Action).
local rows = rows_mod.new()

local function prop(name, value)
	rows:prop(name, value)
end

-- The rows the stream rewrites per event (`Events Received`, `Last Event`,
-- `Event Stream`) are written at most once a second each (bridge/rows.lua).
-- A direct prop() of the same row ("Stopped", Forget Pairing's 0) wins over
-- a value still waiting.
local function prop_soon(name, value)
	rows:prop_soon(name, value)
end

local function paired()
	return credentials.paired(state.creds)
end

-- The Status row from the driver's state. "Paired" is the normal state, and
-- it means that keyed requests go out: never while the identity check (with
-- the TLS check it waits for) has failed or has not passed yet for this
-- address (#236). A failure keeps the check's own text (state.identity_text,
-- bridge/identity.lua); a check still running reads "Checking the bridge at
-- <ip> before anything is sent".
local function refresh_status()
	if not state.ip then
		prop("Status", "Enter the bridge IP address")
	elseif not paired() then
		prop("Status", "Not paired: press the link button, then run Pair Bridge")
	elseif state.key_rejected then
		prop("Status", string.format("Key rejected by the bridge (HTTP %d): checked again by itself; re-pair with "
			.. "Pair Bridge if it stays", state.key_rejected))
	elseif state.tls_verdict == "not_pinned" then
		prop("Status", "TLS check failed: nothing is sent (see Attention)")
	elseif state.identity_ok ~= true then
		prop("Status", state.identity_text
			or string.format("Checking the bridge at %s before anything is sent", state.ip))
	else
		prop("Status", "Paired")
	end
	prop("Bridge ID", paired() and state.creds.bridge_id or "")
	-- Every change of what the background tasks' guards read passes here.
	if state.hk then
		state.hk:wake()
	end
	-- The bridge cannot be used (unpaired, key rejected, TLS, identity): the
	-- link counts it as trouble (#428 D2 d).
	if state.link then
		state.link:evaluate()
	end
end

-- What the stream needs to connect, or nil when it can't.
local function connection()
	if state.ip and paired() then
		return { ip = state.ip, key = state.creds.key }
	end
	return nil
end

-- Why nothing that carries the key may go out now, or nil
-- (docs/security-fixes-design.md §3): not paired; the TLS self-check found
-- the controller accepting a decoy CA (until the next start or address
-- change); the bridge refused the key (until Pair Bridge, an address change,
-- or a Test Connection that shows the key works). Test Connection asks with
-- `for_test`: a rejected key is the one thing it may disprove, so that
-- refusal does not apply to it. The identity check is the callers' own step.
local function keyed_refusal(for_test)
	if not connection() then
		return "not paired"
	end
	if state.tls_verdict == "not_pinned" then
		return "TLS check failed"
	end
	if state.key_rejected and not for_test then
		return "key rejected"
	end
	return nil
end

local function number_property(name, default)
	return tonumber(Properties[name]) or default
end

-- True when the stream has its own C4:url queues (padded address spellings
-- that the startup self-check confirmed), so commands never wait for it.
local function dual_queue()
	return state.stream_family ~= nil
end

-- The position of a spelling in the stream family, 0 when it is not there.
local function family_index(spelling)
	for i, s in ipairs(state.stream_family or {}) do
		if s == spelling then
			return i
		end
	end
	return 0
end

-- The spelling the next stream transfer uses: the family entry after the one
-- the previous transfer used (in memory, or persisted by the driver instance
-- a reload replaced), wrapping around, so a new transfer never queues behind
-- the abandoned one (docs/design.md, "Stream address rotation"). With
-- `commit` the pick is recorded and persisted as used.
local function next_stream_address(commit)
	local family = state.stream_family
	if not family then
		return state.ip
	end
	local index = family_index(state.last_stream_ip or C4:PersistGetValue(STREAM_SPELLING_KEY)) % #family + 1
	local pick = family[index]
	if commit then
		state.last_stream_ip = pick
		C4:PersistSetValue(STREAM_SPELLING_KEY, pick)
		log.debug("stream spelling %s (%d of %d)", pick, index, #family)
	end
	return pick
end

-- The `Stream Address` text in dual-queue mode. Composer's value column
-- shows about 75 characters and does not wrap, so this stays short; the
-- commands' address is the `Bridge IP Address` row.
local function stream_address_text(spelling)
	local family = state.stream_family or {}
	if #family > 1 then
		return string.format("%s (own queue, spelling %d of %d)", spelling, family_index(spelling), #family)
	end
	return string.format("%s (own queue, the only spelling)", spelling)
end

-- Why the event stream may not connect now, or nil: keyed_refusal's reasons,
-- then an identity check (with the TLS check) that has not passed.
local function stream_refusal()
	local refusal = keyed_refusal()
	if refusal == nil and state.identity_ok ~= true then
		refusal = "bridge identity not verified yet"
	end
	return refusal
end

-- The Event Stream row while the feed waits for something other than the
-- stream itself: no pairing, no address, a refusal, or the identity check.
-- Late init and an address change write it, so the row never keeps a text
-- from before a restart or from the old address while the check is pending
-- or failing (#236); the stream's own texts replace it once it starts.
local function show_stream_waiting()
	if not connection() then
		return prop("Event Stream", paired() and "Waiting for IP address" or "Not paired")
	end
	local refusal = stream_refusal()
	if refusal then
		prop("Event Stream", "Not connected: " .. refusal)
	end
end

-- What the stream connects with. The stream calls this for every attempt,
-- so each connection gets the next spelling. Every path that starts the
-- stream checks first; this is the last guard for a path added later (diff
-- review 2026-10-25 row 6): nothing keyed to an unverified bridge, after a
-- failed TLS check, with a rejected key, or on a network connection whose
-- own TLS check has not passed (net_gate). The second value is the stream's
-- status text.
-- The stream's transport (docs/raw-stream-design.md §0, #317): a network
-- connection unless the owner chose Web transfer, the C4:url stream of 1.0,
-- or the network connection's TLS check failed in this run (net_gate; the
-- property is left as the owner set it).
local NETSTREAM_TEXT = "%s (network connection, binding " .. tostring(netstream.BINDING or 6001) .. ")"

local function use_netstream()
	return state.net_check ~= "not_pinned"
		and not (Properties and Properties["Event Stream Transport"] == "Web transfer")
end

-- True once the network connection's TLS check lets the key go out on it in this run (net_gate).
local function net_cleared()
	return state.net_check == "pinned" or state.net_check == "accepted"
end

local function stream_connection()
	local refusal = stream_refusal()
	if refusal == nil and use_netstream() and not net_cleared() then
		refusal = "network connection TLS check pending"
	end
	if refusal and refusal ~= "not paired" then
		log.warn("event stream not connected: %s", refusal)
		return nil, "Not connected: " .. refusal
	end
	local conn = connection()
	if conn and use_netstream() then
		-- Off C4:url the address spelling buys nothing: the dotted one.
		state.stream_ip = conn.ip
		conn.stream_ip = conn.ip
		prop("Stream Address", string.format(NETSTREAM_TEXT, conn.ip))
	elseif conn then
		state.stream_ip = next_stream_address(true)
		conn.stream_ip = state.stream_ip
		if dual_queue() then
			prop("Stream Address", stream_address_text(state.stream_ip))
		end
	end
	return conn
end

-- Bounds [code analysis 2026-10-22, M3]: 0 would make the transfer wait for
-- ever (and block every command in single-queue mode); a watchdog shorter
-- than the keepalive interval would reconnect and resync without end.
local TIMEOUT_MIN, TIMEOUT_MAX, WATCHDOG_MIN = 30, 86400, 60

local function stream_timeout()
	local configured = number_property("Stream Timeout (s)", stream.DEFAULT_TIMEOUT)
	configured = math.max(TIMEOUT_MIN, math.min(configured, TIMEOUT_MAX))
	if dual_queue() then
		return configured
	end
	return math.min(configured, SINGLE_QUEUE_TIMEOUT)
end

-- Authenticated request on the dotted address. The registry and the command
-- queue go through this, so they never learn about addresses or keys.
-- Every request that carries the application key goes through here: only
-- to the paired bridge, only once its identity is verified (below), and
-- never with a caller-supplied TLS table (the pinned bundle always applies).
-- The bridge refused the key (HTTP 401/403 on the stream or on a keyed
-- request; the house Bridge Pro answers an unknown key with 403, verified
-- 2026-10-25): stop the stream, say so, and answer every keyed request at
-- once until Pair Bridge succeeds or the address changes (issue #44).
local function lock_key(code)
	if state.key_rejected == code then
		return
	end
	state.key_rejected = code
	log.warn("the bridge rejected the application key (HTTP %d): stream stopped; re-pair with Pair Bridge", code)
	if state.stream then
		state.stream:stop()
	end
	C4:UpdateProperty("Event Stream", string.format("Stopped: key rejected (HTTP %d)", code))
	refresh_status()
	-- The background re-check (owner's answer D8): 5 min, 15 min, 1 h, then
	-- hourly, until the bridge accepts the key again or the driver re-pairs.
	if state.hk then
		state.hk:poke("key_recheck", "error")
	end
end

-- The key is locked only once the bridge at the address proved to be the
-- paired one again, unkeyed (bridge/identity.lua recheck; #490, N-6):
-- another bridge given the address refuses a key it never issued.
local function key_rejected(code)
	code = tonumber(code) or 403
	if state.key_rejected == code then
		return
	end
	state.identity:recheck(function(same)
		if same then
			lock_key(code)
		end
	end)
end

-- A 401/403 to a keyed module request is not proof that the key is gone:
-- which other refusals CLIP v2 answers with 403 is not known [assumed:
-- Signify's error list is behind a login]. One keyed GET of the bridge
-- resource, which any valid key may read, decides; only its own 401/403
-- locks (security review 2026-10-25 finding 4). One at a time, however many
-- refusals arrive; a result for an earlier address or pairing is ignored.
local key_confirm_running = false

local function confirm_key_rejected(code)
	if key_confirm_running or state.key_rejected or keyed_refusal() or state.identity_ok ~= true then
		return
	end
	key_confirm_running = true
	local gen, creds = state.address_gen, state.creds
	log.info("HTTP %d to a keyed request: asking the bridge resource whether the key itself is refused", code)
	http.request({ ip = state.ip, key = creds.key, path = "/clip/v2/resource/bridge", timeout = 10 }, function(r)
		key_confirm_running = false
		if gen ~= state.address_gen or creds ~= state.creds then
			return log.debug("key check for an earlier address or pairing ignored")
		end
		if r.code == 401 or r.code == 403 then
			key_rejected(r.code)
		elseif r.ok then
			log.warn("the bridge refused one request (HTTP %d) but accepts the key: not locked", code)
		end
	end)
end

local function bridge_request(req, callback)
	local refusal = keyed_refusal()
	if refusal then
		return callback({ ok = false, err = refusal, code = refusal == "key rejected" and state.key_rejected or nil })
	end
	if state.identity_ok ~= true then
		return callback({ ok = false, err = "bridge identity not verified yet" })
	end
	-- The GETs sent while a background read runs (an optional task's resync
	-- chain) count against the hourly budget of optional requests
	-- (bridge/housekeeping.lua job.charge; §4 finding 7); nothing is refused.
	if state.charge and (req.method == nil or req.method == "GET") then
		state.charge()
	end
	req.ip = state.ip
	req.key = state.creds.key
	req.tls = nil
	-- Every write here is a person's (commands, recalls, renames): the
	-- background tasks keep 1.5 s clear of the last one (§1.3).
	if req.method ~= nil and req.method ~= "GET" then
		state.last_write_ms = C4:GetTime()
	end
	return http.request(req, function(r)
		if type(r) == "table" and (r.code == 401 or r.code == 403) then
			confirm_key_rejected(r.code)
		end
		-- The link to the bridge (#428 D2 c, f): a 2xx is contact; a transfer
		-- that failed without an HTTP status is trouble, except the local
		-- invalid request path. 429, 5xx and other 4xx are neither.
		if type(r) == "table" and state.link then
			if r.ok then
				state.link:contact()
			elseif r.code == nil and r.err ~= http.INVALID_PATH then
				state.link:trouble()
			end
		end
		callback(r)
	end)
end


-- The project calls (docs/import-design.md §13), wrapped so the modules stay
-- free of C4. Shapes verified on hardware (design.md "Project APIs"):
-- GetDevices wants comma-separated strings; GetBoundConsumerDevices values
-- are driver names, not Composer names.
local project_calls = {
	rooms = function() return C4:GetDevicesByC4iName("roomdevice.c4i") end,
	hierarchy = function() return C4:GetProjectHierarchy() end,
	devices = function(filter) return C4:GetDevices(filter) end,
	bound = function() return C4:GetBoundConsumerDevices(C4:GetDeviceID(), 1) end,
	unbind = function(device_id) C4:Unbind(device_id, 1) end,
	rename = function(proxy_id, name) C4:RenameDevice(proxy_id, name) end,
	display_name = function(id) return C4:GetDeviceDisplayName(id) end,
}

-- "k=v k=v" of a message's params, rid left out, for debug lines.
local function params_text(params)
	local parts = {}
	for k, v in pairs(params or {}) do
		if k ~= "rid" then parts[#parts + 1] = k .. "=" .. tostring(v) end
	end
	table.sort(parts)
	return table.concat(parts, " ")
end

-- Every message to a light, scene or zone-light device. The debug text is
-- built only when it is printed: Lua evaluates the arguments before the
-- call, so it used to cost a table, a sort and a concat per message with
-- Debug Mode off.
local function device_send(id, command, params)
	if log.enabled("debug") then
		log.debug("%s %s -> %d: %s", command, tostring(params and params.rid):sub(1, 8), id, params_text(params))
	end
	-- logCommand (the fifth argument) defaults to true; false keeps Director
	-- from logging every message with its whole parameter table [verified:
	-- API 32_serial_network_device/_19-SendToDevice]. Debug Mode brings it back.
	C4:SendToDevice(id, command, params, false, log.enabled("debug"))
end

local function new_lights()
	return lights_mod.new({
		http = bridge_request,
		send = device_send,
		bridge_id = C4:GetDeviceID(),
		room_id = C4:RoomGetId(),
		log = log,
		now = os.time,
		project = project_calls,
		-- Zone-light devices run the light driver too (docs/zone-light-design.md):
		-- the lights module never adopts, links or messages them. Read live,
		-- since the zone module is created after the lights.
		skip_devices = function()
			return state.zone_lights and state.zone_lights:device_ids() or {}
		end,
		-- The scenes, read live (created after the lights): Set Room Mapping
		-- lists the whole home while it has scenes and counts scene devices
		-- left in other rooms (docs/scene-tracking-design.md P6, S4, S5).
		scenes = function()
			return state.scenes
		end,
		-- The entertainment areas, read live (created after the lights): a
		-- lamp's streaming mode and its label (docs/hdmi-sync-stage1-design.md §4.5).
		entertainment = function()
			return state.entertainment
		end,
	})
end

-- Restore fields for the light queue from a CLIP v2 light PUT body (the
-- entertainment module's put_back, docs/hdmi-sync-stage1-design.md §4.3):
-- the queue takes the fields HUE_SET sends, never a body.
local function restore_fields(body)
	local fields = {}
	if type(body) ~= "table" then
		return fields
	end
	if type(body.on) == "table" then
		fields.on = body.on.on
	end
	if type(body.dimming) == "table" then
		fields.brightness = body.dimming.brightness
	end
	if type(body.color) == "table" and type(body.color.xy) == "table" then
		fields.x, fields.y = body.color.xy.x, body.color.xy.y
	end
	if type(body.color_temperature) == "table" then
		fields.mirek = body.color_temperature.mirek
	end
	-- #602 (PB3, 2026-12-05): the put-back's fade, dynamics.duration, is the
	-- queue's `rate`, which commands.body sends as dynamics.duration again,
	-- on an off body as on an on body.
	if type(body.dynamics) == "table" then
		fields.rate = body.dynamics.duration
	end
	-- #602 (PB3, N2): a gradient's points and an effect that runs ride along
	-- as `extra`, which the light queue's `set` keeps aside and its `send`
	-- puts in the lamp's PUT (carry_extra; bridge/commands.lua keeps only
	-- the fields HUE_SET sends).
	if type(body.gradient) == "table" or type(body.effects) == "table" then
		fields.extra = { gradient = body.gradient, effects = body.effects }
	end
	return fields
end

-- The grouped_light hooks the scenes and the zone lights share: every
-- grouped_light PUT goes through the group queue (one coalescing entry per
-- group, so a "room off" reaching several devices sends one PUT).
local group_hooks = {
	-- Scene OFF / zone light OFF. A scene's keypad tap fades the group out
	-- over `opts.rate` ms, past the request bucket (#421 S-D2, S-D6).
	group_off = function(grouped_light_rid, opts)
		if state.group_queue then
			local fields = { on = false }
			if type(opts) == "table" then
				fields.rate, fields.urgent = opts.rate, opts.urgent
			end
			state.group_queue:set(grouped_light_rid, fields)
			return true
		end
		return false
	end,
	-- Hold-to-dim on a keypad and a scene slider's relative move: bridge/group_hold.lua
	-- decides how each reaches Hue (docs/group-hold-design.md, #249).
	group_dim = function(grouped_light_rid, body, level)
		return state.group_hold ~= nil and state.group_hold:dim(grouped_light_rid, body, level) == true
	end,
	-- Absolute fields on the grouped_light: a scene slider while the group's
	-- level is unknown (docs/scene-dimmer-design.md), every zone light
	-- command (docs/zone-light-design.md Decision 5).
	group_set = function(grouped_light_rid, fields)
		if state.group_queue and type(fields) == "table" then
			-- A zone light's PUTs are clamped to its members' common colour
			-- temperature range (docs/zone-light-design.md Decision 7), not
			-- only on the device side.
			local limits = state.zone_lights and state.zone_lights:limits(grouped_light_rid)
			if limits then
				local sent = state.limits_sent[grouped_light_rid]
				if not (sent and sent.min_dim == limits.min_dim and sent.mirek_min == limits.mirek_min
					and sent.mirek_max == limits.mirek_max) then
					state.limits_sent[grouped_light_rid] = limits
					state.group_queue:limits(grouped_light_rid, limits)
				end
			end
			state.group_queue:set(grouped_light_rid, fields)
			return true
		end
		return false
	end,
}

-- The context the scenes (docs/scenes-design.md §4) and the zone lights
-- (docs/zone-light-design.md) are created with; `extra` adds to it.
local function module_ctx(extra)
	local ctx = {
		http = bridge_request,
		send = device_send,
		bridge_id = C4:GetDeviceID(),
		log = log,
		now = os.time,
		project = project_calls,
		lights = state.lights,
		group_off = group_hooks.group_off,
		group_dim = group_hooks.group_dim,
		group_set = group_hooks.group_set,
		persist_get = function(name) return C4:PersistGetValue(name) end,
		persist_set = function(name, value) C4:PersistSetValue(name, value) end,
	}
	for k, v in pairs(extra or {}) do
		ctx[k] = v
	end
	return ctx
end

-- True when a stream container may change what the Motion Sensors row or
-- Attention shows: battery, reachability, an area's configuration, or a
-- sensor or area switched on or off in the Hue app. Plain motion, light level
-- and temperature updates do not, and they are the frequent ones.
local MOTION_ROW_TYPES = { device_power = true, zigbee_connectivity = true, motion_area_configuration = true }
local MOTION_ENABLED_TYPES = { motion = true, convenience_area_motion = true, security_area_motion = true }

local function motion_rows_changed(container)
	for _, item in ipairs(type(container.data) == "table" and container.data or {}) do
		if type(item) == "table" and (MOTION_ROW_TYPES[item.type]
				or (MOTION_ENABLED_TYPES[item.type] and item.enabled ~= nil)) then
			return true
		end
	end
	return false
end

local function zone_light_device(device_id)
	local id = tonumber(device_id)
	return id ~= nil and state.zone_lights:device_ids()[id] == true
end

local function is_zone_light_rid(rid)
	return rid ~= nil and rid ~= "" and state.zone_lights:is_group(rid) == true
end

-- The owner-facing counts and lists (docs/import-design.md §6).
-- The TLS checks' items, the bridge's own, then the lights' Attention text followed by the
-- scenes', the zone lights', the motion devices' and the names' items.
local function attention_text()
	local items = {}
	if state.tls_verdict == "not_pinned" then
		items[1] = identity_mod.TLS_ATTENTION
	end
	if state.net_check == "not_pinned" then
		items[#items + 1] = netgate_mod.ATTENTION
	end
	for _, item in ipairs(state.away:attention_items()) do
		items[#items + 1] = item
	end
	for _, item in ipairs(state.link and state.link:attention_items() or {}) do
		items[#items + 1] = item
	end
	local text = state.lights:attention()
	if text and text ~= "" and text ~= "None" then
		items[#items + 1] = text
	end
	for _, item in ipairs(state.scenes:attention_items() or {}) do
		items[#items + 1] = item
	end
	for _, item in ipairs(state.zone_lights:attention_items() or {}) do
		items[#items + 1] = item
	end
	if state.motion then
		for _, item in ipairs(state.motion:attention_items() or {}) do
			items[#items + 1] = item
		end
	end
	-- Hue automations acting on Control4 lights (#280, contract §6.4).
	if state.automations then
		for _, item in ipairs(state.automations:attention_items() or {}) do
			items[#items + 1] = item
		end
	end
	-- Names that wait for the bridge, that Hue refused, or that changed in
	-- bulk (bridge/names.lua; each ends in "(Resolve Names)").
	if state.names then
		for _, item in ipairs(state.names:attention() or {}) do
			items[#items + 1] = item
		end
	end
	return #items > 0 and table.concat(items, "; ") or "None"
end

-- List rows (`Room Mappings`, `Lights`, `Scenes`, `Zone Lights`, `Motion
-- Sensors`; bridge/rows.lua): the summary on the row, every item on a line
-- of the drop-down, and a pick in Composer snaps back to the summary.
local function refresh_room_mappings()
	local items, unmapped = state.lights:room_mapping_items()
	if #items == 0 then
		return rows:list("Room Mappings", "None yet (Set Room Mapping makes one)")
	end
	rows:list("Room Mappings", string.format("%d Hue rooms and zones; %d unmapped (open the list to read)",
		#items, unmapped), items)
end

-- A module's summary as the row and its list_items() as the drop-down.
local function show_module_list(name, module)
	rows:list(name, module:summary(), module:list_items())
end

-- Attention, word-wrapped onto its continuation rows like Last Action
-- (#68, contract §1.3: the action hint at the end is never cut; bridge/rows.lua).
local attention_rows = rows:wrapped("Attention", {
	empty = "None",
	on_overflow = function(text)
		-- In full in the Lua output whatever Debug Mode says, as Last Action's overflow (§4 finding 1).
		log.always("Attention: %s", text)
	end,
})

local function refresh_lights_props()
	if not state.zone_lights then
		return -- before late init created the modules
	end
	if state.entertainment then
		prop("Entertainment Areas", state.entertainment:row())
	end
	-- The audit's view is computed from the devices, never stored (#280 D19).
	if state.automations then
		state.automations:evaluate()
	end
	show_module_list("Lights", state.lights)
	local attention = attention_text()
	if attention ~= state.attention_sent then
		state.attention_sent = attention
		attention_rows:show(attention)
	end
	refresh_room_mappings()
	show_module_list("Scenes", state.scenes)
	show_module_list("Zone Lights", state.zone_lights)
	if state.motion then
		show_module_list("Motion Sensors", state.motion)
	end
	if state.automations then
		show_module_list("Hue Automations", state.automations)
	end
end

-- #602 (PB3, N2): a put-back's gradient points and effect (restore_fields'
-- `extra`). bridge/commands.lua keeps only the fields HUE_SET sends, so the
-- light queue's `set` keeps them aside per lamp and its `send` puts them in
-- the lamp's next state PUT (not an off, not a dim), as the put-back's body
-- had them; a later colour or off for the lamp drops them (an asked colour
-- wins alone), and so does the queue's own age limit (commands.MAX_AGE_S).
-- q.extra_of(rid) reads what is kept for a lamp (AC118: the entertainment
-- module's capture of a put-back still queued).
local function carry_extra(q)
	local kept = {}
	local set = q.set
	q.set = function(self, rid, fields)
		if type(fields) == "table" then
			if type(fields.extra) == "table" then
				kept[rid] = { extra = fields.extra, at = C4:GetTime() }
				local f = {}
				for k, v in pairs(fields) do
					if k ~= "extra" then
						f[k] = v
					end
				end
				fields = f
			elseif fields.x ~= nil or fields.y ~= nil or fields.mirek ~= nil or fields.on == false then
				kept[rid] = nil
			end
		end
		return set(self, rid, fields)
	end
	-- The extra kept for `rid` ({ gradient, effects }, the body's shapes), or nil.
	local function extra_of(rid)
		local k = kept[rid]
		if k and C4:GetTime() - k.at > commands.MAX_AGE_S * 1000 then
			kept[rid], k = nil, nil
		end
		return k and k.extra or nil
	end
	q.extra_of = extra_of
	-- The extra for `rid`'s `body`, added to it, or nil.
	return function(rid, body)
		local k = kept[rid]
		if not k or type(body) ~= "table" or body.dimming_delta ~= nil
			or (type(body.on) == "table" and body.on.on == false) then
			return nil
		end
		if not extra_of(rid) then
			return nil
		end
		body.gradient, body.effects = k.extra.gradient, k.extra.effects
		return function()
			if kept[rid] == k then
				kept[rid] = nil
			end
		end
	end
end

local function new_queue()
	local with_extra
	local q = commands.new({
		-- #602 (PB2 (b)): a PUT (a Control4 PUT or a put-back, its gradient and
		-- effect added) is on its way to the lamp from the moment it goes out
		-- until its echo (PUT_SETTLE_S after its answer): a capture taken
		-- meanwhile takes it, in the order it went out, not a view it has not
		-- reached yet (AC118).
		send = function(rid, body, done)
			local carried = with_extra and with_extra(rid, body)
			if state.entertainment then
				pcall(state.entertainment.sending, state.entertainment, rid, body)
			end
			bridge_request({ method = "PUT", path = "/clip/v2/resource/light/" .. rid, body = body }, function(result)
				if type(result) == "table" and result.ok then
					if carried then
						carried()
					end
					if state.entertainment then
						pcall(state.entertainment.sent, state.entertainment, rid, body)
					end
				end
				done(result)
			end)
		end,
		-- A PUT that failed answers the device with the bridge's last word (#428 D8).
		on_undelivered = function(rid)
			if state.lights then
				state.lights:undelivered(rid)
			end
		end,
	})
	with_extra = carry_extra(q)
	return q
end

-- Grouped-light PUTs (scene OFF, dims, levels, zone lights) have their own
-- queue and bucket, separate from the lights': Hue's guidance for groups is
-- about one request a second [verified: Core Concepts], so one a second
-- sustained with a burst of three (a hold's start and stop, a tap after a
-- hold) (docs/zone-light-design.md Decision 9).
local function new_group_queue()
	return commands.new({
		label = "grouped_light",
		rate_per_sec = 1,
		burst = 3,
		send = function(rid, body, done)
			bridge_request({ method = "PUT", path = "/clip/v2/resource/grouped_light/" .. rid, body = body }, done)
		end,
		-- Where a refused dim stop's fallback estimate starts.
		level_of = function(rid)
			return state.scenes and state.scenes.group_level and state.scenes.group_level[rid] or nil
		end,
		-- A grouped_light PUT that failed answers the zone lights and the
		-- scenes on that group with the bridge's last word (#428 D8, D9).
		on_undelivered = function(rid)
			if state.zone_lights then
				state.zone_lights:undelivered(rid)
			end
			if state.scenes then
				state.scenes:undelivered_group(rid)
			end
		end,
	})
end

-- Every module's resync, one GET at a time: at every stream connect, and
-- from Refresh All (#324), which needs no stream. Runs from a timer or an
-- action, never inside a transfer's callbacks. The scenes follow the lights
-- (their catalogue GET is the large one, 351 KB on the house bridge, and
-- their groups and room mappings come from the lights' resync), the zone
-- lights the scenes (their grouped_light GET is small, and the scenes hand
-- theirs on), the motion devices last (their sensors come from the lights'
-- device cache, docs/motion-design.md §4.2); the owner-facing rows are
-- refreshed after the lights and once more after the chain. done(failures)
-- gets the list of "<part>: <error>" texts, empty when every part worked.
local function resync_all(done, tier)
	local failures = {}
	local function note(part, ok, err, sent)
		if ok then
			log.info("%s resync done: %d state messages", part, tonumber(sent) or 0)
		else
			log.warn("%s resync failed: %s", part, tostring(err))
			failures[#failures + 1] = part .. ": " .. tostring(err)
		end
	end
	-- A quick resync (after a silence reconnect, contract §3.1) leaves out the
	-- scene catalogue; the zone lights then read /grouped_light themselves.
	local function scenes_step(cb)
		if tier == "quick" then
			log.info("scene resync skipped (quick resync)")
			return cb(true, nil, 0, nil)
		end
		state.scenes:resync(cb)
	end
	state.lights:resync(function(ok, err, sent)
		note("light", ok, err, sent)
		refresh_lights_props()
		scenes_step(function(sok, serr, ssent, grouped)
			if tier ~= "quick" then
				note("scene", sok, serr, ssent)
			end
			state.zone_lights:resync(function(zok, zerr, zsent)
				note("zone light", zok, zerr, zsent)
				state.motion:resync(function(mok, merr, msent)
					note("motion", mok, merr, msent)
					-- The entertainment areas in both tiers: a sync may have
					-- started or stopped while the stream was down (#514).
					state.entertainment:fetch_all(function(eok)
						note("entertainment area", eok, "the areas could not be read", 0)
						-- The sync boxes hear the areas again (contracts C5).
						if state.syncboxes then
							state.syncboxes:configure_all()
						end
						-- The Hue automations last: the full tier reads them, the
						-- quick tier answers at once (#280 D18).
						state.automations:resync(function(aok, aerr, asent)
							if tier ~= "quick" then
								note("automation", aok, aerr, asent)
							end
							refresh_lights_props()
							if done then
								done(failures)
							end
						end, tier)
					end, tier)
				end)
			end, grouped)
		end)
	end)
end

-- Background tasks (docs/simplify-actions-design.md §1.3, §3.1; the engine
-- is bridge/housekeeping.lua, the tasks are bridge/tasks.lua's, started in
-- start_housekeeping below). The resync chain's GETs go through
-- bridge_request as before, not through the engine's job.http; an optional
-- task's chain charges each GET to its job (state.charge, job.charge), so
-- the hourly budget of optional requests counts it (§4 finding 7).

-- True while a command queue holds work or a person's write went out in the
-- last quiet_ms (the engine's gate, research §3.4).
local function user_active(quiet_ms)
	if (state.queue and state.queue:busy()) or (state.group_queue and state.group_queue:busy()) then
		return true
	end
	return state.last_write_ms ~= nil
		and C4:GetTime() - state.last_write_ms < (quiet_ms or housekeeping.USER_QUIET_MS)
end

-- Ask for a resync; a full one wins over a quick one still waiting.
-- done(ok, text) once, by the run that serves it.
local function want_resync(tier, why, done)
	if state.resync_tier ~= "full" then
		state.resync_tier = tier
	end
	if not state.hk then
		-- Not started yet (cannot happen after late init): as beta 8 did.
		return resync_all(function(failures)
			if done then done(#failures == 0, table.concat(failures, "; ")) end
		end, tier)
	end
	state.hk:poke("resync", why, done)
end

-- The paired bridge away and the event stream down (bridge/away.lua): the
-- measures, the identity check after an outage, the follow-up search for the
-- bridge at a new address (owner's answers D5, D12) and Attention's items.
state.away = away_mod.new({
	state = state,
	paired = paired,
	keyed_refusal = keyed_refusal,
	use_netstream = use_netstream,
	heard_elsewhere = function() return state.bridges_found:heard_elsewhere() end,
	offer = function() state.bridges_found:offer() end,
	refresh = refresh_lights_props,
	refresh_status = refresh_status,
	verify_identity = function(purpose, callback) state.identity:verify(purpose, callback) end,
	log = log,
	now_ms = now_ms,
})

-- The link to the bridge (#428, docs/offline-design.md §3): every Hue device
-- goes offline after OFFLINE_AFTER_S of trouble and back at the first contact.
-- The devices of all four modules, as one set of device ids.
local function link_device_ids()
	local ids = {}
	local function add(registry)
		for _, entry in pairs(registry or {}) do
			if entry.device_id then
				ids[tonumber(entry.device_id) or entry.device_id] = true
			end
		end
	end
	add(state.lights and state.lights.registry)
	add(state.scenes and state.scenes.registry)
	add(state.zone_lights and state.zone_lights.registry)
	add(state.motion and state.motion.registry)
	return ids
end
state.link = link_mod.new({
	state = state,
	paired = paired,
	keyed_refusal = keyed_refusal,
	now_ms = now_ms,
	device_ids = link_device_ids,
	send = device_send,
	refresh = refresh_lights_props,
	log = log,
	clock = function(ms) return state.away:clock(ms) end,
})
state.away.ctx.link = state.link

local function new_stream()
	return (use_netstream() and netstream or stream).new({
		connection = stream_connection,
		tls_checked = net_cleared, -- netstream's own guard (#317); stream.lua ignores it
		abandoned = state.stream_abandoned,
		timeout = stream_timeout(),
		watchdog = math.max(WATCHDOG_MIN, number_property("Stream Watchdog (s)", stream.DEFAULT_WATCHDOG)),
		-- The per-event rewrite of the row ("Connected since …, N containers,
		-- last …") is coalesced; a state change lands at once.
		on_status = function(text, per_event)
			-- Reconnects since the driver started (any stream instance), so
			-- the owner can read the real reconnect rate off the row (#65).
			-- The motion devices say "bridge not answering" while the stream
			-- is down (docs/edge-cases-motion.md §6).
			if not per_event and state.motion and not tostring(text):find("^Connected since") then
				state.motion:on_stream_state(false)
			end
			-- The outage measures (when it began, the reason it began with) and
			-- the identity check after an outage (bridge/away.lua).
			if not per_event then
				state.away:stream_status(text)
			end
			if not per_event and tostring(text):find("^Connected since") then
				state.stream_connects = (state.stream_connects or 0) + 1
				state.stream_started_at = state.stream_started_at or os.date("%m-%d %H:%M")
			end
			local reconnects = math.max(0, (state.stream_connects or 0) - 1)
			if reconnects > 0 and tostring(text):find("^Connected since") then
				text = per_event and string.format("%s; %d reconnect%s", text, reconnects, reconnects == 1 and "" or "s")
					or string.format("%s (%d reconnect%s since %s)", text, reconnects, reconnects == 1 and "" or "s",
						state.stream_started_at)
			end
			if per_event then
				prop_soon("Event Stream", text)
			else
				prop("Event Stream", text)
			end
		end,
		on_key_rejected = function(code)
			key_rejected(code)
		end,
		on_connected = function()
			-- Runs from a timer, never inside the stream's callbacks (see
			-- stream.lua); events may have been missed while reconnecting.
			-- The scenes follow the lights (their catalogue GET is the large
			-- one, 351 KB on the house bridge, and their groups and room
			-- mappings come from the lights' resync), the zone lights the
			-- scenes (their grouped_light GET is small); the owner-facing
			-- rows are refreshed once, after the last of the three.
			log.info("event stream connected; resyncing %d lights", state.lights:count())
			state.motion:on_stream_state(true)
			-- The backoff goes back to its minimum only once this resync
			-- succeeded, not at the bare 200 (#489, N-7).
			local connected = state.stream
			want_resync(state.away:connect_tier(), "connect", function(ok)
				if ok and state.stream == connected then
					connected:resynced()
				end
			end)
		end,
		on_container = function(container)
			-- Fan-out only sends SendToDevice, which is safe inside a C4:url
			-- callback; nothing here starts a transfer. A container that is not
			-- a table is the bridge's or a peer's malformed data (security
			-- review 2026-10-25 finding 6).
			if type(container) ~= "table" then
				return
			end
			state.lights:on_container(container)
			state.entertainment:on_container(container)
			-- An area added, renamed or deleted changes the row with no lamp
			-- changing its mode (rows:prop writes only a changed value).
			prop("Entertainment Areas", state.entertainment:row())
			state.scenes:on_container(container)
			state.zone_lights:on_container(container)
			state.motion:on_container(container)
			state.motion_diag:on_container(container)
			local automations_changed = state.automations and state.automations:on_container(container)
			-- A resource appearing or disappearing changes the counts and the
			-- Attention list; plain updates (state, names) do not, except the
			-- motion devices' battery, reachability and switched-off state,
			-- which Attention lists at once (docs/motion-design.md D5, D6).
			if container.type == "add" or container.type == "delete" or motion_rows_changed(container)
				or automations_changed then
				refresh_lights_props()
			end
			prop_soon("Events Received", state.stream.stats.containers)
			prop_soon("Last Event", state.stream.stats.last_event)
		end,
	})
end

-- Rebuild the stream with the current properties. It is started again if it
-- was running, or if `force` is set and the driver is paired with an IP.
local function restart_stream(force)
	if not state.stream or state.destroyed then
		return
	end
	local was_running = state.stream:running()
	-- A rejected key keeps key_rejected's text, not a bare "Stopped": the address
	-- self-check's 401/403 rebuilds the stream right after writing it (#246).
	state.stream:stop(state.key_rejected and string.format("Stopped: key rejected (HTTP %d)", state.key_rejected))
	state.stream = new_stream()
	if (was_running or force) and keyed_refusal() == nil and state.identity_ok == true then
		state.stream:start()
	end
end

-- The bridge's model, name and firmware rows (docs/bridge-compat-design.md
-- Decision 3), from a /api/0/config answer or a pairing probe. The model is
-- kept for Bridges Found too: a pairing made before 1.1 stored none, so the
-- stored credentials alone left its summary "Paired with  at ..." (dev 467).
-- Every text the bridge (or a peer at its address) gives goes through
-- util.display_name: no control characters, at most 100 characters
-- (security review 2026-10-25 finding 8; 2026-11-13 C-4, #489).
local function show_bridge_info(info)
	state.bridge_model = info.model ~= nil and util.display_name(info.model) or nil
	prop("Bridge Model", util.display_name(config.model_label(state.bridge_model)))
	state.bridges_found:show() -- its summary names the model
	prop("Bridge Name", util.display_name(info.name))
	state.bridge_firmware = util.display_name(config.firmware_label(info.sw_version, info.api_version))
	prop("Bridge Firmware", state.bridge_firmware)
	if config.firmware_check(info.sw_version) == "old" then
		log.warn("bridge firmware %s is older than %d: the CLIP v2 API may be missing",
			util.echo(info.sw_version, util.LOG_MAX), config.MIN_FIRMWARE)
	end
end

-- The bridge's identity, checked without the key before any request carries
-- it, with the TLS self-check inside (bridge/identity.lua): until it passes
-- for this address nothing keyed is sent.
state.identity = identity_mod.new({
	state = state,
	paired = paired,
	prop = prop,
	show_bridge_info = show_bridge_info,
	refresh_status = refresh_status,
	show_stream_waiting = show_stream_waiting,
	show_attention = function(text) attention_rows:show(text) end,
	away = state.away,
	log = log,
})

-- The TLS check of the network connection (#317, bridge/netgate.lua over
-- bridge/netcheck.lua): before the event stream's first keyed connect on a
-- network connection in a run; its answer holds for the run
-- (state.net_check), and not_pinned moves the stream to Web transfer.
local net_gate = netgate_mod.new({
	state = state,
	prop = prop,
	refresh = refresh_lights_props,
	log = log,
})

-- Decide which spellings of the bridge address the stream uses (docs/design.md,
-- "Two ways to keep commands flowing" and "Stream address rotation"). Director
-- queues C4:url transfers per host text, so zero-padded spellings give the
-- stream its own queues, one per connection, rotating so a reconnect never
-- waits for the transfer it replaced. The self-check uses a spelling no
-- stream ever takes, so it can never queue behind a stream or an abandoned
-- one. Calls back when done; until then the stream must not be started.
local function choose_stream_address(callback)
	if state.destroyed then
		return -- a callback of unloaded code (see OnDriverDestroyed)
	end
	local gen = state.address_gen
	local check_ip = altaddr.for_check(state.ip)
	local family = altaddr.stream_family(state.ip)
	local function single(reason, detail)
		state.stream_family = nil
		state.stream_ip = state.ip
		prop("Stream Address", string.format("%s (shared queue with commands: %s)", state.ip, reason))
		log.warn("stream shares the command queue: %s%s; stream timeout capped at %d s", reason,
			detail and (" (" .. detail .. ")") or "", SINGLE_QUEUE_TIMEOUT)
		callback()
	end
	if not paired() then
		return single("not paired")
	end
	local refusal = keyed_refusal()
	if refusal then
		return log.info("stream address not chosen: %s", refusal) -- Status says why
	end
	if state.identity_ok ~= true then
		return state.identity:verify("stream", function(ok)
			if ok then
				choose_stream_address(callback)
			elseif state.link then
				-- An unsupported model fails without a Status refresh: count it (#428 E11).
				state.link:evaluate()
			end
		end)
	end
	if use_netstream() then
		if not net_cleared() then
			-- The network connection's own TLS check first (#317, bridge/netgate.lua).
			return net_gate:run(function() choose_stream_address(callback) end)
		end
		-- No queue to share off C4:url (#317): no spelling, no self-check.
		state.stream_family = nil
		state.stream_ip = state.ip
		prop("Stream Address", string.format(NETSTREAM_TEXT, state.ip))
		return callback()
	end
	if not family or not check_ip then
		return single("no octet below 8 to pad")
	end
	http.request({ ip = check_ip, key = state.creds.key, path = "/clip/v2/resource/bridge", timeout = 10 }, function(r)
		if gen ~= state.address_gen then
			return log.debug("stream address check for an earlier address ignored")
		end
		if r.code == 401 or r.code == 403 then
			key_rejected(r.code)
			return callback()
		end
		if r.ok then
			state.stream_family = family
			state.stream_ip = next_stream_address(false)
			prop("Stream Address", stream_address_text(state.stream_ip))
			log.info("stream will use %s, rotating over %d spelling(s); self-check via %s OK",
				state.stream_ip, #family, check_ip)
			callback()
		else
			single("self-check failed", "via " .. check_ip .. ": " .. tostring(r.err))
		end
	end)
end

-- Properties ---------------------------------------------------------------

-- Director answers the version lookup with nothing at the first init of a
-- device created by AddDevice [hardware 2026-10-24, device 1166], so the
-- build's own stamp (common/build_version.lua, tools/build.sh) is the fallback.
local build_version_ok, build_version = pcall(require, "common.build_version")
local function driver_version()
	local v = C4:GetDriverConfigInfo("version")
	if v == nil or tostring(v) == "" then
		v = build_version_ok and tostring(build_version) or ""
	end
	return v
end

-- Director fills a new device's property table late: at the first init of
-- a device created by AddDevice the replay of the properties reaches no
-- handler [hardware 2026-10-24, devices 1166 and 1168], so late init writes
-- the read-only row itself (it has no property handler) and looks again
-- twice while it is empty.
local version_timer = nil

local function show_driver_version(attempt)
	if version_timer then
		version_timer:Cancel()
		version_timer = nil
	end
	local v = driver_version()
	-- A dev build says so (#492 I-4): "<build>-dev"; the version itself stays
	-- the number (driver_version, which the names migration also reads).
	prop("Driver Version", (v ~= "" and build.kind == "dev") and (v .. "-dev") or v)
	if v == "" and attempt < 3 then
		version_timer = C4:SetTimer(5000 * attempt, function()
			version_timer = nil
			show_driver_version(attempt + 1)
		end)
	end
end

-- Debug Mode's handler is below, after Last Action (debug_mode, #493).

dispatch.properties["Bridge_IP_Address"] = function(value)
	local ip, err = config.parse_ipv4(value)
	if not ip and value ~= "" then
		log.warn("ignoring bridge IP %q: %s", value, err)
	end
	local changed = ip ~= state.ip
	-- Whether the feed is wanted at a new address, from what it did at the
	-- old one (read before the old address's state is dropped below):
	-- running, stopped only while the address was invalid, never started
	-- because the identity check had not passed, about to start (its address
	-- check had not answered), or stopped by a rejected key, a stop the new
	-- address ends (#236). A feed the owner stopped with Disconnect Event
	-- Stream stays stopped.
	local wanted = (state.stream and state.stream:running()) or state.stream_paused_by_address
		or state.identity_ok ~= true or state.stream_ip == nil or state.key_rejected ~= nil
	state.ip = ip
	if changed then
		-- Everything learnt about the old address goes; the checks run afresh,
		-- and until they pass Status does not read "Paired" (#236).
		state.address_gen = state.address_gen + 1
		if state.hk then
			state.hk:reset(state.address_gen)
		end
		state.away:reset() -- the new address gets its own identity check below
		state.key_rejected = nil
		state.tls_verdict = nil
		state.identity_ok = nil
		state.identity_text = nil
	end
	refresh_status()
	if changed and state.late_init_done then
		state.stream_ip = nil
		state.stream_family = nil
		state.identity:reset()
		net_gate:reset() -- a probe of the old address; the run's verdict stays
		if ip and paired() then
			credentials.save_ip(ip)
			state.creds.ip = ip
			state.stream_paused_by_address = nil
			if state.stream then state.stream:stop() end
			-- The feed comes back by itself once the bridge at the new address
			-- passes the identity check; until then the row says so.
			if wanted then
				show_stream_waiting()
			end
			choose_stream_address(function() restart_stream(wanted) end)
		else
			state.stream_paused_by_address = (state.stream and state.stream:running()) or nil
			restart_stream()
		end
		-- A driver that was never paired opens the pairing window as soon as
		-- an address is entered (contract §1.2, action 1).
		if ip and not paired() and not (state.creds and state.creds.bridge_id) and not state.pair_until then
			dispatch.commands["Pair_Bridge"]()
		end
		-- Bridges Found names the address: the paired summary, and the
		-- networks of the offered search (§4 finding 12).
		state.bridges_found:show()
	end
end

dispatch.properties["Stream_Timeout_(s)"] = function()
	if state.late_init_done then restart_stream() end
end

dispatch.properties["Event_Stream_Transport"] = function()
	if state.late_init_done then
		net_gate:reset() -- a probe in flight served the previous choice; its answer would restart the stream twice
		choose_stream_address(function() restart_stream(true) end)
	end
end

dispatch.properties["Stream_Watchdog_(s)"] = function()
	if state.late_init_done then restart_stream() end
end


-- Actions ------------------------------------------------------------------

-- Pair Bridge waits up to two minutes for the link button (contract §1.2,
-- action 1; bridge/pair_window.lua), asking for the key again every 3 s
-- while Status counts down.
local pair_window = pair_window_mod.new({
	state = state,
	prop = prop,
	show_bridge_info = show_bridge_info,
	log = log,
	on_paired = function(creds)
		local previous_id = state.creds and state.creds.bridge_id
		-- Use the in-memory result: the store writes on its own thread
		-- and may not return the value yet.
		state.creds = creds
		state.key_rejected = nil
		-- The identity check runs afresh (choose_stream_address below) unless it
		-- passed for this very bridge: a failure text (an unreachable bridge,
		-- say) is stale now that the bridge answered, and a check of the bridge
		-- paired before (a late answer after Forget Pairing) proves nothing for
		-- this one. Status reads "Checking the bridge ..." meanwhile.
		if state.identity_ok ~= true or previous_id ~= creds.bridge_id then
			state.identity_ok = nil
			state.identity_text = nil
		end
		prop("Bridge Model", config.model_label(creds.model))
		refresh_status()
		-- Bridges Found reads "Paired with ..." at once, and the first-load
		-- searches end (§4 finding 2).
		state.bridges_found:paired()
		show_stream_waiting() -- not "Not paired" while the new pairing's checks run
		choose_stream_address(function() restart_stream(true) end)
	end,
})

dispatch.commands["Pair_Bridge"] = function()
	pair_window:open()
end

-- GET /clip/v2/resource/bridge with the key via `host` (the dotted address;
-- dev builds may pass another spelling, see bridge/devtools.lua), then the
-- application-layer identity check described in docs/design.md.
-- Gated like every keyed request (security review 2026-10-25 finding 1):
-- refused after a failed TLS check, and sent only once the unkeyed identity
-- check has passed, so a different bridge at the address is reported from
-- /api/0/config without the key. A rejected key does not stop it: a 200 with
-- the paired bridge id is how the key is shown to work again, which clears
-- the lock and starts the stream (finding 4).
-- The bridge accepts the key again (Test Connection, or the background
-- re-check of D8): the lock goes and the stream starts again.
local function key_accepted_again()
	state.key_rejected = nil
	refresh_status()
	if state.stream_ip then
		restart_stream(true)
	else
		choose_stream_address(function() restart_stream(true) end)
	end
end

-- The background key re-check (owner's answer D8): one keyed GET of the
-- bridge resource, which any valid key may read, sent although the key is
-- locked (the lock is what it tests), only after the identity check passed
-- (the task's guards), and once the bridge at the address showed the paired
-- id again, unkeyed (identity:recheck; #490, N-6): a bridge that took the
-- address since is never sent the key. done(ok, text, cleared): cleared
-- when this check lifted the lock.
local function recheck_key(done)
	if not state.key_rejected then
		return done(true, "the key is not rejected")
	end
	local gen, creds = state.address_gen, state.creds
	state.identity:recheck(function(same)
		if gen ~= state.address_gen or creds ~= state.creds then
			return done(false, "cancelled: the address or the pairing changed")
		end
		if not same then
			return done(false, "the bridge at the address is not the paired one; the key was not sent")
		end
		http.request({ ip = state.ip, key = creds.key, path = "/clip/v2/resource/bridge", timeout = 10 }, function(r)
			if gen ~= state.address_gen or creds ~= state.creds then
				return done(false, "cancelled: the address or the pairing changed")
			end
			if r.code == 401 or r.code == 403 then
				return done(false, string.format("the bridge still refuses the key (HTTP %d)", r.code))
			elseif not r.ok then
				return done(false, "no answer: " .. tostring(r.err))
			end
			local item = r.json and r.json.data and r.json.data[1] or {}
			local reported = config.normalise_bridge_id(item.bridge_id)
			if reported and reported ~= creds.bridge_id then
				return done(false, string.format("the bridge reports ID %s, expected %s", reported, creds.bridge_id))
			end
			if state.key_rejected then
				log.warn("key re-check: the bridge accepts the key again; key-rejected lock cleared, stream restarting")
				key_accepted_again()
				return done(true, "the bridge accepts the key again", true)
			end
			done(true, "the bridge accepts the key")
		end)
	end)
end

local function test_connection(host)
	local refusal = keyed_refusal(true)
	if refusal == "not paired" then
		prop("Status", "Not paired")
		return
	end
	if refusal then
		prop("Status", "Test refused: " .. refusal .. "; nothing is sent (see Attention)")
		return
	end
	if state.identity_ok ~= true then
		prop("Status", "Testing: checking the bridge identity first")
		return state.identity:verify("test", function(ok)
			if ok then
				test_connection(host)
			end
		end)
	end
	prop("Status", "Testing: GET /clip/v2/resource/bridge via " .. host)
	local started = os.time()
	http.request({ ip = host, key = state.creds.key, path = "/clip/v2/resource/bridge" }, function(r)
		local secs = os.time() - started
		log.always("Test Connection via %s: %s after %d s", host, r.ok and "OK" or tostring(r.err), secs)
		if not r.ok then
			if r.code == 401 or r.code == 403 then
				key_rejected(r.code)
				prop("Status", "Test failed: key rejected (HTTP " .. r.code .. "). Re-pair with Pair Bridge")
			else
				prop("Status", "Test failed: " .. tostring(r.err))
			end
			return
		end
		-- [assumed] the bridge resource carries bridge_id; used as the
		-- application-layer identity check described in docs/design.md.
		local item = r.json and r.json.data and r.json.data[1] or {}
		local reported = config.normalise_bridge_id(item.bridge_id)
		if reported and reported ~= state.creds.bridge_id then
			prop("Status", string.format("Test failed: bridge reports ID %s, expected %s",
				reported, state.creds.bridge_id))
			return
		end
		if state.key_rejected then
			log.warn("Test Connection: the bridge accepts the key again; key-rejected lock cleared, stream restarting")
			key_accepted_again()
		end
		prop("Status", string.format("Test OK: HTTP 200 via %s in %d s, bridge %s", host, secs,
			tostring(reported or state.creds.bridge_id)))
	end)
end

-- What Diagnostics' first five entries run (actions.DIAGNOSTICS: TEST,
-- REFRESH, CONNECT, DISCONNECT, MOTION_LOG), each defined with its topic
-- below. They were beta 8's Test Connection, Refresh All, Connect and
-- Disconnect Event Stream and Log Motion Diagnostics, whose names answered
-- as hidden aliases until 2.0; 2.0 removes them, as announced (O15, #514,
-- docs/hdmi-sync-stage1-design.md §1), so they left dispatch.commands. One
-- table, so the main chunk keeps its locals (tools/lua_limits.py).
local diagnose = {}

function diagnose.test()
	test_connection(state.ip)
end

-- Owner actions (docs/import-design.md §6): every click writes its result to
-- Last Action and refreshes the counts. The pickers are CUSTOM_SELECT lists
-- built on demand by the global functions below [verified: FUND 12.3].

-- A long result is word-wrapped onto `Last Action` and the rows `Last
-- Action (2)` … `(6)` (bridge/rows.lua); rows not in use are hidden.
-- Nothing to click, nothing editable (issue #68).
local last_action_rows = rows:wrapped("Last Action")

local function last_action(text)
	text = tostring(text == nil and "" or text)
	log.always("%s", text)
	last_action_rows:show(text)
	refresh_lights_props()
end

-- Debug Mode turns itself Off 8 hours after it was turned On (security
-- review 2026-11-13 C-5, #493): while On, every message to a device goes
-- into Director's log with its parameters (device_send). The deadline, not a
-- timer, is what is kept (C4:GetTime ms in the store), so a restart keeps
-- the time that is left; one that passed meanwhile turns it Off at late
-- init. Turning it Off clears the deadline, so On again starts 8 new hours.
-- The timer is armed from late init on: C4:SetTimer may not be called in
-- OnDriverInit [verified: API 34_timer/_1-SetTimer]. Writing the row with
-- C4:UpdateProperty calls no OnPropertyChanged [verified: API
-- 24_properties/_3-OnPropertyChanged].
local debug_mode = {
	MAX_MS = 8 * 3600 * 1000,
	KEY = "debug_mode_until", -- as the devices keep theirs (src/common/device.lua)
	OFF_TEXT = "Debug Mode turned itself Off after 8 hours", -- the devices' text too
	timer = nil,
	ready = false, -- late init has begun
}

function debug_mode.cancel()
	if debug_mode.timer then
		debug_mode.timer:Cancel()
		debug_mode.timer = nil
	end
end

function debug_mode.expire()
	debug_mode.cancel()
	C4:PersistDeleteValue(debug_mode.KEY)
	log.set_debug(false)
	prop("Debug Mode", "Off")
	last_action(debug_mode.OFF_TEXT)
end

-- The stored deadline, or a new one 8 hours from now when there is none, it
-- is no time (num.timestamp), or it lies further ahead than 8 hours (a clock
-- set back); then the timer for what is left.
function debug_mode.arm()
	local num = require("common.num")
	debug_mode.cancel()
	local now = now_ms()
	local deadline = num.finite(C4:PersistGetValue(debug_mode.KEY))
	if not (deadline and num.timestamp(deadline / 1000)) or deadline - now > debug_mode.MAX_MS then
		deadline = now + debug_mode.MAX_MS
		C4:PersistSetValue(debug_mode.KEY, deadline)
	end
	if deadline - now < 1 then
		return debug_mode.expire()
	end
	log.always("Debug Mode is On until %s, then turns itself Off", state.away:clock(deadline))
	debug_mode.timer = C4:SetTimer(deadline - now, function()
		debug_mode.timer = nil
		debug_mode.expire()
	end)
end

-- After A Sync Ends (O11) is read when a sync ends; nothing to do now. Since
-- #602 (2026-12-05) both values refuse a command to a streaming lamp, so the
-- devices hear nothing new (AC124).
dispatch.properties["After_A_Sync_Ends"] = function(value)
	log.info("After A Sync Ends: %s", util.echo(value, 40))
end

dispatch.properties["Debug_Mode"] = function(value)
	local on = value == "On"
	log.set_debug(on)
	if not on then
		debug_mode.cancel()
		C4:PersistDeleteValue(debug_mode.KEY)
	elseif debug_mode.ready then
		debug_mode.arm()
	end
end

-- The lists are read-only in Composer; should a pick still arrive, the row
-- goes back to its summary (only when it left it, so this cannot loop).
local function list_pick(name)
	return function(value)
		if state.late_init_done and rows:list_moved(name, value) then
			refresh_lights_props()
		end
	end
end
dispatch.properties["Room_Mappings"] = list_pick("Room Mappings")
dispatch.properties["Lights"] = list_pick("Lights")
dispatch.properties["Scenes"] = list_pick("Scenes")
dispatch.properties["Zone_Lights"] = list_pick("Zone Lights")
dispatch.properties["Motion_Sensors"] = list_pick("Motion Sensors")
dispatch.properties["Hue_Automations"] = list_pick("Hue Automations")

-- False, with the reason in Last Action, when an action cannot run.
local function can()
	if not connection() then
		last_action("Not paired")
		return false
	end
	return true
end

-- A picker value, or nil for the empty-list entry and a missing param.
local function selection(params, name)
	local value = params and params[name]
	if value == nil or value == "" then
		return nil
	end
	return tostring(value)
end

-- A module's picker list, or the one explanatory entry when the list raised
-- or the module does not exist yet (Composer may open a list before late init).
local function picker(module, method, ...)
	if module then
		local ok, list = pcall(module[method], module, ...)
		if ok and type(list) == "table" then
			return list
		end
		log.warn("%s: %s", method, tostring(list))
		return { { text = "(error building the list; see Lua output)", value = "" } }
	end
	return { { text = "(not ready yet; open the list again)", value = "" } }
end

-- Set Room Mapping's two pickers (driver.xml). The other actions' pickers
-- (AddFromHueList, RoomList, LinkDeviceList, LinkTargetList,
-- ForgetDeviceList, ResolveNamesList, DiagnosticsList) are defined with the
-- 1.2 actions below.
function HueRoomList() return picker(state.lights, "picker_hue_rooms") end
function MappingTargetList() return picker(state.lights, "picker_rooms", "mapping") end

-- Entries created before proxy ids were recorded get theirs from the proxy's
-- binding: the light_v2 proxy is the bound consumer of the protocol driver's
-- binding 5001 [verified: hardware]. Renames need it (Composer shows the proxy).
local function fill_proxy_ids()
	local filled = 0
	for rid, entry in pairs(state.lights.registry) do
		if not entry.proxy_id and entry.device_id then
			local consumers = C4:GetBoundConsumerDevices(entry.device_id, 5001)
			local proxy = type(consumers) == "table" and next(consumers) or nil
			if proxy then
				entry.proxy_id = proxy
				filled = filled + 1
				log.debug("proxy id %s recorded for %s", tostring(proxy), rid:sub(1, 8))
			end
		end
	end
	if filled > 0 then
		state.lights:save()
	end
	-- The motion devices too: the contact proxy is the consumer of 5001 the
	-- same way (docs/motion-design.md §2.1); one adopted through a hello or
	-- Link Device has no proxy id yet.
	local motion_filled = 0
	for _, entry in pairs(state.motion and state.motion.registry or {}) do
		if type(entry) == "table" and not entry.proxy_id and entry.device_id then
			local consumers = C4:GetBoundConsumerDevices(entry.device_id, 5001)
			local proxy = type(consumers) == "table" and next(consumers) or nil
			if proxy then
				entry.proxy_id = proxy
				motion_filled = motion_filled + 1
			end
		end
	end
	if motion_filled > 0 then
		state.motion:save()
	end
	return filled + motion_filled
end

dispatch.commands["Set_Room_Mapping"] = function(params)
	if not can() then return end
	local group, target = selection(params, "Hue Room"), selection(params, "Room")
	if not group then
		return last_action("Not mapped: pick a Hue room first")
	end
	local room_id = nil
	if target ~= "none" then
		room_id = tonumber(target)
		if not room_id then
			return last_action("Not mapped: pick a Control4 room or (no mapping)")
		end
	end
	local _, text = state.lights:set_room_mapping(group, room_id)
	last_action(text)
end

-- From a light (or zone light) being deleted in Composer (docs/import-design.md §4).
dispatch.commands["HUE_GOODBYE"] = function(params)
	params = params or {}
	-- Its load groups and its unsent batch entries go first, while its rid
	-- still resolves: a deleted device commands nothing (#435 E7).
	state.load_groups:forget_device(params.device_id)
	if zone_light_device(params.device_id) then
		state.zone_lights:goodbye(params)
	else
		state.lights:goodbye(params)
	end
	refresh_lights_props()
end

-- From a light's (or zone light's) Forget This Light action.
dispatch.commands["HUE_FORGET"] = function(params)
	params = params or {}
	if zone_light_device(params.device_id) then
		local _, text = state.zone_lights:forget_request(params)
		return last_action(text)
	end
	if can() then
		local _, text = state.lights:forget_request(params)
		last_action(text)
	end
end

-- Motion (docs/motion-design.md §4.4) ----------------------------------------

-- Diagnostics' "Log motion diagnostics (10 minutes)".
function diagnose.motion_log()
	if not can() then return end
	state.motion_diag:run(function(_, text) last_action(text) end)
end

dispatch.commands["HUE_MOTION_HELLO"] = function(params)
	params = params or {}
	-- The link first, so the device knows before its state (#428 D4).
	state.link:tell(util.positive(params.device_id)) -- a finite id (#486)
	if not state.motion:hello(params) then
		log.debug("HUE_MOTION_HELLO from unregistered motion device %q (device %s)", tostring(params.rid),
			util.echo(params.device_id, 40))
	end
end

dispatch.commands["HUE_MOTION_GOODBYE"] = function(params)
	state.motion:goodbye(params or {})
	refresh_lights_props()
end

-- #613 (2.2 step 5, DD28): a box's call that moved it off an area (its
-- Forget Pairing's goodbye, a hello or STATE naming another area, an unbind)
-- drops the room state held for the area it left, nothing sent; the area no
-- other box names any more. A message that names no area is a move only when
-- it names a bridge (a read that found no area): a box driver's late-init
-- hello, before its first read, names neither, and is no area change.
-- A function, so the main chunk keeps its locals.
local function syncbox_call(method, ...)
	local sb = state.syncboxes
	if not sb then
		return nil
	end
	local before = {}
	for id, box in pairs(sb.by_device or {}) do
		before[id] = box.area_id
	end
	local result = sb[method](sb, ...)
	local ent = state.entertainment
	if ent then
		local named = {}
		for _, box in pairs(sb.by_device or {}) do
			if box.area_id then named[box.area_id] = true end
		end
		for id, area_id in pairs(before) do
			local box = sb.by_device[id]
			local left = not box or (box.area_id ~= area_id and (box.area_id ~= nil or box.bridge_id ~= nil))
			if not named[area_id] and left then
				local ok, err = pcall(ent.session_forget, ent, area_id)
				if not ok then log.warn("entertainment: session_forget failed: %s", tostring(err)) end
			end
		end
	end
	return result
end

-- Hue Sync Boxes (contracts C5): a box's hello and goodbye, answered only for a
-- device bound on connection 2 (bridge/syncboxes.lua).
dispatch.commands["HUE_SYNCBOX_HELLO"] = function(params)
	syncbox_call("hello", params)
end

dispatch.commands["HUE_SYNCBOX_GOODBYE"] = function(params)
	syncbox_call("goodbye", params)
end

-- A box's sync state (stage 4, #568): which bound box streams, for the stream
-- label (contracts C7) and research W10's guard.
dispatch.commands["HUE_SYNCBOX_STATE"] = function(params)
	syncbox_call("state", params)
end

-- #613 (5.6, 5.7): the box's room or click event. bridge/syncboxes.lua checks
-- it (STOP_AREA's identity rules and session.accept's timing) and hands an
-- accepted one to the entertainment module's session_event (deps.on_room); its
-- answer is not acted on again. Not queued before late init (EARLY_QUEUED):
-- a capture needs live state, and a return that early has nothing to return.
dispatch.commands["HUE_SYNCBOX_ROOM"] = function(params)
	if state.syncboxes then state.syncboxes:room_event(params) end
end

-- The take-over (O12, contracts C5): the bridge stops an area's stream with its
-- own key for a bound box, never for one a box of this project syncs to (W10).
dispatch.commands["HUE_SYNCBOX_STOP_AREA"] = function(params)
	if state.syncboxes then state.syncboxes:stop_area(params) end
end

dispatch.commands["HUE_MOTION_FORGET"] = function(params)
	local _, text = state.motion:forget_request(params or {})
	last_action(text)
	refresh_lights_props()
end

-- Diagnostics' "Read everything from the bridge now" (Refresh All, #324):
-- every list read from the bridge now, stream or not.
function diagnose.refresh()
	if not can() then return end
	want_resync("full", "click", function(ok, text)
		if ok then
			last_action(string.format("Refreshed from the bridge: Lights: %s | Scenes: %s | Zone lights: %s | Motion: %s",
				tostring(state.lights:summary()), tostring(state.scenes:summary()),
				tostring(state.zone_lights:summary()), tostring(state.motion:summary())))
		else
			last_action("Read everything from the bridge: " .. tostring(text))
		end
	end)
end

-- Scenes (docs/scenes-design.md) ---------------------------------------------

-- Messages from scene devices (docs/scenes-design.md §2).
dispatch.commands["HUE_SCENE_HELLO"] = function(params)
	params = params or {}
	-- The link first, so the device knows before its state (#428 D4).
	state.link:tell(util.positive(params.device_id)) -- a finite id (#486)
	-- hello(rid, params): the rid is a separate argument, as for lights.
	if not state.scenes:hello(params.rid or "", params) then
		log.debug("HUE_SCENE_HELLO not answered for %q (device %s)", tostring(params.rid), util.echo(params.device_id, 40))
	end
end

-- #602 (docs/syncbox-awake-design.md PB2 (b), PB11, PB13): a Control4
-- command for lamp `rid` told to the entertainment module, `word` its light
-- fields, { scene = rid }, or nil (a hold, a dim, a level), `how` as
-- entertainment:asked takes it ("group" for a Hue Scene's command that went
-- to Hue, "refused" for one that never did, nil for a light command); with
-- `scene`, for each lamp of that Hue Scene's room or zone instead (every lamp
-- the lights module models for the bridge_home). pcall-wrapped: a failure is
-- logged and changes nothing else.
local function note_asked(rid, word, scene, how)
	local ent = state.entertainment
	if not ent then
		return
	end
	local lamps = { [rid or ""] = true }
	if scene then
		local group_rid = state.scenes and state.scenes:group_rid_of(scene)
		local group = group_rid and state.scenes:group_lamps(group_rid, {}) or { set = {} }
		lamps = group.all and (state.lights and state.lights.models or {}) or group.set or {}
	end
	for light_rid in pairs(lamps) do
		local ok, err = pcall(ent.asked, ent, light_rid, word, how)
		if not ok then
			log.warn("entertainment asked failed: %s", tostring(err))
		end
	end
end

-- A Hue Scene's recall, off, dim or level as before; #602 (PB11, PB13): a
-- command the scenes module took is noted for each lamp of the scene's room
-- or zone (the recall as { scene = rid }, the off as { on = false }, a dim or
-- a level with no word: not carried). A recall during a sync is sent as
-- before and overridden at the end on the lamps that streamed (PB14).
dispatch.commands["HUE_SCENE_RECALL"] = function(params)
	local p = params or {}
	if state.scenes:recall(p) then
		note_asked(nil, { scene = p.rid }, p.rid, "group")
	end
end

dispatch.commands["HUE_SCENE_OFF"] = function(params)
	local p = params or {}
	if state.scenes:off(p) then
		note_asked(nil, { on = false }, p.rid, "group")
	end
end

dispatch.commands["HUE_SCENE_DIM"] = function(params)
	local p = params or {}
	if state.scenes:dim(p) then
		note_asked(nil, nil, p.rid, "group")
	end
end

dispatch.commands["HUE_SCENE_LEVEL"] = function(params)
	local p = params or {}
	if state.scenes:level(p) then
		note_asked(nil, nil, p.rid, "group")
	end
end

dispatch.commands["HUE_SCENE_GOODBYE"] = function(params)
	state.scenes:goodbye(params or {})
	refresh_lights_props()
end

dispatch.commands["HUE_SCENE_FORGET"] = function(params)
	if can() then
		local _, text = state.scenes:forget_request(params or {})
		last_action(text)
	end
end

-- The light's limits go to the command queue only when they changed: a
-- slider tick used to build three tables per light for nothing
-- (docs/reviews/efficiency-2026-10-24.md R4).
local function set_light_limits(rid)
	local limits = state.lights:limits(rid) or {}
	local sent = state.limits_sent[rid]
	if sent and sent.min_dim == limits.min_dim and sent.mirek_min == limits.mirek_min
		and sent.mirek_max == limits.mirek_max then
		return
	end
	state.limits_sent[rid] = { min_dim = limits.min_dim, mirek_min = limits.mirek_min, mirek_max = limits.mirek_max }
	state.queue:limits(rid, limits)
end

-- From a light driver: a proxy command mapped to Hue fields (strings).
-- Control4 load groups (#435, docs/load-groups-design.md §6.9): a request a
-- group command caused carries `group`, the GROUP ID (D5), and goes into that
-- group's batch (bridge/load_groups.lua, D7 to D10), which sends it at its
-- close through the same paths as below. Any other request first sends that
-- light's entry of an open batch alone, so a group request never lands after
-- the light's own (D11). A tagged request the batching refuses (a GROUP ID
-- that is no positive integer) is an untagged one.
-- Only a linked light is set (#485 D-2, lights:linked_entry): a gone or
-- unbound entry's device is not the one asking. Every number is a finite
-- one (#486, common/num.lua); the queue clamps it into range
-- (bridge/commands.lua).
dispatch.commands["HUE_SET"] = function(params)
	params = params or {}
	local rid = params.rid
	if is_zone_light_rid(rid) then
		if params.group ~= nil and state.load_groups:command("set", params, "zone") then
			return
		end
		state.load_groups:release(rid)
		return state.zone_lights:set(params)
	end
	local linked, why = state.lights:linked_entry(rid)
	if not linked then
		return log.warn("HUE_SET for %s light %s", why, util.echo(rid, util.LOG_MAX))
	end
	-- As bridge/load_groups.lua's set_fields maps them for a batch (#435):
	-- finite numbers only, and `urgent` for a keypad tap's start, or a tap
	-- stop sent as a level, which goes out at once, past the request bucket
	-- (#421 D12, commands.urgent).
	local fields = load_groups_mod.set_fields(params)
	local streaming = state.lights:is_streaming(rid)
	-- #602 (PB2 (b), PB11, PB13): noted for the lamp, its light fields only
	-- (no rate, urgent or group), whether it is sent, batched or refused (a
	-- refused one never reaches Hue: no echo of it can follow); a load group's
	-- request for a streaming member among them. The load groups' own hooks
	-- note nothing: every request they send passed through here first.
	note_asked(rid, { on = fields.on, brightness = fields.brightness, x = fields.x, y = fields.y, mirek = fields.mirek },
		nil, streaming and "refused" or nil)
	-- A lamp that syncs with the TV keeps following it (O9): the bridge sends
	-- nothing and answers with the state it knows (D21), under both After A
	-- Sync Ends values (#514; #602 PB12, as before #602). A load group's
	-- request for such a lamp is left out the same way.
	if streaming then
		log.info("HUE_SET for %s: the lamp syncs with the TV; not sent", rid:sub(1, 8))
		return state.lights:send_state(rid, "streaming")
	end
	if log.enabled("info") then
		log.info("HUE_SET %s: on=%s brightness=%s x=%s y=%s mirek=%s rate=%s%s%s", rid:sub(1, 8), tostring(fields.on),
			tostring(fields.brightness), tostring(fields.x), tostring(fields.y), tostring(fields.mirek),
			tostring(fields.rate), fields.urgent and " urgent" or "",
			params.group ~= nil and (" group " .. util.echo(params.group, 40)) or "")
	end
	if params.group ~= nil and state.load_groups:command("set", params, "light") then
		return
	end
	state.load_groups:release(rid)
	set_light_limits(rid)
	state.queue:set(rid, fields)
end

-- HUE_DIM { rid, direction up | down | stop, duration ms, level }: a keypad
-- hold on a Hue Light, as Hue's relative dim (docs/keypad-design.md). The
-- level goes with a stop and is written only if the bridge refuses the stop.
-- A load group's hold (`group`, #435 D9) is batched as HUE_SET's requests
-- are: never covered, lamp by lamp, the lamps past the tenth paced.
dispatch.commands["HUE_DIM"] = function(params)
	params = params or {}
	local rid = params.rid
	if is_zone_light_rid(rid) then
		if params.group ~= nil and state.load_groups:command("dim", params, "zone") then
			return
		end
		state.load_groups:release(rid)
		return state.zone_lights:dim(params)
	end
	local linked, why = state.lights:linked_entry(rid)
	if not linked then
		return log.warn("HUE_DIM for %s light %s", why, util.echo(rid, util.LOG_MAX))
	end
	-- A lamp that syncs with the TV keeps following it (O9): the bridge sends
	-- nothing and answers with the state it knows (D21), under both After A
	-- Sync Ends values (#514; #602 PB12, as before #602). #613 (2.1, 5.6): a
	-- hold refused here is still a word, as HUE_SET's is: noted first.
	if state.lights:is_streaming(rid) then
		note_asked(rid, nil, nil, "refused")
		log.info("HUE_DIM for %s: the lamp syncs with the TV; not sent", rid:sub(1, 8))
		return state.lights:send_state(rid, "streaming")
	end
	local dir = params.direction
	if dir ~= "up" and dir ~= "down" and dir ~= "stop" then
		log.warn("HUE_DIM %s: unknown direction %s", rid:sub(1, 8), util.echo(dir, util.LOG_MAX))
		return
	end
	-- #602 (PB13): a hold that reaches a lamp that has left the sync is a word
	-- given after it; its end is not carried (PB11).
	note_asked(rid, nil)
	if log.enabled("info") then
		log.info("HUE_DIM %s: %s duration=%s level=%s%s", rid:sub(1, 8), dir, util.echo(params.duration, 40),
			util.echo(params.level, 40), params.group ~= nil and (" group " .. util.echo(params.group, 40)) or "")
	end
	if params.group ~= nil and state.load_groups:command("dim", params, "light") then
		return
	end
	state.load_groups:release(rid)
	set_light_limits(rid)
	state.queue:set(rid, load_groups_mod.dim_fields(params))
end

-- From a light driver at its startup or binding: resend its configuration
-- and state.
dispatch.commands["HUE_HELLO"] = function(params)
	params = params or {}
	-- The link first, so the device knows before its state (#428 D4).
	state.link:tell(util.positive(params.device_id)) -- a finite id (#486)
	local rid = params.rid or ""
	if params.kind == "group" then
		if not state.zone_lights:hello(params) then
			log.debug("HUE_HELLO from unregistered zone light %q (device %s)", tostring(rid), util.echo(params.device_id, 40))
		end
		return
	end
	if not state.lights:hello(rid, params) then
		log.debug("HUE_HELLO from unregistered light %q (device %s)", tostring(rid), util.echo(params.device_id, 40))
	end
end

-- From a light or zone light device after every hello and every change of
-- its Load Groups (#435 D6, docs/load-groups-design.md §6.3): { device_id,
-- rid, kind, groups = "1234:1,5678:0" or "none" }. The memberships only let a
-- batch close as soon as every member has sent (D7); the sync flags are not
-- kept (D13).
dispatch.commands["HUE_LOAD_GROUPS"] = function(params)
	params = params or {}
	state.load_groups:memberships(tonumber(params.device_id), params.groups)
end

-- Diagnostics' "Reconnect the event stream" and "Stop the event stream until
-- the next start".
function diagnose.connect()
	if not connection() then
		prop("Event Stream", "Not paired")
		return
	end
	local refusal = keyed_refusal()
	if refusal then
		prop("Event Stream", "Not connected: " .. refusal)
		return
	end
	if not state.stream_ip then
		return choose_stream_address(function() restart_stream(true) end)
	end
	state.stream:start()
end

function diagnose.disconnect()
	state.outage_restart = nil -- an outage check in flight does not start it again
	state.stream:stop()
end

dispatch.commands["Forget_Pairing"] = function()
	pair_window:close()
	if state.hk then
		state.hk:reset(state.address_gen, true)
	end
	state.identity_ok = nil
	state.identity_text = nil
	state.identity:reset()
	net_gate:reset()
	state.stream:stop()
	-- No stale bridge address left on the stream's network binding (#317).
	netstream.clear_address()
	credentials.clear()
	state.creds = nil
	state.bridge_model = nil
	state.stream_ip = nil
	state.stream_family = nil
	prop("Stream Address", "")
	prop("Bridge Model", "")
	prop("Bridge Name", "")
	state.bridge_firmware = nil
	prop("Bridge Firmware", "")
	prop("Events Received", 0)
	prop("Last Event", "")
	-- Nothing is paired: no outage, nothing away or moved (bridge/away.lua).
	state.away:forget()
	refresh_status()
	-- Bridges Found reads the unpaired summary at once, and the first-load
	-- searches start again (§4 finding 2).
	state.bridges_found:show()
	state.bridges_found:restart()
end

-- Bindings and system events --------------------------------------------------

-- Director answers nil, not an empty table, when nothing is bound to the
-- bridge [verified: hardware 2026-10-25]; the modules read one nil as
-- unknown and a second one, NIL_CONFIRM_S later, as "nothing bound"
-- (bridge/project.lua). When the lookup answers nil, the three modules
-- reconcile once more after that, so removing the last binding is noticed.
local function confirm_unbound_later()
	local ok, bound = pcall(project_calls.bound)
	if not ok or type(bound) == "table" then
		return
	end
	if state.unbound_confirm_timer then
		state.unbound_confirm_timer:Cancel()
	end
	state.unbound_confirm_timer = C4:SetTimer((project_mod.NIL_CONFIRM_S + 1) * 1000, function()
		state.unbound_confirm_timer = nil
		state.lights:reconcile()
		state.scenes:reconcile()
		state.zone_lights:reconcile()
		state.motion:reconcile()
		refresh_lights_props()
	end)
end

-- Director reports changes to the HUE_BRIDGE control binding here [verified:
-- API 9/_12]; the three registries settle against it. Before late init the
-- modules do not exist yet; the startup reconcile covers the bindings then.
function OnBindingChanged(idBinding, strClass, bIsBound, otherDeviceID, otherBindingID)
	if log.enabled("debug") then
		log.debug("OnBindingChanged(%s, %s, %s, %s, %s)", tostring(idBinding), tostring(strClass), tostring(bIsBound),
			tostring(otherDeviceID), tostring(otherBindingID))
	end
	-- Connection 2, Hue Sync Boxes (#534): the boxes' own; the light registries never see it.
	if tonumber(idBinding) == 2 then
		syncbox_call("binding_changed", idBinding, strClass, bIsBound, otherDeviceID)
		return
	end
	-- A device bound during an outage hears the link before the state its
	-- binding brings (#428 E21, D4): no online-then-offline flicker.
	if state.link and tonumber(idBinding) == 1 and (bIsBound == true or bIsBound == "true") then
		state.link:tell(tonumber(otherDeviceID))
	end
	if state.scenes then
		state.scenes:on_binding_changed(idBinding, strClass, bIsBound, otherDeviceID)
	end
	if state.zone_lights then
		state.zone_lights:on_binding_changed(idBinding, strClass, bIsBound, otherDeviceID)
	end
	if state.motion then
		state.motion:on_binding_changed(idBinding, strClass, bIsBound, otherDeviceID)
	end
	if state.lights then
		state.lights:on_binding_changed(idBinding, strClass, bIsBound, otherDeviceID)
		refresh_lights_props()
		-- Director settles the binding tables after the callback; the SDK's
		-- own sample re-enumerates a second later [verified: sample idc_controller].
		-- One reconcile for a burst: a project load with N bindings used to
		-- run N (docs/reviews/efficiency-2026-10-24.md R5, security finding 11).
		if state.binding_reconcile_timer then
			state.binding_reconcile_timer:Cancel()
		end
		state.binding_reconcile_timer = C4:SetTimer(1000, function()
			state.binding_reconcile_timer = nil
			state.lights:reconcile()
			refresh_lights_props()
			confirm_unbound_later()
		end)
	end
end

-- Called before Director adds a binding [verified: API 32/_26]; only the
-- HUE_BRIDGE class belongs here [assumed: returning false rejects].
function OnBindingValidate(idBinding, strClass)
	local ok = strClass == "HUE_BRIDGE" or strClass == "HUE_SYNCBOX"
	log.debug("OnBindingValidate(%s, %s) -> %s", tostring(idBinding), tostring(strClass), tostring(ok))
	return ok
end

-- The project events a driver can register for [verified: API 7/_1, 7/_5.5];
-- the names come from Control4's own handlers.lua. OnItemNameChanged is the
-- one acted on (a rename in Composer); the others are logged in Debug Mode,
-- as the probe of docs/import-design.md §11 did, since their payloads are
-- not documented.
local PROBE_EVENTS = { "OnItemAdded", "OnItemRemoved", "OnItemNameChanged", "OnItemMoved",
	"OnDeviceUserInitiatedRemove", "OnPIP" }

local function register_probe_events()
	if type(C4SystemEvents) ~= "table" or type(C4.RegisterSystemEvent) ~= "function" then
		return log.debug("system events unavailable in this runtime")
	end
	for _, name in ipairs(PROBE_EVENTS) do
		local id = C4SystemEvents[name]
		if id then
			local ok, err = pcall(C4.RegisterSystemEvent, C4, id, 0)
			if not ok then
				log.warn("RegisterSystemEvent %s: %s", name, tostring(err))
			end
		else
			log.debug("no system event named %s", name)
		end
	end
end

function OnSystemEvent(data)
	if log.enabled("debug") then
		log.debug("OnSystemEvent: %s", tostring(data):sub(1, 600))
	end
	-- A rename in Composer changes what Attention compares; without this it
	-- stayed stale until the next action or resync [hardware 2026-10-22].
	if state.late_init_done and type(data) == "string" and data:find("OnItemNameChanged", 1, true) then
		-- Two-way names (owner's answer D6): a light, scene or motion device
		-- renamed in Composer is renamed on the bridge (bridge/names.lua reads
		-- the new name itself; other items' ids are ignored there).
		local id = tonumber(data:match('name="iditem"[^>]*>%s*(%d+)') or data:match('iditem="?(%d+)')
			or data:match("<iditem>%s*(%d+)%s*</iditem>"))
		if state.names and id then
			state.names:on_composer_rename(id)
		end
		refresh_lights_props()
	end
end

-- Lifecycle ----------------------------------------------------------------

-- Messages from light and scene drivers can arrive before this driver's
-- late init (Director's inter-driver order is not guaranteed) and the
-- handlers index state that does not exist yet [code analysis 2026-10-22,
-- H1]: hellos are queued and replayed after late init, anything else dropped.
-- A light's HUE_LOAD_GROUPS follows its hello (#435 D6, E19) and is queued
-- with it, so a Director restart keeps the load group memberships; one that
-- names no group tells a bridge that has just started nothing, and is
-- dropped quietly rather than taking a hello's place.
local EARLY_QUEUED = { HUE_HELLO = true, HUE_SCENE_HELLO = true, HUE_MOTION_HELLO = true, HUE_LOAD_GROUPS = true,
	HUE_SYNCBOX_HELLO = true, HUE_SYNCBOX_STATE = true }
local EARLY_MAX = 200
local early_commands = {}
local execute_command = dispatch.execute_command
dispatch.execute_command = function(command, params)
	if not state.late_init_done then
		local name = command
		if command == "LUA_ACTION" and type(params) == "table" and params.ACTION then
			name = params.ACTION
		end
		if name == "HUE_LOAD_GROUPS" and type(params) == "table" and (params.groups == nil or params.groups == "none") then
			return
		end
		if EARLY_QUEUED[name] and #early_commands < EARLY_MAX then
			early_commands[#early_commands + 1] = { command, params }
			log.debug("%s before late init: queued", tostring(name))
		else
			log.warn("%s before late init: dropped", tostring(name))
		end
		return
	end
	return execute_command(command, params)
end

local function replay_early_commands()
	local queued = early_commands
	early_commands = {}
	for _, c in ipairs(queued) do
		execute_command(c[1], c[2])
	end
end

-- Every rid a device sends passes hue_model.resource_id (letters, digits
-- and "-", at most 64 bytes), or the message is refused with a debug line
-- (security review 2026-11-13 D-2, #485): a rid ends up in the registry,
-- in log lines and in the path of a keyed request
-- (/clip/v2/resource/light/<rid>), and "x/../../grouped_light/<id>" would
-- leave the light path. A message without a rid goes on as before: the
-- handlers answer it by its device id, or not at all. (A function, so the
-- main chunk keeps its locals: tools/lua_limits.py.)
local function gate_device_rids()
	local hue_model = require("bridge.hue_model")
	for _, name in ipairs({ "HUE_HELLO", "HUE_SET", "HUE_DIM", "HUE_GOODBYE", "HUE_FORGET", "HUE_LOAD_GROUPS",
		"HUE_SCENE_HELLO", "HUE_SCENE_RECALL", "HUE_SCENE_OFF", "HUE_SCENE_DIM", "HUE_SCENE_LEVEL",
		"HUE_SCENE_GOODBYE", "HUE_SCENE_FORGET", "HUE_MOTION_HELLO", "HUE_MOTION_GOODBYE", "HUE_MOTION_FORGET" }) do
		local handler = assert(dispatch.commands[name], name)
		dispatch.commands[name] = function(params)
			local rid = type(params) == "table" and params.rid or nil
			if rid ~= nil and rid ~= "" and not hue_model.resource_id(rid) then
				log.debug("%s from device %s refused: its rid is no resource id (%s)", name,
					util.echo(params.device_id, 40), util.echo(rid, 80))
				return
			end
			return handler(params)
		end
	end
end
gate_device_rids()

log.set_prefix("Hue Bridge")
dispatch.install(_G)

-- Dev builds: the development handlers, with what they need handed over
-- explicitly (bridge/devtools.lua). Composer's DEV-ONLY actions and
-- HUE_LOG join the dispatch table; the rest, Test Connection's Host
-- variant included, answer signed dev loop commands only.
if devtools then
	devtools.install({
		state = state,
		prop = prop,
		connection = connection,
		paired = paired,
		bridge_request = bridge_request,
		restart_stream = restart_stream,
		test_connection = test_connection,
		last_action = last_action,
	})
end

-- The merged actions of 1.2 (bridge/actions.lua, docs/simplify-actions-design.md §3.3, §3.4) ----------

local D = actions_mod.DIAGNOSTICS
-- Diagnostics' entries: the first five run the `diagnose` functions above,
-- which no command name reaches since 2.0 (O15). The dev ones run
-- bridge/devtools.lua's handlers, which exist in dev builds only (looked up
-- when run), from its own table: they left dispatch.commands, where any
-- driver could run them (#484 C-2).
local function dev_command(key, params)
	return function()
		local fn = devtools and type(devtools.diagnostics) == "table" and devtools.diagnostics[key] or nil
		if fn then fn(params or {}) end
	end
end
local diagnostics = {
	[D.TEST] = { order = 1, text = "Check the connection now", shows = "Status",
		run = function() diagnose.test() end },
	[D.REFRESH] = { order = 2, text = "Read everything from the bridge now", run = function() diagnose.refresh() end },
	[D.CONNECT] = { order = 3, text = "Reconnect the event stream", shows = "Event Stream",
		run = function() diagnose.connect() end },
	[D.DISCONNECT] = { order = 4, text = "Stop the event stream until the next start", shows = "Event Stream",
		run = function() diagnose.disconnect() end },
	[D.MOTION_LOG] = { order = 5, text = "Log motion diagnostics (10 minutes)",
		run = function() diagnose.motion_log() end },
	[D.CONNECTION_TEST_BRIDGE] = { order = 6, dev = true, text = "(dev) Connection experiment: the bridge",
		run = dev_command("Connection_Test", { Target = "Bridge" }) },
	[D.CONNECTION_TEST_SERVER] = { order = 7, dev = true, text = "(dev) Connection experiment: the diagnostic server",
		run = dev_command("Connection_Test", { Target = "Diagnostic Server" }) },
	[D.RELOAD_CREDENTIALS] = { order = 8, dev = true, text = "(dev) Reload credentials",
		run = dev_command("Reload_Credentials") },
	[D.CHECK_PINNING] = { order = 9, dev = true, text = "(dev) Check CA pinning", run = dev_command("Check_CA_Pinning") },
}

-- Hue automation audit (#280, docs/hue-automation-audit-design.md §6.1) -------
-- The context the audit runs on: which lights Control4 controls (Hue Light
-- devices directly, and the members of rooms and zones with a zone light or
-- Hue Scene device, D3), how a Hue reference expands to lights (D4), and the
-- driver's own hooks. Built in a function so the main chunk keeps its locals.
local function new_automations()
	local function composer_name(entry)
		local ok, name = pcall(function() return C4:GetDeviceDisplayName(entry.device_id) end)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
		return entry.device_name or entry.name
	end
	local function lights_of(rid, rtype, out, seen)
		if rid == nil or seen[rid] then
			return out
		end
		seen[rid] = true
		local groups = state.lights and state.lights.groups
		local devices = state.lights and state.lights.devices or {}
		if rtype == "light" then
			out[#out + 1] = rid
		elseif rtype == "device" then
			for _, light in ipairs(devices[rid] and devices[rid].light_rids or {}) do
				out[#out + 1] = light
			end
		elseif rtype == "room" or rtype == "zone" or rtype == "bridge_home" then
			local group = groups and groups:group(rid)
			for _, child in ipairs(group and group.children or {}) do
				local child_type = (group.child_rtypes and group.child_rtypes[child]) or group.child_rtype
				if devices[child] then
					child_type = "device"
				elseif groups:group(child) then
					child_type = groups:group(child).type
				end
				lights_of(child, child_type, out, seen)
			end
		elseif rtype == "grouped_light" then
			for _, group in ipairs(groups and groups:groups() or {}) do
				if group.grouped_light_rid == rid then
					lights_of(group.rid, group.type, out, seen)
				end
			end
			local home = groups and groups:groups("bridge_home") or {}
			for _, group in ipairs(home) do
				if group.grouped_light_rid == rid then
					lights_of(group.rid, group.type, out, seen)
				end
			end
		elseif rtype == "scene" or rtype == "smart_scene" then
			local scene = state.scenes and state.scenes:scene(rid)
			local group_rid = scene and scene.group_rid
			local group = group_rid and groups and groups:group(group_rid)
			if group then
				lights_of(group.rid, group.type, out, seen)
			end
		end
		return out
	end
	local function expand(rid, rtype)
		return lights_of(rid, rtype, {}, {})
	end
	return automations_mod.new(module_ctx({
		bridge_id = function() return paired() and state.creds.bridge_id or nil end,
		firmware = function() return state.bridge_firmware end, -- D12: refusals per firmware
		paired = function() return connection() ~= nil and not state.key_rejected end,
		control4 = function()
			local lights, via = {}, {}
			for rid, entry in pairs(state.lights and state.lights.registry or {}) do
				if entry.state ~= "gone" then
					lights[rid] = composer_name(entry)
				end
			end
			for group_rid, entry in pairs(state.zone_lights and state.zone_lights.registry or {}) do
				if entry.state ~= "gone" then
					local group = state.lights.groups and state.lights.groups:group(group_rid)
					for _, light in ipairs(group and expand(group_rid, group.type) or {}) do
						via[light] = via[light] or composer_name(entry)
					end
				end
			end
			for scene_rid, entry in pairs(state.scenes and state.scenes.registry or {}) do
				if entry.state ~= "gone" then
					for _, light in ipairs(expand(scene_rid, "scene")) do
						via[light] = via[light] or composer_name(entry)
					end
				end
			end
			return { lights = lights, via = via }
		end,
		expand = expand,
		light_name = function(rid)
			local model = state.lights and state.lights.models and state.lights.models[rid]
			return model and model.name or nil
		end,
		motion_device = function(rid)
			local entry = state.motion and state.motion.registry and state.motion.registry[rid]
			if entry and entry.state ~= "gone" then
				return composer_name(entry)
			end
			return nil
		end,
		last_action = function(text) last_action(text) end,
		changed = function() refresh_lights_props() end,
		-- A resync or an import running refuses a click with its busy text (R9).
		busy = function()
			for _, module in ipairs({ state.lights, state.scenes, state.zone_lights, state.motion }) do
				local text = module and module.busy_text and module:busy_text()
				if text then
					return text
				end
			end
			return nil
		end,
		wrote = function() state.last_write_ms = C4:GetTime() end,
		set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end, -- [verified: API 34/_1]
	}))
end

-- The action's one picker returns Composer's list and its Back link (§6.2).
function HueAutomationList(folder)
	if not state.automations then
		return { { text = "(not ready yet; open the list again)", value = "" } }
	end
	local ok, list, back = pcall(state.automations.picker, state.automations, folder)
	if ok and type(list) == "table" then
		return list, back
	end
	log.warn("HueAutomationList: %s", tostring(list))
	return { { text = "(error building the list; see Lua output)", value = "" } }
end
dispatch.commands["Hue_Automations"] = function(params)
	if can() then
		state.automations:run(params)
	end
end

local function new_actions()
	return actions_mod.new({
		lights = state.lights, scenes = state.scenes, zone_lights = state.zone_lights, motion = state.motion,
		names = state.names, last_action = last_action, can = can, diagnostics = diagnostics, dev = devtools ~= nil,
		log = log, before_names = fill_proxy_ids,
	})
end

local function actions_list(method, folder)
	if not state.actions then
		return { { text = "(not ready yet; open the list again)", value = "" } }
	end
	return state.actions[method](state.actions, folder)
end

function AddFromHueList(folder) return actions_list("add_list", folder) end
function RoomList() return actions_list("room_list") end
function LinkDeviceList(folder) return actions_list("link_list", folder) end
function LinkTargetList(folder) return actions_list("link_target_list", folder) end
function ForgetDeviceList(folder) return actions_list("forget_list", folder) end
function ResolveNamesList() return actions_list("names_list") end
function DiagnosticsList() return actions_list("diagnostics_list") end

dispatch.commands["Add_From_Hue"] = function(params) state.actions:run_add(params) end
dispatch.commands["Link_Device"] = function(params) state.actions:run_link(params) end
dispatch.commands["Forget_Device"] = function(params) state.actions:run_forget(params) end
dispatch.commands["Resolve_Names"] = function(params) state.actions:run_names(params) end
dispatch.commands["Diagnostics"] = function(params) state.actions:run_diagnostics(params) end

-- Import All New: the lights, then the motion sensors, each into the room
-- its Hue room maps to (§1.2 action 2).
dispatch.commands["Import_All_New"] = function()
	if not can() then return end
	state.lights:import_new(function(_, lights_text)
		state.motion:import_new(function(_, motion_text)
			last_action(tostring(lights_text) .. " | Motion: " .. tostring(motion_text))
		end)
	end)
end

-- Forget Pairing asks for confirmation (§3.3).
local forget_pairing = dispatch.commands["Forget_Pairing"]
dispatch.commands["Forget_Pairing"] = function(params)
	if (params or {}).Confirm ~= actions_mod.CONFIRM_YES then
		return last_action(actions_mod.NOT_CONFIRMED)
	end
	-- C8: what Control4 disabled in Hue stays disabled; say so (#280).
	local automations_text = state.automations and state.automations:forget_pairing_text()
	forget_pairing(params)
	last_action("Pairing forgotten: the key is gone and the event stream stopped; devices and the address are kept"
		.. (automations_text and (". " .. automations_text) or ""))
end

-- Set Room Mapping's second picker is "Control4 Room" in 1.2; "Room" still
-- arrives from the dev loop and older briefs.
local set_room_mapping = dispatch.commands["Set_Room_Mapping"]
dispatch.commands["Set_Room_Mapping"] = function(params)
	params = params or {}
	if params["Control4 Room"] ~= nil and params.Room == nil then
		params.Room = params["Control4 Room"]
	end
	return set_room_mapping(params)
end

-- Bridges Found (owner's answer D5; discovery research §2.4): the bridges
-- that answered on the local network, never the internet, as a list row
-- (bridge/bridges_found.lua). A pick sets Bridge IP Address and runs Pair
-- Bridge, which then pairs the picked bridge only.

-- The driver's own UpdateProperty fires no OnPropertyChanged, so the
-- property's handler runs here (discovery research finding 7).
local function set_bridge_address(ip)
	C4:UpdateProperty("Bridge IP Address", ip)
	dispatch.properties["Bridge_IP_Address"](ip)
end

state.bridges_found = bridges_found_mod.new({
	state = state,
	paired = paired,
	rows = rows,
	last_action = last_action,
	refresh = refresh_lights_props,
	set_address = set_bridge_address,
	pair = function() dispatch.commands["Pair_Bridge"]() end,
	log = log,
})

dispatch.properties["Bridges_Found"] = function(value)
	state.bridges_found:on_pick(value)
end

-- The background tasks (contract §1.3, §3.1; scheduler research §5): defined
-- in bridge/tasks.lua on the engine of bridge/housekeeping.lua.
local function start_housekeeping(dit)
	local hk = tasks_mod.new({
		state = state,
		http = bridge_request,
		log = log,
		user_active = user_active,
		connection = connection,
		keyed_refusal = keyed_refusal,
		resync_all = resync_all,
		recheck_key = recheck_key,
		last_action = last_action,
		set_address = set_bridge_address,
		now_ms = now_ms,
	})
	state.hk = hk
	hk:start(dit)
	if state.key_rejected then
		hk:poke("key_recheck", "error")
	end
end

-- Release builds lock Composer's Lua window (security review 2026-11-13
-- I-5, #492): belt and braces, since the SDK says C4:AllowExecute defaults
-- to false and may be called in OnDriverInit [verified: FUND 6_Understanding
-- .c4z Drivers/_3-C4ALLOWEXECUTE.md; API 22_miscellaneous/_25.2-SafeUsageTable.md].
-- A dev build keeps what its package set (dp3's --allowexecute appends
-- C4:AllowExecute(true), tools/build.sh --dev). Then a release build warns
-- of any piece of the development surface it finds loaded (I-6): Director
-- kept the Lua state of an earlier, dev, install. This code uses none of it.
-- #613 (2.9, 5.6): the two read-only variables of the event Lights Put Back,
-- in every build, added here as the SDK asks [verified: API
-- 36_variable/_1-AddVariable.md]; a variable that already exists (an update
-- in place) keeps its value and AddVariable answers false.
function OnDriverInit()
	for _, name in ipairs({ "Lights Put Back Area", "Lights Put Back Result" }) do
		local ok, err = pcall(C4.AddVariable, C4, name, "", "STRING", true, false)
		if not ok then
			log.warn("variable %s could not be added: %s", name, tostring(err))
		end
	end
	if build.kind ~= "release" then
		return
	end
	if type(C4.AllowExecute) == "function" then
		local ok, err = pcall(C4.AllowExecute, C4, false)
		if not ok then
			log.warn("C4:AllowExecute(false) failed: %s", tostring(err))
		end
	end
	local found = {}
	for _, name in ipairs(build.DEV_MODULES) do
		-- A module, not the light userdata a failed require can leave there.
		local loaded = package.loaded[name]
		if loaded ~= nil and type(loaded) ~= "userdata" then
			found[#found + 1] = name
		end
	end
	-- The loop keeps its state in the global table (src/common/devloop.lua).
	local loop = _G["__DEVLOOP"]
	if type(loop) == "table" and (loop.host ~= nil or loop.timer ~= nil) then
		found[#found + 1] = "a running dev loop"
	end
	if #found > 0 then
		log.warn("release build, but %s %s loaded: Director kept the Lua state of an earlier install, and this "
			.. "build uses none of it; restart Director (or reboot the controller) to clear it", table.concat(found, ", "),
			#found == 1 and "is" or "are")
	end
end

-- Hue Sync Boxes (docs/hdmi-sync-stage2-design.md §6, contracts C5, #534): the box
-- devices bound on connection 2 and what they are told. A function, so the main
-- chunk keeps its locals.
local function new_syncboxes()
	local syncboxes_mod = require("bridge.syncboxes")
	return syncboxes_mod.new({
		send = device_send,
		bridge_id = function() return paired() and state.creds.bridge_id or nil end,
		areas = function() return state.entertainment and state.entertainment:areas() or {} end,
		lights = function() return state.lights end,
		-- [verified: API 32/_3]
		bound = function() return C4:GetBoundConsumerDevices(C4:GetDeviceID(), syncboxes_mod.BINDING) end,
		-- The name Composer shows: the box's AV switch proxy (binding 5001), as bridge/names.lua reads a light's.
		display_name = function(device_id)
			local consumers = C4:GetBoundConsumerDevices(device_id, 5001)
			local proxy = type(consumers) == "table" and next(consumers) or nil
			return C4:GetDeviceDisplayName(proxy or device_id) -- [verified: docs/design.md "Project APIs"]
		end,
		-- The take-over's PUT through the bridge's own request path and key (stage 4, O12).
		http = bridge_request,
		set_timer = function(delay_ms, fn) return C4:SetTimer(delay_ms, fn) end, -- [verified: API 34/_1]
		on_stopped = function(text) last_action(text) end,
		-- Who streams changed: the lamps' devices and zone lights hear the new label, and the row.
		on_labels_changed = function(rids)
			if state.lights then
				for _, rid in ipairs(rids) do
					if state.lights:is_streaming(rid) then
						state.lights:send_state(rid, "event")
					end
				end
			end
			if state.zone_lights then
				local ok, err = pcall(state.zone_lights.streaming_changed, state.zone_lights, rids)
				if not ok then log.warn("zone_lights: streaming_changed failed: %s", tostring(err)) end
			end
			refresh_lights_props()
		end,
		-- A box keeping its intent through a resync changed (#586): the
		-- entertainment module ends the keeps that are over and settles.
		on_keeping = function()
			if state.entertainment then
				state.entertainment:keeping_changed()
			end
		end,
		-- #613 (5.6, 5.7): an accepted room or click event, and a HELLO (never a
		-- STATE) of a box that says sessions, go to the entertainment module.
		on_room = function(area_id, event, info)
			if state.entertainment then
				state.entertainment:session_event(area_id, event, info)
			end
		end,
		on_session_hello = function(area_id, room)
			if state.entertainment then
				state.entertainment:session_hello(area_id, room)
			end
		end,
		now_ms = now_ms,
		log = log,
	})
end

-- The room session's context for the entertainment module (#613,
-- docs/syncbox-restore-design.md 5.5, 5.6): the scenes before a capture and at
-- the return, the Advanced Lighting agent (bridge/als.lua, created at its first
-- use, which nothing reaches while als.ENABLED is false), "bright" (the box's
-- wall sensor, the Hue light sensors and bridge/daylight.lua's sun), the three
-- dealer properties, the session record's delete, and what the owner sees
-- (Last Put-Back, Held Room State, the variables and the event Lights Put
-- Back). The scenes module's ctx gains scene_activated and away here, as the
-- names loop of late init gives every module last_action. Called by
-- new_entertainment; a function of its own, so neither it nor late init
-- grows past Lua 5.1's limits (docs/driver-locals-design.md).
local function restore_ctx(entertainment_mod)
	local client, day
	-- The proxy of a child device bound on 5001, as the names module reads it,
	-- cached per protocol id (the registry fills proxy_id lazily, 5.6).
	local proxies = {}
	local function proxy_of(device_id)
		local id = tonumber(device_id)
		if not id then
			return nil
		end
		if proxies[id] == nil then
			local ok, consumers = pcall(C4.GetBoundConsumerDevices, C4, id, 5001)
			local proxy = ok and type(consumers) == "table" and next(consumers) or nil
			proxies[id] = tonumber(proxy) or false
		end
		return proxies[id] or nil
	end
	-- An entry of `registry` whose device or proxy id is `id`: its rid, else nil.
	local function entry_for(registry, id)
		for rid, entry in pairs(type(registry) == "table" and registry or {}) do
			if type(entry) == "table" and entry.device_id ~= nil and (tonumber(entry.device_id) == id
				or tonumber(entry.proxy_id) == id or proxy_of(entry.device_id) == id) then
				return rid, entry
			end
		end
		return nil
	end
	-- What a group reaches, as a list of lamps.
	local function lamps_of(group_rid)
		local out = {}
		local g = state.scenes and group_rid and state.scenes:group_lamps(group_rid, {}) or nil
		local set = g and (g.all and (state.lights and state.lights.models) or g.set) or {}
		for rid in pairs(set) do
			out[#out + 1] = rid
		end
		table.sort(out)
		return out
	end
	-- 5.12's member_of: one of this bridge's child devices (a Hue Light, a zone
	-- or room light, a Hue Scene device) by its proxy or protocol id; nil for
	-- any other device (RC145).
	local function member_of(device_id)
		local id = tonumber(device_id)
		if not id then
			return nil
		end
		local rid = entry_for(state.lights and state.lights.registry, id)
		if rid then
			return { lamps = { rid }, kind = "light" }
		end
		rid = entry_for(state.zone_lights and state.zone_lights.registry, id)
		if rid then
			return { lamps = lamps_of(rid), group = rid, kind = "group" }
		end
		local entry
		rid, entry = entry_for(state.scenes and state.scenes.registry, id)
		if rid then
			return { lamps = lamps_of(entry.group_rid), scene = rid, group = entry.group_rid, kind = "scene" }
		end
		return nil
	end
	local function als_client()
		if not client then
			client = require("bridge.als").new({ member_of = member_of, log = log })
		end
		return client
	end
	-- bridge/daylight.lua, created at its first verdict; the Scheduler agent's
	-- GET_SUNRISE_SUNSET is asked only once daylight.USE_AGENT is true (AP6).
	local function daylight()
		if not day then
			day = require("bridge.daylight").new({
				ask_agent = function(d, m, y)
					local agents = C4:GetDevicesByC4iName("control4_agent_scheduler.c4i")
					local agent = type(agents) == "table" and next(agents) or nil
					if not agent then
						return nil
					end
					return C4:SendUIRequest(agent, "GET_SUNRISE_SUNSET", { day = d, month = m, year = y })
				end,
				log = log,
			})
		end
		return day
	end
	-- A whole number of a property within lo..hi, else nil (the module's default).
	local function setting(name, lo, hi)
		local n = tonumber(Properties[name])
		if not n or n ~= n or n < lo or n > hi then
			return nil
		end
		return math.floor(n + 0.5)
	end
	local function seconds_ms(name)
		local s = setting(name, 1, 60)
		return s and s * 1000 or nil
	end
	-- The scenes module tells a scene that started without a Control4 recall,
	-- which is a word for its lamps (2.5); a recall is refused while the bridge
	-- is offline (5.4).
	if state.scenes then
		state.scenes.ctx.scene_activated = function(rid, group_rid)
			local ent = state.entertainment
			if not ent then
				return
			end
			local g = state.scenes:group_lamps(group_rid, {})
			ent:scene_word(g.all and (state.lights and state.lights.models or {}) or g.set or {}, rid)
		end
		state.scenes.ctx.away = function()
			return state.link ~= nil and state.link:offline() == true
		end
	end
	-- Empty until the first restore and the first capture after a start (2.9).
	prop("Last Put-Back", "")
	prop("Held Room State", "")
	return {
		session = function(area_id)
			return state.syncboxes and state.syncboxes:session_of(area_id) or nil
		end,
		scene_before = function(lamps, t_cap, busy, overlay)
			local facts, notes = state.scenes:before_capture(lamps, t_cap, busy, overlay, function(rid, t)
				return state.entertainment and state.entertainment:view_at(rid, t) or nil
			end)
			for _, note in ipairs(type(notes) == "table" and notes or {}) do
				log.debug("scenes before the capture: %s", tostring(note))
			end
			return facts
		end,
		scene_now = function(rid) return state.scenes:scene_now(rid, {}) end,
		dynamic_over = function(rid) return state.scenes ~= nil and state.scenes:dynamic_over(rid, {}) == true end,
		recall_scene = function(rid, opts, done) return state.scenes:recall_by_rid(rid, opts, done) end,
		als_capture = function(_, lamps, at_ms, t_cap)
			return als_client():capture(lamps, { at = at_ms, t_cap = t_cap,
				view_at = function(rid) return state.entertainment and state.entertainment:view_at(rid, t_cap) or nil end,
				ready = state.lights ~= nil and state.lights:fetched() == true })
		end,
		als_check = function(fact) return als_client():check(fact, nil) end,
		-- The module marks its own burst; this only sends (5.12).
		als_activate = function(fact, done)
			local ok, why = als_client():activate(fact)
			done(ok and "ok" or "failed", why)
			return ok == true
		end,
		-- 2.6, 5.2: the box's verdict, the room's and the outdoor Hue sensors
		-- (ignored while daylight.USE_HUE_SENSORS is false), then the sun.
		bright = function(room, pre, ambient, phase)
			local levels = state.motion and state.motion:light_levels() or {}
			local r = room and type(levels.rooms) == "table" and levels.rooms[room] or nil
			local out = type(levels.outdoor) == "table" and levels.outdoor or {}
			return daylight():verdict({ phase = phase, ambient = ambient, room_lux = r and r.lux or nil,
				out_lux = out.lux, pre = pre })
		end,
		settings = function()
			return { up_ms = seconds_ms("Lights Come Up Over (s)"), away_ms = seconds_ms("Lights Fade Away Over (s)"),
				warm_level = setting("Warm White Level (%)", 0, 100) }
		end,
		room_lamps = function(rid)
			local model = state.lights and state.lights.models[rid]
			local room = model and state.lights:hue_room_of(model)
			if not room then
				return nil
			end
			return room, state.scenes:group_lamps(room, {}).set
		end,
		persist_delete = function(key) C4:PersistDeleteValue(key) end, -- [verified: API 26.5/_2]
		hue_bridge_id = function() return state.creds and state.creds.bridge_id or nil end,
		-- 2.9: Last Put-Back, the two variables, then the event, once per decision.
		on_decided = function(area, result, detail)
			prop("Last Put-Back", entertainment_mod.short_text(area, detail))
			for name, value in pairs({ ["Lights Put Back Area"] = tostring(area and area.name or ""),
				["Lights Put Back Result"] = tostring(result or "") }) do
				local ok, err = pcall(C4.SetVariable, C4, name, value) -- [verified: API 36/_7]
				if not ok then log.warn("variable %s: %s", name, tostring(err)) end
			end
			C4:FireEventByID(3) -- Lights Put Back [verified: API 7/_4]
		end,
		on_held = function(_, text, note)
			prop("Held Room State", text)
			if note then
				last_action(note)
			end
		end,
	}
end

-- Entertainment areas (docs/hdmi-sync-stage1-design.md §4, #514): the areas
-- and which of their lamps stream, the Sync Started and Sync Stopped events
-- for any streamer (O10), and the lamps put back after a sync (O11). Built
-- in a function so the main chunk keeps its locals.
local function new_entertainment()
	local entertainment_mod = require("bridge.entertainment")
	local ctx = module_ctx({
		lights = function() return state.lights end,
		on_stream = function(area, started)
			last_action(started and entertainment_mod.started_text(area) or entertainment_mod.stopped_text(area))
			C4:FireEventByID(started and 1 or 2) -- [verified: API 7/_4; not in OnDriverInit]
			if state.syncboxes then
				state.syncboxes:on_stream(area, started)
			end
		end,
		-- The stream label names the bound sync box that owns the area (#534).
		label_for = function(area_id)
			return state.syncboxes and state.syncboxes:label_for(area_id) or nil
		end,
		-- A bound box keeps its sync intent through a resync (#586): the put-back waits.
		keeping = function(area_id)
			return state.syncboxes and state.syncboxes:keeping(area_id) or false
		end,
		-- Each module on its own: one that raises leaves the others told.
		on_lamps_changed = function(rids)
			for _, name in ipairs({ "zone_lights", "scenes" }) do
				local module = state[name]
				if module then
					local ok, err = pcall(module.streaming_changed, module, rids)
					if not ok then
						log.warn("%s: streaming_changed failed: %s", name, tostring(err))
					end
				end
			end
			refresh_lights_props()
		end,
		-- #613 (DD10): the third value, Put each lamp back only.
		after_sync = function()
			local value = Properties["After A Sync Ends"]
			if value == entertainment_mod.AS_HUE or value == entertainment_mod.LAMPS_ONLY then
				return value
			end
			return entertainment_mod.PUT_BACK
		end,
		-- Through the light queue, as HUE_SET's fields; false when there is none.
		put_back = function(rid, body)
			if not state.queue then
				return false
			end
			state.queue:set(rid, restore_fields(body))
			return true
		end,
		-- #602 (PB11): a Hue Scene that is its lamps' latest late command is
		-- recalled again after the stream; false when it could not go.
		recall = function(scene_rid)
			return state.scenes ~= nil and state.scenes:recall({ rid = scene_rid }) == true
		end,
		-- #602 (PB2 (b), PB13): the light queue's PUT for the lamp not yet
		-- answered; a pending put-back's gradient and effect beside its fields
		-- as `extra` (carry_extra keeps them out of the queue, AC118).
		queued = function(rid)
			local q = state.queue
			local light = q and q.lights[rid]
			if not light then
				return nil, nil
			end
			local pending = light.pending
			local extra = pending and q.extra_of and q.extra_of(rid)
			if extra then
				local with = {}
				for k, v in pairs(pending) do
					with[k] = v
				end
				with.extra = extra
				pending = with
			end
			return pending, light.inflight
		end,
		-- #602 PB3b: a bound box names the area, syncing or not (label_for needs it syncing).
		bound = function(area_id)
			local sb = state.syncboxes
			if not sb then
				return false
			end
			local own = sb:own_bridge_id()
			for _, box in pairs(sb.by_device) do
				if box.area_id == area_id and sb:matches(box, own) then
					return true
				end
			end
			return false
		end,
		-- #613 (2.9): the decision's pieces after the lamps' clause.
		on_restored = function(area, count, how, detail)
			last_action(entertainment_mod.restored_text(area, count, how, detail))
		end,
	})
	for k, v in pairs(restore_ctx(entertainment_mod)) do
		ctx[k] = v
	end
	return entertainment_mod.new(ctx)
end

function OnDriverLateInit(dit)
	debug_mode.ready = true -- Debug Mode's timer may be armed from here (its replay below)
	state.creds = credentials.load()
	log.info("credentials at startup: %s", credentials.summary(state.creds))
	state.away:load() -- the last good address and the last move, from the store
	state.link:load() -- an outage that outlived the last run (#428 D12)
	state.lights = new_lights()
	state.lights:load()
	-- Configure every known light from the persisted registry before any
	-- GET: a light that restarted with us gets its capabilities at once.
	state.lights:configure_all()
	state.queue = new_queue()
	state.group_queue = new_group_queue()
	-- Keypad holds on scenes, zone lights and room lights (#249): per-light
	-- dims through the light queue for up to 10 lamps, stepped group dims above
	-- that or while a scene runs, the group queue as before otherwise. Read
	-- live: the zone lights and scenes are created below, and the lights'
	-- models change at resyncs.
	state.group_hold = group_hold_mod.new({
		members = function(grouped_light_rid)
			return state.zone_lights and state.zone_lights:lights_of_grouped_light(grouped_light_rid) or {}
		end,
		is_on = function(light_rid)
			local model = state.lights and state.lights:record_of(light_rid)
			return model ~= nil and model.on == true
		end,
		light_set = function(light_rid, fields)
			if not state.queue then
				return false
			end
			-- A member lamp that syncs with the TV is left out (O9, #514).
			if state.lights and state.lights:is_streaming(light_rid) then
				return true
			end
			state.queue:set(light_rid, fields)
			return true
		end,
		group_set = function(grouped_light_rid, fields)
			if not state.group_queue then
				return false
			end
			state.group_queue:set(grouped_light_rid, fields)
			return true
		end,
		set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end, -- [verified: API 34/_1]
		keep_group = function(grouped_light_rid)
			return state.scenes ~= nil and state.scenes:scene_running_on(grouped_light_rid) == true
		end,
		log = log,
	})
	-- Control4 load groups (#435, docs/load-groups-design.md §6.7, §6.9): the
	-- members' tagged HUE_SET and HUE_DIM collected per GROUP ID and sent
	-- together, whole Hue rooms and zones as one grouped_light request (D7 to
	-- D10). The hooks read the modules live: the zone lights are created
	-- below, and the lights' caches change at every resync.
	state.load_groups = load_groups_mod.new({
		-- A lamp's request as the HUE_SET and HUE_DIM handlers send it: its
		-- limits, then the light queue, `paced` included (§6.8).
		light_set = function(light_rid, fields)
			if not state.queue then
				return false
			end
			-- A member lamp that syncs with the TV is left out (O9, #514).
			if state.lights and state.lights:is_streaming(light_rid) then
				return true
			end
			set_light_limits(light_rid)
			state.queue:set(light_rid, fields)
			return true
		end,
		zone_set = function(params) return state.zone_lights ~= nil and state.zone_lights:set(params) end,
		zone_dim = function(params) return state.zone_lights ~= nil and state.zone_lights:dim(params) end,
		group_set = group_hooks.group_set,
		-- A zone or room rid: its grouped_light and member lights (D8 a); nil
		-- for a lamp, an unknown rid, or a zone without lights.
		zone_lights = function(rid)
			local zl = state.zone_lights
			local group = zl and zl:group_of(rid)
			local grouped = group and zl:grouped_light_of(rid)
			if not grouped then
				return nil
			end
			return grouped, zl:member_lights(group)
		end,
		-- Every Hue room and zone in the lights' cache with a grouped_light and
		-- at least COVER_MIN lights, named as the zone lights name them,
		-- "Kitchen (room)" (D8 b).
		covers = function()
			local out, zl = {}, state.zone_lights
			for _, group in ipairs(zl and zl:groups():groups() or {}) do
				local grouped = zl:grouped_light_of(group.rid)
				local lights = grouped and zl:member_lights(group) or {}
				if #lights >= load_groups_mod.COVER_MIN then
					out[#out + 1] = { grouped_light = grouped, label = zl:group_label(group), lights = lights }
				end
			end
			return out
		end,
		-- The rid and kind of a member device that can send (D7): its registry
		-- entry "linked", so neither gone in Hue nor unbound from this bridge
		-- (an unbound device cannot reach it), and a zone light with lights
		-- (without, the device drops every command). nil otherwise.
		rid_of = function(device_id)
			local id = tonumber(device_id)
			local zl = state.zone_lights
			for rid, entry in pairs(id and zl and zl.registry or {}) do
				if entry.device_id == id then
					if entry.state == "linked" and zl:grouped_light_of(rid) then
						return rid, "group"
					end
					return nil
				end
			end
			local rid = id and state.lights and state.lights:rid_for(id)
			local entry = rid and state.lights.registry[rid]
			if entry and entry.state == "linked" then
				return rid, "light"
			end
			return nil
		end,
		light_idle = function(rid) return state.queue ~= nil and state.queue:idle(rid) end,
		group_idle = function(rid) return state.group_queue ~= nil and state.group_queue:idle(rid) end,
		group_token = function() return state.group_queue ~= nil and state.group_queue:token_ready() end,
		set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end, -- [verified: API 34/_1]
		now = function() return C4:GetTime() end,                   -- [verified: API 34/_2]
		log = log,
	})
	state.scenes = scenes_mod.new(module_ctx())
	state.scenes:load()
	state.scenes:configure_all()
	state.scenes:reconcile()
	state.zone_lights = zone_lights_mod.new(module_ctx({ groups = state.lights.groups,
		-- Who streams, for a zone light whose lamps all sync (#514): read live,
		-- since the areas are created after the zone lights.
		entertainment = function() return state.entertainment end }))
	state.zone_lights:load()
	state.zone_lights:configure_all()
	state.zone_lights:reconcile()
	state.motion = motion_mod.new(module_ctx({ groups = state.lights.groups }))
	state.motion:load()
	state.motion:configure_all()
	state.motion:reconcile()
	state.entertainment = new_entertainment()
	state.syncboxes = new_syncboxes()
	state.automations = new_automations()
	state.automations:load()
	-- The diagnostics' output goes into public issues: everything that
	-- identifies this bridge is scrubbed from every line (docs/motion-design.md §4.3).
	-- Attention items that wait an hour (a sensor unreachable, an area
	-- degraded, no motion reading: docs/motion-design.md D5) come due without
	-- any event to refresh the rows: look again every five minutes. The rows
	-- are sent only when they changed.
	state.rows_timer = C4:SetTimer(300000, function() refresh_lights_props() end, true)
	state.motion_diag = motion_diag_mod.new(module_ctx({
		secrets = function()
			return { key = state.creds and state.creds.key, ip = state.ip,
				bridge_id = state.creds and state.creds.bridge_id }
		end,
		on_done = function(text) last_action(text) end,
	}))
	-- Two-way names (D6, D11; bridge/names.lua). Its writes go through
	-- bridge_request like a person's, so the background tasks give way.
	local registries = { light = state.lights, scene = state.scenes, motion = state.motion,
		zone_light = state.zone_lights }
	state.names = names_mod.new({
		persist_get = function(key) return C4:PersistGetValue(key) end,
		persist_set = function(key, value) C4:PersistSetValue(key, value) end,
		registries = registries,
		put_name = names_mod.put_via(registries, bridge_request, log),
		rename_device = function(id, name) C4:RenameDevice(id, name) end,
		display_name = function(id) return C4:GetDeviceDisplayName(id) end,
		proxy_of = function(device_id)
			local consumers = C4:GetBoundConsumerDevices(device_id, 5001)
			return type(consumers) == "table" and next(consumers) or nil
		end,
		user_active = user_active,
		bridge_ready = function()
			return connection() ~= nil and state.identity_ok == true and keyed_refusal() == nil
		end,
		last_action = function(text) last_action(text) end,
		attention_changed = function() refresh_lights_props() end,
		set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end,
		now_ms = function() return C4:GetTime() end,
		wall = os.time,
		log = log,
	})
	for _, m in ipairs({ state.lights, state.scenes, state.zone_lights, state.motion }) do
		m:set_names(state.names)
		-- The re-link by radio (D7) says what it did in Last Action.
		m.ctx.last_action = last_action
	end
	state.names:migrate(driver_version())
	state.actions = new_actions()
	-- Bindings are complete at late init [verified: FUND 28/_3]: settle which
	-- registered devices are still bound and present (docs/import-design.md §5).
	local r = state.lights:reconcile()
	log.info("startup reconcile: %d unbound, %d relinked, %d deleted in Composer",
		#(r.unbound or {}), #(r.relinked or {}), #(r.tombstoned or {}))
	fill_proxy_ids()
	confirm_unbound_later()
	refresh_lights_props()
	dispatch.replay_properties(Properties)
	show_driver_version(1)
	-- Last Action's continuation rows that still hold text from before the
	-- restart stay shown, the empty ones are hidden.
	last_action_rows:settle(Properties)
	if state.stream then
		state.stream:stop() -- never two objects on the binding (netstream.lua)
	end
	state.stream = new_stream()
	state.late_init_done = true
	state.discovery = discovery_mod.new({ identify = pairing.probe, log = log })
	start_housekeeping(dit)
	state.bridges_found:show()
	state.bridges_found:schedule()
	replay_early_commands()
	register_probe_events()
	refresh_status()
	-- A true Event Stream text until the stream starts (#236): the row may
	-- still hold its text from before the restart while the identity or TLS
	-- check is pending or failing.
	show_stream_waiting()
	if connection() then
		choose_stream_address(function() restart_stream(true) end)
	end
	-- Dev builds: the dev loop starts last, so a reload pushed through it
	-- sees a fully initialised driver.
	if devtools then
		devtools.late_init()
	end
end

-- Director ends the old code with its Lua state and kills its timers
-- (API 22_miscellaneous/_24-OnDriverDestroyed.md); a dev loop reload keeps
-- both (src/common/devloop.lua). So everything in flight here, an identity
-- or TLS check above all, must start nothing once it answers: a stream
-- started by unloaded code holds binding 6001 beside the new code's, never
-- sees a report, and ends the new code's connection with its own connect
-- timeout and retries (the flapping of 2026-11-05).
-- The driver deleted from the project (API 22_miscellaneous/_26-OnDriverRemovedFromProject.md):
-- what Control4 disabled in Hue stays disabled; the log says which (#280 C9).
function OnDriverRemovedFromProject()
	local text = state.automations and state.automations:removal_text()
	if text then
		log.always("%s", text)
	end
end

function OnDriverDestroyed()
	state.destroyed = true
	pair_window:close()
	state.away:cancel_outage_check()
	state.link:cancel()
	attention_rows:cancel()
	last_action_rows:cancel()
	if state.hk then
		state.hk:stop()
	end
	if state.discovery then
		state.discovery:stop()
	end
	if state.entertainment then
		state.entertainment:stop() -- its restore timers (#514)
	end
	if state.syncboxes then
		state.syncboxes:stop() -- its take-overs waiting (#568)
	end
	state.bridges_found:stop()
	rows:stop()
	if state.binding_reconcile_timer then
		state.binding_reconcile_timer:Cancel()
		state.binding_reconcile_timer = nil
	end
	if state.unbound_confirm_timer then
		state.unbound_confirm_timer:Cancel()
		state.unbound_confirm_timer = nil
	end
	state.identity:cancel_retry()
	net_gate:reset() -- closes, clears and removes the probe binding of a check in flight (#329)
	if version_timer then
		version_timer:Cancel()
		version_timer = nil
	end
	debug_mode.cancel() -- the deadline stays in the store for the next start (#493)
	if state.stream then
		state.stream:stop()
	end
	netstream.retire() -- and no object of this code's netstream connects again
	if state.load_groups then
		state.load_groups:stop_all() -- open batches dropped unsent and their timers cancelled (#435)
	end
	if state.group_hold then
		state.group_hold:stop_all() -- before the queues: no step lands in a stopped queue
	end
	if state.queue then
		state.queue:stop()
	end
	if state.group_queue then
		state.group_queue:stop()
	end
end

-- The network-connection stream's callbacks (docs/raw-stream-design.md §0,
-- #317): Director calls these globals for binding 6001; a Web transfer
-- stream has no such entry points and ignores them. Bindings 6100 to 6999
-- are the network connection's TLS check (bridge/netcheck.lua), never the stream.
function OnConnectionStatusChanged(idBinding, nPort, strStatus)
	if netcheck.on_status_changed(idBinding, nPort, strStatus) then
		return
	end
	-- Binding 6008: the mDNS search of bridge/discovery.lua.
	if state.discovery and state.discovery:status_changed(idBinding, nPort, strStatus) then
		return
	end
	local s = state.stream
	if s and s.on_status_changed then
		s:on_status_changed(idBinding, nPort, strStatus)
	end
end

-- `from` (the sender) is passed from OS 4.0.0 on only [verified: SDK
-- 32_serial_network_device/_15-ReceivedFromNetwork].
function ReceivedFromNetwork(idBinding, nPort, strData, from)
	if netcheck.on_data(idBinding, strData) then
		return
	end
	if state.discovery and state.discovery:received(idBinding, nPort, strData, from) then
		return
	end
	local s = state.stream
	if s and s.on_data then
		s:on_data(idBinding, strData)
	end
end
