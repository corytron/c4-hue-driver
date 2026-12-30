-- The Hue Sync Box driver end to end (#547, docs/fakebox-design.md §6): the
-- real src/hue_syncbox/driver.lua in the fake runtime (tests/helpers/
-- fake_c4.lua), its C4:url over real HTTPS through curl
-- (tests/helpers/real_url.lua) to the Python fake box (tools/fakebox.py),
-- walking the owner's flows. One line per check ("PASS ...", "FAIL ...",
-- "SKIP ..."), a summary, exit 1 on any failure. Not a busted spec: it
-- needs curl and the fake running. Run it through tools/e2e_syncbox.sh,
-- which starts the fake and sets the environment:
--
--   E2E_ARCHIVE     a directory standing for the extracted .c4z: its
--                   certs/hsb_ca.pem is the repository's bundle plus the
--                   fake's CA, certs/decoy.pem the repository's decoy
--   E2E_ADDRESS     the address the driver is given (default the
--                   placeholder 10.0.2.150); the transport routes it to the
--                   fake on the loopback interface, so the release code's
--                   port-443 URLs reach a fake on another port, and nothing
--                   leaves the VM
--   E2E_MAIN        MODEL:ID:PORT of the box the flows pair with (HSB2)
--   E2E_OTHER       MODEL:ID:PORT of another box (another id), for "a wrong
--                   box at the address"
--   E2E_MODELS      MODEL:ID:PORT,... more boxes, each paired, read and
--                   forgotten (HSB1, HSB3, HSB3_standalone)
--   E2E_ROUTING     NAME=MODEL:ID:PORT,... the boxes of the suites that have
--                   one of their own: the routing suites (#557), inline
--                   (HSB2), receiver (HSB2_behind_receiver), second
--                   (HSB2_second_output), onein (HSB3, in line) and faults
--                   (HSB2, in line); and stage 4's (#568), programming,
--                   buttons, offers, area and takeover (each HSB2, in
--                   line); the levels' (#603): levels (HSB2, in line); and
--                   the Resume Guard's (#586): resync_inline,
--                   resync_stops, resync_av and resync_bridge (each HSB2, in
--                   line), resync_receiver (HSB2_behind_receiver) and
--                   resync_second (HSB2_second_output); and the rest-awake
--                   suites' (#602): awake_inline and awake_bridge (each
--                   HSB2, in line) and awake_second (HSB2_second_output);
--                   and the room session's (#613): restore_scenes,
--                   restore_default, restore_sessions, restore_restarts and
--                   restore_als (each HSB2, in line, with the bridge) and
--                   restore_sources (HSB2_behind_receiver, #609)
--   E2E_FAKEBOX     the command that drives the fake: "<it> button --box ID"
--                   (tools/fakebox.py --state-dir <the run's>)
--   E2E_FAKE_TIME_SCALE  the fake's --time-scale (its clock against the
--                   wall's: a restart's 30 s, the button's window)
--   E2E_TIME_SCALE  real seconds per fake second for curl's timeouts
--                   (default 0.25: the driver's 6 s become 1.5 s)
--   E2E_ONLY        comma-separated suites to run (default all, in this
--                   order: pinning, flows, faults, devhooks, models,
--                   routing-inline, routing-onein, routing-receiver,
--                   routing-second, routing-faults, programming, buttons,
--                   levels, offers, area-name, takeover, resync-inline,
--                   resync-stops, resync-av, resync-receiver,
--                   resync-second, resync-bridge, awake-inline,
--                   awake-second, awake-bridge, restore-scenes,
--                   restore-default, restore-sessions, restore-restarts,
--                   restore-als, restore-sources; "routing" names the five
--                   routing ones, "stage4" the five of stage 4, "resync" the
--                   six of the Resume Guard, "awake" the three of #602,
--                   "restore" the six of #613).
--                   tools/e2e_syncbox.sh runs the routing suites each in a
--                   process of its own, beside the others: no two suites
--                   that run at once share a box
--   E2E_TRACE       1: every exchange of the transport on stdout
--   E2E_LOG         a file for the driver's log lines (default none)
--
-- Placeholders only (CLAUDE.md): box ids 0A1B2C3D4E5F and neighbours, the
-- address 10.0.2.150; the fake's tokens are random and never printed.

package.path = "src/?.lua;src/hue_syncbox/?.lua;src/hue_bridge/?.lua;src/hue_light/?.lua;tests/?.lua;" .. package.path

local fake = require("helpers.fake_c4")
local real_url = require("helpers.real_url")
local log = require("common.log")
local json = require("dkjson")

-- Configuration ----------------------------------------------------------------------

local function env(name, default)
	local v = os.getenv(name)
	if v == nil or v == "" then
		return default
	end
	return v
end

local function parse_box(text)
	if not text then
		return nil
	end
	local model, id, port = text:match("^([%w_%-]+):(%x+):(%d+)$")
	assert(model, "a box is MODEL:ID:PORT, not " .. text)
	-- model: the fixture's name (HSB3_standalone); code: the model the box
	-- reports (HSB3).
	return { model = model, code = model:match("^(HS[BC]%d+)") or model, id = id:upper(), port = tonumber(port),
		target = "127.0.0.1:" .. port }
end

local CFG = {
	archive = env("E2E_ARCHIVE"),
	address = env("E2E_ADDRESS", "10.0.2.150"),
	main = parse_box(env("E2E_MAIN")),
	other = parse_box(env("E2E_OTHER")),
	models = {},
	fakebox = env("E2E_FAKEBOX", "python3 -I tools/fakebox.py"),
	fake_scale = tonumber(env("E2E_FAKE_TIME_SCALE", "1")),
	scale = tonumber(env("E2E_TIME_SCALE", "0.25")),
	hop_ms = tonumber(env("E2E_HOP_MS", "")), -- #633: a fixed fake duration of an answered hop
	trace = env("E2E_TRACE") == "1",
	only = env("E2E_ONLY"),
	log_file = env("E2E_LOG"),
}
for item in (env("E2E_MODELS", "")):gmatch("[^,%s]+") do
	CFG.models[#CFG.models + 1] = parse_box(item)
end
CFG.routing = {}
for name, spec in (env("E2E_ROUTING", "")):gmatch("([%w_]+)=([^,%s]+)") do
	CFG.routing[name] = parse_box(spec)
end
assert(CFG.archive, "E2E_ARCHIVE is not set: run tools/e2e_syncbox.sh")
assert(CFG.main or next(CFG.routing), "neither E2E_MAIN nor E2E_ROUTING is set: run tools/e2e_syncbox.sh")

local BOX_DEVICE = 2301
local MINUTE = 60000
local HOUR = 60 * MINUTE

-- Checks -----------------------------------------------------------------------------------

local counts = { pass = 0, fail = 0, skip = 0 }
local suite_name = "-"
local log_lines = {}
local log_out = CFG.log_file and assert(io.open(CFG.log_file, "w")) or nil

log.sink = function(line)
	log_lines[#log_lines + 1] = line
	if log_out then
		log_out:write(line, "\n")
		log_out:flush()
	end
end

local function say(fmt, ...)
	io.stdout:write(string.format(fmt, ...), "\n")
	io.stdout:flush()
end

local function check(name, ok, detail)
	if ok then
		counts.pass = counts.pass + 1
		say("PASS %s: %s", suite_name, name)
	else
		counts.fail = counts.fail + 1
		say("FAIL %s: %s%s", suite_name, name, detail and (" (" .. tostring(detail) .. ")") or "")
	end
	return ok
end

local function skip(name, why)
	counts.skip = counts.skip + 1
	say("SKIP %s: %s (%s)", suite_name, name, why)
end

local function eq(name, expected, actual)
	return check(name, expected == actual, string.format("expected %q, got %q", tostring(expected), tostring(actual)))
end

local function starts(name, prefix, actual)
	actual = tostring(actual)
	return check(name, actual:sub(1, #prefix) == prefix, string.format("expected %q..., got %q", prefix, actual))
end

-- The fake box (tools/fakebox.py) ---------------------------------------------------------

local function q(s)
	return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end

-- Run the fake's command line; returns its output and whether it exited 0.
local function fakebox(args)
	local p = assert(io.popen(CFG.fakebox .. " " .. args .. " 2>&1; echo \"E2E-EXIT $?\""))
	local out = p:read("*a")
	p:close()
	local code = tonumber(out:match("E2E%-EXIT (%d+)%s*$"))
	out = out:gsub("E2E%-EXIT %d+%s*$", "")
	return out, code == 0
end

local fb = {}

function fb.run(box, sub, rest)
	local out, ok = fakebox(sub .. " --box " .. box.id .. (rest and (" " .. rest) or ""))
	if not ok then
		error(string.format("tools/fakebox.py %s --box %s %s failed: %s", sub, box.id, rest or "", out), 0)
	end
	return out
end

-- The button held, its window open for 6 s of real time (the box's own 5 s
-- of its clock would be 0.5 s at --time-scale 10, less than a busy VM may
-- take between this command and the driver's next POST).
function fb.button(box)
	return fb.run(box, "button", "--window " .. string.format("%g", 6 * CFG.fake_scale))
end

-- An event of docs/fakebox-design.md §4, its arguments as name=value.
function fb.event(box, name, args)
	local parts = { q(name) }
	for k, v in pairs(args or {}) do
		parts[#parts + 1] = q(k .. "=" .. tostring(v))
	end
	return fb.run(box, "event", table.concat(parts, " "))
end

-- A fault of the server (tools/fakebox/server.py FAULT_KINDS), its
-- parameters as name=value; fb.clear ends it.
function fb.fault(box, kind, params)
	local parts = { q(kind) }
	for k, v in pairs(params or {}) do
		parts[#parts + 1] = q(k .. "=" .. tostring(v))
	end
	return fb.run(box, "fault", table.concat(parts, " "))
end

function fb.clear(box, kind)
	return fb.run(box, "fault", "clear" .. (kind and (" " .. q(kind)) or ""))
end

-- The fake's request log of the box (tools/fakebox.py log --json): one
-- entry a request, and one a failed TLS handshake (method "TLS").
function fb.log(box)
	local out = fb.run(box, "log", "-n 5000 --json")
	local entries = {}
	for line in out:gmatch("[^\n]+") do
		local entry = json.decode(line)
		if type(entry) == "table" then
			entries[#entries + 1] = entry
		end
	end
	return entries
end

-- The HTTP requests (not TLS failures) among the log's entries after the
-- first `n`.
function fb.http_after(box, n)
	local out = {}
	local entries = fb.log(box)
	for i = n + 1, #entries do
		if entries[i].method ~= "TLS" then
			out[#out + 1] = entries[i]
		end
	end
	return out, #entries
end

-- The box's whole GET /api/v1 document now, decoded (the control API's
-- answer is { state = <document>, status, faults }).
function fb.state(box)
	local out = fb.run(box, "state")
	local doc = json.decode(out:match("^%s*(%b{})") or out)
	assert(type(doc) == "table", "tools/fakebox.py state gave no JSON object: " .. out:sub(1, 200))
	if type(doc.state) == "table" and type(doc.state.device) == "table" then
		return doc.state
	end
	return doc
end

-- The transport and the driver ---------------------------------------------------------------

local function new_transport(opts)
	opts = opts or {}
	local routes = {}
	if opts.route ~= false then
		routes[CFG.address] = (opts.box or CFG.main).target
	end
	return real_url.new({
		archive_dir = opts.archive or CFG.archive,
		routes = routes,
		time_scale = CFG.scale,
		hop_ms = CFG.hop_ms,
		trace = CFG.trace and function(line) say("  url: %s", line) end or nil,
	})
end

-- A Director start of the box device: the runtime, the transport plugged
-- in, the store as persisted (opts.persist), then OnDriverInit and
-- OnDriverLateInit. opts.lan(c4, env): installed before late init (the
-- first search runs there). opts.project(c4, env): the Control4 project as
-- Director has it at the start (rooms, sources, bindings, the rooms'
-- variables), before OnDriverInit.
local function start_driver(T, opts)
	opts = opts or {}
	local denv, c4 = fake.load_driver("hue_syncbox", {}, { device_id = BOX_DEVICE })
	local how = T:install(fake, c4)
	for k, v in pairs(opts.persist or {}) do
		c4.persist[k] = v
	end
	if opts.lan then
		opts.lan(c4, denv)
	end
	if opts.project then
		opts.project(c4, denv)
	end
	denv.OnDriverInit("DIT_STARTUP")
	denv.OnDriverLateInit("DIT_STARTUP")
	return denv, c4, how
end

local function action(denv, name, params)
	local p = { ACTION = name }
	for k, v in pairs(params or {}) do
		p[k] = v
	end
	denv.ExecuteCommand("LUA_ACTION", p)
end

local function P(denv, name)
	return denv.Properties[name]
end

-- Advance the fake clock in steps until pred() holds (true) or max_ms has
-- passed (false).
local function until_(c4, pred, max_ms, step_ms)
	step_ms = step_ms or 1000
	local waited = 0
	while not pred() do
		if waited >= max_ms then
			return false
		end
		c4.advance(step_ms)
		waited = waited + step_ms
	end
	return true
end

local function short(id)
	return "#" .. id:sub(-4):upper()
end

local MODEL_SHORT = { HSB2 = " (8K)", HSB3 = " (4K)" }

local function label(box)
	return "Hue Sync Box" .. (MODEL_SHORT[box.code] or "") .. " " .. short(box.id)
end

-- The transfers of the history after `n` with this method and path whose
-- callbacks the driver has had (settled, tests/helpers/real_url.lua): what
-- the driver knows of them is what the checks read.
local function sent(T, n, method, path)
	local out = {}
	for _, h in ipairs(T:since(n)) do
		if h.settled and (method == nil or h.method == method) and (path == nil or h.path == path) then
			out[#out + 1] = h
		end
	end
	return out
end

-- The rows the driver should show for the fake's state now, by the
-- driver's own describe (the check is that real HTTPS, the fake and the
-- driver agree), else nil and why.
local function expected_rows(box)
	local state = require("syncbox.state")
	local model, why = state.from_api(fb.state(box))
	if not model then
		return nil, why
	end
	return state.describe(model), model
end

local ROWS = { { "Sync", "sync" }, { "Inputs", "inputs" }, { "Model", "model" }, { "Firmware", "firmware" },
	{ "Wiring", "wiring" }, { "Bridge Link", "bridge_link" } }

-- Status as stage 4 writes it: the box's text (describe's refusal or sync),
-- then what needs a person, each after "; " (the room followed, the area,
-- Attention: S4 §1.4, §1.5, §1.7). Whether `status` is that for `d`.
local function status_is(status, d)
	local base = d.refusal or d.sync
	status = tostring(status)
	return status == base or status:sub(1, #base + 2) == base .. "; "
end

-- Input Switching since #602 (docs/syncbox-awake-design.md 4.9; syncbox/own.lua's
-- row): the driver keeps the box's own automations off, so the row reads
-- "Kept off by Control4", followed by what it is still turning off while the
-- box shows one on. Whether `row` agrees with describe's text for the same
-- box (nothing on: the bare row; something on: a clause after it).
local function switching_is(row, d)
	row = tostring(row)
	if row:find("^Kept off by Control4") == nil then
		return false
	end
	local none = tostring(d.input_switching):find("^None") ~= nil
	return not none or row == "Kept off by Control4" or row:find("^Kept off by Control4; [^;]* stays the box's own")
		~= nil
end

-- The rows against the fake's state. The fake's clock runs on by itself
-- (a bridge passing through connecting, say), so a state read a moment after
-- the driver's last read may be newer: the driver gets up to three more
-- reads' time (61 s of its clock each: a box at rest is read once a minute,
-- #602 4.8) to catch up before a row counts as wrong. `c4` nil: no catching
-- up.
local function rows_follow(denv, box, what, c4)
	local d, model, wrong
	for attempt = 1, c4 and 4 or 1 do
		d, model = expected_rows(box)
		if not d then
			break
		end
		wrong = nil
		for _, r in ipairs(ROWS) do
			if P(denv, r[1]) ~= d[r[2]] then
				wrong = r[1]
			end
		end
		if not status_is(P(denv, "Status"), d) or P(denv, "Sync Box") ~= model.name then
			wrong = "Status"
		end
		if not switching_is(P(denv, "Input Switching"), d) then
			wrong = "Input Switching"
		end
		if not wrong or attempt == 4 then
			break
		end
		c4.advance(61000)
	end
	if not check(what .. ": the fake's state reads as a box state", d ~= nil, model) then
		return
	end
	for _, r in ipairs(ROWS) do
		eq(what .. ": " .. r[1], d[r[2]], P(denv, r[1]))
	end
	check(what .. ": Status", status_is(P(denv, "Status"), d), string.format("expected %q (then notes), got %q",
		tostring(d.refusal or d.sync), tostring(P(denv, "Status"))))
	check(what .. ": Input Switching", switching_is(P(denv, "Input Switching"), d), string.format(
		"expected a row agreeing with %q, got %q", tostring(d.input_switching), tostring(P(denv, "Input Switching"))))
	eq(what .. ": Sync Box", model.name, P(denv, "Sync Box"))
end

-- No log line and no row holds the token.
local function token_kept(denv, c4, what)
	local token = c4.persist.syncbox_token
	if type(token) ~= "string" or token == "" then
		return
	end
	local leaked
	for _, line in ipairs(log_lines) do
		if line:find(token, 1, true) then
			leaked = line
			break
		end
	end
	for name, value in pairs(denv.Properties) do
		if type(value) == "string" and value:find(token, 1, true) then
			leaked = name
		end
	end
	check(what .. ": the token is in no log line and no row", leaked == nil, leaked)
end

-- A Director restart of the device: its store kept, a new runtime.
local function restart(T, denv, c4)
	local persist = {}
	for k, v in pairs(c4.persist) do
		persist[k] = v
	end
	denv.OnDriverDestroyed()
	return start_driver(T, { persist = persist })
end

-- Real time passing (the fake's own clock is the wall's, times its scale).
local function real_sleep(seconds)
	os.execute("sleep " .. string.format("%.2f", seconds))
end

-- The fake's restart (30 s of its clock, model.REBOOT_MS) in real seconds.
local RESTART_S = 30 / CFG.fake_scale

-- The LAN of a start_driver: every mDNS query the driver sends is answered
-- with tools/fakebox/mdns.py's answer for `box` announcing SRV `srv_port`
-- and the address the transport routes (no network: the loopback interface
-- takes no multicast here, and the house LAN must not see a fake box), from
-- the driver's own query bytes. Returns the lan function and a counter of
-- the datagrams handed over.
local function lan_for(box, srv_port)
	local count = 0
	local function lan(c4, denv)
		local original = c4.SendToNetwork
		c4.SendToNetwork = function(self, binding, port, data)
			original(self, binding, port, data)
			local hex = (data:gsub(".", function(ch) return string.format("%02x", ch:byte()) end))
			local p = io.popen(string.format("python3 -I tools/fakebox/mdns.py answer --box %s --address %s %s 2>&1",
				q(box.code .. ":" .. box.id .. ":" .. srv_port .. ":Living Room Sync Box"), q(CFG.address), q(hex)))
			local out = p:read("*a")
			p:close()
			for line in out:gmatch("[^\n]+") do
				local bytes = line:match("^%x+$") and line:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)
				if bytes then
					count = count + 1
					c4:SetTimer(1, function()
						denv.ReceivedFromNetwork(binding, port, bytes)
					end)
				end
			end
		end
	end
	return lan, function() return count end
end

-- The latest Last Action written after the m-th call of the runtime that
-- matches `pattern` (its first row), else nil. A text the driver writes a
-- moment later can replace the one a check is after (stage 4: right after
-- pairing, the two-way name's first look says why the names wait, when the
-- device is still named "Hue Sync Box"), so the checks read what was said,
-- not only what is shown last.
local function said(c4, m, pattern)
	local found
	for i = (m or 0) + 1, #c4.calls do
		local call = c4.calls[i]
		if call.name == "UpdateProperty" and call.args[1] == "Last Action" and tostring(call.args[2]):find(pattern) then
			found = tostring(call.args[2])
		end
	end
	return found
end

-- The driver's log lines after the k-th that hold `text` (plain), the last
-- of them, else nil: a Last Action longer than its row is whole only there.
local function log_holds(text, k)
	local found
	for i = (k or 0) + 1, #log_lines do
		if log_lines[i]:find(text, 1, true) then
			found = log_lines[i]
		end
	end
	return found
end

-- Pair Sync Box at `address`, the button pressed on the fake once the
-- window is open. Returns whether the driver says it paired. `what`: the
-- checks' prefix.
local function pair(denv, c4, box, address, T, what)
	what = what and (what .. ": ") or ""
	local n = #T.history
	action(denv, "Pair Sync Box", { Box = "address", Address = address })
	local open = until_(c4, function()
		return #sent(T, n, "POST", "/api/v1/registrations") > 0
	end, 20000)
	check(what .. "the window opens after the identity and TLS checks (a POST /registrations goes out)", open,
		fake.last_action(denv))
	if not open then
		return false
	end
	local waiting = sent(T, n, "POST", "/api/v1/registrations")[1]
	eq(what .. "before the button the box answers the POST with HTTP 400", 400, waiting.status)
	starts(what .. "Status counts the window down", "Hold the button on the sync box for 3 seconds", P(denv, "Status"))
	local m = #c4.calls
	fb.button(box)
	local paired = until_(c4, function()
		return said(c4, m, "^Paired with") ~= nil
	end, 10000)
	check(what .. "paired once the button was pressed", paired, fake.last_action(denv))
	return paired and said(c4, m, "^Paired with") or false
end

-- A dotted path's value in a state document, or nil.
local function lookup_path(doc, path)
	for part in tostring(path):gmatch("[^%.]+") do
		if type(doc) ~= "table" then
			return nil
		end
		doc = doc[part]
	end
	return doc
end

-- The box as the fake has it now: each { dotted path, value } of `want`.
local function box_is(what, box, want)
	local doc = fb.state(box)
	for _, w in ipairs(want) do
		eq(what .. ": the box's " .. w[1], w[2], lookup_path(doc, w[1]))
	end
	return doc
end

-- Forget Pairing with Confirm Yes (#602, docs/syncbox-awake-design.md 4.9,
-- AC68): the box's own settings go back first (a PUT /behavior and a GET
-- /behavior that reads them), then the registration is deleted; Last Action
-- says both. `want`: { dotted path, value } the box must read afterwards (its
-- own values from before the pairing), or nil. Returns whether it was
-- forgotten.
local function forget_and_check(denv, c4, T, box, what, want)
	local n = #T.history
	action(denv, "Forget Pairing", { Confirm = "Yes" })
	local forgot = until_(c4, function()
		return fake.last_action(denv):find("^Forgot") ~= nil
	end, 40000)
	local text = fake.last_action(denv)
	starts(what .. ": Forget Pairing puts back the box's own settings first", "Forgot the pairing with " .. label(box)
		.. ": put back its own settings (", text)
	check(what .. ": ... then removes the registration on the box", text:find("its registration on the box is "
		.. "removed$") ~= nil, text)
	if not forgot then
		return false
	end
	local order = {}
	for _, h in ipairs(sent(T, n)) do
		if h.path == "/api/v1/behavior" or (h.method == "DELETE" and tostring(h.path):find("^/api/v1/registrations/")) then
			order[#order + 1] = h.method .. (h.method == "DELETE" and " registration" or " behavior")
		end
	end
	local line = table.concat(order, ", ")
	check(what .. ": PUT then GET /behavior, then the DELETE", line:find("^PUT behavior, GET behavior.-DELETE "
		.. "registration$") ~= nil, line)
	if want then
		box_is(what .. ": the box's own settings are back", box, want)
	end
	return true
end

-- HSB2's own automations as the fixture has them (tests/fixtures/hue_syncbox.lua).
local HSB2_OWN = { { "behavior.inactivePowersave", 20 }, { "behavior.cecPowersave", 1 },
	{ "behavior.input1.cecInputSwitch", 1 }, { "behavior.input1.linkAutoSync", 1 },
	{ "behavior.input2.cecInputSwitch", 1 }, { "behavior.input3.cecInputSwitch", 0 } }

-- Suites ----------------------------------------------------------------------------------------

local suites = {}
local order = {}

local function suite(name, fn)
	suites[name] = fn
	order[#order + 1] = name
end

-- Stage 4's suites (#568), each with a box of its own.
local S4_SUITES = { programming = true, buttons = true, offers = true, ["area-name"] = true, takeover = true }

local function wanted(name)
	if not CFG.only then
		return true
	end
	for item in CFG.only:gmatch("[^,%s]+") do
		if item == name or (item == "routing" and name:find("^routing%-")) or (item == "stage4" and S4_SUITES[name])
			or (item == "resync" and name:find("^resync%-")) or (item == "awake" and name:find("^awake%-"))
			or (item == "restore" and name:find("^restore%-")) then
			return true
		end
	end
	return false
end

-- The repository's bundle alone does not trust the fake: its certificate is
-- refused with curl 60, the driver says the address is no sync box, and
-- nothing more is sent (§6, the negative).
suite("pinning", function()
	local T = new_transport({ archive = "src/hue_syncbox" })
	local tls = { ssl_verify_peer = true, ssl_verify_host = false, ssl_cabundle = "certs/hsb_ca.pem",
		timeout = 6, connect_timeout = 3, fail_on_error = false }
	local hop = T:perform("GET", "https://" .. CFG.address .. "/api/v1/device", nil, {}, tls)
	eq("curl refuses the fake's certificate with only the repository's hsb_ca.pem (curl 60)", 60, hop.exit)
	check("refused for its chain, not its name", tostring(hop.detail):find("verify result", 1, true) ~= nil
		and not tostring(hop.detail):find("does not match", 1, true), hop.detail)
	local good = new_transport()
	local ok = good:perform("GET", "https://" .. CFG.address .. "/api/v1/device", nil, {}, tls)
	eq("with the fake's CA in the bundle the same request is answered (HTTP 200)", 200,
		ok.responses[1] and ok.responses[1].code)
	good:close()

	local _, mark = fb.http_after(CFG.main, 0)
	local denv, c4 = start_driver(T)
	action(denv, "Pair Sync Box", { Box = "address", Address = CFG.address })
	until_(c4, function()
		return fake.last_action(denv):find("^Not paired") ~= nil
	end, 30000)
	eq("the driver says so", "Not paired: " .. CFG.address .. " is not a Hue sync box", fake.last_action(denv))
	local device = sent(T, 0, "GET", "/api/v1/device")
	check("its GET /device ended with curl 60 and no HTTP status", #device > 0 and device[#device].err_code == 60
		and device[#device].status == nil, device[#device] and device[#device].err_code)
	eq("no registration was asked for", 0, #sent(T, 0, "POST", "/api/v1/registrations"))
	eq("Status", "Not paired: run Pair Sync Box", P(denv, "Status"))
	eq("the fake logged no HTTP request from the driver (TLS refused every connection)", 0,
		#fb.http_after(CFG.main, mark))
	T:close()
end)

-- The owner's flows with the HSB2 (§6), in order: add the device, the
-- search, Pair Sync Box from its list, the rows, polling, the box changed
-- in the house, a Director restart, silence and back (the 5-minute rule),
-- the box rebooting, a firmware update, a certificate from another CA,
-- another box behind the address at a restart, a wrong box at the address
-- while paired, the app deleting the registration (401), pairing again,
-- Forget Pairing.
suite("flows", function()
	local box = CFG.main
	local T = new_transport()
	local lan, answered = lan_for(box, 443)

	-- Add the device.
	local _, mark = fb.http_after(box, 0)
	local denv, c4, how = start_driver(T, { lan = lan })
	say("  (transport: %s)", how)
	eq("a new device is not paired", "", P(denv, "Box ID"))
	eq("a new device says so", "Not paired: run Pair Sync Box", P(denv, "Status"))

	-- The search at first load finds the fake (mDNS answer, identity over HTTPS).
	until_(c4, function()
		return P(denv, "Status") ~= "Not paired: run Pair Sync Box"
	end, 30000)
	check("the search's queries got the fake's mDNS answer", answered() > 0, "no answer from mdns.py answer")
	eq("the search finds the box (Status)", "Not paired: 1 Hue sync box found (run Pair Sync Box)", P(denv, "Status"))
	local list = fake.custom_select(denv, "SyncBoxList")
	eq("the Box list names it", label(box) .. ", Living Room Sync Box, " .. CFG.address, list[1] and list[1].text)
	-- Before Pair Sync Box only the search's identity check went out: GET
	-- /api/v1/device (and its TLS self-check's decoy), never with a token.
	local only_identity = #sent(T, 0) > 0
	for _, h in ipairs(sent(T, 0)) do
		only_identity = only_identity and h.method == "GET" and h.path == "/api/v1/device"
	end
	check("before Pair Sync Box only the identity check's GET /api/v1/device went out", only_identity)
	local keyed = 0
	for _, entry in ipairs(fb.http_after(box, mark)) do
		keyed = keyed + (entry.keyed and 1 or 0)
	end
	eq("the fake saw no request with a token from the candidate's check", 0, keyed)

	-- Pair Sync Box, from the list.
	local n = #T.history
	action(denv, "Pair Sync Box", { Box = "box:" .. box.id })
	local open = until_(c4, function()
		return #sent(T, n, "POST", "/api/v1/registrations") > 0
	end, 20000)
	check("Pair Sync Box from the list opens the window", open, fake.last_action(denv))
	local decoy = sent(T, n, "GET", "/api/v1/device")
	local pinned = false
	for _, h in ipairs(decoy) do
		pinned = pinned or h.err_code == 60
	end
	check("the TLS self-check's decoy request is refused (curl 60)", pinned)
	local m = #c4.calls
	fb.button(box)
	local paired = until_(c4, function()
		return said(c4, m, "^Paired with") ~= nil
	end, 10000)
	eq("paired once the button was pressed", "Paired with " .. label(box) .. " at " .. CFG.address,
		said(c4, m, "^Paired with") or fake.last_action(denv))
	if not paired then
		return
	end
	check("the token is stored", type(c4.persist.syncbox_token) == "string" and c4.persist.syncbox_token ~= "")
	token_kept(denv, c4, "after pairing")

	-- The rows (S2 §5), against the Lua spec's texts for the same fixture.
	c4.advance(1000)
	starts("Status", "Video, high, brightness 100 % on Living Room TV", P(denv, "Status"))
	eq("Online", "Online", P(denv, "Online"))
	eq("Sync Box", "Living Room Sync Box", P(denv, "Sync Box"))
	eq("Model", "Hue Play HDMI Sync Box 8K (HSB2)", P(denv, "Model"))
	-- #602 (4.9): the Firmware row adds the box's update hour, on the
	-- controller's clock (the harness runs with TZ=UTC; the fixture's 03:00 UTC).
	eq("Firmware", "2.5.4 (API level 14); updates at 03:00", P(denv, "Firmware"))
	eq("Box ID", box.id, P(denv, "Box ID"))
	eq("Box Address", CFG.address, P(denv, "Box Address"))
	eq("Inputs", "1 Apple TV (on), 2 PlayStation, 3 HDMI 3, 4 HDMI 4", P(denv, "Inputs"))
	eq("Bridge Link", "Hue Bridge 001788fffe123abc, streaming", P(denv, "Bridge Link"))
	-- #602 (docs/syncbox-awake-design.md 4.7, 4.9, 4.10): once the box is
	-- paired, the driver turns its own automations off by itself, after two
	-- good reads at least 10 s apart: one PUT /behavior with exactly the keys
	-- the read showed on (the fixture's idle power save 20 min, CEC power save,
	-- input 1's CEC switching and auto-sync, input 2's CEC switching), at 0;
	-- never the wiring or a picture setting.
	local settled = until_(c4, function()
		return #sent(T, n, "PUT", "/api/v1/behavior") > 0
	end, 30000)
	check("the box's own automations: a PUT /behavior within 30 s of pairing", settled)
	c4.advance(2000)
	local own_puts = sent(T, n, "PUT", "/api/v1/behavior")
	eq("the box's own automations: one PUT /behavior", 1, #own_puts)
	local own = own_puts[1] and json.decode(own_puts[1].data or "") or {}
	check("the box's own automations: exactly the keys that were on, at 0", own.inactivePowersave == 0
		and own.cecPowersave == 0 and own.usbPowersave == nil and own.hpdInputSwitch == nil
		and type(own.input1) == "table" and own.input1.cecInputSwitch == 0 and own.input1.linkAutoSync == 0
		and own.input1.hpdInputPortSwitch == nil and type(own.input2) == "table" and own.input2.cecInputSwitch == 0
		and own.input2.linkAutoSync == nil and own.input3 == nil and own.arcBypassMode == nil and own.soloMode == nil,
		own_puts[1] and own_puts[1].data)
	box_is("the box's own automations", box, { { "behavior.inactivePowersave", 0 }, { "behavior.cecPowersave", 0 },
		{ "behavior.input1.cecInputSwitch", 0 }, { "behavior.input1.linkAutoSync", 0 },
		{ "behavior.input2.cecInputSwitch", 0 }, { "behavior.soloMode", 0 }, { "behavior.arcBypassMode", 0 } })
	local turned = log_holds("own automations so Control4 decides: ")
	check("the box's own automations: Last Action names them", said(c4, m, "^Turned off .-'s own automations") ~= nil
		and turned ~= nil and turned:find("idle power save (20 min), CEC power save, auto-sync on HDMI 1, CEC switching "
		.. "on HDMI 1 and 2 (#602)", 1, true) ~= nil, turned or fake.last_action(denv))
	eq("the box's own automations: the Input Switching row", "Kept off by Control4", P(denv, "Input Switching"))
	-- Stage 4 (#568): the new device is still named "Hue Sync Box" while the
	-- box is "Living Room Sync Box" (the names wait for a click, 1.2's D11).
	-- The box's own input switching is no longer an Attention: the driver
	-- keeps it off (#602).
	check("Status ends with the names' Attention note, and none for the box's input switching",
		tostring(P(denv, "Status")):find("switches inputs by itself", 1, true) == nil
		and tostring(P(denv, "Status")):find("have different names", 1, true) ~= nil, P(denv, "Status"))
	rows_follow(denv, box, "rows", c4)

	-- Polling: a read every 5 s while the box is on.
	n = #T.history
	c4.advance(30000)
	local reads = sent(T, n, "GET", "/api/v1")
	check("polling: about one read every 5 s (6 in 30 s)", #reads >= 5 and #reads <= 7, #reads .. " reads")
	local good = true
	for _, h in ipairs(reads) do
		good = good and h.status == 200
	end
	check("every read answered HTTP 200", good)

	-- The box changed in the house, the rows following.
	-- Each event, whether a row must show it (a signal on an input that is not
	-- the active one shows in no row of stage 2), and, for the box's own
	-- automations the driver now keeps off (#602, 4.9), what the box must
	-- still read: its CEC switching no longer moves it, its CEC power save no
	-- longer puts it to sleep.
	local events = {
		{ "rename", { name = "Den Sync Box" }, "renamed in the Hue Sync app", true },
		{ "cec_active_source", { input = 2 }, "a source's CEC Active Source on input 2", false,
			{ "execution.hdmiSource", "input1" } },
		{ "signal", { input = 3, status = "linked" }, "a signal on input 3", false },
		{ "bridge", { state = "busy" }, "the bridge busy (another app streams)", true },
		{ "bridge", { state = "streaming" }, "the bridge streaming again", true },
		{ "tv_standby", {}, "the TV's CEC standby", false, { "execution.hdmiActive", true } },
	}
	for _, e in ipairs(events) do
		local before = P(denv, "Sync") .. "|" .. P(denv, "Inputs") .. "|" .. P(denv, "Sync Box") .. "|"
			.. P(denv, "Bridge Link")
		local ok, err = pcall(fb.event, box, e[1], e[2])
		if check(e[3] .. ": the fake takes the event", ok, err) then
			c4.advance(61000) -- one read at most 60 s on (at rest, #602 4.8) after the event
			local after = P(denv, "Sync") .. "|" .. P(denv, "Inputs") .. "|" .. P(denv, "Sync Box") .. "|"
				.. P(denv, "Bridge Link")
			if e[4] then
				check(e[3] .. ": a row changed", before ~= after, after)
			end
			if e[5] then
				box_is(e[3] .. ": the box's own automation is kept off, so nothing happens", box, { e[5] })
			end
			rows_follow(denv, box, e[3], c4)
		end
	end
	local ok, err = pcall(fb.event, box, "hotplug", { input = 1 })
	if check("a source powering on (hot-plug on input 1): the fake takes the event", ok, err) then
		c4.advance(61000)
		rows_follow(denv, box, "hot-plug on input 1", c4)
	end

	-- A Director restart: the pairing kept, the identity checked, the reads go on.
	n = #T.history
	denv, c4 = restart(T, denv, c4)
	local back = until_(c4, function()
		return P(denv, "Online") == "Online" and P(denv, "Sync") ~= ""
	end, 20000)
	check("after a restart the box is read again without pairing", back, P(denv, "Status"))
	local first = T:since(n)[1]
	eq("the first request after the restart is unkeyed (the identity check)", "/api/v1/device",
		first and first.path)
	rows_follow(denv, box, "after the restart", c4)

	-- Silence: offline after 5 minutes without an answer, not before.
	fb.fault(box, "silence")
	n = #T.history
	c4.advance(4 * MINUTE + 50000)
	eq("silent for 4:50: still Online", "Online", P(denv, "Online"))
	local timeouts = true
	for _, h in ipairs(sent(T, n, "GET", "/api/v1")) do
		timeouts = timeouts and h.status == nil and h.err_code ~= nil
	end
	check("every read during the silence got no answer", timeouts)
	local offline = until_(c4, function()
		return tostring(P(denv, "Online")):find("^Offline since") ~= nil
	end, 3 * MINUTE, 5000)
	check("offline within 8 minutes of silence (the 5-minute rule; reads every 60 s by then)", offline,
		P(denv, "Online"))
	starts("Status says offline", "Offline since", P(denv, "Status"))

	-- Back online.
	fb.clear(box, "silence")
	local online = until_(c4, function()
		return P(denv, "Online") == "Online"
	end, 2 * MINUTE, 5000)
	check("back online once the box answers again", online, P(denv, "Online"))
	rows_follow(denv, box, "back online", c4)

	-- Until a read after the n-th transfer is answered again: the fake
	-- clock 5 s on and a quarter of a real second, in turn, for at most the
	-- fake's restart and 10 s more of real time (well under the driver's 5
	-- minutes of its own clock).
	local function answered_again(since)
		local rounds = math.ceil((RESTART_S + 10) / 0.25)
		for _ = 1, rounds do
			local got = sent(T, since, "GET", "/api/v1")
			if #got > 0 and got[#got].status == 200 then
				return true
			end
			c4.advance(5000)
			real_sleep(0.25)
		end
		return false
	end
	-- Whether a read after the n-th transfer got no answer, within 40 s of
	-- the fake clock (a read every 5 s, or 30 s in power save, delivered up
	-- to its 6 s timeout after it starts).
	local function missed_one(since)
		return until_(c4, function()
			for _, h in ipairs(sent(T, since, "GET", "/api/v1")) do
				if h.status == nil then
					return true
				end
			end
			return false
		end, 40000)
	end

	-- The box reboots: nothing answers while it restarts (30 s of its clock),
	-- then it reads on; no outage.
	ok, err = pcall(fb.event, box, "reboot")
	if check("a reboot of the box: the fake takes the event", ok, err) then
		n = #T.history
		check("during the reboot a read gets no answer", missed_one(n))
		check("after the reboot the reads are answered again", answered_again(n))
		eq("a reboot is no outage", "Online", P(denv, "Online"))
		rows_follow(denv, box, "after the reboot", c4)
	end

	-- A firmware update: a restart, then the new version in the rows.
	ok, err = pcall(fb.event, box, "firmware", { version = "2.6.0" })
	if check("a firmware update: the fake takes the event", ok, err) then
		n = #T.history
		missed_one(n)
		check("after the update the reads are answered again", answered_again(n))
		starts("the Firmware row shows the new version", "2.6.0", P(denv, "Firmware"))
		rows_follow(denv, box, "after the firmware update", c4)
	end

	-- A certificate from another CA at the address: TLS refuses it, so
	-- nothing, the token included, reaches the HTTP layer there.
	ok, err = pcall(fb.fault, box, "wrong_cert")
	if check("a certificate from another CA: the fake takes the fault", ok, err) then
		n = #T.history
		local _, logged = fb.http_after(box, 0)
		-- At least two reads (one every 5 s, or 30 s in power save).
		until_(c4, function()
			return #sent(T, n) >= 2
		end, 2 * MINUTE)
		local all = sent(T, n)
		local refused = #all > 0
		local reached = 0
		for _, h in ipairs(all) do
			refused = refused and h.err_code == 60
			reached = reached + (h.status and 1 or 0)
		end
		check("every request refused by TLS (curl 60)", refused, #all .. " requests")
		eq("no HTTP answer came from it", 0, reached)
		eq("the fake logged no HTTP request meanwhile (the token never reached it)", 0, #fb.http_after(box, logged))
		fb.clear(box, "wrong_cert")
		check("the right certificate back: the reads are answered again", answered_again(n))
	end

	-- Another box behind the address at a restart (EC B12): the identity
	-- check finds the other id, and no keyed request goes there.
	ok, err = pcall(fb.fault, box, "other_id")
	if check("another box behind the address: the fake takes the fault", ok, err) then
		n = #T.history
		denv, c4 = restart(T, denv, c4)
		local found = until_(c4, function()
			return tostring(P(denv, "Status")):find("^Another device answers") ~= nil
		end, MINUTE)
		check("after a restart the identity check finds another box there", found, P(denv, "Status"))
		c4.advance(5 * MINUTE)
		eq("no keyed request went to it", 0, #sent(T, n, "GET", "/api/v1"))
		fb.clear(box, "other_id")
		local again = until_(c4, function()
			local d = expected_rows(box)
			return d ~= nil and status_is(P(denv, "Status"), d)
		end, HOUR + 2 * MINUTE, MINUTE)
		check("the paired box back: read again within the hour", again, P(denv, "Status"))
	end

	-- A wrong box at the address: another id answers there.
	if CFG.other then
		T:route(CFG.address, CFG.other.target)
		local other = until_(c4, function()
			return tostring(P(denv, "Status")):find("^Another device answers") ~= nil
		end, 2 * MINUTE)
		eq("a wrong box at the address", "Another device answers at " .. CFG.address .. " (expected " .. short(box.id)
			.. "); Pair Sync Box to find it", P(denv, "Status"))
		if other then
			n = #T.history
			c4.advance(10 * MINUTE)
			eq("no keyed read goes to the wrong box", 0, #sent(T, n, "GET", "/api/v1"))
		end
		T:route(CFG.address, box.target)
		local again = until_(c4, function()
			local d = expected_rows(box)
			return d ~= nil and status_is(P(denv, "Status"), d)
		end, HOUR + 2 * MINUTE, MINUTE)
		check("the right box back at the address: read again within the hour", again, P(denv, "Status"))
	else
		skip("a wrong box at the address", "E2E_OTHER not set")
	end

	-- The registration deleted in the Hue Sync app: the box answers 401.
	local reg = c4.persist.syncbox_registration_id
	ok, err = pcall(fb.event, box, "app_deletes", { registration = reg })
	if check("the app deletes the registration: the fake takes the event", ok, err) then
		local refused = until_(c4, function()
			return tostring(P(denv, "Status")):find("refuses this pairing") ~= nil
		end, MINUTE)
		check("a 401 after app_deletes: Status says the box refuses the pairing", refused, P(denv, "Status"))
		eq("Last Action says so", label(box) .. " at " .. CFG.address .. " refuses this pairing (HTTP 401): hold its "
			.. "button for 3 seconds, then run Pair Sync Box", fake.last_action(denv))
		local reads401 = sent(T, 0, "GET", "/api/v1")
		eq("the read that was refused got HTTP 401", 401, reads401[#reads401] and reads401[#reads401].status)
		check("the token is kept (EC B5)", c4.persist.syncbox_token ~= nil)
	end

	-- Pairing again, then Forget Pairing.
	if pair(denv, c4, box, CFG.address, T, "pairing again") then
		c4.advance(6000)
		eq("paired again: Online", "Online", P(denv, "Online"))
		token_kept(denv, c4, "after pairing again")
		reg = c4.persist.syncbox_registration_id
		-- The record of the box's own values was made at the first pairing and
		-- is never replaced (4.9), so the fixture's values go back, not the
		-- zeros the driver wrote.
		if forget_and_check(denv, c4, T, box, "Forget Pairing", HSB2_OWN) then
			local deletes = sent(T, 0, "DELETE", "/api/v1/registrations/" .. tostring(reg))
			eq("its DELETE was answered HTTP 200", 200, deletes[#deletes] and deletes[#deletes].status)
			local regs = fb.state(box).registrations or {}
			check("the fake no longer lists the registration", regs[tostring(reg)] == nil)
			check("the token is gone from the store", c4.persist.syncbox_token == nil)
			eq("Box ID cleared", "", P(denv, "Box ID"))
			eq("Box Address kept", CFG.address, P(denv, "Box Address"))
			starts("Status", "Not paired", P(denv, "Status"))
			n = #T.history
			c4.advance(5 * MINUTE)
			eq("nothing keyed goes out after Forget Pairing", 0, #sent(T, n, "GET", "/api/v1"))
		end
	end
	T:close()
end)

-- The server's faults of docs/fakebox-design.md §2, each for one request,
-- against a paired driver: what the transport delivers (curl's code, the
-- status) and that the driver reads on afterwards without an outage.
suite("faults", function()
	local box = CFG.main
	local T = new_transport()
	local denv, c4 = start_driver(T)
	if not pair(denv, c4, box, CFG.address, T, "pair") then
		return T:close()
	end
	c4.advance(6000)
	local cases = {
		-- kind, params, what the faulted read must show, its check's words
		{ "5xx", {}, function(h) return h.status == 500 end, "answered HTTP 500" },
		{ "drop", {}, function(h) return h.status == nil and h.err_code == 52 end, "no answer (curl 52)" },
		{ "truncated", {}, function(h) return h.err_code == 18 end, "a body cut short (curl 18)" },
		{ "oversized", {}, function(h) return h.status == 200 end, "a body over 256 KB, refused by the driver" },
		{ "redirect", {}, function(h) return h.status == 302 and h.aborted == true and not h.redirects end,
			"a redirect, refused by the keyed request (aborted, not followed)" },
		{ "latency", { ms = 400 }, function(h) return h.status == 200 end, "answered 400 ms late" },
		{ "refuse", {}, function(h) return h.status == nil and h.err_code == 7 end, "the port closed (curl 7)" },
	}
	for _, case in ipairs(cases) do
		local kind = case[1]
		local n = #T.history
		local ok, err = pcall(fb.run, box, "fault", q(kind) .. " --count 1 --method GET"
			.. (case[2].ms and (" ms=" .. case[2].ms) or ""))
		if check(kind .. ": the fake takes the fault", ok, err) then
			if kind == "refuse" then
				real_sleep(0.3) -- the server closes its port within 50 ms of the fault
			end
			-- A read every 60 s at rest (#602 4.8: the box no longer sleeps,
			-- and the flows leave it in passthrough), delivered up to its 6 s
			-- timeout after it starts.
			local hit = until_(c4, function()
				return #sent(T, n, "GET", "/api/v1") > 0
			end, 70000)
			local first = sent(T, n, "GET", "/api/v1")[1]
			local seen = {}
			for _, h in ipairs(T:since(n)) do
				seen[#seen + 1] = string.format("%s %s %s/%s%s", h.method, tostring(h.path), tostring(h.status),
					tostring(h.err_code), h.settled and "" or " (not delivered)")
			end
			check(kind .. ": the next read is " .. case[4], hit and case[3](first),
				first and string.format("status %s, curl %s, aborted %s", tostring(first.status),
					tostring(first.err_code), tostring(first.aborted))
					or ("no read delivered; the transfers since the fault: " .. table.concat(seen, ", ")))
			-- refuse lasts until cleared, whatever the count; the port opens
			-- again within 50 ms.
			pcall(fb.clear, box, kind)
			if kind == "refuse" then
				real_sleep(0.3)
			end
			local again = until_(c4, function()
				local got = sent(T, n, "GET", "/api/v1")
				return #got > 1 and got[#got].status == 200
			end, 2 * MINUTE)
			check(kind .. ": the reads go on", again)
			eq(kind .. ": no outage", "Online", P(denv, "Online"))
		end
	end
	rows_follow(denv, box, "after the faults", c4)
	token_kept(denv, c4, "after the faults")
	forget_and_check(denv, c4, T, box, "forgotten", HSB2_OWN)
	T:close()
end)

-- A development build (syncbox/devhooks.lua, F6) takes "host:port" under
-- Address: the fake on its own port, no route.
suite("devhooks", function()
	local hooks_ok = pcall(require, "syncbox.devhooks")
	if not hooks_ok then
		return skip("Pair Sync Box at host:port", "src/hue_syncbox/syncbox/devhooks.lua is not there")
	end
	local box = CFG.main
	local function forget(denv, c4, T, what)
		forget_and_check(denv, c4, T, box, what .. ": forgotten", HSB2_OWN)
	end

	-- Typed: the fake's own address and port, no route.
	local T = new_transport({ route = false })
	local denv, c4 = start_driver(T)
	local address = "127.0.0.1:" .. box.port
	local paired_text = pair(denv, c4, box, address, T, "host:port")
	if paired_text then
		eq("paired at host:port", "Paired with " .. label(box) .. " at " .. address, paired_text)
		c4.advance(6000)
		eq("Box Address shows the port", address, P(denv, "Box Address"))
		rows_follow(denv, box, "at host:port", c4)
		c4.advance(12000) -- the second of the two reads 10 s apart: the box's own automations turned off (#602)
		forget(denv, c4, T, "host:port")
	elseif fake.last_action(denv):find("not an IPv4 address", 1, true) then
		skip("Pair Sync Box at host:port", "the driver does not call syncbox/devhooks.lua yet")
	end
	T:close()

	-- Found: the mDNS answer announces the fake's port, the search lists
	-- the box at address:port and Pair Sync Box takes it from the list.
	T = new_transport()
	local lan, answered = lan_for(box, box.port)
	denv, c4 = start_driver(T, { lan = lan })
	local found = until_(c4, function()
		return P(denv, "Status") == "Not paired: 1 Hue sync box found (run Pair Sync Box)"
	end, 30000)
	check("the search's queries got the fake's mDNS answer", answered() > 0)
	check("the search lists a box announcing another port", found, P(denv, "Status"))
	local srv = CFG.address .. ":" .. box.port
	local list = fake.custom_select(denv, "SyncBoxList")
	-- The list names the box as its GET /device does (the flows suite may
	-- have renamed it), not as the mDNS TXT does.
	eq("the Box list names it at address:port", label(box) .. ", " .. tostring(fb.state(box).device.name) .. ", "
		.. srv, list[1] and list[1].text)
	if found then
		local n = #T.history
		action(denv, "Pair Sync Box", { Box = "box:" .. box.id })
		until_(c4, function()
			return #sent(T, n, "POST", "/api/v1/registrations") > 0
		end, 20000)
		local m = #c4.calls
		fb.button(box)
		local paired = until_(c4, function()
			return said(c4, m, "^Paired with") ~= nil
		end, 10000)
		eq("paired from the list at address:port", "Paired with " .. label(box) .. " at " .. srv,
			said(c4, m, "^Paired with") or fake.last_action(denv))
		if paired then
			c4.advance(6000)
			eq("found at address:port: Online", "Online", P(denv, "Online"))
			c4.advance(12000) -- the second of the two reads 10 s apart: the box's own automations turned off (#602)
			forget(denv, c4, T, "address:port")
		end
	end
	T:close()
end)

-- Every other model: paired, its rows, a read, forgotten.
suite("models", function()
	if #CFG.models == 0 then
		return skip("other models", "E2E_MODELS not set")
	end
	for _, box in ipairs(CFG.models) do
		local T = new_transport({ box = box })
		local denv, c4 = start_driver(T)
		local what = box.model
		local paired_text = pair(denv, c4, box, CFG.address, T, what)
		if paired_text then
			eq(what .. ": paired", "Paired with " .. label(box) .. " at " .. CFG.address, paired_text)
			c4.advance(31000)
			eq(what .. ": Online", "Online", P(denv, "Online"))
			check(what .. ": the Model row names it", tostring(P(denv, "Model")):find("(" .. box.code .. ")", 1, true)
				~= nil, P(denv, "Model"))
			rows_follow(denv, box, what, c4)
			forget_and_check(denv, c4, T, box, what .. ": forgotten")
		end
		T:close()
	end
end)

-- Routing (#557) --------------------------------------------------------------------------------
--
-- docs/hdmi-sync-stage3-design.md §3 to §6 and contracts C4: Director's
-- avswitch commands replayed into the box driver (ReceivedFromProxy on 5001,
-- in Control4's shapes: ON, SET_INPUT with INPUT, OUTPUT, AUDIO and VIDEO as
-- text, OFF, DISCONNECT_OUTPUT), the followed room's variables changed
-- through the fake runtime, each wiring against a box of its own in the
-- Python fake; after each step the box's state is read back from the fake's
-- control API. What Director sends in each wiring, and how a room's
-- variables read, are [assumed] until probes P8 to P11 (contract §7).

local AV = 5001
local ROOM = 7 -- the fake project's default room, where the box device sits
-- The room's variables (docs/syncbox-wirings-research.md §1.2).
local RV = { selected = 1000, audio = 1001, video = 1002, audio_path = 1007, video_path = 1008,
	video_audio_path = 1009, power = 1010 }
-- The fields a stage 3 PUT may carry (contract §1: execution only; the box
-- applies them in its own order whatever their order in the JSON, behaviour
-- SB55, which the encoder decides).
local PUT_FIELDS = { hdmiActive = true, hdmiSource = true, mode = true, syncActive = true, video = true, game = true,
	music = true, intensity = true, brightness = true }
local SYNC_MODES = { video = true, game = true, music = true }

-- Why one PUT's fields are wrong together, else nil (#602, docs/syncbox-awake-
-- design.md AR1, AR2): a power save is only ever the cure's sleep,
-- `{"mode": "powersave"}` alone (with anything else the queue's merge would
-- have joined a sleep to a later intent, SB55); a sync is never sent with a
-- stop. (A start to an awake box still names hdmiActive with its input, as
-- before #602, which changes nothing on an awake box (SB34); the scenarios of
-- a box that slept check its PUTs one by one.)
local function conflict(body, keys)
	local power_off = body.hdmiActive == false or body.mode == "powersave"
	local sync = body.syncActive == true or SYNC_MODES[body.mode] ~= nil
	local no_sync = body.syncActive == false or body.mode == "passthrough" or body.mode == "powersave"
	if power_off and not (body.mode == "powersave" and keys == 1) then
		return "a power save that is not the cure's sleep alone"
	elseif sync and no_sync then
		return "a sync with a stop"
	end
	return nil
end

-- The box's own automations (#602, docs/syncbox-awake-design.md 4.9): the
-- only keys the driver writes by itself in PUT /behavior, always to 0.
local OWN_BOX = { inactivePowersave = true, cecPowersave = true, usbPowersave = true, hpdInputSwitch = true }
local OWN_INPUT = { cecInputSwitch = true, hpdInputPortSwitch = true, linkAutoSync = true }

-- Why a PUT /behavior body is not the driver's own settings write (each key
-- of 4.9's table at 0, nothing else: never the wiring or a picture setting),
-- else nil.
local function own_body_wrong(body)
	if type(body) ~= "table" or next(body) == nil then
		return "not a behavior object"
	end
	for k, v in pairs(body) do
		if type(v) == "table" and tostring(k):match("^input[1-4]$") then
			for ik, iv in pairs(v) do
				if not OWN_INPUT[ik] or iv ~= 0 then
					return k .. "." .. tostring(ik) .. " = " .. tostring(iv)
				end
			end
		elseif not OWN_BOX[k] or v ~= 0 then
			return tostring(k) .. " = " .. tostring(v)
		end
	end
	return nil
end

-- The project of the routing suites: a receiver, a video source, a console,
-- a tuner and the TV, each a protocol device and its proxy in the box's room
-- (fake.add_device; ids clear of the runtime's own 2301 and the proxies from
-- 3001). The file and proxy names stand for real drivers' [assumed]: the
-- console's driver file carries the "playstation" hint (research §2.1), the
-- tuner's proxy is a tuner.
local SRC = {
	receiver = { id = 401, proxy = 501, name = "AV Receiver", file = "generic_av_receiver.c4z", kind = "receiver" },
	appletv = { id = 402, proxy = 502, name = "Apple TV", file = "apple_tv_ip.c4z", kind = "media_player" },
	ps5 = { id = 403, proxy = 503, name = "PS5", file = "sony_playstation_5.c4z", kind = "dvd" },
	tuner = { id = 404, proxy = 504, name = "FM Tuner", file = "generic_tuner.c4z", kind = "tuner" },
	tv = { id = 405, proxy = 505, name = "TV", file = "generic_tv.c4z", kind = "tv" },
}
local SRC_ORDER = { "receiver", "appletv", "ps5", "tuner", "tv" }

local function box_proxy()
	local rec = fake.project.devices[BOX_DEVICE]
	return rec and rec.proxy_id
end

-- The sources (and, with `receiver_on`, the receiver's HDMI output bound to
-- the box's HDMI 1, video and audio: behind a receiver its main output, on a
-- second output its second, research §4.1 choice B).
local function routing_project(receiver_on)
	return function(c4)
		assert(type(fake.add_device) == "function", "fake.add_device is not in tests/helpers/fake_c4.lua (agent B)")
		for _, key in ipairs(SRC_ORDER) do
			local s = SRC[key]
			fake.add_device(s.id, { name = s.name, driver = s.file, proxy = s.kind, proxy_id = s.proxy, room_id = ROOM })
		end
		if receiver_on then
			for _, pair_ in ipairs({ { 1000, receiver_on }, { 3000, receiver_on + 2000 } }) do
				table.insert(c4.bindings, { provider = SRC.receiver.proxy, provider_binding = pair_[2],
					consumer = box_proxy(), consumer_binding = pair_[1], class = "HDMI" })
			end
		end
	end
end

-- A room's path variable: one <id> per device on the path [verified: the
-- common library reads 1007 that way, research §1.2; 1008 assumed alike].
local function path_of(ids)
	local parts = {}
	for _, id in ipairs(ids) do
		parts[#parts + 1] = "<id>" .. tostring(id) .. "</id>"
	end
	return #parts > 0 and ("<path>" .. table.concat(parts) .. "</path>") or ""
end

-- The room's variables for a selection, as research §2.2 expects them
-- [assumed: P8]. kind "watch" (a picture over `path`), "listen" (sound
-- only) or "off".
local function selection(kind, src, path)
	local id = src and tostring(src.proxy) or "0"
	if kind == "off" then
		return { { RV.selected, "0" }, { RV.video, "0" }, { RV.audio, "0" }, { RV.video_path, "" },
			{ RV.video_audio_path, "" }, { RV.audio_path, "" }, { RV.power, "0" } }
	elseif kind == "listen" then
		return { { RV.power, "1" }, { RV.selected, id }, { RV.audio, id }, { RV.video, "0" }, { RV.video_path, "" },
			{ RV.video_audio_path, "" }, { RV.audio_path, path_of(path) } }
	end
	return { { RV.power, "1" }, { RV.selected, id }, { RV.video, id }, { RV.audio, id },
		{ RV.video_path, path_of(path) }, { RV.video_audio_path, path_of(path) }, { RV.audio_path, "" } }
end

-- Set the followed room's variables, as Director changes them (agent B's
-- fake.room_variable calls the driver's OnWatchedVariableChanged).
local function room_set(vars)
	assert(type(fake.room_variable) == "function",
		"fake.room_variable is not in tests/helpers/fake_c4.lua (contract §4, agent B)")
	for _, v in ipairs(vars) do
		fake.room_variable(ROOM, v[1], v[2])
	end
end

local function director(denv, command, params)
	denv.ReceivedFromProxy(AV, command, params or {})
end

local function video_input(n)
	return { INPUT = tostring(999 + n), OUTPUT = "2000", AUDIO = "False", VIDEO = "True" }
end

local function audio_input(n)
	return { INPUT = tostring(2999 + n), OUTPUT = "4000", AUDIO = "True", VIDEO = "False" }
end

local DISCONNECT = { OUTPUT = "2000", AUDIO = "True", VIDEO = "True", CLASS = "HDMI" }

-- The notifies to the AV proxy after the m-th call of the runtime.
local function notifies(c4, m)
	local out = {}
	for i = (m or 0) + 1, #c4.calls do
		local call = c4.calls[i]
		if call.name == "SendToProxy" and tonumber(call.args[1]) == AV then
			out[#out + 1] = { command = call.args[2], params = call.args[3] or {} }
		end
	end
	return out
end

local function notified(c4, m, command, input)
	local n = 0
	for _, x in ipairs(notifies(c4, m)) do
		if x.command == command and (input == nil or tostring(x.params.INPUT) == tostring(input)) then
			n = n + 1
		end
	end
	return n
end

-- The top-level keys of a JSON object's text, in their order.
local function top_keys(text)
	local keys, depth, i = {}, 0, 1
	text = tostring(text or "")
	while i <= #text do
		local ch = text:sub(i, i)
		if ch == '"' then
			local j = i + 1
			while j <= #text and text:sub(j, j) ~= '"' do
				j = j + (text:sub(j, j) == "\\" and 2 or 1)
			end
			if depth == 1 and text:sub(j + 1):match("^%s*:") then
				keys[#keys + 1] = text:sub(i + 1, j - 1)
			end
			i = j + 1
		else
			if ch == "{" or ch == "[" then
				depth = depth + 1
			elseif ch == "}" or ch == "]" then
				depth = depth - 1
			end
			i = i + 1
		end
	end
	return keys
end

-- The settled PUTs after the n-th transfer, and every write of any kind.
local function writes(T, n)
	local puts, other = {}, {}
	for _, h in ipairs(sent(T, n)) do
		if h.method == "PUT" and h.path == "/api/v1/execution" then
			puts[#puts + 1] = h
		elseif h.method ~= "GET" then
			other[#other + 1] = h
		end
	end
	return puts, other
end

-- The fields of the PUTs after n, merged (latest wins); the number of PUTs
-- and their bodies; the first body with a field stage 3 does not write, and
-- the first with a contradicting pair (each with why), or nil.
local function put_fields(T, n)
	local merged, bodies, bad_field, bad_pair = {}, {}, nil, nil
	local puts = writes(T, n)
	for _, h in ipairs(puts) do
		local body = json.decode(h.data or "")
		bodies[#bodies + 1] = h.data
		if type(body) == "table" then
			for k, v in pairs(body) do
				merged[k] = v
			end
		end
		for _, k in ipairs(top_keys(h.data)) do
			if not PUT_FIELDS[k] then
				bad_field = bad_field or ("the field " .. k .. ": " .. tostring(h.data))
			end
		end
		if type(body) ~= "table" then
			bad_field = bad_field or ("not a JSON object: " .. tostring(h.data))
		else
			local why = conflict(body, #top_keys(h.data))
			bad_pair = bad_pair or (why and (why .. ": " .. tostring(h.data)))
		end
	end
	return merged, #puts, table.concat(bodies, " "), bad_field, bad_pair
end

-- #602 (AR1, 17.6): every power save among the PUTs after n is followed by a
-- wake (the cure's own, or, in the display wirings after Room Off inside a
-- cure, the next start's); why not, else nil.
local function sleeps_woken(T, n)
	local open
	for _, h in ipairs((writes(T, n))) do
		local body = json.decode(h.data or "")
		if type(body) == "table" then
			if body.mode == "powersave" or body.hdmiActive == false then
				if open then
					return "two power saves with no wake between: " .. tostring(open.data) .. ", " .. tostring(h.data)
				end
				open = h
			elseif body.hdmiActive == true then
				open = nil
			end
		end
	end
	return open and ("a power save with no wake after it: " .. tostring(open.data)) or nil
end

-- One step of a routing suite: act(), then the fake clock on until done()
-- holds (else max_ms), then a second more for the read that follows.
local function step(c4, act, done, max_ms)
	act()
	local ok = until_(c4, done or function() return false end, max_ms or 10000, 250)
	c4.advance(1000)
	return ok
end

local function set_property(denv, name, value)
	denv.Properties[name] = value
	denv.OnPropertyChanged(name)
end

local function hidden(c4, name)
	return c4.property_attribs[name] == 1
end

local ROUTE_MAX = 15000 -- a route, its read and the confirmation, on the fake clock

-- Pair a routing suite's box, its project and the wiring row checked.
local function routing_start(box, project, wiring_key, what)
	local T = new_transport({ box = box })
	local denv, c4 = start_driver(T, { project = project })
	if not pair(denv, c4, box, CFG.address, T, what) then
		T:close()
		return nil
	end
	c4.advance(6000)
	local texts = require("syncbox.state").WIRING_TEXTS
	eq(what .. ": the Wiring row", texts[wiring_key], P(denv, "Wiring"))
	return T, denv, c4
end

-- The writes after n that are neither PUT /execution nor the driver's own
-- settings write (#602, 4.9: PUT /behavior, each automation at 0), as
-- "METHOD path" texts, the wrong behavior bodies named.
local function foreign_writes(T, n, allowed)
	local names = {}
	for _, h in ipairs(sent(T, n)) do
		if h.method ~= "GET" and not (allowed and allowed[h.path]) and not (h.method == "PUT"
			and h.path == "/api/v1/execution") then
			local wrong = "write"
			if h.method == "PUT" and h.path == "/api/v1/behavior" then
				wrong = own_body_wrong(json.decode(h.data or ""))
			end
			if wrong then
				names[#names + 1] = h.method .. " " .. tostring(h.path) .. (wrong ~= "write" and (" (" .. wrong .. ")")
					or "")
			end
		end
	end
	return names
end

-- Nothing but PUT /execution written since n (contract §1: no hue, device or
-- hdmi write in stage 3), and the box's own automations kept off (#602: PUT
-- /behavior with only those keys, at 0); every PUT with stage 3's fields only,
-- none contradicting another, and every power save the cure's sleep followed
-- by a wake (#602, AR1).
local function only_execution(what, T, n)
	local _, _, _, bad_field, bad_pair = put_fields(T, n)
	local names = foreign_writes(T, n)
	check(what .. ": no write but PUT /execution and the box's own automations kept off (PUT /behavior, at 0)",
		#names == 0, table.concat(names, ", "))
	check(what .. ": every PUT carries only stage 3's fields (hdmiActive, hdmiSource, mode, syncActive, a mode's "
		.. "intensity, brightness)", bad_field == nil, bad_field)
	check(what .. ": no PUT asks for power save but the cure's sleep alone, or pairs a sync with a stop",
		bad_pair == nil, bad_pair)
	local open = sleeps_woken(T, n)
	check(what .. ": every power save is followed by a wake", open == nil, open)
end

-- In line (design 5.2, 5.3; contracts C4): Director routes through the box.
suite("routing-inline", function()
	local box = CFG.routing.inline
	if not box then
		return skip("routing in line", "E2E_ROUTING has no inline box")
	end
	local T, denv, c4 = routing_start(box, routing_project(nil), "in_line", "in line")
	if not T then
		return
	end
	local first = #T.history
	for n = 1, 4 do
		check("in line: HDMI " .. n .. " Sync Mode is shown", not hidden(c4, "HDMI " .. n .. " Sync Mode"))
	end
	check("in line: Follow Room is hidden", hidden(c4, "Follow Room"))
	check("in line: Source Sync Modes is hidden", hidden(c4, "Source Sync Modes"))
	-- #602 (docs/syncbox-awake-design.md 3.2): the box rests awake in every
	-- wiring, so both rows that chose power save are gone.
	check("in line: At Room Off is gone (#602)", P(denv, "At Room Off") == nil, P(denv, "At Room Off"))
	check("in line: When The Source Leaves The Box is gone (#602)", P(denv, "When The Source Leaves The Box") == nil,
		P(denv, "When The Source Leaves The Box"))

	-- Room Off (#602, 3.1): the box stops syncing and stays awake; OFF once
	-- the box reads it.
	local m, n = #c4.calls, #T.history
	step(c4, function() director(denv, "OFF") end, function() return notified(c4, m, "OFF") > 0 end, ROUTE_MAX)
	eq("Room Off: OFF to the proxy once the box reads the stop", 1, notified(c4, m, "OFF"))
	box_is("Room Off: the box stops syncing and stays awake", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })
	local fields = put_fields(T, n)
	check("Room Off: the PUT stops the sync and asks for no power save", fields.syncActive == false
		and fields.mode ~= "powersave" and fields.hdmiActive ~= false, select(3, put_fields(T, n)))

	-- Watch the PlayStation on HDMI 2: ON, then SET_INPUT for its picture and
	-- for its sound (one source, two paths: research §1.4); one wake, one
	-- switch, a game sync (Automatic: the input's type), each path confirmed.
	m, n = #c4.calls, #T.history
	step(c4, function()
		director(denv, "ON")
		director(denv, "SET_INPUT", video_input(2))
		director(denv, "SET_INPUT", audio_input(2))
	end, function()
		return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1001) > 0 and notified(c4, m, "INPUT_OUTPUT_CHANGED", 3001) > 0
	end, ROUTE_MAX)
	box_is("Watch HDMI 2", box, { { "execution.hdmiActive", true }, { "execution.hdmiSource", "input2" },
		{ "execution.mode", "game" }, { "execution.syncActive", true } })
	eq("Watch HDMI 2: ON to the proxy once the box is awake", 1, notified(c4, m, "ON"))
	eq("Watch HDMI 2: INPUT_OUTPUT_CHANGED for the picture's path, once", 1,
		notified(c4, m, "INPUT_OUTPUT_CHANGED", 1001))
	eq("Watch HDMI 2: INPUT_OUTPUT_CHANGED for the sound's path, once", 1,
		notified(c4, m, "INPUT_OUTPUT_CHANGED", 3001))
	local ioc
	for _, x in ipairs(notifies(c4, m)) do
		if x.command == "INPUT_OUTPUT_CHANGED" and tostring(x.params.INPUT) == "1001" then
			ioc = x.params
		end
	end
	check("Watch HDMI 2: the notify carries INPUT, OUTPUT, AUDIO and VIDEO as sent", ioc ~= nil
		and tostring(ioc.OUTPUT) == "2000" and tostring(ioc.VIDEO):lower() == "true"
		and tostring(ioc.AUDIO):lower() == "false", ioc and json.encode(ioc))
	local merged, count, bodies = put_fields(T, n)
	fields = merged
	check("Watch HDMI 2: wake, input and sync in at most two PUTs (ON's wake may go first)", count >= 1
		and count <= 2, count .. " PUTs: " .. bodies)
	check("Watch HDMI 2: the PUTs wake the box, name input2 and start a game sync", fields.hdmiActive == true
		and fields.hdmiSource == "input2" and fields.syncActive == true and (fields.mode == "game"
		or fields.mode == nil), bodies)

	-- Another source while syncing: the Apple TV on HDMI 1, no OFF between.
	m = #c4.calls
	step(c4, function()
		director(denv, "SET_INPUT", video_input(1))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, ROUTE_MAX)
	box_is("Watch HDMI 1", box, { { "execution.hdmiSource", "input1" }, { "execution.mode", "video" } })
	eq("Watch HDMI 1: INPUT_OUTPUT_CHANGED once", 1, notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000))
	eq("Watch HDMI 1: no ON again (the box was on)", 0, notified(c4, m, "ON"))

	-- Listen on HDMI 2: an audio-only route is Music, though the input's type
	-- is a console (contracts C1.4: HDMI n Sync Mode Automatic).
	m = #c4.calls
	step(c4, function()
		director(denv, "SET_INPUT", audio_input(2))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 3001) > 0 end, ROUTE_MAX)
	box_is("Listen on HDMI 2", box, { { "execution.hdmiSource", "input2" }, { "execution.mode", "music" } })

	-- HDMI 3 Sync Mode set by the dealer wins over the input's type.
	set_property(denv, "HDMI 3 Sync Mode", "Game")
	m = #c4.calls
	step(c4, function()
		director(denv, "SET_INPUT", video_input(3))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1002) > 0 end, ROUTE_MAX)
	box_is("HDMI 3 Sync Mode Game", box, { { "execution.hdmiSource", "input3" }, { "execution.mode", "game" } })
	set_property(denv, "HDMI 3 Sync Mode", "Automatic")

	-- Do not sync on HDMI 1, routed while the box syncs on HDMI 3: the input
	-- changes and the box stops syncing (a box keeps syncing over an input
	-- change it is only told the input of, behaviour SB39).
	set_property(denv, "HDMI 1 Sync Mode", "Do not sync")
	m, n = #c4.calls, #T.history
	step(c4, function()
		director(denv, "SET_INPUT", video_input(1))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, ROUTE_MAX)
	fields = put_fields(T, n)
	bodies = select(3, put_fields(T, n))
	box_is("Do not sync on HDMI 1", box, { { "execution.hdmiSource", "input1" },
		{ "execution.syncActive", false }, { "execution.mode", "passthrough" } })
	check("Do not sync on HDMI 1: no PUT asks for a sync", fields.syncActive ~= true and fields.mode ~= "video"
		and fields.mode ~= "game" and fields.mode ~= "music", bodies)
	set_property(denv, "HDMI 1 Sync Mode", "Automatic")

	-- The source leaves the box with the room on (DISCONNECT_OUTPUT without
	-- OFF): the box stops syncing and stays awake (#602, 3.1).
	m = #c4.calls
	step(c4, function()
		director(denv, "SET_INPUT", video_input(1))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, ROUTE_MAX)
	box_is("Watch HDMI 1 again", box, { { "execution.mode", "video" } })
	n = #T.history
	step(c4, function() director(denv, "DISCONNECT_OUTPUT", DISCONNECT) end, function()
		return #writes(T, n) > 0
	end, ROUTE_MAX)
	c4.advance(3000)
	box_is("DISCONNECT_OUTPUT", box, { { "execution.mode", "passthrough" }, { "execution.hdmiActive", true } })

	-- The box's button during a film (#602, 8.2, AQ3; AC7): the box moves to
	-- the next input, keeping its mode (SB136), and the driver puts it back on
	-- Control4's input at once, in one PUT that names only the input, after a
	-- confirming read; the room never moves (no INPUT_OUTPUT_CHANGED).
	m = #c4.calls
	step(c4, function()
		director(denv, "SET_INPUT", video_input(1))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, ROUTE_MAX)
	box_is("Watch HDMI 1 for the button", box, { { "execution.hdmiSource", "input1" }, { "execution.mode", "video" } })
	m, n = #c4.calls, #T.history
	local ok, err = pcall(fb.event, box, "button_press", {})
	if check("the box's button during a film: the fake takes the event", ok, err) then
		local back = until_(c4, function()
			return said(c4, m, "^The box was moved to HDMI 2 outside Control4") ~= nil
		end, 15000, 250)
		c4.advance(1000)
		check("the box's button: put back within 15 s (2 s reads and one confirming read)", back, fake.last_action(denv))
		starts("the box's button: Last Action", "The box was moved to HDMI 2 outside Control4; put it back on HDMI 1",
			said(c4, m, "^The box was moved") or fake.last_action(denv))
		box_is("the box's button: back on HDMI 1, still syncing", box, { { "execution.hdmiSource", "input1" },
			{ "execution.syncActive", true }, { "execution.mode", "video" } })
		local fix = writes(T, n)
		local body = fix[1] and json.decode(fix[1].data or "") or {}
		check("the box's button: one PUT, the input alone", #fix == 1 and body.hdmiSource == "input1"
			and #top_keys(fix[1].data) == 1, select(3, put_fields(T, n)))
		eq("the box's button: no INPUT_OUTPUT_CHANGED (Control4's route never changed)", 0,
			notified(c4, m, "INPUT_OUTPUT_CHANGED"))
	end

	-- The box's own CEC switching is kept off (#602, 4.9): a source's CEC
	-- Active Source on HDMI 2 no longer moves the box.
	m = #c4.calls
	ok, err = pcall(fb.event, box, "cec_active_source", { input = 2 })
	if check("a source's CEC Active Source: the fake takes the event", ok, err) then
		c4.advance(12000)
		box_is("a source's CEC Active Source: the box's CEC switching is kept off", box,
			{ { "execution.hdmiSource", "input1" } })
		eq("a source's CEC Active Source: no INPUT_OUTPUT_CHANGED", 0, notified(c4, m, "INPUT_OUTPUT_CHANGED"))
	end

	-- Room Off again: the box stays awake.
	m = #c4.calls
	step(c4, function() director(denv, "OFF") end, function() return notified(c4, m, "OFF") > 0 end, ROUTE_MAX)
	box_is("Room Off at the end", box, { { "execution.mode", "passthrough" }, { "execution.hdmiActive", true } })
	c4.advance(2 * MINUTE)
	box_is("Room Off at the end: still awake two minutes later", box, { { "execution.hdmiActive", true } })
	only_execution("in line", T, first)
	token_kept(denv, c4, "in line")
	T:close()
end)

-- A one-input box in line (contracts C4: an input it lacks is refused).
suite("routing-onein", function()
	local box = CFG.routing.onein
	if not box then
		return skip("routing on a one-input box", "E2E_ROUTING has no onein box")
	end
	local T, denv, c4 = routing_start(box, routing_project(nil), "in_line", "one input")
	if not T then
		return
	end
	check("one input: HDMI 1 Sync Mode is shown", not hidden(c4, "HDMI 1 Sync Mode"))
	for n = 2, 4 do
		check("one input: HDMI " .. n .. " Sync Mode is hidden", hidden(c4, "HDMI " .. n .. " Sync Mode"))
	end
	local m, n = #c4.calls, #T.history
	step(c4, function()
		director(denv, "ON")
		director(denv, "SET_INPUT", video_input(2))
	end, function() return fake.last_action(denv):find("^Not switched") ~= nil end, ROUTE_MAX)
	eq("HDMI 2 on a one-input box: refused", "Not switched: this box has 1 HDMI input", fake.last_action(denv))
	local fields = put_fields(T, n)
	check("HDMI 2 on a one-input box: no PUT names input2", fields.hdmiSource ~= "input2")
	eq("HDMI 2 on a one-input box: no INPUT_OUTPUT_CHANGED", 0, notified(c4, m, "INPUT_OUTPUT_CHANGED"))
	m = #c4.calls
	step(c4, function()
		director(denv, "SET_INPUT", video_input(1))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, ROUTE_MAX)
	box_is("HDMI 1 on a one-input box", box, { { "execution.hdmiActive", true }, { "execution.hdmiSource", "input1" },
		{ "execution.mode", "game" } })
	m = #c4.calls
	step(c4, function() director(denv, "OFF") end, function() return notified(c4, m, "OFF") > 0 end, ROUTE_MAX)
	box_is("Room Off on a one-input box: it stays awake (#602)", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })
	T:close()
end)

-- Behind a receiver (design 5.8): Director routes through the box, always
-- HDMI 1; the sync mode comes from the followed room's source.
suite("routing-receiver", function()
	local box = CFG.routing.receiver
	if not box then
		return skip("routing behind a receiver", "E2E_ROUTING has no receiver box")
	end
	local T, denv, c4 = routing_start(box, routing_project(2000), "behind_receiver", "behind a receiver")
	if not T then
		return
	end
	local first = #T.history
	for n = 1, 4 do
		check("behind a receiver: HDMI " .. n .. " Sync Mode is hidden", hidden(c4, "HDMI " .. n .. " Sync Mode"))
	end
	check("behind a receiver: Follow Room is shown", not hidden(c4, "Follow Room"))
	check("behind a receiver: Source Sync Modes is shown", not hidden(c4, "Source Sync Modes"))
	local through = { SRC.receiver.proxy, box_proxy(), SRC.tv.proxy }

	local m = #c4.calls
	step(c4, function()
		room_set(selection("off"))
		director(denv, "OFF")
	end, function() return notified(c4, m, "OFF") > 0 end, ROUTE_MAX)
	box_is("behind a receiver: Room Off: the box stays awake (#602)", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })

	-- Watch the Apple TV: the room names it, Director routes HDMI 1.
	m = #c4.calls
	step(c4, function()
		room_set(selection("watch", SRC.appletv, { SRC.appletv.proxy, through[1], through[2], through[3] }))
		director(denv, "ON")
		director(denv, "SET_INPUT", video_input(1))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, ROUTE_MAX)
	box_is("behind a receiver: Watch the Apple TV", box, { { "execution.hdmiActive", true },
		{ "execution.hdmiSource", "input1" }, { "execution.mode", "video" } })
	eq("behind a receiver: Watch the Apple TV: INPUT_OUTPUT_CHANGED once", 1,
		notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000))

	-- Watch the PS5: the box's input stays HDMI 1, so Director may send it
	-- nothing [assumed: P10]; the room's variables alone change the mode.
	m = #c4.calls
	step(c4, function()
		room_set(selection("watch", SRC.ps5, { SRC.ps5.proxy, through[1], through[2], through[3] }))
	end, nil, 6000)
	box_is("behind a receiver: Watch the PS5 (room only)", box, { { "execution.hdmiSource", "input1" },
		{ "execution.mode", "game" } })
	check("behind a receiver: Source Sync Modes shows the PS5 as a guess", tostring(P(denv, "Source Sync Modes"))
		:find("PS5: Game (guessed from its driver)", 1, true) ~= nil, P(denv, "Source Sync Modes"))
	eq("behind a receiver: Watch the PS5: no notify", 0, #notifies(c4, m))

	-- The same with Director sending HDMI 1 again.
	m = #c4.calls
	step(c4, function()
		director(denv, "SET_INPUT", video_input(1))
	end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, ROUTE_MAX)
	box_is("behind a receiver: HDMI 1 again for the PS5", box, { { "execution.mode", "game" } })

	-- Set Source Sync Mode: the Apple TV syncs to music from now on; the
	-- Source as the driver's own list (SourceList) offers it.
	local source_value
	for _, item in ipairs(type(denv.SourceList) == "function" and denv.SourceList() or {}) do
		if tostring(item.text):find("^Apple TV") then
			source_value = item.value
		end
	end
	check("Set Source Sync Mode: the Source list offers the Apple TV", source_value ~= nil,
		json.encode(type(denv.SourceList) == "function" and denv.SourceList() or {}))
	action(denv, "Set Source Sync Mode", { Source = source_value or "", Mode = "Music" })
	c4.advance(1000)
	check("Set Source Sync Mode: Source Sync Modes shows the Apple TV's", tostring(P(denv, "Source Sync Modes"))
		:find("Apple TV: Music", 1, true) ~= nil, P(denv, "Source Sync Modes") .. " / " .. fake.last_action(denv))
	step(c4, function()
		room_set(selection("watch", SRC.appletv, { SRC.appletv.proxy, through[1], through[2], through[3] }))
	end, nil, 6000)
	box_is("behind a receiver: the Apple TV set to Music", box, { { "execution.mode", "music" } })

	-- Listen to the tuner: Director takes the box off the picture's path;
	-- music sync anyway (#536, the provisional answer).
	step(c4, function()
		room_set(selection("listen", SRC.tuner, { SRC.tuner.proxy, through[1] }))
		director(denv, "DISCONNECT_OUTPUT", DISCONNECT)
	end, nil, 6000)
	box_is("behind a receiver: Listen to the tuner", box, { { "execution.hdmiActive", true },
		{ "execution.mode", "music" } })

	-- A source that does not pass the box (the TV's own app).
	step(c4, function()
		room_set(selection("watch", SRC.tv, { SRC.tv.proxy }))
		director(denv, "DISCONNECT_OUTPUT", DISCONNECT)
	end, nil, 6000)
	box_is("behind a receiver: the TV's own app", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })

	-- Room Off.
	m = #c4.calls
	step(c4, function()
		room_set(selection("off"))
		director(denv, "OFF")
	end, function() return notified(c4, m, "OFF") > 0 end, ROUTE_MAX)
	box_is("behind a receiver: Room Off at the end: the box stays awake", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })
	only_execution("behind a receiver", T, first)
	T:close()
end)

-- From a receiver's second output (design 5.8; research §4.2): Director
-- never routes through the box; Follow Room (this device's room by default)
-- drives the sync and its mode; the box rests awake (#602).
suite("routing-second", function()
	local box = CFG.routing.second
	if not box then
		return skip("routing on a second output", "E2E_ROUTING has no second box")
	end
	local project = routing_project(2001)
	local via = { SRC.receiver.proxy, SRC.tv.proxy }
	local function watch(src)
		return selection("watch", src, { src.proxy, via[1], via[2] })
	end
	-- The room watches the Apple TV at the start, as the box (its fixture)
	-- syncs video: the baseline.
	local T, denv, c4 = routing_start(box, function(c4)
		project(c4)
		room_set(watch(SRC.appletv))
	end, "second_output", "second output")
	if not T then
		return
	end
	local first = #T.history
	for n = 1, 4 do
		check("second output: HDMI " .. n .. " Sync Mode is hidden", hidden(c4, "HDMI " .. n .. " Sync Mode"))
	end
	check("second output: Follow Room is shown", not hidden(c4, "Follow Room"))
	check("second output: Source Sync Modes is shown", not hidden(c4, "Source Sync Modes"))
	starts("second output: Follow Room follows this device's room", "This device's room", P(denv, "Follow Room"))

	-- Director's commands are only logged on a second output.
	local m, n = #c4.calls, #T.history
	step(c4, function()
		director(denv, "ON")
		director(denv, "SET_INPUT", video_input(2))
	end, nil, 5000)
	eq("second output: Director's commands write nothing", 0, #writes(T, n))
	eq("second output: Director's commands are not confirmed", 0, notified(c4, m, "INPUT_OUTPUT_CHANGED"))

	local function room_step(what, vars, want)
		local before = #T.history
		step(c4, function() room_set(vars) end, function() return #writes(T, before) > 0 end, 8000)
		c4.advance(3000)
		box_is(what, box, want)
	end
	room_step("second output: Room Off: the box stays awake (#602)", selection("off"),
		{ { "execution.mode", "passthrough" }, { "execution.hdmiActive", true } })
	room_step("second output: Watch the Apple TV", watch(SRC.appletv), { { "execution.hdmiActive", true },
		{ "execution.mode", "video" } })
	room_step("second output: Watch the PS5", watch(SRC.ps5), { { "execution.mode", "game" } })
	room_step("second output: Listen to the tuner", selection("listen", SRC.tuner, { SRC.tuner.proxy, via[1] }),
		{ { "execution.mode", "music" } })
	room_step("second output: the TV's own app (the receiver is not on the path)",
		selection("watch", SRC.tv, { SRC.tv.proxy }), { { "execution.mode", "passthrough" },
			{ "execution.hdmiActive", true } })

	-- #602 (3.2): the two rows that chose power save are gone; an old stored
	-- "Power save" sent by an older project changes nothing.
	check("second output: At Room Off is gone", P(denv, "At Room Off") == nil, P(denv, "At Room Off"))
	set_property(denv, "When The Source Leaves The Box", "Power save")
	room_step("second output: the Apple TV again", watch(SRC.appletv), { { "execution.mode", "video" } })
	room_step("second output: the TV's own app, with an old \"Power save\" sent for the removed row",
		selection("watch", SRC.tv, { SRC.tv.proxy }), { { "execution.mode", "passthrough" },
			{ "execution.hdmiActive", true } })

	-- Zapping: three sources within half a second; the last one wins.
	n = #T.history
	room_set(watch(SRC.appletv))
	c4.advance(200)
	room_set(watch(SRC.ps5))
	c4.advance(200)
	room_set(watch(SRC.appletv))
	c4.advance(8000)
	local _, count, bodies = put_fields(T, n)
	box_is("second output: zapping", box, { { "execution.mode", "video" } })
	check("second output: zapping: the settle leaves one write (at most two)", count >= 1 and count <= 2,
		count .. " PUTs: " .. bodies)
	only_execution("second output", T, first)

	-- A Director restart, the room turned on while the driver was away: the
	-- first values are a baseline, nothing goes to the box (research W15).
	room_step("second output: Room Off before the restart", selection("off"), { { "execution.mode", "passthrough" } })
	n = #T.history
	local persist = {}
	for k, v in pairs(c4.persist) do
		persist[k] = v
	end
	denv.OnDriverDestroyed()
	denv, c4 = start_driver(T, { persist = persist, project = function(c4_)
		project(c4_)
		room_set(watch(SRC.appletv))
	end })
	c4.advance(15000)
	eq("second output: after a restart the room's state is a baseline: no write", 0, #writes(T, n))
	box_is("second output: after a restart", box, { { "execution.mode", "passthrough" } })
	room_step("second output: a change after the restart acts", watch(SRC.ps5), { { "execution.mode", "game" } })
	T:close()
end)

-- Retries and the undelivered answer (contracts C4: a write that does not
-- land is retried every 2 s, 4 tries, then answered as undelivered; code 16
-- is reported as busy and not retried), on an in-line box.
suite("routing-faults", function()
	local box = CFG.routing.faults
	if not box then
		return skip("routing under faults", "E2E_ROUTING has no faults box")
	end
	local T, denv, c4 = routing_start(box, routing_project(nil), "in_line", "faults")
	if not T then
		return
	end
	local function put_fault(kind, rest)
		return pcall(fb.run, box, "fault", q(kind) .. " --method PUT --path /execution" .. (rest and (" " .. rest) or ""))
	end
	local input = 1
	local function route_through(kind, rest, what)
		input = input == 1 and 2 or 1
		local ok, err = put_fault(kind, rest)
		if not check(what .. ": the fake takes the fault", ok, err) then
			return
		end
		local m, n = #c4.calls, #T.history
		step(c4, function()
			director(denv, "SET_INPUT", video_input(input))
		end, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 999 + input) > 0 end, 30000)
		pcall(fb.clear, box, kind)
		c4.advance(3000)
		box_is(what, box, { { "execution.hdmiSource", "input" .. input } })
		eq(what .. ": INPUT_OUTPUT_CHANGED once", 1, notified(c4, m, "INPUT_OUTPUT_CHANGED", 999 + input))
		local puts = writes(T, n)
		return puts
	end

	local puts = route_through("latency", "ms=400 --count 1", "a PUT answered 400 ms late")
	check("a PUT answered late: one PUT", puts and #puts == 1, puts and #puts)
	puts = route_through("silence", "--count 1", "a PUT without an answer")
	check("a PUT without an answer: tried again (2 PUTs or more)", puts and #puts >= 2, puts and #puts)
	puts = route_through("drop", "--count 1", "a PUT whose connection drops")
	check("a dropped PUT: tried again", puts and #puts >= 2, puts and #puts)
	puts = route_through("5xx", "--count 1", "a PUT answered HTTP 500 (the box did it)")
	check("a PUT answered HTTP 500: confirmed by the read", puts and #puts >= 1, puts and #puts)

	-- The undelivered answer: no PUT lands for 4 tries. Then (#602, 8.2, AQ3)
	-- the box, taking writes again, is on another input than the one
	-- Control4 routes during a session: it is put on the routed one. The
	-- target is Control4's last selection, whether its own write landed or
	-- not; W23 and I15 (nothing replayed) are about a box that was silent, and
	-- this one answered every read.
	local ok, err = put_fault("silence")
	if check("the box takes no write: the fake takes the fault", ok, err) then
		input = input == 1 and 2 or 1
		local m, n = #c4.calls, #T.history
		step(c4, function()
			director(denv, "SET_INPUT", video_input(input))
		end, function() return fake.last_action(denv):find("^Not switched") ~= nil end, 60000)
		local tries = #writes(T, n)
		eq("undelivered: Last Action", "Not switched: the box did not change input", fake.last_action(denv))
		eq("undelivered: no INPUT_OUTPUT_CHANGED", 0, notified(c4, m, "INPUT_OUTPUT_CHANGED"))
		eq("undelivered: 4 tries", 4, tries)
		box_is("undelivered: the box is still on the input it was", box,
			{ { "execution.hdmiSource", "input" .. (input == 1 and 2 or 1) } })
		pcall(fb.clear, box, "silence")
		local fixed = until_(c4, function()
			return lookup_path(fb.state(box), "execution.hdmiSource") == "input" .. input
		end, 20000, 500)
		check("undelivered, then the box takes writes again: it is put on the input Control4 routes (8.2)", fixed,
			lookup_path(fb.state(box), "execution.hdmiSource"))
		c4.advance(3000)
	end

	-- Code 16: another app streams to the area; reported, not retried.
	ok, err = pcall(fb.event, box, "bridge", { state = "busy" })
	if check("another app streams: the fake takes the event", ok, err) then
		c4.advance(6000)
		input = input == 1 and 2 or 1
		local m, n = #c4.calls, #T.history
		step(c4, function()
			director(denv, "SET_INPUT", video_input(input))
		end, function() return #writes(T, n) > 0 end, ROUTE_MAX)
		c4.advance(12000)
		local refused = 0
		for _, h in ipairs(writes(T, n)) do
			refused = refused + (h.status == 400 and 1 or 0)
		end
		eq("another app streams: the refused sync is not tried again", 1, refused)
		check("another app streams: Last Action names the other app", fake.last_action(denv)
			:find("another app streams", 1, true) ~= nil, fake.last_action(denv))
		local area = "hue.groups.6a7b8c9d-0000-4000-8000-0000000ea001"
		box_is("another app streams", box, { { "execution.hdmiSource", "input" .. input },
			{ "execution.syncActive", false }, { "hue.connectionState", "busy" }, { area .. ".owner", "other-app" } })
		eq("another app streams: the input is still confirmed (INPUT_OUTPUT_CHANGED once)", 1,
			notified(c4, m, "INPUT_OUTPUT_CHANGED", 999 + input))
		pcall(fb.event, box, "bridge", { state = "connected" })
	end

	-- Afterwards a route lands again at once.
	puts = route_through("latency", "ms=1 --count 1", "after the faults")
	check("after the faults: one PUT", puts and #puts == 1, puts and #puts)
	T:close()
end)

-- Stage 4 (#568) ---------------------------------------------------------------------------------
--
-- docs/hdmi-sync-stage4-design.md §1 and §8; contracts C1.4 to C1.9 and C5.
-- Each suite pairs a box of its own in the Python fake (E2E_ROUTING names it)
-- and drives the driver as Director would: programming commands through
-- ExecuteCommand under their <name>, the UI Buttons' SELECT on 5002 to 5005,
-- conditionals through TestCondition, the Entertainment Area through
-- OnPropertyChanged, Sync Box Settings as a LUA_ACTION. What the
-- box ends up with is read back from the fake's control API; what Control4
-- sees from the fake runtime (c4.variables, c4.events_fired, the calls).
-- The Hue Bridge's side of C5 is played here (bridge_peer): no bridge driver
-- runs, so no request leaves for a Hue bridge.

local S4 = {}

S4.EVENTS = { sync_started = 1, sync_stopped = 2, mode = 3, intensity = 4, brightness = 5, input = 6, area = 7,
	taken_over = 8, powered_on = 9, power_save = 10, online = 11, offline = 12, interrupted = 13, resumed = 14,
	given_up = 15, sync_ready = 16, sync_not_ready = 17 }
S4.VARIABLES = { "SYNC_ACTIVE", "SYNC_MODE", "INTENSITY", "BRIGHTNESS", "HDMI_INPUT", "HDMI_INPUT_NAME",
	"ENTERTAINMENT_AREA", "POWER", "ONLINE", "SYNC_INTERRUPTED", "SYNC_READY" }
S4.BUTTONS = { hue_sync = 5002, brighter = 5003, dimmer = 5004, intensity = 5005 }
S4.BRIDGE = 300 -- the Hue Bridge device id standing in on binding 1 (C1.2)
S4.AREA = { tv = "6a7b8c9d-0000-4000-8000-0000000ea001", office = "6a7b8c9d-0000-4000-8000-0000000ea002" }
S4.ICONS_DIR = "src/hue_syncbox/www/icons/"

-- The epoch ms of a local clock time on 2026-11-17 (the run's time zone:
-- tools/e2e_syncbox.sh runs the harness with TZ=UTC).
function S4.at(hour, min)
	return os.time({ year = 2026, month = 11, day = 17, hour = hour, min = min, sec = 0 }) * 1000
end

function S4.command(denv, name, params)
	denv.ExecuteCommand(name, params or {})
end

function S4.var(c4, name)
	local v = c4.variables[name]
	return v and v.value
end

-- The intensity of the mode the box is in (or last synced in) in a state
-- document.
function S4.intensity(doc)
	local ex = type(doc) == "table" and doc.execution or {}
	local mode = (ex.mode == "video" or ex.mode == "game" or ex.mode == "music") and ex.mode or ex.lastSyncMode
	return type(ex[mode]) == "table" and ex[mode].intensity or nil
end

-- A property's list as Composer has it (C4:UpdatePropertyList takes the
-- items comma-separated; a table is taken as it is).
function S4.list(c4, name)
	local list = c4.property_lists[name]
	if type(list) == "table" then
		return list
	end
	local out = {}
	for item in tostring(list or ""):gmatch("[^,]+") do
		out[#out + 1] = item
	end
	return out
end

-- How many times event `id` fired after the n-th one.
function S4.fired(c4, n, id)
	local count = 0
	for i = n + 1, #c4.events_fired do
		if c4.events_fired[i] == id then
			count = count + 1
		end
	end
	return count
end

function S4.events_text(c4, n)
	local out = {}
	for i = n + 1, #c4.events_fired do
		out[#out + 1] = tostring(c4.events_fired[i])
	end
	return #out > 0 and table.concat(out, ",") or "none"
end

-- Whether, after the m-th call, the variable `name` was set before the first
-- FireEventByID(id) (C1.9: a variable is set before the event that reports
-- its change).
function S4.set_before(c4, m, name, id)
	local set_at, fired_at
	for i = m + 1, #c4.calls do
		local call = c4.calls[i]
		if call.name == "SetVariable" and call.args[1] == name and not set_at then
			set_at = i
		elseif call.name == "FireEventByID" and tonumber(call.args[1]) == id and not fired_at then
			fired_at = i
		end
	end
	return set_at ~= nil and fired_at ~= nil and set_at < fired_at, string.format("SetVariable %s at %s, event %d at %s",
		name, tostring(set_at), id, tostring(fired_at))
end

-- The ICON_CHANGED notifies to `binding` after the m-th call, in order.
function S4.icons(c4, m, binding)
	local out = {}
	for i = m + 1, #c4.calls do
		local call = c4.calls[i]
		if call.name == "SendToProxy" and tonumber(call.args[1]) == binding and call.args[2] == "ICON_CHANGED" then
			out[#out + 1] = call.args[3] or {}
		end
	end
	return out
end

function S4.last_icon(c4, m, binding)
	local list = S4.icons(c4, m, binding)
	return list[#list] and list[#list].icon
end

-- A UI Button press as Navigator sends it (UIB 107/_1: the room and the menu).
function S4.press(denv, binding)
	denv.ReceivedFromProxy(binding, "SELECT", { ROOM_ID = tostring(ROOM), MENU = "watch" })
end

-- The fake clock on until pred() holds, a read's time at a time; false after
-- max_ms.
function S4.until_read(c4, pred, max_ms)
	return until_(c4, pred, max_ms or 20000, 500)
end

-- The PUT bodies to `path` after the n-th transfer that the box answered,
-- decoded.
function S4.puts(T, n, path)
	local out = {}
	for _, h in ipairs(sent(T, n, "PUT", "/api/v1" .. path)) do
		out[#out + 1] = { status = h.status, body = json.decode(h.data or "") or {}, data = h.data }
	end
	return out
end

-- S4.puts once the driver has had the answer of every PUT to `path` the
-- history holds after the n-th transfer. The fake box takes a PUT when the
-- driver starts it, but S4.puts counts it only once its answer is delivered,
-- its real duration later on the fake clock (real_url.lua, T:deliver): a check
-- that waited on the box's own state counts with this. No PUT at all is not
-- waited for: the list is empty.
function S4.puts_answered(T, c4, n, path)
	S4.until_read(c4, function()
		for _, h in ipairs(T:since(n)) do
			if h.method == "PUT" and h.path == "/api/v1" .. path and not h.settled then
				return false
			end
		end
		return true
	end)
	return S4.puts(T, n, path)
end

-- The whole text of a Last Action that starts with `prefix` (plain), said
-- after the m-th call of the runtime, from the driver's log after its k-th
-- line (the row keeps only its first characters, said()), else nil.
function S4.said_whole(c4, m, k, prefix)
	if said(c4, m, "^" .. prefix:gsub("%p", "%%%0")) == nil then
		return nil
	end
	local line = log_holds(prefix, k)
	local at = line and line:find(prefix, 1, true)
	return at and line:sub(at) or nil
end

-- The PUT /execution bodies after the n-th transfer as one line, "none" when
-- there are none.
function S4.put_text(T, n)
	local out = {}
	for _, p in ipairs(S4.puts(T, n, "/execution")) do
		out[#out + 1] = tostring(p.data)
	end
	return #out > 0 and table.concat(out, " ") or "none"
end

-- Every write after the n-th transfer that is not on `allowed` paths.
function S4.other_writes(T, n, allowed)
	local out = {}
	for _, h in ipairs(sent(T, n)) do
		if h.method ~= "GET" and not allowed[h.path] then
			out[#out + 1] = h.method .. " " .. tostring(h.path)
		end
	end
	return out
end

-- The project of a stage 4 suite, as Director has it at every start: the
-- clock at opts.clock, an Apple TV in the box's room bound to its HDMI 1 (in
-- line: Control4 routes through the box) unless opts.unbound, the box's AV
-- proxy named opts.name (default the fixture's box name, so the two-way name
-- starts in agreement), the properties in opts.properties, then
-- opts.project.
function S4.project(opts)
	return function(c4_, denv_)
		if opts.clock then
			c4_.now_ms = opts.clock
		end
		for k, v in pairs(opts.properties or {}) do
			denv_.Properties[k] = v
		end
		if type(fake.add_device) == "function" then
			local s = SRC.appletv
			fake.add_device(s.id, { name = s.name, driver = s.file, proxy = s.kind, proxy_id = s.proxy, room_id = ROOM })
			if not opts.unbound then
				table.insert(c4_.bindings, { provider = s.proxy, provider_binding = 2000, consumer = box_proxy(),
					consumer_binding = 1000, class = "HDMI" })
			end
		end
		local proxy = fake.project.devices[box_proxy() or -1]
		if proxy then
			proxy.name = opts.name or "Living Room Sync Box"
		end
		if opts.project then
			opts.project(c4_, denv_)
		end
	end
end

-- Pair a stage 4 suite's box in that project.
function S4.start(box, what, opts)
	opts = opts or {}
	local T = new_transport({ box = box })
	local denv, c4 = start_driver(T, { project = S4.project(opts) })
	if not pair(denv, c4, box, CFG.address, T, what) then
		T:close()
		return nil
	end
	c4.advance(6000)
	return T, denv, c4
end

-- A Director restart of a stage 4 suite's device: the store and the property
-- values kept, the project as before (opts as S4.start's), the clock on from
-- where it was (opts.clock overrides), the AV proxy's name as it was.
function S4.restart(T, denv, c4, opts)
	opts = opts or {}
	local persist, props = {}, {}
	for k, v in pairs(c4.persist) do
		persist[k] = v
	end
	for k, v in pairs(denv.Properties) do
		props[k] = v
	end
	local proxy = fake.project.devices[box_proxy() or -1]
	local again = {}
	for k, v in pairs(opts) do
		again[k] = v
	end
	again.clock = opts.clock or c4.now_ms
	again.name = proxy and proxy.name or opts.name
	again.properties = props
	denv.OnDriverDestroyed()
	return start_driver(T, { persist = persist, project = S4.project(again) })
end

-- The Hue Bridge's side of C5 for one suite: the bridge device S4.BRIDGE bound
-- on the box's binding 1 (class HUE_SYNCBOX), every SendToDevice to it kept,
-- and STOP_AREA answered as `answer(params)` says (nil: no answer), the answer
-- delivered a moment later through ExecuteCommand, as Director delivers a
-- SendToDevice.
function S4.bridge_peer(answer)
	local peer = { sent = {}, answer = answer }
	function peer.project(c4)
		table.insert(c4.bindings, { provider = S4.BRIDGE, provider_binding = 2, consumer = BOX_DEVICE,
			consumer_binding = 1, class = "HUE_SYNCBOX" })
	end
	-- Installed once the driver runs (the runtime's SendToDevice is wrapped).
	function peer.attach(c4, denv)
		local original = c4.SendToDevice
		c4.SendToDevice = function(self, id, command, params, ...)
			if tonumber(id) == S4.BRIDGE then
				local copy = {}
				for k, v in pairs(params or {}) do
					copy[k] = tostring(v)
				end
				peer.sent[#peer.sent + 1] = { command = command, params = copy }
				if command == "HUE_SYNCBOX_STOP_AREA" and peer.answer then
					local reply = peer.answer(copy)
					if reply then
						c4:SetTimer(50, function()
							denv.ExecuteCommand("HUE_SYNCBOX_STOPPED", reply)
						end)
					end
				end
				return
			end
			return original(self, id, command, params, ...)
		end
	end
	function peer.count(command, n)
		local c = 0
		for i = (n or 0) + 1, #peer.sent do
			if peer.sent[i].command == command then
				c = c + 1
			end
		end
		return c
	end
	function peer.last(command)
		for i = #peer.sent, 1, -1 do
			if peer.sent[i].command == command then
				return peer.sent[i].params
			end
		end
		return nil
	end
	return peer
end

-- Programming (C1.6 to C1.9): the variables in their order and as the box
-- reads, no event for a baseline, each command's write and its events (each
-- variable set first), Apply Sync Settings as one PUT, the conditionals, the
-- HDMI input changed by the box itself, Offline and Online, and a restart
-- that fires nothing.
suite("programming", function()
	local box = CFG.routing.programming
	if not box then
		return skip("programming", "E2E_ROUTING has no programming box")
	end
	local T, denv, c4 = S4.start(box, "programming", { clock = S4.at(12, 0) })
	if not T then
		return
	end
	-- C1.9: the eleven variables, added in OnDriverInit in this order, ids
	-- 1001 to 1011 on a new device (the tenth, SYNC_INTERRUPTED, #586; the
	-- eleventh, SYNC_READY, #602 5.4).
	eq("the eleven variables, in C1.9's order", table.concat(S4.VARIABLES, ","),
		table.concat(c4.variable_names or {}, ","))
	for i, name in ipairs(S4.VARIABLES) do
		local v = c4.variables[name] or {}
		eq(name .. ": id " .. (1000 + i), 1000 + i, v.id)
		check(name .. ": read-only", v.read_only == true, tostring(v.read_only))
	end
	-- The first reads are a baseline: the values as the box reads, no event.
	-- SYNC_READY (#602 5.5) settles on two reads 2 s apart: awake, linked to
	-- the bridge, an area set (in line no input is part of it).
	S4.until_read(c4, function() return S4.var(c4, "SYNC_MODE") == "video" and S4.var(c4, "SYNC_READY") == "1" end)
	local want = { SYNC_ACTIVE = "1", SYNC_MODE = "video", INTENSITY = "high", BRIGHTNESS = "100", HDMI_INPUT = "1",
		HDMI_INPUT_NAME = "Apple TV", ENTERTAINMENT_AREA = "Living Room TV", POWER = "on", ONLINE = "1",
		SYNC_INTERRUPTED = "0", SYNC_READY = "1" }
	for _, name in ipairs(S4.VARIABLES) do
		eq("baseline " .. name, want[name], S4.var(c4, name))
	end
	eq("no event for the first reads (a baseline, C1.9)", "none", S4.events_text(c4, 0))

	-- Each command: its write, the box's state, the variable and its event.
	local function run(what, name, params, state, var_checks, events, max_ms)
		local n, m, e = #T.history, #c4.calls, #c4.events_fired
		S4.command(denv, name, params)
		local landed = S4.until_read(c4, function()
			local doc = fb.state(box)
			for _, s in ipairs(state) do
				if lookup_path(doc, s[1]) ~= s[2] then
					return false
				end
			end
			for _, v in ipairs(var_checks or {}) do
				if S4.var(c4, v[1]) ~= v[2] then
					return false
				end
			end
			return true
		end, max_ms)
		check(what .. ": the box shows it", landed, fake.last_action(denv))
		box_is(what, box, state)
		for _, v in ipairs(var_checks or {}) do
			eq(what .. ": " .. v[1], v[2], S4.var(c4, v[1]))
		end
		for _, ev in ipairs(events or {}) do
			check(what .. ": event " .. ev[2] .. " fired", S4.fired(c4, e, ev[2]) >= 1, S4.events_text(c4, e))
			if ev[1] then
				local ok, why = S4.set_before(c4, m, ev[1], ev[2])
				check(what .. ": " .. ev[1] .. " set before event " .. ev[2], ok, why)
			end
		end
		local names = foreign_writes(T, n)
		check(what .. ": only PUT /execution written (and the box's own automations kept off)", #names == 0,
			table.concat(names, ", "))
		return n, e
	end

	run("Stop Sync", "Stop Sync", {}, { { "execution.mode", "passthrough" }, { "execution.hdmiActive", true } },
		{ { "SYNC_ACTIVE", "0" }, { "SYNC_MODE", "off" } }, { { "SYNC_ACTIVE", 2 }, { "SYNC_MODE", 3 } })
	starts("Stop Sync: Last Action", "Sync stopped", fake.last_action(denv))
	-- The pairing's first reads showed the box syncing, so the session's
	-- levels were spent there (docs/syncbox-levels-design.md 3.7). Room Off
	-- (in line, Director's OFF: the off edge, 3.4) arms them again. Start Sync
	-- with the room off (a keypad's Hue Sync, LC16) sends {"syncActive": true}
	-- alone (4.2); the read that shows it land sends the levels in a PUT of
	-- their own (3.2, 3.3): brightness 200 and Intense where the box is not at
	-- Intense already (video and music; the fixture's game is Intense).
	director(denv, "OFF")
	c4.advance(5000)
	local m0, k0 = #c4.calls, #log_lines
	local n = run("Start Sync with the room off", "Start Sync", {}, { { "execution.mode", "video" },
		{ "execution.syncActive", true }, { "execution.video.intensity", "intense" },
		{ "execution.game.intensity", "intense" }, { "execution.music.intensity", "intense" },
		{ "execution.brightness", 200 } }, { { "SYNC_ACTIVE", "1" }, { "SYNC_MODE", "video" }, { "INTENSITY", "intense" },
		{ "BRIGHTNESS", "200" } }, { { "SYNC_ACTIVE", 1 }, { "SYNC_MODE", 3 }, { "INTENSITY", 4 }, { "BRIGHTNESS", 5 } })
	c4.advance(2000)
	check("Start Sync: Last Action said Syncing", said(c4, m0, "^Syncing") ~= nil, fake.last_action(denv))
	local started = S4.puts(T, n, "/execution")
	local start_put, levels_put = started[1] or { body = {} }, started[2] or { body = {} }
	check("Start Sync: {\"syncActive\": true} alone (4.2)", start_put.body.syncActive == true
		and #top_keys(start_put.data) == 1, S4.put_text(T, n))
	local lv = levels_put.body
	check("Start Sync: then the levels in a PUT of their own: video and music Intense, brightness 200 (3.3)",
		#started == 2 and lv.brightness == 200 and type(lv.video) == "table" and lv.video.intensity == "intense"
		and type(lv.music) == "table" and lv.music.intensity == "intense" and lv.game == nil and lv.syncActive == nil
		and lv.mode == nil and #top_keys(levels_put.data) == 3, S4.put_text(T, n))
	eq("Start Sync: Last Action says the levels (4.3)", "Sync set to full for this session: brightness 200 %, intensity "
		.. "Intense (video, music)", S4.said_whole(c4, m0, k0, "Sync set to full") or fake.last_action(denv))
	-- Another start of programming with the room off: nothing left to write
	-- (every mode Intense, brightness 200, 3.3).
	n = run("Set Sync Mode Game", "Set Sync Mode", { Mode = "Game" }, { { "execution.mode", "game" } },
		{ { "SYNC_MODE", "game" } }, { { "SYNC_MODE", 3 } })
	c4.advance(3000)
	local moded = S4.puts(T, n, "/execution")
	check("Set Sync Mode: {\"mode\": \"game\"} alone, and no levels (already full)", #moded == 1
		and moded[1].body.mode == "game" and #top_keys(moded[1].data) == 1, S4.put_text(T, n))
	-- Next Intensity steps down (LD5): Intense, High, Moderate, Subtle, then
	-- Intense again.
	run("Set Intensity Subtle", "Set Intensity", { Intensity = "Subtle" }, { { "execution.game.intensity", "subtle" } },
		{ { "INTENSITY", "subtle" } }, { { "INTENSITY", 4 } })
	run("Next Intensity wraps from Subtle to Intense", "Next Intensity", {}, { { "execution.game.intensity", "intense" } },
		{ { "INTENSITY", "intense" } }, { { "INTENSITY", 4 } })
	run("Next Intensity steps down to High", "Next Intensity", {}, { { "execution.game.intensity", "high" } },
		{ { "INTENSITY", "high" } }, { { "INTENSITY", 4 } })
	run("Set Brightness 150", "Set Brightness", { Brightness = "150" }, { { "execution.brightness", 150 } },
		{ { "BRIGHTNESS", "150" } }, { { "BRIGHTNESS", 5 } })
	run("Adjust Brightness -30", "Adjust Brightness", { Step = "-30" }, { { "execution.brightness", 120 } },
		{ { "BRIGHTNESS", "120" } }, { { "BRIGHTNESS", 5 } })
	run("Adjust Brightness +200 stops at 200", "Adjust Brightness", { Step = "200" }, { { "execution.brightness", 200 } },
		{ { "BRIGHTNESS", "200" } }, { { "BRIGHTNESS", 5 } })

	-- Apply Sync Settings: every field in one PUT, the area from the
	-- command's own list (GetCommandParamList, OS 3.3.0).
	local list = type(denv.GetCommandParamList) == "function" and denv.GetCommandParamList("Apply Sync Settings", "Area")
		or {}
	local office
	for _, item in ipairs(list) do
		local text = type(item) == "table" and (item.text or item.value) or item
		if tostring(text):find("Office", 1, true) then
			office = type(item) == "table" and (item.value or item.text) or item
		end
	end
	check("Apply Sync Settings: its Area list offers the box's areas", office ~= nil, json.encode(list))
	-- A start of programming with the room off again: every level is
	-- Control4's (claimed, 4.2) or full, so no levels PUT joins it.
	n = run("Apply Sync Settings", "Apply Sync Settings", { Mode = "Video", Intensity = "Moderate",
		Brightness = "80 %", Area = office or "Office", Start = "Start" }, { { "execution.mode", "video" },
		{ "execution.video.intensity", "moderate" }, { "execution.brightness", 80 },
		{ "execution.hueTarget", S4.AREA.office } }, { { "SYNC_MODE", "video" }, { "INTENSITY", "moderate" },
		{ "BRIGHTNESS", "80" }, { "ENTERTAINMENT_AREA", "Office" } }, { { "SYNC_MODE", 3 }, { "INTENSITY", 4 },
		{ "BRIGHTNESS", 5 }, { "ENTERTAINMENT_AREA", 7 } })
	c4.advance(2000)
	local puts = S4.puts(T, n, "/execution")
	eq("Apply Sync Settings: one PUT (no levels: claimed or full)", 1, #puts)
	local body = puts[1] and puts[1].body or {}
	check("Apply Sync Settings: the PUT carries mode, the mode's intensity, brightness and area together",
		body.mode == "video" and type(body.video) == "table" and body.video.intensity == "moderate"
		and body.brightness == 80 and body.hueTarget == S4.AREA.office, puts[1] and puts[1].data)
	starts("Apply Sync Settings: Last Action", "Sync settings applied", fake.last_action(denv))
	S4.command(denv, "Apply Sync Settings", { Mode = "Leave", Intensity = "Leave", Brightness = "Leave",
		Area = "Leave", Start = "Leave" })
	c4.advance(2000)
	eq("Apply Sync Settings with every field Leave: nothing to do", "Apply Sync Settings not done: every field is Leave",
		fake.last_action(denv))

	-- Set Entertainment Area back to Living Room TV, from its own list.
	local tv
	for _, item in ipairs(type(denv.GetCommandParamList) == "function"
		and denv.GetCommandParamList("Set Entertainment Area", "Area") or {}) do
		local text = type(item) == "table" and (item.text or item.value) or item
		if tostring(text):find("Living Room TV", 1, true) then
			tv = type(item) == "table" and (item.value or item.text) or item
		end
	end
	run("Set Entertainment Area", "Set Entertainment Area", { Area = tv or "Living Room TV" },
		{ { "execution.hueTarget", S4.AREA.tv } }, { { "ENTERTAINMENT_AREA", "Living Room TV" } },
		{ { "ENTERTAINMENT_AREA", 7 } })

	-- Select HDMI Input: the box switches, the room does not follow.
	local m = #c4.calls
	run("Select HDMI Input HDMI 2", "Select HDMI Input", { Input = "HDMI 2" }, { { "execution.hdmiSource", "input2" } },
		{ { "HDMI_INPUT", "2" }, { "HDMI_INPUT_NAME", "PlayStation" } }, { { "HDMI_INPUT", 6 } })
	check("Select HDMI Input: Last Action says the room does not follow", tostring(fake.last_action(denv))
		:find("does not follow", 1, true) ~= nil, fake.last_action(denv))
	eq("Select HDMI Input: no INPUT_OUTPUT_CHANGED to the AV proxy", 0, notified(c4, m, "INPUT_OUTPUT_CHANGED"))

	-- The box switched outside Control4 (the Hue Sync app picks HDMI 1; its own
	-- CEC switching is kept off since #602): HDMI Input Changed from any
	-- cause. In line with no route (no session) nothing is put back (8.2, R4).
	local e = #c4.events_fired
	local ok, err = pcall(fb.run, box, "set", "execution.hdmiSource " .. q('"input1"'))
	if check("the box switched outside Control4: the fake takes the change", ok, err) then
		S4.until_read(c4, function() return S4.var(c4, "HDMI_INPUT") == "1" end)
		eq("the box switched outside Control4: HDMI_INPUT", "1", S4.var(c4, "HDMI_INPUT"))
		eq("the box switched outside Control4: HDMI Input Changed fired", 1, S4.fired(c4, e, S4.EVENTS.input))
		c4.advance(5000)
		box_is("the box switched outside Control4, no session: left there", box, { { "execution.hdmiSource", "input1" } })
	end

	-- The conditionals (C1.8), against the box now (video, moderate, 80 %, HDMI 1).
	local function cond(name, params)
		return type(denv.TestCondition) == "function" and denv.TestCondition(name, params) == true
	end
	check("Sync Active is True", cond("BOOL_SYNC_ACTIVE", { VALUE = "True" }))
	check("Sync Active is not False", not cond("BOOL_SYNC_ACTIVE", { VALUE = "False" }))
	check("Sync Mode is Video", cond("LIST_SYNC_MODE", { VALUE = "Video", LOGIC = "EQUAL" }))
	check("Sync Mode is not Game", cond("LIST_SYNC_MODE", { VALUE = "Game", LOGIC = "NOT_EQUAL" }))
	check("Intensity is Moderate", cond("LIST_INTENSITY", { VALUE = "Moderate", LOGIC = "EQUAL" }))
	check("Intensity is below High", cond("LIST_INTENSITY", { VALUE = "High", LOGIC = "LESS_THAN" }))
	check("HDMI Input is HDMI 1", cond("LIST_HDMI_INPUT", { VALUE = "HDMI 1", LOGIC = "EQUAL" }))
	check("Brightness is above 50", cond("NUMBER_BRIGHTNESS", { VALUE = "50", LOGIC = "GREATER_THAN" }))
	check("Brightness is not 100", not cond("NUMBER_BRIGHTNESS", { VALUE = "100", LOGIC = "EQUAL" }))
	check("Powered On is True", cond("BOOL_POWERED_ON", { VALUE = "True" }))
	check("Online is True", cond("BOOL_ONLINE", { VALUE = "True" }))

	check("Sync Ready is True", cond("BOOL_SYNC_READY", { VALUE = "True" }))

	-- Power Save is kept for old programming and refused (#602 3.4, AQ2):
	-- nothing is sent, no event fires, Last Action says so.
	n, e = #T.history, #c4.events_fired
	S4.command(denv, "Power Save", {})
	c4.advance(3000)
	eq("Power Save: refused, nothing written", 0, #writes(T, n))
	eq("Power Save: Last Action", "Not done: Living Room Sync Box stays awake; the driver no longer lets it rest in "
		.. "power save (#602)", fake.last_action(denv))
	eq("Power Save: no event", "none", S4.events_text(c4, e))
	box_is("Power Save refused: the box syncs on", box, { { "execution.hdmiActive", true },
		{ "execution.mode", "video" } })
	check("Power Save refused: Powered On is still True", cond("BOOL_POWERED_ON", { VALUE = "True" }))

	-- A sleep outside Control4 (the Hue Sync app's off, AF8): Power Save fires
	-- (honest, 3.4), and Sync Ready falls to False on two reads with Sync Not
	-- Ready after it (5.4); programming's Wake wakes it at once, alone, before
	-- keep-awake's 10 s: Powered On fires, and Sync Ready and Sync Ready's
	-- event follow.
	m, e = #c4.calls, #c4.events_fired
	ok, err = pcall(fb.event, box, "app_power", { state = "off" })
	if check("the Hue Sync app turns the box off: the fake takes the event", ok, err) then
		local down = S4.until_read(c4, function() return S4.var(c4, "SYNC_READY") == "0" end, 9000)
		check("asleep: SYNC_READY 0 within 9 s (settled on two reads)", down, S4.var(c4, "SYNC_READY"))
		eq("asleep: POWER", "powersave", S4.var(c4, "POWER"))
		eq("asleep: Power Save fired once", 1, S4.fired(c4, e, S4.EVENTS.power_save))
		eq("asleep: Sync Not Ready fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_not_ready))
		local fine, why = S4.set_before(c4, m, "SYNC_READY", S4.EVENTS.sync_not_ready)
		check("asleep: SYNC_READY set before Sync Not Ready", fine, why)
		check("asleep: Sync Ready is False", cond("BOOL_SYNC_READY", { VALUE = "False" }))
		n, m, e = #T.history, #c4.calls, #c4.events_fired
		S4.command(denv, "Wake", {})
		local up = S4.until_read(c4, function() return S4.var(c4, "SYNC_READY") == "1" end, 10000)
		check("Wake: SYNC_READY 1 again", up, S4.var(c4, "SYNC_READY"))
		box_is("Wake", box, { { "execution.hdmiActive", true }, { "execution.mode", "passthrough" } })
		eq("Wake: POWER", "on", S4.var(c4, "POWER"))
		eq("Wake: Powered On fired once", 1, S4.fired(c4, e, S4.EVENTS.powered_on))
		eq("Wake: Sync Ready fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_ready))
		fine, why = S4.set_before(c4, m, "SYNC_READY", S4.EVENTS.sync_ready)
		check("Wake: SYNC_READY set before Sync Ready", fine, why)
		local wakes = S4.puts(T, n, "/execution")
		check("Wake: one PUT, {\"hdmiActive\": true} alone", #wakes == 1 and wakes[1].body.hdmiActive == true
			and #top_keys(wakes[1].data) == 1, select(3, put_fields(T, n)))
		check("in passthrough Powered On is True", cond("BOOL_POWERED_ON", { VALUE = "True" }))
	end

	-- Get Ready (#602 5.4) on an awake box in line: nothing to wake, no input
	-- to set (Director sets it at route time); said, nothing written.
	n, e = #T.history, #c4.events_fired
	S4.command(denv, "Get Ready", {})
	c4.advance(3000)
	starts("Get Ready: Last Action", "Getting the sync box ready", fake.last_action(denv))
	eq("Get Ready on an awake box in line: nothing written", 0, #writes(T, n))
	eq("Get Ready: SYNC_READY stays 1", "1", S4.var(c4, "SYNC_READY"))
	eq("Get Ready: no event", "none", S4.events_text(c4, e))

	run("Toggle Sync starts", "Toggle Sync", {}, { { "execution.syncActive", true } }, { { "SYNC_ACTIVE", "1" } },
		{ { "SYNC_ACTIVE", 1 } })
	run("Toggle Sync stops", "Toggle Sync", {}, { { "execution.syncActive", false }, { "execution.mode", "passthrough" } },
		{ { "SYNC_ACTIVE", "0" } }, { { "SYNC_ACTIVE", 2 } })

	-- A bad parameter is refused before anything is sent.
	n = #T.history
	S4.command(denv, "Set Brightness", { Brightness = "250" })
	c4.advance(2000)
	eq("Set Brightness 250: nothing written", 0, #writes(T, n))
	check("Set Brightness 250: Last Action says why", tostring(fake.last_action(denv)):find("not done", 1, true) ~= nil,
		fake.last_action(denv))

	-- Offline after 5 minutes of silence, then Online (C1.7 ids 12 and 11,
	-- ONLINE set first).
	m, e = #c4.calls, #c4.events_fired
	fb.fault(box, "silence")
	local offline = until_(c4, function() return S4.var(c4, "ONLINE") == "0" end, 9 * MINUTE, 5000)
	check("silence: ONLINE 0 after the 5-minute rule", offline, P(denv, "Online"))
	eq("silence: Offline fired once", 1, S4.fired(c4, e, S4.EVENTS.offline))
	local fine, why = S4.set_before(c4, m, "ONLINE", S4.EVENTS.offline)
	check("silence: ONLINE set before Offline", fine, why)
	check("Online is False while offline", cond("BOOL_ONLINE", { VALUE = "False" }))
	m, e = #c4.calls, #c4.events_fired
	fb.clear(box, "silence")
	local back = until_(c4, function() return S4.var(c4, "ONLINE") == "1" end, 2 * MINUTE, 5000)
	check("back: ONLINE 1", back, P(denv, "Online"))
	eq("back: Online fired once", 1, S4.fired(c4, e, S4.EVENTS.online))
	fine, why = S4.set_before(c4, m, "ONLINE", S4.EVENTS.online)
	check("back: ONLINE set before Online", fine, why)

	-- A Director restart: the variables kept, no event for a value that did
	-- not change (design 5.5).
	local before = {}
	for _, name in ipairs(S4.VARIABLES) do
		before[name] = S4.var(c4, name)
	end
	n = #T.history
	denv, c4 = S4.restart(T, denv, c4, { })
	S4.until_read(c4, function() return P(denv, "Online") == "Online" end, 30000)
	c4.advance(15000)
	eq("after a restart: no event fires for values that did not change", "none", S4.events_text(c4, 0))
	for _, name in ipairs(S4.VARIABLES) do
		eq("after a restart: " .. name .. " as before", before[name], S4.var(c4, name))
	end
	eq("after a restart: nothing written", 0, #writes(T, n) + #select(2, writes(T, n)))
	token_kept(denv, c4, "programming")
	T:close()
end)

-- The four UI Buttons (design 5.6; C1.1): Hue Sync toggles and its icon
-- follows, Sync Brighter and Sync Dimmer step 10 points (quick presses add
-- up), Sync Intensity steps and its icon shows the level; every icon state
-- the driver sends is one driver.xml declares and make_icons.py drew.
suite("buttons", function()
	local box = CFG.routing.buttons
	if not box then
		return skip("buttons", "E2E_ROUTING has no buttons box")
	end
	local T, denv, c4 = S4.start(box, "buttons", { clock = S4.at(12, 0) })
	if not T then
		return
	end
	local xml = assert(io.open("src/hue_syncbox/driver.xml")):read("*a")
	local function declared(binding, id)
		local block = xml:match('<navigator_display_option proxybindingid="' .. binding
			.. '">(.-)</navigator_display_option>')
		if not block then
			return false, "no navigator_display_option for " .. binding
		end
		if not block:find('<state id="' .. id .. '">', 1, true) then
			return false, "no state " .. id
		end
		for _, size in ipairs({ 300, 90, 70 }) do
			local path = S4.ICONS_DIR .. id .. "_" .. size .. ".png"
			local f = io.open(path, "rb")
			if not f then
				return false, path .. " missing"
			end
			f:close()
			if not block:find("controller://driver/hue_syncbox/icons/" .. id .. "_" .. size .. ".png", 1, true) then
				return false, "the state does not name " .. path
			end
		end
		return true
	end
	-- At start (late init, then the first reads) the icons show the box.
	S4.until_read(c4, function() return S4.last_icon(c4, 0, S4.BUTTONS.intensity) ~= nil end)
	eq("Hue Sync's icon: on (the box syncs)", "sync_on", S4.last_icon(c4, 0, S4.BUTTONS.hue_sync))
	eq("Sync Intensity's icon: high", "intensity_high", S4.last_icon(c4, 0, S4.BUTTONS.intensity))
	local first = S4.icons(c4, 0, S4.BUTTONS.hue_sync)[1] or {}
	check("ICON_CHANGED carries an icon_description", type(first.icon_description) == "string"
		and first.icon_description ~= "", json.encode(first))
	for _, id in ipairs({ "sync_on", "sync_off" }) do
		local ok, why = declared(5002, id)
		check("Hue Sync's state " .. id .. " is declared with its three icons", ok, why)
	end
	for _, level in ipairs({ "subtle", "moderate", "high", "intense" }) do
		local ok, why = declared(5005, "intensity_" .. level)
		check("Sync Intensity's state intensity_" .. level .. " is declared with its three icons", ok, why)
	end

	-- Hue Sync: off, then on again; the icon follows the reads. In line Hue
	-- Sync off and on is no off edge (docs/syncbox-levels-design.md 3.4), and
	-- the session's levels were spent at the pairing's first reads, which
	-- showed the box syncing (3.7): the box keeps High and 100 % (LC8).
	local m = #c4.calls
	S4.press(denv, S4.BUTTONS.hue_sync)
	S4.until_read(c4, function() return S4.last_icon(c4, m, S4.BUTTONS.hue_sync) == "sync_off" end)
	box_is("Hue Sync pressed while syncing", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })
	eq("Hue Sync pressed while syncing: icon sync_off", "sync_off", S4.last_icon(c4, m, S4.BUTTONS.hue_sync))
	m = #c4.calls
	S4.press(denv, S4.BUTTONS.hue_sync)
	S4.until_read(c4, function() return S4.last_icon(c4, m, S4.BUTTONS.hue_sync) == "sync_on" end)
	c4.advance(3000)
	box_is("Hue Sync pressed again: the box keeps its own levels", box, { { "execution.mode", "video" },
		{ "execution.syncActive", true }, { "execution.video.intensity", "high" }, { "execution.brightness", 100 } })
	eq("Hue Sync pressed again: icon sync_on", "sync_on", S4.last_icon(c4, m, S4.BUTTONS.hue_sync))

	-- Room Off, then Room On to the Apple TV (in line: Director's OFF, then ON
	-- and SET_INPUT): the session's levels, brightness 200 and Intense (3.2,
	-- 3.3); Sync Intensity's icon follows the read.
	director(denv, "OFF")
	S4.until_read(c4, function() return S4.var(c4, "SYNC_ACTIVE") == "0" end)
	m = #c4.calls
	director(denv, "ON")
	director(denv, "SET_INPUT", video_input(1))
	S4.until_read(c4, function()
		return S4.last_icon(c4, m, S4.BUTTONS.intensity) == "intensity_intense" and S4.var(c4, "BRIGHTNESS") == "200"
	end)
	box_is("Room On", box, { { "execution.syncActive", true }, { "execution.video.intensity", "intense" },
		{ "execution.brightness", 200 } })
	eq("Room On: Sync Intensity's icon", "intensity_intense", S4.last_icon(c4, m, S4.BUTTONS.intensity))
	eq("Room On: Hue Sync's icon", "sync_on", S4.last_icon(c4, m, S4.BUTTONS.hue_sync))

	-- Sync Brighter at the session's 200 stays at 200 (Adjust Brightness
	-- clamps, 4.2, LC14).
	local n = #T.history
	S4.press(denv, S4.BUTTONS.brighter)
	c4.advance(5000)
	box_is("Sync Brighter at 200", box, { { "execution.brightness", 200 } })
	eq("Sync Brighter at 200: BRIGHTNESS", "200", S4.var(c4, "BRIGHTNESS"))
	local other = 0
	for _, p in ipairs(S4.puts_answered(T, c4, n, "/execution")) do
		if (p.body.brightness ~= nil and p.body.brightness ~= 200) or p.body.incrementBrightness ~= nil then
			other = other + 1
		end
	end
	eq("Sync Brighter at 200: no PUT asks for another brightness", 0, other)

	-- Sync Dimmer and Sync Brighter: 10 points a press.
	S4.press(denv, S4.BUTTONS.dimmer)
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.brightness") == 190 end)
	box_is("Sync Dimmer", box, { { "execution.brightness", 190 } })
	S4.press(denv, S4.BUTTONS.brighter)
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.brightness") == 200 end)
	box_is("Sync Brighter", box, { { "execution.brightness", 200 } })
	-- Three quick presses add up, in few PUTs, never as the box's increment.
	n = #T.history
	S4.press(denv, S4.BUTTONS.dimmer)
	S4.press(denv, S4.BUTTONS.dimmer)
	S4.press(denv, S4.BUTTONS.dimmer)
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.brightness") == 170 end)
	box_is("three quick presses of Sync Dimmer", box, { { "execution.brightness", 170 } })
	local puts = S4.puts_answered(T, c4, n, "/execution")
	local increments = 0
	for _, p in ipairs(puts) do
		increments = increments + (p.body.incrementBrightness ~= nil and 1 or 0)
	end
	check("three quick presses: at most three PUTs", #puts >= 1 and #puts <= 3, #puts .. " PUTs")
	eq("three quick presses: no incrementBrightness (a resend must change nothing more, SB57)", 0, increments)
	-- At the top, Sync Brighter stops at 200.
	S4.command(denv, "Set Brightness", { Brightness = "195" })
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.brightness") == 195 end)
	S4.press(denv, S4.BUTTONS.brighter)
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.brightness") == 200 end)
	box_is("Sync Brighter at 195 stops at 200", box, { { "execution.brightness", 200 } })

	-- Sync Intensity steps down (LD5) from the session's Intense: High,
	-- Moderate, Subtle, then Intense again, and High; the icon follows.
	for _, step_ in ipairs({ { "high", "intensity_high" }, { "moderate", "intensity_moderate" },
		{ "subtle", "intensity_subtle" }, { "intense", "intensity_intense" }, { "high", "intensity_high" } }) do
		m = #c4.calls
		S4.press(denv, S4.BUTTONS.intensity)
		S4.until_read(c4, function() return S4.last_icon(c4, m, S4.BUTTONS.intensity) == step_[2] end)
		box_is("Sync Intensity to " .. step_[1], box, { { "execution.video.intensity", step_[1] } })
		eq("Sync Intensity to " .. step_[1] .. ": its icon", step_[2], S4.last_icon(c4, m, S4.BUTTONS.intensity))
	end

	-- Pressed while the box does not sync: the change is what the next sync
	-- starts with; a start within the session sends no levels again (3.5).
	S4.press(denv, S4.BUTTONS.hue_sync)
	S4.until_read(c4, function() return S4.var(c4, "SYNC_ACTIVE") == "0" end)
	S4.press(denv, S4.BUTTONS.dimmer)
	S4.until_read(c4, function() return S4.var(c4, "BRIGHTNESS") == "190" end)
	box_is("Sync Dimmer while not syncing", box, { { "execution.mode", "passthrough" }, { "execution.brightness", 190 } })
	n = #T.history
	S4.press(denv, S4.BUTTONS.hue_sync)
	S4.until_read(c4, function() return S4.var(c4, "SYNC_ACTIVE") == "1" end)
	c4.advance(3000)
	box_is("then Hue Sync: the levels the buttons set stay", box, { { "execution.syncActive", true },
		{ "execution.video.intensity", "high" }, { "execution.brightness", 190 } })
	local again = S4.puts(T, n, "/execution")
	check("then Hue Sync: one PUT, the start alone", #again == 1 and again[1].body.syncActive == true
		and #top_keys(again[1].data) == 1, S4.put_text(T, n))

	-- A SELECT on a binding that is no button, and another proxy command on a
	-- button, write nothing (#483 D-7).
	n = #T.history
	denv.ReceivedFromProxy(5001, "SELECT", {})
	denv.ReceivedFromProxy(5006, "SELECT", {})
	denv.ReceivedFromProxy(5003, "ON", {})
	c4.advance(3000)
	eq("SELECT on 5001 or 5006, ON on 5003: nothing written", 0, #writes(T, n))

	-- A restart: the icons sent again at late init from the kept state.
	local _
	_, c4 = S4.restart(T, denv, c4)
	S4.until_read(c4, function() return S4.last_icon(c4, 0, S4.BUTTONS.intensity) ~= nil end, 30000)
	eq("after a restart: Hue Sync's icon", "sync_on", S4.last_icon(c4, 0, S4.BUTTONS.hue_sync))
	eq("after a restart: Sync Intensity's icon", "intensity_high", S4.last_icon(c4, 0, S4.BUTTONS.intensity))
	T:close()
end)

-- The levels (#603, docs/syncbox-levels-design.md), in line: when the room
-- turns on and Control4's start lands, the box gets full brightness (200)
-- and the most intense setting in video, game and music, once, in a PUT of
-- its own after the start (3.2, 3.3; LC1); a change made on the box (the Hue
-- app) then holds for the session, through a source change, a mode change,
-- an HDMI resync the Resume Guard resumes and a Director restart (3.5; LC5
-- to LC7, LC10, LC21); Room Off and on writes full again, leaving out what
-- the box already has at full (3.4, LC17, LC27); a brightness Control4
-- programming set with the room off is kept, across a restart too (3.1, 4.2,
-- LC12). tools/e2e_syncbox.sh runs this group's fake at
-- RESYNC_FAKE_TIME_SCALE: the box's clock moves only by LV.tick's "advance"
-- events, so the resync's 3 s are 3 s of the driver's clock.

local LV = {}

-- What the session's write leaves on the box (3.3).
LV.FULL = { { "execution.brightness", 200 }, { "execution.video.intensity", "intense" },
	{ "execution.game.intensity", "intense" }, { "execution.music.intensity", "intense" } }

-- The box's clock and the driver's on by `ms`, in steps (1 s): the box
-- first, then the driver, whose reads and timers then see it (RG.tick's
-- way, further down).
function LV.tick(c4, box, ms, every)
	every = every or 1000
	local left = ms
	while left > 0 do
		local d = math.min(every, left)
		fb.event(box, "advance", { ms = d })
		c4.advance(d)
		left = left - d
	end
end

-- Tick until pred() holds (true) or max_ms has passed (false).
function LV.until_(c4, box, pred, max_ms, every)
	every = every or 1000
	local waited = 0
	while not pred() do
		if waited >= max_ms then
			return false
		end
		LV.tick(c4, box, every, every)
		waited = waited + every
	end
	return true
end

-- Whether a state document shows every { dotted path, value } of `want`.
function LV.shows(doc, want)
	for _, w in ipairs(want) do
		if lookup_path(doc, w[1]) ~= w[2] then
			return false
		end
	end
	return true
end

-- Whether a PUT body carries a level: brightness, a bare intensity or a
-- mode object.
function LV.is_levels(b)
	return b.brightness ~= nil or b.intensity ~= nil or type(b.video) == "table" or type(b.game) == "table"
		or type(b.music) == "table"
end

-- The PUT /execution after the n-th transfer that carry a level.
function LV.puts(T, n)
	local out = {}
	for _, p in ipairs(S4.puts(T, n, "/execution")) do
		if LV.is_levels(p.body) then
			out[#out + 1] = p
		end
	end
	return out
end

-- Why a levels PUT is not the session's write of exactly the mode objects
-- `modes` (a list), each {"intensity": "intense"} alone, and, with
-- `brightness`, brightness 200, else nil (3.3: no mode, no syncActive,
-- nothing else).
function LV.wrong_body(p, modes, brightness)
	local want = {}
	for _, mode in ipairs(modes) do
		want[mode] = true
	end
	want.brightness = brightness or nil
	for _, k in ipairs(top_keys(p.data)) do
		if not want[k] then
			return "the field " .. k
		end
		want[k] = nil
	end
	local missing = next(want)
	if missing then
		return "no " .. missing
	end
	for _, mode in ipairs(modes) do
		local o, count = p.body[mode], 0
		for _ in pairs(type(o) == "table" and o or {}) do
			count = count + 1
		end
		if type(o) ~= "table" or o.intensity ~= "intense" or count ~= 1 then
			return mode .. " is not {\"intensity\": \"intense\"} alone"
		end
	end
	if brightness and p.body.brightness ~= 200 then
		return "brightness " .. tostring(p.body.brightness)
	end
	return nil
end

-- Room Off in line (Director's OFF: the off edge, 3.4), ticked until the box
-- has stopped syncing and a little more.
function LV.room_off(c4, box, denv)
	director(denv, "OFF")
	LV.until_(c4, box, function() return lookup_path(fb.state(box), "execution.syncActive") == false end, 15000)
	LV.tick(c4, box, 3000)
end

-- Room On to the Apple TV on HDMI 1, as Director sends it in line (ON, then
-- SET_INPUT), ticked until the box shows `want` (default LV.FULL), then a
-- little more; whether it did.
function LV.room_on(c4, box, denv, want)
	director(denv, "ON")
	director(denv, "SET_INPUT", video_input(1))
	local ok = LV.until_(c4, box, function() return LV.shows(fb.state(box), want or LV.FULL) end, 30000)
	LV.tick(c4, box, 3000)
	return ok
end

-- A Director restart, ticked until the box answers and the first reads are
-- done (3.7: nothing of the levels is written then).
function LV.restart(T, denv, c4, box)
	denv, c4 = S4.restart(T, denv, c4)
	LV.until_(c4, box, function() return P(denv, "Online") == "Online" end, 30000)
	LV.tick(c4, box, 15000)
	return denv, c4
end

suite("levels", function()
	local box = CFG.routing.levels
	if not box then
		return skip("levels", "E2E_ROUTING has no levels box")
	end
	local T, denv, c4 = S4.start(box, "levels", { clock = S4.at(12, 0) })
	if not T then
		return
	end
	local first = #T.history

	-- The pairing's first reads show the box syncing: a session may run, so
	-- the record is spent and nothing is written (3.7, LC21, LC23).
	LV.tick(c4, box, 15000)
	eq("at pairing, the box syncing: no level written (3.7)", 0, #LV.puts(T, 0))
	box_is("at pairing: the box keeps its own levels", box, { { "execution.brightness", 100 },
		{ "execution.video.intensity", "high" } })

	-- Room Off writes no level (the off edge only arms the record, 3.4). With
	-- the room off the Hue app sets its own: brightness 50, video Subtle, game
	-- Moderate, music Subtle (LM5 step 1).
	local n = #T.history
	LV.room_off(c4, box, denv)
	eq("Room Off: no level written", 0, #LV.puts(T, n))
	for _, set in ipairs({ { "execution.brightness", "50" }, { "execution.video.intensity", '"subtle"' },
		{ "execution.game.intensity", '"moderate"' }, { "execution.music.intensity", '"subtle"' } }) do
		fb.run(box, "set", set[1] .. " " .. q(set[2]))
	end
	local seen = LV.until_(c4, box, function() return S4.var(c4, "BRIGHTNESS") == "50" end, 70000, 5000)
	check("the Hue app's levels with the room off: read (BRIGHTNESS 50)", seen, S4.var(c4, "BRIGHTNESS"))

	-- Room On to the Apple TV: the start alone, then, at the read that shows it
	-- land, one PUT with the three mode objects and brightness 200 (3.2, 3.3,
	-- LC1); the variables and their events follow the read (4.3).
	n = #T.history
	local m, e, k = #c4.calls, #c4.events_fired, #log_lines
	local full = LV.room_on(c4, box, denv)
	check("Room On: brightness 200 and Intense in video, game and music", full, S4.put_text(T, n))
	box_is("Room On", box, { { "execution.mode", "video" }, { "execution.syncActive", true },
		{ "execution.brightness", 200 }, { "execution.video.intensity", "intense" },
		{ "execution.game.intensity", "intense" }, { "execution.music.intensity", "intense" } })
	local levels = LV.puts(T, n)
	eq("Room On: one levels PUT", 1, #levels)
	local wrong = levels[1] and LV.wrong_body(levels[1], { "video", "game", "music" }, true)
	check("Room On: it carries the three mode objects at Intense and brightness 200, nothing else (3.3)",
		levels[1] ~= nil and wrong == nil, tostring(wrong) .. ": " .. S4.put_text(T, n))
	local start_at, levels_at
	for i, p in ipairs(S4.puts(T, n, "/execution")) do
		if p.body.syncActive == true or SYNC_MODES[p.body.mode] then
			start_at = start_at or i
		end
		if LV.is_levels(p.body) then
			levels_at = levels_at or i
		end
	end
	check("Room On: the start goes first, with no level in it, then the levels (3.2)", start_at ~= nil
		and levels_at ~= nil and start_at < levels_at, S4.put_text(T, n))
	eq("Room On: INTENSITY", "intense", S4.var(c4, "INTENSITY"))
	eq("Room On: BRIGHTNESS", "200", S4.var(c4, "BRIGHTNESS"))
	eq("Room On: Intensity Changed fired once", 1, S4.fired(c4, e, S4.EVENTS.intensity))
	eq("Room On: Brightness Changed fired once", 1, S4.fired(c4, e, S4.EVENTS.brightness))
	local fine, why = S4.set_before(c4, m, "INTENSITY", S4.EVENTS.intensity)
	check("Room On: INTENSITY set before Intensity Changed (C1.9)", fine, why)
	fine, why = S4.set_before(c4, m, "BRIGHTNESS", S4.EVENTS.brightness)
	check("Room On: BRIGHTNESS set before Brightness Changed (C1.9)", fine, why)
	eq("Room On: Last Action (4.3)", "Sync set to full for this session: brightness 200 %, intensity Intense (video, "
		.. "game, music)", S4.said_whole(c4, m, k, "Sync set to full") or fake.last_action(denv))
	starts("Room On: the Sync row", "Video, intense, brightness 200 %", P(denv, "Sync"))

	-- The Hue app in the session: brightness 150 and video High. Nothing is
	-- written back (3.5, LC10).
	fb.run(box, "set", "execution.brightness 150")
	fb.run(box, "set", "execution.video.intensity " .. q('"high"'))
	seen = LV.until_(c4, box, function()
		return S4.var(c4, "BRIGHTNESS") == "150" and S4.var(c4, "INTENSITY") == "high"
	end, 20000)
	check("the Hue app's change in the session: read", seen, tostring(S4.var(c4, "BRIGHTNESS")) .. ", "
		.. tostring(S4.var(c4, "INTENSITY")))
	n = #T.history

	-- A source change (the PlayStation on HDMI 2: a game sync) and back to the
	-- Apple TV: the box keeps the Hue app's brightness and video intensity,
	-- and the session's Intense for game (LC5, LC6).
	m = #c4.calls
	director(denv, "SET_INPUT", video_input(2))
	LV.until_(c4, box, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1001) > 0 end, 20000)
	LV.tick(c4, box, 5000)
	box_is("HDMI 2", box, { { "execution.hdmiSource", "input2" }, { "execution.mode", "game" },
		{ "execution.brightness", 150 }, { "execution.game.intensity", "intense" },
		{ "execution.video.intensity", "high" } })
	eq("HDMI 2: INTENSITY, game's", "intense", S4.var(c4, "INTENSITY"))
	m = #c4.calls
	director(denv, "SET_INPUT", video_input(1))
	LV.until_(c4, box, function() return notified(c4, m, "INPUT_OUTPUT_CHANGED", 1000) > 0 end, 20000)
	LV.tick(c4, box, 5000)
	box_is("back on HDMI 1", box, { { "execution.hdmiSource", "input1" }, { "execution.mode", "video" },
		{ "execution.brightness", 150 }, { "execution.video.intensity", "high" } })
	eq("source and mode changes: no level written", 0, #LV.puts(T, n))

	-- An HDMI resync (SDR to Dolby Vision, 3 s): the Resume Guard resumes the
	-- sync with its own {mode, syncActive}, which is no trigger; the box keeps
	-- the Hue app's levels (LC7).
	n, e = #T.history, #c4.events_fired
	fb.event(box, "resync", { input = 1, down_ms = 3000, specs = "3840 x 2160 @ 24000 - Dolby Vision" })
	local resumed = LV.until_(c4, box, function() return S4.fired(c4, e, S4.EVENTS.resumed) > 0 end, 30000)
	LV.tick(c4, box, 5000)
	check("a resync: the Resume Guard resumes the sync (Sync Resumed fired)", resumed, S4.events_text(c4, e))
	box_is("a resync", box, { { "execution.syncActive", true }, { "execution.mode", "video" },
		{ "execution.brightness", 150 }, { "execution.video.intensity", "high" } })
	local after = S4.puts(T, n, "/execution")
	check("a resync: one PUT, the guard's resume, with no level", #after == 1 and after[1].body.syncActive == true
		and not LV.is_levels(after[1].body), S4.put_text(T, n))

	-- A Director restart in the session: nothing written at start; the record
	-- stays spent (3.7, LC21).
	n = #T.history
	denv, c4 = LV.restart(T, denv, c4, box)
	eq("a restart in the session: no level written", 0, #LV.puts(T, n))
	box_is("a restart in the session", box, { { "execution.brightness", 150 }, { "execution.video.intensity", "high" } })

	-- Room Off, then Room On: full again, leaving out what the box already has
	-- at full (game and music Intense since the first session, 3.3).
	LV.room_off(c4, box, denv)
	n, m, k = #T.history, #c4.calls, #log_lines
	full = LV.room_on(c4, box, denv)
	check("Room Off, then On: full again", full, S4.put_text(T, n))
	levels = LV.puts(T, n)
	eq("Room Off, then On: one levels PUT", 1, #levels)
	wrong = levels[1] and LV.wrong_body(levels[1], { "video" }, true)
	check("Room Off, then On: video Intense and brightness 200 only (game and music already Intense, 3.3)",
		levels[1] ~= nil and wrong == nil, tostring(wrong) .. ": " .. S4.put_text(T, n))
	eq("Room Off, then On: Last Action", "Sync set to full for this session: brightness 200 %, intensity Intense "
		.. "(video)", S4.said_whole(c4, m, k, "Sync set to full") or fake.last_action(denv))

	-- With the room off, the Hue app sets video Moderate and programming sets
	-- the brightness (a dealer's schedule, LC12), and Director restarts. At
	-- Room On Control4's brightness is kept (its claim persists with the
	-- record, 3.1, 4.2) and only video goes to Intense.
	LV.room_off(c4, box, denv)
	fb.run(box, "set", "execution.video.intensity " .. q('"moderate"'))
	S4.command(denv, "Set Brightness", { Brightness = "120" })
	seen = LV.until_(c4, box, function()
		return S4.var(c4, "BRIGHTNESS") == "120" and S4.var(c4, "INTENSITY") == "moderate"
	end, 70000)
	check("with the room off, Set Brightness 120 and the Hue app's Moderate: read", seen,
		tostring(S4.var(c4, "BRIGHTNESS")) .. ", " .. tostring(S4.var(c4, "INTENSITY")))
	denv, c4 = LV.restart(T, denv, c4, box)
	n, m, k = #T.history, #c4.calls, #log_lines
	full = LV.room_on(c4, box, denv, { { "execution.brightness", 120 }, { "execution.video.intensity", "intense" } })
	check("a claim, a restart, then Room On: video Intense, the brightness kept", full, S4.put_text(T, n))
	box_is("a claim, a restart, then Room On", box, { { "execution.syncActive", true }, { "execution.brightness", 120 },
		{ "execution.video.intensity", "intense" }, { "execution.game.intensity", "intense" },
		{ "execution.music.intensity", "intense" } })
	levels = LV.puts(T, n)
	eq("a claim, a restart, then Room On: one levels PUT", 1, #levels)
	wrong = levels[1] and LV.wrong_body(levels[1], { "video" }, false)
	check("a claim, a restart, then Room On: video Intense only, no brightness (4.2)", levels[1] ~= nil
		and wrong == nil, tostring(wrong) .. ": " .. S4.put_text(T, n))
	eq("a claim, a restart, then Room On: Last Action says Control4's brightness was kept (4.3)", "Sync set to full "
		.. "for this session: intensity Intense (video); kept Control4's brightness",
		S4.said_whole(c4, m, k, "Sync set to full") or fake.last_action(denv))

	only_execution("levels", T, first)
	token_kept(denv, c4, "levels")
	T:close()
end)

-- The box's own automations and Sync Box Settings (#602, docs/syncbox-awake-
-- design.md 4.9, 4.10; AC1, AC65, AC67, AC68): the driver turns the box's own
-- power-save triggers, input switching and auto-sync off by itself at the
-- first reads, in one PUT /behavior with exactly what was on, and keeps them
-- off (a setting the Hue Sync app turns back on is written 0 again at the
-- next read); "Let Control4 choose inputs" and its Restore are gone; the
-- wiring keeps its click; Forget Pairing puts the box's own values back
-- before the registration goes, and deleting the device sends them back once,
-- even with a read in flight.
suite("offers", function()
	local box = CFG.routing.offers
	if not box then
		return skip("offers", "E2E_ROUTING has no offers box")
	end
	local T, denv, c4 = S4.start(box, "offers", { clock = S4.at(12, 0) })
	if not T then
		return
	end
	local first = #T.history
	-- The first write: after two reads at least 10 s apart (4.7), one PUT
	-- with every key of 4.9's table the read shows not 0, at 0.
	S4.until_read(c4, function() return #S4.puts(T, 0, "/behavior") > 0 end, 30000)
	c4.advance(3000)
	local puts = S4.puts(T, 0, "/behavior")
	eq("the box's own automations: one PUT /behavior by itself", 1, #puts)
	local body = puts[1] and puts[1].body or {}
	check("the box's own automations: only what was on, turned off", body.cecPowersave == 0
		and body.inactivePowersave == 0 and type(body.input1) == "table" and body.input1.cecInputSwitch == 0
		and body.input1.linkAutoSync == 0 and type(body.input2) == "table" and body.input2.cecInputSwitch == 0
		and body.input3 == nil and body.arcBypassMode == nil and body.soloMode == nil and body.usbPowersave == nil
		and body.hpdInputSwitch == nil, puts[1] and puts[1].data)
	box_is("the box's own automations", box, { { "behavior.cecPowersave", 0 }, { "behavior.input1.cecInputSwitch", 0 },
		{ "behavior.input1.linkAutoSync", 0 }, { "behavior.input2.cecInputSwitch", 0 }, { "behavior.inactivePowersave", 0 },
		{ "behavior.arcBypassMode", 0 }, { "behavior.soloMode", 0 }, { "execution.mode", "video" } })
	local turned = log_holds("Turned off Living Room Sync Box's own automations so Control4 decides: ")
	check("the box's own automations: Last Action names what was turned off", said(c4, 0, "^Turned off Living Room")
		~= nil and turned ~= nil and turned:find("idle power save (20 min), CEC power save, auto-sync on HDMI 1, CEC "
		.. "switching on HDMI 1 and 2 (#602)", 1, true) ~= nil, turned or fake.last_action(denv))
	eq("the Input Switching row", "Kept off by Control4", P(denv, "Input Switching"))
	check("no Attention for the box's input switching", tostring(P(denv, "Status")):find("Attention", 1, true) == nil,
		P(denv, "Status"))
	local list = type(denv.SyncBoxSettingsList) == "function" and denv.SyncBoxSettingsList() or {}
	local gone = true
	for _, item in ipairs(list) do
		if tostring(item.text):find("^Let Control4 choose inputs") or tostring(item.text):find("^Restore the box's "
			.. "input switching") then
			gone = false
		end
	end
	check("Sync Box Settings no longer lists Let Control4 choose inputs and its Restore", gone, json.encode(list))
	c4.advance(2 * MINUTE)
	eq("kept off: nothing more written while nothing comes back on", 1, #S4.puts(T, 0, "/behavior"))
	local ok, err = pcall(fb.event, box, "cec_active_source", { input = 2 })
	if check("a source's CEC Active Source afterwards: the fake takes the event", ok, err) then
		c4.advance(6000)
		box_is("the box no longer switches by itself", box, { { "execution.hdmiSource", "input1" } })
	end

	-- The Hue Sync app turns input 2's CEC switching back on (AC65): written 0
	-- again at the next read, only that key, and said.
	local n, m = #T.history, #c4.calls
	ok, err = pcall(fb.event, box, "app_behavior", { body = '{"input2": {"cecInputSwitch": 1}}' })
	if check("the Hue Sync app turns a setting back on: the fake takes the event", ok, err) then
		S4.until_read(c4, function() return #S4.puts(T, n, "/behavior") > 0 end, 70000)
		c4.advance(3000)
		puts = S4.puts(T, n, "/behavior")
		body = puts[1] and puts[1].body or {}
		check("a setting back on: one PUT /behavior with only that key at 0", #puts == 1 and type(body.input2) == "table"
			and body.input2.cecInputSwitch == 0 and body.input1 == nil and body.cecPowersave == nil
			and body.inactivePowersave == nil, puts[1] and puts[1].data)
		box_is("a setting back on: off again", box, { { "behavior.input2.cecInputSwitch", 0 } })
		starts("a setting back on: Last Action", "Turned Living Room Sync Box's CEC switching on HDMI 2 off again",
			said(c4, m, "^Turned Living Room") or fake.last_action(denv))
	end
	local first_rec = c4.persist.syncbox_box_own
	check("the record of the box's own values is kept (written once, never replaced)", first_rec ~= nil)

	-- The wiring (design 5.8; offers.lua's wiring choices): Behind a receiver
	-- by a click, only the key that differs, Last Action saying how the
	-- connections must match; Restore the box's wiring puts it back; the
	-- input switching (kept off by the driver, #602) untouched by either.
	local function pick(prefix)
		for _, item in ipairs(type(denv.SyncBoxSettingsList) == "function" and denv.SyncBoxSettingsList() or {}) do
			if tostring(item.text):find(prefix, 1, true) == 1 then
				return item.value, item.text
			end
		end
		return nil
	end
	local behind, behind_text = pick("Set the box to Behind a receiver")
	eq("Sync Box Settings offers Behind a receiver, with its flags", "Set the box to Behind a receiver (ARC bypass on, "
		.. "solo mode off)", behind_text)
	check("Sync Box Settings does not offer the wiring the box is in", pick("Set the box to In line") == nil)
	n, m = #T.history, #c4.calls
	action(denv, "Sync Box Settings", { What = behind or "" })
	S4.until_read(c4, function() return P(denv, "Wiring") == require("syncbox.state").WIRING_TEXTS.behind_receiver end)
	puts = S4.puts(T, n, "/behavior")
	check("Behind a receiver: one PUT /behavior with arcBypassMode 1 only", #puts == 1 and puts[1].body.arcBypassMode == 1
		and next(puts[1].body, next(puts[1].body)) == nil, puts[1] and puts[1].data)
	box_is("Behind a receiver", box, { { "behavior.arcBypassMode", 1 }, { "behavior.soloMode", 0 },
		{ "behavior.input1.cecInputSwitch", 0 } })
	-- The text continues on Last Action (2) and on: the whole of it is in the
	-- driver's log line.
	local whole
	for _, line in ipairs(log_lines) do
		if line:find("Sent: the box is now Behind a receiver", 1, true) then
			whole = line
		end
	end
	check("Behind a receiver: Last Action says so", said(c4, m, "^Sent: the box is now Behind a receiver") ~= nil,
		fake.last_action(denv))
	check("Behind a receiver: and how the connections must match", whole ~= nil and whole:find("connect the "
		.. "receiver's HDMI output to the box's HDMI 1 and the box's HDMI Out to the TV", 1, true) ~= nil, whole)
	check("Restore the box's wiring is offered", pick("Restore the box's wiring") ~= nil)
	n, m = #T.history, #c4.calls
	action(denv, "Sync Box Settings", { What = pick("Restore the box's wiring") or "" })
	S4.until_read(c4, function() return P(denv, "Wiring") == require("syncbox.state").WIRING_TEXTS.in_line end)
	box_is("Restore the box's wiring", box, { { "behavior.arcBypassMode", 0 }, { "behavior.soloMode", 0 },
		{ "behavior.input1.cecInputSwitch", 0 } })
	check("Restore the box's wiring: Last Action", said(c4, m, "^Restored the box's wiring") ~= nil,
		fake.last_action(denv))
	eq("Restore the box's wiring: one PUT /behavior", 1, #S4.puts(T, n, "/behavior"))

	local other = S4.other_writes(T, first, { ["/api/v1/execution"] = true, ["/api/v1/behavior"] = true })
	check("offers: no write but PUT /behavior and /execution", #other == 0, table.concat(other, ", "))

	-- Forget Pairing (AC68): the box's own values go back first, exactly the
	-- record made at the first reads (the Hue Sync app's later "on" was
	-- never recorded), then the registration is deleted.
	forget_and_check(denv, c4, T, box, "Forget Pairing", HSB2_OWN)
	eq("Forget Pairing: the record of the box's own values is gone", nil, c4.persist.syncbox_box_own)

	-- Paired again: the values recorded anew and turned off again. Then the
	-- device is deleted in Composer while a read is in flight (AC67, AC95;
	-- AM27 against the fake): OnDriverRemovedFromProject sends the recorded
	-- values back once, a final request that cancels the read and starts at
	-- once, and OnDriverDestroyed does not cancel it.
	if pair(denv, c4, box, CFG.address, T, "paired again") then
		n = #T.history
		S4.until_read(c4, function() return #S4.puts(T, n, "/behavior") > 0 end, 30000)
		c4.advance(3000)
		box_is("paired again: the box's own automations turned off again", box, { { "behavior.cecPowersave", 0 },
			{ "behavior.input1.linkAutoSync", 0 }, { "behavior.inactivePowersave", 0 } })
		pcall(fb.run, box, "fault", "latency --count 1 --method GET ms=2000")
		n = #T.history
		local flying = until_(c4, function()
			for _, h in ipairs(T:since(n)) do
				if h.method == "GET" and not h.settled then
					return true
				end
			end
			return false
		end, 70000, 250)
		check("the device deleted: a read is in flight", flying)
		local _, logged = fb.http_after(box, 0)
		denv.OnDriverRemovedFromProject()
		denv.OnDriverDestroyed()
		local put
		for _, entry in ipairs((fb.http_after(box, logged))) do
			if entry.method == "PUT" and entry.path == "/api/v1/behavior" then
				put = entry
			end
		end
		check("the device deleted: the box's own values are sent back once (PUT /behavior)", put ~= nil
			and put.status == 200, put and json.encode(put))
		box_is("the device deleted: the box's own settings are back", box, HSB2_OWN)
		pcall(fb.clear, box, "latency")
	end
	T:close()
end)

-- The entertainment area (C1.4, C1.6; design 8) and the name both ways
-- (O14; 1.2's D6).
suite("area-name", function()
	local box = CFG.routing.area
	if not box then
		return skip("area and name", "E2E_ROUTING has no area box")
	end
	local T, denv, c4 = S4.start(box, "area and name", { clock = S4.at(12, 0) })
	if not T then
		return
	end
	local first = #T.history
	-- The list and the value.
	S4.until_read(c4, function() return P(denv, "Entertainment Area") == "Living Room TV" end)
	eq("Entertainment Area shows the box's area", "Living Room TV", P(denv, "Entertainment Area"))
	local list = S4.list(c4, "Entertainment Area")
	local text = table.concat(list, "|")
	check("Entertainment Area lists the box's areas", text:find("Living Room TV", 1, true) ~= nil
		and text:find("Office", 1, true) ~= nil, text)
	-- A pick writes hueTarget, once.
	local n, e = #T.history, #c4.events_fired
	set_property(denv, "Entertainment Area", "Office")
	S4.until_read(c4, function() return S4.var(c4, "ENTERTAINMENT_AREA") == "Office" end)
	box_is("Entertainment Area Office", box, { { "execution.hueTarget", S4.AREA.office } })
	eq("Entertainment Area Office: Last Action", "Entertainment area set to Office", fake.last_action(denv))
	eq("Entertainment Area Office: one PUT", 1, #S4.puts(T, n, "/execution"))
	eq("Entertainment Area Changed fired", 1, S4.fired(c4, e, S4.EVENTS.area))
	-- Renamed in the Hue app: followed by id, nothing written.
	n = #T.history
	fb.run(box, "set", "hue.groups." .. S4.AREA.office .. ".name " .. q('"Study"'))
	S4.until_read(c4, function() return S4.var(c4, "ENTERTAINMENT_AREA") == "Study" end)
	eq("the area renamed in Hue: the row follows", "Study", P(denv, "Entertainment Area"))
	eq("the area renamed in Hue: nothing written", 0, #writes(T, n))
	-- Deleted in Hue and made again under the same name with a new id: said,
	-- offered once, never applied by itself; picking it re-points.
	local successor = "6a7b8c9d-0000-4000-8000-0000000ea0f3"
	n = #T.history
	fb.run(box, "set", "hue.groups." .. successor .. " " .. q('{"active": false, "name": "Study", "numLights": 3}'))
	fb.run(box, "set", "hue.groups." .. S4.AREA.office .. " --unset")
	fb.run(box, "set", "hue.connectionState invalidgroup")
	S4.until_read(c4, function() return tostring(fake.last_action(denv)):find("Study", 1, true) ~= nil end, 30000)
	check("the area deleted in Hue: Last Action names it", tostring(fake.last_action(denv)):find("Study", 1, true) ~= nil,
		fake.last_action(denv))
	c4.advance(MINUTE)
	box_is("the area deleted in Hue: never replaced by itself", box, { { "execution.hueTarget", S4.AREA.office } })
	eq("the area deleted in Hue: nothing written", 0, #writes(T, n))
	list = S4.list(c4, "Entertainment Area")
	local offered
	for _, item in ipairs(list) do
		if item:find("Study", 1, true) and item ~= P(denv, "Entertainment Area") then
			offered = item
		end
	end
	check("the successor is in the list", offered ~= nil, table.concat(list, "|") .. " / now " .. tostring(P(denv,
		"Entertainment Area")))
	set_property(denv, "Entertainment Area", offered or "Study")
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.hueTarget") == successor end)
	box_is("picking the successor", box, { { "execution.hueTarget", successor } })

	-- The name: renamed in the Hue Sync app -> the device follows.
	local proxy = box_proxy()
	local r = #(c4.renamed or {})
	n = #T.history
	local ok, err = pcall(fb.event, box, "rename", { name = "Den Sync Box" })
	if check("renamed in the Hue Sync app: the fake takes the event", ok, err) then
		S4.until_read(c4, function() return #(c4.renamed or {}) > r end, 30000)
		local last = (c4.renamed or {})[#(c4.renamed or {})] or {}
		eq("renamed in the Hue Sync app: RenameDevice of the AV proxy", proxy, last.id)
		eq("renamed in the Hue Sync app: the new name", "Den Sync Box", last.name)
		c4.advance(10000)
		eq("renamed in the Hue Sync app: its echo writes nothing back", 0, #S4.puts(T, n, "/device"))
	end
	-- Renamed in Composer -> the box follows.
	n = #T.history
	fake.project.devices[proxy].name = "Theater Sync Box"
	if type(denv.OnSystemEvent) == "function" then
		-- The payload is not documented; the bridge reads the event's name and
		-- an iditem from it (src/hue_bridge/driver.lua, OnSystemEvent).
		denv.OnSystemEvent(string.format("<OnItemNameChanged><iditem>%d</iditem><name>Theater Sync Box</name>"
			.. "</OnItemNameChanged>", proxy))
	end
	S4.until_read(c4, function() return lookup_path(fb.state(box), "device.name") == "Theater Sync Box" end, 30000)
	c4.advance(2000) -- a second PUT would go out by now
	box_is("renamed in Composer: the box follows", box, { { "device.name", "Theater Sync Box" } })
	local puts = S4.puts_answered(T, c4, n, "/device")
	eq("renamed in Composer: one PUT /device", 1, #puts)
	check("renamed in Composer: the PUT names only the name", puts[1] ~= nil and puts[1].body.name == "Theater Sync Box"
		and next(puts[1].body, next(puts[1].body)) == nil, puts[1] and puts[1].data)
	r = #(c4.renamed or {})
	c4.advance(15000)
	eq("renamed in Composer: no rename of the device comes back", r, #(c4.renamed or {}))
	local other = foreign_writes(T, first, { ["/api/v1/device"] = true })
	check("area and name: no write but PUT /execution and /device (and the box's own automations kept off)",
		#other == 0, table.concat(other, ", "))
	T:close()
end)

-- Take-over (O12; C5 STOP_AREA; research W10): a sync start refused with
-- code 16 while another app streams to the area asks the bridge to stop
-- it; once the bridge did, the box starts its own and Sync Taken Over fires;
-- when the stream is another box of this project, nothing is taken; with no
-- bridge bound, Last Action says the box is busy.
suite("takeover", function()
	local box = CFG.routing.takeover
	if not box then
		return skip("take-over", "E2E_ROUTING has no takeover box")
	end
	local mode = "stop"
	local peer
	peer = S4.bridge_peer(function(params)
		if mode == "stop" then
			-- The bridge stops the other app's stream on the area with its own
			-- key (C6): the fake's other app goes (SB93), then STOPPED.
			pcall(fb.event, box, "bridge", { state = "connected" })
			return { area_id = params.area_id, ok = "true", reason = "stopped" }
		elseif mode == "another_box" then
			return { area_id = params.area_id, ok = "false", reason = "another_box", by = "Den Sync Box" }
		end
		return nil
	end)
	local T, denv, c4 = S4.start(box, "take-over", { clock = S4.at(12, 0), project = peer.project })
	if not T then
		return
	end
	peer.attach(c4, denv)
	c4.advance(6000)
	local hello = peer.last("HUE_SYNCBOX_HELLO") or {}
	-- The hello went before attach; the next read's STATE or hello comes after.
	S4.command(denv, "Stop Sync", {})
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.mode") == "passthrough" end)
	c4.advance(6000)
	local state_msg = peer.last("HUE_SYNCBOX_STATE") or peer.last("HUE_SYNCBOX_HELLO") or hello
	eq("the bridge hears the box no longer syncs (syncing false)", "false", state_msg.syncing)

	-- Another app streams to the box's area; Start Sync is refused with 16;
	-- the bridge is asked to stop the area's stream; the box syncs; Sync Taken
	-- Over fires after the variables.
	fb.event(box, "bridge", { state = "busy" })
	c4.advance(6000)
	local n, m, e = #T.history, #c4.calls, #c4.events_fired
	local asked = peer.count("HUE_SYNCBOX_STOP_AREA")
	S4.command(denv, "Start Sync", {})
	local taken = until_(c4, function() return S4.fired(c4, e, S4.EVENTS.taken_over) > 0 end, 30000, 500)
	local refused = 0
	for _, p in ipairs(S4.puts(T, n, "/execution")) do
		refused = refused + (p.status == 400 and 1 or 0)
	end
	eq("another app streams: the first sync start was refused (HTTP 400, code 16)", 1, refused)
	eq("STOP_AREA sent to the bridge once", asked + 1, peer.count("HUE_SYNCBOX_STOP_AREA"))
	local stop = peer.last("HUE_SYNCBOX_STOP_AREA") or {}
	eq("STOP_AREA names the box's area", S4.AREA.tv, stop.area_id)
	eq("STOP_AREA names the box", box.id, tostring(stop.box_id or ""):upper())
	check("Sync Taken Over fired", taken, S4.events_text(c4, e))
	box_is("taken over", box, { { "execution.syncActive", true }, { "hue.connectionState", "streaming" },
		{ "hue.groups." .. S4.AREA.tv .. ".active", true } })
	check("taken over: the area no longer the other app's", lookup_path(fb.state(box), "hue.groups." .. S4.AREA.tv
		.. ".owner") == nil)
	starts("taken over: Last Action", "Sync taken over:", fake.last_action(denv))
	local fine, why = S4.set_before(c4, m, "SYNC_ACTIVE", S4.EVENTS.taken_over)
	check("taken over: SYNC_ACTIVE set before Sync Taken Over", fine, why)
	eq("taken over: Sync Started fired too", 1, S4.fired(c4, e, S4.EVENTS.sync_started))
	eq("taken over: Sync Taken Over fired once", 1, S4.fired(c4, e, S4.EVENTS.taken_over))

	-- W10: the stream is another box of this project. Nothing is taken.
	S4.command(denv, "Stop Sync", {})
	S4.until_read(c4, function() return lookup_path(fb.state(box), "execution.syncActive") == false end)
	fb.event(box, "bridge", { state = "busy" })
	c4.advance(6000)
	mode = "another_box"
	n, e = #T.history, #c4.events_fired
	S4.command(denv, "Start Sync", {})
	S4.until_read(c4, function() return tostring(fake.last_action(denv)):find("Den Sync Box", 1, true) ~= nil end, 30000)
	starts("another box of this project streams: Last Action", "Not syncing: Den Sync Box syncs to",
		fake.last_action(denv))
	c4.advance(20000)
	eq("another box streams: one sync start, refused, never again", 1, #S4.puts(T, n, "/execution"))
	eq("another box streams: no Sync Taken Over", 0, S4.fired(c4, e, S4.EVENTS.taken_over))
	box_is("another box streams: nothing taken", box, { { "execution.syncActive", false },
		{ "hue.groups." .. S4.AREA.tv .. ".owner", "other-app" } })

	-- No bridge bound: the box is busy, said so; nothing is asked.
	for i = #c4.bindings, 1, -1 do
		if c4.bindings[i].consumer == BOX_DEVICE and c4.bindings[i].consumer_binding == 1 then
			table.remove(c4.bindings, i)
		end
	end
	if type(denv.OnBindingChanged) == "function" then
		denv.OnBindingChanged(1, "HUE_SYNCBOX", false, S4.BRIDGE)
	end
	c4.advance(2000)
	asked = peer.count("HUE_SYNCBOX_STOP_AREA")
	S4.command(denv, "Start Sync", {})
	S4.until_read(c4, function() return tostring(fake.last_action(denv)):find("busy", 1, true) ~= nil end, 30000)
	starts("no bridge bound: Last Action says the box is busy", "Not syncing:", fake.last_action(denv))
	check("no bridge bound: the busy reason", tostring(fake.last_action(denv)):find("busy", 1, true) ~= nil,
		fake.last_action(denv))
	eq("no bridge bound: no STOP_AREA", asked, peer.count("HUE_SYNCBOX_STOP_AREA"))
	pcall(fb.event, box, "bridge", { state = "connected" })
	T:close()
end)

-- The Resume Guard (#586) ------------------------------------------------------------------------
--
-- docs/syncbox-resync-design.md §12 (K1 to K50), end to end: the real driver
-- over real HTTPS to the Python fake, an HDMI resync played on the fake's
-- clock. The groups run the fake at --time-scale 0.001 (tools/e2e_syncbox.sh):
-- its clock moves only by the "advance" event, so RG.tick moves it and the
-- driver's fake clock together, and a resync of 3 s lasts 3 s of both, with
-- the reads of the guard (2 s armed, 1 s holding) in between.

local RG = {}

function RG.advance_box(box, ms)
	return fb.event(box, "advance", { ms = ms })
end

-- The box's clock and the driver's on by `ms`, in steps (1 s): every step the
-- box first, then the driver, whose reads and timers then see it.
function RG.tick(c4, box, ms, every)
	every = every or 1000
	local left = ms
	while left > 0 do
		local d = math.min(every, left)
		RG.advance_box(box, d)
		c4.advance(d)
		left = left - d
	end
end

-- Tick until pred() holds (true) or max_ms has passed (false).
function RG.until_(c4, box, pred, max_ms, every)
	every = every or 1000
	local waited = 0
	while not pred() do
		if waited >= max_ms then
			return false
		end
		RG.tick(c4, box, every, every)
		waited = waited + every
	end
	return true
end

-- The PUT /execution bodies after the n-th transfer as one line, "none" when
-- there are none.
function RG.put_text(T, n)
	local out = {}
	for _, p in ipairs(S4.puts(T, n, "/execution")) do
		out[#out + 1] = tostring(p.data)
	end
	return #out > 0 and table.concat(out, " ") or "none"
end

-- The events fired after the e-th, as names in order ("13,14").
function RG.events(c4, e)
	return S4.events_text(c4, e)
end

-- Pair a Resume Guard suite's box in line (the Apple TV bound to HDMI 1) and
-- route it as Director does (SET_INPUT, HDMI 1, picture): the guard is armed
-- once the box reads syncing. opts: S4.start's, `properties` among them.
function RG.start(box, what, opts)
	opts = opts or {}
	opts.clock = opts.clock or S4.at(12, 0)
	local T, denv, c4 = S4.start(box, what, opts)
	if not T then
		return nil
	end
	if opts.route ~= false then
		director(denv, "SET_INPUT", video_input(1))
	end
	RG.tick(c4, box, 8000)
	return T, denv, c4
end

-- The PUT /execution bodies after the n-th transfer, decoded.
function RG.bodies(T, n)
	local out = {}
	for _, p in ipairs(S4.puts(T, n, "/execution")) do
		out[#out + 1] = p.body
	end
	return out
end

-- How many of them ask for a sync start (syncActive true or a sync mode).
function RG.starts(T, n)
	local count = 0
	for _, b in ipairs(RG.bodies(T, n)) do
		if b.syncActive == true or SYNC_MODES[b.mode] then
			count = count + 1
		end
	end
	return count
end

-- Watch for up to max_ms (steps of `step`): whether SYNC_ACTIVE ever read 0,
-- SYNC_INTERRUPTED ever read 1, and whether done() held at the end.
function RG.watch(c4, box, max_ms, done, every)
	every = every or 1000
	local w = { dipped = false, interrupted = false, t = 0, done = false }
	while w.t < max_ms do
		RG.tick(c4, box, every, every)
		w.t = w.t + every
		if S4.var(c4, "SYNC_ACTIVE") == "0" then
			w.dipped = true
		end
		if S4.var(c4, "SYNC_INTERRUPTED") == "1" then
			w.interrupted = true
		end
		if done and done() then
			w.done = true
			break
		end
	end
	return w
end

-- 70 s of quiet (the 60 s of a probation and of the storm window pass).
function RG.settle(c4, box)
	RG.tick(c4, box, 70000, 5000)
end

-- Whether, after the m-th call, the last SetVariable of `name` before the first
-- FireEventByID(id) set `value` (K29: a variable is set before its event).
function RG.var_before(c4, m, name, value, id)
	local set
	for i = m + 1, #c4.calls do
		local call = c4.calls[i]
		if call.name == "SetVariable" and call.args[1] == name then
			set = tostring(call.args[2])
		elseif call.name == "FireEventByID" and tonumber(call.args[1]) == id then
			return set == value, string.format("%s was %s when event %d fired", name, tostring(set), id)
		end
	end
	return false, "event " .. id .. " never fired"
end

-- The Sync Box Settings value of the item whose text starts with `prefix`.
function RG.setting(denv, prefix)
	for _, item in ipairs(type(denv.SyncBoxSettingsList) == "function" and denv.SyncBoxSettingsList() or {}) do
		if tostring(item.text):find(prefix, 1, true) == 1 then
			return item.value, item.text
		end
	end
	return nil
end

local RESYNC_SDR = "1920 x 1080 @ 59940 - SDR"
local RESYNC_DV = "3840 x 2160 @ 24000 - Dolby Vision"

-- A resync that the guard keeps (K1): one resume PUT, 13 then 14, no stop.
-- `what` prefixes the checks; `args` is the fake's resync event.
function RG.kept_episode(T, _, c4, box, what, args, max_ms)
	local n, e, m = #T.history, #c4.events_fired, #c4.calls
	fb.event(box, "resync", args)
	local w = RG.watch(c4, box, max_ms or 30000, function()
		return S4.fired(c4, e, S4.EVENTS.resumed) > 0
	end)
	c4.advance(1000)
	check(what .. ": the sync was resumed (Sync Resumed fired)", w.done, RG.events(c4, e))
	eq(what .. ": events 13 then 14, nothing else", "13,14", RG.events(c4, e))
	eq(what .. ": no Sync Stopped, no Sync Started", 0, S4.fired(c4, e, S4.EVENTS.sync_stopped)
		+ S4.fired(c4, e, S4.EVENTS.sync_started))
	check(what .. ": SYNC_ACTIVE stayed 1 the whole time", not w.dipped and S4.var(c4, "SYNC_ACTIVE") == "1")
	check(what .. ": SYNC_INTERRUPTED was 1 in the hold and is 0 again", w.interrupted
		and S4.var(c4, "SYNC_INTERRUPTED") == "0")
	local puts = RG.bodies(T, n)
	check(what .. ": exactly one PUT /execution", #puts == 1, #puts .. " PUTs: " .. RG.put_text(T, n))
	local body = puts[1] or {}
	check(what .. ": it is the guard's resume, syncActive true and the video mode only",
		body.syncActive == true and body.mode == "video" and #top_keys(S4.puts(T, n, "/execution")[1].data) == 2,
		RG.put_text(T, n))
	local fine, why = RG.var_before(c4, m, "SYNC_INTERRUPTED", "1", S4.EVENTS.interrupted)
	check(what .. ": SYNC_INTERRUPTED set to 1 before Sync Interrupted", fine, why)
	fine, why = RG.var_before(c4, m, "SYNC_INTERRUPTED", "0", S4.EVENTS.resumed)
	check(what .. ": SYNC_INTERRUPTED set to 0 before Sync Resumed", fine, why)
	return w
end

suite("resync-inline", function()
	local box = CFG.routing.resync_inline
	if not box then
		return skip("resync in line", "E2E_ROUTING has no resync_inline box")
	end
	local T, denv, c4 = RG.start(box, "resync in line")
	if not T then
		return
	end
	local first = #T.history
	for _, name in ipairs({ "When Sync Ends By Itself", "Sync Interruptions" }) do
		check("in line: the property " .. name .. " is declared", denv.Properties[name] ~= nil, name)
	end
	eq("in line: the default policy", "Resume after an HDMI change only", P(denv, "When Sync Ends By Itself"))
	eq("in line: before any interruption the row says none", "none", P(denv, "Sync Interruptions"))
	eq("in line: SYNC_INTERRUPTED is 0 at the start", "0", S4.var(c4, "SYNC_INTERRUPTED"))

	-- K1: SDR to Dolby Vision, 3 s: the stop is held, one resume PUT.
	RG.kept_episode(T, denv, c4, box, "format change (SDR to Dolby Vision)",
		{ input = 1, down_ms = 3000, specs = RESYNC_DV })
	box_is("format change", box, { { "execution.syncActive", true }, { "execution.mode", "video" },
		{ "hdmi.contentSpecs", RESYNC_DV } })
	starts("format change: the row counts it", "1 in the last 24 h; last ", P(denv, "Sync Interruptions"))
	check("format change: and says resumed", tostring(P(denv, "Sync Interruptions")):find("resumed", 1, true) ~= nil,
		P(denv, "Sync Interruptions"))
	RG.settle(c4, box)

	-- K2 flavour: a frame-rate change on the same format.
	RG.kept_episode(T, denv, c4, box, "frame-rate change (24 to 60 fps)",
		{ input = 1, down_ms = 2000, specs = "3840 x 2160 @ 60000 - Dolby Vision" })
	starts("frame-rate change: the row counts both", "2 in the last 24 h; last ", P(denv, "Sync Interruptions"))
	RG.settle(c4, box)

	-- A screensaver-like blackout, long but within HOLD_MS (20 s as shipped).
	RG.kept_episode(T, denv, c4, box, "a 10 s blackout (within the hold)",
		{ input = 1, down_ms = 10000, specs = RESYNC_SDR })
	RG.settle(c4, box)

	-- An output-only flap (K17, in line): held and resumed too.
	RG.kept_episode(T, denv, c4, box, "an output-only flap", { ports = "output", down_ms = 3000,
		specs = RESYNC_SDR })
	RG.settle(c4, box)
	-- K6, K7: a resync longer than the hold (HOLD_MS, 20 s as shipped). At the
	-- hold the view goes honest (Sync Stopped, SYNC_ACTIVE 0, SYNC_INTERRUPTED
	-- stays 1); the guard keeps waiting and, when the link returns, resumes:
	-- Sync Started, then Sync Resumed.
	do
		local n, e = #T.history, #c4.events_fired
		fb.event(box, "resync", { input = 1, down_ms = 40000, specs = RESYNC_DV })
		local w = RG.watch(c4, box, 30000, function() return S4.var(c4, "SYNC_ACTIVE") == "0" end)
		check("a 40 s resync: the view goes honest at the hold (SYNC_ACTIVE 0 within 30 s)", w.done)
		check("a 40 s resync: ... at about 20 s, not before", w.t >= 18000 and w.t <= 24000, w.t)
		eq("a 40 s resync: SYNC_INTERRUPTED stays 1 at the hold", "1", S4.var(c4, "SYNC_INTERRUPTED"))
		eq("a 40 s resync: Sync Stopped fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_stopped))
		eq("a 40 s resync: no PUT while the link is down", 0, RG.starts(T, n))
		local resumed = RG.watch(c4, box, 40000, function() return S4.fired(c4, e, S4.EVENTS.resumed) > 0 end)
		c4.advance(1000)
		check("a 40 s resync: the sync is resumed when the link returns", resumed.done, RG.events(c4, e))
		eq("a 40 s resync: one resume PUT", 1, RG.starts(T, n))
		eq("a 40 s resync: Sync Started fired once, Sync Resumed once", "1,1", S4.fired(c4, e, S4.EVENTS.sync_started)
			.. "," .. S4.fired(c4, e, S4.EVENTS.resumed))
		eq("a 40 s resync: SYNC_ACTIVE 1, SYNC_INTERRUPTED 0", "1,0", S4.var(c4, "SYNC_ACTIVE") .. ","
			.. S4.var(c4, "SYNC_INTERRUPTED"))
		RG.settle(c4, box)
	end

	-- K6: a dropout of 12 minutes: no signal for WAIT_MS (10 minutes) is a
	-- release, Sync Resume Given Up, and nothing starts the sync on return.
	do
		local n, e = #T.history, #c4.events_fired
		fb.event(box, "resync", { input = 1, down_ms = 12 * 60000, specs = RESYNC_SDR })
		RG.tick(c4, box, 9 * 60000, 30000)
		eq("a 12 min dropout: still waiting at 9 min (SYNC_INTERRUPTED 1)", "1", S4.var(c4, "SYNC_INTERRUPTED"))
		eq("a 12 min dropout: not given up at 9 min", 0, S4.fired(c4, e, S4.EVENTS.given_up))
		RG.tick(c4, box, 90000, 30000)
		eq("a 12 min dropout: given up after 10 min (Sync Resume Given Up fired once)", 1,
			S4.fired(c4, e, S4.EVENTS.given_up))
		eq("a 12 min dropout: SYNC_INTERRUPTED is 0 again", "0", S4.var(c4, "SYNC_INTERRUPTED"))
		check("a 12 min dropout: Resume Sync Now is offered", RG.setting(denv, "Resume Sync Now") ~= nil)
		RG.tick(c4, box, 4 * 60000, 30000)
		eq("a 12 min dropout: no PUT, not when the link returns either", 0, RG.starts(T, n))
		box_is("a 12 min dropout", box, { { "execution.syncActive", false }, { "hdmi.input1.status", "linked" } })
		check("a 12 min dropout: the row counts the episodes and says given up", tostring(P(denv, "Sync Interruptions"))
			:find("given up", 1, true) ~= nil, P(denv, "Sync Interruptions"))
		-- One click: it was a drop; a start by hand is the way back.
		n = #T.history
		action(denv, "Sync Box Settings", { What = RG.setting(denv, "Resume Sync Now") or "resume:now" })
		RG.tick(c4, box, 8000)
		eq("a 12 min dropout: Resume Sync Now: one PUT", 1, RG.starts(T, n))
		box_is("a 12 min dropout: Resume Sync Now", box, { { "execution.syncActive", true } })
		RG.settle(c4, box)
	end
	local all_puts = #S4.puts(T, first, "/execution")
	eq("in line: every PUT started a sync: " .. all_puts .. " PUTs in all", all_puts, RG.starts(T, first))
	eq("in line: six resume PUTs in all (four kept, the 40 s one, Resume Sync Now)", 6, all_puts)
	local other = foreign_writes(T, first)
	check("in line: no write but PUT /execution (and the box's own automations kept off)", #other == 0,
		table.concat(other, ", "))
	token_kept(denv, c4, "resync in line")
	T:close()
end)

-- Stops, offers and policies (K3, K4, K9, K16, K21, K37): what the guard must
-- never resume, and what it offers instead.
suite("resync-stops", function()
	local box = CFG.routing.resync_stops
	if not box then
		return skip("resync stops", "E2E_ROUTING has no resync_stops box")
	end
	local T, denv, c4 = RG.start(box, "resync stops")
	if not T then
		return
	end
	local first = #T.history

	-- K3: a person's Stop Sync (Control4) in the hold: no PUT starts a sync,
	-- Sync Stopped fires once, the view is honest.
	local n, e = #T.history, #c4.events_fired
	fb.event(box, "resync", { input = 1, down_ms = 8000, specs = RESYNC_DV })
	RG.tick(c4, box, 4000)
	check("Stop Sync in a hold: the hold is on (SYNC_INTERRUPTED 1)", S4.var(c4, "SYNC_INTERRUPTED") == "1",
		S4.var(c4, "SYNC_INTERRUPTED"))
	S4.command(denv, "Stop Sync", {})
	RG.tick(c4, box, 30000)
	eq("Stop Sync in a hold: no PUT starts a sync, ever", 0, RG.starts(T, n))
	eq("Stop Sync in a hold: Sync Stopped fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_stopped))
	eq("Stop Sync in a hold: SYNC_ACTIVE is 0", "0", S4.var(c4, "SYNC_ACTIVE"))
	eq("Stop Sync in a hold: SYNC_INTERRUPTED is 0 again", "0", S4.var(c4, "SYNC_INTERRUPTED"))
	eq("Stop Sync in a hold: no Sync Resumed", 0, S4.fired(c4, e, S4.EVENTS.resumed))
	box_is("Stop Sync in a hold", box, { { "execution.syncActive", false } })
	RG.settle(c4, box)
	check("Stop Sync in a hold: nothing starts it later either", RG.starts(T, n) == 0, RG.put_text(T, n))

	-- K9: Room Off in a hold (in line): released, the stop is the only write,
	-- no sync start; the box rests awake (#602, 3.1) and nothing starts it.
	S4.command(denv, "Start Sync", {})
	RG.tick(c4, box, 8000)
	box_is("Room Off in a hold: Start Sync took", box, { { "execution.syncActive", true } })
	RG.settle(c4, box)
	n, e = #T.history, #c4.events_fired
	fb.event(box, "resync", { input = 1, down_ms = 8000, specs = RESYNC_SDR })
	RG.tick(c4, box, 3000)
	director(denv, "OFF")
	RG.tick(c4, box, 30000)
	eq("Room Off in a hold: no PUT starts a sync", 0, RG.starts(T, n))
	box_is("Room Off in a hold: the box stays awake", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })
	eq("Room Off in a hold: SYNC_INTERRUPTED is 0", "0", S4.var(c4, "SYNC_INTERRUPTED"))
	eq("Room Off in a hold: no Sync Resumed", 0, S4.fired(c4, e, S4.EVENTS.resumed))
	RG.tick(c4, box, 60000, 5000)
	box_is("Room Off in a hold: a minute later still awake and not syncing", box, { { "execution.mode", "passthrough" },
		{ "execution.hdmiActive", true } })
	director(denv, "ON")
	director(denv, "SET_INPUT", video_input(1))
	RG.tick(c4, box, 10000)
	box_is("Room Off in a hold: the room back on syncs again", box, { { "execution.syncActive", true } })
	RG.settle(c4, box)

	-- K4 and K37, the default policy: an app's stop with the link steady. A
	-- silent provisional hold first (no variable, no event), then released:
	-- no PUT, Last Action says why, Resume Sync Now is listed, Sync Stopped
	-- fires once.
	n, e = #T.history, #c4.events_fired
	local m = #c4.calls
	fb.event(box, "app_stop", {})
	RG.tick(c4, box, 1000)
	check("an app's stop: the first second holds silently (SYNC_INTERRUPTED stays 0, no event)",
		S4.var(c4, "SYNC_INTERRUPTED") == "0" and RG.events(c4, e) == "none", RG.events(c4, e))
	RG.tick(c4, box, 12000)
	eq("an app's stop: no PUT (nothing resumed it)", 0, #S4.puts(T, n, "/execution"))
	eq("an app's stop: Sync Stopped fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_stopped))
	eq("an app's stop: no Sync Interrupted, no Sync Resumed", 0, S4.fired(c4, e, S4.EVENTS.interrupted)
		+ S4.fired(c4, e, S4.EVENTS.resumed))
	eq("an app's stop: SYNC_ACTIVE is 0", "0", S4.var(c4, "SYNC_ACTIVE"))
	local resume = RG.setting(denv, "Resume Sync Now")
	check("an app's stop: Sync Box Settings lists Resume Sync Now", resume ~= nil,
		json.encode(type(denv.SyncBoxSettingsList) == "function" and denv.SyncBoxSettingsList() or {}))
	check("an app's stop: Last Action says it had no sign of an HDMI change",
		said(c4, m, "ended with no sign of an HDMI change") ~= nil, fake.last_action(denv))
	RG.tick(c4, box, 30000, 5000)
	eq("an app's stop: still no PUT half a minute on", 0, #S4.puts(T, n, "/execution"))

	-- One click resumes: one PUT, the sync is back.
	n, e = #T.history, #c4.events_fired
	action(denv, "Sync Box Settings", { What = resume or "resume:now" })
	RG.tick(c4, box, 8000)
	eq("Resume Sync Now: one PUT /execution", 1, #S4.puts(T, n, "/execution"))
	check("Resume Sync Now: it asks for the sync again", RG.starts(T, n) == 1, RG.put_text(T, n))
	box_is("Resume Sync Now", box, { { "execution.syncActive", true } })
	eq("Resume Sync Now: SYNC_ACTIVE is 1", "1", S4.var(c4, "SYNC_ACTIVE"))
	eq("Resume Sync Now: Sync Started fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_started))
	check("Resume Sync Now: no longer offered", RG.setting(denv, "Resume Sync Now") == nil)
	RG.settle(c4, box)
	-- Armed again by that start: a resync is kept.
	RG.kept_episode(T, denv, c4, box, "after Resume Sync Now, a resync", { input = 1, down_ms = 3000,
		specs = RESYNC_DV })
	RG.settle(c4, box)

	-- K4's opt-in: "Resume unless someone stopped it" resumes an app's stop
	-- once; a second stop inside 60 s is a probation and is not resumed.
	set_property(denv, "When Sync Ends By Itself", "Resume unless someone stopped it")
	n, e = #T.history, #c4.events_fired
	fb.event(box, "app_stop", {})
	RG.watch(c4, box, 30000, function() return S4.fired(c4, e, S4.EVENTS.resumed) > 0 end)
	c4.advance(1000)
	eq("unless someone stopped it: one resume PUT", 1, RG.starts(T, n))
	eq("unless someone stopped it: events 13 then 14", "13,14", RG.events(c4, e))
	box_is("unless someone stopped it", box, { { "execution.syncActive", true } })
	n, e = #T.history, #c4.events_fired
	fb.event(box, "app_stop", {})
	RG.tick(c4, box, 30000)
	eq("a second stop inside 60 s: no second PUT", 0, RG.starts(T, n))
	eq("a second stop inside 60 s: Sync Stopped fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_stopped))
	box_is("a second stop inside 60 s", box, { { "execution.syncActive", false } })
	RG.settle(c4, box)

	-- A probation's offer is standing. "Leave it" is today's behaviour, and
	-- today there is no offer: the standing one should go with the property.
	set_property(denv, "When Sync Ends By Itself", "Leave it")
	RG.tick(c4, box, 2000)
	check("Leave it: a standing Resume Sync Now offer goes with the property",
		RG.setting(denv, "Resume Sync Now") == nil)
	set_property(denv, "When Sync Ends By Itself", "Resume after an HDMI change only")
	-- The offer is gone, so Control4 starts the sync itself (arming the guard).
	S4.command(denv, "Start Sync", {})
	RG.tick(c4, box, 8000)
	box_is("after the probation: Resume Sync Now started it again", box, { { "execution.syncActive", true } })
	RG.settle(c4, box)

	-- K8: another app streams to the area (code 16, "busy") after a resync:
	-- no PUT while it does, released as other_app after 12 s, offered.
	n, e = #T.history, #c4.events_fired
	m = #c4.calls
	fb.event(box, "resync", { input = 1, down_ms = 3000, specs = RESYNC_SDR })
	fb.event(box, "bridge", { state = "busy" })
	RG.tick(c4, box, 8000)
	eq("another app streams in a hold: no PUT starts a sync while it does", 0, RG.starts(T, n))
	RG.tick(c4, box, 20000)
	eq("another app streams in a hold: still no PUT after 12 s of busy", 0, RG.starts(T, n))
	check("another app streams in a hold: released, Sync Stopped fired", S4.fired(c4, e, S4.EVENTS.sync_stopped) >= 1,
		RG.events(c4, e))
	check("another app streams in a hold: Last Action names the other app", said(c4, m, "another app") ~= nil,
		fake.last_action(denv))
	eq("another app streams in a hold: SYNC_INTERRUPTED is 0 again", "0", S4.var(c4, "SYNC_INTERRUPTED"))
	pcall(fb.event, box, "bridge", { state = "connected" })
	RG.tick(c4, box, 8000)
	local back = RG.setting(denv, "Resume Sync Now")
	check("another app streams in a hold: Resume Sync Now is offered once it is gone", back ~= nil)
	n = #T.history
	action(denv, "Sync Box Settings", { What = back or "resume:now" })
	RG.tick(c4, box, 8000)
	eq("another app streams in a hold: Resume Sync Now: one PUT", 1, RG.starts(T, n))
	box_is("another app streams in a hold: Resume Sync Now", box, { { "execution.syncActive", true } })
	RG.settle(c4, box)

	-- K21: "Leave it": the resync ends the sync at once, and since #602 (N5)
	-- nothing heals it, the box's own auto-sync being kept off.
	set_property(denv, "When Sync Ends By Itself", "Leave it")
	RG.settle(c4, box)
	n, e = #T.history, #c4.events_fired
	fb.event(box, "resync", { input = 1, down_ms = 3000, specs = RESYNC_SDR })
	local w = RG.watch(c4, box, 15000, function() return S4.var(c4, "SYNC_ACTIVE") == "0" end)
	check("Leave it: the stop shows at the next read, nothing held (SYNC_ACTIVE 0 inside 15 s)", w.done)
	check("Leave it: SYNC_INTERRUPTED never rose", not w.interrupted)
	eq("Leave it: Sync Stopped fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_stopped))
	eq("Leave it: SYNC_ACTIVE is 0", "0", S4.var(c4, "SYNC_ACTIVE"))
	RG.tick(c4, box, 30000)
	eq("Leave it: no PUT, ever", 0, #S4.puts(T, n, "/execution"))
	eq("Leave it: no Sync Interrupted, no Sync Resumed", 0, S4.fired(c4, e, S4.EVENTS.interrupted)
		+ S4.fired(c4, e, S4.EVENTS.resumed))
	check("Leave it: the row says it is off", tostring(P(denv, "Sync Interruptions")):find("^Off") ~= nil,
		P(denv, "Sync Interruptions"))
	check("Leave it: no Resume Sync Now is offered", RG.setting(denv, "Resume Sync Now") == nil)
	set_property(denv, "When Sync Ends By Itself", "Resume after an HDMI change only")

	local other = foreign_writes(T, first)
	check("resync stops: no write but PUT /execution (and the box's own automations kept off)", #other == 0,
		table.concat(other, ", "))
	token_kept(denv, c4, "resync stops")
	T:close()
end)

-- K34: a start into a blackout. An av start (Director routes the source while
-- the link is down) is remembered and goes once the link is stable; a start by
-- hand (the Start Sync command) is dropped, "Not syncing" as before the guard.
suite("resync-av", function()
	local box = CFG.routing.resync_av
	if not box then
		return skip("resync av", "E2E_ROUTING has no resync_av box")
	end
	local T, denv, c4 = RG.start(box, "resync av")
	if not T then
		return
	end
	local first = #T.history
	local function blackout_start(what, begin_start, down_ms)
		S4.command(denv, "Stop Sync", {})
		RG.tick(c4, box, 8000)
		box_is(what .. ": stopped first", box, { { "execution.syncActive", false } })
		local n, e, m = #T.history, #c4.events_fired, #c4.calls
		fb.event(box, "resync", { input = 1, down_ms = down_ms, specs = RESYNC_DV })
		RG.tick(c4, box, 2000)
		begin_start()
		local w = RG.watch(c4, box, down_ms - 4000, nil)
		return n, e, m, w
	end

	-- An av start: SET_INPUT while the input is dark.
	local n, e, m, w = blackout_start("av start", function()
		director(denv, "SET_INPUT", video_input(1))
	end, 30000)
	check("av start into a blackout: the box did not sync meanwhile", lookup_path(fb.state(box),
		"execution.syncActive") == false)
	check("av start into a blackout: the tries stop (4 at most while the link is down)",
		#S4.puts(T, n, "/execution") <= 4, #S4.puts(T, n, "/execution"))
	eq("av start into a blackout: SYNC_INTERRUPTED stays 0", false, w.interrupted)
	eq("av start into a blackout: no Sync Interrupted", 0, S4.fired(c4, e, S4.EVENTS.interrupted))
	check("av start into a blackout: Last Action says the box did not start syncing",
		said(c4, m, "^Not syncing: the box did not start syncing") ~= nil, fake.last_action(denv))
	local before = #S4.puts(T, n, "/execution")
	local up = RG.watch(c4, box, 30000, function() return S4.var(c4, "SYNC_ACTIVE") == "1" end)
	check("av start into a blackout: the sync starts once the link is back (SUSPENDED, then a start)", up.done)
	eq("av start into a blackout: one start PUT after the link returned", before + 1, #S4.puts(T, n, "/execution"))
	eq("av start into a blackout: Sync Started fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_started))
	eq("av start into a blackout: SYNC_INTERRUPTED is 0", "0", S4.var(c4, "SYNC_INTERRUPTED"))
	box_is("av start into a blackout", box, { { "execution.syncActive", true }, { "execution.mode", "video" } })
	RG.settle(c4, box)

	-- A manual start in the same case: dropped.
	n, e, m = blackout_start("manual start", function()
		S4.command(denv, "Start Sync", {})
	end, 30000)
	check("manual start into a blackout: Last Action says Not syncing", said(c4, m, "^Not syncing") ~= nil,
		fake.last_action(denv))
	before = #S4.puts(T, n, "/execution")
	RG.tick(c4, box, 60000, 5000)
	eq("manual start into a blackout: no PUT once the link is back", before, #S4.puts(T, n, "/execution"))
	box_is("manual start into a blackout: still not syncing", box, { { "execution.syncActive", false } })
	eq("manual start into a blackout: no Sync Started", 0, S4.fired(c4, e, S4.EVENTS.sync_started))
	eq("manual start into a blackout: SYNC_INTERRUPTED stays 0", "0", S4.var(c4, "SYNC_INTERRUPTED"))
	token_kept(denv, c4, "resync av")
	check("resync av: no write but PUT /execution", #foreign_writes(T, first) == 0)
	T:close()
end)

-- Behind a receiver (K9, K14, K46): the room's selection (Follow Room) or, with
-- "None (the box decides)", Control4's own last start is the plan.
suite("resync-receiver", function()
	local box = CFG.routing.resync_receiver
	if not box then
		return skip("resync behind a receiver", "E2E_ROUTING has no resync_receiver box")
	end
	local through = { SRC.receiver.proxy, nil, SRC.tv.proxy }
	local receiver_project = routing_project(2000)
	local T, denv, c4 = routing_start(box, function(c4_)
		c4_.now_ms = S4.at(12, 0) -- the stage 4 suites' noon
		receiver_project(c4_)
	end, "behind_receiver", "resync behind a receiver")
	if not T then
		return
	end
	through[2] = box_proxy()
	local first = #T.history
	local function watch(src)
		return selection("watch", src, { src.proxy, through[1], through[2], through[3] })
	end
	-- The room watches the Apple TV: the follower starts the sync.
	room_set(watch(SRC.appletv))
	director(denv, "ON")
	director(denv, "SET_INPUT", video_input(1))
	RG.tick(c4, box, 10000)
	box_is("behind a receiver: the room watches the Apple TV", box, { { "execution.syncActive", true },
		{ "execution.mode", "video" } })
	RG.settle(c4, box)

	-- The room's plan: a resync is kept.
	RG.kept_episode(T, denv, c4, box, "behind a receiver, Follow Room the room", { input = 1, down_ms = 3000,
		specs = RESYNC_DV })
	RG.settle(c4, box)

	-- K9: the room changes source in the hold (to one that does not pass the
	-- box): released at the next read, no PUT starts a sync, no resume.
	local n = #T.history
	local e = #c4.events_fired
	fb.event(box, "resync", { input = 1, down_ms = 12000, specs = RESYNC_SDR })
	RG.tick(c4, box, 3000)
	check("behind a receiver: a hold is on before the room changes", S4.var(c4, "SYNC_INTERRUPTED") == "1")
	room_set(selection("watch", SRC.tv, { SRC.tv.proxy }))
	director(denv, "DISCONNECT_OUTPUT", DISCONNECT)
	RG.tick(c4, box, 40000)
	eq("behind a receiver: the room changed source in a hold: no PUT starts a sync", 0, RG.starts(T, n))
	eq("behind a receiver: ... and no Sync Resumed", 0, S4.fired(c4, e, S4.EVENTS.resumed))
	eq("behind a receiver: ... and SYNC_INTERRUPTED is 0 again", "0", S4.var(c4, "SYNC_INTERRUPTED"))
	box_is("behind a receiver: the room changed source in a hold", box, { { "execution.syncActive", false } })
	RG.settle(c4, box)

	-- Follow Room "None (the box decides)": a Control4 start's intent stands
	-- until a deliberate stop.
	set_property(denv, "Follow Room", "None (the box decides)")
	RG.tick(c4, box, 3000)
	S4.command(denv, "Start Sync", {})
	RG.tick(c4, box, 10000)
	box_is("behind a receiver, Follow Room None: Start Sync took", box, { { "execution.syncActive", true } })
	RG.settle(c4, box)
	RG.kept_episode(T, denv, c4, box, "behind a receiver, Follow Room None", { input = 1, down_ms = 3000,
		specs = RESYNC_DV })
	RG.settle(c4, box)
	n, e = #T.history, #c4.events_fired
	fb.event(box, "resync", { input = 1, down_ms = 10000, specs = RESYNC_SDR })
	RG.tick(c4, box, 3000)
	S4.command(denv, "Stop Sync", {})
	RG.tick(c4, box, 40000)
	eq("behind a receiver, Follow Room None: a deliberate stop in a hold is never resumed", 0, RG.starts(T, n))
	eq("behind a receiver, Follow Room None: Sync Stopped fired once", 1, S4.fired(c4, e, S4.EVENTS.sync_stopped))
	check("behind a receiver: no write but PUT /execution", #foreign_writes(T, first) == 0)
	token_kept(denv, c4, "resync behind a receiver")
	T:close()
end)

-- A receiver's second output (K17, SB129): the box has no output to lose, the
-- input's resync is kept as in line.
suite("resync-second", function()
	local box = CFG.routing.resync_second
	if not box then
		return skip("resync on a second output", "E2E_ROUTING has no resync_second box")
	end
	local project = routing_project(2001)
	local via = { SRC.receiver.proxy, SRC.tv.proxy }
	local function watch(src)
		return selection("watch", src, { src.proxy, via[1], via[2] })
	end
	local T, denv, c4 = routing_start(box, function(c4_)
		c4_.now_ms = S4.at(12, 0) -- the stage 4 suites' noon
		project(c4_)
		room_set(watch(SRC.appletv))
	end, "second_output", "resync second output")
	if not T then
		return
	end
	local first = #T.history
	RG.tick(c4, box, 8000)
	box_is("second output: the room watches the Apple TV", box, { { "execution.syncActive", true } })
	RG.settle(c4, box)

	-- The input's resync: held and resumed on the input alone.
	RG.kept_episode(T, denv, c4, box, "second output, an input resync", { input = 1, down_ms = 3000,
		specs = RESYNC_DV })
	RG.settle(c4, box)

	-- SB129: the output of a second-output box leaving linked ends no sync.
	local n, e = #T.history, #c4.events_fired
	fb.event(box, "resync", { ports = "output", down_ms = 3000, specs = RESYNC_SDR })
	RG.tick(c4, box, 20000)
	eq("second output, an output flap: no PUT", 0, #S4.puts(T, n, "/execution"))
	eq("second output, an output flap: no event at all", "none", RG.events(c4, e))
	box_is("second output, an output flap: the sync went on", box, { { "execution.syncActive", true } })
	eq("second output, an output flap: SYNC_INTERRUPTED stays 0", "0", S4.var(c4, "SYNC_INTERRUPTED"))
	check("second output: no write but PUT /execution", #foreign_writes(T, first) == 0)
	token_kept(denv, c4, "resync second output")
	T:close()
end)

-- The bridge's side (K24, K40): the real Hue Bridge driver, a Hue Light and the
-- Sync Box driver in one process. The box talks to the Python fake over real
-- HTTPS as in every suite; the bridge driver's own transfers (the Hue
-- Bridge at 10.0.2.143: its identity, its resources, its event stream, its
-- lamp PUTs) are answered in process, as tests/spec/offline_roundtrip_spec.lua
-- does, with the entertainment fixture (tests/fixtures/hue_entertainment.lua)
-- whose area id is the one the fake box's area carries. The messages between
-- the drivers are the fake runtime's (fake.pair, fake.pump): the box's
-- HUE_SYNCBOX_* reach the bridge, the bridge's HUE_STATE the light. What Hue
-- does with a stream (the area going active or inactive, the lamps' mode) is
-- played by the suite at the moment the box's sync starts or ends, and, as
-- the real bridge (#602, AF10), with no report of an end state: the fake
-- bridge keeps each lamp's REST view (what it serves and echoes) apart from
-- what the lamp shows; a stream shows the TV's frames and leaves the last one
-- until a command reaches the lamp, and a PUT to a streaming lamp changes only
-- the view. Whether an event follows that change is S.view_events (PB6b: the
-- suites run both ways, and both give the capture). The bridge driver's
-- entertainment module reads os.time (driver.lua's module_ctx); while a
-- bridge suite runs, os.time follows the bridge's fake clock, so the late
-- window (LATE_COMMAND_S, PB11) is measured on the suite's time.
local BR = {
	IP = "10.0.2.143",
	HUE_ID = "001788fffe123abc",
	LIGHT_ID = 2001,
	EMPTY = '{"errors":[],"data":[]}',
	-- A Hue zone of the TV's left lamp and the desk lamp, which is in no TV
	-- area (#602, AC120: a zone light with only some lamps streaming), its
	-- zone light device, and a Hue scene of that zone (PB11's recall).
	ZONE = "7d6c5b4a-0000-4000-8000-0000000zn602",
	ZONE_GROUPED = "8e7d6c5b-0000-4000-8000-0000000gl602",
	ZONE_DEVICE = 2005,
	SCENE = "5c3d2e1f-0000-4000-8000-0000000sc602",
	SCENE_DEVICE = 2007,
}

-- Hue's CLIP v2 answers, by resource type.
function BR.bodies()
	local E = require("fixtures.hue_entertainment")
	local zone = json.encode({ errors = {}, data = { { id = BR.ZONE, type = "zone",
		metadata = { name = "TV Zone", archetype = "tv" },
		children = { { rid = E.rids.tv_left, rtype = "light" }, { rid = E.rids.desk, rtype = "light" } },
		services = { { rid = BR.ZONE_GROUPED, rtype = "grouped_light" } } } } })
	local scene = json.encode({ errors = {}, data = { { id = BR.SCENE, type = "scene", metadata = { name = "Movie" },
		group = { rid = BR.ZONE, rtype = "zone" },
		actions = { { target = { rid = E.rids.tv_left, rtype = "light" }, action = { on = { on = true },
			dimming = { brightness = 15 } } }, { target = { rid = E.rids.desk, rtype = "light" },
			action = { on = { on = true }, dimming = { brightness = 15 } } } },
		status = { active = "inactive" } } } })
	return { light = E.light, device = E.device, entertainment = E.entertainment,
		entertainment_configuration = E.configuration, zone = zone, scene = scene }
end

-- os.time on the bridge's fake clock while a bridge suite runs (the run loop
-- puts the real one back after each suite).
function BR.follow_clock(S)
	BR.real_time = BR.real_time or os.time
	local real = BR.real_time
	rawset(os, "time", function(t)
		if t ~= nil then
			return real(t)
		end
		return math.floor(S.bc4.now_ms / 1000)
	end)
end

function BR.real_clock()
	if BR.real_time then
		rawset(os, "time", BR.real_time)
		BR.real_time = nil
	end
end

-- The bridge's transport: every transfer of the bridge runtime's goes to its
-- list (and the TLS self-check's decoy bundle is refused at once, as the
-- runtime does); the box's go over HTTPS to the fake.
function BR.install_transport(T, boxc4)
	fake.set_url_transport(function(t, runtime)
		if runtime == boxc4 then
			T:start(t, runtime)
			return true
		end
		if tostring(t.options.ssl_cabundle or ""):find("decoy", 1, true) then
			table.insert(runtime.decoy_transfers, t)
			t:done(60, "SSL peer certificate or SSH remote key was not OK")
			return
		end
		table.insert(runtime.transfers, t)
	end)
end

-- Answer every open transfer of the bridge driver as the Hue Bridge does.
-- Returns how many it answered.
function BR.serve(S)
	local answered = 0
	for i = S.first, #S.bc4.transfers do
		local t = S.bc4.transfers[i]
		if not t.finished and not t.streaming then
			answered = answered + 1
			assert(answered < 2000, "the bridge driver keeps opening transfers: " .. tostring(t.url))
			fake.as(S.bridge, function()
				local path = t.url:match("^https://[^/]+(/.*)$") or t.url
				if path:find("^/eventstream/clip/v2") then
					t:respond_headers(200, {})
					t.streaming = true
					S.stream = t
				elseif path == "/api/0/config" then
					t.finished = true
					t:respond(200, '{"bridgeid":"' .. BR.HUE_ID:upper() .. '","modelid":"BSB003"}')
				elseif path == "/clip/v2/resource/bridge" then
					t.finished = true
					t:respond(200, '{"errors":[],"data":[{"bridge_id":"' .. BR.HUE_ID .. '"}]}')
				elseif t.method == "PUT" then
					t.finished = true
					S.puts[#S.puts + 1] = { url = t.url, data = t.data, at = S.bc4.now_ms }
					-- A suite's own answer first (the restore suites' scenes, #613):
					-- a status other than 200 is answered with a not-found body.
					local status = S.on_put and S.on_put(S, path, json.decode(t.data or "") or {}) or 200
					if status ~= 200 then
						t:respond(status, '{"errors":[{"description":"Not Found"}],"data":[]}')
						return
					end
					local rid = path:match("^/clip/v2/resource/light/([%w%-]+)$")
					if rid and S.view and S.view[rid] then
						BR.put_light(S, rid, json.decode(t.data or "") or {})
					end
					local grouped = path:match("^/clip/v2/resource/grouped_light/([%w%-]+)$")
					if grouped == BR.ZONE_GROUPED and S.view then
						BR.put_group(S, json.decode(t.data or "") or {})
					end
					t:respond(200, '{"data":[],"errors":[]}')
				else
					local kind = assert(path:match("^/clip/v2/resource/([%w_]+)$"), "unexpected " .. t.method .. " " .. t.url)
					t.finished = true
					local own = S.body_of and S.body_of(S, kind)
					if own then
						t:respond(200, own)
					elseif kind == "light" and S.view then
						S.light_gets = (S.light_gets or 0) + 1
						t:respond(200, BR.light_body(S))
					else
						t:respond(200, S.bodies[kind] or BR.EMPTY)
					end
				end
			end)
		end
	end
	while S.first <= #S.bc4.transfers and S.bc4.transfers[S.first].finished do
		S.first = S.first + 1
	end
	return answered
end

function BR.settle(S)
	for _ = 1, 100 do
		local moved = BR.serve(S) + fake.pump()
		if S.echoes and #S.echoes > 0 then
			local list = S.echoes
			S.echoes = {}
			for _, container in ipairs(list) do
				BR.push(S, container)
			end
			moved = moved + #list
		end
		if moved == 0 then
			return
		end
	end
	error("the drivers never settle")
end

-- A Hue event container on the bridge's stream, as the bridge sends it.
function BR.push(S, container)
	assert(S.stream, "the bridge has no event stream open")
	S.event_n = S.event_n + 1
	fake.as(S.bridge, function()
		S.stream:chunk("id: " .. (100 + S.event_n) .. ":0\ndata: " .. container .. "\n\n")
	end)
end

function BR.event(S, container)
	BR.push(S, container)
	BR.settle(S)
end

-- The fake bridge's lamps (#602, AF10): S.view[rid] the CLIP v2 light object
-- it serves (the fixture's at the start), S.output[rid] what the lamp shows:
-- { on, brightness } of the view it last took, or "tv" (the TV's frames, and
-- the last of them after the stream until a command reaches the lamp);
-- S.streaming[rid] while its area streams.
function BR.lamps(S)
	local E = require("fixtures.hue_entertainment")
	S.view, S.order, S.output, S.streaming, S.key_of, S.echoes = {}, {}, {}, {}, {}, {}
	for key, rid in pairs(E.rids) do
		S.key_of[rid] = key
	end
	for _, item in ipairs(json.decode(E.light).data) do
		S.view[item.id] = item
		S.order[#S.order + 1] = item.id
		S.output[item.id] = BR.shown(item)
	end
	-- The TV Strip is a gradient lightstrip (the house's lamp, N2): two points
	-- [assumed: CLIP v2's light.gradient shape, AM26].
	S.view[E.rids.tv_strip].gradient = { mode = "interpolated_palette",
		points = { { color = { xy = { x = 0.2, y = 0.3 } } }, { color = { xy = { x = 0.6, y = 0.35 } } } } }
end

function BR.shown(item)
	return { on = item.on and item.on.on == true, brightness = item.dimming and tonumber(item.dimming.brightness) }
end

function BR.light_body(S)
	local data = {}
	for i, rid in ipairs(S.order) do
		data[i] = S.view[rid]
	end
	return json.encode({ errors = {}, data = data })
end

-- A PUT to a lamp: the view always takes it; the lamp only when it does not
-- stream (AF10); Hue echoes a change of a lamp that does not stream, and of
-- one that streams only while S.view_events (N1, AM26).
function BR.put_light(S, rid, body)
	local E = require("fixtures.hue_entertainment")
	local v, change = S.view[rid], {}
	if type(body.on) == "table" and body.on.on ~= nil then
		v.on = { on = body.on.on }
		change.on = body.on.on
	end
	if type(body.dimming) == "table" and tonumber(body.dimming.brightness) then
		v.dimming.brightness = tonumber(body.dimming.brightness)
		change.brightness = v.dimming.brightness
	end
	if type(body.color) == "table" and type(body.color.xy) == "table" then
		v.color.xy = { x = body.color.xy.x, y = body.color.xy.y }
		change.x, change.y = body.color.xy.x, body.color.xy.y
	elseif type(body.color_temperature) == "table" and tonumber(body.color_temperature.mirek) then
		v.color_temperature.mirek = tonumber(body.color_temperature.mirek)
		change.mirek = v.color_temperature.mirek
	end
	if not S.streaming[rid] then
		S.output[rid] = BR.shown(v)
	end
	if next(change) and (not S.streaming[rid] or S.view_events) then
		S.echoes[#S.echoes + 1] = E.events.lamp_state({ [S.key_of[rid]] = change })
	end
end

-- A PUT to the zone's grouped_light: each of its lamps as BR.put_light (a
-- streaming one takes it in its view only, AF10; PB6 assumed for a group).
function BR.put_group(S, body)
	local E = require("fixtures.hue_entertainment")
	for _, key in ipairs({ "tv_left", "desk" }) do
		BR.put_light(S, E.rids[key], body)
	end
end

-- A change made in the Hue app (or by a Hue automation) to lamp `key`: the
-- view takes it, the lamp too unless it streams; the event as BR.put_light.
function BR.hue_change(S, key, change)
	local E = require("fixtures.hue_entertainment")
	local body = { on = change.on ~= nil and { on = change.on } or nil,
		dimming = change.brightness and { brightness = change.brightness } or nil }
	BR.put_light(S, E.rids[key], body)
	BR.settle(S)
end

-- How many PUTs after the n-th went to lamp `key`, and the last one's body.
function BR.puts_to(S, n, key)
	local E = require("fixtures.hue_entertainment")
	local count, last = 0, nil
	for i = (n or 0) + 1, #S.puts do
		if tostring(S.puts[i].url):find(E.rids[key], 1, true) then
			count = count + 1
			last = json.decode(S.puts[i].data or "") or {}
		end
	end
	return count, last
end

-- Time on for all of them: the box's fake clock, the box, the bridge and the
-- light, in steps, the messages and the bridge's transfers settled each time.
function BR.tick(S, ms, every)
	every = every or 1000
	local left = ms
	while left > 0 do
		local d = math.min(every, left)
		RG.advance_box(S.box, d)
		S.c4.advance(d)
		BR.settle(S)
		S.bc4.advance(d)
		BR.settle(S)
		S.lc4.advance(d)
		BR.settle(S)
		BR.hue_follow(S)
		-- A suite's own Hue at each step (the restore suites' dynamic scene).
		if S.each_step then
			S.each_step(S, d)
			BR.settle(S)
		end
		left = left - d
	end
end

-- What Hue does with the box's stream, played as the box's own state changes:
-- the area goes active and its lamps stream when the box syncs, and goes
-- inactive and the lamps read normal when it stops, with no report of an end
-- state (AF10): each lamp keeps showing the TV's last frame until a command
-- reaches it. Called after each step of BR.tick while S.follow is set.
function BR.hue_follow(S)
	if not S.follow then
		return
	end
	local E = require("fixtures.hue_entertainment")
	local syncing = lookup_path(fb.state(S.box), "execution.syncActive") == true
	if syncing == S.hue_streaming then
		return
	end
	S.hue_streaming = syncing
	S.stream_changes = (S.stream_changes or 0) + 1
	for _, key in ipairs(E.tv_lamps) do
		local rid = E.rids[key]
		S.streaming[rid] = syncing or nil
		S.view[rid].mode = syncing and "streaming" or "normal"
		if syncing then
			S.output[rid] = "tv"
		end
	end
	if syncing then
		BR.event(S, E.events.area_status("tv", "active"))
		BR.event(S, E.events.lamp_mode(E.tv_lamps, "streaming"))
	else
		BR.event(S, E.events.area_status("tv", "inactive"))
		BR.event(S, E.events.lamp_mode(E.tv_lamps, "normal"))
	end
end

-- An older box (#613, DD25, RC108): what a box of beta 8 tells the bridge,
-- which never says `sessions` or `room` and sends no HUE_SYNCBOX_ROOM, played
-- at the bridge's door while S.older is set, so the box driver itself runs
-- unchanged. Its area is never session-managed: #602's per-stop put-back
-- applies.
function BR.older_box(S)
	local real = S.bridge.ExecuteCommand
	S.dropped_rooms = 0
	S.bridge.ExecuteCommand = function(command, params)
		if S.older and command == "HUE_SYNCBOX_ROOM" then
			S.dropped_rooms = S.dropped_rooms + 1
			return
		end
		if S.older and (command == "HUE_SYNCBOX_HELLO" or command == "HUE_SYNCBOX_STATE") and type(params) == "table" then
			params.sessions, params.room = nil, nil
		end
		return real(command, params)
	end
end

-- The put-back's fades (#613, 2.8): the bridge's properties Lights Come Up
-- Over (10 s) for a body that ends on, Lights Fade Away Over (5 s) for one
-- that ends off, #602's per-stop put-back included (it was PB3's 3 s).
BR.UP_MS, BR.AWAY_MS = 10000, 5000

function BR.faded(b)
	if type(b) ~= "table" or type(b.dynamics) ~= "table" then
		return false
	end
	local off = type(b.on) == "table" and b.on.on == false
	return b.dynamics.duration == (off and BR.AWAY_MS or BR.UP_MS)
end

-- opts: older_box (true: BR.older_box from the start; false: installed, off), setup(S) (before the drivers load: the
-- suite's own Hue), bridge_setup(S) (the bridge loaded, before its late init).
function BR.start(box, opts)
	opts = opts or {}
	local S = { box = box, first = 1, puts = {}, bodies = BR.bodies(), event_n = 0 }
	BR.lamps(S)
	if opts.setup then
		opts.setup(S)
	end
	local T = new_transport({ box = box })
	S.T = T
	S.denv = fake.load_driver("hue_syncbox", {}, { device_id = BOX_DEVICE })
	S.c4 = S.denv.C4
	S.light = fake.load_driver("hue_light", {}, { device_id = BR.LIGHT_ID })
	S.lc4 = S.light.C4
	S.bridge = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
		["Bridge IP Address"] = BR.IP })
	S.bc4 = S.bridge.C4
	if opts.older_box ~= nil then
		S.older = opts.older_box == true
		BR.older_box(S)
	end
	BR.install_transport(T, S.c4)
	S.bc4.now_ms = S4.at(12, 0)
	BR.follow_clock(S)
	S.bc4.persist.hue_app_key = "<key>"
	S.bc4.persist.hue_bridge_id = BR.HUE_ID
	if opts.bridge_setup then
		opts.bridge_setup(S)
	end
	-- The zone light and the scene of BR.bodies, as Composer's devices.
	fake.add_device(BR.ZONE_DEVICE, { name = "TV Zone", driver = "hue_light.c4z", proxy = "light_v2", room_id = ROOM })
	fake.add_device(BR.SCENE_DEVICE, { name = "Movie", driver = "hue_scene.c4z", proxy = false, room_id = ROOM })
	S.bc4.persist.hue_zone_lights = { [BR.ZONE] = { device_id = BR.ZONE_DEVICE, name = "TV Zone" } }
	S.bc4.persist.hue_scenes = { [BR.SCENE] = { device_id = BR.SCENE_DEVICE, name = "Movie", group_rid = BR.ZONE } }
	fake.as(S.bridge, S.bridge.OnDriverLateInit, "DIT_STARTUP")
	BR.settle(S)
	fake.as(S.bridge, function() S.bc4.advance(2500) end)
	BR.settle(S)
	if not check("bridge: the Hue Bridge driver is paired", S.bridge.Properties["Status"] == "Paired",
		S.bridge.Properties["Status"]) then
		return nil, S
	end
	fake.pair(S.bridge, S.light, { light_id = BR.LIGHT_ID, bind = false })
	fake.pair(S.bridge, S.denv, { light_id = BOX_DEVICE, bind = false })
	table.insert(S.bc4.bindings, { provider = S.bc4.device_id, provider_binding = 2, consumer = BOX_DEVICE,
		consumer_binding = 1, class = "HUE_SYNCBOX" })
	-- The zone light of BR.bodies is bound as Composer binds one (#602, AC120).
	table.insert(S.bc4.bindings, { provider = S.bc4.device_id, provider_binding = 1, consumer = BR.ZONE_DEVICE,
		consumer_binding = 1, class = "HUE_BRIDGE" })
	-- The lamp's Hue Light: added from the bridge as the dealer does.
	S.as_bridge = function(fn, ...) return fake.as(S.bridge, fn, ...) end
	S.as = function(fn, ...) return fake.as(S.denv, fn, ...) end
	fake.as(S.bridge, S.bridge.ExecuteCommand, "LUA_ACTION", { ACTION = "Add From Hue",
		What = "light:" .. require("fixtures.hue_entertainment").rids.tv_left, Room = tostring(ROOM) })
	BR.settle(S)
	fake.as(S.light, S.light.OnDriverLateInit, "DIT_ADDING")
	BR.settle(S)
	-- The box: the project of an in-line box (the Apple TV on HDMI 1), the
	-- transport, paired by the button, routed to HDMI 1.
	S4.project({ clock = S4.at(12, 0) })(S.c4, S.denv)
	S.as(S.denv.OnDriverInit, "DIT_STARTUP")
	S.as(S.denv.OnDriverLateInit, "DIT_STARTUP")
	if not S.as(pair, S.denv, S.c4, box, CFG.address, T, "bridge") then
		return nil, S
	end
	BR.tick(S, 6000)
	S.as(director, S.denv, "SET_INPUT", video_input(1))
	BR.tick(S, 8000)
	return T, S
end

-- The messages the box sent the bridge after the m-th SendToDevice, as a list
-- of { command, params }.
function BR.box_said(S, m, command)
	local out = {}
	for i = (m or 0) + 1, #S.c4.sent do
		local x = S.c4.sent[i]
		if x.id == S.bc4.device_id and (command == nil or x.command == command) then
			out[#out + 1] = x
		end
	end
	return out
end

-- The HUE_STATE messages the bridge sent the light after the m-th message.
function BR.light_states(S, m)
	local out = {}
	for i = (m or 0) + 1, #S.bc4.sent do
		local x = S.bc4.sent[i]
		if x.id == BR.LIGHT_ID and x.command == "HUE_STATE" then
			out[#out + 1] = x.params
		end
	end
	return out
end

-- Whether any of them says the lamp no longer streams.
function BR.told_not_streaming(S, m)
	for _, p in ipairs(BR.light_states(S, m)) do
		if p.streaming == "false" then
			return true
		end
	end
	return false
end

-- The PUTs of the bridge's lamps after the n-th (S.puts), as one line.
function BR.put_urls(S, n)
	local out = {}
	for i = (n or 0) + 1, #S.puts do
		out[#out + 1] = tostring(S.puts[i].url):match("/clip/v2/resource/(.*)$") or S.puts[i].url
	end
	return #out > 0 and table.concat(out, ", ") or "none"
end

-- The light's Status says it follows the TV, under the box's name.
local SYNCING_LABEL = "Syncing with the TV (Living Room Sync Box)"

function BR.tick_bridge_only(S, ms, every)
	every = every or 1000
	local left = ms
	while left > 0 do
		local d = math.min(every, left)
		S.bc4.advance(d)
		BR.settle(S)
		S.lc4.advance(d)
		BR.settle(S)
		left = left - d
	end
end

suite("resync-bridge", function()
	local box = CFG.routing.resync_bridge
	if not box then
		return skip("resync with the bridge", "E2E_ROUTING has no resync_bridge box")
	end
	-- The keep window and its cap belong to #602's per-stop put-back, which
	-- since #613 applies to an area no session manages (DD25): an older box
	-- (BR.older_box), whose stops still put the lamps back. The room session
	-- of a box that says `sessions` is the restore suites'.
	local T, S = BR.start(box, { older_box = true })
	if not T then
		return
	end
	local E = require("fixtures.hue_entertainment")
	S.follow = true
	S.hue_streaming = false
	-- The lamps stream while the box syncs: the area is active, the light says so.
	BR.tick(S, 3000)
	eq("the bridge: the light follows the TV from the first sync", SYNCING_LABEL, S.light.Properties["Status"])
	local hellos = BR.box_said(S, 0, "HUE_SYNCBOX_HELLO")
	check("the bridge: the box said hello with its keeping flag", #hellos >= 1 and hellos[1].params.keeping ~= nil,
		#hellos)
	local function settle_all()
		BR.tick(S, 70000, 5000)
	end
	settle_all()

	-- K1 and K24: a resync of 3 s. The box says keeping true (it did from the
	-- arming), the lamps keep their label, no put-back. A command to a kept
	-- lamp is refused as before #602 (PB12, 2026-12-05): the light says Not
	-- changed and passes the HUE_SET on to the bridge, which notes it for the
	-- late window (PB11) and sends nothing to Hue.
	local m, bm, pn = #S.c4.sent, #S.bc4.sent, #S.puts
	local n = #T.history
	fb.event(box, "resync", { input = 1, down_ms = 3000, specs = RESYNC_DV })
	local labels_held = true
	local to_bridge, refused = 0, nil
	for i = 1, 16 do
		BR.tick(S, 1000)
		labels_held = labels_held and S.light.Properties["Status"] == SYNCING_LABEL
		if i == 3 then
			-- Hue says the area stopped and the lamps are normal: the keep window.
			check("the bridge: in the hold Hue reports the area stopped (the fake box's sync ended)",
				S.hue_streaming == false)
			S.as_bridge(S.bridge.ExecuteCommand, "HUE_SET", { rid = E.rids.tv_left, on = "true", brightness = "30" })
			BR.settle(S)
			local sent_before, lm = #S.lc4.sent, #S.lc4.calls
			fake.as(S.light, S.light.ReceivedFromProxy, 5001, "SET_BRIGHTNESS_TARGET",
				{ LIGHT_BRIGHTNESS_TARGET = "30", RATE = "0" })
			BR.settle(S)
			for j = sent_before + 1, #S.lc4.sent do
				if S.lc4.sent[j].command == "HUE_SET" or S.lc4.sent[j].command == "HUE_DIM" then
					to_bridge = to_bridge + 1
				end
			end
			refused = said(S.lc4, lm, "^Not changed")
		end
	end
	check("the bridge: the lamps' device read the box's name all through the hold and after", labels_held,
		S.light.Properties["Status"])
	eq("the bridge: a slider move on the kept lamp's device is passed on to the bridge (PB11)", 1, to_bridge)
	eq("the bridge: ... and its Last Action says the lamp follows the TV (PB12, PB6b)", "Not changed: the lamp "
		.. "follows the TV while it syncs (Living Room Sync Box)", refused)
	local others = 0
	for _, key in ipairs(E.tv_lamps) do
		others = others + BR.puts_to(S, pn, key)
	end
	eq("the bridge: nothing went to the lamps in the hold or after the resume, the commands included (PB12)", 0,
		others)
	check("the bridge: the lamps' device was never told it stopped streaming", not BR.told_not_streaming(S, bm))
	local kept_msgs = BR.box_said(S, m, "HUE_SYNCBOX_STATE")
	check("the bridge: the box's STATE messages said keeping true all through", #kept_msgs >= 1, #kept_msgs)
	local never_false = true
	for _, x in ipairs(kept_msgs) do
		never_false = never_false and x.params.keeping == "true"
	end
	check("the bridge: ... none said keeping false while the guard held", never_false)
	eq("the bridge: the box resumed with one PUT /execution", 1, RG.starts(T, n))
	eq("the bridge: the sync is back (the area streams again)", true, S.hue_streaming)
	eq("the bridge: the light follows the TV again", SYNCING_LABEL, S.light.Properties["Status"])
	settle_all()

	-- K3 and K40: a person's Stop Sync in the hold ends the keep: the box says
	-- keeping false, the label goes at once and the put-back follows.
	m, bm, pn = #S.c4.sent, #S.bc4.sent, #S.puts
	fb.event(box, "resync", { input = 1, down_ms = 12000, specs = RESYNC_SDR })
	BR.tick(S, 4000)
	eq("a person's stop in the hold: the label holds before it", SYNCING_LABEL, S.light.Properties["Status"])
	S.as(S4.command, S.denv, "Stop Sync", {})
	BR.tick(S, 1000)
	local states = BR.box_said(S, m, "HUE_SYNCBOX_STATE")
	check("a person's stop in the hold: the box tells the bridge keeping false", states[#states] ~= nil
		and states[#states].params.keeping == "false", states[#states] and json.encode(states[#states].params))
	BR.tick(S, 8000)
	check("a person's stop in the hold: the put-back went out", #S.puts > pn, BR.put_urls(S, pn))
	-- #602 (PB1, PB3, 2026-12-05): every lamp that streamed gets one faded PUT
	-- of its state from before the sync, though the bridge's view already reads
	-- it, so none keeps the TV's last frame (AF10); tv_left's commands of the
	-- earlier hold are long out of the late window (PB11), so it gets its 60 %;
	-- tv_right (off before the sync) a bare off. The fades are the bridge's
	-- properties since #613 (BR.faded: 10 s up, 5 s away).
	for _, key in ipairs(E.tv_lamps) do
		check("a person's stop in the hold: " .. key .. " is put back (PB3)", (BR.puts_to(S, pn, key)) >= 1
			and S.output[E.rids[key]] ~= "tv", BR.put_urls(S, pn))
	end
	local _, left = BR.puts_to(S, pn, "tv_left")
	check("a person's stop in the hold: tv_left gets its state from before the sync, faded (PB1, PB3)",
		type(left) == "table" and type(left.dimming) == "table" and math.floor(tonumber(left.dimming.brightness) + 0.5)
		== 60 and BR.faded(left), json.encode(left or {}))
	local _, right = BR.puts_to(S, pn, "tv_right")
	check("a person's stop in the hold: tv_right, off before the sync, gets a bare off, faded", type(right) == "table"
		and type(right.on) == "table" and right.on.on == false and right.dimming == nil and BR.faded(right),
		json.encode(right or {}))
	check("a person's stop in the hold: the lamps' device is told the stream ended", BR.told_not_streaming(S, bm))
	check("a person's stop in the hold: the label is gone", tostring(S.light.Properties["Status"])
		:find("Syncing with the TV", 1, true) == nil, S.light.Properties["Status"])
	BR.tick(S, 30000, 5000)
	S.as(S4.command, S.denv, "Start Sync", {})
	BR.tick(S, 10000)
	eq("after the stop: Start Sync, the lamps follow the TV again", SYNCING_LABEL, S.light.Properties["Status"])
	settle_all()

	-- K6: a resync longer than the hold. The box lets go at the hold (keeping
	-- false), the put-back follows at the next 3 s, well inside the cap's
	-- 25 s; the link returning starts the sync again and the label returns.
	m, pn = #S.c4.sent, #S.puts
	fb.event(box, "resync", { input = 1, down_ms = 40000, specs = RESYNC_DV })
	local first_put, false_at
	for i = 1, 36 do
		BR.tick(S, 1000)
		if not first_put and #S.puts > pn then
			first_put = i
		end
		if not false_at then
			local st = BR.box_said(S, m, "HUE_SYNCBOX_STATE")
			if st[#st] and st[#st].params.keeping == "false" then
				false_at = i
			end
		end
	end
	check("a resync past the hold: the box said keeping false at about the hold (18 to 24 s)", false_at ~= nil
		and false_at >= 18 and false_at <= 24, tostring(false_at))
	check("a resync past the hold: the put-back went out after the release, inside the cap (20 to 28 s)",
		first_put ~= nil and first_put >= 20 and first_put <= 28, tostring(first_put))
	BR.tick(S, 20000)
	eq("a resync past the hold: the sync is back when the link returns", true, S.hue_streaming)
	eq("a resync past the hold: the lamps follow the TV again", SYNCING_LABEL, S.light.Properties["Status"])
	settle_all()

	-- The cap: a box that goes silent while it keeps (its keeping true is the
	-- last the bridge heard) cannot hold the lamps past 25 s from the stop.
	-- Only the bridge's clock runs here: the box does not speak.
	pn = #S.puts
	local state_before = #S.bc4.sent
	fb.event(box, "resync", { input = 1, down_ms = 3000, specs = RESYNC_SDR })
	BR.tick(S, 2000)
	check("the cap: the area stopped (Hue)", S.hue_streaming == false)
	S.follow = false
	local silent_from = #S.c4.sent
	BR.tick_bridge_only(S, 20000)
	eq("the cap: at 22 s the label still holds", SYNCING_LABEL, S.light.Properties["Status"])
	eq("the cap: ... and no put-back yet", pn, #S.puts)
	BR.tick_bridge_only(S, 8000)
	eq("the cap: the box said nothing meanwhile", 0, #BR.box_said(S, silent_from))
	check("the cap: after 25 s the label is gone", tostring(S.light.Properties["Status"])
		:find("Syncing with the TV", 1, true) == nil, S.light.Properties["Status"])
	check("the cap: the lamps' device was told the stream ended", BR.told_not_streaming(S, state_before))
	BR.tick_bridge_only(S, 5000)
	check("the cap: the put-back follows 3 s after the keep ends", #S.puts > pn, BR.put_urls(S, pn))
	T:close()
end)

-- The box rests awake (#602) -------------------------------------------------------------------
--
-- docs/syncbox-awake-design.md sections 3 to 8 end to end, on the resync
-- groups' clock (the fake's moves only by RG.tick, so a cure's 3 s of sleep
-- are the driver's 3 s): the box stuck with no picture after a wake on
-- another input (the fake's option stuck_input, SB132, as on the house), the
-- sequence (7.4, AD13 of 2026-12-05) at the at-risk bound of 10 s (5.3, SR0):
-- the re-seat, which heals the box when the fake's reseat_heals is on (SB133)
-- and else is followed 10 s later by the cure, a press folded into the cure,
-- Room Off during it (no wake in line, R5; the wake alone on a second output),
-- Fix Sync Picture as the Composer action and as the programming command
-- (7.7), the plan stop (8.4) and a setting the Hue Sync app turns back on
-- (4.9).

local AW = {}

-- The PUT /execution bodies after the n-th transfer that `pred` accepts.
function AW.puts_where(T, n, pred)
	local out = {}
	for _, p in ipairs(S4.puts(T, n, "/execution")) do
		if pred(p.body, p) then
			out[#out + 1] = p
		end
	end
	return out
end

function AW.is_sleep(b, p)
	return b.mode == "powersave" and #top_keys(p.data) == 1
end

function AW.is_wake(b, p)
	return b.hdmiActive == true and #top_keys(p.data) == 1
end

-- Tick (1 s steps) until a PUT after n satisfies pred; the PUT and the
-- driver's clock then, or nil.
function AW.until_put(T, c4, box, n, pred, max_ms)
	local hit
	RG.until_(c4, box, function()
		hit = AW.puts_where(T, n, pred)[1]
		return hit ~= nil
	end, max_ms)
	return hit, c4.now_ms
end

-- The events fired after the e-th among `ids` (a list), as one text.
function AW.fired_of(c4, e, ids)
	local out = {}
	for i = e + 1, #c4.events_fired do
		for _, id in ipairs(ids) do
			if c4.events_fired[i] == id then
				out[#out + 1] = tostring(id)
			end
		end
	end
	return #out > 0 and table.concat(out, ",") or "none"
end

-- The box's sync events and those a cure must never raise (7.5, AC103):
-- Sync Started, Stopped, Mode Changed, Powered On, Power Save, Sync
-- Interrupted, Resumed, Sync Ready and Sync Not Ready.
AW.CURE_SILENT = { 1, 2, 3, 9, 10, 13, 14, 16, 17 }

-- The box awake on HDMI 2 after a sleep there (#602 5.3): its button moves it
-- from HDMI 1 at rest, the Hue Sync app turns it off (AF8), keep-awake wakes it
-- (4.4, class outside). `read_first`: wait for a read of HDMI 2 before the
-- sleep (in line, where nothing puts it back at rest, R4), so the driver's
-- seat record says it slept on HDMI 2; without it (a second output, where a
-- read would put it back) the box sleeps before the driver sees HDMI 2. Then
-- HDMI 1 is at risk for the driver, and stuck for the fake.
function AW.asleep_elsewhere(T, c4, box, denv, what, read_first)
	fb.event(box, "button_press", {})
	if read_first then
		local seen = RG.until_(c4, box, function() return S4.var(c4, "HDMI_INPUT") == "2" end, 70000)
		check(what .. ": the driver reads the box on HDMI 2", seen, S4.var(c4, "HDMI_INPUT"))
	end
	local m, n = #c4.calls, #T.history
	fb.event(box, "app_power", { state = "off" })
	RG.tick(c4, box, 2000)
	box_is(what .. ": the Hue Sync app turned it off", box, { { "execution.mode", "powersave" } })
	local woke = RG.until_(c4, box, function()
		return lookup_path(fb.state(box), "execution.hdmiActive") == true
	end, 100000)
	check(what .. ": keep-awake wakes the box (4.4, outside: after 10 s and two asleep reads)", woke,
		fake.last_action(denv))
	-- The first wake of the hour is said, at the read that shows the box
	-- awake; the next ones of the same class are counted into one line an
	-- hour (4.10).
	RG.until_(c4, box, function() return S4.var(c4, "POWER") == "on" end, 15000)
	RG.tick(c4, box, 2000)
	local text = said(c4, m, "^Woke the sync box from power save")
	check(what .. ": Last Action says why, once an hour", text == nil or text == "Woke the sync box from power save "
		.. "(it was turned off outside Control4)", text)
	local wakes = AW.puts_where(T, n, function(b) return b.hdmiActive ~= nil end)
	check(what .. ": the wake is {\"hdmiActive\": true} alone", #wakes == 1 and AW.is_wake(wakes[1].body, wakes[1]),
		RG.put_text(T, n))
	RG.tick(c4, box, 3000)
	return text
end

-- The re-seat's away write: an hdmiSource alone, to an input that is not
-- HDMI 1 (the wired input of these suites).
function AW.is_away(b, p)
	return type(b.hdmiSource) == "string" and b.hdmiSource ~= "input1" and #top_keys(p.data) == 1
end

-- The first PUT /execution after the n-th transfer, from the `from`-th on,
-- that `pred` accepts: its index and the PUT, or nil.
function AW.index_where(T, n, pred, from)
	for i, p in ipairs(S4.puts(T, n, "/execution")) do
		if i > (from or 0) and pred(p.body, p) then
			return i, p
		end
	end
	return nil
end

-- The re-seat after the n-th transfer (7.4 step 3): ticks until its away
-- write, then until the write back to HDMI 1 that follows it. The away
-- write's index (AW.away_at its clock, AW.away its PUT), and the back write
-- and its clock, or nil.
function AW.reseat(T, c4, box, n, max_ms)
	local away_i, away, back
	AW.away, AW.away_at = nil, nil
	RG.until_(c4, box, function()
		away_i, away = AW.index_where(T, n, AW.is_away)
		return away_i ~= nil
	end, max_ms or 30000)
	if not away_i then
		return nil
	end
	AW.away, AW.away_at = away, c4.now_ms
	RG.until_(c4, box, function()
		local _
		_, back = AW.index_where(T, n, function(b, p)
			return b.hdmiSource == "input1" and #top_keys(p.data) == 1
		end, away_i)
		return back ~= nil
	end, 10000)
	return away_i, back, back and c4.now_ms or nil
end

-- A start into the at-risk HDMI 1 (`act` routes it), repaired at the at-risk
-- bound (SR0) by the sequence (7.4, AD13): the re-seat 10 s after the start,
-- which the fake's stuck input does not heal (reseat_heals off), then the
-- cure 10 s after the box is back on HDMI 1; checked step by step. `fold`: a
-- Sync Brighter press as soon as the cure's sleep is out (7.4 step 5.7,
-- AC112). Returns the sleep's index among the PUT bodies after the start's
-- transfer n, or nil.
function AW.cured_start(T, c4, box, denv, what, act, fold)
	local n, m = #T.history, #c4.calls
	local before = lookup_path(fb.state(box), "execution.brightness")
	act()
	local start, start_at = AW.until_put(T, c4, box, n, function(b)
		return b.syncActive == true or SYNC_MODES[b.mode] ~= nil
	end, 20000)
	if not check(what .. ": the start goes out", start ~= nil, RG.put_text(T, n)) then
		return nil
	end
	RG.tick(c4, box, 2000)
	box_is(what .. ": the box syncs with no picture (stuck, SB132)", box, { { "execution.syncActive", true },
		{ "execution.hdmiSource", "input1" }, { "hdmi.videoSyncSupported", false }, { "hdmi.input1.status", "plugged" } })
	local e, k = #c4.events_fired, #log_lines
	local ready = S4.var(c4, "SYNC_READY")
	local away_i, back, back_at = AW.reseat(T, c4, box, n)
	local away_at = AW.away_at
	if not check(what .. ": the re-seat's away write goes out first", away_i ~= nil, RG.put_text(T, n)) then
		return nil
	end
	local after = (away_at - start_at) / 1000
	check(what .. ": the re-seat comes about 10 s after the start (at-risk bound; 8 to 16 s)", after >= 8
		and after <= 16, after)
	check(what .. ": then back to HDMI 1, alone, about a second later", back ~= nil and back_at - away_at <= 4000,
		RG.put_text(T, n))
	eq(what .. ": no power save during the re-seat", 0, #AW.puts_where(T, n, AW.is_sleep))
	local sleep, sleep_at = AW.until_put(T, c4, box, n, AW.is_sleep, 30000)
	if not check(what .. ": the cure's sleep goes out (the re-seat did not heal it)", sleep ~= nil,
		RG.put_text(T, n)) then
		return nil
	end
	after = (sleep_at - (back_at or away_at)) / 1000
	check(what .. ": the cure comes about 10 s after the box is back on HDMI 1 (RESEAT_WAIT_MS; 9 to 16 s)",
		after >= 9 and after <= 16, after)
	if fold then
		S4.press(denv, S4.BUTTONS.brighter)
	end
	local pictured = RG.until_(c4, box, function()
		local doc = fb.state(box)
		return lookup_path(doc, "execution.syncActive") == true and lookup_path(doc, "hdmi.videoSyncSupported") == true
	end, 30000)
	RG.tick(c4, box, 4000)
	check(what .. ": the picture is back", pictured, RG.put_text(T, n))
	local bodies = RG.bodies(T, n)
	local seq = {}
	for i, b in ipairs(bodies) do
		if b.mode == "powersave" then
			seq[#seq + 1] = { i = i, b = b }
			local wake, again = bodies[i + 1] or {}, bodies[i + 2] or {}
			check(what .. ": the sleep alone, then the wake alone", AW.is_sleep(b, S4.puts(T, n, "/execution")[i])
				and wake.hdmiActive == true and #top_keys(S4.puts(T, n, "/execution")[i + 1].data) == 1,
				RG.put_text(T, n))
			check(what .. ": then the start, with no input", again.syncActive == true and SYNC_MODES[again.mode] ~= nil
				and again.hdmiSource == nil, RG.put_text(T, n))
			if fold then
				eq(what .. ": the press is folded into the cure's start (AC112)", (before or 100) + 10, again.brightness)
			end
		end
	end
	eq(what .. ": one cure", 1, #seq)
	box_is(what .. ": syncing on HDMI 1 with a picture", box, { { "execution.syncActive", true },
		{ "execution.hdmiSource", "input1" }, { "execution.hdmiActive", true }, { "hdmi.videoSyncSupported", true } })
	eq(what .. ": none of the box's sync, power, interruption or ready events fired for the cure (AC103)", "none",
		AW.fired_of(c4, e, AW.CURE_SILENT))
	eq(what .. ": SYNC_READY did not move", ready, S4.var(c4, "SYNC_READY"))
	eq(what .. ": SYNC_ACTIVE still 1, POWER still on", "1,on", S4.var(c4, "SYNC_ACTIVE") .. "," .. S4.var(c4, "POWER"))
	local line = log_holds("HDMI 1 was selected after the box woke on HDMI 2", k)
	check(what .. ": Last Action says the re-seat and the cure (6.4, at risk)", said(c4, m,
		"^HDMI 1 was selected after the box woke on") ~= nil and line ~= nil and line:find("re%-seated the input %(via "
		.. "HDMI %d%), still no picture 10 s later, so put the box in power save for %d+ s and woke it on HDMI 1; "
		.. "picture back after %d+ s") ~= nil, line or fake.last_action(denv))
	return seq[1] and seq[1].i
end

-- Room Off during a cure, once its sleep is out (7.4 step 10, AC100).
function AW.off_in_cure(T, c4, box, what, act, room_off)
	local n = #T.history
	act()
	local sleep = AW.until_put(T, c4, box, n, AW.is_sleep, 40000)
	if not check(what .. ": the cure's sleep goes out", sleep ~= nil, RG.put_text(T, n)) then
		return nil
	end
	-- Room Off inside the cure's sleep: after the read that shows the box
	-- asleep has reached the driver (the cure's 3 s count from it,
	-- syncbox/seat.lua CURE_SLEEP_MS), in quarter-second steps. A transfer's
	-- real duration becomes fake time (tests/helpers/real_url.lua), so on a
	-- loaded machine the sleep's answer and that read land later on the fake
	-- clock; Room Off then must not overtake them.
	local after_sleep
	for i = n + 1, #T.history do
		local h = T.history[i]
		if h.method == "PUT" and tostring(h.path):find("/execution", 1, true) and not after_sleep then
			local b = json.decode(h.data or "") or {}
			if b.mode == "powersave" then
				after_sleep = i
			end
		end
	end
	RG.until_(c4, box, function()
		for i = (after_sleep or n) + 1, #T.history do
			if T.history[i].method == "GET" and T.history[i].settled then
				return true
			end
		end
		return false
	end, 2500, 250)
	local m = #T.history
	room_off()
	RG.tick(c4, box, 15000)
	return n, m
end

suite("awake-inline", function()
	local box = CFG.routing.awake_inline
	if not box then
		return skip("rest awake in line", "E2E_ROUTING has no awake_inline box")
	end
	local T, denv, c4 = RG.start(box, "awake in line")
	if not T then
		return
	end
	fb.event(box, "option", { name = "stuck_input", value = true })
	-- A stuck input the re-seat does not heal (SB133's 4 times in 12): the
	-- sequence goes on to the cure (7.4, AD13).
	fb.event(box, "option", { name = "reseat_heals", value = false })
	RG.settle(c4, box)
	local first = #T.history

	-- Room Off: the sync stops and the box stays awake (3.1), a minute on too.
	local n = #T.history
	director(denv, "OFF")
	RG.tick(c4, box, 70000, 5000)
	box_is("Room Off: the box rests awake", box, { { "execution.mode", "passthrough" }, { "execution.hdmiActive", true } })
	eq("Room Off: no power save asked", 0, #AW.puts_where(T, n, function(b) return b.mode == "powersave" end))

	-- #603 (docs/syncbox-levels-design.md 4.2, LC12): a brightness Control4
	-- sets with the room off is kept at the next Room On, so the session's
	-- levels leave it out and the press below adds its 10 points to it.
	S4.command(denv, "Set Brightness", { Brightness = "90" })
	local dimmed = RG.until_(c4, box, function() return lookup_path(fb.state(box), "execution.brightness") == 90 end,
		10000)
	check("Set Brightness 90 with the room off: the box shows it", dimmed, lookup_path(fb.state(box),
		"execution.brightness"))
	RG.tick(c4, box, 3000)

	-- A start into an input at risk, cured at 10 s; a Sync Brighter press
	-- during the cure is folded into its start (AC112).
	eq("the first wake of the hour is said", "Woke the sync box from power save (it was turned off outside Control4)",
		AW.asleep_elsewhere(T, c4, box, denv, "the box slept on HDMI 2", true))
	AW.cured_start(T, c4, box, denv, "an at-risk start in line", function()
		director(denv, "ON")
		director(denv, "SET_INPUT", video_input(1))
	end, true)
	RG.settle(c4, box)

	-- Room Off during a cure, in line (R5, AC100): the cure's wake is held
	-- (the TV has just been sent to standby), the box stays asleep, and the
	-- next start through the box wakes it on the input it slept on, in one
	-- PUT with no input; no cure follows (the box slept awake on HDMI 1).
	director(denv, "OFF")
	RG.tick(c4, box, 10000)
	AW.asleep_elsewhere(T, c4, box, denv, "asleep on HDMI 2 again", true)
	local _, m = AW.off_in_cure(T, c4, box, "Room Off during a cure in line", function()
		director(denv, "ON")
		director(denv, "SET_INPUT", video_input(1))
	end, function() director(denv, "OFF") end)
	if m then
		eq("Room Off during a cure in line: no wake goes (R5)", 0, #AW.puts_where(T, m, function(b)
			return b.hdmiActive == true
		end))
		box_is("Room Off during a cure in line: the box stays asleep", box, { { "execution.mode", "powersave" } })
		local held = RG.until_(c4, box, function()
			return tostring(P(denv, "Status")):find("wakes at the next start", 1, true) ~= nil
		end, 60000)
		check("Room Off during a cure in line: Status says it wakes at the next start (4.10)", held, P(denv, "Status"))
		RG.tick(c4, box, 60000, 5000)
		box_is("Room Off during a cure in line: still asleep a minute later", box, { { "execution.mode", "powersave" } })
		local k = #T.history
		director(denv, "ON")
		director(denv, "SET_INPUT", video_input(1))
		RG.until_(c4, box, function() return lookup_path(fb.state(box), "hdmi.videoSyncSupported") == true end, 20000)
		RG.tick(c4, box, 20000)
		local wakes = AW.puts_where(T, k, function(b) return b.hdmiActive == true end)
		local body = wakes[1] and wakes[1].body or {}
		check("the next start wakes the box in its start, with no input (5.2)", #wakes == 1 and body.hdmiSource == nil
			and (body.syncActive == true or SYNC_MODES[body.mode] ~= nil), RG.put_text(T, k))
		box_is("the next start: a picture on HDMI 1, no cure", box, { { "execution.syncActive", true },
			{ "execution.hdmiSource", "input1" }, { "hdmi.videoSyncSupported", true } })
		eq("the next start: no cure", 0, #AW.puts_where(T, k, AW.is_sleep))
	end
	RG.settle(c4, box)

	-- The room off, the Hue Sync app turns input 1's auto-sync back on and the
	-- source relinks: the box syncs by itself (SB73). The driver stops it
	-- after two reads, once (8.4, AQ5; AC76), and turns the auto-sync off
	-- again (4.9; AC65). A Start Sync from Control4 with the room off is
	-- never stopped (AC86).
	director(denv, "OFF")
	RG.tick(c4, box, 10000)
	n = #T.history
	local k = #log_lines
	fb.event(box, "app_behavior", { body = '{"input1": {"linkAutoSync": 1}}' })
	fb.event(box, "signal", { input = 1, status = "unplugged" })
	fb.event(box, "signal", { input = 1, status = "linked" })
	eq("an auto-sync with the room off: the box syncs by itself", true, lookup_path(fb.state(box),
		"execution.syncActive"))
	local stopped = RG.until_(c4, box, function()
		return lookup_path(fb.state(box), "execution.syncActive") == false
	end, 75000)
	check("an auto-sync with the room off: stopped by the driver", stopped)
	local stops = AW.puts_where(T, n, function(b) return b.syncActive == false end)
	check("the plan stop: one PUT, {\"syncActive\": false} alone", #stops == 1 and #top_keys(stops[1].data) == 1,
		RG.put_text(T, n))
	RG.tick(c4, box, 10000)
	local line = log_holds("Stopped a sync Control4 did not ask for", k)
	check("the plan stop: Last Action says why", line ~= nil and line:find("is off; it started by itself on HDMI 1)",
		1, true) ~= nil, line or fake.last_action(denv))
	local own = S4.puts(T, n, "/behavior")
	check("the auto-sync turned back on: written 0 again", #own >= 1 and type(own[1].body.input1) == "table"
		and own[1].body.input1.linkAutoSync == 0, own[1] and own[1].data)
	box_is("the auto-sync turned back on: off again", box, { { "behavior.input1.linkAutoSync", 0 } })
	check("the auto-sync turned back on: Last Action says so", log_holds("auto-sync on HDMI 1 off again", k) ~= nil,
		fake.last_action(denv))
	n = #T.history
	S4.command(denv, "Start Sync", {})
	RG.tick(c4, box, 30000, 2000)
	box_is("Start Sync with the room off: Control4's start stands", box, { { "execution.syncActive", true } })
	eq("Start Sync with the room off: never stopped by the driver", 0, #AW.puts_where(T, n, function(b)
		return b.syncActive == false
	end))
	S4.command(denv, "Stop Sync", {})
	RG.tick(c4, box, 8000)
	only_execution("rest awake in line", T, first)
	token_kept(denv, c4, "rest awake in line")
	T:close()
end)

suite("awake-second", function()
	local box = CFG.routing.awake_second
	if not box then
		return skip("rest awake on a second output", "E2E_ROUTING has no awake_second box")
	end
	local project = routing_project(2001)
	local via = { SRC.receiver.proxy, SRC.tv.proxy }
	local function watch(src)
		return selection("watch", src, { src.proxy, via[1], via[2] })
	end
	local T, denv, c4 = routing_start(box, function(c4_)
		c4_.now_ms = S4.at(12, 0)
		project(c4_)
		room_set(watch(SRC.appletv))
	end, "second_output", "awake on a second output")
	if not T then
		return
	end
	fb.event(box, "option", { name = "stuck_input", value = true })
	fb.event(box, "option", { name = "reseat_heals", value = false })
	RG.settle(c4, box)
	local first = #T.history
	local function off()
		room_set(selection("off"))
	end
	local function on()
		room_set(watch(SRC.appletv))
	end
	-- The box asleep on HDMI 2 before the driver saw it there; woken there;
	-- then put back on HDMI 1 at rest, Control4's input (R4, 8.2: a second
	-- output with a room followed), where it is at risk.
	local function stuck(what)
		off()
		RG.tick(c4, box, 10000)
		local m = #c4.calls
		AW.asleep_elsewhere(T, c4, box, denv, what)
		local back = RG.until_(c4, box, function()
			return lookup_path(fb.state(box), "execution.hdmiSource") == "input1"
		end, 75000)
		check(what .. ": at rest the box is put back on HDMI 1 (R4)", back, fake.last_action(denv))
		local told = RG.until_(c4, box, function()
			return said(c4, m, "^The box was moved to HDMI 2 outside Control4") ~= nil
		end, 15000)
		check(what .. ": ... and Last Action says so, once a read shows it", told, fake.last_action(denv))
		RG.tick(c4, box, 5000)
	end

	-- The cure on a stuck start (AC97): automatic on a second output.
	stuck("a second output: the box slept on HDMI 2")
	AW.cured_start(T, c4, box, denv, "an at-risk start on a second output", on)
	RG.settle(c4, box)

	-- Room Off during a cure on a second output (AC100): the wake still goes,
	-- alone, and nothing starts the sync after it; the box rests awake.
	stuck("asleep on HDMI 2 again")
	local _, m = AW.off_in_cure(T, c4, box, "Room Off during a cure on a second output", on, off)
	if m then
		local wakes = AW.puts_where(T, m, function(b) return b.hdmiActive == true end)
		check("Room Off during a cure on a second output: the wake goes, alone", #wakes == 1
			and AW.is_wake(wakes[1].body, wakes[1]), RG.put_text(T, m))
		eq("Room Off during a cure on a second output: no start after it", 0, #AW.puts_where(T, m, function(b)
			return b.syncActive == true or SYNC_MODES[b.mode] ~= nil
		end))
		box_is("Room Off during a cure on a second output: the box rests awake, not syncing", box,
			{ { "execution.hdmiActive", true }, { "execution.mode", "passthrough" } })
	end
	RG.settle(c4, box)

	-- A stuck start the re-seat heals (AC127, SB133's 8 times in 12): HDMI 3
	-- (unplugged, not connected in Composer) for a second, then HDMI 1 again;
	-- no power save at all; the sync stays on.
	fb.event(box, "option", { name = "reseat_heals", value = true })
	stuck("for the re-seat")
	local n, k = #T.history, #log_lines
	on()
	local away_i, back = AW.reseat(T, c4, box, n, 40000)
	check("the re-seat: the away input, HDMI 3 (unplugged, not connected in Composer)", away_i ~= nil
		and AW.away.body.hdmiSource == "input3", RG.put_text(T, n))
	check("the re-seat: then HDMI 1 again", back ~= nil, RG.put_text(T, n))
	local healed = RG.until_(c4, box, function()
		local doc = fb.state(box)
		return lookup_path(doc, "execution.hdmiSource") == "input1" and lookup_path(doc, "hdmi.videoSyncSupported")
			== true
	end, 30000)
	RG.tick(c4, box, 15000)
	check("the re-seat: back on HDMI 1 with a picture", healed, RG.put_text(T, n))
	eq("the re-seat: no power save at all", 0, #AW.puts_where(T, n, function(b) return b.mode == "powersave" end))
	box_is("the re-seat: the sync went on", box, { { "execution.syncActive", true } })
	check("the re-seat: Last Action names it", log_holds("re-seated the input (via HDMI 3); picture back after", k)
		~= nil, fake.last_action(denv))
	fb.event(box, "option", { name = "reseat_heals", value = false })
	RG.settle(c4, box)

	-- Fix Sync Picture, the Composer action (7.7): a person sees a dark
	-- sync before the driver's own verdict and runs it; the re-seat does not
	-- heal this box, so the cure follows 10 s after it is back; the
	-- driver's own sequence does not run as well.
	stuck("for Fix Sync Picture")
	n, k = #T.history, #log_lines
	local calls = #c4.calls
	on()
	local start = AW.until_put(T, c4, box, n, function(b)
		return b.syncActive == true or SYNC_MODES[b.mode] ~= nil
	end, 20000)
	check("Fix Sync Picture: the start goes out", start ~= nil, RG.put_text(T, n))
	RG.tick(c4, box, 2000)
	local acted_at = c4.now_ms
	action(denv, "Fix Sync Picture")
	check("Fix Sync Picture: its first line at once", log_holds("Fix Sync Picture on HDMI 1: re-seating the input, then "
		.. "a short power save and wake if there is still no picture", k) ~= nil and said(c4, calls, "^Fix Sync Picture "
		.. "on HDMI 1") ~= nil, fake.last_action(denv))
	away_i, back = AW.reseat(T, c4, box, n, 10000)
	check("Fix Sync Picture: the re-seat first, within a few seconds, before the driver's own verdict", away_i ~= nil
		and back ~= nil and AW.away_at - acted_at <= 4000, RG.put_text(T, n))
	local sleep = AW.until_put(T, c4, box, n, AW.is_sleep, 30000)
	check("Fix Sync Picture: the cure follows the re-seat that did not heal", sleep ~= nil, RG.put_text(T, n))
	local fixed = RG.until_(c4, box, function()
		return log_holds("Fix Sync Picture on HDMI 1: re-seated the input (via HDMI 3), still no picture 10 s later, so "
			.. "put the box in power save for", k) ~= nil
	end, 40000)
	RG.tick(c4, box, 30000)
	check("Fix Sync Picture: Last Action says what it did", fixed, fake.last_action(denv))
	box_is("Fix Sync Picture: syncing on HDMI 1 with a picture", box, { { "execution.syncActive", true },
		{ "execution.hdmiSource", "input1" }, { "hdmi.videoSyncSupported", true } })
	eq("Fix Sync Picture: one re-seat and one cure in all (the driver's own sequence does not run as well)", "1,1",
		#AW.puts_where(T, n, AW.is_away) .. "," .. #AW.puts_where(T, n, AW.is_sleep))

	-- Fix Sync Picture, the programming command (7.7; a Navigator custom
	-- button's programming): the box has its picture now, so the re-seat
	-- alone, and Last Action says the picture was there before too.
	n, k = #T.history, #log_lines
	S4.command(denv, "Fix Sync Picture", {})
	away_i, back = AW.reseat(T, c4, box, n, 10000)
	check("the command: the re-seat", away_i ~= nil and back ~= nil, RG.put_text(T, n))
	local there = RG.until_(c4, box, function()
		return log_holds("Fix Sync Picture on HDMI 1: re-seated the input (via HDMI 3); picture there after", k) ~= nil
	end, 20000)
	check("the command: Last Action says the picture was there before too", there and log_holds("(it was there "
		.. "before too)", k) ~= nil, fake.last_action(denv))
	eq("the command: no power save", 0, #AW.puts_where(T, n, AW.is_sleep))
	box_is("the command: still syncing on HDMI 1 with a picture", box, { { "execution.syncActive", true },
		{ "execution.hdmiSource", "input1" }, { "hdmi.videoSyncSupported", true } })
	off()
	RG.tick(c4, box, 10000)
	only_execution("rest awake on a second output", T, first)
	token_kept(denv, c4, "rest awake on a second output")
	T:close()
end)

-- The bridge's put-back and the cure's lamp side (#602, docs/syncbox-awake-
-- design.md section 10, rewritten 2026-12-05, and 7.6): the real Hue Bridge
-- driver, a Hue Light and the Sync Box driver in one process, as
-- resync-bridge, with the fake bridge keeping each lamp's view apart from what
-- it shows (AF10). After A Sync Ends is Put the lights back: when the sync
-- ends every lamp that streamed gets one PUT of its state from before the
-- sync, faded over PUT_BACK_FADE_MS (PB1, PB3), whatever was asked of it
-- during the sync: a Control4 command is refused at the time (PB12) and a Hue
-- change is overridden (PB6), with the event that follows a change to a
-- streaming lamp's view and without it (PB6b); the one exception is a command
-- given in the last LATE_COMMAND_S before the stop (R8, PB11: Goodnight, a
-- scene recalled again after the stream), and an off 15 s before the stop is
-- dropped. A zone light with only some lamps streaming sends: its other lamp
-- keeps the command, its streaming lamp gets its capture (AC120). A Watch
-- scene's dim just before the sync is in the capture (AC116). A change that
-- reaches a lamp after it read normal stands (PB13). The cure (7.6, PB7): no
-- lamp put back, the label held; its start lost (AC115): one resume by the
-- guard, then the put-back.
suite("awake-bridge", function()
	local box = CFG.routing.awake_bridge
	if not box then
		return skip("rest awake with the bridge", "E2E_ROUTING has no awake_bridge box")
	end
	-- #602's put-back at every stop, which since #613 is what an area no
	-- session manages gets (DD25): an older box (BR.older_box). The room
	-- session of a box that says `sessions` is the restore suites'.
	local T, S = BR.start(box, { older_box = true })
	if not T then
		return
	end
	local E = require("fixtures.hue_entertainment")
	S.follow, S.hue_streaming, S.view_events = true, false, true
	local rg_tick = RG.tick
	-- AW's helpers tick with RG.tick: here every step moves the bridge and the
	-- light too.
	RG.tick = function(_, _, ms, every)
		BR.tick(S, ms, every)
	end
	local function body()
		local c4, denv = S.c4, S.denv
		local NOT_CHANGED = "Not changed: the lamp follows the TV while it syncs (Living Room Sync Box)"
		local function stop_sync()
			S.as(S4.command, denv, "Stop Sync", {})
		end
		local function start_sync()
			S.as(S4.command, denv, "Start Sync", {})
			BR.tick(S, 10000)
		end
		local function brightness_of(b)
			return type(b) == "table" and type(b.dimming) == "table" and math.floor(tonumber(b.dimming.brightness) + 0.5)
				or nil
		end
		-- A lamp's put-back after the n-th PUT: how many, its body's brightness
		-- ("off" for an off), whether the lamp left the TV's frame, and whether
		-- the body carried the fade (PB3; the bridge's properties since #613,
		-- BR.faded).
		local function put_back(n, key)
			local count, b = BR.puts_to(S, n, key)
			local faded = BR.faded(b)
			return count, b and (b.on and b.on.on == false and "off" or brightness_of(b)), S.output[E.rids[key]] ~= "tv",
				faded
		end
		local function slider(level)
			fake.as(S.light, S.light.ReceivedFromProxy, 5001, "SET_BRIGHTNESS_TARGET",
				{ LIGHT_BRIGHTNESS_TARGET = tostring(level), RATE = "0" })
			BR.settle(S)
		end
		-- The HUE_SETs the light passed on to the bridge after its m-th message.
		local function passed_on(m)
			local n = 0
			for i = m + 1, #S.lc4.sent do
				if S.lc4.sent[i].command == "HUE_SET" then
					n = n + 1
				end
			end
			return n
		end
		local function shown(key)
			local out = S.output[E.rids[key]]
			return type(out) == "table" and (out.on == false and "off" or math.floor((out.brightness or -1) + 0.5)) or out
		end
		BR.tick(S, 3000)
		eq("the light follows the TV", SYNCING_LABEL, S.light.Properties["Status"])
		BR.tick(S, 70000, 5000)

		-- Nothing asked during the sync (AC57): each lamp that streamed gets its
		-- state from before the sync in one faded PUT, though the bridge's view
		-- already reads it.
		local pn, k = #S.puts, #log_lines
		stop_sync()
		BR.tick(S, 10000)
		local before = { tv_strip = 80, tv_left = 60, tv_right = "off", tv_bar = 30, floor = 46 }
		for _, key in ipairs(E.tv_lamps) do
			local count, level, left, faded = put_back(pn, key)
			check("nothing asked: " .. key .. " gets one faded PUT of its state from before the sync", count == 1
				and level == before[key] and left and faded, BR.put_urls(S, pn) .. " / " .. tostring(level))
		end
		check("nothing asked: the bridge's Last Action", log_holds("Lights put back after the sync: Living Room TV (5 "
			.. "lamps, their state from before the sync)", k) ~= nil, S.bridge.Properties["Last Action"])
		local _, strip = BR.puts_to(S, pn, "tv_strip")
		local points = strip and type(strip.gradient) == "table" and strip.gradient.points or {}
		check("nothing asked: the gradient strip's put-back carries its gradient points (PB3, N2)", #points == 2
			and type(points[1].color) == "table" and points[1].color.xy.x == 0.2, json.encode(strip or {}))
		start_sync()

		-- A Control4 command and a Hue change during the sync, more than
		-- LATE_COMMAND_S before it ends (AC61, AC79, AC80), with the event that
		-- follows a change to a streaming lamp's view and without it (PB6b): the
		-- command is refused and nothing goes to the lamp (PB12); at the end both
		-- lamps get their state from before the sync.
		for _, events in ipairs({ true, false }) do
			local world = events and "the event world" or "no event"
			S.view_events = events
			local lm, ln = #S.lc4.calls, #S.lc4.sent
			pn = #S.puts
			slider(45)
			BR.hue_change(S, "tv_bar", { brightness = 55 })
			eq(world .. ": a command during the sync: the light says Not changed (PB12)", NOT_CHANGED,
				said(S.lc4, lm, "^Not changed"))
			eq(world .. ": ... and passes it on to the bridge (PB11)", 1, passed_on(ln))
			eq(world .. ": ... which sends nothing to the lamp (PB12)", 0, (BR.puts_to(S, pn, "tv_left")))
			BR.tick(S, 15000)
			eq(world .. ": the lamp still follows the TV (AF10)", "tv", S.output[E.rids.tv_left])
			eq(world .. ": the light still reads syncing", SYNCING_LABEL, S.light.Properties["Status"])
			pn, k = #S.puts, #log_lines
			stop_sync()
			BR.tick(S, 10000)
			local _, left_level, _, left_faded = put_back(pn, "tv_left")
			local _, bar_level = put_back(pn, "tv_bar")
			eq(world .. ": tv_left gets its state from before the sync, not the command (PB1, PB6)", 60, left_level)
			check(world .. ": ... faded", left_faded)
			eq(world .. ": tv_bar gets its state from before the sync, the Hue change undone (PB6)", 30, bar_level)
			check(world .. ": the bridge's Last Action", log_holds("Lights put back after the sync: Living Room TV (5 "
				.. "lamps, their state from before the sync)", k) ~= nil, S.bridge.Properties["Last Action"])
			start_sync()
		end
		S.view_events = true

		-- Goodnight (AC60, R8): Room Off and the lights off together. The off is
		-- refused while the lamp syncs, and comes as the sync ends: the put-back
		-- carries it, so the lamp fades out and is never put back on.
		pn = #S.puts
		local lm = #S.lc4.calls
		S.as(director, denv, "OFF")
		slider(0)
		eq("Goodnight: the light says Not changed at the press (PB12)", NOT_CHANGED, said(S.lc4, lm, "^Not changed"))
		BR.tick(S, 12000)
		local on_again = false
		for i = pn + 1, #S.puts do
			local b = json.decode(S.puts[i].data or "") or {}
			if tostring(S.puts[i].url):find(E.rids.tv_left, 1, true) and type(b.on) == "table" and b.on.on == true then
				on_again = true
			end
		end
		local _, goodnight, _, goodnight_faded = put_back(pn, "tv_left")
		eq("Goodnight: the put-back is the off (PB11)", "off", goodnight)
		check("Goodnight: ... faded (PB3)", goodnight_faded)
		eq("Goodnight: the lamp ends off", "off", shown("tv_left"))
		check("Goodnight: never put back on", not on_again, BR.put_urls(S, pn))
		S.as(director, denv, "ON")
		S.as(director, denv, "SET_INPUT", video_input(1))
		BR.tick(S, 10000)
		BR.tick(S, 70000, 5000)

		-- An off 15 s before the sync ends (AC123): out of the late window, so
		-- the lamp fades back to its state from before the sync (here off, from
		-- Goodnight: so tv_left is lit by the Hue app first, before the sync).
		stop_sync()
		BR.tick(S, 10000)
		BR.hue_change(S, "tv_left", { on = true, brightness = 50 })
		BR.tick(S, 5000)
		start_sync()
		slider(0)
		BR.tick(S, 15000)
		pn = #S.puts
		stop_sync()
		BR.tick(S, 10000)
		local _, early = put_back(pn, "tv_left")
		eq("an off 15 s before the stop: dropped, the lamp fades back up to its state from before (AC123)", 50, early)

		-- A Watch scene's dim just before the sync (AC116): the capture takes it,
		-- so after the film the lamp comes back to the dimmed level.
		slider(20)
		start_sync()
		BR.tick(S, 20000)
		pn = #S.puts
		stop_sync()
		BR.tick(S, 10000)
		local _, watch = put_back(pn, "tv_left")
		eq("a Watch scene's dim just before the sync: in the capture (AC116)", 20, watch)
		start_sync()

		-- A zone light with only some lamps streaming (AC120): its command goes
		-- out, the desk lamp keeps it, the streaming lamp gets its capture.
		S.as_bridge(S.bridge.ExecuteCommand, "HUE_SET", { rid = BR.ZONE, on = "true", brightness = "35" })
		BR.tick(S, 1000)
		eq("a zone light with some lamps streaming: the desk lamp obeys at once", 35, shown("desk"))
		eq("... the streaming lamp still follows the TV", "tv", shown("tv_left"))
		BR.tick(S, 15000)
		pn = #S.puts
		stop_sync()
		BR.tick(S, 10000)
		local _, zoned = put_back(pn, "tv_left")
		eq("a zone light with some lamps streaming: the streaming lamp gets its capture (PB6)", 20, zoned)
		eq("... the desk lamp keeps the command", 35, shown("desk"))
		eq("... and is not put back (it never streamed)", 0, (BR.puts_to(S, pn, "desk")))
		start_sync()

		-- A scene recalled as the sync ends (AC81, PB11): the recall goes to Hue
		-- and is the scene's lamps' late command; after the stream it is recalled
		-- again and those lamps get no put-back.
		local function scene_puts(n)
			local count = 0
			for i = n + 1, #S.puts do
				if tostring(S.puts[i].url):find("/scene/" .. BR.SCENE, 1, true) then
					count = count + 1
				end
			end
			return count
		end
		BR.tick(S, 15000)
		pn = #S.puts
		S.as_bridge(S.bridge.ExecuteCommand, "HUE_SCENE_RECALL", { rid = BR.SCENE })
		BR.settle(S)
		eq("a scene as the sync ends: the recall goes to Hue", 1, scene_puts(pn))
		stop_sync()
		BR.tick(S, 10000)
		eq("a scene as the sync ends: recalled again after the stream (PB11)", 2, scene_puts(pn))
		eq("a scene as the sync ends: no put-back for its lamp", 0, (BR.puts_to(S, pn, "tv_left")))
		check("a scene as the sync ends: the other lamps are put back", (BR.puts_to(S, pn, "tv_strip")) == 1,
			BR.put_urls(S, pn))
		start_sync()
		BR.tick(S, 60000, 5000)

		-- A Hue change as the sync ends (AC82, PB13): it reaches tv_bar after the
		-- lamp reads normal; its put-back is dropped, the others go.
		pn = #S.puts
		stop_sync()
		for _ = 1, 10 do
			BR.tick(S, 1000)
			if S.hue_streaming == false then
				break
			end
		end
		BR.hue_change(S, "tv_bar", { on = true, brightness = 20 })
		local change_puts = #S.puts
		BR.tick(S, 10000)
		eq("a Hue change as the sync ends: tv_bar's put-back is dropped (PB13)", 0,
			(BR.puts_to(S, change_puts, "tv_bar")))
		eq("a Hue change as the sync ends: tv_bar shows it", 20, shown("tv_bar"))
		check("a Hue change as the sync ends: the other lamps are put back", (BR.puts_to(S, pn, "tv_strip")) == 1,
			BR.put_urls(S, pn))

		-- The sequence on a stuck start, its re-seat and then its cure (AC97,
		-- AC102, AC103, AC128): no lamp put back, the light's label held, the
		-- box keeping the area through it. Room Off
		-- first: the box's button below moves it at rest, outside a session.
		S.as(director, denv, "OFF")
		BR.tick(S, 15000)
		fb.event(box, "option", { name = "stuck_input", value = true })
		fb.event(box, "option", { name = "reseat_heals", value = false }) -- the sequence reaches the cure
		AW.asleep_elsewhere(T, c4, box, denv, "with the bridge: asleep on HDMI 2", true)
		local bm
		pn, bm = #S.puts, #S.bc4.sent
		local m = #c4.sent
		local sleep_index = AW.cured_start(T, c4, box, denv, "with the bridge: an at-risk start", function()
			S.as(director, denv, "ON")
			S.as(director, denv, "SET_INPUT", video_input(1))
		end)
		check("with the bridge: the cure ran", sleep_index ~= nil)
		eq("with the bridge: no lamp put back for the cure (PB7)", 0, #S.puts - pn)
		check("with the bridge: the lamps' device never told the stream ended", not BR.told_not_streaming(S, bm))
		eq("with the bridge: the light reads syncing after the cure", SYNCING_LABEL, S.light.Properties["Status"])
		-- From the start's landing (the guard armed) on, never keeping false:
		-- the cure's stop is kept (7.6).
		local armed, dropped = false, nil
		for _, x in ipairs(BR.box_said(S, m, "HUE_SYNCBOX_STATE")) do
			if x.params.keeping == "true" then
				armed = true
			elseif armed and not dropped then
				dropped = json.encode(x.params)
			end
		end
		check("with the bridge: the box said keeping true all through the cure, once armed", armed and dropped == nil,
			dropped or "never armed")
		BR.tick(S, 70000, 5000)

		-- The cure's start lost (AC115): the window closes with no sync; the
		-- guard says Sync Interrupted and resumes once; that does not land, so
		-- the box lets the area go and the bridge puts the lamps back.
		S.as(director, denv, "OFF")
		BR.tick(S, 15000)
		AW.asleep_elsewhere(T, c4, box, denv, "with the bridge: asleep on HDMI 2 again", true)
		local n, e = #T.history, #c4.events_fired
		S.as(director, denv, "ON")
		S.as(director, denv, "SET_INPUT", video_input(1))
		local wake = AW.until_put(T, c4, box, n, AW.is_wake, 40000)
		check("the cure's start lost: the cure's wake goes out", wake ~= nil, RG.put_text(T, n))
		pcall(fb.run, box, "fault", "silence --method PUT --path /execution --count 40")
		pn, bm = #S.puts, #S.bc4.sent
		local released = false
		for _ = 1, 60 do
			BR.tick(S, 1000)
			if #S.puts > pn then
				released = true
				break
			end
		end
		pcall(fb.clear, box, "silence")
		check("the cure's start lost: the bridge puts the lamps back once the box lets go", released, BR.put_urls(S, pn))
		eq("the cure's start lost: Sync Interrupted fired once, no Sync Resumed", "13", AW.fired_of(c4, e, { 13, 14 }))
		check("the cure's start lost: the lamps' device is told the stream ended", BR.told_not_streaming(S, bm))
		BR.tick(S, 20000)
		S.as(director, denv, "OFF")
		BR.tick(S, 15000)
	end
	local ok, err = pcall(body)
	RG.tick = rg_tick
	if not ok then
		error(err, 0)
	end
	token_kept(S.denv, S.c4, "rest awake with the bridge")
	T:close()
end)

-- The room session's return (#613) -------------------------------------------------------------
--
-- docs/syncbox-restore-design.md 6.3 end to end: the real sync box driver,
-- whose triggers (5.8b) come from Director's ON and OFF, the Navigator's Hue
-- Sync button and programming's Start and Stop Sync, against the fake box;
-- the real Hue Bridge driver in the same process (BR, as awake-bridge), whose
-- fake Hue bridge gains the room's scenes with their status, a recall's effect
-- on the lamps, a time-based scene and a light sensor
-- (tests/fixtures/hue_restore.lua), and for Advanced Lighting the fake agent
-- of tests/helpers/fake_als.lua. Each suite has a box of its own:
-- restore-scenes (6.3 items 1, 2, 3, 6, 7, 13, 18), restore-default (4, 5,
-- 8, 14, 15), restore-sessions (10, 12, 21), restore-restarts (16, 17, 20),
-- restore-als (9, 19) and restore-sources (11, #609, behind a receiver, no
-- bridge). The
-- capture and the return are read where the owner reads them: the PUTs Hue
-- receives, Held Room State, Last Put-Back, Last Action, the event Lights Put
-- Back and its two variables.

local RS = {
	-- tests/spec/daylight_spec.lua's placeholder project location: day at the
	-- suites' 12:00 UTC (S4.at, TZ=UTC); the same latitude half a world away,
	-- night.
	LAT = "52.25",
	LON = "13.75",
	NIGHT_LON = "-166.25",
	WARM_MIREK = 370, -- restore.WARM_KELVIN, 2700 K
}

function RS.fx()
	return require("fixtures.hue_restore")
end

function RS.E()
	return require("fixtures.hue_entertainment")
end

function RS.key_of_scene(rid)
	for key, r in pairs(RS.fx().scenes) do
		if r == rid then
			return key
		end
	end
	return nil
end

-- The fake Hue bridge's answers for the room's resources (BR.serve's S.body_of).
function RS.body_of(S, kind)
	local R, E = RS.fx(), RS.E()
	local function body(data)
		return json.encode({ errors = {}, data = data })
	end
	if kind == "room" then
		return body({ R.room_item() })
	elseif kind == "scene" then
		local data = json.decode(S.bodies.scene).data
		for _, key in ipairs(R.order) do
			data[#data + 1] = R.scene_item(key, S.scene_status[key])
		end
		return body(data)
	elseif kind == "smart_scene" then
		return body({ R.smart_item(S.smart_state) })
	elseif kind == "device" then
		local data = json.decode(E.device).data
		for _, item in ipairs(R.device_items()) do
			data[#data + 1] = item
		end
		return body(data)
	elseif kind == "motion" then
		return body(R.motion_items())
	elseif kind == "light_level" then
		return body(R.light_level_items(S.sensor_raw))
	end
	return nil
end

-- A scene of the room becomes `status` in Hue: the room's other scenes (and
-- the time-based one, unless it plays this scene) go inactive, every lamp of
-- the room takes the scene's look (a streaming lamp in its view only, AF10),
-- and the events follow as Hue sends them.
function RS.apply_scene(S, key, status, level, keep_smart)
	local R, E = RS.fx(), RS.E()
	for _, other in ipairs(R.order) do
		if other ~= key and S.scene_status[other] ~= "inactive" then
			S.scene_status[other] = "inactive"
			S.echoes[#S.echoes + 1] = R.events.scene(other, "inactive")
		end
	end
	if not keep_smart and S.smart_state ~= "inactive" then
		S.smart_state = "inactive"
		S.echoes[#S.echoes + 1] = R.events.smart("inactive")
	end
	for _, lamp in ipairs(R.room_lamps) do
		BR.put_light(S, E.rids[lamp], { on = { on = true }, dimming = { brightness = level or R.levels[key] },
			color_temperature = { mirek = R.mirek[key] } })
	end
	S.scene_status[key] = status
	S.echoes[#S.echoes + 1] = R.events.scene(key, status)
end

-- The time-based scene activated: active, playing its first slot (Evening).
function RS.smart_on(S)
	local R = RS.fx()
	S.smart_state = "active"
	S.echoes[#S.echoes + 1] = R.events.smart("active")
	RS.apply_scene(S, "evening", "static", nil, true)
end

-- A PUT to a scene or the time-based scene (BR.serve's S.on_put): the answer
-- S.fail_put names (404: a scene deleted during the film), else 200 with the
-- recall's effect.
function RS.on_put(S, path, body)
	local R = RS.fx()
	local kind, rid = path:match("^/clip/v2/resource/([%w_]+)/([%w%-]+)$")
	if kind ~= "scene" and kind ~= "smart_scene" then
		return 200
	end
	if S.fail_put[rid] then
		return S.fail_put[rid]
	end
	local recall = type(body.recall) == "table" and body.recall or {}
	if kind == "smart_scene" and rid == R.smart and recall.action == "activate" then
		RS.smart_on(S)
	elseif kind == "scene" and RS.key_of_scene(rid) and recall.action then
		local level = type(recall.dimming) == "table" and tonumber(recall.dimming.brightness) or nil
		RS.apply_scene(S, RS.key_of_scene(rid), recall.action == "dynamic_palette" and "dynamic_palette" or "static",
			level)
	end
	return 200
end

-- The Hue app (or a Hue switch) recalls a scene, or starts the time-based one.
function RS.hue_recall(S, key, status)
	RS.apply_scene(S, key, status or "static")
	BR.settle(S)
end

function RS.hue_smart(S)
	RS.smart_on(S)
	BR.settle(S)
end

-- No scene of the room active any more (a lamp changed by hand in the Hue
-- app ends them).
function RS.no_scene(S)
	local R = RS.fx()
	for _, key in ipairs(R.order) do
		if S.scene_status[key] ~= "inactive" then
			S.scene_status[key] = "inactive"
			S.echoes[#S.echoes + 1] = R.events.scene(key, "inactive")
		end
	end
	if S.smart_state ~= "inactive" then
		S.smart_state = "inactive"
		S.echoes[#S.echoes + 1] = R.events.smart("inactive")
	end
	BR.settle(S)
end

-- A dynamic scene animates the lamps that show it, about once a second
-- (docs/edge-cases-hue.md 93): Relax while dynamic_palette, on every lamp of
-- the room that neither streams nor shows the TV's last frame.
function RS.each_step(S)
	local R, E = RS.fx(), RS.E()
	if S.scene_status.relax ~= "dynamic_palette" then
		return
	end
	S.anim = S.anim + 1
	for _, lamp in ipairs(R.room_lamps) do
		local rid = E.rids[lamp]
		if not S.streaming[rid] and S.output[rid] ~= "tv" then
			BR.put_light(S, rid, { dimming = { brightness = R.levels.relax + (S.anim % 2 == 0 and 2 or -2) } })
			S.animated[lamp] = (S.animated[lamp] or 0) + 1
		end
	end
end

function RS.install(S)
	S.scene_status = { evening = "inactive", watch = "inactive", relax = "inactive" }
	S.smart_state = "inactive"
	S.sensor_raw = RS.fx().sensor_raw
	S.fail_put = {}
	S.anim, S.animated = 0, {}
	S.body_of, S.on_put, S.each_step = RS.body_of, RS.on_put, RS.each_step
end

-- The bridge in the project's location, its variables added in OnDriverInit
-- (5.6), before its late init.
function RS.bridge_setup(S)
	S.bc4.project_properties.Latitude = RS.LAT
	S.bc4.project_properties.Longitude = RS.LON
	fake.as(S.bridge, S.bridge.OnDriverInit, "DIT_STARTUP")
end

function RS.start(box, opts)
	opts = opts or {}
	local T, S = BR.start(box, { setup = RS.install, bridge_setup = RS.bridge_setup, older_box = opts.older_box })
	if not T then
		return nil, S
	end
	S.follow, S.hue_streaming, S.view_events = true, false, true
	BR.tick(S, 3000)
	BR.tick(S, 30000, 5000)
	return T, S
end

-- The room's power through the box (in line: Director's ON and the input,
-- Director's OFF, 5.8b) and the Navigator's Hue Sync button.
function RS.room_on(S)
	S.as(director, S.denv, "ON")
	S.as(director, S.denv, "SET_INPUT", video_input(1))
end

function RS.room_off(S)
	S.as(director, S.denv, "OFF")
end

function RS.press(S)
	S.as(S4.press, S.denv, S4.BUTTONS.hue_sync)
end

-- The messages `command` the box queued for the bridge, taken out of its
-- outbox (the bridge hears them later, or never); RS.release delivers them.
function RS.hold(S, command)
	local held, keep = {}, {}
	for _, m in ipairs(S.c4.outbox) do
		if m.command == (command or "HUE_SYNCBOX_ROOM") then
			held[#held + 1] = m
		else
			keep[#keep + 1] = m
		end
	end
	for i = #S.c4.outbox, 1, -1 do
		S.c4.outbox[i] = nil
	end
	for i, m in ipairs(keep) do
		S.c4.outbox[i] = m
	end
	return held
end

function RS.release(S, held)
	for _, m in ipairs(held) do
		table.insert(S.c4.outbox, m)
	end
	BR.settle(S)
end

-- The box and its fake brought up to the bridge's clock after the bridge ran
-- alone for `ms` (BR.tick_bridge_only).
function RS.catch_up(S, ms)
	RG.advance_box(S.box, ms)
	S.c4.advance(ms)
	BR.settle(S)
end

-- Tick until pred() holds, at most max_ms; whether it held.
function RS.until_(S, pred, max_ms, every)
	every = every or 1000
	local waited = 0
	while not pred() do
		if waited >= max_ms then
			return false
		end
		BR.tick(S, every)
		waited = waited + every
	end
	return true
end

-- The PUTs to a scene or the time-based scene after the n-th PUT.
function RS.scene_puts(S, n)
	local out = {}
	for i = (n or 0) + 1, #S.puts do
		local kind, rid = tostring(S.puts[i].url):match("/clip/v2/resource/([%w_]+)/([%w%-]+)$")
		if kind == "scene" or kind == "smart_scene" then
			out[#out + 1] = { kind = kind, rid = rid, key = RS.key_of_scene(rid) or (rid == RS.fx().smart and "golden")
				or rid, body = json.decode(S.puts[i].data or "") or {} }
		end
	end
	return out
end

-- The PUTs to each lamp after the n-th PUT: key -> { body, ... }.
function RS.lamp_puts(S, n)
	local E = RS.E()
	local key_of, out = {}, {}
	for key, rid in pairs(E.rids) do
		key_of[rid] = key
	end
	for i = (n or 0) + 1, #S.puts do
		local key = key_of[tostring(S.puts[i].url):match("/clip/v2/resource/light/([%w%-]+)$") or ""]
		if key then
			out[key] = out[key] or {}
			table.insert(out[key], json.decode(S.puts[i].data or "") or {})
		end
	end
	return out
end

-- A lamp's body in short: "off/5000", "on 40/370/10000" (level, mirek, fade).
function RS.say(b)
	if type(b) ~= "table" then
		return "none"
	end
	local fade = type(b.dynamics) == "table" and b.dynamics.duration or "-"
	if type(b.on) == "table" and b.on.on == false then
		return "off/" .. tostring(fade)
	end
	local level = type(b.dimming) == "table" and b.dimming.brightness or "-"
	if tonumber(level) then
		level = math.floor(tonumber(level) + 0.5)
	end
	local mirek = type(b.color_temperature) == "table" and b.color_temperature.mirek or "-"
	return string.format("on %s/%s/%s", tostring(level), tostring(mirek), tostring(fade))
end

-- The last PUT of lamp `key` after the n-th, in short ("none" when none).
function RS.lamp(S, n, key)
	local list = RS.lamp_puts(S, n)[key]
	return list and RS.say(list[#list]) or "none"
end

-- Every PUT after the n-th, in one line, for a check's detail.
function RS.line(S, n)
	local puts, parts = RS.lamp_puts(S, n), {}
	for _, key in ipairs(RS.E().keys) do
		if puts[key] then
			parts[#parts + 1] = key .. "=" .. RS.say(puts[key][#puts[key]]) .. (#puts[key] > 1 and ("(x" .. #puts[key] .. ")")
				or "")
		end
	end
	for _, s in ipairs(RS.scene_puts(S, n)) do
		parts[#parts + 1] = s.kind .. ":" .. tostring(s.key) .. "=" .. json.encode(s.body)
	end
	return #parts > 0 and table.concat(parts, " ") or "nothing"
end

-- Whether every lamp of `keys` got `want` (RS.say) as its last PUT after n.
function RS.all(S, n, keys, want)
	for _, key in ipairs(keys) do
		if RS.lamp(S, n, key) ~= want then
			return false
		end
	end
	return true
end

function RS.held(S)
	return tostring(S.bridge.Properties["Held Room State"])
end

-- How many times the event Lights Put Back (3) fired after the e-th event.
function RS.fired(S, e)
	local n = 0
	for i = (e or 0) + 1, #S.bc4.events_fired do
		if S.bc4.events_fired[i] == 3 then
			n = n + 1
		end
	end
	return n
end

function RS.var(S, name)
	local v = S.bc4.variables[name]
	return v and v.value
end

-- The ROOM messages the box sent after the m-th message, as "event/via" words.
function RS.rooms(S, m)
	local out = {}
	for _, x in ipairs(BR.box_said(S, m, "HUE_SYNCBOX_ROOM")) do
		out[#out + 1] = tostring(x.params.event) .. "/" .. tostring(x.params.via)
	end
	return table.concat(out, ", ")
end

-- The bridge's Last Action, whole, from its log after the k-th line (a text
-- longer than its row is whole only there), else the row.
function RS.said(S, k, text)
	return log_holds(text, k) ~= nil, fake.last_action(S.bridge)
end

-- The longitude, at RS.LAT, whose sunset is `minutes` after `epoch`: the
-- sun's margins tested on the suites' clock, through the bridge's own
-- calculation (bridge/daylight.lua). The offset to the nearest sunset falls
-- as the longitude grows east; the first sample pair that crosses the target
-- on a continuous piece is narrowed down.
function RS.lon_for_sunset(epoch, minutes)
	local daylight = require("bridge.daylight")
	local lat, want = tonumber(RS.LAT), minutes * 60
	local function offset(lon)
		local best
		for _, ev in ipairs(daylight.events(lat, lon, epoch)) do
			if ev.kind == "set" and (best == nil or math.abs(ev.at - epoch) < math.abs(best - epoch)) then
				best = ev.at
			end
		end
		return best and (best - epoch) or math.huge
	end
	for lon = -179, 179 do
		local a, b = offset(lon), offset(lon + 1)
		if a >= want and b < want and a - b < 3600 then
			local lo, hi = lon, lon + 1
			for _ = 1, 40 do
				local mid = (lo + hi) / 2
				if offset(mid) >= want then
					lo = mid
				else
					hi = mid
				end
			end
			return string.format("%.4f", (lo + hi) / 2)
		end
	end
	error("no longitude has its sunset " .. minutes .. " minutes after " .. tostring(epoch))
end

function RS.place(S, lon)
	S.bc4.project_properties.Latitude = RS.LAT
	S.bc4.project_properties.Longitude = lon
end

-- One session through the box: the room off (a positively off room, 5.8b),
-- `before(S)` (the Hue app's scene, a hand change), Director's ON, the sync
-- streaming for `film_ms`; returns the PUT count and log line count just
-- before the room goes off. The caller then calls RS.room_off and RS.back.
function RS.session(S, before, film_ms)
	RS.room_off(S)
	BR.tick(S, 15000)
	if before then
		before(S)
	end
	BR.tick(S, 10000)
	RS.room_on(S)
	RS.until_(S, function() return S.hue_streaming == true end, 20000)
	BR.tick(S, film_ms or 20000, 5000)
	return #S.puts, #log_lines, #S.bc4.events_fired
end

-- The return after a room_off or a disable click: ticks until the PUTs stop
-- coming (the stream's end, RESTORE_AFTER_S, the recall's answer).
function RS.back(S, n, max_ms)
	local last, quiet = #S.puts, 0
	local waited = 0
	while waited < (max_ms or 30000) do
		BR.tick(S, 1000)
		waited = waited + 1000
		if #S.puts > last then
			last, quiet = #S.puts, 0
		elseif #S.puts > n then
			quiet = quiet + 1
			if quiet >= 4 then
				break
			end
		end
	end
	BR.tick(S, 2000)
end

-- 6.3 items 1, 2, 3, 6, 7, 13 and 18: the Hue scenes of the room.
suite("restore-scenes", function()
	local box = CFG.routing.restore_scenes
	if not box then
		return skip("restore: the room's scenes", "E2E_ROUTING has no restore_scenes box")
	end
	local T, S = RS.start(box)
	if not T then
		return
	end
	local R, E = RS.fx(), RS.E()
	local HELD_EVENING = "Living Room TV: scene Evening, 5 lamps"

	-- 1. A room scene static before the room powers on: Director's ON is the
	-- room_on; the bridge hears it a second and a half later (as in the
	-- followed-room wiring), after a Watch scene the Hue app recalled meanwhile:
	-- the capture is as of the first signal (at less LOOKBACK_S), Evening.
	RS.room_off(S)
	BR.tick(S, 15000)
	RS.hue_recall(S, "evening")
	BR.tick(S, 10000)
	local m = #S.c4.sent
	RS.room_on(S)
	local held = RS.hold(S)
	BR.tick_bridge_only(S, 1000)
	RS.hue_recall(S, "watch")
	BR.tick_bridge_only(S, 500)
	RS.release(S, held)
	RS.catch_up(S, 1500)
	eq("1: Director's ON is the box's room_on", "room_on/director", RS.rooms(S, m))
	eq("1: the capture is Evening as of the first signal, not the Watch recalled a second later", HELD_EVENING,
		RS.held(S))
	check("1: the sync streams", RS.until_(S, function() return S.hue_streaming == true end, 20000))
	BR.tick(S, 40000, 5000)

	-- A stream that stops by itself (the Hue Sync app takes the box): nothing
	-- is put back, nothing recalled; the lamps keep the TV's last frame.
	local pn, k = #S.puts, #log_lines
	fb.event(box, "app_stop", {})
	check("1: the stream stops by itself", RS.until_(S, function() return S.hue_streaming == false end, 20000))
	BR.tick(S, 15000)
	eq("1: a self-stop puts nothing back and recalls nothing (DD21)", "nothing", RS.line(S, pn))
	local frames = 0
	for _, key in ipairs(E.tv_lamps) do
		frames = frames + (S.output[E.rids[key]] == "tv" and 1 or 0)
	end
	eq("1: ... the five lamps keep the TV's last frame", 5, frames)
	check("1: ... Last Action says the sync stopped on its own (2.9)", RS.said(S, k, "stopped on its own"))
	eq("1: ... the capture is kept", HELD_EVENING, RS.held(S))
	-- The stream returns (programming's Start Sync: a programmed start over a
	-- capture a lamp streamed under keeps it, DD23 (c)).
	if not S.hue_streaming then
		S.as(S4.command, S.denv, "Start Sync", {})
	end
	check("1: the stream returns", RS.until_(S, function() return S.hue_streaming == true end, 20000))
	BR.tick(S, 10000)
	eq("1: ... under the same capture", HELD_EVENING, RS.held(S))

	-- The room goes off: one recall of Evening (static, the come-up of Lights
	-- Come Up Over, no dimming: the level matches), no PUT to its lamps, the
	-- scene static again, the capture consumed; Lights Put Back once.
	pn, k = #S.puts, #log_lines
	local e = #S.bc4.events_fired
	m = #S.c4.sent
	RS.room_off(S)
	RS.back(S, pn)
	eq("1: Director's OFF is the box's room_off", "room_off/director", RS.rooms(S, m))
	local scenes = RS.scene_puts(S, pn)
	local recall = scenes[1] and type(scenes[1].body.recall) == "table" and scenes[1].body.recall or {}
	check("1: the room_off recalls Evening once, static, over 10 s, no dimming (2.4)", #scenes == 1
		and scenes[1].key == "evening" and recall.action == "static" and recall.duration == BR.UP_MS
		and recall.dimming == nil, RS.line(S, pn))
	eq("1: ... and sends no PUT to a lamp (all covered by the scene)", 0, (function()
		local n = 0
		for _ in pairs(RS.lamp_puts(S, pn)) do n = n + 1 end
		return n
	end)())
	eq("1: ... Evening is static again", "static", S.scene_status.evening)
	eq("1: ... the lamps left the TV's last frame", 50, type(S.output[E.rids.tv_left]) == "table"
		and S.output[E.rids.tv_left].brightness or S.output[E.rids.tv_left])
	eq("1: the capture is consumed", "Living Room TV: nothing held", RS.held(S))
	eq("1: Lights Put Back fired once", 1, RS.fired(S, e))
	eq("1: ... Lights Put Back Area", "Living Room TV", RS.var(S, "Lights Put Back Area"))
	eq("1: ... Lights Put Back Result", "restored", RS.var(S, "Lights Put Back Result"))
	check("1: Last Put-Back names the scene", tostring(S.bridge.Properties["Last Put-Back"])
		:find("^Living Room TV: scene Evening back") ~= nil, S.bridge.Properties["Last Put-Back"])
	check("1: Last Action says the scene was recalled for its room, up over 10 s (2.9)",
		log_holds("scene Evening recalled for Living Room, 6 lamps, up over 10 s", k) ~= nil, fake.last_action(S.bridge))

	-- 2. A dynamic scene: Relax animates the room's lamps; through the wait
	-- after the room_off the shelf (which never streams) keeps changing, which
	-- is no word: the recall is dynamic_palette and is not cancelled.
	pn = RS.session(S, function() RS.hue_recall(S, "relax", "dynamic_palette") end)
	eq("2: the capture is Relax", "Living Room TV: scene Relax, 5 lamps", RS.held(S))
	S.animated = {}
	RS.room_off(S)
	RS.back(S, pn)
	check("2: the shelf animated through the wait", (S.animated.shelf or 0) >= 2, tostring(S.animated.shelf))
	scenes = RS.scene_puts(S, pn)
	recall = scenes[1] and type(scenes[1].body.recall) == "table" and scenes[1].body.recall or {}
	check("2: Relax recalled once as dynamic_palette over 10 s: the animation cancelled nothing", #scenes == 1
		and scenes[1].key == "relax" and recall.action == "dynamic_palette" and recall.duration == BR.UP_MS,
		RS.line(S, pn))
	eq("2: ... no PUT to the shelf", "none", RS.lamp(S, pn, "shelf"))
	eq("2: ... Relax plays again", "dynamic_palette", S.scene_status.relax)

	-- 3. A time-based scene: Golden hours (playing Evening) is activated again
	-- (DD7); its slot scene is not recalled by itself.
	pn = RS.session(S, function() RS.hue_smart(S) end)
	RS.room_off(S)
	RS.back(S, pn)
	scenes = RS.scene_puts(S, pn)
	recall = scenes[1] and type(scenes[1].body.recall) == "table" and scenes[1].body.recall or {}
	check("3: PUT /smart_scene with recall.action activate, alone (DD7)", #scenes == 1
		and scenes[1].kind == "smart_scene" and recall.action == "activate", RS.line(S, pn))
	eq("3: ... Golden hours runs again", "active", S.smart_state)

	-- 6. Goodnight: Room Off programming turns the room's lights off as the
	-- room goes off (the TV lamp's Hue Light and the TV Zone): words, so
	-- Evening is not recalled and no lamp goes warm; the TV lamp's own off is
	-- its late note, merged (PB11); the others a bare off.
	pn = RS.session(S, function() RS.hue_recall(S, "evening") end)
	local e6 = #S.bc4.events_fired
	RS.room_off(S)
	fake.as(S.light, S.light.ReceivedFromProxy, 5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0",
		RATE = "0" })
	S.as_bridge(S.bridge.ExecuteCommand, "HUE_SET", { rid = BR.ZONE, on = "false" })
	BR.settle(S)
	RS.back(S, pn)
	eq("6: Goodnight: Evening is not recalled (DD3)", 0, #RS.scene_puts(S, pn))
	check("6: Goodnight: every TV lamp goes off, none warm white", RS.all(S, pn, E.tv_lamps, "off/" .. BR.AWAY_MS),
		RS.line(S, pn))
	eq("6: Goodnight: Lights Put Back Result", "restored", RS.var(S, "Lights Put Back Result"))
	eq("6: Goodnight: Lights Put Back fired once", 1, RS.fired(S, e6))
	-- The same by a Hue-side flip 6 s before the trigger (a Hue dimmer's off
	-- on the shelf): a word in Evening's scope and the sync's.
	pn, k = RS.session(S, function() RS.hue_recall(S, "evening") end)
	BR.hue_change(S, "shelf", { on = false })
	BR.tick(S, 6000)
	RS.room_off(S)
	RS.back(S, pn)
	eq("6: a Hue-side off 6 s before: Evening is not recalled", 0, #RS.scene_puts(S, pn))
	check("6: ... the TV lamps go off", RS.all(S, pn, E.tv_lamps, "off/" .. BR.AWAY_MS), RS.line(S, pn))
	check("6: ... Last Action says why", RS.said(S, k, "not recalled: a command came as the room went off"))

	-- 7. The recall answers 404 (the scene deleted during the film): each lamp
	-- that streamed gets its own state from the capture, with the come-up fade.
	pn, k = RS.session(S, function() RS.hue_recall(S, "evening") end)
	S.fail_put[R.scenes.evening] = 404
	RS.room_off(S)
	RS.back(S, pn)
	S.fail_put[R.scenes.evening] = nil
	eq("7: the recall went out once", 1, #RS.scene_puts(S, pn))
	check("7: a 404: the lamps get their own state from before, over 10 s", RS.all(S, pn, E.tv_lamps,
		"on 50/" .. R.mirek.evening .. "/" .. BR.UP_MS), RS.line(S, pn))
	eq("7: ... the shelf, which never streamed, gets nothing", "none", RS.lamp(S, pn, "shelf"))
	check("7: ... Last Action says so", RS.said(S, k, "not recalled: the bridge did not answer"))

	-- 13. A Navigator click with a capture held and nothing streamed: the room
	-- powers on with HDMI 1 on Do not sync (Evening captured, no sync), Relax is
	-- recalled later, then the click starts the sync: the click's capture
	-- replaces the room_on's (DD23 (b)), and Relax comes back.
	local function no_sync_room_on(scene)
		RS.room_off(S)
		BR.tick(S, 15000)
		RS.hue_recall(S, scene)
		S.as(set_property, S.denv, "HDMI 1 Sync Mode", "Do not sync")
		BR.tick(S, 10000)
		RS.room_on(S)
		BR.tick(S, 10000)
		check("13: no sync on a Do not sync input", S.hue_streaming == false)
		S.as(set_property, S.denv, "HDMI 1 Sync Mode", "Automatic")
		BR.tick(S, 30000, 5000)
		RS.hue_recall(S, "relax")
		BR.tick(S, 30000, 5000)
	end
	no_sync_room_on("evening")
	eq("13: the room_on held Evening", HELD_EVENING, RS.held(S))
	m = #S.c4.sent
	RS.press(S)
	BR.settle(S)
	eq("13: the click is a user_enable from the Navigator", "user_enable/navigator", RS.rooms(S, m))
	eq("13: ... its capture replaces the room_on's: Relax", "Living Room TV: scene Relax, 5 lamps", RS.held(S))
	check("13: ... and the sync streams", RS.until_(S, function() return S.hue_streaming == true end, 20000))
	BR.tick(S, 20000, 5000)
	pn = #S.puts
	RS.room_off(S)
	RS.back(S, pn)
	scenes = RS.scene_puts(S, pn)
	check("13: the room_off recalls Relax, the click's capture", #scenes == 1 and scenes[1].key == "relax",
		RS.line(S, pn))
	-- A programmed start in the same position keeps Evening.
	no_sync_room_on("evening")
	m = #S.c4.sent
	S.as(S4.command, S.denv, "Start Sync", {})
	BR.settle(S)
	eq("13: programming's Start Sync is a user_enable from programming", "user_enable/programming", RS.rooms(S, m))
	eq("13: ... it keeps the held Evening", HELD_EVENING, RS.held(S))
	RS.until_(S, function() return S.hue_streaming == true end, 20000)
	BR.tick(S, 20000, 5000)
	pn = #S.puts
	RS.room_off(S)
	RS.back(S, pn)
	scenes = RS.scene_puts(S, pn)
	check("13: ... the room_off recalls Evening", #scenes == 1 and scenes[1].key == "evening", RS.line(S, pn))
	-- Once a lamp has streamed, a second click's capture is ignored (DD23 (c)).
	RS.session(S, function() RS.hue_recall(S, "evening") end)
	fb.event(box, "app_stop", {})
	RS.until_(S, function() return S.hue_streaming == false end, 20000)
	BR.tick(S, 10000)
	RS.hue_recall(S, "relax")
	BR.tick(S, 5000)
	m = #S.c4.sent
	RS.press(S)
	BR.settle(S)
	eq("13: after a stream, the click is a user_enable", "user_enable/navigator", RS.rooms(S, m))
	eq("13: ... and its capture is ignored: Evening stays", HELD_EVENING, RS.held(S))
	RS.until_(S, function() return S.hue_streaming == true end, 20000)
	BR.tick(S, 10000)
	pn = #S.puts
	RS.room_off(S)
	RS.back(S, pn)
	scenes = RS.scene_puts(S, pn)
	check("13: ... the room_off recalls Evening", #scenes == 1 and scenes[1].key == "evening", RS.line(S, pn))

	-- 18. A room_off while the previous return's recall and fade are in
	-- flight: the Navigator's disable click returned Evening with the room on;
	-- the room goes off two seconds later: no second return, and Room Off
	-- programming's off goes through over the fade.
	pn = RS.session(S, function() RS.hue_recall(S, "evening") end)
	m = #S.c4.sent
	RS.press(S)
	BR.settle(S)
	eq("18: the click is a user_disable from the Navigator", "user_disable/navigator", RS.rooms(S, m))
	check("18: ... it recalls Evening", RS.until_(S, function() return #RS.scene_puts(S, pn) > 0 end, 30000),
		RS.line(S, pn))
	BR.tick(S, 2000)
	local pn2, e18 = #S.puts, #S.bc4.events_fired
	m = #S.c4.sent
	RS.room_off(S)
	fake.as(S.light, S.light.ReceivedFromProxy, 5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "0",
		RATE = "0" })
	BR.settle(S)
	BR.tick(S, 20000)
	eq("18: the room_off is sent", "room_off/director", RS.rooms(S, m))
	eq("18: ... it finds no capture: no second recall", 0, #RS.scene_puts(S, pn2))
	eq("18: ... no second Lights Put Back", 0, RS.fired(S, e18))
	check("18: ... and the TV lamp's off goes through", RS.lamp(S, pn2, "tv_left"):find("^off") ~= nil, RS.line(S, pn2))
	T:close()
end)


-- 6.3 items 4, 5, 8, 14 and 15: no scene was on (DD22), "bright" (2.6), a
-- music sync, the exact state, and the wait's cap.
suite("restore-default", function()
	local box = CFG.routing.restore_default
	if not box then
		return skip("restore: the default", "E2E_ROUTING has no restore_default box")
	end
	local T, S = RS.start(box)
	if not T then
		return
	end
	local R, E = RS.fx(), RS.E()
	local WARM = "on 40/" .. RS.WARM_MIREK .. "/" .. BR.UP_MS
	local OFF = "off/" .. BR.AWAY_MS
	-- Before the room powers on: the TV Right off and the TV Left on by hand
	-- (DD22's two cases), the floor lamp on at 70 %.
	local function by_hand()
		BR.hue_change(S, "tv_right", { on = false })
		BR.hue_change(S, "tv_left", { on = true, brightness = 60 })
		BR.hue_change(S, "floor", { on = true, brightness = 70 })
	end
	local function now_s()
		return math.floor(S.bc4.now_ms / 1000)
	end
	local function back(pn)
		RS.room_off(S)
		RS.back(S, pn)
	end

	-- 4. No scene, no sensor, the project's location: at night every lamp that
	-- streamed goes to a warm white at Warm White Level, the one that was off
	-- and the one on by hand alike; the shelf (never streamed) gets nothing.
	RS.place(S, RS.NIGHT_LON)
	local pn, k = RS.session(S, by_hand)
	eq("4: no scene held", "Living Room TV: 5 lamps, no scene", RS.held(S))
	back(pn)
	check("4: at night every lamp warm white 40 %, 2700 K, up over 10 s (DD22)", RS.all(S, pn, E.tv_lamps, WARM),
		RS.line(S, pn))
	eq("4: ... the shelf, which never streamed, gets nothing", "none", RS.lamp(S, pn, "shelf"))
	eq("4: ... no scene recalled", 0, #RS.scene_puts(S, pn))
	check("4: ... Last Action: warm white, the room is dim (sun)", RS.said(S, k, "5 lamps warm white 40 %: the room is "
		.. "dim (sun)"))
	-- By day: a bare off with the away fade, the lamp on by hand too.
	RS.place(S, RS.LON)
	pn, k = RS.session(S, by_hand)
	back(pn)
	check("4: by day every lamp a bare off over 5 s", RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	check("4: ... Last Action: off, the room is bright (sun)", RS.said(S, k, "5 lamps off: the room is bright (sun)"))
	-- The margins (A3): 20 minutes before sunset reads dark, 40 bright.
	pn = RS.session(S, by_hand)
	RS.place(S, RS.lon_for_sunset(now_s() + 5, 20))
	back(pn)
	check("4: 20 minutes before sunset reads dark: warm white", RS.all(S, pn, E.tv_lamps, WARM), RS.line(S, pn))
	pn = RS.session(S, by_hand)
	RS.place(S, RS.lon_for_sunset(now_s() + 5, 40))
	back(pn)
	check("4: 40 minutes before sunset reads bright: off", RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	-- Put each lamp back only (DD10): each lamp its own captured state, the
	-- one captured off a bare off, no warm white, at night too.
	RS.place(S, RS.NIGHT_LON)
	S.as_bridge(set_property, S.bridge, "After A Sync Ends", "Put each lamp back only")
	pn = RS.session(S, by_hand)
	back(pn)
	check("4: Put each lamp back only: the lamp captured on keeps its exact state", RS.lamp(S, pn, "tv_left")
		:find("^on 60/%d+/" .. BR.UP_MS .. "$") ~= nil, RS.line(S, pn))
	check("4: ... the floor lamp too (70 %, not the warm white)", RS.lamp(S, pn, "floor")
		:find("^on 70/%d+/" .. BR.UP_MS .. "$") ~= nil, RS.line(S, pn))
	eq("4: ... the one captured off a bare off", OFF, RS.lamp(S, pn, "tv_right"))
	S.as_bridge(set_property, S.bridge, "After A Sync Ends", "Put the lights back")

	-- 14. A lamp captured on with no scene: the default by day and by night
	-- (above); with restore.EXACT_ON set (OQ15) its exact state, and the one
	-- captured off still the default.
	local restore_mod = require("bridge.restore")
	restore_mod.EXACT_ON = true
	pn = RS.session(S, by_hand)
	back(pn)
	check("14: EXACT_ON at night: the lamp captured on gets its exact state", RS.lamp(S, pn, "tv_left")
		:find("^on 60/%d+/" .. BR.UP_MS .. "$") ~= nil, RS.line(S, pn))
	eq("14: ... the one captured off the warm white", WARM, RS.lamp(S, pn, "tv_right"))
	RS.place(S, RS.LON)
	pn = RS.session(S, by_hand)
	back(pn)
	check("14: EXACT_ON by day: the lamp captured on its exact state", RS.lamp(S, pn, "tv_left")
		:find("^on 60/%d+/" .. BR.UP_MS .. "$") ~= nil, RS.line(S, pn))
	eq("14: ... the one captured off a bare off", OFF, RS.lamp(S, pn, "tv_right"))
	restore_mod.EXACT_ON = false

	-- 8. A music sync: no exception (DD9): off in a bright room, warm white in
	-- a dim one.
	S.as(set_property, S.denv, "HDMI 1 Sync Mode", "Music")
	pn = RS.session(S, by_hand)
	box_is("8: the box syncs to music", box, { { "execution.mode", "music" } })
	back(pn)
	check("8: music by day: every lamp off", RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	RS.place(S, RS.NIGHT_LON)
	pn = RS.session(S, by_hand)
	back(pn)
	check("8: music at night: every lamp warm white, the one that was off included", RS.all(S, pn, E.tv_lamps, WARM),
		RS.line(S, pn))
	S.as(set_property, S.denv, "HDMI 1 Sync Mode", "Automatic")
	RS.place(S, RS.LON)

	-- 15. The wait's cap (DD28): the room goes off but the TV Strip keeps
	-- streaming (another app holds it); at 60 s from the trigger the tree runs
	-- for the four other lamps, the strip is left, and Last Action says so.
	pn, k = RS.session(S, by_hand)
	S.follow = false
	RS.room_off(S)
	BR.tick(S, 5000)
	local others = { "tv_left", "tv_right", "tv_bar", "floor" }
	for _, key in ipairs(others) do
		S.streaming[E.rids[key]] = nil
		S.view[E.rids[key]].mode = "normal"
	end
	BR.event(S, E.events.lamp_mode(others, "normal"))
	BR.tick(S, 40000, 5000)
	eq("15: 45 s after the room_off, with the strip streaming: still waiting", "nothing", RS.line(S, pn))
	BR.tick(S, 25000)
	check("15: at 60 s the four lamps that do not stream are put back (off: bright)", RS.all(S, pn, others, OFF),
		RS.line(S, pn))
	eq("15: ... the strip, still streaming, is left", "none", RS.lamp(S, pn, "tv_strip"))
	check("15: ... Last Action: 1 lamp still streaming: left as they are", RS.said(S, k, "1 lamp still streaming: left as "
		.. "they are"))
	S.streaming[E.rids.tv_strip] = nil
	S.view[E.rids.tv_strip].mode = "normal"
	BR.event(S, E.events.area_status("tv", "inactive"))
	BR.event(S, E.events.lamp_mode({ "tv_strip" }, "normal"))
	S.hue_streaming, S.follow = false, true
	BR.tick(S, 15000)

	-- 5. "Bright": the light sensor in the room (63 lux, 2.6 source 2) is
	-- ignored while daylight.USE_HUE_SENSORS is false (the shipped value): by
	-- day the sun decides.
	local daylight = require("bridge.daylight")
	local function lux_now(raw)
		S.sensor_raw = raw
		BR.event(S, R.events.light_level(raw))
	end
	local BRIGHT_RAW, DIM_RAW = 30001, R.sensor_raw -- 1000 lux and 63 lux (R.lux)
	pn, k = RS.session(S, by_hand)
	back(pn)
	check("5: the room's light sensor ignored while USE_HUE_SENSORS is false: the sun decides (off)",
		RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	check("5: ... Last Action names the sun", RS.said(S, k, "off: the room is bright (sun)"))
	-- With it set true in the fake: both ways, and the capture's reading.
	daylight.USE_HUE_SENSORS = true
	pn, k = RS.session(S, by_hand)
	back(pn)
	check("5: USE_HUE_SENSORS: 63 lux before and after, by day: warm white (light sensor)",
		RS.all(S, pn, E.tv_lamps, WARM), RS.line(S, pn))
	check("5: ... Last Action names the light sensor", RS.said(S, k, "the room is dim (light sensor)"))
	RS.place(S, RS.NIGHT_LON)
	pn, k = RS.session(S, function()
		by_hand()
		lux_now(BRIGHT_RAW)
	end)
	back(pn)
	check("5: USE_HUE_SENSORS: 1000 lux before and after, at night: off (light sensor)",
		RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	check("5: ... Last Action names the light sensor", RS.said(S, k, "the room is bright (light sensor)"))
	RS.place(S, RS.LON)
	pn = RS.session(S, function()
		by_hand()
		lux_now(DIM_RAW)
	end)
	lux_now(BRIGHT_RAW)
	back(pn)
	check("5: 63 lux before the film, 1000 at the return (the sync's own light): dim, warm white (DD1)",
		RS.all(S, pn, E.tv_lamps, WARM), RS.line(S, pn))
	pn = RS.session(S, function()
		by_hand()
		lux_now(BRIGHT_RAW)
	end)
	lux_now(DIM_RAW)
	back(pn)
	check("5: 1000 lux before the film, 63 at the return: the return's low reading vetoes, warm white",
		RS.all(S, pn, E.tv_lamps, WARM), RS.line(S, pn))
	daylight.USE_HUE_SENSORS = false

	-- A wall dimmer's ambient sensor bound to the box (DD24): decides first,
	-- the box's verdict carried by each event.
	local DIMMER = 9100
	fake.add_device(DIMMER, { name = "Wall Dimmer", driver = "dimmer_keypad.c4z", proxy = "light_v2", proxy_id = 9101,
		room_id = ROOM })
	table.insert(S.c4.bindings, { provider = DIMMER, provider_binding = 400, consumer = BOX_DEVICE,
		consumer_binding = 6000, class = "AMBIENT_LEVEL" })
	S.as(S.denv.OnBindingChanged, 6000, "AMBIENT_LEVEL", true, DIMMER, 400)
	BR.tick(S, 6000)
	local function ambient(level)
		S.as(S.denv.ExecuteCommand, "AMBIENT_LIGHT_LEVEL", { GROUP = tostring(DIMMER), LEVEL = tostring(level),
			TARGET = "1" })
	end
	-- The ambient verdicts the ROOM messages after the m-th carried: "bright"
	-- when every one said bright, "nil" when none carried one, else the list.
	local function ambient_of(m)
		local out, seen = {}, {}
		for _, x in ipairs(BR.box_said(S, m, "HUE_SYNCBOX_ROOM")) do
			out[#out + 1] = tostring(x.params.ambient)
			seen[out[#out]] = true
		end
		if #out >= 2 and seen.bright and not seen.dim and not seen["nil"] then
			return "bright"
		elseif #out >= 2 and seen["nil"] and not seen.dim and not seen.bright then
			return "nil"
		end
		return table.concat(out, ",")
	end
	RS.place(S, RS.NIGHT_LON)
	ambient(200)
	local m = #S.c4.sent
	pn, k = RS.session(S, by_hand)
	back(pn)
	eq("5: a bright wall sensor: the room_on and the room_off carry ambient bright", "bright", ambient_of(m))
	check("5: ... at night: off, by the wall sensor", RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	check("5: ... Last Action names the wall sensor", RS.said(S, k, "the room is bright (wall sensor)"))
	RS.place(S, RS.LON)
	ambient(10)
	pn, k = RS.session(S, by_hand)
	back(pn)
	check("5: a dim wall sensor by day: warm white", RS.all(S, pn, E.tv_lamps, WARM), RS.line(S, pn))
	check("5: ... Last Action names the wall sensor", RS.said(S, k, "the room is dim (wall sensor)"))
	-- A bright reading kept however old: 6 h 30 later, after sunset, still bright.
	ambient(200)
	RS.room_off(S)
	BR.tick(S, 23400000, 600000)
	RS.place(S, RS.LON)
	check("5: (6 h 30 later the sun is down)", not daylight.bright(tonumber(RS.LAT), tonumber(RS.LON), now_s(), 1800,
		1800))
	m = #S.c4.sent
	pn = RS.session(S, by_hand)
	back(pn)
	eq("5: a bright reading 6 h 30 old still counts (the device reports on change only)", "bright", ambient_of(m))
	check("5: ... off, by the wall sensor", RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	-- A dim reading older than 6 h is no verdict: the sun decides (placed so
	-- that it is day then).
	ambient(10)
	RS.room_off(S)
	BR.tick(S, 23400000, 600000)
	RS.place(S, RS.lon_for_sunset(now_s() + 60, 180))
	m = #S.c4.sent
	pn, k = RS.session(S, by_hand)
	back(pn)
	eq("5: a dim reading older than 6 h: the events carry no verdict", "nil", ambient_of(m))
	check("5: ... the sun decides: off by day", RS.all(S, pn, E.tv_lamps, OFF), RS.line(S, pn))
	check("5: ... Last Action names the sun", RS.said(S, k, "the room is bright (sun)"))
	T:close()
end)


-- Hue's side of the box's stream while the bridge driver is down (no event
-- reaches it; its next resync reads the lamps' modes): BR.hue_follow without
-- the events.
function RS.follow_quietly(S)
	local E = RS.E()
	local syncing = lookup_path(fb.state(S.box), "execution.syncActive") == true
	if not S.follow or syncing == S.hue_streaming then
		return
	end
	S.hue_streaming = syncing
	for _, key in ipairs(E.tv_lamps) do
		local rid = E.rids[key]
		S.streaming[rid] = syncing or nil
		S.view[rid].mode = syncing and "streaming" or "normal"
		if syncing then
			S.output[rid] = "tv"
		end
	end
end

-- The Hue Bridge driver restarted (an update in place): its persisted values
-- and properties kept, everything else new. For `down_ms` it is gone: the box,
-- the light and the fakes run on, a message to the bridge is lost, and
-- `during(S)` runs at the start of that time (a Room Off nobody heard).
function RS.restart_bridge(S, down_ms, during)
	local old = S.bridge
	local persist, props = {}, {}
	for key, v in pairs(old.C4.persist) do
		persist[key] = v
	end
	for key, v in pairs(old.Properties) do
		props[key] = v
	end
	if type(old.OnDriverDestroyed) == "function" then
		pcall(fake.as, old, old.OnDriverDestroyed, "DIT_UPDATING")
	end
	for _, timer in ipairs(old.C4.timers) do
		timer.active = false
	end
	old.C4.removed = true
	if during then
		during(S)
	end
	local left = down_ms or 1000
	while left > 0 do
		local d = math.min(1000, left)
		RG.advance_box(S.box, d)
		S.c4.advance(d)
		S.lc4.advance(d)
		fake.pump()
		RS.follow_quietly(S)
		left = left - d
	end
	local project, bindings, places = fake.project, old.C4.bindings, old.C4.project_properties
	S.bridge = fake.load_driver("hue_bridge", props)
	fake.project = project
	S.bc4 = S.bridge.C4
	S.bc4.now_ms = old.C4.now_ms + (down_ms or 1000)
	for key, v in pairs(persist) do
		S.bc4.persist[key] = v
	end
	S.bc4.bindings = bindings
	S.bc4.project_properties = places
	if S.older ~= nil then
		BR.older_box(S)
	end
	fake.pair(S.bridge, S.light, { light_id = BR.LIGHT_ID, bind = false })
	fake.pair(S.bridge, S.denv, { light_id = BOX_DEVICE, bind = false })
	S.as_bridge = function(fn, ...) return fake.as(S.bridge, fn, ...) end
	BR.install_transport(S.T, S.c4)
	S.first, S.stream = 1, nil
	fake.as(S.bridge, S.bridge.OnDriverInit, "DIT_UPDATING")
	fake.as(S.bridge, S.bridge.OnDriverLateInit, "DIT_UPDATING")
	BR.settle(S)
	fake.as(S.bridge, function() S.bc4.advance(2500) end)
	BR.settle(S)
	RS.catch_up(S, 2500)
	S.lc4.advance(2500)
	BR.settle(S)
end

-- Composer binds the box to the bridge again: the box says hello (with the
-- room as it sees it).
function RS.rebind(S)
	S.as(S.denv.OnBindingChanged, 1, "HUE_SYNCBOX", true, S.bc4.device_id, 2)
	BR.settle(S)
end

-- A second sync box (RC104), played as a peer on the wire: a device Director
-- shows bound on the bridge's connection 2 that says hello for the Office
-- area and sends its room's events.
function RS.peer(S, area_id)
	local E = RS.E()
	local id, seq = 2302, 0
	local template = BR.box_said(S, 0, "HUE_SYNCBOX_HELLO")[1]
	local bridge_id = template and template.params.bridge_id or BR.HUE_ID
	if not fake.project.devices[id] then
		fake.add_device(id, { name = "Office Sync Box", driver = "hue_syncbox.c4z", proxy = false, room_id = ROOM })
		table.insert(S.bc4.bindings, { provider = S.bc4.device_id, provider_binding = 2, consumer = id,
			consumer_binding = 1, class = "HUE_SYNCBOX" })
	end
	local peer = {}
	local function base()
		return { device_id = tostring(id), box_id = "0A1B2C3D4E80", bridge_id = bridge_id,
			area_id = area_id or E.area_rids.office }
	end
	function peer.hello(room)
		local p = base()
		p.syncing, p.keeping, p.sessions, p.room = "false", "false", "true", room
		S.as_bridge(S.bridge.ExecuteCommand, "HUE_SYNCBOX_HELLO", p)
		BR.settle(S)
	end
	function peer.room(event)
		seq = seq + 1
		local p = base()
		p.event, p.at, p.seq, p.via = event, string.format("%.0f", S.bc4.now_ms), tostring(seq), "director"
		S.as_bridge(S.bridge.ExecuteCommand, "HUE_SYNCBOX_ROOM", p)
		BR.settle(S)
	end
	return peer
end

-- Hue streams area `key` ("tv", "office") on its own (another app, the Hue
-- app), or stops it.
function RS.hue_stream(S, key, on)
	local E = RS.E()
	local lamps = key == "tv" and E.tv_lamps or E.office_lamps
	for _, lamp in ipairs(lamps) do
		local rid = E.rids[lamp]
		S.streaming[rid] = on or nil
		S.view[rid].mode = on and "streaming" or "normal"
		if on then
			S.output[rid] = "tv"
		end
	end
	BR.event(S, E.events.area_status(key, on and "active" or "inactive"))
	BR.event(S, E.events.lamp_mode(lamps, on and "streaming" or "normal"))
end

-- 6.3 items 21, 10 and 12: the session's life.
suite("restore-sessions", function()
	local box = CFG.routing.restore_sessions
	if not box then
		return skip("restore: the sessions", "E2E_ROUTING has no restore_sessions box")
	end
	local T, S = RS.start(box, { older_box = false })
	if not T then
		return
	end
	local R = RS.fx()
	local HELD_EVENING = "Living Room TV: scene Evening, 5 lamps"
	local NOTHING = "Living Room TV: nothing held"
	local function evening()
		RS.hue_recall(S, "evening")
	end
	local function one_recall(pn, key)
		local scenes = RS.scene_puts(S, pn)
		return #scenes == 1 and scenes[1].key == key
	end

	-- 21. The syncs with no session (RC137) keep #602's per-stop put-back. A
	-- room that was already on when no capture was held (the box's first
	-- input came from a room it had not seen off): a stop puts each lamp back
	-- to its own state, with the fades of 2.8.
	eq("21: the room was on before any capture: nothing held", "", tostring(S.bridge.Properties["Held Room State"]))
	local pn, k = #S.puts, #log_lines
	fb.event(box, "app_stop", {})
	RS.until_(S, function() return S.hue_streaming == false end, 20000)
	BR.tick(S, 10000)
	eq("21: a room already on, no capture: the stop puts the TV Left back to its own state", "on 60/370/" .. BR.UP_MS,
		RS.lamp(S, pn, "tv_left"))
	eq("21: ... the TV Right (off before) a bare off", "off/" .. BR.AWAY_MS, RS.lamp(S, pn, "tv_right"))
	eq("21: ... no scene recalled", 0, #RS.scene_puts(S, pn))
	check("21: ... Last Action: their state from before the sync", RS.said(S, k, "their state from before the sync"))
	-- A stream the box did not start (the Hue app's, with the room off).
	RS.room_off(S)
	BR.tick(S, 15000)
	S.follow = false
	RS.hue_stream(S, "tv", true)
	BR.tick(S, 20000, 5000)
	pn = #S.puts
	RS.hue_stream(S, "tv", false)
	BR.tick(S, 10000)
	check("21: a Hue app stream with the room off: put back at its stop", RS.lamp(S, pn, "tv_left"):find("^on ") ~= nil
		and RS.lamp(S, pn, "tv_right") == "off/" .. BR.AWAY_MS, RS.line(S, pn))
	-- An unbound stream: the Office area, which no bound box names.
	RS.hue_stream(S, "office", true)
	BR.tick(S, 20000, 5000)
	pn = #S.puts
	RS.hue_stream(S, "office", false)
	BR.tick(S, 15000)
	check("21: an unbound stream (Office): its lamps are put back at its stop", RS.lamp(S, pn, "desk") == "off/"
		.. BR.AWAY_MS and RS.lamp(S, pn, "shelf"):find("^on 100/") ~= nil, RS.line(S, pn))
	S.hue_streaming, S.follow = false, true
	BR.tick(S, 5000)
	-- An older box (no `sessions`): its room's events never reach the bridge
	-- and a stop puts the lamps back (DD25).
	S.older = true
	RS.rebind(S)
	pn = RS.session(S, evening)
	check("21: an older box: nothing is held", RS.held(S) ~= HELD_EVENING, RS.held(S))
	RS.room_off(S)
	RS.back(S, pn)
	eq("21: ... the room's off recalls nothing", 0, #RS.scene_puts(S, pn))
	check("21: ... the stop puts each lamp back to its own state", RS.lamp(S, pn, "tv_left") == "on 50/"
		.. R.mirek.evening .. "/" .. BR.UP_MS, RS.line(S, pn))
	check("21: ... the older box's room events were dropped", (S.dropped_rooms or 0) >= 2, tostring(S.dropped_rooms))
	S.older = false
	RS.rebind(S)

	-- 10. A room_on with no sync and a room_off: dropped silently (2.2 step 4).
	RS.room_off(S)
	BR.tick(S, 15000)
	S.as(set_property, S.denv, "HDMI 1 Sync Mode", "Do not sync")
	local m, e = #S.c4.sent, #S.bc4.events_fired
	pn = #S.puts
	RS.room_on(S)
	BR.tick(S, 15000)
	check("10: the room_on is held", RS.held(S) ~= NOTHING, RS.held(S))
	RS.room_off(S)
	BR.tick(S, 15000)
	eq("10: no sync: the room_on and the room_off are sent", "room_on/director, room_off/director", RS.rooms(S, m))
	eq("10: ... and drop silently: nothing sent", "nothing", RS.line(S, pn))
	eq("10: ... no Lights Put Back", 0, RS.fired(S, e))
	eq("10: ... nothing held", NOTHING, RS.held(S))
	S.as(set_property, S.denv, "HDMI 1 Sync Mode", "Automatic")
	-- The Navigator's disable click returns at once, the room still on; the
	-- later room_off finds nothing.
	pn = RS.session(S, evening)
	m = #S.c4.sent
	RS.press(S)
	BR.settle(S)
	RS.back(S, pn)
	eq("10: the disable click is a user_disable", "user_disable/navigator", RS.rooms(S, m))
	check("10: ... Evening comes back at once", one_recall(pn, "evening"), RS.line(S, pn))
	pn, e = #S.puts, #S.bc4.events_fired
	RS.room_off(S)
	BR.tick(S, 15000)
	eq("10: the later room_off finds none", "nothing", RS.line(S, pn))
	eq("10: ... no Lights Put Back", 0, RS.fired(S, e))
	-- A hello that says the room is off drops a capture taken with the room
	-- on: the room_off was lost (the box's message never arrived); the STATE
	-- that carried the room off dropped nothing.
	pn = RS.session(S, evening)
	k = #log_lines
	m = #S.c4.sent
	RS.room_off(S)
	RS.hold(S)
	BR.settle(S)
	local states = BR.box_said(S, m, "HUE_SYNCBOX_STATE")
	check("10: the STATE says the room is off", #states > 0 and states[#states].params.room == "off",
		states[#states] and json.encode(states[#states].params))
	eq("10: ... and drops nothing", HELD_EVENING, RS.held(S))
	BR.tick(S, 15000)
	RS.rebind(S)
	BR.tick(S, 5000)
	eq("10: a hello that says off drops it (20: the drops)", NOTHING, RS.held(S))
	eq("10: ... nothing is sent to any lamp", "nothing", RS.line(S, pn))
	check("10: ... Last Action says so", RS.said(S, k, "held room state dropped: the room went off unseen; 5 lamps stay "
		.. "as the TV left them"))
	-- A bridge restart between the events keeps the capture (the hello says on).
	RS.session(S, evening)
	RS.restart_bridge(S, 2000)
	BR.tick(S, 10000)
	eq("10: after a bridge restart the persisted capture holds", HELD_EVENING, RS.held(S))
	pn = #S.puts
	RS.room_off(S)
	RS.back(S, pn)
	check("10: ... the room_off recalls Evening", one_recall(pn, "evening"), RS.line(S, pn))
	-- A restart with a hello that says off does not keep it: the room went off
	-- while the bridge was down.
	pn = RS.session(S, evening)
	k = #log_lines
	RS.restart_bridge(S, 3000, function() RS.room_off(S) end)
	BR.tick(S, 10000)
	eq("10: a restart whose hello says off: dropped", NOTHING, RS.held(S))
	eq("10: ... nothing sent", "nothing", RS.line(S, pn))
	check("10: ... Last Action says so", RS.said(S, k, "held room state dropped: the room went off unseen"))

	-- 12. The order of the box's messages: the room_off's ROOM and the STATE
	-- that carries the room off, either way round: the return runs.
	pn = RS.session(S, evening)
	m = #S.c4.sent
	RS.room_off(S)
	local sequence = {}
	for i = m + 1, #S.c4.sent do
		local x = S.c4.sent[i]
		if x.id == S.bc4.device_id and (x.command == "HUE_SYNCBOX_ROOM" or x.command == "HUE_SYNCBOX_STATE") then
			sequence[#sequence + 1] = x.command == "HUE_SYNCBOX_ROOM" and "ROOM" or ("STATE:" .. tostring(x.params.room))
		end
	end
	check("12: the box sends the ROOM, then the STATE with the room off", table.concat(sequence, ",")
		:find("^ROOM,STATE:off") ~= nil, table.concat(sequence, ","))
	RS.back(S, pn)
	check("12: ROOM then STATE: the return runs (the STATE drops nothing)", one_recall(pn, "evening"), RS.line(S, pn))
	pn = RS.session(S, evening)
	RS.room_off(S)
	local held = RS.hold(S)
	BR.settle(S)
	RS.release(S, held)
	RS.back(S, pn)
	check("12: STATE then ROOM: the return runs", one_recall(pn, "evening"), RS.line(S, pn))
	-- A click session: the Navigator starts a sync with the room off; the
	-- STATE the stream's start produces keeps it; the disable click returns.
	RS.room_off(S)
	BR.tick(S, 15000)
	evening()
	BR.tick(S, 10000)
	m = #S.c4.sent
	RS.press(S)
	BR.settle(S)
	eq("12: the click with the room off is a user_enable", "user_enable/navigator", RS.rooms(S, m))
	eq("12: ... it holds Evening", HELD_EVENING, RS.held(S))
	check("12: ... the sync streams", RS.until_(S, function() return S.hue_streaming == true end, 20000))
	BR.tick(S, 20000, 5000)
	states = BR.box_said(S, m, "HUE_SYNCBOX_STATE")
	check("12: ... the STATEs since said the room off", #states > 0 and states[#states].params.room == "off",
		states[#states] and json.encode(states[#states].params))
	eq("12: ... the click session survives them", HELD_EVENING, RS.held(S))
	pn = #S.puts
	RS.press(S)
	BR.settle(S)
	RS.back(S, pn)
	check("12: the disable click returns Evening", one_recall(pn, "evening"), RS.line(S, pn))

	T:close()
end)

-- 6.3 items 16, 17 and 20: the bridge's restarts, two boxes and the drops (a
-- suite and a box of their own beside restore-sessions, for the run's time).
suite("restore-restarts", function()
	local box = CFG.routing.restore_restarts
	if not box then
		return skip("restore: restarts and drops", "E2E_ROUTING has no restore_restarts box")
	end
	local T, S = RS.start(box)
	if not T then
		return
	end
	local E = RS.E()
	local NOTHING = "Living Room TV: nothing held"
	local function evening()
		RS.hue_recall(S, "evening")
	end
	local function one_recall(pn, key)
		local scenes = RS.scene_puts(S, pn)
		return #scenes == 1 and scenes[1].key == key
	end
	local pn, k

	-- 16. A bridge restart inside a pending return's wait: the room went off
	-- while a lamp still streamed (another app); the hello that says off only
	-- confirms the armed return, which runs once after the resync.
	pn = RS.session(S, evening)
	S.follow = false
	RS.room_off(S)
	BR.tick(S, 5000)
	eq("16: the return waits for the stream to end", 0, #RS.scene_puts(S, pn))
	RS.restart_bridge(S, 3000, function()
		for _, key in ipairs(E.tv_lamps) do
			S.streaming[E.rids[key]] = nil
			S.view[E.rids[key]].mode = "normal"
		end
	end)
	S.hue_streaming, S.follow = false, true
	RS.back(S, pn)
	check("16: after the restart the armed return runs, once", one_recall(pn, "evening"), RS.line(S, pn))
	eq("16: ... Lights Put Back once (the restarted bridge's events)", 1, RS.fired(S, 0))
	-- The same with the return armed 3 minutes before the bridge is back: a
	-- missed edge, dropped (RETURN_RESUME_S), nothing sent.
	pn = RS.session(S, evening)
	k = #log_lines
	S.follow = false
	RS.room_off(S)
	BR.tick(S, 5000)
	RS.restart_bridge(S, 180000, function()
		for _, key in ipairs(E.tv_lamps) do
			S.streaming[E.rids[key]] = nil
			S.view[E.rids[key]].mode = "normal"
		end
	end)
	S.hue_streaming, S.follow = false, true
	BR.tick(S, 15000)
	eq("16: a return armed 3 minutes before the restart: nothing sent", "nothing", RS.line(S, pn))
	eq("16: ... nothing held", NOTHING, RS.held(S))
	check("16: ... Last Action says it was dropped", RS.said(S, k, "held room state dropped"))
	-- The first lamp's `streamed` is written at once: a reload 2 s after the
	-- stream starts still returns at the room_off.
	RS.room_off(S)
	BR.tick(S, 15000)
	evening()
	BR.tick(S, 10000)
	RS.room_on(S)
	RS.until_(S, function() return S.hue_streaming == true end, 20000, 500)
	BR.tick(S, 2000)
	RS.restart_bridge(S, 1000)
	BR.tick(S, 10000)
	pn = #S.puts
	RS.room_off(S)
	RS.back(S, pn)
	check("16: a reload 2 s into the stream: the room_off still returns Evening", one_recall(pn, "evening"),
		RS.line(S, pn))

	-- 17. Two boxes, one shared lamp (RC104): the Floor Lamp is in the TV area
	-- and in the Office area, which a second box manages. The TV's session
	-- captures it first; the Office's captures only its own two; the lamp
	-- goes back when the last session holding it ends.
	local peer = RS.peer(S)
	peer.hello("off")
	RS.session(S, RS.no_scene)
	peer.room("room_on")
	check("17: the Office's capture leaves the shared lamp to the TV's (2 lamps)", RS.held(S):find("^Office: .-2 lamps")
		~= nil, RS.held(S))
	S.follow = false
	fb.event(box, "app_stop", {})
	BR.tick(S, 5000)
	RS.hue_stream(S, "tv", false)
	RS.hue_stream(S, "office", true)
	BR.tick(S, 20000, 5000)
	pn = #S.puts
	RS.room_off(S)
	RS.back(S, pn, 20000)
	eq("17: the TV's return leaves the shared lamp, which the Office streams", "none", RS.lamp(S, pn, "floor"))
	RS.hue_stream(S, "office", false)
	BR.tick(S, 5000)
	pn = #S.puts
	peer.room("room_off")
	RS.back(S, pn, 20000)
	check("17: the Office's return, the last session holding it, puts the shared lamp back", RS.lamp(S, pn, "floor")
		~= "none", RS.line(S, pn))
	S.hue_streaming, S.follow = false, true
	BR.tick(S, 5000)

	-- 20. The drops of 2.2 step 5 (the hello's is item 10's): the age cap and
	-- Forget Pairing send nothing and say so.
	-- The age cap, with session.SESSION_MAX_H set to 72 s in the fake (it is
	-- 14 h: the fake clock cannot run 14 hours of the box's and the bridge's
	-- timers); a resync after it (the event stream reconnecting) drops it.
	pn, k = RS.session(S, evening)
	S.follow = false
	fb.event(box, "app_stop", {})
	BR.tick(S, 5000)
	RS.hue_stream(S, "tv", false)
	local session_mod = require("bridge.session")
	local max_h = session_mod.SESSION_MAX_H
	session_mod.SESSION_MAX_H = 0.02
	BR.tick(S, 80000, 5000)
	fake.as(S.bridge, function() S.stream:done(56, "Failure when receiving data from the peer") end)
	BR.tick(S, 20000)
	session_mod.SESSION_MAX_H = max_h
	eq("20: a session past SESSION_MAX_H, found by a resync: dropped", NOTHING, RS.held(S))
	eq("20: ... nothing sent", "nothing", RS.line(S, pn))
	check("20: ... Last Action says so", RS.said(S, k, "held room state dropped: older than "))
	S.hue_streaming, S.follow = false, true
	pn = RS.session(S, evening)
	k = #log_lines
	S.as(action, S.denv, "Forget Pairing", { Confirm = "Yes" })
	BR.tick(S, 20000)
	eq("20: Forget Pairing at the box: dropped", NOTHING, RS.held(S))
	check("20: ... Last Action says so", RS.said(S, k, "held room state dropped: the pairing changed"))
	local sent_after = 0
	for _, list in pairs(RS.lamp_puts(S, pn)) do
		sent_after = sent_after + #list
	end
	eq("20: ... nothing sent to a lamp by the drop", 0, sent_after + #RS.scene_puts(S, pn))
	T:close()
end)

-- 6.3 items 9 and 19: a Control4 Advanced Lighting scene (2.7), with
-- als.ENABLED set in the fake (it ships false until the probes pass) and the
-- fake agent of tests/helpers/fake_als.lua in the bridge's runtime.
suite("restore-als", function()
	local box = CFG.routing.restore_als
	if not box then
		return skip("restore: Advanced Lighting", "E2E_ROUTING has no restore_als box")
	end
	local T, S = RS.start(box)
	if not T then
		return
	end
	local E = RS.E()
	local fake_als = require("helpers.fake_als")
	local als = require("bridge.als")
	local entry = S.bc4.persist.hue_lights and S.bc4.persist.hue_lights[E.rids.tv_left] or {}
	local LEFT = tonumber(entry.device_id) or BR.LIGHT_ID -- the TV Left's Hue Light device
	-- The TV Left's light_v2 proxy (the project's, else one bound on 5001 as
	-- Composer binds it): the registry may lack its id, and proxy_of resolves
	-- it (5.6, RC145).
	local rec = fake.project.devices[LEFT]
	local PROXY = rec and rec.proxy_id
	if not PROXY then
		PROXY = 2099
		table.insert(S.bc4.bindings, { provider = LEFT, provider_binding = 5001, consumer = PROXY,
			consumer_binding = 5001, class = "LIGHT_V2" })
	end
	local DIMMER = 9001 -- a Control4 dimmer, not ours
	fake.add_device(DIMMER, { name = "Hall Dimmer", driver = "dimmer.c4z", proxy = "light_v2", proxy_id = 9002,
		room_id = ROOM })
	local agent = fake_als.new({ scenes = {
		{ id = 7, name = "Evening", active = true, members = { { device_id = LEFT, level = 60 },
			{ device_id = 9002, level = 50 } } },
		{ id = 8, name = "Evening (Toggle)", active = true, members = { { device_id = LEFT, level = 0 } } },
	} })
	agent:install(S.bc4, fake)
	-- The agent's burst after an ACTIVATE_SCENE: each Hue member's own
	-- command through its Hue Light device (SET_BRIGHTNESS_TARGET), as the
	-- agent drives a reduced_als_support light (2.7).
	local played = 0
	local each_step = S.each_step
	S.each_step = function(S_, d)
		each_step(S_, d)
		while played < #agent.activations do
			played = played + 1
			fake.as(S.light, S.light.ReceivedFromProxy, 5001, "SET_BRIGHTNESS_TARGET", { LIGHT_BRIGHTNESS_TARGET = "60",
				RATE = "1000" })
		end
	end
	local function never_to_dimmer(from)
		for i = from + 1, #S.bc4.sent do
			local x = S.bc4.sent[i]
			if x.id == DIMMER or x.id == 9002 then
				return false
			end
		end
		return true
	end
	-- TV Left at the scene's 60 % before the room powers on.
	local function left_at_60()
		BR.hue_change(S, "tv_left", { on = true, brightness = 60 })
	end
	local sent0 = #S.bc4.sent

	-- 9. The mixed scene: captured through the agent at the room_on, activated
	-- once at the room_off after the Hue recalls (none here); its burst is no
	-- word; the TV Left gets no PUT of its own; the dimmer hears nothing of ours.
	als.ENABLED = true
	local pn, k, e = RS.session(S, left_at_60)
	eq("9: the capture read the agent's list once", 1, agent:count("GET_SCENE_LIST"))
	eq("9: ... Held Room State names the Advanced Lighting scene", "Living Room TV: Advanced Lighting scene Evening, "
		.. "5 lamps", RS.held(S))
	RS.room_off(S)
	RS.back(S, pn)
	eq("9: one ACTIVATE_SCENE, with its id (not its Toggle companion)", "7", table.concat(agent.activations, ","))
	local last_call = agent.calls[#agent.calls] or {}
	check("9: ... and nothing is read from the agent after it", last_call.name == "SendToDevice"
		and last_call.args[2] == "ACTIVATE_SCENE", json.encode(last_call))
	eq("9: ... no Hue scene recalled", 0, #RS.scene_puts(S, pn))
	local left = RS.lamp_puts(S, pn).tv_left or {}
	check("9: ... the TV Left's only PUT is the agent's own command (no put-back of ours)", #left == 1
		and RS.say(left[1]):find("^on 60/") ~= nil, RS.line(S, pn))
	eq("9: ... the burst is no word: Lights Put Back Result", "restored", RS.var(S, "Lights Put Back Result"))
	check("9: ... the other lamps take the default (by day: off)", RS.all(S, pn, { "tv_strip", "tv_right", "tv_bar",
		"floor" }, "off/" .. BR.AWAY_MS), RS.line(S, pn))
	check("9: ... Last Action: the Advanced Lighting scene activated", RS.said(S, k, "Advanced Lighting scene Evening "
		.. "activated"))
	eq("9: ... Lights Put Back once", 1, RS.fired(S, e))
	-- The agent silent at the return: nothing activated; the scene's Hue
	-- members take their own state from the capture (the fallback).
	local function fallback_case(what, before_off, after)
		local n = #agent.activations
		pn, k = RS.session(S, left_at_60)
		before_off()
		RS.room_off(S)
		RS.back(S, pn)
		after()
		eq("9: " .. what .. ": nothing activated", n, #agent.activations)
		eq("9: " .. what .. ": the TV Left gets its own state (the fallback)", "on 60/370/" .. BR.UP_MS,
			RS.lamp(S, pn, "tv_left"))
		return k
	end
	k = fallback_case("the agent silent", function() agent.fail.GET_SCENE_LIST = "nil" end,
		function() agent.fail.GET_SCENE_LIST = nil end)
	check("9: the agent silent: Last Action says so", RS.said(S, k, "not activated: the agent did not answer"))
	k = fallback_case("the scene renamed", function() agent:rename(7, "Evening Glow") end,
		function() agent:rename(7, "Evening") end)
	check("9: the scene renamed: Last Action says it changed", RS.said(S, k, "not activated: it changed since"))
	-- A Hue member beyond the sync's rooms: the TV Zone light (TV Left and the
	-- Desk Lamp, in no room of the sync) joined the scene since the capture.
	k = fallback_case("a Hue member beyond the sync's rooms", function()
		agent:set_members(7, { { device_id = LEFT, level = 60 }, { device_id = 9002, level = 50 },
			{ device_id = BR.ZONE_DEVICE, level = 60 } })
	end, function()
		agent:set_members(7, { { device_id = LEFT, level = 60 }, { device_id = 9002, level = 50 } })
	end)
	check("9: beyond the rooms: Last Action says so", RS.said(S, k, "not activated: it reaches beyond the sync's rooms"))
	check("9: nothing is ever sent to the Control4 dimmer by this driver", never_to_dimmer(sent0))
	-- als.ENABLED false: nothing is read at the capture; the default applies.
	als.ENABLED = false
	local calls = #agent.calls
	pn = RS.session(S, left_at_60)
	RS.room_off(S)
	RS.back(S, pn)
	eq("9: ENABLED false: nothing read from the agent at the capture or the return", calls, #agent.calls)
	eq("9: ... the TV Left takes the default (by day: off)", "off/" .. BR.AWAY_MS, RS.lamp(S, pn, "tv_left"))

	-- 19. The guards (DD29). A Watch scene the agent already tracks as active
	-- at the read, whose level differs from the TV Left's as of the trigger:
	-- not captured.
	als.ENABLED = true
	agent:set_active(7, false)
	agent:set_active(8, false)
	agent:add({ id = 11, name = "Watch", active = true, members = { { device_id = LEFT, level = 10 } } })
	pn = RS.session(S, left_at_60)
	eq("19: a Watch scene that disagrees with the lamps as of the trigger: no Advanced Lighting fact",
		"Living Room TV: 5 lamps, no scene", RS.held(S))
	RS.room_off(S)
	RS.back(S, pn)
	agent:set_active(11, false)
	-- An all-off scene tracked active (a Goodnight): none; the default applies.
	agent:add({ id = 13, name = "Goodnight", active = true, members = { { device_id = LEFT, level = 0 },
		{ device_id = 9002, level = 0 } } })
	pn = RS.session(S, left_at_60)
	eq("19: an all-off scene tracked active: no fact", "Living Room TV: 5 lamps, no scene", RS.held(S))
	RS.room_off(S)
	RS.back(S, pn)
	eq("19: ... the default applies (by day: off)", "off/" .. BR.AWAY_MS, RS.lamp(S, pn, "tv_left"))
	agent:set_active(13, false)
	-- The members cache: a second trigger reads the list again but not the
	-- scene (MEMBERS_TTL_S).
	agent:set_active(7, true)
	pn = RS.session(S, left_at_60)
	RS.room_off(S)
	RS.back(S, pn)
	local scenes_read, lists_read = agent:count("GET_SCENE"), agent:count("GET_SCENE_LIST")
	RS.room_off(S)
	BR.tick(S, 15000)
	RS.room_on(S)
	BR.tick(S, 5000)
	eq("19: a second trigger: the list once more", lists_read + 1, agent:count("GET_SCENE_LIST"))
	eq("19: ... the members from the cache: no GET_SCENE", scenes_read, agent:count("GET_SCENE"))
	-- A member named by the light's proxy id, which the registry lacks:
	-- resolved through proxy_of (the proxy bound on 5001), cached.
	agent:set_members(7, { { device_id = PROXY, level = 60 }, { device_id = 9002, level = 50 } })
	agent:rename(7, "Evening Light") -- a new name: the cache misses
	pn = RS.session(S, left_at_60)
	eq("19: a member by the light's proxy id, resolved through proxy_of: captured",
		"Living Room TV: Advanced Lighting scene Evening Light, 5 lamps", RS.held(S))
	RS.room_off(S)
	RS.back(S, pn)
	agent:set_members(7, { { device_id = LEFT, level = 60 }, { device_id = 9002, level = 50 } })
	agent:rename(7, "Evening")
	-- A call slower than SLOW_MS: the next trigger skips the agent.
	agent.latency.GET_SCENE_LIST = 1500
	RS.room_off(S)
	BR.tick(S, 15000)
	RS.room_on(S)
	BR.tick(S, 2000)
	agent.latency.GET_SCENE_LIST = nil
	lists_read = agent:count("GET_SCENE_LIST")
	RS.room_off(S)
	BR.tick(S, 15000)
	RS.room_on(S)
	BR.tick(S, 2000)
	eq("19: after a call slower than SLOW_MS the next trigger skips the agent", lists_read,
		agent:count("GET_SCENE_LIST"))
	check("19: still nothing sent to the dimmer", never_to_dimmer(sent0))
	als.ENABLED = false
	T:close()
end)


-- 6.3 item 11: #609, the sources' lifecycle (section 3), behind a receiver,
-- on the box alone: a source replaced by another driver for the same
-- hardware is offered its stored mode and the click moves it (SC3, SL5, SL6);
-- a restored project whose id now names another device holds the stored mode
-- (SC8, SC18); the Status tail's short forms (3.5).
suite("restore-sources", function()
	local box = CFG.routing.restore_sources
	if not box then
		return skip("restore: the sources (#609)", "E2E_ROUTING has no restore_sources box")
	end
	local T, denv, c4 = routing_start(box, routing_project(2000), "behind_receiver", "sources")
	if not T then
		return
	end
	local through = { SRC.receiver.proxy, box_proxy(), SRC.tv.proxy }
	local function watch(proxy)
		step(c4, function()
			room_set(selection("watch", { proxy = proxy }, { proxy, through[1], through[2], through[3] }))
			director(denv, "ON")
			director(denv, "SET_INPUT", video_input(1))
		end, nil, 6000)
	end
	local function item(prefix)
		for _, it in ipairs(denv.SourceList()) do
			if tostring(it.text):sub(1, #prefix) == prefix then
				return it.value, it.text
			end
		end
		return nil, nil
	end
	local function items()
		local out = {}
		for _, it in ipairs(denv.SourceList()) do
			out[#out + 1] = tostring(it.text)
		end
		return table.concat(out, " | ")
	end
	local function project_changed()
		denv.OnSystemEvent("<OnPIP/>")
		c4.advance(2000)
	end

	-- The PS5 set to Video, then replaced by another driver for the same
	-- console: same name, new ids (the game console of 2026-12-04).
	watch(SRC.ps5.proxy)
	action(denv, "Set Source Sync Mode", { Source = "source:" .. SRC.ps5.proxy, Mode = "Video" })
	c4.advance(1000)
	check("11: the PS5 set to Video", tostring(P(denv, "Source Sync Modes")):find("PS5: Video", 1, true) ~= nil,
		P(denv, "Source Sync Modes"))
	local NEW_PS5 = 513
	fake.replace_device(SRC.ps5.id, { id = 413, proxy_id = NEW_PS5 })
	project_changed()
	watch(NEW_PS5)
	project_changed()
	local offer, text = item("Offer: ")
	eq("11: a replaced source: the offer names the new device and the stored mode (SC3, 3.5)",
		"Offer: PS5 (device " .. NEW_PS5 .. ") replaces a source set to Video: give it Video", text or items())
	check("11: ... the Status tail's short form", tostring(P(denv, "Status")):find("sources: 1 offer waits", 1, true)
		~= nil,
		P(denv, "Status"))
	check("11: ... nothing is applied by itself: the new PS5 is not yet set", tostring(P(denv, "Source Sync Modes"))
		:find("PS5: Video", 1, true) == nil or tostring(P(denv, "Source Sync Modes")):find("device gone", 1, true) ~= nil,
		P(denv, "Source Sync Modes"))
	local m = #c4.calls
	action(denv, "Set Source Sync Mode", { Source = offer or "", Mode = "Automatic" })
	c4.advance(1000)
	eq("11: the click moves the mode to the new device (SL6)", "Source Sync Mode of PS5: Video (from device "
		.. SRC.ps5.proxy .. ", which it replaces)", said(c4, m, "^Source Sync Mode of"))
	-- (The Status is rewritten at its next refresh: the offer branch of Set
	-- Source Sync Mode, unlike keep, decline and forget, does not refresh it.)
	check("11: ... the offer is gone from the Status", until_(c4, function()
		return tostring(P(denv, "Status")):find("offer waits", 1, true) == nil
	end, 15000), P(denv, "Status"))

	-- A restored project with a reissued id: the Apple TV set to Music, and
	-- after the restore its id names another device (another name, another
	-- driver): at the start the stored Music is held, not applied (SC8, SC18).
	watch(SRC.appletv.proxy)
	action(denv, "Set Source Sync Mode", { Source = "source:" .. SRC.appletv.proxy, Mode = "Music" })
	c4.advance(1000)
	check("11: the Apple TV set to Music", tostring(P(denv, "Source Sync Modes")):find("Apple TV: Music", 1, true) ~= nil,
		P(denv, "Source Sync Modes"))
	local persist, props = {}, {}
	for key, v in pairs(c4.persist) do
		persist[key] = v
	end
	for key, v in pairs(denv.Properties) do
		props[key] = v
	end
	local project, bindings = fake.project, c4.bindings
	fake.rename_device(SRC.appletv.id, "Turntable")
	fake.project.devices[SRC.appletv.id].c4i = "generic_turntable.c4z"
	fake.project.devices[SRC.appletv.id].driver_name = "generic_turntable"
	denv.OnDriverDestroyed()
	denv, c4 = start_driver(T, { persist = persist, project = function(c4_, denv_)
		fake.project = project
		c4_.bindings = bindings
		for key, v in pairs(props) do
			denv_.Properties[key] = v
		end
	end })
	c4.advance(6000)
	check("11: after the restore the stored Music is held for the device now at the id (3.5)",
		tostring(P(denv, "Source Sync Modes")):find("(the Music stored for Apple TV is held)", 1, true) ~= nil,
		P(denv, "Source Sync Modes"))
	local _, held = item("Held: ")
	eq("11: ... the Source list offers to keep it", "Held: Turntable has Music stored for Apple TV: keep it",
		held or items())
	check("11: ... the Status tail's short form", tostring(P(denv, "Status")):find("1 mode held", 1, true) ~= nil,
		P(denv, "Status"))
	T:close()
end)

-- Run ------------------------------------------------------------------------------------------

for _, name in ipairs(order) do
	if wanted(name) then
		suite_name = name
		local ok, err = pcall(suites[name])
		BR.real_clock()
		if not ok then
			check("ran to its end", false, err)
			say("  last log lines:")
			for i = math.max(1, #log_lines - 15), #log_lines do
				say("    %s", log_lines[i])
			end
		end
	end
end

-- F3's hook outlives a harness run: the fake runtime's own handling again.
if type(fake.set_url_transport) == "function" then
	fake.set_url_transport(nil)
end
if log_out then
	log_out:close()
end
say("e2e: %d passed, %d failed, %d skipped", counts.pass, counts.fail, counts.skip)
os.exit(counts.fail > 0 and 1 or 0)
