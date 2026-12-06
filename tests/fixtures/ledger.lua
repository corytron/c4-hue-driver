-- The feature ledger (#334): one row per capability the drivers offer up to
-- beta 8, lifted from docs/simplify-research-compat.md §4, with the paths
-- that reach each one today. tests/spec/ledger_spec.lua checks that every
-- path still resolves, so the simplification of the actions cannot drop a
-- feature without failing the suite: a change that moves a feature edits this
-- file (the new path, the old command as an alias), never the spec. Removing
-- an alias is a decision: it moves from ledger.aliases to ledger.removed,
-- as the 1.1 aliases did in 2.0 (#514, O15).
--
-- A row:
--   id          P (pairing and connection), R (rooms), L (lights), Z (zone lights),
--               N (names), S (scenes), M (motion), A (Hue automations, 1.5),
--               E (entertainment areas and syncing, 2.0), G (every driver), and a number
--   capability  what the owner or dealer can do, in the words of the ledger
--   gate        how it starts today (§4): "click" (an action), "auto" (the driver,
--               by itself), "prop" (a property the owner sets), "prog" (Control4
--               programming), "proxy" (the proxy's own commands), "offered" (the
--               driver proposes, a click accepts); {} for the ledger's "—"
--   paths       every way it is reached today; each must resolve (see the spec)
--
-- A path (driver defaults to "hue_bridge"):
--   { action = "<command>", params = { "<param name>", ... }, pick = { [param] = "<value>" }?,
--     via = "<module>:<method>"?, dev = true? }
--       an <action> of driver.xml by its <command> (the <name> is free to
--       change, R1); params are its parameter names in order (none if absent).
--       pick: the parameter values that reach this feature (1.2's merged
--       actions, docs/simplify-actions-design.md §3.4). Each must be offered:
--       a LIST param's item, else a value its CUSTOM_SELECT list offers (a
--       leaf or a selectable folder, folders opened). With via, the list and
--       the runner are bridge/actions.lua's, run against the spec's spy
--       modules, and the runner must call that module method; "<rid>" and
--       "<device_id>" stand for the spy's thing of that kind and the via
--       module's device, "<row>" for a names row. Without via, the list is
--       the real driver's (the Diagnostics entries driver.lua defines).
--       dev = true: without pick, a DEV-ONLY action (none in 1.2); with pick,
--       a value only the dev build offers (its release list must lack it)
--   { property = "<name>", type = "<STRING|LIST|DYNAMIC_LIST|RANGED_INTEGER>", items = { ... }? }
--       a <property> of the release driver.xml with that type; items, for a
--       LIST, are items that must stay (a LIST item never changes meaning, R7)
--   { command = "<name>", params = { ... } }   a programming <command> of driver.xml
--   { event = "<name>", id = N }               an <event>, its id fixed forever
--   { conditional = "<name>", id = N }         a <conditional>, answered by TestCondition
--   { proxy = "<proxy>" }                      a <proxy> the driver declares
--   { proxy_command = "<COMMAND>", binding = N? }   a ReceivedFromProxy handler
--   { connection = "<connectionname>", id = N }     a <connection>, its id fixed forever
--   { message = "<HUE_*>" }                    an inter-driver message (SendToDevice)
--   { documentation = "<file>", find = "<text>"? }  the Documentation tab's page
--   { auto = "<trigger>", proof = { spec = "<file>", test = "<text of an it()>" } }
--   { auto = "<trigger>", proof = { module = "<file>", find = "<text>" } }
--       automatic today: not re-tested here, the named spec or module proves it
--   { auto = "<trigger>", waits = "<who>: <what>" }
--       automatic from 1.2, its proof not written yet: fails, naming who it
--       waits for, until the proof replaces `waits`
--   { alias = "<old command>" }                a hidden alias listed in ledger.aliases (none since 2.0)
--
-- No room, house or person names; addresses only 192.0.2.x, 198.51.100.x or
-- 10.0.2.143 (gitleaks).

local ledger = {}

ledger.rows = {
	-- Pairing and connection ---------------------------------------------------
	{
		id = "P1",
		capability = "Pair with the bridge at an address via the link button; fill Bridge Model, Name, Firmware",
		gate = { "click" },
		paths = {
			{ action = "Pair Bridge" },
			{ property = "Bridge IP Address", type = "STRING" },
			{ property = "Bridge ID", type = "STRING" },
			{ property = "Bridge Model", type = "STRING" },
			{ property = "Bridge Name", type = "STRING" },
			{ property = "Bridge Firmware", type = "STRING" },
		},
	},
	{
		id = "P2",
		capability = "Refuse a different bridge until the pairing is forgotten; pair the same bridge again",
		gate = { "click" },
		paths = {
			{ action = "Pair Bridge" },
			{ action = "Forget Pairing", params = { "Confirm" }, pick = { Confirm = "Yes, forget" } },
		},
	},
	{
		id = "P3",
		capability = "Refuse a BSB001 bridge, a device that is not a Hue bridge, or firmware older than CLIP v2",
		gate = { "click", "auto" },
		paths = {
			{ action = "Pair Bridge" },
			{ auto = "the identity check at every start", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "shows the bridge's model, name and firmware from the identity check; refuses a first-generation" } },
		},
	},
	{
		id = "P4",
		capability = "Forget the pairing (key gone, stream stopped, address and devices kept)",
		gate = { "click" },
		paths = {
			{ action = "Forget Pairing", params = { "Confirm" }, pick = { Confirm = "Yes, forget" } },
		},
	},
	{
		id = "P5",
		capability = "Follow a corrected address (the stream restarts)",
		gate = { "prop" },
		paths = {
			{ property = "Bridge IP Address", type = "STRING" },
		},
	},
	{
		id = "P6",
		capability = "Identity check without the key at every start and address change, retried every 30 s",
		gate = { "auto" },
		paths = {
			{ auto = "every start and address change", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "asks an unreachable bridge for its identity again every 30 s and sends nothing meanwhile" } },
		},
	},
	{
		id = "P7",
		capability = "TLS self-check and network check with remembered verdicts; nothing keyed is sent after a failure",
		gate = { "auto" },
		paths = {
			{ auto = "before the first keyed request", proof = { spec = "tests/spec/drivers_spec.lua",
				-- The start of the test's text, which goes on to name a command removed in 2.0.
				test = "keeps a failed TLS verdict through" } },
			{ auto = "before the network-connection stream", proof = { spec = "tests/spec/netcheck_spec.lua",
				test = "pinned: the probe ids closed and cleared, the version remembered, the stream on 6001 with the key" } },
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:check_pinning" }, dev = true },
		},
	},
	{
		id = "P8",
		capability = "Key-rejected lock, ended by a re-pair, a new address or a 200 answer",
		gate = { "click", "prop" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:test" } },
			{ action = "Pair Bridge" },
			{ property = "Bridge IP Address", type = "STRING" },
			{ auto = "a REST 401/403 locks", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "confirms a REST 401/403 with one GET of the bridge resource before it locks" } },
		},
	},
	{
		id = "P9",
		capability = "A one-question health check, reported in Status",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:test" } },
			{ property = "Status", type = "STRING" },
		},
	},
	{
		id = "P10",
		capability = "Event stream at start and pairing, watchdog and reconnects; transport and timeouts adjustable",
		gate = { "auto", "prop" },
		paths = {
			{ property = "Stream Timeout (s)", type = "RANGED_INTEGER" },
			{ property = "Stream Watchdog (s)", type = "RANGED_INTEGER" },
			{ property = "Event Stream Transport", type = "LIST", items = { "Network connection", "Web transfer" } },
			{ auto = "at start and pairing", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "self-checks then reconnects the stream on startup when already paired, and counts events" } },
			{ auto = "the watchdog", proof = { spec = "tests/spec/netstream_spec.lua",
				test = "reconnects when the watchdog finds no data for a whole period" } },
		},
	},
	{
		id = "P11",
		capability = "Stop and restart the feed by hand",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:disconnect" } },
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:connect" } },
		},
	},
	{
		id = "P12",
		capability = "Resync of everything after every connect; rows looked at again every 5 min",
		gate = { "auto" },
		paths = {
			{ auto = "every stream connect", proof = { spec = "tests/spec/motion_roundtrip_spec.lua",
				test = "resyncs the motion devices last when the stream connects again, after the zone lights" } },
			{ auto = "every 5 min", proof = { module = "src/hue_bridge/driver.lua",
				find = "state.rows_timer = C4:SetTimer(300000" } },
		},
	},
	{
		id = "P13",
		capability = "Every list read without the stream (#324)",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:refresh" } },
		},
	},
	{
		id = "P14",
		capability = "Scene list read now",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:refresh" } },
		},
	},
	{
		id = "P15",
		capability = "Developer diagnostics: stored credentials, connection experiment, public CA pinning (dev builds)",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:reload_credentials" }, dev = true },
			{ action = "Diagnostics", params = { "What" },
				pick = { What = "diag:connection_test:bridge" }, dev = true },
			{ action = "Diagnostics", params = { "What" },
				pick = { What = "diag:connection_test:server" }, dev = true },
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:check_pinning" }, dev = true },
		},
	},
	{
		id = "P16",
		capability = "Event Stream row (reconnect count), Events Received, Last Event, Stream Address",
		gate = { "auto" },
		paths = {
			{ property = "Event Stream", type = "STRING" },
			{ property = "Events Received", type = "STRING" },
			{ property = "Last Event", type = "STRING" },
			{ property = "Stream Address", type = "STRING" },
			{ auto = "every reconnect", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "counts reconnects on the Event Stream row" } },
			{ auto = "every event", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "writes the per-event rows at most once a second, the latest value last" } },
		},
	},

	-- Rooms ----------------------------------------------------------------------
	{
		id = "R1",
		capability = "Room Mappings row, every mapping and how it was made (by name, by hand, none) in its drop-down",
		gate = { "auto" },
		paths = {
			{ property = "Room Mappings", type = "DYNAMIC_LIST" },
			{ auto = "every resync and mapping change", proof = { spec = "tests/spec/lights_spec.lua",
				test = "room_mappings_text shows broken mappings and groups deleted in Hue" } },
		},
	},
	{
		id = "R2",
		capability = "Map one Hue room or zone to a Control4 room, or unmap it",
		gate = { "click" },
		paths = {
			{ action = "Set Room Mapping", params = { "Hue Room", "Control4 Room" } },
		},
	},
	{
		id = "R3",
		capability = "Map a Hue room or zone by exact unique name when it appears, never over a hand choice or a "
			.. "removed mapping; on demand for the rest",
		gate = { "auto" },
		paths = {
			{ auto = "the first read after pairing (hue_rooms_auto)", proof = { spec = "tests/spec/lights_spec.lua",
				test = "maps the Hue rooms by name when they first appear, never again over a removal, and waits for the rooms" } },
			{ auto = "a stream add, or a later read that brings a new group", proof = { spec = "tests/spec/lights_spec.lua",
				test = "maps one added in Hue at its stream add and one a later read brings; a rename of a known one maps "
					.. "nothing" } },
			{ auto = "the update to 1.2 maps nothing, it offers", proof = { spec = "tests/spec/lights_spec.lua",
				test = "maps nothing by itself at the update to 1.2: its first read's groups are known, a match only offered" } },
		},
	},
	{
		id = "R4",
		capability = "Mark the devices whose Control4 room differs from their Hue room's mapping; nothing moved",
		gate = { "auto" },
		paths = {
			{ auto = "a mark on the Lights, Scenes, Zone Lights and Motion Sensors rows at every refresh",
				proof = { spec = "tests/spec/roundtrip_spec.lua",
					-- The start of the test's text, which goes on to name a command removed in 2.0.
					test = "marks a light moved to another Control4 room on its Lights line" } },
			{ auto = "the same mark for every kind", proof = { module = "src/hue_bridge/bridge/owner.lua",
				find = "function owner:room_marks()" } },
		},
	},
	{
		id = "R5",
		capability = "New devices default to \"(mapped room)\"",
		gate = { "click" },
		paths = {
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "light:<rid>", Room = "mapped" }, via = "lights:add_light" },
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "group:<rid>", Room = "mapped" }, via = "zone_lights:add" },
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "scene:<rid>", Room = "mapped" }, via = "scenes:add_scene" },
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "sensor:<rid>", Room = "mapped" }, via = "motion:add" },
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "area:<rid>", Room = "mapped" }, via = "motion:add" },
			{ action = "Import All New" },
		},
	},

	-- Lights ---------------------------------------------------------------------
	{
		id = "L1",
		capability = "Add one light, in a chosen or the mapped room",
		gate = { "click" },
		paths = {
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "light:<rid>", Room = "mapped" }, via = "lights:add_light" },
		},
	},
	{
		id = "L2",
		capability = "Import every new light whose Hue room is mapped, and list the skipped ones",
		gate = { "click" },
		paths = {
			{ action = "Import All New" },
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "all:lights", Room = "mapped" }, via = "lights:import_new" },
		},
	},
	{
		id = "L3",
		capability = "A device deleted in Composer is remembered: listed as deleted, skipped by imports, Add Light "
			.. "brings it back",
		gate = { "auto", "click" },
		paths = {
			{ message = "HUE_GOODBYE" },
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "light:<rid>", Room = "mapped" }, via = "lights:add_light" },
			{ auto = "a delete in Composer (HUE_GOODBYE)", proof = { spec = "tests/spec/lights_spec.lua",
				test = "tombstones the entry, which Import skips and Add Light re-creates" } },
		},
	},
	{
		id = "L4",
		capability = "Point a gone or unbound light device at another light, keeping its name, room and programming",
		gate = { "click" },
		paths = {
			{ action = "Link Device", params = { "Device", "To" },
				pick = { Device = "dev:<device_id>", To = "light:<rid>" }, via = "lights:relink" },
		},
	},
	{
		id = "L5",
		capability = "Release a light device (it stays to be deleted; the light can be added again)",
		gate = { "click" },
		paths = {
			{ action = "Forget Device", params = { "Device", "Confirm" },
				pick = { Device = "dev:<device_id>", Confirm = "Yes, forget" }, via = "lights:forget" },
			{ message = "HUE_FORGET" },
			{ message = "HUE_FORGOTTEN", driver = "hue_light" },
		},
	},
	{
		id = "L6",
		capability = "Take over bound devices the bridge does not manage: by their persisted rid (automatic) or by "
			.. "name and identity (click)",
		gate = { "auto", "click" },
		paths = {
			{ action = "Link Device", params = { "Device", "To" },
				pick = { Device = "dev:suggested", To = "to:suggested" }, via = "lights:link_devices" },
			{ message = "HUE_HELLO" },
			{ auto = "a hello with a rid the registry lacks", proof = { spec = "tests/spec/lights_spec.lua",
				test = "auto-adopts exactly one bound device carrying a rid the registry lacks [Q 3]" } },
		},
	},
	{
		id = "L7",
		capability = "Lights row and list; Attention names what is new, missing, unbound, conflicting or named "
			.. "differently, with the action that fixes it",
		gate = { "auto" },
		paths = {
			{ property = "Lights", type = "DYNAMIC_LIST" },
			{ property = "Attention", type = "STRING" },
			{ auto = "every resync and event", proof = { spec = "tests/spec/lights_spec.lua",
				test = "#325: the row's one wording: imported and new always, missing, unbound and deleted only" } },
			{ auto = "every resync and event", proof = { spec = "tests/spec/lights_spec.lua",
				test = "counts the differences in Attention until adopted or accepted [Q 10]" } },
		},
	},
	{
		id = "L8",
		capability = "Light control: on/off, dimming, colour, colour temperature, Online, two-way state",
		gate = { "proxy" },
		paths = {
			{ proxy = "light_v2", driver = "hue_light" },
			{ connection = "LIGHT", id = 5001, driver = "hue_light" },
			{ connection = "Hue Bridge", id = 1, driver = "hue_light" },
			{ connection = "Hue Lights", id = 1 },
			{ proxy_command = "ON", driver = "hue_light" },
			{ proxy_command = "OFF", driver = "hue_light" },
			{ proxy_command = "TOGGLE", driver = "hue_light" },
			{ proxy_command = "SET_LEVEL", driver = "hue_light" },
			{ proxy_command = "RAMP_TO_LEVEL", driver = "hue_light" },
			{ proxy_command = "SET_BRIGHTNESS_TARGET", driver = "hue_light" },
			{ proxy_command = "SET_COLOR_TARGET", driver = "hue_light" },
			{ proxy_command = "SYNCHRONIZE", driver = "hue_light" },
			{ property = "Online", type = "STRING", driver = "hue_light" },
			{ message = "HUE_CONFIGURE", driver = "hue_light" },
			{ message = "HUE_STATE", driver = "hue_light" },
			{ message = "HUE_SET" },
			{ message = "HUE_DIM" },
			{ auto = "every stream event", proof = { spec = "tests/spec/roundtrip_spec.lua", test = "runs the whole loop" } },
			{ auto = "colour and temperature from Hue", proof = { spec = "tests/spec/light_driver_spec.lua",
				test = "maps xy colour to LIGHT_COLOR_CHANGED mode 0 and a CCT to mode 1" } },
			{ auto = "Hue-side level reports throttled", proof = { spec = "tests/spec/light_driver_spec.lua",
				test = "Hue-side level reports reach the proxy at most once a second, the last one exact" } },
		},
	},
	{
		id = "L9",
		capability = "Keypad Button Links, holds, LEDs and keypad settings",
		gate = { "prop" },
		paths = {
			{ proxy = "light_v2", driver = "hue_light" },
			{ connection = "Top Button Link", id = 200, driver = "hue_light" },
			{ connection = "Bottom Button Link", id = 201, driver = "hue_light" },
			{ connection = "Toggle Button Link", id = 202, driver = "hue_light" },
			{ proxy_command = "DO_PUSH", binding = 200, driver = "hue_light" },
			{ proxy_command = "DO_RELEASE", binding = 200, driver = "hue_light" },
			{ proxy_command = "DO_CLICK", binding = 202, driver = "hue_light" },
			{ proxy_command = "REQUEST_BUTTON_COLORS", binding = 201, driver = "hue_light" },
			{ proxy_command = "SET_BUTTON_COLOR", driver = "hue_light" },
			{ proxy_command = "SET_ALL_LED", driver = "hue_light" },
			{ auto = "LEDs follow the light", proof = { spec = "tests/spec/light_driver_spec.lua",
				test = "MATCH_LED_STATE follows on/off on 200, 201 and 202, with BUTTON_INFO to the proxy" } },
			{ auto = "the light's own button events", proof = { spec = "tests/spec/device_spec.lua",
				test = "a double tap sends CLICK_COUNT 2 once, and the second tap still changes nothing" } },
		},
	},
	{
		id = "L10",
		capability = "Raise Level By, Restore Saved Level (programming)",
		gate = { "prog" },
		paths = {
			{ command = "Raise Level By", params = { "Points", "Ramp (ms)" }, driver = "hue_light" },
			{ command = "Restore Saved Level", params = { "Ramp (ms)" }, driver = "hue_light" },
		},
	},
	{
		-- 1.5 (#435, docs/load-groups-design.md): the bridge's side. The light
		-- device's group commands (JOIN_GROUP, GROUP_SET_LEVEL, ...) arrive
		-- through its light_v2 proxy.
		id = "L11",
		capability = "Hue lights in Control4 load groups: the members' requests sent together, lamps that make up a "
			.. "whole Hue room or zone as one request, a hold lamp by lamp",
		gate = { "proxy", "auto" },
		paths = {
			{ proxy = "light_v2", driver = "hue_light" },
			-- The light device's side (§6.2): its memberships, the Load Groups
			-- row, and the group commands through its own paths.
			{ proxy_command = "JOIN_GROUP", driver = "hue_light" },
			{ proxy_command = "LEAVE_GROUP", driver = "hue_light" },
			{ proxy_command = "SET_GROUP_SYNC", driver = "hue_light" },
			{ proxy_command = "GROUP_SET_LEVEL", driver = "hue_light" },
			{ proxy_command = "SET_GROUP_LEVEL", driver = "hue_light" },
			{ proxy_command = "GROUP_RAMP_TO_LEVEL", driver = "hue_light" },
			{ proxy_command = "GROUP_START_RAMP", driver = "hue_light" },
			{ proxy_command = "GROUP_STOP_RAMP", driver = "hue_light" },
			{ property = "Load Groups", type = "STRING", driver = "hue_light" },
			{ message = "HUE_LOAD_GROUPS" },
			{ message = "HUE_SET" },
			{ message = "HUE_DIM" },
			{ auto = "a load group's commands reaching its Hue Light devices",
				proof = { spec = "tests/spec/load_group_roundtrip_spec.lua",
					test = "moves a load group that is a whole Hue zone with one grouped_light PUT, and others lamp by lamp" } },
			{ auto = "a load group command reaching several Hue lights (HUE_SET or HUE_DIM with group)",
				proof = { spec = "tests/spec/load_group_bridge_spec.lua",
					test = "sends the lamps of a whole Hue room as one grouped_light PUT, as soon as every member has sent" } },
			{ auto = "a load group's hold past its tenth lamp", proof = { spec = "tests/spec/load_group_bridge_spec.lua",
				test = "paces a load group's hold past the tenth lamp, its stops in the order of its starts" } },
		},
	},

	-- Zone lights ----------------------------------------------------------------
	{
		id = "Z1",
		capability = "A Hue zone or room as one Hue Light",
		gate = { "click" },
		paths = {
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "group:<rid>", Room = "mapped" }, via = "zone_lights:add" },
		},
	},
	{
		id = "Z2",
		capability = "Point a zone light at another zone or room",
		gate = { "click" },
		paths = {
			{ action = "Link Device", params = { "Device", "To" },
				pick = { Device = "dev:<device_id>", To = "group:<rid>" }, via = "zone_lights:relink" },
		},
	},
	{
		id = "Z3",
		capability = "Release a zone light",
		gate = { "click" },
		paths = {
			{ action = "Forget Device", params = { "Device", "Confirm" },
				pick = { Device = "dev:<device_id>", Confirm = "Yes, forget" }, via = "zone_lights:forget" },
		},
	},
	{
		id = "Z4",
		capability = "Zone Lights row",
		gate = { "auto" },
		paths = {
			{ property = "Zone Lights", type = "DYNAMIC_LIST" },
			{ auto = "every resync and event", proof = { spec = "tests/spec/zone_lights_spec.lua",
				test = "#325: the row's one wording: imported and new always, missing, unbound and deleted only" } },
		},
	},

	-- Names ----------------------------------------------------------------------
	{
		id = "N1",
		capability = "Rename every differing light, scene, zone light and motion device to its Hue name",
		gate = { "click" },
		paths = {
			{ action = "Resolve Names", params = { "Names" },
				pick = { Names = "names:hue_to_composer" }, via = "names:resolve" },
		},
	},
	{
		id = "N2",
		capability = "Rename one light, zone light or scene device",
		gate = { "click" },
		paths = {
			{ action = "Resolve Names", params = { "Names" }, pick = { Names = "<row>" }, via = "names:resolve" },
			{ property = "Hue Name", type = "STRING", driver = "hue_light" },
			{ property = "Hue Scene", type = "STRING", driver = "hue_scene" },
		},
	},
	{
		id = "N3",
		capability = "Keep the Composer names; Attention stays quiet until the Hue name changes again",
		gate = { "click" },
		paths = {
			{ action = "Resolve Names", params = { "Names" },
				pick = { Names = "names:composer_to_hue" }, via = "names:resolve" },
		},
	},
	{
		id = "N4",
		capability = "A Composer rename shows in Attention at once; Hue names cleaned",
		gate = { "auto" },
		paths = {
			{ property = "Attention", type = "STRING" },
			{ auto = "OnSystemEvent OnItemNameChanged", proof = { module = "src/hue_bridge/driver.lua",
				find = "data:find(\"OnItemNameChanged\", 1, true)" } },
			{ auto = "a rename in Composer", proof = { spec = "tests/spec/roundtrip_spec.lua", test = "runs the whole loop" } },
			{ auto = "Hue names cleaned", proof = { spec = "tests/spec/owner_spec.lua",
				test = "creates a device under the display name of its Hue name; the registry keeps Hue's" } },
		},
	},

	-- Scenes ---------------------------------------------------------------------
	{
		id = "S1",
		capability = "Add one scene, ordinary or time-of-day",
		gate = { "click" },
		paths = {
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "scene:<rid>", Room = "mapped" }, via = "scenes:add_scene" },
		},
	},
	{
		id = "S2",
		capability = "Add every scene of a room or zone",
		gate = { "click" },
		paths = {
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "f:scenes:<rid>", Room = "mapped" }, via = "scenes:add_all_of_group" },
		},
	},
	{
		id = "S3",
		capability = "Point a scene device at another scene",
		gate = { "click" },
		paths = {
			{ action = "Link Device", params = { "Device", "To" },
				pick = { Device = "dev:<device_id>", To = "scene:<rid>" }, via = "scenes:relink" },
		},
	},
	{
		id = "S4",
		capability = "Release a scene device; its hello is refused afterwards (hue_scene_forgotten)",
		gate = { "click" },
		paths = {
			{ action = "Forget Device", params = { "Device", "Confirm" },
				pick = { Device = "dev:<device_id>", Confirm = "Yes, forget" }, via = "scenes:forget" },
			{ message = "HUE_SCENE_FORGET" },
			{ message = "HUE_SCENE_FORGOTTEN", driver = "hue_scene" },
		},
	},
	{
		id = "S5",
		capability = "Scenes row; scene devices deleted in Composer remembered",
		gate = { "auto" },
		paths = {
			{ property = "Scenes", type = "DYNAMIC_LIST" },
			{ message = "HUE_SCENE_GOODBYE" },
			{ auto = "a delete in Composer (HUE_SCENE_GOODBYE)", proof = { spec = "tests/spec/scenes_spec.lua",
				test = "skips and lists scenes deleted in Composer; Add Scene re-creates one" } },
		},
	},
	{
		id = "S6",
		capability = "Scene device: recall, OFF, dimmer, Recall As, Keypad Follows, time-of-day, keypad",
		gate = { "prop" },
		paths = {
			{ property = "Recall As", type = "LIST", items = { "As set in Hue", "Static", "Dynamic" }, driver = "hue_scene" },
			{ property = "Keypad Follows", type = "LIST", items = { "Room/zone lights", "This scene" },
				driver = "hue_scene" },
			{ proxy = "light_v2", driver = "hue_scene" },
			{ connection = "Hue Bridge", id = 1, driver = "hue_scene" },
			{ connection = "Top Button Link", id = 200, driver = "hue_scene" },
			{ connection = "Bottom Button Link", id = 201, driver = "hue_scene" },
			{ connection = "Toggle Button Link", id = 202, driver = "hue_scene" },
			{ proxy_command = "ON", driver = "hue_scene" },
			{ proxy_command = "OFF", driver = "hue_scene" },
			{ proxy_command = "TOGGLE", driver = "hue_scene" },
			{ proxy_command = "SET_LEVEL", driver = "hue_scene" },
			{ proxy_command = "SET_BRIGHTNESS_TARGET", driver = "hue_scene" },
			{ proxy_command = "DO_CLICK", binding = 202, driver = "hue_scene" },
			{ proxy_command = "SET_ALL_LED", driver = "hue_scene" },
			{ message = "HUE_SCENE_CONFIGURE", driver = "hue_scene" },
			{ message = "HUE_SCENE_STATE", driver = "hue_scene" },
			{ message = "HUE_SCENE_GROUP", driver = "hue_scene" },
			{ message = "HUE_SCENE_RECALL" },
			{ message = "HUE_SCENE_OFF" },
			{ message = "HUE_SCENE_DIM" },
			{ message = "HUE_SCENE_LEVEL" },
		},
	},

	-- Motion ---------------------------------------------------------------------
	{
		id = "M1",
		capability = "Add one motion sensor",
		gate = { "click" },
		paths = {
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "sensor:<rid>", Room = "mapped" }, via = "motion:add" },
		},
	},
	{
		id = "M2",
		capability = "Add every new sensor whose room is mapped; skip likely replacements, unmapped and deleted "
			.. "ones, and list them",
		gate = { "click" },
		paths = {
			{ action = "Import All New" },
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "all:motion", Room = "mapped" }, via = "motion:import_new" },
		},
	},
	{
		id = "M3",
		capability = "Add a MotionAware area (Bridge Pro)",
		gate = { "click" },
		paths = {
			{ action = "Add From Hue", params = { "What", "Room" },
				pick = { What = "area:<rid>", Room = "mapped" }, via = "motion:add" },
		},
	},
	{
		id = "M4",
		capability = "Point a motion device at another sensor or area (missing, unbound, or unreachable for more "
			.. "than an hour)",
		gate = { "click" },
		paths = {
			{ action = "Link Device", params = { "Device", "To" },
				pick = { Device = "dev:<device_id>", To = "sensor:<rid>" }, via = "motion:relink" },
			{ action = "Link Device", params = { "Device", "To" },
				pick = { Device = "dev:<device_id>", To = "area:<rid>" }, via = "motion:relink" },
		},
	},
	{
		id = "M5",
		capability = "Release a motion device; its hello is refused afterwards (hue_motion_forgotten)",
		gate = { "click" },
		paths = {
			{ action = "Forget Device", params = { "Device", "Confirm" },
				pick = { Device = "dev:<device_id>", Confirm = "Yes, forget" }, via = "motion:forget" },
			{ message = "HUE_MOTION_FORGET" },
			{ message = "HUE_MOTION_FORGOTTEN", driver = "hue_motion" },
		},
	},
	{
		id = "M6",
		capability = "Tester diagnostics: the motion resources and ten minutes of reports, redacted",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:motion_log" } },
		},
	},
	{
		id = "M7",
		capability = "Ask the bridge again for one device's details and state",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "diag:refresh" } },
			{ message = "HUE_MOTION_HELLO" },
		},
	},
	{
		id = "M8",
		capability = "Fake motion or no motion, to test programming",
		gate = { "click" },
		paths = {
			{ action = "Test Motion Programming", driver = "hue_motion" },
		},
	},
	{
		id = "M9",
		capability = "Motion device: contact proxy, hold time, events, conditionals, temperature output, light "
			.. "level, battery; \"not supported\" on a v2 bridge",
		gate = { "auto", "prop", "prog" },
		paths = {
			{ proxy = "contactsingle_motionsensor", driver = "hue_motion" },
			{ connection = "Motion Sensor", id = 5001, driver = "hue_motion" },
			{ connection = "Hue Bridge", id = 1, driver = "hue_motion" },
			{ connection = "Temperature", id = 2, driver = "hue_motion" },
			{ proxy_command = "GET_STATE", driver = "hue_motion" },
			{ proxy_command = "GET_SENSOR_VALUE", binding = 2, driver = "hue_motion" },
			{ property = "Occupancy Hold Time (s)", type = "RANGED_INTEGER", driver = "hue_motion" },
			{ property = "Hue Motion", type = "STRING", driver = "hue_motion" },
			{ property = "Light Level", type = "STRING", driver = "hue_motion" },
			{ property = "Temperature", type = "STRING", driver = "hue_motion" },
			{ property = "Battery", type = "STRING", driver = "hue_motion" },
			{ property = "Online", type = "STRING", driver = "hue_motion" },
			{ property = "Enabled", type = "STRING", driver = "hue_motion" },
			{ event = "Light Level Changed", id = 1, driver = "hue_motion" },
			{ event = "Temperature Changed", id = 2, driver = "hue_motion" },
			{ event = "Battery Low", id = 3, driver = "hue_motion" },
			{ event = "Battery Normal", id = 4, driver = "hue_motion" },
			{ event = "Offline", id = 5, driver = "hue_motion" },
			{ event = "Online", id = 6, driver = "hue_motion" },
			{ event = "Switched Off In Hue", id = 7, driver = "hue_motion" },
			{ event = "Switched On In Hue", id = 8, driver = "hue_motion" },
			{ conditional = "BOOL_ONLINE", id = 0, driver = "hue_motion" },
			{ conditional = "BOOL_ENABLED", id = 1, driver = "hue_motion" },
			{ conditional = "BOOL_BATTERY_LOW", id = 2, driver = "hue_motion" },
			{ conditional = "NUMBER_LIGHT_LEVEL", id = 3, driver = "hue_motion" },
			{ conditional = "NUMBER_TEMPERATURE_C", id = 4, driver = "hue_motion" },
			{ conditional = "NUMBER_BATTERY_LEVEL", id = 5, driver = "hue_motion" },
			{ message = "HUE_MOTION_CONFIGURE", driver = "hue_motion" },
			{ message = "HUE_MOTION_STATE", driver = "hue_motion" },
			{ auto = "battery events from Hue", proof = { spec = "tests/spec/motion_driver_spec.lua",
				test = "fires Battery Low when Hue's battery state becomes low or critical, Battery Normal when normal again" } },
			{ auto = "a v2 bridge answers MotionAware with 503", proof = { spec = "tests/spec/motion_spec.lua",
				test = "#318: a 503 on the area types (a Hue Bridge v2) means none too" } },
		},
	},
	{
		id = "M10",
		capability = "Motion Sensors row; a low battery in Attention",
		gate = { "auto" },
		paths = {
			{ property = "Motion Sensors", type = "DYNAMIC_LIST" },
			{ property = "Attention", type = "STRING" },
			{ message = "HUE_MOTION_GOODBYE" },
			{ auto = "every resync and event", proof = { spec = "tests/spec/motion_roundtrip_spec.lua",
				test = "shows the sensors and areas in the Motion Sensors row, and a low battery in Attention" } },
		},
	},
	-- Hue automation audit (1.5, #280, docs/hue-automation-audit-design.md) ------
	{
		id = "A1",
		capability = "Hue Automations row and Attention items: Hue automations that act on Control4 lights",
		gate = { "auto" },
		paths = {
			{ property = "Hue Automations", type = "DYNAMIC_LIST" },
			{ property = "Attention", type = "STRING" },
			{ auto = "every full resync and event", proof = { spec = "tests/spec/automations_roundtrip_spec.lua",
				test = "lists a conflicting Hue automation in the row and in Attention" } },
		},
	},
	{
		id = "A2",
		capability = "Disable, Restore, Keep and Stop keeping a Hue automation",
		gate = { "click" },
		paths = {
			{ action = "Hue Automations", params = { "Automation" } },
			{ auto = "a click", proof = { spec = "tests/spec/automations_roundtrip_spec.lua",
				test = "disables a conflicting automation from the action and restores it" } },
		},
	},

	-- Entertainment areas and syncing (2.0, #514, docs/hdmi-sync-stage1-design.md §4) ----
	{
		id = "E1",
		capability = "Entertainment Areas row: every Hue entertainment area, its lamps, and which of them sync now "
			.. "and with what",
		gate = { "auto" },
		paths = {
			{ property = "Entertainment Areas", type = "STRING" },
			{ auto = "every read of the areas and every entertainment event", proof = {
				module = "src/hue_bridge/driver.lua", find = 'prop("Entertainment Areas", state.entertainment:row())' } },
		},
	},
	{
		id = "E2",
		capability = "Sync Started and Sync Stopped for any streamer (a sync box or Hue's own Sync apps) on an "
			.. "entertainment area, the area in Last Action (O10)",
		gate = { "auto", "prog" },
		paths = {
			{ event = "Sync Started", id = 1 },
			{ event = "Sync Stopped", id = 2 },
			{ auto = "an area's status turns active or inactive", proof = { module = "src/hue_bridge/driver.lua",
				find = "C4:FireEventByID(started and 1 or 2)" } },
		},
	},
	{
		id = "E3",
		capability = "When a sync ends, put its lamps back as they were before it started, or leave them as Hue "
			.. "decides (O11)",
		gate = { "prop", "auto" },
		paths = {
			-- #613 (DD10): a third item; the first two keep their text and meaning.
			{ property = "After A Sync Ends", type = "LIST", items = { "Put the lights back", "As Hue decides",
				"Put each lamp back only" } },
			-- The settle time of the restore, a constant of the module (§4.3).
			{ auto = "an area stops streaming", proof = { module = "src/hue_bridge/bridge/entertainment.lua",
				find = "RESTORE_AFTER_S" } },
		},
	},
	-- The Hue Sync Box driver (2.0 beta stage 2, #534, docs/hdmi-sync-stage2-design.md §4, §5).
	{
		id = "E4",
		capability = "Pair a Hue Sync Box, found on the network or at a typed address: its identity over the "
			.. "pinned chain, then its button held within 2 minutes; the box's rows fill",
		gate = { "click" },
		paths = {
			{ action = "Pair Sync Box", params = { "Box", "Address" }, driver = "hue_syncbox" },
			{ action = "Pair Sync Box", params = { "Box", "Address" }, pick = { Box = "address" },
				driver = "hue_syncbox" },
			{ property = "Sync Box", type = "STRING", driver = "hue_syncbox" },
			{ property = "Model", type = "STRING", driver = "hue_syncbox" },
			{ property = "Firmware", type = "STRING", driver = "hue_syncbox" },
			{ property = "Box ID", type = "STRING", driver = "hue_syncbox" },
			{ property = "Box Address", type = "STRING", driver = "hue_syncbox" },
			{ auto = "the button held while the window is open", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "checks the box, counts the window down every 10 s, then pairs, fills the rows and polls" } },
		},
	},
	{
		id = "E5",
		capability = "Find Hue sync boxes on the network (mDNS, local only, each proven by its identity): at "
			.. "first load, on Pair Sync Box and every hour while none is paired",
		gate = { "auto" },
		paths = {
			{ auto = "first load, Pair Sync Box, hourly", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "searches the network at first load and every hour while unpaired" } },
			{ auto = "a box answers the search", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "lists a box the search found once its identity answered, and counts it in Status" } },
		},
	},
	{
		id = "E6",
		capability = "Forget a sync box's pairing: its registration deleted on the box, the token gone, Box "
			.. "Address kept, the device kept",
		gate = { "click" },
		paths = {
			{ action = "Forget Pairing", params = { "Confirm" }, pick = { Confirm = "Yes" }, driver = "hue_syncbox" },
			{ auto = "Forget Pairing, Yes", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "deletes the registration, clears the rows but Box Address, stops polling and says goodbye" } },
		},
	},
	{
		id = "E7",
		capability = "The sync box's state, read every few seconds: sync, inputs, bridge link, its own input "
			.. "switching and its wiring (in line, behind a receiver, a receiver's second output)",
		gate = { "auto" },
		paths = {
			{ property = "Status", type = "STRING", driver = "hue_syncbox" },
			{ property = "Sync", type = "STRING", driver = "hue_syncbox" },
			{ property = "Inputs", type = "STRING", driver = "hue_syncbox" },
			{ property = "Bridge Link", type = "STRING", driver = "hue_syncbox" },
			{ property = "Input Switching", type = "STRING", driver = "hue_syncbox" },
			{ property = "Wiring", type = "STRING", driver = "hue_syncbox" },
			{ auto = "every read of the box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "follows a change the box made by itself at the next read (EC B23)" } },
			{ auto = "a standalone box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "refuses a standalone HSB3 in Status (O2)" } },
		},
	},
	{
		id = "E8",
		capability = "A sync box offline after 5 minutes without an answer and online at the first good read, "
			.. "the outage kept across a restart",
		gate = { "auto" },
		paths = {
			{ property = "Online", type = "STRING", driver = "hue_syncbox" },
			{ auto = "300 s without an answer", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "goes offline after 5 minutes without an answer and online at the first good read" } },
			{ auto = "a restart during an outage", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "keeps an outage's time across a restart and reports it once" } },
		},
	},
	{
		id = "E9",
		capability = "Follow the paired sync box to a new address once its identity proved it there; send no "
			.. "token where another device answers",
		gate = { "auto" },
		paths = {
			{ auto = "the box found at another address", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "follows the box to a new address the search finds, after the identity proved it (EC B11)" } },
			{ auto = "another device at the address", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "sends no token where another device answers, and says so (EC B12)" } },
		},
	},
	{
		id = "E10",
		capability = "A sync box that forgot the registration: said in Status and Last Action, the token kept, "
			.. "the box asked again after 5 and 15 minutes and an hour",
		gate = { "auto" },
		paths = {
			{ auto = "a 401 or 403 from the proven box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "says so after re-checking the identity, keeps the token, and asks again after 5 minutes" } },
		},
	},
	{
		id = "E11",
		capability = "Sync box Diagnostics: check the box now, read everything now, the raw state in the Lua "
			.. "output with every secret field redacted",
		gate = { "click" },
		paths = {
			{ action = "Diagnostics", params = { "What" }, pick = { What = "Check the box now" },
				driver = "hue_syncbox" },
			{ action = "Diagnostics", params = { "What" }, pick = { What = "Read everything from the box now" },
				driver = "hue_syncbox" },
			{ action = "Diagnostics", params = { "What" }, pick = { What = "Show the box's raw state in the Lua output" },
				driver = "hue_syncbox" },
			{ auto = "the raw state", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "prints the raw state with every secret field redacted" } },
		},
	},
	{
		id = "E12",
		capability = "The sync box device is an AV switch with four UI Buttons and its HDMI connections; every "
			.. "proxy command is logged with every parameter",
		gate = { "proxy" },
		paths = {
			{ proxy = "avswitch", driver = "hue_syncbox" },
			{ proxy = "uibutton", driver = "hue_syncbox" },
			{ connection = "Hue Sync Box", id = 5001, driver = "hue_syncbox" },
			{ connection = "Hue Sync", id = 5002, driver = "hue_syncbox" },
			{ connection = "Sync Brighter", id = 5003, driver = "hue_syncbox" },
			{ connection = "Sync Dimmer", id = 5004, driver = "hue_syncbox" },
			{ connection = "Sync Intensity", id = 5005, driver = "hue_syncbox" },
			{ proxy_command = "ON", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "OFF", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "SET_INPUT", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "DISCONNECT_OUTPUT", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "BINDING_CHANGE_ACTION", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "SELECT", binding = 5002, driver = "hue_syncbox" },
			{ auto = "a proxy command", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "logs every proxy command with every parameter, and takes a UI Button press as its command" } },
		},
	},
	{
		id = "E13",
		capability = "The sync box's link to the Hue Bridge: hello and goodbye, the bridge's areas and stream "
			.. "changes taken only as hints (C5, #483)",
		gate = { "auto" },
		paths = {
			{ connection = "Hue Bridge", id = 1, driver = "hue_syncbox" },
			{ message = "HUE_SYNCBOX_CONFIGURE", driver = "hue_syncbox" },
			{ message = "HUE_SYNCBOX_AREA", driver = "hue_syncbox" },
			-- Stage 4 (#568, §6): the take-over's answer, and the bridge's request
			-- for a hello after its restart.
			{ message = "HUE_SYNCBOX_STOPPED", driver = "hue_syncbox" },
			{ message = "HUE_SYNCBOX_ASK_HELLO", driver = "hue_syncbox" },
			{ auto = "an AREA, the bridge's ASK_HELLO", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "says its sync state after an AREA, and hello again when the bridge asks for it" } },
			{ auto = "a bridge hint", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "reads the box at once on an AREA and marks a CONFIGURE that names another bridge" } },
			{ auto = "late init and a binding", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "checks the identity with the stored id, then polls, and says hello to the bridge" } },
		},
	},
	-- 2.0 beta stage 3 (#557, docs/hdmi-sync-stage3-design.md §5; contracts C4; design 5.2, 5.3, 5.8).
	{
		id = "E14",
		capability = "Control4 routes through the sync box: ON, SET_INPUT, OFF and DISCONNECT_OUTPUT become writes "
			.. "through one queue, confirmed to the proxy only when a read shows them, tried 4 times 2 s apart, "
			.. "else answered as undelivered in Last Action",
		gate = { "proxy" },
		paths = {
			{ proxy_command = "ON", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "SET_INPUT", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "OFF", binding = 5001, driver = "hue_syncbox" },
			{ proxy_command = "DISCONNECT_OUTPUT", binding = 5001, driver = "hue_syncbox" },
			{ auto = "a source routed through the box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "routes a source in line: wakes, switches and syncs, then confirms INPUT_OUTPUT_CHANGED after "
					.. "the read" } },
			{ auto = "an input the box did not take", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "tries an input the box did not take 4 times 2 s apart, then says it was not switched" } },
		},
	},
	{
		id = "E15",
		capability = "Each HDMI input's sync mode in line: Automatic (by the input's type in the Hue Sync app, "
			.. "a Listen route to music), Video, Game, Music or Do not sync",
		gate = { "prop" },
		paths = {
			{ property = "HDMI 1 Sync Mode", type = "LIST",
				items = { "Automatic", "Video", "Game", "Music", "Do not sync" }, driver = "hue_syncbox" },
			{ property = "HDMI 2 Sync Mode", type = "LIST",
				items = { "Automatic", "Video", "Game", "Music", "Do not sync" }, driver = "hue_syncbox" },
			{ property = "HDMI 3 Sync Mode", type = "LIST",
				items = { "Automatic", "Video", "Game", "Music", "Do not sync" }, driver = "hue_syncbox" },
			{ property = "HDMI 4 Sync Mode", type = "LIST",
				items = { "Automatic", "Video", "Game", "Music", "Do not sync" }, driver = "hue_syncbox" },
			{ auto = "a route through an input", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "syncs in each input's own mode, and only switches an input set to Do not sync" } },
		},
	},
	-- #602 (docs/syncbox-awake-design.md 3.1, 3.2), a decision of the owner
	-- (2026-12-03, AQ2 of 2026-12-04): the box rests awake. The At Room Off
	-- and When The Source Leaves The Box properties were removed (2.0 has
	-- shipped only as betas; properties may go in an update), and Room Off and
	-- a source that leaves the box stop syncing and keep the picture.
	{
		id = "E16",
		capability = "What Room Off and a source that leaves the box do to the sync box: stop syncing and keep the "
			.. "picture, the box awake (the At Room Off and When The Source Leaves The Box properties removed, #602)",
		gate = { "auto" },
		paths = {
			{ auto = "Room Off", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "stops syncing and leaves the box awake at Room Off, in either order of OFF and DISCONNECT_OUTPUT" } },
			{ auto = "a source that leaves the box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "stops syncing and keeps the picture when the source leaves the box" } },
			{ auto = "an install that had Power save", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "drops At Room Off and When The Source Leaves The Box: no rows, and an old stored Power save" } },
		},
	},
	{
		id = "E17",
		capability = "Follow a Control4 room: on a receiver's second output its power and source drive the "
			.. "sync box; behind a receiver its source sets the sync mode; the device's own room by default",
		gate = { "prop", "auto" },
		paths = {
			{ property = "Follow Room", type = "DYNAMIC_LIST", driver = "hue_syncbox" },
			{ auto = "the followed room's power and source", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "follows the room on a receiver's second output: wakes and syncs on a source, stops syncing at "
					.. "Room Off" } },
			{ auto = "the followed room's source behind a receiver", proof = {
				spec = "tests/spec/syncbox_driver_spec.lua",
				test = "takes the sync mode from the followed room's source behind a receiver" } },
		},
	},
	{
		id = "E18",
		capability = "Each source's sync mode behind a receiver and on a second output: Automatic (Listen to "
			.. "music, a game console guessed from its driver, else video), Video, Game, Music or Do not sync",
		gate = { "click" },
		paths = {
			{ action = "Set Source Sync Mode", params = { "Source", "Mode" }, driver = "hue_syncbox" },
			{ action = "Set Source Sync Mode", params = { "Source", "Mode" }, pick = { Mode = "Game" },
				driver = "hue_syncbox" },
			{ property = "Source Sync Modes", type = "STRING", driver = "hue_syncbox" },
			{ auto = "Set Source Sync Mode", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "keeps a source's sync mode from Set Source Sync Mode and shows it in Source Sync Modes" } },
		},
	},
	{
		id = "E19",
		capability = "Only the sync box's settings that apply to its wiring are shown, switched when the box's "
			.. "wiring changes",
		gate = { "auto" },
		paths = {
			{ auto = "late init and every read of the wiring", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "shows only the settings of the box's wiring and switches them when the wiring changes" } },
		},
	},
	{
		id = "E20",
		capability = "Offers, never applied by themselves: the room whose picture runs through the sync box "
			.. "behind a receiver (W20), a replaced source's sync mode for the device that replaced it (W21)",
		gate = { "offered" },
		paths = {
			{ auto = "a SET_INPUT behind a receiver", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "offers the room whose picture runs through the box behind a receiver, once, without following it" } },
			{ auto = "a source replaced in Composer", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "offers a replaced source's mode to the device that replaced it, and moves it on a click" } },
			{ action = "Set Source Sync Mode", params = { "Source", "Mode" }, driver = "hue_syncbox" },
			{ property = "Follow Room", type = "DYNAMIC_LIST", driver = "hue_syncbox" },
		},
	},

	-- 2.0 beta stage 4 (#568, docs/hdmi-sync-stage4-design.md; contracts C1.4 to C1.9; design 5.3 to 5.6, 7.3, 8).
	{
		id = "E21",
		capability = "Program the sync box: start, stop or toggle sync, its mode, intensity (set or next) and "
			.. "brightness (set or adjust), its entertainment area, several at once in one write, wake, and an HDMI "
			.. "input the room does not follow; Power Save kept for old programming, refused since #602",
		gate = { "prog" },
		paths = {
			{ command = "Start Sync", driver = "hue_syncbox" },
			{ command = "Stop Sync", driver = "hue_syncbox" },
			{ command = "Toggle Sync", driver = "hue_syncbox" },
			{ command = "Set Sync Mode", params = { "Mode" }, driver = "hue_syncbox" },
			{ command = "Set Intensity", params = { "Intensity" }, driver = "hue_syncbox" },
			{ command = "Next Intensity", driver = "hue_syncbox" },
			{ command = "Set Brightness", params = { "Brightness" }, driver = "hue_syncbox" },
			{ command = "Adjust Brightness", params = { "Step" }, driver = "hue_syncbox" },
			{ command = "Set Entertainment Area", params = { "Area" }, driver = "hue_syncbox" },
			{ command = "Apply Sync Settings", params = { "Mode", "Intensity", "Brightness", "Area", "Start" },
				driver = "hue_syncbox" },
			{ command = "Power Save", driver = "hue_syncbox" },
			{ command = "Wake", driver = "hue_syncbox" },
			{ command = "Select HDMI Input", params = { "Input" }, driver = "hue_syncbox" },
			{ auto = "a programming command", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "runs the commands through the box's one queue: Apply Sync Settings as one PUT, the area by name" } },
		},
	},
	{
		id = "E22",
		capability = "The sync box's events, conditionals and variables: sync started or stopped, mode, intensity, "
			.. "brightness, HDMI input and area changed, sync taken over, powered on, power save, online, offline; "
			.. "each variable set before its event, none fired at a restart for a value that did not change",
		gate = { "prog", "auto" },
		paths = {
			{ event = "Sync Started", id = 1, driver = "hue_syncbox" },
			{ event = "Sync Stopped", id = 2, driver = "hue_syncbox" },
			{ event = "Sync Mode Changed", id = 3, driver = "hue_syncbox" },
			{ event = "Intensity Changed", id = 4, driver = "hue_syncbox" },
			{ event = "Brightness Changed", id = 5, driver = "hue_syncbox" },
			{ event = "HDMI Input Changed", id = 6, driver = "hue_syncbox" },
			{ event = "Entertainment Area Changed", id = 7, driver = "hue_syncbox" },
			{ event = "Sync Taken Over", id = 8, driver = "hue_syncbox" },
			{ event = "Powered On", id = 9, driver = "hue_syncbox" },
			{ event = "Power Save", id = 10, driver = "hue_syncbox" },
			{ event = "Online", id = 11, driver = "hue_syncbox" },
			{ event = "Offline", id = 12, driver = "hue_syncbox" },
			-- LIST_SYNC_MODE (1), LIST_INTENSITY (2), LIST_HDMI_INPUT (3) and
			-- NUMBER_BRIGHTNESS (4) answer false to the probe's VALUE "0" on a
			-- fresh driver, which ledger_spec.lua's send() keeps as nil (`ok and
			-- value or nil`); they join here once it keeps a false. The driver
			-- spec checks all seven ("answers the conditionals of C1.8").
			{ conditional = "BOOL_SYNC_ACTIVE", id = 0, driver = "hue_syncbox" },
			{ conditional = "BOOL_POWERED_ON", id = 5, driver = "hue_syncbox" },
			{ conditional = "BOOL_ONLINE", id = 6, driver = "hue_syncbox" },
			{ auto = "TestCondition", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "answers the conditionals of C1.8 from the variables" } },
			{ auto = "every read of the box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "sets each variable before the event that reports its change, and fires none again at a restart" } },
			{ auto = "the first read", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "adds the eleven variables in C1.9's order in OnDriverInit, and takes the first read as a baseline" } },
			{ auto = "an outage", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "fires Offline after 5 minutes without an answer and Online when the box answers again" } },
		},
	},
	{
		id = "E23",
		capability = "The Watch-menu buttons: Hue Sync toggles sync, Sync Brighter and Sync Dimmer step the "
			.. "brightness by 10 points, Sync Intensity steps the intensity; Hue Sync's and Sync Intensity's icons "
			.. "show the state",
		gate = { "proxy" },
		paths = {
			{ proxy_command = "SELECT", binding = 5002, driver = "hue_syncbox" },
			{ proxy_command = "SELECT", binding = 5003, driver = "hue_syncbox" },
			{ proxy_command = "SELECT", binding = 5004, driver = "hue_syncbox" },
			{ proxy_command = "SELECT", binding = 5005, driver = "hue_syncbox" },
			{ auto = "a press, a read", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "toggles sync, steps the brightness by 10 and the intensity by one, and shows the state in the icons" } },
		},
	},
	-- #603 (docs/syncbox-levels-design.md 2.1, 3, 9.4), a decision of the
	-- owner (2026-12-03, LQ1 of 2026-12-04 on #606): stage 4's time-of-day
	-- periods and their ten properties were removed (2.0 has shipped only as
	-- betas; properties may go in an update). Each time a room turns on and
	-- Control4 syncs, the box gets full brightness and intensity once; a
	-- change from the Hue app, the box or programming stays for the session.
	{
		id = "E24",
		capability = "Full sync brightness (200 %) and intensity (Intense in video, game and music) once per room "
			.. "session, a change from the Hue app, the box or programming kept until the room turns off (the "
			.. "periods and their properties removed, #603)",
		gate = { "auto" },
		paths = {
			{ auto = "a Control4 sync start that lands after the room turned on", proof = {
				spec = "tests/spec/syncbox_driver_spec.lua",
				test = "sets full brightness and intensity once per room session" } },
		},
	},
	-- #602 (docs/syncbox-awake-design.md 4.9), a decision of the owner (AQ1,
	-- AQ5 of 2026-12-04): the box's own automations are kept off by the driver
	-- itself, no click; "Let Control4 choose inputs" and its Restore left Sync
	-- Box Settings, which keeps the wiring offer and the names' choices.
	{
		id = "E25",
		capability = "The sync box's own automations (its power save triggers, input switching and auto-sync) "
			.. "kept off by the driver and shown on Input Switching, put back by Forget Pairing; the wiring and the "
			.. "box's name offered in Sync Box Settings while they wait for a click",
		gate = { "auto", "offered", "click" },
		paths = {
			{ action = "Sync Box Settings", params = { "What" }, driver = "hue_syncbox" },
			{ property = "Input Switching", type = "STRING", driver = "hue_syncbox" },
			{ auto = "two reads after pairing or a start, and any read that shows one back on", proof = {
				spec = "tests/spec/syncbox_driver_spec.lua",
				test = "turns the box's own automations off by itself after two reads, and again when one comes back on" } },
			{ auto = "Forget Pairing", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "puts the box's own settings back at Forget Pairing, read back, before the registration goes" } },
		},
	},
	{
		id = "E26",
		capability = "The sync box's entertainment area: picked from the box's areas by name, or by programming; "
			.. "an area deleted in Hue said, its same-name successor offered once, never picked by itself",
		gate = { "prop", "prog", "auto" },
		paths = {
			{ property = "Entertainment Area", type = "DYNAMIC_LIST", driver = "hue_syncbox" },
			{ command = "Set Entertainment Area", params = { "Area" }, driver = "hue_syncbox" },
			{ auto = "a pick", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "lists the box's areas by name and writes hueTarget on a pick, firing Entertainment Area Changed" } },
			{ auto = "an area made anew in Hue", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "says an area deleted in Hue, and offers its same-name successor without picking it" } },
		},
	},
	{
		id = "E27",
		capability = "The sync box's name both ways: a rename in Composer renames the box, a rename in the Hue "
			.. "Sync app renames the device, with the loop guards of 1.2",
		gate = { "auto" },
		paths = {
			{ auto = "a rename on either side", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "renames the box after a rename in Composer, and the device after a rename in the Hue Sync app" } },
		},
	},
	{
		id = "E28",
		capability = "Take over another app's sync: a sync start refused with code 16 has the Hue Bridge stop the "
			.. "area's stream, then syncs and fires Sync Taken Over; never from another box of this project (W10)",
		gate = { "auto" },
		paths = {
			{ message = "HUE_SYNCBOX_STOPPED", driver = "hue_syncbox" },
			{ event = "Sync Taken Over", id = 8, driver = "hue_syncbox" },
			{ auto = "code 16 at a sync start", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "asks the bridge to stop another app's stream on code 16, then syncs and fires Sync Taken Over" } },
			{ auto = "another box of this project streams", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "takes nothing from another box of this project (W10) and says which box streams" } },
		},
	},
	{
		id = "E29",
		capability = "Sync that survives an HDMI resync (#586): a sync Control4 started is held through the blackout "
			.. "of an HDR, frame-rate, screensaver or receiver change the box's readings show, and started once again; "
			.. "a stop with no such sign is let go and offered back with Resume Sync Now; a deliberate stop is never "
			.. "fought; When Sync Ends By Itself, the Sync Interruptions row, and the events Sync Interrupted, Sync "
			.. "Resumed and Sync Resume Given Up",
		gate = { "prop", "prog", "auto", "offered" },
		paths = {
			{ property = "When Sync Ends By Itself", type = "LIST", items = { "Resume after an HDMI change only",
				"Resume unless someone stopped it", "Leave it" }, driver = "hue_syncbox" },
			{ property = "Sync Interruptions", type = "STRING", driver = "hue_syncbox" },
			{ event = "Sync Interrupted", id = 13, driver = "hue_syncbox" },
			{ event = "Sync Resumed", id = 14, driver = "hue_syncbox" },
			{ event = "Sync Resume Given Up", id = 15, driver = "hue_syncbox" },
			{ action = "Sync Box Settings", params = { "What" }, driver = "hue_syncbox" },
			{ auto = "an HDMI resync", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "holds a sync through an HDMI resync and starts it once again: no Sync Stopped, SYNC_ACTIVE stays 1" } },
			{ auto = "a stop with no sign of an HDMI change", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "lets a stop with no sign of an HDMI change go after one silent read, offers Resume Sync Now" } },
			{ auto = "a Control4 stop", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "hears a Control4 stop at once: keeping false to the bridge before the box stops" } },
		},
	},
	-- #602 (docs/syncbox-awake-design.md 4 to 8): the box rests awake.
	{
		id = "E30",
		capability = "The sync box rests awake (#602): a box that sleeps anyway is woken; a sync with no picture is "
			.. "shown and repaired, by an input re-seat and, when that does not bring the picture, a few seconds of "
			.. "power save on the wired input; Fix Sync Picture, an action and a programming command, runs that "
			.. "repair once; an input someone else selects during a film is put back; a sync Control4 did not ask "
			.. "for while the room is off is stopped; Sync Ready, its events, its conditional and Get Ready for "
			.. "scenes that wait for the box",
		gate = { "auto", "prog", "offered" },
		paths = {
			{ command = "Get Ready", driver = "hue_syncbox" },
			{ command = "Fix Sync Picture", driver = "hue_syncbox" },
			{ action = "Fix Sync Picture", driver = "hue_syncbox" },
			{ event = "Sync Ready", id = 16, driver = "hue_syncbox" },
			{ event = "Sync Not Ready", id = 17, driver = "hue_syncbox" },
			{ conditional = "BOOL_SYNC_READY", id = 7, driver = "hue_syncbox" },
			{ action = "Sync Box Settings", params = { "What" }, driver = "hue_syncbox" },
			{ auto = "a box asleep", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "wakes a box asleep at the driver's start after two reads 10 s apart, alone, and says why" } },
			{ auto = "a sync with no picture", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "cures a sync with no picture after a start into an input at risk" } },
			{ auto = "an input moved during a session", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "puts back an input someone else selects during a session, in one line with the guard's" } },
			{ auto = "a sync against an off plan", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "stops a sync Control4 did not ask for while the room is off, and never one Control4 started" } },
			{ auto = "Ready", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "raises Sync Ready on two reads 2 s apart, and Sync Not Ready for a sleep outside Control4" } },
			{ auto = "Get Ready", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "gets the box ready on Get Ready: the wake alone, then Control4's input, no sync" } },
		},
	},
	-- 2.0 #613 and #609 (docs/syncbox-restore-design.md): the room session's
	-- return, the wall device's ambient sensor, the stored modes' lifecycle.
	{
		id = "E31",
		capability = "The room comes back as it was before the film: the Hue or Advanced Lighting scene, or the "
			.. "lamps' default by the room's light, held when the room powers on or a Navigator starts a sync and "
			.. "returned when it powers off or a Navigator stops it; the fades and the warm white's level; Last "
			.. "Put-Back, Held Room State and the event Lights Put Back with its two variables",
		gate = { "prop", "auto", "prog" },
		paths = {
			{ property = "After A Sync Ends", type = "LIST", items = { "Put the lights back", "As Hue decides",
				"Put each lamp back only" } },
			{ property = "Lights Come Up Over (s)", type = "RANGED_INTEGER" },
			{ property = "Lights Fade Away Over (s)", type = "RANGED_INTEGER" },
			{ property = "Warm White Level (%)", type = "RANGED_INTEGER" },
			{ property = "Last Put-Back", type = "STRING" },
			{ property = "Held Room State", type = "STRING" },
			{ event = "Lights Put Back", id = 3 },
			{ message = "HUE_SYNCBOX_ROOM" },
			{ auto = "the box's room_on and room_off", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "captures a Hue scene at room_on, puts nothing back at the stream's stop, and recalls it at "
					.. "room_off" } },
			{ auto = "an Advanced Lighting scene held", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "activates a captured Advanced Lighting scene once at room_off through the agent, its lamp "
					.. "given no PUT" } },
			{ auto = "the box's four moments", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "tells the bridge user_enable and user_disable from the Navigator's press and from programming" } },
		},
	},
	{
		id = "E32",
		capability = "One wall dimmer's or switch's ambient sensor, bound to the sync box, says whether the room is "
			.. "bright or dim for the lamps' default after a sync (optional; unbound changes nothing)",
		gate = { "prop", "auto" },
		paths = {
			{ property = "Ambient Bright From", type = "RANGED_INTEGER", driver = "hue_syncbox" },
			{ connection = "Ambient Light Level (Follower)", id = 6000, driver = "hue_syncbox" },
			{ message = "AMBIENT_LIGHT_LEVEL", driver = "hue_syncbox" },
			{ auto = "a reading from the bound device", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "routes AMBIENT_LIGHT_LEVEL to the ambient module once the connection is bound, and sends its "
					.. "verdict" } },
		},
	},
	{
		id = "E33",
		capability = "A source replaced, renamed or restored from a backup keeps its Source Sync Mode where that is "
			.. "safe and is offered the old mode where it is not; a held mode kept, an offer declined, the gone "
			.. "sources forgotten, each on a click",
		gate = { "offered", "click" },
		paths = {
			{ action = "Set Source Sync Mode", params = { "Source", "Mode" }, driver = "hue_syncbox" },
			{ auto = "the project's changes", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "registers OnItemAdded and OnItemRemoved too, and reconciles the stored modes a second after "
					.. "each event" } },
			{ auto = "a stored mode whose id names another device", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "holds a stored mode whose id names another device at start, says so in Status, and keeps it "
					.. "on a click" } },
			{ auto = "an offer declined, the gone forgotten", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "declines an offer until the next start, and forgets the gone sources on a click" } },
		},
	},

	-- Every driver ---------------------------------------------------------------
	{
		id = "G1",
		capability = "Every action's result in Last Action, wrapped onto rows (2) to (6)",
		gate = {},
		paths = {
			{ property = "Last Action", type = "STRING" },
			{ property = "Last Action (2)", type = "STRING" },
			{ property = "Last Action (3)", type = "STRING" },
			{ property = "Last Action (4)", type = "STRING" },
			{ property = "Last Action (5)", type = "STRING" },
			{ property = "Last Action (6)", type = "STRING" },
			{ property = "Last Action", type = "STRING", driver = "hue_light" },
			{ property = "Last Action", type = "STRING", driver = "hue_scene" },
			{ property = "Last Action", type = "STRING", driver = "hue_motion" },
			{ property = "Last Action", type = "STRING", driver = "hue_syncbox" },
			{ property = "Last Action (2)", type = "STRING", driver = "hue_syncbox" },
			{ property = "Last Action (6)", type = "STRING", driver = "hue_syncbox" },
			{ auto = "a long result on the sync box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "says the registration stays on the box when the box does not answer" } },
			{ auto = "a long result", proof = { spec = "tests/spec/drivers_spec.lua",
				test = "word-wraps a long Last Action onto its continuation rows and hides them again" } },
		},
	},
	{
		id = "G2",
		capability = "Debug Mode, Driver Version and the Documentation tab (with the changelog) on every driver",
		gate = { "prop" },
		paths = {
			{ property = "Debug Mode", type = "LIST", items = { "Off", "On" } },
			{ property = "Debug Mode", type = "LIST", items = { "Off", "On" }, driver = "hue_light" },
			{ property = "Debug Mode", type = "LIST", items = { "Off", "On" }, driver = "hue_scene" },
			{ property = "Debug Mode", type = "LIST", items = { "Off", "On" }, driver = "hue_motion" },
			{ property = "Debug Mode", type = "LIST", items = { "Off", "On" }, driver = "hue_syncbox" },
			{ property = "Driver Version", type = "STRING" },
			{ property = "Driver Version", type = "STRING", driver = "hue_light" },
			{ property = "Driver Version", type = "STRING", driver = "hue_scene" },
			{ property = "Driver Version", type = "STRING", driver = "hue_motion" },
			{ property = "Driver Version", type = "STRING", driver = "hue_syncbox" },
			{ documentation = "www/documentation.html", find = "<!-- CHANGELOG -->" },
			{ documentation = "www/documentation.html", find = "<!-- CHANGELOG -->", driver = "hue_light" },
			{ documentation = "www/documentation.html", find = "<!-- CHANGELOG -->", driver = "hue_scene" },
			{ documentation = "www/documentation.html", find = "<!-- CHANGELOG -->", driver = "hue_motion" },
			{ documentation = "www/documentation.html", find = "<!-- CHANGELOG -->", driver = "hue_syncbox" },
			{ auto = "8 hours after Debug Mode On on the sync box", proof = { spec = "tests/spec/syncbox_driver_spec.lua",
				test = "turns Debug Mode Off after 8 hours, in Last Action (#493)" } },
		},
	},
	{
		id = "G3",
		capability = "Every Hue device offline after 5 minutes of bridge trouble, back at the first contact (#428)",
		gate = { "auto" },
		paths = {
			{ message = "HUE_BRIDGE_LINK", driver = "hue_light" },
			{ message = "HUE_BRIDGE_LINK", driver = "hue_scene" },
			{ message = "HUE_BRIDGE_LINK", driver = "hue_motion" },
			{ auto = "300 s of bridge trouble; the first contact", proof = { spec = "tests/spec/offline_roundtrip_spec.lua",
				test = "takes every device offline once after 300 s of trouble, drops commands" } },
		},
	},
}

-- The actions of 1.2 (docs/simplify-actions-design.md §3.3), per driver,
-- in sort_order, with their parameters; the release driver.xml must have
-- exactly these, and the dev build the same ones (dev builds add their
-- diagnostics inside Diagnostics' list, not as actions).
ledger.actions = {
	hue_bridge = {
		{ command = "Pair Bridge" },
		{ command = "Import All New" },
		{ command = "Add From Hue", params = { "What", "Room" } },
		{ command = "Link Device", params = { "Device", "To" } },
		{ command = "Forget Device", params = { "Device", "Confirm" } },
		{ command = "Resolve Names", params = { "Names" } },
		{ command = "Set Room Mapping", params = { "Hue Room", "Control4 Room" } },
		{ command = "Hue Automations", params = { "Automation" } }, -- 1.5, #280 (owner's Q1)
		{ command = "Diagnostics", params = { "What" } },
		{ command = "Forget Pairing", params = { "Confirm" } },
	},
	hue_light = {},
	hue_scene = {},
	hue_motion = {
		{ command = "Test Motion Programming" },
	},
	-- 2.0 beta stage 2 (#534, docs/hdmi-sync-stage2-design.md §5), Set Source
	-- Sync Mode of stage 3 (#557, docs/hdmi-sync-stage3-design.md §5) and Sync
	-- Box Settings of stage 4 (#568, contracts C1.5).
	hue_syncbox = {
		{ command = "Pair Sync Box", params = { "Box", "Address" } },
		{ command = "Sync Box Settings", params = { "What" } },
		{ command = "Fix Sync Picture" },
		{ command = "Set Source Sync Mode", params = { "Source", "Mode" } },
		{ command = "Diagnostics", params = { "What" } },
		{ command = "Forget Pairing", params = { "Confirm" } },
	},
}

-- Every <command> of an <action> in the driver.xml files up to 1.2 wave 1
-- (beta 8, plus wave 1's DEV-ONLY Probe Picker Folders): each is still an
-- action, an alias (ledger.aliases), or removed by a decision
-- (ledger.removed).
ledger.earlier_commands = {
	hue_bridge = {
		"Pair Bridge", "Add Light", "Import All New Lights", "Add Zone Light", "Re-link Device To Light",
		"Re-link Zone Light", "Link Devices", "Forget Light", "Adopt Hue Names", "Accept Names As They Are",
		"Set Room Mapping", "Map Rooms By Name", "Room Audit", "Add Scene", "Add All Scenes Of Room", "Re-link Scene",
		"Forget Scene", "Refresh Scenes", "Refresh All", "Add Motion Sensor", "Import All New Motion Sensors",
		"Add Motion Area", "Re-link Motion Device", "Forget Motion Device", "Log Motion Diagnostics", "Test Connection",
		"Connect Event Stream", "Disconnect Event Stream", "Connection Test", "Reload Credentials", "Check CA Pinning",
		"Probe Picker Folders", "Forget Pairing",
	},
	hue_light = { "Adopt Hue Name", "Forget This Light" },
	hue_scene = { "Adopt Hue Name", "Forget This Scene" },
	hue_motion = { "Refresh From Bridge", "Test Motion", "Test No Motion" },
}

-- Commands that left driver.xml but still answer, as hidden aliases in the
-- dispatch table (docs/simplify-research-compat.md §5.3 R2): the dev loop,
-- tools/regress.sh, older briefs and any C4:SendToDevice caller send them by
-- name. A row: { command, driver?, target, target_driver?, expires, dev?,
-- signed? }. driver (the one that still answers the old command) defaults
-- to "hue_bridge"; target is the action that does the job now, on
-- target_driver (default: driver). dev = true: a developer command that only
-- dev builds answer (bridge/devtools.lua), and release builds must not.
-- signed = true (with dev): since #484 (security review 2026-11-13 C-2) a
-- dev build answers it only for a signed dev loop command (devloop.execute)
-- and through its Diagnostics entry, never through ExecuteCommand, where any
-- driver in the project could send it. The spec fails once the code's
-- version line reaches `expires`, so removing an alias is a decision, not an
-- accident: the row then moves to ledger.removed.
-- None since 2.0: the 37 aliases of 1.2 were kept until 2.0 and went then.
ledger.aliases = {}

-- Commands removed by a decision: each is an unknown command now, in every
-- build, clicked or sent by name, answered as a name no driver.xml ever had
-- (common/dispatch.lua: a debug line, nothing else). A row: { command,
-- driver?, target, target_driver?, removed }: driver defaults to
-- "hue_bridge"; target is the action that does the job instead, on
-- target_driver (default: driver), for the changelog's "Removed" line
-- (compat research R9); removed is the X.Y that removed it.
--
-- 2.0 (#514, docs/hdmi-sync-design.md §9.3 and §10 O15, "removed in 2.0 as
-- announced"): the 37 hidden aliases of 1.2 (#334), 23 into the bridge's
-- merged actions (bridge/actions.lua's alias table), 7 kept with their
-- beta 8 handlers, 4 of them dev only, and 7 of the device drivers.
ledger.removed = {
	-- Into Add From Hue and Import All New.
	{ command = "Add Light", target = "Add From Hue", removed = "2.0" },
	{ command = "Add Zone Light", target = "Add From Hue", removed = "2.0" },
	{ command = "Add Scene", target = "Add From Hue", removed = "2.0" },
	{ command = "Add All Scenes Of Room", target = "Add From Hue", removed = "2.0" },
	{ command = "Add Motion Sensor", target = "Add From Hue", removed = "2.0" },
	{ command = "Add Motion Area", target = "Add From Hue", removed = "2.0" },
	{ command = "Import All New Lights", target = "Import All New", removed = "2.0" },
	{ command = "Import All New Motion Sensors", target = "Import All New", removed = "2.0" },
	-- Into Link Device.
	{ command = "Re-link Device To Light", target = "Link Device", removed = "2.0" },
	{ command = "Re-link Zone Light", target = "Link Device", removed = "2.0" },
	{ command = "Re-link Scene", target = "Link Device", removed = "2.0" },
	{ command = "Re-link Motion Device", target = "Link Device", removed = "2.0" },
	{ command = "Link Devices", target = "Link Device", removed = "2.0" },
	-- Into Forget Device.
	{ command = "Forget Light", target = "Forget Device", removed = "2.0" },
	{ command = "Forget Scene", target = "Forget Device", removed = "2.0" },
	{ command = "Forget Motion Device", target = "Forget Device", removed = "2.0" },
	-- Into Resolve Names.
	{ command = "Adopt Hue Names", target = "Resolve Names", removed = "2.0" },
	{ command = "Accept Names As They Are", target = "Resolve Names", removed = "2.0" },
	-- Into Diagnostics.
	{ command = "Test Connection", target = "Diagnostics", removed = "2.0" },
	{ command = "Refresh All", target = "Diagnostics", removed = "2.0" },
	{ command = "Connect Event Stream", target = "Diagnostics", removed = "2.0" },
	{ command = "Disconnect Event Stream", target = "Diagnostics", removed = "2.0" },
	{ command = "Log Motion Diagnostics", target = "Diagnostics", removed = "2.0" },
	-- Kept with their beta 8 handlers until 2.0: automatic since 1.2 (§1.3),
	-- or (Refresh Scenes) the scene list alone, read at once.
	{ command = "Map Rooms By Name", target = "Set Room Mapping", removed = "2.0" },
	{ command = "Room Audit", target = "Set Room Mapping", removed = "2.0" },
	{ command = "Refresh Scenes", target = "Diagnostics", removed = "2.0" },
	-- Dev builds only until 2.0: entries of Diagnostics' list there, which stay
	-- (Connection Test, Reload Credentials, Check CA Pinning), and signed dev
	-- loop commands (#484). No ExecuteCommand reaches them; whether a dev
	-- build's loop still takes the old names as signed commands is
	-- bridge/devtools.lua's (docs/dev-loop.md), not a promise of this ledger.
	{ command = "Connection Test", target = "Diagnostics", removed = "2.0" },
	{ command = "Reload Credentials", target = "Diagnostics", removed = "2.0" },
	{ command = "Check CA Pinning", target = "Diagnostics", removed = "2.0" },
	{ command = "Probe Picker Folders", target = "Diagnostics", removed = "2.0" },
	-- The device drivers'.
	{ command = "Adopt Hue Name", driver = "hue_light", target = "Resolve Names", target_driver = "hue_bridge",
		removed = "2.0" },
	{ command = "Forget This Light", driver = "hue_light", target = "Forget Device", target_driver = "hue_bridge",
		removed = "2.0" },
	{ command = "Adopt Hue Name", driver = "hue_scene", target = "Resolve Names", target_driver = "hue_bridge",
		removed = "2.0" },
	{ command = "Forget This Scene", driver = "hue_scene", target = "Forget Device", target_driver = "hue_bridge",
		removed = "2.0" },
	{ command = "Refresh From Bridge", driver = "hue_motion", target = "Diagnostics", target_driver = "hue_bridge",
		removed = "2.0" },
	{ command = "Test Motion", driver = "hue_motion", target = "Test Motion Programming", removed = "2.0" },
	{ command = "Test No Motion", driver = "hue_motion", target = "Test Motion Programming", removed = "2.0" },
}

return ledger
