-- Follow Room: what the followed room's power and source make the Hue Sync
-- Box do where Director's commands cannot say it (2.0 beta stage 3, #557):
-- docs/hdmi-sync-stage3-design.md §2 and §4, design hdmi-sync-design.md
-- §5.8, research docs/syncbox-wirings-research.md §4.2, §5 (W1 to W24) and
-- §7.2 to §7.4; #602, docs/syncbox-awake-design.md 3.1, 5.2, 8.1, 8.2 and
-- 8.4 (the box rests awake, the pre-flight, the session).
--
-- It turns the room's states (syncbox/room.lua) into intents for the box's
-- queue (syncbox/queue.lua: q:set(fields, tag), fields named as the box's
-- PUT /execution names them). It never sends anything itself, never moves
-- a Control4 room and never touches the receiver. It writes nothing for
-- what the box does by itself (W13, W14), but it is no longer blind to it
-- (#602, the owner's AQ3 and AQ5, which widen rule 2 of
-- docs/syncbox-resync-design.md): during a session the seat module
-- (syncbox/seat.lua) puts Control4's input back when something else moved
-- the box, and stops a sync Control4 did not ask for while the plan says
-- off or Do not sync. This module answers their questions: the session,
-- its target and the plan (f:session), and the route's own start again
-- (f:resume_now) when a move ended the sync. syncbox/guard.lua, the Resume
-- Guard, may resume a sync Control4 started, after evidence of an HDMI
-- change and under a plan that still says sync (#586): this module answers
-- its question too (f:wanted), and tells it when a start plan is skipped
-- because the box already shows it (deps.adopt). Director itself is never
-- corrected.
--
--   local f = follow.new{ queue, sources, box_id, wiring, model, online,
--                         peer_syncing, own_name, notify, log, adopt,
--                         preflight, start_plan, started }
--   f:set_room(room_id, name, opts)  the room followed (nil: none, W2; a
--                     deleted one, W4). Its next baseline is a baseline;
--                     opts.catch_up = true (a dealer's click) applies that
--                     baseline once instead.
--   f:baseline(state)  room.lua's on_baseline: remembered, nothing sent
--                     (W15: a driver restart changes nothing on the box)
--   f:changed(state, prev)  room.lua's on_change → at most one intent
--   f:wiring_changed(wiring)  after each read of the box (model.wiring);
--                     the first call of a run is a baseline. A change to the
--                     second output catches up once with the room's current
--                     state, said in Last Action (W22).
--   f:observe(model)  every good read (#602 8.2): a session's "start" turns
--                     "watching" at the first picture on its input
--   f:contact()       the box answers again after an outage (the poller's
--                     on_online): the room's current state applied once if
--                     it differs from the box's, never the missed sequence
--                     (W23; edge case I15's rule)
--   f:done(tag, ok, model, reason)  the queue's on_done(tag, ok, model, why)
--                     for follow's tags (follow.owns(tag)); why "busy" (or
--                     ok == "busy") is code 16, never retried (W10);
--                     "superseded", "cancelled" and "refused" leave nothing
--                     pending; any other failure is applied at contact (W23)
--   f:refresh()       forget the cached bindings upstream of the box (after a
--                     BINDING_CHANGE_ACTION, at OnPIP)
--   f:status()        the Status part about the followed room, or nil
--   f:wanted()        what the plan says about the followed room now, for the
--                     Resume Guard (design 3.5): kind, key. "sync" with the
--                     key "room:<source>:<kind>", "off" (an off plan), "none"
--                     (a leave plan, no room followed, or any wiring but a
--                     second output) or "unknown" (the room's state is not
--                     known yet, or reads unknown). Reads only.
--   f:resume_now([done])  the "Resume Sync Now" click, and the seat's
--                     put-back when a move ended the sync (#602 8.2): the
--                     plan's sync start again, an ordinary start (the
--                     take-over may serve it) -> true, or false and why (a
--                     text for Last Action). With `done`, done(ok, why) once
--                     when the start's write ends, or at once (true) when
--                     the box already shows it; never called when false is
--                     returned.
--   f:session()       #602 8.2 and 8.4, read only: { state, plan, selected,
--                     target, why, room }, as syncbox/av.lua's a:session()
--                     words them, for a receiver's second output:
--                       state  "off" (the followed room is off) | "start" (the
--                              room on, no read since its source was picked
--                              has shown a picture on the target input) |
--                              "watching" (one has; a Listen at once) |
--                              "unknown" (no room followed, W2: no session;
--                              no baseline yet; the room reads unknown; any
--                              other wiring)
--                       plan   "sync" | "no_sync" (a source set to Do not
--                              sync, or one that does not pass the box) |
--                              "off" | "unknown"
--                       selected  the input Control4 last wrote (a start's
--                              hdmiSource, programming's Select HDMI Input or
--                              Get Ready, f:selected): until the room's
--                              source changes, or the next Room On or Off
--                       target selected, else the Composer connection from
--                              the receiver's second output
--                              (sources:upstream().first_input, 8.1); why
--                              "selected" | "connection" | "no connection" |
--                              "several connections" (#609 SC20, SL9: more
--                              than one of the box's inputs has a provider in
--                              Composer, so none is the target)
--                       room   "on" | "off" | "bypass" (on, a source that does
--                              not pass the box) | "unknown"
--   f:selected(n)     programming's Select HDMI Input or Get Ready chose input
--                     n (the driver's deps.selected, 8.2)
--   f:connection_hint(short)  #609 SC20 (docs/syncbox-restore-design.md 5.8):
--                     on a receiver's second output with more than one of
--                     the box's HDMI inputs connected in Composer
--                     (sources:upstream().connected), "several HDMI
--                     connections" when `short` is true, else "the box has
--                     several connections in Composer (HDMI 1, HDMI 2)"; nil
--                     otherwise. Reads the cached bindings only.
--   f:stop()          a start waiting for its read is forgotten
--                     (OnDriverDestroyed)
--
-- What each wiring gets from here (research §7.2):
--   second output: everything (research §4.2): a Watch or Listen selection
--     that passes the receiver → wake and sync in the source's mode
--     (sources:mode_for); Room Off → stop syncing; a selection that does not
--     pass the box, or a source set to Do not sync → stop syncing (W17). The
--     box rests awake (#602 AD1, 3.1): nothing here puts it in power save.
--     Whether a selection passes is known only when Composer connects the
--     receiver's second output to the box (research §4.1 choice B): the
--     room's path must then name a device bound upstream.
--   behind a receiver and in line: nothing from here. Director's commands
--     drive and syncbox/av.lua takes the room's changes behind a receiver
--     (contract §3), provisional owner answer 2 (a Listen selection starts
--     music sync) included: its constant is av.LISTEN_BEHIND_RECEIVER, so
--     the answer stays a one-line change in one place.
--
-- The fields (contracts C4, stage 3 §1: execution only): a sync start is
-- { mode, syncActive = true }, with hdmiActive = true unless the box reads
-- on, and hdmiSource = "input<n>" when the receiver is bound to HDMI n and
-- the box is on another (so a box asleep on that input wakes there with no
-- hdmiSource, #602 5.2); with several of the box's inputs connected in
-- Composer there is no such n and no hdmiSource (#609 SC20: exactly one
-- connection gives a target, never the lowest of several, SL9); Room Off
-- and a source that leaves the box are
-- { syncActive = false } (#602 3.1: the At Room Off and When The Source
-- Leaves The Box properties are gone). No brightness or intensity: the
-- room session's levels are syncbox/levels.lua's (#603 3.2). An intent
-- the box already shows is not sent.
--
-- The pre-flight (#602 5.2): a sync start from rest (the box not syncing at
-- its last read, and the followed room off or not known before) waits for
-- the driver's fresh read (deps.preflight(go): go(model) once, with a read
-- no older than 2 s, or the last read after 3 s). A later change while it
-- waits takes its place (the latest wins); an off or leave plan ends it and
-- goes at once. The start is then worked out on that read and passes
-- deps.start_plan(fields, model, tag) (the seat module's s:start_plan,
-- 5.3): its fields are sent, and with after "seat" (SR3) the seat sends
-- the start itself with this module's tag, so its answer reaches f:done.
-- deps.started("follow") (keep-awake's a:started, 4.6) follows every start
-- queued. A change while syncing (a source change) goes at once.
--
-- W10's guard: two boxes of this project on one area would take each
-- other's stream over. No take-over is ever asked from here; a box busy
-- with another app's stream (code 16) is reported, not retried; and when
-- peer_syncing() names another box of this project syncing the same area
-- (stage 4's bridge messages, C5), no sync start is sent and Attention names
-- both boxes.
--
-- Deps: queue (required); sources (syncbox/sources.lua; without it Watch is
-- Video and Listen Music); box_id() the box's avswitch proxy id; wiring()
-- "in_line" | "behind_receiver" | "second_output" (default: the last
-- wiring_changed); model() the box's state model (syncbox/state.lua) or nil;
-- online() (default true); peer_syncing() → nil or the other box's name;
-- own_name(); notify(kind, text) with kind "last_action" or "attention";
-- log; adopt(origin) (default: nothing) called with "follow" when a sync
-- start plan is skipped because the box already shows it (#586: the guard
-- keeps a sync the Hue app or the box's own auto-sync started on the plan's
-- source); preflight, start_plan and started (#602, above; each optional).

local follow = {}

follow.TAG = "follow"
-- syncbox/queue.lua's `why` for a write that needs nothing at contact (W23):
-- a later q:set replaced it, q:clear dropped it (a wiring change), or the
-- box refused it (the same PUT gets the same answer). "not landed" and
-- "not sent" leave it pending.
follow.SETTLED_REASONS = { superseded = true, cancelled = true, refused = true }

local F = {}
F.__index = F

function follow.owns(tag)
	return type(tag) == "string" and tag:sub(1, #follow.TAG + 1) == follow.TAG .. ":"
end

function follow.new(deps)
	deps = deps or {}
	if type(deps.queue) ~= "table" or type(deps.queue.set) ~= "function" then
		error("follow.new: a queue with a set function is required", 2)
	end
	local f = setmetatable({}, F)
	f.queue = deps.queue
	f.sources = deps.sources
	f.log = deps.log or require("common.log")
	f.box_id = deps.box_id or function() return nil end
	f.wiring = deps.wiring or function() return f.wiring_seen end
	f.model = deps.model or function() return nil end
	f.online = deps.online or function() return true end
	f.peer_syncing = deps.peer_syncing or function() return nil end
	f.own_name = deps.own_name or function() return "this sync box" end
	f.notify_fn = deps.notify or function() end
	f.adopt_fn = deps.adopt or function() end
	f.preflight_fn = deps.preflight
	f.start_plan_fn = deps.start_plan
	f.started_fn = deps.started
	f.room_id, f.room_name = nil, nil
	f.room_state = nil      -- the latest state of the followed room
	f.based = false         -- its baseline came
	f.catch_up_next = false
	f.wiring_seen = nil
	f.pending = false       -- W23: something was not delivered
	f.said_no_sound = false -- W18: said once
	f.up = nil              -- cached sources:upstream(box_id())
	f.memo = nil            -- { key, mode }: the source's mode f:wanted remembers
	f.pf = nil              -- #602 5.2: a start waiting for the pre-flight's read
	f.chosen = nil          -- #602 8.2: the input Control4 last wrote
	f.pic_on = false        -- #602 8.2: a read has shown a picture since the source was picked
	return f
end

local function safe(self, fn, ...)
	local ok, a, b = pcall(fn, ...)
	if not ok then
		self.log.warn("Sync box: Follow Room: %s", tostring(a))
		return nil
	end
	return a, b
end

local function copy(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = v
	end
	return out
end

local function input_number(v)
	if type(v) == "string" then
		local d = v:match("^input([1-4])$")
		return d and tonumber(d) or nil
	end
	return nil
end

-- The state model's picture (#602 5.3): model.picture, else non-zero specs
-- with videoSyncSupported true.
local function picture(model)
	if model.picture ~= nil then
		return model.picture == true
	end
	return type(model.specs) == "table" and model.specs.none == false and model.video_supported == true
end

function F:notify(kind, text)
	if text then
		safe(self, self.notify_fn, kind, text)
	end
end

function F:room_label()
	return self.room_name or string.format("room %d", self.room_id or 0)
end

function F:source_name(id)
	if self.sources and id then
		local d = safe(self, self.sources.describe, self.sources, id)
		if d and d.name then
			return d.name
		end
	end
	return string.format("device %s", tostring(id))
end

-- Cached until refresh(); not cached while the box's id is not known yet.
function F:upstream()
	if self.up == nil and self.sources then
		local box = safe(self, self.box_id)
		if box then
			self.up = safe(self, self.sources.upstream, self.sources, box) or false
		end
	end
	return self.up or nil
end

function F:refresh()
	self.up = nil
	self.memo = nil
end

-- true when the room's path names a device bound upstream of the box; nil
-- when that cannot be told (nothing bound upstream: research §4.1 choice A,
-- or an empty path).
function F:passes(st)
	local up = self:upstream()
	if not up or next(up.ids) == nil then
		return nil
	end
	local path = st.kind == "listen" and st.audio_path or st.video_path
	if not path or #path == 0 then
		return nil
	end
	for _, id in ipairs(path) do
		if up.ids[id] then
			return true
		end
	end
	return false
end

-- #602 3.1: Room Off and a source that leaves the box stop syncing; the box
-- stays awake.
local STOP = { syncActive = false }

function F:mode_of(st, wiring)
	if self.sources then
		local mode = safe(self, self.sources.mode_for, self.sources, st, wiring)
		if mode then
			return mode
		end
	end
	return st.kind == "listen" and "music" or "video"
end

-- The sync start for `mode` against the box's model `m` (the last read when
-- not given).
function F:sync_fields(mode, m)
	local fields = { mode = mode, syncActive = true }
	if m == nil then
		m = safe(self, self.model)
	end
	if not m or m.power ~= "on" then
		fields.hdmiActive = true
	end
	local up = self:upstream()
	local n = up and up.first_input
	if n and (not m or m.input ~= n) then
		fields.hdmiSource = "input" .. n
	end
	return fields
end

-- What the second-output plan does for `st`: "off", "leave" (a source set to
-- Do not sync, or one that does not pass the box) or "sync"; the sync mode;
-- and for a leave why ("none" or "passes"). With `cached` the source's mode
-- is the one f:wanted remembers (see F:_mode_cached).
function F:_decide(st, cached)
	if st.kind == "off" then
		return "off"
	end
	local mode
	if cached then
		mode = self:_mode_cached(st)
	else
		mode = self:mode_of(st, "second_output")
	end
	if mode == "none" then
		return "leave", nil, "none"
	end
	if self:passes(st) == false then
		return "leave", nil, "passes"
	end
	return "sync", mode
end

-- f:wanted runs at every read of the box (the guard), and a source's mode can
-- cost a C4:GetDevices call (sources:mode_for describes the device when
-- nothing is set), so it is remembered while the room's selection and the
-- source's own setting stay the same, until refresh() (OnPIP, a binding
-- change), set_room or a new room; a sources object that cannot tell its
-- setting is asked every time.
function F:_mode_cached(st)
	local s, key = self.sources, nil
	if type(s) == "table" and type(s.setting) == "function" then
		local ok, set = pcall(s.setting, s, st.selected)
		if ok then
			key = table.concat({ tostring(st.selected), tostring(st.kind), tostring(set) }, "|")
		end
	end
	if key and self.memo and self.memo.key == key then
		return self.memo.mode
	end
	local mode = self:mode_of(st, "second_output")
	self.memo = key and { key = key, mode = mode } or nil
	return mode
end

-- Second output: the whole plan (research §4.2). → fields, text, what, mode
function F:plan_second_output(st, m)
	local room = self:room_label()
	local what, mode, why = self:_decide(st)
	if what == "off" then
		return copy(STOP), string.format("%s off: sync stopped", room), "off"
	end
	local name = self:source_name(st.selected)
	if what == "leave" then
		if why == "none" then
			return copy(STOP), string.format("%s on %s (Do not sync): sync stopped", room, name), "leave"
		end
		return copy(STOP), string.format("%s on %s, which does not pass the box: sync stopped", room, name), "leave"
	end
	return self:sync_fields(mode, m), string.format("%s on %s: syncing %s", room, name, mode), "sync", mode
end

-- Whether the box's model already shows `fields`.
local function differs(fields, m)
	if not m then
		return true
	end
	if fields.syncActive == false then
		return m.syncing == true
	end
	if m.syncing ~= true or m.mode ~= fields.mode or m.power ~= "on" then
		return true
	end
	return fields.hdmiSource ~= nil
end
follow.differs = differs

function F:plan(st, m)
	if not st or st.kind == "unknown" then
		return nil
	end
	if safe(self, self.wiring) == "second_output" then
		return self:plan_second_output(st, m)
	end
	return nil   -- in line and behind a receiver: Director's commands and av.lua (contracts C4, stage 3 §3)
end

-- #602 5.2, 5.3: the start's fields through the seat module's plan. → fields, after. Under SR3
-- the seat sends the start with `tag` and answers `cb` (else f:done, as the queue's on_done
-- would for this tag).
function F:_plan_start(fields, m, tag, cb)
	if type(self.start_plan_fn) ~= "function" then
		return fields, nil
	end
	cb = cb or function(t, ok, model, why)
		self:done(t, ok, model, why)
	end
	local ok, planned, after = pcall(self.start_plan_fn, copy(fields), m, tag, cb)
	if not ok then
		self.log.warn("Sync box: Follow Room: the start's plan failed (%s); the start goes as it is", tostring(planned))
		return fields, nil
	end
	if type(planned) ~= "table" then
		return fields, nil
	end
	return planned, after
end

function F:_started()
	if type(self.started_fn) == "function" then
		safe(self, self.started_fn, "follow")
	end
end

-- Sends the plan unless the box already shows it. → true when an intent
-- went to the queue. `cb` (optional) hears the start's answer instead of the
-- queue's on_done.
function F:_send(fields, text, what, mode, prefix, m, cb)
	if m == nil then
		m = safe(self, self.model)
	end
	if not differs(fields, m) then
		if what == "sync" then
			-- The box already shows the sync this plan wants (the Hue app, or the box's own
			-- auto-sync, started it): nothing to send, and the guard keeps it from now on (3.8).
			safe(self, self.adopt_fn, "follow")
		end
		return false
	end
	if not safe(self, self.online) then
		self.pending = true
		self:notify("last_action", string.format("%s%s, once the box answers again", prefix or "", text))
		return false
	end
	local tag = string.format("%s:%s%s", follow.TAG, what, mode and (":" .. mode) or "")
	local after
	if what == "sync" then
		local n = input_number(fields.hdmiSource)
		if n then
			self.chosen = n -- #602 8.2: a start's hdmiSource is Control4's selection
		end
		fields, after = self:_plan_start(fields, m, tag)
	end
	local ok, queued
	if after == "seat" then
		-- SR3 (#602 5.3): the seat sends the start with this tag; the wake, if any, goes here.
		ok, queued = true, true
		if next(fields) ~= nil then
			ok, queued = pcall(self.queue.set, self.queue, fields, follow.TAG .. ":wake")
		end
	else
		ok, queued = pcall(self.queue.set, self.queue, fields, tag, cb)
	end
	if not ok or queued == false then
		self.log.warn("Sync box: Follow Room could not queue %s: %s", tag, tostring(ok and "refused" or queued))
		return false
	end
	self:notify("last_action", (prefix or "") .. text)
	if what == "sync" then
		self:_started()
	end
	return true
end

-- #602 5.2: a sync start from rest waits for the pre-flight's read.
local function from_rest(m, prev)
	if type(m) == "table" and m.syncing == true then
		return false
	end
	return prev == nil or prev.kind == "off" or prev.kind == "unknown"
end

function F:_preflown(pf, model)
	if self.pf ~= pf then
		return false -- ended by an off or leave plan, or by f:stop
	end
	self.pf = nil
	if type(model) ~= "table" then
		model = safe(self, self.model)
	end
	local fields, text, what, mode = self:plan(pf.st, model)
	if not fields then
		return false
	end
	pf.result = self:_send(fields, text, what, mode, pf.prefix, model)
	return pf.result
end

-- The plan for `st`, sent unless the box already shows it. `prefix` opens the
-- Last Action text; `prev` is the room's state before `st` (nil: not known).
-- → true when an intent went to the queue, or waits for the pre-flight.
function F:act(st, prefix, prev)
	local fields, text, what, mode = self:plan(st)
	if not fields then
		return false
	end
	if what ~= "sync" then
		self.pf = nil -- 5.2 step 6: the off or leave plan supersedes a start waiting for its read
		return self:_send(fields, text, what, mode, prefix)
	end
	local peer = safe(self, self.peer_syncing)
	if peer then
		local own = safe(self, self.own_name) or "this sync box"
		self:notify("attention", string.format("%s and %s sync the same entertainment area: %s did not start "
			.. "syncing, so neither takes the other's stream", own, tostring(peer), own))
		return false
	end
	if self.pf then
		self.pf.st, self.pf.prefix = st, prefix -- the latest change takes the waiting start's place
		return true
	end
	local m = safe(self, self.model)
	if type(self.preflight_fn) == "function" and from_rest(m, prev) then
		local pf = { st = st, prefix = prefix }
		self.pf = pf
		local ok, err = pcall(self.preflight_fn, function(model)
			self:_preflown(pf, model)
		end)
		if not ok then
			self.log.warn("Sync box: Follow Room: the pre-flight failed (%s); the start goes on the last read",
				tostring(err))
			self:_preflown(pf, m)
		end
		if pf.result ~= nil then
			return pf.result -- the read was fresh: it went at once
		end
		return self.pf == pf
	end
	return self:_send(fields, text, what, mode, prefix, m)
end

-- #602 8.2: a new source (or Room On or Off) is a new route: a selection
-- made during the last one, or at rest, ends, and no picture is seen yet.
function F:_new_route()
	self.chosen, self.pic_on = nil, false
end

function F:set_room(room_id, name, opts)
	if room_id ~= self.room_id then
		self.room_state, self.based, self.memo = nil, false, nil
		self.pf = nil
		self:_new_route()
	end
	self.room_id, self.room_name = room_id, name
	self.catch_up_next = room_id ~= nil and opts ~= nil and opts.catch_up == true
end

function F:baseline(st)
	if not self.room_id or not st or st.room_id ~= self.room_id then
		return false
	end
	self.room_state, self.based = st, true
	if self.sources and st.selected and st.selected ~= 0 then
		safe(self, self.sources.saw, self.sources, st.selected)
	end
	if self.catch_up_next then
		self.catch_up_next = false
		return self:act(st, "Follow Room changed: ")
	end
	return false
end

function F:changed(st, prev)
	if not self.room_id or not st or st.room_id ~= self.room_id then
		return false
	end
	local before = self.room_state or prev
	self.room_state = st
	if not before or before.selected ~= st.selected or before.kind ~= st.kind then
		self:_new_route()
	end
	if self.sources and st.selected and st.selected ~= 0 then
		safe(self, self.sources.saw, self.sources, st.selected)
	end
	if not self.based then
		self.based = true   -- no baseline came first: this one is the baseline
		return false
	end
	return self:act(st, nil, before)
end

function F:wiring_changed(wiring)
	local prev = self.wiring_seen
	self.wiring_seen = wiring
	if prev == nil or prev == wiring then
		return false
	end
	self.pf = nil
	self:_new_route() -- W22, #602 AC20: the target is derived again
	if wiring == "second_output" and self.room_id and self.based and self.room_state then
		return self:act(self.room_state, "The box is now on a receiver's second output; ")
	end
	return false
end

function F:contact()
	if not self.pending then
		return false
	end
	self.pending = false
	if not self.room_id or not self.based or not self.room_state then
		return false
	end
	return self:act(self.room_state, "When the box answered again: ")
end

function F:done(tag, ok, model, reason)
	if not follow.owns(tag) then
		return false
	end
	if ok == true then
		self.pending = false
		if tag:find(":music", 1, true) then
			self.said_no_sound = false
		end
		return true
	end
	if ok == "busy" or reason == "busy" then
		-- Code 16: another app streams to the area. Never retried, never taken over (W10).
		self:notify("attention", string.format("%s did not start syncing: another app streams to its "
			.. "entertainment area", safe(self, self.own_name) or "this sync box"))
		return true
	end
	if follow.SETTLED_REASONS[reason] then
		return true   -- a later intent replaced it, the wiring changed, or the box would refuse it again
	end
	self.pending = true
	local online = safe(self, self.online)
	if online and tag:find(":music", 1, true) and type(model) == "table" and model.syncing ~= true
		and not self.said_no_sound then
		self.said_no_sound = true
		self:notify("last_action", "No sound on the second output: music sync did not start")
	end
	return true
end

-- What the plan says about the followed room now (design 3.5). Reads only.
function F:wanted()
	if safe(self, self.wiring) ~= "second_output" or not self.room_id then
		return "none"
	end
	local st = self.room_state
	if not self.based or not st or st.kind == "unknown" then
		return "unknown"
	end
	local what = self:_decide(st, true)
	if what == "off" then
		return "off"
	elseif what == "leave" then
		return "none"
	end
	return "sync", string.format("room:%s:%s", tostring(st.selected), tostring(st.kind))
end

-- #602 8.1, 8.2: the put-back's target. -> n, why. #609 SC20: several
-- connections give none (sources:upstream() names no first_input then).
function F:_target()
	if self.chosen then
		return self.chosen, "selected"
	end
	local up = self:upstream()
	if up and up.first_input then
		return up.first_input, "connection"
	end
	if up and type(up.connected) == "table" and #up.connected > 1 then
		return nil, "several connections"
	end
	return nil, "no connection"
end

-- #609 SC20 (5.8): the Status part (short) or the log line (long) while
-- more than one of the box's inputs is connected on a second output.
function F:connection_hint(short)
	if safe(self, self.wiring) ~= "second_output" then
		return nil
	end
	local up = self:upstream()
	local list = up and up.connected
	if type(list) ~= "table" or #list < 2 then
		return nil
	end
	if short then
		return "several HDMI connections"
	end
	local inputs = {}
	for i, n in ipairs(list) do
		inputs[i] = "HDMI " .. tostring(n)
	end
	return string.format("the box has several connections in Composer (%s)", table.concat(inputs, ", "))
end

function F:observe(model)
	if type(model) ~= "table" or self.pic_on then
		return
	end
	local st = self.room_state
	if not st or st.kind ~= "watch" then
		return
	end
	local n = self:_target()
	if (n == nil or model.input == n) and picture(model) then
		self.pic_on = true
	end
end

function F:selected(n)
	n = type(n) == "number" and n == math.floor(n) and n >= 1 and n <= 4 and n or nil
	if n then
		self.chosen = n
	end
end

-- The session of #602 8.2 and 8.4 (the header). Reads only.
function F:session()
	local out = { state = "unknown", plan = "unknown", room = "unknown", selected = self.chosen }
	if safe(self, self.wiring) ~= "second_output" then
		return out -- av.lua's session
	end
	out.target, out.why = self:_target()
	local st = self.room_state
	if not self.room_id or not self.based or not st or st.kind == "unknown" then
		return out -- W2 (no room followed: no session, no plan), or no state yet
	end
	if st.kind == "off" then
		out.state, out.plan, out.room = "off", "off", "off"
		return out
	end
	local what, _, why = self:_decide(st, true)
	out.plan = what == "sync" and "sync" or "no_sync"
	out.room = why == "passes" and "bypass" or "on"
	out.state = (st.kind == "listen" or self.pic_on) and "watching" or "start"
	return out
end

function F:stop()
	self.pf = nil
end

follow.RESUME = {
	not_second_output = "this box is not on a receiver's second output",
	no_room = "no room is followed",
	unknown = "the followed room's source is not known yet",
	off = "the room is off",
	none = "Control4 has no sync planned for this source",
	peer = "another sync box of this project syncs this entertainment area",
	offline = "the box is not answering",
	refused = "the box's queue did not take the start",
}

-- "Resume Sync Now": the plan's sync start again (design 3.6), sent as Follow
-- Room sends it, so the take-over may serve it and the guard arms on landing.
-- A box that already shows the sync is adopted instead, with nothing sent.
-- -> true, or false and why.
function F:resume_now(done)
	if safe(self, self.wiring) ~= "second_output" then
		return false, follow.RESUME.not_second_output
	end
	if not self.room_id then
		return false, follow.RESUME.no_room
	end
	local st = self.room_state
	if not self.based or not st or st.kind == "unknown" then
		return false, follow.RESUME.unknown
	end
	local m = safe(self, self.model)
	local fields, text, what, mode = self:plan_second_output(st, m)
	if what ~= "sync" then
		return false, what == "off" and follow.RESUME.off or follow.RESUME.none
	end
	-- #602 8.2: the start names the put-back's target, the input Control4 last selected
	-- (programming's Select HDMI Input, Get Ready) before the Composer connection's.
	local target = self:_target()
	if target and type(m) == "table" and m.input == target then
		fields.hdmiSource = nil
	elseif target then
		fields.hdmiSource = "input" .. target
	end
	if safe(self, self.peer_syncing) then
		return false, follow.RESUME.peer
	end
	if not differs(fields, m) then
		safe(self, self.adopt_fn, "follow")
		if type(done) == "function" then
			safe(self, done, true)
		end
		return true
	end
	if not safe(self, self.online) then
		return false, follow.RESUME.offline
	end
	local cb
	if type(done) == "function" then
		cb = function(t, ok, model, why)
			self:done(t, ok, model, why)
			safe(self, done, ok == true, why)
		end
	end
	local tag = string.format("%s:%s%s", follow.TAG, what, mode and (":" .. mode) or "")
	local n = input_number(fields.hdmiSource)
	if n then
		self.chosen = n
	end
	local after
	fields, after = self:_plan_start(fields, m, tag, cb)
	local ok, queued
	if after == "seat" then
		ok, queued = true, true
		if next(fields) ~= nil then
			ok, queued = pcall(self.queue.set, self.queue, fields, follow.TAG .. ":wake")
		end
	else
		ok, queued = pcall(self.queue.set, self.queue, fields, tag, cb)
	end
	if not ok or queued == false then
		self.log.warn("Sync box: Follow Room could not queue %s: %s", tag, tostring(ok and "refused" or queued))
		return false, follow.RESUME.refused
	end
	self:notify("last_action", "Resume Sync Now: " .. text)
	self:_started()
	return true
end

local KIND_TEXT = { watch = "watching", listen = "listening to" }

function F:status()
	local wiring = safe(self, self.wiring)
	if not self.room_id then
		if wiring == "second_output" then
			return "Follows no room: the box runs on its own settings"
		end
		return nil
	end
	local st = self.room_state
	if not st or st.kind == "unknown" then
		return string.format("Follows %s", self:room_label())
	end
	if st.kind == "off" then
		return string.format("Follows %s (off)", self:room_label())
	end
	return string.format("Follows %s (%s %s)", self:room_label(), KIND_TEXT[st.kind], self:source_name(st.selected))
end

return follow
