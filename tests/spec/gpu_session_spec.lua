-- The room session (#613) against the cases of gpu_toolkit.sessionsim (#627, #629,
-- docs/gpu-checks-design.md §1, §2 row session). The tool runs a copy of the room session's
-- decisions (syncbox/triggers.lua, bridge/syncboxes.lua's room glue, bridge/session.lua,
-- bridge/restore.lua and entertainment.lua's session functions) over hundreds of thousands of
-- random timelines on the VM's GPU and checks the invariants of docs/syncbox-restore-design.md.
-- It writes tests/fixtures/gpu/session.lua: the trials that broke an invariant or showed a known
-- finding first, then a sample covering every event kind. Here each trace runs through the real
-- modules (tests/helpers/session_replay.lua) and must make exactly the PUTs and recalls the model
-- predicted. A model that drifts from the Lua fails here, in CI, where no GPU is needed; when the
-- session's Lua changes on purpose, update the model and re-export the fixture in the same change
-- (§3).

local fixture = require("fixtures.gpu.session")
local replay = require("helpers.session_replay").replay

local function puts_of(lines)
	local out = {}
	for _, x in ipairs(lines) do
		local tag = x:sub(1, 2)
		if tag == "P " or tag == "C " then
			out[#out + 1] = x
		end
	end
	table.sort(out)
	return out
end

describe("gpu fixture: the room session (sessionsim)", function()
	it("has cases from the tool", function()
		assert.is_true(#fixture.cases > 0)
	end)

	for _, case in ipairs(fixture.cases) do
		it(string.format("trial %d (%s) makes the PUTs the model predicted", case.id, case.why), function()
			local lines = replay(case.trace)
			for _, x in ipairs(lines) do
				assert.is_nil(x:match("^X "), x)
			end
			assert.are.same(case.puts, puts_of(lines))
		end)
	end
end)
