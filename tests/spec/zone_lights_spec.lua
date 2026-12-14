local json = require("dkjson")
local fake = require("helpers.fake_c4")
local log = require("common.log")
local F = require("fixtures.hue_resources")

-- Rooms of the fake project: the default Living Room (7) and a Garage (8);
-- the Hue rooms Living Room and Garage are mapped to them, the Downstairs
-- zone is not (specs map it when they need to).
local LIVING_ROOM, GARAGE_ROOM = 7, 8

local T0 = 1761000000

-- The fixture's groups (docs/zone-light-design.md specs):
--   Downstairs (zone, /groups/3): Garage White (white, off) + Living Room Lamp (colour + CCT 153-500, on,
--                                 at mirek 366); grouped_light g003 on at 73.52
--   Living Room (room, /groups/2): Hallway Ambiance (CCT 153-454, on at mirek 250) + Living Room Lamp;
--                                  grouped_light g002 on at 56.84
--   Garage (room, /groups/1): Garage White alone; grouped_light g001 off
--   Attic (zone, /groups/4): no lights, no grouped_light
local DOWNSTAIRS, LIVING, GARAGE, ATTIC = F.group_rids.downstairs, F.group_rids.living_room, F.group_rids.garage,
	F.group_rids.attic
local G_DOWNSTAIRS, G_LIVING, G_GARAGE = F.grouped_light_rids.downstairs, F.grouped_light_rids.living_room,
	F.grouped_light_rids.garage

describe("bridge.zone_lights", function()
	local zone_lights, lights, http, c4, L, Z, results, logged, now, sets, dims

	local function http_ctx(req, cb)
		req.ip = "192.0.2.10"
		req.key = "k"
		return http.request(req, cb)
	end

	local function saw_log(text)
		for _, line in ipairs(logged) do
			if line:find(text, 1, true) then return true end
		end
		return false
	end

	local function done(ok, text, sent)
		table.insert(results, { ok = ok, text = text, sent = sent })
	end

	local function last_result()
		return results[#results] or {}
	end

	local function decode_data(text)
		return json.decode(text).data
	end

	-- The lights' caches filled from the fixtures without HTTP: models,
	-- devices, connectivity and the group cache.
	local function new_lights()
		local l = lights.new({ http = http_ctx, now = function() return now end })
		l:absorb({ light = decode_data(F.light), device = decode_data(F.device), zigbee = decode_data(F.zigbee_connectivity),
			room = decode_data(F.room), zone = decode_data(F.zone), bridge_home = decode_data(F.bridge_home) })
		l.reg:set_room_mapping(LIVING, { c4_room_id = LIVING_ROOM, c4_room_name = "Living Room", hue_name = "Living Room",
			type = "room" })
		l.reg:set_room_mapping(GARAGE, { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage", hue_name = "Garage",
			type = "room" })
		return l
	end

	local function new_zone_lights(extra)
		local ctx = { http = http_ctx, now = function() return now end, lights = L,
			group_set = function(rid, fields) sets[#sets + 1] = { rid = rid, fields = fields }; return true end,
			group_dim = function(rid, body, level) dims[#dims + 1] = { rid = rid, body = body, level = level }; return true end }
		for k, v in pairs(extra or {}) do ctx[k] = v end
		return zone_lights.new(ctx)
	end

	-- Answer the GET /grouped_light of a resync.
	local function answer_get(opts)
		opts = opts or {}
		local t = c4.last_transfer()
		assert.truthy(t, "expected a GET for grouped_light")
		assert.equal("GET", t.method)
		assert.equal("https://192.0.2.10/clip/v2/resource/grouped_light", t.url)
		t:respond(opts.code or 200, opts.body or F.grouped_light)
	end

	local function resync(opts)
		Z:resync(done)
		answer_get(opts)
	end

	local function sent_to(device_id, command)
		local out = {}
		for _, m in ipairs(c4.sent) do
			if m.id == device_id and (command == nil or m.command == command) then
				out[#out + 1] = m
			end
		end
		return out
	end

	local function commands_sent()
		local out = {}
		for _, m in ipairs(c4.sent) do
			out[#out + 1] = m.command .. "@" .. m.id
		end
		return out
	end

	local function texts(list)
		local out = {}
		for i, item in ipairs(list) do out[i] = item.text end
		return out
	end

	local function values(list)
		local out = {}
		for i, item in ipairs(list) do out[i] = item.value end
		return out
	end

	-- Plain-text replacement: rids contain "-", a pattern quantifier.
	local function replace(text, from, to)
		local escaped = from:gsub("%W", "%%%0")
		return (text:gsub(escaped, (to:gsub("%%", "%%%%"))))
	end

	-- Every container of an event fixture (one SSE data line) through the
	-- lights first, as the coordinator does, then through the zone lights.
	-- Returns the number of messages the zone lights sent.
	local function feed(text)
		local sent = 0
		for _, c in ipairs(C4:JsonDecode(text)) do
			L:on_container(c)
			sent = sent + Z:on_container(c)
		end
		return sent
	end

	-- A one-item light event (the lights' cache follows it first).
	local function light_event(key, body)
		return '[{"creationtime":"2026-10-24T16:00:00Z","id":"9de116fc-00e0-4a2b-8c3d-0000000000e0","type":"update",'
			.. '"data":[{"id":"' .. F.rids[key] .. '","owner":{"rid":"' .. F.device_rids[key] .. '","rtype":"device"},' .. body
			.. ',"type":"light"}]}]'
	end

	-- Resync, then Add Zone Light for Downstairs into the Garage (device 2001).
	local function add_downstairs(opts)
		resync(opts)
		Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
		return 2001
	end

	before_each(function()
		logged = {}
		log.sink = function(line) table.insert(logged, line) end
		log.set_debug(true)
		now = T0
		c4 = fake.install_c4()
		fake.add_room(GARAGE_ROOM, "Garage")
		for _, m in ipairs({ "bridge.http", "bridge.hue_model", "bridge.registry", "bridge.groups", "bridge.lights",
			"bridge.zone_lights" }) do
			package.loaded[m] = nil
		end
		http = require("bridge.http")
		lights = require("bridge.lights")
		zone_lights = require("bridge.zone_lights")
		results = {}
		sets = {}
		dims = {}
		L = new_lights()
		Z = new_zone_lights()
	end)

	after_each(function()
		log.set_debug(false)
	end)

	describe("new", function()
		it("requires http and persists under the zone-light keys", function()
			assert.has_error(function() zone_lights.new({}) end)
			assert.same({ lights = "hue_zone_lights", tombstones = "hue_zone_light_tombstones", rooms = false }, Z.reg.keys)
			assert.equal("2 zones + 2 rooms on bridge, 0 imported, 3 new", Z:summary())
			assert.equal(0, Z:count())
			assert.equal("None", Z:attention())
			assert.same({}, Z:attention_items())
			assert.same({}, Z:device_ids())
			assert.is_true(Z:is_group(DOWNSTAIRS))
			assert.is_true(Z:is_group(GARAGE))
			assert.is_false(Z:is_group(F.group_rids.home), "the bridge_home is never a zone light")
			assert.is_false(Z:is_group(F.rids.living), "a light is not a group")
			assert.is_false(Z:is_group(nil))
		end)

		it("reads nothing into the summary without a lights instance", function()
			Z = zone_lights.new({ http = http_ctx })
			assert.equal("0 imported", Z:summary())
			assert.is_nil(Z:entry(DOWNSTAIRS))
			assert.same({ { text = "(no zones or rooms on the bridge)", value = "" } }, Z:picker_groups())
		end)
	end)

	describe("resync", function()
		it("GETs /grouped_light with the key and caches each group's on/off, level and owner", function()
			Z:resync(done)
			assert.equal(1, #c4.transfers)
			assert.equal("k", c4.transfers[1].headers["hue-application-key"])
			assert.is_nil(last_result().ok)
			c4.transfers[1]:respond(200, F.grouped_light)
			assert.same({ ok = true, text = nil, sent = 0 }, last_result())
			assert.is_true(Z.synced)
			assert.same({ rid = G_DOWNSTAIRS, owner_rid = DOWNSTAIRS, owner_type = "zone", on = true, brightness = 73.52 },
				Z.group_state[G_DOWNSTAIRS])
			assert.is_false(Z.group_state[G_GARAGE].on)
			assert.equal(G_LIVING, Z.owners[LIVING])
			assert.equal(G_DOWNSTAIRS, Z:grouped_light_of(DOWNSTAIRS))
			assert.is_nil(Z:grouped_light_of(ATTIC), "the empty zone has no grouped_light")
			assert.equal(0, #c4.sent, "nothing registered, nothing told")
			assert.is_true(saw_log("4 grouped_lights cached"))
		end)

		it("reports a failed GET and keeps the previous on/off and level", function()
			resync()
			resync({ code = 500 })
			assert.is_false(last_result().ok)
			assert.equal("GET /clip/v2/resource/grouped_light: HTTP 500", last_result().text)
			assert.is_true(Z.synced, "the earlier GET still counts")
			assert.equal(73.52, Z.group_state[G_DOWNSTAIRS].brightness)
			assert.is_true(saw_log("the groups' on/off and level stay as they were"))
			resync({ body = "not json" })
			assert.equal("GET /clip/v2/resource/grouped_light: malformed response", last_result().text)
		end)

		-- #56 (docs/review-leftovers-design.md §5): until 2026-10-25 the latest
		-- waiting done replaced the others, as the lights' and the scenes' did
		-- before #47 F2.
		it("runs a resync requested during a resync once more afterwards, answering every caller that waited once", function()
			Z:resync(function() done(true, "first") end)
			Z:resync(function() done(true, "second") end)
			Z:resync(function() done(true, "third") end)
			answer_get()
			assert.same({ "first" }, texts(results))
			assert.equal(2, #c4.transfers, "the pending resync started")
			answer_get()
			assert.same({ "first", "second", "third" }, texts(results))
			assert.equal(2, #c4.transfers, "one resync for the two that waited")
		end)

		it("takes the grouped_light items another module fetched and skips its own GET", function()
			add_downstairs()
			c4.sent = {}
			local n = #c4.transfers
			Z:resync(done, decode_data(F.grouped_light))
			assert.equal(n, #c4.transfers, "no GET of its own")
			assert.same({ ok = true, text = nil, sent = 1 }, last_result())
			assert.same({ "HUE_STATE@2001" }, commands_sent())
			assert.equal("73.52", c4.sent[1].params.brightness)
			assert.equal("resync", c4.sent[1].params.reason)
			assert.is_false(Z.resyncing)
			c4.sent = {}
			Z:resync(done, decode_data((F.grouped_light:gsub('"brightness":73.52', '"brightness":20.5'))))
			assert.equal("20.5", c4.sent[1].params.brightness, "the items given are the state")
			assert.equal(20.5, Z.group_state[G_DOWNSTAIRS].brightness)
			assert.equal(n, #c4.transfers)
			Z:resync(done, "junk")
			assert.equal(n + 1, #c4.transfers, "anything but a list of items: the GET as before")
			answer_get()
			assert.equal(73.52, Z.group_state[G_DOWNSTAIRS].brightness)
		end)

		it("refuses actions while resyncing", function()
			Z:resync(done)
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			assert.equal("Busy: resyncing zone lights; try again in a moment", last_result().text)
			assert.same({ false, "Busy: resyncing zone lights; try again in a moment" }, { Z:relink(2001, DOWNSTAIRS) })
			assert.equal("Busy: resyncing zone lights; try again in a moment", Z:link_devices())
			assert.same({ false, "Busy: resyncing zone lights; try again in a moment" }, { Z:forget(2001) })
			assert.equal("Busy: resyncing zone lights; try again in a moment", Z:adopt_hue_names())
		end)
	end)

	describe("add", function()
		it("refuses without a pick, an unknown rid, the bridge_home, a group without lights and an unmapped one", function()
			resync()
			Z:add("", nil, done)
			assert.same({ ok = false, text = "Not added: pick a zone or room first" }, last_result())
			Z:add("nope", nil, done)
			assert.equal("Not added: zone or room nope is not on the bridge (Diagnostics ▸ Read everything from the bridge "
				.. "now, then try again)",
				last_result().text)
			Z:add(F.group_rids.home, nil, done)
			assert.equal("Not added: the whole bridge cannot be a zone light", last_result().text)
			Z:add(ATTIC, GARAGE_ROOM, done)
			assert.same({ ok = false, text = "Not added: Attic (zone) has no lights" }, last_result())
			Z:add(DOWNSTAIRS, nil, done)
			assert.same({ ok = false, text = "Not added: Downstairs (zone): Hue room Downstairs (zone) not mapped; pick a room, "
				.. "or Set Room Mapping first" }, last_result())
			Z:add(DOWNSTAIRS, "mapped", done)
			assert.equal("Not added: Downstairs (zone): Hue room Downstairs (zone) not mapped; pick a room, "
				.. "or Set Room Mapping first", last_result().text)
			Z:add(DOWNSTAIRS, "99", done)
			assert.same({ ok = false, text = "Not added: Control4 room 99 no longer exists" }, last_result())
			L.reg:set_room_mapping(DOWNSTAIRS, { c4_room_id = 99, c4_room_name = "Cellar", hue_name = "Downstairs",
				type = "zone" })
			Z:add(DOWNSTAIRS, nil, done)
			assert.equal("Not added: Downstairs (zone): Hue room Downstairs (zone) mapped to a Control4 room that no longer "
				.. "exists; pick a room, or Set Room Mapping first", last_result().text)
			assert.equal(0, #c4.added)
			assert.equal(0, Z:count())
		end)

		it("creates a zone light: AddDevice hue_light.c4z, Bind, registry, save, CONFIGURE + STATE", function()
			add_downstairs()
			assert.same({ ok = true, text = "Added Downstairs (zone) to Garage (device 2001)" }, last_result())
			assert.same({ { id = 2001, driver = "hue_light.c4z", room = GARAGE_ROOM, name = "Downstairs" } }, c4.added)
			assert.same({ { provider = 15, provider_binding = 1, consumer = 2001, consumer_binding = 1, class = "HUE_BRIDGE" } },
				c4.bindings)
			local entry = Z:entry(DOWNSTAIRS)
			assert.equal(2001, entry.device_id)
			assert.equal("Downstairs", entry.name)
			assert.equal("zone", entry.group_type)
			assert.equal(2, entry.light_count)
			assert.is_false(entry.no_lights)
			assert.same({ has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 1 }, entry.caps)
			assert.equal("/groups/3", entry.id_v1)
			assert.equal("linked", entry.state)
			assert.equal(GARAGE_ROOM, entry.created_room_id)
			assert.equal(T0, entry.created_at)
			assert.equal(2001, c4.persist.hue_zone_lights[DOWNSTAIRS].device_id)
			assert.is_nil(c4.persist.hue_lights, "the lights' key is untouched")
			assert.is_nil(c4.persist.hue_scenes, "the scenes' key is untouched")
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.same({ rid = DOWNSTAIRS, name = "Downstairs", kind = "group", group_type = "zone", model = "Hue zone",
				light_count = "2", no_lights = "false", hue_room = "Downstairs (zone)", id_v1 = "/groups/3", has_color = "true",
				has_cct = "true", mirek_min = "153", mirek_max = "500", min_dim = "1" }, c4.sent[1].params)
			assert.same({ rid = DOWNSTAIRS, on = "true", brightness = "73.52", mirek = "366", color_mode = "ct", online = "true",
				lamps = "2", streaming_lamps = "0", streaming = "false", reason = "resync" }, c4.sent[2].params)
			for _, m in ipairs(c4.sent) do
				for k, v in pairs(m.params) do
					assert.equal("string", type(v), k)
				end
			end
			assert.equal("2 zones + 2 rooms on bridge, 1 imported, 2 new", Z:summary())
			assert.equal(DOWNSTAIRS, (Z.reg:by_device(2001)))
			assert.same({ [2001] = true }, Z:device_ids())
			assert.is_true(saw_log("zone_lights: Added Downstairs (zone) to Garage (device 2001)"))
		end)

		it("creates a room light named '<Room> Lights' in its mapped room, with the members' CT intersection", function()
			resync()
			Z:add(LIVING, nil, done)
			assert.same({ ok = true, text = "Added Living Room (room) to Living Room (device 2001)" }, last_result())
			assert.equal("Living Room Lights", c4.added[1].name)
			assert.equal(LIVING_ROOM, c4.added[1].room)
			assert.same({ rid = LIVING, name = "Living Room", kind = "group", group_type = "room", model = "Hue room",
				light_count = "2", no_lights = "false", hue_room = "Living Room", id_v1 = "/groups/2", has_color = "true",
				has_cct = "true", mirek_min = "153", mirek_max = "454", min_dim = "1" }, c4.sent[1].params)
			assert.same({ rid = LIVING, on = "true", brightness = "56.84", mirek = "250", color_mode = "ct", online = "true",
				lamps = "2", streaming_lamps = "0", streaming = "false", reason = "resync" }, c4.sent[2].params,
				"the colour of the first lit member, Hallway Ambiance")
		end)

		it("takes the action's own params, a white room shows no colour, an off group no colour either", function()
			resync()
			assert.is_true(Z:add({ Group = GARAGE, Room = "mapped" }, done))
			assert.same({ ok = true, text = "Added Garage (room) to Garage (device 2001)" }, last_result())
			assert.equal("Garage Lights", c4.added[1].name)
			local configure = c4.sent[1].params
			assert.equal("false", configure.has_color)
			assert.equal("false", configure.has_cct)
			assert.is_nil(configure.mirek_min)
			assert.equal("1", configure.light_count)
			assert.same({ rid = GARAGE, on = "false", brightness = "100", online = "true", lamps = "1", streaming_lamps = "0",
				streaming = "false", reason = "resync" }, c4.sent[2].params)
			Z:add({ Group = GARAGE, Room = tostring(LIVING_ROOM) }, done)
			assert.same({ ok = false, text = "Not added: Garage (room) is already imported (device 2001)" }, last_result())
		end)

		it("before any GET sends the configuration alone; the first resync brings the state", function()
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			assert.same({ ok = true, text = "Added Downstairs (zone) to Garage (device 2001)" }, last_result())
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			c4.sent = {}
			resync()
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent(),
				"the first resync of a run configures everything, as the lights' does")
			assert.equal("73.52", c4.sent[2].params.brightness)
			assert.equal("resync", c4.sent[2].params.reason)
			assert.same({ ok = true, text = nil, sent = 1 }, last_result())
			c4.sent = {}
			resync()
			assert.same({ "HUE_STATE@2001" }, commands_sent())
		end)

		it("reports an AddDevice failure and a raising AddDevice", function()
			resync()
			c4.AddDevice = function(_, _, _, _, cb) cb(0, nil) end
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			assert.same({ ok = false, text = "Not added: AddDevice failed for Downstairs (zone) (see the Lua output)" },
				last_result())
			assert.equal(0, Z:count())
			assert.is_false(Z.adding)
			assert.is_true(saw_log("AddDevice failed for Downstairs"))
			Z = new_zone_lights({ add_device = function() error("boom") end })
			resync()
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			assert.is_false(last_result().ok)
			assert.truthy(last_result().text:find("^Not added: .*boom"))
			assert.is_false(Z.adding)
		end)

		it("binds the protocol id and keeps the proxy id from the OS 3.4.2 callback info", function()
			Z = new_zone_lights({ add_device = function(driver, room_id, name, cb)
				C4:AddDevice(driver, room_id, name, function(id)
					cb(id, { Name = "devices", ChildNodes = {
						{ Name = "protocol", Value = tostring(id) }, { Name = "proxy", Value = "3001" } } })
				end)
			end })
			add_downstairs()
			assert.equal(2001, Z:entry(DOWNSTAIRS).device_id)
			assert.equal(3001, Z:entry(DOWNSTAIRS).proxy_id)
			assert.is_true(saw_log("AddDevice callback for zone light Downstairs"))
		end)
	end)

	describe("resync fan-out", function()
		it("sends the full state at every resync, CONFIGURE only when it changed", function()
			add_downstairs()
			c4.sent = {}
			resync()
			assert.same({ "HUE_STATE@2001" }, commands_sent())
			assert.same({ rid = DOWNSTAIRS, on = "true", brightness = "73.52", mirek = "366", color_mode = "ct", online = "true",
				lamps = "2", streaming_lamps = "0", streaming = "false", reason = "resync" }, c4.sent[1].params)
			c4.sent = {}
			resync({ body = F.grouped_light:gsub('"brightness":73.52', '"brightness":20.5') })
			assert.equal("20.5", c4.sent[1].params.brightness)
			assert.equal(1, #c4.sent)
		end)

		it("sends nothing to an unbound device", function()
			add_downstairs()
			c4:Unbind(2001, 1)
			Z:on_binding_changed(1, "HUE_BRIDGE", false, 2001)
			c4.sent = {}
			resync()
			assert.same({}, c4.sent)
			assert.equal("unbound", Z:entry(DOWNSTAIRS).state)
		end)

		it("marks a registered zone gone when the fetched cache lacks it, and linked when it returns", function()
			add_downstairs()
			c4.sent = {}
			now = T0 + 10
			L:absorb({ room = decode_data(F.room), bridge_home = decode_data(F.bridge_home),
				zone = decode_data(F.zone:gsub(replace(DOWNSTAIRS, "-", "%-"), "deadbeef-0000-4000-8000-000000000000")) })
			resync()
			assert.equal("gone", Z:entry(DOWNSTAIRS).state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
			assert.equal(tostring(T0 + 10), c4.sent[1].params.gone_since)
			assert.equal("Downstairs", c4.sent[1].params.name, "the entry remembers the name")
			assert.same({ rid = DOWNSTAIRS, online = "false", reason = "resync" }, c4.sent[2].params)
			assert.is_true(saw_log("Downstairs (zone) (device 2001) is no longer on the bridge; marked gone "
				.. "(Link or Forget Device)"))
			assert.equal("2 zones + 2 rooms on bridge, 1 imported, 3 new, 1 missing", Z:summary(),
				"the zone came back under a new rid, new to the bridge")
			assert.equal("1 zone light missing from the bridge: Downstairs (device 2001, since " .. os.date("%Y-%m-%d", T0 + 10)
				.. ") (Link or Forget Device)", Z:attention())
			c4.sent = {}
			resync()
			assert.same({}, c4.sent, "a gone group hears nothing while nothing changes")
			L:absorb({ room = decode_data(F.room), zone = decode_data(F.zone), bridge_home = decode_data(F.bridge_home) })
			resync()
			assert.equal("linked", Z:entry(DOWNSTAIRS).state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.is_nil(c4.sent[1].params.state)
			assert.equal("true", c4.sent[2].params.online)
			assert.equal("true", c4.sent[2].params.on)
			assert.is_true(saw_log("Downstairs (zone) (device 2001) is back on the bridge"))
		end)

		it("still reconciles against the cache when the GET fails", function()
			add_downstairs()
			c4.sent = {}
			L:absorb({ room = decode_data(F.room), bridge_home = decode_data(F.bridge_home),
				zone = decode_data(F.zone:gsub(replace(DOWNSTAIRS, "-", "%-"), "deadbeef-0000-4000-8000-000000000000")) })
			resync({ code = 503 })
			assert.is_false(last_result().ok)
			assert.equal("gone", Z:entry(DOWNSTAIRS).state)
			assert.equal("gone", c4.sent[1].params.state)
		end)

		it("finds devices unbound or deleted in Composer through the project", function()
			add_downstairs()
			Z:add(LIVING, nil, done)
			c4.sent = {}
			c4.bindings = {}
			-- A light stays bound: the list is a table, the group devices are not
			-- in it (an answer of nil would be unknown, issue #48 item 14).
			c4:Bind(15, 1, 4242, 1, "HUE_BRIDGE")
			now = T0 + 20
			local r = Z:reconcile()
			assert.same({ DOWNSTAIRS, LIVING }, r.unbound)
			assert.equal("unbound", Z:entry(DOWNSTAIRS).state)
			assert.equal("2 zones + 2 rooms on bridge, 2 imported, 1 new, 2 unbound", Z:summary())
			assert.equal("2 unbound zone light devices: Downstairs (device 2001), Living Room (device 2002) (bind it to this "
				.. "bridge in Composer, or Forget Device)", Z:attention())
			assert.is_true(saw_log("Downstairs (zone) (device 2001) is not bound to this bridge"))

			fake.project.devices[2001] = nil
			fake.project.devices[3001] = nil
			r = Z:reconcile()
			assert.same({ DOWNSTAIRS }, r.tombstoned)
			assert.is_nil(Z:entry(DOWNSTAIRS))
			assert.equal("Downstairs", c4.persist.hue_zone_light_tombstones[DOWNSTAIRS].name)
			assert.equal("2 zones + 2 rooms on bridge, 1 imported, 1 new, 1 unbound, 1 deleted", Z:summary())
			assert.is_true(saw_log("Downstairs was deleted in Composer while the bridge was not watching"))

			c4:Bind(15, 1, 2002, 1, "HUE_BRIDGE")
			c4.sent = {}
			r = Z:reconcile()
			assert.same({ LIVING }, r.relinked)
			assert.same({ "HUE_CONFIGURE@2002", "HUE_STATE@2002" }, commands_sent())
		end)

		it("treats a failed bound lookup as unknown and an empty project lookup as not deleted", function()
			add_downstairs()
			Z = new_zone_lights({ project = { bound = function() error("boom") end } })
			Z:load()
			assert.same({ unbound = {}, relinked = {}, tombstoned = {} }, Z:reconcile())
			assert.is_true(saw_log("reconcile skipped"))
			Z = new_zone_lights({ project = { devices = function() return {} end } })
			Z:load()
			c4.bindings = {}
			c4:Bind(15, 1, 4242, 1, "HUE_BRIDGE")  -- known: the list is a table without the group device
			local r = Z:reconcile()
			assert.same({ DOWNSTAIRS }, r.unbound)
			assert.same({}, r.tombstoned)
		end)

		-- Issue #48 item 14: GetBoundConsumerDevices answering nil is unknown.
		it("changes nothing while the bound-device lookup answers nil, and adopts nobody on it", function()
			add_downstairs()
			Z:add(LIVING, nil, done)
			fake.delete_device(2002)
			c4.bindings = {}
			assert.is_nil(C4:GetBoundConsumerDevices(15, 1), "the fake answers nil when nothing is bound, as the SDK says")
			c4.sent = {}
			assert.same({ unbound = {}, relinked = {}, tombstoned = {} }, Z:reconcile())
			assert.equal("linked", Z:entry(DOWNSTAIRS).state)
			assert.equal("linked", Z:entry(LIVING).state, "not tombstoned on an unknown list")
			assert.equal(0, #c4.sent)
			assert.is_true(saw_log("zone_lights: reconcile skipped: the bound-device lookup answered no list"))
			assert.is_false(saw_log("is not bound to this bridge"))
			assert.equal("No zone light devices are bound to this bridge", Z:link_devices())
			assert.is_false(Z:hello({ rid = GARAGE, device_id = "2099", kind = "group" }))
			assert.is_nil(Z:entry(GARAGE))
			assert.is_true(saw_log("device 2099 announced " .. GARAGE .. ", but the bound-device list is unknown; not adopted"))
			Z.ctx.project.bound = function() error("boom") end
			assert.equal("Not linked: the bound-device lookup failed (see the Lua output)", Z:link_devices())
		end)

		-- Issue #48 item 13: Director may not list the device just created.
		it("leaves the device Add Zone Light just created alone in the reconcile after the click", function()
			resync()
			Z.ctx.project.bound = function() return {} end
			Z.ctx.project.devices = function() return { [9999] = { deviceName = "Somebody else's" } } end
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			assert.same({ ok = true, text = "Added Downstairs (zone) to Garage (device 2001)" }, last_result())
			assert.equal("linked", Z:entry(DOWNSTAIRS).state, "neither unbound nor tombstoned")
			assert.is_false(saw_log("was deleted in Composer while the bridge was not watching"))
			assert.same({ DOWNSTAIRS }, Z:reconcile().tombstoned, "the next reconcile judges it (Director still lagging)")
		end)
	end)

	describe("events", function()
		it("mirrors the grouped_light's on, off and level onto the device, only what the item carried", function()
			add_downstairs()
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_level))
			assert.same({ { id = 2001, command = "HUE_STATE",
				params = { rid = DOWNSTAIRS, brightness = "40", reason = "event" } } }, c4.sent)
			assert.equal(40, Z.group_state[G_DOWNSTAIRS].brightness)
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_off))
			assert.same({ rid = DOWNSTAIRS, on = "false", reason = "event" }, c4.sent[1].params)
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_on))
			assert.same({ rid = DOWNSTAIRS, on = "true", brightness = "73.52", reason = "event" }, c4.sent[1].params)
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_on))
			assert.same({ rid = DOWNSTAIRS, on = "true", brightness = "73.52", reason = "event" }, c4.sent[1].params,
				"carried again is sent again: the device may be waiting for the echo")
		end)

		it("ignores events for groups without a device, non-group containers and junk", function()
			add_downstairs()
			c4.sent = {}
			assert.equal(0, feed(F.events.off), "the Garage's grouped_light has no device")
			assert.is_false(Z.group_state[G_GARAGE].on, "cached all the same")
			assert.equal(0, feed(F.events.scene_renamed))
			assert.equal(0, feed(F.events.noop), "a light event that changes nothing a group shows")
			assert.equal(0, feed(F.events.room_rename), "a room without a device")
			assert.equal(0, Z:on_container("garbage"))
			assert.equal(0, Z:on_container({ type = "update" }))
			assert.same({}, c4.sent)
			assert.equal(1, feed(F.events.scene_recalled), "the Downstairs level rides in the recall's batch")
			assert.same({ rid = DOWNSTAIRS, brightness = "56.69", reason = "event" }, c4.sent[1].params)
			assert.equal(56.69, Z.group_state[G_LIVING].brightness, "the other groups are cached all the same")
		end)

		-- Issue #45: an id that is not a resource id reaches no cache.
		it("ignores a grouped_light item whose id is not a resource id", function()
			add_downstairs()
			c4.sent = {}
			for _, kind in ipairs({ "add", "update", "delete" }) do
				assert.equal(0, Z:on_container({ type = kind, data = { { id = "a/b", type = "grouped_light",
					owner = { rid = DOWNSTAIRS, rtype = "zone" }, on = { on = false } } } }), kind)
			end
			assert.is_nil(Z.group_state["a/b"])
			assert.is_nil(Z.gone_grouped["a/b"])
			assert.equal(G_DOWNSTAIRS, Z.owners[DOWNSTAIRS], "the zone keeps its own grouped_light")
			assert.same({}, c4.sent)
		end)

		it("caches a grouped_light event before any GET and tells the device, online the first time", function()
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_on))
			assert.same({ rid = DOWNSTAIRS, on = "true", brightness = "73.52", mirek = "366", color_mode = "ct", online = "true",
				reason = "event" }, c4.sent[1].params, "with the colour and online, told for the first time")
			assert.is_false(Z.synced)
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_level))
			assert.same({ rid = DOWNSTAIRS, brightness = "40", reason = "event" }, c4.sent[1].params, "online was told")
		end)

		it("does not send state to an unbound device", function()
			add_downstairs()
			Z:on_binding_changed(1, "HUE_BRIDGE", false, 2001)
			c4.sent = {}
			assert.equal(0, feed(F.events.zone_on))
			assert.equal(0, feed(F.events.color))
			assert.same({}, c4.sent)
		end)

		it("derives the colour from the members: xy of the first lit colour member, else the first valid mirek", function()
			resync()
			Z:add(LIVING, nil, done)
			assert.equal("250", c4.sent[2].params.mirek, "Hallway Ambiance first in the room")
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_member_ct))
			assert.same({ rid = LIVING, mirek = "400", color_mode = "ct", reason = "event" }, c4.sent[1].params)
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_member_off))
			assert.same({ rid = LIVING, brightness = "73.52", mirek = "366", color_mode = "ct", reason = "event" },
				c4.sent[1].params, "Hallway off: the Lamp's white point, with the level the grouped_light carried, in one message")
			c4.sent = {}
			assert.equal(1, feed(F.events.color))
			assert.same({ rid = LIVING, x = "0.1532", y = "0.0475", color_mode = "xy", reason = "event" }, c4.sent[1].params,
				"the Lamp moved to a colour")
			c4.sent = {}
			assert.equal(0, feed(light_event("hallway", '"on":{"on":true}')), "a lit CCT member does not beat a lit xy member")
			assert.equal(0, feed(F.events.ct), "the Kitchen Strip is in no group")
			assert.equal(0, feed(light_event("hallway", '"on":{"on":false}')), "the Lamp still shows its colour")
			assert.equal(0, feed(light_event("living", '"on":{"on":false}')),
				"nothing lit with a colour: nothing to send, the colour is forgotten")
			assert.equal(1, feed(light_event("living", '"on":{"on":true}')))
			assert.same({ rid = LIVING, x = "0.1532", y = "0.0475", color_mode = "xy", reason = "event" }, c4.sent[1].params,
				"the same colour is sent again after a gap")
		end)

		it("colour and level land in one STATE when a container carries both", function()
			add_downstairs()
			c4.sent = {}
			feed(F.events.zone_off)
			assert.equal(1, feed(F.events.scene_recalled .. ""), "the Downstairs level in the batch (no on in it)")
			c4.sent = {}
			local both = C4:JsonDecode(F.events.color)[1]
			both.data[#both.data + 1] = C4:JsonDecode(F.events.zone_on)[1].data[1]
			L:on_container(both)
			assert.equal(1, Z:on_container(both))
			assert.same({ rid = DOWNSTAIRS, on = "true", brightness = "73.52", x = "0.1532", y = "0.0475", color_mode = "xy",
				reason = "event" }, c4.sent[1].params)
		end)

		it("re-sends CONFIGURE with the new count and caps when the zone's members change", function()
			add_downstairs()
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_children))
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			assert.equal("3", c4.sent[1].params.light_count)
			assert.equal("454", c4.sent[1].params.mirek_max, "Hallway Ambiance narrows the CT range")
			assert.equal("false", c4.sent[1].params.no_lights)
			assert.equal(3, Z:entry(DOWNSTAIRS).light_count)
			assert.same({ has_color = true, has_cct = true, mirek_min = 153, mirek_max = 454, min_dim = 1 },
				Z:entry(DOWNSTAIRS).caps)
			assert.equal(3, c4.persist.hue_zone_lights[DOWNSTAIRS].light_count)
			c4.sent = {}
			assert.equal(0, feed(F.events.zone_children), "the same members again change nothing")
		end)

		it("tells the device no_lights and offline when the zone is emptied, online again when refilled", function()
			add_downstairs()
			c4.sent = {}
			local sent = feed(F.events.zone_emptied)
			assert.equal("true", sent_to(2001, "HUE_CONFIGURE")[#sent_to(2001, "HUE_CONFIGURE")].params.no_lights)
			assert.equal("0", sent_to(2001, "HUE_CONFIGURE")[1].params.light_count)
			assert.same({ rid = DOWNSTAIRS, online = "false", on = "false", reason = "event" },
				sent_to(2001, "HUE_STATE")[#sent_to(2001, "HUE_STATE")].params)
			assert.truthy(sent >= 2)
			assert.is_true(Z:entry(DOWNSTAIRS).no_lights)
			assert.equal(0, Z:entry(DOWNSTAIRS).light_count)
			assert.equal("linked", Z:entry(DOWNSTAIRS).state, "the zone still exists: not gone")
			assert.equal("None", Z:attention())
			assert.is_nil(Z:grouped_light_of(DOWNSTAIRS))
			assert.is_false(Z:set({ rid = DOWNSTAIRS, on = "true", brightness = "100" }), "nothing to control")
			assert.is_true(saw_log("it has no lights; nothing to control"))
			assert.same({}, sets)

			c4.sent = {}
			feed(F.events.zone_refilled)
			assert.equal(F.refilled_grouped_light_rid, Z:grouped_light_of(DOWNSTAIRS))
			local configures = sent_to(2001, "HUE_CONFIGURE")
			assert.equal("false", configures[#configures].params.no_lights)
			assert.equal("1", configures[#configures].params.light_count)
			assert.same({ rid = DOWNSTAIRS, online = "true", on = "false", brightness = "100", reason = "event" },
				sent_to(2001, "HUE_STATE")[1].params, "the new grouped_light's state arrived with its add")
			assert.is_false(Z:entry(DOWNSTAIRS).no_lights)
			assert.is_true(Z:set({ rid = DOWNSTAIRS, on = "true", brightness = "100" }))
			assert.equal(F.refilled_grouped_light_rid, sets[1].rid, "commands go to the new grouped_light")
		end)

		it("reads an emptied zone from the grouped_light delete alone when the zone item has no services", function()
			add_downstairs()
			c4.sent = {}
			local containers = C4:JsonDecode(F.events.zone_emptied)
			containers[1].data[1].services = nil
			for _, c in ipairs(containers) do
				L:on_container(c)
				Z:on_container(c)
			end
			assert.equal(G_DOWNSTAIRS, L.groups:group(DOWNSTAIRS).grouped_light_rid, "the cache keeps the stale rid")
			assert.is_nil(Z:grouped_light_of(DOWNSTAIRS), "the delete item is remembered")
			assert.is_true(Z:entry(DOWNSTAIRS).no_lights)
			assert.equal("false", sent_to(2001, "HUE_STATE")[#sent_to(2001, "HUE_STATE")].params.online)
			c4.sent = {}
			feed(F.events.zone_refilled)
			assert.equal(F.refilled_grouped_light_rid, Z:grouped_light_of(DOWNSTAIRS))
			assert.equal("true", sent_to(2001, "HUE_STATE")[1].params.online)
		end)

		it("marks a linked zone gone on delete: CONFIGURE state gone and STATE offline, then back on add", function()
			add_downstairs()
			c4.sent = {}
			now = T0 + 50
			assert.equal(1, feed(F.events.zone_deleted))
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
			assert.equal(tostring(T0 + 50), c4.sent[1].params.gone_since)
			assert.same({ rid = DOWNSTAIRS, online = "false", reason = "event" }, c4.sent[2].params)
			assert.equal("gone", Z:entry(DOWNSTAIRS).state)
			assert.equal("gone", c4.persist.hue_zone_lights[DOWNSTAIRS].state)
			assert.equal("1 zone + 2 rooms on bridge, 1 imported, 2 new, 1 missing", Z:summary())
			assert.equal("1 zone light missing from the bridge: Downstairs (device 2001, since " .. os.date("%Y-%m-%d", T0 + 50)
				.. ") (Link or Forget Device)", Z:attention())
			assert.is_true(saw_log("Downstairs (zone) (device 2001) was deleted on the bridge; marked gone"))
			assert.is_false(Z:set({ rid = DOWNSTAIRS, on = "true" }))
			assert.is_true(saw_log("HUE_SET for Downstairs (zone) (device 2001) ignored: zone deleted in Hue since"))
			assert.is_false(Z:dim({ rid = DOWNSTAIRS, direction = "up" }))

			c4.sent = {}
			local back = replace(replace(F.events.zone_add, F.new_zone_rid, DOWNSTAIRS), F.new_zone_grouped_light_rid,
				G_DOWNSTAIRS)
			assert.equal(1, feed(back))
			assert.equal("linked", Z:entry(DOWNSTAIRS).state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.is_nil(c4.sent[1].params.state)
			assert.equal("Upstairs", c4.sent[1].params.name, "the re-added zone's name")
			assert.equal("1", c4.sent[1].params.light_count)
			assert.same({ rid = DOWNSTAIRS, on = "true", brightness = "40.16", mirek = "250", color_mode = "ct", online = "true",
				lamps = "1", streaming_lamps = "0", streaming = "false", reason = "event" }, c4.sent[2].params,
				"Hallway Ambiance alone now")
			assert.is_true(saw_log("Downstairs (zone) (device 2001) is back on the bridge"))
			assert.equal("Upstairs", Z:entry(DOWNSTAIRS).name)
			assert.equal("1 zone light name differs from the Composer names: Downstairs is Upstairs in Hue "
				.. "(Resolve Names)", Z:attention())
		end)

		it("a delete of a zone without a device, or of an unbound one, changes nothing visible", function()
			resync()
			assert.equal(0, feed(F.events.zone_deleted))
			assert.is_true(saw_log("Add Zone Light lists it") == false)
			L = new_lights()
			Z = new_zone_lights()
			add_downstairs()
			Z:on_binding_changed(1, "HUE_BRIDGE", false, 2001)
			c4.sent = {}
			assert.equal(0, feed(F.events.zone_deleted))
			assert.equal("unbound", Z:entry(DOWNSTAIRS).state)
		end)

		it("checks only the registered groups an item can change: an outsider's event costs nothing", function()
			add_downstairs()
			Z:add(GARAGE, nil, done)  -- Downstairs (zone: Garage White + Living Room Lamp) and Garage (room: Garage White)
			c4.sent = {}
			local refreshed = {}
			local refresh_entry = Z.refresh_entry
			Z.refresh_entry = function(self, rid)
				refreshed[#refreshed + 1] = rid
				return refresh_entry(self, rid)
			end
			local color_sent, online_sent = Z.color_sent[DOWNSTAIRS], Z.online_sent[DOWNSTAIRS]
			assert.equal(0, feed(F.events.ct), "the Kitchen Strip is in no group")
			assert.equal(0, feed(F.events.zone_member_ct), "Hallway Ambiance is in the Living Room, which has no device")
			assert.equal(0, feed(F.events.room_rename), "the Living Room renamed")
			assert.equal(0, feed('[{"creationtime":"2026-10-24T16:00:00Z","id":"9de116fc-00e1-4a2b-8c3d-0000000000e1",'
				.. '"type":"update","data":[{"id":"' .. F.device_rids.hallway .. '","metadata":{"name":"Hall"},'
				.. '"type":"device"}]}]'), "the Hallway's device renamed")
			assert.same({}, refreshed, "no registered group was looked at")
			assert.same({}, c4.sent)
			assert.equal(color_sent, Z.color_sent[DOWNSTAIRS])
			assert.equal(online_sent, Z.online_sent[DOWNSTAIRS])
			assert.equal(0, feed(light_event("living", '"on":{"on":false}')), "a member of the zone alone")
			assert.same({ DOWNSTAIRS }, refreshed)
			refreshed = {}
			assert.equal(1, feed(F.events.off), "Garage White is in both; the Garage's grouped_light rides along")
			assert.same({ DOWNSTAIRS, GARAGE }, refreshed, "in name order")
			assert.same({ rid = GARAGE, on = "false", reason = "event" }, c4.sent[1].params)
			refreshed = {}
			feed('[{"creationtime":"2026-10-24T16:00:00Z","id":"9de116fc-00e2-4a2b-8c3d-0000000000e2","type":"delete",'
				.. '"data":[{"id":"unknown-device","type":"device"}]}]')
			assert.same({ DOWNSTAIRS, GARAGE }, refreshed, "a device the cache has no record for: every entry, as before")
			refreshed = {}
			assert.equal(0, feed(replace(F.events.zone_renamed, DOWNSTAIRS, ATTIC)), "a zone without a device")
			assert.same({}, refreshed)
		end)

		it("logs a new zone, and follows a Hue rename: entry, CONFIGURE, the Composer name untouched", function()
			add_downstairs()
			assert.equal(0, feed(F.events.zone_add))
			assert.is_true(saw_log("new zone Upstairs (zone) on the bridge; Add Zone Light lists it"))
			assert.equal(1, #c4.added, "nothing is created from an event")
			c4.sent = {}
			assert.equal(1, feed(F.events.zone_renamed))
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			assert.equal("Ground Floor", c4.sent[1].params.name)
			assert.equal("Ground Floor (zone)", c4.sent[1].params.hue_room)
			assert.equal("Ground Floor", Z:entry(DOWNSTAIRS).name)
			assert.equal("Ground Floor", c4.persist.hue_zone_lights[DOWNSTAIRS].name)
			assert.equal(0, #c4.renamed)
			assert.is_true(saw_log("Downstairs was renamed to Ground Floor in Hue (Composer name unchanged)"))
		end)
	end)

	-- #514 (docs/hdmi-sync-stage1-design.md §4.6): lamps that sync with the TV.
	-- The fixture's Living Room holds Hallway Ambiance (on at 40.16, mirek 250)
	-- and Living Room Lamp (on at 73.52, mirek 366), its grouped_light g002 on
	-- at 56.84; Downstairs holds Garage White (off) and the Lamp.
	describe("lamps that sync with the TV (#514)", function()
		-- One update container with each named light's `mode` (no other field).
		local function mode_container(keys, mode)
			local items = {}
			for i, key in ipairs(keys) do
				items[i] = '{"id":"' .. F.rids[key] .. '","owner":{"rid":"' .. F.device_rids[key] .. '","rtype":"device"},'
					.. '"mode":"' .. mode .. '","type":"light"}'
			end
			return C4:JsonDecode('[{"creationtime":"2026-11-14T20:00:00Z","id":"9de116fc-00e1-4a2b-8c3d-0000000000e1",'
				.. '"type":"update","data":[' .. table.concat(items, ",") .. ']}]')[1]
		end

		-- As the coordinator runs a container: the lights' models take the
		-- modes, the entertainment module's settle calls streaming_changed with
		-- the lamps, then the zone lights' own pass. Returns what each sent.
		local function stream(keys, mode)
			local c = mode_container(keys, mode)
			L:on_container(c)
			local rids = {}
			for i, key in ipairs(keys) do rids[i] = F.rids[key] end
			local told = Z:streaming_changed(rids)
			return told, Z:on_container(c)
		end

		-- A grouped_light update for the Living Room, as Hue reports the
		-- group (its average still counts the streaming lamps' last state, T2).
		local function living_group_event(on, brightness)
			return '[{"creationtime":"2026-11-14T20:00:01Z","id":"9de116fc-00e2-4a2b-8c3d-0000000000e2","type":"update",'
				.. '"data":[{"id":"' .. G_LIVING .. '","on":{"on":' .. tostring(on) .. '},"dimming":{"brightness":'
				.. tostring(brightness) .. '},"type":"grouped_light"}]}]'
		end

		local function add_living()
			resync()
			Z:add(LIVING, nil, done)  -- device 2001
			c4.sent = {}
		end

		it("carries the counts in every full state; with none streaming, Hue's own on and level as before", function()
			add_living()
			resync()
			assert.same({ rid = LIVING, on = "true", brightness = "56.84", mirek = "250", color_mode = "ct", online = "true",
				lamps = "2", streaming_lamps = "0", streaming = "false", reason = "resync" }, c4.sent[1].params)
			c4.sent = {}
			assert.equal(1, feed(living_group_event(true, 60)))
			assert.same({ rid = LIVING, on = "true", brightness = "60", reason = "event" }, c4.sent[1].params,
				"an event adds no streaming field while nothing streams")
			c4.sent = {}
			assert.equal(0, Z:streaming_changed({ F.rids.kitchen }), "the Kitchen Strip is in no group")
			assert.same({}, c4.sent)
		end)

		it("takes on and brightness from the lamps that do not stream while some do", function()
			add_living()
			local told, more = stream({ "living" }, "streaming")
			assert.equal(1, told)
			assert.equal(0, more, "the zone lights' own pass has nothing left to tell")
			assert.same({ { id = 2001, command = "HUE_STATE", params = { rid = LIVING, on = "true", brightness = "40.16",
				mirek = "250", color_mode = "ct", online = "true", lamps = "2", streaming_lamps = "1", streaming = "false",
				reason = "event" } } }, c4.sent, "Hallway Ambiance alone, not Hue's 56.84")

			c4.sent = {}
			assert.equal(1, feed(living_group_event(true, 60)))
			assert.same({ rid = LIVING, on = "true", brightness = "40.16", reason = "event" }, c4.sent[1].params,
				"the grouped_light's report is echoed with the lamps that do not stream")

			c4.sent = {}
			assert.equal(1, feed(light_event("hallway", '"dimming":{"brightness":20}')))
			assert.same({ rid = LIVING, on = "true", brightness = "20", reason = "event" }, c4.sent[1].params,
				"a lamp that does not stream moves the group")

			c4.sent = {}
			assert.equal(1, feed(light_event("hallway", '"on":{"on":false}')))
			assert.same({ rid = LIVING, on = "false", reason = "event" }, c4.sent[1].params,
				"off while the streaming lamp's last state is on; no lit lamp, no colour")
			c4.sent = {}
			assert.equal(0, feed(light_event("hallway", '"on":{"on":false}')), "nothing changed, nothing sent")
		end)

		it("averages the lit lamps that do not stream and takes their colour", function()
			resync()
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)  -- device 2001: Garage White (off) + the Lamp
			Z:add(LIVING, nil, done)              -- device 2002
			c4.sent = {}
			assert.equal(1, (stream({ "hallway" }, "streaming")))
			assert.same({ rid = LIVING, on = "true", brightness = "73.52", mirek = "366", color_mode = "ct", online = "true",
				lamps = "2", streaming_lamps = "1", streaming = "false", reason = "event" }, sent_to(2002, "HUE_STATE")[1].params,
				"the Lamp alone, with its own white point")
			assert.same({}, sent_to(2001, "HUE_STATE"), "Downstairs holds no streaming lamp")

			c4.sent = {}
			assert.equal(2, (stream({ "living" }, "streaming")))
			assert.same({ rid = DOWNSTAIRS, on = "false", online = "true", lamps = "2", streaming_lamps = "1",
				streaming = "false", reason = "event" }, sent_to(2001, "HUE_STATE")[1].params,
				"Garage White is off: the zone reads off though Hue reports it on at 73.52")
			assert.equal("true", sent_to(2002, "HUE_STATE")[1].params.streaming, "every Living Room lamp streams now")

			L.models[F.rids.garage].on = true
			L.models[F.rids.garage].brightness = 33.336
			c4.sent = {}
			Z:streaming_changed({ F.rids.living })
			assert.equal("33.34", sent_to(2001, "HUE_STATE")[1].params.brightness, "two decimals, as Hue's own")
		end)

		it("reads as the lamps while every one streams: streaming true, the label, and what Hue reports", function()
			add_living()
			assert.equal(1, (stream({ "living", "hallway" }, "streaming")))
			assert.same({ rid = LIVING, on = "true", brightness = "56.84", mirek = "250", color_mode = "ct", online = "true",
				lamps = "2", streaming_lamps = "2", streaming = "true", stream_label = "another app", reason = "event" },
				c4.sent[1].params)
			c4.sent = {}
			assert.equal(1, feed(living_group_event(true, 60)))
			assert.same({ rid = LIVING, on = "true", brightness = "60", reason = "event" }, c4.sent[1].params,
				"the grouped_light's report as before")
		end)

		it("names the streamer from the entertainment module when it has one", function()
			local asked = {}
			Z = new_zone_lights({ entertainment = function()
				return { stream_label = function(_, rid) asked[#asked + 1] = rid; return "Living Room TV" end }
			end })
			add_living()
			stream({ "living", "hallway" }, "streaming")
			assert.equal("Living Room TV", c4.sent[1].params.stream_label)
			assert.same({ F.rids.hallway, F.rids.hallway }, asked,
				"the group's first streaming lamp, once in streaming_changed and once in the event's own pass")

			Z = new_zone_lights({ entertainment = { stream_label = function() error("boom") end } })
			add_living()
			Z:streaming_changed({ F.rids.living })
			assert.equal("another app", c4.sent[1].params.stream_label, "a failing answer reads as another app")
		end)

		it("goes back to Hue's own state, streaming false, when the stream stops", function()
			add_living()
			stream({ "living", "hallway" }, "streaming")
			c4.sent = {}
			local told, more = stream({ "living", "hallway" }, "normal")
			assert.equal(1, told)
			assert.equal(0, more)
			assert.same({ rid = LIVING, on = "true", brightness = "56.84", mirek = "250", color_mode = "ct", online = "true",
				lamps = "2", streaming_lamps = "0", streaming = "false", reason = "event" }, c4.sent[1].params)
			c4.sent = {}
			assert.equal(1, feed(living_group_event(true, 60)))
			assert.same({ rid = LIVING, on = "true", brightness = "60", reason = "event" }, c4.sent[1].params)
		end)

		it("tells the device from the event alone when streaming_changed did not run first", function()
			add_living()
			local c = mode_container({ "living" }, "streaming")
			L:on_container(c)
			assert.equal(1, Z:on_container(c))
			assert.same({ rid = LIVING, on = "true", brightness = "40.16", lamps = "2", streaming_lamps = "1",
				streaming = "false", reason = "event" }, c4.sent[1].params, "the colour is Hallway's already")
			c4.sent = {}
			c = mode_container({ "living" }, "normal")
			L:on_container(c)
			assert.equal(1, Z:on_container(c))
			assert.same({ rid = LIVING, on = "true", brightness = "56.84", lamps = "2", streaming_lamps = "0",
				streaming = "false", reason = "event" }, c4.sent[1].params, "Hue's own on and level again")
		end)

		it("re-sends only to linked devices whose group holds one of the lamps, from a list or a set", function()
			resync()
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)  -- device 2001: Garage White + the Lamp
			Z:add(GARAGE, nil, done)              -- device 2002: Garage White
			Z:add(LIVING, nil, done)              -- device 2003: Hallway + the Lamp
			c4.sent = {}
			L.models[F.rids.living].streaming = true
			assert.equal(2, Z:streaming_changed({ [F.rids.living] = true }))
			assert.same({ "HUE_STATE@2001", "HUE_STATE@2003" }, commands_sent())
			c4.sent = {}
			assert.equal(2, Z:streaming_changed({ F.rids.garage }))
			assert.same({ "HUE_STATE@2001", "HUE_STATE@2002" }, commands_sent())
			Z.reg:set_state(DOWNSTAIRS, "unbound")
			c4.sent = {}
			assert.equal(1, Z:streaming_changed({ F.rids.living }), "an unbound device hears nothing")
			assert.same({ "HUE_STATE@2003" }, commands_sent())
			c4.sent = {}
			assert.equal(0, Z:streaming_changed({}))
			assert.equal(0, Z:streaming_changed(nil))
			assert.equal(0, Z:streaming_changed("garbage"))
			assert.equal(0, Z:streaming_changed({ 42, false }))
			assert.same({}, c4.sent)
		end)

		it("says nothing before the state is known", function()
			Z:add(LIVING, LIVING_ROOM, done)
			c4.sent = {}
			L.models[F.rids.living].streaming = true
			assert.equal(0, Z:streaming_changed({ F.rids.living }), "no GET yet")
			assert.same({}, c4.sent)
		end)

		it("tells a hello and an undelivered answer mid-stream what streams", function()
			add_living()
			stream({ "living" }, "streaming")
			c4.sent = {}
			assert.is_true(Z:hello({ rid = LIVING, device_id = "2001", kind = "group" }))
			local st = sent_to(2001, "HUE_STATE")[1].params
			assert.same({ "hello", "40.16", "2", "1", "false" }, { st.reason, st.brightness, st.lamps, st.streaming_lamps,
				st.streaming })
			c4.sent = {}
			assert.equal(1, Z:undelivered(G_LIVING))
			st = c4.sent[1].params
			assert.same({ "undelivered", "40.16", "1" }, { st.reason, st.brightness, st.streaming_lamps })
		end)

		-- #602 (docs/syncbox-awake-design.md PB2, PB11, PB12, rewritten 2026-12-05):
		-- a command to a zone light whose lamps all stream is refused at the bridge
		-- too (no grouped_light PUT; the device hears the state the bridge knows),
		-- and every group command notes its fields for each member lamp
		-- (entertainment:asked), for the capture (PB2 (b)) and the late window
		-- (PB11). The last word's `stream_keeps` is withdrawn.
		describe("the put-back's part (#602)", function()
			local ent

			before_each(function()
				ent = { asked_log = {} }
				function ent.stream_label() return "Living Room Sync Box" end
				function ent:keeps() return true end
				function ent:asked(rid, word, how)
					self.asked_log[#self.asked_log + 1] = { rid = rid, word = word, how = how }
				end
				Z = new_zone_lights({ entertainment = ent })
			end)

			local function living_set(params)
				params.rid = LIVING
				return Z:set(params)
			end

			-- The rids e:asked heard, sorted, the words by rid, and the set of
			-- `how`s given ("group": it went to Hue, PB13's late echo; "refused").
			local function asked()
				local rids, words, groups = {}, {}, {}
				for _, a in ipairs(ent.asked_log) do
					rids[#rids + 1] = a.rid
					words[a.rid] = a.word
					groups[tostring(a.how)] = true
				end
				table.sort(rids)
				return rids, words, groups
			end

			local MEMBERS = { F.rids.hallway, F.rids.living }
			table.sort(MEMBERS)

			it("carries no stream_keeps next to streaming true, whatever the module says (withdrawn 2026-12-05)", function()
				add_living()
				stream({ "living", "hallway" }, "streaming")
				local st = c4.sent[1].params
				assert.same({ "true", "Living Room Sync Box" }, { st.streaming, st.stream_label })
				assert.is_nil(st.stream_keeps)
				assert.is_nil(Z.stream_keeps, "zone_lights:stream_keeps is gone")
				assert.is_nil(Z.tell_stream_keeps)
				assert.is_nil(Z.kept_lamps)
			end)

			it("refuses a set on a zone light whose lamps all stream: no grouped_light PUT, the known state, the fields "
				.. "noted for each lamp (PB12, PB11)", function()
				add_living()
				stream({ "living", "hallway" }, "streaming")
				c4.sent = {}
				assert.is_true(living_set({ on = "false", brightness = "0", rate = "2000", urgent = "true", group = "7" }))
				assert.same({}, sets, "nothing to Hue")
				local st = sent_to(2001, "HUE_STATE")[1].params
				assert.same({ "streaming", "true", "56.84" }, { st.reason, st.streaming, st.brightness })
				local rids, words, groups = asked()
				assert.same(MEMBERS, rids)
				assert.same({ on = false, brightness = 0 }, words[F.rids.living], "no rate, urgent or group")
				assert.same({ refused = true }, groups, "not sent to Hue: no echo can follow (PB13)")
				assert.is_true(saw_log("its lamps sync with the TV; not sent"))
			end)

			it("refuses a hold there too, and notes nothing", function()
				add_living()
				stream({ "living", "hallway" }, "streaming")
				c4.sent = {}
				assert.is_true(Z:dim({ rid = LIVING, direction = "up", duration = "5000" }))
				assert.is_true(Z:dim({ rid = LIVING, direction = "stop", level = "64" }))
				assert.same({}, dims)
				assert.same({}, sets)
				assert.same({}, ent.asked_log)
				assert.equal(2, #sent_to(2001, "HUE_STATE"), "each answered with the known state")
			end)

			it("sends as before while only some lamps stream, and notes the fields for each member", function()
				add_living()
				stream({ "living" }, "streaming")
				assert.is_true(living_set({ brightness = "30", rate = "2000" }))
				assert.equal(2000, sets[1].fields.rate, "as on main: its other lamps obey")
				local rids, words, groups = asked()
				assert.same(MEMBERS, rids)
				assert.same({ brightness = 30 }, words[F.rids.hallway])
				assert.same({ group = true }, groups, "sent to Hue: its echo may reach a streaming lamp's view (PB13)")
				ent.asked_log = {}
				assert.is_true(Z:dim({ rid = LIVING, direction = "up", duration = "5000" }))
				assert.equal(1, #dims)
				rids, words, groups = asked()
				assert.same(MEMBERS, rids, "a hold noted with no word (not carried)")
				assert.is_nil(words[F.rids.living])
				assert.same({ group = true }, groups)
			end)

			it("notes each member when no lamp streams: the fields on their way to the lamps (PB2 b)", function()
				add_living()
				assert.is_true(living_set({ on = "true", mirek = "300" }))
				assert.equal(1, #sets)
				local rids, words = asked()
				assert.same(MEMBERS, rids)
				assert.same({ on = true, mirek = 300 }, words[F.rids.living])
			end)

			it("notes nothing for a command it does not take", function()
				add_living()
				assert.is_false(living_set({}))
				assert.is_false(Z:dim({ rid = LIVING, direction = "sideways" }))
				assert.same({}, ent.asked_log)
			end)

			it("survives an asked that raises, and a module without it", function()
				add_living()
				ent.asked = function() error("asked broke") end
				assert.is_true(living_set({ brightness = "30" }))
				assert.equal(1, #sets)
				assert.is_true(saw_log("entertainment asked failed"))
				ent.asked = nil
				assert.is_true(living_set({ brightness = "31" }))
				stream({ "living", "hallway" }, "streaming")
				assert.is_true(living_set({ brightness = "32" }), "refused all the same")
				assert.equal(2, #sets)
			end)
		end)

		it("follows Hue's rule: on if any is on, the average of the lit ones", function()
			local rule = zone_lights.grouped_rule
			assert.same({ true, 30 }, { rule({ { on = true, brightness = 20 }, { on = true, brightness = 40 },
				{ on = false, brightness = 100 } }) })
			assert.same({ false }, { rule({ { on = false, brightness = 100 }, {} }) })
			assert.same({}, { rule({ {}, { brightness = 50 } }) }, "no lamp says on or off")
			assert.same({ true }, { rule({ { on = true } }) }, "lit without a level: no brightness")
			assert.same({ true, 100 }, { rule({ { on = true, brightness = 1 / 0 }, { on = true, brightness = 250 } }) },
				"infinity is no level; out of range is clamped (#486)")
			assert.same({ [F.rids.living] = true }, zone_lights.lamp_set({ F.rids.living, 7 }))
			assert.same({ [F.rids.living] = true }, zone_lights.lamp_set({ [F.rids.living] = true, [F.rids.garage] = false }))
		end)
	end)

	describe("hello", function()
		it("answers a known rid with CONFIGURE and STATE, a stale rid with the device's own group", function()
			add_downstairs()
			c4.sent = {}
			assert.is_true(Z:hello({ rid = DOWNSTAIRS, device_id = "2001", kind = "group" }))
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("hello", c4.sent[2].params.reason)
			assert.equal("true", c4.sent[2].params.on)
			c4.sent = {}
			assert.is_true(Z:hello({ rid = "stale", device_id = "2001", kind = "group" }))
			assert.equal(DOWNSTAIRS, c4.sent[1].params.rid)
			assert.is_true(Z:hello(DOWNSTAIRS, { device_id = "2001" }), "the lights' hello(rid, params) shape works too")
			assert.is_true(Z:hello({ rid = DOWNSTAIRS }), "a hello without a device id is answered too")
			assert.is_false(Z:hello({ device_id = "2099", kind = "group" }), "a bare unknown device waits for Link Devices")
			assert.is_false(Z:hello({ rid = "nope", kind = "group" }))
		end)

		it("answers with the configuration alone before the first GET", function()
			c4.persist.hue_zone_lights = { [DOWNSTAIRS] = { device_id = 2001, name = "Downstairs", group_type = "zone",
				light_count = "2", no_lights = "false", caps = { has_color = "true", has_cct = "true", mirek_min = "153",
				mirek_max = "500" }, id_v1 = "/groups/3", state = "linked" } }
			Z:load()
			assert.is_true(Z:hello({ rid = DOWNSTAIRS, device_id = "2001", kind = "group" }))
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			assert.same({ rid = DOWNSTAIRS, name = "Downstairs", kind = "group", group_type = "zone", model = "Hue zone",
				light_count = "2", no_lights = "false", hue_room = "Downstairs (zone)", id_v1 = "/groups/3", has_color = "true",
				has_cct = "true", mirek_min = "153", mirek_max = "500", min_dim = "1" }, c4.sent[1].params)
			assert.equal(2, Z:entry(DOWNSTAIRS).light_count, "persisted strings are normalised")
			assert.is_false(Z:entry(DOWNSTAIRS).no_lights)
			c4.sent = {}
			feed(F.events.zone_on)
			c4.sent = {}
			assert.is_true(Z:hello({ rid = DOWNSTAIRS, device_id = "2001", kind = "group" }))
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent(), "once an event told the state")
			assert.equal("hello", c4.sent[2].params.reason)
		end)

		it("adopts a bound device announcing kind group for a rid the registry lacks; gone when not on the bridge", function()
			resync()
			c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
			assert.is_true(Z:hello({ rid = DOWNSTAIRS, device_id = "2099", name = "Downstairs", kind = "group" }))
			local entry = Z:entry(DOWNSTAIRS)
			assert.equal(2099, entry.device_id)
			assert.equal("zone", entry.group_type)
			assert.equal(2, entry.light_count)
			assert.equal("/groups/3", entry.id_v1)
			assert.same({ "HUE_CONFIGURE@2099", "HUE_STATE@2099" }, commands_sent())
			assert.is_true(saw_log("adopted Downstairs (zone) (device 2099) from its own persisted rid"))
			assert.equal(2099, c4.persist.hue_zone_lights[DOWNSTAIRS].device_id)

			c4:Bind(15, 1, 2098, 1, "HUE_BRIDGE")
			assert.is_true(Z:hello({ rid = "vanished", device_id = "2098", name = "Old Zone", kind = "group" }))
			assert.equal("gone", Z:entry("vanished").state)
			assert.equal("Old Zone", Z:entry("vanished").name)
			assert.same({ rid = "vanished", name = "Old Zone", kind = "group", no_lights = "false", hue_room = "Old Zone",
				has_color = "false", has_cct = "false", min_dim = "1", state = "gone", gone_since = tostring(T0) },
				sent_to(2098, "HUE_CONFIGURE")[1].params)
			assert.same({ rid = "vanished", online = "false", reason = "hello" }, sent_to(2098, "HUE_STATE")[1].params)
		end)

		it("does not adopt an unbound device, a light's hello, or two devices claiming one group", function()
			add_downstairs()
			assert.is_false(Z:hello({ rid = LIVING, device_id = "2099", kind = "group" }))
			assert.is_nil(Z:entry(LIVING))
			assert.is_true(saw_log("device 2099 announced"))
			c4:Bind(15, 1, 2097, 1, "HUE_BRIDGE")
			assert.is_false(Z:hello({ rid = F.rids.living, device_id = "2097", name = "Living Room Lamp",
				model = "Hue color lamp" }), "a light's hello (no kind) is the lights' business")
			assert.is_nil(Z:entry(F.rids.living))
			assert.is_false(Z:hello({ rid = DOWNSTAIRS, device_id = "2099", kind = "group" }))
			assert.equal(2001, Z:entry(DOWNSTAIRS).device_id)
			assert.equal("2 devices claim Hue zone Downstairs: 2001 and 2099 (Forget Device on one of them)", Z:attention())
			-- Two devices announcing one unregistered group: neither is adopted.
			assert.is_false(Z:hello({ rid = LIVING, device_id = "2098", kind = "group" }), "not bound: remembered, not adopted")
			c4:Bind(15, 1, 2096, 1, "HUE_BRIDGE")
			assert.is_false(Z:hello({ rid = LIVING, device_id = "2096", kind = "group" }))
			assert.is_nil(Z:entry(LIVING))
			assert.truthy(Z:attention():find("2 devices claim Hue room Living Room: 2098 and 2096 (Forget Device on one of "
				.. "them)",
				1, true))
			assert.is_true(saw_log("devices 2098 and 2096 both announce"))
		end)

		-- Code analysis 2026-10-22 R11, as the lights'.
		it("takes a hello's name, kind and model only when they are strings", function()
			resync()
			c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
			assert.is_true(Z:hello({ rid = "vanished", device_id = "2099", name = { "junk" }, kind = "group" }))
			assert.is_nil(Z:entry("vanished").name)
			assert.same({ rid = "vanished", kind = "group" }, Z.announced[2099])
			Z:hello({ rid = "other", device_id = "2098", name = 7, kind = {}, model = true })
			assert.same({ rid = "other" }, Z.announced[2098])
			assert.truthy(Z:attention():find("^1 zone light missing from the bridge: vanished %(device 2099"))
		end)

		it("keeps at most 200 hellos before load() and drops the rest with a warning", function()
			for i = 1, 202 do
				Z:hello({ rid = DOWNSTAIRS, device_id = tostring(3000 + i), kind = "group" })
			end
			assert.equal(200, #Z.early_hellos)
			assert.equal(200, zone_lights.EARLY_HELLOS_MAX)
			assert.is_true(saw_log("zone_lights: HUE_HELLO from device 3201 before the registry was loaded: dropped "
				.. "(200 waiting)"))
		end)

		it("queues a hello that arrives before load() and answers it from configure_all()", function()
			c4.persist.hue_zone_lights = { [DOWNSTAIRS] = { device_id = 2001, name = "Downstairs", state = "linked" } }
			assert.is_false(Z:hello({ rid = DOWNSTAIRS, device_id = "2001", kind = "group" }))
			assert.equal(0, #c4.sent)
			Z:load()
			assert.equal(1, Z:configure_all())
			assert.same({ "HUE_CONFIGURE@2001", "HUE_CONFIGURE@2001" }, commands_sent(),
				"configure_all, then the queued hello answered with the configuration (no state known yet)")
		end)
	end)

	describe("goodbye and tombstones", function()
		it("tombstones the entry; the picker lists the group last as deleted; Add Zone Light clears it", function()
			add_downstairs()
			now = T0 + 100
			local tomb = Z:goodbye({ rid = DOWNSTAIRS, device_id = "2001" })
			assert.same({ name = "Downstairs", device_name = nil, deleted_at = T0 + 100 }, tomb)
			assert.is_nil(Z:entry(DOWNSTAIRS))
			assert.same(tomb, c4.persist.hue_zone_light_tombstones[DOWNSTAIRS])
			assert.equal("2 zones + 2 rooms on bridge, 0 imported, 2 new, 1 deleted", Z:summary())
			assert.equal("None", Z:attention())
			local date = os.date("%Y-%m-%d", T0 + 100)
			local list = texts(Z:picker_groups())
			assert.equal("Downstairs (zone, 2 lights) (deleted from Composer " .. date .. ")", list[#list])
			assert.is_true(saw_log("Downstairs (zone) (device 2001) was deleted in Composer; Add From Hue lists it as "
				.. "deleted"))
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			assert.equal("Added Downstairs (zone) to Garage (device 2002)", last_result().text)
			assert.is_nil(c4.persist.hue_zone_light_tombstones[DOWNSTAIRS])
		end)

		it("finds the entry by device id alone, by rid alone, and leaves strangers to the lights' module", function()
			add_downstairs()
			Z:add(LIVING, nil, done)
			assert.truthy(Z:goodbye({ device_id = "2001" }))
			assert.truthy(Z:goodbye({ rid = LIVING }))
			assert.is_nil(Z:goodbye({ rid = F.rids.living, device_id = "999" }))
			assert.is_nil(Z:goodbye({}))
			assert.equal(0, Z:count())
			assert.is_true(saw_log("HUE_GOODBYE from a device that is not a zone light"))
		end)
	end)

	describe("on_binding_changed", function()
		it("marks an entry unbound on binding 1 false and linked again on true, ignoring other bindings", function()
			add_downstairs()
			c4.sent = {}
			now = T0 + 7
			assert.is_true(Z:on_binding_changed(1, "HUE_BRIDGE", false, "2001"))
			assert.equal("unbound", Z:entry(DOWNSTAIRS).state)
			assert.equal(T0 + 7, Z:entry(DOWNSTAIRS).unbound_since)
			assert.is_true(saw_log("Downstairs (zone) (device 2001) was unbound from the bridge"))
			assert.is_false(Z:on_binding_changed(1, "HUE_BRIDGE", false, 2001), "already unbound")
			assert.is_true(Z:on_binding_changed(1, "HUE_BRIDGE", true, 2001))
			assert.equal("linked", Z:entry(DOWNSTAIRS).state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.is_false(Z:on_binding_changed(5001, nil, false, 2001))
			assert.is_false(Z:on_binding_changed(1, "OTHER", false, 2001))
			assert.is_false(Z:on_binding_changed(1, "HUE_BRIDGE", false, 4242), "a light, not ours")
			assert.equal("linked", Z:entry(DOWNSTAIRS).state)
		end)
	end)

	describe("set (HUE_SET)", function()
		it("queues the absolute fields on the group's grouped_light: ON is on=true with the device's level", function()
			add_downstairs()
			c4.sent = {}
			local n = #c4.transfers
			-- ON from a device at the default Default On Brightness, 100 (#233)
			assert.is_true(Z:set({ rid = DOWNSTAIRS, on = "true", brightness = "100", rate = "0" }))
			assert.same({ { rid = G_DOWNSTAIRS, fields = { on = true, brightness = 100, rate = 0 } } }, sets)
			assert.is_true(Z:set({ rid = DOWNSTAIRS, on = "false", rate = "250" }))
			assert.same({ on = false, rate = 250 }, sets[2].fields)
			assert.is_true(Z:set({ rid = DOWNSTAIRS, brightness = "40", rate = "400" }))
			assert.same({ brightness = 40, rate = 400 }, sets[3].fields)
			assert.equal(n, #c4.transfers, "no transfer of its own")
			assert.same({}, c4.sent, "no STATE: the stream reports")
			assert.is_true(saw_log("HUE_SET Downstairs (zone) (device 2001): grouped_light 8e7d6c5b on=true brightness=100"))
		end)

		it("passes colour and colour temperature through, one of the two", function()
			add_downstairs()
			assert.is_true(Z:set({ rid = DOWNSTAIRS, x = "0.1532", y = "0.0475", rate = "400" }))
			assert.same({ x = 0.1532, y = 0.0475, rate = 400 }, sets[1].fields)
			assert.is_true(Z:set({ rid = DOWNSTAIRS, mirek = "366", rate = "0" }))
			assert.same({ mirek = 366, rate = 0 }, sets[2].fields)
			assert.is_true(Z:set({ rid = DOWNSTAIRS, on = "true", brightness = "100", mirek = "300" }))
			assert.same({ on = true, brightness = 100, mirek = 300 }, sets[3].fields,
				"a colour kept while off rides with the turn-on")
		end)

		it("refuses an unknown rid, no rid, nothing to set, and a group_set that queues nothing", function()
			add_downstairs()
			assert.is_false(Z:set({ rid = LIVING, on = "true" }))
			assert.is_true(saw_log("HUE_SET for unregistered group"))
			assert.is_false(Z:set({ on = "true" }))
			assert.is_true(saw_log("HUE_SET without a rid ignored"))
			assert.is_false(Z:set({ rid = DOWNSTAIRS, rate = "400" }))
			assert.is_true(saw_log("carries nothing to set"))
			assert.is_false(Z:set({ rid = DOWNSTAIRS, x = "0.5" }), "half a colour is nothing to set")
			Z.ctx.group_set = function() return false end
			assert.is_false(Z:set({ rid = DOWNSTAIRS, on = "true" }))
			assert.is_true(saw_log("HUE_SET for Downstairs (zone) (device 2001): nothing queued"))
			assert.same({}, sets)
		end)

		-- Security review 2026-11-13 C-3 and D-2 (#486, #485).
		it("passes no number that is not finite, and sets a linked zone light only", function()
			add_downstairs()
			assert.is_true(Z:set({ rid = DOWNSTAIRS, on = "true", brightness = "nan", x = "inf", y = "0.3",
				mirek = "-inf", rate = "1e400" }))
			assert.same({ on = true, y = 0.3 }, sets[1].fields, "half a colour, which the group queue does not send")
			assert.is_false(Z:set({ rid = DOWNSTAIRS, brightness = "nan" }), "nothing finite to set")
			Z.reg:set_state(DOWNSTAIRS, "unbound")
			assert.is_false(Z:set({ rid = DOWNSTAIRS, on = "true" }))
			assert.is_false(Z:dim({ rid = DOWNSTAIRS, direction = "up" }))
			assert.is_true(saw_log("HUE_SET for Downstairs (zone) (device 2001) ignored: the device is unbound"))
			assert.equal(1, #sets)
		end)

		it("without group_set in ctx logs and returns false", function()
			Z = zone_lights.new({ http = http_ctx, now = function() return now end, lights = L })
			add_downstairs()
			assert.is_false(Z:set({ rid = DOWNSTAIRS, on = "true" }))
			assert.is_true(saw_log("no group_set in ctx"))
		end)

		it("passes a tap's urgent on as urgent = true and says so in its log line (#421 D12)", function()
			add_downstairs()
			assert.is_true(Z:set({ rid = DOWNSTAIRS, on = "true", brightness = "100", rate = "3000", urgent = "true" }))
			assert.same({ on = true, brightness = 100, rate = 3000, urgent = true }, sets[1].fields)
			assert.is_true(saw_log("grouped_light 8e7d6c5b on=true brightness=100 x=nil y=nil mirek=nil rate=3000 urgent"))
			assert.is_true(Z:set({ rid = DOWNSTAIRS, on = true, brightness = "42", rate = "0", urgent = true }))
			assert.same({ on = true, brightness = 42, rate = 0, urgent = true }, sets[2].fields, "a stop sent as a level")
			logged = {}
			assert.is_true(Z:set({ rid = DOWNSTAIRS, brightness = "50", urgent = "false" }))
			assert.same({ brightness = 50 }, sets[3].fields, "anything else is not urgent")
			assert.is_false(saw_log("urgent"))
			assert.is_false(Z:set({ rid = DOWNSTAIRS, urgent = "true" }), "urgent alone is nothing to set")
			assert.is_true(saw_log("carries nothing to set"))
			assert.equal(3, #sets)
		end)

		-- #421 D14: a zone light's tap is the same code path as a single
		-- light's, here on the real group queue (one PUT a second, a burst of
		-- three, as driver.lua's new_group_queue) and the real group_hold.
		it("sends a tap's start past the group bucket, and its stop as a dimming_delta stop or, unsent, a level (#421)",
			function()
				add_downstairs()
				local commands = require("bridge.commands")
				local group_hold = require("bridge.group_hold")
				local puts = {}
				local q = commands.new({ label = "grouped_light", rate_per_sec = 1, burst = 3,
					send = function(rid, body, cb) puts[#puts + 1] = { rid = rid, body = body, done = cb } end })
				local function group_set(rid, fields)
					q:set(rid, fields)
					return true
				end
				local gh = group_hold.new({ group_set = group_set, log = log })
				Z.ctx.group_set = group_set
				Z.ctx.group_dim = function(rid, body, level) return gh:dim(rid, body, level) end
				-- An urgent state's timer is 1 ms (#641), any other the debounce.
				local function flush()
					c4.fire_timers_of(1)
					c4.fire_timers_of(commands.DEBOUNCE_MS)
				end

				-- A slider drag on other groups has emptied the group bucket.
				for i = 1, 3 do
					q:set("other" .. i, { brightness = 10 * i })
				end
				flush()
				assert.equal(3, #puts)

				-- The tap's start goes at once.
				assert.is_true(Z:set({ rid = DOWNSTAIRS, on = "true", brightness = "100", rate = "3000", urgent = "true" }))
				flush()
				assert.equal(4, #puts, "the tap's start did not wait for a token")
				assert.equal(G_DOWNSTAIRS, puts[4].rid)
				assert.same({ on = { on = true }, dimming = { brightness = 100 }, dynamics = { duration = 3000 } },
					puts[4].body)
				puts[4].done({ ok = true, code = 200 })

				-- Its stop, after the start went out, with no hold running
				-- (group_hold G7): a dimming_delta stop, at once.
				assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "stop", level = "61" }))
				flush()
				assert.equal(5, #puts)
				assert.same({ dimming_delta = { action = "stop" } }, puts[5].body)
				puts[5].done({ ok = true, code = 200 })

				-- A start and a stop that meet in the queue: the stop's level at
				-- once, and nothing ramps (D13).
				assert.is_true(Z:set({ rid = DOWNSTAIRS, brightness = "0", rate = "2500", urgent = "true" }))
				assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "stop", level = "35" }))
				flush()
				assert.equal(6, #puts)
				assert.same({ on = { on = true }, dimming = { brightness = 35 } }, puts[6].body)
			end)
	end)

	describe("dim (HUE_DIM)", function()
		it("queues a dimming_delta up or down over the duration, clamped, default 5000 ms", function()
			add_downstairs()
			c4.sent = {}
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "up", duration = "5000" }))
			assert.same({ rid = G_DOWNSTAIRS, body = { dimming_delta = { action = "up", brightness_delta = 100 },
				dynamics = { duration = 5000 } } }, dims[1])
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "down", duration = "99999999" }))
			assert.equal(6000000, dims[2].body.dynamics.duration)
			assert.equal("down", dims[2].body.dimming_delta.action)
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "up", duration = "-5" }))
			assert.equal(0, dims[3].body.dynamics.duration)
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "up" }))
			assert.equal(5000, dims[4].body.dynamics.duration)
			assert.same({}, c4.sent, "no STATE")
		end)

		it("queues a stop without dynamics, carrying the device's level estimate", function()
			add_downstairs()
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "stop", level = "42" }))
			assert.same({ rid = G_DOWNSTAIRS, body = { dimming_delta = { action = "stop" } }, level = 42 }, dims[1])
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "stop" }))
			assert.is_nil(dims[2].level)
		end)

		-- Security review 2026-11-13 C-3 (#486).
		it("takes no duration or level that is not finite: the default, or none", function()
			add_downstairs()
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "up", duration = "inf" }))
			assert.equal(5000, dims[1].body.dynamics.duration)
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "up", duration = "nan" }))
			assert.equal(5000, dims[2].body.dynamics.duration)
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "stop", level = "nan" }))
			assert.is_nil(dims[3].level)
			assert.is_true(Z:dim({ rid = DOWNSTAIRS, direction = "stop", level = "inf" }))
			assert.is_nil(dims[4].level)
		end)

		it("refuses a bad direction, an unknown rid and a group_dim that queues nothing", function()
			add_downstairs()
			assert.is_false(Z:dim({ rid = DOWNSTAIRS, direction = "sideways" }))
			assert.is_true(saw_log("unknown direction sideways"))
			assert.is_false(Z:dim({ rid = "nope", direction = "up" }))
			assert.is_false(Z:dim({ direction = "up" }))
			Z.ctx.group_dim = function() return false end
			assert.is_false(Z:dim({ rid = DOWNSTAIRS, direction = "up" }))
			assert.is_true(saw_log("HUE_DIM for Downstairs (zone) (device 2001): nothing queued"))
			assert.same({}, dims)
		end)

		it("without group_dim in ctx logs and returns false", function()
			Z = zone_lights.new({ http = http_ctx, now = function() return now end, lights = L })
			add_downstairs()
			assert.is_false(Z:dim({ rid = DOWNSTAIRS, direction = "up" }))
			assert.is_true(saw_log("no group_dim in ctx"))
		end)
	end)

	-- #428 D8 (docs/offline-design.md §6.2): after a failed PUT on a
	-- grouped_light, the group queue's on_undelivered calls
	-- zone_lights:undelivered(grouped_rid), and every zone or room device on
	-- it hears its full state with reason "undelivered".
	describe("undelivered (#428 D8)", function()
		local function add_both()
			add_downstairs()                -- device 2001, grouped_light g003 on at 73.52
			Z:add(LIVING, LIVING_ROOM, done)  -- device 2002, grouped_light g002 on at 56.84
			c4.sent = {}
		end

		it("sends the full cached state with reason undelivered to the device on that grouped_light only", function()
			add_both()
			assert.equal(1, Z:undelivered(G_DOWNSTAIRS))
			assert.same({ "HUE_STATE@2001" }, commands_sent())
			local expected = Z:state_params(DOWNSTAIRS, "undelivered")
			assert.same(expected, c4.sent[1].params)
			assert.equal("undelivered", c4.sent[1].params.reason)
			assert.equal("true", c4.sent[1].params.on)
			assert.equal("73.52", c4.sent[1].params.brightness)
			assert.equal("true", c4.sent[1].params.online)
		end)

		it("carries the bridge's level, not the one a failed HUE_SET asked for", function()
			add_both()
			assert.is_true(Z:set({ rid = LIVING, brightness = "10", rate = "0" }))
			Z:undelivered(G_LIVING)
			assert.same({ "HUE_STATE@2002" }, commands_sent())
			assert.equal("56.84", c4.sent[1].params.brightness)
		end)

		it("still answers when the group's on/off and level are not known, so the device settles", function()
			add_downstairs({ body = '{"errors":[],"data":[]}' })
			c4.sent = {}
			assert.equal(1, Z:undelivered(G_DOWNSTAIRS))
			local params = c4.sent[1].params
			assert.equal("undelivered", params.reason)
			assert.equal(DOWNSTAIRS, params.rid)
			assert.is_nil(params.on)
			assert.is_nil(params.brightness)
		end)

		it("tells nobody for a grouped_light no device is on, an unknown one, or none", function()
			add_both()
			assert.equal(0, Z:undelivered(G_GARAGE))
			assert.equal(0, Z:undelivered("ffffffff-0000-4000-8000-0000000000aa"))
			assert.equal(0, Z:undelivered(""))
			assert.equal(0, Z:undelivered(nil))
			assert.same({}, c4.sent)
		end)

		it("tells a device no longer bound to the bridge nothing", function()
			add_both()
			Z.reg:set_state(DOWNSTAIRS, "unbound")
			assert.equal(0, Z:undelivered(G_DOWNSTAIRS))
			assert.same({}, c4.sent)
		end)
	end)

	describe("relink", function()
		it("re-points the entry at another zone or room, keeping the device, and tells it", function()
			add_downstairs()
			feed(F.events.zone_deleted)
			c4.sent = {}
			local ok, text = Z:relink("2001", GARAGE)
			assert.is_true(ok)
			assert.equal("Re-linked device 2001 (was Downstairs) to room Garage", text)
			assert.is_nil(Z:entry(DOWNSTAIRS))
			local entry = Z:entry(GARAGE)
			assert.equal(2001, entry.device_id)
			assert.equal("linked", entry.state)
			assert.equal("Garage", entry.name)
			assert.equal("room", entry.group_type)
			assert.equal(1, entry.light_count)
			assert.equal("/groups/1", entry.id_v1)
			assert.same({ has_color = false, has_cct = false, min_dim = 1 }, entry.caps)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("Hue room", c4.sent[1].params.model)
			assert.is_nil(c4.sent[1].params.state)
			assert.same({ rid = GARAGE, on = "false", brightness = "100", online = "true", lamps = "1", streaming_lamps = "0",
				streaming = "false", reason = "resync" }, c4.sent[2].params)
			assert.equal(2001, c4.persist.hue_zone_lights[GARAGE].device_id)
			assert.equal(0, #c4.renamed)
			assert.equal("1 zone light name differs from the Composer names: Downstairs is Garage Lights in Hue "
				.. "(Resolve Names)", Z:attention(), "the device keeps its name; Attention says so")
		end)

		-- Code analysis 2026-10-22 R5: a stale `announced` made false conflicts.
		it("forgets what the device announced when it is re-linked or tombstoned", function()
			add_downstairs()
			Z:hello({ rid = DOWNSTAIRS, device_id = "2001", kind = "group" })
			assert.equal(DOWNSTAIRS, Z.announced[2001].rid)
			feed(F.events.zone_deleted)
			assert.is_true((Z:relink("2001", GARAGE)))
			assert.is_nil(Z.announced[2001])
			-- A restored device announcing the old rid is no conflict with device 2001.
			c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
			assert.is_true(Z:hello({ rid = DOWNSTAIRS, device_id = "2099", kind = "group" }))
			assert.equal(2099, Z:entry(DOWNSTAIRS).device_id)
			assert.is_false(saw_log("both announce"))
			-- Deleted in Composer while the bridge was not watching.
			fake.project.devices[2099] = nil
			c4.bindings = {}
			c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
			assert.same({ DOWNSTAIRS }, Z:reconcile().tombstoned)
			assert.is_nil(Z.announced[2099])
			-- A goodbye that names the rid alone.
			Z:hello({ rid = GARAGE, device_id = "2001", kind = "group" })
			assert.truthy(Z:goodbye({ rid = GARAGE }))
			assert.is_nil(Z.announced[2001])
		end)

		it("suggests the zone made again under its name and type (a bridge reset, §4 finding 9), never re-linking by "
			.. "itself", function()
			add_downstairs()
			feed(F.events.zone_deleted)
			assert.equal("gone", Z:entry(DOWNSTAIRS).state)
			assert.same({}, Z:suggestions(), "no zone of its name on the bridge yet")
			-- The Downstairs zone made again: a new rid, the same name.
			local NEW_DOWNSTAIRS = "7d6c5b4a-0000-4000-8000-00000000z0a1"
			local function groups(zone)
				L:absorb({ room = decode_data(F.room), zone = decode_data(zone), bridge_home = decode_data(F.bridge_home) })
			end
			groups(replace(F.zone, DOWNSTAIRS, NEW_DOWNSTAIRS))
			local s = Z:suggestions()
			assert.equal(1, #s)
			assert.same({ 2001, NEW_DOWNSTAIRS, "same name", true, "Downstairs (zone)" },
				{ s[1].device_id, s[1].rid, s[1].why, s[1].apply, s[1].text })
			assert.same({ { device_id = 2001, rid = NEW_DOWNSTAIRS, text = "Downstairs (zone)", why = "same name" } },
				Z:suggested(), "what Link Device's dev:suggested applies")
			assert.equal("gone", Z:entry(DOWNSTAIRS).state, "only suggested")
			assert.equal(0, #c4.renamed)
			-- A zone of another name, or a room of that name, is no match.
			groups(replace(replace(F.zone, DOWNSTAIRS, NEW_DOWNSTAIRS), '"name":"Downstairs"', '"name":"Ground Floor"'))
			assert.same({}, Z:suggestions())
			groups(replace(replace(F.zone, DOWNSTAIRS, NEW_DOWNSTAIRS), '"type":"zone"', '"type":"room"'))
			assert.same({}, Z:suggestions())
			-- Link Device re-links it to the suggestion.
			groups(replace(F.zone, DOWNSTAIRS, NEW_DOWNSTAIRS))
			assert.is_true((Z:relink(2001, NEW_DOWNSTAIRS)))
			assert.equal("Downstairs", Z:entry(NEW_DOWNSTAIRS).name)
		end)

		it("refuses bad arguments, unknown devices, held groups, a light rid and groups not on the bridge", function()
			add_downstairs()
			Z:add(LIVING, nil, done)
			assert.same({ false, "Not re-linked: pick a device and a zone or room" }, { Z:relink(nil, GARAGE) })
			assert.same({ false, "Not re-linked: pick a device and a zone or room" }, { Z:relink(2001, "") })
			assert.same({ false, "Not re-linked: device 999 is not a registered zone light" }, { Z:relink(999, GARAGE) })
			assert.same({ false, "Not re-linked: device 2001 is already linked to Downstairs (zone)" },
				{ Z:relink(2001, DOWNSTAIRS) })
			assert.same({ false, "Not re-linked: Living Room (room) is already linked to device 2002" },
				{ Z:relink(2001, LIVING) })
			assert.same({ false, "Not re-linked: device 2001 is a zone light; pick a zone or room" },
				{ Z:relink(2001, F.rids.living) })
			assert.same({ false, "Not re-linked: zone or room nope is not on the bridge (Diagnostics ▸ Read everything "
				.. "from the bridge now, then try again)" }, { Z:relink(2001, "nope") })
			assert.same({ false, "Not re-linked: zone or room " .. F.group_rids.home .. " is not on the bridge (Diagnostics ▸ "
				.. "Read everything "
				.. "from the bridge now, then try again)" }, { Z:relink(2001, F.group_rids.home) })
			assert.equal(2001, Z:entry(DOWNSTAIRS).device_id)
		end)
	end)

	describe("forget", function()
		it("removes the entry, unbinds, tells the device, and lists the group under Add Zone Light again", function()
			add_downstairs()
			c4.sent = {}
			local ok, text = Z:forget("2001")
			assert.is_true(ok)
			assert.equal("Forgot Downstairs (zone, device 2001): unbound and left in the project for you to delete", text)
			assert.is_nil(Z:entry(DOWNSTAIRS))
			assert.same({ { id = 2001, command = "HUE_FORGOTTEN", params = { rid = DOWNSTAIRS, name = "Downstairs" } } },
				c4.sent)
			assert.same({ { 2001, 1 } }, c4.calls_to("Unbind"))
			assert.is_nil(c4.persist.hue_zone_lights[DOWNSTAIRS])
			assert.is_nil(c4.persist.hue_zone_light_tombstones[DOWNSTAIRS], "forget leaves no tombstone")
			assert.same({ DOWNSTAIRS }, { values(Z:picker_groups())[2] })
			assert.same({ false, "Not forgotten: pick a device first" }, { Z:forget(nil) })
			assert.same({ false, "Not forgotten: device 2001 is not a registered zone light" }, { Z:forget(2001) })
		end)

		it("forget_request from the device: by device id, by rid, and nil for a device that is not ours", function()
			add_downstairs()
			Z:add(LIVING, nil, done)
			c4.sent = {}
			assert.is_true((Z:forget_request({ rid = DOWNSTAIRS, device_id = "2001" })))
			assert.is_true((Z:forget_request({ rid = LIVING })))
			assert.equal(0, Z:count())
			assert.is_nil(Z:forget_request({ rid = F.rids.living, device_id = "2099", name = "Lamp" }))
			assert.is_nil(Z:forget_request({}))
			assert.equal(2, #c4.sent, "a stranger is not told anything here; the lights' module does that")
		end)
	end)

	describe("link_devices", function()
		local function bound_light_device(id, name)
			fake.project.devices[id] = { name = name, room_id = LIVING_ROOM, c4i = "hue_light.c4z", driver_name = "Hue Light" }
			c4:Bind(15, 1, id, 1, "HUE_BRIDGE")
		end

		it("counts only the hue_light devices announcing kind group, or saying nothing, outside the skip set", function()
			resync()
			bound_light_device(4242, "Lamp")
			Z:hello({ rid = F.rids.living, device_id = "4242", name = "Lamp", model = "Hue color lamp" })
			assert.equal("No zone light devices are bound to this bridge", Z:link_devices())
			bound_light_device(4243, "Downstairs")
			assert.equal("No zone light devices are bound to this bridge", Z:link_devices({ [4243] = true }), "in the skip set")
			assert.equal("No zone light devices are bound to this bridge", Z:link_devices({ 4243 }), "a list works too")
			add_downstairs()
			assert.equal("All 1 bound zone light devices are registered", Z:link_devices({ [4243] = true }))
		end)

		it("adopts by announced rid, by a zone's name, by a room's creation name, and reports the rest", function()
			resync()
			for id, name in pairs({ [2091] = "Whatever", [2092] = "Downstairs", [2093] = "Living Room Lights",
				[2094] = "Garage", [2095] = "Mystery", [2096] = "Attic", [2097] = "Attic" }) do
				bound_light_device(id, name)
			end
			Z:hello({ rid = GARAGE, device_id = "2091", name = "Garage", kind = "group" })  -- adopted at once by its hello
			c4.sent = {}
			Z.registry[GARAGE] = nil  -- pretend the registry was lost; the hello was remembered
			Z.reg.lights[GARAGE] = nil
			local text = Z:link_devices()
			assert.equal("Linked 3 zone light devices: Whatever (device 2091) to Garage (room) by its rid, "
				.. "Downstairs (device 2092) to Downstairs (zone) by name, "
				.. "Living Room Lights (device 2093) to Living Room (room) by name; "
				.. "not linked 4: Garage (device 2094): no unimported Hue zone or room has that name; rename the device in "
				.. "Composer to the zone's exact name (a room's as \"<Room> Lights\") and run Link Device again; "
				.. "Mystery (device 2095): no unimported Hue zone or room has that name; rename the device in Composer to the "
				.. "zone's exact name (a room's as \"<Room> Lights\") and run Link Device again; "
				.. "Attic (device 2096): 2 bound devices share that name; rename one in Composer and run Link Device again; "
				.. "Attic (device 2097): 2 bound devices share that name; rename one in Composer and run Link Device again",
				text)
			assert.equal(2091, Z:entry(GARAGE).device_id)
			assert.equal(2092, Z:entry(DOWNSTAIRS).device_id)
			assert.equal(2093, Z:entry(LIVING).device_id)
			assert.same({ "HUE_CONFIGURE@2091", "HUE_STATE@2091", "HUE_CONFIGURE@2092", "HUE_STATE@2092", "HUE_CONFIGURE@2093",
				"HUE_STATE@2093" }, commands_sent())
			assert.equal("Living Room Lights", c4.added[1] and c4.added[1].name or "Living Room Lights", "nothing was created")
			assert.equal(0, #c4.added)
		end)

		it("reports a device whose announced rid another device holds, and a group not on the bridge as gone", function()
			add_downstairs()
			bound_light_device(2099, "Downstairs")
			Z:hello({ rid = DOWNSTAIRS, device_id = "2099", kind = "group" })
			bound_light_device(2098, "Old")
			Z:hello({ rid = "vanished", device_id = "2098", kind = "group" })  -- no name announced: the Composer name serves
			Z.registry["vanished"] = nil
			Z.reg.lights["vanished"] = nil
			assert.equal("Linked 1 zone light device: Old (device 2098) to Old by its rid (not on the bridge: marked gone); "
				.. "not linked 1: Downstairs (device 2099) announces Downstairs (zone), which device 2001 holds "
				.. "(Forget Device on one of them)", Z:link_devices())
			assert.equal("gone", Z:entry("vanished").state)
		end)

		it("uses the hellos when the project lookup is unavailable", function()
			Z = new_zone_lights({ project = { devices = function() return nil end } })
			Z:load()
			resync()
			c4:Bind(15, 1, 2091, 1, "HUE_BRIDGE")
			c4:Bind(15, 1, 4242, 1, "HUE_BRIDGE")
			assert.equal("No zone light devices are bound to this bridge", Z:link_devices())
			Z.announced[2091] = { rid = DOWNSTAIRS, kind = "group" }
			Z.announced[4242] = { rid = F.rids.living, model = "Hue color lamp" }
			assert.equal("Linked 1 zone light device: device 2091 (device 2091) to Downstairs (zone) by its rid",
				Z:link_devices())
			assert.equal(2091, Z:entry(DOWNSTAIRS).device_id)
		end)
	end)

	describe("names", function()
		local function import_two()
			add_downstairs()
			Z:add(LIVING, nil, done)
			-- The proxies the fake made for the two devices.
			Z.registry[DOWNSTAIRS].proxy_id = 3001
			Z.registry[LIVING].proxy_id = 3002
		end

		it("compares the Composer name with the creation name and renames through the proxy", function()
			import_two()
			assert.equal("No Composer names differ from the Hue zone and room names", Z:adopt_hue_names())
			assert.same({}, Z:name_differences())
			fake.project.devices[3001].name = "Bedside"
			fake.project.devices[3002].name = "Living Room"
			local diffs = Z:name_differences()
			assert.equal(2, #diffs)
			assert.equal("Downstairs", diffs[1].expected)
			assert.equal("Living Room Lights", diffs[2].expected)
			assert.equal("2 zone light names differ from the Composer names: Bedside is Downstairs in Hue, "
				.. "Living Room is Living Room Lights in Hue (Resolve Names)", Z:attention())
			assert.equal("Renamed 2 zone light devices: Bedside → Downstairs (device 2001), "
				.. "Living Room → Living Room Lights (device 2002)", Z:adopt_hue_names())
			assert.same({ { id = 3001, name = "Downstairs" }, { id = 3002, name = "Living Room Lights" } }, c4.renamed)
			assert.equal("None", Z:attention())
		end)

		it("never syncs with the names sync of 1.2 (D11): its differences point to Resolve Names, its pair stays",
			function()
			import_two()
			local calls = 0
			Z:set_names(setmetatable({}, { __index = function()
				return function() calls = calls + 1 end
			end }))
			fake.project.devices[3001].name = "Bedside"
			assert.equal("1 zone light name differs from the Composer names: Bedside is Downstairs in Hue (Resolve Names)",
				Z:attention())
			assert.equal("Accepted 1 zone light name difference: Bedside (Hue: Downstairs)", Z:accept_names())
			Z:resync(done)
			assert.equal(0, calls, "no pass, no hooks: zone lights are rooms for D6")
		end)

		it("accepts differences until the Hue name changes, and skips devices without a proxy id", function()
			import_two()
			fake.project.devices[3001].name = "Bedside"
			assert.equal("Accepted 1 zone light name difference: Bedside (Hue: Downstairs)", Z:accept_names())
			assert.equal("Downstairs", c4.persist.hue_zone_lights[DOWNSTAIRS].name_dismissed)
			assert.equal("None", Z:attention())
			assert.equal("No Composer names differ from the Hue zone and room names", Z:accept_names())
			feed(F.events.zone_renamed)
			assert.equal("1 zone light name differs from the Composer names: Bedside is Ground Floor in Hue "
				.. "(Resolve Names)", Z:attention())
			Z.registry[DOWNSTAIRS].proxy_id = nil
			assert.equal("Not renamed 1: Downstairs (device 2001): no proxy id known", Z:adopt_hue_names(),
				"without a proxy id the protocol device's own name is compared")
		end)
	end)

	-- Security review 2026-10-25 finding 8: AddDevice, Adopt Hue Names and
	-- the device's Hue Name and Hue Room rows get display names; the registry
	-- keeps Hue's own. bridge/owner_spec.lua has the upgrade cases.
	describe("names that reach Control4 (security review 2026-10-25 finding 8)", function()
		-- The Living Room called at length, with a newline, in an app paired
		-- with the bridge (JSON contents), as the registry keeps it ...
		local ROOM = "Living Room\\n with the bay window seat and the doors to the garden"
		local RAW = "Living Room\n with the bay window seat and the doors to the garden"
		-- ... and the display names of the name and of "<Room> Lights".
		local SHOWN = "Living Room with the bay window seat and the doors to the garden"
		local SHOWN_LIGHTS = SHOWN .. " Lights"

		-- The lights' caches with the Living Room and the Downstairs zone named
		-- as given (JSON contents), then a fresh Z over them.
		local function groups_named(room, zone)
			L = lights.new({ http = http_ctx, now = function() return now end })
			L:absorb({ light = decode_data(F.light), device = decode_data(F.device),
				zigbee = decode_data(F.zigbee_connectivity),
				room = decode_data(replace(F.room, '"name":"Living Room"', '"name":"' .. room .. '"')),
				zone = decode_data(replace(F.zone, '"name":"Downstairs"', '"name":"' .. zone .. '"')),
				bridge_home = decode_data(F.bridge_home) })
			Z = new_zone_lights()
		end

		it("adds a room device under the display name of '<Room> Lights'; the device hears display names", function()
			groups_named(ROOM, "Downstairs")
			resync()
			Z:add(LIVING, LIVING_ROOM, done)
			assert.is_true(last_result().ok)
			assert.equal(SHOWN_LIGHTS, c4.added[1].name)
			local configure = sent_to(2001, "HUE_CONFIGURE")[1].params
			assert.same({ SHOWN, SHOWN }, { configure.name, configure.hue_room })
			assert.equal(RAW, Z:entry(LIVING).name, "the registry keeps Hue's name")
		end)

		it("does not list a room device an older build created under the raw name", function()
			groups_named(ROOM, "Downstairs")
			resync()
			Z:add(LIVING, LIVING_ROOM, done)
			Z.registry[LIVING].proxy_id = 3001
			fake.project.devices[3001].name = RAW .. " Lights"  -- what an older build's AddDevice was given
			assert.same({}, Z:name_differences())
			assert.equal("No Composer names differ from the Hue zone and room names", Z:adopt_hue_names())
			assert.same({}, c4.renamed)
		end)

		it("adds a zone whose Hue name has nothing to show as Hue zone light", function()
			groups_named("Living Room", "\\t\\n")
			resync()
			Z:add(DOWNSTAIRS, GARAGE_ROOM, done)
			assert.is_true(last_result().ok)
			assert.equal("Hue zone light", c4.added[1].name)
			local configure = sent_to(2001, "HUE_CONFIGURE")[1].params
			assert.is_nil(configure.name)
			assert.equal("(zone)", configure.hue_room)
		end)
	end)

	describe("pickers", function()
		it("picker_groups lists zones then rooms with their light counts, deleted ones last", function()
			assert.same({ "Attic (zone, no lights)", "Downstairs (zone, 2 lights)", "Garage (room, 1 light)",
				"Living Room (room, 2 lights)" }, texts(Z:picker_groups()))
			assert.same({ ATTIC, DOWNSTAIRS, GARAGE, LIVING }, values(Z:picker_groups()))
			add_downstairs()
			Z:add(GARAGE, nil, done)
			Z:goodbye({ device_id = "2002" })
			assert.same({ "Attic (zone, no lights)", "Living Room (room, 2 lights)",
				"Garage (room, 1 light) (deleted from Composer " .. os.date("%Y-%m-%d", T0) .. ")" }, texts(Z:picker_groups()))
			Z:add(GARAGE, nil, done)
			Z:add(LIVING, nil, done)
			Z.reg.lights[ATTIC] = { device_id = 11, state = "linked" }
			assert.same({ { text = "(every zone and room on the bridge is imported)", value = "" } }, Z:picker_groups())
		end)

		it("replaces commas in names with spaces", function()
			L:absorb({ room = decode_data(F.room), bridge_home = decode_data(F.bridge_home),
				zone = decode_data(F.zone:gsub('"name":"Downstairs"', '"name":"Down, stairs"')) })
			assert.equal("Down  stairs (zone, 2 lights)", texts(Z:picker_groups())[2])
		end)

		it("picker_relink_devices and picker_forget_devices name the kind, empty arrays when there is nothing", function()
			assert.same({}, Z:picker_relink_devices())
			assert.same({}, Z:picker_forget_devices())
			add_downstairs()
			Z:add(LIVING, nil, done)
			Z:add(GARAGE, nil, done)
			assert.same({ "Downstairs (zone light, device 2001)", "Garage (room light, device 2003)",
				"Living Room (room light, device 2002)" }, texts(Z:picker_forget_devices()))
			now = T0 + 3600 * 24
			feed(F.events.zone_deleted)
			Z:on_binding_changed(1, "HUE_BRIDGE", false, 2003)
			local date = os.date("%m-%d", now)
			assert.same({ "Downstairs (zone light, device 2001, gone since " .. date .. ")",
				"Garage (room light, device 2003, unbound since " .. date .. ")" }, texts(Z:picker_relink_devices()))
			assert.same({ "2001", "2003" }, values(Z:picker_relink_devices()))
			assert.same({ "Downstairs (zone light, device 2001) gone", "Garage (room light, device 2003) unbound",
				"Living Room (room light, device 2002)" }, texts(Z:picker_forget_devices()))
		end)
	end)

	describe("summary and attention", function()
		it("#325: the row's one wording: imported and new always, missing, unbound and deleted only when not 0, "
			.. "singular and plural; a zone without lights is not new", function()
			assert.equal("2 zones + 2 rooms on bridge, 0 imported, 3 new", Z:summary(),
				"the Attic holds no lights: Add Zone Light refuses it, so it is not new")
			add_downstairs()
			assert.equal("2 zones + 2 rooms on bridge, 1 imported, 2 new", Z:summary())
			feed(F.events.zone_deleted)
			assert.equal("1 zone + 2 rooms on bridge, 1 imported, 2 new, 1 missing", Z:summary(),
				"missing appears, the zero unbound and deleted stay out")

			-- One of each, then none at all (a cache handed to ctx counts as fetched).
			local groups = require("bridge.groups")
			local cache = groups.new()
			cache:absorb({ decode_data(F.zone)[2], decode_data(F.room)[2] })  -- the Attic and the Garage
			Z = zone_lights.new({ http = http_ctx, groups = cache })
			assert.equal("1 zone + 1 room on bridge, 0 imported, 1 new", Z:summary(), "the Garage alone is new")
			Z = zone_lights.new({ http = http_ctx, groups = groups.new() })
			assert.equal("0 zones + 0 rooms on bridge, 0 imported, 0 new", Z:summary())
		end)

		it("lists missing, unbound and conflicting group devices and name differences as separate items", function()
			add_downstairs()
			Z:add(LIVING, nil, done)
			Z:add(GARAGE, nil, done)
			now = T0 + 60
			feed(F.events.zone_deleted)
			Z:on_binding_changed(1, "HUE_BRIDGE", false, 2003)
			Z:hello({ rid = LIVING, device_id = "2099", kind = "group" })
			fake.project.devices[2002].name = "Lounge"
			local items = Z:attention_items()
			assert.same({
				"1 zone light missing from the bridge: Downstairs (device 2001, since " .. os.date("%Y-%m-%d", T0 + 60)
					.. ") (Link or Forget Device)",
				"1 unbound zone light device: Garage (device 2003) (bind it to this bridge in Composer, or Forget Device)",
				"2 devices claim Hue room Living Room: 2002 and 2099 (Forget Device on one of them)",
				"1 zone light name differs from the Composer names: Lounge is Living Room Lights in Hue "
					.. "(Resolve Names)",
			}, items)
			assert.equal(table.concat(items, "; "), Z:attention())
		end)
	end)

	describe("load and configure_all", function()
		it("configures every bound entry from the persisted record before any GET, counts and caps included", function()
			c4.persist.hue_zone_lights = {
				[DOWNSTAIRS] = { device_id = 2001, name = "Downstairs", group_type = "zone", light_count = 2, no_lights = false,
					caps = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 1 }, id_v1 = "/groups/3",
					state = "linked" },
				["gone-zone"] = { device_id = 2002, name = "Cellar", group_type = "zone", light_count = "0", no_lights = "true",
					state = "gone", gone_since = T0 - 5 },
				[GARAGE] = { device_id = 2003, name = "Garage", group_type = "room", state = "unbound", unbound_since = T0 - 5 },
			}
			-- No lights instance at all: everything must come from the entries.
			Z = zone_lights.new({ http = http_ctx, now = function() return now end })
			Z:load()
			assert.equal(3, Z:count())
			assert.equal(2, Z:configure_all())
			assert.same({ "HUE_CONFIGURE@2002", "HUE_CONFIGURE@2001" }, commands_sent(), "name order")
			assert.same({ rid = DOWNSTAIRS, name = "Downstairs", kind = "group", group_type = "zone", model = "Hue zone",
				light_count = "2", no_lights = "false", hue_room = "Downstairs (zone)", id_v1 = "/groups/3", has_color = "true",
				has_cct = "true", mirek_min = "153", mirek_max = "500", min_dim = "1" }, c4.sent[2].params)
			assert.same({ rid = "gone-zone", name = "Cellar", kind = "group", group_type = "zone", model = "Hue zone",
				light_count = "0", no_lights = "true", hue_room = "Cellar (zone)", has_color = "false", has_cct = "false",
				min_dim = "1", state = "gone", gone_since = tostring(T0 - 5) }, c4.sent[1].params)
			assert.equal("3 imported", Z:summary())
			assert.equal("1 zone light missing from the bridge: Cellar (device 2002, since " .. os.date("%Y-%m-%d", T0 - 5)
				.. ") (Link or Forget Device); 1 unbound zone light device: Garage (device 2003) (bind it to "
				.. "this bridge in Composer, or Forget Device)", Z:attention())
			assert.is_true(Z.configured_once)
		end)

		it("after load, a resync refreshes the entries from the cache and sends CONFIGURE only on change", function()
			c4.persist.hue_zone_lights = {
				[DOWNSTAIRS] = { device_id = 2001, name = "Old Downstairs", group_type = "zone", light_count = 5, state = "linked",
					caps = { has_color = false, has_cct = false } },
			}
			c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
			Z:load()
			Z:configure_all()
			c4.sent = {}
			resync()
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("Downstairs", c4.sent[1].params.name)
			assert.equal("2", c4.sent[1].params.light_count)
			assert.equal("true", c4.sent[1].params.has_color)
			assert.equal("/groups/3", c4.sent[1].params.id_v1)
			assert.equal("Downstairs", Z:entry(DOWNSTAIRS).name)
			assert.equal(2, #c4.calls_to("PersistSetValue"), "one save of the two keys for the whole resync")
			c4.sent = {}
			resync()
			assert.same({ "HUE_STATE@2001" }, commands_sent())
		end)

		it("does not judge a missing group before the lights have fetched the groups", function()
			c4.persist.hue_zone_lights = { [DOWNSTAIRS] = { device_id = 2001, name = "Downstairs", group_type = "zone",
				state = "linked" } }
			c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
			L = lights.new({ http = http_ctx, now = function() return now end })  -- nothing fetched yet
			Z = new_zone_lights()
			Z:load()
			Z:configure_all()
			c4.sent = {}
			resync()
			assert.equal("linked", Z:entry(DOWNSTAIRS).state)
			assert.same({}, c4.sent, "no state is known yet, nothing is told")
			assert.equal("1 imported", Z:summary())
		end)
	end)

	describe("list_items", function()
		local function deleted(ts)
			return " (deleted from Composer " .. os.date("%Y-%m-%d", ts) .. ")"
		end

		local function no_commas(items)
			for _, item in ipairs(items) do
				assert.is_nil(item:find(",", 1, true), "comma in " .. item)
			end
		end

		it("is empty without groups or a registry", function()
			Z = zone_lights.new({ http = http_ctx })
			assert.same({}, Z:list_items())
		end)

		it("lists zones then rooms with the picker's labels, ';' inside the parentheses, and the device", function()
			assert.same({ "Attic (zone; no lights)", "Downstairs (zone; 2 lights)", "Garage (room; 1 light)",
				"Living Room (room; 2 lights)" }, Z:list_items())
			add_downstairs()
			Z:add(LIVING, nil, done)
			assert.same({ "Attic (zone; no lights)", "Downstairs (zone; 2 lights) → device 2001", "Garage (room; 1 light)",
				"Living Room (room; 2 lights) → device 2002" }, Z:list_items())
		end)

		it("marks a zone light whose device sits in another Control4 room than its zone or room maps to (1.2)", function()
			add_downstairs()          -- device 2001, Downstairs (unmapped) into the Garage
			Z:add(LIVING, nil, done)  -- device 2002 into the room the Living Room maps to
			assert.same({}, Z:room_marks(), "an unmapped zone marks nothing")
			L:set_room_mapping(DOWNSTAIRS, LIVING_ROOM)
			fake.move_device(2002, GARAGE_ROOM)
			assert.same({ "Attic (zone; no lights)", "Downstairs (zone; 2 lights) → device 2001 (in Garage instead of "
				.. "Living Room)", "Garage (room; 1 light)", "Living Room (room; 2 lights) → device 2002 (in Garage instead of "
				.. "Living Room)" }, Z:list_items())
			assert.equal(GARAGE_ROOM, fake.project.devices[2001].room_id, "nothing moved")
		end)

		it("marks tombstones, groups deleted in Hue (after the rooms) and unbound devices", function()
			add_downstairs()          -- device 2001
			Z:add(LIVING, nil, done)  -- device 2002
			Z:add(GARAGE, nil, done)  -- device 2003
			now = T0 + 100
			Z:goodbye({ device_id = "2002" })
			feed(F.events.zone_deleted)
			Z:on_binding_changed(1, "HUE_BRIDGE", false, 2003)
			assert.same({
				"Attic (zone; no lights)",
				"Garage (room; 1 light) (unbound; device 2003)",
				"Living Room (room; 2 lights)" .. deleted(T0 + 100),
				"Downstairs (zone; 2 lights) (deleted in Hue; device 2001)",
			}, Z:list_items())
			assert.equal("1 zone + 2 rooms on bridge, 2 imported, 0 new, 1 missing, 1 unbound, 1 deleted", Z:summary())
		end)

		it("reads the registry alone before the groups are fetched", function()
			add_downstairs()
			Z = new_zone_lights({ lights = lights.new({ http = http_ctx }) })
			Z:load()
			assert.is_false(Z:groups_loaded())
			assert.same({ "Downstairs (zone; 2 lights) → device 2001" }, Z:list_items())
		end)

		it("turns commas in names into U+201A so Composer keeps one line per group", function()
			L:absorb({ room = decode_data(F.room), bridge_home = decode_data(F.bridge_home),
				zone = decode_data(F.zone:gsub('"name":"Downstairs"', '"name":"Down, stairs"')) })
			local items = Z:list_items()
			assert.equal("Down‚ stairs (zone; 2 lights)", items[2])
			assert.equal(4, #items)
			no_commas(items)
		end)
	end)

	-- Issue #58 (docs/zone-light-design.md Decision 7): the bridge clamps a
	-- zone light's PUTs to the members' common colour temperature range too.
	describe("limits (issue #58)", function()
		it("gives the group queue the members' intersected CT range, exactly as the device's CONFIGURE", function()
			add_downstairs()
			Z:add(LIVING, nil, done)
			Z:add(GARAGE, GARAGE_ROOM, done)
			-- Downstairs: Garage White (white) and Living Room Lamp (153-500).
			assert.same({ min_dim = 1, mirek_min = 153, mirek_max = 500 }, Z:limits(G_DOWNSTAIRS))
			-- Living Room: Hallway Ambiance (153-454) and Living Room Lamp (153-500).
			assert.same({ min_dim = 1, mirek_min = 153, mirek_max = 454 }, Z:limits(G_LIVING))
			for id, grouped in pairs({ [2001] = G_DOWNSTAIRS, [2002] = G_LIVING, [2003] = G_GARAGE }) do
				local configure = sent_to(id, "HUE_CONFIGURE")[1].params
				local limits = Z:limits(grouped)
				assert.equal(configure.mirek_min, limits.mirek_min and tostring(limits.mirek_min), id)
				assert.equal(configure.mirek_max, limits.mirek_max and tostring(limits.mirek_max), id)
				assert.equal(configure.min_dim, tostring(limits.min_dim), id)
			end
			-- Garage: Garage White alone, no CT member: no range, the queue keeps its defaults.
			assert.same({ min_dim = 1 }, Z:limits(G_GARAGE))
			assert.are_not.equal(Z:limits(G_LIVING), Z:limits(G_LIVING), "a fresh table each call")
		end)

		it("is nil for a grouped_light no zone light owns, or a group whose members are unknown", function()
			add_downstairs()
			assert.is_nil(Z:limits(G_LIVING), "the Living Room has no zone light")
			assert.is_nil(Z:limits(F.grouped_light_rids.home))
			assert.is_nil(Z:limits("nope"))
			assert.is_nil(Z:limits(nil))
			assert.is_nil(Z:limits(""))
			Z.registry[DOWNSTAIRS].caps = nil  -- adopted before its group was ever seen: nothing known of the members
			assert.is_nil(Z:limits(G_DOWNSTAIRS))
		end)

		it("follows the members: a membership change narrows the range", function()
			add_downstairs()
			feed(F.events.zone_children)  -- Hallway Ambiance (153-454) joins Downstairs
			assert.same({ min_dim = 1, mirek_min = 153, mirek_max = 454 }, Z:limits(G_DOWNSTAIRS))
			assert.equal("454", c4.sent[#c4.sent].params.mirek_max, "the CONFIGURE says the same")
		end)
	end)

	-- Issue #249 (docs/group-hold-design.md G3): the members a hold on a
	-- grouped_light fans out over, for any zone or room of the cache.
	describe("lights_of_grouped_light (issue #249)", function()
		it("gives a zone's light children in the zone's order, without any zone light registered", function()
			assert.same({}, Z:device_ids(), "nothing registered")
			assert.same({ F.rids.garage, F.rids.living }, Z:lights_of_grouped_light(G_DOWNSTAIRS))
		end)

		it("gives a room's lights through its device children, in the room's order", function()
			assert.same({ F.rids.hallway, F.rids.living }, Z:lights_of_grouped_light(G_LIVING))
			assert.same({ F.rids.garage }, Z:lights_of_grouped_light(G_GARAGE))
		end)

		it("is empty for the bridge_home, an unknown grouped_light, a group rid or no rid at all", function()
			assert.same({}, Z:lights_of_grouped_light(F.grouped_light_rids.home))
			assert.same({}, Z:lights_of_grouped_light("8e7d6c5b-0000-4000-8000-00000000g0ff"))
			assert.same({}, Z:lights_of_grouped_light(DOWNSTAIRS), "a zone's own rid is not its grouped_light")
			assert.same({}, Z:lights_of_grouped_light(nil))
			assert.same({}, Z:lights_of_grouped_light(""))
			assert.same({}, Z:lights_of_grouped_light(42))
		end)

		it("is empty without a group cache", function()
			Z = zone_lights.new({ http = http_ctx })
			assert.same({}, Z:lights_of_grouped_light(G_DOWNSTAIRS))
		end)

		it("follows the zone's members and its grouped_light: joined, emptied, refilled", function()
			add_downstairs()
			feed(F.events.zone_children)  -- Hallway Ambiance joins Downstairs
			assert.same({ F.rids.garage, F.rids.living, F.rids.hallway }, Z:lights_of_grouped_light(G_DOWNSTAIRS))
			feed(F.events.zone_emptied)
			assert.same({}, Z:lights_of_grouped_light(G_DOWNSTAIRS), "the deleted grouped_light names nothing")
			feed(F.events.zone_refilled)
			assert.same({}, Z:lights_of_grouped_light(G_DOWNSTAIRS))
			assert.same({ F.rids.garage }, Z:lights_of_grouped_light(F.refilled_grouped_light_rid))
		end)

		it("hands out a fresh table each call and changes nothing", function()
			local first = Z:lights_of_grouped_light(G_LIVING)
			first[1] = "changed"
			assert.same({ F.rids.hallway, F.rids.living }, Z:lights_of_grouped_light(G_LIVING))
			assert.equal(0, #c4.sent)
			assert.equal(0, #c4.transfers)
			assert.same({}, sets)
			assert.same({}, dims)
		end)
	end)
end)
