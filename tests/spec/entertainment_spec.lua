local json = require("dkjson")
local log = require("common.log")
local hue_model = require("bridge.hue_model")
local rows = require("bridge.rows")
local E = require("fixtures.hue_entertainment")

-- Decode a fixture the way http.request does (dkjson, null → nil).
local function decode(text)
	local value, _, err = json.decode(text)
	assert(value, err)
	return value
end

local function items(text)
	return decode(text).data
end

-- The fixture's entertainment item of the service `rid`.
local function by_rid_service(rid)
	for _, item in ipairs(items(E.entertainment)) do
		if item.id == rid then
			return item
		end
	end
end

local CONFIG_PATH = "/clip/v2/resource/entertainment_configuration"
local SERVICE_PATH = "/clip/v2/resource/entertainment"

-- 2.0 beta stage 1 (#514): docs/hdmi-sync-stage1-design.md §4.2 and §4.4, the
-- bridge's entertainment areas; the put-back after a sync is #602's
-- (docs/syncbox-awake-design.md section 10, PB1 to PB14, rewritten 2026-12-05:
-- the state from before the sync wins, faded, R8's late commands aside).
describe("bridge.entertainment", function()
	local entertainment, e, lights, answers, requests, timers, streams, changes, puts, restored, after, lines, clock

	-- A one-shot timer fired by hand (fire() runs every timer still armed once).
	local function set_timer(ms, fn)
		local t = { ms = ms, fn = fn, active = true }
		function t.Cancel()
			t.active = false
		end
		timers[#timers + 1] = t
		return t
	end

	local function armed()
		local out = {}
		for _, t in ipairs(timers) do
			if t.active then
				out[#out + 1] = t.ms
			end
		end
		return out
	end

	local function fire()
		local due = {}
		for _, t in ipairs(timers) do
			if t.active then
				due[#due + 1] = t
			end
		end
		for _, t in ipairs(due) do
			t.active = false
			t.fn()
		end
	end

	-- The driver's request: a fixture text answers 200 with its JSON, a table is
	-- the result itself, nothing is a timeout.
	local function http(req, cb)
		requests[#requests + 1] = req.method .. " " .. req.path
		local answer = answers[req.path]
		if type(answer) == "string" then
			cb({ ok = true, code = 200, json = decode(answer) })
		elseif type(answer) == "table" then
			cb(answer)
		else
			cb({ ok = false, err = "timeout" })
		end
	end

	-- The GET /entertainment_configuration answer with the areas `statuses`
	-- names ({ tv = "active" }) in that status.
	local function configuration(statuses)
		local body = decode(E.configuration)
		for _, item in ipairs(body.data) do
			for key, id in pairs(E.area_rids) do
				if item.id == id and statuses[key] then
					item.status = statuses[key]
					item.active_streamer = statuses[key] == "active" and { rid = E.streamer, rtype = "auth_v1" } or nil
				end
			end
		end
		return { ok = true, code = 200, json = body }
	end

	local function new_lights()
		local models = {}
		for _, item in ipairs(items(E.light)) do
			local model = hue_model.light(item)
			models[model.rid] = model
		end
		return { models = models, devices = hue_model.devices(items(E.device)) }
	end

	local function new_e(extra)
		local ctx = {
			http = http,
			log = log,
			now = function() return clock end,
			set_timer = set_timer,
			lights = function() return lights end,
			on_stream = function(area, started)
				streams[#streams + 1] = { name = area.name, started = started, area = area }
			end,
			on_lamps_changed = function(rids) changes[#changes + 1] = rids end,
			after_sync = function() return after end,
			put_back = function(rid, body, done)
				puts[#puts + 1] = { rid = rid, body = body, done = done }
				return true
			end,
			on_restored = function(area, count, how)
				restored[#restored + 1] = { name = area.name, count = count, how = how }
			end,
		}
		for k, v in pairs(extra or {}) do
			ctx[k] = v
		end
		return entertainment.new(ctx)
	end

	local function copy(t)
		local out = {}
		for k, v in pairs(t) do
			out[k] = v
		end
		return out
	end

	-- What the lights module does with a container (stage 1 §4.5, #602): each
	-- light item merged, lamp_changed with what it changed, then lamp_mode when
	-- its `streaming` changed; settle at the end.
	local function lights_take(container)
		for _, item in ipairs(container.data) do
			local model = item.type == "light" and lights.models[item.id] or nil
			if model then
				local before = copy(model)
				local changed = hue_model.update(model, item)
				e:lamp_changed(item.id, changed)
				if model.streaming ~= before.streaming then
					e:lamp_mode(item.id, model.streaming, before)
				end
			end
		end
		e:settle()
	end

	-- An event: the lights module first, then this one (the driver's order).
	local function event(text)
		for _, container in ipairs(decode(text)) do
			lights_take(container)
			e:on_container(container)
		end
	end

	-- A fetch that must succeed.
	local function fetch()
		local ok
		e:fetch_all(function(result) ok = result end)
		assert.is_true(ok)
	end

	local function rids_of(keys)
		local out = {}
		for i, key in ipairs(keys) do
			out[i] = E.rids[key]
		end
		return out
	end

	local function put_for(key)
		for _, put in ipairs(puts) do
			if put.rid == E.rids[key] then
				return put
			end
		end
	end

	local function put_rids()
		local out = {}
		for i, put in ipairs(puts) do
			out[i] = put.rid
		end
		return out
	end

	local function saw(text)
		for _, line in ipairs(lines) do
			if line:find(text, 1, true) then
				return true
			end
		end
		return false
	end

	-- The Living Room TV stream starts: its status, then its lamps' mode.
	local function start_tv()
		event(E.events.area_status("tv", "active"))
		event(E.events.lamp_mode(E.tv_lamps, "streaming"))
	end

	-- It stops: its status, then its lamps' mode (no end state follows, AF10).
	local function stop_tv()
		event(E.events.area_status("tv", "inactive"))
		event(E.events.lamp_mode(E.tv_lamps, "normal"))
	end

	-- A put-back body with its fade (PB3, 12: dynamics.duration = PUT_BACK_FADE_MS).
	local function faded(body)
		local out = copy(body)
		out.dynamics = { duration = 3000 }
		return out
	end

	-- The fixture's lamps as the put-back sends their state from before the sync.
	local BEFORE = {
		tv_strip = faded({ on = { on = true }, dimming = { brightness = 80 }, color = { xy = { x = 0.3127, y = 0.329 } } }),
		tv_left = faded({ on = { on = true }, dimming = { brightness = 60 }, color_temperature = { mirek = 370 } }),
		tv_right = faded({ on = { on = false } }),
		tv_bar = faded({ on = { on = true }, dimming = { brightness = 30 }, color = { xy = { x = 0.6, y = 0.35 } } }),
		floor = faded({ on = { on = true }, dimming = { brightness = 45.5 }, color_temperature = { mirek = 300 } }),
		desk = faded({ on = { on = false } }),
		shelf = faded({ on = { on = true }, dimming = { brightness = 100 }, color_temperature = { mirek = 200 } }),
	}

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		package.loaded["bridge.entertainment"] = nil
		entertainment = require("bridge.entertainment")
		timers, requests, streams, changes, puts, restored, clock = {}, {}, {}, {}, {}, {}, 1000
		answers = { [CONFIG_PATH] = E.configuration, [SERVICE_PATH] = E.entertainment }
		after = "Put the lights back"
		lights = new_lights()
		e = new_e()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("module", function()
		it("has the contract's constants", function()
			assert.equal(3, entertainment.RESTORE_AFTER_S)
			assert.equal(12, entertainment.RESTORE_UNBOUND_S)
			assert.equal(3, entertainment.PUT_SETTLE_S)
			assert.equal(3000, entertainment.PUT_BACK_FADE_MS, "the fade of every put-back (PB3, 12)")
			assert.equal(10, entertainment.LATE_COMMAND_S, "R8, PB11")
			assert.equal(16, entertainment.LATE_KEEP)
			assert.is_false(entertainment.HUE_END_STATE, "AF10: no end state was reported; AM15 checks")
			-- Withdrawn 2026-12-05 with the last word (AQ4 reversed).
			for _, name in ipairs({ "RESTORE_FETCH", "KEEP_COMMANDS", "LIGHT_PATH", "keeps", "keep_command", "held",
				"unechoed", "fetch_view", "last_word" }) do
				assert.is_nil(entertainment[name], name)
			end
			assert.is_nil(entertainment.RESTORED_HOW.asked)
			assert.equal("Put the lights back", entertainment.PUT_BACK)
			assert.equal("As Hue decides", entertainment.AS_HUE)
			assert.same({ "Put the lights back", "As Hue decides", "Put each lamp back only" }, entertainment.AFTER_SYNC)
			assert.equal("another app", entertainment.OTHER_APP)
			assert.equal("Entertainment Areas", entertainment.ROW)
			assert.equal("None", entertainment.NONE)
			assert.is_nil(entertainment.differs, "PB3: the put-back always sends; differs and its margins went")
			assert.is_nil(entertainment.BRIGHTNESS_MARGIN)
			assert.same({ CONFIG_PATH, SERVICE_PATH },
				{ entertainment.RESOURCES[1].path, entertainment.RESOURCES[2].path })
		end)

		it("needs http, and takes the rest from defaults", function()
			assert.has_error(function() entertainment.new({}) end)
			local bare = entertainment.new({ http = http })
			assert.equal("Put the lights back", bare:after_sync())
			assert.is_false(bare:is_streaming(E.rids.tv_left), "no lights module: nothing streams")
			assert.equal("None", bare:row())
		end)

		it("reads After A Sync Ends: anything but As Hue decides, or a property that raises, is the default", function()
			assert.equal("Put the lights back", e:after_sync())
			after = "As Hue decides"
			assert.equal("As Hue decides", e:after_sync())
			after = "something else"
			assert.equal("Put the lights back", e:after_sync())
			e = new_e({ after_sync = function() error("no property") end })
			assert.equal("Put the lights back", e:after_sync())
		end)
	end)

	describe("fetch_all()", function()
		it("GETs the areas, then the lamp services, one after the other, and replaces the areas", function()
			fetch()
			assert.same({ "GET " .. CONFIG_PATH, "GET " .. SERVICE_PATH }, requests)
			local areas = e:areas()
			assert.equal(2, #areas)
			assert.equal("Living Room TV", areas[1].name)
			assert.same(rids_of(E.tv_lamps), areas[1].lamps)
			assert.equal("Office", areas[2].name)
			assert.same(rids_of(E.office_lamps), areas[2].lamps, "through the channels and the lamp services")
			answers[CONFIG_PATH] = E.no_areas
			fetch()
			assert.same({}, e:areas())
		end)

		it("reads only the areas on a quick read once the lamp services are known, and keeps their lamps", function()
			e:fetch_all(function() end, "quick")
			assert.same({ "GET " .. CONFIG_PATH, "GET " .. SERVICE_PATH }, requests,
				"the first fetch reads both, whatever the tier")
			requests = {}
			local result = "unset"
			e:fetch_all(function(ok) result = ok end, "quick")
			assert.is_true(result)
			assert.same({ "GET " .. CONFIG_PATH }, requests, "the lamp services are not read again")
			assert.same(rids_of(E.office_lamps), e:areas()[2].lamps, "the channels still reach the lamps")
			requests = {}
			e:fetch_all(function() end, "full")
			assert.same({ "GET " .. CONFIG_PATH, "GET " .. SERVICE_PATH }, requests, "a full read reads both")
		end)

		it("keeps the areas as they were when a GET fails or its answer is malformed", function()
			fetch()
			local result = "unset"
			answers[SERVICE_PATH] = { ok = false, err = "timeout" }
			e:fetch_all(function(ok) result = ok end)
			assert.is_false(result)
			assert.equal(2, #e:areas())
			assert.truthy(saw("GET " .. SERVICE_PATH .. ": timeout; the areas stay as they were"))
			requests, result = {}, "unset"
			answers[CONFIG_PATH] = '{"errors":[]}'
			e:fetch_all(function(ok) result = ok end)
			assert.is_false(result)
			assert.same({ "GET " .. CONFIG_PATH }, requests, "the second GET is not sent")
			assert.truthy(saw("malformed response"))
			assert.equal(2, #e:areas())
		end)

		it("fires no on_stream on the first fetch after load, and holds an active area's lamps as they are", function()
			answers[CONFIG_PATH] = configuration({ tv = "active" })
			fetch()
			assert.same({}, streams)
			assert.is_true(e:areas()[1].streaming)
			local pre = e:pre_sync(E.rids.tv_left)
			assert.same({ true, 60, 370, "ct", "before", false },
				{ pre.on, pre.brightness, pre.mirek, pre.color_mode, pre.source, pre.streamed })
			assert.is_nil(e:pre_sync(E.rids.desk), "not in the active area")
		end)

		it("fires on_stream on a later fetch for each area whose status changed", function()
			fetch()
			answers[CONFIG_PATH] = configuration({ tv = "active" })
			fetch()
			assert.equal(1, #streams)
			assert.same({ "Living Room TV", true }, { streams[1].name, streams[1].started })
			answers[CONFIG_PATH] = configuration({ office = "active" })
			fetch()
			assert.same({ "Living Room TV", false, "Office", true },
				{ streams[2].name, streams[2].started, streams[3].name, streams[3].started })
			fetch()
			assert.equal(3, #streams, "the same status again fires nothing")
		end)

		it("treats an active area a later fetch no longer lists as stopped, and starts its restore", function()
			answers[CONFIG_PATH] = configuration({ tv = "active" })
			fetch()
			answers[CONFIG_PATH] = E.no_areas
			fetch()
			assert.same({ "Living Room TV", false }, { streams[1].name, streams[1].started })
			assert.same({ 12000 }, armed(), "no box names it: the restore waits RESTORE_UNBOUND_S (PB3b)")
		end)

		it("starts the restore of a stop a resync finds, and sends each streamed lamp its capture", function()
			fetch()
			start_tv()
			lights.models[E.rids.tv_left].brightness = 100  -- the view changed while it streamed
			for _, key in ipairs(E.tv_lamps) do
				local before = copy(lights.models[E.rids[key]])
				lights.models[E.rids[key]].streaming = false
				e:lamp_mode(E.rids[key], false, before)
			end
			e:settle()
			assert.same({}, armed(), "the area still streams")
			fetch()
			assert.same({ "Living Room TV", false }, { streams[2].name, streams[2].started })
			fire()
			assert.equal(5, #puts, "every lamp that streamed (PB3)")
			assert.same(BEFORE.tv_left, put_for("tv_left").body, "the view's change during the stream is overridden (PB1)")
		end)
	end)

	describe("events", function()
		before_each(function()
			fetch()
		end)

		it("fire on_stream when an area turns active, then inactive, with the area's copy", function()
			event(E.events.area_status("tv", "active"))
			assert.equal(1, #streams)
			local area = streams[1].area
			assert.is_true(streams[1].started)
			assert.same({ E.area_rids.tv, "Living Room TV", "screen", "active", E.streamer, true },
				{ area.id, area.name, area.kind, area.status, area.streamer, area.streaming })
			assert.same(rids_of(E.tv_lamps), area.lamps)
			area.lamps[1] = "changed"
			assert.same(rids_of(E.tv_lamps), e:areas()[1].lamps, "a copy")
			event(E.events.area_status("tv", "active"))
			assert.equal(1, #streams, "the same status again fires nothing")
			event(E.events.area_status("tv", "inactive"))
			assert.same({ "Living Room TV", false }, { streams[2].name, streams[2].started })
			assert.is_nil(streams[2].area.streamer)
		end)

		it("list an added area, firing on_stream only when it arrives active", function()
			event(E.events.desk_add)
			assert.equal("Desk", e:areas()[1].name)
			assert.same({}, streams)
			local item = items('{"data":[' .. E.desk_area .. ']}')[1]
			item.id, item.status, item.metadata.name = "6a7b8c9d-0000-4000-8000-0000000ea009", "active", "Game"
			e:on_container({ type = "add", data = { item } })
			assert.same({ "Game", true }, { streams[1].name, streams[1].started })
		end)

		it("drop a deleted area; deleting an active one stops its stream", function()
			event(E.events.office_delete)
			assert.equal(1, #e:areas())
			assert.same({}, streams)
			fetch()
			event(E.events.area_status("office", "active"))
			event(E.events.office_delete)
			assert.same({ "Office", true, "Office", false },
				{ streams[1].name, streams[1].started, streams[2].name, streams[2].started })
		end)

		it("rename an area", function()
			event(E.events.office_rename)
			assert.equal("Living Room TV (5 lamps) | Study (3 lamps)", e:row())
		end)

		it("ignore an update for an area the bridge has not listed yet, until the next resync", function()
			local fresh = new_e()
			e = fresh
			event(E.events.area_status("tv", "active"))
			assert.same({}, streams)
			assert.truthy(saw("update for unknown area 6a7b8c9d ignored until the next resync"))
		end)

		it("follow a lamp service added later, for an area without light_services", function()
			answers[SERVICE_PATH] = E.no_areas
			fetch()
			assert.same({}, e:areas()[2].lamps, "Office has no lamps without the lamp services")
			local service = by_rid_service(E.service_rids.desk)
			e:on_container({ type = "add", data = { service } })
			assert.same({ E.rids.desk }, e:areas()[2].lamps)
			e:on_container({ type = "delete", data = { { id = E.service_rids.desk, type = "entertainment" } } })
			assert.same({}, e:areas()[2].lamps)
		end)

		it("ignore other items, junk and containers that are not tables", function()
			e:on_container(nil)
			e:on_container({})
			e:on_container({ type = "update", data = "x" })
			e:on_container({ type = "update", data = { "junk", { id = "a/b", type = "entertainment_configuration",
				status = "active" }, { id = E.rids.desk, type = "light", mode = "streaming" } } })
			assert.same({}, streams)
			assert.equal(2, #e:areas())
			assert.is_false(saw("failed"))
		end)
	end)

	describe("lamp_mode() and settle()", function()
		before_each(function()
			fetch()
		end)

		it("keep the model from before the change as a lamp's capture (PB2 before)", function()
			local rid = E.rids.tv_left
			local before = copy(lights.models[rid])
			lights.models[rid].brightness = 99
			e:lamp_mode(rid, true, before)
			local pre = e:pre_sync(rid)
			assert.same({ 60, "before", true }, { pre.brightness, pre.source, pre.streamed })
		end)

		it("keep the view at first sight when the lamp already streams, logged as such (PB2 first_sight)", function()
			lights.models[E.rids.tv_bar].streaming = true
			e:lamp_mode(E.rids.tv_bar, true, nil)
			local pre = e:pre_sync(E.rids.tv_bar)
			assert.same({ true, 30, 0.6, 0.35, "xy", "first_sight", true },
				{ pre.on, pre.brightness, pre.x, pre.y, pre.color_mode, pre.source, pre.streamed })
			pre.on = false
			assert.is_true(e:pre_sync(E.rids.tv_bar).on, "pre_sync gives a copy")
			assert.truthy(saw("already streams at its first report"))
		end)

		it("keep the first capture when a lamp streams again before its put-back", function()
			start_tv()
			event(E.events.area_status("tv", "inactive"))
			event(E.events.lamp_mode(E.tv_lamps, "normal"))
			event(E.events.area_status("tv", "active"))
			assert.same({}, armed(), "the restore waits no longer")
			event(E.events.lamp_state({ tv_left = { brightness = "100" } }))
			event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			assert.equal(60, e:pre_sync(E.rids.tv_left).brightness, "from before the first stream")
		end)

		it("end the held period of a lamp that stops streaming in an area the bridge does not know", function()
			e:lamp_mode(E.rids.desk, true, nil)
			assert.truthy(e:pre_sync(E.rids.desk))
			e:lamp_mode(E.rids.desk, false, nil)
			assert.is_nil(e:pre_sync(E.rids.desk))
		end)

		it("hold every lamp of an area that turns active, counting only those that stream as streamed", function()
			event(E.events.area_status("tv", "active"))
			assert.is_false(e:pre_sync(E.rids.tv_left).streamed, "the area's status comes first (AF10)")
			event(E.events.lamp_mode({ "tv_left" }, "streaming"))
			assert.is_true(e:pre_sync(E.rids.tv_left).streamed)
			assert.is_false(e:pre_sync(E.rids.tv_bar).streamed)
			assert.is_nil(e:pre_sync(E.rids.desk))
			assert.is_nil(e:pre_sync(nil))
		end)

		it("log a lamp that streams with no capture: no model before it, none at its report (PB4)", function()
			lights.models[E.rids.desk] = nil
			e:lamp_mode(E.rids.desk, true, nil)
			assert.is_nil(e:pre_sync(E.rids.desk))
			assert.truthy(saw("streams with no capture"))
		end)

		it("settle calls on_lamps_changed once with the lamps, sorted, and then forgets them", function()
			e:lamp_mode(E.rids.shelf, true, nil)
			e:lamp_mode(E.rids.desk, true, nil)
			e:lamp_mode(E.rids.shelf, false, nil)
			e:lamp_mode("a/b", true, nil)
			assert.same({}, changes, "nothing before the settle")
			e:settle()
			assert.same({ { E.rids.desk, E.rids.shelf } }, changes)
			e:settle()
			assert.equal(1, #changes, "nothing changed since")
		end)

		it("settle once per lights container, with every lamp of it", function()
			start_tv()
			assert.same({ rids_of(E.tv_lamps) }, changes)
		end)

		it("is_streaming and stream_label follow the lamp's model", function()
			assert.is_false(e:is_streaming(E.rids.tv_left))
			assert.is_nil(e:stream_label(E.rids.tv_left))
			start_tv()
			assert.is_true(e:is_streaming(E.rids.tv_left))
			assert.equal("another app", e:stream_label(E.rids.tv_left))
			assert.is_false(e:is_streaming(E.rids.desk))
			assert.is_false(e:is_streaming("unknown-rid"))
			assert.is_nil(e:stream_label(nil))
			local plain = new_e({ lights = lights })
			assert.is_true(plain:is_streaming(E.rids.tv_left), "lights given as the instance itself")
		end)
	end)

	-- docs/syncbox-awake-design.md 10.2 (rewritten 2026-12-05, the owner's AQ4
	-- reversed): the capture wins (PB1), always sent to every lamp that streamed
	-- in one PUT that fades over PUT_BACK_FADE_MS (PB3), after the wait (PB3b).
	describe("the put-back", function()
		before_each(function()
			fetch()
		end)

		it("waits until no lamp of the area streams, then RESTORE_UNBOUND_S for another app's stream (PB3b)", function()
			start_tv()
			event(E.events.area_status("tv", "inactive"))
			assert.same({}, armed(), "its lamps still stream")
			event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar" }, "normal"))
			assert.same({}, armed(), "the floor lamp still streams")
			event(E.events.lamp_mode({ "floor" }, "normal"))
			assert.same({ 12000 }, armed())
			assert.same({}, puts, "nothing before the timer")
			fire()
			assert.equal(5, #puts)
			for _, key in ipairs(E.tv_lamps) do
				assert.is_nil(e:pre_sync(E.rids[key]), "its held period is over: " .. key)
			end
		end)

		it("waits RESTORE_AFTER_S when a bound box names the area (PB3b)", function()
			e = new_e({ label_for = function(id) return id == E.area_rids.tv and "Living Room Sync Box" or nil end })
			fetch()
			start_tv()
			stop_tv()
			assert.same({ 3000 }, armed())
		end)

		it("counts a box that named the area during its stream as bound, though it no longer says it syncs", function()
			local syncing = true
			e = new_e({ label_for = function(id)
				return syncing and id == E.area_rids.tv and "Living Room Sync Box" or nil
			end })
			fetch()
			start_tv()
			syncing = false  -- Control4's stop: the box says so before the area stops
			stop_tv()
			assert.same({ 3000 }, armed())
			fire()
			start_tv()  -- another app now: who streams is asked afresh at each start
			stop_tv()
			assert.same({ 12000 }, armed())
		end)

		it("asks ctx.bound, when given, whether a bound box names the area, syncing or not (PB3b)", function()
			local bound = { [E.area_rids.tv] = true }
			e = new_e({ bound = function(id) return bound[id] end })
			fetch()
			start_tv()
			stop_tv()
			assert.same({ 3000 }, armed())
			fire()
			bound = {}
			start_tv()
			stop_tv()
			assert.same({ 12000 }, armed())
			fire()
			e = new_e({ bound = function() error("no sync boxes") end })
			fetch()
			start_tv()
			stop_tv()
			assert.same({ 12000 }, armed())
			assert.truthy(saw("bound failed"))
		end)

		it("arms the timer at the stop when the lamps reported normal first", function()
			start_tv()
			event(E.events.lamp_mode(E.tv_lamps, "normal"))
			assert.same({}, armed(), "the area still streams")
			event(E.events.area_status("tv", "inactive"))
			assert.same({ 12000 }, armed())
		end)

		it("disarms the timer when a lamp of the area streams again, and arms it afresh after", function()
			start_tv()
			stop_tv()
			assert.same({ 12000 }, armed())
			event(E.events.lamp_mode({ "tv_left" }, "streaming"))
			assert.same({}, armed())
			event(E.events.lamp_mode({ "tv_left" }, "normal"))
			assert.same({ 12000 }, armed())
		end)

		it("sends every streamed lamp its state from before the sync in one PUT with the fade (AC57, PB3)", function()
			start_tv()
			stop_tv()
			fire()
			assert.same(rids_of(E.tv_lamps), put_rids(), "though the view already reads it: the lamps show the TV")
			for _, key in ipairs(E.tv_lamps) do
				assert.same(BEFORE[key], put_for(key).body, key)
				assert.same({ duration = 3000 }, put_for(key).body.dynamics, key .. ": the fade, PUT_BACK_FADE_MS")
			end
			assert.same({ { name = "Living Room TV", count = 5, how = "before" } }, restored)
			assert.truthy(saw("Lights put back after the sync: Living Room TV (5 lamps, their state from before the sync)"))
		end)

		it("puts an off lamp back with a bare off and the fade, though its view reads off (BP: no colour on an off lamp)",
			function()
			start_tv()
			stop_tv()
			fire()
			assert.same({ on = { on = false }, dynamics = { duration = 3000 } }, put_for("tv_right").body)
		end)

		it("overrides whatever reached a streaming lamp's view: the Hue app, a group command, a switch (PB1, PB6, AC79)",
			function()
			start_tv()
			-- A change to a streaming lamp lands only in its view (AF10), and its event comes as any other.
			event(E.events.lamp_state({ tv_left = { brightness = "10" } }))            -- the Hue app
			event(E.events.lamp_state({ tv_left = { x = 0.5, y = 0.4 } }))              -- a zone light's command, its echo
			event(E.events.lamp_state({ tv_bar = { on = false } }))                      -- a Hue switch
			event(E.events.lamp_state({ tv_right = { on = true, brightness = "40" } }))  -- a Hue automation
			stop_tv()
			fire()
			for _, key in ipairs(E.tv_lamps) do
				assert.same(BEFORE[key], put_for(key).body, key)
			end
			assert.same({ { name = "Living Room TV", count = 5, how = "before" } }, restored)
		end)

		it("overrides a scene recalled during the stream on the lamps that streamed (PB14, AC81)", function()
			event(E.events.area_status("tv", "active"))
			event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "floor" }, "streaming"))
			-- The scene's recall lands in the view of each of its lamps; the bar never streamed.
			event(E.events.lamp_state({ tv_strip = { on = true, brightness = "50", x = 0.2, y = 0.3 },
				tv_left = { on = true, brightness = "50", mirek = 450 }, tv_bar = { brightness = "50" }, floor = { on = false } }))
			stop_tv()
			fire()
			assert.same(BEFORE.tv_strip, put_for("tv_strip").body)
			assert.same(BEFORE.tv_left, put_for("tv_left").body)
			assert.same(BEFORE.floor, put_for("floor").body)
			assert.is_nil(put_for("tv_bar"), "a lamp that did not stream keeps the scene")
		end)

		it("overrides a change the normal report itself carries: it reached the view while the lamp streamed", function()
			start_tv()
			event(E.events.area_status("tv", "inactive"))
			local c = decode(E.events.lamp_mode({ "tv_left" }, "normal"))[1]
			c.data[1].dimming = { brightness = 25 }
			lights_take(c)
			e:on_container(c)
			event(E.events.lamp_mode({ "tv_strip", "tv_right", "tv_bar", "floor" }, "normal"))
			fire()
			assert.same(BEFORE.tv_left, put_for("tv_left").body)
		end)

		it("leaves a lamp of the area that never streamed untouched (PB3)", function()
			event(E.events.area_status("tv", "active"))
			event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "floor" }, "streaming"))
			-- The bar was unreachable: it never streamed, and a command it obeyed stands.
			event(E.events.lamp_state({ tv_bar = { brightness = "90" } }))
			stop_tv()
			fire()
			assert.is_nil(put_for("tv_bar"))
			assert.equal(4, #puts)
			assert.is_nil(e:pre_sync(E.rids.tv_bar), "its held period ends all the same")
		end)

		it("drops the put-back of a lamp its view changed after it read normal: the change reached it (PB13 b, AC119)",
			function()
			start_tv()
			stop_tv()
			event(E.events.lamp_state({ tv_left = { on = false } }))  -- the Hue app as the sync ends
			event(E.events.lamp_state({ floor = { brightness = "70", mirek = 200 } }))  -- a motion sensor's scene then
			fire()
			assert.is_nil(put_for("tv_left"))
			assert.is_nil(put_for("floor"))
			assert.equal(3, #puts)
			assert.truthy(saw("changed after it left the sync: the change reached the lamp, which is not put back"))
			assert.is_nil(e:pre_sync(E.rids.tv_left), "its held period ends")
		end)

		it("drops the put-back of a lamp a Control4 command reached after it read normal (PB13 a, AC60, AC82)", function()
			start_tv()
			stop_tv()
			assert.is_false(e:asked(E.rids.tv_left, { on = false }), "Goodnight's off after the normal report: sent")
			assert.is_false(e:asked(E.rids.floor, nil), "a hold reaches the lamp too")
			assert.is_false(e:asked(E.rids.tv_bar, { scene = "5c3d2e1f-0000-4000-8000-00000000c001" }), "and a scene")
			fire()
			assert.is_nil(put_for("tv_left"))
			assert.is_nil(put_for("floor"))
			assert.is_nil(put_for("tv_bar"))
			assert.equal(2, #puts)
			assert.truthy(saw("a command reached it after it left the sync"))
		end)

		it("drops the put-back of a lamp whose light-queue PUT is pending or in flight at the restore (PB13)", function()
			local q = {}
			e = new_e({ queued = function(rid)
				local entry = q[rid]
				if entry then return entry.pending, entry.inflight end
			end })
			fetch()
			start_tv()
			stop_tv()
			q[E.rids.tv_left] = { pending = { brightness = 20 } }
			q[E.rids.tv_bar] = { inflight = { on = false } }
			fire()
			assert.is_nil(put_for("tv_left"))
			assert.is_nil(put_for("tv_bar"))
			assert.equal(3, #puts)
		end)

		it("puts the lamp back after the late echo of a command noted while it streamed (PB13)", function()
			start_tv()
			clock = clock + 60
			assert.is_true(e:asked(E.rids.tv_left, { brightness = 20 }, "group"),
				"a zone light's command, noted while it streams")
			assert.is_true(e:asked(E.rids.tv_bar, { scene = "5c3d2e1f-0000-4000-8000-00000000c001" }, "group"), "a recall")
			clock = clock + 1
			stop_tv()
			clock = clock + 1
			event(E.events.lamp_state({ tv_left = { brightness = "20" }, tv_bar = { brightness = "90" } }))  -- their echoes
			fire()
			assert.truthy(put_for("tv_left"), "the late echo reached only the view")
			assert.truthy(put_for("tv_bar"), "no recall in this ctx: the scene's lamp gets its put-back")
			assert.is_false(saw("changed after it left the sync"))
		end)

		it("drops the put-back for a view change PUT_SETTLE_S or more after the last note", function()
			start_tv()
			clock = clock + 60
			e:asked(E.rids.tv_left, { brightness = 20 }, "group")
			clock = clock + 1
			stop_tv()
			clock = clock + 2
			event(E.events.lamp_state({ tv_left = { brightness = "33" } }))
			fire()
			assert.is_nil(put_for("tv_left"))
		end)

		it("takes no Hue change after the normal report for the echo of a light command refused during the sync", function()
			start_tv()
			clock = clock + 60
			-- Refused at the device and the bridge, never sent to Hue: no echo can follow.
			assert.is_true(e:asked(E.rids.tv_left, { brightness = 20 }, "refused"))
			assert.is_true(e:asked(E.rids.floor, { on = false }))  -- a light command: only a group's echo counts
			clock = clock + 1
			stop_tv()
			event(E.events.lamp_state({ tv_left = { brightness = "33" }, floor = { brightness = "70" } }))  -- the Hue app
			fire()
			assert.is_nil(put_for("tv_left"), "the change reached the lamp: it stands (PB13 b)")
			assert.is_nil(put_for("floor"))
			assert.truthy(saw("changed after it left the sync: the change reached the lamp, which is not put back"))
		end)

		describe("with Hue's own end state (HUE_END_STATE, AM15)", function()
			before_each(function()
				entertainment.HUE_END_STATE = true
			end)

			after_each(function()
				entertainment.HUE_END_STATE = false
			end)

			it("overrides a change in the RESTORE_AFTER_S after the normal report: no one's word", function()
				start_tv()
				stop_tv()
				clock = clock + 2
				event(E.events.lamp_state({ tv_left = { brightness = "100" }, floor = { on = false } }))  -- Hue's end state
				fire()
				assert.same(BEFORE.tv_left, put_for("tv_left").body)
				assert.same(BEFORE.floor, put_for("floor").body)
			end)

			it("drops the put-back for a change after RESTORE_AFTER_S", function()
				start_tv()
				stop_tv()
				clock = clock + 3
				event(E.events.lamp_state({ floor = { on = false } }))
				fire()
				assert.is_nil(put_for("floor"))
				assert.equal(4, #puts)
			end)
		end)

		it("keeps a lamp shared with another area that still streams until that area stops too (PB8)", function()
			start_tv()
			event(E.events.area_status("office", "active"))
			event(E.events.lamp_mode({ "desk", "shelf" }, "streaming"))
			event(E.events.area_status("tv", "inactive"))
			event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar" }, "normal"))
			assert.same({ 12000 }, armed(), "the floor lamp streams for the Office: it does not hold the TV's restore")
			event(E.events.lamp_state({ floor = { brightness = "100" } }))  -- reached its view during its stream
			fire()
			assert.same(rids_of({ "tv_strip", "tv_left", "tv_right", "tv_bar" }), put_rids(), "not the floor lamp")
			assert.equal(45.5, e:pre_sync(E.rids.floor).brightness, "kept for the Office's put-back")
			event(E.events.area_status("office", "inactive"))
			event(E.events.lamp_mode(E.office_lamps, "normal"))
			fire()
			assert.same(BEFORE.floor, put_for("floor").body, "put back once, with the capture from the first area's start")
			assert.same(BEFORE.desk, put_for("desk").body)
			assert.same({ { name = "Living Room TV", count = 4, how = "before" },
				{ name = "Office", count = 3, how = "before" } }, restored)
			assert.is_nil(e:pre_sync(E.rids.floor))
		end)

		it("sends a streamed lamp with no model its capture, logged, and one with neither nothing (PB4)", function()
			start_tv()
			stop_tv()
			lights.models[E.rids.tv_left] = nil
			e.pre[E.rids.tv_bar] = nil
			lights.models[E.rids.tv_bar] = nil
			fire()
			assert.same(BEFORE.tv_left, put_for("tv_left").body)
			assert.truthy(saw("has no model at the put-back: its state from before the sync goes"))
			assert.is_nil(put_for("tv_bar"))
			assert.equal(4, #puts)
		end)

		it("drops the captures without a PUT when After A Sync Ends is As Hue decides (PB5)", function()
			after = "As Hue decides"
			start_tv()
			assert.truthy(e:pre_sync(E.rids.tv_left), "held while the stream runs")
			stop_tv()
			assert.same({}, armed(), "no restore waits")
			fire()
			assert.same({}, puts)
			assert.same({}, restored)
			assert.is_nil(e:pre_sync(E.rids.tv_left))
			assert.truthy(saw("After A Sync Ends is As Hue decides"))
		end)

		it("reads After A Sync Ends again when the timer fires", function()
			start_tv()
			stop_tv()
			after = "As Hue decides"
			fire()
			assert.same({}, puts)
			assert.is_nil(e:pre_sync(E.rids.tv_left))
		end)

		it("counts only the lamps put_back queued, and logs one whose PUT failed", function()
			e = new_e({ put_back = function(rid, body, done)
				puts[#puts + 1] = { rid = rid, body = body, done = done }
				return rid ~= E.rids.tv_left
			end })
			fetch()
			start_tv()
			stop_tv()
			fire()
			assert.equal(5, #puts)
			assert.same({ { name = "Living Room TV", count = 4, how = "before" } }, restored)
			put_for("tv_bar").done({ ok = false, err = "HTTP 503" })
			assert.truthy(saw("putting " .. E.rids.tv_bar .. " back after the sync failed: HTTP 503"))
		end)

		it("survives a put_back, an on_stream or a queued that raises", function()
			e = new_e({ put_back = function() error("boom") end, on_stream = function() error("bang") end,
				queued = function() error("bump") end })
			fetch()
			start_tv()
			stop_tv()
			fire()
			assert.same({}, restored)
			assert.truthy(saw("on_stream failed"))
			assert.truthy(saw("put_back failed for " .. E.rids.tv_left))
			assert.truthy(saw("queued failed"))
		end)

		it("stop() cancels the waiting restores", function()
			start_tv()
			stop_tv()
			assert.same({ 12000 }, armed())
			e:stop()
			assert.same({}, armed())
		end)

		it("holds a lamp that streams at the first fetch after a reload, and puts it back at its stop (PB10)", function()
			for _, key in ipairs(E.tv_lamps) do
				lights.models[E.rids[key]].streaming = true
			end
			lights.models[E.rids.tv_bar].streaming = false  -- reads normal at the first fetch
			lights.models[E.rids.tv_left].brightness = 12   -- changed during the sync before the reload, in the view
			e = new_e()
			answers[CONFIG_PATH] = configuration({ tv = "active" })
			fetch()
			assert.same({ "first_sight", true }, { e:pre_sync(E.rids.tv_left).source, e:pre_sync(E.rids.tv_left).streamed })
			assert.is_false(e:pre_sync(E.rids.tv_bar).streamed)
			stop_tv()
			fire()
			assert.same({ brightness = 12 }, put_for("tv_left").body.dimming, "the view at first sight: all that is known")
			assert.is_nil(put_for("tv_bar"), "a lamp that read normal at the first fetch is never put back")
		end)
	end)

	-- PB2 (rewritten 2026-12-05): one capture per held period, taken while the
	-- lamp still reads normal, never replaced, with what was on its way to the
	-- lamp at that moment laid over it (read (b)).
	describe("the capture (PB2)", function()
		local q

		before_each(function()
			q = {}
			e = new_e({ queued = function(rid)
				local entry = q[rid]
				if entry then return entry.pending, entry.inflight end
			end })
			fetch()
		end)

		it("is never replaced while the lamp streams: no fetch, no event, no echo (#598 fault 1)", function()
			start_tv()
			event(E.events.lamp_state({ tv_left = { brightness = "5" } }))
			lights.models[E.rids.tv_left].brightness = 7
			fetch()  -- a resync while the area streams
			e:sent(E.rids.tv_left, { dimming = { brightness = 9 } })
			e:lamp_changed(E.rids.tv_left, { "brightness" })
			assert.equal(60, e:pre_sync(E.rids.tv_left).brightness)
			stop_tv()
			fire()
			assert.same(BEFORE.tv_left, put_for("tv_left").body)
		end)

		it("takes a Control4 PUT still queued or in flight when the area goes active, the pending one last (AC116)",
			function()
			q[E.rids.tv_left] = { inflight = { brightness = 20, mirek = 250 }, pending = { brightness = 25 } }
			q[E.rids.tv_bar] = { pending = { on = false } }
			q[E.rids.floor] = { pending = { dim = "up", rate = 5000 } }
			start_tv()
			q = {}
			stop_tv()
			fire()
			assert.same(faded({ on = { on = true }, dimming = { brightness = 25 }, color_temperature = { mirek = 250 } }),
				put_for("tv_left").body, "the Watch scene's dim, the room as the scene left it")
			assert.same(faded({ on = { on = false } }), put_for("tv_bar").body)
			assert.same(BEFORE.floor, put_for("floor").body, "a relative dim's end is unknown: nothing over the view")
		end)

		it("takes a PUT answered less than PUT_SETTLE_S ago without its echo: the last sync's put-back (AC118)", function()
			assert.is_true(e:sent(E.rids.floor, { dimming = { brightness = 5 } }))
			clock = clock + 3
			assert.is_true(e:sent(E.rids.tv_left, { on = { on = true }, dimming = { brightness = 15 },
				dynamics = { duration = 3000 } }))
			assert.is_true(e:sent(E.rids.tv_bar, { dimming = { brightness = 70 } }))
			assert.is_false(e:sent(E.rids.tv_left, {}), "nothing to record")
			assert.is_false(e:sent("a/b", { dimming = { brightness = 1 } }))
			e:lamp_changed(E.rids.tv_bar, { "brightness" })  -- its echo: the view has it now
			start_tv()
			assert.equal(15, e:pre_sync(E.rids.tv_left).brightness)
			assert.equal(30, e:pre_sync(E.rids.tv_bar).brightness, "echoed: the view")
			assert.equal(45.5, e:pre_sync(E.rids.floor).brightness, "older than PUT_SETTLE_S: the view")
		end)

		it("takes the last put-back still queued when a new sync starts within seconds, not a stale view (AC118)",
			function()
			start_tv()
			stop_tv()
			fire()
			-- The put-backs sit in the light queue; the view lags behind them.
			q[E.rids.tv_left] = { inflight = { on = true, brightness = 60, mirek = 370, rate = 3000 } }
			q[E.rids.tv_right] = { pending = { on = false, rate = 3000 } }
			lights.models[E.rids.tv_left].brightness = 99
			lights.models[E.rids.tv_right].on = true
			start_tv()
			assert.equal(60, e:pre_sync(E.rids.tv_left).brightness)
			assert.is_false(e:pre_sync(E.rids.tv_right).on)
		end)

		it("takes the fields noted for a lamp no sync holds, for PUT_SETTLE_S, until its echo (PB2 b)", function()
			assert.is_false(e:asked(E.rids.tv_bar, { brightness = 12 }), "not held: on its way to the lamp")
			assert.is_false(e:asked(E.rids.floor, { brightness = 20 }))
			clock = clock + 3
			assert.is_false(e:asked(E.rids.tv_left, { on = true, brightness = 35 }))
			assert.is_false(e:asked(E.rids.tv_right, { on = true, brightness = 50 }))
			assert.is_false(e:asked(E.rids.tv_strip, { scene = "5c3d2e1f-0000-4000-8000-00000000c001" }), "no fields")
			assert.is_false(e:asked(E.rids.floor, { brightness = 25 }))
			e:lamp_changed(E.rids.floor, { "brightness" })  -- its echo
			start_tv()
			assert.equal(35, e:pre_sync(E.rids.tv_left).brightness)
			assert.same({ true, 50 }, { e:pre_sync(E.rids.tv_right).on, e:pre_sync(E.rids.tv_right).brightness })
			assert.equal(30, e:pre_sync(E.rids.tv_bar).brightness, "older than PUT_SETTLE_S: the view")
			assert.equal(80, e:pre_sync(E.rids.tv_strip).brightness)
			assert.equal(45.5, e:pre_sync(E.rids.floor).brightness, "echoed: the view")
		end)

		it("takes nothing of a command refused before it reached Hue: it is not on its way", function()
			assert.is_false(e:asked(E.rids.tv_left, { brightness = 12 }, "refused"))
			start_tv()
			assert.equal(60, e:pre_sync(E.rids.tv_left).brightness)
		end)

		it("drops the view's gradient and effect when a colour was on its way", function()
			local strip = lights.models[E.rids.tv_strip]
			strip.gradient, strip.gradient_mode = { { x = 0.1, y = 0.2 }, { x = 0.5, y = 0.4 } }, "interpolated_palette"
			strip.effect = "candle"
			q[E.rids.tv_strip] = { pending = { x = 0.4, y = 0.4 } }
			start_tv()
			local pre = e:pre_sync(E.rids.tv_strip)
			assert.same({ 0.4, 0.4, "xy" }, { pre.x, pre.y, pre.color_mode })
			assert.is_nil(pre.gradient)
			assert.is_nil(pre.effect)
		end)

		-- AC118 with N2: the last put-back of a gradient lamp, still on its way
		-- when a new sync starts, carries the lamp's points and effect; they are
		-- the capture's, not dropped for the put-back's own colour.
		describe("a put-back of a gradient lamp on its way (AC118, N2)", function()
			local POINTS = { { x = 0.1, y = 0.2 }, { x = 0.5, y = 0.4 } }
			local BODY_POINTS = { { color = { xy = { x = 0.1, y = 0.2 } } }, { color = { xy = { x = 0.5, y = 0.4 } } } }
			local PUT_BACK = { on = { on = true }, dimming = { brightness = 80 }, color = { xy = { x = 0.3127, y = 0.329 } },
				gradient = { points = BODY_POINTS, mode = "interpolated_palette" }, effects = { effect = "candle" },
				dynamics = { duration = 3000 } }

			before_each(function()
				-- The view lags: the TV's last frame, one colour, no effect.
				local strip = lights.models[E.rids.tv_strip]
				strip.gradient, strip.gradient_mode, strip.effect = { { x = 0.6, y = 0.3 } }, "random_pixelated", "no_effect"
				strip.x, strip.y = 0.6, 0.3
			end)

			local function assert_points(how)
				local pre = e:pre_sync(E.rids.tv_strip)
				assert.same({ 0.3127, 0.329, "xy" }, { pre.x, pre.y, pre.color_mode }, how)
				assert.same(POINTS, pre.gradient, how)
				assert.same({ "interpolated_palette", "candle" }, { pre.gradient_mode, pre.effect }, how)
			end

			it("keeps them from a put-back answered without its echo", function()
				e:sending(E.rids.tv_strip, PUT_BACK)
				assert.is_true(e:sent(E.rids.tv_strip, PUT_BACK))
				start_tv()
				assert_points("answered")
				stop_tv()
				fire()
				assert.same(PUT_BACK, put_for("tv_strip").body, "the next put-back flattens nothing")
			end)

			it("keeps them from a put-back in flight", function()
				e:sending(E.rids.tv_strip, PUT_BACK)
				q[E.rids.tv_strip] = { inflight = { on = true, brightness = 80, x = 0.3127, y = 0.329, rate = 3000 } }
				start_tv()
				assert_points("in flight")
			end)

			it("keeps them from a put-back still queued, its extra beside the queue's fields", function()
				q[E.rids.tv_strip] = { pending = { on = true, brightness = 80, x = 0.3127, y = 0.329, rate = 3000,
					extra = { gradient = PUT_BACK.gradient, effects = PUT_BACK.effects } } }
				start_tv()
				assert_points("queued")
			end)

			it("drops them for a colour asked after the put-back went", function()
				e:sending(E.rids.tv_strip, PUT_BACK)
				e:sent(E.rids.tv_strip, PUT_BACK)
				q[E.rids.tv_strip] = { pending = { x = 0.4, y = 0.4 } }
				start_tv()
				local pre = e:pre_sync(E.rids.tv_strip)
				assert.same({ 0.4, 0.4 }, { pre.x, pre.y })
				assert.is_nil(pre.gradient)
				assert.is_nil(pre.effect)
			end)
		end)

		-- PB2 (b): what is on its way is laid over the view in the order it went to
		-- Hue: a light PUT where it went out, not where its answer came.
		describe("the order of what is on its way", function()
			it("lays a group command noted after a light PUT went out over that PUT, answered or in flight", function()
				-- A Watch scene: the lamp to 50 %, then its zone light to 20 % while the PUT is out.
				e:sending(E.rids.tv_left, { dimming = { brightness = 50 } })
				e:asked(E.rids.tv_left, { brightness = 20 }, "group")
				assert.is_true(e:sent(E.rids.tv_left, { dimming = { brightness = 50 } }))
				e:sending(E.rids.tv_bar, { dimming = { brightness = 50 } })
				q[E.rids.tv_bar] = { inflight = { brightness = 50 } }
				e:asked(E.rids.tv_bar, { brightness = 20 }, "group")
				start_tv()
				assert.equal(20, e:pre_sync(E.rids.tv_left).brightness, "answered after the zone's note: the zone's 20 %")
				assert.equal(20, e:pre_sync(E.rids.tv_bar).brightness, "in flight before the zone's note")
			end)

			it("lays a light PUT that went out after a group command over it", function()
				e:asked(E.rids.tv_left, { brightness = 20 }, "group")
				e:sending(E.rids.tv_left, { dimming = { brightness = 50 } })
				e:sent(E.rids.tv_left, { dimming = { brightness = 50 } })
				e:asked(E.rids.tv_bar, { brightness = 20 }, "group")
				e:sending(E.rids.tv_bar, { dimming = { brightness = 50 } })
				q[E.rids.tv_bar] = { inflight = { brightness = 50 } }
				start_tv()
				assert.equal(50, e:pre_sync(E.rids.tv_left).brightness)
				assert.equal(50, e:pre_sync(E.rids.tv_bar).brightness)
			end)

			it("lays an answer or a PUT in flight with no record of its going out after the notes, and a failed one not",
				function()
				e:asked(E.rids.tv_left, { brightness = 20 }, "group")
				assert.is_true(e:sent(E.rids.tv_left, { dimming = { brightness = 50 } }))
				e:asked(E.rids.tv_bar, { brightness = 20 }, "group")
				q[E.rids.tv_bar] = { inflight = { brightness = 50 } }
				-- The floor lamp's PUT went out and failed: no answer, nothing in flight.
				e:sending(E.rids.floor, { dimming = { brightness = 5 } })
				start_tv()
				assert.equal(50, e:pre_sync(E.rids.tv_left).brightness)
				assert.equal(50, e:pre_sync(E.rids.tv_bar).brightness)
				assert.equal(45.5, e:pre_sync(E.rids.floor).brightness, "the view")
			end)

			it("survives a sending with no lamp or no body", function()
				assert.is_false(e:sending(nil, { dimming = { brightness = 5 } }))
				assert.is_false(e:sending("a/b", { dimming = { brightness = 5 } }))
				assert.is_true(e:sending(E.rids.floor, nil))
				start_tv()
				assert.equal(45.5, e:pre_sync(E.rids.floor).brightness)
			end)
		end)

		it("takes nothing of a command in the second between the area's status and the lamp's report (AC117)", function()
			event(E.events.area_status("tv", "active"))
			assert.is_false(e:asked(E.rids.tv_left, { brightness = 10 }), "held, before its own streaming report: nothing")
			event(E.events.lamp_state({ tv_left = { brightness = "10" } }))  -- the lamp obeyed it
			event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			stop_tv()
			fire()
			assert.same(BEFORE.tv_left, put_for("tv_left").body, "overridden at the end like any change during the sync")
		end)
	end)

	-- PB11 (R8, rewritten 2026-12-05): a Control4 command for a held lamp that
	-- comes at most LATE_COMMAND_S before its area's stop, or after the stop
	-- while the lamp still reads as syncing, is its state after the sync, merged
	-- over the capture and sent with the fade.
	describe("the late window (PB11, R8)", function()
		local SCENE = "5c3d2e1f-0000-4000-8000-00000000c001"
		local recalls

		before_each(function()
			recalls = {}
			e = new_e({ recall = function(scene)
				recalls[#recalls + 1] = scene
				return true
			end })
			fetch()
			start_tv()
			clock = clock + 60  -- the film
		end)

		it("merges a command noted 5 s before the stop: a Goodnight's off fades the lamp out (AC60)", function()
			assert.is_true(e:asked(E.rids.tv_left, { on = false }))
			clock = clock + 5
			stop_tv()
			fire()
			assert.same(faded({ on = { on = false } }), put_for("tv_left").body)
			assert.same(BEFORE.tv_bar, put_for("tv_bar").body, "a lamp nothing was asked of in the window")
			assert.same({ { name = "Living Room TV", count = 5, how = "mixed" } }, restored)
			assert.truthy(saw("(5 lamps, their state from before the sync, or the command given as it ended)"))
		end)

		it("drops a command noted more than LATE_COMMAND_S before the stop (AC61, AC123)", function()
			e:asked(E.rids.tv_left, { on = false })
			clock = clock + 11
			stop_tv()
			fire()
			assert.same(BEFORE.tv_left, put_for("tv_left").body)
			assert.same({ { name = "Living Room TV", count = 5, how = "before" } }, restored)
		end)

		it("merges a command noted after the stop while the lamp still reads as syncing", function()
			event(E.events.area_status("tv", "inactive"))
			clock = clock + 1
			assert.is_true(e:asked(E.rids.tv_left, { brightness = 0 }))
			event(E.events.lamp_mode(E.tv_lamps, "normal"))
			fire()
			assert.same(faded({ on = { on = false } }), put_for("tv_left").body)
		end)

		it("merges several in the order given, field by field, over the capture", function()
			e:asked(E.rids.tv_left, { brightness = 0 })
			e:asked(E.rids.tv_left, { on = true })
			e:asked(E.rids.tv_left, { x = 0.3, y = 0.3 })
			e:asked(E.rids.tv_bar, { brightness = 70 })
			e:asked(E.rids.tv_bar, { mirek = 300 })
			stop_tv()
			fire()
			assert.same(faded({ on = { on = true }, dimming = { brightness = 60 }, color = { xy = { x = 0.3, y = 0.3 } } }),
				put_for("tv_left").body, "on again at the capture's level, with the late colour")
			assert.same(faded({ on = { on = true }, dimming = { brightness = 70 }, color_temperature = { mirek = 300 } }),
				put_for("tv_bar").body)
		end)

		it("says the command given as the sync ended when every lamp got one", function()
			for _, key in ipairs(E.tv_lamps) do
				e:asked(E.rids[key], { brightness = 10 })
			end
			stop_tv()
			fire()
			assert.same({ { name = "Living Room TV", count = 5, how = "late" } }, restored)
			assert.truthy(saw("Lights put back after the sync: Living Room TV (5 lamps, the command given as the sync ended)"))
		end)

		it("recalls a scene again after the stream when it is a lamp's latest late command, with no put-back (AC81)",
			function()
			e:asked(E.rids.tv_left, { brightness = 10 })
			e:asked(E.rids.tv_left, { scene = SCENE })
			e:asked(E.rids.floor, { scene = SCENE })
			e:asked(E.rids.tv_bar, { scene = SCENE })
			e:asked(E.rids.tv_bar, { brightness = 15 })  -- a later command wins over the scene
			stop_tv()
			fire()
			assert.same({ SCENE }, recalls, "once for all its lamps")
			assert.is_nil(put_for("tv_left"))
			assert.is_nil(put_for("floor"))
			assert.same(faded({ on = { on = true }, dimming = { brightness = 15 }, color = { xy = { x = 0.6, y = 0.35 } } }),
				put_for("tv_bar").body)
			assert.equal(3, #puts)
			assert.same({ { name = "Living Room TV", count = 5, how = "mixed" } }, restored)
		end)

		it("sends a scene's lamps their put-back when the recall cannot go: no ctx.recall, or one that raises", function()
			for _, recall in ipairs({ false, function() error("no scenes") end }) do
				puts, restored = {}, {}
				e = new_e({ recall = recall or nil })
				fetch()
				start_tv()
				e:asked(E.rids.tv_left, { scene = SCENE })
				stop_tv()
				fire()
				assert.same(BEFORE.tv_left, put_for("tv_left").body)
				assert.equal(5, #puts)
			end
			assert.truthy(saw("recall failed"))
		end)

		it("carries no hold: a nil word or a hold's stop keeps only the time (AC93)", function()
			assert.is_true(e:asked(E.rids.tv_left, nil))
			assert.is_true(e:asked(E.rids.tv_bar, { dim = "stop", level = 12 }))
			assert.is_true(e:asked(E.rids.floor, { dim = "up", rate = 5000 }))
			stop_tv()
			fire()
			assert.same(BEFORE.tv_left, put_for("tv_left").body)
			assert.same(BEFORE.tv_bar, put_for("tv_bar").body)
			assert.same(BEFORE.floor, put_for("floor").body)
			assert.same({ { name = "Living Room TV", count = 5, how = "before" } }, restored)
		end)

		it("merges nothing with LATE_COMMAND_S = 0, the strict reading", function()
			entertainment.LATE_COMMAND_S = 0
			e:asked(E.rids.tv_left, { on = false })
			event(E.events.area_status("tv", "inactive"))
			e:asked(E.rids.tv_bar, { on = false })
			event(E.events.lamp_mode(E.tv_lamps, "normal"))
			fire()
			assert.same(BEFORE.tv_left, put_for("tv_left").body)
			assert.same(BEFORE.tv_bar, put_for("tv_bar").body)
		end)

		it("keeps at most LATE_KEEP notes a lamp, the oldest dropped", function()
			e:asked(E.rids.tv_left, { x = 0.1, y = 0.1 })  -- the oldest, dropped
			for i = 1, entertainment.LATE_KEEP do
				e:asked(E.rids.tv_left, { brightness = i })
			end
			stop_tv()
			fire()
			assert.same(faded({ on = { on = true }, dimming = { brightness = 16 }, color_temperature = { mirek = 370 } }),
				put_for("tv_left").body, "the colour fell out with the oldest note")
		end)

		it("ignores a word for a rid that is none, and a lamp no sync holds is no late command", function()
			assert.is_false(e:asked("a/b", { on = false }))
			assert.is_false(e:asked(nil, { on = false }))
			assert.is_false(e:asked(E.rids.desk, { on = false }))
			stop_tv()
			fire()
			assert.is_nil(put_for("desk"))
		end)

		it("sends nothing under As Hue decides, late commands included (PB5, AC58)", function()
			after = "As Hue decides"
			e:asked(E.rids.tv_left, { on = false })
			stop_tv()
			fire()
			assert.same({}, puts)
			assert.same({}, recalls)
		end)

		it("e:body gives what the restore would send now, the late commands so far merged", function()
			e:asked(E.rids.tv_left, { brightness = 20 })
			assert.same(faded({ on = { on = true }, dimming = { brightness = 20 }, color_temperature = { mirek = 370 } }),
				(e:body(E.rids.tv_left)))
			assert.same(BEFORE.tv_bar, (e:body(E.rids.tv_bar)))
			assert.is_nil(e:body(E.rids.desk), "no capture")
			assert.is_nil(e:body(nil))
		end)
	end)

	-- PB3, N2: a gradient lamp's points and an effect, from the capture.
	describe("a gradient lamp or an effect (PB3, N2)", function()
		local POINTS = { { x = 0.1, y = 0.2 }, { x = 0.5, y = 0.4 }, { x = 0.3, y = 0.3 } }

		local function body_points()
			local out = {}
			for i, p in ipairs(POINTS) do
				out[i] = { color = { xy = { x = p.x, y = p.y } } }
			end
			return out
		end

		before_each(function()
			local strip = lights.models[E.rids.tv_strip]
			strip.gradient, strip.gradient_mode = copy(POINTS), "interpolated_palette"
			lights.models[E.rids.tv_bar].effect = "candle"
			lights.models[E.rids.tv_left].effect = "no_effect"
			fetch()
		end)

		it("sends the capture's points and effect with the fade, whatever reached the view during the sync", function()
			start_tv()
			event(E.events.lamp_state({ tv_strip = { brightness = "40", x = 0.6, y = 0.3 } }))  -- the Hue app
			lights.models[E.rids.tv_strip].gradient = { { x = 0.2, y = 0.2 } }
			lights.models[E.rids.tv_bar].effect = "fire"
			stop_tv()
			fire()
			assert.same({ on = { on = true }, dimming = { brightness = 80 }, color = { xy = { x = 0.3127, y = 0.329 } },
				gradient = { points = body_points(), mode = "interpolated_palette" }, dynamics = { duration = 3000 } },
				put_for("tv_strip").body)
			assert.same({ on = { on = true }, dimming = { brightness = 30 }, color = { xy = { x = 0.6, y = 0.35 } },
				effects = { effect = "candle" }, dynamics = { duration = 3000 } }, put_for("tv_bar").body)
			assert.is_nil(put_for("tv_left").body.effects, "no effect runs: none is sent")
			assert.equal("before", restored[1].how)
		end)

		it("drops them for a late command's colour, keeps them for a late level (PB11)", function()
			start_tv()
			e:asked(E.rids.tv_strip, { x = 0.6, y = 0.3 })
			e:asked(E.rids.tv_bar, { brightness = 40 })
			stop_tv()
			fire()
			assert.same(faded({ on = { on = true }, dimming = { brightness = 80 }, color = { xy = { x = 0.6, y = 0.3 } } }),
				put_for("tv_strip").body)
			assert.same({ effect = "candle" }, put_for("tv_bar").body.effects)
			assert.same({ brightness = 40 }, put_for("tv_bar").body.dimming)
		end)

		it("sends nothing of them with an off", function()
			start_tv()
			e:asked(E.rids.tv_bar, { on = false })
			stop_tv()
			fire()
			assert.same(faded({ on = { on = false } }), put_for("tv_bar").body)
		end)
	end)

	describe("state_body()", function()
		local body

		before_each(function()
			body = entertainment.state_body
		end)

		it("is a bare off for an off state, whatever else it carries", function()
			assert.same({ on = { on = false } }, body({ on = false, brightness = 40, color_mode = "xy", x = 0.2, y = 0.2 },
				nil, { gradient = { { x = 0.1, y = 0.1 } }, effect = "candle" }))
		end)

		it("carries on, the brightness and the colour of its mode", function()
			assert.same({ on = { on = true }, dimming = { brightness = 40 }, color = { xy = { x = 0.2, y = 0.25 } } },
				body({ on = true, brightness = 40, color_mode = "xy", x = 0.2, y = 0.25, mirek = 300 }))
			assert.same({ on = { on = true }, dimming = { brightness = 40 }, color_temperature = { mirek = 300 } },
				body({ on = true, brightness = 40, color_mode = "ct", x = 0.2, y = 0.25, mirek = 300 }))
			assert.same({ on = { on = true } }, body({ on = true }), "an on/off lamp")
		end)

		it("passes every number through common/num: clamped, whole mirek within the lamp's range, no infinity", function()
			assert.same({ on = { on = true }, dimming = { brightness = 100 }, color = { xy = { x = 1, y = 0 } } },
				body({ on = true, brightness = 150, color_mode = "xy", x = 1.5, y = -0.2 }))
			assert.same({ on = { on = true }, color_temperature = { mirek = 454 } },
				body({ on = true, brightness = math.huge, color_mode = "ct", mirek = 480.4 }, { mirek_min = 153,
					mirek_max = 454 }))
			assert.same({ mirek = 301 }, body({ on = true, color_mode = "ct", mirek = 300.6 }).color_temperature)
			assert.same({ on = { on = true } }, body({ on = true, brightness = 0 / 0, color_mode = "xy", x = 0 / 0, y = 0.3 }))
		end)

		it("carries a gradient's points and mode and an effect that runs, from extras (N2)", function()
			local b = body({ on = true, brightness = 40 }, nil, { gradient = { { x = 0.1, y = 1.4 }, { x = 0.2, y = 0.3 } },
				gradient_mode = "random_pixelated", effect = "candle" })
			assert.same({ points = { { color = { xy = { x = 0.1, y = 1 } } }, { color = { xy = { x = 0.2, y = 0.3 } } } },
				mode = "random_pixelated" }, b.gradient)
			assert.same({ effect = "candle" }, b.effects)
			b = body({ on = true }, nil, { gradient = { { x = 0 / 0, y = 0.1 } }, effect = "no_effect" })
			assert.same({ on = { on = true } }, b, "a point that is no number drops the gradient; no effect runs")
		end)

		it("adds dynamics.duration to an on and an off body when given one (PB3, the fade)", function()
			assert.same({ on = { on = false }, dynamics = { duration = 3000 } }, body({ on = false }, nil, nil, 3000))
			assert.same({ on = { on = true }, dimming = { brightness = 40 }, dynamics = { duration = 3000 } },
				body({ on = true, brightness = 40 }, nil, nil, 3000))
			assert.same({ on = { on = true }, dynamics = { duration = 6000000 } }, body({ on = true }, nil, nil, 1e9),
				"within Hue's ceiling (#430 D20)")
			assert.same({ on = { on = true }, dynamics = { duration = 1501 } }, body({ on = true }, nil, nil, 1500.6))
			for _, none in ipairs({ 0, -5, 0 / 0, "x" }) do
				assert.same({ on = { on = true } }, body({ on = true }, nil, nil, none), tostring(none))
			end
		end)

		it("is nil without a known on state", function()
			assert.is_nil(body({ brightness = 40 }))
			assert.is_nil(body(nil))
		end)
	end)

	describe("the row and areas()", function()
		it("reads None without areas", function()
			assert.equal("None", e:row())
			answers[CONFIG_PATH] = E.no_areas
			fetch()
			assert.equal("None", e:row())
		end)

		it("reads as the contract's example while the TV area syncs", function()
			fetch()
			assert.equal("Living Room TV (5 lamps) | Office (3 lamps)", e:row())
			event(E.events.area_status("tv", "active"))
			assert.equal("Living Room TV (5 lamps, syncing: another app) | Office (3 lamps)", e:row())
		end)

		it("sorts the areas by name, whatever their case, and says 1 lamp", function()
			fetch()
			event(E.events.desk_add)
			local item = items('{"data":[' .. E.desk_area .. ']}')[1]
			item.id, item.metadata.name = "6a7b8c9d-0000-4000-8000-0000000ea008", "attic"
			e:on_container({ type = "add", data = { item } })
			assert.equal("attic (1 lamp) | Desk (1 lamp) | Living Room TV (5 lamps) | Office (3 lamps)", e:row())
			local areas = e:areas()
			assert.same({ "attic", "Desk", "Living Room TV", "Office" },
				{ areas[1].name, areas[2].name, areas[3].name, areas[4].name })
			assert.is_false(areas[3].streaming)
		end)

		it("is capped by rows.ROW_MAX: the areas that fit, then how many more", function()
			local data = {}
			for i = 1, 40 do
				data[i] = { id = string.format("ea-%02d", i), type = "entertainment_configuration",
					metadata = { name = string.format("Area %02d", i) }, status = "inactive" }
			end
			e:on_container({ type = "add", data = data })
			local row = e:row()
			assert.is_true(#row <= rows.ROW_MAX, #row .. " bytes")
			local shown = select(2, row:gsub("%(0 lamps%)", ""))
			local more = tonumber(row:match(" | %+(%d+) more$"))
			assert.truthy(more, row)
			assert.equal(40, shown + more)
			assert.equal("Area 01 (0 lamps) | Area 02", row:sub(1, 27))
		end)

		it("cuts a first area too long for the row on its own, before a character", function()
			e:on_container({ type = "add", data = { { id = "ea-1", type = "entertainment_configuration",
				metadata = { name = ("€"):rep(100) } } } })
			local row = e:row()
			assert.is_true(#row <= rows.ROW_MAX)
			assert.equal("...", row:sub(-3))
			assert.truthy(row:sub(1, -4):match("^[\226\130\172]+$") and (#row - 3) % 3 == 0, "whole characters only")
			e:on_container({ type = "add", data = { { id = "ea-2", type = "entertainment_configuration",
				metadata = { name = "Office" } } } })
			assert.equal("Office (0 lamps) | +1 more", e:row(), "a later area too long is counted")
		end)
	end)

	-- 2.0 beta stage 2 (#534): docs/hdmi-sync-stage2-design.md §6, contracts
	-- C7. The bound sync box names itself through label_for(area id).
	describe("the stream label with label_for", function()
		local asked, names

		local function label_for(id)
			asked[#asked + 1] = id
			return names[id]
		end

		before_each(function()
			asked, names = {}, { [E.area_rids.tv] = "Living Room Sync Box" }
			e = new_e({ label_for = label_for })
			fetch()
		end)

		local function asked_for(id)
			for _, a in ipairs(asked) do
				if a == id then
					return true
				end
			end
			return false
		end

		it("names the bound box for the area's lamps and in the row, asking by the area's id", function()
			start_tv()
			assert.equal("Living Room Sync Box", e:stream_label(E.rids.tv_left))
			assert.equal("Living Room Sync Box", e:stream_label(E.rids.floor), "a lamp of two areas, one of them active")
			assert.equal("Living Room TV (5 lamps, syncing: Living Room Sync Box) | Office (3 lamps)", e:row())
			assert.is_true(asked_for(E.area_rids.tv))
			assert.is_false(asked_for(E.area_rids.office), "an area that does not stream is never asked about")
			assert.is_true(saw("Living Room TV started syncing (Living Room Sync Box)"), "the start's log line too")
		end)

		it("says another app when label_for gives no name, an empty or blank one, or no text", function()
			start_tv()
			for _, answer in ipairs({ false, "", "   ", 42, {} }) do
				names[E.area_rids.tv] = answer
				assert.equal("another app", e:stream_label(E.rids.tv_left), tostring(answer))
				assert.equal("Living Room TV (5 lamps, syncing: another app) | Office (3 lamps)", e:row())
			end
			names[E.area_rids.tv] = nil
			assert.equal("another app", e:stream_label(E.rids.tv_left))
		end)

		it("says another app, with one warning, when label_for raises", function()
			e = new_e({ label_for = function() error("boom") end })
			fetch()
			start_tv()
			assert.equal("another app", e:stream_label(E.rids.tv_left))
			assert.equal("Living Room TV (5 lamps, syncing: another app) | Office (3 lamps)", e:row())
			assert.is_true(saw("label_for failed"))
		end)

		it("is read at every call: a box that leaves turns the label back to another app", function()
			start_tv()
			assert.equal("Living Room Sync Box", e:stream_label(E.rids.tv_left))
			names[E.area_rids.tv] = nil
			assert.equal("another app", e:stream_label(E.rids.tv_left))
		end)

		it("says another app for a streaming lamp no active area holds", function()
			names[E.area_rids.office] = "Office Box"
			event(E.events.lamp_mode({ "desk" }, "streaming"))
			assert.equal("another app", e:stream_label(E.rids.desk), "the Office area is not active")
			assert.is_nil(e:stream_label(E.rids.shelf), "a lamp that does not stream has no label")
		end)

		it("takes the label through util.display_name: no control characters, no blanks around", function()
			names[E.area_rids.tv] = "  Den\nBox\27  "
			start_tv()
			assert.equal("DenBox", e:stream_label(E.rids.tv_left))
			assert.equal("DenBox", e:area_label({ id = E.area_rids.tv }))
			assert.equal("another app", e:area_label({}), "an area without an id")
			assert.equal("another app", e:area_label(nil))
		end)

		it("says another app everywhere without label_for, as in stage 1", function()
			e = new_e()
			fetch()
			start_tv()
			assert.equal("another app", e:stream_label(E.rids.tv_left))
			assert.equal("another app", e:area_label({ id = E.area_rids.tv }))
		end)
	end)

	-- 2.0 beta 5 (#586, docs/syncbox-resync-design.md §7.5): a sync box that keeps
	-- Control4's intent rides out an HDMI resync, so the stopped area is "kept"
	-- for at most KEEP_CAP_S: no put-back, the label holds, and the lamps keep
	-- reading as streaming (bridge/lights.lua's part, stood in for below).
	describe("the keep window (#586)", function()
		local keeps, handed, held, label_asks

		-- The tv area's keep as the bound box says it (ctx.keeping), by area id.
		local function keep(area_key, on)
			keeps[E.area_rids[area_key]] = on
		end

		-- bridge/lights.lua's part (hold_stream, release_stream): a lamp that
		-- streamed and now reads normal while e:keeps_lamp holds it keeps
		-- `streaming` true; a report of streaming ends the hold.
		local function lights_take_held(container)
			for _, item in ipairs(container.data) do
				local model = item.type == "light" and lights.models[item.id] or nil
				if model then
					local before = copy(model)
					local changed = hue_model.update(model, item)
					e:lamp_changed(item.id, changed)
					if model.streaming == false and before.streaming == true and e:keeps_lamp(item.id, true) then
						model.streaming = true
						held[item.id] = true
					elseif item.mode == "streaming" then
						held[item.id] = nil
					end
					if model.streaming ~= before.streaming then
						e:lamp_mode(item.id, model.streaming, before)
					end
				end
			end
			e:settle()
		end

		local function kevent(text)
			for _, container in ipairs(decode(text)) do
				lights_take_held(container)
				e:on_container(container)
			end
		end

		local function kstart()
			kevent(E.events.area_status("tv", "active"))
			kevent(E.events.lamp_mode(E.tv_lamps, "streaming"))
		end

		local function kstop()
			kevent(E.events.area_status("tv", "inactive"))
			kevent(E.events.lamp_mode(E.tv_lamps, "normal"))
		end

		-- The timer armed for `ms`, fired by itself (fire() would fire every one).
		local function fire_ms(ms)
			for _, t in ipairs(timers) do
				if t.active and t.ms == ms then
					t.active = false
					t.fn()
					return true
				end
			end
			return false
		end

		local function sorted(keys)
			local out = rids_of(keys)
			table.sort(out)
			return out
		end

		before_each(function()
			keeps, clock, handed, held, label_asks = {}, 1000, {}, {}, 0
			lights.release_stream = function(_, rids)
				handed[#handed + 1] = rids
				for _, rid in ipairs(rids) do
					local model = lights.models[rid]
					if held[rid] and model and model.streaming == true and not e:keeps_lamp(rid) then
						held[rid] = nil
						local before = copy(model)
						model.streaming = false
						e:lamp_mode(rid, false, before)
					end
				end
			end
			e = new_e({
				keeping = function(id) return keeps[id] == true end,
				now = function() return clock end,
				-- A bound box names both areas, so their put-backs wait RESTORE_AFTER_S (PB3b).
				label_for = function(id)
					label_asks = label_asks + 1
					return (id == E.area_rids.tv or id == E.area_rids.office) and "Living Room Sync Box" or nil
				end,
			})
			fetch()
		end)

		it("has the cap the contract names: the guard's hold plus 5 seconds", function()
			assert.equal(25, entertainment.KEEP_CAP_S)
		end)

		it("holds the put-back, the lamps and the label while a box keeps the area that stopped", function()
			kstart()
			keep("tv", true)
			kevent(E.events.area_status("tv", "inactive"))
			assert.is_true(e:kept(E.area_rids.tv))
			assert.same({ 25000 }, armed(), "the cap's timer, no restore")
			kevent(E.events.lamp_mode(E.tv_lamps, "normal"))
			assert.same({ 25000 }, armed(), "the lamps read normal: still no restore")
			for _, key in ipairs(E.tv_lamps) do
				assert.is_true(e:is_streaming(E.rids[key]), "held: " .. key)
				assert.is_true(e:keeps_lamp(E.rids[key]), key)
				assert.equal("Living Room Sync Box", e:stream_label(E.rids[key]), "the box's name, not another app: " .. key)
			end
			assert.is_false(e:keeps_lamp(E.rids.desk), "a lamp of the Office area only")
			assert.same({}, puts)
			assert.same({}, handed)
			fire_ms(3000)
			assert.same({}, puts, "nothing was armed at 3 s")
			assert.is_true(saw("Living Room TV is kept"))
		end)

		it("is kept only after a stop it saw, while the area is on the list and inactive", function()
			keep("tv", true)
			assert.is_false(e:kept(E.area_rids.tv), "inactive since load: no stop seen")
			assert.is_false(e:keeps_lamp(E.rids.tv_left))
			kstart()
			assert.is_false(e:kept(E.area_rids.tv), "an active area is streaming, not kept")
			kstop()
			assert.is_true(e:kept(E.area_rids.tv))
			assert.is_false(e:kept(E.area_rids.office), "another area")
			assert.is_false(e:kept(nil))
			assert.is_false(e:kept("unknown-area"))
			-- Not kept for a box that does not say so, and not once the box stops saying it.
			keep("tv", false)
			assert.is_false(e:kept(E.area_rids.tv))
		end)

		it("is not kept for a stop a Control4 stop caused: the box said false before the area stopped", function()
			kstart()
			keep("tv", false)
			kstop()
			assert.is_false(e:kept(E.area_rids.tv))
			assert.same({ 3000 }, armed(), "the put-back as today, and no cap")
			for _, key in ipairs(E.tv_lamps) do
				assert.is_false(e:is_streaming(E.rids[key]), key)
			end
			assert.is_nil(e:stream_label(E.rids.tv_left), "the lamp no longer streams")
			kevent(E.events.lamp_state({ tv_left = { brightness = "100" } }))
			fire()
			assert.equal(4, #puts, "every lamp that streamed but the one a change reached after it (PB13)")
			assert.is_nil(put_for("tv_left"))
		end)

		it("releases the lamps, tells on_lamps_changed and arms the put-back when the box ends keeping", function()
			kstart()
			keep("tv", true)
			kstop()
			changes = {}
			keep("tv", false)
			e:keeping_changed()
			assert.same({ sorted(E.tv_lamps) }, handed)
			for _, key in ipairs(E.tv_lamps) do
				assert.is_false(e:is_streaming(E.rids[key]), key)
				assert.is_false(e:keeps_lamp(E.rids[key]), key)
			end
			assert.same({ sorted(E.tv_lamps) }, changes, "the lamps whose streaming changed, once")
			assert.same({ 3000 }, armed(), "the cap's timer cancelled, the put-back armed RESTORE_AFTER_S later")
			kevent(E.events.lamp_state({ tv_left = { brightness = "100" }, floor = { mirek = 303 } }))
			fire()
			assert.equal(3, #puts, "the two the changes reached after the keep are not put back (PB13)")
			assert.same({ { name = "Living Room TV", count = 3, how = "before" } }, restored)
		end)

		it("ends at the cap whatever the box says: its timer, then the put-back", function()
			kstart()
			keep("tv", true)
			kstop()
			clock = 1000 + 24
			assert.is_true(e:kept(E.area_rids.tv), "24 seconds after the stop")
			assert.is_true(fire_ms(25000))
			assert.is_false(e:kept(E.area_rids.tv), "the timer ended it, whatever the clock reads")
			assert.same({ sorted(E.tv_lamps) }, handed)
			assert.same({ 3000 }, armed())
			fire()
			assert.truthy(saw("the keep of Living Room TV is over"))
		end)

		it("reads the clock too: 25 seconds after the stop it is not kept, even before the timer fires", function()
			kstart()
			keep("tv", true)
			kstop()
			clock = 1000 + 25
			assert.is_false(e:kept(E.area_rids.tv))
			assert.is_false(e:keeps_lamp(E.rids.tv_left))
			assert.equal("another app", e:stream_label(E.rids.tv_left), "a held lamp past the cap: not the box's")
			e:keeping_changed()
			assert.same({ sorted(E.tv_lamps) }, handed)
			assert.same({ 3000 }, armed())
		end)

		-- A lamp's "normal" report that comes before the area's inactive status, or
		-- in the same container (lights:on_container runs first).
		local function early_normal(same_container)
			kstart()
			keep("tv", true)
			local lamps = decode(E.events.lamp_mode(E.tv_lamps, "normal"))
			local area = decode(E.events.area_status("tv", "inactive"))
			if same_container then
				local merged = lamps[1]
				for _, item in ipairs(area[1].data) do
					merged.data[#merged.data + 1] = item
				end
				lights_take_held(merged)
				e:on_container(merged)
			else
				for _, container in ipairs(lamps) do
					lights_take_held(container)
					e:on_container(container)
				end
				for _, container in ipairs(area) do
					lights_take_held(container)
					e:on_container(container)
				end
			end
		end

		for _, same in ipairs({ false, true }) do
			local where = same and "in the same container as" or "before"
			it("keeps a lamp whose normal report comes " .. where .. " the area's inactive status", function()
				early_normal(same)
				assert.is_true(e:kept(E.area_rids.tv))
				assert.same({}, puts)
				assert.same({}, handed)
				for _, key in ipairs(E.tv_lamps) do
					assert.is_true(e:is_streaming(E.rids[key]), key)
					assert.is_true(held[E.rids[key]], key)
				end
				assert.same({ 25000 }, armed(), "the cap's timer, no restore")
				keep("tv", false)
				e:keeping_changed()
				assert.same({ sorted(E.tv_lamps) }, handed)
				assert.same({ 3000 }, armed())
			end)

			it("flips a lamp as today when the box does not keep, " .. where .. " the inactive status", function()
				kstart()
				keep("tv", false)
				local lamps = decode(E.events.lamp_mode(E.tv_lamps, "normal"))
				for _, container in ipairs(lamps) do
					lights_take_held(container)
					e:on_container(container)
				end
				for _, key in ipairs(E.tv_lamps) do
					assert.is_false(e:is_streaming(E.rids[key]), key)
				end
				assert.same({}, handed)
			end)
		end

		it("ends an early keep at the cap when the area never reads inactive", function()
			kstart()
			keep("tv", true)
			for _, container in ipairs(decode(E.events.lamp_mode(E.tv_lamps, "normal"))) do
				lights_take_held(container)
				e:on_container(container)
			end
			assert.is_true(e:kept(E.area_rids.tv))
			clock = clock + 25
			assert.is_true(fire_ms(25000))
			assert.is_false(e:kept(E.area_rids.tv))
			assert.same({ sorted(E.tv_lamps) }, handed)
			for _, key in ipairs(E.tv_lamps) do
				assert.is_false(e:is_streaming(E.rids[key]), key)
			end
		end)

		it("a later real stop still keeps after an early leaving report that was never followed by a stop", function()
			kstart()
			keep("tv", true)
			for _, container in ipairs(decode(E.events.lamp_mode(E.tv_lamps, "normal"))) do
				lights_take_held(container)
				e:on_container(container)
			end
			kevent(E.events.lamp_mode(E.tv_lamps, "streaming"))
			clock = clock + 3600
			fire_ms(25000)
			keep("tv", true)
			kstop()
			assert.is_true(e:kept(E.area_rids.tv), "real stop an hour later keeps")
		end)

		it("releases the held lamps at a later check when the cap's timer could not be created", function()
			e = new_e({
				keeping = function(id) return keeps[id] == true end,
				now = function() return clock end,
				set_timer = function(ms, fn)
					if ms == 25000 then
						return nil
					end
					return set_timer(ms, fn)
				end,
			})
			fetch()
			kstart()
			keep("tv", true)
			kstop()
			assert.is_true(e:kept(E.area_rids.tv))
			assert.is_true(saw("it is released at the next check"))
			clock = clock + 25
			e:check_restores()
			assert.same({ sorted(E.tv_lamps) }, handed)
			for _, key in ipairs(E.tv_lamps) do
				assert.is_false(e:is_streaming(E.rids[key]), key)
			end
			assert.same({ 12000 }, armed(), "the put-back armed; no box names the area here")
		end)

		it("does not put the lamps back for a flap, and not flip them: the stream returns within the keep", function()
			kstart()
			keep("tv", true)
			kstop()
			changes = {}
			local sent_before = #streams
			kevent(E.events.area_status("tv", "active"))
			assert.same({}, armed(), "no cap and no restore: the keep is over, the stream is back")
			assert.is_false(e:kept(E.area_rids.tv))
			kevent(E.events.lamp_mode(E.tv_lamps, "streaming"))
			assert.same({}, changes, "no lamp changed its streaming across the whole flap")
			assert.same({}, handed)
			assert.same({}, puts)
			for _, key in ipairs(E.tv_lamps) do
				assert.is_true(e:is_streaming(E.rids[key]), key)
				assert.is_nil(held[E.rids[key]], "a report of streaming ends the hold: " .. key)
			end
			assert.equal(sent_before + 1, #streams, "the bridge's own stop and start still fire")
			assert.same({ "Living Room TV", true, "Living Room TV", false, "Living Room TV", true },
				{ streams[1].name, streams[1].started, streams[2].name, streams[2].started, streams[3].name,
					streams[3].started })
			fire()
			assert.same({}, puts, "nothing to put back")
		end)

		it("keeps again, for a second flap, with a fresh cap", function()
			kstart()
			keep("tv", true)
			kstop()
			clock = clock + 10
			kstart()
			clock = clock + 10
			kstop()
			assert.is_true(e:kept(E.area_rids.tv))
			assert.same({ 25000 }, armed(), "the cap runs from this stop, not the first")
			clock = clock + 24
			assert.is_true(e:kept(E.area_rids.tv))
			clock = clock + 1
			assert.is_false(e:kept(E.area_rids.tv))
		end)

		it("holds back a put-back that was already armed when the box's keeping arrives late", function()
			kstart()
			kstop()
			assert.same({ 3000 }, armed(), "no keeping at the stop")
			keep("tv", true)
			e:keeping_changed()
			assert.same({ 25000 }, armed(), "the restore disarmed, the cap armed")
			keep("tv", false)
			e:keeping_changed()
			assert.same({ 3000 }, armed())
		end)

		it("is not kept for an area deleted in Hue, which is put back as before", function()
			event(E.events.area_status("office", "active"))
			event(E.events.lamp_mode(E.office_lamps, "streaming"))
			keep("office", true)
			kevent(E.events.office_delete)
			assert.is_false(e:kept(E.area_rids.office))
			assert.is_false(e:keeps_lamp(E.rids.desk))
		end)

		it("keeps a lamp two areas share until both keeps are over", function()
			kstart()
			kevent(E.events.area_status("office", "active"))
			kevent(E.events.lamp_mode({ "desk", "shelf" }, "streaming"))
			keep("tv", true)
			keep("office", true)
			kevent(E.events.area_status("tv", "inactive"))
			kevent(E.events.area_status("office", "inactive"))
			kevent(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar", "floor", "desk", "shelf" }, "normal"))
			assert.same({ 25000, 25000 }, armed(), "one cap each")
			keep("tv", false)
			e:keeping_changed()
			assert.same({ sorted({ "tv_strip", "tv_left", "tv_right", "tv_bar" }) }, handed,
				"the floor lamp stays: the Office keeps it")
			assert.is_true(e:is_streaming(E.rids.floor))
			assert.is_false(e:is_streaming(E.rids.tv_left))
			assert.same({ 25000 }, armed(), "the Office's cap; the TV's put-back waits for the floor lamp the Office holds")
			keep("office", false)
			e:keeping_changed()
			assert.is_false(e:is_streaming(E.rids.floor))
			assert.is_false(e:is_streaming(E.rids.desk))
			assert.same({ 3000, 3000 }, armed(), "both put-backs, the cap cancelled")
		end)

		it("holds the label and the lamps with After A Sync Ends As Hue decides, and ends them as well", function()
			after = "As Hue decides"
			kstart()
			keep("tv", true)
			kstop()
			assert.is_true(e:is_streaming(E.rids.tv_left))
			assert.equal("Living Room Sync Box", e:stream_label(E.rids.tv_left))
			assert.same({ 25000 }, armed())
			assert.is_true(fire_ms(25000))
			assert.same({ sorted(E.tv_lamps) }, handed)
			assert.is_false(e:is_streaming(E.rids.tv_left))
			assert.same({}, puts)
		end)

		it("arms one cap for the keep, whatever asks: the stop, a check, a lamp's question", function()
			kstart()
			keep("tv", true)
			kstop()
			e:keeping_changed()
			e:keeps_lamp(E.rids.tv_left)
			e:check_restores()
			assert.same({ 25000 }, armed())
			e:stop()
			assert.same({}, armed(), "stop() cancels the cap, as the restores")
		end)

		it("does not fire a cap that was cancelled or replaced", function()
			kstart()
			keep("tv", true)
			kstop()
			local stale = timers[#timers]
			assert.equal(25000, stale.ms)
			kevent(E.events.area_status("tv", "active"))
			assert.is_false(stale.active, "cancelled at the stream's return")
			stale.fn()  -- a timer that fired anyway
			assert.is_false(e:kept(E.area_rids.tv))
			kstop()
			assert.is_true(e:kept(E.area_rids.tv))
			stale.fn()
			assert.is_true(e:kept(E.area_rids.tv), "a stale timer does not end the new keep")
		end)

		it("reads false, with one warning, when keeping raises, and without ctx.keeping at all", function()
			e = new_e({ keeping = function() error("no sync boxes") end })
			fetch()
			event(E.events.area_status("tv", "active"))
			event(E.events.area_status("tv", "inactive"))
			assert.is_false(e:kept(E.area_rids.tv))
			assert.is_true(saw("keeping failed"))
			assert.same({ 12000 }, armed(), "the put-back as today; no box names the area here")
			e = new_e()
			fetch()
			event(E.events.area_status("tv", "active"))
			event(E.events.area_status("tv", "inactive"))
			assert.is_false(e:kept(E.area_rids.tv))
		end)

		it("survives a lights module without release_stream, or one that raises", function()
			kstart()
			keep("tv", true)
			kstop()
			keep("tv", false)
			lights.release_stream = nil
			e:keeping_changed()
			assert.same({}, handed)
			assert.is_true(e:is_streaming(E.rids.tv_left), "the lamps stay as lights.lua left them")
			lights.release_stream = function() error("boom") end
			kstart()
			keep("tv", true)
			kstop()
			keep("tv", false)
			e:keeping_changed()
			assert.is_true(saw("release_stream failed"))
		end)
	end)

	-- The three modules together as the bridge driver wires them (#586): the real
	-- lights module holds the lamps, the real sync boxes module says who keeps an
	-- area, and this module ties the two (ctx.keeping, on_keeping, release_stream).
	describe("with the real lights and sync boxes modules (#586)", function()
		local L, sb, BRIDGE, BOX, DEVICE

		local function lights_event(text)
			for _, container in ipairs(decode(text)) do
				L:on_container(container)
				e:on_container(container)
			end
		end

		-- The box's word to the bridge: sync state and keeping flag, as link.lua sends it.
		local function box_says(syncing, keeping)
			assert.is_true(sb:state({ device_id = tostring(DEVICE), box_id = BOX, bridge_id = BRIDGE,
				area_id = E.area_rids.tv, syncing = syncing, keeping = keeping }))
		end

		before_each(function()
			BRIDGE, BOX, DEVICE, clock = "001788fffe123abc", "0A1B2C3D4E5F", 2001, 1000
			local fake = require("helpers.fake_c4")
			fake.install_c4()
			for _, m in ipairs({ "bridge.http", "bridge.registry", "bridge.groups", "bridge.lights", "bridge.syncboxes" }) do
				package.loaded[m] = nil
			end
			L = require("bridge.lights").new({ http = http, log = log, entertainment = function() return e end })
			L:absorb({ light = items(E.light), device = items(E.device) })
			lights = L
			sb = require("bridge.syncboxes").new({
				send = function() end,
				bridge_id = function() return BRIDGE end,
				areas = function() return e:areas() end,
				display_name = function() return "Living Room Sync Box" end,
				bound = function() return { [DEVICE] = "Hue Sync Box" } end,
				on_keeping = function() e:keeping_changed() end,
				log = log,
			})
			e = new_e({
				lights = function() return L end,
				now = function() return clock end,
				keeping = function(id) return sb:keeping(id) end,
				label_for = function(id) return sb:label_for(id) end,
			})
			fetch()
			sb:binding_changed(2, "HUE_SYNCBOX", true, DEVICE)
			assert.is_true(sb:hello({ device_id = tostring(DEVICE), box_id = BOX, bridge_id = BRIDGE,
				area_id = E.area_rids.tv, syncing = "false", keeping = "false" }))
		end)

		it("rides out a resync: no flip, no put-back, the box's name on the lamps; the stream returns", function()
			box_says("true", "true")
			lights_event(E.events.area_status("tv", "active"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			changes, puts = {}, {}
			lights_event(E.events.area_status("tv", "inactive"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "normal"))
			assert.is_true(e:kept(E.area_rids.tv))
			for _, key in ipairs(E.tv_lamps) do
				assert.is_true(L:is_streaming(E.rids[key]), key)
				assert.equal("Living Room Sync Box", L:stream_label(E.rids[key]), key)
			end
			assert.same({}, changes, "no lamp's streaming changed")
			assert.same({ 25000 }, armed())
			box_says("false", "true")  -- the raw sync state drops; the guard still keeps
			assert.is_true(e:kept(E.area_rids.tv))
			lights_event(E.events.area_status("tv", "active"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			box_says("true", "true")
			assert.same({}, changes)
			assert.same({}, armed(), "the keep is over because the stream is back")
			fire()
			assert.same({}, puts)
		end)

		it("ends a keep the box ends: the lamps flip, the zone lights hear it, the put-back follows", function()
			box_says("true", "true")
			lights_event(E.events.area_status("tv", "active"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			lights_event(E.events.area_status("tv", "inactive"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "normal"))
			changes = {}
			box_says("false", "false")  -- the box gives the intent up (a person stopped it)
			for _, key in ipairs(E.tv_lamps) do
				assert.is_false(L:is_streaming(E.rids[key]), key)
			end
			local told = {}
			for _, rids in ipairs(changes) do
				for _, rid in ipairs(rids) do told[#told + 1] = rid end
			end
			table.sort(told)
			local want = rids_of(E.tv_lamps)
			table.sort(want)
			assert.same(want, told, "on_lamps_changed named each lamp once")
			assert.same({ 3000 }, armed())
			lights_event(E.events.lamp_state({ tv_left = { brightness = "100" } }))
			fire()
			assert.equal(4, #puts, "every lamp that streamed but the one a change reached after it (PB13)")
			assert.is_nil(put_for("tv_left"))
			assert.same(BEFORE.tv_right, put_for("tv_right").body)
		end)

		it("ends at the cap when the box never says false", function()
			box_says("true", "true")
			lights_event(E.events.area_status("tv", "active"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			lights_event(E.events.area_status("tv", "inactive"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "normal"))
			clock = clock + 25
			for _, t in ipairs(timers) do
				if t.active and t.ms == 25000 then
					t.active = false
					t.fn()
				end
			end
			assert.is_false(L:is_streaming(E.rids.tv_left))
			assert.same({ 3000 }, armed())
		end)

		it("keeps nothing for a deliberate stop: the box said false before the area stopped", function()
			box_says("true", "true")
			lights_event(E.events.area_status("tv", "active"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			box_says("true", "false")  -- Control4's stop: the guard clears at enqueue, the box stops after
			lights_event(E.events.area_status("tv", "inactive"))
			lights_event(E.events.lamp_mode(E.tv_lamps, "normal"))
			assert.is_false(e:kept(E.area_rids.tv))
			assert.is_false(L:is_streaming(E.rids.tv_left))
			assert.same({ 3000 }, armed())
		end)
	end)

	describe("Last Action texts", function()
		it("are the contract's", function()
			local area = { name = "Living Room TV" }
			assert.equal("Sync started: Living Room TV", entertainment.started_text(area))
			assert.equal("Sync stopped: Living Room TV", entertainment.stopped_text(area))
			assert.equal("Lights put back after the sync: Living Room TV (5 lamps)", entertainment.restored_text(area, 5))
			assert.equal("Lights put back after the sync: Living Room TV (1 lamp)", entertainment.restored_text(area, 1))
			assert.equal("Lights put back after the sync: Living Room TV (5 lamps, their state from before the sync)",
				entertainment.restored_text(area, 5, "before"))
			assert.equal("Lights put back after the sync: Living Room TV (1 lamp, the command given as the sync ended)",
				entertainment.restored_text(area, 1, "late"))
			assert.equal("Lights put back after the sync: Living Room TV (2 lamps, their state from before the sync, or the "
				.. "command given as it ended)", entertainment.restored_text(area, 2, "mixed"))
			assert.equal("Lights put back after the sync: Living Room TV (1 lamp)", entertainment.restored_text(area, 1,
				"asked"), "withdrawn 2026-12-05")
		end)
	end)

	-- #613 (docs/syncbox-restore-design.md 2.1 to 2.9, 5.5, 6.2 E): the room
	-- session. bridge/session.lua, bridge/restore.lua and bridge/als.lua are
	-- stubs written from their section 5 interfaces, unless ENT_REAL_MODULES=1
	-- loads the real ones; either way the restore module is wrapped, so a test
	-- reads the planner's input and may hand a scripted plan instead.
	describe("the room session (#613)", function()
		local REAL = os.getenv("ENT_REAL_MODULES") == "1"
		local TV = E.area_rids.tv
		local ROOM = "8c9daeb0-0000-4000-8000-0000000rm001"
		local SCENE = "9dae0fa1-0000-4000-8000-0000000sc001"
		local SCENE2 = "9dae0fa1-0000-4000-8000-0000000sc002"
		local KEY = "restore_session"
		local R = E.rids
		local saved, als_mod, scripted, last_input
		local managed, rooms, facts, scenes_now, recalls, recall_starts, als_fact, als_captures, als_answer
		local activations, activate_answer, activate_sent, verdict, brights, dynamic, settings, store, writes, deletes
		local decided, held, queue, hue_id, befores, room_set

		-- The session module's stub (5.13), by the contract's text.
		local function stub_session()
			local S = { LOOKBACK_S = 3, ACCEPT_PAST_S = 30, ACCEPT_FUTURE_S = 5, DEDUP_S = 5, RING_KEEP_S = 30,
				RING_MAX = 16, RING_SPACING_S = 5, TRAIL_MAX = 4, SESSION_MAX_H = 14, PERSIST_MAX = 64,
				RETURN_WAIT_MAX_S = 60, RETURN_RESUME_S = 120, SELF_STOP_SAY_S = 30 }
			function S.t_cap(kind, via, at_ms)
				local t = at_ms / 1000
				return (kind == "user_enable" and via == "navigator") and t or t - S.LOOKBACK_S
			end
			function S.on_capture(has, pending, age_h, kind, via, streamed)
				if not has then
					return "capture"
				elseif pending then
					return "cancel_return"
				elseif not streamed then
					return (kind == "room_on" or via == "navigator") and "replace" or "ignore"
				end
				return (kind == "room_on" and age_h > S.SESSION_MAX_H) and "replace" or "ignore"
			end
			function S.ring_new()
				local ring = { list = {} }
				function ring.add(self, t, v, spaced)
					local newest = self.list[#self.list]
					if spaced and newest and t - newest.at < S.RING_SPACING_S and newest.view.on == v.on then
						self.tail = { at = t, view = v }  -- the newest view is never lost
						return false
					end
					self.tail = nil
					local i = #self.list + 1
					while i > 1 and self.list[i - 1].at > t do
						i = i - 1
					end
					table.insert(self.list, i, { at = t, view = v })
					while #self.list > S.RING_MAX do
						table.remove(self.list, 1)
					end
				end
				function ring.at(self, t)
					if self.tail and self.tail.at <= t then
						return self.tail.view
					end
					for i = #self.list, 1, -1 do
						if self.list[i].at <= t then
							return self.list[i].view
						end
					end
					return self.list[1] and self.list[1].view or nil
				end
				function ring.prune(self, now)
					while #self.list > 1 and self.list[2].at < now - S.RING_KEEP_S do
						table.remove(self.list, 1)
					end
				end
				return ring
			end
			function S.trail_new()
				return {}
			end
			function S.encode(record)
				local out = { v = record.v, hue_bridge_id = record.hue_bridge_id, saved_at = record.saved_at, areas = {} }
				for id, a in pairs(record.areas) do
					local area = { at = a.at, trigger = a.trigger, room_at = a.room_at, return_armed_at = a.return_armed_at,
						return_ambient = a.return_ambient, ambient = a.ambient, als = a.als, lamps = {}, scenes = {} }
					for rid, lamp in pairs(a.lamps) do
						local l = {}
						for k, v in pairs(lamp) do
							l[k] = v
						end
						if type(lamp.scene) == "table" then
							area.scenes[lamp.scene.scene] = lamp.scene
							l.scene = lamp.scene.scene
						end
						area.lamps[rid] = l
					end
					out.areas[id] = area
				end
				return out
			end
			function S.decode(t, ok)
				if type(t) ~= "table" or next(t) == nil then
					return nil, "no record"
				elseif t.hue_bridge_id ~= ok.hue_bridge_id then
					return nil, "another bridge"
				elseif ok.now - (t.saved_at or 0) > S.SESSION_MAX_H * 3600 then
					return nil, "too old"
				end
				local out = { areas = {} }
				for id, a in pairs(t.areas or {}) do
					if not ok.area(id) then
						return nil, "an area is gone"
					end
					local area = { at = a.at, trigger = a.trigger, room_at = a.room_at, return_armed_at = a.return_armed_at,
						return_ambient = a.return_ambient, ambient = a.ambient, als = a.als, lamps = {} }
					for rid, l in pairs(a.lamps) do
						if not ok.lamp(rid) then
							return nil, "a lamp is gone"
						end
						local lamp = {}
						for k, v in pairs(l) do
							lamp[k] = v
						end
						lamp.scene = l.scene and a.scenes[l.scene] or nil
						area.lamps[rid] = lamp
					end
					out.areas[id] = area
				end
				return out
			end
			function S.reconcile(rec, room, now)
				if rec.return_armed_at then
					return now - rec.return_armed_at <= S.RETURN_RESUME_S and "run_return" or "drop"
				end
				return (room == "off" and (rec.room_at == "on" or rec.room_at == "unknown")) and "drop" or "keep"
			end
			return S
		end

		-- A planner by the contract's tree (2.2 to 2.7, 5.1), for the stub module.
		local function simple_plan(input)
			local s = input.settings
			local up, away = s and s.up_ms or input.fade_ms, s and s.away_ms or input.fade_ms
			local report = { recalled = {}, before = 0, late = 0, off = { n = 0, bright = 0, word = 0, scene = 0 },
				warm = { n = 0 }, notes = {} }
			local plan = { recalls = {}, activations = {}, late_scenes = {}, puts = {}, skipped = {}, report = report }
			local lamps_only = input.after == "Put each lamp back only"
			local function within(set)
				for rid in pairs(set) do
					if not input.sync_scope[rid] then
						return false
					end
				end
				return true
			end
			local function body(lamp)
				return lamp.body_of(lamp.cap.on == false and away or up)
			end
			local als = input.als
			local als_ok = als ~= nil and input.als_enabled and als.ok and not lamps_only and within(als.scope)
				and not input.said(als.scope) and not input.blocked(als.scope)
			local by_scene, order, act, rest = {}, {}, { lamps = {}, fallback = {} }, {}
			for _, lamp in ipairs(input.lamps) do
				local last, fact = lamp.notes[#lamp.notes], lamp.scene
				local S = fact and input.scenes[fact.scene]
				if lamp.reached or lamp.busy then
					plan.skipped[#plan.skipped + 1] = { rid = lamp.rid, why = "a command came as the room went off" }
				elseif last and last.word.scene then
					plan.late_scenes[#plan.late_scenes + 1] = { scene = last.word.scene, lamps = { lamp.rid },
						fallback = { { rid = lamp.rid, body = body(lamp) } } }
				elseif lamps_only then
					local b, _, kind = body(lamp)
					plan.puts[#plan.puts + 1] = { rid = lamp.rid, body = b, kind = kind, why = "lamps_only" }
					report[kind] = report[kind] + 1
				elseif als_ok and als.fact.cover[lamp.rid] then
					act.lamps[#act.lamps + 1] = lamp.rid
					act.fallback[#act.fallback + 1] = { rid = lamp.rid, body = body(lamp) }
				elseif S and S.scope.set[lamp.rid] and S.scope.complete and within(S.scope.set)
					and not input.said(S.scope.set) and not input.blocked(S.scope.set) then
					if not by_scene[fact.scene] then
						by_scene[fact.scene] = { fact = fact, lamps = {}, fallback = {} }
						order[#order + 1] = fact.scene
					end
					local r = by_scene[fact.scene]
					r.lamps[#r.lamps + 1] = lamp.rid
					r.fallback[#r.fallback + 1] = { rid = lamp.rid, body = body(lamp) }
				else
					rest[#rest + 1] = lamp
				end
			end
			local lit = {}
			for _, rid in ipairs(order) do
				local r = by_scene[rid]
				local f = r.fact
				local level
				if f.level_now and f.level_design and math.abs(f.level_now - f.level_design) > 5 and not f.smart then
					level = math.floor(f.level_now + 0.5)
				end
				local S = input.scenes[rid]
				plan.recalls[#plan.recalls + 1] = { scene = rid, kind = f.smart and "smart" or "scene", action = f.action,
					duration_ms = not f.smart and up or nil, brightness = level, name = f.name, group_rid = f.group_rid,
					group_name = S.group_name, scope_n = S.scope.n, lamps = r.lamps, fallback = r.fallback }
				report.recalled[#report.recalled + 1] = { name = f.name, group_name = S.group_name, lamps = #r.lamps,
					scope_n = S.scope.n, level = level }
				lit[f.group_rid] = true
			end
			if #act.lamps > 0 then
				plan.activations[1] = { id = als.fact.id, name = als.fact.name, lamps = act.lamps, fallback = act.fallback }
				report.activated = { name = als.fact.name, lamps = #act.lamps }
			end
			local word = input.said(input.sync_scope)
			for _, lamp in ipairs(rest) do
				local v = (not word and not lit[lamp.room]) and input.bright(lamp.room, lamp.light) or nil
				local why = word and "word" or (lit[lamp.room] and "scene") or (v and v.bright and "bright")
					or ((not s or s.warm_level == 0) and "warm_off") or nil
				if lamp.cap.on == nil then
					plan.skipped[#plan.skipped + 1] = { rid = lamp.rid, why = "no state from before" }
				elseif why then
					plan.puts[#plan.puts + 1] = { rid = lamp.rid, body = input.state_body({ on = false }, nil, nil, away),
						kind = "off", why = why }
					report.off.n = report.off.n + 1
					report.off[why] = (report.off[why] or 0) + 1
					report.off.source = v and v.source or report.off.source
				else
					local m = lamp.model or {}
					local state = { on = true, brightness = math.max(s.warm_level, m.min_dim or 0) }
					if m.has_cct then
						state.color_mode, state.mirek = "ct", 370
					elseif m.has_color then
						state.color_mode, state.x, state.y = "xy", 0.4599, 0.4106
					end
					plan.puts[#plan.puts + 1] = { rid = lamp.rid, body = input.state_body(state, m, nil, up), kind = "warm" }
					report.warm.n, report.warm.source = report.warm.n + 1, v and v.source
				end
			end
			return plan
		end

		local function install()
			saved = {}
			for _, name in ipairs({ "bridge.session", "bridge.restore", "bridge.als" }) do
				saved[name] = package.loaded[name]
				package.loaded[name] = nil
			end
			local ok_s, real_s = pcall(require, "bridge.session")
			package.loaded["bridge.session"] = (REAL and ok_s) and real_s or stub_session()
			local ok_r, real_r = pcall(require, "bridge.restore")
			local base = (REAL and ok_r) and real_r or { EXACT_ON = false, plan = simple_plan }
			package.loaded["bridge.restore"] = setmetatable({
				plan = function(input)
					last_input = input
					if scripted then
						return scripted(input)
					end
					return base.plan(input)
				end,
			}, { __index = base })
			local ok_a, real_a = pcall(require, "bridge.als")
			als_mod = (REAL and ok_a) and real_a or { ENABLED = false, BURST_S = 5 }
			als_mod.ENABLED = false
			package.loaded["bridge.als"] = als_mod
		end

		local function session_ctx(extra)
			local ctx = {
				session = function(id)
					return managed[id] and { managed = true, room = rooms[id] } or nil
				end,
				scene_before = function(lamps, t_cap, busy, overlay)
					befores[#befores + 1] = { lamps = lamps, t_cap = t_cap, busy = busy, overlay = overlay }
					return facts
				end,
				scene_now = function(rid) return scenes_now[rid] end,
				recall_scene = function(rid, opts, done)
					recalls[#recalls + 1] = { rid = rid, opts = opts, done = done }
					return recall_starts
				end,
				als_capture = function(area, lamps, at_ms, t_cap)
					als_captures[#als_captures + 1] = { area = area.id, lamps = lamps, at = at_ms, t_cap = t_cap }
					return als_fact
				end,
				als_check = function() return als_answer[1], als_answer[2], als_answer[3] end,
				als_activate = function(fact, done)
					activations[#activations + 1] = { fact = fact, done = done }
					if activate_answer then
						done(activate_answer)
					end
					return activate_sent
				end,
				bright = function(room, pre, ambient, phase)
					brights[#brights + 1] = { room = room, pre = pre, ambient = ambient, phase = phase }
					return verdict
				end,
				dynamic_over = function(rid) return dynamic[rid] == true end,
				room_lamps = function() return ROOM, room_set end,
				settings = function() return settings end,
				queued = function(rid) return queue[rid], nil end,
				persist_get = function(k) return store[k] end,
				persist_set = function(k, v)
					store[k] = v
					writes[#writes + 1] = k
				end,
				persist_delete = function(k)
					store[k] = nil
					deletes[#deletes + 1] = k
				end,
				hue_bridge_id = function() return hue_id end,
				on_restored = function(area, count, how, detail)
					restored[#restored + 1] = { name = area.name, count = count, how = how, detail = detail }
				end,
				on_decided = function(area, result, detail)
					decided[#decided + 1] = { name = area.name, result = result, detail = detail }
				end,
				on_held = function(area, text, note)
					held[#held + 1] = { name = area.name, text = text, note = note }
				end,
			}
			for k, v in pairs(extra or {}) do
				ctx[k] = v
			end
			return new_e(ctx)
		end

		local function at(dt)
			return (clock + (dt or 0)) * 1000
		end

		local function trigger(kind, dt, via, more)
			local info = { at = at(dt), via = via, seq = 1 }
			for k, v in pairs(more or {}) do
				info[k] = v
			end
			return e:session_event(TV, kind, info)
		end

		local function puts_of(key)
			local out = {}
			for _, put in ipairs(puts) do
				if put.rid == R[key] then
					out[#out + 1] = put.body
				end
			end
			return out
		end

		-- room_on and a film (a start, then a self-stop), the record's debounced
		-- write fired; a room_off then arms the return.
		local function film(minutes)
			trigger("room_on", 0, "director")
			clock = clock + 5
			start_tv()
			clock = clock + (minutes or 1) * 60
			stop_tv()
			fire()
			clock = clock + 5
		end

		local SET = {}
		for _, key in ipairs(E.tv_lamps) do
			SET[E.rids[key]] = true
		end

		local FACT = { scene = SCENE, smart = false, name = "Evening", action = "static", group_rid = ROOM,
			group_type = "room", level_now = 60, level_design = 60, seq = 3 }

		before_each(function()
			install()
			scripted, last_input = nil, nil
			managed, rooms, facts, scenes_now = { [TV] = true }, {}, {}, {}
			recalls, recall_starts, als_fact, als_captures, als_answer = {}, true, nil, {}, { true, nil, nil }
			activations, activate_answer, activate_sent = {}, nil, true
			verdict, brights, dynamic, settings = { bright = false, source = "sun", sensor = false }, {}, {}, nil
			store, writes, deletes, decided, held, queue, hue_id, befores = {}, {}, {}, {}, {}, {}, "001788fffe123abc", {}
			room_set = {}
			for rid in pairs(SET) do
				room_set[rid] = true
			end
			room_set[R.shelf] = true
			after = "Put the lights back"
			e = session_ctx()
			fetch()
		end)

		after_each(function()
			als_mod.ENABLED = false  -- the real module's table outlives this file in one busted run
			for name, mod in pairs(saved) do
				package.loaded[name] = mod
			end
			for _, name in ipairs({ "bridge.session", "bridge.restore", "bridge.als" }) do
				if saved[name] == nil then
					package.loaded[name] = nil
				end
			end
		end)

		describe("the capture at a trigger (2.3)", function()
			it("takes every lamp of the area at once as of at less 3 s: a change after that is not the before", function()
				clock = clock + 100
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))  -- a Watch macro's dim, at 1100
				assert.is_true(trigger("room_on", 1, "director"))                 -- the first signal at 1101: t_cap 1098
				for _, key in ipairs(E.tv_lamps) do
					local cap = e:pre_sync(R[key])
					assert.same({ "session", false, TV }, { cap.source, cap.streamed, cap.session }, key)
				end
				assert.equal(60, e:pre_sync(R.tv_left).brightness, "the seeded baseline: its view before the macro")
				assert.equal(1098, befores[1].t_cap)
				assert.is_nil(befores[1].busy, "busy counts only for a Navigator's press")
				assert.is_false(befores[1].overlay)
				assert.equal("Living Room TV: 5 lamps, no scene", held[#held].text)
			end)

			it("takes a programmed start the same way, as of at less 3 s", function()
				clock = clock + 100
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				assert.is_true(trigger("user_enable", 1, "programming"))
				assert.equal(60, e:pre_sync(R.tv_left).brightness)
				assert.equal(1098, befores[1].t_cap)
			end)

			it("takes a Navigator's press as of the press, with what is on its way laid over it (PB2 (b))", function()
				clock = clock + 100
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				queue[R.tv_bar] = { brightness = 10 }
				assert.is_true(trigger("user_enable", 0, "navigator"))
				assert.equal(20, e:pre_sync(R.tv_left).brightness, "no lookback at a press")
				assert.equal(10, e:pre_sync(R.tv_bar).brightness, "the person's command on its way")
				assert.equal(1100, befores[1].t_cap)
				assert.is_true(befores[1].overlay)
				assert.is_true(befores[1].busy(R.tv_bar))
				assert.is_false(befores[1].busy(R.tv_left))
			end)

			it("ignores a trigger whose at lies outside the window, and a word it does not know", function()
				assert.is_false(trigger("room_on", -31, "director"))
				assert.is_false(trigger("room_on", 6, "director"))
				assert.is_false(e:session_event(TV, "room_on", { via = "director" }), "no at")
				assert.is_false(e:session_event(TV, "room_dim", { at = at(0) }))
				assert.is_false(e:session_event("not-an-area", "room_on", { at = at(0) }))
				assert.is_nil(e:pre_sync(R.tv_left))
				assert.truthy(saw("late, early or undated"))
			end)

			it("takes nothing for an area no bound box manages, nor under As Hue decides", function()
				managed[TV] = false
				assert.is_false(trigger("room_on", 0, "director"))
				managed[TV] = true
				after = "As Hue decides"
				assert.is_false(trigger("room_on", 0, "director"))
				assert.is_nil(e:pre_sync(R.tv_left))
			end)

			it("keeps the Hue fact, the Advanced Lighting fact and the sensor's verdict in the capture", function()
				facts = { [R.tv_left] = FACT }
				als_mod.ENABLED = true
				als_fact = { id = 12, name = "Evening Mix", cover = { [R.tv_left] = true }, hue_scenes = {}, members = 3 }
				verdict = { bright = true, source = "wall sensor", sensor = true }
				trigger("room_on", 0, "director", { ambient = "bright" })
				local cap = e:pre_sync(R.tv_left)
				assert.equal(FACT, cap.scene)
				assert.equal(12, cap.als.id)
				assert.same({ bright = true, source = "wall sensor", sensor = true }, cap.light)
				assert.is_nil(e:pre_sync(R.tv_bar).als, "the fact covers only its lamps")
				assert.same({ room = ROOM, ambient = "bright", phase = "capture" },
					{ room = brights[1].room, ambient = brights[1].ambient, phase = brights[1].phase })
				assert.equal(1, #brights, "asked once per Hue room")
				assert.same({ area = TV, at = at(0), t_cap = clock - 3 },
					{ area = als_captures[1].area, at = als_captures[1].at, t_cap = als_captures[1].t_cap })
				assert.equal("Living Room TV: Advanced Lighting scene Evening Mix, 5 lamps", held[#held].text)
			end)

			it("reads nothing from the agent while als.ENABLED is false, and keeps a verdict only when a sensor gave it",
				function()
				als_fact = { id = 12, name = "Evening Mix", cover = { [R.tv_left] = true } }
				trigger("room_on", 0, "director")
				assert.same({}, als_captures)
				assert.is_nil(e:pre_sync(R.tv_left).als)
				assert.is_nil(e:pre_sync(R.tv_left).light, "the sun is no sensor reading")
			end)

			it("brings a lamp added since the capture into the session, captured as today", function()
				local lamps = e.by_id[TV].lamps
				table.remove(lamps, #lamps)  -- the floor lamp, the last by rid, joins the area later
				trigger("room_on", 0, "director")
				assert.is_nil(e:pre_sync(R.floor))
				lamps[#lamps + 1] = R.floor
				clock = clock + 5
				start_tv()
				assert.same({ "before", TV, true }, { e:pre_sync(R.floor).source, e:pre_sync(R.floor).session,
					e:pre_sync(R.floor).streamed })
				stop_tv()
				fire()
				trigger("room_off", 0, "director")
				fire()
				assert.equal(1, #puts_of("floor"))
			end)

			it("takes no Hue fact and no reading for a first-sight capture (DD18)", function()
				for _, key in ipairs(E.tv_lamps) do
					lights.models[R[key]].streaming = true
				end
				answers[CONFIG_PATH] = configuration({ tv = "active" })
				facts = { [R.tv_left] = FACT }
				verdict = { bright = true, source = "wall sensor", sensor = true }
				e = session_ctx()
				fetch()
				trigger("room_on", 0, "director")
				local cap = e:pre_sync(R.tv_left)
				assert.same({ "first_sight", true, TV }, { cap.source, cap.streamed, cap.session })
				assert.is_nil(cap.scene)
				assert.is_nil(cap.light)
			end)

			it("takes the view as of t_cap over a capture the stream's start took after it (2.3)", function()
				clock = clock + 100
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))  -- the Watch macro's dim at 1100
				clock = clock + 1
				start_tv()                                                        -- the stream at 1101: #602's capture
				assert.equal(20, e:pre_sync(R.tv_left).brightness)
				e:asked(R.tv_left, { brightness = 35 })                           -- a command noted while it streams
				clock = clock + 1
				-- The followed room's first signal was at 1099.5: t_cap 1096.5, before the dim.
				assert.is_true(e:session_event(TV, "room_on", { at = 1099500, via = "room", seq = 1 }))
				local cap = e:pre_sync(R.tv_left)
				assert.same({ 60, "session", TV, true }, { cap.brightness, cap.source, cap.session, cap.streamed },
					"the view as of t_cap, not the Watch look")
				local notes = e.pre[R.tv_left].notes
				assert.equal(35, notes and notes[1] and notes[1].word.brightness, "its notes carried over")
			end)

			it("does not carry an earlier stream's `streamed` into the session (2.2 step 4)", function()
				start_tv()  -- a sync with no session (the room was already on)
				clock = clock + 60
				stop_tv()   -- #602's put-back waits, its captures held
				assert.is_true(e:pre_sync(R.tv_left).streamed)
				clock = clock + 1
				assert.is_true(trigger("room_on", 0, "director"))
				assert.is_false(e:pre_sync(R.tv_left).streamed, "nothing streamed in this session")
				fire()
				assert.same({}, puts, "#602's put-back leaves the session's lamps alone")
				assert.same({}, decided, "and decides nothing: no Lights Put Back for a decision the session holds")
				clock = clock + 60
				assert.is_false(trigger("room_off", 0, "director"), "a room off with nothing streamed returns nothing")
			end)
		end)

		describe("a capture trigger while one is held (DD23)", function()
			it("keeps the held capture for a programmed start", function()
				trigger("room_on", 0, "director")
				clock = clock + 10
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				clock = clock + 10
				assert.is_false(trigger("user_enable", 0, "programming"))
				assert.equal(60, e:pre_sync(R.tv_left).brightness)
				assert.truthy(saw("keeps the held state from room_on"))
			end)

			it("replaces one nothing streamed under for a Navigator's press or a room_on", function()
				trigger("room_on", 0, "director")
				clock = clock + 10
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				clock = clock + 10
				assert.is_true(trigger("user_enable", 0, "navigator"))
				assert.equal(20, e:pre_sync(R.tv_left).brightness, "the scene of 21:00, not of 19:00")
				clock = clock + 10
				event(E.events.lamp_state({ tv_left = { brightness = "30.0" } }))
				clock = clock + 10
				assert.is_true(trigger("room_on", 0, "director"))
				assert.equal(30, e:pre_sync(R.tv_left).brightness)
			end)

			it("keeps one a lamp streamed under, until the age cap lets a room_on replace it", function()
				film(1)
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				clock = clock + 10
				assert.is_false(trigger("user_enable", 0, "navigator"))
				assert.is_false(trigger("room_on", 0, "director"))
				assert.equal(60, e:pre_sync(R.tv_left).brightness, "not the film's frozen frame")
				clock = clock + 15 * 3600
				assert.is_true(trigger("room_on", 0, "director"))
				assert.equal(20, e:pre_sync(R.tv_left).brightness)
				assert.is_false(e:pre_sync(R.tv_left).streamed)
			end)

			it("cancels a waiting return, whatever the trigger, and keeps the capture", function()
				film(1)
				trigger("room_off", 0, "director")
				assert.same({ 3000 }, armed())
				clock = clock + 1
				assert.is_true(trigger("user_enable", 0, "programming"))
				assert.same({}, armed())
				fire()
				assert.same({}, puts)
				assert.equal("session", e:pre_sync(R.tv_left).source)
			end)
		end)

		describe("the self-stop (DD21)", function()
			it("puts nothing back, recalls nothing, keeps the capture and says so once", function()
				facts = { [R.tv_left] = FACT }
				trigger("room_on", 0, "director")
				clock = clock + 5
				start_tv()
				clock = clock + 40
				stop_tv()
				assert.same({ 5000 }, armed(), "the record's debounced write only")
				fire()
				assert.same({}, armed())
				assert.same({}, puts)
				assert.same({}, recalls)
				assert.same({ "session", true }, { e:pre_sync(R.tv_left).source, e:pre_sync(R.tv_left).streamed })
				local stop = streams[#streams]
				assert.is_false(stop.started)
				assert.equal(os.date("%H:%M", clock), stop.area.self_stop)
				assert.equal("Sync stopped: Living Room TV (the sync stopped on its own at " .. os.date("%H:%M", clock)
					.. ": the lamps stay as the TV left them)", entertainment.stopped_text(stop.area))
				assert.same({}, decided, "no decision: nothing was triggered")
			end)

			it("says nothing of a stream shorter than SELF_STOP_SAY_S, and a stream that returns keeps the session", function()
				trigger("room_on", 0, "director")
				start_tv()
				clock = clock + 10
				stop_tv()
				assert.is_nil(streams[#streams].area.self_stop)
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				start_tv()
				assert.equal(60, e:pre_sync(R.tv_left).brightness, "the same capture")
				fire()
				assert.same({}, puts)
			end)

			it("puts back at every stop exactly as #602 when no bound box manages the area (DD25)", function()
				managed[TV] = false
				trigger("room_on", 0, "director")
				start_tv()
				stop_tv()
				assert.same({ 12000 }, armed())
				fire()
				assert.same(rids_of(E.tv_lamps), put_rids())
				local body = put_for("tv_left").body
				assert.same({ BEFORE.tv_left.dimming, BEFORE.tv_left.color_temperature }, { body.dimming,
					body.color_temperature })
				assert.same({ duration = 10000 }, body.dynamics, "ctx.settings reads empty: the properties' defaults")
				assert.equal("restored", decided[1].result, "the decision is told for #602's put-back too")
			end)

			it("ends a session whose box no longer manages the area at the stop, its lamps put back as #602", function()
				trigger("room_on", 0, "director")
				start_tv()
				managed[TV] = false
				stop_tv()
				fire()
				assert.same(rids_of(E.tv_lamps), put_rids())
				assert.same(BEFORE.tv_left.dimming, put_for("tv_left").body.dimming)
				assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, put_for("tv_right").body)
				assert.is_nil(e.sessions[TV])
			end)
		end)

		describe("the return at a restore trigger (2.2)", function()
			it("runs once at room_off after the wait, consuming the capture and deleting the record", function()
				film(1)
				assert.is_true(trigger("room_off", 0, "director"))
				assert.same({ 3000 }, armed())
				assert.same({}, puts)
				fire()
				assert.equal(5, #puts)
				for _, key in ipairs(E.tv_lamps) do
					assert.is_nil(e:pre_sync(R[key]), key)
				end
				assert.same({ KEY }, deletes)
				assert.is_nil(store[KEY])
				assert.equal("Living Room TV: nothing held", held[#held].text)
				assert.equal(1, #decided)
				assert.is_false(trigger("room_off", 1, "director"), "the later room_off finds nothing held")
				fire()
				assert.equal(5, #puts)
			end)

			it("runs at user_disable while the room may still be on", function()
				film(1)
				assert.is_true(trigger("user_disable", 0, "navigator"))
				fire()
				assert.equal(5, #puts)
			end)

			it("drops the capture silently when no lamp streamed in the session (RC94)", function()
				trigger("room_on", 0, "director")
				clock = clock + 600
				assert.is_false(trigger("room_off", 0, "director"))
				assert.same({}, armed())
				fire()
				assert.same({}, puts)
				assert.same({}, decided, "no decision, no event")
				assert.is_nil(e:pre_sync(R.tv_left))
				assert.is_nil(held[#held].note, "silently: no Last Action")
			end)

			it("waits while the area streams, at most RETURN_WAIT_MAX_S, then leaves the lamps that still stream", function()
				trigger("room_on", 0, "director")
				start_tv()
				fire()
				clock = clock + 600
				trigger("room_off", 0, "director")
				assert.same({ 60000 }, armed(), "the wait's cap")
				event(E.events.lamp_mode({ "tv_left" }, "normal"))
				clock = clock + 61
				fire()
				assert.same({ 3000 }, armed())
				fire()
				assert.same({ R.tv_left }, put_rids())
				local notes = decided[1].detail.notes
				assert.equal("4 lamps still streaming: left as they are", notes[1])
				assert.truthy(saw("4 lamps still streaming: left as they are"))
			end)

			it("arms the wait's cap with a whole number of ms, at least 1 (the box's `at` has ms)", function()
				trigger("room_on", 0, "director")
				start_tv()
				fire()
				e:session_event(TV, "room_off", { at = at(0) + 123, via = "director", seq = 2 })
				assert.same({ 60123 }, armed())
				local ms = armed()[1]
				assert.equal(math.floor(ms), ms)
			end)

			it("re-arms a waiting return from a later trigger, the cap counting from the first (RC99)", function()
				trigger("room_on", 0, "director")
				start_tv()
				fire()
				local first = clock
				trigger("user_disable", 0, "navigator")
				assert.same({ 60000 }, armed())
				clock = clock + 30
				trigger("room_off", 0, "director")
				local restore = e.restores[TV]
				assert.same({ first, clock, clock - 10 }, { restore.first_at, restore.stopped_at, restore.since })
				assert.same({ 60000 }, armed(), "one cap, from the first trigger")
				stop_tv()
				fire()
				assert.equal(5, #puts, "one return")
				assert.equal(1, #decided)
			end)

			it("returns a lamp two sessions share once the last session holding it ends (RC104, PB8)", function()
				local OFFICE = E.area_rids.office
				managed[OFFICE] = true
				local function office(kind)
					return e:session_event(OFFICE, kind, { at = at(0), via = "director", seq = 1 })
				end
				assert.is_true(trigger("room_on", 0, "director"))
				assert.is_true(office("room_on"))
				assert.equal(TV, e:pre_sync(R.floor).session, "one capture per lamp, from the first area")
				start_tv()
				event(E.events.area_status("office", "active"))
				event(E.events.lamp_mode(E.office_lamps, "streaming"))
				fire()
				clock = clock + 60
				event(E.events.area_status("tv", "inactive"))
				event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar" }, "normal"))
				trigger("room_off", 0, "director")
				fire()
				assert.same({}, puts_of("floor"), "the Office still streams it")
				assert.equal(4, #puts)
				local cap = e:pre_sync(R.floor)
				assert.same({ OFFICE, true }, { cap and cap.session, cap and cap.streamed },
					"the Office's session holds it now")
				assert.equal(OFFICE, store[KEY] and next(store[KEY].areas), "and its record")
				assert.truthy(store[KEY].areas[OFFICE].lamps[R.floor])
				clock = clock + 60
				event(E.events.area_status("office", "inactive"))
				event(E.events.lamp_mode(E.office_lamps, "normal"))
				office("room_off")
				fire()
				assert.equal(1, #puts_of("floor"), "put back at the last session's return")
				assert.is_nil(e:pre_sync(R.floor))
			end)

			it("returns a shared lamp once when the other session never streams it (RC104, idle heir)", function()
				local OFFICE = E.area_rids.office
				managed[OFFICE] = true
				local function office(kind)
					return e:session_event(OFFICE, kind, { at = at(0), via = "director", seq = 1 })
				end
				assert.is_true(trigger("room_on", 0, "director"))
				assert.is_true(office("room_on"))
				start_tv()
				fire()
				clock = clock + 60
				stop_tv()
				trigger("room_off", 0, "director")
				fire()
				assert.same({}, puts_of("floor"), "the Office's open session holds it: not returned here")
				assert.equal(4, #puts)
				local cap = e:pre_sync(R.floor)
				assert.equal(OFFICE, cap and cap.session, "the capture passed to the Office")
				clock = clock + 60
				office("room_off")
				fire()
				assert.equal(1, #puts_of("floor"), "returned once, at the Office's return")
				assert.is_nil(e:pre_sync(R.floor))
			end)

			it("drops nothing on a STATE: the box's room view off before or after the room_off changes nothing", function()
				film(1)
				rooms[TV] = "off"
				event(E.events.lamp_state({}))
				trigger("room_off", 0, "director")
				event(E.events.lamp_state({}))
				fire()
				assert.equal(5, #puts)
			end)
		end)

		describe("a hello (DD23)", function()
			it("drops a capture taken with the room on, nothing sent, and says so", function()
				film(1)
				e:session_hello(TV, "off")
				fire()
				assert.same({}, puts)
				assert.is_nil(e:pre_sync(R.tv_left))
				assert.equal("held room state dropped: the room went off unseen; 5 lamps stay as the TV left them",
					held[#held].note)
				assert.equal("Living Room TV: nothing held", held[#held].text)
			end)

			it("drops one taken with the room unknown, keeps one taken with the room off, and keeps any on a hello of on",
				function()
				trigger("user_enable", 0, "programming")
				assert.equal("unknown", e.sessions[TV].room_at)
				e:session_hello(TV, "on")
				assert.is_not_nil(e.sessions[TV])
				e:session_hello(TV, "off")
				assert.is_nil(e.sessions[TV])
				rooms[TV] = "off"
				trigger("user_enable", 0, "navigator")
				assert.equal("off", e.sessions[TV].room_at, "a click session (RC100)")
				e:session_hello(TV, "off")
				assert.is_not_nil(e.sessions[TV])
			end)

			it("never drops an armed return: it runs", function()
				film(1)
				trigger("room_off", 0, "director")
				e:session_hello(TV, "off")
				fire()
				assert.equal(5, #puts)
			end)
		end)

		describe("the drops (2.2 step 5)", function()
			it("drops a session older than SESSION_MAX_H at a resync, nothing sent", function()
				film(1)
				clock = clock + 15 * 3600
				fetch()
				assert.is_nil(e.sessions[TV])
				assert.same({}, puts)
				assert.equal("held room state dropped: older than 14 hours; 5 lamps stay as they are", held[#held].note)
			end)

			it("drops at Forget Pairing or an area change, a waiting return included, nothing sent", function()
				film(1)
				trigger("room_off", 0, "director")
				e:session_forget(TV)
				fire()
				assert.same({}, puts)
				assert.equal("held room state dropped: the pairing changed", held[#held].note)
				assert.same({ KEY }, deletes)
			end)
		end)

		describe("persistence (2.3, DD12)", function()
			it("writes the record at the capture, at the first lamp that streams and at the arming, debouncing the rest",
				function()
				trigger("room_on", 0, "director")
				assert.equal(1, #writes)
				assert.equal("on", store[KEY].areas[TV].room_at)
				assert.equal("001788fffe123abc", store[KEY].hue_bridge_id)
				start_tv()
				assert.equal(2, #writes, "the first lamp that streams writes at once")
				assert.same({ 5000 }, armed(), "the later flips once, debounced")
				fire()
				assert.equal(3, #writes)
				stop_tv()
				trigger("room_off", 0, "director")
				assert.equal(4, #writes)
				assert.equal(clock, store[KEY].areas[TV].return_armed_at)
			end)

			it("writes a tombstone at the end when the context has no persist_delete", function()
				e = session_ctx({ persist_delete = false })
				e.ctx.persist_delete = nil
				fetch()
				film(1)
				trigger("room_off", 0, "director")
				fire()
				assert.same({}, store[KEY])
				assert.same({}, deletes)
			end)

			it("applies a valid record after a restart once the box's hello does not contradict it", function()
				facts = { [R.tv_left] = FACT }
				film(1)
				e:stop()
				e = session_ctx()
				fetch()
				assert.is_nil(e:pre_sync(R.tv_left), "it waits for the hello")
				e:session_hello(TV, "on")
				local cap = e:pre_sync(R.tv_left)
				assert.same({ "session", true, "Evening" }, { cap.source, cap.streamed, cap.scene.name })
				trigger("room_off", 0, "director")
				fire()
				assert.equal(5, #puts)
			end)

			it("keeps the record through a first resync whose light read failed, and applies it at the next", function()
				film(1)
				e:stop()
				local models = lights.models
				lights.models = {}  -- the lights GET failed: no lamp is known yet
				e = session_ctx()
				fetch()
				e:session_hello(TV, "on")
				assert.same({}, deletes, "not judged against lamps nobody has read")
				assert.truthy(store[KEY])
				lights.models = models
				fetch()
				assert.equal("session", e:pre_sync(R.tv_left).source)
			end)

			it("neither overwrites the unread record nor lets it replace a session opened before it was read", function()
				film(1)
				e:stop()
				local before = store[KEY]
				local models = lights.models
				lights.models = {}
				e = session_ctx()
				fetch()
				writes = {}
				trigger("user_enable", 0, "navigator")
				assert.equal(before, store[KEY], "the stored record is not overwritten while it is unread")
				assert.same({}, writes)
				lights.models = models
				fetch()
				assert.equal("navigator", e.sessions[TV].via, "the session opened since the start is newer")
				assert.equal("user_enable", store[KEY].areas[TV].trigger, "and is stored once the record was read")
			end)

			it("meets a hello heard before the first resync", function()
				film(1)
				e:stop()
				e = session_ctx()
				e:session_hello(TV, "on")
				fetch()
				assert.equal("session", e:pre_sync(R.tv_left).source)
			end)

			it("uses no record of another bridge, and none at all means first sight", function()
				film(1)
				e:stop()
				hue_id = "001788fffe000000"
				e = session_ctx()
				fetch()
				e:session_hello(TV, "on")
				assert.is_nil(e.sessions[TV])
				assert.truthy(saw("the room's light held before the restart is not used"))
				assert.same({ KEY }, deletes)
			end)

			-- #637 F2: the record says the lamp streamed; its normal report came before the restart.
			it("counts a person's Hue-side change after a restart as a word: the lamp is left as they set it", function()
				settings = { up_ms = 10000, away_ms = 5000, warm_level = 40 }
				film(1)
				e:stop()
				e = session_ctx()
				fetch()
				e:session_hello(TV, "on")
				clock = clock + 130
				event(E.events.lamp_state({ tv_left = { on = false } }))
				clock = clock + 5
				trigger("room_off", 0, "director")
				fire()
				assert.same({}, puts_of("tv_left"), "the change reached it")
				for _, key in ipairs({ "tv_strip", "tv_right", "tv_bar", "floor" }) do
					assert.same({ { on = { on = false }, dynamics = { duration = 5000 } } }, puts_of(key), key)
				end
			end)

			it("counts no read after a restart as a word, nor the end of a stream that still ran then", function()
				trigger("room_on", 0, "director")
				start_tv()
				fire()
				e:stop()
				answers[CONFIG_PATH] = configuration({ tv = "active" })
				e = session_ctx()
				fetch()
				e:session_hello(TV, "on")
				clock = clock + 5
				event(E.events.area_status("tv", "inactive"))
				local model = lights.models[R.tv_left]
				local before = copy(model)
				model.streaming = false
				e:lamp_changed(R.tv_left, { "brightness" })  -- its normal report's own fields, before lamp_mode
				assert.is_false(e:said(SET, 0), "what the normal report carries")
				e:lamp_mode(R.tv_left, false, before)
				event(E.events.lamp_mode(E.tv_lamps, "normal"))

				e:stop()
				answers[CONFIG_PATH] = configuration({ tv = "inactive" })
				model.brightness = 33  -- a GET's answer replaces the models and tells no change
				e = session_ctx()
				fetch()
				e:session_hello(TV, "on")
				model.brightness = 34
				fetch()
				assert.is_false(e:said(SET, 0), "the resync's reads")
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				assert.is_true(e:said({ R.tv_left }, 0), "a change after them")
			end)

			-- #637 F3: the floor lamp is in both areas. The Office's session holds it and streams on; its
			-- room_off is lost, so the hello after a restart drops that session, and the lamp's first-sight
			-- capture joins the TV's session when the TV syncs. `filmed`: the TV's lamps streamed before.
			local function floor_joins(filmed)
				local OFFICE = E.area_rids.office
				managed[OFFICE] = true
				e:session_event(OFFICE, "room_on", { at = at(), via = "director", seq = 1 })
				event(E.events.area_status("office", "active"))
				event(E.events.lamp_mode(E.office_lamps, "streaming"))
				trigger("room_on", 0, "director")
				if filmed then
					event(E.events.area_status("tv", "active"))
					event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar" }, "streaming"))
					event(E.events.area_status("tv", "inactive"))
					event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar" }, "normal"))
				end
				fire()
				local function restart()
					e:stop()
					e = session_ctx()
					fetch()
					e:session_hello(TV, "on")
					e:session_hello(OFFICE, "off")
				end
				answers[CONFIG_PATH] = configuration({ office = "active" })
				restart()
				assert.is_nil(e.sessions[OFFICE])
				assert.same({ "first_sight", true }, { e:pre_sync(R.floor).source, e:pre_sync(R.floor).streamed })
				writes = {}
				event(E.events.area_status("tv", "active"))
				return restart
			end

			it("writes the record when a lamp that already streamed joins the session: a second restart keeps it",
				function()
				local restart = floor_joins(true)
				assert.same({}, writes)
				assert.same({ 5000 }, armed(), "debounced: a lamp of the session has streamed already")
				answers[CONFIG_PATH] = configuration({ office = "active", tv = "active" })
				restart()
				event(E.events.area_status("office", "inactive"))
				event(E.events.lamp_mode(E.office_lamps, "normal"))
				trigger("room_off", 0, "director")
				event(E.events.area_status("tv", "inactive"))
				puts = {}
				fire()
				assert.equal(1, #puts_of("floor"))
				assert.equal(1, #puts_of("tv_left"))
			end)

			it("writes it at once when the lamp that joins is the session's first that streamed", function()
				floor_joins(false)
				assert.equal(1, #writes)
				assert.is_true(store[KEY].areas[TV].lamps[R.floor].streamed)
				assert.same({}, armed())
			end)

			it("runs an armed return once after a restart inside its wait, and drops an older one", function()
				trigger("room_on", 0, "director")
				start_tv()
				trigger("room_off", 0, "director")  -- armed while the stream still runs
				e:stop()
				event(E.events.lamp_mode(E.tv_lamps, "normal"))
				clock = clock + 30
				e = session_ctx()
				fetch()
				e:session_hello(TV, "off")
				fire()
				assert.equal(5, #puts)
				fire()
				assert.equal(5, #puts, "once")

				puts = {}
				trigger("room_on", 0, "director")
				start_tv()
				trigger("room_off", 0, "director")
				e:stop()
				event(E.events.lamp_mode(E.tv_lamps, "normal"))
				clock = clock + 200
				e = session_ctx()
				fetch()
				e:session_hello(TV, "off")
				fire()
				assert.same({}, puts)
				assert.truthy(held[#held].note:find("held room state dropped", 1, true))
			end)

			it("keeps the room_off's wall sensor verdict for a return resumed after a restart (RC133)", function()
				trigger("room_on", 0, "director")
				start_tv()
				trigger("room_off", 0, "director", { ambient = "bright" })
				assert.equal("bright", store[KEY].areas[TV].return_ambient)
				e:stop()
				event(E.events.lamp_mode(E.tv_lamps, "normal"))
				clock = clock + 30
				e = session_ctx()
				fetch()
				e:session_hello(TV, "off")
				brights = {}
				fire()
				assert.equal(5, #puts)
				assert.truthy(#brights > 0)
				for _, b in ipairs(brights) do
					assert.same({ "bright", "return" }, { b.ambient, b.phase })
				end
			end)
		end)

		describe("the ring (2.3)", function()
			it("is seeded at the first resync: a lamp that never changed has its baseline", function()
				assert.equal(60, e:view_at(R.tv_left, 1).brightness)
				clock = clock + 100
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				assert.equal(60, e:view_at(R.tv_left, clock - 1).brightness)
				assert.equal(20, e:view_at(R.tv_left, clock).brightness)
			end)

			it("takes a change the stream missed at a full resync", function()
				clock = clock + 100
				lights.models[R.tv_left].brightness = 33
				fetch()
				assert.equal(60, e:view_at(R.tv_left, clock - 1).brightness)
				assert.equal(33, e:view_at(R.tv_left, clock).brightness)
			end)

			it("gives the model's present view with no ring (no box manages an area)", function()
				e = new_e()
				fetch()
				lights.models[R.tv_left].brightness = 33
				assert.equal(33, e:view_at(R.tv_left, 1).brightness)
			end)

			it("keeps one view per RING_SPACING_S while a dynamic scene animates the lamp", function()
				dynamic[R.tv_left] = true
				clock = clock + 100
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				clock = clock + 2
				event(E.events.lamp_state({ tv_left = { brightness = "25.0" } }))
				assert.equal(20, e:view_at(R.tv_left, clock - 1).brightness, "one entry per RING_SPACING_S")
				assert.equal(25, e:view_at(R.tv_left, clock).brightness, "the newest view held apart, never lost")
				clock = clock + 5
				event(E.events.lamp_state({ tv_left = { brightness = "30.0" } }))
				assert.equal(30, e:view_at(R.tv_left, clock).brightness)
			end)
		end)

		describe("words (2.5)", function()
			it("are every command asked, held or not, whatever it carries", function()
				e:asked(R.desk, nil)
				assert.is_true(e:said({ R.desk }, clock))
				assert.is_false(e:said({ R.desk }, clock + 1))
				e:asked(R.shelf, { on = false }, "refused")
				assert.is_true(e:said({ [R.shelf] = true }, clock))
			end)

			it("count a hold given to a streaming lamp", function()
				start_tv()
				clock = clock + 1
				e:asked(R.tv_left, nil, "refused")
				assert.is_true(e:said({ R.tv_left }, clock))
			end)

			it("are a Hue-side change only while an area is active, kept, held or waiting", function()
				event(E.events.lamp_state({ desk = { brightness = "50.0" } }))
				assert.is_false(e:said({ R.desk }, 0))
				trigger("room_on", 0, "director")
				event(E.events.lamp_state({ desk = { brightness = "60.0" } }))
				assert.is_true(e:said({ R.desk }, 0))
			end)

			it("are no animation of a dynamic scene over a non-streamed lamp, but its on flip is", function()
				trigger("room_on", 0, "director")
				dynamic[R.desk] = true
				event(E.events.lamp_state({ desk = { brightness = "50.0" } }))
				assert.is_false(e:said({ R.desk }, 0))
				event(E.events.lamp_state({ desk = { on = true } }))
				assert.is_true(e:said({ R.desk }, 0))
			end)

			it("are not this module's own echo, nor Hue's late re-read of its fade", function()
				trigger("room_on", 0, "director")
				local body = { on = { on = true }, dimming = { brightness = 50 }, dynamics = { duration = 10000 } }
				assert.is_true(e:send_back(R.desk, body))
				e:sending(R.desk, body)
				clock = clock + 1
				e:sent(R.desk, body)
				clock = clock + 20  -- the answer plus 3 plus the fade of 10 plus 10: 23 s
				event(E.events.lamp_state({ desk = { brightness = "57.0" } }))
				assert.is_false(e:said({ R.desk }, 0))
				clock = clock + 5
				event(E.events.lamp_state({ desk = { brightness = "40.0" } }))
				assert.is_true(e:said({ R.desk }, 0))
			end)

			it("come from scene_word for each lamp, not for the lamp's own captured scene", function()
				facts = { [R.tv_left] = FACT }
				trigger("room_on", 0, "director")
				assert.equal(1, e:scene_word({ R.tv_left, R.tv_bar }, SCENE))
				assert.is_true(e:said({ R.tv_bar }, clock))
				assert.is_false(e:said({ R.tv_left }, clock))
				assert.equal(2, e:scene_word({ [R.tv_left] = true, [R.tv_bar] = true }, SCENE2))
			end)

			it("count a Hue-side change of a held lamp that never streamed", function()
				trigger("room_on", 0, "director")
				clock = clock + 1
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				assert.is_true(e:said({ R.tv_left }, clock))
			end)

			it("start at the area's first start in the session: a Watch macro's command before it is not one (RC37)",
				function()
				local t0 = clock
				trigger("room_on", 0, "director")
				clock = t0 + 2
				e:asked(R.tv_left, { brightness = 20 })
				clock = t0 + 4
				start_tv()
				clock = t0 + 5
				stop_tv()
				clock = t0 + 6
				trigger("room_off", 0, "director")
				fire()
				assert.is_false(last_input.said({ R.tv_left }))
				assert.is_false(last_input.lamps[2].reached)
			end)

			it("count a Hue dimmer's Goodnight 6 s before the trigger (RC84): no warm white", function()
				settings = { up_ms = 10000, away_ms = 5000, warm_level = 40 }
				film(10)
				event(E.events.lamp_state({ shelf = { on = false } }))
				clock = clock + 6
				trigger("room_off", 0, "director")
				fire()
				assert.is_true(last_input.said(last_input.sync_scope))
				for _, key in ipairs(E.tv_lamps) do
					assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, puts_of(key)[1], key)
				end
			end)

			it("override a change after a self-stop and before since (RD1)", function()
				film(1)
				clock = clock + 20
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" } }))
				clock = clock + 100
				trigger("room_off", 0, "director")
				fire()
				assert.is_false(last_input.lamps[2].reached)
				assert.equal(1, #puts_of("tv_left"))
			end)
		end)

		describe("the tree through the plan (2.2 to 2.6)", function()
			before_each(function()
				settings = { up_ms = 10000, away_ms = 5000, warm_level = 40 }
			end)

			it("recalls a scene that covers the lamps, with the come-up time, and puts nothing to them", function()
				facts = {}
				for _, key in ipairs(E.tv_lamps) do
					facts[R[key]] = FACT
				end
				scenes_now[SCENE] = { exists = true, smart = false, name = "Evening", group_rid = ROOM, group_type = "room",
					group_name = "Living Room", scope = { set = room_set, n = 6, complete = true, all = false },
					level_design = 60 }
				film(30)
				trigger("room_off", 0, "director")
				fire()
				assert.equal(1, #recalls)
				assert.equal(SCENE, recalls[1].rid)
				assert.same({ action = "static", duration = 10000 }, recalls[1].opts)
				assert.same({}, puts)
				assert.same({}, decided, "the decision completes at the answer")
				recalls[1].done("ok")
				assert.equal("restored", decided[1].result)
				assert.same({ "Living Room TV", 5, "scene" }, { restored[1].name, restored[1].count, restored[1].how })
				assert.truthy(saw("Lights put back after the sync: Living Room TV (scene Evening recalled for Living Room, "
					.. "6 lamps, up over 10 s)"))
			end)

			it("is not cancelled by a dynamic scene animating a lamp of the scope that never streamed (RC78)", function()
				for _, key in ipairs(E.tv_lamps) do
					facts[R[key]] = FACT
				end
				scenes_now[SCENE] = { exists = true, smart = false, name = "Evening", group_rid = ROOM, group_type = "room",
					scope = { set = room_set, n = 6, complete = true, all = false }, level_design = 60 }
				dynamic[R.shelf] = true
				film(30)
				event(E.events.lamp_state({ shelf = { brightness = "70.0" } }))
				trigger("room_off", 0, "director")
				clock = clock + 2
				event(E.events.lamp_state({ shelf = { brightness = "80.0" } }))
				fire()
				assert.equal(1, #recalls)
				assert.is_false(e:said({ R.shelf }, 0))
			end)

			it("turns every uncovered lamp off in a bright room, on or off before (DD22)", function()
				verdict = { bright = true, source = "sun", sensor = false }
				film(30)
				trigger("room_off", 0, "director")
				fire()
				for _, key in ipairs(E.tv_lamps) do
					assert.same({ { on = { on = false }, dynamics = { duration = 5000 } } }, puts_of(key), key)
				end
				assert.equal("return", brights[#brights].phase)
			end)

			it("brings an uncovered lamp to warm white in a dim room", function()
				film(30)
				trigger("room_off", 0, "director", { ambient = "dim" })
				fire()
				assert.same({ { on = { on = true }, dimming = { brightness = 40 }, color_temperature = { mirek = 370 },
					dynamics = { duration = 10000 } } }, puts_of("tv_right"))
				assert.equal("dim", brights[#brights].ambient, "the box's verdict at the return")
				assert.truthy(saw("warm white 40 %: the room is dim (sun)"))
			end)

			it("puts each lamp back to its own state with the fades under Put each lamp back only", function()
				after = "Put each lamp back only"
				facts = { [R.tv_left] = FACT }
				film(30)
				trigger("room_off", 0, "director")
				fire()
				assert.same({}, recalls)
				local left = puts_of("tv_left")[1]
				assert.same({ duration = 10000 }, left.dynamics)
				assert.same({ brightness = 60 }, left.dimming)
				assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, puts_of("tv_right")[1])
				assert.equal("before", restored[1].how)
			end)

			it("puts nothing to a lamp a command reached since since, and says yielded when nothing went", function()
				for _, key in ipairs(E.tv_lamps) do
					facts[R[key]] = nil
				end
				film(30)
				for _, key in ipairs(E.tv_lamps) do
					e:asked(R[key], { on = false })
				end
				trigger("room_off", 0, "director")
				fire()
				assert.same({}, puts)
				assert.equal("yielded", decided[1].result)
				assert.same({}, restored)
			end)
		end)

		describe("executing the plan (2.4, 2.7)", function()
			local function bodies(keys)
				local out = {}
				for i, key in ipairs(keys) do
					out[i] = { rid = R[key], body = { on = { on = true }, dimming = { brightness = 10 * i } } }
				end
				return out
			end

			local function recall(scene, keys, extra)
				local lamps = {}
				for i, key in ipairs(keys) do
					lamps[i] = R[key]
				end
				local r = { scene = scene, kind = "scene", action = "static", duration_ms = 10000, name = "Evening",
					group_rid = ROOM, lamps = lamps, fallback = bodies(keys) }
				for k, v in pairs(extra or {}) do
					r[k] = v
				end
				return r
			end

			local function plan_of(p)
				p.recalls, p.activations = p.recalls or {}, p.activations or {}
				p.late_scenes, p.puts, p.skipped = p.late_scenes or {}, p.puts or {}, p.skipped or {}
				p.report = p.report or {}
				return p
			end

			it("counts the lamps a failed recall's fallback put back in Last Put-Back (2.9)", function()
				scripted = function()
					return plan_of({ recalls = { recall(SCENE, { "tv_left", "tv_bar" }) } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				recalls[1].done("failed", "500")
				assert.equal(2, #puts)
				assert.equal("restored", decided[1].result)
				assert.equal("Living Room TV: 2 lamps as before", entertainment.short_text({ name = "Living Room TV" },
					decided[1].detail))
			end)

			it("counts the lamps of #602's put-back (no session) in Last Put-Back (2.9)", function()
				managed[TV] = nil
				start_tv()
				clock = clock + 60
				stop_tv()
				fire()
				assert.equal(5, #puts)
				assert.equal("restored", decided[1].result)
				assert.equal("Living Room TV: 5 lamps as before", entertainment.short_text({ name = "Living Room TV" },
					decided[1].detail))
			end)

			it("chains recalls whose scopes overlap and starts the others at once", function()
				scripted = function()
					return plan_of({ recalls = { recall(SCENE, { "tv_left", "tv_bar" }), recall(SCENE2, { "tv_bar" }),
						recall("9dae0fa1-0000-4000-8000-0000000sc003", { "floor" }) } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				assert.same({ SCENE, "9dae0fa1-0000-4000-8000-0000000sc003" }, { recalls[1].rid, recalls[2].rid })
				recalls[1].done("ok")
				assert.equal(SCENE2, recalls[3].rid)
				recalls[2].done("ok")
				assert.same({}, decided)
				recalls[3].done("superseded")
				assert.equal(1, #decided)
				assert.equal(3, restored[1].count, "two lamps and one; the superseded scene sent nothing")
				assert.same({}, puts)
			end)

			it("runs the ladder's rungs on an ok: after_puts checked again, then the repeat, which completes the decision",
				function()
				scripted = function()
					return plan_of({ recalls = { recall(SCENE, { "tv_left", "tv_bar" }, { repeat_after_s = 2,
						after_puts = bodies({ "tv_left", "tv_bar" }) }) } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				recalls[1].done("ok")
				assert.same({ R.tv_left, R.tv_bar }, put_rids())
				assert.same({ 2000 }, armed())
				assert.same({}, decided, "not complete before the repeat is issued")
				fire()
				assert.same({ SCENE, SCENE }, { recalls[1].rid, recalls[2].rid })
				assert.equal(1, #decided)

				puts, recalls = {}, {}
				film(1)
				trigger("room_off", 0, "director")
				fire()
				e:asked(R.tv_bar, { on = false })
				recalls[1].done("ok")
				assert.same({ R.tv_left }, put_rids(), "the lamp a command reached is skipped")
				fire()
				assert.equal(1, #recalls, "nor recalled again over the person's word")
				assert.truthy(saw("is not recalled again: a command came meanwhile"))
				assert.equal(2, #decided)
			end)

			it("recalls a person's late scene again through ctx.recall, its lamps put back when it cannot go (PB11)", function()
				local again = {}
				e = session_ctx({ recall = function(rid)
					again[#again + 1] = rid
					return rid == SCENE
				end })
				fetch()
				scripted = function()
					return plan_of({ late_scenes = { { scene = SCENE, lamps = { R.tv_left }, fallback = bodies({ "tv_left" }) },
						{ scene = SCENE2, lamps = { R.tv_bar }, fallback = bodies({ "tv_bar" }) } } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				assert.same({ SCENE, SCENE2 }, again)
				assert.same({ R.tv_bar }, put_rids(), "SCENE2 could not go: its lamp's own put-back")
				assert.same({ 2, "mixed" }, { restored[1].count, restored[1].how })
			end)

			it("sends a failed recall's fallback, and one that cannot start at once", function()
				scripted = function()
					return plan_of({ recalls = { recall(SCENE, { "tv_left", "tv_bar" }) } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				recalls[1].done("failed", "404")
				assert.same({ R.tv_left, R.tv_bar }, put_rids())
				assert.truthy(saw("scene Evening not recalled: the bridge did not answer; lamps put back"))
				puts, decided = {}, {}
				recall_starts = false
				film(1)
				trigger("room_off", 0, "director")
				fire()
				assert.same({ R.tv_left, R.tv_bar }, put_rids())
				assert.equal(1, #decided)
			end)

			it("checks every deferred send again: a command meanwhile keeps its lamp out of a fallback", function()
				scripted = function()
					return plan_of({ recalls = { recall(SCENE, { "tv_left", "tv_bar" }) } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				e:asked(R.tv_left, { on = false })
				recalls[1].done("failed")
				assert.same({ R.tv_bar }, put_rids())
				assert.truthy(saw("1 lamp not put back: a command came meanwhile"))
			end)

			it("cancels a chained recall for its scope on a newer word, its lamps put back as checked", function()
				scripted = function()
					return plan_of({ recalls = { recall(SCENE, { "tv_left", "tv_bar" }), recall(SCENE2, { "tv_bar", "floor" }) } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				e:asked(R.floor, { on = false })
				recalls[1].done("ok")
				assert.equal(1, #recalls, "the second is not sent")
				assert.same({ R.tv_bar }, put_rids(), "its lamps' fallback, the floor lamp's word kept")
				assert.truthy(saw("scene Evening not recalled: a command came as the room went off"))
			end)

			it("activates the Advanced Lighting scene after the last recall's answer, once", function()
				als_mod.ENABLED = true
				als_fact = { id = 7, name = "Movie Mix", cover = { [R.floor] = true }, hue_scenes = {} }
				als_answer = { true, nil, { [R.floor] = true } }
				activate_answer = "ok"
				scripted = function(input)
					assert.is_true(input.als.ok)
					assert.is_true(input.als_enabled)
					return plan_of({ recalls = { recall(SCENE, { "tv_left" }) },
						activations = { { id = 7, name = "Movie Mix", lamps = { R.floor }, fallback = bodies({ "floor" }) } } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				assert.same({}, activations, "not before the recall answers")
				recalls[1].done("ok")
				assert.equal(1, #activations)
				assert.equal(7, activations[1].fact.id)
				assert.equal(2, restored[1].count)
				assert.equal("scene", restored[1].how)
				e:asked(R.floor, { brightness = 70 })
				assert.is_false(e:said({ R.floor }, clock), "its own burst")
				clock = clock + 6
				e:asked(R.floor, { brightness = 70 })
				assert.is_true(e:said({ R.floor }, clock), "a person's command after it")
			end)

			it("sends the activation's fallback when it fails or is refused", function()
				als_mod.ENABLED = true
				als_fact = { id = 7, name = "Movie Mix", cover = { [R.floor] = true }, hue_scenes = {} }
				als_answer = { true, nil, { [R.floor] = true } }
				activate_answer = "failed"
				scripted = function()
					return plan_of({ activations = { { id = 7, name = "Movie Mix", lamps = { R.floor },
						fallback = bodies({ "floor" }) } } })
				end
				film(1)
				trigger("room_off", 0, "director")
				fire()
				assert.same({ R.floor }, put_rids())
				assert.truthy(saw("Advanced Lighting scene Movie Mix not activated: the agent did not answer; 1 lamp put back"))
				puts = {}
				activate_answer, activate_sent = nil, false
				film(1)
				trigger("room_off", 0, "director")
				fire()
				assert.same({ R.floor }, put_rids())
			end)

			it("asks the agent nothing at the return while als.ENABLED is false", function()
				als_fact = { id = 7, name = "Movie Mix", cover = { [R.floor] = true } }
				als_mod.ENABLED = true
				trigger("room_on", 0, "director")
				als_mod.ENABLED = false
				clock = clock + 5
				start_tv()
				stop_tv()
				trigger("room_off", 0, "director")
				scripted = function(input)
					assert.is_nil(input.als)
					assert.is_false(input.als_enabled)
					return plan_of({})
				end
				fire()
				assert.equal("nothing", decided[1].result)
			end)
		end)

		describe("fades and After A Sync Ends", function()
			it("keep #602's put-back of a lamp a running dynamic scene animates after its stream, not of one turned off",
				function()
				managed[TV] = false
				dynamic[R.tv_left], dynamic[R.tv_bar] = true, true
				start_tv()
				stop_tv()
				event(E.events.lamp_state({ tv_left = { brightness = "20.0" }, tv_bar = { on = false } }))
				fire()
				assert.equal(1, #puts_of("tv_left"), "the animation is no change that reached it (2.5)")
				assert.same({}, puts_of("tv_bar"), "an on flip is")
			end)

			it("give #602's put-back the two properties' fades by end state", function()
				settings = { up_ms = 10000, away_ms = 5000, warm_level = 40 }
				managed[TV] = false
				start_tv()
				stop_tv()
				fire()
				assert.same({ duration = 10000 }, put_for("tv_left").body.dynamics)
				assert.same({ duration = 5000 }, put_for("tv_right").body.dynamics)
				assert.equal("restored", decided[1].result)
			end)

			it("puts back at every stop under Put each lamp back only when no session is open", function()
				after = "Put each lamp back only"
				assert.equal("Put each lamp back only", e:after_sync())
				managed[TV] = false
				start_tv()
				stop_tv()
				fire()
				assert.equal(5, #puts)
			end)

			it("holds nothing under As Hue decides, and drops a held capture at the next trigger", function()
				trigger("room_on", 0, "director")
				after = "As Hue decides"
				trigger("room_off", 0, "director")
				assert.is_nil(e.sessions[TV])
				fire()
				assert.same({}, puts)
				assert.same({}, decided)
			end)
		end)

		describe("texts (2.9)", function()
			local area = { name = "Living Room TV" }

			it("restored_text gives the pieces after the lamps' clause, or alone for a scene", function()
				local detail = { recalled = { { name = "Evening", lamps = 6 } }, up_s = 10,
					off = { n = 2, bright = 1, scene = 1, source = "light sensor" }, warm = { n = 1, source = "sun" },
					warm_level = 40, activated = { name = "Evening", lamps = 3, others = 2 },
					notes = { "1 lamp not put back: it was unreachable" } }
				assert.equal("Lights put back after the sync: Living Room TV (scene Evening recalled, 6 lamps, up over 10 s; "
					.. "Advanced Lighting scene Evening activated: 3 lamps and 2 other loads; 1 lamp off: the room is bright "
					.. "(light sensor); 1 lamp off: the room is back in its scene; 1 lamp warm white 40 %: the room is dim "
					.. "(sun); 1 lamp not put back: it was unreachable)", entertainment.restored_text(area, 12, "scene", detail))
				assert.equal("Lights put back after the sync: Living Room TV (2 lamps, their state from before the sync; "
					.. "scene Evening recalled at 40 %: the room was dimmed)", entertainment.restored_text(area, 2, "before",
					{ recalled = { { name = "Evening", lamps = 4, level = 40 } } }))
				assert.equal("Lights put back after the sync: Living Room TV (1 lamp; 1 lamp warm white 40 %: the room is "
					.. "dim (sun))", entertainment.restored_text(area, 1, nil, { warm = { n = 1 }, warm_level = 40 }))
				assert.equal("Lights put back after the sync: Living Room TV (5 lamps, their state from before the sync)",
					entertainment.restored_text(area, 5, "before"), "no detail: #602's text")
			end)

			it("names the room or zone a scene came back for, and counts its whole scope (2.9)", function()
				assert.equal("Lights put back after the sync: Living Room TV (scene Evening recalled for Living Room, 6 lamps, "
					.. "up over 10 s; scene Golden hours activated for Living Room)",
					entertainment.restored_text(area, 5, "scene", { up_s = 10, recalled = {
						{ name = "Evening", group_name = "Living Room", lamps = 5, scope_n = 6 },
						{ name = "Golden hours", kind = "smart", group_name = "Living Room", lamps = 5, scope_n = 6 } } }))
			end)

			it("short_text and held_text are one line each, the scene's name capped first", function()
				assert.equal("Living Room TV: scene Evening back, 1 lamp warm white",
					entertainment.short_text(area, { recalled = { { name = "Evening" } }, warm = { n = 1 } }))
				assert.equal("Living Room TV: a command came: nothing put back",
					entertainment.short_text(area, { result = "yielded" }))
				local long = string.rep("Evening ", 20)
				assert.is_true(#entertainment.short_text({ name = string.rep("Room ", 30) },
					{ recalled = { { name = long } } }) <= 75)
				assert.equal("Living Room TV: nothing held", entertainment.held_text(area, nil))
				assert.equal("Living Room TV: scene Evening, 6 lamps",
					entertainment.held_text(area, { n = 6, scene_name = "Evening" }))
				assert.equal("Living Room TV: Advanced Lighting scene Evening, 4 lamps",
					entertainment.held_text(area, { n = 4, als = { name = "Evening" } }))
				assert.equal("Living Room TV: 4 lamps, no scene", entertainment.held_text(area, { n = 4 }))
				assert.is_true(#entertainment.held_text(area, { n = 4, scene_name = long }) <= 75)
			end)

			it("session_text reads the held state of an area", function()
				facts = { [R.tv_left] = FACT, [R.tv_bar] = FACT }
				assert.equal("Living Room TV: nothing held", e:session_text(TV))
				trigger("room_on", 0, "director")
				assert.equal("Living Room TV: scene Evening, 5 lamps", e:session_text(TV))
			end)
		end)
	end)
end)
