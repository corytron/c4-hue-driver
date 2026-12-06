-- bridge/daylight.lua: is the room bright or dim, for the sync box restore
-- (#613; docs/syncbox-restore-design.md 2.6, 5.2, DD1, DD2, DD13, the owner's
-- A3). When no scene covered a lamp that synced, the restore turns it off in
-- a bright room and to a warm white in a dim or dark one; this module gives
-- that verdict, once per room per restore, and never the lamps' commands.
--
-- The sources, in the owner's order (A3, DD2), the first usable one deciding:
--   1. the Control4 wall device's ambient sensor the dealer bound to the sync
--      box: the box judges its own reading and sends `ambient` = "bright" or
--      "dim" with each trigger (syncbox/ambient.lua); source "wall sensor";
--   2. a Hue light sensor in the lamp's room (`room_lux`, ROOM_BRIGHT_LUX);
--      source "light sensor";
--   3. the outdoor Hue sensor (`out_lux`, OUTDOOR_BRIGHT_LUX); source
--      "outdoor sensor". Sources 2 and 3 are built and tested but ship off:
--      while USE_HUE_SENSORS is false (the shipped value, until RM9 measures
--      the thresholds; OQ21) both are ignored;
--   4. the sun: bright from SUN_MARGIN_MIN after sunrise until SUN_MARGIN_MIN
--      before the sunset after it (dark from 30 minutes before sunset to 30
--      minutes after sunrise, A3); source "sun";
--   5. no usable location (unset, unparsable, out of range, 0 and 0) or a
--      controller clock before 2020: STAND_IN by the controller's local
--      clock (07:00 and 19:00) with the same margins; source "clock".
--
-- How a sensor's two readings combine (DD1, 2.6): at the "capture" phase
-- (before the film) a sensor's own reading is the answer. At the "return"
-- phase a dim reading is dim (the screen and the lamps' frozen last frame
-- only add light); a bright one is bright only when the capture's reading
-- from the same sensor (`pre`, whose `source` names it) was bright, dim when
-- that reading was dim, and with no reading from that sensor before the film
-- (a first-sight capture, a sensor that appeared later) the next source down
-- decides. `ambient` is already the box's verdict, taken as bright or dim as
-- given; anything else in it is no reading.
--
-- The sun is worked out here, on the controller, in epoch seconds (as
-- os.time() gives them, UTC-based), so the time zone and daylight saving
-- never matter: the solar part is the owner's own Modern Forms `fan/sun.lua`
-- (Apache-2.0, NOAA's public solar equations, no Snap One code), rewritten
-- for this module. From the Julian century the sun's mean longitude and
-- anomaly give its apparent longitude, which with the corrected obliquity
-- gives its declination and the equation of time; the sun is up while its
-- centre is above -0.833 degrees (refraction and the sun's radius). Each
-- event is found by iteration from the meridian's mean noon until it moves by
-- less than a second. Latitude is north positive, longitude east positive.
-- The location is read through C4:GetProjectProperty("Latitude") and
-- ("Longitude") [verified: SDK docs-driverworks-api 24_properties/
-- _2-GetProjectProperty.md, OS 3.0.0; the value's form, decimal degrees as
-- text, is assumed, as tests/helpers/fake_c4.lua says] at every call, never
-- cached, so a dealer's change applies at once; the lower-case names are
-- tried too, as the retired periods.lua did.
--
-- The Scheduler agent (DD13, AP6): while USE_AGENT is true and the driver
-- passes `ask_agent`, d:sun first asks it for the day's sunrise and sunset
-- (the reply's `sunrise` and `sunset` elements, each with an `hour` and a
-- `minute`; AGENT_CLOCK "local" reads them by the controller's clock, as
-- Snap One's own library compares them, [assumed] until AP6, "utc" as UTC).
-- A sensible answer (both times, a sunrise before a sunset) is used with the
-- margins; the calculation still runs as its cross-check, and when the two
-- differ by more than AGENT_DIFF_MIN one log line says so (no value). An
-- unusable answer falls back to the calculation. The agent works from the
-- same project location (FUND 28_api_specific_info/_1-GEOLOCATION.md), so
-- without a usable location the stand-in decides whatever the agent says.
--
-- Privacy: the location is the house's. No coordinate, sunrise or sunset
-- time ever appears in a log line or in any text this module returns; the
-- texts name only the source.
--
--   local daylight = require("bridge.daylight")
--   daylight.location(lat_text, lon_text) -> lat, lon | nil, reason
--        plain decimal text (or numbers), trimmed, with an optional sign; the
--        reason is one English sentence that never echoes the value
--   daylight.events(lat, lon, epoch) -> sorted { { at = <epoch s>, kind = "rise" | "set" }, ... }
--        every sunrise and sunset within the UTC day of epoch and the days on
--        either side of it; a day of polar day or polar night has none
--   daylight.bright(lat, lon, epoch, lag_s, lead_s) -> bright, next_change | nil, polar | nil
--        bright when some sunrise + lag_s <= epoch < the sunset after it -
--        lead_s; a day on which sunrise + lag_s is not before sunset - lead_s
--        has no window and reads dark (RC96); where no sunrise and sunset
--        bracket epoch (polar day or night, or the days at the edge of one)
--        the sun's altitude decides whether it is up, and polar says "day" or
--        "night". next_change is the next moment the answer flips, nil when
--        the events in reach do not tell. The margins are clamped to 0..6 h.
--   local d = daylight.new{ get_property = fn(name) -> string | nil,  -- default C4:GetProjectProperty
--                           now = fn() -> epoch seconds,              -- default os.time
--                           ask_agent = fn(day, month, year) -> xml | nil,  -- nil: not used
--                           log = common.log }
--   d:sun(t) -> { bright = bool, source = "sun" | "clock", polar = nil | "day" | "night" }
--   d:verdict{ phase = "capture" | "return", ambient = "bright" | "dim" | nil,
--              room_lux = n | nil, out_lux = n | nil,
--              pre = { bright, source, sensor } | nil, now = t | nil }
--        -> { bright = bool, source = "wall sensor" | "light sensor" | "outdoor sensor" | "sun" | "clock",
--             sensor = bool }
--        a phase other than "capture" is read as "return" (a reading that
--        cannot prove bright falls to the next source); `sensor` is true when
--        the answer rested on a sensor
--
-- Every dependency is called under pcall; a get_property that raises reads
-- as an unset location, a now() that gives no number as the stand-in.

local daylight = {}

daylight.ROOM_BRIGHT_LUX = 100      -- a Hue sensor in the lamp's room (2.6 source 2) [assumed], RM9
daylight.OUTDOOR_BRIGHT_LUX = 400   -- the outdoor Hue sensor (2.6 source 3), the lux of sunset [assumed]
daylight.USE_HUE_SENSORS = false    -- sources 2 and 3 ship off until RM9 measures them (DD2, OQ21)
daylight.SUN_MARGIN_MIN = 30        -- A3: dark from 30 min before sunset to 30 min after sunrise
daylight.STAND_IN = { sunrise = 420, sunset = 1140 } -- local minutes after midnight: 07:00, 19:00
daylight.USE_AGENT = false          -- the Scheduler agent's times first, only after AP6 passes (DD13)
daylight.AGENT_DIFF_MIN = 10        -- agent and calculation further apart than this: one log line
daylight.AGENT_CLOCK = "local"      -- the agent's hour and minute: "local" [assumed until AP6] or "utc"
daylight.LUX_MAX = 100000           -- a Hue lux reading above this is no reading (2.6)
daylight.CLOCK_FLOOR = 1577836800   -- 2020-01-01 00:00 UTC: a clock before it is not trusted
daylight.AGENT_XML_MAX = 8192       -- the most of the agent's reply that is read

local RAD = math.pi / 180
local DAY = 86400
local HORIZON = -0.833           -- degrees of altitude: the sun's centre at the horizon (NOAA)
local S_PER_DEGREE = 240         -- a degree of hour angle is four minutes of time
local JD_EPOCH = 2440587.5       -- 1970-01-01 00:00 UTC as a Julian day
local JD_2000 = 2451545          -- J2000.0
local ITERATIONS = 6
local MARGIN_MAX = 6 * 3600

local sin, cos, tan, asin, acos, floor = math.sin, math.cos, math.tan, math.asin, math.acos, math.floor

local function finite(x)
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- The solar part ------------------------------------------------------------

-- The sun's declination (radians) and the equation of time (minutes) at an
-- instant.
local function position(epoch)
	local t = (epoch / DAY + JD_EPOCH - JD_2000) / 36525 -- Julian centuries since J2000.0
	local mean_long = (280.46646 + t * (36000.76983 + t * 0.0003032)) % 360
	local anomaly = (357.52911 + t * (35999.05029 - t * 0.0001537)) * RAD
	local ecc = 0.016708634 - t * (0.000042037 + t * 0.0000001267)
	local centre = sin(anomaly) * (1.914602 - t * (0.004817 + t * 0.000014))
		+ sin(2 * anomaly) * (0.019993 - t * 0.000101)
		+ sin(3 * anomaly) * 0.000289
	local node = (125.04 - 1934.136 * t) * RAD
	local apparent = (mean_long + centre - 0.00569 - 0.00478 * sin(node)) * RAD
	local seconds = 21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))
	local obliquity = (23 + (26 + seconds / 60) / 60 + 0.00256 * cos(node)) * RAD
	local declination = asin(sin(obliquity) * sin(apparent))
	local y = tan(obliquity / 2) ^ 2
	local l2 = 2 * mean_long * RAD
	local eot = y * sin(l2) - 2 * ecc * sin(anomaly) + 4 * ecc * y * sin(anomaly) * cos(l2)
		- 0.5 * y * y * sin(2 * l2) - 1.25 * ecc * ecc * sin(2 * anomaly)
	return declination, 4 * eot / RAD
end

-- The hour angle (degrees) of the horizon crossing, nil when the sun stays up
-- (polar day) or down (polar night) at this declination.
local function crossing(lat_r, declination)
	local x = (cos((90 - HORIZON) * RAD) - sin(lat_r) * sin(declination)) / (cos(lat_r) * cos(declination))
	if not (x >= -1 and x <= 1) then
		return nil
	end
	return acos(x) / RAD
end

-- The sunrise (sign -1) or sunset (+1) of solar day k, whose mean noon on this
-- meridian is near k * DAY + 12 h - lon * 4 min, as an epoch; nil when the sun
-- does not cross.
local function event(k, lat_r, lon, sign)
	local mean_noon = k * DAY + DAY / 2 - lon * S_PER_DEGREE
	local at = mean_noon
	for _ = 1, ITERATIONS do
		local declination, eot = position(at)
		local ha = crossing(lat_r, declination)
		if not ha then
			return nil
		end
		local next_at = mean_noon - eot * 60 + sign * ha * S_PER_DEGREE
		local moved = next_at - at
		at = next_at
		if moved < 1 and moved > -1 then
			break
		end
	end
	return at
end

-- The sun's altitude (degrees) at an instant.
local function altitude(lat, lon, epoch)
	local declination, eot = position(epoch)
	local solar_minutes = (epoch % DAY) / 60 + eot + 4 * lon
	local hour_angle = (solar_minutes / 4 - 180) * RAD
	local lat_r = lat * RAD
	local s = sin(lat_r) * sin(declination) + cos(lat_r) * cos(declination) * cos(hour_angle)
	if s > 1 then
		s = 1
	elseif s < -1 then
		s = -1
	end
	return asin(s) / RAD
end

-- A plain decimal number from a property text: an optional sign, digits with
-- an optional point; nothing else (no comma, exponent, hex, "nan" or "inf").
-- Returns the number, or nil and "empty" or "nan".
local function decimal(text)
	if type(text) == "number" then
		if finite(text) then
			return text
		end
		return nil, "nan"
	end
	if type(text) ~= "string" then
		return nil, "empty"
	end
	local trimmed = text:match("^%s*(.-)%s*$")
	if trimmed == "" then
		return nil, "empty"
	end
	local sign, whole, fraction = trimmed:match("^([+-]?)(%d*)%.?(%d*)$")
	if not sign or (whole == "" and fraction == "") then
		return nil, "nan"
	end
	local value = tonumber((whole ~= "" and whole or "0") .. "." .. (fraction ~= "" and fraction or "0"))
	if not value then
		return nil, "nan"
	end
	return sign == "-" and -value or value
end

local PROBLEM = {
	empty = "The project's %s is not set.",
	nan = "The project's %s is not a plain decimal number.",
}

function daylight.location(lat_text, lon_text)
	local lat, lat_problem = decimal(lat_text)
	if not lat then
		return nil, PROBLEM[lat_problem]:format("latitude")
	end
	local lon, lon_problem = decimal(lon_text)
	if not lon then
		return nil, PROBLEM[lon_problem]:format("longitude")
	end
	if lat > 90 or lat < -90 then
		return nil, "The project's latitude is outside -90 to 90 degrees."
	end
	if lon > 180 or lon < -180 then
		return nil, "The project's longitude is outside -180 to 180 degrees."
	end
	if lat == 0 and lon == 0 then
		return nil, "The project's location is 0, 0, which means it was never set."
	end
	return lat, lon
end

local function earlier(a, b)
	if a.at ~= b.at then
		return a.at < b.at
	end
	return a.kind < b.kind
end

-- Solar days two either side are worked out, since an event of one can fall
-- in a neighbouring UTC day; each is kept only if it lies within the three
-- UTC days.
function daylight.events(lat, lon, epoch)
	local list = {}
	if not (finite(lat) and finite(lon) and finite(epoch)) then
		return list
	end
	local day = floor(epoch / DAY)
	local first, last = (day - 1) * DAY, (day + 2) * DAY
	local lat_r = lat * RAD
	for k = day - 2, day + 2 do
		for sign = -1, 1, 2 do
			local at = event(k, lat_r, lon, sign)
			if at then
				at = floor(at + 0.5)
				if at >= first and at < last then
					list[#list + 1] = { at = at, kind = sign < 0 and "rise" or "set" }
				end
			end
		end
	end
	table.sort(list, earlier)
	return list
end

local function margin(s)
	if not finite(s) then
		return 0
	end
	return math.max(0, math.min(MARGIN_MAX, floor(s)))
end

-- The first bright window that opens after epoch: a sunrise paired with the
-- set right after it, sunrise + lag before set - lead; a sunrise with nothing
-- after it in reach keeps the sun up past the list's end.
local function next_window(list, epoch, lag, lead)
	for i, ev in ipairs(list) do
		if ev.kind == "rise" and ev.at + lag > epoch then
			local s = list[i + 1]
			if not s then
				return ev.at + lag
			end
			if s.kind == "set" and ev.at + lag < s.at - lead then
				return ev.at + lag
			end
		end
	end
	return nil
end

function daylight.bright(lat, lon, epoch, lag_s, lead_s)
	if not (finite(lat) and finite(lon) and finite(epoch)) then
		return false, nil, nil
	end
	local lag, lead = margin(lag_s), margin(lead_s)
	local list = daylight.events(lat, lon, epoch)
	local p, n
	for _, ev in ipairs(list) do
		if ev.at <= epoch then
			p = ev
		elseif not n then
			n = ev
		end
	end
	if p and n and p.kind ~= n.kind then
		-- Bracketed: each sunrise is paired with the sunset after it (RC96:
		-- shifting the events one by one would read bright after a short
		-- day's sunset).
		if p.kind == "rise" then
			local from, to = p.at + lag, n.at - lead
			if from < to and epoch >= from and epoch < to then
				return true, to, nil
			end
		end
		return false, next_window(list, epoch, lag, lead), nil
	end
	-- Not bracketed (polar day or night, or the few days at the edge of one,
	-- where an event may have no partner): the sun's altitude says whether it
	-- is up, and the events in reach set the margins.
	local up = altitude(lat, lon, epoch) > HORIZON
	local polar = up and "day" or "night"
	if not up then
		return false, next_window(list, epoch, lag, lead), polar
	end
	local from = (p and p.kind == "rise") and p.at + lag or nil
	local to = (n and n.kind == "set") and n.at - lead or nil
	if from and to and from >= to then
		return false, next_window(list, epoch, lag, lead), polar
	end
	if from and epoch < from then
		return false, from, polar
	end
	if to and epoch >= to then
		return false, next_window(list, epoch, lag, lead), polar
	end
	return true, to, polar
end

-- Days from 1970-01-01 to a date of the proleptic Gregorian calendar (for the
-- agent's times read as UTC).
local function days_from_civil(y, m, d)
	if m <= 2 then
		y = y - 1
	end
	local era = floor(y / 400)
	local yoe = y - era * 400
	local doy = floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
	local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

-- The module ----------------------------------------------------------------

local Daylight = {}
Daylight.__index = Daylight

local function project_property(name)
	return C4:GetProjectProperty(name)
end

function daylight.new(deps)
	deps = type(deps) == "table" and deps or {}
	return setmetatable({
		get_property = deps.get_property or project_property,
		now = deps.now or os.time,
		ask_agent = deps.ask_agent,
		log = deps.log or require("common.log"),
		said = {},   -- the stand-in reasons logged once
		differed = nil, -- the agent's day the difference was logged for
	}, Daylight)
end

-- The first value among the names that is set (not nil, not empty).
function Daylight:property(names)
	for _, name in ipairs(names) do
		local ok, v = pcall(self.get_property, name)
		if ok and v ~= nil and v ~= "" then
			return v
		end
	end
	return nil
end

function Daylight:say_once(key, fmt, ...)
	if self.said[key] then
		return
	end
	self.said[key] = true
	self.log.warn(fmt, ...)
end

-- The stand-in hours by the controller's local clock.
local function stand_in(t)
	local ok, d
	if finite(t) then
		ok, d = pcall(os.date, "*t", floor(t))
	end
	if not (ok and type(d) == "table") then
		ok, d = pcall(os.date, "*t")
	end
	local m = (ok and type(d) == "table") and (d.hour * 60 + d.min) or 0
	local stand = type(daylight.STAND_IN) == "table" and daylight.STAND_IN or {}
	local rise, set = tonumber(stand.sunrise) or 420, tonumber(stand.sunset) or 1140
	local margin_min = margin(daylight.SUN_MARGIN_MIN * 60) / 60
	local from, to = rise + margin_min, set - margin_min
	return { bright = from < to and m >= from and m < to, source = "clock" }
end

-- An hour and minute from the agent's reply, for one element.
local function hour_minute(xml, tag)
	local part = xml:match("<" .. tag .. "[^>]*>(.-)</" .. tag .. ">")
	if not part then
		return nil
	end
	local h = tonumber(part:match("<hour[^>]*>%s*(%d+)%s*</hour>") or "")
	local m = tonumber(part:match("<minute[^>]*>%s*(%d+)%s*</minute>") or "")
	if not (h and m) or h > 23 or m > 59 then
		return nil
	end
	return h, m
end

-- The calculated event of a kind nearest a time, from the list.
local function nearest(list, kind, at)
	local best
	for _, ev in ipairs(list) do
		if ev.kind == kind and (not best or math.abs(ev.at - at) < math.abs(best - at)) then
			best = ev.at
		end
	end
	return best
end

-- The Scheduler agent's verdict, or nil when it gives no usable answer.
function Daylight:agent(t, lat, lon, lag)
	local utc = daylight.AGENT_CLOCK == "utc"
	local ok, d = pcall(os.date, utc and "!*t" or "*t", floor(t))
	if not (ok and type(d) == "table") then
		return nil
	end
	local asked, xml = pcall(self.ask_agent, d.day, d.month, d.year)
	if not asked or type(xml) ~= "string" or xml == "" then
		self.log.debug("daylight: the Scheduler agent gave no sunrise and sunset; the calculation decides")
		return nil
	end
	xml = xml:sub(1, daylight.AGENT_XML_MAX)
	local rise_h, rise_m = hour_minute(xml, "sunrise")
	local set_h, set_m = hour_minute(xml, "sunset")
	local rise, set
	if rise_h and set_h then
		if utc then
			local base = days_from_civil(d.year, d.month, d.day) * DAY
			rise, set = base + rise_h * 3600 + rise_m * 60, base + set_h * 3600 + set_m * 60
		else
			local okr, r = pcall(os.time, { year = d.year, month = d.month, day = d.day, hour = rise_h, min = rise_m,
				sec = 0 })
			local oks, s = pcall(os.time, { year = d.year, month = d.month, day = d.day, hour = set_h, min = set_m,
				sec = 0 })
			rise, set = okr and finite(r) and r or nil, oks and finite(s) and s or nil
		end
	end
	if not (rise and set and rise < set) then
		self.log.debug("daylight: the Scheduler agent's answer is not a sunrise before a sunset; the calculation decides")
		return nil
	end
	-- The cross-check: the calculation's events nearest the agent's.
	local list = daylight.events(lat, lon, t)
	local calc_rise, calc_set = nearest(list, "rise", rise), nearest(list, "set", set)
	local allowed = (tonumber(daylight.AGENT_DIFF_MIN) or 10) * 60
	if not (calc_rise and calc_set and math.abs(calc_rise - rise) <= allowed and math.abs(calc_set - set) <= allowed) then
		local key = string.format("%d-%d-%d", d.year, d.month, d.day)
		if self.differed ~= key then
			self.differed = key
			self.log.warn("daylight: the Scheduler agent's sunrise or sunset differs from the calculation by more "
				.. "than %d minutes; the agent's are used", allowed / 60)
		end
	end
	local from, to = rise + lag, set - lag
	return { bright = from < to and t >= from and t < to, source = "sun" }
end

function Daylight:sun(t)
	if not finite(t) then
		local ok, v = pcall(self.now)
		t = ok and finite(v) and v or nil
	end
	if not t or t < daylight.CLOCK_FLOOR then
		self:say_once("clock", "daylight: the controller's clock is not set; the stand-in hours decide")
		return stand_in(t)
	end
	local lat, lon = daylight.location(self:property({ "Latitude", "latitude" }),
		self:property({ "Longitude", "longitude" }))
	if not lat then
		-- lon is the reason: one sentence that never holds the value.
		self:say_once(lon, "daylight: %s The stand-in hours decide.", lon)
		return stand_in(t)
	end
	local lag = margin(daylight.SUN_MARGIN_MIN * 60)
	if daylight.USE_AGENT and self.ask_agent then
		local answer = self:agent(t, lat, lon, lag)
		if answer then
			return answer
		end
	end
	local bright, _, polar = daylight.bright(lat, lon, t, lag, lag)
	return { bright = bright, source = "sun", polar = polar }
end

local function lux(v)
	if not finite(v) or v < 0 or v > daylight.LUX_MAX then
		return nil
	end
	return v
end

local function pre_reading(pre)
	if type(pre) ~= "table" or type(pre.bright) ~= "boolean" or type(pre.source) ~= "string"
		or pre.sensor == false then
		return nil
	end
	return pre
end

function Daylight:verdict(args)
	args = type(args) == "table" and args or {}
	local capture = args.phase == "capture"
	local readings = {}
	if args.ambient == "bright" or args.ambient == "dim" then
		readings[#readings + 1] = { source = "wall sensor", bright = args.ambient == "bright" }
	end
	if daylight.USE_HUE_SENSORS then
		local room = lux(args.room_lux)
		if room then
			readings[#readings + 1] = { source = "light sensor", bright = room >= daylight.ROOM_BRIGHT_LUX }
		end
		local out = lux(args.out_lux)
		if out then
			readings[#readings + 1] = { source = "outdoor sensor", bright = out >= daylight.OUTDOOR_BRIGHT_LUX }
		end
	end
	local pre = pre_reading(args.pre)
	for _, r in ipairs(readings) do
		if capture or not r.bright then
			return { bright = r.bright, source = r.source, sensor = true }
		end
		if pre and pre.source == r.source then
			return { bright = pre.bright, source = r.source, sensor = true }
		end
		-- Bright now with no reading of this sensor before the film: the
		-- sync's own light may have raised it, so the next source decides.
	end
	local sun = self:sun(args.now)
	return { bright = sun.bright, source = sun.source, sensor = false }
end

return daylight
