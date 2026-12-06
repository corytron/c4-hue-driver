-- bridge/devtools.lua's Run Lua (#557, #613; docs/syncbox-probes.md §2.1,
-- docs/dev-loop.md): a signed dev loop command that runs a probe chunk of
-- tools/probes/ in the bridge driver's Lua state, the Advanced Lighting probes
-- AP1 to AP10 of docs/advanced-lighting-agent-research.md among them. It runs
-- only for a command the dev key signed (devloop.execute after the loop
-- verified it), is in no dispatch table (no other driver reaches it with
-- C4:SendToDevice), and a release build has none of it.

local fake = require("helpers.fake_c4")
local log = require("common.log")

describe("bridge/devtools.lua Run Lua", function()
	local IP = "10.0.2.143"
	local CHECK_URL = "https://10.00.02.143/clip/v2/resource/bridge"
	local IDENTITY = '{"bridgeid":"001788FFFE123ABC","modelid":"BSB003","name":"Hue","swversion":"1968096020",'
		.. '"apiversion":"1.68.0"}'
	local BRIDGE_RESOURCE = '{"errors":[],"data":[{"id":"x","type":"bridge","bridge_id":"001788fffe123abc"}]}'

	local env, lines, real_sink

	-- A signed dev loop command, as tools/devctl.py run queues it once the
	-- loop verified its signature: devloop.execute.
	local function signed(name, params)
		return require("common.devloop").execute(name, params or {})
	end

	-- A dev build of the bridge (common.devloop is on the test path, so
	-- bridge/devtools.lua is installed), paired and its identity checked.
	local function dev_bridge()
		local c4
		env, c4 = fake.load_driver("hue_bridge", { ["Event Stream Transport"] = "Web transfer",
			["Bridge IP Address"] = IP })
		c4.persist.hue_app_key = "abc123"
		c4.persist.hue_bridge_id = "001788fffe123abc"
		env.OnDriverLateInit("DIT_STARTUP")
		local t = c4.last_transfer()
		assert(t and t.url == "https://" .. IP .. "/api/0/config", "expected the identity check")
		t:respond(200, IDENTITY)
		t = c4.last_transfer()
		assert(t and t.url == CHECK_URL, "expected the self-check")
		t:respond(200, BRIDGE_RESOURCE)
		return env, c4
	end

	local function since(from)
		local out = {}
		for i = from + 1, #lines do out[#out + 1] = lines[i] end
		return out
	end

	-- `fn()` with a release build's modules: no common.devloop, hence no
	-- bridge/devtools.lua (tools/build.sh strips both).
	local function as_release(fn)
		package.loaded["common.devloop"] = nil
		package.preload["common.devloop"] = function() error("module 'common.devloop' not found") end
		local ok, result = pcall(fn)
		package.preload["common.devloop"] = nil
		package.loaded["common.devloop"] = nil
		assert(ok, result)
		return result
	end

	before_each(function()
		lines = {}
		real_sink = log.sink
		log.sink = function(line) lines[#lines + 1] = line end
		rawset(_G, "RUN_LUA_SEEN", nil)
		rawset(_G, "PROBE_PARAMS", nil)
	end)

	after_each(function()
		log.sink = real_sink
		rawset(_G, "RUN_LUA_SEEN", nil)
		rawset(_G, "PROBE_PARAMS", nil)
		local loop = package.loaded["common.devloop"]
		if type(loop) == "table" and loop.set_signed_commands then
			loop.set_signed_commands(nil)
			loop.set_redactor(nil)
		end
		package.preload["common.devkey"] = nil
		package.loaded["common.devkey"] = nil
		rawset(_G, "__DEVLOOP", nil)
	end)

	-- A chunk that records what it saw: its params and that it ran.
	local CHUNK = "RUN_LUA_SEEN = { room = PROBE_PARAMS.RoomName, minutes = PROBE_PARAMS.Minutes, "
		.. "code = PROBE_PARAMS.Code, name = PROBE_PARAMS.Name }"

	it("runs a signed chunk with its other params in PROBE_PARAMS, cleared afterwards, and says so", function()
		dev_bridge()
		local from = #lines
		assert.is_nil(signed("Run Lua", { Name = "p8", RoomName = "Hue Probe Room", Minutes = "120", Code = CHUNK }))
		assert.same({ room = "Hue Probe Room", minutes = "120", name = "p8" }, rawget(_G, "RUN_LUA_SEEN"),
			"every param but Code")
		assert.is_nil(rawget(_G, "PROBE_PARAMS"), "cleared after the run")
		assert.same({ string.format("Hue Bridge: Run Lua: p8 ran (%d bytes)", #CHUNK) }, since(from))
	end)

	it("names a chunk with no Name 'chunk', and caps a long Name to one line", function()
		dev_bridge()
		local from = #lines
		signed("Run Lua", { Code = "local x = 1" })
		assert.same({ "Hue Bridge: Run Lua: chunk ran (11 bytes)" }, since(from))
		from = #lines
		signed("Run Lua", { Name = "a\nb" .. string.rep("x", 100), Code = "local x = 1" })
		local line = since(from)[1]
		assert.is_nil(line:find("\n", 1, true))
		assert.truthy(line:find("Run Lua: a bx", 1, true), line)
	end)

	it("runs nothing without Code, or when the chunk does not compile", function()
		dev_bridge()
		local from = #lines
		signed("Run Lua", { Name = "empty" })
		assert.same({ "Hue Bridge: Run Lua: no Code; nothing run" }, since(from))
		from = #lines
		signed("Run Lua", { Name = "broken", Code = "RUN_LUA_SEEN = (" })
		assert.is_nil(rawget(_G, "RUN_LUA_SEEN"))
		local said = since(from)
		assert.equal(1, #said)
		assert.truthy(said[1]:find("^Hue Bridge: Run Lua: broken does not compile: "), said[1])
	end)

	it("says a chunk that raised, and clears PROBE_PARAMS all the same", function()
		dev_bridge()
		local from = #lines
		assert.is_nil(signed("Run Lua", { Name = "boom", Code = "error('probe went wrong')" }))
		assert.is_nil(rawget(_G, "PROBE_PARAMS"))
		local said = since(from)
		assert.equal(1, #said)
		assert.truthy(said[1]:find("Run Lua: boom failed: ", 1, true), said[1])
		assert.truthy(said[1]:find("probe went wrong", 1, true), said[1])
	end)

	it("is no ExecuteCommand handler: another driver's SendToDevice or a click runs nothing", function()
		local e = dev_bridge()
		e.ExecuteCommand("Run_Lua", { Code = CHUNK })
		e.ExecuteCommand("Run Lua", { Code = CHUNK })
		e.ExecuteCommand("LUA_ACTION", { ACTION = "Run_Lua", Code = CHUNK })
		assert.is_nil(rawget(_G, "RUN_LUA_SEEN"))
		assert.is_nil(require("common.dispatch").commands["Run_Lua"])
	end)

	it("does not exist in a release build", function()
		as_release(function()
			local e = dev_bridge()
			e.ExecuteCommand("Run_Lua", { Code = CHUNK })
			e.ExecuteCommand("LUA_ACTION", { ACTION = "Run_Lua", Code = CHUNK })
			assert.is_nil(rawget(_G, "RUN_LUA_SEEN"))
			assert.is_nil(package.loaded["bridge.devtools"], "no development module loaded")
		end)
	end)

	it("is listed in the source with the signed commands only", function()
		local file = assert(io.open("src/hue_bridge/bridge/devtools.lua"))
		local text = file:read("*a")
		file:close()
		assert.truthy(text:find("Run_Lua = run_lua,", 1, true))
		assert.is_nil(text:find('dispatch.commands["Run_Lua"]', 1, true))
	end)
end)
