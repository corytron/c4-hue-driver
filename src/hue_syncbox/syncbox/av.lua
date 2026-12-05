-- The box's AV switch proxy (5001) and what its commands do to the box
-- (#557, docs/hdmi-sync-stage3-design.md §1 and §3, contracts C4 in
-- docs/hdmi-sync-contracts.md, design docs/hdmi-sync-design.md §5.2, §5.3
-- and §5.8; #602, docs/syncbox-awake-design.md 3.1, 5.2, 8.1, 8.2 and 8.4):
-- Director routes, this module turns each command into writes for
-- syncbox/queue.lua and answers the proxy only once a read of the box shows
-- the write done. The box rests awake (#602 AD1): no command here puts it
-- in power save, and no write of this module carries mode powersave,
-- hdmiActive false or toggleHdmiActive (the one power save of the driver is
-- the seat module's cure, syncbox/seat.lua, 7.4).
--
--   local a = av.new{ queue, state_now, wiring_now, sources, room, notify,
--                     last_action, properties, period, timer, now, log,
--                     preflight, start_plan, started }
--   a:received(command, params)  a command from the proxy (ReceivedFromProxy
--                    on 5001): true when it is the AV switch's (acted on,
--                    noted or ignored as C4 says), false for anything else
--   a:confirm(model) every good read: the queue checks its writes against
--                    it (q:observe), the proxy hears ON, OFF and
--                    INPUT_OUTPUT_CHANGED for the commands it shows done, and
--                    the session notes a picture on the route's input
--   a:room_changed(state, prev)  the followed room changed (syncbox/room.lua's
--                    on_change; not its baseline): behind a receiver the
--                    sync mode follows the room's source, and the input is
--                    named again when a read shows the box on another (8.1)
--   a:reset()        forget the routes, a pending source-leaves, a start
--                    waiting for its read and the session (a wiring change,
--                    a restart of the routing, Forget Pairing)
--   a:stop()         OnDriverDestroyed: no timer left, a waiting start
--                    forgotten without its callbacks
--   a:bound_inputs() the box inputs Composer binds (BINDING_CHANGE_ACTION)
--   a:routes()       { video = n, audio = n }: the inputs Director routes
--   a:wanted()       what Control4 plans for the box, the Resume Guard's
--                    question (#586, docs/syncbox-resync-design.md 3.5):
--                    kind, key. "sync" with a key (in line: "input<n>" for
--                    the route's input; behind a receiver: "room:<source>:
--                    <kind>" for the followed room's source), "off" (the
--                    room is off), "none" (no route, a source set to Do not
--                    sync, a Watch with the box not on the path, a Listen
--                    answered "leave", or a second output: follow.lua's) or
--                    "unknown" (behind a receiver, no room state yet). Reads
--                    only, never a write.
--   a:resume_now([done])  the "Resume Sync Now" click (design 3.6), and the
--                    seat module's put-back when a move ended the sync (#602
--                    8.2): the route's own sync start again, on Control4's
--                    input (the target, below), an ordinary start (the
--                    take-over may serve it), no proxy notification -> true,
--                    or false and why (a text for Last Action). With `done`,
--                    done(ok, why) once when that start's write ends (ok true
--                    when a read shows it); never called when false is
--                    returned.
--   a:session()      #602 8.2 and 8.4, read only: { state, plan, selected,
--                    target, why, room } (below)
--   a:selected(n)    programming's Select HDMI Input or Get Ready chose input
--                    n (the driver's deps.selected, 8.2): the put-back's
--                    target, in a session until the route changes, at rest
--                    until the next Room On or Off
--
-- The session (#602 8.2, 8.4; docs/syncbox-awake-design.md 16.2):
--   state    "start" (a route through the box, no read since it began has
--            shown a picture on its input) | "watching" (one has; behind a
--            receiver a Listen session is "watching" at once) | "rest" (no
--            route: ON with no SET_INPUT yet, or a source that left the box)
--            | "off" (only after Director's OFF in line, or the followed
--            room off behind a receiver) | "unknown" (after a restart or a
--            reset, until Director routes again, W23; a second output,
--            follow.lua's)
--   plan     "sync" | "no_sync" (the route's source is Do not sync, or the
--            room watches a source that leaves the box, which Control4 told
--            with its leave plan) | "off" | "unknown": Control4's plan,
--            "off" and "no_sync" only when positively known. Behind a
--            receiver from the room's state as wanted() reads it, never from
--            Director's OFF alone: a room that listens while Listen syncs
--            behind the receiver is "sync"
--   selected the input Control4 last wrote: Director's SET_INPUT, a start's
--            hdmiSource, programming's Select HDMI Input or Get Ready
--            (a:selected); in a session until the route changes, at rest
--            until the next Room On or Off; nil otherwise
--   target   selected, else Control4's input of 8.1: the route's input while
--            routed; behind a receiver the one input Composer connects to
--            the receiver (a:bound_inputs) when exactly one; else nil
--   why      "selected" | "route" | "connection", or for a nil target "no
--            route" | "no connection" | "several connections"
--   room     "on" | "off" | "bypass" (on, watching a source that skips the
--            box) | "unknown": keep-awake's room() (4.4, R5), for the driver
--
-- deps:
--   queue        syncbox/queue.lua's (through the driver's take-over view)
--   state_now()  the last good read's model (syncbox/poller.lua
--                p:last_model()); nil before the first
--   wiring_now() "in_line" | "behind_receiver" | "second_output" (the
--                model's wiring, design 5.8); nil reads the model's, else
--                in line
--   sources      syncbox/sources.lua's: s:mode_for(selection, wiring, input)
--                with the room's state as the selection ({ selected, kind },
--                so Listen reads as Listen) -> "video" | "game" | "music" |
--                "none" (also the property's words, any case, or a table
--                with .mode); nil or "automatic" falls back to Listen ->
--                Music, else Video
--   room         syncbox/room.lua's (its :state() or .state), or a function
--                returning the room state { power, selected, kind = "watch"
--                | "listen" | "off", ... }
--   notify(command, params)  to the proxy: C4:SendToProxy(5001, ...), which
--                sends a NOTIFY for a binding of 1000 or more [verified: SDK
--                docs-driverworks-api 25_proxy/_6-SendToProxy.md]
--   last_action(text)        Last Action
--   properties   a function(name) or the Properties table: HDMI n Sync Mode
--                (contracts C1.4; At Room Off and When The Source Leaves
--                The Box are gone, #602 3.2)
--   period(n, mode)  optional (stage 4): { intensity, brightness } for a sync
--                start; stage 3 leaves both as the box has them (§1)
--   preflight(go)    optional, the driver's (#602 5.2; av.waiter below):
--                go(model) once, with a read no older than FRESH_MS, or the
--                last read after PREFLIGHT_MAX_MS. Without it a start goes at
--                once on state_now()
--   start_plan(fields, model, tag, cb) -> fields, after   optional, the seat
--                module's s:start_plan (#602 5.2, 5.3): the start's merged
--                fields and the read it is planned on; `after` "cure" (SR0:
--                the seat cures on its own verdict once the start lands) or
--                "seat" (SR3: the fields shrink to the wake or nothing, and
--                the seat sends the start itself, with `tag` and `cb`, the
--                start's own, so the guard arms on its landing). Asked only
--                for a write set that starts a sync. A failure or a nil
--                answer keeps the fields as they are
--   started(origin)  optional, keep-awake's a:started (#602 4.6): "av" at
--                every start this module queues (a wake, a Watch, a sync)
--
-- What Director sends (docs/syncbox-control4-research.md §1.3 to §1.5;
-- docs-driverworks-proxyprotocol 8_audio_video_switch_proxy_commands
-- _28-ON.md, _27-OFF.md, _46-SETINPUT.md, _48-SETOUTPUTINPUT.md,
-- _5-DISCONNECTOUTPUT.md, _3-CONNECTOUTPUT.md, _8-GETAUDIOINPUTS.md, and
-- what goes back, 7_audio_video_switch_protocol_notifications _4, _7, _8):
--   ON                 -> hdmiActive true; ON once the box reads on
--   SET_INPUT {INPUT, OUTPUT, AUDIO, VIDEO[, PREV_DEV_LIST]}, and
--   SET_OUTPUT_INPUT {INPUT, OUTPUT}
--                      -> input n = INPUT - 999 (video 1000-1003) or - 2999
--                         (audio 3000-3003); an n the box lacks: Last Action
--                         "Not switched: this box has 1 HDMI input" and
--                         nothing sent. Else one write with the wake and
--                         hdmiSource "input<n>", and one with the input's
--                         mode and syncActive true (Do not sync:
--                         syncActive false instead, see below);
--                         INPUT_OUTPUT_CHANGED {INPUT, OUTPUT, AUDIO, VIDEO}
--                         once a read shows input n; after 4 tries Last
--                         Action "Not switched: the box did not change input"
--   OFF                -> syncActive false (#602 3.1: Room Off stops syncing
--                         and the box stays awake); OFF once a read shows it
--                         (at once on a box that does not sync, SB33)
--   DISCONNECT_OUTPUT  -> without OFF (the source leaves the box): syncActive
--                         false
--   CONNECT_OUTPUT, GET_AUDIO_INPUTS, SET_ROOM_BINDING_NAME,
--   IS_AV_OUTPUT_TO_INPUT_VALID, PULSE_INPUT  -> noted only
--   BINDING_CHANGE_ACTION {BINDING_ID, IS_BOUND}  -> which inputs are bound
-- The parameters arrive as text; every one is read through common/num.lua
-- or compared as text, never trusted as a type. AUDIO and VIDEO are booleans
-- as text [verified: syncbox-control4-research.md §1.3, Snap One's avswitch
-- template]; which spelling Director uses is [assumed] ("true", "True",
-- "1" all read true), and the notify echoes the text it got.
--
-- "Without OFF" (C4): Director's Room Off may send DISCONNECT_OUTPUT before
-- or after OFF (the order is probe P4's question). A DISCONNECT_OUTPUT that
-- leaves no route through the box waits OFF_WINDOW_MS; an OFF within that
-- time, before or after it, or a SET_INPUT that routes the box again, means
-- the OFF (or the new route) decides instead. Both now send the same stop.
--
-- The pre-flight (#602 5.2). Every write a command makes is staged first,
-- then planned and queued in the order it came. A start from rest (the box
-- not syncing at its last read and no session through it: no route, and
-- behind a receiver no Listen sync) waits for the driver's fresh read
-- (deps.preflight), and every command that comes meanwhile joins it, so
-- Room On's ON, SET_INPUT video and SET_INPUT audio are planned as one
-- start; a change while watching (zapping, a mode change) goes at once.
-- Within the staged writes the latest wins as in the queue (a write that
-- names a field another holds with another value ends that one
-- "superseded"). A stop that comes while a start waits (OFF, a source that
-- leaves the box) ends the staged sync starts as the queue's latest-wins
-- would (5.2 step 6) and sends the rest at once, then the stop. Planning a
-- start: the merged fields lose the hdmiSource of the input an asleep box
-- already reads (the measured wakes on the input slept on carried none,
-- AF20, and AR2 keeps a wake apart from an input; whether that input is at
-- risk is the seat module's), then go through deps.start_plan; each staged
-- write then sends the planned values of its own fields (a field the plan
-- added goes with the sync start). A write the plan empties is sent as it
-- came, unless the plan hands the start to the seat (SR3), whose start then
-- answers it.
--
-- The sync mode (design 5.3, O5; research docs/syncbox-wirings-research.md
-- §7.2):
--   in line          HDMI n Sync Mode; Automatic is Music for an audio-only
--                    route (AUDIO without VIDEO, and no video route on that
--                    input), else the input's type in the Hue Sync app
--                    (GAME_TYPES Game, MUSIC_TYPES Music), else Video
--   behind a receiver  every source arrives on the input the receiver feeds,
--                    so the mode is the followed room's source's
--                    (sources:mode_for); a source change that sends the box
--                    nothing comes through a:room_changed. A Listen
--                    selection starts music sync anyway (owner's provisional
--                    answer, #536, stage 3 §2: LISTEN_BEHIND_RECEIVER), on
--                    the input Composer connects to the receiver (one bound
--                    input), else the route's, else HDMI 1 as before (design
--                    5.8; that fallback is no Control4 selection, so it is
--                    never the put-back's target, #602 8.1)
--   second output    Director never routes through the box (research §4.2):
--                    a command is only logged; syncbox/follow.lua drives
-- Do not sync sends the input and no sync start; it also sends syncActive
-- false, so a sync that ran on the previous input stops (the box keeps the
-- mode across an input change, behaviour SB39) rather than lighting the
-- room from an input the dealer marked Do not sync. syncActive false
-- changes nothing on a box that does not sync (SB33).
--
-- A change the box makes by itself (its CEC or hot-plug switching, the Hue
-- Sync app, its button) never reaches the proxy: only a write this module
-- queued, and that a read then shows, is answered (C4; Control4 ignores
-- unsolicited AV notifications and does not run its pathing backwards
-- [verified: SDK docs-driverworks-proxyprotocol
-- 116_proxy_and_protocol_best_practices/
-- _1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md]). Putting
-- Control4's input back during a session is the seat module's (#602 8.2,
-- AQ3); this module answers its questions (a:session, a:resume_now).
--
-- The pre-flight's waiter (#602 5.2), for the driver's deps.preflight:
--   local w = av.waiter{ now, after, soon, log }
--   w:wait(go)       go(model) at once when the last read is no older than
--                    FRESH_MS; else soon("preflight") and go(model) at the
--                    next read, or with the last read after PREFLIGHT_MAX_MS.
--                    Each go is called once
--   w:observe(model) every good read (after the guard, the seat and
--                    keep-awake have seen it)
--   w:stop()         no go is called after it (OnDriverDestroyed)

local num = require("common.num")
local queue = require("syncbox.queue")

local av = {}

av.MODE_PROPERTY = "HDMI %d Sync Mode"
av.OFF_WINDOW_MS = 1500
-- #536, stage 3 §2: behind a receiver, a Listen selection in the followed
-- room starts music sync anyway ("sync"), or is a source that leaves the
-- box ("leave").
av.LISTEN_BEHIND_RECEIVER = "sync"
av.INPUTS = 4
av.VIDEO_IN, av.AUDIO_IN = 1000, 3000      -- input n is 999 + n and 2999 + n (C1.2)
av.VIDEO_OUT, av.AUDIO_OUT = 2000, 4000
av.PARAM_MAX = 40                          -- bytes of a parameter in a text
av.MEMO_MS = 60000                         -- how long wanted() remembers a source's mode (A:_wanted_mode)
-- #602 5.2: a start from rest waits for a read no older than FRESH_MS, at
-- most PREFLIGHT_MAX_MS.
av.FRESH_MS = 2000
av.PREFLIGHT_MAX_MS = 3000
-- Design 5.3: the input types that call for Game and for Music.
av.GAME_TYPES = { xbox = true, playstation = true, nintendoswitch = true, game = true }
av.MUSIC_TYPES = { avreceiver = true, soundbar = true, music = true, speaker = true }
av.WIRINGS = { in_line = true, behind_receiver = true, second_output = true }

av.TEXT = {
	NO_INPUT = "Not switched: this box has %d HDMI input%s",
	UNKNOWN_INPUT = "Not switched: Control4 asked for input %s, which this switch does not have",
	-- per kind of write: what failed, and the words for "not landed".
	input = { no = "Not switched", landed = "the box did not change input" },
	sync = { no = "Not syncing", landed = "the box did not start syncing" },
	no_sync = { no = "Not stopped", landed = "the box did not stop syncing" },
	on = { no = "Not turned on", landed = "the box did not wake from power save" },
	off = { no = "Not turned off", landed = "the box did not stop syncing" },
	leave = { no = "Not stopped", landed = "the box did not stop syncing" },
	BUSY = "another app streams to the Hue Bridge's entertainment area, so the box is busy",
	REFUSED = "the box refused it (%s)",
	NOT_PAIRED = "the box is not paired; run Pair Sync Box",
	-- A:resume_now's answers when there is nothing to resume (design 3.5, 3.6).
	RESUME = {
		off = "the room is off",
		none = "Control4 has no sync planned for this source",
		unknown = "the room's source is not known yet",
		second_output = "Follow Room starts the box on a receiver's second output",
		refused = "the box's queue did not take the start",
	},
}

-- Commands noted without acting (C4), and the ones that act.
local NOTED = { CONNECT_OUTPUT = true, GET_AUDIO_INPUTS = true, SET_ROOM_BINDING_NAME = true,
	IS_AV_OUTPUT_TO_INPUT_VALID = true, PULSE_INPUT = true }
local ACTING = { ON = true, OFF = true, SET_INPUT = true, SET_OUTPUT_INPUT = true, DISCONNECT_OUTPUT = true }

-- A property's or a source's mode, in the queue's words ("none" for Do not
-- sync), or nil.
local MODE_WORDS = { automatic = "automatic", video = "video", game = "game", music = "music",
	["do not sync"] = "none", ["do_not_sync"] = "none", none = "none", off = "none" }

local SYNC_MODES = { video = true, game = true, music = true }

function av.mode_word(v)
	if type(v) == "table" then
		v = v.mode
	end
	if v == false then
		return "none"
	end
	if type(v) ~= "string" then
		return nil
	end
	return MODE_WORDS[v:lower()]
end

-- In line (design 5.3): the HDMI n Sync Mode setting, then the route, then
-- the input's type, then Video.
function av.inline_mode(setting, input_type, audio_only)
	local word = av.mode_word(setting) or "automatic"
	if word ~= "automatic" then
		return word
	end
	if audio_only then
		return "music"
	end
	if av.GAME_TYPES[input_type] then
		return "game"
	end
	if av.MUSIC_TYPES[input_type] then
		return "music"
	end
	return "video"
end

-- A boolean sent as text ("true", "True", "1"; "false", "0"), else nil.
local function flag(v)
	if type(v) == "boolean" then
		return v
	end
	if type(v) == "number" then
		return v == 1 or (v ~= 0 and nil)
	end
	if type(v) ~= "string" then
		return nil
	end
	local s = v:lower()
	if s == "true" or s == "1" then
		return true
	elseif s == "false" or s == "0" then
		return false
	end
	return nil
end

-- A parameter in a text: printable, capped.
local function shown(v)
	local s = tostring(v)
	s = s:gsub("[^ -~]", "?")
	return #s > av.PARAM_MAX and (s:sub(1, av.PARAM_MAX) .. "...") or s
end

-- The state model's words (syncbox/state.lua): whether a read shows the box
-- asleep (model.awake false, or, before #602's field, power save), and a
-- picture on its selected input (model.picture, else non-zero specs with
-- videoSyncSupported true, #602 5.3).
local function asleep(model)
	if type(model) ~= "table" then
		return false
	end
	if model.awake ~= nil then
		return model.awake == false
	end
	return model.power == "powersave" or model.mode == "powersave"
end
av.asleep = asleep

local function picture(model)
	if type(model) ~= "table" then
		return false
	end
	if model.picture ~= nil then
		return model.picture == true
	end
	return type(model.specs) == "table" and model.specs.none == false and model.video_supported == true
end
av.picture = picture

local function starts(fields)
	return fields.syncActive == true or SYNC_MODES[fields.mode] == true
end

local function input_number(v)
	if type(v) == "number" then
		return num.int(v, 1, av.INPUTS)
	end
	if type(v) == "string" then
		local d = v:match("^input([1-4])$")
		return d and tonumber(d) or nil
	end
	return nil
end

local function copy(t)
	local out = {}
	for k, v in pairs(t) do
		out[k] = v
	end
	return out
end

local A = {}
A.__index = A

function av.new(deps)
	deps = deps or {}
	if type(deps.queue) ~= "table" or type(deps.queue.set) ~= "function" then
		error("av.new: a queue required", 2)
	end
	local a = setmetatable({}, A)
	a.queue = deps.queue
	a.state_now = deps.state_now
	a.wiring_now = deps.wiring_now
	a.sources = deps.sources
	a.room = deps.room
	a.notify = deps.notify
	a.last_action = deps.last_action
	a.properties = deps.properties
	a.period = deps.period
	a.preflight = deps.preflight
	a.start_plan = deps.start_plan
	a.started = deps.started
	a.log = deps.log or require("common.log")
	a.timer = deps.timer or function(ms, fn)
		return C4:SetTimer(ms, function() fn() end)
	end
	a.now = deps.now or function()
		return C4:GetTime()
	end
	a.route = {}      -- { video = n, audio = n }: what Director routes through the box
	a.bound = {}      -- binding id -> bound (BINDING_CHANGE_ACTION)
	a.model = nil     -- the last read a:confirm saw
	a.off_at = nil    -- when the last OFF came (ms)
	a.leave_timer = nil
	a.memo = nil      -- { key, mode, at }: the source's mode wanted() remembers
	a.batch = nil     -- the staged writes of a start (the pre-flight, #602 5.2)
	a:_forget()
	return a
end

-- The session's memory (#602 8.2, 8.4), none of it persisted: after a
-- restart the session is unknown until Director routes again (W23).
function A:_forget()
	self.heard = false   -- Director sent ON, SET_INPUT, OFF or DISCONNECT_OUTPUT since
	self.is_off = false  -- OFF came, and no ON or SET_INPUT since
	self.left = false    -- the source left the box (no OFF), and no ON or SET_INPUT since
	self.chosen = nil    -- the input Control4 last wrote (session().selected)
	self.pic_on = nil    -- the route's input a read has shown a picture on since the route began
end

-- Reading the driver -----------------------------------------------------------------------

function A:_model()
	if type(self.state_now) == "function" then
		local ok, m = pcall(self.state_now)
		if ok and type(m) == "table" then
			return m
		end
	end
	return self.model
end

function A:_wiring()
	local w
	if type(self.wiring_now) == "function" then
		local ok, v = pcall(self.wiring_now)
		w = ok and v or nil
	end
	if w == nil then
		local m = self:_model()
		w = m and m.wiring
	end
	return av.WIRINGS[w] and w or "in_line"
end

function A:_prop(name)
	local p = self.properties
	local ok, v
	if type(p) == "function" then
		ok, v = pcall(p, name)
	elseif type(p) == "table" then
		ok, v = true, p[name]
	end
	return ok and type(v) == "string" and v or nil
end

function A:_room()
	local r, ok, st = self.room, false, nil
	if type(r) == "function" then
		ok, st = pcall(r)
	elseif type(r) == "table" then
		if type(r.state) == "function" then
			ok, st = pcall(r.state, r)
		elseif type(r.state) == "table" then
			ok, st = true, r.state
		else
			ok, st = true, r
		end
	end
	return ok and type(st) == "table" and st or nil
end

-- Behind a receiver: whether the followed room listens, and Listen is to
-- start music sync (#536).
function A:_listening()
	local st = self:_room()
	return av.LISTEN_BEHIND_RECEIVER == "sync" and st ~= nil and st.kind == "listen"
end

function A:_routed()
	return self.route.video or self.route.audio
end

-- #602 5.2: a start from rest is one with the box not syncing at its last
-- read and no session through it (no route; behind a receiver no Listen
-- sync either).
function A:_at_rest()
	local m = self:_model()
	if type(m) == "table" and m.syncing == true then
		return false
	end
	if self:_routed() then
		return false
	end
	return not (self:_wiring() == "behind_receiver" and self:_listening())
end

function A:_say(text)
	self.log.info("%s", text)
	if type(self.last_action) == "function" then
		local ok, err = pcall(self.last_action, text)
		if not ok then
			self.log.warn("av: Last Action failed: %s", tostring(err))
		end
	end
end

function A:_notify(command, params)
	self.log.debug("av: %s to the proxy", command)
	if type(self.notify) == "function" then
		local ok, err = pcall(self.notify, command, params or {})
		if not ok then
			self.log.warn("av: the %s notify failed: %s", command, tostring(err))
		end
	end
end

-- A write that ended without ok: Last Action for what the owner should
-- read, the log for the rest.
-- The input's and the sync's "not landed" answers of one route arrive within this window.
av.FAILURE_PAIR_MS = 1000

function A:_failed(kind, why, detail)
	if why == nil or why == queue.SUPERSEDED or why == queue.CANCELLED then
		self.log.debug("av: a %s write ended: %s", kind, tostring(why))
		return
	end
	local t = av.TEXT[kind]
	local words
	if why == queue.NOT_LANDED then
		words = t.landed
	elseif why == queue.BUSY then
		words = av.TEXT.BUSY
	elseif why == queue.REFUSED then
		words = string.format(av.TEXT.REFUSED, tostring(detail or "no reason given"))
	elseif why == queue.NOT_SENT then
		words = (detail == "not paired" or detail == "no box address") and av.TEXT.NOT_PAIRED or tostring(detail)
	else
		words = tostring(why)
	end
	-- A PUT the box refused, or never sent, ends the input's and the sync's
	-- writes together: the input's text says it once.
	if kind == "sync" and why ~= queue.BUSY and why ~= queue.NOT_LANDED then
		self.log.info("av: %s: %s", t.no, words)
		return
	end
	-- When the input did not land either, its text is the one that matters
	-- (contracts C4): the sync's own failure stays in the log (#557, M4).
	local now = self.now and self.now() or 0
	if kind == "input" and why == queue.NOT_LANDED then
		self.input_not_landed_at = now
	elseif kind == "sync" and why == queue.NOT_LANDED and self.input_not_landed_at
		and now - self.input_not_landed_at <= av.FAILURE_PAIR_MS then
		self.log.info("av: %s: %s", t.no, words)
		return
	end
	self:_say(t.no .. ": " .. words)
end

-- The staged writes (#602 5.2) ------------------------------------------------------------

local function answer(self, w, ok, model, why, detail)
	if type(w.cb) ~= "function" then
		return
	end
	local fine, err = pcall(w.cb, w.tag, ok, model, why, detail)
	if not fine then
		self.log.warn("av: a write's callback failed: %s", tostring(err))
	end
end

-- Whether two writes name a field with two values (the queue's latest-wins
-- for the writes a command stages: a wake, an input, a sync or a stop).
local function conflict(a, b)
	for k, v in pairs(a) do
		if b[k] ~= nil and b[k] ~= v then
			return true
		end
	end
	return false
end

function A:_stage(fields, tag, cb)
	local b = self.batch
	if not b then
		b = { writes = {} }
		self.batch = b
	end
	local kept, ended = {}, {}
	for _, w in ipairs(b.writes) do
		if conflict(w.fields, fields) then
			ended[#ended + 1] = w
		else
			kept[#kept + 1] = w
		end
	end
	kept[#kept + 1] = { fields = fields, tag = tag, cb = cb }
	b.writes = kept
	for _, w in ipairs(ended) do
		answer(self, w, false, nil, queue.SUPERSEDED)
	end
end

-- One write to the queue; a period's settings the queue refuses are dropped
-- and the start goes with the box's own (stage 4).
function A:_send(fields, tag, cb)
	local queued = self.queue:set(fields, tag, cb)
	if not queued and (fields.intensity ~= nil or fields.brightness ~= nil) then
		self.log.warn("av: the period's settings were refused; syncing with the box's own")
		fields = copy(fields)
		fields.intensity, fields.brightness = nil, nil
		queued = self.queue:set(fields, tag, cb)
	end
	return queued
end

-- The staged writes go now or after the pre-flight's read. -> true, or
-- false when the queue refused the start (a:resume_now's answer).
function A:_commit(rest)
	local b = self.batch
	if not b or b.waiting then
		return true
	end
	if rest and type(self.preflight) == "function" then
		b.waiting = true
		local ok, err = pcall(self.preflight, function(model)
			self:_go(b, model)
		end)
		if not ok then
			self.log.warn("av: the pre-flight failed (%s); the start goes on the last read", tostring(err))
			self:_go(b, self:_model())
		end
		return true
	end
	return self:_go(b, self:_model())
end

-- Every staged write ends with `why` (a:reset).
function A:_drop(why)
	local b = self.batch
	if not b then
		return
	end
	self.batch, b.done = nil, true
	for _, w in ipairs(b.writes) do
		answer(self, w, false, nil, why)
	end
end

-- A stop came while a start waits for its read (5.2 step 6): the staged
-- sync starts end as the queue's latest-wins would end them, and the rest
-- (the wake, the input) goes now, ahead of the stop.
function A:_stop_staged()
	local b = self.batch
	if not b then
		return
	end
	self.batch, b.done = nil, true
	for _, w in ipairs(b.writes) do
		if starts(w.fields) then
			answer(self, w, false, nil, queue.SUPERSEDED)
		else
			self:_send(w.fields, w.tag, w.cb)
		end
	end
end

-- The input a write waiting in the queue names (q:target(), the merged
-- fields of its waiting writes), or nil.
function A:_queued_input()
	local q = self.queue
	local ok, t = pcall(function() return q:target() end)
	if ok and type(t) == "table" then
		return input_number(t.hdmiSource)
	end
	return nil
end

-- The plan of a staged start (5.2, 5.3): fields, after, the chain of the
-- callbacks the seat's start answers under SR3.
function A:_plan(writes, model)
	local merged = {}
	for _, w in ipairs(writes) do
		for k, v in pairs(w.fields) do
			merged[k] = v
		end
	end
	if not starts(merged) then
		return merged, nil, nil
	end
	-- 5.2: an asleep box woken on the input it reads gets no hdmiSource,
	-- unless a write still in the queue names another input (the read is
	-- older than that write, and this selection must supersede it).
	local n = input_number(merged.hdmiSource)
	if merged.hdmiActive == true and n and asleep(model) and model.input == n then
		local queued = self:_queued_input()
		if queued == nil or queued == n then
			merged.hdmiSource = nil
		end
	end
	if type(self.start_plan) ~= "function" then
		return merged, nil, nil
	end
	local sync
	for _, w in ipairs(writes) do
		if starts(w.fields) then
			sync = w
		end
	end
	local chain = {}
	local function start_done(_, ok, m, why, detail)
		for _, w in ipairs(chain) do
			answer(self, w, ok, m, why, detail)
		end
	end
	local ok, fields, after = pcall(self.start_plan, copy(merged), model, sync.tag, start_done)
	if not ok then
		self.log.warn("av: the start's plan failed (%s); the start goes as it is", tostring(fields))
		return merged, nil, nil
	end
	if type(fields) ~= "table" then
		return merged, nil, nil
	end
	return fields, after, chain
end

function A:_go(b, model)
	if b.done then
		return true
	end
	b.done = true
	if self.batch == b then
		self.batch = nil
	end
	local writes = b.writes
	if #writes == 0 then
		return true
	end
	if type(model) ~= "table" then
		model = self:_model()
	end
	local planned, after, chain = self:_plan(writes, model)
	if after ~= nil then
		self.log.debug("av: the start is planned with %s after it", tostring(after))
	end
	-- Each write sends the planned values of its own fields; a field the
	-- plan added goes with the sync start (else the last write).
	local used, home = {}, writes[#writes]
	for _, w in ipairs(writes) do
		local f, lost = {}, false
		for k in pairs(w.fields) do
			if planned[k] ~= nil then
				f[k], used[k] = planned[k], true
			else
				lost = true
			end
		end
		w.planned, w.lost = f, lost
		if starts(w.fields) then
			home = w
		end
	end
	for k, v in pairs(planned) do
		if not used[k] then
			home.planned[k] = v
		end
	end
	local queued, woke = true, false
	for _, w in ipairs(writes) do
		local f = w.planned
		local empty = next(f) == nil
		if after == "seat" and chain and (empty or w.lost) then
			-- SR3: the seat's start (with the start's tag and callback) answers it.
			chain[#chain + 1] = w
			if not empty then
				self:_send(f, w.tag, function(_, ok, _, why)
					if ok ~= true then
						self.log.info("av: the wake before the seat's start ended: %s", tostring(why))
					end
				end)
			end
		else
			if empty then
				f = w.fields -- nothing planned for it: as it came
			end
			if not self:_send(f, w.tag, w.cb) and starts(w.fields) then
				queued = false
			end
		end
		-- 4.6: a wake, a Watch or a sync is a Control4 start-type intent.
		woke = woke or w.fields.hdmiActive == true or starts(w.fields)
	end
	if woke and type(self.started) == "function" then
		local ok, err = pcall(self.started, "av")
		if not ok then
			self.log.warn("av: keep-awake's started failed: %s", tostring(err))
		end
	end
	return queued
end

-- The writes -------------------------------------------------------------------------------

function A:_cancel_leave()
	if self.leave_timer then
		pcall(function() self.leave_timer:Cancel() end)
		self.leave_timer = nil
	end
end

-- The sync for input n in `mode` ("none": Do not sync). on_end(ok, why) once
-- when the write ends.
function A:_queue_mode(n, mode, on_end)
	local function ended(ok, why)
		if type(on_end) == "function" then
			local fine, err = pcall(on_end, ok, why)
			if not fine then
				self.log.warn("av: a start's callback failed: %s", tostring(err))
			end
		end
	end
	if mode == "none" then
		return self:_stage({ syncActive = false }, { kind = "no_sync", input = n }, function(_, ok, _, why, detail)
			if ok then
				return ended(true)
			end
			self:_failed("no_sync", why, detail)
			ended(false, why)
		end)
	end
	local fields = { mode = mode, syncActive = true }
	if type(self.period) == "function" then
		local ok, p = pcall(self.period, n, mode)
		if ok and type(p) == "table" then
			fields.intensity, fields.brightness = p.intensity, p.brightness
		end
	end
	self:_stage(fields, { kind = "sync", input = n, mode = mode }, function(_, ok, _, why, detail)
		if ok then
			self.log.info("av: syncing %s on HDMI %d", mode, n)
			return ended(true)
		end
		self:_failed("sync", why, detail)
		ended(false, why)
	end)
end

-- `reply` is the INPUT_OUTPUT_CHANGED the proxy hears once a read shows the
-- input; nil (a Resume Sync Now, a source change behind a receiver) selects
-- the input and tells the proxy nothing: Director's route is not touched
-- (design 7.6). Either is Control4's selection (#602 8.2). `kind`
-- "listen_input" (a Listen behind a receiver) is not: its input is the
-- connection's, which stays the target while it does (8.1).
function A:_queue_input(n, reply, kind)
	if kind == nil then
		self.chosen = n
	end
	local tag = { kind = kind or "input", input = n, reply = reply }
	self:_stage({ hdmiActive = true, hdmiSource = "input" .. n }, tag, function(_, ok, _, why, detail)
		if ok then
			if reply == nil then
				self.log.info("av: HDMI %d confirmed", n)
				return
			end
			self.log.info("av: HDMI %d confirmed (input %s, output %s)", n, tostring(reply.INPUT), tostring(reply.OUTPUT))
			return self:_notify("INPUT_OUTPUT_CHANGED", reply)
		end
		self:_failed("input", why, detail)
	end)
end

-- Behind a receiver: the sync mode of the room's source (`st` the room's
-- state when the caller has it, a:room_changed's; else the room's now).
function A:_source_mode(n, audio_only, st)
	st = st or self:_room()
	local word
	local s = self.sources
	if type(s) == "table" and type(s.mode_for) == "function" then
		-- The room's state as the selection, not its bare id: sources.lua
		-- reads the Listen kind from it ({ selected, kind }), so an Apple TV
		-- under Listen is Music (#536), not the Video its driver calls for.
		local ok, v = pcall(s.mode_for, s, st, "behind_receiver", n)
		if ok then
			word = av.mode_word(v)
		else
			self.log.warn("av: the source's sync mode could not be read: %s", tostring(v))
		end
	end
	if word == nil or word == "automatic" then
		word = ((st and st.kind == "listen") or audio_only) and "music" or "video"
	end
	return word
end

-- wanted() runs at every read of the box, and a source's mode can cost a
-- C4:GetDevices call (sources:mode_for describes the device when nothing is
-- set), so the answer is remembered while the room's selection, the
-- source's own setting and the shape of the route stay the same, for at
-- most av.MEMO_MS; a sources object that cannot tell its setting is asked
-- every time.
function A:_wanted_mode(n, audio_only, st)
	local s, key = self.sources, nil
	if type(s) == "table" and type(s.setting) == "function" then
		local ok, set = pcall(s.setting, s, st.selected)
		if ok then
			key = table.concat({ tostring(st.selected), tostring(st.kind), tostring(set), tostring(n),
				tostring(audio_only) }, "|")
		end
	end
	local now = self.now()
	local memo = self.memo
	if key and memo and memo.key == key and now - memo.at < av.MEMO_MS then
		return memo.mode
	end
	local mode = self:_source_mode(n, audio_only, st)
	self.memo = key and { key = key, mode = mode, at = now } or nil
	return mode
end

function A:_mode_for(n, audio_only, model, wiring)
	if wiring == "behind_receiver" then
		return self:_source_mode(n, audio_only)
	end
	local input_type
	for _, i in ipairs(type(model) == "table" and type(model.inputs) == "table" and model.inputs or {}) do
		if i.n == n then
			input_type = i.type
		end
	end
	return av.inline_mode(self:_prop(string.format(av.MODE_PROPERTY, n)), input_type, audio_only)
end

-- The inputs the box has: a count, and whether it has input n; nil when no
-- read said yet.
local function inputs_of(model)
	if type(model) ~= "table" then
		return nil
	end
	if type(model.inputs) == "table" and #model.inputs > 0 then
		local has = {}
		for _, i in ipairs(model.inputs) do
			has[i.n] = true
		end
		return #model.inputs, has
	end
	if model.model == "HSB3" then
		return 1, { true }
	end
	return nil
end

-- Control4's input of #602 8.1: the route's input while routed; behind a
-- receiver the one input Composer connects to the receiver. -> n, why.
function A:_control4_input(wiring)
	local n = self:_routed()
	if n then
		return n, "route"
	end
	if wiring == "behind_receiver" then
		local bound = self:bound_inputs()
		if #bound == 1 then
			return bound[1], "connection"
		end
		return nil, #bound == 0 and "no connection" or "several connections"
	end
	return nil, "no route"
end

-- Behind a receiver, Listen: the box wakes on the receiver's input and
-- syncs music (or the source's own mode); on_end(ok) once the sync's write
-- ends. The input is the one Composer connects to the receiver, else the
-- route's; with neither HDMI 1 as before (design 5.8), which is no Control4
-- selection (8.1).
function A:_listen_sync(mode, on_end)
	local n = self:_control4_input("behind_receiver")
	if n then
		self:_queue_input(n, nil, "listen_input")
	else
		n = 1
		self:_stage({ hdmiActive = true, hdmiSource = "input1" }, { kind = "listen_input", input = 1 },
			function(_, ok, _, why, detail)
				if not ok then
					self:_failed("input", why, detail)
				end
			end)
	end
	self:_queue_mode(n, mode or "music", on_end)
end

-- Proxy commands ---------------------------------------------------------------------------

function A:_on()
	local rest = self:_at_rest()
	if not self:_routed() then
		self.chosen = nil -- Room On ends a selection made at rest (8.2)
	end
	self.heard, self.is_off, self.left = true, false, false
	self:_stage({ hdmiActive = true }, { kind = "on" }, function(_, ok, _, why, detail)
		if ok then
			return self:_notify("ON", {})
		end
		self:_failed("on", why, detail)
	end)
	self:_commit(rest)
end

function A:_off()
	self:_cancel_leave()
	self:_stop_staged()
	self.off_at = self.now()
	self.route = {}
	self.heard, self.is_off, self.left = true, true, false
	self.chosen, self.pic_on = nil, nil
	if self:_wiring() == "behind_receiver" and self:_listening() then
		local mode = self:_source_mode(1, true)
		if mode ~= "none" then
			self.log.info("av: OFF while the room listens: music sync goes on behind the receiver (#536)")
			self:_listen_sync(mode, function(ok)
				if ok then
					self:_notify("OFF", {})
				end
			end)
			return self:_commit(false)
		end
	end
	-- #602 3.1: Room Off stops syncing; the box rests awake.
	self.queue:set({ syncActive = false }, { kind = "off" }, function(_, ok, _, why, detail)
		if ok then
			return self:_notify("OFF", {})
		end
		self:_failed("off", why, detail)
	end)
end

-- The source left the box, once the window passed without an OFF.
function A:_leave()
	local wiring = self:_wiring()
	if wiring == "second_output" or self:_routed() then
		return
	end
	self:_stop_staged()
	self.left, self.chosen, self.pic_on = true, nil, nil
	if wiring == "behind_receiver" and self:_listening() then
		local mode = self:_source_mode(1, true)
		if mode ~= "none" then
			self.log.info("av: the box left the path for a Listen source: music sync behind the receiver (#536)")
			self:_listen_sync(mode)
			return self:_commit(false)
		end
	end
	self.log.info("av: the source left the box: stop syncing")
	self.queue:set({ syncActive = false }, { kind = "leave" }, function(_, ok, _, why, detail)
		if not ok then
			self:_failed("leave", why, detail)
		end
	end)
end

function A:_disconnect(params)
	self.heard = true
	local video, audio = flag(params.VIDEO), flag(params.AUDIO)
	if not video and not audio then
		local out = num.int(params.OUTPUT)
		if out and out >= 2000 and out <= 2999 then
			video = true
		elseif out and out >= 4000 and out <= 4999 then
			audio = true
		else
			video, audio = true, true
		end
	end
	if video then
		self.route.video = nil
	end
	if audio then
		self.route.audio = nil
	end
	if self:_routed() then
		self.log.debug("av: DISCONNECT_OUTPUT: the box still carries the %s", self.route.video and "picture" or "sound")
		return
	end
	if self.off_at and self.now() - self.off_at < av.OFF_WINDOW_MS then
		self.log.debug("av: DISCONNECT_OUTPUT with OFF: the OFF decides")
		return
	end
	self:_cancel_leave()
	local timer
	timer = self.timer(av.OFF_WINDOW_MS, function()
		if self.leave_timer ~= timer then
			return
		end
		self.leave_timer = nil
		self:_leave()
	end)
	self.leave_timer = timer
end

function A:_set_input(params)
	local id = num.int(params.INPUT)
	local n, range
	if id and id >= av.VIDEO_IN and id < av.VIDEO_IN + av.INPUTS then
		n, range = id - (av.VIDEO_IN - 1), "video"
	elseif id and id >= av.AUDIO_IN and id < av.AUDIO_IN + av.INPUTS then
		n, range = id - (av.AUDIO_IN - 1), "audio"
	else
		return self:_say(string.format(av.TEXT.UNKNOWN_INPUT, shown(params.INPUT)))
	end
	local video, audio = flag(params.VIDEO), flag(params.AUDIO)
	if not video and not audio then
		video, audio = range == "video", range == "audio"
	end
	local model = self:_model()
	local count, has = inputs_of(model)
	if count and not has[n] then
		return self:_say(string.format(av.TEXT.NO_INPUT, count, count == 1 and "" or "s"))
	end
	local rest = self:_at_rest() -- before the route changes (5.2)
	self:_cancel_leave()
	self.off_at = nil -- routed again: a later DISCONNECT_OUTPUT is no part of that Room Off
	self.heard, self.is_off, self.left = true, false, false
	local was = self:_routed()
	local audio_only = audio and not video and self.route.video ~= n
	if video then
		self.route.video = n
	end
	if audio then
		self.route.audio = n
	end
	if self:_routed() ~= was then
		self.pic_on = nil -- a new route: no picture on it yet
	end
	local output = num.int(params.OUTPUT, av.VIDEO_OUT, 4999) or (video and av.VIDEO_OUT or av.AUDIO_OUT)
	local reply = {
		INPUT = id,
		OUTPUT = output,
		AUDIO = flag(params.AUDIO) ~= nil and shown(params.AUDIO) or tostring(audio == true),
		VIDEO = flag(params.VIDEO) ~= nil and shown(params.VIDEO) or tostring(video == true),
	}
	local wiring = self:_wiring()
	local mode = self:_mode_for(n, audio_only, model, wiring)
	self.log.info("av: %s route to HDMI %d (%s), sync %s", audio_only and "an audio-only" or "a", n,
		wiring, mode == "none" and "off (Do not sync)" or mode)
	self:_queue_input(n, reply)
	self:_queue_mode(n, mode)
	self:_commit(rest)
end

function A:_binding(params)
	local id = num.int(params.BINDING_ID, 1000, 4999)
	if not id then
		self.log.debug("av: BINDING_CHANGE_ACTION without a binding id in range")
		return
	end
	local bound = flag(params.IS_BOUND)
	self.bound[id] = bound == true
	self.memo = nil -- the devices behind the box may have changed
end

function A:received(command, params)
	params = type(params) == "table" and params or {}
	if command == "BINDING_CHANGE_ACTION" then
		self:_binding(params)
		return true
	end
	if NOTED[command] then
		self.log.debug("av: %s noted", command)
		return true
	end
	if not ACTING[command] then
		return false
	end
	if self:_wiring() == "second_output" then
		-- Research §4.2: none expected; Follow Room drives the box.
		self.log.info("av: %s only logged: the box is on a receiver's second output, Follow Room drives it", command)
		return true
	end
	if command == "ON" then
		self:_on()
	elseif command == "OFF" then
		self:_off()
	elseif command == "DISCONNECT_OUTPUT" then
		self:_disconnect(params)
	else
		self:_set_input(params)
	end
	return true
end

function A:confirm(model)
	if type(model) ~= "table" then
		return
	end
	self.model = model
	if type(self.queue.observe) == "function" then
		self.queue:observe(model)
	end
	-- #602 8.2: "start" turns "watching" at the first picture on the route's input.
	local n = self:_routed()
	if n and self.pic_on ~= n and model.input == n and picture(model) then
		self.pic_on = n
	end
end

function A:room_changed(state, prev)
	if type(state) ~= "table" or type(prev) ~= "table" or self:_wiring() ~= "behind_receiver" then
		return -- no prev: the baseline, which changes nothing on the box
	end
	if prev.selected == state.selected and prev.kind == state.kind then
		return
	end
	-- 8.2: Room On or Off ends a selection made at rest, and a new source
	-- one made in a session; the new source has shown no picture yet.
	self.chosen, self.pic_on = nil, nil
	local model = self:_model()
	local n = self:_routed()
	local listened = prev.kind == "listen" and av.LISTEN_BEHIND_RECEIVER == "sync"
	local rest = not (type(model) == "table" and model.syncing == true) and not n and not listened
	if state.kind == "listen" then
		if av.LISTEN_BEHIND_RECEIVER == "sync" then
			local mode = self:_source_mode(1, true, state)
			if mode ~= "none" then
				self:_cancel_leave()
				self.log.info("av: the room listens: music sync behind the receiver (#536)")
				self:_listen_sync(mode)
				self:_commit(rest)
			end
		end
		return
	end
	if state.kind ~= "watch" or not n then
		return -- the box is not on the path; Director's commands decide
	end
	local mode = self:_source_mode(n, self.route.video == nil, state)
	self.log.info("av: the room's source changed behind the receiver: sync %s", mode == "none" and "off" or mode)
	if type(model) == "table" and model.input ~= nil and model.input ~= n then
		self:_queue_input(n, nil) -- 8.1: Control4's input, the box being on another
	end
	self:_queue_mode(n, mode)
	self:_commit(rest)
end

-- What Control4 plans for the box (design 3.5): kind, key. It reads and
-- never writes; the guard asks it at every read of the box.
local function room_key(st)
	return string.format("room:%s:%s", tostring(st.selected), tostring(st.kind))
end

function A:wanted()
	local wiring = self:_wiring()
	if wiring == "second_output" then
		return "none" -- Director never routes through the box here: follow.lua's wanted
	end
	if wiring == "behind_receiver" then
		local st = self:_room()
		local kind = st and st.kind
		if kind == "off" then
			return "off"
		elseif kind == "listen" then
			if av.LISTEN_BEHIND_RECEIVER ~= "sync" or self:_wanted_mode(1, true, st) == "none" then
				return "none"
			end
			return "sync", room_key(st)
		elseif kind == "watch" then
			local n = self:_routed()
			if not n or self:_wanted_mode(n, self.route.video == nil, st) == "none" then
				return "none" -- the box is not on the path, or the source is Do not sync
			end
			return "sync", room_key(st)
		end
		return "unknown" -- no state yet, or a kind that is not known
	end
	local n = self:_routed()
	if not n then
		return "none"
	end
	if self:_mode_for(n, self.route.video == nil, self:_model(), wiring) == "none" then
		return "none"
	end
	return "sync", "input" .. n
end

-- The session of #602 8.2 and 8.4 (the header). Reads only.
function A:_session_of(wiring)
	local n = self:_routed()
	local on_route = n and (self.pic_on == n and "watching" or "start") or nil
	if wiring == "behind_receiver" then
		local st = self:_room()
		local kind = st and st.kind
		if kind == "off" then
			return "off", "off", "off"
		elseif kind == "listen" then
			if av.LISTEN_BEHIND_RECEIVER == "sync" and self:_wanted_mode(1, true, st) ~= "none" then
				return "watching", "sync", "on"
			end
			if n then
				return on_route, "no_sync", "on"
			end
			return "rest", "no_sync", "bypass"
		elseif kind == "watch" then
			if n then
				local mode = self:_wanted_mode(n, self.route.video == nil, st)
				return on_route, mode == "none" and "no_sync" or "sync", "on"
			end
			if self.heard then
				return "rest", "no_sync", "bypass"
			end
			return "unknown", "unknown", "on" -- K14: after a restart Director has not routed yet
		end
		if n then
			return on_route, "unknown", "unknown"
		end
		return "unknown", "unknown", "unknown"
	end
	if n then
		local mode = self:_mode_for(n, self.route.video == nil, self:_model(), wiring)
		return on_route, mode == "none" and "no_sync" or "sync", "on"
	elseif self.is_off then
		return "off", "off", "off"
	elseif self.left then
		return "rest", "no_sync", "bypass"
	elseif self.heard then
		return "rest", "unknown", "on" -- ON with no SET_INPUT yet
	end
	return "unknown", "unknown", "unknown"
end

function A:session()
	local wiring = self:_wiring()
	local out = { selected = self.chosen }
	if wiring == "second_output" then
		out.state, out.plan, out.room = "unknown", "unknown", "unknown" -- follow.lua's session
		return out
	end
	out.state, out.plan, out.room = self:_session_of(wiring)
	if self.chosen then
		out.target, out.why = self.chosen, "selected"
	else
		out.target, out.why = self:_control4_input(wiring)
	end
	return out
end

function A:selected(n)
	n = num.int(n, 1, av.INPUTS)
	if n then
		self.chosen = n
	end
end

-- "Resume Sync Now" (design 3.6), and the seat's put-back when a move ended
-- the sync (#602 8.2): the sync start of Director's own route again, on
-- Control4's input, as SET_INPUT or a room change would queue it, minus the
-- notification (the route does not change). It goes through the same queue
-- as every start, so a take-over may serve it and the guard arms on
-- landing. -> true, or false and why.
function A:resume_now(done)
	local wiring = self:_wiring()
	if wiring == "second_output" then
		return false, av.TEXT.RESUME.second_output
	end
	local kind = self:wanted()
	if kind ~= "sync" then
		return false, av.TEXT.RESUME[kind]
	end
	local on_end = type(done) == "function" and done or nil
	local model = self:_model()
	local st = wiring == "behind_receiver" and self:_room() or nil
	if st and st.kind == "listen" then
		self:_listen_sync(self:_source_mode(1, true, st), on_end)
	else
		local n = self:_routed()
		local t = self.chosen or n
		local mode
		if wiring == "behind_receiver" then
			mode = self:_source_mode(n, self.route.video == nil, st)
			if type(model) == "table" and model.input ~= nil and model.input ~= t then
				self:_queue_input(t, nil) -- 8.1: the box is on another input
			end
		else
			mode = self:_mode_for(n, self.route.video == nil, model, wiring)
			if type(model) ~= "table" or model.input ~= t then
				self:_queue_input(t, nil) -- the box is on another input: select Control4's
			end
		end
		self:_queue_mode(t, mode, on_end)
	end
	if not self:_commit(false) then
		return false, av.TEXT.RESUME.refused
	end
	self.log.info("av: Resume Sync Now: the route's sync starts again")
	return true
end

function A:reset()
	self:_cancel_leave()
	self:_drop(queue.CANCELLED)
	self.route = {}
	self.off_at = nil
	self.memo = nil
	self:_forget()
end

-- OnDriverDestroyed (the driver's loop calls each module's stop): no timer
-- left, and a start waiting for its read is forgotten, its callbacks never
-- called.
function A:stop()
	self:_cancel_leave()
	if self.batch then
		self.batch.done, self.batch = true, nil
	end
end

function A:routes()
	return { video = self.route.video, audio = self.route.audio }
end

function A:bound_inputs()
	local out = {}
	for n = 1, av.INPUTS do
		if self.bound[av.VIDEO_IN - 1 + n] or self.bound[av.AUDIO_IN - 1 + n] then
			out[#out + 1] = n
		end
	end
	return out
end

-- The pre-flight's waiter (#602 5.2): the driver's deps.preflight ---------------------------

local W = {}
W.__index = W

function av.waiter(deps)
	deps = deps or {}
	local w = setmetatable({}, W)
	w.now = deps.now or function()
		return C4:GetTime()
	end
	w.after = deps.after
	w.soon = deps.soon
	w.log = deps.log or require("common.log")
	w.model, w.at = nil, nil
	w.waiting = {}
	w.timer = nil
	w.stopped = false
	return w
end

function W:_cancel()
	if self.timer then
		local t = self.timer
		self.timer = nil
		pcall(function() t:Cancel() end)
	end
end

function W:_flush(model)
	self:_cancel()
	local list = self.waiting
	self.waiting = {}
	for _, go in ipairs(list) do
		local ok, err = pcall(go, model)
		if not ok then
			self.log.warn("av: a start after the pre-flight failed: %s", tostring(err))
		end
	end
end

function W:wait(go)
	if type(go) ~= "function" or self.stopped then
		return
	end
	local now = self.now()
	if self.at and now - self.at <= av.FRESH_MS then
		local ok, err = pcall(go, self.model)
		if not ok then
			self.log.warn("av: a start after the pre-flight failed: %s", tostring(err))
		end
		return
	end
	self.waiting[#self.waiting + 1] = go
	if self.timer then
		return
	end
	if type(self.after) == "function" then
		self.timer = self.after(av.PREFLIGHT_MAX_MS, function()
			self.timer = nil
			self:_flush(self.model)
		end)
	end
	if type(self.soon) == "function" then
		local ok, err = pcall(self.soon, "preflight")
		if not ok then
			self.log.warn("av: the pre-flight's read could not be asked: %s", tostring(err))
		end
	end
	if not self.timer and type(self.after) ~= "function" then
		self:_flush(self.model) -- no clock to wait on: the last read
	end
end

function W:observe(model)
	if type(model) ~= "table" or self.stopped then
		return
	end
	self.model, self.at = model, self.now()
	if #self.waiting > 0 then
		self:_flush(model)
	end
end

function W:stop()
	self.stopped = true
	self:_cancel()
	self.waiting = {}
end

return av
