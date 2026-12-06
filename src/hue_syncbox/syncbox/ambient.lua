-- syncbox/ambient.lua: the ambient light sensor of a Control4 wall dimmer or
-- switch, read by the sync box for the restore's "bright or dim" (#613;
-- docs/syncbox-restore-design.md 2.6 source 1, 2.9, 5.8b, DD1, DD24, RC122 to
-- RC128, and departure 10 of section 4). When no scene covered a lamp that
-- synced, the bridge turns it off in a bright room and to a warm white in a
-- dim one; with a sensor bound, the box judges its own reading and sends the
-- verdict with each trigger (syncbox/triggers.lua calls a:snapshot()), and
-- the bridge's bridge/daylight.lua combines it (DD1). Optional by the owner's
-- A3 and dealer-bound: unbound, nothing changes and the sun decides.
--
-- The route is undocumented (departure 10): the SDK names no ambient light
-- data for these devices. It is the one the owner's Modern Forms driver
-- measured on this house's OS 3.4.3 and later withdrew its own use of
-- [house: that project's docs/ambient-pause-design.md AP1 to AP5, AP-D1 to
-- AP-D4, AP-D20; #214, #223, #233]; the safeguards below are the ones those
-- measurements asked for:
--   * The connection (the coordinator's driver.xml): a consumer connection,
--     id 6000 (ambient.BINDING), "Ambient Light Level (Follower)", class
--     AMBIENT_LEVEL, that the dealer binds to one wall device's "Ambient
--     Light Level (Source)" output in Composer's Connections. It takes one
--     source: one wall device per box.
--   * The reading arrives in ExecuteCommand as AMBIENT_LIGHT_LEVEL with string
--     parameters GROUP (the device's id), LEVEL (0 to 255, the device's own
--     raw scale, not lux) and TARGET (unused); OnBindingChanged reports the
--     bind and the unbind [verified: API 22_miscellaneous/_23-OnBindingChanged.md
--     for the callback; the class and command are measured, not documented].
--   * What counts: a LEVEL that is a whole number from 0 to 255, from the bound
--     device. The first one within BIND_SETTLE_MS of a bind is ignored (the
--     first message after a bind reads 0, RC124). Once the bound device's id is
--     known a reading without GROUP is ignored, a GROUP longer than GROUP_MAX
--     characters is no device id and is ignored bound or not, and a GROUP that
--     names another device is ignored (#214). With no binding known nothing is
--     kept: ExecuteCommand is open to any driver (#483), so these checks are
--     what keep a forged AMBIENT_LIGHT_LEVEL from steering the verdict.
--   * The device reports on change only, so silence is a steady room: the last
--     reading and the time it arrived are kept, forgotten at an unbind and at
--     a driver start (nothing of them is persisted), never by age (RC126). The
--     HISTORY_MAX readings before it are kept too, so a trigger whose first
--     signal came before a reading (the followed room's settle) is judged on
--     the reading received at or before that signal (RC128).
--   * The verdict: "bright" when the last reading is at or above the box's
--     property Ambient Bright From (BRIGHT_FROM by default), however old; "dim"
--     when below it and younger than DIM_TRUST_S; nil with no binding, no
--     reading since the bind, or a dim reading that old (the night reading
--     that outlived the night is the failure of #233; the sun then decides).
--   * The re-bind (RC125): after a driver start or update the device sends
--     nothing until it is bound again, so REBIND_MS after late init, and only
--     when Director says the dealer bound a device, the module unbinds and
--     binds that device again, once, through the driver's named one-shot
--     timers (arm/disarm, st.timers). C4:Bind needs the provider's output
--     binding id, which C4:GetBoundProviderDevice does not give [verified: API
--     9_helper/_1-bind.md, _19-unbind.md; 32_serial_network_device/
--     _4-GetBoundProviderDevice.md], so the device and output the last
--     OnBindingChanged reported are persisted under SOURCE_KEY and used when
--     the bound device is the same; otherwise DEFAULT_SOURCE (400, the Ambient
--     Light Level (Source) measured on a Control4 keypad dimmer, [assumed] for
--     a switch until RM18). It never binds a device the dealer did not bind.
--   * Not used: GET_AMBIENT_LEVEL (answered to Composer, never to a driver,
--     AP5), polling, a variable (the SDK lists none), any device the dealer did
--     not bind.
--
--   local ambient = require("syncbox.ambient")
--   local a = ambient.new{ now_ms, arm, disarm, device_id, bound_provider, bind, unbind,
--                          persist_get, persist_set, bright_from, notify, log }
--   a:late_init()          OnDriverLateInit: Director's bound device for the
--                          connection, and the re-bind armed REBIND_MS later
--                          when there is one
--   a:binding(id_binding, class, bound, other_device, other_binding)
--                          OnBindingChanged's own arguments: acts only for
--                          ambient.BINDING; true when it did
--   a:command(params)      ExecuteCommand's AMBIENT_LIGHT_LEVEL parameters (also
--                          a:command("AMBIENT_LIGHT_LEVEL", params)); true when
--                          the reading was kept
--   a:snapshot(at) -> "bright" | "dim" | nil   the verdict of the last reading
--                          received at or before `at` (now_ms's clock; nil `at`:
--                          the newest), nil when none is that old (RC128)
--   a:attention(short) -> text | nil   the Status tail of 2.9 (short form unless
--                          short is false: the long form is for the log), only
--                          for a bound sensor that gives no verdict
--   a:status() -> { bound, device, level, age_ms, verdict, threshold, rebind }
--   a:stop()               the re-bind disarmed
--
-- Dependencies (each called under pcall; the defaults are the DriverWorks
-- calls named above): now_ms() -> ms, any origin (C4:GetTime); arm(name, ms,
-- fn) and disarm(name): the driver's named one-shot timers (st.timers; without
-- arm no re-bind is armed and a warning says so); device_id() -> this device
-- (C4:GetDeviceID()); bound_provider(device, binding) (C4:GetBoundProviderDevice);
-- bind(provider, provider_binding, consumer, consumer_binding, class) (C4:Bind);
-- unbind(consumer, consumer_binding) (C4:Unbind); persist_get(key),
-- persist_set(key, value) (C4:PersistGetValue, PersistSetValue: a table is
-- kept [verified: API 26.5_persistence/_4-PersistSetValue.md]); bright_from()
-- -> the property's value (Properties["Ambient Bright From"]); notify(what):
-- "status" when the Status tail may have changed; log (common/log.lua's shape).

local num = require("common.num")

local ambient = {}

ambient.BINDING = 6000                 -- the consumer connection (driver.xml)
ambient.CLASS = "AMBIENT_LEVEL"
ambient.COMMAND = "AMBIENT_LIGHT_LEVEL"
ambient.SOURCE_KEY = "syncbox_ambient_source"
ambient.DEFAULT_SOURCE = 400           -- Ambient Light Level (Source) of Control4's keypad dimmers (measured)
ambient.DIM_TRUST_S = 21600            -- a dim reading older than this is no verdict (6 h)
ambient.BIND_SETTLE_MS = 5000          -- the first message within this of a bind is ignored
ambient.REBIND_MS = 30000              -- the re-bind after late init
ambient.BRIGHT_FROM = 50               -- the default of Ambient Bright From [assumed], RM18
ambient.PROPERTY = "Ambient Bright From"
ambient.GROUP_MAX = 32                 -- a longer GROUP is no device id (#214)
ambient.HISTORY_MAX = 8                -- earlier readings kept for snapshot(at) (RC128)
ambient.TIMER = "ambient_rebind"
ambient.ATTENTION = "ambient sensor: no recent reading"
ambient.ATTENTION_LONG = "ambient sensor: the wall device bound to the box has sent no reading the box can use "
	.. "(none since the bind or the driver's start, or a dim one older than 6 h); the sun decides"

local MAX_ID = 2147483647

-- A whole number within lo..hi from a number or a text of digits (trimmed),
-- else nil: no sign, point, exponent or hex.
local function whole(v, lo, hi)
	if type(v) == "string" then
		v = tonumber(v:match("^%s*(%d+)%s*$") or "")
	elseif type(v) == "number" then
		v = num.finite(v)
		if v and v ~= math.floor(v) then
			v = nil
		end
	else
		v = nil
	end
	if v == nil or v < lo or v > hi then
		return nil
	end
	return v
end

local A = {}
A.__index = A

local function call(fn, ...)
	if type(fn) ~= "function" then
		return false, "missing"
	end
	return pcall(fn, ...)
end

function ambient.new(deps)
	deps = type(deps) == "table" and deps or {}
	return setmetatable({
		now_ms = deps.now_ms or function() return C4:GetTime() end,
		arm = deps.arm,
		disarm = deps.disarm,
		device_id = deps.device_id or function() return C4:GetDeviceID() end,
		bound_provider = deps.bound_provider or function(device, binding)
			return C4:GetBoundProviderDevice(device, binding)
		end,
		bind = deps.bind or function(...) return C4:Bind(...) end,
		unbind = deps.unbind or function(...) return C4:Unbind(...) end,
		persist_get = deps.persist_get or function(key) return C4:PersistGetValue(key) end,
		persist_set = deps.persist_set or function(key, value) return C4:PersistSetValue(key, value) end,
		bright_from = deps.bright_from or function() return Properties[ambient.PROPERTY] end,
		notify = deps.notify,
		log = deps.log or require("common.log"),
		device = nil,          -- the bound device's id, once known
		level = nil, at = nil, -- the last reading kept and when it arrived (now_ms)
		history = {},          -- the readings before it, { level, at }, oldest first
		settle_until = nil,    -- the first message before this, after a bind, is ignored
		rebind_armed = false,
	}, A)
end

function A:now()
	local ok, v = call(self.now_ms)
	return ok and num.finite(v) or 0
end

function A:say(what)
	if self.notify then
		call(self.notify, what)
	end
end

-- This device's id, for the consumer side of the bind and the lookups.
function A:me()
	local ok, v = call(self.device_id)
	return ok and whole(v, 1, MAX_ID) or nil
end

-- Director's device bound to the connection, nil when none (or unknown). The
-- page's example returns a device id; a table of id -> name is read too, when
-- it names exactly one device.
function A:provider()
	local me = self:me()
	if not me then
		return nil
	end
	local ok, v = call(self.bound_provider, me, ambient.BINDING)
	if not ok then
		self.log.warn("ambient sensor: Director's bound device could not be read: %s", tostring(v))
		return nil
	end
	if type(v) == "table" then
		local only
		for id in pairs(v) do
			if only ~= nil then
				return nil
			end
			only = id
		end
		v = only
	end
	return whole(v, 1, MAX_ID)
end

-- The output binding persisted for a device: the last bind's, when it was
-- this device's; else the measured default.
function A:source_for(device)
	local ok, v = call(self.persist_get, ambient.SOURCE_KEY)
	if ok and type(v) == "table" and whole(v.device, 1, MAX_ID) == device then
		local binding = whole(v.binding, 1, MAX_ID)
		if binding then
			return binding, "persisted"
		end
	end
	return ambient.DEFAULT_SOURCE, "default"
end

-- A bind to `device` (the dealer's, or the re-bind's): the first message
-- after it is ignored; a reading from another device is forgotten.
function A:bound_to(device)
	if self.device ~= device then
		self.level, self.at, self.history = nil, nil, {}
	end
	self.device = device
	self.settle_until = self:now() + ambient.BIND_SETTLE_MS
end

function A:forget_binding()
	self.device, self.level, self.at, self.settle_until, self.history = nil, nil, nil, nil, {}
end

function A:late_init()
	local provider = self:provider()
	if not provider then
		self.log.debug("ambient sensor: nothing bound to the connection; the sun decides")
		return
	end
	if self.device ~= provider then
		self.device, self.level, self.at, self.settle_until, self.history = provider, nil, nil, nil, {}
	end
	if type(self.arm) ~= "function" then
		self.log.warn("ambient sensor: no timer to make the connection to device %d again after the start", provider)
		return
	end
	local ok, err = call(self.arm, ambient.TIMER, ambient.REBIND_MS, function()
		self:rebind()
	end)
	if ok then
		self.rebind_armed = true
		self.log.debug("ambient sensor: device %d is bound; its connection is made again in %d s", provider,
			ambient.REBIND_MS / 1000)
	else
		self.log.warn("ambient sensor: the re-bind could not be armed: %s", tostring(err))
	end
end

-- The re-bind (RC125): only when Director still says the dealer's device is
-- bound, with the output persisted for that device, else the default.
function A:rebind()
	self.rebind_armed = false
	local provider, me = self:provider(), self:me()
	if not (provider and me) then
		self.log.debug("ambient sensor: nothing bound any more; no re-bind")
		return
	end
	local source, from = self:source_for(provider)
	local unbound, uerr = call(self.unbind, me, ambient.BINDING)
	local bound, berr = call(self.bind, provider, source, me, ambient.BINDING, ambient.CLASS)
	if not (unbound and bound) then
		self.log.warn("ambient sensor: the re-bind failed: %s", tostring(not unbound and uerr or berr))
	end
	local now_bound = self:provider()
	if now_bound then
		self:bound_to(now_bound)
		self.log.info("ambient sensor: the connection to device %d was made again after the driver started (output %d, "
			.. "%s)", now_bound, source, from)
	else
		-- The dealer's binding is gone: the device stays the bound one here,
		-- with no reading, so the Status tail keeps saying the sensor gives
		-- none until the connection is made again in Composer (whose
		-- OnBindingChanged then sets it) or the next start finds none.
		self.level, self.at, self.settle_until, self.history = nil, nil, nil, {}
		self.log.warn("ambient sensor: the connection to device %d is not there after the re-bind (output %d, %s); "
			.. "connect its Ambient Light Level (Source) to the box again in Composer's Connections", provider,
			source, from)
	end
	self:say("status")
end

function A:binding(id_binding, class, bound, other_device, other_binding)
	if whole(id_binding, 0, MAX_ID) ~= ambient.BINDING then
		return false
	end
	if bound then
		local device = whole(other_device, 1, MAX_ID)
		if not device then
			self.log.warn("ambient sensor: a bind with no device id (%s); ignored", tostring(other_device))
			return true
		end
		self:bound_to(device)
		local output = whole(other_binding, 1, MAX_ID)
		if output then
			local ok, stored = call(self.persist_get, ambient.SOURCE_KEY)
			if not (ok and type(stored) == "table" and stored.device == device and stored.binding == output) then
				call(self.persist_set, ambient.SOURCE_KEY, { device = device, binding = output })
			end
		end
		self.log.info("ambient sensor: device %d bound (%s, output %s); waiting for its first reading", device,
			tostring(class), tostring(output))
	else
		self:forget_binding()
		self.log.info("ambient sensor: unbound; the sun decides")
	end
	self:say("status")
	return true
end

function A:ignore(why)
	self.log.debug("ambient sensor: reading ignored: %s", why)
	return false
end

function A:command(a, b)
	local params = a
	if type(a) == "string" then
		if a ~= ambient.COMMAND then
			return false
		end
		params = b
	end
	if type(params) ~= "table" then
		return self:ignore("no parameters")
	end
	local group = params.GROUP
	if group ~= nil and #tostring(group) > ambient.GROUP_MAX then
		return self:ignore("a GROUP that is no device id")
	end
	if not self.device then
		return self:ignore("nothing is bound")
	end
	if group == nil or group == "" then
		return self:ignore("no GROUP")
	end
	if whole(group, 1, MAX_ID) ~= self.device then
		return self:ignore("from another device")
	end
	local level = whole(params.LEVEL, 0, 255)
	if not level then
		return self:ignore("a LEVEL that is not a whole number from 0 to 255")
	end
	local now = self:now()
	if self.settle_until then
		local settling = now < self.settle_until
		self.settle_until = nil
		if settling then
			return self:ignore("the first message after a bind")
		end
	end
	local before = self:snapshot()
	if self.level ~= nil then
		local h = self.history
		h[#h + 1] = { level = self.level, at = self.at }
		if #h > ambient.HISTORY_MAX then
			table.remove(h, 1)
		end
	end
	self.level, self.at = level, now
	self.log.debug("ambient sensor: device %d reads %d", self.device, level)
	if self:snapshot() ~= before then
		self:say("status")
	end
	return true
end

function A:threshold()
	local ok, v = call(self.bright_from)
	return ok and whole(v, 0, 255) or ambient.BRIGHT_FROM
end

-- The last reading received at or before `at` (nil: the newest) and when.
function A:reading_at(at)
	local t = num.finite(at)
	if self.level == nil or t == nil or self.at <= t then
		return self.level, self.at
	end
	for i = #self.history, 1, -1 do
		local r = self.history[i]
		if r.at <= t then
			return r.level, r.at
		end
	end
	return nil
end

function A:snapshot(at)
	if not self.device then
		return nil
	end
	local level, when = self:reading_at(at)
	if level == nil then
		return nil
	end
	if level >= self:threshold() then
		return "bright"
	end
	local age = math.max(0, self:now() - when)
	if age < ambient.DIM_TRUST_S * 1000 then
		return "dim"
	end
	return nil
end

function A:attention(short)
	if not self.device or self:snapshot() ~= nil then
		return nil
	end
	return short == false and ambient.ATTENTION_LONG or ambient.ATTENTION
end

function A:status()
	return {
		bound = self.device ~= nil,
		device = self.device,
		level = self.level,
		age_ms = self.at and math.max(0, self:now() - self.at) or nil,
		verdict = self:snapshot(),
		threshold = self:threshold(),
		rebind = self.rebind_armed,
	}
end

function A:stop()
	self.rebind_armed = false
	if type(self.disarm) == "function" then
		call(self.disarm, ambient.TIMER)
	end
end

return ambient
