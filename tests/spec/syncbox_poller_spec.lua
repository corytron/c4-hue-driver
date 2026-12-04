-- syncbox/poller.lua (#534, docs/hdmi-sync-stage2-design.md §3.6, contracts
-- C2): the box's state read again and again, one read at a time; 5 s while
-- the box is on, 30 s in power save, 60 s after 3 failures in a row; a read
-- 1 s after a command and at once on a hint (at most one per 2 s); offline
-- after 5 minutes without an answer (#428), online at the next good read;
-- polling stops on a 401 or 403; p:hurry (#586, docs/syncbox-resync-design.md
-- 3.4, 6.1; cases K26 and K42) speeds the 5 s up while a sync is kept or held.
-- The client is a stand-in that records each GET and answers when the spec
-- says; timers run on the fake clock
-- (tests/helpers/fake_c4.lua, c4.advance). States are written by hand from
-- docs/syncbox-api-research.md §2's field names. Placeholders only: box
-- 0A1B2C3D4E5F.

if not package.path:find("src/hue_syncbox/?.lua", 1, true) then
	package.path = "src/hue_syncbox/?.lua;" .. package.path
end

local fake = require("helpers.fake_c4")
local log = require("common.log")

local function box_state(over)
	local raw = {
		device = { name = "Living Room Box", deviceType = "HSB2", uniqueId = "0A1B2C3D4E5F", apiLevel = 14,
			firmwareVersion = "2.5.4" },
		execution = { mode = "video", syncActive = true, hdmiActive = true, hdmiSource = "input1", brightness = 100,
			lastSyncMode = "video", video = { intensity = "high" } },
		hdmi = { input1 = { name = "Apple TV", type = "appletv", status = "linked" } },
		behavior = { arcBypassMode = 0, soloMode = 0 },
		hue = { bridgeUniqueId = "001788FFFE123ABC", connectionState = "connected", groups = {} },
	}
	for k, v in pairs(over or {}) do raw.execution[k] = v end
	return raw
end

local function powersave()
	return box_state({ mode = "powersave", syncActive = false, hdmiActive = false })
end

-- The changes of the box's own fields: the derived ones syncbox/state.lua adds for
-- #602 (model.awake, model.picture, 4.1 and 16.2) are left out, so this spec reads the
-- poller, not the model's derivations.
local DERIVED = { awake = true, picture = true }
local function measured(changes)
	local out = {}
	for _, name in ipairs(changes) do
		if not DERIVED[name] then out[#out + 1] = name end
	end
	return out
end

describe("syncbox/poller.lua (#534)", function()
	local poller, c4, client, p, seen, lines

	-- The stand-in client: get records the call; the spec answers the oldest
	-- one still open. opts.handles: get returns a handle with Cancel.
	local function new_client(opts)
		opts = opts or {}
		local cl = { calls = {}, cancelled = 0 }
		function cl:get(path, cb)
			if self.raise then error("transfer refused", 0) end
			local call = { path = path, cb = cb, at = c4.now_ms }
			self.calls[#self.calls + 1] = call
			if self.sync then
				local answer = self.sync
				cb(answer[1], answer[2], answer[3], answer[4])
				call.answered = true
			end
			if opts.handles then
				return { Cancel = function() call.cancelled = true; cl.cancelled = cl.cancelled + 1 end }
			end
		end
		function cl:open()
			local n = 0
			for _, call in ipairs(self.calls) do
				if not call.answered and not call.cancelled then n = n + 1 end
			end
			return n
		end
		function cl:answer(ok, status, decoded, err)
			for _, call in ipairs(self.calls) do
				if not call.answered and not call.cancelled then
					call.answered = true
					call.cb(ok, status, decoded, err)
					return call
				end
			end
			error("no read is open")
		end
		function cl:good(raw) return self:answer(true, 200, raw or box_state()) end
		function cl:silent() return self:answer(false, nil, nil, "transfer failed (28): timeout") end
		return cl
	end

	local function new_poller(extra)
		local deps = {
			client = client,
			log = log,
			timer = function(ms, fn) return c4:SetTimer(ms, function() fn() end) end,
			now = function() return c4:GetTime() end,
			on_state = function(model, changes) seen[#seen + 1] = { "state", model, changes, at = c4.now_ms } end,
			on_offline = function(since) seen[#seen + 1] = { "offline", since, at = c4.now_ms } end,
			on_online = function() seen[#seen + 1] = { "online", at = c4.now_ms } end,
			on_refused = function(status) seen[#seen + 1] = { "refused", status, at = c4.now_ms } end,
		}
		for k, v in pairs(extra or {}) do deps[k] = v end
		return poller.new(deps)
	end

	-- Runs the clock for `ms` in 100 ms steps, answering every read as soon
	-- as it is open with answer() (a list: ok, status, decoded, err).
	local function respond(ms, answer)
		local stop = c4.now_ms + ms
		while c4.now_ms < stop do
			while client:open() > 0 do
				local a = answer()
				client:answer(a[1], a[2], a[3], a[4])
			end
			c4.advance(100)
		end
	end

	local function kinds()
		local out = {}
		for _, s in ipairs(seen) do out[#out + 1] = s[1] end
		return out
	end

	local function count(kind)
		local n = 0
		for _, s in ipairs(seen) do
			if s[1] == kind then n = n + 1 end
		end
		return n
	end

	-- The times between consecutive reads from call `from` on.
	local function gaps(from)
		local out = {}
		for i = (from or 1) + 1, #client.calls do
			out[#out + 1] = client.calls[i].at - client.calls[i - 1].at
		end
		return out
	end

	before_each(function()
		lines = {}
		log.sink = function(line) lines[#lines + 1] = line end
		log.set_debug(true)
		c4 = fake.install_c4()
		package.loaded["syncbox.poller"] = nil
		package.loaded["syncbox.state"] = nil
		poller = require("syncbox.poller")
		client = new_client()
		seen = {}
		p = new_poller()
	end)

	after_each(function()
		log.set_debug(false)
		log.sink = print
	end)

	describe("the cadence", function()
		it("reads at once on start, the whole state (GET /api/v1), then 5 s after each answer", function()
			p:start()
			assert.equal(1, #client.calls)
			assert.equal("", client.calls[1].path)
			assert.is_true(p:is_running())
			c4.advance(200)
			client:good()
			assert.equal(1, count("state"))
			local model, changes = seen[1][2], seen[1][3]
			assert.equal("0A1B2C3D4E5F", model.id)
			assert.truthy(#changes > 5) -- the first read reports every field
			assert.equal(model, p:last_model())
			c4.advance(4999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good()
			assert.same({}, seen[2][3])
		end)

		it("reads every 30 s in power save, and every 5 s once the box is on again", function()
			p:start()
			client:good(powersave())
			c4.advance(29999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good(box_state())
			assert.same({ "power", "mode", "syncing" }, measured(seen[2][3]))
			c4.advance(5000)
			assert.equal(3, #client.calls)
		end)

		it("slows to 60 s after 3 failed reads in a row, and back to 5 s after a good one", function()
			p:start()
			client:silent()
			c4.advance(5000)
			client:silent()
			c4.advance(5000)
			client:silent()
			c4.advance(59999)
			assert.equal(3, #client.calls)
			c4.advance(1)
			assert.equal(4, #client.calls)
			client:good()
			c4.advance(5000)
			assert.equal(5, #client.calls)
			assert.same({ 5000, 5000, 60000, 5000 }, gaps())
		end)

		it("never starts two reads at once", function()
			p:start()
			for _ = 1, 15 do
				p:soon("hint")
				p:soon("command")
				c4.advance(1000)
			end
			assert.equal(1, #client.calls)
			assert.equal(1, client:open())
		end)

		it("never leaves the client two reads, even when it gives one up", function()
			client = new_client({ handles = true })
			p = new_poller()
			p:start()
			for _ = 1, 300 do
				p:soon("hint")
				c4.advance(1000)
				assert.is_true(client:open() <= 1)
			end
			assert.is_true(#client.calls > 5)
			assert.is_true(client.cancelled >= #client.calls - 1) -- every one given up was dropped
		end)

		it("keeps polling when a callback raises", function()
			p = new_poller({ on_state = function() error("driver bug") end })
			p:start()
			client:good()
			c4.advance(5000)
			assert.equal(2, #client.calls)
			local text = table.concat(lines, "\n")
			assert.truthy(text:find("on_state failed: ", 1, true))
			assert.truthy(text:find("driver bug", 1, true))
		end)

		it("counts a client that raises as a failed read and goes on", function()
			client.raise = true
			p:start()
			assert.equal(0, #client.calls)
			client.raise = false
			c4.advance(5000)
			assert.equal(1, #client.calls)
		end)

		it("copes with a client that answers inside get", function()
			client.sync = { true, 200, box_state() }
			p:start()
			assert.equal(1, count("state"))
			c4.advance(5000)
			assert.equal(2, #client.calls)
			assert.equal(2, count("state"))
		end)
	end)

	describe("soon", function()
		it("reads 1 s after a command", function()
			p:start()
			client:good()
			c4.advance(1000)
			p:soon("command")
			c4.advance(999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
		end)

		it("reads at once on a hint, at most one read start per 2 s", function()
			p:start()
			client:good()
			c4.advance(500)
			p:soon("hint") -- 0.5 s after the last start: waits until 2 s
			assert.equal(1, #client.calls)
			c4.advance(1499)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good()
			c4.advance(3000)
			p:soon("hint") -- 3 s after the last start: at once
			assert.equal(3, #client.calls)
		end)

		it("follows a read in flight with the asked read", function()
			p:start()
			c4.advance(3000)
			p:soon("hint")
			p:soon("command")
			assert.equal(1, #client.calls)
			client:good() -- 3 s after the read started: the hint's read may go now
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good()
			c4.advance(4999)
			assert.equal(2, #client.calls) -- the cadence again, nothing pending
		end)

		it("keeps a read on_state asked for when it is due before the cadence's", function()
			local asked = false
			p = new_poller({ on_state = function()
				if not asked then
					asked = true
					p:soon("command")
				end
			end })
			p:start()
			client:good()
			c4.advance(1000)
			assert.equal(2, #client.calls)
		end)

		it("does nothing while stopped", function()
			p:soon("hint")
			c4.advance(60000)
			assert.equal(0, #client.calls)
		end)
	end)

	describe("offline and online (#428)", function()
		it("goes offline once after 5 minutes without an answer, online at the next good read", function()
			p:start()
			client:good()
			c4.advance(5000)
			local t0 = c4.now_ms
			client:silent()
			for _ = 1, 10 do
				c4.advance(60000)
				if client:open() > 0 then client:silent() end
				if c4.now_ms - t0 < 300000 then
					assert.equal(0, count("offline"))
				end
			end
			assert.equal(1, count("offline"))
			local off = seen[#seen]
			for _, s in ipairs(seen) do
				if s[1] == "offline" then off = s end
			end
			assert.equal(t0, off[2])
			assert.equal(t0 + 300000, off.at)
			assert.is_true(p:is_offline())
			c4.advance(60000)
			client:good()
			assert.same({ "state", "offline", "online", "state" }, kinds())
			assert.is_false(p:is_offline())
			c4.advance(5000)
			client:good()
			assert.equal(1, count("online"))
		end)

		it("does not go offline when the box comes back within 5 minutes", function()
			p:start()
			-- Silent for 200 s; the next read (at most 60 s on) is answered.
			respond(200000, function() return { false, nil, nil, "timeout" } end)
			respond(400000, function() return { true, 200, box_state() } end)
			assert.equal(0, count("offline"))
			assert.equal(0, count("online"))
			assert.is_true(count("state") > 50)
		end)

		it("counts the outage from the read that went unanswered, not from its timeout", function()
			p:start()
			client:good()
			c4.advance(5000)
			local t0 = c4.now_ms
			c4.advance(6000)
			client:silent()
			c4.advance(300000)
			for _, s in ipairs(seen) do
				if s[1] == "offline" then
					assert.equal(t0, s[2])
					assert.equal(t0 + 300000, s.at)
				end
			end
			assert.equal(1, count("offline"))
		end)

		it("is never offline while the box answers, even with errors", function()
			p:start()
			respond(720000, function() return { false, 500, { code = 500, message = "internal" }, "HTTP 500" } end)
			assert.equal(0, count("offline"))
			assert.same({ 5000, 5000, 60000, 60000 }, { gaps()[1], gaps()[2], gaps()[3], gaps()[4] })
		end)

		it("counts a body that is not the state as a failed read, not as silence", function()
			p:start()
			respond(600000, function() return { true, 200, { unexpected = true } } end)
			assert.equal(0, count("state"))
			assert.equal(0, count("offline"))
			assert.truthy(table.concat(lines, "\n"):find("not the box's state", 1, true))
		end)

		for _, err in ipairs({ "busy", "not paired", "no box address", "invalid request path" }) do
			it("does not count the client's own refusal '" .. err .. "' as silence", function()
				p:start()
				respond(600000, function() return { false, nil, nil, err } end)
				assert.equal(0, count("offline"))
				assert.equal(60000, gaps()[#gaps()])
			end)
		end

		it("gives up a read whose answer never comes, counting it unanswered", function()
			p:start()
			c4.advance(poller.READ_GUARD_MS)
			assert.equal(1, #client.calls)
			c4.advance(5000)
			assert.equal(2, #client.calls) -- the next read, though the first never answered
			client:good() -- the first one's late answer: ignored
			assert.equal(0, count("state"))
			client:good()
			assert.equal(1, count("state"))
			assert.truthy(table.concat(lines, "\n"):find("no answer within 20 s", 1, true))
		end)

		it("starts offline when the driver says so, and comes back once", function()
			p:start({ offline_since = 1234 })
			assert.is_true(p:is_offline())
			for _ = 1, 8 do
				client:silent()
				c4.advance(60000)
			end
			assert.equal(0, count("offline"))
			client:good()
			assert.same({ "online", "state" }, kinds())
		end)
	end)

	describe("refusals and stopping", function()
		for _, status in ipairs({ 401, 403 }) do
			it("stops on a " .. status .. " and says so", function()
				p:start()
				client:good()
				c4.advance(5000)
				client:answer(false, status, { code = 2, message = "Invalid Token" }, "HTTP " .. status)
				assert.same({ "state", "refused" }, kinds())
				assert.equal(status, seen[2][2])
				assert.is_false(p:is_running())
				c4.advance(600000)
				assert.equal(2, #client.calls)
				assert.equal(0, count("offline"))
			end)
		end

		it("may be started again from on_refused", function()
			p = new_poller({ on_refused = function() p:start() end })
			p:start()
			client:answer(false, 401, nil, "HTTP 401")
			assert.equal(2, #client.calls)
			assert.is_true(p:is_running())
			assert.equal(1, client:open())
		end)

		it("stops: no read, no callback, a late answer ignored", function()
			p:start()
			client:good()
			c4.advance(5000)
			p:stop()
			assert.is_false(p:is_running())
			client:good()
			assert.equal(1, count("state"))
			c4.advance(600000)
			assert.equal(2, #client.calls)
		end)

		it("does not go offline while stopped", function()
			p:start()
			client:silent()
			p:stop()
			c4.advance(600000)
			assert.equal(0, count("offline"))
		end)

		it("waits for the read of a stopped run before the first read of the next", function()
			p:start()
			p:stop()
			p:start()
			assert.equal(1, #client.calls)
			client:good() -- the stopped run's answer
			assert.equal(0, count("state"))
			assert.equal(2, #client.calls)
			client:good()
			assert.equal(1, count("state"))
		end)

		it("drops the read in flight from the client when it can, and reads at once after a start", function()
			client = new_client({ handles = true })
			p = new_poller()
			p:start()
			p:stop()
			assert.equal(1, client.cancelled)
			p:start()
			assert.equal(2, #client.calls)
			client:good()
			assert.equal(1, count("state"))
		end)

		it("reports every field again on the first read after a start", function()
			p:start()
			client:good()
			p:stop()
			p:start()
			client:good()
			assert.equal(2, count("state"))
			assert.same(seen[1][3], seen[2][3])
		end)

		it("needs a client", function()
			assert.has_error(function() poller.new({}) end)
		end)
	end)

	-- p:hurry (#586, docs/syncbox-resync-design.md 3.3, 3.4, 6.1; K26, K42): the
	-- regular cadence of a kept or held sync, 2 s while armed and 1 s holding.
	describe("hurry (#586)", function()
		local function silent() return { false, nil, nil, "transfer failed (28): timeout" } end

		-- Answers every read silently as it starts, one 100 ms step at a time, for
		-- `ms`; the gap between the starts shows the cadence.
		local function fail_for(ms)
			respond(ms, silent)
		end

		it("sets the regular cadence after each answer, until hurry(nil) (K26)", function()
			p:hurry(2000)
			p:start()
			client:good()
			c4.advance(1999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good()
			p:hurry(1000) -- brings the waiting read forward, counted from the last answer
			c4.advance(999)
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
			p:hurry(nil) -- while the read is in flight
			client:good()
			c4.advance(4999)
			assert.equal(3, #client.calls)
			c4.advance(1)
			assert.equal(4, #client.calls)
			assert.same({ 2000, 1000, 5000 }, gaps())
		end)

		it("never reads faster than 1 s, whatever it is asked", function()
			for _, v in ipairs({ 1000, 999, 500, 100, 1, 0, -5, 0.4 }) do
				client = new_client()
				seen = {}
				p = new_poller()
				p:hurry(v)
				p:start()
				client:good()
				c4.advance(999)
				assert.equal(1, #client.calls, tostring(v))
				c4.advance(1)
				assert.equal(2, #client.calls, tostring(v))
			end
		end)

		it("never starts two reads within 1 s of each other, with hints and commands as well", function()
			p:hurry(100)
			p:start()
			for _ = 1, 200 do
				while client:open() > 0 do client:good() end
				p:soon("hint")
				p:soon("command")
				c4.advance(100)
			end
			assert.is_true(#client.calls > 10) -- 20 s of it
			for _, gap in ipairs(gaps()) do
				assert.is_true(gap >= poller.HURRY_MIN_MS, "a gap of " .. gap .. " ms")
			end
		end)

		it("only speeds the poller up: nothing slower than the regular 5 s", function()
			p:hurry(20000)
			p:start()
			client:good()
			c4.advance(4999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
		end)

		it("clears for a value that is not a number", function()
			for _, v in ipairs({ "fast", true, {}, 0 / 0, math.huge, -math.huge }) do
				client = new_client()
				seen = {}
				p = new_poller()
				p:hurry(1000)
				p:hurry(v)
				p:start()
				client:good()
				c4.advance(4999)
				assert.equal(1, #client.calls, tostring(v))
				c4.advance(1)
				assert.equal(2, #client.calls, tostring(v))
			end
		end)

		it("tells what it counts now, in hurried()", function()
			assert.is_nil(p:hurried())
			p:hurry(2000)
			assert.equal(2000, p:hurried())
			p:start()
			client:good(powersave())
			assert.is_nil(p:hurried())
			c4.advance(30000)
			client:good()
			assert.equal(2000, p:hurried())
			p:hurry(nil)
			assert.is_nil(p:hurried())
		end)

		it("is ignored in power save, and counts again once the box is on", function()
			p:hurry(1000)
			p:start()
			client:good(powersave())
			c4.advance(29999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good(box_state())
			c4.advance(1000)
			assert.equal(3, #client.calls)
			assert.same({ 30000, 1000 }, gaps())
		end)

		it("is ignored while failing: three failed reads drop it to 60 s (K42, without through_failures)", function()
			p:hurry(1000)
			p:start()
			client:silent()
			c4.advance(1000)
			client:silent()
			c4.advance(1000)
			client:silent()
			c4.advance(59999)
			assert.equal(3, #client.calls)
			c4.advance(1)
			assert.equal(4, #client.calls)
			assert.same({ 1000, 1000, 60000 }, gaps())
			client:good() -- the box answers: the hurried cadence counts again
			c4.advance(1000)
			assert.equal(5, #client.calls)
		end)

		it("holds through failed reads with through_failures, for at most 30 s (K42)", function()
			p:hurry(1000, true)
			p:start()
			for _ = 1, 31 do
				client:silent()
				c4.advance(1000)
			end
			-- Answers at 0 to 29 s are followed by a read 1 s later; the answer at
			-- 30 s is the first to find the hold over.
			local g = gaps()
			for i = 1, 30 do
				assert.equal(1000, g[i], "gap " .. i)
			end
			assert.equal(31, #client.calls) -- the one at 30 s
			assert.is_nil(p:hurried())
			c4.advance(58999) -- 60 s after the answer at 30 s
			assert.equal(31, #client.calls)
			c4.advance(1)
			assert.equal(32, #client.calls)
			assert.equal(60000, gaps()[31])
		end)

		it("holds for as long as the caller names, never past 30 s", function()
			-- { the hold asked for, the first slow gap }: the answer at (n - 1) s is the
			-- first to find a hold of n - 1 s over.
			for _, c in ipairs({ { 5000, 6 }, { 20000, 21 }, { 29999, 31 }, { 120000, 31 } }) do
				client = new_client()
				seen = {}
				p = new_poller()
				p:hurry(1000, c[1])
				p:start()
				local t0 = c4.now_ms
				local reads = 0
				for _ = 1, 100 do
					if client:open() > 0 then
						reads = reads + 1
						client:silent()
					end
					c4.advance(1000)
				end
				-- The slow read comes 60 s after the answer that found the hold over.
				local g = gaps()
				local slow
				for i, gap in ipairs(g) do
					if gap == poller.FAILING_MS then slow = i break end
				end
				assert.equal(c[2], slow, "a hold of " .. c[1] .. " ms: the " .. tostring(slow) .. "th gap is the slow one")
				assert.equal(t0, client.calls[1].at)
				assert.is_true(reads >= c[2])
			end
		end)

		it("does not restart the hold when it is called again at every read", function()
			p:hurry(1000, true)
			p:start()
			for _ = 1, 31 do
				client:silent()
				p:hurry(1000, true)
				c4.advance(1000)
			end
			c4.advance(59000)
			assert.equal(60000, gaps()[31])
			-- A call without through_failures ends the hold; a later one starts a new one.
			p:hurry(1000)
			assert.is_nil(p:hurried()) -- failing, no hold
			p:hurry(1000, true)
			assert.equal(1000, p:hurried())
		end)

		it("ends the hold with a call without through_failures, and with hurry(nil)", function()
			for _, how in ipairs({ "plain", "nil" }) do
				client = new_client()
				seen = {}
				p = new_poller()
				p:hurry(1000, true)
				p:start()
				client:silent()
				c4.advance(1000)
				client:silent()
				c4.advance(1000)
				if how == "plain" then p:hurry(2000) else p:hurry(nil) end
				client:silent() -- the third failure: the hold is over
				c4.advance(59999)
				assert.equal(3, #client.calls, how)
				c4.advance(1)
				assert.equal(4, #client.calls, how)
			end
		end)

		it("takes number and zero or less for through_failures as a hold of that size, or none", function()
			for _, v in ipairs({ 0, -1, 0 / 0, false }) do
				client = new_client()
				seen = {}
				p = new_poller()
				p:hurry(1000, v)
				p:start()
				for _ = 1, 3 do
					client:silent()
					c4.advance(1000)
				end
				-- The third answer found no hold: the next read is 60 s on.
				assert.equal(3, #client.calls, tostring(v))
				assert.is_nil(p:hurried(), tostring(v))
			end
		end)

		it("never lets power save through, even with through_failures", function()
			p:hurry(1000, true)
			p:start()
			client:good(powersave())
			assert.is_nil(p:hurried())
			for _ = 1, 3 do
				c4.advance(30000) -- power save: 30 s, whatever was asked
				client:silent()
			end
			assert.is_nil(p:hurried()) -- failing, and the last good read was power save
			c4.advance(59999)
			assert.equal(4, #client.calls)
			c4.advance(1)
			assert.equal(5, #client.calls)
			assert.same({ 30000, 30000, 30000, 60000 }, gaps())
		end)

		it("keeps the hurried cadence through failed reads of 6 s, as a silent box makes them", function()
			p:hurry(1000, true)
			p:start()
			client:good()
			-- A box that does not answer: each read waits 6 s, then fails.
			local starts = {}
			local stop = c4.now_ms + 25000
			while c4.now_ms < stop do
				if client:open() > 0 then
					starts[#starts + 1] = c4.now_ms
					c4.advance(6000)
					client:silent()
				else
					c4.advance(100)
				end
			end
			for i = 2, #starts do
				assert.equal(7000, starts[i] - starts[i - 1], "read " .. i) -- 6 s of waiting and the 1 s cadence
			end
			assert.is_true(#starts >= 3)
		end)

		it("leaves the offline rule alone: offline once, 5 minutes after the first unanswered read", function()
			p:hurry(1000, true)
			p:start()
			local t0 = c4.now_ms
			fail_for(320000)
			assert.equal(1, count("offline"))
			for _, s in ipairs(seen) do
				if s[1] == "offline" then
					assert.equal(t0, s[2])
					assert.equal(t0 + 300000, s.at)
				end
			end
		end)

		it("makes the gap between a hint's reads 1 s while hurried, 2 s otherwise (K26)", function()
			-- Hurried at 2 s so the hint, not the cadence, brings the read.
			p:hurry(2000)
			p:start()
			client:good()
			c4.advance(500)
			p:soon("hint")
			c4.advance(499)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			assert.equal(1000, client.calls[2].at - client.calls[1].at)
			client:good()
			p:hurry(nil)
			c4.advance(500)
			p:soon("hint") -- 500 ms after the last read: 2 s from its start
			c4.advance(1499)
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
			assert.equal(2000, client.calls[3].at - client.calls[2].at)
		end)

		it("keeps the 2 s gap of a hint in power save and while failing without the hold", function()
			p:hurry(1000)
			p:start()
			client:good(powersave())
			c4.advance(500)
			p:soon("hint")
			c4.advance(1499)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			assert.equal(2000, client.calls[2].at - client.calls[1].at)
		end)

		it("gives the same 1 s to a command's read, hurried or not", function()
			p:hurry(2000)
			p:start()
			client:good()
			c4.advance(100)
			p:soon("command")
			c4.advance(999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
		end)

		it("brings a waiting regular read forward when it is called between reads", function()
			p:start()
			client:good() -- the next regular read waits until 5 s
			c4.advance(1500)
			p:hurry(2000) -- 2 s after the last answer: in 500 ms
			c4.advance(499)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			p:hurry(nil)
			client:good()
			c4.advance(4500)
			p:hurry(1000) -- due 3.5 s ago: the read comes now, from a timer
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
		end)

		it("leaves a read that is already due sooner alone", function()
			p:start()
			client:good()
			p:soon("command") -- a read in 1 s
			p:hurry(2000) -- 2 s after the answer: later than the command's read
			c4.advance(999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good()
			c4.advance(1999)
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
			assert.same({ 1000, 2000 }, gaps())
		end)

		it("starts no read while one is in flight, and none while stopped", function()
			p:hurry(1000)
			p:start()
			c4.advance(3000)
			assert.equal(1, client:open())
			p:hurry(1000)
			p:hurry(2000, true)
			c4.advance(10)
			assert.equal(1, #client.calls) -- the one in flight, once
			client:good() -- its schedule uses the cadence set meanwhile
			c4.advance(1999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good()
			p:stop()
			p:hurry(1000)
			c4.advance(60000)
			assert.equal(2, #client.calls)
		end)

		it("takes the cadence from a callback, after the answer that called it (the driver's use)", function()
			p = new_poller({ on_state = function(model)
				p:hurry(model.syncing and 2000 or nil)
			end })
			p:start()
			client:good() -- syncing: hurried from inside on_state
			c4.advance(1999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good(box_state({ syncActive = false, mode = "passthrough" })) -- not syncing: the regular cadence
			c4.advance(4999)
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
			assert.same({ 2000, 5000 }, gaps())
		end)

		it("outlives stop and start, and may be set before the first start", function()
			p:hurry(2000)
			p:start()
			client:good()
			p:stop()
			p:start()
			assert.equal(2, #client.calls)
			client:good()
			c4.advance(2000)
			assert.equal(3, #client.calls)
		end)

		it("does not double a read, with the hurried cadence and a read that takes long", function()
			client = new_client({ handles = true })
			p = new_poller()
			p:hurry(1000)
			p:start()
			for _ = 1, 100 do
				p:soon("hint")
				c4.advance(1000)
				assert.is_true(client:open() <= 1)
			end
			assert.is_true(#client.calls > 3)
		end)

		it("keeps polling when the hurry's own state is odd: stop inside a callback", function()
			p = new_poller({ on_state = function()
				p:hurry(1000, true)
				p:stop()
				p:hurry(nil)
			end })
			p:hurry(1000)
			p:start()
			client:good()
			assert.is_false(p:is_running())
			c4.advance(60000)
			assert.equal(1, #client.calls)
		end)
	end)

	-- p:set_idle (#602, docs/syncbox-awake-design.md 4.8, AD11, AR11): at rest the box is
	-- read every 60 s, awake or asleep; 5 s (30 s asleep) for 30 s after any write; the
	-- flag is ignored while hurried and while failing.
	describe("the at-rest cadence (#602)", function()
		-- Answers every read as it opens, for `ms`, with the box `asleep` or not.
		local function answer_for(ms, asleep)
			respond(ms, function() return { true, 200, asleep and powersave() or box_state() } end)
		end

		it("has the contract's constants", function()
			assert.equal(60000, poller.IDLE_MS)
			assert.equal(30000, poller.AFTER_WRITE_MS)
			assert.equal(5000, poller.ON_MS)
		end)

		it("reads every 60 s at rest with the box awake", function()
			p:set_idle(true)
			p:start()
			answer_for(300000)
			for i, gap in ipairs(gaps()) do
				assert.equal(poller.IDLE_MS, gap, "gap " .. i)
			end
			assert.equal(6, #client.calls) -- 0, 60, 120, 180, 240 and 300 s
			assert.is_true(p:resting())
		end)

		it("reads every 60 s at rest with the box in power save, not 30 s", function()
			p:set_idle(true)
			p:start()
			answer_for(300000, true)
			for i, gap in ipairs(gaps()) do
				assert.equal(poller.IDLE_MS, gap, "gap " .. i)
			end
		end)

		it("reads 1 s after a write, then every 5 s for 30 s from the write, then 60 s again", function()
			p:set_idle(true)
			p:start()
			client:good()
			c4.advance(1000)
			p:soon("command") -- the write's answer at 1 s
			answer_for(100000)
			local at = {}
			for i = 1, 10 do at[i] = client.calls[i] and (client.calls[i].at - client.calls[1].at) end
			-- 0 (the start), 2 s (the command's read), then 5 s apart while the window
			-- (1 s to 31 s) lasts, then 60 s.
			assert.same({ 0, 2000, 7000, 12000, 17000, 22000, 27000, 32000, 92000 },
				{ at[1], at[2], at[3], at[4], at[5], at[6], at[7], at[8], at[9] })
		end)

		it("keeps 30 s in power save inside the after-write window, then 60 s", function()
			p:set_idle(true)
			p:start()
			client:good(powersave())
			c4.advance(1000)
			p:soon("command")
			answer_for(200000, true)
			assert.same({ 2000, 30000, 60000 }, { gaps()[1], gaps()[2], gaps()[3] })
		end)

		it("is ignored while hurried: the hurried cadence counts", function()
			p:set_idle(true)
			p:hurry(2000)
			p:start()
			answer_for(10000)
			assert.same({ 2000, 2000, 2000, 2000, 2000 }, gaps())
			assert.is_false(p:resting())
			p:hurry(nil)
			answer_for(130000)
			assert.equal(poller.IDLE_MS, gaps()[#gaps()])
		end)

		it("is ignored while failing: 60 s as ever, then 60 s at rest again", function()
			p:set_idle(true)
			p:start()
			for _ = 1, 3 do
				client:silent()
				c4.advance(60000)
			end
			assert.is_false(p:resting())
			assert.same({ 60000, 60000, 60000 }, gaps())
			client:good()
			assert.is_true(p:resting())
		end)

		it("brings a read waiting at 60 s forward when the rest ends", function()
			p:set_idle(true)
			p:start()
			client:good() -- the next read waits until 60 s
			c4.advance(3000)
			p:set_idle(false) -- due 5 s after the answer: in 2 s
			c4.advance(1999)
			assert.equal(1, #client.calls)
			c4.advance(1)
			assert.equal(2, #client.calls)
			client:good()
			answer_for(10000) -- reads at 10 s and 15 s, the last one still open
			assert.equal(4, #client.calls)
			p:set_idle(true)
			p:set_idle(false) -- a read in flight: nothing moves
			c4.advance(100)
			assert.equal(4, #client.calls)
		end)

		it("leaves a read already waiting at 5 s alone when the rest begins, then 60 s", function()
			p:start()
			client:good()
			c4.advance(1000)
			p:set_idle(true)
			c4.advance(4000)
			assert.equal(2, #client.calls) -- the 5 s read went
			client:good()
			c4.advance(59999)
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
		end)

		it("takes only true: anything else clears it", function()
			for _, v in ipairs({ false, nil, 1, "yes", {} }) do
				client = new_client()
				seen = {}
				p = new_poller()
				p:set_idle(true)
				p:set_idle(v)
				p:start()
				client:good()
				c4.advance(5000)
				assert.equal(2, #client.calls, tostring(v))
			end
		end)

		it("outlives stop and start, and may be set before the first start", function()
			p:set_idle(true)
			p:start()
			client:good()
			p:stop()
			p:start()
			client:good()
			c4.advance(59999)
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
		end)

		it("keeps a hint's read at once and its 2 s gap at rest", function()
			p:set_idle(true)
			p:start()
			client:good()
			c4.advance(10000)
			p:soon("bridge hint")
			assert.equal(2, #client.calls)
			client:good()
			c4.advance(59999) -- a hint is not a write: no after-write window
			assert.equal(2, #client.calls)
			c4.advance(1)
			assert.equal(3, #client.calls)
		end)
	end)

	-- on_failed (#602 4.4, 4.7): keep-awake counts a silence from failed reads only.
	describe("on_failed (#602)", function()
		local failed

		before_each(function()
			failed = {}
			p = new_poller({ on_failed = function(silent, why) failed[#failed + 1] = { silent = silent, why = why } end })
		end)

		it("is called after every failed read, silent when the box did not answer", function()
			p:start()
			client:silent()
			c4.advance(5000)
			client:answer(false, 500, { code = 500 }, "HTTP 500")
			c4.advance(5000)
			client:good({ unexpected = true })
			c4.advance(60000)
			client:answer(false, nil, nil, "busy")
			assert.equal(4, #failed)
			assert.same({ true, false, false, false },
				{ failed[1].silent, failed[2].silent, failed[3].silent, failed[4].silent })
			assert.truthy(failed[1].why:find("timeout", 1, true))
		end)

		it("is not called for a good read, nor for a refusal (401, 403)", function()
			p:start()
			client:good()
			c4.advance(5000)
			client:answer(false, 401, nil, "HTTP 401")
			assert.equal(0, #failed)
		end)

		it("counts a read given up after READ_GUARD_MS", function()
			p:start()
			c4.advance(poller.READ_GUARD_MS)
			assert.equal(1, #failed)
			assert.is_true(failed[1].silent)
		end)

		it("keeps polling when on_failed raises", function()
			p = new_poller({ on_failed = function() error("driver bug") end })
			p:start()
			client:silent()
			c4.advance(5000)
			assert.equal(2, #client.calls)
			assert.truthy(table.concat(lines, "\n"):find("on_failed failed: ", 1, true))
		end)
	end)
end)
