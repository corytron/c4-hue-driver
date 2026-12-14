local json = require("dkjson")
local fake = require("helpers.fake_c4")
local log = require("common.log")
local F = require("fixtures.hue_resources")

-- Rooms of the fake project: the default Living Room (7) and a Garage (8);
-- the Hue rooms Living Room and Garage are mapped to them, the Downstairs
-- zone is not (specs map it when they need to).
local LIVING_ROOM, GARAGE_ROOM = 7, 8

-- A sixth scene in the Attic zone, which has no grouped_light (the fixture's
-- empty zone), for the OFF-without-a-PUT case.
local ATTIC_RID = "5e4d3c2b-0000-4000-8000-00000000s0aa"
local ATTIC_ITEM = '{"id":"' .. ATTIC_RID .. '","id_v1":"/scenes/AtTiC0000000Dust","actions":[],'
	.. '"metadata":{"name":"Dusty"},"group":{"rid":"' .. F.group_rids.attic .. '","rtype":"zone"},'
	.. '"speed":0.5,"auto_dynamic":false,"status":{"active":"inactive"},"type":"scene"}'

local T0 = 1761000000

-- #613: bridge/session.lua (docs/syncbox-restore-design.md 5.13) gives the
-- scene trail the "#613" specs below read. While it is not in the checkout,
-- or with SCENES_SESSION_STUB=1 in the environment, they run against this
-- stub of trail_new, written from 5.13's interface: trail:open(rec),
-- trail:close(scene_rid, to_s), trail:as_of(t_s) (the record with `from` at
-- or before t and `to` nil or after it; the latest such), trail:prune(now_s)
-- (at most TRAIL_MAX records). The real module is used when it is there.
local SESSION_FILE = "src/hue_bridge/bridge/session.lua"
local function session_in_checkout()
	local f = io.open(SESSION_FILE, "r")
	if f then
		f:close()
		return true
	end
	return false
end
local SESSION_STUB = os.getenv("SCENES_SESSION_STUB") == "1" or not session_in_checkout()

local function session_stub()
	local M = { TRAIL_MAX = 4 }
	function M.trail_new()
		local trail = { recs = {} }
		function trail.open(self, rec)
			local copy = {}
			for k, v in pairs(rec) do copy[k] = v end
			self.recs[#self.recs + 1] = copy
		end
		function trail.close(self, scene, to)
			for i = #self.recs, 1, -1 do
				local r = self.recs[i]
				if r.scene == scene and r.to == nil then
					r.to = to
					return
				end
			end
		end
		function trail.as_of(self, at)
			local best
			for _, r in ipairs(self.recs) do
				if r.from <= at and (r.to == nil or r.to > at) and (best == nil or r.from >= best.from) then
					best = r
				end
			end
			return best
		end
		function trail.prune(self)
			while #self.recs > M.TRAIL_MAX do
				table.remove(self.recs, 1)
			end
		end
		return trail
	end
	return M
end

-- GET /grouped_light bodies: the default answer knows no group's on/off or
-- level (so resyncs send no HUE_SCENE_GROUP); grouped_lights({ living_room =
-- true }) lists the named groups' grouped_lights with on.on and
-- dimming.brightness 50.0, or levels[key] (false: no dimming block).
local NO_GROUPED_LIGHTS = '{"errors":[],"data":[]}'
local function grouped_lights(on_by_key, levels)
	levels = levels or {}
	local items = {}
	for _, key in ipairs({ "garage", "living_room", "downstairs", "home" }) do
		if on_by_key[key] ~= nil then
			local level = levels[key]
			if level == nil then level = "50.0" end
			items[#items + 1] = '{"id":"' .. F.grouped_light_rids[key] .. '","on":{"on":' .. tostring(on_by_key[key])
				.. '}' .. (level and (',"dimming":{"brightness":' .. tostring(level) .. '}') or '')
				.. ',"type":"grouped_light"}'
		end
	end
	return '{"errors":[],"data":[' .. table.concat(items, ",") .. ']}'
end

-- A one-item event container for a grouped_light's on/off (nil: no on
-- block) and, when given, its dimming.brightness.
local function grouped_light_event(key, on, level)
	local blocks = {}
	if on ~= nil then blocks[#blocks + 1] = '"on":{"on":' .. tostring(on) .. '}' end
	if level ~= nil then blocks[#blocks + 1] = '"dimming":{"brightness":' .. tostring(level) .. '}' end
	blocks[#blocks + 1] = '"type":"grouped_light"'
	return '[{"creationtime":"2026-10-23T18:00:00Z","id":"9de116fc-00f0-4a2b-8c3d-0000000000f0","type":"update",'
		.. '"data":[{"id":"' .. F.grouped_light_rids[key] .. '",' .. table.concat(blocks, ",") .. '}]}]'
end

describe("bridge.scenes", function()
	local scenes, lights, http, c4, L, S, results, logged, now, offs, dims, sets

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

	local function done(ok, text)
		table.insert(results, { ok = ok, text = text })
	end

	local function last_result()
		return results[#results] or {}
	end

	local function decode_data(text)
		return json.decode(text).data
	end

	-- The lights' group cache and room mappings, filled without HTTP.
	local function new_lights()
		local l = lights.new({ http = http_ctx, now = function() return now end })
		l:absorb({ room = decode_data(F.room), zone = decode_data(F.zone), bridge_home = decode_data(F.bridge_home) })
		l.reg:set_room_mapping(F.group_rids.living_room, { c4_room_id = LIVING_ROOM, c4_room_name = "Living Room",
			hue_name = "Living Room", type = "room" })
		l.reg:set_room_mapping(F.group_rids.garage, { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage",
			hue_name = "Garage", type = "room" })
		return l
	end

	local function new_scenes(extra)
		local ctx = { http = http_ctx, now = function() return now end, lights = L,
			group_off = function(rid) offs[#offs + 1] = rid; return true end,
			group_dim = function(rid, body) dims[#dims + 1] = { rid = rid, body = body }; return true end,
			group_set = function(rid, fields) sets[#sets + 1] = { rid = rid, fields = fields }; return true end }
		for k, v in pairs(extra or {}) do ctx[k] = v end
		return scenes.new(ctx)
	end

	-- The scene fixture with the Attic scene appended, or with overrides.
	local function scene_body(opts)
		opts = opts or {}
		local body = opts.body or F.scene
		if opts.attic then
			body = body:gsub("%]}$", "," .. ATTIC_ITEM .. "]}")
		end
		return body
	end

	-- Answer the three serial GETs: /scene, /smart_scene, then /grouped_light.
	local function answer_gets(opts)
		opts = opts or {}
		local t = c4.last_transfer()
		assert.truthy(t, "expected a GET for scene")
		assert.equal("GET", t.method)
		assert.equal("https://192.0.2.10/clip/v2/resource/scene", t.url)
		t:respond(opts.scene_code or 200, scene_body(opts))
		if opts.scene_code and opts.scene_code ~= 200 then
			return
		end
		local t2 = c4.last_transfer()
		assert.equal("https://192.0.2.10/clip/v2/resource/smart_scene", t2.url)
		t2:respond(opts.smart_code or 200, opts.smart or F.smart_scene)
		local t3 = c4.last_transfer()
		assert.equal("https://192.0.2.10/clip/v2/resource/grouped_light", t3.url)
		t3:respond(opts.grouped_code or 200, opts.grouped or NO_GROUPED_LIGHTS)
	end

	local function resync(opts)
		S:resync(done)
		answer_gets(opts)
	end

	-- Answer the oldest unanswered GET of /clip/v2/resource/<kind> with
	-- `body`, whichever module asked (the lights' and the scenes' GETs
	-- interleave when both resync).
	local function answer(kind, body)
		local url = "https://192.0.2.10/clip/v2/resource/" .. kind
		for _, t in ipairs(c4.transfers) do
			if t.method == "GET" and t.url == url and #t.responses == 0 then
				t:respond(200, body)
				return t
			end
		end
		error("no GET of " .. kind .. " is waiting")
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

	-- The text a picker shows for one value, or nil when it is not listed.
	local function text_of(list, value)
		for _, item in ipairs(list) do
			if item.value == value then return item.text end
		end
		return nil
	end

	local function container(text)
		return C4:JsonDecode(text)[1]
	end

	-- Plain-text replacement: rids contain "-", a pattern quantifier.
	local function replace(text, from, to)
		local escaped = from:gsub("%W", "%%%0")
		return (text:gsub(escaped, (to:gsub("%%", "%%%%"))))
	end

	-- Resync, then Add Scene for Relax (device 2001, Living Room).
	local function add_relax(opts)
		resync(opts)
		S:add_scene(F.scene_rids.relax, nil, done)
		return 2001
	end

	-- #469 (docs/scene-tracking-design.md Part 2): a scene goes only into the
	-- Control4 room its Hue room or zone maps to. The specs that put a
	-- Downstairs scene into a room map the zone there first (the Garage
	-- unless named); until 1.6 an explicit Room took it without a mapping.
	local function map_downstairs(room_id, room_name)
		L.reg:set_room_mapping(F.group_rids.downstairs, { c4_room_id = room_id or GARAGE_ROOM,
			c4_room_name = room_name or "Garage", hue_name = "Downstairs", type = "zone" })
	end

	-- scenes.RECALL_WINDOW_MS pass: every scene's recall window ends, and a
	-- recall that waited in one goes now (the fake's timers are those windows
	-- alone here). Before #47 F9 each recall was a PUT of its own at once.
	local function window_ends()
		c4.fire_timers()
	end

	before_each(function()
		logged = {}
		log.sink = function(line) table.insert(logged, line) end
		log.set_debug(true)
		now = T0
		c4 = fake.install_c4()
		fake.add_room(GARAGE_ROOM, "Garage")
		for _, m in ipairs({ "bridge.http", "bridge.hue_model", "bridge.registry", "bridge.groups", "bridge.lights",
			"bridge.scenes" }) do
			package.loaded[m] = nil
		end
		http = require("bridge.http")
		lights = require("bridge.lights")
		scenes = require("bridge.scenes")
		results = {}
		offs = {}
		dims = {}
		sets = {}
		L = new_lights()
		S = new_scenes()
	end)

	after_each(function()
		log.set_debug(false)
	end)

	describe("new", function()
		it("requires http and persists under the scene keys", function()
			assert.has_error(function() scenes.new({}) end)
			assert.same({ lights = "hue_scenes", tombstones = "hue_scene_tombstones", rooms = false }, S.reg.keys)
			assert.equal("0 imported", S:summary())
			assert.equal(0, S:count())
			assert.equal("None", S:attention())
			assert.same({}, S:attention_items())
		end)
	end)

	describe("resync", function()
		it("GETs /scene, /smart_scene and /grouped_light with the key, caches scenes and time-based scenes", function()
			S:resync(done)
			assert.equal(1, #c4.transfers)
			assert.equal("k", c4.transfers[1].headers["hue-application-key"])
			c4.transfers[1]:respond(200, F.scene)
			assert.equal(2, #c4.transfers)
			c4.transfers[2]:respond(200, F.smart_scene)
			assert.equal(3, #c4.transfers)
			assert.is_nil(last_result().ok, "done waits for the grouped_light GET")
			assert.equal("k", c4.transfers[3].headers["hue-application-key"])
			c4.transfers[3]:respond(200, grouped_lights({ living_room = true, garage = false }))
			assert.same({ ok = true, text = nil }, last_result())
			assert.equal(5, S:bridge_count())
			assert.equal(1, S:smart_count())
			assert.equal("Golden hours", S:smart_scene(F.smart_scene_rid).name)
			assert.equal("5 scenes + 1 time-based on bridge, 0 imported, 6 new", S:summary())
			assert.equal(0, #c4.sent, "nothing registered, nothing told")
			local relax = S:scene(F.scene_rids.relax)
			assert.equal("Relax", relax.name)
			assert.equal(F.group_rids.living_room, relax.group_rid)
			assert.equal("inactive", relax.active)
			assert.equal("static", S:scene(F.scene_rids.nightlight).active)
			assert.is_true(S:scene(F.scene_rids.savanna).auto_dynamic)
			assert.is_nil(relax.actions, "the catalogue is compact")
			assert.is_true(saw_log("5 scenes and 1 time-based scenes cached"))
			assert.same({ [F.grouped_light_rids.living_room] = true, [F.grouped_light_rids.garage] = false }, S.group_on)
			assert.same({ [F.grouped_light_rids.living_room] = 50, [F.grouped_light_rids.garage] = 50 }, S.group_level)
		end)

		it("fails on a failed /scene GET and survives a failed /smart_scene GET", function()
			resync({ scene_code = 500 })
			assert.is_false(last_result().ok)
			assert.equal("GET /clip/v2/resource/scene: HTTP 500", last_result().text)
			assert.is_false(S.synced)
			resync({ smart_code = 503 })
			assert.is_true(last_result().ok)
			assert.equal(0, S:smart_count())
			assert.is_false(S.smart_synced)
			assert.equal("5 scenes + ? time-based on bridge, 0 imported, 5 new", S:summary(),
				"no /smart_scene GET has succeeded yet")
			assert.is_true(saw_log("GET /clip/v2/resource/smart_scene: HTTP 503; kept the 0 time-based scenes known before"))
			assert.equal(5, S:bridge_count())
		end)

		it("survives a failed /grouped_light GET, which leaves the groups' on/off unknown", function()
			resync({ grouped = grouped_lights({ living_room = true }) })
			assert.is_true(S.group_on[F.grouped_light_rids.living_room])
			resync({ grouped_code = 503 })
			assert.is_true(last_result().ok)
			assert.same({}, S.group_on)
			assert.same({}, S.group_level)
			assert.is_true(saw_log("group on/off and level unknown"))
			assert.equal(5, S:bridge_count())
		end)

		it("hands the grouped_light items to its done callback, nil when that GET failed", function()
			local got = "unset"
			S:resync(function(_, _, _, grouped) got = grouped end)
			answer_gets({ grouped = grouped_lights({ living_room = true, garage = false }) })
			assert.equal("table", type(got))
			assert.equal(2, #got)
			assert.equal(F.grouped_light_rids.garage, got[1].id)
			assert.is_true(got[2].on.on)
			S:resync(function(_, _, _, grouped) got = grouped end)
			answer_gets({ grouped_code = 503 })
			assert.is_nil(got)
		end)

		-- #47 F2: until 2026-10-25 the latest waiting done replaced the others.
		it("runs a resync requested during a resync once more afterwards, answering every caller that waited once", function()
			S:resync(function() done(true, "first") end)
			S:resync(function() done(true, "second") end)
			S:resync(function() done(true, "third") end)
			answer_gets()
			assert.same({ "first" }, texts(results))
			assert.equal(4, #c4.transfers, "the pending resync started")
			answer_gets()
			assert.same({ "first", "second", "third" }, texts(results))
			assert.equal(6, #c4.transfers, "one resync for the two that waited")
		end)

		it("answers a connect's chain and a Refresh Scenes that waited for a running resync, once each, with the "
			.. "catalogue they waited for (#47 F2)", function()
			-- A Refresh Scenes runs when the stream connects.
			S:resync(function(ok) done(ok, "refresh 1") end)
			-- driver.lua's on_connected: the lights' resync, then the scenes';
			-- the chain goes on from the scenes' done (the zone lights' resync,
			-- then the rows), which must not be lost.
			local chain, rows, handed = {}, nil, nil
			L:resync(function(ok)
				chain[#chain + 1] = "lights " .. tostring(ok)
				S:resync(function(sok, _, _, grouped)
					chain[#chain + 1] = "scenes " .. tostring(sok)
					rows, handed = S:list_items(), grouped
				end)
			end)
			for _, kind in ipairs({ "light", "device", "zigbee_connectivity", "room", "zone", "bridge_home" }) do
				answer(kind, F[kind])
			end
			assert.same({ "lights true" }, chain, "the scenes' resync waits for the one running")
			-- Refresh Scenes clicked again before the running resync ends.
			S:resync(function(ok) done(ok, "refresh 2") end)
			answer("scene", F.scene)
			answer("smart_scene", F.smart_scene)
			answer("grouped_light", NO_GROUPED_LIGHTS)
			assert.same({ "refresh 1" }, texts(results))
			assert.same({ "lights true" }, chain)
			-- One more resync answers both that waited, with a scene added in Hue meanwhile.
			local body = json.decode(F.scene)
			body.data[#body.data + 1] = json.decode(F.events.scene_added)[1].data[1]
			answer("scene", json.encode(body))
			answer("smart_scene", F.smart_scene)
			answer("grouped_light", grouped_lights({ living_room = true }))
			assert.same({ "lights true", "scenes true" }, chain, "the connect's chain went on, once")
			assert.equal(F.grouped_light_rids.living_room, handed[1].id, "with the grouped_light items for the zone lights")
			assert.same({ "refresh 1", "refresh 2" }, texts(results))
			assert.equal(6, S:bridge_count())
			assert.same(S:list_items(), rows, "the rows the chain refreshed show the catalogue it waited for")
			local listed = false
			for _, row in ipairs(rows) do
				listed = listed or row == "Living Room: Read"
			end
			assert.is_true(listed, "the scene added meanwhile is on the Scenes list")
			assert.equal(3 + 6 + 3, #c4.transfers, "the running resync, the lights', and one more for the two that waited")
		end)

		it("refuses actions while resyncing", function()
			S:resync(done)
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.equal("Busy: resyncing scenes; try again in a moment", last_result().text)
			assert.same({ false, "Busy: resyncing scenes; try again in a moment" }, { S:relink(2001, F.scene_rids.relax) })
			assert.equal("Busy: resyncing scenes; try again in a moment", S:link_devices())
		end)
	end)

	describe("add_scene", function()
		it("refuses without a scene, an unknown scene, and a scene already imported", function()
			S:add_scene("", nil, done)
			assert.same({ ok = false, text = "Not added: pick a scene first" }, last_result())
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.equal("Not added: scene " .. F.scene_rids.relax .. " is not on the bridge (Diagnostics ▸ Read everything "
				.. "from the bridge now, then try again)",
				last_result().text)
			add_relax()
			assert.equal(1, #c4.added)
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.same({ ok = false, text = "Not added: Relax is already imported (device 2001)" }, last_result())
			assert.equal(1, #c4.added)
		end)

		it("creates a room scene in its mapped room: AddDevice, Bind, registry, save, CONFIGURE + STATE", function()
			add_relax()
			assert.same({ ok = true, text = "Added Relax to Living Room (device 2001)" }, last_result())
			assert.same({ { id = 2001, driver = "hue_scene.c4z", room = LIVING_ROOM, name = "Relax" } }, c4.added)
			assert.same({ { provider = 15, provider_binding = 1, consumer = 2001, consumer_binding = 1, class = "HUE_BRIDGE" } },
				c4.bindings)
			local entry = S:entry(F.scene_rids.relax)
			assert.equal(2001, entry.device_id)
			assert.equal("Relax", entry.name)
			assert.equal(F.group_rids.living_room, entry.group_rid)
			assert.equal("room", entry.group_type)
			assert.equal("Living Room", entry.group_name)
			assert.equal(F.scene_id_v1.relax, entry.id_v1)
			assert.is_false(entry.auto_dynamic)
			assert.equal("linked", entry.state)
			assert.equal(LIVING_ROOM, entry.created_room_id)
			assert.equal(T0, entry.created_at)
			assert.equal(2001, c4.persist.hue_scenes[F.scene_rids.relax].device_id)
			assert.is_nil(c4.persist.hue_lights, "the lights' key is untouched")
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.same({ rid = F.scene_rids.relax, name = "Relax", group_name = "Living Room", group_type = "room",
				id_v1 = F.scene_id_v1.relax, auto_dynamic = "false", state = "linked", kind = "scene" }, c4.sent[1].params)
			assert.same({ rid = F.scene_rids.relax, active = "inactive", reason = "resync" }, c4.sent[2].params)
			assert.is_nil(entry.kind, "an ordinary scene's entry has no kind")
			assert.equal("5 scenes + 1 time-based on bridge, 1 imported, 5 new", S:summary())
			assert.equal(F.scene_rids.relax, (S.reg:by_device(2001)))
			assert.is_true(saw_log("scenes: Added Relax to Living Room (device 2001)"))
		end)

		-- #469: the room given is taken when it is the mapped room (any room was
		-- taken before).
		it("names a zone scene '<Zone> <Scene>' and takes the room given when it is the mapped one; a dynamic scene "
			.. "says so", function()
			resync()
			map_downstairs()
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			assert.same({ ok = true, text = "Added Nightlight to Garage (device 2001)" }, last_result())
			assert.equal("Downstairs Nightlight", c4.added[1].name)
			assert.equal(GARAGE_ROOM, c4.added[1].room)
			assert.equal("zone", S:entry(F.scene_rids.nightlight).group_type)
			assert.same({ rid = F.scene_rids.nightlight, active = "static", reason = "resync" }, c4.sent[2].params)
			assert.equal("Downstairs", c4.sent[1].params.group_name)
			S:add_scene(F.scene_rids.savanna, nil, done)
			assert.equal("Added Savanna sunset to Living Room (device 2002)", last_result().text)
			assert.equal("true", sent_to(2002, "HUE_SCENE_CONFIGURE")[1].params.auto_dynamic)
			assert.is_true(S:entry(F.scene_rids.savanna).auto_dynamic)
		end)

		-- #469 P1, P4: until 1.6 a room picked took a scene of an unmapped group,
		-- and the texts pointed at "pick a room".
		it("refuses a scene whose Hue room is unmapped whatever the room picked, one mapped to a room that is gone, "
			.. "and a room that is gone", function()
			resync()
			local p1 = "Not added: Hue zone Downstairs is not mapped to a Control4 room; map it with Set Room Mapping "
				.. "(Hue Room Downstairs (zone), a Control4 room of your choice), then add again"
			S:add_scene(F.scene_rids.nightlight, nil, done)
			assert.same({ ok = false, text = p1 }, last_result())
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			assert.same({ ok = false, text = p1 }, last_result(), "a room picked does not place it")
			assert.equal(0, #c4.added)
			L.reg:set_room_mapping(F.group_rids.downstairs, { c4_room_id = 99, c4_room_name = "Cellar", hue_name = "Downstairs",
				type = "zone" })
			S:add_scene(F.scene_rids.nightlight, nil, done)
			assert.equal("Not added: Hue zone Downstairs maps to a Control4 room that no longer exists; map it again with "
				.. "Set Room Mapping, then add again", last_result().text)
			map_downstairs()
			S:add_scene(F.scene_rids.nightlight, "99", done)
			assert.same({ ok = false, text = "Not added: Control4 room 99 no longer exists" }, last_result())
			assert.equal(0, #c4.added)
		end)

		it("reports an AddDevice failure", function()
			resync()
			c4.AddDevice = function(_, _, _, _, cb) cb(0, nil) end
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.same({ ok = false, text = "Not added: AddDevice failed for Relax (see the Lua output)" }, last_result())
			assert.equal(0, S:count())
			assert.is_true(saw_log("AddDevice failed for Relax"))
		end)

		it("binds the protocol id and keeps the proxy id from the OS 3.4.2 callback info", function()
			resync()
			S = new_scenes({ add_device = function(driver, room_id, name, cb)
				C4:AddDevice(driver, room_id, name, function(id)
					cb(id, { Name = "devices", ChildNodes = {
						{ Name = "protocol", Value = tostring(id) }, { Name = "proxy", Value = "3001" } } })
				end)
			end })
			resync()
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.equal(2001, S:entry(F.scene_rids.relax).device_id)
			assert.equal(3001, S:entry(F.scene_rids.relax).proxy_id)
			assert.is_true(saw_log("AddDevice callback for scene Relax"))
		end)

		it("the reconcile after an add leaves what it just made alone while Director lists neither the device nor its "
			.. "binding yet (#48 item 13)", function()
			resync()
			S:add_scene(F.scene_rids.concentrate, nil, done)  -- device 2001, Director up to date
			-- Director lags behind AddDevice and Bind: its lists hold Concentrate only.
			S.ctx.project.bound = function() return { [2001] = "Concentrate" } end
			S.ctx.project.devices = function() return { [2001] = { name = "Concentrate" } } end
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.same({ ok = true, text = "Added Relax to Living Room (device 2002)" }, last_result())
			assert.equal("linked", S:entry(F.scene_rids.relax).state, "neither deleted in Composer nor unbound")
			assert.is_nil(c4.persist.hue_scene_tombstones[F.scene_rids.relax])
			assert.equal("5 scenes + 1 time-based on bridge, 2 imported, 4 new", S:summary())
			-- Add All Scenes Of Room the same; an entry outside the batch is still
			-- reconciled against what Director says (here: nothing bound).
			S.ctx.project.bound = function() return {} end
			S.ctx.project.devices = function() return nil end
			L.reg:set_room_mapping(F.group_rids.downstairs, { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage",
				hue_name = "Downstairs", type = "zone" })
			S:add_all_of_group(F.group_rids.downstairs, done)
			assert.equal("Added 3 scenes of Downstairs (zone) to Garage: Bright (device 2003), Nightlight (device 2004), "
				.. "Golden hours (device 2005)", last_result().text)
			for _, rid in ipairs({ F.scene_rids.bright, F.scene_rids.nightlight, F.smart_scene_rid }) do
				assert.equal("linked", S:entry(rid).state, rid)
			end
			assert.equal("unbound", S:entry(F.scene_rids.concentrate).state)
			assert.equal("unbound", S:entry(F.scene_rids.relax).state)
		end)
	end)

	describe("add_all_of_group", function()
		it("refuses without a group, an unknown group, an unmapped group and a group without scenes", function()
			resync()
			S:add_all_of_group("", done)
			assert.same({ ok = false, text = "Not added: pick a Hue room first" }, last_result())
			S:add_all_of_group("nope", done)
			assert.equal("Not added: Hue room nope is not on the bridge (Diagnostics ▸ Read everything from the bridge now, "
				.. "then try again)",
				last_result().text)
			S:add_all_of_group(F.group_rids.downstairs, done)
			assert.same({ ok = false, text = "Not added: Hue zone Downstairs is not mapped to a Control4 room; map it with Set "
				.. "Room Mapping (Hue Room Downstairs (zone), a Control4 room of your choice), then add again" },
				last_result(), "#469 P1")
			S:add_all_of_group(F.group_rids.attic, done)
			assert.same({ ok = false, text = "Not added: Attic (zone) has no scenes" }, last_result())
			assert.equal(0, #c4.added)
		end)

		it("adds every unimported scene of the group in name order into the mapped room, then has nothing to add", function()
			resync()
			S:add_all_of_group(F.group_rids.living_room, done)
			assert.same({ ok = true, text = "Added 2 scenes of Living Room to Living Room: Relax (device 2001), "
				.. "Savanna sunset (device 2002)" }, last_result())
			assert.same({ "Relax", "Savanna sunset" }, { c4.added[1].name, c4.added[2].name })
			assert.equal(LIVING_ROOM, c4.added[2].room)
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001", "HUE_SCENE_CONFIGURE@2002",
				"HUE_SCENE_STATE@2002" }, commands_sent())
			S:add_all_of_group(F.group_rids.living_room, done)
			assert.same({ ok = true, text = "No new scenes in Living Room (2 on bridge, 2 imported)" }, last_result())
			assert.equal(2, #c4.added)
		end)

		it("skips and lists scenes deleted in Composer; Add Scene re-creates one", function()
			resync()
			S:add_all_of_group(F.group_rids.living_room, done)
			now = T0 + 100
			S:goodbye({ rid = F.scene_rids.relax, device_id = "2001" })
			local date = os.date("%Y-%m-%d", T0 + 100)
			S:add_all_of_group(F.group_rids.living_room, done)
			assert.same({ ok = true, text = "Added no scenes; skipped 1 deleted in Composer (Add From Hue re-creates one): "
				.. "Relax (deleted " .. date .. ")" }, last_result())
			assert.equal(2, #c4.added)
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.equal("Added Relax to Living Room (device 2003)", last_result().text)
			assert.is_nil(c4.persist.hue_scene_tombstones[F.scene_rids.relax])
		end)

		it("zone scenes get the zone's name in front, in the zone's mapped room, the time-based one last", function()
			resync()
			L.reg:set_room_mapping(F.group_rids.downstairs, { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage",
				hue_name = "Downstairs", type = "zone" })
			S:add_all_of_group(F.group_rids.downstairs, done)
			assert.equal("Added 3 scenes of Downstairs (zone) to Garage: Bright (device 2001), Nightlight (device 2002), "
				.. "Golden hours (device 2003)", last_result().text)
			assert.same({ "Downstairs Bright", "Downstairs Nightlight", "Downstairs Golden hours" },
				{ c4.added[1].name, c4.added[2].name, c4.added[3].name })
			assert.equal("smart_scene", S:entry(F.smart_scene_rid).kind)
		end)
	end)

	describe("events", function()
		it("mirrors a recall and the status going inactive onto the scene device, with its group's on and level", function()
			add_relax()
			c4.sent = {}
			assert.equal(2, S:on_container(container(F.events.scene_recalled)))
			assert.same({ { id = 2001, command = "HUE_SCENE_GROUP",
				params = { rid = F.scene_rids.relax, on = "true", level = "56.69" } },
				{ id = 2001, command = "HUE_SCENE_STATE",
				params = { rid = F.scene_rids.relax, active = "static", reason = "event" } } }, c4.sent)
			assert.equal("static", S:scene(F.scene_rids.relax).active)
			c4.sent = {}
			assert.equal(2, S:on_container(container(F.events.scene_inactive)))
			assert.same({ id = 2001, command = "HUE_SCENE_GROUP", params = { rid = F.scene_rids.relax, level = "48.35" } },
				c4.sent[1])
			assert.equal("inactive", c4.sent[2].params.active)
		end)

		it("follows a rename: the entry's name, a new CONFIGURE, the Composer name untouched", function()
			add_relax()
			c4.sent = {}
			assert.equal(1, S:on_container(container(F.events.scene_renamed)))
			assert.equal("Chill", S:entry(F.scene_rids.relax).name)
			assert.equal("Chill", c4.sent[1].params.name)
			assert.equal("HUE_SCENE_CONFIGURE", c4.sent[1].command)
			assert.equal(0, #c4.renamed)
			assert.is_true(saw_log("Relax was renamed to Chill in Hue (Composer name unchanged)"))
			assert.equal("Chill", c4.persist.hue_scenes[F.scene_rids.relax].name)
		end)

		it("does not even compute the CONFIGURE for a status-only item; a rename does (efficiency R3)", function()
			add_relax()
			local computed = 0
			local configure_params = S.configure_params
			S.configure_params = function(self, ...)
				computed = computed + 1
				return configure_params(self, ...)
			end
			c4.sent = {}
			assert.equal(2, S:on_container(container(F.events.scene_recalled)))
			assert.same({ "HUE_SCENE_GROUP@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal(2, S:on_container(container(F.events.scene_inactive)))
			assert.equal(0, computed, "a status cannot change a CONFIGURE")
			c4.sent = {}
			assert.equal(1, S:on_container(container(F.events.scene_renamed)))
			assert.same({ "HUE_SCENE_CONFIGURE@2001" }, commands_sent())
			assert.is_true(computed > 0, "a rename can")
		end)

		it("updates the catalogue for unimported scenes without telling anyone", function()
			resync()
			assert.equal(0, S:on_container(container(F.events.scene_dynamic)))
			assert.equal("dynamic_palette", S:scene(F.scene_rids.savanna).active)
			assert.equal(0, S:on_container(container(F.events.scene_added)))
			assert.equal("Read", S:scene(F.new_scene_rid).name)
			assert.equal(0, #c4.added, "nothing is created from an event")
			assert.equal(6, S:bridge_count())
			assert.is_true(saw_log("new scene Living Room: Read on the bridge; Add Scene lists it"))
		end)

		it("ignores an update for a scene the resync has not brought, and non-scene containers", function()
			assert.equal(0, S:on_container(container(F.events.scene_recalled)))
			assert.is_nil(S:scene(F.scene_rids.relax))
			assert.equal(0, S:on_container(container(F.events.brightness)))
			assert.equal(0, S:on_container("garbage"))
		end)

		it("marks a linked scene gone on delete: CONFIGURE state gone and STATE inactive, then back on add", function()
			add_relax()
			S:on_container(container(F.events.scene_recalled))
			c4.sent = {}
			now = T0 + 50
			assert.equal(1, S:on_container(container(F.events.scene_deleted)))
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
			assert.equal(tostring(T0 + 50), c4.sent[1].params.gone_since)
			assert.same({ rid = F.scene_rids.relax, active = "inactive", reason = "event" }, c4.sent[2].params)
			assert.equal("gone", S:entry(F.scene_rids.relax).state)
			assert.equal("4 scenes + 1 time-based on bridge, 1 imported, 5 new, 1 missing", S:summary())
			assert.equal("1 scene missing from the bridge: Relax (device 2001, since " .. os.date("%Y-%m-%d", T0 + 50)
				.. ") (Link or Forget Device)", S:attention())
			assert.is_true(saw_log("Relax (device 2001) was deleted on the bridge; marked gone"))
			assert.equal("gone", c4.persist.hue_scenes[F.scene_rids.relax].state)

			c4.sent = {}
			local back = replace(F.events.scene_added, F.new_scene_rid, F.scene_rids.relax)
			assert.equal(1, S:on_container(container(back)))
			assert.equal("linked", S:entry(F.scene_rids.relax).state)
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("linked", c4.sent[1].params.state)
			assert.equal("Read", c4.sent[1].params.name, "the re-added scene's name")
			assert.is_true(saw_log("Relax (device 2001) is back on the bridge"), "logged under the name the owner knows")
			assert.equal("Read", S:entry(F.scene_rids.relax).name)
			-- Not missing any more; the Composer device is still called Relax, which Attention now points out.
			assert.equal("1 Hue scene name differs from the Composer names: Relax is Read in Hue "
				.. "(Resolve Names)", S:attention())
		end)

		it("a delete of an unimported or unbound scene changes nothing visible", function()
			add_relax()
			S:on_binding_changed(1, "HUE_BRIDGE", false, 2001)
			c4.sent = {}
			assert.equal(0, S:on_container(container(F.events.scene_deleted)))
			assert.equal("unbound", S:entry(F.scene_rids.relax).state)
			assert.is_nil(S:scene(F.scene_rids.relax))
		end)

		it("tells scene devices about a renamed Hue room once the lights' cache has it", function()
			add_relax()
			c4.sent = {}
			local renamed = container(F.events.room_rename)
			L:on_container(renamed)
			c4.sent = {}
			assert.equal(1, S:on_container(renamed))
			assert.equal("Lounge", c4.sent[1].params.group_name)
			assert.equal("Lounge", S:entry(F.scene_rids.relax).group_name)
			local list = texts(S:picker_scenes())
			assert.equal("Lounge: Savanna sunset (dynamic)", list[#list], "catalogue labels are read from the live cache")
		end)

		it("does not send state to an unbound scene device", function()
			add_relax()
			S:on_binding_changed(1, "HUE_BRIDGE", false, 2001)
			c4.sent = {}
			assert.equal(0, S:on_container(container(F.events.scene_recalled)))
			assert.equal(0, #c4.sent)
		end)
	end)

	describe("resync reconciliation", function()
		it("marks a registered scene gone when the GET lacks it, and linked when it returns", function()
			add_relax()
			c4.sent = {}
			now = T0 + 10
			resync({ body = F.scene:gsub(replace(F.scene_rids.relax, "-", "%-"), "deadbeef-0000-4000-8000-000000000000") })
			assert.equal("gone", S:entry(F.scene_rids.relax).state)
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("gone", c4.sent[1].params.state)
			assert.equal("inactive", c4.sent[2].params.active)
			assert.equal("resync", c4.sent[2].params.reason)
			assert.is_true(saw_log("Relax (device 2001) is no longer on the bridge; marked gone "
				.. "(Link or Forget Device)"))
			assert.same({ "Living Room: Relax (device 2001, gone since " .. os.date("%m-%d", T0 + 10) .. ")" },
				texts(S:picker_relink_devices()))
			c4.sent = {}
			resync()
			assert.equal("linked", S:entry(F.scene_rids.relax).state)
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("linked", c4.sent[1].params.state)
			assert.is_true(saw_log("Relax (device 2001) is back on the bridge"))
		end)

		it("sends STATE to every linked scene at each resync, CONFIGURE only when it changed", function()
			add_relax()
			c4.sent = {}
			resync()
			assert.same({ "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("resync", c4.sent[1].params.reason)
			resync({ body = F.scene:gsub('"name":"Relax"', '"name":"Chill"') })
			assert.same({ "HUE_SCENE_STATE@2001", "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("Chill", c4.sent[2].params.name)
		end)

		it("finds devices unbound or deleted in Composer through the project", function()
			add_relax()
			S:add_scene(F.scene_rids.concentrate, nil, done)
			c4.sent = {}
			-- A light stays bound, so Director answers a list without the two
			-- scene devices: its nil (nothing bound at all) reads as unknown
			-- since #48 item 14 (bridge/project.lua), and unbinds nothing.
			c4.bindings = {}
			c4:Bind(15, 1, 4242, 1, "HUE_BRIDGE")
			now = T0 + 20
			local r = S:reconcile()
			assert.same({ F.scene_rids.concentrate, F.scene_rids.relax }, r.unbound)
			assert.equal("unbound", S:entry(F.scene_rids.relax).state)
			assert.equal("5 scenes + 1 time-based on bridge, 2 imported, 4 new, 2 unbound", S:summary())
			assert.equal("2 unbound scene devices: Concentrate (device 2002), Relax (device 2001) (bind it to this bridge in "
				.. "Composer, or Forget Device)", S:attention())
			assert.is_true(saw_log("Relax (device 2001) is not bound to this bridge"))

			fake.project.devices[2001] = nil
			fake.project.devices[3001] = nil
			r = S:reconcile()
			assert.same({ F.scene_rids.relax }, r.tombstoned)
			assert.is_nil(S:entry(F.scene_rids.relax))
			assert.equal("Relax", c4.persist.hue_scene_tombstones[F.scene_rids.relax].name)
			assert.equal("5 scenes + 1 time-based on bridge, 1 imported, 4 new, 1 unbound, 1 deleted", S:summary())
			assert.is_true(saw_log("Relax was deleted in Composer while the bridge was not watching"))

			c4:Bind(15, 1, 2002, 1, "HUE_BRIDGE")
			c4.sent = {}
			r = S:reconcile()
			assert.same({ F.scene_rids.concentrate }, r.relinked)
			assert.same({ "HUE_SCENE_CONFIGURE@2002", "HUE_SCENE_STATE@2002" }, commands_sent())
		end)

		it("treats a failed or nil bound lookup as unknown and an empty project lookup as not deleted", function()
			add_relax()
			S = new_scenes({ project = { bound = function() error("boom") end } })
			S:load()
			local r = S:reconcile()
			assert.same({ unbound = {}, relinked = {}, tombstoned = {} }, r)
			assert.is_true(saw_log("reconcile skipped"))
			-- Director's nil ("null if no bindings", API 32/_3) is unknown since
			-- #48 item 14: nothing is unbound on it.
			c4.bindings = {}
			S = new_scenes()
			S:load()
			assert.same({ unbound = {}, relinked = {}, tombstoned = {} }, S:reconcile())
			assert.equal("linked", S:entry(F.scene_rids.relax).state)
			-- An empty list answered is nothing bound.
			S = new_scenes({ project = { devices = function() return {} end, bound = function() return {} end } })
			S:load()
			r = S:reconcile()
			assert.same({ F.scene_rids.relax }, r.unbound)
			assert.same({}, r.tombstoned)
		end)
	end)

	describe("hello", function()
		it("answers a known rid with CONFIGURE and STATE, a stale rid with the device's own scene", function()
			add_relax()
			c4.sent = {}
			assert.is_true(S:hello(F.scene_rids.relax, { device_id = "2001" }))
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("hello", c4.sent[2].params.reason)
			c4.sent = {}
			assert.is_true(S:hello("stale", { device_id = "2001" }))
			assert.equal(F.scene_rids.relax, c4.sent[1].params.rid)
			assert.is_true(S:hello(F.scene_rids.relax), "a hello without a device id is answered too")
			assert.is_false(S:hello(nil, { device_id = "2099" }), "a bare unknown device waits for Link Devices")
			assert.is_false(S:hello("nope"))
		end)

		it("answers with the configuration alone before the first GET", function()
			c4.persist.hue_scenes = { [F.scene_rids.relax] = { device_id = 2001, name = "Relax",
				group_rid = F.group_rids.living_room, group_type = "room", group_name = "Living Room", state = "linked",
				auto_dynamic = "false" } }
			S:load()
			assert.is_true(S:hello(F.scene_rids.relax, { device_id = "2001" }))
			assert.same({ "HUE_SCENE_CONFIGURE@2001" }, commands_sent())
			assert.equal("Living Room", c4.sent[1].params.group_name)
			assert.equal("false", c4.sent[1].params.auto_dynamic)
			assert.is_false(S:entry(F.scene_rids.relax).auto_dynamic, "persisted strings are normalised")
		end)

		it("adopts a bound device announcing a rid the registry lacks, and marks it gone when not on the bridge", function()
			resync()
			c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
			assert.is_true(S:hello(F.scene_rids.relax, { device_id = "2099", name = "Relax" }))
			local entry = S:entry(F.scene_rids.relax)
			assert.equal(2099, entry.device_id)
			assert.equal("Living Room", entry.group_name)
			assert.equal(F.scene_id_v1.relax, entry.id_v1)
			assert.same({ "HUE_SCENE_CONFIGURE@2099", "HUE_SCENE_STATE@2099" }, commands_sent())
			assert.is_true(saw_log("adopted Relax (device 2099) from its own persisted rid"))
			assert.equal(2099, c4.persist.hue_scenes[F.scene_rids.relax].device_id)

			c4:Bind(15, 1, 2098, 1, "HUE_BRIDGE")
			assert.is_true(S:hello("vanished", { device_id = "2098", name = "Old" }))
			assert.equal("gone", S:entry("vanished").state)
			assert.equal("Old", S:entry("vanished").name)
			assert.equal("gone", sent_to(2098, "HUE_SCENE_CONFIGURE")[1].params.state)
		end)

		it("does not adopt an unbound device, and two devices claiming one scene go to Attention", function()
			add_relax()
			assert.is_false(S:hello(F.scene_rids.savanna, { device_id = "2099" }))
			assert.is_nil(S:entry(F.scene_rids.savanna))
			assert.is_true(saw_log("device 2099 announced"))
			assert.is_false(S:hello(F.scene_rids.relax, { device_id = "2099" }))
			assert.equal(2001, S:entry(F.scene_rids.relax).device_id)
			assert.equal("2 devices claim Hue scene Relax: 2001 and 2099 (Forget Device on one of them)", S:attention())
			-- Two devices announcing one unregistered scene: neither is adopted.
			assert.is_false(S:hello(F.scene_rids.bright, { device_id = "2098" }), "not bound: remembered, not adopted")
			c4:Bind(15, 1, 2097, 1, "HUE_BRIDGE")
			assert.is_false(S:hello(F.scene_rids.bright, { device_id = "2097" }))
			assert.is_nil(S:entry(F.scene_rids.bright))
			assert.truthy(S:attention():find("2 devices claim Hue scene Downstairs (zone): Bright: 2098 and 2097 "
				.. "(Forget Device on one of them)", 1, true))
			assert.is_true(saw_log("devices 2098 and 2097 both announce"))
		end)

		it("queues a hello that arrives before load() and answers it from configure_all()", function()
			c4.persist.hue_scenes = { [F.scene_rids.relax] = { device_id = 2001, name = "Relax", state = "linked" } }
			assert.is_false(S:hello(F.scene_rids.relax, { device_id = "2001" }))
			assert.equal(0, #c4.sent)
			S:load()
			assert.equal(1, S:configure_all())
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_CONFIGURE@2001" }, commands_sent())
		end)

		it("drops a claim once fewer than two of its devices are still in the project (#47 F10)", function()
			add_relax()                                       -- device 2001 holds Relax
			S:add_scene(F.scene_rids.concentrate, nil, done)  -- device 2002
			for _, id in ipairs({ 2099, 2097, 2098 }) do
				fake.project.devices[id] = { name = "Old " .. id, room_id = LIVING_ROOM, c4i = "hue_scene.c4z",
					driver_name = "Hue Scene" }
			end
			c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
			assert.is_false(S:hello(F.scene_rids.relax, { device_id = "2099" }))
			-- Two devices announcing a scene nobody holds (2098 not bound, 2097 bound).
			assert.is_false(S:hello(F.scene_rids.bright, { device_id = "2098" }))
			c4:Bind(15, 1, 2097, 1, "HUE_BRIDGE")
			assert.is_false(S:hello(F.scene_rids.bright, { device_id = "2097" }))
			local relax_claim = "2 devices claim Hue scene Relax: 2001 and 2099 (Forget Device on one of them)"
			local bright_claim = "2 devices claim Hue scene Downstairs (zone): Bright: 2098 and 2097 "
				.. "(Forget Device on one of them)"
			local function claims()
				local out = {}
				for _, item in ipairs(S:attention_items()) do
					if item:find("^2 devices claim") then out[#out + 1] = item end
				end
				table.sort(out)
				return out
			end
			local both = { bright_claim, relax_claim }
			table.sort(both)
			assert.same(both, claims())
			S:reconcile()
			assert.same(both, claims(), "every claimant is still in the project")
			-- 2099 and 2098 deleted in Composer while the bridge was not watching: no goodbye.
			fake.project.devices[2099] = nil
			fake.project.devices[2098] = nil
			local devices = S.ctx.project.devices
			S.ctx.project.devices = function() return nil end
			S:reconcile()
			assert.same(both, claims(), "the project's scene devices unknown: nothing is dropped")
			S.ctx.project.devices = devices
			S:reconcile()
			assert.same({}, claims())
			assert.equal("None", S:attention())
			assert.is_true(saw_log("devices 2001 and 2099 no longer both claim"))
		end)
	end)

	describe("goodbye and tombstones", function()
		it("tombstones the entry; pickers list it last as deleted; Add Scene clears it", function()
			add_relax()
			now = T0 + 100
			local tomb = S:goodbye({ rid = F.scene_rids.relax, device_id = "2001" })
			assert.same({ name = "Relax", device_name = nil, deleted_at = T0 + 100 }, tomb)
			assert.is_nil(S:entry(F.scene_rids.relax))
			assert.same(tomb, c4.persist.hue_scene_tombstones[F.scene_rids.relax])
			assert.equal("5 scenes + 1 time-based on bridge, 0 imported, 5 new, 1 deleted", S:summary())
			assert.equal("None", S:attention())
			local date = os.date("%Y-%m-%d", T0 + 100)
			local list = texts(S:picker_scenes())
			assert.equal("Living Room: Relax (deleted from Composer " .. date .. ")", list[#list])
			assert.is_true(saw_log("Relax (device 2001) was deleted in Composer; Add From Hue lists it as deleted"))
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.equal("Added Relax to Living Room (device 2002)", last_result().text)
			assert.is_nil(c4.persist.hue_scene_tombstones[F.scene_rids.relax])
		end)

		it("finds the entry by device id alone, by rid alone, and ignores strangers", function()
			add_relax()
			S:add_scene(F.scene_rids.concentrate, nil, done)
			assert.truthy(S:goodbye({ device_id = "2001" }))
			assert.truthy(S:goodbye({ rid = F.scene_rids.concentrate }))
			assert.is_nil(S:goodbye({ rid = F.scene_rids.bright, device_id = "999" }))
			assert.is_nil(S:goodbye({}))
			assert.equal(0, S:count())
		end)
	end)

	describe("on_binding_changed", function()
		it("marks an entry unbound on binding 1 false and linked again on true, ignoring other bindings", function()
			add_relax()
			c4.sent = {}
			now = T0 + 7
			assert.is_true(S:on_binding_changed(1, "HUE_BRIDGE", false, "2001"))
			assert.equal("unbound", S:entry(F.scene_rids.relax).state)
			assert.equal(T0 + 7, S:entry(F.scene_rids.relax).unbound_since)
			assert.is_true(saw_log("Relax (device 2001) was unbound from the bridge"))
			assert.is_false(S:on_binding_changed(1, "HUE_BRIDGE", false, 2001), "already unbound")
			assert.is_true(S:on_binding_changed(1, "HUE_BRIDGE", true, 2001))
			assert.equal("linked", S:entry(F.scene_rids.relax).state)
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.is_false(S:on_binding_changed(5001, nil, false, 2001))
			assert.is_false(S:on_binding_changed(1, "OTHER", false, 2001))
			assert.is_false(S:on_binding_changed(1, "HUE_BRIDGE", false, 4242), "a light, not ours")
			assert.equal("linked", S:entry(F.scene_rids.relax).state)
		end)
	end)

	describe("recall", function()
		local function respond_ok(t)
			t:respond(200, '{"data":[{"rid":"' .. F.scene_rids.relax .. '","rtype":"scene"}],"errors":[]}')
		end

		it("PUTs the recall and reports the resulting state when the bridge accepts it", function()
			add_relax()
			c4.sent = {}
			local n = #c4.transfers
			assert.is_true(S:recall({ rid = F.scene_rids.relax, action = "active" }))
			assert.equal(n + 1, #c4.transfers)
			local put = c4.last_transfer()
			assert.equal("PUT", put.method)
			assert.equal("https://192.0.2.10/clip/v2/resource/scene/" .. F.scene_rids.relax, put.url)
			assert.equal("k", put.headers["hue-application-key"])
			assert.same({ recall = { action = "active" } }, json.decode(put.data))
			assert.equal(0, #c4.sent, "nothing until the PUT answers")
			respond_ok(put)
			assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
				params = { rid = F.scene_rids.relax, active = "static", reason = "recall" } } }, c4.sent)
			assert.equal("static", S:scene(F.scene_rids.relax).active)
			assert.is_true(saw_log("recall Relax as active (device 2001)"))
		end)

		it("lets an OFF issued before the recall's PUT answers win: the late callback reports nothing", function()
			add_relax()
			S:recall({ rid = F.scene_rids.relax, action = "active" })
			local put = c4.last_transfer()
			assert.is_true(S:off({ rid = F.scene_rids.relax }))
			assert.equal("inactive", S:scene(F.scene_rids.relax).active)
			c4.sent = {}
			respond_ok(put)
			assert.same({}, c4.sent, "the superseded recall stays silent")
			assert.equal("inactive", S:scene(F.scene_rids.relax).active)
		end)

		it("reports the unchanged state when OFF could queue nothing", function()
			add_relax()
			S:recall({ rid = F.scene_rids.relax, action = "active" })
			respond_ok(c4.last_transfer())
			local real = S.ctx.group_off
			S.ctx.group_off = function() return false end
			c4.sent = {}
			assert.is_false(S:off({ rid = F.scene_rids.relax }))
			S.ctx.group_off = real
			assert.equal("static", S:scene(F.scene_rids.relax).active)
			assert.equal("static", c4.sent[1].params.active)
		end)

		it("maps active to dynamic_palette for an auto_dynamic scene, static and dynamic_palette as asked", function()
			resync()
			S:add_scene(F.scene_rids.savanna, nil, done)
			c4.sent = {}
			S:recall({ rid = F.scene_rids.savanna })
			respond_ok(c4.last_transfer())
			assert.equal("dynamic_palette", c4.sent[1].params.active)
			window_ends()
			S:recall({ rid = F.scene_rids.savanna, action = "static" })
			assert.same({ recall = { action = "static" } }, json.decode(c4.last_transfer().data))
			respond_ok(c4.last_transfer())
			assert.equal("static", c4.sent[2].params.active)
			window_ends()
			S:recall({ rid = F.scene_rids.savanna, action = "dynamic_palette", duration = "400" })
			assert.same({ recall = { action = "dynamic_palette", duration = 400 } }, json.decode(c4.last_transfer().data))
			respond_ok(c4.last_transfer())
			assert.equal("dynamic_palette", c4.sent[3].params.active)
		end)

		it("passes a brightness 1-100 as recall.dimming and ignores one out of range", function()
			add_relax()
			S:recall({ rid = F.scene_rids.relax, action = "active", brightness = "1" })
			assert.same({ recall = { action = "active", dimming = { brightness = 1 } } }, json.decode(c4.last_transfer().data))
			respond_ok(c4.last_transfer())
			window_ends()
			S:recall({ rid = F.scene_rids.relax, brightness = "100" })
			assert.same({ brightness = 100 }, json.decode(c4.last_transfer().data).recall.dimming)
			respond_ok(c4.last_transfer())
			for _, bad in ipairs({ "0", "101", "-3", "lots" }) do
				window_ends()
				S:recall({ rid = F.scene_rids.relax, brightness = bad })
				assert.same({ recall = { action = "active" } }, json.decode(c4.last_transfer().data))
				respond_ok(c4.last_transfer())
			end
			assert.is_true(saw_log("recall brightness 101 for Relax out of range"))
			window_ends()
			S:recall({ rid = F.scene_rids.relax, brightness = "" })
			assert.same({ recall = { action = "active" } }, json.decode(c4.last_transfer().data))
		end)

		it("treats an unknown action as active with a warning", function()
			add_relax()
			S:recall({ rid = F.scene_rids.relax, action = "sideways" })
			assert.same({ recall = { action = "active" } }, json.decode(c4.last_transfer().data))
			assert.is_true(saw_log("unknown recall action sideways"))
		end)

		it("on failure warns and sends the cached status, reason undelivered, from a 1 ms timer (#428 D8)", function()
			add_relax()
			S:on_container(container(F.events.scene_recalled))
			c4.sent = {}
			S:recall({ rid = F.scene_rids.relax })
			c4.last_transfer():respond(404, '{"errors":[{"description":"Not Found"}],"data":[]}')
			assert.same({}, c4.sent, "not inside the PUT's answer")
			assert.equal(1, c4.fire_timers_of(1))
			assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
				params = { rid = F.scene_rids.relax, active = "static", reason = "undelivered" } } }, c4.sent)
			assert.is_true(saw_log("Relax (device 2001): Recall failed: HTTP 404 (scene gone?)"))
			window_ends()
			S:recall({ rid = F.scene_rids.relax })
			c4.last_transfer():respond(503, "")
			assert.is_true(saw_log("Recall failed: HTTP 503"))
			window_ends()
			S:recall({ rid = F.scene_rids.relax })
			c4.last_transfer():done(7, "Couldn't connect")
			assert.is_true(saw_log("Recall failed: transfer failed (7): Couldn't connect"))
			window_ends()
			assert.equal(3, #c4.sent)
			for _, m in ipairs(c4.sent) do
				assert.equal("undelivered", m.params.reason)
			end
		end)

		it("does not PUT for a gone scene, an unregistered scene or a missing rid; a gone one settles OFF", function()
			add_relax()
			S:on_container(container(F.events.scene_deleted))
			c4.sent = {}
			local n = #c4.transfers
			assert.is_false(S:recall({ rid = F.scene_rids.relax, action = "active" }))
			assert.equal(n, #c4.transfers)
			assert.same({ rid = F.scene_rids.relax, active = "inactive", reason = "recall" }, c4.sent[1].params)
			assert.is_true(saw_log("recall of Relax (device 2001) ignored: scene deleted in Hue since"))
			assert.is_false(S:recall({ rid = F.scene_rids.bright }))
			assert.is_true(saw_log("HUE_SCENE_RECALL for unregistered scene"))
			assert.is_false(S:recall({}))
			assert.is_true(saw_log("HUE_SCENE_RECALL without a rid ignored"))
			assert.equal(1, #c4.sent)
		end)

		it("drops the answer when the device was re-linked or forgotten while the PUT was in flight", function()
			add_relax()
			c4.sent = {}
			S:recall({ rid = F.scene_rids.relax })
			local put = c4.last_transfer()
			S:forget(2001)
			c4.sent = {}
			respond_ok(put)
			assert.equal(0, #c4.sent)
		end)

		it("clamps the duration as the dim and level durations are; one not above 0 sends none (#47 F12)", function()
			add_relax()
			for _, case in ipairs({ { "400", 400 }, { "99999999", 6000000 }, { "0.4", 0 } }) do
				window_ends()
				S:recall({ rid = F.scene_rids.relax, duration = case[1] })
				assert.same({ recall = { action = "active", duration = case[2] } }, json.decode(c4.last_transfer().data),
					case[1])
				respond_ok(c4.last_transfer()) -- at most 3 keyed requests in flight (bridge/http.lua, #489 N-8)
			end
			-- Infinity is no duration either since #486 (C-3): dropped, not clamped.
			for _, none in ipairs({ "0", "-5", "nan", "soon", "", "1e400", "inf", "-inf" }) do
				window_ends()
				S:recall({ rid = F.scene_rids.relax, duration = none })
				assert.same({ recall = { action = "active" } }, json.decode(c4.last_transfer().data), none)
				respond_ok(c4.last_transfer())
			end
		end)

		it("sends a tap's recall as the recall with its duration, the urgency only deciding when (#421 S-D1, S1)",
			function()
			add_relax()
			c4.sent = {}
			local n = #c4.transfers
			assert.is_true(S:recall({ rid = F.scene_rids.relax, action = "active", duration = "2400", urgent = "true" }))
			assert.equal(n + 1, #c4.transfers, "straight to the bridge: no queue, no bucket")
			local put = c4.last_transfer()
			assert.equal("https://192.0.2.10/clip/v2/resource/scene/" .. F.scene_rids.relax, put.url)
			assert.same({ recall = { action = "active", duration = 2400 } }, json.decode(put.data), "no urgent in the body")
			respond_ok(put)
			assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
				params = { rid = F.scene_rids.relax, active = "static", reason = "recall" } } }, c4.sent)
		end)

		-- #47 F9 (scenes.RECALL_WINDOW_MS): a recall within 300 ms of the
		-- scene's last recall PUT waits for the window to end; those that waited
		-- leave as one PUT carrying the latest parameters.
		describe("coalescing (#47 F9)", function()
			-- The rid and brightness of every PUT started after the first `from`.
			local function puts(from)
				local out = {}
				for i = from + 1, #c4.transfers do
					local t = c4.transfers[i]
					if t.method == "PUT" then
						local recall = json.decode(t.data).recall or {}
						local text = t.url:match("([^/]+)$")
						if recall.dimming then
							text = text .. " at " .. recall.dimming.brightness
						end
						out[#out + 1] = text
					end
				end
				return out
			end

			it("sends a quiet scene's recall at once, and the ones within 300 ms after it as one PUT, the latest winning",
				function()
				add_relax()
				c4.sent = {}
				local n = #c4.transfers
				assert.is_true(S:recall({ rid = F.scene_rids.relax, brightness = "20" }))
				assert.equal(n + 1, #c4.transfers, "the first at once")
				local first = c4.last_transfer()
				assert.same({ 300 }, { c4.active_timers()[1].delay }, "it opens the scene's window")
				assert.equal(1, #c4.active_timers())
				assert.is_true(S:recall({ rid = F.scene_rids.relax, brightness = "40" }))
				assert.is_true(S:recall({ rid = F.scene_rids.relax, action = "static", brightness = "60" }))
				assert.equal(n + 1, #c4.transfers, "the next two wait for the window to end")
				respond_ok(first)
				assert.same({}, c4.sent, "the first one's answer reports nothing: a later recall superseded it")
				window_ends()
				assert.equal(n + 2, #c4.transfers, "one PUT for the two that waited")
				assert.same({ recall = { action = "static", dimming = { brightness = 60 } } },
					json.decode(c4.last_transfer().data))
				respond_ok(c4.last_transfer())
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE", params = { rid = F.scene_rids.relax,
					active = "static", reason = "recall" } } }, c4.sent)
				-- That PUT opened a window too; it ends with nothing waiting, and the scene is quiet again.
				window_ends()
				assert.equal(n + 2, #c4.transfers)
				assert.same({}, c4.active_timers())
				assert.is_true(S:recall({ rid = F.scene_rids.relax }))
				assert.equal(n + 3, #c4.transfers, "at once again")
			end)

			it("sends a tap's recall at once inside the window, replacing the one waiting there (#421 S-D1)", function()
				add_relax()
				local relax = F.scene_rids.relax
				local n = #c4.transfers
				S:recall({ rid = relax })  -- opens the window
				local first = c4.last_transfer()
				assert.is_true(S:recall({ rid = relax, brightness = "50" }))  -- waits
				assert.equal(n + 1, #c4.transfers)
				local window_timer = c4.active_timers()[1]
				c4.sent = {}
				assert.is_true(S:recall({ rid = relax, duration = "2400", urgent = "true" }))
				assert.equal(n + 2, #c4.transfers, "the tap does not wait")
				local tap = c4.last_transfer()
				assert.same({ recall = { action = "active", duration = 2400 } }, json.decode(tap.data))
				assert.is_true(saw_log("a waiting recall of " .. relax .. " dropped: a tap's recall replaces it (#421 S-D1)"))
				assert.is_false(window_timer.active, "the window it skipped is closed")
				assert.equal(1, #c4.active_timers(), "the tap's PUT opened the next window")
				respond_ok(first)
				assert.same({}, c4.sent, "the first one's answer reports nothing: the tap superseded it")
				respond_ok(tap)
				assert.equal(1, #c4.sent)
				assert.equal("static", c4.sent[1].params.active)
				window_timer.callback(window_timer, 0)  -- a late callback of the skipped window
				assert.equal(n + 2, #c4.transfers, "the dropped recall never goes")

				-- An ordinary recall right after the tap is paced by the tap's window.
				assert.is_true(S:recall({ rid = relax, brightness = "70" }))
				assert.equal(n + 2, #c4.transfers)
				window_ends()
				assert.equal(n + 3, #c4.transfers)
				assert.same({ recall = { action = "active", dimming = { brightness = 70 } } },
					json.decode(c4.last_transfer().data))

				-- A tap inside a window with nothing waiting goes at once too; urgent may be a boolean.
				respond_ok(c4.last_transfer())
				logged = {}
				assert.is_true(S:recall({ rid = relax, duration = "900", urgent = true }))
				assert.equal(n + 4, #c4.transfers)
				assert.same({ recall = { action = "active", duration = 900 } }, json.decode(c4.last_transfer().data))
				assert.is_false(saw_log("dropped"), "nothing was waiting")
				assert.equal(1, #c4.active_timers())
			end)

			it("drops a waiting recall when an OFF of the scene comes after it", function()
				add_relax()
				S:recall({ rid = F.scene_rids.relax })
				local n = #c4.transfers
				S:recall({ rid = F.scene_rids.relax, brightness = "50" })
				c4.sent = {}
				assert.is_true(S:off({ rid = F.scene_rids.relax }))
				assert.same({ F.grouped_light_rids.living_room }, offs)
				assert.same({ rid = F.scene_rids.relax, active = "inactive", reason = "recall" }, c4.sent[1].params)
				window_ends()
				assert.equal(n, #c4.transfers, "the recall that waited does not light the room after the OFF")
				assert.is_true(saw_log("dropped: an off came after it"))
			end)

			it("sends a waiting recall before any other scene command, so nothing overtakes it", function()
				-- The order the recalls leave in, not the cap on keyed requests in
				-- flight (bridge/http.lua MAX_KEYED, #489 N-8), which would hold the fourth.
				http.MAX_KEYED = math.huge
				resync()
				S:add_all_of_group(F.group_rids.living_room, done)  -- Relax 2001, Savanna sunset 2002
				S:add_scene(F.scene_rids.concentrate, nil, done)     -- Concentrate 2003, the Garage
				local relax, savanna, concentrate = F.scene_rids.relax, F.scene_rids.savanna, F.scene_rids.concentrate
				local n = #c4.transfers
				S:recall({ rid = relax })
				S:recall({ rid = concentrate })
				S:recall({ rid = concentrate, brightness = "30" })  -- waits
				assert.same({ relax, concentrate }, puts(n))
				S:recall({ rid = relax, brightness = "40" })  -- another scene's: Concentrate's goes first, this one waits
				assert.same({ relax, concentrate, concentrate .. " at 30" }, puts(n))
				S:recall({ rid = savanna })
				assert.same({ relax, concentrate, concentrate .. " at 30", relax .. " at 40", savanna }, puts(n))
				window_ends()
				assert.equal(n + 5, #c4.transfers, "nothing was left waiting")

				-- Another scene's OFF.
				window_ends()
				n = #c4.transfers
				S:recall({ rid = relax })
				S:recall({ rid = relax, brightness = "70" })  -- waits
				local queued_at = {}
				S.ctx.group_off = function(rid)
					offs[#offs + 1] = rid
					queued_at[#queued_at + 1] = #c4.transfers
					return true
				end
				S:off({ rid = savanna })
				assert.same({ relax, relax .. " at 70" }, puts(n))
				assert.same({ n + 2 }, queued_at, "the waiting recall's PUT started before the group off was queued")

				-- A dim and a level of the scene itself.
				window_ends()
				n = #c4.transfers
				S:recall({ rid = relax })
				S:recall({ rid = relax, brightness = "80" })  -- waits
				S.ctx.group_dim = function(rid, body)
					dims[#dims + 1] = { rid = rid, body = body, after = #c4.transfers }
					return true
				end
				assert.is_true(S:dim({ rid = relax, direction = "up" }))
				assert.same({ relax, relax .. " at 80" }, puts(n))
				assert.equal(n + 2, dims[1].after)
				window_ends()
				n = #c4.transfers
				S:recall({ rid = relax })
				S:recall({ rid = relax, brightness = "90" })  -- waits
				assert.is_true(S:level({ rid = relax, level = "35" }))
				assert.same({ relax, relax .. " at 90" }, puts(n))
				-- #469 D6: the recall at 90 makes 90 the group's level until Hue
				-- reports one, so the move is a relative one from there (an absolute
				-- set from an unknown level before 1.6), queued after the recall.
				assert.same({ action = "down", brightness_delta = 55 }, dims[#dims].body.dimming_delta)
				assert.equal(n + 2, dims[#dims].after)
				assert.same({}, sets)
			end)

			it("drops a waiting recall whose device was forgotten, or whose scene left the bridge, meanwhile", function()
				add_relax()
				S:recall({ rid = F.scene_rids.relax })
				S:recall({ rid = F.scene_rids.relax, brightness = "50" })  -- waits
				local n = #c4.transfers
				S:forget(2001)
				window_ends()
				assert.equal(n, #c4.transfers)
				S:add_scene(F.scene_rids.relax, nil, done)  -- device 2002
				S:recall({ rid = F.scene_rids.relax })
				S:recall({ rid = F.scene_rids.relax, brightness = "50" })  -- waits
				n = #c4.transfers
				S:on_container(container(F.events.scene_deleted))
				window_ends()
				assert.equal(n, #c4.transfers, "a scene deleted in Hue meanwhile is not recalled")
				assert.is_true(saw_log("dropped: the scene left the bridge"))
			end)
		end)
	end)

	describe("group on/off and other scenes (HUE_SCENE_GROUP)", function()
		-- Relax (2001) and Savanna sunset (2002) in the Living Room, Concentrate
		-- (2003) in the Garage.
		local function add_three(opts)
			resync(opts)
			S:add_all_of_group(F.group_rids.living_room, done)
			S:add_scene(F.scene_rids.concentrate, nil, done)
			c4.sent = {}
		end

		local function groups_sent()
			local out = {}
			for _, m in ipairs(c4.sent) do
				if m.command == "HUE_SCENE_GROUP" then out[#out + 1] = m end
			end
			table.sort(out, function(a, b) return a.id < b.id end)
			return out
		end

		it("sends each linked scene its group's on/off and level after a resync", function()
			add_three()
			resync({ grouped = grouped_lights({ living_room = true, garage = false }) })
			assert.same({
				{ id = 2001, command = "HUE_SCENE_GROUP",
					params = { rid = F.scene_rids.relax, on = "true", level = "50", streaming_lamps = "0" } },
				{ id = 2002, command = "HUE_SCENE_GROUP",
					params = { rid = F.scene_rids.savanna, on = "true", level = "50", streaming_lamps = "0" } },
				{ id = 2003, command = "HUE_SCENE_GROUP",
					params = { rid = F.scene_rids.concentrate, on = "false", level = "50", streaming_lamps = "0" } },
			}, groups_sent())
			c4.sent = {}
			resync({ grouped = grouped_lights({ living_room = true, garage = false }) })
			for _, id in ipairs({ 2001, 2002, 2003 }) do
				assert.equal(1, #sent_to(id, "HUE_SCENE_GROUP"), "again at every resync, changed or not")
			end
		end)

		it("sends nothing at resync for an unknown group, an unbound or a gone scene", function()
			add_three()
			local kept = {}
			for _, b in ipairs(c4.bindings) do
				if b.consumer ~= 2002 then kept[#kept + 1] = b end
			end
			c4.bindings = kept
			resync({ body = F.scene:gsub(replace(F.scene_rids.concentrate, "-", "%-"), "deadbeef-0000-4000-8000-000000000000"),
				grouped = grouped_lights({ garage = true }) })
			assert.equal("gone", S:entry(F.scene_rids.concentrate).state)
			assert.same({}, sent_to(2001, "HUE_SCENE_GROUP"), "the Living Room's on/off is unknown")
			assert.same({}, sent_to(2002), "unbound")
			assert.same({}, sent_to(2003, "HUE_SCENE_GROUP"), "gone")
		end)

		it("a grouped_light event that flips on tells the scenes of that group only, once", function()
			add_three({ grouped = grouped_lights({ living_room = false, garage = false }) })
			S:on_binding_changed(1, "HUE_BRIDGE", false, 2002)
			c4.sent = {}
			assert.equal(1, S:on_container(container(grouped_light_event("living_room", true))))
			assert.same({ { id = 2001, command = "HUE_SCENE_GROUP", params = { rid = F.scene_rids.relax, on = "true" } } },
				c4.sent)
			c4.sent = {}
			assert.equal(0, S:on_container(container(grouped_light_event("living_room", true))))
			assert.same({}, c4.sent, "the same value again sends nothing")
			assert.equal(1, S:on_container(container(grouped_light_event("garage", true))))
			assert.same({ "HUE_SCENE_GROUP@2003" }, commands_sent())
			assert.equal("true", c4.sent[1].params.on)
			c4.sent = {}
			assert.equal(1, S:on_container(container(grouped_light_event("living_room", false))))
			assert.equal("false", c4.sent[1].params.on)
			assert.equal(0, S:on_container(container(grouped_light_event("home", true))), "a group without imported scenes")
		end)

		it("a scene becoming active tells the other linked scenes of its group, not itself", function()
			add_three()
			assert.equal(1 + 1, S:on_container(container(F.events.scene_dynamic)))
			assert.same({ "HUE_SCENE_GROUP@2001", "HUE_SCENE_STATE@2002" }, commands_sent())
			assert.same({ rid = F.scene_rids.relax, other_active = "true" }, c4.sent[1].params)
			c4.sent = {}
			S:on_container(container(F.events.scene_inactive))
			assert.same({ { id = 2002, command = "HUE_SCENE_GROUP", params = { rid = F.scene_rids.savanna, level = "48.35" } } },
				sent_to(2002, "HUE_SCENE_GROUP"), "going inactive tells no one; the container's level change does")
			assert.same({}, sent_to(2003))
		end)

		it("sends the level with on at resync as Hue reports it: whole as an integer, else up to 2 decimals", function()
			add_three()
			resync({ grouped = grouped_lights({ living_room = true, garage = true },
				{ living_room = "56.6949", garage = "100.0" }) })
			local sent = groups_sent()
			assert.equal(3, #sent)
			assert.same({ rid = F.scene_rids.relax, on = "true", level = "56.69", streaming_lamps = "0" }, sent[1].params)
			assert.same({ rid = F.scene_rids.concentrate, on = "true", level = "100", streaming_lamps = "0" }, sent[3].params)
			c4.sent = {}
			resync({ grouped = grouped_lights({ living_room = true, garage = true }, { living_room = "33.5", garage = false }) })
			sent = groups_sent()
			assert.same({ rid = F.scene_rids.relax, on = "true", level = "33.5", streaming_lamps = "0" }, sent[1].params)
			assert.same({ rid = F.scene_rids.concentrate, on = "true", streaming_lamps = "0" }, sent[3].params,
				"no dimming, no level")
			assert.is_nil(S.group_level[F.grouped_light_rids.garage])
		end)

		it("an event changing the level tells that group's linked scenes only, and a repeat of it nothing", function()
			add_three()
			resync({ grouped = grouped_lights({ living_room = true, garage = true }) })
			c4.sent = {}
			assert.equal(2, S:on_container(container(grouped_light_event("living_room", nil, 72.4))))
			assert.same({
				{ id = 2001, command = "HUE_SCENE_GROUP", params = { rid = F.scene_rids.relax, level = "72.4" } },
				{ id = 2002, command = "HUE_SCENE_GROUP", params = { rid = F.scene_rids.savanna, level = "72.4" } },
			}, c4.sent)
			assert.equal(72.4, S.group_level[F.grouped_light_rids.living_room])
			c4.sent = {}
			assert.equal(0, S:on_container(container(grouped_light_event("living_room", nil, 72.4))))
			assert.equal(0, S:on_container(container(grouped_light_event("living_room", true, 72.4))), "on unchanged too")
			assert.equal(0, S:on_container(container(grouped_light_event("living_room", nil, 72.401))),
				"the same to 2 decimals")
			assert.equal(0, S:on_container(container(grouped_light_event("garage", nil, 50))), "the level the resync sent")
			assert.same({}, c4.sent)
			assert.equal(1, S:on_container(container(grouped_light_event("garage", nil, 12))))
			assert.same({ { id = 2003, command = "HUE_SCENE_GROUP",
				params = { rid = F.scene_rids.concentrate, level = "12" } } }, c4.sent)
			assert.equal(0, S:on_container(container(grouped_light_event("home", nil, 30))), "a group without imported scenes")
		end)

		it("an event changing on and level at once sends one message carrying both", function()
			add_three({ grouped = grouped_lights({ living_room = false, garage = false }) })
			assert.equal(1, S:on_container(container(grouped_light_event("garage", true, 80))))
			assert.same({ { id = 2003, command = "HUE_SCENE_GROUP",
				params = { rid = F.scene_rids.concentrate, on = "true", level = "80" } } }, c4.sent)
			c4.sent = {}
			assert.equal(1, S:on_container(container(grouped_light_event("garage", false, 80))))
			assert.same({ rid = F.scene_rids.concentrate, on = "false" }, c4.sent[1].params, "the level was sent already")
		end)

		it("a deleted grouped_light forgets its level, so the next report of it is sent again", function()
			add_three()
			resync({ grouped = grouped_lights({ living_room = true, garage = true }) })
			c4.sent = {}
			assert.equal(0, S:on_container(container(grouped_light_event("garage", nil, 50))), "as sent at the resync")
			S:on_container(container('[{"creationtime":"2026-10-23T18:00:00Z","id":"9de116fc-00f1-4a2b-8c3d-0000000000f1",'
				.. '"type":"delete","data":[{"id":"' .. F.grouped_light_rids.garage .. '","type":"grouped_light"}]}]'))
			assert.is_nil(S.group_level[F.grouped_light_rids.garage])
			c4.sent = {}
			assert.equal(1, S:on_container(container(grouped_light_event("garage", nil, 50))))
			assert.same({ rid = F.scene_rids.concentrate, level = "50" }, c4.sent[1].params)
		end)

		it("looks only at the scenes of the group an item concerns: the registry's full sort never runs (efficiency R8)",
			function()
			add_three({ grouped = grouped_lights({ living_room = true, garage = true }) })
			local sorts = 0
			local rids = S.reg.rids
			S.reg.rids = function(...)
				sorts = sorts + 1
				return rids(...)
			end
			assert.equal(2, S:on_container(container(grouped_light_event("living_room", nil, 72.4))))
			assert.same({ "HUE_SCENE_GROUP@2001", "HUE_SCENE_GROUP@2002" }, commands_sent())
			assert.equal(0, S:on_container(container(grouped_light_event("home", false, 30))), "no scene is on that group")
			assert.equal(30, S.group_level[F.grouped_light_rids.home], "its level is kept all the same")
			assert.is_false(S.group_on[F.grouped_light_rids.home])
			c4.sent = {}
			assert.equal(2, S:on_container(container(F.events.scene_dynamic)))
			assert.same({ "HUE_SCENE_GROUP@2001", "HUE_SCENE_STATE@2002" }, commands_sent())
			assert.equal(0, sorts)
		end)

		it("an unimported scene becoming active tells the linked scenes of its group", function()
			resync()
			S:add_scene(F.scene_rids.relax, nil, done)
			c4.sent = {}
			assert.equal(1, S:on_container(container(F.events.scene_dynamic)))
			assert.same({ { id = 2001, command = "HUE_SCENE_GROUP",
				params = { rid = F.scene_rids.relax, other_active = "true" } } }, c4.sent)
		end)
	end)

	describe("dim", function()
		it("queues a dimming_delta up or down on the scene's grouped_light with the duration clamped", function()
			add_relax()
			c4.sent = {}
			local n = #c4.transfers
			assert.is_true(S:dim({ rid = F.scene_rids.relax, device_id = "2001", direction = "up", duration = "5000" }))
			assert.same({ rid = F.grouped_light_rids.living_room, body = { dimming_delta = { action = "up",
				brightness_delta = 100 }, dynamics = { duration = 5000 } } }, dims[1])
			assert.is_true(S:dim({ rid = F.scene_rids.relax, direction = "down", duration = "99999999" }))
			assert.same({ dimming_delta = { action = "down", brightness_delta = 100 }, dynamics = { duration = 6000000 } },
				dims[2].body)
			assert.is_true(S:dim({ rid = F.scene_rids.relax, direction = "up", duration = "-5" }))
			assert.equal(0, dims[3].body.dynamics.duration)
			assert.is_true(S:dim({ rid = F.scene_rids.relax, direction = "up" }))
			assert.equal(5000, dims[4].body.dynamics.duration, "the default hold rate")
			assert.equal(n, #c4.transfers, "no transfer of its own")
			assert.same({}, c4.sent, "no STATE")
		end)

		it("queues a stop without dynamics", function()
			add_relax()
			assert.is_true(S:dim({ rid = F.scene_rids.relax, direction = "stop", duration = "5000" }))
			assert.same({ rid = F.grouped_light_rids.living_room, body = { dimming_delta = { action = "stop" } } }, dims[1])
		end)

		it("returns false when nothing was queued, for a gone scene, a group without grouped_light or bad params", function()
			add_relax()
			S.ctx.group_dim = function() return false end
			assert.is_false(S:dim({ rid = F.scene_rids.relax, direction = "up" }))
			assert.is_true(saw_log("nothing queued"))
			S.ctx.group_dim = function(rid, body) dims[#dims + 1] = { rid = rid, body = body }; return true end
			assert.is_false(S:dim({ rid = F.scene_rids.relax, direction = "sideways" }))
			assert.is_false(S:dim({ rid = "nope", direction = "up" }))
			assert.is_false(S:dim({ direction = "up" }))
			S:on_container(container(F.events.scene_deleted))
			assert.is_false(S:dim({ rid = F.scene_rids.relax, direction = "up" }))
			assert.is_true(saw_log("dim of Relax (device 2001) ignored: scene not on the bridge"))

			resync({ attic = true })
			L.reg:set_room_mapping(F.group_rids.attic, { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage", hue_name = "Attic",
				type = "zone" })
			S:add_scene(ATTIC_RID, nil, done)
			assert.is_false(S:dim({ rid = ATTIC_RID, direction = "down" }))
			assert.is_true(saw_log("its group has no grouped_light"))
			assert.same({}, dims)
		end)

		it("without group_dim in ctx logs and returns false", function()
			S = scenes.new({ http = http_ctx, now = function() return now end, lights = L })
			resync()
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.is_false(S:dim({ rid = F.scene_rids.relax, direction = "up" }))
			assert.is_true(saw_log("no group_dim in ctx"))
		end)

		it("hands a tap stop's level to group_dim as its third argument; none for up, down or a bad level (#421 S-D3)",
			function()
			add_relax()
			local got = {}
			S.ctx.group_dim = function(rid, body, level)
				got[#got + 1] = { rid = rid, body = body, level = level }
				return true
			end
			local function stop(level)
				assert.is_true(S:dim({ rid = F.scene_rids.relax, device_id = "2001", direction = "stop", level = level }))
				return got[#got]
			end
			assert.same({ rid = F.grouped_light_rids.living_room, body = { dimming_delta = { action = "stop" } }, level = 42 },
				stop("42"), "the stop itself, the level beside it")
			assert.is_true(saw_log("dim Relax stop (device 2001): grouped_light "
				.. F.grouped_light_rids.living_room:sub(1, 8) .. ", 42 % if refused"))
			assert.equal(57.6, stop("57.6").level)
			assert.equal(100, stop("150").level)
			assert.equal(0, stop("-3").level)
			for _, none in ipairs({ "soon", "nan", "" }) do
				assert.is_nil(stop(none).level, none)
			end
			assert.is_nil(stop(nil).level)
			assert.same({ dimming_delta = { action = "stop" } }, got[#got].body)
			assert.is_true(S:dim({ rid = F.scene_rids.relax, direction = "up", duration = "3000", level = "42" }))
			assert.is_nil(got[#got].level, "only a stop carries a level")
		end)
	end)

	-- #421 S-D3, S-D6 end to end on the bridge side: scenes, then the driver's
	-- group hooks as docs/tap-stop-design.md §10.1 has them (group_dim to
	-- bridge.group_hold, group_off with its options to the group queue), then
	-- the real group queue (bridge.commands, set up as driver.lua's
	-- new_group_queue), whose PUTs are recorded.
	describe("tap ramps through group_hold and the group queue (#421 S-D3, S-D6)", function()
		local commands, group_hold, q, gh, puts

		local function hook_off(rid, opts)
			local fields = { on = false }
			if type(opts) == "table" then
				fields.rate, fields.urgent = opts.rate, opts.urgent
			end
			q:set(rid, fields)
			return true
		end

		-- The queue's timers: an urgent state's 1 ms (#641), else the debounce.
		local function debounce_ends()
			return c4.fire_timers_of(1) + c4.fire_timers_of(commands.DEBOUNCE_MS)
		end

		before_each(function()
			package.loaded["bridge.commands"] = nil
			package.loaded["bridge.group_hold"] = nil
			commands = require("bridge.commands")
			group_hold = require("bridge.group_hold")
			puts = {}
			q = commands.new({
				label = "grouped_light",
				rate_per_sec = 1,
				burst = 3,
				now = function() return c4.now_ms end,
				send = function(rid, body, cb) puts[#puts + 1] = { rid = rid, body = body, done = cb } end,
				level_of = function(rid) return S.group_level[rid] end,
			})
			gh = group_hold.new({
				members = function() return {} end,
				is_on = function() return false end,
				light_set = function() return false end,
				group_set = function(rid, fields) q:set(rid, fields); return true end,
				set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end,
				keep_group = function(rid) return S:scene_running_on(rid) == true end,
			})
			S.ctx.group_dim = function(rid, body, level) return gh:dim(rid, body, level) == true end
			S.ctx.group_off = hook_off
		end)

		it("sends a stop with no hold running as the grouped_light dimming_delta stop alone", function()
			add_relax()
			assert.is_true(S:dim({ rid = F.scene_rids.relax, device_id = "2001", direction = "stop", level = "42" }))
			assert.same({}, puts, "after the queue's debounce")
			debounce_ends()
			assert.equal(1, #puts)
			assert.equal(F.grouped_light_rids.living_room, puts[1].rid)
			assert.same({ dimming_delta = { action = "stop" } }, puts[1].body, "no level written")
			puts[1].done({ ok = true, code = 200 })
			assert.equal(1, #puts, "nothing follows an accepted stop")
			assert.is_false(q:busy())
		end)

		it("writes the stop's level only when Hue refuses the stop", function()
			add_relax()
			S:dim({ rid = F.scene_rids.relax, direction = "stop", level = "42" })
			debounce_ends()
			puts[1].done({ ok = false, code = 400, err = "HTTP 400" })
			assert.equal(2, #puts)
			assert.same({ on = { on = true }, dimming = { brightness = 42 } }, puts[2].body)
			assert.is_true(saw_log("the bridge refused the dim stop; setting 42 % instead"))
		end)

		it("sends a tap's off as on false with its duration past an empty bucket, and a stop during the fade after it",
			function()
			add_relax()
			S:on_container(container(F.events.scene_recalled))
			-- A slider drag on three other groups empties the bucket (burst 3).
			for i = 1, 3 do
				q:set("other-" .. i, { brightness = 10 * i })
			end
			debounce_ends()
			assert.equal(3, #puts)
			puts = {}
			assert.is_true(S:off({ rid = F.scene_rids.relax, duration = "3000", urgent = "true" }))
			debounce_ends()
			assert.equal(1, #puts, "urgent: no wait for a token")
			assert.same({ on = { on = false }, dynamics = { duration = 3000 } }, puts[1].body)
			assert.is_true(saw_log("grouped_light " .. F.grouped_light_rids.living_room:sub(1, 8)
				.. " off over 3000 ms (urgent)"))
			puts[1].done({ ok = true, code = 200 })
			S:dim({ rid = F.scene_rids.relax, direction = "stop", level = "35" })
			debounce_ends()
			assert.equal(2, #puts)
			assert.same({ dimming_delta = { action = "stop" } }, puts[2].body, "S4: the lamps stay lit where they are")
		end)

		it("sends a plain off as before: on false, no duration, paced by the bucket", function()
			add_relax()
			for i = 1, 3 do
				q:set("other-" .. i, { brightness = 10 * i })
			end
			debounce_ends()
			puts = {}
			assert.is_true(S:off({ rid = F.scene_rids.relax }))
			debounce_ends()
			assert.same({}, puts, "it waits for a token")
			c4.advance(999)
			assert.same({}, puts)
			c4.advance(1)
			assert.equal(1, #puts)
			assert.same({ on = { on = false } }, puts[1].body)
		end)
	end)

	describe("level (HUE_SCENE_LEVEL)", function()
		local function level(value, rate)
			return S:level({ rid = F.scene_rids.relax, device_id = "2001", level = value, rate = rate })
		end

		it("moves the group up or down from its known level by a relative dimming_delta over the rate", function()
			add_relax({ grouped = grouped_lights({ living_room = true }) })
			c4.sent = {}
			local n = #c4.transfers
			assert.is_true(level("75", "400"))
			assert.same({ rid = F.grouped_light_rids.living_room, body = { dimming_delta = { action = "up",
				brightness_delta = 25 }, dynamics = { duration = 400 } } }, dims[1])
			S:on_container(container(grouped_light_event("living_room", nil, 56.69)))
			assert.is_true(level("75", "0"))
			assert.same({ dimming_delta = { action = "up", brightness_delta = 18.31 }, dynamics = { duration = 0 } },
				dims[2].body, "from the level Hue reported last, rounded to 2 decimals")
			assert.is_true(level("20.5", "1500"))
			assert.same({ dimming_delta = { action = "down", brightness_delta = 54.5 }, dynamics = { duration = 1500 } },
				dims[3].body, "from the previous move's target until Hue reports again")
			assert.equal(n, #c4.transfers, "no transfer of its own")
			assert.same({}, sets)
			assert.same({}, sent_to(2001, "HUE_SCENE_STATE"), "no STATE")
		end)

		it("queues nothing for a difference under 0.5 and returns false", function()
			add_relax({ grouped = grouped_lights({ living_room = true }) })
			assert.is_false(level("50.4", "400"))
			assert.is_false(level("49.6", "400"))
			assert.is_false(level("50", "400"))
			assert.same({}, dims)
			assert.same({}, sets)
			assert.is_true(level("50.5", "400"))
			assert.same({ action = "up", brightness_delta = 0.5 }, dims[1].body.dimming_delta)
		end)

		it("clamps the level to 1-100 and the rate to 0-6000000, a missing rate is 0", function()
			add_relax({ grouped = grouped_lights({ living_room = true }) })
			assert.is_true(level("150", "99999999"))
			assert.same({ dimming_delta = { action = "up", brightness_delta = 50 }, dynamics = { duration = 6000000 } },
				dims[1].body)
			assert.is_true(level("0", "-5"))
			assert.same({ dimming_delta = { action = "down", brightness_delta = 99 }, dynamics = { duration = 0 } },
				dims[2].body, "from the clamped 100 the first move assumed")
			assert.is_true(level("10"))
			assert.equal(0, dims[3].body.dynamics.duration)
		end)

		it("falls back to an absolute group_set with brightness and rate when the group's level is unknown", function()
			add_relax()
			assert.is_true(level("40", "1500"))
			assert.same({ { rid = F.grouped_light_rids.living_room, fields = { brightness = 40, rate = 1500 } } }, sets)
			assert.same({}, dims)
			assert.is_true(saw_log("group level unknown"))
			assert.equal(40, S.group_level[F.grouped_light_rids.living_room], "the target is assumed until Hue reports")
			S.group_level[F.grouped_light_rids.living_room] = nil
			assert.is_true(level("0.2"))
			assert.same({ brightness = 1, rate = 0 }, sets[2].fields)
		end)

		it("returns false when nothing was queued, for a gone scene, a group without grouped_light or bad params", function()
			add_relax({ grouped = grouped_lights({ living_room = true }) })
			S.ctx.group_dim = function() return false end
			assert.is_false(level("80", "400"))
			assert.is_true(saw_log("level of Relax (device 2001): nothing queued"))
			S.ctx.group_dim = function(rid, body) dims[#dims + 1] = { rid = rid, body = body }; return true end
			assert.is_false(level("loud", "400"))
			assert.is_true(saw_log("bad level loud"))
			-- #486 (C-3): infinity is no level either (it used to become 100).
			assert.is_false(level("inf", "400"))
			assert.is_false(level("nan", "400"))
			assert.is_false(level("bad\nline", "400"))
			assert.is_true(saw_log("bad level badline"), "one log line, whatever the value holds (#489)")
			assert.same({}, dims)
			assert.is_false(level(nil, "400"))
			assert.is_false(S:level({ rid = "nope", level = "80" }))
			assert.is_false(S:level({ level = "80" }))
			S:on_container(container(F.events.scene_deleted))
			assert.is_false(level("80", "400"))
			assert.is_true(saw_log("level of Relax (device 2001) ignored: scene not on the bridge"))

			resync({ attic = true })
			L.reg:set_room_mapping(F.group_rids.attic, { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage", hue_name = "Attic",
				type = "zone" })
			S:add_scene(ATTIC_RID, nil, done)
			assert.is_false(S:level({ rid = ATTIC_RID, level = "80", rate = "400" }))
			assert.is_true(saw_log("level of Dusty (device 2002) ignored: its group has no grouped_light"))
			assert.same({}, dims)
			assert.same({}, sets)
		end)

		it("without group_set in ctx logs and returns false", function()
			S = scenes.new({ http = http_ctx, now = function() return now end, lights = L })
			resync()
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.is_false(level("40", "0"))
			assert.is_true(saw_log("no group_set in ctx"))
		end)
	end)

	describe("off", function()
		it("turns the scene's group off through group_off once and reports inactive", function()
			add_relax()
			S:on_container(container(F.events.scene_recalled))
			c4.sent = {}
			assert.is_true(S:off({ rid = F.scene_rids.relax }))
			assert.same({ F.grouped_light_rids.living_room }, offs)
			assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
				params = { rid = F.scene_rids.relax, active = "inactive", reason = "recall" } } }, c4.sent)
			assert.equal("inactive", S:scene(F.scene_rids.relax).active)
			assert.equal(#c4.transfers, 3, "no transfer of its own")
		end)

		it("reports inactive without a call for a group without grouped_light, a gone scene or an unknown rid", function()
			resync({ attic = true })
			L.reg:set_room_mapping(F.group_rids.attic, { c4_room_id = GARAGE_ROOM, c4_room_name = "Garage", hue_name = "Attic",
				type = "zone" })
			S:add_scene(ATTIC_RID, nil, done)
			assert.equal("Added Dusty to Garage (device 2001)", last_result().text)
			assert.equal("Attic Dusty", c4.added[1].name)
			c4.sent = {}
			assert.is_false(S:off({ rid = ATTIC_RID }))
			assert.same({}, offs)
			assert.equal("inactive", c4.sent[1].params.active)
			assert.is_true(saw_log("its group has no grouped_light; reporting inactive"))

			S:add_scene(F.scene_rids.relax, nil, done)
			S:on_container(container(F.events.scene_deleted))
			c4.sent = {}
			assert.is_false(S:off({ rid = F.scene_rids.relax }))
			assert.same({}, offs)
			assert.equal("inactive", c4.sent[1].params.active)
			assert.is_false(S:off({ rid = "nope" }))
			assert.is_false(S:off({}))
			assert.equal(1, #c4.sent)
		end)

		describe("a tap's off (#421 S-D2, S-D6)", function()
			local calls

			before_each(function()
				calls = {}
			end)

			local function capture(...)
				calls[#calls + 1] = { n = select("#", ...), ... }
				return true
			end

			it("passes its duration and urgency to group_off as { rate, urgent } and reports inactive", function()
				add_relax()
				S:on_container(container(F.events.scene_recalled))
				S.ctx.group_off = capture
				c4.sent = {}
				assert.is_true(S:off({ rid = F.scene_rids.relax, device_id = "2001", duration = "3000", urgent = "true" }))
				assert.equal(1, #calls)
				assert.equal(F.grouped_light_rids.living_room, calls[1][1])
				assert.same({ rate = 3000, urgent = true }, calls[1][2])
				assert.is_true(saw_log("off for Relax (device 2001): grouped_light "
					.. F.grouped_light_rids.living_room:sub(1, 8) .. " off over 3000 ms (urgent)"))
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
					params = { rid = F.scene_rids.relax, active = "inactive", reason = "recall" } } }, c4.sent)
				assert.equal("inactive", S:scene(F.scene_rids.relax).active)
				assert.equal(3, #c4.transfers, "no transfer of its own")
			end)

			it("clamps the duration as a recall's and passes each part only when given", function()
				add_relax()
				S.ctx.group_off = capture
				local cases = {
					{ { duration = "99999999" }, { rate = 6000000 } },
					-- Infinity is no duration since #486 (C-3): dropped, not clamped.
					{ { duration = "1e400", urgent = "true" }, { urgent = true } },
					{ { duration = "0.4" }, { rate = 0 } },
					{ { urgent = true }, { urgent = true } },
					{ { duration = "-5", urgent = "true" }, { urgent = true } },
					{ { duration = "soon", urgent = "false" }, nil },
				}
				for i, case in ipairs(cases) do
					local params = case[1]
					params.rid = F.scene_rids.relax
					assert.is_true(S:off(params))
					assert.same(case[2], calls[i][2], tostring(i))
				end
			end)

			it("leaves an off without a duration or urgency as it was: group_off with no options", function()
				add_relax()
				S.ctx.group_off = capture
				for _, params in ipairs({ { rid = F.scene_rids.relax }, { rid = F.scene_rids.relax, duration = "0" },
					{ rid = F.scene_rids.relax, duration = "", urgent = "" } }) do
					assert.is_true(S:off(params))
					assert.is_nil(calls[#calls][2])
				end
				assert.is_true(saw_log("grouped_light " .. F.grouped_light_rids.living_room:sub(1, 8) .. " off"))
				assert.is_false(saw_log(" off over"))
				assert.is_false(saw_log("(urgent)"))
			end)

			it("reports the unchanged state when the timed off could queue nothing", function()
				add_relax()
				S:on_container(container(F.events.scene_recalled))
				S.ctx.group_off = function() return false end
				c4.sent = {}
				assert.is_false(S:off({ rid = F.scene_rids.relax, duration = "3000", urgent = "true" }))
				assert.equal("static", c4.sent[1].params.active)
				assert.is_true(saw_log("nothing queued; state unchanged"))
			end)
		end)
	end)

	-- #428 D8 (docs/offline-design.md §6.2): a recall or activation that
	-- fails is answered "undelivered" from a 1 ms timer; a failed PUT on a
	-- grouped_light (the group queue's on_undelivered) is answered with
	-- HUE_SCENE_GROUP, the cached on and level, to every linked scene on it.
	describe("undelivered (#428 D8)", function()
		local RELAX, G_LIVING = F.scene_rids.relax, F.grouped_light_rids.living_room

		-- bridge_request's refusals call back at once, inside the device's own
		-- HUE_SCENE_RECALL (offline-design §1.4).
		local function refuse_at_once()
			S.ctx.http = function(_, cb)
				return cb({ ok = false, err = "bridge identity not verified yet" })
			end
		end

		local function states_sent()
			local out = {}
			for _, m in ipairs(c4.sent) do
				if m.command == "HUE_SCENE_STATE" then out[#out + 1] = m end
			end
			return out
		end

		describe("recall", function()
			it("answers a refusal given inside the recall from a 1 ms timer, never at once", function()
				add_relax()
				refuse_at_once()
				c4.sent = {}
				assert.is_true(S:recall({ rid = RELAX, action = "active" }))
				assert.same({}, c4.sent, "nothing inside the device's own message")
				assert.is_true(saw_log("Relax (device 2001): Recall failed: bridge identity not verified yet"))
				assert.equal(1, c4.fire_timers_of(1))
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
					params = { rid = RELAX, active = S:current_active(RELAX), reason = "undelivered" } } }, c4.sent)
			end)

			it("answers with the status the bridge last reported, not the one asked for", function()
				add_relax()
				S:on_container(container(F.events.scene_recalled))  -- static
				refuse_at_once()
				c4.sent = {}
				S:recall({ rid = RELAX, action = "dynamic_palette" })
				c4.fire_timers_of(1)
				assert.equal("static", c4.sent[1].params.active)
				assert.equal("undelivered", c4.sent[1].params.reason)
			end)

			it("sends nothing when an OFF of the scene came before the timer", function()
				add_relax()
				refuse_at_once()
				S:recall({ rid = RELAX })
				c4.sent = {}
				assert.is_true(S:off({ rid = RELAX }))
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
					params = { rid = RELAX, active = "inactive", reason = "recall" } } }, c4.sent)
				c4.fire_timers_of(1)
				assert.equal(1, #c4.sent, "the failed recall's answer is stale")
			end)

			it("sends nothing when the scene was forgotten before the timer", function()
				add_relax()
				refuse_at_once()
				S:recall({ rid = RELAX })
				S:forget(2001)
				c4.sent = {}
				c4.fire_timers_of(1)
				assert.same({}, states_sent())
			end)

			it("keeps reason recall and no timer for a recall the bridge took", function()
				add_relax()
				c4.sent = {}
				S:recall({ rid = RELAX, action = "active" })
				c4.last_transfer():respond(200, '{"data":[{"rid":"' .. RELAX .. '","rtype":"scene"}],"errors":[]}')
				assert.equal("recall", c4.sent[1].params.reason)
				assert.equal(0, c4.fire_timers_of(1))
				assert.equal(1, #c4.sent)
			end)

			it("survives a send that raises in the timer", function()
				add_relax()
				refuse_at_once()
				S:recall({ rid = RELAX })
				S.ctx.send = function() error("boom") end
				assert.equal(1, c4.fire_timers_of(1))
				assert.is_true(saw_log("undelivered recall failed: "))
			end)
		end)

		describe("group (HUE_SCENE_GROUP)", function()
			-- Relax (2001) and Savanna sunset (2002) in the Living Room,
			-- Concentrate (2003) in the Garage.
			local function add_three(opts)
				resync(opts)
				S:add_all_of_group(F.group_rids.living_room, done)
				S:add_scene(F.scene_rids.concentrate, nil, done)
				c4.sent = {}
			end

			it("tells every linked scene on that grouped_light its cached on and level, reason undelivered", function()
				add_three({ grouped = grouped_lights({ living_room = true, garage = false }) })
				assert.equal(2, S:undelivered_group(G_LIVING))
				assert.same({
					{ id = 2001, command = "HUE_SCENE_GROUP",
						params = { rid = RELAX, on = "true", level = "50", streaming_lamps = "0", reason = "undelivered" } },
					{ id = 2002, command = "HUE_SCENE_GROUP",
						params = { rid = F.scene_rids.savanna, on = "true", level = "50", streaming_lamps = "0",
							reason = "undelivered" } },
				}, c4.sent, "the Garage's scene hears nothing")
			end)

			it("answers a failed OFF with the group still on", function()
				add_relax({ grouped = grouped_lights({ living_room = true }) })
				assert.is_true(S:off({ rid = RELAX }))
				c4.sent = {}
				assert.equal(1, S:undelivered_group(G_LIVING))
				assert.same({ rid = RELAX, on = "true", level = "50", streaming_lamps = "0", reason = "undelivered" },
					c4.sent[1].params)
			end)

			it("puts back the level a failed slider move assumed, and measures the next move from it", function()
				add_relax({ grouped = grouped_lights({ living_room = true }) })
				assert.is_true(S:level({ rid = RELAX, level = "75", rate = "400" }))
				assert.equal(75, S.group_level[G_LIVING], "assumed until Hue reports")
				c4.sent = {}
				S:undelivered_group(G_LIVING)
				assert.equal(50, S.group_level[G_LIVING])
				assert.same({ rid = RELAX, on = "true", level = "50", streaming_lamps = "0", reason = "undelivered" },
					c4.sent[1].params)
				assert.is_true(S:level({ rid = RELAX, level = "60", rate = "0" }))
				assert.same({ action = "up", brightness_delta = 10 }, dims[2].body.dimming_delta, "from 50, not from 75")
				-- The level sent is the group's last sent: Hue reporting the same adds nothing.
				S:undelivered_group(G_LIVING)
				c4.sent = {}
				assert.equal(0, S:on_container(container(grouped_light_event("living_room", nil, 50))))
			end)

			it("keeps a level the bridge reported after the move", function()
				add_relax({ grouped = grouped_lights({ living_room = true }) })
				S:level({ rid = RELAX, level = "75", rate = "400" })
				S:level({ rid = RELAX, level = "80", rate = "400" })
				S:on_container(container(grouped_light_event("living_room", nil, 70)))
				c4.sent = {}
				S:undelivered_group(G_LIVING)
				assert.equal(70, S.group_level[G_LIVING])
				assert.equal("70", c4.sent[1].params.level)
			end)

			it("answers with the reason alone when neither on nor level is known", function()
				add_relax()
				assert.is_true(S:level({ rid = RELAX, level = "40", rate = "0" }))  -- absolute: the level was unknown
				c4.sent = {}
				assert.equal(1, S:undelivered_group(G_LIVING))
				assert.same({ { id = 2001, command = "HUE_SCENE_GROUP", params = { rid = RELAX, reason = "undelivered" } } },
					c4.sent)
				assert.is_nil(S.group_level[G_LIVING], "the assumed 40 is gone")
			end)

			it("tells nobody for a grouped_light no scene is on, an unknown one, or none", function()
				add_three({ grouped = grouped_lights({ living_room = true, garage = false }) })
				assert.equal(0, S:undelivered_group(F.grouped_light_rids.downstairs))
				assert.equal(0, S:undelivered_group("ffffffff-0000-4000-8000-0000000000aa"))
				assert.equal(0, S:undelivered_group(""))
				assert.equal(0, S:undelivered_group(nil))
				assert.same({}, c4.sent)
			end)

			it("reaches the scenes through a real group queue after its debounce, not inside the command", function()
				package.loaded["bridge.commands"] = nil
				local commands = require("bridge.commands")
				local q = commands.new({
					label = "grouped_light", rate_per_sec = 1, burst = 3,
					now = function() return c4.now_ms end,
					send = function(_, _, cb) return cb({ ok = false, err = "bridge identity not verified yet" }) end,
					on_undelivered = function(rid) S:undelivered_group(rid) end,
				})
				S.ctx.group_off = function(rid) q:set(rid, { on = false }); return true end
				add_relax({ grouped = grouped_lights({ living_room = true }) })
				c4.sent = {}
				assert.is_true(S:off({ rid = RELAX }))
				assert.same({ "HUE_SCENE_STATE@2001" }, commands_sent(), "inactive at once, as before")
				c4.fire_timers_of(commands.DEBOUNCE_MS)
				assert.same({ "HUE_SCENE_STATE@2001", "HUE_SCENE_GROUP@2001" }, commands_sent())
				assert.same({ rid = RELAX, on = "true", level = "50", streaming_lamps = "0", reason = "undelivered" },
					c4.sent[2].params)
				q:stop()
			end)
		end)
	end)

	describe("relink", function()
		it("re-points the entry at the new scene, keeping the device, and tells it", function()
			add_relax()
			S:on_container(container(F.events.scene_deleted))
			map_downstairs(LIVING_ROOM, "Living Room")  -- #469 P3: Bright's zone maps to the room device 2001 is in
			c4.sent = {}
			local ok, text = S:relink("2001", F.scene_rids.bright)
			assert.is_true(ok)
			assert.equal("Re-linked device 2001 (was Relax) to Downstairs (zone): Bright", text)
			assert.is_nil(S:entry(F.scene_rids.relax))
			local entry = S:entry(F.scene_rids.bright)
			assert.equal(2001, entry.device_id)
			assert.equal("linked", entry.state)
			assert.equal("Bright", entry.name)
			assert.equal("zone", entry.group_type)
			assert.equal("Downstairs", entry.group_name)
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("Downstairs", c4.sent[1].params.group_name)
			assert.equal("linked", c4.sent[1].params.state)
			assert.equal(2001, c4.persist.hue_scenes[F.scene_rids.bright].device_id)
			assert.equal(0, #c4.renamed)
		end)

		it("refuses bad arguments, unknown devices, held scenes and scenes not on the bridge", function()
			add_relax()
			S:add_scene(F.scene_rids.concentrate, nil, done)
			assert.same({ false, "Not re-linked: pick a device and a scene" }, { S:relink(nil, F.scene_rids.bright) })
			assert.same({ false, "Not re-linked: pick a device and a scene" }, { S:relink(2001, "") })
			assert.same({ false, "Not re-linked: device 999 is not a registered scene" }, { S:relink(999, F.scene_rids.bright) })
			assert.same({ false, "Not re-linked: device 2001 is already linked to Relax" },
				{ S:relink(2001, F.scene_rids.relax) })
			assert.same({ false, "Not re-linked: Concentrate is already linked to device 2002" },
				{ S:relink(2001, F.scene_rids.concentrate) })
			assert.same({ false, "Not re-linked: scene nope is not on the bridge (Diagnostics ▸ Read everything from the "
				.. "bridge now, then try again)" },
				{ S:relink(2001, "nope") })
		end)
	end)

	describe("forget", function()
		it("removes the entry, unbinds, tells the device, and lists the scene under Add Scene again", function()
			add_relax()
			c4.sent = {}
			local ok, text = S:forget("2001")
			assert.is_true(ok)
			assert.equal("Forgot Relax (device 2001): unbound and left in the project for you to delete; "
				.. "the Hue scene is listed under Add From Hue again", text)
			assert.is_nil(S:entry(F.scene_rids.relax))
			assert.same({ { id = 2001, command = "HUE_SCENE_FORGOTTEN",
				params = { rid = F.scene_rids.relax, name = "Relax" } } }, c4.sent)
			assert.same({ { 2001, 1 } }, c4.calls_to("Unbind"))
			assert.is_nil(c4.persist.hue_scenes[F.scene_rids.relax])
			assert.is_nil(c4.persist.hue_scene_tombstones[F.scene_rids.relax], "forget leaves no tombstone")
			assert.equal("Living Room: Relax", text_of(S:picker_scenes(), F.scene_rids.relax))
			assert.same({ false, "Not forgotten: pick a device first" }, { S:forget(nil) })
			assert.same({ false, "Not forgotten: device 2001 is not a registered scene" }, { S:forget(2001) })
		end)

		it("forget_request from the device: by device id, by rid, and a stranger is told so", function()
			add_relax()
			S:add_scene(F.scene_rids.concentrate, nil, done)
			c4.sent = {}
			assert.is_true((S:forget_request({ rid = F.scene_rids.relax, device_id = "2001" })))
			assert.is_true((S:forget_request({ rid = F.scene_rids.concentrate })))
			assert.equal(0, S:count())
			local ok, text = S:forget_request({ rid = "x", device_id = "2099", name = "Ghost" })
			assert.is_false(ok)
			assert.equal("Not forgotten: device 2099 is not a registered scene (told it so)", text)
			assert.same({ id = 2099, command = "HUE_SCENE_FORGOTTEN", params = { rid = "x", name = "Ghost" } },
				c4.sent[#c4.sent])
			assert.same({ false, "Not forgotten: the scene device named no device" }, { S:forget_request({}) })
		end)

		it("remembers the device: its hello is answered HUE_SCENE_FORGOTTEN and never adopted, after a restart too "
			.. "(#47 F8)", function()
			add_relax()
			now = T0 + 5
			S:forget(2001)
			assert.same({ ["2001"] = { rid = F.scene_rids.relax, name = "Relax", at = T0 + 5 } },
				c4.persist.hue_scene_forgotten)
			-- Its unbind failed, or the owner bound it again: its hello still names the scene.
			c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
			c4.sent = {}
			assert.is_false(S:hello(F.scene_rids.relax, { device_id = "2001", name = "Relax" }))
			assert.same({ { id = 2001, command = "HUE_SCENE_FORGOTTEN", params = { rid = F.scene_rids.relax,
				name = "Relax" } } }, c4.sent)
			assert.is_nil(S:entry(F.scene_rids.relax))
			assert.is_nil(S.announced[2001], "neither an announcement nor a claim")
			assert.equal("None", S:attention())
			assert.is_true(saw_log("device 2001 said hello for " .. F.scene_rids.relax .. ", but Forget Scene let it go"))
			-- A restart reads the mark back; a hello without a rid is told the one it had.
			c4.calls = {}
			S = new_scenes()
			S:load()
			resync()
			c4.sent = {}
			assert.is_false(S:hello(nil, { device_id = "2001" }))
			assert.is_false(S:hello(F.scene_rids.relax, { device_id = "2001" }))
			assert.same({ "HUE_SCENE_FORGOTTEN@2001", "HUE_SCENE_FORGOTTEN@2001" }, commands_sent())
			assert.equal(F.scene_rids.relax, c4.sent[1].params.rid)
			assert.is_nil(S:entry(F.scene_rids.relax))
			assert.equal("Living Room: Relax", text_of(S:picker_scenes(), F.scene_rids.relax), "listed under Add Scene")
			assert.same({}, c4.calls_to("PersistSetValue"), "nothing written: neither the registry nor the mark changed")
		end)

		it("Link Devices brings a forgotten device back by the rid it had; a goodbye or its deletion drops the mark",
			function()
			add_relax()
			S:forget(2001)
			c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
			c4.sent = {}
			assert.equal("Linked 1 scene device: Relax (device 2001) to Living Room: Relax by its rid", S:link_devices())
			assert.equal(2001, S:entry(F.scene_rids.relax).device_id)
			assert.same({}, c4.persist.hue_scene_forgotten)
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			c4.sent = {}
			assert.is_true(S:hello(F.scene_rids.relax, { device_id = "2001" }), "answered as any registered device")
			-- Forgotten again, then deleted in Composer: its goodbye takes the mark along.
			S:forget(2001)
			assert.is_not_nil(c4.persist.hue_scene_forgotten["2001"])
			assert.is_nil(S:goodbye({ rid = F.scene_rids.relax, device_id = "2001" }))
			assert.same({}, c4.persist.hue_scene_forgotten)
			-- One forgotten and deleted while the bridge was not watching: the next reconcile drops its mark.
			S:add_scene(F.scene_rids.concentrate, nil, done)  -- device 2002
			S:add_scene(F.scene_rids.savanna, nil, done)      -- device 2003 keeps the project's scene devices known
			S:forget(2002)
			assert.is_not_nil(c4.persist.hue_scene_forgotten["2002"])
			S:reconcile()
			assert.is_not_nil(c4.persist.hue_scene_forgotten["2002"], "still in the project")
			fake.project.devices[2002] = nil
			S:reconcile()
			assert.same({}, c4.persist.hue_scene_forgotten)
		end)
	end)

	describe("link_devices", function()
		it("reads Director's nil for the bound devices as none bound: it only adds (#48 item 14)", function()
			resync()
			assert.is_nil(C4:GetBoundConsumerDevices(15, 1), "Director's null: nothing bound")
			assert.equal("No scene devices are bound to this bridge", S:link_devices())
			S.ctx.project.bound = function() error("boom") end
			assert.equal("Not linked: the bound-device lookup failed (see the Lua output)", S:link_devices())
		end)

		it("counts only hue_scene devices among the bound ones", function()
			resync()
			c4:Bind(15, 1, 4242, 1, "HUE_BRIDGE")  -- a light
			fake.project.devices[4242] = { name = "Lamp", room_id = LIVING_ROOM, c4i = "hue_light.c4z",
				driver_name = "Hue Light" }
			assert.equal("No scene devices are bound to this bridge", S:link_devices())
			S:add_scene(F.scene_rids.relax, nil, done)
			assert.equal("All 1 bound scene devices are registered", S:link_devices())
		end)

		it("adopts by announced rid, by Composer name, by the zone creation name, and reports the rest", function()
			resync()
			-- #469 S3: the devices sit in the Living Room, so their names are
			-- matched among the scenes of the groups mapped there.
			map_downstairs(LIVING_ROOM, "Living Room")
			for id, name in pairs({ [2091] = "Whatever", [2092] = "Savanna sunset", [2093] = "Downstairs Nightlight",
				[2094] = "Mystery", [2095] = "Bright", [2096] = "Bright" }) do
				fake.project.devices[id] = { name = name, room_id = LIVING_ROOM, c4i = "hue_scene.c4z", driver_name = "Hue Scene" }
				c4:Bind(15, 1, id, 1, "HUE_BRIDGE")
			end
			S:hello(F.scene_rids.relax, { device_id = "2091", name = "Relax" })  -- adopted at once by its hello
			c4.sent = {}
			S.registry[F.scene_rids.relax] = nil  -- pretend the registry was lost; the hello was remembered
			S.reg.lights[F.scene_rids.relax] = nil
			local text = S:link_devices()
			assert.equal("Linked 3 scene devices: Whatever (device 2091) to Living Room: Relax by its rid, "
				.. "Savanna sunset (device 2092) to Living Room: Savanna sunset by name, "
				.. "Downstairs Nightlight (device 2093) to Downstairs (zone): Nightlight by name; "
				.. "not linked 3: Mystery (device 2094): no unimported scene of a Hue room mapped to Living Room has that name; "
				.. "rename the device in Composer to the Hue scene's exact name, or move the device to its scene's mapped "
				.. "room, and run Link Device again; "
				.. "Bright (device 2095): 2 bound devices share that name; rename one in Composer and run Link Device again; "
				.. "Bright (device 2096): 2 bound devices share that name; rename one in Composer and run Link Device again",
				text)
			assert.equal(2091, S:entry(F.scene_rids.relax).device_id)
			assert.equal(2092, S:entry(F.scene_rids.savanna).device_id)
			assert.equal(2093, S:entry(F.scene_rids.nightlight).device_id)
			assert.same({ "HUE_SCENE_CONFIGURE@2091", "HUE_SCENE_STATE@2091", "HUE_SCENE_CONFIGURE@2092", "HUE_SCENE_STATE@2092",
				"HUE_SCENE_CONFIGURE@2093", "HUE_SCENE_STATE@2093" }, commands_sent())
		end)

		it("reports a device whose announced rid another device holds", function()
			add_relax()
			fake.project.devices[2099] = { name = "Relax", room_id = LIVING_ROOM, c4i = "hue_scene.c4z",
				driver_name = "Hue Scene" }
			c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
			S:hello(F.scene_rids.relax, { device_id = "2099" })
			assert.equal("Not linked 1: Relax (device 2099) announces Relax, which device 2001 holds "
				.. "(Forget Device on one of them)", S:link_devices())
		end)

		it("uses the hellos when the project lookup is unavailable", function()
			resync()
			S = new_scenes({ project = { devices = function() return nil end } })
			S:load()
			resync()
			c4:Bind(15, 1, 2091, 1, "HUE_BRIDGE")
			c4:Bind(15, 1, 4242, 1, "HUE_BRIDGE")
			assert.equal("No scene devices are bound to this bridge", S:link_devices())
			S.announced[2091] = { rid = F.scene_rids.relax }
			assert.truthy(S:link_devices():find("^Linked 1 scene device: device 2091 %(device 2091%) to Living Room: Relax "
				.. "by its rid"))
		end)
	end)

	describe("names", function()
		local function import_two()
			add_relax()
			map_downstairs()
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			-- The proxies the fake made for the two devices.
			S.registry[F.scene_rids.relax].proxy_id = 3001
			S.registry[F.scene_rids.nightlight].proxy_id = 3002
		end

		it("compares the Composer name with the creation name and renames through the proxy", function()
			import_two()
			assert.equal("No Composer names differ from the Hue scene names", S:adopt_hue_names())
			assert.same({}, S:name_differences())
			fake.project.devices[3001].name = "My Relax"
			fake.project.devices[3002].name = "Nightlight"
			local diffs = S:name_differences()
			assert.equal(2, #diffs)
			assert.equal("Downstairs Nightlight", diffs[1].expected)
			assert.equal("2 Hue scene names differ from the Composer names: Nightlight is Downstairs Nightlight in Hue, "
				.. "My Relax is Relax in Hue (Resolve Names)", S:attention())
			assert.equal("Renamed 2 scene devices: Nightlight → Downstairs Nightlight (device 2002), "
				.. "My Relax → Relax (device 2001)", S:adopt_hue_names())
			assert.same({ { id = 3002, name = "Downstairs Nightlight" }, { id = 3001, name = "Relax" } }, c4.renamed)
			assert.equal("None", S:attention())
		end)

		it("accepts differences until the Hue name changes, and skips devices without a proxy id", function()
			import_two()
			fake.project.devices[3001].name = "My Relax"
			assert.equal("Accepted 1 scene name difference: My Relax (Hue: Relax)", S:accept_names())
			assert.equal("Relax", c4.persist.hue_scenes[F.scene_rids.relax].name_dismissed)
			assert.equal("None", S:attention())
			assert.equal("No Composer names differ from the Hue scene names", S:accept_names())
			S:on_container(container(F.events.scene_renamed))
			assert.equal("1 Hue scene name differs from the Composer names: My Relax is Chill in Hue "
				.. "(Resolve Names)", S:attention())
			S.registry[F.scene_rids.relax].proxy_id = nil
			-- Without a proxy id the protocol device's own name ("Relax", as AddDevice named it) is compared.
			assert.equal("Not renamed 1: Relax (device 2001): no proxy id known", S:adopt_hue_names())
		end)
	end)

	-- Security review 2026-10-25 finding 8: AddDevice, Adopt Hue Names and
	-- the names a scene device shows (HUE_SCENE_CONFIGURE, the slot name,
	-- HUE_SCENE_FORGOTTEN) get display names; the registry keeps Hue's own.
	-- bridge/owner_spec.lua has the upgrade cases.
	describe("the names sync's hooks and suggestions (1.2, bridge/names.lua, §3.2 M9)", function()
		local NEW_RELAX = "5e4d3c2b-0000-4000-8000-00000000s0a1"

		-- Relax made again in the Hue app under a new rid (same name, same room).
		local function relax_again()
			local item
			for _, it in ipairs(json.decode(F.scene).data) do
				if it.id == F.scene_rids.relax then item = it end
			end
			item.id = NEW_RELAX
			return { type = "add", data = { item } }
		end

		it("gives the Composer form of each scene and the PUT that names it", function()
			resync()
			map_downstairs()
			S:add_scene(F.scene_rids.relax, nil, done)
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			local relax, night = S.registry[F.scene_rids.relax], S.registry[F.scene_rids.nightlight]
			assert.same({ smart = false }, S:name_form(F.scene_rids.relax, relax))
			assert.same({ smart = false, prefix = "Downstairs " }, S:name_form(F.scene_rids.nightlight, night))
			assert.same({ { method = "PUT", path = "/clip/v2/resource/scene/" .. F.scene_rids.relax,
				body = { metadata = { name = "Chill" } } } }, S:name_requests(F.scene_rids.relax, "Chill"))
			S.registry[F.scene_rids.relax].kind = "smart_scene"
			assert.same({ smart = true }, S:name_form(F.scene_rids.relax, relax))
			assert.equal("/clip/v2/resource/smart_scene/" .. F.scene_rids.relax,
				S:name_requests(F.scene_rids.relax, "Evening")[1].path)
			assert.is_nil(S:name_requests("nope", "x"))
		end)

		it("tells the names sync of a Hue rename, the pass after a resync, a re-link and a forget", function()
			local calls = {}
			S:set_names(setmetatable({}, { __index = function(_, method)
				return function(_, ...) calls[#calls + 1] = { method, ... } end
			end }))
			add_relax()
			calls = {}
			S:on_container(container(F.events.scene_renamed))
			assert.same({ { "on_hue_name", "scene", F.scene_rids.relax } }, calls)
			calls = {}
			resync()  -- the fixture names it Relax again: told too, and names ignores it while the resync runs
			assert.same({ "pass", "scene" }, calls[#calls])
			calls = {}
			S:on_container(container(F.events.scene_deleted))
			map_downstairs(LIVING_ROOM, "Living Room")  -- #469 P3: Bright's zone maps to the room device 2001 is in
			assert.is_true((S:relink(2001, F.scene_rids.bright)))
			assert.same({ "relinked", "scene", F.scene_rids.relax, F.scene_rids.bright }, calls[1])
			S:forget(2001)
			assert.same({ "forgotten", "scene", F.scene_rids.bright }, calls[2])
		end)

		it("S4: a scene deleted and made again under its name in its room is suggested, never re-linked by itself",
			function()
			add_relax()
			S:on_container(container(F.events.scene_deleted))
			S:on_container(relax_again())
			resync({ body = F.scene:gsub(F.scene_rids.relax:gsub("%W", "%%%0"), NEW_RELAX) })
			assert.equal("gone", S.registry[F.scene_rids.relax].state)
			assert.is_nil(S.registry[NEW_RELAX])
			local s = S:suggestions()
			assert.equal(1, #s)
			assert.same({ 2001, NEW_RELAX, "same name in the same group", true }, { s[1].device_id, s[1].rid, s[1].why,
				s[1].apply })
			-- The Hue thing only: Link Device's row names the device and adds the reason (§4 finding 5).
			assert.equal("Living Room: Relax", s[1].text)
		end)

		it("S4 after a bridge reset: the same group is the same rid or, failing that, the same group name and type "
			.. "(§4 finding 9)", function()
			add_relax()
			S:on_container(container(F.events.scene_deleted))
			-- The Living Room made again (a new rid), with Relax in it under a new rid.
			local NEW_ROOM = "7d6c5b4a-0000-4000-8000-00000000r0a1"
			local function reset(room_name)
				local rooms = replace(F.room, F.group_rids.living_room, NEW_ROOM)
				if room_name then rooms = replace(rooms, '"name":"Living Room"', '"name":"' .. room_name .. '"') end
				L:absorb({ room = decode_data(rooms), zone = decode_data(F.zone), bridge_home = decode_data(F.bridge_home) })
				resync({ body = replace(replace(F.scene, F.scene_rids.relax, NEW_RELAX), F.group_rids.living_room, NEW_ROOM) })
			end
			reset()
			assert.equal("gone", S.registry[F.scene_rids.relax].state)
			local s = S:suggestions()
			assert.equal(1, #s)
			assert.same({ 2001, NEW_RELAX, "same name in the same group", true }, { s[1].device_id, s[1].rid, s[1].why,
				s[1].apply })
			-- A group of another name is another group.
			reset("Lounge")
			assert.same({}, S:suggestions())
		end)
	end)

	describe("names that reach Control4 (security review 2026-10-25 finding 8)", function()
		-- The Downstairs zone and its Nightlight scene called at length, with
		-- control characters, in an app paired with the bridge (JSON contents).
		local ZONE = "Downstairs and the landing by the stairs\\n"
		local SCENE = "Nightlight\\t for the long hallway"
		local SCENE_RAW = "Nightlight\t for the long hallway"
		-- "<Zone> <Scene>" as AddDevice gets it: cleaned, and whole at 72
		-- characters (NAME_MAX is 100; two 32-character Hue names make 65).
		local SHOWN = "Downstairs and the landing by the stairs Nightlight for the long hallway"

		before_each(function()
			L = lights.new({ http = http_ctx, now = function() return now end })
			L:absorb({ room = decode_data(F.room), zone = decode_data(replace(F.zone, '"name":"Downstairs"',
				'"name":"' .. ZONE .. '"')), bridge_home = decode_data(F.bridge_home) })
			map_downstairs()  -- #469: the zone's scenes go to the Garage, as these specs add them
			S = new_scenes()
		end)

		local function named_scenes()
			return { body = replace(F.scene, '"name":"Nightlight"', '"name":"' .. SCENE .. '"') }
		end

		it("adds a zone scene under the display name of '<Zone> <Scene>'; its device hears display names", function()
			resync(named_scenes())
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			assert.is_true(last_result().ok)
			assert.equal(SHOWN, c4.added[1].name)
			local configure = sent_to(2001, "HUE_SCENE_CONFIGURE")[1].params
			assert.same({ "Nightlight for the long hallway", "Downstairs and the landing by the stairs" },
				{ configure.name, configure.group_name })
			assert.equal(SCENE_RAW, S:entry(F.scene_rids.nightlight).name, "the registry keeps Hue's name")
		end)

		it("does not list a zone scene an older build created under the raw name; renames to the display name", function()
			resync(named_scenes())
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			S.registry[F.scene_rids.nightlight].proxy_id = 3001
			-- What an older build's AddDevice was given.
			fake.project.devices[3001].name = "Downstairs and the landing by the stairs\n " .. SCENE_RAW
			assert.same({}, S:name_differences())
			assert.equal("None", S:attention())
			fake.project.devices[3001].name = "Hall light"
			assert.equal("Renamed 1 scene device: Hall light → " .. SHOWN .. " (device 2001)", S:adopt_hue_names())
			assert.same({ { id = 3001, name = SHOWN } }, c4.renamed)
		end)

		it("tells a time-based scene's device the display name of its slot scene", function()
			resync(named_scenes())  -- Golden hours over Downstairs, Tuesday's slot 1: Nightlight
			S:add_scene(F.smart_scene_rid, tostring(GARAGE_ROOM), done)
			assert.equal("Downstairs and the landing by the stairs Golden hours", c4.added[1].name)
			assert.equal("Nightlight for the long hallway", sent_to(2001, "HUE_SCENE_CONFIGURE")[1].params.slot_name)
			assert.equal("Nightlight for the long hallway", sent_to(2001, "HUE_SCENE_STATE")[1].params.slot_name)
		end)

		it("tells a forgotten device its display name, from Forget Scene and from an older build's mark", function()
			resync(named_scenes())
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			c4.sent = {}
			assert.is_true((S:forget(2001)))
			assert.same({ rid = F.scene_rids.nightlight, name = "Nightlight for the long hallway" },
				sent_to(2001, "HUE_SCENE_FORGOTTEN")[1].params)
			S.forgotten[2001].name = SCENE_RAW  -- a mark an older build kept holds Hue's raw name
			c4.sent = {}
			S:hello(F.scene_rids.nightlight, { device_id = "2001" })
			assert.same({ rid = F.scene_rids.nightlight, name = "Nightlight for the long hallway" },
				sent_to(2001, "HUE_SCENE_FORGOTTEN")[1].params)
		end)
	end)

	describe("pickers", function()
		it("picker_scenes groups by room label then name, marks dynamic scenes, lists deleted ones last", function()
			assert.same({ { text = "(no scenes fetched yet; Diagnostics ▸ Read everything from the bridge "
				.. "now)", value = "" } }, S:picker_scenes())
			resync()
			-- The fixture's one time-based scene, Golden hours over Downstairs, comes
			-- first in its group and marks its two slot scenes.
			assert.same({ "Downstairs (zone): Golden hours (time-based)", "Downstairs (zone): Bright (in Golden hours)",
				"Downstairs (zone): Nightlight (in Golden hours)", "Garage: Concentrate", "Living Room: Relax",
				"Living Room: Savanna sunset (dynamic)" }, texts(S:picker_scenes()))
			assert.same({ F.smart_scene_rid, F.scene_rids.bright, F.scene_rids.nightlight, F.scene_rids.concentrate,
				F.scene_rids.relax, F.scene_rids.savanna }, values(S:picker_scenes()))
			S:add_scene(F.scene_rids.relax, nil, done)
			S:add_scene(F.scene_rids.concentrate, nil, done)
			S:goodbye({ device_id = "2002" })
			assert.same({ "Downstairs (zone): Golden hours (time-based)", "Downstairs (zone): Bright (in Golden hours)",
				"Downstairs (zone): Nightlight (in Golden hours)", "Living Room: Savanna sunset (dynamic)",
				"Garage: Concentrate (deleted from Composer " .. os.date("%Y-%m-%d", T0) .. ")" }, texts(S:picker_scenes()))
			S.reg.lights[F.scene_rids.bright] = { device_id = 11, state = "linked" }
			S.reg.lights[F.scene_rids.nightlight] = { device_id = 12, state = "linked" }
			S.reg.lights[F.scene_rids.savanna] = { device_id = 13, state = "linked" }
			S.reg.lights[F.scene_rids.concentrate] = { device_id = 14, state = "linked" }
			S.reg.lights[F.smart_scene_rid] = { device_id = 15, state = "linked", kind = "smart_scene" }
			assert.same({ { text = "(every scene on the bridge is imported)", value = "" } }, S:picker_scenes())
		end)

		it("replaces commas in names and labels with spaces", function()
			resync({ body = F.scene:gsub('"name":"Relax"', '"name":"Relax, please"') })
			assert.equal("Living Room: Relax  please", text_of(S:picker_scenes(), F.scene_rids.relax))
		end)

		it("picker_groups lists the groups that have scenes with their mapping and counts", function()
			assert.same({ { text = "(no scenes fetched yet; Diagnostics ▸ Read everything from the bridge "
				.. "now)", value = "" } }, S:picker_groups())
			resync()
			assert.same({ "Downstairs (zone) → (unmapped) (2 scenes, 1 time-based)", "Garage → Garage (1 scene)",
				"Living Room → Living Room (2 scenes)" }, texts(S:picker_groups()))
			assert.same({ F.group_rids.downstairs, F.group_rids.garage, F.group_rids.living_room }, values(S:picker_groups()))
			S:add_scene(F.scene_rids.relax, nil, done)
			fake.project.rooms[GARAGE_ROOM] = nil
			assert.same({ "Downstairs (zone) → (unmapped) (2 scenes, 1 time-based)", "Garage → (Control4 room gone) (1 scene)",
				"Living Room → Living Room (2 scenes, 1 imported)" }, texts(S:picker_groups()))
		end)

		it("picker_relink_devices and picker_forget_devices", function()
			assert.same({ { text = "(no gone or unbound scene devices)", value = "" } }, S:picker_relink_devices())
			assert.same({ { text = "(no registered scenes)", value = "" } }, S:picker_forget_devices())
			add_relax()
			map_downstairs()
			S:add_scene(F.scene_rids.nightlight, tostring(GARAGE_ROOM), done)
			S:add_scene(F.scene_rids.concentrate, nil, done)
			assert.same({ "Garage: Concentrate (device 2003)", "Downstairs (zone): Nightlight (device 2002)",
				"Living Room: Relax (device 2001)" }, texts(S:picker_forget_devices()))
			now = T0 + 3600 * 24
			S:on_container(container(F.events.scene_deleted))
			S:on_binding_changed(1, "HUE_BRIDGE", false, 2003)
			local date = os.date("%m-%d", now)
			assert.same({ "Living Room: Relax (device 2001, gone since " .. date .. ")",
				"Garage: Concentrate (device 2003, unbound since " .. date .. ")" }, texts(S:picker_relink_devices()))
			assert.same({ "2001", "2003" }, values(S:picker_relink_devices()))
			assert.same({ "Garage: Concentrate (device 2003) unbound", "Downstairs (zone): Nightlight (device 2002)",
				"Living Room: Relax (device 2001) gone" }, texts(S:picker_forget_devices()))
		end)
	end)

	describe("load and configure_all", function()
		it("configures every bound entry from the persisted record before any GET, group names included", function()
			c4.persist.hue_scenes = {
				[F.scene_rids.relax] = { device_id = 2001, name = "Relax", group_rid = F.group_rids.living_room,
					group_type = "room", group_name = "Living Room", id_v1 = F.scene_id_v1.relax, auto_dynamic = false,
					state = "linked" },
				[F.scene_rids.nightlight] = { device_id = 2002, name = "Nightlight", group_rid = "gone-zone",
					group_type = "zone", group_name = "Cellar", state = "gone", gone_since = T0 - 5, auto_dynamic = "true" },
				[F.scene_rids.bright] = { device_id = 2003, name = "Bright", state = "unbound", unbound_since = T0 - 5 },
			}
			-- No lights instance at all: the group names must come from the entries.
			S = scenes.new({ http = http_ctx, now = function() return now end })
			S:load()
			assert.equal(3, S:count())
			assert.equal(2, S:configure_all())
			assert.same({ "HUE_SCENE_CONFIGURE@2002", "HUE_SCENE_CONFIGURE@2001" }, commands_sent(), "name order")
			assert.same({ rid = F.scene_rids.relax, name = "Relax", group_name = "Living Room", group_type = "room",
				id_v1 = F.scene_id_v1.relax, auto_dynamic = "false", state = "linked", kind = "scene" }, c4.sent[2].params)
			assert.same({ rid = F.scene_rids.nightlight, name = "Nightlight", group_name = "Cellar", group_type = "zone",
				auto_dynamic = "true", state = "gone", gone_since = tostring(T0 - 5), kind = "scene" }, c4.sent[1].params)
			assert.equal("3 imported", S:summary())
			assert.equal("1 scene missing from the bridge: Nightlight (device 2002, since " .. os.date("%Y-%m-%d", T0 - 5)
				.. ") (Link or Forget Device); 1 unbound scene device: Bright (device 2003) (bind it to this bridge in "
				.. "Composer, or Forget Device)", S:attention())
		end)

		it("after load, a resync refreshes the entries from the catalogue and sends CONFIGURE only on change", function()
			c4.persist.hue_scenes = {
				[F.scene_rids.relax] = { device_id = 2001, name = "Old Relax", group_rid = F.group_rids.living_room,
					group_type = "room", group_name = "Living Room", state = "linked" },
			}
			c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
			S:load()
			S:configure_all()
			c4.sent = {}
			resync()
			assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
			assert.equal("Relax", c4.sent[1].params.name)
			assert.equal(F.scene_id_v1.relax, c4.sent[1].params.id_v1)
			assert.equal("Relax", S:entry(F.scene_rids.relax).name)
			assert.equal(2, #c4.calls_to("PersistSetValue"), "one save of the two keys for the whole resync")
		end)
	end)

	-- docs/smart-scenes-design.md: the fixture's three time-based scenes,
	-- "Golden hours" and "Natural light 6" over the Downstairs zone (slots on
	-- Bright and Nightlight) and "Golden hours 4" in the Living Room (07:00
	-- Savanna sunset, the current slot; 16:00 Relax), all inactive.
	describe("time-based scenes", function()
		local SMART = F.smart_scene_rids
		local OK_SMART = '{"data":[{"rid":"x","rtype":"smart_scene"}],"errors":[]}'

		-- A /smart_scene body holding the named fixture items only.
		local function smart_body(keys)
			local items = {}
			for _, key in ipairs(keys) do items[#items + 1] = F.smart_scene_items[key] end
			return '{"errors":[],"data":[' .. table.concat(items, ",") .. ']}'
		end

		-- A one-item update container for a time-based scene.
		local function smart_event(rid, body)
			return '[{"creationtime":"2026-10-24T16:00:00Z","id":"9de116fc-00f2-4a2b-8c3d-0000000000f2","type":"update",'
				.. '"data":[{"id":"' .. rid .. '","type":"smart_scene",' .. body .. '}]}]'
		end

		local function resync_smart(opts)
			opts = opts or {}
			opts.smart = opts.smart or F.smart_scenes
			resync(opts)
		end

		-- Resync, then Add Scene for Golden hours 4 (device 2001, Living Room).
		local function add_living(opts)
			resync_smart(opts)
			S:add_scene(SMART.living, nil, done)
			return 2001
		end

		-- The Living Room's three: Relax 2001, Savanna sunset 2002, Golden hours 2003.
		local function add_living_room(opts)
			resync_smart(opts)
			S:add_all_of_group(F.group_rids.living_room, done)
			c4.sent = {}
		end

		describe("kind, names and messages (Decisions 1, 7, 13, 14)", function()
			it("adds one with its kind, its base name and the current slot in CONFIGURE and STATE", function()
				add_living()
				assert.same({ ok = true, text = "Added Golden hours to Living Room (device 2001)" }, last_result())
				assert.same({ { id = 2001, driver = "hue_scene.c4z", room = LIVING_ROOM, name = "Golden hours" } }, c4.added)
				local entry = S:entry(SMART.living)
				assert.equal("smart_scene", entry.kind)
				assert.equal("Golden hours 4", entry.name, "the registry keeps Hue's name")
				assert.is_false(entry.auto_dynamic)
				assert.equal("smart_scene", c4.persist.hue_scenes[SMART.living].kind)
				assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
				assert.same({ rid = SMART.living, name = "Golden hours", group_name = "Living Room", group_type = "room",
					auto_dynamic = "false", state = "linked", kind = "smart_scene", slot_name = "Savanna sunset",
					slot_start = "07:00" }, c4.sent[1].params)
				assert.same({ rid = SMART.living, active = "inactive", reason = "resync", slot_name = "Savanna sunset",
					slot_start = "07:00" }, c4.sent[2].params)
				assert.equal("5 scenes + 3 time-based on bridge, 1 imported, 7 new", S:summary())
			end)

			it("names a zone one '<Zone> <base name>'; a sunset slot and a slot scene the catalogue lacks", function()
				resync()  -- the default answer: Golden hours over Downstairs, Tuesday's slot 1 (sunset, Nightlight)
				map_downstairs()
				S:add_scene(F.smart_scene_rid, tostring(GARAGE_ROOM), done)
				assert.equal("Added Golden hours to Garage (device 2001)", last_result().text)
				assert.equal("Downstairs Golden hours", c4.added[1].name)
				assert.equal("Nightlight", c4.sent[1].params.slot_name)
				assert.equal("sunset", c4.sent[1].params.slot_start)
				resync_smart()
				S:add_scene(SMART.natural, tostring(GARAGE_ROOM), done)
				assert.equal("Downstairs Natural light", c4.added[2].name, "the app's number dropped")
				assert.equal("Natural light", sent_to(2002, "HUE_SCENE_CONFIGURE")[1].params.name)
				assert.equal("Nightlight", sent_to(2002, "HUE_SCENE_CONFIGURE")[1].params.slot_name)
				c4.sent = {}
				resync_smart({ body = replace(F.scene, F.scene_rids.nightlight, "deadbeef-0000-4000-8000-000000000000") })
				local configure = sent_to(2002, "HUE_SCENE_CONFIGURE")[1].params
				assert.is_nil(configure.slot_name, "its slot scene is not in the catalogue")
				assert.equal("21:00", configure.slot_start)
				assert.same({ rid = SMART.natural, active = "inactive", reason = "resync", slot_start = "21:00" },
					sent_to(2002, "HUE_SCENE_STATE")[1].params)
			end)

			it("configures a persisted entry from the registry before any GET, without a slot", function()
				c4.persist.hue_scenes = { [SMART.living] = { device_id = 2001, name = "Golden hours 4",
					group_rid = F.group_rids.living_room, group_type = "room", group_name = "Living Room", state = "linked",
					kind = "smart_scene" } }
				S:load()
				assert.equal(1, S:configure_all())
				assert.same({ { id = 2001, command = "HUE_SCENE_CONFIGURE", params = { rid = SMART.living,
					name = "Golden hours", group_name = "Living Room", group_type = "room", auto_dynamic = "false",
					state = "linked", kind = "smart_scene" } } }, c4.sent)
				assert.is_true(saw_log("loaded Golden hours 4 (time-based) (device 2001"))
			end)

			it("counts both kinds in the summary, devices of both kinds together", function()
				resync_smart()
				assert.equal("5 scenes + 3 time-based on bridge, 0 imported, 8 new", S:summary())
				S:add_scene(SMART.living, nil, done)
				S:add_scene(F.scene_rids.relax, nil, done)
				S:goodbye({ device_id = "2002" })
				assert.equal("5 scenes + 3 time-based on bridge, 1 imported, 6 new, 1 deleted", S:summary())
			end)

			it("Attention and Adopt Hue Names expect the base name, the zone's name in front", function()
				resync_smart()
				map_downstairs()
				S:add_scene(SMART.living, nil, done)
				S:add_scene(SMART.natural, nil, done)
				S.registry[SMART.living].proxy_id = 3001
				S.registry[SMART.natural].proxy_id = 3002
				assert.same({}, S:name_differences(), "the creation names are the expected names")
				fake.project.devices[3001].name = "Golden hours 4"
				fake.project.devices[3002].name = "Natural light 6"
				assert.equal("2 Hue scene names differ from the Composer names: Golden hours 4 is Golden hours in Hue, "
					.. "Natural light 6 is Downstairs Natural light in Hue (Resolve Names)",
					S:attention())
				assert.equal("Renamed 2 scene devices: Golden hours 4 → Golden hours (device 2001), "
					.. "Natural light 6 → Downstairs Natural light (device 2002)", S:adopt_hue_names())
				assert.same({ { id = 3001, name = "Golden hours" }, { id = 3002, name = "Downstairs Natural light" } },
					c4.renamed)
				assert.equal("None", S:attention())
			end)

			it("adopts a device by the time-based rid it announces; one not on the bridge keeps its announced kind", function()
				resync_smart()
				c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
				assert.is_true(S:hello(SMART.living, { device_id = "2099", name = "Golden hours", kind = "smart_scene" }))
				assert.equal("smart_scene", S:entry(SMART.living).kind)
				assert.equal("Golden hours 4", S:entry(SMART.living).name)
				assert.same({ "HUE_SCENE_CONFIGURE@2099", "HUE_SCENE_STATE@2099" }, commands_sent())
				assert.equal("smart_scene", c4.sent[1].params.kind)
				assert.is_true(saw_log("adopted Golden hours 4 (time-based) (device 2099) from its own persisted rid"))

				c4:Bind(15, 1, 2098, 1, "HUE_BRIDGE")
				assert.is_true(S:hello("vanished", { device_id = "2098", name = "Golden hours", kind = "smart_scene" }))
				assert.equal("gone", S:entry("vanished").state)
				assert.equal("smart_scene", S:entry("vanished").kind)
				assert.equal("smart_scene", sent_to(2098, "HUE_SCENE_CONFIGURE")[1].params.kind)

				c4:Bind(15, 1, 2097, 1, "HUE_BRIDGE")
				assert.is_true(S:hello(F.scene_rids.relax, { device_id = "2097", kind = "smart_scene" }))
				assert.is_nil(S:entry(F.scene_rids.relax).kind, "the catalogue's kind wins over the announced one")
				assert.equal("scene", sent_to(2097, "HUE_SCENE_CONFIGURE")[1].params.kind)
			end)

			it("Link Devices matches the base name and the creation name of time-based scenes", function()
				resync_smart()
				-- In no Control4 room the project names: the name match is not
				-- narrowed to a room's scenes (#469 S3; its own specs narrow it).
				for id, name in pairs({ [2091] = "Downstairs Natural light", [2092] = "Golden hours" }) do
					fake.project.devices[id] = { name = name, room_id = nil, c4i = "hue_scene.c4z", driver_name = "Hue Scene" }
					c4:Bind(15, 1, id, 1, "HUE_BRIDGE")
				end
				assert.equal("Linked 1 scene device: Downstairs Natural light (device 2091) to Downstairs (zone): Natural light "
					.. "(time-based) by name; not linked 1: Golden hours (device 2092): 2 unimported Hue scenes have that name; "
					.. "rename the device in Composer to one Hue scene's exact name and run Link Device again", S:link_devices())
				assert.equal("smart_scene", S:entry(SMART.natural).kind)
			end)
		end)

		describe("state and other_active (Decisions 2 and 10)", function()
			it("mirrors Hue's state, active and inactive, with the current slot", function()
				add_living()
				c4.sent = {}
				assert.equal(1, S:on_container(container(F.events.smart_activated)))
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE", params = { rid = SMART.living, active = "active",
					reason = "event", slot_name = "Savanna sunset", slot_start = "07:00" } } }, c4.sent)
				assert.equal("active", S:smart_scene(SMART.living).state)
				c4.sent = {}
				assert.equal(1, S:on_container(container(F.events.smart_inactive)))
				assert.equal("inactive", c4.sent[1].params.active)
				c4.sent = {}
				assert.equal(0, S:on_container(container(smart_event(SMART.living, '"transition_duration":60000'))),
					"nothing the device shows changed")
				assert.equal(0, S:on_container(container(smart_event(SMART.golden, '"state":"active"'))),
					"another group's scene, nobody imported there")
			end)

			it("becoming active tells every other linked device of its group, time-based ones too", function()
				resync_smart()
				map_downstairs()
				S:add_all_of_group(F.group_rids.downstairs, done)  -- Bright, Nightlight, Golden hours, Natural light
				S:add_scene(F.scene_rids.relax, nil, done)
				c4.sent = {}
				assert.equal(4, S:on_container(container(smart_event(SMART.golden, '"state":"active"'))))
				for _, id in ipairs({ 2001, 2002, 2004 }) do
					assert.same({ { id = id, command = "HUE_SCENE_GROUP", params = { rid = (S.reg:by_device(id)),
						other_active = "true" } } }, sent_to(id), "device " .. id)
				end
				assert.equal("active", sent_to(2003, "HUE_SCENE_STATE")[1].params.active)
				assert.same({}, sent_to(2005), "another group")
				c4.sent = {}
				S:on_container(container(smart_event(SMART.golden, '"state":"inactive"')))
				assert.same({ "HUE_SCENE_STATE@2003" }, commands_sent(), "going inactive tells no one else")
			end)

			it("other_active goes out once per activation, from the event or the answer, whichever comes first", function()
				add_living_room()
				S:on_container(container(F.events.smart_activated))
				c4.sent = {}
				S:on_container(container(smart_event(SMART.living, '"state":"active"')))
				assert.same({ "HUE_SCENE_STATE@2003" }, commands_sent(), "a repeated state is told to the device alone")
				S:on_container(container(F.events.smart_inactive))
				c4.sent = {}
				S:recall({ rid = SMART.living })
				c4.last_transfer():respond(200, OK_SMART)
				assert.same({ "HUE_SCENE_GROUP@2001", "HUE_SCENE_GROUP@2002", "HUE_SCENE_STATE@2003" }, commands_sent(),
					"the answer came before the event")
				c4.sent = {}
				S:on_container(container(F.events.smart_activated))
				assert.same({ "HUE_SCENE_STATE@2003" }, commands_sent(), "the late event adds no other_active")
			end)

			it("its slot scene starting is not other_active to it, but is to the group's other scenes", function()
				add_living_room()
				S:on_container(container(F.events.smart_activated))
				c4.sent = {}
				S:on_container(container(F.events.smart_slot_scene))
				assert.same({ rid = F.scene_rids.relax, other_active = "true" }, sent_to(2001, "HUE_SCENE_GROUP")[1].params)
				assert.equal("static", sent_to(2002, "HUE_SCENE_STATE")[1].params.active)
				assert.same({ { id = 2003, command = "HUE_SCENE_GROUP", params = { rid = SMART.living, on = "true",
					level = "100" } } }, sent_to(2003), "only its group's on and level")
			end)

			it("a time slot starting with its scene in one container: the new slot counts, in either order", function()
				for _, reversed in ipairs({ false, true }) do
					add_living_room()
					S:on_container(container(F.events.smart_activated))
					c4.sent = {}
					local c = container(F.events.smart_next_slot)
					if reversed then c.data = { c.data[2], c.data[1] } end
					S:on_container(c)
					assert.same({ "HUE_SCENE_CONFIGURE", "HUE_SCENE_STATE" }, { sent_to(2003)[1].command, sent_to(2003)[2].command })
					assert.equal(2, #sent_to(2003), "no other_active to the time-based device")
					assert.equal("Relax", sent_to(2003, "HUE_SCENE_CONFIGURE")[1].params.slot_name)
					assert.same({ rid = SMART.living, active = "active", reason = "event", slot_name = "Relax", slot_start = "16:00" },
						sent_to(2003, "HUE_SCENE_STATE")[1].params)
					assert.same({ rid = F.scene_rids.savanna, other_active = "true" }, sent_to(2002, "HUE_SCENE_GROUP")[1].params)
					assert.equal("static", sent_to(2001, "HUE_SCENE_STATE")[1].params.active)
					-- Reset the world for the second pass.
					c4 = fake.install_c4()
					fake.add_room(GARAGE_ROOM, "Garage")
					L = new_lights()
					S = new_scenes()
				end
			end)

			it("a slot scene renamed in Hue renames the slot of the devices it is the current slot of", function()
				add_living()
				S:on_container(container(F.events.smart_next_slot))  -- slot 1: Relax
				c4.sent = {}
				assert.equal(1, S:on_container(container(F.events.scene_renamed)))
				assert.same({ "HUE_SCENE_CONFIGURE@2001" }, commands_sent())
				assert.equal("Chill", c4.sent[1].params.slot_name)
			end)

			it("time-based devices hear their group's on/off and level", function()
				add_living()
				resync_smart({ grouped = grouped_lights({ living_room = true }) })
				assert.same({ { id = 2001, command = "HUE_SCENE_GROUP",
					params = { rid = SMART.living, on = "true", level = "50", streaming_lamps = "0" } } },
					sent_to(2001, "HUE_SCENE_GROUP"))
				c4.sent = {}
				assert.equal(1, S:on_container(container(grouped_light_event("living_room", nil, 80))))
				assert.same({ rid = SMART.living, level = "80" }, c4.sent[1].params)
			end)
		end)

		describe("commands (Decisions 3 to 6)", function()
			it("ON activates whatever the action, ignoring duration and brightness, and reports active", function()
				add_living()
				c4.sent = {}
				assert.is_true(S:recall({ rid = SMART.living, action = "active", duration = "400", brightness = "40" }))
				local put = c4.last_transfer()
				assert.equal("PUT", put.method)
				assert.equal("https://192.0.2.10/clip/v2/resource/smart_scene/" .. SMART.living, put.url)
				assert.equal("k", put.headers["hue-application-key"])
				assert.same({ recall = { action = "activate" } }, json.decode(put.data))
				assert.is_true(saw_log("recall of time-based Golden hours (device 2001) activates it; ignored action active, "
					.. "duration 400, brightness 40"))
				assert.same({}, c4.sent, "nothing until the PUT answers")
				put:respond(200, OK_SMART)
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE", params = { rid = SMART.living, active = "active",
					reason = "recall", slot_name = "Savanna sunset", slot_start = "07:00" } } }, c4.sent)
				assert.equal("active", S:smart_scene(SMART.living).state)
				logged = {}
				window_ends()
				local n = #c4.transfers
				S:recall({ rid = SMART.living, action = "activate" })
				assert.equal(n + 1, #c4.transfers, "a PUT of its own once the first recall's window has ended")
				assert.same({ recall = { action = "activate" } }, json.decode(c4.last_transfer().data))
				assert.is_false(saw_log("ignored"), "nothing to ignore")
			end)

			it("on a failed activate warns and reports the cached state; a gone one is not PUT", function()
				add_living()
				c4.sent = {}
				S:recall({ rid = SMART.living })
				c4.last_transfer():respond(404, '{"errors":[{"description":"Not Found"}],"data":[]}')
				assert.same({}, c4.sent, "from a 1 ms timer (#428 D8)")
				assert.equal(1, c4.fire_timers_of(1))
				assert.same({ rid = SMART.living, active = "inactive", reason = "undelivered", slot_name = "Savanna sunset",
					slot_start = "07:00" }, c4.sent[1].params)
				assert.is_true(saw_log("Golden hours (device 2001): Recall failed: HTTP 404 (time-based scene gone?)"))
				S:on_container(container(F.events.smart_deleted))
				c4.sent = {}
				local n = #c4.transfers
				assert.is_false(S:recall({ rid = SMART.living }))
				assert.equal(n, #c4.transfers)
				assert.same({ rid = SMART.living, active = "inactive", reason = "recall" }, c4.sent[1].params)
			end)

			it("OFF deactivates first, then turns the group off on the answer and reports inactive", function()
				add_living()
				S:on_container(container(F.events.smart_activated))
				c4.sent = {}
				local n = #c4.transfers
				assert.is_true(S:off({ rid = SMART.living }))
				assert.equal(n + 1, #c4.transfers)
				local put = c4.last_transfer()
				assert.equal("https://192.0.2.10/clip/v2/resource/smart_scene/" .. SMART.living, put.url)
				assert.same({ recall = { action = "deactivate" } }, json.decode(put.data))
				assert.same({}, offs, "the group waits for the deactivate")
				assert.same({}, c4.sent)
				put:respond(200, OK_SMART)
				assert.same({ F.grouped_light_rids.living_room }, offs)
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE", params = { rid = SMART.living, active = "inactive",
					reason = "recall", slot_name = "Savanna sunset", slot_start = "07:00" } } }, c4.sent)
				assert.equal("inactive", S:smart_scene(SMART.living).state)
				assert.equal(n + 1, #c4.transfers, "the group off goes through group_off, not a transfer of its own")
			end)

			it("OFF turns the group off when the deactivate fails; with neither taking it reports the cached state", function()
				add_living()
				S:on_container(container(F.events.smart_activated))
				c4.sent = {}
				S:off({ rid = SMART.living })
				c4.last_transfer():respond(503, "")
				assert.same({ F.grouped_light_rids.living_room }, offs)
				assert.equal("inactive", c4.sent[1].params.active, "the group going off ends it (V9)")
				assert.is_true(saw_log("Golden hours (device 2001): deactivate failed: HTTP 503; turning its group off anyway"))

				S:on_container(container(F.events.smart_activated))
				S.ctx.group_off = function() return false end
				c4.sent = {}
				S:off({ rid = SMART.living })
				c4.last_transfer():respond(200, OK_SMART)
				assert.equal("inactive", c4.sent[1].params.active, "deactivated, though the lights stay on")
				assert.is_true(saw_log("off for Golden hours (device 2001): group off: nothing queued"))

				S:on_container(container(F.events.smart_activated))
				c4.sent = {}
				S:off({ rid = SMART.living })
				c4.last_transfer():done(7, "Couldn't connect")
				assert.equal("active", c4.sent[1].params.active, "neither took: the truth")
			end)

			it("a recall after OFF wins: the OFF's late answer turns nothing off; a gone one reports inactive", function()
				add_living()
				S:off({ rid = SMART.living })
				local deactivate = c4.last_transfer()
				S:recall({ rid = SMART.living })
				local activate = c4.last_transfer()
				c4.sent = {}
				deactivate:respond(200, OK_SMART)
				assert.same({}, offs)
				assert.same({}, c4.sent)
				activate:respond(200, OK_SMART)
				assert.equal("active", c4.sent[1].params.active)

				S:on_container(container(F.events.smart_deleted))
				c4.sent = {}
				local n = #c4.transfers
				assert.is_false(S:off({ rid = SMART.living }))
				assert.equal(n, #c4.transfers)
				assert.same({ rid = SMART.living, active = "inactive", reason = "recall" }, c4.sent[1].params)
			end)

			it("OFF with a tap's duration and urgency is unchanged: deactivate, then group_off with no options (#421 S-D5)",
				function()
				add_living()
				S:on_container(container(F.events.smart_activated))
				local calls = {}
				S.ctx.group_off = function(...)
					calls[#calls + 1] = { n = select("#", ...), ... }
					return true
				end
				c4.sent = {}
				assert.is_true(S:off({ rid = SMART.living, duration = "3000", urgent = "true" }))
				local put = c4.last_transfer()
				assert.equal("https://192.0.2.10/clip/v2/resource/smart_scene/" .. SMART.living, put.url)
				assert.same({ recall = { action = "deactivate" } }, json.decode(put.data))
				assert.is_true(saw_log("off of time-based Golden hours (device 2001): no fade for a time-based scene; "
					.. "ignored duration 3000 (#421 S-D5)"))
				assert.same({}, calls, "the group waits for the deactivate")
				put:respond(200, OK_SMART)
				assert.equal(1, #calls)
				assert.same({ n = 1, F.grouped_light_rids.living_room }, calls[1], "the rid alone, as before")
				assert.equal("inactive", c4.sent[1].params.active)
			end)

			it("dims and levels the group as for an ordinary scene", function()
				add_living({ grouped = grouped_lights({ living_room = true }) })
				assert.is_true(S:dim({ rid = SMART.living, direction = "up", duration = "5000" }))
				assert.same({ rid = F.grouped_light_rids.living_room, body = { dimming_delta = { action = "up",
					brightness_delta = 100 }, dynamics = { duration = 5000 } } }, dims[1])
				assert.is_true(S:dim({ rid = SMART.living, direction = "stop" }))
				assert.is_true(S:level({ rid = SMART.living, level = "75", rate = "400" }))
				assert.same({ dimming_delta = { action = "up", brightness_delta = 25 }, dynamics = { duration = 400 } },
					dims[3].body)
			end)

			it("paces its activates as recalls are: those within 300 ms of the last leave as one PUT (#47 F9)", function()
				add_living()
				local n = #c4.transfers
				for _ = 1, 3 do
					assert.is_true(S:recall({ rid = SMART.living }))
				end
				assert.equal(n + 1, #c4.transfers)
				window_ends()
				assert.equal(n + 2, #c4.transfers)
				assert.equal("https://192.0.2.10/clip/v2/resource/smart_scene/" .. SMART.living, c4.last_transfer().url)
				assert.same({ recall = { action = "activate" } }, json.decode(c4.last_transfer().data))
				c4.sent = {}
				c4.last_transfer():respond(200, OK_SMART)
				assert.same({ "HUE_SCENE_STATE@2001" }, commands_sent(), "the one that waited answers")
				assert.equal("active", c4.sent[1].params.active)
			end)
		end)

		describe("pickers and Add All (Decisions 8 and 9)", function()
			it("Add Scene lists time-based scenes first in their group and marks the slot scenes", function()
				resync_smart()
				assert.same({
					"Downstairs (zone): Golden hours (time-based)",
					"Downstairs (zone): Natural light (time-based)",
					"Downstairs (zone): Bright (in Golden hours, Natural light)",
					"Downstairs (zone): Nightlight (in Golden hours, Natural light)",
					"Garage: Concentrate",
					"Living Room: Golden hours (time-based)",
					"Living Room: Relax (in Golden hours)",
					"Living Room: Savanna sunset (dynamic) (in Golden hours)",
				}, texts(S:picker_scenes()))
				assert.same({ SMART.golden, SMART.natural }, { values(S:picker_scenes())[1], values(S:picker_scenes())[2] })
				now = T0 + 100
				S:add_scene(SMART.living, nil, done)
				S:goodbye({ device_id = "2001" })
				local list = texts(S:picker_scenes())
				assert.equal("Living Room: Golden hours (time-based) (deleted from Composer " .. os.date("%Y-%m-%d", T0 + 100)
					.. ")", list[#list])
				assert.equal("Living Room: Relax (in Golden hours)", list[#list - 2], "marks come from the bridge, not imports")
			end)

			it("Add All Scenes Of Room's list counts the time-based scenes", function()
				resync_smart()
				assert.same({ "Downstairs (zone) → (unmapped) (2 scenes, 2 time-based)", "Garage → Garage (1 scene)",
					"Living Room → Living Room (2 scenes, 1 time-based)" }, texts(S:picker_groups()))
				S:add_scene(SMART.living, nil, done)
				S:add_scene(F.scene_rids.relax, nil, done)
				assert.equal("Living Room → Living Room (2 scenes, 1 time-based, 2 imported)", texts(S:picker_groups())[3])
			end)

			it("Re-link and Forget name time-based devices with their kind", function()
				add_living()
				assert.same({ "Living Room: Golden hours (time-based) (device 2001)" }, texts(S:picker_forget_devices()))
				now = T0 + 3600 * 24
				S:on_container(container(F.events.smart_deleted))
				assert.same({ "Living Room: Golden hours (time-based) (device 2001, gone since " .. os.date("%m-%d", now) .. ")" },
					texts(S:picker_relink_devices()))
			end)

			it("Add All Scenes Of Room adds the time-based ones after the ordinary ones, each with its kind", function()
				add_living_room()
				assert.same({ ok = true, text = "Added 3 scenes of Living Room to Living Room: Relax (device 2001), "
					.. "Savanna sunset (device 2002), Golden hours (device 2003)" }, last_result())
				assert.same({ "Relax", "Savanna sunset", "Golden hours" }, { c4.added[1].name, c4.added[2].name, c4.added[3].name })
				assert.is_nil(S:entry(F.scene_rids.relax).kind)
				assert.equal("smart_scene", S:entry(SMART.living).kind)
				S:add_all_of_group(F.group_rids.living_room, done)
				assert.same({ ok = true, text = "No new scenes in Living Room (2 scenes and 1 time-based on bridge, 3 imported)" },
					last_result())
				now = T0 + 100
				S:goodbye({ device_id = "2003" })
				S:add_all_of_group(F.group_rids.living_room, done)
				assert.equal("Added no scenes; skipped 1 deleted in Composer (Add From Hue re-creates one): Golden hours (deleted "
					.. os.date("%Y-%m-%d", T0 + 100) .. ")", last_result().text)
				assert.equal(3, #c4.added)
			end)
		end)

		describe("lifecycle (Decisions 11 and 12)", function()
			it("deleted in Hue: gone with the scenes' texts; back at the next resync that has it", function()
				add_living()
				c4.sent = {}
				now = T0 + 50
				assert.equal(1, S:on_container(container(F.events.smart_deleted)))
				assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
				assert.equal("gone", c4.sent[1].params.state)
				assert.equal("smart_scene", c4.sent[1].params.kind)
				assert.same({ rid = SMART.living, active = "inactive", reason = "event" }, c4.sent[2].params)
				assert.equal("5 scenes + 2 time-based on bridge, 1 imported, 7 new, 1 missing", S:summary())
				assert.equal("1 scene missing from the bridge: Golden hours (device 2001, since " .. os.date("%Y-%m-%d", T0 + 50)
					.. ") (Link or Forget Device)", S:attention())
				c4.sent = {}
				resync_smart()
				assert.equal("linked", S:entry(SMART.living).state)
				assert.is_true(saw_log("Golden hours (device 2001) is back on the bridge"))
				resync_smart({ smart = smart_body({ "golden", "natural" }) })
				assert.equal("gone", S:entry(SMART.living).state, "a successful GET without it")
			end)

			it("created in the app: listed, never created, and its group hears it run", function()
				resync_smart()
				S:add_scene(F.scene_rids.relax, nil, done)
				c4.sent = {}
				assert.equal(1, S:on_container(container(F.events.smart_added)))
				assert.same({ { id = 2001, command = "HUE_SCENE_GROUP", params = { rid = F.scene_rids.relax,
					other_active = "true" } } }, c4.sent)
				assert.equal(1, #c4.added, "nothing is created from an event")
				assert.equal(4, S:smart_count())
				assert.equal("Living Room: Natural light (time-based)", text_of(S:picker_scenes(), SMART.added))
				assert.is_true(saw_log("new scene Living Room: Natural light (time-based) on the bridge; Add Scene lists it"))
			end)

			it("renamed or re-timed in Hue: registry name, CONFIGURE and Attention follow; the slot too", function()
				add_living()
				c4.sent = {}
				assert.equal(1, S:on_container(container(F.events.smart_renamed)))
				assert.equal("Evening glow", S:entry(SMART.living).name)
				assert.same({ "HUE_SCENE_CONFIGURE@2001" }, commands_sent())
				assert.equal("Evening glow", c4.sent[1].params.name)
				assert.is_true(saw_log("Golden hours 4 was renamed to Evening glow in Hue (Composer name unchanged)"))
				assert.equal("Evening glow", c4.persist.hue_scenes[SMART.living].name)
				assert.equal("1 Hue scene name differs from the Composer names: Golden hours is Evening glow in Hue "
					.. "(Resolve Names)", S:attention())
				c4.sent = {}
				local timetable = '"week_timeslots":[{"timeslots":[{"start_time":{"kind":"time","time":{"hour":8,"minute":15,'
					.. '"second":0}},"target":{"rid":"' .. F.scene_rids.relax .. '","rtype":"scene"}}],"recurrence":["saturday"]}]'
				assert.equal(2, S:on_container(container(smart_event(SMART.living, timetable))))
				assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
				assert.same({ "Relax", "08:15" }, { c4.sent[1].params.slot_name, c4.sent[1].params.slot_start })
				assert.same({ rid = SMART.living, active = "inactive", reason = "event", slot_name = "Relax",
					slot_start = "08:15" }, c4.sent[2].params)
			end)

			it("a failed /smart_scene GET keeps the catalogue: nothing gone, no state told, the count kept", function()
				add_living()
				S:add_scene(F.scene_rids.relax, nil, done)
				c4.sent = {}
				resync({ smart_code = 503 })
				assert.is_true(last_result().ok)
				assert.equal("linked", S:entry(SMART.living).state)
				assert.equal(3, S:smart_count())
				assert.same({}, sent_to(2001), "neither gone nor a state")
				assert.same({ "HUE_SCENE_STATE@2002" }, commands_sent(), "the ordinary scene is told as usual")
				assert.equal("5 scenes + 3 time-based on bridge, 2 imported, 6 new", S:summary())
				assert.equal("Downstairs (zone): Natural light (time-based)", text_of(S:picker_scenes(), SMART.natural))
				assert.is_true(saw_log("kept the 3 time-based scenes known before, none marked gone and none told a state"))
				c4.sent = {}
				assert.is_true(S:hello(SMART.living, { device_id = "2001", kind = "smart_scene" }))
				assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent(),
					"a hello is answered from the kept catalogue")
			end)

			it("guesses no state for a time-based device before a /smart_scene GET has succeeded", function()
				c4.persist.hue_scenes = { [SMART.living] = { device_id = 2001, name = "Golden hours 4",
					group_rid = F.group_rids.living_room, group_type = "room", group_name = "Living Room", state = "linked",
					kind = "smart_scene" } }
				c4:Bind(15, 1, 2001, 1, "HUE_BRIDGE")
				S:load()
				S:configure_all()
				c4.sent = {}
				resync({ smart_code = 503 })
				assert.same({}, sent_to(2001, "HUE_SCENE_STATE"))
				assert.equal("linked", S:entry(SMART.living).state)
				assert.equal("5 scenes + ? time-based on bridge, 1 imported, 5 new", S:summary())
				c4.sent = {}
				assert.is_true(S:hello(SMART.living, { device_id = "2001", kind = "smart_scene" }))
				assert.same({ "HUE_SCENE_CONFIGURE@2001" }, commands_sent(), "the configuration only")
				c4.sent = {}
				resync_smart()
				assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent(), "now with its slot and state")
			end)

			it("re-links across kinds both ways; CONFIGURE carries the new kind", function()
				resync_smart()
				S:add_scene(F.scene_rids.relax, nil, done)
				c4.sent = {}
				local ok, text = S:relink(2001, SMART.living)
				assert.is_true(ok)
				assert.equal("Re-linked device 2001 (was Relax) to Living Room: Golden hours (time-based)", text)
				assert.equal("smart_scene", S:entry(SMART.living).kind)
				assert.same({ "HUE_SCENE_CONFIGURE@2001", "HUE_SCENE_STATE@2001" }, commands_sent())
				assert.same({ "smart_scene", "Golden hours", "Savanna sunset" },
					{ c4.sent[1].params.kind, c4.sent[1].params.name, c4.sent[1].params.slot_name })
				assert.equal("inactive", c4.sent[2].params.active)
				c4.sent = {}
				ok, text = S:relink(2001, F.scene_rids.relax)
				assert.is_true(ok)
				assert.equal("Re-linked device 2001 (was Golden hours) to Living Room: Relax", text)
				assert.is_nil(S:entry(F.scene_rids.relax).kind)
				assert.is_nil(c4.persist.hue_scenes[F.scene_rids.relax].kind)
				assert.same({ "scene", "Relax" }, { c4.sent[1].params.kind, c4.sent[1].params.name })
				assert.is_nil(c4.sent[1].params.slot_name)
			end)

			it("Forget tells the device its base name", function()
				add_living()
				c4.sent = {}
				local ok, text = S:forget(2001)
				assert.is_true(ok)
				assert.equal("Forgot Golden hours (device 2001): unbound and left in the project for you to delete; "
					.. "the Hue scene is listed under Add From Hue again", text)
				assert.same({ { id = 2001, command = "HUE_SCENE_FORGOTTEN", params = { rid = SMART.living,
					name = "Golden hours" } } }, c4.sent)
				assert.equal("Living Room: Golden hours (time-based)", text_of(S:picker_scenes(), SMART.living))
			end)
		end)
	end)

	-- #469 (docs/scene-tracking-design.md): the bridge's half of "a scene's
	-- tile follows its own scene" (D6, D7) and "scenes stay in their room"
	-- (the rule's table, P1 to P5, S3, placement and group_target).
	describe("scene tracking and rooms (#469)", function()
		local RELAX, SAVANNA, BRIGHT, NIGHTLIGHT, CONCENTRATE = F.scene_rids.relax, F.scene_rids.savanna,
			F.scene_rids.bright, F.scene_rids.nightlight, F.scene_rids.concentrate
		local G_LIVING = F.grouped_light_rids.living_room
		local OK = '{"data":[{"rid":"x","rtype":"scene"}],"errors":[]}'

		-- A scene of the whole home (bridge_home), with the Attic's empty zone
		-- scene beside it.
		local HOME_RID = "5e4d3c2b-0000-4000-8000-00000000s0bb"
		local HOME_ITEM = '{"id":"' .. HOME_RID .. '","id_v1":"/scenes/HoMe0000000Brgh","actions":[],'
			.. '"metadata":{"name":"Everything"},"group":{"rid":"' .. F.group_rids.home .. '","rtype":"bridge_home"},'
			.. '"speed":0.5,"auto_dynamic":false,"status":{"active":"inactive"},"type":"scene"}'
		local WITH_HOME = { body = F.scene:gsub("%]}$", "," .. HOME_ITEM .. "," .. ATTIC_ITEM .. "]}") }

		-- The lights' device cache, so the groups' lamps are known: the Living
		-- Room holds Living Room Lamp and Hallway Ambiance, the Garage Garage
		-- White, the Downstairs zone Living Room Lamp and Garage White, the
		-- Attic zone none, the bridge_home every one.
		local function with_lamps()
			L:absorb({ device = decode_data(F.device) })
		end

		local function map(key, room_id, room_name)
			L.reg:set_room_mapping(F.group_rids[key], { c4_room_id = room_id, c4_room_name = room_name, hue_name = key,
				type = key == "downstairs" and "zone" or "room" })
		end

		-- A one-item container: scene `rid`'s status.
		local function status(rid, active)
			return container('[{"creationtime":"2026-11-12T18:00:00Z","id":"9de116fc-0469-4a2b-8c3d-000000000469",'
				.. '"type":"update","data":[{"id":"' .. rid .. '","type":"scene","status":{"active":"' .. active .. '"}}]}]')
		end

		-- The devices told other_active, in id order.
		local function told()
			local out = {}
			for _, m in ipairs(c4.sent) do
				if m.command == "HUE_SCENE_GROUP" and m.params.other_active == "true" then
					assert.same({ rid = m.params.rid, other_active = "true" }, m.params, "other_active goes alone")
					out[#out + 1] = m.id
				end
			end
			table.sort(out)
			return out
		end

		-- A bare scene device in the project, bound to the bridge.
		local function bare(id, name, room_id)
			fake.project.devices[id] = { name = name, room_id = room_id, c4i = "hue_scene.c4z", driver_name = "Hue Scene" }
			c4:Bind(15, 1, id, 1, "HUE_BRIDGE")
		end

		describe("other_active reaches every scene that lost (D7)", function()
			-- Relax 2001 and Savanna sunset 2002 (Living Room), Concentrate 2003
			-- (Garage), Bright 2004 and Nightlight 2005 (Downstairs, mapped to the
			-- Garage).
			local function add_five(opts)
				resync(opts)
				map_downstairs()
				S:add_all_of_group(F.group_rids.living_room, done)
				S:add_scene(CONCENTRATE, nil, done)
				S:add_scene(BRIGHT, nil, done)
				S:add_scene(NIGHTLIGHT, nil, done)
				assert.equal(5, #c4.added)
				c4.sent = {}
			end

			it("a zone scene played tells the scenes of every room that shares a lamp with it, once the lamps are known",
				function()
				add_five()
				S:on_container(status(NIGHTLIGHT, "inactive"))
				c4.sent = {}
				S:on_container(status(BRIGHT, "static"))
				assert.same({ 2005 }, told(), "without the lamps: its own group only, as before")
				with_lamps()
				S:on_container(status(BRIGHT, "inactive"))
				c4.sent = {}
				assert.equal(4 + 1, S:on_container(status(BRIGHT, "static")))
				assert.same({ 2001, 2002, 2003, 2005 }, told(), "the Living Room and the Garage share its lamps")
				assert.same({ "HUE_SCENE_STATE" }, { sent_to(2004)[1].command }, "not itself")
			end)

			it("a room scene played tells a zone over its lamps, not a room that shares none", function()
				add_five()
				with_lamps()
				S:on_container(container(F.events.scene_recalled))  -- Relax static
				assert.same({ 2002, 2004, 2005 }, told(), "Savanna sunset, and the Downstairs scenes; not the Garage's")
				c4.sent = {}
				S:on_container(status(CONCENTRATE, "static"))
				assert.same({ 2004, 2005 }, told(), "the Garage shares Garage White with Downstairs only")
			end)

			it("a whole-home scene shares every lamp; an empty zone shares none", function()
				resync(WITH_HOME)
				with_lamps()
				map("home", LIVING_ROOM, "Living Room")
				map("attic", GARAGE_ROOM, "Garage")
				S:add_scene(RELAX, nil, done)        -- 2001
				S:add_scene(CONCENTRATE, nil, done)  -- 2002
				S:add_scene(ATTIC_RID, nil, done)    -- 2003, the empty Attic
				S:add_scene(HOME_RID, nil, done)     -- 2004
				c4.sent = {}
				S:on_container(status(HOME_RID, "static"))
				assert.same({ 2001, 2002 }, told())
				c4.sent = {}
				S:on_container(status(CONCENTRATE, "static"))
				assert.same({ 2004 }, told(), "a scene anywhere ends the whole home's, not the Living Room's")
				c4.sent = {}
				S:on_container(status(ATTIC_RID, "static"))
				assert.same({}, told(), "the empty zone's scene lights nothing")
			end)

			it("keeps Decision 10: a time-based scene is not told about the scene its current slot plays", function()
				resync({ smart = F.smart_scenes })
				S:add_all_of_group(F.group_rids.living_room, done)  -- Relax 2001, Savanna 2002, Golden hours 4 2003
				with_lamps()
				S:on_container(container(F.events.smart_activated))  -- its slot 0: Savanna sunset
				c4.sent = {}
				S:on_container(container(F.events.smart_slot_scene))
				assert.same({ 2001 }, told(), "Relax only; the schedule keeps running")
			end)

			it("goes out from a recall's answer when the event has not come first, once per activation", function()
				add_five()
				S:recall({ rid = RELAX })
				c4.last_transfer():respond(200, OK)
				assert.same({ 2002 }, told(), "without the lamps known: its group")
				assert.same({ rid = RELAX, active = "static", reason = "recall" }, sent_to(2001, "HUE_SCENE_STATE")[1].params)
				c4.sent = {}
				-- The event after the answer: as every event carrying an active
				-- status, it tells them (today's rule; a second other_active
				-- changes nothing on a device).
				S:on_container(container(F.events.scene_recalled))
				assert.same({ 2002 }, told())
				-- The event first, then the answer.
				window_ends()
				with_lamps()
				S:recall({ rid = SAVANNA })
				local put = c4.last_transfer()
				c4.sent = {}
				S:on_container(container(F.events.scene_dynamic))
				assert.same({ 2001, 2004, 2005 }, told())
				c4.sent = {}
				put:respond(200, OK)
				assert.same({}, told(), "the answer after the event tells nobody again")
				assert.equal("dynamic_palette", sent_to(2002, "HUE_SCENE_STATE")[1].params.active)
				-- A recall that fails tells nobody.
				window_ends()
				S:recall({ rid = CONCENTRATE })
				c4.sent = {}
				c4.last_transfer():respond(503, "")
				c4.fire_timers_of(1)
				assert.same({}, told())
			end)

			it("goes out at a resync to every linked scene that lost to an active one, registered or not", function()
				add_five()  -- the fixture's Nightlight is static
				S:forget(2005)  -- Nightlight has no device now
				c4.sent = {}
				resync({ grouped = grouped_lights({ downstairs = true, living_room = true }) })
				assert.same({ 2004 }, told(), "Bright, in Nightlight's group")
				assert.same({ "HUE_SCENE_STATE", "HUE_SCENE_GROUP", "HUE_SCENE_GROUP" },
					{ sent_to(2004)[1].command, sent_to(2004)[2].command, sent_to(2004)[3].command })
				assert.equal("true", sent_to(2004)[2].params.other_active, "before the group's on and level")
				assert.same({ rid = BRIGHT, on = "true", level = "50", streaming_lamps = "0" }, sent_to(2004)[3].params)
				c4.sent = {}
				with_lamps()
				resync()
				assert.same({ 2001, 2002, 2003, 2004 }, told(), "and the rooms sharing a lamp with Downstairs")
				c4.sent = {}
				resync({ body = F.scene:gsub('"active":"static"', '"active":"inactive"') })
				assert.same({}, told(), "no scene active, nobody told")
			end)

			it("at a resync, a time-based scene running counts while its state is current; Decision 10 holds", function()
				local living_on = '{"errors":[],"data":[' .. F.smart_scene_items.golden .. ',' .. F.smart_scene_items.natural
					.. ',' .. replace(F.smart_scene_items.living, '"state":"inactive"', '"state":"active"') .. ']}'
				local none_static = F.scene:gsub('"active":"static"', '"active":"inactive"')
				resync({ smart = living_on, body = none_static })
				S:add_scene(RELAX, nil, done)    -- 2001
				map_downstairs()
				S:add_scene(F.smart_scene_rids.golden, nil, done)  -- 2002, Golden hours: its slot 0 plays Bright
				c4.sent = {}
				resync({ smart = living_on, body = none_static })
				assert.same({ 2001 }, told(), "Golden hours 4 runs in the Living Room")
				c4.sent = {}
				resync({ smart = living_on, body = none_static:gsub('("name":"Bright".-"active":)"inactive"', '%1"static"') })
				assert.equal("static", S:scene(BRIGHT).active)
				assert.same({ 2001 }, told(), "Golden hours is not told about Bright, the scene its slot plays")
				c4.sent = {}
				resync({ smart = living_on })  -- Nightlight static, which its slot does not play
				assert.same({ 2001, 2002 }, told())
				c4.sent = {}
				resync({ smart_code = 503, body = none_static })
				assert.same({}, told(), "a kept time-based state is not current")
			end)

			it("answers a hello with other_active, before the group's on and level, when another scene is active", function()
				add_five()
				resync({ grouped = grouped_lights({ downstairs = true }) })
				c4.sent = {}
				assert.is_true(S:hello(BRIGHT, { device_id = "2004" }))
				assert.same({ "HUE_SCENE_CONFIGURE@2004", "HUE_SCENE_STATE@2004", "HUE_SCENE_GROUP@2004",
					"HUE_SCENE_GROUP@2004" }, commands_sent())
				assert.same({ rid = BRIGHT, other_active = "true" }, c4.sent[3].params)
				assert.same({ rid = BRIGHT, on = "true", level = "50", streaming_lamps = "0" }, c4.sent[4].params)
				c4.sent = {}
				assert.is_true(S:hello(NIGHTLIGHT, { device_id = "2005" }))
				assert.same({}, told(), "the active scene itself")
				assert.is_true(S:hello(RELAX, { device_id = "2001" }))
				assert.same({}, told(), "no lamp known in common")
				with_lamps()
				assert.is_true(S:hello(RELAX, { device_id = "2001" }))
				assert.same({ 2001 }, told())
			end)
		end)

		describe("the level assumed after a recall at a level (D6)", function()
			it("is the group's level from the PUT until Hue reports one; a recall that fails puts Hue's back", function()
				add_relax({ grouped = grouped_lights({ living_room = true }) })  -- the room at 50
				S:recall({ rid = RELAX, brightness = "30" })
				assert.equal(30, S.group_level[G_LIVING])
				assert.is_true(S:level({ rid = RELAX, level = "40", rate = "0" }))
				assert.same({ action = "up", brightness_delta = 10 }, dims[1].body.dimming_delta, "from 30, not from 50")
				S:on_container(container(grouped_light_event("living_room", nil, 40)))
				assert.is_nil(S.level_before[G_LIVING], "Hue reported")
				window_ends()
				S:recall({ rid = RELAX, brightness = "80" })
				assert.equal(80, S.group_level[G_LIVING])
				c4.last_transfer():respond(503, "")
				assert.equal(40, S.group_level[G_LIVING], "the lamps did not move")
				assert.is_nil(S.level_before[G_LIVING])
				window_ends()
				S:recall({ rid = RELAX })
				c4.last_transfer():respond(200, OK)
				assert.equal(40, S.group_level[G_LIVING], "a recall as designed leaves the level to Hue's report")
			end)

			it("is undone by a failed group move like a slider's, and measured from by a waiting recall's move", function()
				add_relax({ grouped = grouped_lights({ living_room = true }) })
				S:recall({ rid = RELAX, brightness = "20" })
				assert.equal(1, S:undelivered_group(G_LIVING))
				assert.equal(50, S.group_level[G_LIVING])
				S:recall({ rid = RELAX, brightness = "70" })  -- waits in the window
				assert.equal(50, S.group_level[G_LIVING], "nothing assumed before its PUT")
				assert.is_true(S:level({ rid = RELAX, level = "60", rate = "0" }))
				assert.same({ action = "down", brightness_delta = 10 }, dims[#dims].body.dimming_delta,
					"the waiting recall went first, and the move is measured from its 70")
			end)
		end)

		describe("the room rule (P1 to P4) for Add From Hue", function()
			it("adds into the mapped room, takes the room picked when it is that room, refuses another (P2)", function()
				resync()
				S:add_scene(RELAX, tostring(GARAGE_ROOM), done)
				assert.same({ ok = false, text = "Not added: Relax belongs to Hue room Living Room, which maps to Control4 room "
					.. "Living Room, not Garage; set Room to (mapped room), or change the mapping with Set Room Mapping" },
					last_result())
				S:add_scene(RELAX, tostring(LIVING_ROOM), done)
				assert.same({ ok = true, text = "Added Relax to Living Room (device 2001)" }, last_result())
				map_downstairs()
				S:add_scene(BRIGHT, LIVING_ROOM, done)
				assert.equal("Not added: Bright belongs to Hue zone Downstairs, which maps to Control4 room Garage, not Living "
					.. "Room; set Room to (mapped room), or change the mapping with Set Room Mapping", last_result().text)
				assert.equal(1, #c4.added)
			end)

			it("adds all scenes of a group with Room set to its mapped room, and refuses another room (F2, P2)", function()
				resync()
				S:add_all_of_group(F.group_rids.living_room, GARAGE_ROOM, done)
				assert.same({ ok = false, text = "Not added: the scenes of Hue room Living Room go to Control4 room Living "
					.. "Room, its mapped room, not Garage; set Room to (mapped room), or change the mapping with Set Room "
					.. "Mapping" }, last_result())
				S:add_all_of_group(F.group_rids.living_room, tostring(LIVING_ROOM), done)
				assert.same({ ok = true, text = "Added 2 scenes of Living Room to Living Room: Relax (device 2001), "
					.. "Savanna sunset (device 2002)" }, last_result())
				assert.same({ LIVING_ROOM, LIVING_ROOM }, { c4.added[1].room, c4.added[2].room })
			end)

			it("refuses a group set to (no mapping), and one mapped to a room that is gone (P1, P4)", function()
				resync()
				assert.is_true((L:set_room_mapping(F.group_rids.downstairs, nil)))  -- Set Room Mapping: (no mapping)
				local none = "Not added: Hue zone Downstairs is set to (no mapping); map it to one Control4 room with Set Room "
					.. "Mapping, then add again"
				S:add_scene(BRIGHT, nil, done)
				assert.same({ ok = false, text = none }, last_result())
				S:add_scene(BRIGHT, GARAGE_ROOM, done)
				assert.same({ ok = false, text = none }, last_result(), "no escape hatch (O4)")
				S:add_all_of_group(F.group_rids.downstairs, GARAGE_ROOM, done)
				assert.same({ ok = false, text = none }, last_result())
				fake.project.rooms[GARAGE_ROOM] = nil
				S:add_scene(CONCENTRATE, nil, done)
				assert.equal("Not added: Hue room Garage maps to a Control4 room that no longer exists; map it again with "
					.. "Set Room Mapping, then add again", last_result().text)
				assert.equal(0, #c4.added)
			end)

			it("treats the whole home as any group: refused until Set Room Mapping maps it, then into its room (P6, S8)",
				function()
				resync(WITH_HOME)
				local p1 = "Not added: the whole home is not mapped to a Control4 room; map it with Set Room Mapping (Hue Room "
					.. "(whole home), a Control4 room of your choice), then add again"
				S:add_scene(HOME_RID, nil, done)
				assert.same({ ok = false, text = p1 }, last_result())
				S:add_scene(HOME_RID, GARAGE_ROOM, done)
				assert.same({ ok = false, text = p1 }, last_result())
				S:add_all_of_group(F.group_rids.home, done)
				assert.same({ ok = false, text = p1 }, last_result())
				map("home", GARAGE_ROOM, "Garage")
				S:add_scene(HOME_RID, GARAGE_ROOM, done)
				assert.same({ ok = true, text = "Added Everything to Garage (device 2001)" }, last_result())
				S:add_all_of_group(F.group_rids.home, done)
				assert.same({ ok = true, text = "No new scenes in (whole home) (1 on bridge, 1 imported)" }, last_result())
			end)

			it("while the project's rooms are unknown, adds into the room the mapping remembers, and only that one", function()
				resync()
				S.ctx.project.rooms = function() return {} end
				S:add_scene(RELAX, GARAGE_ROOM, done)
				assert.same({ ok = false, text = "Not added: the project's rooms are not read yet; pick (mapped room), or try "
					.. "again in a minute" }, last_result())
				S:add_scene(RELAX, LIVING_ROOM, done)
				assert.same({ ok = true, text = "Added Relax to Living Room (device 2001)" }, last_result())
				S:add_scene(SAVANNA, nil, done)
				assert.same({ ok = true, text = "Added Savanna sunset to Living Room (device 2002)" }, last_result())
			end)

			it("placement answers for a scene and for a group, as Add From Hue's group add asks it (F2)", function()
				resync()
				assert.same({ true, LIVING_ROOM, "Living Room" }, { S:placement(RELAX) })
				assert.same({ true, LIVING_ROOM, "Living Room" }, { S:placement(RELAX, tostring(LIVING_ROOM)) })
				assert.same({ true, LIVING_ROOM, "Living Room" }, { S:placement(F.group_rids.living_room, LIVING_ROOM) })
				local ok, text = S:placement(F.group_rids.living_room, GARAGE_ROOM)
				assert.is_false(ok)
				assert.truthy(text:find("^Not added: the scenes of Hue room Living Room go to Control4 room Living Room"))
				ok, text = S:placement(F.smart_scene_rid)
				assert.is_false(ok)
				assert.truthy(text:find("^Not added: Hue zone Downstairs is not mapped"))
				assert.same({ false, "Not added: scene nope is not on the bridge (Diagnostics ▸ Read everything from the "
					.. "bridge now, then try again)" }, { S:placement("nope") })
				assert.same({ false, "Not added: pick a scene first" }, { S:placement(nil) })
				assert.equal(0, #c4.added, "placement adds nothing")
			end)

			it("group_target names where a group's scenes go, with its room and a sort key that puts no room last", function()
				resync(WITH_HOME)
				assert.same({ "Living Room", LIVING_ROOM, "living room" }, { S:group_target(F.group_rids.living_room) })
				assert.same({ "(unmapped)", nil, "~" }, { S:group_target(F.group_rids.downstairs) })
				assert.same({ "(unmapped)", nil, "~" }, { S:group_target(F.group_rids.home) })
				L:set_room_mapping(F.group_rids.downstairs, nil)
				assert.same({ "(no mapping)", nil, "~" }, { S:group_target(F.group_rids.downstairs) })
				map("home", GARAGE_ROOM, "Garage")
				assert.same({ "Garage", GARAGE_ROOM, "garage" }, { S:group_target(F.group_rids.home) })
				map("garage", 99, "Cellar")
				assert.same({ "(Control4 room gone)", nil, "~" }, { S:group_target(F.group_rids.garage) })
				assert.same({ "(whole home) → Garage (1 scene)", "Downstairs (zone) → (no mapping) (2 scenes, 1 time-based)",
					"Garage → (Control4 room gone) (1 scene)" }, { texts(S:picker_groups())[1], texts(S:picker_groups())[3],
					texts(S:picker_groups())[4] })
				S.ctx.project.rooms = function() return {} end
				assert.same({ "Cellar", 99, "cellar" }, { S:group_target(F.group_rids.garage) },
					"the project's rooms unknown: the room the mapping remembers")
			end)
		end)

		describe("the room rule for a re-link (P3 to P5)", function()
			it("links a device that sits in the scene's mapped room, and refuses one elsewhere (P3, P1, P4)", function()
				add_relax()  -- device 2001, in the Living Room
				local ok, text = S:relink(2001, CONCENTRATE)
				assert.is_false(ok)
				assert.equal("Not linked: device 2001 is in Living Room; Concentrate belongs to Hue room Garage, which maps to "
					.. "Garage; pick a scene of a Hue room mapped to Living Room, or change the mapping with Set Room Mapping",
					text)
				assert.equal(RELAX, (S.reg:by_device(2001)), "nothing changed")
				assert.same({ false, "Not linked: Hue zone Downstairs is not mapped to a Control4 room; map it with Set Room "
					.. "Mapping (Hue Room Downstairs (zone), a Control4 room of your choice), then link again" },
					{ S:relink(2001, BRIGHT) })
				map("downstairs", 99, "Cellar")
				assert.same({ false, "Not linked: Hue zone Downstairs maps to a Control4 room that no longer exists; map it "
					.. "again with Set Room Mapping, then link again" }, { S:relink(2001, BRIGHT) })
				L:set_room_mapping(F.group_rids.downstairs, nil)
				assert.same({ false, "Not linked: Hue zone Downstairs is set to (no mapping); map it to one Control4 room with "
					.. "Set Room Mapping, then link again" }, { S:relink(2001, BRIGHT) })
				map_downstairs(LIVING_ROOM, "Living Room")
				ok, text = S:relink(2001, BRIGHT)
				assert.is_true(ok)
				assert.equal("Re-linked device 2001 (was Relax) to Downstairs (zone): Bright", text)
				fake.move_device(2001, GARAGE_ROOM)  -- dragged in Composer
				assert.is_true((S:relink(2001, CONCENTRATE)), "now in the Garage")
			end)

			it("never judges a re-link within the device's group, an internal one, or an adoption by its rid (P5)", function()
				add_relax()
				fake.move_device(2001, GARAGE_ROOM)  -- Relax's device dragged to the Garage
				local ok, text = S:relink(2001, SAVANNA)
				assert.is_true(ok, "the same group as Relax: the earlier placement stands")
				assert.equal("Re-linked device 2001 (was Relax) to Living Room: Savanna sunset", text)
				assert.is_true((S:relink(2001, BRIGHT, true)), "an internal re-link (by radio)")
				-- A bound device in the Garage announcing a Living Room scene is adopted by its rid.
				bare(2099, "Relax", GARAGE_ROOM)
				assert.is_true(S:hello(RELAX, { device_id = "2099", name = "Relax" }))
				assert.equal(2099, S:entry(RELAX).device_id)
				-- Link Devices by the rid a forgotten device had, wherever it sits.
				S:forget(2099)
				c4:Bind(15, 1, 2099, 1, "HUE_BRIDGE")
				assert.equal("Linked 1 scene device: Relax (device 2099) to Living Room: Relax by its rid", S:link_devices())
			end)

			it("skips the check, with a log line, while the device's room is unknown", function()
				add_relax()
				local devices = S.ctx.project.devices
				S.ctx.project.devices = function(filter)
					if filter and filter.DeviceIds then return nil end
					return devices(filter)
				end
				assert.is_true((S:relink(2001, CONCENTRATE)))
				assert.is_true(saw_log("re-link of device 2001 to Garage: Concentrate: its Control4 room is not known; the room "
					.. "check is skipped"))
			end)

			it("is refused as busy before anything is looked up", function()
				add_relax()
				S.adding, S.adding_since = true, os.time()
				c4.calls = {}
				assert.same({ false, "Busy: adding scenes; try again in a moment" }, { S:relink(2001, CONCENTRATE) })
				assert.same({}, c4.calls_to("GetDevices"))
			end)
		end)

		describe("Link Devices' name match by room (S3)", function()
			-- A second "Relax", in the Garage (Concentrate renamed).
			local TWO_RELAX = { body = F.scene:gsub('"name":"Concentrate"', '"name":"Relax"') }

			it("narrows a bare device's name match to the scenes of the groups mapped to its room", function()
				resync(TWO_RELAX)
				bare(2091, "Relax", GARAGE_ROOM)
				assert.equal("Linked 1 scene device: Relax (device 2091) to Garage: Relax by name", S:link_devices())
				assert.equal(2091, S:entry(CONCENTRATE).device_id)
				bare(2092, "relax", LIVING_ROOM)
				assert.equal("Linked 1 scene device: relax (device 2092) to Living Room: Relax by name", S:link_devices())
				assert.equal(2092, S:entry(RELAX).device_id)
			end)

			it("keeps today's rule while the device's room is unknown", function()
				resync(TWO_RELAX)
				bare(2091, "Relax", nil)
				assert.equal("Not linked 1: Relax (device 2091): 2 unimported Hue scenes have that name; rename the device in "
					.. "Composer to one Hue scene's exact name and run Link Device again", S:link_devices())
			end)

			it("says what is missing or ambiguous in the device's room", function()
				resync(TWO_RELAX)
				bare(2091, "Savanna sunset", GARAGE_ROOM)
				assert.equal("Not linked 1: Savanna sunset (device 2091): no unimported scene of a Hue room mapped to Garage has "
					.. "that name; rename the device in Composer to the Hue scene's exact name, or move the device to its "
					.. "scene's mapped room, and run Link Device again", S:link_devices())
				map_downstairs()
				resync({ body = TWO_RELAX.body:gsub('"name":"Bright"', '"name":"Relax"') })
				assert.equal("Not linked 1: Savanna sunset (device 2091): no unimported scene of a Hue room mapped to Garage has "
					.. "that name; rename the device in Composer to the Hue scene's exact name, or move the device to its "
					.. "scene's mapped room, and run Link Device again", S:link_devices())
				fake.project.devices[2091].name = "Relax"
				assert.equal("Not linked 1: Relax (device 2091): 2 unimported scenes of Hue rooms mapped to Garage have that "
					.. "name; rename the device in Composer to one Hue scene's exact name and run Link Device again",
					S:link_devices())
				assert.is_nil(rawget(S, "WORDS"), "the words are the module's again")
				assert.equal("Hue scene", S.WORDS.link_none)
			end)
		end)
	end)

	-- #514 (docs/hdmi-sync-stage1-design.md §4.6): lamps that sync with the TV.
	-- The fixture's Living Room holds Hallway Ambiance (on at 40.16) and Living
	-- Room Lamp (on at 73.52); the GET answers its grouped_light on at 50. The
	-- Garage holds Garage White.
	describe("lamps that sync with the TV (#514)", function()
		local RELAX, SAVANNA, G_LIVING = F.scene_rids.relax, F.scene_rids.savanna, F.grouped_light_rids.living_room

		-- Relax (2001) and Savanna sunset (2002) in the Living Room, Concentrate
		-- (2003) in the Garage; the lights' models and devices filled (the
		-- scenes read their `streaming` and the rooms' lamps).
		local function add_three()
			resync({ grouped = grouped_lights({ living_room = true, garage = false }) })
			S:add_all_of_group(F.group_rids.living_room, done)
			S:add_scene(F.scene_rids.concentrate, nil, done)
			L:absorb({ light = decode_data(F.light), device = decode_data(F.device) })
			c4.sent = {}
		end

		-- One update container with each named light's `mode` (no other field).
		local function mode_container(keys, mode)
			local items = {}
			for i, key in ipairs(keys) do
				items[i] = '{"id":"' .. F.rids[key] .. '","owner":{"rid":"' .. F.device_rids[key] .. '","rtype":"device"},'
					.. '"mode":"' .. mode .. '","type":"light"}'
			end
			return container('[{"creationtime":"2026-11-14T20:00:00Z","id":"9de116fc-00e1-4a2b-8c3d-0000000000e1",'
				.. '"type":"update","data":[' .. table.concat(items, ",") .. ']}]')
		end

		-- As the coordinator runs a container: the lights' models take the
		-- modes, the entertainment module's settle calls streaming_changed,
		-- then the scenes' own pass. Returns what streaming_changed sent.
		local function stream(keys, mode)
			local c = mode_container(keys, mode)
			L:on_container(c)
			local rids = {}
			for i, key in ipairs(keys) do rids[i] = F.rids[key] end
			local told = S:streaming_changed(rids)
			assert.equal(0, S:on_container(c), "a light item is the lights' and streaming_changed's")
			return told
		end

		-- A light item, then the Living Room's grouped_light as Hue reports it
		-- (its average still counts a streaming lamp's last state, T2).
		local function lamp_then_group(key, body, on, level)
			L:on_container(container('[{"creationtime":"2026-11-14T20:00:01Z","id":"9de116fc-00e2-4a2b-8c3d-0000000000e2",'
				.. '"type":"update","data":[{"id":"' .. F.rids[key] .. '",' .. body .. ',"type":"light"}]}]'))
			return S:on_container(container(grouped_light_event("living_room", on, level)))
		end

		-- The HUE_SCENE_GROUP params scene device `id` heard, other_active left out
		-- (the lamps the devices bring make the Downstairs zone overlap the room, #469 D7).
		local function group_params(id)
			local out = {}
			for _, m in ipairs(sent_to(id, "HUE_SCENE_GROUP")) do
				if m.params.other_active == nil then out[#out + 1] = m.params end
			end
			return out
		end

		it("tells the scenes of the lamps' groups the count, and on and level from the lamps that do not stream", function()
			add_three()
			assert.equal(2, stream({ "living" }, "streaming"))
			assert.same({ { rid = RELAX, on = "true", level = "40.16", streaming_lamps = "1" } }, group_params(2001),
				"Hallway Ambiance alone, not Hue's 50")
			assert.same({ { rid = SAVANNA, on = "true", level = "40.16", streaming_lamps = "1" } }, group_params(2002))
			assert.same({}, group_params(2003), "the Garage holds no streaming lamp")

			c4.sent = {}
			assert.equal(0, S:on_container(container(grouped_light_event("living_room", true, 60))),
				"Hue's own level moved with nothing the scenes show")
			assert.equal(2, lamp_then_group("hallway", '"dimming":{"brightness":20}', nil, 46.76))
			assert.same({ { rid = RELAX, on = "true", level = "20", streaming_lamps = "1" } }, group_params(2001))

			c4.sent = {}
			assert.equal(2, lamp_then_group("hallway", '"on":{"on":false}', nil, 73.52))
			assert.same({ { rid = RELAX, on = "false", streaming_lamps = "1" } }, group_params(2001),
				"off for Keypad Follows, though the streaming lamp's last state is on")
		end)

		it("keeps Hue's own on and level while every lamp streams, and says so on a stop with 0", function()
			add_three()
			assert.equal(2, stream({ "living", "hallway" }, "streaming"))
			assert.same({ { rid = RELAX, on = "true", level = "50", streaming_lamps = "2" } }, group_params(2001))
			c4.sent = {}
			assert.equal(2, S:on_container(container(grouped_light_event("living_room", nil, 61))))
			assert.same({ { rid = RELAX, on = "true", level = "61", streaming_lamps = "2" } }, group_params(2001))

			c4.sent = {}
			assert.equal(2, stream({ "living", "hallway" }, "normal"))
			assert.same({ { rid = RELAX, on = "true", level = "61", streaming_lamps = "0" } }, group_params(2001))
			assert.is_nil(S.stream_sent[G_LIVING])
			c4.sent = {}
			assert.equal(2, S:on_container(container(grouped_light_event("living_room", nil, 30))))
			assert.same({ { rid = RELAX, level = "30" } }, group_params(2001), "as before the stream")
		end)

		it("tells the next group report streaming_lamps 0 when the stop came without streaming_changed", function()
			add_three()
			stream({ "living" }, "streaming")
			L:on_container(mode_container({ "living" }, "normal"))
			c4.sent = {}
			assert.equal(2, S:on_container(container(grouped_light_event("living_room", nil, 50))))
			assert.same({ { rid = RELAX, on = "true", level = "50", streaming_lamps = "0" } }, group_params(2001))
			c4.sent = {}
			assert.equal(0, S:on_container(container(grouped_light_event("living_room", nil, 50))), "then as before")
		end)

		it("carries streaming_lamps, 0 included, in a hello's answer, a resync and an undelivered answer", function()
			add_three()
			stream({ "living" }, "streaming")
			c4.sent = {}
			assert.is_true(S:hello(RELAX, { device_id = "2001" }))
			assert.same({ { rid = RELAX, on = "true", level = "40.16", streaming_lamps = "1" } }, group_params(2001))
			c4.sent = {}
			assert.equal(2, S:undelivered_group(G_LIVING))
			assert.same({ { rid = RELAX, on = "true", level = "40.16", streaming_lamps = "1", reason = "undelivered" } },
				group_params(2001))
			c4.sent = {}
			S:resync(done)
			answer_gets({ grouped = grouped_lights({ living_room = true, garage = false }) })
			assert.same({ { rid = RELAX, on = "true", level = "40.16", streaming_lamps = "1" } }, group_params(2001))
			assert.same({ { rid = F.scene_rids.concentrate, on = "false", level = "50", streaming_lamps = "0" } },
				group_params(2003))
		end)

		it("measures a slider move from the level of the lamps that do not stream", function()
			add_three()
			stream({ "living" }, "streaming")
			assert.is_true(S:level({ rid = RELAX, device_id = "2001", level = "60", rate = "0" }))
			assert.same({ action = "up", brightness_delta = 19.84 }, dims[1].body.dimming_delta,
				"from Hallway Ambiance's 40.16; from Hue's 50 it would have been 10")
			assert.is_true(S:level({ rid = RELAX, device_id = "2001", level = "70", rate = "0" }))
			assert.same({ action = "up", brightness_delta = 10 }, dims[2].body.dimming_delta,
				"from the first move's target until Hue reports")
		end)

		it("re-sends only to linked scenes whose group holds one of the lamps, from a list or a set", function()
			add_three()
			L.models[F.rids.garage].streaming = true
			assert.equal(1, S:streaming_changed({ [F.rids.garage] = true }))
			assert.same({ "HUE_SCENE_GROUP@2003" }, commands_sent())
			assert.same({ rid = F.scene_rids.concentrate, on = "false", level = "50", streaming_lamps = "1" },
				c4.sent[1].params, "every Garage lamp streams: Hue's own report")
			S.reg:set_state(SAVANNA, "unbound")
			L.models[F.rids.living].streaming = true
			c4.sent = {}
			assert.equal(1, S:streaming_changed({ F.rids.living, F.rids.kitchen }))
			assert.same({ "HUE_SCENE_GROUP@2001" }, commands_sent(), "an unbound device hears nothing")
			c4.sent = {}
			assert.equal(0, S:streaming_changed({ F.rids.kitchen }), "the Kitchen Strip is in no room")
			assert.equal(0, S:streaming_changed({}))
			assert.equal(0, S:streaming_changed(nil))
			assert.equal(0, S:streaming_changed("garbage"))
			assert.same({}, c4.sent)
		end)

		it("counts every lamp for the whole home", function()
			add_three()
			L.models[F.rids.kitchen].streaming = true
			L.models[F.rids.living].streaming = true
			local view = S:group_stream(F.group_rids.home, {})
			assert.equal(2, view.streaming)
			assert.equal(2, #view.still)
			assert.is_true(S:group_holds(F.group_rids.home, { [F.rids.kitchen] = true }, {}))
			assert.is_false(S:group_holds(F.group_rids.living_room, { [F.rids.kitchen] = true }, {}))
			assert.is_false(S:group_holds(nil, { [F.rids.kitchen] = true }, {}))
		end)
	end)

	describe("rids_where (efficiency R8)", function()
		it("orders any subset of the registry exactly as reg:rids() orders the whole", function()
			-- Names that tie case-insensitively or exactly, a missing name, digits and a non-ASCII letter.
			local names = { r1 = "relax", r2 = "Relax", r3 = "RELAX", r4 = "Bright", r5 = "bright", r6 = false,
				r7 = "Zebra", r8 = "relax", r9 = "Äther", r10 = "10 lights", r11 = "9 lights", r12 = "" }
			local id = 100
			for rid, name in pairs(names) do
				id = id + 1
				S.reg.lights[rid] = { device_id = id, name = name or nil, state = id % 2 == 0 and "linked" or "gone" }
			end
			assert.same(S.reg:rids(), S:rids_where(function() return true end))
			assert.same(S.reg:rids("linked"), S:rids_where(function(_, entry) return entry.state == "linked" end))
			local expected = {}
			for _, rid in ipairs(S.reg:rids()) do
				if rid ~= "r2" and rid ~= "r5" and rid ~= "r12" then expected[#expected + 1] = rid end
			end
			assert.same(expected, S:rids_where(function(rid) return rid ~= "r2" and rid ~= "r5" and rid ~= "r12" end))
			assert.same({}, S:rids_where(function() return false end))
		end)
	end)

	describe("summary: the Scenes row (#325)", function()
		it("has one wording: imported and new always, missing, unbound and deleted only when not 0, singular and "
			.. "plural, the two kinds counted together", function()
			assert.equal("0 imported", S:summary(), "before the bridge is read")
			resync({ body = '{"errors":[],"data":[]}', smart = '{"errors":[],"data":[]}' })
			assert.equal("0 scenes + 0 time-based on bridge, 0 imported, 0 new", S:summary())
			resync({ body = '{"errors":[],"data":[' .. ATTIC_ITEM .. ']}' })
			assert.equal("1 scene + 1 time-based on bridge, 0 imported, 2 new", S:summary())
			map_downstairs()
			S:add_scene(F.smart_scene_rid, GARAGE_ROOM, done)
			assert.equal("Added Golden hours to Garage (device 2001)", last_result().text)
			assert.equal("1 scene + 1 time-based on bridge, 1 imported, 1 new", S:summary())
			S:goodbye({ device_id = "2001" })
			assert.equal("1 scene + 1 time-based on bridge, 0 imported, 1 new, 1 deleted", S:summary(),
				"deleted appears, the zero missing and unbound stay out; a scene deleted in Composer is not new")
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

		it("is empty before the first GET with nothing registered, and for a bridge without scenes", function()
			assert.same({}, S:list_items())
			resync({ body = '{"errors":[],"data":[]}', smart = '{"errors":[],"data":[]}' })
			assert.same({}, S:list_items())
		end)

		it("lists every scene by group as the Add Scene picker does, time-based first, with its device", function()
			resync()
			assert.same({
				"Downstairs (zone): Golden hours (time-based)",
				"Downstairs (zone): Bright (in Golden hours)",
				"Downstairs (zone): Nightlight (in Golden hours)",
				"Garage: Concentrate",
				"Living Room: Relax",
				"Living Room: Savanna sunset",
			}, S:list_items())
			S:add_scene(F.scene_rids.relax, nil, done)
			map_downstairs()
			S:add_scene(F.smart_scene_rid, GARAGE_ROOM, done)
			local items = S:list_items()
			assert.equal("Downstairs (zone): Golden hours (time-based) → device 2002", items[1])
			assert.equal("Living Room: Relax → device 2001", items[5])
			assert.equal(6, #items)
		end)

		it("marks a scene device that sits in another Control4 room than its room or zone maps to (1.2)", function()
			-- #469: an add goes into the mapped room only, so the device that sits
			-- elsewhere was dragged there in Composer (S6), and the unmapped
			-- group's device was added before its mapping was removed.
			add_relax()                                                -- device 2001, into the Living Room
			S:add_scene(F.scene_rids.concentrate, nil, done)           -- device 2002, the Garage's scene
			fake.move_device(2002, LIVING_ROOM)
			map_downstairs()
			S:add_scene(F.smart_scene_rid, GARAGE_ROOM, done)          -- device 2003
			L.reg:remove_room_mapping(F.group_rids.downstairs)         -- Downstairs is unmapped
			local items = S:list_items()
			assert.equal("Downstairs (zone): Golden hours (time-based) → device 2003", items[1])
			assert.equal("Garage: Concentrate → device 2002 (in Living Room instead of Garage)", items[4])
			assert.equal("Living Room: Relax → device 2001", items[5])
			fake.move_device(2001, GARAGE_ROOM)
			assert.equal("Living Room: Relax → device 2001 (in Garage instead of Living Room)", S:list_items()[5])
			assert.equal(0, #c4.calls_to("RenameDevice"))
		end)

		it("marks tombstones, missing scenes and unbound devices", function()
			add_relax()                                             -- device 2001
			map_downstairs()
			S:add_scene(F.scene_rids.nightlight, GARAGE_ROOM, done) -- device 2002
			S:add_scene(F.scene_rids.concentrate, nil, done)        -- device 2003
			now = T0 + 100
			S:goodbye({ device_id = "2002" })
			S:on_container(container(F.events.scene_deleted))       -- Relax, deleted in the Hue app
			S:on_binding_changed(1, "HUE_BRIDGE", false, 2003)
			assert.same({
				"Downstairs (zone): Golden hours (time-based)",
				"Downstairs (zone): Bright (in Golden hours)",
				"Downstairs (zone): Nightlight (in Golden hours)" .. deleted(T0 + 100),
				"Garage: Concentrate (unbound; device 2003)",
				"Living Room: Relax (missing; device 2001)",
				"Living Room: Savanna sunset",
			}, S:list_items())
			assert.equal("4 scenes + 1 time-based on bridge, 2 imported, 3 new, 1 missing, 1 unbound, 1 deleted", S:summary())
		end)

		it("reads the registry alone before the first GET", function()
			add_relax()
			S = new_scenes()
			S:load()
			assert.is_false(S.synced)
			assert.same({ "Living Room: Relax → device 2001" }, S:list_items())
		end)

		it("turns commas into U+201A, in names and in the schedules a scene is in", function()
			resync({ body = F.scene:gsub('"name":"Relax"', '"name":"Relax, please"'), smart = F.smart_scenes })
			local items = S:list_items()
			assert.same({
				"Downstairs (zone): Golden hours (time-based)",
				"Downstairs (zone): Natural light (time-based)",
				"Downstairs (zone): Bright (in Golden hours‚ Natural light)",
				"Downstairs (zone): Nightlight (in Golden hours‚ Natural light)",
				"Garage: Concentrate",
				"Living Room: Golden hours (time-based)",
				"Living Room: Relax‚ please (in Golden hours)",
				"Living Room: Savanna sunset (in Golden hours)",
			}, items)
			no_commas(items)
		end)
	end)

	-- Issue #249 (docs/group-hold-design.md G6a): a hold on a group where a
	-- Hue scene runs stays on the grouped_light.
	describe("scene_running_on (issue #249)", function()
		local G_LIVING, G_DOWNSTAIRS, G_GARAGE = F.grouped_light_rids.living_room, F.grouped_light_rids.downstairs,
			F.grouped_light_rids.garage

		local function smart_state(key, state)
			return '[{"creationtime":"2026-10-24T16:00:00Z","id":"9de116fc-00f3-4a2b-8c3d-0000000000f3","type":"update",'
				.. '"data":[{"id":"' .. F.smart_scene_rids[key] .. '","type":"smart_scene","state":"' .. state .. '"}]}]'
		end

		before_each(function()
			resync({ smart = F.smart_scenes })
			c4.sent = {}
		end)

		it("is false while no scene runs, a static scene included, and for no or unknown rids", function()
			assert.equal("static", S:scene(F.scene_rids.nightlight).active, "Nightlight is static in Downstairs")
			for _, rid in ipairs({ G_LIVING, G_DOWNSTAIRS, G_GARAGE, F.grouped_light_rids.home,
				"8e7d6c5b-0000-4000-8000-00000000g0ff", F.group_rids.living_room }) do
				assert.is_false(S:scene_running_on(rid), rid)
			end
			assert.is_false(S:scene_running_on(nil))
			assert.is_false(S:scene_running_on(""))
			assert.is_false(S:scene_running_on(7))
		end)

		it("is true while a scene of the group plays its dynamic palette, until it turns static", function()
			S:on_container(container(F.events.scene_dynamic))  -- Savanna sunset, Living Room
			assert.is_true(S:scene_running_on(G_LIVING))
			assert.is_false(S:scene_running_on(G_DOWNSTAIRS))
			assert.is_false(S:scene_running_on(G_GARAGE))
			S:on_container(container(F.events.smart_slot_scene))  -- Savanna sunset static
			assert.is_false(S:scene_running_on(G_LIVING))
		end)

		it("is true while a time-based scene of the group is active, room or zone", function()
			S:on_container(container(F.events.smart_activated))  -- Golden hours 4, Living Room
			assert.is_true(S:scene_running_on(G_LIVING))
			assert.is_false(S:scene_running_on(G_DOWNSTAIRS))
			S:on_container(container(F.events.smart_inactive))
			assert.is_false(S:scene_running_on(G_LIVING))

			S:on_container(container(smart_state("golden", "active")))  -- Golden hours, Downstairs (zone)
			assert.is_true(S:scene_running_on(G_DOWNSTAIRS))
			assert.is_false(S:scene_running_on(G_LIVING))
		end)

		it("is true for an unregistered scene and false once the groups are not cached", function()
			assert.is_nil(next(S.registry), "nothing registered")
			S:on_container(container(F.events.scene_dynamic))
			assert.is_true(S:scene_running_on(G_LIVING))
			L.groups = require("bridge.groups").new()
			assert.is_false(S:scene_running_on(G_LIVING), "no group knows that grouped_light")
		end)

		it("changes and sends nothing", function()
			S:on_container(container(F.events.smart_activated))
			c4.sent = {}
			local transfers = #c4.transfers
			S:scene_running_on(G_LIVING)
			assert.same({}, c4.sent)
			assert.equal(transfers, #c4.transfers)
			assert.same({}, dims)
			assert.same({}, sets)
			assert.same({}, offs)
		end)
	end)

	-- #613 (docs/syncbox-restore-design.md 2.3 to 2.5, 5.4, 6.2 D): the scene
	-- before a room's sync session, the trail it is read from, and the
	-- restore's recall. The fixture: Nightlight static over the Downstairs
	-- zone (Living Room Lamp, Garage White) at every resync; Relax and
	-- Savanna sunset over the Living Room (Living Room Lamp, Hallway
	-- Ambiance); Kitchen Strip in no group.
	describe("#613: the scene before a sync", function()
		local LIVING, HALLWAY, GARAGE, KITCHEN = F.rids.living, F.rids.hallway, F.rids.garage, F.rids.kitchen
		local RELAX, SAVANNA, NIGHTLIGHT, BRIGHT = F.scene_rids.relax, F.scene_rids.savanna, F.scene_rids.nightlight,
			F.scene_rids.bright
		local HOME_SCENE = "5e4d3c2b-0000-4000-8000-0000000000e1"
		local PRIVATE_SCENE = "5e4d3c2b-0000-4000-8000-0000000000e2"
		local PART_SCENE = "5e4d3c2b-0000-4000-8000-0000000000e3"
		local WIDE_SCENE = "5e4d3c2b-0000-4000-8000-0000000000e4"
		local OFF_SCENE = "5e4d3c2b-0000-4000-8000-0000000000e5"
		local PRIVATE_GROUP = "7d6c5b4a-0000-4000-8000-0000000000p1"
		local NOT_FOUND = '{"errors":[{"description":"resource not found"}],"data":[]}'
		local session_mod, activated, answers

		before_each(function()
			if SESSION_STUB then
				package.preload["bridge.session"] = session_stub
			end
			package.loaded["bridge.session"] = nil
			package.loaded["bridge.scenes"] = nil
			scenes = require("bridge.scenes")
			session_mod = require("bridge.session")
			activated, answers = {}, {}
			-- The rooms' lamps come through their devices (group_lamps).
			L:absorb({ light = decode_data(F.light), device = decode_data(F.device) })
			S = new_scenes({ scene_activated = function(rid, group_rid, smart)
				activated[#activated + 1] = { rid = rid, group_rid = group_rid, smart = smart }
			end })
		end)

		after_each(function()
			package.preload["bridge.session"] = nil
			package.loaded["bridge.session"] = nil
			package.loaded["bridge.scenes"] = nil
		end)

		local function at(t)
			now = t
		end

		-- An update container of one scene status item.
		local function scene_status(rid, active)
			return { type = "update", data = { { id = rid, type = "scene", status = { active = active } } } }
		end

		local function added(item)
			return { type = "add", data = { item } }
		end

		-- A whole scene item of group `group_rid` (rtype) listing `lamps`, each
		-- on at 40 % (or off with `off`), with status `active` (default static).
		local function fake_scene(rid, name, group_rid, rtype, lamps, opts)
			opts = opts or {}
			local actions = {}
			for i, lamp in ipairs(lamps) do
				actions[i] = { target = { rid = lamp, rtype = "light" },
					action = opts.off and { on = { on = false } } or { on = { on = true }, dimming = { brightness = 40 } } }
			end
			return { id = rid, type = "scene", metadata = { name = name }, group = { rid = group_rid, rtype = rtype },
				status = { active = opts.active or "static" }, actions = actions, auto_dynamic = false }
		end

		-- The scene fixture's GET body with some items changed (rid → function).
		local function scene_body_with(changes)
			local doc = json.decode(F.scene)
			for _, item in ipairs(doc.data) do
				if changes[item.id] then
					changes[item.id](item)
				end
			end
			return json.encode(doc)
		end

		local function scenes_of(facts)
			local out = {}
			for lamp, fact in pairs(facts) do
				out[lamp] = fact.scene
			end
			return out
		end

		-- lamp → the scene of its fact, as of `t`.
		local function winners(lamps, t, busy, overlay, view_at)
			return scenes_of((S:before_capture(lamps, t, busy, overlay, view_at)))
		end

		local function has(list, text)
			for _, item in ipairs(list) do
				if item == text then return true end
			end
			return false
		end

		local function answered(outcome, text)
			answers[#answers + 1] = { outcome = outcome, text = text }
		end

		describe("the trail", function()
			it("seeds the scenes active at a full resync from 0: a moment before the resync finds them", function()
				resync()
				assert.same({ [LIVING] = NIGHTLIGHT, [GARAGE] = NIGHTLIGHT },
					winners({ LIVING, GARAGE, HALLWAY, KITCHEN }, T0 - 3600))
				local facts = S:before_capture({ LIVING, GARAGE }, T0 - 3600)
				assert.equal(facts[LIVING], facts[GARAGE], "one fact per scene, shared by its lamps")
				assert.is_number(facts[LIVING].seq)
				assert.same({ scene = NIGHTLIGHT, smart = false, name = "Nightlight", action = "static",
					group_rid = F.group_rids.downstairs, group_type = "zone", level_design = 0,
					targets = { LIVING, GARAGE }, seq = facts[LIVING].seq }, facts[LIVING])
			end)

			it("opens a record at a status item: not as of a moment before it, as of the moment and after", function()
				resync()
				at(T0 + 100)
				S:on_container(container(F.events.scene_recalled))
				assert.same({}, winners({ HALLWAY }, T0 + 99))
				assert.same({ [HALLWAY] = RELAX }, winners({ HALLWAY }, T0 + 100))
				assert.same({ [HALLWAY] = RELAX }, winners({ HALLWAY }, T0 + 500))
			end)

			it("closes the record when the scene goes inactive or is deleted", function()
				resync()
				at(T0 + 100)
				S:on_container(container(F.events.scene_recalled))
				at(T0 + 200)
				S:on_container(container(F.events.scene_inactive))
				assert.same({ [HALLWAY] = RELAX }, winners({ HALLWAY }, T0 + 199))
				assert.same({}, winners({ HALLWAY }, T0 + 200))
				at(T0 + 300)
				S:on_container(scene_status(RELAX, "static"))
				at(T0 + 400)
				S:on_container(container(F.events.scene_deleted))
				local trail = S.lanes[F.group_rids.living_room].plain.trail
				assert.equal(RELAX, trail:as_of(T0 + 399).scene)
				assert.is_nil(trail:as_of(T0 + 400))
				local facts, notes = S:before_capture({ HALLWAY }, T0 + 399)
				assert.same({}, facts, "a scene deleted since is no fact: it could not come back")
				assert.is_true(has(notes, "skipped: a scene deleted since"))
			end)

			it("opens a record when this module sends a recall, before the catalogue hears it (2.3 step 3)", function()
				resync()
				at(T0 + 50)
				assert.is_true(S:recall_by_rid(RELAX, { action = "static" }, answered))
				assert.equal("inactive", S:scene(RELAX).active, "no answer yet")
				assert.same({ [LIVING] = RELAX, [HALLWAY] = RELAX, [GARAGE] = NIGHTLIGHT },
					winners({ LIVING, HALLWAY, GARAGE }, T0 + 51), "it wins over the scene active before it")
				assert.same({ [LIVING] = NIGHTLIGHT, [GARAGE] = NIGHTLIGHT }, winners({ LIVING, HALLWAY, GARAGE }, T0 + 49))
			end)

			it("stamps a device's recall too", function()
				add_relax()
				at(T0 + 50)
				assert.is_true(S:recall({ rid = RELAX }))
				assert.same({ [HALLWAY] = RELAX }, winners({ HALLWAY }, T0 + 50))
			end)

			it("closes a failed recall's record and opens the one before it again", function()
				resync()
				at(T0 + 50)
				S:recall_by_rid(BRIGHT, { action = "static" }, answered)
				assert.same({ [GARAGE] = BRIGHT }, winners({ GARAGE }, T0 + 51))
				at(T0 + 52)
				c4.last_transfer():respond(404, NOT_FOUND)
				assert.same({ outcome = "failed", text = "HTTP 404 (scene gone?)" }, answers[1])
				assert.same({ [GARAGE] = NIGHTLIGHT }, winners({ GARAGE }, T0 + 60))
				assert.equal("inactive", S:scene(BRIGHT).active)
			end)

			it("closes the record when Control4 turns the scene off", function()
				add_relax()
				at(T0 + 10)
				S:on_container(container(F.events.scene_recalled))
				at(T0 + 50)
				S:off({ rid = RELAX })
				assert.same({ [HALLWAY] = RELAX }, winners({ HALLWAY }, T0 + 49))
				assert.same({}, winners({ HALLWAY }, T0 + 50))
			end)

			it("keeps at most TRAIL_MAX records per group", function()
				resync()  -- Nightlight's record from 0
				local max = session_mod.TRAIL_MAX or 4
				local order = { BRIGHT, NIGHTLIGHT }
				for i = 1, max + 1 do
					at(T0 + 10 * i)
					S:on_container(scene_status(order[(i - 1) % 2 + 1], "static"))
				end
				assert.same({}, winners({ GARAGE }, T0 - 1), "the seed fell out")
				assert.same({ [GARAGE] = order[max % 2 + 1] }, winners({ GARAGE }, T0 + 10 * (max + 1)))
				assert.same({ [GARAGE] = order[(max - 1) % 2 + 1] }, winners({ GARAGE }, T0 + 10 * max))
			end)
		end)

		describe("before_capture", function()
			it("gives a room scene's lamps its fact, and the later of two active scenes a shared lamp (RC1, RC3, RC4)",
				function()
				resync()
				at(T0 + 10)
				S:on_container(container(F.events.scene_recalled))
				local facts = S:before_capture({ LIVING, HALLWAY, GARAGE }, T0 + 20)
				assert.equal(RELAX, facts[LIVING].scene, "Relax came after Nightlight")
				assert.equal(RELAX, facts[HALLWAY].scene)
				assert.equal(NIGHTLIGHT, facts[GARAGE].scene)
				assert.is_true(facts[LIVING].seq > facts[GARAGE].seq)
				assert.same({ scene = RELAX, smart = false, name = "Relax", action = "static",
					group_rid = F.group_rids.living_room, group_type = "room", level_design = 57,
					targets = { LIVING, HALLWAY }, seq = facts[LIVING].seq }, facts[LIVING])
			end)

			it("keeps the status as the action: dynamic_palette for a palette that played (RC7)", function()
				resync()
				at(T0 + 10)
				S:on_container(container(F.events.scene_dynamic))
				local fact = S:before_capture({ HALLWAY }, T0 + 20)[HALLWAY]
				assert.equal(SAVANNA, fact.scene)
				assert.equal("dynamic_palette", fact.action)
				assert.equal(80, fact.level_design)
			end)

			it("covers only the lamps the scene's group holds: a zone of one lamp (RC2)", function()
				resync()
				local zone = { type = "update", data = { { id = F.group_rids.downstairs, type = "zone",
					children = { { rid = GARAGE, rtype = "light" } } } } }
				L:on_container(zone)
				S:on_container(zone)
				assert.same({ [GARAGE] = NIGHTLIGHT }, winners({ LIVING, GARAGE }, T0 + 5))
			end)

			it("orders the scenes active at a resync by their last_recall, the later first (RC4)", function()
				local function relax_at(last_recall)
					return scene_body_with({ [RELAX] = function(item)
						item.status = { active = "static", last_recall = last_recall }
					end })
				end
				resync({ body = relax_at("2026-10-21T21:00:00.000Z") })  -- after Nightlight's 20:21
				assert.same({ [LIVING] = RELAX }, winners({ LIVING }, T0))
				S = new_scenes()
				resync({ body = relax_at("2026-10-21T19:00:00.000Z") })
				assert.same({ [LIVING] = NIGHTLIGHT }, winners({ LIVING }, T0))
			end)

			it("lets a time-based scene beat the slot scene it plays (RC4, RC8)", function()
				resync({ smart = F.smart_scenes })
				at(T0 + 10)
				S:on_container(container(F.events.smart_activated))
				S:on_container(container(F.events.smart_slot_scene))
				local smart = F.smart_scene_rids.living
				local facts = S:before_capture({ LIVING, HALLWAY }, T0 + 20)
				assert.equal(smart, facts[HALLWAY].scene, "not Savanna sunset, the slot it plays")
				assert.equal(smart, facts[LIVING].scene, "and over Nightlight, activated before it")
				assert.same({ scene = smart, smart = true, name = "Golden hours", action = "activate",
					group_rid = F.group_rids.living_room, group_type = "room", seq = facts[LIVING].seq }, facts[LIVING])
			end)

			it("counts a time-based scene active at a resync as the oldest; a tie goes to the narrower group (RC4)", function()
				local smart_doc = json.decode(F.smart_scenes)
				for _, item in ipairs(smart_doc.data) do
					if item.id == F.smart_scene_rids.living or item.id == F.smart_scene_rids.golden then
						item.state = "active"
					elseif item.id == F.smart_scene_rids.natural then
						item.state = "active"
						item.group = { rid = F.group_rids.garage, rtype = "room" }  -- one lamp
					end
				end
				resync({ smart = json.encode(smart_doc), body = scene_body_with({ [SAVANNA] = function(item)
					item.status = { active = "static" }
				end }) })
				local facts = S:before_capture({ LIVING, HALLWAY, GARAGE }, T0)
				assert.equal(F.smart_scene_rids.living, facts[HALLWAY].scene, "the schedule over its slot, Savanna sunset")
				assert.equal(0, facts[HALLWAY].seq, "no order known")
				assert.equal(NIGHTLIGHT, facts[LIVING].scene, "an ordinary scene's order beats an unknown one")
				-- Natural light 6 plays Nightlight, which it beats; against Golden hours, both 0,
				-- the Garage's one lamp is narrower than Downstairs' two.
				assert.equal(F.smart_scene_rids.natural, facts[GARAGE].scene)
			end)

			it("leaves every lamp without a fact while a whole-home scene is active (RC9)", function()
				resync()
				at(T0 + 10)
				S:on_container(added(fake_scene(HOME_SCENE, "Everything", F.group_rids.home, "bridge_home", { LIVING, GARAGE })))
				local facts, notes = S:before_capture({ LIVING, GARAGE, HALLWAY }, T0 + 20)
				assert.same({}, facts)
				assert.same({ "skipped: whole-home scene Everything" }, notes)
				assert.same({ [LIVING] = NIGHTLIGHT, [GARAGE] = NIGHTLIGHT }, winners({ LIVING, GARAGE, HALLWAY }, T0 + 5),
					"before it started")
			end)

			it("leaves the lamps a scene of an uncached or other group lists without a fact (RC10)", function()
				resync()
				at(T0 + 10)
				S:on_container(added(fake_scene(PRIVATE_SCENE, "Private", PRIVATE_GROUP, "private_group", { LIVING })))
				local facts, notes = S:before_capture({ LIVING, GARAGE }, T0 + 20)
				assert.same({ [GARAGE] = NIGHTLIGHT }, scenes_of(facts))
				assert.same({ "skipped: Private is not a scene of a Hue room or zone" }, notes)
			end)

			it("does not cover a lamp the scene's targets leave out (RC11); a cut list is unknown (RC88)", function()
				resync()
				at(T0 + 10)
				S:on_container(added(fake_scene(PART_SCENE, "Reading", F.group_rids.living_room, "room", { LIVING })))
				assert.same({ [LIVING] = PART_SCENE }, winners({ LIVING, HALLWAY }, T0 + 20))
				local many = { LIVING, HALLWAY }
				for n = 3, 49 do
					many[n] = string.format("1b000000-0000-4000-8000-%012d", n)
				end
				at(T0 + 30)
				S:on_container(added(fake_scene(WIDE_SCENE, "Everyone", F.group_rids.living_room, "room", many)))
				local facts = S:before_capture({ LIVING, HALLWAY }, T0 + 40, nil, nil, function()
					return { on = true, brightness = 50 }
				end)
				assert.same({ [LIVING] = WIDE_SCENE, [HALLWAY] = WIDE_SCENE }, scenes_of(facts))
				assert.is_nil(facts[HALLWAY].targets, "cut: unknown, so the group decides")
				assert.is_nil(facts[HALLWAY].level_now)
			end)

			it("leaves out a recall made after t_cap: the scene before it is the fact (RC12)", function()
				resync()
				at(T0 + 100)
				S:on_container(container(F.events.scene_recalled))  -- a Watch scene a second after the first signal
				assert.same({ [LIVING] = NIGHTLIGHT }, winners({ LIVING, HALLWAY }, T0 + 97))
			end)

			it("drops a candidate with a busy lamp at a Navigator's press, never at a room_on (RC13)", function()
				resync()
				at(T0 + 10)
				S:on_container(container(F.events.scene_recalled))
				local function busy(rid)
					return rid == HALLWAY
				end
				local facts, notes = S:before_capture({ LIVING, HALLWAY }, T0 + 20, busy, true)
				assert.same({ [LIVING] = NIGHTLIGHT }, scenes_of(facts))
				assert.same({ "dropped: a command is on its way to a lamp of Relax" }, notes)
				assert.same({ [LIVING] = RELAX, [HALLWAY] = RELAX }, winners({ LIVING, HALLWAY }, T0 + 20, busy, false))
				assert.same({ [LIVING] = RELAX, [HALLWAY] = RELAX }, winners({ LIVING, HALLWAY }, T0 + 20, busy))
			end)

			it("reads nothing before the catalogue's first full GET (RC14)", function()
				local facts, notes = S:before_capture({ LIVING }, T0)
				assert.same({}, facts)
				assert.same({ "skipped: the scene catalogue has not synced" }, notes)
				resync()
				assert.same({}, (S:before_capture({}, T0)), "no lamp asked")
			end)

			it("takes no time-based scene while their states are not current (RC15)", function()
				resync({ smart = F.smart_scenes })
				at(T0 + 10)
				S:on_container(container(F.events.smart_activated))
				S:on_container(container(F.events.smart_slot_scene))
				at(T0 + 20)
				resync({ smart_code = 503, body = scene_body_with({ [SAVANNA] = function(item)
					item.status = { active = "static" }
				end }) })
				local facts, notes = S:before_capture({ HALLWAY }, T0 + 30)
				assert.equal(SAVANNA, facts[HALLWAY].scene, "the slot scene, an ordinary one, is left")
				assert.is_true(has(notes, "skipped: time-based scenes, their states are not current"))
			end)

			it("takes level_now from the lamps' views as of t_cap, not the group's level nor the present view (RC6, RC16)",
				function()
				resync({ grouped = grouped_lights({ living_room = true }) })  -- the group at 50
				at(T0 + 10)
				S:on_container(container(F.events.scene_recalled))           -- the group at 56.69
				local function view_at(rid, t)
					if t < T0 + 50 then
						return ({ [LIVING] = { on = true, brightness = 30 }, [HALLWAY] = { on = true, brightness = 50 } })[rid]
					end
					return ({ [LIVING] = { on = true, brightness = 90 }, [HALLWAY] = { on = false, brightness = 10 } })[rid]
				end
				local fact = S:before_capture({ LIVING }, T0 + 20, nil, nil, view_at)[LIVING]
				assert.equal(40, fact.level_now)
				assert.equal(57, fact.level_design)
				assert.equal(90, S:before_capture({ LIVING }, T0 + 60, nil, nil, view_at)[LIVING].level_now,
					"a lamp that is off does not count")
				assert.is_nil(S:before_capture({ LIVING }, T0 + 20)[LIVING].level_now, "no view_at: unknown")
				assert.is_nil(S:before_capture({ LIVING }, T0 + 20, nil, nil, function()
					return { on = false, brightness = 70 }
				end)[LIVING].level_now, "none of its lamps on")
			end)

			it("takes an all-off look like any other scene (RC17)", function()
				resync()
				at(T0 + 10)
				S:on_container(added(fake_scene(OFF_SCENE, "Goodnight", F.group_rids.living_room, "room", { LIVING, HALLWAY },
					{ off = true })))
				local fact = S:before_capture({ HALLWAY }, T0 + 20)[HALLWAY]
				assert.equal(OFF_SCENE, fact.scene)
				assert.is_nil(fact.level_design)
			end)

			it("sends nothing and asks for nothing", function()
				resync()
				c4.sent = {}
				local transfers = #c4.transfers
				S:before_capture({ LIVING, HALLWAY, GARAGE }, T0, function() return true end, true)
				assert.same({}, c4.sent)
				assert.equal(transfers, #c4.transfers)
			end)
		end)

		describe("scene_now", function()
			it("describes an ordinary scene as the planner judges it", function()
				resync()
				local memo = {}
				local s = S:scene_now(RELAX, memo)
				assert.same({ exists = true, smart = false, name = "Relax", group_rid = F.group_rids.living_room,
					group_type = "room", group_name = "Living Room",
					scope = { set = { [LIVING] = true, [HALLWAY] = true }, n = 2, all = false,
					complete = true }, targets = { LIVING, HALLWAY }, level_design = 57 }, s)
				assert.equal(S:group_lamps(F.group_rids.living_room, memo), s.scope, "group_lamps' table, memoised")
			end)

			it("describes a time-based scene: no targets and no level", function()
				resync()
				local s = S:scene_now(F.smart_scene_rid)
				assert.is_true(s.smart)
				assert.equal("Golden hours", s.name)
				assert.equal("zone", s.group_type)
				assert.equal(2, s.scope.n)
				assert.is_nil(s.targets)
				assert.is_nil(s.level_design)
			end)

			it("reads a cut list as unknown and a group that is not cached as incomplete", function()
				resync()
				local many = {}
				for n = 1, 49 do
					many[n] = string.format("1b000000-0000-4000-8000-%012d", n)
				end
				S:on_container(added(fake_scene(WIDE_SCENE, "Everyone", F.group_rids.living_room, "room", many)))
				assert.is_nil(S:scene_now(WIDE_SCENE).targets)
				S:on_container(added(fake_scene(PRIVATE_SCENE, "Private", PRIVATE_GROUP, "private_group", { LIVING })))
				local s = S:scene_now(PRIVATE_SCENE)
				assert.is_nil(s.group_type)
				assert.is_false(s.scope.complete)
				assert.same({ LIVING }, s.targets)
			end)

			it("is nil for a scene in neither catalogue", function()
				resync()
				assert.is_nil(S:scene_now(HOME_SCENE))
				assert.is_nil(S:scene_now(nil))
			end)
		end)

		describe("dynamic_over", function()
			it("is true for the lamps of a scene playing its palette, false outside its group", function()
				resync()
				assert.is_false(S:dynamic_over(LIVING), "Nightlight is static")
				S:on_container(container(F.events.scene_dynamic))
				assert.is_true(S:dynamic_over(LIVING))
				assert.is_true(S:dynamic_over(HALLWAY))
				assert.is_false(S:dynamic_over(GARAGE))
				assert.is_false(S:dynamic_over(KITCHEN))
			end)

			it("is true for the lamps of a running time-based scene while its states are current", function()
				resync({ smart = F.smart_scenes })
				assert.is_false(S:dynamic_over(HALLWAY))
				S:on_container(container(F.events.smart_activated))
				assert.is_true(S:dynamic_over(HALLWAY))
				assert.is_false(S:dynamic_over(GARAGE))
				resync({ smart = F.smart_scenes, smart_code = 503 })
				assert.is_false(S:dynamic_over(HALLWAY), "its state is not current")
			end)

			it("is false for no lamp", function()
				resync()
				S:on_container(container(F.events.scene_dynamic))
				assert.is_false(S:dynamic_over(nil))
				assert.is_false(S:dynamic_over(""))
				assert.is_false(S:dynamic_over(5))
			end)
		end)

		describe("recall_by_rid", function()
			it("recalls an unregistered scene and answers ok", function()
				resync()
				c4.sent = {}
				local n = #c4.transfers
				assert.is_true(S:recall_by_rid(RELAX, { action = "static", duration = 10000 }, answered))
				assert.equal(n + 1, #c4.transfers)
				local put = c4.last_transfer()
				assert.equal("PUT", put.method)
				assert.equal("https://192.0.2.10/clip/v2/resource/scene/" .. RELAX, put.url)
				assert.same({ recall = { action = "static", duration = 10000 } }, json.decode(put.data))
				assert.same({}, answers, "nothing until the PUT answers")
				put:respond(200, '{"data":[{"rid":"' .. RELAX .. '","rtype":"scene"}],"errors":[]}')
				assert.same({ { outcome = "ok" } }, answers)
				assert.equal("static", S:scene(RELAX).active)
				assert.same({}, c4.sent, "no device to tell")
				assert.is_true(saw_log("recall Living Room: Relax as static"))
			end)

			it("answers failed for an unregistered scene on a 404 or a transfer error, never superseded", function()
				resync()
				S:recall_by_rid(RELAX, { action = "static" }, answered)
				c4.last_transfer():respond(404, NOT_FOUND)
				S:recall_by_rid(RELAX, { action = "static" }, answered)
				c4.last_transfer():done(7, "Couldn't connect to server")
				assert.equal(2, #answers)
				assert.same({ outcome = "failed", text = "HTTP 404 (scene gone?)" }, answers[1])
				assert.equal("failed", answers[2].outcome)
				assert.is_string(answers[2].text)
				assert.equal("inactive", S:scene(RELAX).active)
			end)

			it("answers superseded when a later recall or off of the scene took over", function()
				add_relax()
				S:recall_by_rid(RELAX, { action = "static" }, answered)
				local first = c4.last_transfer()
				S:recall_by_rid(RELAX, { action = "static", brightness = 20 }, answered)
				local second = c4.last_transfer()
				first:respond(200, '{"data":[],"errors":[]}')
				assert.same({ { outcome = "superseded" } }, answers)
				S:off({ rid = RELAX })
				second:respond(200, '{"data":[],"errors":[]}')
				assert.same({ { outcome = "superseded" }, { outcome = "superseded" } }, answers)
			end)

			it("answers failed for a registered scene gone or forgotten while in flight", function()
				add_relax()
				c4.sent = {}
				S:recall_by_rid(RELAX, { action = "static" }, answered)
				S.reg:set_state(RELAX, "gone")
				c4.last_transfer():respond(200, '{"data":[],"errors":[]}')
				assert.equal("failed", answers[1].outcome)
				assert.same({}, sent_to(2001, "HUE_SCENE_STATE"))
			end)

			it("tells a registered scene's device on success", function()
				add_relax()
				c4.sent = {}
				S:recall_by_rid(RELAX, { action = "dynamic_palette" }, answered)
				assert.same({ recall = { action = "dynamic_palette" } }, json.decode(c4.last_transfer().data))
				c4.last_transfer():respond(200, '{"data":[],"errors":[]}')
				assert.same({ { outcome = "ok" } }, answers)
				assert.same({ { id = 2001, command = "HUE_SCENE_STATE",
					params = { rid = RELAX, active = "dynamic_palette", reason = "recall" } } }, sent_to(2001, "HUE_SCENE_STATE"))
				assert.is_true(saw_log("recall Living Room: Relax as dynamic_palette (device 2001)"))
			end)

			it("activates a time-based scene, its duration and brightness ignored", function()
				resync()
				assert.is_true(S:recall_by_rid(F.smart_scene_rid, { action = "activate", duration = 10000, brightness = 50 },
					answered))
				local put = c4.last_transfer()
				assert.equal("https://192.0.2.10/clip/v2/resource/smart_scene/" .. F.smart_scene_rid, put.url)
				assert.same({ recall = { action = "activate" } }, json.decode(put.data))
				put:respond(200, '{"data":[],"errors":[]}')
				assert.same({ { outcome = "ok" } }, answers)
				assert.equal("active", S:smart_scene(F.smart_scene_rid).state)
			end)

			it("assumes the group's level at a brightness and puts it back when the recall fails", function()
				resync({ grouped = grouped_lights({ living_room = true }) })
				local grouped = F.grouped_light_rids.living_room
				assert.equal(50, S.group_level[grouped])
				S:recall_by_rid(RELAX, { action = "static", brightness = 30 }, answered)
				assert.same({ recall = { action = "static", dimming = { brightness = 30 } } },
					json.decode(c4.last_transfer().data))
				assert.equal(30, S.group_level[grouped])
				c4.last_transfer():respond(500, '{"errors":[{"description":"internal error"}],"data":[]}')
				assert.equal(50, S.group_level[grouped])
				assert.same({ outcome = "failed", text = "HTTP 500" }, answers[1])
			end)

			it("starts nothing for a scene in no catalogue, with the bridge away, or when the request is refused at once",
				function()
				resync()
				local n = #c4.transfers
				assert.same({ false, "the scene is not on the bridge" }, { S:recall_by_rid(HOME_SCENE, {}, answered) })
				assert.same({ false, "the scene is not on the bridge" }, { S:recall_by_rid(nil, {}, answered) })
				assert.equal(n, #c4.transfers)
				S = new_scenes({ away = function() return true end })
				resync()
				n = #c4.transfers
				assert.same({ false, "the bridge is away" }, { S:recall_by_rid(RELAX, {}, answered) })
				assert.equal(n, #c4.transfers)
				S = new_scenes({ http = function(req, cb)
					if req.method == "PUT" then
						return cb({ ok = false, err = "bridge identity not verified yet" })
					end
					return http_ctx(req, cb)
				end })
				resync()
				at(T0 + 10)
				assert.same({ false, "bridge identity not verified yet" }, { S:recall_by_rid(RELAX, {}, answered) })
				assert.same({}, answers, "no done when nothing started")
				assert.same({}, winners({ HALLWAY }, T0 + 20), "no record left open")
			end)
		end)

		describe("scene_activated", function()
			it("is told once when a status turns a scene active that this module did not recall", function()
				resync()
				S:on_container(container(F.events.scene_recalled))
				assert.same({ { rid = RELAX, group_rid = F.group_rids.living_room, smart = false } }, activated)
				S:on_container(scene_status(RELAX, "static"))
				assert.equal(1, #activated, "still active: no new start")
				S:on_container(container(F.events.scene_dynamic))
				assert.same({ rid = SAVANNA, group_rid = F.group_rids.living_room, smart = false }, activated[2])
			end)

			it("is not told for this module's own recall within RECALL_ECHO_S", function()
				resync()
				at(T0 + 10)
				S:recall_by_rid(RELAX, { action = "static" }, answered)
				S:on_container(container(F.events.scene_recalled))
				assert.same({}, activated)
				add_relax()
				S:recall({ rid = RELAX })
				at(T0 + 12)
				S:on_container(scene_status(RELAX, "inactive"))
				S:on_container(scene_status(RELAX, "static"))
				assert.same({}, activated, "a device's recall is a Control4 word already")
				at(T0 + 12 + scenes.RECALL_ECHO_S + 1)
				S:on_container(scene_status(RELAX, "inactive"))
				S:on_container(scene_status(RELAX, "static"))
				assert.equal(1, #activated)
			end)

			it("is told for a schedule starting, not for the slots it plays", function()
				resync({ smart = F.smart_scenes })
				S:on_container(container(F.events.smart_activated))
				assert.same({ { rid = F.smart_scene_rids.living, group_rid = F.group_rids.living_room, smart = true } },
					activated)
				S:on_container(container(F.events.smart_slot_scene))
				S:on_container(container(F.events.smart_next_slot))
				assert.equal(1, #activated, "a slot transition is no word")
			end)

			it("is not told for the slot of a schedule this module just activated, its state not heard yet", function()
				resync()  -- Golden hours, inactive, its current slot Nightlight
				at(T0 + 10)
				S:recall_by_rid(F.smart_scene_rid, {}, answered)
				S:on_container(scene_status(NIGHTLIGHT, "inactive"))
				S:on_container(scene_status(NIGHTLIGHT, "static"))
				assert.same({}, activated)
			end)

			it("logs a scene_activated that raises and goes on", function()
				S = new_scenes({ scene_activated = function() error("boom") end })
				resync()
				S:on_container(container(F.events.scene_recalled))
				assert.equal("static", S:scene(RELAX).active)
				assert.is_true(saw_log("scene_activated failed for " .. RELAX))
			end)
		end)

		describe("session_lamps", function()
			it("keeps a trail only for the groups holding a lamp it names; seed_trail brings new ones", function()
				local lamps = { GARAGE }
				S = new_scenes({ session_lamps = function() return lamps end })
				resync()
				at(T0 + 10)
				S:on_container(container(F.events.scene_recalled))
				assert.same({ [GARAGE] = NIGHTLIGHT, [LIVING] = NIGHTLIGHT }, winners({ GARAGE, LIVING, HALLWAY }, T0 + 20),
					"the Living Room keeps no trail")
				lamps = { [HALLWAY] = true }
				assert.equal(1, S:seed_trail())
				assert.same({ [HALLWAY] = RELAX, [LIVING] = RELAX }, winners({ GARAGE, LIVING, HALLWAY }, T0 - 5),
					"seeded from 0; the Downstairs lane is gone")
			end)

			it("keeps none while no area's box reports sessions", function()
				S = new_scenes({ session_lamps = function() return nil end })
				resync()
				assert.same({}, winners({ GARAGE, LIVING }, T0))
				assert.same(0, S:seed_trail())
				S = new_scenes({ session_lamps = function() error("boom") end })
				resync()
				assert.same({}, winners({ GARAGE, LIVING }, T0))
				assert.is_true(saw_log("session_lamps failed"))
			end)
		end)
	end)
end)
