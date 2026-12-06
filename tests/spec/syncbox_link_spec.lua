-- syncbox/link.lua (2.0 beta stage 2, #534): the sync box's side of the
-- HUE_SYNCBOX binding (docs/hdmi-sync-stage2-design.md §3.8, contracts C5);
-- stage 4 (#568, docs/hdmi-sync-stage4-design.md §6): the sync state, STATE,
-- STOP_AREA and STOPPED (O12, research W10); 2.0 beta 5 (#586,
-- docs/syncbox-resync-design.md §6.2 and §7.5): `keeping`, the Resume Guard's
-- word, on the hello and on STATE.
-- Placeholders only: bridge 001788fffe123abc, box 0A1B2C3D4E5F.
package.path = "src/hue_syncbox/?.lua;" .. package.path

local json = require("dkjson")
local log = require("common.log")

local BRIDGE = "001788fffe123abc"
local BOX = "0A1B2C3D4E5F"
local TV = "6a7b8c9d-0000-4000-8000-0000000ea001"
local OFFICE = "6a7b8c9d-0000-4000-8000-0000000ea002"
local DEVICE = 2001

-- What the Hue Bridge's decoder does: dkjson, null → nil, an error as nil and a text.
local function decode(text)
	local value, _, err = json.decode(text)
	if err then
		return nil, err
	end
	return value
end

describe("syncbox.link", function()
	local link, l, sent, lines, answer

	local function new_l(extra)
		local deps = {
			send = function(binding, command, params)
				sent[#sent + 1] = { binding = binding, command = command, params = params }
				return answer
			end,
			log = log,
			device_id = function() return DEVICE end,
			decode = decode,
		}
		for k, v in pairs(extra or {}) do
			deps[k] = v
		end
		return link.new(deps)
	end

	local function saw(text)
		for _, line in ipairs(lines) do
			if line:find(text, 1, true) then
				return true
			end
		end
		return false
	end

	-- A CONFIGURE's params with `areas` the JSON of `list`.
	local function configure(list, extra)
		local params = { bridge_id = BRIDGE, match = "true", areas = json.encode(list) }
		for k, v in pairs(extra or {}) do
			params[k] = v
		end
		return params
	end

	local function area(id, name, extra)
		local out = { id = id, name = name, type = "screen", status = "inactive", lamps = 5, rooms = { "Living Room" } }
		for k, v in pairs(extra or {}) do
			out[k] = v
		end
		return out
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		package.loaded["syncbox.link"] = nil
		link = require("syncbox.link")
		sent, answer = {}, nil
		l = new_l()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("module", function()
		it("has the contract's binding and message names", function()
			assert.equal(1, link.BINDING)
			assert.equal("HUE_SYNCBOX", link.CLASS)
			assert.equal("HUE_SYNCBOX_HELLO", link.HELLO)
			assert.equal("HUE_SYNCBOX_GOODBYE", link.GOODBYE)
			assert.equal("HUE_SYNCBOX_CONFIGURE", link.CONFIGURE)
			assert.equal("HUE_SYNCBOX_AREA", link.AREA)
			assert.equal("HUE_SYNCBOX_STATE", link.STATE)
			assert.equal("HUE_SYNCBOX_STOP_AREA", link.STOP_AREA)
			assert.equal("HUE_SYNCBOX_STOPPED", link.STOPPED)
			assert.equal("HUE_SYNCBOX_ASK_HELLO", link.ASK_HELLO)
			assert.equal(64, link.AREAS_MAX)
		end)

		it("needs send", function()
			assert.has_error(function() link.new({}) end)
			assert.has_error(function() link.new() end)
		end)

		it("handles the four messages from the bridge, nothing else", function()
			assert.is_true(link.handles("HUE_SYNCBOX_CONFIGURE"))
			assert.is_true(link.handles("HUE_SYNCBOX_AREA"))
			assert.is_true(link.handles("HUE_SYNCBOX_STOPPED"))
			assert.is_true(link.handles("HUE_SYNCBOX_ASK_HELLO"))
			assert.is_false(link.handles("HUE_SYNCBOX_HELLO"))
			assert.is_false(link.handles("HUE_SYNCBOX_STATE"))
			assert.is_false(link.handles("HUE_SYNCBOX_STOP_AREA"))
			assert.is_false(link.handles("HUE_BRIDGE_LINK"))
			assert.is_false(link.handles(nil))
		end)

		it("checks ids: the box's 12 hex digits upper case, a bridge's and an area's lower case", function()
			assert.equal(BOX, link.box_id(BOX:lower()))
			assert.is_nil(link.box_id("0A1B2C3D4E5"))
			assert.is_nil(link.box_id("0A1B2C3D4E5G"))
			assert.is_nil(link.box_id(12))
			assert.equal(BRIDGE, link.bridge_id(BRIDGE:upper()))
			assert.is_nil(link.bridge_id("001788fffe12-abc"))
			assert.is_nil(link.bridge_id(("a"):rep(65)))
			assert.equal(TV, link.area_id(TV:upper()))
			assert.is_nil(link.area_id("groups/3"))
			assert.is_nil(link.area_id("../light"))
			assert.is_nil(link.area_id(("a"):rep(65)))
			assert.is_nil(link.area_id(""))
		end)
	end)

	describe("hello()", function()
		it("sends HUE_SYNCBOX_HELLO on binding 1 with this device, the box, its bridge and its area, as strings", function()
			assert.is_true(l:hello(BOX:lower(), BRIDGE:upper(), TV))
			assert.same({ { binding = 1, command = "HUE_SYNCBOX_HELLO",
				params = { device_id = "2001", box_id = BOX, bridge_id = BRIDGE, area_id = TV } } }, sent)
		end)

		it("leaves out what the box does not know yet, and what is no id (one debug line each)", function()
			assert.is_true(l:hello(nil, "", nil))
			assert.same({ device_id = "2001" }, sent[1].params)
			assert.is_true(l:hello("nonsense", "001788fffe12/abc", "groups/3"))
			assert.same({ device_id = "2001" }, sent[2].params)
			assert.is_true(saw("the box id nonsense is left out"))
			assert.is_true(saw("the bridge id 001788fffe12/abc is left out"))
			assert.is_true(saw("the area id groups/3 is left out"))
		end)

		it("leaves out a device id that is none, and reads C4:GetDeviceID by default", function()
			l = new_l({ device_id = function() return nil end })
			l:hello(BOX, BRIDGE, TV)
			assert.is_nil(sent[1].params.device_id)
			l = new_l({ device_id = function() error("no runtime") end })
			l:hello(BOX, BRIDGE, TV)
			assert.is_nil(sent[2].params.device_id)
			local saved = _G.C4
			_G.C4 = { GetDeviceID = function() return 1999 end }
			local ok, err = pcall(function()
				l = link.new({ send = function(binding, command, params)
					sent[#sent + 1] = { binding = binding, command = command, params = params }
				end })
				l:hello(BOX, BRIDGE, TV)
			end)
			_G.C4 = saved
			assert(ok, err)
			assert.equal("1999", sent[3].params.device_id)
		end)

		it("carries the sync state as true or false, and leaves it out while unknown (stage 4)", function()
			l:hello(BOX, BRIDGE, TV, true)
			assert.same({ device_id = "2001", box_id = BOX, bridge_id = BRIDGE, area_id = TV, syncing = "true" },
				sent[1].params)
			l:hello(BOX, BRIDGE, TV, false)
			assert.equal("false", sent[2].params.syncing)
			l:hello(BOX, BRIDGE, TV, "true")
			assert.equal("true", sent[3].params.syncing, "the message's own text is taken too")
			for i, value in ipairs({ nil, "yes", 1, {} }) do
				l:hello(BOX, BRIDGE, TV, value)
				assert.is_nil(sent[3 + i].params.syncing, tostring(value))
			end
		end)

		it("carries keeping (#586) as true or false, and leaves it out while the driver passes none", function()
			l:hello(BOX, BRIDGE, TV, true, true)
			assert.same({ device_id = "2001", box_id = BOX, bridge_id = BRIDGE, area_id = TV, syncing = "true",
				keeping = "true" }, sent[1].params)
			l:hello(BOX, BRIDGE, TV, true, false)
			assert.equal("false", sent[2].params.keeping)
			l:hello(BOX, BRIDGE, TV, false, "true")
			assert.equal("true", sent[3].params.keeping, "the message's own text is taken too")
			assert.equal("false", sent[3].params.syncing, "keeping does not follow the raw sync state")
			l:hello(BOX, BRIDGE, TV, true, nil)
			assert.is_nil(sent[4].params.keeping, "nil: left out")
			for i, value in ipairs({ "yes", 1, {} }) do
				l:hello(BOX, BRIDGE, TV, true, value)
				assert.is_nil(sent[4 + i].params.keeping, tostring(value))
			end
			l:hello(BOX, BRIDGE, TV)
			assert.same({ device_id = "2001", box_id = BOX, bridge_id = BRIDGE, area_id = TV }, sent[8].params,
				"an older caller's message is what it was")
		end)

		it("is false when nothing went out: no bridge bound, or the send raised (with a warning)", function()
			answer = false
			assert.is_false(l:hello(BOX, BRIDGE, TV))
			assert.is_true(saw("not sent (no Hue Bridge bound)"))
			l = new_l({ send = function() error("no such device") end })
			assert.is_false(l:hello(BOX, BRIDGE, TV))
			assert.is_true(saw("HUE_SYNCBOX_HELLO failed"))
		end)
	end)

	describe("update()", function()
		it("sends the hello again only when the box, its bridge or its area changed", function()
			assert.is_true(l:update(BOX, BRIDGE, TV))
			assert.is_false(l:update(BOX, BRIDGE, TV))
			assert.is_false(l:update(BOX:lower(), BRIDGE:upper(), TV:upper()), "the same ids in another case")
			assert.is_true(l:update(BOX, BRIDGE, OFFICE))
			assert.is_true(l:update(BOX, nil, OFFICE))
			assert.is_true(l:update(nil, nil, OFFICE))
			assert.equal(4, #sent)
		end)

		it("tries again after a hello that did not go out", function()
			answer = false
			assert.is_false(l:update(BOX, BRIDGE, TV))
			answer = nil
			assert.is_true(l:update(BOX, BRIDGE, TV))
		end)

		it("sends again after reset() and after a goodbye", function()
			l:update(BOX, BRIDGE, TV)
			l:reset()
			assert.is_true(l:update(BOX, BRIDGE, TV))
			l:goodbye(BOX)
			assert.is_true(l:update(BOX, BRIDGE, TV))
		end)

		it("sends STATE, not the hello, when only the sync state changed (stage 4)", function()
			assert.is_true(l:update(BOX, BRIDGE, TV, false))
			assert.equal("HUE_SYNCBOX_HELLO", sent[1].command)
			assert.is_false(l:update(BOX, BRIDGE, TV, false))
			assert.is_true(l:update(BOX, BRIDGE, TV, true))
			assert.same({ binding = 1, command = "HUE_SYNCBOX_STATE", params = { device_id = "2001", box_id = BOX,
				bridge_id = BRIDGE, area_id = TV, syncing = "true" } }, sent[2])
			assert.is_false(l:update(BOX, BRIDGE, TV, true))
			assert.is_true(l:update(BOX, BRIDGE, OFFICE, false), "the area changed too: the hello says both")
			assert.same({ "HUE_SYNCBOX_HELLO", "false" }, { sent[3].command, sent[3].params.syncing })
			assert.equal(3, #sent)
		end)

		it("sends STATE once the sync state is known after a hello without it, and never for an unknown one", function()
			l:update(BOX, BRIDGE, TV, nil)
			assert.is_nil(sent[1].params.syncing)
			assert.is_false(l:update(BOX, BRIDGE, TV, nil))
			assert.is_false(l:update(BOX, BRIDGE, TV, "maybe"))
			assert.is_true(l:update(BOX, BRIDGE, TV, false))
			assert.same({ "HUE_SYNCBOX_STATE", "false" }, { sent[2].command, sent[2].params.syncing })
		end)

		it("sends STATE once after an AREA from the bridge, even when nothing changed", function()
			l:update(BOX, BRIDGE, TV, false)
			assert.is_truthy(l:received("HUE_SYNCBOX_AREA", { id = TV, status = "active", streamer = "this_box" }))
			assert.is_true(l:update(BOX, BRIDGE, TV, false))
			assert.same({ "HUE_SYNCBOX_STATE", "false" }, { sent[2].command, sent[2].params.syncing })
			assert.is_false(l:update(BOX, BRIDGE, TV, false), "once")
			l:received("HUE_SYNCBOX_AREA", { id = "../x", status = "active", streamer = "this_box" })
			assert.is_false(l:update(BOX, BRIDGE, TV, false), "a dropped AREA asks for nothing")
			l:received("HUE_SYNCBOX_AREA", { id = OFFICE, status = "inactive", streamer = "none" })
			assert.is_false(l:update(BOX, BRIDGE, TV, nil), "not while the sync state is unknown")
			assert.is_true(l:update(BOX, BRIDGE, TV, false), "but at the first read that knows it")
			assert.equal(3, #sent)
		end)

		it("sends STATE when only keeping changed, with the sync state next to it (#586)", function()
			assert.is_true(l:update(BOX, BRIDGE, TV, true, false))
			assert.same({ "HUE_SYNCBOX_HELLO", "true", "false" },
				{ sent[1].command, sent[1].params.syncing, sent[1].params.keeping })
			assert.is_false(l:update(BOX, BRIDGE, TV, true, false), "nothing changed")
			assert.is_true(l:update(BOX, BRIDGE, TV, true, true), "armed: the guard keeps the sync")
			assert.same({ binding = 1, command = "HUE_SYNCBOX_STATE", params = { device_id = "2001", box_id = BOX,
				bridge_id = BRIDGE, area_id = TV, syncing = "true", keeping = "true" } }, sent[2])
			assert.is_false(l:update(BOX, BRIDGE, TV, true, true))
			-- The box leaves sync for a resync: the raw state changes, keeping holds.
			assert.is_true(l:update(BOX, BRIDGE, TV, false, true))
			assert.same({ "HUE_SYNCBOX_STATE", "false", "true" },
				{ sent[3].command, sent[3].params.syncing, sent[3].params.keeping })
			-- A deliberate stop clears the guard before the box stops: keeping goes first.
			assert.is_true(l:update(BOX, BRIDGE, TV, true, false))
			assert.same({ "HUE_SYNCBOX_STATE", "true", "false" },
				{ sent[4].command, sent[4].params.syncing, sent[4].params.keeping })
			assert.equal(4, #sent)
		end)

		it("sends the hello, with keeping, when the area changed too (#586)", function()
			l:update(BOX, BRIDGE, TV, true, true)
			assert.is_true(l:update(BOX, BRIDGE, OFFICE, true, true))
			assert.same({ "HUE_SYNCBOX_HELLO", OFFICE, "true" },
				{ sent[2].command, sent[2].params.area_id, sent[2].params.keeping })
		end)

		it("sends no STATE for a keeping change while the sync state is unknown: the bridge reads none (#586)", function()
			l:update(BOX, BRIDGE, TV, nil, false)
			assert.is_nil(sent[1].params.syncing)
			assert.equal("false", sent[1].params.keeping)
			assert.is_false(l:update(BOX, BRIDGE, TV, nil, true))
			assert.equal(1, #sent)
			assert.is_true(l:update(BOX, BRIDGE, TV, false, true), "at the first read that knows it")
			assert.same({ "HUE_SYNCBOX_STATE", "false", "true" },
				{ sent[2].command, sent[2].params.syncing, sent[2].params.keeping })
		end)

		it("tells the bridge when the driver stops passing keeping, and sends nothing for a caller that never did", function()
			l:update(BOX, BRIDGE, TV, true)
			assert.is_false(l:update(BOX, BRIDGE, TV, true), "an older caller: no STATE for no change")
			assert.is_false(l:update(BOX, BRIDGE, TV, true, "maybe"), "no flag, no change")
			l:update(BOX, BRIDGE, TV, true, true)
			assert.equal("HUE_SYNCBOX_STATE", sent[2].command)
			assert.equal("true", sent[2].params.keeping)
			assert.is_true(l:update(BOX, BRIDGE, TV, true, nil), "the guard failed: the bridge must not keep a stale true")
			assert.same({ "HUE_SYNCBOX_STATE", "true" }, { sent[3].command, sent[3].params.syncing })
			assert.is_nil(sent[3].params.keeping)
			assert.is_false(l:update(BOX, BRIDGE, TV, true, nil))
		end)

		it("tries a STATE that carries keeping again after one that did not go out (#586)", function()
			l:update(BOX, BRIDGE, TV, true, false)
			answer = false
			assert.is_false(l:update(BOX, BRIDGE, TV, true, true))
			answer = nil
			assert.is_true(l:update(BOX, BRIDGE, TV, true, true))
			assert.same({ "HUE_SYNCBOX_STATE", "true" }, { sent[3].command, sent[3].params.keeping })
		end)

		it("sends keeping again with the STATE after an AREA, and forgets it at reset() (#586)", function()
			l:update(BOX, BRIDGE, TV, true, true)
			l:received("HUE_SYNCBOX_AREA", { id = TV, status = "active", streamer = "this_box" })
			assert.is_true(l:update(BOX, BRIDGE, TV, true, true))
			assert.same({ "HUE_SYNCBOX_STATE", "true" }, { sent[2].command, sent[2].params.keeping })
			l:reset()
			assert.is_true(l:update(BOX, BRIDGE, TV, true, true))
			assert.equal("HUE_SYNCBOX_HELLO", sent[3].command)
			assert.equal("true", sent[3].params.keeping)
		end)

		it("tries STATE again after one that did not go out", function()
			l:update(BOX, BRIDGE, TV, false)
			answer = false
			assert.is_false(l:update(BOX, BRIDGE, TV, true))
			answer = nil
			assert.is_true(l:update(BOX, BRIDGE, TV, true))
			assert.equal("HUE_SYNCBOX_STATE", sent[3].command)
		end)

		it("leaves out of STATE what is no id, with one debug line", function()
			l:update("nonsense", BRIDGE, TV, false)
			l:update("nonsense", BRIDGE, TV, true)
			assert.same({ device_id = "2001", bridge_id = BRIDGE, area_id = TV, syncing = "true" }, sent[2].params)
			assert.is_true(saw("the box id nonsense is left out of HUE_SYNCBOX_STATE"))
		end)
	end)

	-- #613 (docs/syncbox-restore-design.md 5.7, 6.2 H): sessions and room on the
	-- hello and STATE, and the room session's own message.
	describe("sessions and room on HELLO and STATE (#613)", function()
		it("carries sessions as true while the driver has them, and the room's view, else leaves them out", function()
			assert.is_true(l:hello(BOX, BRIDGE, TV, true, false, "off", true))
			assert.same({ device_id = "2001", box_id = BOX, bridge_id = BRIDGE, area_id = TV, syncing = "true",
				keeping = "false", sessions = "true", room = "off" }, sent[1].params)
			for _, room in ipairs({ "on", "unknown" }) do
				l:hello(BOX, BRIDGE, TV, true, false, room, "true")
				assert.equal(room, sent[#sent].params.room)
				assert.equal("true", sent[#sent].params.sessions)
			end
			for i, value in ipairs({ "standby", "ON", 1, {}, true }) do
				l:hello(BOX, BRIDGE, TV, true, false, value, false)
				assert.is_nil(sent[3 + i].params.room, tostring(value))
				assert.is_nil(sent[3 + i].params.sessions, "false or nil: left out, as an older box")
			end
			l:hello(BOX, BRIDGE, TV, true, false)
			assert.same({ device_id = "2001", box_id = BOX, bridge_id = BRIDGE, area_id = TV, syncing = "true",
				keeping = "false" }, sent[#sent].params, "an older caller's message is what it was")
		end)

		it("sends no mode: the first draft's field is gone (DD9, OQ3)", function()
			l:hello(BOX, BRIDGE, TV, true, false, "on", true)
			l:update(BOX, BRIDGE, TV, false, false, "on", true)
			l:room("room_off", { at = 1764950400000, via = "director" }, BOX, BRIDGE, TV)
			for _, m in ipairs(sent) do
				assert.is_nil(m.params.mode, m.command)
			end
		end)

		it("sends a STATE when only the room changed, the sync state next to it", function()
			assert.is_true(l:update(BOX, BRIDGE, TV, false, false, "off", true))
			assert.equal("HUE_SYNCBOX_HELLO", sent[1].command)
			assert.is_false(l:update(BOX, BRIDGE, TV, false, false, "off", true), "nothing changed")
			assert.is_true(l:update(BOX, BRIDGE, TV, false, false, "on", true))
			assert.same({ binding = 1, command = "HUE_SYNCBOX_STATE", params = { device_id = "2001", box_id = BOX,
				bridge_id = BRIDGE, area_id = TV, syncing = "false", keeping = "false", sessions = "true",
				room = "on" } }, sent[2])
			assert.is_false(l:update(BOX, BRIDGE, TV, false, false, "on", true))
			assert.is_true(l:update(BOX, BRIDGE, TV, false, false, "unknown", true))
			assert.equal("unknown", sent[3].params.room)
			assert.is_true(l:update(BOX, BRIDGE, TV, false, false, nil, true), "the view gone: told as left out")
			assert.is_nil(sent[4].params.room)
			assert.equal(4, #sent)
		end)

		it("sends a STATE when the sessions flag appears or goes, and none for a room change while the sync"
			.. " state is unknown", function()
			l:update(BOX, BRIDGE, TV, true, nil, "on", nil)
			assert.is_nil(sent[1].params.sessions)
			assert.is_true(l:update(BOX, BRIDGE, TV, true, nil, "on", true))
			assert.equal("true", sent[2].params.sessions)
			assert.is_true(l:update(BOX, BRIDGE, TV, true, nil, "on", nil))
			assert.is_nil(sent[3].params.sessions)
			l:reset()
			l:update(BOX, BRIDGE, TV, nil, nil, "off", true)
			assert.is_false(l:update(BOX, BRIDGE, TV, nil, nil, "on", true), "the bridge reads no STATE without it")
			assert.is_true(l:update(BOX, BRIDGE, TV, false, nil, "on", true))
			assert.same({ "HUE_SYNCBOX_STATE", "on" }, { sent[5].command, sent[5].params.room })
		end)

		it("tries a STATE that carries a new room again after one that did not go out", function()
			l:update(BOX, BRIDGE, TV, true, false, "off", true)
			answer = false
			assert.is_false(l:update(BOX, BRIDGE, TV, true, false, "on", true))
			answer = nil
			assert.is_true(l:update(BOX, BRIDGE, TV, true, false, "on", true))
			assert.same({ "HUE_SYNCBOX_STATE", "on" }, { sent[3].command, sent[3].params.room })
		end)

		it("sends the hello, with sessions and room, when the area changed too", function()
			l:update(BOX, BRIDGE, TV, true, false, "on", true)
			assert.is_true(l:update(BOX, BRIDGE, OFFICE, true, false, "off", true))
			assert.same({ "HUE_SYNCBOX_HELLO", OFFICE, "off", "true" },
				{ sent[2].command, sent[2].params.area_id, sent[2].params.room, sent[2].params.sessions })
		end)
	end)

	describe("room() (#613)", function()
		local AT = 1764950400123 -- an epoch in ms: beyond a 32-bit integer

		it("sends HUE_SYNCBOX_ROOM on binding 1: the ids, the event, at, seq, via and ambient, all strings", function()
			assert.is_true(l:room("room_on", { at = AT, via = "director", ambient = "dim" }, BOX:lower(),
				BRIDGE:upper(), TV:upper()))
			assert.same({ { binding = 1, command = "HUE_SYNCBOX_ROOM", params = { device_id = "2001", box_id = BOX,
				bridge_id = BRIDGE, area_id = TV, event = "room_on", at = "1764950400123", seq = "1", via = "director",
				ambient = "dim" } } }, sent)
			for k, v in pairs(sent[1].params) do
				assert.equal("string", type(v), k)
			end
			assert.equal("HUE_SYNCBOX_ROOM", link.ROOM)
			assert.is_true(saw("HUE_SYNCBOX_ROOM room_on (seq 1, via director, dim)"))
		end)

		it("takes the four events, and every via the contract names; at is a whole number of ms", function()
			local vias = { "director", "room", "stop", "navigator", "programming", "follow" }
			local events = { "room_on", "room_off", "user_enable", "user_disable" }
			for i, via in ipairs(vias) do
				local event = events[(i - 1) % 4 + 1]
				assert.is_true(l:room(event, { at = AT + i + 0.6, via = via }, BOX, BRIDGE, TV))
				assert.same({ event, via, tostring(i), string.format("%d", 1764950400123 + i) },
					{ sent[i].params.event, sent[i].params.via, sent[i].params.seq, sent[i].params.at })
				assert.is_nil(sent[i].params.ambient, "no verdict: left out")
			end
		end)

		it("counts seq up for the whole run: across a reset(), a goodbye and a message that did not go out", function()
			l:room("room_on", { at = AT }, BOX, BRIDGE, TV)
			l:reset()
			l:room("room_off", { at = AT }, BOX, BRIDGE, TV)
			l:goodbye(BOX)
			answer = false
			assert.is_false(l:room("user_enable", { at = AT }, BOX, BRIDGE, TV))
			answer = nil
			l:room("user_disable", { at = AT }, BOX, BRIDGE, TV)
			local seqs = {}
			for _, m in ipairs(sent) do
				if m.command == "HUE_SYNCBOX_ROOM" then seqs[#seqs + 1] = m.params.seq end
			end
			assert.same({ "1", "2", "3", "4" }, seqs)
		end)

		it("sends nothing for an unknown event, no area id or no time (one debug line each)", function()
			assert.is_false(l:room("room_onn", { at = AT }, BOX, BRIDGE, TV))
			assert.is_true(saw("HUE_SYNCBOX_ROOM not sent: room_onn is no room event"))
			assert.is_false(l:room(nil, { at = AT }, BOX, BRIDGE, TV))
			assert.is_false(l:room("room_off", { at = AT }, BOX, BRIDGE, nil))
			assert.is_false(l:room("room_off", { at = AT }, BOX, BRIDGE, "../x"))
			assert.is_true(saw("HUE_SYNCBOX_ROOM room_off not sent: no area"))
			assert.is_false(l:room("room_off", {}, BOX, BRIDGE, TV))
			assert.is_false(l:room("room_off", { at = "soon" }, BOX, BRIDGE, TV))
			assert.is_false(l:room("room_off", { at = -1 }, BOX, BRIDGE, TV))
			assert.is_false(l:room("room_off", { at = 1 / 0 }, BOX, BRIDGE, TV))
			assert.is_false(l:room("room_off", nil, BOX, BRIDGE, TV))
			assert.is_true(saw("HUE_SYNCBOX_ROOM room_off not sent: no time"))
			assert.same({}, sent)
			assert.is_true(l:room("room_off", { at = AT }, BOX, BRIDGE, TV))
			assert.equal("1", sent[1].params.seq, "nothing counted for a message never built")
		end)

		it("leaves out a via or an ambient it does not know, and an id that is none", function()
			l:room("room_on", { at = AT, via = "telepathy", ambient = "dusky" }, "nonsense", nil, TV)
			assert.same({ device_id = "2001", area_id = TV, event = "room_on", at = "1764950400123", seq = "1" },
				sent[1].params)
			l:room("room_on", { at = AT, ambient = "bright" }, BOX, BRIDGE, TV)
			assert.equal("bright", sent[2].params.ambient)
		end)

		it("is false when nothing went out: no bridge bound, or the send raised", function()
			answer = false
			assert.is_false(l:room("room_on", { at = AT }, BOX, BRIDGE, TV))
			l = new_l({ send = function() error("no such device") end })
			assert.is_false(l:room("room_on", { at = AT }, BOX, BRIDGE, TV))
			assert.is_true(saw("HUE_SYNCBOX_ROOM failed"))
		end)
	end)

	describe("stop_area()", function()
		it("sends HUE_SYNCBOX_STOP_AREA on binding 1 with this device, the box, its bridge and the area", function()
			assert.is_true(l:stop_area(TV:upper(), BOX:lower(), BRIDGE:upper()))
			assert.same({ { binding = 1, command = "HUE_SYNCBOX_STOP_AREA",
				params = { device_id = "2001", box_id = BOX, bridge_id = BRIDGE, area_id = TV } } }, sent)
			for k, v in pairs(sent[1].params) do
				assert.equal("string", type(v), k)
			end
		end)

		it("sends nothing for an area id that is none, with one debug line", function()
			assert.is_false(l:stop_area(nil, BOX, BRIDGE))
			for _, bad in ipairs({ "", "../light", "groups/3", ("a"):rep(65), 7 }) do
				assert.is_false(l:stop_area(bad, BOX, BRIDGE))
			end
			assert.same({}, sent)
			assert.is_true(saw("HUE_SYNCBOX_STOP_AREA not sent: the area id ../light is not one"))
		end)

		it("leaves out the box or the bridge it does not know", function()
			assert.is_true(l:stop_area(TV, nil, "not/an/id"))
			assert.same({ device_id = "2001", area_id = TV }, sent[1].params)
		end)

		it("is false when nothing went out, and then reads no answer for that area", function()
			answer = false
			assert.is_false(l:stop_area(TV, BOX, BRIDGE))
			answer = nil
			assert.is_nil(l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "true", reason = "stopped" }))
			assert.is_true(saw("did not ask to stop that area"))
		end)
	end)

	describe("goodbye()", function()
		it("sends HUE_SYNCBOX_GOODBYE on binding 1 with this device and the box", function()
			assert.is_true(l:goodbye(BOX:lower()))
			assert.same({ { binding = 1, command = "HUE_SYNCBOX_GOODBYE", params = { device_id = "2001", box_id = BOX } } },
				sent)
			assert.is_true(l:goodbye(nil))
			assert.same({ device_id = "2001" }, sent[2].params)
		end)
	end)

	describe("received() CONFIGURE", function()
		it("reads the bridge's id, match and areas", function()
			local got = l:received("HUE_SYNCBOX_CONFIGURE", configure({
				area(TV, "Living Room TV", { status = "active", rooms = { "Living Room", "Kitchen" } }),
				area(OFFICE, "Office", { type = "music", lamps = 3, rooms = {} }),
			}))
			assert.same({ kind = "configure", bridge_id = BRIDGE, match = true, areas = {
				{ id = TV, name = "Living Room TV", type = "screen", status = "active", lamps = 5,
					rooms = { "Living Room", "Kitchen" } },
				{ id = OFFICE, name = "Office", type = "music", status = "inactive", lamps = 3, rooms = {} },
			} }, got)
		end)

		it("reads match false, with or without a bridge id, and no areas as none", function()
			assert.same({ kind = "configure", bridge_id = nil, match = false, areas = {} },
				l:received("HUE_SYNCBOX_CONFIGURE", { match = "false" }))
			assert.same({ kind = "configure", bridge_id = BRIDGE, match = false, areas = {} },
				l:received("HUE_SYNCBOX_CONFIGURE", { match = "false", bridge_id = BRIDGE:upper(), areas = "[]" }))
		end)

		it("reads a list C4:JsonEncode wrote as an object with keys 1, 2, ... in their order", function()
			local text = '{"2":' .. json.encode(area(OFFICE, "Office")) .. ',"1":' .. json.encode(area(TV, "Living Room TV"))
				.. '}'
			local got = l:received("HUE_SYNCBOX_CONFIGURE", { bridge_id = BRIDGE, match = "true", areas = text })
			assert.same({ TV, OFFICE }, { got.areas[1].id, got.areas[2].id })
			text = json.encode(area(TV, "Living Room TV", { rooms = { ["1"] = "Den", ["2"] = "Hall" } }))
			got = l:received("HUE_SYNCBOX_CONFIGURE", { bridge_id = BRIDGE, match = "true", areas = "[" .. text .. "]" })
			assert.same({ "Den", "Hall" }, got.areas[1].rooms)
		end)

		it("drops a malformed message with one debug line", function()
			local cases = {
				{ match = "yes", bridge_id = BRIDGE, areas = "[]" },
				{ bridge_id = BRIDGE, areas = "[]" },
				{ match = "true", areas = "[]" },
				{ match = "true", bridge_id = "001788fffe12/abc", areas = "[]" },
				{ match = "false", bridge_id = { BRIDGE }, areas = "[]" },
				{ match = "true", bridge_id = BRIDGE, areas = { area(TV, "TV") } },
				{ match = "true", bridge_id = BRIDGE, areas = "[" .. ("1,"):rep(40000) .. "1]" },
				{ match = "true", bridge_id = BRIDGE, areas = "[{" },
				{ match = "true", bridge_id = BRIDGE, areas = "null" },
				{ match = "true", bridge_id = BRIDGE, areas = '"text"' },
				{ match = "true", bridge_id = BRIDGE, areas = '{"name":"not a list"}' },
				{ match = "true", bridge_id = BRIDGE, areas = '{"0":{}}' },
			}
			for i, params in ipairs(cases) do
				local before = #lines
				assert.is_nil(l:received("HUE_SYNCBOX_CONFIGURE", params), tostring(i))
				assert.equal(before + 1, #lines, tostring(i))
				assert.truthy(lines[#lines]:find("HUE_SYNCBOX_CONFIGURE dropped", 1, true), lines[#lines])
			end
			assert.is_nil(l:received("HUE_SYNCBOX_CONFIGURE", nil))
			assert.is_true(saw("no parameters"))
		end)

		it("survives a decoder that raises", function()
			l = new_l({ decode = function() error("bad json") end })
			assert.is_nil(l:received("HUE_SYNCBOX_CONFIGURE", configure({})))
			assert.is_true(saw("its areas are not JSON"))
		end)

		it("leaves out an area without an id or a name, or one seen before, with one debug line", function()
			local got = l:received("HUE_SYNCBOX_CONFIGURE", configure({
				area(TV, "Living Room TV"),
				area("../light", "Bad"),
				area(nil, "No id"),
				area(OFFICE, nil),
				area(OFFICE, ""),
				area(OFFICE, 42),
				area(TV, "Again"),
				"junk",
				area(OFFICE, "Office"),
			}))
			assert.same({ TV, OFFICE }, { got.areas[1].id, got.areas[2].id })
			assert.equal(2, #got.areas)
			assert.is_true(saw("7 area(s) without an id or a name left out"))
		end)

		it("checks every field: an unknown type is other, status inactive, lamps a whole number or 0", function()
			local got = l:received("HUE_SYNCBOX_CONFIGURE", configure({
				area(TV, "A", { type = "hologram", status = "streaming", lamps = "7" }),
				area("ea-b", "B", { type = { "screen" }, status = { "active" }, lamps = 1e999 }),
				area("ea-c", "C", { lamps = -1 }),
				area("ea-d", "D", { lamps = 256 }),
				area("ea-e", "E", { lamps = 2.6 }),
			}))
			assert.same({ "other", "inactive", 7 }, { got.areas[1].type, got.areas[1].status, got.areas[1].lamps })
			assert.same({ "other", "inactive", 0 }, { got.areas[2].type, got.areas[2].status, got.areas[2].lamps })
			assert.same({ 0, 0, 3 }, { got.areas[3].lamps, got.areas[4].lamps, got.areas[5].lamps })
		end)

		it("takes names and rooms through peer_text: no control characters, at most 256 bytes", function()
			local long = ("x"):rep(300)
			local got = l:received("HUE_SYNCBOX_CONFIGURE", configure({
				area(TV, "Living\nRoom\27 TV", { rooms = { "Den\r", 7, "", long, { "table" } } }),
				area(OFFICE, long),
			}))
			assert.equal("LivingRoom TV", got.areas[1].name)
			assert.same({ "Den", ("x"):rep(253) .. "..." }, got.areas[1].rooms)
			assert.equal(256, #got.areas[2].name)
		end)

		it("keeps at most 64 areas and 32 rooms an area", function()
			local list, many = {}, {}
			for i = 1, 32 + 5 do
				many[i] = string.format("Room %02d", i)
			end
			for i = 1, 70 do
				list[i] = area(string.format("ea-%02d", i), string.format("Area %02d", i), { rooms = many })
			end
			local got = l:received("HUE_SYNCBOX_CONFIGURE", configure(list))
			assert.equal(64, #got.areas)
			assert.equal("ea-64", got.areas[64].id)
			assert.equal(32, #got.areas[1].rooms)
			assert.equal("Room 32", got.areas[1].rooms[32])
		end)

		it("decodes with common.https by default (C4:JsonDecode under pcall)", function()
			local saved = _G.C4
			_G.C4 = { JsonDecode = function(_, text) return decode(text) end }
			local ok, got = pcall(function()
				return new_l({ decode = false }):received("HUE_SYNCBOX_CONFIGURE", configure({ area(TV, "TV") }))
			end)
			_G.C4 = saved
			assert(ok, got)
			assert.equal(TV, got.areas[1].id)
		end)
	end)

	describe("received() AREA", function()
		it("reads the area, its status and who streams", function()
			for _, status in ipairs({ "active", "inactive" }) do
				for _, streamer in ipairs({ "this_box", "other", "none" }) do
					assert.same({ kind = "area", id = TV, status = status, streamer = streamer },
						l:received("HUE_SYNCBOX_AREA", { id = TV:upper(), status = status, streamer = streamer }))
				end
			end
		end)

		it("drops a malformed message with one debug line", function()
			local cases = {
				{ status = "active", streamer = "other" },
				{ id = "../light", status = "active", streamer = "other" },
				{ id = TV, status = "on", streamer = "other" },
				{ id = TV, streamer = "other" },
				{ id = TV, status = "active", streamer = "me" },
				{ id = TV, status = "active" },
			}
			for i, params in ipairs(cases) do
				local before = #lines
				assert.is_nil(l:received("HUE_SYNCBOX_AREA", params), tostring(i))
				assert.equal(before + 1, #lines, tostring(i))
				assert.truthy(lines[#lines]:find("HUE_SYNCBOX_AREA dropped", 1, true), lines[#lines])
			end
		end)
	end)

	describe("received() STOPPED", function()
		it("reads the answer to a stop this box asked for, once", function()
			l:stop_area(TV, BOX, BRIDGE)
			assert.same({ kind = "stopped", area_id = TV, ok = true, reason = "stopped" },
				l:received("HUE_SYNCBOX_STOPPED", { area_id = TV:upper(), ok = "true", reason = "stopped" }))
			assert.is_nil(l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "true", reason = "stopped" }),
				"a second answer for the same stop")
			assert.is_true(saw("HUE_SYNCBOX_STOPPED dropped: this box did not ask to stop that area"))
		end)

		it("reads every refusal, with another box's name and the bridge's detail", function()
			for _, reason in ipairs({ "another_box", "no_area", "not_linked", "failed", "busy" }) do
				l:stop_area(TV, BOX, BRIDGE)
				assert.same({ kind = "stopped", area_id = TV, ok = false, reason = reason },
					l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "false", reason = reason }), reason)
			end
			l:stop_area(TV, BOX, BRIDGE)
			assert.same({ kind = "stopped", area_id = TV, ok = false, reason = "another_box", by = "DenSync Box" },
				l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "false", reason = "another_box",
					by = "Den\nSync Box" }))
			l:stop_area(TV, BOX, BRIDGE)
			assert.same({ kind = "stopped", area_id = TV, ok = false, reason = "failed", detail = "HTTP 503" },
				l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "false", reason = "failed", detail = "HTTP 503",
					by = "" }))
		end)

		it("reads an unknown refusal as failed, and ok as stopped whatever its reason", function()
			l:stop_area(TV, BOX, BRIDGE)
			assert.equal("failed", l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "false", reason = "odd" }).reason)
			l:stop_area(TV, BOX, BRIDGE)
			assert.equal("failed", l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "false" }).reason)
			l:stop_area(TV, BOX, BRIDGE)
			assert.equal("failed", l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "false",
				reason = "stopped" }).reason, "a refusal is never stopped")
			l:stop_area(TV, BOX, BRIDGE)
			assert.equal("stopped", l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "true",
				reason = "no_area" }).reason)
		end)

		it("takes by and detail through peer_text, at most 120 bytes", function()
			l:stop_area(TV, BOX, BRIDGE)
			local long = ("x"):rep(300)
			local got = l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "false", reason = "failed",
				detail = long .. "\27", by = { "table" } })
			assert.equal(("x"):rep(117) .. "...", got.detail)
			assert.is_nil(got.by)
		end)

		it("drops a malformed answer with one debug line, and keeps the stop asked for", function()
			l:stop_area(TV, BOX, BRIDGE)
			local cases = {
				{ ok = "true", reason = "stopped" },
				{ area_id = "../light", ok = "true", reason = "stopped" },
				{ area_id = TV, ok = "yes", reason = "stopped" },
				{ area_id = TV, reason = "stopped" },
				{ area_id = OFFICE, ok = "true", reason = "stopped" },
			}
			for i, params in ipairs(cases) do
				local before = #lines
				assert.is_nil(l:received("HUE_SYNCBOX_STOPPED", params), tostring(i))
				assert.equal(before + 1, #lines, tostring(i))
				assert.truthy(lines[#lines]:find("HUE_SYNCBOX_STOPPED dropped", 1, true), lines[#lines])
			end
			assert.is_nil(l:received("HUE_SYNCBOX_STOPPED", nil))
			assert.is_truthy(l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "true" }), "still asked for")
		end)

		it("forgets the stops asked for at reset() and a goodbye, and keeps at most four, the newest", function()
			l:stop_area(TV, BOX, BRIDGE)
			l:reset()
			assert.is_nil(l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "true" }))
			l:stop_area(TV, BOX, BRIDGE)
			l:goodbye(BOX)
			assert.is_nil(l:received("HUE_SYNCBOX_STOPPED", { area_id = TV, ok = "true" }))
			local ids = {}
			for i = 1, link.ASKED_MAX + 1 do
				ids[i] = string.format("ea-%02d", i)
				l:stop_area(ids[i], BOX, BRIDGE)
			end
			l:stop_area(ids[2], BOX, BRIDGE)
			assert.is_nil(l:received("HUE_SYNCBOX_STOPPED", { area_id = ids[1], ok = "true" }), "the oldest went")
			for i = 2, link.ASKED_MAX + 1 do
				assert.is_truthy(l:received("HUE_SYNCBOX_STOPPED", { area_id = ids[i], ok = "true" }), ids[i])
			end
		end)
	end)

	describe("received() ASK_HELLO (#568)", function()
		it("is the bridge asking for a hello, whatever its parameters, without a log line", function()
			for _, params in ipairs({ {}, { bridge_id = "junk" }, "text" }) do
				assert.same({ kind = "ask_hello" }, l:received("HUE_SYNCBOX_ASK_HELLO", params))
			end
			assert.same({ kind = "ask_hello" }, l:received("HUE_SYNCBOX_ASK_HELLO", nil))
			assert.same({}, lines)
			assert.same({}, sent, "the driver answers, not received()")
		end)

		it("is answered with a hello whatever the last one said, the sync state included", function()
			l:update(BOX, BRIDGE, TV, true)
			assert.is_truthy(l:received("HUE_SYNCBOX_ASK_HELLO", {}))
			assert.is_true(l:hello(BOX, BRIDGE, TV, true))
			assert.same({ "HUE_SYNCBOX_HELLO", "true" }, { sent[2].command, sent[2].params.syncing })
			assert.is_false(l:update(BOX, BRIDGE, TV, true), "nothing new after it")
		end)
	end)

	describe("received() of anything else", function()
		it("is nil, without a log line", function()
			assert.is_nil(l:received("HUE_SYNCBOX_HELLO", { box_id = BOX }))
			assert.is_nil(l:received("HUE_SYNCBOX_STOP_AREA", { area_id = TV }))
			assert.is_nil(l:received("HUE_BRIDGE_LINK", { state = "online" }))
			assert.is_nil(l:received(nil, nil))
			assert.same({}, lines)
		end)
	end)

	-- The two sides together: what bridge/syncboxes.lua sends reads back whole here.
	describe("with the bridge's side", function()
		it("reads the CONFIGURE and the AREA bridge/syncboxes.lua builds", function()
			local syncboxes = require("bridge.syncboxes")
			local to_box = {}
			local s = syncboxes.new({
				send = function(_, command, params) to_box[#to_box + 1] = { command = command, params = params } end,
				bridge_id = function() return BRIDGE end,
				areas = function()
					return {
						{ id = TV, name = 'Tom\'s "Cinema" \\ Ü→', kind = "screen", status = "active",
							lamps = { "l1", "l2" } },
						{ id = OFFICE, name = "Office", kind = "music", status = "inactive", lamps = { "l3" } },
					}
				end,
				rooms_for = function(lamps) return #lamps == 2 and { "Living Room", "Den" } or {} end,
				log = log,
			})
			assert.is_true(s:binding_changed(2, "HUE_SYNCBOX", true, DEVICE))
			-- Bound with no hello yet: the bridge asks for one (#568), the box answers.
			assert.same({ kind = "ask_hello" }, l:received(to_box[1].command, to_box[1].params))
			l:hello(BOX, BRIDGE, TV)
			assert.is_true(s:hello(sent[1].params))
			assert.same({ kind = "configure", bridge_id = BRIDGE, match = true, areas = {
				{ id = TV, name = 'Tom\'s "Cinema" \\ Ü→', type = "screen", status = "active", lamps = 2,
					rooms = { "Den", "Living Room" } },
				{ id = OFFICE, name = "Office", type = "music", status = "inactive", lamps = 1, rooms = {} },
			} }, l:received(to_box[2].command, to_box[2].params))
			s:on_stream({ id = TV }, true)
			assert.same({ kind = "area", id = TV, status = "active", streamer = "this_box" },
				l:received(to_box[3].command, to_box[3].params))
			l:goodbye(BOX)
			assert.is_true(s:goodbye(sent[2].params))
			assert.equal(0, s:count())
		end)

		it("takes the sync state and a take-over to the bridge, and reads its STOPPED back (stage 4)", function()
			local syncboxes = require("bridge.syncboxes")
			local to_box, puts = {}, {}
			local s = syncboxes.new({
				send = function(_, command, params) to_box[#to_box + 1] = { command = command, params = params } end,
				bridge_id = function() return BRIDGE end,
				areas = function()
					return { { id = TV, name = "Living Room TV", kind = "screen", status = "active", lamps = {} } }
				end,
				display_name = function() return "Living Room Sync Box" end,
				http = function(req, cb)
					puts[#puts + 1] = req
					cb({ ok = true, code = 200 })
				end,
				log = log,
			})
			s:binding_changed(2, "HUE_SYNCBOX", true, DEVICE)
			l:update(BOX, BRIDGE, TV, false)
			assert.is_true(s:hello(sent[1].params))
			assert.is_false(s:boxes()[1].syncing)
			l:update(BOX, BRIDGE, TV, true)
			assert.is_true(s:state(sent[2].params))
			assert.is_true(s:boxes()[1].syncing)
			assert.equal("Living Room Sync Box", s:label_for(TV))
			l:update(BOX, BRIDGE, TV, false)
			assert.is_true(s:state(sent[3].params))
			assert.is_nil(s:label_for(TV), "a box that says it does not sync names no stream")
			assert.is_true(l:stop_area(TV, BOX, BRIDGE))
			assert.is_true(s:stop_area(sent[4].params))
			assert.same({ { method = "PUT", path = "/clip/v2/resource/entertainment_configuration/" .. TV,
				body = { action = "stop" } } }, puts)
			local reply = to_box[#to_box]
			assert.equal("HUE_SYNCBOX_STOPPED", reply.command)
			assert.same({ kind = "stopped", area_id = TV, ok = true, reason = "stopped" },
				l:received(reply.command, reply.params))
		end)

		it("takes keeping to the bridge: the label and the kept area follow the box's word (#586)", function()
			local syncboxes = require("bridge.syncboxes")
			local kept = {}
			local s = syncboxes.new({
				send = function() end,
				bridge_id = function() return BRIDGE end,
				areas = function()
					return { { id = TV, name = "Living Room TV", kind = "screen", status = "inactive", lamps = {} } }
				end,
				display_name = function() return "Living Room Sync Box" end,
				on_keeping = function(id) kept[#kept + 1] = id end,
				log = log,
			})
			s:binding_changed(2, "HUE_SYNCBOX", true, DEVICE)
			l:update(BOX, BRIDGE, TV, true, false)
			assert.is_true(s:hello(sent[1].params))
			assert.is_false(s:keeping(TV))
			-- Armed at the landing read: keeping goes first, in a STATE of its own.
			l:update(BOX, BRIDGE, TV, true, true)
			assert.is_true(s:state(sent[2].params))
			assert.is_true(s:keeping(TV))
			assert.same({ TV }, kept)
			-- The box leaves sync for a resync: the raw state says no, keeping holds the label.
			l:update(BOX, BRIDGE, TV, false, true)
			assert.is_true(s:state(sent[3].params))
			assert.is_false(s:boxes()[1].syncing)
			assert.is_true(s:keeping(TV))
			assert.equal("Living Room Sync Box", s:label_for(TV), "a keeping box labels its area")
			assert.same({ TV }, kept, "no change of keeping, no word")
			-- A deliberate stop: keeping false first, then the box stops.
			l:update(BOX, BRIDGE, TV, true, false)
			assert.is_true(s:state(sent[4].params))
			assert.is_false(s:keeping(TV))
			assert.same({ TV, TV }, kept)
			l:update(BOX, BRIDGE, TV, false, false)
			assert.is_true(s:state(sent[5].params))
			assert.is_nil(s:label_for(TV))
		end)

		it("a bridge restarted alone asks at its first resync, and then knows the box syncs (W10, #568)", function()
			local syncboxes = require("bridge.syncboxes")
			local to_box, puts = {}, {}
			-- The bridge's memory is empty; Director still shows the box bound.
			local s = syncboxes.new({
				send = function(id, command, params)
					to_box[#to_box + 1] = { id = id, command = command, params = params }
				end,
				bridge_id = function() return BRIDGE end,
				areas = function()
					return { { id = TV, name = "Living Room TV", kind = "screen", status = "active", lamps = {} } }
				end,
				bound = function() return { [DEVICE] = "Hue Sync Box", [2003] = "Hue Sync Box" } end,
				display_name = function(id) return id == DEVICE and "Living Room Sync Box" or "Den Sync Box" end,
				http = function(req, cb)
					puts[#puts + 1] = req
					cb({ ok = true })
				end,
				log = log,
			})
			assert.equal(0, s:configure_all())
			assert.same({ { id = DEVICE, command = "HUE_SYNCBOX_ASK_HELLO", params = {} },
				{ id = 2003, command = "HUE_SYNCBOX_ASK_HELLO", params = {} } }, to_box)
			assert.same({ kind = "ask_hello" }, l:received(to_box[1].command, to_box[1].params))
			assert.is_true(l:hello(BOX, BRIDGE, TV, true))
			assert.is_true(s:hello(sent[1].params))
			assert.equal("HUE_SYNCBOX_CONFIGURE", to_box[3].command)
			assert.equal("Living Room Sync Box", s:label_for(TV))
			-- The other box asks to take the stream over: refused, the stream is this box's.
			assert.is_false(s:stop_area({ device_id = "2003", box_id = "0A1B2C3D4E60", bridge_id = BRIDGE, area_id = TV }))
			assert.same({ area_id = TV, ok = "false", reason = "another_box", by = "Living Room Sync Box" },
				to_box[#to_box].params)
			assert.same({}, puts)
		end)

		-- #613 (5.7): the room session across the two sides, with a stand-in for
		-- session.accept (writer L's bridge/session.lua) that takes every message.
		local function session_bridge(extra)
			local syncboxes = require("bridge.syncboxes")
			local heard = { rooms = {}, hellos = {}, keeping = {} }
			local deps = {
				send = function() end,
				bridge_id = function() return BRIDGE end,
				areas = function()
					return { { id = TV, name = "Living Room TV", kind = "screen", status = "inactive", lamps = {} } }
				end,
				display_name = function() return "Living Room Sync Box" end,
				now_ms = function() return 1764950401000 end,
				session = { accept = function() return true end },
				on_room = function(area_id, event, info)
					heard.rooms[#heard.rooms + 1] = { area_id = area_id, event = event, info = info }
				end,
				on_session_hello = function(area_id, room) heard.hellos[#heard.hellos + 1] = { area_id, room } end,
				on_keeping = function(id) heard.keeping[#heard.keeping + 1] = id end,
				log = log,
			}
			for k, v in pairs(extra or {}) do deps[k] = v end
			local s = syncboxes.new(deps)
			s:binding_changed(2, "HUE_SYNCBOX", true, DEVICE)
			return s, heard
		end

		it("takes the ROOM the box builds whole to the bridge (#613)", function()
			local s, heard = session_bridge()
			l:hello(BOX, BRIDGE, TV, false, false, "off", true)
			assert.is_true(s:hello(sent[1].params))
			assert.same({ { TV, "off" } }, heard.hellos, "a HELLO is reconciled")
			assert.same({ managed = true, room = "off" }, s:session_of(TV))
			assert.is_true(l:room("room_on", { at = 1764950400000, via = "director", ambient = "bright" }, BOX, BRIDGE,
				TV))
			local ev = s:room_event(sent[2].params)
			assert.same({ device_id = DEVICE, area_id = TV, event = "room_on",
				info = { at = 1764950400000, via = "director", seq = 1, ambient = "bright" } }, ev)
			assert.same({ { area_id = TV, event = "room_on", info = ev.info } }, heard.rooms)
			assert.is_true(l:room("user_disable", { at = 1764950400900, via = "navigator" }, BOX, BRIDGE, TV))
			assert.truthy(s:room_event(sent[3].params))
			assert.same({ "room_on", "user_disable" }, { heard.rooms[1].event, heard.rooms[2].event })
			assert.equal(2, heard.rooms[2].info.seq)
		end)

		it("RC132: a STATE that only changes the room is read for the view and reaches nothing else (#613)", function()
			local s, heard = session_bridge()
			l:update(BOX, BRIDGE, TV, false, false, "on", true)
			s:hello(sent[1].params)
			heard.hellos, heard.keeping = {}, {}
			assert.is_true(l:update(BOX, BRIDGE, TV, false, false, "off", true))
			assert.equal("HUE_SYNCBOX_STATE", sent[2].command)
			assert.is_true(s:state(sent[2].params))
			assert.same({ managed = true, room = "off" }, s:session_of(TV))
			assert.same({}, heard.hellos, "no reconcile")
			assert.same({}, heard.rooms, "no event")
			assert.same({}, heard.keeping, "no keeping word")
		end)

		it("RC108: an older bridge ignores the new message (one debug line) and the new fields (#613)", function()
			local dispatch = require("common.dispatch")
			local saved = dispatch.commands["HUE_SYNCBOX_ROOM"]
			dispatch.commands["HUE_SYNCBOX_ROOM"] = nil -- a dispatcher that knows only the older messages
			l:room("room_off", { at = 1764950400000, via = "director" }, BOX, BRIDGE, TV)
			local before = #lines
			local ok, err = pcall(dispatch.execute_command, sent[1].command, sent[1].params)
			dispatch.commands["HUE_SYNCBOX_ROOM"] = saved
			assert(ok, err)
			assert.is_true(saw("no command handler for HUE_SYNCBOX_ROOM"))
			assert.equal(before + 2, #lines, "the ExecuteCommand line and the one debug line")
			-- The new fields: a bridge that reads only named fields takes the hello as before.
			local s = session_bridge({ on_session_hello = false })
			l:hello(BOX, BRIDGE, TV, true, false, "on", true)
			local params = sent[2].params
			local older = {}
			for k, v in pairs(params) do older[k] = v end
			older.sessions, older.room = nil, nil
			assert.is_true(s:hello(params))
			local with_fields = s:boxes()[1]
			assert.is_true(s:hello(older))
			local without = s:boxes()[1]
			assert.same({ with_fields.box_id, with_fields.area_id, with_fields.syncing },
				{ without.box_id, without.area_id, without.syncing })
		end)

		it("RC108: an older box (no sessions) gets no managed area, and its STATE stays as before (#613)", function()
			local s, heard = session_bridge()
			l:update(BOX, BRIDGE, TV, false)
			assert.is_true(s:hello(sent[1].params))
			assert.same({ managed = false }, s:session_of(TV))
			assert.same({}, heard.hellos)
			l:update(BOX, BRIDGE, TV, true)
			assert.is_true(s:state(sent[2].params))
			assert.same({ managed = false }, s:session_of(TV))
		end)
	end)
end)
