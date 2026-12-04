-- The seat of the Hue Play HDMI Sync Box's input (#602, part of #514): a sync
-- with no picture and its remedy, the start recipes, the input put-back and
-- the plan stop. The contract is docs/syncbox-awake-design.md; the numbers
-- below are its sections (5.3 the seat record and the recipes, 6 a sync with
-- no picture, 7 the cure and the re-seat, 8.2 the put-back, 8.4 the plan
-- stop, 16.2 the signatures). Pure Lua 5.1 with injected dependencies: no C4
-- call but the defaults of `now` and `after` (C4:GetTime and C4:SetTimer, SDK
-- docs-driverworks-api 34_timer/_1-SetTimer.md, _2-GetTime.md), no module
-- state, and nothing sent at the first two reads after a start or a contact
-- (the baseline, 4.7, N7).
--
--   local s = seat.new{ now, after, log, persist_get, persist_set, box_id, send,
--                       cancel, hurry, gated, wiring, target, bound, watching, plan,
--                       last_word, resume, pending_input, guard, notify }
--   s:contact()                  driver start or a contact after a silence: the next two
--                                good reads are the baseline (also the state after new)
--   s:observe(model)             every good read, after the guard
--   s:at_risk(n) -> bool         5.3: no picture on n since the wake, and n differs from
--                                slept_on or a read since the wake showed another input
--   s:slept_on() -> n | nil      the seat record (5.3)
--   s:start_plan(fields, model[, tag[, cb]]) -> fields, after
--                                the pre-flight's hook (5.2): after = "cure" when SR0 will
--                                cure on the at-risk verdict; under SR3 the fields shrink to
--                                the wake (or nothing) and after = "seat", and the seat's
--                                start carries the plan's tag and answers its cb(tag, ok,
--                                model, why, detail) once
--   s:remedy_now(n, done)        the offered click: the cure (the re-seat under REMEDY
--                                "reseat"); done(ok, text) once the try ends
--   s:fold(fields, tag, cb) -> bool   tko.set inside a cure window (7.4 step 10)
--   s:window() -> { kind, input, away, back, until_ms, since } | nil   (7.6)
--   s:view(model) -> model       the programming view inside a window (7.5)
--   s:selected(n)                a Control4 input selection (8.2's target): programming's,
--                                Get Ready's, and every Control4 write that names an input
--                                (the driver's tko.set); ends a fight hold
--   s:puts_back(model) -> bool   whether this read shows a move the put-back will undo (the
--                                driver's "one line for the pair", 8.2); reads only
--   s:status() -> table          see the end of this header
--   s:clear_cure_watch()         Sync Box Settings' "Repair a sync with no picture by itself
--                                again" (7.2; an addition to 16.2)
--   s:reset(why)                 Forget Pairing, a new box, a refused token, the offline rule,
--                                a wiring change ("wiring" also clears the seat record and
--                                the cure watch, AC20)
--
-- Dependencies (16.2), each optional, each called under pcall:
--   now() -> ms; after(ms, fn) -> a handle with :Cancel(); log; persist_get(key),
--   persist_set(key, value): the driver's C4:PersistGetValue and C4:PersistSetValue (SDK
--   docs-driverworks-api 26.5_persistence/_4-PersistSetValue.md: a table value is kept);
--   box_id() -> the box's id (the record applies to that id only, AC16, AC29);
--   send(fields, tag, cb, opts) -> true | false, why: through tko.set, cb(tag, ok, model,
--     why, detail) as the queue's; opts { alone = true } for the cure's wake (the queue's
--     `alone`, AR2; the driver may also derive it from the tag { kind = "cure", step =
--     "wake" }). Tags: { kind = "cure", step = "seat" | "sleep" | "wake" | "start" },
--     { kind = "reseat", step = "away" | "back" }, { kind = "input_fix" },
--     { kind = "plan_stop" }; under SR3 the cure's start goes with the plan's own tag when
--     start_plan was given it, else { kind = "cure", step = "start", plan = true };
--   cancel(kind) -> true when it removed a write of that kind not yet sent (the cure's
--     sleep: then nothing more is sent, 7.4 step 10); anything else means it is out;
--   drop(kind), optional (an addition to 16.2): ends every waiting write of that kind, out or
--     not, so the queue never sends it again nor merges it with a later write: the cure's
--     sleep once a Control4 write aborts the cure after it went out (AR1: the cure's power save
--     goes alone; a Room Off merged with it would put the box to sleep with the stop);
--   takeover(), optional (an addition to 16.2): true while a take-over asks or waits; neither
--     the put-back nor the plan stop is sent then (7.5);
--   hurry(ms or nil): poller:hurry, while a remedy runs (at most CURE_WINDOW_MS plus
--     CURE_WAIT_MS for a cure, RESEAT_WAIT_MS after the back write for a re-seat) and for
--     the confirming read of a put-back or a plan stop; soon(why), optional: p:soon for that
--     confirming read instead of a hurry;
--   gated() -> true while gates 4 to 6 of 4.5 hold; wiring() -> "in_line" |
--     "behind_receiver" | "second_output"; target() -> n or nil, why; bound() -> { [n] =
--     true }; watching() -> "start" | "watching" | "rest" | "off" | "unknown"; plan() ->
--     "sync" | "no_sync" | "off" | "unknown"; last_word() -> "start" | "stop" | nil;
--   resume(done) -> true | false, why: the route's own start (av's or follow's
--     resume_now), done(ok, why) when the driver can tell its landing;
--   pending_input() -> true while a Control4 input write is queued or in flight;
--   guard() -> state, confirming, plan, origin; adopt(origin), optional: g:adopt for a
--     put-back while the plan says sync (8.2; else notify "adopt", "input_fix");
--   names(), optional: { box = "Living Room Sync Box", room = "Living Room", source =
--     "Apple TV" } for the texts (else "the sync box", "the room", "the source");
--   notify(what, a, b): "say", text, attention | "status" | "view" | "adopt", origin.
--     Collected while an entry point runs and delivered after it ("say" in order, then
--     "status", then "view"), so a callee that calls back finds the module consistent.
--   constants, optional: overrides of seat.C (specs).
--
-- The model (syncbox/state.lua; agent D adds model.awake, model.picture and model.action,
-- which this module reads when present and otherwise derives the same way, 4.1, 16.2):
-- power, mode, syncing, input, last_sync_mode, intensity, brightness, area, inputs
-- { { n, status } }, output { status }, specs { none }, video_supported, bridge { state },
-- model, overheating, undervolt, action. model.action is gate 5 as amended on 2026-12-04
-- (syncbox/state.lua's action_gate, fed at every read): a known firmware action holds a cure
-- while it reads, any other value not "none" for FIRMWARE_SETTLE_MS from its first read, then
-- counts as idle while the same value reads.
--
-- status(): dark (a dark verdict holds), dark_since, remedy (seat.REMEDY), curing,
-- reseating, tries (this episode), at_risk (the box's input is at risk), note (the Status
-- words after the sync text, 6.4), attention, offers ({ id = "remedy" | "cure_watch",
-- label, input }), fixes (put-backs landed), fight_held, plan_stopped ({ input, at } while
-- the once-per-link record of a stop that landed holds; a stop the box did not take holds
-- the record too, said and left running, AR8), cure_watch (latched), seat_pending (SR4 will follow:
-- Ready waits for its close, 5.5), gave_up, held (a cure's wake held by R5).

local state = require("syncbox.state")

local seat = {}

seat.KEY = "syncbox_seat"     -- the persisted seat record, keyed inside by the box id
seat.RECIPE = "SR0"           -- or "SR3" (5.3; AM30)
seat.SEAT_AT_REST = false     -- true: SR4 (5.3; AM6, AM30)
seat.REMEDY = "cure"          -- or "reseat", the alternative of R7 (7.4)

seat.C = {
	NO_PICTURE_MS = 20000,           -- dark this long (6.2); the guard's LINK_GRACE_MS
	NO_PICTURE_AT_RISK_MS = 10000,   -- ... or this long on an input at risk (5.3, AF20)
	NO_PICTURE_READS = 5,            -- and on at least this many reads
	CURE_SLEEP_MS = 3000,            -- the wake this long after the read that shows the box asleep
	CURE_STEP_MS = 5000,             -- the wake goes anyway this long after the sleep
	CURE_START_MS = 2000,            -- the start no sooner than this after the wake landed
	CURE_WAIT_MS = 15000,            -- a picture within this of the start: success
	CURE_WINDOW_MS = 20000,          -- the window closes at the latest this long after the sleep
	CURE_SINK_MS = 15000,            -- the cure watch: the output linked again within this
	RESEAT_AWAY_MS = 1000,           -- the re-seat's time on the away input (AM20)
	RESEAT_WAIT_MS = 15000,          -- a picture within this of the back write
	REMEDY_TRIES = 2,                -- per episode
	REMEDY_GAP_MS = 30000,           -- the second try this long after the failed one
	REMEDY_BUDGET = 6,               -- tries per box ...
	REMEDY_BUDGET_WINDOW_MS = 3600000, -- ... in this time
	INPUT_CONFIRM_MS = 1000,         -- a move confirmed by a read this much later (8.2)
	FIGHT_MAX = 3,                   -- moves within FIGHT_WINDOW_MS of a put-back, then hold
	FIGHT_WINDOW_MS = 60000,
	PLAN_STOP_CONFIRM_MS = 1000,     -- two reads this far apart before the plan stop (8.4)
	HURRY_MS = 1000,                 -- the poller's cadence while a remedy runs
	-- 4.5 gate 5 (amended 2026-12-04): a device action that is none of the known firmware
	-- actions holds a cure this long from its first read (keep-awake's FIRMWARE_SETTLE_MS).
	FIRMWARE_SETTLE_MS = 120000,
}

-- The texts of 6.4, 8.2 and 8.4 (placeholders: Living Room, Living Room Sync Box, Apple TV).
seat.TEXT = {
	dark = "no picture on %s (no signal while syncing)",
	unplugged = "no picture on %s (no cable or the source is off)",
	tv_off = "no picture (the TV or receiver is off)",
	curing = "no picture on %s: waking the box again on it",
	reseating = "no picture on %s: re-seating the input",
	gave_up = "no picture on %s (woken again %s; is the source on?)",
	gave_up_reseat = "no picture on %s (re-seated %s; is the source on?)",
	music = "%s may have no signal (the box woke on %s): %s, in Sync Box Settings",
	hint = "connect the receiver's second output to %s in Composer",
	offer_cure = "Wake the box again on %s now",
	offer_reseat = "Re-seat %s now",
	offer_watch = "Repair a sync with no picture by itself again",
}

local SYNC_MODES = { video = true, game = true, music = true }
local VIDEO_MODES = { video = true, game = true }
local DISPLAY = { in_line = true, behind_receiver = true }
local IN_SESSION = { start = true, watching = true }
local WATCHING = { start = true, watching = true, rest = true, off = true, unknown = true }
local PLANS = { sync = true, no_sync = true, off = true }
-- What a Control4 write inside a cure window may name and still be folded (7.4 step 10).
local FOLDABLE = { hdmiActive = true, intensity = true, brightness = true, mode = true, syncActive = true }
local LEVELS = { "intensity", "brightness" }

local function copy(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = type(v) == "table" and copy(v) or v
	end
	return out
end

local function shallow(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = v
	end
	return out
end

local function input_number(v)
	if type(v) == "number" then
		return (v >= 1 and v <= 4 and v == math.floor(v)) and v or nil
	end
	if type(v) == "string" then
		local n = v:match("^input([1-4])$") or v:match("^([1-4])$")
		return n and tonumber(n) or nil
	end
	return nil
end

local function hdmi(n)
	return "HDMI " .. tostring(n or "?")
end

local function secs(ms)
	return math.max(0, math.floor((tonumber(ms) or 0) / 1000 + 0.5))
end

local function times(n)
	if n == 1 then
		return "once"
	elseif n == 2 then
		return "twice"
	end
	return tostring(n) .. " times"
end

local function ucfirst(s)
	return (s:gsub("^%l", string.upper))
end

local function set_of(list)
	local out = {}
	if type(list) == "table" then
		for k, v in pairs(list) do
			local n = input_number(v == true and k or v)
			if n then
				out[n] = true
			end
		end
	end
	return out
end

local function list_of(set)
	local out = {}
	for n in pairs(set or {}) do
		out[#out + 1] = n
	end
	table.sort(out)
	return out
end

-- 4.1: true awake, false asleep, nil unknown (agent D's model.awake when the model has it).
local function awake_of(m)
	if type(m) ~= "table" then
		return nil
	end
	if m.awake == true or m.awake == false then
		return m.awake
	end
	if m.power == "on" and (m.mode == "passthrough" or SYNC_MODES[m.mode]) then
		return true
	end
	if m.mode == "powersave" and (m.power == "powersave" or m.power == nil) then
		return false
	end
	return nil
end

-- 16.2's model.picture: true (specs not "no signal" and videoSyncSupported true), false
-- (specs "no signal" and the flag not true), nil (no specs, or the two disagree).
local function picture_of(m)
	if type(m) ~= "table" then
		return nil
	end
	if m.picture == true or m.picture == false then
		return m.picture
	end
	local s = m.specs
	if type(s) ~= "table" then
		return nil
	end
	if s.none ~= true and m.video_supported == true then
		return true
	end
	if s.none == true and m.video_supported ~= true then
		return false
	end
	return nil
end

local function input_status(m, n)
	if type(m) ~= "table" or type(m.inputs) ~= "table" then
		return nil
	end
	for _, i in ipairs(m.inputs) do
		if type(i) == "table" and i.n == n then
			return i.status
		end
	end
	return nil
end

local function output_status(m)
	return type(m) == "table" and type(m.output) == "table" and m.output.status or nil
end

local function input_count(m)
	return type(m) == "table" and type(m.inputs) == "table" and #m.inputs or 0
end

-- Gate 5 (4.5): the device action a read shows (agent D's model.action; "none" is its idle value).
local function action_of(m)
	local a = type(m) == "table" and m.action or nil
	if type(a) == "table" then
		a = a.action
	end
	return a
end

local function protected(m)
	return type(m) == "table" and (m.overheating == true or m.undervolt == true)
end

local function starts_sync(f)
	return f.syncActive == true or SYNC_MODES[f.mode] == true
end

local function sync_mode_of(m)
	if type(m) ~= "table" then
		return nil
	end
	if SYNC_MODES[m.mode] then
		return m.mode
	end
	if SYNC_MODES[m.last_sync_mode] then
		return m.last_sync_mode
	end
	return nil
end

local function fields_text(f)
	local parts = {}
	for _, k in ipairs({ "hdmiActive", "hdmiSource", "hueTarget", "mode", "syncActive", "intensity", "brightness" }) do
		if f[k] ~= nil then
			parts[#parts + 1] = k .. "=" .. tostring(f[k])
		end
	end
	return table.concat(parts, ", ")
end

local function tag_text(tag)
	if type(tag) ~= "table" then
		return tostring(tag)
	end
	return tostring(tag.kind) .. (tag.step and (":" .. tag.step) or "")
end

local function bridge_state(m)
	return type(m) == "table" and type(m.bridge) == "table" and m.bridge.state or nil
end

-- The module ----------------------------------------------------------------------------------------

local S = {}
S.__index = S

function seat.new(deps)
	deps = deps or {}
	local s = setmetatable({}, S)
	s.deps = deps
	s.log = deps.log or require("common.log")
	s.now = deps.now or function()
		if C4 ~= nil and type(C4.GetTime) == "function" then
			return C4:GetTime()
		end
		return os.time() * 1000
	end
	s.after = deps.after or function(ms, fn)
		return C4:SetTimer(ms, function() fn() end)
	end
	s.c = copy(seat.C)
	for k, v in pairs(type(deps.constants) == "table" and deps.constants or {}) do
		if type(v) == type(s.c[k]) then
			s.c[k] = v
		end
	end
	s.timers, s.timer_gen, s.gen = {}, {}, 0
	s.outbox, s.depth = {}, 0
	s.sending = false
	s.jobs = 0
	s.hurry_want, s.hurry_sent = {}, "nil"
	s:_clear()
	s.rec, s.rec_id, s.rec_sig = nil, nil, nil
	return s
end

-- Everything but the persisted record: the runtime of one run.
function S:_clear()
	self.since = nil            -- since the last wake: { woke_on, visited = set, pictured = set }
	self.asleep_seen = nil      -- the last read with a known power state showed the box asleep
	self.prev, self.prev_at = nil, nil
	self.baseline_left = 2      -- 4.7, N7: the first two reads are the baseline
	self.base = nil             -- { input, target, sync } seen at the baseline
	self.run = nil              -- the dark run (6.2)
	self.episode = nil          -- the remedy episode (7.4 step 9)
	self.job = nil              -- the cure or the re-seat that runs
	self.fix = nil              -- a put-back out (8.2)
	self.fix_seen = nil         -- a move seen, waiting for its confirming read
	self.fight = { count = 0, at = nil, held = false, input = nil }
	self.refused = nil          -- { n, model }: a target the box refused outright
	self.fixes = 0
	self.ps_seen = nil          -- a sync against the plan seen, waiting for its confirming read
	self.ps_out = nil           -- a plan stop out
	self.plink = nil            -- once per link: { input, left, at, reported, why }
	self.budget = {}            -- the times of the tries of the last hour
	self.watch = nil            -- the cure watch after a cure's wake
	self.music = nil            -- a music sync on an input at risk (6.4, 7.2)
	self.sync_on = nil          -- the input the running sync started on (6.1 clause 3)
	self.was_syncing = false
	self.sr4_want = nil         -- a selection at rest that SR4 will follow
	self.sr4_wake = nil         -- the wake SR4 ran for (no second try)
	self.wake_gen = 0
	self.status_sig, self.view_sig = nil, nil
	self.held = nil             -- a cure's wake held by R5 (display wirings)
	self.hint = nil
	self.own_resume = nil       -- the put-back's own resume is running (8.2: no Control4 start)
	self.act = state.action_gate(self.c.FIRMWARE_SETTLE_MS) -- gate 5's device action (4.5, amended 2026-12-04)
end

-- Gate 5 (4.5, amended 2026-12-04): a firmware action in the read `m` holds the cure.
function S:_action_busy(m)
	return (self.act:busy(action_of(m), self.now()))
end

-- Dependencies -------------------------------------------------------------------------------------

function S:_dep(name, ...)
	local fn = self.deps[name]
	if type(fn) ~= "function" then
		return nil
	end
	local ok, a, b, c, d = pcall(fn, ...)
	if not ok then
		self.log.warn("seat: %s() failed: %s", name, tostring(a))
		return nil
	end
	return a, b, c, d
end

function S:_wiring()
	local w = self:_dep("wiring")
	if w == "in_line" or w == "behind_receiver" or w == "second_output" then
		return w
	end
	local m = self.prev
	return m and m.wiring or "in_line"
end

function S:_target()
	local n, why = self:_dep("target")
	return input_number(n), why
end

function S:_bound()
	return set_of(self:_dep("bound"))
end

function S:_watching()
	local v = self:_dep("watching")
	return WATCHING[v] and v or "unknown"
end

function S:_in_session()
	return IN_SESSION[self:_watching()] == true
end

function S:_plan()
	local v = self:_dep("plan")
	return PLANS[v] and v or "unknown"
end

function S:_last_word()
	local v = self:_dep("last_word")
	return (v == "start" or v == "stop") and v or nil
end

function S:_gated()
	return self:_dep("gated") == true
end

function S:_pending_input()
	return self:_dep("pending_input") == true
end

-- 7.5: a take-over asks or waits (the driver's st.take).
function S:_takeover()
	return self:_dep("takeover") == true
end

function S:_guard()
	local st, conf, plan, origin = self:_dep("guard")
	return st, conf == true, plan, origin
end

function S:_box_id()
	local id = self:_dep("box_id")
	return (type(id) == "string" and id ~= "") and id or nil
end

function S:_names()
	local n = self:_dep("names")
	n = type(n) == "table" and n or {}
	local function text(v)
		return (type(v) == "string" and v ~= "") and v or nil
	end
	return { box = text(n.box) or "the sync box", room = text(n.room) or "the room", source = text(n.source) }
end

-- Control4's plan as one comparable text: a change ends the episode and aborts a remedy.
function S:_plan_sig()
	return table.concat({ self:_plan(), tostring((self:_target())), tostring(self:_in_session()) }, "|")
end

function S:_emit(what, a, b)
	self.outbox[#self.outbox + 1] = { what, a, b }
end

function S:_say(text, attention, warn)
	if warn then
		self.log.warn("seat: %s", text)
	else
		self.log.info("seat: %s", text)
	end
	self:_emit("say", text, attention)
end

-- The send: through tko.set. While it runs, a fold the driver offers back is no Control4 write.
function S:_send(fields, tag, cb, opts)
	if type(self.deps.send) ~= "function" then
		return false, "no send"
	end
	local function answer(t, ok, model, why, detail)
		if type(cb) == "function" then
			self:_run(cb, t, ok, model, why, detail)
		end
	end
	self.sending = true
	local fine, a, b = pcall(self.deps.send, fields, tag, answer, opts)
	self.sending = false
	if not fine then
		self.log.warn("seat: send failed: %s", tostring(a))
		return false, tostring(a)
	end
	if a == false then
		return false, b
	end
	self.log.info("seat: sent %s (%s)", fields_text(fields), tag_text(tag))
	return true
end

-- Timers --------------------------------------------------------------------------------------------

function S:_cancel(name)
	self.timer_gen[name] = nil
	local h = self.timers[name]
	self.timers[name] = nil
	-- A C4LuaTimer may be userdata on the controller, as C4 is (#593).
	if type(h) == "function" then
		pcall(h)
	elseif h ~= nil then
		pcall(function() h:Cancel() end)
	end
end

function S:_cancel_all()
	for name in pairs(self.timers) do
		self:_cancel(name)
	end
end

function S:_arm(name, ms, fn)
	self:_cancel(name)
	self.gen = self.gen + 1
	local gen = self.gen
	self.timer_gen[name] = gen
	local ok, handle = pcall(self.after, math.max(1, math.floor(ms)), function()
		if self.timer_gen[name] ~= gen then
			return
		end
		self.timer_gen[name] = nil
		self.timers[name] = nil
		self:_run(fn)
	end)
	if ok then
		if self.timer_gen[name] == gen then
			self.timers[name] = handle
		end
	else
		self.timer_gen[name] = nil
		self.log.warn("seat: no timer for %s: %s", name, tostring(handle))
	end
end

-- Entry points --------------------------------------------------------------------------------------

function S:_run(fn, ...)
	self.depth = self.depth + 1
	local ok, a, b = pcall(fn, self, ...)
	if not ok then
		self.log.warn("seat: %s", tostring(a))
		a, b = nil, nil
	end
	self.depth = self.depth - 1
	if self.depth == 0 then
		local fine, err = pcall(self._finish, self)
		if not fine then
			self.log.warn("seat: %s", tostring(err))
		end
	end
	return a, b
end

function S:_hurry(reason, on)
	self.hurry_want[reason] = on and true or nil
end

function S:_apply_hurry()
	local want = next(self.hurry_want) ~= nil and self.c.HURRY_MS or nil
	local sig = tostring(want)
	if sig == self.hurry_sent then
		return
	end
	self.hurry_sent = sig
	self:_dep("hurry", want)
end

function S:_finish()
	self:_apply_hurry()
	self:_save()
	local sig = self:_status_sig()
	if sig ~= self.status_sig then
		self.status_sig = sig
		self:_emit("status")
	end
	local vsig = self:_view_sig()
	if vsig ~= self.view_sig then
		self.view_sig = vsig
		self:_emit("view")
	end
	local out = self.outbox
	self.outbox = {}
	if type(self.deps.notify) ~= "function" then
		return
	end
	local status, view = false, false
	for _, n in ipairs(out) do
		if n[1] == "status" then
			status = true
		elseif n[1] == "view" then
			view = true
		else
			local ok, err = pcall(self.deps.notify, n[1], n[2], n[3])
			if not ok then
				self.log.warn("seat: notify %s failed: %s", tostring(n[1]), tostring(err))
			end
		end
	end
	for _, what in ipairs({ status and "status" or false, view and "view" or false }) do
		if what then
			local ok, err = pcall(self.deps.notify, what)
			if not ok then
				self.log.warn("seat: notify %s failed: %s", what, tostring(err))
			end
		end
	end
end

-- The seat record (5.3) ---------------------------------------------------------------------------

function S:_load()
	local id = self:_box_id()
	if self.rec and self.rec_id == id then
		return self.rec
	end
	if self.rec and self.rec_id ~= id then
		-- Another box (B7, B8): nothing of the old one applies (AC16).
		self.since, self.asleep_seen, self.episode, self.run = nil, nil, nil, nil
	end
	self.rec_id = id
	local rec = { known = false, cure_watch = false }
	if id then
		local stored = self:_dep("persist_get", seat.KEY)
		if type(stored) == "table" and stored.v == 1 and stored.box_id == id then
			rec.known = stored.known ~= false
			rec.slept_on = input_number(stored.slept_on)
			rec.awake_on = input_number(stored.awake_on)
			rec.cure_watch = stored.cure_watch == true
			if type(stored.since) == "table" then
				self.since = {
					woke_on = input_number(stored.since.woke_on),
					visited = set_of(stored.since.visited),
					pictured = set_of(stored.since.pictured),
				}
			end
		end
	end
	self.rec = rec
	self.rec_sig = self:_rec_sig()
	return rec
end

function S:_rec_table()
	local r = self.rec
	local t = {
		v = 1, box_id = self.rec_id, known = r.known, slept_on = r.slept_on, awake_on = r.awake_on,
		cure_watch = r.cure_watch or nil,
	}
	if self.since then
		t.since = { woke_on = self.since.woke_on, visited = list_of(self.since.visited),
			pictured = list_of(self.since.pictured) }
	end
	return t
end

function S:_rec_sig()
	if not self.rec then
		return nil
	end
	local t = self:_rec_table()
	local since = t.since and table.concat({ tostring(t.since.woke_on), table.concat(t.since.visited, ","),
		table.concat(t.since.pictured, ",") }, "/") or "-"
	return table.concat({ tostring(t.box_id), tostring(t.known), tostring(t.slept_on), tostring(t.awake_on),
		tostring(t.cure_watch), since }, "|")
end

-- Written only when it changed (the input of the last awake read changes rarely).
function S:_save()
	if not self.rec or not self.rec_id then
		return
	end
	local sig = self:_rec_sig()
	if sig == self.rec_sig then
		return
	end
	self.rec_sig = sig
	self:_dep("persist_set", seat.KEY, self:_rec_table())
end

-- One good read: a sleep sets slept_on from the last awake read (an input selected while
-- asleep does not count, AF17); a wake starts a new record of what was seen since.
function S:_track(m, awake)
	local rec = self.rec
	if awake == true then
		if self.asleep_seen == true then
			self.wake_gen = self.wake_gen + 1
			self.since = { woke_on = m.input, visited = {}, pictured = {} }
		elseif self.asleep_seen == nil and not self.since and rec.known and rec.awake_on == nil then
			-- Asleep at the last run, awake now: it woke while the driver was away, on this input.
			self.since = { woke_on = m.input, visited = {}, pictured = {} }
		end
		if self.since and m.input then
			self.since.visited[m.input] = true
			if picture_of(m) == true then
				self.since.pictured[m.input] = true
			end
		end
		if m.input then
			rec.awake_on = m.input
			rec.known = true
		end
		self.asleep_seen = false
		self.held = nil
	elseif awake == false then
		if self.asleep_seen ~= true then
			-- The input of the last awake read, persisted across a restart (AC9, AC108); the
			-- asleep read's own input only with no record for this box.
			local on = rec.awake_on
			if on == nil and not rec.known then
				on = m.input
			end
			rec.slept_on = on or rec.slept_on
			rec.awake_on = nil
			rec.known = true
			self.since = nil
			self.log.debug("seat: asleep; slept on %s", tostring(rec.slept_on))
		end
		self.asleep_seen = true
	end
end

-- Whether input n is at risk (5.3), for the box as model m shows it (the last read by default).
function S:_risk(n, m)
	m = m or self.prev
	if not n or not self.rec then
		return false
	end
	local awake = awake_of(m)
	local so = self.rec.slept_on
	if awake == false then
		-- What the wake will bring: the input the box reads, and it slept on slept_on.
		so = so or (m and m.input)
		return not (n == so and m.input == so)
	end
	local s = self.since
	if not s then
		return false -- no wake seen: no evidence (AR6)
	end
	if s.pictured[n] then
		return false
	end
	if so ~= nil and n ~= so then
		return true
	end
	for i in pairs(s.visited) do
		if i ~= n then
			return true
		end
	end
	if m and m.input and m.input ~= n then
		return true -- the switch to n itself comes from another input
	end
	return false
end

function S:at_risk(n)
	local ok, v = pcall(function()
		self:_load()
		return self:_risk(input_number(n), self.prev)
	end)
	return ok and v == true
end

function S:slept_on()
	local ok, v = pcall(function()
		return self:_load().slept_on
	end)
	return ok and v or nil
end

function S:contact()
	return self:_run(function(s)
		s.baseline_left = 2
		s.base = nil
	end)
end

-- 6.1 ----------------------------------------------------------------------------------------------

-- "dark", "unplugged" (clause 4's legitimate case), "tv_off" (clause 7's), or nil.
function S:_dark_kind(m)
	if m.syncing ~= true or not VIDEO_MODES[m.mode] or awake_of(m) ~= true then
		return nil -- clause 1 (music is reported only)
	end
	if bridge_state(m) ~= "streaming" then
		return nil -- clause 2
	end
	local n = m.input
	if not n then
		return nil
	end
	local target = self:_target()
	if target then
		if n ~= target then
			return nil -- clause 3: the wired-input case (8.2)
		end
	elseif self.sync_on and n ~= self.sync_on then
		return nil
	end
	local specs = m.specs
	if type(specs) ~= "table" or specs.none ~= true then
		return nil -- clause 5
	end
	if m.video_supported == true then
		return nil -- clause 6
	end
	local st = input_status(m, n)
	if st == "unplugged" then
		return "unplugged"
	end
	if st ~= "plugged" then
		return nil -- clause 4: unknown or absent gives no verdict
	end
	if DISPLAY[self:_wiring()] then
		local o = output_status(m)
		if o == "unplugged" or o == "plugged" then
			return "tv_off" -- clause 7
		end
		if o ~= nil and o ~= "linked" then
			return nil
		end
	end
	return "dark"
end

-- 6.2: the debounce, the verdict, the episode and its tries.
function S:_watch_dark(m, now)
	local kind = self:_dark_kind(m)
	if kind and self:_pending_input() then
		kind = nil -- a Control4 input write: the clock starts again after it lands
	end
	local ep = self.episode
	if ep and ep.sig ~= self:_plan_sig() then
		self:_end_episode("plan")
		ep = nil
	end
	if not kind then
		self.run = nil
		if ep and m.syncing == true and m.input == ep.input and picture_of(m) == true then
			self:_end_episode("picture")
		end
		return
	end
	local r = self.run
	if not r or r.kind ~= kind or r.input ~= m.input then
		r = { kind = kind, since = now, reads = 0, input = m.input }
		self.run = r
	end
	r.reads = r.reads + 1
	if kind ~= "dark" then
		if not r.verdict and now - r.since >= self.c.NO_PICTURE_MS and r.reads >= self.c.NO_PICTURE_READS then
			r.verdict = now
			self.log.info("seat: no picture on %s (%s)", hdmi(m.input), kind)
		end
		return
	end
	local risk = self:_risk(m.input, m)
	if not r.verdict then
		local bound = risk and self.c.NO_PICTURE_AT_RISK_MS or self.c.NO_PICTURE_MS
		if now - r.since >= bound and r.reads >= self.c.NO_PICTURE_READS then
			r.verdict, r.risk = now, risk
			self.log.info("seat: no picture on %s for %d s while syncing%s", hdmi(m.input), secs(now - r.since),
				risk and " (the input is at risk)" or "")
		end
	end
	if not ep then
		if not r.verdict then
			return
		end
		ep = { input = m.input, tries = 0, since = r.since, sig = self:_plan_sig() }
		self.episode = ep
	end
	if self.job or ep.gave_up then
		return
	end
	if ep.tries == 0 then
		if r.verdict then
			self:_auto(m, now, r)
		end
	elseif ep.last_fail_at and now - ep.last_fail_at >= self.c.REMEDY_GAP_MS then
		self:_auto(m, now, r) -- only this clock starts the second try (6.2, 7.4 step 9)
	end
end

function S:_end_episode(why)
	if self.episode then
		self.log.debug("seat: episode on %s ends (%s)", hdmi(self.episode.input), why)
	end
	self.episode = nil
end

function S:_budget_left()
	local now, keep = self.now(), {}
	for _, t in ipairs(self.budget) do
		if now - t < self.c.REMEDY_BUDGET_WINDOW_MS then
			keep[#keep + 1] = t
		end
	end
	self.budget = keep
	return self.c.REMEDY_BUDGET - #keep
end

-- 7.2: whether the remedy runs by itself here; false and why when it is offered only.
function S:_auto_ok(m)
	local w = self:_wiring()
	local reseat = seat.REMEDY == "reseat"
	if not reseat and DISPLAY[w] and self.rec.cure_watch then
		return false, "cure_watch"
	end
	if self:_plan() ~= "sync" then
		return false, "plan"
	end
	if self:_last_word() ~= "start" then
		return false, "not_control4"
	end
	local gs, confirming = self:_guard()
	if gs ~= "ARMED" or confirming then
		return false, "guard"
	end
	if self:_budget_left() <= 0 then
		return false, "budget"
	end
	if reseat then
		if input_count(m) < 2 or m.model == "HSB3" then
			return false, "one_input"
		end
		local away = self:_away(m, false)
		if not away then
			return false, "no_away"
		end
	end
	return true
end

-- The verdict's remedy, or the offer.
function S:_auto(m, now, r)
	local ep = self.episode
	local ok, why = self:_auto_ok(m)
	if not ok then
		if not ep.offered then
			ep.offered = why
			self.log.info("seat: no picture on %s: offered only (%s)", hdmi(m.input), tostring(why))
			if why == "budget" then
				local n = hdmi(m.input)
				self:_say(string.format("No picture on %s while syncing; not repaired by itself (%d repairs in the "
					.. "last hour; %s, in Sync Box Settings)", n, self.c.REMEDY_BUDGET,
					string.format(seat.REMEDY == "reseat" and seat.TEXT.offer_reseat or seat.TEXT.offer_cure, n)),
					nil, true)
			end
		end
		return
	end
	self:_begin("verdict", m.input, { dark_ms = now - r.since, risk = r.risk })
end

function S:_give_up(ep)
	ep.gave_up = true
	local n = hdmi(ep.input)
	local text
	if seat.REMEDY == "reseat" then
		text = string.format("Still no picture on %s after re-seating it %s; stopped trying (Re-seat %s now, in "
			.. "Sync Box Settings, tries again)", n, times(ep.tries), n)
	else
		text = string.format("Still no picture on %s after waking the box again on it %s; stopped trying (Wake "
			.. "the box again on %s now, in Sync Box Settings, tries again)", n, times(ep.tries), n)
	end
	self:_say(text, self:_give_up_attention(ep), true)
end

function S._give_up_attention(_, ep)
	return string.format("Still no picture on %s: is the source on? (%s, in Sync Box Settings)", hdmi(ep.input),
		string.format(seat.REMEDY == "reseat" and seat.TEXT.offer_reseat or seat.TEXT.offer_cure, hdmi(ep.input)))
end

-- The away input of the re-seat (7.3): the lowest unplugged input other than B with no
-- Composer connection; with `offered`, a plugged one with no connection too. Never a
-- connected input.
function S:_away(m, offered)
	local b = self:_bound()
	local B = m.input
	local plugged
	for _, i in ipairs(type(m.inputs) == "table" and m.inputs or {}) do
		if type(i) == "table" and i.n ~= B and not b[i.n] then
			if i.status == "unplugged" then
				return i.n
			elseif i.status == "plugged" and not plugged then
				plugged = i.n
			end
		end
	end
	return offered and plugged or nil
end

-- The remedy: a job -------------------------------------------------------------------------------

-- how: "verdict" | "click" | "sr3" | "sr4". opts: dark_ms, risk, done, away, plan_fields, plan_tag,
-- plan_cb.
function S:_begin(how, B, opts)
	opts = opts or {}
	local now = self.now()
	self.jobs = self.jobs + 1
	local j = {
		id = self.jobs, kind = seat.REMEDY == "reseat" and how ~= "sr3" and how ~= "sr4" and "reseat" or "cure",
		how = how, input = B, phase = "pending", t0 = now, reads = {}, folds = {}, sess0 = self:_in_session(),
		sig0 = how ~= "sr3" and self:_plan_sig() or nil, dark_ms = opts.dark_ms, risk = opts.risk, done = opts.done,
		away = opts.away, plan_fields = opts.plan_fields, plan_tag = opts.plan_tag, plan_cb = opts.plan_cb,
		woke_on = self.since and self.since.woke_on or nil,
	}
	if how == "verdict" and self.run then
		j.reads = { self.run.since, now } -- the dark run's own reads (AF11's two reads)
	end
	self.job = j
	self.held = nil
	if self.episode then
		self.episode.offered = nil
	end
	self:_hurry("job", true)
	self:_arm("job_cap", self.c.CURE_WINDOW_MS + self.c.CURE_WAIT_MS, function(s)
		if s.job == j and j.phase == "pending" and j.how ~= "verdict" then
			return s:_end_job("failed", "the box was not ready")
		end
		s:_hurry("job", false)
	end)
	self.log.info("seat: %s on %s (%s)", j.kind == "cure" and "the cure" or "the re-seat", hdmi(B), how)
	-- SR3 begins inside start_plan, before av or follow has routed: it waits for the next read.
	if self.prev and how ~= "sr3" then
		self:_step(self.prev)
	end
	return j
end

-- The gates of 7.4 step 2, at the moment of a write.
function S:_gates_ok(j, m)
	if self:_gated() or self:_action_busy(m) or protected(m) then
		return false
	end
	if awake_of(m) ~= true then
		return false
	end
	if j.how == "verdict" then
		local gs, confirming = self:_guard()
		if gs ~= "ARMED" or confirming then
			return false
		end
	end
	return true
end

function S:_aborted_by_plan(j)
	local sig = self:_plan_sig()
	if j.sig0 == nil then
		j.sig0 = sig -- SR3: the plan as it stands once the start was routed
		return false
	end
	return j.sig0 ~= sig
end

-- A read while the job is pending (before its first write) or seated.
function S:_step(m)
	local j = self.job
	if not j or not (j.phase == "pending" or j.phase == "seated") then
		return
	end
	if self:_aborted_by_plan(j) then
		return self:_end_job("aborted", "Control4 changed the plan")
	end
	if j.how == "verdict" and j.phase == "pending" then
		if self:_dark_kind(m) ~= "dark" then
			return self:_end_job("cancelled", "the picture came back")
		end
		local auto, why = self:_auto_ok(m)
		if not auto then
			return self:_end_job("cancelled", "offered only now (" .. tostring(why) .. ")")
		end
	end
	if j.phase == "pending" and self:_pending_input() and j.how ~= "sr3" then
		return self:_end_job("aborted", "Control4 selected an input")
	end
	local at = self.prev_at or self.now()
	if j.reads[#j.reads] ~= at then
		j.reads[#j.reads + 1] = at
	end
	while #j.reads > 2 do
		table.remove(j.reads, 1)
	end
	if #j.reads < 2 or j.reads[2] - j.reads[1] < 1000 then
		return
	end
	if not self:_gates_ok(j, m) then
		return
	end
	if j.kind == "reseat" then
		return self:_reseat_away(m)
	end
	if m.input ~= j.input then
		if j.phase == "pending" then
			j.phase = "seat"
			local ok = self:_send({ hdmiSource = "input" .. j.input }, { kind = "cure", step = "seat" },
				function(s, _, okk, _, why)
					if s.job == j and j.phase == "seat" then
						if okk then
							j.phase = "seated"
						else
							s:_end_job("failed", "the box did not take " .. hdmi(j.input) .. " (" .. tostring(why) .. ")")
						end
					end
				end)
			if not ok then
				return self:_end_job("failed", "the input write was not taken")
			end
		end
		return
	end
	self:_sleep(m)
end

-- What the last read before the sleep showed, for the view and the start (7.4 step 7).
local function snapshot(m)
	return {
		syncing = m.syncing == true, mode = sync_mode_of(m), intensity = m.intensity, brightness = m.brightness,
		area = m.area, output = output_status(m),
	}
end

function S:_count_try(j)
	if j.counted then
		return
	end
	j.counted = true
	self.budget[#self.budget + 1] = self.now()
	local ep = self.episode
	if ep and (j.how == "verdict" or j.how == "click") then
		ep.tries = ep.tries + 1
	end
end

-- 7.4 steps 4 and 5: the window opens with the sleep.
function S:_sleep(m)
	local j = self.job
	local now = self.now()
	j.pre = snapshot(m)
	j.phase = "sleep"
	j.t_sleep = now
	j.window = true
	j.until_ms = now + self.c.CURE_WINDOW_MS
	self:_count_try(j)
	self:_hurry("job", true)
	local ok = self:_send({ mode = "powersave" }, { kind = "cure", step = "sleep" }, function(s, _, okk, _, why)
		if s.job ~= j or okk then
			return
		end
		if why == "refused" or why == "not sent" then
			if j.phase == "sleep" then
				return s:_end_job("failed", "the box refused the power save (" .. tostring(why) .. ")")
			end
		elseif why == "not landed" and j.phase == "sleep" then
			s:_wake("unconfirmed")
		end
	end)
	if not ok then
		return self:_end_job("failed", "the power save was not taken")
	end
	self:_arm("cure_step", self.c.CURE_STEP_MS, function(s)
		if s.job == j and j.phase == "sleep" then
			s:_wake("step")
		end
	end)
	self:_arm("cure_window", self.c.CURE_WINDOW_MS, function(s)
		if s.job == j then
			s:_window_timeout()
		end
	end)
	self:_arm("job_cap", self.c.CURE_WINDOW_MS + self.c.CURE_WAIT_MS, function(s)
		s:_hurry("job", false)
	end)
end

-- R5 in the display wirings: Room Off or a source that skips the box during the sleep.
function S:_r5_hold(j)
	return DISPLAY[self:_wiring()] == true and j.sess0 and not self:_in_session()
		and (self:_watching() == "off" or self:_watching() == "rest")
end

-- 7.4 step 6.
function S:_wake(why)
	local j = self.job
	if not j or j.t_wake then
		return
	end
	self:_cancel("cure_step")
	self:_cancel("cure_sleep")
	if self:_r5_hold(j) then
		self.held = j.input
		self.log.info("seat: the cure's wake held (R5): the box stays asleep on %s until the next start through it",
			hdmi(j.input))
		return self:_end_job("held", "Room Off or a source that skips the box during the cure")
	end
	j.t_wake = self.now()
	j.phase = "wake"
	self.log.debug("seat: the cure's wake (%s)", why)
	local ok = self:_send({ hdmiActive = true }, { kind = "cure", step = "wake" }, function(s, _, okk, _, w)
		if s.job ~= j or okk or w == "superseded" then
			return
		end
		if j.phase == "wake" then
			s:_end_job("failed", "the wake did not land (" .. tostring(w) .. ")")
		end
	end, { alone = true })
	if not ok then
		return self:_end_job("failed", "the wake was not taken")
	end
end

-- 7.4 step 7: the start's fields.
function S._start_fields(_, j, m)
	if j.how == "sr3" and type(j.plan_fields) == "table" then
		local f = shallow(j.plan_fields)
		f.hdmiActive, f.hdmiSource = nil, nil
		if not starts_sync(f) then
			f.syncActive = true
		end
		return f
	end
	local pre = j.pre
	local mode = pre.mode or "video"
	local folded = {}
	for _, fold in ipairs(j.folds) do
		local f = fold.fields
		if SYNC_MODES[f.mode] then
			mode = f.mode -- latest wins
		end
		for _, k in ipairs(LEVELS) do
			if f[k] ~= nil then
				folded[k] = f[k]
			end
		end
	end
	local f = { mode = mode, syncActive = true }
	-- Control4's folded levels always; the box's own from before the sleep only where the read after
	-- the wake differs (usually nothing: a sleep keeps the levels [assumed], 7.4 step 7). An
	-- intensity belongs to its mode, so the box's own goes only with the mode it had.
	if folded.intensity ~= nil then
		f.intensity = folded.intensity
	elseif mode == pre.mode and pre.intensity ~= nil and pre.intensity ~= "unknown" and pre.intensity ~= m.intensity then
		f.intensity = pre.intensity
	end
	if folded.brightness ~= nil then
		f.brightness = folded.brightness
	elseif pre.brightness ~= nil and pre.brightness ~= m.brightness then
		f.brightness = pre.brightness
	end
	if pre.area ~= nil and pre.area ~= m.area then
		f.hueTarget = pre.area
	end
	return f
end

function S:_start(m)
	local j = self.job
	j.phase = "start"
	j.t_start = self.now()
	local fields = self:_start_fields(j, m)
	local tag = { kind = "cure", step = "start" }
	if j.how == "sr3" then
		tag = j.plan_tag ~= nil and j.plan_tag or { kind = "cure", step = "start", plan = true }
	end
	local ok = self:_send(fields, tag, function(s, t, okk, model, why, detail)
		s:_plan_answer(j, t, okk, model, why, detail) -- SR3: the plan's own start answers its writer
		if s.job ~= j then
			return
		end
		s:_answer_folds(j, okk, model, why, detail)
		if not okk then
			s:_end_job("failed", "the start did not land (" .. tostring(why) .. ")")
		end
	end)
	if not ok then
		return self:_end_job("failed", "the start was not taken")
	end
	self:_arm("cure_wait", self.c.CURE_WAIT_MS, function(s)
		if s.job == j then
			s:_end_job("failed", "no picture within " .. secs(s.c.CURE_WAIT_MS) .. " s of the start")
		end
	end)
end

-- SR3 (5.3): the plan's writer (av's chain, follow's done) hears its start once, from the cure's
-- start, the start sent as planned when the cure could not carry it, or "superseded" when a
-- Control4 write took the plan's place.
function S:_plan_answer(j, tag, ok, model, why, detail)
	local cb = j.plan_cb
	if type(cb) ~= "function" then
		return
	end
	j.plan_cb = nil
	local fine, err = pcall(cb, tag ~= nil and tag or j.plan_tag, ok, model, why, detail)
	if not fine then
		self.log.warn("seat: the plan's callback failed: %s", tostring(err))
	end
end

function S:_answer_folds(j, ok, model, why, detail)
	local folds = j.folds
	j.folds = {}
	for _, fold in ipairs(folds) do
		if type(fold.cb) == "function" then
			local fine, err = pcall(fold.cb, fold.tag, ok, model, why, detail)
			if not fine then
				self.log.warn("seat: a folded write's callback failed: %s", tostring(err))
			end
		end
	end
end

-- Folded writes that no start carried go out as they came (their own tag and callback).
function S:_resend_folds(j)
	local folds = j.folds
	j.folds = {}
	for _, fold in ipairs(folds) do
		local only_wake = true
		for k in pairs(fold.fields) do
			if k ~= "hdmiActive" then
				only_wake = false
			end
		end
		if only_wake then
			if type(fold.cb) == "function" then
				pcall(fold.cb, fold.tag, awake_of(self.prev) == true, self.prev, nil)
			end
		else
			self:_send(fold.fields, fold.tag, function(_, t, ok, model, why, detail)
				if type(fold.cb) == "function" then
					return fold.cb(t, ok, model, why, detail)
				end
			end)
		end
	end
end

function S:_close_window(j)
	if j.window then
		j.window = false
		self.run = nil -- the watchdog's clock starts again at the close (6.2)
		self:_cancel("cure_window")
	end
end

function S:_window_timeout()
	local j = self.job
	if not j or not j.window then
		return
	end
	self:_close_window(j)
	if not j.t_start and j.kind == "cure" then
		return self:_end_job("failed", "the window closed before the start")
	end
	if j.kind == "reseat" and not j.t_back then
		self:_reseat_back()
	end
end

-- A read while a job runs (any phase after pending).
function S:_job_read(m, awake)
	local j = self.job
	if not j then
		return
	end
	if j.phase == "pending" or j.phase == "seated" then
		return self:_step(m)
	end
	if j.kind == "reseat" then
		return self:_reseat_read(m)
	end
	local now = self.now()
	if j.phase == "seat" then
		return
	end
	if not j.abort and self:_aborted_by_plan(j) then
		self:_abort(j, nil, "Control4 changed the plan")
		if self.job ~= j then
			return
		end
	end
	if j.phase == "sleep" or j.phase == "asleep" then
		if self:_action_busy(m) then
			-- Gate 5 before the wake: the try ends, keep-awake wakes the box under its own gate.
			return self:_end_job("failed", "a firmware action began")
		end
		if awake == false and j.phase == "sleep" then
			j.phase, j.t_asleep = "asleep", now
			self:_cancel("cure_step")
			if j.abort then
				-- Aborted before this read (7.4 step 10): the wake now, alone, unless R5 holds it
				-- (then the try ends "held" at once).
				return self:_wake("abort")
			end
			self:_arm("cure_sleep", self.c.CURE_SLEEP_MS, function(s)
				if s.job == j and j.phase == "asleep" then
					s:_wake("slept")
				end
			end)
		end
		return
	end
	if j.phase == "wake" then
		if awake ~= true then
			return
		end
		if not j.t_woke then
			j.t_woke = now
			self:_arm_watch(j, now)
		end
		if j.abort then
			-- Control4 acted during the cure (7.4 step 10): its own write follows the wake, its input
			-- included, and nothing of the cure's goes after it (AR4, AR7: never back to B over
			-- Control4's selection).
			return self:_end_job("aborted", j.abort)
		end
		if m.input ~= j.input then
			-- An input switching setting back on moved it (7.4 step 7): Control4's input again,
			-- unless a Control4 input write is on its way (that write is Control4's input).
			if not self:_pending_input() then
				self:_send({ hdmiSource = "input" .. j.input }, { kind = "cure", step = "seat" })
			end
			return self:_end_job("failed", "the box woke on " .. hdmi(m.input))
		end
		if self:_action_busy(m) then
			return self:_end_job("failed", "a firmware action began")
		end
		if j.how == "sr4" or (j.how ~= "sr3" and not j.pre.syncing) then
			return self:_end_job("success")
		end
		if now - j.t_woke >= self.c.CURE_START_MS then
			return self:_start(m)
		end
		return
	end
	if j.phase == "start" then
		if j.window and m.syncing == true and m.input == j.input then
			self:_close_window(j)
		end
		if m.syncing == true and m.input == j.input and picture_of(m) == true then
			return self:_end_job("success")
		end
	end
end

-- The cure watch (7.2): in the display wirings, the output linked again within CURE_SINK_MS
-- of the wake, else the cure becomes offered only for this box.
function S:_arm_watch(j, now)
	if seat.REMEDY ~= "cure" or not DISPLAY[self:_wiring()] or not j.pre or j.pre.output ~= "linked" then
		return
	end
	self.watch = { since = now, input = j.input, seen = false }
	self:_arm("watch", self.c.CURE_SINK_MS, function(s)
		local w = s.watch
		s.watch = nil
		if not w or w.seen or not DISPLAY[s:_wiring()] then
			return
		end
		if s:_watching() == "off" or s:_watching() == "rest" then
			return -- Control4 turned the room off meanwhile: no harm of ours to see
		end
		local o = output_status(s.prev)
		if o == nil or o == "linked" or o == "unknown" then
			return
		end
		s.rec.cure_watch = true
		local names = s:_names()
		s:_say(string.format("Waking %s again seemed to turn the TV or receiver off; the driver no longer does it "
			.. "by itself", names.box), s:_watch_attention(w.input), true)
	end)
end

function S:_watch_attention(n)
	return string.format("Waking %s again seemed to turn the TV or receiver off; the driver no longer does it by "
		.. "itself (%s, in Sync Box Settings)", self:_names().box, string.format(seat.TEXT.offer_cure, hdmi(n)))
end

function S:_watch_read(m)
	local w = self.watch
	if w and output_status(m) == "linked" then
		w.seen = true
		self:_cancel("watch")
		self.watch = nil
	end
end

-- The end of a try: success, failed, aborted, held (R5), cancelled.
function S:_end_job(outcome, detail)
	local j = self.job
	if not j then
		return
	end
	self.job = nil
	for _, name in ipairs({ "cure_step", "cure_sleep", "cure_window", "cure_wait", "job_cap", "reseat_back",
		"reseat_wait" }) do
		self:_cancel(name)
	end
	self:_close_window(j)
	self:_hurry("job", false)
	if #j.folds > 0 then
		self:_resend_folds(j)
	end
	local now = self.now()
	self.log.info("seat: %s on %s ended: %s%s", j.kind, hdmi(j.input), outcome, detail and (" (" .. detail .. ")") or "")
	local text
	if outcome == "success" then
		text = self:_success_text(j, now)
		if j.how ~= "sr4" then
			self:_end_episode("picture")
		end
		self:_say(text)
	elseif outcome == "failed" and j.counted then
		local ep = self.episode
		if ep and (j.how == "verdict" or j.how == "click") then
			ep.last_fail_at = now
			if j.how == "click" then
				ep.gave_up = nil
			end
			if ep.tries >= self.c.REMEDY_TRIES or self:_budget_left() <= 0 then
				if j.how == "verdict" then
					self:_give_up(ep)
				else
					ep.gave_up = true
				end
			end
		end
	end
	if j.how == "sr4" then
		self.sr4_want = nil
	end
	if j.how == "sr3" and outcome ~= "aborted" and not j.t_start and type(j.plan_fields) == "table" then
		-- The plan's start goes as planned when the cure could not carry it.
		local f = shallow(j.plan_fields)
		f.hdmiActive = nil
		local sent = self:_send(f, j.plan_tag ~= nil and j.plan_tag or { kind = "cure", step = "start", plan = true },
			function(s, t, okk, model, why, d)
				s:_plan_answer(j, t, okk, model, why, d)
			end)
		if not sent then
			self:_plan_answer(j, nil, false, self.prev, "not sent")
		end
	elseif j.how == "sr3" and not j.t_start then
		self:_plan_answer(j, nil, false, self.prev, "superseded") -- a Control4 write took the plan's place
	end
	if type(j.done) == "function" then
		local ok, err = pcall(j.done, outcome == "success", text or detail or outcome)
		if not ok then
			self.log.warn("seat: done failed: %s", tostring(err))
		end
	end
end

function S._success_text(_, j, now)
	local n = hdmi(j.input)
	if j.kind == "reseat" then
		local back = secs(now - (j.t_back or now))
		local via = hdmi(j.away)
		if j.how == "click" then
			return string.format("Re-seated %s (via %s), as asked in Sync Box Settings; picture back after %d s", n,
				via, back)
		elseif j.risk and j.woke_on and j.woke_on ~= j.input then
			return string.format("%s was selected right after the box woke on %s: re-seated it (via %s); picture "
				.. "back after %d s", n, hdmi(j.woke_on), via, back)
		end
		return string.format("No picture on %s for %d s while syncing: re-seated the input (via %s); picture back "
			.. "after %d s", n, secs(j.dark_ms), via, back)
	end
	if j.how == "sr4" then
		return string.format("Woke the box again on %s so it is ready (it had woken on %s)", n, hdmi(j.woke_on))
	end
	local slept = secs((j.t_wake or now) - (j.t_sleep or now))
	local back = secs(now - (j.t_sleep or now))
	local cure = string.format("put the box in power save for %d s and woke it on %s", slept, n)
	if not j.t_start then
		return string.format("Woke the box again on %s, as asked in Sync Box Settings: %s", n, cure)
	end
	if j.how == "click" then
		return string.format("Woke the box again on %s, as asked in Sync Box Settings: %s; picture back after %d s",
			n, cure, back)
	elseif j.how == "sr3" or (j.risk and j.woke_on and j.woke_on ~= j.input) then
		if j.how == "sr3" then
			return string.format("%s was selected after the box woke on %s: %s; picture back after %d s", n,
				hdmi(j.woke_on), cure, back)
		end
		return string.format("%s was selected after the box woke on %s and had no picture for %d s: %s; picture "
			.. "back after %d s", n, hdmi(j.woke_on), secs(j.dark_ms), cure, back)
	end
	return string.format("No picture on %s for %d s while syncing: %s; picture back after %d s", n, secs(j.dark_ms),
		cure, back)
end

-- The re-seat (7.4, the alternative) ------------------------------------------------------------

function S:_reseat_away(m)
	local j = self.job
	local away = j.away or self:_away(m, j.how == "click")
	if not away or self:_bound()[away] then
		return self:_end_job("failed", "no input to re-seat through")
	end
	j.away = away
	j.pre = snapshot(m)
	j.phase = "away"
	j.t_away = self.now()
	j.window = true
	j.until_ms = j.t_away + self.c.RESEAT_WAIT_MS
	self:_count_try(j)
	self:_hurry("job", true)
	local ok = self:_send({ hdmiSource = "input" .. away }, { kind = "reseat", step = "away" },
		function(s, _, okk, _, why)
			if s.job == j and not okk and j.phase == "away" and why ~= "superseded" then
				s:_end_job("failed", "the away input did not land (" .. tostring(why) .. ")")
			end
		end)
	if not ok then
		return self:_end_job("failed", "the away write was not taken")
	end
	self:_arm("cure_window", self.c.RESEAT_WAIT_MS, function(s)
		if s.job == j then
			s:_window_timeout()
		end
	end)
end

function S:_reseat_back()
	local j = self.job
	if not j or j.t_back then
		return
	end
	self:_cancel("reseat_back")
	if j.no_back then
		return self:_end_job("aborted", "Control4 selected an input")
	end
	j.t_back = self.now()
	j.phase = "back"
	local ok = self:_send({ hdmiSource = "input" .. j.input }, { kind = "reseat", step = "back" },
		function(s, _, okk, _, why)
			if s.job ~= j then
				return
			end
			if okk then
				s:_close_window(j)
				if j.abort then
					return s:_end_job("aborted", j.abort)
				end
				j.phase = "wait"
			elseif why ~= "superseded" then
				s:_end_job("failed", "the back write did not land (" .. tostring(why) .. ")")
			else
				s:_end_job("aborted", "a Control4 write named another input")
			end
		end)
	if not ok then
		return self:_end_job("failed", "the back write was not taken")
	end
	self:_arm("job_cap", self.c.RESEAT_WAIT_MS, function(s)
		s:_hurry("job", false)
	end)
	self:_arm("reseat_wait", self.c.RESEAT_WAIT_MS, function(s)
		if s.job == j then
			s:_end_job("failed", "no picture within " .. secs(s.c.RESEAT_WAIT_MS) .. " s of the back write")
		end
	end)
end

function S:_reseat_read(m)
	local j = self.job
	if not j.abort and self:_aborted_by_plan(j) then
		j.abort = "Control4 changed the plan" -- the back write still goes (7.6)
	end
	if j.phase == "away" then
		if m.syncing ~= true and not j.abort then
			j.abort = "the sync stopped" -- a person's stop also aborts a re-seat (7.6)
		end
		if self:_pending_input() then
			j.no_back = true
		end
		if m.input == j.away then
			j.phase = "away_seen"
			self:_arm("reseat_back", self.c.RESEAT_AWAY_MS, function(s)
				if s.job == j then
					s:_reseat_back()
				end
			end)
		end
		return
	end
	if j.phase == "away_seen" then
		if self:_pending_input() then
			j.no_back = true
		end
		return
	end
	if j.phase == "wait" or j.phase == "back" then
		if m.syncing == true and m.input == j.input and picture_of(m) == true then
			return self:_end_job("success")
		end
	end
end

-- The input put-back (8.2) -------------------------------------------------------------------------

function S:_fix_read(m, awake, now)
	if self.job or (self.fix and self.fix.out) then
		return
	end
	local w = self:_wiring()
	local sess = self:_watching()
	local in_session = IN_SESSION[sess] == true
	-- R4: at rest only on a receiver's second output with a room followed.
	local at_rest = w == "second_output" and (sess == "rest" or sess == "off") and self:_plan() ~= "unknown"
	local target = self:_target()
	self.hint = nil
	if awake ~= true or not m.input or not (in_session or at_rest) then
		self.fix_seen = nil
		return
	end
	if not target then
		self.fix_seen = nil
		if w == "second_output" and in_session then
			self.hint = m.input
		end
		return
	end
	if m.input == target then
		self.fix_seen = nil
		if self.base and self.base.input then
			self.base.input = nil -- back on the target: a later move is a move
		end
		return
	end
	if self:_pending_input() then
		self.fix_seen = nil
		return
	end
	if self.base and self.base.input == m.input then
		return -- the baseline: reported, not undone (N7)
	end
	if self.fight.held or input_count(m) < 2 or m.model == "HSB3" then
		return
	end
	if self.refused and self.refused.n == target and self.refused.model == m.model then
		return
	end
	local seen = self.fix_seen
	if not seen or seen.input ~= m.input or seen.target ~= target then
		self.fix_seen = { input = m.input, target = target, at = now }
		self:_confirm_read()
		return
	end
	if now - seen.at < self.c.INPUT_CONFIRM_MS then
		return
	end
	if self:_takeover() then
		return -- 7.5: nothing of the driver's while a take-over asks or waits; the next read acts
	end
	self.fix_seen = nil
	if self:_fight_move(target) then
		return
	end
	self:_put_back(m, target, now)
end

-- Whether a read like `m` shows a move this module will put back (8.2), by _fix_read's own
-- tests, for the driver's "one line for the pair": the guard sees a read before this module
-- does, and its input_changed line is left out only when this module will say the pair.
function S:puts_back(m)
	local ok, v = pcall(function()
		if type(m) ~= "table" or (self.job and self.job.window) or (self.fix and self.fix.out) then
			return false
		end
		self:_load()
		local w, sess = self:_wiring(), self:_watching()
		local at_rest = w == "second_output" and (sess == "rest" or sess == "off") and self:_plan() ~= "unknown"
		if awake_of(m) ~= true or not m.input or not (IN_SESSION[sess] or at_rest) then
			return false
		end
		local target = self:_target()
		if not target or m.input == target or self:_pending_input() then
			return false
		end
		if self.baseline_left > 0 or (self.base and self.base.input == m.input) then
			return false -- the baseline: reported, not undone (N7)
		end
		if self.fight.held or input_count(m) < 2 or m.model == "HSB3" then
			return false
		end
		return not (self.refused and self.refused.n == target and self.refused.model == m.model)
	end)
	return ok and v == true
end

-- One more read soon: p:soon where the driver gives it, else the poller hurried until it.
function S:_confirm_read()
	if type(self.deps.soon) == "function" then
		self:_dep("soon", "seat")
	else
		self:_hurry("confirm", true)
	end
end

-- Counts a move toward the fight bound; true when the put-backs now stop. Each confirmed
-- sighting of the box off the target is one move; a put-back that does not land counts once,
-- through the sighting that follows it (8.2), never a second time at its answer.
function S:_fight_move(target)
	local now, f = self.now(), self.fight
	if f.at and now - f.at <= self.c.FIGHT_WINDOW_MS then
		f.count = f.count + 1
	else
		f.count = 1
	end
	f.at = now
	if f.count >= self.c.FIGHT_MAX and not f.held then
		f.held, f.input = true, target
		local names = self:_names()
		local text = string.format("Something keeps moving %s off %s (%d times in a minute): the driver stopped "
			.. "switching it back until Control4 next selects a source", names.box, hdmi(target), f.count)
		self:_say(text, text, true)
	end
	return f.held
end

function S:_put_back(m, target, now)
	local from = m.input
	local plan = self:_plan()
	local fix = { out = true, input = target, from = from, at = now, until_ms = now + self.c.RESEAT_WAIT_MS }
	self.fix = fix
	self:_arm("fix_window", self.c.RESEAT_WAIT_MS, function(s)
		if s.fix == fix then
			s.fix = nil
		end
	end)
	if seat.SEAT_AT_REST and seat.REMEDY == "cure" and self:_wiring() == "second_output" and not self:_in_session()
		and self:_risk(target, m) then
		self.sr4_want = target -- Ready waits for SR4's close (5.5)
	end
	local names = self:_names()
	local line = string.format("The box was moved to %s outside Control4; put it back on %s", hdmi(from),
		hdmi(target))
	if names.source then
		line = line .. ", where Control4 routes " .. names.source
	end
	local function landed(s, ok, why)
		if s.fix ~= fix then
			return
		end
		s.fix = nil
		s:_cancel("fix_window")
		if ok then
			s.fixes = s.fixes + 1
			s:_say(fix.resumed and (string.format("The box was moved to %s outside Control4; put it back on %s and "
				.. "started syncing again", hdmi(from), hdmi(target))) or line)
			return
		end
		s.log.info("seat: the put-back to %s did not land (%s)", hdmi(target), tostring(why))
		if why == "refused" then
			s.refused = { n = target, model = s.prev and s.prev.model }
			local n2 = s:_names()
			s:_say(string.format("%s refuses %s: connect the receiver's second output to an input it has in Composer",
				ucfirst(n2.box), hdmi(target)), nil, true)
		end
		-- Not counted here: the box still off the target is the next sighting's move (8.2).
	end
	if plan == "sync" and m.syncing ~= true then
		-- The move ended the sync: the route's own start names the target and arms the guard. It is
		-- the seat's own, not Control4's start or selection: the fight count it would clear in
		-- start_plan and selected stands (AR8, 8.2).
		fix.resumed = true
		fix.landed = landed
		self.own_resume = true
		local ok, why = self:_dep("resume", function(okk, w)
			self:_run(landed, okk ~= false, w)
		end)
		self.own_resume = nil
		if ok == false then
			self:_run(landed, false, why)
		end
		return
	end
	local ok = self:_send({ hdmiSource = "input" .. target }, { kind = "input_fix" }, function(s, _, okk, _, why)
		landed(s, okk, why)
		if okk and plan == "sync" and s.prev and s.prev.syncing == true then
			if type(s.deps.adopt) == "function" then
				s:_dep("adopt", "input_fix")
			else
				s:_emit("adopt", "input_fix")
			end
		end
	end)
	if not ok then
		landed(self, false, "not sent")
	end
end

-- The plan stop (8.4) ------------------------------------------------------------------------------

function S:_link_read(m)
	local l = self.plink
	if not l then
		return
	end
	if m.input ~= l.input or input_status(m, l.input) == "unplugged" or input_status(m, l.input) == "plugged" then
		l.left = true
	end
	if l.reported and m.syncing ~= true then
		l.reported = nil -- the left-running sync ended
	end
end

function S:_stop_read(m, now)
	if self.job or self.fix then
		self.ps_seen = nil
		return
	end
	if m.syncing ~= true then
		self.ps_seen = nil
		return
	end
	if self.base and self.base.sync then
		return -- a sync running at the baseline: reported only (N7)
	end
	local plan = self:_plan()
	if (plan ~= "off" and plan ~= "no_sync") or self:_last_word() == "start" then
		self.ps_seen = nil
		return
	end
	if self.ps_out then
		return
	end
	local l = self.plink
	if l and not l.left and l.input == m.input then
		if not l.reported then
			l.reported = true
			local names = self:_names()
			local why = plan == "off" and (names.room .. " is off")
				or ((names.source or "the source") .. " is set to Do not sync")
			local text = string.format("%s was started again outside Control4 while %s; left running",
				ucfirst(names.box), why)
			l.attention = text
			self:_say(text, text)
		end
		return
	end
	local seen = self.ps_seen
	if not seen then
		self.ps_seen = { at = now, input = m.input }
		self:_confirm_read()
		return
	end
	if now - seen.at < self.c.PLAN_STOP_CONFIRM_MS then
		return
	end
	if self:_takeover() then
		return -- 7.5: nothing of the driver's while a take-over asks or waits; the next read acts
	end
	self.ps_seen = nil
	local names = self:_names()
	local why = plan == "off" and (names.room .. " is off")
		or ((names.source or "the source") .. " is set to Do not sync")
	local text = string.format("Stopped a sync Control4 did not ask for (%s; it started by itself on %s)", why,
		hdmi(m.input))
	local input = m.input
	self.ps_out = { at = now, input = input }
	local link = { input = input, left = false, at = now }
	local ok = self:_send({ syncActive = false }, { kind = "plan_stop" }, function(s, _, okk, _, w)
		s.ps_out = nil
		if okk then
			s:_say(text)
			return
		end
		s.log.info("seat: the plan stop did not land (%s)", tostring(w))
		if s.plink ~= link then
			return
		end
		if w == "superseded" or w == "cancelled" then
			s.plink = nil -- a Control4 write took its place, or the queue was cleared: no stop was ours
			return
		end
		-- Not stopped (not landed, refused, not sent, busy): once per link all the same, so a box or
		-- client that keeps the sync on meets one stop, not a loop (AR8); said once, left running.
		link.failed = tostring(w)
		local said = string.format("Could not stop a sync Control4 did not ask for (%s; the box did not take the "
			.. "stop on %s): left running", why, hdmi(input))
		link.reported, link.attention = true, said
		s:_say(said, said, true)
	end)
	if ok then
		self.plink = link
	else
		self.ps_out = nil
	end
end

-- SR4 (5.3, behind seat.SEAT_AT_REST) ---------------------------------------------------------------

function S:_sr4_read(m, awake)
	if not seat.SEAT_AT_REST or seat.REMEDY ~= "cure" or self.job or self.fix then
		return
	end
	if self:_wiring() ~= "second_output" or self:_in_session() or self:_plan() == "unknown" then
		self.sr4_want = nil
		return
	end
	local target = self:_target()
	if awake ~= true or not target or m.input ~= target or m.syncing == true then
		return
	end
	if self.sr4_wake == self.wake_gen or not self:_risk(target, m) then
		self.sr4_want = nil
		return
	end
	local gs = self:_guard()
	if gs ~= nil and gs ~= "IDLE" then
		return
	end
	self.sr4_wake = self.wake_gen
	self.sr4_want = target
	self:_begin("sr4", target)
end

-- A music sync on an input at risk: no verdict exists (6.1 clause 1), so it is offered (7.2).
function S:_music_read(m)
	if m.syncing == true and m.mode == "music" and m.input and self:_risk(m.input, m) then
		self.music = { input = m.input, woke_on = self.since and self.since.woke_on }
	else
		self.music = nil
	end
end

-- observe -----------------------------------------------------------------------------------------

function S:observe(model)
	return self:_run(self._observe, model)
end

function S:_observe(m)
	if type(m) ~= "table" then
		return
	end
	local now = self.now()
	self:_load()
	local awake = awake_of(m)
	if self.act:see(action_of(m), now) then
		self.log.debug("seat: device action \"%s\" is not one the driver knows; it read the same for %d s: no longer "
			.. "a gate", tostring(self.act:value()), math.floor(self.c.FIRMWARE_SETTLE_MS / 1000))
	end
	self:_hurry("confirm", false)
	local baseline = self.baseline_left > 0
	if baseline then
		self.baseline_left = self.baseline_left - 1
		local target = self:_target()
		self.base = self.base or {}
		self.base.target = target
		if m.input and awake == true then
			self.base.input = m.input
		end
		if m.syncing == true then
			self.base.sync = true
		end
	elseif self.base then
		if m.syncing ~= true then
			self.base.sync = nil
		end
		local target = self:_target()
		if self.base.input and (m.input ~= self.base.input
			or (self.base.target ~= nil and target ~= nil and self.base.target ~= target)) then
			self.base.input = nil -- a move, or Control4's own new target, after the baseline
		end
		if self.base.target == nil then
			self.base.target = target
		end
	end
	if m.syncing == true and not self.was_syncing then
		self.sync_on = m.input
	elseif m.syncing ~= true then
		self.sync_on = nil
	end
	self.was_syncing = m.syncing == true
	self:_track(m, awake)
	if self.plink and self:_last_word() == "start" then
		self.plink = nil -- 8.4: Control4 started the box since: a later sync is a new one, stopped once again
	end
	self:_link_read(m)
	self:_watch_read(m)
	self.prev, self.prev_at = m, now
	if self.job then
		self:_job_read(m, awake)
	end
	local f = self.fix
	if f and f.resumed and type(f.landed) == "function" and m.input == f.input and m.syncing == true then
		f.landed(self, true)
	end
	if not self:_in_window() then
		self:_watch_dark(m, now)
		if not baseline then
			self:_fix_read(m, awake, now)
			self:_stop_read(m, now)
		end
		self:_sr4_read(m, awake)
	end
	self:_music_read(m)
end

function S:_in_window()
	return (self.job and self.job.window) or (self.fix and self.fix.out) or false
end

-- start_plan (5.2, 5.3) -----------------------------------------------------------------------------

function S:start_plan(fields, model, tag, cb)
	local out, after = self:_run(self._start_plan, fields, model, tag, cb)
	if out == nil then
		return fields, nil
	end
	return out, after
end

function S:_start_plan(fields, model, tag, cb)
	if type(fields) ~= "table" then
		return fields, nil
	end
	self:_load()
	local m = type(model) == "table" and model or self.prev
	-- A Control4 start: a new plan, the end of a fight hold (8.2) and of a give-up (7.4); the
	-- put-back's own resume is no Control4 start, and leaves the fight count as it stands.
	if not self.own_resume then
		self.fight = { count = 0, at = nil, held = false }
	end
	self.plink = nil -- 8.4: Control4 started the box: a later sync it did not ask for is stopped once again
	self:_end_episode("start")
	self.run = nil
	local B = input_number(fields.hdmiSource) or (m and m.input)
	if fields.hdmiSource ~= nil then
		self:_selection(B)
	end
	if type(m) ~= "table" or not B then
		return fields, nil
	end
	local out = shallow(fields)
	local awake = awake_of(m)
	if awake == false and m.input == B and out.hdmiSource ~= nil then
		out.hdmiSource = nil -- a selection of the input the box already reads, dropped (5.2, AR2)
	end
	if not starts_sync(fields) then
		return out, nil
	end
	if not self:_risk(B, m) then
		return out, nil
	end
	local mode = SYNC_MODES[fields.mode] and fields.mode or sync_mode_of(m)
	if mode == "music" then
		self.log.info("seat: a music start into %s, at risk (offered only)", hdmi(B))
		return out, nil
	end
	if seat.RECIPE == "SR3" and seat.REMEDY == "cure" and self:_wiring() == "second_output" and not self.job then
		local shrunk = {}
		if awake == false then
			shrunk.hdmiActive = true
		end
		local plan_fields = shallow(fields)
		self.log.info("seat: SR3 on %s: the wake, the input, then the cure carries the start", hdmi(B))
		self:_begin("sr3", B, { plan_fields = plan_fields, plan_tag = tag, plan_cb = cb, risk = true })
		return shrunk, "seat"
	end
	self.log.info("seat: a start into %s, at risk: the cure follows on its verdict (SR0)", hdmi(B))
	return out, "cure"
end

-- A Control4 selection, from the start's hdmiSource, programming or any Control4 input write (8.2):
-- it ends a fight hold, except the put-back's own resume naming the target.
function S:_selection(n)
	if not self.own_resume then
		self.fight = { count = 0, at = nil, held = false }
	end
	self.fix_seen = nil
	if self.base then
		self.base.input = nil
	end
	if self.refused and self.refused.n ~= n then
		self.refused = nil
	end
	self.run = nil
end

function S:selected(n)
	return self:_run(function(s)
		s:_load()
		local input = input_number(n)
		s:_selection(input)
		if seat.SEAT_AT_REST and input and s:_wiring() == "second_output" and not s:_in_session()
			and s:_risk(input, s.prev) then
			s.sr4_want = input
		end
	end)
end

-- The offered click (7.2) ------------------------------------------------------------------------

function S:remedy_now(n, done)
	return self:_run(self._remedy_now, n, done)
end

function S:_remedy_now(n, done)
	self:_load()
	local function refuse(text)
		self.log.info("seat: the click: %s", text)
		if type(done) == "function" then
			pcall(done, false, text)
		end
		return false
	end
	local B = input_number(n) or self:_target() or (self.prev and self.prev.input)
	if not B then
		return refuse("no input known")
	end
	if self.job then
		return refuse("a repair already runs")
	end
	self.fight = { count = 0, at = nil, held = false }
	local m = self.prev or {}
	local ep = self.episode
	if ep then
		ep.tries, ep.gave_up, ep.last_fail_at = 0, nil, nil
	else
		self.episode = { input = B, tries = 0, since = self.now(), sig = self:_plan_sig() }
	end
	local away
	if seat.REMEDY == "reseat" then
		if input_count(m) < 2 or m.model == "HSB3" then
			return refuse("the box has one input")
		end
		local probe = shallow(m)
		probe.input = B
		away = self:_away(probe, true)
		if not away then
			return refuse("no free input to re-seat through")
		end
	end
	self:_begin("click", B, { done = done, away = away })
	return true
end

-- fold (7.4 step 10) --------------------------------------------------------------------------------

function S:fold(fields, tag, cb)
	if self.sending then
		return false -- the module's own write coming back through tko.set
	end
	local folded = self:_run(self._fold, fields, tag, cb)
	return folded == true
end

function S:_fold(fields, tag, cb)
	local j = self.job
	if not j or not j.window or type(fields) ~= "table" then
		return false
	end
	local any, ok = false, true
	for k, v in pairs(fields) do
		any = true
		if not FOLDABLE[k] or (k == "hdmiActive" and v ~= true) or (k == "syncActive" and v ~= true)
			or (k == "mode" and not SYNC_MODES[v]) then
			ok = false
		end
	end
	if any and ok then
		if j.kind == "cure" and not j.t_start then
			j.folds[#j.folds + 1] = { fields = fields, tag = tag, cb = cb }
			self.log.info("seat: folded %s into the cure", fields_text(fields))
			return true
		end
		return false -- the start is out (or a re-seat): it goes to the queue, the remedy goes on
	end
	self:_abort(j, fields)
	return false
end

-- 7.4 step 10's aborts: a Control4 write that cannot be folded, or Control4's plan changed (Room
-- Off, a source that leaves the box, a Follow Room change).
function S:_abort(j, fields, why)
	j.abort = j.abort or why or ("a Control4 write: " .. fields_text(fields or {}))
	if j.kind == "reseat" then
		if fields and fields.hdmiSource ~= nil then
			j.no_back = true
		end
		return
	end
	if j.phase == "sleep" and not j.t_asleep then
		if self:_dep("cancel", "cure") == true then
			-- The sleep never went out: nothing more is sent.
			return self:_end_job("aborted", j.abort)
		end
	end
	if j.phase == "sleep" or j.phase == "asleep" then
		-- The sleep is out: its write ends here, so the queue neither sends it again nor merges it
		-- with the Control4 write (AR1: the cure's power save goes alone; a Room Off merged with it
		-- would sleep the box with the stop, an input with it select while asleep, AF17).
		self:_dep("drop", "cure")
		if self:_r5_hold(j) then
			return -- R5 (display wirings): no wake; the try ends "held" at its step (7.4 step 10)
		end
		-- The wake goes first, alone, in every wiring; the Control4 write waits for the first read
		-- after its answer (the queue's alone, AR2), so it never reaches the sleeping box first.
		return self:_wake("abort")
	end
	if j.phase == "start" then
		return self:_end_job("aborted", j.abort)
	end
end

-- window and view (7.5, 7.6) ------------------------------------------------------------------------

function S:window()
	local ok, w = pcall(function()
		local j = self.job
		if j and j.window then
			return { kind = j.kind, input = j.input, away = j.away, back = j.t_back ~= nil, until_ms = j.until_ms,
				since = j.t_sleep or j.t_away }
		end
		local f = self.fix
		if f and f.out then
			return { kind = "input_fix", input = f.input, until_ms = f.until_ms, since = f.at }
		end
		return nil
	end)
	return ok and w or nil
end

function S:_view_sig()
	local j = self.job
	if j and j.window then
		return j.kind .. ":" .. tostring(j.input)
	end
	return ""
end

function S:view(model)
	if type(model) ~= "table" then
		return model
	end
	local ok, out = pcall(function()
		local j = self.job
		if not j or not j.window then
			return model
		end
		local v = shallow(model)
		v.input = j.input
		if j.kind == "cure" then
			local pre = j.pre or {}
			v.power, v.awake = "on", true
			if pre.syncing then
				v.syncing, v.mode = true, pre.mode or "video"
			else
				v.syncing, v.mode = false, "passthrough"
			end
		end
		return v
	end)
	return ok and out or model
end

-- status ------------------------------------------------------------------------------------------

function S:_note()
	local T = seat.TEXT
	local j = self.job
	if j and (j.how == "verdict" or (j.how == "click" and j.phase ~= "pending")) then
		return string.format(j.kind == "reseat" and T.reseating or T.curing, hdmi(j.input))
	end
	local r = self.run
	if r and r.verdict then
		if r.kind == "dark" then
			local ep = self.episode
			if ep and ep.gave_up then
				return string.format(seat.REMEDY == "reseat" and T.gave_up_reseat or T.gave_up, hdmi(r.input),
					times(ep.tries))
			end
			return string.format(T.dark, hdmi(r.input))
		elseif r.kind == "unplugged" then
			return string.format(T.unplugged, hdmi(r.input))
		end
		return T.tv_off
	end
	if self.music then
		return self:_music_text()
	end
	if self.hint then
		return string.format(T.hint, hdmi(self.hint))
	end
	return nil
end

function S:_music_text()
	local mu = self.music
	local offer = string.format(seat.REMEDY == "reseat" and seat.TEXT.offer_reseat or seat.TEXT.offer_cure,
		hdmi(mu.input))
	return string.format(seat.TEXT.music, hdmi(mu.input), hdmi(mu.woke_on or "?"), offer)
end

function S:_attention()
	if self.rec and self.rec.cure_watch and DISPLAY[self:_wiring()] and seat.REMEDY == "cure" then
		local n = (self.run and self.run.input) or (self.prev and self.prev.input) or (self:_target())
		return self:_watch_attention(n)
	end
	if self.fight.held then
		return string.format("Something keeps moving %s off %s (%d times in a minute): the driver stopped switching "
			.. "it back until Control4 next selects a source", self:_names().box, hdmi(self.fight.input),
			self.fight.count)
	end
	if self.refused then
		return string.format("%s refuses %s: connect the receiver's second output to an input it has in Composer",
			ucfirst(self:_names().box), hdmi(self.refused.n))
	end
	local ep = self.episode
	if ep and ep.gave_up and self.run and self.run.verdict and self.run.kind == "dark" then
		return self:_give_up_attention(ep)
	end
	if self.music then
		return self:_music_text()
	end
	if self.plink and self.plink.reported then
		return self.plink.attention
	end
	return nil
end

function S:_offers()
	local out = {}
	local n
	local r = self.run
	if not self.job then
		if r and r.verdict and r.kind == "dark" then
			local ep = self.episode
			local auto = ep and not ep.gave_up and not ep.offered
			if not auto then
				n = r.input
			end
		elseif self.music then
			n = self.music.input
		end
	end
	if n then
		out[#out + 1] = { id = "remedy", input = n,
			label = string.format(seat.REMEDY == "reseat" and seat.TEXT.offer_reseat or seat.TEXT.offer_cure, hdmi(n)) }
	end
	if self.rec and self.rec.cure_watch then
		out[#out + 1] = { id = "cure_watch", label = seat.TEXT.offer_watch }
	end
	return out
end

function S:_status()
	local j = self.job
	local r = self.run
	local dark = r ~= nil and r.verdict ~= nil and r.kind == "dark"
	local m = self.prev
	local ep = self.episode
	return {
		dark = dark,
		dark_since = dark and r.since or nil,
		remedy = seat.REMEDY,
		curing = j ~= nil and j.kind == "cure" and j.phase ~= "pending",
		reseating = j ~= nil and j.kind == "reseat" and j.phase ~= "pending",
		tries = ep and ep.tries or 0,
		at_risk = m ~= nil and m.input ~= nil and self:_risk(m.input, m) or false,
		note = self:_note(),
		attention = self:_attention(),
		offers = self:_offers(),
		fixes = self.fixes,
		fight_held = self.fight.held == true,
		plan_stopped = self.plink and not self.plink.left and not self.plink.failed
			and { input = self.plink.input, at = self.plink.at } or nil,
		cure_watch = self.rec ~= nil and self.rec.cure_watch == true,
		seat_pending = self.sr4_want ~= nil or (j ~= nil and j.how == "sr4"),
		gave_up = ep ~= nil and ep.gave_up == true,
		held = self.held,
	}
end

function S:status()
	local ok, st = pcall(function()
		if self.rec_id ~= self:_box_id() or not self.rec then
			self:_load()
		end
		return self:_status()
	end)
	if ok then
		return st
	end
	self.log.warn("seat: status failed: %s", tostring(st))
	return { dark = false, remedy = seat.REMEDY, curing = false, reseating = false, tries = 0, at_risk = false,
		offers = {}, fixes = 0, fight_held = false, cure_watch = false, seat_pending = false }
end

function S:_status_sig()
	if not self.rec then
		return ""
	end
	local st = self:_status()
	local labels = {}
	for _, o in ipairs(st.offers) do
		labels[#labels + 1] = o.label
	end
	return table.concat({ tostring(st.dark), tostring(st.curing), tostring(st.reseating), tostring(st.tries),
		st.note or "", st.attention or "", table.concat(labels, ";"), tostring(st.fight_held),
		tostring(st.cure_watch), tostring(st.seat_pending), tostring(st.held) }, "|")
end

-- The cure watch's Sync Box Settings choice (7.2).
function S:clear_cure_watch()
	return self:_run(function(s)
		s:_load()
		if s.rec.cure_watch then
			s.rec.cure_watch = false
			s:_say("Repairing a sync with no picture by itself again")
		end
	end)
end

function S:reset(why)
	return self:_run(function(s)
		s:_cancel_all()
		s.hurry_want = {}
		local since = why ~= "wiring" and s.since or nil
		s:_clear()
		s.since = since
		if why == "wiring" and s.rec then
			s.rec.known, s.rec.slept_on, s.rec.awake_on, s.rec.cure_watch = false, nil, nil, false
		end
		s.log.info("seat: reset (%s)", tostring(why))
	end)
end

return seat
