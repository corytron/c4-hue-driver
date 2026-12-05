-- syncbox/av.lua (#557, docs/hdmi-sync-stage3-design.md §3, contracts C4,
-- design docs/hdmi-sync-design.md §5.2, §5.3 and §5.8): the AV switch
-- proxy's commands as writes for syncbox/queue.lua, in each wiring, and the
-- notifies (ON, OFF, INPUT_OUTPUT_CHANGED) only for what a read shows done.
-- The first parts drive av with a recording queue (each write ended by the
-- spec, as the queue would end it), and stand-ins for agent B's
-- syncbox/sources.lua and syncbox/room.lua; the last part runs av, the real
-- queue, client and poller against the Lua fake box
-- (tests/helpers/fake_syncbox.lua). Director's parameters are text, as the
-- proxy sends them (docs/syncbox-control4-research.md §1.3). #602
-- (docs/syncbox-awake-design.md 3.1, 5.2, 8.1, 8.2, 8.4, 16.3 B): the box
-- rests awake (no power save from here), the pre-flight, the start's plan,
-- keep-awake's started, the session and its target. #603
-- (docs/syncbox-levels-design.md 2.1, 9.4 D): no periods; a sync start is
-- { mode, syncActive = true } only, in every wiring. Placeholders only: box
-- 10.0.2.150, id 0A1B2C3D4E5F, token TEST-TOKEN-NOT-REAL.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")
local F = require("fixtures.hue_syncbox")

-- SET_INPUT as Director sends it: binding ids and booleans as text.
local function set_input(input, video, audio, extra)
	local p = { INPUT = tostring(input), OUTPUT = video and "2000" or "4000", VIDEO = video and "True" or "False",
		AUDIO = audio and "True" or "False", PREV_DEV_LIST = "1234" }
	for k, v in pairs(extra or {}) do p[k] = v end
	return p
end

describe("syncbox/av.lua (#557)", function()
	local av, queue, state, c4, a, sq, notified, actions, props, sources, room, current, lines

	-- The recording queue: every set kept; finish(i, ok, why, detail) ends
	-- set i as the real queue would.
	local function stub_queue()
		local s = { sets = {} }
		function s:set(fields, tag, cb)
			self.sets[#self.sets + 1] = { fields = fields, tag = tag, cb = cb }
			return true
		end
		function s:observe(m) self.observed = m end
		function s:finish(i, ok, why, detail)
			local entry = assert(self.sets[i], "no set " .. tostring(i))
			entry.cb(entry.tag, ok, nil, why, detail)
		end
		function s:kinds()
			local out = {}
			for _, e in ipairs(self.sets) do out[#out + 1] = e.tag.kind end
			return out
		end
		return s
	end

	local function model_of(name, edit)
		local raw = F.copy(F.state[name])
		if edit then edit(raw) end
		return (state.from_api(raw))
	end

	local function new_av(extra)
		local deps = {
			queue = sq,
			state_now = function() return current end,
			notify = function(command, params) notified[#notified + 1] = { command, params } end,
			last_action = function(text) actions[#actions + 1] = text end,
			properties = function(name) return props[name] end,
			sources = sources,
			room = function() return room end,
			timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
			now = function() return c4:GetTime() end,
			log = log,
		}
		for k, v in pairs(extra or {}) do deps[k] = v end
		return av.new(deps)
	end

	local function commands()
		local out = {}
		for _, n in ipairs(notified) do out[#out + 1] = n[1] end
		return out
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4 = fake.install_c4()
		for _, m in ipairs({ "syncbox.queue", "syncbox.av", "syncbox.state" }) do package.loaded[m] = nil end
		queue, av, state = require("syncbox.queue"), require("syncbox.av"), require("syncbox.state")
		sq = stub_queue()
		notified, actions, props = {}, {}, {}
		-- Agent B's sources:mode_for as its header documents it: the selection
		-- the room's state ({ selected, kind }) or an id; the source's own
		-- setting, then Listen -> Music, then what its driver calls for
		-- (`calls_for`, Video by default).
		sources = { calls = {}, modes = {}, calls_for = {} }
		function sources:mode_for(selection, wiring, input)
			self.calls[#self.calls + 1] = { selection = selection, wiring = wiring, input = input }
			local id, kind = selection, nil
			if type(selection) == "table" then
				id, kind = selection.selected or selection.id, selection.kind
			end
			if not id or kind == "off" then
				return nil, "nothing selected"
			end
			if self.modes[id] then
				return self.modes[id], "set"
			end
			if kind == "listen" then
				return "music", "listen"
			end
			return self.calls_for[id] or "video", "default"
		end
		room = { power = "on", selected = 101, kind = "watch" }
		current = model_of("HSB2")
		a = new_av()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("SET_INPUT in line (C4)", function()
		it("takes input n from the video ids 1000 to 1003 and the audio ids 3000 to 3003", function()
			for n = 1, 4 do
				sq.sets = {}
				assert.is_true(a:received("SET_INPUT", set_input(999 + n, true, false)))
				assert.same({ hdmiActive = true, hdmiSource = "input" .. n }, sq.sets[1].fields)
				sq.sets = {}
				a:reset()
				assert.is_true(a:received("SET_INPUT", set_input(2999 + n, false, true)))
				assert.same({ hdmiActive = true, hdmiSource = "input" .. n }, sq.sets[1].fields)
				a:reset()
			end
		end)

		it("queues the wake and the input, then the input's mode with syncActive; Automatic by the input's type",
			function()
				a:received("SET_INPUT", set_input(1001, true, false))
				assert.same({ "input", "sync" }, sq:kinds())
				assert.same({ mode = "game", syncActive = true }, sq.sets[2].fields, "HDMI 2 is a PlayStation")
				sq.sets = {}
				a:received("SET_INPUT", set_input(1000, true, true))
				assert.same({ mode = "video", syncActive = true }, sq.sets[2].fields, "HDMI 1 is an Apple TV")
				sq.sets = {}
				a:received("SET_INPUT", set_input(1002, true, false))
				assert.same({ mode = "video", syncActive = true }, sq.sets[2].fields, "generic: Video")
				current = model_of("HSB2", function(raw) raw.hdmi.input4.type = "soundbar" end)
				sq.sets = {}
				a:received("SET_INPUT", set_input(1003, true, false))
				assert.same({ mode = "music", syncActive = true }, sq.sets[2].fields, "a soundbar: Music")
			end)

		it("lets HDMI n Sync Mode override the type", function()
			props["HDMI 1 Sync Mode"] = "Game"
			props["HDMI 2 Sync Mode"] = "Music"
			props["HDMI 3 Sync Mode"] = "Automatic"
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("game", sq.sets[2].fields.mode)
			a:received("SET_INPUT", set_input(1001, true, false))
			assert.equal("music", sq.sets[4].fields.mode)
			a:received("SET_INPUT", set_input(1002, true, false))
			assert.equal("video", sq.sets[6].fields.mode)
		end)

		it("syncs music for an audio-only route, and keeps the input's mode when its video route is there", function()
			a:received("SET_INPUT", set_input(3001, false, true))
			assert.same({ mode = "music", syncActive = true }, sq.sets[2].fields, "Listen on HDMI 2")
			a:reset()
			sq.sets = {}
			a:received("SET_INPUT", set_input(1001, true, false))
			a:received("SET_INPUT", set_input(3001, false, true))
			assert.equal("game", sq.sets[2].fields.mode)
			assert.equal("game", sq.sets[4].fields.mode, "the audio half of a Watch source")
			assert.same({ video = 2, audio = 2 }, a:routes())
			sq.sets = {}
			a:received("SET_INPUT", set_input(3002, false, true))
			assert.equal("music", sq.sets[2].fields.mode, "a Listen source on another input")
			props["HDMI 4 Sync Mode"] = "Video"
			sq.sets = {}
			a:received("SET_INPUT", set_input(3003, false, true))
			assert.equal("video", sq.sets[2].fields.mode, "the dealer's setting comes first")
		end)

		it("sends only the input for Do not sync, with syncActive false so a sync from the last input stops (SB39)",
			function()
				props["HDMI 3 Sync Mode"] = "Do not sync"
				a:received("SET_INPUT", set_input(1002, true, true))
				assert.same({ "input", "no_sync" }, sq:kinds())
				assert.same({ hdmiActive = true, hdmiSource = "input3" }, sq.sets[1].fields)
				assert.same({ syncActive = false }, sq.sets[2].fields)
				for _, e in ipairs(sq.sets) do
					assert.is_nil(e.fields.mode, "never a sync start")
				end
			end)

		it("refuses an input the box lacks with the contract's text, and sends nothing", function()
			current = model_of("HSB3")
			for _, id in ipairs({ 1001, 1003, 3002 }) do
				actions, sq.sets = {}, {}
				assert.is_true(a:received("SET_INPUT", set_input(id, id < 2000, id > 2000)))
				assert.same({ "Not switched: this box has 1 HDMI input" }, actions)
				assert.equal(0, #sq.sets)
			end
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal(2, #sq.sets, "its one input works")
			assert.same({ mode = "game", syncActive = true }, sq.sets[2].fields, "a Nintendo Switch")
		end)

		it("refuses an id that is no input of the switch, and sends the input before the first read", function()
			for _, id in ipairs({ "1004", "999", "2000", "3099", "x", "" }) do
				actions = {}
				a:received("SET_INPUT", { INPUT = id, OUTPUT = "2000" })
				assert.equal(1, #actions)
				assert.truthy(actions[1]:find("^Not switched: Control4 asked for input"))
			end
			assert.equal(0, #sq.sets)
			current = nil
			a:received("SET_INPUT", set_input(1003, true, false))
			assert.same({ hdmiActive = true, hdmiSource = "input4" }, sq.sets[1].fields)
			assert.equal("video", sq.sets[2].fields.mode)
		end)

		it("answers INPUT_OUTPUT_CHANGED with INPUT, OUTPUT, AUDIO and VIDEO only once the queue says a read shows it",
			function()
				a:received("SET_INPUT", set_input(1001, true, false))
				assert.same({}, notified)
				sq:finish(2, true)
				assert.same({}, notified, "the sync is no AV notify")
				sq:finish(1, true)
				assert.same({ { "INPUT_OUTPUT_CHANGED", { INPUT = 1001, OUTPUT = 2000, AUDIO = "False", VIDEO = "True" } } },
					notified)
				assert.same({}, actions)
			end)

		it("fills OUTPUT, AUDIO and VIDEO from the binding range when Director leaves them out", function()
			a:received("SET_INPUT", { INPUT = "3002" })
			sq:finish(1, true)
			assert.same({ INPUT = 3002, OUTPUT = 4000, AUDIO = "true", VIDEO = "false" }, notified[1][2])
			assert.equal("music", sq.sets[2].fields.mode, "an audio id alone is an audio-only route")
			a:received("SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "1", AUDIO = "0" })
			sq:finish(3, true)
			assert.same({ INPUT = 1000, OUTPUT = 2000, AUDIO = "0", VIDEO = "1" }, notified[2][2])
		end)

		it("routes SET_OUTPUT_INPUT as SET_INPUT", function()
			assert.is_true(a:received("SET_OUTPUT_INPUT", { INPUT = "1001", OUTPUT = "2000" }))
			assert.same({ hdmiActive = true, hdmiSource = "input2" }, sq.sets[1].fields)
			sq:finish(1, true)
			assert.equal("INPUT_OUTPUT_CHANGED", notified[1][1])
		end)

		it("says 'Not switched: the box did not change input' after the queue's 4 tries, and notifies nothing", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			sq:finish(1, false, queue.NOT_LANDED)
			assert.same({ "Not switched: the box did not change input" }, actions)
			assert.same({}, notified)
		end)

		it("says nothing for a write overtaken or cancelled", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			sq:finish(1, false, queue.SUPERSEDED)
			sq:finish(2, false, queue.CANCELLED)
			assert.same({}, actions)
			assert.same({}, notified)
		end)

		it("says the bridge is busy for code 16, and still confirms the input", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			sq:finish(2, false, queue.BUSY, "HTTP 400, box error 16: Invalid State")
			assert.same({ "Not syncing: " .. av.TEXT.BUSY }, actions)
			sq:finish(1, true)
			assert.same({ "INPUT_OUTPUT_CHANGED" }, commands())
		end)

		it("says a refusal or a request not sent once, through the input", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			sq:finish(1, false, queue.REFUSED, "HTTP 400, box error 15: Invalid Value")
			sq:finish(2, false, queue.REFUSED, "HTTP 400, box error 15: Invalid Value")
			assert.same({ "Not switched: the box refused it (HTTP 400, box error 15: Invalid Value)" }, actions)
			actions = {}
			a:received("SET_INPUT", set_input(1001, true, false))
			sq:finish(3, false, queue.NOT_SENT, "not paired")
			sq:finish(4, false, queue.NOT_SENT, "not paired")
			assert.same({ "Not switched: the box is not paired; run Pair Sync Box" }, actions)
			actions = {}
			a:received("SET_INPUT", set_input(1001, true, false))
			sq:finish(6, false, queue.NOT_LANDED)
			assert.same({ "Not syncing: the box did not start syncing" }, actions)
		end)

		it("starts the sync with the mode and syncActive only: the levels are syncbox/levels.lua's (#603)", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			assert.same({ mode = "game", syncActive = true }, sq.sets[2].fields)
			assert.same({ kind = "sync", input = 2, mode = "game" }, sq.sets[2].tag)
		end)
	end)

	describe("ON, OFF and DISCONNECT_OUTPUT (C4)", function()
		it("wakes the box on ON and answers ON once a read shows it on", function()
			assert.is_true(a:received("ON", {}))
			assert.same({ hdmiActive = true }, sq.sets[1].fields)
			assert.same({}, notified)
			sq:finish(1, true)
			assert.same({ { "ON", {} } }, notified)
			a:received("ON")
			sq:finish(2, false, queue.NOT_LANDED)
			assert.same({ "Not turned on: the box did not wake from power save" }, actions)
		end)

		it("stops syncing on OFF and leaves the box awake (#602 3.1), then answers OFF once a read shows it", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			a:received("OFF", {})
			assert.same({ syncActive = false }, sq.sets[3].fields)
			assert.same({ kind = "off" }, sq.sets[3].tag)
			assert.same({}, a:routes())
			sq:finish(3, true)
			assert.same({ { "OFF", {} } }, notified)
			a:received("OFF", {})
			sq:finish(4, false, queue.NOT_LANDED)
			assert.same({ "Not turned off: the box did not stop syncing" }, actions)
		end)

		it("reads no At Room Off any more: an old Power save value stops syncing all the same (#602 3.2)", function()
			for _, v in ipairs({ "Power save", "power save", "Stop syncing and keep the picture", "garbage" }) do
				props["At Room Off"] = v
				sq.sets = {}
				a:received("OFF", {})
				assert.same({ syncActive = false }, sq.sets[1].fields, v)
			end
			sq:finish(1, true)
			assert.same({ "OFF" }, commands())
		end)

		it("stops syncing 1.5 s after a DISCONNECT_OUTPUT that ends the last route; an old Power save value too", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			a:received("SET_INPUT", set_input(3001, false, true))
			sq.sets = {}
			assert.is_true(a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True", AUDIO = "False" }))
			c4.advance(5000)
			assert.equal(0, #sq.sets, "the sound still passes the box")
			a:received("DISCONNECT_OUTPUT", { OUTPUT = "4000" })
			c4.advance(av.OFF_WINDOW_MS - 1)
			assert.equal(0, #sq.sets)
			c4.advance(1)
			assert.same({ syncActive = false }, sq.sets[1].fields, "stop syncing, keep the picture")
			assert.same({ kind = "leave" }, sq.sets[1].tag)
			assert.same({}, notified, "DISCONNECT_OUTPUT has no notify")
			props["When The Source Leaves The Box"] = "Power save"
			a:received("DISCONNECT_OUTPUT", {})
			c4.advance(av.OFF_WINDOW_MS)
			assert.same({ syncActive = false }, sq.sets[2].fields, "the property is gone (#602 3.2)")
			sq:finish(2, false, queue.NOT_LANDED)
			assert.same({ "Not stopped: the box did not stop syncing" }, actions)
		end)

		it("lets the OFF alone decide when OFF comes with DISCONNECT_OUTPUT, in either order (probe P4)", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			sq.sets = {}
			a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
			c4.advance(500)
			a:received("OFF", {})
			c4.advance(5000)
			assert.same({ "off" }, sq:kinds())
			c4.advance(60000)
			a:received("SET_INPUT", set_input(1001, true, false))
			sq.sets = {}
			a:received("OFF", {})
			c4.advance(300)
			a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
			c4.advance(5000)
			assert.same({ "off" }, sq:kinds())
		end)

		it("leaves nothing pending when a SET_INPUT routes the box again within the window", function()
			a:received("SET_INPUT", set_input(1001, true, false))
			a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
			c4.advance(200)
			a:received("SET_INPUT", set_input(1002, true, false))
			sq.sets = {}
			c4.advance(5000)
			assert.equal(0, #sq.sets)
		end)

		it("notes CONNECT_OUTPUT and the commands C4 ignores, and leaves volume to others", function()
			for _, command in ipairs({ "CONNECT_OUTPUT", "GET_AUDIO_INPUTS", "SET_ROOM_BINDING_NAME",
				"IS_AV_OUTPUT_TO_INPUT_VALID", "PULSE_INPUT" }) do
				assert.is_true(a:received(command, { OUTPUT = "2000" }))
			end
			assert.is_false(a:received("SET_VOLUME_LEVEL", { LEVEL = "20" }))
			assert.is_false(a:received("MUTE_TOGGLE"))
			assert.equal(0, #sq.sets)
			assert.same({}, notified)
		end)

		it("notes which inputs Composer binds (BINDING_CHANGE_ACTION)", function()
			a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1001", IS_BOUND = "True" })
			a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "3003", IS_BOUND = "true" })
			a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1002", IS_BOUND = "False" })
			a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "nope", IS_BOUND = "True" })
			assert.same({ 2, 4 }, a:bound_inputs())
			a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1001", IS_BOUND = "False" })
			assert.same({ 4 }, a:bound_inputs())
			assert.equal(0, #sq.sets)
		end)

		it("hands every read to the queue", function()
			local m = model_of("HSB2")
			a:confirm(m)
			assert.equal(m, sq.observed)
			a:confirm(nil)
			assert.equal(m, sq.observed)
		end)
	end)

	describe("behind a receiver (design 5.8)", function()
		before_each(function()
			current = model_of("HSB2_behind_receiver")
		end)

		it("takes the mode from the followed room's source, never from HDMI 1's type or setting", function()
			props["HDMI 1 Sync Mode"] = "Music"
			sources.modes[101] = "Game"
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.same({ mode = "game", syncActive = true }, sq.sets[2].fields)
			assert.same({ selection = room, wiring = "behind_receiver", input = 1 }, sources.calls[1],
				"the room's state is the selection, so its Listen kind travels with the id")
			sources.modes[101] = { mode = "music" }
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("music", sq.sets[4].fields.mode, "a table with .mode reads too")
		end)

		it("falls back to Music for a Listen selection, else Video, when the source has no mode", function()
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("video", sq.sets[2].fields.mode)
			sources.modes[101] = "Automatic"
			room.kind = "listen"
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("music", sq.sets[4].fields.mode)
			a = new_av({ sources = false, room = false })
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("video", sq.sets[6].fields.mode, "no sources and no room: Video")
		end)

		it("syncs music when the room listens to a video source (an Apple TV under Listen, #536)", function()
			sources.calls_for[101] = "video"   -- an Apple TV: its driver calls for Video
			local watch = { power = "on", selected = 101, kind = "watch" }
			local listen = { power = "on", selected = 101, kind = "listen" }
			room = watch
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("video", sq.sets[2].fields.mode, "watched, it is Video")
			room = listen
			sq.sets = {}
			a:room_changed(listen, watch)
			assert.same({ "listen_input", "sync" }, sq:kinds())
			assert.equal("music", sq.sets[2].fields.mode)
			sq.sets = {}
			a:received("OFF", {})
			assert.equal("music", sq.sets[2].fields.mode, "OFF while it listens")
			c4.advance(60000)
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("music", sq.sets[4].fields.mode, "SET_INPUT while it listens")
			sq.sets = {}
			a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
			c4.advance(av.OFF_WINDOW_MS)
			assert.same({ "listen_input", "sync" }, sq:kinds())
			assert.equal("music", sq.sets[2].fields.mode, "the source leaves the box while it listens")
		end)

		it("syncs music for an Apple TV under Listen with agent B's own syncbox/sources.lua", function()
			package.loaded["syncbox.sources"] = nil
			local real = require("syncbox.sources").new({
				get_devices = function() return {} end,
				bound_provider = function() return 0 end,
				display_name = function() return "Apple TV" end,
				persist_get = function() return nil end,
				persist_set = function() end,
				log = log,
			})
			room = { power = "on", selected = 101, kind = "watch" }
			a = new_av({ sources = real })
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.equal("video", sq.sets[2].fields.mode)
			local listen = { power = "on", selected = 101, kind = "listen" }
			room = listen
			a:room_changed(listen, { power = "on", selected = 101, kind = "watch" })
			assert.equal("music", sq.sets[4].fields.mode)
		end)

		it("sends only the input for a source set to Do not sync", function()
			sources.modes[101] = "Do not sync"
			a:received("SET_INPUT", set_input(1000, true, false))
			assert.same({ "input", "no_sync" }, sq:kinds())
		end)

		it("follows a source change that sends the box nothing, only while routed, and never on the baseline",
			function()
				local before = { power = "on", selected = 101, kind = "watch" }
				local after = { power = "on", selected = 102, kind = "watch" }
				sources.modes[102] = "Game"
				a:room_changed(after, nil)
				a:room_changed(after, before)
				assert.equal(0, #sq.sets, "the box is not on the path")
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets = {}
				a:room_changed(before, before)
				assert.equal(0, #sq.sets, "nothing changed")
				room = after
				a:room_changed(after, before)
				assert.same({ mode = "game", syncActive = true }, sq.sets[1].fields)
				assert.same({ "sync" }, sq:kinds(), "the input stays: every source is on HDMI 1")
				a:room_changed({ power = "off", kind = "off" }, after)
				assert.equal(1, #sq.sets, "Room Off is OFF's")
			end)

		it("starts music sync anyway when the room listens (#536), on its change, on OFF and on DISCONNECT_OUTPUT",
			function()
				local listen = { power = "on", selected = 201, kind = "listen" }
				a:room_changed(listen, room)
				assert.same({ "listen_input", "sync" }, sq:kinds())
				assert.same({ hdmiActive = true, hdmiSource = "input1" }, sq.sets[1].fields)
				assert.same({ mode = "music", syncActive = true }, sq.sets[2].fields)
				room = listen
				sq.sets = {}
				a:received("OFF", {})
				assert.same({ "listen_input", "sync" }, sq:kinds())
				sq:finish(2, true)
				assert.same({ "OFF" }, commands(), "OFF answered once the music sync shows")
				sq.sets = {}
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets = {}
				a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
				c4.advance(av.OFF_WINDOW_MS)
				assert.same({ "listen_input", "sync" }, sq:kinds())
			end)

		it("treats Listen as a source that leaves the box when the owner's answer is 'leave', or its mode is Do not sync",
			function()
				local saved = av.LISTEN_BEHIND_RECEIVER
				av.LISTEN_BEHIND_RECEIVER = "leave"
				room = { power = "on", selected = 201, kind = "listen" }
				a:room_changed(room, { power = "on", selected = 101, kind = "watch" })
				a:received("OFF", {})
				av.LISTEN_BEHIND_RECEIVER = saved
				assert.same({ "off" }, sq:kinds())
				sources.modes[201] = "Do not sync"
				sq.sets = {}
				a:room_changed(room, { power = "on", selected = 101, kind = "watch" })
				a:received("OFF", {})
				assert.same({ "off" }, sq:kinds())
			end)
	end)

	describe("on a receiver's second output (design 5.8)", function()
		it("only logs Director's commands: Follow Room drives the box", function()
			current = model_of("HSB2_second_output")
			for _, c in ipairs({ { "ON", {} }, { "SET_INPUT", set_input(1000, true, false) }, { "OFF", {} },
				{ "DISCONNECT_OUTPUT", { OUTPUT = "2000" } } }) do
				assert.is_true(a:received(c[1], c[2]))
			end
			c4.advance(5000)
			a:room_changed({ kind = "listen", selected = 3 }, room)
			assert.equal(0, #sq.sets)
			assert.same({}, notified)
			assert.same({}, actions)
			a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
			assert.same({ 1 }, a:bound_inputs())
		end)

		it("takes the wiring from wiring_now before the model's", function()
			a = new_av({ wiring_now = function() return "second_output" end })
			a:received("ON", {})
			assert.equal(0, #sq.sets)
			a = new_av({ wiring_now = function() return "nonsense" end })
			a:received("ON", {})
			assert.equal(1, #sq.sets, "an unknown wiring reads in line")
		end)
	end)

	-- The Resume Guard's two questions to the wiring (#586, docs/syncbox-resync-design.md 3.5, 3.6; K49).
	describe("wanted() and resume_now() (#586)", function()
		local function box_on(input, mode)
			return model_of("HSB2", function(raw)
				raw.execution.hdmiSource = "input" .. input
				if mode then raw.execution.mode = mode end
			end)
		end

		describe("in line", function()
			it("says none with no route, sync with the route's input as the key, and writes nothing", function()
				assert.same({ "none" }, { a:wanted() })
				a:received("SET_INPUT", set_input(1001, true, false))
				sq.sets = {}
				local kind, key = a:wanted()
				assert.equal("sync", kind)
				assert.equal("input2", key)
				assert.equal(0, #sq.sets, "a question, never a write")
				assert.same({}, notified)
				assert.same({}, actions)
			end)

			it("names the video route's input before the audio route's, and an audio-only route's alone", function()
				a:received("SET_INPUT", set_input(3002, false, true))
				assert.same({ "sync", "input3" }, { a:wanted() })
				a:received("SET_INPUT", set_input(1000, true, false))
				assert.same({ "sync", "input1" }, { a:wanted() }, "the video route's input")
			end)

			it("says none for an input set to Do not sync, as the route's own start is a stop", function()
				props["HDMI 3 Sync Mode"] = "Do not sync"
				a:received("SET_INPUT", set_input(1002, true, false))
				assert.same({ "none" }, { a:wanted() })
				props["HDMI 3 Sync Mode"] = "Video"
				assert.same({ "sync", "input3" }, { a:wanted() }, "read at every call: the property can change")
			end)

			it("says none once OFF, a DISCONNECT_OUTPUT of the last route or a reset leaves no route", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				a:received("OFF", {})
				assert.same({ "none" }, { a:wanted() })
				a:received("SET_INPUT", set_input(1000, true, false))
				a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True", AUDIO = "False" })
				assert.same({ "none" }, { a:wanted() })
				a:received("SET_INPUT", set_input(1000, true, false))
				a:reset()
				assert.same({ "none" }, { a:wanted() })
			end)

			it("a Director restart leaves no route: none until the next command (3.8)", function()
				a = new_av()
				current = box_on(1)
				assert.same({ "none" }, { a:wanted() })
			end)
		end)

		describe("behind a receiver", function()
			before_each(function()
				current = model_of("HSB2_behind_receiver")
			end)

			it("says unknown with no room state, or a room of a kind it does not know", function()
				a = new_av({ room = function() return nil end })
				assert.same({ "unknown" }, { a:wanted() })
				a = new_av({ room = false })
				assert.same({ "unknown" }, { a:wanted() })
				room = { power = "on", selected = 101, kind = "unknown" }
				a = new_av()
				a:received("SET_INPUT", set_input(1000, true, false))
				assert.same({ "unknown" }, { a:wanted() })
			end)

			it("after a Director restart there is no route: a Watch is none until Director's next command, a Listen sync (K14)",
				function()
					a = new_av()
					assert.same({ "none" }, { a:wanted() }, "the box may not be on the path")
					room = { power = "on", selected = 201, kind = "listen" }
					assert.same({ "sync", "room:201:listen" }, { a:wanted() })
				end)

			it("says off for Room Off, whatever the route", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				room = { power = "off", selected = 0, kind = "off" }
				assert.same({ "off" }, { a:wanted() })
			end)

			it("says sync with room:<source>:watch for a Watch with the box on the path, none without a route", function()
				assert.same({ "none" }, { a:wanted() }, "no route: the box is not on the path")
				a:received("SET_INPUT", set_input(1000, true, false))
				assert.same({ "sync", "room:101:watch" }, { a:wanted() })
				room = { power = "on", selected = 102, kind = "watch" }
				assert.same({ "sync", "room:102:watch" }, { a:wanted() }, "another source is another key")
			end)

			it("says none for a Watch whose source is set to Do not sync", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				sources.modes[101] = "Do not sync"
				assert.same({ "none" }, { a:wanted() })
			end)

			it("says sync with room:<source>:listen for Listen, route or not, when Listen syncs (#536)", function()
				room = { power = "on", selected = 201, kind = "listen" }
				assert.same({ "sync", "room:201:listen" }, { a:wanted() })
				a:received("SET_INPUT", set_input(3000, false, true))
				assert.same({ "sync", "room:201:listen" }, { a:wanted() })
			end)

			it("says none for Listen when the owner's answer is 'leave', or its mode is Do not sync", function()
				room = { power = "on", selected = 201, kind = "listen" }
				local saved = av.LISTEN_BEHIND_RECEIVER
				av.LISTEN_BEHIND_RECEIVER = "leave"
				local kind = a:wanted()
				av.LISTEN_BEHIND_RECEIVER = saved
				assert.equal("none", kind)
				sources.modes[201] = "Do not sync"
				assert.same({ "none" }, { a:wanted() })
			end)

			it("takes the room's state through the module the driver passes, as the commands do", function()
				local state_of = { power = "on", selected = 301, kind = "watch" }
				a = new_av({ room = { state = function() return state_of end } })
				a:received("SET_INPUT", set_input(1000, true, false))
				assert.same({ "sync", "room:301:watch" }, { a:wanted() })
			end)
		end)

		it("says none on a receiver's second output: Follow Room's plan is follow.lua's", function()
			current = model_of("HSB2_second_output")
			assert.same({ "none" }, { a:wanted() })
			a = new_av({ wiring_now = function() return "second_output" end })
			assert.same({ "none" }, { a:wanted() })
		end)

		describe("remembering a source's mode (a C4:GetDevices call at every read otherwise)", function()
			local asked

			before_each(function()
				current = model_of("HSB2_behind_receiver")
				asked = 0
				sources.set = {}
				function sources:setting(id) return self.set[id] end
				local mode_for = sources.mode_for
				function sources:mode_for(...)
					asked = asked + 1
					return mode_for(self, ...)
				end
				a:received("SET_INPUT", set_input(1000, true, false))
				asked = 0
			end)

			it("asks the sources once while the selection, the setting and the route stay the same", function()
				for _ = 1, 5 do
					assert.same({ "sync", "room:101:watch" }, { a:wanted() })
				end
				assert.equal(1, asked)
			end)

			it("asks again when the room's selection, its kind or the source's own setting changes", function()
				a:wanted()
				room = { power = "on", selected = 102, kind = "watch" }
				a:wanted()
				room = { power = "on", selected = 102, kind = "listen" }
				a:wanted()
				assert.equal(3, asked)
				room = { power = "on", selected = 101, kind = "watch" }
				a:wanted()
				asked = 0
				sources.set[101] = "none"
				sources.modes[101] = "Do not sync"
				assert.same({ "none" }, { a:wanted() }, "a setting changed: not the remembered answer")
				assert.equal(1, asked)
			end)

			it("asks again after av.MEMO_MS, after a binding change and after a reset", function()
				a:wanted()
				c4.advance(av.MEMO_MS - 1)
				a:wanted()
				assert.equal(1, asked)
				c4.advance(1)
				a:wanted()
				assert.equal(2, asked)
				a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
				a:wanted()
				assert.equal(3, asked)
				a:received("SET_INPUT", set_input(1000, true, false))
				asked = 0
				a:wanted()
				a:reset()
				a:received("SET_INPUT", set_input(1000, true, false))
				asked = 0
				a:wanted()
				assert.equal(1, asked)
			end)

			it("asks every time when the sources cannot tell a source's setting", function()
				sources.setting = nil
				for _ = 1, 3 do a:wanted() end
				assert.equal(3, asked)
			end)
		end)

		describe("resume_now()", function()
			it("starts the route's mode again with { mode, syncActive } only, and no input write when the box is on it",
				function()
					a:received("SET_INPUT", set_input(1000, true, false))
					sq.sets = {}
					assert.same({ true }, { a:resume_now() })
					assert.same({ "sync" }, sq:kinds())
					assert.same({ mode = "video", syncActive = true }, sq.sets[1].fields, "no levels (#603 3.5)")
					assert.same({ kind = "sync", input = 1, mode = "video" }, sq.sets[1].tag, "an ordinary start")
				end)

			it("keeps Director's route: no proxy notification when it lands, and the route is as it was", function()
				a:received("SET_INPUT", set_input(1001, true, false))
				sq:finish(1, true)
				sq:finish(2, true)
				notified, sq.sets = {}, {}
				current = box_on(2)
				assert.is_true(a:resume_now())
				sq:finish(1, true)
				assert.same({}, notified)
				assert.same({ video = 2 }, a:routes())
			end)

			it("selects the route's input first, silently, when the box shows another", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets, notified = {}, {}
				current = box_on(3, "passthrough")
				assert.is_true(a:resume_now())
				assert.same({ "input", "sync" }, sq:kinds())
				assert.same({ hdmiActive = true, hdmiSource = "input1" }, sq.sets[1].fields)
				assert.same({ mode = "video", syncActive = true }, sq.sets[2].fields)
				sq:finish(1, true)
				sq:finish(2, true)
				assert.same({}, notified, "no INPUT_OUTPUT_CHANGED: the route did not change")
				assert.same({}, actions)
			end)

			it("uses the input's own mode: HDMI n Sync Mode, then its type", function()
				props["HDMI 2 Sync Mode"] = "Automatic"
				a:received("SET_INPUT", set_input(1001, true, false))
				sq.sets = {}
				current = box_on(2)
				a:resume_now()
				assert.equal("game", sq.sets[1].fields.mode, "HDMI 2 is a PlayStation")
			end)

			it("answers false with a text for a route with nothing to start, and writes nothing", function()
				sq.sets = {}
				assert.same({ false, "Control4 has no sync planned for this source" }, { a:resume_now() })
				props["HDMI 1 Sync Mode"] = "Do not sync"
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets = {}
				assert.same({ false, "Control4 has no sync planned for this source" }, { a:resume_now() })
				assert.equal(0, #sq.sets)
			end)

			it("answers false when the queue refuses the start", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				current = box_on(1)
				function sq:set() return false, "queue full" end
				assert.same({ false, "the box's queue did not take the start" }, { a:resume_now() })
			end)

			it("says why through Last Action when the start does not land, as the route's own start does", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets = {}
				current = box_on(1)
				a:resume_now()
				sq:finish(1, false, queue.NOT_LANDED)
				assert.same({ "Not syncing: the box did not start syncing" }, actions)
			end)

			it("lets a take-over serve the start: the busy answer reaches the same callback", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets = {}
				current = box_on(1)
				a:resume_now()
				sq:finish(1, false, queue.BUSY, "HTTP 400, box error 16")
				assert.same({ "Not syncing: " .. av.TEXT.BUSY }, actions)
			end)

			it("on a receiver's second output is Follow Room's: false, and nothing sent", function()
				current = model_of("HSB2_second_output")
				assert.same({ false, "Follow Room starts the box on a receiver's second output" }, { a:resume_now() })
				assert.equal(0, #sq.sets)
			end)

			describe("behind a receiver", function()
				before_each(function()
					current = model_of("HSB2_behind_receiver")
				end)

				it("starts the room's source's mode for a Watch with the box on the path, and no input write", function()
					sources.modes[101] = "Game"
					a:received("SET_INPUT", set_input(1000, true, false))
					sq.sets = {}
					assert.is_true(a:resume_now())
					assert.same({ "sync" }, sq:kinds())
					assert.same({ mode = "game", syncActive = true }, sq.sets[1].fields)
				end)

				it("starts music on HDMI 1 for a Listen room, as its own start does", function()
					room = { power = "on", selected = 201, kind = "listen" }
					assert.is_true(a:resume_now())
					assert.same({ "listen_input", "sync" }, sq:kinds())
					assert.same({ hdmiActive = true, hdmiSource = "input1" }, sq.sets[1].fields)
					assert.same({ mode = "music", syncActive = true }, sq.sets[2].fields)
					assert.same({}, notified)
				end)

				it("says why when there is no plan: room off, no state, a Watch with no route", function()
					room = { power = "off", selected = 0, kind = "off" }
					assert.same({ false, "the room is off" }, { a:resume_now() })
					a = new_av({ room = function() return nil end })
					assert.same({ false, "the room's source is not known yet" }, { a:resume_now() })
					room = { power = "on", selected = 101, kind = "watch" }
					a = new_av()
					assert.same({ false, "Control4 has no sync planned for this source" }, { a:resume_now() })
					assert.equal(0, #sq.sets)
				end)
			end)
		end)
	end)

	-- #602 (docs/syncbox-awake-design.md 3.1, 5.2, 5.3, 8.1, 8.2, 8.4; 16.3 B).
	describe("#602: rest awake, the pre-flight, the start's plan and the session", function()
		local gos, plans, heard

		local function box(input, edit)
			return model_of("HSB2", function(raw)
				raw.execution.mode, raw.execution.syncActive = "passthrough", false
				raw.execution.hdmiSource = "input" .. input
				if edit then edit(raw) end
			end)
		end

		local function asleep_on(input)
			return box(input, function(raw)
				raw.execution.mode, raw.execution.hdmiActive = "powersave", false
			end)
		end

		-- A read with no signal on the selected input (AF4).
		local function dark_on(input)
			return box(input, function(raw)
				raw.hdmi.contentSpecs, raw.hdmi.videoSyncSupported = "0 x 0 @ 0 - SDR", false
			end)
		end

		local function go(model)
			local g = assert(table.remove(gos, 1), "no pre-flight waits")
			g(model or current)
		end

		local function fields_of(kind)
			for _, e in ipairs(sq.sets) do
				if e.tag.kind == kind then return e.fields end
			end
			return nil
		end

		local function rig(extra)
			local deps = {
				preflight = function(g) gos[#gos + 1] = g end,
				start_plan = function(fields, model, tag, cb)
					plans[#plans + 1] = { fields = fields, model = model, tag = tag, cb = cb }
					return fields
				end,
				started = function(origin) heard[#heard + 1] = origin end,
			}
			for k, v in pairs(extra or {}) do deps[k] = v end
			a = new_av(deps)
		end

		before_each(function()
			gos, plans, heard = {}, {}, {}
			current = box(1)
			rig()
		end)

		describe("Room Off and a source that leaves the box (3.1)", function()
			it("sends syncActive false in line and behind a receiver, and OFF once a read shows it", function()
				for _, fixture in ipairs({ "HSB2", "HSB2_behind_receiver" }) do
					current = model_of(fixture) -- syncing: no start from rest, so nothing waits
					rig()
					notified, sq.sets = {}, {}
					a:received("SET_INPUT", set_input(1000, true, false))
					a:received("OFF", {})
					local off = sq.sets[#sq.sets]
					assert.same({ syncActive = false }, off.fields, fixture)
					assert.same({}, notified)
					off.cb(off.tag, true)
					assert.same({ "OFF" }, commands(), fixture)
				end
			end)

			it("sends no power save from any command, wiring, old property value or plan", function()
				local function sweep(fixture, room_kinds)
					for _, setting in ipairs({ "Power save", "Stop syncing and keep the picture" }) do
						props["At Room Off"], props["When The Source Leaves The Box"] = setting, setting
						for _, start in ipairs({ box(1), asleep_on(2), model_of(fixture) }) do
							current = start
							rig()
							room = { power = "on", selected = 101, kind = "watch" }
							a:received("ON", {})
							a:received("SET_INPUT", set_input(1001, true, false))
							a:received("SET_INPUT", set_input(3001, false, true))
							a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
							a:received("DISCONNECT_OUTPUT", { OUTPUT = "4000" })
							c4.advance(av.OFF_WINDOW_MS)
							a:received("SET_INPUT", set_input(1000, true, false))
							a:resume_now()
							for _, kind in ipairs(room_kinds) do
								local before = room
								room = { power = kind == "off" and "off" or "on", selected = 201, kind = kind }
								a:room_changed(room, before)
							end
							a:received("OFF", {})
							a:received("DISCONNECT_OUTPUT", {})
							c4.advance(av.OFF_WINDOW_MS)
							while #gos > 0 do go() end
						end
					end
				end
				sweep("HSB2", {})
				sweep("HSB2_behind_receiver", { "listen", "watch", "off", "listen" })
				assert.truthy(#sq.sets > 20)
				for _, e in ipairs(sq.sets) do
					assert.is_true(e.fields.mode ~= "powersave", "never mode powersave")
					assert.is_true(e.fields.hdmiActive ~= false, "never hdmiActive false")
					assert.is_nil(e.fields.toggleHdmiActive)
				end
			end)

			it("names no power-save write in the code of av.lua or follow.lua (the cure's sleep is seat.lua's)", function()
				for _, file in ipairs({ "src/hue_syncbox/syncbox/av.lua", "src/hue_syncbox/syncbox/follow.lua" }) do
					local fh = assert(io.open(file, "r"))
					local code = {}
					for line in fh:lines() do
						code[#code + 1] = (line:gsub("%-%-.*$", ""))
					end
					fh:close()
					local text = table.concat(code, "\n")
					assert.is_nil(text:find('mode%s*=%s*"powersave"'), file)
					assert.is_nil(text:find("hdmiActive%s*=%s*false"), file)
					assert.is_nil(text:find("toggleHdmiActive", 1, true), file)
					assert.is_nil(text:find("At Room Off", 1, true), file)
					assert.is_nil(text:find("When The Source Leaves The Box", 1, true), file)
				end
				assert.is_nil(av.ROOM_OFF_PROPERTY)
				assert.is_nil(av.LEAVES_PROPERTY)
				assert.is_nil(av.POWER_SAVE)
			end)
		end)

		describe("the pre-flight (5.2)", function()
			it("holds a start from rest for the fresh read, and plans Room On's commands as one start", function()
				a:received("ON", {})
				a:received("SET_INPUT", set_input(1000, true, false))
				a:received("SET_INPUT", set_input(3000, false, true))
				assert.equal(0, #sq.sets, "nothing before the fresh read")
				assert.equal(1, #gos, "one pre-flight for the three commands")
				go()
				assert.same({ "on", "input", "sync", "input", "sync" }, sq:kinds())
				assert.equal(1, #plans)
				assert.same({ hdmiActive = true, hdmiSource = "input1", mode = "video", syncActive = true }, plans[1].fields)
				assert.same({ "av" }, heard)
				for i = 1, 5 do sq:finish(i, true) end
				assert.same({ "ON", "INPUT_OUTPUT_CHANGED", "INPUT_OUTPUT_CHANGED" }, commands())
			end)

			it("does not hold zapping, nor a start while the box syncs", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				go()
				sq.sets = {}
				a:received("SET_INPUT", set_input(1001, true, false))
				assert.same({ "input", "sync" }, sq:kinds(), "zapping goes at once")
				assert.equal(0, #gos)
				current = model_of("HSB2") -- syncing video, nothing routed (a restart)
				rig()
				sq.sets = {}
				a:received("SET_INPUT", set_input(1001, true, false))
				assert.same({ "input", "sync" }, sq:kinds())
				assert.equal(0, #gos)
			end)

			it("plans on the read the pre-flight brings", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				local fresh = asleep_on(1)
				go(fresh)
				assert.equal(fresh, plans[1].model)
				assert.is_nil(plans[1].fields.hdmiSource, "the fresh read shows the box asleep on HDMI 1")
			end)

			it("lets Room Off end a start that waits: the sync start superseded, the wake and the input sent, then the stop",
				function()
					a:received("ON", {})
					a:received("SET_INPUT", set_input(1001, true, false))
					a:received("OFF", {})
					assert.same({ "on", "input", "off" }, sq:kinds())
					assert.same({ syncActive = false }, sq.sets[3].fields)
					assert.same({}, actions, "a superseded start says nothing")
					go()
					assert.equal(3, #sq.sets, "the late read sends nothing more")
					assert.equal(0, #plans)
				end)

			it("lets a source that leaves the box end a start that waits", function()
				a:received("ON", {})
				a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
				c4.advance(av.OFF_WINDOW_MS)
				assert.same({ "on", "leave" }, sq:kinds())
				go()
				assert.equal(2, #sq.sets)
			end)

			it("sends the start on the last read when the pre-flight raises, and drops it at a reset", function()
				rig({ preflight = function() error("no poller") end })
				a:received("SET_INPUT", set_input(1000, true, false))
				assert.same({ "input", "sync" }, sq:kinds())
				rig()
				sq.sets = {}
				a:received("SET_INPUT", set_input(1000, true, false))
				a:reset()
				go()
				assert.equal(0, #sq.sets)
				assert.same({}, actions)
			end)

			it("leaves no timer and no waiting start after stop() (OnDriverDestroyed)", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
				a:stop()
				c4.advance(av.OFF_WINDOW_MS)
				go()
				assert.equal(0, #sq.sets)
				assert.same({}, actions)
			end)

			it("without a pre-flight a start goes at once, as before #602", function()
				rig({ preflight = false })
				a:received("ON", {})
				assert.same({ "on" }, sq:kinds())
			end)

			it("behind a receiver: a Listen from an off room waits; OFF while it listens does not", function()
				current = model_of("HSB2_behind_receiver", function(raw)
					raw.execution.mode, raw.execution.syncActive = "passthrough", false
				end)
				rig()
				local off = { power = "off", selected = 0, kind = "off" }
				room = { power = "on", selected = 201, kind = "listen" }
				a:room_changed(room, off)
				assert.equal(0, #sq.sets)
				go()
				assert.same({ "listen_input", "sync" }, sq:kinds())
				sq.sets = {}
				a:received("OFF", {})
				assert.same({ "listen_input", "sync" }, sq:kinds(), "the Listen session goes on")
				assert.equal(0, #gos)
			end)
		end)

		describe("the start's plan (5.2, 5.3; AC113)", function()
			it("is asked with the merged fields, the read, the start's tag and a callback; its fields are what goes",
				function()
					rig({ start_plan = function(fields, model, tag, cb)
						plans[#plans + 1] = { fields = fields, model = model, tag = tag, cb = cb }
						local out = {}
						for k, v in pairs(fields) do out[k] = v end
						out.hdmiSource, out.brightness = nil, 120
						return out, "cure"
					end })
					a:received("SET_INPUT", set_input(1001, true, false))
					go()
					assert.same({ kind = "sync", input = 2, mode = "game" }, plans[1].tag)
					assert.equal("function", type(plans[1].cb))
					assert.equal(current, plans[1].model)
					assert.same({ hdmiActive = true }, fields_of("input"))
					assert.same({ mode = "game", syncActive = true, brightness = 120 }, fields_of("sync"),
						"a field the plan adds goes with the start")
					sq:finish(1, true)
					assert.equal("INPUT_OUTPUT_CHANGED", notified[1][1], "the input's own answer is kept")
				end)

			it("is not asked for writes that start no sync: a Do not sync route, a stop", function()
				props["HDMI 2 Sync Mode"] = "Do not sync"
				a:received("SET_INPUT", set_input(1001, true, false))
				go()
				a:received("OFF", {})
				assert.equal(0, #plans)
				assert.same({ "input", "no_sync", "off" }, sq:kinds())
			end)

			it("is asked for Listen's music start behind a receiver too (AC113), on the receiver's input", function()
				current = model_of("HSB2_behind_receiver", function(raw)
					raw.execution.mode, raw.execution.syncActive = "passthrough", false
					raw.execution.hdmiSource = "input3"
				end)
				rig()
				room = { power = "on", selected = 201, kind = "listen" }
				a:room_changed(room, { power = "off", selected = 0, kind = "off" })
				go()
				assert.same({ hdmiActive = true, hdmiSource = "input1", mode = "music", syncActive = true }, plans[1].fields)
				a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1001", IS_BOUND = "True" })
				sq.sets = {}
				a:received("OFF", {})
				assert.same({ hdmiActive = true, hdmiSource = "input2", mode = "music", syncActive = true }, plans[2].fields,
					"the input Composer connects to the receiver")
			end)

			it("sends no hdmiSource with the wake on the input an asleep box reads, with or without a plan", function()
				for _, plan in ipairs({ true, false }) do
					current = asleep_on(1)
					rig(plan and {} or { start_plan = false })
					sq.sets = {}
					a:received("ON", {})
					a:received("SET_INPUT", set_input(1000, true, false))
					go()
					for _, e in ipairs(sq.sets) do
						assert.is_nil(e.fields.hdmiSource, "the box wakes where it sleeps (AF20)")
					end
					assert.same({ hdmiActive = true }, fields_of("input"))
					assert.same({ mode = "video", syncActive = true }, fields_of("sync"))
					sq:finish(2, true)
					assert.equal("INPUT_OUTPUT_CHANGED", notified[#notified][1])
				end
				current = asleep_on(2)
				rig()
				sq.sets = {}
				a:received("SET_INPUT", set_input(1000, true, false))
				go()
				assert.same({ hdmiActive = true, hdmiSource = "input1" }, fields_of("input"), "asleep elsewhere: named")
			end)

			it("keeps that hdmiSource when a write still in the queue names another input (the read is older)", function()
				current = asleep_on(1)
				rig()
				function sq:target()
					local out = {}
					for _, e in ipairs(self.sets) do
						for k, v in pairs(e.fields) do out[k] = v end
					end
					return out
				end
				a:received("SET_INPUT", set_input(1001, true, false))
				go()
				a:received("SET_INPUT", set_input(1000, true, false)) -- the queue still holds HDMI 2's write
				assert.same({ hdmiActive = true, hdmiSource = "input1" }, sq.sets[3].fields, "it must supersede HDMI 2")
			end)

			it("keeps the fields when the plan raises or answers nothing", function()
				for _, bad in ipairs({ function() error("seat") end, function() return nil end }) do
					rig({ start_plan = bad })
					sq.sets = {}
					a:received("SET_INPUT", set_input(1001, true, false))
					go()
					assert.same({ hdmiActive = true, hdmiSource = "input2" }, fields_of("input"))
					assert.same({ mode = "game", syncActive = true }, fields_of("sync"))
				end
			end)

			it("SR3 (after 'seat'): the wake goes, and the seat's start answers the input and the start", function()
				current = asleep_on(2)
				rig({ start_plan = function(fields, model, tag, cb)
					plans[#plans + 1] = { fields = fields, model = model, tag = tag, cb = cb }
					return { hdmiActive = true }, "seat"
				end })
				a:received("SET_INPUT", set_input(1000, true, false))
				go()
				assert.equal(1, #sq.sets)
				assert.same({ hdmiActive = true }, sq.sets[1].fields)
				sq:finish(1, true)
				assert.same({}, notified, "the wake is not the input")
				local p = plans[1]
				p.cb(p.tag, true, current)
				assert.same({ "INPUT_OUTPUT_CHANGED" }, commands(), "answered by the seat's start")
				assert.same({ "av" }, heard)
			end)

			it("tells keep-awake of each start it queues, and of no stop", function()
				a:received("SET_INPUT", set_input(1000, true, false))
				go()
				a:received("SET_INPUT", set_input(1001, true, false))
				a:resume_now()
				assert.same({ "av", "av", "av" }, heard)
				a:received("OFF", {})
				a:received("DISCONNECT_OUTPUT", {})
				c4.advance(av.OFF_WINDOW_MS)
				assert.same({ "av", "av", "av" }, heard)
				a:received("ON", {})
				go()
				assert.same({ "av", "av", "av", "av" }, heard, "a wake is a start-type intent (4.6)")
			end)
		end)

		describe("behind a receiver, Control4's input (8.1)", function()
			before_each(function()
				current = model_of("HSB2_behind_receiver") -- syncing video on HDMI 1
				rig()
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets, notified = {}, {}
			end)

			it("a source change names the route's input when a read shows the box on another, and only then", function()
				local before = room
				room = { power = "on", selected = 102, kind = "watch" }
				a:room_changed(room, before)
				assert.same({ "sync" }, sq:kinds())
				current = model_of("HSB2_behind_receiver", function(raw) raw.execution.hdmiSource = "input3" end)
				sq.sets = {}
				a:room_changed(before, room)
				assert.same({ "input", "sync" }, sq:kinds())
				assert.same({ hdmiActive = true, hdmiSource = "input1" }, sq.sets[1].fields)
				sq:finish(1, true)
				assert.same({}, notified, "Director's route is not touched")
			end)

			it("Resume Sync Now names it too when the box is on another", function()
				assert.is_true(a:resume_now())
				assert.same({ "sync" }, sq:kinds())
				current = model_of("HSB2_behind_receiver", function(raw)
					raw.execution.hdmiSource, raw.execution.mode, raw.execution.syncActive = "input2", "passthrough", false
				end)
				sq.sets = {}
				assert.is_true(a:resume_now())
				assert.same({ "input", "sync" }, sq:kinds())
				assert.same({ hdmiActive = true, hdmiSource = "input1" }, sq.sets[1].fields)
			end)
		end)

		describe("session() (8.2, 8.4)", function()
			it("in line: unknown after a restart until Director routes; start, then watching at a picture on the route's input",
				function()
					assert.same({ state = "unknown", plan = "unknown", room = "unknown", why = "no route" }, a:session())
					a:received("SET_INPUT", set_input(1001, true, false))
					local s = a:session()
					assert.same({ "start", "sync", 2, 2, "selected", "on" },
						{ s.state, s.plan, s.selected, s.target, s.why, s.room })
					a:confirm(box(1))
					assert.equal("start", a:session().state, "a picture on another input")
					a:confirm(dark_on(2))
					assert.equal("start", a:session().state, "no signal")
					a:confirm(box(2))
					assert.equal("watching", a:session().state)
					a:received("SET_INPUT", set_input(3001, false, true))
					assert.equal("watching", a:session().state, "the audio half of the same route")
					a:received("SET_INPUT", set_input(1002, true, false))
					assert.equal("start", a:session().state, "zapping: a new route")
					props["HDMI 3 Sync Mode"] = "Do not sync"
					assert.equal("no_sync", a:session().plan)
				end)

			it("in line: off only after Director's OFF; rest after ON alone or a source that leaves the box", function()
				a:received("ON", {})
				assert.same({ "rest", "unknown", "on" }, { a:session().state, a:session().plan, a:session().room })
				a:received("SET_INPUT", set_input(1000, true, false))
				a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
				c4.advance(av.OFF_WINDOW_MS)
				local s = a:session()
				assert.same({ "rest", "no_sync", "bypass" }, { s.state, s.plan, s.room })
				a:received("OFF", {})
				s = a:session()
				assert.same({ "off", "off", "off" }, { s.state, s.plan, s.room })
				assert.is_nil(s.selected)
				assert.is_nil(s.target)
				a:received("SET_INPUT", set_input(1000, true, false))
				assert.equal("start", a:session().state, "routed again")
				a:reset()
				assert.equal("unknown", a:session().state, "a wiring change or Forget Pairing")
			end)

			it("selected follows every Control4 input write: in a session until the route changes, at rest until Room On or Off",
				function()
					a:received("SET_INPUT", set_input(1000, true, false))
					assert.equal(1, a:session().selected)
					a:selected(3)
					assert.same({ 3, 3, "selected" }, { a:session().selected, a:session().target, a:session().why })
					a:confirm(box(1))
					assert.equal(3, a:session().selected, "a read is no selection")
					a:received("SET_INPUT", set_input(1001, true, false))
					assert.equal(2, a:session().selected, "the route changed")
					a:received("OFF", {})
					assert.is_nil(a:session().selected, "Room Off")
					a:selected(4)
					assert.same({ 4, 4, "selected" }, { a:session().selected, a:session().target, a:session().why },
						"at rest: Get Ready or Select HDMI Input")
					a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
					c4.advance(av.OFF_WINDOW_MS)
					a:selected(4)
					a:selected(9)
					a:selected("x")
					assert.equal(4, a:session().selected, "only an input the switch has")
					a:received("ON", {})
					assert.is_nil(a:session().selected, "Room On")
					a:received("SET_INPUT", set_input(1000, true, false))
					while #gos > 0 do go() end
					sq.sets = {}
					a:selected(2)
					current = box(3)
					a:resume_now()
					assert.same({ hdmiActive = true, hdmiSource = "input2" }, fields_of("input"),
						"the put-back's own start names the selection")
					assert.equal(2, a:session().selected)
				end)

			it("behind a receiver: unknown for a Watch after a restart, off for an off room, a bypass after the source left",
				function()
					current = model_of("HSB2_behind_receiver")
					rig()
					assert.same({ "unknown", "unknown" }, { a:session().state, a:session().plan }, "K14: no route yet")
					room = { power = "off", selected = 0, kind = "off" }
					assert.same({ "off", "off", "off" }, { a:session().state, a:session().plan, a:session().room })
					room = { power = "on", selected = 101, kind = "watch" }
					a:received("SET_INPUT", set_input(1000, true, false))
					assert.same({ "start", "sync", 1 }, { a:session().state, a:session().plan, a:session().target })
					sources.modes[101] = "Do not sync"
					assert.equal("no_sync", a:session().plan)
					sources.modes[101] = nil
					a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000" })
					c4.advance(av.OFF_WINDOW_MS)
					local s = a:session()
					assert.same({ "rest", "no_sync", "bypass" }, { s.state, s.plan, s.room })
				end)

			it("behind a receiver: a room that listens is a session with plan sync after OFF and after the source leaves,"
				.. " its target the receiver's connection", function()
					current = model_of("HSB2_behind_receiver")
					rig()
					a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
					room = { power = "on", selected = 201, kind = "listen" }
					a:received("SET_INPUT", set_input(3000, false, true))
					a:received("OFF", {})
					local s = a:session()
					assert.same({ "watching", "sync", 1, "connection", "on" }, { s.state, s.plan, s.target, s.why, s.room })
					a:received("SET_INPUT", set_input(3000, false, true))
					a:received("DISCONNECT_OUTPUT", { OUTPUT = "4000" })
					c4.advance(av.OFF_WINDOW_MS)
					s = a:session()
					assert.same({ "watching", "sync", 1, "connection" }, { s.state, s.plan, s.target, s.why })
					a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "False" })
					a:received("OFF", {})
					s = a:session()
					assert.same({ "watching", "sync" }, { s.state, s.plan })
					assert.is_nil(s.selected, "HDMI 1 by default is no Control4 selection (8.1)")
					assert.same({ nil, "no connection" }, { s.target, s.why })
					a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
					a:received("BINDING_CHANGE_ACTION", { BINDING_ID = "1002", IS_BOUND = "True" })
					assert.same({ nil, "several connections" }, { a:session().target, a:session().why })
				end)

			it("on a receiver's second output is follow.lua's: unknown", function()
				current = model_of("HSB2_second_output")
				rig()
				a:selected(1)
				local s = a:session()
				assert.same({ "unknown", "unknown", "unknown" }, { s.state, s.plan, s.room })
			end)
		end)

		describe("resume_now(done) (8.2)", function()
			it("answers done once when the start lands, or with why when it does not", function()
				current = model_of("HSB2") -- syncing: no pre-flight
				rig()
				a:received("SET_INPUT", set_input(1000, true, false))
				sq.sets = {}
				local answers = {}
				assert.is_true(a:resume_now(function(ok, why) answers[#answers + 1] = { ok, why } end))
				sq:finish(1, true)
				assert.same({ { true } }, answers)
				sq.sets = {}
				a:resume_now(function(ok, why) answers[#answers + 1] = { ok, why } end)
				sq:finish(1, false, queue.NOT_LANDED)
				assert.same({ true }, answers[1])
				assert.same({ false, queue.NOT_LANDED }, answers[2])
				assert.same({ false, "Control4 has no sync planned for this source" },
					{ new_av():resume_now(function() error("never called") end) })
			end)
		end)

		describe("av.waiter, the driver's deps.preflight", function()
			local w, asked

			before_each(function()
				asked = {}
				w = av.waiter({
					now = function() return c4:GetTime() end,
					after = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
					soon = function(why) asked[#asked + 1] = why end,
					log = log,
				})
			end)

			it("goes at once on a read no older than FRESH_MS", function()
				local m = box(1)
				w:observe(m)
				c4.advance(av.FRESH_MS)
				local got
				w:wait(function(model) got = model end)
				assert.equal(m, got)
				assert.same({}, asked)
			end)

			it("asks for a read and goes at the next one; with none, on the last after PREFLIGHT_MAX_MS", function()
				local old, fresh = box(1), box(2)
				w:observe(old)
				c4.advance(av.FRESH_MS + 1)
				local got = {}
				w:wait(function(model) got[#got + 1] = model end)
				assert.same({ "preflight" }, asked)
				assert.same({}, got)
				w:observe(fresh)
				assert.same({ fresh }, got)
				c4.advance(av.PREFLIGHT_MAX_MS * 2)
				assert.equal(1, #got, "each go once")
				c4.advance(av.FRESH_MS + 1)
				w:wait(function(model) got[#got + 1] = model end)
				c4.advance(av.PREFLIGHT_MAX_MS - 1)
				assert.equal(1, #got)
				c4.advance(1)
				assert.same({ fresh, fresh }, got, "no read came: the last one")
			end)

			it("serves every wait with one read, and calls none after stop", function()
				local got = 0
				w:wait(function() got = got + 1 end)
				w:wait(function() error("a start that fails") end)
				w:wait(function() got = got + 1 end)
				assert.same({ "preflight" }, asked, "one read asked")
				w:observe(box(1))
				assert.equal(2, got)
				c4.advance(av.FRESH_MS + 1)
				w:wait(function() got = got + 1 end)
				w:stop()
				w:observe(box(1))
				c4.advance(av.PREFLIGHT_MAX_MS)
				assert.equal(2, got)
			end)
		end)
	end)

	-- #603 (docs/syncbox-levels-design.md 2.1, 3.2, 3.5, 9.2, 9.4 D): the periods are gone. Every
	-- sync start this module queues is { mode, syncActive = true } and nothing else, in every
	-- wiring; the session's brightness and intensity are syncbox/levels.lua's, written after the
	-- start lands, never inside its PUT. A start the queue refuses is not sent again.
	describe("#603: a start carries no levels", function()
		local LEVEL_FIELDS = { "intensity", "brightness", "video", "game", "music", "cycleIntensity",
			"incrementBrightness", "backgroundLighting" }

		-- The modes of the sync starts the recording queue holds, in order; each start is exactly
		-- { mode, syncActive = true }, and no write names a level field.
		local function start_modes(what)
			local modes = {}
			for i, e in ipairs(sq.sets) do
				for _, k in ipairs(LEVEL_FIELDS) do
					assert.is_nil(e.fields[k], string.format("%s: write %d names %s", what, i, k))
				end
				if e.fields.syncActive == true or e.fields.mode ~= nil then
					assert.same({ mode = e.fields.mode, syncActive = true }, e.fields, what)
					modes[#modes + 1] = e.fields.mode
				end
			end
			return modes
		end

		-- A dependency the driver no longer passes (2.1, 9.3 item 11); av must not ask it.
		local asked
		local function stale_period()
			return function()
				asked = asked + 1
				return { intensity = "subtle", brightness = 80 }
			end
		end

		before_each(function()
			asked = 0
		end)

		it("in line: SET_INPUT in each mode and Resume Sync Now queue { mode, syncActive } only", function()
			a = new_av({ period = stale_period() })
			props["HDMI 3 Sync Mode"] = "Music"
			a:received("SET_INPUT", set_input(1000, true, false))  -- an Apple TV: video
			a:received("SET_INPUT", set_input(1001, true, false))  -- a PlayStation: game
			a:received("SET_INPUT", set_input(1002, true, false))  -- the dealer's setting: music
			a:received("SET_INPUT", set_input(3003, false, true))  -- an audio-only route: music
			assert.is_true(a:resume_now())
			assert.same({ "video", "game", "music", "music", "music" }, start_modes("in line"))
			assert.equal(0, asked, "no period is asked")
		end)

		it("behind a receiver: SET_INPUT, the followed room's source, Listen, OFF while it listens and Resume Sync Now",
			function()
				current = model_of("HSB2_behind_receiver")
				a = new_av({ period = stale_period() })
				sources.modes[102] = "Game"
				local watch = room
				a:received("SET_INPUT", set_input(1000, true, false))
				local other = { power = "on", selected = 102, kind = "watch" }
				room = other
				a:room_changed(other, watch)
				local listen = { power = "on", selected = 201, kind = "listen" }
				room = listen
				a:room_changed(listen, other)
				a:received("OFF", {})
				assert.is_true(a:resume_now())
				assert.same({ "video", "game", "music", "music", "music" }, start_modes("behind a receiver"))
				assert.equal(0, asked, "no period is asked")
			end)

		it("on a receiver's second output queues nothing at all: Follow Room's start is follow.lua's", function()
			current = model_of("HSB2_second_output")
			a = new_av({ period = stale_period() })
			a:received("ON", {})
			a:received("SET_INPUT", set_input(1000, true, false))
			a:resume_now()
			assert.equal(0, #sq.sets)
			assert.equal(0, asked)
		end)

		it("Room On from rest through the pre-flight and the start's plan: one start, planned and sent without levels",
			function()
				local gos, planned = {}, {}
				current = model_of("HSB2", function(raw)
					raw.execution.mode, raw.execution.syncActive = "passthrough", false
				end)
				a = new_av({
					period = stale_period(),
					preflight = function(g) gos[#gos + 1] = g end,
					start_plan = function(fields)
						planned[#planned + 1] = fields
						return fields
					end,
				})
				a:received("ON", {})
				a:received("SET_INPUT", set_input(1000, true, false))
				a:received("SET_INPUT", set_input(3000, false, true))
				assert.equal(1, #gos)
				gos[1](current)
				assert.equal(1, #planned)
				assert.same({ hdmiActive = true, hdmiSource = "input1", mode = "video", syncActive = true }, planned[1])
				assert.same({ "video", "video" }, start_modes("Room On"), "the video and the audio half")
				assert.equal(0, asked)
			end)

		it("sends a start the queue refuses once: no retry without its level fields (the stage 4 fallback is gone)",
			function()
				local calls = {}
				function sq:set(fields, tag)
					calls[#calls + 1] = { fields = fields, tag = tag }
					return false, "queue full"
				end
				-- A plan that adds a level field (as the seat module may): it goes with the start, once.
				a = new_av({ start_plan = function(fields)
					local out = {}
					for k, v in pairs(fields) do out[k] = v end
					out.brightness = 120
					return out
				end })
				current = model_of("HSB2", function(raw) raw.execution.hdmiSource = "input2" end)
				a:received("SET_INPUT", set_input(1000, true, false))
				local function syncs()
					local out = {}
					for _, call in ipairs(calls) do
						if call.tag.kind == "sync" then out[#out + 1] = call.fields end
					end
					return out
				end
				assert.same({ { mode = "video", syncActive = true, brightness = 120 } }, syncs())
				assert.is_nil(table.concat(lines, "\n"):find("refused; syncing with the box's own", 1, true))
				calls = {}
				assert.same({ false, "the box's queue did not take the start" }, { a:resume_now() })
				assert.equal(1, #syncs(), "Resume Sync Now's start, once")
			end)

		it("names no period, intensity or brightness in the code of av.lua", function()
			local fh = assert(io.open("src/hue_syncbox/syncbox/av.lua", "r"))
			local code = {}
			for line in fh:lines() do
				code[#code + 1] = (line:gsub("%-%-.*$", ""))
			end
			fh:close()
			local text = table.concat(code, "\n")
			for _, word in ipairs({ "period", "intensity", "brightness" }) do
				assert.is_nil(text:find(word, 1, true), word)
			end
		end)
	end)

	describe("end to end against the Lua fake box (queue, client and poller)", function()
		local clientmod, pollermod, h, c, p, q

		local function rig(fixture)
			for _, m in ipairs({ "common.https", "syncbox.client", "syncbox.poller" }) do package.loaded[m] = nil end
			clientmod, pollermod = require("syncbox.client"), require("syncbox.poller")
			h = fake.syncbox({ registrations = { [F.REGISTRATION_ID] = F.TOKEN }, state = fixture and F.state[fixture] })
			local timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end
			local now = function() return c4:GetTime() end
			c = clientmod.new({ address = F.ADDRESS, token = F.TOKEN, log = log, timer = timer, now = now })
			c:set_trusted(true)
			p = pollermod.new({ client = c, timer = timer, now = now, log = log,
				on_state = function(m) a:confirm(m) end })
			q = queue.new({ client = c, poller = p, timer = timer, now = now, log = log })
			a = new_av({ queue = q, state_now = function() return p:last_model() end })
			p:start()
		end

		local function box_put(body)
			assert.equal(200, (h:request("PUT", "/execution", { Authorization = "Bearer " .. F.TOKEN }, body)))
		end

		local function puts()
			return h:requests_of("PUT", "/api/v1/execution")
		end

		it("Watch on HDMI 2 from power save: one PUT, then ON and both INPUT_OUTPUT_CHANGED after the read",
			function()
				rig()
				box_put({ mode = "powersave" })
				c4.advance(5000)
				local before = #puts()
				a:received("ON", {})
				a:received("SET_INPUT", set_input(1001, true, false))
				a:received("SET_INPUT", set_input(3001, false, true))
				c4.advance(queue.COALESCE_MS)
				assert.equal(before + 1, #puts())
				assert.same({ hdmiActive = true, hdmiSource = "input2", mode = "game", syncActive = true },
					puts()[#puts()].json)
				assert.equal("game", h:value("execution.mode"))
				assert.same({}, notified, "nothing before a read shows it")
				c4.advance(1000)
				assert.same({ "ON", "INPUT_OUTPUT_CHANGED", "INPUT_OUTPUT_CHANGED" }, commands())
				assert.same({ INPUT = 1001, OUTPUT = 2000, AUDIO = "False", VIDEO = "True" }, notified[2][2])
				assert.same({ INPUT = 3001, OUTPUT = 4000, AUDIO = "True", VIDEO = "False" }, notified[3][2])
				assert.same({}, actions)
			end)

		it("starts the sync on the box's own levels: no level in the start's PUT, none changed (#603)", function()
			rig()
			box_put({ syncActive = false })
			c4.advance(5000)
			local levels = { "execution.brightness", "execution.video.intensity", "execution.game.intensity",
				"execution.music.intensity" }
			local was = {}
			for i, path in ipairs(levels) do was[i] = h:value(path) end
			assert.is_not_nil(was[1])
			local before = #puts()
			a:received("SET_INPUT", set_input(1001, true, false))
			c4.advance(queue.COALESCE_MS + 1000)
			assert.equal(before + 1, #puts())
			assert.same({ hdmiActive = true, hdmiSource = "input2", mode = "game", syncActive = true },
				puts()[before + 1].json)
			assert.equal("game", h:value("execution.mode"))
			assert.is_true(p:last_model().syncing)
			for i, path in ipairs(levels) do
				assert.equal(was[i], h:value(path), path)
			end
			c4.advance(10000)
			assert.equal(before + 1, #puts(), "nothing after the start: the levels are not av's")
		end)

		it("Room Off with DISCONNECT_OUTPUT then OFF: the sync stops, the box stays awake, OFF after the read (#602)",
			function()
				rig()
				a:received("SET_INPUT", set_input(1000, true, false))
				c4.advance(queue.COALESCE_MS + 1000)
				notified = {}
				local before = #puts()
				a:received("DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True", AUDIO = "False" })
				a:received("OFF", {})
				c4.advance(queue.COALESCE_MS)
				assert.same({ syncActive = false }, puts()[before + 1].json)
				assert.equal("passthrough", h:value("execution.mode"))
				assert.is_true(h:value("execution.hdmiActive"))
				assert.same({}, notified)
				c4.advance(1000)
				assert.same({ "OFF" }, commands())
				c4.advance(10000)
				assert.equal(before + 1, #puts(), "the disconnect did nothing of its own")
				assert.equal("passthrough", h:value("execution.mode"))
			end)

		it("Room On from power save waits for the pre-flight's fresh read, then wakes the box where it slept (#602 5.2)",
			function()
				for _, m in ipairs({ "common.https", "syncbox.client", "syncbox.poller" }) do package.loaded[m] = nil end
				clientmod, pollermod = require("syncbox.client"), require("syncbox.poller")
				h = fake.syncbox({ registrations = { [F.REGISTRATION_ID] = F.TOKEN } })
				local timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end
				local now = function() return c4:GetTime() end
				c = clientmod.new({ address = F.ADDRESS, token = F.TOKEN, log = log, timer = timer, now = now })
				c:set_trusted(true)
				local w = av.waiter({ now = now, after = timer, log = log, soon = function(why) p:soon(why) end })
				local reads = 0
				p = pollermod.new({ client = c, timer = timer, now = now, log = log,
					on_state = function(m) reads = reads + 1; a:confirm(m); w:observe(m) end })
				q = queue.new({ client = c, poller = p, timer = timer, now = now, log = log })
				local planned = {}
				a = new_av({ queue = q, state_now = function() return p:last_model() end,
					preflight = function(g) w:wait(g) end,
					start_plan = function(fields, model)
						planned[#planned + 1] = { fields = fields, model = model, gets = #h:requests_of("GET") }
						return fields
					end })
				p:start()
				c4.advance(1000)
				box_put({ syncActive = false })
				box_put({ mode = "powersave" })
				c4.advance(40000)
				assert.equal("powersave", p:last_model().mode)
				local seen = reads
				while reads == seen do c4.advance(100) end
				c4.advance(av.FRESH_MS + 500) -- the last read is no longer fresh; the next is 30 s away
				h:fault("latency", { ms = 300, method = "GET" }) -- a read on the LAN is no instant
				local before, gets = #puts(), #h:requests_of("GET")
				a:received("ON", {})
				a:received("SET_INPUT", set_input(1000, true, false))
				a:received("SET_INPUT", set_input(3000, false, true))
				assert.equal(before, #puts(), "nothing before the fresh read")
				c4.advance(av.PREFLIGHT_MAX_MS)
				assert.equal(before + 1, #puts())
				assert.same({ hdmiActive = true, mode = "video", syncActive = true }, puts()[before + 1].json,
					"one PUT: the wake on the input it slept on, with no hdmiSource (AR2, AF20)")
				assert.equal(1, #planned, "one start for the three commands")
				assert.is_true(planned[1].gets > gets, "planned on a read asked after the commands")
				assert.equal("powersave", planned[1].model.mode, "a read of the box still asleep")
				c4.advance(2000)
				assert.same({ "ON", "INPUT_OUTPUT_CHANGED", "INPUT_OUTPUT_CHANGED" }, commands())
				assert.equal("video", h:value("execution.mode"))
				w:stop()
				p:stop()
			end)

		it("tries 4 times 2 s apart when the box does not take the input, then says Not switched", function()
			rig()
			h:fault("5xx", { method = "PUT" })
			local before = #puts()
			a:received("SET_INPUT", set_input(1002, true, false))
			c4.advance(queue.COALESCE_MS)
			c4.advance(4 * queue.RETRY_MS)
			local tries = {}
			for i = before + 1, #puts() do tries[#tries + 1] = puts()[i] end
			assert.equal(4, #tries)
			assert.same({ "Not switched: the box did not change input" }, { actions[1] })
			assert.same({}, notified)
			assert.equal("input1", h:value("execution.hdmiSource"))
		end)

		it("switches the input while another app streams, and says the bridge is busy (code 16)", function()
			rig()
			h:event("bridge", { state = "busy" })
			c4.advance(5000)
			a:received("SET_INPUT", set_input(1001, true, false))
			c4.advance(queue.COALESCE_MS)
			assert.same({ "Not syncing: " .. av.TEXT.BUSY }, actions)
			c4.advance(queue.COALESCE_MS + 1000)
			assert.same({ "INPUT_OUTPUT_CHANGED" }, commands())
			assert.equal("input2", h:value("execution.hdmiSource"))
			assert.equal("passthrough", h:value("execution.mode"))
		end)

		it("never notifies a change the box makes by itself (CEC, the Hue Sync app)", function()
			rig()
			a:received("SET_INPUT", set_input(1001, true, false))
			c4.advance(queue.COALESCE_MS + 1000)
			assert.same({ "INPUT_OUTPUT_CHANGED" }, commands())
			assert.is_true(h:event("cec_active_source", { input = "input1" }))
			box_put({ mode = "powersave" })
			box_put({ hdmiActive = true, hdmiSource = "input3" })
			c4.advance(30000)
			assert.equal(3, p:last_model().input)
			assert.same({ "INPUT_OUTPUT_CHANGED" }, commands())
			assert.same({}, actions)
		end)

		it("stops the last input's sync and starts none on a Do not sync input", function()
			rig()
			props["HDMI 3 Sync Mode"] = "Do not sync"
			assert.equal("video", h:value("execution.mode"))
			a:received("SET_INPUT", set_input(1002, true, false))
			c4.advance(queue.COALESCE_MS + 1000)
			assert.equal("input3", h:value("execution.hdmiSource"))
			assert.equal("passthrough", h:value("execution.mode"))
			assert.same({ "INPUT_OUTPUT_CHANGED" }, commands())
		end)

		it("syncs music on an audio-only route", function()
			rig()
			a:received("SET_INPUT", set_input(3003, false, true))
			c4.advance(queue.COALESCE_MS + 1000)
			assert.equal("music", h:value("execution.mode"))
			assert.equal("input4", h:value("execution.hdmiSource"))
			assert.same({ "INPUT_OUTPUT_CHANGED" }, commands())
		end)

		it("refuses HDMI 2 on a one-input box and sends nothing", function()
			rig("HSB3")
			local before = #puts()
			a:received("SET_INPUT", set_input(1001, true, false))
			c4.advance(10000)
			assert.same({ "Not switched: this box has 1 HDMI input" }, actions)
			assert.equal(before, #puts())
		end)

		it("syncs behind a receiver in the mode of the room's source", function()
			rig("HSB2_behind_receiver")
			sources.modes[101] = "Game"
			a:received("ON", {})
			a:received("SET_INPUT", set_input(1000, true, false))
			c4.advance(queue.COALESCE_MS + 1000)
			assert.equal("game", h:value("execution.mode"))
			assert.same({ "ON", "INPUT_OUTPUT_CHANGED" }, commands())
		end)

		it("Resume Sync Now sends the route's start once after the box left sync; the proxy hears nothing (#586)",
			function()
				rig()
				a:received("SET_INPUT", set_input(1000, true, false))
				c4.advance(queue.COALESCE_MS + 1000)
				notified = {}
				box_put({ syncActive = false })
				c4.advance(5000)
				assert.is_false(p:last_model().syncing)
				assert.same({ "sync", "input1" }, { a:wanted() })
				local before = #puts()
				assert.is_true(a:resume_now())
				c4.advance(queue.COALESCE_MS)
				assert.equal(before + 1, #puts())
				assert.same({ mode = "video", syncActive = true }, puts()[#puts()].json)
				c4.advance(1000)
				assert.is_true(p:last_model().syncing)
				assert.same({}, notified)
				assert.same({}, actions)
			end)

		it("sends nothing to the box on a receiver's second output", function()
			rig("HSB2_second_output")
			local before = #puts()
			a:received("ON", {})
			a:received("SET_INPUT", set_input(1000, true, false))
			a:received("OFF", {})
			c4.advance(10000)
			assert.equal(before, #puts())
			assert.same({}, notified)
		end)
	end)
end)
