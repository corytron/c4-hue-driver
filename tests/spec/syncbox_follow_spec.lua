-- syncbox/follow.lua (#557, docs/hdmi-sync-stage3-design.md §2 and §4;
-- design hdmi-sync-design.md §5.8; research docs/syncbox-wirings-research.md
-- §4.2, §5 and §7.2): the followed room's power and source as intents for
-- the box's queue. The room (syncbox/room.lua) and the sources
-- (syncbox/sources.lua) are the real modules on the fake runtime
-- (tests/helpers/fake_c4.lua); the queue is a stand-in that records
-- q:set(fields, tag) (agent A's syncbox/queue.lua takes the same call); the
-- box's model is a table the spec sets, with syncbox/state.lua's field
-- names. Each lifecycle case of research §5 carries its number (W11 ...);
-- the ones about the room and the sources alone are in syncbox_room_spec.lua
-- and syncbox_sources_spec.lua. The Resume Guard's questions to the plan
-- (#586, docs/syncbox-resync-design.md 3.5, 3.6, 3.8; K46, K49): wanted(),
-- resume_now() and the adopt dependency. #602 (docs/syncbox-awake-design.md
-- 3.1, 5.2, 8.1, 8.2, 8.4; 16.3 B): Room Off and a source that leaves the
-- box stop syncing and nothing here is a power save, the pre-flight, the
-- start's plan, keep-awake's started, the session. Ids and names are made up.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local LIVING, BEDROOM, DEN = 7, 38, 41
local OWN_DEVICE = 15
local BOX = 300                     -- the box's avswitch proxy
local RECEIVER, RECEIVER_DEV = 210, 200
local TV, TV_DEV = 220, 215
local APPLE, PS5, RADIO, ROKU = 120, 130, 140, 160

local function path(...)
	local parts = {}
	for i, id in ipairs({ ... }) do parts[i] = string.format("<id>%d</id>", id) end
	return table.concat(parts)
end

describe("syncbox/follow.lua (#557)", function()
	local room, sources, follow, c4, env
	local q, f, r, s, model, wiring, online, settings, peer, notes, adopted

	local function watch(room_id, id, via_receiver)
		fake.room_variable(room_id, 1002, id)
		fake.room_variable(room_id, 1001, id)
		fake.room_variable(room_id, 1008, via_receiver == false and path(id, TV) or path(id, RECEIVER, TV))
		fake.room_variable(room_id, 1007, "")
		fake.room_variable(room_id, 1000, id)
	end

	local function listen(room_id, id)
		fake.room_variable(room_id, 1001, id)
		fake.room_variable(room_id, 1007, path(id, RECEIVER))
		fake.room_variable(room_id, 1008, "")
		fake.room_variable(room_id, 1000, id)
	end

	local function room_off(room_id)
		fake.room_variable(room_id, 1000, 0)
	end

	local function settle()
		c4.advance(room.SETTLE_MS)
	end

	local function last_action()
		for i = #notes, 1, -1 do
			if notes[i][1] == "last_action" then return notes[i][2] end
		end
		return nil
	end

	local function attention()
		for i = #notes, 1, -1 do
			if notes[i][1] == "attention" then return notes[i][2] end
		end
		return nil
	end

	-- The box in power save, as at night.
	local function asleep()
		return { power = "powersave", mode = "powersave", syncing = false, input = 1 }
	end

	local function syncing(mode, input)
		return { power = "on", mode = mode, syncing = true, input = input or 1 }
	end

	-- The driver's wiring of the three modules (agent C does the same in driver.lua).
	-- `extra`: more dependencies (#602: preflight, start_plan, started).
	local function start(room_id, name, extra)
		q = { sets = {} }
		function q.set(self, fields, tag, cb) self.sets[#self.sets + 1] = { fields = fields, tag = tag, cb = cb } end
		s = sources.new()
		local deps = {
			queue = q, sources = s,
			box_id = function() return BOX end,
			wiring = function() return wiring end,
			model = function() return model end,
			online = function() return online end,
			-- #602 3.2: the two properties are gone; a driver that still passes them changes nothing.
			settings = function() return settings end,
			peer_syncing = function() return peer end,
			own_name = function() return "Bedroom Sync Box" end,
			notify = function(kind, text) notes[#notes + 1] = { kind, text } end,
			adopt = function(origin) adopted[#adopted + 1] = origin end,
		}
		for k, v in pairs(extra or {}) do deps[k] = v end
		f = follow.new(deps)
		r = room.new({
			on_baseline = function(st) f:baseline(st) end,
			on_change = function(st, prev) f:changed(st, prev) end,
		})
		env.OnWatchedVariableChanged = function(device, variable, value) r:on_variable(device, variable, value) end
		if room_id then
			f:set_room(room_id, name)
			r:follow(room_id, name)
			c4.advance(room.BASELINE_MS)
		end
	end

	before_each(function()
		log.sink = function() end
		c4, env = fake.install_c4()
		for _, name in ipairs({ "syncbox.room", "syncbox.sources", "syncbox.follow" }) do package.loaded[name] = nil end
		room = require("syncbox.room")
		sources = require("syncbox.sources")
		follow = require("syncbox.follow")
		fake.add_room(BEDROOM, "Bedroom")
		fake.add_room(DEN, "Den")
		fake.move_device(OWN_DEVICE, BEDROOM)
		fake.add_device(RECEIVER_DEV, { name = "AV Receiver", driver = "denon_avr.c4z", proxy = "receiver",
			proxy_id = RECEIVER, room_id = BEDROOM })
		fake.add_device(TV_DEV, { name = "TV", driver = "lg_tv.c4z", proxy = "tv", proxy_id = TV, room_id = BEDROOM })
		fake.add_device(110, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player", proxy_id = APPLE })
		fake.add_device(125, { name = "PS5", driver = "sony_playstation5.c4z", proxy = "dvd", proxy_id = PS5 })
		fake.add_device(135, { name = "Radio", driver = "generic_tuner.c4z", proxy = "tuner", proxy_id = RADIO })
		fake.add_device(155, { name = "Roku", driver = "roku_ip.c4z", proxy = "media_player", proxy_id = ROKU })
		-- Choice B of research §4.1: the receiver's second output into the box's HDMI 1.
		c4:Bind(RECEIVER, 2001, BOX, 1000, "HDMI")
		c4:Bind(APPLE, 2000, RECEIVER, 1000, "HDMI")
		c4:Bind(PS5, 2000, RECEIVER, 1001, "HDMI")
		c4:Bind(ROKU, 2000, TV, 1002, "HDMI")   -- straight into the TV: it bypasses the receiver
		model = asleep()
		wiring, online, settings, peer, notes, adopted = "second_output", true, {}, nil, {}, {}
		start(BEDROOM, "Bedroom")
	end)

	after_each(function()
		log.sink = print
	end)

	describe("on a receiver's second output", function()
		it("W15: a start with the room already on changes nothing on the box", function()
			watch(BEDROOM, APPLE)
			start(BEDROOM, "Bedroom")   -- the driver restarted mid-film
			c4.advance(10000)
			assert.same({}, q.sets)
			assert.same({}, notes)
			assert.equal("Follows Bedroom (watching Apple TV)", f:status())
		end)

		it("W11: a Watch source picked on a Navigator wakes the box and syncs in its mode, after the settle", function()
			watch(BEDROOM, APPLE)
			assert.same({}, q.sets, "nothing before the settle")
			settle()
			assert.same({ { fields = { hdmiActive = true, mode = "video", syncActive = true }, tag = "follow:sync:video" } },
				q.sets)
			assert.equal("Bedroom on Apple TV: syncing video", last_action())
		end)

		it("W12: the same selection from programming acts the same way", function()
			fake.room_variable(BEDROOM, 1002, PS5)
			fake.room_variable(BEDROOM, 1008, path(PS5, RECEIVER, TV))
			fake.room_variable(BEDROOM, 1000, PS5)
			settle()
			assert.equal(1, #q.sets)
			assert.equal("game", q.sets[1].fields.mode, "Game guessed from its driver's file name")
		end)

		it("W19: zapping through sources sends one intent, for the last", function()
			watch(BEDROOM, APPLE)
			c4.advance(200)
			watch(BEDROOM, PS5)
			c4.advance(200)
			watch(BEDROOM, APPLE)
			c4.advance(200)
			watch(BEDROOM, PS5)
			settle()
			assert.equal(1, #q.sets)
			assert.equal("game", q.sets[1].fields.mode)
		end)

		it("a source change while syncing changes the mode", function()
			model = syncing("video")
			watch(BEDROOM, PS5)
			settle()
			assert.same({ mode = "game", syncActive = true }, q.sets[1].fields)
		end)

		it("sends nothing the box already shows", function()
			model = syncing("video")
			watch(BEDROOM, APPLE)
			settle()
			assert.same({}, q.sets)
		end)

		it("names the box's input when the receiver is bound to it and the box is on another", function()
			model = { power = "on", mode = "passthrough", syncing = false, input = 3 }
			watch(BEDROOM, APPLE)
			settle()
			assert.same({ hdmiSource = "input1", mode = "video", syncActive = true }, q.sets[1].fields)
		end)

		it("W18: Listen syncs music; no sound on the second output is said once", function()
			listen(BEDROOM, RADIO)
			settle()
			assert.same({ hdmiActive = true, mode = "music", syncActive = true }, q.sets[1].fields)
			assert.equal("follow:sync:music", q.sets[1].tag)
			model = { power = "on", mode = "passthrough", syncing = false, input = 1 }
			assert.is_true(f:done("follow:sync:music", false, model))
			assert.equal("No sound on the second output: music sync did not start", last_action())
			local n = #notes
			f:done("follow:sync:music", false, model)
			assert.equal(n, #notes, "said once")
			f:done("follow:sync:music", true, syncing("music"))
			f:done("follow:sync:music", false, model)
			assert.equal(n + 1, #notes, "said again after music synced once")
		end)

		it("Room Off stops syncing and leaves the box awake (#602 3.1)", function()
			model = syncing("video")
			watch(BEDROOM, APPLE)
			settle()
			room_off(BEDROOM)
			settle()
			assert.same({ { fields = { syncActive = false }, tag = "follow:off" } }, q.sets)
			assert.equal("Bedroom off: sync stopped", last_action())
			assert.equal("Follows Bedroom (off)", f:status())
		end)

		it("Room Off reads no At Room Off any more: an old Power save value stops syncing all the same (#602 3.2)",
			function()
				model = syncing("video")
				watch(BEDROOM, APPLE)
				settle()
				settings = { at_room_off = "Power save", source_leaves = "Power save" }
				room_off(BEDROOM)
				settle()
				assert.same({ syncActive = false }, q.sets[1].fields)
			end)

		it("Room Off with the box asleep sends nothing: keep-awake wakes it (syncbox/awake.lua)", function()
			watch(BEDROOM, APPLE)   -- unsent: the spec's box never woke
			model = asleep()
			q.sets = {}
			room_off(BEDROOM)
			settle()
			assert.same({}, q.sets)
		end)

		it("W17 (choice B): a source that does not pass the receiver: When The Source Leaves The Box", function()
			model = syncing("video")
			watch(BEDROOM, ROKU, false)
			settle()
			assert.same({ { fields = { syncActive = false }, tag = "follow:leave" } }, q.sets)
			assert.equal("Bedroom on Roku, which does not pass the box: sync stopped", last_action())
			model = syncing("video")
			settings = { source_leaves = "Power save" }   -- the property is gone (#602 3.2)
			watch(BEDROOM, APPLE)
			settle()
			watch(BEDROOM, ROKU, false)
			settle()
			assert.same({ syncActive = false }, q.sets[#q.sets].fields)
		end)

		it("W17 (choice A): with nothing bound upstream only a source set to Do not sync leaves", function()
			c4:Unbind(BOX, 1000)
			f:refresh()
			watch(BEDROOM, ROKU, false)
			settle()
			assert.same({ hdmiActive = true, mode = "video", syncActive = true }, q.sets[1].fields,
				"cannot tell: the box reports no picture itself (edge case I16)")
			model = syncing("video")
			s:set_mode(ROKU, "Do not sync")
			watch(BEDROOM, APPLE)
			settle()
			watch(BEDROOM, ROKU, false)
			settle()
			assert.same({ syncActive = false }, q.sets[#q.sets].fields)
			assert.equal("Bedroom on Roku (Do not sync): sync stopped", last_action())
		end)

		it("W13: a source changed outside Control4 (the receiver's remote, CEC): nothing seen, nothing done", function()
			model = syncing("video")
			watch(BEDROOM, APPLE)
			settle()
			-- The receiver switches by its own remote: the box reads another signal, the room nothing.
			model = syncing("video", 1)
			model.mode = "game"
			c4.advance(60000)
			assert.same({}, q.sets)
			assert.equal("Follows Bedroom (watching Apple TV)", f:status())
		end)

		it("W14: programming that switches the receiver directly, not through the room: nothing", function()
			c4.device_variables[RECEIVER] = { [1000] = "2" }
			c4.advance(60000)
			assert.same({}, q.sets)
			assert.is_false(c4.listens(RECEIVER, 1000))
		end)

		it("W2: None: no room followed, the box runs on its own settings", function()
			r:stop()
			f:set_room(nil)
			assert.equal(0, fake.room_variable(BEDROOM, 1000, APPLE))
			assert.is_false(f:changed({ room_id = BEDROOM, selected = APPLE, kind = "watch", video_path = {},
				audio_path = {} }))
			c4.advance(10000)
			assert.same({}, q.sets)
			assert.equal("Follows no room: the box runs on its own settings", f:status())
			wiring = "in_line"
			assert.is_nil(f:status())
		end)

		it("W4: the followed room deleted: following stops and the box is left as it is", function()
			model = syncing("video")
			local choice = room.choice()
			choice:choose("Den")
			f:set_room(DEN, "Den")
			r:follow(DEN, "Den")
			c4.advance(room.BASELINE_MS)
			fake.delete_room(DEN)
			local res = choice:resolve()
			assert.equal("gone", res.how)
			f:set_room(res.room_id)
			r:stop()
			c4.advance(60000)
			assert.same({}, q.sets)
		end)

		it("W5 and W6: the device moved: the new room is followed from a baseline", function()
			local choice = room.choice()
			assert.equal(BEDROOM, choice:resolve().room_id)
			watch(DEN, APPLE)
			fake.move_device(OWN_DEVICE, DEN)
			local res = choice:resolve()
			assert.equal(DEN, res.room_id)
			assert.equal("Follows Den now: this device moved there from Bedroom", res.last_action)
			f:set_room(res.room_id, res.name)
			r:follow(res.room_id, res.name)
			c4.advance(room.BASELINE_MS)
			assert.same({}, q.sets, "a baseline")
			watch(BEDROOM, PS5)
			settle()
			assert.same({}, q.sets, "the old room is not followed")
			listen(DEN, RADIO)
			settle()
			assert.equal("music", q.sets[1].fields.mode)
		end)

		it("W7: a room other than the device's is followed as chosen", function()
			local choice = room.choice()
			choice:choose("Den")
			local res = choice:resolve()
			f:set_room(res.room_id, res.name)
			r:follow(res.room_id, res.name)
			c4.advance(room.BASELINE_MS)
			watch(DEN, APPLE)
			settle()
			assert.equal(1, #q.sets)
			assert.equal("Den on Apple TV: syncing video", last_action())
		end)

		it("a click that changes Follow Room may catch up at once (opts.catch_up)", function()
			watch(DEN, APPLE)
			f:set_room(DEN, "Den", { catch_up = true })
			r:follow(DEN, "Den")
			c4.advance(room.BASELINE_MS)
			assert.equal(1, #q.sets)
			assert.equal("Follow Room changed: Den on Apple TV: syncing video", last_action())
		end)

		it("W8: a selection linked from another room acts through the followed room's own variables", function()
			watch(BEDROOM, APPLE)   -- what Den's linked selection makes Bedroom show (assumed, P8)
			settle()
			assert.equal(1, #q.sets)
			assert.is_false(c4.listens(DEN, 1000), "the linked room is not followed too")
		end)

		it("W9: two rooms on one receiver: only the followed room's selections act", function()
			watch(DEN, APPLE)
			settle()
			assert.same({}, q.sets)
			watch(BEDROOM, PS5)
			settle()
			assert.equal(1, #q.sets)
		end)

		it("W10: another box of this project syncs the area: no sync start, Attention names both", function()
			peer = "Living Room Sync Box"
			watch(BEDROOM, APPLE)
			settle()
			assert.same({}, q.sets)
			assert.equal("Bedroom Sync Box and Living Room Sync Box sync the same entertainment area: Bedroom Sync "
				.. "Box did not start syncing, so neither takes the other's stream", attention())
			room_off(BEDROOM)
			model = syncing("video")
			settle()
			assert.same({ syncActive = false }, q.sets[1].fields, "Room Off takes nothing from anyone")
		end)

		it("W10: a box busy with another stream (code 16) is reported, never retried, never taken over", function()
			watch(BEDROOM, APPLE)
			settle()
			assert.equal(1, #q.sets)
			assert.is_true(f:done("follow:sync:video", "busy", model))
			assert.equal("Bedroom Sync Box did not start syncing: another app streams to its entertainment area",
				attention())
			f:done("follow:sync:video", false, model, "busy")
			assert.is_false(f:contact(), "nothing pending to re-send")
			c4.advance(60000)
			assert.equal(1, #q.sets)
		end)

		it("W23: the box offline while the room changes: at contact the room's current state, once", function()
			online = false
			watch(BEDROOM, APPLE)
			settle()
			watch(BEDROOM, PS5)
			settle()
			room_off(BEDROOM)
			settle()
			watch(BEDROOM, APPLE)
			settle()
			assert.same({}, q.sets, "nothing queued for a box that does not answer")
			assert.equal("Bedroom on Apple TV: syncing video, once the box answers again", last_action())
			online = true
			assert.is_true(f:contact())
			assert.same({ { fields = { hdmiActive = true, mode = "video", syncActive = true }, tag = "follow:sync:video" } },
				q.sets, "the current state only, never the missed sequence")
			assert.equal("When the box answered again: Bedroom on Apple TV: syncing video", last_action())
			assert.is_false(f:contact(), "once")
		end)

		it("W23: an undelivered intent is applied at contact only if the box still differs", function()
			watch(BEDROOM, APPLE)
			settle()
			f:done("follow:sync:video", false, nil)
			model = syncing("video")   -- the box got there anyway
			assert.is_false(f:contact())
			assert.equal(1, #q.sets)
			watch(BEDROOM, PS5)
			settle()
			f:done("follow:sync:game", false, nil)
			assert.is_true(f:contact())
			assert.equal("game", q.sets[#q.sets].fields.mode)
		end)

		it("W23: a write replaced, cleared or refused leaves nothing for contact; one not landed does", function()
			watch(BEDROOM, APPLE)
			settle()
			for _, why in ipairs({ "superseded", "cancelled", "refused" }) do
				f:done("follow:sync:video", false, model, why)
				assert.is_false(f:contact(), why)
			end
			f:done("follow:sync:video", false, model, "not landed")
			assert.is_true(f:contact())
			assert.equal(2, #q.sets)
		end)

		it("a source set to Do not sync leaves the box out", function()
			model = syncing("video")
			s:set_mode(PS5, "Do not sync")
			watch(BEDROOM, PS5)
			settle()
			assert.same({ syncActive = false }, q.sets[1].fields)
		end)

		it("a selection the room cannot read is not acted on", function()
			fake.room_variable(BEDROOM, 1000, "garbage")
			settle()
			assert.same({}, q.sets)
		end)

		it("survives a queue that raises", function()
			q.set = function() error("full") end
			watch(BEDROOM, APPLE)
			assert.has_no.errors(settle)
		end)
	end)

	-- #586: the Resume Guard's three needs of Follow Room.
	describe("the Resume Guard's wirings (#586)", function()
		-- How many times the sources were asked for a mode by what `fn` does.
		local function counted_modes()
			local calls = 0
			local real = s.mode_for
			s.mode_for = function(...)
				calls = calls + 1
				return real(...)
			end
			return function(fn)
				local before = calls
				if fn then fn() end
				return calls - before
			end
		end

		describe("adopt: a start plan the box already shows (3.8, S17, K46)", function()
			it("calls adopt('follow') once when the plan's sync start is skipped", function()
				model = syncing("video")
				watch(BEDROOM, APPLE)
				settle()
				assert.same({}, q.sets)
				assert.same({ "follow" }, adopted)
			end)

			it("adopts again for each plan skipped, one call per skipped start", function()
				model = syncing("video")
				watch(BEDROOM, APPLE)
				settle()
				watch(BEDROOM, APPLE)
				f:changed({ room_id = BEDROOM, selected = APPLE, kind = "watch", video_path = {}, audio_path = {} })
				assert.same({ "follow", "follow" }, adopted)
			end)

			it("does not adopt when the start is sent: the box does not sync, or is on another input", function()
				watch(BEDROOM, APPLE)
				settle()
				assert.equal(1, #q.sets)
				model = { power = "on", mode = "passthrough", syncing = false, input = 3 }
				watch(BEDROOM, PS5)
				settle()
				assert.equal(2, #q.sets)
				model = { power = "on", mode = "video", syncing = true, input = 3 }
				watch(BEDROOM, APPLE)
				settle()
				assert.same({ hdmiSource = "input1", mode = "video", syncActive = true }, q.sets[3].fields,
					"a sync on another source than the plan's is switched, not kept")
				assert.same({}, adopted)
			end)

			it("does not adopt a skipped stop or leave plan", function()
				model = asleep()
				room_off(BEDROOM)
				settle()
				model = { power = "on", mode = "passthrough", syncing = false, input = 1 }
				watch(BEDROOM, ROKU, false)
				settle()
				assert.same({}, q.sets, "the box shows each already")
				assert.same({}, adopted)
			end)

			it("does not adopt while another box of this project syncs the area (W10)", function()
				peer = "Living Room Sync Box"
				model = syncing("video")
				watch(BEDROOM, APPLE)
				settle()
				assert.same({}, adopted)
			end)

			it("adopts a catch-up that finds the sync already there, and a contact that does", function()
				model = syncing("video")
				watch(DEN, APPLE)
				f:set_room(DEN, "Den", { catch_up = true })
				r:follow(DEN, "Den")
				c4.advance(room.BASELINE_MS)
				assert.same({ "follow" }, adopted)
			end)

			it("survives an adopt that raises, and acts as before", function()
				local g = follow.new({ queue = q, sources = s, box_id = function() return BOX end,
					wiring = function() return "second_output" end, model = function() return model end,
					adopt = function() error("guard") end })
				g:set_room(BEDROOM, "Bedroom")
				model = syncing("video")
				local st = { room_id = BEDROOM, selected = APPLE, kind = "watch", video_path = {}, audio_path = {} }
				g:baseline(st)
				assert.is_false(g:changed({ room_id = BEDROOM, selected = APPLE, kind = "watch", power = "on",
					video_path = {}, audio_path = {} }))
				assert.same({}, q.sets)
			end)

			it("works without an adopt dependency", function()
				local bare = follow.new({ queue = q, sources = s, wiring = function() return "second_output" end,
					model = function() return syncing("video") end })
				bare:set_room(BEDROOM, "Bedroom")
				bare:baseline({ room_id = BEDROOM, selected = APPLE, kind = "watch", video_path = {}, audio_path = {} })
				assert.is_false(bare:changed({ room_id = BEDROOM, selected = APPLE, kind = "watch", power = "on",
					video_path = {}, audio_path = {} }))
			end)
		end)

		describe("wanted() (3.5, K49)", function()
			it("is none with no room followed, and on any wiring but the second output", function()
				assert.same({ "off" }, { f:wanted() }, "the baseline of a quiet room reads Room Off")
				watch(BEDROOM, APPLE)
				settle()
				for _, w in ipairs({ "in_line", "behind_receiver" }) do
					wiring = w
					assert.same({ "none" }, { f:wanted() }, w)
				end
				wiring = "second_output"
				assert.same({ "sync", "room:120:watch" }, { f:wanted() })
				r:stop()
				f:set_room(nil)
				assert.same({ "none" }, { f:wanted() })
			end)

			it("is sync with room:<source>:<kind> for a Watch and a Listen that the plan syncs", function()
				watch(BEDROOM, APPLE)
				settle()
				assert.same({ "sync", "room:120:watch" }, { f:wanted() })
				watch(BEDROOM, PS5)
				settle()
				assert.same({ "sync", "room:130:watch" }, { f:wanted() }, "another source, another key")
				listen(BEDROOM, RADIO)
				settle()
				assert.same({ "sync", "room:140:listen" }, { f:wanted() })
			end)

			it("after a restart with the room already on it is sync from the baseline, and nothing is sent (S5, K14)",
				function()
					model = syncing("video")
					watch(BEDROOM, APPLE)
					start(BEDROOM, "Bedroom")   -- the driver restarted mid-film
					c4.advance(10000)
					assert.same({}, q.sets)
					assert.same({ "sync", "room:120:watch" }, { f:wanted() })
					assert.same({}, adopted, "the guard adopts from its own read: a baseline skips no start")
				end)

			it("is off for Room Off", function()
				watch(BEDROOM, APPLE)
				settle()
				room_off(BEDROOM)
				settle()
				assert.same({ "off" }, { f:wanted() })
			end)

			it("is none for a leave plan: a source set to Do not sync, or one that does not pass the box", function()
				s:set_mode(PS5, "Do not sync")
				watch(BEDROOM, PS5)
				settle()
				assert.same({ "none" }, { f:wanted() })
				watch(BEDROOM, ROKU, false)
				settle()
				assert.same({ "none" }, { f:wanted() }, "Roku goes straight into the TV (choice B)")
				c4:Unbind(BOX, 1000)
				f:refresh()
				assert.same({ "sync", "room:160:watch" }, { f:wanted() }, "with nothing bound upstream it cannot be told")
			end)

			it("is unknown before the room's first state and while it reads unknown, never a guess", function()
				local fresh = follow.new({ queue = q, sources = s, wiring = function() return "second_output" end })
				fresh:set_room(BEDROOM, "Bedroom")
				assert.same({ "unknown" }, { fresh:wanted() }, "no baseline yet")
				watch(BEDROOM, APPLE)
				settle()
				f:changed({ room_id = BEDROOM, selected = nil, kind = "unknown", video_path = {}, audio_path = {} })
				assert.same({ "unknown" }, { f:wanted() })
				watch(BEDROOM, PS5)
				settle()
				assert.same({ "sync", "room:130:watch" }, { f:wanted() }, "it comes back with the room")
			end)

			it("reads and never writes: no intent, no note, whatever the plan", function()
				model = syncing("video")
				watch(BEDROOM, APPLE)
				settle()
				adopted = {}
				for _ = 1, 3 do f:wanted() end
				assert.same({}, adopted, "a question is no skipped start")
				room_off(BEDROOM)
				settle()
				local sets, noted = #q.sets, #notes
				for _ = 1, 3 do f:wanted() end
				assert.equal(sets, #q.sets)
				assert.equal(noted, #notes)
			end)

			describe("remembering a source's mode (a C4:GetDevices call at every read otherwise)", function()
				it("asks the source's mode once while the selection and its setting stay the same", function()
					watch(BEDROOM, APPLE)
					settle()
					local asked = counted_modes()
					assert.equal(1, asked(function()
						for _ = 1, 5 do
							assert.same({ "sync", "room:120:watch" }, { f:wanted() })
						end
					end))
				end)

				it("asks again for another selection, kind or setting, and after refresh() or another room", function()
					watch(BEDROOM, APPLE)
					settle()
					local asked = counted_modes()
					assert.equal(1, asked(function() f:wanted() end))
					watch(BEDROOM, PS5)
					settle()
					assert.equal(1, asked(function() f:wanted() end), "another selection")
					listen(BEDROOM, RADIO)
					settle()
					assert.equal(1, asked(function() f:wanted() end), "a Listen selection")
					watch(BEDROOM, PS5)
					settle()
					f:wanted()
					assert.equal(1, asked(function()
						s:set_mode(PS5, "Do not sync")
						assert.same({ "none" }, { f:wanted() }, "the setting changed: the answer with it")
					end))
					assert.equal(0, asked(function() f:wanted() end))
					assert.equal(1, asked(function()
						f:refresh()
						f:wanted()
					end), "refresh() (OnPIP, a binding change) forgets it")
					assert.equal(0, asked(function()
						f:set_room(BEDROOM, "Bedroom")
						f:wanted()
					end), "the same room: the memory stays")
				end)

				it("never reuses it to act: a plan is worked out fresh", function()
					watch(BEDROOM, APPLE)
					settle()
					local asked = counted_modes()
					f:wanted()
					s:set_mode(APPLE, "Game")
					model = asleep()
					assert.equal(1, asked(function()
						f:changed({ room_id = BEDROOM, selected = APPLE, kind = "watch", video_path = {}, audio_path = {} })
					end))
					assert.equal("game", q.sets[#q.sets].fields.mode)
				end)

				it("asks every time when the sources cannot tell a source's setting", function()
					local calls = 0
					local bare_sources = { mode_for = function() calls = calls + 1; return "video" end }
					local g = follow.new({ queue = q, sources = bare_sources, wiring = function() return "second_output" end })
					g:set_room(BEDROOM, "Bedroom")
					g:baseline({ room_id = BEDROOM, selected = APPLE, kind = "watch", video_path = {}, audio_path = {} })
					for _ = 1, 3 do g:wanted() end
					assert.equal(3, calls)
				end)
			end)
		end)

		describe("resume_now() (3.6)", function()
			it("sends the plan's sync start as Follow Room sends it, and says so in Last Action", function()
				watch(BEDROOM, APPLE)
				settle()
				q.sets, notes = {}, {}
				assert.same({ true }, { f:resume_now() })
				assert.same({ { fields = { hdmiActive = true, mode = "video", syncActive = true },
					tag = "follow:sync:video" } }, q.sets)
				assert.is_true(follow.owns(q.sets[1].tag), "its answers come to f:done")
				assert.equal("Resume Sync Now: Bedroom on Apple TV: syncing video", last_action())
			end)

			it("starts music for a Listen room, and the source's own mode", function()
				listen(BEDROOM, RADIO)
				settle()
				q.sets = {}
				assert.is_true(f:resume_now())
				assert.same({ hdmiActive = true, mode = "music", syncActive = true }, q.sets[1].fields)
				s:set_mode(PS5, "Video")
				watch(BEDROOM, PS5)
				settle()
				q.sets = {}
				f:resume_now()
				assert.equal("video", q.sets[1].fields.mode)
			end)

			it("names the input when the receiver is bound to it and the box is on another", function()
				model = { power = "on", mode = "passthrough", syncing = false, input = 3 }
				watch(BEDROOM, APPLE)
				settle()
				q.sets = {}
				assert.is_true(f:resume_now())
				assert.same({ hdmiSource = "input1", mode = "video", syncActive = true }, q.sets[1].fields)
			end)

			it("names the input Control4 last selected, not the Composer connection's (#602 8.2: the put-back's "
				.. "resume)", function()
				model = { power = "on", mode = "passthrough", syncing = false, input = 2 }
				watch(BEDROOM, APPLE)
				settle()
				f:selected(3) -- programming's Select HDMI Input during the session
				q.sets = {}
				assert.is_true(f:resume_now())
				assert.same({ hdmiSource = "input3", mode = "video", syncActive = true }, q.sets[1].fields)
				assert.equal(3, f:session().target)
				model = { power = "on", mode = "passthrough", syncing = false, input = 3 }
				q.sets = {}
				assert.is_true(f:resume_now())
				assert.same({ mode = "video", syncActive = true }, q.sets[1].fields, "already on it: no selection")
			end)

			it("adopts and sends nothing when the box already shows the sync", function()
				watch(BEDROOM, APPLE)
				settle()
				q.sets, adopted = {}, {}
				model = syncing("video")
				assert.same({ true }, { f:resume_now() })
				assert.same({}, q.sets)
				assert.same({ "follow" }, adopted)
			end)

			it("answers false with the reason when there is nothing to start, and sends nothing", function()
				q.sets = {}
				local fresh = follow.new({ queue = q, sources = s, wiring = function() return "second_output" end })
				fresh:set_room(BEDROOM, "Bedroom")
				assert.same({ false, "the followed room's source is not known yet" }, { fresh:resume_now() },
					"no state yet")
				assert.same({ false, "the room is off" }, { f:resume_now() }, "the quiet room reads Room Off")
				watch(BEDROOM, APPLE)
				settle()
				q.sets = {}
				wiring = "in_line"
				assert.same({ false, "this box is not on a receiver's second output" }, { f:resume_now() })
				wiring = "behind_receiver"
				assert.same({ false, "this box is not on a receiver's second output" }, { f:resume_now() })
				wiring = "second_output"
				room_off(BEDROOM)
				settle()
				q.sets = {}
				assert.same({ false, "the room is off" }, { f:resume_now() })
				s:set_mode(PS5, "Do not sync")
				watch(BEDROOM, PS5)
				settle()
				q.sets = {}
				assert.same({ false, "Control4 has no sync planned for this source" }, { f:resume_now() })
				watch(BEDROOM, ROKU, false)
				settle()
				q.sets = {}
				assert.same({ false, "Control4 has no sync planned for this source" }, { f:resume_now() },
					"a source that does not pass the box")
				assert.same({}, q.sets)
				r:stop()
				f:set_room(nil)
				assert.same({ false, "no room is followed" }, { f:resume_now() })
			end)

			it("answers false for an unknown room state", function()
				watch(BEDROOM, APPLE)
				settle()
				f:changed({ room_id = BEDROOM, selected = nil, kind = "unknown", video_path = {}, audio_path = {} })
				q.sets = {}
				assert.same({ false, "the followed room's source is not known yet" }, { f:resume_now() })
				assert.same({}, q.sets)
			end)

			it("never starts against another box of this project (W10) or a box that does not answer", function()
				watch(BEDROOM, APPLE)
				settle()
				q.sets = {}
				peer = "Living Room Sync Box"
				assert.same({ false, "another sync box of this project syncs this entertainment area" },
					{ f:resume_now() })
				peer = nil
				online = false
				assert.same({ false, "the box is not answering" }, { f:resume_now() })
				assert.same({}, q.sets)
				assert.is_false(f:contact(), "a click is not an intent held for contact")
			end)

			it("answers false when the queue refuses, or raises", function()
				watch(BEDROOM, APPLE)
				settle()
				q.set = function() return false, "full" end
				assert.same({ false, "the box's queue did not take the start" }, { f:resume_now() })
				q.set = function() error("full") end
				assert.same({ false, "the box's queue did not take the start" }, { f:resume_now() })
			end)
		end)
	end)

	-- #602 (docs/syncbox-awake-design.md 3.1, 5.2, 5.3, 8.1, 8.2, 8.4; 16.3 B).
	describe("#602: rest awake, the pre-flight, the start's plan and the session", function()
		local gos, plans, heard

		local function awake_on(input, extra)
			local m = { power = "on", mode = "passthrough", syncing = false, input = input }
			for k, v in pairs(extra or {}) do m[k] = v end
			return m
		end

		local function go(m)
			local g = assert(table.remove(gos, 1), "no pre-flight waits")
			g(m or model)
		end

		local function rig(extra)
			local deps = {
				preflight = function(g) gos[#gos + 1] = g end,
				start_plan = function(fields, m, tag, cb)
					plans[#plans + 1] = { fields = fields, model = m, tag = tag, cb = cb }
					return fields
				end,
				started = function(origin) heard[#heard + 1] = origin end,
			}
			for k, v in pairs(extra or {}) do deps[k] = v end
			start(BEDROOM, "Bedroom", deps)
		end

		before_each(function()
			gos, plans, heard = {}, {}, {}
			rig()
		end)

		it("sends no power save for any plan, old property value or wiring change (3.1)", function()
			for _, setting in ipairs({ "Power save", "power save", "Stop syncing and keep the picture" }) do
				settings = { at_room_off = setting, source_leaves = setting }
				for _, m in ipairs({ asleep(), syncing("video"), awake_on(3) }) do
					model = m
					rig()
					s:set_mode(PS5, "Do not sync")
					watch(BEDROOM, APPLE)
					settle()
					watch(BEDROOM, PS5)
					settle()
					watch(BEDROOM, ROKU, false)
					settle()
					listen(BEDROOM, RADIO)
					settle()
					room_off(BEDROOM)
					settle()
					while #gos > 0 do go() end
					f:resume_now()
					wiring = "in_line"
					f:wiring_changed("in_line")
					wiring = "second_output"
					f:wiring_changed("second_output")
					while #gos > 0 do go() end
				end
			end
			for _, e in ipairs(q.sets) do
				assert.is_true(e.fields.mode ~= "powersave", "never mode powersave")
				assert.is_true(e.fields.hdmiActive ~= false, "never hdmiActive false")
				assert.is_nil(e.fields.toggleHdmiActive)
			end
			assert.is_nil(follow.POWER_SAVE)
			assert.is_nil(follow.DEFAULT_AT_ROOM_OFF)
		end)

		describe("the pre-flight (5.2)", function()
			it("holds a start from an off room for the fresh read, and works it out on that read", function()
				model = asleep()
				watch(BEDROOM, APPLE)
				settle()
				assert.same({}, q.sets, "nothing before the fresh read")
				assert.equal(1, #gos)
				go(awake_on(3))
				assert.same({ { fields = { hdmiSource = "input1", mode = "video", syncActive = true },
					tag = "follow:sync:video" } }, q.sets, "the fresh read shows the box awake on HDMI 3")
				assert.equal("Bedroom on Apple TV: syncing video", last_action())
				assert.same({ "follow" }, heard)
			end)

			it("does not hold a source change while the box syncs", function()
				watch(BEDROOM, APPLE)
				settle()
				go()
				model = syncing("video")
				q.sets = {}
				watch(BEDROOM, PS5)
				settle()
				assert.same({ mode = "game", syncActive = true }, q.sets[1].fields)
				assert.equal(0, #gos)
			end)

			it("lets a later change take the waiting start's place, and Room Off end it", function()
				watch(BEDROOM, APPLE)
				settle()
				watch(BEDROOM, PS5)
				settle()
				assert.equal(1, #gos, "one wait")
				go()
				assert.equal(1, #q.sets)
				assert.equal("game", q.sets[1].fields.mode, "the latest change")
				room_off(BEDROOM)
				settle()
				model = awake_on(1)
				watch(BEDROOM, APPLE)
				settle()
				model = syncing("video") -- something started the box meanwhile
				room_off(BEDROOM)
				settle()
				assert.same({ syncActive = false }, q.sets[#q.sets].fields, "the off plan goes at once")
				local n = #q.sets
				go()
				assert.equal(n, #q.sets, "the ended start sends nothing at its read")
			end)

			it("sends the start on the last read when the pre-flight raises, and goes at once on a fresh read", function()
				rig({ preflight = function() error("no poller") end })
				watch(BEDROOM, APPLE)
				settle()
				assert.equal(1, #q.sets)
				room_off(BEDROOM)
				settle()
				rig({ preflight = function(g) g(awake_on(1)) end })
				watch(BEDROOM, APPLE)
				settle()
				assert.same({ mode = "video", syncActive = true }, q.sets[1].fields)
			end)

			it("is forgotten at stop() and at a wiring change", function()
				watch(BEDROOM, APPLE)
				settle()
				f:stop()
				go()
				assert.same({}, q.sets)
				room_off(BEDROOM)
				settle()
				watch(BEDROOM, APPLE)
				settle()
				wiring = "in_line"
				f:wiring_changed("second_output")
				f:wiring_changed("in_line")
				go()
				assert.same({}, q.sets)
			end)
		end)

		describe("the start's plan (5.2, 5.3)", function()
			it("is asked with the start's fields, the read and the tag; its fields are what goes", function()
				rig({ start_plan = function(fields, m, tag)
					plans[#plans + 1] = { fields = fields, model = m, tag = tag }
					return { mode = fields.mode, syncActive = true, brightness = 90 }, "cure"
				end })
				model = awake_on(3)
				watch(BEDROOM, APPLE)
				settle()
				go()
				assert.same({ hdmiSource = "input1", mode = "video", syncActive = true }, plans[1].fields)
				assert.equal("follow:sync:video", plans[1].tag)
				assert.equal(model, plans[1].model)
				assert.same({ { fields = { mode = "video", syncActive = true, brightness = 90 }, tag = "follow:sync:video" } },
					q.sets)
			end)

			it("is not asked for an off or leave plan, nor for a start the box already shows", function()
				model = syncing("video")
				watch(BEDROOM, APPLE)
				settle()
				room_off(BEDROOM)
				settle()
				watch(BEDROOM, ROKU, false)
				settle()
				assert.equal(0, #plans)
				assert.same({ "follow" }, adopted)
			end)

			it("SR3 (after 'seat'): only the wake goes, as follow:wake; the seat sends the start with follow's tag", function()
				rig({ start_plan = function(fields, m, tag)
					plans[#plans + 1] = { fields = fields, model = m, tag = tag }
					return { hdmiActive = true }, "seat"
				end })
				watch(BEDROOM, APPLE)
				settle()
				go()
				assert.same({ { fields = { hdmiActive = true }, tag = "follow:wake" } }, q.sets)
				assert.is_true(follow.owns("follow:wake"))
				assert.is_true(f:done("follow:wake", true, model))
				assert.is_true(f:done(plans[1].tag, true, syncing("video")), "the seat's start answers f:done")
			end)

			it("keeps the fields when the plan raises or answers nothing", function()
				for _, bad in ipairs({ function() error("seat") end, function() return nil end }) do
					room_off(BEDROOM)
					settle()
					rig({ start_plan = bad })
					watch(BEDROOM, APPLE)
					settle()
					go()
					assert.same({ hdmiActive = true, mode = "video", syncActive = true }, q.sets[1].fields)
				end
			end)

			it("passes Resume Sync Now's start too, and tells keep-awake of it", function()
				model = awake_on(1)
				watch(BEDROOM, APPLE)
				settle()
				go()
				q.sets, plans, heard = {}, {}, {}
				assert.is_true(f:resume_now())
				assert.equal(1, #plans)
				assert.same({ "follow" }, heard)
			end)
		end)

		describe("session() (8.2, 8.4)", function()
			it("is unknown with no room followed (W2: no session), before the baseline, and on any other wiring", function()
				r:stop()
				f:set_room(nil)
				local st = f:session()
				assert.same({ "unknown", "unknown", 1, "connection" }, { st.state, st.plan, st.target, st.why })
				local fresh = follow.new({ queue = q, sources = s, box_id = function() return BOX end,
					wiring = function() return "second_output" end })
				fresh:set_room(BEDROOM, "Bedroom")
				assert.equal("unknown", fresh:session().state)
				wiring = "in_line"
				st = f:session()
				assert.same({ "unknown", "unknown" }, { st.state, st.plan })
				assert.is_nil(st.target, "av.lua's")
			end)

			it("is off with the room off, start with the room on, watching at a picture on the target input", function()
				local st = f:session()
				assert.same({ "off", "off", "off", 1, "connection" }, { st.state, st.plan, st.room, st.target, st.why })
				watch(BEDROOM, APPLE)
				settle()
				go()
				st = f:session()
				assert.same({ "start", "sync", "on" }, { st.state, st.plan, st.room })
				f:observe(awake_on(3, { picture = true }))
				assert.equal("start", f:session().state, "a picture on another input")
				f:observe(syncing("video", 1))
				assert.equal("start", f:session().state, "no picture yet")
				local m = syncing("video", 1)
				m.specs, m.video_supported = { none = false, w = 3840, h = 2160 }, true
				f:observe(m)
				assert.equal("watching", f:session().state)
				watch(BEDROOM, PS5)
				settle()
				assert.equal("start", f:session().state, "a new source")
				listen(BEDROOM, RADIO)
				settle()
				assert.same({ "watching", "sync" }, { f:session().state, f:session().plan }, "a Listen at once")
			end)

			it("says no_sync for Do not sync and for a source that does not pass the box", function()
				s:set_mode(PS5, "Do not sync")
				watch(BEDROOM, PS5)
				settle()
				assert.same({ "no_sync", "on" }, { f:session().plan, f:session().room })
				watch(BEDROOM, ROKU, false)
				settle()
				assert.same({ "no_sync", "bypass" }, { f:session().plan, f:session().room })
				c4:Unbind(BOX, 1000)
				f:refresh()
				local st = f:session()
				assert.same({ "sync", nil, "no connection" }, { st.plan, st.target, st.why }, "choice A: cannot be told")
			end)

			it("selected follows every Control4 input write: until the source changes, at rest until Room On or Off",
				function()
					model = awake_on(3)
					watch(BEDROOM, APPLE)
					settle()
					go()
					assert.equal(1, f:session().selected, "the start's hdmiSource")
					f:selected(2)
					assert.same({ 2, 2, "selected" }, { f:session().selected, f:session().target, f:session().why })
					model = syncing("video", 1) -- the next start names no input
					watch(BEDROOM, PS5)
					settle()
					assert.is_nil(f:session().selected, "a new source")
					assert.same({ 1, "connection" }, { f:session().target, f:session().why })
					room_off(BEDROOM)
					settle()
					f:selected(3)
					f:selected(7)
					f:selected("x")
					assert.equal(3, f:session().selected, "at rest: Get Ready or Select HDMI Input")
					model = asleep()
					watch(BEDROOM, APPLE)
					settle()
					assert.is_nil(f:session().selected, "Room On")
				end)
		end)

		describe("resume_now(done) (8.2)", function()
			it("answers done when the start lands or fails, at once when the box shows it, never on false", function()
				model = awake_on(1)
				watch(BEDROOM, APPLE)
				settle()
				go()
				q.sets = {}
				local answers = {}
				local function done(ok, why) answers[#answers + 1] = { ok, why } end
				assert.is_true(f:resume_now(done))
				local e = q.sets[1]
				assert.equal("function", type(e.cb))
				e.cb(e.tag, true, syncing("video"))
				assert.same({ { true } }, answers)
				f:resume_now(done)
				q.sets[2].cb(q.sets[2].tag, false, model, "not landed")
				assert.same({ false, "not landed" }, answers[2])
				assert.is_true(f:contact(), "its failure is applied at contact, as Follow Room's own")
				model = syncing("video")
				f:resume_now(done)
				assert.same({ true }, answers[3], "the box shows it: adopted")
				room_off(BEDROOM)
				settle()
				assert.same({ false, "the room is off" }, { f:resume_now(function() error("never called") end) })
				assert.equal(3, #answers)
			end)
		end)
	end)

	describe("W22: the wiring changes on the box", function()
		it("a change to the second output catches up once with the room, said in Last Action", function()
			wiring = "in_line"
			assert.is_false(f:wiring_changed("in_line"), "the first wiring of a run is a baseline")
			watch(BEDROOM, APPLE)
			settle()
			assert.same({}, q.sets, "in line, Director's commands drive")
			wiring = "second_output"
			assert.is_true(f:wiring_changed("second_output"))
			assert.equal(1, #q.sets)
			assert.equal("The box is now on a receiver's second output; Bedroom on Apple TV: syncing video",
				last_action())
			assert.is_false(f:wiring_changed("second_output"))
			wiring = "in_line"
			assert.is_false(f:wiring_changed("in_line"))
			assert.equal(1, #q.sets)
		end)

		it("the first wiring read of a run never acts, even on the second output", function()
			watch(BEDROOM, APPLE)
			start(BEDROOM, "Bedroom")
			assert.is_false(f:wiring_changed("second_output"))
			assert.same({}, q.sets)
		end)
	end)

	describe("behind a receiver", function()
		it("sends nothing: Director's commands and av.lua drive, Listen included (provisional answer 2 is av's)",
			function()
				wiring = "behind_receiver"
				model = syncing("video")
				listen(BEDROOM, RADIO)
				settle()
				watch(BEDROOM, PS5)
				settle()
				room_off(BEDROOM)
				settle()
				assert.same({}, q.sets)
				assert.is_nil(follow.LISTEN_BEHIND_RECEIVER, "one constant for the answer, in av.lua")
			end)
	end)

	describe("in line", function()
		it("leaves everything to Director's commands and the input", function()
			wiring = "in_line"
			watch(BEDROOM, APPLE)
			settle()
			listen(BEDROOM, RADIO)
			settle()
			room_off(BEDROOM)
			settle()
			assert.same({}, q.sets)
		end)
	end)

	-- #609 SC20 (docs/syncbox-restore-design.md 3.3, 5.8; SL9): exactly one
	-- connection to the box's HDMI inputs in Composer gives a target, in every
	-- wiring; several give none and a hint, never the lowest one silently.
	describe("#609 SC20: several connections to the box", function()
		local function on_input(n)
			return { power = "on", mode = "passthrough", syncing = false, input = n }
		end

		-- A leftover connection: the TV's output into the box's HDMI 2.
		local function leftover()
			c4:Bind(TV, 2000, BOX, 1001, "HDMI")
			f:refresh()
		end

		it("one connection gives the target and the start's hdmiSource, and no hint", function()
			assert.same({ 1 }, f:upstream().connected)
			assert.same({ 1, "connection" }, { f:session().target, f:session().why })
			model = on_input(3)
			watch(BEDROOM, APPLE)
			settle()
			assert.same({ hdmiSource = "input1", mode = "video", syncActive = true }, q.sets[1].fields)
			assert.is_nil(f:connection_hint(true))
			assert.is_nil(f:connection_hint(false))
		end)

		it("several give no target, no hdmiSource and the hint, short and long; connected lists them", function()
			leftover()
			assert.same({ 1, 2 }, f:upstream().connected)
			assert.is_nil(f:upstream().first_input)
			assert.same({ nil, "several connections" }, { f:session().target, f:session().why })
			model = on_input(3)
			watch(BEDROOM, APPLE)
			settle()
			assert.same({ mode = "video", syncActive = true }, q.sets[1].fields, "no hdmiSource")
			assert.equal("Bedroom on Apple TV: syncing video", last_action())
			local st = f:session()
			assert.same({ "sync", nil, "several connections" }, { st.plan, st.target, st.why }, "no put-back target")
			assert.equal("several HDMI connections", f:connection_hint(true))
			assert.equal("the box has several connections in Composer (HDMI 1, HDMI 2)", f:connection_hint(false))
			assert.equal(f:connection_hint(false), f:connection_hint(), "long unless short is asked")
		end)

		it("Resume Sync Now names no input either, unless Control4 selected one", function()
			leftover()
			model = syncing("video", 1)
			watch(BEDROOM, APPLE)
			settle()
			model = on_input(3)
			q.sets = {}
			assert.is_true(f:resume_now())
			assert.is_nil(q.sets[1].fields.hdmiSource)
			f:selected(2)
			assert.same({ 2, "selected" }, { f:session().target, f:session().why })
			assert.is_true(f:resume_now())
			assert.equal("input2", q.sets[2].fields.hdmiSource, "programming's Select HDMI Input is Control4's word")
		end)

		it("the hint is nil in line and behind a receiver, and without a box id", function()
			leftover()
			wiring = "in_line"
			assert.is_nil(f:connection_hint(true))
			wiring = "behind_receiver"
			assert.is_nil(f:connection_hint(false))
			wiring = "second_output"
			assert.equal("several HDMI connections", f:connection_hint(true))
			local bare = follow.new({ queue = q, sources = s, wiring = function() return "second_output" end })
			assert.is_nil(bare:connection_hint(true), "the box's id is not known yet")
		end)
	end)

	describe("the interface", function()
		it("needs a queue", function()
			assert.has_error(function() follow.new({}) end)
		end)

		it("owns only its own tags", function()
			assert.is_true(follow.owns("follow:sync:video"))
			assert.is_false(follow.owns("av:set_input"))
			assert.is_false(follow.owns("followers"))
			assert.is_false(f:done("av:set_input", false, nil))
		end)

		it("works without sources: Watch is Video and Listen Music", function()
			local q2 = { sets = {} }
			function q2.set(self, fields, tag) self.sets[#self.sets + 1] = { fields = fields, tag = tag } end
			local bare = follow.new({ queue = q2, wiring = function() return "second_output" end })
			bare:set_room(LIVING, "Living Room")
			local st = { room_id = LIVING, selected = APPLE, kind = "watch", video_path = {}, audio_path = {} }
			bare:baseline(st)
			st = { room_id = LIVING, selected = RADIO, kind = "listen", video_path = {}, audio_path = {} }
			assert.is_true(bare:changed(st))
			assert.equal("music", q2.sets[1].fields.mode)
			assert.equal("Follows Living Room (listening to device 140)", bare:status())
		end)
	end)
end)
