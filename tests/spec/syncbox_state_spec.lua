-- syncbox/state.lua (#534, docs/hdmi-sync-stage2-design.md §3.5, contracts
-- C2): the model of one GET /api/v1, its changes, and the row texts. The
-- signal fields of #586 (docs/syncbox-resync-design.md 6.1: the output's
-- status, contentSpecs parsed, the two support flags; case K27) are read
-- with the same rules, and so is each sync mode's own intensity of #603
-- (docs/syncbox-levels-design.md 3.3, 9.2: model.intensities). The
-- states below are written by hand here from the field names of
-- docs/syncbox-api-research.md §2 (never copied from Signify's or a
-- library's examples), so this spec needs no fixture file. Placeholders
-- only: box 0A1B2C3D4E5F at 10.0.2.150, bridge 001788fffe123abc at
-- 10.0.2.143.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local state = require("syncbox.state")

local DASH = "\226\128\148"
local ARROW = "\226\134\146"
local AREA = "5b0e1c2d-0000-4000-8000-0000000000a1"
local AREA2 = "5b0e1c2d-0000-4000-8000-0000000000a2"

-- An 8K box wired in line, syncing video on HDMI 1 to the Living Room TV area.
local function hsb2()
	return {
		device = {
			name = "Living Room Box", deviceType = "HSB2", uniqueId = "0A1B2C3D4E5F", ipAddress = "10.0.2.150",
			apiLevel = 14, firmwareVersion = "2.5.4", buildNumber = 2054000, overheating = false, undervolt = false,
		},
		execution = {
			mode = "video", syncActive = true, hdmiActive = true, hdmiSource = "input1", hueTarget = AREA,
			brightness = 100, lastSyncMode = "video",
			video = { intensity = "high", backgroundLighting = true },
			game = { intensity = "intense", backgroundLighting = false },
			music = { intensity = "moderate", palette = "neutral" },
		},
		hdmi = {
			input1 = { name = "Apple TV", type = "appletv", status = "linked", lastSyncMode = "video" },
			input2 = { name = "PlayStation", type = "playstation", status = "plugged", lastSyncMode = "game" },
			input3 = { name = "", type = "generic", status = "unplugged" },
			input4 = { name = "", type = "generic", status = "unplugged" },
			output = { name = "Receiver", type = "avreceiver", status = "linked" },
		},
		behavior = {
			inactivePowersave = 20, cecPowersave = 1, usbPowersave = 0, hpdInputSwitch = 0, arcBypassMode = 0,
			soloMode = 0,
			input1 = { cecInputSwitch = 1, linkAutoSync = 1, hpdInputPortSwitch = 1 },
			input2 = { cecInputSwitch = 1, linkAutoSync = 1, hpdInputPortSwitch = 0 },
			input3 = { cecInputSwitch = 0, linkAutoSync = 0, hpdInputPortSwitch = 0 },
			input4 = { cecInputSwitch = 0, linkAutoSync = 0, hpdInputPortSwitch = 0 },
		},
		hue = {
			bridgeUniqueId = "001788FFFE123ABC", bridgeIpAddress = "10.0.2.143", connectionState = "streaming",
			groupId = AREA, operatingMode = "bridge",
			groups = {
				[AREA] = { name = "Living Room TV", numLights = 4, active = true },
				[AREA2] = { name = "Desk", numLights = 2, active = false },
			},
		},
	}
end

-- The original box at API level 7: no soloMode, no operatingMode, no groupId.
local function hsb1()
	local raw = hsb2()
	raw.device.deviceType, raw.device.apiLevel, raw.device.firmwareVersion = "HSB1", 7, "1.8.3"
	raw.device.undervolt = nil
	raw.behavior.soloMode = nil
	raw.hue.operatingMode, raw.hue.groupId = nil, nil
	return raw
end

-- The 2026 4K box: one input, no box-wide hot-plug switch.
local function hsb3()
	local raw = hsb2()
	raw.device.deviceType, raw.device.firmwareVersion = "HSB3", "3.5.2"
	raw.hdmi.input2, raw.hdmi.input3, raw.hdmi.input4 = nil, nil, nil
	raw.behavior.input2, raw.behavior.input3, raw.behavior.input4 = nil, nil, nil
	raw.behavior.usbPowersave, raw.behavior.hpdInputSwitch = nil, nil
	return raw
end

local function hsb3_standalone()
	local raw = hsb3()
	raw.execution.hueTarget = nil
	raw.hue = { connectionState = "uninitialized", operatingMode = "standalone", groups = {} }
	return raw
end

local function contains(list, value)
	for _, v in ipairs(list) do
		if v == value then return true end
	end
	return false
end

describe("syncbox/state.lua (#534)", function()
	describe("from_api", function()
		it("reads an 8K box in line, syncing video", function()
			local m, changes = state.from_api(hsb2(), nil)
			assert.equal("0A1B2C3D4E5F", m.id)
			assert.equal("Living Room Box", m.name)
			assert.equal("HSB2", m.model)
			assert.equal("HSB2", m.device_type)
			assert.equal("2.5.4", m.firmware)
			assert.equal(14, m.api_level)
			assert.equal(2054000, m.build)
			assert.is_false(m.overheating)
			assert.equal("on", m.power)
			assert.equal("video", m.mode)
			assert.is_nil(m.mode_raw)
			assert.is_true(m.syncing)
			assert.equal(1, m.input)
			assert.equal("high", m.intensity)
			assert.same({ video = "high", game = "intense", music = "moderate" }, m.intensities)
			assert.equal(100, m.brightness)
			assert.equal(AREA, m.area)
			assert.equal("Living Room TV", m.area_name)
			assert.same({ id = "001788fffe123abc", state = "streaming" }, m.bridge)
			assert.is_false(m.standalone)
			assert.equal("in_line", m.wiring)
			assert.same({
				{ n = 1, name = "Apple TV", type = "appletv", status = "linked" },
				{ n = 2, name = "PlayStation", type = "playstation", status = "plugged" },
				{ n = 3, type = "generic", status = "unplugged" },
				{ n = 4, type = "generic", status = "unplugged" },
			}, m.inputs)
			assert.same({
				{ id = AREA2, name = "Desk", lights = 2, active = false },
				{ id = AREA, name = "Living Room TV", lights = 4, active = true },
			}, m.areas)
			assert.same({ n = 1, cec_input_switch = true, link_auto_sync = true, hpd_input_port_switch = true },
				m.behavior.inputs[1])
			assert.equal(20, m.behavior.inactive_powersave)
			assert.is_true(m.behavior.cec_powersave)
			assert.is_false(m.behavior.arc_bypass)
			assert.is_false(m.behavior.solo)
			-- The first read: every field the model has, in the documented order.
			local expected = {}
			for _, name in ipairs(state.FIELDS) do
				if m[name] ~= nil then expected[#expected + 1] = name end
			end
			assert.same(expected, changes)
		end)

		it("names the wiring from soloMode, then arcBypassMode, else in line (O17)", function()
			local raw = hsb2()
			raw.behavior.arcBypassMode = 1
			assert.equal("behind_receiver", state.from_api(raw).wiring)
			raw.behavior.soloMode = 1
			assert.equal("second_output", state.from_api(raw).wiring)
			raw.behavior.arcBypassMode = 0
			assert.equal("second_output", state.from_api(raw).wiring)
			raw.behavior = nil
			assert.equal("in_line", state.from_api(raw).wiring)
		end)

		it("leaves out what an older box lacks (HSB1 at API level 7)", function()
			local m = state.from_api(hsb1())
			assert.equal("HSB1", m.model)
			assert.is_nil(m.standalone)
			assert.is_nil(m.behavior.solo)
			assert.is_nil(m.undervolt)
			assert.equal("in_line", m.wiring)
			assert.equal(AREA, m.area) -- from execution.hueTarget
		end)

		it("reads the one-input 4K box (HSB3)", function()
			local m = state.from_api(hsb3())
			assert.equal("HSB3", m.model)
			assert.equal(1, #m.inputs)
			assert.equal(1, #m.behavior.inputs)
			assert.is_nil(m.behavior.hpd_input_switch)
		end)

		it("reads a standalone HSB3 and keeps going", function()
			local m = state.from_api(hsb3_standalone())
			assert.is_true(m.standalone)
			assert.is_nil(m.area)
			assert.same({}, m.areas)
			assert.same({ state = "uninitialized" }, m.bridge)
		end)

		it("takes the area from hue.groupId when execution has no hueTarget", function()
			local raw = hsb2()
			raw.execution.hueTarget = nil
			raw.hue.groupId = AREA2
			local m = state.from_api(raw)
			assert.equal(AREA2, m.area)
			assert.equal("Desk", m.area_name)
		end)

		it("knows an area id that is not in hue.groups only by its id", function()
			local raw = hsb2()
			raw.execution.hueTarget = "5b0e1c2d-0000-4000-8000-0000000000ff"
			local m = state.from_api(raw)
			assert.equal("5b0e1c2d-0000-4000-8000-0000000000ff", m.area)
			assert.is_nil(m.area_name)
		end)

		it("reads power save and passthrough, and the last sync mode's intensity", function()
			local raw = hsb2()
			raw.execution.mode, raw.execution.syncActive, raw.execution.hdmiActive = "powersave", false, false
			raw.execution.lastSyncMode = "game"
			local m = state.from_api(raw)
			assert.equal("powersave", m.power)
			assert.equal("powersave", m.mode)
			assert.is_false(m.syncing)
			assert.equal("game", m.last_sync_mode)
			assert.equal("intense", m.intensity)
			raw.execution.mode, raw.execution.hdmiActive = "passthrough", true
			m = state.from_api(raw)
			assert.equal("on", m.power)
			assert.equal("passthrough", m.mode)
		end)

		it("reads the camera as HSC001 whatever the library calls it, with no inputs", function()
			for _, kind in ipairs({ "HSC001", "HSC1", "hsc2" }) do
				local raw = hsb2()
				raw.device.deviceType = kind
				raw.hdmi = nil
				raw.execution.hdmiActive, raw.execution.hdmiSource = nil, nil
				local m = state.from_api(raw)
				assert.equal("HSC001", m.model)
				assert.is_nil(m.inputs)
				assert.is_nil(m.power)
				assert.is_nil(m.input)
			end
		end)

		it("reads values it does not know as unknown, keeping the box's text aside (B15)", function()
			local raw = hsb2()
			raw.device.deviceType = "HSB9"
			raw.execution.mode = "ambient"
			raw.execution.lastSyncMode = "ambient"
			raw.execution.ambient = { intensity = "high" }
			raw.hdmi.input1.type = "hologram"
			raw.hdmi.input1.status = "dreaming"
			raw.hue.connectionState = "migrating"
			local m = state.from_api(raw)
			assert.equal("unknown", m.model)
			assert.equal("HSB9", m.device_type)
			assert.equal("unknown", m.mode)
			assert.equal("ambient", m.mode_raw)
			assert.is_nil(m.last_sync_mode)
			assert.is_nil(m.intensity)
			assert.equal("unknown", m.inputs[1].type)
			assert.equal("unknown", m.inputs[1].status)
			assert.same({ id = "001788fffe123abc", state = "unknown", state_raw = "migrating" }, m.bridge)
			raw.execution.mode = "video"
			raw.execution.video.intensity = "blinding"
			assert.equal("unknown", state.from_api(raw).intensity)
		end)

		it("checks every number and text the box sends, and never raises (#486, #487, #489)", function()
			local raw = hsb2()
			local long = string.rep("x", 300)
			raw.device.name = "Living\nRoom\0 Box"
			raw.device.uniqueId = "0A1B2C3D4E5"     -- 11 digits
			raw.device.apiLevel = 0 / 0
			raw.device.firmwareVersion = long
			raw.device.buildNumber = math.huge
			raw.device.overheating = 2
			raw.device.undervolt = 0.5
			raw.execution.brightness = 250
			raw.execution.hdmiSource = "input9"
			raw.execution.hueTarget = "../../registrations"
			raw.hue.groupId = "groups/../1"
			raw.execution.syncActive = "yes"
			raw.hdmi.input1.name = long
			raw.hdmi.input2 = "not an object"
			raw.behavior.soloMode = "1x"
			raw.hue.bridgeUniqueId = "001788fffe123abc; rm"
			raw.hue.groups[long] = { name = "Too long an id" }
			raw.hue.groups["a/b"] = { name = "A slash" }
			raw.hue.groups[AREA2] = "not an object"
			local m = state.from_api(raw)
			assert.equal("LivingRoom Box", m.name)
			assert.is_nil(m.id)
			assert.is_nil(m.api_level)
			assert.is_true(#m.firmware <= state.SHORT_MAX)
			assert.is_nil(m.build)
			assert.is_nil(m.overheating)
			assert.is_nil(m.undervolt)
			assert.is_nil(m.brightness)
			assert.is_nil(m.input)
			assert.is_nil(m.area)
			assert.is_nil(m.syncing)
			assert.is_true(#m.inputs[1].name <= state.NAME_MAX)
			assert.equal(3, #m.inputs) -- input2 dropped
			assert.equal(3, m.inputs[2].n)
			assert.is_nil(m.behavior.solo)
			assert.equal("in_line", m.wiring)
			assert.is_nil(m.bridge.id)
			assert.same({ { id = AREA, name = "Living Room TV", lights = 4, active = true } }, m.areas)
		end)

		it("rounds numbers into their range and refuses the rest", function()
			local raw = hsb2()
			for value, expected in pairs({ [99.6] = 100, [200] = 200, [0] = 0, [-1] = false, [201] = false }) do
				raw.execution.brightness = value
				local got = state.from_api(raw).brightness
				if expected == false then
					assert.is_nil(got)
				else
					assert.equal(expected, got)
				end
			end
			raw.execution.brightness = -math.huge
			assert.is_nil(state.from_api(raw).brightness)
		end)

		it("takes the old bridge's area form groups/<n> (R1 §2.6)", function()
			local raw = hsb2()
			raw.execution.hueTarget = "groups/7"
			raw.hue.groups = { ["groups/7"] = { name = "TV area", numLights = 3, active = false } }
			local m = state.from_api(raw)
			assert.equal("groups/7", m.area)
			assert.equal("TV area", m.area_name)
		end)

		it("keeps at most 64 areas, sorted by name", function()
			local raw = hsb2()
			raw.hue.groups = {}
			for i = 1, 300 do
				raw.hue.groups[string.format("area-%03d", i)] = { name = string.format("Area %03d", i), numLights = 1 }
			end
			local m = state.from_api(raw)
			assert.equal(state.AREAS_MAX, #m.areas)
			for i = 2, #m.areas do
				assert.is_true(m.areas[i - 1].name < m.areas[i].name)
			end
		end)

		it("refuses what is not the box's state", function()
			for _, raw in ipairs({ "text", 42, true, {}, { device = {} }, { execution = {} },
				{ device = "x", execution = {} } }) do
				local m, reason = state.from_api(raw)
				assert.is_nil(m)
				assert.is_string(reason)
				assert.truthy(reason:find("not the box's state", 1, true))
			end
			assert.is_nil(state.from_api(nil))
		end)

		it("needs nothing but the device and execution objects", function()
			local m = state.from_api({ device = {}, execution = {} })
			assert.equal("unknown", m.model)
			assert.equal("in_line", m.wiring)
			assert.is_nil(m.inputs)
			assert.is_nil(m.bridge)
			assert.is_nil(m.behavior)
		end)

		it("lists the fields that changed since the last read", function()
			local first = state.from_api(hsb2())
			local again, none = state.from_api(hsb2(), first)
			assert.same({}, none)
			local raw = hsb2()
			raw.execution.brightness = 120
			local _, changes = state.from_api(raw, again)
			assert.same({ "brightness" }, changes)
			raw = hsb2()
			raw.execution.hdmiSource = "input2"
			raw.hdmi.input2.status = "linked"
			_, changes = state.from_api(raw, again)
			assert.same({ "inputs", "input" }, changes)
			raw = hsb2()
			raw.execution.hueTarget, raw.hue.groupId = nil, nil
			_, changes = state.from_api(raw, again)
			assert.same({ "area", "area_name" }, changes)
			raw = hsb2()
			raw.behavior.arcBypassMode = 1
			_, changes = state.from_api(raw, again)
			assert.same({ "behavior", "wiring" }, changes)
			raw = hsb2()
			raw.execution.mode, raw.execution.syncActive = "passthrough", false
			_, changes = state.from_api(raw, again)
			assert.same({ "mode", "syncing" }, changes)
		end)

		-- R1 §2.9: the Bluetooth light fields of hue carry a key Home Assistant
		-- hides as a secret, and the answer also lists the registrations. The
		-- secret is put together at run time (no literal for the secrets check).
		it("never copies a secret of the answer into the model or a row (R1 §2.9)", function()
			local secret = string.rep("5E", 16)
			local raw = hsb2()
			raw.hue.bleEntertainmentLights = { { id = "light-1", name = "Bar", key = secret, clientKey = secret } }
			raw.hue.bleConnectionState = "connected"
			raw.hue.clientKey, raw.hue.username, raw.hue.bleSecretKey = secret, secret, secret
			raw.hue.groups[AREA].key, raw.hue.groups[AREA].owner = secret, secret
			raw.device.key, raw.device.bluetooth = secret, { key = secret }
			raw.execution.key, raw.execution.video.key = secret, secret
			raw.hdmi.input1.key, raw.behavior.input1.key = secret, secret
			raw.registrations = { ["7"] = { appName = "c4-hue", accessToken = secret } }
			raw.ir = { codes = { [secret] = { name = secret } } }
			raw.presets = { ["1"] = { name = secret } }
			local m = state.from_api(raw)
			-- Every top-level field is one the model documents.
			local known = {}
			for _, name in ipairs(state.FIELDS) do known[name] = true end
			for k in pairs(m) do
				assert.is_true(known[k] == true, "unexpected model field " .. tostring(k))
			end
			-- Nowhere in the model, as a key or a value, nor any key named like one.
			local function walk(v, path)
				if type(v) == "string" then
					assert.is_nil(v:find(secret, 1, true), "the secret in " .. path)
				elseif type(v) == "table" then
					for k, x in pairs(v) do
						local name = tostring(k)
						assert.is_nil(name:find(secret, 1, true), "the secret as a key in " .. path)
						assert.is_nil(name:lower():find("key", 1, true), "a key field " .. path .. "." .. name)
						assert.is_nil(name:lower():find("ble", 1, true), "a Bluetooth field " .. path .. "." .. name)
						walk(x, path .. "." .. name)
					end
				end
			end
			walk(m, "model")
			for key, text in pairs(state.describe(m)) do
				assert.is_nil(text:find(secret, 1, true), "the secret in the " .. key .. " row")
			end
			-- The rest of the state reads as without it.
			assert.same(state.from_api(hsb2()), m)
		end)

		it("treats a prev that is not a table as none", function()
			local m, changes = state.from_api(hsb2(), "junk")
			assert.truthy(contains(changes, "id"))
			assert.equal(m.id, "0A1B2C3D4E5F")
		end)
	end)

	-- #586: what the Resume Guard reads of the signal (docs/syncbox-resync-design.md
	-- 3.2, 3.5, 6.1; K27 and K47). The box's own spelling is "3840 x 2160 @ 60000 -
	-- SDR" (docs/syncbox-api-research.md 2.7): size, frame rate in mHz, range.
	describe("the signal (#586)", function()
		local function with_signal(specs, video, audio)
			local raw = hsb2()
			raw.hdmi.contentSpecs = specs
			raw.hdmi.videoSyncSupported = video
			raw.hdmi.audioSyncSupported = audio
			return raw
		end

		local function specs_of(text)
			return state.from_api(with_signal(text, true, true)).specs
		end

		it("reads the output's status, the specs and the two support flags", function()
			local m = state.from_api(with_signal("3840 x 2160 @ 60000 - SDR", true, false))
			assert.same({ status = "linked" }, m.output)
			assert.same({ text = "3840 x 2160 @ 60000 - SDR", w = 3840, h = 2160, hz = 60, range = "sdr", none = false },
				m.specs)
			assert.is_true(m.video_supported)
			assert.is_false(m.audio_supported)
		end)

		it("reads every status the output can have, and a word it does not know as unknown", function()
			local raw = hsb2()
			for _, st in ipairs({ "unplugged", "plugged", "linked", "unknown" }) do
				raw.hdmi.output.status = st
				assert.same({ status = st }, state.from_api(raw).output)
			end
			raw.hdmi.output.status = "dreaming"
			assert.same({ status = "unknown" }, state.from_api(raw).output)
			raw.hdmi.output.status = 7
			assert.same({ status = "unknown" }, state.from_api(raw).output)
		end)

		it("leaves the output out when the box sends none, and without a status when it has none", function()
			local raw = hsb2()
			raw.hdmi.output = nil
			assert.is_nil(state.from_api(raw).output)
			raw.hdmi.output = "not an object"
			assert.is_nil(state.from_api(raw).output)
			raw.hdmi.output = { name = "Receiver", type = "avreceiver" }
			assert.same({}, state.from_api(raw).output)
			assert.is_nil(state.from_api(raw).output.status)
		end)

		-- K27: an older level sends none of it, and nothing raises.
		it("leaves all of it nil for a box or level that does not send it (K27)", function()
			for _, raw in ipairs({ hsb1(), hsb3() }) do
				raw.hdmi.output, raw.hdmi.contentSpecs = nil, nil
				raw.hdmi.videoSyncSupported, raw.hdmi.audioSyncSupported = nil, nil
				local m = state.from_api(raw)
				assert.is_nil(m.output)
				assert.is_nil(m.specs)
				assert.is_nil(m.video_supported)
				assert.is_nil(m.audio_supported)
				assert.equal("0A1B2C3D4E5F", m.id)
			end
			-- hsb2() as the older specs write it: an output, nothing of the signal.
			local m = state.from_api(hsb2())
			assert.same({ status = "linked" }, m.output)
			assert.is_nil(m.specs)
			assert.is_nil(m.video_supported)
			assert.is_nil(m.audio_supported)
			-- No hdmi object at all (the camera).
			local raw = hsb2()
			raw.hdmi = nil
			m = state.from_api(raw)
			assert.is_nil(m.output)
			assert.is_nil(m.specs)
			assert.is_nil(m.video_supported)
			assert.is_nil(m.audio_supported)
		end)

		it("parses the box's spelling: size, whole hertz, range", function()
			local cases = {
				{ "3840 x 2160 @ 60000 - SDR", 3840, 2160, 60, "sdr" },
				{ "1920 x 1080 @ 59940 - SDR", 1920, 1080, 60, "sdr" },
				{ "3840 x 2160 @ 60000 - HDR10", 3840, 2160, 60, "hdr" },
				{ "3840 x 2160 @ 23976 - HDR10+", 3840, 2160, 24, "hdr" },
				{ "3840 x 2160 @ 24000 - HLG", 3840, 2160, 24, "hdr" },
				{ "3840 x 2160 @ 24000 - Dolby Vision", 3840, 2160, 24, "dolby_vision" },
				{ "3840 x 2160 @ 59940 - DolbyVision", 3840, 2160, 60, "dolby_vision" },
				{ "3840 x 2160 @ 60000 - DV", 3840, 2160, 60, "dolby_vision" },
				{ "7680 x 4320 @ 30000 - hdr10", 7680, 4320, 30, "hdr" },
				{ "1280 x 720 @ 50000 - SDR", 1280, 720, 50, "sdr" },
				{ "  1920x1080@60000-SDR  ", 1920, 1080, 60, "sdr" },
				{ "1920 X 1080 @ 60000", 1920, 1080, 60, nil },
			}
			for _, c in ipairs(cases) do
				local sp = specs_of(c[1])
				assert.equal(c[2], sp.w, c[1])
				assert.equal(c[3], sp.h, c[1])
				assert.equal(c[4], sp.hz, c[1])
				assert.equal(c[5], sp.range, c[1])
				assert.is_false(sp.none, c[1])
				assert.equal(c[1]:match("^%s*(.-)%s*$"), sp.text)
			end
		end)

		it("takes a rate under 1000 as hertz, and rounds hertz with decimals", function()
			assert.equal(60, specs_of("3840 x 2160 @ 60 - SDR").hz)
			assert.equal(24, specs_of("3840 x 2160 @ 23.976 - SDR").hz)
			assert.equal(60, specs_of("3840 x 2160 @ 59.94 - SDR").hz)
			assert.equal(120, specs_of("3840 x 2160 @ 119880 - SDR").hz)
		end)

		it("reads the same picture the same way, whichever way the rate is spelled (rung 5 compares these)", function()
			local a, b = specs_of("3840 x 2160 @ 59940 - HDR10"), specs_of("3840 x 2160 @ 60000 - HDR10+")
			assert.same({ a.w, a.h, a.hz, a.range, a.none }, { b.w, b.h, b.hz, b.range, b.none })
			local c = specs_of("3840 x 2160 @ 24000 - HDR10")
			assert.not_equal(a.hz, c.hz)
			local d = specs_of("3840 x 2160 @ 60000 - Dolby Vision")
			assert.not_equal(a.range, d.range)
			local e = specs_of("1920 x 1080 @ 60000 - HDR10")
			assert.not_equal(a.h, e.h)
		end)

		it("reads \"no signal\" from empty text and from a size of 0 x 0 (Q7)", function()
			for _, text in ipairs({ "", "   ", "0 x 0 @ 0", "0 x 0 @ 0 - SDR", "0x0@0", "0 x 0 @ 60000 - SDR" }) do
				local sp = specs_of(text)
				assert.is_true(sp.none, "[" .. text .. "]")
				assert.equal(text:match("^%s*(.-)%s*$"), sp.text)
			end
			local sp = specs_of("0 x 0 @ 0 - SDR")
			assert.same({ text = "0 x 0 @ 0 - SDR", w = 0, h = 0, hz = 0, range = "sdr", none = true }, sp)
			assert.same({ text = "", none = true }, specs_of(""))
			-- A picture with a size is a signal even when its rate reads 0.
			assert.is_false(specs_of("1920 x 1080 @ 0 - SDR").none)
		end)

		it("keeps the text only for a spelling it does not know, and says it is not \"no signal\"", function()
			for _, text in ipairs({ "4K HDR", "unknown", "no picture", "@", "x", "1920 x", "-- SDR" }) do
				local sp = specs_of(text)
				assert.equal(text, sp.text)
				assert.is_false(sp.none, text)
				assert.is_nil(sp.w, text)
				assert.is_nil(sp.h, text)
				assert.is_nil(sp.hz, text)
			end
			-- Only the range of one it half knows.
			assert.equal("hdr", specs_of("4K HDR").range)
			-- A size too large to be a picture is not read.
			local sp = specs_of("99999999 x 99999999 @ 99999999999999999999 - SDR")
			assert.is_nil(sp.w)
			assert.is_nil(sp.h)
			assert.is_nil(sp.hz)
			assert.is_false(sp.none)
		end)

		it("leaves the specs out when contentSpecs is not text", function()
			for _, v in ipairs({ 42, true, false, {}, { text = "3840 x 2160 @ 60000 - SDR" } }) do
				assert.is_nil(state.from_api(with_signal(v, true, true)).specs)
			end
		end)

		it("caps the text, strips control characters and never raises (#486, #487, #489)", function()
			local sp = specs_of("3840 x 2160\n@ 60000\0 - SDR")
			assert.equal("3840 x 2160@ 60000 - SDR", sp.text)
			assert.equal(3840, sp.w)
			assert.equal(60, sp.hz)
			sp = specs_of("3840 x 2160 @ 60000 - SDR" .. string.rep(" and more", 100))
			assert.is_true(#sp.text <= state.SPECS_MAX)
			assert.equal(2160, sp.h)
			sp = specs_of(string.rep("9", 1000000))
			assert.is_true(#sp.text <= state.SPECS_MAX)
			assert.is_false(sp.none)
			assert.is_nil(sp.w)
			sp = specs_of(string.rep("\1", 500))
			assert.is_true(#sp.text <= state.SPECS_MAX)
			assert.is_nil(sp.text:find("%c")) -- nothing but the cut mark is left
			assert.is_nil(sp.w)
		end)

		it("reads the two support flags as true, false or unknown, like every flag", function()
			local cases = { { true, true }, { false, false }, { 1, true }, { 0, false }, { "yes", nil }, { 2, nil },
				{ {}, nil }, { 0.5, nil } }
			for _, c in ipairs(cases) do
				local m = state.from_api(with_signal("1920 x 1080 @ 60000 - SDR", c[1], c[1]))
				assert.equal(c[2], m.video_supported)
				assert.equal(c[2], m.audio_supported)
			end
			local m = state.from_api(with_signal("1920 x 1080 @ 60000 - SDR", true, nil))
			assert.is_true(m.video_supported)
			assert.is_nil(m.audio_supported)
			m = state.from_api(with_signal("", false, false))
			assert.is_false(m.video_supported)
			assert.is_false(m.audio_supported)
		end)

		it("reports the signal's changes after the inputs, in the documented order", function()
			local before = state.from_api(with_signal("3840 x 2160 @ 60000 - SDR", true, true))
			local _, none = state.from_api(with_signal("3840 x 2160 @ 60000 - SDR", true, true), before)
			assert.same({}, none)
			local _, changes = state.from_api(with_signal("3840 x 2160 @ 24000 - Dolby Vision", true, true), before)
			assert.same({ "specs" }, changes)
			-- The link drops: the specs empty, the flags false, the output unplugged; the
			-- picture (#602) goes from true to false with them.
			local raw = with_signal("", false, false)
			raw.hdmi.output.status = "plugged"
			_, changes = state.from_api(raw, before)
			assert.same({ "output", "specs", "video_supported", "audio_supported", "picture" }, changes)
			assert.same({ "inputs", "output", "specs", "video_supported", "audio_supported", "picture", "power" },
				{ unpack(state.FIELDS, 13, 19) })
			-- Only the output flaps.
			raw = with_signal("3840 x 2160 @ 60000 - SDR", true, true)
			raw.hdmi.output.status = "unplugged"
			_, changes = state.from_api(raw, before)
			assert.same({ "output" }, changes)
			-- An older level's first read has none of them, so none is reported.
			local first, firsts = state.from_api(hsb2(), nil)
			assert.same({ status = "linked" }, first.output)
			assert.is_true(contains(firsts, "output"))
			assert.is_false(contains(firsts, "specs"))
			assert.is_false(contains(firsts, "video_supported"))
		end)

		it("changes no row and no other field", function()
			local with = state.from_api(with_signal("3840 x 2160 @ 60000 - SDR", true, true))
			local without = state.from_api(hsb2())
			assert.same(state.describe(without), state.describe(with))
			for _, name in ipairs(state.FIELDS) do
				if name ~= "specs" and name ~= "video_supported" and name ~= "audio_supported" and name ~= "picture" then
					assert.same(without[name], with[name], name)
				end
			end
			assert.is_nil(without.picture, "no specs, no verdict (#602)")
			assert.is_true(with.picture)
		end)

		it("keeps every new field a documented one and copies nothing else of hdmi", function()
			local raw = with_signal("3840 x 2160 @ 60000 - SDR", true, true)
			raw.hdmi.secretThing = "must not appear"
			raw.hdmi.output.key = "must not appear either"
			local m = state.from_api(raw)
			local known = {}
			for _, name in ipairs(state.FIELDS) do known[name] = true end
			for k in pairs(m) do
				assert.is_true(known[k] == true, "unexpected model field " .. tostring(k))
			end
			assert.same({ "status" }, (function()
				local keys = {}
				for k in pairs(m.output) do keys[#keys + 1] = k end
				return keys
			end)())
		end)
	end)

	-- #603 (docs/syncbox-levels-design.md 3.3, 4.2, 9.2): each sync mode's own intensity, current or
	-- not (SB47), which the session's levels write and programming's effective() read.
	describe("model.intensities (#603)", function()
		it("reads all three modes' intensity whatever the current mode, model.intensity unchanged", function()
			local raw = hsb2()
			local cases = {
				-- mode, syncActive, hdmiActive, lastSyncMode, model.intensity
				{ "video", true, true, "video", "high" }, { "game", true, true, "game", "intense" },
				{ "music", true, true, "music", "moderate" }, { "passthrough", false, true, "game", "intense" },
				{ "powersave", false, false, "music", "moderate" }, { "ambient", true, true, "video", "high" },
			}
			for _, c in ipairs(cases) do
				raw.execution.mode, raw.execution.syncActive, raw.execution.hdmiActive = c[1], c[2], c[3]
				raw.execution.lastSyncMode = c[4]
				local m = state.from_api(raw)
				assert.same({ video = "high", game = "intense", music = "moderate" }, m.intensities, c[1])
				assert.equal(c[5], m.intensity, c[1])
			end
		end)

		it("leaves out a mode whose object or intensity the read lacks, and is absent when all three lack it",
			function()
				local raw = hsb2()
				raw.execution.game = nil
				assert.same({ video = "high", music = "moderate" }, state.from_api(raw).intensities)
				raw.execution.music = { palette = "neutral" }
				assert.same({ video = "high" }, state.from_api(raw).intensities)
				raw.execution.music = "intense"
				assert.same({ video = "high" }, state.from_api(raw).intensities, "an object, or nothing")
				raw.execution.video = { backgroundLighting = true }
				local m = state.from_api(raw)
				assert.is_nil(m.intensities)
				assert.is_nil(m.intensity)
				m = state.from_api({ device = {}, execution = {} })
				assert.is_nil(m.intensities)
			end)

		it("reads a level it does not know as unknown, and keeps none of the box's text", function()
			local raw = hsb2()
			raw.execution.video.intensity = "blinding"
			raw.execution.game.intensity = 3
			raw.execution.music.intensity = ""
			local m = state.from_api(raw)
			assert.same({ video = "unknown", game = "unknown", music = "unknown" }, m.intensities)
			assert.equal("unknown", m.intensity)
			raw.execution.game.intensity = { "intense" }
			raw.execution.music.intensity = "Intense"
			assert.same({ video = "unknown", game = "unknown", music = "unknown" }, state.from_api(raw).intensities)
			for _, level in ipairs({ "subtle", "moderate", "high", "intense" }) do
				raw.execution.video.intensity = level
				assert.equal(level, state.from_api(raw).intensities.video, level)
			end
		end)

		it("reads only the three sync modes and only their intensity", function()
			local raw = hsb2()
			raw.execution.ambient = { intensity = "high" }
			raw.execution.passthrough = { intensity = "subtle" }
			raw.execution.powersave = { intensity = "subtle" }
			raw.execution.video.palette, raw.execution.video.extra = "neutral", { deep = true }
			local m = state.from_api(raw)
			assert.same({ video = "high", game = "intense", music = "moderate" }, m.intensities)
			assert.same(state.from_api(hsb2()), m, "the rest reads as without them")
		end)

		it("stands in state.FIELDS right after intensity and is reported when one mode's level changes", function()
			local at = {}
			for i, name in ipairs(state.FIELDS) do at[name] = i end
			assert.equal(at.intensity + 1, at.intensities)
			assert.equal(at.intensities + 1, at.brightness)
			local before = state.from_api(hsb2())
			local raw = hsb2()
			raw.execution.game.intensity = "subtle"
			local _, changes = state.from_api(raw, before)
			assert.same({ "intensities" }, changes, "a mode that is not current: model.intensity unchanged")
			raw = hsb2()
			raw.execution.video.intensity = "intense"
			raw.execution.brightness = 200
			_, changes = state.from_api(raw, before)
			assert.same({ "intensity", "intensities", "brightness" }, changes)
			raw = hsb2()
			raw.execution.music = nil
			_, changes = state.from_api(raw, before)
			assert.same({ "intensities" }, changes)
			local _, none = state.from_api(hsb2(), before)
			assert.same({}, none, "the same levels: no change")
		end)

		it("leaves every row as it was", function()
			local raw = hsb2()
			local t = state.describe(state.from_api(raw))
			raw.execution.game.intensity, raw.execution.music.intensity = "subtle", "subtle"
			assert.same(t, state.describe(state.from_api(raw)))
			assert.equal("Video, high, brightness 100 % on Living Room TV", t.sync)
		end)
	end)

	-- #602 (docs/syncbox-awake-design.md 4.1, 4.5, 4.9, 16.2): model.awake, model.picture and the
	-- device fields keep-awake's gate 5 and the Firmware row read.
	describe("awake, picture and the device fields (#602)", function()
		local function exec(mode, active)
			local raw = hsb2()
			raw.execution.mode, raw.execution.hdmiActive = mode, active
			raw.execution.syncActive = mode == "video" or mode == "game" or mode == "music"
			return state.from_api(raw)
		end

		it("model.awake for every combination of mode and hdmiActive (4.1)", function()
			local cases = {
				-- mode, hdmiActive, awake (false is asleep, nil unknown)
				{ "passthrough", true, true }, { "video", true, true }, { "game", true, true },
				{ "music", true, true },
				{ "powersave", false, false }, { "powersave", nil, false },
				{ "powersave", true, nil },     -- the two disagree
				{ "passthrough", false, nil }, { "video", false, nil }, { "music", false, nil },
				{ "passthrough", nil, nil }, { "video", nil, nil },
				{ "ambient", true, nil }, { "ambient", false, nil }, { "ambient", nil, nil }, -- a mode it does not know
				{ nil, true, nil }, { nil, false, nil }, { nil, nil, nil }, -- both absent
				{ 7, true, nil },
				{ "powersave", "yes", false }, -- hdmiActive that is no flag reads absent
			}
			for _, c in ipairs(cases) do
				local m = exec(c[1], c[2])
				assert.equal(c[3], m.awake, tostring(c[1]) .. "/" .. tostring(c[2]))
				assert.equal(c[3], state.awake_of(m), tostring(c[1]) .. "/" .. tostring(c[2]))
			end
			assert.is_nil(state.awake_of(nil), "no read")
			assert.is_nil(state.awake_of({}), "nothing known")
			assert.is_true(state.awake_of({ power = "on", mode = "video" }))
		end)

		it("model.picture for every combination of specs and videoSyncSupported (16.2)", function()
			local function with(specs, video)
				local raw = hsb2()
				raw.hdmi.contentSpecs, raw.hdmi.videoSyncSupported = specs, video
				return state.from_api(raw)
			end
			local cases = {
				-- contentSpecs, videoSyncSupported, picture
				{ "3840 x 2160 @ 60000 - SDR", true, true },
				{ "3840 x 2160 @ 60000 - SDR", false, nil }, -- a signal the box cannot sync: not judged here
				{ "3840 x 2160 @ 60000 - SDR", nil, nil },
				{ "4K HDR", true, true },                      -- a spelling it does not know is still a signal
				{ "0 x 0 @ 0 - SDR", false, false },           -- AF4, the stuck box (SB130)
				{ "0 x 0 @ 0 - SDR", nil, false },
				{ "", false, false },
				{ "0 x 0 @ 0 - SDR", true, nil },              -- "no signal" said syncable: contradictory
				{ nil, true, nil }, { nil, false, nil }, { nil, nil, nil }, -- no specs
				{ 42, true, nil },
			}
			for _, c in ipairs(cases) do
				local m = with(c[1], c[2])
				assert.equal(c[3], m.picture, tostring(c[1]) .. "/" .. tostring(c[2]))
				assert.equal(c[3], state.picture_of(m), tostring(c[1]) .. "/" .. tostring(c[2]))
			end
			assert.is_nil(state.picture_of(nil))
			assert.is_nil(state.picture_of({ video_supported = true }))
		end)

		it("a sleep and a wake change awake, power and mode in the changes list", function()
			local awake = exec("passthrough", true)
			local _, changes = state.from_api((function()
				local raw = hsb2()
				raw.execution.mode, raw.execution.hdmiActive, raw.execution.syncActive = "powersave", false, false
				return raw
			end)(), awake)
			assert.same({ "power", "mode", "awake" }, changes)
		end)

		-- The device object as tests/fixtures/hue_syncbox.lua writes it (R1 §2.5).
		local function with_device(fields)
			local raw = hsb2()
			for k, v in pairs(fields) do raw.device[k] = v end
			return state.from_api(raw)
		end

		it("reads device.action: none at rest, a firmware action's name while one runs (4.5 gate 5)", function()
			assert.equal("none", with_device({ action = "none" }).action)
			for _, a in ipairs({ "doSoftwareRestart", "doFirmwareUpdate", "checkForFirmwareUpdates", "somethingNew" }) do
				assert.equal(a, with_device({ action = a }).action, a)
			end
			assert.is_nil(with_device({}).action, "absent")
			assert.is_nil(with_device({ action = "" }).action, "empty text is none sent")
			assert.equal("unknown", with_device({ action = 3 }).action)
			assert.equal("unknown", with_device({ action = {} }).action)
			local long = with_device({ action = string.rep("a", 100) .. "\n" }).action
			assert.is_true(#long <= state.SHORT_MAX)
			assert.is_nil(long:find("%c"))
		end)

		-- #602 4.5 gate 5, amended 2026-12-04: a value no document names holds for a settle, not for good.
		it("tells gate 5's kinds of device.action: idle, a known firmware action, anything else", function()
			for _, a in ipairs({ "none", "" }) do
				assert.equal("idle", state.action_kind(a), a)
			end
			assert.equal("idle", state.action_kind(nil))
			for _, a in ipairs({ "doSoftwareRestart", "doFirmwareUpdate", "checkForFirmwareUpdates" }) do
				assert.equal("firmware", state.action_kind(a), a)
				assert.equal("firmware", state.action_kind(with_device({ action = a }).action), a)
			end
			for _, a in ipairs({ "somethingNew", "unknown", "None", "updating", 3, {} }) do
				assert.equal("other", state.action_kind(a), tostring(a))
			end
			assert.equal("other", state.action_kind(with_device({ action = 3 }).action))
		end)

		it("holds a value of kind other for the settle from its first read, then lets it pass while it reads the same",
			function()
				local g = state.action_gate(120000)
				assert.is_false(g:see("none", 0))
				assert.is_false(g:busy("none", 0))
				assert.is_nil(g:value())
				assert.is_false(g:see("somethingNew", 1000))
				assert.equal("somethingNew", g:value())
				assert.same({ true, 120000 }, { g:busy("somethingNew", 1000) })
				assert.same({ true, 1 }, { g:busy("somethingNew", 120999) })
				assert.is_false(g:see("somethingNew", 60000), "the same value: the clock runs from its first read")
				assert.is_true(g:see("somethingNew", 121000), "the one read where it lapses")
				assert.same({ false }, { g:busy("somethingNew", 121000) })
				assert.is_false(g:see("somethingNew", 181000), "it lapses once")
				assert.is_false(g:busy("somethingNew", 181000))
				-- One this clock has not seen holds; another value starts afresh.
				assert.is_true(g:busy("otherThing", 181000))
				assert.is_false(g:see("otherThing", 182000))
				assert.is_true(g:busy("otherThing", 301999))
				assert.is_true(g:see("otherThing", 302000))
				-- The idle value ends the clock: the same value again starts afresh.
				assert.is_false(g:see("none", 400000))
				assert.is_nil(g:value())
				g:see("otherThing", 401000)
				assert.is_true(g:busy("otherThing", 500000))
			end)

		it("holds a known firmware action for as long as it reads, as before", function()
			local g = state.action_gate(120000)
			for t = 0, 3600000, 60000 do
				assert.is_false(g:see("doFirmwareUpdate", t))
				assert.is_true(g:busy("doFirmwareUpdate", t), tostring(t))
			end
			assert.is_nil(g:value())
		end)

		it("takes a value that is not text as from_api writes it, \"unknown\"", function()
			local g = state.action_gate(1000)
			g:see(3, 0)
			assert.equal("unknown", g:value())
			assert.is_true(g:see({}, 1000), "the same \"unknown\"")
			assert.is_false(g:busy("unknown", 1000))
			assert.is_false(g:busy(7, 1000))
		end)

		it("reads device.update: the auto-update and its UTC hour", function()
			assert.same({ auto = true, hour = 3 },
				with_device({ update = { autoUpdateEnabled = true, autoUpdateTime = 3 } }).update)
			assert.same({ auto = false, hour = 4 },
				with_device({ update = { autoUpdateEnabled = false, autoUpdateTime = 4 } }).update)
			assert.same({ auto = true, hour = 0 },
				with_device({ update = { autoUpdateEnabled = 1, autoUpdateTime = 0 } }).update)
			assert.same({ auto = true, hour = 23 },
				with_device({ update = { autoUpdateEnabled = true, autoUpdateTime = 23 } }).update)
			for _, bad in ipairs({ 24, -1, 3.5, "3", 0 / 0, math.huge, {} }) do
				local u = with_device({ update = { autoUpdateEnabled = true, autoUpdateTime = bad } }).update
				if bad == "3" then
					assert.equal(3, u.hour, "a number in text reads as the number, like every number the box sends")
				else
					assert.is_nil(u.hour, tostring(bad))
				end
				assert.is_true(u.auto)
			end
			assert.same({}, with_device({ update = { autoUpdateEnabled = "yes" } }).update)
			assert.is_nil(with_device({}).update)
			assert.is_nil(with_device({ update = "daily" }).update)
		end)

		it("reads the version waiting to install, and none when it is empty or the running one", function()
			assert.equal("3.7.0", with_device({ firmwareVersion = "3.6.0", updatableFirmwareVersion = "3.7.0" })
				.update_available)
			assert.is_nil(with_device({ firmwareVersion = "3.6.0", updatableFirmwareVersion = "" }).update_available)
			assert.is_nil(with_device({ firmwareVersion = "3.6.0", updatableFirmwareVersion = "3.6.0" }).update_available)
			assert.is_nil(with_device({ updatableFirmwareVersion = 370 }).update_available)
			assert.is_nil(with_device({}).update_available)
		end)

		it("reads the house box's own fields as AM1 did (AF15): action none, the device fields documented", function()
			local raw = hsb2()
			raw.device.firmwareVersion, raw.device.apiLevel = "3.6.0", 14
			raw.device.action, raw.device.ledMode, raw.device.wifiState = "none", 1, "wan"
			raw.device.update = { autoUpdateEnabled = true, autoUpdateTime = 3 }
			raw.device.updatableFirmwareVersion, raw.device.updatableBuildNumber = "", 0
			raw.device.lastCheckedUpdate = "2026-12-04T03:00:00Z"
			local m = state.from_api(raw)
			assert.equal("none", m.action)
			assert.same({ auto = true, hour = 3 }, m.update)
			assert.is_nil(m.update_available)
			local known = {}
			for _, name in ipairs(state.FIELDS) do known[name] = true end
			for k in pairs(m) do
				assert.is_true(known[k] == true, "unexpected model field " .. tostring(k))
			end
		end)

		it("writes the update on the Firmware row, on the controller's clock (4.9)", function()
			local raw = hsb2()
			raw.device.firmwareVersion, raw.device.apiLevel = "3.6.0", 14
			raw.device.update = { autoUpdateEnabled = true, autoUpdateTime = 3 }
			local m = state.from_api(raw)
			assert.equal("3.6.0 (API level 14); updates at 03:00", state.describe(m, { utc_offset_s = 0 }).firmware)
			assert.equal("3.6.0 (API level 14); updates at 22:00", state.describe(m, { utc_offset_s = -5 * 3600 }).firmware)
			assert.equal("3.6.0 (API level 14); updates at 08:30",
				state.describe(m, { utc_offset_s = 5.5 * 3600 }).firmware)
			assert.equal("3.6.0 (API level 14); updates at 13:00", state.describe(m, { utc_offset_s = 10 * 3600 }).firmware)
			-- An absurd offset is no offset given: the controller's own clock then.
			assert.truthy(state.describe(m, { utc_offset_s = 0 / 0 }).firmware:match("; updates at %d%d:%d%d$"))
			assert.truthy(state.describe(m).firmware:match("^3%.6%.0 %(API level 14%); updates at %d%d:%d%d$"))
			raw.device.updatableFirmwareVersion = "3.7.0"
			assert.equal("3.6.0 (API level 14); updates at 03:00; update 3.7.0 waiting",
				state.describe(state.from_api(raw), { utc_offset_s = 0 }).firmware)
			raw.device.update = { autoUpdateEnabled = false, autoUpdateTime = 3 }
			assert.equal("3.6.0 (API level 14); automatic updates off; update 3.7.0 waiting",
				state.describe(state.from_api(raw), { utc_offset_s = 0 }).firmware)
			raw.device.update = { autoUpdateEnabled = true }
			raw.device.updatableFirmwareVersion = nil
			assert.equal("3.6.0 (API level 14); updates automatically", state.describe(state.from_api(raw)).firmware)
			raw.device.update = nil
			assert.equal("3.6.0 (API level 14)", state.describe(state.from_api(raw)).firmware)
			-- Nothing of the version known: the dash, whatever the update says.
			raw.device.firmwareVersion, raw.device.apiLevel = nil, nil
			raw.device.update = { autoUpdateEnabled = true, autoUpdateTime = 3 }
			assert.equal(DASH, state.describe(state.from_api(raw)).firmware)
		end)
	end)

	describe("describe", function()
		it("gives the rows of an 8K box syncing in line", function()
			local t = state.describe(state.from_api(hsb2()))
			assert.equal("Video, high, brightness 100 % on Living Room TV", t.sync)
			assert.equal("1 Apple TV (on), 2 PlayStation, 3 " .. DASH .. ", 4 " .. DASH, t.inputs)
			assert.equal("Hue Play HDMI Sync Box 8K (HSB2)", t.model)
			assert.equal("2.5.4 (API level 14)", t.firmware)
			assert.equal("Hue Bridge 001788fffe123abc, streaming", t.bridge_link)
			assert.equal("By the box: HDMI CEC and hot-plug; auto-sync on HDMI 1, 2", t.input_switching)
			assert.equal("In line (sources " .. ARROW .. " box " .. ARROW .. " TV or receiver)", t.wiring)
			assert.is_nil(t.refusal)
		end)

		it("names each wiring", function()
			local raw = hsb2()
			raw.behavior.arcBypassMode = 1
			assert.equal("Behind a receiver (ARC bypass on)", state.describe(state.from_api(raw)).wiring)
			raw.behavior.soloMode = 1
			assert.equal("From a receiver's second output (solo mode)", state.describe(state.from_api(raw)).wiring)
		end)

		it("names each model, else the box's own type", function()
			assert.equal("Hue Play HDMI Sync Box (HSB1)", state.describe(state.from_api(hsb1())).model)
			assert.equal("Hue Play HDMI Sync Box 4K (HSB3)", state.describe(state.from_api(hsb3())).model)
			local raw = hsb2()
			raw.device.deviceType = "HSB9"
			assert.equal("HSB9", state.describe(state.from_api(raw)).model)
		end)

		it("shows one input on the 4K box", function()
			assert.equal("1 Apple TV (on)", state.describe(state.from_api(hsb3())).inputs)
		end)

		it("says power save and passthrough without the area or an input marked on", function()
			local raw = hsb2()
			raw.execution.mode, raw.execution.syncActive, raw.execution.hdmiActive = "powersave", false, false
			local t = state.describe(state.from_api(raw))
			assert.equal("Power save", t.sync)
			assert.equal("1 Apple TV, 2 PlayStation, 3 " .. DASH .. ", 4 " .. DASH, t.inputs)
			raw.execution.mode, raw.execution.hdmiActive = "passthrough", true
			raw.execution.hdmiSource = "input2"
			t = state.describe(state.from_api(raw))
			assert.equal("Off (passthrough)", t.sync)
			assert.equal("1 Apple TV, 2 PlayStation (on), 3 " .. DASH .. ", 4 " .. DASH, t.inputs)
		end)

		it("writes music and game, and leaves out what is not known", function()
			local raw = hsb2()
			raw.execution.mode = "music"
			assert.equal("Music, moderate, brightness 100 % on Living Room TV", state.describe(state.from_api(raw)).sync)
			raw.execution.mode, raw.execution.brightness, raw.execution.hueTarget, raw.hue.groupId = "game", nil, nil, nil
			assert.equal("Game, intense", state.describe(state.from_api(raw)).sync)
			raw.execution.mode = "ambient"
			assert.equal("Unknown mode (ambient)", state.describe(state.from_api(raw)).sync)
			raw.execution.mode = nil
			assert.equal(DASH, state.describe(state.from_api(raw)).sync)
		end)

		it("names the bridge link's state", function()
			local raw = hsb2()
			local expect = {
				connected = "Hue Bridge 001788fffe123abc, connected",
				busy = "Hue Bridge 001788fffe123abc, busy",
				invalidgroup = "Hue Bridge 001788fffe123abc, invalid area",
				uninitialized = "Hue Bridge 001788fffe123abc, not linked",
				disconnected = "Hue Bridge 001788fffe123abc, disconnected",
				unauthorized = "Hue Bridge 001788fffe123abc, not authorized",
				migrating = "Hue Bridge 001788fffe123abc, unknown (migrating)",
			}
			for st, text in pairs(expect) do
				raw.hue.connectionState = st
				assert.equal(text, state.describe(state.from_api(raw)).bridge_link)
			end
			raw.hue = { connectionState = "uninitialized" }
			assert.equal("Not linked", state.describe(state.from_api(raw)).bridge_link)
			raw.hue = nil
			assert.equal("Not linked", state.describe(state.from_api(raw)).bridge_link)
		end)

		it("refuses a standalone box (O2) and the camera", function()
			local t = state.describe(state.from_api(hsb3_standalone()))
			assert.equal("Not supported: this box runs without a Hue Bridge (standalone mode)", t.refusal)
			assert.equal("Not linked (standalone mode)", t.bridge_link)
			assert.equal("Hue Play HDMI Sync Box 4K (HSB3)", t.model)
			local raw = hsb2()
			raw.device.deviceType, raw.hdmi = "HSC001", nil
			t = state.describe(state.from_api(raw))
			assert.equal(state.REFUSAL_CAMERA, t.refusal)
			assert.equal(DASH, t.inputs)
		end)

		it("says what the box switches by itself", function()
			local raw = hsb2()
			for n = 1, 4 do
				raw.behavior["input" .. n] = { cecInputSwitch = 0, linkAutoSync = 0, hpdInputPortSwitch = 0 }
			end
			local function switching() return state.describe(state.from_api(raw)).input_switching end
			assert.equal("None: the box neither switches inputs nor starts syncing by itself", switching())
			raw.behavior.hpdInputSwitch = 1
			assert.equal("By the box: hot-plug", switching())
			raw.behavior.hpdInputSwitch = 0
			raw.behavior.input3.cecInputSwitch = 1
			assert.equal("By the box: HDMI CEC", switching())
			raw.behavior.input3.cecInputSwitch = 0
			raw.behavior.input4.linkAutoSync = 1
			assert.equal("By the box: auto-sync on HDMI 4", switching())
			raw.behavior = nil
			assert.equal(DASH, switching())
		end)

		it("writes the firmware with whatever is known", function()
			local raw = hsb2()
			raw.device.apiLevel = nil
			assert.equal("2.5.4", state.describe(state.from_api(raw)).firmware)
			raw.device.firmwareVersion, raw.device.apiLevel = nil, 14
			assert.equal("API level 14", state.describe(state.from_api(raw)).firmware)
			raw.device.apiLevel = nil
			assert.equal(DASH, state.describe(state.from_api(raw)).firmware)
		end)

		it("keeps every row within the row cap", function()
			local raw = hsb2()
			for n = 1, 4 do
				raw.hdmi["input" .. n].name = string.rep("n", 200)
			end
			raw.hue.groups[AREA].name = string.rep("a", 200)
			local t = state.describe(state.from_api(raw))
			for key, text in pairs(t) do
				assert.is_true(#text <= state.ROW_MAX, key)
			end
		end)

		it("describes nothing without raising", function()
			local t = state.describe(nil)
			assert.equal(DASH, t.sync)
			assert.equal(DASH, t.inputs)
			assert.equal(DASH, t.model)
			assert.equal(DASH, t.firmware)
			assert.equal("Not linked", t.bridge_link)
			assert.equal(DASH, t.input_switching)
			assert.equal(state.WIRING_TEXTS.in_line, t.wiring)
			assert.is_nil(t.refusal)
		end)
	end)
end)
