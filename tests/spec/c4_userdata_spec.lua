-- #593: on the controller C4 is userdata, not a Lua table (docs/dev-loop.md,
-- the timer guard). A check of `type(C4) == "table"` is always false there,
-- while the fake runtime's C4 is a table, so specs passed and the house
-- failed: the sync box's hello lost its device id, Periods never read the
-- project's location, the clocks fell back to whole seconds and the bridge's
-- discovery sweep never ran. This spec keeps the check out of src/ and runs
-- the path the house showed with a userdata C4 (Lua 5.1's newproxy). The
-- Periods path went with the periods (#603, docs/syncbox-levels-design.md
-- 2.1). Placeholders only.

-- A userdata C4 whose methods come from `methods`, as the controller's does.
local function userdata_c4(methods)
	local c4 = newproxy(true)
	local mt = getmetatable(c4)
	mt.__index = methods
	return c4
end

local function lua_files(dir, out)
	local p = io.popen('find "' .. dir .. '" -name "*.lua" -type f | sort')
	for path in p:lines() do
		out[#out + 1] = path
	end
	p:close()
	return out
end

describe("C4 is userdata on the controller (#593)", function()
	local saved

	before_each(function()
		saved = rawget(_G, "C4")
	end)

	after_each(function()
		_G.C4 = saved
		package.loaded["syncbox.link"] = nil
	end)

	it("no source file tests whether C4 is a table", function()
		local offenders = {}
		for _, path in ipairs(lua_files("src", {})) do
			local f = assert(io.open(path, "r"))
			local n = 0
			for line in f:lines() do
				n = n + 1
				local code = line:gsub("%-%-.*$", "")
				if code:find("type%(%s*C4%s*%)%s*[~=]=%s*[\"']table[\"']") then
					offenders[#offenders + 1] = path .. ":" .. n
				end
			end
			f:close()
		end
		assert.are.same({}, offenders)
	end)

	it("the sync box's link reads its device id from a userdata C4", function()
		_G.C4 = userdata_c4({ GetDeviceID = function() return 1208 end })
		package.loaded["syncbox.link"] = nil
		local link = require("syncbox.link")
		local l = link.new({ send = function() return true end })
		assert.are.equal("1208", l:own_id())
	end)
end)
