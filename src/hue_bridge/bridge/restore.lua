-- The planner of a room session's return (2.0, #613): what each lamp of a
-- sync box's entertainment area gets when the room powers off or a Control4
-- click stops the sync. The contract is docs/syncbox-restore-design.md: the
-- decision tree of 2.2, the recall of 2.4, the person's word of 2.5, the
-- default of 2.6, the Advanced Lighting scene of 2.7 and the fades of 2.8; the
-- interface is its 5.1.
--
-- Pure: no C4 call, no timer, no I/O and no clock (input.now is only echoed as
-- plan.at); deterministic (lamps in rid order, scenes by their activation
-- order, then the wider scope, then rid). It decides; bridge/entertainment.lua
-- executes. It requires nothing from bridge.entertainment, which requires this
-- module (Lua 5.1's require fails on a loop): the body shapes are injected,
-- input.state_body (entertainment.state_body) and each lamp's body_of
-- (entertainment:put_back_body for that lamp). It never talks to the Advanced
-- Lighting agent: the caller checks the captured scene against the agent (2.7
-- "The return", step 1) and passes its answer in.
--
-- Interface:
--   local plan = restore.plan(input)
--   restore.warm_state(model, level)   the light state of 2.6's warm white for a
--                                      lamp's caps (on, brightness, and a mirek
--                                      or an xy); the planner hands it to
--                                      input.state_body
--
-- input (every field optional except lamps; a missing function or table reads
-- as unknown, never as an error; a function that raises reads as the answer
-- that sends the least: a word, blocked, no verdict, no body):
--   area = { id, name }
--   now                        os.time number, echoed as plan.at
--   after                      "Put the lights back" (default) | "Put each lamp back only"
--   fade_ms                    PUT_BACK_FADE_MS: up and away when settings is nil (default 3000)
--   settings = { up_ms, away_ms, warm_level } | nil
--                              nil: no warm white and one fade; warm_level 0 (or missing): never
--   state_body(state, model, extras, duration_ms) -> body      entertainment.state_body
--   lamps = { {                streamed in the session, not held elsewhere
--     rid,
--     cap = { on, ... }        the state as of the trigger; `on` nil: no capture state (PB4)
--     body_of(duration_ms) -> body, word, kind, scene_rid | nil
--                              its own put-back: the capture with the late notes merged, the
--                              given fade; kind "before" | "late"; scene_rid when its latest
--                              late note is a Hue scene (PB11)
--     model = { has_color, has_cct, mirek_min, mirek_max, min_dim, online } | nil,
--     room                     its Hue room rid
--     scene                    the Hue scene fact of 2.3 { scene, smart, name, action,
--                              group_rid, group_type, level_now, level_design, targets, seq }
--     light                    the capture's sensor reading { bright, source, sensor } | nil
--     notes                    the late notes (read through body_of, not here)
--     reached, busy            a Hue-side word reached it since `since` (PB13); a light-queue
--                              PUT is pending or in flight
--   }, ... }
--   scenes = { [scene rid] = S | false }     false or missing: the scene is gone
--     S = { exists = true, smart, name, group_rid, group_type, group_name,
--           scope = { set = { [rid] = true }, n, complete, all }, targets, targets_cut,
--           level_design }
--   als = { fact, ok, why, scope } | nil      fact: 2.7's { id, name, members, cover =
--                              { [lamp rid] = true }, hue_scenes = { rid, ... }, at, others? };
--                              ok: the caller's check of 2.7 step 1; why: its text when not ok;
--                              scope: every lamp the scene's Hue members reach
--   als_enabled                als.ENABLED (nil: false)
--   exact_on                   restore.EXACT_ON (nil: restore.EXACT_ON)
--   sync_scope = { [lamp rid] = true }   the area's lamps and the lamps of their Hue rooms
--                              (the area's lamps are always in it)
--   blocked(set) -> bool       a lamp of `set` is held or streamed by another area
--   said(set) -> bool          2.5: a word for a lamp of `set` since `since`
--   bright(room_rid, pre) -> { bright, source, sensor } | nil
--                              the verdict of 2.6 for the room; pre: the capture's `light` of
--                              the first lamp of that room (rid order) that has one
--
-- plan:
--   recalls = { {              Hue scenes, oldest first; the caller chains overlapping ones
--     scene, kind = "scene" | "smart", action = "static" | "dynamic_palette" | "activate",
--     duration_ms | nil, brightness | nil, name, group_rid, group_type,
--     group_name | nil         the room's or zone's name (S.group_name), for 2.9's "for <room>"
--     lamps = { rid, ... }     the area's lamps it covers (an unreachable one included)
--     scope = { [rid] = true } the scene's scope (for the caller's own-echo window and words)
--     scope_n                  how many lamps the scope holds (the recall reaches them all)
--     seq                      the activation order it was sorted by, nil when unknown
--     chain_after = <index> | nil   the latest earlier recall whose scope overlaps this one's
--     repeat_after_s | nil     the ladder's `repeat` rung
--     after_puts = { { rid, body }, ... } | nil   the ladder's last rung
--     fallback = { { rid, body }, ... }           sent when it answers "failed" or cannot start
--   }, ... }
--   activations = { { id, name, lamps, fallback, fact, scope } }   at most one, after the recalls
--   late_scenes = { { scene, lamps, fallback }, ... }              PB11's recall again
--   puts = { { rid, body, kind = "before" | "late" | "warm" | "off",
--              why = nil | "bright" | "word" | "scene" | "warm_off" | "lamps_only" }, ... }
--   skipped = { { rid, scene = bool, code, why, als?, name?, lamps? }, ... }
--              a lamp (scene false): code "word" (reached, busy), "unreachable", "no_state",
--              "no_body"; a scene (scene true; rid is the Advanced Lighting scene's id when
--              als): code "gone", "whole_home", "group", "reach", "blocked", "word", "agent"
--   report = { recalled = { { name, kind, group_rid, group_name, lamps = n, scope_n, level }, ... },
--              activated = { name, lamps = n, others } | nil, before = n, late = n,
--              off = { n, bright, word, scene, warm_off, source },
--              warm = { n, level, source }, notes = { <2.9 piece>, ... } }
--   log = { <line>, ... }      one line per decision, for the caller's log (no coordinate and
--                              no time of day, ever: only the verdict's source)
--   at                         input.now
--
-- The rules (each one a spec in tests/spec/restore_spec.lua):
--   0. A lamp with `reached` or `busy` is a word for every scope that holds it
--      and gets nothing itself (2.2 step 0, PB13).
--   1. A lamp whose latest late note is a Hue scene goes to late_scenes, its
--      own put-back as the fallback, and takes no part in what follows (PB11).
--      A lamp with late field notes (body_of's kind "late") that no scene
--      covers gets its own put-back, the notes merged over its capture (R8,
--      RC33: "the streamed lamp's late note merges as PB11 says"), not rule 3;
--      its note is still a word for every scope that holds it (said).
--   Under "Put each lamp back only" every other lamp gets its own put-back
--   (DD10): no recall, no activation, no warm white, no verdict.
--   2. Coverage, per lamp one source (DD27): the Advanced Lighting scene that
--      covers it, else its Hue scene, else none.
--      - The Advanced Lighting fact counts only while als_enabled (else it is
--        ignored and the lamps go on as if there were none, 2.7's Hue-state
--        path). Its lamps are those of `cover` and those whose Hue scene is one
--        of its hue_scenes (the activation recalls that scene through its Hue
--        Scene device, so it is never recalled by itself, DD27). It is
--        activated when als.ok, its scope (with `cover`) lies in the sync's
--        scope (DD5), nothing of it is blocked and nothing said a word in it.
--      - A Hue scene is recalled when it exists, is a room's or a zone's, its
--        scope is complete, every lamp of its scope is in the sync's scope
--        (DD5), nothing of its scope is blocked and nothing said a word in it;
--        for each of its lamps, the group must still hold the lamp and its
--        target list, when known (a cut list is unknown), must name it.
--   3. A refused scene. Refused by a word: its lamps take rule 3 below, where
--      the word gives a bare off (2.2 step 3, 2.6 row 1, DD3: a word cancels
--      the return and the default; RC33, RC84). Refused for any other reason
--      (gone, whole-home, not a known room or zone, beyond the sync's rooms,
--      blocked, the agent's check failed), or a lamp the scene no longer holds:
--      the lamps get their own put-back, the fallback (2.4, 2.7 "The return"
--      step 5; RC9, RC10, RC22, RC24, RC29, RC114, RC116, RC117).
--   4. Rule 3 (2.2, 2.6), for every lamp with a capture state that nothing
--      covers, captured on or off (DD22), its own late field notes aside
--      (rule 1), in order: a word in the sync's
--      scope, a bare off; a scene recalled in this plan whose scope holds the
--      lamp, or a room scene of the lamp's room, a bare off; the room bright, a
--      bare off; Warm White Level 0 (or no settings), a bare off; the room dim
--      or dark, warm white; no verdict, a bare off (never a lamp turned on on a
--      guess). With exact_on a lamp captured on gets its own put-back instead
--      (OQ15). A bare off is { on = false } through state_body with the away
--      fade; the warm white is restore.warm_state through state_body with the
--      come-up fade.
--   5. Fades by end state (2.8): a body that ends off gets away_ms, any other
--      up_ms (body_of is asked again with away_ms when its body ends off); a
--      recall carries up_ms, a time-based activate none.
--   6. The level (2.4): level_now against the scene's level_design (the
--      catalogue's now, else the fact's): within LEVEL_TOL, as designed; further
--      apart, `brightness` = level_now rounded within 1..100; never for a
--      time-based scene.
--   7. A lamp whose model says online == false gets no PUT, no fallback and no
--      after_puts (RC28); a recall or an activation that covers it still goes.
--   8. `bright` is asked at most once per room, and only for a lamp that
--      reaches the verdict.
-- No input names a sync length or a sync mode (A4, DD9): there is none to read.
--
-- Control4's lighting guidelines (docs/c4-lighting-guidelines.md; the contract's
-- section 4): one body per lamp carries on, level, colour and the fade (D9);
-- an off lamp gets a bare off, never a colour (BP "Setting Color while the
-- Light is Off"); the warm white is built from the lamp's caps and clamped to
-- its mirek range (L27, L28), never below its min_dim (D5); a Hue scene is
-- recalled only inside the sync's rooms and never for the whole home (L58,
-- DD5). The departures (the override of the lamps that did not stream, the
-- warm white turn-on, no CHANGING, the fade times that are not the lamps' own
-- rates, the Advanced Lighting route) are the contract's section 4.

local num = require("common.num")

local restore = {}

-- The values of the bridge's After A Sync Ends that reach the planner (5.0):
-- the default, and DD10's third value. bridge/entertainment.lua owns the
-- property's list and may take the strings from here (it requires this
-- module); the stored texts never change (R7).
restore.PUT_BACK = "Put the lights back"
restore.LAMPS_ONLY = "Put each lamp back only"

-- OQ15, DD22: true gives a lamp captured on that nothing covers its exact
-- state (rule 4) instead of rule 3's default.
restore.EXACT_ON = false

-- 2.4: the points by which the lamps' mean level as of the capture may differ
-- from the scene's own before the recall carries dimming.brightness.
restore.LEVEL_TOL = 5

-- 2.4: the ladder's rungs ("recall" always; "repeat"; "after_puts"), and the
-- delay of the repeat after the first recall answers.
restore.LADDER = { "recall" }
restore.REPEAT_AFTER_S = 2

-- 2.6: the warm white, 2700 K (the house's Default On colour), as a mirek for a
-- lamp with colour temperature and as the CIE 1931 xy of 2700 K for a
-- colour-only lamp [assumed: the usual Planckian values; the spec checks them
-- against the Kim cubic approximation].
restore.WARM_KELVIN = 2700
restore.WARM_XY = { x = 0.4599, y = 0.4106 }

-- The fade when input.fade_ms is missing: entertainment.PUT_BACK_FADE_MS's
-- value (which this module cannot require).
restore.FADE_MS = 3000

-- Scene names in report.notes and the log are cut to this many bytes.
restore.NAME_MAX = 40

-- The texts of 2.9 (skipped[].why and the report's notes).
restore.WHY = {
	word = "a command came as the room went off",
	blocked = "another sync holds a lamp of it",
	reach = "it reaches beyond the sync's rooms",
	reach_unknown = "its reach is not known",
	gone = "the scene is gone",
	whole_home = "a whole-home scene",
	group = "its room or zone is not known",
	agent = "the agent did not answer",
	reached = "a change reached it since the trigger",
	busy = "a command to it is on its way",
	unreachable = "it was unreachable",
	no_state = "it has no state from before the sync",
	no_body = "no body could be built for it",
}

-- Hue's longest dynamics.duration, in ms (#430 D20).
local DURATION_MAX_MS = 6000000

-- The verdict cache's key for a lamp with no Hue room.
local NO_ROOM = {}

local function short(rid)
	return tostring(rid):sub(1, 8)
end

local function lamps_text(n)
	return n == 1 and "1 lamp" or string.format("%d lamps", n)
end

-- A name or a text from outside (Hue, the agent, the caller) for a log line
-- or a Last Action piece: control characters blanked, at most `max` bytes (a
-- multibyte character cut in half dropped), "..." when cut; nil when empty or
-- not a string.
local function clean(text, max)
	if type(text) ~= "string" then
		return nil
	end
	text = (text:gsub("%c", " "))
	max = max or restore.NAME_MAX
	if #text > max then
		text = (text:sub(1, max - 3):gsub("[\192-\255][\128-\191]*$", "")) .. "..."
	end
	if text:match("^%s*$") then
		return nil
	end
	return text
end

local function as_set(list)
	local set = {}
	for _, v in ipairs(type(list) == "table" and list or {}) do
		set[v] = true
	end
	return set
end

local function copy_set(set)
	local out = {}
	for k, v in pairs(type(set) == "table" and set or {}) do
		if v then
			out[k] = true
		end
	end
	return out
end

local function size(set)
	local n = 0
	for _, v in pairs(set) do
		if v then
			n = n + 1
		end
	end
	return n
end

-- Every lamp of `set` is in `outer`.
local function within(set, outer)
	for k, v in pairs(set) do
		if v and not outer[k] then
			return false
		end
	end
	return true
end

local function overlap(a, b)
	for k, v in pairs(a) do
		if v and b[k] then
			return true
		end
	end
	return false
end

-- A fade in whole ms within 1..DURATION_MAX_MS, else `default`.
local function fade(v, default)
	v = num.int(v)
	if v == nil or v < 1 then
		return default
	end
	return math.min(v, DURATION_MAX_MS)
end

-- Whether a put-back ends off: the state body_of sent, else the body's shape.
local function ends_off(body, word)
	if type(word) == "table" and word.on ~= nil then
		return word.on == false
	end
	return type(body) == "table" and type(body.on) == "table" and body.on.on == false
end

local function note(st, fmt, ...)
	st.plan.log[#st.plan.log + 1] = "restore: " .. st.area .. ": " .. string.format(fmt, ...)
end

-- An injected function in a protected call: "missing", "raised" (logged) or
-- "ok" and its first four results.
local function try(st, what, fn, ...)
	if type(fn) ~= "function" then
		return "missing"
	end
	local res = { pcall(fn, ...) }
	if not res[1] then
		note(st, "%s raised: %s", what, clean(tostring(res[2]), 120) or "?")
		return "raised"
	end
	return "ok", res[2], res[3], res[4], res[5]
end

-- 2.5: a word for a lamp of `set`: a lamp of the area with `reached` or `busy`
-- in it (rule 0), or the caller's `said`. A `said` that raises is a word.
local function said(st, set)
	for rid in pairs(st.words) do
		if set[rid] then
			return true
		end
	end
	local how, answer = try(st, "said", st.input.said, set)
	return how == "raised" or (how == "ok" and answer == true)
end

-- PB8, RC29: a lamp of `set` held or streamed by another area. A `blocked`
-- that raises blocks.
local function blocked(st, set)
	local how, answer = try(st, "blocked", st.input.blocked, set)
	return how == "raised" or (how == "ok" and answer == true)
end

-- 2.6: the verdict for a room, asked once per room (cached, a failure too).
local function verdict(st, room)
	local key = type(room) == "string" and room or NO_ROOM
	local cached = st.verdicts[key]
	if cached ~= nil then
		return cached or nil
	end
	local how, answer = try(st, "bright", st.input.bright, key ~= NO_ROOM and key or nil, st.pre[key])
	local v = false
	if how == "ok" and type(answer) == "table" and type(answer.bright) == "boolean" then
		v = { bright = answer.bright, source = clean(answer.source, 24), sensor = answer.sensor == true }
	end
	st.verdicts[key] = v
	return v or nil
end

-- The warm white of 2.6 for a lamp's caps: on, `level` (0..100) never below
-- the lamp's min_dim; the mirek of WARM_KELVIN within the lamp's range for a
-- lamp with colour temperature, WARM_XY for a colour-only lamp, no colour for
-- a white-only one or a lamp whose caps are unknown. A gradient strip gets the
-- flat colour: the planner passes no extras, so no points (RM11).
function restore.warm_state(model, level)
	model = type(model) == "table" and model or {}
	local floor = num.clamp(model.min_dim, 0, 100) or 0
	local state = { on = true, brightness = math.min(100, math.max(num.clamp(level, 0, 100) or 0, floor)) }
	if model.has_cct == true then
		local mirek = 1000000 / restore.WARM_KELVIN
		local lo, hi = num.finite(model.mirek_min), num.finite(model.mirek_max)
		if lo and mirek < lo then
			mirek = lo
		end
		if hi and hi >= (lo or hi) and mirek > hi then
			mirek = hi
		end
		state.color_mode, state.mirek = "ct", num.int(mirek)
	elseif model.has_color == true then
		state.color_mode, state.x, state.y = "xy", restore.WARM_XY.x, restore.WARM_XY.y
	end
	return state
end

-- Plan building ------------------------------------------------------------------------

local function skip_lamp(st, rec, code, why)
	st.plan.skipped[#st.plan.skipped + 1] = { rid = rec.rid, scene = false, code = code, why = why }
	if code == "unreachable" then
		st.unreachable = st.unreachable + 1
	end
	note(st, "%s gets nothing: %s", short(rec.rid), why)
end

local function put(st, rec, body, kind, why)
	st.plan.puts[#st.plan.puts + 1] = { rid = rec.rid, body = body, kind = kind, why = why }
end

-- Rule 4: the lamp's own put-back (body_of's, the fade by end state).
local function put_own(st, rec, why)
	if not rec.body then
		return skip_lamp(st, rec, "no_body", restore.WHY.no_body)
	end
	put(st, rec, rec.body, rec.kind, why)
	note(st, "%s gets its own state (%s)%s", short(rec.rid), rec.kind, why and (": " .. why) or "")
end

local function put_off(st, rec, why, source)
	local how, body = try(st, "state_body", st.input.state_body, { on = false }, rec.lamp.model, nil, st.away)
	if how ~= "ok" or type(body) ~= "table" then
		return skip_lamp(st, rec, "no_body", restore.WHY.no_body)
	end
	put(st, rec, body, "off", why)
	local off = st.off
	off.n = off.n + 1
	if why then
		off[why] = (off[why] or 0) + 1
	end
	if why == "bright" and off.source == nil then
		off.source = source
	end
	note(st, "%s off%s%s", short(rec.rid), why and (": " .. why) or "", source and (" (" .. source .. ")") or "")
end

local function put_warm(st, rec, source)
	local model = rec.lamp.model
	local how, body = try(st, "state_body", st.input.state_body, restore.warm_state(model, st.warm_level), model,
		nil, st.up)
	if how ~= "ok" or type(body) ~= "table" then
		return skip_lamp(st, rec, "no_body", restore.WHY.no_body)
	end
	put(st, rec, body, "warm", nil)
	st.warm.n = st.warm.n + 1
	if st.warm.source == nil then
		st.warm.source = source
	end
	note(st, "%s warm white %d %%: the room is dim%s", short(rec.rid), st.warm_level,
		source and (" (" .. source .. ")") or "")
end

-- The lamps' own put-backs as { rid, body } pairs, for a fallback or the
-- ladder's after_puts: never for an unreachable lamp or one with no body.
local function own_list(recs)
	local out = {}
	for _, rec in ipairs(recs) do
		if rec.body and not rec.offline then
			out[#out + 1] = { rid = rec.rid, body = rec.body }
		end
	end
	return out
end

-- body_of with the come-up fade, and again with the away fade when the body
-- ends off; the latest late note's scene.
local function own_body(st, rec)
	local body_of = rec.lamp.body_of
	local how, body, word, kind, scene = try(st, "body_of", body_of, st.up)
	if how ~= "ok" then
		return
	end
	if ends_off(body, word) and st.away ~= st.up then
		local again, body2, _, kind2 = try(st, "body_of", body_of, st.away)
		if again == "ok" and type(body2) == "table" then
			body, kind = body2, kind2
		end
	end
	rec.body = type(body) == "table" and body or nil
	rec.kind = kind == "late" and "late" or "before"
	rec.late_scene = type(scene) == "string" and scene ~= "" and scene or nil
end

local function add_late(st, rec)
	local sid = rec.late_scene
	local entry = st.late_by[sid]
	if not entry then
		entry = { scene = sid, lamps = {}, fallback = {} }
		st.late_by[sid] = entry
		st.plan.late_scenes[#st.plan.late_scenes + 1] = entry
	end
	entry.lamps[#entry.lamps + 1] = rec.rid
	if rec.body and not rec.offline then
		entry.fallback[#entry.fallback + 1] = { rid = rec.rid, body = rec.body }
	end
	note(st, "%s: scene %s recalled again, the command given as the sync ended", short(rec.rid), short(sid))
end

-- Rules 0 and 1, and each lamp's own put-back.
local function prepare(st)
	for _, lamp in ipairs(st.lamps) do
		local rec = { lamp = lamp, rid = lamp.rid }
		rec.offline = type(lamp.model) == "table" and lamp.model.online == false
		if type(lamp.cap) == "table" and type(lamp.cap.on) == "boolean" then
			rec.cap_on = lamp.cap.on
		end
		st.recs[#st.recs + 1] = rec
		if lamp.reached or lamp.busy then
			st.words[rec.rid] = true
			rec.fate = "skip"
			skip_lamp(st, rec, "word", lamp.reached and restore.WHY.reached or restore.WHY.busy)
		else
			own_body(st, rec)
			if rec.late_scene then
				rec.fate = "late"
				add_late(st, rec)
			end
		end
	end
end

local function skip_scene(st, rid, als, name, code, why, n)
	st.plan.skipped[#st.plan.skipped + 1] = { rid = rid, scene = true, als = als or nil, name = name, code = code,
		why = why, lamps = n }
end

-- A refused scene's lamps: rule 3 after a word, else the fallback (rule 3 of
-- the header). Returns how many get a fallback put.
local function refuse(recs, code)
	local back = 0
	for _, rec in ipairs(recs) do
		if code == "word" then
			rec.fate = "word"
		else
			rec.fate = "fallback"
			if rec.body and rec.cap_on ~= nil and not rec.offline then
				back = back + 1
			end
		end
	end
	return back
end

local function als_refusal(st, als, reach)
	local why = restore.WHY
	if als.ok ~= true then
		return "agent", clean(als.why, 60) or why.agent
	elseif type(als.scope) ~= "table" then
		return "reach", why.reach_unknown
	elseif not within(reach, st.sync) then
		return "reach", why.reach
	elseif blocked(st, reach) then
		return "blocked", why.blocked
	elseif said(st, reach) then
		return "word", why.word
	end
	return nil
end

-- 2.7 "The return" and DD27: the Advanced Lighting fact claims its lamps first.
local function decide_als(st)
	local als = st.input.als
	local fact = type(als) == "table" and type(als.fact) == "table" and als.fact or nil
	if not fact then
		return
	end
	local id = num.int(fact.id)
	local name = clean(fact.name) or tostring(id or "?")
	if not st.als_enabled then
		return note(st, "Advanced Lighting scene %s ignored: Advanced Lighting is switched off", name)
	elseif id == nil then
		return note(st, "Advanced Lighting scene %s ignored: it has no id", name)
	end
	local cover = type(fact.cover) == "table" and fact.cover or {}
	local hue_scenes = as_set(fact.hue_scenes)
	local recs, reach = {}, copy_set(als.scope)
	for _, rec in ipairs(st.recs) do
		local f = rec.lamp.scene
		if rec.fate == nil and (cover[rec.rid] or (type(f) == "table" and f.scene ~= nil and hue_scenes[f.scene])) then
			recs[#recs + 1] = rec
			reach[rec.rid] = true
		end
	end
	if #recs == 0 then
		return note(st, "Advanced Lighting scene %s covers no lamp to put back", name)
	end
	local code, why = als_refusal(st, als, reach)
	if code then
		local back = refuse(recs, code)
		skip_scene(st, id, true, name, code, why, #recs)
		local text = string.format("Advanced Lighting scene %s not activated: %s", name, why)
		if back > 0 then
			text = text .. "; " .. lamps_text(back) .. " put back"
		end
		st.notes[#st.notes + 1] = text
		return note(st, "%s", text)
	end
	local entry = { id = id, name = name, lamps = {}, fallback = own_list(recs), fact = fact, scope = reach }
	for _, rec in ipairs(recs) do
		rec.fate = "als"
		entry.lamps[#entry.lamps + 1] = rec.rid
	end
	st.plan.activations[1] = entry
	st.activated = { name = name, lamps = #entry.lamps, others = num.int(fact.others) }
	note(st, "Advanced Lighting scene %s activated after the recalls for %s", name, lamps_text(#entry.lamps))
end

-- 2.4's eligibility of a Hue scene as a whole: code, why when refused.
local function scene_refusal(st, S)
	local why = restore.WHY
	if type(S) ~= "table" or S.exists ~= true then
		return "gone", why.gone
	end
	local scope = type(S.scope) == "table" and S.scope or nil
	if (scope and scope.all == true) or S.group_type == "bridge_home" then
		return "whole_home", why.whole_home
	elseif (S.group_type ~= "room" and S.group_type ~= "zone") or scope == nil or scope.complete ~= true
		or type(scope.set) ~= "table" then
		return "group", why.group
	elseif not within(scope.set, st.sync) then
		return "reach", why.reach
	elseif blocked(st, scope.set) then
		return "blocked", why.blocked
	elseif said(st, scope.set) then
		return "word", why.word
	end
	return nil
end

-- 2.4 "The level": nil (as designed) or the brightness of the recall.
local function recall_level(fact, S)
	local now = num.finite(fact.level_now)
	local design = num.finite(S.level_design)
	if design == nil then
		design = num.finite(fact.level_design)
	end
	if now == nil or design == nil or math.abs(now - design) <= restore.LEVEL_TOL then
		return nil
	end
	return num.int(num.clamp(now, 1, 100))
end

local function make_recall(st, sid, S, name, covered)
	local fact = covered[1].lamp.scene
	local smart = S.smart
	if type(smart) ~= "boolean" then
		smart = fact.smart == true
	end
	local entry = { scene = sid, kind = smart and "smart" or "scene", name = name, group_rid = S.group_rid,
		group_type = S.group_type, group_name = clean(S.group_name), lamps = {}, scope = copy_set(S.scope.set),
		scope_n = size(S.scope.set), seq = num.finite(fact.seq), fallback = own_list(covered) }
	if smart then
		entry.action = "activate"
	else
		entry.action = fact.action == "dynamic_palette" and "dynamic_palette" or "static"
		entry.duration_ms = st.up
		entry.brightness = recall_level(fact, S)
	end
	local rungs = as_set(restore.LADDER)
	if rungs["repeat"] then
		entry.repeat_after_s = restore.REPEAT_AFTER_S
	end
	if rungs.after_puts then
		entry.after_puts = own_list(covered)
	end
	for _, rec in ipairs(covered) do
		rec.fate = "hue"
		entry.lamps[#entry.lamps + 1] = rec.rid
	end
	return entry
end

local function judge_scene(st, sid, recs)
	local S = st.scenes[sid]
	local fact = recs[1].lamp.scene
	local name = clean(type(S) == "table" and S.name or nil) or clean(fact.name) or short(sid)
	local code, why = scene_refusal(st, S)
	if code then
		refuse(recs, code)
		skip_scene(st, sid, false, name, code, why, #recs)
		local text = string.format("scene %s not recalled: %s", name, why)
		st.notes[#st.notes + 1] = text
		return note(st, "%s", text)
	end
	local targets
	if type(S.targets) == "table" and #S.targets > 0 and S.targets_cut ~= true then
		targets = as_set(S.targets)
	end
	local covered = {}
	for _, rec in ipairs(recs) do
		if S.scope.set[rec.rid] and (targets == nil or targets[rec.rid]) then
			covered[#covered + 1] = rec
		else
			rec.fate = "fallback"
			note(st, "%s gets its own state: scene %s no longer holds it", short(rec.rid), name)
		end
	end
	if #covered > 0 then
		local entry = make_recall(st, sid, S, name, covered)
		st.plan.recalls[#st.plan.recalls + 1] = entry
		note(st, "scene %s recalled (%s%s) for %s", name, entry.action,
			entry.brightness and string.format(" at %d %%", entry.brightness) or "", lamps_text(#covered))
	end
end

-- 2.4: oldest first (an unknown order counts as the oldest, 2.3), the wider
-- scope first when the order is unknown or equal, then rid; a recall waits
-- for the latest earlier one whose scope overlaps its own.
local function order_recalls(st)
	local recalls, width = st.plan.recalls, {}
	for _, r in ipairs(recalls) do
		width[r] = size(r.scope)
	end
	table.sort(recalls, function(a, b)
		if (a.seq == nil) ~= (b.seq == nil) then
			return a.seq == nil
		elseif a.seq ~= nil and a.seq ~= b.seq then
			return a.seq < b.seq
		elseif width[a] ~= width[b] then
			return width[a] > width[b]
		end
		return a.scene < b.scene
	end)
	for i = 2, #recalls do
		for j = i - 1, 1, -1 do
			if overlap(recalls[i].scope, recalls[j].scope) then
				recalls[i].chain_after = j
				break
			end
		end
	end
end

local function decide_scenes(st)
	local by, order = {}, {}
	for _, rec in ipairs(st.recs) do
		local f = rec.lamp.scene
		if rec.fate == nil and type(f) == "table" and type(f.scene) == "string" and f.scene ~= "" then
			if not by[f.scene] then
				by[f.scene] = {}
				order[#order + 1] = f.scene
			end
			table.insert(by[f.scene], rec)
		end
	end
	table.sort(order)
	for _, sid in ipairs(order) do
		judge_scene(st, sid, by[sid])
	end
	order_recalls(st)
end

-- Rule 3's second row: a scene recalled in this plan lights the lamp's room.
local function scene_returned(st, rec)
	local room = rec.lamp.room
	for _, r in ipairs(st.plan.recalls) do
		if r.scope[rec.rid] or (r.group_type == "room" and room ~= nil and r.group_rid == room) then
			return true
		end
	end
	return false
end

-- Rule 3 (2.2, 2.6): off or warm white, in the table's order.
local function default(st, rec, by_word)
	if st.word_sync == nil then
		st.word_sync = said(st, st.sync)
	end
	if by_word or st.word_sync then
		return put_off(st, rec, "word")
	elseif scene_returned(st, rec) then
		return put_off(st, rec, "scene")
	end
	local v = verdict(st, rec.lamp.room)
	if v and v.bright then
		return put_off(st, rec, "bright", v.source)
	elseif st.warm_level <= 0 then
		return put_off(st, rec, "warm_off")
	elseif v then
		return put_warm(st, rec, v.source)
	end
	return put_off(st, rec, nil)
end

-- Every lamp nothing covers: rule 3, rule 4 or the fallback. A lamp whose own
-- late command was noted (R8, RC33: refused while it streamed) gets its own
-- put-back with that command merged, before rule 3: the last word wins for
-- that lamp, while the word still cancels the scenes and the warm white of the
-- lamps around it.
local function finish_lamps(st)
	for _, rec in ipairs(st.recs) do
		local fate = rec.fate
		if fate == nil or fate == "word" or fate == "fallback" then
			if rec.cap_on == nil then
				skip_lamp(st, rec, "no_state", restore.WHY.no_state)
			elseif rec.offline then
				skip_lamp(st, rec, "unreachable", restore.WHY.unreachable)
			elseif st.lamps_only then
				put_own(st, rec, "lamps_only")
			elseif fate == "fallback" or rec.kind == "late" or (st.exact_on and rec.cap_on == true) then
				put_own(st, rec, nil)
			else
				default(st, rec, fate == "word")
			end
		end
	end
end

local function make_report(st)
	local plan = st.plan
	local report = { recalled = {}, activated = st.activated, before = 0, late = 0, off = st.off, warm = st.warm,
		notes = st.notes }
	for _, r in ipairs(plan.recalls) do
		report.recalled[#report.recalled + 1] = { name = r.name, kind = r.kind, group_rid = r.group_rid,
			group_name = r.group_name, lamps = #r.lamps, scope_n = r.scope_n, level = r.brightness }
	end
	for _, p in ipairs(plan.puts) do
		if p.kind == "before" or p.kind == "late" then
			report[p.kind] = report[p.kind] + 1
		end
	end
	if st.unreachable > 0 then
		st.notes[#st.notes + 1] = string.format("%s not put back: %s", lamps_text(st.unreachable),
			st.unreachable == 1 and "it was unreachable" or "they were unreachable")
	end
	if st.warm.n > 0 then
		st.warm.level = st.warm_level
	end
	plan.report = report
end

local function setup(input)
	local st = {
		input = input,
		plan = { recalls = {}, activations = {}, late_scenes = {}, puts = {}, skipped = {}, log = {},
			at = num.finite(input.now) },
		recs = {}, words = {}, late_by = {}, verdicts = {}, pre = {}, notes = {},
		unreachable = 0, off = { n = 0, bright = 0, word = 0, scene = 0, warm_off = 0 }, warm = { n = 0 },
	}
	local area = type(input.area) == "table" and input.area or {}
	st.area = clean(area.name) or "the area"
	st.lamps_only = input.after == restore.LAMPS_ONLY
	local base = fade(input.fade_ms, restore.FADE_MS)
	local settings = type(input.settings) == "table" and input.settings or nil
	st.up = settings and fade(settings.up_ms, base) or base
	st.away = settings and fade(settings.away_ms, base) or base
	st.warm_level = settings and num.int(num.clamp(settings.warm_level, 0, 100)) or 0
	st.exact_on = input.exact_on
	if st.exact_on == nil then
		st.exact_on = restore.EXACT_ON
	end
	st.exact_on = st.exact_on == true
	st.als_enabled = input.als_enabled == true
	st.scenes = type(input.scenes) == "table" and input.scenes or {}
	local lamps, seen = {}, {}
	for _, lamp in ipairs(type(input.lamps) == "table" and input.lamps or {}) do
		if type(lamp) == "table" and type(lamp.rid) == "string" and lamp.rid ~= "" and not seen[lamp.rid] then
			seen[lamp.rid] = true
			lamps[#lamps + 1] = lamp
		end
	end
	table.sort(lamps, function(a, b)
		return a.rid < b.rid
	end)
	st.lamps = lamps
	st.sync = copy_set(input.sync_scope)
	for _, lamp in ipairs(lamps) do
		st.sync[lamp.rid] = true
		local key = type(lamp.room) == "string" and lamp.room or NO_ROOM
		if st.pre[key] == nil and type(lamp.light) == "table" then
			st.pre[key] = lamp.light
		end
	end
	return st
end

-- The plan of one return (5.1).
function restore.plan(input)
	local st = setup(type(input) == "table" and input or {})
	prepare(st)
	if st.lamps_only then
		note(st, "Put each lamp back only: no scene, no activation, no warm white")
	else
		decide_als(st)
		decide_scenes(st)
	end
	finish_lamps(st)
	make_report(st)
	return st.plan
end

return restore
