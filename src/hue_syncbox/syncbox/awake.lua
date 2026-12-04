-- Keep-awake (#602, part of #514): the Hue Play HDMI Sync Box rests awake in
-- every wiring, and a box that sleeps anyway is woken. The contract is
-- docs/syncbox-awake-design.md; section 4 is the one this file builds against
-- (the numbers below are its sections, AR1 to AR12 its rules of 2.5, R5 its
-- reading of 2.2, AC the cases of section 11). Pure Lua 5.1 with injected
-- dependencies: no C4 call but the two defaults of `now` and `after`
-- (C4:GetTime and C4:SetTimer, SDK docs-driverworks-api 34_timer/_2-GetTime.md
-- and _1-SetTimer.md), no module state, and nothing written but the wake.
--
--   local a = awake.new{ now, after, log, persist_get, persist_set, box_id, send,
--                        pending, takeover, wiring, room, seat, soon, notify,
--                        name, constants }
--   a:observe(model)   every good read, after the guard and the seat
--   a:failed()         a read that brought no state (the poller's on_failed): a
--                      silence is counted from these only, never from the gap
--                      between two good reads (4.4 `contact`)
--   a:started(origin)  any Control4 start-type intent (Watch, a sync start, Wake,
--                      Get Ready, the offered click; 4.6): resets the back-off,
--                      ends the holds of R5 (the sink-watch latch itself stays),
--                      and wakes a box the last read showed asleep at once,
--                      through gates 4 to 6
--   a:room_off()       Control4's Room Off: the cec_usb window, a cure it
--                      interrupts (R5), switched power (4.6)
--   a:status() -> { state, class, reason, attention, offer, wakes_hour, last,
--                   next_ms, text }
--                      state "awake" | "waking" | "held" | "gated" | "backed_off" |
--                      "unknown" (no "ordered", "yielded" or "gave_up": AQ2);
--                      class idle | cec_usb | contact | outside | cure (cure never
--                      counted in wakes_hour); reason the hold or gate; offer the
--                      Sync Box Settings choice while the sink watch is latched;
--                      last { at, class, landed, why }; next_ms the time left of a
--                      settle, a back-off or a firmware settle; text the Status
--                      words of 4.10, or nil
--   a:reset(why)       "sink_latch" (or "sink_watch"): the Sync Box Settings
--                      choice "Wake the box while the room is off again" clears
--                      the latch only. "wiring" (AC20): everything, the latch
--                      included. "forget", "box", "new_box": everything and the
--                      persisted record. Anything else ("refused", "offline"):
--                      everything in memory, the latch kept. After any of them
--                      but the first, the next good read is a contact (4.7)
--   awake.of(model) -> true | false | nil   4.1's model.awake (from state.lua
--                      when it has it, else by the same rule)
--
-- Dependencies (all optional but `send`, each called under pcall):
--   now() -> ms; after(ms, fn) -> a handle with :Cancel() (or a function);
--   log; persist_get(key), persist_set(key, value) (C4:PersistGetValue and
--   PersistSetValue: a table is kept with the device [verified: API
--   26.5_persistence/_3-PersistGetValue.md, _4-PersistSetValue.md]); box_id() ->
--   the paired box's id (records are keyed by it; nil: not paired, nothing is
--   written); send(fields, tag, cb, opts) -> true | false, why: the wake through
--   tko.set, tag { kind = "keep_awake", class, origin }, opts { alone = true }
--   (the queue's alone write, AR2, 16.2), cb(tag, ok, model, why, detail) as the
--   queue's; pending() -> true while a Control4 write waits in the queue;
--   takeover() -> true while a take-over asks or waits; wiring() -> "in_line" |
--   "behind_receiver" | "second_output" (anything else counts as in line: the
--   display wirings' holds apply); room() -> "off" | "on" | "bypass" |
--   "unknown"; seat: the seat module (seat:window(), kind "cure": keep-awake
--   stays out of a cure, 4.3, 7.6); soon(why) -> poller:soon (the confirming
--   reads of 4.4 and 4.7, and the read at a cure window's end); notify(what,
--   ...): "say", text, attention (a Last Action line, and the Attention text
--   when it raises one) | "status" (the Status row changed); name() -> the
--   device's name for the Attention texts (default "The sync box");
--   constants: overrides of awake.C, for specs.
--
-- What it does, in short (4.3 to 4.7):
--   * At the first read that shows the box asleep (model.awake false, never
--     nil: AR3) it classifies the sleep (4.4): cure (inside the seat's cure
--     window, or one seen since the last awake read), contact (the driver's
--     start, or the first good read after two or more failed reads spanning
--     SILENCE_MS), idle, cec_usb, else outside. Every class is woken (AQ2).
--   * cure: nothing inside the window; a box still asleep at the first read
--     after it is woken at once, outside the budget and the back-off, through
--     gates 4 to 6 and R5's holds (a Room Off inside the window holds it in the
--     display wirings as a cec_usb sleep). idle: at once. cec_usb: at once on a
--     second output; held until the next start-type intent in the display
--     wirings (R5). contact: after two good reads at least CONTACT_GAP_MS apart
--     that both show it asleep (the second asked for through soon). outside:
--     after OUTSIDE_SETTLE_MS and two asleep reads (the second asked through
--     soon), every time.
--   * The gates (4.5), at the moment of the write: paired and the read's box
--     the paired one; no firmware action (device.action absent or "none"; a
--     value of none of the three known firmware actions holds only
--     FIRMWARE_SETTLE_MS from its first read, then counts as idle while the
--     same value reads, said once on Attention: 4.5 amended 2026-12-04,
--     syncbox/state.lua's action_gate) and
--     no firmware or build change in the last FIRMWARE_SETTLE_MS; neither
--     overheating nor undervolt; no hold of R5 (the sink watch, the bypass
--     hold, a cec_usb or cure Room Off hold) and the back-off's clock run out;
--     no Control4 write waiting and no take-over. A gate delays a wake, never
--     cancels it: the wake goes at the first read after the gate opens.
--   * The wake is { hdmiActive = true } alone (AR2), tag kind keep_awake; one
--     at a time. A Control4 write set before it goes out cancels it (tko.set,
--     4.3): a callback "cancelled" or "superseded" un-counts it.
--   * Bounds (4.6): BUDGET wakes in a rolling BUDGET_WINDOW_MS (a wake that
--     did not land included, the cure's not), then at most one per BACKOFF_MS
--     until the hour holds fewer; never a stop. Attention names the likeliest
--     class. A start-type intent wakes through it and resets it.
--   * Sink watch (display wirings only): after a wake of ours while Control4
--     does not watch through the box (room() not "on"), with the output not
--     linked at the last awake read before the sleep, a read within
--     SINK_WATCH_MS that shows the output linked latches the watch, persisted
--     per box id: wakes are then held while room() is not "on", until the
--     Sync Box Settings choice clears it (a:reset("sink_latch")).
--   * Switched power (4.6): reads that fail from the first read after Room
--     Off's landing until after Room On, twice, raise one Attention.
--   * Last Action: one line per landed wake, coalesced per class over
--     COALESCE_MS into one "N times in the last hour" line (4.10).
--
-- Placeholders only in specs and examples (CLAUDE.md, Licensing).

local boxstate = require("syncbox.state") -- the model's gate-5 clock (state.action_gate)

local awake = {}

-- The constants of 16.2, one table, each overridable through awake.new for specs.
awake.C = {
	SILENCE_MS = 20000,           -- failed reads spanning this long make the next good read a contact
	CONTACT_GAP_MS = 10000,       -- the two contact reads at least this far apart
	FIRMWARE_SETTLE_MS = 120000,  -- after a firmware or build change, no wake
	OUTSIDE_SETTLE_MS = 10000,    -- an outside sleep: this long and two asleep reads
	CEC_WINDOW_MS = 60000,        -- a sleep this soon after Room Off or the output unlinking: cec_usb
	BUDGET = 6,                   -- wakes ...
	BUDGET_WINDOW_MS = 3600000,   -- ... in this rolling time, then the back-off
	BACKOFF_MS = 600000,          -- the back-off: one wake per this
	SINK_WATCH_MS = 30000,        -- a read this soon after a wake that shows the output linked latches
	COALESCE_MS = 3600000,        -- one Last Action line per class per this
}

awake.KEY = "syncbox_awake"     -- the persisted record: { v, box_id, sink }
awake.TAG_KIND = "keep_awake"

-- A wake whose callback never came is forgotten after this (the queue's own
-- bound is its four tries and its 20 s guard, syncbox/queue.lua).
local WAKE_OUT_MAX_MS = 60000
-- A cure window that names no end is taken to end this long after it was first seen
-- (seat.C.CURE_WINDOW_MS, 7.4 step 8).
local CURE_WINDOW_FALLBACK_MS = 20000

awake.TEXT = {
	woke = "Woke the sync box from power save (%s)",
	woke_repeated = "Woke the sync box from power save %d times in the last hour (%s)",
	-- The parenthesis of one wake (4.10), by the sleep's cause.
	cause = {
		idle = "its idle power save was on again; turned it off",
		cec = "its CEC power save was on again; turned it off",
		usb = "its USB power save was on again; turned it off",
		cec_usb = "its CEC and USB power save were on again; turned them off",
		start = "it slept while the controller restarted",
		silence = "it answered again after a restart",
		outside = "it was turned off outside Control4",
		cure = "it stayed asleep after the picture repair",
	},
	-- The parenthesis of the repeated line and of the back-off's Attention, by class.
	class = {
		idle = "its idle power save keeps coming back on",
		cec_usb = "its CEC or USB power save keeps coming back on",
		contact = "it slept through restarts",
		outside = "turned off outside Control4",
		cure = "it stayed asleep after the picture repair",
	},
	status = {
		waking = "Waking the box from power save",
		held_tv = "Power save (waking it could turn the TV on); wakes at the next start",
		held_bypass = "Power save (the room watches a source that skips the box); wakes at Room Off or a start"
			.. " through the box",
		firmware = "Power save (firmware update)",
		overheating = "Power save (overheating)",
		undervolt = "Power save (undervolt)",
		backed_off = "Power save (it keeps going to sleep); next wake in %d min",
	},
	backoff = "%s keeps going to power save (%d times in the last hour; %s): the driver wakes it every %d minutes",
	sink = "Waking the sync box seems to turn on the TV or receiver; the driver no longer wakes it while the room"
		.. " is off",
	registrations = "Another controller or app controls this box",
	-- 4.5 gate 5, amended 2026-12-04: a device action the driver does not know, after its settle.
	action = "%s has reported the device action \"%s\" for %d minutes; the driver does not know it and no longer"
		.. " waits for it",
	power = "%s loses power with the room: give it constant power",
	offer_sink = "Wake the box while the room is off again",
}

local AWAKE_MODES = { passthrough = true, video = true, game = true, music = true }
local DISPLAY_HOLDS = { sink_watch = "held_tv", cec_usb = "held_tv", cure_room_off = "held_tv",
	bypass = "held_bypass" }
local GATE_TEXT = { firmware = "firmware", overheating = "overheating", undervolt = "undervolt",
	pending = "waking", takeover = "waking" }
local CLASSES = { "outside", "idle", "cec_usb", "contact", "cure" }

-- 4.1: true with hdmiActive true and an awake mode; false with mode powersave
-- and hdmiActive false or absent; nil for anything else. state.lua's
-- model.awake when the model has it (agent D's), else the same rule from
-- power and mode, so this file works with either.
function awake.of(model)
	if type(model) ~= "table" then
		return nil
	end
	if model.awake == true or model.awake == false then
		return model.awake
	end
	if model.power == "on" and AWAKE_MODES[model.mode] then
		return true
	end
	if model.mode == "powersave" and (model.power == "powersave" or model.power == nil) then
		return false
	end
	return nil
end

local function copy(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = type(v) == "table" and copy(v) or v
	end
	return out
end

local function prune(list, now, span)
	local keep = {}
	for _, e in ipairs(list) do
		if now - e.at < span then
			keep[#keep + 1] = e
		end
	end
	return keep
end

local function output_status(model)
	return type(model.output) == "table" and model.output.status or nil
end

-- Any port linked, or the box syncing: the idle timer's "activity" (4.4 `idle`).
local function active(model)
	if model.syncing == true or output_status(model) == "linked" then
		return true
	end
	for _, i in ipairs(type(model.inputs) == "table" and model.inputs or {}) do
		if type(i) == "table" and i.status == "linked" then
			return true
		end
	end
	return false
end

-- A window of `span` from `at` overlaps the sleep's span [from, now] (4.4).
local function overlaps(at, span, from, now)
	if at == nil or at > now then
		return false
	end
	return at + span >= (from or at)
end

-- Keep-awake ----------------------------------------------------------------------------------

local A = {}
A.__index = A

function awake.new(deps)
	deps = deps or {}
	if type(deps.send) ~= "function" then
		error("awake.new: a send function is required", 2)
	end
	local a = setmetatable({}, A)
	a.deps = deps
	a.log = deps.log or require("common.log")
	a.now = deps.now or function()
		if C4 ~= nil and type(C4.GetTime) == "function" then
			return C4:GetTime()
		end
		return os.time() * 1000
	end
	a.after = deps.after or function(ms, fn)
		return C4:SetTimer(ms, function() fn() end)
	end
	a.c = copy(awake.C)
	for k, v in pairs(type(deps.constants) == "table" and deps.constants or {}) do
		if type(v) == type(a.c[k]) then
			a.c[k] = v
		end
	end
	a.timers, a.timer_gen, a.gen = {}, {}, 0
	a.outbox, a.depth = {}, 0
	a.coalesce = {}
	a.record_id = nil
	a.latched = false        -- the sink watch's latch (persisted per box id)
	a.pw_count = 0           -- switched power: episodes seen (4.6)
	a.pw_attention = nil
	a:_clear()
	a.contact_due = "start"  -- the first good read is the driver's start (4.7)
	a.status_sig = nil
	return a
end

-- Everything a reset clears but the latch, the persisted record and the switched-power count.
function A:_clear()
	for name in pairs(self.timers) do
		if name:sub(1, 9) ~= "coalesce:" then
			self:_cancel(name)
		end
	end
	self.model = nil
	self.ep = nil              -- the sleep episode: { class, cause, first_at, from, reads, held_start, ... }
	self.out = nil             -- the wake in flight
	self.force = nil           -- a start-type intent not yet served { origin, at }
	self.wakes = {}            -- the counted wakes of the rolling hour { at, class }
	self.backoff = nil         -- { since, class } while the back-off holds
	self.last_wake = nil
	self.contact = nil         -- the contact under way { reason, at }
	self.fails, self.fail_first_at = 0, nil
	self.last_awake_at = nil   -- the last read that showed the box awake
	self.last_awake_out = nil  -- its output status
	self.last_awake_others = nil
	self.last_behavior = nil
	self.last_active_at = nil
	self.prev_out = nil
	self.out_left_at = nil     -- the output left linked
	self.room_off_at = nil
	self.fw_sig, self.fw_changed_at = nil, nil
	-- Gate 5's device action (4.5, amended 2026-12-04): its clock, and the Attention said for it.
	self.act = boxstate.action_gate(self.c.FIRMWARE_SETTLE_MS)
	self.act_said, self.act_attention = nil, nil
	self.cure = nil            -- the cure window as last seen { since, until_ms }
	self.cure_last_at = nil    -- the last read (good or failed) that saw a cure window
	self.cure_room_off = false -- Control4's Room Off came inside a cure window
	self.watch = nil           -- the sink watch under way { out, until_at }
	self.pw = nil              -- switched power under way { phase, at }
	self.registrations = nil   -- the two-registrations Attention
end

-- Dependencies ---------------------------------------------------------------------------------

function A:_now()
	local ok, v = pcall(self.now)
	return ok and tonumber(v) or 0
end

function A:_ask(name, ...)
	local fn = self.deps[name]
	if type(fn) ~= "function" then
		return nil
	end
	local ok, v = pcall(fn, ...)
	if not ok then
		self.log.warn("keep-awake: %s() failed: %s", name, tostring(v))
		return nil
	end
	return v
end

function A:_box_id()
	local id = self:_ask("box_id")
	return type(id) == "string" and id ~= "" and id or nil
end

function A:_wiring()
	local w = self:_ask("wiring")
	if w == "in_line" or w == "behind_receiver" or w == "second_output" then
		return w
	end
	return "in_line"
end

function A:_display()
	return self:_wiring() ~= "second_output"
end

function A:_room()
	local r = self:_ask("room")
	if r == "off" or r == "on" or r == "bypass" then
		return r
	end
	return "unknown"
end

-- The seat module's cure window, or nil (7.6).
function A:_window()
	local s = self.deps.seat
	if type(s) ~= "table" or type(s.window) ~= "function" then
		return nil
	end
	local ok, w = pcall(s.window, s)
	if not ok then
		self.log.warn("keep-awake: seat:window() failed: %s", tostring(w))
		return nil
	end
	if type(w) == "table" and w.kind == "cure" then
		return w
	end
	return nil
end

function A:_name()
	local n = self:_ask("name")
	return type(n) == "string" and n ~= "" and n or "The sync box"
end

function A:_soon(why)
	if type(self.deps.soon) == "function" then
		local ok, err = pcall(self.deps.soon, why)
		if not ok then
			self.log.warn("keep-awake: soon() failed: %s", tostring(err))
		end
	end
end

function A:_emit(what, a, b)
	self.outbox[#self.outbox + 1] = { what, a, b }
end

function A:_say(text, attention)
	self:_emit("say", text, attention)
end

-- Timers ---------------------------------------------------------------------------------------

function A:_cancel(name)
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

-- `fn(self)` after `ms`, as an entry point (pcall, the notifications after it).
function A:_arm(name, ms, fn)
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
		self.log.warn("keep-awake: no timer for %s: %s", name, tostring(handle))
	end
end

-- Entry points ---------------------------------------------------------------------------------

-- `fn(self, ...)` under pcall; then the notifications collected on the way, in
-- order, and "status" last when the Status words changed.
function A:_run(fn, ...)
	self.depth = self.depth + 1
	local ok, err = pcall(fn, self, ...)
	self.depth = self.depth - 1
	if not ok then
		self.log.error("keep-awake failed: %s", tostring(err))
	end
	if self.depth > 0 then
		return
	end
	local sig = self:_status_sig()
	if sig ~= self.status_sig then
		self.status_sig = sig
		self:_emit("status")
	end
	local box = self.outbox
	self.outbox = {}
	if type(self.deps.notify) ~= "function" then
		return
	end
	for _, n in ipairs(box) do
		local fine, why = pcall(self.deps.notify, n[1], n[2], n[3])
		if not fine then
			self.log.warn("keep-awake: notify(%s) failed: %s", tostring(n[1]), tostring(why))
		end
	end
end

function A:observe(model)
	self:_run(self._observe, model)
end

function A:failed()
	self:_run(self._failed)
end

function A:started(origin)
	self:_run(self._started, origin)
end

function A:room_off()
	self:_run(self._room_off)
end

function A:reset(why)
	self:_run(self._reset, why)
end

-- The persisted record (the sink latch) -------------------------------------------------------

-- The record of the paired box, loaded when its id is first known or changes; a
-- record of another box id is never applied (AC16, AC29).
function A:_load_record()
	local id = self:_box_id()
	if id == self.record_id then
		return
	end
	local was = self.record_id
	self.record_id = id
	self.latched = false
	if was ~= nil then
		-- Another box (B7, B8): nothing of the old one carries over.
		self.log.info("keep-awake: a new box; its records start afresh")
		self:_clear()
		self.contact_due = "start"
	end
	if not id then
		return
	end
	local ok, rec = pcall(function()
		return type(self.deps.persist_get) == "function" and self.deps.persist_get(awake.KEY) or nil
	end)
	if ok and type(rec) == "table" and rec.box_id == id and rec.sink == true then
		self.latched = true
		self.log.info("keep-awake: the sink watch is latched for this box (a wake seemed to turn the TV on)")
	end
end

function A:_save_record()
	local id = self.record_id
	if not id or type(self.deps.persist_set) ~= "function" then
		return
	end
	local ok, err = pcall(self.deps.persist_set, awake.KEY, { v = 1, box_id = id, sink = self.latched == true })
	if not ok then
		self.log.warn("keep-awake: the record could not be kept: %s", tostring(err))
	end
end

-- A read ----------------------------------------------------------------------------------------

function A:_observe(model)
	if type(model) ~= "table" then
		return
	end
	local now = self:_now()
	self:_load_record()
	-- A silence: two or more failed reads in a row spanning SILENCE_MS (4.4 `contact`).
	local silent = self.fails >= 2 and self.fail_first_at ~= nil and now - self.fail_first_at >= self.c.SILENCE_MS
	self.fails, self.fail_first_at = 0, nil
	local contact_read = false
	if self.contact_due or silent then
		self.contact = { reason = self.contact_due or "silence", at = now }
		self.contact_due = nil
		contact_read = true
		-- The confirming read CONTACT_GAP_MS later (4.7, 4.8): the wait is 10 s, not a cadence;
		-- the settings write (4.9) and the seat's baseline ride the same two reads.
		self:_arm("contact", self.c.CONTACT_GAP_MS, function(s) s:_soon("contact") end)
		self.log.debug("keep-awake: contact (%s)", self.contact.reason)
	end
	self:_firmware(model, now)
	self:_action(model, now)
	local win = self:_window()
	self:_track_cure(win, now)
	self:_power_read()
	if self.out and now - self.out.at > WAKE_OUT_MAX_MS then
		self.log.info("keep-awake: no answer for the wake; it counts as not landed")
		self.last_wake = { at = self.out.at, class = self.out.class, landed = false, why = "no answer" }
		self.out = nil
	end
	if not win then
		-- The box's output leaving linked (the cec_usb window, 4.4), the change seen at
		-- this read even when it is also the read that shows the sleep.
		local out = output_status(model)
		if self.prev_out == "linked" and out ~= nil and out ~= "linked" then
			self.out_left_at = now
		end
		self.prev_out = out
	end
	local aw = awake.of(model)
	if aw == true then
		self:_awake_read(model, now, win)
	elseif aw == false then
		self:_asleep_read(model, now, win, contact_read)
	else
		-- AR3: an unknown or contradictory state writes nothing; the episode stays as it was.
		self.log.debug("keep-awake: the box's power is unknown (%s, %s): nothing written", tostring(model.mode),
			tostring(model.power))
	end
	self:_watch_read(model, now)
	if type(model.behavior) == "table" then
		self.last_behavior = model.behavior
	end
	self.model = model
end

-- A firmware or build change seen (gate 5: FIRMWARE_SETTLE_MS from here).
function A:_firmware(model, now)
	if model.firmware == nil and model.build == nil then
		return
	end
	local sig = tostring(model.firmware) .. "|" .. tostring(model.build)
	if self.fw_sig ~= nil and sig ~= self.fw_sig then
		self.fw_changed_at = now
		self.log.info("keep-awake: the box's firmware or build changed; no wake for %d s",
			math.floor(self.c.FIRMWARE_SETTLE_MS / 1000))
	end
	self.fw_sig = sig
end

-- Gate 5's device action (4.5, amended 2026-12-04): absent or "none" is idle, the known
-- firmware actions hold the wake while they read (AF15 [verified: house #602 AM1]; R1 §2.5), and
-- any other value holds it FIRMWARE_SETTLE_MS from its first read, then counts as idle while the
-- same value reads, said once on Attention (and in the log at debug) so a value no document names
-- cannot hold the box asleep for good (AR8).
function A:_action(model, now)
	local lapsed = self.act:see(model.action, now)
	local value = self.act:value()
	if self.act_said ~= nil and self.act_said ~= value then
		self.act_said, self.act_attention = nil, nil
	end
	if lapsed then
		local mins = math.floor(self.c.FIRMWARE_SETTLE_MS / 60000 + 0.5)
		local text = string.format(awake.TEXT.action, self:_name(), tostring(value), mins)
		self.act_said, self.act_attention = value, text
		self.log.debug("keep-awake: device action \"%s\" is not one the driver knows; it read the same for %d s: no"
			.. " longer a gate", tostring(value), math.floor(self.c.FIRMWARE_SETTLE_MS / 1000))
		self:_say(text, text)
	end
end

-- The cure window as this read (or failed read) sees it.
function A:_track_cure(win, now)
	if win then
		if not self.cure then
			self.cure = { since = now }
		end
		self.cure.until_ms = tonumber(win.until_ms)
		self.cure_last_at = now
	elseif self.cure then
		self.cure = nil
	end
end

function A:_awake_read(model, now, win)
	local ep = self.ep
	if ep then
		local ours = self.last_wake and self.last_wake.at >= (ep.first_at or now) and self.last_wake.landed
		self.log.info("keep-awake: the box is awake again%s", ours and "" or
			(ep.class == "cure" and win and " (the cure woke it)" or " (woken by something else)"))
		self.ep = nil
		self:_cancel("settle")
		self:_cancel("cure_close")
	end
	self.force = nil
	self.cure_room_off = false
	if self.backoff then
		self:_backoff_check(now)
	end
	self.last_awake_at = now
	self.last_awake_out = output_status(model)
	self.last_awake_others = model.others_used
	if active(model) and not win then
		self.last_active_at = now
	end
end

function A:_asleep_read(model, now, win, contact_read)
	local ep = self.ep
	if not ep then
		ep = self:_new_episode(model, now, win, contact_read)
		self.ep = ep
	else
		ep.reads = ep.reads + 1
	end
	if win then
		-- 4.3, 7.6: the cure's own sleep; it wakes the box itself. One read at the
		-- window's latest end, so a box still asleep then is woken at once (AC101).
		if ep.class ~= "cure" then
			ep.class, ep.cause = "cure", "cure"
		end
		local cure = self.cure
		if not cure.armed then
			cure.armed = true
			local until_ms = cure.until_ms
			if not until_ms or until_ms <= now then
				until_ms = cure.since + CURE_WINDOW_FALLBACK_MS
			end
			self:_arm("cure_close", math.max(1, until_ms - now + 1), function(s) s:_soon("cure") end)
		end
		return
	end
	if ep.class == "cure" and self.cure_room_off and self:_display() then
		ep.held_start = true
	end
	self:_try_wake(model, now)
end

-- 4.4: the class of a sleep, at the first read that shows it, from what preceded it.
function A:_new_episode(model, now, win, contact_read)
	local from = self.last_awake_at
	local class, cause
	if contact_read then
		class, cause = "contact", self.contact.reason
	elseif win or (self.cure_last_at ~= nil and (from == nil or self.cure_last_at >= from)) then
		class, cause = "cure", "cure"
	else
		class, cause = self:_classify(model, now, from)
	end
	local ep = { class = class, cause = cause, first_at = now, from = from, reads = 1, held_start = false }
	if class == "cec_usb" and self:_display() then
		ep.held_start = true -- R5: the TV has just gone to standby
	end
	self.log.info("keep-awake: the box is in power save (%s)", cause)
	self.registrations = nil
	if class == "outside" then
		self:_arm("settle", self.c.OUTSIDE_SETTLE_MS, function(s) s:_soon("outside") end)
		local before = self.last_awake_others
		if before ~= nil and model.others_used ~= nil and model.others_used ~= before then
			-- Dormant until the model carries other registrations (4.4; AM12).
			self.registrations = awake.TEXT.registrations
			self:_say(awake.TEXT.registrations, awake.TEXT.registrations)
		end
	end
	return ep
end

function A:_classify(model, now, from)
	local b = type(model.behavior) == "table" and model.behavior or self.last_behavior
	b = type(b) == "table" and b or {}
	local mins = tonumber(b.inactive_powersave)
	if mins and mins > 0 then
		local since = self.last_active_at
		if since == nil or now >= since + (mins - 1) * 60000 then
			return "idle", "idle"
		end
	end
	local cec, usb = b.cec_powersave == true, b.usb_powersave == true
	if cec or usb then
		local w = self.c.CEC_WINDOW_MS
		if overlaps(self.room_off_at, w, from, now) or overlaps(self.out_left_at, w, from, now) then
			return "cec_usb", (cec and usb) and "cec_usb" or (cec and "cec" or "usb")
		end
	end
	return "outside", "outside"
end

-- The decision ------------------------------------------------------------------------------------

-- A hold of R5, in the display wirings only (4.4, 4.6), or nil.
function A:_hold()
	if not self:_display() then
		return nil
	end
	local ep = self.ep
	if ep and ep.held_start then
		return ep.class == "cure" and "cure_room_off" or "cec_usb"
	end
	local room = self:_room()
	if room == "bypass" then
		return "bypass"
	end
	if self.latched and room ~= "on" then
		return "sink_watch"
	end
	return nil
end

-- The back-off's time left now, or nil when a wake may go (4.6): once the hour holds
-- BUDGET wakes, and for as long as the back-off lasts, one wake per BACKOFF_MS.
function A:_backoff_left(now)
	self.wakes = prune(self.wakes, now, self.c.BUDGET_WINDOW_MS)
	local last = self.wakes[#self.wakes]
	if not last or (not self.backoff and #self.wakes < self.c.BUDGET) then
		return nil
	end
	local left = last.at + self.c.BACKOFF_MS - now
	return left > 0 and left or nil
end

-- Gates 1 and 3 to 6 of 4.5: nil, or the state ("gated" | "held" | "backed_off"),
-- the reason and the time left where one is known.
function A:_gate(model, now)
	local id = self:_box_id()
	if not id then
		return "gated", "unpaired"
	end
	if model.id ~= nil and model.id ~= id then
		return "gated", "identity"
	end
	local busy, act_left = self.act:busy(model.action, now)
	if busy then
		return "gated", "firmware", act_left
	end
	if self.fw_changed_at and now - self.fw_changed_at < self.c.FIRMWARE_SETTLE_MS then
		return "gated", "firmware", self.fw_changed_at + self.c.FIRMWARE_SETTLE_MS - now
	end
	if model.overheating == true then
		return "gated", "overheating"
	end
	if model.undervolt == true then
		return "gated", "undervolt"
	end
	if not self.force then
		local hold = self:_hold()
		if hold then
			return "held", hold
		end
		if self.ep and self.ep.class ~= "cure" then
			local left = self:_backoff_left(now)
			if left then
				return "backed_off", "backoff", left
			end
		end
	end
	if self:_ask("pending") then
		return "gated", "pending"
	end
	if self:_ask("takeover") then
		return "gated", "takeover"
	end
	return nil
end

-- The class's own read rule (4.4, 4.7): nil when it is met, else the time left.
function A:_settle(now)
	local ep = self.ep
	if self.force then
		return nil -- a start-type intent: at once (4.6)
	end
	local need
	if ep.class == "outside" then
		need = self.c.OUTSIDE_SETTLE_MS
	elseif ep.class == "contact" then
		need = self.c.CONTACT_GAP_MS
	else
		return nil
	end
	local left = ep.first_at + need - now
	if ep.reads >= 2 and left <= 0 then
		return nil
	end
	return math.max(0, left)
end

-- What keep-awake does at this moment: "wake", or the state it reports, why, and
-- the time left where one is known.
function A:_decide(model, now, win)
	if not self.ep then
		return "awake"
	end
	if win then
		return "waking", "cure"
	end
	if self.out then
		return "waking", "out"
	end
	local kind, reason, left = self:_gate(model, now)
	if kind then
		return kind, reason, left
	end
	left = self:_settle(now)
	if left then
		return "waking", "settle", left
	end
	return "wake"
end

function A:_try_wake(model, now)
	local verdict, reason = self:_decide(model, now, nil)
	if verdict == "backed_off" or (verdict == "wake" and not self.force and self.ep.class ~= "cure"
			and #prune(self.wakes, now, self.c.BUDGET_WINDOW_MS) >= self.c.BUDGET) then
		self:_backoff_begin(now)
	end
	if verdict ~= "wake" then
		if verdict ~= self.ep.verdict or reason ~= self.ep.reason then
			self.log.debug("keep-awake: the wake waits (%s, %s)", tostring(verdict), tostring(reason))
		end
		self.ep.verdict, self.ep.reason = verdict, reason
		return
	end
	self:_wake(now)
end

-- The likeliest class of the hour's wakes (the latest of the most frequent).
function A:_likeliest()
	local n, best, top = {}, nil, 0
	for _, w in ipairs(self.wakes) do
		n[w.class] = (n[w.class] or 0) + 1
		if n[w.class] >= top then
			best, top = w.class, n[w.class]
		end
	end
	return best or (self.ep and self.ep.class) or "outside"
end

function A:_backoff_begin(now)
	if self.backoff then
		return
	end
	local class = self:_likeliest()
	self.backoff = { since = now, class = class }
	local text = self:_backoff_text(now)
	self.log.warn("%s", text)
	self:_say(text, text)
end

function A:_backoff_text(now)
	local count = #prune(self.wakes, now, self.c.BUDGET_WINDOW_MS)
	local class = self.backoff and self.backoff.class or self:_likeliest()
	return string.format(awake.TEXT.backoff, self:_name(), count, awake.TEXT.class[class] or class,
		math.floor(self.c.BACKOFF_MS / 60000))
end

-- The back-off ends once the hour holds fewer than BUDGET wakes (4.6), at a read that
-- shows the box awake at least BACKOFF_MS after the last wake: a box that keeps being
-- turned off right after each wake stays in it, and its Attention is said once.
function A:_backoff_check(now)
	self.wakes = prune(self.wakes, now, self.c.BUDGET_WINDOW_MS)
	local last = self.wakes[#self.wakes]
	if #self.wakes < self.c.BUDGET and (not last or now - last.at >= self.c.BACKOFF_MS) then
		self.backoff = nil
		self.log.info("keep-awake: fewer than %d wakes in the last hour; the back-off is over", self.c.BUDGET)
	end
end

-- The wake (4.3): { hdmiActive = true } alone, tag kind keep_awake.
function A:_wake(now)
	local ep = self.ep
	local class = ep.class
	local out = { at = now, class = class, cause = ep.cause, origin = self.force and self.force.origin or nil }
	if class ~= "cure" then
		out.entry = { at = now, class = class }
		self.wakes[#self.wakes + 1] = out.entry
	end
	-- The sink watch (4.6): a wake of ours while Control4 does not watch through the
	-- box, the output not linked at the last awake read before the sleep. A start-type
	-- intent's wake is Control4's own, and a cure's never latches it.
	local before = self.last_awake_out
	if self:_display() and not self.force and class ~= "cure" and self:_room() ~= "on" and before ~= nil
			and before ~= "linked" and not self.latched then
		self.watch = { out = out, until_at = now + self.c.SINK_WATCH_MS }
	end
	self.out = out
	self.force = nil
	local tag = { kind = awake.TAG_KIND, class = class, origin = out.origin }
	local function cb(_, ok, _model, why, detail)
		self:_run(self._landed, out, ok, why, detail)
	end
	local fine, queued, why = pcall(self.deps.send, { hdmiActive = true }, tag, cb, { alone = true })
	if not fine or queued == false then
		self.log.warn("keep-awake: the wake could not be queued: %s", tostring(fine and why or queued))
		if self.out == out then
			self.out = nil
		end
		self:_uncount(out)
		return
	end
	self.log.info("keep-awake: waking the box from power save (%s)", tostring(out.cause))
end

function A:_uncount(out)
	if out.entry then
		for i, e in ipairs(self.wakes) do
			if e == out.entry then
				table.remove(self.wakes, i)
				break
			end
		end
		out.entry = nil
	end
	if self.watch and self.watch.out == out then
		self.watch = nil
	end
end

-- The queue's answer to the wake.
function A:_landed(out, ok, why, detail)
	if self.out == out then
		self.out = nil
	end
	if ok == true then
		self.last_wake = { at = out.at, class = out.class, landed = true }
		self:_said(out)
		return
	end
	if why == "cancelled" or why == "superseded" then
		-- A Control4 write took its place before it went out (4.3): that write carries
		-- its own wake where it needs one (5.2). No wake of ours: not counted.
		self.log.debug("keep-awake: the wake gave way to a Control4 write (%s)", tostring(why))
		self:_uncount(out)
		return
	end
	self.last_wake = { at = out.at, class = out.class, landed = false, why = why }
	self.log.info("keep-awake: the wake did not land (%s%s)", tostring(why),
		detail ~= nil and (": " .. tostring(detail)) or "")
end

-- Last Action: one line, then one per class per COALESCE_MS (4.10).
function A:_said(out)
	local class = out.class
	local co = self.coalesce[class]
	if co then
		co.n = co.n + 1
		return
	end
	self.coalesce[class] = { n = 1 }
	self:_say(string.format(awake.TEXT.woke, awake.TEXT.cause[out.cause] or awake.TEXT.cause.outside))
	self:_arm("coalesce:" .. class, self.c.COALESCE_MS, function(s) s:_flush(class) end)
end

function A:_flush(class)
	local co = self.coalesce[class]
	self.coalesce[class] = nil
	if co and co.n >= 2 then
		self:_say(string.format(awake.TEXT.woke_repeated, co.n, awake.TEXT.class[class] or class))
	end
end

-- The sink watch (4.6), at every good read.
function A:_watch_read(model, now)
	local w = self.watch
	if not w then
		return
	end
	if now > w.until_at or not self:_display() then
		self.watch = nil
		return
	end
	if self:_room() == "on" then
		self.watch = nil -- Control4 now watches through the box: the TV is its own
		return
	end
	if output_status(model) == "linked" and awake.of(model) == true then
		self.watch = nil
		self.latched = true
		self:_save_record()
		self.log.warn("keep-awake: %s", awake.TEXT.sink)
		self:_say(awake.TEXT.sink, awake.TEXT.sink)
	end
end

-- Failed reads, Control4's acts -------------------------------------------------------------------

function A:_failed()
	local now = self:_now()
	if self.fails == 0 then
		self.fail_first_at = now
	end
	self.fails = self.fails + 1
	self:_track_cure(self:_window(), now)
	local pw = self.pw
	if pw and (pw.phase == "off" or pw.phase == "landed") then
		pw.phase = "failing"
	end
end

function A:_started(origin)
	local now = self:_now()
	self.force = { origin = type(origin) == "string" and origin or "control4", at = now }
	if #self.wakes > 0 or self.backoff then
		self.log.info("keep-awake: a Control4 start; the back-off starts afresh")
	end
	self.wakes, self.backoff = {}, nil
	self.cure_room_off = false
	self.watch = nil -- the TV that comes up now is Control4's (4.6)
	if self.ep then
		self.ep.held_start = false
	end
	if self.pw and self.pw.phase == "failing" then
		self.pw.phase = "on"
	end
	-- Wake a box the last read showed asleep, at once (gates 4 to 6 apply: a Control4
	-- write already queued carries its own wake, 5.2).
	local m = self.model
	if self.ep and m and awake.of(m) == false and not self:_window() then
		self:_try_wake(m, now)
	end
end

function A:_room_off()
	local now = self:_now()
	self.room_off_at = now
	self.force = nil
	self.watch = nil
	if self:_window() or self.cure then
		-- R5: a Room Off inside a cure window holds its wake in the display wirings (7.4).
		self.cure_room_off = true
	end
	self.pw = { phase = "off", at = now }
end

-- Switched power (4.6), at a good read.
function A:_power_read()
	local pw = self.pw
	if not pw then
		return
	end
	if pw.phase == "off" then
		pw.phase = "landed" -- the first good read after Room Off: its landing
	elseif pw.phase == "landed" then
		self.pw = nil -- the box answers with the room off: it keeps its power
		if self.pw_attention then
			self.pw_attention = nil
			self.pw_count = 0
		end
	elseif pw.phase == "failing" then
		self.pw = nil -- it answered before Room On: an ordinary loss (AF11)
	elseif pw.phase == "on" then
		self.pw = nil
		self.pw_count = self.pw_count + 1
		if self.pw_count >= 2 and not self.pw_attention then
			local text = string.format(awake.TEXT.power, self:_name())
			self.pw_attention = text
			self.log.warn("%s", text)
			self:_say(text, text)
		end
	end
end

function A:_reset(why)
	why = type(why) == "string" and why or "reset"
	if why == "sink_latch" or why == "sink_watch" then
		if self.latched then
			self.latched = false
			self:_save_record()
			self.log.info("keep-awake: the sink watch is cleared; the box is woken while the room is off again")
		end
		self.watch = nil
		return
	end
	self:_clear()
	for name in pairs(self.timers) do
		self:_cancel(name)
	end
	self.coalesce = {}
	self.pw_count, self.pw_attention = 0, nil
	if why == "wiring" or why == "forget" or why == "box" or why == "new_box" then
		if self.latched or why ~= "wiring" then
			self.latched = false
			self:_save_record()
		end
	end
	self.contact_due = (why == "forget" or why == "box" or why == "new_box") and "start" or "silence"
	self.log.debug("keep-awake: reset (%s)", why)
end

-- Status ------------------------------------------------------------------------------------------

function A:_status_sig()
	local s = self:status()
	return table.concat({ tostring(s.state), tostring(s.class), tostring(s.reason), tostring(s.attention),
		tostring(s.offer), tostring(s.text) }, "|")
end

function A:_attention(now)
	if self.backoff then
		return self:_backoff_text(now)
	end
	if self.latched then
		return awake.TEXT.sink
	end
	return self.pw_attention or self.registrations or self.act_attention
end

local function status_text(state, reason, left)
	local t = awake.TEXT.status
	if state == "waking" then
		return reason ~= "cure" and t.waking or nil
	elseif state == "held" then
		return t[DISPLAY_HOLDS[reason] or "held_tv"]
	elseif state == "gated" then
		local key = GATE_TEXT[reason]
		return key and t[key] or nil
	elseif state == "backed_off" then
		return string.format(t.backed_off, math.max(1, math.ceil((left or 0) / 60000)))
	end
	return nil
end

function A:status()
	local now = self:_now()
	local m = self.model
	local state, reason, left = "unknown", nil, nil
	local aw = awake.of(m)
	if aw == true then
		state = "awake"
	elseif aw == false and self.ep then
		local fine, v, r, l = pcall(self._decide, self, m, now, self:_window())
		if fine then
			state, reason, left = v, r, l
			if state == "wake" then
				state = "waking"
			end
		end
	end
	local recent = prune(self.wakes, now, self.c.BUDGET_WINDOW_MS)
	return {
		state = state,
		class = self.ep and self.ep.class or (self.last_wake and self.last_wake.class) or nil,
		reason = reason,
		attention = self:_attention(now),
		offer = self.latched and awake.TEXT.offer_sink or nil,
		wakes_hour = #recent,
		last = self.last_wake and copy(self.last_wake) or nil,
		next_ms = left,
		text = status_text(state, reason, left),
	}
end

-- Diagnostics: the counts and clocks in a few lines (never a secret: no address, no token).
function A:describe()
	local s = self:status()
	local lines = { string.format("keep-awake: %s%s%s; %d wake(s) in the last hour", s.state,
		s.class and (", " .. s.class) or "", s.reason and (", " .. s.reason) or "", s.wakes_hour) }
	if s.last then
		lines[#lines + 1] = string.format("last wake: %s, %s", tostring(s.last.class),
			s.last.landed and "landed" or ("not landed: " .. tostring(s.last.why)))
	end
	if self.latched then
		lines[#lines + 1] = "sink watch latched"
	end
	return lines
end

awake.CLASSES = CLASSES

return awake
