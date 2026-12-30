local json = require("dkjson")
local fake = require("helpers.fake_c4")
local log = require("common.log")
local F = require("fixtures.hue_resources")

-- Device ids after import_all(): Import All New Lights creates the three
-- lights with a mapped Hue room in name order (Garage White into Garage,
-- Hallway Ambiance and Living Room Lamp into Living Room); Kitchen Strip is in
-- no Hue room and is added by hand into Living Room.
local ID = { garage = 2001, hallway = 2002, living = 2003, kitchen = 2004 }
local GARAGE_ROOM, LIVING_ROOM = 8, 7

-- A replacement bulb for Garage White: a new rid on the same device (same MAC).
local REPLACED = "9a8b7c6d-5e4f-4a3b-2c1d-0e9f8a7b6c99"
local NEW_BULB = "ffffffff-0000-4000-8000-00000000new1"

local T0 = 1761000000

describe("bridge.lights", function()
	local lights, http, c4, L, results, logged, now

	-- The driver's http wrapper: adds ip and key and calls bridge.http.
	local function http_ctx(req, cb)
		req.ip = "192.0.2.10"
		req.key = "k"
		return http.request(req, cb)
	end

	-- The light fixture reduced to the given keys (fixture order kept).
	local function lights_json(keys)
		local keep = {}
		for _, key in ipairs(keys) do keep[F.rids[key]] = true end
		local doc = json.decode(F.light)
		local data = {}
		for _, item in ipairs(doc.data) do
			if keep[item.id] then data[#data + 1] = item end
		end
		doc.data = data
		return json.encode(doc)
	end

	local function saw_log(text)
		for _, line in ipairs(logged) do
			if line:find(text, 1, true) then return true end
		end
		return false
	end

	local function log_index(text)
		for i, line in ipairs(logged) do
			if line:find(text, 1, true) then return i end
		end
		return nil
	end

	local function new_lights(extra)
		local ctx = { http = http_ctx, now = function() return now end }
		for k, v in pairs(extra or {}) do ctx[k] = v end
		return lights.new(ctx)
	end

	local function done(ok, text)
		table.insert(results, { ok = ok, text = text })
	end

	local function last_result()
		return results[#results] or {}
	end

	-- Answer the six serial GETs with the fixtures (or overrides by kind).
	local function answer_gets(overrides)
		overrides = overrides or {}
		local bodies = {
			light = overrides.light or F.light,
			device = overrides.device or F.device,
			zigbee = overrides.zigbee or F.zigbee_connectivity,
			room = overrides.room or F.room,
			zone = overrides.zone or F.zone,
			bridge_home = overrides.bridge_home or F.bridge_home,
		}
		for _, kind in ipairs({ "light", "device", "zigbee", "room", "zone", "bridge_home" }) do
			local t = c4.last_transfer()
			assert.truthy(t, "expected a GET for " .. kind)
			assert.equal("GET", t.method)
			t:respond(200, bodies[kind])
		end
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

	local function saves()
		local n = 0
		for _, args in ipairs(c4.calls_to("PersistSetValue")) do
			if args[1] == "hue_lights" then n = n + 1 end
		end
		return n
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

	-- Import All New Lights (three lights land, Kitchen Strip has no room), then
	-- Add Light puts Kitchen Strip into Living Room.
	local function import_all()
		L:import_new(done)
		answer_gets()
		L:add_light(F.rids.kitchen, LIVING_ROOM, done)
	end

	local function resync(overrides)
		L:resync(done)
		answer_gets(overrides)
	end

	-- Plain-text replacement: rids contain "-", a pattern quantifier.
	local function replace(text, from, to)
		local escaped = from:gsub("%W", "%%%0")
		return (text:gsub(escaped, (to:gsub("%%", "%%%%"))))
	end

	-- The room fixture with one device moved from Living Room to Garage.
	local function rooms_moved(device_rid)
		local doc = json.decode(F.room)
		for _, room in ipairs(doc.data) do
			local kept = {}
			for _, child in ipairs(room.children) do
				if child.rid ~= device_rid then kept[#kept + 1] = child end
			end
			if room.id == F.group_rids.garage then kept[#kept + 1] = { rid = device_rid, rtype = "device" } end
			room.children = kept
		end
		return json.encode(doc)
	end

	-- Garage White deleted and re-added in the Hue app: a new rid on the same device.
	local function replaced_bulb()
		return { light = replace(F.light, F.rids.garage, REPLACED), device = replace(F.device, F.rids.garage, REPLACED) }
	end

	-- The same, with another bulb's radio: no automatic re-link (D7), only the
	-- name suggests it.
	local GARAGE_MAC, OTHER_GARAGE_MAC = "00:17:88:01:0b:12:34:04-0b", "00:17:88:01:0b:12:34:ff-0b"
	local function new_bulb()
		local o = replaced_bulb()
		o.zigbee = replace(F.zigbee_connectivity, GARAGE_MAC, OTHER_GARAGE_MAC)
		return o
	end

	local function container(text)
		return C4:JsonDecode(text)[1]
	end

	-- The AddDevice callback's info table exactly as OS 3.4.2 passed it for a
	-- hue_light device (deviceId was 1036, the protocol id).
	local function os342_info()
		return {
			Name = "devices", Value = "", Attributes = {},
			ChildNodes = {
				{ Name = "protocol", Value = "1036", Attributes = {}, ChildNodes = {} },
				{ Name = "proxy", Value = "1037", Attributes = {}, ChildNodes = {} },
			},
		}
	end

	before_each(function()
		logged = {}
		log.sink = function(line) table.insert(logged, line) end
		log.set_debug(true)
		now = T0
		c4 = fake.install_c4()
		fake.add_room(GARAGE_ROOM, "Garage")
		for _, m in ipairs({ "bridge.http", "bridge.hue_model", "bridge.registry", "bridge.groups", "bridge.lights" }) do
			package.loaded[m] = nil
		end
		http = require("bridge.http")
		lights = require("bridge.lights")
		results = {}
		L = new_lights()
	end)

	after_each(function()
		log.set_debug(false)
	end)

	describe("ids_from", function()
		it("reads the protocol and proxy ids from the OS 3.4.2 parsed-XML node tree", function()
			assert.same({ protocol = 1036, proxy = 1037 }, lights.ids_from(os342_info()))
			assert.equal(1036, lights.ids_from(os342_info()).protocol)
		end)

		it("matches node names case-insensitively and accepts numeric Values", function()
			local info = { Name = "Devices", ChildNodes = {
				{ Name = "Protocol", Value = 42 },
				{ Name = "PROXY", Value = "43", ChildNodes = {} },
			} }
			assert.same({ protocol = 42, proxy = 43 }, lights.ids_from(info))
		end)

		it("falls back to a key naming the protocol for the old flat shape", function()
			assert.same({ protocol = 3002 }, lights.ids_from({ protocolId = 3002, proxyIds = { 3001 } }))
			assert.equal(3002, lights.ids_from({ protocolId = 3002, proxyIds = { 3001 } }).protocol)
			assert.same({ protocol = 5, proxy = 6 }, lights.ids_from({ ids = { protocol_id = "5", proxy_id = "6" } }))
		end)

		it("returns nothing for an empty table, nil or a non-table", function()
			assert.same({}, lights.ids_from({}))
			assert.same({}, lights.ids_from(nil))
			assert.same({}, lights.ids_from("1036"))
			assert.same({}, lights.ids_from({ Name = "protocol", Value = "0" }), "ids must be positive")
			assert.is_nil(lights.ids_from(nil).protocol)
		end)
	end)

	describe("import_new", function()
		it("runs the six GETs one at a time with the key, adding nothing before all are in", function()
			assert.is_true(L:import_new(done))
			local paths = { "light", "device", "zigbee_connectivity", "room", "zone", "bridge_home" }
			for i, path in ipairs(paths) do
				assert.equal(i, #c4.transfers)
				assert.equal("https://192.0.2.10/clip/v2/resource/" .. path, c4.transfers[i].url)
				assert.equal("k", c4.transfers[i].headers["hue-application-key"])
				assert.equal(0, #c4.added, "no AddDevice before all six GETs are in")
				c4.transfers[i]:respond(200, ({ F.light, F.device, F.zigbee_connectivity, F.room, F.zone, F.bridge_home })[i])
			end
			assert.equal(6, #c4.transfers)
			assert.equal(3, #c4.added)
		end)

		it("creates the lights with a mapped Hue room in name order, in the mapped room, and lists the skipped", function()
			L:import_new(done)
			answer_gets()
			assert.equal(3, #c4.added)
			assert.same({ "Garage White", "Hallway Ambiance", "Living Room Lamp" },
				{ c4.added[1].name, c4.added[2].name, c4.added[3].name })
			assert.same({ GARAGE_ROOM, LIVING_ROOM, LIVING_ROOM }, { c4.added[1].room, c4.added[2].room, c4.added[3].room })
			assert.same({ 2001, 2002, 2003 }, { c4.added[1].id, c4.added[2].id, c4.added[3].id })
			assert.equal("hue_light.c4z", c4.added[1].driver)
			assert.same({ ok = true, text = "Added 3 new lights: Garage White #4 to Garage (device 2001), "
				.. "Hallway Ambiance #3 to Living Room (device 2002), Living Room Lamp #1 to Living Room (device 2003); "
				.. "skipped 1 with no mapped room (Set Room Mapping or Add From Hue): Kitchen Strip #2 (no Hue room)" },
				last_result())
			assert.equal("4 lights on bridge, 3 imported, 1 new", L:summary())
			assert.is_true(saw_log("rooms: Mapped 2 Hue rooms and zones by name: Garage → Garage, Living Room → Living "
				.. "Room"))
		end)

		it("binds each new light to the bridge with the HUE_BRIDGE class", function()
			import_all()
			local binds = c4.calls_to("Bind")
			assert.equal(4, #binds)
			for i = 1, 4 do
				assert.same({ 15, 1, 2000 + i, 1, "HUE_BRIDGE" }, binds[i])
			end
		end)

		it("persists v2 entries: identity, MAC, Hue room, state and creation fields", function()
			import_all()
			local stored = c4.persist.hue_lights
			assert.truthy(stored)
			assert.same({
				device_id = ID.garage, name = "Garage White", device_name = "Garage White", model = "Hue white lamp",
				caps = { has_color = false, has_cct = false, min_dim = 5 },
				device_rid = F.device_rids.garage, mac_address = "00:17:88:01:0b:12:34:04-0b", service_id = 0,
				id_v1 = "/lights/4", hue_room_rid = F.group_rids.garage, hue_room = "Garage",
				state = "linked", created_room_id = GARAGE_ROOM, created_at = T0,
			}, stored[F.rids.garage])
			assert.same({
				device_id = ID.kitchen, name = "Kitchen Strip", device_name = "Kitchen Strip", model = "Hue lightstrip plus",
				caps = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.39 },
				device_rid = F.device_rids.kitchen, mac_address = "00:17:88:01:0b:12:34:02-0b", service_id = 0,
				id_v1 = "/lights/2", state = "linked", created_room_id = LIVING_ROOM, created_at = T0,
			}, stored[F.rids.kitchen], "no Hue room: no hue_room fields")
			assert.equal(4, L:count())
			assert.equal(ID.kitchen, L:device_for(F.rids.kitchen))
			assert.equal(F.rids.kitchen, L:rid_for(ID.kitchen))
			assert.is_nil(L:device_for("nope"))
			assert.same({ [F.group_rids.living_room] = { c4_room_id = LIVING_ROOM, c4_room_name = "Living Room",
				hue_name = "Living Room", type = "room" }, [F.group_rids.garage] = { c4_room_id = GARAGE_ROOM,
				c4_room_name = "Garage", hue_name = "Garage", type = "room" } }, c4.persist.hue_rooms)
			assert.equal("done", c4.persist.hue_rooms_automapped)
		end)

		it("sends HUE_CONFIGURE with hue_room and id_v1, then a full HUE_STATE, to each new light", function()
			import_all()
			assert.same({
				"HUE_CONFIGURE@2001", "HUE_STATE@2001",
				"HUE_CONFIGURE@2002", "HUE_STATE@2002",
				"HUE_CONFIGURE@2003", "HUE_STATE@2003",
				"HUE_CONFIGURE@2004", "HUE_STATE@2004",
			}, commands_sent())
			assert.same({ rid = F.rids.living, name = "Living Room Lamp", model = "Hue color lamp",
				has_color = "true", has_cct = "true", mirek_min = "153", mirek_max = "500", min_dim = "0.2",
				hue_room = "Living Room", id_v1 = "/lights/1" }, sent_to(ID.living, "HUE_CONFIGURE")[1].params)
			-- The fixture's lights carry mode "normal": streaming "false" (#514).
			assert.same({ rid = F.rids.living, reason = "resync", on = "true", brightness = "73.52",
				x = "0.4575", y = "0.4101", mirek = "366", color_mode = "ct", online = "true", streaming = "false" },
				sent_to(ID.living, "HUE_STATE")[1].params)
			-- Garage White has a connectivity issue: offline, and no colour fields.
			assert.same({ rid = F.rids.garage, reason = "resync", on = "false", brightness = "100", online = "false",
				streaming = "false" }, sent_to(ID.garage, "HUE_STATE")[1].params)
			-- Kitchen Strip is in no room: no hue_room param at all.
			assert.is_nil(sent_to(ID.kitchen, "HUE_CONFIGURE")[1].params.hue_room)
			assert.equal("/lights/2", sent_to(ID.kitchen, "HUE_CONFIGURE")[1].params.id_v1)
		end)

		it("names a device after its Hue device, or after the light on a multi-light device", function()
			-- The Garage device is called differently from its light; the Living
			-- Room device owns two lights (its own and Hallway Ambiance).
			local device = replace(F.device, '"metadata":{"name":"Garage White"', '"metadata":{"name":"Garage Device"')
			device = replace(device, '{"rid":"' .. F.rids.living .. '","rtype":"light"}',
				'{"rid":"' .. F.rids.living .. '","rtype":"light"},{"rid":"' .. F.rids.hallway .. '","rtype":"light"}')
			local light = replace(F.light, F.device_rids.hallway, F.device_rids.living)
			L:import_new(done)
			answer_gets({ light = light, device = device })
			assert.same({ "Garage Device", "Hallway Ambiance", "Living Room Lamp" },
				{ c4.added[1].name, c4.added[2].name, c4.added[3].name })
			assert.equal("Garage White", L.registry[F.rids.garage].name, "the registry keeps the light's name")
			assert.equal("Garage Device", L.registry[F.rids.garage].device_name)
			assert.equal("Living Room Lamp", L.registry[F.rids.hallway].device_name, "owned by the two-light device")
			assert.equal("Hue color lamp", L.registry[F.rids.hallway].model)
		end)

		it("logs the first AddDevice callback's info table once", function()
			import_all()
			local dumps = {}
			for _, line in ipairs(logged) do
				if line:find("AddDevice callback", 1, true) then dumps[#dumps + 1] = line end
			end
			assert.equal(1, #dumps)
			assert.truthy(dumps[1]:find("deviceId=2001 info={}", 1, true), dumps[1])
		end)

		it("is idempotent by rid: a second import after a restart adds nothing", function()
			import_all()
			local persisted = c4.persist.hue_lights
			c4.sent, c4.added, c4.calls = {}, {}, {}

			L = new_lights()
			L:load()
			assert.equal(4, L:count())
			L:import_new(done)
			answer_gets()
			assert.equal(0, #c4.added)
			assert.equal(0, #c4.calls_to("Bind"))
			assert.equal(0, #c4.calls_to("RenameDevice"))
			assert.same({ ok = true, text = "No new lights on the bridge (4 on bridge, 4 imported)" }, last_result())
			assert.same(persisted, c4.persist.hue_lights)
			-- Registered lights get CONFIGURE + STATE again (a fresh instance), in name order.
			assert.same({
				"HUE_CONFIGURE@2001", "HUE_STATE@2001",
				"HUE_CONFIGURE@2002", "HUE_STATE@2002",
				"HUE_CONFIGURE@2004", "HUE_STATE@2004",
				"HUE_CONFIGURE@2003", "HUE_STATE@2003",
			}, commands_sent())
		end)

		it("adds only the lights that are new since the last import", function()
			L:import_new(done)
			answer_gets({ light = lights_json({ "living", "garage" }) })
			assert.equal(2, #c4.added)
			assert.truthy(last_result().text:find("^Added 2 new lights: Garage White #4 to Garage %(device 2001%), "
				.. "Living Room Lamp #1 to Living Room %(device 2002%)$"))

			c4.added = {}
			L:import_new(done)
			answer_gets()
			assert.equal(1, #c4.added)
			assert.equal("Hallway Ambiance", c4.added[1].name)
			assert.equal(2003, c4.added[1].id)
			assert.equal("Added 1 new light: Hallway Ambiance #3 to Living Room (device 2003); skipped 1 with no mapped room "
				.. "(Set Room Mapping or Add From Hue): Kitchen Strip #2 (no Hue room)", last_result().text)
		end)

		it("skips lights whose Hue room is unmapped or mapped to a room that no longer exists", function()
			c4.persist.hue_rooms_automapped = "done"  -- no automatic mapping this time
			c4.persist.hue_rooms = { [F.group_rids.garage] = { c4_room_id = 99, c4_room_name = "Shed", type = "room",
				hue_name = "Garage" } }
			L:load()
			L:import_new(done)
			answer_gets()
			assert.equal(0, #c4.added)
			assert.same({ ok = true, text = "Added no lights; skipped 4 with no mapped room (Set Room Mapping or Add From Hue): "
				.. "Garage White #4 (Hue room Garage mapped to a Control4 room that no longer exists), "
				.. "Hallway Ambiance #3 (Hue room Living Room not mapped), Kitchen Strip #2 (no Hue room), "
				.. "Living Room Lamp #1 (Hue room Living Room not mapped)" }, last_result())
		end)

		it("stops and reports when a GET fails", function()
			L:import_new(done)
			c4.transfers[1]:respond(401, F.unauthorized)
			assert.equal(1, #c4.transfers)
			assert.equal(0, #c4.added)
			assert.same({ ok = false, text = "Import failed: GET /clip/v2/resource/light: HTTP 401" }, last_result())
			assert.is_false(L.importing)

			-- A transfer error on the second GET.
			L:import_new(done)
			c4.transfers[2]:respond(200, F.light)
			c4.transfers[3]:done(28, "Connection timed out")
			assert.equal(3, #c4.transfers)
			assert.truthy(last_result().text:find("^Import failed: GET /clip/v2/resource/device: transfer failed %(28%)"))
			assert.is_true(L:import_new(done), "a failed import releases the guard")
		end)

		it("refuses a second import, an add and a re-link while one is running", function()
			assert.is_true(L:import_new(done))
			assert.is_false(L:import_new(done))
			assert.same({ ok = false, text = "Busy: importing; try again in a moment" }, last_result())
			assert.is_false(L:add_light(F.rids.kitchen, LIVING_ROOM, done))
			assert.equal("Busy: importing; try again in a moment", last_result().text)
			assert.same({ false, "Busy: importing; try again in a moment" }, { L:relink(2001, F.rids.kitchen) })
			assert.equal(1, #c4.transfers)
			answer_gets()
			assert.equal(3, #c4.added)
			assert.is_true(L:import_new(done), "accepted again once finished")
		end)

		it("skips a light whose AddDevice fails and carries on", function()
			local calls = 0
			L = new_lights({
				add_device = function(driver, room, name, cb)
					calls = calls + 1
					if name == "Hallway Ambiance" then
						cb(0, {})
					else
						C4:AddDevice(driver, room, name, cb)
					end
				end,
			})
			L:import_new(done)
			answer_gets()
			assert.equal(3, calls)
			assert.equal(2, #c4.added)
			assert.equal(2, L:count())
			assert.is_nil(L:device_for(F.rids.hallway))
			assert.is_false(last_result().ok)
			assert.truthy(last_result().text:find("; AddDevice failed for 1: Hallway Ambiance #3; ", 1, true))
		end)

		it("binds the protocol id when the callback info exposes one", function()
			L = new_lights({
				add_device = function(_, _, _, cb)
					cb(3001, { proxyIds = { 3001 }, protocolId = 3002 })
				end,
			})
			L:import_new(done)
			answer_gets({ light = lights_json({ "living" }) })
			assert.same({ { 15, 1, 3002, 1, "HUE_BRIDGE" } }, c4.calls_to("Bind"))
			assert.is_true(saw_log("binding protocol id 3002 rather than deviceId 3001"))
			assert.equal(3002, L:device_for(F.rids.living))
			assert.is_nil(L:proxy_for(F.rids.living))
		end)

		it("binds the protocol id and keeps the proxy id from the OS 3.4.2 callback shape", function()
			L = new_lights({
				add_device = function(_, _, _, cb)
					cb(1036, os342_info())
				end,
			})
			L:import_new(done)
			answer_gets({ light = lights_json({ "living" }) })
			assert.same({ { 15, 1, 1036, 1, "HUE_BRIDGE" } }, c4.calls_to("Bind"))
			assert.is_false(saw_log("rather than deviceId"), "deviceId already is the protocol id")
			assert.equal(1036, L:device_for(F.rids.living))
			assert.equal(F.rids.living, L:rid_for(1036))
			assert.equal(1037, L:proxy_for(F.rids.living))
			assert.same({ "HUE_CONFIGURE@1036", "HUE_STATE@1036" }, commands_sent())

			-- Persisted, and back after a reload from the store.
			assert.equal(1037, c4.persist.hue_lights[F.rids.living].proxy_id)
			L = new_lights()
			L:load()
			assert.equal(1036, L:device_for(F.rids.living))
			assert.equal(1037, L:proxy_for(F.rids.living))
			assert.is_nil(L:proxy_for("nope"))
			assert.is_nil(L:proxy_for(nil))
		end)

		it("gives a copy of the registry entry", function()
			L = new_lights({
				add_device = function(_, _, _, cb)
					cb(1036, os342_info())
				end,
			})
			L:import_new(done)
			answer_gets({ light = lights_json({ "living" }) })
			local entry = L:entry(F.rids.living)
			assert.equal(1036, entry.device_id)
			assert.equal(1037, entry.proxy_id)
			assert.equal("Living Room Lamp", entry.name)
			assert.equal("linked", entry.state)
			assert.same({ has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.2 }, entry.caps)
			entry.device_id, entry.caps.min_dim = 1, 99
			assert.equal(1036, L:device_for(F.rids.living))
			assert.equal(0.2, L.registry[F.rids.living].caps.min_dim)
			assert.is_nil(L:entry("nope"))
			assert.is_nil(L:entry(nil))
		end)

		it("logs a Hue rename and refreshes the registry name, never the Composer name", function()
			import_all()
			L:import_new(done)
			answer_gets({ light = F.light:gsub("Garage White", "Garage Lamp") })
			assert.is_true(saw_log("Garage White was renamed to Garage Lamp in Hue"))
			assert.equal("Garage Lamp", c4.persist.hue_lights[F.rids.garage].name)
			assert.equal(0, #c4.calls_to("RenameDevice"))
			assert.equal("Garage White", c4:GetDeviceDisplayName(ID.garage))
		end)
	end)

	describe("import_new and likely replacements (#344, D7)", function()
		local HALL_NEW = "c48d1e6f-2a9b-4f3e-9c7d-8e5f1a2b3c99"
		local MAC = { garage = "00:17:88:01:0b:12:34:04-0b", hallway = "00:17:88:01:0b:12:34:03-0b",
			living = "00:17:88:01:0b:12:34:01-0b" }
		local OTHER_MAC = { garage = "00:17:88:01:0b:12:34:ff-0b", hallway = "00:17:88:01:0b:12:34:fe-0b",
			living = "00:17:88:01:0b:12:34:fd-0b" }
		local HINT_GARAGE = "Garage White #4 (looks like Garage White #4, device 2001; re-link?)"

		-- The GET bodies with lights swapped in the Hue app: each spec of `swaps`
		-- (by fixture key) gives the light a new rid, a new name when `name` is
		-- set, and a new radio when `radio` is set.
		local function swapped(swaps)
			local o = { light = F.light, device = F.device, zigbee = F.zigbee_connectivity }
			for key, spec in pairs(swaps) do
				o.light, o.device = replace(o.light, F.rids[key], spec.rid), replace(o.device, F.rids[key], spec.rid)
				if spec.name then
					o.light, o.device = replace(o.light, F.names[key], spec.name), replace(o.device, F.names[key], spec.name)
				end
				if spec.radio then
					o.zigbee = replace(o.zigbee, MAC[key], OTHER_MAC[key])
				end
			end
			return o
		end

		local function unbind(device_id)
			c4:Unbind(device_id, 1)
			assert.is_true(L:on_binding_changed(1, "HUE_BRIDGE", false, device_id))
		end

		it("re-links a gone light's return on the same radio instead of importing it (D7 M1), and says so in its "
			.. "own result, not in a Last Action of the re-link (§4 finding 10)", function()
			local said = {}
			L = new_lights({ last_action = function(text) said[#said + 1] = text end })
			import_all()
			c4.added = {}
			said = {}
			-- Garage White deleted and re-added in the Hue app: a new rid, the same radio.
			L:import_new(done)
			answer_gets(swapped({ garage = { rid = REPLACED } }))
			assert.equal(0, #c4.added)
			assert.is_nil(L.registry[F.rids.garage])
			assert.equal(ID.garage, L:device_for(REPLACED), "the device, its proxy and programming are kept")
			assert.equal("linked", L.registry[REPLACED].state)
			assert.same({ ok = true, text = "No new lights on the bridge (4 on bridge, 4 imported); re-linked 1 by radio: "
				.. "Garage White" }, last_result())
			assert.same({}, said, "the import's result is the one Last Action")
			assert.equal("4 lights on bridge, 4 imported, 0 new", L:summary())
			assert.is_true(saw_log("lights: re-linked 1 by radio during the import: Garage White"))
			assert.equal(0, #c4.calls_to("RenameDevice"))

			-- Outside an import (a resync) the re-link writes its own Last Action, as before.
			L:resync(done)
			answer_gets(swapped({ garage = { rid = NEW_BULB } }))
			assert.equal(ID.garage, L:device_for(NEW_BULB))
			assert.same({ "Re-linked Garage White to its bulb (same radio, new Hue id)" }, said)
		end)

		it("skips the match of an unbound device whose light left the bridge, and lists it (never automatic)", function()
			import_all()
			unbind(ID.garage)
			c4.added = {}
			L:import_new(done)
			answer_gets(swapped({ garage = { rid = REPLACED } }))
			assert.equal(0, #c4.added)
			assert.equal("unbound", L.registry[F.rids.garage].state, "an unbound entry is never marked gone")
			assert.same({ ok = true, text = "Added no lights; skipped 1 that may be a replacement "
				.. "(Link Device or Add From Hue): " .. HINT_GARAGE }, last_result())
			assert.same({ "Garage White [Garage] #4 (looks like Garage White #4, device 2001; re-link?)" },
				texts(L:picker_lights()))
			assert.same({ "Garage White (device 2001, unbound since " .. os.date("%m-%d", T0) .. ")" },
				texts(L:picker_relink_devices()))
			local s = L:suggestions()
			assert.equal(1, #s)
			assert.same({ ID.garage, REPLACED, "same radio", true }, { s[1].device_id, s[1].rid, s[1].why, s[1].apply })
		end)

		it("takes no hint from an unbound device whose light is still on the bridge", function()
			L:import_new(done)
			answer_gets()  -- Garage White, Hallway Ambiance and Living Room Lamp; Kitchen Strip has no Hue room
			unbind(ID.garage)
			-- Kitchen Strip renamed in Hue after the unbound device's light, which is still there.
			local renamed = replace(F.light, "Kitchen Strip", "Garage White")
			L:import_new(done)
			answer_gets({ light = renamed })
			assert.same({ ok = true, text = "Added no lights; skipped 1 with no mapped room (Set Room Mapping or Add From Hue): "
				.. "Garage White #2 (no Hue room)" }, last_result())
			assert.same({ "Garage White #2" }, texts(L:picker_lights()))

			-- Once the unbound device's light has left the bridge, the name is a match.
			L:import_new(done)
			answer_gets({ light = replace(lights_json({ "living", "kitchen", "hallway" }), "Kitchen Strip", "Garage White") })
			assert.equal("unbound", L.registry[F.rids.garage].state)
			assert.same({ ok = true, text = "Added no lights; skipped 1 that may be a replacement "
				.. "(Link Device or Add From Hue): Garage White #2 (looks like Garage White #4, device 2001; "
				.. "re-link?)" }, last_result())
			assert.equal(3, #c4.added, "the first import's three only")
		end)

		it("imports a light that matches nothing as before, a gone entry notwithstanding", function()
			import_all()
			c4.added = {}
			-- Garage White's bulb swapped for another one with another name.
			L:import_new(done)
			answer_gets(swapped({ garage = { rid = REPLACED, name = "Garage Spot", radio = true } }))
			assert.equal("gone", L.registry[F.rids.garage].state)
			assert.equal(1, #c4.added)
			assert.same({ "Garage Spot", GARAGE_ROOM, 2005 }, { c4.added[1].name, c4.added[1].room, c4.added[1].id })
			assert.same({ ok = true, text = "Added 1 new light: Garage Spot #4 to Garage (device 2005)" }, last_result())
			assert.equal(2005, L:device_for(REPLACED))
		end)

		it("counts and lists a mix: a radio match re-linked, a name match skipped, the rest as before", function()
			L:import_new(done)
			answer_gets()  -- devices 2001 to 2003; Kitchen Strip has no Hue room
			unbind(ID.hallway)
			c4.added = {}
			-- Garage White re-added on its radio; Hallway Ambiance's bulb replaced
			-- under its name; Living Room Lamp's replaced by a bulb of another name.
			L:import_new(done)
			answer_gets(swapped({ garage = { rid = REPLACED }, hallway = { rid = HALL_NEW, radio = true },
				living = { rid = NEW_BULB, name = "Reading Lamp", radio = true } }))
			assert.equal(1, #c4.added)
			assert.same({ "Reading Lamp", LIVING_ROOM, 2004 }, { c4.added[1].name, c4.added[1].room, c4.added[1].id })
			assert.same({ "linked", "unbound", "gone" }, { L.registry[REPLACED].state,
				L.registry[F.rids.hallway].state, L.registry[F.rids.living].state })
			assert.equal(ID.garage, L:device_for(REPLACED))
			assert.same({ ok = true, text = "Added 1 new light: Reading Lamp #1 to Living Room (device 2004); "
				.. "re-linked 1 by radio: Garage White; "
				.. "skipped 1 that may be a replacement (Link Device or Add From Hue): "
				.. "Hallway Ambiance #3 (looks like Hallway Ambiance #3, device 2002; re-link?); "
				.. "skipped 1 with no mapped room (Set Room Mapping or Add From Hue): Kitchen Strip #2 (no Hue room)" },
				last_result())
		end)

		it("still lists a light deleted in Composer as deleted, even one that looks like a replacement", function()
			import_all()
			L:import_new(done)
			answer_gets(swapped({ garage = { rid = REPLACED, radio = true } }))
			-- Added by hand all the same (device 2005), then deleted in Composer.
			L:add_light(REPLACED, nil, done)
			assert.same({ ok = true, text = "Added Garage White #4 to Garage (device 2005)" }, last_result())
			now = T0 + 100
			assert.truthy(L:goodbye({ rid = REPLACED, device_id = "2005" }))
			c4.added = {}
			L:import_new(done)
			answer_gets(swapped({ garage = { rid = REPLACED, radio = true } }))
			assert.equal(0, #c4.added)
			assert.same({ ok = true, text = "Added no lights; skipped 1 deleted in Composer (Add From Hue re-creates one): "
				.. "Garage White #4 (deleted " .. os.date("%Y-%m-%d", T0 + 100) .. ")" }, last_result())
		end)
	end)

	describe("re-link by radio (D7, docs/simplify-actions-design.md §3.2)", function()
		local actions

		before_each(function()
			actions = {}
			-- The first read's mapping of the rooms by name (auto_map_rooms) is the
			-- rooms' Last Action, specified under "room mappings".
			L = new_lights({ last_action = function(text)
				if not text:find("^Mapped ") then table.insert(actions, text) end
			end })
		end)

		-- The light fixture without `gone` (keys) and with `new` (key → new rid) re-added on its device.
		local function bodies(gone, new)
			local keep = {}
			for _, key in ipairs({ "living", "kitchen", "hallway", "garage" }) do
				if not gone[key] then keep[#keep + 1] = key end
			end
			local o = { light = lights_json(keep), device = F.device }
			for key, rid in pairs(new or {}) do
				o.light, o.device = replace(o.light, F.rids[key], rid), replace(o.device, F.rids[key], rid)
			end
			return o
		end

		it("M1: one gone light on the new rid's radio is re-linked at the resync, told, and said in Last Action", function()
			import_all()
			c4.sent = {}
			resync(replaced_bulb())
			assert.is_nil(L.registry[F.rids.garage])
			local entry = L.registry[REPLACED]
			assert.equal(ID.garage, entry.device_id)
			assert.equal("linked", entry.state)
			assert.equal(T0, entry.created_at, "the same record")
			local configures = sent_to(ID.garage, "HUE_CONFIGURE")
			assert.equal(REPLACED, configures[#configures].params.rid, "told its new rid after the gone one")
			assert.same({ "Re-linked Garage White to its bulb (same radio, new Hue id)" }, actions)
			assert.equal("None", L:attention())
			assert.same({}, L:suggested())
			assert.equal(4, #c4.calls_to("Bind"), "nothing created, bound or renamed")
			assert.equal(0, #c4.calls_to("RenameDevice"))
		end)

		it("re-links at a stream add once the gone light's radio comes back under a new rid", function()
			import_all()
			L:on_container(container('[{"type":"delete","data":[{"id":"' .. F.rids.garage .. '","type":"light"}]}]'))
			assert.equal("gone", L.registry[F.rids.garage].state)
			c4.sent = {}
			L:on_container(container(F.events.light_readded(REPLACED)))
			assert.equal(ID.garage, L:device_for(REPLACED))
			assert.equal("linked", L.registry[REPLACED].state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.same({ "Re-linked Garage White to its bulb (same radio, new Hue id)" }, actions)
		end)

		it("M6: a bridge reset re-links every device by its radio, in one Last Action line", function()
			import_all()
			local new = { living = "a0000000-0000-4000-8000-0000000000a1", kitchen = "a0000000-0000-4000-8000-0000000000a2",
				hallway = "a0000000-0000-4000-8000-0000000000a3", garage = "a0000000-0000-4000-8000-0000000000a4" }
			resync(bodies({}, new))
			for key, rid in pairs(new) do
				assert.equal(ID[key], L:device_for(rid), key)
			end
			assert.equal(4, L:count())
			assert.same({ "Re-linked 4 devices by radio: Living Room Lamp, Kitchen Strip, Hallway Ambiance +1 more" }, actions)
		end)

		it("M2: two gone devices on one radio are only suggested, neither applied by the bulk row", function()
			import_all()
			L.registry[F.rids.living].mac_address = L.registry[F.rids.garage].mac_address  -- two histories, one radio
			resync(bodies({ living = true }, { garage = REPLACED }))
			assert.equal("gone", L.registry[F.rids.garage].state)
			assert.equal("gone", L.registry[F.rids.living].state)
			assert.is_nil(L.registry[REPLACED])
			assert.same({}, actions)
			local s = L:suggestions()
			assert.equal(2, #s)
			assert.same({ false, false }, { s[1].apply, s[2].apply })
			assert.same({ REPLACED, REPLACED }, { s[1].rid, s[2].rid })
			assert.same({}, L:suggested(), "the bulk row (dev:suggested) gets neither")
		end)

		it("M3: on a multi-light device each light goes back to the entry at its position, else it is suggested",
			function()
			import_all()
			resync()
			-- Garage White's device carried two lights (front 0, back 1); both left, two came back.
			local mac = L.registry[F.rids.garage].mac_address
			L.registry[F.rids.garage].service_id = 0
			L.registry[F.rids.hallway].mac_address, L.registry[F.rids.hallway].service_id = mac, 1
			L.reg:set_state(F.rids.garage, "gone")
			L.reg:set_state(F.rids.hallway, "gone")
			local front, back = "b0000000-0000-4000-8000-0000000000b0", "b0000000-0000-4000-8000-0000000000b1"
			local garage_model = L.models[F.rids.garage]
			L.models[F.rids.garage], L.models[F.rids.hallway] = nil, nil
			local device = L.devices[garage_model.device_rid]
			device.light_rids = { front, back }
			for i, rid in ipairs({ front, back }) do
				local m = {}
				for k, v in pairs(garage_model) do m[k] = v end
				m.rid, m.service_id = rid, i - 1
				L.models[rid] = m
			end
			assert.equal(2, L:auto_relink("resync"))
			assert.equal(ID.garage, L:device_for(front))
			assert.equal(ID.hallway, L:device_for(back))

			-- Positions unknown: suggested only.
			L.reg:relink(front, F.rids.garage)
			L.reg:relink(back, F.rids.hallway)
			L.reg:set_state(F.rids.garage, "gone")
			L.reg:set_state(F.rids.hallway, "gone")
			L.registry[F.rids.garage].service_id, L.registry[F.rids.hallway].service_id = nil, nil
			assert.equal(0, L:auto_relink("resync"))
			local s = L:suggestions()
			assert.equal(4, #s)
			for _, item in ipairs(s) do
				assert.is_false(item.apply)
			end
		end)

		it("M5: a new rid already linked to another device is only suggested, with its holder", function()
			import_all()
			-- The bulb re-added while its old light was still listed; imported by hand meanwhile.
			L:on_container(container(F.events.light_readded(REPLACED)))
			L:add_light(REPLACED, GARAGE_ROOM, done)
			assert.equal(2005, L:device_for(REPLACED))
			resync(replaced_bulb())
			assert.equal("gone", L.registry[F.rids.garage].state, "not re-linked: the new rid is taken")
			local s = L:suggestions()
			assert.equal(1, #s)
			assert.same({ ID.garage, REPLACED, 2005, false }, { s[1].device_id, s[1].rid, s[1].holder, s[1].apply })
			assert.truthy(s[1].text:find("(already linked to device 2005)", 1, true))
			assert.same({}, L:suggested(), "the bulk row (dev:suggested) never takes a held rid")
		end)

		it("M4: a forgotten device is never a candidate", function()
			import_all()
			assert.is_true((L:forget(ID.garage)))
			resync(replaced_bulb())
			assert.is_nil(L:device_for(REPLACED))
			assert.same({}, actions)
			assert.equal("4 lights on bridge, 3 imported, 1 new", L:summary())
		end)

		it("M8: a truly new bulb with the same name in the same Hue room is only suggested", function()
			import_all()
			resync(new_bulb())
			assert.equal("gone", L.registry[F.rids.garage].state)
			assert.same({}, actions)
			local s = L:suggestions()
			assert.equal(1, #s)
			assert.same({ ID.garage, REPLACED, "same name in the same Hue room", true },
				{ s[1].device_id, s[1].rid, s[1].why, s[1].apply })
			-- The Hue thing only: Link Device's row names the device and adds the reason (§4 finding 5).
			assert.equal("Garage White [Garage] #4", s[1].text)
			assert.same({ { device_id = ID.garage, rid = REPLACED, text = s[1].text, why = s[1].why } }, L:suggested(),
				"what bridge/actions.lua applies through relink(device_id, rid)")
		end)

		it("M8 after a bridge reset: the same room is the same rid or, failing that, the same room name (§4 finding 9)",
			function()
			import_all()
			-- Every rid new: the bulb (another radio, the same name) and the Garage room.
			local NEW_GARAGE = "7d6c5b4a-0000-4000-8000-00000000r009"
			local o = new_bulb()
			o.room = replace(F.room, F.group_rids.garage, NEW_GARAGE)
			resync(o)
			assert.equal("gone", L.registry[F.rids.garage].state)
			local s = L:suggestions()
			assert.equal(1, #s)
			assert.same({ ID.garage, REPLACED, "same name in the same Hue room", true },
				{ s[1].device_id, s[1].rid, s[1].why, s[1].apply })
			assert.same({ "Garage White [Garage] #4 (looks like Garage White #4, device 2001; re-link?)" },
				texts(L:picker_lights()), "the hint, which Import All New skips, follows the same rule")

			-- A room of another name under a new rid is another room.
			o.room = replace(replace(F.room, F.group_rids.garage, NEW_GARAGE), '"Garage"', '"Workshop"')
			resync(o)
			assert.same({}, L:suggestions())
			assert.same({ "Garage White [Workshop] #4" }, texts(L:picker_lights()))
		end)
	end)

	describe("the names sync's hooks (bridge/names.lua)", function()
		local calls

		local function recorder()
			calls = {}
			return setmetatable({}, { __index = function(_, method)
				return function(_, ...)
					calls[#calls + 1] = { method, ... }
					if method == "relinked" then
						return "; Hue gets the Composer name Garage White"
					end
				end
			end })
		end

		local function called(method)
			local out = {}
			for _, c in ipairs(calls) do
				if c[1] == method then out[#out + 1] = c end
			end
			return out
		end

		it("hears of each created light, the pass after every resync, a Hue rename from the stream, re-link and forget",
			function()
			L:set_names(recorder())
			import_all()
			assert.equal(4, #called("added"))
			assert.same({ "added", "light", F.rids.garage, "Garage White" }, called("added")[1])
			calls = {}
			resync()
			assert.same({ { "pass", "light" } }, called("pass"))

			calls = {}
			L:on_container(container(F.events.device_rename))
			assert.same({ { "on_hue_name", "light", F.rids.garage } }, called("on_hue_name"))
			assert.equal("Garage Spot", L:hue_name(F.rids.garage, L.registry[F.rids.garage]),
				"a single-light lamp's Hue name is its device's")

			resync(new_bulb())
			calls = {}
			local ok, text = L:relink(ID.garage, REPLACED)
			assert.is_true(ok)
			assert.equal("Re-linked device 2001 (was Garage White #4) to Garage White [Garage] #4; Hue gets the Composer "
				.. "name Garage White", text)
			assert.same({ { "relinked", "light", F.rids.garage, REPLACED } }, called("relinked"))
			L:forget(ID.garage)
			assert.same({ { "forgotten", "light", REPLACED } }, called("forgotten"))
		end)

		it("a names sync that fails never breaks a resync, an event or a re-link", function()
			L:set_names(setmetatable({}, { __index = function()
				return function() error("names broke") end
			end }))
			import_all()
			L:resync(done)
			answer_gets(new_bulb())
			assert.same({ ok = true }, { ok = last_result().ok })
			L:on_container(container(F.events.device_rename))
			assert.is_true((L:relink(ID.garage, REPLACED)))
			assert.is_true(saw_log("lights: names.pass failed"))
		end)

		it("routes Adopt Hue Names and Accept Names As They Are through the names sync", function()
			L:set_names(recorder())
			import_all()
			L:adopt_hue_names()
			assert.equal(1, #called("adopt_all"))
			assert.equal("Names now sync both ways by themselves; Resolve Names lists the ones that cannot",
				(function()
					L:set_names(require("bridge.names"))
					return L:accept_names()
				end)())
		end)

		it("writes a single-light lamp's name on its device and its light, a multi-light one on its light", function()
			import_all()
			resync()
			local entry = L.registry[F.rids.garage]
			assert.same({
				{ method = "PUT", path = "/clip/v2/resource/device/" .. F.device_rids.garage,
					body = { metadata = { name = "Desk" } } },
				{ method = "PUT", path = "/clip/v2/resource/light/" .. F.rids.garage, body = { metadata = { name = "Desk" } } },
			}, L:name_requests(F.rids.garage, "Desk"))
			assert.equal("device:" .. F.device_rids.garage, L:name_source(F.rids.garage, entry))
			L.devices[F.device_rids.garage].light_rids = { F.rids.garage, NEW_BULB }
			assert.same({ { method = "PUT", path = "/clip/v2/resource/light/" .. F.rids.garage,
				body = { metadata = { name = "Desk" } } } }, L:name_requests(F.rids.garage, "Desk"))
			assert.equal("Garage White", L:hue_name(F.rids.garage, entry), "the light's own name")
		end)
	end)

	describe("add_light", function()
		it("adds one light into the chosen room and reports it", function()
			L:import_new(done)
			answer_gets()
			c4.sent = {}
			assert.is_true(L:add_light(F.rids.kitchen, LIVING_ROOM, done))
			assert.same({ ok = true, text = "Added Kitchen Strip #2 to Living Room (device 2004)" }, last_result())
			assert.equal(LIVING_ROOM, c4.added[4].room)
			assert.same({ "HUE_CONFIGURE@2004", "HUE_STATE@2004" }, commands_sent())
			assert.equal(LIVING_ROOM, L.registry[F.rids.kitchen].created_room_id)
			assert.equal("4 lights on bridge, 4 imported, 0 new", L:summary())
		end)

		it("defaults to the mapped room of the light's Hue room", function()
			resync()
			L:add_light(F.rids.garage, nil, done)
			assert.same({ ok = true, text = "Added Garage White #4 to Garage (device 2001)" }, last_result())
			assert.equal(GARAGE_ROOM, c4.added[1].room)
		end)

		it("refuses when the light has no mapped room and none was chosen [Q 9]", function()
			resync()
			L:add_light(F.rids.kitchen, nil, done)
			assert.same({ ok = false,
				text = "Not added: Kitchen Strip #2: no Hue room; pick a room, or Set Room Mapping first" }, last_result())
			L:set_room_mapping(F.group_rids.garage, nil)
			L:add_light(F.rids.garage, nil, done)
			assert.equal("Not added: Garage White #4: Hue room Garage not mapped; pick a room, or Set Room Mapping first",
				last_result().text)
			L:set_room_mapping(F.group_rids.garage, GARAGE_ROOM)
			fake.delete_room(GARAGE_ROOM)
			L:add_light(F.rids.garage, nil, done)
			assert.equal("Not added: Garage White #4: Hue room Garage mapped to a Control4 room that no longer exists; "
				.. "pick a room, or Set Room Mapping first", last_result().text)
			assert.equal(0, #c4.added)
		end)

		it("refuses an empty or unknown light, an imported light and a room that no longer exists", function()
			import_all()
			c4.added = {}
			L:add_light("", LIVING_ROOM, done)
			assert.equal("Not added: pick a light first", last_result().text)
			L:add_light(nil, LIVING_ROOM, done)
			assert.equal("Not added: pick a light first", last_result().text)
			L:add_light("nope", LIVING_ROOM, done)
			assert.equal("Not added: light nope is not on the bridge (Diagnostics ▸ Read everything from the bridge now, then "
				.. "try again)",
				last_result().text)
			L:add_light(F.rids.garage, LIVING_ROOM, done)
			assert.equal("Not added: Garage White #4 is already imported (device 2001)", last_result().text)
			L:forget(ID.garage)
			L:add_light(F.rids.garage, 99, done)
			assert.equal("Not added: Control4 room 99 no longer exists", last_result().text)
			assert.equal(0, #c4.added)
		end)

		it("is refused while a resync runs", function()
			import_all()
			L:resync(done)
			assert.is_false(L:add_light(F.rids.garage, LIVING_ROOM, done))
			assert.equal("Busy: resyncing; try again in a moment", last_result().text)
			answer_gets()
		end)
	end)

	describe("resync", function()
		it("sends CONFIGURE then full STATE the first time, STATE only after that", function()
			import_all()
			L = new_lights()
			L:load()
			c4.sent = {}
			resync()
			assert.same({ ok = true, text = nil }, last_result())
			assert.same({
				"HUE_CONFIGURE@2001", "HUE_STATE@2001",
				"HUE_CONFIGURE@2002", "HUE_STATE@2002",
				"HUE_CONFIGURE@2004", "HUE_STATE@2004",
				"HUE_CONFIGURE@2003", "HUE_STATE@2003",
			}, commands_sent(), "name order: Kitchen Strip before Living Room Lamp")
			assert.equal("resync", c4.sent[2].params.reason)

			c4.sent = {}
			resync()
			assert.same({ "HUE_STATE@2001", "HUE_STATE@2002", "HUE_STATE@2004", "HUE_STATE@2003" }, commands_sent())

			-- The lights an import just created were configured by it.
			c4.sent = {}
			L:import_new(done)
			answer_gets()
			assert.same({ "HUE_STATE@2001", "HUE_STATE@2002", "HUE_STATE@2004", "HUE_STATE@2003" }, commands_sent())
		end)

		it("reports the number of lights told", function()
			import_all()
			local got = {}
			L:resync(function(...) got = { ... } end)
			answer_gets()
			assert.same({ true, nil, 4 }, got)
		end)

		it("works from the persisted registry after a restart and refreshes the caps", function()
			import_all()
			c4.persist.hue_lights[F.rids.hallway].caps.mirek_max = 400 -- stale, as if the bulb's firmware changed
			L = new_lights()
			L:load()
			c4.sent = {}
			resync()
			assert.equal(8, #c4.sent)
			assert.equal("454", sent_to(ID.hallway, "HUE_CONFIGURE")[1].params.mirek_max)
			assert.equal(454, c4.persist.hue_lights[F.rids.hallway].caps.mirek_max)
		end)

		it("sends CONFIGURE again only to a light whose configuration changed (a Hue room move)", function()
			import_all()
			c4.sent = {}
			-- Hallway Ambiance's device now lives in the Garage.
			resync({ room = rooms_moved(F.device_rids.hallway) })
			assert.same({ "HUE_STATE@2001", "HUE_CONFIGURE@2002", "HUE_STATE@2002", "HUE_STATE@2004", "HUE_STATE@2003" },
				commands_sent())
			assert.equal("Garage", sent_to(ID.hallway, "HUE_CONFIGURE")[1].params.hue_room)
			assert.equal(F.group_rids.garage, c4.persist.hue_lights[F.rids.hallway].hue_room_rid)
			assert.equal("Garage", c4.persist.hue_lights[F.rids.hallway].hue_room)
			assert.is_true(saw_log("Hallway Ambiance #3 is in Hue room Garage"))
		end)

		it("reports a failed GET without touching the lights", function()
			import_all()
			c4.sent = {}
			L:resync(done)
			c4.last_transfer():respond(503, "")
			assert.same({ ok = false, text = "GET /clip/v2/resource/light: HTTP 503" }, last_result())
			assert.equal(0, #c4.sent)
		end)

		it("runs once more when asked again while running, and waits for an import", function()
			import_all()
			local got = {}
			L:resync(function(ok) table.insert(got, ok) end)
			L:resync(function(ok) table.insert(got, ok) end)
			assert.equal(7, #c4.transfers, "the second resync waits")
			answer_gets()
			assert.same({ true }, got)
			assert.equal(13, #c4.transfers, "then runs")
			answer_gets()
			assert.same({ true, true }, got)

			L:import_new(done)
			L:resync(function(ok) table.insert(got, ok) end)
			assert.equal(19, #c4.transfers, "a resync waits for the import")
			answer_gets()
			assert.equal(25, #c4.transfers, "and runs after it")
			answer_gets()
			assert.same({ true, true, true }, got)
		end)

		it("marks a registered light gone when a full GET lacks it, tells the device, and links it again when back",
			function()
			import_all()
			c4.sent = {}
			now = T0 + 60
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			local garage = L.registry[F.rids.garage]
			assert.equal("gone", garage.state)
			assert.equal(T0 + 60, garage.gone_since)
			assert.equal("gone", c4.persist.hue_lights[F.rids.garage].state)
			assert.equal(ID.garage, L:device_for(F.rids.garage), "the device is kept")
			assert.is_true(saw_log("Garage White #4 (device 2001) is no longer on the bridge; marked gone"))
			local configure = sent_to(ID.garage, "HUE_CONFIGURE")
			assert.equal(1, #configure)
			assert.equal("gone", configure[1].params.state)
			assert.equal(tostring(T0 + 60), configure[1].params.gone_since)
			assert.equal("Garage", configure[1].params.hue_room)
			assert.same({ { rid = F.rids.garage, online = "false", reason = "resync" } },
				{ sent_to(ID.garage, "HUE_STATE")[1].params })
			assert.equal(1, #sent_to(ID.garage, "HUE_STATE"), "no full state for a light that is not there")
			assert.equal("3 lights on bridge, 4 imported, 0 new, 1 missing", L:summary())
			assert.equal("1 light missing from the bridge: Garage White #4 (device 2001, since " .. os.date("%Y-%m-%d", T0 + 60)
				.. ") (Link or Forget Device)", L:attention())
			assert.same({ "Garage White (device 2001, gone since " .. os.date("%m-%d", T0 + 60) .. ")" },
				texts(L:picker_relink_devices()))
			assert.same({ "2001" }, values(L:picker_relink_devices()))

			-- The same GET again: nothing new is said.
			c4.sent = {}
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			assert.equal(0, #sent_to(ID.garage))

			-- Back on the bridge: linked, configured without the gone state, full state.
			c4.sent = {}
			resync()
			assert.equal("linked", L.registry[F.rids.garage].state)
			assert.is_nil(L.registry[F.rids.garage].gone_since)
			assert.is_true(saw_log("Garage White #4 (device 2001) is back on the bridge"))
			assert.is_nil(sent_to(ID.garage, "HUE_CONFIGURE")[1].params.state)
			assert.equal("false", sent_to(ID.garage, "HUE_STATE")[1].params.on)
			assert.equal("None", L:attention())
		end)

		it("lists a new light with a re-link hint when a gone entry shares its name (another radio)", function()
			import_all()
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			-- Garage White's bulb swapped for another one under its name: new rid, new radio.
			logged = {}
			resync(new_bulb())
			assert.equal("4 lights on bridge, 4 imported, 1 new, 1 missing", L:summary())
			assert.is_true(saw_log("new light Garage White [Garage] #4 on the bridge; use Import All New or Add From Hue; "
				.. "it looks like Garage White #4 (device 2001): re-link?"))
			assert.same({ "Garage White [Garage] #4 (looks like Garage White #4, device 2001; re-link?)" },
				texts(L:picker_lights()))
			assert.same({ REPLACED }, values(L:picker_lights()))
			-- Import All New skips a hinted light: its item ends in Link Device (§4 finding 8).
			assert.truthy(L:attention():find("^1 new light on the bridge may be a replacement: Garage White %[Garage%] #4 "
				.. "%(looks like Garage White #4, device 2001; re%-link%?%) %(Link Device%); 1 light missing"), L:attention())

			-- Logged once, however many resyncs see it.
			logged = {}
			resync(new_bulb())
			assert.is_false(saw_log("new light"))

			-- In another Hue room the name is no match (§3.2 M8: same name, same room).
			L.registry[F.rids.garage].hue_room_rid = F.group_rids.living_room
			L.registry[F.rids.garage].hue_room = "Living Room"
			assert.same({ "Garage White [Garage] #4" }, texts(L:picker_lights()))
			-- Another rid with the room's name is the same room (a bridge reset, §4 finding 9).
			L.registry[F.rids.garage].hue_room = " garage "
			assert.same({ "Garage White [Garage] #4 (looks like Garage White #4, device 2001; re-link?)" },
				texts(L:picker_lights()))
			L.registry[F.rids.garage].hue_room_rid, L.registry[F.rids.garage].hue_room = F.group_rids.garage, "Garage"
			L.registry[F.rids.garage].name = "Other"
			assert.same({ "Garage White [Garage] #4" }, texts(L:picker_lights()))
		end)

		it("lists the new lights apart from the hinted ones, each item ending in what resolves it (§4 finding 8)",
			function()
			import_all()
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			-- Garage White's bulb swapped under its name (a hint), and a bulb nobody had.
			local o = new_bulb()
			o.light = o.light:gsub("%]%}$", "," .. json.encode(json.decode(F.events.add)[1].data[1]) .. "]}")
			resync(o)
			assert.equal("1 new light on the bridge: New Bulb #5 (Import All New or Add From Hue); 1 new light on the "
				.. "bridge may be a replacement: Garage White [Garage] #4 (looks like Garage White #4, device 2001; "
				.. "re-link?) (Link Device); 1 light missing from the bridge: Garage White #4 (device 2001, since "
				.. os.date("%Y-%m-%d", T0) .. ") (Link or Forget Device)", L:attention())
		end)

		it("maps the Hue rooms by name when they first appear, never again over a removal, and waits for the rooms",
			function()
			assert.is_nil(c4.persist.hue_rooms)
			local said = {}
			L = new_lights({ last_action = function(text) said[#said + 1] = text end })
			resync()
			assert.equal("Garage → Garage (by name); Living Room → Living Room (by name); Attic (zone) → (unmapped); "
				.. "Downstairs (zone) → (unmapped)", L:room_mappings_text())
			assert.same({ "Mapped 2 Hue rooms and zones by name: Garage → Garage, Living Room → Living Room" }, said)
			assert.same({ [F.group_rids.garage] = "name", [F.group_rids.living_room] = "name" },
				c4.persist.hue_rooms_auto.how)
			assert.same({ [F.group_rids.garage] = true, [F.group_rids.living_room] = true, [F.group_rids.attic] = true,
				[F.group_rids.downstairs] = true }, c4.persist.hue_rooms_auto.seen)
			-- Kept set, so an earlier build after a rollback does not map again.
			assert.equal("done", c4.persist.hue_rooms_automapped)

			-- Removed by the owner: the next resync and a restart leave it alone.
			L:set_room_mapping(F.group_rids.garage, nil)
			said = {}
			resync()
			L = new_lights({ last_action = function(text) said[#said + 1] = text end })
			L:load()
			resync()
			assert.same({}, said)
			-- #469 S4: "(no mapping)" says what it means for the scenes.
			assert.equal("Garage → (no mapping, by hand; its scenes cannot be added); Living Room → Living Room (by name); "
				.. "Attic (zone) → (unmapped); Downstairs (zone) → (unmapped)", L:room_mappings_text())

			-- A project whose room list is unknown postpones the run instead of using it up.
			c4 = fake.install_c4()
			L = new_lights({ project = { rooms = function() return {} end } })
			resync()
			assert.is_nil(c4.persist.hue_rooms_automapped)
			assert.is_nil(c4.persist.hue_rooms_auto)
		end)

		it("reconciles in the contract's order: project, lights, rooms, then the state fan-out", function()
			import_all()
			-- Hallway Ambiance was deleted in Composer while the bridge was down,
			-- Garage White left the bridge, and Living Room Lamp's device moved to the Garage.
			fake.delete_device(ID.hallway)
			logged, c4.sent = {}, {}
			resync({ light = lights_json({ "living", "kitchen" }), room = rooms_moved(F.device_rids.living) })
			local step1 = log_index("Hallway Ambiance was deleted in Composer while the bridge was not watching")
			local step2 = log_index("Garage White #4 (device 2001) is no longer on the bridge")
			local step3 = log_index("Living Room Lamp #1 is in Hue room Garage")
			assert.truthy(step1 and step2 and step3, table.concat(logged, "\n"))
			assert.is_true(step1 < step2 and step2 < step3)
			assert.is_nil(L.registry[F.rids.hallway])
			assert.truthy(c4.persist.hue_tombstones[F.rids.hallway])
			assert.equal("gone", L.registry[F.rids.garage].state)
			-- The gone light hears first (step 2), the fan-out last (step 5).
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001", "HUE_STATE@2004", "HUE_CONFIGURE@2003", "HUE_STATE@2003" },
				commands_sent())
			assert.equal("Garage", sent_to(ID.living, "HUE_CONFIGURE")[1].params.hue_room)
			assert.equal("2 lights on bridge, 3 imported, 0 new, 1 missing, 1 deleted", L:summary())
		end)
	end)

	describe("events", function()
		before_each(function()
			import_all()
			c4.sent = {}
		end)

		it("fans out only the changed fields of a light event with reason event", function()
			assert.equal(1, L:on_container(container(F.events.brightness)))
			assert.equal(1, #c4.sent)
			assert.equal(ID.living, c4.sent[1].id)
			assert.equal("HUE_STATE", c4.sent[1].command)
			assert.same({ rid = F.rids.living, brightness = "50", reason = "event" }, c4.sent[1].params)
		end)

		it("sends the colour fields with the derived mode", function()
			assert.equal(1, L:on_container(container(F.events.color)))
			assert.same({ rid = F.rids.living, x = "0.1532", y = "0.0475", color_mode = "xy", reason = "event" },
				c4.sent[1].params)
			assert.equal("xy", L.models[F.rids.living].color_mode)
		end)

		it("ignores items that are not registered lights, and junk", function()
			assert.equal(1, L:on_container(container(F.events.off)), "grouped_light item is skipped")
			assert.equal(ID.garage, c4.sent[1].id)
			assert.same({ rid = F.rids.garage, on = "false", reason = "event" }, c4.sent[1].params)
			assert.equal(0, L:on_container({ type = "update",
				data = { { id = "unknown", type = "light", on = { on = true } } } }))
			assert.equal(0, L:on_container({}))
			assert.equal(0, L:on_container(nil))
			assert.equal(1, #c4.sent)
		end)

		-- The zone lights derive a group's colour from the member lights' models,
		-- imported or not (docs/zone-light-design.md Decision 8).
		it("keeps the model of an unimported light current, telling nobody", function()
			L = new_lights()
			L:import_new(done)
			answer_gets()  -- Kitchen Strip stays unimported
			c4.sent = {}
			assert.is_nil(L:device_for(F.rids.kitchen))
			assert.equal(0, L:on_container({ type = "update", data = { { id = F.rids.kitchen, type = "light",
				on = { on = true }, dimming = { brightness = 42 }, color = { xy = { x = 0.2, y = 0.3 } } } } }))
			local model = L.models[F.rids.kitchen]
			assert.same({ true, 42, 0.2, 0.3, "xy" }, { model.on, model.brightness, model.x, model.y, model.color_mode })
			assert.equal(0, L:on_container({ type = "update", data = { { id = F.zigbee_rids.kitchen,
				type = "zigbee_connectivity", owner = { rid = F.device_rids.kitchen, rtype = "device" },
				status = "connectivity_issue" } } }))
			assert.is_false(L.models[F.rids.kitchen].online)
			assert.equal(0, L:on_container({ type = "update", data = { { id = F.rids.kitchen, type = "light",
				color_temperature = { mirek = 300, mirek_valid = true } } } }))
			assert.same({ 300, "ct" }, { L.models[F.rids.kitchen].mirek, L.models[F.rids.kitchen].color_mode })
			assert.equal(0, #c4.sent)
		end)

		it("sends nothing for an event that touches no reported field", function()
			assert.equal(0, L:on_container(container(F.events.noop)))
			assert.equal(0, #c4.sent)
		end)

		-- #602 (docs/syncbox-awake-design.md PB3, N2): the put-back reads a
		-- gradient's points and an effect from the model; HUE_STATE never carries them.
		it("models a light's effect and gradient for the put-back, and tells the device nothing of them", function()
			assert.equal("no_effect", L.models[F.rids.living].effect, "from the fixture's effects.status")
			assert.equal(0, L:on_container({ type = "update", data = { { id = F.rids.kitchen, type = "light",
				effects = { status = "candle" }, gradient = { points = { { color = { xy = { x = 0.2, y = 0.3 } } } },
					mode = "interpolated_palette" } } } }))
			assert.equal(0, #c4.sent)
			local model = L.models[F.rids.kitchen]
			assert.same({ "candle", { { x = 0.2, y = 0.3 } }, "interpolated_palette" },
				{ model.effect, model.gradient, model.gradient_mode })
			assert.equal(1, L:on_container({ type = "update", data = { { id = F.rids.kitchen, type = "light",
				dimming = { brightness = 33 }, effects = { status = "no_effect" } } } }))
			assert.same({ rid = F.rids.kitchen, brightness = "33", reason = "event" }, c4.sent[1].params)
		end)

		it("#637: a connectivity event with a null or no status changes nothing; its MAC is still taken", function()
			L:on_container(container(F.events.connectivity))
			local sent, lines = #c4.sent, #logged
			for _, status in ipairs({ '"status":null,', "" }) do
				local mac = status == "" and "00:17:88:01:0b:00:00:02-0b" or "00:17:88:01:0b:00:00:01-0b"
				assert.equal(0, L:on_container(container('[{"type":"update","data":[{"id":"' .. F.zigbee_rids.garage
					.. '","type":"zigbee_connectivity",' .. status .. '"mac_address":"' .. mac .. '","owner":{"rid":"'
					.. F.device_rids.garage .. '","rtype":"device"}}]}]')))
				assert.is_true(L.models[F.rids.garage].online, "the known state stays")
				assert.equal(mac, L.macs[F.device_rids.garage])
			end
			assert.equal(sent, #c4.sent)
			assert.equal(lines, #logged, table.concat(logged, "\n", lines + 1))
		end)

		it("#637: a device update with a null name keeps the name it had", function()
			local rid = F.device_rids.garage
			local name, stored = L.devices[rid].name, L.registry[F.rids.garage].device_name
			assert.is_string(name)
			assert.equal(0, L:on_container(container('[{"type":"update","data":[{"id":"' .. rid
				.. '","type":"device","metadata":{"name":null}}]}]')))
			assert.equal(name, L.devices[rid].name)
			assert.equal(stored, L.registry[F.rids.garage].device_name)
		end)

		it("fans a zigbee_connectivity event out to the device's lights as online", function()
			assert.equal(1, L:on_container(container(F.events.connectivity)))
			assert.equal(ID.garage, c4.sent[1].id)
			assert.same({ rid = F.rids.garage, online = "true", reason = "event" }, c4.sent[1].params)
			assert.is_true(L.models[F.rids.garage].online)
		end)

		it("caches a new light from an add event and lists it, without creating anything", function()
			assert.equal(0, L:on_container(container(F.events.add)))
			assert.equal(0, #c4.sent)
			assert.equal(4, #c4.added)
			assert.equal("5 lights on bridge, 4 imported, 1 new", L:summary())
			assert.same({ { text = "New Bulb #5", value = NEW_BULB } }, L:picker_lights())
			assert.equal("1 new light on the bridge: New Bulb #5 (Import All New or Add From Hue)", L:attention())
			assert.is_true(saw_log("new light New Bulb #5 on the bridge; use Import All New or Add From Hue"))
			-- Again: idempotent, logged once.
			logged = {}
			assert.equal(0, L:on_container(container(F.events.add)))
			assert.is_false(saw_log("new light"))
			assert.equal(1, #L:picker_lights())
		end)

		it("marks a light gone at once on a delete event [Q 11] and tells the device", function()
			now = T0 + 5
			local del = { type = "delete", data = { { id = F.rids.garage, type = "light" } } }
			assert.equal(1, L:on_container(del))
			assert.equal("gone", L.registry[F.rids.garage].state)
			assert.equal("gone", c4.persist.hue_lights[F.rids.garage].state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
			assert.equal(tostring(T0 + 5), c4.sent[1].params.gone_since)
			assert.same({ rid = F.rids.garage, online = "false", reason = "event" }, c4.sent[2].params)
			assert.is_nil(L.models[F.rids.garage])
			assert.equal("3 lights on bridge, 4 imported, 0 new, 1 missing", L:summary())
			-- Idempotent.
			c4.sent = {}
			assert.equal(0, L:on_container(del))
			assert.equal(0, #c4.sent)
			-- An unimported light's delete is nothing to tell.
			assert.equal(0, L:on_container({ type = "delete", data = { { id = NEW_BULB, type = "light" } } }))

			-- Re-added in the Hue app with the same rid: an add event brings it back.
			local item = json.decode(lights_json({ "garage" })).data[1]
			assert.equal(1, L:on_container({ type = "add", data = { item } }))
			assert.equal("linked", L.registry[F.rids.garage].state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.is_nil(c4.sent[1].params.state)
		end)

		it("moves a device between Hue rooms on a room update and re-configures the light", function()
			assert.equal(1, L:on_container(container(F.events.room_move)))
			assert.same({ "HUE_CONFIGURE@2002" }, commands_sent())
			assert.equal("Garage", c4.sent[1].params.hue_room)
			assert.equal(F.group_rids.garage, L.registry[F.rids.hallway].hue_room_rid)
			assert.equal(F.group_rids.garage, c4.persist.hue_lights[F.rids.hallway].hue_room_rid)
			assert.equal("Garage", c4.persist.hue_lights[F.rids.hallway].hue_room)
			-- Idempotent.
			c4.sent = {}
			assert.equal(0, L:on_container(container(F.events.room_move)))
			assert.equal(0, #c4.sent)
		end)

		it("renames a Hue room: the lights in it hear the new label and the mapping follows", function()
			assert.equal(2, L:on_container(container(F.events.room_rename)))
			assert.same({ "HUE_CONFIGURE@2002", "HUE_CONFIGURE@2003" }, commands_sent())
			assert.equal("Lounge", c4.sent[1].params.hue_room)
			assert.equal("Lounge", c4.persist.hue_rooms[F.group_rids.living_room].hue_name)
			-- A rename is no appearance: the mapping by name stays as it was.
			assert.equal("Garage → Garage (by name); Lounge → Living Room (by name); Attic (zone) → (unmapped); "
				.. "Downstairs (zone) → (unmapped)", L:room_mappings_text())
		end)

		it("adds and deletes a zone without touching the lights", function()
			assert.equal(0, L:on_container(container(F.events.zone_add)))
			assert.same({ "Attic (zone) → (unmapped)", "Downstairs (zone) → (unmapped)", "Upstairs (zone) → (unmapped)" },
				{ texts(L:picker_hue_rooms())[3], texts(L:picker_hue_rooms())[4], texts(L:picker_hue_rooms())[5] })
			assert.equal(0, L:on_container(container(F.events.zone_delete)))
			assert.equal(4, #L:picker_hue_rooms())
			assert.equal(0, #c4.sent)
		end)

		it("takes a device rename into device_name and drops deleted devices from the cache", function()
			-- The only light of its device shows the device's name in its Hue Name row (#246).
			assert.equal(1, L:on_container({ type = "update", data = { { id = F.device_rids.garage, type = "device",
				metadata = { name = "Garage Device" } } } }))
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			assert.equal("Garage Device", c4.sent[1].params.name)
			assert.equal("Garage Device", L.registry[F.rids.garage].device_name)
			assert.equal("Garage White", L.registry[F.rids.garage].name)
			assert.equal(0, L:on_container({ type = "delete", data = { { id = F.device_rids.garage, type = "device" } } }))
			assert.is_nil(L.devices[F.device_rids.garage])
		end)

		it("refreshes and persists the registry name on a Hue rename event", function()
			local function rename(rid, name, extra)
				local item = { id = rid, type = "light", metadata = { name = name } }
				for k, v in pairs(extra or {}) do item[k] = v end
				return { type = "update", data = { item } }
			end
			local before = saves()

			-- A rename alone: registry and store updated at once. The Hue Name row
			-- of the only light of its device shows the device's name (#246), so
			-- the light's own rename tells the device nothing ...
			assert.equal(0, L:on_container(rename(F.rids.garage, "Garage Lamp")))
			assert.same({}, commands_sent())
			assert.equal("Garage Lamp", L.registry[F.rids.garage].name)
			assert.equal("Garage Lamp", c4.persist.hue_lights[F.rids.garage].name)
			assert.equal(ID.garage, L:device_for(F.rids.garage), "the device id is untouched")
			assert.equal(before + 1, saves())
			assert.is_true(saw_log("Garage White was renamed to Garage Lamp in Hue"))
			assert.equal(0, #c4.calls_to("RenameDevice"))
			-- ... and the device's rename reaches the row at once (§4 finding 13), not at the next read.
			assert.equal(1, L:on_container({ type = "update", data = { { id = F.device_rids.garage, type = "device",
				metadata = { name = "Garage Lamp" } } } }))
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			assert.equal("Garage Lamp", c4.sent[1].params.name)
			assert.equal(F.rids.garage, c4.sent[1].params.rid)
			assert.equal(before + 2, saves())

			-- A rename alongside state, the device's and the light's in one container
			-- (the Hue app renames the device): the configure, then the state.
			c4.sent = {}
			local both = rename(F.rids.living, "Lounge Lamp", { on = { on = false } })
			table.insert(both.data, 1, { id = F.device_rids.living, type = "device", metadata = { name = "Lounge Lamp" } })
			assert.equal(2, L:on_container(both))
			assert.same({ "HUE_CONFIGURE@2003", "HUE_STATE@2003" }, commands_sent())
			assert.equal("Lounge Lamp", c4.sent[1].params.name)
			assert.same({ rid = F.rids.living, on = "false", reason = "event" }, c4.sent[2].params)
			assert.equal("Lounge Lamp", c4.persist.hue_lights[F.rids.living].name)
			assert.equal(before + 3, saves())

			-- The same name again (the echo of a rename the driver sent), and a rename
			-- of an unregistered light: nothing sent, no save.
			c4.sent = {}
			assert.equal(0, L:on_container(rename(F.rids.living, "Lounge Lamp")))
			assert.equal(0, L:on_container(rename("unknown", "Whatever")))
			assert.equal(0, #c4.sent)
			assert.equal(before + 3, saves())

			-- The next resync sees the same names: no rename logged, no save, no new configure.
			logged = {}
			resync({ light = F.light:gsub("Garage White", "Garage Lamp"):gsub("Living Room Lamp", "Lounge Lamp"),
				device = F.device:gsub("Garage White", "Garage Lamp"):gsub("Living Room Lamp", "Lounge Lamp") })
			assert.is_false(saw_log("was renamed"))
			assert.equal(before + 3, saves())
			assert.equal(0, #sent_to(ID.garage, "HUE_CONFIGURE"), "the device was told already")
			assert.equal(0, #sent_to(ID.living, "HUE_CONFIGURE"), "the device was told already")
		end)

		it("sends no configure for a rename of an unbound light's device, nor for a device rename that changes "
			.. "nothing the device is told", function()
			L:on_binding_changed(1, "HUE_BRIDGE", false, ID.garage)
			c4.sent = {}
			assert.equal(0, L:on_container(container(F.events.device_rename)))
			assert.equal(0, #c4.sent)
			assert.equal("Garage Spot", L.registry[F.rids.garage].device_name)
			assert.equal(0, L:on_container({ type = "update", data = { { id = F.rids.garage, type = "light",
				metadata = { name = "Garage Lamp" } } } }))
			assert.equal(0, #c4.sent)
			assert.equal("Garage Lamp", L.registry[F.rids.garage].name)

			-- Hallway Ambiance moved onto the Living Room Lamp's device: a light of a
			-- multi-light device shows its own name, so its device's rename tells it nothing.
			resync({ light = replace(F.light, F.device_rids.hallway, F.device_rids.living),
				device = replace(F.device, '{"rid":"' .. F.rids.living .. '","rtype":"light"}', '{"rid":"' .. F.rids.living
					.. '","rtype":"light"},{"rid":"' .. F.rids.hallway .. '","rtype":"light"}') })
			c4.sent = {}
			assert.equal(0, L:on_container({ type = "update", data = { { id = F.device_rids.living, type = "device",
				metadata = { name = "Lounge Pair" } } } }))
			assert.equal(0, #c4.sent)
			assert.equal("Lounge Pair", L.registry[F.rids.hallway].device_name)
		end)

		it("skips the devices of unbound entries", function()
			L:on_binding_changed(1, "HUE_BRIDGE", false, ID.garage)
			c4.sent = {}
			assert.equal(0, L:on_container(container(F.events.off)))
			assert.equal(0, L:on_container(container(F.events.connectivity)))
			assert.equal(0, #c4.sent)
		end)
	end)

	-- #428 D8 (docs/offline-design.md §6.2): after a failed PUT on a light,
	-- the light queue's on_undelivered calls lights:undelivered(rid), and the
	-- device hears the bridge's last known state with reason "undelivered".
	describe("undelivered (#428 D8)", function()
		local hue_model

		before_each(function()
			hue_model = require("bridge.hue_model")
			import_all()
			c4.sent = {}
		end)

		it("sends the cached full state with reason undelivered to the light's device", function()
			assert.is_true(L:undelivered(F.rids.living))
			assert.equal(1, #c4.sent)
			assert.equal(ID.living, c4.sent[1].id)
			assert.equal("HUE_STATE", c4.sent[1].command)
			assert.same(hue_model.state_params(L.models[F.rids.living], nil, "undelivered"), c4.sent[1].params)
			assert.equal("undelivered", c4.sent[1].params.reason)
			assert.truthy(c4.sent[1].params.on, "the full state, not only what changed")
		end)

		it("carries what the bridge last reported, not what was asked for", function()
			L:on_container(container(F.events.brightness))  -- the bridge reports Living Room Lamp at 50 %
			c4.sent = {}
			L:undelivered(F.rids.living)
			assert.equal("50", c4.sent[1].params.brightness)
			assert.equal("undelivered", c4.sent[1].params.reason)
		end)

		it("sends a bare rid and reason for a registered light without a model", function()
			L = new_lights()
			L:load()  -- after a restart, before the first GET: entries but no models
			c4.sent = {}
			assert.is_nil(L.models[F.rids.garage])
			assert.is_true(L:undelivered(F.rids.garage))
			assert.same({ { id = ID.garage, command = "HUE_STATE",
				params = { rid = F.rids.garage, reason = "undelivered" } } }, c4.sent)
		end)

		it("returns false and sends nothing for an unregistered rid, or none", function()
			assert.is_false(L:undelivered("ffffffff-0000-4000-8000-0000000000aa"))
			assert.is_false(L:undelivered(nil))
			assert.equal(0, #c4.sent)
		end)

		it("sends nothing to a device no longer bound to the bridge", function()
			L.reg:set_state(F.rids.garage, "unbound")
			assert.is_false(L:undelivered(F.rids.garage))
			assert.equal(0, #c4.sent)
		end)

		it("tells a light whose device belongs to another module nothing", function()
			L.ctx.skip_devices = { [ID.garage] = true }
			L:undelivered(F.rids.garage)
			assert.equal(0, #c4.sent)
		end)
	end)

	describe("relink", function()
		before_each(function()
			import_all()
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			resync(new_bulb())
			c4.sent = {}
		end)

		it("swaps the rid of a gone entry, keeps the device, and tells the light", function()
			assert.same({ true, "Re-linked device 2001 (was Garage White #4) to Garage White [Garage] #4" },
				{ L:relink(ID.garage, REPLACED) })
			assert.is_nil(L.registry[F.rids.garage])
			local entry = L.registry[REPLACED]
			assert.equal(ID.garage, entry.device_id)
			assert.equal("linked", entry.state)
			assert.is_nil(entry.gone_since)
			assert.equal(T0, entry.created_at, "the entry is the same record")
			assert.equal(REPLACED, c4.persist.hue_lights[REPLACED] and REPLACED)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal(REPLACED, c4.sent[1].params.rid)
			assert.is_nil(c4.sent[1].params.state)
			assert.equal(REPLACED, c4.sent[2].params.rid)
			assert.equal("4 lights on bridge, 4 imported, 0 new", L:summary())
			assert.equal("None", L:attention())
			assert.same({ "(no gone or unbound devices)" }, texts(L:picker_relink_devices()))
			assert.equal(4, #c4.calls_to("Bind"), "the import's bindings only: untouched")
			assert.equal(0, #c4.calls_to("RenameDevice"))
		end)

		it("refuses bad input and reports why", function()
			assert.same({ false, "Not re-linked: pick a device and a light" }, { L:relink(nil, REPLACED) })
			assert.same({ false, "Not re-linked: pick a device and a light" }, { L:relink(ID.garage, "") })
			assert.same({ false, "Not re-linked: device 99 is not a registered light" }, { L:relink(99, REPLACED) })
			assert.same({ false, "Not re-linked: Living Room Lamp #1 is already linked to device 2003" },
				{ L:relink(ID.garage, F.rids.living) })
			assert.same({ false, "Not re-linked: device 2003 is already linked to Living Room Lamp #1" },
				{ L:relink(ID.living, F.rids.living) })
			assert.same({ false, "Not re-linked: light nope is not on the bridge (Diagnostics ▸ Read everything from the "
				.. "bridge now, then try again)" },
				{ L:relink(ID.garage, "nope") })
			assert.equal(0, #c4.sent)
			assert.equal("gone", L.registry[F.rids.garage].state)
		end)
	end)

	describe("link_devices", function()
		it("adopts bound devices by announced rid, else by an exact unique name, and reports the rest", function()
			import_all()
			-- The bridge lost its registry; the devices and bindings are still there.
			c4.persist.hue_lights = nil
			L = new_lights()
			L:load()
			resync()
			assert.equal(0, L:count())
			-- Garage White announced its rid before the owner clicked; a hand-added
			-- "Mystery" device and a second claimant of the living room rid are bound too.
			L:hello(nil, { device_id = tostring(ID.garage) })  -- a rid-less hello: nothing adopted yet
			L.announced[ID.garage] = { rid = F.rids.garage }
			c4:AddDevice("hue_light.c4z", LIVING_ROOM, "Mystery", function() end)        -- 2005
			c4:Bind(15, 1, 2005, 1, "HUE_BRIDGE")
			c4:AddDevice("hue_light.c4z", LIVING_ROOM, "Living Room Lamp", function() end) -- 2006, same name as 2003
			c4:Bind(15, 1, 2006, 1, "HUE_BRIDGE")
			c4.sent = {}

			local text = L:link_devices()
			assert.equal("Linked 3 devices: Garage White (device 2001) to Garage White [Garage] #4 by its rid, "
				.. "Hallway Ambiance (device 2002) to Hallway Ambiance [Living Room] #3 by name, "
				.. "Kitchen Strip (device 2004) to Kitchen Strip #2 by name; "
				.. "not linked 3: Living Room Lamp (device 2003): 2 bound devices share that name; rename one in Composer and "
				.. "run Link Device again; "
				.. "Mystery (device 2005): no unimported Hue light has that name; rename the device in Composer to the Hue "
				.. "light's exact name and run Link Device again; "
				.. "Living Room Lamp (device 2006): 2 bound devices share that name; rename one in Composer and run Link "
				.. "Device again", text)
			assert.equal(3, L:count())
			assert.equal(ID.garage, L:device_for(F.rids.garage))
			assert.equal(ID.hallway, L:device_for(F.rids.hallway))
			assert.equal(ID.kitchen, L:device_for(F.rids.kitchen))
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001", "HUE_CONFIGURE@2002", "HUE_STATE@2002",
				"HUE_CONFIGURE@2004", "HUE_STATE@2004" }, commands_sent())
			assert.equal("linked", c4.persist.hue_lights[F.rids.garage].state)
			assert.is_true(saw_log("adopted Garage White (device 2001) from its own persisted rid (Link Devices)"))
			assert.is_true(saw_log("adopted Hallway Ambiance (device 2002) by its name (Link Devices)"))
			assert.equal(6, #c4.calls_to("AddDevice"), "the import's four and the spec's two: nothing created")

			-- Two devices with one name: ambiguous, left alone; the one with a name
			-- match is linked once the other is forgotten by the owner (deleted).
			fake.delete_device(2006)
			text = L:link_devices()
			assert.equal("Linked 1 device: Living Room Lamp (device 2003) to Living Room Lamp [Living Room] #1 by name; "
				.. "not linked 1: Mystery (device 2005): no unimported Hue light has that name; rename the device in Composer "
				.. "to the Hue light's exact name and run Link Device again", text)

			-- A device announcing a rid another device holds is a conflict.
			L.announced[2005] = { rid = F.rids.living }
			text = L:link_devices()
			assert.equal("Not linked 1: Mystery (device 2005) announces Living Room Lamp #1, which device 2003 holds "
				.. "(Forget Device on one of them)", text)
			assert.truthy(L:attention():find("2 devices claim Hue light Living Room Lamp #1: 2003 and 2005 "
				.. "(Forget Device on one of them)", 1, true))
		end)

		it("adopts a device by a rid that is not on the bridge as gone", function()
			import_all()
			c4.persist.hue_lights = nil
			L = new_lights()
			L:load()
			resync()
			L.announced[ID.garage] = { rid = "old-rid", name = "Old Lamp", model = "Hue white lamp" }
			local text = L:link_devices()
			assert.truthy(text:find("^Linked 4 devices: Garage White %(device 2001%) to Old Lamp #old%-rid by its rid "
				.. "%(not on the bridge: marked gone%), Hallway Ambiance"), text)
			assert.same({ device_id = ID.garage, name = "Old Lamp", model = "Hue white lamp", state = "gone", gone_since = T0,
				created_at = T0 }, L.registry["old-rid"])
			assert.same({ "Old Lamp (device 2001, gone since " .. os.date("%m-%d", T0) .. ")" },
				texts(L:picker_relink_devices()))
		end)

		it("reports when every bound device is registered, or none is bound", function()
			assert.equal("No devices are bound to this bridge", L:link_devices())
			import_all()
			assert.equal("All 4 bound devices are registered", L:link_devices())
		end)
	end)

	-- docs/zone-light-design.md §4: zone-light devices run hue_light.c4z too.
	-- The module is told which devices another module owns (ctx.skip_devices,
	-- or link_devices' own argument) and never adopts, lists, re-links or
	-- messages one of them.
	describe("skip set (zone-light devices)", function()
		local ZONE_DEVICE = 2005

		-- A zone-light device bound to the bridge, named like an unimported
		-- light so that a name match would otherwise adopt it.
		local function add_zone_device(name)
			c4:AddDevice("hue_light.c4z", LIVING_ROOM, name, function() end)  -- 2005
			c4:Bind(15, 1, ZONE_DEVICE, 1, "HUE_BRIDGE")
		end

		local function logs_matching(text)
			local n = 0
			for _, line in ipairs(logged) do
				if line:find(text, 1, true) then n = n + 1 end
			end
			return n
		end

		it("link_devices leaves the call's skip set out of matching and counting", function()
			import_all()
			c4.persist.hue_lights = nil
			L = new_lights()
			L:load()
			resync()
			add_zone_device("Kitchen Strip")
			L.announced[ZONE_DEVICE] = { rid = F.rids.hallway }  -- even an announced rid adopts nothing
			c4.sent = {}
			assert.equal("Linked 4 devices: Garage White (device 2001) to Garage White [Garage] #4 by name, "
				.. "Hallway Ambiance (device 2002) to Hallway Ambiance [Living Room] #3 by name, "
				.. "Living Room Lamp (device 2003) to Living Room Lamp [Living Room] #1 by name, "
				.. "Kitchen Strip (device 2004) to Kitchen Strip #2 by name", L:link_devices({ [ZONE_DEVICE] = true }))
			assert.equal(4, L:count())
			assert.is_nil(L:rid_for(ZONE_DEVICE))
			assert.same({}, sent_to(ZONE_DEVICE))
			assert.equal("All 4 bound devices are registered", L:link_devices({ [ZONE_DEVICE] = true }),
				"the skipped device is not counted")
			-- Without the skip set the zone light would be a candidate and nagged about.
			L.announced[ZONE_DEVICE] = nil
			assert.equal("Not linked 1: Kitchen Strip (device 2005): no unimported Hue light has that name; "
				.. "rename the device in Composer to the Hue light's exact name and run Link Device again", L:link_devices())
		end)

		it("ctx.skip_devices does the same for every call, as a set, a list or a function", function()
			import_all()
			add_zone_device("Kitchen Strip")
			local shapes = { { [ZONE_DEVICE] = true }, { ZONE_DEVICE }, function() return { [ZONE_DEVICE] = true } end }
			for i, skip in ipairs(shapes) do
				c4.persist.hue_lights = nil
				L = new_lights({ skip_devices = skip })
				L:load()
				resync()
				assert.same({ [ZONE_DEVICE] = true }, L:skip_set(), "shape " .. i)
				assert.truthy(L:link_devices():find("^Linked 4 devices: "), "shape " .. i)
				assert.is_nil(L:rid_for(ZONE_DEVICE), "shape " .. i)
				assert.equal("All 4 bound devices are registered", L:link_devices(), "shape " .. i)
			end
			assert.same({ [ZONE_DEVICE] = true, [7] = true, [9] = true }, L:skip_set({ 7, "junk", [9] = true, [0] = true }),
				"the call's set is added; junk is ignored")
		end)

		it("a failing skip provider reads as empty and is logged", function()
			L = new_lights({ skip_devices = function() error("boom") end })
			assert.same({}, L:skip_set())
			assert.is_true(saw_log("skip_devices failed"))
			assert.is_false(L:foreign(ZONE_DEVICE))
		end)

		it("a hello from a foreign device adopts nothing", function()
			L = new_lights({ skip_devices = { [ZONE_DEVICE] = true } })
			L:import_new(done)
			answer_gets()
			add_zone_device("Bedside Lights")
			c4.sent = {}
			assert.is_false(L:hello(F.rids.kitchen, { device_id = tostring(ZONE_DEVICE), name = "Bedside Lights" }))
			assert.is_nil(L:device_for(F.rids.kitchen))
			assert.is_true(saw_log("not adopting device 2005 for " .. F.rids.kitchen
				.. ": the device belongs to another module"))
			assert.same({}, c4.sent)
		end)

		it("keeps a stale entry held by a zone light, never messages it, refuses its re-link and drops it on forget",
			function()
			L:import_new(done)
			answer_gets()
			add_zone_device("Bedside Lights")
			-- A build without kinds adopted the zone light's hello as a light [§7 Q11].
			L.reg:add("zone-rid", { device_id = ZONE_DEVICE, name = "Bedside Lights" })
			L:save()
			L.ctx.skip_devices = function() return { [ZONE_DEVICE] = true } end
			c4.sent = {}

			-- Startup: the lights hear HUE_CONFIGURE, the zone light hears nothing from this module.
			L:configure_all()
			assert.same({ "HUE_CONFIGURE@2001", "HUE_CONFIGURE@2002", "HUE_CONFIGURE@2003" }, commands_sent())
			assert.is_true(saw_log("HUE_CONFIGURE to device 2005 not sent: the device belongs to another module"))

			-- Reconcile: the device exists, so the entry is not tombstoned; the oddity is logged once.
			assert.same({ unbound = {}, relinked = {}, tombstoned = {} }, L:reconcile())
			assert.equal(ZONE_DEVICE, L:device_for("zone-rid"))
			assert.equal(1, logs_matching("Bedside Lights #zone-rid (device 2005) is registered as a light, but the device "
				.. "is a zone light; Forget Light drops the stale entry (the device stays bound)"))
			L:reconcile()
			assert.equal(1, logs_matching("is registered as a light, but the device is a zone light"))

			-- A resync finds no such light and marks the entry gone, telling the device nothing.
			resync()
			assert.equal("gone", L.registry["zone-rid"].state)
			assert.same({}, sent_to(ZONE_DEVICE))

			-- Re-link to a real light is refused; Forget drops the entry and leaves the binding alone.
			assert.same({ false, "Not re-linked: device 2005 is a zone light; Forget Device drops its stale light entry" },
				{ L:relink(ZONE_DEVICE, F.rids.kitchen) })
			assert.same({ true, "Forgot Bedside Lights #zone-rid (device 2005): dropped the stale light entry; "
				.. "the device stays bound as a zone light" }, { L:forget(ZONE_DEVICE) })
			assert.is_nil(L.registry["zone-rid"])
			assert.is_nil(c4.persist.hue_lights["zone-rid"])
			assert.same({}, sent_to(ZONE_DEVICE), "no HUE_FORGOTTEN")
			assert.equal(0, #c4.calls_to("Unbind"))
			assert.equal(3, L:count())
		end)
	end)

	describe("forget", function()
		before_each(function()
			import_all()
			c4.sent = {}
		end)

		it("drops the entry, unbinds the device, tells it HUE_FORGOTTEN, and lists the light under Add Light", function()
			assert.same({ true, "Forgot Garage White #4 (device 2001): unbound and left in the project for you to delete; "
				.. "the Hue light is listed under Add From Hue again" }, { L:forget(ID.garage) })
			assert.is_nil(L.registry[F.rids.garage])
			assert.is_nil(c4.persist.hue_lights[F.rids.garage])
			assert.is_nil(c4.persist.hue_tombstones[F.rids.garage], "forget leaves no tombstone")
			assert.same({ { ID.garage, 1 } }, c4.calls_to("Unbind"))
			assert.same({ { id = ID.garage, command = "HUE_FORGOTTEN",
				params = { rid = F.rids.garage, name = "Garage White" } } }, c4.sent)
			assert.same({ "Garage White [Garage] #4" }, texts(L:picker_lights()))
			assert.equal("4 lights on bridge, 3 imported, 1 new", L:summary())
			assert.truthy(fake.project.devices[ID.garage], "the device stays for the owner to delete")
			-- The device is still in the project: the next import would add the
			-- light again as a new device, which is the owner's call.
			c4.added = {}
			L:import_new(done)
			answer_gets()
			assert.equal(1, #c4.added)
			assert.equal(2005, c4.added[1].id)
		end)

		it("refuses an unknown device", function()
			assert.same({ false, "Not forgotten: pick a device first" }, { L:forget(nil) })
			assert.same({ false, "Not forgotten: device 99 is not a registered light" }, { L:forget(99) })
			assert.equal(0, #c4.sent)
		end)

		it("handles HUE_FORGET from a light by device id or rid, and tells a stranger it is forgotten", function()
			assert.is_true((L:forget_request({ device_id = tostring(ID.garage) })))
			assert.is_nil(L.registry[F.rids.garage])
			assert.is_true((L:forget_request({ rid = F.rids.kitchen })))
			assert.is_nil(L.registry[F.rids.kitchen])
			assert.same({ false, "Not forgotten: device 99 is not a registered light (told it so)" },
				{ L:forget_request({ device_id = "99", rid = "x" }) })
			assert.same({ id = 99, command = "HUE_FORGOTTEN", params = { rid = "x" } }, c4.sent[#c4.sent])
			assert.same({ false, "Not forgotten: the light named no device" }, { L:forget_request({}) })
		end)
	end)

	describe("names", function()
		before_each(function()
			import_all()
			-- The owner renamed two devices in Composer; Garage White's proxy id is
			-- known (as the OS 3.4.2 callback supplies it), Hallway Ambiance's is not.
			L.registry[F.rids.garage].proxy_id = fake.project.devices[ID.garage].proxy_id
			c4:RenameDevice(fake.project.devices[ID.garage].proxy_id, "Garage")
			-- Composer renames both halves [verified: hardware]; the fake renames one id at a time.
			c4:RenameDevice(ID.hallway, "Hall")
			c4:RenameDevice(fake.project.devices[ID.hallway].proxy_id, "Hall")
			c4.renamed = {}
		end)

		it("counts the differences in Attention until adopted or accepted [Q 10]", function()
			assert.equal("2 Hue names differ from the Composer names: Garage is Garage White in Hue, Hall is Hallway Ambiance "
				.. "in Hue (Resolve Names)", L:attention())
			assert.equal("Accepted 2 name differences: Garage (Hue: Garage White), Hall (Hue: Hallway Ambiance)",
				L:accept_names())
			assert.equal("None", L:attention())
			assert.equal("Garage White", c4.persist.hue_lights[F.rids.garage].name_dismissed)
			assert.equal("No Composer names differ from the Hue names", L:accept_names())
			-- A Hue rename makes the difference new again: the Hue app renames
			-- the device, and the light's own name follows [assumed,
			-- docs/edge-cases-hue.md §1].
			L:on_container({ type = "update", data = { { id = F.device_rids.garage, type = "device",
				metadata = { name = "Garage Lamp" } }, { id = F.rids.garage, type = "light",
				metadata = { name = "Garage Lamp" } } } })
			assert.equal("1 Hue name differs from the Composer names: Garage is Garage Lamp in Hue "
				.. "(Resolve Names)", L:attention())
		end)

		it("adopt_hue_names renames the proxy of every linked device whose Composer name differs", function()
			assert.equal("Renamed 1 device: Garage → Garage White (device 2001); not renamed 1: Hall (device 2002): "
				.. "no proxy id known", L:adopt_hue_names())
			assert.same({ { id = 3001, name = "Garage White" } }, c4.renamed)
			assert.equal("Garage White", c4:GetDeviceDisplayName(3001))
			assert.equal("Not renamed 1: Hall (device 2002): no proxy id known", L:adopt_hue_names())
			L.registry[F.rids.hallway].proxy_id = fake.project.devices[ID.hallway].proxy_id
			assert.equal("Renamed 1 device: Hall → Hallway Ambiance (device 2002)", L:adopt_hue_names())
			assert.equal("No Composer names differ from the Hue names", L:adopt_hue_names())
			assert.equal("None", L:attention())
			assert.equal(0, #c4.calls_to("RenameDevice") - 5, "three renames by the spec, two by the action")
		end)

		it("never renames from an event, an import or a resync", function()
			resync({ light = F.light:gsub("Garage White", "Garage Lamp") })
			L:on_container({ type = "update", data = { { id = F.rids.kitchen, type = "light",
				metadata = { name = "Island" } } } })
			assert.same({}, c4.renamed)
		end)
	end)

	-- Issue #236, item 6: a light is compared with the name its device was
	-- created with (the Hue device's name for the only light of its device),
	-- so a fresh import is no difference even when Hue calls the device and
	-- its light differently. bridge/owner_spec.lua has the upgrade cases.
	describe("names after an import where the Hue device is called otherwise (#236)", function()
		-- Garage White's device is called "Garage Device" in Hue; the light keeps "Garage White".
		local function import_device_named()
			L:import_new(done)
			answer_gets({ device = replace(F.device, '"metadata":{"name":"Garage White"',
				'"metadata":{"name":"Garage Device"') })
			L:add_light(F.rids.kitchen, LIVING_ROOM, done)
			assert.equal("Garage Device", c4.added[1].name)
			assert.equal("Garage White", L.registry[F.rids.garage].name, "the registry keeps the light's own name")
		end

		it("lists no difference at once, and Adopt Hue Names renames nothing", function()
			import_device_named()
			assert.equal("None", L:attention())
			assert.same({}, L:name_differences(true))
			assert.equal("No Composer names differ from the Hue names", L:adopt_hue_names())
			assert.same({}, c4.renamed)
		end)

		it("lists a rename in Composer against the device's name, which Adopt Hue Names renames back to", function()
			import_device_named()
			local proxy = fake.project.devices[ID.garage].proxy_id
			L.registry[F.rids.garage].proxy_id = proxy
			c4:RenameDevice(proxy, "Garage")
			c4.renamed = {}
			assert.equal("1 Hue name differs from the Composer names: Garage is Garage Device in Hue "
				.. "(Resolve Names)", L:attention())
			assert.equal("Renamed 1 device: Garage → Garage Device (device 2001)", L:adopt_hue_names())
			assert.same({ { id = proxy, name = "Garage Device" } }, c4.renamed)
			assert.equal("None", L:attention())
		end)

		it("lists a rename of the Hue device", function()
			import_device_named()
			L:on_container({ type = "update", data = { { id = F.device_rids.garage, type = "device",
				metadata = { name = "Workbench" } } } })
			assert.equal("1 Hue name differs from the Composer names: Garage Device is Workbench in Hue "
				.. "(Resolve Names)", L:attention())
			assert.same({}, c4.renamed, "an event renames nothing")
		end)
	end)

	-- Issue #246: a light's Hue Name row shows the name the names sync compares
	-- its Composer name with (lights:hue_name): the Hue device's name for the
	-- only light of its device, as the Hue app shows the lamp, else the light's
	-- own name. Before this run has read the devices, a name that cannot be
	-- settled yet is not sent, so a restart does not flicker the row.
	describe("the Hue Name row (#246)", function()
		-- Garage White's device is called "Garage Device"; Hallway Ambiance sits
		-- on the Living Room Lamp's device, now called "Lounge Pair".
		local function devices_named()
			local device = replace(F.device, '"metadata":{"name":"Garage White"', '"metadata":{"name":"Garage Device"')
			device = replace(device, '"metadata":{"name":"Living Room Lamp"', '"metadata":{"name":"Lounge Pair"')
			device = replace(device, '{"rid":"' .. F.rids.living .. '","rtype":"light"}',
				'{"rid":"' .. F.rids.living .. '","rtype":"light"},{"rid":"' .. F.rids.hallway .. '","rtype":"light"}')
			return { device = device, light = replace(F.light, F.device_rids.hallway, F.device_rids.living) }
		end

		local function import_named()
			L:import_new(done)
			answer_gets(devices_named())
			L:add_light(F.rids.kitchen, LIVING_ROOM, done)
		end

		local function configured_name(id)
			local list = sent_to(id, "HUE_CONFIGURE")
			return list[#list].params.name
		end

		it("shows the Hue device's name for the only light of its device, the light's own on a shared device", function()
			import_named()
			assert.equal("Garage Device", configured_name(ID.garage))
			assert.equal("Hallway Ambiance", configured_name(ID.hallway))
			assert.equal("Living Room Lamp", configured_name(ID.living))
			assert.equal("Kitchen Strip", configured_name(ID.kitchen))
			-- The same names the names sync compares the Composer names with.
			for _, key in ipairs({ "garage", "hallway", "living", "kitchen" }) do
				local rid = F.rids[key]
				assert.equal(L:hue_name(rid, L.registry[rid]), configured_name(ID[key]), key)
			end
			assert.equal("Garage White", L.registry[F.rids.garage].name, "the registry keeps the light's own name")
		end)

		it("follows a rename of the device of a single light, not a rename of its light alone", function()
			import_named()
			c4.sent = {}
			L:on_container({ type = "update", data = { { id = F.rids.garage, type = "light",
				metadata = { name = "Garage Bulb" } } } })
			assert.same({}, commands_sent(), "the row shows the device's name")
			L:on_container({ type = "update", data = { { id = F.device_rids.garage, type = "device",
				metadata = { name = "Workbench" } } } })
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			assert.equal("Workbench", configured_name(ID.garage))
		end)

		it("keeps the row a light shows across a restart until the devices are read", function()
			import_named()
			L = new_lights()
			L:load()
			c4.sent = {}
			L:configure_all()
			assert.equal(4, #commands_sent())
			assert.is_nil(configured_name(ID.garage), "device name or light name: not known yet")
			assert.is_nil(configured_name(ID.living), "a shared device: not known yet either")
			assert.equal("Kitchen Strip", configured_name(ID.kitchen), "the two names agree: no doubt")
			c4.sent = {}
			resync(devices_named())
			assert.equal("Garage Device", configured_name(ID.garage))
			assert.equal("Living Room Lamp", configured_name(ID.living))
			assert.equal(0, #sent_to(ID.kitchen, "HUE_CONFIGURE"), "told already")
		end)

		it("tells a forgotten light the name its row showed", function()
			import_named()
			c4.sent = {}
			L:forget(ID.garage)
			assert.same({ rid = F.rids.garage, name = "Garage Device" }, sent_to(ID.garage, "HUE_FORGOTTEN")[1].params)
		end)
	end)

	-- Security review 2026-10-25 finding 8: AddDevice and the light's Hue Name
	-- and Hue Room rows get display names (util.display_name); the registry
	-- keeps Hue's own. bridge/owner_spec.lua has the upgrade cases.
	describe("names that reach Control4 (security review 2026-10-25 finding 8)", function()
		-- Garage White and its room called at length, with control characters,
		-- in an app paired with the bridge (JSON string contents) ...
		local LIGHT = "Garage\\tWhite\\n" .. string.rep(" over the bench", 8)
		local ROOM = "Garage\\n" .. string.rep(" and workshop", 9)
		-- ... as the registry keeps them ...
		local LIGHT_RAW = "Garage\tWhite\n" .. string.rep(" over the bench", 8)
		local ROOM_RAW = "Garage\n" .. string.rep(" and workshop", 9)
		-- ... and as Control4 gets them: no control characters, 100 characters at most.
		local LIGHT_SHOWN = "GarageWhite" .. string.rep(" over the bench", 5) .. " over the benc"
		local ROOM_SHOWN = "Garage" .. string.rep(" and workshop", 7) .. " an"

		local function named_gets()
			return {
				light = replace(F.light, '"name":"Garage White"', '"name":"' .. LIGHT .. '"'),
				device = replace(F.device, '"name":"Garage White"', '"name":"' .. LIGHT .. '"'),
				room = replace(F.room, '"name":"Garage"', '"name":"' .. ROOM .. '"'),
			}
		end

		it("adds and configures the light under display names", function()
			resync(named_gets())
			L:add_light(F.rids.garage, GARAGE_ROOM, done)
			assert.is_true(last_result().ok)
			assert.equal(LIGHT_SHOWN, c4.added[1].name)
			local configure = sent_to(ID.garage, "HUE_CONFIGURE")[1].params
			assert.equal(LIGHT_SHOWN, configure.name)
			assert.equal(ROOM_SHOWN, configure.hue_room)
			local entry = L:entry(F.rids.garage)
			assert.same({ LIGHT_RAW, ROOM_RAW }, { entry.name, entry.hue_room }, "the registry keeps Hue's names")
		end)

		it("configures the model the bridge reports as a display name too", function()
			resync({ device = replace(F.device, '"product_name":"Hue white lamp"', '"product_name":"Hue white\\tlamp\\n"') })
			L:add_light(F.rids.garage, GARAGE_ROOM, done)
			assert.equal("Hue whitelamp", sent_to(ID.garage, "HUE_CONFIGURE")[1].params.model)
			assert.equal("Hue white\tlamp\n", L:entry(F.rids.garage).model, "the registry keeps the bridge's")
		end)

		it("names a light after its own name when its device's name has nothing to show", function()
			resync()
			L.devices[F.device_rids.garage].name = {}  -- how the controller decodes a JSON null
			L:add_light(F.rids.garage, GARAGE_ROOM, done)
			assert.equal("Garage White", c4.added[1].name)
			L.devices[F.device_rids.hallway].name = "\n"
			L:add_light(F.rids.hallway, GARAGE_ROOM, done)
			assert.equal("Hallway Ambiance", c4.added[2].name)
		end)

		it("does not list a light an older build created under the raw name", function()
			resync(named_gets())
			L:add_light(F.rids.garage, GARAGE_ROOM, done)
			local proxy = fake.project.devices[ID.garage].proxy_id
			L.registry[F.rids.garage].proxy_id = proxy
			c4:RenameDevice(proxy, LIGHT_RAW)  -- what an older build's AddDevice was given
			c4.renamed = {}
			assert.same({}, L:name_differences())
			assert.is_nil(L:attention():find("differ", 1, true))
			assert.equal("No Composer names differ from the Hue names", L:adopt_hue_names())
			assert.same({}, c4.renamed)
		end)
	end)

	describe("room mappings", function()
		it("set_room_mapping maps rooms and zones, re-maps, removes, and refuses bad input", function()
			resync()
			assert.same({ true, "Mapped Garage → Living Room" }, { L:set_room_mapping(F.group_rids.garage, LIVING_ROOM) })
			assert.same({ true, "Mapped Downstairs (zone) → Garage" },
				{ L:set_room_mapping(F.group_rids.downstairs, GARAGE_ROOM) })
			assert.same({ c4_room_id = GARAGE_ROOM, c4_room_name = "Garage", hue_name = "Downstairs", type = "zone" },
				c4.persist.hue_rooms[F.group_rids.downstairs])
			assert.equal("Garage → Living Room (by hand); Living Room → Living Room (by name); Attic (zone) → (unmapped); "
				.. "Downstairs (zone) → Garage (by hand)", L:room_mappings_text())
			assert.same({ true, "Removed the mapping for Garage; it is not mapped by name again" },
				{ L:set_room_mapping(F.group_rids.garage, nil) })
			assert.same({ true, "No mapping for Garage to remove" }, { L:set_room_mapping(F.group_rids.garage, nil) })
			-- "(no mapping)" on a group that never had one records the choice too.
			assert.same({ true, "No mapping for Attic (zone) to remove; it is not mapped by name from now on" },
				{ L:set_room_mapping(F.group_rids.attic, nil) })
			assert.same({ [F.group_rids.garage] = "none", [F.group_rids.living_room] = "name",
				[F.group_rids.downstairs] = "hand", [F.group_rids.attic] = "none" }, c4.persist.hue_rooms_auto.how)
			-- #469 S4: "(no mapping)" says what it means for the scenes.
			assert.equal("Garage → (no mapping, by hand; its scenes cannot be added); Living Room → Living Room (by name); "
				.. "Attic (zone) → (no mapping, by hand; its scenes cannot be added); Downstairs (zone) → Garage (by hand)",
				L:room_mappings_text())
			assert.same({ false, "Not mapped: pick a Hue room first" }, { L:set_room_mapping("", LIVING_ROOM) })
			assert.same({ false, "Not mapped: Hue room nope is not on the bridge (Diagnostics ▸ Read everything from the "
				.. "bridge now, then try again)" },
				{ L:set_room_mapping("nope", LIVING_ROOM) })
			-- #469 P6: the whole home is mapped now ("room mappings for the whole home" below).
			assert.same({ false, "Not mapped: Control4 room 99 does not exist" },
				{ L:set_room_mapping(F.group_rids.garage, 99) })
			assert.same({ false, "Not mapped: pick a Control4 room or (no mapping)" },
				{ L:set_room_mapping(F.group_rids.garage, "x") })
		end)

		it("map_rooms_by_name matches exactly (case-insensitive, trimmed), never overrides, and reports", function()
			c4.persist.hue_rooms_automapped = "done"
			fake.rename_room(GARAGE_ROOM, "GARAGE")
			fake.add_room(9, " Downstairs ", 4, "Lower")
			fake.add_room(10, "Living Room", 4, "Lower")  -- a second room with that name: ambiguous
			resync()
			-- The update to 1.2 maps nothing by itself; the matches are offered, and
			-- since #469 (S4) an ambiguous name says why it is not.
			assert.equal("Garage → (unmapped; Control4 room GARAGE matches); Living Room → (unmapped; 2 Control4 rooms are "
				.. "named Living Room); Attic (zone) → (unmapped); Downstairs (zone) → (unmapped; Control4 room  Downstairs  "
				.. "matches)", L:room_mappings_text())
			assert.equal("Mapped 2: Garage → GARAGE, Downstairs (zone) →  Downstairs ; no Control4 room named: Attic (zone); "
				.. "ambiguous: Living Room (2 Control4 rooms are named Living Room)", L:map_rooms_by_name())
			L:set_room_mapping(F.group_rids.living_room, 10)
			L:set_room_mapping(F.group_rids.garage, LIVING_ROOM)
			assert.equal("Nothing new to map; 3 already mapped (kept); no Control4 room named: Attic (zone)",
				L:map_rooms_by_name())
			assert.equal(LIVING_ROOM, c4.persist.hue_rooms[F.group_rids.garage].c4_room_id, "never overridden")
			-- Never over a mapping the owner removed either.
			L:set_room_mapping(F.group_rids.downstairs, nil)
			assert.equal("Nothing new to map; 2 already mapped (kept); unmapped by hand (kept): Downstairs (zone); "
				.. "no Control4 room named: Attic (zone)", L:map_rooms_by_name())
		end)

		it("map_rooms_by_name needs the groups and the rooms", function()
			assert.equal("Nothing mapped: no Hue rooms fetched yet (Diagnostics ▸ Read everything from the bridge now, then "
				.. "try again)",
				L:map_rooms_by_name())
			L = new_lights({ project = { rooms = function() return {} end } })
			resync()
			assert.equal("Nothing mapped: no Control4 rooms found in the project", L:map_rooms_by_name())
		end)

		it("room_mappings_text shows broken mappings and groups deleted in Hue", function()
			c4.persist.hue_rooms = {
				[F.group_rids.garage] = { c4_room_id = 99, c4_room_name = "Shed", hue_name = "Garage", type = "room" },
				["old-office"] = { c4_room_id = LIVING_ROOM, c4_room_name = "Living Room", hue_name = "Office", type = "room" },
				["old-zone"] = { c4_room_id = 98, c4_room_name = "Loft", hue_name = "Upstairs", type = "zone" },
			}
			L:load()
			resync()
			-- #469 S4: the gone room's offer, Control4 room Garage having the Hue room's name.
			assert.equal("Garage → (Control4 room gone; Control4 room Garage matches) (before 1.2); Living Room → Living Room "
				.. "(by name); Attic (zone) → (unmapped); Downstairs (zone) → (unmapped); Office (deleted in Hue) → Living Room "
				.. "(before 1.2); Upstairs (zone) (deleted in Hue) → (Control4 room gone) (before 1.2)", L:room_mappings_text())
			assert.truthy(L:attention():find("; 2 room mappings point at a Control4 room that no longer exists: Garage, "
				.. "Upstairs (zone) (deleted in Hue) (Set Room Mapping)", 1, true), L:attention())
			-- The stale mappings can still be removed through the picker.
			local hue_rooms = L:picker_hue_rooms()
			assert.same({ "Garage → (Control4 room gone; Control4 room Garage matches) (before 1.2)",
				"Living Room → Living Room (by name)",
				"Attic (zone) → (unmapped)", "Downstairs (zone) → (unmapped)", "Office (deleted in Hue) → Living Room "
					.. "(before 1.2)",
				"Upstairs (zone) (deleted in Hue) → (Control4 room gone) (before 1.2)" }, texts(hue_rooms))
			assert.equal("old-zone", hue_rooms[6].value)
			assert.same({ true, "Removed the mapping for Upstairs (zone) (deleted in Hue); it is not mapped by name again" },
				{ L:set_room_mapping("old-zone", nil) })
			-- A deleted-in-Hue mapping can be re-pointed too.
			assert.same({ true, "Mapped Office (deleted in Hue) → Garage" }, { L:set_room_mapping("old-office", GARAGE_ROOM) })
		end)

		it("judges a mapping's Hue group missing only once this run has fetched the groups", function()
			c4.persist.hue_rooms = {
				[F.group_rids.garage] = { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage", hue_name = "Garage", type = "room" },
				[F.group_rids.living_room] = { c4_room_id = LIVING_ROOM, c4_room_name = "Living Room", hue_name = "Living Room",
					type = "room" },
				[F.group_rids.downstairs] = { c4_room_id = 99, c4_room_name = "Cellar", hue_name = "Downstairs", type = "zone" },
			}
			L:load()
			-- Right after a reload, before any resync: the cached names, no suffix.
			assert.is_false(L.groups_loaded)
			-- Mappings an earlier build made say so.
			assert.equal("Downstairs (zone) → (Control4 room gone) (before 1.2); Garage → Garage (before 1.2); "
				.. "Living Room → Living Room (before 1.2)", L:room_mappings_text())
			assert.equal("1 room mapping points at a Control4 room that no longer exists: Downstairs (zone) (Set Room Mapping)",
				L:attention())
			assert.same({ "Downstairs (zone) → (Control4 room gone) (before 1.2)", "Garage → Garage (before 1.2)",
				"Living Room → Living Room (before 1.2)" }, texts(L:picker_hue_rooms()))
			-- An event before the first resync cannot blank a light's room either.
			assert.same({}, L:reconcile_rooms())

			-- A resync whose /room lacks the Garage: now that one is deleted in Hue.
			local doc = json.decode(F.room)
			for i = #doc.data, 1, -1 do
				if doc.data[i].id == F.group_rids.garage then table.remove(doc.data, i) end
			end
			resync({ room = json.encode(doc) })
			assert.is_true(L.groups_loaded)
			assert.equal("Living Room → Living Room (before 1.2); Attic (zone) → (unmapped); Downstairs (zone) → "
				.. "(Control4 room gone) (before 1.2); Garage (deleted in Hue) → Garage (before 1.2)", L:room_mappings_text())
			assert.equal("Garage (deleted in Hue) → Garage (before 1.2)", texts(L:picker_hue_rooms())[4])
			-- And a full fetch that has the Garage again drops the suffix.
			resync()
			assert.equal("Garage → Garage (before 1.2); Living Room → Living Room (before 1.2); Attic (zone) → "
				.. "(unmapped); "
				.. "Downstairs (zone) → (Control4 room gone) (before 1.2)", L:room_mappings_text())
		end)

		-- 1.2 (#334): rooms map by name when they appear, docs/simplify-actions-design.md §1.3.
		describe("by name when they appear (1.2)", function()
			local said

			local function said_by(...)
				said = {}
				L = new_lights({ last_action = function(text) said[#said + 1] = text end })
				for _, f in ipairs({ ... }) do f() end
			end

			-- The zone fixture plus one zone the driver has not seen.
			local CELLAR = "7d6c5b4a-0000-4000-8000-00000000z009"
			local function zones_with_cellar()
				local doc = json.decode(F.zone)
				doc.data[#doc.data + 1] = { id = CELLAR, id_v1 = "/groups/9", type = "zone", children = {}, services = {},
					metadata = { name = "Cellar", archetype = "other" } }
				return json.encode(doc)
			end

			local function renamed(rid, gtype, name)
				return '[{"creationtime":"2026-10-21T18:20:00Z","id":"9de116fc-0020-4a2b-8c3d-000000000020","type":"update",'
					.. '"data":[{"id":"' .. rid .. '","metadata":{"name":"' .. name .. '"},"type":"' .. gtype .. '"}]}]'
			end

			it("maps one added in Hue at its stream add and one a later read brings; a rename of a known one maps nothing",
				function()
				said_by(resync)
				said = {}
				fake.add_room(9, "Upstairs")
				assert.equal(0, L:on_container(container(F.events.zone_add)))
				assert.same({ "Mapped 1 Hue room or zone by name: Upstairs (zone) → Upstairs" }, said)
				assert.equal(9, c4.persist.hue_rooms[F.new_zone_rid].c4_room_id)
				assert.equal("name", c4.persist.hue_rooms_auto.how[F.new_zone_rid])

				-- A known zone renamed to the name of a Control4 room: no appearance,
				-- only offered (the owner's answer: renames do not count).
				fake.add_room(10, "Loft")
				said = {}
				L:on_container(container(renamed(F.group_rids.attic, "zone", "Loft")))
				assert.same({}, said)
				assert.is_nil(c4.persist.hue_rooms[F.group_rids.attic])
				assert.truthy(L:room_mappings_text():find("Loft (zone) → (unmapped; Control4 room Loft matches)", 1, true))

				-- A zone made while the driver was not watching appears at the next read.
				fake.add_room(11, "Cellar")
				resync({ zone = zones_with_cellar() })
				assert.same({ "Mapped 1 Hue room or zone by name: Cellar (zone) → Cellar" }, said)
				assert.equal(11, c4.persist.hue_rooms[CELLAR].c4_room_id)
				-- The read had no Upstairs: it leaves the seen list, its mapping stays.
				assert.is_nil(c4.persist.hue_rooms_auto.seen[F.new_zone_rid])
				assert.equal(9, c4.persist.hue_rooms[F.new_zone_rid].c4_room_id)
				assert.equal(0, #c4.calls_to("AddDevice"), "a mapping moves or creates nothing")
			end)

			it("never maps a name two Control4 rooms carry: says so once, offers nothing, and does not try again",
				function()
				fake.add_room(9, " garage ", 4, "Lower")
				said_by(resync)
				assert.same({ "Mapped 1 Hue room or zone by name: Living Room → Living Room; not mapped, the name is "
					.. "ambiguous (Set Room Mapping): Garage (2 Control4 rooms are named Garage)" }, said)
				said = {}
				fake.delete_room(9)
				resync()
				assert.same({}, said, "seen: a later read does not map it by itself")
				assert.equal("Garage → (unmapped; Control4 room Garage matches); Living Room → Living Room (by name); "
					.. "Attic (zone) → (unmapped); Downstairs (zone) → (unmapped)", L:room_mappings_text())
			end)

			it("writes no Last Action when a pass maps nothing (only ambiguous names); the log keeps it (§4 finding 11)",
				function()
				fake.add_room(9, "Garage", 4, "Lower")
				fake.add_room(10, "Living Room", 4, "Lower")
				said_by(resync)
				assert.same({}, said)
				assert.is_true(saw_log("lights: rooms: not mapped, the name is ambiguous (Set Room Mapping): Garage (2 Control4 "
					.. "rooms are named Garage), Living Room (2 Control4 rooms are named Living Room)"))
				assert.same({}, c4.persist.hue_rooms or {}, "nothing mapped")
			end)

			it("maps nothing by itself at the update to 1.2: its first read's groups are known, a match only offered",
				function()
				c4.persist.hue_rooms_automapped = "done"  -- an earlier build ran its one-time Map Rooms By Name
				c4.persist.hue_rooms = { [F.group_rids.garage] = { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage",
					hue_name = "Garage", type = "room" } }
				said_by(function() L:load() end, resync)
				assert.same({}, said)
				assert.is_nil(c4.persist.hue_rooms[F.group_rids.living_room])
				assert.equal("Garage → Garage (before 1.2); Living Room → (unmapped; Control4 room Living Room matches); "
					.. "Attic (zone) → (unmapped); Downstairs (zone) → (unmapped)", L:room_mappings_text())
				assert.same({}, c4.persist.hue_rooms_auto.how)
				assert.is_true(c4.persist.hue_rooms_auto.seen[F.group_rids.living_room])
				-- What appears after the update is mapped as usual.
				fake.add_room(9, "Upstairs")
				L:on_container(container(F.events.zone_add))
				assert.same({ "Mapped 1 Hue room or zone by name: Upstairs (zone) → Upstairs" }, said)
				-- Map Rooms By Name (a hidden alias) offers the rest on demand.
				assert.equal("Mapped 1: Living Room → Living Room; 2 already mapped (kept); no Control4 room named: "
					.. "Attic (zone), Downstairs (zone)", L:map_rooms_by_name())
				assert.equal("name", c4.persist.hue_rooms_auto.how[F.group_rids.living_room])
			end)

			it("re-points a mapping by name whose Control4 room was deleted to the one room of the name (CR3), never a "
				.. "hand choice", function()
				said_by(resync)
				L:set_room_mapping(F.group_rids.downstairs, GARAGE_ROOM)
				fake.delete_room(GARAGE_ROOM)
				fake.add_room(12, "Garage")
				said = {}
				resync()
				assert.same({ "Re-mapped by name (the Control4 room was deleted): Garage → Garage" }, said)
				assert.equal(12, c4.persist.hue_rooms[F.group_rids.garage].c4_room_id)
				assert.equal(GARAGE_ROOM, c4.persist.hue_rooms[F.group_rids.downstairs].c4_room_id, "a hand choice stays")
				assert.truthy(L:attention():find("; 1 room mapping points at a Control4 room that no longer exists: "
					.. "Downstairs (zone) (Set Room Mapping)", 1, true), L:attention())
				said = {}
				resync()
				assert.same({}, said)
			end)

			it("reads an earlier build's changes safely: a recorded mapping it removed counts as removed, one it made "
				.. "as a hand choice", function()
				said_by(resync)
				-- After a rollback the earlier build removed Garage's mapping and mapped Attic by hand.
				local raw = c4.persist.hue_rooms
				raw[F.group_rids.garage] = nil
				raw[F.group_rids.attic] = { c4_room_id = LIVING_ROOM, c4_room_name = "Living Room", hue_name = "Attic",
					type = "zone" }
				L = new_lights()
				L:load()
				resync()
				-- #469 S4: "(no mapping)" says what it means for the scenes.
				assert.equal("Garage → (no mapping, by hand; its scenes cannot be added); Living Room → Living Room (by "
					.. "name); Attic (zone) → Living Room (before 1.2); Downstairs (zone) → (unmapped)", L:room_mappings_text())
				assert.equal("none", L:mapping_how(F.group_rids.garage))
				assert.equal("earlier", L:mapping_how(F.group_rids.attic))
				assert.is_nil(L:mapping_how(F.group_rids.downstairs))
			end)
		end)

		it("marks a linked light whose device sits in another Control4 room than its Hue room maps to; moves nothing",
			function()
			import_all()
			local lookups = #c4.calls_to("GetDevices")
			assert.same({}, L:room_marks())
			assert.same({ { DeviceIds = "2001,2002,2003" } }, c4.calls_to("GetDevices")[lookups + 1],
				"one lookup, of the lights in mapped Hue rooms")
			fake.move_device(ID.garage, LIVING_ROOM)
			fake.move_device(ID.hallway, GARAGE_ROOM)
			assert.same({
				"(no room): Kitchen Strip → device 2004",
				"Garage: Garage White → device 2001 (in Living Room instead of Garage)",
				"Living Room: Hallway Ambiance → device 2002 (in Garage instead of Living Room)",
				"Living Room: Living Room Lamp → device 2003",
			}, L:list_items())
			assert.equal(0, #c4.calls_to("RenameDevice"))
			assert.equal(LIVING_ROOM, fake.project.devices[ID.garage].room_id, "nothing moved")
			-- A mapped room deleted in Composer.
			fake.add_room(13, "Den")
			L:set_room_mapping(F.group_rids.living_room, 13)
			fake.delete_room(13)
			assert.equal(" (in Garage; mapped room gone)", L:room_marks()[ID.hallway])
			-- A gone light carries no mark; a failed lookup marks nothing.
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			assert.is_nil(L:room_marks()[ID.garage])
			L = new_lights({ project = { devices = function() error("lookup failed") end } })
			L:load()
			resync()
			assert.same({}, L:room_marks())
			-- Without a mapping, no lookup at all.
			L = new_lights()
			L:load()
			resync()
			for _, rid in ipairs({ F.group_rids.garage, F.group_rids.living_room }) do L:set_room_mapping(rid, nil) end
			lookups = #c4.calls_to("GetDevices")
			assert.same({}, L:room_marks())
			assert.equal(lookups, #c4.calls_to("GetDevices"))
		end)

		it("room_audit lists devices whose Control4 room differs from their Hue room's mapping [Q 12]", function()
			assert.equal("No room mappings yet (Set Room Mapping makes one)", L:room_audit())
			import_all()
			assert.equal("All 3 linked lights in mapped Hue rooms are in the rooms their Hue rooms map to", L:room_audit())
			fake.move_device(ID.garage, LIVING_ROOM)
			fake.move_device(ID.hallway, GARAGE_ROOM)
			assert.equal("2 of 3 are not in the room their Hue room maps to: "
				.. "Garage White is in Living Room; Hue says Garage → drag it to Garage in Composer if you want it there; "
				.. "Hallway Ambiance is in Garage; Hue says Living Room → drag it to Living Room in Composer if you want it there",
				L:room_audit())
			assert.same({ { { DeviceIds = "2001,2002,2003" } } }, { c4.calls_to("GetDevices")[#c4.calls_to("GetDevices")] })
			-- Nothing moved, no rename: the audit only reads.
			assert.equal(0, #c4.calls_to("RenameDevice"))
			assert.equal(LIVING_ROOM, fake.project.devices[ID.garage].room_id)
		end)

		it("room_audit audits another module's devices by their group's mapping, after the lights", function()
			import_all()
			c4:AddDevice("hue_light.c4z", LIVING_ROOM, "Bedside Lights", function() end)  -- 2005, a zone light
			L:set_room_mapping(F.group_rids.downstairs, GARAGE_ROOM)
			local extra = {
				{ device_id = 2005, name = "Bedside Lights", group_rid = F.group_rids.downstairs },
				{ device_id = 2005, name = "Twice", group_rid = F.group_rids.downstairs },        -- a duplicate: once
				{ device_id = ID.garage, name = "Garage White", group_rid = F.group_rids.downstairs }, -- a light's: left out
				{ device_id = 2006, name = "Attic Light", group_rid = F.group_rids.attic },        -- unmapped group: left out
				{ device_id = 0, name = "Nobody", group_rid = F.group_rids.downstairs },           -- bad id: left out
				{ device_id = 2007, name = "Vanished", group_rid = F.group_rids.downstairs },      -- not in the project
				"junk",
			}
			assert.equal("1 of 5 are not in the room their Hue room maps to: Bedside Lights is in Living Room; "
				.. "Hue says Downstairs (zone) → drag it to Garage in Composer if you want it there; 1 not found in the project",
				L:room_audit(extra))
			assert.same({ { { DeviceIds = "2001,2002,2003,2005,2007" } } },
				{ c4.calls_to("GetDevices")[#c4.calls_to("GetDevices")] })
			fake.move_device(2005, GARAGE_ROOM)
			assert.equal("All 4 linked lights in mapped Hue rooms are in the rooms their Hue rooms map to",
				L:room_audit({ extra[1] }))
			assert.equal("All 3 linked lights in mapped Hue rooms are in the rooms their Hue rooms map to", L:room_audit())
			-- The project's name wins over the given one, as for a light.
			fake.move_device(2005, LIVING_ROOM)
			assert.equal("1 of 4 are not in the room their Hue room maps to: Bedside Lights is in Living Room; "
				.. "Hue says Downstairs (zone) → drag it to Garage in Composer if you want it there",
				L:room_audit({ { device_id = 2005, name = "Other Name", group_rid = F.group_rids.downstairs } }))
		end)
	end)

	-- #469 (docs/scene-tracking-design.md Part 2): the whole home maps like a
	-- group, for its scenes only (P6); the mapping rows offer what the scene
	-- devices and deleted groups suggest (S4); Set Room Mapping counts the
	-- devices it leaves in other rooms (S5). The scenes module is a stub with
	-- the fields lights.lua reads: registry, group_rid_of, scenes_of_group.
	describe("room mappings and the scenes (#469)", function()
		local NEW_HOME = "0d0d0d0d-0000-4000-8000-0000000home2"

		-- entries: rid → { device_id, state, group_rid }; with_scenes: the group
		-- rids that have scenes on the bridge.
		local function scenes_stub(entries, with_scenes)
			local with = {}
			for _, g in ipairs(with_scenes or {}) do with[g] = true end
			return {
				registry = entries or {},
				group_rid_of = function(self, rid) return self.registry[rid] and self.registry[rid].group_rid end,
				scenes_of_group = function(_, g, smart)
					return (with[g] and not smart) and { { rid = "scene-of-" .. g, group_rid = g } } or {}
				end,
			}
		end

		-- A scene device the dealer has in a Control4 room.
		local function scene_device(room_id)
			local id
			c4:AddDevice("hue_scene.c4z", room_id, "Scene", function(device_id) id = device_id end)
			return id
		end

		local function lookups() return #c4.calls_to("GetDevices") end

		it("P6: maps the whole home for its scenes, lists it only with scenes or a mapping, and removes it", function()
			resync()
			assert.equal(4, #L:picker_hue_rooms(), "no scenes module: no whole-home row")
			local scenes = scenes_stub({}, { F.group_rids.home })
			L = new_lights({ scenes = function() return scenes end })
			L:load()
			resync()
			assert.same({ text = "(whole home) → (unmapped)", value = F.group_rids.home }, L:picker_hue_rooms()[5])
			local items, unmapped = L:room_mapping_items()
			assert.equal("(whole home) → (unmapped)", items[5])
			assert.equal(2, unmapped, "Attic and Downstairs; the whole home is never counted")
			assert.same({ true, "Mapped (whole home) → Living Room" }, { L:set_room_mapping(F.group_rids.home, LIVING_ROOM) })
			assert.same({ c4_room_id = LIVING_ROOM, c4_room_name = "Living Room", hue_name = "(whole home)", type = "room" },
				c4.persist.hue_rooms[F.group_rids.home])
			assert.equal("hand", c4.persist.hue_rooms_auto.how[F.group_rids.home])
			assert.equal("(whole home) → Living Room (by hand)", texts(L:picker_hue_rooms())[5])
			-- A restart and a resync neither re-point nor rename it; mapped, it is
			-- listed without the scenes too, so it can be removed.
			L = new_lights()
			L:load()
			resync()
			assert.equal(LIVING_ROOM, c4.persist.hue_rooms[F.group_rids.home].c4_room_id)
			assert.equal("(whole home)", c4.persist.hue_rooms[F.group_rids.home].hue_name)
			assert.equal("(whole home) → Living Room (by hand)", (L:room_mapping_items())[5])
			-- Its Control4 room deleted: Attention names it as any mapping.
			fake.add_room(13, "Den")
			L:set_room_mapping(F.group_rids.home, 13)
			fake.delete_room(13)
			assert.truthy(L:attention():find("1 room mapping points at a Control4 room that no longer exists: (whole home) "
				.. "(Set Room Mapping)", 1, true), L:attention())
			assert.same({ true, "Removed the mapping for (whole home); it is not mapped by name again" },
				{ L:set_room_mapping(F.group_rids.home, nil) })
			assert.is_nil(c4.persist.hue_rooms[F.group_rids.home])
			assert.equal(4, #L:picker_hue_rooms(), "unmapped, no scenes known: not listed")
			L.ctx.scenes = scenes
			assert.equal("(whole home) → (no mapping, by hand; its scenes cannot be added)", (L:room_mapping_items())[5])
			assert.equal(F.group_rids.home, L:picker_hue_rooms()[5].value)
		end)

		it("P6: a light never reads the whole home's mapping: not by name, not for its room, not for its mark", function()
			resync()
			assert.is_nil(c4.persist.hue_rooms[F.group_rids.home], "never mapped by name")
			assert.is_nil(c4.persist.hue_rooms_auto.seen[F.group_rids.home])
			assert.same({ true, "Mapped (whole home) → Garage" }, { L:set_room_mapping(F.group_rids.home, GARAGE_ROOM) })
			assert.is_nil(L:map_rooms_by_name():find("whole home", 1, true))
			resync()
			assert.equal(GARAGE_ROOM, c4.persist.hue_rooms[F.group_rids.home].c4_room_id, "kept, never re-pointed")
			-- Kitchen Strip is in no Hue room: "(mapped room)" has nothing to go by.
			L:add_light(F.rids.kitchen, nil, done)
			assert.is_false(last_result().ok)
			assert.equal(0, #c4.calls_to("AddDevice"))
			-- Into a room picked, it has no Hue room: no mark and no lookup.
			L:add_light(F.rids.kitchen, LIVING_ROOM, done)
			assert.is_true(last_result().ok)
			local kitchen = L.registry[F.rids.kitchen].device_id
			local before = lookups()
			assert.same({}, L:room_marks())
			assert.equal(before, lookups())
			-- Every light imported: none has the whole home for its Hue room, and
			-- the marks look up the lights of mapped Hue rooms alone.
			L:import_new(done)
			answer_gets()
			for rid, entry in pairs(L.registry) do
				assert.is_true(entry.hue_room_rid ~= F.group_rids.home, rid)
			end
			L:room_marks()
			local ids = c4.calls_to("GetDevices")[lookups()][1].DeviceIds
			assert.is_nil(("," .. ids .. ","):find("," .. kitchen .. ",", 1, true), ids)
		end)

		it("S4/O6: after a bridge reset the new whole home is offered the old one's mapping, never given it", function()
			local scenes = scenes_stub({}, { F.group_rids.home, NEW_HOME })
			L = new_lights({ scenes = scenes })
			resync()
			L:set_room_mapping(F.group_rids.home, GARAGE_ROOM)
			resync({ bridge_home = replace(F.bridge_home, F.group_rids.home, NEW_HOME) })
			local items = L:room_mapping_items()
			assert.equal("(whole home) → (unmapped; the deleted (whole home) was mapped to Garage)", items[5])
			assert.equal("(whole home) (deleted in Hue) → Garage (by hand)", items[6])
			assert.is_nil(c4.persist.hue_rooms[NEW_HOME], "only offered")
		end)

		it("S4: the rows offer where the scene devices sit, a deleted group's mapping, a shared name and a gone "
			.. "room's match; nothing is mapped by them", function()
			fake.add_room(9, " garage ", 4, "Lower")  -- two Control4 rooms named Garage
			fake.add_room(13, "Den")
			local a, b = scene_device(13), scene_device(13)
			local c, d = scene_device(13), scene_device(LIVING_ROOM)
			c4.persist.hue_rooms = { ["old-downstairs"] = { c4_room_id = 13, c4_room_name = "Den", hue_name = "Downstairs",
				type = "zone" } }
			local scenes = scenes_stub({
				s1 = { device_id = a, state = "linked", group_rid = F.group_rids.attic },
				s2 = { device_id = b, state = "gone", group_rid = F.group_rids.attic },
				s3 = { device_id = c, state = "linked", group_rid = F.group_rids.downstairs },
				s4 = { device_id = d, state = "linked", group_rid = F.group_rids.downstairs },
			})
			L = new_lights({ scenes = scenes })
			L:load()
			-- Before this run has read the groups nothing is offered.
			assert.same({ "Downstairs (zone) → Den (before 1.2)" }, (L:room_mapping_items()))
			resync()
			local before = lookups()
			local want = {
				"Garage → (unmapped; 2 Control4 rooms are named Garage)",
				"Living Room → Living Room (by name)",
				"Attic (zone) → (unmapped; its 2 scene devices are in Den)",
				"Downstairs (zone) → (unmapped; the deleted Downstairs (zone) was mapped to Den)",
				"Downstairs (zone) (deleted in Hue) → Den (before 1.2)",
			}
			assert.same(want, (L:room_mapping_items()))
			assert.equal(before + 1, lookups(), "one lookup, of the never-mapped groups' scene devices")
			local asked = {}
			for id in c4.calls_to("GetDevices")[lookups()][1].DeviceIds:gmatch("%d+") do asked[#asked + 1] = tonumber(id) end
			table.sort(asked)
			assert.same({ a, b, c, d }, asked)
			assert.same(want, texts(L:picker_hue_rooms()))
			-- Offers only: nothing is mapped until a Set Room Mapping click.
			for _, rid in ipairs({ F.group_rids.garage, F.group_rids.attic, F.group_rids.downstairs }) do
				assert.is_nil(c4.persist.hue_rooms[rid], rid)
			end
			-- A failed lookup offers no room for the devices.
			local good = L
			L = new_lights({ scenes = scenes, project = { devices = function() error("lookup failed") end } })
			L:load()
			resync()
			assert.equal("Attic (zone) → (unmapped)", (L:room_mapping_items())[3])
			L = good
			-- A hand mapping whose Control4 room was deleted: the room of its old name is offered.
			fake.add_room(14, "Shed")
			assert.same({ true, "Mapped Attic (zone) → Shed; 1 scene device is in another room (its row says where)" },
				{ L:set_room_mapping(F.group_rids.attic, 14) })
			fake.delete_room(14)
			fake.add_room(15, "Shed")
			assert.equal("Attic (zone) → (Control4 room gone; Control4 room Shed matches) (by hand)",
				(L:room_mapping_items())[3])
			assert.equal(14, c4.persist.hue_rooms[F.group_rids.attic].c4_room_id, "only offered")
		end)

		it("S5: Set Room Mapping counts the scene devices and lights it leaves in other rooms, from one lookup", function()
			import_all()
			fake.add_room(13, "Den")
			local den1, den2, living = scene_device(13), scene_device(13), scene_device(LIVING_ROOM)
			local gone = scene_device(LIVING_ROOM)
			L.ctx.scenes = scenes_stub({
				s1 = { device_id = den1, state = "linked", group_rid = F.group_rids.living_room },
				s2 = { device_id = den2, state = "linked", group_rid = F.group_rids.living_room },
				s3 = { device_id = living, state = "linked", group_rid = F.group_rids.living_room },
				s4 = { device_id = gone, state = "gone", group_rid = F.group_rids.living_room },
			})
			local before = lookups()
			assert.same({ true, "Mapped Living Room → Den; 1 scene device and 2 lights are in other rooms (their rows say "
				.. "where)" }, { L:set_room_mapping(F.group_rids.living_room, 13) })
			assert.equal(before + 1, lookups())
			assert.equal(" (in Living Room instead of Den)", L:room_marks()[ID.hallway], "the rows say where")
			assert.same({ true, "Mapped Living Room → Living Room; 2 scene devices are in other rooms (their rows say "
				.. "where)" }, { L:set_room_mapping(F.group_rids.living_room, LIVING_ROOM) })
			assert.same({ true, "Mapped Garage → Living Room; 1 light is in another room (its row says where)" },
				{ L:set_room_mapping(F.group_rids.garage, LIVING_ROOM) })
			before = lookups()
			assert.same({ true, "Mapped Attic (zone) → Den" }, { L:set_room_mapping(F.group_rids.attic, 13) })
			assert.equal(before, lookups(), "nothing of the zone's: no lookup")
			-- A failed lookup counts nothing.
			L.ctx.project.devices = function() error("lookup failed") end
			assert.same({ true, "Mapped Living Room → Den" }, { L:set_room_mapping(F.group_rids.living_room, 13) })
		end)
	end)

	describe("hello", function()
		it("answers hello with CONFIGURE and full STATE for a known light", function()
			import_all()
			c4.sent = {}
			assert.is_true(L:hello(F.rids.kitchen, { device_id = tostring(ID.kitchen) }))
			assert.same({ "HUE_CONFIGURE@2004", "HUE_STATE@2004" }, commands_sent())
			assert.equal("hello", c4.sent[2].params.reason)
			assert.equal("xy", c4.sent[2].params.color_mode)
			assert.is_true(L:hello(F.rids.kitchen), "a hello without a device id is answered too")
		end)

		it("answers a stale rid with the registry's for that device", function()
			import_all()
			c4.sent = {}
			assert.is_true(L:hello("stale-rid", { device_id = tostring(ID.garage) }))
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal(F.rids.garage, c4.sent[1].params.rid)
			assert.is_nil(L.registry["stale-rid"])
		end)

		it("answers with the configuration alone before the first GET", function()
			import_all()
			L = new_lights()
			L:load()
			c4.sent = {}
			assert.is_true(L:hello(F.rids.kitchen))
			assert.same({ "HUE_CONFIGURE@2004" }, commands_sent())
		end)

		it("returns false for an unknown, empty or missing rid without a device", function()
			import_all()
			c4.sent = {}
			assert.is_false(L:hello("not-a-light"))
			assert.is_false(L:hello(""))
			assert.is_false(L:hello(nil))
			assert.is_false(L:hello(nil, { device_id = "2099" }))
			assert.equal(0, #c4.sent)
			assert.equal(4, L:count())
		end)

		it("auto-adopts exactly one bound device carrying a rid the registry lacks [Q 3]", function()
			import_all()
			c4.persist.hue_lights = nil
			L = new_lights()
			L:load()
			resync()
			c4.sent = {}
			assert.is_true(L:hello(F.rids.garage, { device_id = tostring(ID.garage), name = "Garage White",
				model = "Hue white lamp" }))
			local entry = L.registry[F.rids.garage]
			assert.equal(ID.garage, entry.device_id)
			assert.equal("linked", entry.state)
			assert.equal("00:17:88:01:0b:12:34:04-0b", entry.mac_address, "completed from the model")
			assert.equal(T0, entry.created_at)
			assert.equal(ID.garage, c4.persist.hue_lights[F.rids.garage].device_id)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.is_true(saw_log("adopted Garage White (device 2001) from its own persisted rid"))
			assert.equal(0, #c4.calls_to("AddDevice") - 4, "nothing created")
			assert.equal(0, #c4.calls_to("Bind") - 4, "nothing bound")

			-- Not on the bridge yet (before the first GET): the entry comes from the hello.
			L = new_lights()
			c4.persist.hue_lights = nil
			L:load()
			assert.is_true(L:hello(F.rids.hallway, { device_id = tostring(ID.hallway), name = "Hallway Ambiance",
				model = "Hue ambiance lamp" }))
			assert.same({ device_id = ID.hallway, name = "Hallway Ambiance", model = "Hue ambiance lamp", state = "linked",
				created_at = T0 }, L.registry[F.rids.hallway])
			assert.same({ rid = F.rids.hallway, name = "Hallway Ambiance", model = "Hue ambiance lamp", has_color = "false",
				has_cct = "false" }, c4.sent[#c4.sent].params)
		end)

		it("refuses two devices claiming one rid and names both in Attention", function()
			import_all()
			c4.sent = {}
			assert.is_false(L:hello(F.rids.garage, { device_id = tostring(ID.hallway) }))
			assert.equal(0, #c4.sent)
			assert.equal(ID.garage, L:device_for(F.rids.garage), "the holder keeps the rid")
			assert.equal("2 devices claim Hue light Garage White #4: 2001 and 2002 (Forget Device on one of "
				.. "them)", L:attention())
			assert.is_true(saw_log("device 2002 claims Garage White #4, which device 2001 holds"))
			-- Forgetting (or deleting) either device ends the conflict.
			L:forget(ID.hallway)
			assert.equal("4 lights on bridge, 3 imported, 1 new", L:summary())
			assert.equal("1 new light on the bridge: Hallway Ambiance [Living Room] #3 (Import All New or Add From Hue)",
				L:attention())

			-- Two unregistered devices announcing one rid: neither is adopted.
			c4.persist.hue_lights = nil
			L = new_lights()
			L:load()
			resync()
			c4.sent = {}
			assert.is_true(L:hello(F.rids.kitchen, { device_id = tostring(ID.kitchen) }))
			L.registry[F.rids.kitchen] = nil  -- as if the first had not been adopted yet
			L.reg.lights[F.rids.kitchen] = nil
			assert.is_false(L:hello(F.rids.kitchen, { device_id = tostring(ID.living) }))
			assert.is_nil(L.registry[F.rids.kitchen])
			assert.truthy(L:attention():find("2 devices claim Hue light Kitchen Strip #2: 2004 and 2003", 1, true))
		end)

		-- Security review 2026-11-13 D-2 (#485): the rid lands in the light
		-- path of a keyed PUT, /clip/v2/resource/light/<rid>.
		it("adopts no rid that is no resource id, and sets only linked lights", function()
			import_all()
			c4.persist.hue_lights = nil
			L = new_lights()
			L:load()
			resync()
			c4.sent = {}
			for _, rid in ipairs({ "x/../../grouped_light/" .. F.rids.garage, F.rids.garage .. "?x", ("a"):rep(65) }) do
				assert.is_false(L:hello(rid, { device_id = tostring(ID.garage), name = "Garage White" }), rid)
				assert.is_nil(L.registry[rid], rid)
			end
			assert.same({}, commands_sent())
			assert.is_nil(next(c4.persist.hue_lights or {}), "nothing persisted")
			assert.is_true(L:hello(F.rids.garage, { device_id = tostring(ID.garage), name = "Garage White" }))

			assert.equal(ID.garage, L:linked_entry(F.rids.garage).device_id)
			L.reg:set_state(F.rids.garage, "gone")
			assert.same({ nil, "gone" }, { L:linked_entry(F.rids.garage) })
			assert.same({ nil, "unknown" }, { L:linked_entry("not-a-light") })
			assert.same({ nil, "unknown" }, { L:linked_entry(nil) })
		end)

		it("does not adopt an unbound device", function()
			import_all()
			c4:AddDevice("hue_light.c4z", LIVING_ROOM, "Loose", function() end)  -- 2005, never bound
			assert.is_false(L:hello(NEW_BULB, { device_id = "2005" }))
			assert.is_nil(L.registry[NEW_BULB])
			assert.is_true(saw_log("device 2005 announced " .. NEW_BULB .. " but is not bound; not adopted"))
		end)

		it("queues a hello that arrives before load() and answers it from configure_all()", function()
			import_all()
			L = new_lights()
			assert.is_false(L:hello(F.rids.garage, { device_id = tostring(ID.garage) }))
			c4.sent = {}
			L:load()
			assert.equal(4, L:configure_all())
			assert.same({ "HUE_CONFIGURE@2001", "HUE_CONFIGURE@2002", "HUE_CONFIGURE@2004", "HUE_CONFIGURE@2003",
				"HUE_CONFIGURE@2001" }, commands_sent(), "every light, then the queued hello's answer")
			assert.same({ rid = F.rids.hallway, name = "Hallway Ambiance", model = "Hue ambiance lamp",
				has_color = "false", has_cct = "true", mirek_min = "153", mirek_max = "454", min_dim = "0.2",
				hue_room = "Living Room", id_v1 = "/lights/3" }, c4.sent[2].params)
			-- The first resync after that sends state only.
			c4.sent = {}
			resync()
			assert.same({ "HUE_STATE@2001", "HUE_STATE@2002", "HUE_STATE@2004", "HUE_STATE@2003" }, commands_sent())
		end)

		it("gives the command queue limits from the model, or from caps before a GET", function()
			import_all()
			assert.same({ min_dim = 0.2, mirek_min = 153, mirek_max = 500 }, L:limits(F.rids.living))
			assert.same({ min_dim = 5 }, L:limits(F.rids.garage))
			assert.is_nil(L:limits("nope"))
			assert.is_nil(L:limits(nil))
			L = new_lights()
			L:load()
			assert.same({ min_dim = 0.2, mirek_min = 153, mirek_max = 454 }, L:limits(F.rids.hallway))
		end)
	end)

	describe("goodbye and tombstones", function()
		it("tombstones the entry, which Import skips and Add Light re-creates", function()
			import_all()
			now = T0 + 100
			local tomb = L:goodbye({ rid = F.rids.garage, device_id = tostring(ID.garage) })
			assert.same({ name = "Garage White", device_name = "Garage White", deleted_at = T0 + 100 }, tomb)
			assert.is_nil(L.registry[F.rids.garage])
			assert.same(tomb, c4.persist.hue_tombstones[F.rids.garage])
			assert.is_nil(c4.persist.hue_lights[F.rids.garage])
			assert.equal("4 lights on bridge, 3 imported, 0 new, 1 deleted", L:summary())
			assert.equal("None", L:attention(), "a deletion the owner made is not a nag")
			assert.is_true(saw_log("Garage White #4 (device 2001) was deleted in Composer"))
			local date = os.date("%Y-%m-%d", T0 + 100)
			assert.same({ "Garage White [Garage] #4 (deleted from Composer " .. date .. ")" }, texts(L:picker_lights()))

			c4.added = {}
			L:import_new(done)
			answer_gets()
			assert.equal(0, #c4.added)
			assert.same({ ok = true, text = "Added no lights; skipped 1 deleted in Composer (Add From Hue re-creates one): "
				.. "Garage White #4 (deleted " .. date .. ")" }, last_result())

			L:add_light(F.rids.garage, nil, done)
			assert.same({ ok = true, text = "Added Garage White #4 to Garage (device 2005)" }, last_result())
			assert.is_nil(c4.persist.hue_tombstones[F.rids.garage], "Add Light clears the tombstone")
			assert.equal(2005, L:device_for(F.rids.garage))
		end)

		it("finds the entry by device id alone, by rid alone, and ignores strangers", function()
			import_all()
			assert.truthy(L:goodbye({ device_id = tostring(ID.garage) }))
			assert.truthy(L:goodbye({ rid = F.rids.hallway }))
			assert.is_nil(L:goodbye({ rid = F.rids.living, device_id = "999" }), "a rid with another device's id")
			assert.is_nil(L:goodbye({ device_id = "999" }))
			assert.is_nil(L:goodbye({}))
			assert.equal(2, L:count())
		end)

		it("a hello from a tombstoned light's device re-adopts it and clears the tombstone", function()
			import_all()
			L:goodbye({ rid = F.rids.garage, device_id = tostring(ID.garage) })
			assert.is_true(L:hello(F.rids.garage, { device_id = tostring(ID.garage), name = "Garage White" }))
			assert.is_nil(c4.persist.hue_tombstones[F.rids.garage])
			assert.equal(ID.garage, L:device_for(F.rids.garage))
		end)
	end)

	describe("on_binding_changed", function()
		it("marks an entry unbound on binding 1 false and linked again on true", function()
			import_all()
			c4.sent = {}
			now = T0 + 7
			-- Composer unbinds the light; Director then reports it to the bridge.
			c4:Unbind(ID.garage, 1)
			assert.is_true(L:on_binding_changed(1, "HUE_BRIDGE", false, ID.garage))
			local entry = L.registry[F.rids.garage]
			assert.equal("unbound", entry.state)
			assert.equal(T0 + 7, entry.unbound_since)
			assert.equal("unbound", c4.persist.hue_lights[F.rids.garage].state)
			assert.equal("4 lights on bridge, 4 imported, 0 new, 1 unbound", L:summary())
			assert.equal("1 unbound device: Garage White #4 (device 2001) (bind it to this bridge in Composer, or Forget "
				.. "Device)",
				L:attention())
			assert.same({ "Garage White (device 2001, unbound since " .. os.date("%m-%d", T0 + 7) .. ")" },
				texts(L:picker_relink_devices()))
			assert.is_false(L:on_binding_changed(1, "HUE_BRIDGE", false, ID.garage), "idempotent")

			-- The fan-out skips it; configure_all skips it.
			resync()
			assert.equal(0, #sent_to(ID.garage))
			assert.equal(3, L:configure_all())

			-- Bound again: linked, told its configuration and state.
			c4.sent = {}
			c4:Bind(15, 1, ID.garage, 1, "HUE_BRIDGE")
			assert.is_true(L:on_binding_changed(1, "HUE_BRIDGE", true, tostring(ID.garage)))
			assert.equal("linked", L.registry[F.rids.garage].state)
			assert.is_nil(L.registry[F.rids.garage].unbound_since)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
		end)

		it("ignores other bindings, other classes and unknown devices", function()
			import_all()
			assert.is_false(L:on_binding_changed(5001, "LIGHT_V2", false, ID.garage))
			assert.is_false(L:on_binding_changed(1, "OTHER", false, ID.garage))
			assert.is_false(L:on_binding_changed(1, "HUE_BRIDGE", false, 999))
			assert.is_false(L:on_binding_changed(1, "HUE_BRIDGE", true, 999))
			assert.is_false(L:on_binding_changed(1, nil, false, nil))
			assert.equal("linked", L.registry[F.rids.garage].state)
		end)
	end)

	describe("reconcile", function()
		it("marks present-but-unbound devices unbound, tombstones deleted ones, and treats an empty project as unknown",
			function()
			import_all()
			c4:Unbind(ID.garage, 1)
			fake.delete_device(ID.hallway)
			local r = L:reconcile()
			assert.same({ unbound = { F.rids.garage }, relinked = {}, tombstoned = { F.rids.hallway } }, r)
			assert.equal("unbound", c4.persist.hue_lights[F.rids.garage].state)
			assert.is_nil(c4.persist.hue_lights[F.rids.hallway])
			assert.equal("Hallway Ambiance", c4.persist.hue_tombstones[F.rids.hallway].name)
			assert.is_true(saw_log("Hallway Ambiance was deleted in Composer while the bridge was not watching"))

			-- Bound again: relinked, and told its configuration and state.
			c4:Bind(15, 1, ID.garage, 1, "HUE_BRIDGE")
			c4.sent = {}
			assert.same({ F.rids.garage }, L:reconcile().relinked)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())

			-- A project lookup that returns nothing: nothing is tombstoned.
			L.ctx.project.devices = function() return {} end
			c4:Unbind(ID.living, 1)
			fake.delete_device(ID.kitchen)
			r = L:reconcile()
			assert.same({ unbound = { F.rids.kitchen, F.rids.living }, relinked = {}, tombstoned = {} }, r)
			assert.equal(3, L:count())

			-- A failed bound-device lookup changes nothing.
			L.ctx.project.bound = function() error("boom") end
			assert.same({ unbound = {}, relinked = {}, tombstoned = {} }, L:reconcile())
			assert.is_true(saw_log("reconcile skipped: the bound-device lookup failed"))
		end)
	end)

	describe("pickers", function()
		it("picker_lights lists unimported lights with room and number, hints first, deleted last", function()
			assert.same({ { text = "(no lights fetched yet; Diagnostics ▸ Read everything from the bridge "
				.. "now)", value = "" } }, L:picker_lights())
			resync()
			assert.same({ "Garage White [Garage] #4", "Hallway Ambiance [Living Room] #3", "Kitchen Strip #2",
				"Living Room Lamp [Living Room] #1" }, texts(L:picker_lights()))
			assert.same({ F.rids.garage, F.rids.hallway, F.rids.kitchen, F.rids.living }, values(L:picker_lights()))
			import_all()
			assert.same({ { text = "(every light on the bridge is imported)", value = "" } }, L:picker_lights())
			L:goodbye({ rid = F.rids.living, device_id = tostring(ID.living) })
			L:on_container(container(F.events.add))
			assert.same({ "New Bulb #5", "Living Room Lamp [Living Room] #1 (deleted from Composer " .. os.date("%Y-%m-%d", T0)
				.. ")" }, texts(L:picker_lights()))
		end)

		it("replaces commas in Hue names with spaces", function()
			resync({ light = F.light:gsub("Kitchen Strip", "Kitchen, Strip") })
			assert.equal("Kitchen  Strip #2", texts(L:picker_lights())[3])
		end)

		it("picker_rooms lists Floor / Room, disambiguates by id, and starts with the mode's entry", function()
			fake.add_room(9, "Garage", 4, "Upstairs")
			assert.same({
				{ text = "(mapped room)", value = "mapped" },
				{ text = "Main / Garage (8)", value = "8" },
				{ text = "Main / Living Room", value = "7" },
				{ text = "Upstairs / Garage (9)", value = "9" },
			}, L:picker_rooms("add"))
			assert.same({ "(no mapping)", "Main / Garage (8)", "Main / Living Room", "Upstairs / Garage (9)" },
				texts(L:picker_rooms("mapping")))
			assert.equal("none", L:picker_rooms("mapping")[1].value)
			assert.same({ "Main / Garage (8)", "Main / Living Room", "Upstairs / Garage (9)" }, texts(L:picker_rooms()))

			L = new_lights({ project = { rooms = function() return {} end } })
			assert.same({ { text = "(mapped room)", value = "mapped" },
				{ text = "(no rooms found in the project)", value = "" } },
				L:picker_rooms("add"))
			L = new_lights({ project = { hierarchy = function() return {} end } })
			assert.same({ "Garage (8)", "Garage (9)", "Living Room" }, texts(L:picker_rooms()),
				"no floors known: room names alone")
		end)

		it("picker_forget_devices lists every entry with its state", function()
			assert.same({ { text = "(no registered lights)", value = "" } }, L:picker_forget_devices())
			import_all()
			c4:Unbind(ID.kitchen, 1)
			L:on_binding_changed(1, "HUE_BRIDGE", false, ID.kitchen)
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			assert.same({
				{ text = "Garage White #4 (device 2001) gone", value = "2001" },
				{ text = "Hallway Ambiance #3 (device 2002)", value = "2002" },
				{ text = "Kitchen Strip #2 (device 2004) unbound", value = "2004" },
				{ text = "Living Room Lamp #1 (device 2003)", value = "2003" },
			}, L:picker_forget_devices())
			assert.same({ "Garage White (device 2001, gone since " .. os.date("%m-%d", T0) .. ")",
				"Kitchen Strip (device 2004, unbound since " .. os.date("%m-%d", T0) .. ")" },
				texts(L:picker_relink_devices()))
		end)

		it("picker_hue_rooms lists rooms then zones with their mappings", function()
			assert.same({ { text = "(no Hue rooms fetched yet; Diagnostics ▸ Read everything from the bridge "
				.. "now)", value = "" } }, L:picker_hue_rooms())
			resync()
			assert.same({
				{ text = "Garage → Garage (by name)", value = F.group_rids.garage },
				{ text = "Living Room → Living Room (by name)", value = F.group_rids.living_room },
				{ text = "Attic (zone) → (unmapped)", value = F.group_rids.attic },
				{ text = "Downstairs (zone) → (unmapped)", value = F.group_rids.downstairs },
			}, L:picker_hue_rooms())
		end)
	end)

	describe("texts", function()
		it("summary counts before and after the first GET", function()
			assert.equal("0 imported", L:summary())
			import_all()
			L = new_lights()
			L:load()
			assert.equal("4 imported", L:summary())
			resync()
			assert.equal("4 lights on bridge, 4 imported, 0 new", L:summary())
		end)

		it("#325: the row's one wording: imported and new always, missing, unbound and deleted only when not 0, "
			.. "singular and plural", function()
			resync({ light = '{"errors":[],"data":[]}' })
			assert.equal("0 lights on bridge, 0 imported, 0 new", L:summary())
			resync({ light = lights_json({ "garage" }) })
			assert.equal("1 light on bridge, 0 imported, 1 new", L:summary())
			L:add_light(F.rids.garage, GARAGE_ROOM, done)
			assert.equal("Added Garage White #4 to Garage (device 2001)", last_result().text)
			assert.equal("1 light on bridge, 1 imported, 0 new", L:summary())
			resync({ light = lights_json({ "garage", "kitchen" }) })
			assert.equal("2 lights on bridge, 1 imported, 1 new", L:summary())
			-- Deleted in Composer: the deleted count appears, the zero missing and unbound stay out.
			assert.truthy(L:goodbye({ device_id = "2001" }))
			assert.equal("2 lights on bridge, 0 imported, 1 new, 1 deleted", L:summary())
		end)

		it("attention nags about lights offline for more than 24 h [Q 8] and is None otherwise", function()
			import_all()
			assert.equal("None", L:attention())
			now = T0 + lights.OFFLINE_NAG_S - 1
			assert.equal("None", L:attention())
			now = T0 + lights.OFFLINE_NAG_S
			assert.equal("1 light offline for more than 24 h: Garage White #4", L:attention())
			-- Back online: the clock resets.
			L:on_container(container(F.events.connectivity))
			assert.equal("None", L:attention())
			now = now + lights.OFFLINE_NAG_S
			assert.equal("None", L:attention())
		end)
	end)

	describe("load", function()
		it("tolerates an empty or malformed store", function()
			assert.same({}, L:load())
			c4.persist.hue_lights = "garbage"
			assert.same({}, L:load())
			c4.persist.hue_lights = { [F.rids.living] = { device_id = "2004", name = "L", caps = { has_color = "true" } },
				bad = { name = "no id" } }
			L:load()
			assert.equal(2004, L:device_for(F.rids.living))
			assert.is_true(L.registry[F.rids.living].caps.has_color)
			assert.is_nil(L.registry.bad)
			assert.equal(1, L:count())
		end)

		it("upgrades v1 entries in place and keeps v2 fields, with or without a proxy id", function()
			c4.persist.hue_lights = {
				[F.rids.living] = { device_id = 2004, name = "L" },                         -- v1, before proxy_id
				[F.rids.garage] = { device_id = 2001, proxy_id = "2005", name = "G" },      -- v1, string from the store
				[F.rids.kitchen] = { device_id = 2003, proxy_id = "none", name = "K", state = "gone", gone_since = "1761000000",
					mac_address = "00:17:88:01:0b:12:34:02-0b", hue_room = "Kitchen" },     -- v2
			}
			local registry = L:load()
			assert.equal(L.registry, registry, "load() returns the live entries table")
			assert.equal(3, L:count())
			assert.is_nil(L:proxy_for(F.rids.living))
			assert.same({ device_id = 2004, name = "L", state = "linked" }, L:entry(F.rids.living))
			assert.equal(2005, L:proxy_for(F.rids.garage))
			assert.is_nil(L:proxy_for(F.rids.kitchen))
			assert.same({ device_id = 2003, name = "K", state = "gone", gone_since = 1761000000,
				mac_address = "00:17:88:01:0b:12:34:02-0b", hue_room = "Kitchen" }, L:entry(F.rids.kitchen))
			-- The entries table keeps its identity across a reload.
			L:load()
			assert.equal(registry, L.registry)
			-- configure_all sends the persisted room and state.
			L:configure_all()
			local configure = sent_to(2003, "HUE_CONFIGURE")[1].params
			assert.equal("gone", configure.state)
			assert.equal("1761000000", configure.gone_since)
			assert.equal("Kitchen", configure.hue_room)
		end)

		it("uses the real C4 calls when ctx leaves them out", function()
			L = lights.new({ http = http_ctx })
			import_all()
			assert.equal(4, #c4.calls_to("AddDevice"))
			assert.equal(4, #c4.calls_to("Bind"))
			assert.equal(8, #c4.calls_to("SendToDevice"))
			local persisted = {}
			for _, args in ipairs(c4.calls_to("PersistSetValue")) do persisted[args[1]] = true end
			assert.same({ hue_lights = true, hue_rooms = true, hue_tombstones = true, hue_rooms_automapped = true,
				hue_rooms_auto = true }, persisted)
			-- The project calls default to C4 too (the fake records these two).
			assert.same({ { C4iNames = "hue_light.c4z" } }, c4.calls_to("GetDevices")[1])
			assert.same({ "roomdevice.c4i" }, c4.calls_to("GetDevicesByC4iName")[1])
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

		it("is empty before the first GET with nothing registered, and for a bridge without lights", function()
			assert.same({}, L:list_items())
			resync({ light = lights_json({}) })
			assert.same({}, L:list_items())
		end)

		it("lists every light on the bridge as room: light with its state, by room label then name", function()
			resync()
			assert.same({
				"(no room): Kitchen Strip (new)",
				"Garage: Garage White (new)",
				"Living Room: Hallway Ambiance (new)",
				"Living Room: Living Room Lamp (new)",
			}, L:list_items())
			import_all()
			assert.same({
				"(no room): Kitchen Strip → device 2004",
				"Garage: Garage White → device 2001",
				"Living Room: Hallway Ambiance → device 2002",
				"Living Room: Living Room Lamp → device 2003",
			}, L:list_items())
		end)

		it("marks tombstones, missing lights (under the room they were last seen in) and unbound devices", function()
			import_all()
			now = T0 + 100
			L:goodbye({ rid = F.rids.hallway, device_id = tostring(ID.hallway) })
			c4:Unbind(ID.kitchen, 1)
			L:on_binding_changed(1, "HUE_BRIDGE", false, ID.kitchen)
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			assert.same({
				"(no room): Kitchen Strip (unbound; device 2004)",
				"Garage: Garage White (missing; device 2001)",
				"Living Room: Hallway Ambiance" .. deleted(T0 + 100),
				"Living Room: Living Room Lamp → device 2003",
			}, L:list_items())
			assert.equal("3 lights on bridge, 3 imported, 0 new, 1 missing, 1 unbound, 1 deleted", L:summary())
			-- Deleted on the bridge as well: a tombstone without a light is nothing to list.
			resync({ light = lights_json({ "living", "kitchen" }) })
			assert.same({
				"(no room): Kitchen Strip (unbound; device 2004)",
				"Garage: Garage White (missing; device 2001)",
				"Living Room: Living Room Lamp → device 2003",
			}, L:list_items())
		end)

		it("reads the registry alone before the first GET", function()
			import_all()
			L = new_lights()
			L:load()
			assert.is_false(L.synced)
			assert.same({
				"(no room): Kitchen Strip → device 2004",
				"Garage: Garage White → device 2001",
				"Living Room: Hallway Ambiance → device 2002",
				"Living Room: Living Room Lamp → device 2003",
			}, L:list_items())
		end)

		it("turns commas in names and room labels into U+201A so Composer keeps one line per light", function()
			resync({ light = F.light:gsub("Kitchen Strip", "Kitchen, Strip"),
				room = F.room:gsub('"name":"Garage"', '"name":"Gar, age"') })
			local items = L:list_items()
			assert.equal("(no room): Kitchen‚ Strip (new)", items[1])
			assert.equal("Gar‚ age: Garage White (new)", items[2])
			assert.equal(4, #items)
			no_commas(items)
		end)
	end)

	-- docs/review-leftovers-design.md, issue #45 (security review 2026-10-24
	-- finding 5): ids that are not resource ids never reach the caches.
	describe("resource ids (issue #45)", function()
		it("drops a light or device whose id is not a resource id, from a GET and from an add event", function()
			local doc = json.decode(F.light)
			doc.data[1].id = "../config?x=1"
			L:resync(done)
			answer_gets({ light = json.encode(doc) })
			assert.equal(3, L:bridge_count())
			assert.is_nil(L.models["../config?x=1"])
			assert.is_true(saw_log("hue_model: dropped a light item with id \"../config?x=1\": not a resource id"))
			local function add(item)
				return L:on_container({ type = "add", data = { item } })
			end
			assert.equal(0, add({ id = "a/b", type = "light", metadata = { name = "X" } }))
			assert.equal(0, add({ id = { "null" }, type = "light" }))
			assert.equal(3, L:bridge_count())
			assert.equal(0, add({ id = "a b", type = "device", metadata = { name = "X" } }))
			assert.is_nil(L.devices["a b"])
			assert.same({ "Garage White [Garage] #4", "Hallway Ambiance [Living Room] #3", "Kitchen Strip #2" },
				texts(L:picker_lights()))
		end)
	end)

	-- Issue #48 (code analysis 2026-10-22 items 13, 14 and 18).
	describe("hardening (issue #48)", function()
		-- Item 13: Director may not list a device AddDevice has just created
		-- (nor its binding) when the reconcile after the click runs.
		it("the reconcile after an import or Add Light leaves the devices it just created alone (item 13)", function()
			local bound, devices = L.ctx.project.bound, L.ctx.project.devices
			-- An import's devices, all new to Director at once: it lists none of
			-- them yet (another hue_light device makes the project lookup known).
			L.ctx.project.bound = function() return {} end
			L.ctx.project.devices = function() return { [9999] = { deviceName = "Somebody else's" } } end
			L:import_new(done)
			answer_gets()
			assert.truthy(last_result().text:find("^Added 3 new lights"))
			for _, rid in ipairs({ F.rids.garage, F.rids.hallway, F.rids.living }) do
				assert.equal("linked", L.registry[rid].state, "neither unbound nor tombstoned")
			end
			assert.equal(0, L.reg:counts().tombstones)
			assert.is_false(saw_log("was deleted in Composer while the bridge was not watching"))

			-- Add Light, while Director's lists lag behind its AddDevice and Bind.
			local lagging = { [ID.kitchen] = true }
			L.ctx.project.bound = function()
				local out = {}
				for id, name in pairs(bound() or {}) do
					if not lagging[id] then out[id] = name end
				end
				return out
			end
			L.ctx.project.devices = function(filter)
				local out = {}
				for id, info in pairs(devices(filter) or {}) do
					if not lagging[id] then out[id] = info end
				end
				return out
			end
			L:add_light(F.rids.kitchen, LIVING_ROOM, done)
			assert.equal("Added Kitchen Strip #2 to Living Room (device 2004)", last_result().text)
			assert.equal("linked", L.registry[F.rids.kitchen].state)
			assert.is_false(saw_log("Kitchen Strip was deleted in Composer while the bridge was not watching"))
			-- The next reconcile judges it like any other entry (Director still lagging here).
			assert.same({ unbound = {}, relinked = {}, tombstoned = { F.rids.kitchen } }, L:reconcile())
		end)

		-- Item 14: GetBoundConsumerDevices answering nil is unknown.
		it("a bound-device lookup that answers nil unbinds, relabels and tombstones nothing (item 14)", function()
			import_all()
			fake.delete_device(ID.hallway)
			c4.bindings = {}  -- the fake answers nil when nothing is bound, as the SDK documents
			assert.is_nil(C4:GetBoundConsumerDevices(15, 1))
			c4.sent = {}
			assert.same({ unbound = {}, relinked = {}, tombstoned = {} }, L:reconcile())
			for _, rid in ipairs({ F.rids.garage, F.rids.hallway, F.rids.kitchen, F.rids.living }) do
				assert.equal("linked", L.registry[rid].state, rid)
				assert.equal("linked", c4.persist.hue_lights[rid].state)
			end
			assert.equal(0, #c4.sent)
			assert.is_false(saw_log("is not bound to this bridge"))
			assert.is_true(saw_log("lights: reconcile skipped: the bound-device lookup answered no list"))
			assert.equal("4 lights on bridge, 4 imported, 0 new", L:summary())
			-- Link Devices finds nothing to adopt either way and says so as before.
			assert.equal("No devices are bound to this bridge", L:link_devices())

			-- An empty table is a known "nothing bound".
			L.ctx.project.bound = function() return {} end
			assert.same({ unbound = { F.rids.garage, F.rids.kitchen, F.rids.living }, relinked = {},
				tombstoned = { F.rids.hallway } }, L:reconcile())
		end)

		it("a hello is not adopted while the bound-device list is unknown, and says why (item 14)", function()
			import_all()
			c4.persist.hue_lights = nil
			L = new_lights()
			L:load()
			resync()
			L.ctx.project.bound = function() return nil end
			assert.is_false(L:hello(F.rids.garage, { device_id = tostring(ID.garage) }))
			assert.is_nil(L.registry[F.rids.garage])
			assert.is_true(saw_log("device 2001 announced " .. F.rids.garage
				.. ", but the bound-device list is unknown; not adopted"))
			L.ctx.project.bound = function() error("boom") end
			assert.equal("Not linked: the bound-device lookup failed (see the Lua output)", L:link_devices())
		end)

		-- R5: a stale `announced` made false conflicts.
		it("forgets what a device announced when it is re-linked or tombstoned (R5)", function()
			import_all()
			resync({ light = lights_json({ "living", "kitchen", "hallway" }) })
			resync(new_bulb())
			L:hello(F.rids.garage, { device_id = tostring(ID.garage) })
			assert.equal(F.rids.garage, L.announced[ID.garage].rid)
			assert.is_true((L:relink(ID.garage, REPLACED)))
			assert.is_nil(L.announced[ID.garage])
			-- A restored device announcing the old rid is no conflict with device 2001.
			c4:AddDevice("hue_light.c4z", LIVING_ROOM, "Restored", function() end)  -- 2005
			c4:Bind(15, 1, 2005, 1, "HUE_BRIDGE")
			assert.is_true(L:hello(F.rids.garage, { device_id = "2005" }))
			assert.equal(2005, L:device_for(F.rids.garage))
			assert.equal("gone", L.registry[F.rids.garage].state, "its light is not on the bridge")
			assert.is_false(saw_log("both announce"))

			-- Deleted in Composer while the bridge was not watching.
			L:hello(F.rids.hallway, { device_id = tostring(ID.hallway) })
			assert.truthy(L.announced[ID.hallway])
			fake.delete_device(ID.hallway)
			assert.same({ F.rids.hallway }, L:reconcile().tombstoned)
			assert.is_nil(L.announced[ID.hallway])

			-- A goodbye that names the rid alone.
			L:hello(F.rids.kitchen, { device_id = tostring(ID.kitchen) })
			assert.truthy(L:goodbye({ rid = F.rids.kitchen }))
			assert.is_nil(L.announced[ID.kitchen])
		end)

		-- R6: the AddDevice cannot be taken back; the device exists.
		it("registers a light deleted on the bridge while its AddDevice was pending as gone, and tells it (R6)",
			function()
			resync()
			local add_device = L.ctx.add_device
			L.ctx.add_device = function(driver, room_id, name, cb)
				-- The Hue app deletes the light while Composer creates the device.
				L:on_container({ type = "delete", data = { { id = F.rids.kitchen, type = "light" } } })
				return add_device(driver, room_id, name, cb)
			end
			c4.sent = {}
			L:add_light(F.rids.kitchen, LIVING_ROOM, done)
			assert.same({ ok = true, text = "Added Kitchen Strip #2 to Living Room (device 2001)" }, last_result())
			local entry = L.registry[F.rids.kitchen]
			assert.equal(2001, entry.device_id)
			assert.equal("gone", entry.state)
			assert.equal(T0, entry.gone_since)
			assert.equal("gone", c4.persist.hue_lights[F.rids.kitchen].state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
			assert.equal("Kitchen Strip", c4.sent[1].params.name)
			assert.same({ rid = F.rids.kitchen, online = "false", reason = "resync" }, c4.sent[2].params)
			assert.is_true(saw_log("Kitchen Strip #2 (device 2001) was deleted on the bridge while its device was being "
				.. "added; marked gone (Link or Forget Device)"))
			assert.equal("3 lights on bridge, 1 imported, 3 new, 1 missing", L:summary())
			-- Its hello is answered with the gone configuration.
			c4.sent = {}
			assert.is_true(L:hello(nil, { device_id = "2001" }))
			assert.same({ "HUE_CONFIGURE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
		end)

		it("marks a linked entry whose light a synced run lacks gone when its device says hello (R6)", function()
			import_all()
			L.models[F.rids.kitchen] = nil  -- registered linked, the light gone: what R6 leaves behind
			c4.sent = {}
			assert.is_true(L:hello(F.rids.kitchen, { device_id = tostring(ID.kitchen) }))
			assert.equal("gone", L.registry[F.rids.kitchen].state)
			assert.same({ "HUE_CONFIGURE@2004", "HUE_STATE@2004" }, commands_sent())
			assert.same({ rid = F.rids.kitchen, online = "false", reason = "hello" }, c4.sent[2].params)
			assert.is_true(saw_log("Kitchen Strip #2 (device 2004) is no longer on the bridge; marked gone"))
			-- Gone already: the next hello is an ordinary one.
			c4.sent = {}
			assert.is_true(L:hello(F.rids.kitchen, { device_id = tostring(ID.kitchen) }))
			assert.same({ "HUE_CONFIGURE@2004" }, commands_sent())
		end)

		it("marks gone at its hello a device bound again after its light left the bridge", function()
			import_all()
			L:on_binding_changed(1, "HUE_BRIDGE", false, ID.garage)
			assert.equal(0, L:on_container({ type = "delete", data = { { id = F.rids.garage, type = "light" } } }),
				"an unbound device hears nothing")
			assert.equal("unbound", L.registry[F.rids.garage].state)
			L:on_binding_changed(1, "HUE_BRIDGE", true, ID.garage)
			assert.equal("linked", L.registry[F.rids.garage].state)
			c4.sent = {}
			assert.is_true(L:hello(F.rids.garage, { device_id = tostring(ID.garage) }))  -- the light's own hello on binding
			assert.equal("gone", L.registry[F.rids.garage].state)
			assert.same({ "HUE_CONFIGURE@2001", "HUE_STATE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
		end)

		-- R9: lights.ENTRY_FIELDS is the schema; anything else goes at load.
		it("drops the persisted entry fields this build no longer has at load (R9)", function()
			c4.persist.hue_lights = { [F.rids.living] = { device_id = 2003, name = "L", model = "LCA001", hue_room = "Kitchen",
				mac_address = "m", room_name = "Old", c4_room = 7, caps = { has_color = true } } }
			L:load()
			assert.same({ device_id = 2003, name = "L", model = "LCA001", hue_room = "Kitchen", mac_address = "m",
				caps = { has_color = true, has_cct = false }, state = "linked" }, L:entry(F.rids.living))
			assert.is_true(saw_log(F.rids.living .. ": dropped c4_room, room_name, which this build no longer keeps"))
			L:save()
			assert.is_nil(c4.persist.hue_lights[F.rids.living].room_name)
		end)

		-- R11: SendToDevice delivers strings; anything else is a misbehaving driver.
		it("takes a hello's name and model only when they are strings (R11)", function()
			c4:AddDevice("hue_light.c4z", LIVING_ROOM, "Hallway", function() end)  -- 2001
			c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
			L:load()
			assert.is_true(L:hello(F.rids.hallway, { device_id = "2001", name = { "junk" }, model = 7 }))
			assert.same({ device_id = 2001, state = "linked", created_at = T0 }, L.registry[F.rids.hallway])
			assert.same({ rid = F.rids.hallway }, L.announced[2001])
			assert.same({ rid = F.rids.hallway, has_color = "false", has_cct = "false" }, c4.sent[#c4.sent].params)
			assert.equal("None", L:attention())
			assert.same({ "? #" .. F.rids.hallway:sub(1, 8) .. " (device 2001)" }, texts(L:picker_forget_devices()))
		end)

		it("keeps at most 200 hellos before load() and drops the rest with a warning", function()
			for i = 1, 203 do
				L:hello(nil, { device_id = tostring(3000 + i) })
			end
			assert.equal(lights.EARLY_HELLOS_MAX, #L.early_hellos)
			assert.equal(200, lights.EARLY_HELLOS_MAX)
			assert.is_true(saw_log("HUE_HELLO from device 3201 before the registry was loaded: dropped (200 waiting)"))
			assert.is_true(saw_log("HUE_HELLO from device 3203 before the registry was loaded: dropped (200 waiting)"))
			assert.equal(3001, tonumber(L.early_hellos[1].params.device_id), "the first ones are kept")
		end)
	end)

	-- Issue #47 F2 (lights half; docs/reviews/diff-review-2026-10-24.md row 2(b)).
	describe("pending resyncs (issue #47)", function()
		it("runs one more resync for every request that waited and calls each done once", function()
			import_all()
			local got = {}
			L:resync(function(ok) got[#got + 1] = "first " .. tostring(ok) end)
			L:resync(function(ok) got[#got + 1] = "second " .. tostring(ok) end)
			L:resync(function() error("a broken done") end)
			L:resync(function(ok, _, sent) got[#got + 1] = "fourth " .. tostring(ok) .. " " .. tostring(sent) end)
			answer_gets()
			assert.same({ "first true" }, got)
			answer_gets()
			assert.same({ "first true", "second true", "fourth true 4" }, got, "each once, a failing one in between")
			assert.is_true(saw_log("lights: resync done failed: "))
			assert.equal(18, #c4.transfers, "the import's six GETs, then two resyncs: one for the three that waited")
			assert.is_nil(L.resync_pending)
		end)
	end)

	-- Issue #50 R6 (docs/reviews/efficiency-2026-10-24.md): the texts count
	-- new lights without sorting them; Attention sorts only to name them.
	describe("refresh cost (issue #50)", function()
		it("summary counts the new lights without sorting; attention sorts only when there are some", function()
			resync()
			local sorted = 0
			local unimported = L.unimported_models
			L.unimported_models = function(...)
				sorted = sorted + 1
				return unimported(...)
			end
			assert.equal("4 lights on bridge, 0 imported, 4 new", L:summary())
			assert.equal(0, sorted)
			assert.truthy(L:attention():find("^4 new lights on the bridge: Garage White %[Garage%] #4, "))
			assert.equal(1, sorted)
			L.unimported_models = nil
			import_all()
			L.unimported_models = function(...)
				sorted = sorted + 1
				return unimported(...)
			end
			sorted = 0
			assert.equal("None", L:attention())
			assert.equal(0, sorted)
			assert.equal(0, L:new_count())
		end)
	end)
end)
