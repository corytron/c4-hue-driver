-- Hue Sync Box driver: one Control4 device per Hue Play HDMI Sync Box, the
-- fifth driver of the package (#514; 2.0 beta stage 2, #534). The contract
-- is docs/hdmi-sync-stage2-design.md ("S2" below): §4 pairing, §5 the
-- Composer surface; docs/hdmi-sync-contracts.md ("C") C1 to C3 and C5; the
-- lifecycle cases docs/edge-cases-syncbox.md ("EC") B and C rows.
--
-- The device talks to the box itself, over the box's local HTTPS API
-- (syncbox/client.lua, pinned to the box's own root; syncbox/identity.lua
-- proves the box before its token goes anywhere), and to the Hue Bridge
-- driver only through hints (syncbox/link.lua, C5, #483). Stage 2 registers
-- (Pair Sync Box), unregisters (Forget Pairing), reads the state every few
-- seconds (syncbox/poller.lua) and shows it in the rows (syncbox/state.lua).
--
-- Stage 3 (#557, docs/hdmi-sync-stage3-design.md, "S3" below; C4; design
-- 5.2, 5.3, 5.8; docs/syncbox-wirings-research.md, "W" below) routes: the
-- AV switch's commands go to syncbox/av.lua, which turns them into writes
-- through syncbox/queue.lua (one coalescing queue, confirmed by a read,
-- retried, answered as undelivered) and into the proxy's notifies; the
-- followed room's variables go to syncbox/room.lua, whose changes drive the
-- box on a receiver's second output (syncbox/follow.lua) and set the sync
-- mode behind a receiver (syncbox/sources.lua). The box's own wiring row
-- (state.wiring: in line, behind a receiver, second output) says which path
-- is live, and a change of it at run time switches the path (W §5 W22).
-- Every command the proxies send is logged at debug with all its
-- parameters first, for the routing probes of #531 (P9 to P11).
--
-- Stage 4 (#568, docs/hdmi-sync-stage4-design.md, "S4" below, §7; C1.4 to
-- C1.9) adds programming (syncbox/programming.lua: the commands, events,
-- conditionals and variables, set from every read), the four UI Buttons
-- (SELECT on 5002 to 5005 as programming's commands; Hue Sync's and Sync
-- Intensity's icons follow the box), the offers
-- (syncbox/offers.lua: Sync Box Settings, Input Switching on Attention),
-- the Entertainment Area (syncbox/areas.lua), the box's name both ways
-- (syncbox/names.lua) and the take-over (O12): a sync start refused with
-- code 16 has the Hue Bridge stop the area's stream (C5 STOP_AREA), unless
-- another box of this project streams there (W10), then starts again.
--
-- 2.0 beta 5 (#586, docs/syncbox-resync-design.md, "R" below) adds the
-- Resume Guard (syncbox/guard.lua): a sync Control4 started is kept through
-- an HDMI resync and started again once the picture is stable, and a
-- deliberate stop is never fought. The driver only wires it (R 6.1): every
-- write passes tko.set (R 3.1), every good read reaches the guard right
-- after av:confirm (R 6.2), programming and the icons read the guard's view
-- (R 7.1), the bridge hears its keeping flag (R 7.5), and the rows, Status
-- and Last Action say what it does (R 7.3, 7.4).
--
-- 2.0 beta 7 (#602, docs/syncbox-awake-design.md, "A" below) rests the box
-- awake: Room Off stops syncing (A 3), keep-awake wakes a box that sleeps
-- anyway (syncbox/awake.lua, A 4), the box's own automations are kept off
-- (syncbox/own.lua, A 4.9), a start from rest waits for a fresh read (the
-- pre-flight, A 5.2), and the seat module (syncbox/seat.lua) watches for a
-- sync with no picture and cures it with a few seconds of power save on the
-- wired input, puts back an input Control4 did not select and stops a sync
-- Control4 did not ask for (A 5.3, 6 to 8). The driver only wires them (A
-- 16.2): tko.set keeps Control4's last word and hands a write inside a cure
-- to the seat, the views compose (the seat's over the guard's), and the
-- bridge hears keeping through a cure.
--
-- #603 (docs/syncbox-levels-design.md, "L" below) removes stage 4's
-- time-of-day periods: once per room session, when Control4's sync start
-- lands, the box gets full brightness and intensity in every mode
-- (syncbox/levels.lua, L 3), and a change from the Hue app, the box or
-- programming stays until the room is off again. The driver wires it (L 9.3):
-- the read, the landings, the off edges, the room's baselines, the resets.
--
-- The box's token never leaves syncbox/store.lua and syncbox/client.lua: no
-- log line, row, Last Action or message here carries it (S2 §3.1), and the
-- raw state Diagnostics prints has every secret field redacted (R1 §2.9).
--
-- The plumbing the device drivers share comes from common/device.lua, as
-- the Hue Motion Sensor uses it: Driver Version, Debug Mode with its own end
-- after 8 hours (#493), the buffer for messages before late init, the
-- binding re-check after a Director restart, the dev build's log forwarding.
-- Its light_v2 keypad handlers are dropped (below device.new).

-- DriverWorks entry points and the CUSTOM_SELECT list of driver.xml are
-- globals Director calls by name [verified: FUND 12.3_custom_select_implementation/_1-Overview.md;
-- API 25_proxy/_5-ReceivedFromProxy.md; API 32_serial_network_device/_15-ReceivedFromNetwork.md,
-- _27-OnConnectionStatusChanged.md].
-- luacheck: globals OnDriverInit OnDriverLateInit OnDriverDestroyed OnDriverRemovedFromProject
-- luacheck: globals OnBindingChanged ReceivedFromProxy ReceivedFromNetwork OnConnectionStatusChanged SyncBoxList
-- luacheck: globals OnWatchedVariableChanged OnSystemEvent SourceList
-- luacheck: globals TestCondition GetCommandParamList SyncBoxSettingsList
-- The driver's own variables as Director holds them [verified: API 36_variable/_3-DriverWorksVariablesTable.md].
-- luacheck: read globals Variables

local log = require("common.log")
local dispatch = require("common.dispatch")
local device = require("common.device")
local num = require("common.num")
local https = require("common.https")
local clocks = require("common.link")

-- The box's own modules (S2 §3), each built in OnDriverLateInit from what
-- the driver hands it (their new(deps)).
local mod = {
	client = require("syncbox.client"),
	store = require("syncbox.store"),
	identity = require("syncbox.identity"),
	pairing = require("syncbox.pairing"),
	state = require("syncbox.state"),
	poller = require("syncbox.poller"),
	discovery = require("syncbox.discovery"),
	link = require("syncbox.link"),
	-- Stage 3 (S3 §3, §4).
	queue = require("syncbox.queue"),
	av = require("syncbox.av"),
	room = require("syncbox.room"),
	sources = require("syncbox.sources"),
	follow = require("syncbox.follow"),
	-- Stage 4 (#568, docs/hdmi-sync-stage4-design.md, "S4" below: §3 to §5).
	programming = require("syncbox.programming"),
	offers = require("syncbox.offers"),
	areas = require("syncbox.areas"),
	names = require("syncbox.names"),
	-- 2.0 beta 5 (#586): the Resume Guard.
	guard = require("syncbox.guard"),
	-- #602 (docs/syncbox-awake-design.md, "A" below): keep-awake (A 4), the
	-- seat (A 5.3, 6 to 8: the cure, the input put-back, the plan stop) and
	-- the box's own settings kept off (A 4.9).
	awake = require("syncbox.awake"),
	seat = require("syncbox.seat"),
	own = require("syncbox.own"),
	-- #603 (L 3, 9.2): full sync levels once per room session.
	levels = require("syncbox.levels"),
	-- #613 (docs/syncbox-restore-design.md 5.8b): the room session's four
	-- moments for the bridge, and the wall device's ambient sensor.
	triggers = require("syncbox.triggers"),
	ambient = require("syncbox.ambient"),
}

-- Dev builds only (#547, docs/fakebox-design.md §7): syncbox/devhooks.lua
-- lets Pair Sync Box's Address take host:port, for the VM's fake box. A
-- release build does not carry it: the address is a plain IPv4 one.
do
	local ok, hooks = pcall(require, "syncbox.devhooks")
	mod.devhooks = ok and type(hooks) == "table" and hooks or nil
end

-- Constants ----------------------------------------------------------------------

local K = {
	PREFIX = "Hue Sync Box",
	-- driver.xml: the AV switch on 5001, the four UI Buttons on 5002 to 5005,
	-- the bridge's consumer connection on 1 (C1.1, C1.2).
	PROXY_AV = 5001,
	UI_BUTTONS = { [5002] = "Hue Sync", [5003] = "Sync Brighter", [5004] = "Sync Dimmer", [5005] = "Sync Intensity" },
	BRIDGE_BINDING = device.BRIDGE_BINDING,
	-- S2 §4 step 2: the countdown in Status while the button window is open.
	TICK_MS = 10000,
	WINDOW_S = mod.pairing.WINDOW_S,
	-- An identity check that found nothing, or nothing it could trust, runs
	-- again this often (the bridge's rhythm, drivers_spec P6).
	RECHECK_MS = 30000,
	-- The box offline after 5 minutes without an answer (C2, #428); the
	-- identity checks before the reads count towards it as the reads do.
	OFFLINE_MS = mod.poller.OFFLINE_AFTER_MS,
	-- A search for boxes: at first load, on Pair Sync Box with an empty
	-- list, and every hour while no box is paired, or while the paired one is
	-- away or another device answers at its address (S2 §3.7, §4; EC B11, B12).
	SEARCH_MS = mod.discovery.HOURLY_MS,
	-- EC B5: a box that refuses the registration is asked again after 5
	-- and 15 minutes and an hour, then every hour; the token is kept.
	REFUSED_MS = { 300000, 900000, 3600000 },
	-- The Box picker's entry for a typed address.
	TYPE_ADDRESS = "address",
	-- Last Action is word-wrapped onto its continuation rows (2) to (6), as
	-- the bridge's (bridge/rows.lua): Composer's value column shows about 75
	-- characters and does not wrap.
	WRAP_ROWS = 6,
	WRAP_WIDTH = 72,
	-- The raw state in the Lua output: lines of at most this many bytes.
	RAW_LINE = 900,
	-- R1 §2.9: the state carries secret keys (the Bluetooth lights' and the
	-- bridge's); any field whose name holds one of these words, in any case,
	-- prints as REDACTED.
	SECRET_WORDS = { "key", "token", "secret", "password", "clientkey", "psk" },
	REDACTED = "<redacted>",
	-- A proxy command's parameter in the debug log: at most this many bytes.
	PARAM_MAX = 200,
	-- Short names of the models, for "Hue Sync Box (8K) #4E5F" (EC B1).
	MODEL_SHORT = { HSB2 = " (8K)", HSB3 = " (4K)" },
	-- The rows the box's state fills, cleared by Forget Pairing (S2 §4 step 4,
	-- Box Address excepted).
	BOX_ROWS = { "Sync Box", "Model", "Firmware", "Box ID", "Wiring", "Sync", "Inputs", "Bridge Link",
		"Input Switching" },
	DIAGNOSTICS = { "Check the box now", "Read everything from the box now",
		"Show the box's raw state in the Lua output" },
	-- The time (ms) the box went offline, kept across a restart.
	OFFLINE_KEY = "syncbox_offline_since",
	-- Stage 3 ------------------------------------------------------------------
	-- The last wiring a read showed, kept across a restart: the right rows
	-- show at once, and only a change from a known wiring is W22's.
	WIRING_KEY = "syncbox_wiring",
	-- The settings rows (driver.xml; contracts C1.4) and their LIST items,
	-- the default first: a value Composer did not offer reads as the default.
	SYNC_MODE_ITEMS = { "Automatic", "Video", "Game", "Music", "Do not sync" },
	-- (#602 A 3.2: At Room Off and When The Source Leaves The Box are gone;
	-- the box rests awake and Room Off stops syncing.)
	FOLLOW_ROOM = "Follow Room",
	SOURCE_MODES = "Source Sync Modes",
	INPUTS = 4,
	WIRING_NAMES = { in_line = true, behind_receiver = true, second_output = true },
	-- W20: the rooms' paths are read this long after a SET_INPUT, once
	-- Director has set them [assumed: P9 measures the order].
	PATH_OFFER_MS = 2000,
	-- Stage 4 ------------------------------------------------------------------
	-- The UI Buttons' icon states (driver.xml's navigator_display_option, by
	-- the button's binding): programming.lua's icon_state to the state id,
	-- and the words the List Navigator shows in its place [verified: UIB
	-- 106_ui_button_protocol_notifications/_1-ICONCHANGED.md].
	ICONS = {
		[5002] = { button = "Hue Sync", on = "sync_on", off = "sync_off" },
		[5005] = { button = "Sync Intensity", subtle = "intensity_subtle", moderate = "intensity_moderate",
			high = "intensity_high", intense = "intensity_intense" },
	},
	ICON_WORDS = { sync_on = "Hue Sync is on", sync_off = "Hue Sync is off",
		intensity_subtle = "Sync intensity Subtle", intensity_moderate = "Sync intensity Moderate",
		intensity_high = "Sync intensity High", intensity_intense = "Sync intensity Intense" },
	-- The take-over (O12): after the bridge's STOPPED the sync start goes
	-- again at the first read that no longer shows the bridge busy, or this
	-- long after at the latest; no STOPPED within TAKE_WAIT_MS ends it (the
	-- bridge's worst case: 3 s of grace and its 15 s request timeout).
	TAKE_RETRY_MS = 3000,
	TAKE_WAIT_MS = 20000,
	TAKE_WORDS = {
		another_box = "%s syncs to %s, and two sync boxes of this project never take a stream from each other",
		no_area = "the Hue Bridge has no entertainment area %s",
		not_linked = "the box is linked to another Hue Bridge than the one bound in Control4",
		failed = "the Hue Bridge could not stop the other app's stream",
		busy = "the Hue Bridge is busy stopping other streams",
		no_bridge = "no Hue Bridge is bound in Control4 to stop the other app's stream",
		again = "the box was still busy after the Hue Bridge stopped the other app's stream",
		no_answer = "the Hue Bridge did not answer the request to stop the other app's stream",
	},
	ENTERTAINMENT_AREA = "Entertainment Area",
	-- names.lua's check for a Composer rename whose event was missed.
	NAMES_TICK_MS = 300000,
	-- #586 (R 7.3, 8): the guard's property, its words for guard.lua's policy,
	-- and its row. The first item is the default (the safe one).
	POLICY = "When Sync Ends By Itself",
	POLICY_ITEMS = { "Resume after an HDMI change only", "Resume unless someone stopped it", "Leave it" },
	POLICY_OF = { ["Resume after an HDMI change only"] = "evidence",
		["Resume unless someone stopped it"] = "unless_stopped", ["Leave it"] = "off" },
	INTERRUPTIONS = "Sync Interruptions",
	-- The coordinator's decision 1 (#586): behind a receiver with no room
	-- followed, Control4's plan is its own last sync start, under this key.
	OWN_START = "control4",
	-- The Sync Interruptions row: how an episode ended, in words.
	OUTCOME_WORDS = { resumed = "resumed", wait = "given up", budget = "given up", backoff = "given up",
		stop = "stopped from Control4", route = "source changed", room_off = "room off", power = "power save",
		input_changed = "input changed", bridge_lost = "Hue Bridge lost", person = "stopped", unexplained = "stopped",
		probation = "stopped", other_app = "another app", offline = "box offline", unpaired = "unpaired",
		refused = "key refused", wiring = "wiring changed", policy_off = "Leave it", cure = "picture repair",
		driver_stop = "driver stopped" },
	-- #602 A 3.3 (AC6): once per install of this build, at its first good read
	-- of a paired box: a box that reads asleep then rested in power save at
	-- Room Off before the update (the stored property itself is never read).
	REST_AWAKE_KEY = "syncbox_rest_awake",
	REST_AWAKE_TEXT = "At Room Off: the box now stays awake and only stops syncing (#602)",
	-- #602 A 4.9: Forget Pairing waits this long at most for the box's own
	-- settings to go back (a PUT and a read, 6 s each, and the client's grace).
	FORGET_OWN_MS = 30000,
}

-- "HDMI 1 Sync Mode" ... "HDMI 4 Sync Mode".
function K.input_mode(n)
	return string.format("HDMI %d Sync Mode", n)
end

-- The AV switch's commands syncbox/av.lua takes (C4) [verified: PP
-- 8_audio_video_switch_proxy_commands/_27-OFF.md, _28-ON.md, _46-SETINPUT.md,
-- _5-DISCONNECTOUTPUT.md, _3-CONNECTOUTPUT.md, _48-SETOUTPUTINPUT.md,
-- _34-PULSEINPUT.md, _8-GETAUDIOINPUTS.md; PP 4_amplifier_proxy_commands/
-- _2-BINDING_CHANGE_ACTION.md; SET_ROOM_BINDING_NAME and
-- IS_AV_OUTPUT_TO_INPUT_VALID from Snap One's avswitch template,
-- docs/syncbox-control4-research.md §1.3]. Volume, tone and key commands
-- have no handler (C4: ignored; the capabilities say none): the debug line
-- every command gets is all. The UI Buttons' SELECT [verified: UIB
-- 107_ui_button_proxy_commands/_1-SELECT.md] is programming's (stage 4).
local AV_COMMANDS = { "ON", "OFF", "SET_INPUT", "DISCONNECT_OUTPUT", "CONNECT_OUTPUT", "SET_OUTPUT_INPUT",
	"PULSE_INPUT", "BINDING_CHANGE_ACTION", "GET_AUDIO_INPUTS", "SET_ROOM_BINDING_NAME", "IS_AV_OUTPUT_TO_INPUT_VALID" }

-- State ---------------------------------------------------------------------------

local st = {
	late = false,        -- OnDriverLateInit ran
	destroyed = false,   -- OnDriverDestroyed ran: late callbacks change nothing
	address = nil,       -- the box address in use (Box Address); kept after Forget Pairing
	box_id = nil,        -- the paired uniqueId, upper case; nil while not paired
	paired = false,      -- a token and a box id are stored
	model = nil,         -- syncbox/state.lua's model of the last good read
	device = nil,        -- identity's device of the last passing check
	checking = false,    -- an identity check of the paired box runs
	check_gen = 0,       -- the generation of that check (follow starts a new one)
	trouble = nil,       -- { kind, since, other, status }: why nothing keyed goes out (see status_text)
	away_since = nil,    -- ms since the box stopped answering identity checks
	offline_since = nil, -- ms since the box counts as offline (Online row)
	online = nil,        -- true once it answered, false offline, nil not known
	found = {},          -- the last search's boxes { id, name, model, address }
	bridge = nil,        -- device id of the bound Hue Bridge driver, or nil
	link_match = nil,    -- the bridge's CONFIGURE: is the box linked to that bridge (nil: not known)
	timers = {},         -- name -> C4 timer (arm / disarm)
	refused_step = 0,    -- EC B5: the asks since the refusal
	-- Stage 3
	wiring = nil,        -- the wiring that is live: "in_line" | "behind_receiver" | "second_output"
	followed = nil,      -- the room id syncbox/room.lua follows, or nil
	follow = nil,        -- room.lua's choice resolved: { room_id, name, how, status, trouble, offer }
	follow_said = nil,   -- the choice's trouble Last Action said last (W4, W24: once)
	follow_sent = nil,   -- Follow Room's list and value as last sent
	room_trouble = nil,  -- room.lua's on_trouble words (W16), until its next baseline
	path_offered = nil,  -- W20: the room last offered in Last Action
	source_offers = {},  -- W21: sources.lua's offers, for the Source list
	offers_said = {},    -- W21: "<from>><to>" said in Last Action
	-- Stage 4
	icons = {},          -- binding -> the icon state last sent (ICON_CHANGED)
	take = nil,          -- the take-over under way: { area, fields, tag, cb, phase }
	taken_over = nil,    -- its write landed: Sync Taken Over after the read's variables
	peer = nil,          -- W10: { area, by }, another box of this project streams there
	attention = nil,     -- the Attention last said in Last Action (offers, names)
	routed = false,      -- Control4 routes through the box (not on a second output)
	area_sent = nil,     -- Entertainment Area's list and value as last sent
	bridge_areas = nil,  -- the bridge's CONFIGURE areas (their rooms, for the list's order)
	-- 2.0 beta 5 (#586)
	keeping = nil,       -- the guard's keeping flag as it last said it (nil: no guard)
	own_start = nil,     -- a Control4 sync start stands (no Control4 stop since): decision 1
	av_view = nil,       -- Control4's view when the AV command being handled came (views wait for it)
	view_due = false,    -- the guard asked for its view while that command was handled
}

-- The settings rows as Composer last set them (dispatch.properties below).
local cfg = {}

-- The module instances (OnDriverLateInit).
local m = {}

-- Stage 3's routing, the wiring and Follow Room (below, after the rows).
local route, fr, vis = {}, {}, {}

-- Stage 4's parts (below, after the sources): programming and the buttons,
-- the take-over, the offers with the area and the name.
local prg, tko, ofr = {}, {}, {}

-- The plumbing (common/device.lua) ---------------------------------------------------

local dev = device.new({
	prefix = K.PREFIX,
	tree = "syncbox", -- the dev loop's name for this driver's source tree
	bridge = function() return st.bridge end,
	rid = function() return st.box_id end,
	noun = "sync box",
	settings = {},
})

-- What device.new registered for light_v2 keypads (BUTTON_ACTION, DO_PUSH,
-- SET_ALL_LED and the rest) has no place on an AV switch or a UI Button:
-- the proxy table starts empty. HUE_BRIDGE_LINK is the Hue devices' message
-- (#428); the bridge sends a box CONFIGURE and AREA instead (C5).
for name in pairs(dispatch.proxy) do
	dispatch.proxy[name] = nil
end
dispatch.commands["HUE_BRIDGE_LINK"] = nil

-- The keypad LEDs follow no on state here.
function dev.is_on()
	return nil
end

local prop, after_late_init = dev.prop, dev.after_late_init
local text = device.text

-- Milliseconds since the epoch [verified: API 34_timer/_2-GetTime, 3.2.3],
-- else os.time(), as common/device.lua's.
local function now_ms()
	local ok, ms = pcall(C4.GetTime, C4)
	if ok and type(ms) == "number" then
		return ms
	end
	return os.time() * 1000
end

-- "21:04" today, "11-15 21:04" on another day (common/link.lua's rule).
local function clock(ms)
	return clocks.clock(math.floor((num.finite(ms) or 0) / 1000), math.floor(now_ms() / 1000))
end

-- Timers [verified: API 34_timer/_1-SetTimer; never in OnDriverInit]: one per
-- name, a new one replacing the old.
local function disarm(name)
	local t = st.timers[name]
	if t then
		st.timers[name] = nil
		pcall(t.Cancel, t)
	end
end

local function arm(name, ms, fn)
	disarm(name)
	local t
	t = C4:SetTimer(math.max(1, math.floor(ms)), function()
		if st.timers[name] == t then
			st.timers[name] = nil
		end
		if not st.destroyed then
			fn()
		end
	end)
	st.timers[name] = t
end

-- An outage, persisted (K.OFFLINE_KEY), so a restart in the middle of one
-- keeps its time and the poller does not report it a second time
-- (syncbox/poller.lua start's offline_since; #428 D14, as the motion
-- driver's). The first good read or passing check ends it.
local function set_offline(since_ms)
	if st.offline_since then
		return
	end
	st.offline_since, st.online = since_ms, false
	C4:PersistSetValue(K.OFFLINE_KEY, since_ms)
	log.warn("offline: %s has not answered since %s", tostring(st.address), clock(since_ms))
	prg.online(false) -- ONLINE, then the Offline event (C1.7, C1.9)
end

-- No outage any more (an answer, or Forget Pairing); true when there was one.
local function clear_offline()
	if not st.offline_since then
		return false
	end
	st.offline_since = nil
	C4:PersistDeleteValue(K.OFFLINE_KEY)
	return true
end

local function set_online()
	st.online = true
	if clear_offline() then
		log.info("online: %s answers again", tostring(st.address))
		prg.online(true) -- ONLINE, then the Online event (C1.7, C1.9)
	end
end

-- The persisted outage, when it is a time os.date takes (#487), else nil.
local function stored_offline()
	local ms = num.finite((C4:PersistGetValue(K.OFFLINE_KEY)))
	if ms and num.timestamp(ms / 1000) then
		return ms
	end
	return nil
end

-- The paired box proven at the client's address (syncbox/identity.lua: a
-- passing check with the stored id, for the current token).
local function trusted()
	return m.identity ~= nil and m.identity:ok()
end

-- Rows ----------------------------------------------------------------------------

-- A row is written when its text changes (late init starts over: Composer
-- shows driver.xml's defaults until written again).
local rows = {}

local function row(name, value)
	value = value == nil and "" or tostring(value)
	if rows[name] == value then
		return
	end
	rows[name] = value
	prop(name, value)
end

-- Last Action, word-wrapped onto "Last Action (2)" ... "(6)", the unused
-- ones hidden [verified: API 24_properties/_4-SetPropertyAttribs.md, 1 hides,
-- 0 shows; not in OnDriverInit]. Composer dropped a visibility change sent
-- in the same burst as the texts on the house (bridge/rows.lua), so it goes
-- 400 ms after them and once more at 1.5 s. A text longer than the six rows
-- is logged whole and the last row says so.
local wrap = { shown = {} }

function wrap.lines(s)
	local lines, line = {}, ""
	for word in s:gmatch("%S+") do
		while #word > K.WRAP_WIDTH do
			if line ~= "" then
				lines[#lines + 1] = line
				line = ""
			end
			lines[#lines + 1] = word:sub(1, K.WRAP_WIDTH)
			word = word:sub(K.WRAP_WIDTH + 1)
		end
		if line == "" then
			line = word
		elseif #line + 1 + #word <= K.WRAP_WIDTH then
			line = line .. " " .. word
		else
			lines[#lines + 1] = line
			line = word
		end
	end
	if line ~= "" then
		lines[#lines + 1] = line
	end
	return lines
end

function wrap.name(i)
	return i == 1 and "Last Action" or string.format("Last Action (%d)", i)
end

function wrap.assert_rows()
	if not C4.SetPropertyAttribs then
		return
	end
	for i = 2, K.WRAP_ROWS do
		pcall(C4.SetPropertyAttribs, C4, wrap.name(i), wrap.shown[i] and 0 or 1)
	end
	-- The wiring's settings rows ride on the same re-assertion (stage 3).
	vis.apply()
end

function wrap.assert_soon()
	arm("wrap", 400, function()
		wrap.assert_rows()
		arm("wrap", 1500, wrap.assert_rows)
	end)
end

function wrap.show(s)
	local lines = wrap.lines(s)
	if #lines > K.WRAP_ROWS then
		lines[K.WRAP_ROWS] = lines[K.WRAP_ROWS]:sub(1, K.WRAP_WIDTH - 16) .. " … (Lua output)"
	end
	for i = 1, K.WRAP_ROWS do
		rows[wrap.name(i)] = lines[i] or ""
		prop(wrap.name(i), lines[i] or "")
		wrap.shown[i] = lines[i] ~= nil
	end
	wrap.assert_soon()
end

-- Late init: continuation rows that still hold text from before the restart
-- stay shown, the empty ones are hidden.
function wrap.settle()
	for i = 2, K.WRAP_ROWS do
		local value = Properties and Properties[wrap.name(i)]
		wrap.shown[i] = value ~= nil and value ~= ""
	end
	wrap.assert_rows()
	wrap.assert_soon()
end

-- Every action and every outcome the owner should read ends here: Last
-- Action and the Lua output, whole (as common/device.lua's dev.result).
-- Debug Mode's own end (#493) comes through here too.
local function last_action(s)
	s = tostring(s == nil and "" or s)
	log.always("%s", s)
	wrap.show(s)
end
dev.result = last_action

-- Names -----------------------------------------------------------------------------

-- "#4E5F": "#" and the last four characters of the box id, as the manual
-- writes it (EC B1).
local function short_id(id)
	return id and ("#" .. tostring(id):sub(-4):upper()) or ""
end

-- The model code the box reports: the state's, else the identity check's.
local function model_code(d)
	if type(d) ~= "table" then
		return nil
	end
	return d.model or d.device_type
end

-- "Hue Sync Box (8K) #4E5F".
local function box_label(id, code)
	local s = "Hue Sync Box" .. (K.MODEL_SHORT[code] or "")
	if id then
		s = s .. " " .. short_id(id)
	end
	return s
end

local function paired_label()
	return box_label(st.box_id, model_code(st.model) or model_code(st.device))
end

-- Status and the box rows --------------------------------------------------------------

-- The Status row, most important first (S2 §5; EC B5, B12, B13).
local function status_text()
	if m.pairing and m.pairing:is_open() then
		local left = num.int(m.pairing:remaining_s(), 0, K.WINDOW_S, 0)
		return string.format("Hold the button on the sync box for 3 seconds (%d:%02d left)", math.floor(left / 60),
			left % 60)
	end
	if not st.paired then
		local n = #st.found
		if n == 0 then
			return "Not paired: run Pair Sync Box"
		end
		return string.format("Not paired: %d Hue sync box%s found (run Pair Sync Box)", n, n == 1 and "" or "es")
	end
	local t = st.trouble or {}
	local where = st.address or "its address"
	if t.kind == "other_device" then
		return string.format("Another device answers at %s (expected %s); Pair Sync Box to find it", where,
			short_id(st.box_id))
	elseif t.kind == "refused" then
		return string.format("The sync box refuses this pairing since %s: hold its button for 3 seconds, then run "
			.. "Pair Sync Box", clock(t.since))
	elseif st.offline_since then
		return string.format("Offline since %s (%s does not answer)", clock(st.offline_since), where)
	elseif t.kind == "not_pinned" then
		return string.format("TLS check failed at %s: nothing is sent to the box", where)
	elseif t.kind == "unreachable" then
		return string.format("Waiting for the sync box at %s (no answer since %s)", where,
			clock(st.away_since or now_ms()))
	elseif not trusted() then
		return string.format("Checking the sync box at %s before anything is sent", where)
	elseif not st.model then
		return "Waiting for the sync box"
	end
	local d = m.state.describe(st.model)
	if d.refusal then
		return d.refusal
	end
	-- The Resume Guard's pause or wait (#586, R 7.3), after the raw state;
	-- keep-awake's and the seat module's words (#602 A 4.10, 6.4: a box
	-- being woken or held asleep, a sync with no picture and its cure).
	-- Behind a receiver and on a second output, the room it follows (W1,
	-- W2, W4, W16); in line nothing more. Stage 4: an area gone in Hue,
	-- invalid or not chosen (areas.lua, design 8), and what waits for a
	-- person (ofr.attention_note).
	-- A box asleep: keep-awake's words stand for the raw "Power save" (A
	-- 4.10: "Waking the box from power save", "Power save (overheating)").
	local words = route.awake_words(st.model) or d.sync
	for _, note in ipairs({ route.guard_note() or false, route.seat_note() or false, fr.note() or false,
		ofr.area_note() or false, ofr.attention_note() or false }) do
		if note then
			words = words .. "; " .. note
		end
	end
	return words
end

local function refresh_status()
	row("Status", status_text())
end

-- Online is never empty while paired (#428, as the bridge's): "Not reached
-- since <time>" from the start of the wait until the first answer, then
-- "Online", and "Offline since <time>" once the 5-minute rule fired.
local function refresh_online()
	if st.offline_since then
		row("Online", "Offline since " .. clock(st.offline_since))
	elseif st.online then
		row("Online", "Online")
	elseif not st.paired then
		row("Online", "")
	else
		row("Online", "Not reached since " .. clock(st.away_since or st.waiting_since or now_ms()))
	end
end

-- The box rows of the last good read, persisted with the box id they belong
-- to (contracts C1.9: at start the values come from persisted ones), so a
-- start while the box does not answer shows them, and Status says it waits.
-- Written only when a text changed; nothing secret is among them.
local saved = { key = "syncbox_rows", sig = nil, rows = nil }

function saved.load()
	local ok, v = pcall(C4.PersistGetValue, C4, saved.key)
	if not (ok and type(v) == "table" and type(v.rows) == "table" and v.box_id == st.box_id) then
		return nil
	end
	local out = {}
	for _, name in ipairs(K.BOX_ROWS) do
		out[name] = type(v.rows[name]) == "string" and https.peer_text(v.rows[name]) or nil
	end
	return out
end

function saved.store(texts)
	local parts = { tostring(st.box_id) }
	for _, name in ipairs(K.BOX_ROWS) do
		parts[#parts + 1] = texts[name] or ""
	end
	local sig = table.concat(parts, "\n")
	if sig ~= saved.sig then
		saved.sig = sig
		C4:PersistSetValue(saved.key, { box_id = st.box_id, rows = texts })
	end
end

function saved.forget()
	saved.sig, saved.rows = nil, nil
	C4:PersistDeleteValue(saved.key)
end

-- The rows of the paired box: from the last good read, else from the rows
-- persisted at the last good read before the start (with the identity
-- check's name, model and firmware over them when it passed), else empty.
local function refresh_box_rows()
	if not st.paired then
		for _, name in ipairs(K.BOX_ROWS) do
			row(name, "")
		end
		row("Box Address", st.address)
		row(K.INTERRUPTIONS, "")
		return
	end
	local source = st.model or st.device or {}
	local d = m.state.describe(source)
	local texts = {}
	if st.model then
		local link_text = d.bridge_link
		if st.link_match == false then
			link_text = link_text .. " (not the Hue Bridge bound in Control4)"
		end
		-- Input Switching: the box's own settings as syncbox/own.lua keeps
		-- them off (#602 A 4.9: "Kept off by Control4").
		texts = { Wiring = d.wiring, Sync = d.sync, Inputs = d.inputs, ["Bridge Link"] = link_text,
			["Input Switching"] = ofr.switching_row(d.input_switching) }
	else
		for name, value in pairs(saved.rows or {}) do
			texts[name] = value
		end
	end
	if source.name then
		texts["Sync Box"] = https.peer_text(source.name)
	end
	if model_code(source) then
		texts["Model"] = d.model
	end
	if source.firmware or source.api_level then
		texts["Firmware"] = d.firmware
	end
	texts["Box ID"] = st.box_id
	for _, name in ipairs(K.BOX_ROWS) do
		-- The Sync row shows the raw state, and the guard's pause after it
		-- (#586, R 7.3); the persisted rows keep the raw text.
		row(name, name == "Sync" and st.model and route.sync_row(texts[name] or "") or texts[name] or "")
	end
	row("Box Address", st.address)
	route.interruptions_row()
	if st.model then
		saved.rows = texts
		saved.store(texts)
	end
end

local function refresh()
	refresh_box_rows()
	refresh_online()
	refresh_status()
end

-- Stage 3's modules are called through this: a method the module has, its
-- result; else nil (a module built without one, or not built yet).
local function call(module, method, ...)
	if module and type(module[method]) == "function" then
		return module[method](module, ...)
	end
	return nil
end

-- #602 (A 16.2: "every entry is pcall-wrapped by the driver"): the new
-- modules' entry points, as `call`, under pcall; a failure logs and gives
-- nil, so a read or a write goes on as before.
local function try(module, method, ...)
	if not (module and type(module[method]) == "function") then
		return nil
	end
	local ok, a, b = pcall(module[method], module, ...)
	if not ok then
		log.error("%s failed: %s", method, tostring(a))
		return nil
	end
	return a, b
end

-- The settings rows (stage 3) ------------------------------------------------------------
-- The LIST rows av.lua and follow.lua read by name (S3 §3; contracts C1.4):
-- the value Composer set, else the row's default (a value no item matches,
-- or none yet). Composer calls OnPropertyChanged on a Set [verified: API
-- 24_properties/_3-OnPropertyChanged.md]; late init replays every row.

local LISTS = { [K.POLICY] = K.POLICY_ITEMS }
for n = 1, K.INPUTS do
	LISTS[K.input_mode(n)] = K.SYNC_MODE_ITEMS
end

function route.setting(name)
	local items, value = LISTS[name], cfg[name]
	if not items then
		return value
	end
	for _, item in ipairs(items) do
		if item == value then
			return value
		end
	end
	return items[1]
end

for name in pairs(LISTS) do
	dispatch.properties[(name:gsub("%s+", "_"))] = function(value)
		local before = route.setting(name)
		cfg[name] = text(value)
		if st.late and route.setting(name) ~= before then
			log.info("%s: %s", name, route.setting(name))
			-- #586 (R 8): the guard reads its policy at every read; "Leave it"
			-- lets go at once (policy_off), and the rows say so.
			if name == K.POLICY and m.guard then
				local ok, err = pcall(m.guard.policy_changed, m.guard)
				if not ok then
					log.error("the Resume Guard: %s", tostring(err))
				end
				refresh_box_rows()
			end
		end
	end
end

-- Which rows the wiring shows (S3 §5; W §7.2) ------------------------------------------
-- In line the HDMI n Sync Mode rows (as many as the box has inputs: one on
-- an HSB3, contracts C1.4); behind a receiver and on a second output Follow
-- Room and Source Sync Modes; When Sync Ends By Itself applies in every
-- wiring and is never hidden. Hidden with
-- C4:SetPropertyAttribs(name, 1), shown with 0 [verified: API
-- 24_properties/_4-SetPropertyAttribs.md: not in OnDriverInit], at once and
-- again with the Last Action rows' re-assertion (wrap.assert_soon), since
-- Composer dropped a visibility change sent in a burst of texts.

vis.MANAGED = { K.input_mode(1), K.input_mode(2), K.input_mode(3), K.input_mode(4), K.FOLLOW_ROOM, K.SOURCE_MODES }
vis.shown = nil -- name -> true for the shown ones, as last applied

function vis.wanted()
	local wiring, shown = route.wiring(), {}
	if wiring == "in_line" then
		local inputs = st.model and type(st.model.inputs) == "table" and #st.model.inputs or 0
		for n = 1, (inputs > 0 and math.min(inputs, K.INPUTS) or K.INPUTS) do
			shown[K.input_mode(n)] = true
		end
	else
		shown[K.FOLLOW_ROOM], shown[K.SOURCE_MODES] = true, true
	end
	return shown
end

function vis.apply()
	if not (vis.shown and C4.SetPropertyAttribs) then
		return
	end
	for _, name in ipairs(vis.MANAGED) do
		pcall(C4.SetPropertyAttribs, C4, name, vis.shown[name] and 0 or 1)
	end
end

-- Applied when the set changed (or `force`, at late init).
function vis.update(force)
	local want = vis.wanted()
	local same = vis.shown ~= nil
	for _, name in ipairs(vis.MANAGED) do
		same = same and (vis.shown[name] == want[name])
	end
	if same and not force then
		return
	end
	vis.shown = want
	vis.apply()
	wrap.assert_soon()
end

-- Follow Room (W §5, §7.2; S3 §2) -------------------------------------------------------
-- syncbox/room.lua's choice keeps the pick (a room id with the name it had,
-- never a name alone; this device's room by default, #536) and resolves it
-- per the lifecycle cases W1 to W7 and W24; its watcher follows the room.
-- This part shows the drop-down [verified: FUND 15_composerpro_interface_into_the_sdk/
-- _2-DYNAMICLISTPROPERTIES.md: the items are not persisted, the driver
-- rebuilds them, and a pick arrives in OnPropertyChanged; API
-- 24_properties/_6-UpdatePropertyList.md], follows the room the choice names
-- while the wiring needs one (behind a receiver and on a second output, S3
-- §1) and says which in Status.

-- This device's room [verified: API 22_miscellaneous/_33-RoomGetId.md, not
-- in OnDriverInit].
function fr.own_room()
	local ok, id = pcall(C4.RoomGetId, C4)
	return ok and num.int(id, 1) or nil
end

-- The drop-down and its value (as the bridge's rows: the list, then the
-- row, since the list's value alone did not move the row after a pick).
-- Sent only when it changed.
function fr.list()
	if not (st.late and m.choice) then
		return
	end
	local ok, items, value = pcall(m.choice.items, m.choice)
	if not ok or type(items) ~= "table" then
		return log.warn("Follow Room: the list could not be built: %s", tostring(items))
	end
	local joined = table.concat(items, ",")
	value = tostring(value or "")
	if joined .. "\n" .. value == st.follow_sent then
		return
	end
	st.follow_sent = joined .. "\n" .. value
	pcall(C4.UpdatePropertyList, C4, K.FOLLOW_ROOM, joined, value)
	rows[K.FOLLOW_ROOM] = value
	prop(K.FOLLOW_ROOM, value)
end

-- Follow the room the choice names now when the wiring needs one and a box
-- is paired; stop following otherwise. What the choice says (moved, gone,
-- renamed at start) goes to Status, and once to Last Action. A room that
-- cannot be followed (W16) is room.lua's to retry, every hour. `catch_up`:
-- the room's first state is applied once (a pick, W22), not a baseline.
function fr.apply(catch_up)
	if not (m.room and m.choice) then
		return
	end
	if not (st.paired and route.wiring() ~= "in_line") then
		st.follow, st.room_trouble = nil, nil
		if st.followed then
			st.followed = nil
			call(m.follow, "set_room", nil)
			m.room:stop()
		end
		return
	end
	local ok, r = pcall(m.choice.resolve, m.choice)
	if not ok or type(r) ~= "table" then
		return log.warn("Follow Room: the choice could not be resolved: %s", tostring(r))
	end
	st.follow = r
	if r.last_action then
		last_action(r.last_action)
	end
	if (r.how == "gone" or r.how == "mismatch") and r.trouble ~= st.follow_said then
		st.follow_said = r.trouble
		last_action(r.trouble .. (r.offer and ("; " .. r.offer.text) or ""))
	end
	local wanted = r.room_id
	if wanted == st.followed and not catch_up then
		-- W3: the followed room renamed in Composer; the id stands, the name
		-- moves into follow.lua's Status note and Last Action at once (P12).
		if wanted and r.name and st.followed_name and r.name ~= st.followed_name then
			local old = st.followed_name
			st.followed_name = r.name
			call(m.follow, "set_room", wanted, r.name)
			last_action(string.format("Follows %s: the room %s was renamed in Composer", r.name, old))
			refresh_status()
		end
		return
	end
	st.followed, st.followed_name, st.room_trouble = wanted, r.name, nil
	-- follow.lua's next baseline is a baseline, or (a dealer's pick, a change
	-- to the second output: W22) applied once.
	call(m.follow, "set_room", wanted, r.name, catch_up and { catch_up = true } or nil)
	if not wanted then
		m.room:stop()
		return
	end
	local followed, why = m.room:follow(wanted, r.name)
	log.info("following room %s (%s)%s", tostring(wanted), tostring(r.name),
		followed and "" or (": " .. tostring(why)))
end

-- room.lua's on_trouble (W16): Status says so until the room answers.
function fr.trouble(words)
	st.room_trouble = type(words) == "string" and words or "the followed room does not answer"
	refresh_status()
end

-- What Status adds behind a receiver and on a second output (W1, W2, W4,
-- W6, W16, W24); nothing in line.
function fr.note()
	if route.wiring() == "in_line" or not st.paired then
		return nil
	end
	local r = st.follow or {}
	local words = st.room_trouble or r.trouble
	if not words and st.followed then
		local ok, said = pcall(call, m.follow, "status")
		words = ok and type(said) == "string" and said or nil
	end
	words = words or r.status
	if not words then
		return nil
	end
	if r.how == "none" and not st.room_trouble and route.wiring() ~= "second_output" then
		words = words .. ": every source syncs as video"
	elseif r.how == "none" and not words:find("own settings", 1, true) then
		words = words .. ": the box runs on its own settings"
	end
	return words:sub(1, 1):lower() .. words:sub(2)
end

-- A pick in the drop-down (OnPropertyChanged). Late init's replay of the
-- row changes nothing: the stored choice holds.
dispatch.properties["Follow_Room"] = function(value)
	if not (st.late and m.choice) then
		return
	end
	value = text(value) or ""
	if value == rows[K.FOLLOW_ROOM] then
		return
	end
	local ok, why = m.choice:choose(value)
	st.follow_sent, st.follow_said = nil, nil
	fr.list()
	if not ok then
		return last_action(string.format("Follow Room: %s is %s; pick again", https.peer_text(value, 64),
			tostring(why or "not in the list any more")))
	end
	fr.apply(true)
	-- #603 (L 3.7, LC31): the dealer's pick arms the levels for its catch-up
	-- start; that pick's own baseline changes nothing.
	try(m.levels, "followed")
	refresh_status()
	local r = st.follow or {}
	last_action(r.status or ("Follow Room: " .. value .. " (used behind a receiver and on a receiver's second "
		.. "output)"))
end

-- On every read behind a receiver and on a second output: this device moved
-- (W6), the followed room deleted (W4) or renamed (W3); the list follows.
-- In line the row is hidden and no room is followed: nothing to look at.
function fr.check()
	if route.wiring() == "in_line" then
		return
	end
	fr.apply()
	fr.list()
end

-- The wiring and the routes (S3 §1, §5; C4; W §7.2) -------------------------------------

-- The wiring that is live: the last read's, else the persisted one, else
-- in line (the box's default, and the rows a new device shows).
function route.wiring()
	return st.wiring or "in_line"
end

-- The box's model now (av.lua's state_now).
function route.model()
	return st.model
end

-- The AV switch's notifies, logged at debug (common/device.lua's notify).
function route.notify(command, params)
	dev.notify(command, params)
end

-- The queue's outcome of a write queued without a callback of its own
-- (queue.lua's on_done(tag, ok, model, why, detail)): follow.lua's tags are
-- its own (follow.owns); av.lua gives every write its own callback. A write
-- a later one replaced, or one a wiring change or Forget Pairing dropped,
-- did not fail: follow.lua hears only what landed or failed, so neither is
-- applied again at the next contact (W23) nor read as "no sound" (W18).
local ENDED_QUIETLY = { superseded = true, cancelled = true }

function route.on_done(tag, ok, model, why)
	if st.destroyed then
		return
	end
	if ok ~= true and ENDED_QUIETLY[why] then
		log.debug("a write ended: %s", tostring(why))
	elseif mod.follow.owns(tag) then
		call(m.follow, "done", tag, ok, model, why)
	else
		log.debug("a write ended (%s): %s", tostring(ok), tostring(why))
	end
	refresh_status()
end

-- Follow Room's wiring: on a second output it drives the box; behind a
-- receiver av.lua takes the room's changes (S3 §3: the mode from the
-- room's source, a Listen selection), so follow.lua only keeps the room's
-- state there, as in line; nil before any wiring is known.
function route.follow_wiring()
	if st.wiring == "second_output" then
		return "second_output"
	end
	return st.wiring and "in_line" or nil
end

-- Every good read: a new wiring switches the path first, then av.lua hands
-- the read to the queue (q:observe, once per read), whose writes the read
-- shows end, and the proxy hears what they confirm.
function route.on_read(model)
	if model.wiring and model.wiring ~= st.wiring then
		route.set_wiring(model.wiring)
	end
	call(m.av, "confirm", model)
	-- #586 (R 6.2): the guard sees the read once av:confirm ended the
	-- queue's writes (their landings armed it), before programming hears
	-- its view (prg.on_read).
	route.guard_call("observe", model)
	-- #602 (A 4.2, 4.7, 4.9, 16.2): a contact after a silence makes the
	-- seat's next two reads a baseline; then the seat, keep-awake and the
	-- box's own settings see the read, in that order, after the guard.
	if route.silence_ended() then
		try(m.seat, "contact")
	end
	try(m.seat, "observe", model)
	try(m.awake, "observe", model)
	try(m.own, "observe", model)
	fr.check()
	call(m.follow, "wiring_changed", st.wiring)
	vis.update()
	-- B's session and the pre-flight's fresh read judge the read the
	-- modules above judged (A 5.2).
	try(m.follow, "observe", model)
	try(m.preflight, "observe", model)
	-- #603 (L 3.2, 9.3 item 4): the last step that sees the read. A start
	-- that landed above (av:confirm) or an adoption at the pre-flight's read
	-- makes the session's levels due; they go here when the gates hold.
	try(m.levels, "observe", model)
	route.rest_awake_said(model)
	route.set_idle()
end

-- #602 A 4.4, 4.7: two or more failed reads in a row spanning SILENCE_MS
-- (poll.on_failed counts them) end at this good read: a contact.
function route.silence_ended()
	local silent = (st.fails or 0) >= 2 and st.fail_first_at ~= nil
		and now_ms() - st.fail_first_at >= mod.awake.C.SILENCE_MS
	st.fails, st.fail_first_at = 0, nil
	return silent
end

-- #602 A 3.3 (AC6): the first good read of a paired box after this build's
-- install says once that Room Off now leaves the box awake, for an install
-- that had At Room Off = Power save. The removed row's value is read while
-- Director still keeps it [assumed either way: 3.3 expects it gone, AM18
-- reads it]; once it is gone, a box asleep at that read stands for it (it
-- rested in power save at Room Off before).
K.OLD_ROOM_OFF, K.OLD_POWER_SAVE = "At Room Off", "Power save"

function route.rest_awake_said(model)
	if not st.paired or st.rest_awake_done then
		return
	end
	st.rest_awake_done = true
	local ok, done = pcall(C4.PersistGetValue, C4, K.REST_AWAKE_KEY)
	if ok and done ~= nil then
		return
	end
	pcall(C4.PersistSetValue, C4, K.REST_AWAKE_KEY, 1)
	local old = Properties and Properties[K.OLD_ROOM_OFF]
	if old == K.OLD_POWER_SAVE or ((old == nil or old == "") and mod.awake.of(model) == false) then
		last_action(K.REST_AWAKE_TEXT)
	end
end

-- #602 A 4.8: the at-rest cadence (p:set_idle) while no session runs, the
-- box does not sync, the guard is IDLE and no remedy runs. A session is
-- "start" or "watching" (av's or follow's); "unknown" after a restart is no
-- session until Director routes or the room acts, each of which reads at
-- once.
function route.set_idle()
	if not m.poller then
		return
	end
	local s = route.session()
	local seat_s = route.seat_status()
	local rest = s.state ~= "start" and s.state ~= "watching" and not (st.model and st.model.syncing == true)
		and (route.guard_status().state or mod.guard.IDLE) == mod.guard.IDLE and not try(m.seat, "window")
		and not seat_s.curing and not seat_s.reseating
	try(m.poller, "set_idle", rest == true)
end

-- W22: the box's wiring changed (soloMode or arcBypassMode, set in the Hue
-- Sync app). The writes the old path queued and not sent are dropped
-- (their callbacks hear "cancelled" and say nothing), the room is followed
-- or no more, and on a change to the second output follow.lua applies the
-- room's state once, said in Last Action: at once when the room was
-- followed already (f:wiring_changed), else with the new room's first
-- state. A first read after an install, with no wiring known before, is no
-- change.
function route.set_wiring(wiring)
	local from = st.wiring
	st.wiring = wiring
	C4:PersistSetValue(K.WIRING_KEY, wiring)
	if from then
		tko.cancel(nil, "cancelled")
		call(m.queue, "clear")
		call(m.av, "reset")
		-- #586 (R 3.7, S19): the new path starts clean; #602 (AC20): the seat
		-- record and keep-awake's latch describe the cables.
		st.own_start, st.c4_word = nil, nil
		route.guard_call("reset", "wiring")
		try(m.seat, "reset", "wiring")
		try(m.awake, "reset", "wiring")
		local words = { in_line = "Control4 routes through the box and each input sets its sync mode",
			behind_receiver = "Control4 routes through the box and the followed room's source sets the sync mode",
			second_output = "the followed room's power and source drive the box" }
		last_action(string.format("The box's wiring changed to %s: %s", m.state.describe({ wiring = wiring }).wiring,
			words[wiring] or "nothing routes through it"))
	end
	fr.apply(from ~= nil and wiring == "second_output" and not st.followed)
	vis.update()
	ofr.check_routed()
	refresh_status()
end

-- The followed room (syncbox/room.lua): its first state after following
-- starts is a baseline, never a command (W15; C1.9); later changes act. On
-- a second output follow.lua decides; behind a receiver av.lua takes a new
-- source for the box on the path; in line nothing (I15, W20 later).
function route.room_baseline(state)
	if st.destroyed then
		return
	end
	st.room_trouble = nil -- the room answers (W16 over)
	route.saw(state)
	-- #603 (L 3.7): the followed room's first state decides the levels' record.
	try(m.levels, "baseline", type(state) == "table" and state.kind or "unknown")
	call(m.follow, "baseline", state)
	route.sources_row()
	refresh_status()
end

function route.room_change(state, prev, first_ms)
	if st.destroyed then
		return
	end
	-- #613 (5.8b): the followed room's power edges, told to the bridge before
	-- anything below hears the change (follow.lua and av.lua clear the off
	-- evidence); `first_ms` is room.lua's first signal of the change, read
	-- before its settle cleared it.
	local kind = type(state) == "table" and state.kind or nil
	if m.triggers and (kind == "off" or kind == "watch" or kind == "listen") then
		local via = route.wiring() == "second_output" and "follow" or "room"
		if kind == "off" then
			try(m.triggers, "room", "off", via)
		else
			try(m.triggers, "room", "on", via, first_ms, type(prev) == "table" and prev.kind or nil)
		end
	end
	route.saw(state)
	call(m.follow, "changed", state, prev)
	if route.wiring() == "behind_receiver" then
		call(m.av, "room_changed", state, prev)
	end
	-- #602 (A 4.4, 4.6): the followed room's Room Off is keep-awake's (in
	-- line Director's OFF says it, route.received). #603 (L 3.4): the levels
	-- hear it in every wiring and decide whether it ends the session.
	if type(state) == "table" and state.kind == "off" then
		if route.wiring() ~= "in_line" then
			try(m.awake, "room_off")
		end
		try(m.levels, "room_off", "room")
	end
	route.sources_row()
	route.set_idle()
	route.room_said()
	refresh_status()
end

-- #613 (5.8b): Director's power signals to the box, told to the bridge first,
-- before av.lua (which clears is_off) and the levels hear them.
local ROOM_SIGNALS = { ON = "on", SET_INPUT = "on", SET_OUTPUT_INPUT = "on", OFF = "off" }

-- The AV switch's proxy (5001): av.lua decides, by the wiring. A binding
-- change may change what is upstream of the box (follow.lua caches it).
function route.received(command, params)
	if not m.av then
		return
	end
	local signal = ROOM_SIGNALS[command]
	if signal then
		try(m.triggers, "room", signal, "director")
	end
	-- #586 (R 7.6, K50): Control4's view as it was when the command came;
	-- the input write it queues first clears the guard's intent (R 3.1), and
	-- the view that release makes is shown once the command has queued all
	-- its writes (route.guard_notify). Since #603 no start carries levels.
	st.av_view, st.view_due = route.view(), false
	local ok, err = pcall(m.av.received, m.av, command, params or {})
	st.av_view = nil
	if st.view_due then
		st.view_due = false
		route.guard_notify("view")
	end
	if not ok then
		error(err, 0)
	end
	if command == "BINDING_CHANGE_ACTION" then
		call(m.follow, "refresh")
		route.sources_row()
	elseif command == "ON" or command == "SET_INPUT" or command == "SET_OUTPUT_INPUT" then
		-- #603 (L 3.1): the room on where Director's OFF is its off edge.
		try(m.levels, "room_on", "director")
		if command ~= "ON" and route.wiring() == "behind_receiver" then
			-- W20: once Director has set the rooms' paths.
			arm("path_offer", K.PATH_OFFER_MS, route.path_offer)
		end
	elseif command == "OFF" then
		try(m.awake, "room_off") -- #602 A 4.4, 4.6: Control4's Room Off
		try(m.levels, "room_off", "director") -- #603 L 3.4: an off edge where the wiring makes it one
	end
	route.set_idle()
	if signal then
		route.room_said()
	end
	refresh_status()
end

-- W20 (offered, never set by itself): behind a receiver, Director routes
-- through the box but the followed room's picture path does not name it,
-- while exactly one other room's does (a box placed in a rack room). That
-- room is offered in Last Action, once per room; picking it in Follow Room
-- is the click. In line Follow Room is not used in stage 3 (S3 §5: the row
-- is hidden there), so nothing is offered. room.lua reads each room's
-- CURRENT_VIDEO_PATH (1008) with C4:GetDeviceVariable [verified: API
-- 36_variable/_5-GetDeviceVariable.md]; that the path names the box's own
-- ids is [assumed: probe P9].
function route.path_offer()
	if route.wiring() ~= "behind_receiver" or not st.paired then
		return
	end
	local ids = { [C4:GetDeviceID()] = true }
	for _, id in ipairs({ route.proxy_id() }) do
		ids[id] = true
	end
	local ok, offer = pcall(mod.room.path_offer, {
		box_ids = ids,
		rooms = C4:GetDevicesByC4iName("roomdevice.c4i"),
		followed = st.followed,
	})
	if not ok then
		return log.warn("the rooms' paths could not be read: %s", tostring(offer))
	end
	if type(offer) == "table" and offer.text and offer.id ~= st.path_offered then
		st.path_offered = offer.id
		last_action(offer.text)
	end
end

-- Forget Pairing: nothing waits for the forgotten box, no room is followed,
-- and the next box's first read is no wiring change (W22).
function route.forget()
	tko.cancel(nil, "cancelled")
	call(m.queue, "clear")
	call(m.av, "reset")
	st.own_start, st.c4_word = nil, nil
	route.guard_call("reset", "unpaired")
	-- #602: keep-awake's and the seat's records of the box go with it; #603
	-- (L 3.7, LC32): the levels' record too.
	try(m.seat, "reset", "forget")
	try(m.awake, "reset", "forget")
	try(m.levels, "reset", "forget")
	st.wiring = nil
	C4:PersistDeleteValue(K.WIRING_KEY)
	fr.apply()
	vis.update()
end

-- The sources (S3 §4; W §7.2) ---------------------------------------------------------
-- The AV switch proxy's id: the consumer on binding 5001 (common/device.lua).
function route.proxy_id()
	local ok, id = pcall(dev.proxy_id)
	return ok and id or nil
end

-- Source Sync Modes (read-only): each source's mode, as sources.lua words
-- it, for the sources upstream of the box, those seen in the followed room
-- and those with a mode of their own.
function route.sources_row(up)
	if not m.sources then
		return
	end
	local box = route.proxy_id()
	if type(up) ~= "table" then
		-- #609 (5.8): one upstream walk for the row and the offers.
		local ok, walked = pcall(m.sources.upstream, m.sources, box)
		up = ok and type(walked) == "table" and walked or nil
	end
	local ok, value = pcall(m.sources.summary, m.sources, box, up)
	if not ok then
		return log.warn("Source Sync Modes could not be built: %s", tostring(value))
	end
	row(K.SOURCE_MODES, type(value) == "string" and value or "")
	route.source_offers(box, up)
end

-- #609 (SL11, SL14, 5.9): every stored mode classified against the project
-- (kept, renamed, held, gone; the offers cached for Status), its one log line
-- (3.5), then the row. At start synchronously, then once at late init plus
-- 5 s and, coalesced to one run a second, on OnPIP, OnItemAdded,
-- OnItemRemoved and OnItemNameChanged.
function route.reconcile()
	if not m.sources or st.destroyed then
		return
	end
	local box = route.proxy_id()
	local ok, up = pcall(m.sources.upstream, m.sources, box)
	up = ok and type(up) == "table" and up or nil
	local done, r = pcall(m.sources.reconcile, m.sources, box, up)
	if not done then
		log.warn("Source Sync Modes could not be reconciled: %s", tostring(r))
	elseif type(r) == "table" and r.line then
		log.info("%s", tostring(r.line))
	end
	route.sources_row(up)
	refresh_status()
end

function route.reconcile_soon()
	if st.late and not st.destroyed and not st.timers.sources_reconcile then
		arm("sources_reconcile", 1000, route.reconcile)
	end
end

-- W21 (offered): a source with a mode of its own was deleted or replaced in
-- Composer, and exactly one present source has its name. Last Action says
-- so once per pair; the Source list of Set Source Sync Mode carries the
-- offer, so one click moves the mode. Never applied by itself.
function route.source_offers(box, up)
	local ok, offers = pcall(m.sources.offers, m.sources, box or route.proxy_id(), up)
	st.source_offers = ok and type(offers) == "table" and offers or {}
	for _, offer in ipairs(st.source_offers) do
		local key = tostring(offer.from_id) .. ">" .. tostring(offer.to_id)
		if not st.offers_said[key] then
			st.offers_said[key] = true
			last_action(tostring(offer.text))
		end
	end
end

-- A source the followed room selected is one the action offers (W §7.2).
function route.saw(state)
	if type(state) == "table" and (state.kind == "watch" or state.kind == "listen") then
		call(m.sources, "saw", state.selected)
	end
end

-- The bridge (C5, through syncbox/link.lua) ----------------------------------------------

-- What syncbox/link.lua sends with: C4:SendToDevice to the device bound on
-- binding 1, logged by Director only in Debug Mode (#493 D-8,
-- common/device.lua's dev.send_to); false when nothing is bound. A raise
-- is the link's to log.
local function send_to_bridge(binding_id, command, params)
	if binding_id ~= K.BRIDGE_BINDING or not st.bridge then
		return false
	end
	dev.send_to(st.bridge, command, params)
	return true
end

-- The ids the hello carries: the paired box, and its bridge and area from
-- the last good read.
local function link_ids()
	local model = st.model or {}
	local bridge_id = type(model.bridge) == "table" and model.bridge.id or nil
	-- #586 (R 7.5): `syncing` stays the raw state; the guard's keeping flag
	-- rides beside it (nil, left out, while there is no guard). #602 (A 7.6,
	-- 16.2): true through a cure's window too, with or without a guard intent.
	local keeping = st.keeping
	if route.cure_window() then
		keeping = true
	end
	-- #613 (5.7, 5.8b): the room as the box sees it, and `sessions` while the
	-- triggers module is there (this box sends HUE_SYNCBOX_ROOM).
	return st.box_id, bridge_id, model.area, model.syncing, keeping, m.triggers and m.triggers:view() or nil,
		m.triggers ~= nil
end

-- HELLO at late init, on binding and after pairing (C5); after a read, only
-- when the box's bridge or area changed (link:update), else STATE when its
-- sync state changed or the bridge's AREA asked for it (S4 §6: the bridge
-- knows which bound box streams, W10).
local function hello(force)
	if not (m.link and st.bridge and st.box_id) then
		return
	end
	if force then
		m.link:hello(link_ids())
	else
		m.link:update(link_ids())
	end
end

-- #613 (5.7): after a room signal the room's view goes out as a STATE at once
-- (link:update), within milliseconds of the HUE_SYNCBOX_ROOM it may follow.
function route.room_said()
	hello(false)
end

-- Searching ------------------------------------------------------------------------

local follow -- below: the paired box found at another address

-- One search (syncbox/discovery.lua), whose list feeds the Box picker and,
-- when the paired box answers at another address while it is away, the
-- follow-up (EC B11). `done(list)` is optional.
local function search(why, done)
	if not m.discovery then
		return false
	end
	log.debug("searching for Hue sync boxes (%s)", why)
	m.discovery:search(function(list)
		if st.destroyed then
			return
		end
		st.found = type(list) == "table" and list or {}
		if st.paired and st.box_id and (st.trouble or st.offline_since or not trusted()) then
			for _, item in ipairs(st.found) do
				if item.id == st.box_id and item.address and item.address ~= st.address then
					follow(item.address)
					break
				end
			end
		end
		refresh_status()
		if done then
			done(st.found)
		end
	end, st.paired and st.box_id or nil)
	return true
end

-- Every hour: while no box is paired, while the paired box is away, or
-- while another device answers at its address (S2 §3.7; EC B11, B12).
local function arm_search()
	arm("search", K.SEARCH_MS, function()
		if not st.paired or st.trouble or st.offline_since then
			search("hourly")
		end
		arm_search()
	end)
end

-- The identity check and polling -----------------------------------------------------

local start_checks -- below

-- The poller started, told of an outage the driver already reports, so the
-- first good read ends it (syncbox/poller.lua, start's offline_since).
local function start_polling()
	m.poller:start({ offline_since = st.offline_since })
end

-- What an identity check that failed means for the paired box (S2 §4 step 5;
-- EC B12, B13): another device (or no sync box) at the address gets no
-- token; the search looks for the box, and the address is checked again
-- every hour. Anything else is tried again every RECHECK_MS and counts
-- towards offline.
local function identity_failed(result)
	local reason = result.reason
	m.poller:stop()
	if reason == "wrong_box" or reason == "not_a_box" or reason == "camera" then
		local other = type(result.device) == "table" and result.device.id or nil
		if not (st.trouble and st.trouble.kind == "other_device") then
			st.trouble = { kind = "other_device", since = now_ms(), other = other }
			log.warn("another device answers at %s (%s, expected %s): the token is not sent there",
				tostring(st.address), other and short_id(other) or reason, short_id(st.box_id))
		end
		search("another device at the address")
		arm("recheck", K.SEARCH_MS, start_checks)
		return
	end
	local now = now_ms()
	if reason == "unreachable" then
		st.away_since = st.away_since or now
		st.trouble = { kind = "unreachable", since = st.away_since }
		if now - st.away_since >= K.OFFLINE_MS and not st.offline_since then
			set_offline(st.away_since)
			search("the box does not answer")
		end
	else
		st.trouble = { kind = reason or "inconclusive", since = now }
	end
	arm("recheck", K.RECHECK_MS, start_checks)
end

-- The box answered over the pinned chain with its id: online, and the reads
-- start, unless it refuses the token (EC B5: its own asks restart them).
local function identity_passed(result)
	st.device = type(result.device) == "table" and result.device or st.device
	st.away_since = nil
	set_online()
	if st.trouble and st.trouble.kind ~= "refused" then
		st.trouble = nil
	end
	if not st.trouble then
		start_polling()
	end
end

-- The identity check at the stored address with the stored id, then
-- polling (S2 §4 step 5). Nothing keyed goes out before it passed.
function start_checks()
	disarm("recheck")
	if not (st.paired and st.address and m.identity) or st.checking then
		return
	end
	st.check_gen = st.check_gen + 1
	local gen, address = st.check_gen, st.address
	st.checking = true
	m.identity:check(address, st.box_id, function(result)
		if gen ~= st.check_gen then
			return -- an address followed meanwhile (follow): a newer check runs
		end
		st.checking = false
		if st.destroyed or address ~= st.address or not st.paired then
			return
		end
		result = type(result) == "table" and result or { ok = false, reason = "inconclusive" }
		if result.ok then
			log.debug("identity of %s at %s confirmed", short_id(st.box_id), address)
			identity_passed(result)
		else
			identity_failed(result)
		end
		refresh()
	end)
	refresh_status()
end

-- EC B11: the paired box answered the search at another address; the
-- identity check there proves it before anything keyed goes out (R5 §3.4).
function follow(address)
	local before = st.address
	log.info("%s answers at %s (was %s): following it", short_id(st.box_id), address, tostring(before))
	m.poller:stop()
	m.store:save({ address = address })
	st.address, st.trouble, st.checking = address, nil, false
	st.check_gen = st.check_gen + 1 -- the check at the old address, if one runs, no longer counts
	m.client:set_address(address)
	m.identity:reset()
	start_checks()
	last_action(string.format("%s moved to %s; address updated", paired_label(), address))
end

-- Stage 4: programming and the UI Buttons (S4 §3, §7; C1.6 to C1.9) ------------------------
-- syncbox/programming.lua owns the commands, the variables, their events
-- and the conditionals; the driver hands it every read and every press.

-- Made in OnDriverInit, where its eleven variables are added (C1.9); the parts
-- late init builds (the take-over's view of the queue, the levels, the
-- areas) are handed over as functions. PersistData without the encrypted
-- flag (#547). Programming reads Control4's view of the box: while the
-- Resume Guard holds a resync it shows the sync going on (#586, R 7.1), so
-- a Toggle Sync then stops.
function prg.build()
	m.programming = mod.programming.new({
		queue = function() return m.tq end,
		model_now = function() return route.view() end,
		-- #603 (L 4.2): a level command's write landed; the session's levels
		-- leave that field (or that mode's intensity) out until Room Off.
		claim = function(field, mode) try(m.levels, "claim", field, mode) end,
		areas = ofr.programming_areas,
		last_action = last_action,
		changed = function() prg.icons() end,
		log = log,
		persist_get = function(name) return C4:PersistGetValue(name) end,
		persist_set = function(name, value) return C4:PersistSetValue(name, value) end,
		-- #602: a start-type intent wakes through keep-awake's back-off and
		-- holds (A 4.6); Get Ready (5.4); a selection is the put-back's
		-- target (8.2); Power Save's refusal names the device (3.4).
		started = function(origin) try(m.awake, "started", origin) end,
		get_ready = function(done) return route.get_ready(done) end,
		-- AD13 (A 7.7): Fix Sync Picture, the programming command and the
		-- Composer action alike (one dispatch key, Fix_Sync_Picture).
		fix_picture = function(done) return route.fix_picture(done) end,
		selected = function(n) route.selected(n) end,
		name = function() return route.box_name() end,
		now = now_ms,
		-- #613 (5.8b): Start Sync and Stop Sync tell the bridge the user's
		-- enable or disable before the write is queued (m.triggers is built at
		-- late init, after this).
		user = function(kind, via) return m.triggers ~= nil and m.triggers:user(kind, via) end,
	})
	m.programming:init()
end

-- ONLINE and the Online and Offline events (C1.7, C1.9): the box answers
-- again, or the 5-minute rule fired.
function prg.online(flag)
	if not st.late then
		return
	end
	local ok, err = pcall(call, m.programming, "online", flag)
	if not ok then
		log.error("programming: ONLINE failed: %s", tostring(err))
	end
end

-- The UI Buttons' icons (S4 §1.2): Hue Sync on or off, Sync Intensity the
-- intensity now, from programming's variables (persisted, so a start shows
-- the last state before the box answers). ICON_CHANGED to the button's
-- binding with a state of driver.xml's navigator_display_option [verified:
-- UIB 106_ui_button_protocol_notifications/_1-ICONCHANGED.md; API
-- 25_proxy/_6-SendToProxy.md: not in OnDriverInit, a NOTIFY for a binding of
-- 1000 or more]; sent when it changes, and at every late init (`force`).
function prg.icons(force)
	if not (st.late and m.programming) then
		return
	end
	for binding, spec in pairs(K.ICONS) do
		local state = call(m.programming, "icon_state", spec.button)
		local id = state and spec[state]
		if id and (force or st.icons[binding] ~= id) then
			st.icons[binding] = id
			log.debug("-> %s ICON_CHANGED %s", spec.button, id)
			C4:SendToProxy(binding, "ICON_CHANGED", { icon = id, icon_description = K.ICON_WORDS[id] })
		end
	end
end

-- A press on 5002 to 5005 (C1.1; design 5.6): programming's button, whose
-- outcome Last Action says once the queue answers.
function prg.select(binding)
	local name = K.UI_BUTTONS[binding]
	if not (name and m.programming) then
		return
	end
	log.info("%s pressed", name)
	local ok, why = m.programming:button(name)
	if not ok then
		log.debug("%s: %s", name, tostring(why))
	end
end

-- Every good read (poll.on_state, after the routing): the variables, then
-- their events (C1.9: set before the event); Sync Taken Over once the
-- take-over's write landed; the icons, the offers, the area and the name.
-- Programming hears Control4's view (#586, R 7.1: the guard's, which holds
-- "syncing" through a resync); the rest the raw read.
function prg.on_read(model, before)
	local view = route.view(model)
	call(m.programming, "observe", view, before, "read")
	local taken = st.taken_over
	st.taken_over = nil
	if taken then
		call(m.programming, "observe", view, nil, "takeover")
	end
	prg.ready(view)
	prg.icons()
	tko.on_read(model)
	ofr.on_read(model, before)
end

-- #602 A 5.4, 5.5: Ready from Control4's view (the seat module's inside a
-- cure window, so a cure moves neither SYNC_READY nor events 16 and 17),
-- settled over two reads READY_SETTLE_MS apart (programming's ready_seen;
-- the confirming read asked then, 4.8), held low while SR4 will follow.
function prg.ready(view)
	if not m.programming then
		return
	end
	local waiting = try(m.programming, "ready_seen", route.ready(view))
	if waiting and not st.timers.ready then
		arm("ready", mod.programming.READY_SETTLE_MS, function()
			if trusted() and not st.trouble then
				m.poller:soon("ready")
			end
		end)
	end
end

-- 5.5: paired, trusted, online and not refused; awake; the bridge link
-- connected, streaming or busy, or not reported; an area set; no firmware
-- action; on Control4's input where the wiring names one (behind a receiver
-- and on a second output, the session's target); no SR4 pending. A picture
-- and an input at risk are not part of it.
function route.ready(view)
	if not (st.paired and trusted() and not st.trouble and not st.offline_since and type(view) == "table") then
		return false
	end
	local link = type(view.bridge) == "table" and view.bridge.state or nil
	if mod.awake.of(view) ~= true or view.area == nil or route.action_busy(view.action)
		or not (link == nil or link == "connected" or link == "streaming" or link == "busy") then
		return false
	end
	if route.seat_status().seat_pending then
		return false
	end
	local target = route.wiring() ~= "in_line" and route.session().target or nil
	return target == nil or view.input == target
end

-- Programming's commands (C1.6), sent by Director by name; one that comes
-- before late init waits for it, in order (common/device.lua).
for _, name in ipairs(mod.programming.COMMANDS) do
	local handler = after_late_init(name, function(params)
		m.programming:command(name, params)
	end)
	dispatch.commands[(name:gsub("%s+", "_"))] = function(params)
		handler(type(params) == "table" and params or {})
	end
end

-- The conditionals (C1.8) [verified: FUND 10_conditionals/
-- _4-USINGTHETESTCONDITIONFUNCTION.md: a boolean, from the <name>].
function TestCondition(name, params)
	if not m.programming then
		return false
	end
	local ok, result = pcall(m.programming.test, m.programming, name, params)
	if not ok then
		log.error("TestCondition %s failed: %s", tostring(name), tostring(result))
		return false
	end
	return result == true
end

-- The DYNAMIC_LIST parameters of the commands (Set Entertainment Area's
-- and Apply Sync Settings' Area) [verified: FUND 9_commands/_1-COMMANDS.md,
-- GetCommandParamList, OS 3.3.0].
function GetCommandParamList(commandName, paramName)
	if not m.programming then
		return {}
	end
	local ok, list = pcall(m.programming.param_list, m.programming, commandName, paramName)
	if not ok or type(list) ~= "table" then
		log.warn("GetCommandParamList %s/%s: %s", tostring(commandName), tostring(paramName), tostring(list))
		return {}
	end
	return list
end

-- The take-over (S4 §1.6; O12; design 7.3; C5 STOP_AREA) -----------------------------------
-- Every writer's q:set goes through here. A write that starts a sync and
-- ends busy (code 16: another app streams to the box's area, SB91) is held
-- while the Hue Bridge is asked to stop that stream (link:stop_area); once
-- it answers that it did, the same write goes again, at the first read that
-- no longer shows the box busy or TAKE_RETRY_MS later, and when it lands
-- Sync Taken Over fires (after the read's variables) and Last Action says
-- whose sync it replaced. The bridge refuses when another box of this
-- project streams there (W10): Last Action names that box, nothing is
-- taken, and Follow Room sends no sync start while it does
-- (tko.peer_syncing). One take-over at a time; a newer write ends it (the
-- box does what was asked last); a retry that is busy again ends it. The
-- writer hears its write's outcome once: ok when the take-over landed it,
-- "cancelled" when Last Action already said why not (its own words would
-- only repeat "busy"), "busy" when no bridge could be asked.

local function starts_sync(fields)
	return fields.syncActive == true or fields.mode == "video" or fields.mode == "game" or fields.mode == "music"
end

-- The queue as every writer sees it: q:set through tko.set, the rest the
-- queue's own.
function tko.wrap(q)
	return setmetatable({
		set = function(_, fields, tag, cb, opts)
			return tko.set(q, fields, tag, cb, opts)
		end,
	}, {
		__index = function(_, key)
			local v = q[key]
			if type(v) == "function" then
				return function(_, ...)
					return v(q, ...)
				end
			end
			return v
		end,
	})
end

-- The writes queue.lua's `opposes` sets against a start (#586, R 3.1).
local function stops_sync(fields)
	return fields.syncActive == false or fields.mode == "passthrough" or fields.mode == "powersave"
		or fields.hdmiActive == false
end

-- #586, R 3.1: the one choke point of every write is also the Resume
-- Guard's. At enqueue g:written clears the intent with every write that
-- opposes a start or names an input, or records a start (st.own_start
-- follows the same rule: decision 1, route.wanted). The landing hook wraps
-- the writer's callback before `original` is captured, so tko.busy and
-- tko.retry carry it and a start that lands through a take-over arms the
-- guard too (K31). A write q:set refuses is g:refused. The guard's own
-- resume (tag kind "guard", R 3.6) passes none of these hooks, and a code
-- 16 on it is never taken over: the guard hears it (section 10).
--
-- #602 (A 7.5, 16.2): the driver's own tag kinds (keep_awake, cure, reseat,
-- input_fix, plan_stop and, since #603, levels) pass none of these hooks: no take-over is
-- cancelled for them or asked for them, and neither st.own_start nor
-- Control4's last word moves; under SR3 the cure's start that stands for
-- the plan's start ({ kind = "cure", step = "start", plan = true }) is the
-- plan's own. For a Control4 write (any other tag): inside a cure window it
-- is offered to the seat module first (s:fold, 7.4 step 10), which keeps it
-- for the cure's start; a keep-awake wake that no PUT has carried yet is
-- cancelled (4.3); and Control4's last word (8.4) is kept: "start" after a
-- write that starts a sync, "stop" after one that stops it, untouched by an
-- input-only write. The keep-awake wake, the cure's wake and programming's
-- Wake (Get Ready's included) go `alone` (AR2: never in a PUT with an input
-- or a start). The keep-awake cancel is for a Control4 write that wakes the
-- box (a wake or a start, which carries its own wake, 4.3); a Control4 write
-- that names an input tells the seat module, whose fight hold it ends (8.2).
-- #603 (L 3.2, 3.4, 9.3 item 5): a Control4 write that starts a sync and
-- lands makes the session's levels due (its origin guard.origin_of's); one
-- that stops a sync and lands is the off edge where the wiring has no other
-- (the levels decide). A start folded into a cure's start counts when that
-- start lands; the guard's own resume is no Control4 start.
local function driver_tag(tag)
	return mod.guard.origin_of(tag) == "driver" and not (tag.kind == "cure" and tag.plan == true)
end

local function alone_of(tag)
	return type(tag) == "table" and (tag.kind == "keep_awake" or (tag.kind == "cure" and tag.step == "wake")
		or (tag.kind == "programming" and tag.write == "wake"))
end

-- Control4's last word for the box (8.4), beside st.own_start.
local function last_word(fields)
	if starts_sync(fields) and not stops_sync(fields) then
		st.c4_word = "start"
	elseif stops_sync(fields) then
		st.c4_word = "stop"
	end
end

-- The writer's callback `cb`, wrapped so a landing tells the levels (L 3.2,
-- 3.4): a start that does not stop, or a stop.
local function levels_landing(fields, tag, cb)
	local starts = starts_sync(fields) and not stops_sync(fields)
	local stops = stops_sync(fields)
	if not (starts or stops) then
		return cb
	end
	return function(t, ok, model, why, detail)
		if ok == true then
			if starts then
				try(m.levels, "started", mod.guard.origin_of(tag))
			else
				-- #613 (5.8b): where a Control4 stop is the room's off edge
				-- (a second output with no room), the bridge hears it first.
				try(m.triggers, "room", "off", "stop")
				try(m.levels, "room_off", "stop")
				route.room_said()
			end
		end
		if type(cb) == "function" then
			return cb(t, ok, model, why, detail)
		end
	end
end

function tko.set(q, fields, tag, cb, opts)
	local driver = driver_tag(tag)
	if opts == nil and alone_of(tag) then
		opts = { alone = true }
	end
	if driver then
		return q:set(fields, tag, cb or q.on_done, opts)
	end
	if st.take and st.take.phase ~= "retrying" then
		tko.cancel(st.take, "superseded")
	end
	local guarded = type(fields) == "table" and not (type(tag) == "table" and tag.kind == "guard")
	local original = cb or q.on_done
	if guarded and route.cure_window()
		and try(m.seat, "fold", fields, tag, levels_landing(fields, tag, original)) == true then
		last_word(fields)
		if starts_sync(fields) and not stops_sync(fields) then
			st.own_start = true
		end
		log.info("a Control4 write folded into the cure's start")
		return true
	end
	if guarded then
		-- 4.3: a Control4 write that wakes the box (a wake, a start) carries
		-- its own wake, so keep-awake's, not yet out, is cancelled; any other
		-- write (a level, a stop, an input) waits behind it (AR2), and Room
		-- Off still leaves the box awake (AD1).
		if fields.hdmiActive == true or (starts_sync(fields) and not stops_sync(fields)) then
			route.cancel_unsent("keep_awake", "superseded")
		end
		-- 8.2: a Control4 write that names an input is Control4's selection
		-- (Director's SET_INPUT, a start, programming): it ends the seat's
		-- fight hold. The seat's own resume says so itself (no Control4 one).
		if fields.hdmiSource ~= nil then
			try(m.seat, "selected", fields.hdmiSource)
		end
		last_word(fields)
		if starts_sync(fields) and not stops_sync(fields) then
			st.own_start = true
		elseif stops_sync(fields) or fields.hdmiSource ~= nil then
			st.own_start = nil
		end
		route.guard_call("written", fields, tag)
		local writer = levels_landing(fields, tag, original)
		original = function(t, ok, model, why, detail)
			route.guard_call("landed", fields, tag, ok, why)
			if type(writer) == "function" then
				return writer(t, ok, model, why, detail)
			end
		end
	end
	local queued, why = q:set(fields, tag, function(t, ok, model, reason, detail)
		if ok ~= true and reason == "busy" and guarded and starts_sync(fields) then
			return tko.busy(fields, t, original, model, detail)
		end
		if type(original) == "function" then
			return original(t, ok, model, reason, detail)
		end
	end, opts)
	if queued == false and guarded then
		route.guard_call("refused", fields, tag)
	end
	return queued, why
end

-- A writer's callback, once (a retry that lands after the take-over was
-- ended answers nobody), under pcall.
local function answer(t, ok, model, why, detail)
	local cb = t.cb
	t.cb = nil
	if type(cb) == "function" then
		local fine, err = pcall(cb, t.tag, ok, model, why, detail)
		if not fine then
			log.warn("take-over: a writer's callback failed: %s", tostring(err))
		end
	end
end

-- The area a write syncs to: its own hueTarget, else the box's.
local function area_label(id)
	for _, a in ipairs(st.model and type(st.model.areas) == "table" and st.model.areas or {}) do
		if a.id == id and a.name then
			return https.peer_text(a.name, 64)
		end
	end
	return "the box's entertainment area"
end

function tko.busy(fields, tag, cb, model, detail)
	local t = { fields = fields, tag = tag, cb = cb }
	model = model or st.model or {}
	t.area = fields.hueTarget or model.area
	if st.take and st.take.area == t.area and st.take.phase ~= "retrying" then
		-- A second sync start busy on the same area while the bridge is asked:
		-- the later one is what the box is to do.
		answer(st.take, false, model, "superseded")
		st.take.fields, st.take.tag, st.take.cb = fields, tag, cb
		return
	end
	local _, bridge_id = link_ids()
	if not (t.area and st.bridge and m.link and m.link:stop_area(t.area, st.box_id, bridge_id)) then
		log.info("take-over: %s", K.TAKE_WORDS.no_bridge)
		return answer(t, false, model, "busy", detail)
	end
	tko.cancel(st.take, "superseded")
	t.phase = "asking"
	st.take = t
	log.info("take-over: the box is busy; the Hue Bridge is asked to stop the stream on %s (O12)", area_label(t.area))
	arm("take", K.TAKE_WAIT_MS, function()
		tko.finish(t, K.TAKE_WORDS.no_answer)
	end)
end

-- The take-over ends without a sync: Last Action says why (`words`), the
-- writer hears "cancelled".
function tko.finish(t, words)
	if st.take ~= t then
		return
	end
	st.take = nil
	disarm("take")
	last_action("Not syncing: " .. words)
	answer(t, false, st.model, "cancelled")
end

-- A newer write, a wiring change or Forget Pairing: the writer hears `why`.
function tko.cancel(t, why)
	t = t or st.take
	if not t or st.take ~= t then
		return
	end
	st.take = nil
	disarm("take")
	log.debug("take-over ended: %s", tostring(why))
	answer(t, false, st.model, why or "cancelled")
end

-- The bridge's STOPPED (link.lua's { area_id, ok, reason, by, detail }).
function tko.stopped(msg)
	local t = st.take
	if not (t and t.phase == "asking" and msg.area_id == t.area) then
		return log.debug("STOPPED for %s: no take-over asked it", tostring(msg.area_id))
	end
	if msg.ok then
		t.phase = "waiting"
		log.info("take-over: the Hue Bridge stopped the stream on %s", area_label(t.area))
		arm("take", K.TAKE_RETRY_MS, tko.retry)
		if trusted() and not st.trouble then
			m.poller:soon("take-over")
		end
		return
	end
	local words
	if msg.reason == "another_box" then
		st.peer = { area = t.area, by = msg.by or "another sync box" }
		words = string.format(K.TAKE_WORDS.another_box, st.peer.by, area_label(t.area))
	elseif msg.reason == "no_area" then
		words = string.format(K.TAKE_WORDS.no_area, area_label(t.area))
	else
		words = K.TAKE_WORDS[msg.reason] or K.TAKE_WORDS.failed
		if msg.detail and msg.reason == "failed" then
			words = words .. " (" .. msg.detail .. ")"
		end
	end
	tko.finish(t, words)
end

-- The write again, once.
function tko.retry()
	local t = st.take
	if not (t and t.phase == "waiting") then
		return
	end
	t.phase = "retrying"
	disarm("take")
	local ok, err = pcall(m.queue.set, m.queue, t.fields, t.tag, function(_, fine, model, why, detail)
		if st.take ~= t then
			return answer(t, fine, model, why, detail) -- ended meanwhile: its writer has heard already
		end
		st.take = nil
		if fine == true then
			st.taken_over = t -- Sync Taken Over after the read's variables (prg.on_read)
			answer(t, true, model, why, detail)
			last_action(string.format("Sync taken over: %s took %s over from another app's sync", paired_label(),
				area_label(t.area)))
		elseif why == "busy" then
			tko.finish_retry(t, model)
		else
			answer(t, fine, model, why, detail)
		end
	end)
	if not ok then
		st.take = nil
		log.warn("take-over: the write could not go again: %s", tostring(err))
		answer(t, false, st.model, "not sent", tostring(err))
	end
end

function tko.finish_retry(t, model)
	last_action("Not syncing: " .. K.TAKE_WORDS.again)
	answer(t, false, model, "cancelled")
end

-- Every read: a box no longer busy after the bridge's STOPPED gets the write
-- at once; another box of this project that no longer streams is no peer.
function tko.on_read(model)
	local state = type(model.bridge) == "table" and model.bridge.state or nil
	if st.take and st.take.phase == "waiting" and state ~= "busy" then
		tko.retry()
	end
	if st.peer and state ~= "busy" then
		st.peer = nil
	end
end

-- Follow Room's guard (follow.lua's peer_syncing): the other box's name
-- while it streams to this box's area (W10).
function tko.peer_syncing()
	local area = st.model and st.model.area
	return st.peer and st.peer.area == area and st.peer.by or nil
end

-- The offers, the area and the name (S4 §1.4, §1.5, §1.7; §5) ------------------------------
-- syncbox/offers.lua (the box's own input switching and CEC behaviours),
-- syncbox/areas.lua (Entertainment Area) and syncbox/names.lua (the box's
-- name both ways): each sees every good read and writes only on a click or
-- by the rules its header gives.

function ofr.build(timer)
	local persist_get = function(name) return C4:PersistGetValue(name) end
	local persist_set = function(name, value) return C4:PersistSetValue(name, value) end
	local persist_delete = function(name) return C4:PersistDeleteValue(name) end
	m.offers = mod.offers.new({ client = m.client, poller = m.poller, now = now_ms, log = log,
		persist_get = persist_get, persist_set = persist_set, persist_delete = persist_delete,
		-- #586 (R 7.4, 8): Resume Sync Now while the guard offers it.
		resume_offer = function() return st.paired and route.guard_status().offer or nil end,
		resume = route.resume_click,
		-- #602 (A 4.6, 16.2): the sink watch's choice; no wiring PUT while
		-- the box's own settings are on their way (4.9). The cure's click and
		-- the cure watch's choice of 2026-12-04 are withdrawn (AD13): the Fix
		-- Sync Picture action runs the repair (A 7.7).
		sink_offer = function() return route.awake_status().offer ~= nil end,
		sink_clear = function()
			try(m.awake, "reset", "sink_latch")
			return true
		end,
		behavior_busy = function() return m.own ~= nil and m.own.busy == true end,
	})
	-- #602 (A 4.9): the box's own automations, kept off by the driver. Its
	-- PUT waits while a Control4 write waits, a take-over runs, the wiring
	-- offer's PUT is out, a firmware action runs or a cure's window is open
	-- (the client serves one request at a time: a settings PUT between the
	-- cure's sleep and wake would lengthen the sleep, 7.4); on a second
	-- output with Follow Room None the box keeps its own auto-sync (N4).
	m.own = mod.own.new({ client = m.client, now = now_ms, log = log,
		persist_get = persist_get, persist_set = persist_set, persist_delete = persist_delete,
		box_id = function() return st.paired and st.box_id or nil end,
		gated = function()
			return route.c4_pending() or st.take ~= nil or (m.offers ~= nil and m.offers.busy == true)
				or route.firmware_gated() or route.cure_window() ~= nil
		end,
		autosync_own = function() return route.wiring() == "second_output" and st.followed == nil end,
		name = function() return route.box_name() end,
		notify = ofr.own_said,
	})
	m.areas = mod.areas.new({ queue = m.tq, log = log, persist_get = persist_get, persist_set = persist_set })
	-- The device's Composer name is the AV switch proxy's: Composer renames
	-- the proxy [verified: API 32_serial_network_device/_6-GetDeviceDisplayName.md;
	-- API 22_miscellaneous/_32-RenameDevice.md: the proxy's id, never from
	-- OnDriverInit; docs/simplify-research-names-sync.md §3.1].
	m.names = mod.names.new({ client = m.client, poller = m.poller, timer = timer, now = now_ms, log = log,
		persist_get = persist_get, persist_set = persist_set, last_action = ofr.names_said,
		display_name = function()
			local id = route.proxy_id()
			local ok, name = pcall(C4.GetDeviceDisplayName, C4, id)
			return id and ok and type(name) == "string" and name or nil
		end,
		rename_device = function(name)
			local id = route.proxy_id()
			if id then
				C4:RenameDevice(id, name)
			end
		end,
	})
end

-- What names.lua says: in Last Action, but for its first look (names that
-- differ at the first read after pairing or after this build's install),
-- which no person's act caused: Status carries it as Attention, so Pair
-- Sync Box's own result stays in Last Action (S2 §4).
function ofr.names_said(words)
	local held = m.names and call(m.names, "held")
	if type(held) == "table" and held.held == "first" then
		return log.info("%s", words)
	end
	last_action(words)
end

-- Control4 routes through the box in line and behind a receiver; on a
-- receiver's second output it does not (design 5.8). Attention follows it.
function ofr.check_routed()
	local routed = st.paired and route.wiring() ~= "second_output" or false
	if routed ~= st.routed then
		st.routed = routed
		refresh_box_rows()
		ofr.attention()
	end
end

-- The Input Switching row (S4 §7; #602 A 4.9, contracts C1.4): the box's
-- own settings as syncbox/own.lua keeps them ("Kept off by Control4",
-- naming a key the box refused); before it is built, the state's text.
function ofr.switching_row(fallback)
	local own_row = try(m.own, "row")
	return type(own_row) == "string" and own_row ~= "" and own_row or fallback
end

-- What syncbox/own.lua tells the driver (A 4.9, 4.10): its Last Action
-- lines, its row and its Attention, and a settings PUT that landed (the
-- read a second later, 4.8).
function ofr.own_said(what, words)
	if st.destroyed or not st.late then
		return
	end
	if what == "say" then
		last_action(words)
	elseif what == "wrote" then
		if trusted() and not st.trouble then
			m.poller:soon("command")
		end
	else -- "row", "attention"
		refresh_box_rows()
		ofr.attention()
		refresh_status()
	end
end

-- What waits for a person (the box's own settings that something keeps
-- turning on or the box refuses, the names' click, the guard's give-up,
-- the seat's and keep-awake's): the box driver has no Attention row of its
-- own, so Status ends with it (the box's own settings in short: their whole
-- text is Input Switching's), and the log has it once when it starts. Last
-- Action stays the actions' and the outcomes'.
function ofr.attention_parts(short)
	local parts = {}
	local own_att = try(m.own, "attention")
	if own_att then
		parts[#parts + 1] = short and "the box's own settings (see Input Switching)" or own_att
	end
	-- #586 (R 7.4): the Resume Guard gave up on a sync that keeps dropping,
	-- or the box refused its start, until the offer ends. #602: the seat's
	-- (a give-up, a fight, a refused input, a music start at risk) and
	-- keep-awake's (the back-off, the sink watch).
	for _, t in ipairs({ m.names and call(m.names, "attention") or false, route.guard_status().attention or false,
		route.seat_status().attention or false, route.awake_status().attention or false }) do
		if t then
			parts[#parts + 1] = t
		end
	end
	-- #609 (3.5): offers and held modes, from the last pass's cache (no
	-- request); several connections on the second output. #613 (2.9): a bound
	-- wall sensor that gives no verdict. Short forms in Status, long in the log.
	for _, t in ipairs({ try(m.sources, "attention", nil, short ~= false) or false,
		try(m.follow, "connection_hint", short) or false, try(m.ambient, "attention", short ~= false) or false }) do
		if t then
			parts[#parts + 1] = t
		end
	end
	return parts
end

function ofr.attention_text()
	local texts = ofr.attention_parts(false)
	return #texts > 0 and table.concat(texts, "; ") or nil
end

function ofr.attention_note()
	local parts = ofr.attention_parts(true)
	return #parts > 0 and ("Attention: " .. table.concat(parts, "; ")) or nil
end

function ofr.attention()
	local attention = ofr.attention_text()
	if attention and attention ~= st.attention then
		log.warn("Attention: %s", attention)
	end
	st.attention = attention
end

-- The Entertainment Area drop-down: the box's areas by name, those whose
-- lamps sit in this device's room first (the bridge's CONFIGURE says which:
-- design 6.1, offered first, never chosen), and the box's area now; sent
-- when it changed (as Follow Room's).
function ofr.area_list()
	if not (st.late and m.areas) then
		return
	end
	local first = {}
	local ok_room, room = pcall(C4.GetDeviceDisplayName, C4, fr.own_room())
	for _, a in ipairs(st.bridge_areas or {}) do
		for _, name in ipairs(type(a.rooms) == "table" and a.rooms or {}) do
			if ok_room and name == room then
				first[a.id] = true
			end
		end
	end
	local ok, items, value = pcall(m.areas.items, m.areas, first)
	if not ok or type(items) ~= "table" then
		return log.warn("Entertainment Area: the list could not be built: %s", tostring(items))
	end
	local joined = table.concat(items, ",")
	value = tostring(value or "")
	if joined .. "\n" .. value == st.area_sent then
		return
	end
	st.area_sent = joined .. "\n" .. value
	pcall(C4.UpdatePropertyList, C4, K.ENTERTAINMENT_AREA, joined, value)
	rows[K.ENTERTAINMENT_AREA] = value
	prop(K.ENTERTAINMENT_AREA, value)
end

-- A pick in Entertainment Area: one hueTarget write (areas.lua), its outcome
-- in Last Action. Late init's replay of the row changes nothing.
dispatch.properties["Entertainment_Area"] = function(value)
	if not (st.late and m.areas) then
		return
	end
	value = text(value) or ""
	if value == rows[K.ENTERTAINMENT_AREA] then
		return
	end
	if not st.paired then
		st.area_sent = nil
		ofr.area_list()
		return last_action("Entertainment Area: not paired; run Pair Sync Box first")
	end
	local ok, why = m.areas:choose(value, function(_, words)
		last_action(words)
		st.area_sent = nil
		ofr.area_list()
	end)
	if not ok then
		st.area_sent = nil
		ofr.area_list()
		last_action(tostring(why or "Entertainment Area: not set"))
	end
end

-- What Status adds about the area while it is not a usable one (gone in
-- Hue, invalid, none chosen): areas.lua's words; nil otherwise.
function ofr.area_note()
	if not (st.paired and m.areas and st.model) then
		return nil
	end
	local ok, a = pcall(m.areas.status, m.areas)
	if ok and type(a) == "table" and (a.how == "gone" or a.how == "invalid" or a.how == "none") then
		return a.text
	end
	return nil
end

-- Programming's view of the areas (programming.lua's `areas`): C1.6's Area
-- is a DYNAMIC_LIST of the box's area names (GetCommandParamList), so a
-- value is a name; areas.lua resolves ids (it follows the re-points of a
-- gone area). A name one of the box's areas has now resolves to its id; any
-- other value goes to areas.lua as it is (an id from an older line).
ofr.programming_areas = {}

function ofr.programming_areas.names()
	local out, seen = {}, {}
	for _, a in ipairs(st.model and type(st.model.areas) == "table" and st.model.areas or {}) do
		if a.name and not seen[a.name] then
			seen[a.name] = true
			out[#out + 1] = a.name
		end
	end
	return out
end

function ofr.programming_areas.resolve(_, value)
	if not m.areas then
		return nil, "the areas are not read yet"
	end
	local found
	for _, a in ipairs(st.model and type(st.model.areas) == "table" and st.model.areas or {}) do
		if a.name == value then
			if found then
				return nil, string.format("two entertainment areas are named %s; rename one in the Hue app",
					https.peer_text(tostring(value), 64))
			end
			found = a.id
		end
	end
	return m.areas:resolve(found or value)
end

function ofr.on_read(model)
	call(m.offers, "observe", model)
	local said = call(m.areas, "observe", model)
	if said then
		last_action(said)
	end
	call(m.names, "observe", model)
	ofr.check_routed()
	ofr.attention()
	ofr.area_list()
end

-- Sync Box Settings (C1.5; design 5.4, 5.8): offers.lua's choices, then
-- names.lua's while the names wait for a click; one write at most, its
-- outcome in Last Action.
function ofr.settings(params)
	local value = text(params.What)
	if not st.paired then
		return last_action("Sync Box Settings: not paired; run Pair Sync Box first")
	end
	if not value then
		return last_action(m.offers:hint())
	end
	local function done(_, words)
		last_action(words)
		refresh_box_rows()
		ofr.attention()
	end
	if m.offers:choose(value, done) or m.names:choose(value, done) then
		return
	end
	last_action("Sync Box Settings: that choice is not offered any more; open the What list again")
end

-- The What picker [verified: FUND 12.3_custom_select_implementation/
-- _2-CUSTOMSELECTLIST.md]: offers.lua's choices with what each does now,
-- then names.lua's.
function SyncBoxSettingsList()
	if not (st.late and m.offers) then
		return { { text = "(not ready yet; open the list again)", value = "" } }
	end
	local list = {}
	for _, module in ipairs({ m.offers, m.names }) do
		local ok, items = pcall(module.choices, module)
		if ok and type(items) == "table" then
			for _, item in ipairs(items) do
				list[#list + 1] = item
			end
		elseif not ok then
			log.warn("the Sync Box Settings list could not be built: %s", tostring(items))
		end
	end
	if #list == 0 then
		list[1] = { text = "(nothing to offer; see the Lua output)", value = "" }
	end
	return list
end

-- A rename in Composer (OnItemNameChanged) and the 5-minute tick for one
-- whose event was missed (names.lua's on_composer_rename and check).
function ofr.renamed()
	call(m.names, "on_composer_rename")
end

function ofr.tick()
	arm("names", K.NAMES_TICK_MS, function()
		if st.paired then
			call(m.names, "check")
		end
		ofr.tick()
	end)
end

-- Late init: the icons and rows from what was kept, Control4's routing
-- looked up.
function prg.start()
	st.icons, st.take, st.taken_over, st.peer, st.attention = {}, nil, nil, nil, nil
	st.area_sent, st.routed = nil, false
	-- The coordinator's decision 4 (#586): SYNC_INTERRUPTED is never
	-- persisted, but Director keeps a variable's value across an Update
	-- Driver in place, and AddVariable leaves an existing one as it was. A
	-- "1" from before is stale (no hold survives a restart): set to "0" here,
	-- with no event, since SetVariable is not for OnDriverInit [verified: API
	-- 36_variable/_7-SetVariable.md; read through the Variables table, API
	-- 36_variable/_3-DriverWorksVariablesTable.md].
	-- #602 (A 5.4): SYNC_READY is volatile the same way; its first value
	-- after the start is set at the first read, as a baseline.
	for _, name in ipairs({ "SYNC_INTERRUPTED", "SYNC_READY" }) do
		if type(Variables) == "table" and tostring(Variables[name]) == "1" then
			local ok, err = pcall(C4.SetVariable, C4, name, "0")
			log.info("%s from before the restart reset to 0%s", name, ok and "" or (": " .. tostring(err)))
		end
	end
	if st.paired then
		prg.icons(true) -- a box never paired has no state to show yet
	end
	ofr.check_routed()
	ofr.area_list()
	ofr.tick()
end

-- OnDriverDestroyed: no timer, no callback.
function prg.stop()
	st.take = nil
	for _, module in ipairs({ m.offers, m.names }) do
		pcall(call, module, "stop")
	end
end

-- The Resume Guard (#586; docs/syncbox-resync-design.md, "R") ----------------------------------
-- syncbox/guard.lua keeps one intent in memory, "Control4 wants sync on this
-- source", holds it quietly through an HDMI resync, starts sync again once
-- the signal is stable, and never fights a deliberate stop (R 3). It is
-- built in route.build. Every call reaches it under pcall: an error is
-- logged and the raw state stands (R 6.2). Its notifications (R 6.2) are
-- route.guard_notify's.

-- One guard entry point under pcall: its results, or nil (no guard, or it
-- raised).
function route.guard_call(method, ...)
	local g = m.guard
	if not (g and type(g[method]) == "function") then
		return nil
	end
	local ok, a, b = pcall(g[method], g, ...)
	if not ok then
		log.error("the Resume Guard's %s failed: %s", method, tostring(a))
		return nil
	end
	return a, b
end

-- Control4's view of `model` (the last read by default): while the guard
-- holds a resync, a copy that still syncs in the intent's mode; else the
-- model itself (R 7.1). Programming and the icons read it.
function route.view(model)
	model = model or st.model
	if type(model) ~= "table" then
		return model
	end
	local v = route.guard_call("view", model)
	v = type(v) == "table" and v or model
	-- #602 (A 7.5, 16.2): the seat module's view over the guard's: through a
	-- cure's window POWER on, the sync as it was and HDMI_INPUT at its input;
	-- through a re-seat HDMI_INPUT held.
	local s = try(m.seat, "view", v)
	return type(s) == "table" and s or v
end

-- g:status(), or an empty table.
function route.guard_status()
	local s = route.guard_call("status")
	return type(s) == "table" and s or {}
end

-- When Sync Ends By Itself in guard.lua's words (R 8).
function route.policy()
	return K.POLICY_OF[route.setting(K.POLICY)] or "evidence"
end

-- What Control4 plans for the box (R 3.5), asked at every read: the
-- wiring's own module says. Behind a receiver with no room followed at
-- all, av.lua cannot say (no room state, ever), so the plan is Control4's
-- own last sync start: "sync" while it stands, until a Control4 stop
-- (st.own_start, kept in tko.set; the coordinator's decision 1).
function route.wanted()
	local wiring = route.wiring()
	if wiring == "second_output" then
		return call(m.follow, "wanted")
	end
	if wiring == "behind_receiver" and not st.followed then
		if st.own_start then
			return "sync", K.OWN_START
		end
		return "none"
	end
	return call(m.av, "wanted")
end

-- What the guard tells the driver (R 6.2). Late callbacks of a destroyed
-- driver change nothing. #602 (A 8.2): a release line carries its reason
-- (`c`); the guard's input_changed line is left out (logged) when the seat
-- module puts the move back, whose own line says both (one line for the
-- pair).
function route.guard_notify(what, a, b, c)
	if st.destroyed or not st.late then
		return
	end
	if what == "say" and c == "input_changed" and route.seat_puts_back() then
		log.info("%s (the input goes back to Control4's)", tostring(a))
		if b then
			ofr.attention()
		end
		return refresh_status()
	end
	if what == "keeping" then
		-- To the bridge at once (R 7.5): at arming, and at a release at
		-- enqueue, before the box stops.
		st.keeping = a == true
		hello(false)
	elseif what == "view" then
		-- A timer of the guard's (HOLD_MS and the others fire with no read,
		-- R 3.3), or a write: what a read would do. Not in the middle of an
		-- AV command (route.received shows it after), and not while a start
		-- that replaced the intent is on its way: the next read shows the box
		-- as that start leaves it, so a new start during a hold (a SET_INPUT,
		-- Set Sync Mode) is no Sync Stopped and Started in between.
		if st.av_view then
			st.view_due = true
			return
		elseif route.guard_status().pending then
			return
		end
		if st.model then
			local ok, err = pcall(call, m.programming, "observe", route.view(), nil, "guard")
			if not ok then
				log.error("programming after the Resume Guard failed: %s", tostring(err))
			end
		end
		prg.icons()
		refresh()
	elseif what == "interruption" then
		local ok, err = pcall(call, m.programming, "interruption", a)
		if not ok then
			log.error("programming: the interruption %s failed: %s", tostring(a), tostring(err))
		end
	elseif what == "say" then
		last_action(a)
		if b then
			ofr.attention() -- the log's one warning; Status ends with it (V11)
		end
		refresh_status()
	end
end

-- #602: the driver's side of keep-awake, the seat and the box's own settings
-- (docs/syncbox-awake-design.md 16.2) ------------------------------------------------

-- The box's Composer name (the AV switch proxy's), for the modules' texts.
function route.box_name()
	local id = route.proxy_id()
	local ok, name = pcall(C4.GetDeviceDisplayName, C4, id)
	return id and ok and type(name) == "string" and name ~= "" and https.peer_text(name, 64) or nil
end

-- The seat's names: { box, room, source } (source left to the seat's words).
function route.seat_names()
	local room = st.followed_name
	if not room then
		local ok, name = pcall(C4.GetDeviceDisplayName, C4, fr.own_room())
		room = ok and type(name) == "string" and name ~= "" and https.peer_text(name, 64) or nil
	end
	return { box = route.box_name(), room = room }
end

-- A status table of the seat or keep-awake, or an empty one.
function route.seat_status()
	local s = try(m.seat, "status")
	return type(s) == "table" and s or {}
end

function route.awake_status()
	local s = try(m.awake, "status")
	return type(s) == "table" and s or {}
end

-- The seat's window while it is a cure's (A 7.6), else nil.
function route.cure_window()
	local w = try(m.seat, "window")
	return type(w) == "table" and w.kind == "cure" and w or nil
end

-- Status words: keep-awake's for a box asleep (being woken, held or gated,
-- 4.10), in place of the raw state's; the seat's after the sync text (a
-- sync with no picture, a cure, 6.4).
function route.awake_words(model)
	local t = route.awake_status().text
	if type(t) ~= "string" or t == "" or mod.awake.of(model) ~= false then
		return nil
	end
	return t
end

function route.seat_note()
	local t = route.seat_status().note
	return type(t) == "string" and t ~= "" and t or nil
end

-- Control4's session for the box (A 8.2, 8.4; B's av:session() or
-- follow:session()): behind a receiver with no room followed the plan is
-- Control4's own last sync start (the coordinator's decision 1, as
-- route.wanted).
function route.session()
	local s = route.wiring() == "second_output" and try(m.follow, "session") or try(m.av, "session")
	s = type(s) == "table" and s or { state = "unknown", plan = "unknown", room = "unknown" }
	if route.wiring() == "behind_receiver" and not st.followed and s.plan == "unknown" and st.own_start then
		s.plan = "sync"
	end
	return s
end

-- A selection Control4 made (programming's Select HDMI Input, Get Ready):
-- the put-back's target in av, follow and the seat (8.2).
function route.selected(n)
	try(m.av, "selected", n)
	try(m.follow, "selected", n)
	try(m.seat, "selected", n)
end

-- The queue's writes that are Control4's (any tag but the driver's own, A
-- 7.5, levels included since #603), waiting or in flight.
function route.c4_entries()
	local out = {}
	local entries = m.tq and type(m.tq.entries) == "table" and m.tq.entries or {}
	for _, e in ipairs(entries) do
		if type(e) == "table" and not driver_tag(e.tag) then
			out[#out + 1] = e
		end
	end
	return out
end

-- Their merged fields (the guard's gate 7, the start plan's input check).
function route.c4_target()
	local out = {}
	for _, e in ipairs(route.c4_entries()) do
		for k, v in pairs(type(e.fields) == "table" and e.fields or {}) do
			out[k] = v
		end
	end
	return out
end

-- A Control4 write waits (gate 4 of 4.5).
function route.c4_pending()
	return #route.c4_entries() > 0
end

-- A Control4 input write is queued or in flight (8.2).
function route.pending_input()
	return route.c4_target().hdmiSource ~= nil
end

-- Cancels the driver's own writes of `kind` that no PUT has carried yet:
-- true when it cancelled one; false when there was none, or when one is out
-- (the seat's sleep then needs its wake, 7.4 step 10; a keep-awake wake out
-- holds the Control4 write until the read after it, AR2).
function route.cancel_unsent(kind, why)
	local q = m.tq
	if not (q and type(q.entries) == "table") then
		return false
	end
	local found = false
	for _, e in ipairs(q.entries) do
		if type(e) == "table" and type(e.tag) == "table" and e.tag.kind == kind then
			if e.round ~= nil then
				return false
			end
			found = true
		end
	end
	if not found then
		return false
	end
	local n = try(q, "cancel_kind", kind, why or "cancelled")
	return (tonumber(n) or 0) > 0
end

-- The poller's one hurry, shared by the guard and the seat: the fastest
-- wins, and a through-failures wish holds while any owner has one.
function route.hurry_for(who, ms, through)
	st.hurries = st.hurries or {}
	st.hurries[who] = type(ms) == "number" and { ms = ms, through = through } or nil
	local best, thr
	for _, h in pairs(st.hurries) do
		if not best or h.ms < best then
			best = h.ms
		end
		if h.through then
			thr = (thr == true or h.through == true) and true or math.max(tonumber(thr) or 0, tonumber(h.through) or 0)
		end
	end
	local sig = tostring(best) .. "|" .. tostring(thr)
	if sig ~= st.hurry_sig and m.poller then
		st.hurry_sig = sig
		m.poller:hurry(best, thr)
	end
end

-- Gate 5 of 4.5 for the device action (amended 2026-12-04): a known
-- firmware action while it reads; any other value not "none" for
-- FIRMWARE_SETTLE_MS from its first read (poll.on_state feeds the clock),
-- then idle while the same value reads, so own's settings, the cure and
-- Ready are not held for good (keep-awake says it once on Attention).
function route.action_busy(action)
	if not st.action_gate then
		return mod.state.action_kind(action) ~= "idle"
	end
	return (st.action_gate:busy(action, now_ms()))
end

-- Gate 5 of 4.5: a firmware action, or a firmware or build change seen in
-- the last FIRMWARE_SETTLE_MS (poll.on_state).
function route.firmware_gated()
	local model = st.model
	if model and route.action_busy(model.action) then
		return true
	end
	return st.fw_changed_at ~= nil and now_ms() - st.fw_changed_at < mod.awake.C.FIRMWARE_SETTLE_MS
end

-- Gates 4 to 6 of 4.5 for a remedy (the seat's gated). #603 (L 3.8,
-- LC39): a remedy also waits while a levels write is in the queue (waiting,
-- out, or answered and waiting for its read), so no PUT carries both.
function route.remedy_gated()
	local model = st.model or {}
	return route.c4_pending() or route.levels_pending() or st.take ~= nil or route.firmware_gated()
		or model.overheating == true or model.undervolt == true
end

-- A levels write is in the queue (#603 L 3.8).
function route.levels_pending()
	local entries = m.tq and type(m.tq.entries) == "table" and m.tq.entries or {}
	for _, e in ipairs(entries) do
		if type(e) == "table" and type(e.tag) == "table" and e.tag.kind == mod.levels.KIND then
			return true
		end
	end
	return false
end

-- Gate 4 of L 3.2 (the levels' blocked): a take-over asking or waiting, a
-- seat window of any kind, a remedy running (the seat's curing or
-- reseating), the firmware gate (A 4.5 gate 5), overheating or undervolt
-- (gate 6). The levels then go at the first read after it ends (LC38).
function route.levels_blocked()
	local model = st.model or {}
	local seat_s = route.seat_status()
	local window = try(m.seat, "window")
	return st.take ~= nil or type(window) == "table" or seat_s.curing == true or seat_s.reseating == true
		or route.firmware_gated() or model.overheating == true or model.undervolt == true
end

-- Keep-awake's words (A 4.10): Last Action, Attention, Status.
function route.awake_notify(what, a, b)
	if st.destroyed or not st.late then
		return
	end
	if what == "say" then
		last_action(a)
		if b then
			ofr.attention()
		end
	end
	refresh_status()
end

-- The seat's words and its window (A 6.4, 7.5, 8.2, 8.4): "say" Last Action
-- and Attention, "status" the Status row, "view" the window opened or
-- closed, "adopt" the guard adopts a put-back.
function route.seat_notify(what, a, b)
	if st.destroyed or not st.late then
		return
	end
	if what == "say" then
		last_action(a)
		if b then
			ofr.attention()
		end
	elseif what == "view" then
		return route.window_changed()
	elseif what == "adopt" then
		route.guard_call("adopt", a, st.model)
	elseif what == "status" then
		ofr.attention()
	end
	refresh_status()
end

-- The seat's window opened or closed: the bridge hears keeping (7.6),
-- programming hears the view (7.5) unless an AV command is being handled
-- (route.received shows it after), and the cadence follows (4.8). Levels
-- due inside the window go at the first read after it (#603 L 3.2, LC38).
function route.window_changed()
	hello(false)
	if st.av_view then
		st.view_due = true
	elseif st.model then
		local ok, err = pcall(call, m.programming, "observe", route.view(), nil, "seat")
		if not ok then
			log.error("programming after the picture repair failed: %s", tostring(err))
		end
		prg.icons()
	end
	route.set_idle()
	refresh()
end

-- 8.2's "one line for the pair": the seat module will put the box back on
-- Control4's input, by its own tests (a session or R4's rest, a target the
-- box is not on, no Control4 input on its way, past the baseline, no fight
-- hold, a box with more than one input, a target it does not refuse); else
-- the guard's own line is said.
function route.seat_puts_back()
	return st.model ~= nil and try(m.seat, "puts_back", st.model) == true
end

-- av's and follow's deps.start_plan (A 5.2, 5.3): the seat module's. The
-- seat drops the hdmiSource of an input an asleep box already reads; a
-- Control4 write still queued that names another input is newer than that
-- read, so the start keeps its own selection, which supersedes it.
function route.start_plan(fields, model, tag, cb)
	if not m.seat or type(fields) ~= "table" then
		return fields
	end
	local ok, out, after = pcall(m.seat.start_plan, m.seat, fields, model, tag, cb)
	if not ok or type(out) ~= "table" then
		log.warn("the start's plan failed: %s", tostring(out))
		return fields
	end
	if fields.hdmiSource ~= nil and out.hdmiSource == nil and after ~= "seat" then
		local queued = route.c4_target().hdmiSource
		if queued ~= nil and tostring(queued) ~= tostring(fields.hdmiSource) then
			out.hdmiSource = fields.hdmiSource
		end
	end
	return out, after
end

-- Get Ready (A 5.4; programming's deps.get_ready): the wake alone where the
-- box sleeps (AR2), then Control4's input where the wiring names one (8.1;
-- the queue holds it until the read after the wake), a Control4 selection
-- (8.2; SR4 follows where seat.SEAT_AT_REST is on); no sync starts.
-- Programming tells keep-awake of the start-type intent after it.
-- -> ok, text (said at once); done(ok, text) once when the writes ended.
function route.get_ready(done)
	if not (st.paired and m.tq) then
		return false, "Not made ready: not paired; run Pair Sync Box first"
	end
	local model = st.model or {}
	local s = route.session()
	local n = route.wiring() ~= "in_line" and s.target or nil
	local left, failed = 0, nil
	local function ended(_, ok, _, why)
		left = left - 1
		if ok ~= true and why ~= "superseded" then
			failed = failed or tostring(why or "not landed")
		end
		if left == 0 and type(done) == "function" then
			done(failed == nil, failed and ("Not made ready: the box did not answer as expected (" .. failed .. ")")
				or nil)
		end
	end
	local tag = { kind = "programming", command = "Get Ready" }
	if mod.awake.of(model) ~= true then
		left = left + 1
		tag.write = "wake"
		if m.tq:set({ hdmiActive = true }, tag, ended) == false then
			left = left - 1
		end
	end
	if n then
		route.selected(n)
		if model.input ~= n then
			left = left + 1
			if m.tq:set({ hdmiSource = "input" .. n }, { kind = "programming", command = "Get Ready", write = "input" },
				ended) == false then
				left = left - 1
			end
		end
	end
	return true, n and string.format("Getting the sync box ready on HDMI %d", n) or "Getting the sync box ready"
end

-- Fix Sync Picture (AD13, A 7.7; programming's deps.fix_picture): the
-- Composer action and the programming command alike, one run of the seat
-- module's sequence (the re-seat, then the cure if there is still no
-- picture) now, with no verdict needed. What only the driver knows is
-- refused here (not paired, the box not answering); the seat refuses the
-- rest (a repair running, the guard holding, a firmware action, no wired
-- input). A Control4 start-type intent: programming tells keep-awake after
-- it (4.6), and on a syncing box Control4's last word becomes "start", so
-- the plan stop leaves the sync it repairs alone (8.4).
-- -> ok, text (said at once); done(ok, text) once when the run ends.
function route.fix_picture(done)
	if not st.paired then
		return false, "the box is not paired; run Pair Sync Box first"
	elseif not (m.seat and trusted()) or st.trouble or st.offline_since then
		return false, "the box is not ready (" .. status_text() .. ")"
	end
	local view = route.view()
	local ok, began, words = pcall(m.seat.remedy_now, m.seat, nil, done)
	if not ok then
		log.error("Fix Sync Picture failed: %s", tostring(began))
		return false, "an error; see the Lua output"
	elseif began ~= true then
		return false, words
	end
	if type(view) == "table" and view.syncing == true then
		st.c4_word = "start"
	end
	return true, words
end

-- The Sync row while the guard holds a classified resync: the raw state,
-- then its words (R 7.3: "Off (passthrough); paused: HDMI changed on HDMI 1,
-- resuming").
function route.sync_row(raw)
	local words = route.guard_status().sync_text
	if type(words) ~= "string" then
		return raw
	end
	return https.peer_text(raw .. "; " .. (words:gsub("^%u", string.lower)), https.TEXT_ROW)
end

-- What Status adds while the guard holds or waits (R 3.5, 7.3): "sync
-- paused by an HDMI change; resuming", the pause and the words of the gate
-- a resume waits for ("sync paused by an HDMI change; waiting for the
-- signal on HDMI 1"), and those words alone once the hold ran out.
function route.guard_note()
	local s = route.guard_status()
	if type(s.status_text) ~= "string" then
		return nil
	end
	local words = s.status_text:gsub("^%u", string.lower)
	if s.state == mod.guard.HOLDING and s.blocking ~= nil and s.blocking == s.status_text then
		return (s.cause == "unexplained" and "sync paused" or "sync paused by an HDMI change") .. "; " .. words
	end
	return words
end

-- Sync Interruptions (R 7.3): the episodes of the last 24 hours (in memory:
-- a restart starts the count again), "Not kept" while the box syncs with no
-- intent of Control4's, "Off" under Leave it.
function route.interruptions_row()
	if not m.guard then
		return
	end
	if not st.paired then
		return row(K.INTERRUPTIONS, "")
	end
	local words
	if route.policy() == "off" then
		words = "Off (" .. K.POLICY .. ": Leave it)"
	else
		local s = route.guard_status()
		local n = num.int(s.interruptions_24h, 0) or 0
		words = "none"
		if n > 0 then
			words = string.format("%d in the last 24 h", n)
			local last = type(s.last) == "table" and s.last or nil
			if last then
				words = words .. string.format("; last %s, %d s, %s", clock(last.at), num.int(last.secs, 0) or 0,
					K.OUTCOME_WORDS[last.outcome] or (tostring(last.outcome):gsub("_", " ")))
			end
		end
		if st.model and st.model.syncing == true and not s.kept then
			words = "Not kept: Control4 has not started this sync" .. (n > 0 and ("; " .. words) or "")
		end
	end
	row(K.INTERRUPTIONS, https.peer_text(words, https.TEXT_ROW))
end

-- Resume Sync Now (R 3.6, 7.4, 8; offers.lua's resume): the guard checks a
-- plan exists, then the wiring's own start goes, an ordinary start (the
-- take-over may serve it) that arms the guard when it lands. -> ok, the
-- text for Last Action.
function route.resume_click()
	local ok, why = route.guard_call("click")
	if not ok then
		return false, "Resume Sync Now: not started (" .. tostring(why or "the Resume Guard is not running") .. ")"
	end
	local wiring = route.wiring()
	local fine, err
	if wiring == "second_output" then
		fine, err = call(m.follow, "resume_now")
	elseif wiring == "behind_receiver" and not st.followed then
		-- Decision 1: the plan is Control4's own last start; it goes again as
		-- Start Sync sends it.
		fine, err = call(m.programming, "command", "Start Sync", {})
	else
		fine, err = call(m.av, "resume_now")
	end
	if not fine then
		return false, "Resume Sync Now: not started (" .. tostring(err or "nothing was queued") .. ")"
	end
	return true, "Resume Sync Now: starting sync again"
end

-- The poller's callbacks (S2 §3.6) -------------------------------------------------------

local poll = {}

-- A good read: the model, the rows, the hello when the box's bridge or
-- area changed (C5), and the firmware in the log when it changed (EC B14).
function poll.on_state(model, changes)
	if st.destroyed or type(model) ~= "table" then
		return
	end
	local before = st.model
	st.model, st.away_since = model, nil
	-- A good read ends an outage whoever noticed it (the poller, or the
	-- identity checks before it ran).
	set_online()
	if st.trouble and st.trouble.kind == "refused" then
		st.trouble, st.refused_step = nil, 0
		disarm("refused")
		log.info("the box accepts the registration again")
	end
	if before and before.firmware ~= model.firmware then
		log.info("%s firmware %s to %s", paired_label(), tostring(before.firmware), tostring(model.firmware))
	end
	-- #602 gate 5 (A 4.5): a firmware or build change holds the driver's own
	-- writes for FIRMWARE_SETTLE_MS (route.firmware_gated).
	if before and (before.firmware ~= model.firmware or before.build ~= model.build) then
		st.fw_changed_at = now_ms()
	end
	-- Gate 5's device action (A 4.5, amended 2026-12-04): its clock, before
	-- anything reads route.action_busy for this read.
	st.action_gate = st.action_gate or mod.state.action_gate(mod.awake.C.FIRMWARE_SETTLE_MS)
	st.action_gate:see(model.action, now_ms())
	if log.enabled("debug") and type(changes) == "table" and #changes > 0 then
		log.debug("state: %s changed", table.concat(changes, ", "))
	end
	hello(false)
	-- Stage 3: the queue's writes, the proxy's confirmations, the wiring.
	local ok, err = pcall(route.on_read, model)
	if not ok then
		log.error("routing after a read failed: %s", tostring(err))
	end
	-- Stage 4: the variables and their events, the take-over, the offers,
	-- the area and the name.
	ok, err = pcall(prg.on_read, model, before)
	if not ok then
		log.error("programming after a read failed: %s", tostring(err))
	end
	refresh()
end

-- #602 (A 4.4, 4.7): a read that brought no state. Keep-awake counts a
-- silence from these only; the driver counts it too, for the seat's
-- contact at the next good read (route.silence_ended).
function poll.on_failed()
	if st.destroyed then
		return
	end
	st.fails = (st.fails or 0) + 1
	st.fail_first_at = st.fail_first_at or now_ms()
	try(m.awake, "failed")
end

function poll.on_offline(since_ms)
	if st.destroyed then
		return
	end
	-- #586 (R 3.7, 10, S15): the intent does not outlive the five-minute rule;
	-- #602: nor does a remedy (keep-awake's silence rule covers the rest).
	route.guard_call("reset", "offline")
	try(m.seat, "reset", "offline")
	set_offline(num.finite(since_ms) or now_ms())
	refresh()
	search("the box does not answer")
end

function poll.on_online()
	if st.destroyed then
		return
	end
	st.away_since = nil
	set_online()
	refresh()
	-- W23: what the followed room asked for while the box was away is
	-- applied once now if the box differs, never the missed sequence.
	local ok, err = pcall(call, m.follow, "contact")
	if not ok then
		log.error("Follow Room after the outage failed: %s", tostring(err))
	end
end

-- EC B5: the box refuses the token (401 or 403). The poller stopped; the
-- token stays (a restore or the Hue Sync app may bring it back); the box is
-- asked again after 5 and 15 minutes and an hour, then every hour: each ask
-- is the poller started again, whose next refusal arms the next ask and
-- whose first good read ends it (poll.on_state).
local function arm_refused()
	st.refused_step = st.refused_step + 1
	local ms = K.REFUSED_MS[st.refused_step] or K.REFUSED_MS[#K.REFUSED_MS]
	arm("refused", ms, function()
		if st.paired and trusted() and st.trouble and st.trouble.kind == "refused" then
			log.info("asking the box again whether it accepts the registration")
			start_polling()
		end
	end)
end

local function refused(status)
	if not (st.trouble and st.trouble.kind == "refused") then
		st.trouble, st.refused_step = { kind = "refused", since = now_ms(), status = status }, 0
		last_action(string.format("%s at %s refuses this pairing (HTTP %s): hold its button for 3 seconds, then run "
			.. "Pair Sync Box", paired_label(), tostring(st.address), tostring(status)))
	end
	if not st.timers.refused then
		arm_refused()
	end
	refresh()
end

-- A refusal is believed only from the proven box: the identity is checked
-- again first (R5 §3.4; the bridge's #490 N-6), and another device there is
-- EC B12, not a forgotten registration.
function poll.on_refused(status)
	if st.destroyed then
		return
	end
	m.poller:stop()
	-- #586 (R 3.7, S16): no resume with a refused token; the reads stopped.
	-- #602: no remedy and no wake either (EC B5).
	route.guard_call("reset", "refused")
	try(m.seat, "reset", "refused")
	try(m.awake, "reset", "refused")
	if not (st.paired and st.address) then
		return
	end
	local address = st.address
	m.identity:check(address, st.box_id, function(result)
		if st.destroyed or address ~= st.address or not st.paired then
			return
		end
		if type(result) == "table" and result.ok then
			refused(status)
		else
			identity_failed(type(result) == "table" and result or { reason = "inconclusive" })
			refresh()
		end
	end)
end

-- Pairing (S2 §4) ------------------------------------------------------------------

-- A pairing or check that failed, in words (S2 §3.4, §4 step 3).
local function failure_words(result, address)
	local reason = tostring(result.reason or "unknown")
	local detail = result.text or result.detail
	local id = type(result.device) == "table" and result.device.id or nil
	local words = {
		timeout = string.format("the button on the sync box at %s was not held within 2 minutes; run Pair Sync Box "
			.. "again", address),
		closed = "the pairing window was closed",
		refused = string.format("the sync box at %s refused the registration%s", address,
			detail and (" (" .. https.peer_text(detail, 120) .. ")") or ""),
		["identity:unreachable"] = string.format("nothing answers at %s", address),
		["identity:not_a_box"] = string.format("%s is not a Hue sync box", address),
		["identity:camera"] = string.format("%s is a Hue Play Screen Sync camera, not an HDMI sync box", address),
		["identity:wrong_box"] = string.format("%s is %s, not the paired %s; Forget Pairing first to pair another box",
			address, id and box_label(id, model_code(result.device)) or "another box", short_id(st.box_id)),
		["identity:not_pinned"] = string.format("the TLS check at %s failed (the controller did not verify the box's "
			.. "certificate); nothing was sent", address),
		["identity:inconclusive"] = string.format("the TLS check at %s was inconclusive; try again", address),
	}
	return words[reason] or reason
end

-- The window's end, whatever ended it.
local function pairing_done(address, result)
	disarm("tick")
	if st.destroyed then
		return
	end
	result = type(result) == "table" and result or { ok = false, reason = "unknown" }
	if not result.ok then
		last_action("Not paired: " .. failure_words(result, address))
		-- A box paired before stays paired, its client and token untouched
		-- (syncbox/pairing.lua): its reads go on, or its checks start again.
		if st.paired then
			if trusted() and not st.trouble then
				start_polling()
			else
				start_checks()
			end
		end
		refresh()
		return
	end
	local creds = m.store:load()
	local d = type(result.device) == "table" and result.device or {}
	local was_id = st.box_id
	st.paired, st.box_id = true, creds.box_id or d.id
	st.address = result.address or creds.address or address
	st.device, st.model, st.trouble = d, nil, nil
	st.away_since, st.refused_step = nil, 0
	set_online()
	disarm("refused")
	disarm("recheck")
	-- #602: a new pairing starts the box's own settings, keep-awake and the
	-- seat afresh (their records are keyed by the box id: another box's
	-- never applies, AC16, AC29); #603 (L 3.7, LC32): the levels' record too,
	-- but only for another box: the same box paired again (a new token) keeps
	-- its room session, whose followed room sends no new baseline.
	try(m.own, "reset", "paired")
	try(m.awake, "reset", "box")
	try(m.seat, "reset", "box")
	if was_id == nil or was_id ~= st.box_id then
		try(m.levels, "reset", "box")
	end
	m.link:reset()
	start_polling()
	-- #602 A 3.3: a new pairing never had At Room Off's power save to report.
	st.rest_awake_done = true
	pcall(C4.PersistSetValue, C4, K.REST_AWAKE_KEY, 1)
	last_action(string.format("Paired with %s at %s", box_label(st.box_id, model_code(d)), st.address))
	hello(true)
	refresh()
end

-- Status counts down every TICK_MS while the window is open.
local function tick()
	refresh_status()
	if m.pairing and m.pairing:is_open() then
		arm("tick", K.TICK_MS, tick)
	end
end

local function open_window(address)
	m.poller:stop()
	disarm("recheck")
	last_action(string.format("Hold the button on the sync box for 3 seconds (%d:%02d left)",
		math.floor(K.WINDOW_S / 60), K.WINDOW_S % 60))
	m.pairing:open(address, function(result)
		pairing_done(address, result)
	end)
	if m.pairing:is_open() then
		arm("tick", K.TICK_MS, tick)
	end
	refresh_status()
end

-- The Box picker (SyncBoxList): "box:<id>" for a found box, K.TYPE_ADDRESS
-- for the address typed under Address.
local function found_by_value(value)
	local id = type(value) == "string" and value:match("^box:(%x+)$") or nil
	for _, item in ipairs(st.found) do
		if id and item.id == id:upper() then
			return item
		end
	end
	return nil
end

local actions = {}

-- Pair Sync Box (S2 §4 steps 1 to 3; C1.5): a found box, or the address
-- typed (else the Box Address row's), then the identity and the window.
function actions.pair(params)
	if m.pairing:is_open() then
		return last_action(status_text())
	end
	local choice, typed = text(params.Box), text(params.Address)
	local address
	if choice and choice ~= K.TYPE_ADDRESS then
		local item = found_by_value(choice)
		if not item then
			search("Pair Sync Box")
			return last_action("Not paired: that box is no longer in the list; searching again, then run Pair Sync Box")
		end
		address = item.address
	elseif typed then
		address = (mod.devhooks and mod.devhooks.parse_address or mod.discovery.parse_ipv4)(typed)
		if not address then
			return last_action(string.format("Not paired: %s is not an IPv4 address (four numbers, as 10.0.2.150)",
				https.peer_text(typed, 64)))
		end
	elseif choice == K.TYPE_ADDRESS then
		if not st.address then
			return last_action("Not paired: type the box's address under Address (four numbers, as 10.0.2.150)")
		end
		address = st.address -- the Box Address row: the box paired before, or forgotten last
	elseif #st.found == 0 then
		search("Pair Sync Box")
		return last_action("Not paired: no box chosen; searching the network for Hue sync boxes, then pick one under "
			.. "Box or type its address under Address")
	else
		return last_action(string.format("Not paired: pick a box under Box (%d found) or type its address under "
			.. "Address", #st.found))
	end
	open_window(address)
end

-- Forget Pairing (S2 §4 step 4; EC C5): the registration deleted on the
-- box when it answers, the token gone, the rows cleared but Box Address,
-- the reads stopped, GOODBYE to the bridge. The device stays.
function actions.forget(params)
	if text(params.Confirm) ~= "Yes" then
		return last_action("Forget Pairing: not confirmed (pick Yes under Confirm)")
	end
	if not st.paired then
		if m.pairing:is_open() then
			m.pairing:close()
		end
		refresh()
		return last_action("Not paired: nothing to forget")
	end
	if st.forgetting then
		return last_action("Forget Pairing: already under way")
	end
	local label, address = paired_label(), st.address
	m.poller:stop()
	disarm("recheck")
	disarm("refused")
	-- #602 (A 4.9, AC68): the box's own settings go back first, while the
	-- token and the trust still stand, then the registration goes. A box
	-- that cannot be reached keeps them off (said in Last Action).
	if not (m.own and trusted() and not st.trouble and not st.offline_since) then
		return actions.forget_now(label, address, nil)
	end
	st.forgetting = true
	last_action(string.format("Forgetting the pairing with %s at %s: putting back the box's own settings first", label,
		tostring(address)))
	local finished = false
	local function go(ok, words)
		if finished or st.destroyed then
			return
		end
		finished = true
		disarm("forget_own")
		actions.forget_now(label, address, (ok == false or (type(words) == "string" and words:find("^put back")))
			and words or nil)
	end
	arm("forget_own", K.FORGET_OWN_MS, function()
		go(false, "the box did not answer, so its own settings stay off (the Hue Sync app can turn them on)")
	end)
	local ok, err = pcall(m.own.restore, m.own, go)
	if not ok then
		log.warn("the box's own settings could not be sent back: %s", tostring(err))
		go(false, "its own settings could not be sent back (see the Lua output)")
	end
end

-- The rest of Forget Pairing (S2 §4 step 4): the registration deleted on the
-- box when it answers, the token gone, the rows cleared but Box Address.
-- `own_words`: what went back of the box's own settings, or nil.
function actions.forget_now(label, address, own_words)
	st.forgetting = nil
	if st.bridge then
		m.link:goodbye(st.box_id)
	end
	st.paired, st.box_id, st.model, st.device = false, nil, nil, nil
	st.trouble, st.away_since, st.online = nil, nil, nil
	clear_offline()
	saved.forget()
	route.forget()
	try(m.own, "reset", "forgot")
	-- A 4.10: "Forgot ...: put back its own settings (...); its registration
	-- on the box is removed".
	local own = own_words and (own_words .. "; ") or ""
	last_action(string.format("Forgetting the pairing with %s at %s", label, tostring(address)))
	m.pairing:forget(function(result)
		result = type(result) == "table" and result or {}
		-- Box Address stays, for the next Pair Sync Box (S2 §4 step 4).
		if address and not st.paired then
			m.store:save({ address = address })
		end
		if result.deleted_on_box then
			last_action(string.format("Forgot the pairing with %s: %sits registration on the box is removed", label, own))
		else
			last_action(string.format("Forgot the pairing with %s: %sthe box did not answer, so its registration stays "
				.. "on the box until removed in the Hue Sync app", label, own))
		end
		refresh()
	end)
	refresh()
	arm_search()
end

-- Diagnostics (C1.5: as the bridge's) ----------------------------------------------------------

-- A copy of the state without the value of any field whose name holds a
-- secret word (K.SECRET_WORDS; R1 §2.9), at any depth: the Lua output must
-- never print a key.
local function redacted(v, depth)
	if type(v) ~= "table" or depth > 16 then
		return type(v) == "table" and K.REDACTED or v
	end
	local out = {}
	for k, item in pairs(v) do
		local secret = false
		if type(k) == "string" then
			local name = k:lower()
			for _, word in ipairs(K.SECRET_WORDS) do
				secret = secret or name:find(word, 1, true) ~= nil
			end
		end
		out[k] = secret and K.REDACTED or redacted(item, depth + 1)
	end
	return out
end

-- A read of the whole state outside the poller's rhythm (Diagnostics):
-- `done(model, decoded)` on a good one, else Last Action says why.
local function read_now(what, done)
	if not st.paired then
		return last_action(what .. ": not paired; run Pair Sync Box first")
	elseif not trusted() then
		return last_action(string.format("%s: not read; %s", what, status_text()))
	end
	last_action(string.format("%s: reading %s at %s", what, paired_label(), tostring(st.address)))
	m.client:get("", function(ok, status, decoded, err)
		if st.destroyed then
			return
		end
		if status == 401 or status == 403 then
			return poll.on_refused(status)
		elseif not ok then
			return last_action(string.format("%s: the box did not answer as expected (%s)", what,
				https.peer_text(err or ("HTTP " .. tostring(status)), 120)))
		end
		local model, reason = m.state.from_api(decoded, st.model)
		if not model then
			return last_action(string.format("%s: %s", what, https.peer_text(reason, 120)))
		end
		poll.on_state(model, {})
		done(model, decoded)
	end)
end

local diagnose = {}

-- The identity check at Box Address, with the paired id when paired.
diagnose["Check the box now"] = function()
	if not st.address then
		return last_action("Check the box now: no box to check; run Pair Sync Box first")
	end
	local address, expected = st.address, st.paired and st.box_id or nil
	last_action(string.format("Check the box now: checking %s", address))
	m.identity:check(address, expected, function(result)
		if st.destroyed then
			return
		end
		result = type(result) == "table" and result or { ok = false, reason = "inconclusive" }
		local d = type(result.device) == "table" and result.device or {}
		local mine = st.paired and address == st.address
		if result.ok then
			if mine then
				identity_passed(result)
				m.poller:soon("diagnostics")
			end
			last_action(string.format("Check the box now: %s answers at %s and passed the identity and TLS checks%s",
				box_label(d.id, model_code(d)), address,
				result.reason == "unknown_model" and " (a model this driver does not know)" or ""))
		else
			if mine then
				identity_failed(result)
			end
			last_action("Check the box now: " .. failure_words({ reason = "identity:" .. tostring(result.reason),
				device = d }, address))
		end
		refresh()
	end)
end

diagnose["Read everything from the box now"] = function()
	read_now("Read everything from the box now", function(model)
		last_action("Read everything from the box now: " .. m.state.describe(model).sync)
	end)
end

diagnose["Show the box's raw state in the Lua output"] = function()
	read_now("Show the box's raw state", function(_, decoded)
		local ok, json = pcall(C4.JsonEncode, C4, redacted(decoded, 0)) -- [verified: API 12_json/_2-JsonEncode]
		json = ok and type(json) == "string" and json or "(the state could not be encoded)"
		log.always("raw state of %s, secret fields redacted (%d bytes):", paired_label(), #json)
		for i = 1, #json, K.RAW_LINE do
			log.always("%s", json:sub(i, i + K.RAW_LINE - 1))
		end
		-- #586 (R 8, 13.4): the Resume Guard's state, its counts per rung and
		-- its last transitions; #602: keep-awake's; #603 (L 4.3): the levels'
		-- session line.
		local lines = route.guard_call("describe")
		lines = type(lines) == "table" and lines or {}
		for _, more in ipairs({ try(m.awake, "describe") or false, try(m.levels, "describe") or false }) do
			if type(more) == "string" then
				more = { more }
			end
			for _, line in ipairs(type(more) == "table" and more or {}) do
				lines[#lines + 1] = line
			end
		end
		for _, line in ipairs(lines) do
			log.always("%s", https.peer_text(line, K.RAW_LINE))
		end
		last_action(string.format("Show the box's raw state: %d bytes in the Lua output, secret fields redacted",
			#json))
	end)
end

function actions.diagnostics(params)
	local what = text(params.What)
	local run = what and diagnose[what]
	if not run then
		return last_action("Diagnostics: pick one under What (" .. table.concat(K.DIAGNOSTICS, "; ") .. ")")
	end
	run()
end

-- Set Source Sync Mode (S3 §5; W §7.2): one source's mode behind a receiver
-- and on a second output, kept by syncbox/sources.lua by device id with the
-- name it had. In line it is kept as well and says where it applies.
function actions.source_mode(params)
	local source = tostring(params.Source or "")
	-- #609 (3.5): a held entry kept for the device now at its id, an offer
	-- declined until the next start, the gone entries forgotten (Mode is not
	-- used); each says what it did in Last Action.
	local keep, decline = source:match("^keep:(%d+)$"), source:match("^decline:(%d+)$")
	if keep or decline or source == "forget:gone" then
		local ok, done, said
		if keep then
			ok, done, said = pcall(m.sources.keep, m.sources, keep)
		elseif decline then
			ok, done, said = pcall(m.sources.decline, m.sources, decline)
		else
			ok, done, said = pcall(m.sources.forget_gone, m.sources, route.proxy_id())
		end
		st.offers_said = {}
		route.sources_row()
		refresh_status()
		if not ok then
			log.warn("Set Source Sync Mode (%s): %s", https.peer_text(source, 40), tostring(done))
			return last_action("Set Source Sync Mode: not done (an error, see the Lua output)")
		end
		if type(said) == "string" and said ~= "" then
			return last_action(said)
		end
		return last_action("Set Source Sync Mode: that entry is gone; open the Source list again")
	end
	-- W21's offer, picked from the Source list: the mode moves to the device
	-- that replaced the one it was set for (Mode is not used).
	local from, to = source:match("^offer:(%d+):(%d+)$")
	if from then
		local ok, moved = pcall(m.sources.accept, m.sources, from, to, route.proxy_id())
		st.offers_said = {}
		route.sources_row()
		refresh_status()  -- the Status tail's "offer waits" goes at once
		if not (ok and moved) then
			return last_action("Set Source Sync Mode: that offer is gone; open the Source list again")
		end
		local d = call(m.sources, "describe", to)
		local name = type(d) == "table" and d.name or ("device " .. to)
		local mode = mod.sources.LABEL[call(m.sources, "setting", to) or ""] or "Automatic"
		return last_action(string.format("Source Sync Mode of %s: %s (from device %s, which it replaces)",
			https.peer_text(name, 64), mode, from))
	end
	local id = type(params.Source) == "string" and num.int(params.Source:match("^source:(%d+)$"), 1) or nil
	local mode = text(params.Mode)
	local known = false
	for _, item in ipairs(K.SYNC_MODE_ITEMS) do
		known = known or item == mode
	end
	if not id then
		return last_action("Set Source Sync Mode: pick a source under Source (the sources connected to the box and "
			.. "those seen in the followed room)")
	elseif not known then
		return last_action("Set Source Sync Mode: pick a mode under Mode (" .. table.concat(K.SYNC_MODE_ITEMS, ", ")
			.. ")")
	end
	local ok, done, words = pcall(m.sources.set_mode, m.sources, id, mode)
	if not (ok and done) then
		log.warn("Set Source Sync Mode for %d: %s", id, tostring(ok and words or done))
		-- #609 (SC15): the refusal at the cap names the gone entries, so it
		-- may run past 80 characters.
		return last_action(string.format("Set Source Sync Mode: not set (%s)", https.peer_text(tostring(ok and words
			or "an error, see the Lua output"), 160)))
	end
	route.sources_row()
	local where = route.wiring() == "in_line"
		and " (used behind a receiver and on a second output; in line the HDMI n Sync Mode rows decide)" or ""
	last_action(tostring(words) .. where)
end

-- Composer actions (LUA_ACTION): every click ends in Last Action. Before
-- late init the modules do not exist yet.
for command, run in pairs({ Pair_Sync_Box = actions.pair, Forget_Pairing = actions.forget,
	Diagnostics = actions.diagnostics, Set_Source_Sync_Mode = actions.source_mode,
	Sync_Box_Settings = ofr.settings }) do
	dispatch.commands[command] = function(params)
		if not st.late then
			return last_action("Not done: the driver is still starting; try again in a moment")
		end
		run(params or {})
	end
end

-- The Box picker [verified: FUND 12.3_custom_select_implementation/_1-Overview.md:
-- a table of { text, value }]. Opened with an empty list, it starts a search
-- (S2 §4 step 1); before late init it says so.
function SyncBoxList()
	if not st.late then
		return { { text = "(not ready yet; open the list again)", value = "" } }
	end
	local list = {}
	for _, item in ipairs(st.found) do
		local label = box_label(item.id, item.model)
		if item.name then
			label = label .. ", " .. https.peer_text(item.name, 64)
		end
		list[#list + 1] = { text = label .. ", " .. tostring(item.address), value = "box:" .. tostring(item.id) }
	end
	if #list == 0 then
		local busy = m.discovery:busy() or search("the Box list was opened")
		list[1] = { text = busy and "(searching the network; open the list again in a few seconds)"
			or "(no Hue sync box found on the network)", value = "" }
	end
	list[#list + 1] = { text = "Type an address (under Address)", value = K.TYPE_ADDRESS }
	return list
end

-- The Source picker of Set Source Sync Mode [verified: FUND
-- 12.3_custom_select_implementation/_2-CUSTOMSELECTLIST.md]: the sources
-- upstream of the box and those seen in the followed room, each with its
-- mode now; "source:<device id>".
function SourceList()
	if not st.late then
		return { { text = "(not ready yet; open the list again)", value = "" } }
	end
	local list = {}
	-- #609 (3.5): the offers each with its decline, the held entries' keep,
	-- every source, and Forget gone sources (sources.lua's source_list).
	local ok, err = pcall(function()
		for _, item in ipairs(m.sources:source_list(route.proxy_id())) do
			list[#list + 1] = { text = https.peer_text(tostring(item.text), 160), value = tostring(item.value) }
		end
	end)
	if not ok then
		log.warn("the Source list could not be built: %s", tostring(err))
	end
	if #list == 0 then
		list[1] = { text = "(no source found: connect the receiver to HDMI 1, or pick the room in Follow Room)",
			value = "" }
	end
	return list
end

-- The proxies (ReceivedFromProxy) ------------------------------------------------------
-- #483 D-7: the AV switch's commands are taken on 5001 only, SELECT on the
-- UI Buttons' 5002 to 5005 only [verified: API 25_proxy/_5-ReceivedFromProxy:
-- the binding of the proxy that sent it]; dispatch drops the rest first.
dispatch.proxy_binding_ok = function(binding, command)
	if command == "SELECT" then
		return K.UI_BUTTONS[binding] ~= nil
	end
	return binding == K.PROXY_AV
end

-- A UI Button press (S4 §1.2, design 5.6): the button's command through
-- programming (Hue Sync toggles sync, Sync Brighter and Sync Dimmer step
-- the brightness by 10 points, Sync Intensity steps the intensity), whose
-- outcome ends in Last Action; the icons follow the next read. One that
-- comes before late init waits for it (common/device.lua).
local select_button = after_late_init("SELECT", function(params)
	prg.select(params.binding)
end)
dispatch.proxy["SELECT"] = function(binding, params)
	local p = {}
	for k, v in pairs(type(params) == "table" and params or {}) do
		p[k] = v
	end
	p.binding = tonumber(binding)
	select_button(p)
end

-- The AV switch's commands go to syncbox/av.lua (C4). One that comes before
-- late init (Director starts the proxy first: GET_AUDIO_INPUTS,
-- BINDING_CHANGE_ACTION) waits for it, in order, as the bridge's messages
-- do (common/device.lua), since nothing can be sent to the proxy or the box
-- before then [verified: API 22_miscellaneous/_25.2-SafeUsageTable.md].
for _, command in ipairs(AV_COMMANDS) do
	local handler = after_late_init(command, function(params)
		route.received(command, params)
	end)
	dispatch.proxy[command] = function(_, params)
		handler(params)
	end
end

-- From the bridge (ExecuteCommand; C5, every one a hint, #483) -------------------------------

local function from_bridge(command)
	return after_late_init(command, function(params)
		local msg = m.link:received(command, params)
		if not msg then
			return
		end
		if msg.kind == "configure" then
			local match = msg.match
			if not match then
				-- #597: no verdict before the first read of the box (the hello
				-- named no bridge), nor from the very bridge the box names: that
				-- answers an older hello, as when the bridge kept the hellos
				-- until its own late init. An unpaired bridge sends no id.
				local _, named = link_ids()
				if st.model == nil or (named ~= nil and named == msg.bridge_id) then
					match = nil
				end
			end
			if match ~= nil and st.link_match ~= match then
				log.info("the Hue Bridge says this box is %slinked to it", match and "" or "not ")
			end
			st.link_match = match
			st.bridge_areas = msg.areas
			refresh_box_rows()
			ofr.area_list()
		elseif msg.kind == "area" then
			-- The box reads its own state at once; nothing else changes (C5).
			log.debug("area %s %s (%s): reading the box", msg.id, msg.status, msg.streamer)
			if trusted() and not st.trouble then
				m.poller:soon("bridge hint")
			end
		elseif msg.kind == "stopped" then
			-- The answer to the take-over's STOP_AREA (S4 §6).
			tko.stopped(msg)
		elseif msg.kind == "ask_hello" then
			-- The bridge does not know this box (it restarted): hello again.
			hello(true)
		end
	end)
end

-- #613 (5.8b, DD24): the bound wall device's reading, through ExecuteCommand
-- (open to any driver, #483: syncbox/ambient.lua checks the sender and the
-- value). Before late init there is no module, and a reading then counts for
-- nothing (the module keeps none across a start).
dispatch.commands[mod.ambient.COMMAND] = function(params)
	if st.late and not st.destroyed then
		try(m.ambient, "command", params or {})
	end
end

-- The bridge's messages link.lua reads (C5; stage 4 adds STOPPED, and the
-- bridge's request for a hello after its restart when link.lua names one).
for _, name in ipairs({ "CONFIGURE", "AREA", "STOPPED", "ASK_HELLO" }) do
	local command = mod.link[name]
	if type(command) == "string" then
		dispatch.commands[command] = from_bridge(command)
	end
end

-- Discovery's network connection (UDP mDNS) ----------------------------------------------
-- syncbox/discovery.lua owns its binding (6008); whatever it does not take
-- is not this driver's either.

function ReceivedFromNetwork(idBinding, nPort, strData, from)
	if m.discovery and m.discovery:received(idBinding, nPort, strData, from) then
		return
	end
	log.debug("ReceivedFromNetwork on binding %s: not ours", tostring(idBinding))
end

function OnConnectionStatusChanged(idBinding, nPort, strStatus)
	if m.discovery and m.discovery:status_changed(idBinding, nPort, strStatus) then
		return
	end
	log.debug("OnConnectionStatusChanged on binding %s: not ours", tostring(idBinding))
end

-- Lifecycle -----------------------------------------------------------------------

dispatch.install(_G)

-- Every command the proxies send, logged at debug with every parameter as
-- it came (PREV_DEV_LIST included), each value capped, and the time: the
-- stage 2 beta is the logger of the routing probes P9 to P11 (#531). Then
-- the dispatch, which takes it on its binding or drops it.
local dispatch_proxy = ReceivedFromProxy
function ReceivedFromProxy(idBinding, strCommand, tParams)
	if log.enabled("debug") then
		local parts = {}
		for k, v in pairs(type(tParams) == "table" and tParams or {}) do
			parts[#parts + 1] = https.peer_text(k, 64) .. "=" .. https.peer_text(v, K.PARAM_MAX)
		end
		table.sort(parts)
		log.debug("proxy %s %s at %d ms: %s", tostring(idBinding), https.peer_text(strCommand, 64), now_ms(),
			#parts > 0 and table.concat(parts, " ") or "(no parameters)")
	end
	return dispatch_proxy(idBinding, strCommand, tParams)
end

-- The followed room's variables [verified: API 36_variable/_9-OnWatchedVariableChanged.md:
-- (idDevice, idVariable, strValue), for the listeners syncbox/room.lua sets
-- with C4:RegisterVariableListener, _10-RegisterVariableListener.md].
-- room.lua checks every value (W §7.4); one for no room it follows is its
-- to drop. Before late init there is no room module and no listener.
function OnWatchedVariableChanged(idDevice, idVariable, strValue)
	if not m.room or st.destroyed then
		return
	end
	local ok, err = pcall(m.room.on_variable, m.room, idDevice, idVariable, strValue)
	if not ok then
		log.error("OnWatchedVariableChanged %s/%s failed: %s", https.peer_text(idDevice, 16),
			https.peer_text(idVariable, 16), tostring(err))
	end
end

-- #492 (I-5, I-6): a release build locks Composer's Lua command window and
-- refuses a dev loop left behind by an earlier dev build (common/device.lua).
function OnDriverInit()
	dev.init()
	-- C1.9: the eleven variables, in their order, in OnDriverInit (the tenth, SYNC_INTERRUPTED, #586;
	-- the eleventh, SYNC_READY, #602).
	prg.build()
end

-- The modules, built once per start with what they need from the driver
-- (S2 §3). The identity module makes its own TLS self-check through the
-- client's queue (syncbox/identity.lua). The search checks candidates with
-- a client and an identity of its own, so a candidate never touches the
-- paired box's address or trust (S2 §3.7).
local function build()
	local timer = function(ms, fn) return C4:SetTimer(math.max(1, math.floor(ms)), fn) end
	m.state, m.link = mod.state, mod.link.new({ send = send_to_bridge, log = log })
	-- The encrypted flag only when true: the house's first start could not
	-- read the box id, address or registration id, the fields asked for with
	-- an explicit false, while the token (true) read fine [house, build 682,
	-- 2026-11-17, #547]; the bridge calls both with the name (and value)
	-- alone (bridge/credentials.lua), and so does this for every other field.
	m.store = mod.store.new({
		persist_get = function(name, encrypted)
			if encrypted then
				return C4:PersistGetValue(name, true)
			end
			return C4:PersistGetValue(name)
		end,
		persist_set = function(name, value, encrypted)
			if encrypted then
				return C4:PersistSetValue(name, value, true)
			end
			return C4:PersistSetValue(name, value)
		end,
		persist_delete = function(name) return C4:PersistDeleteValue(name) end,
		log = log,
	})
	local creds = m.store:load()
	m.client = mod.client.new({ address = creds.address, token = creds.token, log = log, timer = timer, now = now_ms })
	m.identity = mod.identity.new({ client = m.client, log = log })
	m.pairing = mod.pairing.new({ client = m.client, identity = m.identity, store = m.store, timer = timer,
		now = now_ms, log = log, instance_name = function()
			-- The device's Composer name [verified: API 32_serial_network_device/
			-- _6-GetDeviceDisplayName.md], so the owner finds the registration in
			-- the Hue Sync app (EC B3); syncbox/pairing.lua cuts it to 32 bytes.
			local ok, name = pcall(C4.GetDeviceDisplayName, C4)
			return ok and type(name) == "string" and name ~= "" and name or ("Control4 device " .. dev.device_id())
		end })
	m.poller = mod.poller.new({ client = m.client, timer = timer, now = now_ms, log = log,
		on_state = poll.on_state, on_offline = poll.on_offline, on_online = poll.on_online,
		on_refused = poll.on_refused, on_failed = poll.on_failed })
	local probe = mod.identity.new({ client = mod.client.new({ log = log, timer = timer, now = now_ms }), log = log })
	m.discovery = mod.discovery.new({ timer = timer, now = now_ms, log = log, identity_for = function(address, cb)
		return probe:check(address, nil, cb)
	end })
	route.build(timer)
	-- Stage 4 (S4 §5).
	ofr.build(timer)
	return creds
end

-- Stage 3's modules (S3 §3, §4; W §7.4), each given the C4 calls it makes,
-- so its spec can stand in for them. Every room and source call is one of
-- the SDK's [verified: API 36_variable/_10-RegisterVariableListener.md,
-- _11-UnregisterVariableListener.md, _10.5-UnRegisterAllVariableListeners.md
-- (3.3.0), _5-GetDeviceVariable.md; API 22_miscellaneous/_12-GetDeviceVariables.md,
-- _9-GetDevices.md (the filter value a string, docs/design.md "Project APIs");
-- API 32_serial_network_device/_4-GetBoundProviderDevice.md,
-- _6-GetDeviceDisplayName.md]. PersistData without the encrypted flag
-- (#547: only an explicit true is passed, and nothing here is secret).
function route.build(timer)
	m.queue = mod.queue.new({ client = m.client, poller = m.poller, timer = timer, now = now_ms, log = log,
		on_done = route.on_done })
	-- Every writer (av.lua, follow.lua, programming.lua, the levels) goes
	-- through the take-over's view of the queue (S4 §1.6, below).
	m.tq = tko.wrap(m.queue)
	m.sources = mod.sources.new({
		get_devices = function(filter) return C4:GetDevices(filter) end,
		display_name = function(id) return C4:GetDeviceDisplayName(id) end,
		bound_provider = function(id, binding) return C4:GetBoundProviderDevice(id, binding) end,
		persist_get = function(name) return C4:PersistGetValue(name) end,
		persist_set = function(name, value) return C4:PersistSetValue(name, value) end,
		log = log,
	})
	m.room = mod.room.new({
		register = function(device_id, variable) return C4:RegisterVariableListener(device_id, variable) end,
		unregister = function(device_id, variable) return C4:UnregisterVariableListener(device_id, variable) end,
		unregister_all = function() return C4:UnregisterAllVariableListeners() end,
		get_variable = function(device_id, variable) return C4:GetDeviceVariable(device_id, variable) end,
		get_variables = function(device_id) return C4:GetDeviceVariables(device_id) end,
		timer = timer, now = now_ms, log = log,
		on_baseline = route.room_baseline, on_change = route.room_change, on_trouble = fr.trouble,
	})
	-- Follow Room's choice, kept in PersistData (room.lua's FOLLOW_KEY), the
	-- rooms by id from C4:GetDevicesByC4iName("roomdevice.c4i") [house: OS
	-- 3.4.2, docs/design.md "Project APIs"].
	m.choice = mod.room.choice({
		rooms = function() return C4:GetDevicesByC4iName("roomdevice.c4i") end,
		own_room = fr.own_room,
		persist_get = function(name) return C4:PersistGetValue(name) end,
		persist_set = function(name, value) return C4:PersistSetValue(name, value) end,
		log = log,
	})
	-- #602 (A 5.2): the pre-flight's fresh read before a start from rest,
	-- shared by av.lua and follow.lua; their starts pass the seat module's
	-- plan (5.3) and tell keep-awake (4.6).
	local after = function(ms, fn)
		return timer(ms, function()
			if not st.destroyed then
				fn()
			end
		end)
	end
	m.preflight = mod.av.waiter({ now = now_ms, log = log, after = after,
		soon = function(why)
			if m.poller and trusted() and not st.trouble then
				m.poller:soon(why)
			end
		end })
	local preflight = function(go) return m.preflight:wait(go) end
	local started = function(origin) try(m.awake, "started", origin) end
	m.av = mod.av.new({ queue = m.tq, state_now = route.model, wiring_now = route.wiring, sources = m.sources,
		room = m.room, notify = route.notify, last_action = last_action, properties = route.setting, timer = timer,
		now = now_ms, log = log,
		preflight = preflight, start_plan = route.start_plan, started = started })
	m.follow = mod.follow.new({
		queue = m.tq, sources = m.sources, box_id = route.proxy_id, wiring = route.follow_wiring,
		model = route.model, log = log, peer_syncing = tko.peer_syncing,
		online = function() return st.online ~= false and not st.offline_since end,
		preflight = preflight, start_plan = route.start_plan, started = started,
		own_name = function()
			local ok, name = pcall(C4.GetDeviceDisplayName, C4)
			return ok and type(name) == "string" and name ~= "" and https.peer_text(name, 64) or paired_label()
		end,
		-- The box driver has no Attention row (contracts C1.4): Last Action
		-- and a warning in the log say it.
		notify = function(kind, words)
			if kind == "attention" then
				log.warn("%s", words)
			end
			last_action(words)
		end,
		-- #586 (R 3.8, S17): a start plan the box already shows is kept.
		-- #603 (L 3.2, LC2): an adoption makes the session's levels due.
		adopt = function(origin)
			try(m.levels, "started", "adopt")
			return route.guard_call("adopt", origin or "follow", st.model)
		end,
	})
	-- The Resume Guard (#586, R 6.2): its writes go through tko.set like
	-- every other (m.tq), its timers are the driver's (none after
	-- OnDriverDestroyed), and nothing is sent at start (R 3.1; EC C14).
	-- #602 (A 7.6, section 9, 16.2): the guard reads the seat's window (a
	-- re-seat's back input as the input it returns to) and shares its
	-- picture grace with the seat's no-picture clock; gate 7 waits only for
	-- Control4's own writes, not the driver's.
	m.guard = mod.guard.new({
		now = now_ms, log = log, after = after,
		constants = { LINK_GRACE_MS = mod.seat.C.NO_PICTURE_MS, CURE_WAIT_MS = mod.seat.C.CURE_WAIT_MS,
			CURE_WINDOW_MS = mod.seat.C.CURE_WINDOW_MS },
		seat_window = function()
			-- The seat's `back` says whether the back write is out; the guard
			-- reads it as the input the re-seat returns to, which is the
			-- window's input (rung 2 accepts it, gate 4 waits for it).
			local w = try(m.seat, "window")
			if type(w) == "table" and w.kind == "reseat" then
				w.back_out, w.back = w.back, w.input
			end
			return w
		end,
		policy = route.policy, wiring = route.wiring, wanted = route.wanted,
		send = function(fields, tag, cb) return m.tq:set(fields, tag, cb) end,
		cancel = function() return m.tq:cancel_kind("guard") end,
		target = route.c4_target,
		takeover = function() return st.take ~= nil end,
		hurry = function(ms, through) route.hurry_for("guard", ms, through) end,
		notify = route.guard_notify,
	})
	-- #602 (A 5.3, 6 to 8, 16.2): the seat module, after the guard (it reads
	-- the guard's state; the guard reads its window).
	local persist_get = function(name) return C4:PersistGetValue(name) end
	local persist_set = function(name, value) return C4:PersistSetValue(name, value) end
	m.seat = mod.seat.new({
		now = now_ms, log = log, after = after, persist_get = persist_get, persist_set = persist_set,
		box_id = function() return st.paired and st.box_id or nil end,
		send = function(fields, tag, cb, opts) return m.tq:set(fields, tag, cb, opts) end,
		cancel = function(kind) return route.cancel_unsent(kind) end,
		-- A cure's sleep aborted once out: ended in the queue, in flight or
		-- answered, so it is never sent again nor merged (AR1, 7.4 step 10).
		drop = function(kind) return try(m.tq, "cancel_kind", kind, "cancelled") end,
		takeover = function() return st.take ~= nil end,
		hurry = function(ms) route.hurry_for("seat", ms) end,
		soon = function(why)
			if m.poller and trusted() and not st.trouble then
				m.poller:soon(why or "seat")
			end
		end,
		gated = route.remedy_gated, wiring = route.wiring,
		target = function()
			local s = route.session()
			return s.target, s.why
		end,
		bound = function() return call(m.av, "bound_inputs") or {} end,
		watching = function() return route.session().state end,
		plan = function() return route.session().plan end,
		last_word = function() return st.c4_word end,
		resume = function(done)
			if route.wiring() == "second_output" then
				return call(m.follow, "resume_now", done)
			end
			return call(m.av, "resume_now", done)
		end,
		pending_input = route.pending_input,
		guard = function()
			local g = route.guard_status()
			return g.state, g.confirming
		end,
		adopt = function(origin) return route.guard_call("adopt", origin, st.model) end,
		names = route.seat_names,
		notify = route.seat_notify,
	})
	-- #602 (A 4, 16.2): keep-awake, after the seat (it stays out of a cure's
	-- window). Its wake goes through tko.set, alone (AR2).
	m.awake = mod.awake.new({
		now = now_ms, log = log, after = after, persist_get = persist_get, persist_set = persist_set,
		box_id = function() return st.paired and trusted() and st.box_id or nil end,
		send = function(fields, tag, cb, opts) return m.tq:set(fields, tag, cb, opts) end,
		pending = route.c4_pending,
		takeover = function() return st.take ~= nil end,
		wiring = route.wiring,
		room = function() return route.session().room end,
		seat = m.seat,
		soon = function(why)
			if m.poller and trusted() and not st.trouble then
				m.poller:soon(why)
			end
		end,
		notify = route.awake_notify,
		name = function() return route.box_name() end,
	})
	-- #603 (L 3, 9.2, 9.3 item 1): full sync levels once per room session,
	-- after keep-awake. Its write goes through tko.set, the driver's path
	-- (kind levels, L 3.8); its record is keyed by the box id.
	m.levels = mod.levels.new({
		now = now_ms, log = log, persist_get = persist_get, persist_set = persist_set,
		persist_delete = function(name) return C4:PersistDeleteValue(name) end,
		box_id = function() return st.paired and trusted() and st.box_id or nil end,
		send = function(fields, tag, cb, opts) return m.tq:set(fields, tag, cb, opts) end,
		cancel = function(kind) return m.tq:cancel_kind(kind, "cancelled") end,
		idle = function() return m.tq:idle() end,
		blocked = route.levels_blocked,
		wiring = route.wiring,
		followed = function() return st.followed ~= nil end,
		room = function() return route.session().room end,
		soon = function(why)
			if m.poller and trusted() and not st.trouble then
				m.poller:soon(why)
			end
		end,
		notify = function(what, words)
			if what == "say" and not st.destroyed then
				last_action(words)
			end
		end,
	})
	-- #613 (5.8b, DD24): the bound wall device's ambient sensor, and the room
	-- session's four moments told to the bridge (HUE_SYNCBOX_ROOM), after the
	-- levels whose edges they read. Fields of `m`, not locals (5.11).
	m.ambient = mod.ambient.new({
		now_ms = now_ms, arm = arm, disarm = disarm, log = log,
		notify = function(what)
			if what == "status" and not st.destroyed then
				refresh_status()
			end
		end,
	})
	m.triggers = mod.triggers.new({
		send = function(event, info) return m.link ~= nil and m.link:room(event, info, link_ids()) end,
		area = function() return (st.model or {}).area end,
		bound = function() return st.bridge ~= nil end,
		now_ms = now_ms,
		ambient = function(at) return m.ambient and m.ambient:snapshot(at) end,
		levels = m.levels,
		log = log,
	})
	st.keeping, st.own_start, st.av_view, st.c4_word = false, nil, nil, nil
	st.hurries, st.hurry_sig, st.fails, st.fail_first_at = {}, nil, 0, nil
	st.forgetting, st.rest_awake_done = nil, nil
end

-- Late init, once the pairing is known: the wiring the last read showed,
-- the rows it shows, and the room followed (its first state a baseline:
-- nothing is sent to the box at start, W15, EC C14).
function route.start()
	local ok, wiring = pcall(C4.PersistGetValue, C4, K.WIRING_KEY)
	st.wiring = ok and K.WIRING_NAMES[wiring] and wiring or nil
	st.followed, st.follow, st.follow_sent, st.follow_said, st.room_trouble = nil, nil, nil, nil, nil
	vis.shown = nil
	fr.list()
	local started, err = pcall(fr.apply)
	if not started then
		log.error("following the room at start failed: %s", tostring(err))
	end
	vis.update(true)
	route.reconcile()
	route.register_pip()
	-- #609 (5.9): once more when the project has settled after the start.
	arm("sources_start", 5000, route.reconcile)
end

-- OnPIP, Director's "Refresh Navigator" event, fires when bindings, device
-- names or media change [verified: API 7_event/_1-RegisteringforSystemEvents.md,
-- _5.5-RegisterSystemEvent.md: C4:RegisterSystemEvent(C4SystemEvents["OnPIP"], 0);
-- _4.2-OnSystemEvent.md]. Stage 4 registers OnItemNameChanged too, a
-- rename in Composer (API 7/_1; the bridge's driver.lua reads its name in
-- the event's data [hardware 2026-10-22]), for the box's name both ways
-- (S4 §1.7). A runtime without the table (the specs) goes without them, as
-- the bridge does.
function route.register_pip()
	if type(C4SystemEvents) ~= "table" or type(C4.RegisterSystemEvent) ~= "function" then
		return log.debug("system events unavailable in this runtime")
	end
	-- #609 (5.9): OnItemAdded and OnItemRemoved, a source added or deleted in
	-- Composer, reconcile the stored modes (API 7_event/_1: both are listed).
	for _, name in ipairs({ "OnPIP", "OnItemNameChanged", "OnItemAdded", "OnItemRemoved" }) do
		local id = C4SystemEvents[name]
		if id == nil then
			log.debug("RegisterSystemEvent %s: no such event in this runtime", name)
		else
			local ok, err = pcall(C4.RegisterSystemEvent, C4, id, 0)
			if not ok then
				log.warn("RegisterSystemEvent %s: %s", name, tostring(err))
			end
		end
	end
end

-- The project changed: a room whose variables did not answer is tried again
-- (W16), what is upstream of the box read again, the rooms and sources
-- listed again (W3, W21).
function OnSystemEvent(data)
	if not st.late or st.destroyed then
		return
	end
	-- #609 (5.9): any project change may rename, add, replace or delete a
	-- source; the stored modes are reconciled a second later, once a burst.
	route.reconcile_soon()
	if type(data) == "string" and data:find("OnItemNameChanged", 1, true) then
		log.debug("OnSystemEvent (OnItemNameChanged): %s", https.peer_text(data, 200))
		fr.check() -- a followed room renamed (W3, probe P12)
		return ofr.renamed()
	end
	log.debug("OnSystemEvent (OnPIP): %s", https.peer_text(tostring(data), 200))
	call(m.room, "retry")
	call(m.follow, "refresh")
	st.follow_sent = nil
	fr.check()
	fr.list()
	route.sources_row()
end

-- After a Director restart the binding to the bridge can be invisible at late
-- init (common/device.lua re-checks at 5, 15, 30 and 60 s); found, it is greeted.
function dev.on_bridge_found()
	st.bridge = dev.bound_bridge()
	if st.bridge then
		m.link:reset()
		hello(true)
	end
end

function OnDriverLateInit()
	rows = {}
	st.destroyed = false
	dispatch.replay_properties(Properties)
	-- Debug Mode's end as common/device.lua keeps it (#493): there only while
	-- Debug Mode is On. The bridge's words (#597).
	local debug_until = num.finite((C4:PersistGetValue("debug_mode_until")))
	if debug_until then
		log.always("Debug Mode is On until %s, then turns itself Off", clock(debug_until))
	end
	dev.show_driver_version(1)
	wrap.settle()
	local creds = build()
	st.late = true
	st.paired = creds.token ~= nil and creds.box_id ~= nil
	st.box_id = st.paired and creds.box_id or nil
	st.address = creds.address
	-- An outage that began before the restart goes on from its own time.
	st.offline_since = st.paired and stored_offline() or nil
	st.online = st.offline_since and false or nil
	-- Until the first answer: Online reads "Not reached since" this start,
	-- and the box rows show what the last good read before it showed.
	st.waiting_since = now_ms()
	saved.rows = st.paired and saved.load() or nil
	if not st.paired then
		C4:PersistDeleteValue(K.OFFLINE_KEY)
	end
	st.bridge = dev.bound_bridge()
	route.start()
	prg.start()
	-- #613 (5.8b): Director's bound wall device, and its re-bind 30 s on.
	try(m.ambient, "late_init")
	dev.late_init()
	-- EC C14: nothing is sent to the box at start but the identity check and,
	-- once it passed, the reads.
	if st.paired then
		start_checks()
	else
		search("first load")
	end
	arm_search()
	hello(true)
	if not st.bridge then
		dev.schedule_recheck(1)
	end
	refresh()
	dev.replay_bindings()
end

-- The bridge's connection (binding 1); the AV and proxy bindings bring no
-- OnBindingChanged. A call before late init waits for it (common/device.lua).
OnBindingChanged = dev.binding_changed(function(idBinding, class, bound, otherDevice, otherBinding)
	-- #613 (5.8b): the ambient sensor's connection (6000), with all five
	-- arguments: the module persists the source's output for the re-bind.
	if tonumber(idBinding) == mod.ambient.BINDING then
		try(m.ambient, "binding", idBinding, class, bound, otherDevice, otherBinding)
		return refresh_status()
	end
	if tonumber(idBinding) ~= K.BRIDGE_BINDING then
		return
	end
	dev.cancel_recheck()
	m.link:reset()
	if bound then
		st.bridge = dev.bound_bridge() or tonumber(otherDevice)
		hello(true)
	else
		-- EC C20: the box keeps working from its own API; nothing goes offline.
		st.bridge, st.link_match = nil, nil
		refresh_box_rows()
	end
end)

-- Composer is deleting the device: the bridge forgets it (C5 GOODBYE). The
-- registration stays on the box, named after the device (EC C4). #602 (A
-- 4.9, AC67): the box's own settings go back once first, best effort and
-- unconfirmed, as the client's `final` request, which OnDriverDestroyed's
-- cancel_all spares [verified: API 22_miscellaneous/_26-OnDriverRemovedFromProject.md:
-- for final commands to a device].
function OnDriverRemovedFromProject()
	if m.own and st.paired then
		local ok, err = pcall(m.own.restore_blind, m.own)
		if not ok then
			log.warn("the box's own settings could not be sent back: %s", tostring(err))
		end
	end
	if m.link and st.bridge then
		m.link:goodbye(st.box_id)
	end
end

function OnDriverDestroyed()
	st.destroyed = true
	for name in pairs(st.timers) do
		disarm(name)
	end
	if m.poller then
		m.poller:stop()
	end
	if m.discovery then
		m.discovery:stop()
	end
	-- Stage 3: no write waits, no room is listened to; stage 4: no
	-- take-over, no offer's PUT heard; #586: the Resume Guard lets
	-- go and leaves no timer (its notifications reach nothing any more);
	-- #602: no start waits for the pre-flight's read, and keep-awake's and
	-- the seat's timers find st.destroyed; #603: the levels keep no timer.
	-- The client's cancel_all spares a `final` request
	-- (OnDriverRemovedFromProject's, A 4.9).
	for _, module in ipairs({ m.queue, m.av, m.follow, m.room, m.preflight, m.ambient }) do
		pcall(call, module, "stop")
	end
	route.guard_call("reset", "driver_stop")
	prg.stop()
	if m.client then
		m.client:cancel_all()
	end
	dev.cancel_timers()
end
