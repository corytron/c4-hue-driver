-- syncbox/sources.lua (#557, docs/hdmi-sync-stage3-design.md §4; research
-- docs/syncbox-wirings-research.md §2, §3.2, §5 W21 and §7.2): a source's
-- name and kind through C4:GetDevices, the sources upstream of the box
-- through its bindings, the sync mode each calls for with research §7.2's
-- precedence, and the per-source settings stored by device id with the name
-- they had. The project is the fake runtime's (tests/helpers/fake_c4.lua:
-- fake.add_device makes a source and its proxy; C4:Bind connects them).
-- Device ids, names and driver files are made up; no LAN address appears.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local BOX = 300                    -- the box's avswitch proxy
local RECEIVER, RECEIVER_DEV = 210, 200
local APPLE, APPLE_DEV = 120, 110
local PS5, PS5_DEV = 130, 125
local RADIO, RADIO_DEV = 140, 135
local XBOX = 150                   -- a combo driver: no proxy
local NOW = 1700000000             -- the clock of `at` (#609, SL2)

describe("syncbox/sources.lua (#557)", function()
	local sources, c4, s, lines

	before_each(function()
		lines = {}
		log.set_debug(true)
		log.sink = function(line) lines[#lines + 1] = line end
		c4 = fake.install_c4()
		package.loaded["syncbox.sources"] = nil
		sources = require("syncbox.sources")
		fake.add_device(RECEIVER_DEV, { name = "AV Receiver", driver = "denon_avr.c4z", proxy = "receiver",
			proxy_id = RECEIVER })
		fake.add_device(APPLE_DEV, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player",
			proxy_id = APPLE })
		fake.add_device(PS5_DEV, { name = "PS5", driver = "sony_playstation5.c4z", proxy = "dvd", proxy_id = PS5 })
		fake.add_device(RADIO_DEV, { name = "Radio", driver = "generic_tuner.c4z", proxy = "tuner", proxy_id = RADIO })
		fake.add_device(XBOX, { name = "Xbox", driver = "xbox_series.c4z", proxy = false })
		-- The receiver's HDMI out into the box's HDMI 1; two sources on the receiver.
		c4:Bind(RECEIVER, 2000, BOX, 1000, "HDMI")
		c4:Bind(APPLE, 2000, RECEIVER, 1000, "HDMI")
		c4:Bind(PS5, 2000, RECEIVER, 1003, "HDMI")
		s = sources.new({ time = function() return NOW end })
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("describe", function()
		it("names a source and its kind from its proxy id", function()
			local d = s:describe(APPLE)
			assert.equal(APPLE, d.id)
			assert.equal("Apple TV", d.name)
			assert.equal("media_player", d.proxy_kind)
			assert.equal("apple_tv_ip.c4z", d.driver_file)
			assert.equal(APPLE_DEV, d.protocol_id)
			assert.same({ [APPLE] = true, [APPLE_DEV] = true }, d.ids)
			assert.equal(7, d.room_id)
			assert.same({ { { DeviceIds = tostring(APPLE) } } }, (function()
				local out = {}
				for _, args in ipairs(c4.calls_to("GetDevices")) do out[#out + 1] = { args[1] } end
				return out
			end)(), "the filter value is a string")
		end)

		it("from the protocol id too, and a combo driver without a proxy kind", function()
			local d = s:describe(PS5_DEV)
			assert.equal("dvd", d.proxy_kind)
			assert.equal("sony_playstation5.c4z", d.driver_file)
			assert.is_true(d.ids[PS5])
			local x = s:describe(XBOX)
			assert.is_nil(x.proxy_kind)
			assert.equal("xbox_series.c4z", x.driver_file)
		end)

		it("tells a device gone from a lookup that failed", function()
			assert.same({ nil, "gone" }, { s:describe(999) })
			s = sources.new({ get_devices = function() error("busy") end })
			assert.same({ nil, "error" }, { s:describe(APPLE) })
			assert.same({ nil, "error" }, { s:describe("abc") })
		end)

		it("checks every value: names capped and without control characters, odd file names dropped", function()
			s = sources.new({ get_devices = function()
				return { [APPLE] = { deviceName = string.rep("A", 300) .. "\n[ERROR] forged",
					driverFileName = "tv.c4i", protocol = { [APPLE_DEV] = { driverFileName = "evil file;rm.c4z" } } } }
			end })
			local d = s:describe(APPLE)
			assert.is_true(#d.name <= sources.NAME_MAX)
			assert.is_nil(d.name:find("\n", 1, true))
			assert.is_nil(d.driver_file)
			assert.equal("tv", d.proxy_kind)
		end)
	end)

	describe("upstream", function()
		it("finds the receiver on HDMI 1 and the sources behind it", function()
			local up = s:upstream(BOX)
			assert.equal(RECEIVER, up.inputs[1].id)
			assert.equal("receiver", up.inputs[1].proxy_kind)
			assert.equal(1, up.first_input)
			assert.is_true(up.ids[RECEIVER])
			assert.is_true(up.ids[RECEIVER_DEV])
			local names = {}
			for _, d in ipairs(up.sources) do names[#names + 1] = d.name .. "@" .. d.via end
			table.sort(names)
			assert.same({ "Apple TV@1", "PS5@1" }, names)
		end)

		it("reads 0 or nothing as no binding, and a table answer by its lowest id", function()
			s = sources.new({ bound_provider = function(device, binding)
				if device == BOX and binding == 1001 then return { [APPLE] = "Apple TV", [PS5] = "PS5" } end
				return 0
			end })
			local up = s:upstream(BOX)
			assert.is_nil(up.inputs[1])
			assert.equal(APPLE, up.inputs[2].id)
			assert.equal(2, up.first_input)
			assert.same({ inputs = {}, sources = {}, ids = {} }, sources.new():upstream(nil))
		end)
	end)

	describe("mode_for (research §7.2)", function()
		local function second(id, kind) return s:mode_for({ selected = id, kind = kind or "watch" }, "second_output") end

		it("second output: Video by default, Game guessed from the driver's file name, Music for a tuner", function()
			assert.same({ "video", "default" }, { second(APPLE) })
			assert.same({ "game", "guess" }, { second(PS5) })
			assert.same({ "game", "guess" }, { second(XBOX) })
			assert.same({ "music", "kind" }, { second(RADIO) })
		end)

		it("a CD player is Music by its kind (probe P11 listed a CD player as Video, #557)", function()
			local CD_DEV, CD = 3901, 3902
			fake.add_device(CD_DEV, { name = "CD", driver = "cd_generic_ir.c4i", proxy = "cd", proxy_id = CD })
			assert.same({ "music", "kind" }, { second(CD) })
		end)

		it("Listen is Music, whatever the device", function()
			assert.same({ "music", "listen" }, { second(APPLE, "listen") })
			assert.same({ "music", "listen" }, { second(PS5, "listen") })
		end)

		it("the dealer's setting comes first, before Listen and the guess", function()
			s:set_mode(PS5, "Video")
			s:set_mode(APPLE, "Do not sync")
			assert.same({ "video", "set" }, { second(PS5) })
			assert.same({ "none", "set" }, { second(APPLE, "listen") })
		end)

		it("nothing selected, or Room Off, has no mode", function()
			assert.is_nil((second(0)))
			assert.is_nil((s:mode_for({ selected = APPLE, kind = "off" }, "second_output")))
			assert.is_nil((s:mode_for(nil, "behind_receiver")))
		end)

		it("behind a receiver follows the same precedence; a bare id is a Watch", function()
			assert.same({ "game", "guess" }, { s:mode_for(PS5, "behind_receiver") })
			assert.same({ "music", "listen" }, { s:mode_for({ id = APPLE, kind = "listen" }, "behind_receiver") })
		end)

		it("in line: HDMI n Sync Mode, then an audio-only route, then the box's input type, then Video", function()
			assert.same({ "game", "set" }, { s:mode_for(nil, "in_line", { n = 1, setting = "Game", audio_only = true }) })
			assert.same({ "none", "set" }, { s:mode_for(nil, "in_line", { setting = "Do not sync" }) })
			assert.same({ "music", "route" }, { s:mode_for(nil, "in_line", { setting = "Automatic", audio_only = true,
				type = "xbox" }) })
			assert.same({ "game", "type" }, { s:mode_for(nil, "in_line", { setting = "Automatic", type = "playstation" }) })
			assert.same({ "music", "type" }, { s:mode_for(nil, "in_line", { type = "soundbar" }) })
			assert.same({ "video", "default" }, { s:mode_for(nil, "in_line", { type = "appletv" }) })
			assert.same({ "video", "default" }, { s:mode_for(nil, "in_line") })
		end)

		it("the game guess is one constant: \"offer\" shows it without applying it", function()
			assert.equal("apply", sources.GAME_GUESS, "provisional owner answer 3 (#536)")
			sources.GAME_GUESS = "offer"
			local mode = second(PS5)
			local summary = s:summary(BOX)
			sources.GAME_GUESS = "apply"
			assert.equal("video", mode)
			assert.equal("Apple TV: Video; PS5: Video (Game guessed from its driver)", summary)
		end)
	end)

	describe("the per-source settings", function()
		it("stores a mode by device id with the name it had, as a table, with no encrypted flag", function()
			assert.same({ true, "Source Sync Mode of PS5: Game" }, { s:set_mode(PS5, "Game") })
			-- #609 (SL2): with the fingerprint of the device it was set for.
			assert.same({ [tostring(PS5)] = { mode = "game", name = "PS5", file = "sony_playstation5.c4z", kind = "dvd",
				room = "Living Room", at = NOW } }, c4.persist[sources.STORE_KEY])
			for _, args in ipairs(c4.calls_to("PersistSetValue")) do assert.is_false(args[3]) end
			assert.equal("game", s:setting(PS5))
		end)

		it("Automatic removes the setting; anything else is refused", function()
			s:set_mode(PS5, "Music")
			assert.same({ true, "Source Sync Mode of PS5: Automatic" }, { s:set_mode(PS5, "automatic") })
			assert.is_nil(s:setting(PS5))
			assert.same({}, c4.persist[sources.STORE_KEY])
			assert.same({ false, "not a sync mode" }, { s:set_mode(PS5, "Loud") })
			assert.same({ false, "no source" }, { s:set_mode("x", "Game") })
		end)

		it("keeps what it stored in memory, whatever the storage answers right after", function()
			local stored
			s = sources.new({ persist_get = function() return nil end, persist_set = function(_, v) stored = v end,
				time = function() return NOW end })
			s:set_mode(APPLE, "Music")
			assert.equal("music", s:setting(APPLE))
			assert.same({ mode = "music", name = "Apple TV", file = "apple_tv_ip.c4z", kind = "media_player",
				room = "Living Room", at = NOW }, stored[tostring(APPLE)])
		end)

		it("checks what it loads: unknown modes, odd ids and long names", function()
			c4.persist[sources.STORE_KEY] = {
				[tostring(APPLE)] = { mode = "music", name = string.rep("n", 500) },
				[tostring(PS5)] = { mode = "disco" },
				["-3"] = { mode = "video" },
				["abc"] = { mode = "video" },
			}
			assert.equal("music", s:setting(APPLE))
			assert.is_nil(s:setting(PS5))
			assert.is_true(#s:modes()[APPLE].name <= sources.NAME_MAX)
			local n = 0
			for _ in pairs(s:modes()) do n = n + 1 end
			assert.equal(1, n)
		end)

		it("holds at most STORE_MAX sources with a setting of their own", function()
			local m = s:modes()
			for i = 1, sources.STORE_MAX do m[5000 + i] = { mode = "video", name = "S" .. i } end
			-- #609 (SC15): none of these ids is a device, so the refusal names the cure.
			assert.same({ false, "too many sources with a sync mode of their own; 64 of them are gone: Forget gone "
				.. "sources in the Source list" }, { s:set_mode(APPLE, "Game") })
			assert.is_true((s:set_mode(5001, "Game")), "an existing entry may change")
		end)
	end)

	describe("Source Sync Modes and the action's list", function()
		it("lists the sources upstream, the ones seen in the room and the stored ones, by name", function()
			s:saw(RADIO)
			assert.equal("Apple TV: Video; PS5: Game (guessed from its driver); Radio: Music", s:summary(BOX))
			local ids = {}
			for _, item in ipairs(s:candidates(BOX)) do ids[#ids + 1] = item.id end
			assert.same({ APPLE, PS5, RADIO }, ids)
		end)

		it("shows a setting the dealer made", function()
			s:set_mode(APPLE, "Music")
			assert.equal("Apple TV: Music; PS5: Game (guessed from its driver)", s:summary(BOX))
		end)

		it("says so when nothing is known, and cuts a long list", function()
			assert.equal("No sources found yet", sources.new():summary(nil))
			for i = 1, sources.SUMMARY_MAX + 3 do
				fake.add_device(6000 + 2 * i, { name = string.format("Source %02d", i), proxy_id = 6001 + 2 * i })
				s:saw(6001 + 2 * i)
			end
			local text = s:summary(nil)
			assert.truthy(text:find("; and 3 more$"))
		end)

		it("keeps the latest name of a renamed source it stores", function()
			s:set_mode(APPLE, "Music")
			c4:RenameDevice(APPLE, "Den Apple TV")
			s:candidates(BOX)
			-- #609 (SL3, SL14): through the classifier, "renamed": the driver file is the same.
			assert.same({ mode = "music", name = "Den Apple TV", file = "apple_tv_ip.c4z", kind = "media_player",
				room = "Living Room", slot = "1:1000", at = NOW }, c4.persist[sources.STORE_KEY][tostring(APPLE)])
		end)
	end)

	describe("W21: a source device deleted or replaced in Composer", function()
		it("keeps its mode, shown as (device gone); the new device starts at Automatic; the old mode is offered",
			function()
				s:set_mode(APPLE, "Music")
				fake.delete_device(APPLE)
				assert.equal("Apple TV: Music (device gone); PS5: Game (guessed from its driver)", s:summary(BOX))
				assert.equal("music", s:setting(APPLE), "kept")
				-- The replacement: same name, a new device, connected where the old one was.
				fake.add_device(160, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player",
					proxy_id = 170 })
				c4:Bind(170, 2000, RECEIVER, 1000, "HDMI")
				assert.same({ "video", "default" },
					{ s:mode_for({ selected = 170, kind = "watch" }, "second_output") }, "not applied by itself")
				local offers = s:offers(BOX)
				assert.equal(1, #offers)
				assert.same({ from_id = APPLE, to_id = 170, name = "Apple TV", mode = "music" },
					{ from_id = offers[1].from_id, to_id = offers[1].to_id, name = offers[1].name, mode = offers[1].mode })
				assert.equal("Apple TV (device 170) replaces a source set to Music: give it Music with Set Source Sync "
					.. "Mode", offers[1].text)
				-- One click.
				assert.is_true(s:accept(APPLE, 170))
				assert.equal("music", s:setting(170))
				assert.is_nil(s:setting(APPLE))
				assert.same({}, s:offers(BOX))
			end)

		it("offers nothing when two present sources share the old name, or the new one has its own setting", function()
			s:set_mode(APPLE, "Music")
			fake.delete_device(APPLE)
			fake.add_device(160, { name = "Apple TV", proxy_id = 170 })
			fake.add_device(180, { name = "Apple TV", proxy_id = 190 })
			s:saw(170)
			s:saw(190)
			assert.same({}, s:offers(nil))
			s:set_mode(190, "Video")
			assert.equal(1, #s:offers(nil), "the one without a setting")
			s:set_mode(170, "Game")
			assert.same({}, s:offers(nil))
			assert.is_false(s:accept(APPLE, 170), "never over a setting of its own")
		end)

		it("a lookup that fails is not a device gone", function()
			s:set_mode(APPLE, "Music")
			local list = sources.new({ get_devices = function() error("busy") end }):candidates(nil)
			assert.is_false(list[1].gone)
		end)
	end)

	-- #609, docs/syncbox-restore-design.md section 3 and 5.8: what is stored
	-- per source, the one classifier (SL3), the offers (SL5, SL6), the holds,
	-- the declines and Forget gone sources (SL15); one spec per lifecycle case
	-- (SC1 to SC18, SC37 to SC40). Ids, names and files are made up.
	describe("#609: the lifecycle of a stored mode", function()
		local CONSOLE_DEV, CONSOLE = 40, 41      -- a game console behind the receiver's input 1002
		local NEW_DEV, NEW = 90, 91              -- its replacement

		local function fresh(deps)
			deps = deps or {}
			deps.time = deps.time or function() return NOW end
			package.loaded["syncbox.sources"] = nil
			sources = require("syncbox.sources")
			return sources.new(deps)
		end

		local function stored(id)
			return (c4.persist[sources.STORE_KEY] or {})[tostring(id)]
		end

		local function item_values(list)
			local out = {}
			for _, item in ipairs(list) do out[#out + 1] = item.value end
			return out
		end

		local function texts_of(list)
			local out = {}
			for _, item in ipairs(list) do out[#out + 1] = item.text end
			return out
		end

		local function has(list, text)
			for _, t in ipairs(list) do
				if t == text then return true end
			end
			return false
		end

		-- The Apple TV replaced by a device of the same name, connected where it was.
		local function replace_apple()
			fake.delete_device(APPLE)
			fake.add_device(160, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player", proxy_id = 170 })
			c4:Bind(170, 2000, RECEIVER, 1000, "HDMI")
			return 170
		end

		local function add_console(opts)
			opts = opts or {}
			fake.add_device(CONSOLE_DEV, { name = opts.name or "Game Console", driver = opts.driver or "acme_console.c4z",
				proxy = "media_player", proxy_id = CONSOLE })
			c4:Bind(CONSOLE, 2000, RECEIVER, 1002, "HDMI")
		end

		describe("what upstream() and describe() add", function()
			it("describe gives the room's name; upstream the receiver input each source feeds", function()
				assert.equal("Living Room", s:describe(APPLE).room_name)
				local up = s:upstream(BOX)
				local feeds = {}
				for _, d in ipairs(up.sources) do feeds[d.name] = d.via .. ":" .. d.via_binding end
				assert.same({ ["Apple TV"] = "1:1000", PS5 = "1:1003" }, feeds)
				assert.same({ 1 }, up.connected)
				assert.equal(1, up.first_input)
			end)

			it("SC20: several connections to the box give no first input, and connected lists them", function()
				fake.add_device(400, { name = "Blu-ray", driver = "bluray.c4z", proxy = "dvd", proxy_id = 410 })
				c4:Bind(410, 2000, BOX, 1002, "HDMI")
				local up = s:upstream(BOX)
				assert.same({ 1, 3 }, up.connected)
				assert.is_nil(up.first_input)
				assert.equal(410, up.inputs[3].id)
			end)
		end)

		describe("the classifier (SL3)", function()
			local d, twin

			before_each(function()
				d = { id = 41, ids = { [41] = true, [40] = true }, name = "Game Console", driver_file = "acme.c4z",
					room_name = "Den" }
				twin = { id = 51, ids = { [51] = true }, name = "Game Console", driver_file = "acme.c4z", room_name = "Den" }
			end)

			it("same, renamed, driver changed, held and gone", function()
				local e = { mode = "game", name = "Game Console", file = "acme.c4z" }
				assert.equal("same", s:classify(41, e, d, { d }))
				assert.equal("renamed", s:classify(41, { mode = "game", name = "Console", file = "acme.c4z" }, d, { d }))
				assert.equal("driver_changed", s:classify(41, { mode = "game", name = "Game Console", file = "old.c4z" }, d,
					{ d }))
				assert.equal("held", s:classify(41, { mode = "game", name = "Turntable", file = "turn.c4z" }, d, { d }))
				assert.equal("gone", s:classify(41, e, nil, {}))
			end)

			it("a twin shares the file: held when the names differ, or the names equal and the stored room differs",
				function()
					assert.equal("held", s:classify(41, { mode = "game", name = "Console", file = "acme.c4z" }, d, { d, twin }))
					assert.equal("held", s:classify(41, { mode = "game", name = "Game Console", file = "acme.c4z",
						room = "Kitchen" }, d, { d, twin }))
					assert.equal("same", s:classify(41, { mode = "game", name = "Game Console", file = "acme.c4z",
						room = "Den" }, d, { d, twin }), "the same name and room: nothing tells them apart")
					assert.equal("same", s:classify(41, { mode = "game", name = "Game Console", file = "acme.c4z" }, d,
						{ d, twin }), "no stored room")
					local self_twin = { id = 40, ids = { [40] = true, [41] = true }, driver_file = "acme.c4z", name = "X" }
					assert.equal("renamed", s:classify(41, { mode = "game", name = "Console", file = "acme.c4z" }, d,
						{ d, self_twin }), "the device under its other id is no twin")
				end)

			it("a legacy entry (no file) goes by its name alone (SC38); a nameless device keeps the stored name (SC5)",
				function()
					assert.equal("same", s:classify(41, { mode = "game", name = "Game Console" }, d, { d, twin }))
					assert.equal("renamed", s:classify(41, { mode = "game", name = "Old" }, d, { d, twin }))
					local nameless = { id = 41, ids = { [41] = true }, name = "device 41", unnamed = true,
						driver_file = "acme.c4z" }
					assert.equal("same", s:classify(41, { mode = "game", name = "Game Console", file = "acme.c4z" },
						nameless, { nameless }))
					assert.equal("held", s:classify(41, { mode = "game", name = "Game Console", file = "other.c4z" },
						nameless, { nameless }))
				end)
		end)

		it("SC1: a deleted source keeps its mode until Forget gone sources, one click that says how many", function()
			s:set_mode(APPLE, "Music")
			fake.delete_device(APPLE)
			local r = s:reconcile(BOX)
			assert.same({ 0, 1 }, { r.kept, r.gone })
			assert.equal("source modes: 0 kept, 0 renamed, 0 held, 1 gone; connected: 1", r.line)
			assert.equal("music", s:setting(APPLE), "kept (SL4)")
			assert.truthy(s:summary(BOX):find("Apple TV: Music (device gone)", 1, true))
			assert.same({ 1, 0 }, { s:gone_count() })
			local list = s:source_list(BOX)
			assert.same({ text = "Forget gone sources (1)", value = "forget:gone" }, list[#list])
			assert.same({ 1, "Source Sync Modes: forgot 1 source that is gone" }, { s:forget_gone(BOX) })
			assert.is_nil(s:setting(APPLE))
			assert.is_nil(stored(APPLE))
			assert.is_nil(s:forget_text())
			assert.same({ 0, "Source Sync Modes: nothing forgotten (no gone source without an offer)" },
				{ s:forget_gone(BOX) })
		end)

		it("SC2: deleted and added again with the same name: offered with its signal, never applied by itself",
			function()
				s:set_mode(APPLE, "Music")
				local new = replace_apple()
				s:reconcile(BOX)
				assert.same({ "video", "default" }, { s:mode_for({ selected = new, kind = "watch" }, "second_output") })
				local offers = s:offers(BOX)
				assert.equal(1, #offers)
				local o = offers[1]
				assert.same({ APPLE, new, "name", "music" }, { o.from_id, o.to_id, o.signal, o.mode })
				assert.equal("Offer: Apple TV (device 170) replaces a source set to Music: give it Music", o.list_text)
				assert.equal("Not this one: keep Apple TV (device 170) as it is", o.decline_text)
				assert.equal("Apple TV (device 170) replaces a source set to Music: give it Music with Set Source Sync Mode",
					o.text, "Last Action keeps W21's wording")
				assert.equal("sources: 1 offer waits", s:attention(BOX))
				assert.equal("sources: 1 offer waits", s:attention(BOX, true))
				assert.equal("Source Sync Modes: 1 offer waits (see Set Source Sync Mode)", s:attention(BOX, false))
				local list = s:source_list(BOX)
				assert.same({ "offer:" .. APPLE .. ":" .. new, "decline:" .. APPLE }, { list[1].value, list[2].value })
				assert.same({ 1, 1 }, { s:gone_count() })
				assert.is_true(s:accept(APPLE, new))
				assert.equal("music", s:setting(new))
				assert.equal("apple_tv_ip.c4z", stored(new).file, "the new device's fingerprint")
				assert.is_nil(s:attention(BOX))
				assert.same({ 0, 0 }, { s:gone_count() })
			end)

		it("SC3: replaced by another driver of the same name: the stored mode offered, the guess made again", function()
			add_console()
			s:set_mode(CONSOLE, "Video")
			local new = fake.replace_device(CONSOLE_DEV, { id = NEW_DEV, proxy_id = NEW, driver = "microsoft_xbox.c4z" })
			assert.equal(NEW, new)
			assert.same({ nil, "gone" }, { s:describe(CONSOLE) }, "the old proxy is gone")
			assert.truthy(s:summary(BOX):find("Game Console (device 91, Living Room): Game (guessed from its driver)", 1,
				true), s:summary(BOX))
			local offers = s:offers(BOX)
			assert.equal(1, #offers)
			assert.equal("Offer: Game Console (device 91) replaces a source set to Video: give it Video",
				offers[1].list_text)
			assert.same({ "game", "guess" }, { s:mode_for({ selected = NEW, kind = "watch" }, "second_output") })
		end)

		it("SC4: replaced by another driver and another name at the same place: offered by slot", function()
			add_console()
			s:set_mode(CONSOLE, "Game")
			s:reconcile(BOX)
			assert.equal("1:1002", stored(CONSOLE).slot, "the slot is learnt at a sighting")
			fake.replace_device(CONSOLE_DEV, { id = NEW_DEV, proxy_id = NEW, name = "Console", driver = "other.c4z" })
			local offers = s:offers(BOX)
			assert.equal(1, #offers)
			assert.same({ CONSOLE, NEW, "slot" }, { offers[1].from_id, offers[1].to_id, offers[1].signal })
			assert.equal("Offer: Console (device 91) is connected where Game Console (device 41, gone) was: give it Game",
				offers[1].list_text)
			assert.is_true(#offers[1].list_text <= sources.ENTRY_MAX)
			assert.is_nil(s:setting(NEW), "never applied by itself")
		end)

		it("SC4: a gone entry with no slot and another name gets no offer", function()
			add_console()
			s:set_mode(CONSOLE, "Game")   -- no pass yet: no slot
			fake.replace_device(CONSOLE_DEV, { id = NEW_DEV, proxy_id = NEW, name = "Console", driver = "other.c4z" })
			c4.persist[sources.STORE_KEY][tostring(CONSOLE)].slot = nil
			assert.same({}, fresh():offers(BOX))
		end)

		it("SC5: renamed in Composer: the stored name follows; never the fallback \"device N\"", function()
			s:set_mode(APPLE, "Music")
			fake.rename_device(APPLE, "Den Apple TV")
			local r = s:reconcile(BOX)
			assert.same({ 0, 1 }, { r.kept, r.renamed })
			assert.equal("Den Apple TV", stored(APPLE).name)
			assert.equal("music", s:setting(APPLE))
			assert.equal(1, s:reconcile(BOX).kept, "the next pass reads it the same")
			-- Neither name read answers: the stored name stays.
			local blind = fresh({ get_devices = function(filter)
				local t = c4:GetDevices(filter)
				for _, e in pairs(t) do e.deviceName = nil end
				return t
			end, display_name = function() return nil end })
			assert.equal("device 120", blind:describe(APPLE).name)
			assert.is_true(blind:describe(APPLE).unnamed)
			assert.equal(1, blind:reconcile(BOX).kept)
			assert.is_true((blind:set_mode(APPLE, "Game")))
			assert.equal("Den Apple TV", stored(APPLE).name)
		end)

		it("SC6: moved to another room: nothing changes, the room is only noted", function()
			s:set_mode(APPLE, "Music")
			fake.add_room(41, "Den")
			fake.move_device(APPLE, 41)
			local r = s:reconcile(BOX)
			assert.same({ 1, 0 }, { r.kept, r.held })
			assert.equal("music", s:setting(APPLE))
			assert.equal("Den", stored(APPLE).room)
		end)

		it("SC7: a new source reads by the precedence and stores nothing", function()
			fake.add_device(400, { name = "Roku", driver = "roku_ip.c4z", proxy = "media_player", proxy_id = 410 })
			c4:Bind(410, 2000, RECEIVER, 1001, "HDMI")
			assert.truthy(s:summary(BOX):find("Roku: Video", 1, true))
			s:reconcile(BOX)
			assert.is_nil(c4.persist[sources.STORE_KEY])
		end)

		it("SC8: a restored project: each entry classified, held ones offered, nothing pruned, one log line", function()
			c4.persist[sources.STORE_KEY] = {
				[tostring(APPLE)] = { mode = "music", name = "Apple TV", file = "apple_tv_ip.c4z", kind = "media_player",
					room = "Living Room", at = 1 },
				[tostring(PS5)] = { mode = "video", name = "PlayStation", file = "sony_playstation5.c4z", at = 2 },
				[tostring(RADIO)] = { mode = "game", name = "Game Console", file = "microsoft_xbox.c4z", at = 3 },
				["9001"] = { mode = "none", name = "Old TV", file = "old_tv.c4z", at = 4 },
				["9003"] = { mode = "video", name = "Old Box", at = 5 },
			}
			s = fresh()
			local r = s:reconcile(BOX)
			assert.same({ 1, 1, 1, 2, 0 }, { r.kept, r.renamed, r.held, r.gone, r.changed })
			assert.equal("source modes: 1 kept, 1 renamed, 1 held, 2 gone; connected: 1", r.line)
			assert.is_true(r.saved, "the renamed entry's name is written")
			assert.equal("PS5", stored(PS5).name)
			assert.same({ mode = "game", stored_name = "Game Console", name = "Radio" }, s:held(RADIO))
			assert.is_nil(s:setting(RADIO), "a held entry is not applied")
			assert.same({ "music", "kind" }, { s:mode_for({ selected = RADIO, kind = "watch" }, "second_output") },
				"the guess meanwhile")
			assert.truthy(s:summary(BOX):find("Radio: Music (the Game stored for Game Console is held)", 1, true))
			assert.equal("sources: 1 mode held", s:attention(BOX))
			assert.equal("Source Sync Modes: 1 stored mode is held (see Set Source Sync Mode)", s:attention(BOX, false))
			local list = s:source_list(BOX)
			assert.truthy(has(texts_of(list), "Held: Radio has Game stored for Game Console: keep it"))
			assert.truthy(has(item_values(list), "keep:" .. RADIO))
			assert.equal("old_tv.c4z", stored(9001).file, "gone entries are kept")
			assert.same({ true, "Source Sync Mode of Radio: Game (kept for this device)" }, { s:keep(RADIO) })
			assert.equal("game", s:setting(RADIO))
			assert.same({ "Radio", "generic_tuner.c4z" }, { stored(RADIO).name, stored(RADIO).file })
			assert.is_nil(s:attention(BOX))
			assert.equal(0, s:reconcile(BOX).held)
		end)

		it("SC9: a driver that gives no hint reads Video", function()
			fake.add_device(400, { name = "IR Player", driver = "generic_ir.c4i", proxy = false })
			s:saw(400)
			assert.same({ "video", "default" }, { s:mode_for(400, "behind_receiver") })
			assert.truthy(s:summary(nil):find("IR Player: Video", 1, true))
		end)

		it("SC10: two sources of one name: each row and item adds its id and room", function()
			fake.add_room(41, "Den")
			fake.add_device(400, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player", proxy_id = 410,
				room_id = 41 })
			c4:Bind(410, 2000, RECEIVER, 1001, "HDMI")
			assert.equal("Apple TV (device 120, Living Room): Video; Apple TV (device 410, Den): Video; PS5: Game "
				.. "(guessed from its driver)", s:summary(BOX))
		end)

		it("SC11: several gone entries of one name and one replacement: the latest is offered, said so", function()
			c4.persist[sources.STORE_KEY] = {
				["9001"] = { mode = "music", name = "Apple TV", at = 100 },
				["9003"] = { mode = "video", name = "Apple TV", at = 200 },
			}
			s = fresh()
			fake.delete_device(APPLE)
			fake.add_device(160, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player", proxy_id = 170 })
			c4:Bind(170, 2000, RECEIVER, 1000, "HDMI")
			local offers = s:offers(BOX)
			assert.equal(1, #offers)
			assert.same({ 9003, 170 }, { offers[1].from_id, offers[1].to_id })
			assert.equal("Offer: Apple TV (device 170) replaces a source set to Video (was device 9003): give it Video",
				offers[1].list_text)
			assert.equal("Forget gone sources (2 gone, 1 has an offer)", s:forget_text())
		end)

		it("SC12: a Do not sync source replaced: the offer stays in the Status tail until it is answered or declined",
			function()
				s:set_mode(APPLE, "Do not sync")
				local new = replace_apple()
				s:reconcile(BOX)
				assert.same({ "video", "default" }, { s:mode_for({ selected = new, kind = "watch" }, "second_output") },
					"the replacement reads Automatic until the click (OQ8)")
				assert.equal("sources: 1 offer waits", s:attention(BOX))
				s:summary(BOX)
				assert.equal("sources: 1 offer waits", s:attention(BOX), "every pass keeps it")
				assert.equal("Offer: Apple TV (device 170) replaces a source set to Do not sync: give it Do not sync",
					s:offers(BOX)[1].list_text)
				assert.same({ true, "Source Sync Modes: offer for Apple TV declined until the next start" },
					{ s:decline(APPLE) })
				assert.is_nil(s:attention(BOX))
				s:reconcile(BOX)
				assert.is_nil(s:attention(BOX), "until the next start")
				assert.same({}, s:offers(BOX))
				assert.equal(1, #fresh():offers(BOX), "a driver start offers it again")
			end)

		it("SC13: a setting is found by any id of the device, written under the id given, at no extra request",
			function()
				s:set_mode(APPLE_DEV, "Music")   -- the protocol id
				s:reconcile(BOX)
				local before = #c4.calls_to("GetDevices")
				assert.equal("music", s:setting(APPLE), "the proxy id finds it")
				assert.same({ "music", "set" }, { s:mode_for({ selected = APPLE, kind = "watch" }, "second_output") })
				assert.equal(before, #c4.calls_to("GetDevices"), "setting() makes no request")
				s:set_mode(APPLE, "Game")
				assert.is_nil(stored(APPLE_DEV), "one entry per device, under the id given")
				assert.equal("game", stored(APPLE).mode)
				local items = s:candidates(BOX)
				local apples = 0
				for _, item in ipairs(items) do
					if item.name == "Apple TV" then apples = apples + 1 end
				end
				assert.equal(1, apples, "one item per device")
			end)

		it("SC14: an offer clicked after the state changed is refused, and nothing moves", function()
			s:set_mode(APPLE, "Music")
			local new = replace_apple()
			assert.equal(1, #s:offers(BOX))
			-- A second candidate of the same name appears.
			fake.add_device(400, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player", proxy_id = 410 })
			s:saw(410)
			assert.same({ false, sources.OFFER_GONE }, { s:accept(APPLE, new) })
			fake.delete_device(410)
			-- The old device comes back with its ids (a restore between the list and the click).
			fake.add_device(APPLE_DEV, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player",
				proxy_id = APPLE })
			assert.same({ false, sources.OFFER_GONE }, { s:accept(APPLE, new) })
			assert.equal("music", s:setting(APPLE))
			assert.is_nil(s:setting(new))
			-- Gone again, but the candidate got a setting of its own.
			fake.delete_device(APPLE)
			s:set_mode(new, "Video")
			assert.same({ false, sources.OFFER_GONE }, { s:accept(APPLE, new) })
			assert.equal("video", s:setting(new))
		end)

		it("SC15: at the cap the refusal names the gone entries and the cure", function()
			local m = s:modes()
			for i = 1, sources.STORE_MAX - 2 do
				fake.add_device(6000 + 2 * i, { name = string.format("Source %02d", i), proxy_id = 6001 + 2 * i })
				m[6001 + 2 * i] = { mode = "video", name = string.format("Source %02d", i) }
			end
			m[9001] = { mode = "video", name = "Gone 1" }
			m[9003] = { mode = "video", name = "Gone 2" }
			assert.same({ false, "too many sources with a sync mode of their own; 2 of them are gone: Forget gone sources "
				.. "in the Source list" }, { s:set_mode(APPLE, "Game") })
			m[9003] = nil
			m[PS5] = { mode = "video", name = "PS5" }
			assert.same({ false, "too many sources with a sync mode of their own; 1 of them is gone: Forget gone sources "
				.. "in the Source list" }, { s:set_mode(APPLE, "Game") })
		end)

		it("SC16: a lookup that fails changes nothing and forgets nothing", function()
			s:set_mode(APPLE, "Music")
			local before = c4.persist[sources.STORE_KEY]
			local busy = fresh({ get_devices = function() error("busy") end })
			local r = busy:reconcile(nil)
			assert.same({ 0, 1, false }, { r.gone, r.unknown, r.saved })
			assert.truthy(r.line:find("1 unknown", 1, true))
			assert.equal("music", busy:setting(APPLE))
			assert.equal(0, (busy:forget_gone()))
			assert.equal(before, c4.persist[sources.STORE_KEY])
		end)

		it("SC17: a device that comes back with its id gets its stored mode again", function()
			c4.persist[sources.STORE_KEY] = { [tostring(APPLE)] = { mode = "music", name = "Apple TV",
				file = "apple_tv_ip.c4z", kind = "media_player", room = "Living Room", at = 1 } }
			s = fresh()
			assert.equal(1, s:reconcile(BOX).kept)
			assert.same({ "music", "set" }, { s:mode_for({ selected = APPLE, kind = "watch" }, "second_output") })
		end)

		it("SC18: an id that now names another device is held; a new mode or Automatic ends the hold", function()
			c4.persist[sources.STORE_KEY] = { [tostring(APPLE)] = { mode = "none", name = "Game Console",
				file = "microsoft_xbox.c4z", at = 1 } }
			s = fresh()
			assert.equal(1, s:reconcile(BOX).held)
			assert.same({ "video", "default" }, { s:mode_for({ selected = APPLE, kind = "watch" }, "second_output") })
			assert.equal("Apple TV: Video (the Do not sync stored for Game Console is held)",
				s:entry_text(s:candidates(BOX)[1]))
			s:set_mode(APPLE, "Music")
			assert.is_nil(s:held(APPLE))
			assert.equal("music", s:setting(APPLE))
			assert.equal(0, s:reconcile(BOX).held)
			s:set_mode(APPLE, "Automatic")
			assert.is_nil(stored(APPLE), "Automatic forgets it")
		end)

		it("SC37: twins that share a driver file, whose ids a restore swapped, are held", function()
			fake.add_room(41, "Den")
			fake.add_device(400, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "media_player", proxy_id = 410,
				room_id = 41 })
			c4:Bind(410, 2000, RECEIVER, 1001, "HDMI")
			c4.persist[sources.STORE_KEY] = {
				[tostring(APPLE)] = { mode = "music", name = "Apple TV", file = "apple_tv_ip.c4z", room = "Den", at = 1 },
				["410"] = { mode = "video", name = "Den Apple TV", file = "apple_tv_ip.c4z", room = "Den", at = 1 },
			}
			s = fresh()
			local r = s:reconcile(BOX)
			assert.equal(2, r.held, "the same name in another room, and another name with the twin's file")
			assert.is_nil(s:setting(APPLE))
			assert.is_nil(s:setting(410))
			assert.same({ true, "Source Sync Mode of Apple TV: Video (kept for this device)" }, { s:keep(410) })
			assert.equal(1, s:reconcile(BOX).held, "one click each")
		end)

		it("SC38: a legacy entry renamed applies as today and gains its fingerprint", function()
			c4.persist[sources.STORE_KEY] = { [tostring(APPLE)] = { mode = "music", name = "Old Apple TV" } }
			s = fresh()
			assert.equal("music", s:setting(APPLE), "before any pass")
			local r = s:reconcile(BOX)
			assert.same({ 1, 0 }, { r.renamed, r.held })
			assert.same({ mode = "music", name = "Apple TV", file = "apple_tv_ip.c4z", kind = "media_player",
				room = "Living Room", slot = "1:1000", at = NOW }, stored(APPLE))
		end)

		it("a driver changed in place: the mode applies, the file is refreshed and logged", function()
			c4.persist[sources.STORE_KEY] = { [tostring(APPLE)] = { mode = "music", name = "Apple TV",
				file = "apple_tv_old.c4z", at = 1 } }
			s = fresh()
			local r = s:reconcile(BOX)
			assert.equal(1, r.changed)
			assert.equal("source modes: 0 kept, 0 renamed, 1 driver changed, 0 held, 0 gone; connected: 1", r.line)
			assert.equal("music", s:setting(APPLE))
			assert.equal("apple_tv_ip.c4z", stored(APPLE).file)
			local said = false
			for _, line in ipairs(lines) do
				said = said or line:find("has another driver (apple_tv_ip.c4z, was apple_tv_old.c4z)", 1, true) ~= nil
			end
			assert.is_true(said)
		end)

		it("SC39: an offer declined ends its Status tail and makes its entry forgettable", function()
			s:set_mode(APPLE, "Music")
			replace_apple()
			s:reconcile(BOX)
			assert.equal("Forget gone sources (1 gone, 1 has an offer)", s:forget_text())
			assert.is_false(s:decline(PS5), "a present source has no offer to decline")
			assert.is_true((s:decline(APPLE)))
			assert.same({}, s:offers(BOX))
			assert.equal("Forget gone sources (1)", s:forget_text())
			assert.equal(1, (s:forget_gone(BOX)))
			assert.is_nil(stored(APPLE))
		end)

		it("SC40: the candidate's guess applies meanwhile; the offer names the stored mode", function()
			add_console()
			s:set_mode(CONSOLE, "Video")
			fake.replace_device(CONSOLE_DEV, { id = NEW_DEV, proxy_id = NEW, driver = "microsoft_xbox.c4z" })
			assert.same({ "game", "guess" }, { s:mode_for({ selected = NEW, kind = "watch" }, "second_output") })
			assert.truthy(s:offers(BOX)[1].list_text:find("set to Video: give it Video", 1, true))
		end)

		it("SL15: Forget gone sources never takes an offer's source", function()
			s:set_mode(APPLE, "Music")
			s:modes()[9001] = { mode = "video", name = "Old Box" }
			local new = replace_apple()
			s:reconcile(BOX)
			assert.same({ 2, 1 }, { s:gone_count() })
			assert.equal("Forget gone sources (2 gone, 1 has an offer)", s:forget_text())
			assert.same({ 1, "Source Sync Modes: forgot 1 source that is gone" }, { s:forget_gone(BOX) })
			assert.equal("music", stored(APPLE).mode, "the offer's entry stays")
			assert.is_nil(stored(9001))
			assert.is_true(s:accept(APPLE, new))
		end)

		it("candidates called before reconcile does not overwrite a fingerprint (SL14)", function()
			c4.persist[sources.STORE_KEY] = { [tostring(APPLE)] = { mode = "game", name = "Game Console",
				file = "microsoft_xbox.c4z", at = 1 } }
			s = fresh()
			s:candidates(BOX)
			s:summary(BOX)
			assert.same({ "Game Console", "microsoft_xbox.c4z" }, { stored(APPLE).name, stored(APPLE).file })
			assert.equal(1, s:reconcile(BOX).held)
		end)

		it("checks the fingerprint's fields at load and drops what does not pass", function()
			c4.persist[sources.STORE_KEY] = {
				[tostring(APPLE)] = { mode = "music", name = "Apple TV", file = "evil file;rm.c4z", kind = "x y",
					slot = "1:abc", room = string.rep("r", 300), at = -5 },
				[tostring(PS5)] = { mode = "video", name = "PS5", file = "Sony_PS5.C4Z", kind = "dvd.c4i", slot = "1:1003",
					room = "", at = 1.5 },
				[tostring(RADIO)] = { mode = "music", name = "Radio", slot = string.rep("1", 20) .. ":1", at = "12" },
			}
			s = fresh()
			local m = s:modes()
			assert.same({ nil, nil, nil, nil }, { m[APPLE].file, m[APPLE].kind, m[APPLE].slot, m[APPLE].at })
			assert.is_true(#m[APPLE].room <= sources.NAME_MAX)
			assert.same({ "sony_ps5.c4z", "dvd.c4i", "1:1003" }, { m[PS5].file, m[PS5].kind, m[PS5].slot })
			assert.is_nil(m[PS5].room)
			assert.is_nil(m[PS5].at, "not a whole number")
			assert.same({ nil, 12 }, { m[RADIO].slot, m[RADIO].at })
		end)

		it("#637: loading what was saved gives the same record, and a pass over it writes nothing", function()
			-- the proxy's driver file (the fake adds ".c4i") → the kind read from it
			for proxy, kind in pairs({ ["dvd"] = "dvd", ["dvd.c4i"] = "dvd.c4i", ["dvd.c4z.c4i"] = "dvd.c4z.c4i",
				[""] = false }) do
				local what = "proxy file " .. proxy .. ".c4i"
				c4.persist[sources.STORE_KEY] = nil
				fake.delete_device(PS5)
				fake.add_device(PS5_DEV, { name = "PS5", driver = "sony_playstation5.c4z", proxy = proxy, proxy_id = PS5 })
				c4:Bind(PS5, 2000, RECEIVER, 1003, "HDMI")
				local now = NOW
				local deps = { time = function() return now end }
				s = fresh(deps)
				assert.is_true((s:set_mode(PS5, "Do not sync")), what)
				s:reconcile(BOX)
				local saved = stored(PS5)
				assert.equal(kind or nil, saved.kind, what)
				local writes = #c4.calls_to("PersistSetValue")
				for restart = 1, 3 do
					now = NOW + restart
					s = fresh(deps)
					assert.same(saved, s:modes()[PS5], what)
					s:reconcile(BOX)
					assert.same(saved, stored(PS5), what)
				end
				assert.equal(writes, #c4.calls_to("PersistSetValue"), what)
			end
		end)

		it("a store from before #609 works on names alone; mode and name stay readable to an older build", function()
			c4.persist[sources.STORE_KEY] = { [tostring(APPLE)] = { mode = "music", name = "Apple TV" },
				[tostring(PS5)] = { mode = "none", name = "PS5" } }
			s = fresh()
			assert.equal("music", s:setting(APPLE))
			assert.equal(2, s:reconcile(BOX).kept)
			assert.same({ "music", "Apple TV" }, { stored(APPLE).mode, stored(APPLE).name })
			assert.same({ "none", "PS5" }, { stored(PS5).mode, stored(PS5).name })
		end)

		it("one upstream walk per pass: a pass given `up` walks nothing", function()
			local walks = 0
			s = fresh({ bound_provider = function(device, binding)
				walks = walks + 1
				return c4:GetBoundProviderDevice(device, binding)
			end })
			s:set_mode(APPLE, "Music")
			local up = s:upstream(BOX)
			local one_walk = walks
			assert.is_true(one_walk > 0)
			walks = 0
			s:reconcile(BOX, up)
			s:candidates(BOX, up)
			s:summary(BOX, up)
			s:offers(BOX, up)
			s:source_list(BOX, up)
			s:attention(BOX)
			assert.equal(0, walks)
			s:reconcile(BOX)
			assert.equal(one_walk, walks, "nil walks once")
			walks = 0
			s:source_list(BOX)
			assert.equal(one_walk, walks)
		end)

		it("the Source list: offers with their decline, held entries, every source, then Forget gone sources",
			function()
				c4.persist[sources.STORE_KEY] = {
					[tostring(RADIO)] = { mode = "game", name = "Game Console", file = "microsoft_xbox.c4z", at = 3 },
					[tostring(APPLE)] = { mode = "music", name = "Apple TV", file = "apple_tv_ip.c4z", at = 1 },
				}
				s = fresh()
				local new = replace_apple()
				local list = s:source_list(BOX)
				assert.same({ "offer:" .. APPLE .. ":" .. new, "decline:" .. APPLE, "keep:" .. RADIO,
					"source:" .. APPLE, "source:" .. new, "source:" .. PS5, "source:" .. RADIO, "forget:gone" },
					item_values(list))
				for _, item in ipairs(list) do
					assert.is_true(#item.text <= sources.ENTRY_MAX, item.text)
				end
				assert.equal("Apple TV (device 120): Music (device gone)", list[4].text)
				assert.equal("Apple TV (device 170, Living Room): Video", list[5].text)
			end)
	end)
end)
