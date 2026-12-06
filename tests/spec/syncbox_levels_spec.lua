-- syncbox/levels.lua (#603, docs/syncbox-levels-design.md, agent A of 9.1): full sync brightness and
-- intensity once per room session. The record and its persistence (3.1), the trigger and the gates
-- (3.2), the body and its two once entries (3.3), the off edges per wiring (3.4), what never re-sends
-- it (3.5), the outcomes (3.6), driver start (3.7), the claims (4.2), the texts and describe (4.3),
-- the old holds key deleted once (2.2), and the cases LC1 to LC45 as far as the module carries them.
-- The module runs on the fake clock of tests/helpers/fake_c4.lua with stand-ins for the queue
-- (send, cancel, idle: each once entry waits until a spec answers it), the driver's gates, the
-- wiring and the room; the reads are models as syncbox/state.lua builds them, model.intensities
-- included (9.2, agent B). "A start lands" is the driver's order in route.on_read: the queue's
-- callback calls l:started first, then l:observe sees the same read, last. Placeholders only: id
-- 0A1B2C3D4E5F, "Living Room Sync Box".

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local ID = "0A1B2C3D4E5F"
local OTHER_ID = "0A1B2C3D4E60"
local NIL = {} -- a model field the box does not report

local ALL_INTENSE = { video = "intense", game = "intense", music = "intense" }
local FULL = { brightness = 200, intensity = "intense", intensities = ALL_INTENSE }
local REST = { syncing = false, mode = "passthrough" } -- awake, not syncing
local LANDED_ALL = "Sync set to full for this session: brightness 200 %, intensity Intense (video, game, music)"

local function merged(a, b)
	local out = {}
	for k, v in pairs(a or {}) do
		out[k] = v
	end
	for k, v in pairs(b or {}) do
		out[k] = v
	end
	return out
end

-- A read: the box awake, syncing video on HDMI 1 at brightness 100, its intensities below intense.
-- NIL removes a field.
local function model(over)
	local m = {
		id = ID, name = "Living Room Sync Box", awake = true, power = "on", mode = "video", syncing = true,
		input = 1, last_sync_mode = "video", intensity = "high", brightness = 100,
		intensities = { video = "high", game = "moderate", music = "subtle" },
	}
	for k, v in pairs(over or {}) do
		if v == NIL then
			m[k] = nil
		else
			m[k] = v
		end
	end
	return m
end

describe("syncbox/levels.lua (#603)", function()
	local levels, c4, h, l, lines

	-- The stand-ins the driver gives the module (9.2, 9.3) and a record of what it did with them.
	local function new_harness()
		local hs = {
			sent = {}, says = {}, soons = {}, store = {}, deletes = {}, cancels = {}, id = ID,
			busy = false, blocked_now = false, wiring_now = "in_line", followed_now = false, room_now = "unknown",
			send_result = true,
		}
		function hs.waiting()
			local n = 0
			for _, s in ipairs(hs.sent) do
				if not s.done then n = n + 1 end
			end
			return n
		end
		hs.deps = {
			now = function() return c4.now_ms end,
			log = log,
			persist_get = function(key) return hs.store[key] end,
			persist_set = function(key, value) hs.store[key] = value end,
			persist_delete = function(key)
				hs.deletes[#hs.deletes + 1] = key
				hs.store[key] = nil
			end,
			box_id = function() return hs.id end,
			send = function(fields, tag, cb, opts)
				if hs.send_result ~= true then
					return false, "the queue does not take it"
				end
				hs.sent[#hs.sent + 1] = { fields = fields, tag = tag, cb = cb, opts = opts, at = c4.now_ms }
				return true
			end,
			-- q:cancel_kind(kind, "cancelled"): every waiting entry of that kind ends at once.
			cancel = function(kind)
				hs.cancels[#hs.cancels + 1] = kind
				for _, s in ipairs(hs.sent) do
					if not s.done and type(s.tag) == "table" and s.tag.kind == kind then
						s.done = true
						s.cb(s.tag, false, nil, "cancelled")
					end
				end
			end,
			idle = function() return not hs.busy and hs.waiting() == 0 end,
			blocked = function() return hs.blocked_now end,
			wiring = function() return hs.wiring_now end,
			followed = function() return hs.followed_now end,
			room = function() return hs.room_now end,
			soon = function(why) hs.soons[#hs.soons + 1] = why end,
			notify = function(what, text)
				if what == "say" then hs.says[#hs.says + 1] = text end
			end,
		}
		-- The queue's answer to one entry, or to every entry still waiting.
		function hs.answer_one(i, ok, why, m, detail)
			local s = hs.sent[i]
			s.done = true
			s.cb(s.tag, ok, m, why, detail)
		end
		function hs.answer(ok, why, m, detail)
			for i, s in ipairs(hs.sent) do
				if not s.done then hs.answer_one(i, ok, why, m, detail) end
			end
		end
		return hs
	end

	local function new_levels(constants)
		h.deps.constants = constants
		l = levels.new(h.deps)
		return l
	end

	local function read(over)
		local m = model(over)
		l:observe(m)
		return m
	end

	-- A Control4 start that lands: its callback first, then the read that showed it.
	local function start(origin, over)
		l:started(origin or "av")
		return read(over)
	end

	-- The first read after the levels' PUT shows them: the queue ends every waiting entry ok, then
	-- the module sees that read (last in route.on_read).
	local function land(over)
		local m = model(merged(FULL, over))
		h.answer(true, nil, m)
		l:observe(m)
		return m
	end

	local function has_line(text)
		for _, line in ipairs(lines) do
			if line:find(text, 1, true) then return line end
		end
		return nil
	end

	local function stored(rec)
		h.store[levels.KEY] = rec
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4 = fake.install_c4()
		package.loaded["syncbox.levels"] = nil
		levels = require("syncbox.levels")
		h = new_harness()
		new_levels()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("the constants and names (9.2)", function()
		it("has the contract's constants, keys and texts", function()
			assert.same({ BRIGHTNESS = 200, INTENSITY = "intense", MODES = { "video", "game", "music" }, TRIES = 2 },
				levels.C)
			assert.equal("levels", levels.KIND)
			assert.equal("syncbox_levels", levels.KEY)
			assert.equal("syncbox_period_holds", levels.OLD_KEY)
			assert.equal(2000, levels.HINT_GAP_MS)
			for _, k in ipairs({ "landed", "kept", "failed", "refused" }) do
				assert.is_string(levels.TEXT[k])
			end
		end)

		it("needs a send", function()
			assert.has_error(function() levels.new({}) end)
		end)
	end)

	describe("the write (3.2, 3.3)", function()
		it("writes 3.3's body at the read that shows the first Control4 start land: two once entries (LC1)", function()
			start("av")
			assert.equal(2, #h.sent)
			assert.same({ brightness = 200 }, h.sent[1].fields)
			assert.same({ kind = "levels", part = "brightness" }, h.sent[1].tag)
			assert.same({ once = true }, h.sent[1].opts)
			assert.same({ video = { intensity = "intense" }, game = { intensity = "intense" },
				music = { intensity = "intense" } }, h.sent[2].fields)
			assert.same({ kind = "levels", part = "intensity" }, h.sent[2].tag)
			assert.same({ once = true }, h.sent[2].opts)
			-- Spent once queued, and persisted at once.
			assert.is_false(l:status().armed)
			assert.same({ id = ID, armed = false, claims = {}, off = false }, h.store[levels.KEY])
			assert.same({}, h.says)
			land()
			assert.same({ LANDED_ALL }, h.says)
			assert.equal("ok", l:status().last.outcome)
		end)

		it("counts every Control4 origin and an adoption as the trigger (3.2 step 1)", function()
			for _, origin in ipairs({ "av", "follow", "manual", "driver", "adopt" }) do
				h = new_harness()
				new_levels()
				start(origin)
				assert.equal(2, #h.sent, origin)
			end
		end)

		it("asks for one read at the trigger, at most one per HINT_GAP_MS, and writes nothing itself", function()
			l:started("adopt")
			assert.equal(0, #h.sent)
			assert.same({ "levels" }, h.soons)
			l:started("adopt")
			assert.same({ "levels" }, h.soons)
			c4.advance(2000)
			l:started("av")
			assert.same({ "levels", "levels" }, h.soons)
			read()
			assert.equal(2, #h.sent)
		end)

		it("writes nothing again in the session: starts, source and mode changes, a resync, a cure, an adoption"
			.. " (3.5, LC3, LC5 to LC8, LC29, LC37, LC43)", function()
			start("av")
			land()
			l:started("av")
			l:started("av") -- the doubled burst of Room On (LC3)
			start("av", { input = 2 }) -- a source change through the box
			start("manual", { mode = "game" }) -- Set Sync Mode
			read({ syncing = false, mode = "passthrough" }) -- an HDMI resync ends the sync
			read() -- the guard's resume, the box's own restart: no trigger
			start("driver") -- the cure's start that stands for the plan's (SR3)
			start("adopt")
			start("follow")
			for _ = 1, 5 do
				read()
			end
			assert.equal(2, #h.sent)
			assert.same({ LANDED_ALL }, h.says)
		end)

		it("leaves out what the read already shows full", function()
			start("av", { brightness = 200, intensities = { video = "intense", game = "high", music = "subtle" } })
			assert.equal(1, #h.sent)
			assert.same({ kind = "levels", part = "intensity" }, h.sent[1].tag)
			assert.same({ game = { intensity = "intense" }, music = { intensity = "intense" } }, h.sent[1].fields)
			land()
			assert.same({ "Sync set to full for this session: intensity Intense (game, music)" }, h.says)
		end)

		it("leaves out a mode the read does not report (LC27)", function()
			start("av", { intensities = { video = "subtle" } })
			assert.same({ brightness = 200 }, h.sent[1].fields)
			assert.same({ video = { intensity = "intense" } }, h.sent[2].fields)
		end)

		it("writes brightness alone when the read reports no mode object", function()
			start("av", { intensities = NIL })
			assert.equal(1, #h.sent)
			assert.same({ brightness = 200 }, h.sent[1].fields)
		end)

		it("writes over an intensity text it does not know", function()
			start("av", { intensities = { video = "unknown", game = "intense", music = "intense" } })
			assert.same({ video = { intensity = "intense" } }, h.sent[2].fields)
		end)

		it("sends nothing when everything is already full: spent, and a debug line (LC27)", function()
			start("av", FULL)
			assert.equal(0, #h.sent)
			assert.is_false(l:status().armed)
			assert.truthy(has_line("levels: already full"))
			assert.same({}, h.says)
			assert.equal("full", l:status().last.outcome)
			start("av")
			assert.equal(0, #h.sent)
		end)

		it("writes nothing at a read without a trigger, armed or not (LC4, LC15, LC21, LC22)", function()
			read(REST)
			read()
			read()
			assert.equal(0, #h.sent)
		end)
	end)

	describe("the gates (3.2)", function()
		it("waits while the read shows the box asleep or its power unknown, then writes at the first read that"
			.. " passes (LC44, LC45)", function()
			l:started("av")
			read({ awake = false, power = "powersave", mode = "powersave", syncing = false })
			read({ awake = NIL })
			assert.equal(0, #h.sent)
			read()
			assert.equal(2, #h.sent)
		end)

		it("waits while the queue is not idle", function()
			h.busy = true
			start("av")
			read()
			assert.equal(0, #h.sent)
			h.busy = false
			read()
			assert.equal(2, #h.sent)
		end)

		it("waits while something blocks it: a take-over, a seat window, a remedy (LC28, LC38)", function()
			h.blocked_now = true
			start("av")
			read()
			assert.equal(0, #h.sent)
			assert.truthy(has_line("levels: due; waiting (blocked)"))
			h.blocked_now = false
			read()
			assert.equal(2, #h.sent)
		end)

		it("holds when a gate cannot be judged (a dependency that fails)", function()
			h.deps.blocked = function() error("no") end
			new_levels()
			start("av")
			assert.equal(0, #h.sent)
		end)

		it("keeps nothing and sends nothing without a paired, trusted box, nor on a read of another box", function()
			h.id = nil
			start("av")
			read()
			assert.equal(0, #h.sent)
			assert.is_nil(h.store[levels.KEY])
			h.id = ID
			read({ id = OTHER_ID })
			assert.equal(0, #h.sent)
			-- The start seen before the box was trusted applies once its record loads.
			read()
			assert.equal(2, #h.sent)
		end)
	end)

	describe("the off edge (3.4)", function()
		-- wiring, Follow Room names a room, room(), source, an off edge, off set
		local EDGES = {
			{ "in_line", false, "unknown", "director", true, true },
			{ "in_line", false, "on", "stop", false },
			{ "in_line", false, "off", "room", false },
			{ "behind_receiver", true, "off", "room", true, true },
			{ "behind_receiver", true, "on", "director", false }, -- the room listens (#536, LC19)
			{ "behind_receiver", true, "off", "director", false },
			{ "behind_receiver", true, "on", "stop", false },
			{ "behind_receiver", false, "unknown", "director", true, true }, -- Follow Room None
			{ "behind_receiver", true, "unknown", "director", true, true }, -- a room that does not answer (W16)
			{ "behind_receiver", false, "unknown", "stop", false },
			{ "second_output", true, "off", "room", true, true },
			{ "second_output", true, "on", "stop", false }, -- Follow Room's own off plan is the room's
			{ "second_output", true, "on", "director", false },
			{ "second_output", false, "unknown", "stop", true, false }, -- W2: a Control4 stop (LC9)
			{ "second_output", true, "unknown", "stop", true, false }, -- a room that does not answer
			{ "second_output", false, "unknown", "director", false },
			{ "second_output", false, "unknown", "room", false },
		}
		for _, e in ipairs(EDGES) do
			local wiring, follows, room, source, edge, off = e[1], e[2], e[3], e[4], e[5], e[6]
			local name = string.format("%s, %s, room %s: %s %s", wiring, follows and "a followed room" or "Follow Room None",
				room, source, edge and "re-arms, clears the claims and cancels a waiting write (LC17, LC18)"
					or "is not an off edge")
			it(name, function()
				h.wiring_now, h.followed_now, h.room_now = wiring, follows, "on"
				start("av")
				assert.equal(2, h.waiting())
				l:claim("intensity", "video")
				h.room_now = room
				l:room_off(source)
				local s = l:status()
				if edge then
					assert.same({ "levels" }, h.cancels)
					assert.equal(0, h.waiting())
					assert.is_true(s.armed)
					assert.equal(off, s.off)
					assert.is_false(s.claims.video)
					assert.same({ id = ID, armed = true, claims = {}, off = off }, h.store[levels.KEY])
					assert.same({}, h.says) -- the cancelled write says nothing
					h.room_now = "on"
					start("av")
					assert.equal(4, #h.sent)
				else
					assert.same({}, h.cancels)
					assert.equal(2, h.waiting())
					assert.is_false(s.armed)
					assert.is_false(s.off)
					assert.is_true(s.claims.video)
				end
			end)
		end

		it("treats a wiring it does not know as in line (in line until a read says otherwise)", function()
			h.wiring_now = nil
			start("av")
			l:room_off("director")
			assert.is_true(l:status().armed)
		end)

		it("does nothing for a source it does not know", function()
			start("av")
			l:room_off("power_save")
			assert.is_false(l:status().armed)
		end)
	end)

	describe("the claims (4.2)", function()
		it("leaves out a claimed brightness, and says it kept it (LC12)", function()
			l:claim("brightness")
			start("av")
			assert.equal(1, #h.sent)
			assert.equal("intensity", h.sent[1].tag.part)
			land({ brightness = 140 })
			assert.same({ "Sync set to full for this session: intensity Intense (video, game, music); kept Control4's"
				.. " brightness" }, h.says)
		end)

		it("leaves out a claimed mode: a dealer's macro set video to High before the start (3.3's second body)",
			function()
				l:claim("intensity", "video")
				start("av")
				assert.same({ brightness = 200 }, h.sent[1].fields)
				assert.same({ game = { intensity = "intense" }, music = { intensity = "intense" } }, h.sent[2].fields)
				land({ intensities = { video = "high", game = "intense", music = "intense" } })
				assert.same({ "Sync set to full for this session: brightness 200 %, intensity Intense (game, music);"
					.. " kept Control4's video intensity" }, h.says)
			end)

		it("an intensity claim with no mode leaves out all three", function()
			l:claim("intensity")
			start("av")
			assert.equal(1, #h.sent)
			assert.same({ brightness = 200 }, h.sent[1].fields)
			land({ intensities = { video = "high", game = "moderate", music = "subtle" } })
			assert.same({ "Sync set to full for this session: brightness 200 %; kept Control4's video, game and music"
				.. " intensity" }, h.says)
		end)

		it("an intensity claim for a mode it does not know claims all three", function()
			l:claim("intensity", "passthrough")
			assert.same({ brightness = false, video = true, game = true, music = true }, l:status().claims)
		end)

		it("names brightness and the modes it kept together", function()
			l:claim("brightness")
			l:claim("intensity", "video")
			l:claim("intensity", "game")
			start("av")
			assert.equal(1, #h.sent)
			assert.same({ music = { intensity = "intense" } }, h.sent[1].fields)
			land({ brightness = 90, intensities = { video = "high", game = "subtle", music = "intense" } })
			assert.same({ "Sync set to full for this session: intensity Intense (music); kept Control4's brightness"
				.. " and its video and game intensity" }, h.says)
		end)

		it("ignores a claim of a field it does not know", function()
			l:claim("mode", "video")
			assert.same({ brightness = false, video = false, game = false, music = false }, l:status().claims)
		end)

		it("keeps a claim made while the room is off into the next session, and ends it at the next off edge",
			function()
				start("av")
				land()
				l:room_off("director")
				l:claim("brightness") -- a schedule while the room is off
				assert.same({ id = ID, armed = true, claims = { brightness = true }, off = true }, h.store[levels.KEY])
				start("av")
				assert.equal(3, #h.sent)
				assert.equal("intensity", h.sent[3].tag.part)
				land()
				l:room_off("director")
				start("av")
				assert.equal(5, #h.sent)
			end)

		it("a source or mode change does not end a claim", function()
			l:claim("intensity", "game")
			start("av")
			land()
			start("av", { mode = "game", input = 3 })
			assert.is_true(l:status().claims.game)
		end)
	end)

	describe("how the write ends (3.6)", function()
		it("not landed: one more write at the next read that passes the gates, then Last Action and spent (LC25)",
			function()
				start("av")
				h.answer(false, "not landed")
				assert.equal(2, #h.sent)
				read()
				assert.equal(4, #h.sent)
				assert.equal(2, l:status().tries)
				h.answer(false, "not landed")
				read()
				read()
				assert.equal(4, #h.sent)
				assert.same({ "Full sync brightness and intensity did not reach the box (not landed); it keeps its own"
					.. " until the room next turns on" }, h.says)
				assert.is_false(l:status().armed)
			end)

		it("not landed, then landed: one Last Action", function()
			start("av")
			h.answer(false, "not landed")
			read()
			land()
			assert.same({ LANDED_ALL }, h.says)
		end)

		it("the second write leaves out what the first landed, and the Last Action names both", function()
			start("av")
			local m = model({ brightness = 200 })
			h.answer_one(1, true, nil, m)
			l:observe(m)
			h.answer_one(2, false, "not landed")
			read({ brightness = 200 })
			assert.equal(3, #h.sent)
			assert.equal("intensity", h.sent[3].tag.part)
			land()
			assert.same({ LANDED_ALL }, h.says)
		end)

		it("not sent: counted as a write, once more, then Last Action and spent", function()
			h.send_result = false
			start("av")
			assert.equal(0, #h.sent)
			assert.is_true(l:status().armed)
			read()
			read()
			assert.equal(2, l:status().tries)
			assert.same({ "Full sync brightness and intensity did not reach the box (not sent: the queue does not take"
				.. " it); it keeps its own until the room next turns on" }, h.says)
			assert.is_false(l:status().armed)
		end)

		it("refused: never retried; Last Action with the box's words (LC26)", function()
			start("av")
			h.answer(false, "refused", nil, "code 13: invalid key")
			read()
			read()
			assert.equal(2, #h.sent)
			assert.same({ "The box refused full sync brightness and intensity (code 13: invalid key); it keeps its own"
				.. " until the room next turns on" }, h.says)
			assert.equal("refused", l:status().last.outcome)
			assert.is_false(l:status().armed)
		end)

		it("overridden: the value stays, never sent again, no Last Action (LC10)", function()
			start("av")
			local m = model({ brightness = 150, intensities = { video = "subtle", game = "subtle", music = "subtle" } })
			h.answer(false, "overridden", m)
			l:observe(m)
			read()
			read()
			assert.equal(2, #h.sent)
			assert.same({}, h.says)
			assert.equal("overridden", l:status().last.outcome)
			assert.truthy(has_line("changed in the same second"))
		end)

		it("names only what landed when a mode was changed in the same second", function()
			start("av")
			local m = model({ brightness = 200, intensities = { video = "high", game = "intense", music = "intense" } })
			h.answer_one(1, true, nil, m)
			h.answer_one(2, false, "overridden", m)
			l:observe(m)
			assert.same({ "Sync set to full for this session: brightness 200 %, intensity Intense (game, music)" },
				h.says)
			read()
			assert.equal(2, #h.sent)
		end)

		it("a Control4 brightness in the same moment supersedes the brightness part and is kept (LC13)", function()
			start("av")
			h.answer_one(1, false, "superseded")
			-- The command's write and the levels' intensity land at the same read; programming claims at its
			-- landing, in the same pass of the queue, before the module sees the read.
			local m = model({ brightness = 120, intensities = ALL_INTENSE })
			h.answer_one(2, true, nil, m)
			l:claim("brightness")
			l:observe(m)
			assert.same({ "Sync set to full for this session: intensity Intense (video, game, music); kept Control4's"
				.. " brightness" }, h.says)
			read()
			assert.equal(2, #h.sent)
		end)

		it("everything superseded: nothing said, never sent again", function()
			start("av")
			h.answer(false, "superseded")
			read()
			assert.equal(2, #h.sent)
			assert.same({}, h.says)
			assert.equal("superseded", l:status().last.outcome)
		end)

		it("cancelled by the queue (a wiring change's clear): nothing", function()
			start("av")
			h.answer(false, "cancelled")
			read()
			read()
			assert.equal(2, #h.sent)
			assert.same({}, h.says)
			assert.is_false(l:status().armed)
		end)

		it("a write whose answer never comes counts as not landed after OUT_MAX_MS", function()
			start("av")
			for _, s in ipairs(h.sent) do
				s.done = true -- the queue dropped them without a word
			end
			c4.advance(30000)
			read()
			assert.equal(2, #h.sent)
			c4.advance(30001)
			read()
			assert.equal(4, #h.sent)
		end)
	end)

	describe("programming's start while the room is off (3.2 step 3, LC16, LC9)", function()
		it("in line: writes, keeps the record armed, and the room's on writes once more", function()
			start("av")
			land()
			l:room_off("director")
			assert.is_true(l:status().off)
			start("manual")
			assert.equal(4, #h.sent)
			assert.is_true(l:status().armed)
			land()
			-- The room turns on: av clears off and spends the record.
			start("av")
			assert.equal(6, #h.sent)
			assert.is_false(l:status().off)
			assert.is_false(l:status().armed)
			land()
			start("manual")
			assert.equal(6, #h.sent)
		end)

		it("keeps it armed when room() reads off with no off on the record (a second output, the room off)",
			function()
				h.wiring_now, h.followed_now, h.room_now = "second_output", true, "off"
				start("manual")
				assert.equal(2, #h.sent)
				assert.is_true(l:status().armed)
				assert.is_false(l:status().off)
			end)

		it("an av start is the room turning on whatever room() reads", function()
			h.room_now = "off"
			l:room_off("director")
			start("av")
			assert.is_false(l:status().armed)
			assert.is_false(l:status().off)
		end)

		it("a manual start and the room's on before the write: one write that spends", function()
			l:room_off("director")
			l:started("manual")
			l:started("av")
			read()
			assert.equal(2, #h.sent)
			assert.is_false(l:status().armed)
		end)

		it("a manual start while the room is off that fails twice: Last Action, still armed", function()
			l:room_off("director")
			start("manual")
			h.answer(false, "not landed")
			read()
			h.answer(false, "not landed")
			read()
			assert.equal(4, #h.sent)
			assert.equal(1, #h.says)
			assert.is_true(l:status().armed)
		end)

		it("on a second output with Follow Room None a manual start after a Control4 stop spends it (LC9)",
			function()
				h.wiring_now = "second_output"
				start("manual")
				land()
				assert.is_false(l:status().armed)
				l:room_off("stop")
				assert.is_true(l:status().armed)
				assert.is_false(l:status().off)
				start("manual")
				assert.equal(4, #h.sent)
				assert.is_false(l:status().armed)
			end)

		it("on a second output picked to Follow Room None, an `off` left from the room before never keeps it "
			.. "armed (3.2 step 3; found at integration)", function()
				h.wiring_now, h.followed_now, h.room_now = "second_output", true, "off"
				l:baseline("off")
				assert.is_true(l:status().off)
				h.followed_now, h.room_now = false, "unknown"
				l:followed()
				start("manual")
				land()
				assert.is_false(l:status().armed, "the start is the session")
				start("manual")
				assert.equal(2, #h.sent, "a second Start Sync in the session writes nothing")
			end)

		-- The review of 2026-12-05 (D1): an `off` left on the record while the room is on made programming's
		-- start in that session keep the record armed, and the session's next start wrote again over a change.
		it("a room that turned on without a start: programming's start is the session's, and a later start "
			.. "writes nothing over a change (3.2 step 3, LC4)", function()
			for _, case in ipairs({ { "on", true }, { "on", false }, { "bypass", true }, { "bypass", false } }) do
				local room, read_between = case[1], case[2]
				local what = room .. (read_between and ", a read between" or ", the start at once")
				h = new_harness()
				new_levels()
				read(REST)
				h.room_now = "off"
				l:room_off("director")
				-- Room On to a Do not sync source, or one that bypasses the box: no start lands.
				h.room_now = room
				if read_between then
					read(REST)
					assert.is_false(l:status().off, what)
					assert.is_false(h.store[levels.KEY].off, what .. ": persisted")
				end
				start("manual") -- a keypad's Hue Sync
				assert.equal(2, #h.sent, what)
				assert.is_false(l:status().armed, what)
				land()
				-- The Hue app: brightness 120 and video High; then a source through the box.
				h.room_now = "on"
				start("av", { brightness = 120, intensities = { video = "high", game = "intense", music = "intense" } })
				assert.equal(2, #h.sent, what .. ": the change stays")
			end
		end)

		it("keeps the record's off only while room() reads unknown: a read that shows the room on clears it for "
			.. "good, across a restart (3.1)", function()
			l:room_off("director")
			h.room_now = "on"
			read(REST)
			assert.is_false(l:status().off)
			h.room_now = "unknown"
			new_levels() -- a restart before Director's first word
			read(REST)
			start("manual")
			assert.equal(2, #h.sent)
			assert.is_false(l:status().armed, "the room was on when last seen")
		end)

		it("Director's ON or input clears off where Director's OFF is the room's: behind a receiver with Follow "
			.. "Room None, where room() reads unknown (3.1, 3.4)", function()
			h.wiring_now = "behind_receiver"
			l:room_off("director")
			assert.is_true(l:status().off)
			l:room_on("director") -- Room On to a Do not sync source
			assert.is_false(l:status().off)
			assert.is_false(h.store[levels.KEY].off)
			assert.is_true(l:status().armed, "writes nothing and arms nothing")
			assert.equal(0, #h.sent)
			start("manual")
			land()
			assert.is_false(l:status().armed)
			start("av")
			assert.equal(2, #h.sent, "the session's start after programming's writes nothing again")
			-- In line too: Director's word is the room's.
			h.wiring_now = "in_line"
			l:room_off("director")
			l:room_on("director")
			assert.is_false(l:status().off)
		end)

		it("Director's word changes nothing where it is not the room's: a followed room that answers, a second "
			.. "output, a source it does not know", function()
			h.wiring_now, h.followed_now, h.room_now = "behind_receiver", true, "off"
			l:room_off("room")
			l:room_on("director")
			assert.is_true(l:status().off)
			h.wiring_now = "second_output"
			l:room_on("director")
			assert.is_true(l:status().off)
			h.wiring_now, h.followed_now, h.room_now = "in_line", false, "unknown"
			l:room_on("room")
			l:room_on(nil)
			assert.is_true(l:status().off)
			start("manual")
			assert.is_true(l:status().armed, "the room is still off: LC16")
		end)

		it("behind a receiver picked to Follow Room None, the followed room's off stays until Director's ON (LC31)",
			function()
				h.wiring_now, h.followed_now, h.room_now = "behind_receiver", true, "off"
				l:baseline("off")
				h.followed_now, h.room_now = false, "unknown"
				l:followed()
				start("manual") -- a keypad's Hue Sync with the room off
				land()
				assert.is_true(l:status().armed, "the room is off: LC16")
				l:room_on("director")
				start("manual")
				land()
				assert.is_false(l:status().armed)
				start("av")
				assert.equal(4, #h.sent)
			end)

		it("a manual start while the room is off whose write waits until the room is on: that write spends it",
			function()
				l:room_off("director")
				h.busy = true
				start("manual")
				assert.equal(0, #h.sent)
				h.busy, h.room_now = false, "on" -- Room On to a Do not sync source
				read()
				assert.equal(2, #h.sent)
				assert.is_false(l:status().armed)
			end)
	end)

	describe("driver start and the record (3.7)", function()
		it("no room followed: a box syncing at the first read spends a record that is not off (LC21, LC23)",
			function()
				read()
				assert.is_false(l:status().armed)
				start("av")
				assert.equal(0, #h.sent)
			end)

		it("no room followed: with off set the record stays armed at a syncing first read (LC16)", function()
			stored({ id = ID, armed = true, claims = {}, off = true })
			new_levels()
			read()
			assert.is_true(l:status().armed)
			start("av")
			assert.equal(2, #h.sent)
		end)

		it("no record, the first read not syncing: armed, and the first start writes (LC23)", function()
			read(REST)
			assert.is_true(l:status().armed)
			start("av")
			assert.equal(2, #h.sent)
		end)

		it("a start that lands at the first read writes: the driver saw that session begin", function()
			start("av")
			assert.equal(2, #h.sent)
		end)

		it("the record survives a restart: spent stays spent, armed stays armed (3.1)", function()
			start("av")
			land()
			new_levels() -- a Director restart in the middle of a film
			read()
			start("av")
			assert.equal(2, #h.sent)
			l:room_off("director")
			new_levels()
			read(REST)
			assert.is_true(l:status().armed)
			assert.is_true(l:status().off)
			start("av")
			assert.equal(4, #h.sent)
		end)

		it("a followed room's baseline off: armed and off; claims kept when it was armed, cleared when spent",
			function()
				h.wiring_now, h.followed_now = "behind_receiver", true
				stored({ id = ID, armed = true, claims = { brightness = true }, off = false })
				new_levels()
				l:baseline("off")
				local s = l:status()
				assert.is_true(s.armed)
				assert.is_true(s.off)
				assert.is_true(s.claims.brightness)
				stored({ id = ID, armed = false, claims = { video = true }, off = false })
				new_levels()
				l:baseline("off")
				s = l:status()
				assert.is_true(s.armed)
				assert.is_true(s.off)
				assert.is_false(s.claims.video)
				assert.same({ id = ID, armed = true, claims = {}, off = true }, h.store[levels.KEY])
			end)

		it("a followed room's baseline watch or listen: spent, off cleared; a session is never overridden", function()
			for _, kind in ipairs({ "watch", "listen" }) do
				h = new_harness()
				h.wiring_now, h.followed_now, h.room_now = "second_output", true, "on"
				stored({ id = ID, armed = true, claims = {}, off = true })
				new_levels()
				l:baseline(kind)
				assert.is_false(l:status().armed, kind)
				assert.is_false(l:status().off, kind)
				start("follow")
				assert.equal(0, #h.sent, kind)
			end
		end)

		it("a followed room's baseline unknown: as persisted", function()
			h.wiring_now, h.followed_now = "second_output", true
			stored({ id = ID, armed = false, claims = { game = true }, off = true })
			new_levels()
			l:baseline("unknown")
			local s = l:status()
			assert.is_false(s.armed)
			assert.is_true(s.off)
			assert.is_true(s.claims.game)
		end)

		it("with a followed room the first read's sync does not spend it: the baseline decides", function()
			h.wiring_now, h.followed_now = "second_output", true
			read()
			assert.is_true(l:status().armed)
		end)

		it("the dealer's pick: armed, claims cleared; that pick's baseline changes nothing; its catch-up start"
			.. " writes (LC31)", function()
			h.wiring_now, h.followed_now, h.room_now = "second_output", true, "on"
			l:baseline("watch")
			l:claim("brightness")
			assert.is_false(l:status().armed)
			l:followed()
			assert.is_true(l:status().armed)
			assert.is_false(l:status().claims.brightness)
			l:baseline("watch") -- the pick's own first state: changes nothing
			assert.is_true(l:status().armed)
			start("follow")
			assert.equal(2, #h.sent)
			land()
			l:room_off("room")
			l:baseline("watch") -- a later baseline (W22, W16) applies again
			assert.is_false(l:status().armed)
		end)

		it("a pick to None arms the record and leaves later baselines alone", function()
			h.wiring_now, h.followed_now = "second_output", true
			l:baseline("watch")
			h.followed_now = false
			l:followed()
			assert.is_true(l:status().armed)
			h.followed_now = true
			l:baseline("watch")
			assert.is_false(l:status().armed)
		end)

		it("what comes before the box is trusted applies, in order, once its record loads", function()
			h.id = nil
			h.wiring_now, h.followed_now = "behind_receiver", true
			stored({ id = ID, armed = false, claims = { video = true }, off = false })
			new_levels()
			l:baseline("off")
			l:claim("brightness")
			assert.same({ id = ID, armed = false, claims = { video = true }, off = false }, h.store[levels.KEY])
			h.id = ID
			read(REST)
			local s = l:status()
			assert.is_true(s.armed)
			assert.is_true(s.off)
			assert.same({ brightness = true, video = false, game = false, music = false }, s.claims)
		end)

		it("Forget Pairing and a new pairing: the record goes and the next box starts as a new one (LC32)",
			function()
				start("av")
				land()
				l:reset("forget")
				assert.same({ levels.KEY }, h.deletes)
				assert.is_nil(h.store[levels.KEY])
				assert.is_true(l:status().armed)
				read(REST) -- the first read again
				start("av")
				assert.equal(4, #h.sent)
				land()
				l:reset("box")
				assert.same({ levels.KEY, levels.KEY }, h.deletes)
				read() -- a new box that syncs at its first read: a session may run
				assert.is_false(l:status().armed)
			end)

		it("another box's record is never applied", function()
			stored({ id = OTHER_ID, armed = false, claims = { brightness = true }, off = false })
			new_levels()
			read(REST)
			assert.is_true(l:status().armed)
			assert.is_false(l:status().claims.brightness)
			start("av")
			assert.equal(2, #h.sent)
			assert.equal(ID, h.store[levels.KEY].id)
		end)

		it("a box id that changes at run time starts afresh (B7, B8)", function()
			start("av")
			land()
			h.id = OTHER_ID
			read(REST)
			assert.is_true(l:status().armed)
			assert.is_nil(l:status().last)
		end)

		it("a record that is not a table, or a broken one, is the no-record case", function()
			stored("broken")
			new_levels()
			read(REST)
			assert.is_true(l:status().armed)
			stored({ id = ID, armed = "no", claims = "x", off = 1 })
			new_levels()
			read(REST)
			assert.is_true(l:status().armed)
			assert.is_false(l:status().off)
		end)
	end)

	describe("the old holds key (2.2, LC35)", function()
		it("deletes syncbox_period_holds once at new, with a debug line", function()
			h.store[levels.OLD_KEY] = { v = 1, holds = {} }
			new_levels()
			assert.same({ levels.OLD_KEY }, h.deletes)
			assert.is_nil(h.store[levels.OLD_KEY])
			assert.truthy(has_line("syncbox_period_holds"))
			new_levels()
			assert.same({ levels.OLD_KEY }, h.deletes)
		end)

		it("deletes nothing when the key is absent", function()
			assert.same({}, h.deletes)
		end)
	end)

	describe("status and describe (4.3)", function()
		it("reports the record, the session and the last outcome", function()
			assert.same({ armed = true, off = false, claims = { brightness = false, video = false, game = false,
				music = false }, tries = 0 }, l:status())
			assert.same({ "levels: armed; not due; claims none; tries 0 of 2; last none" }, l:describe())
			l:room_off("director")
			assert.same({ "levels: armed, room off; not due; claims none; tries 0 of 2; last none" }, l:describe())
			l:started("av")
			assert.equal("av", l:status().due)
			assert.same({ "levels: armed; due (av); claims none; tries 0 of 2; last none" }, l:describe())
			read()
			c4.advance(1000)
			land()
			c4.advance(12000)
			l:claim("brightness")
			local s = l:status()
			assert.same({ at = s.last.at, outcome = "ok", sent = { "brightness", "video", "game", "music" } }, s.last)
			assert.same({ "levels: spent; not due; claims brightness; tries 1 of 2; last ok (brightness, video, game,"
				.. " music) 12 s ago" }, l:describe())
		end)

		it("says when no box is paired yet", function()
			h.id = nil
			new_levels()
			assert.same({ "levels: no paired box yet" }, l:describe())
		end)

		it("says a retry is due", function()
			start("av")
			h.answer(false, "not landed")
			h.busy = true
			read()
			assert.same({ "levels: spent; due (av, once more); claims none; tries 1 of 2; last not landed (brightness,"
				.. " video, game, music) 0 s ago" }, l:describe())
		end)
	end)

	describe("#613: edge() and off_prior() for the sync box's triggers (restore 5.8b)", function()
		local WIRINGS = { "in_line", "behind_receiver", "second_output" }
		local ROOMS = { "off", "on", "bypass", "unknown" }

		it("edge() is _is_edge's answer for every source, wiring, followed room and room() state", function()
			local n = 0
			for _, wiring in ipairs(WIRINGS) do
				for _, followed in ipairs({ true, false }) do
					for _, room_now in ipairs(ROOMS) do
						h.wiring_now, h.followed_now, h.room_now = wiring, followed, room_now
						for _, source in ipairs({ "director", "room", "stop", "other" }) do
							assert.equal(l:_is_edge(source), l:edge(source),
								string.format("%s, %s, %s, %s", wiring, tostring(followed), room_now, tostring(source)))
							n = n + 1
						end
						assert.is_false(l:edge(nil))
					end
				end
			end
			assert.equal(3 * 2 * 4 * 4, n)
		end)

		it("edge() follows 3.4's table: Director's OFF in line, the followed room elsewhere, a stop on a"
			.. " second output with no room", function()
			h.wiring_now = "in_line"
			assert.is_true(l:edge("director"))
			assert.is_false(l:edge("room"))
			assert.is_false(l:edge("stop"))
			h.wiring_now, h.followed_now, h.room_now = "behind_receiver", true, "on"
			assert.is_false(l:edge("director"), "while the room answers it is not Room Off")
			assert.is_true(l:edge("room"))
			h.followed_now, h.room_now = false, "unknown"
			assert.is_true(l:edge("director"), "Follow Room None: Director's OFF")
			h.wiring_now = "second_output"
			assert.is_true(l:edge("stop"))
			assert.is_false(l:edge("director"))
			h.followed_now, h.room_now = true, "off"
			assert.is_false(l:edge("stop"), "a followed room that answers is the edge, not a stop")
			assert.is_true(l:edge("room"))
		end)

		it("edge() and off_prior() change nothing: no write, no cancel, no read of the box's state kept", function()
			stored({ id = ID, armed = false, claims = { brightness = true }, off = true })
			h.wiring_now, h.room_now = "in_line", "unknown"
			local before = h.store[levels.KEY]
			for _ = 1, 3 do
				l:edge("director")
				l:edge("stop")
				l:off_prior()
			end
			assert.equal(before, h.store[levels.KEY], "the stored record is the same table")
			assert.same({}, h.cancels)
			assert.same({}, h.deletes)
			assert.same({}, h.sent)
			assert.same({}, h.soons)
			assert.same({ armed = false, off = true, due = nil, claims = { brightness = true, video = false,
				game = false, music = false }, tries = 0, last = nil }, l:status())
		end)

		it("off_prior() is room() off, or room() unknown with the record's off; never on or bypass", function()
			stored({ id = ID, armed = true, claims = {}, off = true })
			l:status() -- the record loads
			for _, case in ipairs({ { "off", true }, { "on", false }, { "bypass", false }, { "unknown", true } }) do
				h.room_now = case[1]
				assert.equal(case[2], l:off_prior(), case[1])
				assert.equal(l:_off_now(), l:off_prior(), "the same answer as 3.2 step 3: " .. case[1])
			end
			stored({ id = ID, armed = true, claims = {}, off = false })
			new_levels()
			l:status()
			h.room_now = "unknown"
			assert.is_false(l:off_prior(), "unknown and not off: not positively off (RC91)")
			assert.equal(l:_off_now(), l:off_prior())
			h.room_now = "off"
			assert.is_true(l:off_prior())
		end)

		it("off_prior() reads #603's persisted off before the record loads, for the paired box only", function()
			stored({ id = ID, armed = true, claims = {}, off = true })
			new_levels()
			h.room_now = "unknown"
			assert.is_nil(l.rec, "nothing loaded yet")
			assert.is_true(l:off_prior())
			assert.is_nil(l.rec, "a peek: still nothing loaded")
			stored({ id = OTHER_ID, armed = true, claims = {}, off = true })
			assert.is_false(l:off_prior(), "another box's record says nothing of this room")
			stored({ id = ID, armed = true, claims = {}, off = true })
			h.id = nil
			assert.is_false(l:off_prior(), "no trusted box: the record cannot be judged")
			h.room_now = "off"
			assert.is_true(l:off_prior(), "room() still counts")
		end)

		it("off_prior() is read before a signal clears it: Director's ON in line clears the record's off", function()
			stored({ id = ID, armed = true, claims = {}, off = true })
			new_levels()
			h.wiring_now, h.room_now = "in_line", "unknown"
			assert.is_true(l:off_prior(), "read first: the room was off")
			l:room_on("director")
			assert.is_false(l:off_prior(), "after the signal it is not")
			assert.is_false(l:status().off)
		end)

		it("off_prior() after the off edge: Director's OFF in line sets the record's off", function()
			start("av")
			land()
			h.room_now = "unknown"
			assert.is_false(l:off_prior())
			l:room_off("director")
			assert.is_true(l:off_prior())
			l:room_off("stop") -- not an edge in line: changes nothing
			assert.is_true(l:off_prior())
		end)

		it("a dependency that raises reads false and is logged, never an error", function()
			h.deps.wiring = function() error("no wiring") end
			h.deps.room = function() error("no room") end
			new_levels()
			assert.is_true(l:edge("director"), "a wiring that cannot be read counts as in line, as _is_edge does")
			assert.is_false(l:off_prior())
			h.deps.box_id = function() error("no id") end
			new_levels()
			assert.is_false(l:off_prior())
			l._is_edge = function() error("broken") end
			assert.is_false(l:edge("director"))
			assert.truthy(has_line("levels: edge() failed"))
		end)
	end)

	describe("the module's own rules (9.2)", function()
		it("makes no C4 call: a whole session runs with a C4 that refuses every call", function()
			rawset(_G, "C4", setmetatable({}, { __index = function(_, k) error("C4." .. tostring(k) .. " called", 2) end }))
			new_levels()
			start("av")
			land()
			l:room_off("director")
			start("manual")
			land()
			assert.equal(4, #h.sent)
			assert.is_nil(has_line("levels failed"))
		end)

		it("a dependency that fails never breaks a read or a start", function()
			h.deps.notify = function() error("no") end
			h.deps.soon = function() error("no") end
			h.deps.persist_set = function() error("no") end
			new_levels()
			start("av")
			land()
			assert.equal(2, #h.sent)
			assert.is_nil(has_line("levels failed"))
		end)

		it("takes constants from the specs", function()
			new_levels({ TRIES = 1, BRIGHTNESS = 180 })
			start("av")
			assert.same({ brightness = 180 }, h.sent[1].fields)
			h.answer(false, "not landed")
			read()
			assert.equal(2, #h.sent)
			assert.equal(1, #h.says)
		end)
	end)
end)
