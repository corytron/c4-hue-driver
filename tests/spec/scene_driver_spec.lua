-- Hue Scene driver against the fake runtime, with a bridge driver standing
-- behind binding 1 as device 15 (bound with C4:Bind, as Composer or the
-- bridge's Add Scene would), so SendToDevice to it can be asserted on.
-- The contract is docs/scenes-design.md §2 (messages) and §3 (this device),
-- extended by docs/keypad-design.md, docs/scene-dimmer-design.md and
-- docs/smart-scenes-design.md (time-based scenes, at the end).

local fake = require("helpers.fake_c4")
local log = require("common.log")

local BRIDGE_ID = 15
local SCENE_ID = 2061

-- The scene HUE_SCENE_CONFIGURE describes, every value a string as Director hands it over.
local CONFIGURE = { rid = "s1", name = "Relax", group_name = "Kitchen", group_type = "room",
	id_v1 = "/scenes/AbCdEf", auto_dynamic = "false", state = "linked", kind = "scene" }

local LINKED_STATUS = "Hue scene Relax in Kitchen"

-- A time-based scene's configure (over CONFIGURE): "Golden hours 4" in the
-- Downstairs zone, its current slot playing Shine from sunset; no v1 id.
local SMART = { kind = "smart_scene", name = "Golden hours 4", group_name = "Downstairs", group_type = "zone",
	id_v1 = "", slot_name = "Shine", slot_start = "sunset" }

local SMART_STATUS = "Hue time-based scene Golden hours in Downstairs (zone)"

local function quiet()
	log.sink = function() end
end

-- The fake has no C4:SetPropertyAttribs; this one records its calls with the
-- others, so c4.calls_to("SetPropertyAttribs") lists them.
local function stub_attribs(c4)
	c4.SetPropertyAttribs = function(_, name, value)
		table.insert(c4.calls, { name = "SetPropertyAttribs", args = { name, value } })
	end
end

-- The SetPropertyAttribs calls for one property, in order, so the cases of
-- one row ask by name (#469 D12 hid On State Follows too, until 2.0).
local function attribs_of(c4, name)
	local out = {}
	for _, args in ipairs(c4.calls_to("SetPropertyAttribs")) do
		if args[1] == name then out[#out + 1] = args end
	end
	return out
end

-- opts.bind=false leaves the device unbound; opts.rid persists a rid first,
-- opts.name a name and opts.kind a kind, opts.persist any other keys
-- (settings, default rates). Keypad Follows is "This scene" (the on rule
-- these cases pin for the keypad; the tile follows the scene alone in either
-- mode since #469 D1) unless opts.props names it; opts.follow = false leaves
-- it unset (the driver's default, the keypad following the room's lights).
-- Until #469 this was On State Follows, which then chose the tile too.
local function load_scene(opts)
	opts = opts or {}
	local props = {}
	for k, v in pairs(opts.props or {}) do props[k] = v end
	if props["Keypad Follows"] == nil and opts.follow ~= false then
		props["Keypad Follows"] = "This scene"
	end
	local env, c4 = fake.load_driver("hue_scene", props, { device_id = SCENE_ID })
	stub_attribs(c4)
	if opts.bind ~= false then
		c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
	end
	if opts.rid then
		c4.persist.hue_rid = opts.rid
	end
	if opts.name then
		c4.persist.hue_name = opts.name
	end
	if opts.kind then
		c4.persist.hue_kind = opts.kind
	end
	for k, v in pairs(opts.persist or {}) do
		c4.persist[k] = v
	end
	env.OnDriverLateInit("DIT_STARTUP")
	return env, c4
end

local function configure(env, extra)
	local params = {}
	for k, v in pairs(CONFIGURE) do params[k] = v end
	for k, v in pairs(extra or {}) do params[k] = v end
	env.ExecuteCommand("HUE_SCENE_CONFIGURE", params)
end

-- #483 D-1 (common/device.lua): a configure that moves a scene device with a
-- rid to another rid is taken only as the answer to its own hello. The
-- bridge's Link Device sends one by itself: the device leaves it, says hello
-- VERIFY_MS later, and takes the bridge's answer, the same configure.
local VERIFY_MS = 500
local function relink(env, c4, extra)
	configure(env, extra)
	local before = #c4.sent
	assert(c4.fire_timers_of(VERIFY_MS) == 1, "the configure left alone makes the device ask the bridge")
	assert(c4.sent[before + 1] and c4.sent[before + 1].command == "HUE_SCENE_HELLO", "the device says hello")
	configure(env, extra)
end

local function state(env, active, extra)
	local params = { rid = "s1", active = active, reason = "event" }
	for k, v in pairs(extra or {}) do params[k] = v end
	env.ExecuteCommand("HUE_SCENE_STATE", params)
end

-- A configured scene whose status the bridge has reported (inactive unless
-- told otherwise), with the recording cleared.
local function known_scene(active, opts)
	local env, c4 = load_scene(opts or { rid = "s1" })
	configure(env)
	state(env, active or "inactive", { reason = "hello" })
	c4.calls = {}
	c4.sent = {}
	return env, c4
end

-- The same for a time-based scene (SMART): Hue says active or inactive.
local function smart_scene(active)
	local env, c4 = load_scene({ rid = "s1" })
	configure(env, SMART)
	state(env, active or "inactive", { reason = "hello" })
	c4.calls = {}
	c4.sent = {}
	return env, c4
end

-- Fire only the active timers with that delay, as if just that much time had
-- passed for them (c4.fire_timers fires every timer at once). Returns the count.
local function fire(c4, delay)
	local due = {}
	for _, timer in ipairs(c4.active_timers()) do
		if timer.delay == delay then due[#due + 1] = timer end
	end
	for _, timer in ipairs(due) do
		if timer.active then
			timer.active = false
			timer.callback(timer, 0)
		end
	end
	return #due
end

-- The delays of the active timers, smallest first.
local function delays(c4)
	local out = {}
	for _, timer in ipairs(c4.active_timers()) do out[#out + 1] = timer.delay end
	table.sort(out)
	return out
end

-- Params of every SendToProxy to the proxy binding (5001) with that
-- command, in order; the keypad LED messages on the Button Links (200-202)
-- are left out.
local function notifies(c4, command)
	local out = {}
	for _, args in ipairs(c4.calls_to("SendToProxy")) do
		if args[1] == 5001 and args[2] == command then out[#out + 1] = args[3] end
	end
	return out
end

local function last_sent(c4)
	return c4.sent[#c4.sent]
end

-- Every SendToDevice with that command, in order.
local function messages(c4, command)
	local out = {}
	for _, m in ipairs(c4.sent) do
		if m.command == command then out[#out + 1] = m end
	end
	return out
end

-- The fake records three SendToDevice arguments; this keeps all five, as
-- { id, command, params, allow_empty, log_command }, from now on.
local function capture_sends(c4)
	local out = {}
	local original = c4.SendToDevice
	c4.SendToDevice = function(self, id, command, params, allow_empty, log_command)
		out[#out + 1] = { id = id, command = command, params = params,
			allow_empty = allow_empty, log_command = log_command }
		return original(self, id, command, params, allow_empty, log_command)
	end
	return out
end

-- The fake records three SendToProxy arguments; this keeps the message type
-- too, as { binding, command, params, type }, from now on.
local function capture_proxy(c4)
	local out = {}
	local original = c4.SendToProxy
	c4.SendToProxy = function(self, binding, command, params, message_type)
		out[#out + 1] = { binding, command, params, message_type }
		return original(self, binding, command, params, message_type)
	end
	return out
end

-- The captured calls with that command, in order.
local function with_command(captured, command)
	local out = {}
	for _, call in ipairs(captured) do
		if call[2] == command then out[#out + 1] = call end
	end
	return out
end

-- The three MATCH_LED_STATE commands, one per Button Link, for `on`.
local function leds(on)
	return {
		{ 200, "MATCH_LED_STATE", { STATE = on }, "COMMAND" },
		{ 201, "MATCH_LED_STATE", { STATE = on }, "COMMAND" },
		{ 202, "MATCH_LED_STATE", { STATE = on }, "COMMAND" },
	}
end

-- Run `body` with devloop.apply_forwarded replaced by `stub`, on the instance
-- the driver loaded (fake.load_driver reloads common.* per driver, so this
-- must run after the driver is up).
local function with_apply_forwarded(stub, body)
	local devloop = require("common.devloop")
	local original = devloop.apply_forwarded
	devloop.apply_forwarded = stub
	local ok, err = pcall(body)
	devloop.apply_forwarded = original
	assert(ok, err)
end

describe("Hue Scene driver", function()
	before_each(quiet)

	describe("startup and binding", function()
		it("greets the bridge with its persisted rid on late init", function()
			local env, c4 = load_scene({ rid = "s1" })
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO", params = { rid = "s1", device_id = "2061" } } },
				c4.sent)
			assert.equal("s1", env.Properties["Hue Scene ID"])
			assert.equal("Bound; waiting for the bridge", env.Properties["Status"])
			assert.equal("", env.Properties["Online"], "not known until the bridge says")
			assert.equal("1", env.Properties["Driver Version"])
		end)

		it("greets without a rid key when it has none (SendToDevice drops empty values)", function()
			local _, c4 = load_scene()
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO", params = { device_id = "2061" } } }, c4.sent)
		end)

		it("greets with its persisted name too, and shows it before the bridge answers", function()
			local env, c4 = load_scene({ rid = "s1", name = "Relax" })
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO",
				params = { rid = "s1", device_id = "2061", name = "Relax" } } }, c4.sent)
			assert.equal("Relax", env.Properties["Status"])
			assert.equal("Relax", env.Properties["Hue Scene"])
			assert.equal("", env.Properties["Online"], "still not known until the bridge says")
		end)

		it("accepts GetBoundProviderDevice answering with a table of id/name pairs", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			c4.GetBoundProviderDevice = function() return { [BRIDGE_ID] = "Hue Bridge" } end
			env.OnDriverLateInit("DIT_STARTUP")
			assert.equal(BRIDGE_ID, c4.sent[1].id)
		end)

		it("treats GetBoundProviderDevice answering 0 as unbound (OS 3.4.2 with nothing bound)", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			c4.GetBoundProviderDevice = function() return 0 end
			env.OnDriverLateInit("DIT_STARTUP")
			assert.equal(0, #c4.sent)
			assert.equal("Not bound to a Hue Bridge", env.Properties["Status"])
			assert.equal("Offline", env.Properties["Online"])
		end)

		it("stays quiet and says so when no bridge is bound", function()
			local env, c4 = load_scene({ bind = false })
			assert.equal(0, #c4.sent)
			assert.equal("Not bound to a Hue Bridge", env.Properties["Status"])
			assert.equal("Offline", env.Properties["Online"])
			assert.same({ { STATE = false } }, notifies(c4, "ONLINE_CHANGED"))
		end)

		it("re-greets the bridge when binding 1 is bound later, and goes offline when unbound", function()
			local env, c4 = load_scene({ bind = false, rid = "s1" })
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO", params = { rid = "s1", device_id = "2061" } } },
				c4.sent)
			assert.equal("Bound; waiting for the bridge", env.Properties["Status"])

			c4.calls = {}
			c4.bindings = {}
			env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
			assert.same({ { STATE = false } }, notifies(c4, "ONLINE_CHANGED"))
			assert.equal("Not bound to a Hue Bridge", env.Properties["Status"])
			assert.equal("Offline", env.Properties["Online"])
		end)

		it("settles a pending recall when the bridge is unbound, so no fallback fires", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal(1, #c4.active_timers())
			c4.bindings = {}
			env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
			assert.equal(0, #c4.active_timers())
		end)

		it("trusts the device id in the binding notification when the lookup lags behind", function()
			local env, c4 = load_scene({ bind = false, rid = "s1" })
			env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO", params = { rid = "s1", device_id = "2061" } } },
				c4.sent)
		end)

		it("ignores binding changes other than the bridge's", function()
			local env, c4 = load_scene({ rid = "s1" })
			c4.sent = {}
			c4.calls = {}
			env.OnBindingChanged(5001, "LIGHT_V2", true, 99, 1)
			assert.equal(0, #c4.sent)
			assert.equal(0, #c4.calls_to("SendToProxy"))
		end)
	end)

	describe("HUE_SCENE_CONFIGURE", function()
		it("stores the identity, fills the properties and reports online, without any state yet", function()
			local env, c4 = load_scene()
			c4.calls = {}
			configure(env)

			assert.same({ hue_rid = "s1", hue_name = "Relax", hue_kind = "scene", recall_as = "active" }, c4.persist,
				"no keypad_follows_migrated: #469 D12's copy of On State Follows went in 2.0 (#514, O15)")
			assert.equal("#AbCdEf (s1)", env.Properties["Hue Scene ID"], "a rid without dashes is shown whole")
			assert.equal("Relax", env.Properties["Hue Scene"])
			assert.equal("Kitchen", env.Properties["Hue Room"])
			assert.equal(LINKED_STATUS, env.Properties["Status"])
			assert.equal("Online", env.Properties["Online"])

			assert.same({ { brightness_rate_min = 0, brightness_rate_max = 6000000 } },
				notifies(c4, "DYNAMIC_CAPABILITIES_CHANGED"), "only the rate range (#430 D20); the rest is static")
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "state not known yet")
			assert.same({ { STATE = true } }, notifies(c4, "ONLINE_CHANGED"))
		end)

		it("shortens a UUID rid behind the v1 id, and shows the rid alone without one", function()
			local env, c4 = load_scene()
			configure(env, { rid = "0f3a2b1c-1234-5678-9abc-def012345678" })
			assert.equal("#AbCdEf (0f3a2b1c…)", env.Properties["Hue Scene ID"])
			relink(env, c4, { rid = "s1", id_v1 = "" }) -- #483 D-1: through the device's hello
			assert.equal("s1", env.Properties["Hue Scene ID"])
		end)

		it("labels a zone and the bridge home after the lights' wording", function()
			local env = load_scene()
			configure(env, { group_name = "Downstairs", group_type = "zone" })
			assert.equal("Downstairs (zone)", env.Properties["Hue Room"])
			assert.equal("Hue scene Relax in Downstairs (zone)", env.Properties["Status"])
			configure(env, { group_name = "Home", group_type = "bridge_home" })
			assert.equal("Home (bridge home)", env.Properties["Hue Room"])
		end)

		it("reads an absent group as none (SendToDevice drops empty values)", function()
			local env = load_scene()
			configure(env)
			configure(env, { group_name = "", group_type = "" })
			assert.equal("", env.Properties["Hue Room"])
			assert.equal("Hue scene Relax in (no room)", env.Properties["Status"])
		end)

		it("refreshes the persisted name with every configure", function()
			local env, c4 = load_scene()
			configure(env)
			configure(env, { name = "Relax Evening" })
			assert.equal("Relax Evening", c4.persist.hue_name)
			assert.equal("Relax Evening", env.Properties["Hue Scene"])
		end)

		it("re-reports the known status after a re-configure", function()
			local env, c4 = known_scene("static")
			configure(env)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.same({ { STATE = true } }, notifies(c4, "ONLINE_CHANGED"))
		end)

		it("takes a scene offline while the bridge says it is gone, and back when it is linked again", function()
			local env, c4 = known_scene("static")
			configure(env, { state = "gone", gone_since = "1761000000" })
			local expected = "Scene deleted in Hue since " .. os.date("%Y-%m-%d %H:%M", 1761000000)
				.. "; ON does nothing; Link or Forget Device"
			assert.equal(expected, env.Properties["Status"])
			assert.equal("Offline", env.Properties["Online"])
			assert.same({ { STATE = false } }, notifies(c4, "ONLINE_CHANGED"))

			c4.calls = {}
			configure(env, { state = "linked" })
			assert.equal(LINKED_STATUS, env.Properties["Status"])
			assert.equal("Online", env.Properties["Online"])
			assert.same({ { STATE = true } }, notifies(c4, "ONLINE_CHANGED"))
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
		end)

		it("says deleted without a date when the bridge sends none", function()
			local env = known_scene()
			configure(env, { state = "gone" })
			assert.equal("Scene deleted in Hue; ON does nothing; Link or Forget Device", env.Properties["Status"])
		end)

		it("while gone, drops ON with a warning and reports OFF at once, nothing to the bridge", function()
			local lines = {}
			log.sink = function(line) lines[#lines + 1] = line end
			local env, c4 = known_scene("static")
			configure(env, { state = "gone" })
			c4.calls = {}
			c4.sent = {}

			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
			assert.equal(0, #messages(c4, "HUE_SCENE_OFF"))
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
			local warned = false
			for _, line in ipairs(lines) do
				if line:find("^%[WARN%] Hue Scene: ON dropped: scene deleted in Hue") then warned = true end
			end
			assert.is_true(warned)
		end)
	end)

	describe("HUE_SCENE_STATE", function()
		it("maps a first inactive to 0, and static and dynamic_palette to on (100 while no level is known)", function()
			local env, c4 = load_scene()
			configure(env)
			c4.calls = {}
			state(env, "inactive")
			state(env, "dynamic_palette")
			state(env, "static")
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 }, { LIGHT_BRIGHTNESS_CURRENT = 100 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #notifies(c4, "ONLINE_CHANGED"))
		end)

		it("says nothing when the switch position has not changed", function()
			local env, c4 = known_scene("static")
			state(env, "static", { reason = "resync" })
			state(env, "dynamic_palette", { reason = "event" })
			assert.equal(0, #c4.calls_to("SendToProxy"), "static to dynamic is still on")
		end)

		it("reports the first status even when it is inactive", function()
			local env, c4 = load_scene()
			configure(env)
			c4.calls = {}
			state(env, "inactive", { reason = "hello" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("ignores state for another rid", function()
			local env, c4 = known_scene()
			env.ExecuteCommand("HUE_SCENE_STATE", { rid = "other", active = "static" })
			assert.equal(0, #c4.calls_to("SendToProxy"))
		end)

		it("ignores an unknown status value", function()
			local env, c4 = known_scene()
			state(env, "sparkly")
			assert.equal(0, #c4.calls_to("SendToProxy"))
			env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "cache untouched")
		end)
	end)

	describe("ON", function()
		it("acknowledges with CHANGING 0 -> 100, asks the bridge to recall, and falls back to CHANGED 100", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})

			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 0 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ id = BRIDGE_ID, command = "HUE_SCENE_RECALL", params = { rid = "s1", action = "active" } },
				last_sent(c4))
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))

			local timers = c4.active_timers()
			assert.equal(1, #timers)
			assert.equal(2000, timers[1].delay, "2 s fallback")
			c4.fire_timers()
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
		end)

		it("lets the bridge's STATE send CHANGED and cancel the fallback", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			state(env, "static", { reason = "recall" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
			assert.equal(0, c4.fire_timers())
			assert.equal(1, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "no second CHANGED")
		end)

		it("always answers a CHANGING with a CHANGED, even when the status did not change", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "ON", {})
			state(env, "static", { reason = "recall" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("closes the transaction with whatever the bridge reports, inactive included", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			state(env, "inactive", { reason = "event" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
		end)

		it("corrects the proxy when a later report contradicts an assumed recall", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			c4.fire_timers()
			state(env, "inactive", { reason = "resync" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 }, { LIGHT_BRIGHTNESS_CURRENT = 0 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("sends the ramp as the recall's duration in ms, only when there is one", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "100", RATE = "1500" })
			assert.same({ rid = "s1", action = "active", duration = "1500" }, last_sent(c4).params)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 1500 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "100", RATE = "0" })
			assert.is_nil(last_sent(c4).params.duration)
		end)

		it("re-arms the fallback when a second ON follows before the first settles", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal(1, #c4.active_timers())
			assert.equal(2, #messages(c4, "HUE_SCENE_RECALL"))
			c4.fire_timers()
			assert.equal(1, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("assumes the palette plays when Hue would (auto_dynamic) and TOGGLE then turns it off", function()
			local env, c4 = known_scene()
			configure(env, { auto_dynamic = "true" })
			c4.calls = {}
			env.ReceivedFromProxy(5001, "ON", {})
			c4.fire_timers()
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal("HUE_SCENE_OFF", last_sent(c4).command)
		end)
	end)

	describe("OFF", function()
		it("acknowledges with CHANGING 100 -> 0, asks the bridge for off, and falls back to CHANGED 0", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "OFF", {})

			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100, LIGHT_BRIGHTNESS_TARGET = 0, RATE = 0 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ id = BRIDGE_ID, command = "HUE_SCENE_OFF", params = { rid = "s1" } }, last_sent(c4))
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))

			assert.equal(2000, c4.active_timers()[1].delay)
			c4.fire_timers()
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("carries the ramp in CHANGING and to the bridge as the off's duration (#421 S-D6)", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0", RATE = "3000" })
			assert.equal(3000, notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")[1].RATE)
			assert.same({ rid = "s1", duration = "3000" }, last_sent(c4).params)
		end)

		it("lets the bridge's STATE inactive settle it", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "OFF", {})
			state(env, "inactive", { reason = "recall" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
		end)
	end)

	describe("TOGGLE, SET_BRIGHTNESS_TARGET, SET_LEVEL and RAMP_TO_LEVEL", function()
		it("toggles from the cached status: on goes off, off and unknown go on", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal("HUE_SCENE_OFF", last_sent(c4).command)
			state(env, "inactive")
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal("HUE_SCENE_RECALL", last_sent(c4).command)

			env, c4 = load_scene({ rid = "s1" })
			configure(env)
			c4.sent = {}
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal("HUE_SCENE_RECALL", last_sent(c4).command, "unknown status toggles on")
		end)

		it("toggles against a pending target, so two quick presses end up off", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.same({ "HUE_SCENE_RECALL", "HUE_SCENE_OFF" }, { c4.sent[1].command, c4.sent[2].command })
			assert.equal(1, #c4.active_timers(), "the second target replaced the first's fallback")
		end)

		it("maps SET_LEVEL and RAMP_TO_LEVEL onto the slider's path: LEVEL is the target, TIME the rate", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "SET_LEVEL", { LEVEL = "50", TIME = "2000" })
			assert.same({ rid = "s1", action = "active", brightness = "50", duration = "2000" }, last_sent(c4).params)
			state(env, "static", { reason = "recall" })
			c4.advance(2000) -- the recall's ramp ends; its status comes out then (#421 D10)
			env.ReceivedFromProxy(5001, "RAMP_TO_LEVEL", { LEVEL = "30", TIME = "4000" })
			assert.same({ id = BRIDGE_ID, command = "HUE_SCENE_LEVEL",
				params = { rid = "s1", device_id = "2061", level = "30", rate = "4000" } }, last_sent(c4))
			env.ReceivedFromProxy(5001, "SET_LEVEL", { LEVEL = "0", TIME = "0" })
			assert.equal("HUE_SCENE_OFF", last_sent(c4).command)
			assert.same({
				{ LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 50, RATE = 2000 },
				{ LIGHT_BRIGHTNESS_CURRENT = 50, LIGHT_BRIGHTNESS_TARGET = 30, RATE = 4000 },
				{ LIGHT_BRIGHTNESS_CURRENT = 50, LIGHT_BRIGHTNESS_TARGET = 0, RATE = 0 },
			}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
		end)

		it("ignores a target command without a target", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { RATE = "0" })
			assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
			assert.equal(0, #messages(c4, "HUE_SCENE_OFF"))
			assert.equal(0, #c4.calls_to("SendToProxy"))
		end)
	end)

	describe("Recall As", function()
		it("maps the three choices to Hue's recall actions", function()
			local env, c4 = known_scene(nil, { rid = "s1", props = { ["Recall As"] = "Static" } })
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal("static", last_sent(c4).params.action)

			env, c4 = known_scene(nil, { rid = "s1", props = { ["Recall As"] = "Dynamic" } })
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal("dynamic_palette", last_sent(c4).params.action)

			env, c4 = known_scene(nil, { rid = "s1", props = { ["Recall As"] = "As set in Hue" } })
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal("active", last_sent(c4).params.action)
		end)

		it("follows a change made in Composer and persists the action", function()
			local env, c4 = known_scene()
			assert.equal("active", c4.persist.recall_as, "the default, persisted at late init")
			env.Properties["Recall As"] = "Dynamic"
			env.OnPropertyChanged("Recall As")
			assert.equal("dynamic_palette", c4.persist.recall_as)
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal("dynamic_palette", last_sent(c4).params.action)
			c4.fire_timers()
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal("HUE_SCENE_OFF", last_sent(c4).command, "an assumed dynamic recall counts as on")
		end)

		it("falls back to Hue's own choice for a value it does not know", function()
			local env, c4 = known_scene()
			env.Properties["Recall As"] = "Sparkly"
			env.OnPropertyChanged("Recall As")
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal("active", last_sent(c4).params.action)
			assert.equal("active", c4.persist.recall_as)
		end)

		it("is declared as a list defaulting to Hue's own choice", function()
			local props = fake.declared_properties("hue_scene")
			assert.equal("As set in Hue", props["Recall As"])
		end)
	end)

	describe("SET_BRIGHTNESS_STOP", function()
		it("settles a pending recall by reporting the cached status, and cancels the fallback", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal(1, #c4.active_timers())
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
			assert.equal(0, c4.fire_timers())
			assert.equal(1, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "no second CHANGED")
			assert.equal(1, #c4.sent, "nothing more goes to the bridge")
		end)

		it("assumes the target when nothing is cached yet, so the proxy never waits on a CHANGING", function()
			local env, c4 = load_scene({ rid = "s1" })
			configure(env)
			c4.calls = {}
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
		end)

		it("reports the cached status even with no transition in progress", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.sent)
		end)

		it("accepts STOP_SCENE_RAMP as a brightness stop", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "OFF", {})
			env.ReceivedFromProxy(5001, "STOP_SCENE_RAMP", {})
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #c4.active_timers())
		end)
	end)

	describe("SYNCHRONIZE", function()
		it("replays online and the cached status", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
			local calls = c4.calls_to("SendToProxy")
			assert.equal(2, #calls)
			assert.same({ "ONLINE_CHANGED", { STATE = true } }, { calls[1][2], calls[1][3] })
			assert.same({ "LIGHT_BRIGHTNESS_CHANGED", { LIGHT_BRIGHTNESS_CURRENT = 100 } }, { calls[2][2], calls[2][3] })
		end)

		it("replays only what is known", function()
			local env, c4 = load_scene({ rid = "s1" })
			c4.calls = {}
			env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
			assert.same({ { STATE = true } }, notifies(c4, "ONLINE_CHANGED"))
			assert.equal(1, #c4.calls_to("SendToProxy"))
		end)
	end)

	describe("HUE_SCENE_FORGOTTEN", function()
		local FORGOTTEN = "Forgotten by the bridge (was Hue scene Relax). "
			.. "Delete this device, or bind it again and use Link Device on the Hue Bridge"

		it("explains in Status, goes offline and drops proxy commands", function()
			local env, c4 = known_scene("static")
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "s1", name = "Relax" })
			assert.equal(FORGOTTEN, env.Properties["Status"])
			assert.equal("Offline", env.Properties["Online"])
			assert.equal("Forgotten by the bridge", fake.last_action(env))
			assert.same({ { STATE = false } }, notifies(c4, "ONLINE_CHANGED"))

			c4.calls = {}
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "OFF", {})
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
			assert.equal(0, #messages(c4, "HUE_SCENE_OFF"))
			assert.equal(0, #c4.calls_to("SendToProxy"), "not even CHANGING")
			assert.equal(0, #c4.active_timers())
			assert.equal(FORGOTTEN, env.Properties["Status"])
			assert.same({ hue_rid = "s1", hue_name = "Relax", hue_kind = "scene", recall_as = "active", held_on = true },
				c4.persist, "the identity stays, so binding the device again lets the bridge adopt it")
		end)

		it("names the scene from its own state when the message carries no name", function()
			local env = known_scene()
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "s1" })
			assert.equal(FORGOTTEN, env.Properties["Status"])
		end)

		it("keeps the forgotten text when the bridge then unbinds it", function()
			local env, c4 = known_scene()
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "s1", name = "Relax" })
			c4.bindings = {}
			env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
			assert.equal(FORGOTTEN, env.Properties["Status"])
			assert.equal("Offline", env.Properties["Online"])
		end)

		it("is cleared by the next HUE_SCENE_CONFIGURE", function()
			local env, c4 = known_scene()
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "s1", name = "Relax" })
			c4.calls = {}
			configure(env)
			assert.equal(LINKED_STATUS, env.Properties["Status"])
			assert.equal("Online", env.Properties["Online"])
			assert.same({ { STATE = true } }, notifies(c4, "ONLINE_CHANGED"))
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
		end)

		it("settles a pending recall so no fallback fires afterwards", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal(1, #c4.active_timers())
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "s1", name = "Relax" })
			assert.equal(0, #c4.active_timers())
		end)

		it("ignores a forgotten for another rid", function()
			local env, c4 = known_scene()
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "other", name = "Bright" })
			assert.equal(LINKED_STATUS, env.Properties["Status"])
			assert.equal(0, #c4.calls_to("SendToProxy"))
		end)
	end)

	describe("before late init", function()
		it("buffers CONFIGURE, STATE and FORGOTTEN and applies them in order from OnDriverLateInit", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			configure(env)
			state(env, "inactive", { reason = "resync" })
			state(env, "static")
			assert.equal(0, #c4.calls_to("UpdateProperty"), "nothing touches Director before late init")
			assert.equal(0, #c4.calls_to("SendToProxy"))
			assert.equal(0, #c4.calls_to("PersistSetValue"))
			assert.equal(0, #c4.sent)

			env.OnDriverLateInit("DIT_STARTUP")
			assert.equal(LINKED_STATUS, env.Properties["Status"])
			assert.equal("s1", c4.persist.hue_rid)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 }, { LIGHT_BRIGHTNESS_CURRENT = 100 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "both states, in arrival order")
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO",
				params = { rid = "s1", device_id = "2061", name = "Relax", kind = "scene" } } }, c4.sent,
				"the hello carries the identity the buffered configure delivered")
			local online = notifies(c4, "ONLINE_CHANGED")
			assert.same({ STATE = true }, online[#online])
		end)

		it("applies a buffered FORGOTTEN after the configure that preceded it", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			configure(env)
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "s1", name = "Relax" })
			env.OnDriverLateInit("DIT_STARTUP")
			assert.truthy(env.Properties["Status"]:find("^Forgotten by the bridge %(was Hue scene Relax%)"))
			assert.equal("Offline", env.Properties["Online"])
		end)

		it("handles messages at once after late init, and again after a dev reload's late init", function()
			local env, c4 = load_scene({ rid = "s1" })
			configure(env)
			assert.equal(LINKED_STATUS, env.Properties["Status"])
			env.OnDriverLateInit("DIT_STARTUP") -- the dev loop re-runs the entry points after a reload
			c4.calls = {}
			state(env, "static")
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		-- docs/review-leftovers-design.md #49: the bridge's Add Scene binds a
		-- device it has just created, so OnBindingChanged can come before late init.
		it("holds a bridge binding that arrives before late init and greets through it once late init has run", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			stub_attribs(c4)
			c4.persist.hue_rid = "s1"
			env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
			assert.equal(0, #c4.calls_to("UpdateProperty"), "nothing touches Director before late init")
			assert.equal(0, #c4.calls_to("SendToProxy"))
			assert.equal(0, #c4.sent)

			-- Director's lookup does not show the binding yet at late init.
			env.OnDriverLateInit("DIT_STARTUP")
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO", params = { rid = "s1", device_id = "2061" } } },
				c4.sent)
			assert.equal("Bound; waiting for the bridge", env.Properties["Status"])
			assert.same({}, delays(c4), "the binding ended the re-checks late init started")
		end)

		it("greets once when late init already sees the binding that arrived before it", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			stub_attribs(c4)
			c4.persist.hue_rid = "s1"
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
			env.OnDriverLateInit("DIT_STARTUP")
			assert.equal(1, #messages(c4, "HUE_SCENE_HELLO"))
			assert.equal("Bound; waiting for the bridge", env.Properties["Status"])
		end)

		it("applies an unbind that arrived before late init after it", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			stub_attribs(c4)
			c4.persist.hue_rid = "s1"
			env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
			assert.equal(0, #c4.calls_to("UpdateProperty"))
			env.OnDriverLateInit("DIT_STARTUP")
			assert.equal("Not bound to a Hue Bridge", env.Properties["Status"])
			assert.equal("Offline", env.Properties["Online"])
			assert.equal(0, #c4.sent)
		end)
	end)

	describe("OnDriverRemovedFromProject", function()
		it("says goodbye to the bound bridge with its rid and device id", function()
			local env, c4 = known_scene()
			env.OnDriverRemovedFromProject()
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_GOODBYE", params = { rid = "s1", device_id = "2061" } } },
				c4.sent)
			env.OnDriverDestroyed("DIT_LOADED")
			assert.equal(0, #c4.active_timers())
		end)

		it("sends only the device id when it never had a rid", function()
			local env, c4 = load_scene()
			c4.sent = {}
			env.OnDriverRemovedFromProject()
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_GOODBYE", params = { device_id = "2061" } } }, c4.sent)
		end)

		it("runs through the fake's Composer delete: goodbye, then destroyed with its timer killed", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			fake.delete_device(SCENE_ID)
			assert.equal(1, #messages(c4, "HUE_SCENE_GOODBYE"))
			assert.equal(0, #c4.active_timers())
			assert.is_nil(fake.project.devices[SCENE_ID])
		end)

		it("stays quiet when no bridge is bound", function()
			local env, c4 = load_scene({ bind = false, rid = "s1" })
			assert.has_no.errors(function() env.OnDriverRemovedFromProject() end)
			assert.equal(0, #c4.sent)
		end)

		it("survives a failing SendToDevice", function()
			local env, c4 = known_scene()
			local original = c4.SendToDevice
			c4.SendToDevice = function(self, id, command, ...)
				if command == "HUE_SCENE_GOODBYE" then error("Director says no") end
				return original(self, id, command, ...)
			end
			assert.has_no.errors(function() env.OnDriverRemovedFromProject() end)
			assert.equal(0, #messages(c4, "HUE_SCENE_GOODBYE"))
		end)

		it("stops the Driver Version looks on destroy", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			stub_attribs(c4)
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			c4.config_info.version = ""
			env.OnDriverLateInit("DIT_STARTUP")
			assert.same({ 5000 }, delays(c4), "the second look")
			env.OnDriverDestroyed("DIT_LOADED")
			assert.same({}, delays(c4))
		end)
	end)

	-- docs/review-leftovers-design.md #49: a command that never reaches the
	-- bridge (SendToDevice raising) closes the proxy's CHANGING with the
	-- unchanged state, and the error is logged.
	describe("a command the bridge never gets", function()
		local SCENE_COMMANDS = { HUE_SCENE_RECALL = true, HUE_SCENE_OFF = true, HUE_SCENE_LEVEL = true,
			HUE_SCENE_DIM = true }

		-- From here on SendToDevice raises for the commands in `which` (every
		-- scene command by default); returns the commands it was asked to send.
		local function failing(c4, which)
			local tried = {}
			local original = c4.SendToDevice
			c4.SendToDevice = function(self, id, command, ...)
				if (which or SCENE_COMMANDS)[command] then
					tried[#tried + 1] = command
					error("Director says no")
				end
				return original(self, id, command, ...)
			end
			return tried
		end

		-- LIGHT_BRIGHTNESS_CURRENT of every CHANGED, in order.
		local function changed(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")) do out[#out + 1] = p.LIGHT_BRIGHTNESS_CURRENT end
			return out
		end

		it("ON closes its CHANGING with the unchanged level, logs, and leaves nothing pending", function()
			local lines = {}
			log.sink = function(line) lines[#lines + 1] = line end
			local env, c4 = known_scene("inactive")
			local tried = failing(c4)
			env.ReceivedFromProxy(5001, "ON", {})
			assert.same({ "HUE_SCENE_RECALL" }, tried)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 0 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ 0 }, changed(c4))
			assert.same({}, delays(c4), "no fallback")
			local logged = false
			for _, line in ipairs(lines) do
				if line:find("^%[ERROR%] Hue Scene: HUE_SCENE_RECALL to the bridge failed: .*Director says no") then
					logged = true
				end
			end
			assert.is_true(logged)
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.same({ "HUE_SCENE_RECALL", "HUE_SCENE_RECALL" }, tried, "still off, so TOGGLE recalls")
		end)

		it("OFF closes with the level the scene shows and keeps it held on", function()
			local env, c4 = known_scene("static")
			local tried = failing(c4)
			env.ReceivedFromProxy(5001, "OFF", {})
			assert.same({ "HUE_SCENE_OFF" }, tried)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100, LIGHT_BRIGHTNESS_TARGET = 0, RATE = 0 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ 100 }, changed(c4))
			assert.is_true(c4.persist.held_on)
			assert.same({}, delays(c4))
			state(env, "inactive", { reason = "event" })
			assert.same({ 100 }, changed(c4), "still held: an inactive report leaves the tile on")
		end)

		it("a slider move closes with the level the scene shows and leaves nothing pending", function()
			local env, c4 = known_scene("static")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", level = "57" })
			c4.calls = {}
			local tried = failing(c4)
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "30", RATE = "500" })
			assert.same({ "HUE_SCENE_LEVEL" }, tried)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 57, LIGHT_BRIGHTNESS_TARGET = 30, RATE = 500 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ 57 }, changed(c4))
			assert.same({ 1000 }, delays(c4), "the level reports' window only, no 1.5 s fallback")
		end)

		it("a hold on a lit scene whose dim fails closes at its level; the release sends no stop", function()
			local env, c4 = known_scene("static")
			local tried = failing(c4)
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers() -- the hold time: the dim up fails
			assert.same({ "HUE_SCENE_DIM" }, tried)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 0 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"), "at the end of the range: no distance left (#243)")
			assert.same({ 100 }, changed(c4))
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			assert.same({ "HUE_SCENE_DIM" }, tried, "no stop for a dim that never started")
			assert.same({ 1000 }, delays(c4), "the click guard alone: the hold's CHANGING is closed already")
		end)

		it("a hold from off whose recall fails leaves the scene off and not held, the LEDs off", function()
			local env, c4 = known_scene("inactive")
			local proxy = capture_proxy(c4)
			local tried = failing(c4)
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers() -- the hold time: the recall at 1 % fails
			assert.same({ "HUE_SCENE_RECALL" }, tried)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 5000 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.same({ 0 }, changed(c4))
			assert.same({}, with_command(proxy, "MATCH_LED_STATE"), "the LEDs never went on")
			assert.is_false(c4.persist.held_on)
			assert.same({}, delays(c4), "no dim 600 ms later")
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			assert.same({ "HUE_SCENE_RECALL" }, tried)
		end)

		it("a hold from off whose later dim fails sends no stop; the level reports close the hold", function()
			local env, c4 = known_scene("inactive")
			local tried = failing(c4, { HUE_SCENE_DIM = true })
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers() -- the hold time: the recall at 1 % goes out
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
			c4.fire_timers() -- 600 ms later: the dim up fails
			assert.same({ "HUE_SCENE_DIM" }, tried)
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = "1" })
			assert.same({ 1 }, changed(c4))
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			assert.same({ "HUE_SCENE_DIM" }, tried, "no stop for a dim that never started")
		end)

		it("a time-based scene whose start fails closes at 0 with nothing to follow", function()
			local env, c4 = smart_scene("inactive")
			local tried = failing(c4)
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "800" })
			assert.same({ "HUE_SCENE_RECALL" }, tried)
			assert.same({ 0 }, changed(c4))
			assert.same({}, delays(c4), "no fallback, nothing to follow")
		end)

		it("a time-based scene's level that cannot follow its start closes with the look the slot has", function()
			local env, c4 = smart_scene("inactive")
			local tried = failing(c4, { HUE_SCENE_LEVEL = true })
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "800" })
			state(env, "active", { reason = "event" })
			assert.same({}, changed(c4), "the move is to close the transaction")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = "100" })
			assert.same({ "HUE_SCENE_LEVEL" }, tried)
			assert.same({ 100 }, changed(c4))
			assert.same({}, delays(c4))
		end)
	end)

	-- No actions since 1.2 (#334, docs/simplify-actions-design.md §1.2, D3).
	-- The hidden aliases Adopt Hue Name and Forget This Scene answered until
	-- 2.0 (§3.3); 2.0 removed them as announced (#514, O15).
	describe("the hidden aliases are gone (2.0, #514, O15)", function()
		local OLD = { "Adopt Hue Name", "Forget This Scene" }

		it("Adopt Hue Name and Forget This Scene do nothing, by LUA_ACTION or by name", function()
			local env, c4 = known_scene()
			env.Properties["Last Action"] = ""
			for _, old in ipairs(OLD) do
				env.ExecuteCommand("LUA_ACTION", { ACTION = old })
				env.ExecuteCommand(old, {})
				env.ExecuteCommand((old:gsub(" ", "_")), {})
			end
			assert.same({}, c4.calls_to("RenameDevice"), "until 2.0 Adopt Hue Name renamed the proxy")
			assert.same({}, c4.sent, "until 2.0 Forget This Scene sent HUE_SCENE_FORGET")
			assert.equal("", env.Properties["Last Action"])
			assert.equal(LINKED_STATUS, env.Properties["Status"])
		end)

		it("leave only the dispatcher's debug line for an unknown command", function()
			local env = known_scene()
			local lines = {}
			log.set_debug(true)
			log.sink = function(line) lines[#lines + 1] = line end
			for _, old in ipairs(OLD) do
				env.ExecuteCommand("LUA_ACTION", { ACTION = old })
			end
			log.set_debug(false)
			quiet()
			local text = table.concat(lines, "\n")
			assert.truthy(text:find("no command handler for Adopt_Hue_Name", 1, true), text)
			assert.truthy(text:find("no command handler for Forget_This_Scene", 1, true), text)
			assert.is_nil(text:find("hidden alias", 1, true))
		end)

		it("are named nowhere in driver.xml", function()
			local xml = assert(io.open("src/hue_scene/driver.xml")):read("*a")
			for _, old in ipairs(OLD) do
				assert.is_nil(xml:find(old, 1, true), old)
			end
			assert.is_nil(xml:find("until 2.0", 1, true))
		end)
	end)

	describe("without a bridge or a scene", function()
		it("drops proxy commands and explains in Status when unbound", function()
			local env, c4 = load_scene({ bind = false, rid = "s1" })
			c4.calls = {}
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0", RATE = "0" })
			assert.equal(0, #c4.sent)
			assert.equal(0, #c4.calls_to("SendToProxy"), "not even CHANGING")
			local timers = c4.active_timers()
			assert.equal(1, #timers, "only the binding re-check, no fallback")
			assert.equal(5000, timers[1].delay)
			assert.equal("Not bound to a Hue Bridge", env.Properties["Status"])
		end)

		it("drops proxy commands while bound but not yet assigned a scene", function()
			local env, c4 = load_scene()
			c4.sent = {}
			c4.calls = {}
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal(0, #c4.sent)
			assert.equal(0, #c4.calls_to("SendToProxy"))
			assert.equal("Bound; waiting for the bridge", env.Properties["Status"])
		end)

		it("does not error on unknown proxy commands", function()
			local env = known_scene()
			assert.has_no.errors(function()
				env.ReceivedFromProxy(5001, "SOMETHING_NEW", {})
			end)
		end)
	end)

	describe("driver.xml", function()
		local xml

		setup(function()
			local file = assert(io.open("src/hue_scene/driver.xml"))
			xml = file:read("*a")
			file:close()
		end)

		local function capability(name)
			return xml:match("<" .. name .. ">%s*(%w+)%s*</" .. name .. ">")
		end

		it("is a dimmer on the light_v2 proxy with the brightness-target API", function()
			assert.equal("True", capability("dimmer"))
			assert.equal("True", capability("set_level"))
			assert.equal("True", capability("supports_target"))
			assert.equal("True", capability("supports_brightness_stop"))
			assert.equal("False", capability("supports_color"))
			assert.equal("False", capability("supports_color_correlated_temperature"))
			assert.equal("True", capability("reduced_als_support"))
			assert.equal("False", capability("advanced_scene_support"))
			assert.equal("True", capability("has_leds"))
			assert.equal("False", capability("hide_proxy_properties"), "the proxy's own settings are shown (#59)")
			assert.truthy(xml:find('<proxy proxybindingid="5001" name="Hue Scene" image_source="c4z" '
				.. 'small_image="images/devices_sm/hue_scene_16.png" large_image="images/devices_lg/hue_scene_32.png">'
				.. 'light_v2</proxy>', 1, true))
			assert.truthy(xml:find('<documentation file="www/documentation.html"/>', 1, true))
		end)

		-- docs/turn-on-design.md §7.1 (one reboot for #429, #427, #430): the click rates
		-- shown in Composer (D21), both maxima at common/device.lua's RATE_MAX
		-- (D20), the deprecated flags gone (D22), and no On Mode (D1).
		it("declares click rates and both maxima, no deprecated flags and no On Mode (#430, #429 D1)", function()
			assert.equal("True", capability("click_rates"))
			assert.equal("0", capability("click_rate_min"))
			assert.equal("6000000", capability("click_rate_max"))
			assert.equal("True", capability("hold_rates"))
			assert.equal("1000", capability("hold_rate_min"))
			assert.equal("6000000", capability("hold_rate_max"))
			for _, name in ipairs({ "ramp_level", "on_off", "min_max", "buttons_are_virtual", "fixed_ramp_rate",
				"num_buttons", "supports_default_on", "brightness_on_mode_preset", "brightness_on_mode_previous",
				"color_on_mode_preset", "color_on_mode_previous", "color_on_mode_fade" }) do
				assert.is_nil(capability(name), name)
			end
		end)

		it("names the driver and its minimum OS", function()
			assert.truthy(xml:find("<name>Hue Scene</name>", 1, true))
			assert.truthy(xml:find("<model>Hue Scene (CLIP v2)</model>", 1, true))
			assert.truthy(xml:find("<minimum_os_version>3.3.0</minimum_os_version>", 1, true))
		end)

		it("declares the properties and no actions (1.2, D3: the Hue Bridge has them)", function()
			local props = fake.declared_properties("hue_scene")
			for _, name in ipairs({ "Driver Version", "Status", "Hue Scene", "Hue Room", "Hue Scene ID", "Online",
				"Last Action" }) do
				assert.equal("", props[name], name)
			end
			assert.equal("Off", props["Debug Mode"])
			assert.equal("As set in Hue", props["Recall As"])
			assert.is_nil(xml:find("<action>", 1, true))
			assert.is_nil(xml:find("<actions>", 1, true))
			assert.is_nil(xml:find("<actions/>", 1, true))
		end)

		it("has the light's two connections: the LIGHT_V2 provider and the HUE_BRIDGE consumer", function()
			assert.truthy(xml:find("<id>5001</id>%s*<facing>6</facing>%s*<connectionname>LIGHT</connectionname>"
				.. "%s*<type>2</type>%s*<consumer>False</consumer>"))
			assert.truthy(xml:find("<classname>LIGHT_V2</classname>", 1, true))
			assert.truthy(xml:find("<id>1</id>%s*<facing>6</facing>%s*<connectionname>Hue Bridge</connectionname>"
				.. "%s*<type>1</type>%s*<consumer>True</consumer>"))
			assert.truthy(xml:find("<classname>HUE_BRIDGE</classname>", 1, true))
		end)
	end)

	describe("DEV_RELOAD", function()
		it("hands the bundle to the dev loop when the build has one with apply_forwarded", function()
			local env = known_scene()
			local got
			with_apply_forwarded(function(params) got = params end, function()
				env.ExecuteCommand("DEV_RELOAD", { tree = "scene", version = "7", files = "{}" })
				assert.same({ tree = "scene", version = "7", files = "{}" }, got)
			end)
		end)

		it("ignores another tree's bundle silently", function()
			local env, c4 = known_scene()
			local called = false
			with_apply_forwarded(function() called = true end, function()
				env.ExecuteCommand("DEV_RELOAD", { tree = "light", version = "7", files = "{}" })
			end)
			assert.is_false(called)
			assert.equal(0, #c4.sent, "no HUE_LOG either")
		end)

		it("logs the new version at info after a successful reload, forwarded to the bridge", function()
			local env, c4 = load_scene({ rid = "s1", props = { ["Debug Mode"] = "On" } })
			c4.sent = {}
			with_apply_forwarded(function() return true end, function()
				env.ExecuteCommand("DEV_RELOAD", { version = "7", files = "{}" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_LOG",
					params = { rid = "s1", line = "Hue Scene: scene reloaded to version 7" } } }, c4.sent)
			end)
		end)

		it("warns, forwarded, when the reload fails", function()
			local env, c4 = known_scene()
			with_apply_forwarded(function() return false end, function()
				env.ExecuteCommand("DEV_RELOAD", { tree = "scene", version = "8", files = "{}" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_LOG",
					params = { rid = "s1", line = "[WARN] Hue Scene: scene reload failed; see this scene's Lua output" } } },
					c4.sent)
			end)
		end)
	end)

	-- Dev builds (common/devloop.lua is present here, as in the test tree)
	-- forward the scene's log lines to the bridge as HUE_LOG.
	describe("dev log forwarding", function()
		after_each(function() log.set_debug(false) end)

		it("buffers lines logged before the bridge is known and flushes them after the hello", function()
			local env, c4 = load_scene({ bind = false, rid = "s1", props = { ["Debug Mode"] = "On" } })
			local sends = capture_sends(c4)
			log.info("warming up")
			assert.equal(0, #c4.sent, "nowhere to send yet")

			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
			assert.equal(2, #sends)
			assert.equal("HUE_SCENE_HELLO", sends[1].command)
			assert.same({ id = BRIDGE_ID, command = "HUE_LOG",
				params = { rid = "s1", line = "[INFO] Hue Scene: warming up" },
				allow_empty = false, log_command = false }, sends[2], "allowEmptyValues and logCommand off")
		end)

		it("keeps only the newest 30 lines while the bridge is unknown", function()
			local env, c4 = load_scene({ bind = false, rid = "s1", props = { ["Debug Mode"] = "On" } })
			for i = 1, 35 do
				log.info("line %d", i)
			end
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
			local logs = messages(c4, "HUE_LOG")
			assert.equal(30, #logs)
			assert.equal("[INFO] Hue Scene: line 6", logs[1].params.line)
			assert.equal("[INFO] Hue Scene: line 35", logs[30].params.line)
		end)

		it("never forwards debug lines, buffered or bound", function()
			local env, c4 = load_scene({ bind = false, rid = "s1", props = { ["Debug Mode"] = "On" } })
			log.debug("noise before binding")
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
			log.debug("noise after binding")
			state(env, "static") -- dispatch logs it at debug
			assert.equal(0, #messages(c4, "HUE_LOG"))
			assert.equal(1, #c4.sent, "just the hello")
		end)

		it("sends lines straight through once bound, log.always included, and omits a missing rid", function()
			local _, c4 = known_scene()
			log.warn("something odd")
			log.always("diagnostic")
			assert.same({
				{ id = BRIDGE_ID, command = "HUE_LOG", params = { rid = "s1", line = "[WARN] Hue Scene: something odd" } },
				{ id = BRIDGE_ID, command = "HUE_LOG", params = { rid = "s1", line = "Hue Scene: diagnostic" } },
			}, c4.sent)

			_, c4 = load_scene()
			c4.sent = {}
			log.warn("no scene yet")
			assert.same({ { id = BRIDGE_ID, command = "HUE_LOG", params = { line = "[WARN] Hue Scene: no scene yet" } } },
				c4.sent)
		end)

		it("reports a failing HUE_LOG send once, through print, without forwarding the failure", function()
			local printed = {}
			local real_print = print
			_G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
			local ok, err = pcall(function()
				local _, c4 = known_scene()
				local original = c4.SendToDevice
				c4.SendToDevice = function(self, id, command, ...)
					if command == "HUE_LOG" then error("Director says no") end
					return original(self, id, command, ...)
				end
				log.warn("one")
				log.warn("two")
				assert.equal(0, #c4.sent)
				assert.equal(1, #printed)
				assert.truthy(printed[1]:find("log forwarding to the bridge failed", 1, true))
				assert.truthy(printed[1]:find("Director says no", 1, true))
			end)
			_G.print = real_print
			assert(ok, err)
		end)

		it("leaves log.sink alone in a release build (no dev loop module)", function()
			local sink = function() end
			log.sink = sink
			-- A preload loader that fails the way a missing module does.
			package.preload["common.devloop"] = function() error("module 'common.devloop' not found: release build") end
			local ok, err = pcall(function()
				local env, c4 = load_scene({ rid = "s1" })
				assert.equal(sink, log.sink)
				log.warn("stays local")
				assert.equal(0, #messages(c4, "HUE_LOG"))
				env.ExecuteCommand("DEV_RELOAD", { tree = "scene", version = "7", files = "{}" })
				assert.equal(0, #messages(c4, "HUE_LOG"), "a DEV_RELOAD is only warned about locally")
			end)
			package.preload["common.devloop"] = nil
			assert(ok, err)
		end)
	end)

	describe("keypad buttons (BUTTON_ACTION)", function()
		it("top clicks recall, bottom clicks turn off, presses only echo", function()
			local env, c4 = known_scene()
			c4.sent = {}
			c4.calls = {}
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = "0", ACTION = "1" })
			assert.equal(0, #c4.sent)
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = "0", ACTION = "2" })
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
			c4.advance(3000) -- the tap's fade has run its time (#421 S-D1): the next tap is no stop
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = "1", ACTION = "2" })
			assert.equal(1, #messages(c4, "HUE_SCENE_OFF"))
			assert.equal(3, #notifies(c4, "BUTTON_ACTION"))
		end)
	end)

	describe("keypad buttons on the Button Link bindings", function()
		it("clicks on 200 recall, on 201 turn off; a push alone sends nothing", function()
			local env, c4 = known_scene()
			c4.sent = {}
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			assert.equal(0, #c4.sent)
			env.ReceivedFromProxy(200, "DO_CLICK", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
			c4.advance(3000) -- the tap's fade has run its time (#421 S-D1)
			env.ReceivedFromProxy(201, "DO_CLICK", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_OFF"))
			local xml = io.open("src/hue_scene/driver.xml"):read("*a")
			assert.truthy(xml:find("Toggle Button Link", 1, true))
		end)
	end)

	describe("keypad holds (hold to dim)", function()
		local function dims(c4)
			local out = {}
			for _, m in ipairs(messages(c4, "HUE_SCENE_DIM")) do out[#out + 1] = m.params end
			return out
		end

		it("holding top on an active scene dims up over the hold rate; the release stops it", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			assert.equal(0, #c4.sent, "nothing before the hold time")
			assert.same({ 400, 600 }, delays(c4), "the hold time, and the press's tap count window (#432 D6)")
			c4.fire_timers()
			assert.same({ { rid = "s1", device_id = "2061", direction = "up", duration = "5000" } }, dims(c4))
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			assert.same({ rid = "s1", device_id = "2061", direction = "stop" }, dims(c4)[2])
			assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
			assert.equal(0, #messages(c4, "HUE_SCENE_OFF"))
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "it was on and stays on")
		end)

		-- #649 (the house, 2026-12-19: an APD keypad's top tap left this kind of
		-- scene at about 1 %): the keypad's click after the hold time is a tap.
		it("a link click after the hold time, with no release before it, recalls the scene as a tap (#649)", function()
			local env, c4 = known_scene()
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers() -- the hold time: the recall at 1 %
			env.ReceivedFromProxy(200, "DO_CLICK", {})
			c4.fire_timers() -- the dim after on was cancelled
			local recalls = messages(c4, "HUE_SCENE_RECALL")
			assert.equal(2, #recalls)
			assert.equal("1", recalls[1].params.brightness)
			assert.same({ rid = "s1", action = "active", duration = "3000", urgent = "true" }, recalls[2].params,
				"as a tap from off: the whole recall over the click rate")
			assert.equal(0, #dims(c4))
		end)

		it("holding bottom (proxy route) dims down over the hold-down rate set through the proxy, persisted", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "SET_HOLD_RATE_DOWN", { RATE = "3000" })
			assert.equal(3000, c4.persist.hold_rate_down)
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = "1", ACTION = "1" })
			c4.fire_timers()
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = "1", ACTION = "0" })
			assert.same({
				{ rid = "s1", device_id = "2061", direction = "down", duration = "3000" },
				{ rid = "s1", device_id = "2061", direction = "stop" },
			}, dims(c4))
			assert.same({ { BUTTON_ID = 1, ACTION = 1 }, { BUTTON_ID = 1, ACTION = 0 } }, notifies(c4, "BUTTON_ACTION"))
		end)

		-- Issue #234: common/device.lua dropped such a value without an answer.
		it("answers a hold rate that is not a number with the rate kept, and holds at that rate (#234)", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "SET_HOLD_RATE_DOWN", { RATE = "3000" })
			c4.calls = {}
			env.ReceivedFromProxy(5001, "SET_HOLD_RATE_DOWN", { RATE = "slow" })
			assert.same({ "3000" }, notifies(c4, "HOLD_RATE_DOWN"), "Composer shows the rate in use again")
			assert.equal(3000, c4.persist.hold_rate_down)
			env.ReceivedFromProxy(201, "DO_PUSH", {})
			c4.fire_timers() -- the hold time
			assert.same({ rid = "s1", device_id = "2061", direction = "down", duration = "3000" }, dims(c4)[1])
		end)

		it("reads persisted hold rates at late init; toggle held while on dims down, while off up", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			c4.persist.hue_rid = "s1"
			c4.persist.hold_rate_up = 7000
			c4.persist.hold_rate_down = 2000
			env.OnDriverLateInit("DIT_STARTUP")
			configure(env)
			state(env, "static")
			c4.sent = {}
			env.ReceivedFromProxy(202, "DO_PUSH", {})
			c4.fire_timers()
			env.ReceivedFromProxy(202, "DO_RELEASE", {})
			assert.same({ direction = "down", duration = "2000" },
				{ direction = dims(c4)[1].direction, duration = dims(c4)[1].duration })
			env.ReceivedFromProxy(5001, "SET_HOLD_RATE_UP", { RATE = "8000" })
			assert.equal(8000, c4.persist.hold_rate_up)
		end)

		it("holding top while off recalls at 1 % at once, then dims up 600 ms later", function()
			local env, c4 = known_scene("inactive")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers() -- the hold time
			assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_RECALL",
				params = { rid = "s1", action = "active", brightness = "1" } } }, c4.sent)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 5000 } },
				notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "the level reports settle it")
			local timers = c4.calls_to("SetTimer")
			assert.same({ 600, false }, timers[#timers])
			assert.equal(0, #dims(c4))
			c4.fire_timers() -- 600 ms later
			assert.same({ { rid = "s1", device_id = "2061", direction = "up", duration = "5000" } }, dims(c4))
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			assert.equal("stop", dims(c4)[2].direction)
		end)

		it("a release before the delayed dim cancels it and sends no stop", function()
			local env, c4 = known_scene("inactive")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers()
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			c4.fire_timers()
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
			assert.equal(0, #dims(c4))
		end)

		it("holding bottom while off sends nothing, nor does the click after it", function()
			local env, c4 = known_scene("inactive")
			env.ReceivedFromProxy(201, "DO_PUSH", {})
			c4.fire_timers()
			env.ReceivedFromProxy(201, "DO_RELEASE", {})
			env.ReceivedFromProxy(201, "DO_CLICK", {})
			assert.same({}, c4.sent)
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("a tap is still a tap: push, release and click recall once, with no dim", function()
			local env, c4 = known_scene("inactive")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			env.ReceivedFromProxy(200, "DO_CLICK", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
			assert.is_nil(messages(c4, "HUE_SCENE_RECALL")[1].params.brightness)
			assert.equal(0, #dims(c4))
		end)

		it("a release-as-click after a hold (proxy route) stops the dim instead of recalling", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = "0", ACTION = "1" })
			c4.fire_timers()
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = "0", ACTION = "2" })
			assert.same({ "up", "stop" }, { dims(c4)[1].direction, dims(c4)[2].direction })
			assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
		end)

		it("ignores a click on the same button within 1 s after a hold's release, not on another", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers()
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			local timers = c4.calls_to("SetTimer")
			assert.same({ 1000, false }, timers[#timers])
			env.ReceivedFromProxy(200, "DO_CLICK", {})
			assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"), "the keypad's click after the hold")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", level = "60" }) -- the hold's end, below 100
			c4.fire_timers() -- 1 s later
			env.ReceivedFromProxy(200, "DO_CLICK", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
		end)

		it("only guards the held button: a bottom tap right after a top hold turns off", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers()
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			env.ReceivedFromProxy(201, "DO_CLICK", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_OFF"))
		end)

		it("does nothing to the bridge while unbound", function()
			local env, c4 = load_scene({ bind = false, rid = "s1" })
			c4.sent = {}
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers()
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			assert.equal(0, #messages(c4, "HUE_SCENE_DIM"))
			assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
		end)

		it("is cancelled on destroy", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			env.OnDriverDestroyed()
			assert.equal(0, #c4.active_timers())
		end)
	end)

	describe("held-on state after a keypad hold-dim", function()
		-- Held up and released on an active scene: dimmed from its own buttons.
		local function dimmed_scene()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers()
			env.ReceivedFromProxy(200, "DO_RELEASE", {})
			c4.fire_timers() -- the click guard runs out
			c4.calls = {}
			c4.sent = {}
			return env, c4
		end

		it("keeps the switch at 100 and the LEDs on when Hue then reports the scene inactive", function()
			local env, c4 = dimmed_scene()
			local proxy = capture_proxy(c4)
			state(env, "inactive")
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(0, #with_command(proxy, "MATCH_LED_STATE"))
			env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 100 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("ends with HUE_SCENE_GROUP on=false: CHANGED 0 and the LEDs off; on=true alone changes nothing", function()
			local env, c4 = dimmed_scene()
			state(env, "inactive")
			local proxy = capture_proxy(c4)
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true" })
			assert.same({}, proxy)
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "false" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.same(leds(false), with_command(proxy, "MATCH_LED_STATE"))
		end)

		it("ends when another scene of the group becomes active", function()
			local env, c4 = dimmed_scene()
			state(env, "inactive")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", other_active = "true" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("ignores HUE_SCENE_GROUP for another rid", function()
			local env, c4 = dimmed_scene()
			state(env, "inactive")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "other", on = "false" })
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("ends with a bottom tap: OFF to the bridge and CHANGED 0 when its fade ends (#421 S-D2)", function()
			local env, c4 = dimmed_scene()
			state(env, "inactive")
			env.ReceivedFromProxy(201, "DO_CLICK", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_OFF"))
			state(env, "inactive")
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "held back while the group fades")
			assert.is_true(c4.persist.held_on, "on until the fade ends")
			c4.advance(3000)
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.is_false(c4.persist.held_on)
		end)

		it("makes TOGGLE turn the scene off although Hue reports it inactive", function()
			local env, c4 = dimmed_scene()
			state(env, "inactive")
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal(1, #messages(c4, "HUE_SCENE_OFF"))
		end)

		it("survives a recall from here: a later inactive report still leaves the tile on", function()
			local env, c4 = dimmed_scene()
			env.ReceivedFromProxy(5001, "ON", {})
			state(env, "static")
			c4.calls = {}
			state(env, "inactive")
			assert.equal(0, #notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.is_true(c4.persist.held_on)
		end)

		it("is buffered before late init like the other bridge messages", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "false" })
			assert.equal(0, #c4.calls_to("SendToProxy"))
			env.OnDriverLateInit("DIT_STARTUP")
		end)
	end)

	describe("keypad LEDs", function()
		it("MATCH_LED_STATE follows the scene on 200, 201 and 202, with BUTTON_INFO to the proxy", function()
			local env, c4 = known_scene("inactive")
			local proxy = capture_proxy(c4)
			state(env, "static")
			assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"))
			assert.same({
				{ 5001, "BUTTON_INFO", { BUTTON_ID = 0, ON_COLOR = "0000ff", OFF_COLOR = "000000",
					CURRENT_COLOR = "0000ff" }, "NOTIFY" },
				{ 5001, "BUTTON_INFO", { BUTTON_ID = 1, ON_COLOR = "000000", OFF_COLOR = "0000ff",
					CURRENT_COLOR = "000000" }, "NOTIFY" },
				{ 5001, "BUTTON_INFO", { BUTTON_ID = 2, ON_COLOR = "0000ff", OFF_COLOR = "000000",
					CURRENT_COLOR = "0000ff" }, "NOTIFY" },
			}, with_command(proxy, "BUTTON_INFO"))
			state(env, "dynamic_palette")
			assert.equal(3, #with_command(proxy, "MATCH_LED_STATE"), "still on: nothing new")
			state(env, "inactive")
			assert.equal(3, #with_command(proxy, "MATCH_LED_STATE"), "held on: an inactive report alone is no flip")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "false" })
			local all = with_command(proxy, "MATCH_LED_STATE")
			assert.same(leds(false), { all[4], all[5], all[6] })
			assert.equal("0000ff", with_command(proxy, "BUTTON_INFO")[5][3].CURRENT_COLOR, "bottom lit while off")
		end)

		it("sends them with the first known status, not before, and again only on a flip", function()
			local env, c4 = load_scene({ rid = "s1" })
			local proxy = capture_proxy(c4)
			configure(env)
			assert.equal(0, #with_command(proxy, "MATCH_LED_STATE"))
			state(env, "inactive")
			assert.same(leds(false), with_command(proxy, "MATCH_LED_STATE"))
			configure(env) -- re-reports the brightness, but the LEDs have not changed
			assert.equal(3, #with_command(proxy, "MATCH_LED_STATE"))
		end)

		it("turns on with a hold from off, before Hue reports anything", function()
			local env, c4 = known_scene("inactive")
			local proxy = capture_proxy(c4)
			env.ReceivedFromProxy(200, "DO_PUSH", {})
			c4.fire_timers()
			assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"))
		end)

		it("resends the state when a keypad is bound to a Button Link", function()
			local env, c4 = known_scene("static")
			local proxy = capture_proxy(c4)
			env.OnBindingChanged(201, "BUTTON_LINK", true, 77, 1)
			assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"))
			env.OnBindingChanged(201, "BUTTON_LINK", false, 77, 1)
			assert.equal(3, #with_command(proxy, "MATCH_LED_STATE"))
			assert.equal(0, #c4.sent, "a link binding is not the bridge's")
		end)

		it("REQUEST_BUTTON_COLORS on 201 answers the default bottom colours there, then the LED state", function()
			local env, c4 = known_scene("static")
			local proxy = capture_proxy(c4)
			env.ReceivedFromProxy(201, "REQUEST_BUTTON_COLORS", {})
			assert.same({
				{ 201, "BUTTON_COLORS", { BUTTON_ID = 1, ON_COLOR = "000000", OFF_COLOR = "0000ff",
					CURRENT_COLOR = "000000" }, "NOTIFY" },
				{ 201, "MATCH_LED_STATE", { STATE = true }, "COMMAND" },
			}, proxy)
		end)

		it("SET_BUTTON_COLOR persists the colour and echoes it on the link and to the proxy", function()
			local env, c4 = known_scene("static")
			local proxy = capture_proxy(c4)
			env.ReceivedFromProxy(5001, "SET_BUTTON_COLOR", { BUTTON_ID = "1", ON_COLOR = "FF8000" })
			assert.equal("ff8000", c4.persist.button_1_on_color)
			assert.same({
				{ 201, "BUTTON_COLORS", { BUTTON_ID = 1, ON_COLOR = "ff8000", OFF_COLOR = "0000ff",
					CURRENT_COLOR = "ff8000" }, "NOTIFY" },
				{ 5001, "BUTTON_INFO", { BUTTON_ID = 1, ON_COLOR = "ff8000", OFF_COLOR = "0000ff",
					CURRENT_COLOR = "ff8000" }, "NOTIFY" },
			}, proxy)
		end)

		it("accepts the documented spelling with spaces and ignores a colour that is not 6-digit hex", function()
			local env, c4 = known_scene("static")
			env.ReceivedFromProxy(5001, "SET_BUTTON_COLOR", { BUTTON_ID = "2", ["OFF COLOR"] = "00ff00",
				ON_COLOR = "blue" })
			assert.equal("00ff00", c4.persist.button_2_off_color)
			assert.is_nil(c4.persist.button_2_on_color)
		end)

		it("uses persisted colours after a restart", function()
			local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
			c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
			c4.persist.hue_rid = "s1"
			c4.persist.button_0_on_color = "ff0000"
			env.OnDriverLateInit("DIT_STARTUP")
			local proxy = capture_proxy(c4)
			env.ReceivedFromProxy(200, "REQUEST_BUTTON_COLORS", {})
			assert.same({ BUTTON_ID = 0, ON_COLOR = "ff0000", OFF_COLOR = "000000", CURRENT_COLOR = "000000" },
				proxy[1][3])
			assert.same({ STATE = false }, proxy[2][3], "nothing known yet reads as off")
		end)
	end)

	describe("dimmer (docs/scene-dimmer-design.md)", function()
		-- An active scene whose group the bridge reported at `level`, with the
		-- recording cleared and that report's throttle window run out.
		local function lit_scene(level)
			local env, c4 = known_scene("static")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = tostring(level or 80) })
			c4.fire_timers()
			c4.calls = {}
			c4.sent = {}
			return env, c4
		end

		local function group(env, params)
			params.rid = params.rid or "s1"
			env.ExecuteCommand("HUE_SCENE_GROUP", params)
		end

		local function changed(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")) do out[#out + 1] = p.LIGHT_BRIGHTNESS_CURRENT end
			return out
		end

		describe("the slider (SET_BRIGHTNESS_TARGET)", function()
			it("while on sends HUE_SCENE_LEVEL and CHANGING at once; the bridge's level report settles it", function()
				local env, c4 = lit_scene(80)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "500" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_LEVEL",
					params = { rid = "s1", device_id = "2061", level = "40", rate = "500" } } }, c4.sent)
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 80, LIGHT_BRIGHTNESS_TARGET = 40, RATE = 500 } },
					notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
				assert.same({}, changed(c4))
				assert.same({ 500, 1500 }, delays(c4), "the ramp (#421 D6), and the fallback: the ramp plus 1 s")

				group(env, { level = "40.39" })
				assert.same({}, changed(c4), "held back until the ramp ends (#421 D10)")
				c4.advance(500)
				assert.same({ 40 }, changed(c4), "a whole percent")
				c4.advance(5000)
				assert.same({ 40 }, changed(c4), "settled: no fallback CHANGED follows")
				assert.equal(0, #c4.active_timers())
			end)

			it("while on reports the target when no level report comes within the ramp plus 1 s", function()
				local env, c4 = lit_scene(80)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "25", RATE = "0" })
				assert.equal(1000, c4.active_timers()[1].delay)
				c4.fire_timers()
				assert.same({ 25 }, changed(c4))
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({ 25, 25 }, changed(c4), "the assumed level is cached")
			end)

			it("counts a held scene (Hue calls it inactive) as on: it moves the level, it does not recall", function()
				local env, c4 = lit_scene(80)
				state(env, "inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "60", RATE = "0" })
				assert.equal(1, #messages(c4, "HUE_SCENE_LEVEL"))
				assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
			end)

			it("sends a whole percent from 1 to 100", function()
				local env, c4 = lit_scene(80)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0.3", RATE = "0" })
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "62.5", RATE = "0" })
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "150", RATE = "0" })
				local levels = {}
				for _, m in ipairs(messages(c4, "HUE_SCENE_LEVEL")) do levels[#levels + 1] = m.params.level end
				assert.same({ "1", "63", "100" }, levels)
			end)

			it("from off recalls at the target over the rate, and the recall's STATE reports that level", function()
				local env, c4 = known_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "1200" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_RECALL",
					params = { rid = "s1", action = "active", brightness = "35", duration = "1200" } } }, c4.sent)
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 35, RATE = 1200 } },
					notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
				state(env, "static", { reason = "recall" })
				assert.same({}, changed(c4), "held back until the ramp ends (#421 D10)")
				c4.advance(1200)
				assert.same({ 35 }, changed(c4))
				assert.equal(0, #c4.active_timers())
				assert.is_true(c4.persist.held_on)
			end)

			it("from off takes a level the bridge reported since the recall over the target", function()
				local env, c4 = known_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				group(env, { on = "true" })
				group(env, { level = "33.2" })
				assert.same({}, changed(c4), "not on yet: only cached")
				state(env, "static", { reason = "recall" })
				assert.same({ 33 }, changed(c4))
			end)

			it("from off assumes the target with the recall when the bridge never answers", function()
				local env, c4 = known_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				assert.equal(2000, c4.active_timers()[1].delay)
				c4.fire_timers()
				assert.same({ 35 }, changed(c4))
			end)

			it("recalls at the target while a recall or off is still on its way (the level is in flux)", function()
				local env, c4 = lit_scene(80)
				env.ReceivedFromProxy(5001, "OFF", {})
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "50", RATE = "0" })
				assert.equal(0, #messages(c4, "HUE_SCENE_LEVEL"))
				assert.same({ rid = "s1", action = "active", brightness = "50" }, last_sent(c4).params)
				assert.equal(1, #c4.active_timers(), "the recall replaced the off's fallback")
			end)

			it("to 0 turns the scene off over the rate and ends the held state at the ramp's end (#421)", function()
				local env, c4 = lit_scene(80)
				state(env, "inactive")
				assert.is_true(c4.persist.held_on)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0", RATE = "800" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_OFF", params = { rid = "s1", duration = "800" } } },
					c4.sent)
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 80, LIGHT_BRIGHTNESS_TARGET = 0, RATE = 800 } },
					notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
				assert.is_true(c4.persist.held_on, "the scene shows on while its group fades")
				state(env, "inactive", { reason = "recall" })
				group(env, { on = "false" })
				assert.same({}, changed(c4))
				c4.advance(800)
				assert.same({ 0 }, changed(c4))
				assert.is_false(c4.persist.held_on)
			end)

			it("SET_BRIGHTNESS_STOP during a level move stops it at Hue at the estimate and cancels the fallback", function()
				local env, c4 = lit_scene(80)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "3000" })
				c4.advance(1500)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.same({ 60 }, changed(c4))
				assert.same({ rid = "s1", device_id = "2061", direction = "stop", level = "60" },
					messages(c4, "HUE_SCENE_DIM")[1].params)
				assert.equal(0, #c4.active_timers())
			end)
		end)

		describe("level reports (HUE_SCENE_GROUP level)", function()
			it("update the tile while on, at most once a second, the latest when the second ends", function()
				local env, c4 = known_scene("static")
				group(env, { level = "50" })
				assert.same({ 50 }, changed(c4), "the first goes at once")
				local timers = c4.active_timers()
				assert.equal(1, #timers)
				assert.equal(1000, timers[1].delay)
				for _, level in ipairs({ "55.4", "61", "70.2" }) do
					group(env, { level = level })
				end
				assert.same({ 50 }, changed(c4), "within the second: held back")
				c4.fire_timers()
				assert.same({ 50, 70 }, changed(c4), "the latest, when the second ends")
				c4.fire_timers() -- a quiet second: nothing more, and the throttle rests
				assert.same({ 50, 70 }, changed(c4))
				assert.equal(0, #c4.active_timers())
				group(env, { level = "20" })
				assert.same({ 50, 70, 20 }, changed(c4), "at once again after a quiet second")
			end)

			it("are only cached while the scene is off, and shown once it is on", function()
				local env, c4 = known_scene("inactive")
				group(env, { level = "30" })
				assert.same({}, changed(c4))
				state(env, "static", { reason = "event" }) -- recalled in the Hue app
				assert.same({ 30 }, changed(c4))
				group(env, { level = "30.3" })
				assert.same({ 30 }, changed(c4), "the same whole percent is not sent again")
			end)

			it("ignore a level of 0 (none of the group's lights lit): the last lit level stays", function()
				local env, c4 = lit_scene(80)
				group(env, { level = "0" })
				assert.same({}, changed(c4))
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({ 80 }, changed(c4))
			end)

			it("for another rid are ignored", function()
				local env, c4 = lit_scene(80)
				group(env, { rid = "other", level = "20" })
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({ 80 }, changed(c4))
			end)

			it("stop being throttled on destroy (the timer is cancelled)", function()
				local env, c4 = known_scene("static")
				group(env, { level = "50" })
				assert.equal(1, #c4.active_timers())
				env.OnDriverDestroyed()
				assert.equal(0, #c4.active_timers())
			end)
		end)

		describe("the on rule (held_on)", function()
			it("keeps the tile on at the new level when Hue reports the scene inactive after a Hue-app dim", function()
				local env, c4 = lit_scene(80)
				local proxy = capture_proxy(c4)
				group(env, { level = "35" })
				state(env, "inactive", { reason = "event" })
				assert.same({ 35 }, changed(c4))
				assert.equal(0, #with_command(proxy, "MATCH_LED_STATE"), "the LEDs stay on")
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({ 35, 35 }, changed(c4))
			end)

			it("holds a scene recalled in the Hue app (a static report) and persists that", function()
				local env, c4 = known_scene("inactive")
				assert.is_nil(c4.persist.held_on)
				state(env, "static", { reason = "event" })
				assert.is_true(c4.persist.held_on)
				state(env, "inactive", { reason = "event" })
				assert.same({ 100 }, changed(c4))
			end)

			it("ends when the group goes off: CHANGED 0, the LEDs off, the persisted flag cleared", function()
				local env, c4 = lit_scene(80)
				state(env, "inactive")
				local proxy = capture_proxy(c4)
				group(env, { on = "false", level = "0" })
				assert.same({ 0 }, changed(c4), "no stray level on the way")
				assert.same(leds(false), with_command(proxy, "MATCH_LED_STATE"))
				assert.is_false(c4.persist.held_on)
			end)

			it("ends when another scene of the group becomes active", function()
				local env, c4 = lit_scene(80)
				state(env, "inactive")
				group(env, { other_active = "true" })
				assert.same({ 0 }, changed(c4))
				assert.is_false(c4.persist.held_on)
			end)

			it("closes a pending level move when the group goes off", function()
				local env, c4 = lit_scene(80)
				state(env, "inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "0" })
				group(env, { on = "false" })
				assert.same({ 0 }, changed(c4))
				assert.equal(0, #c4.active_timers(), "no fallback left to fire")
			end)

			it("survives a restart (persisted) and is dropped by the first group off", function()
				local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
				c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
				c4.persist.hue_rid = "s1"
				c4.persist.held_on = true
				local proxy = capture_proxy(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"),
					"on from the persisted flag, before the bridge says anything")
				configure(env)
				state(env, "inactive", { reason = "hello" })
				group(env, { on = "true", level = "45" })
				assert.same({ 100, 45 }, changed(c4), "on while no level is known, then the group's level")
				group(env, { on = "false" })
				assert.same({ 100, 45, 0 }, changed(c4))
				assert.is_false(c4.persist.held_on)
				local all = with_command(proxy, "MATCH_LED_STATE")
				assert.same(leds(false), { all[4], all[5], all[6] })
			end)

			-- #505: after a reload the tile showed 100 until the bridge reported
			-- the room's level (house, 2026-11-13: Shine read 100, then 17, 5 s
			-- apart). The last level the bridge reported is saved once it has
			-- settled, and shown until the bridge answers.
			it("saves the bridge's level once it has settled, one write per ramp (#505)", function()
				local env, c4 = known_scene("static")
				group(env, { level = "50" })
				assert.is_nil(c4.persist.last_level, "not while the level reports' window is open")
				for _, level in ipairs({ "55", "61", "70" }) do
					group(env, { level = level })
				end
				fire(c4, 1000) -- the window ends dirty: the latest goes out, a new window opens
				assert.is_nil(c4.persist.last_level, "still moving")
				fire(c4, 1000) -- quiet for a whole window: settled
				assert.equal(70, c4.persist.last_level)
				local writes = 0
				for _, args in ipairs(c4.calls_to("PersistSetValue")) do
					if args[1] == "last_level" then writes = writes + 1 end
				end
				assert.equal(1, writes, "one write for the whole ramp")
			end)

			it("shows the saved level after a reload instead of 100, until the bridge reports (#505)", function()
				local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
				c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
				c4.persist.hue_rid = "s1"
				c4.persist.held_on = true
				c4.persist.last_level = 17
				env.OnDriverLateInit("DIT_STARTUP")
				configure(env)
				state(env, "inactive", { reason = "hello" })
				group(env, { on = "true", level = "17" })
				assert.same({ 17 }, changed(c4), "never 100: the saved level, and the bridge's is the same")
				group(env, { level = "30" })
				assert.same({ 17, 30 }, changed(c4))
			end)

			it("ignores a saved level that is not a level, and shows 100 as before (#505)", function()
				for _, bad in ipairs({ "x", 0, 250, "nan" }) do
					local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
					c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
					c4.persist.hue_rid = "s1"
					c4.persist.held_on = true
					c4.persist.last_level = bad
					env.OnDriverLateInit("DIT_STARTUP")
					configure(env)
					state(env, "inactive", { reason = "hello" })
					assert.same({ 100 }, changed(c4), tostring(bad))
				end
			end)

			it("forgets the saved level when the device is linked to another scene (#505)", function()
				local env, c4 = known_scene("static")
				group(env, { level = "40" })
				fire(c4, 1000)
				assert.equal(40, c4.persist.last_level)
				relink(env, c4, { rid = "s2" })
				assert.is_nil(c4.persist.last_level)
				assert.equal(1, #c4.calls_to("PersistDeleteValue"))
			end)

			it("is not set by a fallback's assumption: a later inactive report still turns the tile off", function()
				local env, c4 = known_scene("inactive")
				env.ReceivedFromProxy(5001, "ON", {})
				c4.fire_timers()
				assert.is_nil(c4.persist.held_on)
				state(env, "inactive", { reason = "resync" })
				assert.same({ 100, 0 }, changed(c4))
			end)
		end)

		describe("keypad holds", function()
			it("report CHANGING toward 100 (top) or 1 (bottom) over the distance left; level reports settle it", function()
				local env, c4 = lit_scene(60)
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				c4.fire_timers()
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 60, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 2000 } },
					notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"), "the 40 % left at 100 % per 5000 ms (#243)")
				group(env, { level = "72" })
				assert.same({ 72 }, changed(c4), "during the ramp")
				env.ReceivedFromProxy(200, "DO_RELEASE", {})
				group(env, { level = "78.6" })
				assert.same({ 72, 79 }, changed(c4), "the report after the release settles it at once")

				c4.fire_timers() -- the click guard and the throttle window run out
				c4.calls = {}
				env.ReceivedFromProxy(5001, "SET_HOLD_RATE_DOWN", { RATE = "3000" })
				env.ReceivedFromProxy(201, "DO_PUSH", {})
				c4.fire_timers()
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 79, LIGHT_BRIGHTNESS_TARGET = 1, RATE = 2340 } },
					notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"), "the 78 % down to 1 at 100 % per 3000 ms (#243)")
			end)

			-- Issue #243: the tile heard the whole hold rate from any level, while
			-- Hue covers the whole range at that rate (docs/group-hold-design.md),
			-- so from mid-range the tile moved slower than the lamps. It now hears
			-- the share of the rate the distance left takes; HUE_SCENE_DIM keeps the
			-- whole rate.
			local function dims(c4)
				local out = {}
				for _, m in ipairs(messages(c4, "HUE_SCENE_DIM")) do out[#out + 1] = m.params end
				return out
			end

			-- Hold `button` (200 top, 201 bottom) on a scene lit at `level`, after
			-- hold rates `rates` ({ up = ms, down = ms }) set through the proxy;
			-- returns the one HUE_SCENE_DIM and the one CHANGING the hold sent.
			local function hold(level, button, rates)
				local env, c4 = lit_scene(level)
				for key, rate in pairs(rates or {}) do
					env.ReceivedFromProxy(5001, key == "up" and "SET_HOLD_RATE_UP" or "SET_HOLD_RATE_DOWN",
						{ RATE = tostring(rate) })
				end
				c4.calls, c4.sent = {}, {}
				env.ReceivedFromProxy(button, "DO_PUSH", {})
				c4.fire_timers() -- the hold time
				local sent, changing = dims(c4), notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")
				assert.equal(1, #sent)
				assert.equal(1, #changing)
				return sent[1], changing[1], env, c4
			end

			it("from mid-range: the tile reaches the end at Hue's speed, Hue keeps the whole hold rate (#243)", function()
				for _, case in ipairs({
					{ button = 200, direction = "up", to = 100, rate = 3000 }, -- 60 % of 5000 ms
					-- Down ends at 1 %, the lowest a lit scene reads (Hue's dim down
					-- never turns the lamps off): 39 % of 5000 ms, the speed at which
					-- Hue would reach 0 % in 2000 ms.
					{ button = 201, direction = "down", to = 1, rate = 1950 },
				}) do
					local dim, changing = hold(40, case.button)
					assert.same({ rid = "s1", device_id = "2061", direction = case.direction, duration = "5000" }, dim,
						"Hue: the whole range over the whole hold rate")
					assert.same({ LIGHT_BRIGHTNESS_CURRENT = 40, LIGHT_BRIGHTNESS_TARGET = case.to, RATE = case.rate },
						changing)
					local hue_per_ms = 100 / tonumber(dim.duration)
					local tile_per_ms = math.abs(case.to - 40) / changing.RATE
					assert.is_true(math.abs(hue_per_ms - tile_per_ms) < 1e-9,
						string.format("%s: Hue %.4f %%/ms, the tile %.4f %%/ms", case.direction, hue_per_ms, tile_per_ms))
				end
			end)

			it("from mid-range at other hold rates: the share of each direction's own rate (#243)", function()
				local dim, changing = hold(25, 200, { up = 2000, down = 8000 })
				assert.equal("2000", dim.duration)
				assert.equal(1500, changing.RATE, "75 % of 2000 ms")
				dim, changing = hold(25, 201, { up = 2000, down = 8000 })
				assert.equal("8000", dim.duration)
				assert.equal(1920, changing.RATE, "24 % of 8000 ms")
			end)

			it("from the end of the range: no distance left, and the dim still goes to Hue (#243)", function()
				local dim, changing = hold(100, 200)
				assert.same({ rid = "s1", device_id = "2061", direction = "up", duration = "5000" }, dim)
				assert.same({ LIGHT_BRIGHTNESS_CURRENT = 100, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 0 }, changing)
				dim, changing = hold(1, 201)
				assert.same({ rid = "s1", device_id = "2061", direction = "down", duration = "5000" }, dim)
				assert.same({ LIGHT_BRIGHTNESS_CURRENT = 1, LIGHT_BRIGHTNESS_TARGET = 1, RATE = 0 }, changing)
			end)

			it("at a hold rate of 0: the tile and Hue both jump (#243)", function()
				local dim, changing = hold(40, 200, { up = 0 })
				assert.same({ rid = "s1", device_id = "2061", direction = "up", duration = "0" }, dim)
				assert.same({ LIGHT_BRIGHTNESS_CURRENT = 40, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 0 }, changing)
			end)

			it("at the bridge's bound of 6 000 000 ms: the tile's share of it, Hue the whole rate (#243)", function()
				local dim, changing = hold(40, 200, { up = 6000000 })
				assert.equal("6000000", dim.duration, "scenes.DIM_MAX_DURATION, now also the hold rates' maximum")
				assert.equal(3600000, changing.RATE, "60 % of the bound")
			end)

			it("above it the proxy's hold rate is refused, so the hold keeps the rate it had (#430 D20)", function()
				local dim, changing = hold(40, 200, { up = 86400000 })
				assert.equal("5000", dim.duration)
				assert.equal(3000, changing.RATE, "60 % of 5000 ms")
			end)

			it("from off: the tile keeps the whole hold rate from 0, the dim up the whole rate too (#243)", function()
				local env, c4 = known_scene("inactive")
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				c4.fire_timers() -- the hold time: the 1 % recall
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0, LIGHT_BRIGHTNESS_TARGET = 100, RATE = 5000 } },
					notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
				c4.fire_timers() -- 600 ms later: the dim up
				assert.equal("5000", dims(c4)[1].duration)
			end)

			it("from mid-range: the bridge's level reports still correct the tile, during and after (#243)", function()
				local _, changing, env, c4 = hold(40, 200)
				assert.equal(3000, changing.RATE)
				group(env, { level = "47.2" }) -- the lamps' average, behind the estimate
				assert.same({ 47 }, changed(c4), "during the hold, at once")
				group(env, { level = "55" })
				assert.same({ 47 }, changed(c4), "within the second: held back")
				env.ReceivedFromProxy(200, "DO_RELEASE", {})
				assert.equal("stop", dims(c4)[2].direction)
				group(env, { level = "61.6" })
				assert.same({ 47, 62 }, changed(c4), "the report after the release settles the hold at once")
				c4.fire_timers() -- the click guard and the throttle window run out
				assert.same({ 47, 62 }, changed(c4), "settled: no fallback CHANGED follows")
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({ 47, 62, 62 }, changed(c4), "the tile reads Hue's level, not the estimate")
			end)

			it("close the CHANGING with the cached level 1 s after the release when no level report comes", function()
				local env, c4 = lit_scene(60)
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				c4.fire_timers()
				env.ReceivedFromProxy(200, "DO_RELEASE", {})
				assert.same({}, changed(c4))
				c4.fire_timers()
				assert.same({ 60 }, changed(c4))
			end)

			it("from off hold the scene on: an inactive report after the 1 % recall keeps the tile on", function()
				local env, c4 = known_scene("inactive")
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				c4.fire_timers()
				assert.is_true(c4.persist.held_on)
				state(env, "inactive", { reason = "event" })
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({ 100 }, changed(c4), "on, no level reported yet")
			end)
		end)
	end)

	describe("binding re-check after start (Director restart)", function()
		it("greets the bridge once a binding that was invisible at late init shows up, with no binding event", function()
			local env, c4 = load_scene({ bind = false, rid = "x1" })
			assert.equal("Not bound to a Hue Bridge", env.Properties["Status"])
			c4.fire_timers() -- 5 s: still nothing bound
			assert.equal(0, #messages(c4, "HUE_SCENE_HELLO"))
			c4.bindings[#c4.bindings + 1] = { provider = BRIDGE_ID, provider_binding = 1, consumer = SCENE_ID,
				consumer_binding = 1, class = "HUE_BRIDGE" }
			c4.fire_timers() -- 15 s: the binding is visible now
			assert.equal(1, #messages(c4, "HUE_SCENE_HELLO"))
			assert.equal(BRIDGE_ID, messages(c4, "HUE_SCENE_HELLO")[1].id)
			assert.equal(0, #c4.active_timers(), "no further re-checks")
		end)

		it("stops after the check at 60 s", function()
			local _, c4 = load_scene({ bind = false, rid = "x1" })
			for _ = 1, 4 do c4.fire_timers() end
			assert.equal(0, #c4.active_timers())
		end)

		it("ends the re-checks on a binding event and on destroy, and never starts them when bound", function()
			local env, c4 = load_scene({ bind = false, rid = "x1" })
			env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
			assert.equal(0, #c4.active_timers())
			env, c4 = load_scene({ bind = false, rid = "x1" })
			env.OnDriverDestroyed()
			assert.equal(0, #c4.active_timers())
			local _, bound_c4 = load_scene({ rid = "x1" })
			assert.equal(0, #bound_c4.active_timers())
		end)
	end)

	describe("slider to 100 from off", function()
		it("plays the scene as designed, without a brightness override", function()
			local env, c4 = known_scene("inactive")
			c4.sent = {}
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "100", RATE = "0" })
			local recalls = messages(c4, "HUE_SCENE_RECALL")
			assert.equal(1, #recalls)
			assert.is_nil(recalls[1].params.brightness)
		end)
	end)

	-- #469 (docs/scene-tracking-design.md Part 1): until #469 On State Follows
	-- chose one on state for the tile and the keypad, and its default made the
	-- tile read on whenever the room was. Since D1 the tile follows the scene
	-- alone, and Keypad Follows (D9, D12) chooses only what a keypad bound to
	-- the scene treats as on. The cases that pinned the room turning the tile
	-- on are kept below with the new rule (#469 D1, D13).
	describe("Keypad Follows (#469 D9 to D13; On State Follows before, docs/scene-led-design.md)", function()
		-- A scene Hue calls inactive, the keypad following the room's lights
		-- (the driver's default: the property unset), with the recording cleared.
		local function lights_scene()
			return known_scene("inactive", { rid = "s1", follow = false })
		end

		local function group(env, params)
			params.rid = params.rid or "s1"
			env.ExecuteCommand("HUE_SCENE_GROUP", params)
		end

		-- Every MATCH_LED_STATE the Top Button Link (200) heard, in order.
		local function led_states(c4)
			local out = {}
			for _, args in ipairs(c4.calls_to("SendToProxy")) do
				if args[1] == 200 and args[2] == "MATCH_LED_STATE" then out[#out + 1] = args[3].STATE end
			end
			return out
		end

		-- #469 D13: the group on lit the tile too until #469; now only the LEDs.
		it("defaults to the room/zone lights: the group on lights the LEDs but not the tile; off clears them", function()
			local env, c4 = lights_scene()
			local proxy = capture_proxy(c4)
			group(env, { on = "true", level = "40" })
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "the tile follows the scene alone (D1, D13)")
			assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"))
			group(env, { on = "false" })
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			local m = with_command(proxy, "MATCH_LED_STATE")
			assert.same(leds(false), { m[4], m[5], m[6] })
		end)

		-- #469 D1 (T7): the tile stayed on and mirrored the room until #469.
		it("another scene of the group played: the tile goes to 0 and ignores the room's level; the keypad stays lit",
			function()
				local env, c4 = lights_scene()
				state(env, "static")
				group(env, { on = "true", level = "70" })
				c4.calls = {}
				group(env, { other_active = "true" })
				state(env, "inactive")
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
				group(env, { level = "30" })
				c4.advance(5000) -- the level reports' window (LEVEL_REPORT_MS) runs out
				assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"),
					"another scene's level is not this tile's")
				assert.same({}, led_states(c4), "the keypad still reads the lit room")
			end)

		it("in This scene, a group on alone changes nothing (the on rule)", function()
			local env, c4 = known_scene("inactive", { rid = "s1", props = { ["Keypad Follows"] = "This scene" } })
			local proxy = capture_proxy(c4)
			group(env, { on = "true", level = "40" })
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.same({}, with_command(proxy, "MATCH_LED_STATE"))
		end)

		-- #469 D4 (L19, L66): TOGGLE turned the room off here until #469.
		it("TOGGLE while only the group is on plays the scene as designed: TOGGLE follows the tile", function()
			local env, c4 = lights_scene()
			group(env, { on = "true", level = "40" })
			c4.sent = {}
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.equal(0, #messages(c4, "HUE_SCENE_OFF"))
			assert.same({ { rid = "s1", action = "active" } },
				(function()
					local out = {}
					for _, m in ipairs(messages(c4, "HUE_SCENE_RECALL")) do out[#out + 1] = m.params end
					return out
				end)())
		end)

		-- #469 D4 (T19): the slider moved the room's level here until #469.
		it("the slider while only the group is on plays the scene at the target", function()
			local env, c4 = lights_scene()
			group(env, { on = "true", level = "40" })
			c4.sent = {}
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "60", RATE = "0" })
			assert.equal(0, #messages(c4, "HUE_SCENE_LEVEL"))
			assert.same({ rid = "s1", action = "active", brightness = "60" }, messages(c4, "HUE_SCENE_RECALL")[1].params)
		end)

		-- #469 D9: the tile followed the property too until #469.
		it("a property change shows at once, both ways, on the LEDs only", function()
			local env, c4 = lights_scene()
			group(env, { on = "true", level = "40" })
			c4.calls = {}
			local proxy = capture_proxy(c4)
			env.Properties["Keypad Follows"] = "This scene"
			env.OnPropertyChanged("Keypad Follows")
			assert.same(leds(false), with_command(proxy, "MATCH_LED_STATE"))
			env.Properties["Keypad Follows"] = "Room/zone lights"
			env.OnPropertyChanged("Keypad Follows")
			local m = with_command(proxy, "MATCH_LED_STATE")
			assert.same(leds(true), { m[4], m[5], m[6] })
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "the tile never follows the property")
		end)

		it("an unknown value warns and follows the lights", function()
			local env, c4 = lights_scene()
			local warned = {}
			log.sink = function(line) if line:find("[WARN]", 1, true) then warned[#warned + 1] = line end end
			env.Properties["Keypad Follows"] = "Sometimes"
			env.OnPropertyChanged("Keypad Follows")
			quiet()
			assert.equal(1, #warned)
			group(env, { on = "true", level = "40" })
			assert.same({ true }, led_states(c4))
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("a configure for another scene forgets the old group's on state", function()
			local env, c4 = lights_scene()
			group(env, { on = "true", level = "40" })
			c4.calls = {}
			relink(env, c4, { rid = "s2" }) -- #483 D-1: through the device's hello
			state(env, "inactive", { rid = "s2" })
			env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
			local changed = notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")
			assert.same({ LIGHT_BRIGHTNESS_CURRENT = 0 }, changed[#changed], "off: the new scene is inactive")
			assert.same({ false }, led_states(c4), "the keypad too: the new scene's group is not known yet")
		end)

		it("knows the keypad's state from the group alone before the scene's status comes", function()
			local env, c4 = load_scene({ rid = "s1", follow = false })
			configure(env)
			c4.calls = {}
			group(env, { on = "true", level = "40" })
			assert.same({ true }, led_states(c4))
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "the tile: nothing known yet")
		end)

		-- #469 D12 kept On State Follows declared, hidden, until 2.0, and copied a
		-- stored "This scene" into Keypad Follows once at late init (flag
		-- keypad_follows_migrated). 2.0 removed the property and the copy as
		-- announced (#514, O15).
		describe("On State Follows is gone (2.0, #514, O15)", function()
			-- The hue_scene runtime as Director starts it after the update: the
			-- property values `props`, PersistData `persist`, bound, rid s1;
			-- `stale` values go into Properties without driver.xml declaring them.
			local function updated(props, persist, stale)
				local env, c4 = fake.load_driver("hue_scene", props, { device_id = SCENE_ID })
				for k, v in pairs(stale or {}) do env.Properties[k] = v end
				stub_attribs(c4)
				c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
				c4.persist.hue_rid = "s1"
				for k, v in pairs(persist or {}) do c4.persist[k] = v end
				env.OnDriverLateInit("DIT_STARTUP")
				return env, c4
			end

			local function keypad_writes(c4)
				local out = {}
				for _, args in ipairs(c4.calls_to("UpdateProperty")) do
					if args[1] == "Keypad Follows" then out[#out + 1] = args[2] end
				end
				return out
			end

			-- The scene inactive in a lit room: what the keypad then reads.
			local function keypad_reads(env, c4)
				configure(env)
				state(env, "inactive", { reason = "hello" })
				group(env, { on = "true", level = "40" })
				local states = led_states(c4)
				return states[#states]
			end

			it("is no longer declared; Keypad Follows is, with its two items and default", function()
				local props = fake.declared_properties("hue_scene")
				assert.is_nil(props["On State Follows"], "declared, hidden, until 2.0")
				assert.equal("Room/zone lights", props["Keypad Follows"])
				local xml = io.open("src/hue_scene/driver.xml"):read("*a")
				assert.is_nil(xml:find("On State Follows", 1, true))
				local body = xml:match("<name>Keypad Follows</name>(.-)</property>")
				assert.truthy(body and body:find("<item>Room/zone lights</item>", 1, true))
				assert.truthy(body:find("<item>This scene</item>", 1, true))
			end)

			it("late init neither hides it, copies it nor sets the old flag", function()
				local env, c4 = updated({})
				assert.same({}, attribs_of(c4, "On State Follows"), "until 2.0 hidden at every late init")
				assert.same({}, keypad_writes(c4))
				assert.is_nil(c4.persist.keypad_follows_migrated, "until 2.0 set at the first late init")
				assert.is_true(keypad_reads(env, c4), "the default: the room's lights")
			end)

			it("a stale value Director still hands over is ignored, at late init and as a change", function()
				local env, c4 = updated({}, nil, { ["On State Follows"] = "This scene" })
				assert.same({}, keypad_writes(c4), "until 2.0 the first late init copied it into Keypad Follows")
				assert.is_nil(c4.persist.keypad_follows_migrated)
				env.OnPropertyChanged("On State Follows")
				assert.same({}, keypad_writes(c4))
				assert.is_true(keypad_reads(env, c4), "still the room's lights")
			end)

			it("a device that ran the copy keeps its Keypad Follows; the old flag is left as it is", function()
				local env, c4 = updated({ ["Keypad Follows"] = "This scene" }, { keypad_follows_migrated = true })
				assert.same({}, keypad_writes(c4))
				assert.equal("This scene", env.Properties["Keypad Follows"])
				assert.is_true(c4.persist.keypad_follows_migrated)
				assert.is_false(keypad_reads(env, c4), "this scene alone")
			end)
		end)
	end)

	-- #469 Part 1: the tile follows its own scene (D1 to D6), the keypad what
	-- Keypad Follows names (D9 to D11); the cases table of
	-- docs/scene-tracking-design.md, as far as one device sees it. The other
	-- scene tiles of the room are this device when it is the one that lost:
	-- the bridge tells it with other_active, and sends it the room's level.
	describe("what the tile follows (#469, docs/scene-tracking-design.md)", function()
		local LIGHTS, SCENE = "Room/zone lights", "This scene"
		local MODES = { LIGHTS, SCENE }

		local function group(env, params)
			params.rid = params.rid or "s1"
			env.ExecuteCommand("HUE_SCENE_GROUP", params)
		end

		-- A device with Keypad Follows `mode`, Hue reporting its scene `active`,
		-- its room lit at `level` (none for nil); every timer run out and the
		-- recording cleared.
		local function tracked(mode, active, level)
			local env, c4 = known_scene(active or "inactive", { rid = "s1", props = { ["Keypad Follows"] = mode } })
			if level then
				group(env, { on = "true", level = tostring(level) })
			end
			c4.advance(5000)
			c4.calls, c4.sent = {}, {}
			return env, c4
		end

		-- Another scene of the room played, the room lit at `level`: what this
		-- device hears from the bridge (T7, T8).
		local function lost(mode, level)
			local env, c4 = tracked(mode, "inactive")
			group(env, { on = "true", level = tostring(level or 60) })
			group(env, { other_active = "true" })
			c4.advance(5000)
			c4.calls, c4.sent = {}, {}
			return env, c4
		end

		local function levels(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")) do out[#out + 1] = p.LIGHT_BRIGHTNESS_CURRENT end
			return out
		end

		local function changing(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")) do
				out[#out + 1] = { p.LIGHT_BRIGHTNESS_CURRENT, p.LIGHT_BRIGHTNESS_TARGET, p.RATE }
			end
			return out
		end

		local function led_states(c4)
			local out = {}
			for _, args in ipairs(c4.calls_to("SendToProxy")) do
				if args[1] == 200 and args[2] == "MATCH_LED_STATE" then out[#out + 1] = args[3].STATE end
			end
			return out
		end

		local function params_of(c4, command)
			local out = {}
			for _, m in ipairs(messages(c4, command)) do out[#out + 1] = m.params end
			return out
		end

		local function action(env, button, act)
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = tostring(button), ACTION = act })
		end
		local function tap(env, button)
			action(env, button, "1")
			action(env, button, "2")
		end
		-- A hold on `button`: the press, then its hold time.
		local function hold(env, c4, button)
			action(env, button, "1")
			c4.advance(400)
		end
		local function release(env, button) action(env, button, "0") end

		local function target(env, level, rate)
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = tostring(level),
				RATE = tostring(rate or 0) })
		end

		describe("the cases table", function()
			it("T1, T2: this scene played from Control4 or from outside reads on at the room's level", function()
				for _, mode in ipairs(MODES) do
					local env, c4 = tracked(mode)
					env.ReceivedFromProxy(5001, "ON", {})
					state(env, "static", { reason = "recall" })
					group(env, { on = "true", level = "55" })
					assert.same({ 100, 55 }, levels(c4), mode .. ": Control4")
					assert.same({ true }, led_states(c4), mode)

					env, c4 = tracked(mode)
					state(env, "dynamic_palette", { reason = "event" }) -- the Hue app, a Hue switch or automation
					group(env, { on = "true", level = "55" })
					assert.same({ 100, 55 }, levels(c4), mode .. ": outside")
					assert.same({ true }, led_states(c4), mode)
				end
			end)

			it("T3, T4: dimmed from its slider, the Hue app or a Zone Light: this tile moves, a scene that lost stays 0",
				function()
					for _, mode in ipairs(MODES) do
						local env, c4 = tracked(mode, "static", 60)
						group(env, { level = "30" }) -- the Hue app's room slider
						assert.same({ 30 }, levels(c4), mode)
						env, c4 = lost(mode)
						group(env, { level = "30" })
						c4.advance(5000)
						assert.same({}, levels(c4), mode .. ": the other tile stays 0")
					end
				end)

			it("T5, T6: held from its keypad, or one lamp changed from outside: still on at the room's level (O2)",
				function()
					for _, mode in ipairs(MODES) do
						local env, c4 = tracked(mode, "static", 60)
						state(env, "inactive", { reason = "event" })
						group(env, { level = "45" })
						assert.same({ 45 }, levels(c4), mode)
						assert.same({}, led_states(c4), mode .. ": the LEDs stay on")
						assert.is_true(c4.persist.held_on)
					end
				end)

			it("T7, T8: another scene played, with or without a device: the tile 0, the keypad by Keypad Follows",
				function()
					for _, case in ipairs({ { LIGHTS, {} }, { SCENE, { false } } }) do
						local env, c4 = tracked(case[1], "static", 60)
						group(env, { other_active = "true" })
						state(env, "inactive", { reason = "event" })
						assert.same({ 0 }, levels(c4), case[1])
						assert.same(case[2], led_states(c4), case[1])
						assert.is_false(c4.persist.held_on)
					end
				end)

			it("T9: lamps turned on by hand from off: the tile stays 0, the keypad by Keypad Follows", function()
				for _, case in ipairs({ { LIGHTS, { true } }, { SCENE, {} } }) do
					local env, c4 = tracked(case[1])
					group(env, { on = "true", level = "35" })
					assert.same({}, levels(c4), case[1])
					assert.same(case[2], led_states(c4), case[1])
				end
			end)

			it("T10: the room off from anywhere: the tile 0 and the keypad off, in either mode", function()
				for _, mode in ipairs(MODES) do
					local env, c4 = tracked(mode, "static", 60)
					state(env, "inactive", { reason = "event" }) -- Hue: the room off ends the scene (V9)
					group(env, { on = "false" })
					assert.same({ 0 }, levels(c4), mode)
					assert.same({ false }, led_states(c4), mode)
					assert.is_false(c4.persist.held_on)
				end
			end)

			it("T12: a schedule and the slot scene it plays both read on (O7)", function()
				local env, c4 = smart_scene("inactive")
				state(env, "active", { reason = "event", slot_name = "Relax" })
				assert.same({ 100 }, levels(c4), "the schedule")
				local slot, slot_c4 = tracked(LIGHTS)
				state(slot, "static", { reason = "event" }) -- the bridge tells the slot scene no other_active
				assert.same({ 100 }, levels(slot_c4), "its slot scene")
			end)

			it("T16: the scene deleted in Hue: the held state ends at once, the tile 0 and the keypad off", function()
				for _, mode in ipairs(MODES) do
					local env, c4 = tracked(mode, "static", 60)
					state(env, "inactive", { reason = "event" }) -- held on (the on rule)
					configure(env, { state = "gone" })
					assert.same({ 0 }, levels(c4), mode)
					assert.same({ false }, led_states(c4), mode)
					assert.is_false(c4.persist.held_on)
					assert.equal("Offline", env.Properties["Online"])
					env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
					assert.same({ 0, 0 }, levels(c4), mode)
				end
			end)

			it("T16: a recall on its way when the scene is deleted ends without its fallback", function()
				local env, c4 = tracked(LIGHTS)
				env.ReceivedFromProxy(5001, "ON", {})
				configure(env, { state = "gone" })
				assert.same({ 0 }, levels(c4))
				c4.advance(10000)
				assert.same({ 0 }, levels(c4), "no fallback assumes the recall")
			end)

			it("T17: linked to another scene: nothing shows until the bridge reports it", function()
				local env, c4 = tracked(LIGHTS, "static", 60)
				relink(env, c4, { rid = "s2" }) -- #483 D-1: through the device's hello
				assert.is_false(c4.persist.held_on, "the old scene's held state")
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({}, levels(c4), "no status, no held state, no level")
				assert.same({}, led_states(c4), "the keypad: unknown until reported")
				group(env, { rid = "s2", level = "20" })
				state(env, "static", { rid = "s2", reason = "hello" })
				assert.same({ 20 }, levels(c4), "the new scene's own report")
			end)

			it("T17: a command on its way for the old scene closes with the level it started from", function()
				local env, c4 = tracked(SCENE)
				env.ReceivedFromProxy(5001, "ON", {})
				relink(env, c4, { rid = "s2" }) -- #483 D-1: through the device's hello
				assert.same({ 0 }, levels(c4))
				c4.advance(10000)
				assert.same({ 0 }, levels(c4), "no fallback assumes the recall")
				assert.equal(0, #c4.active_timers())
			end)

			it("T19: the slider of a scene that is not active plays it at the target, over the target's rate", function()
				for _, mode in ipairs(MODES) do
					local env, c4 = lost(mode)
					target(env, 30)
					assert.same({ { rid = "s1", action = "active", brightness = "30" } }, params_of(c4, "HUE_SCENE_RECALL"),
						mode)
					assert.same({ { 0, 30, 0 } }, changing(c4), mode .. ": from the tile's 0")
					state(env, "static", { reason = "recall" })
					assert.same({ 30 }, levels(c4), mode)
					target(env, 45) -- now the active one: its next target moves the room
					assert.same({ rid = "s1", device_id = "2061", level = "45", rate = "0" },
						params_of(c4, "HUE_SCENE_LEVEL")[1], mode)

					env, c4 = lost(mode)
					target(env, 30, 1500)
					assert.same({ { rid = "s1", action = "active", brightness = "30", duration = "1500" } },
						params_of(c4, "HUE_SCENE_RECALL"), mode)
				end
			end)
		end)

		describe("commands on a scene that is not the active one (D4, D5)", function()
			it("a target of 100 recalls it as designed", function()
				local env, c4 = lost(LIGHTS)
				target(env, 100)
				assert.same({ { rid = "s1", action = "active" } }, params_of(c4, "HUE_SCENE_RECALL"))
			end)

			it("ON, DYNAMIC_ON and TOGGLE recall it as designed, in either mode", function()
				for _, mode in ipairs(MODES) do
					for _, command in ipairs({ "ON", "DYNAMIC_ON", "TOGGLE" }) do
						local env, c4 = lost(mode)
						env.ReceivedFromProxy(5001, command, {})
						assert.same({ { rid = "s1", action = "active" } }, params_of(c4, "HUE_SCENE_RECALL"),
							mode .. " " .. command)
						assert.same({}, messages(c4, "HUE_SCENE_OFF"))
						assert.same({ { 0, 100, 0 } }, changing(c4))
					end
				end
			end)

			it("OFF, DYNAMIC_OFF and a target of 0 still turn the room off", function()
				for _, mode in ipairs(MODES) do
					for _, send in ipairs({
						function(env) env.ReceivedFromProxy(5001, "OFF", {}) end,
						function(env) env.ReceivedFromProxy(5001, "DYNAMIC_OFF", {}) end,
						function(env) target(env, 0) end,
					}) do
						local env, c4 = lost(mode)
						send(env)
						assert.same({ { rid = "s1" } }, params_of(c4, "HUE_SCENE_OFF"), mode)
						assert.same({}, messages(c4, "HUE_SCENE_RECALL"))
						assert.same({ { 0, 0, 0 } }, changing(c4), "the tile reads 0 and stays there")
					end
				end
			end)

			it("slider spam while the recall is unconfirmed recalls again at each new level (D5)", function()
				local env, c4 = lost(LIGHTS)
				target(env, 30)
				target(env, 40)
				assert.same({ "30", "40" }, { params_of(c4, "HUE_SCENE_RECALL")[1].brightness,
					params_of(c4, "HUE_SCENE_RECALL")[2].brightness })
				assert.same({}, messages(c4, "HUE_SCENE_LEVEL"))
			end)
		end)

		describe("the stale level after a recall as designed (D6)", function()
			-- `mode`'s device that lost to another scene at 60 played as
			-- designed from Control4 and confirmed: the tile shows the room's
			-- 60, which is still the other scene's level.
			local function recalled(mode)
				local env, c4 = lost(mode or SCENE, 60)
				env.ReceivedFromProxy(5001, "ON", {})
				state(env, "static", { reason = "recall" })
				assert.same({ 60 }, levels(c4))
				c4.calls, c4.sent = {}, {}
				return env, c4
			end

			it("a target before the recall's first level report waits for it, then moves from that level", function()
				local env, c4 = recalled()
				target(env, 40)
				assert.same({ { 60, 40, 0 } }, changing(c4), "the proxy hears its CHANGING at once")
				assert.same({}, c4.sent, "nothing measured from the other scene's 60")
				group(env, { level = "80" }) -- this scene's own look
				assert.same({ { rid = "s1", device_id = "2061", level = "40", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
				assert.same({}, levels(c4), "the move closes the transaction, not the 80")
				group(env, { level = "40.2" })
				assert.same({ 40 }, levels(c4))
			end)

			it("keeps only the latest waiting target", function()
				local env, c4 = recalled(LIGHTS)
				target(env, 40)
				target(env, 35)
				assert.same({ { 60, 40, 0 }, { 60, 35, 0 } }, changing(c4))
				group(env, { level = "80" })
				assert.same({ { rid = "s1", device_id = "2061", level = "35", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("waits FOLLOW_MS at most; then the move goes, and later targets go at once", function()
				local env, c4 = recalled()
				target(env, 40)
				c4.advance(1499)
				assert.same({}, c4.sent)
				c4.advance(1)
				assert.same({ { rid = "s1", device_id = "2061", level = "40", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
				target(env, 50)
				assert.equal("50", params_of(c4, "HUE_SCENE_LEVEL")[2].level, "no second wait")
			end)

			it("a target after the recall's rate plus FOLLOW_MS goes at once, report or not", function()
				local env, c4 = recalled()
				c4.advance(2000)
				target(env, 40)
				assert.same({ { rid = "s1", device_id = "2061", level = "40", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("a target after the first level report goes at once", function()
				local env, c4 = recalled()
				group(env, { level = "80" })
				target(env, 40)
				assert.same({ { rid = "s1", device_id = "2061", level = "40", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("no wait after a recall at a level: that level is known", function()
				local env, c4 = lost(SCENE, 60)
				target(env, 30)
				state(env, "static", { reason = "recall" })
				target(env, 50)
				assert.same({ { rid = "s1", device_id = "2061", level = "50", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("a waiting target with a rate moves over it as a ramp once the level is known", function()
				local env, c4 = recalled()
				target(env, 40, 2000)
				group(env, { level = "80" })
				assert.same({ { rid = "s1", device_id = "2061", level = "40", rate = "2000" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
				c4.advance(1000)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.same({ { rid = "s1", device_id = "2061", direction = "stop", level = "60" } },
					params_of(c4, "HUE_SCENE_DIM"), "a ramp from the reported 80, stopped halfway")
			end)

			it("is dropped when another scene takes over or the room goes off; the proxy hears the tile", function()
				local env, c4 = recalled()
				target(env, 40)
				group(env, { other_active = "true" })
				state(env, "inactive", { reason = "event" })
				c4.advance(5000)
				assert.same({}, messages(c4, "HUE_SCENE_LEVEL"))
				assert.same({ 60, 0 }, levels(c4), "the transaction closed, then the tile went to 0")

				env, c4 = recalled()
				target(env, 40)
				group(env, { on = "false" })
				state(env, "inactive", { reason = "event" })
				c4.advance(5000)
				assert.same({}, messages(c4, "HUE_SCENE_LEVEL"))
				assert.same({ 60, 0 }, levels(c4))
			end)

			it("a SET_BRIGHTNESS_STOP drops the waiting target and closes it with the tile", function()
				local env, c4 = recalled()
				target(env, 40)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.same({ 60 }, levels(c4))
				group(env, { level = "80" })
				c4.advance(5000)
				assert.same({}, messages(c4, "HUE_SCENE_LEVEL"))
			end)
		end)

		describe("the keypad (D9 to D11)", function()
			it("Room/zone lights, another scene lit the room: a top hold dims the room and does not hold this scene",
				function()
					for _, case in ipairs({ { 0, "up" }, { 1, "down" }, { 2, "down" } }) do
						local env, c4 = lost(LIGHTS)
						hold(env, c4, case[1])
						assert.same({ { rid = "s1", device_id = "2061", direction = case[2], duration = "5000" } },
							params_of(c4, "HUE_SCENE_DIM"), "button " .. case[1])
						assert.same({}, messages(c4, "HUE_SCENE_RECALL"))
						assert.same({}, changing(c4), "the tile does not move")
						assert.is_not_true(c4.persist.held_on)
						group(env, { level = case[2] == "up" and "80" or "40" })
						release(env, case[1])
						assert.equal("stop", params_of(c4, "HUE_SCENE_DIM")[2].direction)
						c4.advance(5000)
						assert.same({}, levels(c4), "its tile stays 0")
						assert.same({}, led_states(c4), "the keypad stays lit")
					end
				end)

			it("This scene, another scene lit the room: a top hold plays this scene at the room's level, then brightens",
				function()
					local env, c4 = lost(SCENE, 60)
					hold(env, c4, 0)
					assert.same({ { rid = "s1", action = "active", brightness = "60" } }, params_of(c4, "HUE_SCENE_RECALL"),
						"not 1 %: the room does not dip")
					assert.same({ { 60, 100, 2000 } }, changing(c4), "the 40 % left at 100 % per 5000 ms")
					assert.is_true(c4.persist.held_on)
					assert.same({ true }, led_states(c4))
					c4.advance(600)
					assert.same({ { rid = "s1", device_id = "2061", direction = "up", duration = "5000" } },
						params_of(c4, "HUE_SCENE_DIM"))
				end)

			it("This scene, another scene lit the room: a bottom hold does nothing (L43)", function()
				local env, c4 = lost(SCENE, 60)
				hold(env, c4, 1)
				release(env, 1)
				assert.same({}, c4.sent)
			end)

			it("a top hold from a room that is off still recalls at 1 %, in either mode", function()
				for _, mode in ipairs(MODES) do
					local env, c4 = tracked(mode)
					hold(env, c4, 0)
					assert.equal("1", params_of(c4, "HUE_SCENE_RECALL")[1].brightness, mode)
				end
			end)

			it("taps while another scene lit the room: top plays this scene, bottom turns the room off", function()
				for _, mode in ipairs(MODES) do
					local env, c4 = lost(mode, 60)
					tap(env, 0)
					assert.same({ { rid = "s1", action = "active", duration = "3000", urgent = "true" } },
						params_of(c4, "HUE_SCENE_RECALL"), mode)
					assert.same({ { 0, 100, 3000 } }, changing(c4), mode)
				end
				local env, c4 = lost(SCENE, 60)
				tap(env, 1)
				assert.same({ { rid = "s1", urgent = "true" } }, params_of(c4, "HUE_SCENE_OFF"), "This scene: at once")
				assert.same({ { 0, 0, 0 } }, changing(c4))
			end)

			it("Room/zone lights: a bottom tap fades the lit room over the share of its level, the LEDs on till the end",
				function()
					local env, c4 = lost(LIGHTS, 60)
					tap(env, 1)
					assert.same({ { rid = "s1", duration = "1800", urgent = "true" } }, params_of(c4, "HUE_SCENE_OFF"))
					assert.same({ { 0, 0, 1800 } }, changing(c4), "the tile reads 0 and stays there")
					state(env, "inactive", { reason = "recall" })
					group(env, { on = "false" })
					assert.same({}, led_states(c4), "held back while the room fades")
					c4.advance(1800)
					assert.same({ 0 }, levels(c4))
					assert.same({ false }, led_states(c4))
				end)

			it("Room/zone lights: a press stops that fade with the room lit at the estimate, this scene not held",
				function()
					local env, c4 = lost(LIGHTS, 60)
					tap(env, 1)
					group(env, { on = "false" })
					c4.advance(900)
					tap(env, 0) -- outside the double-tap window of button 1: a stop
					assert.same({ { rid = "s1", device_id = "2061", direction = "stop", level = "30" } },
						params_of(c4, "HUE_SCENE_DIM"))
					assert.same({ 0 }, levels(c4), "the tile stays 0")
					assert.is_not_true(c4.persist.held_on)
					assert.same({}, led_states(c4), "the room is still lit")
					assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"), "the top press only stopped")
				end)

			it("the toggle button follows the keypad: room off with Room/zone lights, this scene with This scene",
				function()
					local env, c4 = lost(LIGHTS, 60)
					tap(env, 2)
					assert.same({ { rid = "s1", duration = "1800", urgent = "true" } }, params_of(c4, "HUE_SCENE_OFF"))
					env, c4 = lost(SCENE, 60)
					tap(env, 2)
					assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
					assert.same({}, messages(c4, "HUE_SCENE_OFF"))
				end)

			it("a time-based scene's keypad follows the room too: its toggle tap stops the room, its hold dims it",
				function()
					local env, c4 = load_scene({ rid = "s1", follow = false })
					configure(env, SMART)
					state(env, "inactive", { reason = "hello" })
					group(env, { on = "true", level = "50" })
					c4.calls, c4.sent = {}, {}
					tap(env, 2)
					assert.equal(1, #messages(c4, "HUE_SCENE_OFF"))
					c4.advance(5000)
					hold(env, c4, 0)
					assert.same({ { rid = "s1", device_id = "2061", direction = "up", duration = "5000" } },
						params_of(c4, "HUE_SCENE_DIM"))
					assert.same({}, messages(c4, "HUE_SCENE_RECALL"))
				end)
		end)
	end)

	describe("time-based scenes (docs/smart-scenes-design.md)", function()
		-- What a time-based device sends to start: the bridge activates a smart
		-- entry whatever the action, so the device sends Hue's own choice.
		local START = { rid = "s1", action = "active" }

		local function changed(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")) do out[#out + 1] = p.LIGHT_BRIGHTNESS_CURRENT end
			return out
		end

		-- { current, target, rate } of every CHANGING, in order.
		local function changing(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")) do
				out[#out + 1] = { p.LIGHT_BRIGHTNESS_CURRENT, p.LIGHT_BRIGHTNESS_TARGET, p.RATE }
			end
			return out
		end

		local function group(env, params)
			params.rid = params.rid or "s1"
			env.ExecuteCommand("HUE_SCENE_GROUP", params)
		end

		local function params_of(c4, command)
			local out = {}
			for _, m in ipairs(messages(c4, command)) do out[#out + 1] = m.params end
			return out
		end

		-- SMART with some fields replaced ("" drops one, as Director would).
		local function smart_with(extra)
			local params = {}
			for k, v in pairs(SMART) do params[k] = v end
			for k, v in pairs(extra or {}) do params[k] = v end
			return params
		end

		describe("the kind (Decision 1)", function()
			it("is persisted from HUE_SCENE_CONFIGURE and named in the hello after a restart", function()
				local env, c4 = load_scene({ rid = "s1" })
				configure(env, SMART)
				assert.equal("smart_scene", c4.persist.hue_kind)

				local _, again = load_scene({ rid = "s1", name = "Golden hours 4", kind = "smart_scene" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_HELLO",
					params = { rid = "s1", device_id = "2061", name = "Golden hours 4", kind = "smart_scene" } } },
					again.sent)
			end)

			it("is an ordinary scene when a configure names none (a bridge from before time-based scenes)", function()
				local env, c4 = load_scene({ rid = "s1", kind = "smart_scene" })
				local params = {}
				for k, v in pairs(CONFIGURE) do params[k] = v end
				params.kind = nil
				env.ExecuteCommand("HUE_SCENE_CONFIGURE", params)
				assert.equal("scene", c4.persist.hue_kind)
				assert.equal(LINKED_STATUS, env.Properties["Status"])
			end)

			it("takes a kind it does not know as an ordinary scene, with a warning", function()
				local lines = {}
				log.sink = function(line) lines[#lines + 1] = line end
				local env, c4 = load_scene({ rid = "s1" })
				configure(env, { kind = "entertainment" })
				assert.equal("scene", c4.persist.hue_kind)
				local warned = false
				for _, line in ipairs(lines) do
					if line:find("^%[WARN%] Hue Scene: HUE_SCENE_CONFIGURE with unknown kind entertainment") then
						warned = true
					end
				end
				assert.is_true(warned)
			end)

			it("ignores a persisted kind it does not know: the hello names none", function()
				local _, c4 = load_scene({ rid = "s1", kind = "sparkly" })
				assert.same({ rid = "s1", device_id = "2061" }, messages(c4, "HUE_SCENE_HELLO")[1].params)
			end)
		end)

		describe("on state (Decision 2)", function()
			it("follows Hue's active and inactive, without the on rule's held_on", function()
				local env, c4 = smart_scene("inactive")
				local proxy = capture_proxy(c4)
				state(env, "active", { reason = "event" })
				assert.same({ 100 }, changed(c4))
				assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"))
				assert.is_nil(c4.persist.held_on, "never held on")
				state(env, "inactive", { reason = "event" })
				assert.same({ 100, 0 }, changed(c4))
				local all = with_command(proxy, "MATCH_LED_STATE")
				assert.same(leds(false), { all[4], all[5], all[6] })
			end)

			it("turns off with Hue's inactive even after a dim from its own keypad", function()
				local env, c4 = smart_scene("active")
				group(env, { on = "true", level = "60" })
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				fire(c4, 400)
				env.ReceivedFromProxy(200, "DO_RELEASE", {})
				group(env, { level = "75" })
				assert.equal(2, #messages(c4, "HUE_SCENE_DIM"), "up, then stop")
				assert.is_nil(c4.persist.held_on, "a hold does not hold it on")
				state(env, "inactive", { reason = "event" })
				assert.same({ 60, 75, 0 }, changed(c4))
			end)

			it("is not turned off by its group going off or another scene alone: its STATE does that", function()
				local env, c4 = smart_scene("active")
				group(env, { on = "false" })
				group(env, { other_active = "true" })
				assert.same({}, changed(c4))
				state(env, "inactive", { reason = "event" })
				assert.same({ 0 }, changed(c4))
			end)

			it("leaves the on rule to ordinary scenes: one stays on when Hue calls it inactive", function()
				local env, c4 = known_scene("static")
				state(env, "inactive", { reason = "event" })
				assert.same({}, changed(c4))
				assert.is_true(c4.persist.held_on)
			end)

			it("drops a held-on state when Re-link makes an ordinary scene's device time-based", function()
				local env, c4 = known_scene("static")
				assert.is_true(c4.persist.held_on)
				configure(env, SMART)
				assert.is_false(c4.persist.held_on)
				state(env, "inactive", { reason = "hello" })
				assert.same({ 100, 0 }, changed(c4), "the configure re-reports, then Hue's inactive turns it off")
			end)
		end)

		describe("ON, OFF, TOGGLE and taps (Decisions 3 and 5)", function()
			it("ON from off starts the scene without a ramp or a level; the fallback assumes it runs", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "100", RATE = "400" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_RECALL", params = START } }, c4.sent,
					"no duration, no brightness")
				assert.same({ { 0, 100, 400 } }, changing(c4))
				assert.same({ 2000 }, delays(c4), "the 2 s fallback, and nothing to follow")
				fire(c4, 2000)
				assert.same({ 100 }, changed(c4))
				assert.equal(SMART_STATUS .. "; now Shine (from sunset)", env.Properties["Status"])
				state(env, "inactive", { reason = "resync" })
				assert.same({ 100, 0 }, changed(c4), "an assumption, not a report: a later inactive corrects it")
			end)

			it("ON settles with the bridge's STATE active", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "ON", {})
				state(env, "active", { reason = "event" })
				assert.same({ 100 }, changed(c4))
				assert.same({}, delays(c4))
				state(env, "active", { reason = "recall" })
				assert.same({ 100 }, changed(c4), "the recall's own STATE changes nothing more")
			end)

			it("OFF asks the bridge to stop it and turn the group off; the inactive STATE settles it", function()
				local env, c4 = smart_scene("active")
				env.ReceivedFromProxy(5001, "OFF", {})
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_OFF", params = { rid = "s1" } } }, c4.sent)
				assert.same({ { 100, 0, 0 } }, changing(c4))
				state(env, "inactive", { reason = "recall" })
				assert.same({ 0 }, changed(c4))
				assert.equal(SMART_STATUS .. "; not running", env.Properties["Status"])
				assert.same({}, delays(c4))
			end)

			it("OFF (the slider to 0) assumes the scene stopped when the bridge never answers", function()
				local env, c4 = smart_scene("active")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0", RATE = "0" })
				assert.equal("HUE_SCENE_OFF", last_sent(c4).command)
				fire(c4, 2000)
				assert.same({ 0 }, changed(c4))
				assert.equal(SMART_STATUS .. "; not running", env.Properties["Status"])
			end)

			it("TOGGLE and keypad taps go by Hue's status", function()
				local env, c4 = smart_scene("active")
				env.ReceivedFromProxy(5001, "TOGGLE", {})
				assert.equal("HUE_SCENE_OFF", last_sent(c4).command)
				state(env, "inactive", { reason = "recall" })
				env.ReceivedFromProxy(5001, "TOGGLE", {})
				assert.same({ id = BRIDGE_ID, command = "HUE_SCENE_RECALL", params = START }, last_sent(c4))
				state(env, "active", { reason = "recall" })
				env.ReceivedFromProxy(201, "DO_CLICK", {})
				assert.equal("HUE_SCENE_OFF", last_sent(c4).command)
				state(env, "inactive", { reason = "recall" })
				env.ReceivedFromProxy(200, "DO_CLICK", {})
				assert.same({ id = BRIDGE_ID, command = "HUE_SCENE_RECALL", params = START }, last_sent(c4))
			end)
		end)

		describe("the slider from off below 100 (Decision 4)", function()
			it("starts the scene, then moves the room once the bridge reports the group on with a level", function()
				local env, c4 = smart_scene("inactive")
				local proxy = capture_proxy(c4)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "800" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_RECALL", params = START } }, c4.sent)
				assert.same({ { 0, 40, 800 } }, changing(c4))
				assert.same({ 1500, 2000 }, delays(c4), "what follows, and the start's fallback")

				state(env, "active", { reason = "event" })
				state(env, "active", { reason = "recall" })
				assert.same({}, changed(c4), "the move closes the proxy's transaction, not the start")
				assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"), "the LEDs follow the start")
				assert.same({}, params_of(c4, "HUE_SCENE_LEVEL"), "not before the slot's look is on")

				group(env, { on = "true", level = "100" })
				assert.same({ { rid = "s1", device_id = "2061", level = "40", rate = "800" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
				assert.same({}, changed(c4), "the slot's level is not shown on the way to 40")
				assert.equal(1, #changing(c4), "no second CHANGING")
				assert.same({ 1800 }, delays(c4), "the move's fallback: the ramp plus 1 s")

				group(env, { level = "40.2" })
				assert.same({ 40 }, changed(c4))
				assert.is_nil(c4.persist.held_on)
			end)

			it("moves the room 1.5 s after the start when no group report comes; the move's fallback reports it", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				state(env, "active", { reason = "event" })
				assert.same({ 1500 }, delays(c4))
				fire(c4, 1500)
				assert.same({ { rid = "s1", device_id = "2061", level = "35", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
				assert.same({ 1000 }, delays(c4))
				fire(c4, 1000)
				assert.same({ 35 }, changed(c4))
			end)

			it("follows a report of the group on alone when its level is known (unchanged, so not sent again)", function()
				local env, c4 = smart_scene("inactive")
				group(env, { level = "60" })
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "30", RATE = "0" })
				state(env, "active", { reason = "event" })
				group(env, { on = "true" })
				assert.equal(1, #messages(c4, "HUE_SCENE_LEVEL"))
			end)

			it("moves the room before any STATE confirmed the start, and that move's fallback assumes the start", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				fire(c4, 1500)
				assert.equal(1, #messages(c4, "HUE_SCENE_LEVEL"))
				assert.same({ 1000 }, delays(c4), "the move replaced the start's fallback")
				fire(c4, 1000)
				assert.same({ 35 }, changed(c4))
				assert.equal(SMART_STATUS .. "; now Shine (from sunset)", env.Properties["Status"])
			end)

			it("lets a late STATE active only confirm the start; the move's own report closes the transaction", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				fire(c4, 1500)
				state(env, "active", { reason = "recall" })
				assert.same({}, changed(c4))
				group(env, { level = "35.4" })
				assert.same({ 35 }, changed(c4))
				assert.same({ 1000 }, delays(c4), "only the throttle window is left")
			end)

			it("drops what follows when the start fails (STATE inactive) and closes at 0", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				state(env, "inactive", { reason = "recall" })
				assert.same({ 0 }, changed(c4))
				assert.same({}, delays(c4))
				c4.fire_timers()
				assert.same({}, params_of(c4, "HUE_SCENE_LEVEL"))

				env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				fire(c4, 1500) -- the move went out before any STATE
				state(env, "inactive", { reason = "recall" })
				assert.same({ 0 }, changed(c4))
				assert.same({}, delays(c4), "the move's fallback cannot assume the start any more")
			end)

			it("drops what follows when the group goes off first, and closes with what is known", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				state(env, "active", { reason = "event" })
				group(env, { on = "false" })
				assert.same({ 100 }, changed(c4), "running as far as Hue has said")
				assert.same({}, delays(c4))
				state(env, "inactive", { reason = "event" })
				assert.same({ 100, 0 }, changed(c4))
				assert.same({}, params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("takes a second target before the slot's look is on as the level that follows, with no second start", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "60", RATE = "500" })
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
				assert.same({ { 0, 35, 0 }, { 0, 60, 500 } }, changing(c4))
				state(env, "active", { reason = "event" })
				group(env, { on = "true", level = "90" })
				assert.same({ { rid = "s1", device_id = "2061", level = "60", rate = "500" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("takes a target that arrives while a plain start is on its way as a level to follow", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "ON", {})
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "30", RATE = "0" })
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
				assert.same({ 1500, 2000 }, delays(c4))
				state(env, "active", { reason = "event" })
				assert.same({}, changed(c4), "the move closes the transaction")
				fire(c4, 1500)
				assert.same({ { rid = "s1", device_id = "2061", level = "30", rate = "0" } },
					params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("plays the scene as its slot has it at 100: nothing follows the start", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "100", RATE = "0" })
				assert.same({ 2000 }, delays(c4))
				state(env, "active", { reason = "event" })
				group(env, { on = "true", level = "85" })
				assert.same({}, params_of(c4, "HUE_SCENE_LEVEL"))
				assert.same({ 100, 85 }, changed(c4))
			end)

			it("SET_BRIGHTNESS_STOP before the level follows drops it and reports what is known", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				state(env, "active", { reason = "event" })
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.same({ 100 }, changed(c4))
				assert.same({}, delays(c4))
				group(env, { on = "true", level = "90" })
				assert.same({}, params_of(c4, "HUE_SCENE_LEVEL"))
			end)

			it("drops what follows when the bridge is unbound", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "35", RATE = "0" })
				c4.bindings = {}
				env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
				assert.same({}, delays(c4))
			end)
		end)

		describe("holds (Decisions 4 and 6)", function()
			local function dims(c4)
				return params_of(c4, "HUE_SCENE_DIM")
			end

			it("holding top while off starts the scene, then dims up while held once the group report comes", function()
				local env, c4 = smart_scene("inactive")
				local proxy = capture_proxy(c4)
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				fire(c4, 400)
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_RECALL", params = START } }, c4.sent,
					"no 1 % start: an activate has no brightness")
				assert.same({ { 0, 100, 5000 } }, changing(c4))
				assert.equal(0, #with_command(proxy, "MATCH_LED_STATE"), "the LEDs wait for Hue's status")
				state(env, "active", { reason = "event" })
				assert.same(leds(true), with_command(proxy, "MATCH_LED_STATE"))
				assert.same({}, changed(c4))
				assert.same({}, dims(c4))

				group(env, { on = "true", level = "70" })
				assert.same({ { rid = "s1", device_id = "2061", direction = "up", duration = "5000" } }, dims(c4))
				assert.same({ 70 }, changed(c4), "the tile starts from the slot's level")
				env.ReceivedFromProxy(200, "DO_RELEASE", {})
				assert.same({ rid = "s1", device_id = "2061", direction = "stop" }, dims(c4)[2])
				assert.is_nil(c4.persist.held_on)
			end)

			it("holding top while off dims up 1.5 s after the start when no group report comes", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				fire(c4, 400)
				state(env, "active", { reason = "event" })
				assert.same({ 1500 }, delays(c4))
				fire(c4, 1500)
				assert.same({ { rid = "s1", device_id = "2061", direction = "up", duration = "5000" } }, dims(c4))
				env.ReceivedFromProxy(200, "DO_RELEASE", {})
				assert.equal("stop", dims(c4)[2].direction)
			end)

			it("a release before the dim follows leaves the scene started, with no dim and no stop", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(200, "DO_PUSH", {})
				fire(c4, 400)
				env.ReceivedFromProxy(200, "DO_RELEASE", {})
				assert.equal(0, fire(c4, 1500), "nothing follows any more")
				state(env, "active", { reason = "event" })
				group(env, { on = "true", level = "70" })
				assert.same({}, dims(c4))
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
				assert.equal(0, #messages(c4, "HUE_SCENE_OFF"))
				assert.same({ 100, 70 }, changed(c4), "the tile follows the scene once Hue says it runs")
			end)

			it("holding bottom while off does nothing, as for scenes", function()
				local env, c4 = smart_scene("inactive")
				env.ReceivedFromProxy(201, "DO_PUSH", {})
				fire(c4, 400)
				env.ReceivedFromProxy(201, "DO_RELEASE", {})
				assert.same({}, c4.sent)
			end)

			it("while it runs, holds dim the room and the slider moves it, as for scenes", function()
				local env, c4 = smart_scene("active")
				group(env, { on = "true", level = "50" })
				fire(c4, 1000) -- the level report's throttle window
				c4.sent = {}
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "30", RATE = "0" })
				assert.same({ { id = BRIDGE_ID, command = "HUE_SCENE_LEVEL",
					params = { rid = "s1", device_id = "2061", level = "30", rate = "0" } } }, c4.sent)
				group(env, { level = "30" })
				env.ReceivedFromProxy(201, "DO_PUSH", {})
				fire(c4, 400)
				env.ReceivedFromProxy(201, "DO_RELEASE", {})
				assert.same({
					{ rid = "s1", device_id = "2061", direction = "down", duration = "5000" },
					{ rid = "s1", device_id = "2061", direction = "stop" },
				}, dims(c4))
				assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"))
			end)
		end)

		describe("Recall As (Decision 12)", function()
			it("is hidden after late init on a time-based device and shown on an ordinary one", function()
				local _, smart = load_scene({ rid = "s1", kind = "smart_scene" })
				assert.same({ { "Recall As", 1 } }, attribs_of(smart, "Recall As"))
				local _, plain = load_scene({ rid = "s1" })
				assert.same({ { "Recall As", 0 } }, attribs_of(plain, "Recall As"))
			end)

			it("is shown or hidden again whenever a configure changes the kind, and only then", function()
				local env, c4 = load_scene({ rid = "s1" })
				c4.calls = {}
				configure(env)
				configure(env, SMART)
				configure(env, SMART)
				configure(env)
				assert.same({ { "Recall As", 1 }, { "Recall As", 0 } }, c4.calls_to("SetPropertyAttribs"))
			end)

			it("is applied once, at late init, when a configure that came before it names the kind", function()
				local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
				stub_attribs(c4)
				c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
				configure(env, SMART)
				assert.same({}, c4.calls_to("SetPropertyAttribs"), "never before late init")
				env.OnDriverLateInit("DIT_STARTUP")
				assert.same({ { "Recall As", 1 } }, attribs_of(c4, "Recall As"))
			end)

			it("never stops late init: on a runtime without SetPropertyAttribs, or when it fails", function()
				local env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
				c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
				c4.persist.hue_rid = "s1"
				c4.persist.hue_kind = "smart_scene"
				assert.has_no.errors(function() env.OnDriverLateInit("DIT_STARTUP") end)
				assert.equal(1, #messages(c4, "HUE_SCENE_HELLO"))

				env, c4 = fake.load_driver("hue_scene", {}, { device_id = SCENE_ID })
				c4.SetPropertyAttribs = function() error("Director says no") end
				c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
				c4.persist.hue_rid = "s1"
				c4.persist.hue_kind = "smart_scene"
				assert.has_no.errors(function() env.OnDriverLateInit("DIT_STARTUP") end)
				assert.equal(1, #messages(c4, "HUE_SCENE_HELLO"))
			end)
		end)

		describe("Status (Decision 13)", function()
			it("names the slot it plays while it runs, and says when it does not", function()
				local env = smart_scene("inactive")
				assert.equal(SMART_STATUS .. "; not running", env.Properties["Status"])
				state(env, "active", { reason = "event" })
				assert.equal(SMART_STATUS .. "; now Shine (from sunset)", env.Properties["Status"])
				state(env, "active", { reason = "event", slot_name = "Relax", slot_start = "16:00" })
				assert.equal(SMART_STATUS .. "; now Relax (from 16:00)", env.Properties["Status"])
				state(env, "active", { reason = "recall" })
				assert.equal(SMART_STATUS .. "; now Relax (from 16:00)", env.Properties["Status"],
					"a STATE without a slot keeps the one known")
				state(env, "inactive", { reason = "event" })
				assert.equal(SMART_STATUS .. "; not running", env.Properties["Status"])
			end)

			it("says running while the slot is unknown, and names only the scene before any status", function()
				local env = load_scene({ rid = "s1" })
				configure(env, smart_with({ name = "Natural light", group_name = "Living Room", group_type = "room",
					slot_name = "", slot_start = "" }))
				assert.equal("Hue time-based scene Natural light in Living Room", env.Properties["Status"])
				state(env, "active", { reason = "event" })
				assert.equal("Hue time-based scene Natural light in Living Room; running", env.Properties["Status"])
			end)

			it("takes the slot as each configure sends it", function()
				local env = smart_scene("active")
				configure(env, smart_with({ slot_name = "Arise", slot_start = "07:00" }))
				assert.equal(SMART_STATUS .. "; now Arise (from 07:00)", env.Properties["Status"])
				configure(env, smart_with({ slot_name = "", slot_start = "" }))
				assert.equal(SMART_STATUS .. "; running", env.Properties["Status"])
			end)

			it("gives way to the deleted-in-Hue text", function()
				local env = smart_scene("active")
				configure(env, smart_with({ state = "gone" }))
				assert.equal("Scene deleted in Hue; ON does nothing; Link or Forget Device", env.Properties["Status"])
			end)
		end)
	end)

	describe("tap ramps and tap stops (#421, docs/tap-stop-design.md §10.1)", function()
		-- An ordinary scene Hue reports `active`, its group reported lit at
		-- `level` (none for nil), in "This scene" unless opts names another
		-- load; every timer run out and the recording cleared.
		local function scene(active, level, opts)
			local env, c4 = known_scene(active, opts)
			if level then
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = tostring(level) })
			end
			c4.advance(5000)
			c4.calls, c4.sent = {}, {}
			return env, c4
		end

		local function action(env, button, act)
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = tostring(button), ACTION = act })
		end
		local function press(env, button) action(env, button, "1") end
		local function click(env, button) action(env, button, "2") end
		local function release(env, button) action(env, button, "0") end
		local function tap(env, button)
			press(env, button)
			click(env, button)
		end

		-- Params of every SendToDevice with that command, in order.
		local function params_of(c4, command)
			local out = {}
			for _, m in ipairs(messages(c4, command)) do out[#out + 1] = m.params end
			return out
		end

		-- Every LIGHT_BRIGHTNESS_CURRENT the proxy heard as CHANGED, in order.
		local function levels(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")) do out[#out + 1] = p.LIGHT_BRIGHTNESS_CURRENT end
			return out
		end

		-- Every CHANGING as { current, target, rate }, in order.
		local function changing(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")) do
				out[#out + 1] = { p.LIGHT_BRIGHTNESS_CURRENT, p.LIGHT_BRIGHTNESS_TARGET, p.RATE }
			end
			return out
		end

		-- Every MATCH_LED_STATE the Top Button Link (200) heard, in order.
		local function led_states(c4)
			local out = {}
			for _, args in ipairs(c4.calls_to("SendToProxy")) do
				if args[1] == 200 and args[2] == "MATCH_LED_STATE" then out[#out + 1] = args[3].STATE end
			end
			return out
		end

		-- The HUE_SCENE_DIM a stop sends at `level`: the group's dimming stop.
		local function stop_at(level)
			return { rid = "s1", device_id = "2061", direction = "stop", level = level }
		end

		describe("idle taps (S-D1, S-D2)", function()
			it("top or toggle from off fades the scene in over the whole click rate up, urgent (S-D1)", function()
				for _, button in ipairs({ 0, 2 }) do
					local env, c4 = scene("inactive")
					tap(env, button)
					assert.same({ { rid = "s1", action = "active", duration = "3000", urgent = "true" } },
						params_of(c4, "HUE_SCENE_RECALL"), "button " .. button)
					assert.same({ { 0, 100, 3000 } }, changing(c4))
					assert.same({}, levels(c4))
				end
			end)

			it("top on a scene dimmed below 100 fades it in over the rest of the rate", function()
				local env, c4 = scene("static", 40)
				state(env, "inactive") -- Hue calls a dimmed scene inactive; the on rule keeps it on
				tap(env, 0)
				assert.same({ { rid = "s1", action = "active", duration = "1800", urgent = "true" } },
					params_of(c4, "HUE_SCENE_RECALL"))
				assert.same({ { 40, 100, 1800 } }, changing(c4))
			end)

			it("top on a scene Hue reports active at 100 sends nothing to Hue and reports the level", function()
				for _, level in ipairs({ false, 100, 99.6 }) do -- none reported reads as 100
					local env, c4 = scene("static", level or nil)
					tap(env, 0)
					assert.same({}, c4.sent, tostring(level))
					assert.same({}, changing(c4))
					assert.same({ 100 }, levels(c4))
					assert.same({ 600 }, delays(c4), "no ramp, no fallback: only the tap's count window (#432 D6)")
				end
			end)

			-- Until #469 the tile showed the room at 100 here, so the CHANGING
			-- started from 100; since D1 it follows the scene alone and reads 0.
			it("top on a scene whose keypad reads on only because something else lights its room recalls it over the "
				.. "whole rate, from the tile's 0 (#469 D1, D10)", function()
					local env, c4 = scene("inactive", nil, { rid = "s1", follow = false }) -- Room/zone lights
					env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = "100" })
					env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", other_active = "true" })
					c4.advance(5000)
					c4.calls, c4.sent = {}, {}
					tap(env, 0)
					assert.same({ { rid = "s1", action = "active", duration = "3000", urgent = "true" } },
						params_of(c4, "HUE_SCENE_RECALL"))
					assert.same({ { 0, 100, 3000 } }, changing(c4), "the tile reads 0: another scene lights the room")
				end)

			it("top on a scene held on at 100 that Hue no longer calls active recalls its look at once", function()
				local env, c4 = scene("static", 100)
				state(env, "inactive") -- a lamp changed in the Hue app: no longer the scene as designed
				tap(env, 0)
				assert.same({ { rid = "s1", action = "active", urgent = "true" } }, params_of(c4, "HUE_SCENE_RECALL"))
				assert.same({ { 100, 100, 0 } }, changing(c4))
			end)

			it("bottom, or toggle while on, fades the group out over the click rate down's share of the level (S-D2)",
				function()
					for _, button in ipairs({ 1, 2 }) do
						local env, c4 = scene("static", 40)
						tap(env, button)
						assert.same({ { rid = "s1", duration = "1200", urgent = "true" } }, params_of(c4, "HUE_SCENE_OFF"),
							"button " .. button)
						assert.same({ { 40, 0, 1200 } }, changing(c4))
					end
				end)

			it("bottom on a scene that shows off turns its group off at once, as before, with nothing to stop", function()
				local env, c4 = scene("inactive")
				tap(env, 1)
				assert.same({ { rid = "s1", urgent = "true" } }, params_of(c4, "HUE_SCENE_OFF"))
				assert.same({ { 0, 0, 0 } }, changing(c4))
				assert.same({ 600, 2000 }, delays(c4), "the off's fallback, no ramp; the tap's count window (#432 D6)")
				tap(env, 0)
				assert.equal(0, #messages(c4, "HUE_SCENE_DIM"), "nothing to stop: the press is a tap")
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
			end)

			it("with nothing known yet, top fades in and bottom fades out over the whole rate", function()
				local env, c4 = load_scene({ rid = "s1" })
				configure(env)
				c4.calls, c4.sent = {}, {}
				tap(env, 0)
				assert.same({ { 0, 100, 3000 } }, changing(c4))
				env, c4 = load_scene({ rid = "s1" })
				configure(env)
				c4.calls, c4.sent = {}, {}
				tap(env, 1)
				assert.same({ { rid = "s1", duration = "3000", urgent = "true" } }, params_of(c4, "HUE_SCENE_OFF"))
				assert.same({ { 100, 0, 3000 } }, changing(c4))
			end)

			-- Until #430 the scene declared no click rates and always tapped at
			-- the 3000 ms defaults; #430 D21 shows them in Composer.
			it("a tap uses a changed click rate, persisted and confirmed to the proxy (#430 D21)", function()
				local env, c4 = scene("inactive")
				env.ReceivedFromProxy(5001, "SET_CLICK_RATE_UP", { RATE = "1000" })
				env.ReceivedFromProxy(5001, "SET_CLICK_RATE_DOWN", { RATE = "500" })
				assert.same({ "1000" }, notifies(c4, "CLICK_RATE_UP"), "the bare value the proxy stores")
				assert.same({ "500" }, notifies(c4, "CLICK_RATE_DOWN"))
				assert.equal(1000, c4.persist.click_rate_up)
				assert.equal(500, c4.persist.click_rate_down)
				tap(env, 0)
				assert.same({ { rid = "s1", action = "active", duration = "1000", urgent = "true" } },
					params_of(c4, "HUE_SCENE_RECALL"))
				assert.same({ { 0, 100, 1000 } }, changing(c4))

				env, c4 = scene("static", 40)
				env.ReceivedFromProxy(5001, "SET_CLICK_RATE_DOWN", { RATE = "500" })
				tap(env, 1)
				assert.same({ { rid = "s1", duration = "200", urgent = "true" } }, params_of(c4, "HUE_SCENE_OFF"),
					"the share of 500 ms for the 40 % shown")
				env.ReceivedFromProxy(5001, "SET_CLICK_RATE_UP", { RATE = "7000000" })
				assert.same({ "3000" }, notifies(c4, "CLICK_RATE_UP"), "above 6 000 000 ms: refused, the rate kept")
			end)
		end)

		describe("the stop (S-D3, D4, D5)", function()
			it("a press outside the window, on any button, stops the fade with the group's dimming stop", function()
				for _, button in ipairs({ 0, 1, 2 }) do
					local env, c4 = scene("inactive")
					tap(env, 0) -- 0 to 100 over 3000 ms
					c4.advance(900)
					press(env, button)
					assert.same({ stop_at("30") }, params_of(c4, "HUE_SCENE_DIM"), "button " .. button)
					assert.same({ 30 }, levels(c4), "the estimate at once")
					click(env, button)
					assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"), "the click is swallowed")
					assert.equal(0, #messages(c4, "HUE_SCENE_OFF"))
					assert.equal(0, #messages(c4, "HUE_SCENE_LEVEL"), "never a level: the scene keeps its look")
					assert.same({ 600 }, delays(c4), "no ramp, no fallback: only the press's tap count window (#432 D6)")
					assert.is_true(c4.persist.held_on, "a recall stopped partway: the scene played from here")
					c4.advance(15000)
					assert.same({ 30 }, levels(c4), "one CHANGED for the ramp")
					env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = "27.6" })
					assert.same({ 30, 28 }, levels(c4), "the bridge's later report corrects the estimate")
				end
			end)

			it("a stop partway down leaves the scene lit at the estimate and on, as before the off (S4)", function()
				local env, c4 = scene("static", 80)
				tap(env, 1) -- 80 to 0 over 2400 ms
				state(env, "inactive", { reason = "recall" })
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "false" })
				assert.same({}, levels(c4), "held back while the group fades")
				c4.advance(1200)
				press(env, 0)
				click(env, 0)
				assert.same({ stop_at("40") }, params_of(c4, "HUE_SCENE_DIM"))
				assert.same({ 40 }, levels(c4))
				assert.is_true(c4.persist.held_on, "the off never ended")
				assert.same({}, led_states(c4), "the LEDs never went off")
				assert.equal(0, #messages(c4, "HUE_SCENE_RECALL"), "the top press only stopped")
				env.ReceivedFromProxy(5001, "SYNCHRONIZE", {})
				assert.same({ 40, 40 }, levels(c4))
			end)

			it("stops at 1 % at the start of a fade in and near the end of a fade out: the scene stays lit", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				press(env, 1) -- 0 ms elapsed
				assert.same({ stop_at("1") }, params_of(c4, "HUE_SCENE_DIM"))
				assert.same({ 1 }, levels(c4))
				env, c4 = scene("static", 50)
				tap(env, 1) -- 50 to 0 over 1500 ms
				c4.advance(1490)
				press(env, 0)
				assert.same({ stop_at("1") }, params_of(c4, "HUE_SCENE_DIM"))
				assert.same({ 1 }, levels(c4))
			end)

			it("stops near the end of a fade in at the estimate there", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				c4.advance(2950)
				press(env, 1)
				assert.same({ stop_at("98") }, params_of(c4, "HUE_SCENE_DIM"))
				assert.same({ 98 }, levels(c4))
			end)

			it("a press within the window of the same button starts and stops nothing: the fade goes on (D4)", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				c4.advance(300)
				tap(env, 0) -- a double tap: the keypad's own event
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
				assert.equal(0, #messages(c4, "HUE_SCENE_DIM"))
				assert.same({}, levels(c4))
				c4.advance(300)
				press(env, 1)
				assert.same({ stop_at("20") }, params_of(c4, "HUE_SCENE_DIM"), "still fading: 600 of 3000 ms")
			end)

			it("a double tap on a scene already at 100 does nothing beyond the first tap's report", function()
				local env, c4 = scene("static")
				tap(env, 0)
				c4.advance(300)
				tap(env, 0)
				assert.same({}, c4.sent)
				assert.same({ 100 }, levels(c4))
			end)

			it("a stopping press held on holds from the stopped level: top up, bottom down, toggle by the on state",
				function()
					for _, case in ipairs({ { 0, "up", { 50, 100, 2500 } }, { 1, "down", { 50, 1, 2450 } },
						{ 2, "down", { 50, 1, 2450 } } }) do
						local env, c4 = scene("inactive")
						tap(env, 0)
						c4.advance(1500)
						press(env, case[1])
						c4.advance(400) -- the hold time
						local dims = params_of(c4, "HUE_SCENE_DIM")
						assert.same(stop_at("50"), dims[1], "button " .. case[1])
						assert.same({ rid = "s1", device_id = "2061", direction = case[2], duration = "5000" }, dims[2])
						local all = changing(c4)
						assert.same(case[3], all[#all])
						release(env, case[1])
						assert.same({ rid = "s1", device_id = "2061", direction = "stop" }, params_of(c4, "HUE_SCENE_DIM")[3],
							"the hold's own stop")
					end
				end)

			it("a click that finds a fade begun after its press stops it rather than tapping", function()
				local env, c4 = scene("static", 80)
				press(env, 1)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0", RATE = "4000" })
				c4.advance(200)
				click(env, 1)
				assert.same({ stop_at("76") }, params_of(c4, "HUE_SCENE_DIM"))
				assert.equal(1, #messages(c4, "HUE_SCENE_OFF"), "programming's off only")
			end)

			it("a hold that begins while a fade from programming runs holds from its estimate and ends it", function()
				local env, c4 = scene("static", 80)
				press(env, 0)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "4000" })
				c4.advance(400) -- the hold time
				local all = changing(c4)
				assert.same({ 76, 100, 1200 }, all[#all])
				assert.same({ { rid = "s1", device_id = "2061", direction = "up", duration = "5000" } },
					params_of(c4, "HUE_SCENE_DIM"), "no stop for the fade: the hold's dim replaces it")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.equal(1, #messages(c4, "HUE_SCENE_DIM"), "no fade left to stop")
			end)
		end)

		describe("SET_BRIGHTNESS_STOP and STOP_SCENE_RAMP (D7, D6)", function()
			it("stop a tap's fade at Hue as a tap does; with none running nothing goes to Hue", function()
				for _, command in ipairs({ "SET_BRIGHTNESS_STOP", "STOP_SCENE_RAMP" }) do
					local env, c4 = scene("inactive")
					tap(env, 0)
					c4.advance(600)
					env.ReceivedFromProxy(5001, command, {})
					assert.same({ stop_at("20") }, params_of(c4, "HUE_SCENE_DIM"), command)
					assert.same({ 20 }, levels(c4))
					assert.equal(0, #c4.active_timers())
					env.ReceivedFromProxy(5001, command, {})
					assert.equal(1, #messages(c4, "HUE_SCENE_DIM"), "nothing running: the stop only reports")
					assert.same({ 20, 20 }, levels(c4))
				end
			end)

			it("stop a timed recall or off from programming, Navigator or a lighting scene too (D6)", function()
				local env, c4 = scene("inactive")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "100", RATE = "2000" })
				assert.same({ { rid = "s1", action = "active", duration = "2000" } }, params_of(c4, "HUE_SCENE_RECALL"),
					"no tap: not urgent")
				c4.advance(1000)
				press(env, 1)
				assert.same({ stop_at("50") }, params_of(c4, "HUE_SCENE_DIM"), "a keypad press stops it")
				env, c4 = scene("static", 60)
				env.ReceivedFromProxy(5001, "RAMP_TO_LEVEL", { LEVEL = "0", TIME = "6000" })
				c4.advance(3000)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.same({ stop_at("30") }, params_of(c4, "HUE_SCENE_DIM"))
				assert.same({ 30 }, levels(c4))
			end)
		end)

		describe("reporting while a fade runs (D10)", function()
			it("sends CHANGING once, holds back what the fade explains, and CHANGED once at its end", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				assert.same({ true }, led_states(c4), "the LEDs light as the fade starts")
				state(env, "static", { reason = "recall" })
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = "70" })
				c4.advance(2999)
				assert.same({}, levels(c4))
				c4.advance(1)
				assert.same({ 70 }, levels(c4), "the scene's own level, at the end")
				assert.equal(1, #changing(c4))
				c4.advance(10000)
				assert.same({ 70 }, levels(c4), "no fallback CHANGED follows")
				assert.same({ true }, led_states(c4))
				assert.is_true(c4.persist.held_on)
			end)

			it("keeps the on rule through a fade: a status Hue changes during it still holds the scene on", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				state(env, "static", { reason = "recall" })
				state(env, "inactive", { reason = "event" })
				c4.advance(3000)
				assert.same({ 100 }, levels(c4))
				assert.is_true(c4.persist.held_on)
			end)

			it("lets the group off or another scene through while fading in, and ends the fade", function()
				for _, report in ipairs({ { rid = "s1", on = "false" }, { rid = "s1", other_active = "true" } }) do
					local env, c4 = scene("inactive")
					tap(env, 0)
					env.ExecuteCommand("HUE_SCENE_GROUP", report)
					assert.same({ 0 }, levels(c4), report.on and "group off" or "another scene")
					assert.same({ true, false }, led_states(c4))
					assert.same({ 600 }, delays(c4), "the fade and its fallback are over; the tap's count window (#432 D6)")
					press(env, 1)
					assert.equal(0, #messages(c4, "HUE_SCENE_DIM"), "nothing left to stop")
				end
			end)

			it("ends at a recall that fails: the bridge's inactive on a scene not held goes through", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				state(env, "inactive", { reason = "recall" })
				assert.same({ 0 }, levels(c4))
				assert.same({ true, false }, led_states(c4))
				assert.same({ 600 }, delays(c4), "only the tap's count window (#432 D6)")
			end)

			it("holds a fade out's inactive and group off until its end, the LEDs on; lets an on through", function()
				local env, c4 = scene("static", 60)
				tap(env, 1) -- 60 to 0 over 1800 ms
				state(env, "inactive", { reason = "recall" })
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "false" })
				assert.same({}, levels(c4))
				assert.same({}, led_states(c4), "on until the fade ends")
				assert.is_true(c4.persist.held_on)
				c4.advance(1800)
				assert.same({ 0 }, levels(c4))
				assert.same({ false }, led_states(c4))
				assert.is_false(c4.persist.held_on)

				env, c4 = scene("static", 60)
				tap(env, 1)
				state(env, "inactive", { reason = "recall" })
				state(env, "static", { reason = "event" }) -- recalled again, in the Hue app
				assert.same({ 60 }, levels(c4), "someone's recall: through at once")
				assert.same({ 600 }, delays(c4), "the fade is over; the tap's count window (#432 D6)")
				assert.is_true(c4.persist.held_on)
			end)

			it("ends a timed level move at a level outside it, and lets that level through", function()
				local env, c4 = scene("static", 80)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "3000" })
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", level = "60" })
				assert.same({}, levels(c4), "on the way: held back")
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", level = "20" })
				assert.same({ 20 }, levels(c4), "not this move's: through")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.equal(0, #messages(c4, "HUE_SCENE_DIM"), "nothing left to stop")
			end)
		end)

		describe("other commands during a fade (D11)", function()
			it("a brightness command replaces the fade, from its estimate, and leaves nothing to stop", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				c4.advance(1500)
				env.ReceivedFromProxy(5001, "OFF", {})
				assert.same({ 50, 0, 0 }, changing(c4)[2])
				assert.same({ rid = "s1" }, params_of(c4, "HUE_SCENE_OFF")[1])
				c4.advance(1000)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.equal(0, #messages(c4, "HUE_SCENE_DIM"))
			end)

			it("a Navigator slider during a fade recalls at its level at once, replacing the fade", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				c4.advance(600)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "30", RATE = "0" })
				assert.same({ rid = "s1", action = "active", brightness = "30" }, params_of(c4, "HUE_SCENE_RECALL")[2])
				assert.same({ 20, 30, 0 }, changing(c4)[2])
				press(env, 1)
				assert.equal(0, #messages(c4, "HUE_SCENE_DIM"), "nothing left to stop")
			end)

			it("a timed command replaces it with a fade of its own", function()
				local env, c4 = scene("inactive")
				tap(env, 0)
				c4.advance(1500)
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0", RATE = "2000" })
				assert.same({ rid = "s1", duration = "2000" }, params_of(c4, "HUE_SCENE_OFF")[1])
				assert.same({ 50, 0, 2000 }, changing(c4)[2])
				c4.advance(1000)
				press(env, 0)
				assert.same({ stop_at("25") }, params_of(c4, "HUE_SCENE_DIM"))
				assert.same({ 25 }, levels(c4), "stopped partway: lit at the estimate")
			end)
		end)

		describe("time-based scenes (S-D5)", function()
			it("keep their taps at once: no duration, no ramp, no stop; the double-tap window still applies", function()
				local env, c4 = smart_scene("inactive")
				tap(env, 0)
				assert.same({ { rid = "s1", action = "active" } }, params_of(c4, "HUE_SCENE_RECALL"))
				assert.same({ 600, 2000 }, delays(c4), "the start's fallback, and the tap's count window (#432 D6)")
				c4.advance(300)
				tap(env, 0) -- a double tap: the keypad's own event
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
				tap(env, 1) -- no ramp: a tap, not a stop
				assert.equal(0, #messages(c4, "HUE_SCENE_DIM"))
				assert.same({ { rid = "s1" } }, params_of(c4, "HUE_SCENE_OFF"))
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0", RATE = "2000" })
				assert.same({ rid = "s1" }, params_of(c4, "HUE_SCENE_OFF")[2], "a stop has no duration at Hue")
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_STOP", {})
				assert.equal(0, #messages(c4, "HUE_SCENE_DIM"))
			end)
		end)
	end)

	-- docs/turn-on-design.md: the rate parts of #430 on a Hue Scene device
	-- (D8 the default rate, D20 the rate range, D21 the click rates, D25
	-- DYNAMIC_ON / DYNAMIC_OFF); no On Mode (D1).
	describe("rates and turn-on (#430)", function()
		local RATE_CAPS = { brightness_rate_min = 0, brightness_rate_max = 6000000 }

		after_each(function() log.set_debug(false) end)

		-- Params of every SendToDevice with that command, in order.
		local function params_of(c4, command)
			local out = {}
			for _, m in ipairs(messages(c4, command)) do out[#out + 1] = m.params end
			return out
		end

		-- Every CHANGING as { current, target, rate }, in order.
		local function changing(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGING")) do
				out[#out + 1] = { p.LIGHT_BRIGHTNESS_CURRENT, p.LIGHT_BRIGHTNESS_TARGET, p.RATE }
			end
			return out
		end

		-- A known scene (`active`) whose proxy has sent the default brightness
		-- rate `rate` (none for nil), the recording cleared.
		local function with_default(active, rate)
			local env, c4 = known_scene(active)
			if rate then
				env.ReceivedFromProxy(5001, "UPDATE_BRIGHTNESS_RATE_DEFAULT", { RATE = tostring(rate) })
			end
			c4.calls, c4.sent = {}, {}
			return env, c4
		end

		local function tap(env, button)
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = tostring(button), ACTION = "1" })
			env.ReceivedFromProxy(5001, "BUTTON_ACTION", { BUTTON_ID = tostring(button), ACTION = "2" })
		end

		it("loads and reports the click rates at late init, and taps over them", function()
			local env, c4 = load_scene({ rid = "s1", persist = { click_rate_up = 1500 } })
			assert.same({ "1500" }, notifies(c4, "CLICK_RATE_UP"))
			assert.same({ "3000" }, notifies(c4, "CLICK_RATE_DOWN"), "never set: the default the scene used before")
			assert.same({ "5000" }, notifies(c4, "HOLD_RATE_UP"))
			configure(env)
			state(env, "inactive", { reason = "hello" })
			c4.calls, c4.sent = {}, {}
			tap(env, 0)
			assert.same({ { rid = "s1", action = "active", duration = "1500", urgent = "true" } },
				params_of(c4, "HUE_SCENE_RECALL"))
		end)

		it("sends the rate ranges at late init, after the settings, and on configure (D20)", function()
			local env, c4 = load_scene({ rid = "s1" })
			assert.same({ RATE_CAPS }, notifies(c4, "DYNAMIC_CAPABILITIES_CHANGED"))
			local order = {}
			for _, args in ipairs(c4.calls_to("SendToProxy")) do
				if args[2] == "HOLD_RATE_DOWN" or args[2] == "DYNAMIC_CAPABILITIES_CHANGED" then
					order[#order + 1] = args[2]
				end
			end
			assert.same({ "HOLD_RATE_DOWN", "DYNAMIC_CAPABILITIES_CHANGED" }, order)
			c4.calls = {}
			configure(env)
			assert.same({ RATE_CAPS }, notifies(c4, "DYNAMIC_CAPABILITIES_CHANGED"))
			c4.calls = {}
			configure(env, SMART)
			assert.same({ RATE_CAPS }, notifies(c4, "DYNAMIC_CAPABILITIES_CHANGED"), "a time-based scene too")
		end)

		it("ON, OFF, TOGGLE use the default rate; 0 until the proxy sends one (D8)", function()
			local env, c4 = with_default("inactive")
			env.ReceivedFromProxy(5001, "ON", {})
			assert.same({ { rid = "s1", action = "active" } }, params_of(c4, "HUE_SCENE_RECALL"), "instant, as before")
			assert.same({ { 0, 100, 0 } }, changing(c4))

			env, c4 = with_default("inactive", 2000)
			env.ReceivedFromProxy(5001, "ON", {})
			assert.same({ { rid = "s1", action = "active", duration = "2000" } }, params_of(c4, "HUE_SCENE_RECALL"),
				"the scene as designed, faded in; not urgent")
			assert.same({ { 0, 100, 2000 } }, changing(c4))
			assert.same({ 2000, 4000 }, delays(c4), "the fade's end, and the fallback that waits it out")

			env, c4 = with_default("static", 2000)
			env.ReceivedFromProxy(5001, "OFF", {})
			assert.same({ { rid = "s1", duration = "2000" } }, params_of(c4, "HUE_SCENE_OFF"))
			assert.same({ { 100, 0, 2000 } }, changing(c4))

			env, c4 = with_default("static", 1000)
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.same({ { rid = "s1", duration = "1000" } }, params_of(c4, "HUE_SCENE_OFF"))
			env.ReceivedFromProxy(5001, "TOGGLE", {})
			assert.same({ { rid = "s1", action = "active", duration = "1000" } }, params_of(c4, "HUE_SCENE_RECALL"),
				"a second TOGGLE goes by where the scene is heading")
		end)

		it("a SET_BRIGHTNESS_TARGET without a RATE uses the default rate; one with a RATE its own (D8)", function()
			local env, c4 = with_default("inactive", 1500)
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "50" })
			assert.same({ { rid = "s1", action = "active", duration = "1500", brightness = "50" } },
				params_of(c4, "HUE_SCENE_RECALL"))
			assert.same({ { 0, 50, 1500 } }, changing(c4))

			env, c4 = with_default("inactive", 1500)
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "50", RATE = "0" })
			assert.same({ { rid = "s1", action = "active", brightness = "50" } }, params_of(c4, "HUE_SCENE_RECALL"))

			env, c4 = with_default("static", 1500)
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0",
				LIGHT_BRIGHTNESS_TARGET_PRESET_ID = "2" })
			assert.same({ { rid = "s1", duration = "1500" } }, params_of(c4, "HUE_SCENE_OFF"),
				"a preset id changes nothing: a scene has no On Mode (D1)")

			env, c4 = with_default("inactive", 1500)
			env.ReceivedFromProxy(5001, "SET_LEVEL", { LEVEL = "50" })
			assert.same({ { rid = "s1", action = "active", brightness = "50" } }, params_of(c4, "HUE_SCENE_RECALL"),
				"the legacy SET_LEVEL keeps TIME absent as 0")
		end)

		it("keypad taps keep the click rates, whatever the default rate (D8)", function()
			local env, c4 = with_default("inactive", 2000)
			tap(env, 0)
			assert.same({ { rid = "s1", action = "active", duration = "3000", urgent = "true" } },
				params_of(c4, "HUE_SCENE_RECALL"))
			env, c4 = smart_scene("inactive")
			env.ReceivedFromProxy(5001, "UPDATE_BRIGHTNESS_RATE_DEFAULT", { RATE = "2000" })
			c4.calls, c4.sent = {}, {}
			tap(env, 2)
			assert.same({ { 0, 100, 0 } }, changing(c4), "a time-based scene's toggle tap acts at once (S-D5)")
		end)

		it("the default rate persists across a restart", function()
			local env, c4 = load_scene({ rid = "s1", persist = { brightness_rate_default = 2500 } })
			configure(env)
			state(env, "inactive", { reason = "hello" })
			c4.calls, c4.sent = {}, {}
			env.ReceivedFromProxy(5001, "ON", {})
			assert.equal("2500", params_of(c4, "HUE_SCENE_RECALL")[1].duration)
			env.ReceivedFromProxy(5001, "UPDATE_COLOR_RATE_DEFAULT", { RATE = "900" })
			assert.equal(900, c4.persist.color_rate_default, "kept, and never used by a scene")
		end)

		it("DYNAMIC_ON recalls, DYNAMIC_OFF turns off, over the default rate (D25)", function()
			local env, c4 = with_default("inactive")
			env.ReceivedFromProxy(5001, "DYNAMIC_ON", {})
			assert.same({ { rid = "s1", action = "active" } }, params_of(c4, "HUE_SCENE_RECALL"))
			assert.same({ { 0, 100, 0 } }, changing(c4))
			state(env, "static", { reason = "recall" })
			env.ReceivedFromProxy(5001, "DYNAMIC_OFF", {})
			assert.same({ { rid = "s1" } }, params_of(c4, "HUE_SCENE_OFF"))

			env, c4 = with_default("inactive", 1000)
			env.ReceivedFromProxy(5001, "DYNAMIC_ON", {})
			assert.same({ { rid = "s1", action = "active", duration = "1000" } }, params_of(c4, "HUE_SCENE_RECALL"))
			env, c4 = with_default("static", 1000)
			env.ReceivedFromProxy(5001, "DYNAMIC_OFF", {})
			assert.same({ { rid = "s1", duration = "1000" } }, params_of(c4, "HUE_SCENE_OFF"))
			assert.same({ { 100, 0, 1000 } }, changing(c4))
		end)

		it("logs the first DYNAMIC_ON and SET_BRIGHTNESS_TARGET at debug with their parameters (§7.3)", function()
			local env = with_default("inactive")
			local lines = {}
			log.set_debug(true)
			log.sink = function(line) lines[#lines + 1] = line end
			env.ReceivedFromProxy(5001, "DYNAMIC_ON", {})
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "0" })
			env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "60", RATE = "0" })
			local firsts = {}
			for _, line in ipairs(lines) do
				if line:find(": first ", 1, true) then firsts[#firsts + 1] = line end
			end
			assert.same({
				"[DEBUG] Hue Scene: first DYNAMIC_ON from the proxy: no parameters",
				"[DEBUG] Hue Scene: first SET_BRIGHTNESS_TARGET from the proxy: LIGHT_BRIGHTNESS_TARGET=40 RATE=0",
			}, firsts)
		end)
	end)

	-- #428, docs/offline-design.md: the bridge's link offline as one more
	-- blocker (D5), and its answers to a recall or a group command that did
	-- not land (D8, D9, §6.2 "undelivered").
	describe("the bridge's link and commands that do not land (#428)", function()
		local link = require("common.link")
		local SINCE = os.time() - 120 -- two minutes ago, in epoch seconds as the bridge sends it
		local NOT_ANSWERING = "Hue Bridge not answering since " .. link.clock(SINCE)

		local function offline(env, reason)
			env.ExecuteCommand("HUE_BRIDGE_LINK", { state = "offline", reason = reason or "not_answering",
				since = tostring(SINCE) })
		end

		local function online(env)
			env.ExecuteCommand("HUE_BRIDGE_LINK", { state = "online" })
		end

		-- scenes:undelivered_group's HUE_SCENE_GROUP: the group as the bridge last knew it.
		local function group_undelivered(env, on, level)
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = on, level = level, reason = "undelivered" })
		end

		local function proxy(env, command, params)
			env.ReceivedFromProxy(5001, command, params or {})
		end

		-- A keypad tap on a Button Link (200 top, 201 bottom): push, release, click.
		local function link_tap(env, binding)
			env.ReceivedFromProxy(binding, "DO_PUSH", {})
			env.ReceivedFromProxy(binding, "DO_RELEASE", {})
			env.ReceivedFromProxy(binding, "DO_CLICK", {})
		end

		-- An ordinary scene Hue reports `active`, its group lit at `level`
		-- (none for nil); every timer run out and the recording cleared.
		local function scene(active, level)
			local env, c4 = known_scene(active)
			if level then
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = tostring(level) })
			end
			c4.advance(5000)
			c4.calls, c4.sent = {}, {}
			return env, c4
		end

		local function levels(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")) do out[#out + 1] = p.LIGHT_BRIGHTNESS_CURRENT end
			return out
		end

		local function online_states(c4)
			local out = {}
			for _, p in ipairs(notifies(c4, "ONLINE_CHANGED")) do out[#out + 1] = p.STATE end
			return out
		end

		describe("offline (D5)", function()
			it("goes offline with Status naming the bridge, drops every command before any CHANGING, and comes back",
				function()
					local env, c4 = scene("static", 60)
					offline(env)
					assert.same({ false }, online_states(c4))
					assert.equal(NOT_ANSWERING, env.Properties["Status"])
					assert.equal("Offline", env.Properties["Online"])
					c4.calls, c4.sent = {}, {}
					proxy(env, "ON")
					proxy(env, "OFF")
					proxy(env, "TOGGLE")
					proxy(env, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "0" })
					link_tap(env, 200)
					c4.advance(1000)
					link_tap(env, 201)
					c4.advance(1000)
					env.ReceivedFromProxy(200, "DO_PUSH", {})
					c4.advance(500) -- held: a hold
					env.ReceivedFromProxy(200, "DO_RELEASE", {})
					assert.same({}, c4.sent, "nothing to the bridge")
					assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGING"))
					assert.same({}, levels(c4))
					assert.equal(NOT_ANSWERING, env.Properties["Status"])
					c4.calls = {}
					online(env)
					assert.same({ true }, online_states(c4))
					assert.equal(LINKED_STATUS, env.Properties["Status"])
					assert.equal("Online", env.Properties["Online"])
				end)

			it("names a new reason while offline; an unchanged link changes nothing", function()
				local env, c4 = scene("static", 60)
				online(env)
				assert.same({}, online_states(c4))
				offline(env)
				offline(env)
				assert.same({ false }, online_states(c4))
				offline(env, "not_paired")
				assert.equal("Hue Bridge not paired since " .. link.clock(SINCE), env.Properties["Status"])
			end)

			it("ends a tap fade as it goes offline with the scene as it was; nothing follows", function()
				local env, c4 = scene("inactive")
				link_tap(env, 200) -- a recall over 3000 ms
				c4.advance(1000)
				c4.calls = {}
				offline(env)
				assert.same({ 0 }, levels(c4))
				c4.advance(10000)
				assert.same({ 0 }, levels(c4), "no fallback assumes the recall")
			end)

			it("forgets the link with its bridge binding", function()
				local env, c4 = scene("static", 60)
				offline(env)
				c4.bindings = {}
				env.OnBindingChanged(1, "HUE_BRIDGE", false, BRIDGE_ID, 1)
				c4:Bind(BRIDGE_ID, 1, SCENE_ID, 1, "HUE_BRIDGE")
				env.OnBindingChanged(1, "HUE_BRIDGE", true, BRIDGE_ID, 1)
				assert.equal(LINKED_STATUS, env.Properties["Status"])
				assert.equal("Online", env.Properties["Online"])
			end)
		end)

		describe("undelivered (D8, D9)", function()
			it("a recall during a tap fade ends it at once with the scene as it was", function()
				local env, c4 = scene("inactive")
				link_tap(env, 200) -- a recall over 3000 ms
				c4.advance(1000)
				c4.calls = {}
				state(env, "inactive", { reason = "undelivered" })
				assert.same({ 0 }, levels(c4))
				c4.advance(10000)
				assert.same({ 0 }, levels(c4), "nothing at the fade's end or the fallback time")
				c4.sent = {}
				link_tap(env, 200)
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"), "the fade is over: the next press is a fresh tap")
			end)

			it("a recall the bridge knows no status for closes at the level its CHANGING started from (L4)", function()
				local env, c4 = load_scene({ rid = "s1" })
				configure(env)
				c4.calls, c4.sent = {}, {}
				proxy(env, "ON")
				env.ExecuteCommand("HUE_SCENE_STATE", { rid = "s1", reason = "undelivered" })
				assert.same({ 0 }, levels(c4))
				c4.advance(10000)
				assert.same({ 0 }, levels(c4), "the recall is never assumed")
			end)

			it("a time-based scene's start: nothing follows it", function()
				local env, c4 = smart_scene("inactive")
				proxy(env, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "0" })
				assert.equal(1, #messages(c4, "HUE_SCENE_RECALL"))
				c4.calls = {}
				state(env, "inactive", { reason = "undelivered" })
				assert.same({ 0 }, levels(c4))
				c4.advance(5000)
				assert.same({}, messages(c4, "HUE_SCENE_LEVEL"))
				assert.same({ 0 }, levels(c4))
			end)

			it("the group's answer settles a level move at once with the level the bridge knows", function()
				local env, c4 = scene("static", 80)
				proxy(env, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "40", RATE = "500" })
				assert.equal(1, #messages(c4, "HUE_SCENE_LEVEL"))
				c4.calls = {}
				group_undelivered(env, "true", "80")
				assert.same({ 80 }, levels(c4), "at once, not held back for the ramp's end (#421 D10)")
				c4.advance(5000)
				assert.same({ 80 }, levels(c4), "no fallback assumes 40")
			end)

			it("the group's answer settles a tap's fade-out: the scene stays lit at the bridge's level", function()
				local env, c4 = scene("static", 60)
				link_tap(env, 201) -- the group off over 1800 ms
				assert.same({ { rid = "s1", duration = "1800", urgent = "true" } },
					(function()
						local out = {}
						for _, m in ipairs(messages(c4, "HUE_SCENE_OFF")) do out[#out + 1] = m.params end
						return out
					end)())
				state(env, "inactive", { reason = "recall" }) -- the bridge's at-once inactive, held back
				c4.advance(300)
				c4.calls = {}
				group_undelivered(env, "true", "60")
				assert.same({ 60 }, levels(c4))
				c4.advance(10000)
				assert.same({ 60 }, levels(c4), "the off is never assumed, nor the held state ended")
			end)

			it("an instant OFF that did not land puts the held state back while the group is on", function()
				local env, c4 = scene("static", 60)
				proxy(env, "OFF")
				state(env, "inactive", { reason = "recall" }) -- the bridge's at-once inactive settles it
				assert.same({ 0 }, levels(c4))
				group_undelivered(env, "true", "60")
				assert.same({ 0, 60 }, levels(c4), "This scene: still on, as its lamps are")
				c4.advance(10000)
				assert.same({ 0, 60 }, levels(c4))
			end)

			it("an OFF that landed is not undone by a later answer: any group report ends the wait", function()
				local env, c4 = scene("static", 60)
				proxy(env, "OFF")
				state(env, "inactive", { reason = "recall" })
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "false" })
				env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "true", level = "30" }) -- the Hue app
				c4.calls = {}
				group_undelivered(env, "true", "30") -- another device's command on the group
				assert.same({ 0 }, levels(c4), "This scene: still off")
			end)

			it("an answer for a scene that asked nothing reports what it shows", function()
				local env, c4 = scene("static", 60)
				state(env, "inactive") -- Hue calls a dimmed scene inactive; the on rule keeps it on
				c4.calls = {}
				group_undelivered(env, "true", "60")
				assert.same({ 60 }, levels(c4))
				group_undelivered(env, "false")
				assert.same({ 60, 0 }, levels(c4), "the bridge says the group is off: the held state ends")
			end)
		end)
	end)

	-- The security review of 2026-11-13 (docs/security-fixes-2026-11-design.md).
	describe("security review 2026-11-13", function()
		it("ignores a status, group or forgotten message without its rid once it has one (#483 D-1)", function()
			local env, c4 = known_scene("static")
			env.ExecuteCommand("HUE_SCENE_GROUP", { on = "false" })
			env.ExecuteCommand("HUE_SCENE_STATE", { active = "inactive" })
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { name = "Relax" })
			assert.same({}, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"), "until #483 each was taken: the tile went off")
			assert.equal(LINKED_STATUS, env.Properties["Status"])
			-- The bridge's own messages name the scene's rid (bridge/scenes.lua send_group, state_params).
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", on = "false" })
			env.ExecuteCommand("HUE_SCENE_STATE", { rid = "s1", active = "inactive" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 0 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
		end)

		it("keeps its scene against a configure that answers no hello, and asks the bridge (#483 D-1)", function()
			local env, c4 = known_scene("static")
			configure(env, { rid = "s9", group_type = "bridge_home", group_name = "Home" })
			assert.equal("s1", c4.persist.hue_rid, "until #483 an OFF could then turn the whole home off")
			env.ReceivedFromProxy(5001, "OFF", {})
			assert.equal("s1", messages(c4, "HUE_SCENE_OFF")[1].params.rid)
			assert.equal(1, fire(c4, 500))
			assert.equal("s1", messages(c4, "HUE_SCENE_HELLO")[1].params.rid)
		end)

		it("takes no timer or ramp from a TIME that is no finite number, and holds a huge one to RATE_MAX (#486 D-4)",
			function()
				local env, c4 = known_scene("static")
				env.ReceivedFromProxy(5001, "SET_LEVEL", { LEVEL = "0", TIME = "inf" })
				assert.same({ rid = "s1" }, messages(c4, "HUE_SCENE_OFF")[1].params,
					"until #486 a duration of -9223372036854775808 and a ramp that never ended")
				for _, t in ipairs(c4.active_timers()) do
					assert.truthy(t.delay < math.huge, "no timer of inf")
				end
				local env2, c42 = known_scene("static")
				env2.ReceivedFromProxy(5001, "SET_LEVEL", { LEVEL = "0", TIME = "1e12" })
				assert.equal("6000000", messages(c42, "HUE_SCENE_OFF")[1].params.duration)
				env2.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "nan", RATE = "0" })
				assert.equal(1, #messages(c42, "HUE_SCENE_OFF") + #messages(c42, "HUE_SCENE_RECALL"),
					"a target that is no number is dropped")
			end)

		it("takes no group level that is no finite number (#486)", function()
			local env, c4 = known_scene("static")
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", level = "40" })
			env.ExecuteCommand("HUE_SCENE_GROUP", { rid = "s1", level = "nan" })
			c4.advance(2000)
			local changed = notifies(c4, "LIGHT_BRIGHTNESS_CHANGED")
			assert.same({ LIGHT_BRIGHTNESS_CURRENT = 40 }, changed[#changed])
		end)

		it("reads a gone time os.date cannot take as none, and keeps working (#487 D-6)", function()
			local env = known_scene("static")
			assert.has_no.errors(function()
				configure(env, { state = "gone", gone_since = "1e300" })
			end)
			assert.equal("Scene deleted in Hue; ON does nothing; Link or Forget Device", env.Properties["Status"])
			assert.has_no.errors(function() env.ReceivedFromProxy(5001, "ON", {}) end)
		end)

		it("sends its messages to the bridge with logCommand only in Debug Mode (#493 D-8)", function()
			local env, c4 = known_scene("inactive")
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "OFF", {}) -- Forget This Scene was the second until 2.0 (#514, O15)
			assert.same({ "HUE_SCENE_RECALL", "HUE_SCENE_OFF" }, { c4.sent[1].command, c4.sent[2].command })
			assert.is_false(c4.sent[1].log_command)
			assert.is_false(c4.sent[2].log_command)
		end)
	end)

	-- 2.0 (#514, docs/hdmi-sync-stage1-design.md §4.6, §5.2; the design's 6.3):
	-- HUE_SCENE_GROUP's streaming_lamps counts the lamps of the scene's room or
	-- zone that stream to a TV. The device keeps the count and says it in
	-- Status; the on state and level the bridge sends with it come from the
	-- lamps that do not stream, and the device shows them as sent. Recall is
	-- unchanged.
	describe("while lamps of its room or zone sync with the TV (2.0, #514)", function()
		local function group(env, params)
			params.rid = params.rid or "s1"
			env.ExecuteCommand("HUE_SCENE_GROUP", params)
		end

		-- LINKED_STATUS with what a count of `n` adds.
		local function syncing(n)
			if n == 1 then
				return LINKED_STATUS .. "; 1 lamp keeps syncing with the TV"
			end
			return string.format("%s; %d lamps keep syncing with the TV", LINKED_STATUS, n)
		end

		it("adds how many lamps keep syncing to Status while the count is above 0, and drops it at 0", function()
			local env = known_scene("static")
			group(env, { streaming_lamps = "2" })
			assert.equal("Hue scene Relax in Kitchen; 2 lamps keep syncing with the TV", env.Properties["Status"])
			group(env, { streaming_lamps = "1" })
			assert.equal("Hue scene Relax in Kitchen; 1 lamp keeps syncing with the TV", env.Properties["Status"])
			group(env, { streaming_lamps = "0" })
			assert.equal("Hue scene Relax in Kitchen", env.Properties["Status"])
		end)

		it("keeps the count through group messages without it and through a configure of the same scene", function()
			local env = known_scene("static")
			group(env, { streaming_lamps = "3", on = "true", level = "40" })
			group(env, { on = "true", level = "55" })
			group(env, { other_active = "true" })
			group(env, { on = "false", reason = "undelivered" })
			configure(env)
			assert.equal(syncing(3), env.Properties["Status"])
		end)

		it("takes the count from the bridge's undelivered answer too", function()
			local env = known_scene("static")
			group(env, { streaming_lamps = "1", on = "true", level = "40", reason = "undelivered" })
			assert.equal(syncing(1), env.Properties["Status"])
		end)

		it("takes only a whole count from 0 to 1000 (#486), and only in its own scene's messages (#483 D-1)", function()
			local env = known_scene("static")
			group(env, { streaming_lamps = "2" })
			for _, bad in ipairs({ "nan", "inf", "-inf", "-1", "1001", "1e300", "two", "" }) do
				group(env, { streaming_lamps = bad })
				assert.equal(syncing(2), env.Properties["Status"], bad)
			end
			group(env, { rid = "s9", streaming_lamps = "5" })
			assert.equal(syncing(2), env.Properties["Status"], "another scene's group message")
			group(env, { streaming_lamps = "1000" })
			assert.equal(syncing(1000), env.Properties["Status"])
		end)

		it("adds it to a time-based scene's Status too", function()
			local env = smart_scene("active")
			group(env, { streaming_lamps = "4" })
			assert.equal(SMART_STATUS .. "; now Shine (from sunset); 4 lamps keep syncing with the TV",
				env.Properties["Status"])
			group(env, { streaming_lamps = "0" })
			assert.equal(SMART_STATUS .. "; now Shine (from sunset)", env.Properties["Status"])
		end)

		it("shows the level and on state sent with the count as it always does", function()
			local env, c4 = known_scene("static")
			group(env, { streaming_lamps = "2", on = "true", level = "40" })
			assert.same({ { LIGHT_BRIGHTNESS_CURRENT = 40 } }, notifies(c4, "LIGHT_BRIGHTNESS_CHANGED"))
			assert.equal(syncing(2), env.Properties["Status"])
		end)

		it("recalls, and moves its level, exactly as with no lamp syncing", function()
			-- The same steps on two devices; one hears that 2 lamps keep syncing.
			local function run(count)
				local env, c4 = known_scene("inactive")
				group(env, { streaming_lamps = count, on = "true", level = "40" })
				c4.calls, c4.sent = {}, {}
				env.ReceivedFromProxy(5001, "ON", {})
				state(env, "static", { reason = "recall" })
				env.ReceivedFromProxy(5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "60", RATE = "0" })
				return c4.sent, c4.calls_to("SendToProxy")
			end
			local sent_none, proxy_none = run("0")
			local sent_two, proxy_two = run("2")
			assert.same(sent_none, sent_two)
			assert.same(proxy_none, proxy_two)
			assert.same({ rid = "s1", action = "active" }, sent_two[1].params)
		end)

		it("shows it once the bridge has configured the scene", function()
			local env = load_scene({ rid = "s1", name = "Relax" })
			group(env, { streaming_lamps = "2" })
			assert.equal("Relax", env.Properties["Status"], "the persisted name, until the bridge configures it")
			configure(env)
			assert.equal(syncing(2), env.Properties["Status"])
		end)

		it("forgets the count with the group when the device is linked to another scene", function()
			local env, c4 = known_scene("static")
			group(env, { streaming_lamps = "2" })
			assert.equal(syncing(2), env.Properties["Status"])
			relink(env, c4, { rid = "s2" }) -- #483 D-1: through the device's hello
			assert.equal(LINKED_STATUS, env.Properties["Status"])
		end)

		it("gives way to the bridge's link offline, a scene deleted in Hue and a forgotten one", function()
			local env = known_scene("static")
			group(env, { streaming_lamps = "2" })
			env.ExecuteCommand("HUE_BRIDGE_LINK", { state = "offline", reason = "not_answering",
				since = tostring(os.time() - 120) })
			assert.truthy(env.Properties["Status"]:find("^Hue Bridge not answering since "), env.Properties["Status"])
			env.ExecuteCommand("HUE_BRIDGE_LINK", { state = "online" })
			assert.equal(syncing(2), env.Properties["Status"], "the count known, until the bridge's resync sends one")
			configure(env, { state = "gone" })
			assert.equal("Scene deleted in Hue; ON does nothing; Link or Forget Device", env.Properties["Status"])

			env = known_scene("static")
			group(env, { streaming_lamps = "2" })
			env.ExecuteCommand("HUE_SCENE_FORGOTTEN", { rid = "s1", name = "Relax" })
			assert.equal("Forgotten by the bridge (was Hue scene Relax). Delete this device, or bind it again and use "
				.. "Link Device on the Hue Bridge", env.Properties["Status"])
		end)
	end)
end)
