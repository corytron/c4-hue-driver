-- Minimal stand-in for the DriverWorks runtime. Implements only the C4 calls
-- the drivers actually make, and records them so specs can assert on them.
-- Add a method here when a driver starts using a new documented API.
--
-- The project model
-- -----------------
-- fake.project is one Control4 project shared by every runtime of a harness
-- run (several drivers loaded, then fake.pair):
--
--   fake.project.rooms[id]   = { name, floor_id, floor_name }
--   fake.project.devices[id] = { name, room_id, c4i, driver_name, proxy_id, proxy_binding }  -- a protocol driver
--                            | { name, room_id, c4i, driver_name, protocol_id }              -- its proxy device
--
-- `name` is the Composer display name; `driver_name` the driver's <name>,
-- which is what GetBoundConsumerDevices reports. Shapes of the lookups
-- (numeric roomId, nested GetProjectHierarchy with numeric types, no proxies
-- key for the bridge) follow the OS 3.4.2 hardware notes in the comments.
--
-- Reset rule: fake.install_c4 and fake.load_driver start a fresh project
-- (they already start fresh driver modules and routes) holding the default
-- room 7 "Living Room" on floor 3 "Main" and the new runtime's own device
-- (id C4:GetDeviceID(), room 7, name and proxy from src/<driver>/driver.xml).
-- fake.pair registers both drivers too, so load every driver first, then add
-- rooms or move devices, then pair. fake.reset_project() from a spec goes
-- back to the default room plus the loaded drivers' own devices.
--
-- C4:AddDevice registers the new device and, when the driver's xml declares
-- a <proxy>, its proxy device (ids 3001, 3002, ...; the callback still gets
-- (id, {}) as the specs expect). The protocol <-> proxy binding is implied
-- by the project rather than listed in c4.bindings (which specs count), and
-- GetBoundConsumerDevices(protocolId, 5001) answers from it [verified:
-- hardware, docs/edge-cases-control4.md section 0].
--
-- A driver.xml with more than one <proxy> (the Hue Sync Box's avswitch and
-- four uibutton proxies, contracts C1.1 of docs/hdmi-sync-contracts.md) gets
-- one proxy device per <proxy>, ids handed out in document order. The first
-- is the device's main proxy, exactly as a single proxy is: the protocol
-- record's proxy_id and proxy_binding name it, and it shares the device's
-- Composer name. The others are listed in the record's other_proxies, as
-- { id, binding } (binding: the element's proxybindingid), and are named
-- after their <proxy name="..."> [assumed: how Composer names the extra
-- proxies of a new device]. Every lookup above (bound devices, GetDevices'
-- proxies, delete, move) covers all of them.
--
-- C4:Bind and C4:Unbind deliver OnBindingChanged(binding, class, bound,
-- otherId, otherBinding) to both drivers when both ends of the binding are
-- loaded drivers (after fake.pair), provider first; otherwise nothing fires
-- and the spec calls OnBindingChanged itself, as single-driver specs do.
-- fake.pair's own Bind runs before the pair is routed and stays silent, like
-- a binding that already existed at project load.
--
-- fake.delete_device(id) is Composer's Delete: the driver's
-- OnDriverRemovedFromProject(), then OnDriverDestroyed("DIT_LOADED") with
-- its timers killed [verified: API 22/_26, 22/_24], its queued SendToDevice
-- messages delivered, then every binding of the device removed with
-- OnBindingChanged(..., false, ...) to the other side [assumed: that Director
-- notifies on delete], then the device and its proxy leave the project.

local json = require("dkjson")

local fake = {}

-- Project constants: the location ids and names of the default tree
-- [assumed]; the location types GetProjectHierarchy reports are the
-- controller's numbers [verified: hardware OS 3.4.2].
local SITE_ID, SITE_NAME = 1, "Home"
local BUILDING_ID, BUILDING_NAME = 2, "House"
local DEFAULT_FLOOR_ID, DEFAULT_FLOOR_NAME = 3, "Main"
local DEFAULT_ROOM_ID, DEFAULT_ROOM_NAME = 7, "Living Room"
local FIRST_PROXY_ID = 3001
local ROOM_C4I = "roomdevice.c4i"   -- [verified: common lib lib.lua HideProxyInAllRooms; hardware]
fake.location_types = { site = 2, building = 3, floor = 4, room = 8 }

-- Driver xml, read once per driver directory under src/; nil when absent.
local xml_cache = {}
local function driver_xml(driver)
	if xml_cache[driver] == nil then
		local file = io.open("src/" .. driver .. "/driver.xml")
		xml_cache[driver] = file and file:read("*a") or false
		if file then file:close() end
	end
	return xml_cache[driver] or nil
end

-- A spec's own driver.xml text for a made-up driver name (the fake's own
-- spec tests multi-proxy parsing this way); nil forgets it.
function fake.set_driver_xml(driver, xml)
	xml_cache[driver] = xml
end

-- Every <proxy> of a driver.xml in document order, as { proxy (the element's
-- text), binding (its proxybindingid, or nil), name (its name attribute, or
-- nil) }: "<proxy>" or "<proxy attr=...>", never the enclosing "<proxies>".
local function xml_proxies(xml)
	local out = {}
	local pos = 1
	while true do
		local s, e, attrs = xml:find("<proxy([^>]*)>", pos)
		if not s then break end
		pos = e + 1
		if attrs == "" or attrs:match("^%s") then
			local text, close = xml:match("^(.-)()</proxy>", pos)
			if text then
				out[#out + 1] = { proxy = text:match("^%s*(.-)%s*$"),
					binding = tonumber(attrs:match('proxybindingid="(%d+)"')), name = attrs:match('%sname="([^"]*)"') }
				pos = close
			end
		end
	end
	return out
end

-- What Composer would take from a driver file: its display name and the
-- proxies it declares, if any (the first is its main proxy: proxy and
-- proxy_binding; all of them in proxies, as { c4i, binding, name }). Unknown
-- drivers get their base name, no proxy.
local function driver_info(file)
	local base = tostring(file):gsub("%.c4[iz]$", "")
	local xml = driver_xml(base)
	if not xml then
		return { name = base, proxies = {} }
	end
	-- A combo driver's proxy names the driver itself (hue_bridge) and is no
	-- separate device: the bridge lists without a proxies key [verified: hardware].
	local proxies = {}
	for i, p in ipairs(xml_proxies(xml)) do
		if p.proxy ~= base then
			proxies[#proxies + 1] = { c4i = p.proxy .. ".c4i", binding = p.binding or (5000 + i), name = p.name }
		end
	end
	local main = proxies[1]
	return {
		name = xml:match("<name>(.-)</name>") or base,
		proxy = main and main.c4i or nil,
		proxy_binding = main and main.binding or 5001,
		proxies = proxies,
	}
end

-- A protocol device record's proxies, the main one first, as { id, binding }
-- (see the file header); none for a proxy's record or a driver without one.
local function proxies_of(rec)
	local list = {}
	if rec.proxy_id then
		list[1] = { id = rec.proxy_id, binding = rec.proxy_binding }
	end
	for _, p in ipairs(rec.other_proxies or {}) do
		list[#list + 1] = p
	end
	return list
end

-- A device and its proxy share the Composer name AddDevice gave them, and
-- both remember the driver's <name> (driver_name), which is what
-- GetBoundConsumerDevices reports [verified: hardware]. A further proxy is
-- named after its <proxy name="..."> (see the file header).
local function add_device_entry(id, file, name, room_id)
	local info = driver_info(file)
	local rec = { name = name or info.name, room_id = room_id, c4i = file, driver_name = info.name }
	fake.project.devices[id] = rec
	for i, p in ipairs(info.proxies) do
		local pid = fake.project.next_proxy_id
		fake.project.next_proxy_id = pid + 1
		if i == 1 then
			rec.proxy_id, rec.proxy_binding = pid, p.binding
		else
			rec.other_proxies = rec.other_proxies or {}
			rec.other_proxies[#rec.other_proxies + 1] = { id = pid, binding = p.binding }
		end
		fake.project.devices[pid] = { name = (i > 1 and p.name) or rec.name, room_id = room_id, c4i = p.c4i,
			protocol_id = id, driver_name = info.name }
	end
	return rec
end

-- The protocol device behind an id that may name its proxy.
local function protocol_id_of(id)
	local rec = fake.project.devices[id]
	return rec and rec.protocol_id or id
end

local function remove_device_entry(id)
	id = protocol_id_of(id)
	local rec = fake.project.devices[id]
	if not rec then return nil end
	fake.project.devices[id] = nil
	for _, p in ipairs(proxies_of(rec)) do fake.project.devices[p.id] = nil end
	return rec, id
end

-- The name the bound-device lookups report: the driver's <name>, not the
-- Composer display name [verified: hardware]; "Device N" when unknown.
local function bound_name(id)
	local rec = fake.project.devices[id]
	return rec and rec.driver_name or ("Device " .. tostring(id))
end

-- "22,34,56" (the documented filter shape [verified: API 22/_9]) -> set.
-- A table raises, as on the controller [verified: hardware].
local function csv_set(value, what, numeric)
	assert(type(value) ~= "table", what .. " should be a string")
	local set = {}
	for item in tostring(value):gmatch("[^,%s]+") do
		set[numeric and tonumber(item) or item] = true
	end
	return set
end

-- The fake Hue Sync Box (#534, a state machine since #547) ---------------------
--
-- tests/helpers/fake_syncbox.lua holds the box, its handle API (the header
-- there), its rules, events and faults. A box answers the C4:url transfers to
-- its address; transfers to any other address join c4.transfers as before.
-- The decoy rule (new_transfer, below) runs first, for every address.
--
--   local h = fake.syncbox(opts)   -- see fake_syncbox.lua
--
-- The box runs on the clock of the runtime current when it is made (the last
-- fake.install_c4 or fake.load_driver). Boxes belong to the harness run:
-- those two forget them, so make a box after the last of those (as with
-- rooms, see the file header). A second box at an address replaces the first.

local syncbox = require("helpers.fake_syncbox")
local run_c4    -- the runtime of the current harness run (begin_run)

function fake.syncbox(opts)
	return syncbox.new(opts, run_c4)
end

-- fake.set_url_transport(fn): every C4:url transfer started after it goes to
-- fn(t, c4) instead of the fake's own handling (the decoy rule, the fake
-- boxes and c4.transfers), for the end-to-end harness's real transport
-- (tests/helpers/real_url.lua, docs/fakebox-design.md §6). t is the transfer
-- as new_transfer below makes it: t.method, t.url, t.data, t.headers and
-- t.options (SetOption/SetOptions), its callbacks in t.callbacks, and the
-- spec-side drivers respond_headers()/chunk()/done()/respond() that deliver
-- OnHeaders/OnBody/OnBodyChunk/OnDone as Director does; c4 is the runtime that
-- started it (its clock and timers). fn may answer at once or later. nil
-- restores the fake's own handling. It is kept across harness runs
-- (fake.install_c4 and fake.load_driver leave it as it is), so whoever sets
-- it clears it.
local url_transport

function fake.set_url_transport(fn)
	assert(fn == nil or type(fn) == "function", "fake.set_url_transport: a function or nil")
	url_transport = fn
end

-- A C4LuaUrl look-alike: records the request, and lets a spec drive the
-- response through respond_headers()/chunk()/done(), or respond() for the
-- common one-shot case, or redirect() for a 3xx.
--
-- A true returned from OnHeaders or OnBodyChunk aborts the transfer [SDK
-- 35_url/_9-OnHeaders, 35_url/_7-OnBodyChunk]: `aborted` and `cancelled`
-- are set and later chunks are not delivered (a spec clears `cancelled` to
-- model a transfer that keeps calling back, stream.lua's rule 2). With the
-- low-level respond_headers()/chunk() the spec ends an aborted transfer
-- itself (done(-1)); respond() and redirect() end it with errCode -1, as
-- Director does for an aborted transfer [SDK 35_url/_8-OnDone], and deliver
-- no body after an aborting OnHeaders.
local function new_transfer(c4)
	local t = {
		options = {},
		callbacks = {},
		cancelled = false,
		aborted = false,
		started = false,
	}

	local function setter(name)
		return function(self, fn)
			self.callbacks[name] = fn
			return self
		end
	end
	t.OnDone = setter("done")
	t.OnHeaders = setter("headers")
	t.OnBody = setter("body")
	t.OnBodyChunk = setter("chunk")

	function t:SetOption(name, value)
		self.options[name] = value
		return self
	end

	function t:SetOptions(opts)
		for k, v in pairs(opts) do
			self.options[k] = v
		end
		return self
	end

	local function start(self, method, url, data, headers)
		assert(not self.started, "transfer already started")
		self.started = true
		self.method, self.url, self.data, self.headers = method, url, data, headers or {}
		-- The end-to-end harness's transport takes every transfer (above).
		if url_transport then
			url_transport(self, c4)
			return self
		end
		-- The TLS self-check's decoy bundle (bridge/tlscheck.lua): the
		-- controller honours ssl_cabundle (verified on OS 3.4.2), so the
		-- request fails certificate verification at once (curl 60) and is
		-- kept apart from c4.transfers, which specs answer by position. A
		-- spec models an OS that ignores the bundle with
		-- c4.tls_ignores_cabundle = true: the request then joins
		-- c4.transfers like any other and the spec answers it.
		if tostring(self.options.ssl_cabundle or ""):find("decoy", 1, true) and not c4.tls_ignores_cabundle then
			table.insert(c4.decoy_transfers, self)
			self:done(60, "SSL peer certificate or SSH remote key was not OK")
			return self
		end
		-- A fake sync box's address: the box answers (fake.syncbox, above).
		if syncbox.route(c4, self) then
			return self
		end
		table.insert(c4.transfers, self)
		return self
	end
	function t:Get(url, headers) return start(self, "GET", url, nil, headers) end
	function t:Post(url, data, headers) return start(self, "POST", url, data, headers) end
	function t:Put(url, data, headers) return start(self, "PUT", url, data, headers) end
	function t:Delete(url, headers) return start(self, "DELETE", url, nil, headers) end
	function t:Custom(url, method, data, headers) return start(self, method, url, data, headers) end

	function t:Cancel()
		self.cancelled = true
		return self
	end

	function t:TicketId()
		return self.started and 1 or 0
	end

	-- Spec-side drivers of the response.
	t.responses = {}

	function t:respond_headers(code, headers)
		local response = { code = code, headers = headers or {} }
		table.insert(self.responses, response)
		if self.callbacks.headers then
			local abort = self.callbacks.headers(self, response)
			if abort then self.cancelled, self.aborted = true, true end
		end
		return response
	end

	function t:chunk(data)
		assert(#self.responses > 0, "respond_headers() before chunk()")
		if self.callbacks.chunk and not self.cancelled then
			local abort = self.callbacks.chunk(self, self.responses[#self.responses], data)
			if abort then self.cancelled, self.aborted = true, true end
		end
	end

	function t:done(err_code, err_msg)
		if self.callbacks.done then
			self.callbacks.done(self, self.responses, err_code or 0, err_msg)
		end
	end

	-- Complete the transfer with one response. Mirrors the controller: with no
	-- OnBodyChunk callback the body is aggregated into response.body. An
	-- aborted transfer (see above) gets no body after its headers and ends
	-- with errCode -1.
	function t:respond(code, body, headers)
		local response = self:respond_headers(code, headers)
		if self.aborted then
			return self:done(-1, nil)
		end
		if self.callbacks.chunk then
			self:chunk(body or "")
		else
			response.body = body or ""
			if self.callbacks.body then
				self.callbacks.body(self, response)
			end
		end
		self:done(self.aborted and -1 or 0, nil)
	end

	-- A redirect: a 3xx response (302 by default) with a Location header.
	-- C4:url follows it by itself, OnHeaders running once per response [SDK
	-- 35_url/_9-OnHeaders], so the spec answers the followed request with
	-- respond() on the same transfer and OnDone gets both responses. When
	-- OnHeaders aborts on the 3xx, the transfer ends at once with errCode -1.
	function t:redirect(code, location)
		self:respond_headers(code or 302, { Location = location })
		if self.aborted then
			self:done(-1, nil)
		end
	end

	return t
end

-- The loaded runtimes of this harness run (fake.load_driver / install_c4
-- start a new list, fake.pair adds both drivers), and lookups over them.
local envs = {}

local function add_env(env)
	for _, e in ipairs(envs) do
		if e == env then return end
	end
	table.insert(envs, env)
end

-- The loaded driver whose device id this is, or nil (deleted drivers never match).
local function env_for(id)
	for _, env in ipairs(envs) do
		if env.C4.device_id == id and not env.C4.removed then return env end
	end
	return nil
end

-- Forward declared: runs fn with env's globals in place (defined below).
local as

local function deliver_binding_changed(env, binding, class, bound, other_id, other_binding)
	if env and type(env.OnBindingChanged) == "function" then
		as(env, env.OnBindingChanged, binding, class, bound, other_id, other_binding)
	end
end

-- Both sides hear about a binding only when both are loaded drivers.
local function notify_binding(b, bound)
	local provider, consumer = env_for(b.provider), env_for(b.consumer)
	if not (provider and consumer) then return end
	deliver_binding_changed(provider, b.provider_binding, b.class, bound, b.consumer, b.consumer_binding)
	deliver_binding_changed(consumer, b.consumer_binding, b.class, bound, b.provider, b.provider_binding)
end

local function new_c4(env)
	local c4 = {
		calls = {},
		config_info = { version = "1" },
		transfers = {},
		decoy_transfers = {},   -- TLS self-check requests failed by the fake (see new_transfer)
		tls_ignores_cabundle = false,
		timers = {},
		persist = {},
		property_lists = {},
		property_attribs = {},  -- name → 1 hidden, 0 shown (SetPropertyAttribs)
	}

	local function record(name, ...)
		table.insert(c4.calls, { name = name, args = { ... } })
	end

	function c4:UpdateProperty(name, value)
		record("UpdateProperty", name, value)
		env.Properties[name] = value
	end

	-- C4:UpdatePropertyList(name, "a,b,c", value): the drop-down of a
	-- DYNAMIC_LIST property (kept in c4.property_lists) and what its row shows.
	-- C4:SetPropertyAttribs(name, 1) hides a property row, 0 shows it.
	function c4:SetPropertyAttribs(name, attribs)
		record("SetPropertyAttribs", name, attribs)
		c4.property_attribs[name] = attribs
	end

	-- C4:AllowExecute(bool): whether Composer's Lua command window may run
	-- code [verified: API 22_miscellaneous/_2-AllowExecute.md; FUND
	-- 6_Understanding .c4z Drivers/_3-C4ALLOWEXECUTE.md: false by default].
	-- c4.allow_execute keeps the last value set, nil while never set (#492 I-5).
	function c4:AllowExecute(allow)
		record("AllowExecute", allow)
		c4.allow_execute = allow
	end

	function c4:UpdatePropertyList(name, list, value)
		record("UpdatePropertyList", name, list, value)
		c4.property_lists[name] = list
		env.Properties[name] = value
	end

	function c4:GetDriverConfigInfo(tag)
		record("GetDriverConfigInfo", tag)
		return c4.config_info[tag]
	end

	function c4:SendToProxy(binding, command, params)
		record("SendToProxy", binding, command, params)
	end

	-- C4:SendUIRequest(id, request, params) returns the receiver's XML answer
	-- [verified: API 22_miscellaneous/_36-SendUIRequest.md]. A spec scripts it
	-- with c4.ui_answers[request] = "<xml>" (or a function(id, params) that
	-- returns one, or raises); unscripted, nil (docs/turn-on-design.md D19).
	c4.ui_answers = {}
	function c4:SendUIRequest(id, request, params)
		record("SendUIRequest", id, request, params)
		local answer = c4.ui_answers[request]
		if type(answer) == "function" then
			return answer(id, params)
		end
		return answer
	end

	-- C4:GetDeviceVariable(id, variable) reads another device's variable
	-- [verified: API 36_variable/_5-GetDeviceVariable.md]. A spec sets
	-- c4.device_variables[id][variable] = value; unset, nil.
	c4.device_variables = {}
	function c4:GetDeviceVariable(id, variable)
		record("GetDeviceVariable", id, variable)
		local vars = c4.device_variables[id] or c4.device_variables[tonumber(id) or id]
		local value = vars and vars[variable] or nil
		if value == nil then
			-- A room's variables (fake.room_variables, below).
			local room = fake.room_variables(tonumber(id))
			local var = room and room[tonumber(variable)]
			value = var and var.value or nil
		end
		return value
	end

	-- Another device's variables as a table [verified: API
	-- 22_miscellaneous/_12-GetDeviceVariables]: keyed by the variable id as
	-- text, each entry with its name and value [verified: Snap One's
	-- drivers-common-public global/handlers.lua reads the name so]. A room
	-- answers from the project (fake.room_variables); another device from
	-- c4.device_variables, without names; nil for a device with neither
	-- [assumed]. A spec replaces c4.GetDeviceVariables to model a controller
	-- that answers otherwise.
	function c4:GetDeviceVariables(id)
		record("GetDeviceVariables", id)
		local room = fake.room_variables(tonumber(id))
		if room then
			local out = {}
			for var, entry in pairs(room) do
				out[tostring(var)] = { name = entry.name, value = entry.value }
			end
			return out
		end
		local vars = c4.device_variables[id] or c4.device_variables[tonumber(id) or id]
		if not vars then return nil end
		local out = {}
		for var, value in pairs(vars) do out[tostring(var)] = { value = value } end
		return out
	end

	-- Variable listeners [verified: API 36_variable/_10
	-- RegisterVariableListener, _11 UnregisterVariableListener, _10.5
	-- UnregisterAllVariableListeners, _9 OnWatchedVariableChanged]:
	-- c4.variable_listeners[device][variable] = true. Registering a variable
	-- that does not exist raises ("This API will fail if the variable does not
	-- exist"); one that exists calls the driver's OnWatchedVariableChanged(
	-- device, variable, value) at once, inside the call, with the value as
	-- text (the SDK: "called immediately after the listener is successfully
	-- set"; [assumed] that it runs before RegisterVariableListener returns).
	-- A room's variable exists while the room and the variable are in the
	-- project (fake.room_variables); another device's while
	-- c4.device_variables holds it. Unregistering one never registered only
	-- records the call [assumed: the SDK says it "will not work"].
	-- fake.room_variable(room, id, value) changes a room's variable and calls
	-- OnWatchedVariableChanged in every loaded driver listening to it.
	c4.variable_listeners = {}

	local function variable_now(device, variable)
		local room = fake.room_variables(device)
		if room then
			local var = room[variable]
			if var then return true, var.value end
			return false
		end
		local vars = c4.device_variables[device]
		if vars and vars[variable] ~= nil then return true, vars[variable] end
		return false
	end

	function c4:RegisterVariableListener(device, variable)
		record("RegisterVariableListener", device, variable)
		device, variable = tonumber(device), tonumber(variable)
		local exists, value = variable_now(device, variable)
		if not exists then
			error(string.format("C4:RegisterVariableListener: device %s has no variable %s", tostring(device),
				tostring(variable)), 2)
		end
		c4.variable_listeners[device] = c4.variable_listeners[device] or {}
		c4.variable_listeners[device][variable] = true
		if type(env.OnWatchedVariableChanged) == "function" then
			as(env, env.OnWatchedVariableChanged, device, variable, tostring(value == nil and "" or value))
		end
	end

	function c4:UnregisterVariableListener(device, variable)
		record("UnregisterVariableListener", device, variable)
		local listening = c4.variable_listeners[tonumber(device)]
		if listening then listening[tonumber(variable)] = nil end
	end

	function c4:UnregisterAllVariableListeners()
		record("UnregisterAllVariableListeners")
		c4.variable_listeners = {}
	end

	-- Whether this driver listens to that variable now.
	function c4.listens(device, variable)
		local listening = c4.variable_listeners[tonumber(device)]
		return listening ~= nil and listening[tonumber(variable)] == true
	end

	function c4:url()
		return new_transfer(c4)
	end

	-- A timer remembers when it was armed and when it falls due on the fake
	-- clock (c4.now_ms), for c4.advance; fire_timers ignores both.
	function c4:SetTimer(delay_ms, callback, repeating)
		assert(delay_ms > 0, "timer delay must be > 0")
		local timer = { delay = delay_ms, callback = callback, repeating = repeating or false, active = true,
			armed_at = c4.now_ms, due = c4.now_ms + delay_ms }
		function timer:Cancel()
			self.active = false
		end
		table.insert(c4.timers, timer)
		record("SetTimer", delay_ms, repeating or false)
		return timer
	end

	-- The encrypted flag, when it is passed at all, must be a boolean: on the
	-- controller C4:PersistGetValue(name, nil) with an explicit nil raises
	-- [verified: house, build 682, 2026-11-17, #547]; the same rule is
	-- applied to PersistSetValue's third argument [assumed]. Leaving the
	-- argument out (select('#', ...) == 0) is fine, as the bridge calls them.
	local function check_encrypted(fn, ...)
		if select("#", ...) > 0 and type((...)) ~= "boolean" then
			error(fn .. ": the encrypted argument should be a boolean, got " .. type((...)), 3)
		end
		return (...)
	end

	function c4:PersistSetValue(name, value, ...)
		local encrypted = check_encrypted("PersistSetValue", ...)
		record("PersistSetValue", name, value, encrypted or false)
		c4.persist[name] = value
	end

	function c4:PersistGetValue(name, ...)
		local encrypted = check_encrypted("PersistGetValue", ...)
		record("PersistGetValue", name, encrypted or false)
		return c4.persist[name]
	end

	-- Director's version table [SDK 5_director_command/_2-GetVersionInfo];
	-- a spec sets c4.director_version, or nil for a controller that answers
	-- nothing.
	c4.director_version = "3.4.2.746094"
	function c4:GetVersionInfo()
		record("GetVersionInfo")
		if c4.director_version == nil then
			return nil
		end
		return { version = c4.director_version }
	end

	function c4:PersistDeleteValue(name)
		record("PersistDeleteValue", name)
		c4.persist[name] = nil
	end

	-- Project properties [verified: API 24_properties/_2-GetProjectProperty,
	-- OS 3.0.0]: the value a spec put in c4.project_properties under the
	-- name asked for (exactly as asked: "Latitude" and "latitude" are two
	-- names here), nil for one never set. What Director answers for an unset
	-- location, and the values' form, are not documented [assumed: decimal
	-- degrees as text, north and east positive]; no driver reads it since
	-- #603 removed the Sync Box's periods, but the runtime has it.
	-- Placeholders only: never a house's own location.
	c4.project_properties = {}
	function c4:GetProjectProperty(name)
		record("GetProjectProperty", name)
		return c4.project_properties[name]
	end

	-- File API: one name -> contents table per alias directory, with the
	-- File API's current directory selectable through FileSetDir, as on the
	-- controller. c4.files is the SANDBOX directory for convenience. Handles
	-- mirror the controller: FileOpen positions at end-of-file.
	c4.sandbox_dir = "/control4/drivers/lua/sandbox/15"
	c4.dirs = { SANDBOX = {}, C4Z = {} }
	c4.files = c4.dirs.SANDBOX
	c4.cwd = "SANDBOX"
	c4.handles = {}

	local function cwd() return c4.dirs[c4.cwd] end

	-- Millisecond clock; specs advance c4.now_ms to simulate elapsed time.
	c4.now_ms = 1000000
	function c4:GetTime() return c4.now_ms end

	c4.driver_file = "hue_bridge.c4z"   -- fake.load_driver sets the real one
	function c4:GetSandboxDir() return c4.sandbox_dir end
	function c4:GetC4zDir() return "/opt/control4/var/drivers/c4z" end
	function c4:GetDriverFileName() return c4.driver_file end

	-- Devices, bindings and inter-driver messages. Bindings live in a table
	-- that fake.pair() shares between two loaded drivers; SendToDevice queues
	-- into an outbox that fake.pump() delivers (Director delivers
	-- asynchronously too).
	c4.device_id = 15
	c4.room_id = 7      -- the room this driver is registered in when the project does not say
	c4.next_device_id = 2001
	c4.added = {}       -- { id, driver, room, name } per AddDevice
	c4.bindings = {}    -- { provider, provider_binding, consumer, consumer_binding, class }
	c4.sent = {}        -- every SendToDevice { id, command, params }
	c4.outbox = {}      -- not yet delivered by fake.pump()
	c4.renamed = {}     -- every RenameDevice { id, name }

	function c4:GetDeviceID() return c4.device_id end

	-- The room containing this driver [verified: API 22/_33].
	function c4:RoomGetId()
		local rec = fake.project.devices[c4.device_id]
		return rec and rec.room_id or c4.room_id
	end

	-- C4:AddDevice(driver [, room [, name]], callback) [verified: API 9/_0.1];
	-- the callback gets the new device id at once (Director calls it later;
	-- specs see no difference). The room defaults to the caller's and must
	-- exist in the project; the device and its proxy are registered there.
	function c4:AddDevice(driver, a, b, cb)
		local room, name, callback
		if type(a) == "function" then
			callback = a
		elseif type(b) == "function" then
			room, callback = a, b
		else
			room, name, callback = a, b, cb
		end
		local room_id = room or c4:RoomGetId()
		assert(fake.project.rooms[room_id],
			"C4:AddDevice: unknown room " .. tostring(room_id) .. "; fake.add_room() it first")
		local id = c4.next_device_id
		c4.next_device_id = id + 1
		table.insert(c4.added, { id = id, driver = driver, room = room, name = name })
		record("AddDevice", driver, room, name)
		remove_device_entry(id)
		add_device_entry(id, driver, name, room_id)
		callback(id, {})
	end

	-- [verified: API 9/_1]; OnBindingChanged(true) to both sides when both are loaded drivers.
	function c4:Bind(provider, provider_binding, consumer, consumer_binding, class)
		record("Bind", provider, provider_binding, consumer, consumer_binding, class)
		local b = { provider = provider, provider_binding = provider_binding,
			consumer = consumer, consumer_binding = consumer_binding, class = class }
		table.insert(c4.bindings, b)
		notify_binding(b, true)
	end

	-- [verified: API 9/_19]; the mirror of Bind: removes the consumer's binding
	-- and delivers OnBindingChanged(false) to both sides when both are loaded.
	function c4:Unbind(consumer, consumer_binding)
		record("Unbind", consumer, consumer_binding)
		local removed = {}
		for i = #c4.bindings, 1, -1 do
			local b = c4.bindings[i]
			if b.consumer == consumer and b.consumer_binding == consumer_binding then
				table.remove(c4.bindings, i)
				table.insert(removed, 1, b)
			end
		end
		for _, b in ipairs(removed) do
			notify_binding(b, false)
		end
	end

	-- Returns deviceId -> driver <name>, or nil when nothing is bound
	-- [verified: API 32/_3; hardware for the name]. A protocol driver's proxy
	-- binding answers from the project.
	function c4:GetBoundConsumerDevices(device, binding)
		local out, any = {}, false
		for _, b in ipairs(c4.bindings) do
			if b.provider == device and b.provider_binding == binding then
				out[b.consumer] = bound_name(b.consumer)
				any = true
			end
		end
		local rec = fake.project.devices[device]
		for _, p in ipairs(rec and proxies_of(rec) or {}) do
			if binding == p.binding then
				out[p.id] = bound_name(p.id)
				any = true
			end
		end
		return any and out or nil
	end

	-- [verified: API 32/_4]; a proxy's protocol driver answers from the
	-- project [assumed: the binding reads the same way from the proxy side].
	function c4:GetBoundProviderDevice(device, binding)
		for _, b in ipairs(c4.bindings) do
			if b.consumer == device and b.consumer_binding == binding then
				return b.provider
			end
		end
		local rec = fake.project.devices[device]
		if rec and rec.protocol_id then
			local protocol = fake.project.devices[rec.protocol_id]
			-- A further proxy answers on its own binding, the main one on the
			-- main binding (see the file header).
			local own
			for _, p in ipairs(protocol and protocol.other_proxies or {}) do
				if p.id == device then own = p.binding end
			end
			if protocol and binding == (own or protocol.proxy_binding) then
				return rec.protocol_id
			end
		end
		return nil
	end

	-- [verified: API 22/_32]; renames just the id named (a proxy rename leaves
	-- the protocol driver's own name alone [assumed]).
	function c4:RenameDevice(id, name)
		record("RenameDevice", id, name)
		table.insert(c4.renamed, { id = id, name = name })
		local rec = fake.project.devices[id]
		if rec then rec.name = name end
	end

	-- The Composer name of a device (protocol or proxy id), this one when no
	-- id is given [verified: API 32/_6; hardware]; nil for an unknown id [assumed].
	function c4:GetDeviceDisplayName(id)
		record("GetDeviceDisplayName", id)
		local rec = fake.project.devices[id or c4.device_id]
		return rec and rec.name or nil
	end

	-- The GetDevices entry for a device [verified: API 22/_9 examples 1-3;
	-- hardware: roomId is a number and a driver without proxies has no
	-- proxies key]. Rooms are devices of roomdevice.c4i [assumed].
	local function device_info(rec)
		local room = fake.project.rooms[rec.room_id]
		local out = { deviceName = rec.name, roomId = rec.room_id, roomName = room and room.name or "",
			driverFileName = rec.c4i }
		for _, p in ipairs(proxies_of(rec)) do
			local proxy = fake.project.devices[p.id]
			out.proxies = out.proxies or {}
			out.proxies[p.id] = { driverFileName = proxy.c4i, deviceName = proxy.name }
		end
		if rec.protocol_id then
			local protocol = fake.project.devices[rec.protocol_id]
			out.protocol = { [rec.protocol_id] = { driverFileName = protocol.c4i, deviceName = protocol.name } }
		end
		return out
	end

	local function room_info(id, room)
		return { deviceName = room.name, roomId = id, roomName = room.name, driverFileName = ROOM_C4I }
	end

	-- A location filter names rooms, floors, the building or the site.
	local function in_locations(room_id, locations)
		local room = fake.project.rooms[room_id]
		return locations[room_id] or (room and locations[room.floor_id]) or locations[BUILDING_ID] or locations[SITE_ID]
			or false
	end

	-- C4:GetDevices(tFilter, locationFilter) [verified: API 22/_9; hardware]:
	-- tFilter is nil, {}, { DeviceIds = "22,34" } (proxy or device ids) or
	-- { C4iNames = "a.c4i,b.c4z" }; locationFilter a comma list of location ids.
	function c4:GetDevices(filter, location_filter)
		record("GetDevices", filter, location_filter)
		assert(filter == nil or type(filter) == "table", "C4:GetDevices: tFilter should be a table")
		local ids, names
		for key, value in pairs(filter or {}) do
			if key == "DeviceIds" then
				ids = csv_set(value, "DeviceIds", true)
			elseif key == "C4iNames" then
				names = csv_set(value, "C4iNames")
			else
				error("C4:GetDevices: unknown filter key " .. tostring(key) .. " (DeviceIds or C4iNames) [API 22/_9]")
			end
		end
		local locations = location_filter and csv_set(location_filter, "locationFilter", true)
		local function wanted(id, c4i, room_id)
			if ids and not ids[id] then return false end
			if names and not names[c4i] then return false end
			if locations and not in_locations(room_id, locations) then return false end
			return true
		end
		local out = {}
		for id, rec in pairs(fake.project.devices) do
			if wanted(id, rec.c4i, rec.room_id) then out[id] = device_info(rec) end
		end
		for id, room in pairs(fake.project.rooms) do
			if wanted(id, ROOM_C4I, id) then out[id] = room_info(id, room) end
		end
		return out
	end

	-- id -> name of the devices using that driver file [verified: API 25/_4
	-- documents "a table of device ids"; the common lib reads it as id -> name
	-- and lists rooms with "roomdevice.c4i", as the hardware does]. Empty
	-- table when none [assumed].
	function c4:GetDevicesByC4iName(c4i)
		record("GetDevicesByC4iName", c4i)
		local out = {}
		if c4i == ROOM_C4I then
			for id, room in pairs(fake.project.rooms) do out[id] = room.name end
		else
			for id, rec in pairs(fake.project.devices) do
				if rec.c4i == c4i then out[id] = rec.name end
			end
		end
		return out
	end

	-- The project tree, nested: { [siteId] = { name, type = 2, [buildingId] =
	-- { name, type = 3, [floorId] = { name, type = 4, [roomId] = { name,
	-- type = 8 } } } } }; children are the numeric keys of a node and rooms
	-- have none [verified: hardware OS 3.4.2; API 22/_15]. With `location`,
	-- that node under its own id [assumed from the doc's "including itself"].
	function c4:GetProjectHierarchy(location)
		record("GetProjectHierarchy", location)
		local types = fake.location_types
		local nodes = {}   -- id -> node, for the location lookup
		local site = { name = SITE_NAME, type = types.site }
		local building = { name = BUILDING_NAME, type = types.building }
		site[BUILDING_ID] = building
		nodes[SITE_ID], nodes[BUILDING_ID] = site, building
		for id, room in pairs(fake.project.rooms) do
			local floor = nodes[room.floor_id]
			if not floor then
				floor = { name = room.floor_name, type = types.floor }
				nodes[room.floor_id] = floor
				building[room.floor_id] = floor
			end
			local node = { name = room.name, type = types.room }
			nodes[id] = node
			floor[id] = node
		end
		if location == nil then return { [SITE_ID] = site } end
		local id = tonumber(location)
		return nodes[id] and { [id] = nodes[id] } or {}
	end

	-- allowEmptyValues and logCommand are optional (API 32/_19); logCommand
	-- is nil when the caller left it out (Director then logs the message).
	function c4:SendToDevice(id, command, params, allow_empty, log_command)
		record("SendToDevice", id, command, params)
		-- The two flags are readable (m.log_command) but not keys of the
		-- message, so specs comparing messages whole are unaffected.
		local message = setmetatable({ id = id, command = command, params = params },
			{ __index = { allow_empty = allow_empty, log_command = log_command } })
		table.insert(c4.sent, message)
		table.insert(c4.outbox, message)
	end

	-- Colour conversions, approximations of the controller's: Kim et al.
	-- for CCT -> xy (1667-25000 K), McCamy for xy -> CCT. Good to a few
	-- percent, which is what specs should assert.
	function c4:ColorCCTtoXY(k)
		k = math.max(1667, math.min(25000, k))
		local x
		if k <= 4000 then
			x = -0.2661239e9 / k ^ 3 - 0.2343589e6 / k ^ 2 + 0.8776956e3 / k + 0.179910
		else
			x = -3.0258469e9 / k ^ 3 + 2.1070379e6 / k ^ 2 + 0.2226347e3 / k + 0.240390
		end
		local y
		if k <= 2222 then
			y = -1.1063814 * x ^ 3 - 1.34811020 * x ^ 2 + 2.18555832 * x - 0.20219683
		elseif k <= 4000 then
			y = -0.9549476 * x ^ 3 - 1.37418593 * x ^ 2 + 2.09137015 * x - 0.16748867
		else
			y = 3.0817580 * x ^ 3 - 5.87338670 * x ^ 2 + 3.75112997 * x - 0.37001483
		end
		return x, y
	end

	function c4:ColorXYtoCCT(x, y)
		local n = (x - 0.3320) / (0.1858 - y)
		return 449 * n ^ 3 + 3525 * n ^ 2 + 6823.3 * n + 5520.33
	end

	function c4:FileSetDir(alias)
		record("FileSetDir", alias)
		assert(c4.dirs[alias], "unknown path alias " .. tostring(alias))
		c4.cwd = alias
		return true
	end

	function c4:FileExists(name)
		return cwd()[name] ~= nil
	end

	function c4:FileOpen(name)
		record("FileOpen", name)
		local dir = cwd()
		if dir[name] == nil then
			dir[name] = ""
		end
		local fh = #c4.handles + 1
		c4.handles[fh] = { dir = dir, name = name, pos = #dir[name] }
		return fh
	end

	function c4:FileSetPos(fh, pos)
		c4.handles[fh].pos = pos
	end

	function c4:FileGetSize(fh)
		local h = c4.handles[fh]
		return #h.dir[h.name]
	end

	function c4:FileRead(fh, count)
		local h = c4.handles[fh]
		local data = h.dir[h.name]:sub(h.pos + 1, h.pos + count)
		h.pos = h.pos + #data
		return data
	end

	function c4:FileWriteString(fh, text)
		local h = c4.handles[fh]
		h.dir[h.name] = h.dir[h.name] .. text
		h.pos = #h.dir[h.name]
		record("FileWriteString", h.name, #text)
		return #text
	end

	function c4:FileClose(fh)
		c4.handles[fh] = nil
	end

	function c4:FileDelete(name)
		record("FileDelete", name)
		cwd()[name] = nil
	end

	function c4:FileList()
		local names = {}
		for name in pairs(cwd()) do names[#names + 1] = name end
		return names
	end

	function c4:JsonEncode(value)
		return json.encode(value)
	end

	-- A JSON null becomes an empty table, a new one each time, as Director's
	-- decoder makes it [verified: SDK 12_json/_3-JsonDecode, decodeNull false
	-- by default; seen on the house controller for a light's `mirek`,
	-- docs/archive/design-history.md]. A text that is only `null` does the
	-- same here [assumed]. decodeNull = true is not modelled: no driver passes it.
	function c4:JsonDecode(text)
		local null = {}
		local value, _, err = json.decode(text, 1, null)
		if err then
			return nil, err
		end
		local function director(v)
			if v == null then
				return {}
			elseif type(v) == "table" then
				for key, entry in pairs(v) do v[key] = director(entry) end
			end
			return v
		end
		return director(value)
	end

	-- Driver variables [verified: API 36/_1 AddVariable, 36/_7 SetVariable]:
	-- one added by name gets the next id from 1001 in the order added and
	-- AddVariable answers true and the id; a name added twice fails (false).
	-- c4.variables[name] = { id, value, type, read_only, hidden };
	-- c4.variable_names lists the names in the order added. SetVariable on a
	-- variable never added raises, to catch a driver that skipped OnDriverInit
	-- [assumed: the controller would only log it].
	c4.variables = {}
	c4.variable_names = {}
	c4.next_variable_id = 1001

	function c4:AddVariable(name, value, var_type, read_only, hidden)
		record("AddVariable", name, value, var_type, read_only, hidden)
		if c4.variables[name] then
			return false
		end
		local id = c4.next_variable_id
		c4.next_variable_id = id + 1
		c4.variables[name] = { id = id, value = value, type = var_type, read_only = read_only or false,
			hidden = hidden or false }
		table.insert(c4.variable_names, name)
		return true, id
	end

	function c4:SetVariable(name, value)
		record("SetVariable", name, value)
		local var = assert(c4.variables[name], "C4:SetVariable: no variable " .. tostring(name)
			.. " (AddVariable it in OnDriverInit)")
		var.value = value
	end

	-- [verified: API 7/_4]; c4.events_fired lists the event ids in order.
	c4.events_fired = {}
	function c4:FireEventByID(id)
		record("FireEventByID", id)
		table.insert(c4.events_fired, id)
	end

	-- [verified: API 22/_27]: "2026-10-26T14:02:31.120Z", or with an offset
	-- ("+01:00", "-0500"), answers a UTC date table (no isdst), the epoch
	-- seconds and the microseconds; anything else answers nothing. Without
	-- `strict`, surrounding whitespace is allowed.
	local function days_from_civil(y, m, d)
		y = m <= 2 and y - 1 or y
		local era = math.floor(y / 400)
		local yoe = y - era * 400
		local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
		local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
		return era * 146097 + doe - 719468
	end

	function c4:ParseIso8601DateTime(text, strict)
		record("ParseIso8601DateTime", text, strict)
		if type(text) ~= "string" then
			return
		end
		local s = strict and text or text:match("^%s*(.-)%s*$")
		local y, mo, d, h, mi, sec, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(.*)$")
		if not y then
			return
		end
		local frac, zone = rest:match("^%.(%d+)(.*)$")
		if not frac then
			frac, zone = "", rest
		end
		local offset
		if zone == "Z" then
			offset = 0
		else
			local sign, oh, om = zone:match("^([%+%-])(%d%d):?(%d%d)$")
			if not sign then
				return
			end
			offset = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == "-" and -1 or 1)
		end
		local epoch = days_from_civil(tonumber(y), tonumber(mo), tonumber(d)) * 86400 + tonumber(h) * 3600
			+ tonumber(mi) * 60 + tonumber(sec) - offset
		local t = os.date("!*t", epoch)
		t.isdst = nil
		local micro = frac ~= "" and math.floor(tonumber("0." .. frac) * 1000000 + 0.5) or 0
		return t, epoch, micro
	end

	-- Dynamic network connections [verified: API 32/_1 CreateNetworkConnection,
	-- 32/_25 NetPortOptions, 32/_23 NetConnect, 32/_24 NetDisconnect, 32/_20
	-- SendToNetwork, 32/_16 SetBindingAddress, 32/_2 GetBindingAddress; 22/_31
	-- RemoveDynamicBinding]:
	--   c4.network[binding] = { address, type, ports = { [port] = port } }
	--   port = { ip_type, options, state, connects, sent }
	-- NetPortOptions keeps a copy of its table as options; NetConnect makes
	-- the port "connecting" (connects counts them), NetDisconnect "closed";
	-- SendToNetwork appends its data to sent. NetPortOptions, NetConnect and
	-- SendToNetwork on a binding never created raise; NetDisconnect and
	-- SetBindingAddress there only record the call [assumed: Director ignores
	-- them]. Creating a binding again changes its address and type and keeps
	-- its ports [assumed]. RemoveDynamicBinding forgets the binding (below).
	--
	-- Director's side is the spec's: c4.net_status(binding, port,
	-- "ONLINE"|"OFFLINE") makes the port "online" or "closed" and calls the
	-- driver's OnConnectionStatusChanged; c4.net_receive(binding, port, data)
	-- calls its ReceivedFromNetwork. A module spec routes them by setting
	-- env.OnConnectionStatusChanged and env.ReceivedFromNetwork on the env
	-- fake.install_c4 returns, as a driver's globals do. Nothing is delivered
	-- on its own: whether Director reports OFFLINE after a driver's own
	-- NetDisconnect is not documented [assumed: it does,
	-- docs/raw-stream-design.md §3], so a spec delivers it when it wants it.
	c4.network = {}

	local function net_port(binding, port, what)
		local conn = c4.network[binding]
		assert(conn, "C4:" .. what .. ": network binding " .. tostring(binding)
			.. " was never created (C4:CreateNetworkConnection)")
		local p = conn.ports[port]
		if not p then
			p = { connects = 0, sent = {} }
			conn.ports[port] = p
		end
		return p
	end

	function c4:CreateNetworkConnection(binding, address, conn_type)
		record("CreateNetworkConnection", binding, address, conn_type)
		assert(type(binding) == "number" and binding >= 6000 and binding <= 6999,
			"C4:CreateNetworkConnection: network bindings are 6000-6999 [API 32/_1]")
		local conn = c4.network[binding] or { ports = {} }
		conn.address, conn.type = address, conn_type
		c4.network[binding] = conn
	end

	function c4:NetPortOptions(binding, port, ip_type, options)
		record("NetPortOptions", binding, port, ip_type, options)
		local p = net_port(binding, port, "NetPortOptions")
		p.ip_type, p.options = ip_type, {}
		for k, v in pairs(options or {}) do
			p.options[k] = v
		end
	end

	function c4:NetConnect(binding, port, ip_type, suppress)
		record("NetConnect", binding, port, ip_type, suppress)
		local p = net_port(binding, port, "NetConnect")
		p.state = "connecting"
		p.connects = p.connects + 1
	end

	function c4:NetDisconnect(binding, port)
		record("NetDisconnect", binding, port)
		local conn = c4.network[binding]
		if conn and conn.ports[port] then
			conn.ports[port].state = "closed"
		end
	end

	-- C4:RemoveDynamicBinding(binding) [verified: API 22/_31, from 1.6.0; that
	-- it removes a binding made by CreateNetworkConnection is assumed, #329]:
	-- the binding is forgotten, so NetPortOptions, NetConnect and SendToNetwork
	-- on it raise as on one never created, and a later CreateNetworkConnection
	-- starts it afresh. On a binding that does not exist it only records the
	-- call [assumed]. c4.net_status and c4.net_receive still deliver reports
	-- for a removed id, as a late report from Director would look.
	function c4:RemoveDynamicBinding(binding)
		record("RemoveDynamicBinding", binding)
		c4.network[binding] = nil
	end

	function c4:SendToNetwork(binding, port, data)
		record("SendToNetwork", binding, port, data)
		table.insert(net_port(binding, port, "SendToNetwork").sent, data)
	end

	function c4:SetBindingAddress(binding, address)
		record("SetBindingAddress", binding, address)
		if c4.network[binding] then
			c4.network[binding].address = address
		end
	end

	-- nil for a binding never created [assumed].
	function c4:GetBindingAddress(binding)
		record("GetBindingAddress", binding)
		return c4.network[binding] and c4.network[binding].address or nil
	end

	-- Director reports a connection's status (see above).
	function c4.net_status(binding, port, status)
		local conn = c4.network[binding]
		if conn and conn.ports[port] then
			conn.ports[port].state = status == "ONLINE" and "online" or "closed"
		end
		if type(env.OnConnectionStatusChanged) == "function" then
			as(env, env.OnConnectionStatusChanged, binding, port, status)
		end
	end

	-- Director hands over data received on a connection (see above).
	function c4.net_receive(binding, port, data)
		if type(env.ReceivedFromNetwork) == "function" then
			as(env, env.ReceivedFromNetwork, binding, port, data)
		end
	end

	-- Every recorded call with the given name, in order.
	function c4.calls_to(name)
		local out = {}
		for _, call in ipairs(c4.calls) do
			if call.name == name then
				table.insert(out, call.args)
			end
		end
		return out
	end

	-- The most recent transfer started, or nil.
	function c4.last_transfer()
		return c4.transfers[#c4.transfers]
	end

	-- Fire every active timer once, as if its delay had elapsed. Non-repeating
	-- timers are retired; repeating ones stay armed.
	function c4.fire_timers()
		local due = {}
		for _, timer in ipairs(c4.timers) do
			if timer.active then table.insert(due, timer) end
		end
		for _, timer in ipairs(due) do
			if not timer.repeating then timer.active = false end
			timer.callback(timer, 0)
		end
		return #due
	end

	function c4.active_timers()
		local out = {}
		for _, timer in ipairs(c4.timers) do
			if timer.active then table.insert(out, timer) end
		end
		return out
	end

	-- Fire, as fire_timers does, only the active timers armed for exactly
	-- `delay_ms` (the 1 ms deferrals, say), leaving every other one armed.
	-- Returns how many fired.
	function c4.fire_timers_of(delay_ms)
		local due = {}
		for _, timer in ipairs(c4.timers) do
			if timer.active and timer.delay == delay_ms then table.insert(due, timer) end
		end
		for _, timer in ipairs(due) do
			if not timer.repeating then timer.active = false end
			timer.callback(timer, 0)
		end
		return #due
	end

	-- The fake clock (#334, docs/simplify-research-scheduler.md §6): move
	-- c4.now_ms forward by `ms`, firing on the way every active timer that
	-- falls due by then, one at a time in due order (ties in the order they
	-- were armed), with c4.now_ms at the timer's due time while its callback
	-- runs. A one-shot timer is retired before its callback; a repeating one
	-- is re-armed one period on (skips 0). A timer armed by a callback fires
	-- in the same call when it falls due by the end. Ends at start + ms (or
	-- later, if a callback moved the clock on). Returns how many fired, and
	-- fails after 200000 in one call (a timer that re-arms itself without
	-- end). fire_timers, active_timers and fire_timers_of are unchanged by it.
	-- A timer once inactive never fires again, so the search starts at the
	-- first active one (c4.advance_from).
	function c4.advance(ms)
		local target = c4.now_ms + (tonumber(ms) or 0)
		local fired = 0
		while true do
			local first = c4.advance_from or 1
			while c4.timers[first] and not c4.timers[first].active do first = first + 1 end
			c4.advance_from = first
			local next_timer
			for i = first, #c4.timers do
				local timer = c4.timers[i]
				if timer.active and timer.due <= target and (next_timer == nil or timer.due < next_timer.due) then
					next_timer = timer
				end
			end
			if not next_timer then break end
			fired = fired + 1
			assert(fired <= 200000, "c4.advance: 200000 timers fired in one call; does a timer re-arm itself without end?")
			if next_timer.due > c4.now_ms then c4.now_ms = next_timer.due end
			if next_timer.repeating then
				next_timer.due = next_timer.due + next_timer.delay
			else
				next_timer.active = false
			end
			next_timer.callback(next_timer, 0)
		end
		if target > c4.now_ms then c4.now_ms = target end
		return fired
	end

	return c4
end

local DRIVER_MODULE_PREFIXES = { "common%.", "bridge%.", "light%.", "syncbox%." }

-- Drop cached driver modules so each load starts clean. common.log is kept so
-- a spec can silence or capture its sink before loading a driver.
local function forget_driver_modules()
	for name in pairs(package.loaded) do
		for _, prefix in ipairs(DRIVER_MODULE_PREFIXES) do
			if name ~= "common.log" and name:match("^" .. prefix) then
				package.loaded[name] = nil
			end
		end
	end
end

-- The bridge's Last Action as the owner reads it: the row and its
-- continuation rows "Last Action (2)" … while they are shown, joined with
-- a space (a long result is word-wrapped onto them).
function fake.last_action(env)
	local parts = { env.Properties["Last Action"] or "" }
	for i = 2, 6 do
		local name = string.format("Last Action (%d)", i)
		local value = env.Properties[name]
		-- A row with text counts (the driver hides emptied rows a moment later,
		-- so a non-empty row is what the owner reads).
		if value and value ~= "" then
			parts[#parts + 1] = value
		end
	end
	return table.concat(parts, " ")
end

-- Property names and defaults declared in a driver.xml, as Director would
-- present them in Properties.
function fake.declared_properties(driver)
	local xml = assert(driver_xml(driver), "no src/" .. driver .. "/driver.xml")
	local props = {}
	for body in xml:gmatch("<property>(.-)</property>") do
		local name = body:match("<name>(.-)</name>")
		props[name] = body:match("<default>(.-)</default>") or ""
	end
	return props
end

-- Each runtime's own project entry, so a stale one can be moved when
-- fake.pair changes the light's device id. Weak keys: envs come and go.
local self_registered = setmetatable({}, { __mode = "k" })

-- Drop a runtime's own entry when its device id has moved on (fake.pair
-- gave the light its real id) and the entry is still the placeholder.
local function drop_stale_self(env)
	local old = self_registered[env]
	if old and old.id ~= env.C4.device_id and fake.project.devices[old.id] == old.rec then
		remove_device_entry(old.id)
		-- The placeholder's proxy ids go back when they were the last ones
		-- handed out, so a light's proxy is 3001 whichever driver loaded first.
		local proxies = proxies_of(old.rec)
		if #proxies > 0 and proxies[#proxies].id + 1 == fake.project.next_proxy_id then
			fake.project.next_proxy_id = proxies[1].id
		end
		self_registered[env] = nil
	end
end

-- Register a runtime's own device in the project, unless something (an
-- AddDevice, a spec) already described that id: then that entry is adopted.
local function register_self(env)
	local c4 = env.C4
	drop_stale_self(env)
	local rec = fake.project.devices[c4.device_id]
		or add_device_entry(c4.device_id, c4.driver_file, nil, c4.room_id)
	self_registered[env] = { id = c4.device_id, rec = rec }
	return rec
end

-- Back to the default room and the loaded runtimes' own devices.
function fake.reset_project()
	fake.project = {
		rooms = { [DEFAULT_ROOM_ID] = { name = DEFAULT_ROOM_NAME, floor_id = DEFAULT_FLOOR_ID,
			floor_name = DEFAULT_FLOOR_NAME } },
		devices = {},
		next_proxy_id = FIRST_PROXY_ID,
	}
	for _, env in ipairs(envs) do register_self(env) end
end
fake.reset_project()

-- A new runtime starts a new harness run: a fresh project with the loaded
-- runtimes' own devices, and no fake sync box.
local function begin_run(env)
	envs = {}
	syncbox.reset()
	run_c4 = env.C4
	fake.reset_project()
	add_env(env)
	register_self(env)
end

-- A fake C4 for module-level specs that don't load a whole driver. Also
-- installs it as the global C4 so the module under test can see it.
function fake.install_c4(properties)
	local env = { Properties = properties or {} }
	env.C4 = new_c4(env)
	rawset(_G, "C4", env.C4)
	rawset(_G, "Properties", env.Properties)
	begin_run(env)
	return env.C4, env
end

-- Run `fn` with the globals C4 and Properties pointing at `env`, as they
-- are whenever Director calls into that driver. Needed when a spec holds
-- two loaded drivers: fire a driver's timers or answer its transfers inside
-- fake.as(env, ...), or use the wrapped c4.fire_timers that fake.pair installs.
function fake.as(env, fn, ...)
	local saved_c4, saved_props = rawget(_G, "C4"), rawget(_G, "Properties")
	rawset(_G, "C4", env.C4)
	rawset(_G, "Properties", env.Properties)
	local results = { pcall(fn, ...) }
	rawset(_G, "C4", saved_c4)
	rawset(_G, "Properties", saved_props)
	if not results[1] then
		error(results[2], 0)
	end
	return select(2, unpack(results))
end
as = fake.as

-- Make two loaded drivers see each other: shared bindings, routed
-- SendToDevice, and c4.fire_timers and c4.advance that run with the right
-- globals (each runtime keeps its own clock, c4.now_ms). With
-- opts.bind (default true) the light's binding 1 is bound to the bridge's
-- binding 1, class HUE_BRIDGE, as Composer or C4:Bind would. Both drivers'
-- devices are registered in the project (an entry AddDevice made is kept).
function fake.pair(bridge_env, light_env, opts)
	opts = opts or {}
	local b, l = bridge_env.C4, light_env.C4
	l.device_id = opts.light_id or b.next_device_id
	if not opts.light_id then b.next_device_id = b.next_device_id + 1 end
	l.bindings = b.bindings
	if opts.bind ~= false then
		b:Bind(b.device_id, 1, l.device_id, 1, "HUE_BRIDGE")
	end
	-- Placeholders first (the light may have sat on the bridge's id), then both.
	drop_stale_self(bridge_env)
	drop_stale_self(light_env)
	for _, env in ipairs({ bridge_env, light_env }) do
		add_env(env)
		register_self(env)
		if not env.C4.fire_timers_wrapped then
			local orig = env.C4.fire_timers
			env.C4.fire_timers = function() return fake.as(env, orig) end
			env.C4.fire_timers_wrapped = true
		end
		if not env.C4.advance_wrapped then
			local orig = env.C4.advance
			env.C4.advance = function(ms) return fake.as(env, orig, ms) end
			env.C4.advance_wrapped = true
		end
	end
	return l.device_id
end

-- Deliver the queued SendToDevice messages of one runtime (fake.pump's loop body).
local function drain_outbox(env)
	local delivered = 0
	local outbox = env.C4.outbox
	while #outbox > 0 do
		local m = table.remove(outbox, 1)
		local target = env_for(m.id)
		if target and type(target.ExecuteCommand) == "function" then
			local params = {}
			for k, v in pairs(m.params or {}) do params[k] = tostring(v) end
			fake.as(target, target.ExecuteCommand, m.command, params)
			delivered = delivered + 1
		end
	end
	return delivered
end

-- Deliver queued SendToDevice messages between paired drivers through the
-- receiver's ExecuteCommand, with every param value stringified as Director
-- hands them over. Repeats until nothing is queued. Returns the count.
function fake.pump()
	local delivered = 0
	local progress = true
	while progress do
		progress = false
		for _, env in ipairs(envs) do
			local n = drain_outbox(env)
			if n > 0 then
				delivered = delivered + n
				progress = true
			end
		end
	end
	return delivered
end

-- Load a driver.lua into a fresh environment, the way Director would.
-- `driver` is "hue_bridge" or "hue_light"; `properties` overrides the
-- defaults from driver.xml; opts.device_id sets C4:GetDeviceID(). Returns
-- the environment (driver globals) and the fake C4.
function fake.load_driver(driver, properties, opts)
	forget_driver_modules()

	local env = setmetatable({}, { __index = _G })
	env.Properties = fake.declared_properties(driver)
	for k, v in pairs(properties or {}) do
		assert(env.Properties[k], "property not declared in driver.xml: " .. k)
		env.Properties[k] = v
	end
	env.C4 = new_c4(env)
	env.C4.driver_file = driver .. ".c4z"
	if opts and opts.device_id then env.C4.device_id = opts.device_id end
	env._G = env
	begin_run(env)

	-- Modules loaded with require() resolve globals through the real _G, so
	-- point C4 and Properties there too, as on the controller.
	rawset(_G, "C4", env.C4)
	rawset(_G, "Properties", env.Properties)

	local chunk = assert(loadfile("src/" .. driver .. "/driver.lua"))
	setfenv(chunk, env)
	chunk()

	return env, env.C4
end

-- Project helpers (what the dealer does in Composer) ------------------------

function fake.add_room(id, name, floor_id, floor_name)
	assert(not fake.project.rooms[id], "fake.add_room: room " .. tostring(id) .. " exists")
	local room = { name = name, floor_id = floor_id or DEFAULT_FLOOR_ID,
		floor_name = floor_name or (floor_id and ("Floor " .. tostring(floor_id))) or DEFAULT_FLOOR_NAME }
	fake.project.rooms[id] = room
	return room
end

function fake.rename_room(id, name)
	local room = assert(fake.project.rooms[id], "fake.rename_room: unknown room " .. tostring(id))
	room.name = name
end

-- Composer asks to move the devices out first; the fake insists on it.
function fake.delete_room(id)
	assert(fake.project.rooms[id], "fake.delete_room: unknown room " .. tostring(id))
	for device_id, rec in pairs(fake.project.devices) do
		assert(rec.room_id ~= id, "fake.delete_room: room " .. tostring(id) .. " still holds device " .. tostring(device_id))
	end
	fake.project.rooms[id] = nil
end

-- A room's variables (#557, docs/hdmi-sync-stage3-design.md §4) ------------
--
-- fake.room_variables(room_id) is the room's table { [id] = { name, value } },
-- made on first use with the SDK's room variables 1000 to 1035 in the SDK's
-- order [verified: API 36_variable/_12-ListofRoomVariables], named as the
-- SDK's list without "Variable_", upper case [assumed: the names Director
-- reports; probe P8 reads them], every value "" but the device ids
-- (1000 to 1004, 1015) "0" (nothing selected) and POWER_STATE "0" [assumed:
-- its format is not documented]. nil for a room not in the project: a
-- deleted room's variables are gone with it. A spec edits the table to
-- renumber or remove a variable.
--
-- fake.room_variable(room_id, id, value [, name]) sets one (made when
-- missing, with `name`) and calls OnWatchedVariableChanged(room_id, id,
-- value as text) in every loaded driver of the harness run listening to it
-- (c4.variable_listeners), in load order. Returns how many were called.
fake.ROOM_VARIABLE_NAMES = {
	"CURRENT_SELECTED_DEVICE", "CURRENT_AUDIO_DEVICE", "CURRENT_VIDEO_DEVICE", "AUDIO_VOLUME_DEVICE",
	"VIDEO_VOLUME_DEVICE", "CURRENT_MEDIA", "CURRENT_MEDIA_TYPE", "CURRENT_AUDIO_PATH", "CURRENT_VIDEO_PATH",
	"CURRENT_VIDEO_AUDIO_PATH", "POWER_STATE", "CURRENT_VOLUME", "TEMPERATURE_ID", "TEMPERATURE_CONTROL_ID",
	"SECURITY_ID", "CURRENT_VOLUME_DEVICE", "HAS_DISCRETE_VOLUME", "HAS_DISCRETE_MUTE", "IS_MUTED",
	"IN_NAVIGATION", "USE_DEFAULT_VOLUMES", "DEFAULT_AUDIO_VOLUME", "DEFAULT_VIDEO_VOLUME", "VOLUME_LINKED",
	"LINKED_ROOM_LIST", "MUTE_LINKED", "ROOMOFF_LINKED", "SELECTIONS_LINKED", "CURRENT_LINKED_MEDIAID",
	"ROOM_HIDDEN", "LINKED", "MEDIA_INFO", "LAST_DEVICE_GROUP", "AVAILABLE_CAMERAS", "POOLS",
	"SCENE_IS_DISCRETE_VOLUME",
}
local ROOM_DEVICE_VARIABLES = { [1000] = true, [1001] = true, [1002] = true, [1003] = true, [1004] = true,
	[1015] = true, [1010] = true }

function fake.room_variables(room_id)
	if room_id == nil or not fake.project.rooms[room_id] then return nil end
	fake.project.room_variables = fake.project.room_variables or {}
	local vars = fake.project.room_variables[room_id]
	if not vars then
		vars = {}
		for i, name in ipairs(fake.ROOM_VARIABLE_NAMES) do
			local id = 999 + i
			vars[id] = { name = name, value = ROOM_DEVICE_VARIABLES[id] and "0" or "" }
		end
		fake.project.room_variables[room_id] = vars
	end
	return vars
end

function fake.room_variable(room_id, id, value, name)
	local vars = assert(fake.room_variables(room_id), "fake.room_variable: unknown room " .. tostring(room_id))
	local text = tostring(value == nil and "" or value)
	vars[id] = vars[id] or { name = name }
	vars[id].value = text
	local called = 0
	for _, env in ipairs(envs) do
		if env.C4.listens(room_id, id) and not env.C4.removed and type(env.OnWatchedVariableChanged) == "function" then
			fake.as(env, env.OnWatchedVariableChanged, room_id, id, text)
			called = called + 1
		end
	end
	return called
end

-- A source device for the room specs (#557): a protocol driver `id` with the
-- file opts.driver (default "source.c4z") and, unless opts.proxy is false,
-- its proxy device opts.proxy_id (default id + 1) of the proxy opts.proxy
-- (default "dvd": its driverFileName "dvd.c4i", as a proxy's file reads
-- [house: "light_v2.c4i"; assumed for the AV proxies]). Both are named
-- opts.name, in opts.room_id (default the default room). Returns the id a
-- room selects: the proxy's, or the device's own for a combo driver
-- (opts.proxy = false).
function fake.add_device(id, opts)
	opts = opts or {}
	local room_id = opts.room_id or DEFAULT_ROOM_ID
	assert(fake.project.rooms[room_id], "fake.add_device: unknown room " .. tostring(room_id))
	assert(not fake.project.devices[id], "fake.add_device: device " .. tostring(id) .. " exists")
	local driver = opts.driver or "source.c4z"
	local name = opts.name or ("Device " .. tostring(id))
	local rec = { name = name, room_id = room_id, c4i = driver, driver_name = (driver:gsub("%.c4[iz]$", "")) }
	fake.project.devices[id] = rec
	if opts.proxy == false then return id end
	local proxy_id = opts.proxy_id or (id + 1)
	assert(not fake.project.devices[proxy_id], "fake.add_device: device " .. tostring(proxy_id) .. " exists")
	rec.proxy_id, rec.proxy_binding = proxy_id, 5001
	fake.project.devices[proxy_id] = { name = name, room_id = room_id, c4i = (opts.proxy or "dvd") .. ".c4i",
		protocol_id = id, driver_name = rec.driver_name }
	return proxy_id
end

-- Move a device (by its protocol or proxy id) and its other half to a room.
function fake.move_device(id, room_id)
	assert(fake.project.rooms[room_id], "fake.move_device: unknown room " .. tostring(room_id))
	local protocol_id = protocol_id_of(id)
	local rec = assert(fake.project.devices[protocol_id], "fake.move_device: unknown device " .. tostring(id))
	rec.room_id = room_id
	for _, p in ipairs(proxies_of(rec)) do fake.project.devices[p.id].room_id = room_id end
end

-- Rename a device in Composer (by its protocol or proxy id): the device and
-- its main proxy share the Composer name, so both take the new one
-- [assumed: Composer renames the device as a whole; c4:RenameDevice renames
-- just the id named]. #609, docs/syncbox-restore-design.md 5.8.
function fake.rename_device(id, name)
	local protocol_id = protocol_id_of(id)
	local rec = assert(fake.project.devices[protocol_id], "fake.rename_device: unknown device " .. tostring(id))
	rec.name = name
	if rec.proxy_id and fake.project.devices[rec.proxy_id] then
		fake.project.devices[rec.proxy_id].name = name
	end
end

-- Replace a device as a dealer does with another driver for the same
-- hardware (#609, docs/syncbox-restore-design.md 5.8; the game console of
-- 2026-12-04): the old device (by its protocol or proxy id) is deleted as
-- fake.delete_device deletes it, and a new one is added as fake.add_device
-- adds it, with new ids opts.id (required) and opts.proxy_id (default
-- opts.id + 1), the old name unless opts.name, the old driver file unless
-- opts.driver, the old proxy kind unless opts.proxy (false: a combo
-- driver), in the old room unless opts.room_id. Every binding the old
-- device or its main proxy had is given to the new one, the same ends and
-- binding ids, silently (as a binding that exists at project load) [assumed:
-- the dealer reconnects it in Composer]. Returns the id a room selects, as
-- fake.add_device does.
function fake.replace_device(id, opts)
	opts = opts or {}
	local protocol_id = protocol_id_of(id)
	local rec = assert(fake.project.devices[protocol_id], "fake.replace_device: unknown device " .. tostring(id))
	local new_id = assert(opts.id, "fake.replace_device: opts.id is required")
	local proxy = fake.project.devices[rec.proxy_id or -1]
	local kind = proxy and tostring(proxy.c4i):gsub("%.c4i$", "") or false
	local map = { [protocol_id] = new_id }
	local saved = {}
	local seen = {}
	for _, e in ipairs(envs) do
		local bindings = e.C4.bindings
		if not seen[bindings] then
			seen[bindings] = true
			for _, b in ipairs(bindings) do
				saved[#saved + 1] = { bindings = bindings, b = b }
			end
		end
	end
	fake.delete_device(protocol_id)
	local proxy_kind = opts.proxy
	if proxy_kind == nil then
		proxy_kind = kind
	end
	local selected = fake.add_device(new_id, { name = opts.name or rec.name, driver = opts.driver or rec.c4i,
		proxy = proxy_kind, proxy_id = opts.proxy_id, room_id = opts.room_id or rec.room_id })
	local new_rec = fake.project.devices[new_id]
	if rec.proxy_id then
		map[rec.proxy_id] = new_rec.proxy_id or new_id
	end
	for _, s in ipairs(saved) do
		local b = s.b
		if map[b.provider] or map[b.consumer] then
			table.insert(s.bindings, { provider = map[b.provider] or b.provider, provider_binding = b.provider_binding,
				consumer = map[b.consumer] or b.consumer, consumer_binding = b.consumer_binding, class = b.class })
		end
	end
	return selected
end

-- Delete a device (by its protocol or proxy id) as Composer would; see the
-- file header for the sequence. Returns the removed project entry.
function fake.delete_device(id)
	local protocol_id = protocol_id_of(id)
	local rec = assert(fake.project.devices[protocol_id], "fake.delete_device: unknown device " .. tostring(id))
	local env = env_for(protocol_id)
	if env then
		fake.as(env, function()
			if type(env.OnDriverRemovedFromProject) == "function" then env.OnDriverRemovedFromProject() end
			if type(env.OnDriverDestroyed) == "function" then env.OnDriverDestroyed("DIT_LOADED") end
		end)
		for _, timer in ipairs(env.C4.timers) do timer.active = false end
		drain_outbox(env)
		env.C4.removed = true
	end

	-- Every binding touching the device or its proxy, in every loaded
	-- runtime's table (paired runtimes share one).
	local mine = { [protocol_id] = true }
	for _, p in ipairs(proxies_of(rec)) do mine[p.id] = true end
	local seen = {}
	local tables = {}
	for _, e in ipairs(envs) do
		if not seen[e.C4.bindings] then
			seen[e.C4.bindings] = true
			table.insert(tables, e.C4.bindings)
		end
	end
	for _, bindings in ipairs(tables) do
		for i = #bindings, 1, -1 do
			local b = bindings[i]
			if mine[b.provider] or mine[b.consumer] then
				table.remove(bindings, i)
				if mine[b.provider] then
					deliver_binding_changed(env_for(b.consumer), b.consumer_binding, b.class, false,
						b.provider, b.provider_binding)
				else
					deliver_binding_changed(env_for(b.provider), b.provider_binding, b.class, false,
						b.consumer, b.consumer_binding)
				end
			end
		end
	end

	remove_device_entry(protocol_id)
	return rec
end

-- Call a driver's CUSTOM_SELECT list function (a global of its env) with
-- its globals in place and return what it returns.
function fake.custom_select(env, fn_name, ...)
	local fn = env[fn_name]
	assert(type(fn) == "function", "fake.custom_select: " .. tostring(fn_name) .. " is not a function of that driver")
	return fake.as(env, fn, ...)
end

-- The bridge's Attention as one text: the row and its continuation rows
-- "Attention (2)" to "Attention (6)", word-wrapped as Last Action's (#334).
function fake.attention(env)
	local parts = { env.Properties["Attention"] or "" }
	for i = 2, 6 do
		local row = env.Properties[string.format("Attention (%d)", i)]
		if row ~= nil and row ~= "" then
			parts[#parts + 1] = row
		end
	end
	return table.concat(parts, " ")
end

return fake
