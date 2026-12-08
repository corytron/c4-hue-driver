-- light.throttle against the cases of gpu_toolkit.throttle_sim (#627, docs/gpu-checks-design.md §1,
-- §2 row throttle). The tool runs a port of src/hue_light/light/throttle.lua, and of the calls
-- src/hue_light/driver.lua makes into it, over millions of random trials on the VM's GPU (Hue app
-- drags, Hue switch holds, automations, on and off edges, full states, Control4 commands and
-- holds, forgets and unbinds, window timers firing late and cancelled ones firing anyway) and
-- checks the invariants of docs/light-events-design.md §6.4 (#433 D12 to D15, row L7 of
-- docs/c4-lighting-guidelines.md). It writes tests/fixtures/gpu/throttle.lua: the trials that
-- broke an invariant first, then a fixed-seed sample. Here each case runs against the real
-- module on the fake runtime's clock and timers: every CHANGED the tool predicted, with its time,
-- level and cause, every edge() answer, the window timer count after every call and the last
-- level sent must match. A port that drifts from the Lua fails here, in CI, where no GPU is
-- needed; re-export the fixture when throttle.lua changes on purpose (§3).

local fake = require("helpers.fake_c4")
local fixture = require("fixtures.gpu.throttle")

-- The ops of a case, from its "<ms since the previous op><code><arg>[*]" tokens (the grammar is
-- in the fixture's header).
local function parse(case)
	local ops, t = {}, 0
	for tok in table.concat(case.ops, " "):gmatch("%S+") do
		local dt, code, arg, live = tok:match("^(%d+)(%a)([^*]*)(%*?)$")
		assert(dt, "case " .. case.id .. ": bad op " .. tok)
		t = t + tonumber(dt)
		local op = { t = t, code = code, live = live == "*" and 1 or 0, tok = tok }
		if code == "e" then
			op.arg, op.expect = tonumber(arg:sub(1, -2)), arg:sub(-1) == "+"
		elseif arg ~= "" and arg ~= "-" then
			op.arg = tonumber(arg)
		end
		ops[#ops + 1] = op
	end
	return ops
end

local function words(chunks)
	local out = {}
	for tok in table.concat(chunks, " "):gmatch("%S+") do
		out[#out + 1] = tok
	end
	return out
end

describe("light.throttle replays gpu_toolkit.throttle_sim's cases", function()
	local throttle = require("light.throttle")

	-- One case on a fresh runtime. The driver's side is wired as driver.lua wires it (§6.5):
	-- current() is the cache's level, send() is report_brightness(), and every CHANGED records its
	-- level with levels:sent (D14). Returns the CHANGED as "<ms>:<level><how>" and the object.
	local function replay(case)
		local c4 = fake.install_c4()
		local start = c4.now_ms
		local cache = case.init
		local how -- the cause of a CHANGED during the op: n immediate, l leading, t trailing
		local sends = {}
		local levels

		local function changed(level, kind)
			sends[#sends + 1] = string.format("%d:%d%s", c4.now_ms - start, level, kind)
			levels:sent(level)
		end

		local function report_brightness()
			if cache == nil then
				return false
			end
			changed(cache, how)
			return true
		end

		levels = throttle.new({
			ms = case.ms,
			current = function() return cache end,
			send = function() report_brightness() end,
		})
		if case.init ~= nil then
			levels:sent(case.init)
		end
		for i, op in ipairs(parse(case)) do
			local where = string.format("case %d, op %d (%s at %d ms)", case.id, i, op.tok, op.t)
			c4.now_ms = start + op.t
			local code = op.code
			if code == "v" then
				cache = op.arg
			elseif code == "e" then
				assert.equal(op.expect, levels:edge(op.arg), where .. ": edge()")
			elseif code == "r" then
				how = "l"
				levels:report()
			elseif code == "n" then
				how = "n"
				report_brightness()
			elseif code == "o" then
				levels:open()
			elseif code == "c" then
				levels:close()
			elseif code == "s" then
				changed(op.arg, "n")
			elseif code == "f" or code == "l" then
				local timer = c4.timers[op.arg]
				assert(timer, where .. ": no such timer")
				assert.equal(case.ms, timer.delay, where .. ": the window")
				if code == "f" then
					assert.is_true(timer.active, where .. ": the timer is live")
					assert(c4.now_ms >= timer.due, where .. ": the timer is not due yet")
					timer.active = false -- a one-shot timer is retired before its callback
				else
					assert.is_false(timer.active, where .. ": the timer was cancelled")
				end
				how = "t"
				timer.callback(timer, 0)
			else
				error(where .. ": unknown op")
			end
			how = nil
			assert.equal(op.live, #c4.active_timers(), where .. ": live window timers")
		end
		return sends, levels
	end

	it("holds at most about 300 cases, each well formed, and every kind of call", function()
		assert.equal("throttle_sim", fixture.tool)
		assert.is_true(#fixture.cases > 0 and #fixture.cases <= 300, "cases: " .. #fixture.cases)
		local codes = {}
		for _, case in ipairs(fixture.cases) do
			assert.is_number(case.id)
			assert.is_true(case.ms > 0)
			for _, op in ipairs(parse(case)) do
				codes[op.code] = true
			end
		end
		for code in ("verfnoscl"):gmatch(".") do
			assert.is_true(codes[code] == true, "no case has op " .. code)
		end
	end)

	for _, case in ipairs(fixture.cases) do
		it(string.format("case %d (%s): every CHANGED, edge() and live timer as predicted", case.id, case.why), function()
			local sends, levels = replay(case)
			assert.same(words(case.sends), sends)
			assert.equal(case.last, levels.last)
		end)
	end
end)
