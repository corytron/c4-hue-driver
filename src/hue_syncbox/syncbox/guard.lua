-- The Resume Guard (#586, part of #514): keeps a sync Control4 started going
-- through an HDMI resync, and never fights a deliberate stop. The contract is
-- docs/syncbox-resync-design.md (sections 3 and 6.2 are the ones this file
-- builds against; the numbers below are its sections). Pure Lua 5.1 with
-- injected dependencies: no C4 call but the two defaults of `now` and `after`
-- (C4:GetTime and C4:SetTimer, SDK docs-driverworks-api 34_timer), no module
-- state, nothing sent at start (edge cases C14, W15).
--
--   local g = guard.new{ now, after, log, constants, policy, wiring, wanted,
--                        send, target, takeover, hurry, notify }
--   g:written(fields, tag)        tko.set, at enqueue (3.1): a write that opposes a
--                                 start, or names hdmiSource, clears the intent and
--                                 any pending start; a write that starts sync records
--                                 a pending start; guard-tagged writes are ignored
--   g:landed(fields, tag, ok, why) the callback wrapper (3.1): a pending start lands
--                                 (the intent is armed), or did not land (SUSPENDED
--                                 for an av or follow start) or is dropped
--   g:refused(fields, tag)        tko.set when q:set returned false: drops the pending
--                                 start, clears nothing
--   g:observe(model, trace)       every good read, after av:confirm and before
--                                 prg.on_read (6.2). `trace` is optional: a table with
--                                 `others_used` overrides model.others_used (rung 6)
--   g:view(model) -> model        a copy with syncing true and the intent's mode while
--                                 HOLDING, else the model itself (7.1)
--   g:status() -> table           see the end of this header
--   g:click() -> true | false, why   "Resume Sync Now"'s check: a plan exists
--   g:adopt(origin[, model]) -> true | false   3.8 (follow's skipped start plan)
--   g:reset(why)                  Forget Pairing, unbind, destroy, the offline rule, a
--                                 refused token, a wiring change (3.7)
--   g:policy_changed()            optional: apply a change of the property at once
--   g:describe() -> { lines }     Diagnostics (13.4): the state, counts, last transitions
--
-- #602 (docs/syncbox-awake-design.md section 9, 7.5, 7.6, 16.2) adds:
--   - The tags of the driver's execution writes, kinds keep_awake, cure, reseat, input_fix and
--     plan_stop, and since #603 levels (docs/syncbox-levels-design.md 3.8), are ignored by
--     written, landed and refused, as the guard's own are; their origin is "driver" (7.5).
--   - picture_seen and synced_at (section 9): rung 4's input-link clause counts only once the
--     sync has had a picture (the selected input read linked, or the picture's fields: specs
--     that are not "no signal" with videoSyncSupported true, AF5), or while the sync is younger
--     than LINK_GRACE_MS (the seat module's NO_PICTURE_MS, 6.2). A sync that never had a
--     picture is a condition, not a change (AF12).
--   - The budget (section 9): a resume that is confirmed (it held through CONFIRM_MS) is taken
--     off the list of tries; one that does not land, or ends with evidence inside CONFIRM_MS,
--     stays. With the box's auto-sync off every resync is a guard try (AF9 was the auto-sync).
--     Amended 2026-12-04 (AR8): a confirmed resume that does not hold counts toward its own
--     cap, so a link that drops more than CONFIRM_MS after each resume is not resumed for good.
--     It counts when the link drops again within FLAP_WINDOW_MS (30 s) of its confirmation
--     with the same contentSpecs as the drop before (sync_sig at the drop); a later drop, or
--     one whose picture format changed (frame-rate or HDR matching, a channel change), does
--     not count. More than FLAP_RESUMES of them in FLAP_COUNT_MS (10 minutes) release `budget`
--     at the moment of the next write (the same words, said once); until a new Control4 start
--     (a start written through tko.set, or follow's adoption of a start plan the box already
--     shows) counts afresh, neither adopt() of the driver's put-back ("input_fix") nor the
--     adoption at the first read (after Leave it) keeps that link again.
--   - deps.seat_window() -> { kind = "cure" | "reseat" | "input_fix", input, away, back,
--     until_ms, since } | nil, read on every read (7.6). A window whose until_ms has passed is
--     closed. Kind "cure" (from the cure's sleep write until the sync's return or 20 s): a
--     read that shows the box asleep or not syncing is the driver's own step, so rung 0 does
--     not release power, nothing is classified, resumed, fired or counted; the stop is held
--     silently as a provisional hold is (the view holds, keeping true, no row text), and the
--     sync's return is a heal that is not counted (ARMED on the same intent, picture_seen and
--     synced_at restarted). A cure window that closes with no sync is a stop with evidence
--     "cure" (Sync Interrupted), HOLD_MS counted from the cure's sleep (`since`, else the first
--     read that saw the window): one resume at once at the first read that shows the box
--     awake, the picture's gates (3, 10) and the stable window skipped; rung 0 stays off for a
--     box still asleep until it wakes or CURE_WAIT_MS after the close; if that resume does not
--     land and the hold has run out, SUSPENDED (keeping false). Kind "reseat": rung 2 accepts
--     the away and back inputs, a stop inside it is evidence "reseat" (classified, not counted
--     for the storm or the budget), and gate 4 waits for the back input. Kind "input_fix"
--     changes nothing here (the put-back follows the guard's input_changed release, 8.2).
--   - notify("say", text, attention, reason): a release line carries its reason third, so the
--     driver can leave out the input_changed line of a move the seat module puts back (8.2).
--
-- The four states (3.3): IDLE (no intent), ARMED (an intent and the box shown
-- syncing on its input), HOLDING (a stop classified as a resync, or held
-- provisionally for one fast read, or unexplained under the opt-in policy),
-- SUSPENDED (HOLD_MS passed with no sync, or an av or follow start that never
-- landed). Flags: provisional, confirming, probation_until, resuming, tries,
-- episode_since, busy_since, unknown_since, and the rolling lists of the storm
-- and the budget.
--
-- Dependencies (6.2), all optional but `send`:
--   now() -> ms; after(ms, fn) -> a handle with :Cancel() (the timers of 3.3
--   fire with no read); log; constants (overrides of guard.CONSTANTS);
--   policy() -> "evidence" | "unless_stopped" | "off" (8; anything else is
--   "evidence"); wiring() -> "in_line" | "behind_receiver" | "second_output";
--   wanted() -> kind, key (3.5: "sync" with a key, "off", "none", "unknown";
--   none given means "none"); send(fields, tag, cb) -> true | false, why: the
--   resume write through tko.set, cb(tag, ok, model, why, detail) as the
--   queue's; target() -> the queue's pending fields; takeover() -> true while a
--   take-over asks or waits; hurry(ms or nil, through_failures) -> poller:hurry;
--   notify(what, a, b): "keeping", flag | "view" | "interruption", kind |
--   "rearmed" (a resume landed; since #603 the driver acts on it no more) |
--   "say", text, attention. Notifications are collected while an
--   entry point runs and delivered after it, in the order they happened,
--   "keeping" and "view" last, so a callee that writes again finds the guard
--   consistent. Every dependency is called under pcall: a guard error logs and
--   releases (10).
--
-- The model (syncbox/state.lua with B's additions, 6.2): syncing, input, mode,
-- power, inputs { { n, status } }, output { status }, specs { text, w, h, hz,
-- range, none }, video_supported, audio_supported, bridge { state },
-- area_name, last_sync_mode, others_used (opaque, build step 2 only: rung 6
-- is dormant while it is absent).
--
-- status() fields: state, interrupted (the SYNC_INTERRUPTED variable), keeping,
-- reason (the last release), blocking (the Status words of the gate that blocks
-- a resume, 3.5; blocking_gate its number, blocking_id its name), offer (a short
-- text while "Resume Sync Now" is offered; offer_reason), attention (7.4),
-- counts, last (the last classified episode { at, wall, secs, outcome }),
-- interruptions_24h, transitions (the last ten), intent (a copy), provisional,
-- confirming, cause (why the hold was classified), policy, pending (a start in
-- flight), kept (an intent exists), sync_text and status_text (7.3's words for
-- the Sync and Status rows while HOLDING classified, SUSPENDED or waiting).

local guard = {}

guard.IDLE = "IDLE"
guard.ARMED = "ARMED"
guard.HOLDING = "HOLDING"
guard.SUSPENDED = "SUSPENDED"

-- The constants of 3.4, one table, each overridable through guard.new for
-- specs. The probe may change them (13.4).
guard.CONSTANTS = {
	READ_ARMED_MS = 2000,        -- a sync is intended and shown
	READ_HOLD_MS = 1000,         -- holding (the poller's floor)
	HOLD_MS = 20000,             -- the view holds "syncing" this long
	STABLE_MS = 3000,            -- every gate true on two reads this far apart
	STABLE_STORM_MS = 6000,      -- during a storm
	CONFIRM_MS = 3000,           -- a resume is confirmed after this
	WAIT_MS = 600000,            -- continuous link absence
	GIVE_UP_MS = 1800000,        -- from the first stop of an episode
	BUSY_RELEASE_MS = 12000,     -- `busy` is a gate until it outlasts this
	UNKNOWN_MS = 60000,          -- a wanted() that reads unknown holds the intent this long
	TRY_DELAYS_MS = { 0, 5000, 15000, 30000 }, -- tries 0, 5 s, 15 s, then every 30 s from the previous callback
	TRANSIENT_16_MS = 10000,     -- code 16 on a connected bridge: a stale stream slot
	TRANSIENT_16_MAX = 2,        -- twice; a third 16 releases backoff
	PROBATION_MS = 60000,        -- after a resume or heal lands
	STORM_STOPS = 3,             -- evidenced stops ...
	STORM_WINDOW_MS = 60000,     -- ... in this time double the stable window
	BUDGET_TRIES = 6,            -- tries ...
	BUDGET_WINDOW_MS = 600000,   -- ... in this time, then release budget
	-- #602 section 9, amended 2026-12-04: confirmed resumes come off the budget above, so the ones
	-- that do not hold have their own bound (AR8): more than this many ...
	FLAP_RESUMES = 6,
	FLAP_COUNT_MS = 600000,      -- ... in this time, then release budget at the next write;
	FLAP_WINDOW_MS = 30000,      -- a confirmed resume counts only when the link drops again this soon
	                             -- after its confirmation, with the same contentSpecs as the drop before
	HURRY_MIN_MS = 1000,         -- poller:hurry never reads faster
	PROVISIONAL_MS = 1000,       -- a provisional hold decides on a read this much later
	SUSPENDED_FAST_MS = 60000,   -- SUSPENDED keeps the armed cadence this long
	COALESCE_MS = 600000,        -- one Last Action line per this for clean resumes
	PENDING_MAX_MS = 120000,     -- a pending start nobody answered is forgotten after this
	EPISODES_KEEP_MS = 86400000, -- the Sync Interruptions row counts a day
	EPISODES_MAX = 50,
	TRANSITIONS_KEEP = 10,
	-- #602 (docs/syncbox-awake-design.md section 9, 7.6): the driver passes the seat module's
	-- values (seat.C.NO_PICTURE_MS, CURE_WAIT_MS, CURE_WINDOW_MS) at build.
	LINK_GRACE_MS = 20000,       -- how long a sync may take to get its picture (= NO_PICTURE_MS, 6.2)
	CURE_WAIT_MS = 15000,        -- after a cure window closed with no sync: rung 0 off this long at most
	CURE_WINDOW_MS = 20000,      -- a cure window that names no until_ms lasts this long from its first sight
}

-- The driver's own execution writes (#602 7.5): ignored by written, landed and refused, as the
-- guard's own are. `levels` (#603, docs/syncbox-levels-design.md 3.8) is the room session's one
-- brightness and intensity write, in two entries tagged { kind = "levels", part }.
local DRIVER_KINDS = {
	keep_awake = true, cure = true, reseat = true, input_fix = true, plan_stop = true, levels = true,
}

local SYNC_MODES = { video = true, game = true, music = true }

-- Reasons whose release offers "Resume Sync Now" while the plan still says sync (7.4).
local OFFERED = {
	unexplained = true, person = true, probation = true, other_app = true, budget = true, backoff = true, wait = true,
}
-- Releases that give up (event Sync Resume Given Up while SYNC_INTERRUPTED was 1, 7.2).
local GIVEN_UP = { wait = true, budget = true, backoff = true }
-- A release of an ARMED intent by Control4's own writes or by a property says nothing in
-- Last Action: the stop or the change is its own explanation. Everything else says one line.
local QUIET_WHEN_ARMED = { stop = true, route = true, room_off = true, policy_off = true, replaced = true }
local NEVER_SAID = { replaced = true, error = true }

local OFFER_TEXT = {
	unexplained = "sync ended with no sign of an HDMI change",
	person = "sync was stopped in another app",
	probation = "sync stopped again right after a resume",
	other_app = "another app is syncing to the box's area",
	budget = "sync kept dropping",
	backoff = "the box refused to start sync",
	wait = "the signal did not come back",
}

local function is_sync_mode(mode)
	return SYNC_MODES[mode] == true
end

local function starts_sync(f)
	return f.syncActive == true or is_sync_mode(f.mode)
end

-- The writes queue.lua's `opposes` sets against a start (3.1).
local function stops_sync(f)
	return f.syncActive == false or f.mode == "passthrough" or f.mode == "powersave" or f.hdmiActive == false
end

local function input_number(v)
	if type(v) == "number" then
		return v >= 1 and v <= 4 and v or nil
	end
	if type(v) == "string" then
		local n = v:match("^input([1-4])$")
		return n and tonumber(n) or nil
	end
	return nil
end

-- The guard's own write, or one of the driver's (#602 7.5): neither clears nor arms.
local function is_guard_tag(tag)
	return type(tag) == "table" and (tag.kind == "guard" or DRIVER_KINDS[tag.kind] == true)
end

-- av's tags are tables, programming's `{ kind = "programming" }`, follow's strings
-- "follow:<what>[:<mode>]" (follow.TAG), the driver's own the kinds of DRIVER_KINDS (#602, #603).
local function origin_of(tag)
	if type(tag) == "string" and tag:sub(1, 7) == "follow:" then
		return "follow"
	end
	if type(tag) == "table" and tag.kind == "programming" then
		return "manual"
	end
	if type(tag) == "table" and DRIVER_KINDS[tag.kind] then
		return "driver"
	end
	return "av"
end

guard.origin_of = origin_of
guard.DRIVER_KINDS = DRIVER_KINDS

local function input_status(model, n)
	if type(model.inputs) ~= "table" then
		return nil
	end
	for _, i in ipairs(model.inputs) do
		if type(i) == "table" and i.n == n then
			return i.status
		end
	end
	return nil
end

-- A field the box's level does not report (nil) passes; only a status that is there
-- and is not "linked" is an absence (3.5).
local function not_linked(status)
	return status ~= nil and status ~= "linked"
end

-- The parsed contentSpecs as one comparable text; nil when the model has none.
local function specs_sig(s)
	if type(s) ~= "table" then
		return nil
	end
	if s.none then
		return "none"
	end
	if s.w or s.h or s.hz or s.range then
		return table.concat({ tostring(s.w), tostring(s.h), tostring(s.hz), tostring(s.range) }, "|")
	end
	return "t:" .. tostring(s.text)
end

local function bridge_state(model)
	return type(model) == "table" and type(model.bridge) == "table" and model.bridge.state or nil
end

-- The picture's fields (#602 section 9, AF5: they come before `linked`): model.picture when
-- syncbox/state.lua set it, else specs that are not "no signal" with videoSyncSupported true.
local function has_picture(model)
	if model.picture ~= nil then
		return model.picture == true
	end
	local s = model.specs
	return type(s) == "table" and not s.none and model.video_supported == true
end

local function lcfirst(text)
	return (text:gsub("^%u", string.lower))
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
	for _, t in ipairs(list) do
		if now - t < span then
			keep[#keep + 1] = t
		end
	end
	return keep
end

-- The guard -----------------------------------------------------------------------------------

local G = {}
G.__index = G

function guard.new(deps)
	deps = deps or {}
	local g = setmetatable({}, G)
	g.deps = deps
	g.log = deps.log or require("common.log")
	g.now = deps.now or function()
		if C4 ~= nil and type(C4.GetTime) == "function" then
			return C4:GetTime()
		end
		return os.time() * 1000
	end
	g.after = deps.after or function(ms, fn)
		return C4:SetTimer(ms, function() fn() end)
	end
	g.c = copy(guard.CONSTANTS)
	for k, v in pairs(type(deps.constants) == "table" and deps.constants or {}) do
		if type(v) == type(g.c[k]) then
			g.c[k] = type(v) == "table" and copy(v) or v
		end
	end

	g.state = guard.IDLE
	g.intent = nil
	g.pending = nil
	g.provisional = false
	g.interrupted = false
	g.confirming = false
	g.probation_until = nil
	g.resuming = false
	g.wrote = false
	g.attempt = 0
	g.tries = 0
	g.next_try_at = nil
	g.transient16 = 0
	g.landed_ok = false
	g.episode_since = nil
	g.episode_classified = false
	g.evidenced = false
	g.cause = nil
	g.busy_since = nil
	g.unknown_since = nil
	g.absent_since = nil
	g.link_ok_since = nil
	g.win = nil
	g.blocking = nil
	g.said_unsupported = false
	g.stops = {}
	g.try_times = {}
	g.resume_times = {} -- #602 section 9, amended 2026-12-04: the drops that ended a confirmed resume
	g.flap_ended = false -- released for them: only a new Control4 start keeps the link again
	g.flap_from = nil -- the confirmation of the last confirmed resume, until the next drop
	g.drop_sig = nil -- the contentSpecs of the sync the last drop ended
	g.episodes = {}
	g.transitions = {}
	g.coalesce = { count = 0, last_s = 0 }
	g.fast_active = false
	g.adoptable = true
	g.policy_prev = nil
	g.model = nil
	g.sync_sig = nil
	g.others_prev = nil
	g.reason = nil
	g.offer = nil
	g.attention = nil
	g.timers = {}
	g.timer_gen = {}
	g.gen = 0
	g.outbox = {}
	g.depth = 0
	g.keeping_sent = false
	g.hurry_sig = "nil"
	-- #602: section 9's two fields, the try a confirm takes off the budget, the seat module's
	-- window as this read saw it, and the cure's hold (7.6).
	g.picture_seen = false
	g.synced_at = nil
	g.try_at = nil
	g.confirm_try = nil
	g.win_now = nil
	g.win_seen = nil
	g.cure = nil
	g.counts = {
		armed = 0, stops = 0, rung4 = 0, rung5 = 0, provisional = 0, held_unexplained = 0, tries = 0,
		resumed = 0, healed = 0, confirmed = 0, adopted = 0, transitions = 0, releases = {},
		cure = 0, cure_back = 0, cure_closed = 0, reseat = 0,
	}
	g.view_sig = g:_sig()
	return g
end

-- Dependencies ---------------------------------------------------------------------------------

function G:_policy()
	local p = "evidence"
	if type(self.deps.policy) == "function" then
		local ok, v = pcall(self.deps.policy)
		if ok and (v == "unless_stopped" or v == "off" or v == "evidence") then
			p = v
		end
	end
	if self.policy_prev == "off" and p ~= "off" then
		self.adoptable = true -- Leave it is over: a sync Control4 started is kept again (3.8)
	end
	self.policy_prev = p
	return p
end

function G:_wiring()
	if type(self.deps.wiring) == "function" then
		local ok, v = pcall(self.deps.wiring)
		if ok and (v == "in_line" or v == "behind_receiver" or v == "second_output") then
			return v
		end
	end
	return "in_line"
end

-- wanted() as kind, key; a missing function is "none", an error or an odd answer
-- "unknown" (the intent is held for UNKNOWN_MS, then released).
function G:_wanted()
	if type(self.deps.wanted) ~= "function" then
		return "none", nil
	end
	local ok, kind, key = pcall(self.deps.wanted)
	if not ok then
		self.log.warn("guard: wanted() failed: %s", tostring(kind))
		return "unknown", nil
	end
	if kind == "sync" then
		if type(key) == "string" and key ~= "" then
			return "sync", key
		end
		return "none", nil
	end
	if kind == "off" or kind == "none" or kind == "unknown" then
		return kind, nil
	end
	return "unknown", nil
end

function G:_emit(what, a, b, c)
	self.outbox[#self.outbox + 1] = { what, a, b, c }
end

-- `reason`: a release's (#602 8.2: the driver may leave out the input_changed line of a move the
-- seat module puts back); nil for the other lines.
function G:_say(text, attention, reason)
	self:_emit("say", text, attention, reason)
end

-- Timers ---------------------------------------------------------------------------------------

function G:_cancel(name)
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

function G:_cancel_all(keep_coalesce)
	for name in pairs(self.timers) do
		if not (keep_coalesce and name == "coalesce") then
			self:_cancel(name)
		end
	end
end

-- `fn(self)` after `ms`, with the entry-point treatment (pcall, finish).
function G:_arm(name, ms, fn)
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
		self:_run(false, fn)
	end)
	if ok then
		if self.timer_gen[name] == gen then
			self.timers[name] = handle
		end
	else
		self.timer_gen[name] = nil
		self.log.warn("guard: no timer for %s: %s", name, tostring(handle))
	end
end

-- Entry points ---------------------------------------------------------------------------------

-- `fn(self, ...)` under pcall; an error logs and releases (10); then the common end: the poller's
-- cadence, "keeping", the view, and the notifications collected on the way. `quiet` (observe)
-- leaves the "view" notification out: the driver renders the view after a read itself. An entry
-- point reached from inside another (a write that comes back through `send`, an answer delivered
-- at once) only runs; the outermost one finishes, so nothing is delivered half way through a read.
function G:_run(quiet, fn, ...)
	self.depth = self.depth + 1
	local ok, a, b = pcall(fn, self, ...)
	if not ok then
		self.log.warn("guard: %s", tostring(a))
		a, b = nil, nil
		pcall(function()
			if self.state ~= guard.IDLE then
				self:_release("error")
			else
				self.pending = nil
			end
		end)
	end
	self.depth = self.depth - 1
	if self.depth == 0 then
		local fine, err = pcall(self._finish, self, quiet)
		if not fine then
			self.log.warn("guard: %s", tostring(err))
		end
	end
	return a, b
end

function G:_apply_hurry()
	local ms, through
	if self.state == guard.ARMED then
		ms, through = self.c.READ_ARMED_MS, false
	elseif self.state == guard.HOLDING then
		ms, through = self.c.READ_HOLD_MS, true
	elseif self.state == guard.SUSPENDED and self.fast_active then
		ms, through = self.c.READ_ARMED_MS, false
	end
	local sig = ms and (ms .. ":" .. tostring(through)) or "nil"
	if sig == self.hurry_sig then
		return
	end
	self.hurry_sig = sig
	if type(self.deps.hurry) == "function" then
		local ok, err
		if ms then
			ok, err = pcall(self.deps.hurry, math.max(ms, self.c.HURRY_MIN_MS), through)
		else
			ok, err = pcall(self.deps.hurry, nil)
		end
		if not ok then
			self.log.warn("guard: hurry failed: %s", tostring(err))
		end
	end
end

function G:_sig()
	return table.concat({
		self.state, tostring(self.provisional), tostring(self.interrupted), tostring(self.confirming),
		self.blocking and self.blocking.id or "", self.attention or "", self.offer and self.offer.reason or "",
		tostring(self.reason),
	}, "|")
end

function G:_finish(quiet)
	self:_apply_hurry()
	local keeping = self.state == guard.ARMED or self.state == guard.HOLDING
	if keeping ~= self.keeping_sent then
		self.keeping_sent = keeping
		self:_emit("keeping", keeping)
	end
	local sig = self:_sig()
	if sig ~= self.view_sig then
		self.view_sig = sig
		if not quiet then
			self:_emit("view")
		end
	end
	local out = self.outbox
	self.outbox = {}
	if type(self.deps.notify) ~= "function" then
		return
	end
	-- "view" last, once: it re-renders everything the others changed (the variable of an
	-- interruption must be set before the view's Sync Stopped, 7.6).
	local want_view = false
	for _, n in ipairs(out) do
		if n[1] == "view" then
			want_view = true
		else
			local ok, err = pcall(self.deps.notify, n[1], n[2], n[3], n[4])
			if not ok then
				self.log.warn("guard: notify %s failed: %s", tostring(n[1]), tostring(err))
			end
		end
	end
	if want_view then
		local ok, err = pcall(self.deps.notify, "view")
		if not ok then
			self.log.warn("guard: notify view failed: %s", tostring(err))
		end
	end
end

function G:_set_state(to, why)
	local from = self.state
	if from == to then
		return
	end
	self.state = to
	self.counts.transitions = self.counts.transitions + 1
	local list = self.transitions
	list[#list + 1] = { at = self.now(), wall = os.time(), from = from, to = to, why = why }
	while #list > self.c.TRANSITIONS_KEEP do
		table.remove(list, 1)
	end
	self.log.debug("guard: %s -> %s (%s)", from, to, tostring(why))
end

-- Releases ---------------------------------------------------------------------------------------

local function hdmi_text(intent, model)
	local n = intent and intent.input or model and model.input
	return n and ("HDMI " .. n) or "the box's input"
end

function G:_end_episode(outcome)
	local now = self.now()
	if self.episode_since and self.episode_classified then
		local list = self.episodes
		list[#list + 1] = {
			at = now, wall = os.time(), secs = math.floor((now - self.episode_since) / 1000 + 0.5), outcome = outcome,
		}
		while #list > self.c.EPISODES_MAX do
			table.remove(list, 1)
		end
	end
	self.episode_since, self.episode_classified = nil, false
	self:_cancel("giveup")
	self:_cancel("wait")
	self.absent_since, self.link_ok_since = nil, nil
end

-- Clears everything a hold or an arming kept.
function G:_clear_runtime()
	self.intent = nil
	self.provisional = false
	self.confirming = false
	self.probation_until = nil
	self.resuming = false
	self.attempt = self.attempt + 1 -- an answer of an older guard write is ignored
	self.tries = 0
	self.next_try_at = nil
	self.transient16 = 0
	self.landed_ok = false
	self.evidenced = false
	self.cause = nil
	self.busy_since = nil
	self.unknown_since = nil
	self.win = nil
	self.blocking = nil
	self.said_unsupported = false
	self.fast_active = false
	self.sync_sig = nil
	self.confirm_first, self.confirm_reads = nil, 0
	self.picture_seen, self.synced_at = false, nil -- section 9 (#602)
	self.try_at, self.confirm_try = nil, nil
	self.cure = nil
	self:_cancel("cure")
	self:_cancel("cure_wait")
	self:_cancel_write()
end

-- Drops the guard's own resume write if one may still be queued (the queue resends it every
-- couple of seconds until the box shows it): a release must not leave it going out. The answer of
-- the dropped write is ignored (the attempt counter moved on above).
function G:_cancel_write()
	if not self.wrote then
		return
	end
	self.wrote = false
	if type(self.deps.cancel) == "function" then
		local ok, err = pcall(self.deps.cancel)
		if not ok then
			self.log.warn("guard: cancel failed: %s", tostring(err))
		end
	end
end

local function release_line(self, reason, from, intent, detail, blocking)
	local c = self.c
	local hdmi = hdmi_text(intent, self.model)
	if reason == "unexplained" then
		return "Sync ended with no sign of an HDMI change; not resumed. Resume Sync Now in Sync Box Settings "
			.. "starts it again (When Sync Ends By Itself)"
	elseif reason == "person" then
		return "Sync stopped in the Hue Sync app; not resumed"
	elseif reason == "probation" then
		return "Stopped again right after a resume; not resumed again"
	elseif reason == "other_app" then
		local area = self.model and self.model.area_name or "the box's area"
		return "Not resumed: another app is syncing to " .. area
	elseif reason == "wait" then
		if detail == "giveup" then
			local words = blocking and blocking.words
			return string.format("Not resumed after %d minutes: %s", math.floor(c.GIVE_UP_MS / 60000 + 0.5),
				words and lcfirst(words) or "still waiting")
		end
		return string.format("Not resumed: no signal for %d minutes", math.floor(c.WAIT_MS / 60000 + 0.5))
	elseif reason == "budget" then
		return string.format("Sync keeps dropping on %s; stopped resuming", hdmi)
	elseif reason == "backoff" then
		return "Not resumed: the box refused to start sync (" .. tostring(detail or "no reason given") .. ")"
	elseif reason == "stop" then
		return "Not resumed: sync was stopped from Control4"
	elseif reason == "route" then
		return "Not resumed: Control4 changed the source"
	elseif reason == "room_off" then
		return "Not resumed: the room is off"
	elseif reason == "power" then
		return "Not resumed: the box went to power save"
	elseif reason == "input_changed" then
		return "Not resumed: the box switched to another input"
	elseif reason == "bridge_lost" then
		return "Not resumed: the box lost its Hue Bridge pairing"
	elseif reason == "offline" then
		return "Not resumed: the box was out of reach"
	elseif reason == "unpaired" then
		return "Not resumed: the box was unpaired"
	elseif reason == "driver_stop" then
		return "Not resumed: the driver was stopped"
	elseif reason == "refused" then
		return "Not resumed: the box refused the driver's key"
	elseif reason == "wiring" then
		return "Not resumed: the box's wiring changed"
	elseif reason == "policy_off" then
		return "Not resumed: When Sync Ends By Itself is Leave it"
	end
	return from and ("Not resumed: " .. tostring(reason)) or nil
end

local function release_attention(self, reason, intent, detail)
	if reason == "budget" then
		return "The sync box keeps losing its picture on " .. hdmi_text(intent, self.model)
			.. ". Check the source's Match Dynamic Range and Match Frame Rate, or use Resume Sync Now in "
			.. "Sync Box Settings"
	elseif reason == "backoff" then
		return "The sync box refused to start sync (" .. tostring(detail or "no reason given")
			.. "). Use Resume Sync Now in Sync Box Settings to try again"
	end
	return nil
end

-- Every release (3.7): the reason is logged, Last Action says it once (7.4, 3.7), the intent and
-- every clock end, and Resume Sync Now is offered for the reasons of 7.4 while the plan still
-- says sync. Returns true so a caller can `return self:_release(...)`.
function G:_release(reason, detail)
	local from, intent, blocking = self.state, self.intent, self.blocking
	if from == guard.IDLE then
		return true
	end
	local silent_cure = self.cure ~= nil and self.cure.phase == "open" and self.cure.from == guard.ARMED
	local was_interrupted = self.interrupted
	self.interrupted = false
	self.log.info("guard: released (%s) from %s%s", reason, from, detail and (": " .. tostring(detail)) or "")
	local rel = self.counts.releases
	rel[reason] = (rel[reason] or 0) + 1
	self:_cancel_all(true)
	self:_end_episode(reason)
	self:_clear_runtime()
	self.reason = reason
	self:_set_state(guard.IDLE, reason)
	self.offer, self.attention = nil, nil
	if OFFERED[reason] then
		local kind, key = self:_wanted()
		if kind == "sync" then
			self.offer = { reason = reason, key = key, text = OFFER_TEXT[reason] }
		end
	end
	if was_interrupted then
		self:_emit("interruption", GIVEN_UP[reason] and "given_up" or "released")
	end
	-- #602 7.6: a cure's silent hold looked ARMED to everyone, so it releases as ARMED does.
	local quiet_from = from == guard.ARMED or silent_cure
	if not NEVER_SAID[reason] and not (quiet_from and QUIET_WHEN_ARMED[reason]) then
		local text = release_line(self, reason, from, intent, detail, blocking)
		if text then
			local attention = release_attention(self, reason, intent, detail)
			self.attention = attention
			self:_say(text, attention, reason)
		end
	end
	return true
end

-- A new start, a stop or a plan change ends the offer (7.4): "the next arming, a clearing write
-- or a change of plan".
function G:_end_offer()
	self.offer, self.attention = nil, nil
end

-- Arming ---------------------------------------------------------------------------------------

function G:_arm_intent(origin, input, mode, key, how)
	local now = self.now()
	self.intent = { origin = origin, input = input, mode = mode, key = key, since = now, landed_at = now }
	self.pending = nil
	self.provisional = false
	self.confirming = false
	self.probation_until = nil
	self.interrupted = false
	self.landed_ok = false
	self.win = nil
	self.blocking = nil
	self.busy_since = nil
	self.sync_sig = self.model and specs_sig(self.model.specs) or nil
	-- Section 9 (#602): both reset when an intent is armed; synced_at is this arming.
	self.picture_seen, self.synced_at = false, now
	self.try_at, self.confirm_try = nil, nil
	self.cure = nil
	self:_end_offer()
	self.counts.armed = self.counts.armed + 1
	self:_set_state(guard.ARMED, how)
	self.log.info("guard: keeping %s sync on %s (%s, %s)", tostring(mode), hdmi_text(self.intent, self.model),
		origin, how)
end

-- A plan's key now: the wiring's name for the source when it says sync, else nil.
function G:_key_now()
	local kind, key = self:_wanted()
	return kind == "sync" and key or nil
end

-- Whether a read shows the box syncing as a pending start asked (3.1 item 1).
local function shows_start(fields, model)
	if model.syncing ~= true then
		return false
	end
	local n = input_number(fields.hdmiSource)
	if n and model.input ~= n then
		return false
	end
	if is_sync_mode(fields.mode) and model.mode ~= fields.mode then
		return false
	end
	return true
end

local function mode_of(model)
	if is_sync_mode(model.mode) then
		return model.mode
	end
	if is_sync_mode(model.last_sync_mode) then
		return model.last_sync_mode
	end
	return nil
end

-- Writes -----------------------------------------------------------------------------------------

function G:written(fields, tag)
	if is_guard_tag(tag) then
		return -- the guard's own write neither clears nor arms (3.6)
	end
	return self:_run(false, self._written, fields, tag)
end

function G:_written(fields, tag)
	if type(fields) ~= "table" or is_guard_tag(tag) then
		return
	end
	if self:_policy() == "off" then
		if self.state ~= guard.IDLE then
			self:_release("policy_off")
		end
		self:_end_offer()
		self.pending = nil
		return
	end
	local stop = stops_sync(fields)
	local names = fields.hdmiSource ~= nil
	local start = starts_sync(fields)
	if not (stop or names or start) then
		return -- numbers only (intensity, brightness, background, hueTarget) touch nothing
	end
	self:_end_offer()
	local reason = stop and "stop" or (names and "route") or "replaced"
	self.pending = nil
	-- K50: a same-input start that replaces a HOLDING hold leaves a window between its enqueue
	-- and its PUT where the box is not syncing; the pending start carries the hold's mode so
	-- view() stays dishonest-free there. It lives and dies with the pending start itself.
	local carry = nil
	if self.state == guard.HOLDING and self.intent and (reason == "route" or reason == "replaced")
		and is_sync_mode(self.intent.mode) then
		carry = self.intent.mode
	end
	if self.state ~= guard.IDLE then
		self:_release(reason)
	end
	if start and not stop then
		self:_flap_reset("a Control4 start") -- section 9, amended 2026-12-04
		self.pending = {
			origin = origin_of(tag), fields = fields, tag = tag, key = self:_key_now(), at = self.now(),
			carry = carry,
		}
	end
end

-- Section 9 (amended 2026-12-04): a new Control4 start (or a reset) counts the resumes that did
-- not hold afresh. `why` names it for the log.
function G:_flap_reset(why)
	if self.flap_ended or #self.resume_times > 0 then
		self.log.debug("guard: %s; the resumes that did not hold count afresh", why or "a Control4 start")
	end
	self.resume_times, self.flap_ended = {}, false
	self.flap_from, self.drop_sig = nil, nil
end

function G:refused(fields, tag)
	if is_guard_tag(tag) then
		return
	end
	return self:_run(false, self._refused, fields, tag)
end

function G:_refused(fields, tag)
	if is_guard_tag(tag) then
		return
	end
	local p = self.pending
	if p and (p.fields == fields or (type(tag) == "table" and p.tag == tag)) then
		self.pending = nil
	end
end

function G:landed(fields, tag, ok, why)
	if is_guard_tag(tag) then
		return -- the guard hears its own write's answer through its own callback
	end
	return self:_run(false, self._landed, fields, tag, ok, why)
end

function G:_landed(fields, tag, ok, why)
	if is_guard_tag(tag) or type(fields) ~= "table" then
		return
	end
	if self:_policy() == "off" then
		if self.state ~= guard.IDLE then
			self:_release("policy_off")
		end
		self:_end_offer()
		self.pending = nil
		return
	end
	local p = self.pending
	if not (p and (p.fields == fields or (type(tag) == "table" and p.tag == tag))) then
		return -- a stop, a superseded or already armed start, or none of ours
	end
	if ok == true then
		local model = self.model or {}
		local input = input_number(p.fields.hdmiSource)
		self:_arm_intent(p.origin, input, p.fields.mode or mode_of(model), self:_key_now(), "landed")
		return
	end
	self.pending = nil
	if why == "not landed" and (p.origin == "av" or p.origin == "follow") then
		self:_suspend_start(p)
	end
end

-- An av or follow start that never landed (3.1 item 2): the likeliest cause is the source's own
-- blackout, so Control4's intent is kept and a start follows once the link is stable (R14).
function G:_suspend_start(p)
	local model = self.model or {}
	local input = input_number(p.fields.hdmiSource) or model.input
	local now = self.now()
	self.intent = {
		origin = p.origin, input = input, mode = p.fields.mode or mode_of(model), key = p.key, since = now,
	}
	self.provisional, self.confirming, self.interrupted = false, false, false
	self.probation_until = nil
	self.landed_ok = false
	self.picture_seen, self.synced_at = false, nil -- an intent, never synced yet (#602 section 9)
	self:_end_offer()
	self:_set_state(guard.SUSPENDED, "start did not land")
	self.log.info("guard: the %s start did not land; waiting for a stable link to start it again", p.origin)
	self:_start_episode(false)
	self.fast_active = true
	self:_arm("fast", self.c.SUSPENDED_FAST_MS, self._on_fast_end)
	if self.model then
		self:_track_link(self.model)
	end
end

function G:_on_fast_end()
	self.fast_active = false
end

-- The first stop of an episode starts the give-up clock (3.3 "Bounded").
function G:_start_episode(classified)
	if not self.episode_since then
		self.episode_since = self.now()
		self:_arm("giveup", self.c.GIVE_UP_MS, self._on_give_up)
	end
	if classified then
		self.episode_classified = true
	end
end

-- Observation ---------------------------------------------------------------------------------------

function G:observe(model, trace)
	if type(model) ~= "table" then
		return
	end
	return self:_run(true, self._observe, model, trace)
end

function G:_observe(model, trace)
	local others = model.others_used
	if type(trace) == "table" and trace.others_used ~= nil then
		others = trace.others_used
	end
	local others_changed = others ~= nil and self.others_prev ~= nil and others ~= self.others_prev
	self.others_prev = others
	self.model = model

	if self:_policy() == "off" then
		self.pending = nil
		if self.state ~= guard.IDLE then
			self:_release("policy_off")
		end
		self:_end_offer()
		return
	end
	local w = self:_window()
	self.win_now = w
	if self.state == guard.IDLE then
		return self:_observe_idle(model)
	end
	if not self.intent then
		self.log.warn("guard: %s without an intent; released", self.state)
		return self:_release("error")
	end
	if self:_check_wanted() then
		return
	end
	-- #602 7.6: the seat module's cure stops the sync on purpose for a few seconds.
	local cure = self.cure
	if cure and cure.phase == "open" then
		if w and w.kind == "cure" then
			return self:_cure_read(model)
		end
		if self:_cure_close(model) then
			return
		end
	elseif w and w.kind == "cure" and model.syncing ~= true and self:_cure_enter(w) then
		return self:_cure_read(model)
	end
	local intent = self.intent
	if intent.input and model.input and model.input ~= intent.input and not self:_reseat_accepts(model.input) then
		return self:_release("input_changed") -- rung 2, S12: the intent's input never follows the box
	end
	if model.syncing == true then
		return self:_on_syncing(model)
	end
	return self:_on_stop(model, others_changed)
end

-- The seat module's window (#602 7.6, 16.2) as this moment sees it: the table, or nil when there
-- is none, it raised, or its until_ms has passed. A cure window that names no until_ms lasts
-- CURE_WINDOW_MS from the first time the guard saw it.
function G:_window()
	if type(self.deps.seat_window) ~= "function" then
		return nil
	end
	local ok, w = pcall(self.deps.seat_window)
	if not ok then
		self.log.warn("guard: seat_window() failed: %s", tostring(w))
		return nil
	end
	if type(w) ~= "table" or (w.kind ~= "cure" and w.kind ~= "reseat" and w.kind ~= "input_fix") then
		self.win_seen = nil
		return nil
	end
	local now = self.now()
	if not (self.win_seen and self.win_seen.kind == w.kind) then
		local since = type(w.since) == "number" and w.since == w.since and w.since <= now and w.since or now
		self.win_seen = { kind = w.kind, at = since }
	end
	local until_ms = type(w.until_ms) == "number" and w.until_ms == w.until_ms and w.until_ms or nil
	if until_ms == nil and w.kind == "cure" then
		until_ms = self.win_seen.at + self.c.CURE_WINDOW_MS
	end
	if until_ms and now >= until_ms then
		return nil
	end
	return w
end

-- Rung 2 inside a re-seat window (7.6): the away and back inputs are the driver's own steps.
function G:_reseat_accepts(n)
	local w = self.win_now
	return w ~= nil and w.kind == "reseat" and n ~= nil and (n == w.away or n == w.back)
end

-- The cure (#602 7.6, section 9) -------------------------------------------------------------------

-- A read inside a cure window shows the box asleep or not syncing: from ARMED the stop is held
-- silently, as a provisional hold is; a hold or SUSPENDED stays what it is. Nothing is counted.
function G:_cure_enter(w)
	if self.state == guard.IDLE then
		return false
	end
	local now = self.now()
	local from = self.state
	self.cure = {
		phase = "open", from = from, since = self.win_seen and self.win_seen.at or now,
		until_ms = type(w.until_ms) == "number" and w.until_ms or nil,
	}
	self.counts.cure = self.counts.cure + 1
	if from == guard.ARMED then
		self.confirming = false
		self.confirm_first, self.confirm_reads = nil, 0
		self.landed_ok = false
		self.win, self.blocking = nil, nil
		self.provisional_since = now
		self.evidenced, self.cause = false, nil
		self.fast_active = false
		self:_cancel("fast")
		self:_set_state(guard.HOLDING, "cure")
		self.provisional = true -- silent: no variable, no event, no row text, keeping 1 (3.2)
	end
	local left = (self.cure.until_ms or (self.cure.since + self.c.CURE_WINDOW_MS)) - now
	self:_arm("cure", math.max(1, left), self._on_cure_timer)
	self.log.info("guard: the seat module's cure stops the sync for a few seconds; held silently (from %s)", from)
	return true
end

-- Inside the window: the sync's return is a heal that is not counted; anything else is the cure's
-- own step (the sleep, the wake, passthrough before the start), on which the guard does nothing.
function G:_cure_read(model)
	local intent = self.intent
	if model.syncing == true and not (intent.input and model.input and model.input ~= intent.input) then
		self.cure = nil
		self:_cancel("cure")
		self:_cancel("cure_wait")
		self.counts.cure_back = self.counts.cure_back + 1
		return self:_on_syncing(model, true)
	end
	self.busy_since = nil
	self:_cancel("busy")
end

-- The window's end without the read that shows the sync back. Returns true when it handled the
-- read (`model`, nil from the timer) itself.
function G:_cure_close(model)
	local c = self.cure
	local now = self.now()
	c.phase, c.closed_at = "closed", now
	self:_cancel("cure")
	local intent = self.intent
	local moved = model ~= nil and intent.input ~= nil and model.input ~= nil and model.input ~= intent.input
	if model and model.syncing == true and not moved then
		self.cure = nil -- back as the window closed: the cure's own heal, not counted
		self.counts.cure_back = self.counts.cure_back + 1
		self:_on_syncing(model, true)
		return true
	end
	if moved or self.state == guard.SUSPENDED then
		-- Another input (rung 2 releases it next, and the seat module puts it back, 7.4 step 7), or
		-- SUSPENDED, which goes on by its own clocks.
		self.cure = nil
		return false
	end
	-- A real interruption: the stop is classified with evidence "cure" now, its hold counted from
	-- the cure's sleep, and one resume goes at once from the first read that shows the box awake.
	self.counts.cure_closed = self.counts.cure_closed + 1
	if self.state ~= guard.HOLDING then
		self:_set_state(guard.HOLDING, "cure")
	end
	self.provisional = false
	self.win, self.blocking = nil, nil
	if self.cause == nil or self.cause == "unexplained" then
		self:_classify("cure", false)
	end
	c.resume, c.wait_until = "due", now + self.c.CURE_WAIT_MS
	self:_cancel("hold")
	local left = self.c.HOLD_MS - (now - c.since)
	if c.expired or left <= 0 then
		c.expired = true
	else
		self:_arm("hold", left, self._on_hold)
	end
	self:_arm("cure_wait", self.c.CURE_WAIT_MS, self._on_cure_wait)
	self.log.info("guard: the cure's window closed with no sync; one resume at once")
	return false
end

-- The window's until_ms passed with no read (the box silent, AF11): the close, from the timer.
function G:_on_cure_timer()
	local c = self.cure
	if not (c and c.phase == "open") then
		return
	end
	local w = self:_window()
	if w and w.kind == "cure" then
		local left = (type(w.until_ms) == "number" and w.until_ms or (c.since + self.c.CURE_WINDOW_MS)) - self.now()
		return self:_arm("cure", math.max(1, left), self._on_cure_timer)
	end
	self:_cure_close(nil)
end

-- CURE_WAIT_MS after the close, the one resume not sent (the box still asleep, or silent): rung 0
-- applies again, and a hold that ran out goes SUSPENDED.
function G:_on_cure_wait()
	local c = self.cure
	if not (c and c.resume == "due") then
		return
	end
	self.cure = nil
	if c.expired and self.state == guard.HOLDING then
		self:_suspend_hold("the cure's wait ran out")
	end
end

-- The cure's one resume did not land (#602 7.6): SUSPENDED once the hold has run out.
function G:_cure_resume_failed()
	local c = self.cure
	self.cure = nil
	self:_cancel("cure_wait")
	if c and c.expired and self.state == guard.HOLDING then
		self:_suspend_hold("the cure's resume did not land")
	end
end

-- A read in IDLE: a pending start the read shows (K44), adoption of the first read (3.8), and
-- the offer's end.
function G:_observe_idle(model)
	local now = self.now()
	local kind, key
	if self.offer then
		kind, key = self:_wanted()
		if kind ~= "sync" or (self.offer.key and key ~= self.offer.key) then
			self:_end_offer() -- a change of plan (7.4)
		end
	end
	local p = self.pending
	if p and now - p.at > self.c.PENDING_MAX_MS then
		self.log.debug("guard: a pending start nobody answered is forgotten")
		self.pending = nil
		p = nil
	end
	if p and shows_start(p.fields, model) then
		self:_arm_intent(p.origin, model.input, model.mode, self:_key_now(), "seen")
		return self:_note_picture(model)
	end
	if not self.adoptable then
		return
	end
	kind, key = self:_wanted()
	if kind == "unknown" then
		return
	end
	self.adoptable = false -- the first read with both known adopts, or nothing does (3.8 rule 1)
	if self.flap_ended then
		-- Section 9, amended 2026-12-04: after a release for a link that kept dropping (also when
		-- Leave it is over), only Control4's own next start keeps that link again.
		self.log.debug("guard: not adopted at the first read: the sync kept dropping; Control4's next start "
			.. "keeps it again")
		return
	end
	if p == nil and model.syncing == true and kind == "sync" and self:_wiring() ~= "in_line"
		and model.power ~= "powersave" and bridge_state(model) ~= "busy" then
		self.counts.adopted = self.counts.adopted + 1
		self:_arm_intent("adopted", model.input, model.mode, key, "adopted at the first read")
		self:_note_picture(model)
	end
end

-- 3.5's table, on every read of an armed, holding or suspended guard. Returns true when it released.
function G:_check_wanted()
	local intent = self.intent
	local kind, key = self:_wanted()
	if kind ~= "unknown" then
		self.unknown_since = nil
		self:_cancel("unknown")
	end
	if kind == "off" then
		return self:_release("room_off")
	elseif kind == "sync" then
		if intent.key ~= key then
			return self:_release("route") -- another source, or a plan has appeared: its own start replaces ours
		end
	elseif kind == "none" then
		if intent.key ~= nil then
			return self:_release("route")
		end
	else
		local now = self.now()
		if not self.unknown_since then
			self.unknown_since = now
			self:_arm("unknown", self.c.UNKNOWN_MS, self._on_unknown)
		elseif now - self.unknown_since >= self.c.UNKNOWN_MS then
			return self:_release("route")
		end
	end
	return false
end

function G:_on_unknown()
	if self.state ~= guard.IDLE then
		self:_check_wanted()
	end
end

-- A read that shows the box syncing ------------------------------------------------------------------------

-- Section 9 (#602): an armed read with a picture, by the link or by the picture's fields.
function G:_note_picture(model)
	local n = model.input or (self.intent and self.intent.input)
	if (n and input_status(model, n) == "linked") or has_picture(model) then
		self.picture_seen = true
	end
end

-- `uncounted` (#602 7.6): the cure's own return, a heal that counts nowhere.
function G:_on_syncing(model, uncounted)
	local intent = self.intent
	local now = self.now()
	local reseat = self.win_now ~= nil and self.win_now.kind == "reseat"
	if is_sync_mode(model.mode) then
		intent.mode = model.mode -- the mode follows the box while it syncs (D2); a guard write never corrects it
	end
	if not intent.input and model.input and not reseat then
		intent.input = model.input
	end
	self.busy_since = nil
	self:_cancel("busy")
	if self.state == guard.ARMED then
		if not reseat then
			self.sync_sig = specs_sig(model.specs) or self.sync_sig -- the away input's picture is not the sync's
		end
		self:_note_picture(model)
		if self.confirming then
			self:_confirm_step(now)
		end
		return
	end
	-- HOLDING or SUSPENDED and the box syncs again: its own auto-sync (S11) or our resume (3.3).
	local by_guard = self.landed_ok or self.resuming
	local was = self.state
	local count = by_guard and "resumed" or "healed"
	if not uncounted then
		self.counts[count] = self.counts[count] + 1
	end
	if self.cure then
		self.cure = nil -- the cure's one resume landed (7.6)
		self:_cancel("cure")
		self:_cancel("cure_wait")
	end
	-- Section 9: synced_at is this read; picture_seen starts again from it (a dark heal does not
	-- inherit the picture of the sync before it).
	self.synced_at, self.picture_seen = now, false
	self:_note_picture(model)
	self.confirm_try = by_guard and self.try_at or nil
	self.provisional = false
	self.confirming = true
	self.confirm_first, self.confirm_reads = now, 1
	intent.landed_at = now
	self.probation_until = now + self.c.PROBATION_MS
	self.win, self.blocking = nil, nil
	self.said_unsupported = false
	self.fast_active = false
	self.absent_since, self.link_ok_since = nil, nil
	self:_cancel("hold")
	self:_cancel("wait")
	self:_cancel("fast")
	local how = uncounted and "the cure's sync is back" or (by_guard and "resume landed" or "healed")
	self:_set_state(guard.ARMED, how)
	self.sync_sig = specs_sig(model.specs) or self.sync_sig
	self.log.info("guard: the box syncs again (%s, from %s)",
		uncounted and "the seat module's cure" or (by_guard and "our start" or "its own"), was)
end

function G:_confirm_step(now)
	self.confirm_reads = (self.confirm_reads or 0) + 1
	if not self.confirm_first then
		self.confirm_first = now
	end
	if self.confirm_reads >= 2 and now - self.confirm_first >= 1000
		and now - (self.intent.landed_at or now) >= self.c.CONFIRM_MS then
		self:_confirm(now)
	end
end

-- The resume is confirmed: syncing on two reads at least 1 s apart, CONFIRM_MS after landing (3.3).
function G:_confirm(now)
	self.confirming = false
	local was_interrupted = self.interrupted
	local secs = self.episode_since and math.floor((now - self.episode_since) / 1000 + 0.5) or 0
	self.interrupted = false
	if was_interrupted then
		self:_emit("interruption", "resumed")
	end
	self.counts.confirmed = self.counts.confirmed + 1
	-- #602 section 9: a resume that held is taken off the budget; failed tries stay on it.
	local try = self.confirm_try
	self.confirm_try = nil
	if try then
		for i, t in ipairs(self.try_times) do
			if t == try then
				table.remove(self.try_times, i)
				break
			end
		end
		-- ... and counts toward its own cap instead if the link drops again within FLAP_WINDOW_MS
		-- (amended 2026-12-04, AR8): decided at that drop (_note_drop).
		self.flap_from = now
	end
	self:_end_episode("resumed")
	self.tries, self.next_try_at, self.transient16 = 0, nil, 0
	self.landed_ok = false
	self.confirm_first, self.confirm_reads = nil, 0
	if was_interrupted then
		local co = self.coalesce
		co.count, co.last_s = co.count + 1, secs
		if not self.timers.coalesce then
			self:_arm("coalesce", self.c.COALESCE_MS, self._on_coalesce)
		end
	end
	self:_emit("rearmed")
end

function G:_on_coalesce()
	local co = self.coalesce
	if co.count > 0 then
		self:_say(string.format("Sync resumed %d time%s after HDMI changes (last %d s)", co.count,
			co.count == 1 and "" or "s", co.last_s))
	end
	co.count = 0
end

-- A read that shows the box not syncing (the ladder of 3.2) -------------------------------------------------

-- Busy is a gate, not a verdict, until it outlasts BUSY_RELEASE_MS (rung 1).
function G:_track_busy(model)
	if bridge_state(model) == "busy" then
		if not self.busy_since then
			self.busy_since = self.now()
			self:_arm("busy", self.c.BUSY_RELEASE_MS, self._on_busy)
		end
	else
		self.busy_since = nil
		self:_cancel("busy")
	end
end

function G:_on_busy()
	if (self.state == guard.HOLDING or self.state == guard.SUSPENDED) and self.busy_since
		and self.now() - self.busy_since >= self.c.BUSY_RELEASE_MS then
		self:_release("other_app")
	end
end

function G:_link_absent(model)
	local n = model.input or (self.intent and self.intent.input)
	if n and not_linked(input_status(model, n)) then
		return true
	end
	if self:_wiring() ~= "second_output" and type(model.output) == "table" and not_linked(model.output.status) then
		return true
	end
	return false
end

-- Section 9 (#602): rung 4's link clause. The selected input not linked is evidence of an HDMI
-- change only once this sync has had a picture, or while it is younger than LINK_GRACE_MS (a
-- start sent while the source still wakes keeps its evidence); for a sync that never had a
-- picture it is a condition, not a change (AF12). The output's clause is unchanged.
function G:_link_evidence(model)
	local n = model.input or (self.intent and self.intent.input)
	if n and not_linked(input_status(model, n)) then
		local young = self.synced_at ~= nil and self.now() - self.synced_at < self.c.LINK_GRACE_MS
		if self.picture_seen or young then
			return true
		end
	end
	if self:_wiring() ~= "second_output" and type(model.output) == "table" and not_linked(model.output.status) then
		return true
	end
	return false
end

-- The ladder (3.2). Returns { release = reason } or { evidence = "link" | "specs" | "bridge" | "reseat" }
-- or {} for an unexplained stop. Rung 2 ran before it; rung 1's busy clock was updated by the caller.
function G:_ladder(model, others_changed)
	local bs = bridge_state(model)
	if model.power == "powersave" or model.mode == "powersave" then
		local c = self.cure
		if c and c.resume == "due" and self.now() < (c.wait_until or 0) then
			return {} -- #602 7.6: the cure's sleep, its wake not landed yet; gate 2 waits for it
		end
		return { release = "power" } -- rung 0: never wake blind (S7)
	end
	if self.busy_since and self.now() - self.busy_since >= self.c.BUSY_RELEASE_MS then
		return { release = "other_app" } -- rung 1
	end
	if bs == "unauthorized" or bs == "uninitialized" or bs == "invalidgroup" then
		return { release = "bridge_lost" } -- rung 3
	end
	if self.win_now and self.win_now.kind == "reseat" then
		return { evidence = "reseat" } -- #602 7.6: the driver's own re-seat stopped it
	end
	if self:_link_evidence(model) then
		return { evidence = "link" } -- rung 4
	end
	if bs == "disconnected" or bs == "connecting" then
		return { evidence = "bridge" } -- rung 4: the box lost its stream (SB93 [assumed], S1)
	end
	local cur = specs_sig(model.specs)
	if self.sync_sig and cur and cur ~= self.sync_sig then
		return { evidence = "specs" } -- rung 5, even if the flap fell between two reads
	end
	if others_changed and not self.evidenced then
		return { release = "person" } -- rung 6 (build step 2): only a tie-break, never a veto of a resync
	end
	return {}
end

function G:_on_stop(model, others_changed)
	local now = self.now()
	self:_track_busy(model)
	local v = self:_ladder(model, others_changed)
	if v.release then
		return self:_release(v.release)
	end
	if self.state == guard.ARMED then
		self.counts.stops = self.counts.stops + 1
		if v.evidence then
			self:_enter_holding(true, v.evidence)
			return self:_hold_step(model)
		end
		if self.confirming or (self.probation_until and now < self.probation_until) then
			return self:_release("probation") -- D9: a person's stop right after a resume
		end
		self.counts.provisional = self.counts.provisional + 1
		return self:_enter_holding(false, nil)
	end
	if self.state == guard.HOLDING and self.provisional then
		if v.evidence then
			self:_classify(v.evidence, false)
			return self:_hold_step(model)
		end
		if bridge_state(model) == "busy" then
			return -- the verdict waits, silent, until busy ends or outlasts BUSY_RELEASE_MS
		end
		if now - (self.provisional_since or now) >= self.c.PROVISIONAL_MS then
			return self:_decide_provisional(model)
		end
		return
	end
	if v.evidence then
		self.evidenced = true
	end
	return self:_hold_step(model)
end

-- HOLDING: a stop was seen. `classified` false is the silent provisional hold of 3.2.
function G:_enter_holding(classified, cause)
	local from_confirming = self.confirming
	self.confirming = false
	self.confirm_first, self.confirm_reads = nil, 0
	self.landed_ok = false
	self.win, self.blocking = nil, nil
	self.provisional_since = self.now()
	self.evidenced, self.cause = false, nil
	self.fast_active = false
	self:_cancel("fast")
	self:_set_state(guard.HOLDING, classified and cause or "provisional")
	self.provisional = not classified
	if cause ~= "reseat" and cause ~= "cure" then
		self:_note_drop()
	end
	self:_start_episode(false)
	self:_arm("hold", self.c.HOLD_MS, self._on_hold)
	if classified then
		self:_classify(cause, from_confirming)
	end
end

-- Section 9, amended 2026-12-04 (AR8): a drop from ARMED. The confirmed resume before it did not
-- hold, and counts toward the cap, when this drop comes within FLAP_WINDOW_MS of its confirmation
-- and the sync it ends had the same contentSpecs as the one the drop before ended. A later drop
-- or a new picture format (frame-rate or HDR matching, a channel change) is a source's own resync.
function G:_note_drop()
	local now, sig = self.now(), self.sync_sig
	local from = self.flap_from
	if from and now - from <= self.c.FLAP_WINDOW_MS then
		if sig == self.drop_sig then
			self.resume_times[#self.resume_times + 1] = now
			self.log.debug("guard: the link dropped %d s after a confirmed resume: it did not hold (%d in %d min)",
				math.floor((now - from) / 1000 + 0.5), #prune(self.resume_times, now, self.c.FLAP_COUNT_MS),
				math.floor(self.c.FLAP_COUNT_MS / 60000 + 0.5))
		else
			self.log.debug("guard: the link dropped after a confirmed resume with a new picture format; not counted")
		end
	end
	self.flap_from, self.drop_sig = nil, sig
end

-- The hold is a resync (or, under the opt-in policy, an unexplained stop held as one): the
-- variable is set before the event (7.2, K29); an evidenced stop outside a confirm counts for
-- the storm (R15: inside CONFIRM_MS it is a failed try, not a storm).
function G:_classify(cause, from_confirming)
	self.provisional = false
	self.cause = cause
	self:_start_episode(true)
	if cause == "unexplained" then
		self.counts.held_unexplained = self.counts.held_unexplained + 1
	elseif cause == "cure" or cause == "reseat" then
		-- #602 7.6: the driver's own remedy stopped it; never counted for the storm.
		self.evidenced = true
		if cause == "reseat" then
			self.counts.reseat = self.counts.reseat + 1
		end
	else
		self.evidenced = true
		local rung = cause == "specs" and "rung5" or "rung4"
		self.counts[rung] = self.counts[rung] + 1
		if not from_confirming then
			self.stops[#self.stops + 1] = self.now()
		end
	end
	if not self.interrupted then
		self.interrupted = true
		self:_emit("interruption", "interrupted")
	end
	self.log.info("guard: sync ended; held as a resync (%s)", cause)
end

function G:_decide_provisional(model)
	if self:_policy() == "unless_stopped" then
		self:_classify("unexplained", false)
		return self:_hold_step(model)
	end
	return self:_release("unexplained")
end

-- The HOLD_MS timer: the view goes honest (3.3). A provisional hold nobody could decide (no read
-- came) is decided by the policy now.
function G:_on_hold()
	if self.state ~= guard.HOLDING then
		return
	end
	local c = self.cure
	if c and (c.phase == "open" or c.resume) then
		c.expired = true -- #602 7.6: the cure's window, or its one resume, decides
		return
	end
	if self.provisional then
		if self:_policy() ~= "unless_stopped" then
			return self:_release("unexplained")
		end
		self:_classify("unexplained", false)
	end
	self:_suspend_hold("hold expired")
end

function G:_suspend_hold(why)
	self:_set_state(guard.SUSPENDED, why)
	self.fast_active = true
	self:_arm("fast", self.c.SUSPENDED_FAST_MS, self._on_fast_end)
	self.confirming = false
end

-- The WAIT_MS timer: continuous link absence (3.4). A link that has just returned and has not
-- yet been stable is given the stable window to prove itself.
function G:_on_wait()
	if not (self.state == guard.HOLDING or self.state == guard.SUSPENDED) or not self.absent_since then
		return
	end
	if self.model and not self:_link_absent(self.model) then
		self:_arm("wait", self:_stable_ms() + 1000, self._on_wait)
		return
	end
	self:_release("wait", "link")
end

function G:_on_give_up()
	if not (self.state == guard.HOLDING or self.state == guard.SUSPENDED) or not self.episode_since then
		return
	end
	self:_release("wait", "giveup")
end

function G:_storm()
	self.stops = prune(self.stops, self.now(), self.c.STORM_WINDOW_MS)
	return #self.stops >= self.c.STORM_STOPS
end

function G:_stable_ms()
	return self:_storm() and self.c.STABLE_STORM_MS or self.c.STABLE_MS
end

-- The WAIT clock counts continuous link absence only; the link back for the stable window resets it.
function G:_track_link(model)
	local now = self.now()
	if self:_link_absent(model) then
		self.link_ok_since = nil
		if not self.absent_since then
			self.absent_since = now
			self:_arm("wait", self.c.WAIT_MS, self._on_wait)
		end
		return
	end
	self.link_ok_since = self.link_ok_since or now
	if self.absent_since and now - self.link_ok_since >= self:_stable_ms() then
		self.absent_since = nil
		self:_cancel("wait")
	end
end

-- Gates (3.5) ----------------------------------------------------------------------------------------------

local function gate(n, id, words)
	return { gate = n, id = id, words = words }
end

-- The first gate that does not hold on this read, or nil. Gates 8 and 9 and the queue's are
-- checked by the caller at the moment of the write. `at_once` (#602 7.6, the one resume after a
-- cure window that closed with no sync): the picture's gates 3 and 10 are skipped, since the sync
-- had none to wait for.
function G:_gates(model, at_once)
	local intent = self.intent
	local hdmi = hdmi_text(intent, model)
	if model.power ~= nil and model.power ~= "on" then
		return gate(2, "power", "Waiting for the box to wake")
	end
	if not at_once and (self:_link_absent(model) or (type(model.specs) == "table" and model.specs.none)) then
		return gate(3, "link", "Waiting for the signal on " .. hdmi)
	end
	if intent.input and model.input and model.input ~= intent.input then
		return gate(4, "input", "Waiting for " .. hdmi)
	end
	local w = self.win_now
	if w and w.kind == "reseat" and w.back and model.input ~= w.back then
		return gate(4, "input", "Waiting for HDMI " .. tostring(w.back)) -- #602 7.6: the re-seat's back input
	end
	local bs = bridge_state(model)
	if bs == "busy" then
		return gate(6, "busy", "Another app is syncing to " .. (model.area_name or "the box's area") .. "; waiting")
	end
	if bs ~= nil and bs ~= "connected" and bs ~= "streaming" then
		return gate(5, "bridge", "Waiting for the Hue Bridge")
	end
	if type(self.deps.takeover) == "function" then
		local ok, v = pcall(self.deps.takeover)
		if ok and v then
			return gate(6, "takeover", "Waiting for a take-over to finish")
		end
	end
	local mode = intent.mode
	if not at_once and ((mode == "music" and model.audio_supported == false)
		or ((mode == "video" or mode == "game") and model.video_supported == false)) then
		return gate(10, "unsupported", "Waiting for a signal the box can sync (" .. hdmi .. ")")
	end
	return nil
end

-- A queued write that opposes the start we are about to send (gate 7).
function G:_target_blocks()
	if type(self.deps.target) ~= "function" then
		return false
	end
	local ok, t = pcall(self.deps.target)
	if not ok or type(t) ~= "table" then
		return false
	end
	return stops_sync(t)
end

function G:_hold_step(model)
	self:_track_link(model)
	return self:_try_resume(model)
end

function G:_set_blocking(b)
	self.blocking = b
end

function G:_try_resume(model)
	if self.provisional then
		return
	end
	local now = self.now()
	local intent = self.intent
	local c = self.cure
	local at_once = c ~= nil and c.resume == "due" -- #602 7.6: one resume at once after the cure
	local blocked = self:_gates(model, at_once)
	if blocked then
		self.win = nil
		self:_set_blocking(blocked)
		if blocked.id == "unsupported" and not self.said_unsupported then
			self.said_unsupported = true
			self:_say(blocked.words)
		end
		return
	end
	local hdmi = hdmi_text(intent, model)
	local sig = specs_sig(model.specs) or "-"
	if not self.win or self.win.specs ~= sig then
		self.win = { since = now, specs = sig, reads = 1 }
	else
		self.win.reads = self.win.reads + 1
	end
	if not at_once and (self.win.reads < 2 or now - self.win.since < self:_stable_ms()) then
		return self:_set_blocking(gate(3, "settle", "Waiting for the picture to settle on " .. hdmi))
	end
	-- The moment of the write: gates 8, 7 and 9.
	local wkind, wkey = self:_wanted()
	if wkind == "off" then
		return self:_release("room_off")
	elseif (wkind == "sync" and intent.key ~= wkey) or (wkind == "none" and intent.key ~= nil) then
		return self:_release("route")
	elseif wkind == "unknown" then
		return self:_set_blocking(gate(8, "wanted", "Waiting to know where the room stands"))
	end
	if self.resuming then
		return self:_set_blocking(gate(9, "queue", "Starting sync again"))
	end
	if self.next_try_at and now < self.next_try_at then
		return self:_set_blocking(gate(9, "try", "Waiting to try again"))
	end
	if self:_target_blocks() then
		return self:_set_blocking(gate(7, "target", "Waiting for Control4's own change to the box"))
	end
	self.try_times = prune(self.try_times, now, self.c.BUDGET_WINDOW_MS)
	if #self.try_times >= self.c.BUDGET_TRIES then
		return self:_release("budget")
	end
	-- Section 9, amended 2026-12-04 (AR8): a link that drops again within FLAP_WINDOW_MS of every
	-- confirmed resume, with the same picture format.
	self.resume_times = prune(self.resume_times, now, self.c.FLAP_COUNT_MS)
	if #self.resume_times > self.c.FLAP_RESUMES then
		self.flap_ended = true
		return self:_release("budget", string.format("%d resumes that did not hold in %d s", #self.resume_times,
			math.floor(self.c.FLAP_COUNT_MS / 1000)))
	end
	self:_set_blocking(nil)
	if at_once then
		c.resume = "sent"
	end
	return self:_send_resume(model)
end

-- The resume write (3.6): one shape, { mode, syncActive = true }: no brightness or intensity (the
-- box keeps each mode's own, #603 3.5), no input, no hdmiActive, tagged so that `written` and
-- `landed` ignore it and tko.set never takes a code-16 refusal over.
function G:_send_resume(model)
	local intent = self.intent
	local mode = is_sync_mode(intent.mode) and intent.mode or mode_of(model) or "video"
	local fields = { mode = mode, syncActive = true }
	self.resuming = true
	self.wrote = true
	self.tries = self.tries + 1
	-- #602 7.6: a resume after the driver's own re-seat is no try of the budget's.
	if self.cause == "reseat" then
		self.try_at = nil
	else
		self.try_at = self.now()
		self.try_times[#self.try_times + 1] = self.try_at
	end
	self.counts.tries = self.counts.tries + 1
	self.attempt = self.attempt + 1
	local attempt = self.attempt
	self.log.info("guard: starting %s sync again on %s (try %d)", mode, hdmi_text(intent, model), self.tries)
	if type(self.deps.send) ~= "function" then
		return self:_on_answer(attempt, false, nil, "not sent", "no queue")
	end
	local ok, res, why = pcall(self.deps.send, fields, { kind = "guard" }, function(_, fine, m, w, detail)
		self:_run(false, self._on_answer, attempt, fine, m, w, detail)
	end)
	if not ok then
		return self:_on_answer(attempt, false, nil, "not sent", tostring(res))
	end
	if res == false then
		return self:_on_answer(attempt, false, nil, why == "refused" and "refused" or "not sent", why)
	end
end

local function delay_for(self, tries)
	local d = self.c.TRY_DELAYS_MS
	return d[math.min(tries + 1, #d)] or 30000
end

-- The queue's answer to a resume write (3.6, section 10). The delay of the next try counts from here.
function G:_on_answer(attempt, ok, model, why, detail)
	if attempt ~= self.attempt then
		return
	end
	self.resuming = false
	local now = self.now()
	local cure = self.cure ~= nil and self.cure.resume == "sent" -- #602 7.6: the one resume after a cure
	if ok == true then
		self.landed_ok = true
		self.next_try_at = now + delay_for(self, self.tries)
		if cure then
			local expired = self.cure.expired
			self.cure = nil
			self:_cancel("cure_wait")
			if expired and self.state == guard.HOLDING then
				self:_arm("hold", self.c.CONFIRM_MS, self._on_hold) -- the read that shows it comes at once
			end
		end
		return -- the read that shows syncing moves the guard to ARMED
	end
	if self.state ~= guard.HOLDING and self.state ~= guard.SUSPENDED then
		return
	end
	if why == "busy" then
		-- Code 16 is never taken over from a guard write (section 10); it is not a try of ours.
		self.tries = math.max(0, self.tries - 1)
		if self.try_at and self.try_times[#self.try_times] == self.try_at then
			self.try_times[#self.try_times] = nil
		end
		self.try_at = nil
		local bs = bridge_state(model) or bridge_state(self.model)
		if bs == "connected" or bs == "streaming" or bs == nil then
			self.transient16 = self.transient16 + 1
			if self.transient16 > self.c.TRANSIENT_16_MAX then
				return self:_release("backoff", "the box said another app is syncing (16)")
			end
			self.next_try_at = now + self.c.TRANSIENT_16_MS
		end
		if cure then
			self:_cure_resume_failed()
		end
		return
	end
	if why == "refused" then
		return self:_release("backoff", detail)
	end
	if why == "superseded" or why == "cancelled" then
		return
	end
	self.next_try_at = now + delay_for(self, self.tries) -- "not landed", "not sent": the backoff step
	if cure then
		self:_cure_resume_failed()
	end
end

-- Views, status, offers ----------------------------------------------------------------------------

function G:view(model)
	if type(model) ~= "table" then
		return model
	end
	local mode
	if self.state == guard.HOLDING and self.intent then
		mode = self.intent.mode
	elseif self.state == guard.IDLE and self.pending and self.pending.carry then
		mode = self.pending.carry -- K50: the window between a same-input start's enqueue and its PUT
	else
		return model
	end
	local v = {}
	for k, val in pairs(model) do
		v[k] = val
	end
	v.syncing = true
	if is_sync_mode(mode) then
		v.mode = mode
	end
	return v
end

function G:status()
	local now = self.now()
	local count = 0
	local last
	for _, e in ipairs(self.episodes) do
		if now - e.at < self.c.EPISODES_KEEP_MS then
			count = count + 1
			last = e
		end
	end
	local classified_hold = self.state == guard.HOLDING and not self.provisional
	local sync_text, status_text
	local hdmi = hdmi_text(self.intent, self.model)
	if classified_hold then
		if self.cause == "unexplained" then
			sync_text = "Paused: sync ended on " .. hdmi .. ", resuming"
			status_text = "Sync paused; resuming"
		elseif self.cause == "cure" then
			sync_text = "Paused: sync did not come back after the picture repair on " .. hdmi .. ", resuming"
			status_text = "Sync paused after the picture repair; resuming"
		else
			sync_text = "Paused: HDMI changed on " .. hdmi .. ", resuming"
			status_text = "Sync paused by an HDMI change; resuming"
		end
	end
	if (self.state == guard.SUSPENDED or classified_hold) and self.blocking then
		status_text = self.blocking.words
	end
	local intent
	if self.intent then
		intent = copy(self.intent)
	end
	return {
		state = self.state,
		interrupted = self.interrupted,
		keeping = self.state == guard.ARMED or self.state == guard.HOLDING,
		reason = self.reason,
		blocking = self.blocking and self.blocking.words or nil,
		blocking_gate = self.blocking and self.blocking.gate or nil,
		blocking_id = self.blocking and self.blocking.id or nil,
		offer = self.offer and self.offer.text or nil,
		offer_reason = self.offer and self.offer.reason or nil,
		attention = self.attention,
		counts = copy(self.counts),
		last = last and copy(last) or nil,
		interruptions_24h = count,
		transitions = copy(self.transitions),
		intent = intent,
		provisional = self.provisional,
		confirming = self.confirming,
		cause = self.cause,
		policy = self.policy_prev or "evidence",
		pending = self.pending ~= nil,
		kept = self.intent ~= nil,
		sync_text = sync_text,
		status_text = status_text,
		-- #602: "open" while a cure's stop is held silently, "closed" while the one resume after a
		-- cure window that closed with no sync is due or out; picture_seen and synced_at (section 9).
		cure = self.cure and self.cure.phase or nil,
		picture_seen = self.picture_seen,
		synced_at = self.synced_at,
	}
end

-- Resume Sync Now's check (7.4, 8): a plan exists. The click itself is the wiring's ordinary start.
function G:click()
	if self:_policy() == "off" then
		return false, "When Sync Ends By Itself is Leave it"
	end
	local kind = self:_wanted()
	if kind ~= "sync" then
		return false, "Control4 has no sync plan for this box right now"
	end
	return true
end

-- Adoption (3.8): `follow` skipped a start plan the box already shows, so a sync the Hue app or
-- linkAutoSync started on the plan's source is kept from now on (S17).
function G:adopt(origin, model)
	return self:_run(false, self._adopt, origin, model)
end

function G:_adopt(origin, model)
	model = model or self.model
	if self:_policy() == "off" or type(model) ~= "table" or model.syncing ~= true then
		return false
	end
	if model.power == "powersave" or bridge_state(model) == "busy" or self.pending then
		return false
	end
	local kind, key = self:_wanted()
	if kind ~= "sync" then
		return false
	end
	if self.state == guard.ARMED then
		if self.intent.key == key then
			return true
		end
		self:_release("route") -- the plan names another source, and the box shows it
	end
	if self.state ~= guard.IDLE then
		return false
	end
	-- Section 9, amended 2026-12-04: follow's skipped start plan is Control4's own start; after a
	-- release for a link that kept dropping, nothing else keeps that link again.
	if origin == "follow" then
		self:_flap_reset("a Control4 start")
	elseif self.flap_ended then
		self.log.debug("guard: not adopted for %s: the sync kept dropping; Control4's next start keeps it again",
			tostring(origin))
		return false
	end
	self.counts.adopted = self.counts.adopted + 1
	self:_arm_intent("adopted", model.input, model.mode, key, "adopted for " .. tostring(origin))
	self:_note_picture(model)
	return true
end

function G:reset(why)
	return self:_run(false, self._reset, why)
end

function G:_reset(why)
	why = why or "reset"
	if self.state ~= guard.IDLE then
		self:_release(why)
	end
	self.pending = nil
	self.offer, self.attention = nil, nil
	self.stops, self.try_times = {}, {}
	self:_flap_reset("a reset (" .. tostring(why) .. ")")
	self.coalesce.count = 0
	self:_cancel_all(false)
	self.attempt = self.attempt + 1
	self.resuming = false
	self.adoptable = true -- the new path starts clean (3.8 rule 1)
	self.others_prev = nil
	self.cure, self.win_seen, self.win_now = nil, nil, nil
end

function G:policy_changed()
	return self:_run(false, self._policy_changed)
end

function G:_policy_changed()
	if self:_policy() == "off" then
		self.pending = nil
		if self.state ~= guard.IDLE then
			self:_release("policy_off")
		end
		self:_end_offer()
	end
end

-- Diagnostics (8, 13.4): the state, the counts and the last transitions.
function G:describe()
	local s = self:status()
	local lines = {}
	local intent = s.intent
	lines[#lines + 1] = string.format("guard: %s, policy %s%s", s.state, s.policy,
		intent and string.format(", intent %s on %s (%s, key %s)", tostring(intent.mode),
			intent.input and ("HDMI " .. intent.input) or "an unknown input", tostring(intent.origin),
			tostring(intent.key)) or "")
	local c = s.counts
	lines[#lines + 1] = string.format(
		"guard: stops %d (rung 4: %d, rung 5: %d, provisional: %d, held unexplained: %d), tries %d, resumed %d "
			.. "(confirmed %d), healed %d, adopted %d, armed %d", c.stops, c.rung4, c.rung5, c.provisional,
		c.held_unexplained, c.tries, c.resumed, c.confirmed, c.healed, c.adopted, c.armed)
	lines[#lines + 1] = string.format("guard: cures held %d (back %d, closed with no sync %d), re-seat stops %d%s",
		c.cure, c.cure_back, c.cure_closed, c.reseat, s.cure and (", a cure " .. s.cure .. " now") or "")
	local names = {}
	for reason in pairs(c.releases) do
		names[#names + 1] = reason
	end
	table.sort(names)
	local parts = {}
	for _, reason in ipairs(names) do
		parts[#parts + 1] = reason .. " " .. c.releases[reason]
	end
	lines[#lines + 1] = "guard: releases " .. (#parts > 0 and table.concat(parts, ", ") or "none")
	-- #602 section 9, amended 2026-12-04: the two budgets, each in its own window.
	local now = self.now()
	lines[#lines + 1] = string.format("guard: budget: %d tries in the last %d min, %d confirmed resumes that did "
		.. "not hold in the last %d min%s", #prune(self.try_times, now, self.c.BUDGET_WINDOW_MS),
		math.floor(self.c.BUDGET_WINDOW_MS / 60000 + 0.5), #prune(self.resume_times, now, self.c.FLAP_COUNT_MS),
		math.floor(self.c.FLAP_COUNT_MS / 60000 + 0.5),
		self.flap_ended and "; released for a link that kept dropping" or "")
	for _, t in ipairs(s.transitions) do
		lines[#lines + 1] = string.format("guard: %s %s -> %s (%s)", os.date("%H:%M:%S", t.wall), t.from, t.to,
			tostring(t.why))
	end
	return lines
end

return guard
