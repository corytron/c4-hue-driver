-- syncbox/programming.lua (#568, docs/hdmi-sync-stage4-design.md §3,
-- contracts C1.6 to C1.9, design docs/hdmi-sync-design.md §5.5; #603,
-- docs/syncbox-levels-design.md 2.1, 4.2): the commands as queue writes, the
-- variables set before their events, no event for a value that did not
-- change (a restart, a first read), the conditionals, the UI Buttons, the
-- level claims at a write's landing, and no levels added to a start or a
-- mode change (the periods are gone). The first parts drive the module with
-- a recording queue, a recorder for the levels module's claim, and the fake
-- runtime's C4:AddVariable, SetVariable, FireEventByID and Persist calls; the
-- last part runs it with the real queue, client and poller against the Lua
-- fake box (tests/helpers/fake_syncbox.lua). Parameters are text, as
-- Director sends them. Placeholders only: box 10.0.2.150, id 0A1B2C3D4E5F,
-- token TEST-TOKEN-NOT-REAL.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")
local F = require("fixtures.hue_syncbox")

describe("syncbox/programming.lua (#568)", function()
	local programming, state, c4, p, sq, claims, actions, current, busy

	local NAMES = { "SYNC_ACTIVE", "SYNC_MODE", "INTENSITY", "BRIGHTNESS", "HDMI_INPUT", "HDMI_INPUT_NAME",
		"ENTERTAINMENT_AREA", "POWER", "ONLINE", "SYNC_INTERRUPTED", "SYNC_READY" }

	-- The recording queue: every set kept; target() merges the sets not yet
	-- ended, as the real queue's; finish(i, ok, why, detail, model) ends set
	-- i, `model` the read that showed it (the real queue's self.model).
	local function stub_queue()
		local s = { sets = {} }
		function s:set(fields, tag, cb, opts)
			if self.refuse then
				return false, self.refuse
			end
			self.sets[#self.sets + 1] = { fields = fields, tag = tag, cb = cb, opts = opts }
			return true
		end
		function s:target()
			local out = {}
			for _, e in ipairs(self.sets) do
				if not e.ended then
					for k, v in pairs(e.fields) do out[k] = v end
				end
			end
			return out
		end
		function s:finish(i, ok, why, detail, model)
			local entry = assert(self.sets[i], "no set " .. tostring(i))
			entry.ended = true
			if entry.cb then
				entry.cb(entry.tag, ok, model, why, detail)
			end
		end
		function s:last()
			return self.sets[#self.sets] and self.sets[#self.sets].fields
		end
		return s
	end

	-- The levels module's session write as it waits in the queue (contract
	-- 3.3): two entries, the mode objects and brightness 200, both `once`.
	local function levels_waiting(modes)
		local objects = {}
		for _, mode in ipairs(modes or { "video", "game", "music" }) do
			objects[mode] = { intensity = "intense" }
		end
		sq:set({ brightness = 200 }, { kind = "levels", part = "brightness" }, nil, { once = true })
		sq:set(objects, { kind = "levels", part = "intensity" }, nil, { once = true })
	end

	local function model_of(name, edit)
		local raw = F.copy(F.state[name])
		if edit then edit(raw) end
		return (state.from_api(raw))
	end

	-- The three modes' intensities of a fixture (model.intensities, contract
	-- 9.2, agent B's state.lua), set here so this spec does not lean on it.
	local function with_intensities(model, name)
		local e = F.state[name].execution
		model.intensities = { video = e.video.intensity, game = e.game.intensity, music = e.music.intensity }
		return model
	end

	local function new_p(extra)
		local deps = {
			queue = sq,
			model_now = function() return current end,
			claim = function(field, mode) claims[#claims + 1] = { field = field, mode = mode } end,
			last_action = function(text) actions[#actions + 1] = text end,
			on_busy = function(fields, tag) busy[#busy + 1] = { fields = fields, tag = tag }; return busy.handle end,
			log = log,
		}
		for k, v in pairs(extra or {}) do deps[k] = v end
		return programming.new(deps)
	end

	-- The variable writes and events since `from` (an index into c4.calls),
	-- as "SET NAME=value" and "EVENT id", in order.
	local function trace(from)
		local out = {}
		for i = (from or 0) + 1, #c4.calls do
			local call = c4.calls[i]
			if call.name == "SetVariable" then
				out[#out + 1] = "SET " .. call.args[1] .. "=" .. tostring(call.args[2])
			elseif call.name == "FireEventByID" then
				out[#out + 1] = "EVENT " .. tostring(call.args[1])
			end
		end
		return out
	end

	local function events(from)
		local out = {}
		for _, line in ipairs(trace(from)) do
			local id = line:match("^EVENT (%d+)")
			if id then out[#out + 1] = tonumber(id) end
		end
		return out
	end

	-- A driver that saw `model` before (its store), started again.
	local function restarted(model)
		local first = new_p()
		first:init()
		first:observe(model)
		local stored = c4.persist[programming.PERSIST_KEY]
		c4 = fake.install_c4()
		c4.persist[programming.PERSIST_KEY] = stored
		local again = new_p()
		again:init()
		return again
	end

	before_each(function()
		log.sink = function() end
		log.set_debug(true)
		c4 = fake.install_c4()
		for _, m in ipairs({ "syncbox.programming", "syncbox.state" }) do package.loaded[m] = nil end
		programming, state = require("syncbox.programming"), require("syncbox.state")
		sq, claims = stub_queue(), {}
		actions, busy = {}, {}
		current = model_of("HSB2")
		p = new_p()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("the variables (C1.9)", function()
		it("adds the eleven in C1.9's order, the volatile ones last, read-only and shown, by name from 1001", function()
			p:init()
			assert.same(NAMES, c4.variable_names)
			local types = {}
			for i, name in ipairs(NAMES) do
				local v = c4.variables[name]
				types[#types + 1] = v.type
				assert.equal(1000 + i, v.id)
				assert.is_true(v.read_only)
				assert.is_false(v.hidden)
			end
			assert.same({ "BOOL", "STRING", "STRING", "NUMBER", "INT", "STRING", "STRING", "STRING", "BOOL", "BOOL",
				"BOOL" }, types)
			assert.equal("0", c4.variables.SYNC_INTERRUPTED.value)
			assert.equal("0", c4.variables.SYNC_READY.value)
			assert.equal(1011, c4.variables.SYNC_READY.id, "#602: the eleventh, appended")
			assert.same({}, c4.calls_to("SetVariable"), "nothing set in OnDriverInit")
		end)

		it("starts each at its persisted value; a stored value it cannot hold reads the default", function()
			c4.persist[programming.PERSIST_KEY] = { v = { SYNC_ACTIVE = "1", SYNC_MODE = "game", INTENSITY = "loud",
				BRIGHTNESS = "999", HDMI_INPUT = "2", HDMI_INPUT_NAME = "PlayStation", POWER = "on", ONLINE = "1",
				SYNC_INTERRUPTED = "1", SYNC_READY = "1" },
				area = F.AREA.tv }
			p:init()
			assert.equal("1", c4.variables.SYNC_ACTIVE.value)
			assert.equal("game", c4.variables.SYNC_MODE.value)
			assert.equal("", c4.variables.INTENSITY.value)
			assert.equal("100", c4.variables.BRIGHTNESS.value)
			assert.equal("2", c4.variables.HDMI_INPUT.value)
			assert.equal("PlayStation", c4.variables.HDMI_INPUT_NAME.value)
			assert.equal("on", c4.variables.POWER.value)
			assert.equal("1", p:value("ONLINE"))
			assert.equal("0", c4.variables.SYNC_INTERRUPTED.value, "the volatile one is never read back (#586)")
			assert.equal("0", c4.variables.SYNC_READY.value, "nor the driver's Ready (#602)")
		end)

		it("goes on when the variables exist already (an update in place: AddVariable answers false)", function()
			p:init()
			p = new_p()
			assert.same(NAMES, p:init())
			assert.same(NAMES, c4.variable_names)
		end)

		it("survives a store that is not a table", function()
			c4.persist[programming.PERSIST_KEY] = "garbage"
			assert.same(NAMES, p:init())
			assert.equal("0", p:value("SYNC_ACTIVE"))
		end)
	end)

	-- The Resume Guard's layer (#586, docs/syncbox-resync-design.md 6.2, 7.2, 7.6; K15, K16, K29).
	describe("the Resume Guard's layer (#586)", function()
		local function stopped(edit)
			return model_of("HSB2", function(raw)
				raw.execution.mode, raw.execution.syncActive = "passthrough", false
				if edit then edit(raw) end
			end)
		end

		it("appends events 13 to 15 and names them; no id changed", function()
			local E = programming.EVENTS
			assert.equal(13, E.SYNC_INTERRUPTED)
			assert.equal(14, E.SYNC_RESUMED)
			assert.equal(15, E.SYNC_RESUME_GIVEN_UP)
			assert.equal(1, E.SYNC_STARTED)
			assert.equal(12, E.OFFLINE)
			assert.equal("Sync Interrupted", programming.EVENT_NAMES[13])
			assert.equal("Sync Resumed", programming.EVENT_NAMES[14])
			assert.equal("Sync Resume Given Up", programming.EVENT_NAMES[15])
			assert.equal(17, #programming.EVENT_NAMES)
			assert.same({ name = "SYNC_INTERRUPTED", type = "BOOL", default = "0", volatile = true },
				programming.VARIABLES[10])
		end)

		it("sets the variable before the event: interrupted, resumed, given up, released (K29)", function()
			p = restarted(current)
			local mark = #c4.calls
			assert.is_true(p:interruption("interrupted"))
			assert.same({ "SET SYNC_INTERRUPTED=1", "EVENT 13" }, trace(mark))
			assert.equal("1", c4.variables.SYNC_INTERRUPTED.value)
			mark = #c4.calls
			assert.is_true(p:interruption("resumed"))
			assert.same({ "SET SYNC_INTERRUPTED=0", "EVENT 14" }, trace(mark))
			p:interruption("interrupted")
			mark = #c4.calls
			assert.is_true(p:interruption("given_up"))
			assert.same({ "SET SYNC_INTERRUPTED=0", "EVENT 15" }, trace(mark))
			p:interruption("interrupted")
			mark = #c4.calls
			assert.is_true(p:interruption("released"))
			assert.same({ "SET SYNC_INTERRUPTED=0" }, trace(mark), "released fires no event")
		end)

		it("fires Sync Resume Given Up only while the variable was 1", function()
			p = restarted(current)
			local mark = #c4.calls
			assert.is_true(p:interruption("given_up"))
			assert.same({}, trace(mark), "no interruption, nothing to give up: no event, no write")
			p:interruption("interrupted")
			p:interruption("released")
			mark = #c4.calls
			p:interruption("given_up")
			assert.same({}, trace(mark), "released already")
		end)

		it("rejects a kind that is not the guard's, and fires nothing", function()
			p = restarted(current)
			local mark = #c4.calls
			local ok, why = p:interruption("stopped")
			assert.is_false(ok)
			assert.equal("unknown kind", why)
			assert.is_false((p:interruption(nil)))
			assert.same({}, trace(mark))
		end)

		it("sets a variable that did not change once only, and tells the change callback after the event", function()
			local seen = {}
			p = new_p({ changed = function(names) seen[#seen + 1] = { names = names, fired = #c4.events_fired } end })
			p:init()
			p:observe(current)
			seen = {}
			p:interruption("interrupted")
			assert.same({ { names = { "SYNC_INTERRUPTED" }, fired = 1 } }, seen)
			local mark = #c4.calls
			p:interruption("interrupted")
			assert.same({ "EVENT 13" }, trace(mark), "the guard decides how often it reports; the variable is not set twice")
			assert.equal(1, #seen, "no change, no second callback")
		end)

		it("never persists the variable and nothing reads it back (it is volatile)", function()
			p = restarted(current)
			p:interruption("interrupted")
			p:observe(stopped())
			local stored = c4.persist[programming.PERSIST_KEY]
			assert.is_table(stored)
			assert.is_nil(stored.v.SYNC_INTERRUPTED)
			local again
			c4 = fake.install_c4()
			c4.persist[programming.PERSIST_KEY] = stored
			again = new_p()
			again:init()
			assert.equal("0", again:value("SYNC_INTERRUPTED"))
			assert.equal("0", c4.variables.SYNC_INTERRUPTED.value)
		end)

		it("sets and fires nothing at start: init, then the baseline read (K29)", function()
			p:init()
			assert.same({}, trace())
			p:observe(current)
			assert.same({}, c4.events_fired)
			assert.equal("0", c4.variables.SYNC_INTERRUPTED.value)
			for _, args in ipairs(c4.calls_to("SetVariable")) do
				assert.not_equal("SYNC_INTERRUPTED", args[1])
			end
		end)

		it("still fires Sync Stopped when the view goes honest at the end of a hold that ran out (K15, design 7.6)",
			function()
				p = restarted(current)
				p:interruption("interrupted")
				local mark = #c4.calls
				p:observe(stopped(), nil, "guard")
				assert.same({ "SET SYNC_ACTIVE=0", "SET SYNC_MODE=off", "EVENT 2", "EVENT 3" }, trace(mark))
				assert.equal("0", c4.variables.SYNC_ACTIVE.value)
				-- the guard resumes: the box syncs again, the confirm clears the variable
				mark = #c4.calls
				p:observe(current, nil, "read")
				p:interruption("resumed")
				assert.same({ "SET SYNC_ACTIVE=1", "SET SYNC_MODE=video", "EVENT 1", "EVENT 3", "SET SYNC_INTERRUPTED=0",
					"EVENT 14" }, trace(mark))
			end)

		it("claims nothing and holds nothing through a resync, a stop, a new source or the guard letting go (#603)",
			function()
				p = restarted(current)
				p:interruption("interrupted")
				p:observe(stopped(), nil, "guard")
				p:interruption("released")
				p:observe(current, nil, "read")
				p:interruption("interrupted")
				p:observe(stopped(function(raw) raw.execution.hdmiSource = "input2" end), nil, "read")
				p:interruption("given_up")
				p:observe(stopped(), nil, "read")
				assert.same({}, claims, "only Control4's level commands claim, at their landing (contract 4.2)")
				assert.same({}, sq.sets, "a read or the guard's layer writes nothing")
				assert.is_nil(p.manual, "the periods' manual hold is gone (contract 2.1)")
			end)

		describe("Toggle Sync reads the view (K16, design 7.1)", function()
			local raw_model, view

			before_each(function()
				raw_model = stopped()
				view = model_of("HSB2")
				p = new_p({ model_now = function() return view end })
				p:init()
			end)

			it("stops while the view says syncing and the box does not, and sends no start after", function()
				p:command("Toggle Sync", {})
				assert.same({ syncActive = false }, sq:last())
				assert.equal(1, #sq.sets)
				sq:finish(1, true)
				p:button("Hue Sync")
				assert.same({ syncActive = false }, sq:last(), "the press during the hold stops it too")
				for _, e in ipairs(sq.sets) do
					assert.not_equal(true, e.fields.syncActive, "no syncActive=true follows a stop")
				end
				assert.is_false(raw_model.syncing, "the box itself was not syncing")
			end)

			it("starts once the view is honest again (the guard is SUSPENDED: the raw model)", function()
				view = raw_model
				p:command("Toggle Sync", {})
				assert.is_true(sq:last().syncActive)
			end)

			it("gives the Hue Sync icon the view's state", function()
				p:observe(view, nil, "guard")
				assert.equal("on", p:icon_state("Hue Sync"))
				p:observe(raw_model, nil, "guard")
				assert.equal("off", p:icon_state("Hue Sync"))
			end)
		end)
	end)

	describe("events from the reads (C1.7)", function()
		it("takes the first read after an install as a baseline: every variable set, no event", function()
			p:init()
			p:observe(current, nil, "read")
			assert.same({}, c4.events_fired)
			assert.equal("1", c4.variables.SYNC_ACTIVE.value)
			assert.equal("video", c4.variables.SYNC_MODE.value)
			assert.equal("high", c4.variables.INTENSITY.value)
			assert.equal("100", c4.variables.BRIGHTNESS.value)
			assert.equal("1", c4.variables.HDMI_INPUT.value)
			assert.equal("Apple TV", c4.variables.HDMI_INPUT_NAME.value)
			assert.equal("Living Room TV", c4.variables.ENTERTAINMENT_AREA.value)
			assert.equal("on", c4.variables.POWER.value)
			assert.equal("1", c4.variables.ONLINE.value)
			assert.is_table(c4.persist[programming.PERSIST_KEY], "the baseline is stored")
			assert.same({}, claims)
		end)

		it("fires nothing after a restart during a film: the same read sets and fires nothing", function()
			p = restarted(current)
			assert.equal("1", c4.variables.SYNC_ACTIVE.value)
			p:observe(current)
			assert.same({}, trace())
		end)

		it("sets the variables before the events of a sync start, and fires Sync Started and Sync Mode Changed",
			function()
				p = restarted(model_of("HSB1"))
				local mark = #c4.calls
				p:observe(model_of("HSB1", function(raw)
					raw.execution.mode, raw.execution.syncActive = "video", true
				end))
				assert.same({ "SET SYNC_ACTIVE=1", "SET SYNC_MODE=video", "SET INTENSITY=moderate",
					"EVENT 1", "EVENT 3", "EVENT 4" }, trace(mark))
			end)

		it("fires Sync Stopped and Sync Mode Changed when sync stops", function()
			p = restarted(current)
			local mark = #c4.calls
			p:observe(model_of("HSB2", function(raw)
				raw.execution.mode, raw.execution.syncActive = "passthrough", false
			end))
			assert.same({ "SET SYNC_ACTIVE=0", "SET SYNC_MODE=off", "EVENT 2", "EVENT 3" }, trace(mark))
		end)

		it("fires Sync Stopped before Power Save, and Powered On before Sync Started", function()
			p = restarted(current)
			local mark = #c4.calls
			local asleep = model_of("HSB2", function(raw)
				raw.execution.mode, raw.execution.syncActive, raw.execution.hdmiActive = "powersave", false, false
			end)
			p:observe(asleep)
			assert.same({ 2, 3, 10 }, events(mark))
			assert.equal("powersave", c4.variables.POWER.value)
			mark = #c4.calls
			p:observe(current)
			assert.same({ 9, 1, 3 }, events(mark))
		end)

		it("fires Intensity Changed and Brightness Changed", function()
			p = restarted(current)
			local mark = #c4.calls
			p:observe(model_of("HSB2", function(raw)
				raw.execution.video.intensity, raw.execution.brightness = "intense", 140
			end))
			assert.same({ "SET INTENSITY=intense", "SET BRIGHTNESS=140", "EVENT 4", "EVENT 5" }, trace(mark))
		end)

		it("fires HDMI Input Changed from any cause, with the input's name set first", function()
			p = restarted(current)
			local mark = #c4.calls
			p:observe(model_of("HSB2", function(raw) raw.execution.hdmiSource = "input2" end), nil, "read")
			assert.same({ "SET HDMI_INPUT=2", "SET HDMI_INPUT_NAME=PlayStation", "EVENT 6" }, trace(mark))
		end)

		it("fires Intensity Changed and Brightness Changed once for the levels' own write (contract 4.3)", function()
			p = restarted(current) -- HSB2: video at high, brightness 100
			local mark = #c4.calls
			p:observe(model_of("HSB2", function(raw)
				raw.execution.video.intensity, raw.execution.game.intensity = "intense", "intense"
				raw.execution.music.intensity, raw.execution.brightness = "intense", 200
			end), nil, "read")
			assert.same({ "SET INTENSITY=intense", "SET BRIGHTNESS=200", "EVENT 4", "EVENT 5" }, trace(mark),
				"never suppressed for the driver's own write")
			mark = #c4.calls
			p:observe(model_of("HSB2", function(raw)
				raw.execution.video.intensity, raw.execution.brightness = "intense", 200
				raw.execution.mode, raw.execution.lastSyncMode = "game", "game"
			end), nil, "read")
			assert.same({ "SET SYNC_MODE=game", "EVENT 3" }, trace(mark), "game already at intense: no event 4")
		end)

		it("sets HDMI_INPUT_NAME without an event when only the input's name changes", function()
			p = restarted(current)
			local mark = #c4.calls
			p:observe(model_of("HSB2", function(raw) raw.hdmi.input1.name = "Apple TV 4K" end))
			assert.same({ "SET HDMI_INPUT_NAME=Apple TV 4K" }, trace(mark))
		end)

		it("fires Entertainment Area Changed for another area, not for a rename of the same one", function()
			p = restarted(current)
			local mark = #c4.calls
			p:observe(model_of("HSB2", function(raw) raw.hue.groups[F.AREA.tv].name = "Lounge TV" end))
			assert.same({ "SET ENTERTAINMENT_AREA=Lounge TV" }, trace(mark))
			mark = #c4.calls
			p:observe(model_of("HSB2", function(raw) raw.execution.hueTarget = F.AREA.office end))
			assert.same({ "SET ENTERTAINMENT_AREA=Office", "EVENT 7" }, trace(mark))
		end)

		it("fires Sync Taken Over only for the take-over's read, and only when the box syncs", function()
			p = restarted(model_of("HSB1"))
			local mark = #c4.calls
			local syncing = model_of("HSB1", function(raw) raw.execution.mode, raw.execution.syncActive = "video", true end)
			p:observe(syncing, nil, "takeover")
			assert.same({ 1, 3, 4, 8 }, events(mark))
			mark = #c4.calls
			p:observe(syncing, nil, "read")
			assert.same({}, events(mark))
			p:observe(model_of("HSB1"), nil, "takeover")
			assert.same({ 2, 3, 4 }, events(mark), "no take-over while the box does not sync")
			mark = #c4.calls
			p:observe(syncing, nil, "takeover")
			assert.same({ 1, 3, 4, 8 }, events(mark), "the take-over after the sync started in an earlier read")
		end)

		it("fires Sync Taken Over once when the take-over's observe comes after the read's (either order)", function()
			p = restarted(model_of("HSB1"))
			local syncing = model_of("HSB1", function(raw) raw.execution.mode, raw.execution.syncActive = "video", true end)
			local mark = #c4.calls
			p:observe(syncing, nil, "read")
			p:observe(syncing, nil, "takeover")
			assert.same({ 1, 3, 4, 8 }, events(mark))
		end)

		it("fires Offline and Online, and keeps an outage across a restart", function()
			p = restarted(current)
			local mark = #c4.calls
			p:online(false)
			assert.same({ "SET ONLINE=0", "EVENT 12" }, trace(mark))
			local stored = c4.persist[programming.PERSIST_KEY]
			c4 = fake.install_c4()
			c4.persist[programming.PERSIST_KEY] = stored
			p = new_p()
			p:init()
			assert.equal("0", c4.variables.ONLINE.value)
			p:online(false)
			assert.same({}, trace(), "no second Offline after the restart")
			p:observe(current)
			assert.same({ "SET ONLINE=1", "EVENT 11" }, trace())
		end)

		it("takes the first Offline after an install as a baseline too", function()
			p:init()
			p:online(false)
			assert.same({}, c4.events_fired)
			p:observe(current)
			assert.same({ 11 }, c4.events_fired)
		end)

		it("keeps a variable when the read lacks its field or names a value none of ours does", function()
			p = restarted(current)
			local mark = #c4.calls
			p:observe(model_of("HSB2", function(raw)
				raw.execution.mode = "ambient"
				raw.execution.brightness = nil
				raw.execution.video.intensity = "dazzling"
			end))
			assert.same({}, trace(mark))
		end)

		it("hands the changed names and the values to the change callback, after the events", function()
			local seen = {}
			p = new_p({ changed = function(names, values)
				seen[#seen + 1] = { names = names, sync = values.SYNC_ACTIVE, fired = #c4.events_fired }
			end })
			p:init()
			p:observe(current)
			seen = {}
			p:observe(model_of("HSB2", function(raw) raw.execution.mode, raw.execution.syncActive = "passthrough", false end))
			assert.same({ { names = { "SYNC_ACTIVE", "SYNC_MODE" }, sync = "0", fired = 2 } }, seen)
			p:observe(model_of("HSB2", function(raw) raw.execution.mode, raw.execution.syncActive = "passthrough", false end))
			assert.equal(1, #seen, "nothing changed, no callback")
		end)

		it("ignores a read that is not a model", function()
			p:init()
			assert.is_false(p:observe(nil))
			assert.same({}, trace())
		end)
	end)

	describe("commands (C1.6)", function()
		before_each(function()
			current = model_of("HSB1") -- passthrough on HDMI 2, brightness 120, last sync mode music
			p:init()
		end)

		it("Start Sync sends syncActive only: no level is added to a start (#603, contract 4.2)", function()
			assert.is_true(p:command("Start Sync", {}))
			assert.same({ syncActive = true }, sq:last())
			assert.same({ kind = "programming", command = "Start Sync", write = "start" }, sq.sets[1].tag)
			assert.is_nil(sq.sets[1].opts, "a Control4 write, not a once entry")
			current = model_of("HSB2")
			p:command("Start Sync", {})
			assert.same({ syncActive = true }, sq:last(), "while syncing too")
			current = model_of("HSB3")
			p:command("Start Sync", {})
			assert.same({ syncActive = true }, sq:last(), "from power save too (syncActive wakes the box, SB32)")
		end)

		it("Start Sync ignores what an old driver still passes as the periods (contract 2.1)", function()
			local asked = {}
			local old = setmetatable({}, { __index = function(_, k)
				return function() asked[#asked + 1] = k; return { intensity = "subtle", brightness = 70 } end
			end })
			p = new_p({ periods = old, period = function() asked[#asked + 1] = "period"; return { intensity = "subtle" } end })
			p:command("Start Sync", {})
			p:command("Set Intensity", { Intensity = "High" })
			p:command("Stop Sync", {})
			sq:finish(2, true, nil, nil, model_of("HSB2"))
			p:observe(model_of("HSB2", function(raw) raw.execution.mode, raw.execution.syncActive = "passthrough", false end))
			assert.same({}, asked, "nothing asks a period, holds or releases")
			assert.same({ { syncActive = true }, { intensity = "high" }, { syncActive = false } },
				{ sq.sets[1].fields, sq.sets[2].fields, sq.sets[3].fields })
		end)

		it("Stop Sync sends syncActive false and claims nothing; Power Save changes nothing (#602)", function()
			p:command("Stop Sync", {})
			assert.same({ syncActive = false }, sq:last())
			sq:finish(1, true, nil, nil, model_of("HSB1"))
			p:command("Power Save", {})
			assert.equal(1, #sq.sets, "refused: nothing sent")
			assert.same({}, claims)
		end)

		it("Toggle Sync starts from passthrough, stops while syncing, and counts a start not yet read", function()
			p:command("Toggle Sync", {})
			assert.is_true(sq:last().syncActive)
			p:command("Toggle Sync", {})
			assert.same({ syncActive = false }, sq:last(), "the start is pending: the toggle stops it")
			current = model_of("HSB2")
			sq.sets = {}
			p:command("Toggle Sync", {})
			assert.same({ syncActive = false }, sq:last())
		end)

		it("Toggle Sync from power save starts (syncActive wakes the box, SB32)", function()
			current = model_of("HSB3")
			p:command("Toggle Sync")
			assert.is_true(sq:last().syncActive)
		end)

		it("Set Sync Mode sends the mode only, whether it starts the sync or changes its mode (contract 4.2)", function()
			p:command("Set Sync Mode", { Mode = "Game" })
			assert.same({ mode = "game" }, sq:last())
			current = model_of("HSB2") -- syncing video at high
			p:command("Set Sync Mode", { Mode = "music" })
			assert.same({ mode = "music" }, sq:last(), "no intensity carried to the new mode: each mode keeps its own")
			sq:finish(1, true, nil, nil, model_of("HSB1"))
			sq:finish(2, true, nil, nil, current)
			assert.same({}, claims, "a mode change claims nothing")
		end)

		it("Set Sync Mode refuses a mode it does not know, in Last Action", function()
			assert.is_false(p:command("Set Sync Mode", { Mode = "Ambient" }))
			assert.same({}, sq.sets)
			assert.same({ "Set Sync Mode not done: Mode must be Video, Music or Game, not Ambient" }, actions)
		end)

		it("Set Intensity: the intensity on its own, any of the four levels", function()
			p:command("Set Intensity", { Intensity = "Intense" })
			assert.same({ intensity = "intense" }, sq:last())
			for _, level in ipairs({ "Subtle", "moderate", "HIGH" }) do
				assert.is_true(p:command("Set Intensity", { Intensity = level }))
			end
			assert.equal("high", sq:last().intensity)
			assert.is_false(p:command("Set Intensity", { Intensity = "Max" }))
			assert.equal(4, #sq.sets)
			assert.same({}, claims, "nothing claimed before a write lands")
		end)

		it("Next Intensity steps down Intense, High, Moderate, Subtle, Intense from the last value asked for (LD5)",
			function()
				current = model_of("HSB2") -- video at high
				local seen = {}
				for _ = 1, 5 do
					p:command("Next Intensity")
					seen[#seen + 1] = sq:last().intensity
				end
				assert.same({ "moderate", "subtle", "intense", "high", "moderate" }, seen)
			end)

		it("Next Intensity steps down from each value, and gives Intense from none or one not known (LD5)", function()
			local cases = { intense = "high", high = "moderate", moderate = "subtle", subtle = "intense" }
			for from, to in pairs(cases) do
				sq.sets = {}
				current = model_of("HSB2", function(raw) raw.execution.video.intensity = from end)
				p:command("Next Intensity")
				assert.equal(to, sq:last().intensity, from)
			end
			sq.sets = {}
			current = nil
			p:command("Next Intensity")
			assert.equal("intense", sq:last().intensity, "no read yet")
			sq.sets = {}
			current = model_of("HSB2", function(raw) raw.execution.video.intensity = "dazzling" end)
			p:command("Next Intensity")
			assert.equal("intense", sq:last().intensity, "a text not known")
			sq.sets = {}
			current = model_of("HSB2", function(raw) raw.execution.video = nil end)
			p:command("Next Intensity")
			assert.equal("intense", sq:last().intensity, "the read has no object for the mode")
		end)

		it("Set Brightness takes 0 to 200 and refuses the rest", function()
			p:command("Set Brightness", { Brightness = "0" })
			assert.same({ brightness = 0 }, sq:last())
			p:command("Set Brightness", { Brightness = "200" })
			assert.same({ brightness = 200 }, sq:last())
			for _, bad in ipairs({ "201", "-1", "12.5", "bright", "" }) do
				assert.is_false(p:command("Set Brightness", { Brightness = bad }))
			end
			assert.equal(2, #sq.sets)
			assert.equal("Set Brightness not done: Brightness must be 0 to 200 %, not 201", actions[1])
		end)

		it("Adjust Brightness steps from the pending value and clamps to 0 to 200", function()
			p:command("Adjust Brightness", { Step = "10" })
			assert.same({ brightness = 130 }, sq:last())
			p:command("Adjust Brightness", { Step = "10" })
			assert.same({ brightness = 140 }, sq:last(), "from the write not yet read, not the read's 120")
			p:command("Adjust Brightness", { Step = "200" })
			assert.same({ brightness = 200 }, sq:last())
			sq.sets = {}
			p:command("Adjust Brightness", { Step = "-200" })
			assert.same({ brightness = 0 }, sq:last())
			assert.is_false(p:command("Adjust Brightness", { Step = "250" }))
			assert.is_false(p:command("Adjust Brightness", { Step = "x" }))
		end)

		it("Adjust Brightness starts from 100 when no read gave a brightness", function()
			current = nil
			p:command("Adjust Brightness", { Step = "-10" })
			assert.same({ brightness = 90 }, sq:last())
		end)

		it("Set Entertainment Area by the area's name (any case) or id", function()
			p:command("Set Entertainment Area", { Area = "Office" })
			assert.same({ hueTarget = F.AREA.office }, sq:last())
			p:command("Set Entertainment Area", { Area = "living room tv" })
			assert.same({ hueTarget = F.AREA.tv }, sq:last())
			p:command("Set Entertainment Area", { Area = F.AREA.office })
			assert.same({ hueTarget = F.AREA.office }, sq:last())
		end)

		it("Set Entertainment Area refuses an area the box does not list, and two of one name", function()
			assert.is_false(p:command("Set Entertainment Area", { Area = "Kitchen" }))
			assert.equal("Set Entertainment Area not done: the box has no entertainment area named Kitchen", actions[1])
			current = model_of("HSB1", function(raw) raw.hue.groups[F.AREA.office].name = "Living Room TV" end)
			assert.is_false(p:command("Set Entertainment Area", { Area = "Living Room TV" }))
			assert.equal("Set Entertainment Area not done: 2 entertainment areas are named Living Room TV; "
				.. "rename one in the Hue app", actions[2])
			current = model_of("HSB3_standalone")
			assert.is_false(p:command("Set Entertainment Area", { Area = "Office" }))
			assert.equal("Set Entertainment Area not done: the box lists no entertainment areas yet", actions[3])
			assert.same({}, sq.sets)
		end)

		it("Set Entertainment Area takes the areas module's values (area:<id>, re-points followed)", function()
			-- syncbox/areas.lua's resolve as its header documents it.
			local NEW = "6a7b8c9d-0000-4000-8000-0000000ea009"
			local areas = { resolve = function(_, v)
				if v == "area:" .. F.AREA.tv then return NEW, "Living Room TV" end
				return nil, "Not set: the entertainment area Den was deleted in Hue"
			end }
			p = new_p({ areas = function() return areas end })
			p:command("Set Entertainment Area", { Area = "area:" .. F.AREA.tv })
			assert.same({ hueTarget = NEW }, sq:last())
			p:command("Set Entertainment Area", { Area = "Office" })
			assert.same({ hueTarget = F.AREA.office }, sq:last(), "a name the box lists needs no module")
			p:command("Set Entertainment Area", { Area = "area:" .. F.AREA.office })
			p:command("Set Entertainment Area", { Area = "Den" })
			assert.same({ "Not set: the entertainment area Den was deleted in Hue",
				"Set Entertainment Area not done: the box has no entertainment area named Den" }, actions)
			assert.equal(2, #sq.sets)
		end)

		it("Apply Sync Settings resolves its Area the same way, in its one write", function()
			local areas = { resolve = function(_, v)
				if v == "area:" .. F.AREA.office then return F.AREA.office, "Office" end
				return nil, "Not set: no entertainment area was chosen in this programming line"
			end }
			p = new_p({ areas = areas })
			p:command("Apply Sync Settings", { Area = "area:" .. F.AREA.office, Start = "Stop" })
			assert.same({ hueTarget = F.AREA.office, syncActive = false }, sq:last())
		end)

		it("Apply Sync Settings: every field in one write, the area and the mode with its intensity", function()
			assert.is_true(p:command("Apply Sync Settings", { Mode = "Video", Intensity = "High", Brightness = "150",
				Area = "Office", Start = "Start" }))
			assert.equal(1, #sq.sets)
			assert.same({ mode = "video", intensity = "high", brightness = 150, hueTarget = F.AREA.office }, sq:last())
			assert.same({}, claims, "claimed at the landing, not at the press")
		end)

		it("Apply Sync Settings leaves each field given as Leave (or empty, or a negative brightness)", function()
			p:command("Apply Sync Settings", { Mode = "Leave", Intensity = "Leave", Brightness = "-1", Area = "Leave",
				Start = "Start" })
			assert.same({ syncActive = true }, sq:last(), "exactly its parameters: a start adds no level (contract 4.2)")
			p:command("Apply Sync Settings", { Mode = "Music" })
			assert.same({ mode = "music" }, sq:last(), "a mode alone adds no level either")
			p:command("Apply Sync Settings", { Intensity = "Subtle", Start = "Leave" })
			assert.same({ intensity = "subtle" }, sq:last())
			p:command("Apply Sync Settings", { Brightness = "60 %" })
			assert.same({ brightness = 60 }, sq:last())
		end)

		it("Apply Sync Settings with Stop leaves the mode and says so", function()
			current = model_of("HSB2")
			p:command("Apply Sync Settings", { Mode = "Game", Intensity = "Subtle", Start = "Stop" })
			assert.same({ syncActive = false, intensity = "subtle" }, sq:last())
			sq:finish(1, true)
			assert.same({ "Sync settings applied: sync stopped, subtle, the mode is left (Stop leaves the box not "
				.. "syncing)" }, actions)
		end)

		it("Apply Sync Settings with nothing to apply, or a value it does not take, sends nothing", function()
			assert.is_false(p:command("Apply Sync Settings", { Mode = "Leave", Start = "Leave" }))
			assert.is_false(p:command("Apply Sync Settings", { Start = "Maybe" }))
			assert.is_false(p:command("Apply Sync Settings", { Brightness = "300" }))
			assert.is_false(p:command("Apply Sync Settings", { Area = "Kitchen" }))
			assert.same({}, sq.sets)
			assert.same({ programming.TEXT.NOTHING,
				"Apply Sync Settings not done: Start must be Leave, Start or Stop, not Maybe",
				"Apply Sync Settings not done: Brightness must be Leave or 0 to 200 %, not 300",
				"Apply Sync Settings not done: the box has no entertainment area named Kitchen" }, actions)
		end)

		it("Wake wakes the box from power save", function()
			p:command("Wake")
			assert.same({ hdmiActive = true }, sq:last())
		end)

		it("Select HDMI Input switches only the input, and Last Action warns that the room does not follow",
			function()
				p:command("Select HDMI Input", { Input = "HDMI 1" })
				assert.same({ hdmiSource = "input1" }, sq:last())
				sq:finish(1, true)
				assert.same({ "HDMI 1 (Blu-ray) selected: the Control4 room does not follow it" }, actions)
			end)

		it("Select HDMI Input refuses an input the box lacks (HSB3) or does not name", function()
			current = model_of("HSB3")
			assert.is_false(p:command("Select HDMI Input", { Input = "HDMI 2" }))
			assert.is_false(p:command("Select HDMI Input", { Input = "HDMI 9" }))
			assert.same({}, sq.sets)
			assert.equal("Not switched: this box has 1 HDMI input", actions[1])
			assert.is_true(p:command("Select HDMI Input", { Input = "HDMI 1" }))
		end)

		it("takes the names with underscores and in any case, and refuses a command it does not know", function()
			assert.is_true(p:command("Set_Sync_Mode", { Mode = "music" }))
			assert.is_true(p:command("WAKE"))
			assert.same({ false, "refused" }, { p:command("POWER SAVE") }, "known, and refused (#602)")
			assert.same({ false, "unknown command" }, { p:command("Make Coffee", {}) })
		end)

		it("says the driver is still starting when the queue is not built yet", function()
			p = new_p({ queue = function() return nil end })
			assert.is_false(p:command("Wake"))
			assert.same({ "Not turned on: the driver is still starting" }, actions)
		end)

		it("says what the queue refused", function()
			sq.refuse = "the queue does not take hueTarget=x"
			assert.is_false(p:command("Stop Sync"))
			assert.is_false(p:command("Set Brightness", { Brightness = "50" }))
			assert.same({ "Not stopped: the queue does not take hueTarget=x",
				"Brightness not changed: the queue does not take hueTarget=x" }, actions)
			assert.same({}, claims, "a write the queue refused claims nothing")
		end)

		describe("outcomes in Last Action", function()
			it("says what landed once a read shows it", function()
				p:command("Set Brightness", { Brightness = "110" })
				p:command("Set Sync Mode", { Mode = "Video" })
				p:command("Set Entertainment Area", { Area = "Office" })
				assert.same({}, actions, "nothing before the read")
				sq:finish(1, true)
				sq:finish(2, true)
				sq:finish(3, true)
				assert.same({ "Brightness 110 %", "Syncing video", "Entertainment area Office" }, actions)
			end)

			it("is quiet for a write a later one replaced, or one cancelled", function()
				p:command("Adjust Brightness", { Step = "10" })
				p:command("Adjust Brightness", { Step = "10" })
				sq:finish(1, false, "superseded")
				sq:finish(2, false, "cancelled")
				assert.same({}, actions)
			end)

			it("words each failure", function()
				p:command("Wake")
				p:command("Set Sync Mode", { Mode = "Game" })
				p:command("Stop Sync")
				p:command("Set Intensity", { Intensity = "High" })
				sq:finish(1, false, "not landed")
				sq:finish(2, false, "refused", "code 15")
				sq:finish(3, false, "not sent", "not paired")
				sq:finish(4, false, "not sent", "the client is busy")
				assert.same({ "Not turned on: the box did not wake from power save",
					"Sync mode not changed: the box refused it (code 15)",
					"Not stopped: the box is not paired; run Pair Sync Box",
					"Intensity not changed: the client is busy" }, actions)
			end)

			it("hands a busy sync start to the take-over, else says the box is busy", function()
				busy.handle = true
				p:command("Start Sync")
				sq:finish(1, false, "busy")
				assert.same({}, actions)
				assert.equal(1, #busy)
				assert.is_true(busy[1].fields.syncActive)
				assert.same("programming", busy[1].tag.kind)
				busy.handle = false
				p:command("Set Sync Mode", { Mode = "Game" })
				sq:finish(2, false, "busy")
				assert.same({ "Sync mode not changed: " .. programming.TEXT.BUSY }, actions)
			end)
		end)
	end)

	-- #602 (docs/syncbox-awake-design.md 3.4, 4.6, 5.4, 5.5, 8.2): the box
	-- rests awake; Ready, Get Ready, and the start-type intents.
	describe("the box rests awake (#602)", function()
		local started, selected, ready_calls

		before_each(function()
			current = model_of("HSB1") -- passthrough on HDMI 2
			started, selected, ready_calls = {}, {}, {}
			p = new_p({
				started = function(origin) started[#started + 1] = origin end,
				selected = function(n) selected[#selected + 1] = n end,
				name = function() return "Living Room Sync Box" end,
				get_ready = function(done)
					ready_calls[#ready_calls + 1] = done
					return true, "Getting the sync box ready on HDMI 1"
				end,
			})
			p:init()
		end)

		it("appends Get Ready, events 16 and 17 and the eleventh variable; no id moves", function()
			local E = programming.EVENTS
			assert.equal(16, E.SYNC_READY)
			assert.equal(17, E.SYNC_NOT_READY)
			assert.equal("Sync Ready", programming.EVENT_NAMES[16])
			assert.equal("Sync Not Ready", programming.EVENT_NAMES[17])
			assert.equal(15, E.SYNC_RESUME_GIVEN_UP)
			assert.same({ name = "SYNC_READY", type = "BOOL", default = "0", volatile = true },
				programming.VARIABLES[11])
			assert.equal(11, #programming.VARIABLES)
			assert.equal("Get Ready", programming.COMMANDS[14])
			assert.equal("Fix Sync Picture", programming.COMMANDS[#programming.COMMANDS], "appended (design 7.7)")
			assert.equal(15, #programming.COMMANDS)
			assert.equal("Power Save", programming.COMMANDS[11], "kept in its place")
			assert.equal("Wake", programming.COMMANDS[12])
		end)

		it("Power Save sends nothing and says so, and warns once a run (design 3.4, AC5)", function()
			local warned = {}
			log.sink = function(line) if line:find("refused", 1, true) then warned[#warned + 1] = line end end
			assert.same({ false, "refused" }, { p:command("Power Save") })
			assert.same({}, sq.sets)
			assert.same({ "Not done: Living Room Sync Box stays awake; the driver no longer lets it rest in power save "
				.. "(#602)" }, actions)
			p:command("Power Save")
			assert.equal(2, #actions)
			local warn_lines = 0
			for _, line in ipairs(warned) do
				if line:find("[WARN]", 1, true) then warn_lines = warn_lines + 1 end
			end
			assert.equal(1, warn_lines, "logged once a run at warning level")
			assert.same({}, started, "no start-type intent")
			assert.same({}, claims)
			p = new_p()
			p:command("Power Save")
			assert.equal("Not done: the sync box stays awake; the driver no longer lets it rest in power save (#602)",
				actions[3])
		end)

		it("tells keep-awake of every start-type intent it queues, and of nothing else (design 4.6)", function()
			p:command("Start Sync")
			p:command("Toggle Sync")             -- the start pending: a stop
			p:command("Stop Sync")
			sq.sets = {}
			p:command("Toggle Sync")             -- a start
			p:command("Set Sync Mode", { Mode = "Game" })
			p:command("Set Intensity", { Intensity = "High" })
			p:command("Apply Sync Settings", { Brightness = "50" })
			p:command("Apply Sync Settings", { Start = "Start" })
			p:command("Wake")
			p:command("Select HDMI Input", { Input = "HDMI 1" })
			p:button("Hue Sync")                 -- the start pending: a stop
			assert.same({ "start_sync", "toggle_sync", "set_sync_mode", "apply_sync_settings", "wake" }, started)
			sq.refuse = "the queue does not take it"
			p:command("Start Sync")
			assert.equal(5, #started, "a write the queue refused is no intent")
		end)

		it("Select HDMI Input tells the driver the input Control4 chose (design 8.2, AC73)", function()
			p:command("Select HDMI Input", { Input = "HDMI 3" })
			assert.same({ 3 }, selected)
			p:command("Select HDMI Input", { Input = "HDMI 9" })
			assert.same({ 3 }, selected, "a refused input is no selection")
		end)

		it("Get Ready asks the driver, says its answer, starts no sync and is a start-type intent (design 5.4)",
			function()
				assert.is_true(p:command("Get Ready"))
				assert.equal(1, #ready_calls)
				assert.same({}, sq.sets, "the driver's own writes: none from here")
				assert.same({ "Getting the sync box ready on HDMI 1" }, actions)
				assert.same({ "get_ready" }, started)
				ready_calls[1](false, "Not ready: the box did not wake")
				ready_calls[1](true, "twice")
				assert.same({ "Getting the sync box ready on HDMI 1", "Not ready: the box did not wake" }, actions,
					"its later answer once")
			end)

		it("Get Ready: the driver's refusal, an error, no driver yet", function()
			p = new_p({ started = function(o) started[#started + 1] = o end,
				get_ready = function() return false, "Not ready: the box is not paired" end })
			assert.same({ false, "not done" }, { p:command("Get Ready") })
			assert.same({ "Not ready: the box is not paired" }, actions)
			assert.same({}, started)
			p = new_p({ get_ready = function() error("boom") end })
			assert.is_false(p:command("Get Ready"))
			assert.equal("Not made ready: an error; see the Lua output", actions[2])
			p = new_p()
			assert.is_false(p:command("Get_Ready"))
			assert.equal("Not made ready: the driver is still starting", actions[3])
			p = new_p({ get_ready = function() return true end })
			p:command("Get Ready")
			assert.equal("Getting the sync box ready", actions[4])
		end)

		-- #602 (design 7.7, AD13 of 2026-12-05): Fix Sync Picture, the command and the Composer action of
		-- the same name (one dispatch key): the driver's run of the seat module's sequence.
		describe("Fix Sync Picture (design 7.7)", function()
			local runs

			local function with_fix(fix)
				runs = {}
				p = new_p({
					started = function(origin) started[#started + 1] = origin end,
					fix_picture = function(done)
						runs[#runs + 1] = done
						return fix(done)
					end,
				})
			end

			it("asks the driver, says the run's first line at once and its end later, sends nothing itself and is a "
				.. "start-type intent", function()
				with_fix(function()
					return true, "Fix Sync Picture on HDMI 1: re-seating the input, then a short power save and wake "
						.. "if there is still no picture"
				end)
				assert.is_true(p:command("Fix Sync Picture"))
				assert.equal(1, #runs)
				assert.same({}, sq.sets, "the seat module's writes: none from here")
				assert.same({ "Fix Sync Picture on HDMI 1: re-seating the input, then a short power save and wake if "
					.. "there is still no picture" }, actions)
				assert.same({ "fix_sync_picture" }, started)
				runs[1](true, "Fix Sync Picture on HDMI 1: re-seated the input (via HDMI 3); picture back after 7 s")
				runs[1](false, "twice")
				assert.equal(2, #actions, "its end once")
				assert.equal("Fix Sync Picture on HDMI 1: re-seated the input (via HDMI 3); picture back after 7 s",
					actions[2])
				assert.same({ true }, { p:command("FIX_SYNC_PICTURE") }, "by any spelling of its name")
			end)

			it("says the driver's refusal with its reason, and is no start-type intent then", function()
				with_fix(function() return false, "the box is being repaired already (re-seating HDMI 1)" end)
				assert.same({ false, "not done" }, { p:command("Fix Sync Picture") })
				assert.same({ "Fix Sync Picture not done: the box is being repaired already (re-seating HDMI 1)" },
					actions)
				assert.same({}, started)
				assert.same({}, sq.sets)
			end)

			it("says an end that came before the first answer, and only it", function()
				with_fix(function(done)
					done(false, "Fix Sync Picture on HDMI 1 ended: Control4 selected an input")
					return true, "Fix Sync Picture on HDMI 1: re-seating the input"
				end)
				assert.is_true(p:command("Fix Sync Picture"))
				assert.same({ "Fix Sync Picture on HDMI 1 ended: Control4 selected an input" }, actions)
			end)

			it("an error, an end with no words, no driver yet", function()
				with_fix(function() error("boom") end)
				assert.is_false(p:command("Fix Sync Picture"))
				assert.equal("Fix Sync Picture not done: an error; see the Lua output", actions[1])
				with_fix(function() return true end)
				p:command("Fix Sync Picture")
				assert.equal("Fix Sync Picture: running", actions[2])
				runs[1](false)
				assert.equal("Fix Sync Picture ended", actions[3])
				p = new_p()
				assert.is_false(p:command("Fix Sync Picture"))
				assert.equal("Fix Sync Picture not done: the driver is still starting", actions[4])
			end)
		end)

		it("Toggle Sync during a cure reads the view, not the cure's sleep in the queue (design 7.5)", function()
			current = model_of("HSB2") -- the seat module's view: syncing
			sq:set({ mode = "powersave" }, { kind = "cure", step = "sleep" }, function() end)
			p:command("Toggle Sync")
			assert.same({ syncActive = false }, sq:last(), "the Hue Sync button stops what the view shows")
		end)

		describe("Ready (design 5.4, 5.5)", function()
			it("sets SYNC_READY before its event, and fires 16 and 17 only on a change", function()
				p:ready(false) -- the baseline
				local mark = #c4.calls
				assert.is_true(p:ready(true))
				assert.same({ "SET SYNC_READY=1", "EVENT 16" }, trace(mark))
				mark = #c4.calls
				assert.is_false(p:ready(true))
				assert.same({}, trace(mark), "unchanged: nothing")
				assert.is_true(p:ready(false))
				assert.same({ "SET SYNC_READY=0", "EVENT 17" }, trace(mark))
			end)

			it("takes the first value after a start as a baseline: set, no event (even the default)", function()
				local mark = #c4.calls
				assert.is_true(p:ready(true))
				assert.same({ "SET SYNC_READY=1" }, trace(mark))
				p = new_p()
				p:init()
				mark = #c4.calls
				assert.is_false(p:ready(false))
				assert.same({ "SET SYNC_READY=0" }, trace(mark), "Director may hold a 1 from before an update")
			end)

			it("is never stored and nothing reads it back", function()
				p:ready(false)
				p:ready(true)
				p:observe(current)
				local stored = c4.persist[programming.PERSIST_KEY]
				assert.is_nil(stored.v.SYNC_READY)
				assert.equal("1", p:value("SYNC_READY"))
			end)

			it("tells the change callback, after the event", function()
				local seen = {}
				p = new_p({ changed = function(names) seen[#seen + 1] = { names = names, fired = #c4.events_fired } end })
				p:init()
				p:ready(false)
				p:ready(true)
				assert.same({ { names = { "SYNC_READY" }, fired = 1 } }, seen)
			end)

			it("ready_seen settles a change on two reads at least 2 s apart, and a flap cancels it", function()
				assert.is_false(p:ready_seen(false), "the baseline at once")
				local mark = #c4.calls
				assert.is_true(p:ready_seen(true), "waits for a confirming read")
				c4.advance(1000)
				assert.is_true(p:ready_seen(true), "1 s is not enough")
				assert.same({}, trace(mark))
				c4.advance(1000)
				assert.is_false(p:ready_seen(true))
				assert.same({ "SET SYNC_READY=1", "EVENT 16" }, trace(mark))
				mark = #c4.calls
				p:ready_seen(false)
				c4.advance(1000)
				p:ready_seen(true) -- back before it settled
				c4.advance(2000)
				p:ready_seen(false)
				assert.same({}, trace(mark), "the flap started the settle again")
				c4.advance(2000)
				p:ready_seen(false)
				assert.same({ "SET SYNC_READY=0", "EVENT 17" }, trace(mark))
			end)
		end)
	end)

	describe("the UI Buttons (C1.1, design 5.6)", function()
		before_each(function()
			current = model_of("HSB2")
			p:init()
		end)

		it("Hue Sync toggles, Brighter and Dimmer step by 10, Sync Intensity steps the intensity", function()
			p:button("Hue Sync")
			assert.same({ syncActive = false }, sq:last())
			p:button("Sync Brighter")
			assert.same({ brightness = 110 }, sq:last())
			p:button("Sync Dimmer")
			p:button("Sync Dimmer")
			assert.same({ brightness = 90 }, sq:last())
			p:button("Sync Intensity")
			assert.same({ intensity = "moderate" }, sq:last(), "down from the read's High (LD5)")
			assert.is_false(p:button("Sync Louder"))
		end)

		it("right after Room On, Sync Intensity steps from the session's Intense and Sync Brighter stays at 200 "
			.. "(LC14, contract 4.2)", function()
				levels_waiting()
				p:button("Sync Intensity")
				assert.same({ intensity = "high" }, sq:last(), "the one behind Intense, not one from the read's High")
				p:button("Sync Brighter")
				assert.same({ brightness = 200 }, sq:last(), "Adjust Brightness clamps at 200")
				p:button("Sync Dimmer")
				assert.same({ brightness = 190 }, sq:last())
			end)

		it("Brighter stops at 200 and Dimmer at 0", function()
			current = model_of("HSB2", function(raw) raw.execution.brightness = 195 end)
			p:button("Sync Brighter")
			p:button("Sync Brighter")
			assert.same({ brightness = 200 }, sq:last())
		end)

		it("gives the icons' states from the variables", function()
			p:observe(current)
			assert.equal("on", p:icon_state("Hue Sync"))
			assert.equal("high", p:icon_state("Sync Intensity"))
			assert.is_nil(p:icon_state("Sync Brighter"))
			p:observe(model_of("HSB2", function(raw) raw.execution.mode, raw.execution.syncActive = "passthrough", false end))
			assert.equal("off", p:icon_state("Hue Sync"))
		end)
	end)

	describe("conditionals (C1.8)", function()
		before_each(function()
			p:init()
			p:observe(current) -- HSB2: syncing video, high, 100, HDMI 1, on, online
		end)

		it("Sync Active, Powered On and Online as BOOL, by the true and false texts", function()
			assert.is_true(p:test("BOOL_SYNC_ACTIVE", { VALUE = "True" }))
			assert.is_false(p:test("BOOL_SYNC_ACTIVE", { VALUE = "False" }))
			assert.is_false(p:test("BOOL_SYNC_ACTIVE", { VALUE = "True", LOGIC = "NOT_EQUAL" }))
			assert.is_true(p:test("BOOL_SYNC_ACTIVE", {}), "no VALUE: is it true")
			assert.is_true(p:test("BOOL_POWERED_ON", { VALUE = "True" }))
			assert.is_true(p:test("BOOL_ONLINE", { VALUE = "True" }))
			assert.is_false(p:test("BOOL_ONLINE", { VALUE = "Maybe" }))
			p:observe(model_of("HSB3"))
			assert.is_true(p:test("BOOL_POWERED_ON", { VALUE = "False" }))
			assert.is_false(p:test("BOOL_SYNC_ACTIVE", { VALUE = "True" }))
			p:online(false)
			assert.is_true(p:test("Online", { VALUE = "False" }), "by the contract's label too")
		end)

		it("Sync Mode as a LIST, Off when not syncing", function()
			assert.is_true(p:test("LIST_SYNC_MODE", { VALUE = "Video", LOGIC = "EQUAL" }))
			assert.is_false(p:test("LIST_SYNC_MODE", { VALUE = "Game", LOGIC = "EQUAL" }))
			assert.is_true(p:test("LIST_SYNC_MODE", { VALUE = "Game", LOGIC = "NOT_EQUAL" }))
			assert.is_false(p:test("LIST_SYNC_MODE", { VALUE = "Music", LOGIC = "LESS_THAN" }), "the modes have no order")
			p:observe(model_of("HSB1"))
			assert.is_true(p:test("Sync Mode", { VALUE = "Off", LOGIC = "EQUAL" }))
		end)

		it("Intensity as a LIST, in its order", function()
			assert.is_true(p:test("LIST_INTENSITY", { VALUE = "High", LOGIC = "EQUAL" }))
			assert.is_true(p:test("LIST_INTENSITY", { VALUE = "Moderate", LOGIC = "GREATER_THAN" }))
			assert.is_false(p:test("LIST_INTENSITY", { VALUE = "Intense", LOGIC = "GREATER_THAN_OR_EQUAL" }))
			assert.is_false(p:test("LIST_INTENSITY", { VALUE = "Loud", LOGIC = "EQUAL" }))
		end)

		it("HDMI Input as a LIST", function()
			assert.is_true(p:test("LIST_HDMI_INPUT", { VALUE = "HDMI 1", LOGIC = "EQUAL" }))
			assert.is_true(p:test("LIST_HDMI_INPUT", { VALUE = "HDMI 3", LOGIC = "NOT_EQUAL" }))
			assert.is_true(p:test("HDMI Input", { VALUE = "HDMI 2", LOGIC = "LESS_THAN" }))
		end)

		it("Brightness as a NUMBER with every operator", function()
			local cases = { EQUAL = { 100, true }, NOT_EQUAL = { 100, false }, LESS_THAN = { 101, true },
				LESS_THAN_OR_EQUAL = { 99, false }, GREATER_THAN = { 99, true }, GREATER_THAN_OR_EQUAL = { 100, true } }
			for logic, case in pairs(cases) do
				assert.equal(case[2], p:test("NUMBER_BRIGHTNESS", { VALUE = tostring(case[1]), LOGIC = logic }), logic)
			end
			assert.is_false(p:test("NUMBER_BRIGHTNESS", { VALUE = "x", LOGIC = "EQUAL" }))
			assert.is_false(p:test("NUMBER_BRIGHTNESS", { VALUE = "100", LOGIC = "ABOUT" }))
		end)

		it("answers false for a conditional it does not have", function()
			assert.is_false(p:test("BOOL_RAINING", { VALUE = "True" }))
		end)

		it("Sync Ready as a BOOL from SYNC_READY (#602, design 5.4)", function()
			assert.same({ name = "BOOL_SYNC_READY", label = "Sync Ready", kind = "BOOL", var = "SYNC_READY" },
				programming.CONDITIONALS[#programming.CONDITIONALS])
			assert.equal(8, #programming.CONDITIONALS)
			assert.is_true(p:test("BOOL_SYNC_READY", { VALUE = "False" }), "0 at start")
			p:ready(true)
			assert.is_true(p:test("BOOL_SYNC_READY", { VALUE = "True" }))
			assert.is_true(p:test("Sync Ready", {}))
			p:ready(false)
			assert.is_false(p:test("BOOL_SYNC_READY", { VALUE = "True" }))
		end)

		it("an intensity not known yet equals nothing", function()
			c4 = fake.install_c4()
			p = new_p()
			p:init()
			assert.is_false(p:test("LIST_INTENSITY", { VALUE = "High", LOGIC = "EQUAL" }))
			assert.is_true(p:test("LIST_INTENSITY", { VALUE = "High", LOGIC = "NOT_EQUAL" }))
			assert.is_false(p:test("LIST_INTENSITY", { VALUE = "High", LOGIC = "LESS_THAN" }))
		end)
	end)

	describe("GetCommandParamList (the Area parameters)", function()
		it("lists the box's areas by name, with Leave first for Apply Sync Settings", function()
			assert.same({ "Living Room TV", "Office" }, p:param_list("Set Entertainment Area", "Area"))
			assert.same({ "Leave", "Living Room TV", "Office" }, p:param_list("Apply Sync Settings", "Area"))
			assert.same({}, p:param_list("Set Sync Mode", "Mode"))
			current = nil
			assert.same({}, p:param_list("Set Entertainment Area", "Area"))
		end)

		it("takes the areas module's names when it has them", function()
			p = new_p({ areas = { names = function() return { "Lounge" } end } })
			assert.same({ "Lounge" }, p:param_list("Set_Entertainment_Area", "Area"))
		end)
	end)

	-- #603 (docs/syncbox-levels-design.md 4.2, LC12, LC13, LC40): Control4's
	-- own level commands claim their field for the room session when their
	-- write lands, so the levels module leaves it out of the session write.
	describe("level claims at a write's landing (#603, contract 4.2)", function()
		local passthrough, syncing_game

		before_each(function()
			current = model_of("HSB1") -- passthrough, last sync mode music
			passthrough = model_of("HSB1")
			syncing_game = model_of("HSB1", function(raw)
				raw.execution.mode, raw.execution.syncActive, raw.execution.lastSyncMode = "game", true, "game"
			end)
			p:init()
		end)

		it("Set Intensity claims the read's sync mode, else its lastSyncMode, else all three (nil)", function()
			p:command("Set Intensity", { Intensity = "High" })
			p:command("Set Intensity", { Intensity = "Subtle" })
			p:command("Set Intensity", { Intensity = "Moderate" })
			assert.same({}, claims)
			sq:finish(1, true, nil, nil, syncing_game)
			assert.same({ { field = "intensity", mode = "game" } }, claims, "the mode the box changed")
			sq:finish(2, true, nil, nil, passthrough)
			assert.same({ field = "intensity", mode = "music" }, claims[2], "not syncing: lastSyncMode's (LF3)")
			sq:finish(3, true, nil, nil, model_of("HSB1", function(raw) raw.execution.lastSyncMode = nil end))
			assert.same({ field = "intensity" }, claims[3], "no mode known: nil, the levels module takes all three")
			assert.equal(3, #claims)
		end)

		it("Next Intensity and the Sync Intensity button claim the same way", function()
			current = syncing_game
			p:command("Next Intensity")
			p:button("Sync Intensity")
			sq:finish(1, true, nil, nil, syncing_game)
			sq:finish(2, true, nil, nil, syncing_game)
			assert.same({ { field = "intensity", mode = "game" }, { field = "intensity", mode = "game" } }, claims)
		end)

		it("Set Brightness, Adjust Brightness and the Brighter and Dimmer buttons claim brightness, with no mode",
			function()
				p:command("Set Brightness", { Brightness = "150" })
				p:command("Adjust Brightness", { Step = "-20" })
				p:button("Sync Brighter")
				p:button("Sync Dimmer")
				for i = 1, 4 do
					sq:finish(i, true, nil, nil, syncing_game)
				end
				assert.same({ { field = "brightness" }, { field = "brightness" }, { field = "brightness" },
					{ field = "brightness" } }, claims)
			end)

		it("Apply Sync Settings claims what it sets, the intensity on the mode it names", function()
			p:command("Apply Sync Settings", { Mode = "Video", Intensity = "High", Brightness = "150", Start = "Start" })
			sq:finish(1, true, nil, nil, syncing_game)
			assert.same({ { field = "intensity", mode = "video" }, { field = "brightness" } }, claims,
				"the write's own mode first, whatever the read shows")
			claims = {}
			p:command("Apply Sync Settings", { Intensity = "Subtle", Start = "Start" })
			sq:finish(2, true, nil, nil, syncing_game)
			assert.same({ { field = "intensity", mode = "game" } }, claims, "a start's intensity lands on its mode")
			claims = {}
			p:command("Apply Sync Settings", { Mode = "Game", Intensity = "Subtle", Start = "Stop" })
			sq:finish(3, true, nil, nil, passthrough)
			assert.same({ { field = "intensity", mode = "music" } }, claims,
				"Stop leaves the mode out, so the intensity is lastSyncMode's")
			claims = {}
			p:command("Apply Sync Settings", { Brightness = "60" })
			sq:finish(4, true, nil, nil, passthrough)
			assert.same({ { field = "brightness" } }, claims)
		end)

		it("claims nothing for Start, Stop, Toggle, Set Sync Mode, the area, Wake, the input, or a start with no level",
			function()
				p:command("Start Sync")
				p:command("Stop Sync")
				p:command("Toggle Sync")
				p:command("Set Sync Mode", { Mode = "Video" })
				p:command("Set Entertainment Area", { Area = "Office" })
				p:command("Wake")
				p:command("Select HDMI Input", { Input = "HDMI 1" })
				p:command("Apply Sync Settings", { Mode = "Game", Start = "Start" })
				p:button("Hue Sync")
				for i = 1, #sq.sets do
					sq:finish(i, true, nil, nil, syncing_game)
				end
				assert.equal(9, #sq.sets)
				assert.same({}, claims)
			end)

		it("claims nothing when the write ends otherwise: superseded, cancelled, busy, not landed, refused, not sent",
			function()
				local ends = { { "superseded" }, { "cancelled" }, { "busy" }, { "not landed" }, { "refused", "code 15" },
					{ "not sent", "not paired" } }
				for i, e in ipairs(ends) do
					p:command("Set Intensity", { Intensity = "High" })
					p:command("Set Brightness", { Brightness = "120" })
					sq:finish(2 * i - 1, false, e[1], e[2], syncing_game)
					sq:finish(2 * i, false, e[1], e[2], syncing_game)
				end
				assert.same({}, claims)
			end)

		it("falls back to Control4's view when the queue gives no read with the outcome", function()
			current = syncing_game
			p:command("Set Intensity", { Intensity = "Intense" })
			sq:finish(1, true)
			assert.same({ { field = "intensity", mode = "game" } }, claims)
		end)

		it("says the write landed even when the claim fails, and works with no claim dependency", function()
			local warned = {}
			log.sink = function(line) if line:find("[WARN]", 1, true) then warned[#warned + 1] = line end end
			p = new_p({ claim = function() error("boom") end })
			p:command("Set Brightness", { Brightness = "80" })
			sq:finish(1, true, nil, nil, passthrough)
			assert.same({ "Brightness 80 %" }, actions)
			assert.equal(1, #warned)
			p = new_p({ claim = false })
			p:command("Set Brightness", { Brightness = "90" })
			sq:finish(2, true, nil, nil, passthrough)
			assert.same({ "Brightness 80 %", "Brightness 90 %" }, actions)
		end)
	end)

	-- #613 (docs/syncbox-restore-design.md 5.8b, DD19, RC95, RC98): Start Sync
	-- and Stop Sync alone tell deps.user, before their write is queued, with
	-- the direction the effective state gives and `via` from P:button's flag.
	describe("the user's start and stop for the room session (#613, restore 5.8b)", function()
		local users

		before_each(function()
			users = {}
			current = model_of("HSB1") -- passthrough: not syncing
			p = new_p({ user = function(kind, via)
				users[#users + 1] = { kind = kind, via = via, sets = #sq.sets }
			end })
			p:init()
		end)

		it("Start Sync and Stop Sync from programming: enable and disable, via programming, before the write",
			function()
				p:command("Start Sync", {})
				p:command("Stop Sync", {})
				assert.same({ { kind = "enable", via = "programming", sets = 0 },
					{ kind = "disable", via = "programming", sets = 1 } }, users, "told before each q:set")
				assert.equal(2, #sq.sets)
			end)

		it("a Toggle Sync tells once, in the effective direction: a start from rest, a stop while syncing", function()
			p:command("Toggle Sync", {})
			assert.same({ { kind = "enable", via = "programming", sets = 0 } }, users)
			p:command("Toggle Sync", {}) -- the start is pending: the toggle stops it
			assert.same({ kind = "disable", via = "programming", sets = 1 }, users[2])
			assert.equal(2, #users, "one event per toggle, never two")
		end)

		it("the Hue Sync button is a Navigator's: via navigator, cleared once its command returns", function()
			current = model_of("HSB2") -- syncing
			p:button("Hue Sync")
			assert.same({ { kind = "disable", via = "navigator", sets = 0 } }, users)
			assert.is_nil(p.via, "the flag lasts as long as the command")
			p:command("Start Sync", {})
			assert.same({ kind = "enable", via = "programming", sets = 1 }, users[2], "a later programmed command")
		end)

		it("RC98: the Hue Sync button after the sync stopped by itself reads off and tells enable", function()
			current = model_of("HSB2")
			p:observe(current)
			current = model_of("HSB2", function(raw) raw.execution.mode, raw.execution.syncActive = "passthrough", false end)
			p:observe(current) -- the box stopped on its own: Sync Stopped, nothing told
			assert.same({}, users)
			p:button("Hue Sync")
			assert.same({ { kind = "enable", via = "navigator", sets = 0 } }, users)
			assert.same({ syncActive = true }, sq:last())
		end)

		it("the other buttons and commands tell nothing: brightness, intensity, mode, Apply Sync Settings", function()
			p:button("Sync Brighter")
			p:button("Sync Intensity")
			p:command("Set Sync Mode", { Mode = "Game" })
			p:command("Apply Sync Settings", { Sync = "Stop" })
			p:command("Wake", {})
			p:command("Get Ready", {})
			assert.same({}, users)
			assert.is_nil(p.via, "a button's flag is cleared after any command")
		end)

		it("is told even when the queue then refuses the write (the start still counts, 2.2)", function()
			sq.refuse = "the box is not paired"
			p:command("Start Sync", {})
			assert.same({ { kind = "enable", via = "programming", sets = 0 } }, users)
			assert.equal(0, #sq.sets)
			p = new_p({ queue = false, user = function(kind, via) users[#users + 1] = { kind = kind, via = via } end })
			p:command("Stop Sync", {})
			assert.same({ kind = "disable", via = "programming" }, users[2], "no queue yet: told all the same")
		end)

		it("a user dependency that raises never stops the command; none at all is today's behaviour", function()
			local warned = {}
			log.sink = function(line) warned[#warned + 1] = line end
			p = new_p({ user = function() error("no triggers") end })
			assert.is_true(p:command("Start Sync", {}))
			assert.same({ syncActive = true }, sq:last())
			local found = false
			for _, line in ipairs(warned) do
				if line:find("the start could not be told", 1, true) then found = true end
			end
			assert.is_true(found)
			p = new_p()
			assert.is_true(p:command("Stop Sync", {}))
			assert.same({ syncActive = false }, sq:last())
		end)

		it("a press whose command raises still clears the flag", function()
			local broken = setmetatable({ set = function() return true end },
				{ __index = function() error("broken queue") end })
			p = new_p({ user = function() end, queue = broken })
			assert.is_false(p:button("Hue Sync"), "the handler raised inside p:command")
			assert.is_nil(p.via)
			assert.is_false(p:button("Sync Louder"))
			assert.is_nil(p.via)
		end)
	end)

	-- #603 (contract 4.2, "The first second"): the box as it will be, mode
	-- objects in the queue's target and the read's intensities per mode.
	describe("what the box will be (effective, contract 4.2)", function()
		it("takes the effective mode's object from the target, a bare intensity over it", function()
			local m = model_of("HSB2") -- video at high
			assert.equal("high", programming.effective(m, {}).intensity)
			assert.equal("intense", programming.effective(m, { video = { intensity = "intense" } }).intensity)
			assert.equal("high", programming.effective(m, { game = { intensity = "subtle" } }).intensity,
				"another mode's object changes no current intensity")
			assert.equal("subtle", programming.effective(m, { video = { intensity = "intense" }, intensity = "subtle" })
				.intensity, "the box applies a bare intensity after the mode objects (SB55)")
		end)

		it("for a mode the target changes to: the read's intensities of that mode, then its object", function()
			local m = with_intensities(model_of("HSB2"), "HSB2") -- video high, game intense, music moderate
			assert.equal("moderate", programming.effective(m, { mode = "music" }).intensity)
			assert.equal("subtle", programming.effective(m, { mode = "music", music = { intensity = "subtle" } })
				.intensity)
			assert.equal("high", programming.effective(m, { mode = "music", intensity = "high" }).intensity)
			local e = programming.effective(m, { mode = "game" })
			assert.same({ "game", true, "intense", "game" }, { e.mode, e.syncing, e.intensity, e.last_sync_mode },
				"SB5: entering a mode sets lastSyncMode")
			m.intensities = nil
			assert.is_nil(programming.effective(m, { mode = "music" }).intensity,
				"not known: never the old mode's (Next Intensity then gives Intense)")
		end)

		it("a start from passthrough is lastSyncMode's; a stop keeps the stopped mode's", function()
			local m = with_intensities(model_of("HSB1"), "HSB1") -- passthrough, last music (subtle)
			assert.equal("subtle", programming.effective(m, { syncActive = true }).intensity)
			assert.equal("intense", programming.effective(m, { syncActive = true, music = { intensity = "intense" },
				video = { intensity = "high" } }).intensity)
			local s = model_of("HSB2")
			assert.equal("intense", programming.effective(s, { syncActive = false, video = { intensity = "intense" } })
				.intensity)
		end)

		it("Next Intensity steps from a waiting levels write for the current mode only (contract 3.6)", function()
			current = model_of("HSB2")
			p:init()
			levels_waiting({ "game", "music" }) -- a dealer's macro claimed video
			p:command("Next Intensity")
			assert.same({ intensity = "moderate" }, sq:last(), "video kept its High: one step down from it")
		end)

		it("Set Sync Mode then Next Intensity steps from the new mode's own intensity", function()
			current = with_intensities(model_of("HSB2"), "HSB2")
			p:init()
			p:command("Set Sync Mode", { Mode = "Music" })
			p:command("Next Intensity")
			assert.same({ intensity = "subtle" }, sq:last(), "music at moderate, not video's high")
		end)
	end)

	describe("end to end against the Lua fake box (queue, client and poller)", function()
		local queue, h, c, poll, q

		local function rig(fixture)
			for _, m in ipairs({ "common.https", "syncbox.client", "syncbox.poller", "syncbox.queue" }) do
				package.loaded[m] = nil
			end
			local clientmod, pollermod = require("syncbox.client"), require("syncbox.poller")
			queue = require("syncbox.queue")
			h = fake.syncbox({ registrations = { [F.REGISTRATION_ID] = F.TOKEN }, state = fixture and F.state[fixture] })
			local timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end
			local now = function() return c4:GetTime() end
			c = clientmod.new({ address = F.ADDRESS, token = F.TOKEN, log = log, timer = timer, now = now })
			c:set_trusted(true)
			poll = pollermod.new({ client = c, timer = timer, now = now, log = log,
				on_state = function(m)
					q:observe(m)
					p:observe(m, nil, "read")
				end })
			q = queue.new({ client = c, poller = poll, timer = timer, now = now, log = log })
			p = new_p({ queue = q, model_now = function() return poll:last_model() end })
			p:init()
			poll:start()
			c4.advance(1000)
		end

		local function puts()
			return h:requests_of("PUT", "/api/v1/execution")
		end

		it("Apply Sync Settings is one PUT, the mode's intensity inside its object, then the events", function()
			rig("HSB1")
			assert.same({}, c4.events_fired, "the first read is a baseline")
			local before = #puts()
			p:command("Apply Sync Settings", { Mode = "Game", Intensity = "Intense", Brightness = "150",
				Area = "Office", Start = "Start" })
			c4.advance(queue.COALESCE_MS)
			assert.equal(before + 1, #puts())
			assert.same({ mode = "game", game = { intensity = "intense" }, brightness = 150,
				hueTarget = F.AREA.office }, puts()[#puts()].json)
			c4.advance(1000)
			assert.equal("game", h:value("execution.mode"))
			assert.equal("intense", h:value("execution.game.intensity"))
			assert.same({ "Sync settings applied: game, intense, brightness 150 %, on Office" }, actions)
			assert.same({ { field = "intensity", mode = "game" }, { field = "brightness" } }, claims)
			assert.same({ 1, 3, 4, 5, 7 }, c4.events_fired)
			assert.equal("1", c4.variables.SYNC_ACTIVE.value)
			assert.equal("Office", c4.variables.ENTERTAINMENT_AREA.value)
		end)

		it("Start Sync is one PUT of syncActive alone, and the box keeps its own levels (#603)", function()
			rig("HSB1") -- passthrough on HDMI 2, brightness 120
			local before = #puts()
			p:command("Start Sync")
			c4.advance(queue.COALESCE_MS)
			assert.equal(before + 1, #puts())
			assert.same({ syncActive = true }, puts()[#puts()].json)
			c4.advance(1000)
			local mode = h:value("execution.mode") -- the input's lastSyncMode (SB32)
			assert.is_true(mode == "video" or mode == "music" or mode == "game", tostring(mode))
			for _, m in ipairs({ "video", "game", "music" }) do
				assert.equal(F.state.HSB1.execution[m].intensity, h:value("execution." .. m .. ".intensity"), m)
			end
			assert.equal(120, h:value("execution.brightness"))
			assert.same({ "Syncing" }, actions)
			assert.same({}, claims)
		end)

		it("Set Intensity claims the mode the box changed, at the read that shows it (contract 4.2)", function()
			rig("HSB2") -- syncing video at high
			p:command("Set Intensity", { Intensity = "Subtle" })
			c4.advance(queue.COALESCE_MS)
			assert.same({ intensity = "subtle" }, puts()[#puts()].json)
			assert.same({}, claims, "not at the press")
			c4.advance(1000)
			assert.equal("subtle", h:value("execution.video.intensity"))
			assert.same({ { field = "intensity", mode = "video" } }, claims)
			assert.same({ "Intensity subtle" }, actions)
		end)

		it("three Sync Brighter presses become one PUT of the last value", function()
			rig("HSB2")
			local before = #puts()
			p:button("Sync Brighter")
			p:button("Sync Brighter")
			p:button("Sync Brighter")
			c4.advance(queue.COALESCE_MS)
			assert.equal(before + 1, #puts())
			assert.same({ brightness = 130 }, puts()[#puts()].json)
			c4.advance(1000)
			assert.equal(130, h:value("execution.brightness"))
			assert.same({ "Brightness 130 %" }, actions)
			assert.same({ 5 }, c4.events_fired)
			assert.equal("130", c4.variables.BRIGHTNESS.value)
		end)

		it("a change in the Hue Sync app fires its events with no command", function()
			rig("HSB2")
			assert.equal(200, (h:request("PUT", "/execution", { Authorization = "Bearer " .. F.TOKEN },
				{ hdmiSource = "input2" })))
			c4.advance(5000)
			assert.same({ 6 }, c4.events_fired)
			assert.equal("PlayStation", c4.variables.HDMI_INPUT_NAME.value)
			assert.same({}, actions)
		end)
	end)
end)
