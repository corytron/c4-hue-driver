-- The Advanced Lighting agent's client (#613, docs/syncbox-restore-design.md
-- 2.7, DD11, DD26, DD27, DD29; the interface 5.12, the specs 6.2 K), driven
-- by the fake agent of tests/helpers/fake_als.lua. als.ENABLED ships false;
-- these specs switch it on around each test, and say that nothing is read
-- while it is off.
local als = require("bridge.als")
local fake_als = require("helpers.fake_als")

describe("bridge.als", function()
	local A, B, C = "lamp-aaaa-0001", "lamp-bbbb-0002", "lamp-cccc-0003"
	local OTHER = "lamp-zzzz-0099"            -- a Hue lamp of another room
	local AREA = { A, B, C }
	local EVENING_HUE = "scene-evening-01"    -- the Hue scene behind the Hue Scene device 3030
	local ZONE, ROOM = "zone-tvcorner-01", "room-living-0001"
	local AT = fake_als.CLOCK                 -- the trigger's `at`

	-- Device ids (placeholders): our Hue Light proxies, a zone light, a Hue
	-- Scene device, a Control4 dimmer and a switch, and a child of ours the
	-- registry cannot resolve.
	local LA, LB, LC, LOTHER, ZONE_DEV, SCENE_DEV, DIMMER, SWITCH, UNRESOLVED =
		3011, 3012, 3013, 3099, 3020, 3030, 4001, 4002, 3014

	local saved_enabled, agent, a, lines, members, views, member_calls

	local function log_line(level)
		return function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			lines[#lines + 1] = "[" .. level .. "] " .. (ok and msg or tostring(fmt))
		end
	end

	local function saw(text)
		for _, line in ipairs(lines) do
			if line:find(text, 1, true) then
				return true
			end
		end
		return false
	end

	local function count_lines(text)
		local n = 0
		for _, line in ipairs(lines) do
			if line:find(text, 1, true) then
				n = n + 1
			end
		end
		return n
	end

	local function new_client(over)
		local deps = {
			c4 = agent:c4(),
			now = function() return agent:now() end,
			log = { debug = log_line("DEBUG"), info = log_line("INFO"), warn = log_line("WARN"),
				error = log_line("ERROR") },
			member_of = function(id)
				member_calls[id] = (member_calls[id] or 0) + 1
				return members[id]
			end,
		}
		for k, v in pairs(over or {}) do
			deps[k] = v
		end
		return als.new(deps)
	end

	local function view_at(rid)
		return views[rid]
	end

	local function capture(opts)
		opts = opts or {}
		return a:capture(opts.lamps or AREA, { at = opts.at or AT, t_cap = AT / 1000 - 3,
			view_at = opts.view_at == nil and view_at or opts.view_at or nil, ready = opts.ready })
	end

	-- A scene of Hue Light members at the given levels: { [device] = level }.
	local function lights(levels)
		local out = {}
		for _, dev in ipairs({ LA, LB, LC, LOTHER }) do
			if levels[dev] ~= nil then
				out[#out + 1] = { device_id = dev, level = levels[dev] }
			end
		end
		return out
	end

	before_each(function()
		saved_enabled = als.ENABLED
		als.ENABLED = true
		lines, member_calls = {}, {}
		members = {
			[LA] = { lamps = { A } }, [LB] = { lamps = { B } }, [LC] = { lamps = { C } },
			[LOTHER] = { lamps = { OTHER } },
			[ZONE_DEV] = { lamps = { A, B }, group = ZONE },
			[SCENE_DEV] = { lamps = { A, B, C, OTHER }, scene = EVENING_HUE, group = ROOM },
		}
		views = {
			[A] = { on = true, brightness = 60 }, [B] = { on = true, brightness = 55 },
			[C] = { on = false, brightness = 30 }, [OTHER] = { on = true, brightness = 90 },
		}
		agent = fake_als.new({ scenes = {
			{ id = 12, name = "Evening", active = true,
				members = { { device_id = LA, level = 60 }, { device_id = LB, level = 50 }, { device_id = DIMMER, level = 30 },
					{ device_id = SWITCH, level = 100 } } },
			{ id = 13, name = "Evening (Toggle)", active = true, members = { { device_id = LA, level = 0 } } },
			{ id = 20, name = "Bright", active = false, members = lights({ [LA] = 100, [LB] = 100, [LC] = 100 }) },
		} })
		a = new_client()
	end)

	after_each(function()
		als.ENABLED = saved_enabled
	end)

	it("ships switched off, with the contract's constants", function()
		assert.is_false(saved_enabled)
		assert.equal("control4_agent_adv_lighting.c4i", als.AGENT_C4I)
		assert.equal(20, als.MATCH_TOL)
		assert.equal(8, als.MAX_SCENE_READS)
		assert.equal(3600, als.MEMBERS_TTL_S)
		assert.equal(1500, als.CAPTURE_BUDGET_MS)
		assert.equal(1000, als.SLOW_MS)
		assert.equal(600, als.SLOW_SKIP_S)
		assert.equal(3, als.ASOF_READ_MAX_S)
		assert.equal(5, als.BURST_S)
		for _, why in pairs(als.WHY) do
			assert.is_true(#why <= 60, why)
		end
	end)

	describe("while ENABLED is false", function()
		it("reads nothing and sends nothing, from any function", function()
			als.ENABLED = false
			assert.same({ nil, als.WHY.off }, { a:find() })
			assert.same({ nil, als.WHY.off }, { a:list() })
			assert.same({ nil, als.WHY.off }, { a:scene(12) })
			assert.same({ nil, als.WHY.off }, { capture() })
			assert.same({ false, als.WHY.off }, { a:check({ id = 12, name = "Evening", cover = { [A] = true } }) })
			assert.same({ false, als.WHY.off }, { a:activate({ id = 12, name = "Evening" }) })
			assert.same({}, agent.calls)
			assert.same({}, member_calls)
		end)
	end)

	describe("no call before a trigger", function()
		it("making the client calls nothing, even with no runtime at all", function()
			local saved_c4 = rawget(_G, "C4")
			rawset(_G, "C4", nil)
			local ok, client = pcall(als.new, {})
			rawset(_G, "C4", saved_c4)
			assert.is_true(ok)
			assert.truthy(client)
			new_client()
			assert.same({}, agent.calls)
		end)
	end)

	describe("find", function()
		it("takes the agent from GetDevicesByC4iName, the lowest key when there are several", function()
			assert.equal(fake_als.AGENT_ID, a:find())
			agent.fail.GetDevicesByC4iName = function() return { [100300] = "a", ["100250"] = "b", [100900] = "c" } end
			assert.equal(100250, a:find())
			assert.equal(0, agent:count("GetDevices"))
		end)

		it("falls back to GetDevices with the file name, skipping an entry of another driver file", function()
			agent.lookup = "devices"
			assert.equal(fake_als.AGENT_ID, a:find())
			assert.equal(1, agent:count("GetDevices"))
			assert.same({ C4iNames = als.AGENT_C4I }, agent.calls[2].args[1])
			agent.fail.GetDevices = function() return { [100100] = { driverFileName = "control4_agent_scheduler.c4i" } } end
			assert.is_nil(a:find())
		end)

		it("an error in the first lookup falls to the second", function()
			agent.fail.GetDevicesByC4iName = "error"
			assert.equal(fake_als.AGENT_ID, a:find())
		end)

		it("an empty answer, an error or junk keys everywhere: no agent, said once per run (RC110)", function()
			agent.lookup = "none"
			local id, why = a:find()
			assert.is_nil(id)
			assert.equal("the agent was not found", why)
			agent.fail.GetDevicesByC4iName, agent.fail.GetDevices = "error", "error"
			assert.is_nil(a:find())
			agent.fail.GetDevicesByC4iName, agent.fail.GetDevices = "garbage", "garbage"
			assert.is_nil(a:find())
			agent.fail.GetDevicesByC4iName, agent.fail.GetDevices = "nil", "nil"
			assert.is_nil(a:find())
			assert.equal(1, count_lines("the Advanced Lighting agent (control4_agent_adv_lighting.c4i) was not found"))
		end)

		it("reads the runtime at each call (the C4 global by default, the dev loop's proxy table)", function()
			local client = als.new({ now = function() return agent:now() end })
			local saved_c4 = rawget(_G, "C4")
			rawset(_G, "C4", nil)
			assert.is_nil(client:find(), "no runtime: no agent, no error")
			rawset(_G, "C4", agent:c4())
			local id = client:find()
			rawset(_G, "C4", saved_c4)
			assert.equal(fake_als.AGENT_ID, id)
		end)

		it("calls each method with the colon, on the runtime itself", function()
			local rt = agent:c4()
			local strict = setmetatable({}, { __index = function(t, k)
				local fn = rt[k]
				if type(fn) ~= "function" then
					return fn
				end
				return function(self, ...)
					assert(self == t, k .. " was not called with the colon")
					return fn(rt, ...)
				end
			end })
			a = new_client({ c4 = strict })
			local fact = capture()
			assert.truthy(fact)
			assert.is_true((a:check(fact)))
			assert.is_true(a:activate(fact))
		end)
	end)

	describe("the scene list (GET_SCENE_LIST)", function()
		it("parses one record per scene: id, name, active and ramp", function()
			local list = a:list()
			assert.same({ { id = 12, name = "Evening", active = true, ramp = true },
				{ id = 13, name = "Evening (Toggle)", active = true, ramp = true },
				{ id = 20, name = "Bright", active = false, ramp = true } }, list)
			assert.same({ fake_als.AGENT_ID, "GET_SCENE_LIST", {} }, agent.calls[2].args)
		end)

		it("reads toggle_id when the list carries it (65535 is none)", function()
			agent.list_toggle = true
			agent.scenes[12].toggle_id = 13
			local list = a:list()
			assert.equal(13, list[1].toggle_id)
			assert.is_nil(list[2].toggle_id)
		end)

		it("refuses a malformed, empty, missing or oversized reply, and an error", function()
			for _, mode in ipairs({ "garbage", "empty", "nil", "huge", "error" }) do
				agent.fail.GET_SCENE_LIST = mode
				local list, why = a:list()
				assert.is_nil(list, mode)
				assert.truthy(why, mode)
			end
			agent.fail.GET_SCENE_LIST = "huge"
			assert.same({ nil, "an answer over 262144 bytes" }, { a:list() })
			agent.fail.GET_SCENE_LIST = "garbage"
			assert.same({ nil, "no scene_info record" }, { a:list() })
		end)

		it("cleans names: control characters, entities, CDATA, and at most 64 characters", function()
			agent.reply.GET_SCENE_LIST = "<scenes>"
				.. "<scene_info><scene_id>1</scene_id><name>Eve\tning\n</name><is_active>TRUE</is_active></scene_info>"
				.. "<scene_info><scene_id>2</scene_id><name>Rock &amp; Roll &#233;</name><is_active>0</is_active></scene_info>"
				.. "<scene_info><scene_id>3</scene_id><name><![CDATA[A <b> & c]]></name></scene_info>"
				.. "<scene_info><scene_id>4</scene_id><name>" .. string.rep("x", 80) .. "</name></scene_info>"
				.. "<scene_info><scene_id>5</scene_id><name>\1\2</name></scene_info>"
				.. "<scene_info><name>No id</name></scene_info>"
				.. "<scene_info><scene_id>1</scene_id><name>Twice</name></scene_info>"
				.. "<scene_info id=\"6\"><scene_id> 6 </scene_id><name> Spaced </name><is_active>yes</is_active></scene_info>"
				.. "</scenes>"
			local list = a:list()
			assert.equal(5, #list)
			assert.same({ id = 1, name = "Evening", active = true }, list[1])
			assert.equal("Rock & Roll \195\169", list[2].name)
			assert.is_false(list[2].active)
			assert.equal("A <b> & c", list[3].name)
			assert.equal(string.rep("x", 64), list[4].name)
			assert.same({ id = 6, name = "Spaced", active = false }, list[5])
		end)
	end)

	describe("one scene (GET_SCENE)", function()
		it("parses the members, each element and the target the scene ends at", function()
			agent:set_members(12, { { device_id = LA, elements = { { level = 10 }, { level = 70, color_enabled = true,
				x = 0.45, y = 0.41 } } }, { device_id = LB, level = 40, level_enabled = false }, { device_id = DIMMER } })
			agent.scenes[12].toggle_id = 13
			local scene = a:scene(12)
			assert.equal(12, scene.id)
			assert.equal("Evening", scene.name)
			assert.equal(13, scene.toggle_id)
			assert.equal(3, #scene.members)
			assert.equal(LA, scene.members[1].device_id)
			assert.equal(2, #scene.members[1].elements)
			assert.equal(70, scene.members[1].target.level)
			assert.is_true(scene.members[1].target.color_enabled)
			assert.equal(0.45, scene.members[1].target.x)
			assert.is_nil(scene.members[2].target, "a disabled level is no target")
			assert.is_false(scene.members[2].elements[1].level_enabled)
			assert.is_nil(scene.members[3].target)
			assert.same({ fake_als.AGENT_ID, "GET_SCENE", { SCENE_ID = "12" } }, agent.calls[2].args)
		end)

		it("refuses an answer for another scene, one with no AdvScene, and a bad id", function()
			agent.reply.GET_SCENE = agent:scene_xml(20)
			assert.same({ nil, "an answer for another scene" }, { a:scene(12) })
			agent.reply.GET_SCENE = "<scene>12</scene>"
			assert.same({ nil, "no AdvScene record" }, { a:scene(12) })
			assert.same({ nil, "no scene id" }, { a:scene(1.5) })
			assert.same({ nil, "no scene id" }, { a:scene("twelve") })
		end)
	end)

	describe("the capture (2.7 steps 0 to 7)", function()
		it("keeps the active scene that holds the sync's lamps, as the fact", function()
			local fact, note = capture()
			assert.same({ id = 12, name = "Evening", members = 4, cover = { [A] = true, [B] = true }, hue_scenes = {},
				others = 2, at = AT, checked = true }, fact)
			assert.truthy(note:find("Advanced Lighting scene Evening captured: 2 of 3 lamps, 2 other loads", 1, true))
		end)

		it("reads one list and the members of the active scenes that are not companions", function()
			capture()
			assert.equal(1, agent:count("GET_SCENE_LIST"))
			assert.equal(1, agent:count("GET_SCENE"))
			for _, c in ipairs(agent.calls) do
				if c.args[2] == "GET_SCENE" then
					assert.equal("12", c.args[3].SCENE_ID, "the companion 13 is never read")
				end
			end
		end)

		it("companions: by name only while the base scene is listed; by the toggle_id of a read scene", function()
			agent:add({ id = 30, name = "Lights (Toggle)", active = true, members = lights({ [LA] = 60, [LB] = 50,
				[LC] = 30 }) })
			views[C] = { on = true, brightness = 30 }
			local fact = capture()
			assert.equal(30, fact.id, "no scene named Lights: a scene like any other, and it covers more")
			agent = fake_als.new({ scenes = {
				{ id = 10, name = "Movie", active = true, toggle_id = 11, members = lights({ [LA] = 60 }) },
				{ id = 11, name = "Movie Off", active = true, members = lights({ [LA] = 60, [LB] = 55, [LC] = 30 }) } } })
			a = new_client()
			fact = capture()
			assert.equal(10, fact.id, "11 is 10's toggle: never chosen")
			assert.equal(1, agent:count("GET_SCENE"), "and never read")
		end)

		it("companions by the toggle_id the list carries, read before anything", function()
			agent = fake_als.new({ list_toggle = true, scenes = {
				{ id = 40, name = "Late", active = true, members = lights({ [LA] = 60, [LB] = 55, [LC] = 30 }) },
				{ id = 50, name = "Night", active = true, toggle_id = 40, members = lights({ [LA] = 60 }) } } })
			a = new_client()
			assert.equal(50, capture().id)
			assert.equal(1, agent:count("GET_SCENE"))
		end)

		it("relevance: a Hue Light device, a zone light holding a lamp, a Hue Scene device whose group holds one", function()
			agent = fake_als.new({ scenes = { { id = 1, name = "Zone", active = true,
				members = { { device_id = ZONE_DEV, level = 50 }, { device_id = DIMMER, level = 20 } } } } })
			a = new_client()
			local fact = capture()
			assert.same({ [A] = true, [B] = true }, fact.cover)
			assert.is_false(fact.checked, "a zone light is not compared with a lamp's view")
			agent = fake_als.new({ scenes = { { id = 2, name = "Hue Evening", active = true,
				members = { { device_id = SCENE_DEV, level = 100 } } } } })
			a = new_client()
			fact = capture()
			assert.same({ [A] = true, [B] = true, [C] = true }, fact.cover)
			assert.same({ EVENING_HUE }, fact.hue_scenes)
			assert.equal(0, fact.others)
		end)

		it("not relevant: only non-Hue loads (a scene that shares only the room), or only another room's lamp", function()
			agent = fake_als.new({ scenes = {
				{ id = 1, name = "Room Dimmers", active = true, members = { { device_id = DIMMER, level = 40 },
					{ device_id = SWITCH, level = 100 } } },
				{ id = 2, name = "Kitchen", active = true, members = lights({ [LOTHER] = 90 }) } } })
			a = new_client()
			local fact, note = capture()
			assert.is_nil(fact)
			assert.equal("no active Advanced Lighting scene holds the sync's lamps", note)
		end)

		it("a child resolved through proxy_of counts; one that cannot be resolved does not (RC145)", function()
			-- the driver's member_of: the registry by proxy id, else proxy_of, cached (5.6)
			local registry, proxy_of_calls = { [LB] = { lamps = { B } } }, 0
			local lazy = { [LA] = A }
			local cache = {}
			local function member_of(id)
				if registry[id] then
					return registry[id]
				end
				if cache[id] ~= nil then
					return cache[id] or nil
				end
				proxy_of_calls = proxy_of_calls + 1
				cache[id] = lazy[id] and { lamps = { lazy[id] } } or false
				return cache[id] or nil
			end
			agent = fake_als.new({ scenes = { { id = 7, name = "Reading", active = true,
				members = { { device_id = LA, level = 60 }, { device_id = UNRESOLVED, level = 80 } } } } })
			a = new_client({ member_of = member_of })
			local fact = capture()
			assert.same({ [A] = true }, fact.cover)
			assert.equal(1, fact.others, "the unresolved child reads as a load that is not ours")
			agent:set_members(7, { { device_id = UNRESOLVED, level = 80 } })
			agent:rename(7, "Reading 2")
			assert.is_nil(capture(), "its only relevant member unresolved: not relevant")
			assert.equal(2, proxy_of_calls)
		end)

		it("asks member_of once per device per capture, and a member_of that raises is no member", function()
			agent:add({ id = 14, name = "Evening Too", active = true, members = lights({ [LA] = 60, [LB] = 50 }) })
			capture()
			assert.equal(1, member_calls[LA])
			a = new_client({ member_of = function() error("registry gone", 0) end })
			assert.is_nil(capture())
			assert.is_true(saw("member_of failed: registry gone"))
		end)

		it("one winner by coverage, ties to the lowest id; the others are counted in the note (RC113)", function()
			agent = fake_als.new({ scenes = {
				{ id = 9, name = "Two", active = true, members = lights({ [LA] = 60, [LB] = 55 }) },
				{ id = 5, name = "Two Again", active = true, members = lights({ [LA] = 60, [LB] = 55 }) },
				{ id = 3, name = "One", active = true, members = lights({ [LA] = 60 }) } } })
			a = new_client()
			local fact, note = capture()
			assert.equal(5, fact.id)
			assert.truthy(note:find("2 other scenes also held them and are not returned", 1, true))
			agent:set_members(3, lights({ [LA] = 60, [LB] = 55, [LC] = 0 }))
			agent:rename(3, "Three")
			assert.equal(3, capture().id)
		end)

		it("an all-off look is none: Hue Light members at 0, or a zone light at 0 (RC142)", function()
			agent = fake_als.new({ scenes = { { id = 2, name = "Goodnight", active = true,
				members = { { device_id = LA, level = 0 }, { device_id = LB, level = 0 }, { device_id = DIMMER, level = 0 } } } } })
			a = new_client()
			local fact, note = capture()
			assert.is_nil(fact)
			assert.equal("Advanced Lighting scene Goodnight is an all-off look: not captured", note)
			assert.is_true(saw("is an all-off look"))
			agent:set_members(2, { { device_id = ZONE_DEV, level = 0 } })
			agent:rename(2, "Zone Off")
			assert.is_nil(capture())
			agent:set_members(2, { { device_id = LA, level = 0 }, { device_id = LB, level = 55 } })
			agent:rename(2, "Half")
			views[A] = { on = false }
			assert.equal(2, capture().id, "one member on: not an all-off look")
			agent:set_members(2, { { device_id = LA, level = 0 }, { device_id = LB, level_enabled = false, level = 0 } })
			agent:rename(2, "Half Kept")
			assert.equal(2, capture().id, "a member whose level is not set is not off")
		end)

		it("a scene that disagrees with the lamps' views as of t_cap is not captured (RC141)", function()
			agent:set_members(12, lights({ [LA] = 20, [LB] = 15 }))   -- the Watch look, already tracked active
			local fact, note = capture()
			assert.is_nil(fact)
			assert.equal("Advanced Lighting scene Evening was not the room's look before the trigger: not captured", note)
			agent:rename(12, "Evening 2")
			agent:set_members(12, lights({ [LA] = 79, [LB] = 35 }))   -- within 20 points of 60 and 55
			assert.equal(12, capture().id)
			agent:rename(12, "Evening 3")
			agent:set_members(12, lights({ [LA] = 60, [LC] = 30 }))   -- C was off as of t_cap
			assert.is_nil(capture())
			agent:rename(12, "Evening 4")
			agent:set_members(12, lights({ [LA] = 60, [LC] = 0 }))    -- C off in the scene too
			assert.is_true(capture().checked)
		end)

		it("only the area's own lamps are compared; a member with no view is not compared", function()
			agent:set_members(12, lights({ [LA] = 60, [LOTHER] = 10 }))   -- the kitchen lamp is at 90
			assert.equal(12, capture().id)
			agent:rename(12, "Evening 2")
			views[A] = nil
			local fact = capture()
			assert.equal(12, fact.id)
			assert.is_false(fact.checked)
			agent:rename(12, "Evening 3")
			fact = capture({ view_at = false })
			assert.is_false(fact.checked)
			agent:rename(12, "Evening 4")
			fact = a:capture(AREA, { at = AT, view_at = function() error("ring gone") end })
			assert.is_false(fact.checked, "a view_at that raises gives no view")
		end)

		it("a level outside 0 to 100 drops the scene: the units are not the ones assumed (AP5)", function()
			agent:set_members(12, lights({ [LA] = 153, [LB] = 140 }))
			local fact, note = capture()
			assert.is_nil(fact)
			assert.truthy(note:find("has a level outside 0 to 100", 1, true))
		end)

		it("no active scene, a list that fails, or a scene read that fails: no fact", function()
			agent:set_active(12, false)
			agent:set_active(13, false)
			assert.same({ nil, "no Advanced Lighting scene is active" }, { capture() })
			agent:set_active(12, true)
			agent.fail.GET_SCENE_LIST = "garbage"
			local fact, note = capture()
			assert.is_nil(fact)
			assert.equal("the scene list: no scene_info record", note)
			agent.fail.GET_SCENE_LIST = nil
			agent.fail.GET_SCENE = "error"
			fact, note = capture()
			assert.is_nil(fact)
			assert.truthy(note:find("scene 12 could not be read", 1, true))
			agent.fail.GET_SCENE = nil
			agent.reply.GET_SCENE = agent:scene_xml(12):gsub("<name>Evening</name>", "<name>Morning</name>")
			fact, note = capture()
			assert.is_nil(fact)
			assert.equal("scene 12 answered with another name", note)
		end)

		it("no fact while the Hue registry has not synced, with no lamp, or with no trigger time", function()
			assert.same({ nil, "the Hue registry has not synced" }, { capture({ ready = false }) })
			assert.same({ nil, "no lamp to cover" }, { capture({ lamps = {} }) })
			assert.same({ nil, "no trigger time" }, { a:capture(AREA, {}) })
			assert.same({}, agent.calls)
		end)

		it("takes the lamps as a set too", function()
			assert.equal(12, a:capture({ [A] = true, [B] = true }, { at = AT, view_at = view_at }).id)
		end)

		it("freshness: a read later than ASOF_READ_MAX_S after the trigger gives no fact (RC111)", function()
			agent:advance(3001)
			local fact, note = capture()
			assert.is_nil(fact)
			assert.equal("too late: 3001 ms after the trigger", note)
			assert.same({}, agent.calls)
			agent = fake_als.new({ scenes = { { id = 12, name = "Evening", active = true,
				members = lights({ [LA] = 60 }) } } })
			a = new_client()
			agent:advance(2500)
			agent.latency.GET_SCENE_LIST = 600
			fact, note = capture()
			assert.is_nil(fact)
			assert.equal("the scene list came too late: 3100 ms after the trigger", note)
		end)

		it("CAPTURE_BUDGET_MS stops the reads between calls", function()
			agent = fake_als.new()
			for i = 1, 4 do
				agent:add({ id = i, name = "Scene " .. i, active = true, members = lights({ [LA] = 60 }) })
			end
			agent.latency.GET_SCENE = 600
			a = new_client()
			local fact, note = capture()
			assert.is_nil(fact)
			assert.equal("the time budget of 1500 ms was spent", note)
			assert.equal(3, agent:count("GET_SCENE"))
		end)

		it("MAX_SCENE_READS: at most eight reads a trigger; the choice is made among those read", function()
			agent = fake_als.new()
			for i = 1, 10 do
				agent:add({ id = i, name = "Scene " .. i, active = true,
					members = i == 10 and lights({ [LA] = 60, [LB] = 55, [LC] = 0 }) or lights({ [LA] = 60 }) })
			end
			a = new_client()
			local fact, note = capture()
			assert.equal(8, agent:count("GET_SCENE"))
			assert.equal(1, fact.id)
			assert.truthy(note:find("2 active scenes were not read (at most 8 a trigger)", 1, true))
			-- the next trigger reads the two from the agent and the eight from the cache
			agent.calls = {}
			fact = capture()
			assert.equal(2, agent:count("GET_SCENE"))
			assert.equal(10, fact.id)
		end)

		it("the members cache: by id and name, for MEMBERS_TTL_S; a renamed scene misses it", function()
			agent:remove(13) -- its base renamed, a "(Toggle)" scene is a scene like any other
			capture()
			assert.equal(1, agent:count("GET_SCENE"))
			capture()
			assert.equal(1, agent:count("GET_SCENE"), "from the cache")
			agent:rename(12, "Evening Renamed")
			assert.equal(12, capture().id)
			assert.equal(2, agent:count("GET_SCENE"), "renamed: read again")
			agent:advance(3600 * 1000 - 1)
			capture({ at = agent:now() })
			assert.equal(2, agent:count("GET_SCENE"))
			agent:advance(1)
			capture({ at = agent:now() })
			assert.equal(3, agent:count("GET_SCENE"), "past the TTL: read again")
		end)

		it("SLOW_MS: a slow call skips the agent for SLOW_SKIP_S, said once (RC144)", function()
			agent.latency.GET_SCENE_LIST = 1001
			local fact, note = capture()
			assert.is_nil(fact)
			assert.equal("the agent answered too slowly", note)
			assert.equal(1, count_lines("is not asked for 600 s"))
			agent.latency.GET_SCENE_LIST = nil
			agent.calls = {}
			assert.same({ nil, "the agent is not asked: a call was too slow" }, { capture({ at = agent:now() }) })
			assert.same({ false, als.WHY.agent }, { a:check({ id = 12, name = "Evening" }) })
			assert.same({}, agent.calls)
			agent:advance(600 * 1000)
			assert.equal(12, capture({ at = agent:now() }).id)
		end)

		it("each call's duration is in the log", function()
			agent.latency.GET_SCENE = 42
			capture()
			assert.is_true(saw("als: GET_SCENE: string in 42 ms"))
			assert.is_true(saw("als: GET_SCENE_LIST: string in 0 ms"))
		end)
	end)

	describe("check (2.7 \"The return\" step 1)", function()
		local fact

		before_each(function()
			fact = capture()
			agent.calls = {}
		end)

		it("the agent answers, the scene has the same id and name: ok, with every lamp its Hue members reach", function()
			local ok, why, scope = a:check(fact)
			assert.is_true(ok)
			assert.is_nil(why)
			assert.same({ [A] = true, [B] = true }, scope)
			agent:set_members(12, { { device_id = LA, level = 60 }, { device_id = LB, level = 50 },
				{ device_id = SCENE_DEV, level = 100 } })
			ok, why, scope = a:check(fact)
			assert.is_true(ok)
			assert.is_nil(why)
			assert.same({ [A] = true, [B] = true, [C] = true, [OTHER] = true }, scope)
		end)

		it("reads the members fresh, once, never from the cache", function()
			a:check(fact)
			assert.equal(1, agent:count("GET_SCENE_LIST"))
			assert.equal(1, agent:count("GET_SCENE"))
		end)

		it("the name is compared without case", function()
			agent:rename(12, "EVENING")
			assert.is_true((a:check(fact)))
		end)

		it("a scene gone, renamed or renumbered: it changed since (RC114, RC139)", function()
			agent:rename(12, "Evening Old")
			assert.same({ false, als.WHY.changed }, { a:check(fact) })
			agent:remove(12)
			assert.same({ false, als.WHY.changed }, { a:check(fact) })
			agent:add({ id = 14, name = "Evening", active = false, members = lights({ [LA] = 60, [LB] = 50 }) })
			assert.same({ false, als.WHY.changed }, { a:check(fact) }, "the same name at another id is another scene")
			agent:add({ id = 12, name = "Evening", active = false, members = lights({ [LA] = 60, [LB] = 50 }) })
			assert.is_true((a:check(fact)), "remade at the same id and name: the dealer's own edit")
		end)

		it("a scene that no longer holds a lamp it covered: it changed since", function()
			agent:set_members(12, lights({ [LA] = 60 }))
			local ok, why, scope = a:check(fact)
			assert.is_false(ok)
			assert.equal(als.WHY.changed, why)
			assert.same({ [A] = true }, scope)
		end)

		it("the reach rule when the sync's scope is given (RC116)", function()
			assert.is_true((a:check(fact, { [A] = true, [B] = true, [C] = true })))
			agent:set_members(12, { { device_id = LA, level = 60 }, { device_id = LB, level = 50 },
				{ device_id = LOTHER, level = 90 } })
			local ok, why, scope = a:check(fact, { [A] = true, [B] = true, [C] = true })
			assert.is_false(ok)
			assert.equal(als.WHY.reach, why)
			assert.is_true(scope[OTHER])
		end)

		it("the agent silent, slow, missing, or answering junk: the agent did not answer", function()
			agent.fail.GET_SCENE_LIST = "error"
			assert.same({ false, als.WHY.agent }, { a:check(fact) })
			agent.fail.GET_SCENE_LIST = nil
			agent.fail.GET_SCENE = "garbage"
			assert.same({ false, als.WHY.agent }, { a:check(fact) })
			agent.fail.GET_SCENE = nil
			agent.lookup = "none"
			assert.same({ false, als.WHY.agent }, { a:check(fact) })
			agent.lookup = "c4i"
			agent.latency.GET_SCENE_LIST = 1500
			assert.same({ false, als.WHY.agent }, { a:check(fact) })
		end)

		it("no fact to check", function()
			assert.same({ false, als.WHY.none }, { a:check(nil) })
			assert.same({ false, als.WHY.none }, { a:check({ id = "x", name = "Evening" }) })
			assert.same({ false, als.WHY.none }, { a:check({ id = 12 }) })
			assert.same({}, agent.calls)
		end)
	end)

	describe("activate", function()
		it("sends ACTIVATE_SCENE once to the agent, with the scene id, and reads nothing after it", function()
			local fact = capture()
			assert.is_true((a:check(fact)))
			agent.calls = {}
			assert.is_true(a:activate(fact))
			assert.same({ 12 }, agent.activations)
			local sends, last = 0, nil
			for _, c in ipairs(agent.calls) do
				if c.name == "SendToDevice" then
					sends = sends + 1
					assert.same({ fake_als.AGENT_ID, "ACTIVATE_SCENE", { SCENE_ID = 12 } }, c.args)
				end
				last = c.name
			end
			assert.equal(1, sends)
			assert.equal("SendToDevice", last, "nothing is read after the activation")
			assert.equal(0, agent:count("SendUIRequest"))
			assert.is_true(saw("Advanced Lighting scene Evening (id 12) activated"))
		end)

		it("an error, no agent, or no id: false and why, nothing sent", function()
			agent.fail.SendToDevice = "error"
			assert.same({ false, als.WHY.call }, { a:activate({ id = 12, name = "Evening" }) })
			agent.fail.SendToDevice = nil
			agent.lookup = "none"
			assert.same({ false, als.WHY.agent }, { a:activate({ id = 12, name = "Evening" }) })
			assert.same({ false, als.WHY.none }, { a:activate({ name = "Evening" }) })
			assert.same({}, agent.activations)
		end)
	end)

	describe("what the module sends", function()
		it("nothing but ACTIVATE_SCENE, only from activate, and no forbidden route in its source", function()
			local fact = capture()
			a:check(fact, { [A] = true, [B] = true, [C] = true })
			a:activate(fact)
			a:list()
			a:scene(20)
			for _, c in ipairs(agent.calls) do
				assert.is_true(c.name == "GetDevicesByC4iName" or c.name == "GetDevices" or c.name == "SendUIRequest"
					or (c.name == "SendToDevice" and c.args[2] == "ACTIVATE_SCENE"), c.name)
				if c.name == "SendUIRequest" then
					assert.is_true(c.args[2] == "GET_SCENE_LIST" or c.args[2] == "GET_SCENE")
				end
			end
			local f = assert(io.open("src/hue_bridge/bridge/als.lua", "r"))
			local src = f:read("*a"):gsub("%-%-[^\n]*", "") -- the code, without its comments
			f:close()
			local _, sends = src:gsub(":SendToDevice%(", "")
			assert.equal(1, sends)
			for _, forbidden in ipairs({ ":RegisterDeviceEvent%(", ":GetProjectItems%(", "\"DEACTIVATE_SCENE\"",
				"\"TOGGLE_SCENE\"", ":urlGet%(", ":urlPost%(", "require%(\"bridge%.entertainment\"%)" }) do
				assert.is_nil(src:find(forbidden), forbidden)
			end
		end)
	end)

	describe("inside the fake C4 runtime (fake_als:install)", function()
		it("finds the agent through the project, answers its requests and records the activation", function()
			local fake = require("helpers.fake_c4")
			local c4 = fake.install_c4()
			local inst = fake_als.new({ scenes = { { id = 12, name = "Evening", active = true,
				members = lights({ [LA] = 60, [LB] = 55 }) } } }):install(c4, fake)
			local client = als.new({ member_of = function(id) return members[id] end,
				log = { debug = log_line("DEBUG"), info = log_line("INFO"), warn = log_line("WARN") } })
			local fact = client:capture(AREA, { at = c4.now_ms, view_at = view_at })
			assert.equal(12, fact.id)
			assert.is_true((client:check(fact)))
			assert.is_true(client:activate(fact))
			assert.same({ 12 }, inst.activations)
			local sent = c4.sent[#c4.sent]
			assert.equal(fake_als.AGENT_ID, sent.id)
			assert.equal("ACTIVATE_SCENE", sent.command)
			assert.equal(12, sent.params.SCENE_ID)
			assert.equal(2, inst:count("GET_SCENE_LIST"))
		end)
	end)
end)
