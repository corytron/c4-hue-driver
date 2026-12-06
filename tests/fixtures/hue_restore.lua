-- The Hue side of the room session's end to end (#613;
-- docs/syncbox-restore-design.md 6.3): a Hue room for the TV area of
-- tests/fixtures/hue_entertainment.lua, its scenes with their actions (the
-- capture's Hue facts and the recall of 2.3 and 2.4), one time-based scene
-- over the room and a light sensor in it (2.6's Hue path, which ships off).
-- Written from the public CLIP v2 field names the other fixtures use
-- (tests/fixtures/hue_resources.lua for the room, scene, smart scene and
-- event shapes; tests/fixtures/hue_motion.lua, whose hallway sensor, its
-- motion and its light_level bodies are reused here as they are), never
-- copied from Signify's examples. Ids are made up but UUID-shaped; names are
-- the contract's placeholders.
--
-- The Hue room Living Room holds the devices of the TV area's five lamps,
-- the Shelf Lamp (in no TV area: a lamp of the room the stream never takes,
-- 2.2 "Never touched") and the hallway sensor of hue_motion.lua (its 63 lux
-- reading). The Desk Lamp is in no room: the TV Zone of the e2e's own bodies
-- (tv_left and the desk) reaches beyond the sync's rooms (DD5).
--
-- Scenes of the room (each lists the room's six lamps):
--   evening   Evening   every lamp on at 50 %, 2700 K (370 mirek)
--   watch     Watch     every lamp on at 10 %, 2200 K (454 mirek): the Watch macro's look
--   relax     Relax     every lamp on at 70 %, 2500 K (400 mirek); recalled as dynamic, it
--                       animates (dynamic_palette)
-- and the time-based scene Golden hours over the room, its slots Evening (07:00)
-- and Relax (sunset).
--
--   local R = require("fixtures.hue_restore")
--   R.room, R.room_grouped, R.scenes[key], R.smart, R.room_lamps (keys of
--   hue_entertainment's E.rids), R.levels[key], R.mirek[key]
--   R.room_item()                      the room as GET /room lists it (a table)
--   R.scene_item(key, status)          a scene as GET /scene lists it (a table)
--   R.smart_item(state)                the time-based scene (a table)
--   R.device_items(), R.motion_items(), R.light_level_items(raw)   the sensor's resources
--   R.events.scene(key, status)        a container: the scene's status changed
--   R.events.smart(state)              a container: the time-based scene's state
--   R.events.light_level(raw)          a container: the sensor's new reading
--   R.lux(raw)                         CLIP v2's light_level to lux (10^((raw - 1) / 10000))
local json = require("dkjson")
local E = require("fixtures.hue_entertainment")
local M = require("fixtures.hue_motion")

local R = {}

local function rid(prefix, n)
	return string.format("%s-0000-4000-8000-0000000%s", prefix, n)
end

R.room = rid("4a5b6c7d", "rm613")
R.room_grouped = rid("8e7d6c5b", "rg613")
R.room_name = "Living Room"
R.room_lamps = { "tv_strip", "tv_left", "tv_right", "tv_bar", "floor", "shelf" }

R.scenes = { evening = rid("5c3d2e1f", "ev613"), watch = rid("5c3d2e1f", "wa613"), relax = rid("5c3d2e1f", "rx613") }
R.names = { evening = "Evening", watch = "Watch", relax = "Relax" }
R.levels = { evening = 50, watch = 10, relax = 70 }
R.mirek = { evening = 370, watch = 454, relax = 400 }
R.order = { "evening", "watch", "relax" }

R.smart = rid("6f5e4d3c", "gh613")
R.smart_name = "Golden hours"

-- The hallway sensor of hue_motion.lua, placed in this room.
R.sensor_device = M.devices.hallway
R.sensor_light_level = M.light_level.hallway
R.sensor_raw = 18027

function R.lux(raw)
	return 10 ^ ((raw - 1) / 10000)
end

local function data_of(body)
	return json.decode(body).data
end

-- The items of a hue_motion.lua body whose id or owner is the hallway sensor's.
local function hallway_items(body)
	local out = {}
	for _, item in ipairs(data_of(body)) do
		if item.id == R.sensor_device or (type(item.owner) == "table" and item.owner.rid == R.sensor_device) then
			out[#out + 1] = item
		end
	end
	return out
end

function R.room_item()
	local children = {}
	for _, key in ipairs(R.room_lamps) do
		children[#children + 1] = { rid = E.device_rids[key], rtype = "device" }
	end
	children[#children + 1] = { rid = R.sensor_device, rtype = "device" }
	return { id = R.room, id_v1 = "/groups/7", type = "room", metadata = { name = R.room_name, archetype = "living_room" },
		children = children, services = { { rid = R.room_grouped, rtype = "grouped_light" } } }
end

-- A scene of the room, every lamp at its level and colour temperature.
function R.scene_item(key, status)
	local actions = {}
	for _, lamp in ipairs(R.room_lamps) do
		actions[#actions + 1] = { target = { rid = E.rids[lamp], rtype = "light" }, action = { on = { on = true },
			dimming = { brightness = R.levels[key] }, color_temperature = { mirek = R.mirek[key] } } }
	end
	return { id = R.scenes[key], id_v1 = "/scenes/r613" .. key, type = "scene", actions = actions,
		metadata = { name = R.names[key] }, group = { rid = R.room, rtype = "room" }, speed = 0.6,
		auto_dynamic = false, status = { active = status or "inactive" } }
end

function R.smart_item(state)
	local function slot(target, start)
		return { start_time = start, target = { rid = R.scenes[target], rtype = "scene" } }
	end
	return { id = R.smart, type = "smart_scene", metadata = { name = R.smart_name },
		group = { rid = R.room, rtype = "room" },
		week_timeslots = { { timeslots = { slot("evening", { kind = "time", time = { hour = 7, minute = 0, second = 0 } }),
			slot("relax", { kind = "sunset" }) }, recurrence = { "monday", "tuesday", "wednesday", "thursday", "friday",
			"saturday", "sunday" } } },
		transition_duration = 60000, active_timeslot = { timeslot_id = 0, weekday = "tuesday" },
		state = state or "inactive" }
end

-- The hallway sensor's device, motion and light_level items (hue_motion.lua's).
function R.device_items()
	return hallway_items(M.device)
end

function R.motion_items()
	return hallway_items(M.motion_body)
end

function R.light_level_items(raw)
	local items = hallway_items(M.light_level_body)
	for _, item in ipairs(items) do
		if raw then
			item.light.light_level = raw
			item.light.light_level_report.light_level = raw
		end
	end
	return items
end

-- Event containers ---------------------------------------------------------------------------

R.events = {}

local event_n = 0
local function container(items)
	event_n = event_n + 1
	local id = string.format("9de116fc-%04x-4a2b-8c3d-0000000613e0", event_n)
	return json.encode({ { creationtime = "2026-11-17T12:00:00Z", id = id, type = "update", data = items } })
end

function R.events.scene(key, status)
	local item = { id = R.scenes[key], type = "scene", status = { active = status } }
	if status ~= "inactive" then
		item.status.last_recall = "2026-11-17T12:00:00.000Z"
	end
	return container({ item })
end

function R.events.smart(state)
	return container({ { id = R.smart, type = "smart_scene", state = state,
		active_timeslot = { timeslot_id = 0, weekday = "tuesday" } } })
end

function R.events.light_level(raw)
	return container({ { id = R.sensor_light_level, owner = { rid = R.sensor_device, rtype = "device" },
		type = "light_level", light = { light_level = raw, light_level_valid = true,
			light_level_report = { changed = "2026-11-17T12:00:00.000Z", light_level = raw } } } })
end

return R
