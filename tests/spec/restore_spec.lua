-- The planner of a room session's return (#613, docs/syncbox-restore-design.md
-- 2.2 to 2.8, the interface 5.1, the specs 6.2 A). Pure: no fake runtime is
-- needed; every injected function is a spec stand-in that records its calls.
local restore = require("bridge.restore")

describe("bridge.restore", function()
	local ROOM = "room-living"
	local ROOM2 = "room-kitchen"
	local A, B, C, D = "lamp-aaaa-0001", "lamp-bbbb-0002", "lamp-cccc-0003", "lamp-dddd-0004"
	local OTHER = "lamp-zzzz-0099"   -- a lamp of the room that did not stream
	local EVENING = "scene-evening-01"
	local RELAX = "scene-relax-0002"
	local GOLDEN = "smart-golden-003"

	local body_calls, bright_calls, said_calls, blocked_calls

	-- In an options table, a field that must end up nil (a nil there never overrides a default).
	local NONE = {}

	local function assign(t, opts)
		for k, v in pairs(opts or {}) do
			if v == NONE then
				t[k] = nil
			else
				t[k] = v
			end
		end
		return t
	end

	local function opt(v)
		if v == nil then
			return NONE
		end
		return v
	end

	local function set_of(...)
		local set = {}
		for _, rid in ipairs({ ... }) do
			set[rid] = true
		end
		return set
	end

	local function copy(t)
		if type(t) ~= "table" then
			return t
		end
		local out = {}
		for k, v in pairs(t) do
			out[k] = copy(v)
		end
		return out
	end

	-- entertainment.state_body's shapes, recording what it was handed.
	local function state_body(state, model, extras, duration_ms)
		body_calls[#body_calls + 1] = { state = copy(state), model = model, extras = extras, duration = duration_ms }
		local body
		if state.on == false then
			body = { on = { on = false } }
		elseif state.on ~= true then
			return nil
		else
			body = { on = { on = true } }
			if state.brightness then
				body.dimming = { brightness = state.brightness }
			end
			if state.color_mode == "xy" then
				body.color = { xy = { x = state.x, y = state.y } }
			elseif state.color_mode == "ct" then
				body.color_temperature = { mirek = state.mirek }
			end
			if type(extras) == "table" and extras.gradient then
				body.gradient = { points = extras.gradient }
			end
		end
		if duration_ms then
			body.dynamics = { duration = duration_ms }
		end
		return body
	end

	-- A lamp's body_of: its capture (or `word`, the late notes merged) with the
	-- given fade; kind and the late scene as given.
	local function body_of_for(cap, opts)
		return function(duration_ms)
			local word = opts.word or cap
			if word.on == nil then
				return nil, word, opts.kind or "before", opts.late_scene
			end
			local body = state_body(word, nil, opts.extras, duration_ms)
			return body, word, opts.kind or "before", opts.late_scene
		end
	end

	local CT_MODEL = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.2, online = true }

	-- A lamp of the input; `on` is the capture's (nil: no capture state).
	local function lamp(rid, opts)
		opts = opts or {}
		local cap = opts.cap
		if cap == nil then
			cap = { on = true, brightness = 60, color_mode = "ct", mirek = 300 }
		end
		local l = { rid = rid, cap = cap, room = opts.room == nil and ROOM or opts.room or nil,
			model = opts.model == nil and copy(CT_MODEL) or opts.model or nil, scene = opts.scene, light = opts.light,
			notes = {}, reached = opts.reached, busy = opts.busy }
		l.body_of = opts.body_of or body_of_for(cap, opts)
		return l
	end

	local OFF = { on = false }

	-- A Hue scene fact of 2.3.
	local function fact(sid, opts)
		local f = { scene = sid, smart = false, name = "Evening", action = "static", group_rid = ROOM,
			group_type = "room", level_now = 60, level_design = 60, seq = 1 }
		return assign(f, opts)
	end

	-- A scene as the catalogue knows it at the restore (5.1's S).
	local function scene(scope, opts)
		local s = { exists = true, smart = false, name = "Evening", group_rid = ROOM, group_type = "room",
			scope = { set = scope, n = 0, complete = true, all = false }, level_design = 60 }
		for _ in pairs(scope) do
			s.scope.n = s.scope.n + 1
		end
		return assign(s, opts)
	end

	local verdicts   -- room -> verdict

	local function bright(room, pre)
		bright_calls[#bright_calls + 1] = { room = room, pre = pre }
		local v = verdicts[room or "none"]
		if v == nil then
			v = verdicts.default
		end
		return v
	end

	local DIM = { bright = false, source = "sun", sensor = false }
	local BRIGHT = { bright = true, source = "sun", sensor = false }

	local words, blocks

	local function said(set)
		said_calls[#said_calls + 1] = set
		for rid in pairs(words) do
			if set[rid] then
				return true
			end
		end
		return false
	end

	local function blocked(set)
		blocked_calls[#blocked_calls + 1] = set
		for rid in pairs(blocks) do
			if set[rid] then
				return true
			end
		end
		return false
	end

	local function input(opts)
		local i = { area = { id = "area-1", name = "Living Room TV" }, now = 1000, after = restore.PUT_BACK,
			fade_ms = 3000, settings = { up_ms = 10000, away_ms = 5000, warm_level = 40 }, state_body = state_body,
			lamps = {}, scenes = {}, als_enabled = false, exact_on = false,
			sync_scope = set_of(A, B, C, D, OTHER), said = said, blocked = blocked, bright = bright }
		return assign(i, opts)
	end

	local function put_of(plan, rid)
		for _, p in ipairs(plan.puts) do
			if p.rid == rid then
				return p
			end
		end
		return nil
	end

	local function skipped_of(plan, rid)
		for _, s in ipairs(plan.skipped) do
			if s.rid == rid then
				return s
			end
		end
		return nil
	end

	before_each(function()
		body_calls, bright_calls, said_calls, blocked_calls = {}, {}, {}, {}
		verdicts = { default = DIM }
		words, blocks = {}, {}
	end)

	describe("the module", function()
		it("requires common.num and nothing else, never bridge.entertainment", function()
			local chunk = assert(loadfile("src/hue_bridge/bridge/restore.lua"))
			local names = {}
			local env = setmetatable({
				require = function(name)
					names[#names + 1] = name
					return require(name)
				end,
			}, { __index = _G })
			setfenv(chunk, env)
			local m = chunk()
			assert.same({ "common.num" }, names)
			assert.is_function(m.plan)
		end)

		it("calls no C4 function, starts no timer and reads no clock", function()
			local file = assert(io.open("src/hue_bridge/bridge/restore.lua"))
			local text = file:read("*a")
			file:close()
			local code = text:gsub("%-%-[^\n]*", "")
			assert.is_nil(code:find("C4[:.]"))
			assert.is_nil(code:find("os%.time"))
			assert.is_nil(code:find("os%.date"))
			assert.is_nil(code:find("os%.clock"))
			assert.is_nil(code:find("SetTimer"))
		end)

		it("has the constants of 5.0", function()
			assert.is_false(restore.EXACT_ON)
			assert.equal(5, restore.LEVEL_TOL)
			assert.same({ "recall" }, restore.LADDER)
			assert.equal(2, restore.REPEAT_AFTER_S)
			assert.equal(2700, restore.WARM_KELVIN)
			assert.same({ x = 0.4599, y = 0.4106 }, restore.WARM_XY)
			assert.equal("Put each lamp back only", restore.LAMPS_ONLY)
			assert.equal("Put the lights back", restore.PUT_BACK)
		end)

		it("WARM_XY agrees with the Kim cubic approximation of 2700 K", function()
			local t = restore.WARM_KELVIN
			local x = -0.2661239e9 / t ^ 3 - 0.2343589e6 / t ^ 2 + 0.8776956e3 / t + 0.179910
			local y = -0.9549476 * x ^ 3 - 1.37418593 * x ^ 2 + 2.09137015 * x - 0.16748867
			assert.is_true(math.abs(x - restore.WARM_XY.x) < 0.002)
			assert.is_true(math.abs(y - restore.WARM_XY.y) < 0.002)
		end)
	end)

	describe("the tree (2.2)", function()
		it("a lamp on in a scene is covered: the scene is recalled and the lamp gets no PUT", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }), lamp(B, { scene = fact(EVENING) }) },
				scenes = { [EVENING] = scene(set_of(A, B, OTHER)) },
			}))
			assert.equal(1, #plan.recalls)
			local r = plan.recalls[1]
			assert.equal(EVENING, r.scene)
			assert.equal("scene", r.kind)
			assert.equal("static", r.action)
			assert.equal(10000, r.duration_ms)
			assert.is_nil(r.brightness)
			assert.equal("Evening", r.name)
			assert.equal(ROOM, r.group_rid)
			assert.equal("room", r.group_type)
			assert.same({ A, B }, r.lamps)
			assert.same(set_of(A, B, OTHER), r.scope)
			assert.same({}, plan.puts)
			assert.same({}, plan.skipped)
			assert.same({ { name = "Evening", kind = "scene", group_rid = ROOM, lamps = 2, scope_n = 3 } },
				plan.report.recalled)
		end)

		it("names the scene's room or zone and counts its whole scope for the texts of 2.9", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }), lamp(B, { scene = fact(EVENING) }) },
				scenes = { [EVENING] = scene(set_of(A, B, OTHER), { group_name = "Living Room" }) },
			}))
			assert.same({ "Living Room", 3 }, { plan.recalls[1].group_name, plan.recalls[1].scope_n })
			assert.same({ { name = "Evening", kind = "scene", group_rid = ROOM, group_name = "Living Room", lamps = 2,
				scope_n = 3 } }, plan.report.recalled)
		end)

		it("a late Hue scene beats the captured scene: recalled again, the captured one not for it", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING), late_scene = RELAX, kind = "late" }),
					lamp(B, { scene = fact(EVENING), late_scene = RELAX, kind = "late" }) },
				scenes = { [EVENING] = scene(set_of(A, B)) },
			}))
			assert.same({}, plan.recalls)
			assert.equal(1, #plan.late_scenes)
			assert.equal(RELAX, plan.late_scenes[1].scene)
			assert.same({ A, B }, plan.late_scenes[1].lamps)
			assert.equal(2, #plan.late_scenes[1].fallback)
			assert.equal(A, plan.late_scenes[1].fallback[1].rid)
			assert.same({ on = { on = true }, dimming = { brightness = 60 }, color_temperature = { mirek = 300 },
				dynamics = { duration = 10000 } }, plan.late_scenes[1].fallback[1].body)
			assert.same({}, plan.puts)
		end)

		it("a lamp captured off with no scene in a bright room: a bare off with the away fade", function()
			verdicts.default = BRIGHT
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) } }))
			local p = put_of(plan, A)
			assert.equal("off", p.kind)
			assert.equal("bright", p.why)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, p.body)
			assert.equal(1, plan.report.off.n)
			assert.equal(1, plan.report.off.bright)
			assert.equal("sun", plan.report.off.source)
		end)

		it("a lamp captured off with no scene in a dim room: warm white with the come-up fade", function()
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) } }))
			local p = put_of(plan, A)
			assert.equal("warm", p.kind)
			assert.is_nil(p.why)
			assert.same({ on = { on = true }, dimming = { brightness = 40 }, color_temperature = { mirek = 370 },
				dynamics = { duration = 10000 } }, p.body)
			assert.same({ n = 1, level = 40, source = "sun" }, plan.report.warm)
		end)

		it("a lamp captured off, dim, Warm White Level 0: a bare off", function()
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) },
				settings = { up_ms = 10000, away_ms = 5000, warm_level = 0 } }))
			local p = put_of(plan, A)
			assert.equal("off", p.kind)
			assert.equal("warm_off", p.why)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, p.body)
			assert.equal(1, plan.report.off.warm_off)
		end)

		it("a lamp captured on with no scene takes the same default as an off one (DD22)", function()
			local dim = restore.plan(input({ lamps = { lamp(A) } }))
			assert.equal("warm", put_of(dim, A).kind)
			verdicts.default = BRIGHT
			local day = restore.plan(input({ lamps = { lamp(A) } }))
			assert.equal("off", put_of(day, A).kind)
			assert.equal("bright", put_of(day, A).why)
		end)

		it("a lamp captured on keeps its exact state with exact_on", function()
			local plan = restore.plan(input({ lamps = { lamp(A), lamp(B, { cap = OFF }) }, exact_on = true }))
			local p = put_of(plan, A)
			assert.equal("before", p.kind)
			assert.is_nil(p.why)
			assert.same({ on = { on = true }, dimming = { brightness = 60 }, color_temperature = { mirek = 300 },
				dynamics = { duration = 10000 } }, p.body)
			assert.equal("warm", put_of(plan, B).kind)   -- exact_on leaves an off lamp to rule 3
			assert.equal(1, plan.report.before)
		end)

		it("exact_on missing reads restore.EXACT_ON", function()
			local i = input({ lamps = { lamp(A) } })
			i.exact_on = nil
			assert.equal("warm", put_of(restore.plan(i), A).kind)
			restore.EXACT_ON = true
			local ok, plan = pcall(restore.plan, i)
			restore.EXACT_ON = false
			assert.is_true(ok)
			assert.equal("before", put_of(plan, A).kind)
		end)

		it("a lamp with no capture state gets nothing (PB4)", function()
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = {} }) } }))
			assert.same({}, plan.puts)
			assert.same({ rid = A, scene = false, code = "no_state", why = restore.WHY.no_state }, skipped_of(plan, A))
			assert.same({}, bright_calls)
		end)

		it("a word in the sync's scope: every uncovered lamp a bare off, no warm white", function()
			words[OTHER] = true
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF }), lamp(B) } }))
			for _, rid in ipairs({ A, B }) do
				assert.equal("off", put_of(plan, rid).kind)
				assert.equal("word", put_of(plan, rid).why)
			end
			assert.equal(2, plan.report.off.word)
			assert.same({}, bright_calls)
		end)

		it("a scene recalled for the lamp's room: an uncovered lamp goes off (RC45)", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }), lamp(B, { cap = OFF }) },
				scenes = { [EVENING] = scene(set_of(A, OTHER)) },   -- the room scene does not hold B's device any more
			}))
			assert.equal(1, #plan.recalls)
			assert.equal("off", put_of(plan, B).kind)
			assert.equal("scene", put_of(plan, B).why)
			assert.equal(1, plan.report.off.scene)
		end)

		it("a zone scene recalled over the lamp's scope also counts as the room back in its scene", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING, { group_type = "zone", group_rid = "zone-1" }) }),
					lamp(B, { cap = OFF, room = ROOM2 }) },
				scenes = { [EVENING] = scene(set_of(A, B), { group_type = "zone", group_rid = "zone-1",
					targets = { A } }) },
			}))
			assert.equal("scene", put_of(plan, B).why)
		end)

		it("no verdict (nil, no function, or a raise): a bare off, never a lamp turned on on a guess", function()
			verdicts.default = false
			local none = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) } }))
			assert.equal("off", put_of(none, A).kind)
			assert.is_nil(put_of(none, A).why)
			local i = input({ lamps = { lamp(A, { cap = OFF }) } })
			i.bright = nil
			assert.equal("off", put_of(restore.plan(i), A).kind)
			i.bright = function()
				error("boom")
			end
			local raised = restore.plan(i)
			assert.equal("off", put_of(raised, A).kind)
			assert.truthy(raised.log[1]:find("bright raised", 1, true))
		end)
	end)

	describe("a Hue scene's eligibility (2.4)", function()
		local function two_lamps(sid, extra)
			return { lamp(A, { scene = fact(sid, extra) }), lamp(B, { scene = fact(sid, extra) }) }
		end

		local function refused(plan, sid)
			for _, s in ipairs(plan.skipped) do
				if s.rid == sid and s.scene then
					return s
				end
			end
			return nil
		end

		it("a gone scene (false, or not in the catalogue): not recalled, the lamps get their own state", function()
			for _, catalogue in ipairs({ { [EVENING] = false }, {} }) do
				local plan = restore.plan(input({ lamps = two_lamps(EVENING), scenes = catalogue }))
				assert.same({}, plan.recalls)
				local s = refused(plan, EVENING)
				assert.equal("gone", s.code)
				assert.equal("the scene is gone", s.why)
				assert.equal("Evening", s.name)
				assert.equal(2, s.lamps)
				assert.equal("before", put_of(plan, A).kind)
				assert.equal("before", put_of(plan, B).kind)
				assert.same({ "scene Evening not recalled: the scene is gone" }, plan.report.notes)
			end
		end)

		it("a whole-home scene is never recalled", function()
			local s = scene({}, { group_type = "bridge_home", group_rid = "home-1" })
			s.scope.all = true
			local plan = restore.plan(input({ lamps = two_lamps(EVENING), scenes = { [EVENING] = s } }))
			assert.same({}, plan.recalls)
			assert.equal("a whole-home scene", refused(plan, EVENING).why)
			assert.equal("before", put_of(plan, A).kind)
		end)

		it("a scene of a service or private group, or an incomplete scope, is not recalled", function()
			local cases = { scene(set_of(A, B), { group_type = "entertainment" }),
				scene(set_of(A, B), { scope = { set = set_of(A, B), n = 2, complete = false } }),
				scene(set_of(A, B), { scope = false }) }
			for _, s in ipairs(cases) do
				local plan = restore.plan(input({ lamps = two_lamps(EVENING), scenes = { [EVENING] = s } }))
				assert.same({}, plan.recalls)
				assert.equal("its room or zone is not known", refused(plan, EVENING).why)
			end
		end)

		it("a scene that reaches beyond the sync's rooms is not recalled (DD5)", function()
			local plan = restore.plan(input({ lamps = two_lamps(EVENING),
				scenes = { [EVENING] = scene(set_of(A, B, "lamp-elsewhere")) } }))
			assert.same({}, plan.recalls)
			assert.equal("reach", refused(plan, EVENING).code)
			assert.equal("it reaches beyond the sync's rooms", refused(plan, EVENING).why)
			assert.equal("before", put_of(plan, A).kind)
		end)

		it("the sync's scope always holds the area's own lamps", function()
			local plan = restore.plan(input({ lamps = two_lamps(EVENING), sync_scope = NONE,
				scenes = { [EVENING] = scene(set_of(A, B)) } }))
			assert.equal(1, #plan.recalls)
		end)

		it("a scene another sync holds a lamp of is not recalled (RC29)", function()
			blocks[OTHER] = true
			local plan = restore.plan(input({ lamps = two_lamps(EVENING),
				scenes = { [EVENING] = scene(set_of(A, B, OTHER)) } }))
			assert.same({}, plan.recalls)
			assert.equal("another sync holds a lamp of it", refused(plan, EVENING).why)
			assert.same(set_of(A, B, OTHER), blocked_calls[1])
			assert.equal("before", put_of(plan, A).kind)
		end)

		it("a word in the scene's scope: not recalled, its lamps a bare off (2.2 step 3, DD3)", function()
			words[OTHER] = true
			local plan = restore.plan(input({ lamps = two_lamps(EVENING),
				scenes = { [EVENING] = scene(set_of(A, B, OTHER)) } }))
			assert.same({}, plan.recalls)
			assert.equal("a command came as the room went off", refused(plan, EVENING).why)
			assert.equal("off", put_of(plan, A).kind)
			assert.equal("word", put_of(plan, A).why)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, put_of(plan, A).body)
			assert.same({ "scene Evening not recalled: a command came as the room went off" }, plan.report.notes)
		end)

		it("a word in one scene's scope leaves another scene's return alone", function()
			words[C] = true
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }), lamp(B, { scene = fact(RELAX, { name = "Relax",
					group_rid = ROOM2 }), room = ROOM2 }) },
				scenes = { [EVENING] = scene(set_of(A)), [RELAX] = scene(set_of(B, C), { name = "Relax",
					group_rid = ROOM2 }) },
			}))
			assert.equal(1, #plan.recalls)
			assert.equal(EVENING, plan.recalls[1].scene)
			assert.equal("word", put_of(plan, B).why)
		end)

		it("a lamp that left the scene's group, or that its target list does not name, gets its own state", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }), lamp(B, { scene = fact(EVENING) }),
					lamp(C, { scene = fact(EVENING) }) },
				scenes = { [EVENING] = scene(set_of(A, B, OTHER), { targets = { A, OTHER } }) },
			}))
			assert.equal(1, #plan.recalls)
			assert.same({ A }, plan.recalls[1].lamps)
			assert.equal("before", put_of(plan, B).kind)   -- not in the targets (RC11)
			assert.equal("before", put_of(plan, C).kind)   -- left the room (RC24)
		end)

		it("a cut target list is unknown, never short (RC88)", function()
			local plan = restore.plan(input({ lamps = two_lamps(EVENING),
				scenes = { [EVENING] = scene(set_of(A, B), { targets = { A }, targets_cut = true }) } }))
			assert.same({ A, B }, plan.recalls[1].lamps)
			local empty = restore.plan(input({ lamps = two_lamps(EVENING),
				scenes = { [EVENING] = scene(set_of(A, B), { targets = {} }) } }))
			assert.same({ A, B }, empty.recalls[1].lamps)
		end)

		it("a dynamic scene is recalled dynamic_palette; a bare `active` never starts one", function()
			local dyn = restore.plan(input({ lamps = two_lamps(EVENING, { action = "dynamic_palette" }),
				scenes = { [EVENING] = scene(set_of(A, B)) } }))
			assert.equal("dynamic_palette", dyn.recalls[1].action)
			assert.equal(10000, dyn.recalls[1].duration_ms)
			local bare = restore.plan(input({ lamps = two_lamps(EVENING, { action = "active" }),
				scenes = { [EVENING] = scene(set_of(A, B)) } }))
			assert.equal("static", bare.recalls[1].action)
		end)

		it("a time-based scene is activated: no duration, no level (DD7)", function()
			local plan = restore.plan(input({
				lamps = two_lamps(GOLDEN, { smart = true, action = "activate", name = "Golden hours", level_now = 20 }),
				scenes = { [GOLDEN] = scene(set_of(A, B), { smart = true, name = "Golden hours", level_design = 80 }) },
			}))
			local r = plan.recalls[1]
			assert.equal("smart", r.kind)
			assert.equal("activate", r.action)
			assert.is_nil(r.duration_ms)
			assert.is_nil(r.brightness)
		end)

		it("the scene's name comes from the catalogue, else the fact, capped and without control characters", function()
			local long = string.rep("Evening ", 10) .. "\n"
			local plan = restore.plan(input({ lamps = two_lamps(EVENING, { name = "Old name" }),
				scenes = { [EVENING] = scene(set_of(A, B), { name = long }) } }))
			local name = plan.recalls[1].name
			assert.is_true(#name <= restore.NAME_MAX)
			assert.is_nil(name:find("%c"))
			assert.equal("...", name:sub(-3))
			local gone = restore.plan(input({ lamps = two_lamps(EVENING, { name = "Old name" }) }))
			assert.equal("Old name", gone.skipped[1].name)
		end)
	end)

	describe("the level (2.4)", function()
		local function level_plan(now, design_S, design_fact)
			local f = fact(EVENING, { level_now = opt(now), level_design = opt(design_fact) })
			return restore.plan(input({ lamps = { lamp(A, { scene = f }) },
				scenes = { [EVENING] = scene(set_of(A), { level_design = opt(design_S) }) } }))
		end

		it("within 5 points: as designed", function()
			assert.is_nil(level_plan(55, 60).recalls[1].brightness)
			assert.is_nil(level_plan(65, 60).recalls[1].brightness)
		end)

		it("further apart: the lamps' mean level, rounded", function()
			assert.equal(40, level_plan(40.4, 60).recalls[1].brightness)
			assert.equal(71, level_plan(70.6, 60).recalls[1].brightness)
			assert.same({ { name = "Evening", kind = "scene", group_rid = ROOM, lamps = 1, scope_n = 1, level = 40 } },
				level_plan(40, 60).report.recalled)
		end)

		it("never below 1", function()
			assert.equal(1, level_plan(0.3, 60).recalls[1].brightness)
		end)

		it("level_now unknown, or no level_design anywhere: as designed", function()
			assert.is_nil(level_plan(nil, 60).recalls[1].brightness)
			assert.is_nil(level_plan(20, nil, nil).recalls[1].brightness)
		end)

		it("the catalogue's level_design first, else the fact's", function()
			assert.is_nil(level_plan(30, 32, 80).recalls[1].brightness)
			assert.equal(30, level_plan(30, nil, 80).recalls[1].brightness)
		end)
	end)

	describe("the ladder (2.4)", function()
		after_each(function()
			restore.LADDER = { "recall" }
		end)

		local function ladder_plan()
			return restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }),
					lamp(B, { scene = fact(EVENING), model = { has_cct = true, online = false } }) },
				scenes = { [EVENING] = scene(set_of(A, B)) },
			}))
		end

		it("shipped: the recall only", function()
			local r = ladder_plan().recalls[1]
			assert.is_nil(r.repeat_after_s)
			assert.is_nil(r.after_puts)
		end)

		it("with repeat: the same recall again after REPEAT_AFTER_S", function()
			restore.LADDER = { "recall", "repeat" }
			local r = ladder_plan().recalls[1]
			assert.equal(2, r.repeat_after_s)
			assert.is_nil(r.after_puts)
		end)

		it("with after_puts: each covered lamp's own state, never an unreachable one", function()
			restore.LADDER = { "recall", "after_puts" }
			local r = ladder_plan().recalls[1]
			assert.is_nil(r.repeat_after_s)
			assert.equal(1, #r.after_puts)
			assert.equal(A, r.after_puts[1].rid)
			assert.same({ on = { on = true }, dimming = { brightness = 60 }, color_temperature = { mirek = 300 },
				dynamics = { duration = 10000 } }, r.after_puts[1].body)
		end)
	end)

	describe("the order of the recalls (2.4, DD4)", function()
		local function scenes_plan(seq1, seq2, scope1, scope2)
			return restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING, { seq = opt(seq1) }) }),
					lamp(B, { scene = fact(RELAX, { seq = opt(seq2), name = "Relax" }) }) },
				scenes = { [EVENING] = scene(scope1), [RELAX] = scene(scope2, { name = "Relax" }) },
			}))
		end

		local function order(plan)
			local out = {}
			for _, r in ipairs(plan.recalls) do
				out[#out + 1] = r.scene
			end
			return out
		end

		it("oldest activation first", function()
			assert.same({ RELAX, EVENING }, order(scenes_plan(7, 3, set_of(A), set_of(B))))
			assert.same({ EVENING, RELAX }, order(scenes_plan(3, 7, set_of(A), set_of(B))))
		end)

		it("an unknown order counts as the oldest", function()
			assert.same({ RELAX, EVENING }, order(scenes_plan(1, nil, set_of(A), set_of(B))))
		end)

		it("with no order known, the wider scope first, then rid", function()
			assert.same({ RELAX, EVENING }, order(scenes_plan(nil, nil, set_of(A), set_of(A, B, C))))
			assert.same({ EVENING, RELAX }, order(scenes_plan(nil, nil, set_of(A), set_of(B))))
		end)

		it("a recall whose scope overlaps an earlier one's waits for it; disjoint ones do not", function()
			local nested = scenes_plan(1, 2, set_of(A, B, C), set_of(B))   -- a room, then a zone inside it
			assert.is_nil(nested.recalls[1].chain_after)
			assert.equal(1, nested.recalls[2].chain_after)
			local apart = scenes_plan(1, 2, set_of(A), set_of(B))
			assert.is_nil(apart.recalls[2].chain_after)
		end)
	end)

	describe("the fallback (2.4)", function()
		it("each covered lamp's own state: the late notes merged, the fade by end state", function()
			local late_word = { on = false }
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }),
					lamp(B, { scene = fact(EVENING), word = late_word, kind = "late" }),
					lamp(C, { scene = fact(EVENING), model = { has_cct = true, online = false } }) },
				scenes = { [EVENING] = scene(set_of(A, B, C)) },
			}))
			local fb = plan.recalls[1].fallback
			assert.equal(2, #fb)
			assert.equal(A, fb[1].rid)
			assert.equal(10000, fb[1].body.dynamics.duration)
			assert.equal(B, fb[2].rid)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, fb[2].body)
			assert.same({ A, B, C }, plan.recalls[1].lamps)   -- an unreachable lamp still takes the recall
		end)
	end)

	describe("the Advanced Lighting scene (2.7, DD27)", function()
		local ALS_ID = 42

		local function als_fact(cover, hue_scenes)
			return { id = ALS_ID, name = "Evening", members = 5, others = 2, cover = cover, hue_scenes = hue_scenes,
				at = 900 }
		end

		local function als_plan(als, opts)
			local i = input({
				lamps = { lamp(A), lamp(B), lamp(C, { cap = OFF }) },
				als = als, als_enabled = true,
			})
			for k, v in pairs(opts or {}) do
				i[k] = v
			end
			return restore.plan(i)
		end

		local function als_skip(plan)
			for _, s in ipairs(plan.skipped) do
				if s.als then
					return s
				end
			end
			return nil
		end

		it("covered when enabled and ok: one activation, no PUT for its lamps", function()
			local f = als_fact(set_of(A, B))
			local plan = als_plan({ fact = f, ok = true, scope = set_of(A, B) })
			assert.equal(1, #plan.activations)
			local act = plan.activations[1]
			assert.equal(ALS_ID, act.id)
			assert.equal("Evening", act.name)
			assert.same({ A, B }, act.lamps)
			assert.equal(f, act.fact)
			assert.same(set_of(A, B), act.scope)
			assert.equal(2, #act.fallback)
			assert.is_nil(put_of(plan, A))
			assert.is_nil(put_of(plan, B))
			assert.equal("warm", put_of(plan, C).kind)   -- not a member: DD22's default
			assert.same({ name = "Evening", lamps = 2, others = 2 }, plan.report.activated)
		end)

		it("ignored while als_enabled is false: the lamps take the Hue path and the default", function()
			local plan = als_plan({ fact = als_fact(set_of(A, B)), ok = true, scope = set_of(A, B) },
				{ als_enabled = false })
			assert.same({}, plan.activations)
			assert.equal("warm", put_of(plan, A).kind)
			assert.is_nil(plan.report.activated)
		end)

		it("ignored when the fact has no id", function()
			local f = als_fact(set_of(A, B))
			f.id = nil
			local plan = als_plan({ fact = f, ok = true, scope = set_of(A, B) })
			assert.same({}, plan.activations)
			assert.equal("warm", put_of(plan, A).kind)
		end)

		it("the agent's check failed: not activated, its lamps their own state, the caller's text", function()
			local plan = als_plan({ fact = als_fact(set_of(A, B)), ok = false, why = "it changed since" })
			assert.same({}, plan.activations)
			assert.equal("before", put_of(plan, A).kind)
			assert.equal("before", put_of(plan, B).kind)
			local s = als_skip(plan)
			assert.equal(ALS_ID, s.rid)
			assert.equal("agent", s.code)
			assert.same({ "Advanced Lighting scene Evening not activated: it changed since; 2 lamps put back" },
				plan.report.notes)
			local silent = als_plan({ fact = als_fact(set_of(A, B)), ok = false })
			assert.equal("the agent did not answer", als_skip(silent).why)
		end)

		it("a scope beyond the sync's rooms: refused, the fallback puts (RC116)", function()
			local plan = als_plan({ fact = als_fact(set_of(A, B)), ok = true, scope = set_of(A, B, "lamp-elsewhere") })
			assert.same({}, plan.activations)
			assert.equal("it reaches beyond the sync's rooms", als_skip(plan).why)
			assert.equal("before", put_of(plan, A).kind)
			local unknown = als_plan({ fact = als_fact(set_of(A, B)), ok = true })
			assert.equal("its reach is not known", als_skip(unknown).why)
		end)

		it("blocked by another sync: refused, the fallback puts", function()
			blocks[A] = true
			local plan = als_plan({ fact = als_fact(set_of(A, B)), ok = true, scope = set_of(A, B) })
			assert.same({}, plan.activations)
			assert.equal("blocked", als_skip(plan).code)
			assert.equal("before", put_of(plan, B).kind)
		end)

		it("after a word: refused, its lamps a bare off, no lamp put back", function()
			words[OTHER] = true
			local plan = als_plan({ fact = als_fact(set_of(A, B)), ok = true, scope = set_of(A, B, OTHER) })
			assert.same({}, plan.activations)
			assert.equal("word", als_skip(plan).code)
			assert.equal("word", put_of(plan, A).why)
			assert.same({ "Advanced Lighting scene Evening not activated: a command came as the room went off" },
				plan.report.notes)
		end)

		it("never under Put each lamp back only", function()
			local plan = als_plan({ fact = als_fact(set_of(A, B)), ok = true, scope = set_of(A, B) },
				{ after = restore.LAMPS_ONLY })
			assert.same({}, plan.activations)
			assert.equal("lamps_only", put_of(plan, A).why)
		end)

		it("a Hue scene the fact lists is not recalled by itself; a lamp in it joins the activation", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING) }), lamp(B, { scene = fact(EVENING) }),
					lamp(C, { scene = fact(RELAX, { name = "Relax", seq = 5 }) }) },
				scenes = { [EVENING] = scene(set_of(A, B)), [RELAX] = scene(set_of(C), { name = "Relax" }) },
				als = { fact = als_fact(set_of(A), { EVENING }), ok = true, scope = set_of(A, B) },
				als_enabled = true,
			}))
			assert.same({ A, B }, plan.activations[1].lamps)
			assert.equal(1, #plan.recalls)   -- Relax only: the activation follows the recalls
			assert.equal(RELAX, plan.recalls[1].scene)
			assert.same({}, plan.puts)
		end)

		it("one activation at most, in its own list after the recalls", function()
			local plan = restore.plan(input({
				lamps = { lamp(A), lamp(B, { scene = fact(RELAX, { name = "Relax" }) }) },
				scenes = { [RELAX] = scene(set_of(B), { name = "Relax" }) },
				als = { fact = als_fact(set_of(A)), ok = true, scope = set_of(A) }, als_enabled = true,
			}))
			assert.equal(1, #plan.activations)
			assert.equal(1, #plan.recalls)
		end)

		it("a fact that covers no lamp of the plan activates nothing", function()
			local plan = als_plan({ fact = als_fact(set_of("lamp-not-here")), ok = true, scope = set_of(A) })
			assert.same({}, plan.activations)
		end)
	end)

	describe("the warm white (2.6)", function()
		local function warm_body(model, level)
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF, model = model }) },
				settings = { up_ms = 10000, away_ms = 5000, warm_level = level or 40 } }))
			return put_of(plan, A), body_calls[#body_calls]
		end

		it("a colour temperature lamp: the mirek of 2700 K", function()
			local p, call = warm_body(copy(CT_MODEL))
			assert.same({ on = true, brightness = 40, color_mode = "ct", mirek = 370 }, call.state)
			assert.equal(10000, call.duration)
			assert.equal("warm", p.kind)
		end)

		it("the mirek clamped to the lamp's range", function()
			local _, low = warm_body({ has_cct = true, mirek_min = 153, mirek_max = 333 })
			assert.equal(333, low.state.mirek)
			local _, high = warm_body({ has_cct = true, mirek_min = 400, mirek_max = 500 })
			assert.equal(400, high.state.mirek)
		end)

		it("a colour-only lamp: the xy of 2700 K", function()
			local _, call = warm_body({ has_color = true, has_cct = false })
			assert.same({ on = true, brightness = 40, color_mode = "xy", x = 0.4599, y = 0.4106 }, call.state)
		end)

		it("a white-only dimmable lamp, or one with unknown caps: on and the level only", function()
			local _, call = warm_body({ has_color = false, has_cct = false, min_dim = 1 })
			assert.same({ on = true, brightness = 40 }, call.state)
			local _, unknown = warm_body(false)
			assert.same({ on = true, brightness = 40 }, unknown.state)
		end)

		it("never below the lamp's min_dim", function()
			local _, call = warm_body({ has_cct = true, min_dim = 55 })
			assert.equal(55, call.state.brightness)
		end)

		it("a gradient strip: the flat warm white, no points", function()
			local model = copy(CT_MODEL)
			model.gradient = true
			local p, call = warm_body(model)
			assert.is_nil(call.extras)
			assert.is_nil(p.body.gradient)
		end)

		it("the lamp's model goes to state_body", function()
			local model = copy(CT_MODEL)
			local _, call = warm_body(model)
			assert.equal(model, call.model)
		end)

		it("restore.warm_state on its own", function()
			assert.same({ on = true, brightness = 100 }, restore.warm_state(nil, 140))
			assert.same({ on = true, brightness = 2, color_mode = "ct", mirek = 370 },
				restore.warm_state({ has_cct = true, has_color = true, min_dim = 2 }, 1))
		end)
	end)

	describe("the fades (2.8)", function()
		it("by end state: off away, warm and on up, an own off body asked again with away", function()
			verdicts[ROOM2] = BRIGHT
			local seen = {}
			local function recording(cap)
				return function(duration_ms)
					seen[#seen + 1] = duration_ms
					return state_body(cap, nil, nil, duration_ms), cap, "before"
				end
			end
			local plan = restore.plan(input({
				lamps = { lamp(A, { cap = OFF, room = ROOM2 }), lamp(B, { cap = OFF }),
					lamp(C, { cap = OFF, body_of = recording(OFF) }) },
				exact_on = true, after = restore.LAMPS_ONLY,
			}))
			assert.same({ 10000, 5000 }, seen)
			assert.equal(5000, put_of(plan, C).body.dynamics.duration)
			local mixed = restore.plan(input({ lamps = { lamp(A, { cap = OFF, room = ROOM2 }), lamp(B, { cap = OFF }) } }))
			assert.equal(5000, put_of(mixed, A).body.dynamics.duration)
			assert.equal(10000, put_of(mixed, B).body.dynamics.duration)
		end)

		it("no settings: one fade for both, and no warm white", function()
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF, room = ROOM2 }),
				lamp(B, { scene = fact(EVENING) }) }, scenes = { [EVENING] = scene(set_of(B)) }, settings = NONE }))
			local p = put_of(plan, A)
			assert.equal("off", p.kind)
			assert.equal("warm_off", p.why)
			assert.equal(3000, p.body.dynamics.duration)
			assert.equal(3000, plan.recalls[1].duration_ms)
		end)

		it("fade_ms missing: restore.FADE_MS; a bad setting: fade_ms", function()
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) }, settings = NONE, fade_ms = NONE }))
			assert.equal(3000, put_of(plan, A).body.dynamics.duration)
			local bad = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) }, fade_ms = 2000,
				settings = { up_ms = "x", away_ms = -1, warm_level = 40 } }))
			assert.equal(2000, put_of(bad, A).body.dynamics.duration)
			local long = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) },
				settings = { up_ms = 9e9, away_ms = 5000, warm_level = 40 } }))
			assert.equal(6000000, put_of(long, A).body.dynamics.duration)
		end)
	end)

	describe("the verdict (2.6)", function()
		it("asked once per room, with the capture's reading of the room's first lamp", function()
			local light = { bright = true, source = "wall sensor", sensor = true }
			restore.plan(input({ lamps = { lamp(B, { cap = OFF, light = light }), lamp(A, { cap = OFF }),
				lamp(C, { cap = OFF, room = ROOM2 }), lamp(D, { cap = OFF, room = false }) } }))
			assert.equal(3, #bright_calls)
			assert.same({ room = ROOM, pre = light }, bright_calls[1])
			assert.same({ room = ROOM2 }, bright_calls[2])
			assert.is_nil(bright_calls[3].room)
		end)

		it("not asked when no lamp reaches it", function()
			restore.plan(input({ lamps = { lamp(A, { scene = fact(EVENING) }) },
				scenes = { [EVENING] = scene(set_of(A)) } }))
			assert.same({}, bright_calls)
		end)

		it("the source reaches the report", function()
			verdicts[ROOM2] = { bright = true, source = "wall sensor", sensor = true }
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF }), lamp(C, { cap = OFF, room = ROOM2 }) } }))
			assert.equal("wall sensor", plan.report.off.source)
			assert.equal("sun", plan.report.warm.source)
		end)
	end)

	describe("words (2.5)", function()
		it("a reached or busy lamp gets nothing and is a word for every scope that holds it", function()
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING), reached = true }), lamp(B, { scene = fact(EVENING) }),
					lamp(C, { busy = true }) },
				scenes = { [EVENING] = scene(set_of(A, B)) },
			}))
			assert.same({}, plan.recalls)
			assert.is_nil(put_of(plan, A))
			assert.is_nil(put_of(plan, C))
			assert.same({ rid = A, scene = false, code = "word", why = restore.WHY.reached }, skipped_of(plan, A))
			assert.same({ rid = C, scene = false, code = "word", why = restore.WHY.busy }, skipped_of(plan, C))
			assert.equal("word", put_of(plan, B).why)
		end)

		it("a `said` that raises is a word; a `blocked` that raises blocks", function()
			local i = input({ lamps = { lamp(A, { scene = fact(EVENING) }) }, scenes = { [EVENING] = scene(set_of(A)) } })
			i.said = function()
				error("boom")
			end
			assert.equal("word", restore.plan(i).skipped[1].code)
			i.said = said
			i.blocked = function()
				error("boom")
			end
			assert.equal("blocked", restore.plan(i).skipped[1].code)
		end)

		it("a streamed lamp's own late command merges over its capture (R8, RC33): the last word wins", function()
			-- "TV Left on 30 %" in the last 10 s: refused by the bridge (it streams), noted, and a word
			-- for every scope that holds the lamp.
			words[A] = true
			local late_word = { on = true, brightness = 30, color_mode = "ct", mirek = 300 }
			local plan = restore.plan(input({
				lamps = { lamp(A, { scene = fact(EVENING), word = late_word, kind = "late" }),
					lamp(B, { scene = fact(EVENING) }), lamp(C, { cap = OFF, word = { on = false }, kind = "late" }),
					lamp(D) },
				scenes = { [EVENING] = scene(set_of(A, B)) },
			}))
			assert.same({}, plan.recalls, "the word cancels the scene")
			local a = put_of(plan, A)
			assert.same({ "late", 30, 10000 }, { a.kind, a.body.dimming.brightness, a.body.dynamics.duration },
				"the lamp's own command, merged over its capture, with the come-up fade")
			local c = put_of(plan, C)
			assert.same({ "late", false, 5000 }, { c.kind, c.body.on.on, c.body.dynamics.duration },
				"a late off (Goodnight) fades out")
			assert.same({ "off", "word" }, { put_of(plan, B).kind, put_of(plan, B).why },
				"the scene's other lamp: a bare off, no warm white")
			assert.same({ "off", "word" }, { put_of(plan, D).kind, put_of(plan, D).why })
			assert.equal(2, plan.report.late)
			assert.equal(0, plan.report.warm.n)
		end)

		it("no `said` and no `blocked`: unknown, nothing stops the recall", function()
			local i = input({ lamps = { lamp(A, { scene = fact(EVENING) }) }, scenes = { [EVENING] = scene(set_of(A)) } })
			i.said, i.blocked = nil, nil
			assert.equal(1, #restore.plan(i).recalls)
		end)
	end)

	describe("an unreachable lamp (RC28)", function()
		it("gets no PUT and Last Action says so; a recall that covers it still goes", function()
			local off_model = { has_cct = true, online = false }
			local plan = restore.plan(input({
				lamps = { lamp(A, { cap = OFF, model = off_model }), lamp(B, { model = off_model }),
					lamp(C, { scene = fact(EVENING), model = off_model }) },
				scenes = { [EVENING] = scene(set_of(C)) },
			}))
			assert.same({}, plan.puts)
			assert.equal("unreachable", skipped_of(plan, A).code)
			assert.equal("it was unreachable", skipped_of(plan, B).why)
			assert.same({ C }, plan.recalls[1].lamps)
			assert.same({}, plan.recalls[1].fallback)
			assert.same({ "2 lamps not put back: they were unreachable" }, plan.report.notes)
			local one = restore.plan(input({ lamps = { lamp(A, { model = off_model }) } }))
			assert.same({ "1 lamp not put back: it was unreachable" }, one.report.notes)
		end)
	end)

	describe("Put each lamp back only (DD10)", function()
		it("each lamp its own state, an off capture a bare off; no recall, no warm white, no verdict", function()
			verdicts.default = BRIGHT
			local plan = restore.plan(input({
				after = restore.LAMPS_ONLY,
				lamps = { lamp(A, { scene = fact(EVENING) }), lamp(B, { cap = OFF }),
					lamp(C, { late_scene = RELAX, kind = "late" }) },
				scenes = { [EVENING] = scene(set_of(A, B)) },
			}))
			assert.same({}, plan.recalls)
			assert.same({}, plan.activations)
			assert.equal("before", put_of(plan, A).kind)
			assert.equal("lamps_only", put_of(plan, A).why)
			assert.equal(10000, put_of(plan, A).body.dynamics.duration)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, put_of(plan, B).body)
			assert.equal("before", put_of(plan, B).kind)
			assert.equal(RELAX, plan.late_scenes[1].scene)   -- PB11 still holds
			assert.same({}, bright_calls)
			assert.equal(0, plan.report.warm.n)
			assert.equal(2, plan.report.before)
		end)
	end)

	describe("determinism", function()
		local function strip(plan)
			local out = copy(plan)
			for _, a in ipairs(out.activations) do
				a.fact = nil
			end
			return out
		end

		local function lamps_in(order)
			local all = {
				[A] = lamp(A, { scene = fact(EVENING, { seq = 2 }) }),
				[B] = lamp(B, { scene = fact(RELAX, { seq = 1, name = "Relax" }) }),
				[C] = lamp(C, { cap = OFF }),
				[D] = lamp(D, { reached = true }),
			}
			local out = {}
			for _, rid in ipairs(order) do
				out[#out + 1] = all[rid]
			end
			return out
		end

		it("the same plan whatever the order of the lamps, every time", function()
			local scenes = { [EVENING] = scene(set_of(A, B)), [RELAX] = scene(set_of(B), { name = "Relax" }) }
			local one = restore.plan(input({ lamps = lamps_in({ A, B, C, D }), scenes = scenes }))
			local two = restore.plan(input({ lamps = lamps_in({ D, C, B, A }), scenes = scenes }))
			local three = restore.plan(input({ lamps = lamps_in({ C, A, D, B }), scenes = scenes }))
			assert.same(strip(one), strip(two))
			assert.same(strip(one), strip(three))
			assert.same({ RELAX, EVENING }, { one.recalls[1].scene, one.recalls[2].scene })
			assert.equal(1, one.recalls[2].chain_after)
		end)

		it("no input names a sync length or a mode: extra fields change nothing (A4, DD9)", function()
			local base = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) } }))
			local music = restore.plan(input({ lamps = { lamp(A, { cap = OFF }) }, mode = "music", sync_s = 5,
				duration_s = 7200 }))
			assert.same(base, music)
			assert.equal("warm", put_of(music, A).kind)   -- no exception for music (DD9 retired)
		end)
	end)

	describe("robustness", function()
		it("no lamps, or no input: an empty plan with a report", function()
			for n = 1, 3 do
				local plan = restore.plan(({ input({ lamps = NONE }), {}, nil })[n])
				assert.same({}, plan.recalls)
				assert.same({}, plan.puts)
				assert.same({}, plan.activations)
				assert.same({}, plan.late_scenes)
				assert.same({}, plan.report.notes)
				assert.equal(0, plan.report.off.n)
			end
		end)

		it("a lamp without a rid is ignored; a repeated rid counts once", function()
			local plan = restore.plan(input({ lamps = { { cap = OFF }, lamp(A, { cap = OFF }), lamp(A) } }))
			assert.equal(1, #plan.puts)
			assert.equal("warm", plan.puts[1].kind)
		end)

		it("a body_of that raises, or no body_of: no body, the lamp skipped where it needed one", function()
			local raising = lamp(A, { body_of = function()
				error("boom")
			end, scene = fact(EVENING) })
			local plan = restore.plan(input({ lamps = { raising }, scenes = { [EVENING] = false } }))
			assert.equal("no_body", skipped_of(plan, A).code)
			local missing = lamp(B)
			missing.body_of = nil
			local plan2 = restore.plan(input({ lamps = { missing }, exact_on = true }))
			assert.equal("no_body", skipped_of(plan2, B).code)
		end)

		it("no state_body: the default lamps are skipped, their own state still goes", function()
			local i = input({ lamps = { lamp(A, { cap = OFF }), lamp(B) }, exact_on = true })
			i.state_body = nil
			local plan = restore.plan(i)
			assert.equal("no_body", skipped_of(plan, A).code)
			assert.equal("before", put_of(plan, B).kind)
		end)

		it("logs every decision without a coordinate or a time of day", function()
			verdicts.default = { bright = false, source = "sun", sensor = false, sunset = "17:03", lat = 52.1 }
			local plan = restore.plan(input({ lamps = { lamp(A, { cap = OFF }), lamp(B, { scene = fact(EVENING) }) },
				scenes = { [EVENING] = scene(set_of(B)) } }))
			assert.is_true(#plan.log >= 2)
			for _, line in ipairs(plan.log) do
				assert.is_nil(line:find("%d%d:%d%d"))
				assert.is_nil(line:find("52%.1"))
				assert.equal("restore: Living Room TV: ", line:sub(1, 25))
			end
			assert.equal(1000, plan.at)
		end)
	end)

	describe("with entertainment.state_body", function()
		it("builds the CLIP v2 bodies of 2.6 through the real function", function()
			local ok, entertainment = pcall(require, "bridge.entertainment")
			if not ok or type(entertainment) ~= "table" or type(entertainment.state_body) ~= "function" then
				pending("bridge.entertainment does not load in this checkout yet")
				return
			end
			local plan = restore.plan(input({ state_body = entertainment.state_body,
				lamps = { lamp(A, { cap = OFF }), lamp(B, { cap = OFF, room = ROOM2,
					model = { has_color = true, has_cct = false, online = true } }) } }))
			assert.same({ on = { on = true }, dimming = { brightness = 40 }, color_temperature = { mirek = 370 },
				dynamics = { duration = 10000 } }, put_of(plan, A).body)
			assert.same({ on = { on = true }, dimming = { brightness = 40 }, color = { xy = { x = 0.4599, y = 0.4106 } },
				dynamics = { duration = 10000 } }, put_of(plan, B).body)
			verdicts.default = BRIGHT
			local day = restore.plan(input({ state_body = entertainment.state_body, lamps = { lamp(A, { cap = OFF }) } }))
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, put_of(day, A).body)
		end)
	end)
end)
