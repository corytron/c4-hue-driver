-- syncbox/triggers.lua (#613, docs/syncbox-restore-design.md 2.2, 5.7, 5.8b; writer M of 6.1): the
-- room session's four moments as the Hue Sync Box driver tells them to the bridge. room_on only from a
-- room positively off (RC91), never for a source change while on (RC92), one event for several signals
-- with the first signal's time (RC93), the followed room's first change read before its settle clears
-- it (room.lua's third argument), room_off at exactly #603's edge in each wiring
-- (docs/syncbox-levels-design.md 3.4), the user's start and stop with programming's effective direction
-- and P:button's via (RC95, RC98), the second output with no room giving one user_disable and not two,
-- nothing sent with no area or no bound bridge, the view for HELLO and STATE, and the ambient verdict
-- on every event. The real syncbox/levels.lua decides the edges (its stand-ins are the levels spec's:
-- wiring, followed room, room(), the store); the real syncbox/room.lua and syncbox/programming.lua
-- feed it in the last parts. Placeholders only: box id 0A1B2C3D4E5F, area
-- 6a7b8c9d-0000-4000-8000-0000000ea001, rooms and devices made up.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local ID = "0A1B2C3D4E5F"
local AREA = "6a7b8c9d-0000-4000-8000-0000000ea001"

describe("syncbox/triggers.lua (#613)", function()
	local triggers, levels, c4, env, h, l, t, told, lines

	-- What the driver gives the levels module (the levels spec's stand-ins, cut to what the edges read).
	local function new_levels()
		h.deps = {
			now = function() return c4.now_ms end,
			log = log,
			persist_get = function(key) return h.store[key] end,
			persist_set = function(key, value) h.store[key] = value end,
			persist_delete = function(key) h.store[key] = nil end,
			box_id = function() return h.id end,
			send = function() return true end,
			cancel = function() end,
			idle = function() return true end,
			blocked = function() return false end,
			wiring = function() return h.wiring end,
			followed = function() return h.followed end,
			room = function() return h.room end,
		}
		l = levels.new(h.deps)
		return l
	end

	local function new_t(extra)
		local deps = {
			send = function(event, info)
				told[#told + 1] = { event = event, at = info.at, via = info.via, ambient = info.ambient }
				return h.send_result
			end,
			area = function() return h.area end,
			bound = function() return h.bound end,
			now_ms = function() return c4.now_ms end,
			ambient = function(at)
				h.ambient_asked[#h.ambient_asked + 1] = at
				return h.ambient
			end,
			levels = l,
			log = log,
		}
		for k, v in pairs(extra or {}) do
			deps[k] = v
		end
		t = triggers.new(deps)
		return t
	end

	local function events()
		local out = {}
		for i, e in ipairs(told) do
			out[i] = e.event
		end
		return out
	end

	local function has_line(text)
		for _, line in ipairs(lines) do
			if line:find(text, 1, true) then return line end
		end
		return nil
	end

	-- The box's wiring and its room as the levels read them; `off` the persisted record's flag.
	local function wired(wiring, followed, room, off)
		h.wiring, h.followed, h.room = wiring, followed, room
		if off ~= nil then
			h.store[levels.KEY] = { id = ID, armed = true, claims = {}, off = off }
		end
		new_levels()
		new_t()
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4, env = fake.install_c4()
		for _, m in ipairs({ "syncbox.triggers", "syncbox.levels", "syncbox.room", "syncbox.programming" }) do
			package.loaded[m] = nil
		end
		triggers, levels = require("syncbox.triggers"), require("syncbox.levels")
		told = {}
		h = { store = {}, id = ID, wiring = "in_line", followed = false, room = "unknown", area = AREA, bound = true,
			send_result = true, ambient = nil, ambient_asked = {} }
		new_levels()
		new_t()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("the module", function()
		it("needs a send, and has its constants", function()
			assert.has_error(function() triggers.new({}) end)
			assert.has_error(function() triggers.new() end)
			assert.equal(5000, triggers.SAME_POWER_ON_MS)
			assert.equal(10000, triggers.FIRST_MAX_MS)
			assert.same({ director = "director", room = "room", follow = "room", stop = "stop" }, triggers.SOURCES)
		end)

		it("persists nothing of its own and makes no C4 call of its own when given a clock", function()
			wired("in_line", false, "off")
			local before = {}
			for k, v in pairs(h.store) do before[k] = v end
			local calls = #c4.calls
			t:room("on", "director")
			t:user("disable", "navigator")
			t:room("off", "director")
			t:view()
			assert.same({ "room_on", "user_disable", "room_off" }, events())
			assert.equal(calls, #c4.calls, "no C4 call")
			for k in pairs(h.store) do
				assert.is_truthy(k == levels.KEY or before[k] ~= nil, "nothing stored but the levels' own: " .. k)
			end
		end)
	end)

	describe("room_on (5.8b, RC91 to RC93)", function()
		it("in line: Director's ON from a room positively off (av.lua's is_off: room() off) is one room_on, at now",
			function()
				wired("in_line", false, "off")
				assert.is_true(t:room("on", "director"))
				assert.same({ { event = "room_on", at = c4.now_ms, via = "director" } }, told)
			end)

		it("in line after a restart: room() unknown with #603's persisted off is positively off", function()
			wired("in_line", false, "unknown", true)
			assert.is_true(t:room("on", "director"))
			assert.same({ "room_on" }, events())
		end)

		it("RC91: from unknown (the driver just started, no persisted off) there is no room_on", function()
			wired("in_line", false, "unknown", false)
			assert.is_false(t:room("on", "director"))
			assert.same({}, told)
			assert.truthy(has_line("was not known to be off: no room_on (RC91, RC92)"))
			wired("in_line", false, "unknown")
			h.id = nil -- the box not trusted yet: the record cannot be judged
			assert.is_false(t:room("on", "director"))
			assert.same({}, told)
		end)

		it("RC92: a source change while the room is on is no room_on (SET_INPUT while on, watch to watch)",
			function()
				wired("in_line", false, "on")
				assert.is_false(t:room("on", "director"))
				wired("behind_receiver", true, "on")
				assert.is_false(t:room("on", "room", c4.now_ms - 1000, "watch"))
				wired("second_output", true, "on")
				assert.is_false(t:room("on", "follow", c4.now_ms - 1000, "listen"))
				assert.same({}, told)
			end)

		it("behind a receiver with no room that answers: Director's ON is the room's signal", function()
			wired("behind_receiver", false, "unknown", true)
			assert.is_true(t:room("on", "director"))
			assert.same({ "room_on" }, events())
		end)

		it("behind a receiver with a room that answers: the followed room leaving off, at its first change", function()
			-- av.lua reads the room module's new state when the change is reported: room() reads on already.
			wired("behind_receiver", true, "on")
			local first = c4.now_ms - 1000
			assert.is_true(t:room("on", "room", first, "off"))
			assert.same({ { event = "room_on", at = first, via = "room" } }, told)
			-- Director's ON there is not the room's signal (the room answers).
			wired("behind_receiver", true, "off")
			assert.is_false(t:room("on", "director"))
			assert.equal(1, #told)
		end)

		it("second output with a followed room: the room leaving off (follow.lua still reads it off)", function()
			wired("second_output", true, "off")
			local first = c4.now_ms - 1200
			assert.is_true(t:room("on", "follow", first, "off"))
			assert.same({ { event = "room_on", at = first, via = "follow" } }, told)
			wired("second_output", true, "off")
			assert.is_false(t:room("on", "director"), "Director sends a second output nothing that counts")
		end)

		it("the followed room's prior alone: off from prev.kind, unknown falls back to the levels", function()
			wired("second_output", true, "unknown", true)
			assert.is_true(t:room("on", "follow", nil, "unknown"), "#603's persisted off: positively off")
			wired("second_output", true, "unknown", false)
			assert.is_false(t:room("on", "follow", nil, "unknown"), "RC91: from unknown, nothing")
		end)

		it("RC93: ON, then SET_INPUT video and audio: one event, the first defines at", function()
			wired("in_line", false, "off")
			local first = c4.now_ms
			assert.is_true(t:room("on", "director"))
			-- What the driver does next: the levels hear ON, av.lua clears is_off.
			l:room_on("director")
			h.room = "on"
			c4.advance(15)
			assert.is_false(t:room("on", "director"))
			c4.advance(15)
			assert.is_false(t:room("on", "director"))
			assert.same({ { event = "room_on", at = first, via = "director" } }, told)
		end)

		it("RC93: a second signal within SAME_POWER_ON_MS is the same power-on even while the evidence lags",
			function()
				wired("in_line", false, "off")
				assert.is_true(t:room("on", "director"))
				c4.advance(triggers.SAME_POWER_ON_MS - 1)
				assert.is_false(t:room("on", "director"), "room() still reads off: one power-on all the same")
				assert.truthy(has_line("one power-on (RC93)"))
				-- After an off edge the next power-on is a new one, however soon.
				t:room("off", "director")
				c4.advance(10)
				assert.is_true(t:room("on", "director"))
				assert.same({ "room_on", "room_off", "room_on" }, events())
			end)

		it("takes first_ms as at only for a time at most FIRST_MAX_MS before now", function()
			for _, case in ipairs({ { -500, -500 }, { 0, 0 }, { 300, 0 }, { -(triggers.FIRST_MAX_MS + 1), 0 },
				{ "x", 0 } }) do
				wired("second_output", true, "off")
				told = {}
				local first = type(case[1]) == "number" and c4.now_ms + case[1] or case[1]
				t:room("on", "follow", first, "off")
				assert.equal(c4.now_ms + case[2], told[1].at, tostring(case[1]))
			end
			wired("in_line", false, "off")
			told = {}
			t:room("on", "director", nil)
			assert.equal(c4.now_ms, told[1].at, "Director's command: at once")
		end)

		it("a capture trigger clears an earlier user_disable", function()
			wired("second_output", false, "unknown")
			t:user("disable", "navigator")
			t:user("enable", "navigator")
			told = {}
			t:room("off", "stop")
			assert.same({ "room_off" }, events(), "the enable came after the disable: the stop is told")
		end)
	end)

	describe("room_off at #603's edge in each wiring (3.4)", function()
		it("in line: Director's OFF; not the followed room, not a stop", function()
			wired("in_line", false, "on")
			assert.is_false(t:room("off", "room"))
			assert.is_false(t:room("off", "stop"))
			assert.is_true(t:room("off", "director"))
			assert.same({ { event = "room_off", at = c4.now_ms, via = "director" } }, told)
		end)

		it("in line: Room Off is DISCONNECT_OUTPUT, then OFF; the disconnect alone is no signal", function()
			wired("in_line", false, "on")
			assert.is_false(t:room("off", "disconnect"))
			assert.is_false(t:room("off", nil))
			assert.same({}, told)
			c4.advance(15)
			assert.is_true(t:room("off", "director"))
			assert.same({ "room_off" }, events())
		end)

		it("behind a receiver with a room that answers: the followed room going off, not Director's OFF", function()
			wired("behind_receiver", true, "on")
			assert.is_false(t:room("off", "director"), "while the room listens it is not Room Off (#536)")
			h.room = "off"
			assert.is_true(t:room("off", "room"))
			assert.same({ { event = "room_off", at = c4.now_ms, via = "room" } }, told)
		end)

		it("behind a receiver with no room that answers: Director's OFF", function()
			wired("behind_receiver", false, "unknown")
			assert.is_true(t:room("off", "director"))
			wired("behind_receiver", true, "unknown") -- a followed room that does not answer (W16)
			assert.is_true(t:room("off", "director"))
			assert.same({ "room_off", "room_off" }, events())
		end)

		it("second output with a room that answers: the followed room going off; a stop is not the edge", function()
			wired("second_output", true, "on")
			assert.is_false(t:room("off", "stop"))
			assert.is_false(t:room("off", "director"))
			h.room = "off"
			assert.is_true(t:room("off", "follow"))
			assert.same({ "room_off" }, events())
		end)

		it("second output with no room: a Control4 stop that lands, told once: the user_disable stands for it",
			function()
				wired("second_output", false, "unknown")
				assert.is_true(t:user("disable", "programming"))
				-- The stop lands: the levels make it the edge; the user_disable already told it.
				assert.is_true(l:edge("stop"))
				assert.is_false(t:room("off", "stop"))
				assert.same({ "user_disable" }, events(), "one user_disable and not two events")
				assert.truthy(has_line("told as user_disable already: once, not twice"))
			end)

		it("second output with no room: Apply Sync Settings with Stop (no user_disable) lands as room_off", function()
			wired("second_output", false, "unknown")
			t:user("enable", "navigator")
			told = {}
			assert.is_true(t:room("off", "stop"))
			assert.same({ { event = "room_off", at = c4.now_ms, via = "stop" } }, told)
		end)

		it("the levels' answer is the one the room_off acts on, for every wiring and source", function()
			for _, wiring in ipairs({ "in_line", "behind_receiver", "second_output" }) do
				for _, followed in ipairs({ true, false }) do
					for _, room in ipairs({ "on", "off", "unknown" }) do
						for _, via in ipairs({ "director", "room", "follow", "stop" }) do
							wired(wiring, followed, room)
							told = {}
							local edge = l:edge(triggers.SOURCES[via])
							assert.equal(edge, t:room("off", via),
								string.format("%s %s %s %s", wiring, tostring(followed), room, via))
							assert.equal(edge and 1 or 0, #told)
						end
					end
				end
			end
		end)
	end)

	describe("the user's start and stop (RC95, RC98)", function()
		it("tells user_enable and user_disable at once, with via navigator or programming", function()
			assert.is_true(t:user("enable", "navigator"))
			c4.advance(2000)
			assert.is_true(t:user("disable", "programming"))
			assert.same({ { event = "user_enable", at = c4.now_ms - 2000, via = "navigator" },
				{ event = "user_disable", at = c4.now_ms, via = "programming" } }, told)
		end)

		it("reads any other via as programming, and tells nothing for another kind", function()
			t:user("enable", nil)
			t:user("disable", "keypad")
			assert.same({ "programming", "programming" }, { told[1].via, told[2].via })
			assert.is_false(t:user("toggle", "navigator"))
			assert.is_false(t:user(nil))
			assert.equal(2, #told)
		end)

		it("is told in any wiring and whatever the room: a click with the room off is a session (RC100)", function()
			for _, wiring in ipairs({ "in_line", "behind_receiver", "second_output" }) do
				wired(wiring, false, "off", true)
				assert.is_true(t:user("enable", "navigator"), wiring)
			end
			assert.same({ "user_enable", "user_enable", "user_enable" }, events())
		end)
	end)

	describe("what is sent, and when nothing is", function()
		it("nothing with no area or no bound bridge; the room's view moves all the same", function()
			wired("in_line", false, "off")
			h.area = nil
			assert.is_false(t:room("on", "director"))
			assert.truthy(has_line("room_on (via director) not told: the box has no entertainment area"))
			assert.equal("on", (function() h.room = "unknown"; l:room_on("director"); return t:view() end)())
			h.area, h.bound = AREA, false
			assert.is_false(t:user("enable", "navigator"))
			assert.truthy(has_line("user_enable (via navigator) not told: no Hue Bridge bound"))
			h.area = ""
			h.bound = true
			assert.is_false(t:room("off", "director"))
			assert.same({}, told)
			assert.equal("off", (function() h.room = "off"; return t:view() end)())
		end)

		it("a send that did not go out is false; a missing bound() leaves it to the send", function()
			wired("in_line", false, "off")
			h.send_result = false
			assert.is_false(t:room("on", "director"))
			assert.equal(1, #told, "the send was asked")
			new_t({ bound = false })
			h.send_result = true
			assert.is_true(t:user("enable", "navigator"))
		end)

		it("every event carries the wall sensor's verdict when it gives one, asked as of the event's at", function()
			wired("second_output", true, "off")
			h.ambient = "bright"
			local first = c4.now_ms - 900
			t:room("on", "follow", first, "off")
			assert.equal("bright", told[1].ambient)
			assert.same({ first }, h.ambient_asked, "the snapshot is asked as of the first signal")
			h.ambient = "dim"
			t:user("disable", "navigator")
			assert.equal("dim", told[2].ambient)
			for _, v in ipairs({ "overcast", 40, false }) do
				h.ambient = v
				t:user("enable", "navigator")
				assert.is_nil(told[#told].ambient, tostring(v))
			end
			new_t({ ambient = function() error("no sensor") end })
			t:user("enable", "navigator")
			assert.is_nil(told[#told].ambient)
			assert.truthy(has_line("triggers: ambient() failed"))
		end)

		it("a dependency or the levels that raise never raise out of the module", function()
			new_t({ send = function() error("link gone") end })
			wired("in_line", false, "off")
			new_t({ send = function() error("link gone") end, area = function() error("no model") end })
			assert.is_false(t:room("on", "director"))
			new_t({ send = function() error("link gone") end })
			assert.is_false(t:user("enable", "navigator"))
			assert.truthy(has_line("triggers: send() failed"))
			new_t({ levels = { edge = function() error("broken") end, off_prior = function() error("broken") end } })
			assert.is_false(t:room("on", "director"))
			assert.equal("unknown", t:view())
			new_t({ levels = false })
			assert.is_false(t:room("off", "director"), "no levels: no edge can be judged")
			new_t({ now_ms = function() error("no clock") end })
			assert.is_true(t:user("enable", "navigator"))
		end)
	end)

	describe("the view for HELLO and STATE (5.7)", function()
		it("is off only while the levels say the room is positively off", function()
			wired("in_line", false, "off")
			assert.equal("off", t:view())
			wired("in_line", false, "unknown", true)
			assert.equal("off", t:view(), "#603's persisted off")
			wired("in_line", false, "unknown", false)
			assert.equal("unknown", t:view(), "nothing known: never guessed off")
		end)

		it("is on after a power-on signal of this run, edge or not, and off again after the off edge", function()
			wired("in_line", false, "off")
			t:room("on", "director")
			l:room_on("director")
			h.room = "unknown"
			assert.equal("on", t:view())
			wired("in_line", false, "on")
			t:room("on", "director") -- a source change while on: no event, the room is on
			h.room = "unknown"
			assert.equal("on", t:view())
			t:room("off", "director")
			l:room_off("director")
			assert.equal("off", t:view())
		end)

		it("a room() that reads on wins over a remembered off: unknown, never off", function()
			wired("in_line", false, "on")
			t:room("off", "director")
			assert.equal("unknown", t:view(), "the levels say the room is on now; nothing to say off")
		end)
	end)

	-- The followed room's real watcher feeds the triggers as the driver will (5.9): on_change(state,
	-- prev, first_ms), the change reported after its 1 s settle with `at` the first change's time.
	describe("with syncbox/room.lua's settle (5.8b)", function()
		local BEDROOM, APPLE = 38, 120

		it("a followed room's power-on is sent about a second after its first signal, at that signal", function()
			local room_mod = require("syncbox.room")
			fake.add_room(BEDROOM, "Bedroom")
			wired("behind_receiver", true, "unknown")
			local r = room_mod.new({
				timer = function(ms, fn) return C4:SetTimer(ms, fn) end,
				now = function() return c4.now_ms end,
				log = log,
				on_change = function(state, prev, first_ms)
					h.room = state.kind == "off" and "off" or "on" -- av.lua reads the room module's new state
					if state.kind == "off" then
						t:room("off", "room")
						l:room_off("room")
					elseif state.kind == "watch" or state.kind == "listen" then
						t:room("on", "room", first_ms, prev and prev.kind or nil)
					end
				end,
			})
			env.OnWatchedVariableChanged = function(device, variable, value) r:on_variable(device, variable, value) end
			r:follow(BEDROOM, "Bedroom")
			c4.advance(room_mod.BASELINE_MS)
			local first = c4.now_ms
			fake.room_variable(BEDROOM, 1002, APPLE)
			c4.advance(300)
			fake.room_variable(BEDROOM, 1000, APPLE)
			assert.same({}, told, "nothing before the settle")
			c4.advance(room_mod.SETTLE_MS)
			assert.same({ { event = "room_on", at = first, via = "room" } }, told)
			assert.equal(first + 300 + room_mod.SETTLE_MS, c4.now_ms, "sent about a second after at")
			-- A source change while on: nothing; Room Off: room_off at the settle.
			fake.room_variable(BEDROOM, 1000, APPLE + 1)
			c4.advance(room_mod.SETTLE_MS)
			assert.equal(1, #told)
			fake.room_variable(BEDROOM, 1000, 0)
			c4.advance(room_mod.SETTLE_MS)
			assert.same({ "room_on", "room_off" }, events())
			-- The next power-on is an edge again.
			fake.room_variable(BEDROOM, 1000, APPLE)
			c4.advance(room_mod.SETTLE_MS)
			assert.same({ "room_on", "room_off", "room_on" }, events())
		end)
	end)

	-- programming.lua's Start Sync and Stop Sync tell deps.user, which the driver wires to t:user (5.9).
	describe("with syncbox/programming.lua (5.8b)", function()
		local p, sets, current

		before_each(function()
			local programming = require("syncbox.programming")
			sets = {}
			current = { syncing = false, mode = "passthrough", last_sync_mode = "video" }
			p = programming.new({
				queue = {
					set = function(_, fields, tag)
						sets[#sets + 1] = { fields = fields, tag = tag, told = #told }
						return true
					end,
					target = function() return {} end,
				},
				model_now = function() return current end,
				user = function(kind, via) return t:user(kind, via) end,
				log = log,
				set_variable = function() end, fire_event = function() end,
				add_variable = function() end, persist_get = function() end, persist_set = function() end,
			})
		end)

		it("the Hue Sync button tells one event in the effective direction, via navigator, before the write",
			function()
				p:button("Hue Sync")
				assert.same({ { event = "user_enable", at = c4.now_ms, via = "navigator" } }, told)
				assert.equal(1, sets[1].told, "told before the write was queued")
				current = { syncing = true, mode = "video" }
				p:button("Hue Sync")
				assert.same({ "user_enable", "user_disable" }, events())
			end)

		it("programming's Start, Stop and Toggle Sync are via programming; a toggle is one event", function()
			p:command("Start Sync", {})
			p:command("Toggle Sync", {}) -- the start is not read yet: the box is still at rest, a start again
			current = { syncing = true, mode = "video" }
			p:command("Toggle Sync", {})
			p:command("Stop Sync", {})
			assert.same({ "user_enable", "user_enable", "user_disable", "user_disable" }, events())
			for _, e in ipairs(told) do
				assert.equal("programming", e.via)
			end
		end)

		it("a stop the driver issues itself (straight to the queue) and the other commands tell nothing", function()
			-- The plan stop, the cure, the re-seat and the guard write through the queue, not programming.
			sets[#sets + 1] = { fields = { syncActive = false }, tag = { kind = "plan_stop" } }
			p:command("Set Intensity", { Intensity = "High" })
			p:button("Sync Brighter")
			p:command("Apply Sync Settings", { Sync = "Stop" })
			assert.same({}, told)
		end)
	end)
end)
