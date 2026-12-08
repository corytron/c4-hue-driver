-- syncbox/queue.lua against the cases gpu_toolkit.syncqueue_sim exported (#627,
-- docs/gpu-checks-design.md, row syncqueue; the fixture's header says how it
-- was written and what a case holds). Each case is one trial of the
-- simulator's torch port of the queue, replayed here against the real module
-- on the fake clock (tests/helpers/fake_c4.lua, c4.advance) with a stand-in
-- client that answers each PUT as the case says, a stand-in poller
-- (p:soon("command") reads 1 s on, keeping a read already due sooner) and a
-- small model of the box (tests/helpers/fake_syncbox.lua's
-- W.apply_execution for these fields: SB31 to SB44, SB55's order, the input
-- always linked). The spec checks every PUT (its time and body), every
-- write's callback (time, outcome, detail, count), and the box and the queue
-- at the end, as the simulator predicted: a port that drifts from queue.lua
-- fails here, in CI, where no GPU is needed. Re-export the fixture when
-- queue.lua changes on purpose (docs/gpu-checks-design.md §3).

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")
local fixture = require("fixtures.gpu.syncqueue")

local TIMEOUT_MS = 6000 -- syncbox/client.lua's timeout (contracts C2)
local AFTER_COMMAND_MS = 1000 -- syncbox/poller.lua's p:soon("command")
local TIMEOUT = "transfer failed (28): timeout"
local ANSWERS = {
	ok = { true, 200, {} },
	http503 = { false, 503, nil, "HTTP 503" },
	refused = { false, 400, { code = 15, message = "Invalid Value" }, "HTTP 400, box error 15: Invalid Value" },
	busy = { false, 400, { code = 16, message = "Invalid State" }, "HTTP 400, box error 16: Invalid State" },
	lost_answer = { false, nil, nil, TIMEOUT },
	lost_request = { false, nil, nil, TIMEOUT },
	not_paired = { false, nil, nil, "not paired" },
	client_busy = { false, nil, nil, "busy" },
}
local APPLIED = { ok = true, lost_answer = true }
local SYNC = { video = true, game = true, music = true }
local SYNC_ORDER = { "video", "game", "music" }
local ORDER = { "hdmiActive", "hdmiSource", "hueTarget", "mode", "syncActive", "video", "game", "music", "intensity",
	"brightness" }
local KNOWN = {}
for _, k in ipairs(ORDER) do KNOWN[k] = true end

-- The box -------------------------------------------------------------------------------------

local function new_box(b)
	local box = { mode = b.mode, input = b.input, last = b.last, ports = {}, levels = {}, brightness = b.brightness }
	for i = 1, 4 do box.ports[i] = b.ports[i] or nil end
	for i, m in ipairs(SYNC_ORDER) do box.levels[m] = b.levels[i] end
	return box
end

local function set_mode(box, mode)
	box.mode = mode
	if SYNC[mode] then
		box.last = mode
		box.ports[box.input] = mode
	end
end

local function switch_input(box, n)
	if n ~= box.input then
		box.input = n
		if SYNC[box.mode] then box.ports[n] = box.mode end
	end
end

-- One PUT /execution in SB55's order: power, input, mode, syncActive, the mode objects, intensity (on
-- the current or last sync mode, SB44), brightness.
local function apply(box, body)
	if body.hdmiActive == true and box.mode == "powersave" then
		set_mode(box, "passthrough")
	elseif body.hdmiActive == false and box.mode ~= "powersave" then
		set_mode(box, "powersave")
	end
	if body.hdmiSource ~= nil then
		switch_input(box, tonumber(tostring(body.hdmiSource):match("%d")))
	end
	if body.mode == "powersave" or body.mode == "passthrough" then
		if box.mode ~= body.mode then set_mode(box, body.mode) end
	elseif body.mode ~= nil then
		set_mode(box, body.mode)
	end
	if body.syncActive == true and not SYNC[box.mode] then
		set_mode(box, box.ports[box.input] or box.last)
	elseif body.syncActive == false and SYNC[box.mode] then
		set_mode(box, "passthrough")
	end
	for _, m in ipairs(SYNC_ORDER) do
		if body[m] ~= nil then box.levels[m] = body[m].intensity end
	end
	if body.intensity ~= nil then
		box.levels[SYNC[box.mode] and box.mode or box.last] = body.intensity
	end
	if body.brightness ~= nil then box.brightness = body.brightness end
end

-- A read as syncbox/state.lua models it (contracts C2), the fields the queue reads.
local function model(box)
	return {
		power = box.mode == "powersave" and "powersave" or "on",
		mode = box.mode,
		syncing = SYNC[box.mode] == true,
		input = box.input,
		intensity = box.levels[SYNC[box.mode] and box.mode or box.last],
		intensities = { video = box.levels.video, game = box.levels.game, music = box.levels.music },
		brightness = box.brightness,
	}
end

local function box_state(box)
	local ports, levels = {}, {}
	for i = 1, 4 do ports[i] = box.ports[i] or false end
	for i, m in ipairs(SYNC_ORDER) do levels[i] = box.levels[m] end
	return { mode = box.mode, input = box.input, last = box.last, ports = ports, levels = levels,
		brightness = box.brightness }
end

-- A PUT's body as "key=value" texts in queue.ORDER, a mode object as "video.intensity=high".
local function text(body)
	for k in pairs(body) do
		assert(KNOWN[k], "a PUT with a key the queue does not send: " .. tostring(k))
	end
	local parts = {}
	for _, k in ipairs(ORDER) do
		local v = body[k]
		if type(v) == "table" then
			parts[#parts + 1] = k .. ".intensity=" .. tostring(v.intensity)
		elseif v ~= nil then
			parts[#parts + 1] = k .. "=" .. tostring(v)
		end
	end
	return table.concat(parts, ", ")
end

-- One case -------------------------------------------------------------------------------------

local function replay(queue, case)
	local c4 = fake.install_c4()
	local run = { base = c4.now_ms, puts = {}, ends = {}, box = new_box(case.box), two = false, extra = false }
	local q

	local client = { n = 0 }
	function client:put(path, body, cb)
		assert(path == queue.PATH)
		self.n = self.n + 1
		run.puts[#run.puts + 1] = { c4.now_ms - run.base, text(body) }
		run.two = run.two or self.open ~= nil
		local a = case.answers[self.n]
		if not a then
			run.extra = true
			return nil -- never answered: the guard ends it
		end
		local kind = a[1]
		if kind == "not_paired" or kind == "client_busy" then
			local r = ANSWERS[kind]
			cb(r[1], r[2], r[3], r[4])
			return nil
		end
		local call = {}
		self.open = call
		local function close()
			if self.open == call then self.open = nil end
		end
		if kind == "never" then
			return { Cancel = function()
				if call.done then return end
				call.done = true
				close()
				if a[2] then apply(run.box, body) end
			end }
		end
		local delay = (kind == "lost_answer" or kind == "lost_request") and TIMEOUT_MS or a[2]
		local timer = c4:SetTimer(delay, function()
			close()
			if APPLIED[kind] then apply(run.box, body) end
			local r = ANSWERS[kind]
			cb(r[1], r[2], r[3], r[4])
		end)
		return { Cancel = function() timer:Cancel(); close() end }
	end

	local poller = { k = 0 }
	function poller:soon(reason)
		assert(reason == "command")
		local due = c4.now_ms + AFTER_COMMAND_MS
		if self.due and self.due <= due then return end
		if self.timer then self.timer:Cancel() end
		self.due = due
		self.timer = c4:SetTimer(AFTER_COMMAND_MS, function()
			self.due, self.timer = nil, nil
			self.k = self.k + 1
			if case.soon[self.k] ~= false then q:observe(model(run.box)) end
		end)
	end

	local function set_write(i)
		local w = case.writes[i]
		local fields = {}
		for k, v in pairs(w[2]) do
			fields[k] = SYNC[k] and { intensity = v } or v -- a mode object, written as its level
		end
		local opts = (w.alone or w.once) and { alone = w.alone, once = w.once } or nil
		local ok, why = q:set(fields, { kind = w[1], id = i }, nil, opts)
		assert(ok, why)
	end

	q = queue.new({
		client = client,
		poller = poller,
		log = log,
		timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
		now = function() return c4:GetTime() end,
		on_done = function(tag, ok, _, why, detail)
			local e = run.ends[tag.id]
			if e then
				e.n = e.n + 1
				return
			end
			run.ends[tag.id] = { t = c4.now_ms - run.base, why = ok and "ok" or why, detail = detail, n = 1 }
			local chain = case.writes[tag.id].chain
			if chain then set_write(chain) end
		end,
	})

	-- The events and the regular reads in time order, the events first within a millisecond (after the
	-- timers due then, as c4.advance fires them).
	local timeline, r = {}, 1
	for _, ev in ipairs(case.events) do
		while case.reads[r] and case.reads[r] < ev[1] do
			timeline[#timeline + 1] = { case.reads[r], "read" }
			r = r + 1
		end
		timeline[#timeline + 1] = ev
	end
	for k = r, #case.reads do
		timeline[#timeline + 1] = { case.reads[k], "read" }
	end

	for _, ev in ipairs(timeline) do
		c4.advance(run.base + ev[1] - c4.now_ms)
		local what = ev[2]
		if what == "set" then
			set_write(ev[3])
		elseif what == "clear" then
			q:clear()
		elseif what == "cancel" then
			q:cancel_kind(ev[3], ev[4], ev[5] and { not_out = true } or nil)
		elseif what == "self" then
			if ev[3] == "mode" then
				set_mode(run.box, ev[4])
			elseif ev[3] == "input" then
				switch_input(run.box, ev[4])
			elseif ev[3] == "brightness" then
				run.box.brightness = ev[4]
			else
				run.box.levels[ev[4]] = ev[5]
			end
		elseif what == "read" then
			q:observe(model(run.box))
		else
			error("unknown event " .. tostring(what))
		end
	end
	c4.advance(run.base + case.horizon - c4.now_ms)

	local ends = {}
	for i = 1, #case.writes do
		local e = run.ends[i]
		if not e then
			ends[i] = { n = 0 }
		else
			ends[i] = { e.t, e.why, e.detail }
			if e.n ~= 1 then ends[i].n = e.n end
		end
	end
	return run, q, ends
end

describe("syncbox/queue.lua against syncqueue_sim's cases (#627)", function()
	local queue, sink

	setup(function()
		sink = log.sink
		log.sink = function() end
		package.loaded["syncbox.queue"] = nil
		queue = require("syncbox.queue")
	end)

	teardown(function()
		log.sink = sink
	end)

	it("has the cases and the constants the simulator ported", function()
		assert.is_true(#fixture.cases > 0)
		assert.equal(100, queue.COALESCE_MS)
		assert.equal(2000, queue.RETRY_MS)
		assert.equal(4, queue.TRIES)
		assert.equal(3000, queue.READ_WAIT_MS)
		assert.equal(20000, queue.PUT_GUARD_MS)
	end)

	-- q:target() with each mode object written as its level, as the fixture writes it.
	local function flat(target)
		local out = {}
		for k, v in pairs(target) do
			out[k] = SYNC[k] and v.intensity or v
		end
		return out
	end

	for n, case in ipairs(fixture.cases) do
		it(string.format("case %d: trial %d (%s)", n, case.trial, case.why), function()
			local run, q, ends = replay(queue, case)
			assert.is_false(run.extra, "more PUTs than the simulator predicted")
			assert.is_false(run.two, "a PUT sent while another was out")
			assert.same(case.puts, run.puts)
			assert.same(case.ends, ends)
			assert.same(case.final.box, box_state(run.box))
			assert.equal(case.final.pending, q:pending())
			assert.equal(case.final.idle, q:idle())
			assert.equal(case.final.held, q:held())
			assert.same(case.final.target, flat(q:target()))
		end)
	end
end)
