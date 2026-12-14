-- The command-line side of tests/helpers/keypad_replay.lua, for
-- gpu_toolkit.keypadsim's --check on the VM (#641,
-- docs/keypad-latency-design.md §6; not loaded by busted: its ROOT is
-- tests/spec).
--
--   lua5.1 tests/gpu/keypad_replay.lua <input file>
--
-- The input file holds cases in fuzzgen's framing: each record a 4-byte
-- big-endian length, then a JSON case in the fixture's shape (knobs, device,
-- route, events, service, reports; `puts` is ignored). For each case the
-- output is, one per line:
--   C <id>                                   the case begins
--   P <t> <q> <rid> <body>                   each PUT as it leaves Director's FIFO (t in ms, 3 decimals)
--   L <t> changing <level> <target> <rate>   each LIGHT_BRIGHTNESS_CHANGING the proxy heard
--   L <t> changed <level>                    each LIGHT_BRIGHTNESS_CHANGED
--   E <id> <puts> <service_missing>          the case ends
-- or X <id> <error> in place of its P, L and E lines when the case cannot be
-- replayed (a malformed record is X -1).

local root = os.getenv("HUE_REPO") or ((os.getenv("HOME") or "") .. "/projects/c4-hue-driver")
package.path = root .. "/src/?.lua;" .. root .. "/src/hue_bridge/?.lua;" .. root .. "/src/hue_light/?.lua;"
	.. root .. "/src/hue_syncbox/?.lua;" .. root .. "/tests/?.lua;" .. package.path

local json = require("dkjson")
local keypad_replay = require("helpers.keypad_replay")
keypad_replay.root = root

local function one_line(text)
	return (tostring(text):gsub("[\r\n]+", " "))
end

local function lines_of(case)
	local id = tostring(case.id or "?")
	local ok, out = pcall(keypad_replay.replay, case)
	if not ok then
		return { "X " .. id .. " " .. one_line(out) }
	end
	local lines = { "C " .. id }
	for _, p in ipairs(out.puts) do
		lines[#lines + 1] = string.format("P %.3f %s %s %s", p.t, p.q, p.rid, p.body)
	end
	for _, l in ipairs(out.levels) do
		if l.kind == "changing" then
			lines[#lines + 1] = string.format("L %.3f changing %s %s %s", l.t, tostring(l.level), tostring(l.target),
				tostring(l.rate))
		else
			lines[#lines + 1] = string.format("L %.3f changed %s", l.t, tostring(l.level))
		end
	end
	lines[#lines + 1] = string.format("E %s %d %d", id, #out.puts, out.service_missing)
	return lines
end

local f = assert(io.open(arg[1], "rb"))
local data = f:read("*a")
f:close()
local pos = 1
while pos <= #data do
	local a, b, c, d = data:byte(pos, pos + 3)
	local len = ((a * 256 + b) * 256 + c) * 256 + d
	local text = data:sub(pos + 4, pos + 3 + len)
	pos = pos + 4 + len
	local case, _, derr = json.decode(text)
	if type(case) ~= "table" then
		io.write("X -1 bad case: " .. tostring(derr), "\n")
	else
		io.write(table.concat(lines_of(case), "\n"), "\n")
	end
end
