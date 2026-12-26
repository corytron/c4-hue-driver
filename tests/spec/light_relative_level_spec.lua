-- Raise Level By and Restore Saved Level on the Hue Light driver
-- (docs/relative-level-design.md, #297), against the fake runtime with a
-- bridge standing behind binding 1 as device 15. A programming command
-- reaches ExecuteCommand under its <name>, spaces and all, with the
-- parameters keyed by their names [verified: API 5/_1; FUND 12.3/_1]; the
-- specs send every value as a string.

local fake = require("helpers.fake_c4")
local log = require("common.log")

local BRIDGE_ID = 15
local LIGHT_ID = 2001
local ZONE_RID = "b90ea7b4-aaaa-4bbb-8ccc-ddddeeeeffff"

-- The bulb HUE_CONFIGURE describes, every value a string as Director hands it over.
local CONFIGURE = { rid = "l1", name = "Desk", model = "Hue color lamp", has_color = "true", has_cct = "true",
	mirek_min = "153", mirek_max = "500", min_dim = "0.2" }

-- A zone device's configure (docs/zone-light-design.md §5).
local ZONE = { rid = ZONE_RID, kind = "group", group_type = "zone", name = "Bedside Lights", light_count = "2",
	model = "Hue zone", has_color = "true", has_cct = "true", mirek_min = "153", mirek_max = "500", min_dim = "1" }

local function quiet()
	log.sink = function() end
end

-- A light late-inited with its rid persisted (opts.rid, default "l1"; false
-- for none) and bound to the bridge (unless opts.bind is false). `persist`
-- is what the database holds before the start: for a restart, what the
-- last run left. The read of the proxy's presets 3000 ms after late init
-- (#427 D19) runs at once and learns nothing, so no spec here sees its timer.
local function load_light(persist, opts)
	opts = opts or {}
	local env, c4 = fake.load_driver("hue_light", {}, { device_id = LIGHT_ID })
	if opts.bind ~= false then
		c4:Bind(BRIDGE_ID, 1, LIGHT_ID, 1, "HUE_BRIDGE")
	end
	if opts.rid ~= false then
		c4.persist.hue_rid = opts.rid or "l1"
	end
	for k, v in pairs(persist or {}) do
		c4.persist[k] = v
	end
	env.OnDriverLateInit("DIT_STARTUP")
	assert(c4.fire_timers_of(3000) == 1, "late init arms the read of the proxy's presets")
	return env, c4
end

local function configure(env, extra, base)
	local params = {}
	for k, v in pairs(base or CONFIGURE) do params[k] = v end
	for k, v in pairs(extra or {}) do params[k] = v end
	env.ExecuteCommand("HUE_CONFIGURE", params)
end

-- The bridge reports the light at `level` %, 0 for off (Hue keeps the
-- brightness of a light that is off; here 40).
local function report(env, level, rid)
	if level == 0 then
		env.ExecuteCommand("HUE_STATE", { rid = rid or "l1", on = "false", brightness = "40" })
	else
		env.ExecuteCommand("HUE_STATE", { rid = rid or "l1", on = "true", brightness = tostring(level) })
	end
end

-- A configured, online light the bridge reports at `level` (0 off), with
-- the recorded calls and messages cleared.
local function light_at(level, persist)
	local env, c4 = load_light(persist)
	configure(env)
	env.ExecuteCommand("HUE_STATE", { rid = "l1", online = "true", reason = "hello" })
	report(env, level)
	c4.calls, c4.sent = {}, {}
	return env, c4
end

-- The commands as programming sends them; a nil leaves the parameter out.
local function raise(env, points, ramp)
	env.ExecuteCommand("Raise Level By", { Points = points, ["Ramp (ms)"] = ramp })
end

local function restore(env, ramp)
	env.ExecuteCommand("Restore Saved Level", { ["Ramp (ms)"] = ramp })
end

-- Params of every HUE_SET sent, in order.
local function sets(c4)
	local out = {}
	for _, m in ipairs(c4.sent) do
		if m.command == "HUE_SET" then out[#out + 1] = m.params end
	end
	return out
end

-- Every SendToDevice but the log lines a dev build forwards (HUE_LOG, which
-- the spec's build is), as { id, command, params }, in order.
local function commands(c4)
	local out = {}
	for _, m in ipairs(c4.sent) do
		if m.command ~= "HUE_LOG" then out[#out + 1] = m end
	end
	return out
end

-- Params of every SendToProxy to the proxy binding (5001) with that command, in order.
local function notifies(c4, command)
	local out = {}
	for _, args in ipairs(c4.calls_to("SendToProxy")) do
		if args[1] == 5001 and args[2] == command then out[#out + 1] = args[3] end
	end
	return out
end

-- The delays of the timers still armed.
local function delays(c4)
	local out = {}
	for _, timer in ipairs(c4.active_timers()) do out[#out + 1] = timer.delay end
	return out
end

-- What the database holds for the saved level, as { level, target }.
local function stored(c4)
	local value = c4.persist.saved_level
	return value and { value.level, value.target } or nil
end

-- From here on SendToDevice raises for HUE_SET, as a failing Director call
-- would (common/device.lua send).
local function failing(c4)
	local original = c4.SendToDevice
	c4.SendToDevice = function(self, id, command, ...)
		if command == "HUE_SET" then
			error("Director says no")
		end
		return original(self, id, command, ...)
	end
end

describe("Hue Light: Raise Level By and Restore Saved Level (#297)", function()
	before_each(quiet)

	describe("driver.xml", function()
		local xml

		setup(function()
			local file = assert(io.open("src/hue_light/driver.xml"))
			xml = file:read("*a")
			file:close()
		end)

		-- The body of the <command> named `name` in <config><commands>, or nil.
		local function command(name)
			local config = assert(xml:match("<config>(.-)</config>"))
			local block = assert(config:match("<commands>(.-)</commands>"), "a <commands> block in <config>")
			for body in block:gmatch("<command>(.-)</command>") do
				if body:match("<name>(.-)</name>") == name then return body end
			end
			return nil
		end

		-- A command body's parameters by name: { type, minimum, maximum, default }.
		local function params_of(body)
			local out = {}
			for p in body:gmatch("<param>(.-)</param>") do
				out[p:match("<name>(.-)</name>")] = { type = p:match("<type>(.-)</type>"),
					minimum = p:match("<minimum>(.-)</minimum>"), maximum = p:match("<maximum>(.-)</maximum>"),
					default = p:match("<default>(.-)</default>") }
			end
			return out
		end

		local RAMP = { type = "RANGED_INTEGER", minimum = "0", maximum = "60000", default = "1000" }

		it("declares Raise Level By with Points 1 to 100 (30) and Ramp (ms) 0 to 60000 (1000), sorted first", function()
			local body = assert(command("Raise Level By"))
			assert.same({ Points = { type = "RANGED_INTEGER", minimum = "1", maximum = "100", default = "30" },
				["Ramp (ms)"] = RAMP }, params_of(body))
			assert.equal("0", body:match("<sort_order>(.-)</sort_order>"))
			assert.equal("Raise NAME by PARAM1 points over PARAM2 ms", body:match("<description>(.-)</description>"))
		end)

		it("declares Restore Saved Level with Ramp (ms) alone, sorted second", function()
			local body = assert(command("Restore Saved Level"))
			assert.same({ ["Ramp (ms)"] = RAMP }, params_of(body))
			assert.equal("1", body:match("<sort_order>(.-)</sort_order>"))
			assert.equal("Restore NAME to its saved level over PARAM1 ms", body:match("<description>(.-)</description>"))
		end)
	end)

	describe("Raise Level By", function()
		it("raises a light by the points over the ramp, saving the level it found and the time", function()
			local lines = {}
			log.sink = function(line) lines[#lines + 1] = line end
			local env, c4 = light_at(40)
			local before = os.time()
			raise(env, "30", "1000")
			assert.same({ { rid = "l1", on = "true", brightness = "70", rate = "1000" } }, sets(c4))
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 40, LIGHT_BRIGHTNESS_TARGET = 70, RATE = 1000 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ 40, 70 }, stored(c4))
			local at = c4.persist.saved_level.at
			assert.is_true(at >= before and at <= os.time(), "the time of the save")
			assert.equal("Raised from 40 % to 70 % (saved 40 %)", fake.last_action(env))
			assert.equal("Hue Light: Raised from 40 % to 70 % (saved 40 %)", lines[#lines], "and a log line")
		end)

		it("sends exactly what the slider sends for that level and ramp", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1500")
			local slider_env, slider = light_at(40)
			slider_env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "70", RATE = "1500" })
			assert.same(commands(slider), commands(c4))
			assert.equal(1, #commands(c4))
			assert.same(notifies(slider, "LIGHT_BRIGHTNESS_CHANGING"), notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same(delays(slider), delays(c4), "the same fallback")
			assert.is_not_nil(env)
		end)

		it("raises a light that is off from 0, saving off", function()
			local env, c4 = light_at(0)
			raise(env, "30", "1000")
			assert.same({ { rid = "l1", on = "true", brightness = "30", rate = "1000" } }, sets(c4))
			assert.same({ 0, 30 }, stored(c4))
			assert.equal("Raised from off to 30 % (saved off)", fake.last_action(env))
		end)

		it("caps the level at 100 and says so, the first time and again", function()
			local env, c4 = light_at(80)
			raise(env, "30", "1000")
			assert.equal("100", sets(c4)[1].brightness)
			assert.same({ 80, 100 }, stored(c4))
			assert.equal("Raised from 80 % to 100 % (capped; saved 80 %)", fake.last_action(env))
			raise(env, "30", "1000")
			assert.equal("100", sets(c4)[2].brightness)
			assert.equal("Raised from 80 % to 100 % again (capped; saved at "
				.. os.date("%H:%M", c4.persist.saved_level.at) .. ")", fake.last_action(env))
		end)

		it("raises from the saved level again on a second raise, so the light never climbs", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			report(env, 70)
			local first = c4.persist.saved_level
			c4.calls = {}
			raise(env, "30", "1000")
			assert.same({ "70", "70" }, { sets(c4)[1].brightness, sets(c4)[2].brightness })
			assert.equal(first, c4.persist.saved_level, "the same level, target and time")
			assert.equal(0, #c4.calls_to("PersistSetValue"), "nothing written again")
			assert.equal("Raised from 40 % to 70 % again (saved at " .. os.date("%H:%M", first.at) .. ")",
				fake.last_action(env))

			-- Other points: the target follows them from the saved level, which
			-- keeps its time.
			raise(env, "10", "1000")
			assert.equal("50", sets(c4)[3].brightness)
			assert.same({ level = 40, target = 50, at = first.at }, c4.persist.saved_level)
		end)

		it("starts over from a level someone set by hand since the raise, so a raise never lowers it", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			report(env, 70)
			report(env, 90) -- turned up by hand while raised
			raise(env, "30", "1000")
			assert.equal("100", sets(c4)[2].brightness)
			assert.same(90, c4.persist.saved_level.level)
			assert.truthy(fake.last_action(env):find("changed since the last raise; 40 % no longer kept", 1, true),
				fake.last_action(env))
		end)

		it("takes Points 30 and Ramp 1000 ms when programming sends no value, and rounds a fraction", function()
			local env, c4 = light_at(40)
			raise(env)
			assert.same({ rid = "l1", on = "true", brightness = "70", rate = "1000" }, sets(c4)[1])
			local env2, c42 = light_at(40)
			raise(env2, "", "")
			assert.same({ rid = "l1", on = "true", brightness = "70", rate = "1000" }, sets(c42)[1])
			local env3, c43 = light_at(40)
			raise(env3, "29.6", "1499.5")
			assert.same({ rid = "l1", on = "true", brightness = "70", rate = "1500" }, sets(c43)[1])
			assert.is_not_nil(env)
		end)

		it("refuses Points or a ramp outside their ranges, sending and saving nothing", function()
			local env, c4 = light_at(40)
			for _, case in ipairs({
				{ "0", nil, "Not raised: Points must be 1 to 100, not 0" },
				{ "101", nil, "Not raised: Points must be 1 to 100, not 101" },
				{ "-30", nil, "Not raised: Points must be 1 to 100, not -30" },
				{ "lots", nil, "Not raised: Points must be 1 to 100, not lots" },
				{ "30", "60001", "Not raised: Ramp (ms) must be 0 to 60000, not 60001" },
				{ "30", "-1", "Not raised: Ramp (ms) must be 0 to 60000, not -1" },
				{ "30", "nan", "Not raised: Ramp (ms) must be 0 to 60000, not nan" },
			}) do
				raise(env, case[1], case[2])
				assert.equal(case[3], fake.last_action(env))
			end
			assert.equal(0, #sets(c4))
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.is_nil(c4.persist.saved_level)
		end)

		it("refuses while the bridge has not reported the light's level, saving nothing", function()
			local env, c4 = load_light()
			configure(env)
			c4.calls, c4.sent = {}, {}
			raise(env, "30", "1000")
			assert.equal(0, #sets(c4))
			assert.is_nil(c4.persist.saved_level)
			assert.equal("Not raised: the light's level is not known yet", fake.last_action(env))
		end)

		it("saves nothing when the command never reaches the bridge; the proxy hears the unchanged level", function()
			local env, c4 = light_at(40)
			failing(c4)
			raise(env, "30", "1000")
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 40 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.is_nil(c4.persist.saved_level)
			assert.equal("Not raised: the command did not reach the bridge", fake.last_action(env))
		end)
	end)

	describe("Restore Saved Level", function()
		it("puts a light still at the raised level back to the saved one, and forgets it", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			report(env, 70)
			c4.advance(1000) -- the raise's ramp ends: the report it held back comes out (#421 D10)
			restore(env, "1000")
			assert.same({ rid = "l1", on = "true", brightness = "40", rate = "1000" }, sets(c4)[2])
			assert.same({ LIGHT_BRIGHTNESS_CURRENT = 70, LIGHT_BRIGHTNESS_TARGET = 40, RATE = 1000 },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")[2])
			assert.is_nil(c4.persist.saved_level)
			assert.equal("Restored to 40 %", fake.last_action(env))

			restore(env, "1000")
			assert.equal(2, #sets(c4), "forgotten: nothing more to do")
			assert.equal("Nothing to restore", fake.last_action(env))
		end)

		it("takes a level within one point of the raised one as unchanged (Hue reports its Zigbee level)", function()
			for _, reported in ipairs({ "69", "69.4", "70.08", "71" }) do
				local env, c4 = light_at(40)
				raise(env, "30", "1000")
				env.ExecuteCommand("HUE_STATE", { rid = "l1", on = "true", brightness = reported })
				restore(env, "1000")
				assert.equal("40", sets(c4)[2] and sets(c4)[2].brightness, reported)
				assert.equal("Restored to 40 %", fake.last_action(env))
			end
		end)

		it("turns a light raised from off back off", function()
			local env, c4 = light_at(0)
			raise(env, "30", "1000")
			report(env, 30)
			restore(env, "1000")
			assert.same({ rid = "l1", on = "false", rate = "1000" }, sets(c4)[2])
			assert.is_nil(c4.persist.saved_level)
			assert.equal("Restored to off", fake.last_action(env))
		end)

		it("leaves a light changed since the raise alone and forgets the saved level", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			report(env, 55) -- someone dimmed it, in the Hue app or on a keypad
			restore(env, "1000")
			assert.equal(1, #sets(c4), "only the raise")
			assert.is_nil(c4.persist.saved_level)
			assert.equal("Not restored: changed to 55 % since the raise; saved level forgotten", fake.last_action(env))

			restore(env, "1000")
			assert.equal("Nothing to restore", fake.last_action(env))
			-- The next raise starts from the level the light has now.
			raise(env, "30", "1000")
			assert.equal("85", sets(c4)[2].brightness)
			assert.equal("Raised from 55 % to 85 % (saved 55 %)", fake.last_action(env))
		end)

		it("leaves a light changed by more than a point, or turned off, alone", function()
			local env = light_at(40)
			raise(env, "30", "1000")
			report(env, 72)
			restore(env, "1000")
			assert.equal("Not restored: changed to 72 % since the raise; saved level forgotten", fake.last_action(env))

			local c4
			env, c4 = light_at(40)
			raise(env, "30", "1000")
			report(env, 0)
			restore(env, "1000")
			assert.equal(1, #sets(c4))
			assert.is_nil(c4.persist.saved_level)
			assert.equal("Not restored: turned off since the raise; saved level forgotten", fake.last_action(env))
		end)

		it("does nothing with nothing saved", function()
			local env, c4 = light_at(40)
			restore(env, "1000")
			assert.equal(0, #sets(c4))
			assert.equal(0, #c4.calls_to("SendToProxy"))
			assert.equal("Nothing to restore", fake.last_action(env))
		end)

		it("keeps the saved level when it cannot act: level unknown, ramp refused, command lost", function()
			-- Saved before a restart the bridge has not answered yet.
			local env, c4 = load_light({ saved_level = { level = 40, target = 70, at = os.time() } })
			configure(env)
			restore(env, "1000")
			assert.equal("Not restored: the light's level is not known yet (saved 40 % kept)", fake.last_action(env))
			report(env, 70)
			restore(env, "90000")
			assert.equal("Not restored: Ramp (ms) must be 0 to 60000, not 90000 (saved 40 % kept)",
				fake.last_action(env))
			failing(c4)
			restore(env, "1000")
			assert.equal("Not restored: the command did not reach the bridge (saved 40 % kept)", fake.last_action(env))
			assert.same({ 40, 70 }, stored(c4))
		end)

		it("passes the ramp to the bridge, the proxy and the fallback, for a raise and a restore", function()
			local env, c4 = light_at(40)
			raise(env, "30", "2500")
			assert.equal("2500", sets(c4)[1].rate)
			assert.equal(2500, notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")[1].RATE)
			assert.same({ 3500, 2500 }, delays(c4), "the fallback (the ramp plus 1000 ms) and the ramp's end (#421)")
			report(env, 70) -- the bridge confirms, held back until the ramp ends (#421 D10)
			c4.advance(2500) -- then the fallback is settled
			assert.same({}, delays(c4))
			restore(env, "45000")
			assert.equal("45000", sets(c4)[2].rate)
			assert.equal(45000, notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")[2].RATE)
			assert.same({ 46000, 45000 }, delays(c4))

			env, c4 = light_at(40)
			raise(env, "30", "0")
			assert.equal("0", sets(c4)[1].rate, "0 is a jump")
		end)
	end)

	-- #421: a timed change is a ramp a tap can stop (D6), and Raise and
	-- Restore replace a running one (D11), reading the level it heads for.
	describe("during a ramp (#421)", function()
		local function tap(env, button)
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = tostring(button), ACTION = "1" })
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = tostring(button), ACTION = "2" })
		end

		-- Params of every ramp stop: an urgent HUE_SET of the estimate over the
		-- 150 ms glide (STOP_MODE "level", #421 §7; STOP_GLIDE_MS since #641).
		local function stops(c4)
			local out = {}
			for _, p in ipairs(sets(c4)) do
				if p.urgent == "true" and p.rate == "150" then out[#out + 1] = p end
			end
			return out
		end

		it("a Restore during the Raise's own ramp puts the light back, from where the tile is", function()
			local env, c4 = light_at(40)
			raise(env, "30", "2000")
			c4.advance(1000) -- half way, 55 by the clock; the bridge has said nothing yet
			restore(env, "1000")
			assert.equal("Restored to 40 %", fake.last_action(env))
			assert.same({ rid = "l1", on = "true", brightness = "40", rate = "1000" }, sets(c4)[2])
			assert.same({ LIGHT_BRIGHTNESS_CURRENT = 55, LIGHT_BRIGHTNESS_TARGET = 40, RATE = 1000 },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")[2])
			assert.same({ 2000, 1000 }, delays(c4), "the Restore's fallback and ramp; the Raise's are gone")
		end)

		it("a second Raise during the first's ramp raises from the saved level again: the light never climbs", function()
			local env, c4 = light_at(40)
			raise(env, "30", "2000")
			c4.advance(1000)
			raise(env, "30", "2000")
			assert.equal("70", sets(c4)[2].brightness)
			assert.same({ 40, 70 }, stored(c4))
			assert.truthy(fake.last_action(env):find("Raised from 40 % to 70 % again", 1, true), fake.last_action(env))
		end)

		it("a Raise during a tap's ramp to off raises from off, where that ramp heads, and replaces it", function()
			local env, c4 = light_at(40)
			tap(env, 1) -- off over 1200 ms
			c4.advance(600)
			raise(env, "30", "1000")
			assert.equal("Raised from off to 30 % (saved off)", fake.last_action(env))
			assert.same({ rid = "l1", on = "true", brightness = "30", rate = "1000" }, sets(c4)[2])
			assert.same({ LIGHT_BRIGHTNESS_CURRENT = 20, LIGHT_BRIGHTNESS_TARGET = 30, RATE = 1000 },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")[2])
		end)

		it("a tap stops a Raise's ramp (D6); the next Restore finds the stopped level changed and forgets", function()
			local env, c4 = light_at(40)
			raise(env, "30", "2000")
			c4.advance(1000)
			tap(env, 0)
			assert.same({ { rid = "l1", on = "true", brightness = "55", rate = "150", urgent = "true" } }, stops(c4))
			restore(env, "1000")
			assert.equal("Not restored: changed to 55 % since the raise; saved level forgotten", fake.last_action(env))
			assert.equal(2, #sets(c4), "the raise and the stop")
		end)

		it("a Restore that finds someone else's ramp forgets and leaves that ramp running", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			report(env, 70)
			c4.advance(1000)
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "90", RATE = "2000" })
			restore(env, "1000")
			assert.equal("Not restored: changed to 90 % since the raise; saved level forgotten", fake.last_action(env))
			assert.equal(2, #sets(c4))
			c4.advance(1000)
			tap(env, 1)
			assert.same({ { rid = "l1", on = "true", brightness = "80", rate = "150", urgent = "true" } }, stops(c4),
				"still running")
		end)
	end)

	-- #654: the bridge reports each command about a second late, so a quick
	-- Raise, Restore, Raise, Restore meets the reports of the commands before.
	-- Those are the driver's own (§2.1): they neither become the saved level
	-- nor count as somebody's change. A real change still wins.
	describe("late reports of the driver's own commands (#654)", function()
		-- Steps { at = ms from the first Raise, run = function(env) }, run in
		-- order of time on the fake clock (equal times in the order given).
		local function replay(env, c4, steps)
			table.sort(steps, function(a, b)
				if a.at ~= b.at then return a.at < b.at end
				return a.n < b.n
			end)
			local t = 0
			for _, s in ipairs(steps) do
				c4.advance(s.at - t)
				t = s.at
				s.run(env)
			end
		end

		local function step(list, at, run)
			list[#list + 1] = { at = at, run = run, n = #list + 1 }
		end

		-- The house's sequence (the issue's table), with the bridge's report of
		-- the first Raise at `r1`, of the Restore at `r2` and of the second
		-- Raise at `r3`.
		local function sequence(r1, r2, r3)
			local s = {}
			step(s, 0, function(env) raise(env, "20", "2500") end)
			step(s, 1045, function(env) restore(env, "1000") end)
			step(s, r1, function(env) report(env, 20) end)
			step(s, 2145, function(env) raise(env, "20", "2500") end)
			step(s, r2, function(env) report(env, 0) end)
			step(s, 2365, function(env) restore(env, "1000") end)
			step(s, r3, function(env) report(env, 40) end)
			return s
		end

		it("replays the house's log: the light ends off, as it started", function()
			local env, c4 = light_at(0)
			replay(env, c4, sequence(1160, 2171, 3177))
			local all = sets(c4)
			assert.same({ "20", "0", "20", "0" }, {
				all[1].on == "false" and "0" or all[1].brightness, all[2].on == "false" and "0" or all[2].brightness,
				all[3].on == "false" and "0" or all[3].brightness, all[4] and (all[4].on == "false" and "0"
					or all[4].brightness) or "none" })
			assert.equal("Restored to off", fake.last_action(env))
			assert.is_nil(stored(c4))
		end)

		it("ends off for every delay of the late reports up to 2 s", function()
			local failures = {}
			for d1 = 0, 2000, 100 do
				for d2 = 0, 2000, 100 do
					local r1, r2 = d1, 1045 + d2
					if r2 >= r1 then
						local r3 = math.max(r2, 2145) + 1000
						local env, c4 = light_at(0)
						replay(env, c4, sequence(r1, r2, r3))
						local last = sets(c4)[#sets(c4)]
						if fake.last_action(env) ~= "Restored to off" or last.on ~= "false" then
							failures[#failures + 1] = string.format("raise report at %d, restore report at %d: %s",
								r1, r2, tostring(fake.last_action(env)))
						end
					end
				end
			end
			assert.same({}, failures)
		end)

		it("a Raise during a Restore's fade saves where the Restore heads, even past the fade's time", function()
			local env, c4 = light_at(0)
			raise(env, "20", "1000")
			report(env, 20)
			c4.advance(1000)
			restore(env, "1000")
			c4.advance(1100) -- the fade's time is over; the bridge has not reported the off yet
			raise(env, "20", "1000")
			assert.equal("Raised from off to 20 % (saved off)", fake.last_action(env))
			assert.same({ 0, 20 }, stored(c4))
		end)

		it("somebody switching off after the bridge reported the Raise still counts", function()
			local env, c4 = light_at(0)
			raise(env, "20", "1000")
			c4.advance(1100)
			restore(env, "1000")
			c4.advance(100)
			report(env, 20) -- late, the first Raise's
			c4.advance(1000)
			raise(env, "20", "2500")
			report(env, 20) -- this Raise's own
			c4.advance(200)
			report(env, 0) -- a person, after the bridge already showed this Raise
			restore(env, "1000")
			assert.equal("Not restored: turned off since the raise; saved level forgotten", fake.last_action(env))
		end)

		it("somebody dimming to another level in the window still counts", function()
			local env, c4 = light_at(40)
			raise(env, "20", "1000")
			c4.advance(1100)
			restore(env, "1000")
			report(env, 60) -- late, the first Raise's
			c4.advance(1100)
			raise(env, "20", "2500")
			c4.advance(100)
			report(env, 75) -- no command of the driver's asked for 75
			restore(env, "1000")
			assert.equal("Not restored: changed to 75 % since the raise; saved level forgotten", fake.last_action(env))
		end)

		it("a report held as a late one is the bridge's word when nothing follows it", function()
			local env, c4 = light_at(0)
			raise(env, "20", "1000")
			report(env, 20)
			c4.advance(1100)
			restore(env, "1000")
			report(env, 0)
			c4.advance(1100)
			raise(env, "20", "1000")
			report(env, 0) -- looks like the Restore's; nothing of this Raise ever comes
			c4.calls = {}
			c4.advance(2000) -- the Raise's ramp and fallback
			local changed = notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")
			assert.same(0, changed[#changed].LIGHT_BRIGHTNESS_CURRENT, "the bridge's off, not the assumed 20")
		end)

		it("a keypad's On, Off, On sends the last On though the first one's report comes late", function()
			local env, c4 = light_at(40)
			env.ReceivedFromProxy(5001, "SET_CLICK_RATE_UP", { RATE = "300" })
			env.ReceivedFromProxy(5001, "SET_CLICK_RATE_DOWN", { RATE = "800" })
			local function tap(button)
				env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = button, ACTION = "1" })
				env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = button, ACTION = "2" })
			end
			tap("0")
			c4.advance(500)
			tap("1")
			c4.advance(600)
			report(env, 100) -- the first On's, during the ramp to off
			c4.advance(300)
			tap("0")
			local all = sets(c4)
			assert.equal(3, #all, "the last On was dropped: the cache took the late 100 for the light's level")
			assert.same({ "true", "100" }, { all[3].on, all[3].brightness })
		end)

		it("a report matching an old command after the window is somebody's change", function()
			local env, c4 = light_at(0)
			raise(env, "20", "1000")
			report(env, 20)
			c4.advance(1100)
			restore(env, "1000")
			report(env, 0)
			c4.advance(3000)
			raise(env, "20", "5000")
			report(env, 20)
			c4.advance(1000)
			report(env, 0)
			restore(env, "1000")
			assert.equal("Not restored: turned off since the raise; saved level forgotten", fake.last_action(env))
		end)
	end)

	describe("across a restart", function()
		it("keeps the saved level and the target: a Restore after it puts the light back", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			local kept = c4.persist.saved_level

			-- A Director restart or a driver update: a new runtime, the same database.
			local env2, c42 = light_at(70, { saved_level = kept })
			restore(env2, "1000")
			assert.same({ { rid = "l1", on = "true", brightness = "40", rate = "1000" } }, sets(c42))
			assert.is_nil(c42.persist.saved_level)
			assert.equal("Restored to 40 %", fake.last_action(env2))
			assert.is_not_nil(env)
		end)

		it("raises from the level saved before it, also before the bridge has reported", function()
			local at = os.time()
			local env, c4 = load_light({ saved_level = { level = 40, target = 70, at = at } })
			configure(env)
			c4.calls, c4.sent = {}, {}
			raise(env, "30", "1000")
			assert.equal("70", sets(c4)[1].brightness)
			assert.equal("Raised from 40 % to 70 % again (saved at " .. os.date("%H:%M", at) .. ")", fake.last_action(env))
		end)

		it("names the day of a level saved on another day, and no time when none was stored", function()
			local at = os.time() - 3 * 86400
			local env = light_at(70, { saved_level = { level = 40, target = 70, at = at } })
			raise(env, "30", "1000")
			assert.equal("Raised from 40 % to 70 % again (saved " .. os.date("%Y-%m-%d %H:%M", at) .. ")",
				fake.last_action(env))
			env = light_at(70, { saved_level = { level = 40, target = 70 } })
			raise(env, "30", "1000")
			assert.equal("Raised from 40 % to 70 % again", fake.last_action(env))
		end)

		it("applies a Restore that arrived before late init, after the bridge state buffered before it", function()
			local env, c4 = fake.load_driver("hue_light", {}, { device_id = LIGHT_ID })
			c4:Bind(BRIDGE_ID, 1, LIGHT_ID, 1, "HUE_BRIDGE")
			c4.persist.hue_rid = "l1"
			c4.persist.saved_level = { level = 40, target = 70, at = os.time() }
			configure(env)
			report(env, 70)
			restore(env, "1000")
			assert.equal(0, #c4.calls_to("UpdateProperty"), "nothing touches Director before late init")
			assert.equal(0, #c4.sent)

			env.OnDriverLateInit("DIT_STARTUP")
			assert.same({ { rid = "l1", on = "true", brightness = "40", rate = "1000" } }, sets(c4))
			assert.equal("Restored to 40 %", fake.last_action(env))
		end)

		it("drops a stored value that is not a saved level, with a warning, and restores nothing", function()
			local lines = {}
			log.sink = function(line) lines[#lines + 1] = line end
			local junk = { "40", { level = 40 }, { level = 140, target = 170 }, { level = 40, target = 0 } }
			for _, value in ipairs(junk) do
				local env, c4 = light_at(70, { saved_level = value })
				assert.is_nil(c4.persist.saved_level)
				restore(env, "1000")
				assert.equal(0, #sets(c4))
				assert.equal("Nothing to restore", fake.last_action(env))
			end
			local warned = 0
			for _, line in ipairs(lines) do
				if line:find("^%[WARN%] Hue Light: stored saved_level is not a saved level") then warned = warned + 1 end
			end
			assert.equal(#junk, warned)
		end)
	end)

	describe("on a device that cannot be driven", function()
		it("a gone light refuses both and keeps the saved level until it is linked again", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			report(env, 70)
			configure(env, { state = "gone" })
			c4.sent = {}
			raise(env, "30", "1000")
			assert.equal("Not raised: gone from the Hue bridge; Link or Forget Device", fake.last_action(env))
			restore(env, "1000")
			assert.equal("Not restored: gone from the Hue bridge; Link or Forget Device (saved 40 % kept)",
				fake.last_action(env))
			assert.equal(0, #sets(c4))
			assert.same({ 40, 70 }, stored(c4))

			configure(env, { state = "linked" })
			restore(env, "1000")
			assert.equal("40", sets(c4)[1].brightness)
			assert.equal("Restored to 40 %", fake.last_action(env))
		end)

		it("an unbound light refuses both and keeps the saved level", function()
			local env, c4 = light_at(40)
			raise(env, "30", "1000")
			c4.bindings = {}
			env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
			c4.sent = {}
			raise(env, "30", "1000")
			assert.equal("Not raised: not bound to a Hue Bridge", fake.last_action(env))
			restore(env, "1000")
			assert.equal("Not restored: not bound to a Hue Bridge (saved 40 % kept)", fake.last_action(env))
			assert.equal(0, #sets(c4))
			assert.same({ 40, 70 }, stored(c4))
		end)

		it("a forgotten light and one the bridge has not assigned a Hue light refuse with their reason", function()
			local env, c4 = light_at(40)
			env.ExecuteCommand("HUE_FORGOTTEN", { rid = "l1", name = "Desk" })
			raise(env, "30", "1000")
			assert.equal("Not raised: forgotten by the bridge; delete this device, or bind it again and use "
				.. "Link Device on the Hue Bridge", fake.last_action(env))
			assert.equal(0, #sets(c4))

			env, c4 = load_light(nil, { rid = false })
			raise(env, "30", "1000")
			assert.equal("Not raised: waiting for the bridge to assign a Hue light (use Link Device on the Hue Bridge)",
				fake.last_action(env))
			assert.equal(0, #sets(c4))
		end)
	end)

	describe("zone and room lights", function()
		it("raise and restore a zone's grouped_light as a light's, and name the zone light", function()
			local env, c4 = load_light(nil, { rid = ZONE_RID })
			configure(env, nil, ZONE)
			c4.sent = {}
			raise(env, "30", "1000")
			assert.equal("Not raised: the zone light's level is not known yet", fake.last_action(env))

			report(env, 40, ZONE_RID)
			raise(env, "30", "1000")
			assert.same({ { rid = ZONE_RID, on = "true", brightness = "70", rate = "1000" } }, sets(c4))
			assert.equal("Raised from 40 % to 70 % (saved 40 %)", fake.last_action(env))
			report(env, 70, ZONE_RID)
			restore(env, "1000")
			assert.same({ rid = ZONE_RID, on = "true", brightness = "40", rate = "1000" }, sets(c4)[2])
			assert.equal("Restored to 40 %", fake.last_action(env))

			configure(env, { no_lights = "true", light_count = "0" }, ZONE)
			raise(env, "30", "1000")
			assert.equal("Not raised: Hue zone Bedside Lights has no lights; nothing to control", fake.last_action(env))
			assert.equal(2, #sets(c4))
		end)

		-- #657: the bridge averages the lamps, and one of them can stay at a
		-- level it passed during the driver's own fade for up to two minutes.
		describe("one lamp reported mid-fade (#657)", function()
			local function zone_at(level)
				local env, c4 = load_light(nil, { rid = ZONE_RID })
				configure(env, nil, ZONE)
				report(env, level, ZONE_RID)
				c4.sent = {}
				return env, c4
			end

			it("a Restore after it still puts the light back (the house, 17:57)", function()
				local env, c4 = zone_at(0)
				raise(env, "20", "1500")
				c4.advance(1497)
				report(env, 20.16, ZONE_RID)
				c4.advance(178)
				report(env, 17, ZONE_RID)
				local changed = notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")
				assert.same(17, changed[#changed].LIGHT_BRIGHTNESS_CURRENT, "the tile shows what the bridge says")
				c4.advance(4228)
				restore(env, "1000")
				assert.equal("Restored to off", fake.last_action(env))
				assert.equal("false", sets(c4)[2].on)
			end)

			it("a Raise after a Restore to off saves off (the house, 16:38)", function()
				local env, c4 = zone_at(0)
				raise(env, "20", "1500")
				c4.advance(1600)
				report(env, 20.16, ZONE_RID)
				c4.advance(17400)
				restore(env, "1000")
				c4.advance(1180)
				report(env, 0, ZONE_RID)
				c4.advance(111)
				report(env, 17, ZONE_RID)
				c4.advance(1276)
				raise(env, "20", "1500")
				assert.equal("Raised from off to 20 % (saved off)", fake.last_action(env))
				assert.equal("20", sets(c4)[3].brightness)
			end)

			it("counts for a report during the ramp too, and after the bridge corrects it", function()
				local env, c4 = zone_at(0)
				raise(env, "20", "1500")
				c4.advance(1000)
				report(env, 9, ZONE_RID)
				c4.advance(6000)
				report(env, 20.16, ZONE_RID)
				restore(env, "1000")
				assert.equal("Restored to off", fake.last_action(env))
			end)

			it("a level outside the fade, one after the window and a later one are somebody's change", function()
				local function refused(run)
					local env, c4 = zone_at(20)
					raise(env, "40", "1000")
					run(env, c4)
					restore(env, "1000")
					return fake.last_action(env):match("changed to (%d+) %%")
				end
				assert.equal("80", refused(function(env, c4)
					c4.advance(1100)
					report(env, 80, ZONE_RID)
				end))
				assert.equal("40", refused(function(env, c4)
					c4.advance(1100)
					report(env, 60, ZONE_RID)
					c4.advance(3000)
					report(env, 40, ZONE_RID)
				end))
				assert.equal("30", refused(function(env, c4)
					c4.advance(1100)
					report(env, 50, ZONE_RID) -- caught mid-fade
					c4.advance(10000)
					report(env, 30, ZONE_RID)
				end))
			end)

			it("switching off in the window is somebody's change", function()
				local env, c4 = zone_at(20)
				raise(env, "40", "1000")
				c4.advance(1100)
				report(env, 60, ZONE_RID)
				c4.advance(500)
				report(env, 0, ZONE_RID)
				restore(env, "1000")
				assert.equal("Not restored: turned off since the raise; saved level forgotten", fake.last_action(env))
			end)

			it("a tap stop's level is a change, though it lies inside the fade", function()
				local env, c4 = zone_at(20)
				raise(env, "40", "2000")
				c4.advance(1000)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				report(env, 40, ZONE_RID)
				restore(env, "1000")
				assert.equal("Not restored: changed to 40 % since the raise; saved level forgotten",
					fake.last_action(env))
			end)

			it("a single light's level inside the fade is still a change", function()
				local env, c4 = light_at(20)
				raise(env, "40", "1000")
				c4.advance(1100)
				report(env, 50)
				restore(env, "1000")
				assert.equal("Not restored: changed to 50 % since the raise; saved level forgotten",
					fake.last_action(env))
			end)
		end)
	end)
end)
