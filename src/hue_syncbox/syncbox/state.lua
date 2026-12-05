-- The Hue Play HDMI Sync Box's state as the driver keeps it (#534,
-- docs/hdmi-sync-stage2-design.md §3.5, contracts C2 in
-- docs/hdmi-sync-contracts.md): the model built from one GET /api/v1, the
-- list of what changed since the last one, and the texts of the Composer
-- rows. Pure Lua, no C4 call, no module state.
--
--   state.from_api(raw, prev)  -> model, changes  |  nil, reason
--   state.describe(model[, opts]) -> { sync, inputs, model, firmware,
--                                   bridge_link, input_switching, wiring,
--                                   refusal }   (opts.utc_offset_s: the
--                                   controller's offset from UTC in seconds,
--                                   for the Firmware row's update hour;
--                                   default the controller's own clock)
--   state.awake_of(model)      -> true | false | nil   (model.awake, #602 4.1)
--   state.picture_of(model)    -> true | false | nil   (model.picture, #602 16.2)
--
-- What the box sends, from docs/syncbox-api-research.md (R1) §2: one GET
-- of /api/v1 returns every resource (device, execution, hdmi, behavior,
-- hue, ir, registrations, presets) in one answer (R1 §2.4, §2.12). The
-- field names below are R1's:
--   device     name, deviceType (HSB1, HSB2, HSB3, HSC001; aiohuesyncbox
--              writes the camera HSC1, so anything starting HSC is the
--              camera, R1 §1.2), uniqueId (12 hex digits), apiLevel,
--              firmwareVersion, buildNumber, overheating (API level 10),
--              undervolt (8K, level 14) (R1 §2.5); action (the firmware
--              actions doSoftwareRestart, doFirmwareUpdate,
--              checkForFirmwareUpdates, "none" at rest: R1 §2.5, the house
--              box's "none" [verified: #602 AM1, AF15]); update
--              { autoUpdateEnabled, autoUpdateTime } (auto-update on or off and
--              its UTC hour, R1 §2.5: the shape of tests/fixtures/
--              hue_syncbox.lua); updatableFirmwareVersion (the version
--              waiting to install, empty when current: R1 §2.5 names "the
--              version and build available to install"; the key itself is
--              [assumed: S1 models/device.py, as docs/edge-cases-syncbox.md F2
--              names updatableBuildNumber], so a box that spells it otherwise
--              shows no waiting update and nothing else changes)
--   execution  mode (powersave, passthrough, video, game, music),
--              syncActive, hdmiActive (false only in power save),
--              hdmiSource (input1 to input4), hueTarget (the area),
--              brightness (0 to 200), lastSyncMode, and per sync mode an
--              object with its intensity (subtle, moderate, high,
--              intense) (R1 §2.6)
--   hdmi       input1 (input2 to input4 on four-input boxes) and output,
--              each with name, type (26 values) and status (unplugged,
--              plugged, linked, unknown) (R1 §2.7); contentSpecs (text such
--              as "3840 x 2160 @ 60000 - SDR": size, frame rate in mHz,
--              range), videoSyncSupported and audioSyncSupported (R1 §2.7)
--   behavior   flags as 0 or 1, never true or false (R1 §2.8):
--              inactivePowersave (minutes), cecPowersave, usbPowersave,
--              hpdInputSwitch, arcBypassMode, soloMode (level 14), and per
--              input cecInputSwitch, linkAutoSync, hpdInputPortSwitch
--   hue        bridgeUniqueId, connectionState (uninitialized,
--              disconnected, connecting, unauthorized, connected,
--              invalidgroup, streaming, busy), groups (the areas by id,
--              each with name, numLights, active), groupId (level 10),
--              operatingMode (bridge, standalone, uninitialized; level 14)
--              (R1 §2.9)
-- Fields a model lacks are absent from its answer (R1 §1.4, §1.5: HSB3
-- has input1 only, the camera no hdmi at all), and later firmware adds
-- values no library knows (R1 §2.6: aiohuesyncbox maps them to unknown).
-- So nothing here is required but the device and execution objects: a
-- field missing from the answer is missing from the model, never an error,
-- and an unknown value reads "unknown" (kept as text beside it for the rows,
-- docs/edge-cases-syncbox.md B15), never sent back.
--
-- Only the fields named here are read, each by its own name: nothing of
-- the answer is copied whole. The answer also carries what must never reach
-- a row, a log line or the model: the Bluetooth light fields of hue hold a
-- key Home Assistant hides from its diagnostics as a secret (R1 §2.9), and
-- registrations lists every app's registration. None of them is read.
--
-- Every number goes through common/num.lua and every text the box sends
-- through https.peer_text, capped (docs/syncbox-architecture-research.md
-- §3.2; security review 2026-11-13, #486, #487, #489). Ids follow fixed
-- rules: the box id 12 hex digits, upper case (R1 §1.2; the identity module
-- compares it so); the bridge id 16 hex digits, lower case, as the bridge
-- driver compares it (R1 §3); area ids letters, digits and "-" (a CLIP v2
-- entertainment_configuration id), or "groups/<n>" from an older bridge
-- (R1 §2.6), at most 64 characters and at most 64 areas kept (R5 §3.2).
--
-- The model (absent when the answer lacks it):
--   id, name, model ("HSB1" | "HSB2" | "HSB3" | "HSC001" | "unknown"),
--   device_type (the box's own deviceType text), firmware, api_level,
--   build, overheating, undervolt
--   action       device.action as the box writes it, capped ("none" at rest;
--                a firmware action's name while one runs); "unknown" for a
--                value that is not text; absent when the box sends none or ""
--                (gate 5 of docs/syncbox-awake-design.md 4.5 reads it through
--                state.action_kind and state.action_gate, below)
--   update       { auto = true | false | nil, hour = 0..23 | nil } from
--                device.update (the hour is UTC); absent with no update object
--   update_available  the version waiting to install (text), else absent
--                (empty, the version running, or not sent)
--   inputs       { { n, name, type, status } }, as many as the box has
--   output       { status } (hdmi.output.status, the same four words); absent
--                with no hdmi.output; status absent when the output reports none
--   specs        { text, w, h, hz, range, none } (hdmi.contentSpecs, the signal
--                of the selected input, #586, docs/syncbox-resync-design.md
--                3.5, 6.1): text is the box's text, capped; w and h the size;
--                hz the frame rate in whole hertz (the box sends mHz, 60000 is
--                60; a rate under 1000 is taken as hertz); range "sdr" |
--                "hdr" (HDR10, HDR10+, HLG) | "dolby_vision", else nil; none
--                true for "no signal": empty text, or a size of 0 x 0. Absent
--                when the box (an older level) sends no contentSpecs, or sends
--                something that is not text; text only (w, h, hz and range
--                nil, none false) for text this parser does not know
--   video_supported, audio_supported  true | false | nil (hdmi.videoSyncSupported
--                and hdmi.audioSyncSupported: the signal can be synced as
--                video or game, as music; nil where the box does not say)
--   picture      true: specs that are not "no signal" and videoSyncSupported
--                true; false: specs "no signal" and the flag not true (AF4:
--                `0 x 0 @ 0 - SDR` and false, #602 SB130); absent with no specs,
--                and for the two mixed readings (a signal the box does not say
--                it can sync, or "no signal" said syncable), which the seat
--                module's own clauses judge (#602 6.1)
--   power        "on" | "powersave" (execution.hdmiActive)
--   mode         "video" | "music" | "game" | "passthrough" |
--                "powersave" | "unknown" (mode_raw: the box's text)
--   syncing      true | false
--   awake        true: hdmiActive true and the mode passthrough, video, game
--                or music; false: the mode powersave and hdmiActive false or
--                absent; absent (unknown) for anything else: the two disagree,
--                a mode text this file does not know, both absent (#602 4.1;
--                SB4 holds on hardware, AF1, so a disagreement is a box or a
--                firmware the driver does not know, and nothing is written)
--   input        1 to 4 (execution.hdmiSource)
--   last_sync_mode  "video" | "music" | "game"
--   intensity    "subtle" | "moderate" | "high" | "intense" | "unknown":
--                the current sync mode's, else the last sync mode's
--   intensities  { video, game, music } (#603, docs/syncbox-levels-design.md
--                3.3, 9.2): each sync mode's own intensity, whatever the
--                current mode (the box keeps one per mode, SB47), as
--                model.intensity reads it ("unknown" for a level it does not
--                know); a mode is nil when the read lacks its object or the
--                object's intensity, and the table is absent when all three
--                are. Only the intensity of the three objects is read
--   brightness   0 to 200 (100 leaves the picture as it is)
--   area, area_name  execution.hueTarget (else hue.groupId) and its name
--                in hue.groups
--   areas        { { id, name, lights, active } }, sorted by name, at most 64
--   bridge       { id, state, state_raw }
--   standalone   true | false (hue.operatingMode, API level 14)
--   behavior     { inactive_powersave, cec_powersave, usb_powersave,
--                hpd_input_switch, arc_bypass, solo, inputs = { { n,
--                cec_input_switch, link_auto_sync, hpd_input_port_switch } } }
--   wiring       "second_output" (behavior.soloMode) | "behind_receiver"
--                (behavior.arcBypassMode) | "in_line" (neither, or no
--                behavior), in that order (design 5.8, O17)
-- `changes` lists the top-level names whose value differs from `prev`
-- (tables compared by content), in the order above; with no `prev`, every
-- field the model has.

local num = require("common.num")
local https = require("common.https")

local state = {}

state.NAME_MAX = 64      -- bytes of a name kept (box, input, area)
state.SHORT_MAX = 32     -- bytes of a short text kept (firmware, a raw value)
state.ID_MAX = 64        -- characters of an area id
state.AREAS_MAX = 64     -- areas kept (R5 §3.2)
state.AREAS_READ = 256   -- entries of hue.groups looked at, at most
state.INPUTS = 4         -- hdmi.input1 to input4 (R1 §2.7)
state.SPECS_MAX = 64     -- bytes of hdmi.contentSpecs kept (a real one is about 30)
state.ROW_MAX = https.TEXT_ROW
state.UNKNOWN = "\226\128\148" -- an em dash: nothing known

-- The order of `changes`, and of the model's fields in the header.
state.FIELDS = {
	"id", "name", "model", "device_type", "firmware", "api_level", "build", "overheating", "undervolt",
	"action", "update", "update_available",
	"inputs", "output", "specs", "video_supported", "audio_supported", "picture",
	"power", "mode", "mode_raw", "syncing", "awake", "input", "last_sync_mode", "intensity", "intensities",
	"brightness", "area", "area_name", "areas", "bridge", "standalone", "behavior", "wiring",
}

-- The modes in which a box with hdmiActive true is awake (#602 4.1).
local AWAKE_MODES = { passthrough = true, video = true, game = true, music = true }

local function set(list)
	local out = {}
	for _, v in ipairs(list) do
		out[v] = true
	end
	return out
end

local MODELS = set({ "HSB1", "HSB2", "HSB3", "HSC001" })
local MODES = set({ "video", "music", "game", "passthrough", "powersave" })
local SYNC_MODES = { video = "Video", music = "Music", game = "Game" }
local SYNC_ORDER = { "video", "game", "music" } -- model.intensities' modes (#603)
local INTENSITIES = set({ "subtle", "moderate", "high", "intense" })
local INPUT_STATUSES = set({ "unplugged", "plugged", "linked", "unknown" })
-- R1 §2.7, the 26 input types.
local INPUT_TYPES = set({ "generic", "video", "game", "music", "xbox", "playstation", "nintendoswitch", "phone",
	"desktop", "laptop", "appletv", "roku", "shield", "chromecast", "firetv", "diskplayer", "settopbox",
	"satellite", "avreceiver", "soundbar", "hdmiswitch", "tv", "monitor", "beamer", "speaker", "hdmisplitter" })
local CONNECTION = set({ "uninitialized", "disconnected", "connecting", "unauthorized", "connected",
	"invalidgroup", "streaming", "busy" })
local SOURCES = { input1 = 1, input2 = 2, input3 = 3, input4 = 4 }

-- Texts ------------------------------------------------------------------------

-- A text the box sent, capped and without control characters, or nil when
-- it is not a non-empty string.
local function text(v, max)
	if type(v) ~= "string" or v == "" then
		return nil
	end
	local out = https.peer_text(v, max or state.NAME_MAX)
	return out ~= "" and out or nil
end

-- A flag: R1 §2.8 sends 0 or 1, execution sends true or false; anything
-- else is unknown (nil).
local function flag(v)
	if type(v) == "boolean" then
		return v
	end
	local n = num.int(v, 0, 1)
	if n == nil or num.finite(v) ~= n then
		return nil
	end
	return n == 1
end

-- A member of `known`, "unknown" (and the raw text) for another string,
-- nil when absent.
local function enum(v, known)
	if v == nil then
		return nil
	end
	if type(v) == "string" and known[v] then
		return v
	end
	return "unknown", text(type(v) == "string" and v or tostring(v), state.SHORT_MAX)
end

local function box_id(v)
	if type(v) ~= "string" or #v ~= 12 or not v:match("^%x+$") then
		return nil
	end
	return v:upper()
end

local function bridge_id(v)
	if type(v) ~= "string" or #v ~= 16 or not v:match("^%x+$") then
		return nil
	end
	return v:lower()
end

local function area_id(v)
	if type(v) ~= "string" or v == "" or #v > state.ID_MAX then
		return nil
	end
	if v:match("^[%w%-]+$") or v:match("^groups/%d+$") then
		return v
	end
	return nil
end

local function obj(v)
	return type(v) == "table" and v or nil
end

-- The model ------------------------------------------------------------------------

local function read_device(m, d)
	m.id = box_id(d.uniqueId)
	m.name = text(d.name)
	local raw = text(d.deviceType, state.SHORT_MAX)
	m.device_type = raw
	if raw then
		local up = raw:upper()
		if MODELS[up] then
			m.model = up
		elseif up:sub(1, 3) == "HSC" then
			m.model = "HSC001" -- the camera (R1 §1.2: HSC001, or HSC1 in aiohuesyncbox)
		else
			m.model = "unknown"
		end
	else
		m.model = "unknown"
	end
	m.firmware = text(d.firmwareVersion, state.SHORT_MAX)
	m.api_level = num.int(d.apiLevel, 0, 1000)
	m.build = num.int(d.buildNumber, 0, 4294967295)
	m.overheating = flag(d.overheating)
	m.undervolt = flag(d.undervolt)
	-- #602 4.5 gate 5 and 4.9: the firmware action, the auto-update and what
	-- waits to install. Read only: the driver never writes action or update
	-- (SB111).
	if type(d.action) == "string" then
		m.action = text(d.action, state.SHORT_MAX)
	elseif d.action ~= nil then
		m.action = "unknown"
	end
	local u = obj(d.update)
	if u then
		m.update = { auto = flag(u.autoUpdateEnabled), hour = num.int(u.autoUpdateTime, 0, 23) }
		if num.finite(u.autoUpdateTime) ~= m.update.hour then
			m.update.hour = nil -- 3.5 is not an hour, and neither is 24
		end
	end
	local waiting = text(d.updatableFirmwareVersion, state.SHORT_MAX)
	if waiting and waiting ~= m.firmware then
		m.update_available = waiting
	end
end

-- model.picture (see the header): nil with no specs.
function state.picture_of(m)
	local specs = type(m) == "table" and m.specs or nil
	if type(specs) ~= "table" then
		return nil
	end
	if specs.none then
		if m.video_supported ~= true then
			return false
		end
		return nil
	end
	if m.video_supported == true then
		return true
	end
	return nil
end

-- Gate 5 of docs/syncbox-awake-design.md 4.5 (amended 2026-12-04): what
-- model.action means to the driver's own writes (keep-awake, the box's own
-- settings, the cure, Ready). The firmware actions the box is known to write
-- (R1 §2.5; docs/syncbox-behaviour.md I184 and SB111: a restart, a firmware
-- update, a check for one) hold those writes for as long as one reads, as
-- before. "none", "" and no action are idle. Any other value, "unknown" for
-- one that is not text included, holds them for a settle from the first read
-- that showed it and is idle after that for as long as the same value reads:
-- a value no document names is no update the driver knows to wait for, and a
-- gate with no end would hold them for good (AR8).
state.FIRMWARE_ACTIONS = set({ "doSoftwareRestart", "doFirmwareUpdate", "checkForFirmwareUpdates" })

-- A value that is not text reads as from_api writes it: "unknown".
local function action_value(a)
	if a ~= nil and type(a) ~= "string" then
		return "unknown"
	end
	return a
end

-- "idle" | "firmware" | "other" (see above).
function state.action_kind(action)
	action = action_value(action)
	if action == nil or action == "" or action == "none" then
		return "idle"
	end
	if state.FIRMWARE_ACTIONS[action] then
		return "firmware"
	end
	return "other"
end

-- Gate 5's clock, one per owner of the gate, fed at every good read:
--   local g = state.action_gate(settle_ms)
--   g:see(action, now) -> lapsed   true at the one read where a value of kind
--                      "other" has read the same for settle_ms
--   g:busy(action, now) -> busy, left   busy while gate 5 holds for
--                      `action`: a firmware action (left nil), or a value of
--                      kind "other" not yet read the same for settle_ms (left
--                      the time to go; one this clock has not seen is busy)
--   g:value() -> the value of kind "other" whose clock runs, or nil
local ActionGate = {}
ActionGate.__index = ActionGate

function state.action_gate(settle_ms)
	return setmetatable({ settle = tonumber(settle_ms) or 0, current = nil, since = nil, lapsed = false }, ActionGate)
end

function ActionGate:see(action, now)
	action, now = action_value(action), tonumber(now) or 0
	if state.action_kind(action) ~= "other" then
		self.current, self.since, self.lapsed = nil, nil, false
		return false
	end
	if self.current ~= action then
		self.current, self.since, self.lapsed = action, now, false
	end
	if not self.lapsed and now - self.since >= self.settle then
		self.lapsed = true
		return true
	end
	return false
end

function ActionGate:busy(action, now)
	action, now = action_value(action), tonumber(now) or 0
	local kind = state.action_kind(action)
	if kind ~= "other" then
		return kind == "firmware", nil
	end
	if self.current ~= action or self.since == nil then
		return true, self.settle
	end
	local left = self.since + self.settle - now
	if left > 0 then
		return true, left
	end
	return false, nil
end

function ActionGate:value()
	return self.current
end

-- model.awake (see the header): nil for anything that is not plainly one or
-- the other.
function state.awake_of(m)
	if type(m) ~= "table" then
		return nil
	end
	if m.mode == "powersave" then
		if m.power == "powersave" or m.power == nil then
			return false
		end
		return nil -- hdmiActive true in power save: the two disagree
	end
	if m.power == "on" and AWAKE_MODES[m.mode] then
		return true
	end
	return nil
end

local function read_inputs(hdmi)
	if not hdmi then
		return nil
	end
	local list = {}
	for n = 1, state.INPUTS do
		local i = obj(hdmi["input" .. n])
		if i then
			list[#list + 1] = {
				n = n,
				name = text(i.name),
				type = (enum(i.type, INPUT_TYPES)),
				status = (enum(i.status, INPUT_STATUSES)),
			}
		end
	end
	return #list > 0 and list or nil
end

-- hdmi.output: its status, the same four words as an input's. nil without
-- an output object (the camera, a box that does not report one); the table
-- is there with no status when the object has none.
local function read_output(hdmi)
	local o = hdmi and obj(hdmi.output)
	if not o then
		return nil
	end
	return { status = (enum(o.status, INPUT_STATUSES)) }
end

-- The pieces of the box's own spelling of a signal, "3840 x 2160 @ 60000 -
-- SDR" (R1 §2.7: size, frame rate in mHz, range). The kind of range is the
-- family, not the label: the label's own words ("HDR10", "HDR10+", "HLG",
-- "Dolby Vision") are text the box may change.
local function range_of(low)
	if low:find("dolby", 1, true) or low:find("dovi", 1, true) or (" " .. low .. " "):find("[^%a]dv[^%a]") then
		return "dolby_vision"
	end
	if low:find("hdr", 1, true) or low:find("hlg", 1, true) then
		return "hdr"
	end
	if low:find("sdr", 1, true) then
		return "sdr"
	end
	return nil
end

-- hdmi.contentSpecs as model.specs (see the header). A frame rate of 1000 or
-- more is mHz and is rounded to whole hertz (59940 and 60000 are both 60, 23976
-- and 24000 both 24); a smaller one is taken as hertz, so a box that sends
-- "@ 60" reads the same. Nothing here raises on what the box sends.
local function read_specs(v)
	if type(v) ~= "string" then
		return nil
	end
	local raw = https.peer_text(v, state.SPECS_MAX):match("^%s*(.-)%s*$")
	local out = { text = raw, none = raw == "" }
	if out.none then
		return out
	end
	local w, h = raw:match("^(%d+)%s*[xX]%s*(%d+)")
	out.w, out.h = num.int(w, 0, 65535), num.int(h, 0, 65535)
	local rate = num.finite(raw:match("@%s*(%d+%.?%d*)"))
	if rate then
		out.hz = num.int(rate >= 1000 and rate / 1000 or rate, 0, 1000)
	end
	out.range = range_of(raw:lower())
	out.none = out.w == 0 and out.h == 0
	return out
end

-- The signal of the selected input (#586): the output's status, the specs
-- and whether it can be synced. Each is absent from the model when the box's
-- level does not send it.
local function read_signal(m, hdmi)
	if not hdmi then
		return
	end
	m.output = read_output(hdmi)
	m.specs = read_specs(hdmi.contentSpecs)
	m.video_supported = flag(hdmi.videoSyncSupported)
	m.audio_supported = flag(hdmi.audioSyncSupported)
end

local function read_execution(m, e)
	local active = flag(e.hdmiActive)
	if active ~= nil then
		m.power = active and "on" or "powersave"
	end
	m.mode, m.mode_raw = enum(e.mode, MODES)
	m.syncing = flag(e.syncActive)
	m.input = type(e.hdmiSource) == "string" and SOURCES[e.hdmiSource] or nil
	m.last_sync_mode = type(e.lastSyncMode) == "string" and SYNC_MODES[e.lastSyncMode] and e.lastSyncMode or nil
	local which = SYNC_MODES[m.mode] and m.mode or m.last_sync_mode
	local per_mode = which and obj(e[which])
	if per_mode then
		m.intensity = (enum(per_mode.intensity, INTENSITIES))
	end
	-- #603: every sync mode's own intensity, current or not (SB47).
	local levels, any = {}, false
	for _, mode in ipairs(SYNC_ORDER) do
		local o = obj(e[mode])
		if o and o.intensity ~= nil then
			levels[mode], any = (enum(o.intensity, INTENSITIES)), true
		end
	end
	m.intensities = any and levels or nil
	m.brightness = num.int(e.brightness, 0, 200)
	m.area = area_id(e.hueTarget)
end

-- hue.groups: an object keyed by area id (R1 §2.9). At most AREAS_READ
-- entries are looked at, the valid ones sorted, AREAS_MAX kept.
local function read_areas(groups)
	if not groups then
		return nil
	end
	local list, seen = {}, 0
	for key, g in pairs(groups) do
		seen = seen + 1
		if seen > state.AREAS_READ then
			break
		end
		local id = area_id(key)
		if id and type(g) == "table" then
			list[#list + 1] = { id = id, name = text(g.name), lights = num.int(g.numLights, 0, 1000),
				active = flag(g.active) }
		end
	end
	table.sort(list, function(a, b)
		local an, bn = (a.name or ""):lower(), (b.name or ""):lower()
		if an ~= bn then
			return an < bn
		end
		return a.id < b.id
	end)
	while #list > state.AREAS_MAX do
		table.remove(list)
	end
	return list
end

local function read_hue(m, h)
	m.area = m.area or area_id(h.groupId)
	local groups = obj(h.groups)
	m.areas = read_areas(groups)
	if m.area and groups then
		local g = obj(groups[m.area])
		m.area_name = g and text(g.name) or nil
	end
	local st, raw = enum(h.connectionState, CONNECTION)
	m.bridge = { id = bridge_id(h.bridgeUniqueId), state = st, state_raw = raw }
	if h.operatingMode == "standalone" then
		m.standalone = true
	elseif h.operatingMode == "bridge" or h.operatingMode == "uninitialized" then
		m.standalone = false
	end
end

local function read_behavior(b)
	if not b then
		return nil
	end
	local out = {
		inactive_powersave = num.int(b.inactivePowersave, 0, 10000),
		cec_powersave = flag(b.cecPowersave),
		usb_powersave = flag(b.usbPowersave),
		hpd_input_switch = flag(b.hpdInputSwitch),
		arc_bypass = flag(b.arcBypassMode),
		solo = flag(b.soloMode),
	}
	local inputs = {}
	for n = 1, state.INPUTS do
		local i = obj(b["input" .. n])
		if i then
			inputs[#inputs + 1] = { n = n, cec_input_switch = flag(i.cecInputSwitch),
				link_auto_sync = flag(i.linkAutoSync), hpd_input_port_switch = flag(i.hpdInputPortSwitch) }
		end
	end
	out.inputs = #inputs > 0 and inputs or nil
	return out
end

-- Two values the same, tables by content (a few levels deep: the model's
-- tables hold lists of small tables).
local function same(a, b, depth)
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" or depth > 4 then
		return false
	end
	for k, v in pairs(a) do
		if not same(v, b[k], depth + 1) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local ORDER = {}
for i, name in ipairs(state.FIELDS) do
	ORDER[name] = i
end

local function changes_of(m, prev)
	local out, names = {}, {}
	for k in pairs(m) do
		names[k] = true
	end
	for k in pairs(prev or {}) do
		names[k] = true
	end
	for k in pairs(names) do
		if prev == nil or not same(m[k], prev[k], 1) then
			out[#out + 1] = k
		end
	end
	table.sort(out, function(a, b)
		local ia, ib = ORDER[a] or #state.FIELDS + 1, ORDER[b] or #state.FIELDS + 1
		if ia ~= ib then
			return ia < ib
		end
		return tostring(a) < tostring(b)
	end)
	return out
end

-- The model of one GET /api/v1 answer, and what changed since `prev` (the
-- model of the last good read, or nil). nil and a reason for an answer
-- that is not the box's state. Never raises on what the box sends.
function state.from_api(raw, prev)
	if type(raw) ~= "table" then
		return nil, "not the box's state: the answer is not a JSON object"
	end
	local device, execution = obj(raw.device), obj(raw.execution)
	if not device or not execution then
		return nil, "not the box's state: no device and execution objects"
	end
	local m = {}
	read_device(m, device)
	local hdmi = obj(raw.hdmi)
	m.inputs = read_inputs(hdmi)
	read_signal(m, hdmi)
	read_execution(m, execution)
	m.picture = state.picture_of(m)
	m.awake = state.awake_of(m)
	local hue = obj(raw.hue)
	if hue then
		read_hue(m, hue)
	end
	m.behavior = read_behavior(obj(raw.behavior))
	local b = m.behavior
	if b and b.solo then
		m.wiring = "second_output"
	elseif b and b.arc_bypass then
		m.wiring = "behind_receiver"
	else
		m.wiring = "in_line"
	end
	return m, changes_of(m, type(prev) == "table" and prev or nil)
end

-- The rows ------------------------------------------------------------------------

state.MODEL_NAMES = {
	HSB1 = "Hue Play HDMI Sync Box (HSB1)",
	HSB2 = "Hue Play HDMI Sync Box 8K (HSB2)",
	HSB3 = "Hue Play HDMI Sync Box 4K (HSB3)",
}

state.WIRING_TEXTS = {
	in_line = "In line (sources \226\134\146 box \226\134\146 TV or receiver)",
	behind_receiver = "Behind a receiver (ARC bypass on)",
	second_output = "From a receiver's second output (solo mode)",
}

-- connectionState in the Bridge Link row (R1 §2.9).
state.LINK_WORDS = {
	connected = "connected",
	streaming = "streaming",
	busy = "busy",
	invalidgroup = "invalid area",
	connecting = "connecting",
	disconnected = "disconnected",
	unauthorized = "not authorized",
	uninitialized = "not linked",
}

state.REFUSAL_STANDALONE = "Not supported: this box runs without a Hue Bridge (standalone mode)"
state.REFUSAL_CAMERA = "Not supported: the Hue Play Screen Sync camera has no HDMI"

local function in_power_save(m)
	return m.power == "powersave" or m.mode == "powersave"
end

local function sync_text(m)
	if in_power_save(m) then
		return "Power save"
	end
	if m.mode == "passthrough" then
		return "Off (passthrough)"
	end
	local parts = {}
	if SYNC_MODES[m.mode] then
		parts[1] = SYNC_MODES[m.mode]
	elseif m.mode == "unknown" then
		parts[1] = "Unknown mode" .. (m.mode_raw and (" (" .. m.mode_raw .. ")") or "")
	else
		return state.UNKNOWN
	end
	-- An unknown mode's intensity is not known: model.intensity is then the
	-- last sync mode's.
	if SYNC_MODES[m.mode] and m.intensity and m.intensity ~= "unknown" then
		parts[#parts + 1] = m.intensity
	end
	if m.brightness then
		parts[#parts + 1] = "brightness " .. m.brightness .. " %"
	end
	local out = table.concat(parts, ", ")
	if m.area_name then
		out = out .. " on " .. m.area_name
	end
	return out
end

local function inputs_text(m)
	if type(m.inputs) ~= "table" or #m.inputs == 0 then
		return state.UNKNOWN
	end
	local parts = {}
	for _, i in ipairs(m.inputs) do
		local s = i.n .. " " .. (i.name or state.UNKNOWN)
		if i.n == m.input and not in_power_save(m) then
			s = s .. " (on)"
		end
		parts[#parts + 1] = s
	end
	return table.concat(parts, ", ")
end

-- The controller's offset from UTC in seconds, now, from its own clock
-- (os.date and os.time, Lua 5.1's; the table os.date("!*t") gives is read
-- by os.time as local time, so it takes the local daylight-saving flag).
-- 0 when the clock cannot say.
local function utc_offset_s()
	local ok, v = pcall(function()
		local now = os.time()
		local utc = os.date("!*t", now)
		utc.isdst = os.date("*t", now).isdst
		return os.difftime(now, os.time(utc))
	end)
	return ok and num.within(v, -14 * 3600, 14 * 3600) or 0
end

-- A UTC hour (0..23) on the controller's clock: "03:00", "05:30".
local function local_hour(hour, offset_s)
	local mins = (hour * 60 + math.floor(offset_s / 60 + 0.5)) % 1440
	return string.format("%02d:%02d", math.floor(mins / 60), mins % 60)
end

-- The Firmware row (C1.4; #602 4.9): the version and API level, then the
-- box's auto-update ("updates at 03:00", local time) and a version waiting
-- to install ("update 3.7.0 waiting").
local function firmware_text(m, opts)
	local base
	if m.firmware and m.api_level then
		base = m.firmware .. " (API level " .. m.api_level .. ")"
	elseif m.firmware then
		base = m.firmware
	elseif m.api_level then
		base = "API level " .. m.api_level
	else
		return state.UNKNOWN
	end
	local parts = { base }
	local u = m.update
	if type(u) == "table" then
		if u.auto == true and u.hour then
			local offset = num.within(type(opts) == "table" and opts.utc_offset_s or nil, -14 * 3600, 14 * 3600)
			parts[#parts + 1] = "updates at " .. local_hour(u.hour, offset or utc_offset_s())
		elseif u.auto == true then
			parts[#parts + 1] = "updates automatically"
		elseif u.auto == false then
			parts[#parts + 1] = "automatic updates off"
		end
	end
	if type(m.update_available) == "string" then
		parts[#parts + 1] = "update " .. m.update_available .. " waiting"
	end
	return table.concat(parts, "; ")
end

local function bridge_text(m)
	if m.standalone then
		return "Not linked (standalone mode)"
	end
	local b = m.bridge
	if type(b) ~= "table" then
		return "Not linked"
	end
	local word = state.LINK_WORDS[b.state]
	if not word then
		word = b.state == "unknown" and ("unknown (" .. (b.state_raw or "?") .. ")") or "state unknown"
	end
	if b.id then
		return "Hue Bridge " .. b.id .. ", " .. word
	end
	if word == "not linked" then
		return "Not linked"
	end
	return "Hue Bridge, " .. word
end

-- What the box does by itself (contracts C1.4, design 5.4): input switching
-- by HDMI CEC (any input's cecInputSwitch) or hot-plug (the box-wide
-- hpdInputSwitch, or any input's hpdInputPortSwitch), and the inputs that
-- start syncing by themselves (linkAutoSync).
local function switching_text(m)
	local b = m.behavior
	if type(b) ~= "table" then
		return state.UNKNOWN
	end
	local cec, hpd, auto = false, b.hpd_input_switch == true, {}
	for _, i in ipairs(b.inputs or {}) do
		cec = cec or i.cec_input_switch == true
		hpd = hpd or i.hpd_input_port_switch == true
		if i.link_auto_sync then
			auto[#auto + 1] = tostring(i.n)
		end
	end
	local parts = {}
	if cec and hpd then
		parts[1] = "HDMI CEC and hot-plug"
	elseif cec then
		parts[1] = "HDMI CEC"
	elseif hpd then
		parts[1] = "hot-plug"
	end
	if #auto > 0 then
		parts[#parts + 1] = "auto-sync on HDMI " .. table.concat(auto, ", ")
	end
	if #parts == 0 then
		return "None: the box neither switches inputs nor starts syncing by itself"
	end
	return "By the box: " .. table.concat(parts, "; ")
end

local function row(v)
	return https.peer_text(v, state.ROW_MAX)
end

-- The texts of the box's Composer rows (§3.5). Every key but refusal is a
-- text, the em dash where nothing is known; refusal is nil or a text.
function state.describe(model, opts)
	local m = type(model) == "table" and model or {}
	local refusal
	if m.standalone then
		refusal = state.REFUSAL_STANDALONE
	elseif m.model == "HSC001" then
		refusal = state.REFUSAL_CAMERA
	end
	return {
		sync = row(sync_text(m)),
		inputs = row(inputs_text(m)),
		model = row(state.MODEL_NAMES[m.model] or m.device_type or state.UNKNOWN),
		firmware = row(firmware_text(m, opts)),
		bridge_link = row(bridge_text(m)),
		input_switching = row(switching_text(m)),
		wiring = state.WIRING_TEXTS[m.wiring] or state.WIRING_TEXTS.in_line,
		refusal = refusal,
	}
end

return state
