-- syncbox/awake.lua (#602, docs/syncbox-awake-design.md section 4, agent A's row of 16.1): the sync
-- box rests awake, and a box that sleeps anyway is woken. The wake of 4.3 (one { hdmiActive } PUT,
-- alone, tag keep_awake), the classes of 4.4 (every one woken), the gates of 4.5, the bounds of 4.6
-- (the back-off, the sink watch, the bypass and cec_usb holds of R5, switched power), the contact
-- rules of 4.7, the confirming reads asked through soon (4.8), keep-awake inside and after a cure
-- window (4.3, 4.4, 7.6), the texts of 4.10, and the cases AC1 to AC4, AC9 to AC16, AC19, AC20,
-- AC27, AC33, AC34, AC47, AC101, AC105, AC108 and AC114 as far as keep-awake carries them. The module
-- runs on the fake clock of tests/helpers/fake_c4.lua (c4.advance fires its timers), with stand-ins
-- for the queue, the seat module, the room and the driver; the reads are models as
-- syncbox/state.lua builds them. Placeholders only: box 10.0.2.150, id 0A1B2C3D4E5F,
-- "Living Room Sync Box".

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local ID = "0A1B2C3D4E5F"
local OTHER_ID = "0A1B2C3D4E60"
local NIL = {} -- a model field the box does not report

-- A read: the box awake in passthrough on HDMI 1 (plugged, the receiver off), its output not
-- linked, its own power-save triggers off. Shortcuts: asleep (power save), out (the output's
-- status), idle (inactivePowersave minutes), cec, usb (the two triggers); NIL removes a field.
local function model(over)
	over = over or {}
	local asleep = over.asleep
	local m = {
		id = ID, name = "Living Room Box", model = "HSB2", firmware = "3.6.0", build = 7000, api_level = 14,
		power = asleep and "powersave" or "on", mode = asleep and "powersave" or "passthrough",
		syncing = false, input = 1,
		inputs = { { n = 1, status = "plugged" }, { n = 2, status = "unplugged" } },
		output = { status = over.out or "plugged" },
		behavior = { inactive_powersave = over.idle or 0, cec_powersave = over.cec or false,
			usb_powersave = over.usb or false, hpd_input_switch = false, arc_bypass = false, solo = true },
	}
	for k, v in pairs(over) do
		if k ~= "asleep" and k ~= "out" and k ~= "idle" and k ~= "cec" and k ~= "usb" then
			if v == NIL then
				m[k] = nil
			else
				m[k] = v
			end
		end
	end
	if over.out == NIL then
		m.output = nil
	end
	return m
end

local ASLEEP = { asleep = true }

describe("syncbox/awake.lua (#602)", function()
	local awake, c4, h, a, lines

	-- The stand-ins the driver gives keep-awake (16.2) and a record of what it did with them.
	local function new_harness()
		local hs = {
			sent = {}, notes = {}, soons = {}, store = {}, id = ID, pending_now = false, takeover_now = false,
			wiring_now = "second_output", room_now = "off", win = nil, send_result = true,
		}
		hs.seat = { window = function() return hs.win end }
		hs.deps = {
			now = function() return c4.now_ms end,
			after = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
			log = log,
			persist_get = function(key) return hs.store[key] end,
			persist_set = function(key, value) hs.store[key] = value end,
			box_id = function() return hs.id end,
			send = function(fields, tag, cb, opts)
				hs.sent[#hs.sent + 1] = { fields = fields, tag = tag, cb = cb, opts = opts, at = c4.now_ms }
				return hs.send_result
			end,
			pending = function() return hs.pending_now end,
			takeover = function() return hs.takeover_now end,
			wiring = function() return hs.wiring_now end,
			room = function() return hs.room_now end,
			seat = hs.seat,
			soon = function(why) hs.soons[#hs.soons + 1] = { why = why, at = c4.now_ms } end,
			notify = function(what, x, y) hs.notes[#hs.notes + 1] = { what = what, a = x, b = y, at = c4.now_ms } end,
			name = function() return "Living Room Sync Box" end,
		}
		-- The queue's answer to the i-th write (the last one by default).
		function hs.ack(i, ok, why)
			local s = hs.sent[i or #hs.sent]
			s.cb(s.tag, ok ~= false, nil, ok == false and (why or "not landed") or nil)
		end
		function hs.says()
			local out = {}
			for _, n in ipairs(hs.notes) do
				if n.what == "say" then out[#out + 1] = n.a end
			end
			return out
		end
		function hs.attentions()
			local out = {}
			for _, n in ipairs(hs.notes) do
				if n.what == "say" and n.b then out[#out + 1] = n.b end
			end
			return out
		end
		function hs.soon_count(why)
			local n = 0
			for _, s in ipairs(hs.soons) do
				if s.why == why then n = n + 1 end
			end
			return n
		end
		return hs
	end

	local function new_awake(constants)
		h.deps.constants = constants
		a = awake.new(h.deps)
		return a
	end

	-- One good read, `dt` ms after the last thing that happened.
	local function read(over, dt)
		if dt then c4.advance(dt) end
		local m = model(over)
		a:observe(m)
		return m
	end

	local function fail(dt)
		if dt then c4.advance(dt) end
		a:failed()
	end

	-- The driver's first reads: the box awake, the contact's confirming read 10 s later.
	local function settled(over)
		read(over)
		read(over, 10000)
	end

	-- One outside sleep and its wake (4.4): the box awake `gap` ms on, asleep 1 s later, the
	-- confirming read OUTSIDE_SETTLE_MS after that, the wake answered, the box awake again.
	local function outside_cycle(gap)
		read(nil, gap or 60000)
		read(ASLEEP, 1000)
		local before = #h.sent
		read(ASLEEP, 10000)
		assert.equal(before + 1, #h.sent)
		h.ack()
		read(nil, 1000)
		return h.sent[#h.sent]
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4 = fake.install_c4()
		package.loaded["syncbox.awake"] = nil
		awake = require("syncbox.awake")
		h = new_harness()
		new_awake()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("the constants and awake.of (16.2, 4.1)", function()
		it("has the contract's constants", function()
			assert.same({ SILENCE_MS = 20000, CONTACT_GAP_MS = 10000, FIRMWARE_SETTLE_MS = 120000,
				OUTSIDE_SETTLE_MS = 10000, CEC_WINDOW_MS = 60000, BUDGET = 6, BUDGET_WINDOW_MS = 3600000,
				BACKOFF_MS = 600000, SINK_WATCH_MS = 30000, COALESCE_MS = 3600000 }, awake.C)
		end)

		it("reads awake, asleep and unknown as 4.1 says, state.lua's model.awake first", function()
			assert.is_true(awake.of({ power = "on", mode = "passthrough" }))
			assert.is_true(awake.of({ power = "on", mode = "video" }))
			assert.is_true(awake.of({ power = "on", mode = "music" }))
			assert.is_false(awake.of({ power = "powersave", mode = "powersave" }))
			assert.is_false(awake.of({ mode = "powersave" })) -- hdmiActive absent
			assert.is_nil(awake.of({ power = "on", mode = "powersave" })) -- the two disagree
			assert.is_nil(awake.of({ power = "powersave", mode = "passthrough" }))
			assert.is_nil(awake.of({ power = "on", mode = "unknown" }))
			assert.is_nil(awake.of({}))
			assert.is_nil(awake.of(nil))
			assert.is_false(awake.of({ awake = false, power = "on", mode = "passthrough" }))
			assert.is_true(awake.of({ awake = true }))
		end)

		it("needs a send", function()
			assert.has_error(function() awake.new({}) end)
		end)
	end)

	describe("the wake (4.3)", function()
		it("wakes a box in power save after Room Off with one { hdmiActive = true } PUT, alone, and nothing else",
			function()
				settled()
				h.room_now = "off"
				a:room_off()
				read(nil, 1000) -- Room Off's landing
				read(ASLEEP, 60000)
				assert.equal(0, #h.sent)
				read(ASLEEP, 10000)
				assert.equal(1, #h.sent)
				local s = h.sent[1]
				assert.same({ hdmiActive = true }, s.fields)
				assert.equal("keep_awake", s.tag.kind)
				assert.same({ alone = true }, s.opts)
				h.ack(1)
				read(nil, 1000)
				for _ = 1, 60 do read(nil, 60000) end
				assert.equal(1, #h.sent)
				assert.same({ "Woke the sync box from power save (it was turned off outside Control4)" }, h.says())
				assert.equal("awake", a:status().state)
			end)

		it("writes nothing on an unknown or contradictory state (AR3, AC15)", function()
			settled()
			for _ = 1, 30 do
				read({ mode = "powersave", power = "on" }, 30000)
				read({ mode = "unknown", power = "on" }, 30000)
				read({ mode = NIL, power = NIL }, 30000)
				read({ awake = NIL, mode = "passthrough", power = "powersave" }, 30000)
			end
			assert.equal(0, #h.sent)
			assert.equal("unknown", a:status().state)
		end)

		it("sends one wake at a time: none while one is out", function()
			settled()
			read(ASLEEP, 1000)
			read(ASLEEP, 10000)
			assert.equal(1, #h.sent)
			for _ = 1, 5 do read(ASLEEP, 2000) end
			assert.equal(1, #h.sent)
			assert.equal("waking", a:status().state)
			assert.equal("Waking the box from power save", a:status().text)
		end)

		it("gives way to a Control4 write set before it goes out: not counted, and nothing sent while it waits", function()
			settled()
			read(ASLEEP, 1000)
			read(ASLEEP, 10000)
			assert.equal(1, #h.sent)
			assert.equal(1, a:status().wakes_hour)
			h.pending_now = true -- tko.set cancelled it for a Control4 start that carries its own wake (5.2)
			h.ack(1, false, "cancelled")
			assert.equal(0, a:status().wakes_hour)
			read(ASLEEP, 1000)
			assert.equal(1, #h.sent)
			assert.equal("gated", a:status().state)
			h.pending_now = false
			read(nil, 1000) -- the Control4 write woke it
			read(nil, 60000)
			assert.equal(1, #h.sent)
			assert.same({}, h.says())
		end)

		it("counts a wake that did not land and tries again at the next read", function()
			settled()
			read(ASLEEP, 1000)
			read(ASLEEP, 10000)
			h.ack(1, false, "not landed")
			assert.equal(1, a:status().wakes_hour)
			assert.is_false(a:status().last.landed)
			read(ASLEEP, 30000)
			assert.equal(2, #h.sent)
			assert.equal(2, a:status().wakes_hour)
		end)

		it("does not count a wake the queue would not take, and logs it", function()
			settled()
			h.send_result = false
			read(ASLEEP, 1000)
			read(ASLEEP, 10000)
			assert.equal(1, #h.sent)
			assert.equal(0, a:status().wakes_hour)
			assert.truthy(table.concat(lines, "\n"):find("could not be queued", 1, true))
		end)

		it("forgets a wake whose answer never came after a minute", function()
			settled()
			read(ASLEEP, 1000)
			read(ASLEEP, 10000)
			read(ASLEEP, 61000)
			assert.equal(2, #h.sent)
		end)

		it("survives a dependency that raises", function()
			h.deps.notify = function() error("notify broke") end
			h.deps.soon = function() error("soon broke") end
			h.deps.room = function() error("room broke") end
			new_awake()
			settled()
			read(ASLEEP, 1000)
			c4.advance(10000)
			read(ASLEEP)
			assert.equal(1, #h.sent)
			assert.truthy(table.concat(lines, "\n"):find("notify broke", 1, true))
		end)
	end)

	describe("the classes (4.4): every class is woken", function()
		it("wakes an outside sleep after 10 s and two asleep reads, every time (AC3, AC4)", function()
			settled()
			for i = 1, 5 do
				read(nil, 120000)
				read(ASLEEP, 1000)
				local t0 = c4.now_ms
				read(ASLEEP, 5000) -- two reads, but not 10 s yet
				assert.equal(i - 1, #h.sent, "cycle " .. i)
				assert.equal("waking", a:status().state)
				assert.equal("settle", a:status().reason)
				c4.advance(5000)
				-- the confirming read keep-awake asked for, OUTSIDE_SETTLE_MS after the first
				assert.equal(t0 + 10000, h.soons[#h.soons].at)
				assert.equal("outside", h.soons[#h.soons].why)
				read(ASLEEP)
				assert.equal(i, #h.sent, "cycle " .. i)
				assert.equal("outside", h.sent[i].tag.class)
				h.ack(i)
				read(nil, 1000)
			end
			-- One Last Action line, then one for the hour (4.10).
			assert.same({ "Woke the sync box from power save (it was turned off outside Control4)" }, h.says())
			c4.advance(3600000)
			assert.equal("Woke the sync box from power save 5 times in the last hour (turned off outside Control4)",
				h.says()[2])
		end)

		it("waits for the second read: a confirming read that never comes is no wake", function()
			settled()
			read(ASLEEP, 1000)
			c4.advance(30000)
			assert.equal(0, #h.sent)
		end)

		it("wakes an idle sleep at once (AC1)", function()
			read({ idle = 20, syncing = true, mode = "video" })
			read({ idle = 20 }, 10000)
			for _ = 1, 19 do read({ idle = 20 }, 60000) end
			read({ asleep = true, idle = 20 }, 1000)
			assert.equal(1, #h.sent)
			assert.equal("idle", h.sent[1].tag.class)
			h.ack(1)
			assert.same({ "Woke the sync box from power save (its idle power save was on again; turned it off)" },
				h.says())
		end)

		it("takes a sleep well before the idle timer for an outside one", function()
			read({ idle = 20, syncing = true, mode = "video" })
			read({ idle = 20 }, 10000)
			read({ asleep = true, idle = 20 }, 120000)
			assert.equal(0, #h.sent)
			assert.equal("outside", a:status().class)
		end)

		it("wakes a cec_usb sleep at once on a second output, after Room Off (AC2)", function()
			settled({ cec = true })
			a:room_off()
			read({ cec = true }, 1000)
			read({ asleep = true, cec = true }, 30000)
			assert.equal(1, #h.sent)
			assert.equal("cec_usb", h.sent[1].tag.class)
			h.ack(1)
			assert.same({ "Woke the sync box from power save (its CEC power save was on again; turned it off)" },
				h.says())
		end)

		it("takes the output leaving linked for the cec_usb window too, and USB power save", function()
			settled({ usb = true, out = "linked" })
			read({ asleep = true, usb = true, out = "plugged" }, 60000)
			assert.equal(1, #h.sent)
			assert.equal("cec_usb", h.sent[1].tag.class)
			h.ack(1)
			assert.truthy(h.says()[1]:find("its USB power save was on again", 1, true))
		end)

		it("takes a cec_usb trigger with no Room Off or unlink near the sleep for outside", function()
			settled({ cec = true })
			a:room_off()
			read({ cec = true }, 1000)
			for _ = 1, 5 do read({ cec = true }, 60000) end -- the reads at rest, a minute apart
			read({ asleep = true, cec = true }, 60000)
			assert.equal(0, #h.sent)
			assert.equal("outside", a:status().class)
		end)

		it("counts a window that overlaps the sleep's span: a slower cadence only widens it (4.4)", function()
			settled({ cec = true })
			a:room_off()
			read({ cec = true }, 1000)
			-- No read for five minutes: the sleep may have come within 60 s of Room Off.
			read({ asleep = true, cec = true }, 300000)
			assert.equal(1, #h.sent)
			assert.equal("cec_usb", h.sent[1].tag.class)
		end)

		it("wakes a box asleep at driver start after the contact's two reads 10 s apart (AC27)", function()
			read(ASLEEP)
			assert.equal(0, #h.sent)
			assert.equal("contact", a:status().class)
			c4.advance(10000)
			assert.equal(1, h.soon_count("contact"))
			read(ASLEEP)
			assert.equal(1, #h.sent)
			assert.equal("contact", h.sent[1].tag.class)
			h.ack(1)
			assert.same({ "Woke the sync box from power save (it slept while the controller restarted)" }, h.says())
		end)
	end)

	describe("contact (4.7)", function()
		it("asks for the confirming read 10 s after the first read, the box awake or asleep", function()
			for _, over in ipairs({ {}, ASLEEP }) do
				h = new_harness()
				new_awake()
				local t0 = c4.now_ms
				read(over)
				assert.equal(0, #h.soons)
				c4.advance(9999)
				assert.equal(0, #h.soons)
				c4.advance(1)
				assert.same({ why = "contact", at = t0 + 10000 }, h.soons[1])
			end
		end)

		it("after 25 s of failed reads waits for two asleep reads 10 s apart (AC9)", function()
			settled()
			read(nil, 60000)
			fail(5000)
			fail(10000)
			fail(10000)
			read(ASLEEP, 5000) -- 25 s from the first failed read
			assert.equal("contact", a:status().class)
			assert.equal(0, #h.sent)
			read(ASLEEP, 5000)
			assert.equal(0, #h.sent)
			c4.advance(5000)
			assert.equal(2, h.soon_count("contact")) -- the driver's start, and this contact
			read(ASLEEP)
			assert.equal(1, #h.sent)
			h.ack(1)
			assert.same({ "Woke the sync box from power save (it answered again after a restart)" }, h.says())
		end)

		it("takes no 60 s gap between two good reads for a silence, nor one failed read", function()
			settled()
			read(ASLEEP, 60000)
			assert.equal("outside", a:status().class)
			read(nil, 1000)
			fail(30000)
			read(ASLEEP, 30000) -- one failed read spanning 30 s: AF11's ordinary loss
			assert.equal("outside", a:status().class)
			-- two failed reads spanning less than 20 s
			read(nil, 1000)
			fail(5000)
			fail(5000)
			read(ASLEEP, 1000)
			assert.equal("outside", a:status().class)
		end)

		it("leaves a box that wakes during the contact settle alone", function()
			read(ASLEEP)
			read(nil, 5000)
			read(nil, 5000)
			assert.equal(0, #h.sent)
			assert.equal("awake", a:status().state)
		end)

		it("waits 120 s after a build change (AC11)", function()
			read(ASLEEP)
			read({ asleep = true, build = 7001 }, 10000)
			assert.equal(0, #h.sent)
			local s = a:status()
			assert.equal("gated", s.state)
			assert.equal("firmware", s.reason)
			assert.equal("Power save (firmware update)", s.text)
			assert.equal(120000, s.next_ms)
			for _ = 1, 3 do read({ asleep = true, build = 7001 }, 30000) end
			read({ asleep = true, build = 7001 }, 29999)
			assert.equal(0, #h.sent)
			read({ asleep = true, build = 7001 }, 1)
			assert.equal(1, #h.sent)
		end)

		it("waits 120 s after a firmware change across a silence (an update with a reboot)", function()
			settled()
			fail(1000)
			fail(30000)
			read({ asleep = true, firmware = "3.7.0" }, 30000)
			read({ asleep = true, firmware = "3.7.0" }, 10000)
			assert.equal(0, #h.sent)
			read({ asleep = true, firmware = "3.7.0" }, 110000)
			assert.equal(1, #h.sent)
		end)
	end)

	describe("the gates (4.5)", function()
		it("holds the wake while overheating, and sends it at the first read after (AC12)", function()
			settled()
			read({ asleep = true, overheating = true }, 1000)
			read({ asleep = true, overheating = true }, 10000)
			assert.equal(0, #h.sent)
			assert.equal("Power save (overheating)", a:status().text)
			read({ asleep = true, overheating = true }, 600000)
			assert.equal(0, #h.sent)
			read(ASLEEP, 30000)
			assert.equal(1, #h.sent)
		end)

		it("holds the wake while undervolt", function()
			settled()
			read({ asleep = true, undervolt = true }, 1000)
			read({ asleep = true, undervolt = true }, 10000)
			assert.equal(0, #h.sent)
			assert.equal("undervolt", a:status().reason)
			read(ASLEEP, 30000)
			assert.equal(1, #h.sent)
		end)

		it("holds the wake while the box runs a firmware action, and wakes at its idle value (AC11)", function()
			settled()
			read({ asleep = true, action = "doFirmwareUpdate" }, 1000)
			read({ asleep = true, action = "doFirmwareUpdate" }, 10000)
			read({ asleep = true, action = "checkForFirmwareUpdates" }, 30000)
			assert.equal(0, #h.sent)
			assert.equal("firmware", a:status().reason)
			read({ asleep = true, action = "none" }, 30000)
			assert.equal(1, #h.sent)
		end)

		-- 4.5 gate 5, amended 2026-12-04: only the known firmware actions hold for as long as they read.
		it("holds the wake for as long as a known firmware action reads, past FIRMWARE_SETTLE_MS", function()
			settled()
			read({ asleep = true, action = "doFirmwareUpdate" }, 1000)
			for _ = 1, 10 do
				read({ asleep = true, action = "doFirmwareUpdate" }, 60000)
			end
			assert.equal(0, #h.sent)
			assert.equal("firmware", a:status().reason)
			assert.is_nil(a:status().attention)
		end)

		it("holds the wake FIRMWARE_SETTLE_MS on a device action it does not know, then wakes, said once on Attention",
			function()
				local odd = { action = "somethingNew" }
				local asleep = { asleep = true, action = "somethingNew" }
				settled(odd)                -- the value's first read: 0 s
				read(asleep, 1000)          -- 11 s
				read(asleep, 10000)         -- 21 s
				assert.equal(0, #h.sent)
				local st = a:status()
				assert.equal("gated", st.state)
				assert.equal("firmware", st.reason)
				assert.equal(99000, st.next_ms)
				read(asleep, 98000)         -- 119 s
				assert.equal(0, #h.sent)
				read(asleep, 1000)          -- 120 s: the same value for FIRMWARE_SETTLE_MS
				assert.equal(1, #h.sent)
				assert.same({ hdmiActive = true }, h.sent[1].fields)
				local att = h.attentions()
				assert.equal(1, #att)
				assert.truthy(att[1]:find("\"somethingNew\"", 1, true), att[1])
				assert.truthy(att[1]:find("Living Room Sync Box", 1, true), att[1])
				assert.equal(att[1], a:status().attention)
				local logged
				for _, line in ipairs(lines) do
					if line:find("[DEBUG]", 1, true) and line:find("somethingNew", 1, true) then logged = line end
				end
				assert.truthy(logged, "a debug line names the value")
				-- The same value later holds nothing and is not said again.
				h.ack()
				read(odd, 1000)
				read(asleep, 60000)
				read(asleep, 10000)
				assert.equal(2, #h.sent)
				assert.equal(1, #h.attentions(), "said once")
				-- The idle value ends the note.
				read({ action = "none" }, 1000)
				assert.is_nil(a:status().attention)
			end)

		it("restarts the clock on a new value, a value that is not text (\"unknown\") included", function()
			settled({ action = "valueA" })
			read({ asleep = true, action = "valueA" }, 1000)
			read({ asleep = true, action = "valueA" }, 10000)       -- 21 s
			read({ asleep = true, action = "unknown" }, 79000)      -- 100 s: another value
			read({ asleep = true, action = "unknown" }, 30000)      -- 130 s
			assert.equal(0, #h.sent, "valueA's settle does not carry over")
			read({ asleep = true, action = "unknown" }, 89000)      -- 219 s
			assert.equal(0, #h.sent)
			read({ asleep = true, action = "unknown" }, 1000)       -- 220 s
			assert.equal(1, #h.sent)
			assert.truthy(h.attentions()[1]:find("\"unknown\"", 1, true))
		end)

		it("holds the wake while a Control4 write waits or a take-over runs (AC54)", function()
			settled()
			h.pending_now = true
			read(ASLEEP, 1000)
			read(ASLEEP, 10000)
			assert.equal(0, #h.sent)
			assert.equal("pending", a:status().reason)
			h.pending_now, h.takeover_now = false, true
			read(ASLEEP, 2000)
			assert.equal(0, #h.sent)
			assert.equal("takeover", a:status().reason)
			h.takeover_now = false
			read(ASLEEP, 2000)
			assert.equal(1, #h.sent)
		end)

		it("writes nothing while not paired, nor for another box (AC13, AC16)", function()
			h.id = nil
			settled()
			read(ASLEEP, 1000)
			read(ASLEEP, 10000)
			assert.equal(0, #h.sent)
			h.id = ID
			read({ asleep = true, id = OTHER_ID }, 10000)
			assert.equal(0, #h.sent)
			assert.equal("identity", a:status().reason)
		end)
	end)

	describe("the back-off (4.6)", function()
		-- Six outside sleeps and wakes within an hour.
		local function six()
			settled()
			for _ = 1, 6 do outside_cycle(120000) end
		end

		it("starts at the seventh wake in an hour: one wake per 10 minutes, never a stop; Attention names the class",
			function()
				six()
				assert.equal(6, #h.sent)
				local sixth = h.sent[6].at
				read(ASLEEP, 60000)
				read(ASLEEP, 10000)
				assert.equal(6, #h.sent)
				local s = a:status()
				assert.equal("backed_off", s.state)
				local text = "Living Room Sync Box keeps going to power save (6 times in the last hour; turned off"
					.. " outside Control4): the driver wakes it every 10 minutes"
				assert.equal(text, s.attention)
				assert.same({ text }, h.attentions())
				assert.truthy(s.text:find("^Power save %(it keeps going to sleep%); next wake in %d+ min$"))
				-- The box stays asleep: the reads every 60 s find the clock running until 10 minutes
				-- after the sixth wake.
				while c4.now_ms < sixth + 600000 - 60000 do read(ASLEEP, 60000) end
				assert.equal(6, #h.sent)
				while #h.sent == 6 do read(ASLEEP, 60000) end
				assert.is_true(h.sent[7].at >= sixth + 600000)
				assert.is_true(h.sent[7].at < sixth + 660000)
				-- Never a stop: failed wakes, the box still asleep, one per 10 minutes for two hours.
				for _ = 1, 120 do
					if #h.sent > 0 and h.sent[#h.sent].cb and not h.sent[#h.sent].answered then
						h.sent[#h.sent].answered = true
						h.ack(#h.sent, false, "not landed")
					end
					read(ASLEEP, 60000)
				end
				local n = #h.sent - 7
				assert.is_true(n >= 11 and n <= 12, "wakes in two hours of the back-off: " .. n)
				for i = 8, #h.sent do
					assert.is_true(h.sent[i].at - h.sent[i - 1].at >= 600000)
				end
				assert.same({ text }, h.attentions()) -- said once
			end)

		it("wakes at once through the back-off for a Control4 start and resets it (AC34)", function()
			six()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			assert.equal("backed_off", a:status().state)
			a:started("watch")
			assert.equal(7, #h.sent)
			assert.equal("watch", h.sent[7].tag.origin)
			local s = a:status()
			assert.is_nil(s.attention)
			assert.equal(1, s.wakes_hour)
		end)

		it("leaves the wake to a Control4 write already queued at a start (5.2)", function()
			six()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			h.pending_now = true
			a:started("watch")
			assert.equal(6, #h.sent)
			assert.equal(0, a:status().wakes_hour)
		end)

		it("ends once an hour holds fewer than six wakes", function()
			six()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			assert.is_truthy(a:status().attention)
			read(nil, 1000) -- woken by something else
			for _ = 1, 60 do read(nil, 60000) end
			local s = a:status()
			assert.is_nil(s.attention)
			assert.equal(0, s.wakes_hour)
			outside_cycle(60000)
			assert.equal(7, #h.sent)
		end)

		it("counts per box: a new box starts afresh (AC47)", function()
			six()
			h.id = OTHER_ID
			read({ id = OTHER_ID }, 60000)
			assert.equal(0, a:status().wakes_hour)
		end)
	end)

	describe("the holds of R5 in the display wirings", function()
		before_each(function()
			h.wiring_now = "in_line"
		end)

		it("latches the sink watch when a wake seems to turn the TV on, persists it, and holds the next wakes",
			function()
				settled({ out = "plugged" })
				read(ASLEEP, 60000)
				read(ASLEEP, 10000)
				assert.equal(1, #h.sent)
				h.ack(1)
				read({ out = "plugged" }, 1000)
				read({ out = "linked" }, 5000) -- the TV came up within 30 s of the wake
				local text = "Waking the sync box seems to turn on the TV or receiver; the driver no longer wakes it"
					.. " while the room is off"
				assert.same({ text }, h.attentions())
				assert.same({ v = 1, box_id = ID, sink = true }, h.store[awake.KEY])
				local s = a:status()
				assert.equal("Wake the box while the room is off again", s.offer)
				assert.equal(text, s.attention)
				-- The next sleep with the room off is held, for an hour and more.
				read(ASLEEP, 60000)
				for _ = 1, 70 do read(ASLEEP, 60000) end
				assert.equal(1, #h.sent)
				s = a:status()
				assert.equal("held", s.state)
				assert.equal("sink_watch", s.reason)
				assert.equal("Power save (waking it could turn the TV on); wakes at the next start", s.text)
				-- While Control4 watches through the box the hold does not apply.
				h.room_now = "on"
				read(ASLEEP, 60000)
				assert.equal(2, #h.sent)
			end)

		it("keeps the latch across a restart, for the same box only (AC29)", function()
			h.store[awake.KEY] = { v = 1, box_id = ID, sink = true }
			new_awake()
			settled()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			assert.equal(0, #h.sent)
			assert.equal("sink_watch", a:status().reason)
			h.store[awake.KEY] = { v = 1, box_id = OTHER_ID, sink = true }
			new_awake()
			settled()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			assert.equal(1, #h.sent)
		end)

		it("does not latch when the output read linked before the sleep (SB72, AF8)", function()
			settled({ out = "linked" })
			read({ asleep = true, out = "plugged" }, 60000)
			read({ asleep = true, out = "plugged" }, 10000)
			assert.equal(1, #h.sent)
			h.ack(1)
			read({ out = "linked" }, 1000)
			assert.same({}, h.attentions())
			assert.is_nil(a:status().offer)
		end)

		it("does not latch for a link more than 30 s after the wake, or with Control4 watching", function()
			settled()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			h.ack(1)
			read(nil, 20000)
			read({ out = "linked" }, 11000)
			assert.same({}, h.attentions())
			read(nil, 60000)
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			h.ack(2)
			h.room_now = "on"
			read({ out = "linked" }, 5000)
			assert.same({}, h.attentions())
		end)

		it("clears the latch at the Sync Box Settings choice (a:reset('sink_latch'))", function()
			h.store[awake.KEY] = { v = 1, box_id = ID, sink = true }
			new_awake()
			settled()
			read(ASLEEP, 60000)
			assert.equal("Wake the box while the room is off again", a:status().offer)
			a:reset("sink_latch")
			assert.same({ v = 1, box_id = ID, sink = false }, h.store[awake.KEY])
			assert.is_nil(a:status().offer)
			read(ASLEEP, 10000)
			assert.equal(1, #h.sent)
		end)

		it("holds a sleep while the room watches a source that skips the box, until Room Off (AC33)", function()
			h.room_now = "bypass"
			settled()
			read(ASLEEP, 60000)
			for _ = 1, 30 do read(ASLEEP, 60000) end
			assert.equal(0, #h.sent)
			local s = a:status()
			assert.equal("bypass", s.reason)
			assert.equal("Power save (the room watches a source that skips the box); wakes at Room Off or a start"
				.. " through the box", s.text)
			h.room_now = "off"
			a:room_off()
			read(ASLEEP, 1000)
			assert.equal(1, #h.sent)
		end)

		it("wakes a box under the bypass hold at a start through the box", function()
			h.room_now = "bypass"
			settled()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			assert.equal(0, #h.sent)
			a:started("watch")
			assert.equal(1, #h.sent)
		end)

		it("holds a cec_usb sleep until the next start-type intent (AC2, R5)", function()
			settled({ cec = true })
			a:room_off()
			read({ cec = true }, 1000)
			read({ asleep = true, cec = true }, 20000)
			for _ = 1, 30 do read({ asleep = true, cec = true }, 60000) end
			assert.equal(0, #h.sent)
			local s = a:status()
			assert.equal("held", s.state)
			assert.equal("cec_usb", s.reason)
			a:started("get_ready")
			assert.equal(1, #h.sent)
			assert.equal("get_ready", h.sent[1].tag.origin)
		end)

		it("holds none of them on a second output", function()
			h.wiring_now = "second_output"
			h.store[awake.KEY] = { v = 1, box_id = ID, sink = true }
			h.room_now = "bypass"
			new_awake()
			settled({ cec = true })
			a:room_off()
			read({ cec = true }, 1000)
			read({ asleep = true, cec = true }, 20000)
			assert.equal(1, #h.sent)
			h.ack(1)
			read({ cec = true }, 1000)
			read(ASLEEP, 120000)
			read(ASLEEP, 10000)
			assert.equal(2, #h.sent)
		end)

		it("never watches the sink on a second output", function()
			h.wiring_now = "second_output"
			settled()
			read(ASLEEP, 60000)
			read(ASLEEP, 10000)
			h.ack(1)
			read({ out = "linked" }, 5000)
			assert.same({}, h.attentions())
		end)

		it("forgets the latch at a wiring change (AC20)", function()
			h.store[awake.KEY] = { v = 1, box_id = ID, sink = true }
			new_awake()
			settled()
			a:reset("wiring")
			assert.same({ v = 1, box_id = ID, sink = false }, h.store[awake.KEY])
			assert.is_nil(a:status().offer)
		end)
	end)

	describe("inside and after a cure window (4.3, 4.4, 7.6)", function()
		local function open(ms)
			h.win = { kind = "cure", input = 1, until_ms = c4.now_ms + (ms or 20000) }
		end

		it("writes nothing inside the window and counts no class", function()
			settled({ out = "linked", syncing = true, mode = "video" })
			open()
			read({ out = "linked", syncing = true, mode = "video" }, 1000) -- the sleep write went
			for _ = 1, 4 do read(ASLEEP, 1000) end
			assert.equal(0, #h.sent)
			local s = a:status()
			assert.equal("waking", s.state)
			assert.equal("cure", s.reason)
			assert.is_nil(s.text) -- the seat module's words lead (6.4)
			read(nil, 3000) -- the cure's wake
			read({ syncing = true, mode = "video", out = "linked" }, 2000)
			h.win = nil
			read({ syncing = true, mode = "video", out = "linked" }, 1000)
			assert.equal(0, #h.sent)
			assert.equal(0, a:status().wakes_hour)
			assert.same({}, h.says())
		end)

		it("wakes a box still asleep at the first read after the window at once, class cure, outside the budget (AC101)",
			function()
				settled()
				for _ = 1, 6 do outside_cycle(120000) end
				read({ out = "linked", syncing = true, mode = "video" }, 60000)
				open()
				read({ out = "linked", syncing = true, mode = "video" }, 1000)
				read(ASLEEP, 1000)
				read(ASLEEP, 5000)
				assert.equal(6, #h.sent)
				h.win = nil -- the window closed with the box asleep (its wake lost)
				read(ASLEEP, 1000)
				assert.equal(7, #h.sent)
				assert.equal("cure", h.sent[7].tag.class)
				assert.equal(6, a:status().wakes_hour)
				h.ack(7)
				assert.equal("Woke the sync box from power save (it stayed asleep after the picture repair)",
					h.says()[#h.says()])
			end)

		it("asks for a read at the window's latest end, once", function()
			settled({ out = "linked" })
			open(20000)
			local until_ms = h.win.until_ms
			read({ out = "linked" }, 500)
			read(ASLEEP, 1000)
			read(ASLEEP, 1000)
			c4.advance(until_ms - c4.now_ms + 1)
			assert.equal(1, h.soon_count("cure"))
			assert.equal(until_ms + 1, h.soons[#h.soons].at)
		end)

		it("asks for no read at the window's end when the box woke", function()
			settled({ out = "linked" })
			open(20000)
			read(ASLEEP, 1000)
			read(nil, 4000)
			c4.advance(30000)
			assert.equal(0, h.soon_count("cure"))
		end)

		it("takes a window seen only at the last awake read for the cure's (it closed between two reads)", function()
			settled({ out = "linked" })
			open()
			read({ out = "linked" }, 1000)
			h.win = nil
			read(ASLEEP, 3000)
			assert.equal(1, #h.sent)
			assert.equal("cure", h.sent[1].tag.class)
		end)

		it("wakes after the window through gate 5: a firmware action waits for its end (AC114)", function()
			settled({ out = "linked" })
			open()
			read({ asleep = true, action = "doSoftwareRestart" }, 1000)
			h.win = nil
			read({ asleep = true, action = "doSoftwareRestart" }, 1000)
			assert.equal(0, #h.sent)
			assert.equal("firmware", a:status().reason)
			read(ASLEEP, 5000)
			assert.equal(1, #h.sent)
		end)

		it("in the display wirings holds it after a Room Off inside the window, until the next start (AC100)", function()
			h.wiring_now = "in_line"
			settled({ out = "linked" })
			open()
			read(ASLEEP, 1000)
			a:room_off()
			h.room_now = "off"
			h.win = nil
			read(ASLEEP, 1000)
			for _ = 1, 10 do read(ASLEEP, 60000) end
			assert.equal(0, #h.sent)
			local s = a:status()
			assert.equal("held", s.state)
			assert.equal("cure_room_off", s.reason)
			assert.equal("Power save (waking it could turn the TV on); wakes at the next start", s.text)
			a:started("watch")
			assert.equal(1, #h.sent)
		end)

		it("in the display wirings holds it under the bypass hold", function()
			h.wiring_now = "behind_receiver"
			h.room_now = "bypass"
			settled({ out = "linked" })
			open()
			read(ASLEEP, 1000)
			h.win = nil
			read(ASLEEP, 1000)
			assert.equal(0, #h.sent)
			assert.equal("bypass", a:status().reason)
		end)

		it("holds none of it on a second output: the wake goes at once after a Room Off in the window", function()
			settled({ out = "linked" })
			open()
			read(ASLEEP, 1000)
			a:room_off()
			h.win = nil
			read(ASLEEP, 1000)
			assert.equal(1, #h.sent)
		end)

		it("wakes after a restart inside the window by the start rules: two reads 10 s apart (AC108)", function()
			read(ASLEEP) -- the window was memory only
			assert.equal(0, #h.sent)
			read(ASLEEP, 10000)
			assert.equal(1, #h.sent)
			assert.equal("contact", h.sent[1].tag.class)
		end)
	end)

	describe("switched power (4.6, AC10)", function()
		local function room_cycle()
			a:room_off()
			read(nil, 1000) -- Room Off's landing
			fail(5000)
			fail(60000)
			fail(60000)
			a:started("watch")
			read(nil, 30000)
		end

		it("raises one Attention when the reads fail from Room Off's landing until Room On, twice", function()
			settled()
			room_cycle()
			assert.same({}, h.attentions())
			room_cycle()
			local text = "Living Room Sync Box loses power with the room: give it constant power"
			assert.same({ text }, h.attentions())
			assert.equal(text, a:status().attention)
			room_cycle()
			assert.same({ text }, h.attentions())
			assert.equal(0, #h.sent)
		end)

		it("takes a box that answers with the room off for one that keeps its power", function()
			settled()
			a:room_off()
			read(nil, 1000)
			fail(5000)
			read(nil, 60000) -- an ordinary loss (AF11)
			a:started("watch")
			read(nil, 30000)
			a:room_off()
			read(nil, 1000)
			fail(5000)
			fail(60000)
			a:started("watch")
			read(nil, 30000)
			assert.same({}, h.attentions())
		end)
	end)

	-- With the real poller (4.8, AC56): keep-awake rides the reads; at rest the box is read
	-- every 60 s, and the only reads keep-awake adds are its confirming ones.
	describe("on the real poller (4.8, AC56)", function()
		local poller, p, client, state_now

		local function raw()
			local asleep = state_now == "asleep"
			return {
				device = { name = "Living Room Box", deviceType = "HSB2", uniqueId = ID, apiLevel = 14,
					firmwareVersion = "3.6.0", buildNumber = 7000 },
				execution = { mode = asleep and "powersave" or "passthrough", syncActive = false,
					hdmiActive = not asleep, hdmiSource = "input1" },
				hdmi = { input1 = { name = "Receiver", type = "avreceiver", status = "plugged" },
					output = { status = "plugged" } },
				behavior = { inactivePowersave = 0, cecPowersave = 0, usbPowersave = 0, hpdInputSwitch = 0,
					arcBypassMode = 0, soloMode = 1 },
			}
		end

		before_each(function()
			package.loaded["syncbox.poller"] = nil
			package.loaded["syncbox.state"] = nil
			poller = require("syncbox.poller")
			state_now = "awake"
			client = { calls = 0 }
			function client.get(_, _, cb)
				client.calls = client.calls + 1
				cb(true, 200, raw())
			end
			p = poller.new({ client = client, log = log, now = function() return c4.now_ms end,
				timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
				on_state = function(m) a:observe(m) end, on_failed = function() a:failed() end })
			h.deps.soon = function(why) p:soon(why) end
			-- The wake through a stand-in queue: it lands, and the queue asks for its read.
			h.deps.send = function(fields, tag, cb, opts)
				h.sent[#h.sent + 1] = { fields = fields, tag = tag, opts = opts, at = c4.now_ms }
				state_now = "awake"
				p:soon("command")
				cb(tag, true)
				return true
			end
			new_awake()
			p:set_idle(true)
		end)

		it("reads an awake box at rest every 60 s, plus the contact's one confirming read", function()
			p:start()
			c4.advance(3600000)
			-- The start at 0 s, the confirming read at 10 s, then 70 s to 3550 s, 60 s apart.
			assert.equal(61, client.calls)
			assert.equal(0, #h.sent)
		end)

		it("wakes an outside sleep with one confirming read 10 s after the first, then rests again", function()
			p:start()
			c4.advance(600000) -- the last read at 550 s, the next at 610 s
			local before = client.calls
			state_now = "asleep" -- the Hue app turns it off at 600 s
			c4.advance(10000) -- 610 s: the read at rest shows it
			assert.equal(before + 1, client.calls)
			assert.equal(0, #h.sent)
			c4.advance(10000) -- 620 s: keep-awake's confirming read, and the wake
			assert.equal(before + 2, client.calls)
			assert.equal(1, #h.sent)
			c4.advance(1000) -- 621 s: the wake's read
			assert.equal(before + 3, client.calls)
			c4.advance(30000) -- 626 s to 651 s: 5 s apart for 30 s after the write
			assert.equal(before + 9, client.calls)
			c4.advance(600000) -- 711 s to 1251 s: 60 s at rest again
			assert.equal(before + 19, client.calls)
			assert.same({ "Woke the sync box from power save (it was turned off outside Control4)" }, h.says())
		end)
	end)

	describe("reset and the persisted record", function()
		it("makes the next read a contact again, and keeps the latch, for a refused registration", function()
			h.store[awake.KEY] = { v = 1, box_id = ID, sink = true }
			new_awake()
			settled()
			a:reset("refused")
			read(ASLEEP, 60000)
			assert.equal("contact", a:status().class)
			assert.equal("Wake the box while the room is off again", a:status().offer)
		end)

		it("forgets everything, the record included, at Forget Pairing", function()
			h.store[awake.KEY] = { v = 1, box_id = ID, sink = true }
			new_awake()
			settled()
			a:reset("forget")
			assert.is_false(h.store[awake.KEY].sink)
			assert.is_nil(a:status().offer)
		end)

		it("tells the driver when Status changes", function()
			settled()
			local before = 0
			for _, n in ipairs(h.notes) do
				if n.what == "status" then before = before + 1 end
			end
			read(ASLEEP, 60000)
			local after = 0
			for _, n in ipairs(h.notes) do
				if n.what == "status" then after = after + 1 end
			end
			assert.is_true(after > before)
		end)

		it("gives Diagnostics a few lines", function()
			settled()
			outside_cycle()
			local lines_out = a:describe()
			assert.truthy(lines_out[1]:find("1 wake", 1, true))
			assert.truthy(lines_out[2]:find("landed", 1, true))
		end)
	end)
end)
