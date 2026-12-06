-- The room session's four moments, as the Hue Sync Box driver tells them to
-- the Hue Bridge driver (#613): docs/syncbox-restore-design.md 2.2 (the
-- triggers), 5.7 (the wire, HUE_SYNCBOX_ROOM, which syncbox/link.lua builds)
-- and 5.8b (this module); DD19, DD23; the corner cases RC91 to RC100. The
-- bridge captures the room's light at `room_on` and `user_enable` and puts it
-- back at `room_off` and `user_disable`; nothing else starts or ends either (a
-- film ending, a stream stopping by itself, a stop the driver issued itself).
--
-- It invents no room session of its own: #603's (syncbox/levels.lua,
-- docs/syncbox-levels-design.md 3.1 and 3.4) decides, through its two read-only
-- answers, so the events and the levels cannot diverge:
--   levels:edge(source)   is this signal the room's power edge in this wiring
--                         (3.4's table): "director" (Director's ON or OFF to the
--                         box), "room" (the followed room's state), "stop" (a
--                         Control4 stop that landed, the second output with no
--                         room)
--   levels:off_prior()    is the room positively off right now (room() "off", or
--                         "unknown" with #603's persisted `off`), read BEFORE the
--                         signal clears it
--
--   local t = triggers.new{ send, area, bound, now_ms, ambient, levels, log }
--   t:room(kind, via, first_ms, prior)
--       kind "on" | "off"; via "director" (route.received: ON, SET_INPUT,
--       SET_OUTPUT_INPUT, OFF, called at its top, before av.lua and the levels
--       hear the command), "room" (the followed room behind a receiver),
--       "follow" (the followed room on a second output) or "stop" (a Control4
--       stop that landed, where levels make it the edge); first_ms the first
--       signal's time when the caller knows one earlier than now (the followed
--       room's settle, room.lua's third argument of on_change); prior the
--       followed room's previous kind when the caller has it ("off" says the room
--       was positively off: behind a receiver av.lua already reads the room's new
--       state when the change is reported, so levels:off_prior() alone cannot
--       tell). The followed room's caller passes every change whose new kind is
--       "watch" or "listen" as "on" and every "off" as "off"; this module decides.
--       -> true when an event went out
--   t:user(kind, via)
--       kind "enable" | "disable"; via "navigator" | "programming" (anything else
--       reads "programming"). Called by programming.lua's Start Sync and Stop
--       Sync alone (deps.user), BEFORE the write is queued; the direction is the
--       one the effective state gave there (RC98). -> true when sent
--   t:view() -> "on" | "off" | "unknown"
--       the box's view of the room for HELLO and STATE (`room`): "off" only while
--       levels say the room is positively off (a hello that says off drops a
--       capture taken with the room on, so it is never guessed), "on" after a
--       power-on signal of this run, else "unknown"
--
-- The rules (5.8b; each a spec):
--   * room_on only where the signal is the room's power edge in this wiring
--     (levels:edge of its source: Director's commands in line and behind a
--     receiver with no room that answers, the followed room elsewhere) and only
--     from a room positively off (prior "off", or levels:off_prior()), never from
--     unknown (RC91) and never for a source change while the room is on (RC92).
--     Several signals of one power-on are one event, the first defines `at`
--     (RC93): the first clears the off evidence (av.lua's is_off, the levels'
--     `off`), and a second room_on within SAME_POWER_ON_MS with no off edge
--     between is not sent either. `at` is first_ms when it is a time at most
--     FIRST_MAX_MS before now, else now.
--   * room_off at the edge #603 defines per wiring (levels:edge). On a second
--     output with no room the edge is a Control4 stop that landed, which the
--     user_disable sent when its write was queued already told: a "stop" edge
--     sends room_off only when no user_disable was told since the last capture
--     trigger (Apply Sync Settings with Stop, which is not Start or Stop Sync),
--     so one stop is one event, never two. A DISCONNECT_OUTPUT is no signal here.
--   * user_enable and user_disable at once, with `via` as given.
--   * Every event carries `ambient` = deps.ambient(at) when it gives "bright" or
--     "dim" (the wall sensor's verdict, syncbox/ambient.lua's snapshot), and is
--     sent only while deps.area() names an area and deps.bound() says a bridge is
--     bound. The room's view changes with the signal whether or not anything was
--     sent. No state of its own is persisted (#603's `off` is).
--
-- deps (send required; each called under pcall):
--   send(event, info) -> bool   builds and sends HUE_SYNCBOX_ROOM through the link
--                               (link:room(event, info, link_ids())); info = { at, via,
--                               ambient }
--   area() -> area id | nil     the box's entertainment area (model.area); nil: nothing sent
--   bound() -> bool             a Hue Bridge is bound (st.bridge); missing: the send decides
--   now_ms() -> epoch ms        C4:GetTime (default: C4:GetTime, else os.time() * 1000)
--   ambient(at) -> "bright" | "dim" | nil   optional
--   levels                      the syncbox/levels.lua object (edge, off_prior)
--   log                         common/log.lua's shape
--
-- Placeholders only in specs and examples (CLAUDE.md, Licensing).

local num = require("common.num")

local triggers = {}

-- A second room_on this soon after one, with no off edge between, is the same power-on (RC93).
triggers.SAME_POWER_ON_MS = 5000
-- The oldest first signal taken as `at`: the followed room's settle is at most room.SETTLE_MAX_MS (4 s).
triggers.FIRST_MAX_MS = 10000

-- The callers' `via` and the levels' source each stands for.
triggers.SOURCES = { director = "director", room = "room", follow = "room", stop = "stop" }

local KINDS = { on = true, off = true }
local VERDICTS = { bright = true, dim = true }

local T = {}
T.__index = T

function triggers.new(deps)
	deps = deps or {}
	if type(deps.send) ~= "function" then
		error("triggers.new: a send function is required", 2)
	end
	return setmetatable({
		deps = deps,
		log = deps.log or require("common.log"),
		state = nil,       -- "on" | "off" | nil: the room as this run's signals left it
		on_at = nil,       -- ms of the last room_on sent, until an off edge
		disabled = false,  -- a user_disable was told since the last capture trigger
	}, T)
end

-- Dependencies ----------------------------------------------------------------------------------

-- true and the value, or false (missing, or it raised: logged).
function T:_call(name, ...)
	local fn = self.deps[name]
	if type(fn) ~= "function" then
		return false
	end
	local ok, value = pcall(fn, ...)
	if not ok then
		self.log.warn("triggers: %s() failed: %s", name, tostring(value))
		return false
	end
	return true, value
end

function T:_now()
	local ok, ms = self:_call("now_ms")
	if not ok then
		if type(self.deps.now_ms) ~= "function" and C4 ~= nil and type(C4.GetTime) == "function" then
			local fine, v = pcall(C4.GetTime, C4)
			ms = fine and v or nil
		end
	end
	return num.finite(ms) or os.time() * 1000
end

-- levels:<method>(...) under pcall; false when there is no levels object or it raised.
function T:_levels(method, ...)
	local l = self.deps.levels
	if type(l) ~= "table" or type(l[method]) ~= "function" then
		return false
	end
	local ok, value = pcall(l[method], l, ...)
	if not ok then
		self.log.warn("triggers: levels:%s() failed: %s", method, tostring(value))
		return false
	end
	return value == true
end

function T:_ambient(at)
	local ok, v = self:_call("ambient", at)
	return ok and VERDICTS[v] and v or nil
end

-- `first_ms` when it is a time no later than now and at most FIRST_MAX_MS before it, else now.
local function first_of(first_ms, now)
	local n = num.finite(first_ms)
	if n ~= nil and n <= now and now - n <= triggers.FIRST_MAX_MS then
		return n
	end
	return now
end

-- One event to the bridge: only with an area and a bridge bound.
function T:_emit(event, at, via)
	local got, area = self:_call("area")
	if not got or area == nil or area == "" then
		self.log.debug("triggers: %s (via %s) not told: the box has no entertainment area", event, via)
		return false
	end
	if type(self.deps.bound) == "function" then
		local ok, bound = self:_call("bound")
		if not ok or not bound then
			self.log.debug("triggers: %s (via %s) not told: no Hue Bridge bound", event, via)
			return false
		end
	end
	local info = { at = at, via = via, ambient = self:_ambient(at) }
	local ok, sent = self:_call("send", event, info)
	if not ok or sent == false then
		self.log.debug("triggers: %s (via %s) not told: the send did not go out", event, via)
		return false
	end
	self.log.info("triggers: %s told to the Hue Bridge (via %s%s)", event, via,
		info.ambient and (", the room " .. info.ambient) or "")
	return true
end

-- Entry points ----------------------------------------------------------------------------------

function T:room(kind, via, first_ms, prior)
	local ok, sent = pcall(self._room, self, kind, via, first_ms, prior)
	if not ok then
		self.log.error("triggers: room failed: %s", tostring(sent))
		return false
	end
	return sent == true
end

function T:user(kind, via)
	local ok, sent = pcall(self._user, self, kind, via)
	if not ok then
		self.log.error("triggers: user failed: %s", tostring(sent))
		return false
	end
	return sent == true
end

function T:view()
	if self:_levels("off_prior") then
		return "off"
	end
	return self.state == "on" and "on" or "unknown"
end

-- The room's power ---------------------------------------------------------------------------------

function T:_room(kind, via, first_ms, prior)
	local source = triggers.SOURCES[via]
	if not KINDS[kind] or not source then
		self.log.debug("triggers: %s %s is no room signal", tostring(kind), tostring(via))
		return false
	end
	if not self:_levels("edge", source) then
		self.log.debug("triggers: the room %s by %s is not the room's power edge in this wiring", kind, via)
		return false
	end
	local now = self:_now()
	if kind == "on" then
		return self:_room_on(via, first_ms, prior, now)
	end
	self.on_at = nil
	if source == "stop" then
		-- The second output with no room (3.4's last row): the stop that landed is Control4's own,
		-- which Start and Stop Sync told as user_disable when it was queued.
		if self.disabled then
			self.log.debug("triggers: the stop that landed was told as user_disable already: once, not twice")
			return false
		end
		return self:_emit("room_off", now, via)
	end
	self.state = "off"
	return self:_emit("room_off", now, via)
end

function T:_room_on(via, first_ms, prior, now)
	local was_off = prior == "off" or self:_levels("off_prior")
	if not was_off then
		self.state = "on"
		self.log.debug("triggers: the room is on (%s) but was not known to be off: no room_on (RC91, RC92)", via)
		return false
	end
	if self.state == "on" and self.on_at ~= nil and now - self.on_at >= 0
		and now - self.on_at < triggers.SAME_POWER_ON_MS then
		self.log.debug("triggers: the room on (%s) %d ms after a room_on: one power-on (RC93)", via, now - self.on_at)
		return false
	end
	self.state, self.on_at, self.disabled = "on", now, false
	return self:_emit("room_on", first_of(first_ms, now), via)
end

-- The user's start and stop --------------------------------------------------------------------------

function T:_user(kind, via)
	local event = (kind == "enable" and "user_enable") or (kind == "disable" and "user_disable") or nil
	if not event then
		self.log.debug("triggers: %s is no start or stop of a sync", tostring(kind))
		return false
	end
	via = via == "navigator" and "navigator" or "programming"
	self.disabled = event == "user_disable"
	return self:_emit(event, self:_now(), via)
end

return triggers
