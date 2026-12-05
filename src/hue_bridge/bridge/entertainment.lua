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
--   entertainment.started_text(area), stopped_text(area), restored_text(area, count, how)
--                              the bridge's Last Action texts (stage 1 §4.4; how, #602)
--   entertainment.state_body(state, model, extras, duration_ms)   the CLIP v2 light PUT
--                              body of a state, with dynamics.duration when given one
-- Withdrawn 2026-12-05 with the last word (the owner's AQ4 reversed): keeps(),
-- keep_command(), held(), unechoed(), RESTORE_FETCH and its GET, KEEP_COMMANDS.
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
-- coordinator. The scene-aware restore (the room's own scene recalled after
-- the film) is #613, not this module's.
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

-- The values of the bridge's property After A Sync Ends (contract §4.4).
entertainment.PUT_BACK = "Put the lights back"
entertainment.AS_HUE = "As Hue decides"
entertainment.AFTER_SYNC = { entertainment.PUT_BACK, entertainment.AS_HUE }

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

-- After A Sync Ends: "As Hue decides" when the property says so, else the default.
function entertainment:after_sync()
	local ok, value = pcall(self.ctx.after_sync)
	if ok and value == entertainment.AS_HUE then
		return entertainment.AS_HUE
	end
	return entertainment.PUT_BACK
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

-- True when an active area or a waiting restore (other than `except_id`)
-- still needs the lamp's capture.
function entertainment:covered(rid, except_id)
	if self:held_active(rid, except_id) then
		return true
	end
	for id, restore in pairs(self.restores) do
		if id ~= except_id and contains(restore.lamps, rid) then
			return true
		end
	end
	return false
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
function entertainment:asked(rid, word, how)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return false
	end
	local now = self.ctx.now()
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
function entertainment:keep_lamps(area)
	for _, rid in ipairs(area.lamps) do
		local cap = self.pre[rid] or self:capture(rid)
		if cap and self:is_streaming(rid) then
			cap.streamed = true
		end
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
			cap.streamed = true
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
function entertainment:lamp_changed(rid, changed)
	rid = hue_model.resource_id(rid)
	if rid == nil or not touches_view(changed) then
		return
	end
	self.answered[rid], self.on_way[rid] = nil, nil
	local cap = self.pre[rid]
	if not cap or cap.normal_at == nil or cap.reached or self:is_streaming(rid) then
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
	self:check_restores()
end

-- Streams starting and stopping -------------------------------------------------

function entertainment:transition(area, started)
	if started then
		self.named[area.id] = nil  -- PB3b: who streams this time
		self.ctx.log.info("entertainment: %s started syncing (%s)", area.name, self:area_label(area))
		self:cancel_restore(area.id)  -- it streams again: its lamps stay held
		self:end_keep(area.id, true)  -- and a keep is over: the stream is back (#586)
		self:keep_lamps(area)
	else
		self.ctx.log.info("entertainment: %s stopped syncing", area.name)
		local held, since = self.held_areas[area.id], self:pending_since(area.id)
		self:end_keep(area.id, true)
		self.stopped[area.id] = since or self.ctx.now()  -- a pending keep's cap runs from its first report
		if self:kept(area.id) then
			self:track_keep(area.id)
		elseif held then
			self.held_areas[area.id] = true  -- the next check releases the lamps it held
		end
	end
	self:protect("on_stream", self.ctx.on_stream, view(area), started)
	if not started then
		self:start_restore(area)
	end
end

function entertainment:cancel_restore(id)
	local restore = self.restores[id]
	if restore then
		if restore.timer then
			restore.timer:Cancel()
		end
		self.restores[id] = nil
	end
end

function entertainment:start_restore(area)
	self:cancel_restore(area.id)
	local lamps = copy_list(area.lamps)
	if self:after_sync() ~= entertainment.PUT_BACK then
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
-- capture.
function entertainment:put_back_body(rid, stopped_at)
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
	local body = entertainment.state_body(word, model or {}, extras, entertainment.PUT_BACK_FADE_MS)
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
	return queued ~= false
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

function entertainment:run_restore(id, restore)
	if self.restores[id] ~= restore then
		return  -- cancelled, or replaced by a later stop
	end
	self.restores[id] = nil
	restore.timer = nil
	local area = self.by_id[id] and view(self.by_id[id]) or restore.area
	if self:after_sync() ~= entertainment.PUT_BACK then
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
function entertainment:put_lamps_back(id, area, lamps, stopped_at)
	local count, how, scenes, order = 0, {}, {}, {}
	for _, rid in ipairs(lamps) do
		if not (self:held_active(rid, id) or self:is_streaming(rid) or self:kept_elsewhere(rid, id)) then
			local cap = self.pre[rid]
			if cap and cap.streamed then
				local pending, inflight = self:queued(rid)
				if cap.reached then
					self.ctx.log.debug("entertainment: %s is not put back: a change reached it after the sync", rid:sub(1, 8))
				elseif pending or inflight then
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
		else
			for _, lamp in ipairs(scenes[scene]) do
				if lamp.body and self:send_back(lamp.rid, lamp.body) then
					count = count + 1
					how[lamp.kind] = true
				end
			end
		end
	end
	if count > 0 then
		local kind = (how.late and how.before) and "mixed" or (how.late and "late" or "before")
		self.ctx.log.info("entertainment: %s", entertainment.restored_text(area, count, kind))
		self:protect("on_restored", self.ctx.on_restored, area, count, kind)
	end
end

function entertainment:stop()
	for _, id in ipairs(sorted_keys(self.restores)) do
		self:cancel_restore(id)
	end
	for _, id in ipairs(sorted_keys(self.keep_timers)) do
		self:end_keep(id)
	end
end

-- Fetching and events ---------------------------------------------------------------

-- Replace the areas and the lamp map with a fetch's items, then fire the
-- transitions since the last fetch (none after load).
function entertainment:absorb(got)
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
			return done(self:protect("absorb", self.absorb, self, got) == true)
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

-- A copy of a lamp's capture (PRE_FIELDS, with `source` and `streamed`), or
-- nil while it is not held; for the specs.
function entertainment:pre_sync(rid)
	local pre = rid ~= nil and self.pre[rid] or nil
	if not pre then
		return nil
	end
	local out = snapshot(pre)
	out.source, out.streamed = pre.source, pre.streamed
	return out
end

-- Last Action texts (stage 1 §4.4; the put-back's `how`, #602: AC57, AC60).
entertainment.RESTORED_HOW = {
	before = "their state from before the sync",
	late = "the command given as the sync ended",
	mixed = "their state from before the sync, or the command given as it ended",
}

function entertainment.started_text(area)
	return "Sync started: " .. tostring(area and area.name or "?")
end

function entertainment.stopped_text(area)
	return "Sync stopped: " .. tostring(area and area.name or "?")
end

function entertainment.restored_text(area, count, how)
	local lamps = util.plural(num.int(count, 0) or 0, "lamp")
	local said = entertainment.RESTORED_HOW[how]
	return string.format("Lights put back after the sync: %s (%s%s)", tostring(area and area.name or "?"), lamps,
		said and (", " .. said) or "")
end

return entertainment
