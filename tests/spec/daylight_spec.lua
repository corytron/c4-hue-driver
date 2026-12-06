-- bridge/daylight.lua: bright or dim for the sync box restore (#613,
-- docs/syncbox-restore-design.md 2.6, 5.2, 6.2 B, DD1, DD2, DD13, A3; RC96).
--
-- The solar equations are checked against another method written here from
-- another source and never shipped, as the owner's Modern Forms sun spec does:
-- the US Naval Observatory's sunrise and sunset algorithm from its "Almanac
-- for Computers" (1990). Dates become epoch seconds through a civil-calendar
-- day count, so nothing here depends on the machine's time zone, and one test
-- runs the module under several time zones to show its answers do not either.
-- Every coordinate is a plain grid value, nobody's home.

local fake = require("helpers.fake_c4")

local DAY, HOUR, MINUTE = 86400, 3600, 60
local RAD = math.pi / 180
local HORIZON = -0.833
local TOLERANCE = 3 * MINUTE
local LAT, LON = "52.25", "13.75" -- the placeholder project location, as Director gives it (text)

local function days(y, m, d)
	if m <= 2 then
		y = y - 1
	end
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

local function utc(y, m, d, h, mi, s)
	return days(y, m, d) * DAY + (h or 0) * HOUR + (mi or 0) * MINUTE + (s or 0)
end

local function stamp(epoch)
	return os.date("!%Y-%m-%d %H:%M:%S", epoch)
end

-- The USNO "Almanac for Computers" (1990) sunrise or sunset of a date, as an
-- epoch, or nil when the sun does not cross the horizon; it works in local
-- mean time and the day of the year.
local function usno(lat, lon, y, m, d, rising)
	local n = days(y, m, d) - days(y, 1, 1) + 1
	local lon_hours = lon / 15
	local t = n + ((rising and 6 or 18) - lon_hours) / 24
	local anomaly = 0.9856 * t - 3.289
	local long = (anomaly + 1.916 * math.sin(anomaly * RAD) + 0.020 * math.sin(2 * anomaly * RAD) + 282.634) % 360
	local ra = (math.atan(0.91764 * math.tan(long * RAD)) / RAD) % 360
	ra = (ra + math.floor(long / 90) * 90 - math.floor(ra / 90) * 90) / 15
	local sin_dec = 0.39782 * math.sin(long * RAD)
	local cos_dec = math.cos(math.asin(sin_dec))
	local cos_h = (math.cos((90 - HORIZON) * RAD) - sin_dec * math.sin(lat * RAD)) / (cos_dec * math.cos(lat * RAD))
	if cos_h > 1 or cos_h < -1 then
		return nil
	end
	local h = math.acos(cos_h) / RAD
	if rising then
		h = 360 - h
	end
	local local_mean = (h / 15 + ra - 0.06571 * t - 6.622) % 24
	return days(y, m, d) * DAY + (local_mean - lon_hours) * HOUR
end

local function range(from, to, step)
	local list = {}
	for x = from, to, step do
		list[#list + 1] = x
	end
	return list
end

-- A log that keeps every line, at every level.
local function capture_log()
	local lines = {}
	local function sink(level)
		return function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			lines[#lines + 1] = level .. " " .. (ok and msg or tostring(fmt))
		end
	end
	return { lines = lines, debug = sink("debug"), info = sink("info"), warn = sink("warn"), error = sink("error"),
		always = sink("always") }
end

describe("bridge/daylight.lua (#613)", function()
	local daylight

	before_each(function()
		package.loaded["bridge.daylight"] = nil
		daylight = require("bridge.daylight")
	end)

	after_each(function()
		package.loaded["bridge.daylight"] = nil
	end)

	-- The module's event of a kind nearest `near`.
	local function nearest(lat, lon, kind, near)
		local best
		for _, ev in ipairs(daylight.events(lat, lon, near)) do
			if ev.kind == kind and (not best or math.abs(ev.at - near) < math.abs(best - near)) then
				best = ev.at
			end
		end
		return best
	end

	-- The sunrise of a UTC date (the last before the meridian's noon) and the
	-- sunset after it.
	local function sun_day(lat, lon, y, m, d)
		local noon = utc(y, m, d, 12) - lon * 240
		local rise, set
		for _, ev in ipairs(daylight.events(lat, lon, noon)) do
			if ev.kind == "rise" and ev.at <= noon then
				rise = ev.at
			elseif ev.kind == "set" and ev.at > noon and not set then
				set = ev.at
			end
		end
		return rise, set
	end

	local function compare(lats, lons, dates)
		local worst, where, misses, count = 0, "nowhere", {}, 0
		for _, lat in ipairs(lats) do
			for _, lon in ipairs(lons) do
				for _, date in ipairs(dates) do
					for _, kind in ipairs({ "rise", "set" }) do
						local label = string.format("%s at %g, %g on %d-%02d-%02d", kind, lat, lon, date[1], date[2], date[3])
						local expected = usno(lat, lon, date[1], date[2], date[3], kind == "rise")
						local got = expected and nearest(lat, lon, kind, expected)
						if not expected or not got or math.abs(got - expected) > HOUR then
							misses[#misses + 1] = label
						else
							count = count + 1
							local diff = math.abs(got - expected)
							if diff > worst then
								worst, where = diff, label
							end
						end
					end
				end
			end
		end
		return worst, where, misses, count
	end

	describe("the spec's own calendar", function()
		it("counts days from 1970 and knows the leap years", function()
			assert.equal(0, days(1970, 1, 1))
			assert.equal(10957, days(2000, 1, 1))
			assert.equal("2026-12-05 00:00:00", stamp(utc(2026, 12, 5)))
			assert.equal(2, days(2028, 3, 1) - days(2028, 2, 28))
			assert.equal(1, days(2100, 3, 1) - days(2100, 2, 28))
		end)
	end)

	describe("location", function()
		it("takes plain decimal text, trimmed, with an optional sign, and numbers", function()
			assert.same({ 52.25, 13.75 }, { daylight.location(" 52.25 ", "13.75") })
			assert.same({ 12.5, -0.5 }, { daylight.location("+12.5", "-.5") })
			assert.same({ 51, 7 }, { daylight.location("51.", "\t7\n") })
			assert.same({ 40, -75 }, { daylight.location(40, -75) })
			assert.same({ 90, 180 }, { daylight.location("90", "180") })
			assert.same({ -90, -180 }, { daylight.location("-90", "-180") })
		end)

		it("refuses an unset value", function()
			for _, empty in ipairs({ { nil }, { "" }, { "   " }, { false }, { {} } }) do
				local lat, reason = daylight.location(empty[1], "10")
				assert.is_nil(lat)
				assert.equal("The project's latitude is not set.", reason)
				lat, reason = daylight.location("10", empty[1])
				assert.is_nil(lat)
				assert.equal("The project's longitude is not set.", reason)
			end
		end)

		it("refuses text that is not a plain decimal number", function()
			for _, text in ipairs({ "40,7", "40.7N", "N40", "1e1", "0x10", "nan", "inf", "-", ".", "4.5.6", "40 7",
				"--4", "forty" }) do
				local lat, reason = daylight.location(text, "10")
				assert.is_nil(lat, text)
				assert.equal("The project's latitude is not a plain decimal number.", reason, text)
				lat, reason = daylight.location("10", text)
				assert.is_nil(lat, text)
				assert.equal("The project's longitude is not a plain decimal number.", reason, text)
			end
			assert.is_nil((daylight.location(0 / 0, "10")))
			assert.is_nil((daylight.location("10", math.huge)))
		end)

		it("refuses a value out of range without echoing it", function()
			local lat, reason = daylight.location("90.0001", "10")
			assert.is_nil(lat)
			assert.equal("The project's latitude is outside -90 to 90 degrees.", reason)
			lat, reason = daylight.location("10", "-181.25")
			assert.is_nil(lat)
			assert.equal("The project's longitude is outside -180 to 180 degrees.", reason)
		end)

		it("refuses 0 and 0 together, but not a single 0", function()
			for _, pair in ipairs({ { "0", "0" }, { "0.0", "-0" }, { " 0 ", "+0.000" } }) do
				local lat, reason = daylight.location(pair[1], pair[2])
				assert.is_nil(lat)
				assert.equal("The project's location is 0, 0, which means it was never set.", reason)
			end
			assert.same({ 0, 10 }, { daylight.location("0", "10") })
			assert.same({ 10, 0 }, { daylight.location("10", "0") })
		end)
	end)

	describe("events", function()
		it("lists whole-second sunrises and sunsets in order within the UTC days around epoch", function()
			local list = daylight.events(40, 0, utc(2026, 6, 21, 15, 30))
			assert.equal(6, #list)
			for i, ev in ipairs(list) do
				assert.equal(i % 2 == 1 and "rise" or "set", ev.kind)
				assert.equal(math.floor(ev.at), ev.at)
				assert.is_true(ev.at >= utc(2026, 6, 20) and ev.at < utc(2026, 6, 23), stamp(ev.at))
				if i > 1 then
					assert.is_true(ev.at > list[i - 1].at)
				end
			end
		end)

		it("gives the same list for any moment of a UTC day", function()
			local list = daylight.events(-35, 150, utc(2026, 6, 21))
			assert.same(list, daylight.events(-35, 150, utc(2026, 6, 21, 23, 59, 59)))
			assert.are_not.same(list, daylight.events(-35, 150, utc(2026, 6, 22)))
		end)

		it("is empty for numbers that are not usable", function()
			assert.same({}, daylight.events(nil, 0, utc(2026, 1, 1)))
			assert.same({}, daylight.events(40, 0 / 0, utc(2026, 1, 1)))
			assert.same({}, daylight.events(40, 0, math.huge))
			assert.same({}, daylight.events("40", "0", utc(2026, 1, 1)))
		end)
	end)

	describe("agreement with the USNO Almanac for Computers method", function()
		it("is within 3 minutes for two placeholder locations on fixed dates", function()
			local dates = { { 2026, 1, 15 }, { 2026, 3, 20 }, { 2026, 6, 21 }, { 2026, 9, 23 }, { 2026, 12, 5 },
				{ 2026, 12, 21 }, { 2027, 7, 4 }, { 2028, 2, 29 } }
			for _, place in ipairs({ { 52.25, 13.75 }, { -35, 150 } }) do
				local worst, where, misses, count = compare({ place[1] }, { place[2] }, dates)
				assert.same({}, misses)
				assert.equal(#dates * 2, count)
				assert.is_true(worst <= TOLERANCE, string.format("worst %.0f s, %s", worst, where))
			end
		end)

		it("is within 3 minutes from 55S to 60N all round the world through 2026 and 2027", function()
			local dates = { { 2026, 1, 15 }, { 2026, 3, 20 }, { 2026, 6, 21 }, { 2026, 9, 23 }, { 2026, 12, 21 },
				{ 2027, 4, 30 }, { 2027, 10, 31 } }
			local worst, where, misses, count = compare(range(-55, 60, 5), range(-180, 180, 45), dates)
			assert.same({}, misses)
			assert.equal(24 * 9 * #dates * 2, count)
			assert.is_true(worst <= TOLERANCE, string.format("worst %.0f s, %s", worst, where))
			assert.is_true(worst > 0, "the two methods are not the same method")
		end)

		it("gives the equator about 12 h 7 min of daylight at an equinox", function()
			local rise, set = sun_day(0, 0, 2026, 3, 20)
			assert.is_true(math.abs(set - rise - (12 * HOUR + 7 * MINUTE)) <= 2 * MINUTE, tostring(set - rise))
		end)
	end)

	describe("epoch seconds with no time zone (5.2)", function()
		-- The same chunk under several POSIX time zones (no tz database
		-- needed): the module's answers are identical, while the local hour
		-- of the same instant shows each zone took effect.
		local chunk = [[
package.path = "src/?.lua;src/hue_bridge/?.lua;" .. package.path
local d = require("bridge.daylight")
local quiet = { warn = function() end, debug = function() end }
local out = {}
for _, t in ipairs({ 1781000000, 1781040000, 1767225600, 1798761599, 1782043200 }) do
	for _, ev in ipairs(d.events(52.25, 13.75, t)) do out[#out + 1] = ev.kind .. ev.at end
	local b, nc, p = d.bright(52.25, 13.75, t, 1800, 1800)
	out[#out + 1] = tostring(b) .. "/" .. tostring(nc) .. "/" .. tostring(p)
	local dd = d.new({ get_property = function(n) return ({ Latitude = "52.25", Longitude = "13.75" })[n] end,
		now = function() return t end, log = quiet })
	local s = dd:sun()
	out[#out + 1] = tostring(s.bright) .. s.source
	out[#out + 1] = tostring(dd:verdict({ phase = "return", ambient = "bright" }).bright)
end
print(table.concat(out, ",") .. "|" .. os.date("*t", 1781000000).hour)
]]

		local function run(tz)
			local cmd = "TZ='" .. tz .. "' lua5.1 -e '" .. chunk .. "' 2>&1"
			local pipe = assert(io.popen(cmd))
			local text = pipe:read("*a")
			pipe:close()
			local answers, hour = text:match("^(.-)|(%d+)%s*$")
			assert.is_string(answers, text)
			return answers, tonumber(hour)
		end

		it("gives the same answers in UTC, UTC+14, UTC-11 and two zones with daylight saving", function()
			local base, base_hour = run("UTC0")
			assert.is_true(#base > 100, base)
			local hours = { [base_hour] = true }
			local n = 1
			for _, tz in ipairs({ "AAA-14", "BBB+11", "EST5EDT,M3.2.0,M11.1.0", "CET-1CEST,M3.5.0,M10.5.0/3" }) do
				local answers, hour = run(tz)
				assert.equal(base, answers, tz)
				if not hours[hour] then
					hours[hour], n = true, n + 1
				end
			end
			assert.equal(5, n, "every zone moved the local hour")
		end)
	end)

	describe("bright", function()
		local lat, lon = 52.25, 13.75

		it("is bright from 30 min after each sunrise until 30 min before the sunset after it, exactly", function()
			local list = daylight.events(lat, lon, utc(2026, 6, 21, 12))
			local pairs_seen = 0
			for i = 1, #list - 1 do
				local rise, set = list[i], list[i + 1]
				if rise.kind == "rise" and set.kind == "set" then
					pairs_seen = pairs_seen + 1
					local r, s = rise.at, set.at
					assert.same({ false, r + 1800, nil }, { daylight.bright(lat, lon, r, 1800, 1800) }, "at sunrise")
					assert.same({ false, r + 1800, nil }, { daylight.bright(lat, lon, r + 1799, 1800, 1800) })
					assert.same({ true, s - 1800, nil }, { daylight.bright(lat, lon, r + 1800, 1800, 1800) })
					assert.same({ true, s - 1800, nil }, { daylight.bright(lat, lon, s - 1801, 1800, 1800) })
					assert.is_false((daylight.bright(lat, lon, s - 1800, 1800, 1800)), "30 min before sunset")
					assert.is_false((daylight.bright(lat, lon, s, 1800, 1800)), "at sunset")
					assert.is_false((daylight.bright(lat, lon, s + 3600, 1800, 1800)), "after sunset")
				end
			end
			assert.is_true(pairs_seen >= 2)
		end)

		it("flips at the events themselves with no margins, and clamps the margins to 6 h", function()
			local rise, set = sun_day(lat, lon, 2026, 6, 21)
			assert.is_false((daylight.bright(lat, lon, rise - 1, 0, 0)))
			assert.is_true((daylight.bright(lat, lon, rise, 0, 0)))
			assert.is_true((daylight.bright(lat, lon, set - 1, nil, "x")))
			assert.is_false((daylight.bright(lat, lon, set, 0, 0)))
			assert.same({ daylight.bright(lat, lon, rise + 6 * HOUR, 6 * HOUR, 0) },
				{ daylight.bright(lat, lon, rise + 6 * HOUR, 24 * HOUR, 0) })
			assert.is_false((daylight.bright(lat, lon, rise + 6 * HOUR - 1, 24 * HOUR, 0)))
			assert.is_true((daylight.bright(lat, lon, rise + 6 * HOUR, 24 * HOUR, 0)))
		end)

		it("reads dark all day when the day is shorter than the two margins (RC96, 69.65 N on 15 January)", function()
			local rise, set
			for _, ev in ipairs(daylight.events(69.65, 20, utc(2026, 1, 15, 10))) do
				if ev.at >= utc(2026, 1, 15) and ev.at < utc(2026, 1, 16) then
					if ev.kind == "rise" then rise = ev.at else set = ev.at end
				end
			end
			assert.is_number(rise)
			assert.is_number(set)
			assert.is_true(set - rise < HOUR and set - rise > 0, tostring(set - rise))
			for t = utc(2026, 1, 15), utc(2026, 1, 16) - 1, 5 * MINUTE do
				assert.is_false((daylight.bright(69.65, 20, t, 1800, 1800)), stamp(t))
			end
			-- after the shifted sunrise, before the true sunset: where shifting each event would read bright
			assert.is_false((daylight.bright(69.65, 20, rise + 1801, 1800, 1800)))
			assert.is_false((daylight.bright(69.65, 20, set + 60, 1800, 1800)))
			-- the next day is long enough to have a window, and the change says when it opens
			local _, change = daylight.bright(69.65, 20, set + 60, 1800, 1800)
			assert.is_number(change)
			assert.is_true(change > utc(2026, 1, 16) and change < utc(2026, 1, 17), stamp(change))
			assert.is_true((daylight.bright(69.65, 20, change, 1800, 1800)))
		end)

		it("is bright all day in polar day and dark in polar night, by the sun's altitude", function()
			local june, december = utc(2026, 6, 25, 3), utc(2026, 12, 24, 15)
			for _, case in ipairs({
				{ 78, 15, june, true, "day" }, { 78, 15, december, false, "night" },
				{ -78, -60, june, false, "night" }, { -78, -60, december, true, "day" },
			}) do
				local la, lo, epoch, bright, polar = case[1], case[2], case[3], case[4], case[5]
				assert.same({}, daylight.events(la, lo, epoch))
				for h = 0, 23 do
					assert.same({ bright, nil, polar }, { daylight.bright(la, lo, epoch + h * HOUR, 1800, 1800) },
						la .. " " .. stamp(epoch + h * HOUR))
				end
			end
		end)

		it("follows the sun at the edge of polar day, and every next change flips it", function()
			local checked = 0
			for t = utc(2026, 5, 10), utc(2026, 6, 1), 37 * MINUTE do
				local b, change = daylight.bright(70, 20, t, 1800, 1800)
				if change then
					assert.is_true(change > t, stamp(t))
					assert.equal(b, (daylight.bright(70, 20, change - 1, 1800, 1800)), stamp(t))
					assert.equal(not b, (daylight.bright(70, 20, change, 1800, 1800)), stamp(t))
					checked = checked + 1
				end
			end
			assert.is_true(checked > 150, tostring(checked))
			assert.same({ true, nil, "day" }, { daylight.bright(70, 20, utc(2026, 6, 10), 1800, 1800) })
		end)

		it("has a next change that flips it, around the clock and the date line", function()
			local places = { { -35, 150 }, { 40, -170 }, { 52, 180 }, { -20, -180 }, { 60, 10 }, { 0, 90 } }
			local checked = 0
			for _, place in ipairs(places) do
				for _, start in ipairs({ utc(2026, 6, 21), utc(2026, 12, 21), utc(2027, 3, 20) }) do
					for t = start - 12 * HOUR, start + 36 * HOUR, 23 * MINUTE do
						local where = string.format("%g, %g at %s", place[1], place[2], stamp(t))
						local b, change = daylight.bright(place[1], place[2], t, 1800, 1800)
						assert.is_number(change, where)
						assert.is_true(change > t and change - t <= DAY, where)
						assert.equal(b, (daylight.bright(place[1], place[2], change - 1, 1800, 1800)), where)
						assert.equal(not b, (daylight.bright(place[1], place[2], change, 1800, 1800)), where)
						checked = checked + 1
					end
				end
			end
			assert.is_true(checked > 1000, tostring(checked))
		end)

		it("is dark for numbers that are not usable", function()
			assert.same({ false }, { daylight.bright(nil, 0, utc(2026, 6, 21, 12), 1800, 1800) })
			assert.same({ false }, { daylight.bright(52, 13, 0 / 0, 1800, 1800) })
			assert.same({ false }, { daylight.bright(52, "13", utc(2026, 6, 21, 12), 1800, 1800) })
		end)
	end)

	describe("d:sun", function()
		local props, log

		local function new(opts)
			opts = opts or {}
			props = opts.props or { Latitude = LAT, Longitude = LON }
			log = capture_log()
			return daylight.new({
				get_property = opts.get_property or function(name) return props[name] end,
				now = opts.now or function() return utc(2026, 6, 21, 12) end,
				ask_agent = opts.ask_agent,
				log = log,
			})
		end

		local function warns()
			local out = {}
			for _, line in ipairs(log.lines) do
				if line:match("^warn ") then
					out[#out + 1] = line
				end
			end
			return out
		end

		it("takes the 30-minute margins at both ends (A3)", function()
			local d = new()
			local rise, set = sun_day(52.25, 13.75, 2026, 6, 21)
			assert.same({ bright = false, source = "sun" }, d:sun(rise + 1799))
			assert.same({ bright = true, source = "sun" }, d:sun(rise + 1800))
			assert.same({ bright = true, source = "sun" }, d:sun(set - 1801))
			assert.same({ bright = false, source = "sun" }, d:sun(set - 1800))
			assert.same({ bright = false, source = "sun" }, d:sun(set + 2 * HOUR))
			assert.equal(30, daylight.SUN_MARGIN_MIN)
		end)

		it("reads the clock when no time is given", function()
			local t = utc(2026, 6, 21, 23)
			local d = new({ now = function() return t end })
			assert.is_false(d:sun().bright)
			t = utc(2026, 6, 21, 11)
			assert.is_true(d:sun().bright)
		end)

		it("reads the location at every call, with no cache", function()
			local c4 = fake.install_c4()
			c4.project_properties = { Latitude = LAT, Longitude = LON }
			local d = daylight.new({ now = function() return utc(2026, 6, 21, 11) end, log = capture_log() })
			assert.same({ bright = true, source = "sun" }, d:sun())
			local asked = #c4.calls_to("GetProjectProperty")
			assert.equal(2, asked)
			-- the dealer moves the project to the other side of the world: night there now
			c4.project_properties.Longitude = "-166.25"
			assert.same({ bright = false, source = "sun" }, d:sun())
			assert.equal(4, #c4.calls_to("GetProjectProperty"))
			c4.project_properties = {}
			assert.equal("clock", d:sun().source)
		end)

		it("tries the lower-case names too", function()
			local d = new({ props = { latitude = LAT, longitude = LON } })
			assert.same({ bright = true, source = "sun" }, d:sun(utc(2026, 6, 21, 11)))
			d = new({ props = { Latitude = "", latitude = LAT, Longitude = LON } })
			assert.equal("sun", d:sun(utc(2026, 6, 21, 11)).source)
		end)

		it("takes polar day and night from the sun", function()
			local d = new({ props = { Latitude = "78", Longitude = "15" } })
			assert.same({ bright = true, source = "sun", polar = "day" }, d:sun(utc(2026, 6, 25, 0)))
			assert.same({ bright = false, source = "sun", polar = "night" }, d:sun(utc(2026, 12, 24, 12)))
		end)

		describe("the stand-in", function()
			-- Local wall-clock instants of the machine running the spec: the
			-- stand-in is the only part that reads the local clock.
			local function at(h, m, y)
				return os.time({ year = y or 2026, month = 12, day = 5, hour = h, min = m, sec = 0 })
			end

			it("is 07:00 to 19:00 by the local clock with the same margins, for every unusable location", function()
				for _, p in ipairs({ {}, { Latitude = "", Longitude = "" }, { Latitude = "52,25", Longitude = LON },
					{ Latitude = "95", Longitude = LON }, { Latitude = LAT, Longitude = "181" },
					{ Latitude = "0", Longitude = "0" } }) do
					local d = new({ props = p })
					assert.same({ bright = false, source = "clock" }, d:sun(at(3, 0)))
					assert.same({ bright = false, source = "clock" }, d:sun(at(7, 29)))
					assert.same({ bright = true, source = "clock" }, d:sun(at(7, 30)))
					assert.same({ bright = true, source = "clock" }, d:sun(at(12, 0)))
					assert.same({ bright = true, source = "clock" }, d:sun(at(18, 29)))
					assert.same({ bright = false, source = "clock" }, d:sun(at(18, 30)))
				end
			end)

			it("decides for a controller clock before 2020, whatever the location", function()
				local d = new()
				assert.same({ bright = true, source = "clock" }, d:sun(at(12, 0, 2019)))
				assert.same({ bright = false, source = "clock" }, d:sun(at(22, 0, 2019)))
				assert.same({ bright = false, source = "clock" }, d:sun(at(0, 0, 1970)))
			end)

			it("decides when get_property raises", function()
				local d = new({ get_property = function() error("no project") end })
				assert.same({ bright = true, source = "clock" }, d:sun(at(12, 0)))
			end)

			it("decides by the real clock when now() gives no number", function()
				local d = new({ now = function() return "soon" end })
				assert.equal("clock", d:sun().source)
				d = new({ now = function() error("no clock") end })
				assert.equal("clock", d:sun().source)
			end)

			it("is logged once per reason", function()
				local d = new({ props = {} })
				d:sun(at(12, 0))
				d:sun(at(13, 0))
				assert.equal(1, #warns())
				assert.matches("latitude is not set", warns()[1])
				props.Latitude = "0"
				props.Longitude = "0"
				d:sun(at(12, 0))
				d:sun(at(12, 0, 2019))
				d:sun(at(12, 0, 2019))
				assert.equal(3, #warns())
			end)
		end)

		describe("the Scheduler agent (DD13, AP6)", function()
			local asked

			local function reply(rise_h, rise_m, set_h, set_m)
				return string.format("<sun><sunrise><hour>%d</hour><minute>%d</minute></sunrise>"
					.. "<sunset><hour>%d</hour><minute>%d</minute></sunset></sun>", rise_h, rise_m, set_h, set_m)
			end

			local function agent(answer)
				asked = {}
				return function(day, month, year)
					asked[#asked + 1] = { day, month, year }
					if type(answer) == "function" then
						return answer()
					end
					return answer
				end
			end

			local function hm(epoch)
				local d = os.date("!*t", epoch)
				return d.hour, d.min
			end

			it("is never asked while USE_AGENT is false (the shipped value)", function()
				assert.is_false(daylight.USE_AGENT)
				local d = new({ ask_agent = agent(reply(13, 0, 14, 0)) })
				assert.same({ bright = true, source = "sun" }, d:sun(utc(2026, 6, 21, 12)))
				assert.same({}, asked)
			end)

			it("uses a sensible answer with the margins, read as UTC under AGENT_CLOCK utc", function()
				daylight.USE_AGENT, daylight.AGENT_CLOCK = true, "utc"
				local d = new({ ask_agent = agent(reply(13, 0, 15, 0)) })
				assert.same({ bright = false, source = "sun" }, d:sun(utc(2026, 6, 21, 12)), "the calculation says bright")
				assert.same({ { 21, 6, 2026 } }, asked)
				assert.is_false(d:sun(utc(2026, 6, 21, 13, 29)).bright)
				assert.is_true(d:sun(utc(2026, 6, 21, 13, 30)).bright)
				assert.is_true(d:sun(utc(2026, 6, 21, 14, 29)).bright)
				assert.is_false(d:sun(utc(2026, 6, 21, 14, 30)).bright)
			end)

			it("reads the hour and minute by the local clock under AGENT_CLOCK local, asking for the local date", function()
				daylight.USE_AGENT = true
				assert.equal("local", daylight.AGENT_CLOCK)
				local d = new({ ask_agent = agent(reply(5, 0, 21, 0)) })
				local function at(h, m)
					return os.time({ year = 2026, month = 6, day = 21, hour = h, min = m, sec = 0 })
				end
				assert.is_false(d:sun(at(5, 29)).bright)
				assert.is_true(d:sun(at(5, 30)).bright)
				assert.is_true(d:sun(at(20, 29)).bright)
				assert.is_false(d:sun(at(20, 30)).bright)
				for _, a in ipairs(asked) do
					assert.same({ 21, 6, 2026 }, a)
				end
			end)

			it("falls back to the calculation for an answer that is not usable", function()
				daylight.USE_AGENT, daylight.AGENT_CLOCK = true, "utc"
				local noon, night = utc(2026, 6, 21, 12), utc(2026, 6, 21, 23)
				for _, answer in ipairs({
					false, "", "<sun/>", 42,
					reply(15, 0, 13, 0),                                  -- a sunset before the sunrise
					reply(13, 0, 13, 0),
					reply(25, 0, 26, 0),
					"<sunrise><hour>4</hour></sunrise><sunset><hour>20</hour><minute>5</minute></sunset>",
					"<sunrise><hour>four</hour><minute>0</minute></sunrise><sunset><hour>20</hour><minute>5</minute></sunset>",
					function() error("the agent is busy") end,
				}) do
					local d = new({ ask_agent = agent(answer) })
					assert.same({ bright = true, source = "sun" }, d:sun(noon), tostring(answer))
					assert.same({ bright = false, source = "sun" }, d:sun(night), tostring(answer))
					assert.equal(2, #asked)
				end
				local d = new({ ask_agent = agent(nil) })
				assert.same({ bright = true, source = "sun" }, d:sun(noon))
			end)

			it("says once, without a value, when the agent and the calculation differ by more than 10 minutes", function()
				daylight.USE_AGENT, daylight.AGENT_CLOCK = true, "utc"
				assert.equal(10, daylight.AGENT_DIFF_MIN)
				local rise, set = sun_day(52.25, 13.75, 2026, 6, 21)
				local rh, rm = hm(rise + 15 * MINUTE)
				local sh, sm = hm(set)
				local d = new({ ask_agent = agent(reply(rh, rm, sh, sm)) })
				d:sun(utc(2026, 6, 21, 12))
				d:sun(utc(2026, 6, 21, 13))
				assert.equal(1, #warns())
				assert.matches("differs from the calculation by more than 10 minutes", warns()[1])
				assert.is_nil(warns()[1]:match("%d+:%d%d"))
				-- the agent's times are the ones used
				assert.is_false(d:sun(rise + 1800 + 5 * MINUTE).bright)
				assert.is_true(d:sun(rise + 1800 + 15 * MINUTE).bright)
			end)

			it("says nothing when they agree within 10 minutes", function()
				daylight.USE_AGENT, daylight.AGENT_CLOCK = true, "utc"
				local rise, set = sun_day(52.25, 13.75, 2026, 6, 21)
				local rh, rm = hm(rise + 5 * MINUTE)
				local sh, sm = hm(set - 4 * MINUTE)
				local d = new({ ask_agent = agent(reply(rh, rm, sh, sm)) })
				assert.is_true(d:sun(utc(2026, 6, 21, 12)).bright)
				assert.same({}, warns())
			end)

			it("is not asked without a usable location: the stand-in decides", function()
				daylight.USE_AGENT = true
				local d = new({ props = {}, ask_agent = agent(reply(5, 0, 21, 0)) })
				assert.equal("clock", d:sun(utc(2026, 6, 21, 12)).source)
				assert.same({}, asked)
			end)
		end)
	end)

	describe("d:verdict (2.6)", function()
		local NOON, NIGHT = utc(2026, 6, 21, 11), utc(2026, 6, 21, 23)
		local d, log

		before_each(function()
			log = capture_log()
			d = daylight.new({
				get_property = function(name) return ({ Latitude = LAT, Longitude = LON })[name] end,
				now = function() return NOON end,
				log = log,
			})
		end)

		local WALL_BRIGHT = { bright = true, source = "wall sensor", sensor = true }
		local WALL_DIM = { bright = false, source = "wall sensor", sensor = true }

		it("takes the wall sensor's verdict both ways at the capture", function()
			assert.same(WALL_BRIGHT, d:verdict({ phase = "capture", ambient = "bright", now = NIGHT }))
			assert.same(WALL_DIM, d:verdict({ phase = "capture", ambient = "dim", now = NOON }))
		end)

		it("combines the wall sensor's two readings at the return (DD1)", function()
			assert.same(WALL_BRIGHT, d:verdict({ phase = "return", ambient = "bright", pre = WALL_BRIGHT, now = NIGHT }),
				"bright and bright")
			assert.same(WALL_DIM, d:verdict({ phase = "return", ambient = "bright", pre = WALL_DIM, now = NOON }),
				"bright now, dim before the film: the sync's own light")
			assert.same(WALL_DIM, d:verdict({ phase = "return", ambient = "dim", pre = WALL_BRIGHT, now = NOON }),
				"low at the return always wins")
			assert.same(WALL_DIM, d:verdict({ phase = "return", ambient = "dim", now = NOON }))
		end)

		it("lets the next source decide a bright return reading with no capture reading of that sensor", function()
			assert.same({ bright = true, source = "sun", sensor = false },
				d:verdict({ phase = "return", ambient = "bright", now = NOON }))
			assert.same({ bright = false, source = "sun", sensor = false },
				d:verdict({ phase = "return", ambient = "bright", now = NIGHT }), "a first-sight capture")
			assert.same({ bright = false, source = "sun", sensor = false },
				d:verdict({ phase = "return", ambient = "bright", now = NIGHT,
					pre = { bright = true, source = "light sensor", sensor = true } }), "another sensor's reading")
			assert.same({ bright = false, source = "sun", sensor = false },
				d:verdict({ phase = "return", ambient = "bright", now = NIGHT,
					pre = { bright = true, source = "sun", sensor = false } }), "the sun is no reading")
		end)

		it("reads a missing or unknown phase as the return", function()
			assert.same({ bright = false, source = "sun", sensor = false }, d:verdict({ ambient = "bright", now = NIGHT }))
			assert.same(WALL_DIM, d:verdict({ phase = "later", ambient = "dim", now = NOON }))
		end)

		it("ignores an ambient value that is not bright or dim", function()
			for _, v in ipairs({ "BRIGHT", "unknown", 1, true }) do
				assert.same({ bright = false, source = "sun", sensor = false },
					d:verdict({ phase = "capture", ambient = v, now = NIGHT }), tostring(v))
			end
		end)

		it("falls to the sun, then to the clock", function()
			assert.same({ bright = true, source = "sun", sensor = false }, d:verdict({ phase = "capture" }))
			assert.same({ bright = false, source = "sun", sensor = false }, d:verdict({ phase = "capture", now = NIGHT }))
			assert.same({ bright = true, source = "sun", sensor = false }, d:verdict())
			local bare = daylight.new({ get_property = function() return nil end, log = capture_log() })
			local local_noon = os.time({ year = 2026, month = 12, day = 5, hour = 12, min = 0, sec = 0 })
			assert.same({ bright = true, source = "clock", sensor = false },
				bare:verdict({ phase = "return", now = local_noon }))
		end)

		describe("the Hue sensors", function()
			it("are ignored while USE_HUE_SENSORS is false, the shipped value (OQ21)", function()
				assert.is_false(daylight.USE_HUE_SENSORS)
				assert.same({ bright = false, source = "sun", sensor = false },
					d:verdict({ phase = "capture", room_lux = 5000, out_lux = 50000, now = NIGHT }))
				assert.same({ bright = true, source = "sun", sensor = false },
					d:verdict({ phase = "capture", room_lux = 2, out_lux = 3, now = NOON }))
				assert.same({ bright = true, source = "sun", sensor = false },
					d:verdict({ phase = "return", room_lux = 2, now = NOON,
						pre = { bright = false, source = "light sensor", sensor = true } }))
			end)

			describe("switched on", function()
				before_each(function()
					daylight.USE_HUE_SENSORS = true
				end)

				local LIGHT_BRIGHT = { bright = true, source = "light sensor", sensor = true }
				local LIGHT_DIM = { bright = false, source = "light sensor", sensor = true }
				local OUT_BRIGHT = { bright = true, source = "outdoor sensor", sensor = true }
				local OUT_DIM = { bright = false, source = "outdoor sensor", sensor = true }

				it("judge the room's sensor at 100 lux and the outdoor one at 400, both ways", function()
					assert.same(LIGHT_BRIGHT, d:verdict({ phase = "capture", room_lux = 100, now = NIGHT }))
					assert.same(LIGHT_DIM, d:verdict({ phase = "capture", room_lux = 99.9, now = NOON }))
					assert.same(OUT_BRIGHT, d:verdict({ phase = "capture", out_lux = 400, now = NIGHT }))
					assert.same(OUT_DIM, d:verdict({ phase = "capture", out_lux = 399, now = NOON }))
				end)

				it("keep the order: the wall sensor, the room's sensor, the outdoor one", function()
					assert.same(WALL_DIM, d:verdict({ phase = "capture", ambient = "dim", room_lux = 500, out_lux = 900 }))
					assert.same(LIGHT_DIM, d:verdict({ phase = "capture", room_lux = 10, out_lux = 900 }))
				end)

				it("combine each sensor's own two readings at the return", function()
					assert.same(LIGHT_BRIGHT, d:verdict({ phase = "return", room_lux = 300, pre = LIGHT_BRIGHT, now = NIGHT }))
					assert.same(LIGHT_DIM, d:verdict({ phase = "return", room_lux = 300, pre = LIGHT_DIM, now = NOON }))
					assert.same(LIGHT_DIM, d:verdict({ phase = "return", room_lux = 30, pre = LIGHT_BRIGHT }))
					assert.same(OUT_BRIGHT, d:verdict({ phase = "return", out_lux = 800, pre = OUT_BRIGHT, now = NIGHT }))
					assert.same(OUT_DIM, d:verdict({ phase = "return", out_lux = 800, pre = OUT_DIM, now = NOON }))
					-- the wall sensor bright now with no reading before the film falls to the room's sensor
					assert.same(LIGHT_BRIGHT, d:verdict({ phase = "return", ambient = "bright", room_lux = 300,
						pre = LIGHT_BRIGHT, now = NIGHT }))
					-- and every sensor bright with nothing from before: the sun
					assert.same({ bright = false, source = "sun", sensor = false },
						d:verdict({ phase = "return", ambient = "bright", room_lux = 300, out_lux = 900, now = NIGHT }))
				end)

				it("take no lux that is not a number from 0 to 100000", function()
					for _, v in ipairs({ -1, 100001, 0 / 0, math.huge, "300", true }) do
						assert.same({ bright = false, source = "sun", sensor = false },
							d:verdict({ phase = "capture", room_lux = v, out_lux = v, now = NIGHT }), tostring(v))
					end
					assert.same(LIGHT_DIM, d:verdict({ phase = "capture", room_lux = 0, now = NOON }))
				end)
			end)
		end)
	end)

	describe("privacy", function()
		it("puts no coordinate and no time of day in any log line or returned text", function()
			daylight.USE_HUE_SENSORS = true
			local log = capture_log()
			local props = { Latitude = LAT, Longitude = LON }
			local agent_reply
			local d = daylight.new({
				get_property = function(name) return props[name] end,
				now = function() return utc(2026, 6, 21, 12) end,
				ask_agent = function() return agent_reply end,
				log = log,
			})
			local texts = {}
			local function keep(result)
				for _, v in pairs(result) do
					texts[#texts + 1] = tostring(v)
				end
			end
			for _, t in ipairs({ utc(2026, 6, 21, 3), utc(2026, 6, 21, 12), utc(2026, 12, 21, 22) }) do
				keep(d:sun(t))
				keep(d:verdict({ phase = "capture", ambient = "dim", now = t }))
				keep(d:verdict({ phase = "return", ambient = "bright", now = t }))
				keep(d:verdict({ phase = "return", room_lux = 500, now = t }))
			end
			daylight.USE_AGENT, daylight.AGENT_CLOCK = true, "utc"
			for _, r in ipairs({ "<sunrise><hour>9</hour><minute>41</minute></sunrise><sunset><hour>17</hour>"
				.. "<minute>23</minute></sunset>", "junk", nil }) do
				agent_reply = r
				keep(d:sun(utc(2026, 6, 22, 12)))
			end
			props = { Latitude = "95.25", Longitude = LON }
			keep(d:sun(utc(2026, 6, 23, 12)))
			props = { Latitude = "0", Longitude = "0" }
			keep(d:sun(utc(2026, 6, 23, 12)))
			keep(d:sun(utc(2019, 6, 23, 12)))
			assert.is_true(#log.lines > 0)
			for _, text in ipairs(texts) do
				assert.is_nil(text:match("%d"), text)
			end
			for _, line in ipairs(log.lines) do
				for _, secret in ipairs({ "52.2", "13.7", "95.2", "9:41", "17:23" }) do
					assert.is_nil(line:find(secret, 1, true), line)
				end
				assert.is_nil(line:match("%d+:%d%d"), line)
				assert.is_nil(line:match("%d%d%d%d%d%d%d%d%d"), line)
			end
		end)
	end)
end)
