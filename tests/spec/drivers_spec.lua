-- Driver-level tests: each driver loads against the fake runtime and its
-- entry points behave as Composer would see them.

local fake = require("helpers.fake_c4")
local log = require("common.log")

local CONFIG = '{"name":"Hue Bridge","swversion":"1968096020","bridgeid":"001788FFFE25B8F8","modelid":"BSB002"}'
local SHIPPED = "certs/hue_ca_bundle.pem"
-- For a bridge at 192.0.2.10: the self-check and the stream each use their
-- own spelling of the address so they get their own C4:url queues. The
-- stream rotates over a family of seven spellings (altaddr.stream_family),
-- one per connection, starting from the first after a fresh pairing.
local CHECK_URL = "https://192.00.02.10/clip/v2/resource/bridge"
local STREAM_URL = "https://192.000.002.10/eventstream/clip/v2"
local STREAM_URL_2 = "https://192.000.02.10/eventstream/clip/v2"
local STREAM_URL_3 = "https://192.000.2.10/eventstream/clip/v2"
local DOTTED_STREAM_URL = "https://192.0.2.10/eventstream/clip/v2"
local function rotating(spelling, index)
	return string.format("%s (own queue, spelling %d of 7)", spelling, index)
end

local function quiet()
	log.sink = function() end
end

-- A signed dev loop command, as tools/devctl.py run queues it: the
-- development handlers answer nothing else (docs/dev-loop.md).
local function signed(command, params)
	return require("common.devloop").execute(command, params)
end

-- One of Diagnostics' entries, as Composer sends the action (What is
-- actions.DIAGNOSTICS' value): since 2.0 the only way to beta 8's Test
-- Connection ("test"), Refresh All ("refresh") and Connect and Disconnect
-- Event Stream ("connect", "disconnect"), whose old names no longer answer
-- (O15, #514). `extra` adds parameters.
local function diagnostics(env, what, extra)
	local params = { ACTION = "Diagnostics", What = "diag:" .. what }
	for k, v in pairs(extra or {}) do params[k] = v end
	env.ExecuteCommand("LUA_ACTION", params)
end

local function paired_driver(extra)
	-- The C4:url stream (Web transfer); the network-connection stream has its own specs.
	local props = { ["Event Stream Transport"] = "Web transfer", ["Bridge IP Address"] = "192.0.2.10" }
	for k, v in pairs(extra or {}) do props[k] = v end
	local env, c4 = fake.load_driver("hue_bridge", props)
	c4.persist.hue_app_key = "abc123"
	c4.persist.hue_bridge_id = "001788fffe25b8f8"
	return env, c4
end

-- The identity check that precedes every keyed request: GET /api/0/config
-- without a key, answered with the paired bridge id unless told otherwise.
local function answer_identity(c4, bridgeid)
	local t = c4.last_transfer()
	if t and t.url:find("/api/0/config", 1, true) and not t.answered_identity then
		t.answered_identity = true
		assert.is_nil(t.headers["hue-application-key"], "the identity check carries no key")
		t:respond(200, '{"bridgeid":"' .. (bridgeid or "001788FFFE25B8F8") .. '","modelid":"BSB003","name":"Hue",'
			.. '"swversion":"1968096020","apiversion":"1.68.0"}')
	end
	return t
end

-- Answer the startup self-check (the GET via the check spelling) so the
-- stream can open. Returns the check transfer.
local function answer_check(c4, ok)
	answer_identity(c4)
	local t = c4.last_transfer()
	assert(t and t.url == CHECK_URL, "expected the self-check request, got " .. tostring(t and t.url))
	if ok == false then
		t:done(6, "Couldn't resolve host name")
	else
		t:respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}')
	end
	return t
end

describe("Hue Bridge driver", function()
	before_each(quiet)

	it("asks for an IP address when none is set", function()
		local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "" })
		env.OnDriverInit("DIT_ADDING")
		env.OnDriverLateInit("DIT_ADDING")
		assert.equal("Enter the bridge IP address", env.Properties["Status"])
		assert.equal("1", env.Properties["Driver Version"])
		assert.equal("Not paired", env.Properties["Event Stream"])
		assert.equal(0, #c4.transfers)
	end)

	it("opens the pairing window once a valid IP is entered on a never-paired driver (§1.2 action 1)", function()
		local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "" })
		env.OnDriverLateInit("DIT_STARTUP")
		env.Properties["Bridge IP Address"] = "192.0.2.10"
		env.OnPropertyChanged("Bridge IP Address")
		assert.equal("Pairing: contacting bridge", env.Properties["Status"])
		assert.equal("https://192.0.2.10/api/0/config", c4.last_transfer().url)
	end)

	it("waits up to 2 minutes for the link button, asking again every 3 s, then pairs", function()
		local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "192.0.2.10" })
		env.OnDriverLateInit("DIT_STARTUP")
		local LINK = '[{"error":{"type":101,"address":"","description":"link button not pressed"}}]'
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
		c4.last_transfer():respond(200, CONFIG)
		c4.last_transfer():respond(200, LINK)
		assert.truthy(env.Properties["Status"]:find("^Press the link button on the Hue bridge %(waiting [12]:%d%d%)"),
			env.Properties["Status"])
		local count = #c4.transfers
		c4.advance(3000)
		assert.equal(count + 1, #c4.transfers, "the next attempt after 3 s")
		c4.last_transfer():respond(200, CONFIG)
		c4.last_transfer():respond(200, '[{"success":{"username":"abc123","clientkey":"00"}}]')
		answer_identity(c4)
		assert.equal("abc123", c4.persist.hue_app_key)
	end)

	it("closes the pairing window after 2 minutes without the link button", function()
		local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "192.0.2.10" })
		env.OnDriverLateInit("DIT_STARTUP")
		local LINK = '[{"error":{"type":101,"address":"","description":"link button not pressed"}}]'
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
		for _ = 1, 60 do
			local t = c4.last_transfer()
			if not t.answered and t.url:find("/api/0/config", 1, true) then
				t.answered = true
				t:respond(200, CONFIG)
			end
			t = c4.last_transfer()
			if not t.answered and t.url:find("/api$") then
				t.answered = true
				t:respond(200, LINK)
			end
			if env.Properties["Status"]:find("^Pairing window closed") then break end
			c4.now_ms = c4.now_ms + 3000
			c4.fire_timers_of(3000)
		end
		assert.equal("Pairing window closed: press the link button on the Hue bridge, then run Pair Bridge again",
			env.Properties["Status"])
	end)

	it("lists the bridges that answer mDNS at the first load; a pick sets the address and pairs (D5)", function()
		local mdns_packet = require("helpers.mdns_packet")
		local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "" })
		env.OnDriverLateInit("DIT_STARTUP")
		assert.equal("No Hue bridge answered: type its address in Bridge IP Address", env.Properties["Bridges Found"])
		c4.advance(3000)
		assert.equal("Looking for Hue bridges on the network...", env.Properties["Bridges Found"])
		c4.net_status(6008, 5353, "ONLINE")
		c4.advance(10)
		local sent = c4.network[6008].ports[5353].sent
		assert.truthy(#sent >= 1, "the mDNS query went out on binding 6008")
		local qid = sent[#sent]:byte(1) * 256 + sent[#sent]:byte(2)
		c4.net_receive(6008, 5353, mdns_packet.answer({ id = "001788fffe25b8f8", model = "BSB002",
			ips = { "192.0.2.10" } }, qid))
		-- The search window ends, then the identity check of the answer (no key).
		for _ = 1, 20 do
			local t = c4.last_transfer()
			if t and not t.answered and t.url == "https://192.0.2.10/api/0/config" then
				t.answered = true
				assert.is_nil(t.headers["hue-application-key"])
				t:respond(200, CONFIG)
			end
			if env.Properties["Bridges Found"]:find("found: pick one", 1, true) then break end
			c4.advance(500)
		end
		assert.equal("1 Hue bridge found: pick one and click Set to pair", env.Properties["Bridges Found"])
		local lists = c4.calls_to("UpdatePropertyList")
		local items = lists[#lists][2]
		local label = items:match("([^,]*192%.0%.2%.10[^,]*)")
		assert.truthy(label, items)
		assert.truthy(items:find("Search again", 1, true), items)

		env.Properties["Bridges Found"] = label
		env.OnPropertyChanged("Bridges Found")
		assert.equal("192.0.2.10", env.Properties["Bridge IP Address"])
		assert.equal("Pairing: contacting bridge", env.Properties["Status"])
		assert.equal("https://192.0.2.10/api/0/config", c4.last_transfer().url)
	end)

	it("ignores an invalid IP", function()
		local env = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "not-an-ip" })
		env.OnDriverLateInit("DIT_STARTUP")
		assert.equal("Enter the bridge IP address", env.Properties["Status"])
	end)

	it("#317: streams on a network connection by default, with no address spelling or self-check", function()
		local env, c4 = fake.load_driver("hue_bridge", { ["Bridge IP Address"] = "192.0.2.10" })
		assert.equal("Network connection", env.Properties["Event Stream Transport"], "driver.xml default")
		env.OnDriverLateInit("DIT_STARTUP")
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
		c4.transfers[1]:respond(200, CONFIG)
		c4.transfers[2]:respond(200, '[{"success":{"username":"abc123","clientkey":"00"}}]')
		answer_identity(c4)
		assert.equal("Paired", env.Properties["Status"])
		-- The network connection's TLS check comes first (bridge/netcheck.lua):
		-- the decoy CA file on fresh binding 6100 gets silence for 10 s (a
		-- refused handshake, OS 3.4.3); 1.5 s after its close the Signify roots
		-- answer on fresh binding 6101. Each step and the verdict run from timers.
		c4.fire_timers_of(10000)
		c4.fire_timers_of(1)
		c4.now_ms = c4.now_ms + 1500
		c4.fire_timers_of(1500)
		c4.net_status(6101, 443, "ONLINE")
		c4.net_receive(6101, 443, "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
		c4.fire_timers_of(1)
		c4.fire_timers_of(1)
		for _, t in ipairs(c4.transfers) do
			assert.is_nil(t.url:find("/eventstream/", 1, true), "no C4:url stream: " .. t.url)
			assert.is_nil(t.url:find("192.00", 1, true), "no padded self-check: " .. t.url)
		end
		local created = c4.calls_to("CreateNetworkConnection")
		assert.equal(3, #created, "the decoy, the control, then the stream")
		assert.same({ 6100, "192.0.2.10", "SSL" }, { created[1][1], created[1][2], created[1][3] })
		assert.same({ 6101, "192.0.2.10", "SSL" }, { created[2][1], created[2][2], created[2][3] })
		assert.same({ 6001, "192.0.2.10", "SSL" }, { created[3][1], created[3][2], created[3][3] })
		assert.equal(3, #c4.calls_to("NetConnect"))
		assert.equal("192.0.2.10 (network connection, binding 6001)", env.Properties["Stream Address"])

		-- Forget Pairing leaves no address on the binding.
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "Yes, forget" })
		local addr = c4.calls_to("SetBindingAddress")
		assert.same({ 6001, "" }, { addr[#addr][1], addr[#addr][2] })
	end)

	it("pairs from the Composer action, self-checks, then streams on the padded spelling", function()
		local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "192.0.2.10" })
		env.OnDriverLateInit("DIT_STARTUP")
		assert.equal(0, #c4.transfers, "no network activity before pairing")

		env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
		c4.transfers[1]:respond(200, CONFIG)
		assert.equal("Hue Bridge v2, square (BSB002)", env.Properties["Bridge Model"])

		c4.transfers[2]:respond(200, '[{"error":{"type":101,"description":"link button not pressed"}}]')
		assert.truthy(env.Properties["Status"]:find("link button", 1, true))
		assert.equal(2, #c4.transfers, "no stream while unpaired")

		env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
		c4.transfers[3]:respond(200, CONFIG)
		c4.transfers[4]:respond(200, '[{"success":{"username":"abc123","clientkey":"00"}}]')
		-- Not "Paired" before the identity check has passed (#236).
		assert.equal("Checking the bridge at 192.0.2.10 before anything is sent", env.Properties["Status"])
		assert.equal("001788fffe25b8f8", env.Properties["Bridge ID"])

		answer_identity(c4)
		assert.equal("Paired", env.Properties["Status"])
		local check = c4.transfers[6]
		assert.equal(CHECK_URL, check.url, "self-check before the stream")
		assert.equal("abc123", check.headers["hue-application-key"])
		assert.equal(6, #c4.transfers, "the stream waits for the self-check")
		answer_check(c4)

		local s = c4.transfers[7]
		assert.equal(STREAM_URL, s.url)
		assert.equal("abc123", s.headers["hue-application-key"])
		assert.equal(SHIPPED, s.options.ssl_cabundle)
		assert.is_false(s.options.ssl_verify_host)
		assert.equal(3600, s.options.timeout, "driver.xml default")
		assert.equal(rotating("192.000.002.10", 1), env.Properties["Stream Address"])
		assert.equal("192.000.002.10", c4.persist.hue_stream_spelling, "the spelling in use is persisted")
	end)

	it("moves the stream to the next spelling on every reconnect so it never queues behind the old one", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		local first = c4.last_transfer()
		assert.equal(STREAM_URL, first.url)

		-- A restart (here: a timeout change) abandons the first transfer, which
		-- Cancel() does not end, so the second one takes the next spelling.
		env.Properties["Stream Timeout (s)"] = "900"
		env.OnPropertyChanged("Stream Timeout (s)")
		assert.is_true(first.cancelled)
		local second = c4.last_transfer()
		assert.equal(STREAM_URL_2, second.url)
		assert.equal("abc123", second.headers["hue-application-key"])
		assert.equal(rotating("192.000.02.10", 2), env.Properties["Stream Address"])
		assert.equal("192.000.02.10", c4.persist.hue_stream_spelling)

		-- At most two stream transfers are open at once (stream.MAX_ABANDONED):
		-- with the first still open, Disconnect and Connect abandon the second
		-- and the third waits for one of them to close (security review
		-- 2026-10-25, finding 5). The spelling moves on only for a transfer
		-- that opens.
		diagnostics(env, "disconnect")
		diagnostics(env, "connect")
		assert.equal(second, c4.last_transfer(), "no third transfer while two may be open")
		assert.equal("Waiting for an earlier stream transfer to close", env.Properties["Event Stream"])
		assert.equal("192.000.02.10", c4.persist.hue_stream_spelling, "the spelling waits too")
		-- The first one's next callback aborts it (the fake keeps a cancelled
		-- transfer silent, so its end stands for that callback); the retry
		-- then opens the third on the next spelling.
		first:done(-1, nil)
		c4.fire_timers()
		assert.equal(STREAM_URL_3, c4.last_transfer().url)
		local checks = 0
		for _, t in ipairs(c4.transfers) do
			if t.url == CHECK_URL then checks = checks + 1 end
		end
		assert.equal(1, checks, "no second self-check: the family is kept")
	end)

	it("a reloaded driver skips the spelling its predecessor's transfer still holds", function()
		local env, c4 = paired_driver()
		c4.persist.hue_stream_spelling = "192.000.02.10"
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		assert.equal(STREAM_URL_3, c4.last_transfer().url)
		assert.equal(rotating("192.000.2.10", 3), env.Properties["Stream Address"])
	end)

	it("wraps around the family and starts over when the persisted spelling is unknown", function()
		local env, c4 = paired_driver()
		c4.persist.hue_stream_spelling = "192.0.02.10" -- the family's last entry
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		assert.equal(STREAM_URL, c4.last_transfer().url)

		env, c4 = paired_driver()
		c4.persist.hue_stream_spelling = "10.000.002.143" -- from another address
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		assert.equal(STREAM_URL, c4.last_transfer().url)
	end)

	it("keeps a single spelling when only one octet can be padded, and says so", function()
		local env, c4 = paired_driver({ ["Bridge IP Address"] = "198.51.100.7" })
		env.OnDriverLateInit("DIT_STARTUP")
		answer_identity(c4)
		local check = c4.last_transfer()
		assert.equal("https://198.51.100.07/clip/v2/resource/bridge", check.url)
		check:respond(200, '{"data":[{"bridge_id":"001788fffe25b8f8"}]}')
		local first = c4.last_transfer()
		assert.equal("https://198.51.100.007/eventstream/clip/v2", first.url)
		assert.equal(3600, first.options.timeout, "still dual-queue: commands stay on the dotted address")
		assert.equal("198.51.100.007 (own queue, the only spelling)", env.Properties["Stream Address"])

		diagnostics(env, "disconnect")
		diagnostics(env, "connect")
		assert.equal("https://198.51.100.007/eventstream/clip/v2", c4.last_transfer().url)
	end)

	it("stays paired after pairing even when the store is not readable yet", function()
		local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = "192.0.2.10" })
		env.OnDriverLateInit("DIT_STARTUP")
		c4.PersistGetValue = function() return nil end

		env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
		c4.transfers[1]:respond(200, CONFIG)
		c4.transfers[2]:respond(200, '[{"success":{"username":"abc123","clientkey":"00"}}]')
		assert.equal("Checking the bridge at 192.0.2.10 before anything is sent", env.Properties["Status"])
		answer_check(c4)
		assert.equal("Paired", env.Properties["Status"])
		assert.equal(STREAM_URL, c4.transfers[5].url)
		assert.equal("abc123", c4.transfers[4].headers["hue-application-key"])
	end)

	it("self-checks then reconnects the stream on startup when already paired, and counts events", function()
		local env, c4 = paired_driver({ ["Stream Timeout (s)"] = "900" })
		env.OnDriverLateInit("DIT_STARTUP")
		assert.equal("Checking the bridge at 192.0.2.10 before anything is sent", env.Properties["Status"])
		answer_check(c4)
		assert.equal("Paired", env.Properties["Status"])
		local s = c4.last_transfer()
		assert.equal(STREAM_URL, s.url)
		assert.equal(900, s.options.timeout, "configured timeout honoured in dual-queue mode")

		s:respond_headers(200, {})
		s:chunk('id: 1:0\ndata: [{"type":"update","id":"x","creationtime":"t","data":[{"type":"light","id":"l"}]}]\n\n')
		assert.equal("1", env.Properties["Events Received"])
		assert.truthy(env.Properties["Last Event"]:match("^%d%d:%d%d:%d%d$"))
	end)

	it("writes the per-event rows at most once a second, the latest value last", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		local s = c4.last_transfer()
		s:respond_headers(200, {})
		local function event(n)
			s:chunk("id: " .. n .. ':0\ndata: [{"type":"update","id":"x","creationtime":"t",'
				.. '"data":[{"type":"light","id":"l"}]}]\n\n')
		end
		local function writes(name)
			local n = 0
			for _, args in ipairs(c4.calls_to("UpdateProperty")) do
				if args[1] == name then n = n + 1 end
			end
			return n
		end

		-- The first event of a burst lands at once, the rest wait for the timer.
		event(1)
		local first = writes("Events Received")
		assert.equal("1", env.Properties["Events Received"])
		assert.truthy(env.Properties["Last Event"]:match("^%d%d:%d%d:%d%d$"))
		event(2)
		event(3)
		assert.equal("1", env.Properties["Events Received"])
		assert.equal(first, writes("Events Received"), "no write per event inside the second")
		assert.truthy(env.Properties["Event Stream"]:find("1 containers", 1, true))

		local fired = 0
		for _, t in ipairs(c4.active_timers()) do
			if t.delay == 1000 then
				t.active = false
				t.callback(t, 0)
				fired = fired + 1
			end
		end
		assert.equal(1, fired, "one coalescing timer for the three rows")
		assert.equal("3", env.Properties["Events Received"])
		assert.equal(first + 1, writes("Events Received"), "one write for the whole burst")
		assert.truthy(env.Properties["Event Stream"]:find("3 containers", 1, true))

		-- A state change is never held back, and a value still waiting never
		-- overwrites it; the count still lands.
		event(4)
		diagnostics(env, "disconnect")
		assert.equal("Stopped", env.Properties["Event Stream"])
		c4.fire_timers()
		assert.equal("Stopped", env.Properties["Event Stream"])
		assert.equal("4", env.Properties["Events Received"])
	end)

	it("falls back to a shared queue with a short stream timeout when the self-check fails", function()
		local env, c4 = paired_driver({ ["Stream Timeout (s)"] = "900" })
		env.OnDriverLateInit("DIT_STARTUP")
		local logged = {}
		log.sink = function(...)
			for _, a in ipairs({ ... }) do
				logged[#logged + 1] = tostring(a)
			end
		end
		answer_check(c4, false)
		local s = c4.last_transfer()
		assert.equal(DOTTED_STREAM_URL, s.url)
		assert.equal(60, s.options.timeout, "capped so commands wait at most a minute")
		assert.equal("192.0.2.10 (shared queue with commands: self-check failed)", env.Properties["Stream Address"],
			"short enough for Composer's column; the detail goes to the log")
		assert.truthy(table.concat(logged, "\n"):find("Couldn't resolve host name", 1, true))
	end)

	it("uses a shared queue when no octet of the address can be padded", function()
		local env, c4 = paired_driver({ ["Bridge IP Address"] = "198.51.100.10" })
		env.OnDriverLateInit("DIT_STARTUP")
		answer_identity(c4)
		local s = c4.last_transfer()
		assert.equal("https://198.51.100.10/eventstream/clip/v2", s.url, "no self-check, straight to the stream")
		assert.equal(60, s.options.timeout)
		assert.truthy(env.Properties["Stream Address"]:find("no octet below 8", 1, true))
	end)

	it("starts the dev loop from the Dev Server property and stops it when cleared", function()
		local devloop = require("common.devloop")
		local env, c4 = paired_driver({ ["Dev Server"] = " 192.0.2.7:8080 " })
		local real_print = _G.print
		_G.print = function() end -- the loop's own messages bypass log.sink
		local ok, err = pcall(function()
			env.OnDriverLateInit("DIT_STARTUP")
			assert.is_true(devloop.running())
			local repeating = {}
			for _, args in ipairs(c4.calls_to("SetTimer")) do
				-- The bridge's five-minute row refresh (docs/motion-design.md D5) repeats too.
				if args[2] == true and args[1] ~= 300000 then repeating[#repeating + 1] = args[1] end
			end
			assert.same({ 3000 }, repeating, "one repeating poll timer")
			local startup
			for _, t in ipairs(c4.transfers) do
				if t.url == "http://192.0.2.7:8080/report" then startup = t end
			end
			assert.truthy(startup, "startup report posted to the dev server")
			assert.equal("startup", c4:JsonDecode(startup.data).event)

			env.Properties["Dev Server"] = ""
			env.OnPropertyChanged("Dev Server")
			assert.is_false(devloop.running())
		end)
		devloop.stop()
		_G.print = real_print
		assert(ok, err)
	end)

	it("a release build (no common.devloop) carries none of the development handlers", function()
		-- Under busted the dev loop module is always on the path; a release
		-- .c4z has neither it nor bridge/devtools.lua (tools/build.sh), and
		-- then driver.lua must register no dev handler and no Host override.
		package.loaded["common.devloop"] = nil
		package.preload["common.devloop"] = function() error("module 'common.devloop' not found") end
		local ok, err = pcall(function()
			local env, c4 = paired_driver({ ["Dev Server"] = "192.0.2.7:8080" })
			env.OnDriverLateInit("DIT_STARTUP")
			assert.is_nil(package.loaded["bridge.devtools"], "devtools not loaded without the dev loop")
			answer_check(c4)
			local transfers = #c4.transfers
			for _, action in ipairs({ "Hue Request", "Connection Test", "Check CA Pinning", "Reload Credentials",
				"Proxy Command", "Lights Report", "Probe Project" }) do
				env.ExecuteCommand("LUA_ACTION", { ACTION = action, Path = "/clip/v2/resource/light", Target = "Bridge" })
			end
			env.ExecuteCommand("HUE_LOG", { rid = "x", line = "hello" })
			env.Properties["Dev Server"] = ""
			env.OnPropertyChanged("Dev Server")
			assert.equal(transfers, #c4.transfers, "no dev action started a transfer")
			assert.equal("Paired", env.Properties["Status"])

			-- Diagnostics' connection check stays, on the dotted address
			-- whatever Host says.
			diagnostics(env, "test", { Host = "192.00.2.10" })
			assert.equal("https://192.0.2.10/clip/v2/resource/bridge", c4.last_transfer().url)
		end)
		package.preload["common.devloop"] = nil
		package.loaded["common.devloop"] = nil
		assert(ok, err)
	end)

	-- Security review 2026-11-13 I-4 to I-6 (#492): tools/build.sh writes
	-- common/build_kind.lua, "dev" or "release", into every package; the
	-- specs have none.
	describe("build kind (#492)", function()
		-- `fn()` with a package of that kind: common/build_kind.lua says it,
		-- and a release package has no common/devloop.lua.
		local function as_kind(kind, fn)
			package.preload["common.build_kind"] = function() return kind end
			if kind == "release" then
				package.loaded["common.devloop"] = nil
				package.preload["common.devloop"] = function() error("module 'common.devloop' not found") end
			end
			local ok, err = pcall(fn)
			package.preload["common.build_kind"] = nil
			package.loaded["common.build_kind"] = nil
			if kind == "release" then
				package.preload["common.devloop"] = nil
				package.loaded["common.devloop"] = nil
			end
			assert(ok, err)
		end

		-- A loaded bridge whose C4:AllowExecute calls are recorded.
		local function with_allow_execute()
			local env, c4 = paired_driver()
			local calls = {}
			c4.AllowExecute = function(_, value) calls[#calls + 1] = value end
			return env, c4, calls
		end

		it("a release build locks Composer's Lua window in OnDriverInit (I-5)", function()
			as_kind("release", function()
				local env, _, calls = with_allow_execute()
				env.OnDriverInit("DIT_STARTUP")
				assert.same({ false }, calls)
			end)
		end)

		it("a dev build, or one that does not say, leaves the Lua window as its package set it (I-5)", function()
			as_kind("dev", function()
				local env, _, calls = with_allow_execute()
				env.OnDriverInit("DIT_STARTUP")
				assert.same({}, calls, "dp3's --allowexecute line stays in charge")
			end)
			local env, _, calls = with_allow_execute()
			env.OnDriverInit("DIT_STARTUP")
			assert.same({}, calls, "no common/build_kind.lua: not a release build")
		end)

		it("a dev build's Driver Version reads <build>-dev; a release build's, or one without a kind, the build (I-4)",
			function()
				as_kind("dev", function()
					local env = paired_driver()
					env.OnDriverLateInit("DIT_STARTUP")
					assert.equal("1-dev", env.Properties["Driver Version"])
				end)
				as_kind("release", function()
					local env = paired_driver()
					env.OnDriverLateInit("DIT_STARTUP")
					assert.equal("1", env.Properties["Driver Version"])
				end)
				local env, c4 = paired_driver()
				env.OnDriverLateInit("DIT_STARTUP")
				assert.equal("1", env.Properties["Driver Version"])
				-- An empty version stays empty (its looks again follow), never "-dev".
				as_kind("dev", function()
					local env2, c42 = paired_driver()
					c42.config_info.version = nil
					env2.OnDriverLateInit("DIT_STARTUP")
					assert.equal("", env2.Properties["Driver Version"])
				end)
				assert.is_not_nil(c4)
			end)

		it("a release build uses no dev module a kept Lua state still holds, and warns at init (I-6)", function()
			local warned = {}
			log.sink = function(line) if line:find("[WARN]", 1, true) then warned[#warned + 1] = line end end
			local loop = rawget(_G, "__DEVLOOP")
			local host = type(loop) == "table" and loop.host or nil
			as_kind("release", function()
				local env = paired_driver()
				env.OnDriverInit("DIT_STARTUP")
				assert.same({}, warned, "nothing of the dev surface: no warning")
			end)
			-- The same release package loaded again into a Lua state that kept an
			-- earlier dev install's loop and key: its code requires neither (the
			-- stale loop would raise if started) and warns.
			local stale = { start = function() error("a release build started the dev loop") end, version = function() end }
			local ok, err = pcall(as_kind, "release", function()
				local env = paired_driver({ ["Dev Server"] = "192.0.2.7:8080" })
				package.loaded["common.devloop"] = stale
				package.loaded["common.devkey"] = "stale"
				if type(loop) == "table" then loop.host = "192.0.2.7:8080" end
				local chunk = assert(loadfile("src/hue_bridge/driver.lua"))
				setfenv(chunk, env)
				chunk()
				env.OnDriverInit("DIT_STARTUP")
				env.OnDriverLateInit("DIT_STARTUP")
				assert.is_nil(package.loaded["bridge.devtools"], "no development handler installed")
			end)
			package.loaded["common.devkey"] = nil
			package.loaded["common.devloop"] = nil
			if type(loop) == "table" then loop.host = host end
			assert(ok, err)
			assert.equal(1, #warned)
			assert.truthy(warned[1]:find("release build, but common.devloop, common.devkey", 1, true), warned[1])
			assert.truthy(warned[1]:find("Director kept the Lua state of an earlier install", 1, true), warned[1])
			if type(loop) == "table" then
				assert.truthy(warned[1]:find("a running dev loop", 1, true), warned[1])
			end
		end)
	end)

	it("leaves the dev loop alone when Dev Server is empty", function()
		local devloop = require("common.devloop")
		local env = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		assert.is_false(devloop.running())
	end)

	it("Reload Credentials reports whether the store can be read back", function()
		local lines = {}
		log.sink = function(line) table.insert(lines, line) end
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")

		-- #484 (C-2): a signed dev loop command or Diagnostics' (dev) entry,
		-- no longer a plain ExecuteCommand.
		signed("Reload Credentials")
		assert.equal("Stored credentials readable and match memory", env.Properties["Status"])
		local text = table.concat(lines, "\n")
		assert.truthy(text:find("key present (6 chars)", 1, true))
		assert.is_nil(text:find("abc123", 1, true), "the key itself is never logged")

		c4.PersistGetValue = function() return nil end
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics", What = "diag:reload_credentials" })
		assert.truthy(env.Properties["Status"]:find("NOT readable", 1, true))
	end)

	it("Test Connection uses the dotted address and flags a rejected key", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)

		diagnostics(env, "test")
		local t = c4.last_transfer()
		assert.equal("https://192.0.2.10/clip/v2/resource/bridge", t.url)
		t:respond(403, '{"errors":[{"description":"unauthorized"}]}')
		assert.truthy(env.Properties["Status"]:find("key rejected", 1, true))
	end)

	it("Test Connection can target an alternative spelling of the bridge address", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)

		signed("Test Connection", { Host = "192.00.2.10" })
		local t = c4.last_transfer()
		assert.equal("https://192.00.2.10/clip/v2/resource/bridge", t.url)
		assert.equal("abc123", t.headers["hue-application-key"])
		t:respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}')
		assert.truthy(env.Properties["Status"]:find("^Test OK: HTTP 200 via 192.00.2.10"))
	end)

	it("Test Connection reports a bridge ID mismatch", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)

		diagnostics(env, "test")
		c4.last_transfer():respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe000000"}]}')
		assert.truthy(env.Properties["Status"]:find("expected 001788fffe25b8f8", 1, true))
	end)

	it("Check CA Pinning reports the verdict in Status", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)

		signed("Check CA Pinning") -- #484 (C-2): signed only, or Diagnostics' (dev) entry
		c4.last_transfer():respond(200, "<html>")
		assert.equal(SHIPPED, c4.last_transfer().options.ssl_cabundle)
		c4.last_transfer():done(60, "SSL peer certificate or SSH remote key was not OK")
		assert.truthy(env.Properties["Status"]:find("^Pinning check passed"))
	end)

	-- Issue #239: it used to read "example.com unreachable" for every inconclusive answer.
	it("Check CA Pinning names the transfer's error in Status when the answer is inconclusive", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)

		env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics", What = "diag:check_pinning" }) -- #484
		c4.last_transfer():respond(200, "<html>")
		c4.last_transfer():done(28, "Timeout was reached")
		assert.equal("Pinning check inconclusive: example.com failed with the bundle for a reason other than its "
			.. "certificate (transfer failed (28): Timeout was reached)", env.Properties["Status"])
	end)

	it("Connection Test against the bridge pauses the driver's stream and restores it", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		local own = c4.last_transfer()
		assert.equal(STREAM_URL, own.url)

		-- #484 (C-2): Diagnostics' (dev) entry, or a signed command; no plain ExecuteCommand.
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics", What = "diag:connection_test:bridge" })
		assert.is_true(own.cancelled, "driver's own stream stopped for the test")
		local test_stream = c4.last_transfer()
		assert.equal(DOTTED_STREAM_URL, test_stream.url, "the experiment deliberately shares the command queue")
		assert.equal("abc123", test_stream.headers["hue-application-key"])

		test_stream:respond_headers(200, {})
		c4.fire_timers()                                         -- conntest's 1 ms hop out of OnHeaders
		c4.last_transfer():respond(200, '{"data":[]}')          -- step 2
		local n = #c4.transfers
		c4.transfers[n - 1]:respond(200, '{"data":[]}')          -- step 3a
		c4.transfers[n]:respond(200, '{"data":[]}')              -- step 3b
		c4.last_transfer():respond(200, "<html>")               -- step 4 control

		assert.truthy(env.Properties["Status"]:find(
			"Connection test (bridge): stream OK, GET with stream open OK, concurrent 2/2, control OK", 1, true))
		assert.is_true(test_stream.cancelled)
		-- Reopened on the family's next spelling: the stopped stream's transfer
		-- may still be alive on the first one.
		assert.equal(STREAM_URL_2, c4.last_transfer().url, "driver's stream reopened on its own, next spelling")
		assert.is_false(c4.last_transfer().cancelled)
	end)

	it("Connection Test against the diagnostic server needs the property", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		-- #484 (C-2): signed only, or Diagnostics' (dev) entry.
		signed("Connection Test", { Target = "Diagnostic Server" })
		assert.truthy(env.Properties["Status"]:find("^Set the Diagnostic Server property"))

		env.Properties["Diagnostic Server"] = " 192.0.2.7:8443 "
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics", What = "diag:connection_test:server" })
		local t = c4.last_transfer()
		assert.equal("https://192.0.2.7:8443/stream", t.url)
		assert.is_false(t.options.ssl_verify_peer, "diagnostic server is self-signed")
	end)

	it("brings the feed back by itself when an invalid address is corrected while paired", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		local stream_t = c4.last_transfer()
		assert.equal(DOTTED_STREAM_URL:gsub("192%.0%.2%.10", "192.000.002.10"), stream_t.url)

		env.Properties["Bridge IP Address"] = "not an address"
		env.OnPropertyChanged("Bridge IP Address")
		assert.is_true(stream_t.cancelled, "the feed stops while the address is invalid")
		local n = #c4.transfers

		env.Properties["Bridge IP Address"] = "192.0.2.10"
		env.OnPropertyChanged("Bridge IP Address")
		answer_check(c4)
		assert.is_true(#c4.transfers > n, "a new transfer after the self-check")
		assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true), "the feed is back without a click")
	end)

	it("sends nothing with the key to a bridge whose id is not the paired one", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		local t = c4.last_transfer()
		assert.equal("https://192.0.2.10/api/0/config", t.url)
		assert.is_nil(t.headers["hue-application-key"])
		local n = #c4.transfers
		answer_identity(c4, "AABBCCDDEEFF0011")
		assert.equal(n, #c4.transfers, "no self-check, no stream")
		assert.equal("Bridge at 192.0.2.10 reports ID aabbccddeeff0011, expected 001788fffe25b8f8; nothing is sent "
			.. "until the address is corrected", env.Properties["Status"])
		env.ExecuteCommand("HUE_SET", { rid = "l1", on = "true" })
		c4.fire_timers()
		assert.equal(n, #c4.transfers, "a command is refused before the identity is verified")

		-- A corrected address is checked afresh.
		env.Properties["Bridge IP Address"] = "192.0.2.12"
		env.OnPropertyChanged("Bridge IP Address")
		assert.equal("https://192.0.2.12/api/0/config", c4.last_transfer().url)
		answer_identity(c4)
		local check = c4.last_transfer()
		assert.equal("https://192.00.02.12/clip/v2/resource/bridge", check.url)
		check:respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}')
		assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true))
	end)

	it("asks an unreachable bridge for its identity again every 30 s and sends nothing meanwhile", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		local t = c4.last_transfer()
		t:done(6, "Couldn't resolve host name")
		assert.truthy(env.Properties["Status"]:find("^Bridge at 192.0.2.10 not reachable"), env.Properties["Status"])
		local n = #c4.transfers
		local retry
		for _, timer in ipairs(c4.active_timers()) do
			if timer.delay == 30000 then retry = timer end
		end
		assert.is_not_nil(retry, "the 30 s retry timer")
		retry.active = false
		retry.callback(retry, 0)
		assert.equal(n + 1, #c4.transfers)
		assert.equal("https://192.0.2.10/api/0/config", c4.last_transfer().url)
		answer_check(c4)
		assert.equal("Paired", env.Properties["Status"])
		assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true))
	end)

	it("word-wraps a long Last Action onto its continuation rows and hides them again", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		assert.equal(1, c4.property_attribs["Last Action (2)"], "continuation rows start hidden")
		answer_check(c4)
		-- Link Device's top row: every bound device the bridge does not know
		-- yet, one report per kind.
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Link Device", Device = "dev:suggested" })
		local text = fake.last_action(env)
		assert.truthy(text:find(" | Scenes: ", 1, true), text)
		assert.is_true(#env.Properties["Last Action"] <= 72)
		c4.fire_timers() -- the rows' visibility goes out as a batch after the texts
		assert.equal(0, c4.property_attribs["Last Action (2)"])
		assert.equal(1, c4.property_attribs["Last Action (5)"])
		env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Device", Device = "" })
		assert.equal("Not forgotten: pick a device under Device first", env.Properties["Last Action"])
		assert.equal("", env.Properties["Last Action (2)"], "a short text clears the rows")
		c4.fire_timers() -- the rows' visibility goes out as a batch after the texts
		assert.equal(1, c4.property_attribs["Last Action (2)"])
	end)

	it("shows the bridge's model, name and firmware from the identity check; refuses a first-generation bridge", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_identity(c4)
		assert.equal("Hue Bridge Pro (BSB003)", env.Properties["Bridge Model"])
		assert.equal("Hue", env.Properties["Bridge Name"])
		assert.equal("1968096020 (API 1.68.0)", env.Properties["Bridge Firmware"])

		local env2, c42 = paired_driver()
		env2.OnDriverLateInit("DIT_STARTUP")
		local n = #c42.transfers
		c42.last_transfer():respond(200, '{"bridgeid":"001788FFFE25B8F8","modelid":"BSB001","name":"Old",'
			.. '"swversion":"1935074050"}')
		assert.equal("Bridge at 192.0.2.10 is a Hue Bridge v1, round (BSB001): no CLIP v2 API; nothing is sent",
			env2.Properties["Status"])
		assert.equal("Hue Bridge v1, round (BSB001)", env2.Properties["Bridge Model"])
		assert.equal(n, #c42.transfers, "nothing sent to a first-generation bridge")
	end)

	it("Hue Request sends an authenticated request and summarises resource lists", function()
		local lines = {}
		log.sink = function(line) table.insert(lines, line) end
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)

		signed("Hue Request", { Method = "put",
			Path = "/clip/v2/resource/light/abc", Body = '{"metadata":{"name":"Desk"}}', Host = "192.00.002.10" })
		local t = c4.last_transfer()
		assert.equal("PUT", t.method)
		assert.equal("https://192.00.002.10/clip/v2/resource/light/abc", t.url)
		assert.equal("abc123", t.headers["hue-application-key"])
		assert.same({ metadata = { name = "Desk" } }, c4:JsonDecode(t.data))
		t:respond(200, '{"data":[{"rid":"abc","rtype":"light"}],"errors":[]}')
		assert.truthy(lines[#lines]:find("Hue Request PUT /clip/v2/resource/light/abc via 192.00.002.10: HTTP 200", 1, true))

		signed("Hue Request", { Path = "/clip/v2/resource/light" })
		c4.last_transfer():respond(200, '{"data":[{"id":"l1","type":"light","metadata":{"name":"Desk"}},'
			.. '{"id":"l2","type":"light","metadata":{"name":"Hall"}}],"errors":[]}')
		assert.truthy(lines[#lines]:find("2 items: l1=Desk; l2=Hall", 1, true))
	end)

	describe("dev actions for the light path", function()
		local env, c4, lines

		before_each(function()
			lines = {}
			log.sink = function(line) table.insert(lines, line) end
			env, c4 = paired_driver()
			-- A registered light whose light_v2 proxy (2005) consumes the protocol
			-- driver's (2004) binding 5001, as Director wires a proxy driver.
			c4.persist.hue_lights = { ["rid-1"] = { device_id = 2004, name = "Desk Lamp", model = "Hue color lamp",
				caps = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.2 } } }
			c4:Bind(2004, 5001, 2005, 5001, "LIGHT_V2")
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
		end)

		it("prints HUE_LOG lines with the light's name", function()
			env.ExecuteCommand("HUE_LOG", { rid = "rid-1", line = "[INFO] Hue Light: hello" })
			assert.truthy(lines[#lines]:find("[Desk Lamp] [INFO] Hue Light: hello", 1, true))
		end)

		it("Proxy Command sends a light_v2 command to the light's proxy by name", function()
			signed("Proxy Command", { Light = "desk lamp",
				Command = "SET_BRIGHTNESS_TARGET", LIGHT_BRIGHTNESS_TARGET = "50", RATE = "0" })
			local m = c4.sent[#c4.sent]
			assert.equal(2005, m.id)
			assert.equal("SET_BRIGHTNESS_TARGET", m.command)
			assert.same({ LIGHT_BRIGHTNESS_TARGET = "50", RATE = "0" }, m.params)
			assert.equal(2005, c4.persist.hue_lights["rid-1"].proxy_id, "proxy id cached in the registry")
		end)

		it("Proxy Command reports an unknown light", function()
			local before = #c4.sent
			signed("Proxy Command", { Light = "nope" })
			assert.equal(before, #c4.sent)
			assert.truthy(lines[#lines]:find("no registered light, zone light or scene matches", 1, true))
		end)

		it("Lights Report lists the registry and the owner-facing texts", function()
			local before = #lines
			signed("Lights Report", {})
			local text = table.concat(lines, "\n", before + 1)
			assert.truthy(text:find("Lights Report: 1 registered", 1, true))
			assert.truthy(text:find("Attention: ", 1, true))
			assert.truthy(text:find("Desk Lamp: device 2004", 1, true))
		end)
	end)

	it("wraps a long Attention onto its continuation rows and hides the unused ones (#334)", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		c4.advance(2000)
		assert.equal("None", env.Properties["Attention"])
		for i = 2, 6 do
			assert.equal(1, c4.property_attribs["Attention (" .. i .. ")"], "row " .. i .. " hidden")
		end
		-- A failed TLS check: its Attention item is longer than one row.
		local env2, c42 = paired_driver()
		c42.tls_ignores_cabundle = true
		env2.OnDriverLateInit("DIT_STARTUP")
		answer_identity(c42)
		c42.last_transfer():respond(200, CONFIG)
		c42.advance(2000)
		assert.truthy(#env2.Properties["Attention"] <= 72, env2.Properties["Attention"])
		assert.truthy(env2.Properties["Attention (2)"] ~= "", "the text continues on row 2")
		assert.equal(0, c42.property_attribs["Attention (2)"], "row 2 shown")
		assert.equal(1, c42.property_attribs["Attention (6)"], "row 6 hidden")
		assert.truthy(fake.attention(env2):find("keyed requests stopped (see the manual)", 1, true),
			"the end of the item is on a row, not cut")
	end)

	it("Forget Pairing stops the stream and clears the key", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		local s = c4.last_transfer()

		env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "Yes, forget" })
		assert.is_true(s.cancelled)
		assert.is_nil(c4.persist.hue_app_key)
		assert.truthy(env.Properties["Status"]:find("^Not paired"))
		assert.equal("Stopped", env.Properties["Event Stream"])
		assert.equal("", env.Properties["Stream Address"])
	end)

	it("re-checks and restarts the stream when the IP changes", function()
		local env, c4 = paired_driver()
		env.OnDriverLateInit("DIT_STARTUP")
		answer_check(c4)
		local first = c4.last_transfer()

		env.Properties["Bridge IP Address"] = "192.0.2.11"
		env.OnPropertyChanged("Bridge IP Address")
		assert.is_true(first.cancelled)
		answer_identity(c4)
		local check = c4.last_transfer()
		assert.equal("https://192.00.02.11/clip/v2/resource/bridge", check.url)
		check:respond(200, '{"data":[{"bridge_id":"001788fffe25b8f8"}]}')
		assert.equal("https://192.000.002.11/eventstream/clip/v2", c4.last_transfer().url)
		assert.equal("192.0.2.11", c4.persist.hue_bridge_ip)
	end)

	describe("review leftovers (docs/review-leftovers-design.md)", function()
		local KEY_STATUS = "Key rejected by the bridge (HTTP 403): checked again by itself; re-pair with "
			.. "Pair Bridge if it stays"

		it("stops the stream for good on a 403 and says the key was rejected; Pair Bridge clears it", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			local s = c4.last_transfer()
			assert.equal(STREAM_URL, s.url)
			s:respond(403, "<html>unauthorized</html>")
			c4.advance(1) -- #490 (N-6): the bridge's identity again, unkeyed, before the lock
			answer_identity(c4)
			assert.equal(KEY_STATUS, env.Properties["Status"])
			assert.equal("Stopped: key rejected (HTTP 403)", env.Properties["Event Stream"])
			local count = #c4.transfers
			c4.fire_timers()
			c4.fire_timers()
			assert.equal(count, #c4.transfers, "no reconnect with a rejected key")

			env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
			c4.last_transfer():respond(200, CONFIG)
			c4.last_transfer():respond(200, '[{"success":{"username":"newkey","clientkey":"00"}}]')
			answer_check(c4)
			assert.equal("Paired", env.Properties["Status"])
			assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true), "the stream starts again")
		end)

		it("checks a rejected key again by itself, 5 min, then 15 min later, and lifts the lock (D8)", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.last_transfer():respond(403, "<html>unauthorized</html>")
			c4.advance(1) -- #490 (N-6): the bridge's identity again, unkeyed, before the lock
			answer_identity(c4)
			assert.equal(KEY_STATUS, env.Properties["Status"])
			local count = #c4.transfers
			c4.advance(299 * 1000)
			assert.equal(count, #c4.transfers, "nothing before 5 minutes")
			c4.advance(2000)
			answer_identity(c4) -- #490 (N-6): and again before each re-check sends the key
			local t = c4.last_transfer()
			assert.equal("https://192.0.2.10/clip/v2/resource/bridge", t.url)
			assert.equal("abc123", t.headers["hue-application-key"], "the re-check carries the key it tests")
			t:respond(403, "<html>unauthorized</html>")
			assert.equal(KEY_STATUS, env.Properties["Status"], "still locked")
			count = #c4.transfers
			c4.advance(899 * 1000)
			assert.equal(count, #c4.transfers, "the second check waits 15 minutes")
			c4.advance(2000)
			answer_identity(c4)
			t = c4.last_transfer()
			assert.equal("https://192.0.2.10/clip/v2/resource/bridge", t.url)
			t:respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}')
			assert.equal("Paired", env.Properties["Status"])
			assert.truthy(env.Properties["Last Action"]:find("accepts the application key again", 1, true),
				env.Properties["Last Action"])
			assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true), "the stream starts again")
		end)

		it("#490 (N-6): does not lock the key when another bridge answers at the address", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.last_transfer():respond(403, "<html>unauthorized</html>")
			c4.advance(1)
			answer_identity(c4, "001788FFFE999999")
			assert.truthy(env.Properties["Status"]:find("reports ID 001788fffe999999", 1, true), env.Properties["Status"])
			local count = #c4.transfers
			c4.advance(3600 * 1000)
			for i = count + 1, #c4.transfers do
				assert.is_nil(c4.transfers[i].headers["hue-application-key"], "nothing keyed to the other bridge")
			end
		end)

		it("never re-checks a key that a re-check found refused at another bridge id", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.last_transfer():respond(403, "<html>unauthorized</html>")
			c4.advance(1) -- #490 (N-6)
			answer_identity(c4)
			c4.advance(301 * 1000)
			answer_identity(c4)
			c4.last_transfer():respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe999999"}]}')
			assert.equal(KEY_STATUS, env.Properties["Status"], "a different bridge id does not lift the lock")
		end)

		-- #490 (N-6): the hourly re-check sends the key only to the paired bridge.
		it("re-checks a rejected key only once the paired bridge answered at the address again, unkeyed", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.last_transfer():respond(403, "<html>unauthorized</html>")
			c4.advance(1)
			answer_identity(c4)
			assert.equal(KEY_STATUS, env.Properties["Status"])
			local count = #c4.transfers
			c4.advance(301 * 1000)
			local t = c4.last_transfer()
			assert.truthy(t.url:find("/api/0/config", 1, true), "first the identity, unkeyed")
			answer_identity(c4, "001788FFFE999999")
			for i = count + 1, #c4.transfers do
				assert.is_nil(c4.transfers[i].headers["hue-application-key"], "the key never went to the other bridge")
			end
		end)

		it("treats a keyed request answered 403 as a rejected key and starts no stream", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_identity(c4)
			local check = c4.last_transfer()
			assert.equal(CHECK_URL, check.url)
			check:respond(403, "<html>unauthorized</html>")
			c4.advance(1) -- #490 (N-6)
			local identity = answer_identity(c4)
			assert.equal(KEY_STATUS, env.Properties["Status"])
			assert.equal(identity, c4.last_transfer(), "no stream on a rejected key")
		end)

		-- #246: the stream address self-check's 401 or 403 rebuilt the stream
		-- right after the rejection, and the rebuild's stop wrote "Stopped".
		for _, code in ipairs({ 401, 403 }) do
			it("#246: a " .. code .. " to the stream address self-check reads the key-rejected text, not Stopped",
				function()
					local REJECTED = "Stopped: key rejected (HTTP " .. code .. ")"
					local env, c4 = paired_driver()
					env.OnDriverLateInit("DIT_STARTUP")
					answer_identity(c4)
					local check = c4.last_transfer()
					assert.equal(CHECK_URL, check.url)
					check:respond(code, "<html>unauthorized</html>")
					c4.advance(1) -- #490 (N-6)
					check = answer_identity(c4)
					assert.equal(REJECTED, env.Properties["Event Stream"])
					assert.equal(KEY_STATUS:gsub("403", tostring(code)), env.Properties["Status"])
					c4.fire_timers() -- the rows' coalescing timer: nothing waiting overwrites it
					assert.equal(REJECTED, env.Properties["Event Stream"])
					assert.equal(check, c4.last_transfer(), "no stream on a rejected key")

					-- A rebuild while the key stays rejected keeps the text too.
					env.Properties["Stream Timeout (s)"] = "900"
					env.OnPropertyChanged("Stream Timeout (s)")
					assert.equal(REJECTED, env.Properties["Event Stream"])
					assert.equal(check, c4.last_transfer(), "still no stream")

					-- The re-check of D8 still runs 5 minutes later, and its 200 lifts the stop.
					c4.advance(301 * 1000)
					answer_identity(c4) -- #490 (N-6): the identity first, unkeyed
					local t = c4.last_transfer()
					assert.equal("https://192.0.2.10/clip/v2/resource/bridge", t.url)
					t:respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}')
					assert.equal("Paired", env.Properties["Status"])
				end)
		end

		it("checks TLS with a decoy bundle and no key before the first keyed request", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			assert.equal(1, #c4.decoy_transfers)
			local decoy = c4.decoy_transfers[1]
			assert.equal("https://192.0.2.10/api/0/config", decoy.url)
			assert.equal("certs/decoy_ca.pem", decoy.options.ssl_cabundle)
			assert.is_true(decoy.options.ssl_verify_peer)
			assert.is_nil(decoy.headers["hue-application-key"], "the decoy request never carries the key")
			assert.equal("Paired", env.Properties["Status"])

			-- A new address is checked again.
			env.Properties["Bridge IP Address"] = "192.0.2.11"
			env.OnPropertyChanged("Bridge IP Address")
			answer_identity(c4)
			assert.equal(2, #c4.decoy_transfers)
		end)

		it("sends nothing keyed when the controller accepts the bridge with the decoy bundle", function()
			local env, c4 = paired_driver()
			c4.tls_ignores_cabundle = true
			env.OnDriverLateInit("DIT_STARTUP")
			answer_identity(c4)
			local decoy = c4.last_transfer()
			assert.equal("certs/decoy_ca.pem", decoy.options.ssl_cabundle)
			decoy:respond(200, CONFIG)
			assert.equal("TLS check failed: nothing is sent (see Attention)", env.Properties["Status"])
			assert.truthy(fake.attention(env):find("^TLS check failed: the controller accepted the bridge"))
			assert.equal(decoy, c4.last_transfer(), "no self-check and no stream")
			for _, t in ipairs(c4.transfers) do
				assert.is_nil(t.headers["hue-application-key"], "no request carried the key")
			end
		end)

		it("ignores the stream address check of an earlier bridge address", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_identity(c4)
			local old_check = c4.last_transfer()
			assert.equal(CHECK_URL, old_check.url)
			env.Properties["Bridge IP Address"] = "192.0.2.11"
			env.OnPropertyChanged("Bridge IP Address")
			local new_identity = c4.last_transfer()
			assert.equal("https://192.0.2.11/api/0/config", new_identity.url)
			old_check:respond(200, '{"data":[{"bridge_id":"001788fffe25b8f8"}]}')
			assert.equal(new_identity, c4.last_transfer(), "the late answer starts no stream")
		end)

		it("counts reconnects on the Event Stream row", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			local s = c4.last_transfer()
			s:respond_headers(200, {})
			assert.truthy(env.Properties["Event Stream"]:match("^Connected since %d%d:%d%d:%d%d$"))
			s:done(7, "Couldn't connect to server")
			c4.advance(1000) -- the reconnect after 1 s (within a minute: no outage check)
			local s2 = c4.last_transfer()
			assert.are_not.equal(s, s2)
			s2:respond_headers(200, {})
			assert.truthy(env.Properties["Event Stream"]:match(
				"^Connected since %d%d:%d%d:%d%d %(1 reconnect since %d%d%-%d%d %d%d:%d%d%)$"),
				env.Properties["Event Stream"])
		end)

		it("writes an unchanged Attention once and reconciles once per burst of binding changes", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			local function writes()
				local n = 0
				for _, args in ipairs(c4.calls_to("UpdateProperty")) do
					if args[1] == "Attention" then n = n + 1 end
				end
				return n
			end
			local reconciles = 0
			local bound = c4.GetBoundConsumerDevices
			c4.GetBoundConsumerDevices = function(self, ...)
				reconciles = reconciles + 1
				return bound(self, ...)
			end
			local before = writes()
			env.OnBindingChanged(1, "HUE_BRIDGE", true, 3001, 1)
			c4.fire_timers()
			local one = reconciles
			assert.is_true(one > 0)
			reconciles = 0
			env.OnBindingChanged(1, "HUE_BRIDGE", true, 3002, 1)
			env.OnBindingChanged(1, "HUE_BRIDGE", true, 3003, 1)
			env.OnBindingChanged(1, "HUE_BRIDGE", true, 3004, 1)
			c4.fire_timers()
			assert.equal(one, reconciles, "three binding changes, one reconcile")
			assert.equal(before, writes(), "the same Attention text is not written again")
		end)

		it("asks Director to log device messages only in Debug Mode", function()
			local env, c4 = paired_driver()
			c4.persist.hue_lights = { ["rid-1"] = { device_id = 2004, name = "Desk Lamp", model = "Hue color lamp",
				caps = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.2 } } }
			c4:Bind(2004, 5001, 2005, 5001, "LIGHT_V2")
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.sent = {}
			env.ExecuteCommand("HUE_HELLO", { rid = "rid-1", device_id = "2004" })
			assert.is_true(#c4.sent > 0)
			for _, m in ipairs(c4.sent) do
				assert.is_false(m.log_command, m.command)
			end
			env.Properties["Debug Mode"] = "On"
			env.OnPropertyChanged("Debug Mode")
			c4.sent = {}
			env.ExecuteCommand("HUE_HELLO", { rid = "rid-1", device_id = "2004" })
			assert.is_true(#c4.sent > 0)
			assert.is_true(c4.sent[1].log_command)
		end)

		it("strips control characters from list rows", function()
			local env, c4 = paired_driver()
			c4.persist.hue_lights = { ["rid-1"] = { device_id = 2004, name = "Desk\tLamp\n", model = "Hue color lamp",
				caps = {} } }
			c4:Bind(2004, 5001, 2005, 5001, "LIGHT_V2")
			env.OnDriverLateInit("DIT_STARTUP")
			for item in tostring(c4.property_lists["Lights"] or ""):gmatch("[^,]+") do
				assert.is_nil(item:find("%c"), item)
			end
		end)
	end)

	-- docs/security-fixes-2026-11-design.md, the bridge's rows.
	describe("security fixes of 2026-11-13 (#484 to #493)", function()
		local LIGHT_URL = "https://192.0.2.10/clip/v2/resource/light/"
		local CAPS = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.2 }

		-- Paired, its identity and TLS checked, with two lights in the
		-- registry: rid-1 linked (device 2004, bound) and rid-2 gone in Hue.
		local function with_lights(extra)
			local env, c4 = paired_driver(extra)
			c4.persist.hue_lights = {
				["rid-1"] = { device_id = 2004, name = "Desk Lamp", model = "Hue color lamp", caps = CAPS },
				["rid-2"] = { device_id = 2006, name = "Old Lamp", model = "Hue color lamp", caps = CAPS, state = "gone",
					gone_since = 1700000000 },
			}
			c4:Bind(2004, 5001, 2005, 5001, "LIGHT_V2")
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			return env, c4
		end

		-- The PUTs to the light path from transfer `from` on, as { rid, body, data }.
		local function light_puts(c4, from)
			local out = {}
			for i = from or 1, #c4.transfers do
				local t = c4.transfers[i]
				if t.method == "PUT" and t.url:find(LIGHT_URL, 1, true) == 1 then
					out[#out + 1] = { rid = t.url:sub(#LIGHT_URL + 1), body = c4:JsonDecode(t.data), data = t.data }
				end
			end
			return out
		end

		it("refuses a device message whose rid is no resource id, before the registry or a request sees it (#485)",
			function()
				local env, c4 = with_lights()
				local n, sent = #c4.transfers, #c4.sent
				local bad = { "x/../../grouped_light/g1", "rid-1?x=1", "rid 1", "rid-1\n", ("a"):rep(65) }
				for _, rid in ipairs(bad) do
					for _, command in ipairs({ "HUE_HELLO", "HUE_SET", "HUE_DIM", "HUE_GOODBYE", "HUE_SCENE_RECALL",
						"HUE_MOTION_HELLO", "HUE_LOAD_GROUPS" }) do
						env.ExecuteCommand(command, { rid = rid, device_id = "2004", on = "true", direction = "up",
							groups = "4001:0" })
					end
				end
				c4.advance(1000)
				assert.same({}, light_puts(c4, n + 1), "no request")
				assert.equal(sent, #c4.sent, "no answer to any device")
				for rid in pairs(c4.persist.hue_lights) do
					assert.truthy(rid == "rid-1" or rid == "rid-2", rid)
				end
				assert.is_nil(c4.persist.hue_tombstones and next(c4.persist.hue_tombstones), "nothing tombstoned")

				-- The same message with the light's own rid still works.
				env.ExecuteCommand("HUE_SET", { rid = "rid-1", on = "true" })
				c4.advance(100)
				assert.equal(1, #light_puts(c4, n + 1))
			end)

		it("sets and dims linked lights only, never one gone in Hue (#485)", function()
			local lines = {}
			log.sink = function(line) lines[#lines + 1] = line end
			local env, c4 = with_lights()
			local n = #c4.transfers
			env.ExecuteCommand("HUE_SET", { rid = "rid-2", on = "true" })
			env.ExecuteCommand("HUE_DIM", { rid = "rid-2", direction = "up", duration = "5000" })
			env.ExecuteCommand("HUE_SET", { rid = "rid-9", on = "true" })
			c4.advance(1000)
			assert.same({}, light_puts(c4, n + 1))
			local text = table.concat(lines, "\n")
			assert.truthy(text:find("HUE_SET for gone light rid-2", 1, true), text)
			assert.truthy(text:find("HUE_DIM for gone light rid-2", 1, true), text)
			assert.truthy(text:find("HUE_SET for unknown light rid-9", 1, true), text)
		end)

		it("sends no NaN, infinity or endless ramp in a light's PUT (#486)", function()
			local env, c4 = with_lights()
			local n = #c4.transfers
			env.ExecuteCommand("HUE_SET", { rid = "rid-1", on = "true", brightness = "nan", x = "inf", y = "0.3",
				mirek = "-inf", rate = "1e400" })
			c4.advance(100)
			local puts = light_puts(c4, n + 1)
			assert.equal(1, #puts)
			assert.same({ on = { on = true } }, puts[1].body, "every number that is not finite dropped")
			assert.is_nil(puts[1].data:lower():find("nan", 1, true))
			assert.is_nil(puts[1].data:lower():find("inf", 1, true))
			c4.transfers[#c4.transfers]:respond(200, '{"errors":[],"data":[]}')

			n = #c4.transfers
			env.ExecuteCommand("HUE_SET", { rid = "rid-1", brightness = "50", rate = "1e15" })
			c4.advance(100)
			puts = light_puts(c4, n + 1)
			assert.equal(6000000, puts[1].body.dynamics.duration, "a rate is at most 100 minutes, as the scenes'")
			c4.transfers[#c4.transfers]:respond(200, '{"errors":[],"data":[]}')

			n = #c4.transfers
			env.ExecuteCommand("HUE_DIM", { rid = "rid-1", direction = "up", duration = "inf" })
			c4.advance(100)
			puts = light_puts(c4, n + 1)
			assert.same({ dimming_delta = { action = "up", brightness_delta = 100 } }, puts[1].body,
				"an infinite duration is no duration")
		end)

		it("shows the bridge's model and firmware without control characters, capped (#489)", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			local t = c4.last_transfer()
			assert.truthy(t.url:find("/api/0/config", 1, true))
			local junk = ("x"):rep(500)
			t:respond(200, '{"bridgeid":"001788FFFE25B8F8","modelid":"BSB0\\u001b[31m03' .. junk .. '","name":"Hue",'
				.. '"swversion":"1968096020\\u0007' .. junk .. '","apiversion":"1.68.0\\n"}')
			for _, row in ipairs({ "Bridge Model", "Bridge Firmware" }) do
				local value = env.Properties[row]
				assert.is_nil(value:find("%c"), row .. ": " .. value)
				assert.truthy(#value <= 100, row .. " is " .. #value .. " bytes")
			end
		end)

		describe("Debug Mode turns itself Off after 8 hours (#493)", function()
			local HOURS_8 = 8 * 3600 * 1000

			-- The active timer armed for `delay` ms (Debug Mode's; no other timer
			-- of the bridge runs that long).
			local function debug_timer(c4, delay)
				local found
				for _, timer in ipairs(c4.active_timers()) do
					if timer.delay == delay then found = timer end
				end
				return found
			end

			local function fire(timer)
				timer.active = false
				timer.callback(timer, 0)
			end

			after_each(function() log.set_debug(false) end)

			it("keeps the deadline, turns itself Off with a Last Action, and On again starts 8 new hours", function()
				local env, c4 = with_lights()
				assert.is_nil(c4.persist.debug_mode_until)
				env.Properties["Debug Mode"] = "On"
				env.OnPropertyChanged("Debug Mode")
				assert.is_true(log.enabled("debug"))
				assert.equal(c4.now_ms + HOURS_8, c4.persist.debug_mode_until, "the deadline is what is kept")
				local timer = debug_timer(c4, HOURS_8)
				assert.is_not_nil(timer)

				c4.now_ms = c4.now_ms + HOURS_8
				fire(timer)
				assert.equal("Off", env.Properties["Debug Mode"])
				assert.is_false(log.enabled("debug"))
				assert.is_nil(c4.persist.debug_mode_until)
				assert.equal("Debug Mode turned itself Off after 8 hours", fake.last_action(env))

				env.Properties["Debug Mode"] = "On"
				env.OnPropertyChanged("Debug Mode")
				assert.equal(c4.now_ms + HOURS_8, c4.persist.debug_mode_until)
				env.Properties["Debug Mode"] = "Off"
				env.OnPropertyChanged("Debug Mode")
				assert.is_nil(c4.persist.debug_mode_until, "Off forgets the deadline")
				assert.is_nil(debug_timer(c4, HOURS_8))
			end)

			it("keeps the time that is left across a restart", function()
				local env, c4 = paired_driver({ ["Debug Mode"] = "On" })
				c4.persist.debug_mode_until = c4.now_ms + 3600 * 1000
				env.OnDriverLateInit("DIT_STARTUP")
				assert.is_true(log.enabled("debug"))
				assert.is_not_nil(debug_timer(c4, 3600 * 1000), "an hour was left")
				assert.equal("On", env.Properties["Debug Mode"])
			end)

			it("turns itself Off at the start when its time ran out meanwhile; no time, or one too far, is 8 hours",
				function()
					for _, stored in ipairs({ "past", "nan", "1e400", "far" }) do
						local env, c4 = paired_driver({ ["Debug Mode"] = "On" })
						local value = ({ past = c4.now_ms - 1, nan = "nan", ["1e400"] = "1e400",
							far = c4.now_ms + 100 * HOURS_8 })[stored]
						c4.persist.debug_mode_until = value
						env.OnDriverLateInit("DIT_STARTUP")
						if stored == "past" then
							assert.equal("Off", env.Properties["Debug Mode"], stored)
							assert.is_false(log.enabled("debug"), stored)
							assert.truthy(fake.last_action(env):find("^Debug Mode turned itself Off after 8 hours"), stored)
						else
							assert.equal(c4.now_ms + HOURS_8, c4.persist.debug_mode_until, stored)
							assert.is_not_nil(debug_timer(c4, HOURS_8), stored)
						end
						log.set_debug(false)
					end
				end)
		end)
	end)

	describe("security fixes (docs/security-fixes-design.md)", function()
		local KEY_STATUS = "Key rejected by the bridge (HTTP 403): checked again by itself; re-pair with "
			.. "Pair Bridge if it stays"
		local TEST_URL = "https://192.0.2.10/clip/v2/resource/bridge"
		local BRIDGE_OK = '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}'

		local function keyed(c4, from)
			local found = {}
			for i = from or 1, #c4.transfers do
				local t = c4.transfers[i]
				if t.headers and t.headers["hue-application-key"] then
					found[#found + 1] = t
				end
			end
			return found
		end

		local function last_to(c4, url)
			for i = #c4.transfers, 1, -1 do
				if c4.transfers[i].url == url then
					return c4.transfers[i]
				end
			end
		end

		-- Paired, TLS answered by a controller that ignores the decoy bundle,
		-- so the decoy request lands in c4.transfers for the spec to answer.
		local function at_decoy()
			local env, c4 = paired_driver()
			c4.tls_ignores_cabundle = true
			env.OnDriverLateInit("DIT_STARTUP")
			answer_identity(c4)
			local decoy = c4.last_transfer()
			assert.equal("certs/decoy_ca.pem", decoy.options.ssl_cabundle)
			return env, c4, decoy
		end

		it("Test Connection waits for the identity check and reports a different bridge without the key", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			local identity = c4.last_transfer()
			assert.truthy(identity.url:find("/api/0/config", 1, true))
			diagnostics(env, "test")
			assert.equal("Testing: checking the bridge identity first", env.Properties["Status"])
			assert.equal(identity, c4.last_transfer(), "the test joins the identity check in flight")
			answer_identity(c4, "001788FFFE456DEF")
			assert.equal("Bridge at 192.0.2.10 reports ID 001788fffe456def, expected 001788fffe25b8f8; nothing is sent "
				.. "until the address is corrected", env.Properties["Status"])
			assert.same({}, keyed(c4), "no request carried the key")
		end)

		it("Test Connection sends the key once the identity check passes, and the stream's start is kept", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			diagnostics(env, "test")
			answer_identity(c4)
			local test = last_to(c4, TEST_URL)
			assert.is_truthy(test, "the keyed test GET after the identity check")
			test:respond(200, BRIDGE_OK)
			assert.truthy(env.Properties["Status"]:find("^Test OK: HTTP 200 via 192.0.2.10"))
			local check = last_to(c4, CHECK_URL)
			assert.is_truthy(check, "the stream's pending start survived the test")
			check:respond(200, BRIDGE_OK)
			assert.equal(STREAM_URL, c4.last_transfer().url)
		end)

		it("Test Connection is refused after a failed TLS check, and nothing carries the key", function()
			local env, c4, decoy = at_decoy()
			decoy:respond(200, CONFIG)
			assert.equal("TLS check failed: nothing is sent (see Attention)", env.Properties["Status"])
			local count = #c4.transfers
			diagnostics(env, "test")
			assert.equal("Test refused: TLS check failed; nothing is sent (see Attention)", env.Properties["Status"])
			assert.equal(count, #c4.transfers)
			assert.same({}, keyed(c4))
		end)

		it("keeps a failed TLS verdict through Connect Event Stream and a new pairing", function()
			local env, c4, decoy = at_decoy()
			decoy:respond(200, CONFIG)
			diagnostics(env, "connect")
			assert.equal("Not connected: TLS check failed", env.Properties["Event Stream"])
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
			c4.last_transfer():respond(200, CONFIG)
			c4.last_transfer():respond(200, '[{"success":{"username":"newkey","clientkey":"00"}}]')
			c4.fire_timers()
			assert.same({}, keyed(c4), "the verdict holds until the next start or address change")
			assert.equal("TLS check failed: nothing is sent (see Attention)", env.Properties["Status"])
		end)

		it("blocks on an inconclusive TLS check until a conclusive one on a Director version never seen pinned", function()
			local env, c4, decoy = at_decoy()
			decoy:done(28, "Timeout was reached")
			assert.equal("TLS check inconclusive (transfer failed (28): Timeout was reached): nothing is sent; checking "
				.. "again in 30 s", env.Properties["Status"])
			assert.same({}, keyed(c4))
			assert.is_nil(c4.persist.tls_pinned_on)

			c4.fire_timers()
			answer_identity(c4)
			local again = c4.last_transfer()
			assert.equal("certs/decoy_ca.pem", again.options.ssl_cabundle, "asked again after 30 s")
			again:done(60, "SSL peer certificate or SSH remote key was not OK")
			assert.equal(c4.director_version, c4.persist.tls_pinned_on, "pinned is remembered for this version")
			assert.equal(CHECK_URL, c4.last_transfer().url, "then the keyed self-check")
			assert.equal("Paired", env.Properties["Status"])
		end)

		it("lets an inconclusive TLS check pass on a Director version that answered pinned before", function()
			local env, c4 = paired_driver()
			c4.tls_ignores_cabundle = true
			c4.persist.tls_pinned_on = c4.director_version
			env.OnDriverLateInit("DIT_STARTUP")
			answer_identity(c4)
			c4.last_transfer():done(28, "Timeout was reached")
			assert.equal(CHECK_URL, c4.last_transfer().url)

			local env2, c42 = paired_driver()
			c42.tls_ignores_cabundle = true
			c42.persist.tls_pinned_on = "3.3.0.100000"
			env2.OnDriverLateInit("DIT_STARTUP")
			answer_identity(c42)
			c42.last_transfer():done(28, "Timeout was reached")
			assert.same({}, keyed(c42), "another version (an upgraded OS) proves nothing")
		end)

		it("retries a failed resync after a connect by itself, 60 s later (contract §1.3)", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.last_transfer():respond_headers(200, {})
			-- Answer every GET of the chain the same way, one at a time.
			local function answer_chain(code)
				local paths = {}
				for _ = 1, 40 do
					local t = c4.transfers[#c4.transfers]
					if t.answered or not t.url:find("/clip/v2/resource/", 1, true) then break end
					paths[#paths + 1] = t.url:match("/clip/v2/resource/([%w_]+)")
					t.answered = true
					if code == 200 then
						t:respond(200, '{"errors":[],"data":[]}')
					else
						t:respond(code, '{"errors":[{"description":"busy"}],"data":[]}')
					end
				end
				return paths
			end
			c4.advance(2500)
			local failed = answer_chain(503)
			assert.truthy(#failed >= 1, "the resync after the connect ran")
			local count = #c4.transfers
			c4.advance(58 * 1000)
			assert.equal(count, #c4.transfers, "no retry before 60 s")
			c4.advance(3000)
			local retried = answer_chain(200)
			assert.truthy(#retried >= 4, "the retry read the chain again: " .. table.concat(retried, ", "))
			assert.equal("light", retried[1])
		end)

		it("#324: Refresh All reads every module from the bridge with the stream not connected", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.last_transfer():done(28, "Timeout was reached") -- the stream never connects
			local before = #c4.transfers
			diagnostics(env, "refresh")
			c4.advance(1) -- a click goes through the background engine at once
			local paths = {}
			for _ = 1, 30 do
				local t = c4.transfers[#c4.transfers]
				if #c4.transfers == before or t.answered then break end
				paths[#paths + 1] = t.url:match("/clip/v2/resource/([%w_]+)") or t.url
				t:respond(200, '{"errors":[],"data":[]}')
				t.answered = true
			end
			assert.truthy(#paths >= 4, "one GET at a time through the chain: " .. table.concat(paths, ", "))
			assert.equal("light", paths[1], "the lights first")
			assert.truthy(table.concat(paths, ","):find("motion", 1, true), "the motion module last")
			assert.truthy(env.Properties["Last Action"]:find("^Refreshed from the bridge: Lights: "),
				env.Properties["Last Action"])
		end)

		it("confirms a REST 401/403 with one GET of the bridge resource before it locks", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			local stream_t = c4.last_transfer()
			stream_t:respond_headers(200, {})
			local before = #c4.transfers
			-- The newest module GET of the resync chain not answered yet (the
			-- chain reads on while the bridge resource is asked).
			local function next_read()
				for i = #c4.transfers, before + 1, -1 do
					local t = c4.transfers[i]
					if t.url ~= TEST_URL and t.url:find("/clip/v2/resource/", 1, true) and not t.answered then
						return t
					end
				end
			end
			diagnostics(env, "refresh") -- Diagnostics' "Read everything from the bridge now"
			c4.advance(100) -- the click's resync starts at the background engine's next ticks
			local refused = c4.transfers[before + 1]
			assert.is_truthy(refused, "a keyed module request")
			refused.answered = true
			refused:respond(403, "<html>forbidden</html>")
			local confirm = last_to(c4, TEST_URL)
			assert.is_truthy(confirm, "one keyed GET of the bridge resource decides")
			assert.are_not.equal(KEY_STATUS, env.Properties["Status"], "not locked by one refusal")
			confirm:respond(200, BRIDGE_OK)
			assert.are_not.equal(KEY_STATUS, env.Properties["Status"])
			assert.is_false(stream_t.cancelled == true, "the stream keeps running")

			local second = next_read()
			assert.is_truthy(second, "the chain's next keyed GET")
			second.answered = true
			second:respond(403, "<html>forbidden</html>")
			local confirm_again = last_to(c4, TEST_URL)
			assert.are_not.equal(confirm, confirm_again, "the bridge resource is asked again")
			confirm_again:respond(403, "<html>forbidden</html>")
			c4.advance(1) -- #490 (N-6)
			answer_identity(c4)
			assert.equal(KEY_STATUS, env.Properties["Status"], "the bridge resource refused too: locked")
		end)

		it("a Test Connection that shows the key works clears the lock and starts the stream again", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			c4.last_transfer():respond(403, "<html>unauthorized</html>")
			c4.advance(1) -- #490 (N-6)
			answer_identity(c4)
			assert.equal(KEY_STATUS, env.Properties["Status"])
			local count = #c4.transfers
			diagnostics(env, "connect")
			assert.equal("Not connected: key rejected", env.Properties["Event Stream"])
			assert.equal(count, #c4.transfers, "Connect Event Stream presents no rejected key")

			diagnostics(env, "test")
			local test = c4.last_transfer()
			assert.equal(TEST_URL, test.url, "the test may send the key while locked")
			test:respond(200, BRIDGE_OK)
			assert.truthy(env.Properties["Status"]:find("^Test OK"))
			assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true), "the stream starts again")
		end)

		it("shows the bridge name without control characters", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			c4.last_transfer():respond(200, '{"bridgeid":"001788FFFE25B8F8","modelid":"BSB003","name":"Hue\\nBridge",'
				.. '"swversion":"1968096020","apiversion":"1.68.0"}')
			assert.equal("HueBridge", env.Properties["Bridge Name"])
		end)

		it("drops a Test Connection that waited for the identity check of an earlier address", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			diagnostics(env, "test")
			env.Properties["Bridge IP Address"] = "192.0.2.11"
			env.OnPropertyChanged("Bridge IP Address")
			answer_identity(c4)
			assert.is_nil(last_to(c4, TEST_URL), "no test to the old address")
			assert.is_nil(last_to(c4, "https://192.0.2.11/clip/v2/resource/bridge"), "nor to the new one")
		end)
	end)

	-- Issue #236: pairing another bridge (docs/bridge-compat-design.md,
	-- "Pairing another bridge (#236)"), Status while nothing is sent, the
	-- pairing failure's prefix, the feed after a rejected key and a new
	-- address, the Event Stream row after a restart, and a light imported
	-- under its Hue device's other name. The paired bridge 001788fffe123abc
	-- answers at 10.0.2.143; 001788fffe456def is another bridge.
	describe("pairing and Status (#236)", function()
		local IP, PAIRED, OTHER = "10.0.2.143", "001788fffe123abc", "001788fffe456def"
		local CHECKING = "Checking the bridge at 10.0.2.143 before anything is sent"
		local WAITING = "Not connected: bridge identity not verified yet"
		local REFUSED = "Pairing failed: Bridge at 10.0.2.143 reports ID 001788fffe456def, expected 001788fffe123abc; "
			.. "run Forget Pairing first to pair with another bridge"
		local OTHER_AT_IP = "Bridge at 10.0.2.143 reports ID 001788fffe456def, expected 001788fffe123abc; nothing is "
			.. "sent until the address is corrected"

		local function config_of(id, name)
			return '{"bridgeid":"' .. id:upper() .. '","modelid":"BSB003","name":"' .. (name or "Hue")
				.. '","swversion":"1968096020","apiversion":"1.68.0"}'
		end

		-- Paired with PAIRED at IP; `props` adds or overrides properties.
		local function house(props)
			local all = { ["Event Stream Transport"] = "Web transfer", ["Bridge IP Address"] = IP }
			for k, v in pairs(props or {}) do all[k] = v end
			local env, c4 = fake.load_driver("hue_bridge", all)
			c4.persist.hue_app_key = "abc123"
			c4.persist.hue_bridge_id = PAIRED
			return env, c4
		end

		-- Answer the newest transfer, which must be a request for `path`.
		local function answer(c4, path, code, body)
			local t = c4.last_transfer()
			assert(t and t.url:find(path, 1, true), "expected a request for " .. path .. ", got " .. tostring(t and t.url))
			t:respond(code, body)
			return t
		end

		-- The unkeyed GET /api/0/config of the identity check or of a pairing,
		-- answered by bridge `id` (default the paired one).
		local function identity(c4, id, name)
			local t = answer(c4, "/api/0/config", 200, config_of(id or PAIRED, name))
			assert.is_nil(t.headers["hue-application-key"])
			return t
		end

		-- The stream address self-check after a passed identity check.
		local function self_check(c4)
			return answer(c4, "/clip/v2/resource/bridge", 200, '{"errors":[],"data":[{"id":"x","type":"bridge",'
				.. '"bridge_id":"' .. PAIRED .. '"}]}')
		end

		local function streaming(c4)
			local t = c4.last_transfer()
			return t ~= nil and t.url:find("/eventstream/clip/v2", 1, true) ~= nil and not t.cancelled
		end

		local function set_address(env, value)
			env.Properties["Bridge IP Address"] = value
			env.OnPropertyChanged("Bridge IP Address")
		end

		local function pair(env)
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
		end

		-- The house's pairing predates the stored model: Bridges Found read
		-- "Paired with  at 10.0.2.x" on dev 467 while Bridge Model was right.
		it("Bridges Found names the model the identity check read when the pairing stored none", function()
			local env, c4 = house()
			env.OnDriverLateInit("DIT_STARTUP")
			assert.equal("Paired with the bridge at 10.0.2.143", env.Properties["Bridges Found"])
			identity(c4)
			assert.equal("Paired with Hue Bridge Pro (BSB003) at 10.0.2.143", env.Properties["Bridges Found"])
			assert.equal("Hue Bridge Pro (BSB003)", env.Properties["Bridge Model"])
		end)

		describe("Pair Bridge with another bridge (item 1)", function()
			it("is refused until Forget Pairing, before anything is shown or asked for", function()
				local env, c4 = house()
				env.OnDriverLateInit("DIT_STARTUP")
				identity(c4)
				self_check(c4)
				local s = c4.last_transfer()
				assert.is_true(streaming(c4))

				-- A replacement bridge now answers at the address.
				pair(env)
				local n = #c4.transfers
				identity(c4, OTHER, "Replacement")
				assert.equal(REFUSED, env.Properties["Status"])
				assert.equal(n, #c4.transfers, "no key requested")
				assert.same({ "abc123", PAIRED }, { c4.persist.hue_app_key, c4.persist.hue_bridge_id }, "nothing stored")
				assert.equal(PAIRED, env.Properties["Bridge ID"])
				assert.equal("Hue", env.Properties["Bridge Name"], "the rows are not rewritten")
				assert.is_false(s.cancelled, "the stream is left alone")

				-- After Forget Pairing it pairs, and every later check expects it.
				env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "Yes, forget" })
				pair(env)
				identity(c4, OTHER, "Replacement")
				answer(c4, "/api", 200, '[{"success":{"username":"otherkey"}}]')
				assert.same({ "otherkey", OTHER }, { c4.persist.hue_app_key, c4.persist.hue_bridge_id })
				assert.equal(CHECKING, env.Properties["Status"])
				assert.equal(WAITING, env.Properties["Event Stream"])
				identity(c4, OTHER, "Replacement")
				assert.equal("Paired", env.Properties["Status"])
				assert.equal(OTHER, env.Properties["Bridge ID"])
				assert.equal("Replacement", env.Properties["Bridge Name"])
			end)

			it("lets Forget Pairing overtake the checks: no error, blank rows, the next bridge checked afresh", function()
				local env, c4 = house()
				env.OnDriverLateInit("DIT_STARTUP")
				local check = c4.last_transfer()
				env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "Yes, forget" })
				assert.has_no.errors(function() check:respond(200, config_of(OTHER, "Replacement")) end)
				assert.equal("Not paired: press the link button, then run Pair Bridge", env.Properties["Status"])
				assert.equal("", env.Properties["Bridge Name"])

				-- A TLS check of the paired bridge that ends after Forget Pairing
				-- proves nothing for the bridge paired next: it is checked afresh.
				env, c4 = house()
				c4.tls_ignores_cabundle = true
				env.OnDriverLateInit("DIT_STARTUP")
				identity(c4)
				local decoy = c4.last_transfer()
				env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "Yes, forget" })
				decoy:done(60, "SSL peer certificate or SSH remote key was not OK")  -- pinned
				pair(env)
				identity(c4, OTHER)
				answer(c4, "/api", 200, '[{"success":{"username":"otherkey"}}]')
				assert.equal(CHECKING, env.Properties["Status"])
				identity(c4, OTHER)
				assert.equal("Paired", env.Properties["Status"])
			end)

			it("is refused after an address change, and while the key is gone but the id is stored", function()
				local env, c4 = house()
				env.OnDriverLateInit("DIT_STARTUP")
				identity(c4)
				self_check(c4)
				set_address(env, "192.0.2.144")
				identity(c4, OTHER)
				assert.equal("Bridge at 192.0.2.144 reports ID 001788fffe456def, expected 001788fffe123abc; nothing is "
					.. "sent until the address is corrected", env.Properties["Status"])
				local n = #c4.transfers
				pair(env)
				identity(c4, OTHER)
				assert.equal("Pairing failed: Bridge at 192.0.2.144 reports ID 001788fffe456def, expected "
					.. "001788fffe123abc; run Forget Pairing first to pair with another bridge", env.Properties["Status"])
				assert.equal(n + 1, #c4.transfers, "the probe only")
				assert.equal(PAIRED, c4.persist.hue_bridge_id)

				-- The key unreadable after a restore, the id still stored.
				env, c4 = house()
				c4.persist.hue_app_key = nil
				env.OnDriverLateInit("DIT_STARTUP")
				assert.equal("Not paired: press the link button, then run Pair Bridge", env.Properties["Status"])
				pair(env)
				identity(c4, OTHER)
				assert.equal(REFUSED, env.Properties["Status"])
				assert.equal(1, #c4.transfers, "the probe only")
			end)

			it("pairs the paired bridge again with a new key, at a new address too", function()
				local env, c4 = house()
				env.OnDriverLateInit("DIT_STARTUP")
				identity(c4)
				-- The bridge moved to another address before the stream started.
				set_address(env, "192.0.2.144")
				identity(c4)
				self_check(c4)
				assert.is_true(streaming(c4))
				pair(env)
				identity(c4)
				answer(c4, "/api", 200, '[{"success":{"username":"newkey"}}]')
				assert.same({ "newkey", PAIRED, "192.0.2.144" }, { c4.persist.hue_app_key, c4.persist.hue_bridge_id,
					c4.persist.hue_bridge_ip })
				assert.equal("Paired", env.Properties["Status"], "the identity check had passed at this address")
				self_check(c4)
				assert.is_true(streaming(c4))
				assert.equal("newkey", c4.last_transfer().headers["hue-application-key"])
			end)
		end)

		describe("Status (item 2)", function()
			it("keeps the identity check's text when the same address is set again", function()
				local env, c4 = house()
				env.OnDriverLateInit("DIT_STARTUP")
				assert.equal(CHECKING, env.Properties["Status"])
				identity(c4, OTHER)
				assert.equal(OTHER_AT_IP, env.Properties["Status"])
				set_address(env, IP)
				assert.equal(OTHER_AT_IP, env.Properties["Status"])
				env.ExecuteCommand("HUE_SET", { rid = "l1", on = "true" })
				c4.fire_timers()
				for _, t in ipairs(c4.transfers) do
					assert.is_nil(t.headers["hue-application-key"], "nothing is sent")
				end
			end)

			it("keeps the texts of an unreachable bridge and of an inconclusive TLS check until the check passes",
				function()
					local env, c4 = house()
					env.OnDriverLateInit("DIT_STARTUP")
					c4.last_transfer():done(7, "Couldn't connect to server")
					local text = "Bridge at 10.0.2.143 not reachable (transfer failed (7): Couldn't connect to server); "
						.. "checking again in 30 s"
					assert.equal(text, env.Properties["Status"])
					set_address(env, IP)
					assert.equal(text, env.Properties["Status"])
					for _, timer in ipairs(c4.active_timers()) do
						if timer.delay == 30000 then
							timer.active = false
							timer.callback(timer, 0)
						end
					end
					identity(c4)
					assert.equal("Paired", env.Properties["Status"])
					set_address(env, IP)
					assert.equal("Paired", env.Properties["Status"], "the normal state once the check has passed")

					env, c4 = house()
					c4.tls_ignores_cabundle = true
					env.OnDriverLateInit("DIT_STARTUP")
					identity(c4)
					c4.last_transfer():done(28, "Timeout was reached")  -- the decoy request
					text = "TLS check inconclusive (transfer failed (28): Timeout was reached): nothing is sent; checking "
						.. "again in 30 s"
					assert.equal(text, env.Properties["Status"])
					set_address(env, IP)
					assert.equal(text, env.Properties["Status"])
				end)

			it("reads Checking, not Paired, after an address change until the new address passes", function()
				local env, c4 = house()
				env.OnDriverLateInit("DIT_STARTUP")
				identity(c4)
				self_check(c4)
				assert.equal("Paired", env.Properties["Status"])
				set_address(env, "192.0.2.144")
				assert.equal("Checking the bridge at 192.0.2.144 before anything is sent", env.Properties["Status"])
				identity(c4)
				assert.equal("Paired", env.Properties["Status"])
			end)
		end)

		it("a key request without an answer reads Pairing failed once (item 3)", function()
			local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
				["Bridge IP Address"] = IP })
			env.OnDriverLateInit("DIT_STARTUP")
			pair(env)
			identity(c4)
			c4.last_transfer():done(7, "Couldn't connect to server")
			assert.equal("Pairing failed: No usable answer to the key request: transfer failed (7): Couldn't connect to "
				.. "server", env.Properties["Status"])
		end)

		it("a new address after a rejected key brings the feed back once the identity check passes (item 4)", function()
			local env, c4 = house()
			env.OnDriverLateInit("DIT_STARTUP")
			identity(c4)
			self_check(c4)
			c4.last_transfer():respond(403, "<html>unauthorized</html>")
			assert.equal("Stopped: key rejected (HTTP 403)", env.Properties["Event Stream"])

			set_address(env, "192.0.2.144")
			assert.equal("Checking the bridge at 192.0.2.144 before anything is sent", env.Properties["Status"])
			assert.equal(WAITING, env.Properties["Event Stream"])
			identity(c4)
			self_check(c4)
			assert.is_true(streaming(c4), "the feed is back without a click")
			assert.equal("https://192.000.002.144/eventstream/clip/v2", c4.last_transfer().url)
			assert.equal("Paired", env.Properties["Status"])

			-- A feed the owner disconnected stays off at a new address.
			diagnostics(env, "disconnect")
			set_address(env, "192.0.2.145")
			identity(c4)
			self_check(c4)
			assert.is_false(streaming(c4))
			assert.equal("Stopped", env.Properties["Event Stream"])
		end)

		it("a new address while the feed is about to start brings it up there (item 4)", function()
			local env, c4 = house()
			env.OnDriverLateInit("DIT_STARTUP")
			identity(c4)
			-- The address check before the first stream has not answered yet.
			assert.truthy(c4.last_transfer().url:find("/clip/v2/resource/bridge", 1, true))
			set_address(env, "192.0.2.144")
			identity(c4)
			self_check(c4)
			assert.is_true(streaming(c4))
			assert.equal("https://192.000.002.144/eventstream/clip/v2", c4.last_transfer().url)
		end)

		it("late init writes a true Event Stream text while the identity or TLS check is pending or failing (item 5)",
			function()
				-- Director keeps the row's value across a restart.
				local BEFORE = "Connected since 14:03:12, 128 containers, last 14:40:01"
				local env, c4 = house({ ["Event Stream"] = BEFORE })
				env.OnDriverLateInit("DIT_STARTUP")
				assert.equal(WAITING, env.Properties["Event Stream"], "the check is pending")
				identity(c4, OTHER)
				assert.equal(WAITING, env.Properties["Event Stream"], "the check failed")

				env, c4 = house({ ["Event Stream"] = BEFORE })
				c4.tls_ignores_cabundle = true
				env.OnDriverLateInit("DIT_STARTUP")
				identity(c4)
				identity(c4)  -- the decoy request, which this controller accepts
				assert.equal("TLS check failed: nothing is sent (see Attention)", env.Properties["Status"])
				assert.equal("Not connected: TLS check failed", env.Properties["Event Stream"])

				env, c4 = house({ ["Event Stream"] = BEFORE })
				env.OnDriverLateInit("DIT_STARTUP")
				identity(c4)
				self_check(c4)
				assert.equal("Connecting", env.Properties["Event Stream"], "the stream's own texts once it starts")
			end)

		it("does not report a light imported under its Hue device's other name after a restart (item 6)", function()
			local env, c4 = house()
			local id
			c4:AddDevice("hue_light.c4z", nil, "Desk Lamp", function(device_id) id = device_id end)
			c4:Bind(c4.device_id, 1, id, 1, "HUE_BRIDGE")
			-- Created under the Hue device's name; the light itself is called otherwise in Hue.
			c4.persist.hue_lights = { ["rid-1"] = { device_id = id, name = "Hue color lamp 1", device_name = "Desk Lamp",
				device_rid = "dev-1", model = "Hue color lamp", caps = {} } }
			env.OnDriverLateInit("DIT_STARTUP")
			assert.equal("None", fake.attention(env))
			-- Composer renames both halves [verified: hardware]; the fake one id at a time.
			c4:RenameDevice(id, "Reading Lamp")
			c4:RenameDevice(fake.project.devices[id].proxy_id, "Reading Lamp")
			env.OnSystemEvent("OnItemNameChanged")
			-- Since 1.2 a Composer rename is sent to Hue (names N1, #334), not
			-- listed as a difference.
			assert.is_nil(fake.attention(env):find("Reading Lamp is ", 1, true), fake.attention(env))
		end)
	end)

	-- Wave 3 of 1.2, the bridge's core (#334, docs/simplify-actions-design.md
	-- §4 findings 1, 2, 3, 4, 6, 7 and 12), against a small simulated network:
	-- which bridge answers at which address, its event stream, mDNS, and a
	-- LAN where every address refuses port 443 (the sweep finds nothing).
	describe("bridge core of 1.2 (#334 §4)", function()
		local mdns_packet = require("helpers.mdns_packet")
		local F = require("fixtures.hue_resources")
		local IP, PAIRED, OTHER = "10.0.2.143", "001788fffe123abc", "001788fffe456def"
		local MIN = 60000
		local EMPTY = '{"errors":[],"data":[]}'
		local LINK = '[{"error":{"type":101,"address":"","description":"link button not pressed"}}]'
		-- Noon local time, so that no "since 12:01" of a spec crosses midnight.
		local NOON = os.time({ year = 2026, month = 11, day = 5, hour = 12, min = 0, sec = 0 }) * 1000

		local function config_of(id)
			return '{"bridgeid":"' .. id:upper() .. '","modelid":"BSB003","name":"Hue","swversion":"1968096020",'
				.. '"apiversion":"1.68.0"}'
		end

		local function dotted(host)
			local parts = {}
			for n in tostring(host):gmatch("%d+") do parts[#parts + 1] = tostring(tonumber(n)) end
			return table.concat(parts, ".")
		end

		local function at_noon(c4)
			c4.now_ms = NOON
			c4.GetControllerNetworkAddress = function() return "192.0.2.7" end
		end

		-- Paired with PAIRED at IP; `props` adds or overrides properties.
		local function house(props)
			local all = { ["Event Stream Transport"] = "Web transfer", ["Bridge IP Address"] = IP }
			for k, v in pairs(props or {}) do all[k] = v end
			local env, c4 = fake.load_driver("hue_bridge", all)
			c4.persist.hue_app_key = "abc123"
			c4.persist.hue_bridge_id = PAIRED
			at_noon(c4)
			return env, c4
		end

		local function unpaired(ip)
			local env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
				["Bridge IP Address"] = ip or "" })
			at_noon(c4)
			return env, c4
		end

		-- The network (`w`): the bridge id answering at each address (`w.at`,
		-- nothing: no answer), whether the paired bridge's stream opens
		-- (`w.stream`), the mDNS answers (`w.mdns`, { id, model, ips }) and
		-- the resource bodies (`w.bodies`, default empty). w.serve() answers
		-- every request not answered yet, except the key requests, which wait
		-- in w.posts; w.run(ms, step) moves the clock on, serving after every
		-- step; w.drop() ends the open event stream.
		local function world(c4)
			local w = { at = { [IP] = PAIRED }, stream = true, mdns = {}, bodies = {}, next = 1, posts = {}, queries = 0,
				tcp = 0 }
			c4.CreateTCPClient = function()
				local cl = { cb = {} }
				function cl:OnConnect(fn) self.cb.connect = fn; return self end
				function cl:OnError(fn) self.cb.error = fn; return self end
				function cl:Connect()
					w.tcp = w.tcp + 1
					self.pending = true
					c4:SetTimer(3, function()
						if self.pending then
							self.pending = false
							self.cb.error(self, 111, "Connection refused")
						end
					end)
					return self
				end
				function cl:Close() self.pending = false; return self end
				return cl
			end
			local real_connect, real_send = c4.NetConnect, c4.SendToNetwork
			c4.NetConnect = function(self, binding, port, ...)
				real_connect(self, binding, port, ...)
				if binding == 6008 then
					c4:SetTimer(4, function() c4.net_status(binding, port, "ONLINE") end)
				end
			end
			c4.SendToNetwork = function(self, binding, port, data)
				real_send(self, binding, port, data)
				if binding ~= 6008 then return end
				w.queries = w.queries + 1
				local qid = data:byte(1) * 256 + data:byte(2)
				for _, r in ipairs(w.mdns) do
					c4:SetTimer(1, function() c4.net_receive(binding, port, mdns_packet.answer(r, qid)) end)
				end
			end
			local function handle(t)
				local host, path = t.url:match("^https://([^/]+)(/.*)$")
				if path == "/api" then
					w.posts[#w.posts + 1] = t
					return
				end
				local id = w.at[dotted(host)]
				if not id then
					return t:done(7, "Couldn't connect to server")
				elseif path == "/api/0/config" then
					return t:respond(200, config_of(id))
				elseif path:find("^/eventstream/") then
					if id == PAIRED and w.stream then
						w.stream_t = t
						return t:respond_headers(200, {})
					end
					return t:done(7, "Couldn't connect to server")
				elseif path == "/clip/v2/resource/bridge" then
					return t:respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"' .. id .. '"}]}')
				end
				t:respond(200, w.bodies[path:match("^/clip/v2/resource/([%w_]+)$")] or EMPTY)
			end
			function w.serve()
				while w.next <= #c4.transfers do
					local t = c4.transfers[w.next]
					w.next = w.next + 1
					handle(t)
				end
			end
			function w.run(ms, step)
				local stop = c4.now_ms + ms
				w.serve()
				while c4.now_ms < stop do
					c4.advance(math.min(step or 1000, stop - c4.now_ms))
					w.serve()
				end
			end
			function w.drop()
				local s = w.stream_t
				w.stream_t = nil
				s:done(7, "Couldn't connect to server")
				w.serve()
			end
			function w.identity_checks()
				local n = 0
				for _, t in ipairs(c4.transfers) do
					if t.url:find("/api/0/config$") then n = n + 1 end
				end
				return n
			end
			return w
		end

		-- Pick the Bridges Found item that contains `text`.
		local function pick(env, c4, text)
			for item in (c4.property_lists["Bridges Found"] or ""):gmatch("[^,]+") do
				if item:find(text, 1, true) then
					env.Properties["Bridges Found"] = item
					return env.OnPropertyChanged("Bridges Found")
				end
			end
			error("no Bridges Found item with " .. text .. ": " .. tostring(c4.property_lists["Bridges Found"]))
		end

		local function set_address(env, value)
			env.Properties["Bridge IP Address"] = value
			env.OnPropertyChanged("Bridge IP Address")
		end

		local function attention_has(env, text)
			return fake.attention(env):find(text, 1, true) ~= nil
		end

		it("logs an Attention text longer than six rows in full, whatever Debug Mode says (finding 1)", function()
			local lines = {}
			local env, c4 = house()
			local w = world(c4)
			-- Three long names, each under the 256 bytes a name keeps in a row
			-- (#489 C-4, util.sanitise), make the text longer than six rows.
			local longs = { ["Garage White"] = ("Garage White "):rep(18) .. "Garage White",
				["Hallway Ambiance"] = ("Hallway Ambiance "):rep(13) .. "Hallway Ambiance",
				["Kitchen Strip"] = ("Kitchen Strip "):rep(16) .. "Kitchen Strip" }
			local light, device = F.light, F.device
			for name, long in pairs(longs) do
				assert(#long < 256, name)
				light, device = light:gsub(name, long), device:gsub(name, long)
			end
			w.bodies = { light = light, device = device,
				zigbee_connectivity = F.zigbee_connectivity, room = F.room, zone = F.zone, bridge_home = F.bridge_home }
			log.sink = function(line) lines[#lines + 1] = line end
			env.OnDriverLateInit("DIT_STARTUP")
			w.run(5000)
			assert.equal("Off", env.Properties["Debug Mode"])
			assert.truthy(fake.attention(env):find("… (Lua output)", 1, true), fake.attention(env))
			local full
			for _, line in ipairs(lines) do
				if line:find("Hue Bridge: Attention: 4 new lights on the bridge: ", 1, true) == 1 then full = line end
			end
			assert.truthy(full, "the whole Attention text in the Lua output")
			for _, long in pairs(longs) do
				assert.truthy(full:find(long, 1, true), full)
			end
		end)

		describe("Bridges Found", function()
			it("reads the unpaired summary at once after Forget Pairing, and searches again from 3 s (finding 2)",
				function()
					local env, c4 = house()
					local w = world(c4)
					env.OnDriverLateInit("DIT_STARTUP")
					w.run(5000)
					assert.equal("Paired with Hue Bridge Pro (BSB003) at 10.0.2.143", env.Properties["Bridges Found"])
					assert.equal(0, w.queries, "no search while paired")
					w.mdns = { { id = PAIRED, model = "BSB003", ips = { IP } } }
					env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "Yes, forget" })
					assert.equal("No Hue bridge answered: type its address in Bridge IP Address",
						env.Properties["Bridges Found"])
					w.run(2900)
					assert.equal(0, w.queries, "nothing before 3 s")
					w.run(100)
					assert.equal("Looking for Hue bridges on the network...", env.Properties["Bridges Found"])
					w.run(10000)
					assert.equal("1 Hue bridge found: pick one and click Set to pair", env.Properties["Bridges Found"])
					local first = w.queries
					assert.truthy(first > 0)
					w.run(MIN)
					assert.truthy(w.queries > first, "the next search a minute later")
					local second = w.queries
					w.run(4 * MIN)
					assert.equal(second, w.queries)
					w.run(MIN + 5000)
					assert.truthy(w.queries > second, "then five minutes after that")
				end)

			it("reads Paired with at once when a pick pairs, and stops searching (finding 2)", function()
				local env, c4 = unpaired()
				local w = world(c4)
				w.mdns = { { id = PAIRED, model = "BSB003", ips = { IP } } }
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(10000)
				assert.equal("1 Hue bridge found: pick one and click Set to pair", env.Properties["Bridges Found"])
				pick(env, c4, IP)
				w.serve()
				assert.equal(1, #w.posts, "the key request")
				w.posts[1]:respond(200, '[{"success":{"username":"abc123","clientkey":"00"}}]')
				assert.equal("Paired with Hue Bridge Pro (BSB003) at 10.0.2.143", env.Properties["Bridges Found"])
				local queries = w.queries
				w.run(20 * MIN, 5000)
				assert.equal(queries, w.queries, "no first-load search once paired")
			end)

			it("pairs only the bridge picked: another one answering at its address in the window is refused (finding 4)",
				function()
					local env, c4 = unpaired()
					local w = world(c4)
					w.mdns = { { id = PAIRED, model = "BSB003", ips = { IP } } }
					env.OnDriverLateInit("DIT_STARTUP")
					w.run(10000)
					pick(env, c4, IP)
					w.serve()
					assert.equal(1, #w.posts)
					w.posts[1]:respond(200, LINK)
					assert.truthy(env.Properties["Status"]:find("^Press the link button"), env.Properties["Status"])
					-- Another bridge answers at the address before the next attempt.
					w.at[IP] = OTHER
					w.run(3000)
					-- Nothing to forget on a driver never paired: the pick's own ending.
					assert.equal("Pairing failed: Bridge at 10.0.2.143 reports ID 001788fffe456def, expected "
						.. "001788fffe123abc (the bridge picked in Bridges Found); pick it again or Search again",
						env.Properties["Status"])
					assert.equal(1, #w.posts, "no key asked of the other bridge")
					assert.is_nil(c4.persist.hue_app_key)

					-- The same refusal at once, when the other bridge answers the first probe.
					env, c4 = unpaired()
					w = world(c4)
					w.mdns = { { id = PAIRED, model = "BSB003", ips = { IP } } }
					env.OnDriverLateInit("DIT_STARTUP")
					w.run(10000)
					w.at[IP] = OTHER
					pick(env, c4, IP)
					w.serve()
					assert.equal(0, #w.posts)
					assert.truthy(env.Properties["Status"]:find("expected 001788fffe123abc", 1, true), env.Properties["Status"])
					-- Pair Bridge clicked by hand expects nothing: it pairs what answers.
					env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair Bridge" })
					w.serve()
					assert.equal(1, #w.posts)
				end)

			it("writes Last Action only for a search the owner picked; the automatic ones keep it (finding 3)", function()
				local lines = {}
				local env, c4 = unpaired()
				local w = world(c4)
				env.Properties["Debug Mode"] = "On"
				log.sink = function(line) lines[#lines + 1] = line end
				env.OnDriverLateInit("DIT_STARTUP")
				env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing" })
				local owners = fake.last_action(env)
				assert.equal("Not forgotten: choose Yes, forget", owners)
				w.run(22 * MIN, 5000) -- the searches 3 s after the start, then 1, 5 and 15 minutes after the one before
				assert.truthy(w.queries >= 4, "the automatic searches ran: " .. w.queries)
				assert.equal(owners, fake.last_action(env), "the owner's last result stays")
				assert.equal("No Hue bridge answered: type its address in Bridge IP Address", env.Properties["Bridges Found"])
				local logged = 0
				for _, line in ipairs(lines) do
					if line:find("Bridges Found (automatic search): no Hue bridge answered", 1, true) then logged = logged + 1 end
				end
				assert.truthy(logged >= 4, "each automatic search in the log: " .. logged)
				pick(env, c4, "Search again")
				w.run(10000)
				assert.equal("Bridges Found: no Hue bridge answered", fake.last_action(env))
			end)

			it("names the networks of the offered search, the Bridge IP Address's first (finding 12)", function()
				local env, c4 = unpaired()
				local w = world(c4)
				w.at = {}
				env.OnDriverLateInit("DIT_STARTUP")
				local function items() return c4.property_lists["Bridges Found"] end
				assert.truthy(items():find(",Search every address of 192.0.2.x (about 2 minutes)", 1, true), items())
				set_address(env, IP) -- typed; nothing answers there
				w.serve()
				assert.truthy(items():find(",Search every address of 10.0.2.x and 192.0.2.x (about 4 minutes)", 1, true),
					items())
				set_address(env, "192.0.2.61") -- in the controller's own network
				w.serve()
				assert.truthy(items():find(",Search every address of 192.0.2.x (about 2 minutes)", 1, true), items())
				set_address(env, IP)
				w.serve()
				-- What it searches, in that order: 10.0.2.x from the typed address outward.
				local connects = {}
				c4.CreateTCPClient = function()
					local cl = {}
					function cl:OnConnect() return self end
					function cl:OnError() return self end
					function cl:Connect(host) connects[#connects + 1] = host; return self end
					function cl:Close() return self end
					return cl
				end
				pick(env, c4, "Search every address of 10.0.2.x")
				c4.advance(1)
				assert.equal(IP, connects[1])
			end)
		end)

		describe("the bridge away (finding 6)", function()
			it("checks the bridge's identity again after a stream outage of 60 s, before the key goes out", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				assert.truthy(env.Properties["Event Stream"]:find("^Connected since"), env.Properties["Event Stream"])
				local checks = w.identity_checks()
				-- An outage under a minute: no check.
				w.drop()
				w.run(2000)
				assert.truthy(env.Properties["Event Stream"]:find("^Connected since"), env.Properties["Event Stream"])
				w.run(2 * MIN)
				assert.equal(checks, w.identity_checks(), "a short outage is not checked")

				-- A longer one: at 60 s the unkeyed identity check is the next request.
				w.stream = false
				w.drop()
				w.run(59 * 1000)
				local n = #c4.transfers
				w.run(1000)
				local t = c4.transfers[n + 1]
				assert.truthy(t and t.url == "https://10.0.2.143/api/0/config", t and t.url)
				assert.is_nil(t.headers["hue-application-key"])
				assert.equal("Paired", env.Properties["Status"], "the bridge answered with its id")
				w.stream = true
				w.run(MIN)
				assert.truthy(env.Properties["Event Stream"]:find("^Connected since"), env.Properties["Event Stream"])
			end)

			it("sends nothing keyed when another bridge answers after an outage", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				w.stream = false
				w.drop()
				w.at[IP] = OTHER
				w.run(61 * 1000)
				assert.equal("Bridge at 10.0.2.143 reports ID 001788fffe456def, expected 001788fffe123abc; nothing is sent "
					.. "until the address is corrected", env.Properties["Status"])
				local n = #c4.transfers
				env.ExecuteCommand("HUE_SET", { rid = "l1", on = "true" })
				w.run(10 * MIN, 5000)
				for i = n + 1, #c4.transfers do
					assert.is_nil(c4.transfers[i].headers["hue-application-key"], c4.transfers[i].url)
				end
				assert.equal(IP, env.Properties["Bridge IP Address"], "another bridge's address is never taken")
			end)

			it("says the stream has been down an hour while the bridge answers, until it is back", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				w.stream = false
				local since = os.date("%H:%M", math.floor(c4.now_ms / 1000))
				w.drop()
				w.run(59 * MIN, 5000)
				assert.is_false(attention_has(env, "Event stream down"), fake.attention(env))
				w.run(6 * MIN, 5000) -- the rows look again every 5 minutes
				local text = "Event stream down since " .. since .. " while the bridge answers (lists read every 10 minutes): "
					.. "set Event Stream Transport to Network connection if it stays"
				assert.is_true(attention_has(env, text), fake.attention(env))
				assert.equal("Paired", env.Properties["Status"])
				w.stream = true
				w.run(2 * MIN, 5000)
				assert.truthy(env.Properties["Event Stream"]:find("^Connected since"), env.Properties["Event Stream"])
				assert.is_false(attention_has(env, "Event stream down"), fake.attention(env))

				-- On a network connection (never "ONLINE" here) the remedy is Web
				-- transfer; this Director version's TLS check answered pinned before.
				env, c4 = house({ ["Event Stream Transport"] = "Network connection" })
				c4.persist.netcheck_pinned_on_v2 = c4.director_version
				w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(66 * MIN, 5000)
				assert.truthy(env.Properties["Stream Address"]:find("network connection", 1, true),
					env.Properties["Stream Address"])
				assert.is_true(attention_has(env, "while the bridge answers (lists read every 10 minutes): set Event Stream "
					.. "Transport to Web transfer if it stays"), fake.attention(env))
			end)

			it("says the paired bridge is missing once away an hour and found nowhere, until it answers again", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				assert.equal(IP, c4.persist.hue_bridge_last_good_ip)
				w.at[IP] = nil
				w.drop()
				w.run(2 * MIN, 5000)
				assert.truthy(env.Properties["Status"]:find("^Bridge at 10.0.2.143 not reachable"), env.Properties["Status"])
				w.run(58 * MIN, 5000)
				assert.truthy(w.queries > 0 and w.tcp > 0, "mDNS, then the sweep, looked for it")
				assert.is_false(attention_has(env, "missing since"), fake.attention(env))
				w.run(6 * MIN, 5000)
				local pattern = "Bridge 123ABC missing since 12:01: not found on the network %(searched 1[23]:%d%d%); "
					.. "check its power, or type its address in Bridge IP Address"
				assert.truthy(fake.attention(env):find(pattern), fake.attention(env))
				assert.equal(IP, env.Properties["Bridge IP Address"])
				-- It answers again: the item goes at once, the feed comes back.
				w.at[IP] = PAIRED
				w.run(MIN)
				assert.is_false(attention_has(env, "missing since"), fake.attention(env))
				assert.equal("Paired", env.Properties["Status"])
				assert.truthy(env.Properties["Event Stream"]:find("^Connected since"), env.Properties["Event Stream"])
			end)

			it("says a bridge away an hour at a typed address is not answering there, and never searches for it", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				set_address(env, "192.0.2.75") -- typed: nothing answers there, and mDNS hears nothing
				w.run(59 * MIN, 5000)
				assert.is_false(attention_has(env, "not answering"), fake.attention(env))
				w.run(6 * MIN, 5000)
				assert.is_true(attention_has(env, "Bridge 123ABC not answering at 192.0.2.75 since 12:00: check its power, "
					.. "or type its address in Bridge IP Address"), fake.attention(env))
				assert.equal(0, w.tcp, "no sweep for an address typed by hand")
				assert.equal("192.0.2.75", env.Properties["Bridge IP Address"])
			end)

			it("says another bridge answers where the paired one is expected, not that nothing answers", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				w.at["192.0.2.75"] = OTHER
				set_address(env, "192.0.2.75")
				w.run(65 * MIN, 5000)
				assert.is_true(attention_has(env, "Bridge 123ABC not found at 192.0.2.75 since 12:00: another bridge "
					.. "answers there; check its power, or type its address in Bridge IP Address"), fake.attention(env))
				assert.is_false(attention_has(env, "not answering"), fake.attention(env))

				-- Nothing answers at first, another bridge later (the check asks
				-- every 30 s while nothing answers): the item follows the last answer.
				env, c4 = house()
				w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				set_address(env, "192.0.2.75")
				w.run(65 * MIN, 5000)
				assert.is_true(attention_has(env, "Bridge 123ABC not answering at 192.0.2.75 since 12:00: check its power, "
					.. "or type its address in Bridge IP Address"), fake.attention(env))
				w.at["192.0.2.75"] = OTHER
				w.run(MIN, 5000)
				assert.is_true(attention_has(env, "Bridge 123ABC not found at 192.0.2.75 since 12:00: another bridge "
					.. "answers there"), fake.attention(env))
				assert.is_false(attention_has(env, "not answering"), fake.attention(env))
			end)

			it("offers where the paired bridge answers when a typed address does not, never rewriting it", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				local before = fake.last_action(env)
				w.mdns = { { id = PAIRED, model = "BSB003", ips = { IP } } }
				set_address(env, "192.0.2.75")
				w.run(10000)
				assert.equal("192.0.2.75", env.Properties["Bridge IP Address"])
				assert.is_true(attention_has(env, "Bridge 123ABC answers at 10.0.2.143, not at the typed 192.0.2.75: pick it "
					.. "in Bridges Found"), fake.attention(env))
				assert.truthy(c4.property_lists["Bridges Found"]:find("(paired) Hue Bridge Pro - Hue - 10.0.2.143 - 123ABC",
					1, true), c4.property_lists["Bridges Found"])
				assert.equal(before, fake.last_action(env), "the automatic search writes no Last Action")
				assert.equal(1, w.queries > 0 and 1 or 0)
				local queries = w.queries
				w.run(10 * MIN, 5000)
				assert.equal(queries, w.queries, "one search per typed address")
				pick(env, c4, "(paired)")
				w.run(5000)
				assert.equal(IP, env.Properties["Bridge IP Address"])
				assert.equal("Bridge IP Address set to 10.0.2.143, where the paired bridge answers", fake.last_action(env))
				assert.equal("Paired", env.Properties["Status"])
				assert.is_false(attention_has(env, "not at the typed"), fake.attention(env))
			end)

			it("follows the paired bridge to a new address and says so in Attention for a day", function()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				w.at = { ["192.0.2.150"] = PAIRED }
				w.mdns = { { id = PAIRED, model = "BSB003", ips = { "192.0.2.150" } } }
				w.drop()
				w.run(8 * MIN, 5000)
				local text = "The bridge moved from 10.0.2.143 to 192.0.2.150 (found by mDNS): Bridge IP Address updated; "
					.. "reserve its address in the router"
				assert.equal("192.0.2.150", env.Properties["Bridge IP Address"])
				assert.equal(text, fake.last_action(env))
				assert.is_true(attention_has(env, text), fake.attention(env))
				assert.equal(text, c4.persist.hue_bridge_moved.text)
				assert.equal("Paired", env.Properties["Status"])
				-- Across a restart, then gone after a day.
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				assert.is_true(attention_has(env, text), fake.attention(env))
				w.run(24 * 60 * MIN, 10 * MIN)
				assert.is_false(attention_has(env, "moved from"), fake.attention(env))
				-- Forget Pairing forgets it.
				assert.is_table(c4.persist.hue_bridge_moved)
				env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "Yes, forget" })
				assert.is_nil(c4.persist.hue_bridge_moved)
			end)
		end)

		it("counts the stream-down read's requests against the hourly budget, still every 10 minutes (finding 7)",
			function()
				local lines = {}
				local env, c4 = house({ ["Debug Mode"] = "On" })
				local w = world(c4)
				log.sink = function(line) lines[#lines + 1] = { at = c4.now_ms, text = line } end
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				w.stream = false
				w.drop()
				w.run(40 * MIN, 5000)
				local reads = {}
				for _, line in ipairs(lines) do
					local n = line.text:match("housekeeping: stream_down_read %(%a+%): OK: quick resync; (%d+) requests")
					if n then reads[#reads + 1] = { at = line.at, n = tonumber(n) } end
				end
				assert.truthy(#reads >= 3, "a read every 10 minutes: " .. #reads)
				for i, r in ipairs(reads) do
					assert.truthy(r.n >= 10, "the quick chain's GETs are counted: " .. r.n)
					if i > 1 then
						assert.truthy(r.at - reads[i - 1].at <= 12 * MIN, "every 10 minutes or so")
					end
				end
			end)

		-- The event stream on binding 6001 after a start or a reload (the
		-- flapping of 2026-11-05): Director as the house log shows it. A
		-- NetConnect is ONLINE 100 ms later while the bridge takes connections
		-- (`w.net_up`), else OFFLINE; a NetDisconnect or a NetConnect of a
		-- connection that is up brings its OFFLINE; the request is answered
		-- with a 200 head 10 ms after it is sent, and the connection stays
		-- open, with a keepalive comment every 30 s.
		describe("the event stream on its network connection", function()
			local HEAD_200 = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
			local KEEPALIVE = "6\r\n: hi\n\n\r\n"

			local function director(c4, w)
				w.net_up, w.connects, w.disconnects = true, {}, 0
				local serial, current = 0, nil
				local real_connect, real_disconnect, real_send = c4.NetConnect, c4.NetDisconnect, c4.SendToNetwork
				c4.NetConnect = function(self, binding, port, ...)
					real_connect(self, binding, port, ...)
					if binding ~= 6001 then return end
					serial = serial + 1
					local id = serial
					w.connects[#w.connects + 1] = c4.now_ms
					current = id
					c4:SetTimer(100, function()
						if current ~= id then return end
						if not w.net_up then current = nil end
						c4.net_status(6001, port, w.net_up and "ONLINE" or "OFFLINE")
					end)
				end
				c4.NetDisconnect = function(self, binding, port)
					real_disconnect(self, binding, port)
					if binding ~= 6001 then return end
					w.disconnects = w.disconnects + 1
					if current then
						current = nil
						c4:SetTimer(2, function() c4.net_status(6001, port, "OFFLINE") end)
					end
				end
				c4.SendToNetwork = function(self, binding, port, data)
					real_send(self, binding, port, data)
					if binding ~= 6001 then return end
					local id = current
					c4:SetTimer(10, function()
						if current == id then c4.net_receive(6001, port, HEAD_200) end
					end)
					c4:SetTimer(30000, function(timer)
						if current ~= id then return timer:Cancel() end
						c4.net_receive(6001, port, KEEPALIVE)
					end, true)
				end
				-- The bridge ends the open connection.
				function w.net_drop()
					current = nil
					c4.net_status(6001, 443, "OFFLINE")
				end
			end

			-- Paired, on a network connection (or `transport`) whose TLS check
			-- answered pinned on this Director before.
			local function on_netstream(transport)
				local env, c4 = house({ ["Event Stream Transport"] = transport or "Network connection" })
				c4.persist.netcheck_pinned_on_v2 = c4.director_version
				local w = world(c4)
				director(c4, w)
				return env, c4, w
			end

			-- A dev loop reload (src/common/devloop.lua): the old code's
			-- OnDriverDestroyed, the driver's modules dropped, the new chunk run
			-- in the same Lua state, then OnDriverInit and OnDriverLateInit with
			-- DIT_UPDATING. Timers and transfers of the old code live on.
			local function reload(env)
				env.OnDriverDestroyed()
				for name in pairs(package.loaded) do
					if name:match("^bridge%.") or (name:match("^common%.") and name ~= "common.log") then
						package.loaded[name] = nil
					end
				end
				local chunk = assert(loadfile("src/hue_bridge/driver.lua"))
				setfenv(chunk, env)
				chunk()
				env.OnDriverInit("DIT_UPDATING")
				env.OnDriverLateInit("DIT_UPDATING")
			end

			local function connected(env)
				return env.Properties["Event Stream"]:find("^Connected since") ~= nil
			end

			for _, dit in ipairs({ "DIT_STARTUP", "DIT_UPDATING" }) do
				it("connects exactly once at a start (" .. dit .. ")", function()
					local env, c4, w = on_netstream()
					env.OnDriverInit(dit)
					env.OnDriverLateInit(dit)
					w.run(10 * MIN)
					assert.is_true(connected(env), env.Properties["Event Stream"])
					assert.equal(1, #w.connects, "one connect")
					local created = 0
					for _, call in ipairs(c4.calls_to("CreateNetworkConnection")) do
						if call[1] == 6001 then created = created + 1 end
					end
					assert.equal(1, created, "the connection is created once")
					assert.equal(1, w.disconnects, "only the disconnect before the first connect")
				end)
			end

			-- The flapping of 2026-11-05: the dev loop applied one version twice,
			-- 400 ms apart, and the identity check of the code the second reload
			-- destroyed answered afterwards.
			for _, transport in ipairs({ "Network connection", "Web transfer" }) do
				it("leaves one stream after two reloads 400 ms apart, the first one's identity check in flight ("
					.. transport .. ")", function()
					local env, c4, w = on_netstream(transport)
					local function streams()
						if transport == "Network connection" then return #w.connects end
						local n = 0
						for _, t in ipairs(c4.transfers) do
							if t.url:find("/eventstream/", 1, true) then n = n + 1 end
						end
						return n
					end
					env.OnDriverInit("DIT_STARTUP")
					env.OnDriverLateInit("DIT_STARTUP")
					w.run(5000)
					assert.is_true(connected(env), env.Properties["Event Stream"])
					reload(env)
					c4.advance(400) -- its identity check is still in flight
					reload(env)
					local before, decoys = streams(), #c4.decoy_transfers
					w.run(5 * MIN, 100)
					assert.equal(decoys + 1, #c4.decoy_transfers, "one TLS check: the destroyed code sends nothing")
					assert.equal(before + 1, streams(), "one stream after the reloads, by the code that runs")
					assert.is_true(connected(env), env.Properties["Event Stream"])
				end)
			end

			it("adds no retry chain when the outage check restarts a stream that is retrying", function()
				local env, _, w = on_netstream()
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				assert.is_true(connected(env), env.Properties["Event Stream"])
				local checks = w.identity_checks()
				-- The bridge takes no connection for 90 s: the stream retries, and at
				-- 60 s the outage check runs the identity check, then starts it.
				w.net_up = false
				w.net_drop()
				w.run(90 * 1000, 100)
				assert.equal(checks + 1, w.identity_checks(), "the outage's identity check")
				for i = 2, #w.connects do
					assert.truthy(w.connects[i] - w.connects[i - 1] >= 1000,
						string.format("connects %d ms apart: two chains", w.connects[i] - w.connects[i - 1]))
				end
				w.net_up = true
				w.run(2 * MIN, 100)
				assert.is_true(connected(env), env.Properties["Event Stream"])
				-- Connected for good: no other chain connects or disconnects again.
				local connects, disconnects = #w.connects, w.disconnects
				w.run(10 * MIN, 100)
				assert.equal(connects, #w.connects)
				assert.equal(disconnects, w.disconnects)
				assert.is_true(connected(env), env.Properties["Event Stream"])
			end)
		end)

		-- Dev loop reloads (src/common/devloop.lua; #247, #376), as the loop
		-- runs them: the old code's OnDriverDestroyed, the driver's modules
		-- dropped except common.devloop, which a reload never replaces, the new
		-- chunk run in the same Lua state, then OnDriverInit and
		-- OnDriverLateInit with DIT_UPDATING. The old code's transfers live on.
		describe("dev loop reloads", function()
			local function dev_build()
				rawset(_G, "__DEVLOOP", nil)
				package.loaded["common.devkey"] = nil
				package.preload["common.devkey"] = function() return string.rep("0123456789abcdef", 4) end
			end

			after_each(function()
				package.preload["common.devkey"] = nil
				package.loaded["common.devkey"] = nil
				package.loaded["common.devloop"] = nil
				rawset(_G, "__DEVLOOP", nil)
			end)

			local function reload(env)
				env.OnDriverDestroyed()
				for name in pairs(package.loaded) do
					if name:match("^bridge%.") or (name:match("^common%.") and name ~= "common.log"
						and name ~= "common.devloop") then
						package.loaded[name] = nil
					end
				end
				local chunk = assert(loadfile("src/hue_bridge/driver.lua"))
				setfenv(chunk, env)
				chunk()
				env.OnDriverInit("DIT_UPDATING")
				env.OnDriverLateInit("DIT_UPDATING")
			end

			local function stream_transfers(c4)
				local out = {}
				for _, t in ipairs(c4.transfers) do
					if t.url:find("/eventstream/", 1, true) then out[#out + 1] = t end
				end
				return out
			end

			local function connected(env)
				return env.Properties["Event Stream"]:find("^Connected since") ~= nil
			end

			-- A quiet house: no bridge event ends the transfers the old code
			-- abandoned (Cancel() does not, bridge/stream.lua rule 2).
			it("open no more than two stream transfers for two reloads in a row (#247)", function()
				dev_build()
				local env, c4 = house()
				local w = world(c4)
				env.OnDriverInit("DIT_STARTUP")
				env.OnDriverLateInit("DIT_STARTUP")
				w.run(5000)
				assert.is_true(connected(env), env.Properties["Event Stream"])
				assert.equal(1, #stream_transfers(c4))
				reload(env)
				w.run(5000)
				assert.is_true(connected(env), env.Properties["Event Stream"])
				assert.equal(2, #stream_transfers(c4), "the old code's transfer is still open beside the new one")
				reload(env)
				w.run(5 * MIN)
				assert.equal(2, #stream_transfers(c4), "the second reload opens none while two may still be open")
				assert.equal("Waiting for an earlier stream transfer to close", env.Properties["Event Stream"])
				-- A bridge event reaches the first transfer: its callback aborts
				-- it, and the waiting stream opens at its next try.
				stream_transfers(c4)[1]:done(-1, nil)
				w.run(2 * MIN)
				assert.equal(3, #stream_transfers(c4))
				assert.is_true(connected(env), env.Properties["Event Stream"])
			end)

			it("leave each load its own list in a build without a dev key, as before (release builds never reload)",
				function()
					local env, c4 = house()
					local w = world(c4)
					env.OnDriverInit("DIT_STARTUP")
					env.OnDriverLateInit("DIT_STARTUP")
					w.run(5000)
					reload(env)
					w.run(5000)
					reload(env)
					w.run(5000)
					assert.equal(3, #stream_transfers(c4), "the new code does not see the old code's transfers")
					assert.is_true(connected(env), env.Properties["Event Stream"])
				end)

			-- #376's last comment: the old code's Last Action rows must not be
			-- shown or hidden once it is destroyed.
			it("cancel Last Action's row timer in OnDriverDestroyed, as Attention's (#376)", function()
				local env, c4 = house()
				env.OnDriverLateInit("DIT_STARTUP") -- settles Last Action's rows: its timer is armed
				env.OnDriverDestroyed()
				local function last_action_attribs()
					local n = 0
					for _, call in ipairs(c4.calls_to("SetPropertyAttribs")) do
						if tostring(call[1]):find("^Last Action %(") then n = n + 1 end
					end
					return n
				end
				local before = last_action_attribs()
				c4.advance(5000)
				assert.equal(before, last_action_attribs())
			end)
		end)
	end)

	describe("messages before late init", function()
		it("queues hellos and drops the rest instead of indexing missing state", function()
			local env = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
				["Bridge IP Address"] = "" })
			assert.has_no.errors(function()
				env.ExecuteCommand("HUE_HELLO", { device_id = "2001" })
				env.ExecuteCommand("HUE_SET", { rid = "l1", on = "true" })
				env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics", What = "diag:test" })
			end)
			assert.has_no.errors(function() env.OnDriverLateInit("DIT_STARTUP") end)
		end)
	end)
	describe("zone lights wiring (docs/zone-light-design.md §8)", function()
		it("answers the zone folders of Add From Hue and Link Device, refuses an empty Add From Hue, and keeps a group "
			.. "hello out of the lights", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			-- Each folder's last row, under its Back row.
			local add, link = env.AddFromHueList("f:groups"), env.LinkDeviceList("f:groups")
			assert.same({ text = "(no zone or room is left to add)", value = "" }, add[#add])
			assert.same({ text = "(no zone light device is gone or unbound)", value = "" }, link[#link])
			assert.equal("0 imported", env.Properties["Zone Lights"])
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Add From Hue", What = "", Room = "" })
			assert.equal("Not added: pick a light, zone, scene or motion sensor under What first", fake.last_action(env))
			c4.sent = {}
			env.ExecuteCommand("HUE_HELLO", { rid = "7d6c5b4a-0000-4000-8000-00000000z001", device_id = "77",
				name = "Downstairs", kind = "group" })
			assert.equal(0, #c4.sent, "an unknown, unbound zone light is neither adopted as a light nor answered")
			assert.equal("0 imported", env.Properties["Lights"])
		end)
	end)

	-- #602 (docs/syncbox-awake-design.md 10.2, rewritten 2026-12-05; 16.3's
	-- coordinator specs): the bridge driver's hooks of the put-back. HUE_SET and
	-- HUE_DIM to a streaming lamp queue nothing and answer with the known state
	-- under both After A Sync Ends values (D21 as before #602); a HUE_SET, a load
	-- group's request for a streaming member and a Hue Scene's off or recall are
	-- noted (entertainment:asked) for R8's late window; a put-back leaves the
	-- light queue with dynamics.duration by its end state (#613, 2.8: Lights
	-- Come Up Over, 10 s, for an on body, Lights Fade Away Over, 5 s, for an
	-- off one; #602 had 3000 for both) and a gradient's points;
	-- a scene that is a lamp's latest late command is recalled again after the
	-- stream; After A Sync Ends tells the devices nothing.
	describe("the put-back's hooks (#602)", function()
		local E = require("fixtures.hue_entertainment")
		local json = require("dkjson")
		local LIGHT_URL = "https://192.0.2.10/clip/v2/resource/light/"
		local SCENE_URL = "https://192.0.2.10/clip/v2/resource/scene/"
		local GROUPED_URL = "https://192.0.2.10/clip/v2/resource/grouped_light/"
		local CAPS = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.2 }
		local EMPTY = '{"errors":[],"data":[]}'
		local ZONE_RID = "7d6c5b4a-0000-4000-8000-0000000zn602"
		local GROUPED_RID = "8e7d6c5b-0000-4000-8000-0000000gl602"
		local SCENE_RID = "5c3d2e1f-0000-4000-8000-0000000sc602"
		-- A Hue zone of the TV's left lamp and its bar, with its grouped_light.
		local ZONE = json.encode({ errors = {}, data = { { id = ZONE_RID, type = "zone",
			metadata = { name = "TV Zone", archetype = "tv" },
			children = { { rid = E.rids.tv_left, rtype = "light" }, { rid = E.rids.tv_bar, rtype = "light" } },
			services = { { rid = GROUPED_RID, rtype = "grouped_light" } } } } })
		-- A Hue scene of that zone, as the bridge lists it.
		local SCENE = json.encode({ errors = {}, data = { { id = SCENE_RID, type = "scene",
			metadata = { name = "Movie" }, group = { rid = ZONE_RID, rtype = "zone" },
			actions = { { target = { rid = E.rids.tv_left, rtype = "light" }, action = { on = { on = true },
				dimming = { brightness = 20 } } }, { target = { rid = E.rids.tv_bar, rtype = "light" },
				action = { on = { on = true }, dimming = { brightness = 20 } } } },
			status = { active = "inactive" } } } })
		local env, c4, stream_t, n_event, real_time

		-- Every resource GET not yet answered, with the entertainment fixture and the zone.
		local function serve()
			local bodies = { light = E.light, device = E.device, entertainment = E.entertainment,
				entertainment_configuration = E.configuration, zone = ZONE, scene = SCENE,
				bridge = '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}' }
			local progress = true
			while progress do
				progress = false
				for _, t in ipairs(c4.transfers) do
					local kind = t.method == "GET" and #t.responses == 0 and t.url:match("/clip/v2/resource/([%w_]+)$")
					if kind and not t.served then
						t.served, progress = true, true
						t:respond(200, bodies[kind] or EMPTY)
					end
				end
			end
		end

		-- One event-stream container (JSON text, a list) on the bridge's stream.
		local function push(text)
			n_event = n_event + 1
			stream_t:chunk("id: " .. n_event .. ":0\ndata: " .. text .. "\n\n")
		end

		-- The PUTs to `url` from transfer `from` on, as { rid, body }; each answered 200.
		local puts_to
		function puts_to(url, from)
			local out = {}
			for i = from or 1, #c4.transfers do
				local t = c4.transfers[i]
				if t.method == "PUT" and t.url:find(url, 1, true) == 1 then
					out[#out + 1] = { rid = t.url:sub(#url + 1), body = json.decode(t.data) }
					if not t.answered200 then
						t.answered200 = true
						t:respond(200, EMPTY)
					end
				end
			end
			return out
		end

		-- Time on in steps of 200 ms, every PUT answered as it goes out.
		local function run(ms)
			for _ = 1, math.ceil(ms / 200) do
				c4.advance(200)
				puts_to("https://192.0.2.10/clip/v2/resource/", 1)
			end
		end

		local function body_for(list, key)
			for _, p in ipairs(list) do
				if p.rid == E.rids[key] then
					return p.body
				end
			end
		end

		-- The HUE_STATE messages to device 2004 from message `from` on.
		local function states(from)
			local out = {}
			for i = from or 1, #c4.sent do
				local m = c4.sent[i]
				if m.id == 2004 and m.command == "HUE_STATE" then out[#out + 1] = m.params end
			end
			return out
		end

		local function start_tv()
			push(E.events.area_status("tv", "active"))
			push(E.events.lamp_mode(E.tv_lamps, "streaming"))
		end

		local function stop_tv()
			push(E.events.area_status("tv", "inactive"))
			push(E.events.lamp_mode(E.tv_lamps, "normal"))
		end

		before_each(function()
			quiet()
			-- The entertainment module's clock is os.time (driver.lua's module_ctx):
			-- here it follows the fake runtime's, so the late window can be measured.
			real_time = os.time
			rawset(os, "time", function(t)
				if t ~= nil then
					return real_time(t)
				end
				return 1765000000 + math.floor((c4 and c4.now_ms or 0) / 1000)
			end)
			env, c4 = paired_driver()
			c4.persist.hue_lights = { [E.rids.tv_left] = { device_id = 2004, name = "TV Left", model = "Hue color lamp",
				caps = CAPS } }
			c4.persist.hue_scenes = { [SCENE_RID] = { device_id = 2007, name = "Movie", group_rid = ZONE_RID } }
			c4:Bind(2004, 5001, 2005, 5001, "LIGHT_V2")
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			stream_t = c4.last_transfer()
			stream_t:respond_headers(200, {})
			c4.advance(2500)
			serve()
			n_event = 100
			-- The strip is a gradient lamp before the sync (N2).
			push(json.encode({ { creationtime = "2026-12-05T20:00:00Z", id = "evt-gradient", type = "update",
				data = { { id = E.rids.tv_strip, type = "light", gradient = { mode = "interpolated_palette",
					points = { { color = { xy = { x = 0.2, y = 0.3 } } }, { color = { xy = { x = 0.6, y = 0.35 } } } } } } } } }))
		end)

		after_each(function()
			rawset(os, "time", real_time)
		end)

		it("refuses HUE_SET and HUE_DIM to a streaming lamp under both values: nothing queued, the known state", function()
			start_tv()
			for _, value in ipairs({ "Put the lights back", "As Hue decides" }) do
				env.Properties["After A Sync Ends"] = value
				env.OnPropertyChanged("After A Sync Ends")
				local n, m = #c4.transfers, #c4.sent
				env.ExecuteCommand("HUE_SET", { rid = E.rids.tv_left, brightness = "70", rate = "2000" })
				env.ExecuteCommand("HUE_SET", { rid = E.rids.tv_left, on = "false", group = "4001" })
				env.ExecuteCommand("HUE_DIM", { rid = E.rids.tv_left, direction = "up", duration = "5000" })
				c4.advance(1000)
				assert.same({}, puts_to(LIGHT_URL, n + 1), value)
				local st = states(m + 1)
				assert.equal(3, #st, value)
				for _, p in ipairs(st) do
					assert.same({ "streaming", "true", "60" }, { p.reason, p.streaming, p.brightness }, value)
				end
			end
		end)

		it("tells the devices nothing when After A Sync Ends changes during a sync", function()
			start_tv()
			local m = #c4.sent
			env.Properties["After A Sync Ends"] = "As Hue decides"
			env.OnPropertyChanged("After A Sync Ends")
			env.Properties["After A Sync Ends"] = "Put the lights back"
			env.OnPropertyChanged("After A Sync Ends")
			assert.equal(m, #c4.sent)
		end)

		it("puts every streamed lamp back with the fade and its gradient, a late command merged (PB3, PB11)", function()
			start_tv()
			env.ExecuteCommand("HUE_SET", { rid = E.rids.tv_left, on = "false", group = "4001" })  -- Goodnight
			local n = #c4.transfers
			stop_tv()
			run(13000)  -- RESTORE_UNBOUND_S: no sync box names the area here
			local puts = puts_to(LIGHT_URL, n + 1)
			assert.equal(5, #puts)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, body_for(puts, "tv_left"),
				"the off given as the sync ended, faded")
			local strip = body_for(puts, "tv_strip")
			assert.same({ on = { on = true }, dimming = { brightness = 80 }, color = { xy = { x = 0.3127, y = 0.329 } },
				gradient = { mode = "interpolated_palette", points = { { color = { xy = { x = 0.2, y = 0.3 } } },
					{ color = { xy = { x = 0.6, y = 0.35 } } } } }, dynamics = { duration = 10000 } }, strip)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, body_for(puts, "tv_right"))
			assert.truthy(env.Properties["Last Action"]:find("^Lights put back after the sync: Living Room TV"),
				env.Properties["Last Action"])
		end)

		it("drops a command given more than 10 s before the stop: the state from before the sync goes (PB6)", function()
			start_tv()
			env.ExecuteCommand("HUE_SET", { rid = E.rids.tv_left, on = "false" })
			run(15000)
			local n = #c4.transfers
			stop_tv()
			run(13000)
			assert.same({ on = { on = true }, dimming = { brightness = 60 }, color_temperature = { mirek = 370 },
				dynamics = { duration = 10000 } }, body_for(puts_to(LIGHT_URL, n + 1), "tv_left"))
		end)

		it("notes a Hue Scene's off for its lamps, which still goes to Hue, and it ends the film faded out", function()
			start_tv()
			local n = #c4.transfers
			env.ExecuteCommand("HUE_SCENE_OFF", { rid = SCENE_RID })
			run(1000)
			assert.equal(1, #puts_to(GROUPED_URL, n + 1), "the group's off went to Hue")
			n = #c4.transfers
			stop_tv()
			-- Its echo, after the lamps read normal: it reached only the view (PB13).
			push(E.events.lamp_state({ tv_left = { on = false } }))
			run(13000)
			local puts = puts_to(LIGHT_URL, n + 1)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, body_for(puts, "tv_left"))
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, body_for(puts, "tv_bar"))
			assert.same({ on = { on = true }, dimming = { brightness = 45.5 }, color_temperature = { mirek = 300 },
				dynamics = { duration = 10000 } }, body_for(puts, "floor"), "not in the scene's zone")
		end)

		it("lets a Hue change after the lamp's normal report stand, a HUE_SET refused a moment before it no echo (PB13)",
			function()
			start_tv()
			env.ExecuteCommand("HUE_SET", { rid = E.rids.tv_left, brightness = "70" })  -- refused, never sent
			run(1000)
			local n = #c4.transfers
			stop_tv()
			push(E.events.lamp_state({ tv_left = { brightness = "33" } }))  -- the Hue app
			run(13000)
			local puts = puts_to(LIGHT_URL, n + 1)
			assert.is_nil(body_for(puts, "tv_left"), "the change reached the lamp: no put-back over it")
			assert.equal(4, #puts)
		end)

		-- AC118 with N2: a gradient lamp's put-back still on its way when the next
		-- sync starts is that sync's capture, its points and mode included.
		describe("a new sync while a gradient lamp's put-back is on its way (AC118)", function()
			local GRADIENT = { mode = "interpolated_palette", points = { { color = { xy = { x = 0.2, y = 0.3 } } },
				{ color = { xy = { x = 0.6, y = 0.35 } } } } }
			local STRIP = { on = { on = true }, dimming = { brightness = 80 }, color = { xy = { x = 0.3127, y = 0.329 } },
				gradient = GRADIENT, dynamics = { duration = 10000 } }

			-- During the film the Hue app sets the strip to one colour: its view.
			local function sync_with_app_change()
				start_tv()
				push(json.encode({ { creationtime = "2026-12-05T21:00:00Z", id = "evt-app", type = "update",
					data = { { id = E.rids.tv_strip, type = "light", color = { xy = { x = 0.6, y = 0.3 } },
						gradient = { mode = "random_pixelated", points = { { color = { xy = { x = 0.6, y = 0.3 } } } } } } } } }))
				stop_tv()
			end

			it("takes the put-back answered without its echo", function()
				sync_with_app_change()
				local n = #c4.transfers
				run(13000)
				assert.same(STRIP, body_for(puts_to(LIGHT_URL, n + 1), "tv_strip"), "the first put-back")
				start_tv()  -- within PUT_SETTLE_S of its answer; no echo came
				n = #c4.transfers
				stop_tv()
				run(13000)
				assert.same(STRIP, body_for(puts_to(LIGHT_URL, n + 1), "tv_strip"), "the second keeps the gradient")
			end)

			it("takes the put-back still queued, its points kept beside the queue's fields", function()
				sync_with_app_change()
				local n = #c4.transfers
				c4.advance(12000)  -- RESTORE_UNBOUND_S: the put-backs queued, their debounce not yet out
				assert.same({}, puts_to(LIGHT_URL, n + 1))
				start_tv()
				run(1000)
				n = #c4.transfers
				stop_tv()
				run(13000)
				assert.same(STRIP, body_for(puts_to(LIGHT_URL, n + 1), "tv_strip"))
			end)
		end)

		it("recalls a Hue Scene again after the stream when it is its lamps' latest late command (PB11)", function()
			start_tv()
			local n = #c4.transfers
			env.ExecuteCommand("HUE_SCENE_RECALL", { rid = SCENE_RID })
			run(1000)
			assert.equal(1, #puts_to(SCENE_URL, n + 1), "the recall went to Hue")
			n = #c4.transfers
			stop_tv()
			run(13000)
			local puts = puts_to(LIGHT_URL, n + 1)
			assert.is_nil(body_for(puts, "tv_left"), "no put-back for the scene's lamps")
			assert.is_nil(body_for(puts, "tv_bar"))
			assert.equal(3, #puts)
			assert.equal(1, #puts_to(SCENE_URL, n + 1), "recalled again after the stream")
		end)
	end)

	-- #613 (docs/syncbox-restore-design.md 5.6, 6.2 "Coordinator"): the bridge
	-- driver's wiring of the room session. A bound box that says `sessions`
	-- manages the TV area; its HUE_SYNCBOX_ROOM events capture the room's light
	-- at room_on and return it at room_off: a Hue scene active at the trigger is
	-- recalled with the come-up time of Lights Come Up Over and no PUT to its
	-- lamps, an Advanced Lighting scene is activated through the fake agent
	-- (only while als.ENABLED is true), the other lamps take the default by the
	-- box's ambient verdict; a stop of the stream inside the session puts
	-- nothing back. The new properties, the list's third item, the event
	-- Lights Put Back with its two variables, Last Put-Back and Held Room State.
	describe("the room session's wiring (#613)", function()
		local E = require("fixtures.hue_entertainment")
		local json = require("dkjson")
		local fake_als = require("helpers.fake_als")
		local BASE = "https://192.0.2.10/clip/v2/resource/"
		local LIGHT_URL = BASE .. "light/"
		local SCENE_URL = BASE .. "scene/"
		local CAPS = { has_color = true, has_cct = true, mirek_min = 153, mirek_max = 500, min_dim = 0.2 }
		local EMPTY = '{"errors":[],"data":[]}'
		local ZONE_RID = "7d6c5b4a-0000-4000-8000-0000000zn613"
		local SCENE_RID = "5c3d2e1f-0000-4000-8000-0000000sc613"
		local BOX, BOX_ID, BRIDGE_ID = 2301, "0A1B2C3D4E5F", "001788fffe25b8f8"
		local ZONE = json.encode({ errors = {}, data = { { id = ZONE_RID, type = "zone",
			metadata = { name = "TV Zone", archetype = "tv" },
			children = { { rid = E.rids.tv_left, rtype = "light" }, { rid = E.rids.tv_bar, rtype = "light" } },
			services = { { rid = "8e7d6c5b-0000-4000-8000-0000000gl613", rtype = "grouped_light" } } } } })
		-- The zone's scene: both lamps on at 20 %.
		local function scene_body(status)
			return json.encode({ errors = {}, data = { { id = SCENE_RID, type = "scene", metadata = { name = "Movie" },
				group = { rid = ZONE_RID, rtype = "zone" },
				actions = { { target = { rid = E.rids.tv_left, rtype = "light" }, action = { on = { on = true },
					dimming = { brightness = 20 } } }, { target = { rid = E.rids.tv_bar, rtype = "light" },
					action = { on = { on = true }, dimming = { brightness = 20 } } } },
				status = { active = status } } } })
		end
		local env, c4, stream_t, n_event, real_time, scene_status, seq, als_mod

		local function serve()
			local bodies = { light = E.light, device = E.device, entertainment = E.entertainment,
				entertainment_configuration = E.configuration, zone = ZONE, scene = scene_body(scene_status),
				bridge = '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"' .. BRIDGE_ID .. '"}]}' }
			local progress = true
			while progress do
				progress = false
				for _, t in ipairs(c4.transfers) do
					local kind = t.method == "GET" and #t.responses == 0 and t.url:match("/clip/v2/resource/([%w_]+)$")
					if kind and not t.served then
						t.served, progress = true, true
						t:respond(200, bodies[kind] or EMPTY)
					end
				end
			end
		end

		local function push(text)
			n_event = n_event + 1
			stream_t:chunk("id: " .. n_event .. ":0\ndata: " .. text .. "\n\n")
		end

		-- The PUTs to `url` from transfer `from` on, as { rid, body }; each answered 200.
		local function puts_to(url, from)
			local out = {}
			for i = from or 1, #c4.transfers do
				local t = c4.transfers[i]
				if t.method == "PUT" and t.url:find(url, 1, true) == 1 then
					out[#out + 1] = { rid = t.url:sub(#url + 1), body = json.decode(t.data) }
					if not t.answered200 then
						t.answered200 = true
						t:respond(200, EMPTY)
					end
				end
			end
			return out
		end

		local function run(ms)
			for _ = 1, math.ceil(ms / 200) do
				c4.advance(200)
				puts_to(BASE, 1)
			end
		end

		local function body_for(list, key)
			for _, p in ipairs(list) do
				if p.rid == E.rids[key] then
					return p.body
				end
			end
		end

		-- The box's message, as syncbox/link.lua builds it.
		local function from_box(command, extra)
			local p = { device_id = tostring(BOX), box_id = BOX_ID, bridge_id = BRIDGE_ID, area_id = E.area_rids.tv }
			for k, v in pairs(extra or {}) do p[k] = v end
			env.ExecuteCommand(command, p)
		end

		local function room(event, extra)
			seq = seq + 1
			local p = { event = event, at = string.format("%.0f", c4.now_ms), seq = tostring(seq), via = "director" }
			for k, v in pairs(extra or {}) do p[k] = v end
			from_box("HUE_SYNCBOX_ROOM", p)
		end

		local function start_tv()
			push(E.events.area_status("tv", "active"))
			push(E.events.lamp_mode(E.tv_lamps, "streaming"))
		end

		local function stop_tv()
			push(E.events.area_status("tv", "inactive"))
			push(E.events.lamp_mode(E.tv_lamps, "normal"))
		end

		-- A paired bridge whose TV area a bound box manages (HELLO with sessions,
		-- the room off), the scene `status` ("static" or "inactive").
		local function setup(status, opts)
			opts = opts or {}
			scene_status = status
			seq = 0
			env, c4 = paired_driver(opts.props)
			c4.now_ms = 1765000000000
			c4.persist.hue_lights = { [E.rids.tv_left] = { device_id = 2004, name = "TV Left", model = "Hue color lamp",
				caps = CAPS } }
			c4:Bind(2004, 5001, 2005, 5001, "LIGHT_V2")
			c4:Bind(15, 1, 2004, 1, "HUE_BRIDGE")
			c4:Bind(15, 2, BOX, 1, "HUE_SYNCBOX")
			env.OnDriverInit("DIT_STARTUP")
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			stream_t = c4.last_transfer()
			stream_t:respond_headers(200, {})
			c4.advance(2500)
			serve()
			n_event = 100
			als_mod = require("bridge.als")
			if opts.agent then
				als_mod.ENABLED = true
				opts.agent:install(c4, fake)
			end
			from_box("HUE_SYNCBOX_HELLO", { syncing = "false", keeping = "false", sessions = "true", room = "off" })
			-- The two lamps of the zone at the scene's level, long before the trigger.
			push(E.events.lamp_state({ tv_left = { on = true, brightness = "20" }, tv_bar = { on = true, brightness = "20" } }))
			run(10000)
		end

		before_each(function()
			quiet()
			real_time = os.time
			rawset(os, "time", function(t)
				if t ~= nil then
					return real_time(t)
				end
				return math.floor((c4 and c4.now_ms or 1765000000000) / 1000)
			end)
		end)

		after_each(function()
			rawset(os, "time", real_time)
			if als_mod then
				als_mod.ENABLED = false
			end
		end)

		it("declares the three settings, the list's third item, two rows and the event Lights Put Back (2.8, 2.9)",
			function()
			local file = assert(io.open("src/hue_bridge/driver.xml"))
			local xml = file:read("*a")
			file:close()
			local function prop_of(name)
				local quoted = name:gsub("[%(%)%%%-]", "%%%0")
				return xml:match("<property>%s*<name>" .. quoted .. "</name>(.-)</property>")
			end
			for name, want in pairs({ ["Lights Come Up Over (s)"] = { "1", "60", "10" },
				["Lights Fade Away Over (s)"] = { "1", "60", "5" }, ["Warm White Level (%)"] = { "0", "100", "40" } }) do
				local body = assert(prop_of(name), name)
				assert.same({ "RANGED_INTEGER", want[1], want[2], want[3], "false" }, { body:match("<type>(.-)</type>"),
					body:match("<minimum>(.-)</minimum>"), body:match("<maximum>(.-)</maximum>"),
					body:match("<default>(.-)</default>"), body:match("<readonly>(.-)</readonly>") }, name)
				assert.truthy(body:find("<tooltip>", 1, true), name)
			end
			local after = assert(prop_of("After A Sync Ends"))
			local items = {}
			for item in after:gmatch("<item>(.-)</item>") do items[#items + 1] = item end
			assert.same({ "Put the lights back", "As Hue decides", "Put each lamp back only" }, items)
			assert.equal("Put the lights back", after:match("<default>(.-)</default>"))
			for _, name in ipairs({ "Last Put-Back", "Held Room State" }) do
				assert.equal("true", assert(prop_of(name), name):match("<readonly>(.-)</readonly>"))
			end
			local event = xml:match("<event>%s*<id>3</id>(.-)</event>")
			assert.truthy(event)
			assert.equal("Lights Put Back", event:match("<name>(.-)</name>"))
			assert.equal("3", event:match("<sort_order>(.-)</sort_order>"))
			assert.equal("When NAME has finished putting the lights back after a sync",
				event:match("<description>(.-)</description>"))
			assert.is_nil(xml:find("<capabilities>.-advanced_scene_support"), "no full ALS capability")
		end)

		it("adds the two read-only variables in OnDriverInit, in every build", function()
			local e, c = paired_driver()
			e.OnDriverInit("DIT_STARTUP")
			assert.same({ "Lights Put Back Area", "Lights Put Back Result" }, c.variable_names)
			for _, name in ipairs(c.variable_names) do
				assert.same({ "STRING", true }, { c.variables[name].type, c.variables[name].read_only })
			end
			e.OnDriverInit("DIT_UPDATING")
			assert.equal(2, #c.variable_names, "an update in place keeps them")
		end)

		it("captures a Hue scene at room_on, puts nothing back at the stream's stop, and recalls it at room_off", function()
			setup("static")
			room("room_on")
			assert.truthy(env.Properties["Held Room State"]:find("^Living Room TV: scene Movie, %d lamps$"),
				env.Properties["Held Room State"])
			start_tv()
			run(2000)
			local n = #c4.transfers
			stop_tv()
			run(15000)
			assert.same({}, puts_to(BASE, n + 1), "a stop inside the session is a self-stop: nothing sent")
			local fired = #c4.events_fired
			n = #c4.transfers
			room("room_off", { ambient = "dim" })
			run(5000)
			local scenes = puts_to(SCENE_URL, n + 1)
			assert.equal(1, #scenes, "one recall")
			assert.same({ recall = { action = "static", duration = 10000 } }, scenes[1].body,
				"the come-up of Lights Come Up Over, no dimming: the level matches")
			local lights = puts_to(LIGHT_URL, n + 1)
			assert.is_nil(body_for(lights, "tv_left"), "no PUT to the scene's lamps")
			assert.is_nil(body_for(lights, "tv_bar"))
			assert.equal(3, #lights, "the other three: the default")
			local right = body_for(lights, "tv_right")
			assert.same({ true, 40, 10000 }, { right.on.on, right.dimming.brightness, right.dynamics.duration },
				"warm white at Warm White Level: the room is dim (the box's wall sensor)")
			assert.same({ 3 }, { c4.events_fired[#c4.events_fired] })
			assert.equal(fired + 1, #c4.events_fired, "Lights Put Back once")
			assert.equal("Living Room TV", c4.variables["Lights Put Back Area"].value)
			assert.equal("restored", c4.variables["Lights Put Back Result"].value)
			assert.truthy(env.Properties["Last Put-Back"]:find("^Living Room TV: scene Movie back"),
				env.Properties["Last Put-Back"])
			assert.truthy(#env.Properties["Last Put-Back"] <= 75)
			assert.truthy(env.Properties["Last Action"]:find("^Lights put back after the sync: Living Room TV"),
				env.Properties["Last Action"])
			assert.equal("Living Room TV: nothing held", env.Properties["Held Room State"])
		end)

		it("keeps the held capture across a box driver restart: its late-init hello names no area yet (DD23)", function()
			setup("static")
			room("room_on")
			start_tv()
			run(2000)
			local held = env.Properties["Held Room State"]
			assert.truthy(held:find("scene Movie", 1, true), held)
			-- Update Driver of the box: its late-init hello carries neither its bridge nor its area
			-- (no read yet), and is no area change.
			env.ExecuteCommand("HUE_SYNCBOX_HELLO", { device_id = tostring(BOX), box_id = BOX_ID, keeping = "false",
				sessions = "true", room = "unknown" })
			assert.equal(held, env.Properties["Held Room State"], "the capture survives the late-init hello")
			assert.is_falsy((env.Properties["Last Action"] or ""):find("dropped", 1, true), env.Properties["Last Action"])
			-- A stop inside that window is still a self-stop of a managed area: nothing is sent.
			local n = #c4.transfers
			stop_tv()
			run(15000)
			assert.same({}, puts_to(BASE, n + 1), "a self-stop: nothing sent")
			-- Its first read: the full hello.
			from_box("HUE_SYNCBOX_HELLO", { syncing = "false", keeping = "false", sessions = "true", room = "on" })
			assert.equal(held, env.Properties["Held Room State"], "and the full hello after its first read")
			n = #c4.transfers
			room("room_off", { ambient = "dim" })
			run(5000)
			assert.equal(1, #puts_to(SCENE_URL, n + 1), "the return still runs")
		end)

		it("drops the held capture when the box names another area, and says so (2.2 step 5)", function()
			setup("static")
			room("room_on")
			start_tv()
			run(2000)
			from_box("HUE_SYNCBOX_HELLO", { area_id = E.area_rids.office,
				syncing = "false", keeping = "false", sessions = "true", room = "on" })
			assert.equal("Living Room TV: nothing held", env.Properties["Held Room State"])
			assert.truthy(env.Properties["Last Action"]:find("the pairing changed", 1, true), env.Properties["Last Action"])
		end)

		it("takes the fades and the warm white's level from the properties when the return runs (2.8)", function()
			setup("inactive", { props = { ["Lights Come Up Over (s)"] = "20", ["Lights Fade Away Over (s)"] = "7",
				["Warm White Level (%)"] = "0" } })
			room("room_on")
			start_tv()
			run(2000)
			stop_tv()
			run(5000)
			local n = #c4.transfers
			room("room_off", { ambient = "dim" })
			run(5000)
			local lights = puts_to(LIGHT_URL, n + 1)
			assert.equal(5, #lights)
			for _, p in ipairs(lights) do
				assert.same({ on = { on = false }, dynamics = { duration = 7000 } }, p.body,
					"Warm White Level 0: a bare off over Lights Fade Away Over")
			end
			assert.same({}, puts_to(SCENE_URL, n + 1))
		end)

		it("fades the lamps off in a bright room, and Put each lamp back only gives each its own state", function()
			setup("inactive")
			-- The wall sensor read bright before the film; a bright reading at the
			-- return counts only with that one (DD1).
			room("room_on", { ambient = "bright" })
			start_tv()
			run(2000)
			stop_tv()
			run(5000)
			local n = #c4.transfers
			room("room_off", { ambient = "bright" })
			run(5000)
			local lights = puts_to(LIGHT_URL, n + 1)
			assert.equal(5, #lights)
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } }, body_for(lights, "floor"))
			assert.truthy(fake.last_action(env):find("off: the room is bright (wall sensor)", 1, true),
				fake.last_action(env))
			-- Put each lamp back only: the lamps' own states, with the come-up fade.
			env.Properties["After A Sync Ends"] = "Put each lamp back only"
			env.OnPropertyChanged("After A Sync Ends")
			room("room_on")
			start_tv()
			run(2000)
			stop_tv()
			run(5000)
			n = #c4.transfers
			room("room_off", { ambient = "dim" })
			run(5000)
			lights = puts_to(LIGHT_URL, n + 1)
			assert.same({ on = { on = true }, dimming = { brightness = 45.5 }, color_temperature = { mirek = 300 },
				dynamics = { duration = 10000 } }, body_for(lights, "floor"), "its own state, no warm white")
		end)

		it("takes a hold given to a streaming lamp as the room goes off as a word: the scene is not recalled", function()
			setup("static")
			room("room_on")
			start_tv()
			run(2000)
			-- Room Off programming dims the TV lamp while it still streams: refused, yet a word (2.1).
			env.ExecuteCommand("HUE_DIM", { rid = E.rids.tv_left, direction = "down", duration = "3000" })
			local n = #c4.transfers
			room("room_off", { ambient = "dim" })
			run(1000)
			stop_tv()
			run(8000)
			assert.same({}, puts_to(SCENE_URL, n + 1), "a word in the scene's scope cancels its return")
			assert.same({ on = { on = false }, dynamics = { duration = 5000 } },
				body_for(puts_to(LIGHT_URL, n + 1), "tv_left"), "the scene's lamps: a bare off")
		end)

		it("drops a ROOM from a device not bound on connection 2, and one before late init", function()
			setup("static")
			local held = env.Properties["Held Room State"]
			seq = seq + 1
			env.ExecuteCommand("HUE_SYNCBOX_ROOM", { device_id = "2999", box_id = BOX_ID, bridge_id = BRIDGE_ID,
				area_id = E.area_rids.tv, event = "room_on", at = string.format("%.0f", c4.now_ms), seq = tostring(seq) })
			assert.equal(held, env.Properties["Held Room State"], "nothing captured")
			local e = paired_driver()
			assert.has_no.errors(function()
				e.ExecuteCommand("HUE_SYNCBOX_ROOM", { device_id = tostring(BOX), event = "room_on" })
			end)
		end)

		it("activates a captured Advanced Lighting scene once at room_off through the agent, its lamp given no PUT",
			function()
			local agent = fake_als.new({ scenes = { { id = 7, name = "Evening", active = true,
				members = { { device_id = 2005, level = 60 }, { device_id = 9001, level = 50 } } } } })
			setup("inactive", { agent = agent })
			-- tv_left back at its fixture level, which the scene's member agrees with.
			push(E.events.lamp_state({ tv_left = { on = true, brightness = "60" } }))
			run(5000)
			room("room_on")
			assert.equal(1, agent:count("GET_SCENE_LIST"), "read at the capture")
			assert.truthy(env.Properties["Held Room State"]:find("Advanced Lighting scene Evening", 1, true),
				env.Properties["Held Room State"])
			start_tv()
			run(2000)
			stop_tv()
			run(5000)
			local n = #c4.transfers
			room("room_off", { ambient = "dim" })
			run(5000)
			assert.same({ 7 }, agent.activations, "one ACTIVATE_SCENE, with its id")
			local lights = puts_to(LIGHT_URL, n + 1)
			assert.is_nil(body_for(lights, "tv_left"), "the activation's lamp gets no PUT")
			assert.equal(4, #lights)
			for _, m in ipairs(c4.sent) do
				assert.is_not.equal(9001, m.id, "nothing to a non-Hue member")
			end
		end)

		it("reads nothing from the agent and activates nothing while als.ENABLED is false", function()
			local agent = fake_als.new({ scenes = { { id = 7, name = "Evening", active = true,
				members = { { device_id = 2005, level = 60 } } } } })
			setup("inactive")
			agent:install(c4, fake)
			room("room_on")
			start_tv()
			run(2000)
			stop_tv()
			run(5000)
			room("room_off", { ambient = "dim" })
			run(5000)
			assert.equal(0, #agent.calls, "no call at all")
			assert.same({}, agent.activations)
		end)
	end)

	-- 1.2 merged 29 actions into ten (docs/simplify-actions-design.md); the
	-- old commands answered as hidden aliases "until 2.0"
	-- (docs/simplify-research-compat.md §5.3 R2), and 2.0 removes them, as
	-- announced (O15, #514, docs/hdmi-sync-stage1-design.md §1). Their jobs
	-- are the current actions': Add From Hue, Import All New, Link Device,
	-- Forget Device, Resolve Names, Set Room Mapping and Diagnostics.
	describe("the old commands are gone in 2.0 (O15, #514)", function()
		local REMOVED = {
			-- bridge/actions.lua's 23 aliases of 1.2 to 1.x.
			"Add Light", "Import All New Lights", "Add Zone Light", "Re-link Device To Light", "Re-link Zone Light",
			"Link Devices", "Forget Light", "Adopt Hue Names", "Accept Names As They Are", "Add Scene",
			"Add All Scenes Of Room", "Re-link Scene", "Forget Scene", "Add Motion Sensor", "Import All New Motion Sensors",
			"Add Motion Area", "Re-link Motion Device", "Forget Motion Device", "Test Connection", "Refresh All",
			"Connect Event Stream", "Disconnect Event Stream", "Log Motion Diagnostics",
			-- The beta 8 handlers that answered by themselves.
			"Map Rooms By Name", "Room Audit", "Refresh Scenes",
		}
		-- Every parameter any of them took, so a handler left behind would act.
		local OLD_PARAMS = { Light = "3f2b6a1e-0000-4000-8000-000000000001", Group = "3f2b6a1e-0000-4000-8000-000000000002",
			Scene = "3f2b6a1e-0000-4000-8000-000000000003", Sensor = "3f2b6a1e-0000-4000-8000-000000000004",
			Area = "3f2b6a1e-0000-4000-8000-000000000005", Target = "3f2b6a1e-0000-4000-8000-000000000004",
			Device = "2001", Room = "", ["Hue Room"] = "3f2b6a1e-0000-4000-8000-000000000006" }

		local function copy(value)
			if type(value) ~= "table" then
				return value
			end
			local out = {}
			for k, v in pairs(value) do out[k] = copy(v) end
			return out
		end

		it("answers none of the 26 old names, as a Composer action or a command: nothing runs, nothing changes",
			function()
				local env, c4 = paired_driver()
				env.OnDriverLateInit("DIT_STARTUP")
				answer_check(c4)
				c4.fire_timers()
				assert.equal(26, #REMOVED)
				local dispatch = package.loaded["common.dispatch"]
				local ran = {}
				for key, fn in pairs(dispatch.commands) do
					dispatch.commands[key] = function(...)
						ran[#ran + 1] = key
						return fn(...)
					end
				end
				local lines = {}
				log.set_debug(true)
				log.sink = function(line) lines[#lines + 1] = line end
				local props, persist = copy(env.Properties), copy(c4.persist)
				local transfers, sent, timers = #c4.transfers, #c4.sent, #c4.active_timers()
				for _, name in ipairs(REMOVED) do
					local key = name:gsub("%s+", "_")
					assert.is_nil(dispatch.commands[key], name .. ": still in dispatch.commands")
					local action = copy(OLD_PARAMS)
					action.ACTION = name
					env.ExecuteCommand("LUA_ACTION", action)
					env.ExecuteCommand(key, copy(OLD_PARAMS))
				end
				log.set_debug(false)
				quiet()
				assert.same({}, ran, "no handler ran")
				assert.same(props, env.Properties, "no property changed")
				assert.same(persist, c4.persist, "nothing stored")
				assert.equal(transfers, #c4.transfers, "nothing sent to the bridge")
				assert.equal(sent, #c4.sent, "nothing sent to a device")
				assert.equal(timers, #c4.active_timers(), "nothing scheduled")
				local text = table.concat(lines, "\n")
				for _, name in ipairs(REMOVED) do
					assert.truthy(text:find("no command handler for " .. name:gsub("%s+", "_"), 1, true), name)
				end
			end)

		it("still runs their jobs through Diagnostics", function()
			local env, c4 = paired_driver()
			env.OnDriverLateInit("DIT_STARTUP")
			answer_check(c4)
			assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true))
			diagnostics(env, "disconnect")
			assert.equal("Stopped", env.Properties["Event Stream"])
			diagnostics(env, "connect")
			assert.truthy(c4.last_transfer().url:find("/eventstream/clip/v2", 1, true), "the stream starts again")
			diagnostics(env, "test")
			assert.equal("https://192.0.2.10/clip/v2/resource/bridge", c4.last_transfer().url)
			assert.equal("Check the connection now: started (the result shows in Status)", fake.last_action(env))
			c4.last_transfer():respond(200, '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe25b8f8"}]}')
			assert.truthy(env.Properties["Status"]:find("^Test OK: HTTP 200 via 192.0.2.10"), env.Properties["Status"])
		end)
	end)
end)

-- The Hue Motion device's driver.xml (docs/motion-design.md §2.1 to §2.6):
-- what Composer reads from the file. Its behaviour is motion_driver_spec.
describe("Hue Motion driver (driver.xml)", function()
	before_each(quiet)

	-- The file without its comments, which quote element names.
	local function motion_xml()
		local file = assert(io.open("src/hue_motion/driver.xml"))
		local xml = file:read("*a")
		file:close()
		return (xml:gsub("<!%-%-.-%-%->", ""))
	end

	local function field(body, tag)
		return body:match("<" .. tag .. ">(.-)</" .. tag .. ">")
	end

	local function each(xml, tag)
		local out = {}
		for body in xml:gmatch("<" .. tag .. ">(.-)</" .. tag .. ">") do
			out[#out + 1] = body
		end
		return out
	end

	it("is the motion sensor itself: one contact proxy on 5001 and no capabilities", function()
		local xml = motion_xml()
		local proxies = {}
		for attrs, name in xml:gmatch("<proxy%s([^>]*)>(.-)</proxy>") do
			proxies[#proxies + 1] = { attrs = attrs, name = name }
		end
		assert.equal(1, #proxies)
		assert.equal("contactsingle_motionsensor", proxies[1].name)
		assert.truthy(proxies[1].attrs:find('proxybindingid="5001"', 1, true))
		assert.truthy(proxies[1].attrs:find('name="Hue Motion Sensor"', 1, true))
		assert.is_nil(xml:find("<capabilities", 1, true))
		assert.is_nil(xml:find("<combo", 1, true))
		assert.equal("Hue Motion Sensor", field(xml, "name"))
		assert.equal("Philips Hue", field(xml, "manufacturer"))
		assert.equal("3.3.0", field(xml, "minimum_os_version"))
		assert.equal("Sensors", field(field(xml, "composer_categories"), "category"))
		assert.equal("www/documentation.html", xml:match('<documentation file="([^"]+)"'))
	end)

	it("connects the proxy, the bridge and the temperature output", function()
		local connections = {}
		for _, body in ipairs(each(motion_xml(), "connection")) do
			connections[#connections + 1] = { id = field(body, "id"), type = field(body, "type"),
				consumer = field(body, "consumer"), class = field(body, "classname"), name = field(body, "connectionname") }
		end
		assert.same({
			{ id = "5001", type = "2", consumer = "False", class = "CONTACT_SENSOR", name = "Motion Sensor" },
			{ id = "1", type = "1", consumer = "True", class = "HUE_BRIDGE", name = "Hue Bridge" },
			{ id = "2", type = "1", consumer = "False", class = "TEMPERATURE_VALUE", name = "Temperature" },
		}, connections)
	end)

	it("shows the stock motion sensor icons", function()
		local xml = motion_xml()
		assert.equal("devices_sm/contactsingle_motionsensor_close.gif", field(xml, "small"))
		assert.equal("devices_lg/contactsingle_motionsensor_close.gif", field(xml, "large"))
		assert.is_nil(xml:match("<small[^>]*image_source"), "Composer's own images, not the package's")
		local states = {}
		for _, body in ipairs(each(field(xml, "states"), "state")) do
			states[#states + 1] = { field(body, "id"), field(body, "small"), field(body, "large") }
		end
		assert.same({
			{ "1", "devices_sm\\contactsingle_motionsensor_open.gif", "devices_lg\\contactsingle_motionsensor_open.gif" },
			{ "2", "devices_sm\\contactsingle_motionsensor_close.gif", "devices_lg\\contactsingle_motionsensor_close.gif" },
		}, states)
	end)

	it("declares the rows of §2.2 in that order, the hold time from 0 to 3600 s", function()
		local names, hold = {}, nil
		for _, body in ipairs(each(motion_xml(), "property")) do
			names[#names + 1] = field(body, "name")
			if field(body, "name") == "Occupancy Hold Time (s)" then hold = body end
		end
		assert.same({ "Driver Version", "Status", "Online", "Enabled", "Kind", "Hue Name", "Hue Room", "Model",
			"Hue Motion", "Light Level", "Temperature", "Battery", "Occupancy Hold Time (s)", "Last Action",
			"Debug Mode" }, names)
		assert.equal("RANGED_INTEGER", field(hold, "type"))
		assert.same({ "0", "3600", "0", "false" },
			{ field(hold, "minimum"), field(hold, "maximum"), field(hold, "default"), field(hold, "readonly") })
	end)

	it("has the events of §2.4 with their fixed ids, each naming NAME", function()
		local events = {}
		for _, body in ipairs(each(motion_xml(), "event")) do
			assert.truthy(field(body, "description"):find("NAME", 1, true), field(body, "name"))
			events[#events + 1] = field(body, "id") .. " " .. field(body, "name")
		end
		assert.same({ "1 Light Level Changed", "2 Temperature Changed", "3 Battery Low", "4 Battery Normal",
			"5 Offline", "6 Online", "7 Switched Off In Hue", "8 Switched On In Hue" }, events)
	end)

	it("has the conditionals of §2.5, which TestCondition answers", function()
		local env = fake.load_driver("hue_motion", {}, { device_id = 2101 })
		local conditionals = {}
		for _, body in ipairs(each(motion_xml(), "conditional")) do
			local name = field(body, "name")
			assert.truthy(field(body, "description"):find("NAME", 1, true), name)
			assert.equal("boolean", type(env.TestCondition(name, { LOGIC = "EQUAL", VALUE = "0" })), name)
			local range = field(body, "minimum") and (" " .. field(body, "minimum") .. ".." .. field(body, "maximum")) or ""
			conditionals[#conditionals + 1] = field(body, "id") .. " " .. field(body, "type") .. " " .. name .. range
		end
		assert.same({ "0 BOOL BOOL_ONLINE", "1 BOOL BOOL_ENABLED", "2 BOOL BOOL_BATTERY_LOW",
			"3 NUMBER NUMBER_LIGHT_LEVEL 0..100000", "4 NUMBER NUMBER_TEMPERATURE_C -40..60",
			"5 NUMBER NUMBER_BATTERY_LEVEL 0..100" }, conditionals)
	end)

	it("offers one action, Test Motion Programming (docs/simplify-actions-design.md §3.3), with a handler", function()
		local env, c4 = fake.load_driver("hue_motion", {}, { device_id = 2101 })
		env.OnDriverInit("DIT_ADDING")
		env.OnDriverLateInit("DIT_ADDING")
		local actions = {}
		for _, body in ipairs(each(motion_xml(), "action")) do
			actions[#actions + 1] = field(body, "name")
			c4.calls = {}
			env.ExecuteCommand("LUA_ACTION", { ACTION = field(body, "command") })
			assert.equal(1, #c4.calls_to("UpdateProperty"), field(body, "name") .. " writes Last Action")
		end
		assert.same({ "Test Motion Programming" }, actions)
	end)

	it("loads from Composer's driver search, unbound, and says so", function()
		local env, c4 = fake.load_driver("hue_motion", {}, { device_id = 2101 })
		assert.has_no.errors(function()
			env.OnDriverInit("DIT_ADDING")
			env.OnDriverLateInit("DIT_ADDING")
		end)
		assert.equal("Not bound to a Hue Bridge", env.Properties["Status"])
		assert.equal("1", env.Properties["Driver Version"])
		assert.same({}, c4.calls_to("SendToProxy"), "nothing to the proxy before a state is known")
	end)
end)
