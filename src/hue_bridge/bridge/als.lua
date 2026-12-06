-- bridge/als.lua: the client of Control4's Advanced Lighting agent, for the
-- sync box restore (#613; docs/syncbox-restore-design.md 2.7, DD11, DD26,
-- DD27, DD29, the interface 5.12; the research
-- docs/advanced-lighting-agent-research.md sections 7 and 10). At a capture
-- trigger it finds the agent, reads which scenes are active and keeps the one
-- that holds the sync's lamps; at the return it checks that scene against
-- the agent again and activates it, once. The owner's A1: "measure an
-- undocumented route ... then give it a try".
--
-- The switch: ENABLED ships false. While it is false nothing is read from
-- the agent and nothing is sent to it, by any function here (2.7 "Gating by
-- the probes"); the coordinator flips it when the probes AP1, AP4, AP5, AP9
-- and AP10 pass. This module is not a probe: the probes are dev-build chunks
-- (the research's section 9).
--
-- The route and what is verified [verified: the SDK files named; everything
-- about the agent on OS 3.4.3 is assumed until the probes run]:
--   find      C4:GetDevicesByC4iName(AGENT_C4I), the lowest key (API
--             25_proxy/_4-GetDevicesByC4iName.md, OS 1.6.0); fallback
--             C4:GetDevices({ C4iNames = AGENT_C4I }) (API
--             22_miscellaneous/_9-GetDevices.md, OS 2.10.0). The file name is
--             [reported: the research's S1, S2, S6, S8, S13], [assumed] until
--             AP1. Looked up at each trigger, never at init, never persisted,
--             never hardcoded: both calls are unsafe before late init (API
--             22_miscellaneous/_25.2-SafeUsageTable.md) and agent ids differ
--             by project.
--   list      C4:SendUIRequest(agent, "GET_SCENE_LIST", {}) (API
--             22_miscellaneous/_36-SendUIRequest.md, OS 2.9.0): XML, one
--             scene_info per scene with scene_id, name, is_active and
--             ramp_capable (maybe toggle_id) [reported: S2, S3, S6; assumed
--             until AP4].
--   scene     C4:SendUIRequest(agent, "GET_SCENE", { SCENE_ID = "<id>" }):
--             an AdvScene with name, scene_id, toggle_id and AdvSceneMember
--             records, each a device_id and element records (level,
--             levelEnabled, colorEnabled, colorX, colorY, colorMode,
--             colorTemperature, delay, levelRate) [reported: S2, S5, S21;
--             assumed until AP5, the level read as 0 to 100]. A member's
--             device_id is a light's proxy id by the public code; member_of
--             (the driver's) answers for a proxy or a protocol id.
--   activate  C4:SendToDevice(agent, "ACTIVATE_SCENE", { SCENE_ID = id })
--             (API 32_serial_network_device/_19-SendToDevice.md; the
--             command, LV2 45_Light_V2_advanced_lighting_scene/
--             _4.3-ACTIVATESCENE.md: it always runs and fires the scene's
--             events). That the agent acts on a third-party driver's call is
--             [assumed] until AP9 and AP10. The one write; nothing is read
--             after it.
-- Never: REST, a token, the cloud, full ALS, RegisterDeviceEvent or any
-- brute-force registration, the controller's auth broker, DEACTIVATE_SCENE,
-- TOGGLE_SCENE, writing a scene, the project XML (GetProjectItems).
--
-- Guards (2.7 "Guards and timing", DD29): every call is in a protected call,
-- made with the colon inside a closure on the runtime read at each call (the
-- dev build's proxy table for C4, docs/dev-loop.md), and timed in
-- milliseconds in the log; every answer is checked for shape (a string of at
-- most REPLY_MAX bytes holding scene_info or AdvScene records), parsed with
-- Lua 5.1 patterns (no library), names capped at NAME_MAX characters with
-- their control characters removed; every failure is nil (or false) and a
-- reason, never an error. A request blocks the bridge's one Lua thread and
-- cannot be interrupted, so: one GET_SCENE_LIST per trigger; GET_SCENE only
-- for the active scenes that are not "(Toggle)" companions, at most
-- MAX_SCENE_READS per capture, their members cached by id and name for
-- MEMBERS_TTL_S (a renamed scene misses the cache); CAPTURE_BUDGET_MS checked
-- between calls; a call slower than SLOW_MS skips the agent for SLOW_SKIP_S
-- (said once). The capture's list read must come within ASOF_READ_MAX_S of the
-- trigger's `at`.
--
--   local als = require("bridge.als")
--   local a = als.new{
--     c4 = <table> | nil,       GetDevicesByC4iName, GetDevices, SendUIRequest,
--                               SendToDevice (and GetTime for the default clock); nil:
--                               the C4 global, read at each call
--     log = common.log,
--     now = fn() -> epoch ms,   default C4:GetTime(), else os.time() * 1000
--     member_of = fn(device_id) -> { lamps = { rid, ... }, scene = <Hue scene rid> | nil,
--                               group = <Hue group rid> | nil, kind = "light" | "group" |
--                               "scene" | nil } | nil
--                               the bridge's own child devices by proxy and protocol id (5.6);
--                               nil: not a Hue child of ours, or unresolved (RC145). Without
--                               `kind`: a scene rid makes it a Hue Scene device, a group rid a
--                               zone or room light, one lamp alone a Hue Light device.
--   }
--   a:find() -> agent_id | nil, why
--   a:list() -> { { id, name, active, ramp, toggle_id }, ... } | nil, why
--   a:scene(id) -> { id, name, toggle_id, members = { { device_id, elements = { { level,
--                    level_enabled, color_enabled, x, y, mode, cct, delay, rate } ... },
--                    target = <the last element with an enabled level> | nil } ... } } | nil, why
--   a:capture(lamps, opts) -> fact | nil, note      2.7 "The capture", steps 0 to 7
--        lamps: the area's lamp rids (a list or a set); opts = { at = <trigger's epoch ms>,
--        t_cap, view_at = fn(lamp rid) -> its view as of t_cap | nil, ready = false when
--        the Hue registry has not synced }. fact = { id, name, members = <n>, cover =
--        { [lamp rid] = true }, hue_scenes = { rid, ... }, others = <n non-Hue members>,
--        at = <epoch ms>, checked = bool }. The note says why, for the log.
--   a:check(fact, sync_scope) -> ok, why, scope     2.7 "The return" step 1 (and the reach
--        rule of step 2 when sync_scope is given): the agent answers, the scene exists with
--        the same id and name (without case), one fresh GET_SCENE (never the cache) still
--        holds every lamp the fact covers; scope = { [rid] = true }, every lamp its Hue
--        members reach. why is one of the WHY texts.
--   a:activate(fact) -> true | false, why          ACTIVATE_SCENE once
--
-- The capture's rules (2.7, DD27, DD29): a scene is relevant when a member is
-- one of our Hue Light devices of the area's lamps, a zone or room light whose
-- group holds one, or a Hue Scene device whose group holds one (a scene that
-- only shares the Control4 room counts for nothing). A companion is never
-- read when its name tells ("<name> (Toggle)" while "<name>" is listed) and
-- never chosen (also when it is the toggle_id of a listed or read scene that
-- is no companion; 65535 is none). A scene is dropped (a) as an all-off look
-- when every member that reaches the area's lamps has an enabled level of 0
-- (the contract names the Hue Light members; a zone or room light or a Hue
-- Scene device at 0 turns its lamps off too, so it counts alike); (b) when a
-- Hue Light member of the area's lamps has a target that disagrees with the
-- lamp's view as of t_cap (on against a level above 0, an on lamp's
-- brightness within MATCH_TOL); a scene with no such member to compare is
-- kept and marked unchecked; a level outside 0 to 100 drops the scene (the
-- units are not the ones assumed until AP5). Of the rest, the one covering
-- most of the area's lamps, ties to the lowest id. A failure, a late or
-- slow read, a spent budget or an unsynced registry keeps no fact. When more
-- active scenes need reading than MAX_SCENE_READS, the choice is made among
-- those read or cached, and the log names how many were left.
--
-- Control4's lighting guidelines (docs/c4-lighting-guidelines.md, the
-- contract's section 4): the return activates the dealer's own scene through
-- the agent, so its loads move at the scene's own rates and its tracking and
-- LEDs follow as for any activation (L62, L64); the route is undocumented
-- and the activation re-runs the whole scene (DD26): the contract's
-- departure 9.

local default_log = require("common.log")
local num = require("common.num")
local util = require("bridge.util")
local hue_model = require("bridge.hue_model")

local als = {}

-- 2.7 "Gating by the probes": false until AP1, AP4, AP5, AP9 and AP10 pass.
als.ENABLED = false

-- The agent's file name [reported: S1, S2, S6, S8, S13; assumed until AP1].
als.AGENT_C4I = "control4_agent_adv_lighting.c4i"

-- 2.7 step 5 (b): percentage points by which a scene's level for a Hue Light
-- member may differ from the lamp's brightness as of t_cap and still agree.
als.MATCH_TOL = 20

-- DD29: the GET_SCENE calls of one capture, and how long members are cached.
als.MAX_SCENE_READS = 8
als.MEMBERS_TTL_S = 3600

-- DD29: a capture stops reading once this is spent (checked between calls);
-- a call longer than SLOW_MS skips the agent for SLOW_SKIP_S.
als.CAPTURE_BUDGET_MS = 1500
als.SLOW_MS = 1000
als.SLOW_SKIP_S = 600

-- 2.3: the capture's list is read no later than this after the trigger's at.
als.ASOF_READ_MAX_S = 3

-- 2.5: the burst of this module's own activation at the bridge (AP9, AP10
-- measure it); bridge/entertainment.lua applies it.
als.BURST_S = 5

-- Bounds on what the agent answers (5.12): the reply, a name, and the
-- records parsed from one reply.
als.REPLY_MAX = 262144
als.NAME_MAX = 64
als.SCENES_MAX = 1024
als.MEMBERS_MAX = 256
als.ELEMENTS_MAX = 16
als.LAMPS_MAX = 256
als.CACHE_MAX = 256

-- A scene id is a whole number from 0 [reported: S2, S6, S8]; a toggle id of
-- 65535 means none (F8).
als.ID_MAX = 2147483646
als.NO_TOGGLE = 65535

-- The reasons check and activate give (2.9's texts; at most 60 characters,
-- as bridge/restore.lua prints them).
als.WHY = {
	off = "Advanced Lighting is switched off",
	agent = "the agent did not answer",
	changed = "it changed since",
	reach = "it reaches beyond the sync's rooms",
	call = "the call failed",
	none = "no scene to check",
}

local WHY = als.WHY

local function enabled()
	return als.ENABLED == true
end

-- Text and XML ---------------------------------------------------------------------------------

local ENTITIES = { lt = "<", gt = ">", amp = "&", quot = "\"", apos = "'" }

-- A code point as UTF-8, or "" for a control character or no character.
local function utf8_char(cp)
	if cp == nil or cp < 32 or cp == 127 or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
		return ""
	elseif cp < 0x80 then
		return string.char(cp)
	elseif cp < 0x800 then
		return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
	elseif cp < 0x10000 then
		return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
	end
	return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
		0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

-- XML text with its entities read (an unknown one is kept as written).
local function unescape(s)
	return (s:gsub("&(#?%w+);", function(ent)
		if ent:sub(1, 1) == "#" then
			local cp
			if ent:sub(2, 2) == "x" or ent:sub(2, 2) == "X" then
				cp = tonumber(ent:sub(3), 16)
			else
				cp = tonumber(ent:sub(2))
			end
			return utf8_char(cp)
		end
		return ENTITIES[ent]
	end))
end

-- A name for logs, texts and comparisons: entities read, control characters
-- removed, trimmed, at most NAME_MAX characters (UTF-8 aware); nil when
-- nothing is left.
local function clean_name(s)
	if type(s) ~= "string" then
		return nil
	end
	local cdata = s:match("^%s*<!%[CDATA%[(.-)%]%]>%s*$")
	if cdata then
		s = cdata
	else
		s = unescape(s)
	end
	s = s:gsub("%c", ""):gsub("^%s+", ""):gsub("%s+$", "")
	local chars, cut = 0, #s
	for i = 1, #s do
		local b = s:byte(i)
		if b < 0x80 or b > 0xBF then
			chars = chars + 1
			if chars > als.NAME_MAX then
				cut = i - 1
				break
			end
		end
	end
	s = s:sub(1, cut)
	if s == "" then
		return nil
	end
	return s
end

-- Each element <tag ...>inner</tag> of `xml`, in order, at most `max` (a
-- self-closed <tag/> has an empty inner). Plain searches only: linear in the
-- reply, whatever it holds.
local function elements(xml, tag, max)
	local out, pos = {}, 1
	local open, close = "<" .. tag, "</" .. tag .. ">"
	while #out < max do
		local s, e = xml:find(open, pos, true)
		if not s then
			break
		end
		local c = xml:sub(e + 1, e + 1)
		if c == ">" or c == "/" or c:find("^%s$") then
			local gt = xml:find(">", e + 1, true)
			if not gt then
				break
			end
			if xml:sub(gt - 1, gt - 1) == "/" then
				out[#out + 1] = ""
				pos = gt + 1
			else
				local cs, ce = xml:find(close, gt + 1, true)
				if not cs then
					break
				end
				out[#out + 1] = xml:sub(gt + 1, cs - 1)
				pos = ce + 1
			end
		else
			pos = e + 1
		end
	end
	return out
end

-- The trimmed text of the first <tag> of `rec`, or nil.
local function field(rec, tag)
	local v = elements(rec, tag, 1)[1]
	if v == nil then
		return nil
	end
	return (v:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- A whole number within lo..hi, written as one, else nil.
local function int_field(rec, tag, lo, hi)
	local v = field(rec, tag)
	if v == nil or #v > 12 or not v:find("^%-?%d+$") then
		return nil
	end
	return num.within(tonumber(v), lo, hi)
end

local function number_field(rec, tag)
	local v = field(rec, tag)
	if v == nil or #v > 24 then
		return nil
	end
	return num.finite(v)
end

local function bool_field(rec, tag)
	local v = field(rec, tag)
	v = v and v:lower()
	if v == "true" or v == "1" then
		return true
	elseif v == "false" or v == "0" then
		return false
	end
	return nil
end

local function toggle_of(v)
	if v == nil or v == als.NO_TOGGLE then
		return nil
	end
	return v
end

-- A scene id given to this module: a whole number within 0..ID_MAX, else nil.
local function scene_id(v)
	local n = num.finite(v)
	if n == nil or n ~= math.floor(n) then
		return nil
	end
	return num.within(n, 0, als.ID_MAX)
end

-- A reply checked for shape: the text, or nil and why.
local function reply_text(xml)
	if type(xml) ~= "string" then
		return nil, "no answer"
	elseif xml == "" then
		return nil, "an empty answer"
	elseif #xml > als.REPLY_MAX then
		return nil, string.format("an answer over %d bytes", als.REPLY_MAX)
	end
	return xml
end

-- GET_SCENE_LIST's answer: the scenes in the order given, or nil and why.
local function parse_list(xml)
	local text, why = reply_text(xml)
	if not text then
		return nil, why
	end
	local recs = elements(text, "scene_info", als.SCENES_MAX)
	if #recs == 0 then
		return nil, "no scene_info record"
	end
	local out, seen, bad = {}, {}, 0
	for _, rec in ipairs(recs) do
		local id, name = int_field(rec, "scene_id", 0, als.ID_MAX), clean_name(field(rec, "name"))
		if id == nil or name == nil or seen[id] then
			bad = bad + 1
		else
			seen[id] = true
			out[#out + 1] = { id = id, name = name, active = bool_field(rec, "is_active") == true,
				ramp = bool_field(rec, "ramp_capable"), toggle_id = toggle_of(int_field(rec, "toggle_id", 0, als.ID_MAX)) }
		end
	end
	if #out == 0 then
		return nil, "no readable scene_info record"
	end
	return out, bad
end

-- One element of a member (a target).
local function parse_element(e)
	return {
		level = number_field(e, "level"),
		level_enabled = bool_field(e, "levelEnabled"),
		color_enabled = bool_field(e, "colorEnabled"),
		x = number_field(e, "colorX"),
		y = number_field(e, "colorY"),
		mode = int_field(e, "colorMode", 0, 1000),
		cct = number_field(e, "colorTemperature"),
		delay = number_field(e, "delay"),
		rate = number_field(e, "levelRate"),
	}
end

-- The element whose level the scene ends at: the last with a level that is
-- not disabled (a level with no flag counts as enabled, so the checks of the
-- capture apply to it), or nil.
local function target_of(els)
	for i = #els, 1, -1 do
		local e = els[i]
		if e.level ~= nil and e.level_enabled ~= false then
			return e
		end
	end
	return nil
end

-- GET_SCENE's answer for scene `want`: the scene, or nil and why.
local function parse_scene(xml, want)
	local text, why = reply_text(xml)
	if not text then
		return nil, why
	end
	local body = elements(text, "AdvScene", 1)[1]
	if body == nil then
		return nil, "no AdvScene record"
	end
	local member_xml = elements(body, "AdvSceneMember", als.MEMBERS_MAX)
	local head = body:gsub("<AdvSceneMember.-</AdvSceneMember>", "")
	local id = int_field(head, "scene_id", 0, als.ID_MAX)
	if id ~= nil and want ~= nil and id ~= want then
		return nil, "an answer for another scene"
	end
	local scene = { id = id or want, name = clean_name(field(head, "name")),
		toggle_id = toggle_of(int_field(head, "toggle_id", 0, als.ID_MAX)), members = {} }
	for _, m in ipairs(member_xml) do
		local dev = int_field(m, "device_id", 1, als.ID_MAX)
		if dev then
			local els = {}
			for _, e in ipairs(elements(m, "element", als.ELEMENTS_MAX)) do
				els[#els + 1] = parse_element(e)
			end
			scene.members[#scene.members + 1] = { device_id = dev, elements = els, target = target_of(els) }
		end
	end
	return scene
end

-- The area's lamps, from a list or a set: { set, list (rid order) }.
local function lamp_set(lamps)
	local set, list = {}, {}
	if type(lamps) ~= "table" then
		return { set = set, list = list }
	end
	local function take(v)
		local rid = hue_model.resource_id(v)
		if rid and not set[rid] then
			set[rid] = true
			list[#list + 1] = rid
		end
	end
	if lamps[1] ~= nil then
		for _, v in ipairs(lamps) do
			take(v)
		end
	else
		for k, v in pairs(lamps) do
			if v == true then
				take(k)
			end
		end
	end
	table.sort(list)
	return { set = set, list = list }
end

local function sorted_set(set)
	local list = {}
	for k in pairs(set) do
		list[#list + 1] = k
	end
	table.sort(list)
	return list
end

-- The client ----------------------------------------------------------------------------------

local Als = {}
Als.__index = Als

function als.new(deps)
	deps = type(deps) == "table" and deps or {}
	return setmetatable({
		c4 = deps.c4,
		log = deps.log or default_log,
		now_fn = deps.now,
		member_of = deps.member_of,
		cache = {},        -- scene id -> { name, at (ms), scene }: GET_SCENE's members (MEMBERS_TTL_S)
		skip_until = nil,  -- ms: no read before then (SLOW_SKIP_S)
		last_ms = nil,     -- how long the last call took
		said = {},         -- what is said once per run
	}, Als)
end

-- The runtime, read at each call: the injected table, else the C4 global (on
-- a dev build, the dev loop's proxy table).
function Als:runtime()
	return self.c4 or C4
end

function Als:now()
	if type(self.now_fn) == "function" then
		local ok, t = pcall(self.now_fn)
		t = ok and num.finite(t) or nil
		if t then
			return t
		end
	end
	local ok, t = pcall(function(c4)
		return c4:GetTime()
	end, self:runtime())
	t = ok and num.finite(t) or nil
	return t or os.time() * 1000
end

function Als:say_once(key, fmt, ...)
	if self.said[key] then
		return
	end
	self.said[key] = true
	self.log.info(fmt, ...)
end

-- One call into the runtime, protected and timed: ok, result. A call slower
-- than SLOW_MS skips the agent for SLOW_SKIP_S.
function Als:call(what, fn)
	local t0 = self:now()
	local ok, result = pcall(fn, self:runtime())
	local t1 = self:now()
	local ms = math.max(0, t1 - t0)
	self.last_ms = ms
	self.log.debug("als: %s: %s in %d ms", what, ok and type(result) or "an error", ms)
	if not ok then
		self.log.debug("als: %s failed: %s", what, util.echo(result, 200))
	end
	if ms > als.SLOW_MS then
		self.skip_until = t1 + als.SLOW_SKIP_S * 1000
		self.log.warn("als: %s took %d ms, more than %d: the Advanced Lighting agent is not asked for %d s", what, ms,
			als.SLOW_MS, als.SLOW_SKIP_S)
	end
	return ok, result
end

-- True inside a SLOW_SKIP_S window.
function Als:skipping()
	if self.skip_until == nil then
		return false
	end
	if self:now() < self.skip_until then
		return true
	end
	self.skip_until = nil
	return false
end

-- The lowest device id among a lookup's keys; with `files`, only an entry
-- whose driverFileName, when it says one, is the agent's.
local function lowest_id(t, files)
	if type(t) ~= "table" then
		return nil
	end
	local best
	for k, info in pairs(t) do
		local id = scene_id(k)
		if id and id >= 1 and not (files and type(info) == "table" and type(info.driverFileName) == "string"
			and info.driverFileName ~= als.AGENT_C4I) then
			if best == nil or id < best then
				best = id
			end
		end
	end
	return best
end

function Als:find()
	if not enabled() then
		return nil, WHY.off
	end
	local ok, t = self:call("GetDevicesByC4iName", function(c4)
		return c4:GetDevicesByC4iName(als.AGENT_C4I)
	end)
	local id = ok and lowest_id(t) or nil
	if id then
		return id
	end
	ok, t = self:call("GetDevices", function(c4)
		return c4:GetDevices({ C4iNames = als.AGENT_C4I })
	end)
	id = ok and lowest_id(t, true) or nil
	if id then
		return id
	end
	self:say_once("find", "als: the Advanced Lighting agent (%s) was not found: no Advanced Lighting scene is "
		.. "captured or activated", als.AGENT_C4I)
	return nil, "the agent was not found"
end

-- One UI request to the agent: the reply, or nil and why.
function Als:request(agent, req, params)
	local ok, r = self:call(req, function(c4)
		return c4:SendUIRequest(agent, req, params)
	end)
	if not ok then
		return nil, "the request failed"
	end
	return r
end

function Als:list_of(agent)
	local xml, why = self:request(agent, "GET_SCENE_LIST", {})
	if why then
		return nil, why
	end
	local list, bad = parse_list(xml)
	if not list then
		self.log.debug("als: GET_SCENE_LIST: %s", bad)
		return nil, bad
	end
	local active = 0
	for _, s in ipairs(list) do
		active = active + (s.active and 1 or 0)
	end
	self.log.debug("als: %d scenes listed, %d active%s", #list, active,
		bad > 0 and string.format(", %d records not read", bad) or "")
	return list
end

function Als:scene_of(agent, id)
	local xml, why = self:request(agent, "GET_SCENE", { SCENE_ID = tostring(id) })
	if why then
		return nil, why
	end
	local scene, perr = parse_scene(xml, id)
	if not scene then
		self.log.debug("als: GET_SCENE %d: %s", id, perr)
		return nil, perr
	end
	return scene
end

function Als:list()
	if not enabled() then
		return nil, WHY.off
	end
	local agent, why = self:find()
	if not agent then
		return nil, why
	end
	return self:list_of(agent)
end

function Als:scene(id)
	if not enabled() then
		return nil, WHY.off
	end
	id = scene_id(id)
	if id == nil then
		return nil, "no scene id"
	end
	local agent, why = self:find()
	if not agent then
		return nil, why
	end
	return self:scene_of(agent, id)
end

-- The members cache ---------------------------------------------------------------------------

function Als:cached(id, name, now)
	local e = self.cache[id]
	if e and e.name == name and now - e.at < als.MEMBERS_TTL_S * 1000 and now >= e.at then
		return e.scene
	end
	return nil
end

function Als:remember(id, name, scene, now)
	local cache = self.cache
	cache[id] = { name = name, at = now, scene = scene }
	local n, oldest = 0, nil
	for k, e in pairs(cache) do
		if now - e.at >= als.MEMBERS_TTL_S * 1000 or now < e.at then
			cache[k] = nil
		else
			n = n + 1
			if oldest == nil or e.at < cache[oldest].at then
				oldest = k
			end
		end
	end
	if n > als.CACHE_MAX and oldest ~= nil then
		cache[oldest] = nil
	end
end

-- member_of, checked, once per device id in `memo`: { kind, lamps, set,
-- scene, group }, or nil (not one of ours, or unresolved).
function Als:member(device_id, memo)
	local m = memo[device_id]
	if m ~= nil then
		return m or nil
	end
	local got
	if type(self.member_of) == "function" then
		local ok, r = pcall(self.member_of, device_id)
		if ok then
			got = r
		else
			self.log.warn("als: member_of failed: %s", util.echo(r, 200))
		end
	end
	m = false
	if type(got) == "table" then
		local lamps, set = {}, {}
		for _, v in ipairs(type(got.lamps) == "table" and got.lamps or {}) do
			local rid = hue_model.resource_id(v)
			if rid and not set[rid] and #lamps < als.LAMPS_MAX then
				set[rid] = true
				lamps[#lamps + 1] = rid
			end
		end
		local scene, group = hue_model.resource_id(got.scene), hue_model.resource_id(got.group)
		local kind = got.kind
		if kind ~= "light" and kind ~= "group" and kind ~= "scene" then
			kind = scene and "scene" or group and "group" or #lamps == 1 and "light" or "group"
		end
		m = { kind = kind, lamps = lamps, set = set, scene = scene, group = group }
	end
	memo[device_id] = m
	return m or nil
end

-- The capture (2.7 "The capture") -------------------------------------------------------------

-- One scene against the area (2.7 steps 4 and 5): { relevant, cover, n,
-- hue_scenes, others, members, all_off, agrees, checked, units }.
function Als:judge(scene, area, view_at, memo)
	local r = { cover = {}, n = 0, hue_scenes = {}, others = 0, members = #scene.members, relevant = false }
	local reaching, seen_scene = {}, {}
	for _, m in ipairs(scene.members) do
		local mm = self:member(m.device_id, memo)
		if not mm then
			r.others = r.others + 1
		else
			local hit = false
			for _, rid in ipairs(mm.lamps) do
				if area.set[rid] then
					hit = true
					if not r.cover[rid] then
						r.cover[rid] = true
						r.n = r.n + 1
					end
				end
			end
			if mm.kind == "scene" and mm.scene and not seen_scene[mm.scene] then
				seen_scene[mm.scene] = true
				r.hue_scenes[#r.hue_scenes + 1] = mm.scene
			end
			if hit then
				reaching[#reaching + 1] = { m = m, mm = mm }
			end
		end
	end
	table.sort(r.hue_scenes)
	if r.n == 0 then
		return r
	end
	r.relevant = true
	-- (a) an all-off look: every member reaching the area's lamps at an enabled level of 0.
	local off = 0
	for _, x in ipairs(reaching) do
		if x.m.target and x.m.target.level == 0 then
			off = off + 1
		end
	end
	r.all_off = off == #reaching
	-- (b) the Hue Light members of the area's lamps against the lamps' views as of t_cap.
	r.agrees, r.checked, r.units = true, false, true
	for _, x in ipairs(reaching) do
		local t, rid = x.m.target, x.mm.lamps[1]
		if x.mm.kind == "light" and t and rid and area.set[rid] then
			local level = num.within(t.level, 0, 100)
			if level == nil then
				r.units = false
			else
				local view
				if type(view_at) == "function" then
					local ok, v = pcall(view_at, rid)
					view = ok and type(v) == "table" and v or nil
				end
				if view and (view.on == true or view.on == false) then
					r.checked = true
					local want = level > 0
					local bri = num.finite(view.brightness)
					if view.on ~= want or (want and bri ~= nil and math.abs(bri - level) > als.MATCH_TOL) then
						r.agrees = false
					end
				end
			end
		end
	end
	return r
end

-- The active scenes worth reading, in id order, with the companions known
-- from the list alone left out (by name, and as the toggle_id of a listed
-- scene that is no companion).
local function candidates_of(list, companions)
	local names = {}
	for _, s in ipairs(list) do
		names[s.name:lower()] = true
	end
	for _, s in ipairs(list) do
		local base = s.name:lower():match("^(.-)%s*%(toggle%)$")
		if base and base ~= "" and names[base] then
			companions[s.id] = true
		end
	end
	for _, s in ipairs(list) do
		if not companions[s.id] and s.toggle_id and s.toggle_id ~= s.id then
			companions[s.toggle_id] = true
		end
	end
	local out = {}
	for _, s in ipairs(list) do
		if s.active and not companions[s.id] then
			out[#out + 1] = s
		end
	end
	table.sort(out, function(a, b) return a.id < b.id end)
	return out
end

-- Step 2: the members of each candidate, from the cache or one GET_SCENE
-- each, within MAX_SCENE_READS and the budget. The scenes read (as { info,
-- scene }), how many were left unread, or nil and why.
function Als:read_candidates(agent, candidates, companions, start)
	local read, reads, unread = {}, 0, 0
	for _, s in ipairs(candidates) do
		if not companions[s.id] then
			local now = self:now()
			local sc = self:cached(s.id, s.name, now)
			if not sc then
				if reads >= als.MAX_SCENE_READS then
					unread = unread + 1
				else
					if now - start >= als.CAPTURE_BUDGET_MS then
						return nil, string.format("the time budget of %d ms was spent", als.CAPTURE_BUDGET_MS)
					elseif self:skipping() then
						return nil, "the agent answered too slowly"
					end
					reads = reads + 1
					local got, why = self:scene_of(agent, s.id)
					if not got then
						return nil, string.format("scene %d could not be read (%s)", s.id, tostring(why))
					end
					if got.name and got.name:lower() ~= s.name:lower() then
						return nil, string.format("scene %d answered with another name", s.id)
					end
					got.name = s.name
					self:remember(s.id, s.name, got, self:now())
					sc = got
				end
			end
			if sc then
				read[#read + 1] = { info = s, scene = sc }
				if sc.toggle_id and sc.toggle_id ~= s.id then
					companions[sc.toggle_id] = true
				end
			end
		end
	end
	return read, unread
end

function Als:capture(lamps, opts)
	if not enabled() then
		return nil, WHY.off
	end
	opts = type(opts) == "table" and opts or {}
	local at = num.finite(opts.at)
	if at == nil then
		return nil, "no trigger time"
	elseif opts.ready == false then
		return nil, "the Hue registry has not synced"
	elseif self:skipping() then
		return nil, "the agent is not asked: a call was too slow"
	end
	local area = lamp_set(lamps)
	if #area.list == 0 then
		return nil, "no lamp to cover"
	end
	local start = self:now()
	local late = at + als.ASOF_READ_MAX_S * 1000
	if start > late then
		return nil, string.format("too late: %d ms after the trigger", start - at)
	end
	local agent, why = self:find()
	if not agent then
		return nil, why
	end
	local list
	list, why = self:list_of(agent)
	if not list then
		return nil, "the scene list: " .. tostring(why)
	end
	local listed = self:now()
	if listed > late then
		return nil, string.format("the scene list came too late: %d ms after the trigger", listed - at)
	elseif self:skipping() then
		return nil, "the agent answered too slowly"
	end
	local companions = {}
	local candidates = candidates_of(list, companions)
	if #candidates == 0 then
		return nil, "no Advanced Lighting scene is active"
	end
	local read, unread = self:read_candidates(agent, candidates, companions, start)
	if not read then
		return nil, unread
	end
	return self:choose(read, unread, companions, area, opts.view_at)
end

-- Steps 4 to 7: the relevant, eligible scene covering most of the area's
-- lamps (ties: the lowest id), as the fact, or nil and the notes. A scene
-- read before a later one named it as its toggle is still a companion here.
function Als:choose(read, unread, companions, area, view_at)
	local memo, notes, best, best_r, eligible = {}, {}, nil, nil, 0
	for _, x in ipairs(read) do
		local s = x.info
		if not companions[s.id] then
			local name = util.echo(s.name, als.NAME_MAX)
			local r = self:judge(x.scene, area, view_at, memo)
			local skip
			if r.relevant and r.all_off then
				skip = string.format("Advanced Lighting scene %s is an all-off look: not captured", name)
			elseif r.relevant and not r.units then
				skip = string.format("Advanced Lighting scene %s has a level outside 0 to 100: not captured", name)
			elseif r.relevant and not r.agrees then
				skip = string.format("Advanced Lighting scene %s was not the room's look before the trigger: not captured",
					name)
			end
			if skip then
				notes[#notes + 1] = skip
				self.log.info("als: %s", skip)
			elseif r.relevant then
				eligible = eligible + 1
				if best == nil or r.n > best_r.n or (r.n == best_r.n and s.id < best.id) then
					best, best_r = s, r
				end
			end
		end
	end
	if unread > 0 then
		notes[#notes + 1] = string.format("%d active scenes were not read (at most %d a trigger)", unread,
			als.MAX_SCENE_READS)
		self.log.info("als: %s", notes[#notes])
	end
	if best == nil then
		if #notes == 0 then
			notes[1] = "no active Advanced Lighting scene holds the sync's lamps"
		end
		return nil, table.concat(notes, "; ")
	end
	local fact = { id = best.id, name = best.name, members = best_r.members, cover = best_r.cover,
		hue_scenes = best_r.hue_scenes, others = best_r.others, at = self:now(), checked = best_r.checked }
	local text = string.format("Advanced Lighting scene %s captured: %d of %d lamps, %d other loads%s%s",
		util.echo(best.name, als.NAME_MAX), best_r.n, #area.list, best_r.others, best_r.checked and "" or ", unchecked",
		eligible > 1 and string.format("; %d other scenes also held them and are not returned", eligible - 1) or "")
	notes[#notes + 1] = text
	self.log.info("als: %s", text)
	return fact, table.concat(notes, "; ")
end

-- The return (2.7 "The return") ---------------------------------------------------------------

function Als:check(fact, sync_scope)
	if not enabled() then
		return false, WHY.off
	end
	local id = type(fact) == "table" and scene_id(fact.id) or nil
	local name = type(fact) == "table" and type(fact.name) == "string" and fact.name or nil
	if id == nil or name == nil then
		return false, WHY.none
	elseif self:skipping() then
		return false, WHY.agent
	end
	local agent = self:find()
	if not agent then
		return false, WHY.agent
	end
	local list = self:list_of(agent)
	if not list then
		return false, WHY.agent
	end
	local entry
	for _, s in ipairs(list) do
		if s.id == id then
			entry = s
			break
		end
	end
	if not entry or entry.name:lower() ~= name:lower() then
		self.log.info("als: Advanced Lighting scene %s (id %d): %s", util.echo(name, als.NAME_MAX), id,
			entry and "renamed since the capture" or "gone since the capture")
		return false, WHY.changed
	elseif self:skipping() then
		return false, WHY.agent
	end
	local scene = self:scene_of(agent, id)
	if not scene then
		return false, WHY.agent
	elseif scene.name and scene.name:lower() ~= name:lower() then
		return false, WHY.changed
	end
	self:remember(id, entry.name, scene, self:now())
	local memo, scope = {}, {}
	for _, m in ipairs(scene.members) do
		local mm = self:member(m.device_id, memo)
		for _, rid in ipairs(mm and mm.lamps or {}) do
			scope[rid] = true
		end
	end
	for _, rid in ipairs(sorted_set(type(fact.cover) == "table" and fact.cover or {})) do
		if not scope[rid] then
			self.log.info("als: Advanced Lighting scene %s no longer holds a lamp it held at the capture",
				util.echo(name, als.NAME_MAX))
			return false, WHY.changed, scope
		end
	end
	if type(sync_scope) == "table" then
		for _, rid in ipairs(sorted_set(scope)) do
			if not sync_scope[rid] then
				return false, WHY.reach, scope
			end
		end
	end
	return true, nil, scope
end

function Als:activate(fact)
	if not enabled() then
		return false, WHY.off
	end
	local id = type(fact) == "table" and scene_id(fact.id) or nil
	if id == nil then
		return false, WHY.none
	end
	local agent = self:find()
	if not agent then
		return false, WHY.agent
	end
	local ok = self:call("ACTIVATE_SCENE", function(c4)
		return c4:SendToDevice(agent, "ACTIVATE_SCENE", { SCENE_ID = id })
	end)
	if not ok then
		return false, WHY.call
	end
	self.log.info("als: Advanced Lighting scene %s (id %d) activated", util.echo(fact.name or "?", als.NAME_MAX), id)
	return true
end

-- For specs: the parsers alone.
als.parse_list = parse_list
als.parse_scene = parse_scene
als.clean_name = clean_name

return als
