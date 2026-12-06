-- Full sync levels once per room session (#603, part of #514): when a room
-- turns on and Control4's sync start lands, the Hue Play HDMI Sync Box gets
-- brightness 200 and the intensity `intense` in video, game and music, one
-- time, and neither again until the room has been off and comes on again. A
-- change from the Hue app, the box or Control4 programming stays for the rest
-- of the session. The contract is docs/syncbox-levels-design.md: the numbers
-- below are its sections, LCnn its corner cases (section 5), LFnn its facts
-- (1.4); 9.2 fixes the signatures. Pure Lua 5.1 with injected dependencies:
-- no C4 call (the driver passes in each one it makes), no timer, no module
-- state, and every dependency called under pcall.
--
--   local l = levels.new{ now, log, persist_get, persist_set, persist_delete,
--                         box_id, send, cancel, idle, blocked, wiring,
--                         followed, room, soon, notify, constants }
--   l:observe(model)   every good read, last in route.on_read: the first read
--                      after the start (3.7), then the write when the record is
--                      due and the gates hold (3.2)
--   l:started(origin)  a Control4 start landed ("av" | "follow" | "manual" |
--                      "driver", guard.origin_of), or Follow Room adopted a sync
--                      the box already shows ("adopt"); marks the record due and
--                      asks for one read, writes nothing itself
--   l:room_off(source) "director" (Director's OFF) | "room" (the followed room's
--                      kind "off") | "stop" (a Control4 stop that landed): an off
--                      edge only where 3.4's table makes it one for the wiring
--   l:room_on(source)  "director": Director's ON, SET_INPUT or SET_OUTPUT_INPUT
--                      to the box; where Director's OFF is the room's off edge
--                      (3.4), the room is on: the record's `off` is cleared,
--                      nothing armed or written (3.1)
--   l:claim(field, mode)  "brightness"; or "intensity" with "video" | "game" |
--                      "music", nil for all three: a Control4 level command's
--                      write landed (4.2); the levels leave that field out until
--                      the next off edge
--   l:baseline(kind)   a followed room's first state: "watch" | "listen" | "off" |
--                      "unknown" (3.7)
--   l:followed()       Follow Room changed by the dealer's pick (3.7)
--   l:reset(why)       "forget" | "box": the record deleted (Forget Pairing;
--                      another box paired: the driver keeps it for the same box)
--   l:status() -> { armed, off, due, claims = { brightness, video, game, music },
--                   tries, last = { at, outcome, sent } }
--   l:describe() -> { line }   Diagnostics (4.3)
--   l:edge(source) -> bool   (#613, docs/syncbox-restore-design.md 5.8b) is `source`
--                      ("director" | "room" | "stop") the room's power edge in this
--                      wiring: 3.4's table, the same answer l:room_off acts on. Read
--                      only: nothing changes
--   l:off_prior() -> bool    (#613, 5.8b) is the room positively off right now, by a
--                      room signal: room() reads "off", or "unknown" with the record's
--                      `off` (the same test as 3.2 step 3); false while no record can
--                      be read (the box not trusted yet). The sync box's triggers read
--                      it before a signal clears it (syncbox/triggers.lua)
--
-- Dependencies (all but `send` optional; each called under pcall):
--   now() -> ms; log (common/log.lua's shape); persist_get(key),
--   persist_set(key, value), persist_delete(key): the driver's
--   C4:PersistGetValue, PersistSetValue (a table is kept [verified: SDK
--   docs-driverworks-api 26.5_persistence/_4-PersistSetValue.md]) and
--   PersistDeleteValue (from 2.10.0 [verified: 26.5_persistence/
--   _2-PersistDeleteValue.md]); box_id() -> the paired, trusted box's id, else
--   nil; send(fields, tag, cb, opts) -> true | false, why: m.tq:set, cb(tag, ok,
--   model, why, detail) as the queue's; cancel(kind): m.tq:cancel_kind(kind,
--   "cancelled"); idle() -> m.tq:idle(); blocked() -> true while gate 4 of 3.2
--   holds (route.levels_blocked); wiring() -> "in_line" | "behind_receiver" |
--   "second_output" (anything else counts as in line, as route.wiring until a
--   read says otherwise); followed() -> true while Follow Room names a room;
--   room() -> "off" | "on" | "bypass" | "unknown" (route.session().room);
--   soon(why) -> poller:soon; notify("say", text): Last Action; constants:
--   overrides of levels.C (and HINT_GAP_MS, OUT_MAX_MS), for specs.
--
-- The record (3.1), one per box: `armed` (the session's levels not written
-- yet), `claims` (brightness, video, game, music: what Control4's own commands
-- set since the last off edge) and `off` (the room is off by a room signal; it
-- counts only while room() reads "unknown", and a room signal that the room is
-- on clears it: a start of av, follow or adopt, Director's ON or input where
-- Director's OFF is the edge, a read at which room() reads "on" or "bypass"),
-- persisted under levels.KEY as { id, armed, claims, off }; `due` (a trigger
-- came while armed, with its origin) and `tries` (writes in this session) live
-- in memory. A record whose id is not the paired box's is never applied, and a
-- new box starts from the "no record" case. What comes before the box is
-- trusted (the identity check runs at start; a followed room's baseline may
-- come first) is kept in order and applied when the record loads.
--
-- What it does, in short:
--   * The trigger (3.2.1): l:started while armed makes the record due. "av",
--     "follow" and "adopt" are the room turning on and clear `off`. A start of
--     origin "manual" while the room is off as the write goes (room() "off", or
--     "unknown" with the record's `off`; never a room() that reads the room on)
--     writes and keeps the record armed (LC16); any other start spends it.
--   * The moment (3.2.2): at the first read at which the record is due, the box
--     paired and trusted, the read showing it awake (model.awake true), the
--     queue idle and nothing blocking it.
--   * The write (3.3): two queue entries set in one call, so they share one
--     PUT: { brightness = 200 }, tag { kind = "levels", part = "brightness" },
--     and the mode objects { video|game|music = { intensity = "intense" } },
--     tag { kind = "levels", part = "intensity" }, both with opts.once. A field
--     claimed, already full in the read, or a mode the read does not report
--     (model.intensities) is left out; with nothing left no PUT goes, the record
--     is spent and a debug line says "levels: already full".
--   * The end (3.6): ok (the first read after the 2xx shows it) says Last
--     Action; overridden (that read shows another value) and superseded (a
--     Control4 command took the field first) are never sent again; not landed
--     and not sent give one more write at the next read that passes the gates,
--     then Last Action (TRIES writes a session); refused is never retried and
--     says the box's words; cancelled does nothing. A write the read showed is
--     judged at the end of that read (in observe, after the queue's pass), so
--     the claims the same read brought are in its "kept" words (4.3).
--   * The off edge (3.4): armed, claims cleared, due and tries reset, `off` set
--     for "director" and "room", and every levels write still in the queue
--     cancelled.
--   * Driver start (3.7): nothing is written at start. A followed room's
--     baseline decides the record; with no room followed, a box syncing at the
--     first read spends a record whose `off` is not set (a session may run), unless
--     a Control4 start landed before that read in this run.
--
-- Placeholders only in specs and examples (CLAUDE.md, Licensing).

local levels = {}

-- 9.2's constants, each overridable through levels.new for specs.
levels.C = { BRIGHTNESS = 200, INTENSITY = "intense", MODES = { "video", "game", "music" }, TRIES = 2 }
levels.KIND = "levels"
levels.KEY = "syncbox_levels"                -- the record: { id, armed, claims, off }
levels.OLD_KEY = "syncbox_period_holds"      -- stage 4's period holds, deleted once (2.2)
levels.HINT_GAP_MS = 2000   -- at most one soon("levels") per this (3.2.1)
levels.OUT_MAX_MS = 60000   -- a write whose answers never came counts as not landed after this
levels.EARLY_MAX = 16       -- calls kept before the box is trusted, the oldest dropped

-- 4.3's texts.
levels.TEXT = {
	landed = "Sync set to full for this session: %s",
	kept = "; kept Control4's %s",
	failed = "Full sync brightness and intensity did not reach the box (%s); it keeps its own until the room next"
		.. " turns on",
	refused = "The box refused full sync brightness and intensity (%s); it keeps its own until the room next turns"
		.. " on",
}

-- The queue's outcomes (syncbox/queue.lua; "overridden" is queue.OVERRIDDEN, 3.6).
local OK, OVERRIDDEN, SUPERSEDED = "ok", "overridden", "superseded"
local REFUSED, CANCELLED, NOT_LANDED, NOT_SENT = "refused", "cancelled", "not landed", "not sent"

local PARTS = { "brightness", "intensity" }
local SYNC_MODES = { "video", "game", "music" }
local IS_MODE = { video = true, game = true, music = true }
local CLAIM_KEYS = { "brightness", "video", "game", "music" }
local ORIGINS = { av = true, follow = true, manual = true, driver = true, adopt = true }
local ROOM_ON = { av = true, follow = true, adopt = true } -- the room turned on: `off` cleared (3.1)
local WIRINGS = { in_line = true, behind_receiver = true, second_output = true }
local ROOMS = { off = true, on = true, bypass = true, unknown = true }
local TEXT_MAX = 120 -- bytes of a reason kept in a Last Action line

local function copy(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = type(v) == "table" and copy(v) or v
	end
	return out
end

-- "a", "a and b", "a, b and c".
local function series(list)
	if #list <= 1 then
		return list[1] or ""
	end
	return table.concat(list, ", ", 1, #list - 1) .. " and " .. list[#list]
end

local function capitalised(s)
	s = tostring(s)
	return s:sub(1, 1):upper() .. s:sub(2)
end

-- A queue reason fit for a Last Action line: one line, capped.
local function clean(v)
	if type(v) ~= "string" or v == "" then
		return nil
	end
	v = v:gsub("%c", " ")
	return #v > TEXT_MAX and v:sub(1, TEXT_MAX) or v
end

-- Does the read show field `key` of the levels write?
local function shows(model, key, c)
	if type(model) ~= "table" then
		return false
	end
	if key == "brightness" then
		return tonumber(model.brightness) == c.BRIGHTNESS
	end
	local its = model.intensities
	return type(its) == "table" and its[key] == c.INTENSITY
end

-- Has every entry of write `w` had its answer?
local function all_ended(w)
	for _, p in pairs(w.parts) do
		if not p.ended then
			return false
		end
	end
	return true
end

local L = {}
L.__index = L

function levels.new(deps)
	deps = deps or {}
	if type(deps.send) ~= "function" then
		error("levels.new: a send function is required", 2)
	end
	local l = setmetatable({}, L)
	l.deps = deps
	l.log = deps.log or require("common.log")
	l.c = copy(levels.C)
	l.c.HINT_GAP_MS, l.c.OUT_MAX_MS = levels.HINT_GAP_MS, levels.OUT_MAX_MS
	for k, v in pairs(type(deps.constants) == "table" and deps.constants or {}) do
		if l.c[k] ~= nil and type(v) == type(l.c[k]) then
			l.c[k] = type(v) == "table" and copy(v) or v
		end
	end
	l.outbox, l.depth = {}, 0
	l.gen = 0
	l.rec, l.rec_id, l.sig = nil, nil, nil
	l.early = {}
	l.first = true            -- the first good read after the start (3.7) is still to come
	l.skip_baseline = false   -- the dealer's pick's own baseline changes nothing (3.7)
	l.last, l.hint_at, l.held = nil, nil, nil
	l:_session_reset()
	l:_run(l._drop_old_key)
	return l
end

-- The in-memory part of a session: a new generation, so the answers to an
-- older session's write change nothing.
function L:_session_reset()
	self.gen = self.gen + 1
	self.due, self.tries, self.out, self.inv, self.held = nil, 0, nil, nil, nil
end

-- Dependencies ---------------------------------------------------------------------------------

-- true and the results, or false and why (missing, or the error, logged).
function L:_call(name, ...)
	local fn = self.deps[name]
	if type(fn) ~= "function" then
		return false, "missing"
	end
	local ok, a, b = pcall(fn, ...)
	if not ok then
		self.log.warn("levels: %s() failed: %s", name, tostring(a))
		return false, a
	end
	return true, a, b
end

function L:_now()
	if type(self.deps.now) ~= "function" then
		return os.time() * 1000
	end
	local ok, v = pcall(self.deps.now)
	return ok and tonumber(v) or 0
end

function L:_box_id()
	local ok, id = self:_call("box_id")
	return ok and type(id) == "string" and id ~= "" and id or nil
end

function L:_wiring()
	local ok, w = self:_call("wiring")
	return ok and WIRINGS[w] and w or "in_line"
end

function L:_room()
	local ok, r = self:_call("room")
	return ok and ROOMS[r] and r or "unknown"
end

function L:_follows()
	local ok, f = self:_call("followed")
	return ok and f and true or false
end

function L:_cancel()
	self:_call("cancel", levels.KIND)
end

-- One soon("levels") per HINT_GAP_MS at most.
function L:_hint()
	local now = self:_now()
	if self.hint_at ~= nil and now - self.hint_at < self.c.HINT_GAP_MS then
		return
	end
	self.hint_at = now
	self:_call("soon", "levels")
end

function L:_say(text)
	self.outbox[#self.outbox + 1] = text
end

-- Entry points ---------------------------------------------------------------------------------

-- `fn(self, ...)` under pcall; the Last Action lines collected on the way go out after it.
function L:_run(fn, ...)
	self.depth = self.depth + 1
	local ok, err = pcall(fn, self, ...)
	self.depth = self.depth - 1
	if not ok then
		self.log.error("levels failed: %s", tostring(err))
	end
	if self.depth > 0 then
		return
	end
	local box = self.outbox
	self.outbox = {}
	for _, text in ipairs(box) do
		self.log.info("levels: %s", text)
		self:_call("notify", "say", text)
	end
end

function L:observe(model)
	self:_run(self._observe, model)
end

function L:started(origin)
	self:_run(self._started, origin)
end

function L:room_off(source)
	self:_run(self._room_off, source)
end

function L:room_on(source)
	self:_run(self._room_on, source)
end

function L:claim(field, mode)
	self:_run(self._claim, field, mode)
end

function L:baseline(kind)
	self:_run(self._baseline, kind)
end

function L:followed()
	self:_run(self._pick)
end

function L:reset(why)
	self:_run(self._reset, why)
end

-- The record (3.1) ------------------------------------------------------------------------------

-- 2.2: stage 4's holds are read by nothing any more; their key goes once.
function L:_drop_old_key()
	local ok, v = self:_call("persist_get", levels.OLD_KEY)
	if not ok or v == nil then
		return
	end
	if self:_call("persist_delete", levels.OLD_KEY) then
		self.log.debug("levels: deleted the periods' holds (%s); nothing reads them any more", levels.OLD_KEY)
	end
end

-- The stored record of box `id`, else the "no record" one: armed, no claims, not off.
function L:_read(id)
	local rec = { armed = true, off = false, claims = {} }
	local ok, stored = self:_call("persist_get", levels.KEY)
	if ok and type(stored) == "table" and stored.id == id then
		rec.armed = stored.armed ~= false
		rec.off = stored.off == true
		if type(stored.claims) == "table" then
			for _, k in ipairs(CLAIM_KEYS) do
				rec.claims[k] = stored.claims[k] == true or nil
			end
		end
	end
	return rec
end

function L:_sig()
	local r = self.rec
	local parts = { tostring(self.rec_id), tostring(r.armed), tostring(r.off) }
	for _, k in ipairs(CLAIM_KEYS) do
		parts[#parts + 1] = r.claims[k] and k or "-"
	end
	return table.concat(parts, "|")
end

-- Persisted at once when it changed.
function L:_save()
	if not self.rec or not self.rec_id then
		return
	end
	local sig = self:_sig()
	if sig == self.sig then
		return
	end
	local claims = {}
	for _, k in ipairs(CLAIM_KEYS) do
		if self.rec.claims[k] then
			claims[k] = true
		end
	end
	local ok = self:_call("persist_set", levels.KEY, { id = self.rec_id, armed = self.rec.armed == true,
		claims = claims, off = self.rec.off == true })
	if ok then
		self.sig = sig
	end
end

-- The record of the paired, trusted box, loaded when its id is first known or
-- changes. true when a record is loaded (it stays loaded while the id reads nil
-- for a while: an off edge then still reaches it).
function L:_load()
	local id = self:_box_id()
	if id ~= nil and id ~= self.rec_id then
		if self.rec_id ~= nil then
			-- Another box (B7, B8): nothing of the old one carries over (LC32).
			self.log.info("levels: another box is paired; its record starts afresh")
			self:_session_reset()
			self.first, self.skip_baseline, self.last = true, false, nil
		end
		self.rec_id = id
		self.rec = self:_read(id)
		self.sig = self:_sig()
		local early = self.early
		self.early = {}
		for _, e in ipairs(early) do
			e.fn(self, e.a, e.b)
		end
	end
	return self.rec ~= nil
end

-- `fn(self, a, b)` on the loaded record, or kept until it loads.
function L:_on_record(fn, a, b)
	if self:_load() then
		fn(self, a, b)
		return
	end
	local early = self.early
	early[#early + 1] = { fn = fn, a = a, b = b }
	if #early > levels.EARLY_MAX then
		table.remove(early, 1)
	end
end

-- The trigger (3.2.1) ---------------------------------------------------------------------------

function L:_started(origin)
	origin = ORIGINS[origin] and origin or "av"
	self:_on_record(self._apply_started, origin)
end

function L:_apply_started(origin)
	local rec = self.rec
	if ROOM_ON[origin] and rec.off then
		rec.off = false
		self:_save()
	end
	if not rec.armed then
		self.log.debug("levels: a start (%s) in a session whose levels are written: nothing", origin)
		return
	end
	local manual = origin == "manual"
	local due = self.due
	if due and not due.retry then
		-- One session, one write: the latest origin, and the LC16 exception only while every
		-- trigger was programming's (whether the room is off is judged as the write goes).
		due.origin = origin
		due.manual_only = due.manual_only and manual
	else
		self.due = { origin = origin, manual_only = manual }
		self.tries, self.inv = 0, { landed = {} }
		self.log.debug("levels: due (%s)", origin)
	end
	self:_hint()
end

-- The off edge (3.4) ----------------------------------------------------------------------------

-- 3.4's table: is `source` the room's off edge in this wiring?
function L:_is_edge(source)
	local wiring = self:_wiring()
	if source == "director" then
		if wiring == "in_line" then
			return true
		end
		-- Behind a receiver Director's OFF is the edge only with no room that answers
		-- (Follow Room None, W16); while the room listens it is not Room Off (#536, LC19).
		return wiring == "behind_receiver" and not (self:_follows() and self:_room() ~= "unknown")
	elseif source == "room" then
		return wiring ~= "in_line" and self:_follows()
	elseif source == "stop" then
		-- Only on a second output with no room that answers (W2, W16): a departure, LC9.
		return wiring == "second_output" and not (self:_follows() and self:_room() ~= "unknown")
	end
	return false
end

function L:_room_off(source)
	if not self:_is_edge(source) then
		self.log.debug("levels: %s is not the room's off in this wiring (%s)", tostring(source), self:_wiring())
		return
	end
	self:_on_record(self._apply_room_off, source)
end

-- Director's ON or input: the room turned on where Director's OFF is its off edge (3.4's first and
-- third rows: in line; behind a receiver with no room that answers). Elsewhere a followed room's
-- state says it (room(), and the reads clear `off` by it), and on a second output Director sends
-- the box nothing.
function L:_room_on(source)
	if source ~= "director" or not self:_is_edge("director") then
		return
	end
	self:_on_record(self._clear_off, "Director's ON or input")
end

-- `off` cleared by a room signal that the room is on (3.1); persisted at once.
function L:_clear_off(why)
	local rec = self.rec
	if rec and rec.off then
		rec.off = false
		self:_save()
		self.log.debug("levels: the room is on (%s): its off is cleared", tostring(why))
	end
end

-- 3.2 step 3: is the room off by a room signal as the write goes? room() decides when it knows; the
-- record's `off` only while it reads "unknown" (behind a receiver with Follow Room None; before
-- Director's first word after a restart). A room() that reads "on" or "bypass" is the room on, whatever
-- the record says.
function L:_off_now()
	local room = self:_room()
	return room == "off" or (room == "unknown" and self.rec.off == true)
end

-- #613 (docs/syncbox-restore-design.md 5.8b): the two answers above for the sync box's triggers, so
-- that its room events and the levels' session cannot diverge. Read only: no record is written, no
-- call kept for later, nothing changes; a failure reads false.
function L:edge(source)
	local ok, is = pcall(self._is_edge, self, source)
	if not ok then
		self.log.warn("levels: edge() failed: %s", tostring(is))
		return false
	end
	return is == true
end

-- The record's `off` is read from the loaded record, else straight from the store for the paired box
-- (a peek that loads nothing): before the record loads, #603's persisted `off` still says the room was
-- off before a restart (RC91). With no trusted box the record cannot be judged: only room() counts.
function L:off_prior()
	local ok, is = pcall(function()
		local room = self:_room()
		if room == "off" then
			return true
		elseif room ~= "unknown" then
			return false
		end
		if self.rec then
			return self.rec.off == true
		end
		local id = self:_box_id()
		return id ~= nil and self:_read(id).off == true
	end)
	if not ok then
		self.log.warn("levels: off_prior() failed: %s", tostring(is))
		return false
	end
	return is == true
end

function L:_apply_room_off(source)
	local rec = self.rec
	self:_session_reset()
	rec.armed, rec.claims = true, {}
	if source == "director" or source == "room" then
		rec.off = true
	end
	-- The off plan shares no key with a levels write and does not oppose it: cancelled here, or the
	-- queue would send it after Room Off (LC17, LC18).
	self:_cancel()
	self:_save()
	self.log.debug("levels: the room is off (%s): full levels at its next start", source)
end

-- Claims (4.2) ----------------------------------------------------------------------------------

function L:_claim(field, mode)
	if field ~= "brightness" and field ~= "intensity" then
		return
	end
	self:_on_record(self._apply_claim, field, mode)
end

function L:_apply_claim(field, mode)
	local claims = self.rec.claims
	if field == "brightness" then
		claims.brightness = true
	elseif IS_MODE[mode] then
		claims[mode] = true
	else
		for _, m in ipairs(SYNC_MODES) do
			claims[m] = true
		end
	end
	self.log.debug("levels: Control4 set the %s; the session's levels leave it out", field == "brightness"
		and "brightness" or ((IS_MODE[mode] and mode or "video, game and music") .. " intensity"))
	self:_save()
end

-- Driver start, baselines, picks, resets (3.7) -------------------------------------------------

function L:_baseline(kind)
	self:_on_record(self._apply_baseline, kind)
end

function L:_apply_baseline(kind)
	if self.skip_baseline then
		self.skip_baseline = false
		self.log.debug("levels: the dealer's pick's first room state (%s) changes nothing", tostring(kind))
		return
	end
	local rec = self.rec
	if kind == "off" then
		if not rec.armed then
			-- The session ran out while the driver could not see it: as an off edge.
			self:_session_reset()
			rec.claims = {}
			self:_cancel()
		end
		rec.armed, rec.off = true, true
	elseif kind == "watch" or kind == "listen" then
		-- A session runs; the driver cannot tell when it began: it is never overridden.
		rec.armed, rec.off = false, false
		self.due = nil
	else
		return -- "unknown": as persisted
	end
	self:_save()
	self.log.debug("levels: the followed room's first state is %s: %s", kind, rec.armed and "armed" or "spent")
end

function L:_pick()
	self:_on_record(self._apply_pick, self:_follows())
end

-- The dealer's pick (LC31): armed, claims cleared; the catch-up start it brings writes.
function L:_apply_pick(follows)
	self:_session_reset()
	self.skip_baseline = follows == true
	self.rec.armed, self.rec.claims = true, {}
	self:_save()
	self.log.debug("levels: Follow Room changed: armed for its catch-up start")
end

function L:_reset(why)
	self:_session_reset()
	self:_cancel()
	if not self:_call("persist_delete", levels.KEY) then
		self:_call("persist_set", levels.KEY, {})
	end
	self.rec, self.rec_id, self.sig = nil, nil, nil
	self.early, self.first, self.skip_baseline, self.last = {}, true, false, nil
	self.log.debug("levels: the record goes (%s)", tostring(why))
end

-- 3.7's last row: with no room followed, a box that syncs at the first good read
-- spends a record that is not off (a session may run). A Control4 start that
-- landed before that read in this run is the session's own beginning: it writes.
function L:_first_read(model)
	local rec = self.rec
	if self:_wiring() ~= "in_line" and self:_follows() then
		return -- the followed room's baseline decides
	end
	if model.syncing == true and rec.armed and not rec.off and self.due == nil then
		rec.armed = false
		self:_save()
		self.log.debug("levels: the box syncs at the first read and no room is followed; a session may run:"
			.. " nothing until the room next turns on")
	end
end

-- A read ------------------------------------------------------------------------------------------

function L:_observe(model)
	if type(model) ~= "table" then
		return
	end
	if not self:_load() then
		return
	end
	local id = self:_box_id()
	if id == nil or id ~= self.rec_id or (model.id ~= nil and model.id ~= id) then
		return -- gate 1: the paired, trusted box, and this read is its own
	end
	local room = self:_room()
	if room == "on" or room == "bypass" then
		self:_clear_off("room() reads " .. room) -- 3.1: a room signal says the room is on
	end
	if self.first then
		self.first = false
		self:_first_read(model)
	end
	local now = self:_now()
	local w = self.out
	if w and now - w.at > self.c.OUT_MAX_MS then
		for _, name in ipairs(PARTS) do
			local p = w.parts[name]
			if p and not p.ended then
				p.ended, p.why, p.detail = true, NOT_LANDED, "no answer"
			end
		end
		self.log.info("levels: no answer for the levels write; it counts as not landed")
	end
	if w and all_ended(w) then
		self:_finish(w, model)
	end
	self:_maybe_write(model, now)
end

-- Gates 2 to 4 of 3.2: nil, or why the write waits. A gate that cannot be judged holds it.
function L:_gate(model)
	if model.awake ~= true then
		return model.awake == false and "asleep" or "awake unknown"
	end
	local ok, idle = self:_call("idle")
	if not ok or idle ~= true then
		return "queue"
	end
	local fine, blocked = self:_call("blocked")
	if not fine or blocked then
		return "blocked"
	end
	return nil
end

-- 3.3: the two entries' fields from the read, and the names sent in order.
function L:_body(model)
	local c, claims = self.c, self.rec.claims
	local parts, sent = {}, {}
	if not claims.brightness and tonumber(model.brightness) ~= c.BRIGHTNESS then
		parts.brightness = { brightness = c.BRIGHTNESS }
		sent[#sent + 1] = "brightness"
	end
	local its = type(model.intensities) == "table" and model.intensities or {}
	for _, m in ipairs(c.MODES) do
		local now_is = its[m]
		if IS_MODE[m] and not claims[m] and type(now_is) == "string" and now_is ~= c.INTENSITY then
			parts.intensity = parts.intensity or {}
			parts.intensity[m] = { intensity = c.INTENSITY }
			sent[#sent + 1] = m
		end
	end
	return parts, sent
end

function L:_maybe_write(model, now)
	local due, rec = self.due, self.rec
	if not due or self.out then
		return
	end
	if not (rec.armed or due.retry) then
		self.due = nil
		return
	end
	local wait = self:_gate(model)
	if wait then
		if self.held ~= wait then
			self.held = wait
			self.log.debug("levels: due; waiting (%s)", wait)
		end
		return
	end
	self.held = nil
	-- LC16: programming's start while the room is off writes and keeps the record armed, judged as
	-- the write goes (a room that turned on since is that write's session). Never where the off edge
	-- is a Control4 stop (3.2 step 3, 3.4's last row): there the start is the session, and an `off`
	-- left from a room followed before the dealer's pick to None is stale.
	local keep = self:_off_now()
	if due.retry then
		keep = keep and due.keep == true
	else
		keep = keep and due.manual_only and not self:_is_edge("stop") or false
	end
	self.due = nil
	local parts, sent = self:_body(model)
	if #sent == 0 then
		if not keep and rec.armed then
			rec.armed = false
			self:_save()
		end
		self.last = { at = now, outcome = "full", sent = {} }
		self.log.debug("levels: already full")
		return
	end
	self.tries = self.tries + 1
	self.inv = self.inv or { landed = {} }
	local w = { gen = self.gen, inv = self.inv, at = now, keep = keep, origin = due.origin, sent = sent, parts = {} }
	for _, name in ipairs(PARTS) do
		if parts[name] then
			local keys = {}
			for _, k in ipairs(sent) do
				if (name == "brightness") == (k == "brightness") then
					keys[#keys + 1] = k
				end
			end
			w.parts[name] = { fields = parts[name], keys = keys, ended = false }
		end
	end
	self.out = w
	local queued = false
	for _, name in ipairs(PARTS) do
		local p = w.parts[name]
		if p then
			local function cb(_, ok, m, why, detail)
				self:_run(self._ended, w, name, ok, m, why, detail)
			end
			local fine, r, why = self:_call("send", p.fields, { kind = levels.KIND, part = name }, cb, { once = true })
			if fine and r ~= false then
				queued = true
			elseif not p.ended then
				p.ended, p.why, p.detail = true, NOT_SENT, fine and why or r
			end
		end
	end
	if queued then
		-- 3.2.3: spent when queued (but for LC16), and persisted at once.
		if not keep and rec.armed then
			rec.armed = false
			self:_save()
		end
		self.last = { at = now, outcome = "out", sent = copy(sent) }
		self.log.info("levels: full sync levels for this session (%s; %s, write %d of %d)", table.concat(sent, ", "),
			tostring(w.origin), self.tries, self.c.TRIES)
	end
	if all_ended(w) then
		self:_finish(w, model)
	end
end

-- The outcome (3.6) --------------------------------------------------------------------------------

-- One entry's answer from the queue.
function L:_ended(w, name, ok, m, why, detail)
	local p = w.parts[name]
	if not p or p.ended then
		return
	end
	p.ended, p.ok, p.model, p.why, p.detail = true, ok == true, m, why, detail
	if w ~= self.out or not all_ended(w) then
		return -- an older session's write (an off edge, a reset cancelled it): the record is set
	end
	-- A write a read showed (ok, overridden) is judged at the end of that read, in observe, once the
	-- claims the same read brought are in; everything else (refused, not sent, not landed,
	-- superseded, cancelled) at once.
	for _, q in pairs(w.parts) do
		if q.ok or q.why == OVERRIDDEN then
			return
		end
	end
	self:_finish(w, nil)
end

function L:_spend(w)
	if not w.keep and self.rec.armed then
		self.rec.armed = false
		self:_save()
	end
end

local function reason(p, default)
	local why = type(p.why) == "string" and p.why or default
	local detail = clean(p.detail)
	if p.why == REFUSED then
		return detail or why -- the box's words
	end
	return detail and (why .. ": " .. detail) or why
end

function L:_finish(w, model)
	if self.out == w then
		self.out = nil
	end
	if w.gen ~= self.gen or w.inv ~= self.inv then
		self.log.debug("levels: an earlier write ended; a newer session or start has the record")
		return
	end
	local now = self:_now()
	local landed = w.inv.landed
	local refused, failed, cancelled, overridden = nil, nil, false, {}
	for _, name in ipairs(PARTS) do
		local p = w.parts[name]
		if p then
			if p.ok then
				for _, k in ipairs(p.keys) do
					landed[k] = true
				end
			elseif p.why == CANCELLED then
				cancelled = true
			elseif p.why == REFUSED then
				refused = refused or p
			elseif p.why == OVERRIDDEN then
				-- The confirming read shows another value for some field: those stay as the box has them.
				local shown = type(p.model) == "table" and p.model or model
				for _, k in ipairs(p.keys) do
					if shows(shown, k, self.c) then
						landed[k] = true
					else
						overridden[#overridden + 1] = k
					end
				end
			elseif p.why ~= SUPERSEDED then
				failed = failed or p -- not landed, not sent (and busy, which cannot come: 3.6)
			end
		end
	end
	local last = { at = now, sent = w.sent }
	self.last = last
	if cancelled then
		last.outcome = CANCELLED
		self.log.debug("levels: the levels write was cancelled")
		return
	end
	if refused then
		last.outcome = REFUSED
		self:_spend(w)
		self.log.warn("levels: the box refused the levels write: %s", reason(refused, REFUSED))
		self:_say(string.format(levels.TEXT.refused, reason(refused, REFUSED)))
		return
	end
	if failed then
		last.outcome = type(failed.why) == "string" and failed.why or NOT_LANDED
		if self.tries < self.c.TRIES then
			self.due = { origin = w.origin, retry = true, keep = w.keep }
			self.log.info("levels: the levels write did not reach the box (%s); once more at the next read",
				reason(failed, NOT_LANDED))
			return
		end
		self:_spend(w)
		self:_say(string.format(levels.TEXT.failed, reason(failed, NOT_LANDED)))
		return
	end
	if #overridden > 0 then
		self.log.debug("levels: %s changed in the same second; kept as the box shows it",
			table.concat(overridden, ", "))
	end
	if next(landed) ~= nil then
		last.outcome = OK
		self:_say(self:_landed_text(landed))
	else
		last.outcome = #overridden > 0 and OVERRIDDEN or SUPERSEDED
	end
end

-- 4.3: what was sent and landed, and what Control4's claims kept.
function L:_landed_text(landed)
	local c, claims = self.c, self.rec.claims
	local parts = {}
	if landed.brightness then
		parts[#parts + 1] = string.format("brightness %d %%", c.BRIGHTNESS)
	end
	local modes, kept_modes = {}, {}
	for _, m in ipairs(SYNC_MODES) do
		if landed[m] then
			modes[#modes + 1] = m
		elseif claims[m] then
			kept_modes[#kept_modes + 1] = m
		end
	end
	if #modes > 0 then
		parts[#parts + 1] = string.format("intensity %s (%s)", capitalised(c.INTENSITY), table.concat(modes, ", "))
	end
	local text = string.format(levels.TEXT.landed, table.concat(parts, ", "))
	local kept_brightness = claims.brightness and not landed.brightness
	local kept
	if kept_brightness and #kept_modes > 0 then
		kept = "brightness and its " .. series(kept_modes) .. " intensity"
	elseif kept_brightness then
		kept = "brightness"
	elseif #kept_modes > 0 then
		kept = series(kept_modes) .. " intensity"
	end
	if kept then
		text = text .. string.format(levels.TEXT.kept, kept)
	end
	return text
end

-- Status ------------------------------------------------------------------------------------------

function L:status()
	self:_run(self._load)
	local rec = self.rec or { armed = true, off = false, claims = {} }
	local claims = {}
	for _, k in ipairs(CLAIM_KEYS) do
		claims[k] = rec.claims[k] == true
	end
	return {
		armed = rec.armed == true,
		off = rec.off == true,
		due = self.due and self.due.origin or nil,
		claims = claims,
		tries = self.tries,
		last = self.last and copy(self.last) or nil,
	}
end

-- Diagnostics: one line (never a secret: no address, no id, no token).
function L:describe()
	local s = self:status()
	if not self.rec then
		return { "levels: no paired box yet" }
	end
	local claims = {}
	for _, k in ipairs(CLAIM_KEYS) do
		if s.claims[k] then
			claims[#claims + 1] = k
		end
	end
	local due = "not due"
	if s.due then
		due = string.format("due (%s%s)", s.due, self.due.retry and ", once more" or "")
	end
	local last = "none"
	if s.last then
		local ago = math.max(0, math.floor((self:_now() - (tonumber(s.last.at) or 0)) / 1000))
		local outcome = s.last.outcome == "full" and "already full" or tostring(s.last.outcome)
		local sent = #s.last.sent > 0 and (" (" .. table.concat(s.last.sent, ", ") .. ")") or ""
		last = string.format("%s%s %d s ago", outcome, sent, ago)
	end
	return { string.format("levels: %s%s; %s; claims %s; tries %d of %d; last %s", s.armed and "armed" or "spent",
		s.off and ", room off" or "", due, #claims > 0 and table.concat(claims, ", ") or "none", s.tries,
		self.c.TRIES, last) }
end

return levels
