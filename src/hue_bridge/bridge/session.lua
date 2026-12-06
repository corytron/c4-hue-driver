-- bridge/session.lua: the rules of a room session and its two memory
-- structures, for the sync box restore (#613; docs/syncbox-restore-design.md
-- 2.2 and 2.3, DD12, DD20, DD23, the interface 5.13 and the constants 5.0).
-- A session is the span in which an area's capture of the room's light is
-- held: it opens at the room's power-on or a Control4 start of a sync and
-- ends at the room's off or a Control4 stop (the owner's A2 and A4). This
-- module decides; bridge/entertainment.lua takes the capture, keeps it and
-- returns it, bridge/syncboxes.lua checks the box's messages and
-- bridge/scenes.lua keeps the scene trail.
--
-- Pure: no C4 call, no timer, no I/O and no clock (every time is the
-- caller's argument), no global. It requires nothing of entertainment.lua or
-- scenes.lua, which require it. Every function returns an answer for any
-- input and never raises.
--
--   local session = require("bridge.session")
--   session.t_cap(event, via, at_ms) -> seconds | nil
--        2.3's table: the moment a capture is "as of": `at` less LOOKBACK_S
--        for a room_on and a start by programming (or by anything but a
--        Navigator), `at` itself for a Navigator's press; a room_off and a
--        user_disable give their own `at` (the return's stopped_at). nil for
--        another event or an `at` that is no number. `at_ms` is the box's
--        epoch milliseconds; the answer is epoch seconds, not rounded.
--   session.accept(state, msg, now_ms) -> ok, why
--        the timing rules of a HUE_SYNCBOX_ROOM message (5.7, RC93, RC107):
--        msg = { event, area_id, at (epoch ms), seq, via, device_id }; `at`
--        within ACCEPT_PAST_S behind and ACCEPT_FUTURE_S ahead of now_ms, a
--        `seq` newer than the box's last, and the same event for the same
--        area within DEDUP_S of the last one accepted is one, unless an event
--        of the other kind (capture or return) for the area was accepted
--        between them (a bounce, a re-click). `state` is the caller's table
--        per box (a HELLO gives it a fresh one), updated here.
--        why is one English phrase.
--   session.on_capture(held, pending, age_h, event, via, streamed)
--        -> "capture" | "ignore" | "cancel_return" | "replace", why
--        DD23 for a capture trigger: nothing held, a capture; a return
--        pending, it is cancelled and the capture kept (RC131); nothing
--        streamed in the session and no lamp streaming, a room_on or a
--        Navigator's user_enable replaces the capture and a user_enable by
--        programming (or with no via) keeps it (RC129, RC130); a lamp has
--        streamed, the capture is kept, unless it is older than SESSION_MAX_H
--        and the trigger is a room_on (RC101).
--   session.ring_new(opts) -> ring          a lamp's recent views (2.3)
--        ring:add(at_s, view, spaced) -> bool   a copy of the view, heard at
--             at_s (0: the baseline "before anything seen"); entries stay in
--             time order and an entry at the same time is replaced. With
--             `spaced` (a dynamic or time-based scene animates the lamp) a
--             view less than RING_SPACING_S after the newest is not a list
--             entry, unless its `on` differs; the newest such view is held
--             apart (the tail) until a later entry supersedes it, so the
--             lamp's newest view is never lost (a static look that ends a
--             dynamic burst). Over RING_MAX the entry closest to the one
--             before it goes (never the oldest or the newest), so the view
--             from before a burst of changes survives it.
--        ring:at(t_s) -> view | nil, at, first_sight   a copy of the newest
--             view heard at or before t_s; with none that old, the oldest
--             (first sight, PB2 (c), first_sight true); nil when empty.
--             ring:at(math.huge) is the newest.
--        ring:prune(now_s) -> removed   drops the views older than the
--             horizon (below) except the newest of them
--        ring:count(), ring:entries()   for specs and diagnostics
--        opts = { keep_s, max, spacing_s }, each defaulting to the module's
--        constants as they are when used.
--   session.trail_new(opts) -> trail        a Hue group's scene records (2.3)
--        trail:open(rec) -> rec | nil, why   a copy of rec's plain fields
--             ({ scene, smart, action, from, seq, ... }), open (to nil); an
--             open record of the same scene is closed at `from` first (a new
--             activation). from = 0 is the resync's seed.
--        trail:close(scene_rid, to_s) -> n   closes the scene's open records
--        trail:as_of(t_s) -> rec | nil      a copy of the record active at
--             t_s (from <= t_s and to nil or later than t_s); of several, the
--             latest from, then the higher seq, then the later opened
--        trail:prune(now_s) -> removed   drops the records closed before the
--             horizon; at most TRAIL_MAX records are kept at any time (the
--             oldest closed goes first, an open one only when all are open)
--        trail:count(), trail:records()
--        opts = { keep_s, max }.
--   session.encode(record) -> table | nil, notes
--        the persisted form of the held captures (2.3, DD12), plain data
--        only: { v = VERSION, hue_bridge_id, saved_at, areas = { [area rid] =
--        { at, trigger, via, room_at, return_armed_at, return_ambient, ambient,
--        als, lamps =
--        { [rid] = { on, brightness, x, y, mirek, color_mode, gradient,
--        gradient_mode, effect, streamed, light, scene = <scene rid> } },
--        scenes = { [scene rid] = <scene fact> } } } }: each scene fact once,
--        referenced by its lamps; a field that is not what it should be is
--        left out; an area over PERSIST_MAX lamps, or one that would take
--        the record over PERSIST_TOTAL, or past PERSIST_AREAS_MAX areas, is
--        left out (held in memory only) and named in `notes`, a list of
--        phrases. The input is the in-memory shape: the same, with each
--        lamp's `scene` the fact itself (a scene rid naming an entry of the
--        area's `scenes` is read too, so encode(encode(r)) is encode(r)).
--        nil only for a record that is no table. With no area left the
--        answer has empty `areas`, which decode reads as no record.
--   session.decode(table, ok) -> record | nil, why_or_notes
--        the persisted record checked before it is applied (2.3): the same
--        VERSION, the Hue bridge's own id (ok.hue_bridge_id, compared without
--        case), saved_at no later than ok.now + CLOCK_SLACK_S and at most
--        SESSION_MAX_H old; per area, its id a rid, ok.area(id) true, its
--        `at` within the same bounds, its fields typed and ranged (a
--        mistyped one drops the area); per lamp, its rid a rid, ok.lamp(rid)
--        true and its fields typed and ranged (else the lamp is dropped); a
--        scene fact or an Advanced Lighting fact that fails its checks is
--        dropped alone (the lamps then take the Hue-state path). The answer
--        has each lamp's `scene` resolved to its fact and no `scenes` map.
--        nil and why when nothing is left; on success the second value is
--        the list of what was dropped. A tombstone {} is no record. ok.area
--        and ok.lamp are the caller's existence checks (missing: taken as
--        true; raising: false).
--   session.reconcile(record, room, now_s) -> "keep" | "drop" | "run_return"
--        DD23 for a HELLO only, never a STATE (RC132): a return armed within
--        RETURN_RESUME_S of now_s runs (RC133; one older is dropped as a
--        missed edge); else a hello of "off" over a capture taken with the
--        room "on" or "unknown" drops it (a room_off was missed: never return
--        from a missed edge); anything else keeps it (a hello of "on" or
--        "unknown", or of "off" over a capture taken with the room off,
--        RC134). `record` is one area's: { room_at, return_armed_at }.
--   session.horizon_s() -> seconds   how far back the ring and the trail keep
--        history: RING_KEEP_S, or the oldest t_cap an accepted trigger can
--        ask for (ACCEPT_PAST_S + LOOKBACK_S) when that is further
--
-- Times: `at` on the wire is epoch milliseconds (the box's GetTime); every
-- other time here is epoch seconds as the caller's clock gives them.

local num = require("common.num")
local hue_model = require("bridge.hue_model")

local session = {}

-- The persisted record's version (2.3); another one is no record.
session.VERSION = 1

-- 2.3, DD20: a room_on or a programmed start is captured as of its `at` less
-- this; RM8 tunes it.
session.LOOKBACK_S = 3

-- 2.3: a trigger whose `at` is further behind or ahead of the bridge's clock
-- is refused (a late message must not capture a state that has moved on).
session.ACCEPT_PAST_S = 30
session.ACCEPT_FUTURE_S = 5

-- RC93: the same event for the same area within this many seconds is one.
session.DEDUP_S = 5

-- 2.3: the lamp ring.
session.RING_KEEP_S = 30
session.RING_MAX = 16
session.RING_SPACING_S = 5

-- 2.3: records per scene trail.
session.TRAIL_MAX = 4

-- DD23: the age cap of a session.
session.SESSION_MAX_H = 14

-- 2.3: lamps in the persisted record, per area and in all; and the most
-- areas it holds (one per sync box; not a contract value: a bound against a
-- forged or corrupted record).
session.PERSIST_MAX = 64
session.PERSIST_TOTAL = 128
session.PERSIST_AREAS_MAX = 16

-- 2.2 step 3, DD28: the longest a return waits for the area's stream to end.
session.RETURN_WAIT_MAX_S = 60

-- 2.3, RC133: an armed return older than this at the first hello after a
-- restart is dropped, not run.
session.RETURN_RESUME_S = 120

-- 2.9: a self-stop is written to Last Action only after a stream this long.
session.SELF_STOP_SAY_S = 30

-- How far in the future a persisted time may lie and still be read (the same
-- controller's clock; a record much newer than the clock is not trusted).
session.CLOCK_SLACK_S = 60

-- The longest scene name kept in a fact (for texts only), in characters.
session.NAME_MAX = 64

-- The words of the wire (5.7).
session.CAPTURE_EVENTS = { room_on = true, user_enable = true }
session.RETURN_EVENTS = { room_off = true, user_disable = true }
session.VIAS = { director = true, room = true, stop = true, navigator = true, programming = true, follow = true }
session.ROOMS = { on = true, off = true, unknown = true }
session.AMBIENTS = { bright = true, dim = true }

-- The scene fact's words (2.3).
local ACTIONS = { static = true, dynamic_palette = true, activate = true }
local GROUP_TYPES = { room = true, zone = true }

-- Helpers ------------------------------------------------------------------------------------

local rid_of = hue_model.resource_id

-- A short word of letters, digits and "_" (a colour mode, an effect, a
-- gradient mode), else nil.
local function token(v, max)
	if type(v) == "string" and #v <= (max or 64) and v:find("^[%w_]+$") then
		return v
	end
	return nil
end

-- A text for logs and rows: its control characters removed, at most `max`
-- characters (UTF-8 aware), else nil when nothing is left.
local function text_of(v, max)
	if type(v) ~= "string" then
		return nil
	end
	v = v:sub(1, max * 4 + 4):gsub("%c", "")
	local chars, cut = 0, #v
	for i = 1, #v do
		local b = v:byte(i)
		if b < 0x80 or b > 0xBF then
			chars = chars + 1
			if chars > max then
				cut = i - 1
				break
			end
		end
	end
	v = v:sub(1, cut)
	if v == "" then
		return nil
	end
	return v
end

-- The keys of a table in a stable order (strings and numbers apart).
local function sorted_keys(t)
	local keys = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b)
		local ta, tb = type(a), type(b)
		if ta ~= tb then
			return ta < tb
		end
		if ta == "number" or ta == "string" then
			return a < b
		end
		return tostring(a) < tostring(b)
	end)
	return keys
end

-- A deep copy of plain data (strings, finite numbers, booleans and tables of
-- them), at most `depth` tables deep; anything else is left out.
local function plain(v, depth)
	local tv = type(v)
	if tv == "string" or tv == "boolean" then
		return v
	elseif tv == "number" then
		return num.finite(v)
	elseif tv ~= "table" or depth <= 0 then
		return nil
	end
	local out = {}
	for k, x in pairs(v) do
		local tk = type(k)
		if tk == "string" or (tk == "number" and num.finite(k)) then
			out[k] = plain(x, depth - 1)
		end
	end
	return out
end

local function bool_or_nil(v)
	if v == true or v == false then
		return v
	end
	return nil
end

-- t_cap, accept, on_capture ------------------------------------------------------------------

function session.t_cap(event, via, at_ms)
	local at = num.finite(at_ms)
	if at == nil then
		return nil
	end
	local s = at / 1000
	if event == "room_on" then
		return s - session.LOOKBACK_S
	elseif event == "user_enable" then
		if via == "navigator" then
			return s
		end
		return s - session.LOOKBACK_S
	elseif session.RETURN_EVENTS[event] then
		return s
	end
	return nil
end

function session.accept(state, msg, now_ms)
	if type(state) ~= "table" then
		return false, "no state for the box"
	end
	if type(msg) ~= "table" then
		return false, "no message"
	end
	if not (session.CAPTURE_EVENTS[msg.event] or session.RETURN_EVENTS[msg.event]) then
		return false, "its event is none of room_on, room_off, user_enable, user_disable"
	end
	local area = msg.area_id
	if type(area) ~= "string" and type(area) ~= "number" then
		return false, "it names no area"
	end
	local now, at, seq = num.finite(now_ms), num.finite(msg.at), num.finite(msg.seq)
	if now == nil then
		return false, "the bridge's clock is not known"
	elseif at == nil then
		return false, "its time is not a number of milliseconds"
	elseif seq == nil then
		return false, "its seq is not a number"
	end
	if at < now - session.ACCEPT_PAST_S * 1000 then
		return false, string.format("its time is more than %d s behind the bridge's clock", session.ACCEPT_PAST_S)
	elseif at > now + session.ACCEPT_FUTURE_S * 1000 then
		return false, string.format("its time is more than %d s ahead of the bridge's clock", session.ACCEPT_FUTURE_S)
	end
	local last_seq = num.finite(state.seq)
	if last_seq ~= nil and seq <= last_seq then
		return false, "its seq is not newer than the box's last"
	end
	state.seq = seq
	-- The dedupe's memory: the `at` of the last accepted message per event
	-- and area, forgotten once older than DEDUP_S (so it stays small).
	local last = type(state.last) == "table" and state.last or {}
	state.last = last
	local window = session.DEDUP_S * 1000
	for k, t in pairs(last) do
		if type(t) ~= "number" or math.abs(at - t) >= window then
			last[k] = nil
		end
	end
	local key = msg.event .. "|" .. tostring(area)
	if last[key] ~= nil then
		return false, string.format("the same event for the same area within %d s", session.DEDUP_S)
	end
	last[key] = at
	-- An accepted event of the other kind ends the dedupe of this kind for the
	-- area: on, off, on is a bounce and disable, enable, disable a re-click,
	-- each one real (DD23 (a) needs the second capture trigger to cancel the
	-- return, and a return trigger after a cancelling click arms it again).
	local other = session.CAPTURE_EVENTS[msg.event] and session.RETURN_EVENTS or session.CAPTURE_EVENTS
	for event in pairs(other) do
		last[event .. "|" .. tostring(area)] = nil
	end
	return true
end

function session.on_capture(held, pending, age_h, event, via, streamed)
	if not session.CAPTURE_EVENTS[event] then
		return "ignore", "not a capture trigger"
	end
	if not held then
		return "capture", "nothing is held"
	end
	if pending then
		return "cancel_return", "a return was waiting: it is cancelled and the held state stays"
	end
	if not streamed then
		if event == "room_on" then
			return "replace", "nothing synced under the held state: the room's power-on takes it again"
		elseif via == "navigator" then
			return "replace", "nothing synced under the held state: the Navigator's press takes it again"
		end
		return "ignore", "a start by programming keeps the held state"
	end
	local age = num.finite(age_h)
	if event == "room_on" and age ~= nil and age > session.SESSION_MAX_H then
		return "replace", string.format("the held state is older than %d hours", session.SESSION_MAX_H)
	end
	return "ignore", "a lamp has synced under the held state: it stays"
end

-- The history horizon ------------------------------------------------------------------------

function session.horizon_s()
	return math.max(session.RING_KEEP_S, session.ACCEPT_PAST_S + session.LOOKBACK_S)
end

-- The lamp ring ------------------------------------------------------------------------------

local Ring = {}
Ring.__index = Ring

function session.ring_new(opts)
	opts = type(opts) == "table" and opts or {}
	return setmetatable({
		keep_s = num.within(opts.keep_s, 0),
		max = num.int(opts.max, 2),
		spacing_s = num.within(opts.spacing_s, 0),
		list = {},   -- { at, view } in time order, oldest first
		tail = nil,  -- the newest view the spacing left out, { at, view }, newer than every entry
	}, Ring)
end

function Ring:limits()
	return self.keep_s or session.horizon_s(), self.max or math.max(2, session.RING_MAX),
		self.spacing_s or session.RING_SPACING_S
end

-- Over the most entries: the one whose time is closest to the entry before
-- it goes (the densest point of a burst), never the oldest or the newest.
function Ring:thin(max)
	local list = self.list
	while #list > max do
		local best, gap = nil, nil
		for k = 2, #list - 1 do
			local g = list[k].at - list[k - 1].at
			if gap == nil or g < gap then
				best, gap = k, g
			end
		end
		table.remove(list, best or 1)
	end
end

function Ring:add(at_s, view, spaced)
	local at = num.finite(at_s)
	if at == nil or at < 0 or type(view) ~= "table" then
		return false
	end
	local _, max, spacing = self:limits()
	local entry = { at = at, view = plain(view, 4) }
	local list = self.list
	local n = #list
	if spaced and n > 0 then
		local newest = list[n]
		if at >= newest.at and at - newest.at < spacing and newest.view.on == entry.view.on then
			if self.tail == nil or at >= self.tail.at then
				self.tail = entry
			end
			return false
		end
	end
	if self.tail and at >= self.tail.at then
		self.tail = nil
	end
	local i = n
	while i >= 1 and list[i].at > at do
		i = i - 1
	end
	if i >= 1 and list[i].at == at then
		list[i] = entry
	else
		table.insert(list, i + 1, entry)
	end
	self:thin(max)
	return true
end

function Ring:at(t_s)
	local t = tonumber(t_s)
	local list = self.list
	if t == nil or t ~= t or #list == 0 then
		return nil
	end
	local tail = self.tail
	if tail and tail.at <= t and tail.at > list[#list].at then
		return plain(tail.view, 4), tail.at, false
	end
	for i = #list, 1, -1 do
		if list[i].at <= t then
			return plain(list[i].view, 4), list[i].at, false
		end
	end
	return plain(list[1].view, 4), list[1].at, true
end

function Ring:prune(now_s)
	local now = num.finite(now_s)
	if now == nil then
		return 0
	end
	local keep, max = self:limits()
	local cutoff, list, newest_old = now - keep, self.list, nil
	for i = 1, #list do
		if list[i].at <= cutoff then
			newest_old = i
		else
			break
		end
	end
	local removed = 0
	if newest_old and newest_old > 1 then
		for _ = 1, newest_old - 1 do
			table.remove(list, 1)
		end
		removed = newest_old - 1
	end
	local before = #list
	self:thin(max)
	return removed + (before - #list)
end

function Ring:count()
	return #self.list
end

function Ring:entries()
	local out = {}
	for i, e in ipairs(self.list) do
		out[i] = { at = e.at, view = plain(e.view, 4) }
	end
	return out
end

-- The scene trail ----------------------------------------------------------------------------

local Trail = {}
Trail.__index = Trail

function session.trail_new(opts)
	opts = type(opts) == "table" and opts or {}
	return setmetatable({
		keep_s = num.within(opts.keep_s, 0),
		max = num.int(opts.max, 1),
		list = {},   -- records in the order they were opened
	}, Trail)
end

function Trail:limits()
	return self.keep_s or session.horizon_s(), self.max or math.max(1, session.TRAIL_MAX)
end

-- At most `max` records: the closed one that ended first goes, else (all
-- open) the one that began first.
function Trail:cap(max)
	local list = self.list
	while #list > max do
		local victim
		for i, r in ipairs(list) do
			if r.to ~= nil then
				local v = victim and list[victim]
				if not v or r.to < v.to or (r.to == v.to and r.from < v.from) then
					victim = i
				end
			end
		end
		if not victim then
			victim = 1
			for i, r in ipairs(list) do
				if r.from < list[victim].from then
					victim = i
				end
			end
		end
		table.remove(list, victim)
	end
end

function Trail:open(rec)
	if type(rec) ~= "table" then
		return nil, "no record"
	end
	local scene, from = rid_of(rec.scene), num.finite(rec.from)
	if scene == nil then
		return nil, "no scene rid"
	elseif from == nil or from < 0 then
		return nil, "no time it began"
	end
	self:close(scene, from)
	local r = {}
	for k, v in pairs(rec) do
		if type(k) == "string" and (type(v) == "string" or type(v) == "boolean" or num.finite(v)) then
			r[k] = v
		end
	end
	r.scene, r.from, r.to = scene, from, nil
	local list = self.list
	list[#list + 1] = r
	local _, max = self:limits()
	self:cap(max)
	return plain(r, 1)
end

function Trail:close(scene_rid, to_s)
	local scene, to = rid_of(scene_rid), num.finite(to_s)
	if scene == nil or to == nil then
		return 0
	end
	local n = 0
	for _, r in ipairs(self.list) do
		if r.scene == scene and r.to == nil then
			r.to = math.max(to, r.from)
			n = n + 1
		end
	end
	return n
end

function Trail:as_of(t_s)
	local t = tonumber(t_s)
	if t == nil or t ~= t then
		return nil
	end
	local best
	for _, r in ipairs(self.list) do
		if r.from <= t and (r.to == nil or r.to > t) then
			if not best or r.from > best.from
				or (r.from == best.from and (num.finite(r.seq) or 0) >= (num.finite(best.seq) or 0)) then
				best = r
			end
		end
	end
	return best and plain(best, 1) or nil
end

function Trail:prune(now_s)
	local now = num.finite(now_s)
	if now == nil then
		return 0
	end
	local keep, max = self:limits()
	local cutoff, kept, removed = now - keep, {}, 0
	for _, r in ipairs(self.list) do
		if r.to ~= nil and r.to <= cutoff then
			removed = removed + 1
		else
			kept[#kept + 1] = r
		end
	end
	self.list = kept
	local before = #kept
	self:cap(max)
	return removed + (before - #self.list)
end

function Trail:count()
	return #self.list
end

function Trail:records()
	local out = {}
	for i, r in ipairs(self.list) do
		out[i] = plain(r, 1)
	end
	return out
end

-- The persisted record: shared shapes --------------------------------------------------------

-- A list of rids: each one a rid, no repeat, at most `max`; nil when the
-- list is longer (a cut list is unknown, never short) or is no list. With
-- `strict`, any entry that is not a rid makes the whole list nil.
local function rid_list(v, max, strict)
	if type(v) ~= "table" then
		return nil
	end
	local out, seen = {}, {}
	for i = 1, #v do
		local r = rid_of(v[i])
		if r == nil then
			if strict then
				return nil
			end
		elseif not seen[r] then
			seen[r] = true
			out[#out + 1] = r
			if #out > max then
				return nil
			end
		end
	end
	return out
end

-- A set of rids ({ [rid] = true }), at most `max`, else nil.
local function rid_set(v, max, strict)
	if type(v) ~= "table" then
		return nil
	end
	local out, n = {}, 0
	for k, flag in pairs(v) do
		local r = rid_of(k)
		if r == nil or flag ~= true then
			if strict then
				return nil
			end
		else
			out[r] = true
			n = n + 1
			if n > max then
				return nil
			end
		end
	end
	return out
end

-- A Hue scene fact (2.3) checked field by field: nil when it is not one.
-- `strict` (decode): a field that is present and wrong refuses the fact;
-- otherwise (encode) the field is left out.
local function scene_fact(f, strict)
	if type(f) ~= "table" then
		return nil
	end
	local scene = rid_of(f.scene)
	if scene == nil then
		return nil
	end
	local out, bad = { scene = scene }, false
	local function take(name, value)
		if value ~= nil then
			out[name] = value
		elseif f[name] ~= nil then
			bad = true
		end
	end
	take("smart", bool_or_nil(f.smart))
	take("name", text_of(f.name, session.NAME_MAX))
	take("action", ACTIONS[f.action] and f.action or nil)
	take("group_rid", rid_of(f.group_rid))
	take("group_type", GROUP_TYPES[f.group_type] and f.group_type or nil)
	take("level_now", num.within(f.level_now, 0, 100))
	take("level_design", num.within(f.level_design, 0, 100))
	take("targets", rid_list(f.targets, hue_model.SCENE_TARGETS_MAX, strict))
	take("seq", num.within(f.seq, 0))
	if strict and bad then
		return nil
	end
	return out
end

-- An Advanced Lighting fact (2.7): { id, name, members, cover, hue_scenes,
-- at, others }; nil without an id and a name.
local function als_fact(f, strict)
	if type(f) ~= "table" then
		return nil
	end
	local id, name = num.int(f.id, 0, 2147483646), text_of(f.name, session.NAME_MAX)
	if id == nil or id ~= num.finite(f.id) or name == nil then
		return nil
	end
	local out, bad = { id = id, name = name }, false
	local function take(field, value)
		if value ~= nil then
			out[field] = value
		elseif f[field] ~= nil then
			bad = true
		end
	end
	take("members", num.int(f.members, 0, 100000))
	take("others", num.int(f.others, 0, 100000))
	take("cover", rid_set(f.cover, session.PERSIST_TOTAL, strict))
	take("hue_scenes", rid_list(f.hue_scenes, session.PERSIST_MAX, strict))
	take("at", num.within(f.at, 0))
	if strict and bad then
		return nil
	end
	out.cover = out.cover or {}
	out.hue_scenes = out.hue_scenes or {}
	return out
end

-- A gradient's points ({ x, y } each, 0 to 1), at most GRADIENT_MAX; nil
-- when it is not one.
local function points_of(v)
	if type(v) ~= "table" or #v == 0 or #v > hue_model.GRADIENT_MAX then
		return nil
	end
	local out = {}
	for i = 1, #v do
		local p = v[i]
		local x = type(p) == "table" and num.within(p.x, 0, 1) or nil
		local y = type(p) == "table" and num.within(p.y, 0, 1) or nil
		if x == nil or y == nil then
			return nil
		end
		out[i] = { x = x, y = y }
	end
	return out
end

-- The capture's sensor reading (2.6): { bright, source, sensor }.
local function light_of(v)
	if type(v) ~= "table" then
		return nil
	end
	local bright, source = bool_or_nil(v.bright), text_of(v.source, 32)
	if bright == nil then
		return nil
	end
	return { bright = bright, source = source, sensor = bool_or_nil(v.sensor) }
end

-- One lamp's capture fields, checked: the persisted value of each field, or
-- nil when it is absent or wrong (and `bad` true when present and wrong).
local LAMP_CHECKS = {
	{ "on", bool_or_nil },
	{ "brightness", function(v) return num.within(v, 0, 100) end },
	{ "x", function(v) return num.within(v, 0, 1) end },
	{ "y", function(v) return num.within(v, 0, 1) end },
	{ "mirek", function(v) return num.within(v, 50, 1000) end },
	{ "color_mode", function(v) return token(v, 16) end },
	{ "gradient", points_of },
	{ "gradient_mode", token },
	{ "effect", token },
	{ "streamed", bool_or_nil },
	{ "light", light_of },
}

local function lamp_fields(lamp, strict)
	local out = {}
	for _, check in ipairs(LAMP_CHECKS) do
		local name, fn = check[1], check[2]
		local raw = lamp[name]
		if raw ~= nil then
			local value = fn(raw)
			if value == nil and strict then
				return nil, name
			end
			out[name] = value
		end
	end
	out.streamed = out.streamed == true
	return out
end

-- Encode -------------------------------------------------------------------------------------

-- One area's record in the persisted form: the table and its lamp count, or
-- nil and why.
local function encode_area(area)
	if type(area) ~= "table" then
		return nil, "no record"
	end
	local at = num.within(area.at, 0)
	if at == nil then
		return nil, "no capture time"
	end
	local out = {
		at = at,
		trigger = session.CAPTURE_EVENTS[area.trigger] and area.trigger or nil,
		via = session.VIAS[area.via] and area.via or nil,
		room_at = session.ROOMS[area.room_at] and area.room_at or "unknown",
		return_armed_at = num.within(area.return_armed_at, 0),
		return_ambient = session.AMBIENTS[area.return_ambient] and area.return_ambient or nil,
		ambient = session.AMBIENTS[area.ambient] and area.ambient or nil,
		als = als_fact(area.als, false),
		lamps = {},
		scenes = {},
	}
	local known = type(area.scenes) == "table" and area.scenes or {}
	local n = 0
	local lamps = type(area.lamps) == "table" and area.lamps or {}
	for _, key in ipairs(sorted_keys(lamps)) do
		local r, lamp = rid_of(key), lamps[key]
		if r and type(lamp) == "table" then
			local rec = lamp_fields(lamp, false)
			local f = lamp.scene
			if type(f) == "string" then
				f = known[f]
			end
			f = scene_fact(f, false)
			if f then
				out.scenes[f.scene] = out.scenes[f.scene] or f
				rec.scene = f.scene
			end
			out.lamps[r] = rec
			n = n + 1
		end
	end
	return out, n
end

function session.encode(record)
	if type(record) ~= "table" then
		return nil, "no record"
	end
	local out = {
		v = session.VERSION,
		hue_bridge_id = type(record.hue_bridge_id) == "string" and text_of(record.hue_bridge_id, 64) or nil,
		saved_at = num.within(record.saved_at, 0),
		areas = {},
	}
	local notes, total, count = {}, 0, 0
	local areas = type(record.areas) == "table" and record.areas or {}
	for _, id in ipairs(sorted_keys(areas)) do
		local key = rid_of(id)
		local label = key and key:sub(1, 8) or "?"
		if key == nil then
			notes[#notes + 1] = "an area id that is no Hue id is not stored"
		else
			local a, n = encode_area(areas[id])
			if a == nil then
				notes[#notes + 1] = string.format("area %s is not stored: %s", label, n)
			elseif n > session.PERSIST_MAX then
				notes[#notes + 1] = string.format("area %s has %d lamps, more than %d: held in memory only", label, n,
					session.PERSIST_MAX)
			elseif total + n > session.PERSIST_TOTAL then
				notes[#notes + 1] = string.format("area %s would take the record over %d lamps: held in memory only",
					label, session.PERSIST_TOTAL)
			elseif count >= session.PERSIST_AREAS_MAX then
				notes[#notes + 1] = string.format("area %s would take the record over %d areas: held in memory only",
					label, session.PERSIST_AREAS_MAX)
			else
				out.areas[key] = a
				total, count = total + n, count + 1
			end
		end
	end
	return out, notes
end

-- Decode -------------------------------------------------------------------------------------

-- The caller's existence check: missing, true; raising, false.
local function exists(fn, key)
	if type(fn) ~= "function" then
		return true
	end
	local ok, answer = pcall(fn, key)
	return ok and answer == true
end

-- A time persisted by this driver: within 0 and now + CLOCK_SLACK_S, and,
-- with `max_age`, no older than that.
local function time_ok(v, now, max_age)
	local t = num.finite(v)
	if t == nil or t < 0 or t > now + session.CLOCK_SLACK_S then
		return nil
	end
	if max_age and now - t > max_age then
		return nil
	end
	return t
end

-- One area of a persisted record checked: the in-memory form and its lamp
-- count, or nil and why. Lamps and facts that fail alone are noted.
local function decode_area(id, area, ok, now, notes)
	local label = id:sub(1, 8)
	if type(area) ~= "table" then
		return nil, string.format("area %s is no record", label)
	end
	if not exists(ok.area, id) then
		return nil, string.format("area %s is gone", label)
	end
	local max_age = session.SESSION_MAX_H * 3600
	local at = time_ok(area.at, now, nil)
	if at == nil then
		return nil, string.format("area %s has no usable capture time", label)
	elseif now - at > max_age then
		return nil, string.format("area %s holds a capture older than %d hours", label, session.SESSION_MAX_H)
	end
	local function enum(set, v)
		return v == nil or set[v] == true
	end
	if not (enum(session.CAPTURE_EVENTS, area.trigger) and enum(session.VIAS, area.via)
		and enum(session.ROOMS, area.room_at) and enum(session.AMBIENTS, area.ambient)) then
		return nil, string.format("area %s has a mistyped field", label)
	end
	local armed = nil
	if area.return_armed_at ~= nil then
		armed = time_ok(area.return_armed_at, now, nil)
		if armed == nil then
			return nil, string.format("area %s has a mistyped field", label)
		end
	end
	local out = { at = at, trigger = area.trigger, via = area.via, room_at = area.room_at or "unknown",
		return_armed_at = armed, ambient = area.ambient, lamps = {} }
	-- The armed return's wall sensor verdict (RC133): read alone, a mistyped one as none.
	if armed ~= nil and session.AMBIENTS[area.return_ambient] then
		out.return_ambient = area.return_ambient
	end
	if area.als ~= nil then
		out.als = als_fact(area.als, true)
		if out.als == nil then
			notes[#notes + 1] = string.format("area %s: its Advanced Lighting scene is not used", label)
		end
	end
	local lamps = area.lamps
	if type(lamps) ~= "table" then
		return nil, string.format("area %s has no lamps", label)
	end
	local keys = {}
	for k in pairs(lamps) do
		keys[#keys + 1] = k
		if #keys > session.PERSIST_MAX then
			return nil, string.format("area %s has more than %d lamps", label, session.PERSIST_MAX)
		end
	end
	local scenes = type(area.scenes) == "table" and area.scenes or {}
	local facts, n = {}, 0
	for _, key in ipairs(sorted_keys(lamps)) do
		local r, lamp = rid_of(key), lamps[key]
		local rec, why
		if r == nil or type(lamp) ~= "table" then
			why = "a lamp entry that is none"
		elseif not exists(ok.lamp, r) then
			why = string.format("lamp %s is gone", r:sub(1, 8))
		else
			rec, why = lamp_fields(lamp, true)
			if rec == nil then
				why = string.format("lamp %s has a mistyped %s", r:sub(1, 8), why)
			elseif lamp.scene ~= nil then
				local ref = rid_of(lamp.scene)
				if ref == nil then
					rec, why = nil, string.format("lamp %s has a mistyped scene", r:sub(1, 8))
				else
					if facts[ref] == nil then
						local f = scene_fact(scenes[ref], true)
						facts[ref] = (f and f.scene == ref) and f or false
						if not facts[ref] then
							notes[#notes + 1] = string.format("area %s: scene %s is not used", label, ref:sub(1, 8))
						end
					end
					rec.scene = facts[ref] or nil
				end
			end
		end
		if rec then
			out.lamps[r] = rec
			n = n + 1
		else
			notes[#notes + 1] = string.format("area %s: %s", label, why)
		end
	end
	if n == 0 then
		return nil, string.format("area %s has no lamp left", label)
	end
	return out, n
end

function session.decode(raw, ok)
	if type(raw) ~= "table" or next(raw) == nil then
		return nil, "no record"
	end
	if raw.v ~= session.VERSION then
		return nil, "a record of another version"
	end
	ok = type(ok) == "table" and ok or {}
	local want, have = ok.hue_bridge_id, raw.hue_bridge_id
	if type(want) ~= "string" or want == "" then
		return nil, "the Hue bridge's id is not known"
	end
	if type(have) ~= "string" or have:lower() ~= want:lower() then
		return nil, "a record of another Hue bridge"
	end
	local now = num.finite(ok.now)
	if now == nil then
		return nil, "the bridge's clock is not known"
	end
	local saved = time_ok(raw.saved_at, now, nil)
	if saved == nil then
		return nil, "it has no usable time"
	elseif now - saved > session.SESSION_MAX_H * 3600 then
		return nil, string.format("it is older than %d hours", session.SESSION_MAX_H)
	end
	local areas = raw.areas
	if type(areas) ~= "table" then
		return nil, "it holds no area"
	end
	local count = 0
	for _ in pairs(areas) do
		count = count + 1
		if count > session.PERSIST_AREAS_MAX then
			return nil, string.format("it holds more than %d areas", session.PERSIST_AREAS_MAX)
		end
	end
	local out = { v = session.VERSION, hue_bridge_id = have, saved_at = saved, areas = {} }
	local notes, total = {}, 0
	for _, id in ipairs(sorted_keys(areas)) do
		local key = rid_of(id)
		if key == nil then
			notes[#notes + 1] = "an area id that is no Hue id"
		else
			local a, n = decode_area(key, areas[id], ok, now, notes)
			if a == nil then
				notes[#notes + 1] = n
			elseif total + n > session.PERSIST_TOTAL then
				notes[#notes + 1] = string.format("area %s would take the record over %d lamps", key:sub(1, 8),
					session.PERSIST_TOTAL)
			else
				out.areas[key] = a
				total = total + n
			end
		end
	end
	if next(out.areas) == nil then
		return nil, "nothing is left of it" .. (notes[#notes] and (": " .. notes[#notes]) or "")
	end
	return out, notes
end

-- Reconcile ----------------------------------------------------------------------------------

function session.reconcile(record, room, now_s)
	if type(record) ~= "table" then
		return "drop"
	end
	local armed, now = num.finite(record.return_armed_at), num.finite(now_s)
	if armed ~= nil then
		if now ~= nil and armed <= now + session.CLOCK_SLACK_S and now - armed <= session.RETURN_RESUME_S then
			return "run_return"
		end
		return "drop"
	end
	local room_at = session.ROOMS[record.room_at] and record.room_at or "unknown"
	if room == "off" and room_at ~= "off" then
		return "drop"
	end
	return "keep"
end

return session
