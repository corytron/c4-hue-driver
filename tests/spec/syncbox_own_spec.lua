-- syncbox/own.lua (#602, docs/syncbox-awake-design.md 4.9 and 4.10; the
-- owner's answers AQ1 and AQ5 of 2026-12-04, N4; corner cases AC1, AC16,
-- AC29, AC32, AC65 to AC72, AC95, AC96): the box's own automations turned off
-- by the driver itself once the box is learned and kept off, the record of
-- the box's own values and its put-back at Forget Pairing and at the
-- device's deletion. The writes go through the real client to the Lua fake
-- box (tests/helpers/fake_syncbox.lua), whose PUT /behavior applies them
-- (docs/syncbox-behaviour.md SB60 to SB63); the reads are its view, handed
-- over as the poller would. Placeholders only: box 10.0.2.150, id
-- 0A1B2C3D4E5F, token TEST-TOKEN-NOT-REAL.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")
local F = require("fixtures.hue_syncbox")

local NAME = "Living Room Sync Box"
local HOUR = 3600000

describe("syncbox/own.lua (#602)", function()
	local own, state, c4, h, c, o, lines, said, attention, row, gate, w2, notes

	local function new_own(extra)
		local deps = {
			client = c,
			log = log,
			now = function() return c4:GetTime() end,
			box_id = function() return F.BOX_ID end,
			gated = function() return gate end,
			autosync_own = function() return w2 end,
			name = function() return NAME end,
			notify = function(what, text)
				notes[#notes + 1] = { what = what, text = text }
				if what == "say" then
					said[#said + 1] = text
				elseif what == "attention" then
					attention = text
				elseif what == "row" then
					row = text
				end
			end,
		}
		for k, v in pairs(extra or {}) do deps[k] = v end
		return own.new(deps)
	end

	local function rig(fixture, edit, extra)
		for _, name in ipairs({ "common.https", "syncbox.client", "syncbox.state", "syncbox.own" }) do
			package.loaded[name] = nil
		end
		state, own = require("syncbox.state"), require("syncbox.own")
		local clientmod = require("syncbox.client")
		local s = F.copy(F.state[fixture or "HSB2"])
		if edit then edit(s) end
		h = fake.syncbox({ registrations = { [F.REGISTRATION_ID] = F.TOKEN }, state = s })
		local timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end
		c = clientmod.new({ address = F.ADDRESS, token = F.TOKEN, log = log, timer = timer,
			now = function() return c4:GetTime() end })
		c:set_trusted(true)
		o = new_own(extra)
	end

	-- A good read: the box's state now, as the poller hands it over.
	local function read(edit)
		local m = assert(state.from_api(h:view()))
		if edit then edit(m) end
		o:observe(m)
		return m
	end

	-- The two contact reads of design 4.7: the first, then one CONTACT_GAP_MS later.
	local function contact()
		read()
		c4.advance(own.C.CONTACT_GAP_MS)
		read()
	end

	local function puts()
		return h:requests_of("PUT", "/api/v1/behavior")
	end

	local function last_put()
		local list = puts()
		return list[#list] and list[#list].json
	end

	local function behavior()
		return h:value("behavior")
	end

	local function own_sets()
		local out = {}
		for _, args in ipairs(c4.calls_to("PersistSetValue")) do
			if args[1] == own.KEY then out[#out + 1] = args end
		end
		return out
	end

	-- The house box (AF15): every box-wide key 0, input 1's auto-sync and CEC switching on.
	local function house(s)
		local b = s.behavior
		b.inactivePowersave, b.cecPowersave, b.usbPowersave, b.hpdInputSwitch = 0, 0, 0, 0
		for n = 1, 4 do
			b["input" .. n] = { cecInputSwitch = n == 1 and 1 or 0, linkAutoSync = n == 1 and 1 or 0,
				hpdInputPortSwitch = 0 }
		end
	end

	local function all_off(s)
		house(s)
		s.behavior.input1 = { cecInputSwitch = 0, linkAutoSync = 0, hpdInputPortSwitch = 0 }
	end

	before_each(function()
		lines, said, notes = {}, {}, {}
		attention, row, gate, w2 = nil, nil, false, false
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4 = fake.install_c4()
	end)

	after_each(function()
		for _, line in ipairs(lines) do
			assert.is_nil(line:find(F.TOKEN, 1, true), "a log line holds the token: " .. line)
		end
		for _, n in ipairs(notes) do
			assert.is_nil(tostring(n.text):find(F.TOKEN, 1, true), "a text holds the token")
		end
		log.set_debug(false)
		log.sink = print
	end)

	describe("the first write (design 4.9 item 1)", function()
		it("after two reads 10 s apart turns off exactly the keys present and not 0, in one PUT", function()
			rig("HSB2")
			read()
			assert.equal(0, #puts(), "the first read writes nothing")
			c4.advance(5000)
			read()
			assert.equal(0, #puts(), "5 s is not the contact gap")
			c4.advance(5000)
			read()
			assert.equal(1, #puts())
			assert.same({ inactivePowersave = 0, cecPowersave = 0, input1 = { cecInputSwitch = 0, linkAutoSync = 0 },
				input2 = { cecInputSwitch = 0 } }, last_put())
			local b = behavior()
			assert.equal(0, b.inactivePowersave)
			assert.equal(0, b.cecPowersave)
			assert.same({ cecInputSwitch = 0, linkAutoSync = 0, hpdInputPortSwitch = 0 }, b.input1)
			assert.equal(0, b.arcBypassMode, "the wiring is the offer's click")
			assert.same({ "Turned off Living Room Sync Box's own automations so Control4 decides: idle power save "
				.. "(20 min), CEC power save, auto-sync on HDMI 1, CEC switching on HDMI 1 and 2 (#602)" }, said)
			read()
			assert.equal(1, #puts(), "nothing on, nothing more")
			assert.equal("Kept off by Control4", o:row())
		end)

		it("on the house box (AF15) turns off input 1's auto-sync and CEC switching", function()
			rig("HSB2", house)
			contact()
			assert.same({ input1 = { cecInputSwitch = 0, linkAutoSync = 0 } }, last_put())
			assert.same({ "Turned off Living Room Sync Box's own automations so Control4 decides: auto-sync on HDMI 1, "
				.. "CEC switching on HDMI 1 (#602)" }, said)
		end)

		it("sends only the keys each model has: HSB1 (no per-input hot-plug), HSB3 (input 1, no USB or box hot-plug)",
			function()
				rig("HSB1")
				contact()
				assert.same({ inactivePowersave = 0, cecPowersave = 0, usbPowersave = 0, hpdInputSwitch = 0,
					input1 = { cecInputSwitch = 0 }, input2 = { cecInputSwitch = 0 } }, last_put())
				assert.equal(0, behavior().usbPowersave)
				assert.equal(0, behavior().input1.hdrMode, "a picture setting is never written")
				assert.equal(200, puts()[1].status)
				rig("HSB3")
				contact()
				assert.same({ inactivePowersave = 0, cecPowersave = 0,
					input1 = { cecInputSwitch = 0, hpdInputPortSwitch = 0, linkAutoSync = 0 } }, last_put())
				assert.equal(200, puts()[1].status)
				assert.truthy(said[#said]:find("idle power save (10 min), CEC power save, auto-sync on HDMI 1, CEC "
					.. "switching on HDMI 1, hot-plug switching on HDMI 1", 1, true), said[#said])
			end)

		it("nothing on, nothing sent; the record is written all the same", function()
			rig("HSB2", all_off)
			contact()
			c4.advance(60000)
			read()
			assert.equal(0, #puts())
			assert.same({}, said)
			assert.equal("Kept off by Control4", o:row())
			local rec = o:record()
			assert.equal(F.BOX_ID, rec.box_id)
			assert.equal(0, rec.values.inactivePowersave)
			assert.equal(0, rec.values["input1.linkAutoSync"])
		end)

		it("writes nothing for a read with no behavior, a value it does not know, or another box (AR3)", function()
			rig("HSB2")
			read(function(m) m.behavior = nil end)
			c4.advance(own.C.CONTACT_GAP_MS)
			read(function(m) m.behavior = nil end)
			assert.equal(0, #puts())
			assert.equal(own.UNKNOWN, o:row())
			read(function(m) m.id = "0A1B2C3D4E60" end)
			assert.equal(0, #puts(), "a read of another box")
			-- The idle timer out of range: the model leaves it out, the rest go.
			h.state.behavior.inactivePowersave = 20000
			read()
			assert.same({ cecPowersave = 0, input1 = { cecInputSwitch = 0, linkAutoSync = 0 },
				input2 = { cecInputSwitch = 0 } }, last_put())
		end)

		it("is the first write again after a driver start: two reads first, then no fight is counted", function()
			rig("HSB2")
			contact()
			h.state.behavior.cecPowersave = 1 -- turned on while the driver was down
			o = new_own()
			read()
			assert.equal(1, #puts())
			c4.advance(own.C.CONTACT_GAP_MS)
			read()
			assert.equal(2, #puts())
			assert.same({ cecPowersave = 0 }, last_put())
			assert.truthy(said[#said]:find("^Turned off Living Room Sync Box's own automations"), said[#said])
		end)
	end)

	describe("the record of the box's own values", function()
		it("is written once, before the first PUT, and never replaced (a re-assertion, a firmware reset: AC66)",
			function()
				rig("HSB2")
				local puts_at_set = {}
				o = new_own({ persist_set = function(k, v)
					if k == own.KEY then puts_at_set[#puts_at_set + 1] = #puts() end
					c4:PersistSetValue(k, v)
				end })
				contact()
				assert.same({ 0 }, puts_at_set, "recorded before the PUT went")
				local first = o:record()
				assert.same({ inactivePowersave = 20, cecPowersave = 1, usbPowersave = 0, hpdInputSwitch = 0,
					["input1.cecInputSwitch"] = 1, ["input1.linkAutoSync"] = 1, ["input1.hpdInputPortSwitch"] = 0,
					["input2.cecInputSwitch"] = 1, ["input2.linkAutoSync"] = 0, ["input2.hpdInputPortSwitch"] = 0,
					["input3.cecInputSwitch"] = 0, ["input3.linkAutoSync"] = 0, ["input3.hpdInputPortSwitch"] = 0,
					["input4.cecInputSwitch"] = 0, ["input4.linkAutoSync"] = 0, ["input4.hpdInputPortSwitch"] = 0 },
					first.values)
				-- The Hue Sync app turns one on: written again, the record stays.
				h.state.behavior.input1.linkAutoSync = 1
				c4.advance(60000)
				read()
				assert.equal(2, #puts())
				-- A firmware update resets everything to its defaults.
				for k, v in pairs(F.state.HSB2.behavior) do h.state.behavior[k] = F.copy(v) end
				h.state.behavior.inactivePowersave = 30
				h.state.device.buildNumber = 2050500
				c4.advance(60000)
				read()
				assert.equal(2, #puts(), "120 s after a build change")
				c4.advance(own.C.FIRMWARE_SETTLE_MS)
				read()
				assert.equal(3, #puts())
				assert.same(first, o:record(), "the record is as first written")
				assert.equal(1, #own_sets())
				assert.is_false(own_sets()[1][3], "plain: no encrypted flag")
			end)

		it("of another box is never applied: this box's replaces it at its first sight (AC16, AC29)", function()
			rig("HSB2")
			c4.persist[own.KEY] = { v = 1, box_id = "0A1B2C3D4E60", at = 1, values = { inactivePowersave = 5,
				["input3.linkAutoSync"] = 1 } }
			o = new_own()
			assert.is_nil(o:record())
			contact()
			local rec = o:record()
			assert.equal(F.BOX_ID, rec.box_id)
			assert.equal(20, rec.values.inactivePowersave)
			assert.equal(0, rec.values["input3.linkAutoSync"])
			assert.equal(F.BOX_ID, c4.persist[own.KEY].box_id)
		end)

		it("carries over the inputs offer's record (Let Control4 choose inputs, before #602), then deletes it",
			function()
				-- The beta house clicked Let Control4 choose inputs: the box reads Control4's 0.
				rig("HSB2", function(s)
					s.behavior.cecPowersave = 0
					s.behavior.input1.cecInputSwitch, s.behavior.input1.linkAutoSync = 0, 0
					s.behavior.input2.cecInputSwitch = 0
				end)
				assert.equal(own.LEGACY_KEY, require("syncbox.offers").KEY)
				c4.persist[own.LEGACY_KEY] = { v = 1, box_id = F.BOX_ID, at = 1, values = { cecPowersave = 1,
					["input1.cecInputSwitch"] = 1, ["input1.linkAutoSync"] = 1, ["input2.cecInputSwitch"] = 1 } }
				contact()
				local rec = o:record()
				assert.equal(1, rec.values.cecPowersave, "the values from before the click win")
				assert.equal(1, rec.values["input1.linkAutoSync"])
				assert.equal(1, rec.values["input2.cecInputSwitch"])
				assert.equal(20, rec.values.inactivePowersave, "the rest as read")
				assert.is_nil(c4.persist[own.LEGACY_KEY])
				assert.same({ inactivePowersave = 0 }, last_put())
				local found = false
				for _, line in ipairs(lines) do found = found or line:find("carried over", 1, true) ~= nil end
				assert.is_true(found, "logged once")
			end)

		it("deletes another box's inputs offer record and never applies it", function()
			rig("HSB2", all_off)
			c4.persist[own.LEGACY_KEY] = { v = 1, box_id = "0A1B2C3D4E60", values = { cecPowersave = 1 } }
			contact()
			assert.is_nil(c4.persist[own.LEGACY_KEY])
			assert.equal(0, o:record().values.cecPowersave)
		end)

		it("drops a stored record it cannot use and records the box again", function()
			rig("HSB2")
			c4.persist[own.KEY] = "garbage"
			o = new_own()
			contact()
			assert.equal(F.BOX_ID, o:record().box_id)
			assert.equal(20, o:record().values.inactivePowersave)
		end)
	end)

	describe("the re-assertion and its back-off (design 4.9 items 2 and 5)", function()
		local function turn_on_and_read(gap)
			h.state.behavior.input1.linkAutoSync = 1
			c4.advance(gap or 60000)
			read()
		end

		it("writes a key back on again at the next read, said once an hour per key (AC65)", function()
			rig("HSB2")
			contact()
			said = {}
			turn_on_and_read()
			assert.same({ input1 = { linkAutoSync = 0 } }, last_put())
			assert.equal(0, behavior().input1.linkAutoSync)
			assert.same({ "Turned Living Room Sync Box's auto-sync on HDMI 1 off again (it was turned on outside "
				.. "Control4)" }, said)
			turn_on_and_read()
			assert.equal(3, #puts())
			assert.equal(1, #said, "once an hour per key")
			h.state.behavior.cecPowersave, h.state.behavior.inactivePowersave = 1, 20
			c4.advance(60000)
			read()
			assert.same({ cecPowersave = 0, inactivePowersave = 0 }, last_put())
			assert.equal("Turned Living Room Sync Box's idle power save (20 min), CEC power save off again (they were "
				.. "turned on outside Control4)", said[2])
		end)

		it("after three in an hour writes the key once an hour, with Attention, and never leaves it on (AC72)",
			function()
				rig("HSB2")
				contact()
				for _ = 1, 3 do turn_on_and_read() end
				assert.equal(4, #puts())
				assert.is_nil(attention)
				turn_on_and_read()
				assert.equal(4, #puts(), "the fourth within the hour waits")
				assert.equal("Something keeps turning Living Room Sync Box's auto-sync on HDMI 1 back on (3 times in the "
					.. "last hour; the Hue Sync app or another controller): the driver turns it off once an hour",
					attention)
				assert.equal(attention, o:attention())
				assert.truthy(o:row():find("auto-sync on HDMI 1 keeps coming back on (turned off once an hour)", 1, true))
				-- An hour after the last write it goes again, once.
				c4.advance(HOUR - 60000)
				read()
				assert.equal(5, #puts())
				turn_on_and_read()
				assert.equal(5, #puts(), "still once an hour")
				-- Left alone, it stays off for an hour: the back-off ends.
				h.state.behavior.input1.linkAutoSync = 0
				c4.advance(HOUR)
				read()
				assert.is_nil(attention)
				turn_on_and_read()
				assert.equal(6, #puts(), "written at once again")
			end)

		it("counts a PUT with no answer toward the back-off (AC96)", function()
			rig("HSB2", house)
			h:silence(true)
			contact()
			assert.equal(1, #puts())
			c4.advance(10000) -- the transfer's timeout: no answer
			for _ = 1, 4 do
				c4.advance(60000)
				read()
				c4.advance(10000)
			end
			assert.equal(3, #puts(), "the first write and two more, then once an hour")
			assert.truthy(attention and attention:find("auto-sync on HDMI 1, CEC switching on HDMI 1 back on", 1, true),
				tostring(attention))
			assert.truthy(attention:find("turns them off once an hour", 1, true))
		end)

		it("tries a key the box refused with 15 again at the next read, counting it", function()
			rig("HSB2", house)
			h:fault("5xx", { status = 400, body = { code = 15, message = "Invalid Value" }, method = "PUT",
				path = "/behavior", count = 1 })
			contact()
			assert.equal(1, #puts())
			assert.equal(1, behavior().input1.linkAutoSync)
			c4.advance(60000)
			read()
			assert.equal(2, #puts())
			assert.equal(0, behavior().input1.linkAutoSync)
		end)
	end)

	describe("refusals (design 4.9 item 4)", function()
		it("splits a 13 into one PUT per key, skips the refused key on that build and names it (AC71)", function()
			rig("HSB2")
			h:fault("5xx", { status = 400, body = { code = 13, message = "Invalid Key" }, method = "PUT",
				path = "/behavior", count = 2 })
			contact()
			local list = puts()
			assert.equal(6, #list, "the whole write, then one per key")
			assert.same({ cecPowersave = 0 }, list[2].json)
			assert.same({ inactivePowersave = 0 }, list[3].json)
			assert.same({ input1 = { cecInputSwitch = 0 } }, list[4].json)
			assert.same({ input1 = { linkAutoSync = 0 } }, list[5].json)
			assert.same({ input2 = { cecInputSwitch = 0 } }, list[6].json)
			assert.equal(1, behavior().cecPowersave)
			assert.equal(0, behavior().inactivePowersave)
			assert.equal("Living Room Sync Box refuses to turn off its CEC power save (code 13): it may sleep when the TV "
				.. "turns off", attention)
			assert.truthy(o:row():find("the box refuses to turn off its CEC power save", 1, true), o:row())
			assert.same({ "Turned off Living Room Sync Box's own automations so Control4 decides: idle power save "
				.. "(20 min), auto-sync on HDMI 1, CEC switching on HDMI 1 and 2 (#602)" }, said)
			c4.advance(60000)
			read()
			assert.equal(6, #puts(), "not sent again on this build")
			-- A new build may take it: after the settle it is tried again.
			h.state.device.buildNumber = 2050500
			c4.advance(60000)
			read()
			c4.advance(own.C.FIRMWARE_SETTLE_MS)
			read()
			assert.equal(7, #puts())
			assert.same({ cecPowersave = 0 }, last_put())
			assert.is_nil(attention)
		end)
	end)

	describe("the gates (design 4.9 item 3)", function()
		it("sends nothing while the driver's gates hold, and the write goes at the first read after (AC78)", function()
			rig("HSB2", house)
			gate = true
			contact()
			c4.advance(60000)
			read()
			assert.equal(0, #puts(), "a Control4 write waiting, a take-over, the wiring offer's PUT")
			assert.truthy(o:row():find("turning off auto-sync on HDMI 1, CEC switching on HDMI 1", 1, true), o:row())
			gate = false
			read()
			assert.equal(1, #puts())
		end)

		it("sends nothing during a firmware action, nor for 120 s after a build change (gate 5)", function()
			rig("HSB2", house)
			read()
			c4.advance(own.C.CONTACT_GAP_MS)
			read(function(m) m.action = "doFirmwareUpdate" end)
			assert.equal(0, #puts())
			h.state.device.buildNumber = 2050500
			c4.advance(60000)
			read(function(m) m.action = "none" end)
			assert.equal(0, #puts(), "the build changed")
			c4.advance(own.C.FIRMWARE_SETTLE_MS - 1000)
			read()
			assert.equal(0, #puts(), "119 s after the change seen")
			c4.advance(1000)
			read()
			assert.equal(1, #puts())
		end)

		-- Gate 5, amended 2026-12-04: only the known firmware actions hold for as long as they read.
		it("sends nothing for as long as a known firmware action reads, past FIRMWARE_SETTLE_MS", function()
			rig("HSB2", function(s) house(s); s.device.action = "checkForFirmwareUpdates" end)
			contact()
			for _ = 1, 5 do
				c4.advance(60000)
				read()
			end
			assert.equal(0, #puts())
			h.state.device.action = "none"
			read()
			assert.equal(1, #puts())
		end)

		it("on a device action it does not know sends nothing for FIRMWARE_SETTLE_MS from its first read, then writes",
			function()
				rig("HSB2", function(s) house(s); s.device.action = "somethingNew" end)
				contact()
				assert.equal(0, #puts())
				c4.advance(own.C.FIRMWARE_SETTLE_MS - own.C.CONTACT_GAP_MS - 1000)
				read()
				assert.equal(0, #puts(), "119 s after the value's first read")
				c4.advance(1000)
				read()
				assert.equal(1, #puts())
				assert.same({ input1 = { cecInputSwitch = 0, linkAutoSync = 0 } }, last_put())
				local logged
				for _, line in ipairs(lines) do
					if line:find("[DEBUG]", 1, true) and line:find("somethingNew", 1, true) then logged = line end
				end
				assert.truthy(logged, "a debug line names the value")
				-- Another value starts its own settle; the idle value none ends it at once.
				h.state.device.action = "otherThing"
				h.state.behavior.cecPowersave = 1
				c4.advance(5000)
				read()
				assert.equal(1, #puts(), "a new value holds again")
				h.state.device.action = "none"
				read()
				assert.equal(2, #puts())
				assert.same({ cecPowersave = 0 }, last_put())
			end)

		it("keeps one PUT of its own out at a time", function()
			rig("HSB2", house)
			h:defer(true)
			contact()
			assert.equal(1, #puts())
			c4.advance(5000)
			read()
			assert.equal(1, #puts(), "the first is still out")
			h:answer()
			h:defer(false)
			read()
			assert.equal(1, #puts(), "it landed: nothing on any more")
		end)
	end)

	describe("a receiver's second output with Follow Room None (W2, N4; AC32)", function()
		it("never writes linkAutoSync there; the power-save triggers and the input switching are kept off", function()
			rig("HSB2_second_output")
			w2 = true
			contact()
			assert.same({ inactivePowersave = 0, cecPowersave = 0, input1 = { cecInputSwitch = 0 },
				input2 = { cecInputSwitch = 0 } }, last_put())
			assert.equal(1, behavior().input1.linkAutoSync)
			c4.advance(60000)
			read()
			assert.equal(1, #puts())
			assert.equal("Kept off by Control4; auto-sync on HDMI 1 stays the box's own (Follow Room is None)", o:row())
		end)

		it("puts the recorded linkAutoSync values back when Follow Room is set to None, and off again for a room",
			function()
				rig("HSB2_second_output")
				contact()
				assert.equal(0, behavior().input1.linkAutoSync)
				said = {}
				w2 = true
				c4.advance(60000)
				read()
				assert.same({ input1 = { linkAutoSync = 1 } }, last_put(), "the keys that differ only")
				assert.equal(1, behavior().input1.linkAutoSync)
				assert.same({ "Gave Living Room Sync Box its own auto-sync on HDMI 1 back (Follow Room is None, so the box "
					.. "syncs by itself)" }, said)
				c4.advance(60000)
				read()
				assert.equal(2, #puts())
				w2 = false
				c4.advance(60000)
				read()
				assert.same({ input1 = { linkAutoSync = 0 } }, last_put())
			end)
	end)

	describe("own.WHOLE_INPUT (AM25's fallback)", function()
		after_each(function()
			own.WHOLE_INPUT = false
		end)

		it("sends each input's whole object as the read showed it, the keys to turn off at 0", function()
			rig("HSB2")
			own.WHOLE_INPUT = true
			contact()
			assert.same({ inactivePowersave = 0, cecPowersave = 0,
				input1 = { cecInputSwitch = 0, linkAutoSync = 0, hpdInputPortSwitch = 0 },
				input2 = { cecInputSwitch = 0, linkAutoSync = 0, hpdInputPortSwitch = 0 } }, last_put())
			assert.equal(200, puts()[1].status)
		end)

		it("takes the input's raw object when the model gives one (its picture settings sent as they were)",
			function()
				rig("HSB1")
				own.WHOLE_INPUT = true
				local function with_raw(m)
					for _, i in ipairs(m.behavior.inputs) do
						i.raw = F.copy(h.state.behavior["input" .. i.n])
					end
				end
				read(with_raw)
				c4.advance(own.C.CONTACT_GAP_MS)
				read(with_raw)
				assert.same({ cecInputSwitch = 0, linkAutoSync = 0, hdrMode = 0 }, last_put().input1)
				assert.equal(200, puts()[1].status)
			end)
	end)

	describe("the put-back", function()
		local answers

		local function restore()
			answers = {}
			o:restore(function(ok, text) answers[#answers + 1] = { ok = ok, text = text } end)
			return answers[1]
		end

		it("Forget Pairing: the recorded keys the box still has and that differ, a read, then the record goes (AC68)",
			function()
				rig("HSB2")
				contact()
				h.state.behavior.input1.linkAutoSync = nil -- a firmware that dropped it
				read()
				local before = #h:requests_of("GET", "/api/v1/behavior")
				local a = restore()
				assert.same({ ok = true, text = "put back its own settings (idle power save 20 min, CEC power save, CEC "
					.. "switching on HDMI 1 and 2)" }, a)
				assert.same({ inactivePowersave = 20, cecPowersave = 1, input1 = { cecInputSwitch = 1 },
					input2 = { cecInputSwitch = 1 } }, last_put())
				assert.equal(before + 1, #h:requests_of("GET", "/api/v1/behavior"), "a read that shows them")
				assert.is_nil(o:record())
				assert.is_nil(c4.persist[own.KEY])
				-- Parked: nothing more is written until a reset.
				c4.advance(60000)
				read()
				assert.equal(2, #puts())
			end)

		it("says what stays off when the PUT fails, and keeps the record", function()
			rig("HSB2", house)
			contact()
			h:fault("5xx", { status = 500, method = "PUT", path = "/behavior", count = 1 })
			local a = restore()
			assert.same({ ok = false, text = "left its own auto-sync on HDMI 1, CEC switching on HDMI 1 off (the Hue "
				.. "Sync app can turn them on)" }, a)
			assert.is_not_nil(o:record())
		end)

		it("says so when nothing is recorded, or nothing differs, and sends nothing", function()
			rig("HSB2", all_off)
			assert.same({ ok = true, text = "no settings of its own were recorded to put back" }, restore())
			o:reset("test")
			contact()
			assert.same({ ok = true, text = "its own settings were in place already" }, restore())
			assert.equal(0, #puts())
		end)

		it("the device deleted: one final PUT, no callback, a read in flight dropped, cancel_all spares it (AC67, AC95)",
			function()
				rig("HSB2", house)
				contact()
				assert.equal(0, behavior().input1.linkAutoSync)
				h:defer(true)
				local got = false
				c:get("", function() got = true end) -- the poller's read, in flight
				assert.is_true(o:restore_blind())
				assert.equal(2, #puts())
				assert.same({ input1 = { cecInputSwitch = 1, linkAutoSync = 1 } }, last_put())
				c:cancel_all() -- OnDriverDestroyed
				assert.equal(1, h:answer(), "the read was dropped, the PUT goes on")
				assert.is_false(got)
				assert.equal(1, behavior().input1.linkAutoSync)
				assert.is_not_nil(o:record(), "unconfirmed: the record stays")
			end)

		it("the device deleted with nothing recorded sends nothing", function()
			rig("HSB2")
			assert.is_false(o:restore_blind())
			assert.equal(0, #puts())
		end)
	end)

	describe("the row and reset", function()
		it("reads a dash before a read, the keys it turns off before the first write, then Kept off by Control4",
			function()
				rig("HSB2", house)
				assert.equal(own.UNKNOWN, o:row())
				read()
				assert.equal("Kept off by Control4; turning off auto-sync on HDMI 1, CEC switching on HDMI 1", o:row())
				assert.equal(o:row(), row, "the driver is told when it changes")
				c4.advance(own.C.CONTACT_GAP_MS)
				read()
				assert.equal("Kept off by Control4", row)
			end)

		it("a reset forgets the box: its next first sight waits for two reads again, Attention goes", function()
			rig("HSB2")
			h:fault("5xx", { status = 400, body = { code = 13, message = "Invalid Key" }, method = "PUT",
				path = "/behavior", count = 2 })
			contact()
			assert.is_not_nil(attention)
			o:reset("a new box")
			assert.is_nil(attention)
			assert.equal(own.UNKNOWN, row)
			local n = #puts()
			read()
			assert.equal(n, #puts())
			c4.advance(own.C.CONTACT_GAP_MS)
			read()
			assert.same({ cecPowersave = 0 }, last_put(), "the refused key is tried again")
		end)
	end)

	it("describes the keys in the order of design 4.10", function()
		rig("HSB2")
		assert.equal("idle power save (20 min), CEC power save, USB power save, auto-sync on HDMI 1 and 2, CEC switching "
			.. "on HDMI 1, hot-plug switching, hot-plug switching on HDMI 1, 2 and 3",
			own.describe({ "input2.linkAutoSync", "hpdInputSwitch", "input1.cecInputSwitch",
				"cecPowersave", "inactivePowersave", "usbPowersave", "input1.linkAutoSync", "input3.hpdInputPortSwitch",
				"input1.hpdInputPortSwitch", "input2.hpdInputPortSwitch" }, { inactivePowersave = 20 }))
	end)
end)
