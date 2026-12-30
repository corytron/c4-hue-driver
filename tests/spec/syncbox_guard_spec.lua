-- syncbox/guard.lua (#586, docs/syncbox-resync-design.md): the Resume Guard. Every transition of
-- 3.3, the evidence ladder of 3.2, the gates of 3.5, the resume write of 3.6, the release reasons of
-- 3.7, adoption (3.8), the view, the counters and the notifications of 6.2, and the cases K1 to K8,
-- K10 to K14, K17 to K19, K22, K23, K30, K33 to K35, K37 to K39, K43 to K45 and K47 of section 12
-- (agent A's). The guard runs on the fake clock of tests/helpers/fake_c4.lua (c4.advance fires its
-- timers), with stand-ins for the wiring, the queue and the driver; the reads are models as
-- syncbox/state.lua builds them (with B's additions: output, specs, the two support flags).
-- #603 (docs/syncbox-levels-design.md 3.8): the levels write is one of the driver's own kinds.
-- Placeholders only: box 10.0.2.150, id 0A1B2C3D4E5F.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local NIL = {} -- a model field the box does not report

local SDR = { text = "3840 x 2160 @ 60 - SDR", w = 3840, h = 2160, hz = 60, range = "SDR" }
local DV = { text = "3840 x 2160 @ 24 - Dolby Vision", w = 3840, h = 2160, hz = 24, range = "Dolby Vision" }
local NO_SIGNAL = { text = "", none = true }

-- A read: a box syncing video on HDMI 1 with a linked input and output, SDR 4K 60 Hz and a
-- connected bridge. Shortcuts: link (input 1's status), out (the output's), bs (bridge.state);
-- NIL removes a field.
local function model(over)
	over = over or {}
	local m = {
		power = "on", mode = "video", syncing = true, input = 1, last_sync_mode = "video",
		inputs = { { n = 1, name = "Apple TV", type = "appletv", status = over.link or "linked" },
			{ n = 2, name = "Console", type = "game", status = "linked" } },
		output = { status = over.out or "linked" },
		specs = SDR, video_supported = true, audio_supported = true,
		bridge = { id = "001788fffe123abc", state = over.bs or "streaming" }, area_name = "TV area",
	}
	for k, v in pairs(over) do
		if k ~= "link" and k ~= "out" and k ~= "bs" then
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
	if over.bs == NIL then
		m.bridge = nil
	end
	return m
end

describe("syncbox/guard.lua (#586)", function()
	local guard, c4, h, g, lines

	-- The stand-ins the driver gives the guard (6.2) and a record of what it did with them.
	local function new_harness()
		local hs = {
			sent = {}, notes = {}, hurries = {}, kind = "sync", key = "input1", pol = "evidence", wiring_now = "in_line",
			tgt = {}, takeover_now = false, send_result = true, last = nil,
		}
		hs.deps = {
			now = function() return c4.now_ms end,
			after = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
			log = log,
			policy = function() return hs.pol end,
			wiring = function() return hs.wiring_now end,
			wanted = function()
				if hs.wanted_error then error("wanted broke") end
				return hs.kind, hs.key
			end,
			send = function(fields, tag, cb)
				if hs.send_error then error("send broke") end
				hs.sent[#hs.sent + 1] = { fields = fields, tag = tag, cb = cb, at = c4.now_ms }
				return hs.send_result, hs.send_why
			end,
			cancel = function() hs.cancels = (hs.cancels or 0) + 1 end,
			target = function() return hs.tgt end,
			takeover = function() return hs.takeover_now end,
			hurry = function(ms, through) hs.hurries[#hs.hurries + 1] = { ms = ms, through = through } end,
			notify = function(what, a, b, c)
				if hs.notify_error then error("notify broke") end
				hs.notes[#hs.notes + 1] = { what = what, a = a, b = b, c = c, at = c4.now_ms }
			end,
			-- #602 7.6: the seat module's window, as the spec sets it.
			seat_window = function()
				if hs.window_error then error("seat_window broke") end
				return hs.window
			end,
		}
		-- The queue's answer to a guard write: ok, or why it did not land.
		function hs.ack(i, ok, why, detail, m)
			local s = hs.sent[i]
			s.cb(s.tag, ok, m or hs.last, why, detail)
		end
		-- "what:a" of every notification, in order, for assert.same.
		function hs.names()
			local out = {}
			for _, n in ipairs(hs.notes) do out[#out + 1] = n.what .. (n.a ~= nil and (":" .. tostring(n.a)) or "") end
			return out
		end
		function hs.count(what, a)
			local n = 0
			for _, note in ipairs(hs.notes) do
				if note.what == what and (a == nil or note.a == a) then n = n + 1 end
			end
			return n
		end
		function hs.says()
			local out = {}
			for _, note in ipairs(hs.notes) do
				if note.what == "say" then out[#out + 1] = note.a end
			end
			return out
		end
		function hs.last_say()
			local s = hs.says()
			return s[#s]
		end
		function hs.index(what, a)
			for i, n in ipairs(hs.notes) do
				if n.what == what and (a == nil or n.a == a) then return i end
			end
		end
		return hs
	end

	local function new_guard(constants)
		h.deps.constants = constants
		g = guard.new(h.deps)
		return g
	end

	-- One good read, `dt` ms after the last thing that happened.
	local function read(over, dt)
		if dt then c4.advance(dt) end
		local m = model(over)
		h.last = m
		g:observe(m)
		return m
	end

	-- Control4 starts video sync on HDMI 1 and the box shows it: ARMED.
	local function arm(tag)
		local fields = { mode = "video", syncActive = true }
		tag = tag or { kind = "sync", input = 1 }
		g:written(fields, tag)
		g:landed(fields, tag, true)
		read({})
		return fields, tag
	end

	-- ARMED, then a stop with evidence of an HDMI change (a new picture format) 4 s later.
	local function resync_stop(over)
		read({}, 2000)
		local m = {}
		for k, v in pairs(over or { specs = DV }) do m[k] = v end
		m.syncing = false
		return read(m, 2000)
	end

	-- Reads 1 s apart, `n` of them, with `over` on each, until the guard has sent n_sent writes.
	local function read_until_sent(over, n_sent, limit)
		for _ = 1, limit or 12 do
			if #h.sent >= n_sent then return end
			read(over, 1000)
		end
	end

	local function stopped(over)
		local m = { syncing = false }
		for k, v in pairs(over or {}) do m[k] = v end
		return m
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4 = fake.install_c4()
		package.loaded["syncbox.guard"] = nil
		guard = require("syncbox.guard")
		h = new_harness()
		new_guard()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	-- 6.2: the constants, the shape ------------------------------------------------------------------

	describe("the constants and the shape (3.4, 6.2)", function()
		it("keeps the constants of 3.4 in one table, overridable through guard.new", function()
			local c = guard.CONSTANTS
			assert.equals(2000, c.READ_ARMED_MS)
			assert.equals(1000, c.READ_HOLD_MS)
			assert.equals(20000, c.HOLD_MS)
			assert.equals(3000, c.STABLE_MS)
			assert.equals(6000, c.STABLE_STORM_MS)
			assert.equals(3000, c.CONFIRM_MS)
			assert.equals(600000, c.WAIT_MS)
			assert.equals(1800000, c.GIVE_UP_MS)
			assert.equals(12000, c.BUSY_RELEASE_MS)
			assert.equals(60000, c.UNKNOWN_MS)
			assert.same({ 0, 5000, 15000, 30000 }, c.TRY_DELAYS_MS)
			assert.equals(10000, c.TRANSIENT_16_MS)
			assert.equals(60000, c.PROBATION_MS)
			assert.equals(3, c.STORM_STOPS)
			assert.equals(60000, c.STORM_WINDOW_MS)
			assert.equals(6, c.BUDGET_TRIES)
			assert.equals(600000, c.BUDGET_WINDOW_MS)
			assert.equals(1000, c.HURRY_MIN_MS)
			-- #602 (section 9, 7.6, 16.2): the seat module's values, passed by the driver at build.
			assert.equals(20000, c.LINK_GRACE_MS)
			assert.equals(15000, c.CURE_WAIT_MS)
			assert.equals(20000, c.CURE_WINDOW_MS)
			-- #602 section 9, amended 2026-12-04: the cap of the confirmed resumes that did not hold.
			assert.equals(6, c.FLAP_RESUMES)
			assert.equals(600000, c.FLAP_COUNT_MS)
			assert.equals(30000, c.FLAP_WINDOW_MS)
		end)

		it("takes overrides for a spec and ignores a value of the wrong type", function()
			new_guard({ HOLD_MS = 5000, STABLE_MS = "soon" })
			arm()
			resync_stop()
			c4.advance(4999)
			assert.equals("HOLDING", g:status().state)
			c4.advance(1)
			assert.equals("SUSPENDED", g:status().state)
			new_guard({ STABLE_MS = "soon" })
			assert.equals(3000, g.c.STABLE_MS)
		end)

		it("does nothing at start: no write, no notification, no timer", function()
			assert.same({}, h.sent)
			assert.same({}, h.notes)
			assert.same({}, h.hurries)
			assert.equals(0, #c4.timers)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.is_false(s.keeping)
			assert.is_false(s.interrupted)
		end)

		it("hands the model back untouched in IDLE and ARMED", function()
			local m = model({})
			assert.equals(m, g:view(m))
			arm()
			assert.equals(m, g:view(m))
		end)
	end)

	-- The writes: enqueue and landing (3.1) -------------------------------------------------------------

	describe("what a write does at enqueue (3.1)", function()
		local CLEARING = {
			{ "Stop Sync", { syncActive = false }, "stop" },
			{ "passthrough", { mode = "passthrough" }, "stop" },
			{ "power save by mode", { mode = "powersave" }, "stop" },
			{ "power save by hdmiActive", { hdmiActive = false }, "stop" },
			{ "Select HDMI Input", { hdmiSource = "input2" }, "route" },
			{ "an input by number", { hdmiSource = 2 }, "route" },
		}
		for _, case in ipairs(CLEARING) do
			it("clears an armed intent at enqueue: " .. case[1], function()
				arm()
				assert.is_true(g:status().keeping)
				g:written(case[2], { kind = "programming" })
				local s = g:status()
				assert.equals("IDLE", s.state)
				assert.equals(case[3], s.reason)
				assert.is_false(s.keeping)
				assert.is_true(h.count("keeping", false) == 1)
			end)
		end

		it("clears before the box stops: the bridge hears keeping false in the same call (K40)", function()
			arm()
			local before = #h.notes
			g:written({ syncActive = false }, { kind = "programming" })
			local fresh = {}
			for i = before + 1, #h.notes do fresh[#fresh + 1] = h.notes[i].what .. ":" .. tostring(h.notes[i].a) end
			assert.truthy(table.concat(fresh, " "):find("keeping:false", 1, true))
		end)

		it("leaves numbers alone: intensity, brightness, background and the area touch nothing", function()
			arm()
			g:written({ intensity = "high" }, { kind = "programming", command = "Set Intensity", write = "intensity" })
			g:written({ brightness = 150 }, { kind = "programming", command = "Set Brightness", write = "brightness" })
			g:written({ hueTarget = "groups/1" }, { kind = "areas" })
			g:written({ intensity = "high", brightness = 100 },
				{ kind = "programming", command = "Apply Sync Settings", write = "apply" })
			assert.equals("ARMED", g:status().state)
			assert.is_false(g:status().pending)
		end)

		it("ignores a guard-tagged write: it neither clears nor arms", function()
			arm()
			g:written({ mode = "video", syncActive = true }, { kind = "guard" })
			assert.is_false(g:status().pending)
			assert.equals("ARMED", g:status().state)
			g:written({ syncActive = false }, { kind = "guard" })
			assert.equals("ARMED", g:status().state)
		end)

		it("ignores a write that is not a table", function()
			arm()
			g:written(nil, "x")
			g:written("syncActive", "x")
			assert.equals("ARMED", g:status().state)
		end)

		it("replaces an intent with a start, which becomes the pending one", function()
			arm()
			g:written({ mode = "game", syncActive = true }, { kind = "sync", input = 1 })
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.is_true(s.pending)
			assert.is_nil(s.intent)
			assert.equals("replaced", s.reason)
			assert.is_nil(h.last_say(), "a replaced intent says nothing")
		end)

		it("takes a mode of video, game or music as a start, a mode of passthrough as a stop", function()
			for _, mode in ipairs({ "video", "game", "music" }) do
				new_guard()
				g:written({ mode = mode }, { kind = "sync", input = 1 })
				assert.is_true(g:status().pending, mode)
			end
			new_guard()
			g:written({ mode = "passthrough" }, { kind = "programming" })
			assert.is_false(g:status().pending)
		end)

		it("clears first and then records the start of a write that names hdmiSource (follow's)", function()
			arm()
			g:written({ hdmiActive = true, hdmiSource = "input2", mode = "video", syncActive = true }, "follow:changed:video")
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("route", s.reason)
			assert.is_true(s.pending)
		end)

		it("ends the offer at a clearing write or a new start (7.4)", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000) -- released unexplained: offered
			assert.truthy(g:status().offer)
			g:written({ syncActive = false }, { kind = "programming" })
			assert.is_nil(g:status().offer)
			assert.is_nil(g:status().attention)
		end)

		it("drops the pending start when q:set refuses the write, and clears nothing (g:refused)", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			assert.is_true(g:status().pending)
			g:refused(fields, tag)
			assert.is_false(g:status().pending)
			arm()
			g:refused({ mode = "video", syncActive = true }, { kind = "guard" })
			g:refused({ syncActive = false }, { kind = "programming" })
			assert.equals("ARMED", g:status().state)
		end)

		it("makes a later start its own pending one", function()
			local a, ta = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			local b, tb = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(a, ta)
			g:written(b, tb)
			g:landed(a, ta, false, "superseded")
			assert.is_true(g:status().pending, "the older write's answer leaves the newer pending")
			g:landed(b, tb, true)
			assert.equals("ARMED", g:status().state)
		end)
	end)

	describe("a start, pending and landed (3.1)", function()
		it("arms the intent when the queue says the start landed (IDLE to ARMED)", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			assert.equals("IDLE", g:status().state)
			g:landed(fields, tag, true)
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.is_true(s.keeping)
			assert.equals("video", s.intent.mode)
			assert.equals("av", s.intent.origin)
			assert.equals("input1", s.intent.key)
			assert.is_nil(s.intent.input, "the input is read from the box at the landing read")
			assert.equals(1, h.count("keeping", true), "keeping true reaches the bridge at once")
			read({})
			assert.equals(1, g:status().intent.input)
			assert.equals("ARMED", g:status().state)
		end)

		it("takes the input of a write that names one", function()
			local fields, tag = { hdmiSource = "input2", mode = "video", syncActive = true }, "follow:changed:video"
			g:written(fields, tag)
			g:landed(fields, tag, true)
			assert.equals(2, g:status().intent.input)
			assert.equals("follow", g:status().intent.origin)
		end)

		it("reads the origin from the tag: av, follow, manual", function()
			local cases = { { { kind = "sync", input = 1 }, "av" }, { "follow:changed:video", "follow" },
				{ { kind = "programming", command = "Start Sync" }, "manual" } }
			for _, case in ipairs(cases) do
				new_guard()
				local fields = { mode = "video", syncActive = true }
				g:written(fields, case[1])
				g:landed(fields, case[1], true)
				assert.equals(case[2], g:status().intent.origin)
			end
		end)

		it("arms from a read that shows the box syncing on the input and in the mode the write named (K44)", function()
			-- Since #603 only Apply Sync Settings with Start and a level carries both in one write.
			local fields = { mode = "video", syncActive = true, intensity = "high", brightness = 123 }
			local tag = { kind = "programming", command = "Apply Sync Settings", write = "apply" }
			g:written(fields, tag)
			read({ syncing = false }, 1000)
			assert.equals("IDLE", g:status().state)
			read({ mode = "game" }, 1000)
			assert.equals("IDLE", g:status().state, "another mode is not the write's")
			read({ intensity = "moderate", brightness = 100 }, 1000)
			local s = g:status()
			assert.equals("ARMED", s.state, "the box rounds a level field: armed from the read")
			assert.equals("video", s.intent.mode)
			assert.equals(1, s.intent.input)
			assert.equals(1, h.count("keeping", true))
			-- the queue gives up on the unshown field later: nothing to do for the guard
			g:landed(fields, tag, false, "not landed")
			assert.equals("ARMED", g:status().state)
		end)

		it("does not arm from a read that shows another input than the write named", function()
			local fields = { hdmiSource = "input2", mode = "video", syncActive = true }
			g:written(fields, "follow:changed:video")
			read({ input = 1 })
			assert.equals("IDLE", g:status().state)
			read({ input = 2 })
			assert.equals("ARMED", g:status().state)
			assert.equals(2, g:status().intent.input)
		end)

		it("forgets a pending start nobody answered after PENDING_MAX_MS", function()
			g:written({ mode = "video", syncActive = true }, { kind = "sync", input = 1 })
			c4.advance(guard.CONSTANTS.PENDING_MAX_MS + 1)
			read({ syncing = false })
			assert.is_false(g:status().pending)
			read({})
			assert.equals("IDLE", g:status().state, "a later sync of the same shape is not ours")
		end)

		it("ignores the answer of a stop, of a guard write and of nothing pending", function()
			g:landed({ syncActive = false }, { kind = "programming" }, true)
			g:landed({ mode = "video", syncActive = true }, { kind = "guard" }, true)
			g:landed({ mode = "video", syncActive = true }, { kind = "sync" }, true)
			assert.equals("IDLE", g:status().state)
		end)

		it("matches the answer by the write's table or by its tag's table", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed({ mode = "video", syncActive = true }, tag, true) -- another table, the same tag
			assert.equals("ARMED", g:status().state)
		end)

		it("drops a start that was busy, refused, cancelled or superseded", function()
			for _, why in ipairs({ "busy", "refused", "cancelled", "superseded", "not sent" }) do
				new_guard()
				local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
				g:written(fields, tag)
				g:landed(fields, tag, false, why)
				assert.equals("IDLE", g:status().state, why)
				assert.is_false(g:status().pending, why)
			end
		end)

		it("is not armed by an outside sync: nothing but a start of ours arms (in line)", function()
			read({})
			read({}, 2000)
			assert.equals("IDLE", g:status().state)
			assert.same({}, h.notes)
		end)
	end)

	-- K34 (and R14): a start into Control4's own blackout -----------------------------------------------

	describe("K34: an av or follow start that never landed (3.1 item 2, R14)", function()
		it("an av start goes to SUSPENDED, SYNC_INTERRUPTED stays 0, and a start follows a stable link", function()
			read(stopped({ link = "plugged" }))
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			c4.advance(8000)
			g:landed(fields, tag, false, "not landed")
			local s = g:status()
			assert.equals("SUSPENDED", s.state)
			assert.is_false(s.interrupted)
			assert.is_false(s.keeping)
			assert.equals("av", s.intent.origin)
			assert.equals("input1", s.intent.key)
			assert.equals("video", s.intent.mode)
			assert.equals(1, s.intent.input, "the box's selected input when the write named none")
			assert.equals(0, h.count("interruption"))
			assert.is_nil(h.last_say(), "Last Action is the queue's own Not syncing")
			-- the link comes back: a stable window, then one start
			read(stopped({ link = "plugged" }), 2000)
			read_until_sent(stopped(), 1)
			assert.equals(1, #h.sent)
			assert.same({ mode = "video", syncActive = true }, h.sent[1].fields)
			assert.equals("guard", h.sent[1].tag.kind)
			h.ack(1, true)
			read({}, 1000)
			assert.equals("ARMED", g:status().state)
			read({}, 2000)
			read({}, 2000)
			assert.equals(0, h.count("interruption"), "the variable never went 1: no Sync Resumed")
			assert.equals(1, h.count("rearmed"))
			assert.equals("ARMED", g:status().state)
		end)

		it("a follow start takes the input it named", function()
			read(stopped({ link = "plugged", input = 1 }))
			local fields, tag = { hdmiSource = "input2", mode = "music", syncActive = true }, "follow:changed:music"
			g:written(fields, tag)
			g:landed(fields, tag, false, "not landed")
			local s = g:status()
			assert.equals("SUSPENDED", s.state)
			assert.equals(2, s.intent.input)
			assert.equals("follow", s.intent.origin)
			assert.equals("music", s.intent.mode)
		end)

		it("a manual start in the same case is dropped, as today", function()
			read(stopped({ link = "plugged" }))
			local fields, tag = { mode = "video", syncActive = true }, { kind = "programming", command = "Start Sync" }
			g:written(fields, tag)
			g:landed(fields, tag, false, "not landed")
			assert.equals("IDLE", g:status().state)
			assert.is_false(g:status().pending)
			assert.same({}, h.sent)
		end)

		it("a clearing write since drops it: nothing to suspend", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:written({ syncActive = false }, { kind = "programming" })
			g:landed(fields, tag, false, "not landed")
			assert.equals("IDLE", g:status().state)
		end)

		it("keeps the WAIT_MS and GIVE_UP_MS clocks going: no signal for 10 minutes releases wait", function()
			read(stopped({ link = "plugged" }))
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed(fields, tag, false, "not landed")
			c4.advance(guard.CONSTANTS.WAIT_MS)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("wait", s.reason)
			assert.equals(0, h.count("interruption"), "the variable stayed 0 all along")
			assert.truthy(h.last_say():find("no signal for 10 minutes", 1, true))
		end)
	end)

	-- K1, K2, K17: a resync -----------------------------------------------------------------------------

	describe("K1: a 3 s resync with new specs (ARMED to HOLDING to ARMED)", function()
		it("holds quietly, sends one start after the stable window, and resumes with no Sync Stopped", function()
			arm()
			assert.same({ "keeping:true", "view" }, h.names())
			local m = resync_stop({ specs = DV })
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.is_false(s.provisional)
			assert.is_true(s.interrupted)
			assert.equals("specs", s.cause)
			assert.is_true(s.keeping, "keeping stays 1 through the hold")
			assert.equals(1, h.count("interruption", "interrupted"))
			-- the view holds "syncing" in the intent's mode
			local v = g:view(m)
			assert.is_true(v.syncing)
			assert.equals("video", v.mode)
			assert.is_false(m.syncing, "the raw model is untouched")
			assert.not_equals(m, v)
			assert.equals(0, #h.sent)
			read(stopped({ specs = DV }), 1000)
			read(stopped({ specs = DV }), 1000)
			assert.equals(0, #h.sent, "not before the stable window")
			read(stopped({ specs = DV }), 1000)
			assert.equals(1, #h.sent)
			local sent = h.sent[1]
			assert.same({ mode = "video", syncActive = true }, sent.fields)
			assert.same({ kind = "guard" }, sent.tag)
			h.ack(1, true)
			read({ specs = DV }, 1000) -- the read that shows syncing: ARMED, confirming
			s = g:status()
			assert.equals("ARMED", s.state)
			assert.is_true(s.confirming)
			assert.is_true(s.interrupted)
			read({ specs = DV }, 2000)
			assert.is_true(g:status().confirming, "CONFIRM_MS has not passed")
			read({ specs = DV }, 2000)
			s = g:status()
			assert.is_false(s.confirming)
			assert.is_false(s.interrupted)
			assert.equals(1, h.count("interruption", "interrupted"))
			assert.equals(1, h.count("interruption", "resumed"))
			assert.is_true(h.index("interruption", "interrupted") < h.index("interruption", "resumed"))
			assert.equals(1, h.count("rearmed"))
			assert.equals(1, #h.sent)
			assert.is_nil(h.last_say(), "a clean resume writes nothing")
			assert.equals(1, s.counts.confirmed)
			assert.equals(1, s.counts.resumed)
		end)

		it("never sends a start before the specs have been equal on every read of the window", function()
			arm()
			resync_stop({ specs = DV })
			read(stopped({ specs = SDR }), 1000) -- the picture moved again: the window restarts
			read(stopped({ specs = SDR }), 1000)
			read(stopped({ specs = SDR }), 1000)
			assert.equals(0, #h.sent)
			assert.equals("settle", g:status().blocking_id)
			assert.equals("Waiting for the picture to settle on HDMI 1", g:status().blocking)
			read(stopped({ specs = SDR }), 1000)
			assert.equals(1, #h.sent)
		end)

		it("never sends on a single read: two reads at least, STABLE_MS apart", function()
			new_guard({ STABLE_MS = 500 })
			arm()
			resync_stop({ specs = DV })
			assert.equals(0, #h.sent, "one read of the window is not a window")
			read(stopped({ specs = DV }), 600)
			assert.equals(1, #h.sent)
		end)
	end)

	describe("K2: the flap fell between two reads", function()
		it("rung 5: the specs differ from the last read taken while syncing: HOLDING and a resume", function()
			arm()
			read({}, 2000)
			read(stopped({ specs = DV }), 2000)
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.equals("specs", s.cause)
			assert.equals(1, s.counts.rung5)
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals(1, #h.sent)
		end)

		it("compares size, whole hertz and the range: each alone is evidence", function()
			local variants = {
				{ text = "3840 x 2160 @ 60 - HDR10", w = 3840, h = 2160, hz = 60, range = "HDR10" },
				{ text = "3840 x 2160 @ 24 - SDR", w = 3840, h = 2160, hz = 24, range = "SDR" },
				{ text = "1920 x 1080 @ 60 - SDR", w = 1920, h = 1080, hz = 60, range = "SDR" },
			}
			for _, specs in ipairs(variants) do
				new_guard()
				arm()
				read({}, 2000)
				read(stopped({ specs = specs }), 2000)
				assert.equals("specs", g:status().cause, specs.text)
			end
		end)

		it("a stop with the same specs and a steady link is not evidence", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			assert.is_true(g:status().provisional)
		end)
	end)

	describe("K17: an output-only flap, and the second output", function()
		it("in line the output not reading linked is evidence: HOLDING and a resume", function()
			arm()
			resync_stop({ out = "plugged" })
			assert.equals("HOLDING", g:status().state)
			assert.is_false(g:status().provisional)
			read(stopped({ out = "plugged" }), 1000)
			assert.equals("link", g:status().blocking_id)
			assert.equals("Waiting for the signal on HDMI 1", g:status().blocking)
			read_until_sent(stopped(), 1)
			assert.equals(1, #h.sent)
		end)

		it("behind a receiver the output counts too", function()
			h.wiring_now = "behind_receiver"
			arm()
			resync_stop({ out = "unplugged" })
			assert.is_false(g:status().provisional)
		end)

		it("on a second output the output is ignored: a flap of the output alone is no evidence", function()
			h.wiring_now = "second_output"
			arm()
			resync_stop({ out = "unplugged" })
			assert.is_true(g:status().provisional)
		end)

		it("on a second output the input flap resumes on the input alone, the output never linked", function()
			h.wiring_now = "second_output"
			arm()
			read({ out = "unplugged" }, 2000)
			read(stopped({ link = "plugged", out = "unplugged" }), 2000)
			assert.is_false(g:status().provisional)
			read(stopped({ out = "unplugged" }), 1000)
			read_until_sent(stopped({ out = "unplugged" }), 1)
			assert.equals(1, #h.sent, "SB129: the second output resumes on the input alone")
		end)
	end)

	describe("rung 4: the link, the output and the bridge (3.2)", function()
		it("the selected input not reading linked is evidence", function()
			arm()
			resync_stop({ link = "unplugged" })
			assert.equals("HOLDING", g:status().state)
			assert.equals("link", g:status().cause)
			assert.equals(1, g:status().counts.rung4)
		end)

		it("a bridge state of disconnected or connecting is evidence: the box lost its stream", function()
			for _, bs in ipairs({ "disconnected", "connecting" }) do
				new_guard()
				arm()
				resync_stop({ bs = bs })
				assert.equals("bridge", g:status().cause, bs)
			end
		end)
	end)

	-- K3, K10: Control4's own changes during a hold -----------------------------------------------------

	describe("K3: Stop Sync (Control4) while HOLDING", function()
		it("sends nothing, goes honest at once, and the variable is released first", function()
			arm()
			local m = resync_stop({ specs = DV })
			assert.is_true(g:view(m).syncing)
			g:written({ syncActive = false }, { kind = "programming", command = "Stop Sync" })
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("stop", s.reason)
			assert.is_false(s.interrupted)
			assert.is_false(g:view(m).syncing, "the view is honest")
			assert.equals(0, #h.sent)
			assert.equals(1, h.count("interruption", "released"))
			assert.equals(0, h.count("interruption", "given_up"))
			assert.is_true(h.index("interruption", "released") < #h.notes, "the variable first")
			assert.equals("view", h.notes[#h.notes].what, "the view after it, so Sync Stopped fires once")
			assert.equals(1, h.count("keeping", false))
			assert.truthy(h.last_say():find("stopped from Control4", 1, true))
			read(stopped({ specs = DV }), 5000)
			read(stopped({ specs = DV }), 5000)
			assert.equals(0, #h.sent, "a guard write never follows a stop")
			assert.is_nil(g:status().offer, "never offered after a Control4 stop")
		end)

		it("a Toggle press during the hold reads the view, which says on: it stops, and nothing starts", function()
			arm()
			local m = resync_stop({ specs = DV })
			assert.is_true(g:view(m).syncing)
			g:written({ syncActive = false }, { kind = "programming", command = "Toggle Sync" })
			read(stopped({ specs = DV }), 3000)
			assert.equals(0, #h.sent)
			assert.equals("IDLE", g:status().state)
		end)
	end)

	describe("K10: SET_INPUT to another input in the hold (in line)", function()
		it("clears the old intent at enqueue; the new start arms on landing", function()
			arm()
			resync_stop({ specs = DV })
			g:written({ hdmiActive = true, hdmiSource = "input2" }, { kind = "input", input = 2 })
			assert.equals("IDLE", g:status().state)
			assert.equals("route", g:status().reason)
			assert.equals(0, #h.sent)
			h.key = "input2"
			read(stopped({ input = 2 }), 1000)
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 2 }
			g:written(fields, tag)
			g:landed(fields, tag, true)
			read({ input = 2 }, 1000)
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.equals(2, s.intent.input)
			assert.equals("input2", s.intent.key)
			read({ input = 2 }, 2000)
			assert.equals("ARMED", g:status().state, "no input_changed: the intent is the new input's")
			assert.equals(0, #h.sent)
		end)
	end)

	-- K4, K37, K30: a stop with no sign of an HDMI change -----------------------------------------------------

	describe("K37: the provisional hold is silent (3.2, 3.3)", function()
		it("holds the view for one fast read with no variable, no event, no row text and keeping 1", function()
			arm()
			read({}, 2000)
			local m = read(stopped(), 2000)
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.is_true(s.provisional)
			assert.is_false(s.interrupted)
			assert.is_true(s.keeping)
			assert.is_nil(s.sync_text)
			assert.is_nil(s.status_text)
			assert.is_nil(s.blocking)
			assert.equals(0, h.count("interruption"))
			assert.equals(0, h.count("say"))
			assert.equals(1, h.count("keeping", true))
			assert.equals(0, h.count("keeping", false))
			assert.is_true(g:view(m).syncing, "the view holds syncing")
			assert.equals(0, #h.sent, "a provisional hold never writes")
			assert.equals(1, s.counts.provisional)
		end)

		it("waits for a read at least 1 s later before it decides", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 500)
			assert.is_true(g:status().provisional)
			read(stopped(), 500)
			assert.equals("IDLE", g:status().state)
		end)

		it("a person's stop under the default policy fires Sync Stopped only: no interruption at all", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			local m = read(stopped(), 1000)
			assert.equals("IDLE", g:status().state)
			assert.equals(0, h.count("interruption"))
			assert.is_false(g:view(m).syncing, "the view goes honest at this read")
		end)

		it("heals quietly when the box syncs again on the next read: a heal, no event", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read({}, 1000)
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.is_true(s.confirming)
			assert.equals(0, h.count("interruption"))
			assert.equals(1, s.counts.healed)
			read({}, 2000)
			read({}, 2000)
			assert.equals(0, h.count("interruption"), "Sync Resumed fires only if the variable was 1")
			assert.equals(1, h.count("rearmed"))
		end)

		it("evidence on the next fast read classifies the hold as a resync", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			assert.is_true(g:status().provisional)
			read(stopped({ link = "plugged" }), 1000)
			local s = g:status()
			assert.is_false(s.provisional)
			assert.is_true(s.interrupted)
			assert.equals("link", s.cause)
			assert.equals(1, h.count("interruption", "interrupted"))
		end)
	end)

	describe("K4: an app stop with a steady link", function()
		it("default policy: a silent hold, then released unexplained: no PUT, Last Action, offered", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			local m = read(stopped(), 1000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("unexplained", s.reason)
			assert.equals(0, #h.sent)
			assert.truthy(h.last_say():find("no sign of an HDMI change", 1, true))
			assert.truthy(h.last_say():find("Resume Sync Now in Sync Box Settings", 1, true))
			assert.truthy(s.offer)
			assert.equals("unexplained", s.offer_reason)
			assert.is_nil(s.attention)
			assert.is_false(g:view(m).syncing)
			assert.equals(1, s.counts.releases.unexplained)
			assert.equals(0, h.count("interruption"))
		end)

		it("Resume unless someone stopped it: one PUT, then a second stop is released probation", function()
			h.pol = "unless_stopped"
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000) -- decides: held as unexplained
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.is_false(s.provisional)
			assert.equals("unexplained", s.cause)
			assert.equals(1, h.count("interruption", "interrupted"), "fired under the opt-in policy (7.2)")
			assert.equals(1, s.counts.held_unexplained)
			read_until_sent(stopped(), 1)
			assert.equals(1, #h.sent)
			h.ack(1, true)
			read({}, 1000)
			assert.equals("ARMED", g:status().state)
			assert.is_true(g:status().confirming)
			read(stopped(), 20000)
			s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("probation", s.reason)
			assert.equals(1, #h.sent, "no second PUT")
			assert.truthy(h.last_say():find("Stopped again right after a resume", 1, true))
			assert.truthy(s.offer)
		end)

		it("under the opt-in policy a later stop outside the probation window is held and resumed once more", function()
			h.pol = "unless_stopped"
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000)
			read_until_sent(stopped(), 1)
			h.ack(1, true)
			read({}, 1000)
			read({}, 2000)
			read({}, 2000)
			assert.is_false(g:status().confirming)
			c4.advance(70000) -- past probation_until
			read({})
			read(stopped(), 2000)
			assert.is_true(g:status().provisional, "outside probation: a provisional hold again")
		end)

		it("a stop with no evidence inside probation is released probation under either policy (3.2)", function()
			for _, pol in ipairs({ "evidence", "unless_stopped" }) do
				new_guard()
				h = new_harness()
				new_guard()
				h.pol = pol
				arm()
				resync_stop({ specs = DV })
				read_until_sent(stopped({ specs = DV }), 1)
				h.ack(1, true)
				read({ specs = DV }, 1000)
				read({ specs = DV }, 2000)
				read({ specs = DV }, 2000) -- confirmed
				assert.is_false(g:status().confirming, pol)
				read({ specs = DV }, 2000)
				read(stopped({ specs = DV }), 2000) -- 30 s into probation, nothing changed
				assert.equals("IDLE", g:status().state, pol)
				assert.equals("probation", g:status().reason, pol)
			end
		end)
	end)

	describe("K30: a person's stop inside CONFIRM_MS with the link steady", function()
		it("is released probation: no PUT, Sync Resumed does not fire", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			assert.is_true(g:status().confirming)
			read(stopped({ specs = DV }), 1000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("probation", s.reason)
			assert.equals(1, #h.sent)
			assert.equals(0, h.count("interruption", "resumed"))
			assert.equals(1, h.count("interruption", "released"), "the variable goes back to 0")
			assert.equals(0, h.count("rearmed"))
		end)
	end)

	-- K13: the box heals itself --------------------------------------------------------------------------------

	describe("K13: the box heals itself (S11)", function()
		it("zero guard PUTs, Sync Resumed once, probation starts, a mode change is followed", function()
			arm()
			resync_stop({ specs = DV })
			read(stopped({ specs = DV }), 1000)
			local m = read({ specs = DV, mode = "game" }, 1000) -- the box re-linked and synced by itself, in game mode
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.is_true(s.confirming)
			assert.equals("game", s.intent.mode, "the intent follows the box (D2); no corrective write")
			assert.equals(0, #h.sent)
			assert.equals(1, s.counts.healed)
			assert.equals(0, s.counts.resumed)
			assert.equals(m, g:view(m), "ARMED: the view is the model itself")
			read({ specs = DV, mode = "game" }, 2000)
			read({ specs = DV, mode = "game" }, 2000)
			assert.equals(1, h.count("interruption", "resumed"))
			assert.equals(0, #h.sent)
			-- the probation started at the heal: a person's stop right after stands
			read(stopped({ specs = DV, mode = "game" }), 2000)
			assert.equals("probation", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("a healed input that is not the intent's releases input_changed first", function()
			arm()
			resync_stop({ specs = DV })
			read({ specs = DV, input = 2 }, 1000)
			assert.equals("IDLE", g:status().state)
			assert.equals("input_changed", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("a heal during a pending guard write is harmless: the late answer is ignored", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			read({ specs = DV }, 1000) -- the box synced before the answer came
			assert.equals("ARMED", g:status().state)
			h.ack(1, false, "not landed")
			assert.equals("ARMED", g:status().state)
			assert.equals(1, #h.sent)
		end)
	end)

	-- K6, K7, K41: dropouts ---------------------------------------------------------------------------------

	describe("K6: a 12-minute dropout", function()
		it("the stop shows at HOLD_MS, wait at 10 minutes of absence, and nothing is sent on return", function()
			arm()
			local m = resync_stop({ link = "unplugged" })
			assert.is_true(g:status().interrupted)
			assert.is_true(g:view(m).syncing)
			c4.advance(19999)
			assert.equals("HOLDING", g:status().state)
			local views = h.count("view")
			c4.advance(1)
			local s = g:status()
			assert.equals("SUSPENDED", s.state)
			assert.is_true(s.interrupted, "SYNC_INTERRUPTED stays 1")
			assert.is_false(s.keeping, "the bridge hears keeping false")
			assert.is_false(g:view(m).syncing, "the view is honest, with no read")
			assert.equals(views + 1, h.count("view"), "the driver is told to render again")
			assert.equals(1, h.count("keeping", false))
			c4.advance(guard.CONSTANTS.WAIT_MS - 20000 - 1)
			assert.equals("SUSPENDED", g:status().state)
			c4.advance(1)
			s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("wait", s.reason)
			assert.equals(1, h.count("interruption", "given_up"))
			assert.truthy(h.last_say():find("Not resumed: no signal for 10 minutes", 1, true))
			assert.is_nil(s.attention)
			assert.truthy(s.offer, "offered while the plan still says sync")
			c4.advance(120000)
			read(stopped())
			read(stopped(), 1000)
			read(stopped(), 1000)
			read(stopped(), 1000)
			read(stopped(), 1000)
			assert.equals(0, #h.sent, "no PUT on return")
		end)

		it("one read of linked does not reset the clock; the link back for the stable window does", function()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(300000)
			read(stopped(), 1000) -- linked for one read
			read(stopped({ link = "unplugged" }), 1000) -- and gone again
			c4.advance(guard.CONSTANTS.WAIT_MS - 300000 - 2000 - 1)
			assert.equals("SUSPENDED", g:status().state)
			c4.advance(1)
			assert.equals("wait", g:status().reason, "the clock ran from the first absence")
		end)

		it("a link stable for the window resets it", function()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(300000)
			read(stopped(), 1000)
			read(stopped(), 1000)
			read(stopped(), 1000)
			read(stopped(), 1000)
			assert.equals(1, #h.sent)
			c4.advance(guard.CONSTANTS.WAIT_MS)
			assert.not_equals("wait", g:status().reason, "the clock was reset")
		end)
	end)

	describe("K7: the source returns at 4 minutes", function()
		it("SUSPENDED resumes: Sync Started (an honest view) and Sync Resumed", function()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(240000)
			assert.equals("SUSPENDED", g:status().state)
			local m = read(stopped(), 0)
			assert.is_false(g:view(m).syncing, "raw while SUSPENDED")
			read_until_sent(stopped(), 1)
			assert.equals(1, #h.sent)
			h.ack(1, true)
			m = read({}, 1000)
			local s = g:status()
			assert.equals("ARMED", s.state, "the box syncs again: Sync Started fires honestly from the raw view")
			assert.is_true(s.keeping)
			assert.equals(2, h.count("keeping", true), "keeping true again at the landing read")
			assert.equals(m, g:view(m))
			read({}, 2000)
			read({}, 2000)
			assert.equals(1, h.count("interruption", "resumed"))
			assert.is_false(g:status().interrupted)
		end)
	end)

	describe("K41: the timers fire with no read", function()
		it("HOLD_MS: SUSPENDED, the view honest, the driver told to render", function()
			arm()
			resync_stop({ link = "unplugged" })
			local before = h.count("view")
			c4.advance(guard.CONSTANTS.HOLD_MS)
			assert.equals("SUSPENDED", g:status().state)
			assert.equals(before + 1, h.count("view"))
		end)

		it("WAIT_MS: released wait with no read, the driver told to render", function()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(guard.CONSTANTS.HOLD_MS)
			local before = h.count("view")
			c4.advance(guard.CONSTANTS.WAIT_MS - guard.CONSTANTS.HOLD_MS)
			assert.equals("wait", g:status().reason)
			assert.equals(before + 1, h.count("view"))
			assert.equals(1, h.count("interruption", "given_up"))
		end)

		it("GIVE_UP_MS: released wait with the gate named, with no read", function()
			arm()
			resync_stop({ specs = DV, video_supported = false })
			c4.advance(guard.CONSTANTS.GIVE_UP_MS - 1)
			assert.equals("SUSPENDED", g:status().state)
			c4.advance(1)
			assert.equals("wait", g:status().reason)
			assert.equals(1, h.count("interruption", "given_up"))
		end)

		it("BUSY_RELEASE_MS: released other_app with no read", function()
			arm()
			resync_stop({ bs = "busy" })
			assert.equals("HOLDING", g:status().state)
			c4.advance(guard.CONSTANTS.BUSY_RELEASE_MS - 1)
			assert.equals("HOLDING", g:status().state)
			local before = h.count("view")
			c4.advance(1)
			assert.equals("other_app", g:status().reason)
			assert.equals(before + 1, h.count("view"))
		end)

		it("UNKNOWN_MS: released route with no read", function()
			arm()
			read({}, 2000)
			h.kind, h.key = "unknown", nil
			read({}, 2000)
			c4.advance(guard.CONSTANTS.UNKNOWN_MS - 1)
			assert.equals("ARMED", g:status().state)
			local before = h.count("view")
			c4.advance(1)
			assert.equals("route", g:status().reason)
			assert.equals(before + 1, h.count("view"))
		end)
	end)

	-- K8, K12, K33: another streamer, code 16, the bridge ---------------------------------------------------------

	describe("K8: code 16 with busy; connecting", function()
		it("sends no PUT while the bridge reads busy, and busy for 12 s releases other_app", function()
			arm()
			resync_stop({ link = "plugged", bs = "busy" })
			for _ = 1, 8 do
				read(stopped({ bs = "busy" }), 1000)
			end
			assert.equals(0, #h.sent)
			assert.equals("busy", g:status().blocking_id)
			assert.equals("Another app is syncing to TV area; waiting", g:status().blocking)
			read(stopped({ bs = "busy" }), 1000)
			read(stopped({ bs = "busy" }), 1000)
			read(stopped({ bs = "busy" }), 1000)
			assert.equals(0, #h.sent)
			assert.equals("HOLDING", g:status().state, "11 s of busy")
			read(stopped({ bs = "busy" }), 1000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("other_app", s.reason)
			assert.equals(0, #h.sent)
			assert.truthy(h.last_say():find("Not resumed: another app is syncing to TV area", 1, true))
			assert.truthy(s.offer)
			assert.equals(1, h.count("interruption", "released"))
		end)

		it("connecting: no PUT, and it is not a try", function()
			arm()
			resync_stop({ bs = "connecting" })
			read_until_sent(stopped({ bs = "connecting" }), 1, 8)
			assert.equals(0, #h.sent)
			assert.equals(0, g:status().counts.tries)
			assert.equals("bridge", g:status().blocking_id)
			assert.equals("Waiting for the Hue Bridge", g:status().blocking)
			read_until_sent(stopped({ bs = "connected" }), 1)
			assert.equals(1, #h.sent)
			assert.equals(1, g:status().counts.tries)
		end)

		it("sends nothing but its one write: never a STOP_AREA, never a take-over", function()
			arm()
			resync_stop({ bs = "busy" })
			read(stopped({ bs = "busy" }), 5000)
			assert.same({}, h.sent)
			h.takeover_now = false
			read_until_sent(stopped(), 1)
			for _, s in ipairs(h.sent) do
				assert.equals("guard", s.tag.kind)
			end
		end)

		it("a code-16 answer with a connected bridge is a stale slot: twice 10 s later, a third releases backoff", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, false, "busy")
			assert.equals(0, g:status().counts.releases.backoff or 0)
			read(stopped({ specs = DV }), 5000)
			assert.equals(1, #h.sent, "10 s after the answer, not before")
			read(stopped({ specs = DV }), 5000)
			assert.equals(2, #h.sent)
			h.ack(2, false, "busy")
			read(stopped({ specs = DV }), 9000)
			assert.equals(2, #h.sent)
			read(stopped({ specs = DV }), 1000)
			assert.equals(3, #h.sent)
			h.ack(3, false, "busy")
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("backoff", s.reason)
			assert.equals(1, h.count("interruption", "given_up"))
			assert.truthy(s.attention)
			assert.truthy(s.offer)
			assert.truthy(h.last_say():find("the box refused to start sync", 1, true))
		end)

		it("a code-16 answer while the bridge reads busy waits for the gate: no transient retry", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, false, "busy", nil, model({ bs = "busy" }))
			read(stopped({ specs = DV, bs = "busy" }), 3000)
			assert.equals(1, #h.sent)
			assert.equals("HOLDING", g:status().state)
		end)

		it("an answer with 4xx (codes 13 and 15) is permanent: released backoff with the reason", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, false, "refused", "HTTP 400, box error 13: Invalid Value")
			local s = g:status()
			assert.equals("backoff", s.reason)
			assert.truthy(h.last_say():find("box error 13", 1, true))
			assert.truthy(s.attention:find("box error 13", 1, true))
		end)
	end)

	describe("K12: a peer box syncs the area", function()
		it("busy: waits; other_app after 12 s; Last Action names the area", function()
			arm()
			resync_stop({ link = "unplugged", bs = "busy", area_name = "Living room" })
			read(stopped({ bs = "busy", area_name = "Living room" }), 1000)
			assert.equals("Another app is syncing to Living room; waiting", g:status().blocking)
			c4.advance(guard.CONSTANTS.BUSY_RELEASE_MS)
			assert.equals("other_app", g:status().reason)
			assert.truthy(h.last_say():find("another app is syncing to Living room", 1, true))
			assert.equals(0, #h.sent)
		end)

		it("a take-over in progress closes gate 6", function()
			arm()
			resync_stop({ specs = DV })
			h.takeover_now = true
			read(stopped({ specs = DV }), 5000)
			read(stopped({ specs = DV }), 5000)
			assert.equals(0, #h.sent)
			h.takeover_now = false
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals(1, #h.sent)
		end)
	end)

	describe("K33: busy after the box's own stop", function()
		it("busy for 8 s then free: the first resumes after the stable window", function()
			arm()
			resync_stop({ link = "plugged", bs = "busy" })
			for _ = 1, 8 do
				read(stopped({ bs = "busy" }), 1000)
			end
			assert.equals("HOLDING", g:status().state)
			assert.equals(0, #h.sent)
			read(stopped(), 1000)
			read(stopped(), 1000)
			read(stopped(), 1000)
			assert.equals(0, #h.sent)
			read(stopped(), 1000)
			assert.equals(1, #h.sent)
		end)

		it("busy for 13 s releases other_app", function()
			arm()
			resync_stop({ link = "plugged", bs = "busy" })
			for _ = 1, 13 do
				read(stopped({ bs = "busy" }), 1000)
			end
			assert.equals("other_app", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("busy that ends resets the clock: two shorter spells do not add up", function()
			arm()
			resync_stop({ link = "plugged", bs = "busy" })
			for _ = 1, 8 do read(stopped({ bs = "busy" }), 1000) end
			read(stopped(), 1000)
			for _ = 1, 8 do read(stopped({ bs = "busy" }), 1000) end
			assert.equals("HOLDING", g:status().state)
			assert.equals(0, g:status().counts.releases.other_app or 0)
		end)
	end)

	describe("a provisional hold with the bridge busy (3.3)", function()
		it("waits silently while busy lasts, then the policy decides", function()
			arm()
			read({}, 2000)
			read(stopped({ bs = "busy" }), 2000)
			assert.is_true(g:status().provisional)
			read(stopped({ bs = "busy" }), 1000)
			read(stopped({ bs = "busy" }), 1000)
			assert.is_true(g:status().provisional, "the verdict waits")
			assert.equals(0, h.count("say"))
			read(stopped(), 1000)
			assert.equals("unexplained", g:status().reason, "busy ended: the policy decides")
		end)

		it("busy for BUSY_RELEASE_MS releases other_app", function()
			arm()
			read({}, 2000)
			read(stopped({ bs = "busy" }), 2000)
			for _ = 1, 12 do read(stopped({ bs = "busy" }), 1000) end
			assert.equals("other_app", g:status().reason)
		end)

		it("a flap that came with busy is still classified by rung 4", function()
			arm()
			read({}, 2000)
			read(stopped({ bs = "busy", link = "plugged" }), 2000)
			assert.is_false(g:status().provisional)
			assert.is_true(g:status().interrupted)
		end)
	end)

	-- The release rungs: 0, 1, 2, 3, 6 ---------------------------------------------------------------------------------

	describe("rung 0 and K22, K45: power save", function()
		it("K22: power save in the hold releases power: no PUT, no wake", function()
			arm()
			resync_stop({ link = "unplugged" })
			read(stopped({ power = "powersave", mode = "powersave" }), 1000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("power", s.reason)
			assert.equals(0, #h.sent)
			assert.truthy(h.last_say():find("power save", 1, true))
			assert.is_nil(s.offer, "never offered after power")
			assert.equals(1, h.count("interruption", "released"))
		end)

		it("K45: the TV's power-cycle puts the box in power save: released power from ARMED", function()
			arm()
			read({}, 2000)
			read(stopped({ power = "powersave", mode = "powersave", link = "plugged" }), 2000)
			assert.equals("power", g:status().reason)
			assert.equals(0, #h.sent)
			read(stopped({ power = "powersave", mode = "powersave" }), 30000)
			assert.equals(0, #h.sent)
		end)

		it("power save by the power field alone releases too", function()
			arm()
			read({}, 2000)
			read(stopped({ power = "powersave" }), 2000)
			assert.equals("power", g:status().reason)
		end)
	end)

	describe("rung 2 and K23, K38: the input", function()
		it("K23: the box switched input itself: released input_changed, no switch back", function()
			arm()
			read({}, 2000)
			read(stopped({ input = 2 }), 2000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("input_changed", s.reason)
			assert.equals(0, #h.sent)
			assert.is_nil(s.offer)
			assert.truthy(h.last_say():find("switched to another input", 1, true))
		end)

		it("K38: the box re-syncs on another input with the same key: released, the intent's input never moves", function()
			arm()
			assert.equals(1, g:status().intent.input)
			read({ input = 2 }, 2000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("input_changed", s.reason)
			assert.equals(0, #h.sent)
			read({ input = 2 }, 2000)
			assert.equals("IDLE", g:status().state, "and nothing adopts it again")
		end)

		it("releases at any read, even without a stop", function()
			arm()
			resync_stop({ link = "plugged" })
			read(stopped({ input = 3, link = "plugged" }), 1000)
			assert.equals("input_changed", g:status().reason)
		end)

		it("the input of an armed start is settled by the landing read when the write did not name one", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed(fields, tag, true)
			read({ input = 1 })
			assert.equals(1, g:status().intent.input)
			read({ input = 2 }, 2000)
			assert.equals("input_changed", g:status().reason)
		end)
	end)

	describe("rung 3: the bridge lost the box", function()
		it("unauthorized, uninitialized and invalidgroup release bridge_lost", function()
			for _, bs in ipairs({ "unauthorized", "uninitialized", "invalidgroup" }) do
				new_guard()
				arm()
				read({}, 2000)
				read(stopped({ bs = bs }), 2000)
				assert.equals("bridge_lost", g:status().reason, bs)
				assert.equals(0, #h.sent, bs)
				assert.is_nil(g:status().offer, bs)
			end
		end)

		it("releases from a hold too", function()
			arm()
			resync_stop({ link = "plugged" })
			read(stopped({ bs = "unauthorized" }), 1000)
			assert.equals("bridge_lost", g:status().reason)
			assert.truthy(h.last_say():find("Hue Bridge pairing", 1, true))
		end)
	end)

	describe("rung 6 (build step 2): another registration's lastUsed", function()
		it("is dormant while the model carries no others_used", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			assert.is_true(g:status().provisional)
		end)

		it("an unexplained stop with another app's trace is released person, and offered", function()
			arm({ kind = "sync", input = 1 })
			read({ others_used = "a" }, 2000)
			read(stopped({ others_used = "b" }), 2000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("person", s.reason)
			assert.equals(0, #h.sent)
			assert.truthy(h.last_say():find("Hue Sync app", 1, true))
			assert.truthy(s.offer)
		end)

		it("never vetoes a resync: evidence is classified first", function()
			arm()
			read({ others_used = "a" }, 2000)
			read(stopped({ others_used = "b", specs = DV }), 2000)
			assert.equals("HOLDING", g:status().state)
			assert.is_false(g:status().provisional)
			-- the picture is back to what it was (no evidence on these reads) while an open Hue Sync
			-- app keeps reading the box
			read(stopped({ others_used = "c" }), 1000)
			read(stopped({ others_used = "d" }), 1000)
			assert.equals("HOLDING", g:status().state, "an open Hue Sync app reading the box does not end a classified hold")
		end)

		it("a trace passed to observe wins over the model's field", function()
			arm()
			read({}, 2000)
			g:observe(model(stopped()), { others_used = "x" })
			g:observe(model(stopped()), { others_used = "y" })
			assert.equals("person", g:status().reason)
		end)
	end)

	-- The wiring's plan: 3.5's table, K9 (the guard's half), K39 -----------------------------------------------------

	describe("3.5: wanted() on every read", function()
		it("sync with the same key keeps the intent", function()
			arm()
			read({}, 2000)
			assert.equals("ARMED", g:status().state)
		end)

		it("sync with another key releases route", function()
			arm()
			h.key = "input2"
			read({}, 2000)
			assert.equals("route", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("off releases room_off, in every state", function()
			arm()
			h.kind, h.key = "off", nil
			read({}, 2000)
			assert.equals("room_off", g:status().reason)
			assert.is_nil(g:status().offer)
			h.kind, h.key = "sync", "input1"
			new_guard()
			arm()
			resync_stop({ specs = DV })
			h.kind, h.key = "off", nil
			read(stopped({ specs = DV }), 1000)
			assert.equals("room_off", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("none releases route for an intent with a key", function()
			arm()
			h.kind, h.key = "none", nil
			read({}, 2000)
			assert.equals("route", g:status().reason)
		end)

		it("K9: a room that goes off or changes source in the hold releases at the next read: no PUT", function()
			for _, wiring in ipairs({ "behind_receiver", "second_output" }) do
				new_guard()
				h.wiring_now = wiring
				h.kind, h.key = "sync", "room:tv:watch"
				arm()
				resync_stop({ specs = DV })
				h.key = "room:tv:listen"
				read(stopped({ specs = DV }), 1000)
				assert.equals("route", g:status().reason, wiring)
				assert.equals(0, #h.sent, wiring)
			end
		end)

		describe("an intent armed with no plan (a manual start, key none)", function()
			before_each(function()
				h.kind, h.key = "none", nil
				arm({ kind = "programming", command = "Start Sync" })
			end)

			it("keeps while the plan says none", function()
				read({}, 2000)
				assert.equals("ARMED", g:status().state)
				assert.is_nil(g:status().intent.key)
				assert.equals("manual", g:status().intent.origin)
			end)

			it("releases route when a plan appears: its own start replaces ours", function()
				h.kind, h.key = "sync", "input1"
				read({}, 2000)
				assert.equals("route", g:status().reason)
			end)

			it("releases room_off when the room goes off", function()
				h.kind, h.key = "off", nil
				read({}, 2000)
				assert.equals("room_off", g:status().reason)
			end)
		end)

		it("works with no wanted dependency: every intent is a manual one", function()
			h.deps.wanted = nil
			new_guard()
			arm()
			read({}, 2000)
			assert.equals("ARMED", g:status().state)
		end)

		it("an error in wanted() is an unknown, never a crash", function()
			arm()
			h.wanted_error = true
			read({}, 2000)
			assert.equals("ARMED", g:status().state)
			assert.truthy(table.concat(lines, "\n"):find("wanted() failed", 1, true))
		end)

		it("a sync answer without a key is a none", function()
			arm()
			h.key = ""
			read({}, 2000)
			assert.equals("route", g:status().reason)
		end)
	end)

	describe("K39: wanted() unknown", function()
		it("held at 30 s; released route at 60 s; released at once on a different key", function()
			arm()
			h.kind, h.key = "unknown", nil
			for _ = 1, 15 do read({}, 2000) end -- 30 s
			assert.equals("ARMED", g:status().state)
			h.kind, h.key = "sync", "input1"
			read({}, 2000)
			assert.equals("ARMED", g:status().state)
			h.kind, h.key = "unknown", nil
			for _ = 1, 30 do read({}, 2000) end -- the first unknown read, then 58 s
			assert.equals("ARMED", g:status().state)
			read({}, 2000) -- 60 s
			assert.equals("IDLE", g:status().state)
			assert.equals("route", g:status().reason)
			-- a known different key releases at once
			new_guard()
			h.kind, h.key = "sync", "input1"
			arm()
			h.kind, h.key = "unknown", nil
			read({}, 2000)
			h.kind, h.key = "sync", "input2"
			read({}, 2000)
			assert.equals("route", g:status().reason)
		end)

		it("the unknown clock restarts when the plan is known in between", function()
			arm()
			h.kind, h.key = "unknown", nil
			read({}, 40000)
			h.kind, h.key = "sync", "input1"
			read({}, 1000)
			h.kind, h.key = "unknown", nil
			read({}, 1000)
			read({}, 40000)
			assert.equals("ARMED", g:status().state)
		end)
	end)

	-- K5: a storm and the budget -----------------------------------------------------------------------------------

	describe("K5: a storm of 3 in 60 s, then 7 tries in 10 minutes", function()
		-- One link flap from ARMED: stop, the link back, the stable window, one start, a confirmed
		-- resume. Returns the time between the first read of the window and the write.
		local function flap_cycle()
			if g:status().state == "IDLE" then arm() end
			read({}, 2000)
			read(stopped({ link = "plugged" }), 2000)
			read(stopped(), 1000)
			local window_start = c4.now_ms
			local n = #h.sent
			for _ = 1, 12 do
				if #h.sent > n then break end
				read(stopped(), 1000)
			end
			if #h.sent == n then return nil end
			local waited = h.sent[#h.sent].at - window_start
			h.ack(#h.sent, true)
			read({}, 1000)
			read({}, 2000)
			read({}, 2000)
			return waited
		end

		-- #602 section 9 (AC89): with the box's auto-sync off every resync is a guard try, so a
		-- resume that holds is taken off the budget; only failed tries count toward it.
		it("doubles the stable window from the third stop; seven resyncs, each resumed and confirmed, all resumed",
			function()
				local waited = {}
				for i = 1, 7 do
					waited[i] = flap_cycle()
					assert.equals(i, #h.sent)
					assert.equals("ARMED", g:status().state, "cycle " .. i)
					assert.is_false(g:status().confirming, "cycle " .. i)
				end
				assert.same({ 3000, 3000, 6000, 6000, 6000, 6000, 6000 }, waited)
				assert.equals(7, h.count("interruption", "interrupted"), "one interrupted per episode")
				assert.equals(7, h.count("interruption", "resumed"))
				assert.equals(0, #g.try_times, "every confirmed resume is off the budget")
				assert.is_nil(g:status().counts.releases.budget)
				assert.equals(0, h.count("interruption", "given_up"))
			end)

		it("seven failed tries in ten minutes release budget, with Attention (K5 for failures)", function()
			arm()
			resync_stop({ specs = DV })
			for _ = 1, 400 do
				if g:status().state == "IDLE" then break end
				local before = #h.sent
				read(stopped({ specs = DV }), 1000)
				if #h.sent > before then
					h.ack(#h.sent, false, "not landed")
				end
			end
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("budget", s.reason)
			assert.equals(6, #h.sent, "the 7th try is never sent")
			assert.is_true(h.sent[6].at - h.sent[1].at < guard.CONSTANTS.BUDGET_WINDOW_MS)
			assert.truthy(s.attention:find("keeps losing its picture on HDMI 1", 1, true))
			assert.truthy(s.attention:find("Match Dynamic Range and Match Frame Rate", 1, true))
			assert.truthy(h.last_say():find("Sync keeps dropping on HDMI 1; stopped resuming", 1, true))
			assert.truthy(s.offer, "Resume Sync Now is offered")
			assert.equals(1, h.count("interruption", "given_up"))
			assert.equals(1, s.counts.releases.budget)
		end)

		it("a resume that lands and then drops inside CONFIRM_MS stays on the budget; a confirmed one comes off",
			function()
				new_guard({ STABLE_MS = 1000 })
				arm()
				resync_stop({ link = "plugged" })
				read_until_sent(stopped(), 1)
				h.ack(1, true)
				read({}, 1000)
				read(stopped({ link = "plugged" }), 1000) -- evidence inside CONFIRM_MS: a failed try (R15)
				assert.equals(1, #g.try_times)
				read_until_sent(stopped(), 2, 30)
				assert.equals(2, #h.sent)
				h.ack(2, true)
				read({}, 1000)
				read({}, 2000)
				read({}, 2000)
				assert.is_false(g:status().confirming)
				assert.equals(1, #g.try_times, "the confirmed second try came off; the failed first stays")
			end)

		-- #602 section 9, amended 2026-12-04 (AR8): confirmed resumes are off the budget, so a link
		-- that drops more than CONFIRM_MS after each resume has its own bound.
		it("a link that drops after every confirmed resume: seven resumed, the eighth released budget, said once",
			function()
				for i = 1, 7 do
					assert.truthy(flap_cycle(), "cycle " .. i)
					assert.equals("ARMED", g:status().state, "cycle " .. i)
				end
				assert.equals(0, #g.try_times, "every confirmed resume is off the try budget")
				local says = #h.says()
				assert.is_nil(flap_cycle(), "the eighth resume is never sent")
				assert.equals(7, #h.sent)
				local s = g:status()
				assert.equals("IDLE", s.state)
				assert.equals("budget", s.reason)
				assert.is_false(s.keeping)
				assert.equals(says + 1, #h.says(), "one Last Action line")
				assert.truthy(h.last_say():find("Sync keeps dropping on HDMI 1; stopped resuming", 1, true))
				assert.truthy(s.attention:find("keeps losing its picture on HDMI 1", 1, true))
				assert.truthy(s.offer, "Resume Sync Now is offered")
				assert.equals(1, h.count("interruption", "given_up"))
				assert.equals(1, s.counts.releases.budget)
				-- The link goes on flapping: nothing more is held, resumed or said.
				for _ = 1, 3 do
					read({}, 2000)
					read(stopped({ link = "plugged" }), 2000)
					read(stopped(), 5000)
				end
				assert.equals(7, #h.sent)
				assert.equals(says + 1, #h.says())
				assert.equals(8, h.count("interruption", "interrupted"), "no pause after the release")
				assert.truthy(table.concat(g:describe(), "\n"):find("guard: budget: 0 tries in the last 10 min, 7 confirmed "
					.. "resumes that did not hold in the last 10 min; released for a link that kept dropping", 1, true))
			end)

		it("after that release a put-back's adoption does not keep the link again; Control4's own start does",
			function()
				for _ = 1, 8 do flap_cycle() end
				assert.equals("budget", g:status().reason)
				read({}, 2000)
				assert.is_false(g:adopt("input_fix", model({})))
				assert.equals("IDLE", g:status().state)
				assert.is_true(g:adopt("follow", model({})), "a start plan Control4 skipped is its own start")
				assert.equals("ARMED", g:status().state)
				assert.truthy(flap_cycle(), "resumed: the count starts afresh")
			end)

		it("a new Control4 start counts the confirmed resumes afresh", function()
			for _ = 1, 8 do flap_cycle() end
			assert.equals("budget", g:status().reason)
			local says = #h.says()
			for i = 1, 7 do
				assert.truthy(flap_cycle(), "cycle " .. i) -- the first re-arms through written and landed
			end
			assert.equals(14, #h.sent)
			assert.equals("ARMED", g:status().state)
			assert.equals(says, #h.says(), "no release said")
		end)

		it("resumes that did not hold older than FLAP_COUNT_MS do not count", function()
			for _ = 1, 7 do flap_cycle() end -- six that did not hold: at the cap, not over it
			c4.advance(guard.CONSTANTS.FLAP_COUNT_MS)
			for _ = 1, 7 do
				assert.truthy(flap_cycle())
			end
			assert.equals(14, #h.sent)
			assert.equals("ARMED", g:status().state)
		end)

		-- The review of 2026-12-04: only a resume that does not hold counts, a drop within
		-- FLAP_WINDOW_MS of its confirmation with the same contentSpecs as the drop before.
		-- One cycle whose sync shows `from` until the link drops, then `to` from the drop on; the
		-- sync holds `hold_ms` after its confirmation (counted from the next cycle's drop).
		local function format_cycle(from, to, hold_ms)
			if g:status().state == "IDLE" then arm() end
			local n = #h.sent
			for _ = 1, math.floor((hold_ms or 2000) / 2000) do read({ specs = from }, 2000) end
			read(stopped({ link = "plugged", specs = to }), 2000)
			read(stopped({ specs = to }), 1000)
			for _ = 1, 12 do
				if #h.sent > n then break end
				read(stopped({ specs = to }), 1000)
			end
			if #h.sent == n then return false end
			h.ack(#h.sent, true)
			read({ specs = to }, 1000)
			read({ specs = to }, 2000)
			read({ specs = to }, 2000)
			return true
		end

		it("eight format-change resyncs in ten minutes keep syncing (frame-rate and HDR matching)", function()
			local formats = { SDR, DV }
			for i = 1, 10 do
				assert.is_true(format_cycle(formats[(i - 1) % 2 + 1], formats[i % 2 + 1]), "cycle " .. i)
				assert.equals("ARMED", g:status().state, "cycle " .. i)
			end
			assert.equals(10, #h.sent)
			assert.is_true(h.sent[10].at - h.sent[1].at < guard.CONSTANTS.FLAP_COUNT_MS)
			assert.equals(0, #g.resume_times, "a new picture format is the source's own resync")
			assert.is_nil(g:status().counts.releases.budget)
		end)

		it("eight drops, each within 30 s of the confirmed resume before it, release budget", function()
			for i = 1, 7 do
				assert.is_true(format_cycle(SDR, SDR, 20000), "cycle " .. i) -- each drop ~22 s after the confirm
				assert.equals("ARMED", g:status().state, "cycle " .. i)
			end
			assert.equals(6, #g.resume_times)
			assert.is_false(format_cycle(SDR, SDR, 20000), "the eighth drop: no resume")
			assert.equals(7, #h.sent)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("budget", s.reason)
			assert.truthy(h.last_say():find("Sync keeps dropping on HDMI 1; stopped resuming", 1, true))
		end)

		it("drops 60 s after the confirmed resume do not count", function()
			for i = 1, 10 do
				assert.is_true(format_cycle(SDR, SDR, 60000), "cycle " .. i)
				assert.equals("ARMED", g:status().state, "cycle " .. i)
			end
			assert.equals(10, #h.sent)
			assert.equals(0, #g.resume_times)
			assert.is_nil(g:status().counts.releases.budget)
		end)

		it("a reset says so in the log, not a Control4 start", function()
			for _ = 1, 8 do flap_cycle() end
			assert.equals("budget", g:status().reason)
			lines = {}
			g:reset("wiring")
			local all = table.concat(lines, "\n")
			assert.truthy(all:find("a reset (wiring); the resumes that did not hold count afresh", 1, true))
			assert.falsy(all:find("a Control4 start", 1, true))
		end)

		it("after that release Leave it and back does not adopt the link at the first read; Control4's start does",
			function()
				h.wiring_now = "second_output"
				for _ = 1, 8 do flap_cycle() end
				assert.equals("budget", g:status().reason)
				h.pol = "off"
				g:policy_changed()
				read({}, 2000)
				h.pol = "evidence"
				g:policy_changed()
				read({}, 2000)
				read({}, 2000)
				assert.equals("IDLE", g:status().state, "Leave it is over, but the link kept dropping")
				assert.equals(0, g:status().counts.adopted)
				arm()
				assert.equals("ARMED", g:status().state)
				assert.truthy(flap_cycle(), "resumed: the count starts afresh")
			end)

		it("tries older than the budget window do not count", function()
			for _ = 1, 3 do flap_cycle() end
			c4.advance(guard.CONSTANTS.BUDGET_WINDOW_MS)
			for _ = 1, 4 do
				assert.truthy(flap_cycle())
			end
			assert.equals(7, #h.sent)
			assert.equals("ARMED", g:status().state)
		end)

		it("a stop inside CONFIRM_MS is a failed try, not a storm", function()
			arm()
			resync_stop({ link = "plugged" })
			read_until_sent(stopped(), 1)
			h.ack(1, true)
			read({}, 1000)
			read(stopped({ link = "plugged" }), 1000) -- evidence inside CONFIRM_MS
			assert.equals("HOLDING", g:status().state)
			assert.equals(1, #g.stops, "the confirm's stop is not added to the storm list")
		end)
	end)

	-- K19: a write that reverts -------------------------------------------------------------------------------------

	describe("K19: a write that reverts inside CONFIRM_MS with evidence", function()
		it("is a failed try with a backoff step; Sync Resumed does not fire", function()
			new_guard({ STABLE_MS = 1000 })
			arm()
			resync_stop({ link = "plugged" })
			read_until_sent(stopped(), 1)
			h.ack(1, true)
			local landed_at = c4.now_ms
			read({}, 1000)
			read(stopped({ link = "plugged" }), 1000) -- the link dropped again with the start landed
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.is_true(s.interrupted, "still one episode")
			assert.equals(1, h.count("interruption", "interrupted"), "not fired again on re-entry from confirming")
			assert.equals(0, h.count("interruption", "resumed"))
			-- the second try waits 5 s from the first one's answer, the link and the window being ready sooner
			read(stopped(), 1000)
			read(stopped(), 1000)
			assert.equals(1, #h.sent)
			assert.equals("try", g:status().blocking_id)
			read(stopped(), landed_at + 5000 - c4.now_ms)
			assert.equals(2, #h.sent)
		end)

		it("the give-up clock is not reset by a failed try", function()
			arm()
			resync_stop({ link = "plugged" })
			local first = g.episode_since
			read_until_sent(stopped(), 1)
			h.ack(1, true)
			read({}, 1000)
			read(stopped({ link = "plugged" }), 1000)
			assert.equals(first, g.episode_since)
		end)
	end)

	describe("K43: a second try while one guard write is pending", function()
		it("sends none: the pending write gates it, and the delay counts from the callback", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			for _ = 1, 6 do read(stopped({ specs = DV }), 1000) end
			assert.equals(1, #h.sent)
			assert.equals("queue", g:status().blocking_id)
			h.ack(1, false, "not landed")
			local answered = c4.now_ms
			read(stopped({ specs = DV }), 1000)
			assert.equals(1, #h.sent)
			read(stopped({ specs = DV }), 3000)
			assert.equals(1, #h.sent, "5 s from the callback, not from the send")
			read(stopped({ specs = DV }), answered + 5000 - c4.now_ms)
			assert.equals(2, #h.sent)
			assert.equals(answered + 5000, h.sent[2].at)
			-- the third waits 15 s, then every 30 s
			h.ack(2, false, "not landed")
			local second = c4.now_ms
			read(stopped({ specs = DV }), 14999)
			assert.equals(2, #h.sent)
			read(stopped({ specs = DV }), second + 15000 - c4.now_ms)
			assert.equals(3, #h.sent)
			h.ack(3, false, "not landed")
			local third = c4.now_ms
			read(stopped({ specs = DV }), 29999)
			assert.equals(3, #h.sent)
			read(stopped({ specs = DV }), third + 30000 - c4.now_ms)
			assert.equals(4, #h.sent)
			h.ack(4, false, "not landed")
			local fourth = c4.now_ms
			read(stopped({ specs = DV }), 29999)
			assert.equals(4, #h.sent)
			read(stopped({ specs = DV }), fourth + 30000 - c4.now_ms)
			assert.equals(5, #h.sent)
		end)

		it("a send refused at once (q:set false) is a failed try with the same backoff", function()
			arm()
			resync_stop({ specs = DV })
			h.send_result, h.send_why = false, "the queue is stopped"
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals(1, #h.sent)
			assert.equals("HOLDING", g:status().state)
			h.send_result = true
			read(stopped({ specs = DV }), 4000)
			assert.equals(1, #h.sent)
			read(stopped({ specs = DV }), 1000)
			assert.equals(2, #h.sent)
		end)

		it("an error in send is a failed try too", function()
			arm()
			resync_stop({ specs = DV })
			h.send_error = true
			read_until_sent(stopped({ specs = DV }), 1, 5)
			assert.equals("HOLDING", g:status().state)
			assert.equals(1, g:status().counts.tries)
		end)

		it("a superseded or cancelled answer is ignored", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, false, "superseded")
			assert.equals("HOLDING", g:status().state)
			read(stopped({ specs = DV }), 1000)
			assert.equals(2, #h.sent, "free to try again at once")
		end)
	end)

	describe("a release drops the guard's queued write (#586)", function()
		it("room_off after a resume was sent cancels it; none sent means no cancel", function()
			arm()
			read({}, 1000)
			g:observe(h.last) -- nothing sent yet
			assert.is_nil(h.cancels)
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals(1, #h.sent)
			h.kind, h.key = "off", nil
			read(stopped({ specs = DV }), 1000)
			assert.equals("room_off", g:status().reason)
			assert.equals(1, h.cancels)
			h.ack(1, false, "cancelled") -- the queue's late answer is ignored
			assert.equals("IDLE", g:status().state)
			assert.equals(1, #h.sent)
		end)

		it("route, input_changed and a failing cancel dependency all release cleanly", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.deps.cancel = function() error("cancel broke") end
			h.kind, h.key = "sync", "input2"
			read(stopped({ specs = DV }), 1000)
			assert.equals("route", g:status().reason)
			assert.equals("IDLE", g:status().state)
		end)
	end)

	describe("gate 8 at the moment of the write (K39)", function()
		it("an unknown plan holds the intent but blocks the write until the key reads again", function()
			arm()
			resync_stop({ specs = DV })
			h.kind, h.key = "unknown", nil
			for _ = 1, 8 do read(stopped({ specs = DV }), 1000) end
			assert.equals(0, #h.sent)
			assert.equals("HOLDING", g:status().state)
			assert.equals("wanted", g:status().blocking_id)
			h.kind, h.key = "sync", "input1"
			read_until_sent(stopped({ specs = DV }), 1, 6)
			assert.equals(1, #h.sent)
		end)
	end)

	describe("Leave it clears a standing offer (#586)", function()
		local function offered()
			arm()
			read(stopped(), 1000)
			read(stopped(), 1000)
			resync_stop({ specs = DV })
			for _ = 1, 40 do
				if g:status().offer then return end
				read(stopped({ specs = DV }), 5000)
			end
		end

		for _, how in ipairs({ "policy_changed", "observe", "written", "landed" }) do
			it("ends it on " .. how, function()
				h.pol = "unless_stopped"
				offered()
				if not g:status().offer then
					g:_release("unexplained")
				end
				assert.truthy(g:status().offer)
				h.pol = "off"
				if how == "policy_changed" then
					g:policy_changed()
				elseif how == "observe" then
					read({}, 1000)
				elseif how == "written" then
					g:written({ hdmiSource = "input2" }, "x")
				else
					g:landed({ hdmiSource = "input2" }, "x", true)
				end
				assert.is_nil(g:status().offer)
			end)
		end
	end)

	describe("gate 7: the queue's own pending writes", function()
		it("waits while the queue holds a stop or an opposing write", function()
			arm()
			resync_stop({ specs = DV })
			h.tgt = { syncActive = false }
			for _ = 1, 6 do read(stopped({ specs = DV }), 1000) end
			assert.equals(0, #h.sent)
			assert.equals("target", g:status().blocking_id)
			h.tgt = { mode = "powersave" }
			read(stopped({ specs = DV }), 1000)
			assert.equals(0, #h.sent)
			h.tgt = { intensity = "high", brightness = 100 }
			read(stopped({ specs = DV }), 1000)
			assert.equals(1, #h.sent)
		end)
	end)

	-- K18: music, support flags; gate 10 --------------------------------------------------------------

	describe("K18: a music route, and content the box cannot sync", function()
		it("resumes as music, judged by audio, with video not supported", function()
			local fields, tag = { mode = "music", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed(fields, tag, true)
			read({ mode = "music", video_supported = false })
			read({ mode = "music", video_supported = false }, 2000)
			read(stopped({ mode = "passthrough", link = "plugged", video_supported = false, audio_supported = true }), 2000)
			assert.equals("HOLDING", g:status().state)
			read_until_sent(stopped({ mode = "passthrough", video_supported = false, audio_supported = true }), 1)
			assert.equals(1, #h.sent)
			assert.same({ mode = "music", syncActive = true }, h.sent[1].fields)
		end)

		it("waits for content the box cannot sync and resumes when it can, saying why once", function()
			arm()
			resync_stop({ specs = DV, video_supported = false })
			for _ = 1, 8 do read(stopped({ specs = DV, video_supported = false }), 1000) end
			assert.equals(0, #h.sent)
			assert.equals("unsupported", g:status().blocking_id)
			assert.equals(10, g:status().blocking_gate)
			assert.equals("Waiting for a signal the box can sync (HDMI 1)", g:status().blocking)
			assert.equals(1, #h.says(), "said once, not per read")
			assert.equals("Waiting for a signal the box can sync (HDMI 1)", h.last_say())
			read_until_sent(stopped({ specs = DV, video_supported = true }), 1)
			assert.equals(1, #h.sent)
		end)

		it("game mode is judged by video, music by audio", function()
			local fields, tag = { mode = "game", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed(fields, tag, true)
			read({ mode = "game" })
			read({ mode = "game" }, 2000)
			read(stopped({ mode = "game", specs = DV, audio_supported = false }), 2000)
			read_until_sent(stopped({ mode = "game", specs = DV, audio_supported = false }), 1)
			assert.same({ mode = "game", syncActive = true }, h.sent[1].fields, "audio support is not asked for game")
		end)
	end)

	-- K35: the bound on every wait, the words by gate -------------------------------------------------

	describe("K35: the link is up and gate 10 stays closed for 30 minutes", function()
		it("releases wait at GIVE_UP_MS and Last Action names the gate", function()
			arm()
			resync_stop({ specs = DV, video_supported = false })
			for _ = 1, 359 do read(stopped({ specs = DV, video_supported = false }), 5000) end
			assert.equals("SUSPENDED", g:status().state)
			assert.equals(0, #h.sent)
			read(stopped({ specs = DV, video_supported = false }), 5000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("wait", s.reason)
			assert.truthy(h.last_say():find("Not resumed after 30 minutes: waiting for a signal the box can sync (HDMI 1)", 1,
				true))
			assert.equals(1, h.count("interruption", "given_up"))
		end)

		it("the Status words by blocking gate (3.5)", function()
			arm()
			resync_stop({ link = "plugged" })
			read(stopped({ link = "plugged" }), 1000)
			assert.equals("Waiting for the signal on HDMI 1", g:status().blocking)
			assert.equals(3, g:status().blocking_gate)
			read(stopped({ specs = NO_SIGNAL }), 1000)
			assert.equals("Waiting for the signal on HDMI 1", g:status().blocking, "no signal is gate 3 too")
			read(stopped({ specs = SDR }), 1000)
			assert.equals("settle", g:status().blocking_id)
			read(stopped({ specs = DV }), 1000)
			assert.equals("Waiting for the picture to settle on HDMI 1", g:status().blocking)
			read(stopped({ bs = "disconnected" }), 1000)
			assert.equals("Waiting for the Hue Bridge", g:status().blocking)
			assert.equals(5, g:status().blocking_gate)
			read(stopped({ bs = "busy" }), 1000)
			assert.equals("Another app is syncing to TV area; waiting", g:status().blocking)
			assert.equals(6, g:status().blocking_gate)
			read(stopped({ video_supported = false }), 1000)
			assert.equals("Waiting for a signal the box can sync (HDMI 1)", g:status().blocking)
			assert.equals(10, g:status().blocking_gate)
		end)

		it("the Status text while HOLDING classified and SUSPENDED (7.3)", function()
			arm()
			resync_stop({ specs = DV })
			local s = g:status()
			assert.equals("Paused: HDMI changed on HDMI 1, resuming", s.sync_text)
			assert.equals("Waiting for the picture to settle on HDMI 1", s.status_text)
			new_guard()
			arm()
			read({}, 2000)
			read(stopped({ specs = DV }), 2000)
			s = g:status()
			assert.equals("Paused: HDMI changed on HDMI 1, resuming", s.sync_text)
			g.blocking = nil
			assert.equals("Sync paused by an HDMI change; resuming", g:status().status_text)
		end)
	end)

	-- K11: a box reboot -------------------------------------------------------------------------------

	describe("K11: a box reboot in the hold", function()
		it("no PUT before contact; a resume after, once the gates hold again", function()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(30000) -- no read for 30 s (SB120): the hold ran out meanwhile
			assert.equals("SUSPENDED", g:status().state)
			assert.equals(0, #h.sent)
			read(stopped({ mode = "passthrough" }), 0)
			read_until_sent(stopped({ mode = "passthrough" }), 1)
			assert.equals(1, #h.sent)
			assert.same({ mode = "video", syncActive = true }, h.sent[1].fields)
		end)
	end)

	-- K47: absent fields ------------------------------------------------------------------------------

	describe("K47: nil and empty fields", function()
		it("a nil bridge state, output status or specs passes the gates", function()
			arm()
			resync_stop({ link = "plugged" })
			read_until_sent(stopped({ bs = NIL, out = NIL, specs = NIL }), 1)
			assert.equals(1, #h.sent)
		end)

		it("a nil bridge state, output and specs is no evidence of a resync", function()
			arm()
			read({}, 2000)
			read(stopped({ bs = NIL, out = NIL, specs = NIL }), 2000)
			assert.is_true(g:status().provisional)
		end)

		it("nil support flags pass gate 10 (an older level)", function()
			arm()
			resync_stop({ specs = DV, video_supported = NIL, audio_supported = NIL })
			read_until_sent(stopped({ specs = DV, video_supported = NIL, audio_supported = NIL }), 1)
			assert.equals(1, #h.sent)
		end)

		it("specs absent on every read of the window count as equal", function()
			arm()
			resync_stop({ link = "plugged", specs = NIL })
			read_until_sent(stopped({ specs = NIL }), 1)
			assert.equals(1, #h.sent)
		end)

		it("empty specs read no signal and block gate 3", function()
			arm()
			resync_stop({ specs = NO_SIGNAL })
			assert.equals("specs", g:status().cause, "from a signal to none: a changed picture")
			for _ = 1, 8 do read(stopped({ specs = NO_SIGNAL }), 1000) end
			assert.equals(0, #h.sent)
			assert.equals("link", g:status().blocking_id)
			read_until_sent(stopped({ specs = SDR }), 1)
			assert.equals(1, #h.sent)
		end)

		it("a nil model field never raises: a read without inputs", function()
			arm()
			read({ inputs = NIL }, 2000)
			read(stopped({ inputs = NIL, link = "plugged" }), 2000)
			assert.equals("HOLDING", g:status().state)
			assert.is_true(g:status().provisional, "no inputs list: nothing to read a link from")
		end)
	end)

	-- K14, K46: adoption (3.8) ------------------------------------------------------------------------

	describe("K14: adoption (3.8)", function()
		local function adopts(wiring)
			h.notes, h.sent = {}, {}
			new_guard()
			h.wiring_now = wiring
			h.kind, h.key = "sync", "room:tv:watch"
			read({})
			return g:status()
		end

		it("behind a receiver and on a second output the first read with both known adopts, and sends nothing", function()
			for _, wiring in ipairs({ "behind_receiver", "second_output" }) do
				local s = adopts(wiring)
				assert.equals("ARMED", s.state, wiring)
				assert.equals("adopted", s.intent.origin, wiring)
				assert.equals("room:tv:watch", s.intent.key, wiring)
				assert.equals(1, s.intent.input, wiring)
				assert.equals("video", s.intent.mode, wiring)
				assert.equals(1, s.counts.adopted, wiring)
				assert.same({}, h.sent, wiring)
				assert.equals(1, h.count("keeping", true), wiring)
			end
		end)

		it("in line nothing is adopted after a Director restart: no route, no intent", function()
			h.wiring_now = "in_line"
			h.kind, h.key = "none", nil
			read({})
			read({}, 2000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.is_false(s.kept, "the Sync Interruptions row says Not kept")
			assert.same({}, h.sent)
		end)

		it("in line nothing is adopted even when a route exists at the first read", function()
			h.wiring_now = "in_line"
			h.kind, h.key = "sync", "input1"
			read({})
			assert.equals("IDLE", g:status().state)
		end)

		it("waits for the first read where wanted() is known, then adopts or nothing does", function()
			new_guard()
			h.wiring_now = "second_output"
			h.kind, h.key = "unknown", nil
			read({})
			read({}, 2000)
			assert.equals("IDLE", g:status().state)
			h.kind, h.key = "sync", "room:tv:watch"
			read({}, 2000)
			assert.equals("ARMED", g:status().state)
		end)

		it("is only offered once: the first read with the plan known, not a later sync", function()
			new_guard()
			h.wiring_now = "second_output"
			h.kind, h.key = "none", nil
			read(stopped({}))
			h.kind, h.key = "sync", "room:tv:watch"
			read({}, 2000)
			assert.equals("IDLE", g:status().state)
		end)

		it("never adopts a sync in a room that is off, on a source the plan does not name, or busy", function()
			for _, plan in ipairs({ "off", "none" }) do
				new_guard()
				h.wiring_now = "behind_receiver"
				h.kind, h.key = plan, nil
				read({})
				assert.equals("IDLE", g:status().state, plan)
			end
			new_guard()
			h.wiring_now = "behind_receiver"
			h.kind, h.key = "sync", "room:tv:watch"
			read({ bs = "busy" })
			assert.equals("IDLE", g:status().state)
		end)

		it("never adopts when the policy is Leave it, and adopts again when it is over", function()
			new_guard()
			h.wiring_now = "second_output"
			h.kind, h.key = "sync", "room:tv:watch"
			h.pol = "off"
			read({})
			assert.equals("IDLE", g:status().state)
			h.pol = "evidence"
			read({}, 2000)
			assert.equals("ARMED", g:status().state, "Leave it is over: the sync Control4 started is kept")
		end)

		it("a wiring change or a reset starts clean: the next read adopts again (K36's guard half)", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "sync", "room:tv:watch"
			read({})
			assert.equals("ARMED", g:status().state)
			g:reset("wiring")
			assert.equals("IDLE", g:status().state)
			assert.equals("wiring", g:status().reason)
			read({}, 2000)
			assert.equals("ARMED", g:status().state)
		end)

		it("an adopted sync is the plan's own: a stop with no evidence is released like any other", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "sync", "room:tv:watch"
			read({})
			read({}, 2000)
			read(stopped(), 2000)
			assert.is_true(g:status().provisional)
			read(stopped(), 1000)
			assert.equals("unexplained", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("an adopted sync is resumed after evidence like one Control4 started", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "sync", "room:tv:watch"
			read({})
			read({}, 2000)
			read(stopped({ link = "plugged" }), 2000)
			read_until_sent(stopped(), 1)
			assert.equals(1, #h.sent)
		end)
	end)

	describe("K46: follow skips a start plan the box already shows (adopt)", function()
		it("keeps a sync started on the plan's source", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "none", nil
			read({}) -- the first read consumes the first-read adoption
			h.kind, h.key = "sync", "room:tv:watch"
			assert.is_true(g:adopt("follow"))
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.equals("adopted", s.intent.origin)
			assert.equals("room:tv:watch", s.intent.key)
			assert.same({}, h.sent)
			assert.equals(1, s.counts.adopted)
		end)

		it("is already kept when the same key is armed", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "sync", "room:tv:watch"
			read({})
			assert.is_true(g:adopt("follow"))
			assert.equals(1, g:status().counts.adopted)
		end)

		it("does not keep a sync on another source: a plan that is off or none, or no sync shown", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "off", nil
			read({})
			assert.is_false(g:adopt("follow"))
			h.kind, h.key = "none", nil
			assert.is_false(g:adopt("follow"))
			h.kind, h.key = "sync", "room:tv:watch"
			read(stopped({}), 2000)
			assert.is_false(g:adopt("follow"), "the box does not show syncing")
			assert.equals("IDLE", g:status().state)
		end)

		it("does not adopt under Leave it, a busy bridge, power save or a start in flight", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "none", nil
			read({})
			h.kind, h.key = "sync", "room:tv:watch"
			h.pol = "off"
			assert.is_false(g:adopt("follow"))
			h.pol = "evidence"
			read({ bs = "busy" }, 1000)
			assert.is_false(g:adopt("follow"))
			read({ power = "powersave" }, 1000)
			assert.is_false(g:adopt("follow"))
			read({}, 1000)
			g:written({ mode = "video", syncActive = true }, "follow:changed:video")
			assert.is_false(g:adopt("follow"), "its landing arms it")
		end)

		it("takes the model the caller hands over: the read may not have reached observe yet", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "none", nil
			read(stopped({}))
			h.kind, h.key = "sync", "room:tv:watch"
			assert.is_true(g:adopt("follow", model({ input = 2 })))
			assert.equals(2, g:status().intent.input)
		end)

		it("replaces an armed intent whose key the plan has left", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "sync", "room:tv:watch"
			read({})
			h.key = "room:tv:listen"
			assert.is_true(g:adopt("follow"))
			assert.equals("room:tv:listen", g:status().intent.key)
			assert.equals(2, g:status().counts.adopted)
		end)

		it("does not adopt from a hold", function()
			h.wiring_now = "second_output"
			h.kind, h.key = "sync", "room:tv:watch"
			read({})
			read({}, 2000)
			read(stopped({ link = "plugged" }), 2000)
			assert.is_false(g:adopt("follow", model({})))
			assert.equals("HOLDING", g:status().state)
		end)
	end)

	-- Policy ------------------------------------------------------------------------------------------

	describe("the policy of section 8", function()
		it("Leave it releases policy_off at the next read, from ARMED and from a hold", function()
			arm()
			h.pol = "off"
			read({}, 2000)
			assert.equals("policy_off", g:status().reason)
			assert.equals("IDLE", g:status().state)
			new_guard()
			h.pol = "evidence"
			arm()
			resync_stop({ specs = DV })
			h.pol = "off"
			read(stopped({ specs = DV }), 1000)
			assert.equals("policy_off", g:status().reason)
			assert.equals(0, #h.sent)
			assert.equals(1, h.count("interruption", "released"))
		end)

		it("policy_changed() applies Leave it at once", function()
			arm()
			h.pol = "off"
			g:policy_changed()
			assert.equals("policy_off", g:status().reason)
			assert.is_nil(g:status().offer, "never offered under Leave it")
		end)

		it("under Leave it nothing is recorded, armed or sent: today's behaviour exactly (K21's guard half)", function()
			h.pol = "off"
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			assert.is_false(g:status().pending)
			g:landed(fields, tag, true)
			assert.equals("IDLE", g:status().state)
			read({})
			read({}, 2000)
			read(stopped(), 2000)
			assert.equals("IDLE", g:status().state)
			assert.same({}, h.sent)
			assert.same({}, h.notes)
			assert.same({}, h.hurries)
			local m = model(stopped())
			assert.equals(m, g:view(m))
		end)

		it("an unknown or failing policy reads as the default, evidence", function()
			h.pol = "sometimes"
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000)
			assert.equals("unexplained", g:status().reason)
			h.deps.policy = function() error("no") end
			new_guard()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000)
			assert.equals("unexplained", g:status().reason)
		end)

		it("a change of the property between the two reads of a provisional hold is honoured", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			h.pol = "unless_stopped"
			read(stopped(), 1000)
			assert.equals("HOLDING", g:status().state)
			assert.equals("unexplained", g:status().cause)
		end)

		it("click: a plan exists, or not", function()
			assert.is_true(g:click())
			h.kind, h.key = "none", nil
			local ok, why = g:click()
			assert.is_false(ok)
			assert.truthy(why)
			h.kind, h.key = "off", nil
			assert.is_false((g:click()))
			h.kind, h.key = "sync", "input1"
			h.pol = "off"
			assert.is_false((g:click()))
		end)
	end)

	-- The offer ---------------------------------------------------------------------------------------

	describe("the offer of Resume Sync Now (7.4)", function()
		local function offered_after(reason_setup)
			new_guard()
			reason_setup()
			return g:status()
		end

		it("is made for unexplained, person and other_app while the plan says sync", function()
			local s = offered_after(function()
				arm()
				read({}, 2000)
				read(stopped(), 2000)
				read(stopped(), 1000)
			end)
			assert.equals("unexplained", s.offer_reason)
			s = offered_after(function()
				arm()
				read({ others_used = "a" }, 2000)
				read(stopped({ others_used = "b" }), 2000)
			end)
			assert.equals("person", s.offer_reason)
			s = offered_after(function()
				arm()
				resync_stop({ bs = "busy", link = "plugged" })
				c4.advance(12000)
			end)
			assert.equals("other_app", s.offer_reason)
		end)

		it("is not made when the plan does not say sync: a manual start with no plan", function()
			h.kind, h.key = "none", nil
			arm({ kind = "programming", command = "Start Sync" })
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000)
			assert.equals("unexplained", g:status().reason)
			assert.is_nil(g:status().offer)
		end)

		it("ends at a change of plan: the key moves or the room goes off", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000)
			assert.truthy(g:status().offer)
			h.key = "input2"
			read(stopped(), 1000)
			assert.is_nil(g:status().offer)
			assert.is_nil(g:status().attention)
		end)

		it("ends at the next arming", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000)
			assert.truthy(g:status().offer)
			arm()
			assert.is_nil(g:status().offer)
		end)

		it("the budget's Attention ends with the offer", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			g.attention = "something"
			g:written({ syncActive = false }, { kind = "programming" })
			assert.is_nil(g:status().attention)
		end)
	end)

	-- The notifications and the cadence ---------------------------------------------------------------

	describe("the poller's cadence (hurry)", function()
		it("2 s while a sync is intended and shown, 1 s with through_failures while holding, regular in IDLE", function()
			arm()
			assert.same({ { ms = 2000, through = false } }, h.hurries)
			read({}, 2000)
			read(stopped({ specs = DV }), 2000)
			assert.same({ ms = 1000, through = true }, h.hurries[#h.hurries])
			assert.equals(2, #h.hurries)
			read(stopped({ specs = DV }), 1000)
			assert.equals(2, #h.hurries, "no call without a change")
			g:written({ syncActive = false }, { kind = "programming" })
			assert.same({ ms = nil, through = nil }, h.hurries[#h.hurries])
		end)

		it("SUSPENDED keeps the armed cadence for 60 s, then the regular one", function()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(guard.CONSTANTS.HOLD_MS)
			assert.same({ ms = 2000, through = false }, h.hurries[#h.hurries])
			c4.advance(59999)
			assert.same({ ms = 2000, through = false }, h.hurries[#h.hurries])
			c4.advance(1)
			assert.same({ ms = nil, through = nil }, h.hurries[#h.hurries])
		end)

		it("a hold that heals goes back to the armed cadence", function()
			arm()
			resync_stop({ specs = DV })
			read({ specs = DV }, 1000)
			assert.same({ ms = 2000, through = false }, h.hurries[#h.hurries])
		end)

		it("never asks for less than HURRY_MIN_MS", function()
			new_guard({ READ_ARMED_MS = 100 })
			arm()
			assert.equals(1000, h.hurries[1].ms)
		end)

		it("runs with no hurry dependency", function()
			h.deps.hurry = nil
			new_guard()
			arm()
			resync_stop({ specs = DV })
			assert.equals("HOLDING", g:status().state)
		end)
	end)

	describe("K40 and K29: keeping and the order of effects", function()
		it("keeping reaches the bridge at arming, never flaps through a hold, and ends at a release", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			assert.equals(1, h.count("keeping"), "true once, through the whole resync")
			g:written({ syncActive = false }, { kind = "programming" })
			assert.equals(2, h.count("keeping"))
			assert.equals(false, h.notes[h.index("keeping", false)].a)
		end)

		it("a SUSPENDED guard has keeping false; it is true again when the box syncs", function()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(guard.CONSTANTS.HOLD_MS)
			assert.equals(1, h.count("keeping", false))
			read_until_sent(stopped(), 1)
			h.ack(1, true)
			read({}, 1000)
			assert.equals(2, h.count("keeping", true))
		end)

		it("the variable is set before the event: interrupted at the classified entry, then the view's own render", function()
			arm()
			resync_stop({ specs = DV })
			assert.equals(1, h.count("interruption", "interrupted"))
			assert.equals("interruption", h.notes[#h.notes].what, "nothing follows it: observe is quiet about the view")
		end)

		it("observe leaves the view to the driver; a timer or a write notifies it", function()
			arm()
			local views = h.count("view")
			resync_stop({ specs = DV })
			assert.equals(views, h.count("view"), "the driver renders g:view(model) after the read itself")
			g:written({ syncActive = false }, { kind = "programming" })
			assert.equals(views + 1, h.count("view"))
		end)

		it("a failing notify never breaks the guard", function()
			h.notify_error = true
			arm()
			resync_stop({ specs = DV })
			assert.equals("HOLDING", g:status().state)
			assert.truthy(table.concat(lines, "\n"):find("notify", 1, true))
		end)

		it("a notify that writes again finds the guard consistent", function()
			h.deps.notify = function(what)
				if what == "rearmed" then
					g:written({ intensity = "high" }, { kind = "programming", command = "Set Intensity", write = "intensity" })
				end
			end
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			assert.equals("ARMED", g:status().state)
		end)
	end)

	describe("Last Action: a clean resume is coalesced (7.4)", function()
		it("says one line per 10 minutes for the resumes that went well", function()
			for _ = 1, 3 do
				arm()
				resync_stop({ specs = DV })
				read_until_sent(stopped({ specs = DV }), 1)
				h.ack(#h.sent, true)
				read({ specs = DV }, 1000)
				read({ specs = DV }, 2000)
				read({ specs = DV }, 2000)
				g:written({ syncActive = false }, { kind = "programming" })
				read({ syncing = false }, 1000)
				c4.advance(70000)
			end
			for _, text in ipairs(h.says()) do
				assert.is_nil(text:find("Sync resumed", 1, true))
			end
			c4.advance(guard.CONSTANTS.COALESCE_MS)
			local line = h.last_say()
			assert.truthy(line:match("^Sync resumed 3 times after HDMI changes %(last %d+ s%)$"), line)
			local n = #h.says()
			c4.advance(guard.CONSTANTS.COALESCE_MS)
			assert.equals(n, #h.says(), "nothing to say twice")
		end)

		it("says 1 time, not 1 times", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			c4.advance(guard.CONSTANTS.COALESCE_MS)
			assert.truthy(h.last_say():match("^Sync resumed 1 time after HDMI changes"), h.last_say())
		end)
	end)

	-- Status, counters, the view and the row texts ----------------------------------------------------

	describe("status, counters and Diagnostics", function()
		it("counts each stop by the rung that classified it and keeps the last ten transitions", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			read(stopped({ specs = DV, link = "plugged" }), 2000)
			g:written({ syncActive = false }, { kind = "programming" })
			local s = g:status()
			assert.equals(2, s.counts.stops)
			assert.equals(1, s.counts.rung5)
			assert.equals(1, s.counts.rung4)
			assert.equals(1, s.counts.tries)
			assert.equals(1, s.counts.resumed)
			assert.equals(1, s.counts.confirmed)
			assert.equals(1, s.counts.releases.stop)
			assert.truthy(#s.transitions >= 4 and #s.transitions <= 10)
			local last = s.transitions[#s.transitions]
			assert.equals("HOLDING", last.from)
			assert.equals("IDLE", last.to)
			assert.equals("stop", last.why)
		end)

		it("keeps only the last ten transitions", function()
			for _ = 1, 8 do
				arm()
				g:written({ syncActive = false }, { kind = "programming" })
			end
			assert.equals(10, #g:status().transitions)
		end)

		it("remembers the last classified episode for the Sync Interruptions row", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			local s = g:status()
			assert.equals(1, s.interruptions_24h)
			assert.equals("resumed", s.last.outcome)
			assert.is_true(s.last.secs >= 4 and s.last.secs <= 9, s.last.secs)
			assert.truthy(s.last.wall)
			c4.advance(guard.CONSTANTS.EPISODES_KEEP_MS + 1)
			assert.equals(0, g:status().interruptions_24h, "the row counts a day")
		end)

		it("does not count a person's stop as an interruption", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read(stopped(), 1000)
			assert.equals(0, g:status().interruptions_24h)
		end)

		it("returns copies: a caller cannot change the guard", function()
			arm()
			local s = g:status()
			s.intent.mode = "game"
			s.counts.armed = 99
			assert.equals("video", g:status().intent.mode)
			assert.equals(1, g:status().counts.armed)
		end)

		it("describe() lists the state, the counts and the last transitions for Diagnostics (13.4)", function()
			arm()
			resync_stop({ specs = DV })
			local out = table.concat(g:describe(), "\n")
			assert.truthy(out:find("guard: HOLDING, policy evidence", 1, true))
			assert.truthy(out:find("rung 5: 1", 1, true))
			assert.truthy(out:find("IDLE -> ARMED", 1, true))
			assert.truthy(out:find("ARMED -> HOLDING", 1, true))
			g:written({ syncActive = false }, { kind = "programming" })
			assert.truthy(table.concat(g:describe(), "\n"):find("releases stop 1", 1, true))
		end)
	end)

	-- Resets ------------------------------------------------------------------------------------------

	describe("reset (3.7)", function()
		local REASONS = { "unpaired", "wiring", "offline", "refused", "driver_stop" }
		for _, why in ipairs(REASONS) do
			it("releases a hold with reason " .. why .. ": no PUT, no offer, every clock gone", function()
				arm()
				resync_stop({ link = "unplugged" })
				g:reset(why)
				local s = g:status()
				assert.equals("IDLE", s.state)
				assert.equals(why, s.reason)
				assert.is_nil(s.offer)
				assert.is_false(s.pending)
				assert.equals(1, h.count("interruption", "released"))
				assert.equals(1, h.count("keeping", false))
				assert.truthy(h.last_say(), why)
				c4.advance(guard.CONSTANTS.GIVE_UP_MS)
				assert.equals(0, #h.sent)
				assert.equals(why, g:status().reason, "no timer fired after the reset")
			end)
		end

		it("has its own words for the driver stopping, not the box's unpairing (#597)", function()
			arm()
			g:reset("driver_stop")
			assert.equals("Not resumed: the driver was stopped", h.last_say())
		end)

		it("K48: a refused token mid-hold is released refused, with no PUT afterwards", function()
			arm()
			resync_stop({ specs = DV })
			g:reset("refused")
			read(stopped({ specs = DV }), 5000)
			read(stopped({ specs = DV }), 5000)
			assert.equals(0, #h.sent)
		end)

		it("ignores the answer of a guard write sent before it", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			g:reset("unpaired")
			h.ack(1, false, "refused", "HTTP 400, box error 13")
			assert.equals("unpaired", g:status().reason)
		end)

		it("clears a pending start and an offer, and is quiet in IDLE", function()
			g:written({ mode = "video", syncActive = true }, { kind = "sync", input = 1 })
			g:reset("unpaired")
			assert.is_false(g:status().pending)
			assert.same({}, h.says())
		end)

		it("says nothing for an ARMED intent that Control4's own change ended (stop, route, room_off, policy_off)", function()
			arm()
			g:written({ syncActive = false }, { kind = "programming" })
			assert.same({}, h.says())
			arm()
			h.kind, h.key = "off", nil
			read({}, 2000)
			assert.same({}, h.says())
		end)
	end)

	-- Errors ------------------------------------------------------------------------------------------

	describe("a guard error (section 10)", function()
		it("logs, releases and never raises out of an entry point", function()
			arm()
			h.deps.log = { info = function() end, debug = function() end, warn = function() end }
			new_guard()
			arm()
			local broken = guard.new(h.deps)
			broken.model = {}
			broken._release = function() error("boom") end
			assert.has_no.errors(function()
				broken:observe(nil)
				broken:written({ syncActive = false }, {})
				broken:reset("x")
			end)
		end)

		it("a model that is not a table is ignored", function()
			arm()
			assert.has_no.errors(function()
				g:observe(nil)
				g:observe("x")
			end)
			assert.equals("ARMED", g:status().state)
		end)
	end)

	-- The rest of 3.3's table ---------------------------------------------------------------------------------

	describe("every way out of SUSPENDED and HOLDING (3.3)", function()
		local function suspended()
			arm()
			resync_stop({ link = "unplugged" })
			c4.advance(guard.CONSTANTS.HOLD_MS)
			assert.equals("SUSPENDED", g:status().state)
		end

		it("SUSPENDED: a Control4 stop clears it with no PUT, and the variable is released", function()
			suspended()
			g:written({ syncActive = false }, { kind = "programming" })
			assert.equals("stop", g:status().reason)
			assert.equals(1, h.count("interruption", "released"))
			c4.advance(guard.CONSTANTS.WAIT_MS)
			assert.equals(0, #h.sent)
		end)

		it("SUSPENDED: a new source clears it, the plan going off or none releases it", function()
			suspended()
			h.kind, h.key = "off", nil
			read(stopped({ link = "unplugged" }), 1000)
			assert.equals("room_off", g:status().reason)
		end)

		it("SUSPENDED: power save releases power and never wakes the box", function()
			suspended()
			read(stopped({ power = "powersave", mode = "powersave" }), 1000)
			assert.equals("power", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("SUSPENDED: another app's stream for BUSY_RELEASE_MS releases other_app", function()
			suspended()
			read(stopped({ bs = "busy" }), 1000)
			c4.advance(guard.CONSTANTS.BUSY_RELEASE_MS)
			assert.equals("other_app", g:status().reason)
		end)

		it("SUSPENDED: the box syncing on another input releases input_changed", function()
			suspended()
			read({ input = 2 }, 1000)
			assert.equals("input_changed", g:status().reason)
		end)

		it("SUSPENDED: a refused start releases backoff", function()
			suspended()
			read(stopped(), 1000)
			read_until_sent(stopped(), 1)
			h.ack(1, false, "refused", "HTTP 400, box error 15")
			assert.equals("backoff", g:status().reason)
			assert.equals(1, h.count("interruption", "given_up"))
		end)

		it("HOLDING: rung 6 releases person for an unexplained hold, never for an evidenced one", function()
			h.pol = "unless_stopped"
			arm()
			read({ others_used = "a" }, 2000)
			read(stopped({ others_used = "a" }), 2000)
			read(stopped({ others_used = "a" }), 1000)
			assert.equals("unexplained", g:status().cause)
			read(stopped({ others_used = "b" }), 1000)
			assert.equals("person", g:status().reason)
			assert.equals(0, #h.sent)
		end)

		it("a GIVE_UP_MS that fires while the box syncs again leaves an ARMED guard alone", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			read({}, 1000) -- a heal: ARMED, confirming
			assert.equals("ARMED", g:status().state)
			c4.advance(guard.CONSTANTS.GIVE_UP_MS)
			assert.equals("ARMED", g:status().state)
		end)

		it("the HOLD_MS of a provisional hold nobody could decide decides it by the policy", function()
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			c4.advance(guard.CONSTANTS.HOLD_MS)
			assert.equals("unexplained", g:status().reason)
			h.pol = "unless_stopped"
			arm()
			read({}, 2000)
			read(stopped(), 2000)
			c4.advance(guard.CONSTANTS.HOLD_MS)
			assert.equals("SUSPENDED", g:status().state)
			assert.is_true(g:status().interrupted)
		end)
	end)

	describe("re-entrancy: an answer or a write that comes back inside a call", function()
		it("delivers nothing half way through a read: the queue answering the guard write at once", function()
			h.deps.send = function(fields, tag, cb)
				h.sent[#h.sent + 1] = { fields = fields, tag = tag, cb = cb, at = c4.now_ms }
				cb(tag, false, nil, "not landed")
				return true
			end
			new_guard()
			arm()
			resync_stop({ specs = DV })
			local before = #h.notes
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals(1, #h.sent)
			assert.equals("HOLDING", g:status().state)
			for i = before + 1, #h.notes do
				assert.not_equals("view", h.notes[i].what, "observe stays quiet about the view")
			end
		end)

		it("tko.set calling written for the guard's own write mid-read changes nothing", function()
			h.deps.send = function(fields, tag, cb)
				h.sent[#h.sent + 1] = { fields = fields, tag = tag, cb = cb, at = c4.now_ms }
				g:written(fields, tag)
				return true
			end
			new_guard()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals("HOLDING", g:status().state)
			assert.is_false(g:status().pending)
			assert.is_true(g:status().interrupted)
		end)
	end)

	describe("the view and the probation", function()
		it("the view copies every field and replaces the mode with the intent's", function()
			local fields, tag = { mode = "game", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed(fields, tag, true)
			read({ mode = "game" })
			read({ mode = "game" }, 2000)
			local m = read(stopped({ mode = "passthrough", specs = DV }), 2000)
			local v = g:view(m)
			assert.is_true(v.syncing)
			assert.equals("game", v.mode)
			assert.equals(m.input, v.input)
			assert.equals(m.power, v.power)
			assert.equals(m.specs, v.specs)
			assert.equals("passthrough", m.mode, "the model keeps what the box said")
		end)

		it("a nil model is handed back", function()
			assert.is_nil(g:view(nil))
		end)

		it("a sync that follows a confirmed resume ends its probation after PROBATION_MS", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			c4.advance(guard.CONSTANTS.PROBATION_MS)
			read({ specs = DV })
			read(stopped({ specs = DV }), 2000)
			assert.is_true(g:status().provisional, "outside probation a stop gets the provisional hold")
		end)
	end)

	-- K50: a same-input SET_INPUT during a hold, between its enqueue and its PUT ----------------------------

	describe("K50: the carry of a same-input start over a hold", function()
		local same_input = function() return { hdmiSource = "input1", mode = "video", syncActive = true } end
		local tag = { kind = "programming", command = "Set Input" }

		-- HOLDING (classified), then the same-input start enqueued: IDLE with a pending start.
		local function window()
			arm()
			local m = resync_stop({ specs = DV })
			local fields = same_input()
			g:written(fields, tag)
			return m, fields
		end

		it("keeps the view held while the start waits for its PUT", function()
			local m = window()
			assert.equals("IDLE", g:status().state)
			assert.is_true(g:status().pending)
			local v = g:view(m)
			assert.is_true(v.syncing, "no Sync Stopped blip in the window")
			assert.equals("video", v.mode)
			assert.equals(m.input, v.input)
			assert.is_false(m.syncing, "the model itself is untouched")
			local m2 = read(stopped({ specs = DV }), 50)
			assert.is_true(g:view(m2).syncing, "a read in the window keeps the hold")
		end)

		it("ends when the start lands: ARMED shows the model itself", function()
			local _, fields = window()
			g:landed(fields, tag, true)
			assert.equals("ARMED", g:status().state)
			local m = read({}, 50)
			assert.equals(m, g:view(m))
			local m2 = stopped({})
			assert.equals(m2, g:view(m2))
		end)

		it("ends when the start did not land", function()
			local m, fields = window()
			g:landed(fields, tag, false, "refused")
			assert.is_false(g:view(m).syncing)
			assert.is_false(g:status().pending)
		end)

		it("ends when the queue refused the write", function()
			local m, fields = window()
			g:refused(fields, tag)
			assert.is_false(g:view(m).syncing)
		end)

		it("ends with a stop write, which replaces the pending start", function()
			local m = window()
			g:written({ syncActive = false }, { kind = "programming", command = "Stop Sync" })
			assert.is_false(g:view(m).syncing)
		end)

		it("ends when a pending start nobody answered is forgotten (PENDING_MAX_MS)", function()
			local m = window()
			read(stopped({ specs = DV }), guard.CONSTANTS.PENDING_MAX_MS - 1000)
			assert.is_true(g:view(m).syncing, "still pending just before the limit")
			local m2 = read(stopped({ specs = DV }), 2000)
			assert.is_false(g:view(m2).syncing)
			assert.is_false(g:status().pending)
		end)

		it("ends with a reset", function()
			local m = window()
			g:reset("reset")
			assert.is_false(g:view(m).syncing)
		end)

		it("ends when a read shows the start (the box syncs again)", function()
			window()
			local m = read({}, 50)
			assert.equals("ARMED", g:status().state)
			assert.equals(m, g:view(m))
		end)

		it("is not carried after a release from ARMED", function()
			arm()
			read({}, 2000)
			g:written(same_input(), tag)
			assert.equals("IDLE", g:status().state)
			local m = stopped({})
			assert.equals(m, g:view(m), "no hold, no carry")
		end)

		it("is not carried for a release that is not a route or a replacement", function()
			arm()
			local m = resync_stop({ specs = DV })
			g:written({ syncActive = false }, { kind = "programming", command = "Stop Sync" })
			g:written(same_input(), tag)
			assert.is_false(g:view(m).syncing, "a stop released the hold; the later start carries nothing")
		end)

		it("is not carried when a route write names a source without starting", function()
			arm()
			local m = resync_stop({ specs = DV })
			g:written({ hdmiSource = "input2" }, tag)
			assert.equals("IDLE", g:status().state)
			assert.is_false(g:status().pending)
			assert.is_false(g:view(m).syncing)
		end)

		it("a numbers-only write in the window keeps the carry", function()
			local m = window()
			g:written({ intensity = "high" }, { kind = "programming", command = "Set Intensity" })
			assert.is_true(g:view(m).syncing)
		end)
	end)

	-- The dependencies that default -------------------------------------------------------------------

	-- #602 (docs/syncbox-awake-design.md section 9, 7.5, 7.6, 16.2, 16.3 D) ----------------------------

	-- A dark sync (AF4, AF6): the box syncs and streams, the selected input reads plugged, the specs
	-- read "no signal" and videoSyncSupported is false.
	local DARK = { link = "plugged", specs = NO_SIGNAL, video_supported = false }
	local ASLEEP = { power = "powersave", mode = "powersave", syncing = false }

	local function with(base, over)
		local m = {}
		for k, v in pairs(base) do m[k] = v end
		for k, v in pairs(over or {}) do m[k] = v end
		return m
	end

	-- Control4 starts video sync on HDMI 1 and the box shows it dark: ARMED with no picture.
	local function arm_dark()
		local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
		g:written(fields, tag)
		g:landed(fields, tag, true)
		read(DARK)
	end

	-- The seat module opens a cure window with its sleep write (7.4 step 4).
	local function open_cure(len)
		h.window = { kind = "cure", input = 1, since = c4.now_ms, until_ms = c4.now_ms + (len or 20000) }
		return h.window
	end

	describe("#602 section 9: a sync that never had a picture", function()
		it("a Hue-app stop after 30 s dark is released unexplained and offered, with no interruption", function()
			arm_dark()
			assert.is_false(g:status().picture_seen)
			for _ = 1, 15 do read(DARK, 2000) end -- 30 s dark
			read(stopped(DARK), 2000)
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.is_true(s.provisional, "the missing link is no evidence: a provisional hold")
			read(stopped(DARK), 1000)
			s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("unexplained", s.reason)
			assert.truthy(s.offer)
			assert.equals(0, h.count("interruption"))
			assert.equals(0, #h.sent)
			assert.equals(0, s.counts.rung4)
		end)

		it("a stop inside the grace is still link: a start sent while the source still wakes keeps its evidence",
			function()
				arm_dark()
				read(DARK, 2000)
				read(stopped(DARK), 8000) -- 10 s after the start
				local s = g:status()
				assert.equals("HOLDING", s.state)
				assert.is_false(s.provisional)
				assert.equals("link", s.cause)
				assert.equals(1, h.count("interruption", "interrupted"))
				assert.equals(1, s.counts.rung4)
			end)

		it("the grace is LINK_GRACE_MS from the start: just before, evidence; at it, none", function()
			new_guard({ LINK_GRACE_MS = 5000 })
			arm_dark()
			read(stopped(DARK), 4999)
			assert.equals("link", g:status().cause)
			new_guard({ LINK_GRACE_MS = 5000 })
			arm_dark()
			read(stopped(DARK), 5000)
			assert.is_true(g:status().provisional)
		end)

		it("a picture seen and then lost is evidence at any age", function()
			arm()
			assert.is_true(g:status().picture_seen)
			for _ = 1, 30 do read({}, 2000) end -- 60 s with a picture
			read(DARK, 2000)                       -- the picture goes while it still syncs
			for _ = 1, 15 do read(DARK, 2000) end
			read(stopped(DARK), 2000)              -- 90 s in
			local s = g:status()
			assert.is_false(s.provisional)
			assert.equals("link", s.cause)
		end)

		it("the picture's fields alone set it, before the input reads linked (AF5)", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed(fields, tag, true)
			read({ link = "plugged" }) -- specs SDR and videoSyncSupported true, the input not linked yet
			assert.is_true(g:status().picture_seen)
			for _ = 1, 15 do read({ link = "plugged" }, 2000) end
			read(stopped({ link = "plugged" }), 2000)
			assert.equals("link", g:status().cause)
		end)

		it("reads model.picture when state.lua set it, and the link alone counts too", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			g:landed(fields, tag, true)
			read({ link = "plugged", picture = false }) -- specs SDR, but state.lua says no picture
			assert.is_false(g:status().picture_seen)
			read({ link = "linked", specs = NO_SIGNAL, video_supported = false }, 2000)
			assert.is_true(g:status().picture_seen, "the input read linked")
		end)

		it("a dark heal does not inherit picture_seen", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			h.ack(1, true)
			read(DARK, 1000) -- the resume landed on a dark input
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.is_false(s.picture_seen)
			assert.equals(c4.now_ms, s.synced_at)
			for _ = 1, 40 do read(DARK, 2000) end -- past the probation and the grace
			read(stopped(DARK), 2000)
			assert.is_true(g:status().provisional, "no evidence: the sync never had a picture since the heal")
			read(stopped(DARK), 1000)
			assert.equals("unexplained", g:status().reason)
		end)

		it("a heal with a picture sets it again", function()
			arm_dark()
			read(DARK, 2000)
			read(stopped(DARK), 2000) -- within the grace: link
			read(stopped(DARK), 1000)
			read({}, 1000) -- the box synced again by itself, with a picture
			assert.equals("ARMED", g:status().state)
			assert.is_true(g:status().picture_seen)
		end)
	end)

	describe("#602 the box's auto-sync off, and Leave it", function()
		it("a resync with linkAutoSync 0 is resumed by the guard: the box never heals it itself", function()
			arm()
			resync_stop({ specs = DV })
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals(1, #h.sent)
			assert.same({ mode = "video", syncActive = true }, h.sent[1].fields)
			h.ack(1, true)
			read({ specs = DV }, 1000)
			read({ specs = DV }, 2000)
			read({ specs = DV }, 2000)
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.is_false(s.confirming)
			assert.equals(1, s.counts.resumed)
			assert.equals(0, s.counts.healed)
			assert.equals(1, h.count("interruption", "resumed"))
		end)

		it("under Leave it a resync ends the sync: no intent, no resume", function()
			h.pol = "off"
			arm()
			assert.equals("IDLE", g:status().state)
			read({}, 2000)
			read(stopped({ specs = DV }), 2000)
			for _ = 1, 30 do read(stopped({ specs = DV }), 1000) end
			assert.equals(0, #h.sent)
			assert.equals("IDLE", g:status().state)
			assert.equals(0, h.count("interruption"))
		end)
	end)

	describe("#602 7.5: the driver's own writes", function()
		local KINDS = {
			{ "keep_awake", { hdmiActive = true } },
			{ "cure", { mode = "powersave" } },
			{ "cure", { mode = "video", syncActive = true } },
			{ "reseat", { hdmiSource = "input3" } },
			{ "input_fix", { hdmiSource = "input1" } },
			{ "plan_stop", { syncActive = false } },
		}

		it("ignores the five tag kinds in written, landed and refused, from ARMED and from a hold", function()
			for _, k in ipairs(KINDS) do
				new_guard()
				arm()
				local tag = { kind = k[1], step = "x" }
				g:written(k[2], tag)
				g:landed(k[2], tag, true)
				g:refused(k[2], tag)
				assert.equals("ARMED", g:status().state, k[1])
				assert.is_false(g:status().pending, k[1])
				resync_stop({ specs = DV })
				g:written(k[2], tag)
				g:landed(k[2], tag, false, "not landed")
				assert.equals("HOLDING", g:status().state, k[1])
			end
		end)

		it("records no pending start for a driver write that starts a sync (the cure's own start)", function()
			g:written({ mode = "video", syncActive = true }, { kind = "cure", step = "start" })
			assert.is_false(g:status().pending)
			read({})
			assert.equals("IDLE", g:status().state)
		end)

		it("names their origin driver", function()
			for kind in pairs(guard.DRIVER_KINDS) do
				assert.equals("driver", guard.origin_of({ kind = kind }), kind)
			end
			assert.equals("av", guard.origin_of({ kind = "sync" }))
			assert.equals("manual", guard.origin_of({ kind = "programming" }))
			assert.equals("follow", guard.origin_of("follow:start:video"))
		end)

		it("g:adopt('input_fix') arms in every wiring on a box that syncs, and refuses one that no longer does",
			function()
				for _, wiring in ipairs({ "in_line", "behind_receiver", "second_output" }) do
					new_guard()
					h.wiring_now = wiring
					assert.is_false(g:adopt("input_fix", model(stopped())), wiring)
					assert.equals("IDLE", g:status().state, wiring)
					assert.is_true(g:adopt("input_fix", model({})), wiring)
					local s = g:status()
					assert.equals("ARMED", s.state, wiring)
					assert.equals(1, s.intent.input, wiring)
					assert.is_true(s.picture_seen, wiring)
				end
				new_guard()
				h.kind, h.key = "none", nil
				assert.is_false(g:adopt("input_fix", model({})), "no plan names the source")
			end)

		it("adopts on the model it is given, the put-back's landing read, not the guard's last read", function()
			arm()
			read(stopped({ input = 2, link = "plugged" }), 2000) -- the button moved it: released
			assert.equals("input_changed", g:status().reason)
			assert.is_true(g:adopt("input_fix", model({})))
			assert.equals(1, g:status().intent.input)
			read({}, 2000)
			assert.equals("ARMED", g:status().state)
		end)

		it("says a release with its reason third, so the driver can leave the input_changed line out (8.2)", function()
			arm()
			read({ input = 2 }, 2000)
			local say
			for _, n in ipairs(h.notes) do
				if n.what == "say" then say = n end
			end
			assert.truthy(say.a:find("switched to another input", 1, true))
			assert.equals("input_changed", say.c)
		end)
	end)

	-- #603 (docs/syncbox-levels-design.md 3.3, 3.8, 9.2, 9.4 D): the session's levels write, two
	-- queue entries tagged { kind = "levels", part }, is the driver's sixth own kind.
	describe("#603: the levels write is the driver's", function()
		local INTENSE = { intensity = "intense" }
		local PARTS = {
			{ { brightness = 200 }, { kind = "levels", part = "brightness" } },
			{ { video = INTENSE, game = INTENSE, music = INTENSE }, { kind = "levels", part = "intensity" } },
		}

		it("is one of guard.DRIVER_KINDS, the six, with origin driver for both parts", function()
			local names = {}
			for kind, on in pairs(guard.DRIVER_KINDS) do
				if on then names[#names + 1] = kind end
			end
			table.sort(names)
			assert.same({ "cure", "input_fix", "keep_awake", "levels", "plan_stop", "reseat" }, names)
			for _, part in ipairs(PARTS) do
				assert.equals("driver", guard.origin_of(part[2]), part[2].part)
			end
		end)

		it("is ignored by written, landed and refused, from IDLE, ARMED and a hold, and notifies nothing", function()
			for _, part in ipairs(PARTS) do
				local fields, tag = part[1], part[2]
				new_guard()
				g:written(fields, tag)
				g:landed(fields, tag, true)
				assert.equals("IDLE", g:status().state, tag.part)
				assert.is_false(g:status().pending, tag.part)
				arm()
				local notes = #h.notes
				g:written(fields, tag)
				g:landed(fields, tag, true)
				g:refused(fields, tag)
				g:landed(fields, tag, false, "overridden")
				assert.equals("ARMED", g:status().state, tag.part)
				assert.is_false(g:status().pending, tag.part)
				assert.equals(notes, #h.notes, tag.part)
				resync_stop({ specs = DV })
				g:written(fields, tag)
				g:landed(fields, tag, false, "not landed")
				assert.equals("HOLDING", g:status().state, tag.part)
			end
		end)

		it("is ignored by its kind, not only by its fields: a levels tag never clears, arms or records a start", function()
			arm()
			local tag = { kind = "levels", part = "brightness" }
			g:written({ syncActive = false }, tag)
			g:written({ hdmiSource = "input2" }, tag)
			assert.equals("ARMED", g:status().state)
			g:written({ mode = "game", syncActive = true }, tag)
			assert.is_false(g:status().pending)
			assert.equals("video", g:status().intent.mode)
		end)

		it("leaves a pending start alone when it is written and lands between the start's enqueue and landing", function()
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			g:written(fields, tag)
			for _, part in ipairs(PARTS) do
				g:written(part[1], part[2])
				g:landed(part[1], part[2], true)
				g:refused(part[1], part[2])
				assert.is_true(g:status().pending, part[2].part)
			end
			g:landed(fields, tag, true)
			assert.equals("ARMED", g:status().state)
			assert.equals("av", g:status().intent.origin)
		end)

		it("does not hold a resume while it waits in the queue (gate 7), and the resume names no level", function()
			arm()
			resync_stop({ specs = DV })
			h.tgt = { video = INTENSE, game = INTENSE, music = INTENSE, brightness = 200 }
			read_until_sent(stopped({ specs = DV }), 1)
			assert.equals(1, #h.sent)
			assert.same({ mode = "video", syncActive = true }, h.sent[1].fields)
			assert.same({ kind = "guard" }, h.sent[1].tag)
		end)
	end)

	describe("#602 7.6: a cure's window", function()
		it("holds the cure's stop silently: no power release, no event, keeping true, the view held, no count",
			function()
				arm_dark()
				read(DARK, 2000)
				local before = #h.notes
				open_cure()
				local m = read(stopped(with(DARK, ASLEEP)), 1000) -- the sleep
				local s = g:status()
				assert.equals("HOLDING", s.state)
				assert.is_true(s.provisional)
				assert.is_false(s.interrupted)
				assert.is_true(s.keeping)
				assert.equals("open", s.cure)
				assert.is_nil(s.sync_text)
				assert.is_nil(s.status_text)
				assert.is_true(g:view(m).syncing, "the view holds the sync")
				assert.equals("video", g:view(m).mode)
				for _ = 1, 4 do read(stopped(with(DARK, ASLEEP)), 1000) end -- asleep 4 s and more
				read(stopped(DARK), 1000) -- awake in passthrough after the wake
				read(stopped(DARK), 1000)
				s = g:status()
				assert.equals("HOLDING", s.state)
				assert.equals(0, #h.sent, "no resume: the cure's own start is the resume")
				assert.equals(0, h.count("interruption"))
				assert.equals(0, h.count("say"))
				assert.equals(0, h.count("keeping", false))
				assert.equals(0, s.counts.stops)
				assert.equals(0, #g.stops, "nothing for the storm")
				assert.equals(0, #g.try_times, "nothing for the budget")
				assert.is_nil(s.counts.releases.power)
				-- The cure's start lands: a heal that is not counted.
				read({}, 1000)
				s = g:status()
				assert.equals("ARMED", s.state)
				assert.is_nil(s.cure)
				assert.equals(0, s.counts.healed)
				assert.equals(1, s.counts.cure_back)
				assert.is_true(s.picture_seen)
				assert.equals(c4.now_ms, s.synced_at, "synced_at restarts with that read")
				read({}, 2000)
				read({}, 2000)
				assert.is_false(g:status().confirming)
				assert.equals(0, h.count("interruption"), "no Sync Interrupted, no Sync Resumed")
				for i = before + 1, #h.notes do
					assert.is_true(h.notes[i].what ~= "say" and h.notes[i].what ~= "interruption")
				end
			end)

		it("a box that syncs again on its own inside the window is the same uncounted heal (W2's auto-sync, AF16)",
			function()
				arm_dark()
				open_cure()
				read(stopped(with(DARK, ASLEEP)), 1000)
				read(DARK, 6000) -- syncing again, still dark
				local s = g:status()
				assert.equals("ARMED", s.state)
				assert.is_false(s.picture_seen)
				assert.equals(0, s.counts.healed)
				assert.equals(0, s.counts.resumed)
			end)

		it("changes nothing while the box still syncs inside the window, or while the guard is IDLE", function()
			arm_dark()
			open_cure()
			read(DARK, 500) -- the sleep not taken yet
			assert.equals("ARMED", g:status().state)
			assert.is_nil(g:status().cure)
			h = new_harness()
			new_guard()
			open_cure()
			read(stopped(ASLEEP), 1000)
			assert.equals("IDLE", g:status().state)
			assert.equals(0, #h.notes)
		end)

		it("closing with no sync: a stop with evidence cure, Sync Interrupted, one resume at once", function()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			for _ = 1, 10 do read(stopped(with(DARK, ASLEEP)), 1000) end
			for _ = 1, 8 do read(stopped(DARK), 1000) end -- awake, the start lost (AF11)
			assert.equals(0, #h.sent)
			assert.equals("open", g:status().cure)
			h.window = nil -- the seat module's window closed at 20 s
			read(stopped(DARK), 1000)
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.is_false(s.provisional)
			assert.equals("cure", s.cause)
			assert.is_true(s.interrupted)
			assert.equals(1, h.count("interruption", "interrupted"))
			assert.equals(1, #h.sent, "the resume goes at once: no stable window, no picture gate")
			assert.same({ mode = "video", syncActive = true }, h.sent[1].fields)
			assert.equals(1, #g.try_times, "a try in its budget")
			assert.equals(0, #g.stops, "not a storm's stop")
			assert.equals(1, s.counts.cure_closed)
			assert.truthy(s.sync_text:find("picture repair", 1, true))
			assert.equals("closed", s.cure)
		end)

		it("closing with no sync, the resume not landing: SUSPENDED and keeping false (the hold ran out)", function()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			for _ = 1, 19 do read(stopped(DARK), 1000) end
			h.window = nil
			read(stopped(DARK), 1000)
			assert.equals(1, #h.sent)
			h.ack(1, false, "not landed")
			local s = g:status()
			assert.equals("SUSPENDED", s.state)
			assert.is_false(s.keeping)
			assert.equals(1, h.count("keeping", false))
			assert.is_nil(s.cure)
		end)

		it("closing with no sync, the resume landing: ARMED again and Sync Resumed", function()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			for _ = 1, 19 do read(stopped(DARK), 1000) end
			h.window = nil
			read(stopped(DARK), 1000)
			h.ack(1, true)
			read(DARK, 1000)
			read(DARK, 2000)
			read(DARK, 2000)
			local s = g:status()
			assert.equals("ARMED", s.state)
			assert.is_false(s.interrupted)
			assert.equals(1, h.count("interruption", "resumed"))
			assert.equals(1, s.counts.resumed)
			assert.equals(0, #g.try_times, "a confirmed resume is off the budget")
			assert.is_nil(s.cure)
		end)

		it("a box still asleep at the close keeps rung 0 off until it wakes, then the resume goes at once", function()
			arm_dark()
			open_cure()
			for _ = 1, 20 do read(stopped(with(DARK, ASLEEP)), 1000) end -- the cure's wake lost
			h.window = nil
			read(stopped(with(DARK, ASLEEP)), 1000)
			local s = g:status()
			assert.equals("HOLDING", s.state)
			assert.equals("power", s.blocking_id)
			assert.equals(0, #h.sent)
			for _ = 1, 5 do read(stopped(with(DARK, ASLEEP)), 1000) end
			assert.equals("HOLDING", g:status().state, "no power release inside CURE_WAIT_MS")
			read(stopped(DARK), 1000) -- keep-awake's cure wake landed
			assert.equals(1, #h.sent)
		end)

		it("rung 0 applies again CURE_WAIT_MS after the close: a box that stays asleep releases power", function()
			arm_dark()
			open_cure()
			for _ = 1, 20 do read(stopped(with(DARK, ASLEEP)), 1000) end -- the window closes at 20 s
			assert.equals("closed", g:status().cure)
			for _ = 1, 14 do read(stopped(with(DARK, ASLEEP)), 1000) end
			assert.equals("HOLDING", g:status().state)
			c4.advance(1000) -- CURE_WAIT_MS after the close, no read
			assert.equals("SUSPENDED", g:status().state, "the hold ran out with the wait")
			assert.is_false(g:status().keeping)
			assert.is_nil(g:status().cure)
			read(stopped(with(DARK, ASLEEP)), 1000)
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("power", s.reason)
			assert.equals(0, #h.sent)
		end)

		it("a window that closes early leaves the rest of HOLD_MS, counted from the cure's sleep", function()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			for _ = 1, 6 do read(stopped(DARK), 1000) end
			h.window = nil -- the seat module ended the try at 7 s
			read(stopped(DARK), 1000)
			assert.equals(1, #h.sent)
			h.ack(1, false, "not landed")
			assert.equals("HOLDING", g:status().state, "12 s of the hold are left")
			c4.advance(11000)
			assert.equals("HOLDING", g:status().state)
			c4.advance(1000)
			assert.equals("SUSPENDED", g:status().state, "HOLD_MS from the cure's sleep")
		end)

		it("a window whose until_ms passes with no read closes by the timer", function()
			arm_dark()
			open_cure(20000)
			read(stopped(with(DARK, ASLEEP)), 1000)
			c4.advance(19000) -- the box silent
			local s = g:status()
			assert.equals("closed", s.cure)
			assert.is_true(s.interrupted)
			assert.equals(1, h.count("interruption", "interrupted"))
			assert.equals(0, #h.sent)
			read(stopped(DARK), 1000)
			assert.equals(1, #h.sent, "the resume at the first read that shows the box awake")
		end)

		it("takes CURE_WINDOW_MS from the first sight for a window that names no until_ms", function()
			arm_dark()
			h.window = { kind = "cure", input = 1 }
			read(stopped(with(DARK, ASLEEP)), 1000)
			assert.equals("open", g:status().cure)
			c4.advance(19999)
			assert.equals("open", g:status().cure)
			c4.advance(1)
			assert.equals("closed", g:status().cure)
		end)

		it("a Control4 stop or Room Off inside the window releases quietly, as from ARMED", function()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			g:written({ syncActive = false }, { kind = "off" })
			local s = g:status()
			assert.equals("IDLE", s.state)
			assert.equals("stop", s.reason)
			assert.equals(0, h.count("say"))
			assert.equals(0, h.count("interruption"))
			assert.is_nil(s.cure)
			new_guard()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			h.kind, h.key = "off", nil
			read(stopped(with(DARK, ASLEEP)), 1000)
			assert.equals("room_off", g:status().reason)
			assert.equals(0, h.count("say"))
		end)

		it("another input as the window closes is rung 2's: released input_changed, no Sync Interrupted", function()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			read(stopped(DARK), 3000)
			h.window = nil
			read(stopped(with(DARK, { input = 2 })), 1000) -- an input switching setting came back on
			assert.equals("input_changed", g:status().reason)
			assert.equals(0, h.count("interruption"))
			assert.equals(0, #h.sent)
		end)

		it("from SUSPENDED (the offered click): nothing resumes inside the window, SUSPENDED goes on after", function()
			arm()
			resync_stop({ specs = DV })
			read(stopped(DARK), 1000)
			c4.advance(guard.CONSTANTS.HOLD_MS) -- the hold ran out: SUSPENDED
			assert.equals("SUSPENDED", g:status().state)
			local sent = #h.sent
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			assert.equals("SUSPENDED", g:status().state)
			assert.equals("open", g:status().cure)
			for _ = 1, 6 do read(stopped(DARK), 1000) end
			assert.equals(sent, #h.sent, "the cure's own start is the resume")
			assert.is_nil(g:status().counts.releases.power, "no power release inside the window")
			read(DARK, 1000) -- the click's cure brought it back
			assert.equals("ARMED", g:status().state)
		end)

		it("a seat_window that raises is no window, and is logged", function()
			arm_dark()
			h.window_error = true
			read(stopped(with(DARK, ASLEEP)), 2000)
			assert.equals("power", g:status().reason, "rung 0 as before #602")
			assert.truthy(table.concat(lines, "\n"):find("seat_window() failed", 1, true))
		end)

		it("without a seat_window dependency nothing changes", function()
			h.deps.seat_window = nil
			new_guard()
			arm()
			read({}, 2000)
			read(stopped({ power = "powersave", mode = "powersave" }), 2000)
			assert.equals("power", g:status().reason)
		end)

		it("Diagnostics count the cures", function()
			arm_dark()
			open_cure()
			read(stopped(with(DARK, ASLEEP)), 1000)
			read(DARK, 5000)
			assert.truthy(table.concat(g:describe(), "\n"):find("cures held 1 (back 1, closed with no sync 0)", 1, true))
		end)
	end)

	describe("#602 7.6: a re-seat's window", function()
		local function open_reseat()
			h.window = { kind = "reseat", input = 1, away = 3, back = 1, until_ms = c4.now_ms + 15000 }
		end

		it("rung 2 accepts the away and back inputs; any other input still releases", function()
			arm()
			open_reseat()
			read({ input = 3, link = "unplugged" }, 2000) -- the box keeps syncing on the away input (SB39)
			assert.equals("ARMED", g:status().state)
			read({ input = 1 }, 2000)
			assert.equals("ARMED", g:status().state)
			assert.equals(1, g:status().intent.input, "the intent's input never follows the away input")
			read({ input = 2 }, 2000)
			assert.equals("input_changed", g:status().reason)
		end)

		it("without the window the away input releases input_changed, as before", function()
			arm()
			read({ input = 3 }, 2000)
			assert.equals("input_changed", g:status().reason)
		end)

		it("a stop inside it is evidence reseat: classified, not a storm's stop, gate 4 waits for the back input",
			function()
				arm()
				open_reseat()
				read({}, 2000)
				read(stopped({ input = 3, link = "unplugged" }), 1000)
				local s = g:status()
				assert.equals("HOLDING", s.state)
				assert.equals("reseat", s.cause)
				assert.equals(0, #g.stops)
				assert.equals(1, s.counts.reseat)
				read(stopped({ input = 3, link = "unplugged" }), 1000)
				assert.equals(4, g:status().blocking_gate)
				read_until_sent(stopped({ input = 1 }), 1)
				assert.equals(1, #h.sent)
				assert.equals(0, #g.try_times, "its resume is no try of the budget's")
			end)
	end)

	describe("#602 7.6: an input fix's window changes nothing in the guard", function()
		it("rung 2 still releases a move, the put-back's adopt arms it again", function()
			arm()
			h.window = { kind = "input_fix", input = 1, until_ms = c4.now_ms + 5000 }
			read({ input = 2 }, 2000)
			assert.equals("input_changed", g:status().reason)
		end)
	end)

	describe("defaults", function()
		it("takes the time and the timers from C4 when not given", function()
			local own = guard.new({ policy = function() return "evidence" end, send = function() return true end })
			assert.equals(c4.now_ms, own.now())
			local fired = false
			own.after(10, function() fired = true end)
			c4.advance(10)
			assert.is_true(fired)
		end)

		it("works with only the send dependency", function()
			local own = guard.new({ send = function() return true end })
			local fields, tag = { mode = "video", syncActive = true }, { kind = "sync", input = 1 }
			own:written(fields, tag)
			own:landed(fields, tag, true)
			own:observe(model({}))
			assert.equals("ARMED", own:status().state)
			assert.equals("evidence", own:status().policy)
		end)
	end)
end)
