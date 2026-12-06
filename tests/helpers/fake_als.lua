-- A fake Control4 Advanced Lighting agent for specs (#613;
-- docs/syncbox-restore-design.md 2.7, 5.12, 6.2 K and I). It answers the
-- calls bridge/als.lua makes, in the shapes the public sources show (the
-- research docs/advanced-lighting-agent-research.md F5, F8, F9; every shape is
-- [assumed] until the probes AP1, AP4 and AP5 read the house's controller):
--   GetDevicesByC4iName("control4_agent_adv_lighting.c4i") -> { [agent id] = name }
--   GetDevices({ C4iNames = ... })   -> { [agent id] = { deviceName, driverFileName, roomId } }
--   SendUIRequest(agent, "GET_SCENE_LIST", {}) -> <scenes><scene_info>...</scene_info>...</scenes>
--   SendUIRequest(agent, "GET_SCENE", { SCENE_ID }) -> <AdvScene>...<AdvSceneMember>...</AdvScene>
--   SendToDevice(agent, "ACTIVATE_SCENE", { SCENE_ID }) -> recorded (and the scene made active)
-- No Snap One code and no project data: ids and names are placeholders.
--
--   local fake_als = require("helpers.fake_als")
--   local agent = fake_als.new{
--     id = 100200,                   the agent's device id (default AGENT_ID)
--     clock = <epoch ms>,            the fake's clock (default 2025-12-05 16:00 UTC)
--     lookup = "c4i" | "devices" | "none",   which lookup finds the agent (default "c4i")
--     list_toggle = bool,            the list carries each scene's toggle_id too
--     activate_sets_active = bool,   ACTIVATE_SCENE makes the scene active (default true)
--     scenes = { <scene>, ... },
--   }
--   <scene> = { id, name, active = bool, ramp = bool, toggle_id = n | nil (65535: none),
--               members = { <member>, ... } }
--   <member> = { device_id, level = 0..100 | nil, level_enabled = bool (default true when a
--                level is given), color_enabled, x, y, cct, mode, rate, delay }
--              or { device_id, elements = { <element>, ... } } for several elements
--   agent:c4()          a runtime table for als.new{ c4 = ... } (colon-called methods, and
--                       GetTime from the fake's clock)
--   agent:now()         the clock, for als.new{ now = function() return agent:now() end }
--   agent:advance(ms)
--   agent.latency[name] = ms        each call of that method or request advances the clock
--   agent.fail[name] = "error" | "nil" | "empty" | "garbage" | "huge" | function(...) -> answer
--                       a scripted failure of a method (GetDevicesByC4iName, GetDevices,
--                       SendToDevice, SendUIRequest) or a request (GET_SCENE_LIST, GET_SCENE)
--   agent.reply[request] = "<xml>" | function(params) -> answer    a raw reply instead
--   agent:add(scene), agent:set_active(id, bool), agent:rename(id, name), agent:remove(id),
--   agent:set_members(id, members)
--   agent:list_xml(), agent:scene_xml(id)
--   agent.calls         every call { name, args = { ... } } (method name; a request is
--                       recorded as "SendUIRequest" with the request as its second argument)
--   agent:count(name)   calls of a method, or SendUIRequests of a request
--   agent.activations   the scene ids ACTIVATE_SCENE named, in order
--   agent:install(c4, fake)   wires the agent into a tests/helpers/fake_c4.lua runtime: the
--                       agent device joins fake.project.devices (so C4:GetDevicesByC4iName and
--                       C4:GetDevices find it), c4.ui_answers answers its two requests for
--                       its id, and c4:SendToDevice to its id is recorded here as well as in
--                       c4.sent; its clock is then c4.now_ms
local fake_als = {}

fake_als.AGENT_C4I = "control4_agent_adv_lighting.c4i"
fake_als.AGENT_ID = 100200
fake_als.NO_TOGGLE = 65535
fake_als.CLOCK = 1764950400000

local Agent = {}
Agent.__index = Agent

local function esc(v)
	return (tostring(v):gsub("[&<>\"']", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ["\""] = "&quot;",
		["'"] = "&apos;" }))
end

local function copy(t)
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in pairs(t) do
		out[k] = copy(v)
	end
	return out
end

function fake_als.new(opts)
	opts = opts or {}
	local a = setmetatable({
		id = opts.id or fake_als.AGENT_ID,
		clock = opts.clock or fake_als.CLOCK,
		lookup = opts.lookup or "c4i",
		list_toggle = opts.list_toggle == true,
		activate_sets_active = opts.activate_sets_active ~= false,
		scenes = {},
		calls = {},
		activations = {},
		latency = {},
		fail = {},
		reply = {},
		runtime = nil,
	}, Agent)
	for _, s in ipairs(opts.scenes or {}) do
		a:add(s)
	end
	return a
end

-- Scenes ----------------------------------------------------------------------------------------

function Agent:add(spec)
	local s = copy(spec)
	assert(type(s.id) == "number", "fake_als: a scene needs a numeric id")
	s.name = s.name or ("Scene " .. s.id)
	s.active = s.active == true
	s.members = s.members or {}
	self.scenes[s.id] = s
	return s
end

function Agent:set_active(id, on)
	assert(self.scenes[id], "fake_als: no scene " .. tostring(id))
	self.scenes[id].active = on ~= false
end

function Agent:rename(id, name)
	assert(self.scenes[id], "fake_als: no scene " .. tostring(id))
	self.scenes[id].name = name
end

function Agent:remove(id)
	self.scenes[id] = nil
end

function Agent:set_members(id, members)
	assert(self.scenes[id], "fake_als: no scene " .. tostring(id))
	self.scenes[id].members = copy(members)
end

function Agent:ids()
	local ids = {}
	for id in pairs(self.scenes) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	return ids
end

-- The clock -------------------------------------------------------------------------------------

function Agent:now()
	if self.runtime then
		return self.runtime.now_ms
	end
	return self.clock
end

function Agent:advance(ms)
	if self.runtime then
		self.runtime.now_ms = self.runtime.now_ms + ms
	else
		self.clock = self.clock + ms
	end
end

-- Replies ---------------------------------------------------------------------------------------

function Agent:list_xml()
	local parts = { "<scenes>" }
	for _, id in ipairs(self:ids()) do
		local s = self.scenes[id]
		parts[#parts + 1] = string.format(
			"<scene_info><scene_id>%d</scene_id><name>%s</name><is_active>%s</is_active>"
				.. "<ramp_capable>%s</ramp_capable>%s</scene_info>",
			id, esc(s.name), tostring(s.active), tostring(s.ramp ~= false),
			self.list_toggle and string.format("<toggle_id>%d</toggle_id>", s.toggle_id or fake_als.NO_TOGGLE) or "")
	end
	parts[#parts + 1] = "</scenes>"
	return table.concat(parts)
end

local function bool_text(v)
	if v == nil then
		return nil
	end
	return v and "true" or "false"
end

local function element_xml(e)
	local parts = { "<element>" }
	local function add(tag, v)
		if v ~= nil then
			parts[#parts + 1] = string.format("<%s>%s</%s>", tag, esc(v), tag)
		end
	end
	add("delay", e.delay or 0)
	add("level", e.level)
	local enabled = e.level_enabled
	if enabled == nil and e.level ~= nil then
		enabled = true
	end
	add("levelEnabled", bool_text(enabled))
	add("levelRate", e.rate or 1000)
	add("colorEnabled", bool_text(e.color_enabled == true))
	add("colorX", e.x)
	add("colorY", e.y)
	add("colorMode", e.mode)
	add("colorTemperature", e.cct)
	parts[#parts + 1] = "</element>"
	return table.concat(parts)
end

function Agent:scene_xml(id)
	local s = self.scenes[id]
	if not s then
		return nil
	end
	local parts = { string.format("<AdvScene><name>%s</name><scene_id>%d</scene_id><toggle_id>%d</toggle_id>"
		.. "<is_active>%s</is_active><all_members>", esc(s.name), id, s.toggle_id or fake_als.NO_TOGGLE,
		tostring(s.active)) }
	for _, m in ipairs(s.members) do
		parts[#parts + 1] = string.format("<AdvSceneMember><device_id>%d</device_id><track_lvl>%d</track_lvl>"
			.. "<all_elements>", m.device_id, m.track or 1)
		for _, e in ipairs(m.elements or { m }) do
			parts[#parts + 1] = element_xml(e)
		end
		parts[#parts + 1] = "</all_elements></AdvSceneMember>"
	end
	parts[#parts + 1] = "</all_members></AdvScene>"
	return table.concat(parts)
end

-- A reply over 256 KB that is otherwise a fine list.
function Agent:huge_xml()
	local one = "<scene_info><scene_id>1</scene_id><name>Padding</name><is_active>false</is_active></scene_info>"
	return "<scenes>" .. string.rep(one, math.ceil(262145 / #one)) .. "</scenes>"
end

-- Calls -----------------------------------------------------------------------------------------

function Agent:record(name, ...)
	self.calls[#self.calls + 1] = { name = name, args = { ... } }
end

function Agent:count(name)
	local n = 0
	for _, c in ipairs(self.calls) do
		if c.name == name or (c.name == "SendUIRequest" and c.args[2] == name) then
			n = n + 1
		end
	end
	return n
end

-- A scripted failure for `name`: answered (true, answer), or nil to go on.
function Agent:scripted(name, kind, ...)
	local mode = self.fail[name]
	if mode == nil then
		return nil
	end
	if type(mode) == "function" then
		return true, mode(...)
	elseif mode == "error" then
		error("fake_als: " .. name .. " failed", 0)
	elseif mode == "nil" then
		return true, nil
	elseif mode == "empty" then
		return true, kind == "table" and {} or ""
	elseif mode == "garbage" then
		return true, kind == "table" and { agent = "somewhere" } or "<html><body>not here</body></html>"
	elseif mode == "huge" then
		return true, self:huge_xml()
	end
	error("fake_als: unknown failure mode " .. tostring(mode))
end

function Agent:take_time(name)
	local ms = self.latency[name]
	if ms then
		self:advance(ms)
	end
end

function Agent:lookup_c4i(name)
	self:record("GetDevicesByC4iName", name)
	self:take_time("GetDevicesByC4iName")
	local hit, answer = self:scripted("GetDevicesByC4iName", "table", name)
	if hit then
		return answer
	end
	if name == fake_als.AGENT_C4I and self.lookup == "c4i" then
		return { [self.id] = "Advanced Lighting" }
	end
	return {}
end

function Agent:lookup_devices(filter)
	self:record("GetDevices", filter)
	self:take_time("GetDevices")
	local hit, answer = self:scripted("GetDevices", "table", filter)
	if hit then
		return answer
	end
	local names = type(filter) == "table" and filter.C4iNames or nil
	if self.lookup ~= "none" and type(names) == "string" and names:find(fake_als.AGENT_C4I, 1, true) then
		return { [self.id] = { deviceName = "Advanced Lighting", driverFileName = fake_als.AGENT_C4I, roomId = 0 } }
	end
	return {}
end

function Agent:ui(id, request, params)
	self:record("SendUIRequest", id, request, params)
	self:take_time("SendUIRequest")
	self:take_time(request)
	local hit, answer = self:scripted("SendUIRequest", "string", id, request, params)
	if hit then
		return answer
	end
	hit, answer = self:scripted(request, "string", params)
	if hit then
		return answer
	end
	if id ~= self.id then
		return nil
	end
	local raw = self.reply[request]
	if type(raw) == "function" then
		return raw(params)
	elseif raw ~= nil then
		return raw
	end
	if request == "GET_SCENE_LIST" then
		return self:list_xml()
	elseif request == "GET_SCENE" then
		return self:scene_xml(tonumber(type(params) == "table" and params.SCENE_ID or nil))
	end
	return nil
end

-- What reaches the agent through SendToDevice (the fake's own record).
function Agent:on_send(id, command, params)
	if id ~= self.id or command ~= "ACTIVATE_SCENE" then
		return
	end
	local scene = tonumber(type(params) == "table" and params.SCENE_ID or nil)
	self.activations[#self.activations + 1] = scene
	if self.activate_sets_active and scene and self.scenes[scene] then
		self.scenes[scene].active = true
	end
end

function Agent:send(id, command, params)
	self:record("SendToDevice", id, command, params)
	self:take_time("SendToDevice")
	local hit = self:scripted("SendToDevice", "string", id, command, params)
	if hit then
		return nil
	end
	self:on_send(id, command, params)
end

function Agent:c4()
	local agent = self
	local t = {}
	function t:GetDevicesByC4iName(name) return agent:lookup_c4i(name) end
	function t:GetDevices(filter) return agent:lookup_devices(filter) end
	function t:SendUIRequest(id, request, params) return agent:ui(id, request, params) end
	function t:SendToDevice(id, command, params) return agent:send(id, command, params) end
	function t:GetTime() return agent:now() end
	return t
end

-- Into a fake_c4 runtime ------------------------------------------------------------------------

function Agent:install(c4, fake)
	local agent = self
	assert(type(c4) == "table", "fake_als: install needs the fake C4 runtime")
	self.runtime = c4
	if type(fake) == "table" and type(fake.project) == "table" and type(fake.project.devices) == "table" then
		fake.project.devices[self.id] = { name = "Advanced Lighting", c4i = fake_als.AGENT_C4I }
	end
	c4.ui_answers = c4.ui_answers or {}
	c4.ui_answers.GET_SCENE_LIST = function(id, params)
		return agent:ui(id, "GET_SCENE_LIST", params)
	end
	c4.ui_answers.GET_SCENE = function(id, params)
		return agent:ui(id, "GET_SCENE", params)
	end
	local send = c4.SendToDevice
	c4.SendToDevice = function(rt, id, command, params, ...)
		if id == agent.id then
			agent:record("SendToDevice", id, command, params)
			agent:on_send(id, command, params)
		end
		return send(rt, id, command, params, ...)
	end
	return self
end

return fake_als
