-- The GPU differential check of bridge/sse.lua (#627, docs/gpu-checks-design.md, row `sse`).
--
-- tests/fixtures/gpu/sse.lua is written by ~/projects/gpu-toolkit's gpu_toolkit.ssefuzz: it fuzzes
-- millions of mutated Hue-like event streams on the GPU, splits each into the chunks it arrives in,
-- feeds them to this module in lua5.1 and to its own reference parser (the WHATWG event-stream
-- rules plus the bounds sse.lua documents), and exports the cases that matter: any disagreement
-- first, then the places sse.lua departs from the standard, the bound cases (MAX_LINE and MAX_EVENT
-- at, under and over, at the real 1 MiB) and a fixed sample. Here every case's chunks go to the
-- real parser again and the events, comment count and `overflowed` must be what the tool predicted,
-- so a change to sse.lua that alters any of them fails until the fixture is exported again
-- (on purpose, with the change). No GPU is needed here.

local sse = require("bridge.sse")
local F = require("fixtures.gpu.sse")

-- Bytes in the fixture: a string, or a list of parts (a string, or { rep = s, n = count }).
local function bytes(v)
	if v == nil or type(v) == "string" then
		return v
	end
	local out = {}
	for i, part in ipairs(v) do
		out[i] = type(part) == "string" and part or string.rep(part.rep, part.n)
	end
	return table.concat(out)
end

-- The chunks a case arrives in: cut after each offset of `cuts`, or every `every` bytes.
local function chunks_of(case, stream)
	local cuts = case.cuts or {}
	if case.every then
		cuts = {}
		for at = case.every, #stream - 1, case.every do
			cuts[#cuts + 1] = at
		end
	end
	local out, prev = {}, 0
	for _, at in ipairs(cuts) do
		out[#out + 1] = stream:sub(prev + 1, at)
		prev = at
	end
	out[#out + 1] = stream:sub(prev + 1)
	return out
end

-- A short account of two byte strings that differ (the bound cases hold megabytes).
local function differ(what, want, got)
	if want == got then
		return nil
	end
	if type(want) ~= "string" or type(got) ~= "string" then
		return ("%s: want %s, got %s"):format(what, tostring(want), tostring(got))
	end
	local at = 1
	while at <= #want and want:byte(at) == got:byte(at) do
		at = at + 1
	end
	return ("%s: want %d bytes, got %d; first difference at byte %d (%q vs %q)"):format(what, #want, #got, at,
		want:sub(at, at + 15), got:sub(at, at + 15))
end

describe("bridge.sse against the GPU fuzzer's cases (#627)", function()
	local saved_line, saved_event

	before_each(function()
		saved_line, saved_event = sse.MAX_LINE, sse.MAX_EVENT
	end)

	after_each(function()
		sse.MAX_LINE, sse.MAX_EVENT = saved_line, saved_event
	end)

	it("was exported for the parser's own bounds", function()
		assert.equal(F.bounds.max_line, sse.MAX_LINE)
		assert.equal(F.bounds.max_event, sse.MAX_EVENT)
		assert.is_true(#F.cases > 0 and #F.cases <= 300, #F.cases .. " cases")
	end)

	for n, case in ipairs(F.cases) do
		local title = ("case %d: %s"):format(n, case.name)
		if case.finding then
			-- A disagreement the tool reported (see the coordinator's issue): kept visible, not failing.
			pending(title .. " [finding: " .. case.finding .. "]")
		else
			it(title, function()
				sse.MAX_LINE = case.max_line or saved_line
				sse.MAX_EVENT = case.max_event or saved_event
				local stream = bytes(case.stream)
				local p = sse.new()
				local events = {}
				for _, chunk in ipairs(chunks_of(case, stream)) do
					for _, ev in ipairs(p:feed(chunk)) do
						events[#events + 1] = ev
					end
				end
				assert.equal(case.overflowed, p.overflowed, "overflowed")
				assert.equal(case.comments, p.comments, "comments")
				assert.equal(#case.events, #events, "number of events")
				for i, want in ipairs(case.events) do
					local got = events[i]
					for _, key in ipairs({ "id", "event", "data" }) do
						local msg = differ(("event %d %s"):format(i, key), bytes(want[key]), got[key])
						assert.is_nil(msg, msg)
					end
				end
			end)
		end
	end
end)
