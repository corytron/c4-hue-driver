-- The Hue Sync Box driver (src/hue_syncbox/driver.lua and driver.xml) against
-- the fake runtime and the fake box (tests/helpers/fake_c4.lua, fake.syncbox;
-- tests/fixtures/hue_syncbox.lua), with a Hue Bridge driver standing behind
-- binding 1 as device 15 when bound. The contract is
-- docs/hdmi-sync-stage2-design.md §4 and §5 (S2), contracts C1 to C3 and C5
-- of docs/hdmi-sync-contracts.md, and the B and C rows of
-- docs/edge-cases-syncbox.md (EC). The modules each have their own spec;
-- this one drives them through the driver, as Director and the owner would.
-- Placeholders only: box 0A1B2C3D4E5F at 10.0.2.150, another id 0A1B2C3D4E60,
-- another address 192.0.2.41, bridge 001788fffe123abc, token TEST-TOKEN-NOT-REAL.

-- .busted's lpath does not name the box's tree (yet): its modules are syncbox.*.
if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

-- The release build's cases: tools/build.sh deletes syncbox/devhooks.lua
-- from every release stage (#547, docs/fakebox-design.md §7), so it is kept
-- out here, as it would be missing on the controller; the dev build's cases,
-- with it, are in the describe "a dev build's syncbox/devhooks.lua" below.
package.loaded["syncbox.devhooks"] = nil
package.preload["syncbox.devhooks"] = function()
	error("module 'syncbox.devhooks' not found (a release build)", 0)
end

local fake = require("helpers.fake_c4")
local log = require("common.log")
local F = require("fixtures.hue_syncbox")

local BOX_DEVICE = 2301
local BRIDGE = 15
local OTHER_ID = "0A1B2C3D4E60"
local MOVED_TO = "192.0.2.41"
local SHORT = "#4E5F"
local HOUR = 3600000
-- The rows a good read fills (driver.lua K.BOX_ROWS, Box ID excepted).
local BOX_ROWS = { "Sync Box", "Model", "Firmware", "Wiring", "Sync", "Inputs", "Bridge Link", "Input Switching" }

-- The store's persisted names (syncbox/store.lua's NAMES), as a box paired
-- in an earlier life left them.
-- #602 (docs/syncbox-awake-design.md 3.3): the once-per-install line about
-- Room Off was said in that earlier life too (its own spec leaves it out).
local PAIRED = {
	syncbox_token = F.TOKEN,
	syncbox_registration_id = F.REGISTRATION_ID,
	syncbox_box_id = F.BOX_ID,
	syncbox_address = F.ADDRESS,
	syncbox_rest_awake = 1,
}

local lines

local function capture()
	lines = {}
	log.sink = function(line) lines[#lines + 1] = line end
end

local function logged(text)
	for _, line in ipairs(lines) do
		if line:find(text, 1, true) then return line end
	end
	return nil
end

-- The index of the first log line holding `text`, or nil.
local function logged_at(text)
	for i, line in ipairs(lines) do
		if line:find(text, 1, true) then return i end
	end
	return nil
end

-- Every start is at local noon on 2026-11-17 (the rows' times read 12:00).
-- #603 removed stage 4's time-of-day periods, which this clock served.
local NOON = os.time({ year = 2026, month = 11, day = 17, hour = 12, min = 0, sec = 0 }) * 1000

-- The box device's Composer name, and its proxies' (the AV switch's is the
-- one Composer shows and renames).
local function name_device(name)
	local rec = fake.project.devices[BOX_DEVICE]
	if not rec then return end
	rec.name = name
	if rec.proxy_id and fake.project.devices[rec.proxy_id] then fake.project.devices[rec.proxy_id].name = name end
end

-- The AV switch proxy's id (the device Composer renames).
local function proxy_of_box()
	local rec = fake.project.devices[BOX_DEVICE]
	return rec and rec.proxy_id
end

-- opts.persist: the store before the start; opts.box: fake.syncbox's opts
-- (false: no box at all); opts.silent: the box does not answer; opts.bind:
-- bound to the bridge; opts.debug: Debug Mode On from the start;
-- opts.props: Composer's property values at the start; opts.now: the
-- controller's clock (ms, local noon by default); opts.name: the device's
-- Composer name (the box's own by default);
-- opts.before_late(env, c4): just before OnDriverLateInit. Returns env, c4,
-- the box handle.
local function load_box(opts)
	opts = opts or {}
	local props = {}
	if opts.debug then props["Debug Mode"] = "On" end
	for k, v in pairs(opts.props or {}) do props[k] = v end
	local env, c4 = fake.load_driver("hue_syncbox", props, { device_id = BOX_DEVICE })
	c4.now_ms = opts.now or NOON
	-- The device as the dealer named it: the box's own name unless opts.name
	-- (stage 4: names that agree pair silently, syncbox/names.lua).
	local state = opts.box and opts.box.state or F.state.HSB2
	name_device(opts.name or (type(state) == "table" and state.device and state.device.name) or "Hue Sync Box")
	for k, v in pairs(opts.persist or {}) do c4.persist[k] = v end
	local box = nil
	if opts.box ~= false then
		box = fake.syncbox(opts.box or {})
		if opts.silent then box:silence(true) end
	end
	env.OnDriverInit("DIT_STARTUP")
	if opts.bind then
		c4:Bind(BRIDGE, 2, BOX_DEVICE, 1, "HUE_SYNCBOX")
	end
	if opts.before_late then opts.before_late(env, c4) end
	env.OnDriverLateInit("DIT_STARTUP")
	return env, c4, box
end

-- `state` with the box's own automations off (#602, design 4.9: its power
-- save triggers, its CEC and hot-plug input switching and its auto-sync, as
-- the driver itself keeps them), so the driver's settings write sends
-- nothing and says nothing; the box's own settings have their own specs
-- (below, "#602").
local function quiet(state)
	local s = F.copy(state)
	local b = s.behavior
	if type(b) == "table" then
		for _, key in ipairs({ "inactivePowersave", "cecPowersave", "usbPowersave", "hpdInputSwitch" }) do
			if b[key] ~= nil then b[key] = 0 end
		end
		for n = 1, 4 do
			local i = b["input" .. n]
			if type(i) == "table" then
				for _, key in ipairs({ "cecInputSwitch", "hpdInputPortSwitch", "linkAutoSync" }) do
					if i[key] ~= nil then i[key] = 0 end
				end
			end
		end
	end
	return s
end

-- A box paired in an earlier life, answering with `state` (default HSB2),
-- its own input switching off unless extra.switching.
local function paired(state, extra)
	state = state or F.state.HSB2
	if not (extra and extra.switching) then state = quiet(state) end
	local opts = { persist = PAIRED, box = { state = state, registrations = { [F.REGISTRATION_ID] = F.TOKEN } } }
	for k, v in pairs(extra or {}) do
		if k ~= "switching" then opts[k] = v end
	end
	return load_box(opts)
end

-- Stage 3's helpers ----------------------------------------------------------

-- Everything the driver sent the AV switch proxy (5001): the UI Buttons'
-- icons go to their own bindings (stage 4).
local function to_av(c4)
	local out = {}
	for _, call in ipairs(c4.calls_to("SendToProxy")) do
		if call[1] == 5001 then out[#out + 1] = call end
	end
	return out
end

-- What the driver told the AV switch proxy: the params of each notify named
-- `command`, in order.
local function notifies(c4, command)
	local out = {}
	for _, call in ipairs(c4.calls_to("SendToProxy")) do
		if call[1] == 5001 and call[2] == command then out[#out + 1] = call[3] end
	end
	return out
end

local function puts(box)
	return box:requests_of("PUT", "/execution")
end

local function ex(box)
	return box.state.execution
end

-- #603 (docs/syncbox-levels-design.md 3.3): the session's levels write is a
-- PUT of brightness 200 and mode objects only (a programming Set Brightness
-- to another value is not one). HSB2 syncs video at High, game at Intense,
-- music at Moderate, brightness 100: its levels write sends video, music and
-- 200, and Last Action says so.
local LEVEL_KEYS = { brightness = true, video = true, game = true, music = true }
local FULL_BODY = { video = { intensity = "intense" }, music = { intensity = "intense" }, brightness = 200 }
local FULL_SAID = "Sync set to full for this session: brightness 200 %, intensity Intense (video, music)"

local function is_levels(body)
	if type(body) ~= "table" or next(body) == nil then return false end
	for k in pairs(body) do
		if not LEVEL_KEYS[k] then return false end
	end
	return body.brightness == nil or body.brightness == 200 or body.video ~= nil or body.game ~= nil
		or body.music ~= nil
end

-- The bodies of the levels PUTs, in order.
local function levels_puts(box)
	local out = {}
	for _, r in ipairs(box:requests_of("PUT", "/execution")) do
		if is_levels(r.json) then out[#out + 1] = r.json end
	end
	return out
end

-- The PUTs but the levels', in order (the route's, the guard's, the seat's).
local function route_puts(box)
	local out = {}
	for _, r in ipairs(box:requests_of("PUT", "/execution")) do
		if not is_levels(r.json) then out[#out + 1] = r end
	end
	return out
end

-- Composer's Set on a property row.
local function set_property(env, name, value)
	env.Properties[name] = value
	env.OnPropertyChanged(name)
end

-- A box paired in an earlier life, in power save on HDMI 1, its first reads
-- done; c4.calls emptied.
local function asleep(state, extra)
	local s = F.copy(state or F.state.HSB2)
	s.execution.mode, s.execution.syncActive, s.execution.hdmiActive = "powersave", false, false
	local env, c4, box = paired(s, extra)
	c4.advance(1000)
	c4.calls = {}
	return env, c4, box
end

-- The dev loop's reload (common/devloop.lua), as the reload spec at the end
-- runs it: OnDriverDestroyed, the driver's modules forgotten, driver.lua
-- again, both inits with DIT_UPDATING. Director's PersistData stays.
local function reload(env)
	env.OnDriverDestroyed()
	for name in pairs(package.loaded) do
		if (name:match("^syncbox%.") or name:match("^common%.")) and name ~= "common.log"
			and name ~= "common.devloop" then
			package.loaded[name] = nil
		end
	end
	local chunk = assert(loadfile("src/hue_syncbox/driver.lua"))
	setfenv(chunk, env)
	chunk()
	env.OnDriverInit("DIT_UPDATING")
	env.OnDriverLateInit("DIT_UPDATING")
end

local function action(env, name, params)
	local p = { ACTION = name }
	for k, v in pairs(params or {}) do p[k] = v end
	env.ExecuteCommand("LUA_ACTION", p)
end

local function pair(env, c4, box, address)
	action(env, "Pair Sync Box", { Box = "address", Address = address or F.ADDRESS })
	c4.advance(2000)
	box:hold_button()
	c4.advance(2000)
end

-- What the driver sent the bridge (C5): { command, params } in order. A
-- driver run from src/ has the dev loop, which forwards log lines as HUE_LOG
-- (common/devloop.lua); those are left out.
local function to_bridge(c4)
	local out = {}
	for _, m in ipairs(c4.sent) do
		if m.id == BRIDGE and m.command:find("^HUE_SYNCBOX_") then out[#out + 1] = { m.command, m.params } end
	end
	return out
end

local function keyed(box)
	local n = 0
	for _, r in ipairs(box.requests) do
		if r.keyed then n = n + 1 end
	end
	return n
end

-- An mDNS answer for _huesync._tcp.local (RFC 1035 §4.1, RFC 6763; the
-- shape syncbox_discovery_spec.lua answers with): a PTR to the box's
-- instance, its SRV on 443 (or `port`: the VM's fake box, #547), its TXT
-- (name, devicetype, uniqueid) and its A record, names written out in full.
local function mdns_answer(query_id, id, ip, port)
	local function u16(n) return string.char(math.floor(n / 256) % 256, n % 256) end
	local function name(n)
		local out = {}
		for label in n:gmatch("[^%.]+") do out[#out + 1] = string.char(#label) .. label end
		return table.concat(out) .. "\0"
	end
	local function record(owner, rtype, data)
		return name(owner) .. u16(rtype) .. u16(1) .. u16(0) .. u16(120) .. u16(#data) .. data
	end
	local service, instance, host = "_huesync._tcp.local", "HueSyncBox-" .. id .. "._huesync._tcp.local", id .. ".local"
	local txt = ""
	for _, item in ipairs({ "name=Living Room Sync Box", "devicetype=HSB2", "uniqueid=" .. id, "path=/api" }) do
		txt = txt .. string.char(#item) .. item
	end
	local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	return u16(query_id) .. u16(0x8400) .. u16(1) .. u16(1) .. u16(0) .. u16(3)
		.. name(service) .. u16(12) .. u16(1)
		.. record(service, 12, name(instance))
		.. record(instance, 33, u16(0) .. u16(0) .. u16(port or 443) .. name(host))
		.. record(instance, 16, txt)
		.. record(host, 1, string.char(tonumber(a), tonumber(b), tonumber(c), tonumber(d)))
end

-- The LAN answers every mDNS query the driver sends with `id` at `ip`
-- (its SRV on `srv_port`, 443 by default).
local function lan_answers(env, c4, id, ip, srv_port)
	local original = c4.SendToNetwork
	c4.SendToNetwork = function(self, binding, port, data)
		original(self, binding, port, data)
		local qid = data:byte(1) * 256 + data:byte(2)
		c4:SetTimer(1, function()
			env.ReceivedFromNetwork(binding, port, mdns_answer(qid, id, ip, srv_port))
		end)
	end
end

describe("Hue Sync Box driver (#534)", function()
	before_each(function()
		capture()
		log.set_debug(false)
	end)

	after_each(function()
		log.set_debug(false)
	end)

	describe("driver.xml (contracts C1)", function()
		local function xml()
			local file = assert(io.open("src/hue_syncbox/driver.xml"))
			local text = file:read("*a")
			file:close()
			return (text:gsub("<!%-%-.-%-%->", ""))
		end

		local function field(body, tag)
			return body and body:match("<" .. tag .. ">(.-)</" .. tag .. ">")
		end

		local function each(body, tag)
			local out = {}
			for inner in (body or ""):gmatch("<" .. tag .. ">(.-)</" .. tag .. ">") do out[#out + 1] = inner end
			return out
		end

		it("has the basics of C1", function()
			local x = xml()
			assert.equal("Hue Sync Box", field(x, "name"))
			assert.equal("Philips Hue", field(x, "manufacturer"))
			assert.equal("Hue Play HDMI Sync Box (local API)", field(x, "model"))
			assert.equal("lua_gen", field(x, "control"))
			assert.equal("ip", field(x, "controlmethod"))
			assert.equal("3.3.0", field(x, "minimum_os_version"))
			assert.truthy(x:find('<script jit="1" file="driver.lua"/>', 1, true))
			assert.equal("www/documentation.html", x:match('<documentation file="([^"]+)"'))
			assert.equal("images/devices_sm/hue_syncbox_16.png", x:match('<small image_source="c4z">(.-)</small>'))
			assert.equal("images/devices_lg/hue_syncbox_32.png", x:match('<large image_source="c4z">(.-)</large>'))
			assert.is_nil(x:find("<combo", 1, true))
		end)

		it("declares the five proxies of C1.1, the AV switch first and primary", function()
			local proxies = {}
			for attrs, name in xml():gmatch("<proxy%s([^>]*)>(.-)</proxy>") do
				proxies[#proxies + 1] = { attrs:match('proxybindingid="(%d+)"'), attrs:match('name="([^"]+)"'), name,
					attrs:find('primary="True"', 1, true) ~= nil }
			end
			assert.same({
				{ "5001", "Hue Sync Box", "avswitch", true },
				{ "5002", "Hue Sync", "uibutton", false },
				{ "5003", "Sync Brighter", "uibutton", false },
				{ "5004", "Sync Dimmer", "uibutton", false },
				{ "5005", "Sync Intensity", "uibutton", false },
			}, proxies)
		end)

		it("has the connections of C1.2 and the proxy bindings, and no room or Power Manager binding", function()
			local connections = {}
			for attrs, body in xml():gmatch("<connection([^>]*)>(.-)</connection>") do
				connections[#connections + 1] = table.concat({ field(body, "id"), field(body, "type"),
					field(body, "connectionname"), field(body, "consumer"), field(body, "classname"),
					attrs:match('proxybindingid="(%d+)"') or "-" }, " | ")
			end
			assert.same({
				"5001 | 2 | Hue Sync Box | False | AVSWITCH | -",
				"5002 | 2 | Hue Sync | False | UIBUTTON | -",
				"5003 | 2 | Sync Brighter | False | UIBUTTON | -",
				"5004 | 2 | Sync Dimmer | False | UIBUTTON | -",
				"5005 | 2 | Sync Intensity | False | UIBUTTON | -",
				"1000 | 5 | HDMI 1 | True | HDMI | 5001",
				"1001 | 5 | HDMI 2 | True | HDMI | 5001",
				"1002 | 5 | HDMI 3 | True | HDMI | 5001",
				"1003 | 5 | HDMI 4 | True | HDMI | 5001",
				"2000 | 5 | HDMI Out | False | HDMI | 5001",
				"3000 | 6 | HDMI 1 | True | HDMI | 5001",
				"3001 | 6 | HDMI 2 | True | HDMI | 5001",
				"3002 | 6 | HDMI 3 | True | HDMI | 5001",
				"3003 | 6 | HDMI 4 | True | HDMI | 5001",
				"4000 | 6 | HDMI Out | False | HDMI | 5001",
				"1 | 1 | Hue Bridge | True | HUE_SYNCBOX | -",
				-- #613 (5.8b, DD24): the wall device's ambient sensor, optional.
				"6000 | 1 | Ambient Light Level (Follower) | True | AMBIENT_LEVEL | -",
			}, connections)
			-- #531: no room binding (type 7, ids 7000-7999) and no Power Manager (8000-8999).
			for _, body in ipairs(each(xml(), "connection")) do
				local id = tonumber(field(body, "id"))
				assert.is_not.equal("7", field(body, "type"))
				assert.is_false(id >= 7000 and id <= 8999, "binding " .. id)
			end
		end)

		it("has exactly the capabilities of C1.3, and stage 4's Navigator icons for the four UI Buttons", function()
			local body = field(xml(), "capabilities")
			local icons = {}
			local each_button = '<navigator_display_option proxybindingid="(%d+)">(.-)</navigator_display_option>'
			for binding, inner in body:gmatch(each_button) do
				icons[binding] = inner
			end
			body = body:gsub("<navigator_display_option.-</navigator_display_option>", "")
			local caps = {}
			for name, value in body:gmatch("<([%w_]+)>(.-)</%1>") do caps[name] = value end
			assert.same({
				video_consumer_count = "4", video_provider_count = "1",
				audio_consumer_count = "4", audio_provider_count = "1",
				can_switch = "True", has_discrete_input_select = "True",
				can_switch_separately = "False", requires_separate_switching = "False",
				can_upclass = "False", can_downclass = "False",
				has_discrete_volume_control = "False", has_up_down_volume_control = "False",
				has_discrete_mute_control = "False", has_toggle_mute_control = "False",
				has_discrete_bass_control = "False", has_up_down_bass_control = "False",
				has_discrete_treble_control = "False", has_up_down_treble_control = "False",
				has_discrete_balance_control = "False", has_up_down_balance_control = "False",
				has_discrete_loudness_control = "False",
				has_audio_signal_sense = "False", has_video_signal_sense = "False",
			}, caps)
			-- UIB 104/_1: a default icon and one set per state, each at 300, 90, 70, 512 and 1024 px,
			-- under controller://driver/hue_syncbox/ (the package's www/).
			local function sets(inner)
				local out = {}
				local default = inner:gsub("<state.-</state>", "")
				local function sizes(text)
					local files = {}
					for w, h, url in text:gmatch('<Icon width="(%d+)" height="(%d+)">(.-)</Icon>') do
						assert.equal(w, h)
						files[#files + 1] = w .. "=" .. url:gsub("^controller://driver/hue_syncbox/", "")
					end
					return table.concat(files, " ")
				end
				out.default = sizes(default)
				for id, state in inner:gmatch('<state id="([%w_]+)">(.-)</state>') do out[id] = sizes(state) end
				return out
			end
			local function want(path)
				return string.format("300=icons/%s_300.png 90=icons/%s_90.png 70=icons/%s_70.png 512=icons/%s_512.png "
					.. "1024=icons/%s_1024.png", path, path, path, path, path)
			end
			assert.same({ "5002", "5003", "5004", "5005" }, (function()
				local keys = {}
				for k in pairs(icons) do keys[#keys + 1] = k end
				table.sort(keys)
				return keys
			end)())
			assert.same({ default = want("sync"), sync_on = want("sync_on"), sync_off = want("sync_off") },
				sets(icons["5002"]))
			assert.same({ default = want("brighter") }, sets(icons["5003"]))
			assert.same({ default = want("dimmer") }, sets(icons["5004"]))
			assert.same({ default = want("intensity"), intensity_subtle = want("intensity_subtle"),
				intensity_moderate = want("intensity_moderate"), intensity_high = want("intensity_high"),
				intensity_intense = want("intensity_intense") }, sets(icons["5005"]))
			-- Every icon the XML names is in the package (tools/make_icons.py draws them).
			for path in xml():gmatch("controller://driver/hue_syncbox/([^<]+)</Icon>") do
				local file = io.open("src/hue_syncbox/www/" .. path, "rb")
				assert.truthy(file, "src/hue_syncbox/www/" .. path .. " is missing")
				file:close()
			end
		end)

		it("declares the stage 2 rows in S2 §5's order, then stage 3's and the guard's settings, all read-only but "
			.. "the settings", function()
			local names, writable = {}, {}
			for _, body in ipairs(each(xml(), "property")) do
				names[#names + 1] = field(body, "name")
				if field(body, "readonly") == "false" then writable[#writable + 1] = field(body, "name") end
			end
			assert.same({ "Driver Version", "Debug Mode", "Status", "Online", "Last Action", "Last Action (2)",
				"Last Action (3)", "Last Action (4)", "Last Action (5)", "Last Action (6)", "Sync Box", "Model", "Firmware",
				"Box ID", "Box Address", "Wiring", "Sync", "Inputs", "Bridge Link", "Entertainment Area", "Input Switching",
				"Sync Interruptions", "HDMI 1 Sync Mode", "HDMI 2 Sync Mode", "HDMI 3 Sync Mode", "HDMI 4 Sync Mode",
				"Follow Room", "Source Sync Modes", "Ambient Bright From", "When Sync Ends By Itself" }, names,
				"#602 (design 3.2): At Room Off and When The Source Leaves The Box are gone; #603 (levels 2.1): the ten "
				.. "period rows are gone; #613 (2.9): Ambient Bright From")
			assert.same({ "Debug Mode", "Entertainment Area", "HDMI 1 Sync Mode", "HDMI 2 Sync Mode", "HDMI 3 Sync Mode",
				"HDMI 4 Sync Mode", "Follow Room", "Ambient Bright From", "When Sync Ends By Itself" }, writable)
		end)

		it("declares the settings of contracts C1.4 and research §7.2 with their items and defaults (S3 §5; stage 4)",
			function()
			local props = {}
			for _, body in ipairs(each(xml(), "property")) do
				props[field(body, "name")] = { type = field(body, "type"), items = table.concat(each(body, "item"), "/"),
					default = field(body, "default"), range = field(body, "minimum") and (field(body, "minimum") .. ".."
						.. field(body, "maximum")) or nil }
			end
			for n = 1, 4 do
				assert.same({ type = "LIST", items = "Automatic/Video/Game/Music/Do not sync", default = "Automatic" },
					props["HDMI " .. n .. " Sync Mode"])
			end
			assert.is_nil(props["At Room Off"], "#602 (design 3.2)")
			assert.is_nil(props["When The Source Leaves The Box"])
			assert.same({ type = "DYNAMIC_LIST", items = "" }, props["Follow Room"])
			assert.equal("STRING", props["Source Sync Modes"].type)
			-- #586 (docs/syncbox-resync-design.md 8): the Resume Guard's policy, the safe one first.
			assert.same({ type = "LIST", items = "Resume after an HDMI change only/Resume unless someone stopped it/"
				.. "Leave it", default = "Resume after an HDMI change only" }, props["When Sync Ends By Itself"])
			-- #602 (N5): Leave it lets a resync end the sync, and its help says so.
			local policy = xml():match("<name>When Sync Ends By Itself</name>.-<tooltip>(.-)</tooltip>")
			assert.truthy(policy:find("Leave it: such a change ends the sync and nothing starts it again", 1, true), policy)
			assert.equal("STRING", props["Sync Interruptions"].type)
			-- Contracts C1.4: the box's areas.
			assert.same({ type = "DYNAMIC_LIST", items = "" }, props["Entertainment Area"])
			-- #603 (docs/syncbox-levels-design.md 2.1): no period row is left, and no
			-- level property takes their place.
			for _, name in ipairs({ "Periods", "Day Starts", "Evening Starts", "Night Starts", "Day Intensity",
				"Evening Intensity", "Night Intensity", "Day Brightness", "Evening Brightness", "Night Brightness" }) do
				assert.is_nil(props[name], name)
			end
			for name in pairs(props) do
				assert.falsy(name:find("Intensity", 1, true) or name:find("Brightness", 1, true), name)
			end
		end)

		it("offers Pair Sync Box, Sync Box Settings, Fix Sync Picture, Set Source Sync Mode, Diagnostics and Forget "
			.. "Pairing", function()
			local actions = {}
			for _, body in ipairs(each(xml(), "action")) do
				local params = {}
				for _, p in ipairs(each(body, "param")) do
					params[#params + 1] = field(p, "name") .. ":" .. field(p, "type") .. ":" .. table.concat(each(p, "item"), "/")
				end
				actions[#actions + 1] = field(body, "sort_order") .. " " .. field(body, "command") .. " ("
					.. table.concat(params, ", ") .. ")"
			end
			assert.same({
				"1 Pair Sync Box (Box:CUSTOM_SELECT:SyncBoxList:, Address:STRING:)",
				"2 Sync Box Settings (What:CUSTOM_SELECT:SyncBoxSettingsList:)",
				-- #602 (design 7.7, AD13): the repair of a sync with no picture, once.
				"3 Fix Sync Picture ()",
				"4 Set Source Sync Mode (Source:CUSTOM_SELECT:SourceList:, Mode:LIST:Automatic/Video/Game/Music/Do not sync)",
				"5 Diagnostics (What:LIST:Check the box now/Read everything from the box now/"
					.. "Show the box's raw state in the Lua output)",
				"6 Forget Pairing (Confirm:LIST:No/Yes)",
			}, actions)
		end)

		it("declares the commands of contracts C1.6 in their order, with their parameters", function()
			local commands = {}
			for _, body in ipairs(each(field(xml(), "commands"), "command")) do
				local params = {}
				for _, p in ipairs(each(body, "param")) do
					local range = field(p, "minimum") and ("[" .. field(p, "minimum") .. ".." .. field(p, "maximum") .. "]") or ""
					params[#params + 1] = field(p, "name") .. ":" .. field(p, "type") .. range
						.. (#each(p, "item") > 0 and (":" .. table.concat(each(p, "item"), "/")) or "")
				end
				-- #602 (design 3.4): Power Save's description is the contract's own words.
				assert.truthy(field(body, "name") == "Power Save" or field(body, "description"):find("NAME", 1, true),
					field(body, "name"))
				commands[#commands + 1] = field(body, "sort_order") .. " " .. field(body, "name")
					.. (#params > 0 and (" (" .. table.concat(params, ", ") .. ")") or "")
			end
			local tens = {}
			for v = 0, 200, 10 do tens[#tens + 1] = v .. " %" end
			assert.same({
				"0 Start Sync",
				"1 Stop Sync",
				"2 Toggle Sync",
				"3 Set Sync Mode (Mode:LIST:Video/Music/Game)",
				"4 Set Intensity (Intensity:LIST:Subtle/Moderate/High/Intense)",
				"5 Next Intensity",
				"6 Set Brightness (Brightness:RANGED_INTEGER[0..200])",
				"7 Adjust Brightness (Step:RANGED_INTEGER[-200..200])",
				"8 Set Entertainment Area (Area:DYNAMIC_LIST)",
				"9 Apply Sync Settings (Mode:LIST:Leave/Video/Music/Game, Intensity:LIST:Leave/Subtle/Moderate/High/Intense, "
					.. "Brightness:LIST:Leave/" .. table.concat(tens, "/") .. ", Area:DYNAMIC_LIST, Start:LIST:Leave/Start/Stop)",
				"10 Power Save",
				"11 Wake",
				"12 Select HDMI Input (Input:LIST:HDMI 1/HDMI 2/HDMI 3/HDMI 4)",
				"13 Get Ready",
				"14 Fix Sync Picture",
			}, commands)
			-- #602 (design 3.4): kept in its place for old programming, refused.
			assert.equal("Kept for old programming: does nothing, the box stays awake",
				xml():match("<name>Power Save</name>%s*<description>(.-)</description>"))
			local select_input = xml():match("<name>Select HDMI Input</name>%s*<description>(.-)</description>")
			assert.truthy(select_input:find("room does not follow", 1, true), "its description warns (C1.6)")
			-- #603 (docs/syncbox-levels-design.md 2.2, LD5): Start Sync carries no
			-- levels, and Next Intensity steps down; the names stay.
			assert.equal("Start syncing NAME", xml():match("<name>Start Sync</name>%s*<description>(.-)</description>"))
			assert.equal("Step the sync intensity of NAME down to the next one (Intense, High, Moderate, Subtle, "
				.. "Intense)", xml():match("<name>Next Intensity</name>%s*<description>(.-)</description>"))
		end)

		it("declares the events of contracts C1.7 with their fixed ids", function()
			local events = {}
			for _, body in ipairs(each(field(xml(), "events"), "event")) do
				assert.truthy(field(body, "description"):find("NAME", 1, true), field(body, "name"))
				events[#events + 1] = field(body, "id") .. " " .. field(body, "name")
			end
			assert.same({ "1 Sync Started", "2 Sync Stopped", "3 Sync Mode Changed", "4 Intensity Changed",
				"5 Brightness Changed", "6 HDMI Input Changed", "7 Entertainment Area Changed", "8 Sync Taken Over",
				"9 Powered On", "10 Power Save", "11 Online", "12 Offline", "13 Sync Interrupted", "14 Sync Resumed",
				"15 Sync Resume Given Up", "16 Sync Ready", "17 Sync Not Ready" }, events)
		end)

		it("declares the conditionals of contracts C1.8, each answered by TestCondition", function()
			local conditionals = {}
			for _, body in ipairs(each(field(xml(), "conditionals"), "conditional")) do
				assert.truthy(field(body, "description"):find("NAME", 1, true), field(body, "name"))
				local items = table.concat(each(body, "item"), "/")
				conditionals[#conditionals + 1] = table.concat({ field(body, "id"), field(body, "name"), field(body, "type"),
					field(body, "condition_statement"), items ~= "" and items or (field(body, "minimum") and (field(body,
					"minimum") .. ".." .. field(body, "maximum")) or (field(body, "true_text") .. "/" .. field(body,
					"false_text"))) }, " | ")
			end
			assert.same({
				"0 | BOOL_SYNC_ACTIVE | BOOL | Sync Active | True/False",
				"1 | LIST_SYNC_MODE | LIST | Sync Mode | Video/Music/Game/Off",
				"2 | LIST_INTENSITY | LIST | Intensity | Subtle/Moderate/High/Intense",
				"3 | LIST_HDMI_INPUT | LIST | HDMI Input | HDMI 1/HDMI 2/HDMI 3/HDMI 4",
				"4 | NUMBER_BRIGHTNESS | NUMBER | Brightness | 0..200",
				"5 | BOOL_POWERED_ON | BOOL | Powered On | True/False",
				"6 | BOOL_ONLINE | BOOL | Online | True/False",
				"7 | BOOL_SYNC_READY | BOOL | Sync Ready | True/False",
			}, conditionals)
		end)
	end)

	describe("a new device (S2 §5)", function()
		it("loads from Composer's driver search, unpaired and unbound, and says so", function()
			local env, c4, box = load_box()
			assert.equal("Not paired: run Pair Sync Box", env.Properties["Status"])
			assert.equal("1", env.Properties["Driver Version"])
			assert.equal("", env.Properties["Box ID"])
			assert.same({}, box.requests, "nothing goes to a box before Pair Sync Box")
			assert.same({}, c4.calls_to("SendToProxy"))
			assert.same({}, to_bridge(c4))
		end)

		it("searches the network at first load and every hour while unpaired (S2 §3.7)", function()
			local _, c4 = load_box({ box = false })
			local connects = function()
				local port = c4.network[6008] and c4.network[6008].ports[5353]
				return port and port.connects or 0
			end
			assert.equal(1, connects(), "the first search")
			c4.advance(HOUR)
			assert.equal(2, connects(), "the hourly search")
		end)

		it("lists a box the search found once its identity answered, and counts it in Status", function()
			local env, c4 = load_box({ box = false })
			local box = fake.syncbox({ state = F.state.HSB2 })
			lan_answers(env, c4, F.BOX_ID, F.ADDRESS)
			action(env, "Pair Sync Box", {})
			assert.truthy(fake.last_action(env):find("searching the network", 1, true))
			c4.advance(20000)
			assert.equal("Not paired: 1 Hue sync box found (run Pair Sync Box)", env.Properties["Status"])
			local list = fake.custom_select(env, "SyncBoxList")
			assert.same({ text = "Hue Sync Box (8K) " .. SHORT .. ", Living Room Sync Box, " .. F.ADDRESS,
				value = "box:" .. F.BOX_ID }, list[1])
			assert.same({ text = "Type an address (under Address)", value = "address" }, list[#list])
			assert.equal(0, keyed(box), "a candidate gets no token")
			-- Picked from the list, it pairs.
			action(env, "Pair Sync Box", { Box = "box:" .. F.BOX_ID })
			c4.advance(2000)
			box:hold_button()
			c4.advance(2000)
			assert.equal("Paired with Hue Sync Box (8K) " .. SHORT .. " at " .. F.ADDRESS, fake.last_action(env))
		end)
	end)

	describe("Pair Sync Box (S2 §4)", function()
		it("checks the box, counts the window down every 10 s, then pairs, fills the rows and polls", function()
			local env, c4, box = load_box({ bind = true })
			action(env, "Pair Sync Box", { Box = "address", Address = F.ADDRESS })
			assert.equal("Hold the button on the sync box for 3 seconds (2:00 left)", fake.last_action(env))
			assert.equal("Hold the button on the sync box for 3 seconds (2:00 left)", env.Properties["Status"])
			c4.advance(10000)
			assert.equal("Hold the button on the sync box for 3 seconds (1:50 left)", env.Properties["Status"])
			assert.equal("Hold the button on the sync box for 3 seconds (2:00 left)", fake.last_action(env),
				"Last Action says it once")
			box:hold_button()
			c4.advance(1000)
			assert.equal("Paired with Hue Sync Box (8K) " .. SHORT .. " at " .. F.ADDRESS, fake.last_action(env))
			-- #602 (design 4.9): the box's own automations are the driver's to
			-- turn off, so a box that switches inputs by itself puts nothing on
			-- Attention.
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			assert.equal("Online", env.Properties["Online"])
			assert.equal("Living Room Sync Box", env.Properties["Sync Box"])
			assert.equal("Hue Play HDMI Sync Box 8K (HSB2)", env.Properties["Model"])
			-- #602 (design 4.9): the update hour on the controller's clock.
			assert.truthy(env.Properties["Firmware"]:match("^2%.5%.4 %(API level 14%); updates at %d%d:%d%d$"),
				env.Properties["Firmware"])
			assert.equal(F.BOX_ID, env.Properties["Box ID"])
			assert.equal(F.ADDRESS, env.Properties["Box Address"])
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Sync"])
			assert.equal("1 Apple TV (on), 2 PlayStation, 3 HDMI 3, 4 HDMI 4", env.Properties["Inputs"])
			assert.equal("Hue Bridge 001788fffe123abc, streaming", env.Properties["Bridge Link"])
			-- #602 (design 4.9): kept off by the driver itself; the first write
			-- waits for two reads 10 s apart.
			assert.truthy(env.Properties["Input Switching"]:find("^Kept off by Control4; turning off "),
				env.Properties["Input Switching"])
			-- The registration names the device (EC B3) and the app (C2).
			local post = box:requests_of("POST", "/registrations")
			assert.equal("c4-hue", post[#post].json.appName)
			-- HELLO to the bound bridge with the box, its bridge and its area (C5),
			-- and its sync state once a read showed it (stage 4 §6), with the
			-- Resume Guard's keeping flag (#586: false, no sync of Control4's).
			local sent = to_bridge(c4)
			assert.equal("HUE_SYNCBOX_HELLO", sent[#sent][1])
			-- #613 (5.7): with the room as the box sees it and `sessions`.
			assert.same({ device_id = tostring(BOX_DEVICE), box_id = F.BOX_ID, bridge_id = F.BRIDGE_ID,
				area_id = F.AREA.tv, syncing = "true", keeping = "false", room = "unknown", sessions = "true" },
				sent[#sent][2])
			-- Polling: a read every 5 s while the box is on.
			local reads = #box:requests_of("GET", "")
			c4.advance(5000)
			assert.equal(reads + 1, #box:requests_of("GET", ""))
			assert.equal(F.TOKEN, c4.persist.syncbox_token)
		end)

		-- The house's first start could not read the box id, the address or the
		-- registration id, the fields PersistGetValue was asked for with an
		-- explicit false [house, build 682, 2026-11-17, #547]. Here the runtime
		-- raises on any explicit encrypted flag but true, PersistSetValue's too.
		it("keeps the box id, address and registration across a restart after pairing, with no warnings (#547)", function()
			local function strict(c4)
				local get, set = c4.PersistGetValue, c4.PersistSetValue
				c4.PersistGetValue = function(self, name, ...)
					if select("#", ...) > 0 and (...) ~= true then error("PersistGetValue: bad argument #2", 2) end
					return get(self, name, ...)
				end
				c4.PersistSetValue = function(self, name, value, ...)
					if select("#", ...) > 0 and (...) ~= true then error("PersistSetValue: bad argument #3", 2) end
					return set(self, name, value, ...)
				end
			end
			local function start(persist, box_opts)
				local env, c4 = fake.load_driver("hue_syncbox", {}, { device_id = BOX_DEVICE })
				name_device("Living Room Sync Box")
				strict(c4)
				for k, v in pairs(persist) do c4.persist[k] = v end
				box_opts.state = box_opts.state or quiet(F.state.HSB2)
				local box = fake.syncbox(box_opts)
				env.OnDriverInit("DIT_STARTUP")
				env.OnDriverLateInit("DIT_STARTUP")
				return env, c4, box
			end
			local env, c4, box = start({}, {})
			pair(env, c4, box)
			assert.equal("Paired with Hue Sync Box (8K) " .. SHORT .. " at " .. F.ADDRESS, fake.last_action(env))
			assert.same({ F.TOKEN, F.REGISTRATION_ID, F.BOX_ID, F.ADDRESS }, { c4.persist.syncbox_token,
				c4.persist.syncbox_registration_id, c4.persist.syncbox_box_id, c4.persist.syncbox_address })
			-- The restart: a new Lua state with what Director kept.
			local kept = {}
			for k, v in pairs(c4.persist) do kept[k] = v end
			env = start(kept, { registrations = { [F.REGISTRATION_ID] = F.TOKEN } })
			assert.equal(F.BOX_ID, env.Properties["Box ID"])
			assert.equal(F.ADDRESS, env.Properties["Box Address"])
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			assert.equal("Online", env.Properties["Online"])
			for _, line in ipairs(lines) do
				assert.is_nil(line:find("could not read the stored", 1, true), line)
				assert.is_nil(line:find("could not store", 1, true), line)
				assert.is_nil(line:find("is not usable", 1, true), line)
			end
		end)

		it("ends with the reason in words when the button is not held within 2 minutes", function()
			local env, c4, box = load_box()
			action(env, "Pair Sync Box", { Box = "address", Address = F.ADDRESS })
			c4.advance(121000)
			assert.equal("Not paired: the button on the sync box at " .. F.ADDRESS .. " was not held within 2 minutes; "
				.. "run Pair Sync Box again", fake.last_action(env))
			assert.equal("Not paired: run Pair Sync Box", env.Properties["Status"])
			assert.is_nil(c4.persist.syncbox_token)
			local posts = #box:requests_of("POST", "/registrations")
			c4.advance(10000)
			assert.equal(posts, #box:requests_of("POST", "/registrations"), "no POST after the window")
		end)

		it("refuses an address that is no IPv4 address, a camera, and nothing at the address", function()
			local env, c4 = load_box({ box = { device = F.device.HSC001 } })
			action(env, "Pair Sync Box", { Box = "address", Address = "10.0.2.150/x" })
			assert.equal("Not paired: 10.0.2.150/x is not an IPv4 address (four numbers, as 10.0.2.150)",
				fake.last_action(env))
			action(env, "Pair Sync Box", { Box = "address", Address = F.ADDRESS })
			c4.advance(1000)
			assert.equal("Not paired: " .. F.ADDRESS .. " is a Hue Play Screen Sync camera, not an HDMI sync box",
				fake.last_action(env))
			action(env, "Pair Sync Box", { Box = "address", Address = MOVED_TO })
			-- Nothing at that address: the transfer ends without an answer.
			for _, t in ipairs(c4.transfers) do t:done(7, "Couldn't connect to server") end
			c4.advance(1000)
			assert.equal("Not paired: nothing answers at " .. MOVED_TO, fake.last_action(env))
			assert.equal("Not paired: run Pair Sync Box", env.Properties["Status"])
		end)

		it("refuses host:port without syncbox/devhooks.lua, as a release build does (#547)", function()
			local env, _, box = load_box()
			for _, typed in ipairs({ F.ADDRESS .. ":8443", F.ADDRESS .. ":443" }) do
				action(env, "Pair Sync Box", { Box = "address", Address = typed })
				assert.equal("Not paired: " .. typed .. " is not an IPv4 address (four numbers, as 10.0.2.150)",
					fake.last_action(env))
			end
			assert.same({}, box.requests)
		end)

		it("refuses another box while one is paired (Forget Pairing first)", function()
			local other = F.copy(F.state.HSB2)
			other.device.uniqueId = OTHER_ID
			local env, c4 = paired()
			fake.syncbox({ address = MOVED_TO, state = other })
			action(env, "Pair Sync Box", { Box = "address", Address = MOVED_TO })
			c4.advance(1000)
			assert.equal("Not paired: " .. MOVED_TO .. " is Hue Sync Box (8K) #4E60, not the paired " .. SHORT
				.. "; Forget Pairing first to pair another box", fake.last_action(env))
			assert.equal(F.ADDRESS, env.Properties["Box Address"], "the paired box stays")
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
		end)

		it("keeps the token out of every log line, row and message, Debug Mode on", function()
			local env, c4, box = load_box({ bind = true, debug = true })
			pair(env, c4, box)
			c4.advance(30000)
			action(env, "Diagnostics", { What = "Show the box's raw state in the Lua output" })
			action(env, "Forget Pairing", { Confirm = "Yes" })
			c4.advance(30000)
			for _, line in ipairs(lines) do
				assert.is_nil(line:find(F.TOKEN, 1, true), line)
			end
			for _, call in ipairs(c4.calls_to("UpdateProperty")) do
				assert.is_nil(tostring(call[2]):find(F.TOKEN, 1, true), call[1])
			end
			for _, m in ipairs(c4.sent) do
				for k, v in pairs(m.params or {}) do
					assert.is_nil(tostring(v):find(F.TOKEN, 1, true), k)
				end
			end
		end)
	end)

	describe("Forget Pairing (S2 §4 step 4; EC C5)", function()
		it("asks for Yes first", function()
			local env, _, box = paired()
			action(env, "Forget Pairing", { Confirm = "No" })
			assert.equal("Forget Pairing: not confirmed (pick Yes under Confirm)", fake.last_action(env))
			assert.same({}, box:requests_of("DELETE"))
		end)

		it("deletes the registration, clears the rows but Box Address, stops polling and says goodbye", function()
			local env, c4, box = paired(nil, { bind = true })
			c4.advance(1000)
			action(env, "Forget Pairing", { Confirm = "Yes" })
			c4.advance(1000)
			assert.equal(1, #box:requests_of("DELETE", "/registrations/" .. F.REGISTRATION_ID))
			assert.equal("Forgot the pairing with Hue Sync Box (8K) " .. SHORT .. ": its registration on the box is removed",
				fake.last_action(env))
			assert.equal("Not paired: run Pair Sync Box", env.Properties["Status"])
			for _, name in ipairs({ "Sync Box", "Model", "Firmware", "Box ID", "Wiring", "Sync", "Inputs", "Bridge Link",
				"Input Switching", "Online" }) do
				assert.equal("", env.Properties[name], name)
			end
			assert.equal(F.ADDRESS, env.Properties["Box Address"])
			assert.is_nil(c4.persist.syncbox_token)
			assert.equal(F.ADDRESS, c4.persist.syncbox_address, "kept for the next Pair Sync Box")
			local sent = to_bridge(c4)
			assert.equal("HUE_SYNCBOX_GOODBYE", sent[#sent][1])
			assert.equal(F.BOX_ID, sent[#sent][2].box_id)
			local requests = #box.requests
			c4.advance(60000)
			assert.equal(requests, #box.requests, "no more reads")
		end)

		it("says the registration stays on the box when the box does not answer", function()
			local env, c4, box = paired()
			c4.advance(1000)
			box:silence(true)
			action(env, "Forget Pairing", { Confirm = "Yes" })
			c4.advance(30000)
			assert.equal("Forgot the pairing with Hue Sync Box (8K) " .. SHORT .. ": the box did not answer, so its "
				.. "registration stays on the box until removed in the Hue Sync app", fake.last_action(env))
			assert.equal("Not paired: run Pair Sync Box", env.Properties["Status"])
			-- A long Last Action continues on its second row, shown, the rest hidden.
			assert.truthy(env.Properties["Last Action (2)"] ~= "")
			assert.equal(0, c4.property_attribs["Last Action (2)"])
			assert.equal(1, c4.property_attribs["Last Action (3)"])
		end)
	end)

	describe("at start with a stored token (S2 §4 step 5)", function()
		it("checks the identity with the stored id, then polls, and says hello to the bridge", function()
			local env, c4, box = paired(nil, { bind = true })
			local device = box:requests_of("GET", "/device")
			assert.equal(1, #device)
			assert.is_false(device[1].keyed, "the identity check carries no token")
			assert.is_true(box.requests[2].keyed and box.requests[2].authorized)
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			assert.equal(F.BOX_ID, env.Properties["Box ID"])
			local sent = to_bridge(c4)
			assert.equal("HUE_SYNCBOX_HELLO", sent[1][1])
			assert.equal(F.BOX_ID, sent[1][2].box_id)
		end)

		it("sends no token where another device answers, and says so (EC B12)", function()
			local other = F.copy(F.state.HSB2)
			other.device.uniqueId = OTHER_ID
			local env, c4, box = paired(other)
			c4.advance(60000)
			assert.equal("Another device answers at " .. F.ADDRESS .. " (expected " .. SHORT .. "); Pair Sync Box to find it",
				env.Properties["Status"])
			assert.equal(0, keyed(box))
			assert.truthy(logged("the token is not sent there"))
		end)

		it("follows the box to a new address the search finds, after the identity proved it (EC B11)", function()
			local env, c4, box = paired()
			-- A new DHCP lease: the box answers at another address, nothing at the old one.
			box:move(MOVED_TO)
			lan_answers(env, c4, F.BOX_ID, MOVED_TO)
			local before = #box.requests
			c4.advance(8 * 60000)
			assert.equal("Hue Sync Box (8K) " .. SHORT .. " moved to " .. MOVED_TO .. "; address updated",
				fake.last_action(env))
			assert.equal(MOVED_TO, env.Properties["Box Address"])
			assert.equal(MOVED_TO, c4.persist.syncbox_address)
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			assert.equal("Online", env.Properties["Online"])
			local after = 0
			for i = before + 1, #box.requests do
				if box.requests[i].keyed and box.requests[i].url:find(MOVED_TO, 1, true) then after = after + 1 end
			end
			assert.truthy(after > 0, "the reads go to the new address")
		end)
	end)

	describe("offline and back (C2, #428; EC B13)", function()
		it("goes offline after 5 minutes without an answer and online at the first good read", function()
			local env, c4, box = paired()
			box:silence(true)
			c4.advance(4 * 60000)
			assert.equal("Online", env.Properties["Online"], "under 5 minutes nothing shows")
			c4.advance(2 * 60000)
			assert.truthy(env.Properties["Online"]:match("^Offline since %d+:%d%d$"), env.Properties["Online"])
			assert.truthy(env.Properties["Status"]:match("^Offline since %d+:%d%d %(10%.0%.2%.150 does not answer%)$"),
				env.Properties["Status"])
			assert.truthy(c4.persist.syncbox_offline_since, "the outage is kept for a restart")
			box:silence(false)
			c4.advance(2 * 60000)
			assert.equal("Online", env.Properties["Online"])
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			assert.is_nil(c4.persist.syncbox_offline_since)
		end)

		it("keeps an outage's time across a restart and reports it once (#428 D14)", function()
			local since = 1000000 - 10 * 60000
			local persist = { syncbox_offline_since = since }
			for k, v in pairs(PAIRED) do persist[k] = v end
			local env, c4, box = load_box({ persist = persist, debug = true, box = { state = F.state.HSB2,
				registrations = { [F.REGISTRATION_ID] = F.TOKEN } } })
			assert.equal("Online", env.Properties["Online"], "it answers at once: the outage is over")
			assert.is_nil(c4.persist.syncbox_offline_since)
			assert.truthy(logged("online: " .. F.ADDRESS .. " answers again"))
			assert.is_nil(logged("offline:"), "no second report of the outage")
			assert.truthy(#box:requests_of("GET", "") > 0)
		end)

		-- The house, dev 695: a reload while the box did not answer left Online
		-- and the box rows empty until it answered (C1.9: at start the values
		-- come from persisted ones; #428: Online is never empty while paired).
		it("shows Not reached since the start in Online and the last good read's rows while the box does not answer "
			.. "after a restart", function()
			local env, c4 = paired()
			c4.advance(1000)
			local before = {}
			for _, name in ipairs(BOX_ROWS) do before[name] = env.Properties[name] end
			assert.equal("Apple TV", before["Inputs"]:match("^1 (Apple TV)"))
			local kept = {}
			for k, v in pairs(c4.persist) do kept[k] = v end
			-- The restart, the box silent.
			local env2, c4b, box = load_box({ persist = kept, silent = true,
				box = { state = F.state.HSB2, registrations = { [F.REGISTRATION_ID] = F.TOKEN } } })
			assert.truthy(env2.Properties["Online"]:match("^Not reached since %d+:%d%d$"), env2.Properties["Online"])
			for _, name in ipairs(BOX_ROWS) do
				assert.equal(before[name], env2.Properties[name], name)
			end
			assert.truthy(env2.Properties["Status"]:match("^Checking the sync box at 10%.0%.2%.150"), env2.Properties["Status"])
			c4b.advance(60000)
			assert.truthy(env2.Properties["Online"]:match("^Not reached since %d+:%d%d$"), env2.Properties["Online"])
			assert.truthy(env2.Properties["Status"]:match("^Waiting for the sync box at 10%.0%.2%.150 %(no answer since "),
				env2.Properties["Status"])
			assert.equal(before["Sync"], env2.Properties["Sync"])
			c4b.advance(5 * 60000)
			assert.truthy(env2.Properties["Online"]:match("^Offline since %d+:%d%d$"), env2.Properties["Online"])
			assert.equal(before["Inputs"], env2.Properties["Inputs"], "the rows stay through the outage")
			box:silence(false)
			c4b.advance(2 * 60000)
			assert.equal("Online", env2.Properties["Online"])
			assert.equal(before["Sync"], env2.Properties["Sync"])
		end)

		it("never shows another box's persisted rows, and forgets them with the pairing", function()
			local env, c4 = paired()
			c4.advance(1000)
			assert.truthy(c4.persist.syncbox_rows, "the last good read's rows are kept")
			action(env, "Forget Pairing", { Confirm = "Yes" })
			c4.advance(1000)
			assert.is_nil(c4.persist.syncbox_rows)
			-- Rows kept for another box id are not shown for this one.
			local persist = { syncbox_rows = { box_id = OTHER_ID, rows = { Sync = "Game, intense", Inputs = "1 Other" } } }
			for k, v in pairs(PAIRED) do persist[k] = v end
			local env2 = load_box({ persist = persist, silent = true })
			assert.equal("", env2.Properties["Sync"])
			assert.equal("", env2.Properties["Inputs"])
			assert.equal(F.BOX_ID, env2.Properties["Box ID"])
		end)

		it("shows the stored outage at once while the box is still away after a restart", function()
			local persist = { syncbox_offline_since = NOON - 10 * 60000 }
			for k, v in pairs(PAIRED) do persist[k] = v end
			local env, c4 = load_box({ persist = persist, silent = true })
			assert.truthy(env.Properties["Online"]:match("^Offline since %d+:%d%d$"), "at once")
			c4.advance(60000)
			assert.truthy(env.Properties["Online"]:match("^Offline since %d+:%d%d$"), env.Properties["Online"])
			assert.truthy(env.Properties["Status"]:match("^Offline since "), env.Properties["Status"])
			assert.equal(NOON - 10 * 60000, c4.persist.syncbox_offline_since)
		end)
	end)

	describe("a box that forgot the registration (EC B5)", function()
		it("says so after re-checking the identity, keeps the token, and asks again after 5 minutes", function()
			local env, c4, box = paired()
			box.registrations[F.REGISTRATION_ID] = nil
			c4.advance(5000)
			assert.truthy(env.Properties["Status"]:match("^The sync box refuses this pairing since %d+:%d%d: hold its button "
				.. "for 3 seconds, then run Pair Sync Box$"), env.Properties["Status"])
			assert.equal("Hue Sync Box (8K) " .. SHORT .. " at " .. F.ADDRESS .. " refuses this pairing (HTTP 401): hold "
				.. "its button for 3 seconds, then run Pair Sync Box", fake.last_action(env))
			assert.equal(F.TOKEN, c4.persist.syncbox_token)
			local reads = #box:requests_of("GET", "")
			c4.advance(60000)
			assert.equal(reads, #box:requests_of("GET", ""), "polling stopped")
			box.registrations[F.REGISTRATION_ID] = { token = F.TOKEN }
			c4.advance(5 * 60000)
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
		end)
	end)

	describe("the box's rows", function()
		it("refuses a standalone HSB3 in Status (O2)", function()
			local env = paired(F.state.HSB3_standalone)
			assert.equal("Not supported: this box runs without a Hue Bridge (standalone mode)", env.Properties["Status"])
			assert.equal("Hue Play HDMI Sync Box 4K (HSB3)", env.Properties["Model"])
			assert.equal("1 Game Console (on)", env.Properties["Inputs"])
		end)

		for name, wiring in pairs({
			HSB2 = "In line (sources \226\134\146 box \226\134\146 TV or receiver)",
			HSB2_behind_receiver = "Behind a receiver (ARC bypass on)",
			HSB2_second_output = "From a receiver's second output (solo mode)",
		}) do
			it("shows the wiring of " .. name .. " (O17, design 5.8)", function()
				local env = paired(F.state[name])
				assert.equal(wiring, env.Properties["Wiring"])
			end)
		end

		it("follows a change the box made by itself at the next read (EC B23)", function()
			local env, c4, box = paired()
			box.state.execution.mode = "passthrough"
			box.state.execution.syncActive = false
			c4.advance(5000)
			assert.equal("Off (passthrough)", env.Properties["Status"])
		end)
	end)

	describe("the proxies (S3 §5; #483 D-7)", function()
		it("logs every proxy command with every parameter, and takes a UI Button press as its command", function()
			local env, c4, box = paired(nil, { bind = true, debug = true })
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1001", OUTPUT = "2000", AUDIO = "False", VIDEO = "True",
				PREV_DEV_LIST = "1201,1301" })
			local line = logged("proxy 5001 SET_INPUT at ")
			assert.truthy(line)
			assert.truthy(line:find("AUDIO=False INPUT=1001 OUTPUT=2000 PREV_DEV_LIST=1201,1301 VIDEO=True", 1, true), line)
			assert.truthy(line:match(" at %d+ ms: "), line)
			c4.advance(20000)
			assert.equal(100, ex(box).brightness)
			env.ReceivedFromProxy(5003, "SELECT", { ["Device ID"] = "7", Menu = "watch" })
			c4.advance(3000)
			assert.truthy(logged("proxy 5003 SELECT at "))
			assert.equal(110, ex(box).brightness, "Sync Brighter: +10 points")
			assert.equal("Brightness 110 %", fake.last_action(env))
		end)

		it("takes each command only on its own binding, and notes the rest without a word", function()
			local env, c4, box = paired(nil, { debug = true })
			local before = #box:requests_of("PUT")
			env.Properties["Last Action"] = ""
			env.ReceivedFromProxy(5001, "SELECT", {})
			env.ReceivedFromProxy(5002, "SET_INPUT", { INPUT = "1001", OUTPUT = "2000", VIDEO = "True" })
			env.ReceivedFromProxy(5001, "GET_AUDIO_INPUTS", {})
			env.ReceivedFromProxy(5001, "BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
			env.ReceivedFromProxy(5001, "SET_ROOM_BINDING_NAME", { OUTPUT = "2000", PartnerDevice = "7" })
			env.ReceivedFromProxy(5001, "CONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			env.ReceivedFromProxy(5001, "PULSE_VOL_UP", {})
			env.ReceivedFromProxy(5001, "DO_PUSH", {})
			c4.advance(10000)
			assert.equal("", fake.last_action(env))
			assert.same({}, to_av(c4))
			assert.equal(before, #box:requests_of("PUT"), "nothing written to the box")
			assert.truthy(logged("proxy 5002 SET_INPUT at "), "logged before it is dropped")
		end)
	end)

	-- Stage 3 (#557, docs/hdmi-sync-stage3-design.md, "S3"; contracts C4;
	-- design 5.2, 5.3, 5.8): Director's commands through syncbox/av.lua and
	-- syncbox/queue.lua to the Lua fake box, confirmed by its reads.
	describe("routing in line (S3 §1, §3; C4)", function()
		local VIDEO_2 = { INPUT = "1001", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" }
		local AUDIO_2 = { INPUT = "3001", OUTPUT = "4000", AUDIO = "True", VIDEO = "False" }

		it("routes a source in line: wakes, switches and syncs, then confirms INPUT_OUTPUT_CHANGED after the read",
			function()
			local env, c4, box = asleep()
			-- The PlayStation is on (#602: a source with no signal is a sync with
			-- no picture, which the seat module cures; its own specs below).
			box:event("signal", { input = 2, status = "linked" })
			local before = #puts(box)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			assert.same({}, notifies(c4, "INPUT_OUTPUT_CHANGED"), "nothing before a read shows it")
			c4.advance(200)
			local sent = puts(box)
			assert.equal(before + 1, #sent, "ON and SET_INPUT in one PUT")
			local body = sent[#sent].json
			assert.is_true(body.hdmiActive)
			assert.equal("input2", body.hdmiSource)
			assert.equal("game", body.mode, "HDMI 2 is a PlayStation: Automatic is Game")
			assert.is_true(body.syncActive)
			assert.same({}, notifies(c4, "INPUT_OUTPUT_CHANGED"), "the PUT's answer is no confirmation")
			c4.advance(1500)
			assert.same({ { INPUT = 1001, OUTPUT = 2000, AUDIO = "False", VIDEO = "True" } },
				notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.equal(1, #notifies(c4, "ON"))
			assert.same({ "input2", "game", true, true },
				{ ex(box).hdmiSource, ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			-- #603 (levels 3.2, 3.3): the start carries no level; the session's levels
			-- follow in a PUT of their own at the read that shows the start landed.
			assert.is_nil(body.brightness)
			assert.is_nil(body.intensity)
			assert.is_nil(body.video)
			c4.advance(3000)
			assert.same({ FULL_BODY }, levels_puts(box))
			assert.equal("Game, intense, brightness 200 % on Living Room TV", env.Properties["Status"])
			assert.equal(FULL_SAID, fake.last_action(env))
			c4.advance(30000)
			assert.equal(before + 2, #puts(box), "nothing more once confirmed")
		end)

		-- Probes P1 to P4 (docs/syncbox-control4-research.md §6) have not run:
		-- the orders and shapes Director may use, each ending the same way.
		local ORDERS = {
			{ "ON, then SET_INPUT video and SET_INPUT audio", { { "ON", {} }, { "SET_INPUT", VIDEO_2 },
				{ "SET_INPUT", AUDIO_2 } }, { 1001, 3001 } },
			{ "SET_INPUT before ON", { { "SET_INPUT", VIDEO_2 }, { "ON", {} } }, { 1001 } },
			{ "SET_INPUT audio before video", { { "SET_INPUT", AUDIO_2 }, { "SET_INPUT", VIDEO_2 }, { "ON", {} } },
				{ 3001, 1001 } },
			{ "one SET_INPUT with AUDIO and VIDEO, no ON", { { "SET_INPUT", { INPUT = "1001", OUTPUT = "2000",
				AUDIO = "True", VIDEO = "True" } } }, { 1001 } },
			{ "SET_INPUT without AUDIO and VIDEO (the input's range says video)", { { "ON", {} },
				{ "SET_INPUT", { INPUT = "1001", OUTPUT = "2000" } } }, { 1001 } },
			{ "the same SET_INPUT twice", { { "ON", {} }, { "SET_INPUT", VIDEO_2 }, { "SET_INPUT", VIDEO_2 } },
				{ 1001, 1001 } },
			{ "SET_OUTPUT_INPUT from programming", { { "SET_OUTPUT_INPUT", { INPUT = "1001", OUTPUT = "2000" } } },
				{ 1001 } },
			{ "ON, a read, then SET_INPUT", { { "ON", {} }, 1500, { "SET_INPUT", VIDEO_2 } }, { 1001 } },
			{ "SET_INPUT video, a read, then SET_INPUT audio", { { "SET_INPUT", VIDEO_2 }, 1500,
				{ "SET_INPUT", AUDIO_2 } }, { 1001, 3001 } },
		}
		for _, case in ipairs(ORDERS) do
			it("ends on HDMI 2 in game sync for " .. case[1], function()
				local env, c4, box = asleep()
				for _, step in ipairs(case[2]) do
					if type(step) == "number" then
						c4.advance(step)
					else
						env.ReceivedFromProxy(5001, step[1], step[2])
					end
				end
				c4.advance(3000)
				assert.same({ "input2", "game", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
				local inputs = {}
				for _, p in ipairs(notifies(c4, "INPUT_OUTPUT_CHANGED")) do inputs[#inputs + 1] = p.INPUT end
				table.sort(inputs)
				local want = { unpack(case[3]) }
				table.sort(want)
				assert.same(want, inputs, "each SET_INPUT confirmed once")
				-- Nothing went wrong: the session's levels said once (#603).
				assert.equal(FULL_SAID, fake.last_action(env))
				assert.equal(1, #levels_puts(box))
				c4.advance(30000)
				assert.equal(FULL_SAID, fake.last_action(env))
				assert.equal(1, #levels_puts(box), "once per session")
			end)
		end

		it("takes the latest of two SET_INPUTs sent together, and confirms only that one", function()
			local env, c4, box = asleep()
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "input1", "video", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.same({ { INPUT = 1000, OUTPUT = 2000, AUDIO = "False", VIDEO = "True" } },
				notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.equal(FULL_SAID, fake.last_action(env), "a write a later one replaced says nothing")
		end)

		it("syncs in each input's own mode, and only switches an input set to Do not sync", function()
			local env, c4, box = asleep()
			set_property(env, "HDMI 2 Sync Mode", "Video")
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(3000)
			assert.same({ "input2", "video", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			-- An audio-only route (a Listen source) on a generic input: Music.
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3002", OUTPUT = "4000", AUDIO = "True", VIDEO = "False" })
			c4.advance(3000)
			assert.same({ "input3", "music", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			-- Do not sync: the input, and the sync of the input before stops.
			set_property(env, "HDMI 1 Sync Mode", "Do not sync")
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "input1", "passthrough", false }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.equal(3, #notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.equal(FULL_SAID, fake.last_action(env))
			assert.equal(1, #levels_puts(box), "a source or mode change writes no level (#603 3.5)")
		end)

		it("refuses an input the box lacks, sending nothing (HSB3)", function()
			local env, c4, box = asleep(F.state.HSB3)
			local before = #puts(box)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(5000)
			assert.equal("Not switched: this box has 1 HDMI input", fake.last_action(env))
			assert.equal(before, #puts(box))
			assert.same({}, notifies(c4, "INPUT_OUTPUT_CHANGED"))
		end)

		it("tries an input the box did not take 4 times 2 s apart, then says it was not switched", function()
			local env, c4, box = asleep()
			box:fault("drop", { method = "PUT", path = "/execution" })
			-- The route's tries (#602: keep-awake's own wakes, alone, come after
			-- them; their specs are below).
			local function tries()
				local n = 0
				for _, r in ipairs(puts(box)) do
					if type(r.json) == "table" and r.json.hdmiSource == "input2" then n = n + 1 end
				end
				return n
			end
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(200)
			assert.equal(1, tries())
			c4.advance(2000)
			assert.equal(2, tries(), "the second try 2 s after the first")
			c4.advance(30000)
			assert.equal(4, tries(), "4 tries in all")
			assert.truthy(logged("Not switched: the box did not change input"))
			assert.same({}, notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.same({}, notifies(c4, "ON"))
			assert.equal("powersave", ex(box).mode, "the box as it was")
		end)

		it("confirms an input that landed at the second try", function()
			local env, c4, box = asleep()
			box:fault("drop", { method = "PUT", path = "/execution", count = 1 })
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(8000)
			assert.same({ { INPUT = 1001, OUTPUT = 2000, AUDIO = "False", VIDEO = "True" } },
				notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.same({ "input2", "game", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.is_nil(logged("Not switched"))
		end)

		it("answers a route to a box that does not answer as undelivered, and never confirms it", function()
			local env, c4, box = asleep()
			box:silence(true)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(120000)
			assert.truthy(logged("Not switched: "), "said in Last Action")
			assert.same({}, notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.same({}, notifies(c4, "ON"))
			-- The box back: nothing replayed by itself (EC I15: not the old
			-- sequence); #602 (design 4.7): a box asleep at the contact is woken,
			-- alone, after two reads 10 s apart.
			local before = #puts(box)
			box:silence(false)
			c4.advance(60000)
			local sent = puts(box)
			assert.equal(before + 1, #sent)
			assert.same({ hdmiActive = true }, sent[#sent].json)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
		end)

		it("switches the input but does not sync while another app streams (code 16, busy)", function()
			local env, c4, box = asleep()
			box:event("bridge", { state = "busy" })
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(8000)
			assert.same({ "input2", false, true }, { ex(box).hdmiSource, ex(box).syncActive, ex(box).hdmiActive })
			assert.same({ { INPUT = 1001, OUTPUT = 2000, AUDIO = "False", VIDEO = "True" } },
				notifies(c4, "INPUT_OUTPUT_CHANGED"), "the picture switched")
			assert.truthy(logged("Not syncing: another app streams to the Hue Bridge's entertainment area"))
			local refused = 0
			for _, r in ipairs(puts(box)) do
				if r.status ~= 200 then refused = refused + 1 end
			end
			assert.equal(1, refused, "a code 16 is not retried")
		end)

		it("stops syncing and leaves the box awake at Room Off, in either order of OFF and DISCONNECT_OUTPUT "
			.. "(#602 design 3.1)", function()
			local env, c4, box = asleep()
			box:event("signal", { input = 2, status = "linked" })
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(3000)
			-- P4: DISCONNECT_OUTPUT and OFF, in either order, are Room Off.
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True", AUDIO = "False" })
			env.ReceivedFromProxy(5001, "OFF", {})
			assert.same({}, notifies(c4, "OFF"), "OFF only once done")
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			assert.equal(1, #notifies(c4, "OFF"))
			assert.equal("Off (passthrough)", env.Properties["Status"])
			for _, r in ipairs(puts(box)) do
				assert.is_not.equal("powersave", r.json.mode, "no PUT asks for power save")
				assert.is_not.equal(false, r.json.hdmiActive)
			end
			-- OFF before DISCONNECT_OUTPUT.
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			env.ReceivedFromProxy(5001, "ON", {})
			c4.advance(3000)
			assert.equal("game", ex(box).mode)
			env.ReceivedFromProxy(5001, "OFF", {})
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000" })
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			assert.equal(2, #notifies(c4, "OFF"))
			-- #603: the second session found the box full and sent nothing (3.3).
			assert.equal(FULL_SAID, fake.last_action(env))
			assert.equal(1, #levels_puts(box))
		end)

		it("stops syncing and keeps the picture when the source leaves the box", function()
			local env, c4, box = asleep()
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(3000)
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			assert.same({}, notifies(c4, "OFF"), "the room stays on")
			-- #602 (design 3.2): no property puts it in power save any more.
			set_property(env, "When The Source Leaves The Box", "Power save")
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(3000)
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			-- A new route within the wait cancels the leave.
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(3000)
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "input1", "video", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
		end)

		it("never confirms a change the box made by itself (C4)", function()
			local env, c4, box = asleep(nil, { switching = true })
			box:event("cec_active_source", { input = "input2" })
			c4.advance(12000)
			assert.equal("input2", ex(box).hdmiSource)
			assert.same({}, c4.calls_to("SendToProxy"))
			-- #602 (design 4.9): the driver then turns the box's own switching off.
			assert.truthy(fake.last_action(env):find("^Turned off Living Room Sync Box's own automations"),
				fake.last_action(env))
		end)

		it("starts again after a restart in the middle of a route: nothing replayed, the next route works", function()
			local env, c4, box = asleep()
			box:fault("drop", { method = "PUT", path = "/execution" })
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(200)
			local tried = #puts(box)
			reload(env)
			box:fault()
			c4.advance(30000)
			-- #602 (design 4.7): only keep-awake's wake, alone, after two reads.
			local sent = puts(box)
			assert.equal(tried + 1, #sent, "the old route is not sent again by itself (EC C14)")
			assert.same({ hdmiActive = true }, sent[#sent].json)
			assert.same({}, notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.equal("passthrough", ex(box).mode)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(3000)
			assert.same({ "input2", "game", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.equal(1, #notifies(c4, "INPUT_OUTPUT_CHANGED"))
		end)
	end)

	-- The followed room and its sources (S3 §2, §4; W §1.2, §5, §7.2): the
	-- default room 7 "Living Room" of the fake project, its variables set
	-- with fake.room_variable as Director would change them.
	local ROOM = 7
	local function watch(id)
		fake.room_variable(ROOM, 1002, id)
		fake.room_variable(ROOM, 1000, id)
	end
	local function listen(id)
		fake.room_variable(ROOM, 1001, id)
		fake.room_variable(ROOM, 1000, id)
	end
	local function room_off()
		fake.room_variable(ROOM, 1000, 0)
	end

	-- Three sources; the ids a room selects are their proxies' (4002, 4012,
	-- 4022). The PS5's driver file names a console (#536: Game, guessed).
	local function add_sources()
		return {
			apple = fake.add_device(4001, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "dvd" }),
			ps5 = fake.add_device(4011, { name = "PS5", driver = "playstation_5_ip.c4z", proxy = "dvd" }),
			radio = fake.add_device(4021, { name = "Radio", driver = "internet_radio.c4z", proxy = "tuner" }),
		}
	end

	-- The receiver's output bound to the box's HDMI 1 (video 1000; the box's
	-- avswitch proxy is 3001), the sources to the receiver's inputs: the
	-- bindings syncbox/sources.lua walks upstream (W §3.2, §4.1 choice B).
	local BOX_PROXY = 3001
	local function connect_receiver(c4, src)
		local receiver = fake.add_device(4101, { name = "AV Receiver", driver = "receiver_ip.c4z", proxy = "receiver" })
		c4:Bind(receiver, 2000, BOX_PROXY, 1000, "HDMI")
		c4:Bind(src.apple, 2000, receiver, 1000, "HDMI")
		c4:Bind(src.ps5, 2000, receiver, 1001, "HDMI")
		c4:Bind(src.radio, 2000, receiver, 1002, "HDMI")
		return receiver
	end

	local MANAGED = { "HDMI 1 Sync Mode", "HDMI 2 Sync Mode", "HDMI 3 Sync Mode", "HDMI 4 Sync Mode", "Follow Room",
		"Source Sync Modes" }

	-- The managed rows as Composer shows them: name → true shown, false hidden.
	local function shown(c4)
		local out = {}
		for _, name in ipairs(MANAGED) do out[name] = c4.property_attribs[name] == 0 end
		return out
	end

	local IN_LINE = { ["HDMI 1 Sync Mode"] = true, ["HDMI 2 Sync Mode"] = true, ["HDMI 3 Sync Mode"] = true,
		["HDMI 4 Sync Mode"] = true, ["Follow Room"] = false, ["Source Sync Modes"] = false }
	local ROOM_DRIVEN = { ["HDMI 1 Sync Mode"] = false, ["HDMI 2 Sync Mode"] = false, ["HDMI 3 Sync Mode"] = false,
		["HDMI 4 Sync Mode"] = false, ["Follow Room"] = true, ["Source Sync Modes"] = true }

	describe("the settings rows per wiring (S3 §5; W §7.2)", function()
		it("shows only the settings of the box's wiring and switches them when the wiring changes", function()
			local env, c4, box = paired()
			c4.advance(2000)
			assert.same(IN_LINE, shown(c4))
			assert.is_nil(c4.property_attribs["When Sync Ends By Itself"], "never hidden")
			assert.is_nil(logged("wiring changed"), "the first read is no change")
			-- The Hue Sync app turns ARC bypass on: behind a receiver.
			box.state.behavior.arcBypassMode = 1
			c4.advance(5000)
			assert.same(ROOM_DRIVEN, shown(c4))
			assert.equal("The box's wiring changed to Behind a receiver (ARC bypass on): Control4 routes through the box "
				.. "and the followed room's source sets the sync mode", fake.last_action(env))
			assert.equal("behind_receiver", c4.persist.syncbox_wiring)
			-- Solo mode on: a receiver's second output, the same rows. The room
			-- followed is off (nothing selected), so Room Off applies once (W22):
			-- since #602 (design 3.1) it stops syncing and the box stays awake.
			box.state.behavior.soloMode = 1
			c4.advance(5000)
			assert.same(ROOM_DRIVEN, shown(c4))
			assert.truthy(logged("The box's wiring changed to From a receiver's second output (solo mode): the followed "
				.. "room's power and source drive the box"))
			assert.equal("The box is now on a receiver's second output; Living Room off: sync stopped",
				fake.last_action(env))
			assert.same({ "passthrough", false }, { box.state.execution.mode, box.state.execution.syncActive })
			-- Back in line (the next read within 30 s); Composer hears it again
			-- 400 ms and 1.5 s later.
			box.state.behavior.soloMode, box.state.behavior.arcBypassMode = 0, 0
			c4.calls = {}
			c4.advance(31000)
			assert.same(IN_LINE, shown(c4))
			local hides = 0
			for _, call in ipairs(c4.calls_to("SetPropertyAttribs")) do
				if call[1] == "Follow Room" and call[2] == 1 then hides = hides + 1 end
			end
			assert.truthy(hides >= 3, "at once, then 400 ms and 1.5 s later: " .. hides)
		end)

		it("shows HDMI 1 Sync Mode alone on an HSB3", function()
			local _, c4 = paired(F.state.HSB3)
			c4.advance(2000)
			assert.same({ ["HDMI 1 Sync Mode"] = true, ["HDMI 2 Sync Mode"] = false, ["HDMI 3 Sync Mode"] = false,
				["HDMI 4 Sync Mode"] = false, ["Follow Room"] = false, ["Source Sync Modes"] = false }, shown(c4))
		end)

		it("shows the last wiring's rows at a restart, before the box answers", function()
			local _, c4 = paired(F.state.HSB2_second_output)
			c4.advance(2000)
			local kept = {}
			for k, v in pairs(c4.persist) do kept[k] = v end
			local env2, c4b = load_box({ persist = kept, silent = true })
			assert.same(ROOM_DRIVEN, shown(c4b))
			assert.equal("From a receiver's second output (solo mode)", env2.Properties["Wiring"], "the persisted row")
		end)
	end)

	describe("Follow Room (S3 §2; W §5, §7.2)", function()
		it("lists this device's room first and follows it by default (#536), and keeps a pick as a room id",
			function()
			local env, c4 = paired(F.state.HSB2_second_output)
			c4.advance(2000)
			assert.equal("This device's room (Living Room),None (the box decides),Living Room",
				c4.property_lists["Follow Room"])
			assert.equal("This device's room (Living Room)", env.Properties["Follow Room"])
			assert.is_true(c4.listens(ROOM, 1000), "the device's room is followed")
			assert.truthy(env.Properties["Status"]:find("; follows Living Room", 1, true), env.Properties["Status"])
			-- A new room appears in the list at the next read.
			fake.add_room(8, "Kitchen")
			c4.advance(5000)
			assert.equal("This device's room (Living Room),None (the box decides),Kitchen,Living Room",
				c4.property_lists["Follow Room"])
			set_property(env, "Follow Room", "Kitchen")
			assert.same({ mode = "room", id = 8, name = "Kitchen" }, c4.persist.syncbox_follow_room)
			assert.is_true(c4.listens(8, 1000))
			assert.is_false(c4.listens(ROOM, 1000))
			assert.equal("Follows Kitchen (chosen; this device is in Living Room)", fake.last_action(env))
			c4.advance(2000)
			assert.truthy(env.Properties["Status"]:find("; follows Kitchen", 1, true), env.Properties["Status"])
			-- None: no room, the box on its own (W2).
			set_property(env, "Follow Room", "None (the box decides)")
			assert.is_false(c4.listens(8, 1000))
			assert.truthy(env.Properties["Status"]:find("; follows no room: the box runs on its own settings", 1, true),
				env.Properties["Status"])
		end)

		it("follows no room in line, and keeps the pick for later", function()
			local env, c4 = paired()
			c4.advance(2000)
			assert.is_false(c4.listens(ROOM, 1000))
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			set_property(env, "Follow Room", "None (the box decides)")
			assert.equal("Follow Room: None (the box decides) (used behind a receiver and on a receiver's second output)",
				fake.last_action(env))
			assert.equal("none", c4.persist.syncbox_follow_room.mode)
		end)

		it("a followed room renamed in Composer: Status and Last Action take the new name at once (W3, probe P12)",
			function()
				local env, c4 = paired(F.state.HSB2_second_output)
				fake.add_room(8, "Kitchen")
				c4.advance(5000)
				set_property(env, "Follow Room", "Kitchen")
				c4.advance(2000)
				fake.project.rooms[8].name = "Kitchen 2"
				env.OnSystemEvent('<c4soap name="OnItemNameChanged"><param name="iditem" type="ulong">8</param>'
					.. '<param name="name" type="string">Kitchen 2</param></c4soap>')
				c4.advance(1000)
				assert.equal("Follows Kitchen 2: the room Kitchen was renamed in Composer", fake.last_action(env))
				assert.truthy(env.Properties["Status"]:find("Kitchen 2", 1, true), env.Properties["Status"])
				assert.is_nil(env.Properties["Status"]:find("Kitchen%f[^%w ]"), env.Properties["Status"])
				assert.is_true(c4.listens(8, 1000), "still the same room")
			end)

		it("says a deleted followed room and follows no other room by itself (W4)", function()
			local env, c4 = paired(F.state.HSB2_second_output)
			fake.add_room(8, "Kitchen")
			c4.advance(5000)
			set_property(env, "Follow Room", "Kitchen")
			c4.advance(2000)
			fake.delete_room(8)
			c4.advance(5000)
			assert.equal("Follows a deleted room (Kitchen, room 8): pick another in Follow Room", fake.last_action(env))
			assert.truthy(env.Properties["Status"]:find("; follows a deleted room (Kitchen, room 8)", 1, true),
				env.Properties["Status"])
			assert.is_false(c4.listens(8, 1000))
			assert.is_false(c4.listens(ROOM, 1000), "never the device's room instead")
			assert.equal("Kitchen (deleted room 8)", env.Properties["Follow Room"])
		end)

		it("says a room whose variables do not answer, in Status (W16)", function()
			local env, c4 = paired(F.state.HSB2_second_output)
			fake.add_room(8, "Kitchen")
			fake.room_variables(8)[1000] = nil
			c4.advance(5000)
			set_property(env, "Follow Room", "Kitchen")
			c4.advance(2000)
			assert.truthy(env.Properties["Status"]:find("; cannot follow Kitchen: its variables do not answer", 1, true),
				env.Properties["Status"])
		end)
	end)

	describe("offers and the project's changes (W16, W20, W21; never applied by themselves)", function()
		it("registers OnPIP and follows a room again on it when its variables did not answer (W16)", function()
			local registered = {}
			local s = F.copy(F.state.HSB2_second_output)
			local env, c4 = paired(s, { before_late = function(e, c)
				e.C4SystemEvents = { OnPIP = 6, OnItemNameChanged = 13 }
				c.RegisterSystemEvent = function(_, id, device) registered[#registered + 1] = { id, device } end
			end })
			assert.same({ { 6, 0 }, { 13, 0 } }, registered, "OnPIP and (stage 4) OnItemNameChanged, for every device")
			fake.add_room(8, "Kitchen")
			fake.room_variables(8)[1000] = nil
			c4.advance(5000)
			set_property(env, "Follow Room", "Kitchen")
			c4.advance(2000)
			assert.truthy(env.Properties["Status"]:find("; cannot follow Kitchen", 1, true), env.Properties["Status"])
			fake.room_variables(8)[1000] = { name = "CURRENT_SELECTED_DEVICE", value = "0" }
			env.OnSystemEvent("<OnPIP/>")
			c4.advance(2000)
			assert.is_true(c4.listens(8, 1000))
			assert.truthy(env.Properties["Status"]:find("; follows Kitchen", 1, true), env.Properties["Status"])
		end)

		it("offers the room whose picture runs through the box behind a receiver, once, without following it (W20)",
			function()
			local env, c4 = asleep(F.state.HSB2_behind_receiver)
			local src = add_sources()
			fake.add_room(9, "Theater")
			fake.room_variable(9, 1008, "<id>" .. src.ps5 .. "</id><id>" .. BOX_PROXY .. "</id><id>4901</id>")
			c4.advance(2000)
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.truthy(logged("Theater's picture runs through this box (Follow Room)"))
			assert.is_false(c4.listens(9, 1000), "offered, not followed")
			assert.is_true(c4.listens(ROOM, 1000))
			local said = 0
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			for _, line in ipairs(lines) do
				if line:find("Theater's picture runs through this box", 1, true) then said = said + 1 end
			end
			assert.equal(1, said, "said once")
		end)

		it("offers a replaced source's mode to the device that replaced it, and moves it on a click (W21)", function()
			local env, c4 = asleep(F.state.HSB2_behind_receiver)
			local src = add_sources()
			local receiver = connect_receiver(c4, src)
			env.ReceivedFromProxy(5001, "BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
			action(env, "Set Source Sync Mode", { Source = "source:" .. src.apple, Mode = "Music" })
			-- The Apple TV replaced in Composer by a new device of the same name.
			fake.delete_device(4001)
			local new = fake.add_device(4301, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "dvd" })
			c4:Bind(new, 2000, receiver, 1000, "HDMI")
			env.OnSystemEvent("<OnPIP/>")
			assert.equal("Apple TV (device " .. new .. ") replaces a source set to Music: give it Music with Set Source "
				.. "Sync Mode", fake.last_action(env))
			-- #609 (SC10): the gone entry and its namesake are told apart.
			assert.truthy(env.Properties["Source Sync Modes"]:find("Apple TV (device " .. src.apple
				.. ", Living Room): Music (device gone)", 1, true), env.Properties["Source Sync Modes"])
			assert.truthy(env.Properties["Source Sync Modes"]:find("Apple TV (device " .. new .. ", Living Room): Video", 1,
				true), "not applied by itself")
			c4.advance(1500)
			assert.truthy(env.Properties["Status"]:find("sources: 1 offer waits", 1, true), env.Properties["Status"])
			local list = fake.custom_select(env, "SourceList")
			assert.equal(string.format("offer:%d:%d", src.apple, new), list[1].value)
			action(env, "Set Source Sync Mode", { Source = list[1].value, Mode = "Automatic" })
			assert.equal("Source Sync Mode of Apple TV: Music (from device " .. src.apple .. ", which it replaces)",
				fake.last_action(env))
			assert.is_nil(env.Properties["Status"]:find("offer waits", 1, true),
				"an accepted offer leaves the Status tail at once: " .. env.Properties["Status"])
			assert.equal("Apple TV: Music; PS5: Game (guessed from its driver); Radio: Music",
				env.Properties["Source Sync Modes"])
		end)
	end)

	-- #609 and #613 (docs/syncbox-restore-design.md 5.9, 6.2 "Coordinator"): the
	-- driver's wiring of the stored modes' lifecycle (the reconcile at start
	-- before the row and on the project's events, the Status tail's short forms,
	-- the Source list's keep, decline and forget items), of the room session's
	-- four events (HUE_SYNCBOX_ROOM from Director's commands, the Navigator's
	-- press and programming) and of the wall device's ambient sensor (the
	-- connection's OnBindingChanged, AMBIENT_LIGHT_LEVEL).
	describe("the sources' lifecycle and the room session (#609, #613)", function()
		-- The ROOM messages to the bridge, in order: { event, via, ambient }.
		local function rooms(c4)
			local out = {}
			for _, m in ipairs(to_bridge(c4)) do
				if m[1] == "HUE_SYNCBOX_ROOM" then out[#out + 1] = { m[2].event, m[2].via, m[2].ambient } end
			end
			return out
		end

		it("registers OnItemAdded and OnItemRemoved too, and reconciles the stored modes a second after each event",
			function()
			local registered = {}
			local env, c4 = asleep(F.state.HSB2_behind_receiver, { debug = true, before_late = function(e, c)
				e.C4SystemEvents = { OnPIP = 6, OnItemNameChanged = 13, OnItemAdded = 14, OnItemRemoved = 15 }
				c.RegisterSystemEvent = function(_, id, device) registered[#registered + 1] = { id, device } end
			end })
			assert.same({ { 6, 0 }, { 13, 0 }, { 14, 0 }, { 15, 0 } }, registered)
			c4.advance(5000)  -- the start's own second run (late init plus 5 s)
			local from = #lines
			env.OnSystemEvent("<OnItemAdded/>")
			env.OnSystemEvent("<OnItemRemoved/>")
			c4.advance(1500)
			local n = 0
			for i = from + 1, #lines do
				if lines[i]:find("source modes: ", 1, true) then n = n + 1 end
			end
			assert.equal(1, n, "one reconcile for the burst, its one log line (3.5)")
		end)

		-- PAIRED with the stored modes `modes`.
		local function paired_with(modes)
			local persist = { syncbox_source_modes = modes }
			for k, v in pairs(PAIRED) do persist[k] = v end
			return persist
		end

		it("holds a stored mode whose id names another device at start, says so in Status, and keeps it on a click",
			function()
			local env, c4 = asleep(F.state.HSB2_behind_receiver, { before_late = function()
				add_sources()
			end, persist = paired_with({ ["4001"] = { mode = "game", name = "Game Console",
				file = "game_console_ip.c4z", kind = "dvd", at = 1 } }) })
			connect_receiver(c4, { apple = 4001, ps5 = 4011, radio = 4021 })
			env.OnSystemEvent("<OnPIP/>")
			c4.advance(1500)
			assert.truthy(env.Properties["Source Sync Modes"]:find("the Game stored for Game Console is held", 1, true),
				env.Properties["Source Sync Modes"])
			assert.truthy(env.Properties["Status"]:find("sources: 1 mode held", 1, true), env.Properties["Status"])
			local list = fake.custom_select(env, "SourceList")
			local keep
			for _, item in ipairs(list) do
				if item.value == "keep:4001" then keep = item end
			end
			assert.truthy(keep, "the held entry's keep item")
			assert.equal("Held: Apple TV has Game stored for Game Console: keep it", keep.text)
			action(env, "Set Source Sync Mode", { Source = "keep:4001", Mode = "Automatic" })
			assert.equal("Source Sync Mode of Apple TV: Game (kept for this device)", fake.last_action(env))
			assert.is_nil(env.Properties["Status"]:find("mode held", 1, true), env.Properties["Status"])
		end)

		it("declines an offer until the next start, and forgets the gone sources on a click", function()
			local env, c4 = asleep(F.state.HSB2_behind_receiver, { persist = paired_with({
				["4999"] = { mode = "music", name = "Old Player", file = "old_player.c4z", kind = "dvd", at = 1 } }) })
			local src = add_sources()
			local receiver = connect_receiver(c4, src)
			env.ReceivedFromProxy(5001, "BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
			action(env, "Set Source Sync Mode", { Source = "source:" .. src.apple, Mode = "Music" })
			fake.delete_device(4001)
			local new = fake.add_device(4301, { name = "Apple TV", driver = "apple_tv_ip.c4z", proxy = "dvd" })
			c4:Bind(new, 2000, receiver, 1000, "HDMI")
			env.OnSystemEvent("<OnPIP/>")
			c4.advance(1500)
			assert.truthy(env.Properties["Status"]:find("sources: 1 offer waits", 1, true), env.Properties["Status"])
			local values = {}
			for _, item in ipairs(fake.custom_select(env, "SourceList")) do values[item.value] = item.text end
			assert.truthy(values["decline:" .. src.apple], "the offer's decline item")
			assert.truthy(values["forget:gone"], "Forget gone sources")
			action(env, "Set Source Sync Mode", { Source = "decline:" .. src.apple, Mode = "Automatic" })
			assert.equal("Source Sync Modes: offer for Apple TV declined until the next start", fake.last_action(env))
			assert.is_nil(env.Properties["Status"]:find("offer waits", 1, true), env.Properties["Status"])
			action(env, "Set Source Sync Mode", { Source = "forget:gone", Mode = "Automatic" })
			assert.truthy(fake.last_action(env):find("^Source Sync Modes: forgot %d source"), fake.last_action(env))
			assert.is_nil(c4.persist.syncbox_source_modes["4999"], "the gone entry forgotten")
		end)

		it("tells the bridge room_off and room_on from Director's OFF and ON in line, once each, with the STATE", function()
			local env, c4 = asleep(nil, { bind = true })
			c4.sent = {}
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(3000)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "4000", VIDEO = "True" })
			c4.advance(3000)
			local said = rooms(c4)
			assert.same({ "room_off", "director" }, { said[1][1], said[1][2] })
			assert.same({ "room_on", "director" }, { said[2][1], said[2][2] })
			assert.equal(2, #said, "the SET_INPUT of the same power-on is not a second room_on")
			local states = {}
			for _, m in ipairs(to_bridge(c4)) do
				if m[1] == "HUE_SYNCBOX_STATE" or m[1] == "HUE_SYNCBOX_HELLO" then states[#states + 1] = m[2].room end
			end
			assert.truthy(#states > 0, "the room's view went out after the signals")
			assert.equal("on", states[#states])
		end)

		it("tells the bridge user_enable and user_disable from the Navigator's press and from programming", function()
			local env, c4 = paired(nil, { bind = true })
			c4.advance(2000)
			c4.sent = {}
			env.ReceivedFromProxy(5002, "SELECT", { ["Device ID"] = "7", Menu = "watch" })
			c4.advance(3000)
			env.ExecuteCommand("Start Sync", {})
			c4.advance(3000)
			local said = rooms(c4)
			assert.same({ { "user_disable", "navigator" }, { "user_enable", "programming" } },
				{ { said[1][1], said[1][2] }, { said[2][1], said[2][2] } })
		end)

		it("routes AMBIENT_LIGHT_LEVEL to the ambient module once the connection is bound, and sends its verdict",
			function()
			local env, c4 = asleep(nil, { bind = true })
			local wall = fake.add_device(5101, { name = "Wall Dimmer", driver = "keypad_dimmer.c4z", proxy = false })
			env.ExecuteCommand("AMBIENT_LIGHT_LEVEL", { GROUP = tostring(wall), LEVEL = "200", TARGET = "1" })
			assert.is_nil(env.Properties["Status"]:find("ambient sensor", 1, true), "unbound: says nothing")
			-- Composer's Connections: Director binds and calls OnBindingChanged
			-- (the fake delivers it only between two loaded drivers).
			c4:Bind(wall, 400, BOX_DEVICE, 6000, "AMBIENT_LEVEL")
			env.OnBindingChanged(6000, "AMBIENT_LEVEL", true, wall, 400)
			assert.same({ device = wall, binding = 400 }, c4.persist.syncbox_ambient_source,
				"the source's output, for the re-bind")
			assert.truthy(env.Properties["Status"]:find("ambient sensor: no recent reading", 1, true),
				env.Properties["Status"])
			c4.advance(6000)
			env.ExecuteCommand("AMBIENT_LIGHT_LEVEL", { GROUP = tostring(wall), LEVEL = "200", TARGET = "1" })
			c4.advance(1000)
			assert.is_nil(env.Properties["Status"]:find("ambient sensor", 1, true), env.Properties["Status"])
			c4.sent = {}
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(1000)
			local said = rooms(c4)
			assert.same({ "room_off", "director", "bright" }, said[1])
		end)
	end)

	describe("on a receiver's second output (S3 §1; W §4.2)", function()
		it("follows the room on a receiver's second output: wakes and syncs on a source, stops syncing at Room Off",
			function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			c4.advance(2000)
			assert.equal(0, #puts(box), "the room's first state is a baseline")
			watch(src.ps5)
			c4.advance(3000)
			assert.same({ "game", true, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			assert.equal("Living Room on PS5: syncing game", fake.last_action(env))
			assert.truthy(env.Properties["Status"]:find("; follows Living Room (watching PS5)", 1, true),
				env.Properties["Status"])
			watch(src.apple)
			c4.advance(3000)
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			listen(src.radio)
			c4.advance(3000)
			assert.same({ "music", true }, { ex(box).mode, ex(box).syncActive })
			room_off()
			c4.advance(3000)
			-- #602 (design 3.1): Room Off stops syncing; the box stays awake.
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			-- Director routes nothing through the box here; a command is only logged.
			local before = #puts(box)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(5000)
			assert.equal(before, #puts(box))
			assert.same({}, to_av(c4), "nothing to the proxy in this wiring")
		end)

		it("keeps the picture at Room Off whatever an old At Room Off row held (#602 design 3.2)", function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			set_property(env, "At Room Off", "Power save")
			c4.advance(2000)
			watch(src.apple)
			c4.advance(3000)
			room_off()
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
		end)

		it("stops syncing when the room's source does not pass the receiver (W17)", function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			local receiver = connect_receiver(c4, src)
			-- Composer's connections bring OnPIP: what is upstream is read again.
			env.OnSystemEvent("<OnPIP/>")
			c4.advance(2000)
			fake.room_variable(ROOM, 1008, "<id>" .. src.ps5 .. "</id><id>" .. receiver .. "</id>")
			watch(src.ps5)
			c4.advance(3000)
			assert.same({ "game", true }, { ex(box).mode, ex(box).syncActive })
			-- The TV's own app: its path does not run through the receiver.
			local app = fake.add_device(4201, { name = "TV App", driver = "tv_app.c4z", proxy = "dvd" })
			fake.room_variable(ROOM, 1008, "<id>" .. app .. "</id>")
			watch(app)
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			assert.truthy(fake.last_action(env):find("which does not pass the box", 1, true), fake.last_action(env))
		end)

		it("applies the room's state once when the box answers again after an outage, not the missed ones (W23)",
			function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			c4.advance(2000)
			box:silence(true)
			c4.advance(6 * 60000)
			assert.truthy(env.Properties["Online"]:match("^Offline since "), env.Properties["Online"])
			local before = #puts(box)
			watch(src.ps5)
			c4.advance(3000)
			watch(src.apple)
			c4.advance(3000)
			assert.equal("Living Room on Apple TV: syncing video, once the box answers again", fake.last_action(env))
			box:silence(false)
			c4.advance(2 * 60000)
			assert.equal("Online", env.Properties["Online"])
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.equal(before + 1, #route_puts(box), "one write: the room's state now, not the sequence")
			assert.truthy(logged("When the box answered again: Living Room on Apple TV: syncing video"))
			-- #603 (LC24): the start that landed writes the session's levels.
			assert.same({ FULL_BODY }, levels_puts(box))
		end)

		it("takes the last of quick source changes, and a write it replaced is no failure (W19)", function()
			local _, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			c4.advance(2000)
			box:fault("latency", { ms = 3000, method = "PUT", path = "/execution" })
			listen(src.radio)
			c4.advance(1500)
			watch(src.apple)
			box:fault()
			c4.advance(8000)
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.is_nil(logged("No sound"), "the music write was replaced, not refused")
			assert.truthy(logged("Living Room on Apple TV: syncing video"))
			assert.equal(1, #levels_puts(box), "the session's levels once (#603)")
		end)

		it("changes nothing on the box at a restart: the room's first state is a baseline (W15)", function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			c4.advance(2000)
			watch(src.ps5)
			c4.advance(3000)
			assert.equal("game", ex(box).mode)
			local before = #puts(box)
			reload(env)
			c4.advance(30000)
			assert.equal(before, #puts(box), "nothing sent at start (EC C14)")
			assert.is_true(c4.listens(ROOM, 1000))
			watch(src.apple)
			c4.advance(3000)
			assert.equal("video", ex(box).mode, "later changes act")
		end)
	end)

	describe("behind a receiver (S3 §1; design 5.8)", function()
		it("takes the sync mode from the followed room's source behind a receiver", function()
			local env, c4, box = asleep(F.state.HSB2_behind_receiver)
			local src = add_sources()
			c4.advance(2000)
			watch(src.ps5)
			c4.advance(3000)
			assert.equal(0, #puts(box), "the room alone does not route the box here")
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "input1", "game", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.same({ { INPUT = 1000, OUTPUT = 2000, AUDIO = "False", VIDEO = "True" } },
				notifies(c4, "INPUT_OUTPUT_CHANGED"))
			-- Another source through the receiver: Director may send the box
			-- nothing (W §3.1, P10); the room says it.
			watch(src.apple)
			c4.advance(3000)
			assert.same({ "input1", "video", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.equal(1, #notifies(c4, "INPUT_OUTPUT_CHANGED"))
		end)

		it("starts music sync for a Listen selection behind a receiver (#536)", function()
			local env, c4, box = asleep(F.state.HSB2_behind_receiver)
			local src = add_sources()
			c4.advance(2000)
			watch(src.ps5)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.equal("game", ex(box).mode)
			-- Listen: Director takes the box off the picture's path.
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			listen(src.radio)
			c4.advance(4000)
			assert.same({ "music", true }, { ex(box).mode, ex(box).syncActive })
			-- A video source picked under Listen is a Music selection too (W §2.2).
			listen(src.apple)
			c4.advance(4000)
			assert.same({ "music", true }, { ex(box).mode, ex(box).syncActive })
		end)
	end)

	describe("Set Source Sync Mode (S3 §5; W §7.2)", function()
		it("keeps a source's sync mode from Set Source Sync Mode and shows it in Source Sync Modes", function()
			local env, c4, box = asleep(F.state.HSB2_behind_receiver)
			local src = add_sources()
			connect_receiver(c4, src)
			env.ReceivedFromProxy(5001, "BINDING_CHANGE_ACTION", { BINDING_ID = "1000", IS_BOUND = "True" })
			assert.equal("Apple TV: Video; PS5: Game (guessed from its driver); Radio: Music",
				env.Properties["Source Sync Modes"])
			local list = fake.custom_select(env, "SourceList")
			assert.same({ text = "Apple TV: Video", value = "source:" .. src.apple }, list[1])
			assert.same({ text = "PS5: Game (guessed from its driver)", value = "source:" .. src.ps5 }, list[2])
			action(env, "Set Source Sync Mode", { Source = "source:" .. src.apple, Mode = "Music" })
			assert.equal("Source Sync Mode of Apple TV: Music", fake.last_action(env))
			assert.equal("Apple TV: Music; PS5: Game (guessed from its driver); Radio: Music",
				env.Properties["Source Sync Modes"])
			-- It decides the mode behind the receiver.
			c4.advance(2000)
			watch(src.apple)
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "music", true }, { ex(box).mode, ex(box).syncActive })
			-- Kept across a restart; Automatic removes it.
			reload(env)
			assert.equal("Apple TV: Music; PS5: Game (guessed from its driver); Radio: Music",
				env.Properties["Source Sync Modes"])
			action(env, "Set Source Sync Mode", { Source = "source:" .. src.apple, Mode = "Automatic" })
			assert.equal("Source Sync Mode of Apple TV: Automatic", fake.last_action(env))
			assert.equal("Apple TV: Video; PS5: Game (guessed from its driver); Radio: Music",
				env.Properties["Source Sync Modes"])
		end)

		it("asks for a source, and says where a mode applies in line", function()
			local env, c4 = paired()
			action(env, "Set Source Sync Mode", { Mode = "Game" })
			assert.truthy(fake.last_action(env):find("^Set Source Sync Mode: pick a source under Source"))
			local list = fake.custom_select(env, "SourceList")
			assert.equal("", list[1].value, "nothing to pick yet")
			local src = add_sources()
			c4.advance(1000)
			action(env, "Set Source Sync Mode", { Source = "source:" .. src.ps5, Mode = "Video" })
			assert.equal("Source Sync Mode of PS5: Video (used behind a receiver and on a second output; in line the "
				.. "HDMI n Sync Mode rows decide)", fake.last_action(env))
		end)
	end)

	describe("a wiring change while routed (W22)", function()
		it("hands the box from Director to the followed room when solo mode comes on, applying the room once",
			function()
			local env, c4, box = asleep()
			box:event("signal", { input = 2, status = "linked" })
			local src = add_sources()
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1001", OUTPUT = "2000", VIDEO = "True" })
			watch(src.apple)
			c4.advance(3000)
			assert.same({ "input2", "game", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.is_false(c4.listens(ROOM, 1000), "in line no room is followed")
			box.state.behavior.soloMode = 1
			c4.advance(5000)
			assert.same(ROOM_DRIVEN, shown(c4))
			assert.truthy(logged("The box's wiring changed to From a receiver's second output (solo mode)"))
			assert.is_true(c4.listens(ROOM, 1000))
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive }, "the room's Apple TV, once")
			assert.truthy(logged("Living Room on Apple TV: syncing video"))
			local before = #puts(box)
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1001", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(30000)
			assert.equal(before, #puts(box), "Director's commands only logged now")
			-- And back in line: the room is let go; Director routes again.
			box.state.behavior.soloMode = 0
			c4.advance(5000)
			assert.same(IN_LINE, shown(c4))
			assert.is_false(c4.listens(ROOM, 1000))
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1001", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "input2", "game" }, { ex(box).hdmiSource, ex(box).mode })
		end)
	end)

	describe("Diagnostics", function()
		it("checks the box now", function()
			local env, c4 = paired()
			action(env, "Diagnostics", { What = "Check the box now" })
			c4.advance(1000)
			assert.equal("Check the box now: Hue Sync Box (8K) " .. SHORT .. " answers at " .. F.ADDRESS
				.. " and passed the identity and TLS checks", fake.last_action(env))
		end)

		it("reads everything from the box now", function()
			local env, c4 = paired()
			action(env, "Diagnostics", { What = "Read everything from the box now" })
			c4.advance(1000)
			assert.equal("Read everything from the box now: Video, high, brightness 100 % on Living Room TV",
				fake.last_action(env))
		end)

		it("prints the raw state with every secret field redacted (R1 §2.9)", function()
			local state = F.copy(F.state.HSB2)
			state.hue.bleSecretKey = "SECRET-VALUE-ONE"
			state.hue.clientKey = "SECRET-VALUE-TWO"
			state.device.wifi.psk = "SECRET-VALUE-THREE"
			state.hue.lights = { { name = "Lamp", key = "SECRET-VALUE-FOUR", password = "SECRET-VALUE-FIVE" } }
			local env, c4 = paired(state)
			action(env, "Diagnostics", { What = "Show the box's raw state in the Lua output" })
			c4.advance(1000)
			assert.truthy(fake.last_action(env):match("^Show the box's raw state: %d+ bytes in the Lua output, secret "
				.. "fields redacted$"), fake.last_action(env))
			local dump = table.concat(lines, "\n")
			assert.truthy(dump:find("Living Room Sync Box", 1, true), "the state is printed")
			assert.truthy(dump:find("<redacted>", 1, true))
			assert.is_nil(dump:find("SECRET-VALUE", 1, true))
			assert.is_nil(dump:find(F.TOKEN, 1, true))
		end)

		it("says what to pick, and what is missing when nothing is paired", function()
			local env = load_box()
			action(env, "Diagnostics", {})
			assert.truthy(fake.last_action(env):find("^Diagnostics: pick one under What"))
			action(env, "Diagnostics", { What = "Read everything from the box now" })
			assert.equal("Read everything from the box now: not paired; run Pair Sync Box first", fake.last_action(env))
		end)
	end)

	describe("the bridge's hints (C5, #483)", function()
		it("reads the box at once on an AREA and marks a CONFIGURE that names another bridge", function()
			local env, c4, box = paired(nil, { bind = true })
			c4.advance(2500)
			local reads = #box:requests_of("GET", "")
			env.ExecuteCommand("HUE_SYNCBOX_AREA", { id = F.AREA.tv, status = "active", streamer = "this_box" })
			assert.equal(reads + 1, #box:requests_of("GET", ""))
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", { bridge_id = "001788fffe999999", match = "false", areas = "[]" })
			assert.equal("Hue Bridge 001788fffe123abc, streaming (not the Hue Bridge bound in Control4)",
				env.Properties["Bridge Link"])
			env.ExecuteCommand("HUE_SYNCBOX_AREA", { id = "not an id", status = "active", streamer = "this_box" })
			assert.equal(reads + 1, #box:requests_of("GET", ""), "a malformed hint is dropped")
		end)

		it("takes no verdict from the answer to a hello that named no bridge, before the first read (#597)", function()
			-- A box that answers only after the start, as on the controller.
			local env, c4, box = paired(nil, { bind = true, debug = true, silent = true })
			local first = to_bridge(c4)[1]
			assert.equal("HUE_SYNCBOX_HELLO", first[1])
			assert.is_nil(first[2].bridge_id, "the first hello goes out before the first read")
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", { bridge_id = "001788fffe123abc", match = "false", areas = "[]" })
			assert.is_nil(logged("not linked to it"))
			box:silence(false)
			c4.advance(60000)
			local sent = to_bridge(c4)
			assert.equal("001788fffe123abc", sent[#sent][2].bridge_id)
			assert.equal("Hue Bridge 001788fffe123abc, streaming", env.Properties["Bridge Link"], "no flash either")
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", { bridge_id = "001788fffe123abc", match = "true", areas = "[]" })
			assert.truthy(logged("the Hue Bridge says this box is linked to it"))
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", { bridge_id = "001788fffe999999", match = "false", areas = "[]" })
			assert.truthy(logged("the Hue Bridge says this box is not linked to it"), "a real mismatch is said")
		end)

		it("takes no verdict from the bridge the box names answering an older hello late (#597)", function()
			-- The bridge kept both hellos until its own late init, after the box's first read.
			local env, c4 = paired(nil, { bind = true, debug = true })
			c4.advance(2500)
			local own = { bridge_id = "001788fffe123abc", match = "false", areas = "[]" }
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", own)
			assert.equal("Hue Bridge 001788fffe123abc, streaming", env.Properties["Bridge Link"])
			own.match = "true"
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", own)
			assert.equal("Hue Bridge 001788fffe123abc, streaming", env.Properties["Bridge Link"])
			assert.is_nil(logged("not linked to it"))
			assert.truthy(logged("the Hue Bridge says this box is linked to it"))
		end)

		it("says a real mismatch once, with the row's suffix, from another bridge or an unpaired one (#597)", function()
			for _, id in ipairs({ "001788fffe999999", "" }) do
				local env, c4 = paired(nil, { bind = true, debug = true })
				c4.advance(2500)
				lines = {}
				for _ = 1, 2 do
					env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", { bridge_id = id, match = "false", areas = "[]" })
				end
				local said = 0
				for _, line in ipairs(lines) do
					if line:find("this box is not linked to it", 1, true) then said = said + 1 end
				end
				assert.equal(1, said, id)
				assert.equal("Hue Bridge 001788fffe123abc, streaming (not the Hue Bridge bound in Control4)",
					env.Properties["Bridge Link"])
			end
		end)

		it("says not linked when the box loses its Hue Bridge while running (#597)", function()
			local env, c4, box = paired(nil, { bind = true, debug = true })
			c4.advance(2500)
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", { bridge_id = "001788fffe123abc", match = "true", areas = "[]" })
			c4.sent = {}
			box.state.hue.bridgeUniqueId = nil
			c4.advance(60000)
			local sent = to_bridge(c4)
			assert.equal("HUE_SYNCBOX_HELLO", sent[1][1])
			assert.is_nil(sent[1][2].bridge_id, "the read names no bridge")
			env.ExecuteCommand("HUE_SYNCBOX_CONFIGURE", { bridge_id = "001788fffe123abc", match = "false", areas = "[]" })
			assert.truthy(logged("the Hue Bridge says this box is not linked to it"))
		end)

		it("says its sync state after an AREA, and hello again when the bridge asks for it (stage 4 §6)", function()
			local env, c4 = paired(nil, { bind = true })
			c4.advance(2500)
			c4.sent = {}
			env.ExecuteCommand("HUE_SYNCBOX_AREA", { id = F.AREA.tv, status = "active", streamer = "other" })
			c4.advance(2000)
			local sent = to_bridge(c4)
			assert.equal("HUE_SYNCBOX_STATE", sent[1] and sent[1][1])
			assert.equal("true", sent[1][2].syncing)
			c4.sent = {}
			env.ExecuteCommand("HUE_SYNCBOX_ASK_HELLO", {})
			sent = to_bridge(c4)
			assert.equal(1, #sent)
			assert.same({ "HUE_SYNCBOX_HELLO", { device_id = tostring(BOX_DEVICE), box_id = F.BOX_ID,
				bridge_id = F.BRIDGE_ID, area_id = F.AREA.tv, syncing = "true", keeping = "false", room = "unknown",
				sessions = "true" } }, sent[1])
		end)

		it("keeps working when unbound from the bridge (EC C20)", function()
			local env, c4 = paired(nil, { bind = true })
			c4:Unbind(BOX_DEVICE, 1)
			env.OnBindingChanged(1, "HUE_SYNCBOX", false, BRIDGE)
			c4.advance(5000)
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			assert.equal("Online", env.Properties["Online"])
		end)

		it("says goodbye when Composer deletes the device", function()
			local env, c4 = paired(nil, { bind = true })
			env.OnDriverRemovedFromProject()
			local sent = to_bridge(c4)
			assert.equal("HUE_SYNCBOX_GOODBYE", sent[#sent][1])
		end)
	end)

	it("turns Debug Mode Off after 8 hours, in Last Action (#493)", function()
		local env, c4 = load_box({ box = false, debug = true })
		c4.advance(8 * HOUR + 1000)
		assert.equal("Off", env.Properties["Debug Mode"])
		assert.equal("Debug Mode turned itself Off after 8 hours", fake.last_action(env))
	end)

	it("keeps Debug Mode's end through a restart and says at the start until when (#597)", function()
		local env, c4 = load_box({ box = false, debug = true })
		assert.truthy(logged("Debug Mode is On until 20:00, then turns itself Off"))
		c4.advance(3 * HOUR)
		local until_ms = c4.persist.debug_mode_until
		lines = {}
		reload(env)
		assert.equal(until_ms, c4.persist.debug_mode_until, "not started again")
		local at = logged("Debug Mode is On until 20:00, then turns itself Off")
		assert.truthy(at)
		assert.is_nil(at:find("[INFO]", 1, true), "whatever the level")
		c4.advance(5 * HOUR - 1000)
		assert.equal("On", env.Properties["Debug Mode"])
		c4.advance(2000)
		assert.equal("Off", env.Properties["Debug Mode"])
	end)

	it("turns Debug Mode Off at a start that finds its end passed, and says no other (#597)", function()
		local env, c4 = load_box({ box = false, debug = true, persist = { debug_mode_until = NOON - 1 } })
		assert.equal("Off", env.Properties["Debug Mode"])
		assert.equal("Debug Mode turned itself Off after 8 hours", fake.last_action(env))
		assert.is_nil(c4.persist.debug_mode_until)
		assert.is_nil(logged("Debug Mode is On until"))
	end)

	it("says nothing of Debug Mode at a start with it Off (#597)", function()
		load_box({ box = false })
		assert.is_nil(logged("Debug Mode is On"))
	end)

	-- #547, docs/fakebox-design.md §7: a dev build pairs with the VM's fake box,
	-- which serves HTTPS on 8443 and announces that port by mDNS.
	-- Stage 4 (#568, docs/hdmi-sync-stage4-design.md, "S4"; contracts C1.4 to
	-- C1.9; design 5.3 to 5.6, 7.3, 8): programming, the UI Buttons, the
	-- offers, the area, the name and the take-over (the periods went in
	-- #603; the session's levels follow), through the driver against the Lua
	-- fake box. The modules each have their own spec.

	-- A driver variable's value now (C1.9).
	local function var(c4, name)
		return c4.variables[name] and c4.variables[name].value
	end

	-- The icons each button was sent, in order (ICON_CHANGED's icon).
	local function icons(c4, binding)
		local out = {}
		for _, call in ipairs(c4.calls_to("SendToProxy")) do
			if call[1] == binding and call[2] == "ICON_CHANGED" then out[#out + 1] = call[3].icon end
		end
		return out
	end

	-- The index of the first call named `name` whose first argument is `arg`.
	local function call_at(c4, name, arg)
		for i, call in ipairs(c4.calls) do
			if call.name == name and call.args[1] == arg then return i end
		end
		return nil
	end

	local VIDEO_2 = { INPUT = "1001", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" }
	local VIDEO_1 = { INPUT = "1000", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" }

	describe("programming (S4 §1.1, §3; C1.6 to C1.9)", function()
		it("adds the eleven variables in C1.9's order in OnDriverInit, and takes the first read as a baseline",
			function()
			local added
			local env, c4 = paired(nil, { before_late = function(_, c) added = { unpack(c.variable_names) } end })
			-- The tenth, SYNC_INTERRUPTED, is the Resume Guard's (#586), the
			-- eleventh, SYNC_READY, #602's (design 5.4); neither is persisted.
			assert.same({ "SYNC_ACTIVE", "SYNC_MODE", "INTENSITY", "BRIGHTNESS", "HDMI_INPUT", "HDMI_INPUT_NAME",
				"ENTERTAINMENT_AREA", "POWER", "ONLINE", "SYNC_INTERRUPTED", "SYNC_READY" }, added)
			c4.advance(2000)
			assert.same({ "1", "video", "high", "100", "1", "Apple TV", "Living Room TV", "on", "1", "0", "1" }, {
				var(c4, "SYNC_ACTIVE"), var(c4, "SYNC_MODE"), var(c4, "INTENSITY"), var(c4, "BRIGHTNESS"),
				var(c4, "HDMI_INPUT"), var(c4, "HDMI_INPUT_NAME"), var(c4, "ENTERTAINMENT_AREA"), var(c4, "POWER"),
				var(c4, "ONLINE"), var(c4, "SYNC_INTERRUPTED"), var(c4, "SYNC_READY") })
			assert.same({}, c4.events_fired, "no event for a value never known before (design 5.5)")
			assert.is_nil(env.Properties["Last Action"]:find("Sync", 1, true))
		end)

		it("sets each variable before the event that reports its change, and fires none again at a restart",
			function()
			local env, c4, box = paired()
			c4.advance(2000)
			c4.calls = {}
			env.ExecuteCommand("Stop Sync", {})
			c4.advance(3000)
			assert.is_false(ex(box).syncActive)
			assert.equal("passthrough", ex(box).mode, "the picture kept")
			assert.same({ 2, 3 }, c4.events_fired, "Sync Stopped, Sync Mode Changed")
			assert.truthy(call_at(c4, "SetVariable", "SYNC_ACTIVE") < call_at(c4, "FireEventByID", 2))
			assert.truthy(call_at(c4, "SetVariable", "SYNC_MODE") < call_at(c4, "FireEventByID", 3))
			assert.equal("Sync stopped", fake.last_action(env))
			-- A Director restart (the dev loop's reload): the variables come from
			-- PersistData and nothing unchanged fires (C1.9).
			c4.events_fired = {}
			reload(env)
			c4.advance(10000)
			assert.same({}, c4.events_fired)
			assert.equal("0", var(c4, "SYNC_ACTIVE"))
			env.ExecuteCommand("Start Sync", {})
			c4.advance(3000)
			assert.is_true(ex(box).syncActive)
			assert.same({ 1, 3 }, c4.events_fired, "Sync Started, Sync Mode Changed")
		end)

		it("runs the commands through the box's one queue: Apply Sync Settings as one PUT, the area by name",
			function()
			local env, c4, box = paired()
			c4.advance(2000)
			assert.same({ "Leave", "Living Room TV", "Office" }, env.GetCommandParamList("Apply Sync Settings", "Area"))
			assert.same({ "Living Room TV", "Office" }, env.GetCommandParamList("Set Entertainment Area", "Area"))
			assert.same({}, env.GetCommandParamList("Set Sync Mode", "Mode"))
			local before = #puts(box)
			c4.events_fired = {}
			env.ExecuteCommand("Apply Sync Settings", { Mode = "Game", Intensity = "Subtle", Brightness = "150 %",
				Area = "Office", Start = "Leave" })
			c4.advance(3000)
			assert.equal(before + 1, #puts(box), "one PUT (C1.6)")
			local body = puts(box)[before + 1].json
			assert.same({ "game", "subtle", 150, F.AREA.office },
				{ body.mode, body.game and body.game.intensity, body.brightness, body.hueTarget })
			assert.same({ "game", "subtle", 150, F.AREA.office },
				{ ex(box).mode, ex(box).game.intensity, ex(box).brightness, ex(box).hueTarget })
			assert.equal("Office", var(c4, "ENTERTAINMENT_AREA"))
			assert.same({ 3, 4, 5, 7 }, c4.events_fired)
			-- Set Entertainment Area by the name GetCommandParamList listed.
			env.ExecuteCommand("Set Entertainment Area", { Area = "Living Room TV" })
			c4.advance(3000)
			assert.equal(F.AREA.tv, ex(box).hueTarget)
			assert.equal("Entertainment area Living Room TV", fake.last_action(env))
			env.ExecuteCommand("Set Entertainment Area", { Area = "Den" })
			assert.truthy(fake.last_action(env):find("not done", 1, true), fake.last_action(env))
			-- Select HDMI Input warns that the room does not follow it, and tells the
			-- proxy nothing (C1.6, C4).
			env.ExecuteCommand("Select HDMI Input", { Input = "HDMI 2" })
			c4.advance(3000)
			assert.equal("input2", ex(box).hdmiSource)
			assert.truthy(fake.last_action(env):find("the Control4 room does not follow it", 1, true))
			assert.same({}, notifies(c4, "INPUT_OUTPUT_CHANGED"))
			assert.equal("2", var(c4, "HDMI_INPUT"))
			assert.equal("PlayStation", var(c4, "HDMI_INPUT_NAME"))
			-- #602 (design 3.4): Power Save is refused, sends nothing and says so;
			-- Wake wakes an awake box to no change.
			c4.events_fired = {}
			local sent = #puts(box)
			env.ExecuteCommand("Power Save", {})
			c4.advance(3000)
			assert.equal(sent, #puts(box), "nothing sent")
			assert.equal("game", ex(box).mode)
			assert.equal("on", var(c4, "POWER"))
			assert.equal("Not done: Living Room Sync Box stays awake; the driver no longer lets it rest in power save "
				.. "(#602)", fake.last_action(env))
			assert.truthy(logged("Power Save refused"), "logged at warning level for the dealer")
			env.ExecuteCommand("Wake", {})
			c4.advance(3000)
			assert.is_true(ex(box).hdmiActive)
			assert.equal("on", var(c4, "POWER"))
			assert.is_nil(table.concat(c4.events_fired, ","):find("10", 1, true), "no Power Save event")
		end)

		it("answers the conditionals of C1.8 from the variables", function()
			local env, c4 = paired()
			c4.advance(2000)
			assert.is_true(env.TestCondition("BOOL_SYNC_ACTIVE", { VALUE = "True" }))
			assert.is_false(env.TestCondition("BOOL_SYNC_ACTIVE", { VALUE = "False" }))
			assert.is_true(env.TestCondition("LIST_SYNC_MODE", { LOGIC = "EQUAL", VALUE = "Video" }))
			assert.is_false(env.TestCondition("LIST_SYNC_MODE", { LOGIC = "EQUAL", VALUE = "Game" }))
			assert.is_true(env.TestCondition("LIST_INTENSITY", { LOGIC = "EQUAL", VALUE = "High" }))
			assert.is_true(env.TestCondition("LIST_HDMI_INPUT", { LOGIC = "EQUAL", VALUE = "HDMI 1" }))
			assert.is_true(env.TestCondition("NUMBER_BRIGHTNESS", { LOGIC = "GREATER_THAN_OR_EQUAL", VALUE = "100" }))
			assert.is_false(env.TestCondition("NUMBER_BRIGHTNESS", { LOGIC = "LESS_THAN", VALUE = "100" }))
			assert.is_true(env.TestCondition("BOOL_POWERED_ON", { VALUE = "True" }))
			assert.is_true(env.TestCondition("BOOL_ONLINE", { VALUE = "True" }))
			assert.is_false(env.TestCondition("NOT_ONE_OF_OURS", {}))
		end)

		it("fires Offline after 5 minutes without an answer and Online when the box answers again", function()
			local _, c4, box = paired()
			c4.advance(2000)
			c4.events_fired = {}
			box:silence(true)
			c4.advance(6 * 60000)
			assert.equal("0", var(c4, "ONLINE"))
			assert.same({ 12 }, c4.events_fired)
			box:silence(false)
			c4.advance(120000)
			assert.equal("1", var(c4, "ONLINE"))
			assert.same({ 12, 11 }, c4.events_fired)
		end)
	end)

	describe("the UI Buttons (S4 §1.2; design 5.6; O7, O16)", function()
		it("toggles sync, steps the brightness by 10 and the intensity by one, and shows the state in the icons",
			function()
			local env, c4, box = paired()
			c4.advance(2000)
			assert.equal("sync_on", icons(c4, 5002)[#icons(c4, 5002)])
			assert.equal("intensity_high", icons(c4, 5005)[#icons(c4, 5005)])
			c4.calls = {}
			env.ReceivedFromProxy(5002, "SELECT", { ["Device ID"] = "7", Menu = "watch" })
			c4.advance(3000)
			assert.is_false(ex(box).syncActive)
			assert.same({ "sync_off" }, icons(c4, 5002))
			local params = c4.calls_to("SendToProxy")[1][3]
			assert.same({ icon = "sync_off", icon_description = "Hue Sync is off" }, params)
			env.ReceivedFromProxy(5002, "SELECT", {})
			c4.advance(3000)
			assert.is_true(ex(box).syncActive)
			assert.same({ "sync_off", "sync_on" }, icons(c4, 5002))
			-- #603 (LD5): Sync Intensity steps down. The box synced at the first read
			-- with no room followed, so no session's levels came (3.7).
			env.ReceivedFromProxy(5005, "SELECT", {})
			c4.advance(3000)
			assert.equal("moderate", ex(box).video.intensity, "High to Moderate")
			env.ReceivedFromProxy(5005, "SELECT", {})
			c4.advance(3000)
			assert.equal("subtle", ex(box).video.intensity, "Moderate to Subtle")
			assert.same({ "intensity_moderate", "intensity_subtle" }, icons(c4, 5005))
			assert.same({}, levels_puts(box))
			env.ReceivedFromProxy(5004, "SELECT", {})
			env.ReceivedFromProxy(5004, "SELECT", {})
			c4.advance(3000)
			assert.equal(80, ex(box).brightness, "two Sync Dimmer presses: -20")
			env.ReceivedFromProxy(5003, "SELECT", {})
			c4.advance(3000)
			assert.equal(90, ex(box).brightness)
			assert.same({}, to_av(c4), "nothing to the AV switch")
			-- A restart shows the last state at once, before the box answers.
			c4.calls = {}
			box:silence(true)
			reload(env)
			assert.same({ "sync_on" }, icons(c4, 5002))
			assert.same({ "intensity_subtle" }, icons(c4, 5005))
		end)
	end)

	-- #603 (docs/syncbox-levels-design.md, "L"): stage 4's periods are gone;
	-- once per room session, when Control4's sync start lands, the box gets
	-- brightness 200 and Intense in video, game and music (syncbox/levels.lua,
	-- its own spec has the module). The driver's half: the read, the landings,
	-- the off edges per wiring, the baselines, the resets, the gates (9.3, 9.4).
	describe("#603: full levels once per room session (L)", function()
		local function fired(c4, id)
			local n = 0
			for _, e in ipairs(c4.events_fired) do
				if e == id then n = n + 1 end
			end
			return n
		end

		-- The box awake in passthrough, not syncing, its first reads done (the
		-- record armed: no record, and no sync at the first read, 3.7).
		local function at_rest(state, extra)
			local s = quiet(state or F.state.HSB2)
			s.execution.mode, s.execution.syncActive = "passthrough", false
			local env, c4, box = paired(s, extra)
			c4.advance(2000)
			c4.calls, c4.events_fired = {}, {}
			return env, c4, box
		end

		it("sets full brightness and intensity once per room session: after the start lands, never at a source, "
			.. "a mode or Hue Sync off and on, again after Room Off (3.2 to 3.5, LC1, LC5, LC6, LC8, LC17)", function()
			local env, c4, box = asleep()
			box:event("signal", { input = 2, status = "linked" })
			c4.advance(15000)
			c4.events_fired, c4.calls = {}, {}
			local before = #puts(box)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(4000)
			local sent = puts(box)
			assert.equal(before + 2, #sent, "the start, then the levels")
			local start = sent[before + 1].json
			assert.same({ "game", true }, { start.mode, start.syncActive })
			assert.is_nil(start.brightness or start.intensity or start.video or start.game or start.music,
				"no level rides the start (3.2)")
			assert.same(FULL_BODY, sent[before + 2].json, "game is Intense already: left out (3.3)")
			assert.same({ "game", "intense", "intense", "intense", 200 }, { ex(box).mode, ex(box).video.intensity,
				ex(box).game.intensity, ex(box).music.intensity, ex(box).brightness })
			assert.equal(FULL_SAID, fake.last_action(env))
			assert.equal("200", var(c4, "BRIGHTNESS"))
			assert.equal(1, fired(c4, 5), "Brightness Changed once, at the read that shows it (4.3)")
			assert.truthy(call_at(c4, "SetVariable", "BRIGHTNESS") < call_at(c4, "FireEventByID", 5))
			assert.equal("Game, intense, brightness 200 % on Living Room TV", env.Properties["Sync"])
			-- The Hue app changes the session's levels: they stay (LC10).
			box.state.execution.brightness, box.state.execution.game.intensity = 150, "high"
			c4.advance(6000)
			-- Another source and another mode (LC5, LC6), Hue Sync off and on (LC8).
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(4000)
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			env.ExecuteCommand("Set Sync Mode", { Mode = "Game" })
			c4.advance(4000)
			env.ReceivedFromProxy(5002, "SELECT", {})
			c4.advance(4000)
			env.ReceivedFromProxy(5002, "SELECT", {})
			c4.advance(4000)
			assert.is_true(ex(box).syncActive)
			assert.same({ 150, "high" }, { ex(box).brightness, ex(box).game.intensity }, "kept for the session")
			assert.equal(1, #levels_puts(box), "nothing written again in the session")
			-- Room Off (LC17), then Room On: full again, only what is not full.
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(4000)
			assert.is_false(ex(box).syncActive)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(4000)
			local all = levels_puts(box)
			assert.equal(2, #all)
			assert.same({ game = { intensity = "intense" }, brightness = 200 }, all[2])
			assert.equal("Sync set to full for this session: brightness 200 %, intensity Intense (game)",
				fake.last_action(env))
			assert.same({ "video", 200, "intense" }, { ex(box).mode, ex(box).brightness, ex(box).game.intensity })
		end)

		it("leaves out a level Control4 set since the room went off, and says it kept it (4.2, LC12)", function()
			local env, c4, box = at_rest()
			env.ExecuteCommand("Set Brightness", { Brightness = "120" })
			env.ExecuteCommand("Set Intensity", { Intensity = "Moderate" })
			c4.advance(4000)
			assert.same({ 120, "moderate" }, { ex(box).brightness, ex(box).video.intensity },
				"a bare intensity outside sync sets lastSyncMode's, video (LF3)")
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(4000)
			assert.same({ { music = { intensity = "intense" } } }, levels_puts(box))
			assert.same({ 120, "moderate", "intense", "intense" }, { ex(box).brightness, ex(box).video.intensity,
				ex(box).game.intensity, ex(box).music.intensity })
			assert.equal("Sync set to full for this session: intensity Intense (music); kept Control4's brightness and "
				.. "its video intensity", fake.last_action(env))
			-- The claims end at the next off edge (3.4).
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(4000)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(4000)
			local all = levels_puts(box)
			assert.same({ video = { intensity = "intense" }, brightness = 200 }, all[#all])
		end)

		it("steps the buttons from the session's levels: Sync Intensity gives High, Sync Brighter stays at 200 "
			.. "(4.2, LC14)", function()
			local env, c4, box = asleep()
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(4000)
			assert.same({ "video", "intense", 200 }, { ex(box).mode, ex(box).video.intensity, ex(box).brightness })
			env.ReceivedFromProxy(5005, "SELECT", {})
			c4.advance(3000)
			assert.equal("high", ex(box).video.intensity, "one behind the session's Intense")
			env.ReceivedFromProxy(5003, "SELECT", {})
			c4.advance(3000)
			assert.equal(200, ex(box).brightness, "Sync Brighter at 200 changes nothing")
			for _, r in ipairs(puts(box)) do
				assert.is_true(r.json.brightness == nil or r.json.brightness == 200, "no other brightness asked")
			end
			env.ReceivedFromProxy(5004, "SELECT", {})
			c4.advance(3000)
			assert.equal(190, ex(box).brightness)
		end)

		it("behind a receiver ends the session at the followed room's off, not at OFF while the room listens "
			.. "(3.4, LC19)", function()
			local env, c4, box = asleep(F.state.HSB2_behind_receiver)
			local src = add_sources()
			c4.advance(2000)
			watch(src.ps5)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(4000)
			assert.same({ "game", true, 200 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			assert.equal(1, #levels_puts(box))
			-- Listen: music sync goes on; Director's OFF while the room listens is not Room Off.
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			listen(src.radio)
			c4.advance(4000)
			assert.same({ "music", true }, { ex(box).mode, ex(box).syncActive })
			box.state.execution.brightness = 150
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(4000)
			watch(src.apple)
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(4000)
			assert.same({ "video", true, 150 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			assert.equal(1, #levels_puts(box), "the session goes on")
			-- The room's own off is the edge: the next room-on writes again.
			room_off()
			c4.advance(4000)
			watch(src.ps5)
			env.ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1000", OUTPUT = "2000", VIDEO = "True" })
			c4.advance(4000)
			local all = levels_puts(box)
			assert.equal(2, #all)
			assert.same({ brightness = 200 }, all[2])
		end)

		it("on a second output follows the room: its off ends the session, Follow Room's start writes (3.4, LC1)",
			function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			c4.advance(2000)
			watch(src.apple)
			c4.advance(5000)
			assert.same({ "video", true, 200, "intense" }, { ex(box).mode, ex(box).syncActive, ex(box).brightness,
				ex(box).video.intensity })
			assert.same({ FULL_BODY }, levels_puts(box))
			assert.equal(FULL_SAID, fake.last_action(env))
			box.state.execution.brightness = 150
			watch(src.ps5)
			c4.advance(5000)
			assert.same({ "game", 150 }, { ex(box).mode, ex(box).brightness })
			room_off()
			c4.advance(5000)
			watch(src.apple)
			c4.advance(5000)
			local all = levels_puts(box)
			assert.equal(2, #all)
			assert.same({ brightness = 200 }, all[2])
		end)

		it("on a second output with Follow Room None, a Control4 stop that lands ends the session (3.4, LC9, LC16)",
			function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			set_property(env, "Follow Room", "None (the box decides)")
			c4.advance(2000)
			env.ExecuteCommand("Start Sync", {})
			c4.advance(5000)
			assert.same({ "video", true, 200 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			assert.equal(1, #levels_puts(box))
			box.state.execution.brightness = 150
			env.ExecuteCommand("Stop Sync", {})
			c4.advance(4000)
			env.ExecuteCommand("Start Sync", {})
			c4.advance(5000)
			local all = levels_puts(box)
			assert.equal(2, #all, "the stop was the session's end there (a departure, LC9)")
			assert.same({ brightness = 200 }, all[2])
		end)

		it("goes after a take-over's start, and cancels no take-over and no keep-awake wake (3.8, LC28)", function()
			local env, c4, box = asleep(nil, { bind = true })
			box:event("bridge", { state = "busy" })
			c4.advance(6000)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(1000)
			assert.is_false(ex(box).syncActive, "asked the bridge")
			assert.same({}, levels_puts(box), "nothing before the start lands")
			box:event("bridge", { state = "connected" })
			env.ExecuteCommand("HUE_SYNCBOX_STOPPED", { area_id = F.AREA.tv, ok = "true", reason = "stopped" })
			c4.advance(6000)
			assert.same({ "video", true, 200 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			assert.same({ FULL_BODY }, levels_puts(box))
			assert.truthy(logged_at("Sync taken over: ") < logged_at(FULL_SAID))
		end)

		it("never puts the levels in a PUT with a remedy's write: the cure's sleep goes alone (3.8, LC37, LC39)",
			function()
			local env, c4, box = asleep(nil, { bind = true })
			box:event("option", { name = "stuck_input", value = true })
			box:event("option", { name = "reseat_heals", value = false })
			box:event("signal", { input = 2, status = "linked" })
			c4.advance(15000)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			for _ = 1, 60 do c4.advance(1000) end
			local sleeps = 0
			for _, r in ipairs(puts(box)) do
				local j = r.json or {}
				if j.mode == "powersave" then
					sleeps = sleeps + 1
					assert.same({ mode = "powersave" }, j, "the cure's sleep alone")
				end
				if j.brightness == 200 or j.video or j.game or j.music then
					assert.truthy(is_levels(j), "the levels alone")
				end
			end
			assert.equal(1, sleeps, "the cure ran")
			assert.equal(1, #levels_puts(box), "once: the cure's start is no trigger")
			assert.same({ "game", true, 200 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
		end)

		it("writes nothing at driver start, keeps the session across a restart, and deletes the periods' holds "
			.. "once (2.2, 3.7, LC21, LC35)", function()
			local persist = {}
			for k, v in pairs(PAIRED) do persist[k] = v end
			persist.syncbox_period_holds = { brightness = true }
			local s = quiet(F.state.HSB2)
			s.execution.mode, s.execution.syncActive, s.execution.hdmiActive = "powersave", false, false
			local env, c4, box = load_box({ persist = persist, debug = true,
				box = { state = s, registrations = { [F.REGISTRATION_ID] = F.TOKEN } } })
			assert.is_nil(c4.persist.syncbox_period_holds, "deleted at late init")
			assert.truthy(logged("levels: deleted the periods' holds (syncbox_period_holds)"))
			c4.advance(15000)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(4000)
			assert.equal(1, #levels_puts(box))
			assert.same({ id = F.BOX_ID, armed = false, claims = {}, off = false }, c4.persist.syncbox_levels)
			box.state.execution.brightness = 150
			local before = #puts(box)
			reload(env)
			c4.advance(30000)
			assert.equal(before, #puts(box), "nothing at start (LC21)")
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(4000)
			assert.equal(1, #levels_puts(box), "the session runs on")
			assert.equal(150, ex(box).brightness)
			-- Diagnostics: the session's line (4.3).
			action(env, "Diagnostics", { What = "Show the box's raw state in the Lua output" })
			c4.advance(1000)
			assert.truthy(logged("levels: spent; not due; claims none; tries 0 of 2"))
			-- Forget Pairing: the record goes (LC32).
			action(env, "Forget Pairing", { Confirm = "Yes" })
			c4.advance(35000)
			assert.is_nil(c4.persist.syncbox_levels)
		end)

		it("spends the record of a box that syncs at the first read with no room followed (3.7, LC21, LC23)",
			function()
			local env, c4, box = paired()
			c4.advance(2000)
			assert.same({ id = F.BOX_ID, armed = false, claims = {}, off = false }, c4.persist.syncbox_levels)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(4000)
			assert.equal("game", ex(box).mode)
			assert.same({}, levels_puts(box), "a session may run: nothing until the room next turns on")
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(4000)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(4000)
			assert.same({ FULL_BODY }, levels_puts(box))
		end)

		-- The review of 2026-12-05 (D1): Room Off's `off` stayed on the record
		-- while the room was on without a start, so programming's start in that
		-- session kept the record armed and the next start wrote over a change.
		it("in line: the room on to a Do not sync source, then Start Sync, is the session's write; a source "
			.. "through the box later keeps a change (3.2 step 3, LC4)", function()
			local env, c4, box = at_rest()
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(4000)
			set_property(env, "HDMI 1 Sync Mode", "Do not sync")
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(4000)
			assert.is_false(ex(box).syncActive)
			assert.same({}, levels_puts(box))
			env.ExecuteCommand("Start Sync", {})
			c4.advance(4000)
			assert.is_true(ex(box).syncActive)
			assert.same({ FULL_BODY }, levels_puts(box), "the session's first Control4 start")
			box.state.execution.brightness = 120
			c4.advance(6000)
			set_property(env, "HDMI 1 Sync Mode", "Video")
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(4000)
			assert.same({ "game", true, 120 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			assert.equal(1, #levels_puts(box), "written once in the session")
		end)

		it("behind a receiver with Follow Room None: Director's ON is the room on, so Start Sync before any input "
			.. "is the session's write and the input's start later keeps a change (3.1, 3.2 step 3)", function()
			local env, c4, box = at_rest(F.state.HSB2_behind_receiver)
			set_property(env, "Follow Room", "None (the box decides)")
			c4.advance(2000)
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(4000)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ExecuteCommand("Start Sync", {})
			c4.advance(4000)
			assert.is_true(ex(box).syncActive)
			assert.same({ FULL_BODY }, levels_puts(box), "the session's first Control4 start")
			box.state.execution.brightness = 120
			c4.advance(6000)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(4000)
			assert.same({ true, 120 }, { ex(box).syncActive, ex(box).brightness })
			assert.equal(1, #levels_puts(box), "written once in the session")
		end)

		-- The review of 2026-12-05 (D2): Pair Sync Box with the box already
		-- paired armed the record again, and with a followed room no baseline
		-- came to settle it.
		it("Pair Sync Box again with the same box keeps the session's record: no second write over a change "
			.. "(3.7, LC32)", function()
			local env, c4, box = asleep(F.state.HSB2_second_output)
			local src = add_sources()
			c4.advance(2000)
			watch(src.apple)
			c4.advance(5000)
			assert.same({ FULL_BODY }, levels_puts(box))
			box.state.execution.brightness = 150
			pair(env, c4, box)
			assert.truthy(fake.last_action(env):find("^Paired with"), fake.last_action(env))
			c4.advance(6000)
			watch(src.ps5)
			c4.advance(5000)
			assert.same({ "game", true, 150 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			assert.equal(1, #levels_puts(box), "the same box: the session goes on")
			assert.same({ id = F.BOX_ID, armed = false, claims = {}, off = false }, c4.persist.syncbox_levels)
		end)
	end)

	describe("Sync Box Settings and Input Switching (S4 §1.4; design 5.4, O4, O18)", function()
		-- #602 (design 4.9, 4.10, AC1, AC65): the box's own automations are the
		-- driver's to keep off, with no click: one PUT /behavior at the same two
		-- reads 10 s apart as keep-awake's contact, the record kept first, a key
		-- turned back on written 0 again at the next read; the two input-switching
		-- choices are gone from Sync Box Settings.
		it("turns the box's own automations off by itself after two reads, and again when one comes back on",
			function()
			local env, c4, box = paired(nil, { switching = true })
			c4.advance(2000)
			assert.same({}, box:requests_of("PUT", "/behavior"), "not at the first read")
			assert.is_nil(env.Properties["Status"]:find("Attention", 1, true), env.Properties["Status"])
			c4.advance(12000)
			local sent = box:requests_of("PUT", "/behavior")
			assert.equal(1, #sent, "one PUT once two reads 10 s apart came")
			local b = box.state.behavior
			assert.same({ 0, 0, 0, 0, 0 }, { b.input1.cecInputSwitch, b.input2.cecInputSwitch, b.cecPowersave,
				b.inactivePowersave, b.input1.linkAutoSync })
			assert.is_nil(sent[1].json.soloMode, "the wiring keys stay a click")
			assert.is_nil(sent[1].json.arcBypassMode)
			assert.equal("Turned off Living Room Sync Box's own automations so Control4 decides: idle power save "
				.. "(20 min), CEC power save, auto-sync on HDMI 1, CEC switching on HDMI 1 and 2 (#602)",
				fake.last_action(env))
			assert.equal(F.BOX_ID, c4.persist.syncbox_box_own.box_id, "the box's own values recorded first")
			assert.equal(20, c4.persist.syncbox_box_own.values.inactivePowersave)
			assert.truthy(env.Properties["Input Switching"]:find("^Kept off by Control4"),
				env.Properties["Input Switching"])
			for _, item in ipairs(env.SyncBoxSettingsList()) do
				assert.is_nil(item.value:find("^inputs:"), "Let Control4 choose inputs and its Restore are gone")
			end
			-- The Hue Sync app turns auto-sync back on: off again at the next read.
			box:event("app_behavior", { body = { input1 = { linkAutoSync = 1 } } })
			c4.advance(6000)
			assert.equal(2, #box:requests_of("PUT", "/behavior"))
			assert.equal(0, b.input1.linkAutoSync)
			assert.truthy(fake.last_action(env):find("auto%-sync on HDMI 1 off again"), fake.last_action(env))
			assert.is_nil(env.Properties["Status"]:find("Attention", 1, true), env.Properties["Status"])
		end)

		it("puts nothing on Attention on a receiver's second output, and asks for a pick or a pairing first",
			function()
			local env, c4 = paired(F.state.HSB2_second_output, { switching = true })
			c4.advance(2000)
			assert.is_nil(env.Properties["Status"]:find("Attention", 1, true), env.Properties["Status"])
			action(env, "Sync Box Settings", {})
			assert.truthy(fake.last_action(env):find("^Sync Box Settings: pick one under What"), fake.last_action(env))
			local env2 = load_box()
			action(env2, "Sync Box Settings", { What = "inputs:control4" })
			assert.equal("Sync Box Settings: not paired; run Pair Sync Box first", fake.last_action(env2))
		end)
	end)

	describe("the Entertainment Area (S4 §1.5; contracts C1.4; design 8)", function()
		it("lists the box's areas by name and writes hueTarget on a pick, firing Entertainment Area Changed",
			function()
			local env, c4, box = paired()
			c4.advance(2000)
			assert.equal("Living Room TV,Office", c4.property_lists["Entertainment Area"])
			assert.equal("Living Room TV", env.Properties["Entertainment Area"])
			c4.events_fired = {}
			set_property(env, "Entertainment Area", "Office")
			c4.advance(3000)
			assert.equal(F.AREA.office, ex(box).hueTarget)
			assert.equal("Office", var(c4, "ENTERTAINMENT_AREA"))
			assert.same({ 7 }, c4.events_fired)
			assert.equal("Office", env.Properties["Entertainment Area"])
			assert.truthy(fake.last_action(env):find("Office", 1, true), fake.last_action(env))
		end)

		it("says an area deleted in Hue, and offers its same-name successor without picking it (design 8)",
			function()
			local s = quiet(F.state.HSB2)
			local env, c4, box = paired(s)
			c4.advance(2000)
			local groups = box.state.hue.groups
			local old = groups[F.AREA.tv]
			groups[F.AREA.tv] = nil
			c4.advance(6000)
			assert.truthy(env.Properties["Status"]:find("deleted in Hue", 1, true), env.Properties["Status"])
			local new_id = "6a7b8c9d-0000-4000-8000-0000000ea003"
			groups[new_id] = old
			local before = #puts(box)
			c4.advance(6000)
			assert.truthy(fake.last_action(env):find("on the bridge again", 1, true), fake.last_action(env))
			c4.advance(60000)
			assert.equal(before, #puts(box), "never picked by itself")
			assert.equal(F.AREA.tv, ex(box).hueTarget)
		end)
	end)

	describe("the box's name, both ways (S4 §1.7; O14; design 8)", function()
		it("renames the box after a rename in Composer, and the device after a rename in the Hue Sync app",
			function()
			local env, c4, box = paired()
			c4.advance(2000)
			assert.same({}, box:requests_of("PUT", "/device"), "names that agree pair silently")
			-- Composer: the AV switch proxy renamed, then OnItemNameChanged.
			name_device("Den TV Sync")
			env.OnSystemEvent('<event name="OnItemNameChanged"><iditem>' .. tostring(proxy_of_box()) .. "</iditem></event>")
			c4.advance(3000)
			local put = box:requests_of("PUT", "/device")
			assert.equal(1, #put)
			assert.equal("Den TV Sync", put[1].json.name)
			assert.equal("Den TV Sync", box.state.device.name)
			-- The Hue Sync app: the box renamed, the device follows.
			c4.advance(15000)
			box:event("rename", { name = "Basement Sync" })
			c4.advance(8000)
			assert.same({ id = proxy_of_box(), name = "Basement Sync" }, c4.renamed[#c4.renamed])
			assert.equal(1, #box:requests_of("PUT", "/device"), "the echo is not answered")
		end)
	end)

	describe("the names at the first look (S4 §1.7; names-sync N19, N20)", function()
		it("keeps Pair Sync Box's result in Last Action, puts names that differ on Attention, and renames only on "
			.. "a click", function()
			local env, c4, box = load_box({ name = "Hue Sync Box", box = { state = quiet(F.state.HSB2) } })
			pair(env, c4, box)
			c4.advance(3000)
			assert.equal("Paired with Hue Sync Box (8K) " .. SHORT .. " at " .. F.ADDRESS, fake.last_action(env))
			assert.truthy(env.Properties["Status"]:find("Attention: The box (Living Room Sync Box) and this device "
				.. "(Hue Sync Box) have different names", 1, true), env.Properties["Status"])
			assert.same({}, c4.renamed)
			assert.same({}, box:requests_of("PUT", "/device"))
			local values = {}
			for _, item in ipairs(env.SyncBoxSettingsList()) do values[#values + 1] = item.value end
			-- #602 (design 4.9): the input-switching choices are gone; the wiring's stay.
			assert.same({ "wiring:behind_receiver", "wiring:second_output" }, { values[1], values[2] })
			assert.same({ "name:to_box", "name:to_device" }, { values[#values - 1], values[#values] },
				"the names' choices after the offers'")
			action(env, "Sync Box Settings", { What = "name:to_device" })
			c4.advance(3000)
			assert.same({ id = proxy_of_box(), name = "Living Room Sync Box" }, c4.renamed[#c4.renamed])
			assert.is_nil(env.Properties["Status"]:find("Attention", 1, true), env.Properties["Status"])
		end)
	end)

	describe("the take-over (S4 §1.6; O12; design 7.3; C5 STOP_AREA)", function()
		-- A box asleep and busy (another app streams to its area), bound to the bridge.
		local function busy_box()
			local env, c4, box = asleep(nil, { bind = true })
			box:event("bridge", { state = "busy" })
			c4.advance(6000)
			return env, c4, box
		end

		local function stop_areas(c4)
			local out = {}
			for _, m in ipairs(to_bridge(c4)) do
				if m[1] == "HUE_SYNCBOX_STOP_AREA" then out[#out + 1] = m[2] end
			end
			return out
		end

		it("asks the bridge to stop another app's stream on code 16, then syncs and fires Sync Taken Over", function()
			local env, c4, box = busy_box()
			c4.events_fired = {}
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(1000)
			local asked = stop_areas(c4)
			assert.equal(1, #asked)
			assert.same({ device_id = tostring(BOX_DEVICE), box_id = F.BOX_ID, bridge_id = F.BRIDGE_ID,
				area_id = F.AREA.tv }, asked[1])
			assert.equal("input2", ex(box).hdmiSource, "the picture switched meanwhile")
			assert.is_false(ex(box).syncActive)
			-- The bridge stops the stream with its own key and answers.
			box:event("bridge", { state = "connected" })
			env.ExecuteCommand("HUE_SYNCBOX_STOPPED", { area_id = F.AREA.tv, ok = "true", reason = "stopped" })
			c4.advance(6000)
			assert.same({ "game", true }, { ex(box).mode, ex(box).syncActive })
			local taken = logged_at("Sync taken over: Hue Sync Box (8K) #4E5F took Living Room TV over from another "
				.. "app's sync")
			assert.truthy(taken)
			-- #603 (9.4): the start that landed through the take-over writes the
			-- session's levels, after it.
			assert.equal(FULL_SAID, fake.last_action(env))
			assert.truthy(logged_at(FULL_SAID) > taken)
			assert.same({ FULL_BODY }, levels_puts(box))
			local fired = table.concat(c4.events_fired, ",")
			assert.truthy(fired:find("1,.*8"), fired)
			assert.equal(1, #stop_areas(c4), "asked once")
		end)

		it("takes nothing from another box of this project (W10) and says which box streams", function()
			local env, c4, box = busy_box()
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(1000)
			assert.equal(1, #stop_areas(c4))
			env.ExecuteCommand("HUE_SYNCBOX_STOPPED", { area_id = F.AREA.tv, ok = "false", reason = "another_box",
				by = "Den Sync Box" })
			c4.advance(30000)
			assert.equal("Not syncing: Den Sync Box syncs to Living Room TV, and two sync boxes of this project never "
				.. "take a stream from each other", fake.last_action(env))
			assert.is_false(ex(box).syncActive)
			assert.same({ 9, 6, 16 }, c4.events_fired, "Powered On, HDMI Input Changed (the picture switched) and "
				.. "Sync Ready (#602 design 5.4: awake, a busy link counts); no Sync Started, no Sync Taken Over")
		end)

		it("says why when the bridge does not stop the stream, or does not answer", function()
			local env, c4 = busy_box()
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(1000)
			env.ExecuteCommand("HUE_SYNCBOX_STOPPED", { area_id = F.AREA.tv, ok = "false", reason = "failed",
				detail = "HTTP 503" })
			assert.equal("Not syncing: the Hue Bridge could not stop the other app's stream (HTTP 503)",
				fake.last_action(env))
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(25000)
			assert.equal("Not syncing: the Hue Bridge did not answer the request to stop the other app's stream",
				fake.last_action(env))
		end)

		it("gives up when the box is still busy after the bridge stopped the stream", function()
			local env, c4, box = busy_box()
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2)
			c4.advance(1000)
			env.ExecuteCommand("HUE_SYNCBOX_STOPPED", { area_id = F.AREA.tv, ok = "true", reason = "stopped" })
			c4.advance(10000)
			assert.equal("Not syncing: the box was still busy after the Hue Bridge stopped the other app's stream",
				fake.last_action(env))
			assert.is_false(ex(box).syncActive)
			c4.advance(30000)
			assert.equal(1, #stop_areas(c4), "no loop")
		end)
	end)

	-- The Resume Guard (#586; docs/syncbox-resync-design.md, "R" below): a sync
	-- Control4 started is held through an HDMI resync and started once again
	-- when the picture is stable; a deliberate stop is never fought. The
	-- driver's half of section 12's cases (K14's row, K15, K21, K25, K28,
	-- K31, K32, K36, K40, K41, K48, K50; K20 withdrawn with the periods,
	-- #603) and the driver-level
	-- runs of the guard's own (K1, K3, K4, K9, K16), against the Lua fake box's
	-- resync, app_stop and option events (SB123 to SB129). syncbox/guard.lua's
	-- spec has the machine itself.
	describe("the Resume Guard (#586)", function()
		local DV = "3840 x 2160 @ 24000 - Dolby Vision"
		local POLICY = "When Sync Ends By Itself"

		-- The guard's resume writes since the PUT number `from`: { mode, syncActive
		-- = true } and nothing else (R 3.6: no level, no input, no wake). Since
		-- #603 a route's start that retries only its sync looks the same.
		local function guard_puts(box, from)
			local out = {}
			for i, r in ipairs(puts(box)) do
				local j = r.json
				if i > (from or 0) and type(j) == "table" and j.syncActive == true and j.mode then
					local n = 0
					for _ in pairs(j) do n = n + 1 end
					if n == 2 then out[#out + 1] = j end
				end
			end
			return out
		end

		-- The PUTs since the PUT number `from` that start a sync.
		local function starts(box, from)
			local out = {}
			for i, r in ipairs(puts(box)) do
				if i > from and type(r.json) == "table" and (r.json.syncActive == true or r.json.mode == "video") then
					out[#out + 1] = r.json
				end
			end
			return out
		end

		local function count(list, id)
			local n = 0
			for _, e in ipairs(list) do
				if e == id then n = n + 1 end
			end
			return n
		end

		-- The bridge's STATE and HELLO messages' keeping flags, in order.
		local function keepings(c4)
			local out = {}
			for _, m in ipairs(to_bridge(c4)) do
				if m[1] == "HUE_SYNCBOX_STATE" or m[1] == "HUE_SYNCBOX_HELLO" then
					out[#out + 1] = tostring(m[2].keeping)
				end
			end
			return out
		end

		-- In line and bound to the bridge, asleep; Director routes HDMI 1 (the
		-- Apple TV, linked) and the start lands: the guard keeps it. c4.events_fired,
		-- c4.calls and c4.sent emptied.
		local function routed(state, extra)
			local opts = { bind = true }
			for k, v in pairs(extra or {}) do opts[k] = v end
			local env, c4, box = asleep(state, opts)
			if opts.policy then set_property(env, POLICY, opts.policy) end
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(3000)
			assert.same({ "input1", "video", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			-- #602 (design 5.4): Sync Ready settles on two reads 2 s apart.
			c4.advance(2000)
			assert.equal("1", var(c4, "SYNC_READY"))
			c4.events_fired, c4.calls, c4.sent = {}, {}, {}
			return env, c4, box
		end

		it("holds a sync through an HDMI resync and starts it once again: no Sync Stopped, SYNC_ACTIVE stays 1, one "
			.. "{ mode, syncActive } PUT after the link returns (K1, R 7)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			assert.equal("none", env.Properties["Sync Interruptions"])
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(2500)
			assert.is_false(ex(box).syncActive, "the box left sync")
			-- Held: Control4's view still syncs; the raw rows say what happens.
			assert.equal("1", var(c4, "SYNC_ACTIVE"))
			assert.equal("video", var(c4, "SYNC_MODE"))
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"))
			assert.same({ 13 }, c4.events_fired, "Sync Interrupted, after its variable")
			assert.truthy(call_at(c4, "SetVariable", "SYNC_INTERRUPTED") < call_at(c4, "FireEventByID", 13))
			assert.equal("Off (passthrough); paused: HDMI changed on HDMI 1, resuming", env.Properties["Sync"])
			assert.equal("Off (passthrough); sync paused by an HDMI change; waiting for the signal on HDMI 1",
				env.Properties["Status"])
			assert.same({}, icons(c4, 5002), "the Hue Sync icon stays on")
			assert.same({}, guard_puts(box, before), "nothing while the link is down")
			c4.advance(15000)
			assert.same({ { mode = "video", syncActive = true } }, guard_puts(box, before))
			assert.equal(1, #starts(box, before), "one start, the guard's")
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.same({ 13, 14 }, c4.events_fired, "Sync Interrupted, Sync Resumed; no Sync Stopped or Started")
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.equal("1", var(c4, "SYNC_ACTIVE"))
			assert.truthy(env.Properties["Sync Interruptions"]:match("^1 in the last 24 h; last 12:00, %d+ s, resumed$"),
				env.Properties["Sync Interruptions"])
			assert.is_nil(env.Properties["Sync"]:find("paused", 1, true))
			assert.is_nil(env.Properties["Status"]:find("paused", 1, true))
			assert.same({}, icons(c4, 5002))
		end)

		it("tells the bridge it keeps the sync from the read that armed it, through a hold, until the hold ends "
			.. "(K40, R 7.5)", function()
			local env, c4, box = asleep(nil, { bind = true })
			c4.sent = {}
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(3000)
			local sent = to_bridge(c4)
			assert.same({ "HUE_SYNCBOX_STATE", "true", "true" }, { sent[#sent][1], sent[#sent][2].syncing,
				sent[#sent][2].keeping }, "the arming read's STATE says both")
			c4.sent = {}
			env.ExecuteCommand("HUE_SYNCBOX_ASK_HELLO", {})
			assert.same({ "true" }, keepings(c4), "a HELLO carries it too")
			-- A long dropout: the raw state goes to the bridge, the keeping flag stays.
			c4.sent = {}
			box:event("resync", { input = 1, down_ms = 120000 })
			c4.advance(2500)
			sent = to_bridge(c4)
			assert.same({ "false", "true" }, { sent[#sent][2].syncing, sent[#sent][2].keeping })
			-- HOLD_MS (20 s) with no picture: the hold ends, and with it the keeping.
			c4.sent = {}
			c4.advance(20000)
			assert.same({ "false" }, keepings(c4))
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"), "still waiting for the signal (SUSPENDED)")
		end)

		it("hears a Control4 stop at once: keeping false to the bridge before the box stops, Sync Stopped once, never "
			.. "resumed (K3, K40, D4)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			env.ExecuteCommand("Stop Sync", {})
			local sent = to_bridge(c4)
			assert.same({ "HUE_SYNCBOX_STATE", "true", "false" }, { sent[#sent][1], sent[#sent][2].syncing,
				sent[#sent][2].keeping }, "at enqueue: the box still syncs")
			c4.advance(60000)
			assert.is_false(ex(box).syncActive)
			assert.same({}, starts(box, before), "never started again")
			assert.same({ 2, 3 }, c4.events_fired, "Sync Stopped and Sync Mode Changed, once")
			-- The same while a resync is held: the stop clears it, Control4's view goes honest.
			env, c4, box = routed()
			before = #puts(box)
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(2500)
			assert.same({ 13 }, c4.events_fired)
			env.ExecuteCommand("Stop Sync", {})
			assert.equal("0", var(c4, "SYNC_ACTIVE"), "honest at once")
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			c4.advance(60000)
			assert.same({}, guard_puts(box, before))
			assert.same({}, starts(box, before))
			assert.is_false(ex(box).syncActive)
			assert.equal(1, count(c4.events_fired, 2), "Sync Stopped once")
			assert.equal(0, count(c4.events_fired, 14))
			assert.equal(0, count(c4.events_fired, 15))
		end)

		it("never resumes into a room that is off: Room Off while a resync is held (D5, K9)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(2500)
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(60000)
			assert.same({ "passthrough", false }, { ex(box).mode, ex(box).syncActive }, "Room Off stops syncing (#602)")
			assert.same({}, guard_puts(box, before))
			assert.same({}, starts(box, before))
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.truthy(env.Properties["Sync Interruptions"]:match("^1 in the last 24 h; last 12:00, %d+ s, stopped from "
				.. "Control4$"), env.Properties["Sync Interruptions"])
		end)

		it("toggles the Hue Sync button off during a hold, and nothing starts again (K16, R 7.1)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(2500)
			assert.equal("1", var(c4, "SYNC_ACTIVE"), "the view syncs: the button reads on")
			env.ReceivedFromProxy(5002, "SELECT", {})
			c4.advance(60000)
			local sent = puts(box)
			assert.is_false(sent[before + 1].json.syncActive, "the press stopped it")
			assert.same({}, starts(box, before), "no syncActive=true follows")
			assert.same({ "sync_off" }, icons(c4, 5002))
			assert.is_false(ex(box).syncActive)
		end)

		it("Leave it is the behaviour before #586: no hold, no keeping, Sync Stopped at the next read (K21, R 8)",
			function()
			local env, c4, box = routed()
			local before = #puts(box)
			set_property(env, POLICY, "Leave it")
			assert.same({ "false" }, keepings(c4), "let go at once")
			assert.equal("Off (When Sync Ends By Itself: Leave it)", env.Properties["Sync Interruptions"])
			assert.is_nil(fake.last_action(env):find("Not resumed", 1, true), "a property's change says nothing more")
			-- Five-second reads again, not the guard's two (and #602's one
			-- confirming read of the contact, 10 s after the driver's first, 4.7).
			local reads = #box:requests_of("GET", "")
			c4.advance(10000)
			assert.equal(reads + 3, #box:requests_of("GET", ""))
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(5000)
			assert.equal("0", var(c4, "SYNC_ACTIVE"))
			assert.same({ 2, 3 }, c4.events_fired, "Sync Stopped (and the mode) at the read, as before #586")
			c4.advance(60000)
			assert.same({}, starts(box, before))
			assert.is_false(ex(box).syncActive)
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			for _, flag in ipairs(keepings(c4)) do
				assert.equal("false", flag, "nothing kept: the bridge hears the raw state")
			end
			-- And a guard that held a resync lets go at once when the property changes.
			env, c4, box = routed()
			box:event("resync", { input = 1, down_ms = 30000, specs = DV })
			c4.advance(2500)
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"))
			set_property(env, POLICY, "Leave it")
			assert.equal("0", var(c4, "SYNC_ACTIVE"))
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.equal("Not resumed: When Sync Ends By Itself is Leave it", fake.last_action(env))
		end)

		-- Advances in 100 ms steps until the box answered one more read.
		local function next_read(c4, box)
			local n = #box:requests_of("GET", "")
			for _ = 1, 100 do
				c4.advance(100)
				if #box:requests_of("GET", "") > n then return end
			end
			error("no read came")
		end

		local function settings_list(env)
			local out = {}
			for _, item in ipairs(env.SyncBoxSettingsList()) do out[#out + 1] = item.value end
			return out
		end

		it("lets a stop with no sign of an HDMI change go after one silent read, offers Resume Sync Now, and one "
			.. "click starts it again (K4, K37, R 3.2, 7.4)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			box:event("app_stop")
			next_read(c4, box)
			assert.is_false(ex(box).syncActive)
			-- The provisional hold is silent: no variable, no event, no row text.
			assert.equal("1", var(c4, "SYNC_ACTIVE"))
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.same({}, c4.events_fired)
			assert.equal("Off (passthrough)", env.Properties["Sync"])
			assert.same({ "true" }, { keepings(c4)[#keepings(c4)] }, "keeping stays true")
			c4.advance(1500)
			assert.equal("0", var(c4, "SYNC_ACTIVE"))
			assert.same({ 2, 3 }, c4.events_fired, "Sync Stopped (about a second late), once; no Sync Interrupted")
			assert.equal("Sync ended with no sign of an HDMI change; not resumed. Resume Sync Now in Sync Box Settings "
				.. "starts it again (When Sync Ends By Itself)", fake.last_action(env))
			assert.equal("false", keepings(c4)[#keepings(c4)])
			c4.advance(60000)
			assert.same({}, starts(box, before), "never resumed by itself under the default")
			assert.same({ text = "Resume Sync Now (sync ended with no sign of an HDMI change)", value = "resume:now" },
				env.SyncBoxSettingsList()[1])
			-- One click: the route's own start (no level since #603), which the guard keeps again.
			action(env, "Sync Box Settings", { What = "resume:now" })
			assert.equal("Resume Sync Now: starting sync again", fake.last_action(env))
			c4.advance(3000)
			local sent = starts(box, before)
			assert.equal(1, #sent)
			assert.same({ "video", true }, { sent[1].mode, sent[1].syncActive })
			assert.is_nil(sent[1].brightness)
			assert.is_nil(sent[1].video)
			assert.equal(1, #levels_puts(box), "routed()'s session wrote them; spent since (3.5)")
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.equal("true", keepings(c4)[#keepings(c4)], "kept again")
			assert.is_not.equal("resume:now", settings_list(env)[1], "the offer ended with the start")
			-- A pick from a list opened before the offer ended says so and starts nothing.
			local now = #puts(box)
			action(env, "Sync Box Settings", { What = "resume:now" })
			assert.truthy(fake.last_action(env):find("nothing to resume any more", 1, true), fake.last_action(env))
			c4.advance(3000)
			assert.equal(now, #puts(box))
		end)

		it("under Resume unless someone stopped it, resumes a stop with no sign once, then lets a second one go "
			.. "(K4, D9)", function()
			local env, c4, box = routed(nil, { policy = "Resume unless someone stopped it" })
			local before = #puts(box)
			box:event("app_stop")
			c4.advance(15000)
			assert.same({ { mode = "video", syncActive = true } }, guard_puts(box, before))
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.same({ 13, 14 }, c4.events_fired, "held as a resync: Sync Interrupted, then Sync Resumed")
			box:event("app_stop")
			c4.advance(30000)
			assert.equal(1, #guard_puts(box, before), "no second try inside the probation")
			assert.is_false(ex(box).syncActive)
			assert.equal("Stopped again right after a resume; not resumed again", fake.last_action(env))
			assert.same({ 13, 14, 2, 3 }, c4.events_fired)
			assert.equal("resume:now", settings_list(env)[1], "offered")
		end)

		it("never takes another app's stream for its own start: a code 16 on it is no take-over (K28, R 3.6, 10)",
			function()
			local env, c4, box = routed()
			local before = #puts(box)
			-- SB128: the area stays active for 7 s after the box's stop, the link reading connected.
			box:event("option", { name = "hold_ms", value = 7000 })
			box:event("option", { name = "hold_state", value = "connected" })
			box:event("resync", { input = 1, down_ms = 2000, specs = DV })
			c4.advance(40000)
			local mine = guard_puts(box, before)
			assert.equal(2, #mine, "refused once (16), then again 10 s later")
			assert.same({ mode = "video", syncActive = true }, mine[1], "no level field (#603)")
			for _, m in ipairs(to_bridge(c4)) do
				assert.is_not.equal("HUE_SYNCBOX_STOP_AREA", m[1], "never STOP_AREA")
			end
			assert.equal(0, count(c4.events_fired, 8), "no Sync Taken Over")
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.is_nil(fake.last_action(env):find("taken over", 1, true))
		end)

		it("keeps a start that landed through a take-over, and resumes it after a resync (K31, R 3.1)", function()
			local env, c4, box = asleep(nil, { bind = true })
			box:event("bridge", { state = "busy" })
			c4.advance(6000)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(1000)
			box:event("bridge", { state = "connected" })
			env.ExecuteCommand("HUE_SYNCBOX_STOPPED", { area_id = F.AREA.tv, ok = "true", reason = "stopped" })
			c4.advance(6000)
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.truthy(logged("Sync taken over: "))
			assert.equal("true", keepings(c4)[#keepings(c4)], "the take-over's landing armed the guard")
			local before = #puts(box)
			c4.events_fired = {}
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(20000)
			assert.same({ { mode = "video", syncActive = true } }, guard_puts(box, before))
			assert.same({ 13, 14 }, c4.events_fired)
		end)

		it("reads the box on any AREA message and takes none as evidence: another area, another streamer (K32, "
			.. "R 3.2)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			for _, msg in ipairs({ { id = F.AREA.office, status = "active", streamer = "other" },
				{ id = F.AREA.tv, status = "inactive", streamer = "other" },
				{ id = F.AREA.tv, status = "active", streamer = "none" } }) do
				local reads = #box:requests_of("GET", "")
				env.ExecuteCommand("HUE_SYNCBOX_AREA", msg)
				c4.advance(1100)
				assert.truthy(#box:requests_of("GET", "") > reads, "the hint reads the box")
			end
			c4.advance(10000)
			assert.same({}, guard_puts(box, before))
			assert.same({}, c4.events_fired)
			assert.equal("true", keepings(c4)[#keepings(c4)] or "true", "still kept")
			assert.equal("none", env.Properties["Sync Interruptions"])
		end)

		it("lets go when the box's wiring changes mid-hold: the new path starts clean (K36, S19)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			box:event("resync", { input = 1, down_ms = 30000, specs = DV })
			c4.advance(2500)
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"))
			log.set_debug(true)
			box.state.behavior.arcBypassMode = 1
			c4.advance(1500)
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.truthy(logged("guard: released (wiring)"))
			assert.truthy(fake.last_action(env):find("^The box's wiring changed to"), fake.last_action(env))
			c4.advance(60000)
			assert.same({}, guard_puts(box, before), "nothing resumed on the old path")
		end)

		it("does what a read would when its timers fire with no read: HOLD_MS makes the view honest (K41, R 3.3)",
			function()
			local env, c4, box = routed()
			box:event("resync", { input = 1, down_ms = 120000, specs = DV })
			c4.advance(2500)
			assert.equal("1", var(c4, "SYNC_ACTIVE"))
			box:silence(true)
			local good = #box:requests_of("GET", "")
			c4.advance(19000)
			assert.equal("0", var(c4, "SYNC_ACTIVE"), "the hold ran out with no read")
			assert.same({ 13, 2, 3 }, c4.events_fired, "Sync Stopped now, after Sync Interrupted")
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"), "still waiting (SUSPENDED)")
			assert.same({ "sync_off" }, icons(c4, 5002))
			assert.is_nil(env.Properties["Sync"]:find("paused", 1, true), env.Properties["Sync"])
			assert.is_nil(env.Properties["Status"]:find("sync paused", 1, true), env.Properties["Status"])
			for i, r in ipairs(box:requests_of("GET", "")) do
				assert.is_true(i <= good or r.status == nil, "no read was answered meanwhile")
			end
		end)

		it("names the driver stopping at a teardown, and loses nothing stored (#597)", function()
			local env, c4 = routed()
			log.set_debug(true)
			local before, said = F.copy(c4.persist), fake.last_action(env)
			lines = {}
			env.OnDriverDestroyed()
			assert.truthy(logged("guard: released (driver_stop) from ARMED"))
			assert.is_nil(logged("unpaired"))
			assert.same(before, c4.persist)
			assert.equal(said, fake.last_action(env))
		end)

		it("still says unpaired at Forget Pairing (#597)", function()
			local env, c4 = routed()
			log.set_debug(true)
			action(env, "Forget Pairing", { Confirm = "Yes" })
			c4.advance(40000)
			assert.truthy(logged("guard: released (unpaired) from ARMED"))
		end)

		it("lets go when the box refuses the token mid-hold (K48, S16)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(2500)
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"))
			log.set_debug(true)
			box:event("app_deletes", { registration = F.REGISTRATION_ID })
			c4.advance(3000)
			assert.truthy(logged("guard: released (refused)"))
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.truthy(fake.last_action(env):find("refuses this pairing", 1, true), fake.last_action(env))
			c4.advance(60000)
			assert.same({}, guard_puts(box, before))
		end)

		it("keeps nothing it did not start in line: after a restart the row says so, and a resync is a stop (K14)",
			function()
			local env, c4, box = paired(nil, { bind = true })
			c4.advance(2000)
			assert.equal("Not kept: Control4 has not started this sync", env.Properties["Sync Interruptions"])
			assert.equal("false", keepings(c4)[#keepings(c4)])
			local before = #puts(box)
			c4.events_fired = {}
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(5000)
			assert.same({ 2, 3 }, c4.events_fired, "Sync Stopped at the read, as before #586")
			c4.advance(30000)
			assert.same({}, starts(box, before), "nothing sent (EC C14)")
			assert.equal("none", env.Properties["Sync Interruptions"])
			-- Director's next route is Control4's: kept from its landing.
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(3000)
			assert.equal("none", env.Properties["Sync Interruptions"])
			assert.equal("true", keepings(c4)[#keepings(c4)])
		end)

		it("on a receiver's second output, adopts the plan's sync after a restart, resumes it on the input alone, and "
			.. "never into a room that went off (K14, K17, S5, M3)", function()
			local env, c4, box = asleep(F.state.HSB2_second_output, { bind = true })
			local src = add_sources()
			c4.advance(2000)
			watch(src.ps5)
			c4.advance(3000)
			assert.same({ "game", true }, { ex(box).mode, ex(box).syncActive })
			local before = #puts(box)
			c4.sent = {}
			reload(env)
			c4.advance(5000)
			assert.equal(before, #puts(box), "nothing sent at start (EC C14)")
			assert.equal("none", env.Properties["Sync Interruptions"], "adopted: the plan names the source the box syncs")
			assert.equal("true", keepings(c4)[#keepings(c4)])
			c4.events_fired = {}
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(20000)
			assert.same({ { mode = "game", syncActive = true } }, guard_puts(box, before),
				"the box's output (unplugged here, SB129) is not waited for")
			assert.same({ 13, 14 }, c4.events_fired)
			-- The room goes off in a hold: the plan's own write, and nothing resumed.
			before = #puts(box)
			box:event("resync", { input = 1, down_ms = 5000, specs = DV })
			c4.advance(2500)
			room_off()
			c4.advance(60000)
			assert.same({ "passthrough", false }, { ex(box).mode, ex(box).syncActive })
			assert.same({}, guard_puts(box, before))
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
		end)

		it("behind a receiver with no room followed, keeps Control4's own last start until a Control4 stop "
			.. "(the coordinator's decision 1)", function()
			local env, c4, box = asleep(F.state.HSB2_behind_receiver, { bind = true })
			set_property(env, "Follow Room", "None (the box decides)")
			c4.advance(2000)
			env.ExecuteCommand("Start Sync", {})
			c4.advance(3000)
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			-- No room state ever comes; the plan is the start itself, so it is not let go
			-- after UNKNOWN_MS (60 s).
			c4.advance(70000)
			assert.equal("true", keepings(c4)[#keepings(c4)])
			local before = #puts(box)
			c4.events_fired = {}
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(20000)
			assert.same({ { mode = "video", syncActive = true } }, guard_puts(box, before))
			assert.same({ 13, 14 }, c4.events_fired)
			-- A stop with no sign: offered, and the click is a Start Sync again.
			box:event("app_stop")
			c4.advance(5000)
			assert.equal("resume:now", settings_list(env)[1])
			before = #puts(box)
			action(env, "Sync Box Settings", { What = "resume:now" })
			c4.advance(3000)
			assert.equal(1, #starts(box, before))
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.equal("Syncing", fake.last_action(env))
			-- A Control4 stop ends the plan: a sync the Hue Sync app starts then is not Control4's.
			env.ExecuteCommand("Stop Sync", {})
			c4.advance(3000)
			box.state.execution.syncActive, box.state.execution.mode = true, "video"
			c4.advance(5000)
			assert.truthy(env.Properties["Sync Interruptions"]:find("^Not kept: Control4 has not started this sync; 1 in "
				.. "the last 24 h"), env.Properties["Sync Interruptions"])
		end)

		-- #603 (levels 3.5, LC7; K15 amended, K20 withdrawn, K50 amended): no
		-- period and no hold any more; a level set by hand in the session stays
		-- through a resync and a same-input route, and neither writes a level.
		it("keeps a level set by hand through a long dropout: Sync Stopped at HOLD_MS, resumed with no level field "
			.. "(K15, R 7.6)", function()
			local env, c4, box = routed()
			assert.equal(200, ex(box).brightness, "the session's levels landed")
			env.ReceivedFromProxy(5004, "SELECT", {})
			c4.advance(3000)
			assert.equal(190, ex(box).brightness)
			local before = #puts(box)
			c4.events_fired = {}
			box:event("resync", { input = 1, down_ms = 25000, specs = DV })
			c4.advance(22000)
			assert.equal("0", var(c4, "SYNC_ACTIVE"), "the hold ran out: the view is honest")
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"))
			c4.advance(23000)
			assert.same({ { mode = "video", syncActive = true } }, guard_puts(box, before))
			assert.equal(before + 1, #puts(box), "the resume alone: no level after it")
			assert.same({ "video", true, 190 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			assert.same({ 13, 2, 3, 1, 3, 14 }, c4.events_fired)
			assert.equal(1, #levels_puts(box))
		end)

		it("keeps a level set by hand when Director routes the same input again during a hold (K50, R 7.6)", function()
			local env, c4, box = routed()
			env.ReceivedFromProxy(5004, "SELECT", {})
			c4.advance(3000)
			local before = #puts(box)
			c4.events_fired = {}
			box:event("resync", { input = 1, down_ms = 2000, specs = DV })
			c4.advance(2500)
			assert.equal("1", var(c4, "SYNC_INTERRUPTED"))
			-- Director routes HDMI 1 again just after a read, before the guard's own start
			-- (the link is back, the stable window runs): the read after the route's PUT
			-- shows it landed.
			next_read(c4, box)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(3000)
			assert.same({ "video", true, 190 }, { ex(box).mode, ex(box).syncActive, ex(box).brightness })
			local sent = puts(box)[before + 1].json
			assert.is_nil(sent.brightness, "the route's start carries no level (#603)")
			assert.is_nil(sent.video)
			assert.equal(1, #levels_puts(box), "the session's levels are spent: nothing again")
			assert.equal(0, count(c4.events_fired, 2), "no Sync Stopped between the hold and the route's start")
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.equal("1", var(c4, "SYNC_ACTIVE"))
		end)

		it("sets a SYNC_INTERRUPTED left at 1 by an update in place back to 0 at late init, firing nothing (the "
			.. "coordinator's decision 4)", function()
			local function stale(value)
				return function(env, c)
					c.variables.SYNC_INTERRUPTED.value = value
					c.calls, c.events_fired = {}, {}
					-- The Variables table Director gives a driver (API 36_variable/_3); the fake
					-- runtime has none, so this spec reads the fake's variables through one.
					env.Variables = setmetatable({}, { __index = function(_, k)
						return c.variables[k] and c.variables[k].value
					end })
				end
			end
			local _, c4 = paired(nil, { before_late = stale("1") })
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.truthy(call_at(c4, "SetVariable", "SYNC_INTERRUPTED"))
			assert.same({}, c4.events_fired)
			c4.advance(5000)
			assert.same({}, c4.events_fired, "and nothing at the first read")
			_, c4 = paired(nil, { before_late = stale("0") })
			assert.is_nil(call_at(c4, "SetVariable", "SYNC_INTERRUPTED"), "a 0 is left alone")
		end)

		it("lets go at the five-minute offline rule, and resumes nothing when the box answers again (S15, R 3.7)",
			function()
			local env, c4, box = routed()
			local before = #puts(box)
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(2500)
			box:silence(true)
			c4.advance(6 * 60000)
			assert.truthy(env.Properties["Online"]:match("^Offline since "), env.Properties["Online"])
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.equal(0, count(c4.events_fired, 15), "a release, not a give-up")
			box:silence(false)
			c4.advance(120000)
			assert.equal("Online", env.Properties["Online"])
			assert.same({}, guard_puts(box, before))
			assert.is_false(ex(box).syncActive)
		end)

		it("waits for the link when Director's start goes into the source's own blackout, then starts it once (K34, "
			.. "R14)", function()
			local env, c4, box = asleep(nil, { bind = true })
			-- The receiver changes input: HDMI 1 has no link for 25 s.
			box:event("resync", { input = 1, down_ms = 25000, specs = DV })
			c4.advance(1000)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1)
			c4.advance(12000)
			assert.is_false(ex(box).syncActive)
			assert.equal("Not syncing: the box did not start syncing", fake.last_action(env), "the queue's own words")
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"), "a start that never landed is no interruption")
			assert.truthy(env.Properties["Status"]:find("; waiting for the signal on HDMI 1", 1, true),
				env.Properties["Status"])
			-- #603: the route's tries that sent only { mode, syncActive } look like
			-- the guard's start; count from the moment the queue gave up.
			local before = #puts(box)
			c4.events_fired = {}
			c4.advance(20000)
			assert.same({ { mode = "video", syncActive = true } }, guard_puts(box, before))
			assert.same({ "input1", "video", true }, { ex(box).hdmiSource, ex(box).mode, ex(box).syncActive })
			assert.equal(1, count(c4.events_fired, 1), "Sync Started, honest")
			assert.equal(0, count(c4.events_fired, 14), "no Sync Resumed: nothing was interrupted")
		end)

		it("gives up on a resume the box refuses (15): Sync Resume Given Up, Last Action, and Attention at the end of "
			.. "Status until the offer ends (R 7.2, 7.4, 10)", function()
			local env, c4, box = routed()
			local before = #puts(box)
			box:event("resync", { input = 1, down_ms = 2000, specs = DV })
			c4.advance(2500)
			box:fault("5xx", { status = 400, body = { code = 15, message = "invalid value" }, method = "PUT",
				path = "/execution", count = 1 })
			lines = {}
			c4.advance(10000)
			assert.equal(1, #guard_puts(box, before), "tried once")
			assert.equal(1, count(c4.events_fired, 15), "Sync Resume Given Up")
			assert.equal("0", var(c4, "SYNC_INTERRUPTED"))
			assert.truthy(fake.last_action(env):find("^Not resumed: the box refused to start sync %("),
				fake.last_action(env))
			local status = env.Properties["Status"]
			assert.truthy(status:find("; Attention: The sync box refused to start sync (", 1, true), status)
			assert.truthy(status:find("Use Resume Sync Now in Sync Box Settings to try again$"), status)
			local warned = 0
			for _, line in ipairs(lines) do
				if line:find("[WARN]", 1, true) and line:find("The sync box refused to start sync", 1, true) then
					warned = warned + 1
				end
			end
			assert.equal(1, warned, "one warning in the log")
			c4.advance(60000)
			assert.equal(1, #guard_puts(box, before), "no further try")
			assert.equal("resume:now", settings_list(env)[1])
			action(env, "Sync Box Settings", { What = "resume:now" })
			c4.advance(3000)
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.is_nil(env.Properties["Status"]:find("Attention", 1, true), env.Properties["Status"])
		end)

		it("prints its state, counts and last transitions with the raw state in Diagnostics (R 8, 13.4)", function()
			local env, c4, box = routed()
			box:event("resync", { input = 1, down_ms = 3000, specs = DV })
			c4.advance(20000)
			lines = {}
			action(env, "Diagnostics", { What = "Show the box's raw state in the Lua output" })
			assert.truthy(logged("guard: ARMED, policy evidence, intent video on HDMI 1 (av, key input1)"))
			assert.truthy(logged("guard: stops 1 (rung 4: 1, rung 5: 0, provisional: 0, held unexplained: 0), tries 1, "
				.. "resumed 1 (confirmed 1)"))
			assert.truthy(logged("HOLDING -> ARMED (resume landed)"))
		end)

		it("sends every write through the take-over's view of the queue, the guard's too: the raw queue is the "
			.. "route builder's, the take-over's retry's, the clears' and the teardown's alone (K25, R 3.1)", function()
			-- The source: every use of m.queue, by the function it is in.
			local file = assert(io.open("src/hue_syncbox/driver.lua"))
			local source = file:read("*a")
			file:close()
			local allowed = { ["route.build"] = true, ["tko.retry"] = true, ["route.set_wiring"] = true,
				["route.forget"] = true, ["OnDriverDestroyed"] = true }
			local current, uses = "the main chunk", {}
			for line in (source .. "\n"):gmatch("([^\n]*)\n") do
				current = line:match("^function ([%w_.:]+)%(") or line:match("^local function ([%w_]+)%(") or current
				if not line:match("^%s*%-%-") and line:find("%f[%w_.]m%.queue%f[^%w_]") then
					uses[#uses + 1] = current
					assert.truthy(allowed[current], "m.queue used in " .. current .. ": " .. line)
				end
			end
			assert.equal(6, #uses, table.concat(uses, ", "))
			-- The run: no writer is handed the raw queue.
			local raw, deps = nil, {}
			local names = { "syncbox.queue", "syncbox.av", "syncbox.follow", "syncbox.programming", "syncbox.areas",
				"syncbox.guard" }
			for _, name in ipairs(names) do
				package.preload[name] = function()
					local mod = assert(loadfile("src/hue_syncbox/" .. name:gsub("%.", "/") .. ".lua"))()
					local new = mod.new
					mod.new = function(d, ...)
						deps[name] = d
						local o = new(d, ...)
						if name == "syncbox.queue" then raw = o end
						return o
					end
					return mod
				end
			end
			local ok, err = pcall(function()
				local env, c4, box = routed()
				assert.truthy(raw)
				for _, name in ipairs({ "syncbox.av", "syncbox.follow", "syncbox.areas" }) do
					assert.is_not.equal(raw, deps[name].queue, name)
				end
				assert.is_not.equal(raw, deps["syncbox.programming"].queue())
				assert.is_nil(deps["syncbox.guard"].queue)
				-- The guard's resume goes through tko.set too: a code 16 on it is no take-over (K28).
				local before = #puts(box)
				box:event("resync", { input = 1, down_ms = 3000, specs = DV })
				c4.advance(20000)
				assert.same({ { mode = "video", syncActive = true } }, guard_puts(box, before))
				assert.equal(1, #env.SyncBoxSettingsList() > 0 and 1 or 0)
			end)
			for _, name in ipairs(names) do
				package.preload[name], package.loaded[name] = nil, nil
			end
			assert(ok, err)
		end)
	end)

	-- #602 (docs/syncbox-awake-design.md, "A" below; its 16.3 coordinator
	-- specs): the box rests awake, keep-awake, the box's own settings, the seat
	-- module's cure, put-back and plan stop, wired through the driver.
	describe("#602: the box rests awake (A)", function()
		local VIDEO_1_ = { INPUT = "1000", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" }
		local VIDEO_2_ = { INPUT = "1001", OUTPUT = "2000", AUDIO = "False", VIDEO = "True" }

		-- The bridge's STATE and HELLO messages' keeping flags, in order.
		local function keepings(c4)
			local out = {}
			for _, m in ipairs(to_bridge(c4)) do
				if m[1] == "HUE_SYNCBOX_STATE" or m[1] == "HUE_SYNCBOX_HELLO" then
					out[#out + 1] = tostring(m[2].keeping)
				end
			end
			return out
		end

		-- AR1, AR2: a power save only as the cure's sleep, each followed by the
		-- cure's wake alone; every wake of the driver's own alone.
		local function only_cure_sleeps(box)
			local sent = puts(box)
			for i, r in ipairs(sent) do
				local j = r.json or {}
				assert.is_not.equal(false, j.hdmiActive, "never hdmiActive false")
				if j.mode == "powersave" then
					assert.same({ mode = "powersave" }, j, "the cure's sleep alone")
					local nxt = sent[i + 1] and sent[i + 1].json
					assert.same({ hdmiActive = true }, nxt, "the cure's wake next, alone")
				end
			end
		end

		-- A box awake on HDMI 1, its Apple TV playing, and the HDMI 2 source
		-- playing too; with `stuck`, the fake's SB132 stuck input (AF18), which
		-- a re-seat does not heal (SB133's 4 times in 12), so the sequence goes
		-- on to the cure (A 7.4, AD13); with `stuck` = "heals", one a re-seat
		-- heals (8 times in 12). The Hue Sync app puts it in power save and
		-- keep-awake wakes it (on HDMI 1, where it slept), so HDMI 2 is at risk
		-- (A 5.3).
		local function woke_on_1(stuck, extra)
			local opts = { bind = true }
			for k, v in pairs(extra or {}) do opts[k] = v end
			local env, c4, box = paired(nil, opts)
			if stuck then box:event("option", { name = "stuck_input", value = true }) end
			if stuck == true then box:event("option", { name = "reseat_heals", value = false }) end
			box:event("signal", { input = 2, status = "linked" })
			c4.advance(15000)
			box:event("app_power", { state = "off" })
			c4.advance(30000)
			assert.same({ "passthrough", true, "input1" }, { ex(box).mode, ex(box).hdmiActive, ex(box).hdmiSource })
			c4.events_fired, c4.sent = {}, {}
			return env, c4, box
		end

		it("drops At Room Off and When The Source Leaves The Box: no rows, and an old stored Power save changes "
			.. "nothing (3.1, 3.2)", function()
			local file = assert(io.open("src/hue_syncbox/driver.xml"))
			local xml = file:read("*a")
			file:close()
			assert.is_nil(xml:find("<name>At Room Off</name>", 1, true))
			assert.is_nil(xml:find("<name>When The Source Leaves The Box</name>", 1, true))
			local env, c4, box = paired()
			set_property(env, "At Room Off", "Power save")
			set_property(env, "When The Source Leaves The Box", "Power save")
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(3000)
			env.ReceivedFromProxy(5001, "DISCONNECT_OUTPUT", { OUTPUT = "2000", VIDEO = "True" })
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(3000)
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			assert.equal(1, #notifies(c4, "OFF"))
			only_cure_sleeps(box)
		end)

		it("stops syncing at Room Off behind a receiver too, and the box stays awake (3.1)", function()
			local env, c4, box = paired(F.state.HSB2_behind_receiver)
			c4.advance(2000)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(3000)
			assert.is_true(ex(box).syncActive)
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(3000)
			assert.same({ "passthrough", false, true }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiActive })
			only_cure_sleeps(box)
		end)

		it("wakes a box asleep at the driver's start after two reads 10 s apart, alone, and says why (4.3, 4.7, "
			.. "4.10)", function()
			local env, c4, box = asleep()
			c4.advance(8000)
			assert.equal(0, #puts(box), "not at the first read")
			assert.equal("Waking the box from power save", env.Properties["Status"])
			c4.advance(3000)
			local sent = puts(box)
			assert.equal(1, #sent)
			assert.same({ hdmiActive = true }, sent[1].json, "the wake alone: no input, no mode, no sync")
			c4.advance(2000)
			assert.same({ "passthrough", true, false }, { ex(box).mode, ex(box).hdmiActive, ex(box).syncActive })
			assert.equal("Woke the sync box from power save (it slept while the controller restarted)",
				fake.last_action(env))
			assert.equal("on", var(c4, "POWER"))
		end)

		it("says once after the update that Room Off now leaves the box awake, for a box asleep then (3.3, AC6)",
			function()
			local s = quiet(F.state.HSB2)
			s.execution.mode, s.execution.syncActive, s.execution.hdmiActive = "powersave", false, false
			local persist = {}
			for k, v in pairs(PAIRED) do persist[k] = v end
			persist.syncbox_rest_awake = nil
			local env, c4 = load_box({ persist = persist, box = { state = s,
				registrations = { [F.REGISTRATION_ID] = F.TOKEN } } })
			c4.advance(1000)
			assert.equal("At Room Off: the box now stays awake and only stops syncing (#602)", fake.last_action(env))
			assert.is_not_nil(c4.persist.syncbox_rest_awake)
			capture()
			reload(env)
			c4.advance(1000)
			assert.is_nil(logged("At Room Off: the box now stays awake"), "once")
		end)

		it("puts the box's own settings back at Forget Pairing, read back, before the registration goes (4.9, "
			.. "4.10, AC68)", function()
			local env, c4, box = paired(nil, { switching = true })
			c4.advance(14000)
			assert.equal(1, #box:requests_of("PUT", "/behavior"))
			assert.equal(0, box.state.behavior.cecPowersave)
			local n = #box.requests
			action(env, "Forget Pairing", { Confirm = "Yes" })
			c4.advance(3000)
			local order = {}
			for i = n + 1, #box.requests do
				local r = box.requests[i]
				order[#order + 1] = r.method .. " " .. tostring(r.resource)
			end
			local put, get, delete
			for i, line in ipairs(order) do
				if line == "PUT /behavior" then put = put or i end
				if line == "GET /behavior" then get = get or i end
				if line:find("^DELETE /registrations/") then delete = delete or i end
			end
			assert.truthy(put and get and delete and put < get and get < delete, table.concat(order, ", "))
			local b = box.state.behavior
			assert.same({ 1, 20, 1, 1, 1 }, { b.cecPowersave, b.inactivePowersave, b.input1.linkAutoSync,
				b.input1.cecInputSwitch, b.input2.cecInputSwitch })
			assert.truthy(fake.last_action(env):find("^Forgot the pairing with Hue Sync Box %(8K%) #4E5F: put back its own "
				.. "settings %(.*%); its registration on the box is removed$"), fake.last_action(env))
		end)

		it("sends the box's own settings back once when the device is deleted, and OnDriverDestroyed does not "
			.. "cancel it, a read in flight or not (4.9, AC67, AC95)", function()
			for _, in_flight in ipairs({ false, true }) do
				local env, c4, box = paired(nil, { switching = true })
				c4.advance(14000)
				assert.equal(0, box.state.behavior.cecPowersave)
				if in_flight then
					box:defer(true)
					c4.advance(6000)
					assert.truthy(#box.pending >= 1, "a read waits for its answer")
				end
				env.OnDriverRemovedFromProject()
				env.OnDriverDestroyed()
				if in_flight then
					box:defer(false)
					box:answer()
				end
				c4.advance(10000)
				local b = box.state.behavior
				assert.same({ 1, 20, 1 }, { b.cecPowersave, b.inactivePowersave, b.input1.linkAutoSync },
					in_flight and "with a read in flight" or "at rest")
				assert.equal(0, #box:requests_of("DELETE"), "the registration stays (EC C4)")
			end
		end)

		it("cancels keep-awake's wake that no PUT carried yet for a Control4 write, whose own start wakes the box "
			.. "(4.3, 7.5)", function()
			local env, c4, box = asleep(nil, { bind = true })
			c4.advance(5000)
			box:defer(true)
			c4.advance(6000)
			box:answer(1) -- the contact's second read: keep-awake queues its wake
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			box:defer(false)
			box:answer()
			c4.advance(5000)
			local sent = route_puts(box)
			assert.equal(1, #sent, "the wake never went")
			assert.is_true(sent[1].json.hdmiActive)
			assert.equal(1, #levels_puts(box), "then the session's levels, which cancel nothing (#603)")
			assert.is_nil(sent[1].json.hdmiSource, "the box slept on HDMI 1: no selection (5.2)")
			assert.same({ "video", true }, { ex(box).mode, ex(box).syncActive })
			assert.is_nil(fake.last_action(env):find("Woke the sync box", 1, true), fake.last_action(env))
		end)

		it("raises Sync Ready on two reads 2 s apart, and Sync Not Ready for a sleep outside Control4 (5.4, 5.5)",
			function()
			local env, c4, box = paired(nil, { bind = true })
			c4.advance(2000)
			assert.equal("1", var(c4, "SYNC_READY"), "the first read is a baseline")
			assert.same({}, c4.events_fired)
			box:event("app_power", { state = "off" })
			c4.advance(8000)
			assert.equal("0", var(c4, "SYNC_READY"))
			assert.truthy(call_at(c4, "SetVariable", "SYNC_READY") < call_at(c4, "FireEventByID", 17))
			c4.advance(30000)
			assert.equal("1", var(c4, "SYNC_READY"), "woken again")
			local fired = table.concat(c4.events_fired, ",")
			assert.truthy(fired:find("17", 1, true) and fired:find("16", 1, true), fired)
			assert.is_true(env.TestCondition("BOOL_SYNC_READY", { VALUE = "True" }))
		end)

		it("holds Sync Ready and the settings write FIRMWARE_SETTLE_MS on a device action the driver does not know, "
			.. "then goes on, with Attention naming it (4.5, amended 2026-12-04)", function()
			local s = F.copy(F.state.HSB2)
			s.device.action = "somethingNew"
			local env, c4, box = paired(s, { bind = true, switching = true })
			c4.advance(15000)
			assert.equal("0", var(c4, "SYNC_READY"), "the value's first reads")
			assert.equal(0, #box:requests_of("PUT", "/behavior"))
			c4.advance(100000) -- 115 s from the first read
			assert.equal("0", var(c4, "SYNC_READY"))
			assert.equal(0, #box:requests_of("PUT", "/behavior"))
			assert.is_nil(env.Properties["Status"]:find("somethingNew", 1, true), env.Properties["Status"])
			c4.advance(70000) -- a read 120 s or more after the first
			assert.equal("1", var(c4, "SYNC_READY"))
			assert.equal(1, #box:requests_of("PUT", "/behavior"))
			assert.truthy(env.Properties["Status"]:find("Attention: Living Room Sync Box has reported the device action "
				.. "\"somethingNew\"", 1, true), env.Properties["Status"])
		end)

		it("gets the box ready on Get Ready: the wake alone, then Control4's input, no sync (5.4)", function()
			local env, c4, box = asleep(F.state.HSB2_second_output, { bind = true })
			local src = add_sources()
			local receiver = fake.add_device(4101, { name = "AV Receiver", driver = "receiver_ip.c4z", proxy = "receiver" })
			c4:Bind(receiver, 2000, BOX_PROXY, 1001, "HDMI")
			c4:Bind(src.apple, 2000, receiver, 1000, "HDMI")
			env.OnSystemEvent("<OnPIP/>")
			c4.advance(2000)
			env.ExecuteCommand("Get Ready", {})
			assert.equal("Getting the sync box ready on HDMI 2", fake.last_action(env))
			c4.advance(5000)
			local sent = puts(box)
			assert.same({ hdmiActive = true }, sent[1].json, "the wake alone first (AR2)")
			assert.same({ hdmiSource = "input2" }, sent[2].json, "then Control4's input, after the read")
			assert.same({ "passthrough", false, "input2" }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiSource })
		end)

		it("puts back an input someone else selects during a session, in one line with the guard's (8.2)", function()
			local env, c4, box = paired(nil, { bind = true, debug = true })
			box:event("signal", { input = 2, status = "linked" })
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(15000)
			capture()
			local before = #puts(box)
			assert.is_true(box:event("button_press"))
			c4.advance(8000)
			local sent = puts(box)
			assert.equal(before + 1, #sent)
			assert.same({ hdmiSource = "input1" }, sent[#sent].json)
			assert.same({ "input1", true }, { ex(box).hdmiSource, ex(box).syncActive })
			assert.equal("The box was moved to HDMI 2 outside Control4; put it back on HDMI 1", fake.last_action(env))
			-- The guard's own release line is logged, never said (one line for the pair).
			assert.truthy(logged("Not resumed: the box switched to another input (the input goes back to Control4's)"))
			for _, line in ipairs(lines) do
				assert.is_nil(line:find("Not resumed: the box switched to another input$"), line)
			end
		end)

		it("stops a sync Control4 did not ask for while the room is off, and never one Control4 started (8.4)",
			function()
			local env, c4, box = paired(nil, { bind = true })
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(15000)
			env.ReceivedFromProxy(5001, "OFF", {})
			c4.advance(5000)
			local before = #puts(box)
			box.state.execution.syncActive, box.state.execution.mode = true, "video" -- the box's own start
			c4.advance(70000)
			local sent = puts(box)
			assert.equal(before + 1, #sent)
			assert.same({ syncActive = false }, sent[#sent].json)
			assert.equal("Stopped a sync Control4 did not ask for (the room is off; it started by itself on HDMI 1)",
				fake.last_action(env))
			-- Control4's own start, the room still off: kept.
			env.ExecuteCommand("Toggle Sync", {})
			c4.advance(70000)
			assert.is_true(ex(box).syncActive)
			sent = puts(box)
			assert.is_not.same({ syncActive = false }, sent[#sent].json)
		end)

		it("reads every 60 s at rest and every 5 s in a session (4.8)", function()
			local s = quiet(F.state.HSB2)
			s.execution.mode, s.execution.syncActive = "passthrough", false
			local env, c4, box = paired(s)
			c4.advance(15000)
			local n = #box:requests_of("GET", "")
			c4.advance(120000)
			local at_rest = #box:requests_of("GET", "") - n
			assert.truthy(at_rest >= 2 and at_rest <= 3, "60 s at rest: " .. at_rest)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(40000)
			n = #box:requests_of("GET", "")
			c4.advance(20000)
			assert.truthy(#box:requests_of("GET", "") - n >= 4, "a session reads often")
		end)

		it("cures a sync with no picture after a start into an input at risk: no event, Ready and the view held, "
			.. "the bridge's keep, power save only as the cure's sleep (5.3, 7.4 to 7.6, R7)", function()
			local env, c4, box = woke_on_1(true)
			assert.equal("1", var(c4, "SYNC_READY"))
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2_)
			c4.advance(3000)
			-- #603: game's own Intense (no period any more): Intensity Changed.
			assert.same({ 1, 3, 4, 6 }, c4.events_fired, "the route's own events")
			local kept_from = #keepings(c4)
			local curing = false
			for _ = 1, 30 do
				c4.advance(1000)
				curing = curing or env.Properties["Status"] == "Game, intense, brightness 100 % on Living Room TV; no "
					.. "picture on HDMI 2: waking the box again on it"
			end
			assert.is_true(curing, "Status while the cure runs (6.4)")
			assert.same({ 1, 3, 4, 6 }, c4.events_fired, "nothing fired for the cure (7.5)")
			assert.equal("1", var(c4, "SYNC_READY"), "Ready unmoved")
			assert.equal("1", var(c4, "SYNC_ACTIVE"))
			assert.equal("on", var(c4, "POWER"))
			for i = kept_from + 1, #keepings(c4) do
				assert.equal("true", keepings(c4)[i], "keeping through the cure (7.6)")
			end
			-- The sequence (AD13): the re-seat, which this box's stuck input does not heal, then the cure.
			assert.truthy(fake.last_action(env):find("^HDMI 2 was selected after the box woke on HDMI 1 and had no "
				.. "picture for 10 s: re%-seated the input %(via HDMI 3%), still no picture 10 s later, so put the box in "
				.. "power save for %d s and woke it on HDMI 2; picture back after %d+ s$"), fake.last_action(env))
			assert.same({ "game", true, "input2" }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiSource })
			assert.is_nil(env.Properties["Status"]:find("no picture", 1, true), env.Properties["Status"])
			only_cure_sleeps(box)
			local sleeps = 0
			for _, r in ipairs(puts(box)) do
				if r.json.mode == "powersave" then sleeps = sleeps + 1 end
			end
			assert.equal(1, sleeps)
		end)

		it("folds a brightness press inside the cure into the cure's start (7.4 step 10, AC112)", function()
			local env, c4, box = woke_on_1(true)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2_)
			local slept = false
			for _ = 1, 120 do
				c4.advance(500)
				for _, r in ipairs(puts(box)) do
					if r.json.mode == "powersave" then slept = true end
				end
				if slept then break end
			end
			assert.is_true(slept, "the cure's sleep went")
			local before = #puts(box)
			env.ReceivedFromProxy(5003, "SELECT", {}) -- Sync Brighter
			c4.advance(200)
			assert.equal(before, #puts(box), "kept for the cure's start, not sent")
			for _ = 1, 30 do c4.advance(1000) end
			local start
			for i = before + 1, #puts(box) do
				if puts(box)[i].json.syncActive == true then start = puts(box)[i].json end
			end
			assert.same({ "game", true, 110 }, { start and start.mode, start and start.syncActive, start and start.brightness })
			assert.equal(110, ex(box).brightness)
			only_cure_sleeps(box)
		end)

		-- The cure's sleep PUT just answered, no read since: the moment a Control4
		-- write would merge with it in the queue (7.4 step 10).
		local function to_cure_sleep(env, c4, box)
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2_)
			for _ = 1, 600 do
				c4.advance(100)
				for i, r in ipairs(puts(box)) do
					if r.json.mode == "powersave" then
						return i
					end
				end
			end
			error("the cure's sleep never went")
		end

		it("in line, Room Off during the cure's sleep stops syncing in a PUT of its own: the sleep is never sent "
			.. "again with it, and R5 holds the wake (AR1, 7.4 step 10, AC100)", function()
			local env, c4, box = woke_on_1(true)
			local at = to_cure_sleep(env, c4, box)
			env.ReceivedFromProxy(5001, "OFF", {})
			for _ = 1, 30 do c4.advance(1000) end
			local sent = puts(box)
			local after = {}
			for i = at + 1, #sent do
				after[#after + 1] = sent[i].json
				assert.is_nil(sent[i].json.mode == "powersave" and sent[i].json or nil, "no second power save")
			end
			assert.same({ syncActive = false }, after[1], "Room Off's stop alone")
			for _, j in ipairs(after) do
				assert.is_not.equal(true, j.hdmiActive, "no wake after Room Off in line (R5)")
			end
			assert.equal("powersave", ex(box).mode, "the box stays asleep until the next start through it")
		end)

		it("in line, a zap during the cure's sleep sends the cure's wake alone first, then Control4's input "
			.. "(7.4 step 10, AR2, AF18)", function()
			local env, c4, box = woke_on_1(true)
			local at = to_cure_sleep(env, c4, box)
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			for _ = 1, 30 do c4.advance(1000) end
			local sent = puts(box)
			assert.same({ hdmiActive = true }, sent[at + 1] and sent[at + 1].json, "the wake alone, before the input")
			local input
			for i = at + 2, #sent do
				if sent[i].json.hdmiSource ~= nil then input = input or sent[i].json.hdmiSource end
			end
			assert.equal("input1", input, "then Control4's input")
			assert.equal("input1", ex(box).hdmiSource)
			only_cure_sleeps(box)
		end)

		it("writes the box's own settings only once a cure's window closed: none between the sleep and the start "
			.. "(4.9, 7.4)", function()
			local env, c4, box = woke_on_1(true)
			to_cure_sleep(env, c4, box)
			local first = #box.requests
			box:event("app_behavior", { body = { cecPowersave = 1 } })
			for _ = 1, 40 do c4.advance(1000) end
			local order = {}
			for i = first + 1, #box.requests do
				local r = box.requests[i]
				if r.method == "PUT" and (r.path == "/behavior" or r.resource == "/behavior") then
					order[#order + 1] = "behavior"
				elseif r.method == "PUT" and type(r.json) == "table" and r.json.syncActive == true then
					order[#order + 1] = "start"
				end
			end
			local line = table.concat(order, ", ")
			assert.truthy(line:find("^start") and line:find("behavior", 1, true), line)
			assert.equal(0, box.state.behavior.cecPowersave, "off again after the window")
		end)

		it("leaves keep-awake's wake in place for a Control4 write that does not wake the box: Room Off goes after "
			.. "it, and the box rests awake (4.3, AD1)", function()
			local env, c4, box = asleep(nil, { bind = true })
			c4.advance(5000)
			box:defer(true)
			c4.advance(6000)
			box:answer(1) -- the contact's second read: keep-awake queues its wake
			env.ReceivedFromProxy(5001, "OFF", {})
			box:defer(false)
			box:answer()
			c4.advance(8000)
			local sent = puts(box)
			assert.same({ hdmiActive = true }, sent[1] and sent[1].json, "the wake went, alone")
			assert.same({ "passthrough", true }, { ex(box).mode, ex(box).hdmiActive })
		end)

		it("says AC6's line by the removed row's value while Director still keeps it (3.3)", function()
			for _, case in ipairs({ { value = "Power save", said = true },
				{ value = "Stop syncing and keep the picture", said = false } }) do
				local s = quiet(F.state.HSB2)
				local persist = {}
				for k, v in pairs(PAIRED) do persist[k] = v end
				persist.syncbox_rest_awake = nil
				-- The box awake at the update: the row's kept value alone decides (an old driver's
				-- row, no longer in driver.xml, still in Director's Properties).
				local env, c4 = load_box({ persist = persist,
					before_late = function(e) e.Properties["At Room Off"] = case.value end,
					box = { state = s, registrations = { [F.REGISTRATION_ID] = F.TOKEN } } })
				c4.advance(1000)
				assert.equal(case.said, fake.last_action(env) == "At Room Off: the box now stays awake and only stops "
					.. "syncing (#602)", case.value)
			end
		end)

		it("ends the put-back's fight hold at Director's own input selection, a Do-not-sync source included (8.2)",
			function()
			local env, c4, box = paired(nil, { bind = true })
			box:event("signal", { input = 2, status = "linked" })
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(15000)
			for _ = 1, 3 do
				assert.is_true(box:event("button_press"))
				c4.advance(8000)
			end
			assert.equal("input2", ex(box).hdmiSource, "the third move within a minute: held")
			set_property(env, "HDMI 1 Sync Mode", "Do not sync")
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_1_)
			c4.advance(15000)
			assert.equal("input1", ex(box).hdmiSource)
			assert.is_true(box:event("button_press"))
			c4.advance(15000)
			assert.equal("input1", ex(box).hdmiSource, "put back again: Control4's selection ended the hold")
		end)

		it("heals a stuck start by the re-seat alone when it can: no power save, no event (7.4 step 4, AD13)",
			function()
				local env, c4, box = woke_on_1("heals")
				env.ReceivedFromProxy(5001, "ON", {})
				env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2_)
				c4.advance(3000)
				-- #603: no period sets game's intensity any more: the box's own Intense
				-- (Intensity Changed); the record was spent at the first read (3.7).
				assert.same({ 1, 3, 4, 6 }, c4.events_fired, "the route's own events")
				local reseating = false
				for _ = 1, 30 do
					c4.advance(1000)
					reseating = reseating or env.Properties["Status"] == "Game, intense, brightness 100 % on Living Room TV; "
						.. "no picture on HDMI 2: re-seating the input"
				end
				assert.is_true(reseating, "Status while the re-seat runs (6.4)")
				assert.truthy(fake.last_action(env):find("^HDMI 2 was selected after the box woke on HDMI 1 and had no "
					.. "picture for 10 s: re%-seated the input %(via HDMI 3%); picture back after %d+ s$"),
					fake.last_action(env))
				assert.same({ 1, 3, 4, 6 }, c4.events_fired, "the input held for programming through the re-seat (7.5)")
				assert.same({ "game", true, "input2" }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiSource })
				for _, r in ipairs(puts(box)) do
					assert.is_not.equal("powersave", r.json.mode, "no power save")
				end
			end)

		it("Fix Sync Picture, the action and the programming command, runs the sequence once where it does not run "
			.. "by itself: Control4's start, kept by the plan stop, and the bridge keeps the area through the cure with "
			.. "no guard intent (7.6, 7.7, 8.4)", function()
			local env, c4, box = woke_on_1(true)
			set_property(env, "When Sync Ends By Itself", "Leave it")
			env.ReceivedFromProxy(5001, "ON", {})
			env.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2_)
			c4.advance(40000)
			assert.truthy(env.Properties["Status"]:find("no picture on HDMI 2 (no signal while syncing; Fix Sync Picture "
				.. "repairs it)", 1, true), env.Properties["Status"])
			for _, item in ipairs(env.SyncBoxSettingsList()) do
				assert.is_nil(item.value:find("^remedy:"), "no Sync Box Settings click for it any more")
			end
			local before = #puts(box)
			local kept_from = #keepings(c4)
			action(env, "Fix Sync Picture", {})
			assert.equal("Fix Sync Picture on HDMI 2: re-seating the input, then a short power save and wake if there is "
				.. "still no picture", fake.last_action(env))
			for _ = 1, 40 do c4.advance(1000) end
			local away, slept = false, false
			for i = before + 1, #puts(box) do
				if puts(box)[i].json.hdmiSource == "input3" then away = true end
				if puts(box)[i].json.mode == "powersave" then slept = true end
			end
			assert.is_true(away, "the re-seat first")
			assert.is_true(slept, "then the cure")
			local trues = 0
			for i = kept_from + 1, #keepings(c4) do
				if keepings(c4)[i] == "true" then trues = trues + 1 end
			end
			assert.truthy(trues >= 1, "keeping true for the cure's window, with no guard intent")
			assert.same({ "game", true, "input2" }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiSource })
			assert.truthy(fake.last_action(env):find("^Fix Sync Picture on HDMI 2: re%-seated the input %(via HDMI 3%), "
				.. "still no picture 10 s later, so put the box in power save for %d s and woke it on HDMI 2; picture "
				.. "back after %d+ s$"), fake.last_action(env))
			only_cure_sleeps(box)
			-- The programming command reaches the same handler: the box has its picture now, so the re-seat
			-- alone, and Last Action says the picture was there before too.
			before = #puts(box)
			env.ExecuteCommand("Fix Sync Picture", {})
			for _ = 1, 20 do c4.advance(1000) end
			assert.truthy(fake.last_action(env):find("^Fix Sync Picture on HDMI 2: re%-seated the input %(via HDMI 3%); "
				.. "picture there after %d+ s %(it was there before too%)$"), fake.last_action(env))
			for i = before + 1, #puts(box) do
				assert.is_not.equal("powersave", puts(box)[i].json.mode, "no cure when the re-seat finds the picture")
			end
			assert.same({ "game", true, "input2" }, { ex(box).mode, ex(box).syncActive, ex(box).hdmiSource })
		end)

		it("Fix Sync Picture says why it does not run, and runs one at a time (7.7)", function()
			local env = load_box()
			action(env, "Fix Sync Picture", {})
			assert.equal("Fix Sync Picture not done: the box is not paired; run Pair Sync Box first",
				fake.last_action(env))
			env.ExecuteCommand("Fix Sync Picture", {})
			assert.equal("Fix Sync Picture not done: the box is not paired; run Pair Sync Box first",
				fake.last_action(env))
			local env2, c4, box = woke_on_1(true)
			env2.ReceivedFromProxy(5001, "ON", {})
			env2.ReceivedFromProxy(5001, "SET_INPUT", VIDEO_2_)
			local away
			for _ = 1, 30 do
				c4.advance(1000)
				for _, r in ipairs(puts(box)) do
					if r.json.hdmiSource == "input3" then away = true end
				end
				if away then break end
			end
			assert.is_true(away, "the driver's own sequence runs")
			local n = #puts(box)
			action(env2, "Fix Sync Picture", {})
			assert.equal("Fix Sync Picture not done: the box is being repaired already (re-seating HDMI 2)",
				fake.last_action(env2))
			assert.equal(n, #puts(box), "nothing sent for it")
		end)
	end)

	describe("a dev build's syncbox/devhooks.lua (#547)", function()
		local FAKE = F.ADDRESS .. ":8443"
		local blocked

		before_each(function()
			blocked = package.preload["syncbox.devhooks"]
			package.preload["syncbox.devhooks"], package.loaded["syncbox.devhooks"] = nil, nil
		end)

		after_each(function()
			package.preload["syncbox.devhooks"], package.loaded["syncbox.devhooks"] = blocked, nil
			package.preload["common.build_kind"], package.loaded["common.build_kind"] = nil, nil
		end)

		-- The Lua fake box answers on 443 only (tests/helpers/fake_c4.lua); here
		-- a transfer to <its address>:8443 reaches it, and every URL the driver
		-- built is kept, as it built it, in the list returned.
		local function box_on_8443(c4)
			local urls, make = {}, c4.url
			c4.url = function(self)
				local t = make(self)
				for _, method in ipairs({ "Get", "Post", "Put", "Delete" }) do
					local start = t[method]
					t[method] = function(transfer, url, ...)
						urls[#urls + 1] = tostring(url)
						return start(transfer, (tostring(url):gsub("^(https://[%d%.]+):8443/", "%1/")), ...)
					end
				end
				return t
			end
			return urls
		end

		-- load_box with the box reached on 8443 from the start.
		local function start(opts)
			opts = opts or {}
			local env, c4 = fake.load_driver("hue_syncbox", {}, { device_id = BOX_DEVICE })
			name_device("Living Room Sync Box")
			for k, v in pairs(opts.persist or {}) do c4.persist[k] = v end
			local urls = box_on_8443(c4)
			local box_opts = opts.box or {}
			box_opts.state = box_opts.state or quiet(F.state.HSB2)
			local box = fake.syncbox(box_opts)
			env.OnDriverInit("DIT_STARTUP")
			env.OnDriverLateInit("DIT_STARTUP")
			return env, c4, box, urls
		end

		local function all_to(urls, prefix)
			assert.truthy(#urls > 0, "requests went out")
			for _, url in ipairs(urls) do
				assert.equal(prefix, url:sub(1, #prefix), url)
			end
		end

		it("pairs with the box at host:port typed under Address, and shows and stores it with the port", function()
			local env, c4, box, urls = start()
			pair(env, c4, box, FAKE)
			assert.equal("Paired with Hue Sync Box (8K) " .. SHORT .. " at " .. FAKE, fake.last_action(env))
			assert.equal(FAKE, env.Properties["Box Address"])
			assert.equal(FAKE, c4.persist.syncbox_address)
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			all_to(urls, "https://" .. FAKE .. "/api/v1")
			assert.truthy(#box:requests_of("GET", "") > 0, "the reads reach the box")
		end)

		it("reads the box at host:port again after a restart", function()
			local persist = {}
			for k, v in pairs(PAIRED) do persist[k] = v end
			persist.syncbox_address = FAKE
			local env, _, box, urls = start({ persist = persist,
				box = { registrations = { [F.REGISTRATION_ID] = F.TOKEN } } })
			assert.equal(FAKE, env.Properties["Box Address"])
			assert.equal("Online", env.Properties["Online"])
			all_to(urls, "https://" .. FAKE .. "/api/v1")
			assert.is_true(box.requests[#box.requests].keyed)
		end)

		it("writes the box's own port, 443, without it", function()
			local env, c4, box = start()
			pair(env, c4, box, F.ADDRESS .. ":443")
			assert.equal("Paired with Hue Sync Box (8K) " .. SHORT .. " at " .. F.ADDRESS, fake.last_action(env))
			assert.equal(F.ADDRESS, c4.persist.syncbox_address)
		end)

		it("refuses a port no URL can carry and a host a release build refuses, sending nothing", function()
			local env, _, box, urls = start()
			for _, typed in ipairs({ F.ADDRESS .. ":0", F.ADDRESS .. ":65536", F.ADDRESS .. ":08443",
				F.ADDRESS .. ":", "hsb.local:8443", "10.0.2.150/x:8443", "10.0.02.150:8443" }) do
				action(env, "Pair Sync Box", { Box = "address", Address = typed })
				assert.equal("Not paired: " .. typed .. " is not an IPv4 address (four numbers, as 10.0.2.150)",
					fake.last_action(env))
			end
			assert.same({}, urls)
			assert.same({}, box.requests)
		end)

		it("lists a box the search found on another SRV port at ip:port, and pairs from the Box list", function()
			local env, c4, box, urls = start()
			lan_answers(env, c4, F.BOX_ID, F.ADDRESS, 8443)
			action(env, "Pair Sync Box", {})
			c4.advance(20000)
			local list = fake.custom_select(env, "SyncBoxList")
			assert.same({ text = "Hue Sync Box (8K) " .. SHORT .. ", Living Room Sync Box, " .. FAKE,
				value = "box:" .. F.BOX_ID }, list[1])
			action(env, "Pair Sync Box", { Box = "box:" .. F.BOX_ID })
			c4.advance(2000)
			box:hold_button()
			c4.advance(2000)
			assert.equal("Paired with Hue Sync Box (8K) " .. SHORT .. " at " .. FAKE, fake.last_action(env))
			assert.equal(FAKE, c4.persist.syncbox_address)
			all_to(urls, "https://" .. FAKE .. "/api/v1")
		end)

		it("is not used by a release build that finds it (an earlier dev build's file), which says so once", function()
			package.preload["common.build_kind"] = function() return "release" end
			local env, _, box, urls = start()
			action(env, "Pair Sync Box", { Box = "address", Address = FAKE })
			assert.equal("Not paired: " .. FAKE .. " is not an IPv4 address (four numbers, as 10.0.2.150)",
				fake.last_action(env))
			assert.same({}, urls)
			assert.same({}, box.requests)
			local said = 0
			for _, line in ipairs(lines) do
				if line:find("found syncbox/devhooks.lua of an earlier dev build; not used", 1, true) then
					said = said + 1
				end
			end
			assert.equal(1, said)
		end)
	end)

	-- #547, docs/dev-loop.md: the bridge forwards the "syncbox" tree to the
	-- devices bound on its connection 2; the device reloads itself from it.
	describe("the dev loop's syncbox tree (#547)", function()
		local function with_apply_forwarded(stub, body)
			local devloop = require("common.devloop")
			local original = devloop.apply_forwarded
			devloop.apply_forwarded = stub
			local ok, err = pcall(body)
			devloop.apply_forwarded = original
			assert(ok, err)
		end

		it("hands a syncbox bundle to the dev loop, says the new version to the bridge, and ignores other trees",
			function()
				local env, c4 = paired(nil, { bind = true })
				local got = {}
				with_apply_forwarded(function(params)
					got[#got + 1] = params
					return true, "B7"
				end, function()
					env.ExecuteCommand("DEV_RELOAD", { tree = "light", version = "L1", bundle = "{}", mac = "x" })
					assert.same({}, got)
					c4.sent = {}
					env.ExecuteCommand("DEV_RELOAD", { tree = "syncbox", version = "B7", bundle = "{}", mac = "x" })
				end)
				assert.same({ { tree = "syncbox", version = "B7", bundle = "{}", mac = "x" } }, got)
				local logs = {}
				for _, m in ipairs(c4.sent) do
					if m.command == "HUE_LOG" then logs[#logs + 1] = m end
				end
				assert.equal(1, #logs)
				assert.equal(BRIDGE, logs[1].id)
				assert.equal("Hue Sync Box: syncbox reloaded to version B7", logs[1].params.line)
				assert.equal(F.BOX_ID, logs[1].params.rid)
			end)

		-- The reload sequence of common/devloop.lua, as tests/spec/drivers_spec.lua
		-- runs it for the bridge: OnDriverDestroyed, the driver's modules
		-- forgotten, driver.lua again, then both inits with DIT_UPDATING.
		it("comes back paired after a reload, reading the box at the poller's own pace", function()
			local env, c4, box = paired(nil, { bind = true })
			c4.advance(20000)
			local before = #box:requests_of("GET", "")
			c4.advance(20000)
			local pace = #box:requests_of("GET", "") - before
			assert.truthy(pace > 0)

			env.OnDriverDestroyed()
			for name in pairs(package.loaded) do
				if (name:match("^syncbox%.") or name:match("^common%.")) and name ~= "common.log"
					and name ~= "common.devloop" then
					package.loaded[name] = nil
				end
			end
			local chunk = assert(loadfile("src/hue_syncbox/driver.lua"))
			setfenv(chunk, env)
			chunk()
			env.OnDriverInit("DIT_UPDATING")
			env.OnDriverLateInit("DIT_UPDATING")
			assert.equal("Video, high, brightness 100 % on Living Room TV", env.Properties["Status"])
			assert.equal(F.BOX_ID, env.Properties["Box ID"])
			assert.equal("Online", env.Properties["Online"])
			c4.advance(20000)
			before = #box:requests_of("GET", "")
			c4.advance(20000)
			assert.equal(pace, #box:requests_of("GET", "") - before, "one poller: the old code's stopped")
		end)
	end)

	teardown(function()
		package.preload["syncbox.devhooks"] = nil
	end)
end)
