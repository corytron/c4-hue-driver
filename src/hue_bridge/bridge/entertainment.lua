-- The Hue entertainment areas the bridge knows, and the put-back of their
-- lamps when a sync ends (2.0, #514; #602). The contracts are
-- docs/hdmi-sync-stage1-design.md §4.2 to §4.4 for the areas and
-- docs/syncbox-awake-design.md section 10 (PB1 to PB14, rewritten 2026-12-05)
-- for the put-back, which replaces stage 1's §4.3 (design
-- docs/hdmi-sync-design.md §6.2 and §6.3, amended; contracts C6 and C7 of
-- docs/hdmi-sync-contracts.md). bridge/hue_model.lua parses the CLIP v2 items
-- (entertainment_area, entertainment_owners, area_update; field names from
-- docs/entertainment-areas-research.md §2). Nothing here writes an area or
-- Hue's own "light state after streaming" setting (H19).
--
-- What is measured, and what this module assumes until then:
--   [verified: house #598, AF10] a PUT to a streaming lamp answers 200 and
--                 changes only the bridge's REST view; the stream itself never
--                 changes that view; no end-state report follows a stop; after a
--                 stop the lamp keeps the last streamed frame until a command
--                 reaches it. An area's status comes first, the lamp's `mode`
--                 about 1.0 s later.
--   [assumed, AM14] the bridge passes on a faded PUT equal to its REST view, for
--                 an on and an off capture, and the lamp fades from the TV's last
--                 frame (PB3): the put-back's body usually equals that view. AM14
--                 chooses among PB3's named fallbacks if it does not.
--   [assumed, AM15] the area applies no "light state after streaming" of its own
--                 (AF10: none was reported); HUE_END_STATE builds the other answer
--                 (PB13's end-state clause).
--   [assumed, AM16] a PUT's echo comes within PUT_SETTLE_S, a group command's
--                 too.
--   [assumed, AM17] LATE_COMMAND_S covers a Goodnight press to the area's stop.
--
-- Interface (stage 1 §4.2; docs/syncbox-awake-design.md 16.2):
--   e = entertainment.new(ctx)
--   e:fetch_all(done)          GET entertainment_configuration, then entertainment;
--                              replaces the areas; done(ok). The first fetch after load
--                              fires no on_stream; a later one fires it for each area
--                              whose status changed since the last.
--   e:on_container(container)  entertainment_configuration add, update and delete items
--                              (and entertainment items, which keep the lamp map current);
--                              a stream that starts or stops calls on_stream, a stop starts
--                              the restore.
--   e:lamp_mode(rid, streaming, before)   a lamp's `streaming` changed (lights.lua)
--   e:lamp_changed(rid, changed)          an event changed a lamp's view (lights.lua):
--                              `changed` is hue_model.update's list; the echo of a PUT, or
--                              PB13's change after the stream
--   e:settle()                 end of a lights container or fetch: on_lamps_changed(rids)
--                              once with the lamps lamp_mode named since the last settle.
--   e:asked(rid, word, how)    a Control4 command for the lamp reached the bridge (the
--                              driver, bridge/zone_lights.lua; PB2 (b), PB11, PB13): `word`
--                              is light fields (on, brightness, x, y, mirek), { scene =
--                              scene rid }, or nil (a hold, a dim, a level: not carried);
--                              `how` "group" (a group command or a Hue Scene's that went to
--                              Hue: PB13's late echo), "refused" (it never went to Hue), or
--                              nil (a light command). True when it was noted for the late window
--   e:sending(rid, body)       the light queue put a PUT for the lamp on the wire: where it
--                              goes in the order of what is on its way (PB2 (b)); true when
--                              recorded
--   e:sent(rid, body)          the light queue answered a PUT for the lamp (a Control4 PUT
--                              or a put-back): its fields, a put-back's gradient and effect
--                              included, are on their way to the lamp until its echo or
--                              PUT_SETTLE_S (PB2 (b), AC118); true when recorded
--   e:body(rid)                what the restore would send the lamp now: its capture with
--                              the late commands so far merged, the fade included: body, word
--   e:is_streaming(rid), e:stream_label(rid), e:area_label(area), e:areas(), e:row(),
--   e:pre_sync(rid)            (a copy of the capture, with `source` and `streamed`)
--   e:kept(area_id)            the keep window (#586, below): true while the area is inactive,
--                              stopped less than KEEP_CAP_S ago, and ctx.keeping(area_id)
--   e:keeps_lamp(rid)          true while a kept area holds the lamp
--   e:keeping_changed()        a box's keeping flag changed (ctx.keeping's answer for some
--                              area): releases the keeps that ended, re-runs check_restores
--   e:stop()                   every restore and keep timer cancelled (OnDriverDestroyed)
--   entertainment.started_text(area), stopped_text(area), restored_text(area, count, how, detail)
--                              the bridge's Last Action texts (stage 1 §4.4; how, #602;
--                              detail and a self-stop, #613)
--   entertainment.state_body(state, model, extras, duration_ms)   the CLIP v2 light PUT
--                              body of a state, with dynamics.duration when given one
-- Withdrawn 2026-12-05 with the last word (the owner's AQ4 reversed): keeps(),
-- keep_command(), held(), unechoed(), RESTORE_FETCH and its GET, KEEP_COMMANDS.
--
-- The room session (#613; docs/syncbox-restore-design.md 2.1 to 2.9, 5.5):
--   e:session_event(area_id, event, info)  the box's room or click event, after
--                              session.accept: "room_on" and "user_enable" capture,
--                              "room_off" and "user_disable" return; info = { at (epoch
--                              ms), via, seq, ambient }
--   e:session_hello(area_id, room)  a HELLO (never a STATE) said the room "on", "off" or
--                              "unknown": session.reconcile (DD23)
--   e:session_text(area_id)    the line of Held Room State
--   e:session_forget(area_id)  Forget Pairing or an area change at the box: the held
--                              capture (every one with a nil area_id) is dropped, nothing sent
--   e:view_at(rid, t)          the lamp's view as of `t` (the ring of 2.3)
--   e:scene_word(lamps, scene) another scene became active over those lamps (2.5)
--   e:said(set, since)         a word for a lamp of `set` at or after `since` (2.5)
--   entertainment.short_text(area, detail), held_text(area, session)   Last Put-Back and
--                              Held Room State, each at most LINE_MAX bytes
-- More ctx fields (all optional; without them, or with no area a bound box
-- manages, the module is #602's):
--   session(area_id)           { managed, room }: a bound box that names the area said
--                              `sessions` (DD25), and the room it last reported
--   scene_before(lamps, t_cap, busy, overlay) -> { [rid] = fact }   the Hue facts (2.3)
--   scene_now(scene_rid) -> S | nil, recall_scene(rid, opts, done) -> bool   (2.4)
--   als_capture(area, lamps, at_ms, t_cap) -> fact | nil, note; als_check(fact) -> ok,
--                              why, scope; als_activate(fact, done) -> bool   (2.7)
--   bright(room_rid, pre, ambient, phase) -> { bright, source, sensor }   (2.6)
--   dynamic_over(rid) -> bool, room_lamps(rid) -> room_rid, set, settings() -> { up_ms,
--                              away_ms, warm_level }
--   persist_get, persist_set, persist_delete   the session record (SESSION_KEY); without
--                              persist_delete a tombstone {} is written
--   hue_bridge_id()            the Hue bridge's own id, which the record carries
--   on_restored(area, count, how, detail), on_decided(area, result, detail),
--   on_held(area, text, note)  note: a Last Action line for a dropped capture
--
-- ctx fields (http required; the rest optional):
--   http(req, cb)              req = { path, method = "GET" }; the driver adds ip and key;
--                              cb(result) with result.ok, result.json, result.err
--   log, now                   common.log / os.time look-alikes
--   set_timer(delay_ms, fn)    C4:SetTimer(delay_ms, fn), an object with Cancel()
--                              [verified: API 34/_1], as bridge/scenes.lua takes it
--   lights                     the bridge.lights instance, or a function returning it:
--                              its `models` (rid -> normalised light, with `streaming`) and
--                              `devices` (for a service without renderer_reference)
--   on_stream(area, started)   an area started (true) or stopped (false) streaming
--   on_lamps_changed(rids)     some lamps' `streaming` changed; once per settle
--   after_sync()               "Put the lights back" (default) or "As Hue decides"
--   put_back(rid, body, done)  one lamp's put-back PUT body, through the lights queue;
--                              false when it was not queued; done(result) optional
--   recall(scene_rid)          recall a Hue Scene again after the stream (PB11: a scene that
--                              is its lamps' latest late command); false or a raise when it
--                              could not go, and those lamps get their put-back instead
--   on_restored(area, count, how)   the restore of an area sent `count` lamps (count > 0);
--                              how: "before" (every lamp got its state from before the
--                              sync), "late" (a command given as the sync ended), "mixed"
--   queued(rid)                the light queue's PUT for the lamp not yet answered:
--                              pending, inflight (each the queue's fields,
--                              bridge/commands.lua, or nil; a pending put-back's gradient
--                              and effect as `extra`, the CLIP v2 shapes); PB2 (b), PB13 at
--                              the restore
--   label_for(area_id)         who streams to an area (2.0 beta stage 2, #534): the Composer
--                              name of the one sync box bound to the bridge whose area it is
--                              (bridge/syncboxes.lua label_for), else nil; stream_label and
--                              the row say "another app" when it gives no name
--   bound(area_id)             true while a sync box bound to the bridge names the area,
--                              syncing or not (#602, PB3b: the restore waits RESTORE_AFTER_S,
--                              else RESTORE_UNBOUND_S); without it, an area label_for named
--                              during its last stream counts as bound
--   keeping(area_id)           the keep window (2.0 beta 5, #586): true while a bound sync box
--                              that names the area says keeping true (bridge/syncboxes.lua
--                              keeping); optional, false without it
-- An area handed to on_stream, on_restored and returned by areas() is a copy:
-- { id, id_v1, name, kind, status, streamer, lamps = { rid... }, streaming }.
--
-- The put-back (docs/syncbox-awake-design.md 10.2, rewritten 2026-12-05; the
-- owner, AQ4 reversed: "override their changes in deference to what the
-- original state was ... You want the lights to come back up like they do at
-- the movies. Or in the case of a bright room just fade away"). Terms: a lamp
-- is held from the first of its area's active status or its own streaming
-- report until its put-back is queued or dropped; its capture (pre[rid]) is
-- its state from before the sync, with `source` ("before", or "first_sight"
-- when it already streamed at its first report) and `streamed` (it reported
-- streaming in the period).
--   - The capture (PB2): one per held period, taken while the lamp still reads
--     normal (the area's status comes before the lamp's mode), with what was on
--     its way to the lamp then laid over it, field by field, in the order it
--     went to Hue: a light-queue PUT still queued or in flight (ctx.queued; the
--     one in flight where it went out, e:sending), one answered less than
--     PUT_SETTLE_S ago without its echo (e:sent, ordered where it went out; the
--     last sync's put-back among them), and the fields of a command noted for
--     the lamp (e:asked; not one refused) less than PUT_SETTLE_S ago without
--     its echo; a colour among them drops the view's gradient and effect, and
--     a put-back's own points and effect come back with its colour (N2,
--     AC118). Never replaced: no fetch, event, echo or command
--     touches it while the lamp streams or a kept area holds it (#598 fault 1).
--     A lamp that already streams at its first report is captured from the view
--     then, logged (first sight, PB10).
--   - The capture wins (PB1, PB6): the put-back sends it whatever the REST view
--     reads and whatever was asked of the lamp during the sync, from Control4
--     (refused, the driver's PB12) or Hue (the Hue app, a switch, a scene, a Hue
--     automation): that is overridden.
--   - The late window (PB11, R8): a Control4 command for a held lamp that comes
--     while it still reads as syncing (a keep included) is noted with its time
--     (e:asked; at most LATE_KEEP, the oldest dropped). At the restore the notes
--     from LATE_COMMAND_S before the area's stop on are merged over the capture
--     in order (overlay), so a Goodnight's off, given as the box stops, fades the
--     lamp out. A scene that is a lamp's latest such note: no PUT for it, the
--     scene recalled again once after the stream (ctx.recall). A hold (nil word)
--     carries nothing. LATE_COMMAND_S = 0 merges nothing (the strict reading).
--   - The wait (PB3b): when an area stops and After A Sync Ends is "Put the
--     lights back", it waits until none of its lamps streams (a lamp streaming
--     in another active area does not hold it up), then RESTORE_AFTER_S when a
--     bound box names the area, RESTORE_UNBOUND_S otherwise ("another app"),
--     whose resync pauses nothing keeps. A stream that returns cancels it.
--   - Always send, only to lamps that streamed, faded (PB3): every lamp of the
--     area that reported streaming in its held period, does not stream now and
--     is held by no other active or kept area gets one PUT of its capture (with
--     the late commands merged), whether or not the view already reads it (a
--     stream leaves the lamp in the TV's last frame whatever the view says), with
--     dynamics.duration = PUT_BACK_FADE_MS, an off body and an on body alike. A
--     lamp that never streamed gets nothing (a command it obeyed stands).
--   - The body (PB3, N2): a bare off, or on with brightness and colour in one
--     body; a gradient's points and an effect that runs from the capture go with
--     an on body, unless a late command carried a colour (it wins alone).
--   - PB4: a streamed lamp with no model at the restore gets its capture,
--     logged; one with no capture gets nothing, logged at its report.
--   - PB5 (As Hue decides): no PUT, the capture and the late commands dropped at
--     the stop.
--   - PB13: after the lamp's own normal report and before its put-back is sent,
--     a Control4 command for it (e:asked) or a change to its view reached the
--     lamp itself: its put-back is dropped, so a word given after the sync ended
--     stands; so is that of a lamp whose light-queue PUT is pending or in flight
--     at the restore. Not for a view change less than PUT_SETTLE_S after a note
--     made while the lamp streamed (the late echo of a group command or a scene
--     recall reached only the view), and with HUE_END_STATE not for one in the
--     RESTORE_AFTER_S after the report (Hue's own end state, no one's word: the
--     put-back overrides it).
-- Everything is kept in memory only: after a reload a lamp that streams at the
-- first fetch is held (its capture "first_sight") and put back at its stop;
-- one that reads normal at the first fetch is never put back (PB10); the notes
-- of the late window are lost with the reload.
--
-- Control4's lighting guidelines (docs/c4-lighting-guidelines.md; the light_v2
-- best practices, docs/syncbox-awake-design.md section 12): one PUT carries a
-- lamp's on, level, colour and the fade together, as the best practice on
-- consecutive brightness and colour commands asks (one dynamics.duration a
-- request, D9); an off capture goes as a bare off, so no colour is set on a
-- lamp that stays off; the lamp moves to its state over PUT_BACK_FADE_MS, the
-- time a tap on these drivers takes over the whole range (L15, L16), as a
-- Control4 dimmer moves to a target over a rate; a change that reached the
-- lamp after its stream is never overwritten (PB13). Departures (the capture
-- winning over a command given during the film, the owner's own exception;
-- PB4, PB10, PB14, the wait of PB3b) are D21's, written under it by the
-- coordinator.
--
-- The room session (#613) changes three rules for an area a bound box manages
-- (DD19 to DD25): the capture is taken at the room's power-on or a Control4
-- start (session_event), as of `t_cap` from the lamp ring, with the Hue
-- scene and Advanced Lighting facts, for every lamp of the area at once; a
-- stop of the stream is a self-stop and puts nothing back (DD21); the return
-- runs at the room's off or a Control4 stop, after the wait (no lamp streams,
-- at most RETURN_WAIT_MAX_S, then RESTORE_AFTER_S), through bridge/restore.lua's
-- plan, which this module executes: the puts, PB11's late scenes, the Hue
-- recalls (chained where their scopes overlap), then the one Advanced
-- Lighting activation; every send later than the plan is checked again
-- (2.4 "Deferred sends"). A word (2.5), a Control4 command or a Hue-side
-- change, at or after `since` cancels what it touches; this module's own
-- echoes, its recalls' and Hue's late re-read of a fade, and the burst of its
-- own activation are none. The capture is persisted (SESSION_KEY) and
-- reconciled with the box's first hello after a restart. An area with no open
-- session keeps #602's put-back at every stop (DD25), with the fades of the
-- two dealer properties when ctx.settings gives them.
--
-- The keep window (#586; docs/syncbox-resync-design.md §7.5): a sync box
-- that keeps Control4's intent that it syncs (the Resume Guard) rides out an
-- HDMI resync, which stops the stream for a few seconds and starts it again.
-- While a bound box says keeping true for an area that has stopped, the area
-- is "kept" for at most KEEP_CAP_S from its stop, and three things hold:
--   - no put-back: check_restores arms no restore timer for a kept area (it
--     arms it when the box says false, or at the cap, whichever is first; a
--     stream that starts again cancels the restore as always);
--   - the stream label holds: stream_label counts a kept area as holding its
--     lamps, so the lamps' devices keep reading the box's own name;
--   - the lamps keep reading as streaming: while a kept area holds a lamp,
--     keeps_lamp(rid) is true and bridge/lights.lua keeps the lamp model's
--     `streaming` true although Hue reports the lamp "normal" (zone lights,
--     scenes and the command guard read that flag). When the keep ends,
--     keeping_changed hands the lamps back with lights:release_stream and then
--     the put-back is armed as usual (PB3b's wait later).
-- An area is kept only after a stop this module saw (a stream that stopped
-- before this driver loaded is not), and only while it is on the bridge's
-- list; an area deleted in Hue is not kept. The cap rechecks by a timer, so
-- that a box that never says false still ends the keep. A sync box's cure
-- (docs/syncbox-awake-design.md 7.6, PB7) is kept the same way: the box says
-- keeping true through its window.
--
-- Callback rules as in bridge/lights.lua: the GETs run serially, chained from
-- the http callbacks (OnDone callbacks); on_container runs inside OnBodyChunk
-- and starts no transfer (a restore only ever starts from its timer); every
-- callback the module makes, and every timer body, is pcall-wrapped.

local hue_model = require("bridge.hue_model")
local util = require("bridge.util")
local rows = require("bridge.rows")
local num = require("common.num")
local log = require("common.log")

-- The session's rules and memory structures (bridge/session.lua, 5.13) and
-- the planner (bridge/restore.lua, 5.1) are required where a managed area
-- needs them, never at load: an area no bound box manages runs none of their
-- code, so #602's put-back stands without them. Neither requires this module.
local function session_mod()
	return require("bridge.session")
end

local function restore_mod()
	return require("bridge.restore")
end

-- The session constants this module reads (5.0), each its contract value
-- when bridge/session.lua does not give a number.
local SESSION_DEFAULTS = { ACCEPT_PAST_S = 30, ACCEPT_FUTURE_S = 5, SESSION_MAX_H = 14, RETURN_WAIT_MAX_S = 60,
	SELF_STOP_SAY_S = 30 }

local function session_const(name)
	local ok, mod = pcall(require, "bridge.session")
	local value = ok and type(mod) == "table" and num.finite(mod[name]) or nil
	return value or SESSION_DEFAULTS[name]
end

-- bridge/als.lua's switch and its burst window (2.7, 5.0): (false, 5)
-- without the module. Read at each use: the coordinator flips ENABLED when
-- the probes pass.
local function als_flags()
	local ok, mod = pcall(require, "bridge.als")
	if not ok or type(mod) ~= "table" then
		return false, 5
	end
	return mod.ENABLED == true, num.finite(mod.BURST_S) or 5
end

local entertainment = {}
entertainment.__index = entertainment

-- The two serial GETs of a resync (design §6.2).
entertainment.RESOURCES = {
	{ kind = "configuration", path = "/clip/v2/resource/entertainment_configuration" },
	{ kind = "entertainment", path = "/clip/v2/resource/entertainment" },
}

-- Seconds after the last of an area's lamps stops streaming before the
-- put-back goes out when a bound box names the area (PB3b): a box's resync
-- pauses the stream 6 to 11 s (AF9), and the keep window rides those out.
entertainment.RESTORE_AFTER_S = 3

-- The same for an area no bound box names ("another app", PB3b): nothing
-- keeps those streams through a resync, and the put-back would otherwise
-- light the room for the rest of every pause [assumed: other streamers pause
-- as a box does].
entertainment.RESTORE_UNBOUND_S = 12

-- How long a PUT answered without its echo, or a command noted for a lamp no
-- sync holds, is still on its way to the lamp (PB2 (b)), and how long after a
-- note made while the lamp streamed a view change is its late echo (PB13)
-- [assumed: the echo comes within 3 s; AM16].
entertainment.PUT_SETTLE_S = 3

-- The put-back's fade (PB3; docs/syncbox-awake-design.md section 12): the
-- dynamics.duration of every put-back body, on and off alike, in ms. 3000 is
-- these drivers' tap over the whole range (#421 D3, L15, L16), so the lamp
-- comes back as a Control4 dimmer moves, never faster; one duration a request
-- (D9), within Hue's 6 000 000 ms (#430 D20). The owner tunes it after AM14.
entertainment.PUT_BACK_FADE_MS = 3000

-- PB11 (R8): a Control4 command noted for a held lamp at most this many
-- seconds before its area's stop, or after it, is the lamp's state after the
-- sync; 0 builds the strict reading (every command during the sync dropped)
-- [assumed: covers a Goodnight press to the area's stop, a slow box request
-- included; AM17].
entertainment.LATE_COMMAND_S = 10

-- PB11: the notes kept per held lamp, the oldest dropped.
entertainment.LATE_KEEP = 16

-- PB13's end-state clause (AM15 chooses): true where the area applies a
-- "light state after streaming" of its own, which lands after the lamp's
-- normal report and is no word of anyone's.
entertainment.HUE_END_STATE = false

-- The values of the bridge's property After A Sync Ends (contract §4.4;
-- the third, #613 DD10: each lamp that synced gets its own state back, no
-- scene, no activation, no warm white).
entertainment.PUT_BACK = "Put the lights back"
entertainment.AS_HUE = "As Hue decides"
entertainment.LAMPS_ONLY = "Put each lamp back only"
entertainment.AFTER_SYNC = { entertainment.PUT_BACK, entertainment.AS_HUE, entertainment.LAMPS_ONLY }

-- #613 (5.0): with no restore waiting and no open session a word is
-- forgotten after this many seconds (2.5).
entertainment.WORD_KEEP_S = 60

-- Hue's late re-read of a fade [verified: docs/tap-stop-design.md 236]: the
-- own window of 2.5 is the answer plus PUT_SETTLE_S plus, for a fade, the
-- fade plus this.
entertainment.HUE_REREAD_S = 10

-- The defaults of the two fade properties (2.8), Lights Come Up Over and
-- Lights Fade Away Over, in ms, and of Warm White Level (%), 0 meaning never.
-- Without a ctx.settings the module uses PUT_BACK_FADE_MS for both and builds
-- no warm white.
entertainment.UP_MS = 10000
entertainment.AWAY_MS = 5000
entertainment.WARM_LEVEL = 40

-- The one persisted key of the session record (2.3, DD12).
entertainment.SESSION_KEY = "restore_session"

-- Later flips of a lamp's `streamed` are written at most once in this many
-- seconds (the first lamp's at once, 2.3).
entertainment.SAVE_DEBOUNCE_S = 5

-- How long a put-back this module queued waits to go out and be answered
-- before its mark is forgotten (the own window of 2.5 starts at its sending).
entertainment.OWN_WAIT_S = 60

-- Last Put-Back and Held Room State: one line each (2.9, L73), a scene's name
-- capped first.
entertainment.LINE_MAX = 75
entertainment.NAME_CAP = 24

-- The box's four events (2.2, DD19): what each does.
entertainment.SESSION_EVENTS = { room_on = "capture", user_enable = "capture", room_off = "return",
	user_disable = "return" }

-- The keep window's cap, in seconds from the area's stop: the Resume Guard's
-- hold (HOLD_MS, 20 s as shipped) plus 5 s, so the cap outlasts the box's hold
-- by a read or two (docs/syncbox-resync-design.md §7.5).
entertainment.KEEP_CAP_S = 25

-- Who streams, as the devices and the row say it when no bound sync box
-- names itself for the area (ctx.label_for; docs/hdmi-sync-stage2-design.md
-- §6, contracts C7).
entertainment.OTHER_APP = "another app"

-- The row (contract §4.4) and what it reads without areas.
entertainment.ROW = "Entertainment Areas"
entertainment.NONE = "None"

-- A capture: the model's fields the put-back reads (#602: the gradient's
-- points and mode, and the effect, PB3).
local PRE_FIELDS = { "on", "brightness", "x", "y", "mirek", "color_mode", "gradient", "gradient_mode", "effect" }

-- The fields of hue_model.update's list that change a lamp's view (lamp_changed).
local VIEW_FIELDS = { on = true, brightness = true, x = true, y = true, mirek = true, color_mode = true,
	gradient = true, effect = true }

-- The light fields a noted word keeps (e:asked), as the light queue takes them.
local WORD_FIELDS = { "on", "brightness", "x", "y", "mirek" }

-- Hue's mirek range when the lamp's own is unknown (bridge/commands.lua's DEFAULT_LIMITS).
local MIREK_MIN, MIREK_MAX = 153, 500

-- Hue's longest dynamics.duration, in ms (bridge/commands.lua's RATE_MAX, #430 D20).
local DURATION_MAX_MS = 6000000

local ROW_SEP = " | "

local function copy_list(list)
	local out = {}
	for i, v in ipairs(type(list) == "table" and list or {}) do
		out[i] = v
	end
	return out
end

local function contains(list, value)
	for _, v in ipairs(type(list) == "table" and list or {}) do
		if v == value then
			return true
		end
	end
	return false
end

-- A gradient's points ({ x, y } each) copied, or nil for none.
local function copy_points(points)
	if type(points) ~= "table" or #points == 0 then
		return nil
	end
	local out = {}
	for i, p in ipairs(points) do
		out[i] = { x = p.x, y = p.y }
	end
	return out
end

local function snapshot(model)
	local out = {}
	for _, name in ipairs(PRE_FIELDS) do
		out[name] = model[name]
	end
	out.gradient = copy_points(model.gradient)
	return out
end

local function has_points(points)
	return type(points) == "table" and #points > 0
end

-- An effect that runs (anything but none).
local function active_effect(name)
	return type(name) == "string" and name ~= hue_model.NO_EFFECT
end

-- A light PUT body's gradient points ({ x, y } each), their mode and its
-- effect, in the CLIP v2 shapes state_body writes (gradient.points[i].color.xy,
-- gradient.mode, effects.effect); nil for each that is absent, and no points
-- (nor mode) when one point is no pair of numbers.
local function body_extras(body)
	if type(body) ~= "table" then
		return nil, nil, nil
	end
	local points, mode, effect
	local g = body.gradient
	if type(g) == "table" and type(g.points) == "table" and #g.points > 0 then
		points = {}
		for i, p in ipairs(g.points) do
			local xy = type(p) == "table" and type(p.color) == "table" and p.color.xy or nil
			local x = type(xy) == "table" and num.finite(xy.x) or nil
			local y = type(xy) == "table" and num.finite(xy.y) or nil
			if not (x and y) then
				points = nil
				break
			end
			points[i] = { x = x, y = y }
		end
		mode = points and type(g.mode) == "string" and g.mode or nil
	end
	if type(body.effects) == "table" and type(body.effects.effect) == "string" then
		effect = body.effects.effect
	end
	return points, mode, effect
end

-- One request's fields (the light queue's: on, brightness, x, y, mirek, and a
-- stop's level) over a state, in place, in the order bridge/commands.lua
-- merges them: the colour, then the brightness (0 is off, above 0 on), then an
-- explicit `on`. A relative dim's end is unknown and changes nothing. A colour
-- drops the state's gradient and effect, as an asked colour does outside a
-- sync; a put-back's own points and effect (`gradient`, `gradient_mode` and
-- `effect` from its body, fields_of_body, or the light queue's `extra` beside
-- its fields, the CLIP v2 shapes) then come back with it on a lamp left on
-- (N2, AC118). True when it set a colour.
local function overlay(word, f)
	if type(f) ~= "table" then
		return false
	end
	local colour = false
	local mirek = num.finite(f.mirek)
	if mirek then
		word.mirek, word.color_mode = mirek, "ct"
		colour = true
	end
	local x, y = num.finite(f.x), num.finite(f.y)
	if x and y then
		word.x, word.y, word.color_mode = x, y, "xy"
		colour = true
	end
	local brightness = num.finite(f.brightness)
	if f.dim == "stop" then
		brightness = num.finite(f.level) or brightness
	elseif f.dim ~= nil then
		brightness = nil
	end
	if brightness then
		if brightness <= 0 then
			word.on = false
		else
			word.on, word.brightness = true, brightness
		end
	end
	if f.on == true or f.on == "true" then
		word.on = true
	elseif f.on == false or f.on == "false" then
		word.on = false
	end
	if colour then
		word.gradient, word.gradient_mode, word.effect = nil, nil, nil
	end
	if word.on ~= false then
		local points, mode, effect = f.gradient, f.gradient_mode, f.effect
		if type(f.extra) == "table" then
			points, mode, effect = body_extras(f.extra)
		end
		if has_points(points) then
			word.gradient, word.gradient_mode = copy_points(points), mode
		end
		if active_effect(effect) then
			word.effect = effect
		end
	end
	return colour
end

-- The light fields of a Control4 command (e:asked's word) copied, the
-- queue's own keys (rate, urgent, group, paced) left out; a hold's stop keeps
-- its level for the capture (`dim` "stop", `level`). nil when it carries none.
local function copy_fields(word)
	if type(word) ~= "table" then
		return nil
	end
	local out, any = {}, false
	for _, name in ipairs(WORD_FIELDS) do
		if word[name] ~= nil then
			out[name], any = word[name], true
		end
	end
	if word.dim == "stop" and word.level ~= nil then
		out.dim, out.level, any = "stop", word.level, true
	elseif word.dim ~= nil then
		return nil
	end
	return any and out or nil
end

-- A CLIP v2 light PUT body's fields in the light queue's terms (on,
-- brightness, x, y, mirek), and a put-back's gradient points, their mode and
-- its effect (body_extras), for e:sending and e:sent.
local function fields_of_body(body)
	local fields = {}
	if type(body) ~= "table" then
		return fields
	end
	if type(body.on) == "table" and type(body.on.on) == "boolean" then
		fields.on = body.on.on
	end
	if type(body.dimming) == "table" then
		fields.brightness = num.finite(body.dimming.brightness)
	end
	if type(body.color) == "table" and type(body.color.xy) == "table" then
		fields.x, fields.y = num.finite(body.color.xy.x), num.finite(body.color.xy.y)
	end
	if type(body.color_temperature) == "table" then
		fields.mirek = num.finite(body.color_temperature.mirek)
	end
	fields.gradient, fields.gradient_mode, fields.effect = body_extras(body)
	return fields
end

local function touches_view(changed)
	for _, name in ipairs(type(changed) == "table" and changed or {}) do
		if VIEW_FIELDS[name] then
			return true
		end
	end
	return false
end

-- The area as the callbacks and areas() see it: a copy, with `streaming`.
local function view(area)
	return {
		id = area.id,
		id_v1 = area.id_v1,
		name = area.name,
		kind = area.kind,
		status = area.status,
		streamer = area.streamer,
		lamps = copy_list(area.lamps),
		streaming = area.status == "active",
	}
end

local function sorted_keys(map)
	local out = {}
	for key in pairs(map) do
		out[#out + 1] = key
	end
	table.sort(out)
	return out
end

-- True when fn(rid) is true for a lamp of `set`: a set ({ [rid] = true }) or
-- a list ({ rid, ... }); stops at the first.
local function any_rid(set, fn)
	for k, v in pairs(type(set) == "table" and set or {}) do
		local rid = type(k) == "number" and v or (v and k or nil)
		if type(rid) == "string" and fn(rid) then
			return true
		end
	end
	return false
end

-- The lamps of a set or a list, as a set.
local function set_of(list)
	local out = {}
	any_rid(list, function(rid)
		out[rid] = true
	end)
	return out
end

-- Two views (PRE_FIELDS) alike, a gradient's points aside.
local function same_view(a, b)
	for _, name in ipairs(PRE_FIELDS) do
		if name ~= "gradient" and a[name] ~= b[name] then
			return false
		end
	end
	return true
end

-- A ctx function called pcall-wrapped: its answers, or nothing (a missing
-- function, or a raise, logged as `what`).
local function call(ctx, what, ...)
	local fn = ctx[what]
	if type(fn) ~= "function" then
		return nil
	end
	local result = { pcall(fn, ...) }
	if not result[1] then
		ctx.log.warn("entertainment: %s failed: %s", what, util.echo(result[2], util.LOG_MAX))
		return nil
	end
	return unpack(result, 2, table.maxn(result))
end

-- A scene's name for a text (2.9): its display name, capped at NAME_CAP.
local function cap_name(name)
	local text = util.display_name(name)
	return util.echo(text ~= "" and text or "?", entertainment.NAME_CAP)
end

-- A count for a text: a whole number, 0 for none.
local function count_of(value)
	return num.int(value, 0) or 0
end

function entertainment.new(ctx)
	ctx = ctx or {}
	assert(type(ctx.http) == "function", "entertainment.new: ctx.http is required")
	ctx.log = ctx.log or log
	ctx.now = ctx.now or os.time
	ctx.set_timer = ctx.set_timer or function(delay_ms, fn)
		return C4:SetTimer(delay_ms, fn)
	end
	ctx.on_stream = ctx.on_stream or function() end
	ctx.on_lamps_changed = ctx.on_lamps_changed or function() end
	ctx.on_restored = ctx.on_restored or function() end
	ctx.keeping = ctx.keeping or function() return false end
	ctx.after_sync = ctx.after_sync or function()
		return entertainment.PUT_BACK
	end
	ctx.put_back = ctx.put_back or function(rid)
		ctx.log.warn("entertainment: no put_back in ctx; %s not put back", tostring(rid))
		return false
	end
	return setmetatable({
		ctx = ctx,
		by_id = {},       -- area id -> hue_model.entertainment_area() record
		owners = {},      -- entertainment service rid -> light rid
		pre = {},         -- light rid -> its capture (PRE_FIELDS, source, streamed, notes, ...) while it is held
		answered = {},    -- light rid -> { fields, at, n }: a PUT answered, its echo not yet seen (PB2 (b))
		on_way = {},      -- light rid -> { { fields, at, n }... }: commands noted for a lamp no sync holds (PB2 (b))
		wire = {},        -- light rid -> { fields, n }: the light queue's PUT that went out last, until its answer
		seq = 0,          -- the order in which the records above went to Hue (n)
		changed = {},     -- light rid -> true: lamp_mode named it since the last settle()
		restores = {},    -- area id -> { area (a view), lamps, timer, stopped_at } waiting to go out
		stopped = {},     -- area id -> ctx.now() at the stop this module saw, until the stream returns (#586)
		capped = {},      -- area id -> true once the keep's cap timer fired (#586)
		pending = {},     -- area id -> ctx.now() of the first leaving lamp report while the area read active and kept (#586)
		held_areas = {},  -- area id -> true while this module holds the lamps of a kept area (#586)
		keep_timers = {}, -- area id -> the cap's timer (#586)
		named = {},       -- area id -> true once label_for named it during its last stream (PB3b without ctx.bound)
		fetched = false,  -- a fetch_all has succeeded since load
		-- #613: the room session.
		sessions = {},    -- area id -> the open session { at, trigger, room_at, ambient, started, als, armed, lamps, ... }
		loaded = {},      -- area id -> a persisted session record a hello has not reconciled yet (2.3)
		hello_room = {},  -- area id -> the room the box's last HELLO said
		rings = {},       -- light rid -> session.ring_new(): its views with the time heard (2.3)
		words = {},       -- light rid -> { { at, n, how, streaming }... }: Control4 and Hue-side words (2.5)
		own = {},         -- light rid -> until when its view changes are this module's own PUT's echo (2.5)
		mine = {},        -- light rid -> { at, fade_s }: a put-back this module queued, not yet answered
		recalled_until = {}, -- light rid -> until when its view changes are this module's recall's (2.5)
		burst_until = {}, -- light rid -> until when commands for it are this module's activation's burst (2.5)
		active_since = {}, -- area id -> ctx.now() when its stream last started (the self-stop line, 2.9)
		sessions_on = false, -- a bound box manages some area: the ring is kept
		record_written = false, -- a session record was persisted this run (its delete is then due)
		save_timer = nil, -- the debounced write of later `streamed` flips
	}, entertainment)
end

-- pcall wrapper for callbacks and timer bodies; failures are logged, not raised.
function entertainment:protect(what, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		self.ctx.log.error("entertainment: %s failed: %s", what, tostring(err))
	end
	return ok, err
end

-- The lights module, read at each use (it may be created after this one).
function entertainment:lights_module()
	local lights = self.ctx.lights
	if type(lights) == "function" then
		local ok, value = pcall(lights)
		lights = ok and value or nil
	end
	return type(lights) == "table" and lights or nil
end

-- A lamp's normalised light (hue_model.light), or nil.
function entertainment:model(rid)
	local lights = self:lights_module()
	local models = lights and lights.models
	local model = type(models) == "table" and rid ~= nil and models[rid] or nil
	return type(model) == "table" and model or nil
end

function entertainment:is_streaming(rid)
	local model = self:model(rid)
	return model ~= nil and model.streaming == true
end

-- The name ctx.label_for gives an area id (a bound sync box's Composer name,
-- through util.display_name), or nil: no label_for, no answer, an empty or
-- non-string one, or a raise (logged).
function entertainment:label_of(area_id)
	local label_for = self.ctx.label_for
	if type(label_for) ~= "function" or area_id == nil then
		return nil
	end
	local ok, label = pcall(label_for, area_id)
	if not ok then
		self.ctx.log.warn("entertainment: label_for failed: %s", util.echo(label, util.LOG_MAX))
		return nil
	end
	if type(label) ~= "string" then
		return nil
	end
	label = util.display_name(label)
	if label == "" then
		return nil
	end
	self.named[area_id] = true
	return label
end

-- Who a streaming lamp follows (contracts C7): the label of the first active
-- (or kept, #586) area holding it (by id) that has one, else "another app";
-- nil while it does not stream.
function entertainment:stream_label(rid)
	if not self:is_streaming(rid) then
		return nil
	end
	for _, id in ipairs(sorted_keys(self.by_id)) do
		local area = self.by_id[id]
		if contains(area.lamps, rid) and (area.status == "active" or self:kept(id)) then
			local label = self:label_of(id)
			if label then
				return label
			end
		end
	end
	return entertainment.OTHER_APP
end

-- Who an active area's stream comes from (the row's "syncing: ..." text and
-- the log): its label, else "another app".
function entertainment:area_label(area)
	return self:label_of(type(area) == "table" and area.id or nil) or entertainment.OTHER_APP
end

-- After A Sync Ends: "As Hue decides" or "Put each lamp back only" when the
-- property says so, else the default.
function entertainment:after_sync()
	local ok, value = pcall(self.ctx.after_sync)
	if ok and (value == entertainment.AS_HUE or value == entertainment.LAMPS_ONLY) then
		return value
	end
	return entertainment.PUT_BACK
end

-- The three dealer properties (ctx.settings, 2.8), read when a restore runs:
-- { up_ms, away_ms, warm_level }, each within its range or its default; nil
-- without ctx.settings or when it raises (one fade, PUT_BACK_FADE_MS, and no
-- warm white).
function entertainment:settings()
	if type(self.ctx.settings) ~= "function" then
		return nil
	end
	local ok, s = pcall(self.ctx.settings)
	if not ok then
		self.ctx.log.warn("entertainment: settings failed: %s", util.echo(s, util.LOG_MAX))
		return nil
	end
	s = type(s) == "table" and s or {}
	return {
		up_ms = num.int(num.clamp(s.up_ms, 0, DURATION_MAX_MS)) or entertainment.UP_MS,
		away_ms = num.int(num.clamp(s.away_ms, 0, DURATION_MAX_MS)) or entertainment.AWAY_MS,
		warm_level = num.clamp(s.warm_level, 0, 100) or entertainment.WARM_LEVEL,
	}
end

-- The fade of a put-back by its end state (2.8, DD8): away for an off, up
-- for anything else; PUT_BACK_FADE_MS for both without settings.
local function fade_for(state, settings)
	if type(settings) ~= "table" then
		return entertainment.PUT_BACK_FADE_MS
	end
	if type(state) == "table" and state.on == false then
		return settings.away_ms
	end
	return settings.up_ms
end

-- The keep window (#586) ------------------------------------------------------------

-- ctx.keeping(area_id) as a boolean: true only for true; a raise is logged
-- and reads false.
function entertainment:keeping(area_id)
	local ok, value = pcall(self.ctx.keeping, area_id)
	if not ok then
		self.ctx.log.warn("entertainment: keeping failed: %s", util.echo(value, util.LOG_MAX))
		return false
	end
	return value == true
end

-- True while the area is on the list and inactive, its stop was seen less
-- than KEEP_CAP_S ago (and its cap timer has not fired), and a bound box says
-- it keeps the area.
function entertainment:kept(area_id)
	local area = area_id ~= nil and self.by_id[area_id] or nil
	if not area or self.capped[area_id] then
		return false
	end
	-- An area that still reads active is kept only from a lamp's leaving report
	-- that came before the area's own stop (keeps_lamp's `leaving`, #586).
	local at = area.status == "active" and self:pending_since(area_id) or self.stopped[area_id]
	if at == nil or (area.status == "active" and self.pending[area_id] == nil) then
		return false
	end
	if self.ctx.now() - at >= entertainment.KEEP_CAP_S then
		return false
	end
	return self:keeping(area_id)
end

-- The cap's timer of a keep, armed once for the rest of the window.
function entertainment:arm_cap(id)
	if self.keep_timers[id] then
		return
	end
	local left = entertainment.KEEP_CAP_S - (self.ctx.now() - (self.stopped[id] or self.ctx.now()))
	local mine
	local ok, timer = pcall(self.ctx.set_timer, math.max(left, 0) * 1000, function()
		if self.keep_timers[id] ~= mine then
			return  -- cancelled, or replaced by a later keep's
		end
		self.keep_timers[id] = nil
		self.capped[id] = true
		self:protect("keep cap", self.keeping_changed, self)
	end)
	if ok and timer ~= nil then
		mine = timer
		self.keep_timers[id] = timer
	else
		self.ctx.log.warn("entertainment: no timer for the keep of an area: %s; it is released at the next check",
			util.echo(ok and "none" or timer, util.LOG_MAX))
	end
end

-- A kept area is held: its keep is remembered (so that its end releases the
-- lamps) and its cap timer armed.
function entertainment:track_keep(id)
	if not self.held_areas[id] then
		self.held_areas[id] = true
		self.ctx.log.debug("entertainment: %s is kept: a sync box keeps its sync through a pause",
			self.by_id[id] and self.by_id[id].name or id)
	end
	self:arm_cap(id)
end

-- The end of an area's keep window: its timer cancelled, the flags cleared.
-- `forget` also clears the stop (the stream is back, or the area is gone).
function entertainment:end_keep(id, forget)
	local timer = self.keep_timers[id]
	if timer then
		self.keep_timers[id] = nil
		pcall(timer.Cancel, timer)
	end
	self.held_areas[id] = nil
	self.pending[id] = nil  -- a leaving report counts for this keep only, never a later stop's
	local area = self.by_id[id]
	if forget or (area and area.status == "active") then
		self.stopped[id], self.capped[id] = nil, nil
	end
end

-- The time of an area's pending keep, or nil. A pending older than the cap
-- is stale (the lamps streamed again, or the box stopped keeping, and the
-- area never stopped): it is dropped, so a later real stop starts its own.
function entertainment:pending_since(id)
	local at = self.pending[id]
	if at ~= nil and self.ctx.now() - at >= entertainment.KEEP_CAP_S then
		self.pending[id] = nil
		return nil
	end
	return at
end

-- True while a kept area holds the lamp: lights.lua keeps such a lamp's model
-- streaming (and remembers the area's keep here).
-- `leaving` (lights.lua's hold_stream, a "normal" report of a lamp that
-- streamed) also counts an area that still reads active while its box says
-- keeping: that report may come before, or in the container of, the area's
-- inactive status. The area is then pending from now, and its cap runs from here.
function entertainment:keeps_lamp(rid, leaving)
	for _, id in ipairs(sorted_keys(self.by_id)) do
		local area = self.by_id[id]
		if contains(area.lamps, rid) then
			if leaving and area.status == "active" and self:pending_since(id) == nil
				and not self.capped[id] and self:keeping(id) then
				self.pending[id] = self.ctx.now()
			end
			if self:kept(id) then
				self:track_keep(id)
				return true
			end
		end
	end
	return false
end

-- Every area whose keep has ended since it was tracked: the lamps no kept
-- area holds any more go back to lights.lua (release_stream), which sets their
-- `streaming` false, tells their devices and zone lights, and has lamp_mode
-- called. Returns the number of lamps handed back.
function entertainment:release_ended()
	local rids, seen = {}, {}
	for _, id in ipairs(sorted_keys(self.held_areas)) do
		if not self:kept(id) then
			local area = self.by_id[id]
			local restore = self.restores[id]
			local lamps = area and area.lamps or (restore and restore.lamps) or {}
			self:end_keep(id)
			self.ctx.log.debug("entertainment: the keep of %s is over", area and area.name or id)
			for _, rid in ipairs(lamps) do
				if not seen[rid] and not self:keeps_lamp(rid) then
					seen[rid] = true
					rids[#rids + 1] = rid
				end
			end
		end
	end
	local lights = #rids > 0 and self:lights_module() or nil
	if lights and type(lights.release_stream) == "function" then
		table.sort(rids)
		self:protect("release_stream", lights.release_stream, lights, rids)
	end
	return #rids
end

-- A box's keeping flag (or its area) changed: the keeps that ended release
-- their lamps, the areas that are kept now are tracked, and the waiting
-- restores are checked (a restore the keep held back arms its timer).
function entertainment:keeping_changed()
	local released = self:release_ended()
	for _, id in ipairs(sorted_keys(self.by_id)) do
		if not self.held_areas[id] and self:kept(id) then
			self:track_keep(id)
		end
	end
	if released > 0 then
		self:settle()
	else
		self:check_restores()
	end
end

-- Coverage ------------------------------------------------------------------------

-- True when an active area other than `except_id` holds the lamp.
function entertainment:held_active(rid, except_id)
	for id, area in pairs(self.by_id) do
		if id ~= except_id and area.status == "active" and contains(area.lamps, rid) then
			return true
		end
	end
	return false
end

-- True when a kept area other than `except_id` holds the lamp (PB3: its
-- put-back waits for that area's).
function entertainment:kept_elsewhere(rid, except_id)
	for _, id in ipairs(sorted_keys(self.by_id)) do
		if id ~= except_id and contains(self.by_id[id].lamps, rid) and self:kept(id) then
			return true
		end
	end
	return false
end

-- True when an active area, a waiting restore or an open session (#613)
-- other than `except_id` still needs the lamp's capture.
function entertainment:covered(rid, except_id)
	if self:held_active(rid, except_id) then
		return true
	end
	for id, restore in pairs(self.restores) do
		if id ~= except_id and contains(restore.lamps, rid) then
			return true
		end
	end
	local cap = self.pre[rid]
	return cap ~= nil and cap.session ~= nil and cap.session ~= except_id and self.sessions[cap.session] ~= nil
end

-- What was on its way to a lamp (PB2 (b)) ----------------------------------------------

function entertainment:next_seq()
	self.seq = self.seq + 1
	return self.seq
end

-- The light queue's PUT for the lamp not yet answered: pending, inflight
-- (ctx.queued, pcall-wrapped; nil, nil without it).
function entertainment:queued(rid)
	local queued = self.ctx.queued
	if type(queued) ~= "function" then
		return nil, nil
	end
	local ok, pending, inflight = pcall(queued, rid)
	if not ok then
		self.ctx.log.warn("entertainment: queued failed: %s", util.echo(pending, util.LOG_MAX))
		return nil, nil
	end
	return type(pending) == "table" and pending or nil, type(inflight) == "table" and inflight or nil
end

-- An answered PUT for the lamp whose echo has not come, less than
-- PUT_SETTLE_S old, or nil (an older one is forgotten).
function entertainment:fresh_answer(rid)
	local rec = self.answered[rid]
	if rec and self.ctx.now() - rec.at < entertainment.PUT_SETTLE_S then
		return rec
	end
	self.answered[rid] = nil
	return nil
end

-- The commands noted for a lamp no sync holds that are less than
-- PUT_SETTLE_S old (the older ones forgotten), oldest first.
function entertainment:fresh_ways(rid)
	local list, now, out = self.on_way[rid], self.ctx.now(), {}
	for _, rec in ipairs(list or {}) do
		if now - rec.at < entertainment.PUT_SETTLE_S then
			out[#out + 1] = rec
		end
	end
	self.on_way[rid] = #out > 0 and out or nil
	return out
end

-- Lay what is on its way to the lamp over `state`, in place, in the order it
-- went to Hue (each record's n): the noted commands where they were given,
-- the answered PUT and the light queue's PUT in flight where they went out
-- (e:sending; an answer with no record of it where it was answered, a PUT in
-- flight with none after the rest), then the queue's pending PUT, which goes
-- out after them all. A PUT that went out and is neither in flight nor
-- answered failed: nothing of it is on its way. True when one carried a
-- colour.
function entertainment:on_its_way(rid, state)
	local list = copy_list(self:fresh_ways(rid))
	local answer = self:fresh_answer(rid)
	if answer then
		list[#list + 1] = answer
	end
	local pending, inflight = self:queued(rid)
	local wire = self.wire[rid]
	if inflight == nil then
		self.wire[rid] = nil
	elseif wire then
		list[#list + 1] = { fields = next(wire.fields) ~= nil and wire.fields or inflight, n = wire.n }
		inflight = nil
	end
	table.sort(list, function(a, b)
		return a.n < b.n
	end)
	local colour = false
	for _, rec in ipairs(list) do
		colour = overlay(state, rec.fields) or colour
	end
	colour = overlay(state, inflight) or colour
	colour = overlay(state, pending) or colour
	return colour
end

-- The light queue put a PUT for the lamp on the wire (the driver's send: a
-- Control4 PUT or a put-back, its gradient points and effect added): its
-- place in the order of what is on its way (PB2 (b)), and its body's fields,
-- a put-back's points and effect among them (N2), kept while it is in flight
-- (ctx.queued says so) and handed to its answer (e:sent). True when recorded.
function entertainment:sending(rid, body)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return false
	end
	self.wire[rid] = { fields = fields_of_body(body), n = self:next_seq() }
	-- #613 (2.5): a put-back this module queued is its own from here until its
	-- answer (the queue paces the PUT, so not from the queueing).
	local mark = self.mine[rid]
	if mark and self.ctx.now() - mark.at < entertainment.OWN_WAIT_S then
		self.own[rid] = self.ctx.now() + entertainment.OWN_WAIT_S
	end
	return true
end

-- The light queue answered a PUT for the lamp (a Control4 PUT or a put-back,
-- the driver's light queue): its fields, a put-back's gradient points and
-- effect included, are on their way to the lamp until its echo, or for
-- PUT_SETTLE_S (PB2 (b): a new sync within seconds of the last captures the
-- put-back, not a view it had not reached yet, AC118), ordered where the PUT
-- went out (e:sending), else now. Recorded for every lamp, held or not; a
-- held lamp's capture never takes it. True when recorded.
function entertainment:sent(rid, body)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return false
	end
	local wire = self.wire[rid]
	self.wire[rid] = nil
	-- #613 (2.5): the echo of this module's own put-back, and for a fade Hue's
	-- late re-read of it, are no one's word until the answer plus PUT_SETTLE_S
	-- plus, for a fade, the fade plus HUE_REREAD_S.
	local mark = self.mine[rid]
	if mark then
		self.mine[rid] = nil
		local dynamics = type(body) == "table" and type(body.dynamics) == "table" and body.dynamics or nil
		local duration = dynamics and num.finite(dynamics.duration)
		local fade = duration and duration / 1000 or mark.fade_s
		self.own[rid] = self.ctx.now() + entertainment.PUT_SETTLE_S + (fade > 0 and fade + entertainment.HUE_REREAD_S or 0)
	end
	local fields = fields_of_body(body)
	if next(fields) == nil then
		return false
	end
	self.answered[rid] = { fields = fields, at = self.ctx.now(), n = wire and wire.n or self:next_seq() }
	return true
end

-- A Control4 command for the lamp reached the bridge (the driver's HUE_SET,
-- HUE_DIM, a load group's request, a Hue Scene's recall, off, dim or level;
-- bridge/zone_lights.lua's group commands, for each member lamp). `word`:
-- light fields, { scene = scene rid }, or nil (a hold, a dim, a level).
-- `how`: "group" for a group command or a Hue Scene's recall, off, dim or
-- level that went to Hue (its echo may reach a streaming lamp's view),
-- "refused" for a command that never went to Hue (to a streaming lamp, or to
-- a zone light whose lamps all stream), nil for a light command sent to the
-- lamp.
--   - Held and reading as syncing (a keep included): noted with its time for
--     the late window (PB11), at most LATE_KEEP, the oldest dropped; a nil word
--     or a hold is not carried. A "group" one also keeps its time for PB13's
--     late echo; no echo follows any other. True.
--   - Held, no longer syncing, after its normal report: the command reaches the
--     lamp, so its put-back is dropped (PB13 (a)); not a "refused" one.
--   - Held before its own streaming report: nothing (it came after the
--     capture; the lamp obeys it until the stream takes it, then it is
--     overridden like any change during the sync).
--   - Not held: its fields are on their way to the lamp until its echo or
--     PUT_SETTLE_S (PB2 (b)); a scene word has none, nor a "refused" one.
-- #613 (2.5): first of all it is a word for the lamp, whatever it carries and
-- whatever the lamp's state (held or not, a hold, a refused one), except in
-- the burst of this module's own Advanced Lighting activation (DD26). A lamp
-- of an open session is never marked `reached` here: the return reads its
-- words since `since` instead (TR7).
function entertainment:asked(rid, word, how)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return false
	end
	local now = self.ctx.now()
	if self:in_burst(rid) then
		self.ctx.log.debug("entertainment: %s: a command in the burst of our own Advanced Lighting activation",
			rid:sub(1, 8))
	else
		self:note_word(rid, how or "command")
	end
	local cap = self.pre[rid]
	if cap == nil then
		local fields = how ~= "refused" and copy_fields(word) or nil
		if fields then
			local list = self:fresh_ways(rid)
			list[#list + 1] = { fields = fields, at = now, n = self:next_seq() }
			while #list > entertainment.LATE_KEEP do
				table.remove(list, 1)  -- a slider drag: the oldest go, the newest win anyway
			end
			self.on_way[rid] = list
		end
		return false
	end
	if self:is_streaming(rid) then
		if how == "group" then
			cap.noted_at = now
		end
		local note
		if type(word) == "table" and word.scene ~= nil then
			local scene = hue_model.resource_id(word.scene)
			note = scene and { scene = scene } or nil
		elseif type(word) == "table" and word.dim == nil then
			note = copy_fields(word)
		end
		if note then
			cap.notes = cap.notes or {}
			cap.notes[#cap.notes + 1] = { at = now, word = note }
			while #cap.notes > entertainment.LATE_KEEP do
				table.remove(cap.notes, 1)
			end
		end
		self.ctx.log.debug("entertainment: %s syncs: a command to it is noted for as the sync ends", rid:sub(1, 8))
		return true
	end
	if cap.session ~= nil then
		return false
	end
	if cap.normal_at ~= nil and not cap.reached and how ~= "refused" then
		cap.reached = true
		self.ctx.log.info("entertainment: %s: a command reached it after it left the sync; it is not put back",
			rid:sub(1, 8))
	end
	return false
end

-- The capture (PB2) -----------------------------------------------------------------

-- The capture of a lamp at the start of its held period (PB2): (a) `before` (a
-- copy of its model before its streaming report) or its current model, (c) the
-- view at first sight when that model already streams (a reload in the middle
-- of a sync, PB10), logged as such; then (b) what was on its way to the lamp
-- at that moment laid over it (on_its_way), in the order it went to Hue: a
-- colour among it drops the view's gradient and effect, and a put-back's own
-- points and effect come back with its colour (overlay; N2, AC118). nil
-- without a model. Taken once per held period and never replaced.
function entertainment:capture(rid, before)
	local source = type(before) == "table" and before or self:model(rid)
	if type(source) ~= "table" then
		return nil
	end
	local cap = snapshot(source)
	cap.source = source.streaming == true and "first_sight" or "before"
	cap.streamed = false
	if cap.source == "first_sight" then
		self.ctx.log.info("entertainment: %s already streams at its first report: its view then is all that is "
			.. "known of its state from before the sync", rid:sub(1, 8))
	end
	self:on_its_way(rid, cap)
	self.pre[rid] = cap
	return cap
end

-- Start the held period of every lamp of `area` that has none yet: its view
-- reads its state from before the stream whether the area's status or the
-- lamps' mode arrives first (the stream never changes the view, AF10). A lamp
-- that streams already is counted as one that streamed.
-- A lamp that holds a session capture (#613) takes no new one: it is only
-- marked as streamed (mark_streamed). One that has none while its area
-- holds an open session (a lamp added to the area since the capture) is
-- captured as today and joins the session, with no scene fact (5.5); one that
-- joins with a capture that already streamed is written to the record.
function entertainment:keep_lamps(area)
	local s = self.sessions[area.id]
	for _, rid in ipairs(area.lamps) do
		local cap = self.pre[rid] or self:capture(rid)
		if cap and s and cap.session == nil then
			local first = cap.streamed and not self:session_streamed(area.id, true)
			cap.session = area.id
			if not contains(s.lamps, rid) then
				s.lamps[#s.lamps + 1] = rid
			end
			if cap.streamed then
				self:save_streamed(first)
			end
		end
		if cap and self:is_streaming(rid) then
			self:mark_streamed(cap)
		end
	end
end

-- The record's write for a session's lamp that streamed (#613, 2.3): at once
-- for the session's first one (the return's condition, so a reload inside a
-- debounce must not lose it), debounced for the later ones.
function entertainment:save_streamed(first)
	if first then
		self:save_sessions()
	else
		self:save_soon()
	end
end

-- A capture's lamp streamed; a session capture's record is written
-- (save_streamed).
function entertainment:mark_streamed(cap)
	if cap.streamed then
		return
	end
	local id = cap.session
	local first = id ~= nil and self.sessions[id] ~= nil and not self:session_streamed(id, true)
	cap.streamed = true
	if id ~= nil and self.sessions[id] ~= nil then
		self:save_streamed(first)
	end
end

-- End the held period of `lamps` that nothing else needs.
function entertainment:drop(lamps, area_id)
	for _, rid in ipairs(lamps) do
		if not self:covered(rid, area_id) then
			self.pre[rid] = nil
		end
	end
end

-- End every held period whose lamp does not stream and that no active area or
-- waiting restore needs (a stream on an area the bridge did not know, say),
-- so that it cannot stand in for a later stream's.
function entertainment:prune()
	for _, rid in ipairs(sorted_keys(self.pre)) do
		if not self:is_streaming(rid) and not self:covered(rid) then
			self.pre[rid] = nil
		end
	end
end

-- Lamps ---------------------------------------------------------------------------

-- The lights module reports a change of a lamp's `streaming`. `before` is a
-- copy of its model from before the change, nil at first sight. A lamp that
-- starts streaming starts its held period (its capture, PB2) unless one runs
-- already: a lamp that streams again before its put-back went out keeps the
-- capture from before the first stream. A lamp that stops streaming while no
-- active area or waiting restore holds it ends its held period (its stream
-- was on an area the bridge does not know); one that an area still needs
-- notes its normal report (PB13): when, and whether a note made less than
-- PUT_SETTLE_S before it may still have its echo to come.
function entertainment:lamp_mode(rid, streaming, before)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return
	end
	if streaming == true then
		local cap = self.pre[rid] or self:capture(rid, before)
		if cap then
			self:mark_streamed(cap)
			cap.normal_at, cap.echo_due, cap.reached = nil, nil, nil
		else
			self.ctx.log.info("entertainment: %s streams with no capture (no model of it before the sync): it is "
				.. "not put back after it", rid:sub(1, 8))
		end
	elseif not self:covered(rid) then
		self.pre[rid] = nil
	else
		local cap = self.pre[rid]
		if cap then
			local now = self.ctx.now()
			cap.normal_at = now
			cap.echo_due = cap.noted_at ~= nil and now - cap.noted_at < entertainment.PUT_SETTLE_S and cap.noted_at or nil
			cap.reached = nil
		end
	end
	self.changed[rid] = true
end

-- An event changed the lamp's view (lights.lua, before the lamp's streaming
-- change of the same item): what was on its way to it has its echo, and after
-- the lamp's own normal report the change reached the lamp itself, so its
-- put-back is dropped (PB13 (b)): not for the late echo of a command noted
-- while it streamed (less than PUT_SETTLE_S after the note), and with
-- HUE_END_STATE not for the RESTORE_AFTER_S after the report (Hue's own end
-- state, no one's word). The capture itself is never touched.
-- #613: the new view joins the lamp's ring while a bound box manages an area
-- (2.3), and the change is a Hue-side word when hue_word says so (2.5); a
-- session capture is never marked `reached` here (the return reads words).
function entertainment:lamp_changed(rid, changed)
	rid = hue_model.resource_id(rid)
	if rid == nil or not touches_view(changed) then
		return
	end
	if self.sessions_on then
		self:ring_add(rid)
	end
	self:hue_word(rid, changed)
	self.answered[rid], self.on_way[rid] = nil, nil
	local cap = self.pre[rid]
	if not cap or cap.session ~= nil or cap.normal_at == nil or cap.reached or self:is_streaming(rid) then
		return
	end
	local now = self.ctx.now()
	if cap.echo_due ~= nil and now - cap.echo_due < entertainment.PUT_SETTLE_S then
		self.ctx.log.debug("entertainment: %s: the echo of a command noted during the sync", rid:sub(1, 8))
		return
	end
	if entertainment.HUE_END_STATE and now - cap.normal_at < entertainment.RESTORE_AFTER_S then
		self.ctx.log.debug("entertainment: %s: Hue's own end state after the sync, no one's word", rid:sub(1, 8))
		return
	end
	-- #613 (2.5): the animation of a dynamic or time-based scene resuming on
	-- the lamp is no change that reached it; an `on` flip still is.
	if not util.has_field(changed, "on") and self:dynamic_over(rid) then
		self.ctx.log.debug("entertainment: %s: a running scene animates it, no one's word", rid:sub(1, 8))
		return
	end
	cap.reached = true
	self.ctx.log.info("entertainment: %s changed after it left the sync: the change reached the lamp, which is "
		.. "not put back", rid:sub(1, 8))
end

-- The end of a lights container or fetch: on_lamps_changed once with the
-- lamps lamp_mode named (sorted), then the waiting restores are checked.
function entertainment:settle()
	local rids = sorted_keys(self.changed)
	self.changed = {}
	if #rids > 0 then
		self:protect("on_lamps_changed", self.ctx.on_lamps_changed, rids)
	end
	self:refresh_sessions_on()
	self:check_restores()
end

-- Streams starting and stopping -------------------------------------------------

-- #613: for an area with an open session that a bound box still manages, a
-- start continues the session (a waiting return keeps waiting: only a
-- capture trigger cancels it, DD23) and a stop is a self-stop (DD21): no
-- restore, the capture kept, the lamps left in the TV's last frame; the
-- area's copy for on_stream then carries `self_stop`, the clock time,
-- after a stream that ran SELF_STOP_SAY_S, so stopped_text says so once
-- (2.9). An open session whose box no longer manages the area ends at the
-- stop, its captures kept, and #602's put-back runs (DD25).
function entertainment:transition(area, started)
	local id, now = area.id, self.ctx.now()
	local copy = view(area)
	if started then
		self.named[id] = nil  -- PB3b: who streams this time
		self.ctx.log.info("entertainment: %s started syncing (%s)", area.name, self:area_label(area))
		local restore = self.restores[id]
		if not (restore and restore.session) then
			self:cancel_restore(id)  -- it streams again: its lamps stay held
		end
		self:end_keep(id, true)  -- and a keep is over: the stream is back (#586)
		self.active_since[id] = now
		local s = self.sessions[id]
		if s and s.started == nil then
			s.started = now  -- the floor of `since` (2.1, RC37)
		end
		self:keep_lamps(area)
		return self:protect("on_stream", self.ctx.on_stream, copy, started)
	end
	self.ctx.log.info("entertainment: %s stopped syncing", area.name)
	local held, since = self.held_areas[id], self:pending_since(id)
	self:end_keep(id, true)
	self.stopped[id] = since or now  -- a pending keep's cap runs from its first report
	if self:kept(id) then
		self:track_keep(id)
	elseif held then
		self.held_areas[id] = true  -- the next check releases the lamps it held
	end
	local ran = self.active_since[id] and now - self.active_since[id] or 0
	self.active_since[id] = nil
	if self.sessions[id] and self:managed(id) then
		local restore = self.restores[id]
		if not (restore and restore.session) then
			self.ctx.log.info("entertainment: %s stopped on its own: nothing is put back; the lamps stay as the TV left "
				.. "them until the room goes off or a Control4 stop", area.name)
			if ran >= session_const("SELF_STOP_SAY_S") then
				copy.self_stop = num.date("%H:%M", now, "?")
			end
		end
		return self:protect("on_stream", self.ctx.on_stream, copy, started)
	elseif self.sessions[id] then
		self.ctx.log.info("entertainment: no bound box manages %s any more: its lamps are put back at this stop", area.name)
		self:release_session(id, true)
		self:save_sessions()
		self:tell_held(id)
	end
	self:protect("on_stream", self.ctx.on_stream, copy, started)
	self:start_restore(area)
end

function entertainment:cancel_restore(id)
	local restore = self.restores[id]
	if restore then
		if restore.timer then
			restore.timer:Cancel()
		end
		if restore.cap_timer then
			pcall(restore.cap_timer.Cancel, restore.cap_timer)
		end
		self.restores[id] = nil
	end
end

function entertainment:start_restore(area)
	self:cancel_restore(area.id)
	local lamps = copy_list(area.lamps)
	if self:after_sync() == entertainment.AS_HUE then
		self:drop(lamps, area.id)
		self.ctx.log.info("entertainment: After A Sync Ends is %s: the lamps of %s stay as Hue leaves them",
			entertainment.AS_HUE, area.name)
		return
	end
	-- PB11: the late window runs from LATE_COMMAND_S before this stop.
	self.restores[area.id] = { area = view(area), lamps = lamps, timer = nil,
		stopped_at = self.stopped[area.id] or self.ctx.now() }
	self:check_restores()
end

-- PB3b: the wait before an area's put-back, in seconds: RESTORE_AFTER_S when
-- a bound box names the area (ctx.bound; without it, a box label_for named
-- during the area's last stream, or names now), RESTORE_UNBOUND_S otherwise.
function entertainment:wait_s(id)
	if self.restores[id] and self.restores[id].session then
		return entertainment.RESTORE_AFTER_S  -- #613: a managed area's box is bound
	end
	local bound = self.ctx.bound
	local named
	if type(bound) == "function" then
		local ok, value = pcall(bound, id)
		if not ok then
			self.ctx.log.warn("entertainment: bound failed: %s", util.echo(value, util.LOG_MAX))
		end
		named = ok and value == true
	else
		named = self.named[id] == true or self:label_of(id) ~= nil
	end
	return named and entertainment.RESTORE_AFTER_S or entertainment.RESTORE_UNBOUND_S
end

-- Arm the timer of every waiting restore none of whose lamps streams (a
-- lamp streaming in another active area aside); disarm it while one does.
-- A kept area's restore waits whatever its lamps read (#586: a sync box
-- keeps its sync through the pause); its keep ends by the box's word, by the
-- cap's timer or by the stream's return, each of which checks again.
function entertainment:check_restores()
	if self:release_ended() > 0 then
		self:settle()  -- settle checks again
		return
	end
	for _, id in ipairs(sorted_keys(self.restores)) do
		local restore = self.restores[id]
		local waiting = self:kept(id)
		if waiting then
			self:track_keep(id)
		else
			for _, rid in ipairs(restore.lamps) do
				if self:is_streaming(rid) and not self:held_active(rid, id) then
					waiting = true
					break
				end
			end
		end
		if waiting and restore.session then
			waiting = self:wait_capped(id, restore)
		end
		if waiting and restore.timer then
			restore.timer:Cancel()
			restore.timer = nil
		elseif not waiting and not restore.timer then
			restore.timer = self.ctx.set_timer(self:wait_s(id) * 1000, function()
				self:protect("restore", self.run_restore, self, id, restore)
			end)
		end
	end
end

-- The put-back ------------------------------------------------------------------------

-- The CLIP v2 light PUT body of a state (PB3): { on = { on = false } } for an
-- off state; else on, dimming.brightness and color.xy or
-- color_temperature.mirek as its color_mode says, and, from `extras`, a
-- gradient's points and mode and an effect that runs (N2) [assumed: the
-- shapes of the community CLIP v2 models; AM26]. `duration_ms` (the fade,
-- PUT_BACK_FADE_MS) adds dynamics.duration to an on and an off body alike: a
-- whole number of ms within Hue's 1..6 000 000, none for 0 or less or no
-- number. Every number passes common/num.lua: brightness within 0..100, x
-- and y within 0..1, mirek a whole number within the lamp's range (`model`'s,
-- else 153..500). nil for a state without `on`.
function entertainment.state_body(state, model, extras, duration_ms)
	if type(state) ~= "table" then
		return nil
	end
	local duration = num.int(num.clamp(duration_ms, 0, DURATION_MAX_MS))
	if duration and duration < 1 then
		duration = nil
	end
	local body
	if state.on == false then
		body = { on = { on = false } }
	elseif state.on ~= true then
		return nil
	else
		body = { on = { on = true } }
		local brightness = num.clamp(state.brightness, 0, 100)
		if brightness then
			body.dimming = { brightness = brightness }
		end
		if state.color_mode == "xy" then
			local x, y = num.clamp(state.x, 0, 1), num.clamp(state.y, 0, 1)
			if x and y then
				body.color = { xy = { x = x, y = y } }
			end
		elseif state.color_mode == "ct" then
			model = type(model) == "table" and model or {}
			local lo = num.finite(model.mirek_min) or MIREK_MIN
			local hi = num.finite(model.mirek_max) or MIREK_MAX
			local mirek = num.int(num.clamp(state.mirek, lo, math.max(lo, hi)))
			if mirek then
				body.color_temperature = { mirek = mirek }
			end
		end
		if type(extras) == "table" then
			if has_points(extras.gradient) then
				local points = {}
				for i, p in ipairs(extras.gradient) do
					local x, y = num.clamp(p.x, 0, 1), num.clamp(p.y, 0, 1)
					if not (x and y) then
						points = nil
						break
					end
					points[i] = { color = { xy = { x = x, y = y } } }
				end
				if points then
					body.gradient = { points = points, mode = extras.gradient_mode }
				end
			end
			if active_effect(extras.effect) then
				body.effects = { effect = extras.effect }
			end
		end
	end
	if duration then
		body.dynamics = { duration = duration }
	end
	return body
end

-- The notes of the late window for a restore of an area that stopped at
-- `stopped_at` (PB11): those from LATE_COMMAND_S before it on, oldest first;
-- none when LATE_COMMAND_S is 0 or less (the strict reading).
local function late_notes(cap, stopped_at)
	local window = num.finite(entertainment.LATE_COMMAND_S)
	if not window or window <= 0 or type(cap.notes) ~= "table" then
		return {}
	end
	local from, out = (num.finite(stopped_at) or 0) - window, {}
	for _, note in ipairs(cap.notes) do
		if note.at >= from then
			out[#out + 1] = note
		end
	end
	return out
end

-- A lamp's put-back (PB3, PB11): its capture with the late commands of a stop
-- at `stopped_at` merged over it in order (the light fields; a scene note
-- merges nothing), a gradient's points and an effect from the capture with an
-- on body unless a late command carried a colour (N2), and the fade. Returns
-- body, word (the state sent), how ("before", or "late" when a late command
-- was merged), and the scene rid when the latest late note is a scene (the
-- restore then recalls it again and sends no body). PB4: without a model the
-- capture goes, logged, its mirek within Hue's 153..500. nil without a
-- capture. `fade_ms` (#613: restore.plan's body_of) is the fade; without it
-- the fade goes by the end state (fade_for, the dealer's two properties).
function entertainment:put_back_body(rid, stopped_at, fade_ms)
	local cap = self.pre[rid]
	if cap == nil then
		return nil
	end
	local notes = late_notes(cap, stopped_at)
	local last = notes[#notes]
	local word, colour = snapshot(cap), false
	for _, note in ipairs(notes) do
		if note.word.scene == nil then
			colour = overlay(word, note.word) or colour
		end
	end
	local extras
	if word.on == true and not colour and (has_points(cap.gradient) or active_effect(cap.effect)) then
		extras = { gradient = copy_points(cap.gradient), gradient_mode = cap.gradient_mode,
			effect = active_effect(cap.effect) and cap.effect or nil }
	end
	word.gradient = extras and extras.gradient or nil
	word.gradient_mode = extras and extras.gradient_mode or nil
	word.effect = extras and extras.effect or nil
	local model = self:model(rid)
	if model == nil then
		self.ctx.log.info("entertainment: %s has no model at the put-back: its state from before the sync goes",
			rid:sub(1, 8))
	end
	local fade = num.finite(fade_ms) or fade_for(word, self:settings())
	local body = entertainment.state_body(word, model or {}, extras, fade)
	return body, word, #notes > 0 and "late" or "before", last and last.word.scene or nil
end

-- The lamp's put-back now (16.2): what the restore would send if it ran now,
-- for the stop of the waiting restore that holds the lamp, else for a stop
-- now: body, word. nil for a lamp with no capture.
function entertainment:body(rid)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return nil
	end
	local stopped_at = self.ctx.now()
	for _, id in ipairs(sorted_keys(self.restores)) do
		local restore = self.restores[id]
		if contains(restore.lamps, rid) then
			stopped_at = restore.stopped_at or stopped_at
			break
		end
	end
	local body, word = self:put_back_body(rid, stopped_at)
	return body, word
end

-- One lamp's PUT through ctx.put_back; true when it was queued.
function entertainment:send_back(rid, body)
	local ctx = self.ctx
	local ok, queued = pcall(ctx.put_back, rid, body, function(result)
		if result == false or (type(result) == "table" and result.ok == false) then
			ctx.log.warn("entertainment: putting %s back after the sync failed: %s", rid,
				util.echo(type(result) == "table" and result.err or "not sent", util.LOG_MAX))
		end
	end)
	if not ok then
		ctx.log.error("entertainment: put_back failed for %s: %s", rid, tostring(queued))
		return false
	end
	if queued == false then
		return false
	end
	-- #613 (2.5): marked as this module's, so its sending and its answer open
	-- the lamp's own window (e:sending, e:sent).
	local dynamics = type(body) == "table" and type(body.dynamics) == "table" and body.dynamics or nil
	local duration = dynamics and num.finite(dynamics.duration) or 0
	self.mine[rid] = { at = ctx.now(), fade_s = duration / 1000 }
	return true
end

-- PB11: recall a Hue Scene again after the stream (ctx.recall); true when it
-- went. Without ctx.recall, or when it raises or answers false, the scene's
-- lamps get their put-back instead (logged).
function entertainment:recall_again(scene, area)
	local recall = self.ctx.recall
	if type(recall) ~= "function" then
		self.ctx.log.warn("entertainment: no recall in ctx; the lamps of scene %s get their put-back", scene:sub(1, 8))
		return false
	end
	local ok, went = pcall(recall, scene)
	if not ok then
		self.ctx.log.warn("entertainment: recall failed for scene %s: %s; its lamps get their put-back", scene:sub(1, 8),
			util.echo(went, util.LOG_MAX))
		return false
	end
	if went == false then
		self.ctx.log.warn("entertainment: scene %s was not recalled; its lamps get their put-back", scene:sub(1, 8))
		return false
	end
	self.ctx.log.info("entertainment: scene %s recalled again after the sync of %s: the command given as it ended",
		scene:sub(1, 8), area.name)
	return true
end

-- #613 (2.2 step 3, DD28): a return waits for the area's stream to end at
-- most RETURN_WAIT_MAX_S from its first trigger; its cap's timer checks
-- again then. True while it may still wait.
function entertainment:wait_capped(id, restore)
	local left = (restore.first_at or self.ctx.now()) + session_const("RETURN_WAIT_MAX_S") - self.ctx.now()
	if left <= 0 then
		if not restore.capped then
			restore.capped = true
			self.ctx.log.info("entertainment: %s still syncs %d s after the room's trigger: its lamps that do not "
				.. "stream are put back", restore.area.name, session_const("RETURN_WAIT_MAX_S"))
		end
		return false
	end
	if not restore.cap_timer then
		-- A whole number of ms, at least 1 (the box's `at` has ms; the SDK's
		-- SetTimer takes a delay greater than 0, API 34_timer/_1-SetTimer.md).
		local ms = math.max(1, math.floor(left * 1000 + 0.5))
		local ok, timer = pcall(self.ctx.set_timer, ms, function()
			restore.cap_timer = nil
			if self.restores[id] == restore then
				self:protect("return cap", self.check_restores, self)
			end
		end)
		restore.cap_timer = ok and timer or nil
	end
	return true
end

function entertainment:run_restore(id, restore)
	if self.restores[id] ~= restore then
		return  -- cancelled, or replaced by a later stop
	end
	self.restores[id] = nil
	restore.timer = nil
	if restore.cap_timer then
		pcall(restore.cap_timer.Cancel, restore.cap_timer)
		restore.cap_timer = nil
	end
	local area = self.by_id[id] and view(self.by_id[id]) or restore.area
	if restore.session then
		return self:session_return(id, area, restore)
	end
	if self:after_sync() == entertainment.AS_HUE then
		self:drop(restore.lamps, id)
		self.ctx.log.info("entertainment: After A Sync Ends is %s: the lamps of %s stay as Hue leaves them",
			entertainment.AS_HUE, area.name)
		return
	end
	return self:put_lamps_back(id, area, restore.lamps, restore.stopped_at or self.ctx.now())
end

-- PB3: every lamp of the area that streamed in its held period, does not
-- stream now and is held by no other active or kept area gets one faded PUT
-- of its capture with the late commands merged (PB11), unless a change
-- reached it after its stream or a light-queue PUT for it is pending or in
-- flight (PB13); a lamp whose latest late command is a scene gets the scene
-- recalled again instead, once per scene. The held period of every such lamp
-- ends, sent or not. A lamp that streams again (in another area) stays held
-- for later.
-- #613: a lamp whose capture an open session holds (another area's, RC104)
-- is left to that session's return; the decision is told to on_decided
-- (restored, yielded or nothing, with the lamps put back by kind for Last
-- Put-Back) whatever its count, unless every lamp was left to a session (the
-- decision is that session's, 2.9).
function entertainment:put_lamps_back(id, area, lamps, stopped_at)
	local count, how, scenes, order = 0, {}, {}, {}
	local yielded, sent, left = false, { before = 0, late = 0 }, 0
	for _, rid in ipairs(lamps) do
		local cap = self.pre[rid]
		local in_session = cap ~= nil and cap.session ~= nil and self.sessions[cap.session] ~= nil
		if in_session then
			left = left + 1
		end
		if not (in_session or self:held_active(rid, id) or self:is_streaming(rid) or self:kept_elsewhere(rid, id)) then
			if cap and cap.streamed then
				local pending, inflight = self:queued(rid)
				if cap.reached then
					yielded = true
					self.ctx.log.debug("entertainment: %s is not put back: a change reached it after the sync", rid:sub(1, 8))
				elseif pending or inflight then
					yielded = true
					self.ctx.log.debug("entertainment: %s is not put back: a command to it is on its way", rid:sub(1, 8))
				else
					local body, _, kind, scene = self:put_back_body(rid, stopped_at)
					if scene then
						if not scenes[scene] then
							scenes[scene], order[#order + 1] = {}, scene
						end
						table.insert(scenes[scene], { rid = rid, body = body, kind = kind })
					elseif body and self:send_back(rid, body) then
						count = count + 1
						how[kind] = true
						sent[kind] = (sent[kind] or 0) + 1
						self.ctx.log.debug("entertainment: %s put back after the sync of %s", rid:sub(1, 8), area.name)
					end
				end
			end
			self.pre[rid] = nil
		end
	end
	for _, scene in ipairs(order) do
		if self:recall_again(scene, area) then
			count = count + #scenes[scene]
			how.late = true
			sent.late = sent.late + #scenes[scene]
		else
			for _, lamp in ipairs(scenes[scene]) do
				if lamp.body and self:send_back(lamp.rid, lamp.body) then
					count = count + 1
					how[lamp.kind] = true
					sent[lamp.kind] = (sent[lamp.kind] or 0) + 1
				end
			end
		end
	end
	if count > 0 then
		local kind = (how.late and how.before) and "mixed" or (how.late and "late" or "before")
		self.ctx.log.info("entertainment: %s", entertainment.restored_text(area, count, kind))
		self:protect("on_restored", self.ctx.on_restored, area, count, kind)
	end
	if count == 0 and left > 0 and left == #lamps then
		return  -- every lamp is a session's: the decision is its return's
	end
	local result = count > 0 and "restored" or (yielded and "yielded" or "nothing")
	call(self.ctx, "on_decided", area, result, { before = sent.before, late = sent.late, result = result })
end

-- Every restore, keep, return-cap and debounce timer cancelled
-- (OnDriverDestroyed); a debounced session record is written first.
function entertainment:stop()
	for _, id in ipairs(sorted_keys(self.restores)) do
		self:cancel_restore(id)
	end
	for _, id in ipairs(sorted_keys(self.keep_timers)) do
		self:end_keep(id)
	end
	if self.save_timer then
		self:save_sessions()
	end
end

-- Words (#613, 2.5) ----------------------------------------------------------------

-- True inside the burst of this module's own Advanced Lighting activation
-- for the lamp (DD26).
function entertainment:in_burst(rid)
	local till = self.burst_until[rid]
	return till ~= nil and till > self.ctx.now()
end

-- A word for the lamp: { at, n (the order of everything noted), how,
-- streaming }, at most LATE_KEEP, the older than WORD_KEEP_S dropped, never
-- one a waiting return's `since` still reaches.
function entertainment:note_word(rid, how)
	local now = self.ctx.now()
	local cutoff = now - entertainment.WORD_KEEP_S
	for _, restore in pairs(self.restores) do
		if restore.since and restore.since < cutoff then
			cutoff = restore.since
		end
	end
	local list = {}
	for _, w in ipairs(self.words[rid] or {}) do
		if w.at >= cutoff then
			list[#list + 1] = w
		end
	end
	list[#list + 1] = { at = now, n = self:next_seq(), how = how, streaming = self:is_streaming(rid) }
	while #list > entertainment.LATE_KEEP do
		table.remove(list, 1)
	end
	self.words[rid] = list
end

-- True when a lamp of `set` (a set or a list) has a word at or after `since`.
function entertainment:said(set, since)
	since = num.finite(since) or -math.huge
	return any_rid(set, function(rid)
		for _, w in ipairs(self.words[rid] or {}) do
			if w.at >= since then
				return true
			end
		end
		return false
	end)
end

-- True when a lamp of `set` has a word noted after the order `n` (newer than
-- a plan: 2.4 "Deferred sends").
function entertainment:said_after(set, n)
	return any_rid(set, function(rid)
		for _, w in ipairs(self.words[rid] or {}) do
			if w.n > n then
				return true
			end
		end
		return false
	end)
end

-- PB13 re-anchored for a session (2.5, TR7): a word at or after `since` that
-- reached the lamp itself (not while it streamed, not one that never went to
-- Hue).
function entertainment:reached(rid, since)
	for _, w in ipairs(self.words[rid] or {}) do
		if w.at >= since and not w.streaming and w.how ~= "refused" then
			return true
		end
	end
	return false
end

function entertainment:dynamic_over(rid)
	return call(self.ctx, "dynamic_over", rid) == true
end

-- True while some area is active or kept, holds an open session or has a
-- restore waiting: Hue-side words are noted only then (2.5).
function entertainment:recording()
	if next(self.sessions) ~= nil or next(self.restores) ~= nil or next(self.held_areas) ~= nil then
		return true
	end
	for _, area in pairs(self.by_id) do
		if area.status == "active" then
			return true
		end
	end
	return false
end

-- A Hue-side change of a lamp's view (lamp_changed) as a word, narrowly
-- (2.5): never for a streaming lamp, nor inside its own window (this
-- module's PUT, its recall, Hue's late re-read of a fade), nor for what the
-- lamp's own normal report carries or the late echo of a group command noted
-- while it streamed; an `on` flip always, any other change only when no
-- dynamic or time-based scene animates the lamp. True when noted.
function entertainment:hue_word(rid, changed)
	if self:is_streaming(rid) or not self:recording() then
		return false
	end
	local now = self.ctx.now()
	if (self.own[rid] or 0) > now or (self.recalled_until[rid] or 0) > now then
		return false
	end
	local cap = self.pre[rid]
	if cap and ((cap.streamed and cap.normal_at == nil)
			or (cap.noted_at ~= nil and now - cap.noted_at < entertainment.PUT_SETTLE_S)) then
		return false
	end
	if not util.has_field(changed, "on") and self:dynamic_over(rid) then
		return false
	end
	self:note_word(rid, "hue")
	return true
end

-- Another scene became active over `lamps` (a set or a list; ctx.scene_activated
-- through the driver): a word for each that is not in this module's
-- activation burst and whose captured scene it is not (2.5). The count noted.
function entertainment:scene_word(lamps, scene)
	scene = scene ~= nil and hue_model.resource_id(scene) or nil
	if not self:recording() then
		return 0
	end
	local n = 0
	any_rid(lamps, function(rid)
		rid = hue_model.resource_id(rid)
		local cap = rid and self.pre[rid]
		local own = cap and type(cap.scene) == "table" and cap.scene.scene or nil
		if rid and not self:in_burst(rid) and not (scene ~= nil and own == scene) then
			self:note_word(rid, "hue_scene")
			n = n + 1
		end
		return false
	end)
	return n
end

-- The ring (#613, 2.3) -------------------------------------------------------------

-- ctx.session(area_id): { managed, room } or nil.
function entertainment:session_info(area_id)
	local info = area_id ~= nil and call(self.ctx, "session", area_id) or nil
	return type(info) == "table" and info or nil
end

function entertainment:managed(area_id)
	local info = self:session_info(area_id)
	return info ~= nil and info.managed == true
end

-- Whether a bound box manages some area (or a session is open): the ring is
-- kept only then, seeded when that starts and dropped when it ends. True
-- when on.
function entertainment:refresh_sessions_on()
	local on = next(self.sessions) ~= nil
	if not on and type(self.ctx.session) == "function" then
		for _, id in ipairs(sorted_keys(self.by_id)) do
			if self:managed(id) then
				on = true
				break
			end
		end
	end
	if on and not self.sessions_on then
		self.sessions_on = true
		self:protect("seed the ring", self.seed_rings, self)
	elseif not on and self.sessions_on then
		self.sessions_on = false
		self.rings = {}
	end
	return on
end

function entertainment:ring_of(rid)
	local ring = self.rings[rid]
	if not ring then
		ring = session_mod().ring_new({})
		self.rings[rid] = ring
	end
	return ring
end

-- The lamp's model as it is now joins its ring; while a dynamic or
-- time-based scene animates it the ring keeps at most one view per
-- RING_SPACING_S (ring:add's `spaced`, an `on` change aside).
function entertainment:ring_add(rid)
	local model = self:model(rid)
	if not model then
		return
	end
	local now = self.ctx.now()
	self:protect("ring", function()
		local ring = self:ring_of(rid)
		ring:add(now, snapshot(model), self:dynamic_over(rid))
		if type(ring.prune) == "function" then
			ring:prune(now)
		end
	end)
end

-- One baseline view per lamp the bridge models (2.3): stamped 0 ("before
-- anything seen") for a lamp with an empty ring, so a lamp that never changed
-- still has a view older than any t_cap; a lamp whose newest view differs
-- from the model (a change the stream missed) gets the model's now.
function entertainment:seed_rings()
	local lights = self:lights_module()
	local now = self.ctx.now()
	for _, rid in ipairs(sorted_keys(lights and type(lights.models) == "table" and lights.models or {})) do
		local model = lights.models[rid]
		if type(model) == "table" then
			local ring = self:ring_of(rid)
			local newest = ring:at(math.huge)
			if newest == nil then
				ring:add(0, snapshot(model))
			elseif not same_view(newest, model) then
				ring:add(now, snapshot(model))
			end
		end
	end
end

-- The lamp's view as of `t` (2.3): the ring's (the newest at or before `t`,
-- else its oldest), else the model's present view; a copy, or nil without
-- either.
function entertainment:view_at(rid, t)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return nil
	end
	local ring = self.rings[rid]
	local seen = ring and ring:at(num.finite(t) or self.ctx.now()) or nil
	if type(seen) == "table" then
		return snapshot(seen)
	end
	local model = self:model(rid)
	return model and snapshot(model) or nil
end

-- The session (#613, 2.2, 2.3, DD23) ------------------------------------------------

-- True while some lamp of the session's capture streamed (or, unless
-- `caps_only`, a lamp of it streams now).
function entertainment:session_streamed(id, caps_only)
	local s = self.sessions[id]
	for _, rid in ipairs(s and s.lamps or {}) do
		local cap = self.pre[rid]
		if (cap and cap.session == id and cap.streamed) or (not caps_only and self:is_streaming(rid)) then
			return true
		end
	end
	return false
end

-- The number of the session's lamps that streamed (the drop texts).
function entertainment:streamed_count(id)
	local s, n = self.sessions[id], 0
	for _, rid in ipairs(s and s.lamps or {}) do
		local cap = self.pre[rid]
		if cap and cap.session == id and cap.streamed then
			n = n + 1
		end
	end
	return n
end

-- Held Room State, told to on_held (with `note`, a Last Action line, for a
-- dropped capture).
function entertainment:tell_held(id, note, name)
	local area = self.by_id[id]
	local copy = area and view(area) or { id = id, name = name or "?" }
	if note then
		self.ctx.log.info("entertainment: %s: %s", copy.name, note)
	end
	call(self.ctx, "on_held", copy, entertainment.held_text(copy, self.sessions[id]), note)
end

-- RC104 (PB8): the open session of another area that holds the lamp, which
-- takes the lamp's capture over when this one ends; nil when none.
function entertainment:heir(rid, id)
	for _, other in ipairs(sorted_keys(self.sessions)) do
		local area = self.by_id[other]
		if other ~= id and area and contains(area.lamps or {}, rid) then
			return other
		end
	end
	return nil
end

-- The session ends: its captures lose their session facts and are dropped
-- unless another area needs them (`keep`: kept, for #602's put-back). RC104:
-- a lamp that another area's open session also holds keeps its capture (one
-- per lamp, from the first area) and passes to that session, which returns it
-- when it ends; not when `replacing` (the same area takes a fresh capture).
-- `returned` (a set of lamp ids, from session_return) names the lamps this
-- session's return decided for: their captures are spent and go, even when
-- another area's waiting restore covers the lamp, or #602's put-back of that
-- area would send them a second time (#637 F1).
function entertainment:release_session(id, keep, replacing, returned)
	local s = self.sessions[id]
	self.sessions[id] = nil
	local heirs = {}
	for _, rid in ipairs(s and s.lamps or {}) do
		local cap = self.pre[rid]
		local heir = cap and cap.session == id and not replacing and self:heir(rid, id) or nil
		if heir then
			local hs = self.sessions[heir]
			cap.session, cap.als = heir, nil
			if not contains(hs.lamps, rid) then
				hs.lamps[#hs.lamps + 1] = rid
				hs.n = (hs.n or 0) + (cap.on ~= nil and 1 or 0)
			end
			heirs[heir] = true
			self.ctx.log.info("entertainment: %s: the room's light held for it passes to %s, which also holds it",
				rid:sub(1, 8), hs.name or heir)
		elseif cap and cap.session == id then
			cap.session, cap.scene, cap.als, cap.light = nil, nil, nil, nil
			if returned and returned[rid] then
				self.pre[rid] = nil
			elseif not keep and not self:covered(rid, id) then
				self.pre[rid] = nil
			end
		end
	end
	for _, heir in ipairs(sorted_keys(heirs)) do
		self:tell_held(heir)
	end
	return s
end

-- A session dropped or consumed: released, the record rewritten, Held Room
-- State told.
function entertainment:end_session(id, note)
	local s = self:release_session(id)
	self:save_sessions()
	self:tell_held(id, note, s and s.name)
end

-- A capture trigger (room_on, user_enable): DD23 through session.on_capture
-- when a capture is held, else a fresh capture.
function entertainment:capture_trigger(area, event, info, at_s)
	local id, now = area.id, self.ctx.now()
	local held = self.sessions[id]
	if held then
		local restore = self.restores[id]
		local answer = session_mod().on_capture(true, restore ~= nil and restore.session == true,
			(now - held.at) / 3600, event, info.via, self:session_streamed(id))
		if answer == "cancel_return" then
			self:cancel_restore(id)
			held.armed, held.return_ambient = nil, nil
			self:save_sessions()
			self.ctx.log.info("entertainment: %s: %s cancels the waiting return; the held state stays", area.name, event)
			return true
		elseif answer ~= "replace" and answer ~= "capture" then
			self.ctx.log.info("entertainment: %s: %s keeps the held state from %s", area.name, event, held.trigger)
			return false
		end
		self.ctx.log.info("entertainment: %s: %s replaces the held state from %s", area.name, event, held.trigger)
		self:release_session(id, false, true)
	end
	self:take_capture(area, event, info, at_s)
	return true
end

-- The busy test of a Navigator's press (2.3 step 4): something of this
-- module's or the light queue's is on its way to the lamp.
function entertainment:busy(rid)
	local pending, inflight = self:queued(rid)
	return pending ~= nil or inflight ~= nil or self.wire[rid] ~= nil or self:fresh_answer(rid) ~= nil
		or #self:fresh_ways(rid) > 0
end

-- ctx.room_lamps(rid): the lamp's Hue room and its lamps' set, or nil.
function entertainment:room_of(rid)
	local room, set = call(self.ctx, "room_lamps", rid)
	return room, type(set) == "table" and set or nil
end

-- The Advanced Lighting fact (2.7): nothing is read while als.ENABLED is
-- false (DD29); else ctx.als_capture's answer when it is a fact.
function entertainment:capture_als(area, lamps, at_ms, t_cap)
	if not als_flags() then
		return nil
	end
	local fact, note = call(self.ctx, "als_capture", view(area), copy_list(lamps), at_ms, t_cap)
	if note ~= nil then
		self.ctx.log.debug("entertainment: %s: Advanced Lighting: %s", area.name, util.echo(note, util.LOG_MAX))
	end
	return type(fact) == "table" and fact.id ~= nil and fact or nil
end

-- The capture's sensor verdict per lamp (2.6): ctx.bright once per Hue room
-- at the capture phase, kept only when it rests on a sensor.
function entertainment:capture_lights(lamps, ambient)
	local by_room, out = {}, {}
	for _, rid in ipairs(lamps) do
		local room = self:room_of(rid)
		local key = room or ""
		if by_room[key] == nil then
			local v = call(self.ctx, "bright", room, nil, ambient, "capture")
			by_room[key] = type(v) == "table" and v.sensor == true
				and { bright = v.bright == true, source = v.source, sensor = true } or false
		end
		out[rid] = by_room[key] or nil
	end
	return out
end

-- One lamp's session capture: its view as of t_cap (2.3), with what is on its
-- way laid over it at a Navigator's press (PB2 (b)), `streamed` while it
-- streams now. A first-sight capture held already (a reload in the middle of a
-- sync, DD18) is adopted, as nothing older is known; any other held capture
-- without a session (#602's, taken at a stream's start that may follow t_cap,
-- or a waiting put-back's) gives way to the view as of t_cap and hands over
-- only its period's late notes and normal report, never an earlier stream's
-- `streamed` (2.2 step 4). nil when another session holds the lamp (PB8,
-- RC104) or nothing is known of it.
function entertainment:capture_lamp(id, rid, t_cap, press)
	local existing = self.pre[rid]
	if existing and existing.session ~= nil and existing.session ~= id and self.sessions[existing.session] then
		return nil
	end
	local cap = existing
	if not (existing and existing.session == nil and existing.source == "first_sight") then
		cap = self:view_at(rid, t_cap)
		if not cap then
			return nil
		end
		cap.source, cap.streamed = "session", self:is_streaming(rid)
		if press then
			self:on_its_way(rid, cap)
		end
		if existing and existing.session == nil then
			cap.notes, cap.noted_at = existing.notes, existing.noted_at
			cap.normal_at, cap.echo_due = existing.normal_at, existing.echo_due
		end
	end
	cap.session = id
	self.pre[rid] = cap
	return cap
end

-- The capture (2.3) for every lamp of the area at once, as of t_cap: the
-- view from the ring, the Hue facts (ctx.scene_before; none for a first-sight
-- capture), the Advanced Lighting fact, the sensor's verdict; then the
-- record is written and Held Room State told.
function entertainment:take_capture(area, event, info, at_s)
	local id = area.id
	local press = event == "user_enable" and info.via == "navigator"
	local t_cap = num.finite(session_mod().t_cap(event, info.via, at_s * 1000)) or at_s
	local lamps = copy_list(area.lamps)
	local facts = call(self.ctx, "scene_before", copy_list(lamps), t_cap,
		press and function(rid) return self:busy(rid) end or nil, press)
	facts = type(facts) == "table" and facts or {}
	local als = self:capture_als(area, lamps, at_s * 1000, t_cap)
	local lights = self:capture_lights(lamps, info.ambient)
	local room = self:session_info(id)
	room = room and room.room
	local s = { at = at_s, trigger = event, via = info.via, ambient = info.ambient, als = als, lamps = {}, n = 0,
		t_cap = t_cap, name = area.name, started = area.status == "active" and self.ctx.now() or nil,
		room_at = event == "room_on" and "on" or ((room == "on" or room == "off") and room or "unknown") }
	local counts, best = {}, nil
	for _, rid in ipairs(lamps) do
		local cap = self:capture_lamp(id, rid, t_cap, press)
		if cap then
			if cap.source ~= "first_sight" then
				cap.scene, cap.light = type(facts[rid]) == "table" and facts[rid] or nil, lights[rid]
			end
			cap.als = als and type(als.cover) == "table" and als.cover[rid] and als or nil
			s.lamps[#s.lamps + 1] = rid
			s.n = s.n + (cap.on ~= nil and 1 or 0)
			local name = cap.scene and cap.scene.name
			if type(name) == "string" then
				counts[name] = (counts[name] or 0) + 1
				if best == nil or counts[name] > counts[best] or (counts[name] == counts[best] and name < best) then
					best = name
				end
			end
		end
	end
	s.scene_name = best
	self.sessions[id] = s
	self:save_sessions()
	self:tell_held(id)
	self.ctx.log.info("entertainment: %s: the room's light is held for after the sync (%s, %s): %s", area.name, event,
		util.echo(info.via or "?", 16), entertainment.held_text(area, s))
	return s
end

-- A restore trigger (room_off, user_disable): with no lamp streamed in the
-- session, the capture is dropped silently (2.2 step 4); else the return is
-- armed (persisted) and waits as 2.2 step 3 says. A second trigger while it
-- waits re-arms it from the later one, the cap counting from the first (RC99).
function entertainment:return_trigger(area, event, info, at_s)
	local id = area.id
	local s = self.sessions[id]
	if not s then
		self.ctx.log.info("entertainment: %s: %s with nothing held: nothing to put back", area.name, event)
		return false
	end
	if not self:session_streamed(id) then
		self.ctx.log.info("entertainment: %s: %s, and no lamp synced since the room's light was held: nothing is "
			.. "put back", area.name, event)
		self:cancel_restore(id)
		self:end_session(id)
		return false
	end
	local since = at_s - entertainment.LATE_COMMAND_S
	if s.started and s.started > since then
		since = s.started
	end
	local restore = self.restores[id]
	if restore and restore.session then
		if restore.timer then
			restore.timer:Cancel()
			restore.timer = nil
		end
		restore.stopped_at, restore.since, restore.ambient, restore.trigger = at_s, since, info.ambient, event
	else
		self:cancel_restore(id)
		self.restores[id] = { area = view(area), lamps = copy_list(s.lamps), timer = nil, stopped_at = at_s,
			since = since, first_at = at_s, session = true, ambient = info.ambient, trigger = event }
	end
	s.armed = s.armed or at_s
	s.return_ambient = info.ambient
	self:save_sessions()
	self.ctx.log.info("entertainment: %s: %s: the lights go back once the sync has ended", area.name, event)
	self:check_restores()
	return true
end

local function session_event_body(self, area_id, event, info)
	info = type(info) == "table" and info or {}
	local kind = entertainment.SESSION_EVENTS[event]
	local area = area_id ~= nil and self.by_id[area_id] or nil
	if not kind or not area then
		self.ctx.log.info("entertainment: a room event %s for %s ignored: %s", util.echo(event, 32),
			util.echo(area_id, 40), kind and "no such area" or "not one of the four")
		return false
	end
	if not self:managed(area_id) then
		self.ctx.log.info("entertainment: %s: no bound box manages it; %s changes nothing", area.name, event)
		return false
	end
	self:refresh_sessions_on()
	local now, at_ms = self.ctx.now(), num.finite(info.at)
	local at_s = at_ms and at_ms / 1000
	if not at_s or at_s < now - session_const("ACCEPT_PAST_S") or at_s > now + session_const("ACCEPT_FUTURE_S") then
		self.ctx.log.info("entertainment: %s: %s is late, early or undated: ignored", area.name, event)
		return false
	end
	if self:after_sync() == entertainment.AS_HUE then
		if self.sessions[area_id] then
			self:cancel_restore(area_id)
			self:end_session(area_id)
		end
		self.ctx.log.info("entertainment: After A Sync Ends is %s: nothing is held for %s", entertainment.AS_HUE, area.name)
		return false
	end
	if kind == "capture" then
		return self:capture_trigger(area, event, info, at_s)
	end
	return self:return_trigger(area, event, info, at_s)
end

-- The box's room or click event (5.5), after session.accept: the capture or
-- the return of the area's session. True when it acted.
function entertainment:session_event(area_id, event, info)
	local ok, acted = self:protect("session_event", session_event_body, self, area_id, event, info)
	return ok and acted == true
end

-- The area's held record as session.reconcile reads it.
local function reconcile_view(s)
	return { at = s.at, room_at = s.room_at, return_armed_at = s.armed }
end

-- A persisted record (2.3) applied: the captures come back (over a first-sight
-- capture of a lamp that streams), the session opens again. The normal report
-- of a lamp that streamed and does not now came before this moment, which
-- stands for it (`normal_at`): what changes the lamp from here on is a
-- Hue-side word (hue_word). The reads of a resync tell no change, so none of
-- them counts as one.
function entertainment:apply_loaded(id, rec)
	local area = self.by_id[id]
	local s = { at = rec.at, trigger = rec.trigger, via = rec.via, room_at = rec.room_at, ambient = rec.ambient,
		als = rec.als, armed = rec.return_armed_at, return_ambient = rec.return_ambient, lamps = {}, n = 0,
		name = area.name,
		started = area.status == "active" and self.ctx.now() or nil }
	local counts = {}
	for _, rid in ipairs(sorted_keys(type(rec.lamps) == "table" and rec.lamps or {})) do
		local lc, existing = rec.lamps[rid], self.pre[rid]
		if type(lc) == "table" and not (existing and existing.session ~= nil and self.sessions[existing.session]) then
			local cap = snapshot(lc)
			cap.source, cap.session = "session", id
			cap.streamed = lc.streamed == true or (existing ~= nil and existing.streamed == true) or self:is_streaming(rid)
			if cap.streamed and not self:is_streaming(rid) then
				cap.normal_at = self.ctx.now()
			end
			cap.scene = type(lc.scene) == "table" and lc.scene or nil
			cap.light = type(lc.light) == "table" and lc.light or nil
			cap.als = type(rec.als) == "table" and type(rec.als.cover) == "table" and rec.als.cover[rid] and rec.als or nil
			self.pre[rid] = cap
			s.lamps[#s.lamps + 1] = rid
			s.n = s.n + (cap.on ~= nil and 1 or 0)
			if cap.scene and type(cap.scene.name) == "string" then
				counts[cap.scene.name] = (counts[cap.scene.name] or 0) + 1
				if s.scene_name == nil or counts[cap.scene.name] > counts[s.scene_name] then
					s.scene_name = cap.scene.name
				end
			end
		end
	end
	self.sessions[id] = s
	self.ctx.log.info("entertainment: %s: the room's light held before the restart applies again", area.name)
	return s
end

-- The plural verb of a drop text.
local function stay(n)
	return util.plural(n, "lamp") .. (n == 1 and " stays" or " stay")
end

-- A persisted record and the box's first hello (DD23, session.reconcile):
-- kept and applied, applied and its armed return run, or dropped (nothing
-- sent; Last Action says so).
function entertainment:reconcile_loaded(id, room)
	local rec = self.loaded[id]
	self.loaded[id] = nil
	local area = self.by_id[id]
	if not area or type(rec) ~= "table" then
		return self:save_sessions()
	end
	local answer = session_mod().reconcile(rec, room, self.ctx.now())
	if answer == "drop" then
		local n = 0
		for _, lc in pairs(type(rec.lamps) == "table" and rec.lamps or {}) do
			n = n + ((type(lc) == "table" and lc.streamed) and 1 or 0)
		end
		self:save_sessions()
		return self:tell_held(id, "held room state dropped: the room went off unseen; " .. stay(n)
			.. " as the TV left them")
	end
	self:apply_loaded(id, rec)
	self:save_sessions()
	self:tell_held(id)
	if answer == "run_return" then
		-- RC133: the return as armed, the room_off's wall sensor verdict included.
		self:return_trigger(area, "room_off", { ambient = rec.return_ambient },
			num.finite(rec.return_armed_at) or self.ctx.now())
	end
end

local function session_hello_body(self, area_id, room)
	if area_id == nil then
		return
	end
	if room ~= "on" and room ~= "off" then
		room = "unknown"
	end
	self.hello_room[area_id] = room
	self:refresh_sessions_on()
	if self.loaded[area_id] ~= nil then
		return self:reconcile_loaded(area_id, room)
	end
	local s = self.sessions[area_id]
	local restore = self.restores[area_id]
	if not s or (restore and restore.session) then
		return  -- nothing held, or a return armed: the hello only confirms it
	end
	if session_mod().reconcile(reconcile_view(s), room, self.ctx.now()) == "drop" then
		self:end_session(area_id, "held room state dropped: the room went off unseen; " .. stay(self:streamed_count(area_id))
			.. " as the TV left them")
	end
end

-- The box's HELLO said the room's state (never a STATE, DD23).
function entertainment:session_hello(area_id, room)
	return self:protect("session_hello", session_hello_body, self, area_id, room)
end

-- Held Room State for an area.
function entertainment:session_text(area_id)
	local area = area_id ~= nil and self.by_id[area_id] or nil
	local s = area_id ~= nil and self.sessions[area_id] or nil
	return entertainment.held_text(area and view(area) or { name = s and s.name or "?" }, s)
end

-- Forget Pairing or an area change at the box (2.2 step 5): the held capture
-- of the area (of every area with a nil id) is dropped, nothing is sent, Last
-- Action says so.
function entertainment:session_forget(area_id)
	return self:protect("session_forget", function()
		local ids = area_id ~= nil and { area_id } or sorted_keys(self.sessions)
		for _, id in ipairs(ids) do
			self.loaded[id] = nil
			if self.sessions[id] then
				self:cancel_restore(id)
				self:end_session(id, "held room state dropped: the pairing changed")
			end
		end
		if area_id == nil then
			self.loaded = {}
		end
		self:save_sessions()
	end)
end

-- A resync finds a session older than SESSION_MAX_H with no return armed: it
-- is dropped, nothing sent (DD23, 2.2 step 5).
function entertainment:drop_aged()
	local max_s, now = session_const("SESSION_MAX_H") * 3600, self.ctx.now()
	for _, id in ipairs(sorted_keys(self.sessions)) do
		local s = self.sessions[id]
		if not s.armed and now - s.at > max_s then
			self:end_session(id, string.format("held room state dropped: older than %d hours; %s as they are",
				session_const("SESSION_MAX_H"), stay(self:streamed_count(id))))
		end
	end
end

-- Persistence (#613, 2.3, DD12) -----------------------------------------------------

function entertainment:hue_bridge_id()
	local id = call(self.ctx, "hue_bridge_id")
	return type(id) == "string" and id or nil
end

-- One open session as the record keeps it (session.encode stores each scene
-- fact once).
function entertainment:session_record(id, s)
	local lamps = {}
	for _, rid in ipairs(s.lamps) do
		local cap = self.pre[rid]
		if cap and cap.session == id then
			local rec = snapshot(cap)
			rec.streamed, rec.scene, rec.light = cap.streamed == true, cap.scene, cap.light
			lamps[rid] = rec
		end
	end
	return { at = s.at, trigger = s.trigger, via = s.via, room_at = s.room_at, return_armed_at = s.armed,
		return_ambient = s.armed and s.return_ambient or nil, ambient = s.ambient, als = s.als, lamps = lamps }
end

-- The record is gone: persist_delete, or a tombstone {} without it.
function entertainment:forget_record()
	if not self.record_written then
		return
	end
	self.record_written = false
	if type(self.ctx.persist_delete) == "function" then
		call(self.ctx, "persist_delete", entertainment.SESSION_KEY)
	else
		call(self.ctx, "persist_set", entertainment.SESSION_KEY, {})
	end
end

-- Write the record of every open session (and of those a hello has not
-- reconciled yet) now, or forget it when there is none.
function entertainment:save_sessions()
	if self.save_timer then
		pcall(self.save_timer.Cancel, self.save_timer)
		self.save_timer = nil
	end
	if not self.record_read then
		return  -- the stored record is not read yet (lamps_read): it is not overwritten before then
	end
	local areas = {}
	for id, rec in pairs(self.loaded) do
		areas[id] = rec
	end
	for id, s in pairs(self.sessions) do
		areas[id] = self:session_record(id, s)
	end
	if next(areas) == nil then
		return self:forget_record()
	end
	local record = { v = 1, hue_bridge_id = self:hue_bridge_id(), saved_at = self.ctx.now(), areas = areas }
	local ok, encoded, why = pcall(function()
		return session_mod().encode(record)
	end)
	if not ok or type(encoded) ~= "table" then
		self.ctx.log.warn("entertainment: the held room state could not be stored: %s",
			util.echo(ok and why or encoded, util.LOG_MAX))
		return
	end
	if type(self.ctx.persist_set) == "function" then
		call(self.ctx, "persist_set", entertainment.SESSION_KEY, encoded)
		self.record_written = true
	end
end

-- The record written within SAVE_DEBOUNCE_S (a later lamp's `streamed`).
function entertainment:save_soon()
	if self.save_timer then
		return
	end
	local mine
	local ok, timer = pcall(self.ctx.set_timer, entertainment.SAVE_DEBOUNCE_S * 1000, function()
		if self.save_timer == mine then
			self.save_timer = nil
			self:protect("store the held room state", self.save_sessions, self)
		end
	end)
	if ok and timer ~= nil then
		mine = timer
		self.save_timer = timer
	else
		self:save_sessions()
	end
end

-- Whether the lamps have been read since the start (the lights module's
-- full fetch): a record is never judged against lamps nobody has read (a
-- light GET that failed at the first resync would make every lamp "gone").
function entertainment:lamps_read()
	local lights = self:lights_module()
	if type(lights) ~= "table" or type(lights.models) ~= "table" or next(lights.models) == nil then
		return false
	end
	if type(lights.fetched) == "function" then
		local ok, done = pcall(lights.fetched, lights)
		return ok and done == true
	end
	return true
end

-- The first resync after a start whose lamps were read: the persisted
-- record, validated by session.decode (the Hue bridge's id, the age, the
-- areas and lamps that exist), waits for the box's hello (or meets one heard
-- already).
function entertainment:load_persisted()
	local ok, raw = pcall(function()
		return self.ctx.persist_get and self.ctx.persist_get(entertainment.SESSION_KEY)
	end)
	if not ok or type(raw) ~= "table" or next(raw) == nil then
		return
	end
	self.record_written = true
	local checks = { hue_bridge_id = self:hue_bridge_id(), now = self.ctx.now(),
		area = function(id) return self.by_id[id] ~= nil end,
		lamp = function(rid) return self:model(rid) ~= nil end }
	local okd, record, why = pcall(function()
		return session_mod().decode(raw, checks)
	end)
	if not okd or type(record) ~= "table" then
		self.ctx.log.info("entertainment: the room's light held before the restart is not used: %s",
			util.echo(okd and why or record, util.LOG_MAX))
		return self:forget_record()
	end
	for id, rec in pairs(type(record.areas) == "table" and record.areas or {}) do
		if self.sessions[id] then
			-- A trigger since the start opened a session before the lamps could be read: it is newer.
			self.ctx.log.info("entertainment: the room's light held before the restart for %s is not used: a newer "
				.. "one is held", util.echo(id, 40))
		else
			self.loaded[id] = rec
		end
	end
	for _, id in ipairs(sorted_keys(self.loaded)) do
		if self.hello_room[id] then
			self:reconcile_loaded(id, self.hello_room[id])
		end
	end
end

-- The return (#613, 2.2 step 3, 2.4, 2.7) --------------------------------------------

-- restore.plan's input (5.1) for an area's return; also what the execution
-- needs: the plan's order (T0n), the lamps still streaming, whether a word
-- stood, the Advanced Lighting scope.
function entertainment:plan_input(id, area, restore, s, after)
	local stopped_at, since, ctx = restore.stopped_at, restore.since, self.ctx
	local lamps, scenes, sync_scope, streaming, yielded = {}, {}, {}, 0, false
	for _, rid in ipairs(sorted_keys(set_of(s.lamps))) do
		sync_scope[rid] = true
		local room, set = self:room_of(rid)
		for member in pairs(set or {}) do
			sync_scope[member] = true
		end
		local cap = self.pre[rid]
		-- RC104: a lamp another area's open session also holds is not returned
		-- here; release_session hands its capture to that session, which
		-- returns it once, when it ends.
		if cap and cap.session == id and cap.streamed
			and not (self:held_active(rid, id) or self:kept_elsewhere(rid, id) or self:heir(rid, id)) then
			if self:is_streaming(rid) then
				streaming = streaming + 1
			else
				local pending, inflight = self:queued(rid)
				local model = self:model(rid)
				local caps = model and hue_model.caps(model)
				if caps then
					caps.online = model.online
				end
				local lamp = { rid = rid, cap = snapshot(cap), model = caps, room = room, scene = cap.scene, light = cap.light,
					notes = late_notes(cap, stopped_at), reached = self:reached(rid, since), busy = (pending or inflight) ~= nil,
					body_of = function(ms) return self:put_back_body(rid, stopped_at, ms) end }
				yielded = yielded or lamp.reached
				lamps[#lamps + 1] = lamp
				local scene = type(cap.scene) == "table" and cap.scene.scene or nil
				if scene ~= nil and scenes[scene] == nil then
					local now_s = call(ctx, "scene_now", scene)
					scenes[scene] = type(now_s) == "table" and now_s or false
				end
			end
		end
	end
	for _, rid in ipairs(area.lamps or {}) do
		sync_scope[rid] = true
	end
	local enabled = als_flags()
	local als
	if s.als and enabled and after ~= entertainment.LAMPS_ONLY then
		-- 2.7 "The return" step 1: the agent answers, the scene's id and name still match.
		local ok, why, scope = false, "the agent did not answer", nil
		if type(ctx.als_check) == "function" then
			local answer = { pcall(ctx.als_check, s.als) }
			if answer[1] then
				ok, why, scope = answer[2], answer[3], answer[4]
			end
		end
		als = { fact = s.als, ok = ok == true, why = why, scope = type(scope) == "table" and scope or set_of(s.lamps) }
	end
	local input = { area = { id = id, name = area.name }, now = self.ctx.now(), after = after,
		fade_ms = entertainment.PUT_BACK_FADE_MS, settings = self:settings(), state_body = entertainment.state_body,
		lamps = lamps, scenes = scenes, als = als, als_enabled = enabled, sync_scope = sync_scope,
		exact_on = restore_mod().EXACT_ON == true,
		blocked = function(set)
			return any_rid(set, function(rid)
				return self:is_streaming(rid) or self:held_active(rid, id) or self:kept_elsewhere(rid, id)
			end)
		end,
		said = function(set) return self:said(set, since) end,
		bright = function(room, pre)
			local v = call(ctx, "bright", room, pre, restore.ambient, "return")
			return type(v) == "table" and v or nil
		end }
	yielded = yielded or self:said(sync_scope, since)
	return input, { T0n = self.seq, streaming = streaming, yielded = yielded, als_scope = als and als.scope }
end

-- The plan when restore.plan fails: each lamp that streamed its own state
-- (the capture with the late notes), as #602 did, a word or a busy lamp aside.
local function fallback_plan(input)
	local puts, n = {}, 0
	for _, lamp in ipairs(input.lamps) do
		if not (lamp.reached or lamp.busy) and lamp.cap.on ~= nil then
			local body = lamp.body_of(fade_for(lamp.cap, input.settings))
			if body then
				puts[#puts + 1] = { rid = lamp.rid, body = body, kind = "before" }
				n = n + 1
			end
		end
	end
	return { recalls = {}, activations = {}, late_scenes = {}, puts = puts, skipped = {}, report = { before = n } }
end

-- The return: the plan made once (T0), the captures consumed and the record
-- forgotten, then executed (execute).
function entertainment:session_return(id, area, restore)
	local s = self.sessions[id]
	if not s then
		self.ctx.log.info("entertainment: %s: nothing held to put back", area.name)
		return
	end
	local after = self:after_sync()
	if after == entertainment.AS_HUE then
		self:end_session(id)
		self.ctx.log.info("entertainment: After A Sync Ends is %s: the lamps of %s stay as Hue leaves them",
			entertainment.AS_HUE, area.name)
		return
	end
	local input, extra = self:plan_input(id, area, restore, s, after)
	local ok, plan = pcall(function()
		return restore_mod().plan(input)
	end)
	if not ok or type(plan) ~= "table" then
		self.ctx.log.error("entertainment: the plan for %s failed: %s; each lamp gets its state from before the sync",
			area.name, util.echo(ok and "no plan" or plan, util.LOG_MAX))
		plan = fallback_plan(input)
	end
	local returned = {}
	for _, lamp in ipairs(input.lamps) do
		returned[lamp.rid] = true
	end
	self:release_session(id, false, false, returned)
	self:save_sessions()
	self:tell_held(id, nil, s.name)
	return self:execute(id, area, plan, input, extra, s.als)
end

-- Every send later than the plan is checked again when it goes (2.4
-- "Deferred sends"): skipped when the lamp streams again, another active
-- area holds it, a light-queue PUT for it is pending or in flight, or a word
-- newer than the plan came for it.
function entertainment:deferred_skip(run, rid)
	if self:said_after({ rid }, run.T0n) then
		run.word_skips = run.word_skips + 1
		return "a command came meanwhile"
	end
	local pending, inflight = self:queued(rid)
	if self:is_streaming(rid) or self:held_active(rid, run.id) or pending or inflight then
		return "it is busy again"
	end
	return nil
end

-- A list of { rid, body } sends (a fallback, after_puts), each checked again
-- when `deferred`.
function entertainment:send_list(run, list, deferred)
	local skipped = 0
	for _, item in ipairs(type(list) == "table" and list or {}) do
		local rid, body = item.rid or item[1], item.body or item[2]
		local why = deferred and rid and self:deferred_skip(run, rid) or nil
		if why then
			skipped = skipped + 1
			self.ctx.log.info("entertainment: %s is not put back: %s", tostring(rid):sub(1, 8), why)
		elseif rid and body and self:send_back(rid, body) then
			run.count = run.count + 1
			run.kinds.before = true
			run.sent_before = (run.sent_before or 0) + 1  -- Last Put-Back's "as before" (2.9)
		end
	end
	if skipped > 0 then
		run.notes[#run.notes + 1] = util.plural(skipped, "lamp") .. " not put back: a command came meanwhile"
	end
end

-- This module's recall over `scope`: its lamps' view changes are its own for
-- `seconds` (2.5).
function entertainment:mark_recalled(scope, seconds)
	local till = self.ctx.now() + seconds
	any_rid(scope, function(rid)
		self.recalled_until[rid] = till
		return false
	end)
end

-- The puts, PB11's late scenes, then the recalls and the activation.
function entertainment:execute(id, area, plan, input, extra, als_fact)
	local run = { id = id, area = area, plan = plan, input = input, T0n = extra.T0n, settings = input.settings,
		notes = {}, count = 0, kinds = {}, ok_recalls = {}, activated = false, outstanding = 0, word_skips = 0,
		yielded = extra.yielded, als_fact = als_fact, als_scope = extra.als_scope }
	if extra.streaming > 0 then
		run.notes[1] = util.plural(extra.streaming, "lamp") .. " still streaming: left as they are"
	end
	for _, put in ipairs(type(plan.puts) == "table" and plan.puts or {}) do
		if put.body and self:send_back(put.rid, put.body) then
			run.count = run.count + 1
			run.kinds[put.kind or "before"] = true
		end
	end
	for _, late in ipairs(type(plan.late_scenes) == "table" and plan.late_scenes or {}) do
		if self:recall_again(late.scene, area) then
			run.count = run.count + #(late.lamps or {})
			run.kinds.late = true
			run.sent_late = (run.sent_late or 0) + #(late.lamps or {})
		else
			self:send_list(run, late.fallback, false)
		end
	end
	local recalls = type(plan.recalls) == "table" and plan.recalls or {}
	run.recalls, run.scopes, run.deps, run.started, run.answered, run.left = recalls, {}, {}, {}, {}, #recalls
	for _, line in ipairs(type(plan.log) == "table" and plan.log or {}) do
		self.ctx.log.info("entertainment: %s: %s", area.name, util.echo(line, util.LOG_MAX))
	end
	for i, r in ipairs(recalls) do
		local S = type(input.scenes) == "table" and input.scenes[r.scene] or nil
		local scope = type(r.scope) == "table" and r.scope or (type(S) == "table" and type(S.scope) == "table"
			and S.scope.set) or nil
		run.scopes[i] = type(scope) == "table" and scope or set_of(r.lamps)
		run.deps[i] = {}
		for j = 1, i - 1 do
			if any_rid(run.scopes[j], function(rid) return run.scopes[i][rid] ~= nil end) then
				run.deps[i][#run.deps[i] + 1] = j
			end
		end
	end
	if run.left == 0 then
		self:activate_stage(run)
	else
		self:start_ready(run)
	end
	return run
end

-- Start every recall whose overlapping predecessors have answered; one
-- after another such starts after the plan, so it is checked again.
function entertainment:start_ready(run)
	for i in ipairs(run.recalls) do
		local ready = not run.started[i]
		for _, j in ipairs(ready and run.deps[i] or {}) do
			ready = ready and run.answered[j] == true
		end
		if ready then
			run.started[i] = true
			self:start_recall(run, i, #run.deps[i] > 0)
		end
	end
end

-- One recall (2.4): ctx.recall_scene with the come-up time and the level; a
-- chained one is cancelled for its scope by a word newer than the plan or a
-- lamp busy again, its covered lamps then taking their own put-back; one
-- that cannot start sends its fallback at once.
function entertainment:start_recall(run, i, deferred)
	local r, scope = run.recalls[i], run.scopes[i]
	local name = cap_name(r.name)
	if deferred and (self:said_after(scope, run.T0n) or run.input.blocked(scope)) then
		local word = self:said_after(scope, run.T0n)
		run.word_skips = run.word_skips + (word and 1 or 0)
		run.notes[#run.notes + 1] = "scene " .. name .. " not recalled: "
			.. (word and "a command came as the room went off" or "another sync holds a lamp of it")
		self:send_list(run, r.fallback, true)
		return self:recall_answered(run, i)
	end
	run.outstanding = run.outstanding + 1
	local once = false
	local function done(result, text)
		if once then
			return
		end
		once = true
		self:protect("recall answer", self.recall_done, self, run, i, result, text)
	end
	self:mark_recalled(scope, entertainment.OWN_WAIT_S)
	local ok, started = pcall(function()
		return self.ctx.recall_scene(r.scene, { action = r.action, duration = r.duration_ms, brightness = r.brightness },
			done)
	end)
	if (not ok or started == false) and not once then
		once = true
		run.outstanding = run.outstanding - 1
		self.ctx.log.warn("entertainment: scene %s was not recalled for %s: %s", name, run.area.name,
			util.echo(ok and "the bridge did not answer" or started, util.LOG_MAX))
		self:mark_recalled(scope, entertainment.PUT_SETTLE_S)
		run.notes[#run.notes + 1] = "scene " .. name .. " not recalled: the bridge did not answer; lamps put back"
		self:send_list(run, r.fallback, deferred)
		self:recall_answered(run, i)
	end
	self:maybe_finish(run)
end

-- A recall's answer (2.4): ok, the ladder's next rungs; failed, the
-- fallback (checked again); superseded, nothing (the person's word).
function entertainment:recall_done(run, i, result, text)
	run.outstanding = run.outstanding - 1
	local r, scope = run.recalls[i], run.scopes[i]
	local name = cap_name(r.name)
	if result == "ok" then
		local fade = (num.finite(r.duration_ms) or 0) / 1000
		self:mark_recalled(scope, entertainment.PUT_SETTLE_S + (fade > 0 and fade + entertainment.HUE_REREAD_S or 0))
		run.count = run.count + #(r.lamps or {})
		run.ok_recalls[#run.ok_recalls + 1] = r
		self.ctx.log.info("entertainment: scene %s recalled for %s", name, run.area.name)
		if r.after_puts then
			self:send_list(run, r.after_puts, true)
		end
		local again = num.finite(r.repeat_after_s)
		if again then
			run.outstanding = run.outstanding + 1
			local ok = pcall(self.ctx.set_timer, again * 1000, function()
				self:protect("recall again", self.repeat_recall, self, run, i)
			end)
			if not ok then
				run.outstanding = run.outstanding - 1
			end
		end
	elseif result == "superseded" then
		self:mark_recalled(scope, entertainment.PUT_SETTLE_S)
		run.word_skips = run.word_skips + 1
		self.ctx.log.info("entertainment: scene %s for %s was superseded by a later command", name, run.area.name)
	else
		self:mark_recalled(scope, entertainment.PUT_SETTLE_S)
		self.ctx.log.warn("entertainment: scene %s was not recalled for %s: %s", name, run.area.name,
			util.echo(text or "failed", util.LOG_MAX))
		run.notes[#run.notes + 1] = "scene " .. name .. " not recalled: the bridge did not answer; lamps put back"
		self:send_list(run, r.fallback, true)
	end
	self:recall_answered(run, i)
	self:maybe_finish(run)
end

-- The ladder's `repeat` rung: the same recall once more, checked again.
function entertainment:repeat_recall(run, i)
	run.outstanding = run.outstanding - 1
	local r, scope = run.recalls[i], run.scopes[i]
	if self:said_after(scope, run.T0n) or run.input.blocked(scope) then
		self.ctx.log.info("entertainment: scene %s is not recalled again: a command came meanwhile", cap_name(r.name))
	else
		local fade = (num.finite(r.duration_ms) or 0) / 1000
		self:mark_recalled(scope, entertainment.OWN_WAIT_S)
		pcall(self.ctx.recall_scene, r.scene, { action = r.action, duration = r.duration_ms, brightness = r.brightness },
			function(result)
				self:mark_recalled(scope, entertainment.PUT_SETTLE_S
					+ (result == "ok" and fade > 0 and fade + entertainment.HUE_REREAD_S or 0))
			end)
	end
	self:maybe_finish(run)
end

function entertainment:recall_answered(run, i)
	if run.answered[i] then
		return
	end
	run.answered[i] = true
	run.left = run.left - 1
	self:start_ready(run)
	if run.left == 0 then
		self:activate_stage(run)
	end
end

-- The one Advanced Lighting activation (2.7, DD27), after the last recall's
-- answer: checked again when there were recalls; the scope's lamps marked as
-- this module's burst; a refusal or an error sends its fallback.
function entertainment:activate_stage(run)
	if run.staged then
		return
	end
	run.staged = true
	local act = type(run.plan.activations) == "table" and run.plan.activations[1] or nil
	if type(act) ~= "table" then
		return self:maybe_finish(run)
	end
	local scope = type(act.scope) == "table" and act.scope or run.als_scope or set_of(act.lamps)
	local name, fact = cap_name(act.name), type(act.fact) == "table" and act.fact or run.als_fact
	if type(fact) ~= "table" or fact.id ~= act.id then
		fact = { id = act.id, name = act.name }
	end
	if #run.recalls > 0 and (self:said_after(scope, run.T0n) or run.input.blocked(scope)) then
		run.word_skips = run.word_skips + 1
		run.notes[#run.notes + 1] = string.format("Advanced Lighting scene %s not activated: a command came meanwhile; "
			.. "%s put back", name, util.plural(#(act.fallback or {}), "lamp"))
		self:send_list(run, act.fallback, true)
		return self:maybe_finish(run)
	end
	local _, burst = als_flags()
	local till = self.ctx.now() + burst
	any_rid(scope, function(rid)
		self.burst_until[rid] = till
		return false
	end)
	run.outstanding = run.outstanding + 1
	local once = false
	local function done(result, text)
		if once then
			return
		end
		once = true
		self:protect("activation answer", self.activation_done, self, run, act, scope, result, text)
	end
	local ok, sent = pcall(function()
		return self.ctx.als_activate(fact, done)
	end)
	if (not ok or sent == false) and not once then
		once = true
		self:activation_done(run, act, scope, "failed", ok and "not sent" or sent)
	end
	self:maybe_finish(run)
end

function entertainment:activation_done(run, act, scope, result, text)
	run.outstanding = run.outstanding - 1
	local name = cap_name(act.name)
	if result == "ok" then
		run.count = run.count + #(act.lamps or {})
		run.activated = true
		self.ctx.log.info("entertainment: Advanced Lighting scene %s activated for %s", name, run.area.name)
	else
		any_rid(scope, function(rid)
			self.burst_until[rid] = nil
			return false
		end)
		self.ctx.log.warn("entertainment: Advanced Lighting scene %s was not activated for %s: %s", name, run.area.name,
			util.echo(text or "failed", util.LOG_MAX))
		run.notes[#run.notes + 1] = string.format("Advanced Lighting scene %s not activated: the agent did not answer; "
			.. "%s put back", name, util.plural(#(act.fallback or {}), "lamp"))
		self:send_list(run, act.fallback, #run.recalls > 0)
	end
	self:maybe_finish(run)
end

-- The decision is complete when every recall has answered, the activation
-- has gone or been refused, and every follow-up was issued or skipped:
-- Last Action, on_restored (with a count) and on_decided, once.
function entertainment:maybe_finish(run)
	if run.finished or not run.staged or run.outstanding > 0 then
		return
	end
	run.finished = true
	local kinds = run.kinds
	local how
	if kinds.before or kinds.late then
		how = (kinds.before and kinds.late) and "mixed" or (kinds.late and "late" or "before")
	elseif #run.ok_recalls > 0 or run.activated then
		how = "scene"
	end
	local result = run.count > 0 and "restored" or ((run.yielded or run.word_skips > 0) and "yielded" or "nothing")
	local report = type(run.plan.report) == "table" and run.plan.report or {}
	local detail = {}
	for k, v in pairs(report) do
		detail[k] = v
	end
	detail.recalled = {}
	for _, r in ipairs(run.ok_recalls) do
		detail.recalled[#detail.recalled + 1] = { name = r.name, kind = r.kind, group_rid = r.group_rid,
			group_name = r.group_name, lamps = #(r.lamps or {}), scope_n = r.scope_n, level = r.brightness }
	end
	local act = run.plan.activations and run.plan.activations[1]
	detail.activated = run.activated and (type(report.activated) == "table" and report.activated
		or { name = act and act.name, lamps = act and #(act.lamps or {}) }) or nil
	detail.notes = {}
	for _, note in ipairs(type(report.notes) == "table" and report.notes or {}) do
		detail.notes[#detail.notes + 1] = note
	end
	for _, note in ipairs(run.notes) do
		detail.notes[#detail.notes + 1] = note
	end
	-- The lamps put back to their own state after the plan (a fallback, the
	-- ladder's after_puts) and PB11's late scenes count with the plan's puts.
	detail.before = count_of(report.before) + (run.sent_before or 0)
	detail.late = count_of(report.late) + (run.sent_late or 0)
	detail.up_s = math.floor(fade_for(nil, run.settings) / 1000 + 0.5)
	detail.warm_level = run.settings and run.settings.warm_level or nil
	detail.result = result
	self.ctx.log.info("entertainment: %s", entertainment.restored_text(run.area, run.count, how, detail))
	if run.count > 0 then
		self:protect("on_restored", self.ctx.on_restored, run.area, run.count, how, detail)
	end
	call(self.ctx, "on_decided", run.area, result, detail)
end

-- Fetching and events ---------------------------------------------------------------

-- Replace the areas and the lamp map with a fetch's items, then fire the
-- transitions since the last fetch (none after load). #613: the first fetch
-- after a start, and every full one (`tier` not "quick"), seeds the lamp
-- ring while a bound box manages an area; the first whose lamps were read
-- loads the persisted session record (applied when the box's hello agrees,
-- 2.3); every one drops
-- a session older than SESSION_MAX_H with no return armed.
function entertainment:absorb(got, tier)
	local first = not self.fetched
	local lights = self:lights_module()
	local owners = got.entertainment and hue_model.entertainment_owners(got.entertainment, lights and lights.devices)
		or self.owners
	local areas = {}
	for _, item in ipairs(got.configuration) do
		local area = hue_model.entertainment_area(item, owners)
		if area then
			areas[area.id] = area
		end
	end
	local events = {}
	if self.fetched then
		local ids = {}
		for id in pairs(self.by_id) do
			ids[id] = true
		end
		for id in pairs(areas) do
			ids[id] = true
		end
		for _, id in ipairs(sorted_keys(ids)) do
			local old, new = self.by_id[id], areas[id]
			local was = old and old.status or "inactive"
			local is = new and new.status or "inactive"
			if was ~= is then
				events[#events + 1] = { area = new or old, started = is == "active" }
			end
		end
	end
	self.owners, self.by_id, self.fetched = owners, areas, true
	for _, event in ipairs(events) do
		self:transition(event.area, event.started)
	end
	for _, id in ipairs(sorted_keys(areas)) do
		if areas[id].status == "active" then
			self:keep_lamps(areas[id])
		end
	end
	local was_on = self.sessions_on
	if self:refresh_sessions_on() and was_on and (first or tier ~= "quick") then
		self:seed_rings()
	end
	if not self.record_read and self:lamps_read() then
		self.record_read = true
		self:load_persisted()
		if next(self.sessions) ~= nil then
			self:save_sessions()  -- what was held before the record could be read
		end
	end
	self:drop_aged()
	self:prune()
	self:check_restores()
	self.ctx.log.debug("entertainment: %d areas, %d lamp services cached", #sorted_keys(areas), #sorted_keys(owners))
end

-- `tier` "quick" (the resync after a silence) reads only the areas once a
-- fetch has read the lamp map: the services rarely change, the events keep
-- the map current, and the 10-minute quick read stays within the hourly
-- request budget (bridge/housekeeping.lua HOUR_BUDGET, 16 GETs a read on a
-- Bridge Pro). The full tier reads both.
function entertainment:fetch_all(done, tier)
	done = type(done) == "function" and done or function() end
	local got = {}
	local function step(i)
		local res = entertainment.RESOURCES[i]
		if res and res.kind == "entertainment" and tier == "quick" and self.fetched then
			res = nil
		end
		if not res then
			return done(self:protect("absorb", self.absorb, self, got, tier) == true)
		end
		self.ctx.http({ path = res.path, method = "GET" }, function(r)
			self:protect("fetch " .. res.kind, function()
				local items = type(r) == "table" and r.ok and type(r.json) == "table" and r.json.data or nil
				if type(items) ~= "table" then
					local why = type(r) == "table" and not r.ok and util.echo(r.err, util.LOG_MAX) or "malformed response"
					self.ctx.log.warn("entertainment: GET %s: %s; the areas stay as they were", res.path, why)
					return done(false)
				end
				got[res.kind] = items
				step(i + 1)
			end)
		end)
	end
	step(1)
end

-- An entertainment item: the lamp map. True when it changed.
function entertainment:on_service_item(item, kind)
	local id = hue_model.resource_id(item.id)
	if id == nil then
		return false
	end
	if kind == "delete" then
		local had = self.owners[id] ~= nil
		self.owners[id] = nil
		return had
	end
	local lights = self:lights_module()
	local light = hue_model.entertainment_light(item, lights and lights.devices)
	if light and self.owners[id] ~= light then
		self.owners[id] = light
		return true
	end
	return false
end

-- An entertainment_configuration item; a status change joins `events`.
function entertainment:on_area_item(item, kind, events)
	local id = hue_model.resource_id(item.id)
	if id == nil then
		return
	end
	if kind == "add" then
		local area = hue_model.entertainment_area(item, self.owners)
		if area then
			local old = self.by_id[id]
			self.by_id[id] = area
			if (old and old.status or "inactive") ~= area.status then
				events[#events + 1] = { area = area, started = area.status == "active" }
			end
		end
	elseif kind == "delete" then
		local old = self.by_id[id]
		self.by_id[id] = nil
		if old and old.status == "active" then
			events[#events + 1] = { area = old, started = false }  -- [assumed]: deleting an area ends its stream
		end
	elseif kind == "update" then
		local area = self.by_id[id]
		if not area then
			self.ctx.log.debug("entertainment: update for unknown area %s ignored until the next resync", id:sub(1, 8))
			return
		end
		if util.has_field(hue_model.area_update(area, item, self.owners), "status") then
			events[#events + 1] = { area = area, started = area.status == "active" }
		end
	end
end

-- One event-stream container. Runs inside OnBodyChunk: no transfer starts
-- here (a restore only arms its timer). The status changes fire after the
-- whole container is in, so an area and its lamp services arriving together
-- are resolved first.
local function on_container_body(self, container)
	if type(container) ~= "table" or type(container.data) ~= "table" then
		return
	end
	local kind = container.type
	local events, owners_changed = {}, false
	for _, item in ipairs(container.data) do
		if type(item) == "table" then
			if item.type == "entertainment" then
				owners_changed = self:on_service_item(item, kind) or owners_changed
			elseif item.type == "entertainment_configuration" then
				self:on_area_item(item, kind, events)
			end
		end
	end
	if owners_changed then
		for _, area in pairs(self.by_id) do
			area.lamps = hue_model.area_lamps(area, self.owners)
		end
	end
	for _, event in ipairs(events) do
		self:transition(event.area, event.started)
	end
	self:check_restores()
end

function entertainment:on_container(container)
	self:protect("event container", on_container_body, self, container)
end

-- What Composer shows ----------------------------------------------------------------

-- The areas, sorted by name (then id), as copies with `lamps` and `streaming`.
function entertainment:areas()
	local list = {}
	for _, area in pairs(self.by_id) do
		list[#list + 1] = area
	end
	table.sort(list, function(a, b)
		local ka, kb = util.norm(a.name), util.norm(b.name)
		if ka ~= kb then
			return ka < kb
		end
		return a.id < b.id
	end)
	for i, area in ipairs(list) do
		list[i] = view(area)
	end
	return list
end

-- The Entertainment Areas row (contract §4.4): "Living Room TV (5 lamps,
-- syncing: another app) | Office (3 lamps)", "None" without areas. At most
-- rows.ROW_MAX bytes (the rows rule, #489 C-4): the areas that fit, then
-- "+N more"; a first area too long on its own is cut (util.echo).
function entertainment:row()
	local list = self:areas()
	if #list == 0 then
		return entertainment.NONE
	end
	local parts = {}
	for i, area in ipairs(list) do
		local text = area.name .. " (" .. util.plural(#area.lamps, "lamp")
		if area.streaming then
			text = text .. ", syncing: " .. self:area_label(area)
		end
		parts[i] = text .. ")"
	end
	local used, fit = 0, 0
	for i, part in ipairs(parts) do
		local add = #part + (i > 1 and #ROW_SEP or 0)
		local rest = #parts - i
		local more = rest > 0 and (#ROW_SEP + #string.format("+%d more", rest)) or 0
		if used + add + more > rows.ROW_MAX then
			break
		end
		used, fit = used + add, i
	end
	if fit == #parts then
		return table.concat(parts, ROW_SEP)
	elseif fit == 0 then
		return util.echo(parts[1], rows.ROW_MAX)
	end
	return table.concat(parts, ROW_SEP, 1, fit) .. ROW_SEP .. string.format("+%d more", #parts - fit)
end

-- A copy of a lamp's capture (PRE_FIELDS, with `source` and `streamed`; for
-- a session's, #613, its `session` area id, `scene` fact, `als` fact and
-- `light` reading), or nil while it is not held; for the specs.
function entertainment:pre_sync(rid)
	local pre = rid ~= nil and self.pre[rid] or nil
	if not pre then
		return nil
	end
	local out = snapshot(pre)
	out.source, out.streamed = pre.source, pre.streamed
	out.session, out.scene, out.als, out.light = pre.session, pre.scene, pre.als, pre.light
	return out
end

-- Last Action texts (stage 1 §4.4; the put-back's `how`, #602: AC57, AC60;
-- `scene`, #613: only recalls and activations were sent).
entertainment.RESTORED_HOW = {
	before = "their state from before the sync",
	late = "the command given as the sync ended",
	mixed = "their state from before the sync, or the command given as it ended",
	scene = "the scene from before the sync",
}

function entertainment.started_text(area)
	return "Sync started: " .. tostring(area and area.name or "?")
end

-- #613 (2.9): an area copy with `self_stop` (the clock time of a self-stop
-- in an open session) says the lamps stay as the TV left them.
function entertainment.stopped_text(area)
	local text = "Sync stopped: " .. tostring(area and area.name or "?")
	if type(area) == "table" and type(area.self_stop) == "string" then
		text = text .. " (the sync stopped on its own at " .. area.self_stop .. ": the lamps stay as the TV left them)"
	end
	return text
end

-- The pieces of 2.9 from a decision's detail (restore.plan's report, with
-- the execution's notes, `up_s` and `warm_level`): the recalls and the
-- activation that went, the lamps turned off and warm white, then the notes.
-- The lamps put back to their state (`before`, `late`) are the `how` clause's.
function entertainment.detail_pieces(detail)
	local pieces = {}
	if type(detail) ~= "table" then
		return pieces
	end
	local up_s = count_of(detail.up_s)
	for _, r in ipairs(type(detail.recalled) == "table" and detail.recalled or {}) do
		local where = type(r.group_name) == "string" and (" for " .. cap_name(r.group_name)) or ""
		if r.kind == "smart" then
			pieces[#pieces + 1] = string.format("scene %s activated%s", cap_name(r.name), where)
		elseif num.finite(r.level) then
			pieces[#pieces + 1] = string.format("scene %s recalled at %d %%: the room was dimmed", cap_name(r.name),
				count_of(r.level))
		else
			-- The lamps the recall reaches: its whole room or zone when known (2.9), else the area's.
			local n = count_of(r.scope_n)
			pieces[#pieces + 1] = string.format("scene %s recalled%s, %s, up over %d s", cap_name(r.name), where,
				util.plural(n > 0 and n or count_of(r.lamps), "lamp"), up_s)
		end
	end
	local act = detail.activated
	if type(act) == "table" then
		local others = count_of(act.others)
		pieces[#pieces + 1] = string.format("Advanced Lighting scene %s activated: %s%s", cap_name(act.name),
			util.plural(count_of(act.lamps), "lamp"), others > 0 and (" and " .. util.plural(others, "other load")) or "")
	end
	local off = type(detail.off) == "table" and detail.off or {}
	local source = type(off.source) == "string" and off.source or "sun"
	local bright, scene, word = count_of(off.bright), count_of(off.scene), count_of(off.word)
	if bright > 0 then
		pieces[#pieces + 1] = string.format("%s off: the room is bright (%s)", util.plural(bright, "lamp"), source)
	end
	if scene > 0 then
		pieces[#pieces + 1] = util.plural(scene, "lamp") .. " off: the room is back in its scene"
	end
	if word > 0 then
		pieces[#pieces + 1] = util.plural(word, "lamp") .. " off: a command came as the room went off"
	end
	local rest = count_of(off.n or off[1]) - bright - scene - word
	if rest > 0 then
		pieces[#pieces + 1] = util.plural(rest, "lamp") .. " off"
	end
	local warm = type(detail.warm) == "table" and detail.warm or {}
	local warm_n = count_of(warm.n or warm[1])
	if warm_n > 0 then
		pieces[#pieces + 1] = string.format("%s warm white %d %%: the room is dim (%s)", util.plural(warm_n, "lamp"),
			count_of(num.finite(warm.level) or num.finite(detail.warm_level) or entertainment.WARM_LEVEL),
			type(warm.source) == "string" and warm.source or "sun")
	end
	for _, note in ipairs(type(detail.notes) == "table" and detail.notes or {}) do
		if type(note) == "string" and note ~= "" then
			pieces[#pieces + 1] = note
		end
	end
	return pieces
end

-- The restore's Last Action text. With no `detail` it is #602's, byte for
-- byte; with one (#613), the pieces of 2.9 follow the lamps' clause, joined
-- by "; ", or stand alone when only scenes were recalled or activated.
function entertainment.restored_text(area, count, how, detail)
	local name = tostring(area and area.name or "?")
	local lamps = util.plural(num.int(count, 0) or 0, "lamp")
	local said = entertainment.RESTORED_HOW[how]
	if type(detail) ~= "table" then
		return string.format("Lights put back after the sync: %s (%s%s)", name, lamps, said and (", " .. said) or "")
	end
	local pieces = entertainment.detail_pieces(detail)
	local parts = {}
	if how ~= "scene" or #pieces == 0 then
		parts[1] = lamps .. (said and (", " .. said) or "")
	end
	for _, piece in ipairs(pieces) do
		parts[#parts + 1] = piece
	end
	return "Lights put back after the sync: " .. name .. " (" .. table.concat(parts, "; ") .. ")"
end

-- The line of Last Put-Back (2.9): the area, then what the last decision
-- did, at most LINE_MAX bytes, a scene's name capped first.
function entertainment.short_text(area, detail)
	local name = util.display_name(area and area.name or "?")
	detail = type(detail) == "table" and detail or {}
	local parts = {}
	local recalled = type(detail.recalled) == "table" and detail.recalled or {}
	if #recalled > 0 then
		parts[1] = "scene " .. cap_name(recalled[1].name) .. " back"
			.. (#recalled > 1 and string.format(" +%d", #recalled - 1) or "")
	end
	if type(detail.activated) == "table" then
		parts[#parts + 1] = "Advanced Lighting scene " .. cap_name(detail.activated.name) .. " back"
	end
	local before = count_of(detail.before) + count_of(detail.late)
	if before > 0 then
		parts[#parts + 1] = util.plural(before, "lamp") .. " as before"
	end
	local warm = type(detail.warm) == "table" and count_of(detail.warm.n or detail.warm[1]) or 0
	if warm > 0 then
		parts[#parts + 1] = util.plural(warm, "lamp") .. " warm white"
	end
	local off = type(detail.off) == "table" and count_of(detail.off.n or detail.off[1]) or 0
	if off > 0 then
		parts[#parts + 1] = util.plural(off, "lamp") .. " off"
	end
	if #parts == 0 then
		parts[1] = detail.result == "yielded" and "a command came: nothing put back" or "nothing put back"
	end
	return util.echo(name .. ": " .. table.concat(parts, ", "), entertainment.LINE_MAX)
end

-- The line of Held Room State (2.9) for an area's open session (nil: none):
-- its scene, the Advanced Lighting scene, or none, and how many lamps, at
-- most LINE_MAX bytes. It names a scene, never a coordinate or a time.
function entertainment.held_text(area, session)
	local name = util.display_name(area and area.name or "?")
	if type(session) ~= "table" then
		return util.echo(name .. ": nothing held", entertainment.LINE_MAX)
	end
	local lamps = util.plural(count_of(session.n), "lamp")
	local text
	if type(session.als) == "table" then
		text = string.format("%s: Advanced Lighting scene %s, %s", name, cap_name(session.als.name), lamps)
	elseif type(session.scene_name) == "string" then
		text = string.format("%s: scene %s, %s", name, cap_name(session.scene_name), lamps)
	else
		text = string.format("%s: %s, no scene", name, lamps)
	end
	return util.echo(text, entertainment.LINE_MAX)
end

return entertainment
