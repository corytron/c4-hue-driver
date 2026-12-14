-- Keypad dimming (#641, docs/keypad-latency-design.md §6) against the cases of
-- gpu_toolkit.keypadsim. The tool runs a torch port of the keypad path (the
-- light driver's keypad machine, taps, stops and holds; the bridge's command
-- queues, group holds and Director's per-host FIFO) over millions of press
-- scripts on the VM's GPU and writes tests/fixtures/gpu/keypad.lua: the PUTs
-- each exported case must make, with their times. Here every case runs
-- through the real Lua (tests/helpers/keypad_replay.lua) and must make exactly
-- those PUTs, bodies compared decoded, times within 1 ms. A port that drifts
-- from the Lua fails here, in CI, where no GPU is needed; when the keypad
-- path's Lua changes on purpose, update the port and re-export the fixture in
-- the same change (docs/gpu-checks-design.md §4).
--
-- A second block replays the hand-worked cases of
-- tests/fixtures/keypad_cases_hand.lua, whose PUTs were worked out by reading
-- the code: they pin the replay itself while no fixture exists.

local json = require("dkjson")
local replay = require("helpers.keypad_replay").replay

-- The knobs the replay applies to the Lua (§6, last paragraph).
local KNOWN_KNOBS = { debounce_ms = true, stop_glide_ms = true, stop_mode = true }

local TOLERANCE_MS = 1

local function decode(text)
	local value, _, err = json.decode(text)
	assert(value ~= nil, "a body that is no JSON: " .. tostring(text) .. " (" .. tostring(err) .. ")")
	return value
end

local function show(p)
	return p and string.format("t=%.1f %s %s %s", p.t, p.q, p.rid, p.body) or "(none)"
end

-- The first put where `got` and `want` differ, with the reason; nil when they agree.
local function first_difference(got, want)
	for i = 1, math.max(#got, #want) do
		local g, w = got[i], want[i]
		if g == nil or w == nil then
			return i, (g == nil and "missing" or "extra"), g, w
		end
		if g.q ~= w.q or g.rid ~= w.rid then
			return i, "queue or rid", g, w
		end
		if math.abs(g.t - w.t) > TOLERANCE_MS then
			return i, "time", g, w
		end
		local ok = pcall(assert.same, decode(w.body), decode(g.body))
		if not ok then
			return i, "body", g, w
		end
	end
	return nil
end

local function check_puts(case)
	local out = replay(case)
	local i, why, g, w = first_difference(out.puts, case.puts or {})
	if i then
		local lines = {}
		for _, p in ipairs(out.puts) do lines[#lines + 1] = "  " .. show(p) end
		error(string.format("case %s: put %d differs (%s)\n  replay:  %s\n  fixture: %s\nreplayed puts:\n%s",
			tostring(case.id), i, why, show(g), show(w), table.concat(lines, "\n")), 0)
	end
	return out
end

-- An unknown knob is a variant the replay cannot express (V4 to V6 change
-- code, not constants): the name of the first one, else nil.
local function unknown_knob(case)
	for name in pairs(case.knobs or {}) do
		if not KNOWN_KNOBS[name] then
			return name
		end
	end
	return nil
end

local found, fixture = pcall(require, "fixtures.gpu.keypad")

describe("gpu fixture: keypad press-to-lamp (keypadsim)", function()
	if not found then
		pending("tests/fixtures/gpu/keypad.lua is not exported yet (gpu_toolkit.keypadsim)")
		return
	end

	it("has cases from the tool", function()
		assert.is_true(#fixture.cases > 0)
	end)

	for _, case in ipairs(fixture.cases) do
		local title = string.format("case %s (%s, %s%s) makes the PUTs the port predicted", tostring(case.id),
			tostring(case.variant), tostring(case.device and case.device.kind),
			case.device and case.device.kind == "zone" and (" of " .. tostring(case.device.lamps)) or "")
		local knob = unknown_knob(case)
		if knob then
			pending(title .. ": knob " .. knob .. " is not one the replay applies")
		else
			it(title, function()
				check_puts(case)
			end)
		end
	end
end)

-- The levels the proxy heard of `kind`, as the case's `expect` lists them
-- (every listed field must match; the first entries of that kind in order).
local function check_levels(levels, kind, wanted)
	local seen = {}
	for _, l in ipairs(levels) do
		if l.kind == kind then seen[#seen + 1] = l end
	end
	for i, w in ipairs(wanted) do
		local l = seen[i]
		assert.is_not_nil(l, string.format("%s %d heard", kind, i))
		assert.is_true(math.abs(l.t - w.t) <= TOLERANCE_MS, string.format("%s %d at %s, not %s", kind, i, l.t, w.t))
		for _, field in ipairs({ "level", "target", "rate" }) do
			if w[field] ~= nil then
				assert.equal(w[field], l[field], string.format("%s %d %s", kind, i, field))
			end
		end
	end
end

describe("keypad replay: the hand-worked cases", function()
	local hand = require("fixtures.keypad_cases_hand")

	for _, case in ipairs(hand.cases) do
		it(tostring(case.id), function()
			local out = check_puts(case)
			assert.equal(0, out.service_missing, "every put has its service time")
			for kind, wanted in pairs(case.expect or {}) do
				check_levels(out.levels, kind, wanted)
			end
		end)
	end

	it("applies the knobs: no debounce (its 1 ms timer floor), a short glide, and the stop mode", function()
		local base = hand.cases[2]
		local function variant(knobs)
			local c = {}
			for k, v in pairs(base) do c[k] = v end
			c.knobs = knobs
			return replay(c).puts
		end
		local fast = variant({ debounce_ms = 0, stop_glide_ms = 150, stop_mode = "level" })
		-- commands:arm never arms a timer under 1 ms: "no debounce" is 1 ms.
		assert.equal(101, fast[1].t)
		assert.equal(1001, fast[2].t)
		assert.same({ on = { on = true }, dimming = { brightness = 70 }, dynamics = { duration = 150 } },
			decode(fast[2].body))
		-- #641: an urgent stop skips the debounce, whatever DEBOUNCE_MS is.
		local stop = variant({ debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "stop" })
		assert.equal(1001, stop[2].t)
		assert.same({ dimming_delta = { action = "stop" } }, decode(stop[2].body))
	end)

	it("leaves the knobs of one replay out of the next", function()
		local again = replay(hand.cases[2]).puts
		assert.equal(101, again[1].t)
		assert.same({ on = { on = true }, dimming = { brightness = 70 }, dynamics = { duration = 150 } },
			decode(again[2].body))
	end)
end)
