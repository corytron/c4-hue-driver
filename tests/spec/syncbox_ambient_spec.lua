-- syncbox/ambient.lua (#613, docs/syncbox-restore-design.md 2.6 source 1, 2.9, 5.8b, 6.2 N, DD24,
-- RC122 to RC128): the Control4 wall device's ambient light sensor, read by the sync box. The module
-- runs on the fake runtime of tests/helpers/fake_c4.lua: its default DriverWorks calls (GetTime,
-- GetDeviceID, GetBoundProviderDevice, Bind, Unbind, PersistGetValue and PersistSetValue) are the
-- fake's, and its re-bind timer goes through a copy of the sync box driver's own arm and disarm
-- (named one-shot timers in st.timers, src/hue_syncbox/driver.lua). A binding the dealer made in
-- Composer is a c4:Bind before the module starts, plus the OnBindingChanged Director sends for it.
-- Placeholders only: device 91 is the wall device, 92 another one.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")

local KEYPAD, OTHER = 91, 92
local S, H = 1000, 3600 * 1000

local function capture_log()
	local lines = {}
	local function sink(level)
		return function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			lines[#lines + 1] = level .. " " .. (ok and msg or tostring(fmt))
		end
	end
	return { lines = lines, debug = sink("debug"), info = sink("info"), warn = sink("warn"), error = sink("error"),
		always = sink("always") }
end

describe("syncbox/ambient.lua (#613)", function()
	local ambient, c4, env, st, log, statuses, ME

	-- The sync box driver's timers: one per name, a new one replacing the old.
	local function disarm(name)
		local t = st.timers[name]
		if t then
			st.timers[name] = nil
			pcall(t.Cancel, t)
		end
	end

	local function arm(name, ms, fn)
		disarm(name)
		local t
		t = C4:SetTimer(math.max(1, math.floor(ms)), function()
			if st.timers[name] == t then
				st.timers[name] = nil
			end
			fn()
		end)
		st.timers[name] = t
	end

	local function new(over)
		local deps = { arm = arm, disarm = disarm, log = log, notify = function(what) statuses[#statuses + 1] = what end }
		for k, v in pairs(over or {}) do
			deps[k] = v
		end
		return ambient.new(deps)
	end

	-- The dealer binds the wall device's output to the connection in Composer.
	local function composer_bind(a, device, output)
		c4:Bind(device, output or 400, ME, 6000, "AMBIENT_LEVEL")
		if a then
			a:binding(6000, "AMBIENT_LEVEL", true, device, output or 400)
		end
	end

	local function composer_unbind(a, device, output)
		c4:Unbind(ME, 6000)
		a:binding(6000, "AMBIENT_LEVEL", false, device or KEYPAD, output or 400)
	end

	local function reading(a, level, group)
		return a:command({ GROUP = group == nil and tostring(KEYPAD) or group, LEVEL = level, TARGET = "1" })
	end

	local function count(name)
		return #c4.calls_to(name)
	end

	local function lines_at(level)
		local out = {}
		for _, line in ipairs(log.lines) do
			if line:sub(1, #level + 1) == level .. " " then
				out[#out + 1] = line
			end
		end
		return out
	end

	-- A module with the wall device bound and settled: past the first message's window.
	local function settled(over)
		local a = new(over)
		composer_bind(a, KEYPAD)
		c4.now_ms = c4.now_ms + 6 * S
		return a
	end

	before_each(function()
		c4, env = fake.install_c4()
		ME = c4.device_id
		st = { timers = {} }
		log = capture_log()
		statuses = {}
		package.loaded["syncbox.ambient"] = nil
		ambient = require("syncbox.ambient")
	end)

	after_each(function()
		package.loaded["syncbox.ambient"] = nil
	end)

	it("keeps the contract's names and numbers", function()
		assert.equal(6000, ambient.BINDING)
		assert.equal("AMBIENT_LEVEL", ambient.CLASS)
		assert.equal("AMBIENT_LIGHT_LEVEL", ambient.COMMAND)
		assert.equal("syncbox_ambient_source", ambient.SOURCE_KEY)
		assert.equal(400, ambient.DEFAULT_SOURCE)
		assert.equal(21600, ambient.DIM_TRUST_S)
		assert.equal(5000, ambient.BIND_SETTLE_MS)
		assert.equal(30000, ambient.REBIND_MS)
		assert.equal(50, ambient.BRIGHT_FROM)
		assert.equal("ambient sensor: no recent reading", ambient.ATTENTION)
	end)

	describe("readings", function()
		it("keeps a reading with the time it arrived", function()
			local a = settled()
			local at = c4.now_ms
			assert.is_true(reading(a, "120"))
			assert.same({ bound = true, device = KEYPAD, level = 120, age_ms = 0, verdict = "bright", threshold = 50,
				rebind = false }, a:status())
			c4.now_ms = c4.now_ms + 1500
			assert.equal(1500, a:status().age_ms)
			assert.equal(at, a.at)
			assert.is_true(reading(a, "7"))
			assert.equal(7, a:status().level)
			assert.equal(0, a:status().age_ms)
		end)

		it("takes the parameters with or without the command's name", function()
			local a = settled()
			assert.is_true(a:command("AMBIENT_LIGHT_LEVEL", { GROUP = "91", LEVEL = "60", TARGET = "2" }))
			assert.equal(60, a:status().level)
			assert.is_false(a:command("SET_LEVEL", { GROUP = "91", LEVEL = "10" }))
			assert.equal(60, a:status().level)
			assert.is_false(a:command(nil))
			assert.is_false(a:command("AMBIENT_LIGHT_LEVEL", "LEVEL=10"))
		end)

		it("ignores the first message after a bind (RC124), and takes the next", function()
			local a = new()
			composer_bind(a, KEYPAD)
			c4.now_ms = c4.now_ms + 100
			assert.is_false(reading(a, "0"))
			assert.is_nil(a:status().level)
			assert.is_nil(a:snapshot())
			c4.now_ms = c4.now_ms + 200
			assert.is_true(reading(a, "30"))
			assert.equal("dim", a:snapshot())
		end)

		it("takes a first message that comes after the settle", function()
			local a = new()
			composer_bind(a, KEYPAD)
			c4.now_ms = c4.now_ms + 5 * S
			assert.is_true(reading(a, "20"))
			assert.equal(20, a:status().level)
		end)

		it("does not let a refused message use up the first message's window", function()
			local a = new()
			composer_bind(a, KEYPAD)
			assert.is_false(reading(a, "80", tostring(OTHER)))
			assert.is_false(reading(a, "0"))
			assert.is_true(reading(a, "80"))
		end)

		it("ignores a reading from another device, and a GROUP that is no device id", function()
			local a = settled()
			for _, group in ipairs({ tostring(OTHER), "abc", "91a", "-91", "91.0", " " }) do
				assert.is_false(reading(a, "120", group), group)
			end
			assert.is_nil(a:status().level)
			assert.is_true(reading(a, "120", " 91 "))
		end)

		it("ignores a LEVEL that is not a whole number from 0 to 255", function()
			local a = settled()
			for _, level in ipairs({ "256", "-1", "12.5", "1e2", "0x10", "", "abc", 7.5, 300, true }) do
				assert.is_false(reading(a, level), tostring(level))
			end
			assert.is_false(a:command({ GROUP = "91" }))
			assert.is_nil(a:status().level)
			assert.is_true(reading(a, "0"))
			assert.is_true(reading(a, "255"))
			assert.is_true(reading(a, " 7 "))
			assert.is_true(reading(a, 9))
			assert.equal(9, a:status().level)
		end)

		it("ignores a reading with no GROUP once the bound device is known (#214)", function()
			local a = settled()
			assert.is_false(a:command({ LEVEL = "120", TARGET = "1" }))
			assert.is_false(reading(a, "120", ""))
			assert.is_nil(a:status().level)
		end)

		it("ignores a GROUP longer than 32 characters, bound or not", function()
			local a = new()
			assert.is_false(reading(a, "120", string.rep("9", 33)))
			composer_bind(a, KEYPAD)
			c4.now_ms = c4.now_ms + 6 * S
			assert.is_false(reading(a, "120", "91" .. string.rep(" ", 31)))
			assert.is_nil(a:status().level)
			assert.matches("no device id", log.lines[#log.lines])
		end)

		it("keeps nothing while no binding is known", function()
			local a = new()
			assert.is_false(reading(a, "120"))
			assert.is_nil(a:snapshot())
			assert.is_nil(a:status().level)
		end)
	end)

	describe("the binding", function()
		it("is asked of Director at late init, so the GROUP check holds from the start", function()
			composer_bind(nil, KEYPAD)
			local asked = {}
			local a = new({ bound_provider = function(device, binding)
				asked[#asked + 1] = { device, binding }
				return C4:GetBoundProviderDevice(device, binding)
			end })
			a:late_init()
			assert.same({ { ME, 6000 } }, asked)
			assert.equal(KEYPAD, a:status().device)
			assert.is_false(a:command({ LEVEL = "120" }))
			assert.is_false(reading(a, "120", tostring(OTHER)))
			assert.is_nil(a:snapshot(), "unknown until the bound device reports")
			assert.is_true(reading(a, "120"))
			assert.equal("bright", a:snapshot())
		end)

		it("reads a table answer from Director when it names one device", function()
			local a = new({ bound_provider = function() return { [KEYPAD] = "Keypad" } end })
			a:late_init()
			assert.equal(KEYPAD, a:status().device)
			a = new({ bound_provider = function() return { [KEYPAD] = "Keypad", [OTHER] = "Other" } end })
			a:late_init()
			assert.is_false(a:status().bound)
			a = new({ bound_provider = function() error("no Director") end })
			a:late_init()
			assert.is_false(a:status().bound)
			assert.equal(1, #lines_at("warn"))
		end)

		it("persists the output the last OnBindingChanged reported, once per change", function()
			local a = new()
			composer_bind(a, KEYPAD, 400)
			assert.same({ device = KEYPAD, binding = 400 }, c4.persist.syncbox_ambient_source)
			assert.equal(1, count("PersistSetValue"))
			a:binding(6000, "AMBIENT_LEVEL", true, KEYPAD, 400)
			assert.equal(1, count("PersistSetValue"))
			a:binding(6000, "AMBIENT_LEVEL", true, KEYPAD, 410)
			assert.same({ device = KEYPAD, binding = 410 }, c4.persist.syncbox_ambient_source)
			assert.equal(2, count("PersistSetValue"))
			-- an unbind keeps it (the re-bind looks at Director first)
			composer_unbind(a, KEYPAD, 410)
			assert.same({ device = KEYPAD, binding = 410 }, c4.persist.syncbox_ambient_source)
		end)

		it("acts only on its own connection", function()
			local a = new()
			assert.is_false(a:binding(1, "HUE_BRIDGE", true, 30, 1))
			assert.is_false(a:binding(5002, "UIBUTTON", true, 30, 1))
			assert.is_false(a:status().bound)
			assert.is_nil(c4.persist.syncbox_ambient_source)
			assert.same({}, statuses)
			assert.is_true(a:binding("6000", "AMBIENT_LEVEL", true, "91", "400"))
			assert.equal(KEYPAD, a:status().device)
		end)

		it("ignores a bind with no device id", function()
			local a = new()
			assert.is_true(a:binding(6000, "AMBIENT_LEVEL", true, nil, 400))
			assert.is_false(a:status().bound)
			assert.is_nil(c4.persist.syncbox_ambient_source)
		end)

		it("forgets the reading at an unbind, at once (RC123)", function()
			local a = settled()
			reading(a, "120")
			assert.equal("bright", a:snapshot())
			composer_unbind(a)
			assert.is_nil(a:snapshot())
			assert.same({ bound = false, threshold = 50, rebind = false }, a:status())
			assert.is_nil(a:attention(), "unbound says nothing")
			assert.is_false(reading(a, "120"))
		end)

		it("forgets another device's reading at a bind, and keeps its own", function()
			local a = settled()
			reading(a, "120")
			a:binding(6000, "AMBIENT_LEVEL", true, KEYPAD, 400)
			assert.equal(120, a:status().level)
			a:binding(6000, "AMBIENT_LEVEL", true, OTHER, 400)
			assert.is_nil(a:status().level)
			assert.equal(OTHER, a:status().device)
		end)

		it("forgets everything at a driver start: nothing of the reading is persisted (RC126)", function()
			local a = settled()
			reading(a, "120")
			for _, call in ipairs(c4.calls_to("PersistSetValue")) do
				assert.equal("syncbox_ambient_source", call[1])
				assert.same({ device = KEYPAD, binding = 400 }, call[2])
			end
			local again = new()
			again:late_init()
			assert.equal(KEYPAD, again:status().device)
			assert.is_nil(again:status().level)
			assert.is_nil(again:snapshot())
		end)

		it("tells the driver when the Status tail may change", function()
			local a = new()
			composer_bind(a, KEYPAD)
			assert.same({ "status" }, statuses)
			c4.now_ms = c4.now_ms + 6 * S
			reading(a, "120")
			assert.same({ "status", "status" }, statuses)
			reading(a, "130")
			assert.same({ "status", "status" }, statuses, "the verdict did not change")
			reading(a, "10")
			assert.equal(3, #statuses)
			composer_unbind(a)
			assert.equal(4, #statuses)
		end)
	end)

	describe("the verdict", function()
		it("is nil with no binding (RC122)", function()
			local a = new()
			assert.is_nil(a:snapshot())
			assert.is_nil(a:attention())
			assert.is_nil(a:attention(false))
		end)

		it("is bright at and above Ambient Bright From, dim below it", function()
			local a = settled()
			reading(a, "50")
			assert.equal("bright", a:snapshot())
			reading(a, "51")
			assert.equal("bright", a:snapshot())
			reading(a, "49")
			assert.equal("dim", a:snapshot())
			reading(a, "0")
			assert.equal("dim", a:snapshot())
		end)

		it("reads the property at each snapshot, so a change applies to the last reading at once", function()
			local a = settled()
			reading(a, "119")
			env.Properties["Ambient Bright From"] = "120"
			assert.equal("dim", a:snapshot())
			assert.equal(120, a:status().threshold)
			env.Properties["Ambient Bright From"] = "119"
			assert.equal("bright", a:snapshot())
			env.Properties["Ambient Bright From"] = "0"
			reading(a, "0")
			assert.equal("bright", a:snapshot())
			for _, junk in ipairs({ "abc", "300", "-5", "", "12.5" }) do
				env.Properties["Ambient Bright From"] = junk
				assert.equal(50, a:status().threshold, junk)
			end
			local b = settled({ bright_from = function() error("no property") end })
			reading(b, "50")
			assert.equal("bright", b:snapshot())
			b = settled({ bright_from = function() return 200 end })
			reading(b, "150")
			assert.equal("dim", b:snapshot())
		end)

		it("keeps a bright reading however old, and drops a dim one at DIM_TRUST_S (RC126)", function()
			local a = settled()
			reading(a, "200")
			c4.now_ms = c4.now_ms + 7 * 24 * H
			assert.equal("bright", a:snapshot())
			assert.is_nil(a:attention())
			reading(a, "10")
			c4.now_ms = c4.now_ms + 6 * H - 1
			assert.equal("dim", a:snapshot())
			assert.is_nil(a:attention())
			c4.now_ms = c4.now_ms + 1
			assert.is_nil(a:snapshot())
			assert.equal(10, a:status().level, "kept, not forgotten by age")
			assert.equal("ambient sensor: no recent reading", a:attention())
			-- a dim reading that old turns bright again under a lower threshold: the reading itself was kept
			env.Properties["Ambient Bright From"] = "10"
			assert.equal("bright", a:snapshot())
		end)

		it("is the last reading received, whatever came after it is not in it (RC128)", function()
			local a = settled()
			reading(a, "200")
			local snap = a:snapshot()
			reading(a, "3")
			assert.equal("bright", snap)
			assert.equal("dim", a:snapshot())
		end)

		it("snapshot(at) is the last reading received at or before `at`, not one that came later (RC128)", function()
			local a = settled()
			reading(a, "200")
			c4.now_ms = c4.now_ms + 2 * S
			local at = c4.now_ms -- the room's first signal
			c4.now_ms = c4.now_ms + 500
			reading(a, "30") -- the Watch macro's dim, heard before the followed room's settle ends
			c4.now_ms = c4.now_ms + 500
			reading(a, "12")
			c4.now_ms = c4.now_ms + 2 * S -- the room_on goes out now, as of `at`
			assert.equal("bright", a:snapshot(at), "the reading before `at`")
			assert.equal("dim", a:snapshot(), "with no `at`, the newest")
			assert.equal("dim", a:snapshot(c4.now_ms))
			assert.equal("bright", a:snapshot(at + 499))
			assert.equal("dim", a:snapshot(at + 500), "a reading at `at` itself counts")
			-- No reading at or before `at`: no verdict (the sun decides).
			local b = settled()
			local early = c4.now_ms
			c4.now_ms = c4.now_ms + S
			reading(b, "200")
			assert.is_nil(b:snapshot(early))
			-- An unbind forgets the earlier readings too.
			composer_unbind(a)
			composer_bind(a, KEYPAD)
			assert.is_nil(a:snapshot(at))
		end)
	end)

	describe("the Status tail (2.9)", function()
		it("names a bound sensor that gives no verdict, only", function()
			local a = new()
			assert.is_nil(a:attention())
			composer_bind(a, KEYPAD)
			assert.equal("ambient sensor: no recent reading", a:attention())
			assert.equal("ambient sensor: no recent reading", a:attention(true))
			assert.matches("^ambient sensor: the wall device bound to the box has sent no reading", a:attention(false))
			c4.now_ms = c4.now_ms + 6 * S
			reading(a, "100")
			assert.is_nil(a:attention())
			reading(a, "10")
			assert.is_nil(a:attention())
			composer_unbind(a)
			assert.is_nil(a:attention())
		end)
	end)

	describe("the re-bind after late init (RC125)", function()
		local function binds()
			return c4.calls_to("Bind")
		end

		it("makes the dealer's binding again once, REBIND_MS later, with the persisted output", function()
			composer_bind(nil, KEYPAD, 410)
			c4.persist.syncbox_ambient_source = { device = KEYPAD, binding = 410 }
			local before = #binds()
			local a = new()
			a:late_init()
			assert.is_not_nil(st.timers.ambient_rebind)
			assert.same({ { 30000, false } }, c4.calls_to("SetTimer"))
			assert.is_true(a:status().rebind)
			c4.advance(30000 - 1)
			assert.equal(0, count("Unbind"))
			c4.advance(1)
			assert.same({ { ME, 6000 } }, c4.calls_to("Unbind"))
			assert.equal(before + 1, #binds())
			assert.same({ KEYPAD, 410, ME, 6000, "AMBIENT_LEVEL" }, binds()[#binds()])
			assert.is_nil(st.timers.ambient_rebind)
			assert.is_false(a:status().rebind)
			assert.equal(KEYPAD, c4:GetBoundProviderDevice(ME, 6000))
			assert.matches("made again", lines_at("info")[#lines_at("info")])
			-- the re-bind is a bind: its first message is ignored, the next counts
			assert.is_false(reading(a, "0"))
			assert.is_true(reading(a, "60"))
			assert.equal("bright", a:snapshot())
			c4.advance(10 * 60 * S)
			assert.equal(1, count("Unbind"))
			assert.equal(before + 1, #binds())
			assert.equal(1, count("SetTimer"), "one-shot")
		end)

		it("uses 400 when no output is stored, or one stored for another device", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new()
			a:late_init()
			c4.advance(30000)
			assert.same({ KEYPAD, 400, ME, 6000, "AMBIENT_LEVEL" }, c4.calls_to("Bind")[2])
			c4, env = fake.install_c4()
			ME = c4.device_id
			st = { timers = {} }
			composer_bind(nil, KEYPAD, 400)
			c4.persist.syncbox_ambient_source = { device = OTHER, binding = 410 }
			a = new()
			a:late_init()
			c4.advance(30000)
			assert.same({ KEYPAD, 400, ME, 6000, "AMBIENT_LEVEL" }, c4.calls_to("Bind")[2])
			for _, stored in ipairs({ "410", { device = KEYPAD, binding = "x" }, { binding = 410 }, 410 }) do
				c4, env = fake.install_c4()
				ME = c4.device_id
				st = { timers = {} }
				composer_bind(nil, KEYPAD, 400)
				c4.persist.syncbox_ambient_source = stored
				a = new()
				a:late_init()
				c4.advance(30000)
				assert.same({ KEYPAD, 400, ME, 6000, "AMBIENT_LEVEL" }, c4.calls_to("Bind")[2], tostring(stored))
			end
		end)

		it("arms nothing and binds nothing when the dealer bound no device", function()
			local a = new()
			a:late_init()
			assert.same({}, st.timers)
			assert.equal(0, count("SetTimer"))
			c4.advance(5 * 60 * S)
			assert.equal(0, count("Bind"))
			assert.equal(0, count("Unbind"))
			assert.is_false(a:status().bound)
		end)

		it("binds nothing when the dealer unbound it during the wait", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new()
			a:late_init()
			c4:Unbind(ME, 6000)
			a:binding(6000, "AMBIENT_LEVEL", false, KEYPAD, 400)
			c4.advance(30000)
			assert.equal(1, count("Unbind"), "the dealer's own")
			assert.equal(1, count("Bind"), "the dealer's own")
		end)

		it("never binds another device than Director's", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new()
			a:late_init()
			-- the dealer moves the connection to another device during the wait
			c4:Unbind(ME, 6000)
			c4:Bind(OTHER, 400, ME, 6000, "AMBIENT_LEVEL")
			a:binding(6000, "AMBIENT_LEVEL", true, OTHER, 400)
			c4.advance(30000)
			local last = c4.calls_to("Bind")[#c4.calls_to("Bind")]
			assert.same({ OTHER, 400, ME, 6000, "AMBIENT_LEVEL" }, last)
			for _, call in ipairs(c4.calls_to("Bind")) do
				assert.is_true(call[1] == KEYPAD or call[1] == OTHER)
			end
		end)

		it("says to connect it again in Composer when the binding is not there afterwards", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new({ bind = function() error("refused") end })
			a:late_init()
			c4.advance(30000)
			assert.is_nil(c4:GetBoundProviderDevice(ME, 6000))
			local warns = lines_at("warn")
			assert.equal(2, #warns)
			assert.matches("re%-bind failed", warns[1])
			assert.matches("connect its Ambient Light Level %(Source%) to the box again in Composer", warns[2])
			-- the Status tail keeps saying so until the dealer connects it again
			assert.equal(KEYPAD, a:status().device)
			assert.is_nil(a:snapshot())
			assert.equal("ambient sensor: no recent reading", a:attention())
			composer_bind(a, KEYPAD, 400)
			c4.now_ms = c4.now_ms + 6 * S
			assert.is_true(reading(a, "90"))
			assert.is_nil(a:attention())
		end)

		it("needs the driver's timers: without arm nothing is armed and a warning says so", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new({ arm = false })
			a:late_init()
			assert.equal(0, count("SetTimer"))
			assert.equal(1, #lines_at("warn"))
			assert.equal(KEYPAD, a:status().device)
		end)

		it("is disarmed by stop", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new()
			a:late_init()
			a:stop()
			assert.same({}, st.timers)
			assert.is_false(a:status().rebind)
			c4.advance(60 * S)
			assert.equal(1, count("Bind"), "the dealer's own")
			assert.equal(0, count("Unbind"))
		end)

		it("decides nothing until the light changes: the sun decides meanwhile", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new()
			a:late_init()
			c4.advance(30000)
			c4.advance(H)
			assert.is_nil(a:snapshot())
			assert.equal("ambient sensor: no recent reading", a:attention())
		end)
	end)

	describe("what it never does", function()
		it("adds no variable, sends no GET_AMBIENT_LEVEL and polls nothing", function()
			composer_bind(nil, KEYPAD, 400)
			local a = new()
			a:late_init()
			c4.advance(30000)
			c4.now_ms = c4.now_ms + 6 * S
			reading(a, "40")
			for _ = 1, 20 do
				a:snapshot()
				a:attention()
				a:status()
			end
			c4.advance(24 * H)
			for _, name in ipairs({ "AddVariable", "SetVariable", "SendToDevice", "SendUIRequest",
				"RegisterVariableListener", "SendToProxy" }) do
				assert.equal(0, count(name), name)
			end
			assert.same({ { 30000, false } }, c4.calls_to("SetTimer"))
			local file = assert(io.open("src/hue_syncbox/syncbox/ambient.lua"))
			local code = file:read("*a"):gsub("%-%-[^\n]*", "")
			file:close()
			for _, word in ipairs({ "SetTimer", "SendToDevice", "SendUIRequest", "AddVariable", "GET_AMBIENT_LEVEL",
				"RegisterVariableListener", "type(C4)" }) do
				assert.is_nil(code:find(word, 1, true), word)
			end
		end)
	end)
end)
