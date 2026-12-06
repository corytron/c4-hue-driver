-- The rules of a room session and its memory structures (#613,
-- docs/syncbox-restore-design.md 2.2, 2.3, DD12, DD20, DD23; the interface
-- 5.13, the specs 6.2 L). Pure: no fake runtime; the clock is always the
-- spec's argument.
local session = require("bridge.session")

describe("bridge.session", function()
	local T = 1764950400 -- 2025-12-05 16:00 UTC, epoch seconds
	local MS = T * 1000
	local BRIDGE = "001788fffe123abc"
	local AREA, AREA2 = "area-tv-0001", "area-den-0002"
	local A, B, C = "lamp-aaaa-0001", "lamp-bbbb-0002", "lamp-cccc-0003"
	local EVENING, RELAX = "scene-evening-01", "scene-relax-0002"
	local ROOM = "room-living-0001"

	describe("t_cap (2.3's table)", function()
		it("takes LOOKBACK_S off a room_on and off a start by programming", function()
			assert.equal(T - 3, session.t_cap("room_on", "director", MS))
			assert.equal(T - 3, session.t_cap("room_on", "follow", MS))
			assert.equal(T - 3, session.t_cap("room_on", nil, MS))
			assert.equal(T - 3, session.t_cap("user_enable", "programming", MS))
		end)

		it("takes a Navigator's press as of the press itself", function()
			assert.equal(T, session.t_cap("user_enable", "navigator", MS))
		end)

		it("reads a start with no via, or any other via, as one that is not a press", function()
			assert.equal(T - 3, session.t_cap("user_enable", nil, MS))
			assert.equal(T - 3, session.t_cap("user_enable", "room", MS))
		end)

		it("gives a return trigger its own moment, and nothing for another event or a bad time", function()
			assert.equal(T, session.t_cap("room_off", "director", MS))
			assert.equal(T, session.t_cap("user_disable", "navigator", MS))
			assert.is_nil(session.t_cap("stop_area", nil, MS))
			assert.is_nil(session.t_cap("room_on", nil, nil))
			assert.is_nil(session.t_cap("room_on", nil, "soon"))
			assert.is_nil(session.t_cap("room_on", nil, 0 / 0))
			assert.is_nil(session.t_cap("room_on", nil, math.huge))
		end)

		it("keeps the milliseconds (no rounding)", function()
			assert.equal(T + 0.25 - 3, session.t_cap("room_on", nil, MS + 250))
		end)

		it("follows LOOKBACK_S when it is tuned (RM8)", function()
			local saved = session.LOOKBACK_S
			session.LOOKBACK_S = 5
			local v = session.t_cap("room_on", nil, MS)
			session.LOOKBACK_S = saved
			assert.equal(T - 5, v)
		end)
	end)

	describe("accept (RC93, RC107)", function()
		local seq
		local function msg(event, over)
			seq = seq + 1
			local m = { event = event, area_id = AREA, at = MS, seq = seq, via = "director", device_id = 42 }
			for k, v in pairs(over or {}) do
				m[k] = v
			end
			return m
		end

		before_each(function()
			seq = 0
		end)

		it("takes a message within the window, and refuses one more than 30 s behind or 5 s ahead", function()
			local st = {}
			assert.is_true((session.accept(st, msg("room_on", { at = MS - 30000 }), MS)))
			local ok, why = session.accept(st, msg("room_off", { at = MS - 30001 }), MS)
			assert.is_false(ok)
			assert.equal("its time is more than 30 s behind the bridge's clock", why)
			assert.is_true((session.accept(st, msg("room_off", { at = MS + 5000 }), MS)))
			ok, why = session.accept(st, msg("user_enable", { at = MS + 5001 }), MS)
			assert.is_false(ok)
			assert.equal("its time is more than 5 s ahead of the bridge's clock", why)
		end)

		it("refuses a seq that is not newer than the box's last, and a stale one leaves the seq alone", function()
			local st = {}
			assert.is_true((session.accept(st, msg("room_on", { seq = 40 }), MS)))
			local ok, why = session.accept(st, msg("room_off", { seq = 40, at = MS + 6000 }), MS + 6000)
			assert.is_false(ok)
			assert.equal("its seq is not newer than the box's last", why)
			assert.is_false((session.accept(st, msg("room_off", { seq = 39, at = MS + 6000 }), MS + 6000)))
			assert.is_false((session.accept(st, msg("room_off", { seq = 50, at = MS - 60000 }), MS + 6000)))
			assert.equal(40, st.seq, "a message refused for its time does not consume its seq")
			assert.is_true((session.accept(st, msg("room_off", { seq = 41, at = MS + 6000 }), MS + 6000)))
			assert.equal(41, st.seq)
		end)

		it("a fresh state table (a HELLO) takes any seq again", function()
			local st = {}
			assert.is_true((session.accept(st, msg("room_on", { seq = 7 }), MS)))
			assert.is_false((session.accept(st, msg("room_off", { seq = 1, at = MS + 6000 }), MS + 6000)))
			st = {}
			assert.is_true((session.accept(st, msg("room_off", { seq = 1, at = MS + 6000 }), MS + 6000)))
		end)

		it("the same event for the same area within DEDUP_S is one; later, or another event or area, is not", function()
			local st = {}
			assert.is_true((session.accept(st, msg("room_on"), MS)))
			local ok, why = session.accept(st, msg("room_on", { at = MS + 4999 }), MS + 4999)
			assert.is_false(ok)
			assert.equal("the same event for the same area within 5 s", why)
			assert.is_true((session.accept(st, msg("user_enable", { at = MS + 1000 }), MS + 1000)), "another event")
			assert.is_true((session.accept(st, msg("room_on", { area_id = AREA2, at = MS + 1000 }), MS + 1000)),
				"another area")
			assert.is_true((session.accept(st, msg("room_on", { at = MS + 5000 }), MS + 5000)), "5 s later")
		end)

		it("an accepted event of the other kind in between ends the dedupe: a bounce and a re-click are real", function()
			local st = {}
			-- A room bounce: on, off, on within 5 s are three acts.
			assert.is_true((session.accept(st, msg("room_on"), MS)))
			assert.is_true((session.accept(st, msg("room_off", { at = MS + 2000 }), MS + 2000)))
			local ok, why = session.accept(st, msg("room_on", { at = MS + 4000 }), MS + 4000)
			assert.is_true(ok, why)
			-- A Navigator's disable, enable, disable within 5 s too.
			st = {}
			assert.is_true((session.accept(st, msg("user_disable"), MS)))
			assert.is_true((session.accept(st, msg("user_enable", { at = MS + 1500 }), MS + 1500)))
			ok, why = session.accept(st, msg("user_disable", { at = MS + 3000 }), MS + 3000)
			assert.is_true(ok, why)
			-- A return, a click that cancels it, and the room's off again: the return is armed again.
			st = {}
			assert.is_true((session.accept(st, msg("room_off"), MS)))
			assert.is_true((session.accept(st, msg("user_enable", { at = MS + 1000 }), MS + 1000)))
			assert.is_true((session.accept(st, msg("room_off", { at = MS + 2000 }), MS + 2000)))
			-- One power-on's signals with a start of the same kind between stay one (RC93).
			st = {}
			assert.is_true((session.accept(st, msg("room_on"), MS)))
			assert.is_true((session.accept(st, msg("user_enable", { at = MS + 1000 }), MS + 1000)))
			ok, why = session.accept(st, msg("room_on", { at = MS + 2000 }), MS + 2000)
			assert.is_false(ok)
			assert.equal("the same event for the same area within 5 s", why)
		end)

		it("keeps its dedupe memory small: entries older than DEDUP_S are forgotten", function()
			local st = {}
			for i = 0, 20 do
				local at = MS + i * 6000
				assert.is_true((session.accept(st, msg(i % 2 == 0 and "room_on" or "room_off", { at = at }), at)))
			end
			local n = 0
			for _ in pairs(st.last) do
				n = n + 1
			end
			assert.equal(1, n)
		end)

		it("refuses what is malformed, never raising", function()
			assert.is_false((session.accept(nil, msg("room_on"), MS)))
			assert.is_false((session.accept({}, nil, MS)))
			assert.is_false((session.accept({}, msg("room_dim"), MS)))
			assert.is_false((session.accept({}, msg("room_on", { area_id = {} }), MS)))
			assert.is_false((session.accept({}, msg("room_on", { at = "noon" }), MS)))
			assert.is_false((session.accept({}, msg("room_on", { at = 0 / 0 }), MS)))
			assert.is_false((session.accept({}, msg("room_on", { seq = {} }), MS)))
			assert.is_false((session.accept({}, msg("room_on"), nil)))
			assert.is_false((session.accept({}, msg("room_on"), math.huge)))
		end)

		it("follows its constants when they are tuned", function()
			local saved = session.ACCEPT_PAST_S
			session.ACCEPT_PAST_S = 60
			local ok = session.accept({}, msg("room_on", { at = MS - 45000 }), MS)
			session.ACCEPT_PAST_S = saved
			assert.is_true(ok)
		end)
	end)

	describe("on_capture (DD23)", function()
		it("captures when nothing is held", function()
			for _, ev in ipairs({ "room_on", "user_enable" }) do
				for _, via in ipairs({ "navigator", "programming", "director" }) do
					assert.equal("capture", (session.on_capture(false, false, 0, ev, via, false)))
					assert.equal("capture", (session.on_capture(nil, nil, nil, ev, via, true)))
				end
			end
		end)

		it("a pending return is cancelled by any capture trigger and the capture kept (RC131)", function()
			for _, ev in ipairs({ "room_on", "user_enable" }) do
				for _, via in ipairs({ "navigator", "programming" }) do
					for _, streamed in ipairs({ false, true }) do
						assert.equal("cancel_return", (session.on_capture(true, true, 20, ev, via, streamed)))
					end
				end
			end
		end)

		it("with nothing streamed, a room_on and a Navigator's press replace, a programmed start keeps (RC129, RC130)",
			function()
				assert.equal("replace", (session.on_capture(true, false, 0.5, "room_on", "director", false)))
				assert.equal("replace", (session.on_capture(true, false, 0.5, "room_on", "follow", false)))
				assert.equal("replace", (session.on_capture(true, false, 0.5, "user_enable", "navigator", false)))
				local answer, why = session.on_capture(true, false, 0.5, "user_enable", "programming", false)
				assert.equal("ignore", answer)
				assert.equal("a start by programming keeps the held state", why)
				assert.equal("ignore", (session.on_capture(true, false, 0.5, "user_enable", nil, false)))
			end)

		it("with a lamp streamed, every trigger keeps the capture", function()
			assert.equal("ignore", (session.on_capture(true, false, 2, "room_on", "director", true)))
			assert.equal("ignore", (session.on_capture(true, false, 2, "user_enable", "navigator", true)))
			assert.equal("ignore", (session.on_capture(true, false, 2, "user_enable", "programming", true)))
		end)

		it("the age cap: a room_on replaces a capture older than SESSION_MAX_H (RC101), nothing else does", function()
			assert.equal("ignore", (session.on_capture(true, false, 14, "room_on", "director", true)))
			assert.equal("replace", (session.on_capture(true, false, 14.01, "room_on", "director", true)))
			assert.equal("ignore", (session.on_capture(true, false, 20, "user_enable", "navigator", true)))
			assert.equal("ignore", (session.on_capture(true, false, 20, "user_enable", "programming", true)))
			assert.equal("ignore", (session.on_capture(true, false, nil, "room_on", "director", true)),
				"an unknown age is no age past the cap")
		end)

		it("ignores what is not a capture trigger", function()
			assert.equal("ignore", (session.on_capture(false, false, 0, "room_off", "director", false)))
			assert.equal("ignore", (session.on_capture(true, true, 0, "user_disable", "navigator", true)))
		end)
	end)

	describe("the lamp ring (2.3)", function()
		local function view(on, bri)
			return { on = on, brightness = bri, mirek = 370 }
		end

		it("an empty ring has no view", function()
			local r = session.ring_new({})
			assert.is_nil(r:at(T))
			assert.equal(0, r:count())
		end)

		it("answers the newest view at or before a moment, and the oldest when none is that old (first sight)",
			function()
				local r = session.ring_new()
				assert.is_true(r:add(T + 10, view(true, 40)))
				assert.is_true(r:add(T + 20, view(true, 80)))
				local v, at, first = r:at(T + 15)
				assert.same(view(true, 40), v)
				assert.equal(T + 10, at)
				assert.is_false(first)
				assert.equal(80, r:at(T + 20).brightness, "at the entry's own time")
				assert.equal(80, r:at(T + 99).brightness, "after every entry")
				assert.equal(80, r:at(math.huge).brightness, "math.huge is the newest")
				v, at, first = r:at(T + 5)
				assert.equal(40, v.brightness, "before every entry: the oldest")
				assert.equal(T + 10, at)
				assert.is_true(first)
			end)

		it("the seeded baseline at time 0 is the view before anything seen (a Watch macro's change is not)", function()
			local r = session.ring_new()
			r:add(0, view(true, 60))          -- the resync's baseline: Evening at 60
			r:add(T + 1, view(true, 15))      -- the Watch macro dims, 1 s after the first signal
			local t_cap = session.t_cap("room_on", "director", MS) -- T - 3
			local v, at, first = r:at(t_cap)
			assert.equal(60, v.brightness)
			assert.equal(0, at)
			assert.is_false(first)
		end)

		it("stores a copy and hands out copies", function()
			local r = session.ring_new()
			local mine = { on = true, brightness = 50, gradient = { { x = 0.3, y = 0.3 } }, junk = function() end }
			r:add(T, mine)
			mine.brightness, mine.gradient[1].x = 99, 0.9
			local got = r:at(T)
			assert.equal(50, got.brightness)
			assert.equal(0.3, got.gradient[1].x)
			assert.is_nil(got.junk, "plain data only")
			got.brightness = 1
			assert.equal(50, r:at(T).brightness)
		end)

		it("keeps entries in time order and replaces an entry at the same time", function()
			local r = session.ring_new()
			r:add(T + 20, view(true, 20))
			r:add(T + 10, view(true, 10))   -- heard late: inserted in order
			r:add(T + 20, view(false, 20))  -- the same moment again: the newer view
			assert.equal(2, r:count())
			assert.equal(10, r:at(T + 15).brightness)
			assert.is_false(r:at(T + 20).on)
		end)

		it("refuses what is no view or no time", function()
			local r = session.ring_new()
			assert.is_false(r:add(nil, view(true, 1)))
			assert.is_false(r:add(-1, view(true, 1)))
			assert.is_false(r:add(0 / 0, view(true, 1)))
			assert.is_false(r:add(T, nil))
			assert.is_false(r:add(T, "on"))
			assert.equal(0, r:count())
			r:add(T, view(true, 1))
			assert.is_nil(r:at(nil))
			assert.is_nil(r:at(0 / 0))
		end)

		it("RING_KEEP_S: pruning keeps the newest view older than the horizon (a lamp that never changed keeps "
			.. "its baseline)", function()
				local r = session.ring_new()
				r:add(0, view(true, 60))
				assert.equal(0, r:prune(T + 3600))
				assert.equal(60, r:at(T + 3600 - 30).brightness)
				r:add(T + 100, view(true, 70))
				r:add(T + 110, view(true, 75))
				r:add(T + 140, view(true, 80))
				-- the horizon is 33 s (ACCEPT_PAST_S + LOOKBACK_S, more than RING_KEEP_S's 30)
				assert.equal(33, session.horizon_s())
				assert.equal(2, r:prune(T + 145))   -- cutoff T + 112: the baseline and T+100 go, T+110 stays
				assert.equal(2, r:count())
				assert.equal(75, r:at(T + 112).brightness)
				assert.equal(80, r:at(T + 145).brightness)
			end)

		it("the horizon reaches back to the oldest t_cap an accepted trigger can ask for", function()
			local r = session.ring_new()
			local now = T + 1000
			r:add(now - 40, view(true, 10))
			r:add(now - 32, view(true, 20))  -- after the oldest possible t_cap (now - 33)
			r:add(now - 1, view(true, 30))
			r:prune(now)
			-- a trigger 30 s late, as of its at less 3 s: now - 33
			local t_cap = session.t_cap("room_on", nil, (now - 30) * 1000)
			assert.equal(now - 33, t_cap)
			assert.equal(10, r:at(t_cap).brightness, "the view from before the late trigger's t_cap is kept")
		end)

		it("follows a ring's own keep_s", function()
			local r = session.ring_new({ keep_s = 5 })
			r:add(T, view(true, 1))
			r:add(T + 1, view(true, 2))
			r:add(T + 10, view(true, 3))
			assert.equal(1, r:prune(T + 10))   -- cutoff T + 5: T + 1 is the newest older one
			assert.equal(2, r:at(T + 5).brightness)
		end)

		it("RING_MAX: a burst is thinned, never losing the oldest view (from before it) or the newest", function()
			local r = session.ring_new()
			r:add(0, view(true, 60))
			for i = 1, 30 do
				r:add(T + i * 0.5, view(true, i))
			end
			assert.equal(16, r:count())
			assert.equal(60, r:at(T).brightness, "the view before the burst")
			assert.equal(30, r:at(math.huge).brightness, "the newest")
			local small = session.ring_new({ max = 3 })
			for i = 1, 10 do
				small:add(T + i, view(true, i))
			end
			assert.equal(3, small:count())
			assert.equal(1, small:at(T + 1).brightness)
			assert.equal(10, small:at(T + 10).brightness)
		end)

		it("the spacing: while a scene animates the lamp at most one view per RING_SPACING_S, an on flip always", function()
			local r = session.ring_new()
			assert.is_true(r:add(T, view(true, 50), true))
			assert.is_false(r:add(T + 1, view(true, 51), true))
			assert.is_false(r:add(T + 4.9, view(true, 52), true))
			assert.is_true(r:add(T + 3, view(false, 52), true), "an on flip is kept")
			assert.is_true(r:add(T + 8, view(false, 53), true), "5 s after the newest")
			assert.is_true(r:add(T + 9, view(false, 54)), "without the flag every view is kept")
			assert.equal(4, r:count())
		end)

		it("never loses the newest view to the spacing: a static look that ends a dynamic burst is still seen", function()
			local r = session.ring_new()
			assert.is_true(r:add(T, view(true, 50), true))
			assert.is_false(r:add(T + 2, view(true, 30), true), "within the spacing: not a list entry")
			assert.equal(30, r:at(T + 600).brightness, "the newest view, much later (a Navigator press)")
			assert.equal(50, r:at(T + 1).brightness, "as of before it: the kept entry")
			assert.equal(1, r:count())
			-- A later kept view supersedes it.
			assert.is_true(r:add(T + 10, view(true, 70), true))
			assert.equal(70, r:at(T + 600).brightness)
			assert.equal(50, r:at(T + 5).brightness, "between them, the last kept entry")
			-- An older add does not displace a newer held view.
			assert.is_false(r:add(T + 12, view(true, 71), true))
			assert.is_false(r:add(T + 11, view(true, 72), true))
			assert.equal(71, r:at(T + 600).brightness)
		end)

		it("lists its entries as copies", function()
			local r = session.ring_new()
			r:add(T, view(true, 1))
			local list = r:entries()
			list[1].view.brightness = 99
			assert.equal(1, r:at(T).brightness)
		end)
	end)

	describe("the scene trail (2.3)", function()
		it("answers the scene active as of a moment: before, at and after a record", function()
			local tr = session.trail_new()
			assert.truthy(tr:open({ scene = EVENING, smart = false, action = "static", from = T + 10, seq = 3 }))
			assert.is_nil(tr:as_of(T + 9))
			assert.equal(EVENING, tr:as_of(T + 10).scene)
			assert.equal(EVENING, tr:as_of(T + 1000).scene, "open: active from then on")
			assert.equal(1, tr:close(EVENING, T + 50))
			assert.equal(EVENING, tr:as_of(T + 49.9).scene)
			assert.is_nil(tr:as_of(T + 50), "closed at 50: not active at 50")
			assert.is_nil(tr:as_of(T + 60))
			local rec = tr:as_of(T + 20)
			assert.same({ scene = EVENING, smart = false, action = "static", from = T + 10, to = T + 50, seq = 3 }, rec)
		end)

		it("a record seeded with from = 0 finds the scene that was on before a restart", function()
			local tr = session.trail_new()
			tr:open({ scene = EVENING, action = "static", from = 0 })
			assert.equal(EVENING, tr:as_of(T - 3).scene)
			assert.equal(0, tr:as_of(T - 3).from)
		end)

		it("a recall stamped before t_cap wins over the scene before it; one after t_cap is not in the capture", function()
			local tr = session.trail_new()
			tr:open({ scene = EVENING, action = "static", from = 0, seq = 1 })
			tr:close(EVENING, T - 2)
			tr:open({ scene = RELAX, action = "static", from = T - 2, seq = 2 })  -- our own recall 1 s before
			assert.equal(RELAX, tr:as_of(T).scene)
			local tr2 = session.trail_new()
			tr2:open({ scene = EVENING, action = "static", from = 0, seq = 1 })
			tr2:close(EVENING, T + 1)
			tr2:open({ scene = RELAX, action = "static", from = T + 1, seq = 2 })  -- Watch, after t_cap
			assert.equal(EVENING, tr2:as_of(T - 3).scene)
		end)

		it("of overlapping records the latest activation wins, then the higher seq, then the later opened", function()
			local tr = session.trail_new()
			tr:open({ scene = EVENING, from = T, seq = 5 })
			tr:open({ scene = RELAX, from = T + 5, seq = 1 })
			assert.equal(RELAX, tr:as_of(T + 6).scene)
			local tr2 = session.trail_new()
			tr2:open({ scene = EVENING, from = T, seq = 5 })
			tr2:open({ scene = RELAX, from = T, seq = 4 })
			assert.equal(EVENING, tr2:as_of(T).scene)
		end)

		it("opening a scene that is open closes its old record at the new from (a new activation)", function()
			local tr = session.trail_new()
			tr:open({ scene = EVENING, action = "dynamic_palette", from = T })
			tr:open({ scene = EVENING, action = "static", from = T + 10 })
			assert.equal("dynamic_palette", tr:as_of(T + 5).action)
			assert.equal("static", tr:as_of(T + 10).action)
			local recs = tr:records()
			assert.equal(2, #recs)
			assert.equal(T + 10, recs[1].to)
		end)

		it("TRAIL_MAX: at most four records, the oldest closed going first, an open one only when all are open", function()
			local tr = session.trail_new()
			tr:open({ scene = "scene-a", from = T })
			tr:open({ scene = "scene-b", from = T + 1 })
			tr:close("scene-a", T + 2)
			tr:open({ scene = "scene-c", from = T + 3 })
			tr:open({ scene = "scene-d", from = T + 4 })
			tr:open({ scene = "scene-e", from = T + 5 })
			assert.equal(4, tr:count())
			for _, r in ipairs(tr:records()) do
				assert.are_not.equal("scene-a", r.scene, "the closed one went")
			end
			assert.equal("scene-b", tr:as_of(T + 2).scene)
			tr:open({ scene = "scene-f", from = T + 6 })
			assert.equal(4, tr:count())
			local scenes = {}
			for _, r in ipairs(tr:records()) do
				scenes[#scenes + 1] = r.scene
			end
			assert.same({ "scene-c", "scene-d", "scene-e", "scene-f" }, scenes, "all open: the earliest went")
		end)

		it("prunes the records closed before the horizon, never an open one", function()
			local tr = session.trail_new()
			tr:open({ scene = EVENING, from = 0 })
			tr:open({ scene = RELAX, from = T })
			tr:close(RELAX, T + 10)
			assert.equal(0, tr:prune(T + 40), "closed 30 s ago: within the 33 s horizon")
			assert.equal(1, tr:prune(T + 44))
			assert.equal(1, tr:count())
			assert.equal(EVENING, tr:as_of(T + 44).scene)
		end)

		it("keeps plain fields only, and refuses a record with no scene rid or no time", function()
			local tr = session.trail_new()
			assert.is_nil((tr:open(nil)))
			assert.is_nil((tr:open({ scene = "bad rid/../", from = T })))
			assert.is_nil((tr:open({ scene = EVENING })))
			assert.is_nil((tr:open({ scene = EVENING, from = -1 })))
			local rec = tr:open({ scene = EVENING, from = T, f = function() end, t = {}, to = T + 9 })
			assert.same({ scene = EVENING, from = T }, rec, "a record opens open, whatever `to` it carries")
			assert.equal(0, tr:close(EVENING, nil))
			assert.equal(0, tr:close(nil, T))
			assert.is_nil(tr:as_of(nil))
		end)

		it("a close earlier than the record's start ends it at its start", function()
			local tr = session.trail_new()
			tr:open({ scene = EVENING, from = T + 10 })
			tr:close(EVENING, T)
			assert.equal(T + 10, tr:records()[1].to)
			assert.is_nil(tr:as_of(T + 10))
		end)
	end)

	-- The in-memory record (as bridge/entertainment.lua builds it) and its checks.
	local function fact(scene, over)
		local f = { scene = scene, smart = false, name = "Evening", action = "static", group_rid = ROOM,
			group_type = "room", level_now = 40, level_design = 60, targets = { A, B }, seq = 4 }
		for k, v in pairs(over or {}) do
			f[k] = v
		end
		return f
	end

	local function lamp(over)
		local l = { on = true, brightness = 40, x = 0.45, y = 0.41, mirek = 370, color_mode = "ct", streamed = false,
			light = { bright = false, source = "wall sensor", sensor = true } }
		for k, v in pairs(over or {}) do
			l[k] = v
		end
		return l
	end

	local function record(over)
		local ev = fact(EVENING)
		local r = { v = 1, hue_bridge_id = BRIDGE, saved_at = T, areas = {
			[AREA] = { at = T - 60, trigger = "room_on", room_at = "on", ambient = "dim",
				als = { id = 12, name = "Evening", members = 5, others = 2, cover = { [A] = true }, hue_scenes = { EVENING },
					at = MS },
				lamps = { [A] = lamp({ scene = ev, streamed = true }), [B] = lamp({ scene = ev }),
					[C] = lamp({ on = false }) } },
		} }
		for k, v in pairs(over or {}) do
			r[k] = v
		end
		return r
	end

	local function checks(over)
		local c = { hue_bridge_id = BRIDGE, now = T + 60,
			area = function(id) return id == AREA or id == AREA2 end,
			lamp = function(rid) return rid ~= "lamp-gone-0009" end }
		for k, v in pairs(over or {}) do
			c[k] = v
		end
		return c
	end

	describe("encode (2.3, DD12)", function()
		it("writes the record's shape with each scene fact once, referenced by its lamps", function()
			local out, notes = session.encode(record())
			assert.same({}, notes)
			assert.equal(1, out.v)
			assert.equal(BRIDGE, out.hue_bridge_id)
			assert.equal(T, out.saved_at)
			local a = out.areas[AREA]
			assert.equal(T - 60, a.at)
			assert.equal("room_on", a.trigger)
			assert.equal("on", a.room_at)
			assert.equal("dim", a.ambient)
			assert.equal(EVENING, a.lamps[A].scene)
			assert.equal(EVENING, a.lamps[B].scene)
			assert.is_nil(a.lamps[C].scene)
			assert.is_true(a.lamps[A].streamed)
			assert.is_false(a.lamps[B].streamed)
			local n = 0
			for rid, f in pairs(a.scenes) do
				n = n + 1
				assert.equal(EVENING, rid)
				assert.same(fact(EVENING), f)
			end
			assert.equal(1, n, "one fact for two lamps")
			assert.same({ id = 12, name = "Evening", members = 5, others = 2, cover = { [A] = true },
				hue_scenes = { EVENING }, at = MS }, a.als)
		end)

		it("includes room_at and return_armed_at, and reads an unknown room_at as unknown", function()
			local r = record()
			r.areas[AREA].room_at = "off"
			r.areas[AREA].return_armed_at = T + 30
			local a = session.encode(r).areas[AREA]
			assert.equal("off", a.room_at)
			assert.equal(T + 30, a.return_armed_at)
			r.areas[AREA].room_at = "sideways"
			assert.equal("unknown", session.encode(r).areas[AREA].room_at)
		end)

		it("keeps the armed return's wall sensor verdict, and reads it back only beside return_armed_at (RC133)",
			function()
			local r = record()
			r.areas[AREA].return_armed_at = T - 30
			r.areas[AREA].return_ambient = "bright"
			local enc = session.encode(r)
			assert.equal("bright", enc.areas[AREA].return_ambient)
			assert.equal("bright", session.decode(enc, checks()).areas[AREA].return_ambient)
			r.areas[AREA].return_ambient = "glare"
			assert.is_nil(session.encode(r).areas[AREA].return_ambient)
			enc.areas[AREA].return_ambient = "glare"
			local rec = session.decode(enc, checks())
			assert.truthy(rec.areas[AREA], "a mistyped verdict drops only itself")
			assert.is_nil(rec.areas[AREA].return_ambient)
			enc.areas[AREA].return_ambient, enc.areas[AREA].return_armed_at = "dim", nil
			assert.is_nil(session.decode(enc, checks()).areas[AREA].return_ambient, "no return armed: none")
		end)

		it("stores plain data only: functions, userdata, junk fields and bad values are left out", function()
			local r = record()
			local l = r.areas[AREA].lamps[A]
			l.notify, l.session, l.source, l.brightness, l.effect = function() end, AREA, "session", 0 / 0, "no effect!"
			l.gradient = { { x = 0.2, y = 0.3 }, { x = 0.4, y = 0.5 } }
			l.gradient_mode = "interpolated_palette"
			r.areas[AREA].callback = function() end
			local a = session.encode(r).areas[AREA]
			local out = a.lamps[A]
			assert.is_nil(out.notify)
			assert.is_nil(out.session)
			assert.is_nil(out.source)
			assert.is_nil(out.brightness)
			assert.is_nil(out.effect)
			assert.same({ { x = 0.2, y = 0.3 }, { x = 0.4, y = 0.5 } }, out.gradient)
			assert.equal("interpolated_palette", out.gradient_mode)
			assert.is_nil(a.callback)
			local function walk(t, depth)
				assert.is_true(depth < 8)
				for k, v in pairs(t) do
					assert.is_true(type(k) == "string" or type(k) == "number")
					local tv = type(v)
					assert.is_true(tv == "string" or tv == "number" or tv == "boolean" or tv == "table", tv)
					if tv == "table" then walk(v, depth + 1) end
				end
			end
			walk(session.encode(r), 0)
		end)

		it("a cut target list reads as unknown, never short", function()
			local long = {}
			for i = 1, 49 do
				long[i] = string.format("lamp-%04d", i)
			end
			local r = record()
			r.areas[AREA].lamps[A].scene = fact(EVENING, { targets = long })
			r.areas[AREA].lamps[B].scene = nil
			assert.is_nil(session.encode(r).areas[AREA].scenes[EVENING].targets)
		end)

		it("bounds: an area over 64 lamps is held in memory only; the record stops at 128 lamps", function()
			local function area_of(n, prefix)
				local lamps = {}
				for i = 1, n do
					lamps[string.format("%s-%04d", prefix, i)] = lamp()
				end
				return { at = T, trigger = "room_on", room_at = "on", lamps = lamps }
			end
			local r = { hue_bridge_id = BRIDGE, saved_at = T, areas = {
				["area-a"] = area_of(64, "a"), ["area-b"] = area_of(65, "b"), ["area-c"] = area_of(64, "c"),
				["area-d"] = area_of(1, "d") } }
			local out, notes = session.encode(r)
			assert.truthy(out.areas["area-a"])
			assert.is_nil(out.areas["area-b"])
			assert.truthy(out.areas["area-c"])
			assert.is_nil(out.areas["area-d"], "64 + 64 is the whole of 128")
			assert.equal(2, #notes)
			assert.truthy(notes[1]:find("65 lamps, more than 64: held in memory only", 1, true))
			assert.truthy(notes[2]:find("over 128 lamps", 1, true))
		end)

		it("bounds the areas too", function()
			local r = { hue_bridge_id = BRIDGE, saved_at = T, areas = {} }
			for i = 1, 17 do
				r.areas[string.format("area-%02d", i)] = { at = T, room_at = "on", lamps = { [A] = lamp() } }
			end
			local out, notes = session.encode(r)
			local n = 0
			for _ in pairs(out.areas) do n = n + 1 end
			assert.equal(16, n)
			assert.equal(1, #notes)
		end)

		it("leaves out an area with no time or a bad id, and still answers a table (so an old record is overwritten)",
			function()
				local out, notes = session.encode({ hue_bridge_id = BRIDGE, saved_at = T, areas = {
					[AREA] = { room_at = "on", lamps = {} }, ["bad id!"] = { at = T, lamps = {} } } })
				assert.same({}, out.areas)
				assert.equal(2, #notes)
				assert.is_nil(session.encode(nil))
				assert.is_nil(session.encode("record"))
			end)

		it("encode of its own output is the same output (a scene rid resolves through the area's scenes)", function()
			local once = session.encode(record())
			assert.same(once, session.encode(once))
		end)
	end)

	describe("decode (2.3)", function()
		it("reads back what encode wrote, each lamp's scene resolved to its fact", function()
			local rec, notes = session.decode(session.encode(record()), checks())
			assert.same({}, notes)
			local a = rec.areas[AREA]
			assert.equal(T - 60, a.at)
			assert.equal("on", a.room_at)
			assert.same(fact(EVENING), a.lamps[A].scene)
			assert.equal(a.lamps[A].scene, a.lamps[B].scene, "one fact, shared")
			assert.is_nil(a.scenes)
			assert.is_true(a.lamps[A].streamed)
			assert.is_false(a.lamps[C].on)
			assert.equal(12, a.als.id)
			assert.same({ bright = false, source = "wall sensor", sensor = true }, a.lamps[A].light)
		end)

		it("a tombstone, nothing, or another version is no record", function()
			assert.same({ nil, "no record" }, { session.decode({}, checks()) })
			assert.same({ nil, "no record" }, { session.decode(nil, checks()) })
			local enc = session.encode(record())
			enc.v = 2
			assert.same({ nil, "a record of another version" }, { session.decode(enc, checks()) })
		end)

		it("refuses a record of another Hue bridge, or when the bridge's own id is not known", function()
			local enc = session.encode(record())
			assert.same({ nil, "a record of another Hue bridge" },
				{ session.decode(enc, checks({ hue_bridge_id = "001788fffe999999" })) })
			assert.truthy(session.decode(enc, checks({ hue_bridge_id = BRIDGE:upper() })), "compared without case")
			assert.same({ nil, "the Hue bridge's id is not known" },
				{ session.decode(enc, checks({ hue_bridge_id = false })) })
			enc.hue_bridge_id = nil
			assert.same({ nil, "a record of another Hue bridge" }, { session.decode(enc, checks()) })
		end)

		it("refuses a record older than SESSION_MAX_H, from the future, or with no time", function()
			local enc = session.encode(record())
			assert.same({ nil, "it is older than 14 hours" }, { session.decode(enc, checks({ now = T + 14 * 3600 + 1 })) })
			assert.same({ nil, "it has no usable time" }, { session.decode(enc, checks({ now = T - 61 })) })
			assert.truthy(session.decode(enc, checks({ now = T - 59 })), "within the clock's slack")
			enc.saved_at = "yesterday"
			assert.same({ nil, "it has no usable time" }, { session.decode(enc, checks()) })
			assert.same({ nil, "the bridge's clock is not known" }, { session.decode(enc, checks({ now = false })) })
		end)

		it("drops an area whose capture is older than SESSION_MAX_H", function()
			local r = record()
			r.areas[AREA].at = T - 14 * 3600 - 61
			local rec, why = session.decode(session.encode(r), checks())
			assert.is_nil(rec)
			assert.truthy(why:find("older than 14 hours", 1, true))
		end)

		it("a missing area drops that area; a missing lamp drops that lamp", function()
			local r = record()
			r.areas[AREA2] = { at = T - 10, trigger = "user_enable", room_at = "off", lamps = { [C] = lamp() } }
			r.areas["area-gone-0003"] = { at = T - 10, room_at = "on", lamps = { [C] = lamp() } }
			r.areas[AREA].lamps["lamp-gone-0009"] = lamp()
			local rec, notes = session.decode(session.encode(r), checks())
			assert.truthy(rec.areas[AREA])
			assert.truthy(rec.areas[AREA2])
			assert.is_nil(rec.areas["area-gone-0003"])
			assert.is_nil(rec.areas[AREA].lamps["lamp-gone-0009"])
			assert.truthy(rec.areas[AREA].lamps[A])
			local text = table.concat(notes, " | ")
			assert.truthy(text:find("area area-gon is gone", 1, true))
			assert.truthy(text:find("lamp lamp-gon is gone", 1, true))
		end)

		it("nothing left is no record, with the reason", function()
			local rec, why = session.decode(session.encode(record()), checks({ area = function() return false end }))
			assert.is_nil(rec)
			assert.equal("nothing is left of it: area area-tv- is gone", why)
			rec, why = session.decode(session.encode(record()), checks({ lamp = function() return false end }))
			assert.is_nil(rec)
			assert.truthy(why:find("has no lamp left", 1, true))
		end)

		it("an existence check that raises counts as gone; a missing one as there", function()
			assert.is_nil((session.decode(session.encode(record()), checks({ area = function() error("boom") end }))))
			assert.truthy(session.decode(session.encode(record()), checks({ area = false, lamp = false })))
		end)

		it("a mistyped area field drops the area", function()
			for _, bad in ipairs({ { room_at = "dim" }, { trigger = "room_off" }, { ambient = 3 }, { via = "magic" },
				{ return_armed_at = "soon" }, { return_armed_at = T + 3600 }, { at = "noon" }, { lamps = "all" } }) do
				local enc = session.encode(record())
				for k, v in pairs(bad) do
					enc.areas[AREA][k] = v
				end
				local rec, why = session.decode(enc, checks())
				assert.is_nil(rec, next(bad))
				assert.truthy(why:find("area area-tv-", 1, true), why)
			end
		end)

		it("a mistyped lamp field drops the lamp, and only it", function()
			for _, bad in ipairs({ { on = "yes" }, { brightness = 140 }, { brightness = 0 / 0 }, { x = 2 }, { mirek = 5 },
				{ color_mode = "c t" }, { gradient = { { x = 0.1 } } }, { effect = "x y" }, { streamed = 1 },
				{ light = { bright = "yes" } }, { scene = {} } }) do
				local enc = session.encode(record())
				for k, v in pairs(bad) do
					enc.areas[AREA].lamps[B][k] = v
				end
				local rec, notes = session.decode(enc, checks())
				assert.truthy(rec, next(bad))
				assert.is_nil(rec.areas[AREA].lamps[B], next(bad))
				assert.truthy(rec.areas[AREA].lamps[A])
				assert.truthy(table.concat(notes, " "):find("lamp lamp-bbb has a mistyped", 1, true))
			end
		end)

		it("a scene fact that fails its checks is dropped alone: its lamps keep their captures", function()
			local enc = session.encode(record())
			enc.areas[AREA].scenes[EVENING].action = "on"
			local rec, notes = session.decode(enc, checks())
			assert.is_nil(rec.areas[AREA].lamps[A].scene)
			assert.is_true(rec.areas[AREA].lamps[A].on)
			assert.truthy(table.concat(notes, " "):find("scene scene-ev is not used", 1, true))
			enc = session.encode(record())
			enc.areas[AREA].scenes[EVENING] = nil
			rec = session.decode(enc, checks())
			assert.is_nil(rec.areas[AREA].lamps[A].scene, "a reference to no fact")
			enc = session.encode(record())
			enc.areas[AREA].scenes[EVENING].scene = RELAX
			rec = session.decode(enc, checks())
			assert.is_nil(rec.areas[AREA].lamps[A].scene, "a fact filed under another rid")
		end)

		it("an Advanced Lighting fact that fails its checks is dropped alone", function()
			for _, bad in ipairs({ { id = 1.5 }, { id = -1 }, { name = 7 }, { cover = { ["bad rid!"] = true } },
				{ hue_scenes = "Evening" }, { members = -3 } }) do
				local enc = session.encode(record())
				for k, v in pairs(bad) do
					enc.areas[AREA].als[k] = v
				end
				local rec, notes = session.decode(enc, checks())
				assert.truthy(rec, next(bad))
				assert.is_nil(rec.areas[AREA].als, next(bad))
				assert.truthy(table.concat(notes, " "):find("Advanced Lighting scene is not used", 1, true))
			end
		end)

		it("refuses more than PERSIST_MAX lamps in an area and more than PERSIST_AREAS_MAX areas", function()
			local enc = session.encode(record())
			for i = 1, 61 do
				enc.areas[AREA].lamps[string.format("lamp-x-%04d", i)] = { on = true }
			end
			assert.truthy(session.decode(enc, checks()), "64 lamps are fine")
			enc.areas[AREA].lamps["lamp-x-0062"] = { on = true }
			local rec, why = session.decode(enc, checks())
			assert.is_nil(rec)
			assert.truthy(why:find("more than 64 lamps", 1, true))
			enc = session.encode(record())
			for i = 1, 16 do
				enc.areas[string.format("area-%02d", i)] = { at = T, lamps = {} }
			end
			assert.same({ nil, "it holds more than 16 areas" }, { session.decode(enc, checks()) })
		end)

		it("refuses a record that is no record inside", function()
			local enc = session.encode(record())
			enc.areas = "all"
			assert.same({ nil, "it holds no area" }, { session.decode(enc, checks()) })
		end)
	end)

	describe("reconcile (DD23, RC132 to RC134)", function()
		local NOW = T + 3600

		-- room x room_at x armed: the answer
		local function expect(room, room_at, armed)
			if armed == "fresh" then
				return "run_return"
			elseif armed == "stale" then
				return "drop"
			elseif room == "off" and room_at ~= "off" then
				return "drop"
			end
			return "keep"
		end

		for _, room in ipairs({ "on", "off", "unknown" }) do
			for _, room_at in ipairs({ "on", "off", "unknown" }) do
				for _, armed in ipairs({ "fresh", "stale", "absent" }) do
					it(string.format("a hello of %s over a capture taken with the room %s, return %s", room, room_at, armed),
						function()
							local rec = { at = NOW - 7200, room_at = room_at,
								return_armed_at = armed == "fresh" and NOW - 120 or armed == "stale" and NOW - 121 or nil }
							assert.equal(expect(room, room_at, armed), session.reconcile(rec, room, NOW))
						end)
				end
			end
		end

		it("a record with no room_at is taken as unknown; a hello of another word as unknown", function()
			assert.equal("drop", session.reconcile({}, "off", NOW))
			assert.equal("keep", session.reconcile({ room_at = "on" }, "sideways", NOW))
			assert.equal("keep", session.reconcile({ room_at = "weird" }, "on", NOW))
		end)

		it("an armed return from the future beyond the slack, or with no clock, is dropped", function()
			assert.equal("drop", session.reconcile({ room_at = "on", return_armed_at = NOW + 61 }, "on", NOW))
			assert.equal("run_return", session.reconcile({ room_at = "on", return_armed_at = NOW + 60 }, "on", NOW))
			assert.equal("drop", session.reconcile({ room_at = "on", return_armed_at = NOW }, "on", nil))
		end)

		it("no record: nothing to keep", function()
			assert.equal("drop", session.reconcile(nil, "on", NOW))
		end)
	end)

	describe("purity", function()
		it("reads no clock, calls no C4 and sets no global", function()
			local saved_time, saved_clock, saved_date, saved_c4 = os.time, os.clock, os.date, rawget(_G, "C4")
			local before = {}
			for k in pairs(_G) do
				before[k] = true
			end
			local function boom()
				error("a clock was read")
			end
			for _, name in ipairs({ "time", "clock", "date" }) do
				rawset(os, name, boom)
			end
			rawset(_G, "C4", setmetatable({}, { __index = function() error("C4 was called") end }))
			local ok, err = pcall(function()
				session.t_cap("room_on", "director", MS)
				session.accept({}, { event = "room_on", area_id = AREA, at = MS, seq = 1 }, MS)
				session.on_capture(true, false, 1, "room_on", "director", false)
				local r = session.ring_new()
				r:add(0, { on = true })
				r:add(T, { on = false }, true)
				r:at(T)
				r:prune(T + 100)
				local tr = session.trail_new()
				tr:open({ scene = EVENING, from = 0 })
				tr:close(EVENING, T)
				tr:as_of(T)
				tr:prune(T + 100)
				local enc = session.encode(record())
				session.decode(enc, checks())
				session.reconcile({ room_at = "on" }, "off", T)
				session.horizon_s()
			end)
			rawset(os, "time", saved_time)
			rawset(os, "clock", saved_clock)
			rawset(os, "date", saved_date)
			rawset(_G, "C4", saved_c4)
			assert(ok, err)
			for k in pairs(_G) do
				assert.is_true(before[k] == true, "a new global: " .. tostring(k))
			end
		end)

		it("requires nothing of entertainment.lua or scenes.lua", function()
			local f = assert(io.open("src/hue_bridge/bridge/session.lua", "r"))
			local src = f:read("*a")
			f:close()
			assert.is_nil(src:find("require%(\"bridge%.entertainment\"%)"))
			assert.is_nil(src:find("require%(\"bridge%.scenes\"%)"))
			assert.is_nil(src:find("C4:"))
			assert.is_nil(src:find("os%.time"))
		end)
	end)
end)
