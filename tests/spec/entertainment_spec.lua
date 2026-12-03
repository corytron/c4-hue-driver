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

-- 2.0 beta stage 1 (#514): docs/hdmi-sync-stage1-design.md §4.2 to §4.4, the
-- bridge's entertainment areas and the restore after a sync.
describe("bridge.entertainment", function()
	local entertainment, e, lights, answers, requests, timers, streams, changes, puts, restored, after, lines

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
			on_restored = function(area, count) restored[#restored + 1] = { name = area.name, count = count } end,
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

	-- What the lights module does with a container (contract §4.5): each light
	-- item merged, lamp_mode when its `streaming` changed, settle at the end.
	local function lights_take(container)
		for _, item in ipairs(container.data) do
			local model = item.type == "light" and lights.models[item.id] or nil
			if model then
				local before = copy(model)
				hue_model.update(model, item)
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

	-- It stops: its status, its lamps' mode, then Hue's own end state.
	local function stop_tv(end_state)
		event(E.events.area_status("tv", "inactive"))
		event(E.events.lamp_mode(E.tv_lamps, "normal"))
		if end_state then
			event(E.events.lamp_state(end_state))
		end
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		package.loaded["bridge.entertainment"] = nil
		entertainment = require("bridge.entertainment")
		timers, requests, streams, changes, puts, restored = {}, {}, {}, {}, {}, {}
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
			assert.equal("Put the lights back", entertainment.PUT_BACK)
			assert.equal("As Hue decides", entertainment.AS_HUE)
			assert.same({ "Put the lights back", "As Hue decides" }, entertainment.AFTER_SYNC)
			assert.equal("another app", entertainment.OTHER_APP)
			assert.equal("Entertainment Areas", entertainment.ROW)
			assert.equal("None", entertainment.NONE)
			assert.equal(1, entertainment.BRIGHTNESS_MARGIN)
			assert.equal(0.002, entertainment.XY_MARGIN)
			assert.equal(2, entertainment.MIREK_MARGIN)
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

		it("fires no on_stream on the first fetch after load, and keeps an active area's lamps as they are (T2)", function()
			answers[CONFIG_PATH] = configuration({ tv = "active" })
			fetch()
			assert.same({}, streams)
			assert.is_true(e:areas()[1].streaming)
			local model = lights.models[E.rids.tv_left]
			assert.same({ on = true, brightness = 60, mirek = 370, color_mode = "ct", x = 0.4, y = 0.4 },
				e:pre_sync(E.rids.tv_left))
			assert.equal(model.brightness, e:pre_sync(E.rids.tv_left).brightness)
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
			assert.same({ 3000 }, armed(), "its lamps do not stream: the restore waits RESTORE_AFTER_S")
		end)

		it("starts the restore of a stop a resync finds", function()
			fetch()
			start_tv()
			lights.models[E.rids.tv_left].brightness = 100
			for _, key in ipairs(E.tv_lamps) do
				lights.models[E.rids[key]].streaming = false
				e:lamp_mode(E.rids[key], false, nil)
			end
			e:settle()
			assert.same({}, armed(), "the area still streams")
			fetch()
			assert.same({ "Living Room TV", false }, { streams[2].name, streams[2].started })
			fire()
			assert.equal(1, #puts)
			assert.same({ on = { on = true }, dimming = { brightness = 60 }, color_temperature = { mirek = 370 } },
				put_for("tv_left").body)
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

		it("keep the model from before the change as a lamp's pre-sync state", function()
			local rid = E.rids.tv_left
			local before = copy(lights.models[rid])
			lights.models[rid].brightness = 99
			e:lamp_mode(rid, true, before)
			assert.equal(60, e:pre_sync(rid).brightness)
		end)

		it("keep the current model at first sight, when there is no before (T2)", function()
			e:lamp_mode(E.rids.tv_bar, true, nil)
			assert.same({ on = true, brightness = 30, x = 0.6, y = 0.35, color_mode = "xy" }, e:pre_sync(E.rids.tv_bar))
			local kept = e:pre_sync(E.rids.tv_bar)
			kept.on = false
			assert.is_true(e:pre_sync(E.rids.tv_bar).on, "pre_sync gives a copy")
		end)

		it("keep the first pre-sync state when a lamp streams again before its restore", function()
			start_tv()
			event(E.events.area_status("tv", "inactive"))
			event(E.events.lamp_mode(E.tv_lamps, "normal"))
			event(E.events.lamp_state({ tv_left = { brightness = "100" } }))
			event(E.events.area_status("tv", "active"))
			assert.same({}, armed(), "the restore waits no longer")
			event(E.events.lamp_mode(E.tv_lamps, "streaming"))
			assert.equal(60, e:pre_sync(E.rids.tv_left).brightness, "from before the first stream")
		end)

		it("drop the state of a lamp that stops streaming in an area the bridge does not know", function()
			e:lamp_mode(E.rids.desk, true, nil)
			assert.truthy(e:pre_sync(E.rids.desk))
			e:lamp_mode(E.rids.desk, false, nil)
			assert.is_nil(e:pre_sync(E.rids.desk))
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

	describe("the restore", function()
		before_each(function()
			fetch()
		end)

		it("waits until no lamp of the area streams, then RESTORE_AFTER_S, then puts back what differs", function()
			start_tv()
			event(E.events.area_status("tv", "inactive"))
			assert.same({}, armed(), "its lamps still stream")
			event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar" }, "normal"))
			assert.same({}, armed(), "the floor lamp still streams")
			event(E.events.lamp_mode({ "floor" }, "normal"))
			assert.same({ 3000 }, armed())
			-- Hue's own end state (T7): within the margins, or off and off, nothing goes.
			event(E.events.lamp_state({
				tv_left = { brightness = "61.0" },           -- 1 apart: the same
				tv_right = { x = 0.5, y = 0.5 },             -- off before and after
				tv_bar = { x = 0.6015, y = 0.3515 },        -- 0.0015 apart: the same
				floor = { mirek = 303 },                     -- 3 apart: differs
			}))
			assert.same({}, puts, "nothing before the timer")
			fire()
			assert.equal(1, #puts)
			assert.same({ on = { on = true }, dimming = { brightness = 45.5 }, color_temperature = { mirek = 300 } },
				put_for("floor").body)
			assert.same({ { name = "Living Room TV", count = 1 } }, restored)
			for _, key in ipairs(E.tv_lamps) do
				assert.is_nil(e:pre_sync(E.rids[key]), "dropped: " .. key)
			end
		end)

		it("arms the timer at the stop when the lamps reported normal first", function()
			start_tv()
			event(E.events.lamp_mode(E.tv_lamps, "normal"))
			assert.same({}, armed(), "the area still streams")
			event(E.events.area_status("tv", "inactive"))
			assert.same({ 3000 }, armed())
		end)

		it("disarms the timer when a lamp of the area streams again, and arms it afresh after", function()
			start_tv()
			stop_tv()
			assert.same({ 3000 }, armed())
			event(E.events.lamp_mode({ "tv_left" }, "streaming"))
			assert.same({}, armed())
			event(E.events.lamp_mode({ "tv_left" }, "normal"))
			assert.same({ 3000 }, armed())
		end)

		it("puts back an off lamp with a bare off, a colour with its xy, a white with its mirek", function()
			start_tv()
			stop_tv({
				tv_strip = { on = true, brightness = "100", x = 0.5, y = 0.4 },
				tv_left = { on = true, brightness = "100", x = 0.5, y = 0.4 },
				tv_right = { on = true, brightness = "100", x = 0.5, y = 0.4 },
				tv_bar = { on = true, brightness = "100", x = 0.5, y = 0.4 },
				floor = { on = true, brightness = "100", x = 0.5, y = 0.4 },
			})
			fire()
			assert.equal(5, #puts)
			assert.same({ on = { on = true }, dimming = { brightness = 80 }, color = { xy = { x = 0.3127, y = 0.329 } } },
				put_for("tv_strip").body)
			assert.same({ on = { on = true }, dimming = { brightness = 60 }, color_temperature = { mirek = 370 } },
				put_for("tv_left").body)
			assert.same({ on = { on = false } }, put_for("tv_right").body)
			assert.same({ on = { on = true }, dimming = { brightness = 30 }, color = { xy = { x = 0.6, y = 0.35 } } },
				put_for("tv_bar").body)
			assert.same(rids_of(E.tv_lamps), { puts[1].rid, puts[2].rid, puts[3].rid, puts[4].rid, puts[5].rid })
			assert.same({ { name = "Living Room TV", count = 5 } }, restored)
		end)

		it("never applies what changed during the stream: the lamps go back to their state from before it", function()
			start_tv()
			-- A command the bridge stored during the stream [assumed, T3] shows in the model.
			event(E.events.lamp_state({ tv_left = { brightness = "10" } }))
			stop_tv({ tv_left = { brightness = "100" } })
			fire()
			assert.same({ brightness = 60 }, put_for("tv_left").body.dimming)
		end)

		it("sends nothing, and calls no on_restored, when every lamp is as it was", function()
			start_tv()
			stop_tv()
			fire()
			assert.same({}, puts)
			assert.same({}, restored)
			assert.is_nil(e:pre_sync(E.rids.tv_left), "dropped all the same")
		end)

		it("keeps a lamp shared with another area that still streams until that area stops too", function()
			start_tv()
			event(E.events.area_status("office", "active"))
			event(E.events.lamp_mode({ "desk", "shelf" }, "streaming"))
			event(E.events.area_status("tv", "inactive"))
			event(E.events.lamp_mode({ "tv_strip", "tv_left", "tv_right", "tv_bar" }, "normal"))
			assert.same({ 3000 }, armed(), "the floor lamp streams for the Office: it does not hold the TV's restore")
			event(E.events.lamp_state({ tv_left = { brightness = "100" }, floor = { brightness = "100" } }))
			fire()
			assert.same({ E.rids.tv_left }, { puts[1].rid })
			assert.equal(1, #puts, "not the floor lamp")
			assert.equal(45.5, e:pre_sync(E.rids.floor).brightness, "kept for the Office's restore")
			event(E.events.area_status("office", "inactive"))
			event(E.events.lamp_mode(E.office_lamps, "normal"))
			event(E.events.lamp_state({ floor = { brightness = "100" }, desk = { on = true } }))
			fire()
			assert.same({ dimming = { brightness = 45.5 }, color_temperature = { mirek = 300 }, on = { on = true } },
				put_for("floor").body)
			assert.same({ on = { on = false } }, put_for("desk").body)
			assert.same({ { name = "Living Room TV", count = 1 }, { name = "Office", count = 2 } }, restored)
			assert.is_nil(e:pre_sync(E.rids.floor))
		end)

		it("drops the pre-sync states without a PUT when After A Sync Ends is As Hue decides", function()
			after = "As Hue decides"
			start_tv()
			assert.truthy(e:pre_sync(E.rids.tv_left), "kept while the stream runs")
			stop_tv({ tv_left = { brightness = "100" } })
			assert.same({}, armed(), "no restore waits")
			fire()
			assert.same({}, puts)
			assert.same({}, restored)
			assert.is_nil(e:pre_sync(E.rids.tv_left))
			assert.truthy(saw("After A Sync Ends is As Hue decides"))
		end)

		it("reads After A Sync Ends again when the timer fires", function()
			start_tv()
			stop_tv({ tv_left = { brightness = "100" } })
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
			stop_tv({ tv_left = { brightness = "100" }, tv_bar = { brightness = "100" } })
			fire()
			assert.equal(2, #puts)
			assert.same({ { name = "Living Room TV", count = 1 } }, restored)
			put_for("tv_bar").done({ ok = false, err = "HTTP 503" })
			assert.truthy(saw("putting " .. E.rids.tv_bar .. " back after the sync failed: HTTP 503"))
		end)

		it("survives a put_back or an on_stream that raises", function()
			e = new_e({ put_back = function() error("boom") end, on_stream = function() error("bang") end })
			fetch()
			start_tv()
			stop_tv({ tv_left = { brightness = "100" } })
			fire()
			assert.same({}, restored)
			assert.truthy(saw("on_stream failed"))
			assert.truthy(saw("put_back failed for " .. E.rids.tv_left))
		end)

		it("stop() cancels the waiting restores", function()
			start_tv()
			stop_tv({ tv_left = { brightness = "100" } })
			assert.same({ 3000 }, armed())
			e:stop()
			assert.same({}, armed())
		end)
	end)

	describe("differs()", function()
		local differs

		before_each(function()
			differs = entertainment.differs
		end)

		it("is true when on differs, and never for two off states", function()
			assert.is_true(differs({ on = true }, { on = false }))
			assert.is_true(differs({ on = false }, { on = true }))
			assert.is_false(differs({ on = false, brightness = 10, color_mode = "xy", x = 0.1, y = 0.1 },
				{ on = false, brightness = 90, color_mode = "ct", mirek = 400 }))
		end)

		it("is true for a brightness more than 1 apart while both are on", function()
			assert.is_false(differs({ on = true, brightness = 50 }, { on = true, brightness = 51 }))
			assert.is_false(differs({ on = true, brightness = 50 }, { on = true, brightness = 49 }))
			assert.is_true(differs({ on = true, brightness = 50 }, { on = true, brightness = 51.5 }))
			assert.is_false(differs({ on = true, brightness = 50 }, { on = true }), "an unknown level is no difference")
		end)

		it("is true for another colour mode, xy more than 0.002 apart, mirek more than 2 apart", function()
			local xy = { on = true, brightness = 50, color_mode = "xy", x = 0.3, y = 0.3 }
			local ct = { on = true, brightness = 50, color_mode = "ct", mirek = 300 }
			assert.is_true(differs(xy, ct))
			assert.is_true(differs(ct, xy))
			assert.is_false(differs(xy, { on = true, brightness = 50, color_mode = "xy", x = 0.3019, y = 0.2981 }))
			assert.is_true(differs(xy, { on = true, brightness = 50, color_mode = "xy", x = 0.3021, y = 0.3 }))
			assert.is_true(differs(xy, { on = true, brightness = 50, color_mode = "xy", x = 0.3, y = 0.297 }))
			assert.is_false(differs(ct, { on = true, brightness = 50, color_mode = "ct", mirek = 302 }))
			assert.is_true(differs(ct, { on = true, brightness = 50, color_mode = "ct", mirek = 297 }))
		end)

		it("has nothing to compare without a known on state, or a colour mode, or a table", function()
			assert.is_false(differs({ brightness = 10 }, { on = true, brightness = 90 }))
			assert.is_false(differs({ on = true, brightness = 50 }, { on = true, brightness = 50, color_mode = "ct",
				mirek = 400 }), "a white-only lamp's colour is not compared")
			assert.is_false(differs(nil, { on = true }))
			assert.is_false(differs({ on = true }, nil))
		end)
	end)

	describe("body()", function()
		local body

		before_each(function()
			body = entertainment.body
		end)

		it("is a bare off for an off state", function()
			assert.same({ on = { on = false } }, body({ on = false, brightness = 40, color_mode = "xy", x = 0.2, y = 0.2 }))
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
		local keeps, clock, handed, held, label_asks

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
					hue_model.update(model, item)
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
				label_for = function(id)
					label_asks = label_asks + 1
					return keeps[id] and "Living Room Sync Box" or nil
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
			assert.equal(1, #puts)
			assert.same({ brightness = 60 }, put_for("tv_left").body.dimming)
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
			assert.equal(2, #puts)
			assert.same({ { name = "Living Room TV", count = 2 } }, restored)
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
			assert.same({ 3000 }, armed(), "the put-back armed")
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
			assert.same({ 3000 }, armed(), "the put-back as today")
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
		local L, sb, clock, BRIDGE, BOX, DEVICE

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
			assert.equal(1, #puts)
			assert.same({ brightness = 60 }, put_for("tv_left").body.dimming)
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
		end)
	end)
end)
