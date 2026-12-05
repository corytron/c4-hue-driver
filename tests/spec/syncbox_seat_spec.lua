-- syncbox/seat.lua (#602, docs/syncbox-awake-design.md): a sync with no picture (6.1 to 6.4), the
-- seat record and the start recipes (5.2, 5.3), the remedy's sequence (since 2026-12-05, AD13: the
-- re-seat, then the cure if there is still no picture) with its gates, aborts, folds and bounds (7.2
-- to 7.6), Fix Sync Picture (7.7), the input put-back (8.2) and the plan stop (8.4), as 16.3 lists for
-- agent C. The module runs on the fake clock of tests/helpers/fake_c4.lua (c4.advance fires its
-- timers), with stand-ins for the driver's dependencies (16.2); the reads are models as
-- syncbox/state.lua builds them. Placeholders only: box 0A1B2C3D4E5F, Living Room, Apple TV.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local NIL = {} -- a model field the box does not report

local SDR = { text = "3840 x 2160 @ 60000 - SDR", w = 3840, h = 2160, hz = 60, range = "sdr", none = false }
local NO_SIGNAL = { text = "0 x 0 @ 0 - SDR", w = 0, h = 0, hz = 0, range = "sdr", none = true }
local BOX = "0A1B2C3D4E5F"

-- A read: the box awake, syncing video on HDMI 1 with a picture; input 1 linked, input 2 plugged,
-- inputs 3 and 4 unplugged; the output linked; the bridge streaming. Shortcuts: st (input statuses
-- by number), out (the output's status), bs (bridge.state); NIL removes a field.
local function model(over)
	over = over or {}
	local st = over.st or {}
	local m = {
		id = BOX, model = "HSB2", power = "on", mode = "video", syncing = true, input = 1, last_sync_mode = "video",
		intensity = "high", brightness = 100, area = "area-1",
		inputs = {
			{ n = 1, name = "Receiver", status = st[1] or "linked" },
			{ n = 2, name = "Console", status = st[2] or "plugged" },
			{ n = 3, name = "HDMI 3", status = st[3] or "unplugged" },
			{ n = 4, name = "HDMI 4", status = st[4] or "unplugged" },
		},
		output = { status = over.out or "linked" },
		specs = SDR, video_supported = true,
		bridge = { state = over.bs or "streaming" },
	}
	for k, v in pairs(over) do
		if k ~= "st" and k ~= "out" and k ~= "bs" then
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

-- Merges presets: later ones win, input statuses merged.
local function with(...)
	local out = { st = {} }
	for _, t in ipairs({ ... }) do
		for k, v in pairs(t) do
			if k == "st" then
				for n, s in pairs(v) do
					out.st[n] = s
				end
			else
				out[k] = v
			end
		end
	end
	return out
end

local function on(n)
	return { input = n }
end
-- No signal on the selected input while syncing (AF4, AF6): specs 0 x 0, the flag false, plugged.
local function dark(n)
	n = n or 1
	return { input = n, specs = NO_SIGNAL, video_supported = false, st = { [n] = "plugged" } }
end
local ASLEEP = { power = "powersave", mode = "powersave", syncing = false, specs = NO_SIGNAL, video_supported = false }
local PASS = { mode = "passthrough", syncing = false }
local PASS_DARK = { mode = "passthrough", syncing = false, specs = NO_SIGNAL, video_supported = false }

describe("syncbox/seat.lua (#602)", function()
	local seat, c4, h, s, lines
	-- The inputs with a Composer connection a new harness starts with. The cure's own blocks connect
	-- HDMI 3 and 4, so no input is free to re-seat through and the sequence starts at the cure (7.3,
	-- 7.4 step 5): those blocks test the cure's steps as they stand.
	local default_bound = {}

	local function new_harness()
		local hs = {
			sent = {}, notes = {}, hurries = {}, store = {}, cancels = {}, resumes = {}, adopts = {}, soons = {}, drops = {},
			wiring_now = "second_output", target_n = 1, bound_set = default_bound, watch_now = "watching",
			plan_now = "sync",
			word = "start", gated_now = false, pending_now = false, guard_state = "ARMED", confirming = false,
			cancel_result = false, send_result = true, box = BOX, last = nil,
		}
		hs.deps = {
			now = function() return c4.now_ms end,
			after = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
			log = log,
			persist_get = function(k) return hs.store[k] end,
			persist_set = function(k, v) hs.store[k] = v; hs.persists = (hs.persists or 0) + 1 end,
			box_id = function() return hs.box end,
			send = function(fields, tag, cb, opts)
				if hs.send_error then error("send broke") end
				hs.sent[#hs.sent + 1] = { fields = fields, tag = tag, cb = cb, opts = opts, at = c4.now_ms }
				return hs.send_result
			end,
			cancel = function(kind) hs.cancels[#hs.cancels + 1] = kind; return hs.cancel_result end,
			drop = function(kind) hs.drops[#hs.drops + 1] = kind; return 1 end,
			takeover = function() return hs.take_now == true end,
			hurry = function(ms) hs.hurries[#hs.hurries + 1] = ms or false end,
			gated = function() return hs.gated_now end,
			wiring = function() return hs.wiring_now end,
			target = function()
				if hs.target_error then error("target broke") end
				return hs.target_n
			end,
			bound = function() return hs.bound_set end,
			watching = function() return hs.watch_now end,
			plan = function() return hs.plan_now end,
			last_word = function() return hs.word end,
			resume = function(done)
				hs.resumes[#hs.resumes + 1] = done
				return hs.resume_result ~= false, hs.resume_why
			end,
			pending_input = function() return hs.pending_now end,
			guard = function() return hs.guard_state, hs.confirming, "sync", "av" end,
			adopt = function(origin) hs.adopts[#hs.adopts + 1] = origin end,
			names = function() return { box = "Living Room Sync Box", room = "Living Room", source = "Apple TV" } end,
			notify = function(what, a, b) hs.notes[#hs.notes + 1] = { what = what, a = a, b = b, at = c4.now_ms } end,
		}
		-- The queue's answer to write i (default the last): ok, or why it did not land.
		function hs.ack(i, ok, why, m)
			local w = hs.sent[i or #hs.sent]
			w.cb(w.tag, ok ~= false, m or hs.last, why)
		end
		function hs.says()
			local out = {}
			for _, n in ipairs(hs.notes) do
				if n.what == "say" then out[#out + 1] = n.a end
			end
			return out
		end
		function hs.last_say()
			local t = hs.says()
			return t[#t]
		end
		-- The writes of a tag kind (and step), in order.
		function hs.of(kind, step)
			local out = {}
			for _, w in ipairs(hs.sent) do
				if type(w.tag) == "table" and w.tag.kind == kind and (step == nil or w.tag.step == step) then
					out[#out + 1] = w
				end
			end
			return out
		end
		function hs.steps()
			local out = {}
			for _, w in ipairs(hs.sent) do
				out[#out + 1] = type(w.tag) == "table" and (tostring(w.tag.kind) .. (w.tag.step and (":" .. w.tag.step)
					or "")) or tostring(w.tag)
			end
			return out
		end
		return hs
	end

	local function new_seat(constants)
		h.deps.constants = constants
		s = seat.new(h.deps)
		return s
	end

	-- One good read, `dt` ms after the last thing that happened.
	local function read(over, dt)
		if dt then c4.advance(dt) end
		local m = model(over)
		h.last = m
		s:observe(m)
		return m
	end

	-- Reads every `step` ms for `ms` ms (the first one at once).
	local function reads(over, ms, step)
		step = step or 2000
		local t = 0
		read(over)
		while t < ms do
			read(over, step)
			t = t + step
		end
	end

	-- The baseline: two good reads, nothing acted on (4.7).
	local function baseline(over)
		read(over or {})
		read(over or {}, 1000)
	end

	-- The box slept on input `a` and woke there, then went to input `b` (5.3): b is at risk.
	local function woke_elsewhere(a, b, over)
		read(with(on(a), PASS))
		read(with(on(a), ASLEEP), 2000)
		read(with(on(a), PASS), 2000)
		if b then
			read(with(dark(b), over or {}), 2000)
		end
	end

	-- A dark sync on HDMI 1 for 20 s, read every 2 s: the verdict, and the cure's sleep.
	local function dark_verdict(n)
		reads(dark(n or 1), 20000)
	end

	-- After the cure's sleep: a read that shows it asleep, 3 s, the wake, the read that shows it awake,
	-- 2 s, the start.
	local function cure_through_start(n)
		n = n or 1
		read(with(on(n), ASLEEP), 1000)
		c4.advance(3000)
		read(with(on(n), PASS_DARK), 1000)
		read(with(on(n), PASS_DARK), 1000)
		read(with(on(n), PASS_DARK), 1000)
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4 = fake.install_c4()
		package.loaded["syncbox.seat"] = nil
		seat = require("syncbox.seat")
		h = new_harness()
		new_seat()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
		default_bound = {}
	end)

	-- No input free to re-seat through: the sequence is the cure alone (7.4 step 5).
	local function no_away()
		default_bound = { [3] = true, [4] = true }
		h.bound_set = default_bound
	end

	-- 16.2: the constants and the shape --------------------------------------------------------------

	describe("the constants and the shape (16.2)", function()
		it("keeps 16.2's constants and switches", function()
			local c = seat.C
			assert.equals(20000, c.NO_PICTURE_MS)
			assert.equals(10000, c.NO_PICTURE_AT_RISK_MS)
			assert.equals(5, c.NO_PICTURE_READS)
			assert.equals(3000, c.CURE_SLEEP_MS)
			assert.equals(5000, c.CURE_STEP_MS)
			assert.equals(2000, c.CURE_START_MS)
			assert.equals(15000, c.CURE_WAIT_MS)
			assert.equals(20000, c.CURE_WINDOW_MS)
			assert.is_nil(c.CURE_SINK_MS, "the cure watch is withdrawn (AD13)")
			assert.equals(1000, c.RESEAT_AWAY_MS)
			assert.equals(10000, c.RESEAT_WAIT_MS, "the cure 10 s after the box is back (7.4 step 4)")
			assert.equals(2, c.REMEDY_TRIES)
			assert.equals(30000, c.REMEDY_GAP_MS)
			assert.equals(6, c.REMEDY_BUDGET)
			assert.equals(3600000, c.REMEDY_BUDGET_WINDOW_MS)
			assert.equals(1000, c.INPUT_CONFIRM_MS)
			assert.equals(3, c.FIGHT_MAX)
			assert.equals(60000, c.FIGHT_WINDOW_MS)
			assert.equals(1000, c.PLAN_STOP_CONFIRM_MS)
			assert.equals(1000, c.HURRY_MS)
			assert.equals("SR0", seat.RECIPE)
			assert.is_false(seat.SEAT_AT_REST)
			assert.is_nil(seat.REMEDY, "the remedy is the sequence (AD13)")
		end)

		it("offers every entry point of 16.2 and sends nothing without a read", function()
			for _, name in ipairs({ "contact", "observe", "at_risk", "slept_on", "start_plan", "remedy_now", "fold",
				"window", "view", "selected", "status", "reset" }) do
				assert.equals("function", type(s[name]), name)
			end
			assert.is_nil(s.clear_cure_watch, "withdrawn with the cure watch (AD13)")
			assert.is_nil(s:window())
			local st = s:status()
			assert.is_false(st.dark)
			assert.is_false(st.manual)
			assert.is_nil(st.offers)
			assert.is_nil(st.cure_watch)
			assert.equals(0, #h.sent)
		end)

		it("never raises on a dependency that fails, and keeps reading", function()
			h.target_error = true
			assert.has_no.errors(function()
				baseline(dark(1))
				reads(dark(1), 20000)
			end)
			h.target_error = false
			h.send_error = true
			assert.has_no.errors(function() read(dark(1), 2000) end)
			h.send_error = false
			assert.has_no.errors(function() s:observe("not a model") end)
			assert.same({ "a", nil }, { s:start_plan("a", nil) })
		end)
	end)

	-- 6.1: the definition ----------------------------------------------------------------------------

	describe("a dark read (6.1)", function()
		before_each(function()
			h.guard_state = "IDLE" -- no remedy: only the verdict is looked at
		end)

		local function verdict_after(over)
			reads(over, 20000)
			return s:status()
		end

		it("is judged on 20 s of dark reads: syncing video, streaming, on Control4's input, plugged, no signal", function()
			local st = verdict_after(dark(1))
			assert.is_true(st.dark)
			-- Not repaired by itself (the guard IDLE, 7.2): Status names Fix Sync Picture (6.4).
			assert.equals("no picture on HDMI 1 (no signal while syncing; Fix Sync Picture repairs it)", st.note)
		end)

		it("is judged in game mode too", function()
			assert.is_true(verdict_after(with(dark(1), { mode = "game", last_sync_mode = "game" })).dark)
		end)

		it("is never judged in music mode, or when not syncing (clause 1)", function()
			assert.is_false(verdict_after(with(dark(1), { mode = "music", last_sync_mode = "music" })).dark)
			assert.is_false(verdict_after(with(dark(1), { mode = "passthrough", syncing = false })).dark)
		end)

		it("is never judged unless the bridge streams (clause 2)", function()
			assert.is_false(verdict_after(with(dark(1), { bs = "busy" })).dark)
			assert.is_false(verdict_after(with(dark(1), { bs = "connected" })).dark)
		end)

		it("is never judged on another input than Control4's (clause 3: the wired-input case)", function()
			assert.is_false(verdict_after(dark(2)).dark)
		end)

		it("without a target, is judged on the input the sync started on", function()
			h.target_n = nil
			assert.is_true(verdict_after(dark(2)).dark)
		end)

		it("gives no verdict for an input that reads unknown or nothing (clause 4)", function()
			assert.is_false(verdict_after(with(dark(1), { st = { [1] = "unknown" } })).dark)
			assert.is_false(verdict_after(with(dark(1), { st = { [1] = "linked" } })).dark)
		end)

		it("needs the specs reported and 'no signal' (clause 5), and the flag not true (clause 6)", function()
			assert.is_false(verdict_after(with(dark(1), { specs = NIL })).dark)
			assert.is_false(verdict_after(with(dark(1), { specs = SDR })).dark)
			assert.is_false(verdict_after(with(dark(1), { video_supported = true })).dark)
		end)

		it("ignores the output on a second output, and needs it linked or not reported in line (clause 7)", function()
			assert.is_true(verdict_after(with(dark(1), { out = "plugged" })).dark)
			h.wiring_now = "in_line"
			s:reset("wiring")
			assert.is_true(verdict_after(with(dark(1), { out = NIL })).dark)
			s:reset("wiring")
			local st = verdict_after(with(dark(1), { out = "plugged" }))
			assert.is_false(st.dark)
			assert.equals("no picture (the TV or receiver is off)", st.note)
		end)

		it("reports an unplugged input as legitimate, with no remedy (6.3)", function()
			h.guard_state = "ARMED"
			local st = verdict_after(with(dark(1), { st = { [1] = "unplugged" } }))
			assert.is_false(st.dark)
			assert.equals("no picture on HDMI 1 (no cable or the source is off)", st.note)
			assert.equals(0, #h.sent)
		end)
	end)

	-- 6.2: the debounce ------------------------------------------------------------------------------

	describe("the debounce (6.2)", function()
		before_each(function()
			h.guard_state = "IDLE"
		end)

		it("needs NO_PICTURE_MS of dark reads", function()
			reads(dark(1), 18000)
			assert.is_false(s:status().dark)
			read(dark(1), 2000)
			assert.is_true(s:status().dark)
		end)

		it("needs NO_PICTURE_READS reads as well", function()
			read(dark(1))
			read(dark(1), 10000)
			read(dark(1), 10000)
			read(dark(1), 10000)
			assert.is_false(s:status().dark)
			read(dark(1), 10000)
			assert.is_true(s:status().dark)
		end)

		it("starts again at any read that is not dark", function()
			reads(dark(1), 14000)
			read({}, 2000)
			reads(dark(1), 14000)
			assert.is_false(s:status().dark)
			reads(dark(1), 6000)
			assert.is_true(s:status().dark)
		end)

		it("starts again after a Control4 input write", function()
			reads(dark(1), 14000)
			h.pending_now = true
			read(dark(1), 2000)
			h.pending_now = false
			reads(dark(1), 14000)
			assert.is_false(s:status().dark)
		end)

		it("ends the verdict at one read with a picture", function()
			reads(dark(1), 20000)
			assert.is_true(s:status().dark)
			read({}, 2000)
			assert.is_false(s:status().dark)
			assert.is_nil(s:status().note)
		end)

		it("uses NO_PICTURE_AT_RISK_MS on an input at risk (5.3)", function()
			woke_elsewhere(2, 1)
			assert.is_true(s:at_risk(1))
			reads(dark(1), 8000)
			assert.is_false(s:status().dark)
			read(dark(1), 2000)
			assert.is_true(s:status().dark)
		end)
	end)

	-- 5.3: the seat record ---------------------------------------------------------------------------

	describe("the seat record (5.3)", function()
		it("records slept_on from the last awake read, and persists it with awake_on per box id", function()
			read(with(on(2), PASS))
			assert.is_nil(s:slept_on())
			read(with(on(2), ASLEEP), 2000)
			assert.equals(2, s:slept_on())
			local rec = h.store[seat.KEY]
			assert.equals(BOX, rec.box_id)
			assert.equals(2, rec.slept_on)
		end)

		it("does not count an input selected while asleep (AF17)", function()
			read(with(on(2), PASS))
			read(with(on(2), ASLEEP), 2000)
			read(with(on(1), ASLEEP), 2000) -- hdmiSource input1 while asleep: the box reads 1, still asleep
			assert.equals(2, s:slept_on())
			assert.is_true(s:at_risk(1))
			read(with(on(1), PASS_DARK), 2000) -- woken on 1
			assert.is_true(s:at_risk(1))
		end)

		it("keeps B at risk through switching to it once, twice, or away and back (AF18, AF19)", function()
			woke_elsewhere(2, 1)
			assert.is_true(s:at_risk(1))
			read(with(dark(3)), 2000)
			read(with(dark(1)), 2000)
			assert.is_true(s:at_risk(1))
			read(with(dark(2)), 2000)
			read(with(dark(1)), 2000)
			assert.is_true(s:at_risk(1))
		end)

		it("counts a box that woke on B, left it and came back as at risk (U1)", function()
			read(with(on(1), PASS))
			read(with(on(1), ASLEEP), 2000)
			read(with(on(1), PASS_DARK), 2000) -- woke on 1, no signal yet
			assert.is_false(s:at_risk(1))
			read(with(on(2), PASS), 2000)
			read(with(on(1), PASS_DARK), 2000)
			assert.is_true(s:at_risk(1))
		end)

		it("ends the risk at a picture on B, and at the next sleep", function()
			woke_elsewhere(2, 1)
			read(on(1), 2000) -- a picture on 1
			assert.is_false(s:at_risk(1))
			woke_elsewhere(2, 1)
			assert.is_true(s:at_risk(1))
			read(with(on(1), ASLEEP), 2000)
			read(with(on(1), PASS_DARK), 2000) -- slept on 1, woke on 1
			assert.is_false(s:at_risk(1))
		end)

		it("is kept across a restart (awake_on persisted)", function()
			read(with(on(2), PASS))
			read(with(on(2), PASS), 2000)
			s = seat.new(h.deps) -- the driver restarts; the box sleeps meanwhile; another input selected
			read(with(on(1), ASLEEP))
			assert.equals(2, s:slept_on())
		end)

		it("takes the asleep read's input only with no record for the box", function()
			read(with(on(3), ASLEEP))
			assert.equals(3, s:slept_on())
		end)

		it("never applies another box's record (AC16, AC29)", function()
			h.store[seat.KEY] = { v = 1, box_id = "FFFFFFFFFFFF", known = true, slept_on = 4, awake_on = 4 }
			read(with(on(3), ASLEEP))
			assert.equals(3, s:slept_on())
			assert.equals(BOX, h.store[seat.KEY].box_id)
		end)

		it("is reset by a wiring change (AC20)", function()
			read(with(on(2), PASS))
			read(with(on(2), ASLEEP), 2000)
			s:reset("wiring")
			assert.is_nil(s:slept_on())
			read(with(on(3), ASLEEP), 2000)
			assert.equals(3, s:slept_on())
		end)
	end)

	-- 5.2: start_plan --------------------------------------------------------------------------------

	describe("start_plan (5.2, 5.3)", function()
		it("passes a start on the box's own input, not at risk, through unchanged", function()
			read(with(on(1), PASS))
			local f, after = s:start_plan({ mode = "video", syncActive = true }, h.last)
			assert.same({ mode = "video", syncActive = true }, f)
			assert.is_nil(after)
		end)

		it("passes a start to another input that had a picture since the wake through, with its input", function()
			woke_elsewhere(1)
			read(with(on(1), PASS), 2000) -- a picture on 1 since the wake
			read(with(on(2), PASS), 2000)
			local f, after = s:start_plan({ hdmiSource = "input1", mode = "video", syncActive = true }, h.last)
			assert.same({ hdmiSource = "input1", mode = "video", syncActive = true }, f)
			assert.is_nil(after)
		end)

		it("drops the selection of the input an asleep box reads and slept on (no hdmiSource with the wake)", function()
			read(with(on(1), PASS))
			read(with(on(1), ASLEEP), 2000)
			local f, after = s:start_plan({ hdmiActive = true, hdmiSource = "input1", mode = "video", syncActive = true },
				h.last)
			assert.same({ hdmiActive = true, mode = "video", syncActive = true }, f)
			assert.is_nil(after)
		end)

		it("plans SR0 for a box asleep on another input: the start as today, the cure after", function()
			read(with(on(2), PASS))
			read(with(on(2), ASLEEP), 2000)
			local fields = { hdmiActive = true, hdmiSource = "input1", mode = "video", syncActive = true }
			local f, after = s:start_plan(fields, h.last)
			assert.same(fields, f)
			assert.equals("cure", after)
		end)

		it("plans SR0 for an awake box whose target is at risk", function()
			woke_elsewhere(2)
			local _, after = s:start_plan({ hdmiSource = "input1", mode = "video", syncActive = true }, h.last)
			assert.equals("cure", after)
		end)

		it("plans nothing automatic for a music start into an input at risk (AC113)", function()
			woke_elsewhere(2)
			h.watch_now, h.wiring_now = "watching", "behind_receiver"
			local _, after = s:start_plan({ hdmiSource = "input1", mode = "music", syncActive = true }, h.last)
			assert.is_nil(after)
			read(with(dark(1), { mode = "music", last_sync_mode = "music" }), 2000)
			local st = s:status()
			assert.equals("HDMI 1 may have no signal (the box woke on HDMI 2): Fix Sync Picture repairs it", st.note)
			assert.is_not_nil(st.attention)
			assert.equals(0, #h.sent, "nothing automatic")
		end)

		it("passes a write that starts no sync through, dropping only the redundant selection", function()
			read(with(on(1), PASS))
			read(with(on(1), ASLEEP), 2000)
			local f, after = s:start_plan({ hdmiActive = true, hdmiSource = "input1" }, h.last)
			assert.same({ hdmiActive = true }, f)
			assert.is_nil(after)
		end)
	end)

	-- 7.4: the cure ---------------------------------------------------------------------------------

	describe("the cure (7.4 step 5, R7): the sequence with no input to re-seat through", function()
		before_each(no_away)

		it("runs its steps in order on a dark verdict: sleep, an asleep read, 3 s, the wake alone, 2 s, the start",
			function()
				baseline(dark(1))
				dark_verdict(1)
				assert.same({ "cure:sleep" }, h.steps())
				assert.same({ mode = "powersave" }, h.sent[1].fields)
				local w = s:window()
				assert.equals("cure", w.kind)
				assert.equals(1, w.input)
				assert.equals(c4.now_ms + 20000, w.until_ms)
				assert.equals(1000, h.hurries[#h.hurries])
				read(with(on(1), ASLEEP), 1000)
				c4.advance(2999)
				assert.equals(1, #h.sent)
				c4.advance(1)
				assert.same({ "cure:sleep", "cure:wake" }, h.steps())
				assert.same({ hdmiActive = true }, h.sent[2].fields)
				assert.same({ alone = true }, h.sent[2].opts)
				read(with(on(1), PASS_DARK), 1000)
				read(with(on(1), PASS_DARK), 1000)
				assert.equals(2, #h.sent)
				read(with(on(1), PASS_DARK), 1000)
				assert.same({ "cure:sleep", "cure:wake", "cure:start" }, h.steps())
				assert.same({ mode = "video", syncActive = true }, h.sent[3].fields)
				assert.is_nil(h.sent[3].fields.hdmiSource)
				read(with(dark(1)), 1000) -- syncing again on 1: the window closes
				assert.is_nil(s:window())
				read({}, 1000) -- the picture
				assert.matches("^No picture on HDMI 1 for %d+ s while syncing: put the box in power save for 4 s and "
					.. "woke it on HDMI 1 %(no free input to re%-seat it through%); picture back after 9 s$", h.last_say())
				assert.equals(false, h.hurries[#h.hurries])
				assert.is_false(s:status().dark)
			end)

		it("sends the wake at CURE_STEP_MS when no read shows the box asleep (AC19)", function()
			baseline(dark(1))
			dark_verdict(1)
			c4.advance(5000)
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
		end)

		it("carries only the levels that differ from the read after the wake", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			c4.advance(3000)
			read(with(on(1), PASS_DARK, { brightness = 150, intensity = "subtle" }), 1000)
			read(with(on(1), PASS_DARK, { brightness = 150, intensity = "subtle" }), 2000)
			assert.same({ mode = "video", syncActive = true, intensity = "high", brightness = 100 }, h.sent[3].fields)
		end)

		it("cures at the at-risk bound, 10 s after a start into an input at risk, in every wiring (SR0)", function()
			for _, wiring in ipairs({ "second_output", "in_line", "behind_receiver" }) do
				h = new_harness()
				h.wiring_now = wiring
				new_seat()
				baseline(with(on(2), PASS))
				woke_elsewhere(2)
				local _, after = s:start_plan({ hdmiSource = "input1", mode = "video", syncActive = true }, h.last)
				assert.equals("cure", after)
				reads(dark(1), 8000)
				assert.equals(0, #h.of("cure"), wiring)
				read(dark(1), 2000)
				assert.same({ "cure:sleep" }, h.steps(), wiring)
				read(with(on(1), ASLEEP), 1000)
				c4.advance(3000)
				cure_through_start(1)
				read(with(dark(1)), 1000)
				read({}, 1000)
				assert.matches("^HDMI 1 was selected after the box woke on HDMI 2 and had no picture for 10 s: put the "
					.. "box in power save", h.last_say(), 1, false)
				assert.is_false(s:at_risk(1), wiring) -- a cure on B ends the risk
			end
		end)

		it("does not cure in line with the output not linked (clause 7), nor an unplugged input", function()
			h.wiring_now = "in_line"
			baseline(dark(1))
			reads(with(dark(1), { out = "plugged" }), 20000)
			reads(with(dark(1), { st = { [1] = "unplugged" } }), 20000)
			assert.equals(0, #h.sent)
		end)

		it("needs the box awake: a box in power save is never cured", function()
			baseline(dark(1))
			reads(dark(1), 18000)
			read(with(on(1), ASLEEP), 2000)
			reads(with(on(1), ASLEEP), 20000)
			assert.equals(0, #h.sent)
		end)

		it("closes the window CURE_WINDOW_MS after the sleep when no sync comes back (AC115)", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			c4.advance(3000)
			read(with(on(1), PASS_DARK), 1000)
			read(with(on(1), PASS_DARK), 2000) -- the start
			assert.is_not_nil(s:window())
			c4.advance(14000)
			assert.is_nil(s:window())
		end)

		it("ends the try at a firmware action read before the wake, and sends nothing more (AC114)", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP, { action = "doFirmwareUpdate" }), 1000)
			c4.advance(10000)
			assert.same({ "cure:sleep" }, h.steps())
			assert.is_nil(s:window())
		end)

		it("ends the try and puts Control4's input back when the box woke on another input", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			c4.advance(3000)
			read(with(on(2), PASS), 1000)
			assert.same({ "cure:sleep", "cure:wake", "cure:seat" }, h.steps())
			assert.same({ hdmiSource = "input1" }, h.sent[3].fields)
			assert.equals(1, s:status().tries)
		end)

		it("holds the programming view through the window: power on, the sync on in its mode, HDMI_INPUT (7.5)",
			function()
				baseline(dark(1))
				dark_verdict(1)
				local asleep = read(with(on(1), ASLEEP), 1000)
				local v = s:view(asleep)
				assert.equals("on", v.power)
				assert.is_true(v.syncing)
				assert.equals("video", v.mode)
				assert.equals(1, v.input)
				assert.is_true(v.awake)
				assert.equals("powersave", asleep.power) -- the model itself is untouched
				c4.advance(3000)
				local woke = read(with(on(1), PASS_DARK), 1000)
				assert.is_true(s:view(woke).syncing)
				local plain = model({})
				s:reset("unpaired")
				assert.equals(plain, s:view(plain))
			end)

		it("shows the curing words on Status while it runs (6.4)", function()
			baseline(dark(1))
			dark_verdict(1)
			assert.equals("no picture on HDMI 1: waking the box again on it", s:status().note)
			assert.is_true(s:status().curing)
		end)
	end)

	describe("the cure's gates (7.4 step 2)", function()
		before_each(no_away)

		it("waits while a gate of 4.5 holds, then cures", function()
			baseline(dark(1))
			h.gated_now = true
			dark_verdict(1)
			assert.equals(0, #h.sent)
			h.gated_now = false
			read(dark(1), 2000)
			assert.same({ "cure:sleep" }, h.steps())
		end)

		-- 4.5 gate 5, amended 2026-12-04: only the known firmware actions hold for as long as they read.
		it("waits for as long as a known firmware action reads, past FIRMWARE_SETTLE_MS", function()
			local fw = { action = "checkForFirmwareUpdates" }
			baseline(with(dark(1), fw))
			reads(with(dark(1), fw), 300000)
			assert.equals(0, #h.sent)
			read(dark(1), 2000)
			assert.same({ "cure:sleep" }, h.steps())
		end)

		it("waits FIRMWARE_SETTLE_MS from the first read of a device action it does not know, then cures through",
			function()
				local odd = { action = "somethingNew" }
				baseline(with(dark(1), odd))         -- the value's first read: 0 s
				reads(with(dark(1), odd), 20000)     -- the verdict
				assert.equals(0, #h.sent)
				reads(with(dark(1), odd), 96000)     -- through 117 s
				assert.equals(0, #h.sent)
				read(with(dark(1), odd), 3000)       -- 120 s
				assert.same({ "cure:sleep" }, h.steps())
				read(with(on(1), ASLEEP, odd), 1000)
				c4.advance(3000)
				read(with(on(1), PASS_DARK, odd), 1000)
				read(with(on(1), PASS_DARK, odd), 1000)
				read(with(on(1), PASS_DARK, odd), 1000)
				assert.same({ "cure:sleep", "cure:wake", "cure:start" }, h.steps(), "the same value ends no step")
				local logged
				for _, line in ipairs(lines) do
					if line:find("[DEBUG]", 1, true) and line:find("somethingNew", 1, true) then logged = line end
				end
				assert.truthy(logged, "a debug line names the value")
			end)

		it("ends a try at a device action it does not know that appears during the sleep, as at a firmware action",
			function()
				baseline(dark(1))
				dark_verdict(1)
				read(with(on(1), ASLEEP, { action = "somethingNew" }), 1000)
				c4.advance(10000)
				assert.same({ "cure:sleep" }, h.steps())
				assert.is_nil(s:window())
			end)

		it("waits while overheating or undervolt", function()
			baseline(dark(1))
			reads(with(dark(1), { overheating = true }), 22000)
			assert.equals(0, #h.sent)
			read(dark(1), 2000)
			assert.same({ "cure:sleep" }, h.steps())
		end)

		it("is not automatic for a sync Control4 did not start, a plan that is not sync, or a guard not armed: "
			.. "Status names Fix Sync Picture (7.2, 6.4)",
			function()
				local cases = {
					{ "no last word", function() h.word = nil end },
					{ "a Control4 stop last", function() h.word = "stop" end },
					{ "Do not sync", function() h.plan_now = "no_sync" end },
					{ "Follow Room None", function() h.plan_now = "unknown" end },
					{ "guard idle (Leave it)", function() h.guard_state = "IDLE" end },
					{ "guard holding", function() h.guard_state = "HOLDING" end },
					{ "guard confirming", function() h.confirming = true end },
				}
				for _, case in ipairs(cases) do
					h = new_harness()
					new_seat()
					case[2]()
					baseline(dark(1))
					dark_verdict(1)
					assert.equals(0, #h.sent, case[1])
					local st = s:status()
					assert.is_true(st.dark, case[1])
					assert.equals("no picture on HDMI 1 (no signal while syncing; Fix Sync Picture repairs it)", st.note,
						case[1])
				end
			end)

		it("starts by itself once the guard is armed again", function()
			h.guard_state = "HOLDING"
			baseline(dark(1))
			dark_verdict(1)
			assert.equals(0, #h.sent)
			h.guard_state = "ARMED"
			read(dark(1), 2000)
			assert.same({ "cure:sleep" }, h.steps())
		end)
	end)

	describe("the cure's aborts and folds (7.4 step 5.7)", function()
		before_each(no_away)

		it("cancels a sleep not yet out at Room Off and sends nothing more", function()
			baseline(dark(1))
			dark_verdict(1)
			h.cancel_result = true
			assert.is_false(s:fold({ syncActive = false }, { kind = "off" }))
			assert.same({ "cure" }, h.cancels)
			assert.is_nil(s:window())
			c4.advance(30000)
			assert.same({ "cure:sleep" }, h.steps())
		end)

		it("sends the wake alone at once once the sleep is out, on a second output, and no start", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			assert.is_false(s:fold({ syncActive = false }, { kind = "off" }))
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
			assert.same({ alone = true }, h.sent[2].opts)
			h.watch_now, h.plan_now = "off", "off"
			read(with(on(1), PASS_DARK), 1000)
			c4.advance(30000)
			read(with(on(1), PASS_DARK), 1000)
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
			assert.is_nil(s:window())
		end)

		it("in line, sends no wake after Room Off during the sleep: R5 holds the box asleep (AC100)", function()
			h.wiring_now = "in_line"
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			-- av turns its session off before it queues Room Off's stop (av.lua _off).
			h.watch_now, h.plan_now = "off", "off"
			assert.is_false(s:fold({ syncActive = false }, { kind = "off" }))
			assert.same({ "cure" }, h.drops, "the sleep's write ended: never merged with the stop")
			c4.advance(5000)
			assert.same({ "cure:sleep" }, h.steps())
			assert.is_nil(s:window())
			assert.equals(1, s:status().held)
		end)

		it("ends the sleep's write once it is out, so Room Off's stop never carries it (AR1, AC100)", function()
			-- The sleep's PUT answered, no read shows the box asleep yet, Room Off in line: the queue must
			-- not send {"syncActive": false, "mode": "powersave"} (the sleep merged into the stop).
			h.wiring_now = "in_line"
			baseline(dark(1))
			dark_verdict(1)
			assert.same({ "cure:sleep" }, h.steps())
			h.watch_now, h.plan_now = "off", "off"
			assert.is_false(s:fold({ syncActive = false }, { kind = "off" }))
			assert.same({ "cure" }, h.cancels, "not unsent: the sleep is out")
			assert.same({ "cure" }, h.drops)
			read(with(on(1), ASLEEP), 1000)
			c4.advance(5000)
			assert.same({ "cure:sleep" }, h.steps(), "R5: no wake after Room Off in line")
			assert.equals(1, s:status().held)
		end)

		it("in the display wirings, wakes at once, alone, at a zap during the sleep: the Control4 input never "
			.. "reaches the sleeping box first (7.4 step 10, AF18)", function()
			for _, wiring in ipairs({ "in_line", "behind_receiver" }) do
				h = new_harness()
				h.wiring_now = wiring
				new_seat()
				baseline(dark(1))
				dark_verdict(1)
				-- Director's SET_INPUT to HDMI 2: the route changed, still a session.
				h.target_n = 2
				assert.is_false(s:fold({ hdmiActive = true, hdmiSource = "input2", mode = "video", syncActive = true },
					{ kind = "input" }))
				assert.same({ "cure:sleep", "cure:wake" }, h.steps(), wiring)
				assert.same({ alone = true }, h.sent[2].opts, wiring)
				assert.same({ "cure" }, h.drops, wiring)
			end
		end)

		it("never sends B over a Control4 input chosen during the cure, whatever the first read after the wake shows "
			.. "(AR4, AR7)", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			h.target_n = 2
			assert.is_false(s:fold({ hdmiSource = "input2" }, { kind = "programming" }))
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
			read(with(on(1), ASLEEP), 1000) -- still asleep: the queue lets Control4's write go after this read
			read(with(on(2), PASS), 1000)   -- awake on Control4's HDMI 2
			read(with(on(2), PASS), 1000)
			assert.equals(0, #h.of("cure", "seat"), "no {hdmiSource = B} after Control4's input")
			assert.is_nil(s:window())
		end)

		it("in line, still wakes after a Control4 stop that keeps the room on, and sends no start", function()
			h.wiring_now = "in_line"
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			assert.is_false(s:fold({ syncActive = false }, { kind = "programming" }))
			c4.advance(3000)
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
			read(with(on(1), PASS_DARK), 1000)
			read(with(on(1), PASS_DARK), 3000)
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
		end)

		it("ends at a Control4 input write or a plan change, with no start", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			assert.is_false(s:fold({ hdmiSource = "input2" }, { kind = "programming" }))
			read(with(on(2), PASS), 1000)
			read(with(on(2), PASS), 3000)
			assert.equals(0, #h.of("cure", "start"))
		end)

		it("folds a level, a mode or a Wake write into the start and answers it when the start lands (AC112)",
			function()
				baseline(dark(1))
				dark_verdict(1)
				local answered = {}
				local function cb(tag, ok) answered[#answered + 1] = { tag = tag, ok = ok } end
				read(with(on(1), ASLEEP), 1000)
				assert.is_true(s:fold({ brightness = 150 }, { kind = "programming" }, cb))
				assert.is_true(s:fold({ intensity = "intense", mode = "video" }, { kind = "programming" }, cb))
				assert.is_true(s:fold({ hdmiActive = true }, { kind = "programming" }, cb))
				c4.advance(3000)
				read(with(on(1), PASS_DARK), 1000)
				read(with(on(1), PASS_DARK), 2000)
				local start = h.of("cure", "start")[1]
				assert.same({ mode = "video", syncActive = true, brightness = 150, intensity = "intense" }, start.fields)
				assert.equals(0, #answered)
				h.ack(nil, true)
				assert.equals(3, #answered)
				assert.is_true(answered[1].ok)
				assert.is_not_nil(s:window()) -- the cure goes on
			end)

		it("does not fold outside a cure window, nor its own writes coming back", function()
			assert.is_false(s:fold({ brightness = 150 }, { kind = "programming" }))
			baseline(dark(1))
			dark_verdict(1)
			h.deps.send = function(fields, tag, cb, opts)
				h.sent[#h.sent + 1] = { fields = fields, tag = tag, cb = cb, opts = opts }
				assert.is_false(s:fold(fields, tag, cb))
				return true
			end
			read(with(on(1), ASLEEP), 1000)
			c4.advance(3000)
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
		end)

		it("sends folded writes as they came when the try ends with no start", function()
			baseline(dark(1))
			dark_verdict(1)
			local tag = { kind = "programming" }
			local answered
			assert.is_true(s:fold({ brightness = 150 }, tag, function(t, ok) answered = { t = t, ok = ok } end))
			read(with(on(1), ASLEEP, { action = "doSoftwareRestart" }), 1000) -- the try ends at the firmware action
			assert.same({ "cure:sleep", "programming" }, h.steps())
			assert.same({ brightness = 150 }, h.sent[2].fields)
			assert.equals(tag, h.sent[2].tag)
			h.ack(2, true)
			assert.equals(tag, answered.t)
			assert.is_true(answered.ok)
			assert.is_false(s:fold({ brightness = 120 }, tag)) -- the window is closed: no fold
		end)

		it("lets a level write go to the queue once the start is out, and the cure goes on", function()
			baseline(dark(1))
			dark_verdict(1)
			cure_through_start(1)
			assert.equals(1, #h.of("cure", "start"))
			assert.is_false(s:fold({ brightness = 150 }, { kind = "programming" }))
			read(dark(1), 1000)
			read({}, 1000)
			assert.matches("^No picture on HDMI 1", h.last_say())
		end)

		it("ends at a Follow Room change during the sleep: the wake alone on a second output, no start", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			h.watch_now, h.plan_now = "off", "off" -- the followed room turned off, no write seen yet
			read(with(on(1), ASLEEP), 1000)
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
			read(with(on(1), PASS_DARK), 1000)
			read(with(on(1), PASS_DARK), 3000)
			assert.same({ "cure:sleep", "cure:wake" }, h.steps())
			assert.is_nil(s:window())
		end)

		it("in line, holds the wake when the source leaves the box during the sleep (R5, the bypass)", function()
			h.wiring_now = "behind_receiver"
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			h.watch_now, h.plan_now = "rest", "no_sync"
			read(with(on(1), ASLEEP), 1000)
			c4.advance(5000)
			assert.same({ "cure:sleep" }, h.steps())
			assert.equals(1, s:status().held)
		end)
	end)

	describe("the cure's bounds (7.4 step 8)", function()
		before_each(no_away)

		local function failed_cure()
			read(with(on(1), ASLEEP), 1000)
			c4.advance(3000)
			read(with(on(1), PASS_DARK), 1000)
			read(with(on(1), PASS_DARK), 2000)
			for _ = 1, 8 do read(with(dark(1)), 2000) end -- dark for CURE_WAIT_MS
		end

		it("tries a second time only REMEDY_GAP_MS after the failed one, then gives up (AC104)", function()
			baseline(dark(1))
			dark_verdict(1)
			failed_cure()
			assert.equals(1, #h.of("cure", "sleep"))
			assert.equals(1, s:status().tries)
			reads(dark(1), 26000)
			assert.equals(1, #h.of("cure", "sleep"))
			reads(dark(1), 4000)
			assert.equals(2, #h.of("cure", "sleep"))
			failed_cure()
			reads(dark(1), 60000)
			assert.equals(2, #h.of("cure", "sleep"))
			local st = s:status()
			assert.is_true(st.gave_up)
			assert.equals("no picture on HDMI 1 (repaired twice; is the source on?)", st.note)
			assert.equals("Still no picture on HDMI 1: is the source on? (Fix Sync Picture repairs it again)",
				st.attention)
			assert.equals("Still no picture on HDMI 1 after repairing it twice; stopped trying (Fix Sync Picture, in "
				.. "the device's Actions or from programming, tries again)", h.last_say())
		end)

		it("waits for the guard to be armed again before the second try", function()
			baseline(dark(1))
			dark_verdict(1)
			failed_cure()
			h.guard_state = "HOLDING"
			reads(dark(1), 40000)
			assert.equals(1, #h.of("cure", "sleep"))
			h.guard_state = "ARMED"
			read(dark(1), 2000)
			assert.equals(2, #h.of("cure", "sleep"))
		end)

		it("cures at most REMEDY_BUDGET times an hour per box", function()
			baseline(dark(1))
			for _ = 1, 3 do
				s:start_plan({ mode = "video", syncActive = true }, h.last) -- a new plan each time
				dark_verdict(1)
				failed_cure()
				reads(dark(1), 30000)
				failed_cure()
			end
			assert.equals(6, #h.of("cure", "sleep"))
			s:start_plan({ mode = "video", syncActive = true }, h.last)
			dark_verdict(1)
			reads(dark(1), 40000)
			assert.equals(6, #h.of("cure", "sleep"))
			assert.equals("No picture on HDMI 1 while syncing; not repaired by itself (6 repairs in the last hour; Fix "
				.. "Sync Picture repairs it now)", h.last_say())
		end)

		it("starts a new episode when the plan changes", function()
			baseline(dark(1))
			dark_verdict(1)
			failed_cure()
			h.target_n = 2
			reads(dark(2), 1000)
			h.target_n = 1
			reads(dark(1), 20000)
			assert.equals(2, #h.of("cure", "sleep"))
		end)
	end)

	-- 7.2 since 2026-12-05 (AD13): no cure watch; the cure is automatic in every wiring.
	describe("no cure watch (7.2, withdrawn 2026-12-05 with AD13)", function()
		before_each(no_away)

		it("in line, latches nothing when the output does not link again after the cure's wake: the next dark "
			.. "sync is repaired by itself", function()
			h.wiring_now = "in_line"
			baseline(dark(1))
			dark_verdict(1)
			read(with(on(1), ASLEEP), 1000)
			c4.advance(3000)
			read(with(on(1), PASS_DARK, { out = "plugged" }), 1000)
			for _ = 1, 20 do read(with(dark(1), { out = "plugged" }), 1000) end
			local st = s:status()
			assert.is_nil(st.cure_watch)
			assert.is_nil(st.attention)
			assert.is_nil(h.store[seat.KEY].cure_watch)
			s:start_plan({ mode = "video", syncActive = true }, h.last) -- Control4 starts the sync again
			dark_verdict(1)
			assert.equals(2, #h.of("cure", "sleep"))
		end)

		it("ignores a cure watch the build of 2026-12-04 persisted", function()
			h.wiring_now = "in_line"
			h.store[seat.KEY] = { v = 1, box_id = BOX, known = true, cure_watch = true }
			baseline(dark(1))
			dark_verdict(1)
			assert.same({ "cure:sleep" }, h.steps())
		end)
	end)

	-- 7.4 since 2026-12-05 (AD13): the sequence, the re-seat first --------------------------------------

	describe("the sequence (7.4, AD13): the re-seat, then the cure if there is still no picture", function()
		-- From the verdict: the away read 1 s later, the back write 1 s after it, its landing.
		local function reseat_back(away)
			read(with(dark(away or 3)), 1000)
			c4.advance(1000)
			h.ack(#h.sent, true)
		end

		it("re-seats first, through the lowest unplugged input with no connection, for 1 s; a picture ends it with "
			.. "no power save (AC127)", function()
			baseline(dark(1))
			dark_verdict(1)
			assert.same({ "reseat:away" }, h.steps())
			assert.same({ hdmiSource = "input3" }, h.sent[1].fields)
			assert.equals("reseat", s:window().kind)
			assert.equals("no picture on HDMI 1: re-seating the input", s:status().note)
			assert.is_true(s:status().reseating)
			assert.equals(1, s:view(model(with(dark(3)))).input, "HDMI_INPUT held (7.5)")
			assert.equals(1000, h.hurries[#h.hurries])
			read(with(dark(3)), 1000)
			c4.advance(999)
			assert.equals(1, #h.sent)
			c4.advance(1)
			assert.same({ "reseat:away", "reseat:back" }, h.steps())
			assert.same({ hdmiSource = "input1" }, h.sent[2].fields)
			h.ack(2, true)
			assert.is_nil(s:window())
			read({}, 2000)
			assert.matches("^No picture on HDMI 1 for %d+ s while syncing: re%-seated the input %(via HDMI 3%); picture "
				.. "back after 4 s$", h.last_say())
			assert.equals(0, #h.of("cure"))
			assert.is_false(s:status().dark)
			assert.equals(false, h.hurries[#h.hurries])
			for _, w in ipairs(h.sent) do
				assert.is_nil(w.fields.mode, "no power save")
			end
		end)

		it("escalates to the cure when there is no picture 10 s after the box is back on B: one try in all (AC128)",
			function()
				baseline(dark(1))
				dark_verdict(1)
				reseat_back()
				for _ = 1, 9 do read(dark(1), 1000) end
				assert.equals(0, #h.of("cure"), "not before RESEAT_WAIT_MS")
				assert.equals("no picture on HDMI 1: re-seating the input", s:status().note, "the wait is the re-seat's")
				c4.advance(1000)
				assert.same({ "reseat:away", "reseat:back", "cure:sleep" }, h.steps())
				assert.same({ mode = "powersave" }, h.sent[3].fields)
				assert.equals("cure", s:window().kind)
				assert.equals("no picture on HDMI 1: waking the box again on it", s:status().note)
				assert.equals(1, s:status().tries, "a sequence is one try (7.4 step 8)")
				cure_through_start(1)
				assert.same({ "reseat:away", "reseat:back", "cure:sleep", "cure:wake", "cure:start" }, h.steps())
				read(dark(1), 1000)
				read({}, 1000)
				assert.matches("^No picture on HDMI 1 for %d+ s while syncing: re%-seated the input %(via HDMI 3%), still "
					.. "no picture 10 s later, so put the box in power save for 4 s and woke it on HDMI 1; picture back "
					.. "after %d+ s$", h.last_say())
			end)

		it("counts the 10 s from the box being back (the back write's landing), not from its send", function()
			baseline(dark(1))
			dark_verdict(1)
			read(with(dark(3)), 1000)
			c4.advance(1000)
			c4.advance(4000)
			h.ack(2, true) -- the landing, 4 s after the send
			c4.advance(8500)
			read(dark(1), 500)
			assert.equals(0, #h.of("cure"))
			c4.advance(1000)
			assert.same({ "reseat:away", "reseat:back", "cure:sleep" }, h.steps())
		end)

		it("ends with no cure at a picture after the 10 s while a gate holds the cure (AC131)", function()
			baseline(dark(1))
			dark_verdict(1)
			reseat_back()
			h.gated_now = true -- a Control4 write waits: the cure waits for it
			for _ = 1, 12 do read(dark(1), 1000) end
			assert.equals(0, #h.of("cure"))
			read({}, 1000)
			h.gated_now = false
			read({}, 1000)
			assert.equals(0, #h.of("cure"))
			assert.matches("^No picture on HDMI 1 for %d+ s while syncing: re%-seated the input %(via HDMI 3%); picture "
				.. "back after %d+ s$", h.last_say())
		end)

		it("holds the cure, as a gate does, at a read in the escalation with no dark verdict, and cures at the next "
			.. "dark read (in line, the TV handshakes again after the re-seat)", function()
			h.wiring_now = "in_line"
			baseline(dark(1))
			dark_verdict(1)
			reseat_back()
			for _ = 1, 9 do read(dark(1), 1000) end
			read(with(dark(1), { out = "plugged" }), 900) -- the read just before the 10 s: the output not linked
			c4.advance(100)
			assert.same({ "reseat:away", "reseat:back" }, h.steps(), "no power save with the output not linked (7.2)")
			assert.equals("no picture on HDMI 1: waking the box again on it", s:status().note)
			read(dark(1), 1000)
			assert.same({ "reseat:away", "reseat:back", "cure:sleep" }, h.steps())
			assert.equals(1, s:status().tries, "still one try")
		end)

		it("ends the try as failed when no dark verdict comes back within the cap; the second try follows "
			.. "REMEDY_GAP_MS later, then the give-up (7.4 steps 2 and 8)", function()
			h.wiring_now = "in_line"
			local tv_off = with(dark(1), { out = "plugged" })
			baseline(dark(1))
			dark_verdict(1)
			reseat_back()
			for _ = 1, 10 do read(tv_off, 1000) end -- the 10 s run out with the output not linked
			reads(tv_off, 36000, 1000) -- the escalation's cap (35 s)
			assert.same({ "reseat:away", "reseat:back" }, h.steps())
			assert.is_false(s:status().curing)
			assert.is_false(s:status().reseating)
			assert.equals(1, s:status().tries)
			reads(dark(1), 30000)
			assert.equals(2, #h.of("reseat", "away"), "the second try, the whole sequence again")
			assert.equals(2, s:status().tries)
			read(with(dark(3)), 1000)
			c4.advance(1000)
			h.ack(#h.sent, true)
			for _ = 1, 10 do read(tv_off, 1000) end
			reads(tv_off, 36000, 1000)
			assert.equals(0, #h.of("cure"))
			assert.is_true(s:status().gave_up)
			assert.equals("Still no picture on HDMI 1 after repairing it twice; stopped trying (Fix Sync Picture, in the "
				.. "device's Actions or from programming, tries again)", h.last_say())
			reads(dark(1), 60000)
			assert.equals(2, #h.of("reseat", "away"), "nothing more by itself")
			assert.equals("Still no picture on HDMI 1: is the source on? (Fix Sync Picture repairs it again)",
				s:status().attention)
		end)

		it("counts a try that a stop of the box ends during the wait as failed: the guard's resume, still dark, "
			.. "gets the second try REMEDY_GAP_MS later (7.4 step 8)", function()
			baseline(dark(1))
			dark_verdict(1)
			reseat_back()
			read(with(on(1), PASS_DARK), 1000) -- the box drops the sync
			assert.is_false(s:status().reseating)
			reads(dark(1), 40000) -- the guard resumed it, dark
			assert.equals(2, #h.of("reseat", "away"))
			assert.equals(2, s:status().tries)
		end)

		it("ends with the plain re-seat's text, not a cure, when the box takes no away input and the picture comes "
			.. "before the cure's sleep (AC130, AC131)", function()
			baseline(dark(1))
			dark_verdict(1)
			h.gated_now = true -- a Control4 write waits: the cure waits for it
			h.ack(1, false, "refused")
			assert.same({ "reseat:away" }, h.steps())
			read({}, 1000)
			assert.same({ "reseat:away" }, h.steps())
			assert.matches("^No picture on HDMI 1 for %d+ s while syncing: could not re%-seat the input; picture back "
				.. "after %d+ s$", h.last_say())
		end)

		it("goes to the cure at once with no free input, on HSB3, or when the box does not take the away input "
			.. "(AC129, AC130)", function()
			h.bound_set = { [3] = true, [4] = true } -- HDMI 2 is plugged: never by itself
			baseline(dark(1))
			dark_verdict(1)
			assert.same({ "cure:sleep" }, h.steps())
			h = new_harness()
			new_seat()
			local one = { model = "HSB3", inputs = { { n = 1, status = "plugged" } } }
			baseline(with(dark(1), one))
			reads(with(dark(1), one), 20000)
			assert.same({ "cure:sleep" }, h.steps())
			h = new_harness()
			new_seat()
			baseline(dark(1))
			dark_verdict(1)
			h.ack(1, false, "refused")
			assert.same({ "reseat:away", "cure:sleep" }, h.steps())
			cure_through_start(1)
			read(dark(1), 1000)
			read({}, 1000)
			assert.matches(": could not re%-seat the input, so put the box in power save for 4 s and woke it on HDMI 1; "
				.. "picture back after %d+ s$", h.last_say())
		end)

		it("ends with no cure at a stop, Room Off, or a Control4 input during the re-seat or its wait; the back write "
			.. "still goes after Room Off (AC132, AC133)", function()
			-- A person's stop (the Hue app) during the wait: no cure would start the sync again (R6).
			baseline(dark(1))
			dark_verdict(1)
			reseat_back()
			read(with(on(1), PASS_DARK), 1000)
			c4.advance(30000)
			assert.same({ "reseat:away", "reseat:back" }, h.steps())
			assert.is_nil(s:window())
			-- Room Off during the away step: the back write still goes, then nothing.
			h = new_harness()
			new_seat()
			baseline(dark(1))
			dark_verdict(1)
			h.watch_now, h.plan_now = "off", "off"
			read(with(dark(3)), 1000)
			c4.advance(1000)
			assert.same({ "reseat:away", "reseat:back" }, h.steps(), "the back write still goes")
			h.ack(2, true)
			c4.advance(30000)
			assert.same({ "reseat:away", "reseat:back" }, h.steps())
			-- A Control4 input write during the wait.
			h = new_harness()
			new_seat()
			baseline(dark(1))
			dark_verdict(1)
			reseat_back()
			h.pending_now = true
			read(dark(1), 1000)
			h.pending_now = false
			c4.advance(30000)
			assert.same({ "reseat:away", "reseat:back" }, h.steps())
			-- A Control4 input write during the away step: no back write.
			h = new_harness()
			new_seat()
			baseline(dark(1))
			dark_verdict(1)
			h.pending_now = true
			read(with(dark(3)), 1000)
			c4.advance(1000)
			assert.same({ "reseat:away" }, h.steps())
			-- Room Off folded at the re-seat's window: the back write still goes.
			h = new_harness()
			new_seat()
			baseline(dark(1))
			dark_verdict(1)
			assert.is_false(s:fold({ syncActive = false }, { kind = "off" }))
			read(with(dark(3)), 1000)
			c4.advance(1000)
			assert.same({ "reseat:away", "reseat:back" }, h.steps())
		end)

		it("re-seats 10 s after a start into an input at risk too, in every wiring (SR0)", function()
			for _, wiring in ipairs({ "second_output", "in_line", "behind_receiver" }) do
				h = new_harness()
				h.wiring_now = wiring
				new_seat()
				baseline(with(on(2), PASS))
				woke_elsewhere(2)
				local _, after = s:start_plan({ hdmiSource = "input1", mode = "video", syncActive = true }, h.last)
				assert.equals("cure", after, wiring)
				reads(dark(1), 8000)
				assert.equals(0, #h.sent, wiring)
				read(dark(1), 2000)
				assert.same({ "reseat:away" }, h.steps(), wiring)
				read(with(dark(3)), 1000)
				c4.advance(1000)
				h.ack(2, true)
				read({}, 2000)
				assert.matches("^HDMI 1 was selected after the box woke on HDMI 2 and had no picture for 10 s: re%-seated "
					.. "the input %(via HDMI 3%); picture back after 4 s$", h.last_say(), 1, false)
			end
		end)

		it("tries the whole sequence again REMEDY_GAP_MS after a failed one; each counts once", function()
			baseline(dark(1))
			dark_verdict(1)
			reseat_back()
			for _ = 1, 10 do read(dark(1), 1000) end
			assert.equals(1, #h.of("cure", "sleep"))
			read(with(on(1), ASLEEP), 1000)
			c4.advance(3000)
			read(with(on(1), PASS_DARK), 1000)
			read(with(on(1), PASS_DARK), 2000)
			for _ = 1, 8 do read(dark(1), 2000) end -- no picture within CURE_WAIT_MS
			assert.is_nil(s:window())
			assert.equals(1, s:status().tries)
			reads(dark(1), 30000)
			assert.equals(2, #h.of("reseat", "away"), "the second try starts with the re-seat again")
			assert.equals(2, s:status().tries)
		end)
	end)

	-- 7.7 (AD13): Fix Sync Picture ---------------------------------------------------------------------

	describe("Fix Sync Picture (remedy_now, 7.7)", function()
		local outcome

		local function run(n)
			outcome = nil
			return s:remedy_now(n, function(ok, text) outcome = { ok = ok, text = text } end)
		end

		it("runs the sequence once with no dark verdict: the re-seat, then the cure, its end told once", function()
			h.word, h.guard_state = nil, "IDLE" -- Leave it: nothing repairs by itself
			baseline(dark(1))
			local ok, first = run()
			assert.is_true(ok)
			assert.equals("Fix Sync Picture on HDMI 1: re-seating the input, then a short power save and wake if there "
				.. "is still no picture", first)
			assert.equals(0, #h.sent, "two reads 1 s apart first (AF11)")
			read(dark(1), 1000)
			assert.same({ "reseat:away" }, h.steps())
			assert.is_true(s:status().manual)
			assert.equals("Fix Sync Picture on HDMI 1: re-seating the input", s:status().note)
			read(with(dark(3)), 1000)
			c4.advance(1000)
			h.ack(2, true)
			for _ = 1, 10 do read(dark(1), 1000) end
			assert.same({ "reseat:away", "reseat:back", "cure:sleep" }, h.steps())
			assert.equals("Fix Sync Picture on HDMI 1: waking the box again on it", s:status().note)
			cure_through_start(1)
			read(dark(1), 1000)
			assert.is_nil(outcome)
			read({}, 1000)
			assert.is_true(outcome.ok)
			assert.matches("^Fix Sync Picture on HDMI 1: re%-seated the input %(via HDMI 3%), still no picture 10 s "
				.. "later, so put the box in power save for 4 s and woke it on HDMI 1; picture back after %d+ s$",
				outcome.text)
			assert.same({}, h.says(), "said by the caller (the driver's Last Action), not twice")
			assert.is_false(s:status().manual)
		end)

		it("says the picture was there before too, with no cure (AC138)", function()
			h.word, h.guard_state = nil, "IDLE"
			baseline({})
			assert.is_true((run()))
			read({}, 1000)
			assert.same({ "reseat:away" }, h.steps())
			read(with(on(3), { specs = NO_SIGNAL, video_supported = false }), 1000)
			c4.advance(1000)
			h.ack(2, true)
			read({}, 1000)
			assert.is_true(outcome.ok)
			assert.matches("^Fix Sync Picture on HDMI 1: re%-seated the input %(via HDMI 3%); picture there after %d+ s "
				.. "%(it was there before too%)$", outcome.text)
			assert.equals(0, #h.of("cure"))
		end)

		it("refuses at once, sending nothing, with why (AC135, AC136, AC140, AC143)", function()
			local function refused(setup, why)
				h = new_harness()
				setup()
				new_seat()
				if not h.no_read then baseline(h.base or {}) end
				local ok, text = s:remedy_now(nil, function() error("done is not called for a refusal") end)
				assert.is_false(ok)
				assert.equals(why, text)
				assert.equals(0, #h.sent)
				assert.is_false(s:status().manual)
			end
			refused(function() h.no_read = true end, "the driver has not read the box yet")
			refused(function() h.guard_state = "HOLDING" end,
				"the sync is being started again after an HDMI change; try again in a few seconds")
			refused(function() h.base = { action = "doFirmwareUpdate" } end, "the box is busy with a firmware action")
			refused(function() h.base = { overheating = true } end, "the box reports overheating")
			refused(function() h.base = { undervolt = true } end, "the box reports undervolt")
			refused(function() h.wiring_now, h.target_n, h.base = "in_line", nil, PASS end,
				"nothing is routed through the box")
			refused(function() h.target_n, h.base = nil, PASS end, "the driver does not know the box's wired input: "
				.. "connect the receiver's second output to the box's HDMI input in Composer")
			refused(function() h.wiring_now, h.target_n, h.base = "behind_receiver", nil, PASS end,
				"the driver does not know the box's wired input: connect the receiver to the box's HDMI input in "
					.. "Composer")
			-- A repair already running, the driver's own: it goes on.
			h = new_harness()
			new_seat()
			baseline(dark(1))
			dark_verdict(1)
			local ok, text = s:remedy_now()
			assert.is_false(ok)
			assert.equals("the box is being repaired already (re-seating HDMI 1)", text)
			assert.same({ "reseat:away" }, h.steps())
			assert.is_not_nil(s:window())
			-- ... or a cure.
			h = new_harness()
			no_away()
			new_seat()
			baseline(dark(1))
			dark_verdict(1)
			text = select(2, s:remedy_now())
			assert.equals("the box is being repaired already (waking the box again on HDMI 1)", text)
			-- An input put-back on its way.
			h = new_harness()
			new_seat()
			baseline({})
			read(on(2), 2000)
			read(on(2), 1000)
			assert.same({ "input_fix" }, h.steps())
			text = select(2, s:remedy_now())
			assert.equals("the driver is putting the box back on HDMI 1", text)
		end)

		it("with no target, repairs the input the running sync started on", function()
			h.target_n, h.word, h.guard_state = nil, nil, "IDLE"
			baseline(dark(2))
			local ok, first = run()
			assert.is_true(ok)
			assert.matches("^Fix Sync Picture on HDMI 2:", first)
			read(dark(2), 1000)
			assert.same({ hdmiSource = "input3" }, h.sent[1].fields)
		end)

		it("waits for a box asleep, then runs (AC137); ends when it does not wake within the cap", function()
			h.word, h.guard_state = nil, "IDLE"
			baseline(with(on(1), ASLEEP))
			assert.is_true((run()))
			read(with(on(1), ASLEEP), 1000)
			assert.equals(0, #h.sent)
			read(dark(1), 1000)
			assert.equals(0, #h.sent, "two awake reads 1 s apart: an asleep read is not one of them")
			read(dark(1), 1000)
			assert.same({ "reseat:away" }, h.steps())
			h = new_harness()
			h.word, h.guard_state = nil, "IDLE"
			new_seat()
			baseline(with(on(1), ASLEEP))
			run()
			c4.advance(35000)
			assert.is_false(outcome.ok)
			assert.equals("Fix Sync Picture on HDMI 1 ended: the box was not ready", outcome.text)
			assert.equals(0, #h.sent)
		end)

		it("runs after a give-up and over the hour's budget, counts toward it, and starts the episode afresh (AC141)",
			function()
				no_away()
				h.bound_set = { [2] = true, [3] = true, [4] = true } -- no input free, even for a person's run
				new_seat({ REMEDY_BUDGET = 1 })
				baseline(dark(1))
				dark_verdict(1)
				read(with(on(1), ASLEEP), 1000)
				c4.advance(3000)
				read(with(on(1), PASS_DARK), 1000)
				read(with(on(1), PASS_DARK), 2000)
				for _ = 1, 8 do read(dark(1), 2000) end
				assert.is_true(s:status().gave_up)
				assert.is_true((run()))
				read(dark(1), 1000)
				assert.equals(2, #h.of("cure", "sleep"))
				assert.is_false(s:status().gave_up)
				assert.equals(1, s:status().tries)
			end)

		it("brings a box on another input back to B with the back write alone (7.4 step 3)", function()
			h.word, h.guard_state = nil, "IDLE"
			baseline(dark(2))
			assert.is_true((run()))
			read(dark(2), 1000)
			assert.same({ "reseat:back" }, h.steps())
			assert.same({ hdmiSource = "input1" }, h.sent[1].fields)
			h.ack(1, true)
			read({}, 1000)
			assert.is_true(outcome.ok)
			assert.matches("^Fix Sync Picture on HDMI 1: switched the box from HDMI 2 back to HDMI 1; picture back after "
				.. "%d+ s$", outcome.text)
		end)

		it("on a box that does not sync: the re-seat, then the cure with no start, whose wake ends it (AC139)",
			function()
				h.word, h.guard_state, h.watch_now, h.plan_now = nil, "IDLE", "off", "off"
				baseline(with(on(1), PASS_DARK))
				assert.is_true((run()))
				read(with(on(1), PASS_DARK), 1000)
				assert.same({ "reseat:away" }, h.steps())
				read(with(on(3), PASS_DARK), 1000)
				c4.advance(1000)
				h.ack(2, true)
				for _ = 1, 10 do read(with(on(1), PASS_DARK), 1000) end
				assert.same({ "reseat:away", "reseat:back", "cure:sleep" }, h.steps())
				read(with(on(1), ASLEEP), 1000)
				c4.advance(3000)
				read(with(on(1), PASS_DARK), 1000)
				assert.same({ "reseat:away", "reseat:back", "cure:sleep", "cure:wake" }, h.steps(), "no start")
				assert.is_true(outcome.ok)
				assert.equals("Fix Sync Picture on HDMI 1: re-seated the input (via HDMI 3), still no picture 10 s later, "
					.. "so put the box in power save for 4 s and woke it on HDMI 1", outcome.text)
			end)

		it("says why a run ended without the picture", function()
			h.word, h.guard_state = nil, "IDLE"
			baseline({})
			run()
			read({}, 1000)
			h.target_n = 2 -- Control4 routes another source meanwhile
			read(with(on(3)), 1000)
			c4.advance(1000)
			h.ack(2, true)
			assert.is_false(outcome.ok)
			assert.equals("Fix Sync Picture on HDMI 1 ended: Control4 changed the plan", outcome.text)
			-- A cure with no picture within CURE_WAIT_MS of its start.
			h = new_harness()
			h.word, h.guard_state = nil, "IDLE"
			h.bound_set = { [2] = true, [3] = true, [4] = true }
			new_seat()
			baseline(dark(1))
			run()
			read(dark(1), 1000)
			cure_through_start(1)
			for _ = 1, 8 do read(dark(1), 2000) end
			assert.is_false(outcome.ok)
			assert.matches("^Fix Sync Picture on HDMI 1: still no picture after put the box in power save for %d s and "
				.. "woke it on HDMI 1 %(no free input to re%-seat it through%); is the source on%?$", outcome.text)
		end)

		it("may re-seat through a plugged input with no connection, which the driver never does by itself (7.3)",
			function()
				h.bound_set = { [3] = true, [4] = true }
				h.word, h.guard_state = nil, "IDLE"
				baseline(dark(1))
				run()
				read(dark(1), 1000)
				assert.same({ hdmiSource = "input2" }, h.sent[1].fields)
			end)

		it("on a box with no free input at all, says so and goes to the cure", function()
			no_away()
			h.bound_set = { [2] = true, [3] = true, [4] = true }
			h.word, h.guard_state = nil, "IDLE"
			baseline(dark(1))
			local _, first = run()
			assert.equals("Fix Sync Picture on HDMI 1: a short power save and wake if there is no picture (no free input "
				.. "to re-seat it through)", first)
			read(dark(1), 1000)
			assert.same({ "cure:sleep" }, h.steps())
		end)

		it("on a box with no free input that shows a picture, sends nothing and says so (7.4 step 4: no cure on a "
			.. "picture)", function()
			no_away()
			h.bound_set = { [2] = true, [3] = true, [4] = true }
			h.word, h.guard_state = nil, "IDLE"
			baseline({})
			assert.is_true((run()))
			read({}, 1000)
			assert.same({}, h.steps())
			assert.is_true(outcome.ok)
			assert.equals("Fix Sync Picture on HDMI 1: the box shows a picture there, so nothing was sent (no free input "
				.. "to re-seat it through)", outcome.text)
			assert.is_false(s:status().manual)
		end)

		it("puts the box back on B when the back write is not taken, and ends at a picture there with no sleep "
			.. "(AC130, AC131)", function()
			h.word, h.guard_state = nil, "IDLE"
			baseline(dark(2))
			assert.is_true((run()))
			read(dark(2), 1000)
			assert.same({ "reseat:back" }, h.steps())
			h.ack(1, false, "refused")
			assert.same({ "reseat:back", "cure:seat" }, h.steps())
			h.ack(2, true)
			read({}, 1000)
			assert.same({ "reseat:back", "cure:seat" }, h.steps(), "no power save after a picture")
			assert.is_true(outcome.ok)
			assert.matches("^Fix Sync Picture on HDMI 1: could not re%-seat the input; picture back after %d+ s$",
				outcome.text)
		end)

		it("keeps the poller hurried through a late re-seat and its wait: the trigger's cap does not end it", function()
			h.word, h.guard_state = nil, "IDLE"
			baseline(with(on(1), ASLEEP))
			run()
			for _ = 1, 28 do read(with(on(1), ASLEEP), 1000) end
			read(dark(1), 1000)
			read(dark(1), 1000) -- the box woke about 30 s after the run began
			assert.same({ "reseat:away" }, h.steps())
			read(with(dark(3)), 1000)
			c4.advance(1000)
			h.ack(2, true)
			c4.advance(4000) -- past 35 s from the run's trigger, inside the re-seat's wait
			assert.is_true(s:status().reseating)
			assert.equals(1000, h.hurries[#h.hurries])
			read({}, 1000)
			assert.is_true(outcome.ok)
			assert.equals(false, h.hurries[#h.hurries])
		end)
	end)

	-- SR3 and SR4, behind their constants ------------------------------------------------------------

	describe("SR3 and SR4 (5.3, behind seat.RECIPE and seat.SEAT_AT_REST)", function()
		after_each(function()
			seat.RECIPE, seat.SEAT_AT_REST = "SR0", false
		end)

		it("SR3: the fields shrink to the wake, the seat step, then the cure whose start is the plan's own", function()
			seat.RECIPE = "SR3"
			h.guard_state = "IDLE" -- the plan's start is pending: the guard is not armed yet
			baseline(with(on(2), PASS))
			read(with(on(2), ASLEEP), 2000)
			local plan_tag = "follow:sync:video"
			local fields = { hdmiActive = true, hdmiSource = "input1", mode = "video", syncActive = true }
			local f, after = s:start_plan(fields, h.last, plan_tag)
			assert.same({ hdmiActive = true }, f)
			assert.equals("seat", after)
			read(with(on(2), PASS), 1000)
			read(with(on(2), PASS), 1000)
			assert.same({ "cure:seat" }, h.steps())
			h.ack(1, true)
			read(with(on(1), PASS_DARK), 1000)
			assert.same({ "cure:seat", "cure:sleep" }, h.steps())
			cure_through_start(1)
			local start = h.sent[#h.sent]
			assert.equals(plan_tag, start.tag)
			assert.same({ mode = "video", syncActive = true }, start.fields)
		end)

		it("SR3: answers the plan's callback once, when the cure's start lands or a Control4 write takes its place "
			.. "(av's chained writes, resume_now's done)", function()
			seat.RECIPE = "SR3"
			h.guard_state = "IDLE"
			baseline(with(on(2), PASS))
			read(with(on(2), ASLEEP), 2000)
			local heard = {}
			local function cb(tag, ok, _, why) heard[#heard + 1] = { tag = tag, ok = ok, why = why } end
			local fields = { hdmiActive = true, hdmiSource = "input1", mode = "video", syncActive = true }
			s:start_plan(fields, h.last, { kind = "sync" }, cb)
			read(with(on(2), PASS), 1000)
			read(with(on(2), PASS), 1000)
			h.ack(1, true)
			read(with(on(1), PASS_DARK), 1000)
			cure_through_start(1)
			assert.equals(0, #heard)
			h.ack(nil, true)
			assert.equals(1, #heard)
			assert.is_true(heard[1].ok)
			h.ack(nil, true)
			assert.equals(1, #heard, "once")
			-- A Control4 write that aborts SR3 before its start: the plan's writer hears "superseded".
			h = new_harness()
			h.guard_state = "IDLE"
			new_seat()
			baseline(with(on(2), PASS))
			read(with(on(2), ASLEEP), 2000)
			heard = {}
			s:start_plan(fields, h.last, { kind = "sync" }, cb)
			read(with(on(2), PASS), 1000)
			read(with(on(2), PASS), 1000)
			h.ack(1, true)
			read(with(on(1), PASS_DARK), 1000)
			assert.is_false(s:fold({ hdmiSource = "input3" }, { kind = "programming" }))
			read(with(on(1), ASLEEP), 1000)
			read(with(on(1), PASS_DARK), 1000)
			assert.equals(1, #heard)
			assert.is_false(heard[1].ok)
			assert.equals("superseded", heard[1].why)
		end)

		it("SR3 applies only on a second output; in line it is SR0", function()
			seat.RECIPE = "SR3"
			h.wiring_now = "in_line"
			woke_elsewhere(2)
			local _, after = s:start_plan({ hdmiSource = "input1", mode = "video", syncActive = true }, h.last)
			assert.equals("cure", after)
		end)

		it("SR4: at rest on a second output, after a put-back to an input at risk, a sleep and wake with no start",
			function()
				seat.SEAT_AT_REST = true
				h.watch_now, h.plan_now, h.guard_state = "off", "off", "IDLE"
				baseline(with(on(1), PASS))
				read(with(on(1), ASLEEP), 2000)
				read(with(on(2), ASLEEP), 2000) -- not counted
				read(with(on(2), PASS), 2000) -- woke on 2 (the input selected while asleep)
				read(with(on(2), PASS), 2000)
				read(with(on(2), PASS), 1000) -- the move confirmed: put back on 1 (R4)
				assert.same({ "input_fix" }, h.steps())
				assert.is_true(s:status().seat_pending)
				h.ack(1, true, nil, model(with(on(1), PASS_DARK)))
				read(with(on(1), PASS_DARK), 1000)
				read(with(on(1), PASS_DARK), 1000)
				assert.same({ "input_fix", "cure:sleep" }, h.steps())
				assert.is_false(s:view(h.last).syncing) -- the view holds the sync off, as it was
				read(with(on(1), ASLEEP), 1000)
				c4.advance(3000)
				read(with(on(1), PASS_DARK), 1000)
				assert.same({ "input_fix", "cure:sleep", "cure:wake" }, h.steps())
				assert.is_nil(s:window())
				assert.is_false(s:status().seat_pending)
				assert.equals("Woke the box again on HDMI 1 so it is ready (it had woken on HDMI 2)", h.last_say())
				c4.advance(60000)
				read(with(on(1), PASS_DARK), 1000)
				assert.equals(1, #h.of("cure", "sleep")) -- no second try
			end)

		it("SR4 stays off as shipped", function()
			h.watch_now, h.plan_now, h.guard_state = "off", "off", "IDLE"
			baseline(with(on(1), PASS))
			woke_elsewhere(2)
			read(with(on(2), PASS), 1000)
			read(with(on(2), PASS), 1000)
			read(with(on(1), PASS_DARK), 1000)
			read(with(on(1), PASS_DARK), 2000)
			assert.equals(0, #h.of("cure"))
		end)
	end)

	-- 8.2: the input put-back ------------------------------------------------------------------------

	describe("the input put-back (8.2, AQ3)", function()
		it("puts Control4's input back during a session, from any input, after one confirming read", function()
			for _, status in ipairs({ "unplugged", "plugged", "linked" }) do
				for _, wiring in ipairs({ "in_line", "behind_receiver", "second_output" }) do
					h = new_harness()
					h.wiring_now = wiring
					h.bound_set = { [1] = true, [2] = true } -- a connected input too, alike
					new_seat()
					baseline({})
					read(with(on(2), { st = { [2] = status } }), 2000)
					assert.equals(0, #h.sent, status .. " " .. wiring)
					read(with(on(2), { st = { [2] = status } }), 1000)
					assert.same({ "input_fix" }, h.steps(), status .. " " .. wiring)
					assert.same({ hdmiSource = "input1" }, h.sent[1].fields)
					assert.equals("input_fix", s:window().kind)
					h.ack(1, true, nil, model({}))
					assert.is_nil(s:window())
					assert.equals("The box was moved to HDMI 2 outside Control4; put it back on HDMI 1, where Control4 "
						.. "routes Apple TV", h.last_say())
					assert.same({ "input_fix" }, h.adopts)
					assert.equals(1, s:status().fixes)
				end
			end
		end)

		it("restarts the sync through the route's own start when the move ended it (AC87)", function()
			baseline({})
			read(with(on(2), PASS), 2000)
			read(with(on(2), PASS), 1000)
			assert.equals(0, #h.sent)
			assert.equals(1, #h.resumes)
			read({}, 2000)
			assert.equals("The box was moved to HDMI 2 outside Control4; put it back on HDMI 1 and started syncing "
				.. "again", h.last_say())
		end)

		it("never acts inside a remedy's window or while a Control4 input write is out", function()
			baseline({})
			h.pending_now = true
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(0, #h.sent)
			h.pending_now = false
			baseline(dark(1))
			s:reset("unpaired")
			baseline(dark(1))
			dark_verdict(1)
			read(with(dark(2)), 1000)
			read(with(dark(2)), 1000)
			assert.equals(0, #h.of("input_fix"))
		end)

		it("does not put back the baseline: a box already elsewhere at the first two reads (N7)", function()
			read(on(2))
			read(on(2), 1000)
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(0, #h.sent)
			read(on(3), 2000) -- a move after the baseline
			read(on(3), 1000)
			assert.same({ "input_fix" }, h.steps())
		end)

		it("reports only with no target", function()
			h.target_n = nil
			baseline({})
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(0, #h.sent)
			assert.equals("connect the receiver's second output to HDMI 2 in Composer", s:status().note)
		end)

		it("stops at the third move within a minute, until Control4 selects an input (AC74)", function()
			baseline({})
			for i = 1, 2 do
				read(on(2), 2000)
				read(on(2), 1000)
				assert.equals(i, #h.of("input_fix"))
				h.ack(nil, true, nil, model({}))
				read({}, 1000)
			end
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(2, #h.of("input_fix"))
			local st = s:status()
			assert.is_true(st.fight_held)
			assert.equals("Something keeps moving Living Room Sync Box off HDMI 1 (3 times in a minute): the driver "
				.. "stopped switching it back until Control4 next selects a source", st.attention)
			s:selected(1)
			assert.is_false(s:status().fight_held)
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(3, #h.of("input_fix"))
		end)

		it("holds at the third move within a minute when each move ends the sync and its put-back is the route's "
			.. "resume: the seat's own start ends no hold (AR8)", function()
			h.deps.resume = function(done)
				h.resumes[#h.resumes + 1] = done
				-- What av's and follow's resume_now do: the start through start_plan, its input through
				-- tko.set, which tells the seat of a Control4 input write.
				s:start_plan({ hdmiSource = "input1", mode = "video", syncActive = true }, h.last)
				s:selected(1)
				return true
			end
			baseline({})
			for i = 1, 2 do
				read(with(on(2), PASS), 2000) -- moved, and the move ended the sync
				read(with(on(2), PASS), 1000)
				assert.equals(i, #h.resumes)
				h.resumes[i](true)
				read({}, 1000)
			end
			read(with(on(2), PASS), 2000)
			read(with(on(2), PASS), 1000)
			assert.equals(2, #h.resumes)
			assert.is_true(s:status().fight_held)
		end)

		it("counts a put-back that does not land as one move, not two (8.2)", function()
			baseline({})
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(1, #h.of("input_fix"))
			h.ack(1, false, "not landed")
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(2, #h.of("input_fix"), "the box still off the target: put back again")
			assert.is_false(s:status().fight_held)
		end)

		it("sends no put-back while a take-over asks or waits, then at the next read (7.5)", function()
			baseline({})
			h.take_now = true
			read(on(2), 2000)
			read(on(2), 1000)
			read(on(2), 2000)
			assert.equals(0, #h.of("input_fix"))
			h.take_now = false
			read(on(2), 1000)
			assert.equals(1, #h.of("input_fix"))
		end)

		it("tells the driver when a read shows a move it will put back, by its own tests (one line for the pair)",
			function()
				assert.is_false(s:puts_back(model(on(2))), "the baseline's reads")
				baseline({})
				assert.is_true(s:puts_back(model(on(2))))
				assert.is_false(s:puts_back(model({})), "on the target")
				h.pending_now = true
				assert.is_false(s:puts_back(model(on(2))), "a Control4 input write on its way")
				h.pending_now = false
				assert.is_false(s:puts_back(model(with(on(2), { model = "HSB3" }))), "one input")
				h.watch_now = "rest"
				h.wiring_now = "in_line"
				assert.is_false(s:puts_back(model(on(2))), "at rest in line (R4)")
				h.watch_now, h.wiring_now = "watching", "second_output"
				read(on(2), 2000)
				read(on(2), 1000)
				h.ack(1, false, "refused")
				assert.is_false(s:puts_back(model(on(2))), "a refused target")
				local fresh = new_harness()
				h = fresh
				new_seat()
				read(on(2))
				read(on(2), 1000)
				assert.is_false(s:puts_back(model(on(2))), "the baseline's own input")
			end)

		it("ends a fight hold at a Control4 start too, at rest as in a session", function()
			h.watch_now, h.plan_now = "rest", "off"
			baseline(PASS)
			for _ = 1, 3 do
				read(with(on(2), PASS), 2000)
				read(with(on(2), PASS), 1000)
				if h.sent[#h.sent] and not h.sent[#h.sent].acked then
					h.sent[#h.sent].acked = true
					h.ack(nil, true, nil, model(PASS))
				end
				read(PASS, 1000)
			end
			assert.is_true(s:status().fight_held)
			s:start_plan({ mode = "video", syncActive = true }, h.last)
			assert.is_false(s:status().fight_held)
		end)

		it("opens an input_fix window from the put-back's write until it lands", function()
			baseline({})
			read(on(2), 2000)
			read(on(2), 1000)
			local w = s:window()
			assert.equals("input_fix", w.kind)
			assert.equals(1, w.input)
			assert.equals(c4.now_ms, w.since)
			h.ack(1, false, "not landed")
			assert.is_nil(s:window())
		end)

		it("counts a refused put-back as a move, and does not try a refused target again on that model", function()
			baseline({})
			read(on(2), 2000)
			read(on(2), 1000)
			h.ack(1, false, "refused")
			assert.matches("^Living Room Sync Box refuses HDMI 1", h.last_say())
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(1, #h.of("input_fix"))
			assert.matches("refuses HDMI 1", s:status().attention)
		end)

		it("puts back at rest only on a second output with a room followed (R4)", function()
			h.watch_now, h.plan_now = "rest", "off"
			baseline(PASS)
			read(with(on(2), PASS), 2000)
			read(with(on(2), PASS), 1000)
			assert.same({ "input_fix" }, h.steps())
			for _, wiring in ipairs({ "in_line", "behind_receiver" }) do
				h = new_harness()
				h.wiring_now, h.watch_now, h.plan_now = wiring, "rest", "off"
				new_seat()
				baseline(PASS)
				read(with(on(2), PASS), 2000)
				read(with(on(2), PASS), 1000)
				assert.equals(0, #h.sent, wiring)
			end
			h = new_harness()
			h.watch_now, h.plan_now = "unknown", "unknown" -- Follow Room None (W2)
			new_seat()
			baseline(PASS)
			read(with(on(2), PASS), 2000)
			read(with(on(2), PASS), 1000)
			assert.equals(0, #h.sent)
		end)

		it("does nothing on a box with one input", function()
			local one = { model = "HSB3", inputs = { { n = 1, status = "linked" } } }
			baseline(one)
			read(with(one, on(2)), 2000)
			read(with(one, on(2)), 1000)
			assert.equals(0, #h.sent)
		end)
	end)

	-- 8.4: the plan stop -------------------------------------------------------------------------------

	describe("the plan stop (8.4, AQ5)", function()
		before_each(function()
			h.watch_now, h.plan_now, h.word, h.guard_state = "off", "off", "stop", "IDLE"
		end)

		it("stops a sync Control4 did not ask for after two reads, once per link", function()
			baseline(PASS)
			read({}, 2000)
			assert.equals(0, #h.sent)
			read({}, 1000)
			assert.same({ "plan_stop" }, h.steps())
			assert.same({ syncActive = false }, h.sent[1].fields)
			h.ack(1, true, nil, model(PASS))
			assert.equals("Stopped a sync Control4 did not ask for (Living Room is off; it started by itself on HDMI 1)",
				h.last_say())
			read(PASS, 2000)
			read({}, 2000) -- started again on the same link: left running and reported
			read({}, 1000)
			read({}, 1000)
			assert.equals(1, #h.of("plan_stop"))
			assert.equals("Living Room Sync Box was started again outside Control4 while Living Room is off; left "
				.. "running", s:status().attention)
		end)

		it("stops again once the link was left", function()
			baseline(PASS)
			read({}, 2000)
			read({}, 1000)
			h.ack(1, true, nil, model(PASS))
			read(with(PASS, { st = { [1] = "plugged" } }), 2000) -- the source went away
			read({}, 2000)
			read({}, 1000)
			assert.equals(2, #h.of("plan_stop"))
		end)

		it("stops once per link even when the stop does not land or is refused: said, left running, no loop (AR8)",
			function()
			for _, why in ipairs({ "not landed", "refused" }) do
				h = new_harness()
				h.watch_now, h.plan_now, h.word, h.guard_state = "off", "off", "stop", "IDLE"
				new_seat()
				baseline(PASS)
				read({}, 2000)
				read({}, 1000)
				h.ack(1, false, why)
				local said = "Could not stop a sync Control4 did not ask for (Living Room is off; the box did not take the "
					.. "stop on HDMI 1): left running"
				assert.equals(said, h.last_say(), why)
				for _ = 1, 20 do
					read({}, 2000)
				end
				assert.equals(1, #h.of("plan_stop"), why)
				assert.equals(said, s:status().attention, why)
			end
		end)

		it("stops again after a stop a Control4 write superseded", function()
			baseline(PASS)
			read({}, 2000)
			read({}, 1000)
			h.ack(1, false, "superseded")
			read({}, 2000)
			read({}, 1000)
			assert.equals(2, #h.of("plan_stop"))
		end)

		it("stops a later sync on the same link once Control4 started and stopped the box since (8.4)", function()
			baseline(PASS)
			read({}, 2000)
			read({}, 1000)
			h.ack(1, true, nil, model(PASS))
			h.word = "start" -- Room On, the source kept linked
			read({}, 2000)
			h.word = "stop" -- Room Off
			read(PASS, 2000)
			read({}, 2000) -- the box's own sync again, on the same link
			read({}, 1000)
			assert.equals(2, #h.of("plan_stop"))
		end)

		it("sends no plan stop while a take-over asks or waits, then stops at the next read (7.5)", function()
			baseline(PASS)
			h.take_now = true
			read({}, 2000)
			read({}, 1000)
			read({}, 2000)
			assert.equals(0, #h.of("plan_stop"))
			h.take_now = false
			read({}, 1000)
			assert.equals(1, #h.of("plan_stop"))
		end)

		it("names a Do-not-sync source", function()
			h.plan_now = "no_sync"
			baseline(PASS)
			read({}, 2000)
			read({}, 1000)
			h.ack(1, true, nil, model(PASS))
			assert.equals("Stopped a sync Control4 did not ask for (Apple TV is set to Do not sync; it started by itself "
				.. "on HDMI 1)", h.last_say())
		end)

		it("never stops while the plan is unknown, after a Control4 start, or while the plan says sync", function()
			for _, case in ipairs({ { plan = "unknown", word = "stop" }, { plan = "off", word = "start" },
				{ plan = "sync", word = "stop" } }) do
				h = new_harness()
				h.watch_now, h.plan_now, h.word, h.guard_state = "off", case.plan, case.word, "IDLE"
				new_seat()
				baseline(PASS)
				read({}, 2000)
				read({}, 1000)
				read({}, 2000)
				assert.equals(0, #h.of("plan_stop"), case.plan .. " " .. case.word)
			end
		end)

		it("reports a sync already running at the baseline, and stops a later one (N7)", function()
			baseline({})
			read({}, 2000)
			read({}, 1000)
			assert.equals(0, #h.sent)
			read(PASS, 2000)
			read({}, 2000)
			read({}, 1000)
			assert.same({ "plan_stop" }, h.steps())
		end)

		it("never acts inside a window", function()
			h.watch_now, h.plan_now, h.word, h.guard_state = "watching", "sync", "start", "ARMED"
			baseline(dark(1))
			dark_verdict(1)
			h.plan_now, h.word = "off", "stop"
			read(with(dark(1)), 1000)
			read(with(dark(1)), 1000)
			assert.equals(0, #h.of("plan_stop"))
		end)
	end)

	-- contact, selected, reset ---------------------------------------------------------------------------

	describe("contact, selected and reset", function()
		it("takes the two reads after contact() as a new baseline", function()
			baseline({})
			s:contact()
			read(on(2), 10000)
			read(on(2), 10000)
			read(on(2), 2000)
			read(on(2), 1000)
			assert.equals(0, #h.sent)
		end)

		it("a Control4 selection ends the baseline and clears a refused target that differs", function()
			read(on(2))
			read(on(2), 1000)
			s:selected(1)
			read(on(2), 2000)
			read(on(2), 1000)
			assert.same({ "input_fix" }, h.steps())
		end)

		it("reset drops a running remedy and its window, and sends nothing more", function()
			baseline(dark(1))
			dark_verdict(1)
			s:reset("unpaired")
			assert.is_nil(s:window())
			c4.advance(30000)
			assert.same({ "reseat:away" }, h.steps())
			assert.equals(false, h.hurries[#h.hurries])
		end)
	end)
end)
