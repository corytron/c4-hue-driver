-- The Hue entertainment areas the bridge knows, and the put-back of their
-- lamps when a sync ends (2.0, #514; the last word since #602). The contracts
-- are docs/hdmi-sync-stage1-design.md §4.2 to §4.4 for the areas and
-- docs/syncbox-awake-design.md section 10 (PB1 to PB14) for the put-back,
-- which replaces stage 1's §4.3 (design docs/hdmi-sync-design.md §6.2 and
-- §6.3, amended; contracts C6 and C7 of docs/hdmi-sync-contracts.md).
-- bridge/hue_model.lua parses the CLIP v2 items (entertainment_area,
-- entertainment_owners, area_update; field names from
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
--   [assumed, AM26] the event stream reports a streaming lamp's view changes
--                 (PB1, N1); RESTORE_FETCH builds the other answer: the restore
--                 reads the view with one GET of the light collection first.
--   [assumed, AM26] a command to a streaming lamp leaves the stream alone (PB12);
--                 KEEP_COMMANDS builds the other answer (PB12-F, N3).
--   [assumed, AM14] the bridge passes on a PUT equal to its REST view (PB3): the
--                 put-back's body always equals that view.
--   [assumed, AM15] the area applies no "light state after streaming" of its own
--                 (AF10: none was reported); HUE_END_STATE builds the other answer
--                 (PB13's end-state clause).
--   [assumed, AM16] a Control4 PUT's echo comes within PUT_SETTLE_S.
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
--   e:lamp_changed(rid, changed)          an event changed a lamp's view (lights.lua, #602):
--                              `changed` is hue_model.update's list; the echo of a Control4
--                              PUT, or PB13's change after the stream
--   e:settle()                 end of a lights container or fetch: on_lamps_changed(rids)
--                              once with the lamps lamp_mode named since the last settle.
--   e:keeps()                  true while After A Sync Ends is "Put the lights back": a
--                              Control4 command to a streaming lamp is sent and kept for the
--                              sync's end (PB12); false: refused (PB5)
--   e:body(rid)                the lamp's put-back body now, and its last word (PB1, PB3):
--                              body, word
--   e:sent(rid, body)          a Control4 PUT for a held lamp was answered (the driver's
--                              light queue, #602): its fields win over the view for
--                              PUT_SETTLE_S, or until its echo (PB1)
--   e:keep_command(rid, fields)   PB12-F (KEEP_COMMANDS): a Control4 command refused at a
--                              held lamp is kept, field by field, for the put-back; true when
--                              kept (false when KEEP_COMMANDS is off, or the lamp is not held)
--   e:held(rid)                true while the lamp is in a held period (PB12-F's scene
--                              refusal)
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
--   entertainment.state_body(state, model, extras)   the CLIP v2 light PUT body of a state
--
-- ctx fields (http required; the rest optional):
--   http(req, cb)              req = { path, method = "GET" }; the driver adds ip and key;
--                              cb(result) with result.ok, result.json, result.err
--   log, now                   common.log / os.time look-alikes
--   set_timer(delay_ms, fn)    C4:SetTimer(delay_ms, fn), an object with Cancel()
--                              [verified: API 34/_1], as bridge/scenes.lua takes it
--   lights                     the bridge.lights instance, or a function returning it:
--                              its `models` (rid -> normalised light, with `streaming`),
--                              `devices` (for a service without renderer_reference) and,
--                              with RESTORE_FETCH, `on_container` (the GET's view goes to
--                              the lamps' devices, PB6b)
--   on_stream(area, started)   an area started (true) or stopped (false) streaming
--   on_lamps_changed(rids)     some lamps' `streaming` changed; once per settle
--   after_sync()               "Put the lights back" (default) or "As Hue decides"
--   put_back(rid, body, done)  one lamp's put-back PUT body, through the lights queue;
--                              false when it was not queued; done(result) optional
--   on_restored(area, count, how)   the restore of an area sent `count` lamps (count > 0);
--                              how: "before" (every lamp got its state from before the
--                              sync), "asked" (what was asked during it), "mixed"
--   queued(rid)                the light queue's Control4 PUT for the lamp not yet
--                              answered (#602, PB1): pending, inflight (each the queue's
--                              fields, bridge/commands.lua, or nil)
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
-- The put-back (docs/syncbox-awake-design.md 10.2; the owner's AQ4: "queue up
-- whatever was asked of the light during sync and apply the end state, if
-- nothing is asked during sync we apply the before sync state"). Terms: a
-- lamp is held from the first of its area's active status or its own
-- streaming report until its put-back is queued or dropped; its capture
-- (pre[rid]) is its view at the start of that period, with `source`
-- ("before", or "first_sight" when it already streamed at its first report)
-- and `streamed` (it reported streaming in the period); its last word is the
-- bridge's REST view of it as the lights module models it, under any Control4
-- PUT for it still queued, in flight, or answered less than PUT_SETTLE_S ago
-- without its echo (PB1). The view is the queue: a PUT to a streaming lamp
-- changes only the view (AF10), so it holds whatever was asked during the
-- sync, from Control4 or from Hue, field by field, and with nothing asked its
-- state from before the sync.
--   - The wait (PB3b): when an area stops and After A Sync Ends is "Put the
--     lights back", it waits until none of its lamps streams (a lamp streaming
--     in another active area does not hold it up), then RESTORE_AFTER_S when a
--     bound box names the area, RESTORE_UNBOUND_S otherwise ("another app"),
--     whose resync pauses nothing keeps. A stream that returns cancels it.
--   - Always send, only to lamps that streamed (PB3): every lamp of the area
--     that reported streaming in its held period, does not stream now and is
--     held by no other active or kept area gets one PUT of its last word,
--     whether or not the view already reads it (a stream leaves the lamp in the
--     TV's last frame whatever the view says). A lamp that never streamed gets
--     nothing (a command it obeyed during the stream stands).
--   - The body (PB3, N2): a bare off, or on with brightness and colour in one
--     body; for a lamp whose view reports gradient points or an active effect,
--     those too, while nothing was asked of its colour during the sync (or the
--     gradient or effect itself was); a colour asked during the sync wins alone.
--   - PB4: a streamed lamp with no model at the restore gets its capture,
--     logged; with neither, nothing.
--   - PB5 (As Hue decides): no PUT, the capture dropped at the stop; the driver
--     refuses Control4 commands to streaming lamps (keeps() false).
--   - PB13: a change to the view after the lamp's own normal report and before
--     its put-back is sent (Goodnight, a scene as the sync ends, a Hue
--     automation then) reached the lamp itself: its put-back is dropped; the
--     late echo of a Control4 PUT sent while it streamed is no such change.
--     With HUE_END_STATE, the last word is the view at the normal report, and a
--     change in the RESTORE_AFTER_S after it is Hue's own end state, no word.
--   - RESTORE_FETCH (PB1, N1): the restore first reads the view with one GET of
--     the light collection, hands it to the lights module (the devices show a
--     Hue-side change then, PB6b), and sends what it reads, with a Control4 PUT
--     still queued or in flight on top; PUT_SETTLE_S is not needed then.
--   - KEEP_COMMANDS (PB12-F, N3): the driver refuses a Control4 command at a
--     held lamp and keeps it here (keep_command); the put-back merges it over
--     the view, field by field.
-- Everything is kept in memory only: after a reload a lamp that streams at the
-- first fetch is held (its capture "first_sight") and put back at its stop
-- with its last word, which the bridge kept through the reload; one that reads
-- normal at the first fetch is never put back (PB10).
--
-- Control4's lighting guidelines (docs/c4-lighting-guidelines.md; the light_v2
-- best practices, docs/syncbox-awake-design.md section 12): one PUT carries a
-- lamp's on, level and colour together, as the best practice on consecutive
-- brightness and colour commands asks; an off last word goes as a bare off, so
-- no colour is set on a lamp that stays off; after the sync the lamp is in the
-- state of the last word it was given, whoever gave it, as a Control4 dimmer
-- would be (L6, L9); a change that reached the lamp after its stream is never
-- overwritten by an older word (PB13). Departures (PB4, PB10, PB14, the wait of
-- PB3b) are D21's, written under it by the coordinator.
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
-- and starts no transfer (a restore, and its GET, only ever start from its
-- timer); every callback the module makes, and every timer body, is
-- pcall-wrapped.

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

-- The restore's one GET with RESTORE_FETCH (PB1): the light collection, the
-- request bridge/lights.lua's fetch_all makes first.
entertainment.LIGHT_PATH = "/clip/v2/resource/light"

-- Seconds after the last of an area's lamps stops streaming before the
-- put-back goes out when a bound box names the area (PB3b): a box's resync
-- pauses the stream 6 to 11 s (AF9), and the keep window rides those out.
entertainment.RESTORE_AFTER_S = 3

-- The same for an area no bound box names ("another app", PB3b): nothing
-- keeps those streams through a resync, and the put-back would otherwise
-- light the room for the rest of every pause [assumed: other streamers pause
-- as a box does].
entertainment.RESTORE_UNBOUND_S = 12

-- How long an answered Control4 PUT wins over the view while its echo has
-- not come (PB1) [assumed: the echo comes within 3 s; AM16].
entertainment.PUT_SETTLE_S = 3

-- PB1's other answer (N1; AM26 chooses): true, the restore reads the view
-- with one GET of the light collection before it sends.
entertainment.RESTORE_FETCH = false

-- PB12-F (N3; AM26 chooses): true, the driver refuses a Control4 command at a
-- held lamp and keeps it here for the put-back.
entertainment.KEEP_COMMANDS = false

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

-- A capture and a last word: the model's fields the put-back reads (#602:
-- the gradient's points and mode, and the effect, PB3).
local PRE_FIELDS = { "on", "brightness", "x", "y", "mirek", "color_mode", "gradient", "gradient_mode", "effect" }

-- The fields of hue_model.update's list that change a lamp's view (lamp_changed).
local VIEW_FIELDS = { on = true, brightness = true, x = true, y = true, mirek = true, color_mode = true,
	gradient = true, effect = true }

-- Hue's mirek range when the lamp's own is unknown (bridge/commands.lua's DEFAULT_LIMITS).
local MIREK_MIN, MIREK_MAX = 153, 500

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

local function same_points(a, b)
	if not has_points(a) or not has_points(b) then
		return not has_points(a) and not has_points(b)
	end
	if #a ~= #b then
		return false
	end
	for i, p in ipairs(a) do
		if p.x ~= b[i].x or p.y ~= b[i].y then
			return false
		end
	end
	return true
end

-- An effect that runs (anything but none).
local function active_effect(name)
	return type(name) == "string" and name ~= hue_model.NO_EFFECT
end

local function same_effect(a, b)
	return (active_effect(a) and a or nil) == (active_effect(b) and b or nil)
end

-- Two states' colours are the same: the same mode and its values.
local function same_colour(a, b)
	if a.color_mode ~= b.color_mode then
		return false
	end
	if a.color_mode == "xy" then
		return a.x == b.x and a.y == b.y
	elseif a.color_mode == "ct" then
		return a.mirek == b.mirek
	end
	return true
end

-- Two states are the same word (the Last Action's "before" or "asked"):
-- both off, or both on at the same level, colour, gradient and effect.
local function same_word(a, b)
	if (a.on == true) ~= (b.on == true) then
		return false
	end
	if a.on ~= true then
		return true
	end
	return num.finite(a.brightness) == num.finite(b.brightness) and same_colour(a, b)
		and same_points(a.gradient, b.gradient) and same_effect(a.effect, b.effect)
end

-- One Control4 request's fields (the light queue's: on, brightness, x, y,
-- mirek, and a stop's level) over a word, in place, in the order
-- bridge/commands.lua merges them: the colour, then the brightness (0 is
-- off, above 0 on), then an explicit `on`. A relative dim's end is unknown
-- and changes nothing. True when it set a colour.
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
	return colour
end

-- A kept word (PB12-F: the fields overlay() left in a partial word) over a
-- word, in place. True when it carries a colour.
local function apply_kept(word, kept)
	if type(kept) ~= "table" then
		return false
	end
	if kept.on ~= nil then
		word.on = kept.on
	end
	if kept.brightness ~= nil then
		word.brightness = kept.brightness
	end
	if kept.color_mode == "xy" then
		word.x, word.y, word.color_mode = kept.x, kept.y, "xy"
	elseif kept.color_mode == "ct" then
		word.mirek, word.color_mode = kept.mirek, "ct"
	end
	return kept.color_mode ~= nil
end

-- A CLIP v2 light PUT body's fields in the light queue's terms (on,
-- brightness, x, y, mirek), for e:sent.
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
		pre = {},         -- light rid -> its capture (PRE_FIELDS, source, streamed, ...) while it is held
		answered = {},    -- light rid -> { fields, at }: a Control4 PUT answered, its echo not yet seen (PB1)
		changed = {},     -- light rid -> true: lamp_mode named it since the last settle()
		restores = {},    -- area id -> { area (a view), lamps, timer } waiting to go out
		stopped = {},     -- area id -> ctx.now() at the stop this module saw, until the stream returns (#586)
		capped = {},      -- area id -> true once the keep's cap timer fired (#586)
		pending = {},     -- area id -> ctx.now() of the first leaving lamp report while the area read active and kept (#586)
		held_areas = {},  -- area id -> true while this module holds the lamps of a kept area (#586)
		keep_timers = {}, -- area id -> the cap's timer (#586)
		named = {},       -- area id -> true once label_for named it during its last stream (PB3b without ctx.bound)
		fetching = {},    -- area id -> its restore while the put-back's GET is out (RESTORE_FETCH)
		gen = 0,          -- stop() counts up: a GET answered after it sends nothing
		taking = false,   -- the restore's GET is being handed to the lights module (no PB13 there)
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

-- PB12 (#602): true while After A Sync Ends is "Put the lights back", so a
-- Control4 command to a streaming lamp is sent (or, with KEEP_COMMANDS, kept
-- here) for the sync's end; false while it is "As Hue decides" (PB5: refused).
function entertainment:keeps()
	return self:after_sync() == entertainment.PUT_BACK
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

-- True when an active area or a waiting restore (other than `except_id`;
-- one whose GET is out included) still needs the lamp's capture.
function entertainment:covered(rid, except_id)
	if self:held_active(rid, except_id) then
		return true
	end
	for _, list in ipairs({ self.restores, self.fetching }) do
		for id, restore in pairs(list) do
			if id ~= except_id and contains(restore.lamps, rid) then
				return true
			end
		end
	end
	return false
end

-- PB12-F's scene refusal: true while the lamp is in a held period (it has a
-- capture, and it streams or an area still needs it).
function entertainment:held(rid)
	rid = hue_model.resource_id(rid)
	if rid == nil or self.pre[rid] == nil then
		return false
	end
	return self:is_streaming(rid) or self:covered(rid)
end

-- The capture of a lamp at the start of its held period (PB2): `before` (a
-- copy of its model before its streaming report) or its current model; nil
-- without either. A model that already streams is the view at first sight
-- (a reload in the middle of a sync, PB10), logged as such.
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
			self.pre[rid], self.answered[rid] = nil, nil
		end
	end
end

-- End every held period whose lamp does not stream and that no active area or
-- waiting restore needs (a stream on an area the bridge did not know, say),
-- so that it cannot stand in for a later stream's.
function entertainment:prune()
	for _, rid in ipairs(sorted_keys(self.pre)) do
		if not self:is_streaming(rid) and not self:covered(rid) then
			self.pre[rid], self.answered[rid] = nil, nil
		end
	end
end

-- Control4's words in flight (PB1) ----------------------------------------------------

-- The light queue's Control4 PUT for the lamp not yet answered: pending,
-- inflight (ctx.queued, pcall-wrapped; nil, nil without it).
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

-- An answered Control4 PUT for the lamp whose echo has not come, less than
-- PUT_SETTLE_S old, or nil (an older one is forgotten).
function entertainment:fresh_answer(rid)
	local rec = self.answered[rid]
	if rec and self.ctx.now() - rec.at < entertainment.PUT_SETTLE_S then
		return rec
	end
	self.answered[rid] = nil
	return nil
end

-- A Control4 PUT for a held lamp was answered (the driver's light queue): its
-- fields win over the view until its echo, or for PUT_SETTLE_S (PB1). True
-- when recorded; a lamp that is not held records nothing (the put-back's own
-- PUT, a lamp no sync holds).
function entertainment:sent(rid, body)
	rid = hue_model.resource_id(rid)
	if rid == nil or self.pre[rid] == nil then
		return false
	end
	local fields = fields_of_body(body)
	if next(fields) == nil then
		return false
	end
	self.answered[rid] = { fields = fields, at = self.ctx.now() }
	return true
end

-- True when a Control4 PUT for the lamp is in flight, or answered with its
-- echo still to come: PB13's late echo.
function entertainment:unechoed(rid)
	local _, inflight = self:queued(rid)
	return inflight ~= nil or self:fresh_answer(rid) ~= nil
end

-- PB12-F (KEEP_COMMANDS): a Control4 command (the light queue's fields: on,
-- brightness, x, y, mirek, a stop's level) the driver refused at a held lamp,
-- kept field by field for the put-back. True when kept.
function entertainment:keep_command(rid, fields)
	if not entertainment.KEEP_COMMANDS or not self:keeps() then
		return false
	end
	rid = hue_model.resource_id(rid)
	local cap = rid ~= nil and self.pre[rid] or nil
	if not cap or not self:is_streaming(rid) or type(fields) ~= "table" then
		return false
	end
	cap.kept = cap.kept or {}
	overlay(cap.kept, fields)
	self.ctx.log.debug("entertainment: a command to %s is kept for after the sync", rid:sub(1, 8))
	return true
end

-- Lamps ---------------------------------------------------------------------------

-- The lights module reports a change of a lamp's `streaming`. `before` is a
-- copy of its model from before the change, nil at first sight. A lamp that
-- starts streaming starts its held period (its capture: `before`, else its
-- current model, PB2) unless one runs already: a lamp that streams again
-- before its put-back went out keeps the capture from before the first
-- stream. A lamp that stops streaming while no active area or waiting
-- restore holds it ends its held period (its stream was on an area the bridge
-- does not know); one that an area still needs notes its normal report
-- (PB13): when, its view then (HUE_END_STATE), and whether a Control4 PUT
-- sent while it streamed still has its echo to come.
function entertainment:lamp_mode(rid, streaming, before)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return
	end
	if streaming == true then
		local cap = self.pre[rid] or self:capture(rid, before)
		if cap then
			cap.streamed = true
			cap.normal_at, cap.word, cap.echo_due, cap.reached = nil, nil, nil, nil
		end
	elseif not self:covered(rid) then
		self.pre[rid], self.answered[rid] = nil, nil
	else
		local cap = self.pre[rid]
		if cap then
			local model = self:model(rid)
			cap.normal_at = self.ctx.now()
			cap.word = model and snapshot(model) or nil
			cap.echo_due = self:unechoed(rid) or nil
			cap.reached = nil
		end
	end
	self.changed[rid] = true
end

-- An event changed the lamp's view (lights.lua, before the lamp's streaming
-- change of the same item): an answered Control4 PUT's echo is in, and after
-- the lamp's own normal report the change reached the lamp itself, so its
-- put-back is dropped (PB13): not for the late echo of a Control4 PUT sent
-- while it streamed, and with HUE_END_STATE not for the RESTORE_AFTER_S after
-- the report (Hue's own end state).
function entertainment:lamp_changed(rid, changed)
	rid = hue_model.resource_id(rid)
	if rid == nil or self.taking or not touches_view(changed) then
		return
	end
	self.answered[rid] = nil
	local cap = self.pre[rid]
	if not cap or cap.normal_at == nil or cap.reached or self:is_streaming(rid) then
		return
	end
	if cap.echo_due then
		cap.echo_due = nil
		self.ctx.log.debug("entertainment: %s: the echo of a command sent during the sync", rid:sub(1, 8))
		return
	end
	if entertainment.HUE_END_STATE and self.ctx.now() - cap.normal_at < entertainment.RESTORE_AFTER_S then
		self.ctx.log.debug("entertainment: %s: Hue's own end state after the sync, no word", rid:sub(1, 8))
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
	self.restores[area.id] = { area = view(area), lamps = lamps, timer = nil }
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
-- shapes of the community CLIP v2 models; AM26]. Every number passes
-- common/num.lua: brightness within 0..100, x and y within 0..1, mirek a
-- whole number within the lamp's range (`model`'s, else 153..500). nil for a
-- state without `on`.
function entertainment.state_body(state, model, extras)
	if type(state) ~= "table" then
		return nil
	end
	if state.on == false then
		return { on = { on = false } }
	end
	if state.on ~= true then
		return nil
	end
	local body = { on = { on = true } }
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
	return body
end

-- A lamp's last word (PB1) and its put-back body (PB3): the view (`view`,
-- the restore's GET, else the lights model; with HUE_END_STATE the view at
-- the lamp's normal report), under a command kept by PB12-F, an answered
-- Control4 PUT whose echo has not come (not over a fetched view), and the
-- light queue's PUT in flight and pending, in that order. A gradient's
-- points and an effect go with an on word while nothing was asked of its
-- colour during the sync, or when the gradient or the effect itself was
-- (N2). PB4: without a model, the capture, logged. Returns body, word; nil
-- with neither model nor capture.
function entertainment:last_word(rid, view_now)
	local cap = self.pre[rid]
	local model = view_now or self:model(rid)
	local base
	if model == nil then
		if cap == nil then
			return nil
		end
		self.ctx.log.info("entertainment: %s has no model at the put-back: its state from before the sync goes",
			rid:sub(1, 8))
		base = snapshot(cap)
	elseif entertainment.HUE_END_STATE and cap and cap.word then
		base = snapshot(cap.word)
	else
		base = snapshot(model)
	end
	local word = snapshot(base)
	local colour = cap ~= nil and apply_kept(word, cap.kept) or false
	if view_now == nil then
		local answer = self:fresh_answer(rid)
		colour = (answer ~= nil and overlay(word, answer.fields)) or colour
	end
	local pending, inflight = self:queued(rid)
	colour = overlay(word, inflight) or colour
	colour = overlay(word, pending) or colour
	local extras
	if word.on == true and not colour then
		local same = cap == nil or same_colour(cap, base)
		local gradient = has_points(base.gradient) and (same or not same_points(cap.gradient, base.gradient))
		local effect = active_effect(base.effect) and (same or not same_effect(cap.effect, base.effect))
		if gradient or effect then
			extras = { gradient = gradient and base.gradient or nil, gradient_mode = gradient and base.gradient_mode or nil,
				effect = effect and base.effect or nil }
		end
	end
	word.gradient = extras and extras.gradient or nil
	word.gradient_mode = extras and extras.gradient_mode or nil
	word.effect = extras and extras.effect or nil
	return entertainment.state_body(word, model or {}, extras), word
end

-- The lamp's put-back body now, and its last word (16.2): what the restore
-- would send if it ran now.
function entertainment:body(rid)
	rid = hue_model.resource_id(rid)
	if rid == nil then
		return nil
	end
	return self:last_word(rid)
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

-- RESTORE_FETCH (PB1, N1): one GET of the light collection; done(views), the
-- normalised lights of `lamps` by rid, or done(nil) when the GET failed (the
-- put-back then sends what the lights module knows). The lamps' items go to
-- the lights module as an update, so their devices show the view (PB6b),
-- with no PB13 on that hand-over.
function entertainment:fetch_view(lamps, done)
	local want = {}
	for _, rid in ipairs(lamps) do
		want[rid] = true
	end
	self.ctx.http({ path = entertainment.LIGHT_PATH, method = "GET" }, function(r)
		self:protect("put-back GET", function()
			local items = type(r) == "table" and r.ok and type(r.json) == "table" and r.json.data or nil
			if type(items) ~= "table" then
				local why = type(r) == "table" and not r.ok and util.echo(r.err, util.LOG_MAX) or "malformed response"
				self.ctx.log.warn("entertainment: GET %s before the put-back: %s; the lamps get what the bridge "
					.. "last reported", entertainment.LIGHT_PATH, why)
				return done(nil)
			end
			local views, mine = {}, {}
			for _, item in ipairs(items) do
				local light = type(item) == "table" and want[item.id] and hue_model.light(item) or nil
				if light then
					views[light.rid] = light
					mine[#mine + 1] = item
				end
			end
			local lights = #mine > 0 and self:lights_module() or nil
			if lights and type(lights.on_container) == "function" then
				self.taking = true
				self:protect("lights view", lights.on_container, lights, { type = "update", data = mine })
				self.taking = false
			end
			done(views)
		end)
	end)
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
	if not entertainment.RESTORE_FETCH then
		return self:put_lamps_back(id, area, restore.lamps)
	end
	local gen = self.gen
	self.fetching[id] = restore
	self:fetch_view(restore.lamps, function(views)
		if self.fetching[id] == restore then
			self.fetching[id] = nil
		end
		if gen == self.gen then
			self:protect("restore", self.put_lamps_back, self, id, area, restore.lamps, views)
		end
	end)
end

-- PB3: every lamp of the area that streamed in its held period, does not
-- stream now and is held by no other active or kept area gets one PUT of its
-- last word, unless a change reached it after its stream (PB13); the held
-- period of every such lamp ends, sent or not. A lamp that streams again (in
-- another area) stays held for later.
function entertainment:put_lamps_back(id, area, lamps, views)
	local count, how = 0, {}
	for _, rid in ipairs(lamps) do
		local fetched = views and views[rid] or nil
		if not (self:held_active(rid, id) or self:is_streaming(rid) or (fetched and fetched.streaming == true)
			or self:kept_elsewhere(rid, id)) then
			local cap = self.pre[rid]
			if cap and cap.streamed and cap.reached then
				self.ctx.log.debug("entertainment: %s is not put back: a change reached it after the sync", rid:sub(1, 8))
			elseif cap and cap.streamed then
				local body, word = self:last_word(rid, fetched)
				if body and self:send_back(rid, body) then
					count = count + 1
					how[same_word(cap, word) and "before" or "asked"] = true
					self.ctx.log.debug("entertainment: %s put back after the sync of %s", rid:sub(1, 8), area.name)
				end
			end
			self.pre[rid], self.answered[rid] = nil, nil
		end
	end
	if count > 0 then
		local kind = (how.asked and how.before) and "mixed" or (how.asked and "asked" or "before")
		self.ctx.log.info("entertainment: %s", entertainment.restored_text(area, count, kind))
		self:protect("on_restored", self.ctx.on_restored, area, count, kind)
	end
end

function entertainment:stop()
	self.gen = self.gen + 1
	self.fetching = {}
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

-- Last Action texts (stage 1 §4.4; the put-back's `how`, #602: AC57, AC79).
entertainment.RESTORED_HOW = {
	before = "their state from before the sync",
	asked = "what was asked during the sync",
	mixed = "what was asked during the sync, or their state from before it",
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
