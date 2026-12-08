-- The command-line side of tests/helpers/session_replay.lua, for
-- gpu_toolkit.sessionsim's --check and --replay on the VM (not loaded by
-- busted: its ROOT is tests/spec).
--
--   lua5.1 tests/gpu/sessionsim_replay.lua <input file> [debug]
--
-- The input file holds traces in fuzzgen's framing: each record a 4-byte
-- big-endian length, then a JSON trace. The output is each trace's lines, as
-- session_replay.replay returns them, one per line.

local root = os.getenv("HUE_REPO") or ((os.getenv("HOME") or "") .. "/projects/c4-hue-driver")
package.path = root .. "/src/?.lua;" .. root .. "/src/hue_bridge/?.lua;" .. root .. "/src/hue_light/?.lua;"
	.. root .. "/src/hue_syncbox/?.lua;" .. root .. "/tests/?.lua;" .. package.path

local json = require("dkjson")
local replay = require("helpers.session_replay").replay

local debug = arg[2] == "debug"
local f = assert(io.open(arg[1], "rb"))
local data = f:read("*a")
f:close()
local pos = 1
while pos <= #data do
	local a, b, c, d = data:byte(pos, pos + 3)
	local len = ((a * 256 + b) * 256 + c) * 256 + d
	local text = data:sub(pos + 4, pos + 3 + len)
	pos = pos + 4 + len
	local W, _, derr = json.decode(text)
	if type(W) ~= "table" then
		io.write("X -1 bad trace: " .. tostring(derr), "\n")
	else
		io.write(table.concat(replay(W, debug), "\n"), "\n")
	end
end
