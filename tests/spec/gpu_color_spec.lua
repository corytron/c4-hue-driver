-- The light's colour and brightness mappings against the cases gpu_toolkit.colorgrid picked
-- from its full grids (docs/gpu-checks-design.md §1, §2 row `color`, #627): every Hue
-- brightness and proxy level, every mirek and Kelvin, every pair of bulb limits, an xy grid
-- over Hue gamuts A, B and C and the Dim/On blend at every level. The tool ran a port of
-- light.state, light.caps and turnon.blend over those grids on the GPU and wrote
-- tests/fixtures/gpu/color.lua: the flagged and worst cases first, then a fixed sample at the
-- edges and a fixed-seed interior sample, each with what the port predicts. Here each case
-- runs through the real modules with the fake runtime's C4:ColorCCTtoXY / C4:ColorXYtoCCT, so
-- a port that drifts from the Lua fails in CI, where no GPU is needed.
--
-- Strings (the HUE_SET values) and whole numbers must match exactly; the xy floats the
-- conversions give, within XY_TOL (the tool predicts them with the same libm pow and the same
-- order of operations as PUC Lua 5.1, so they agree to the last bit here; the tolerance only
-- covers a platform whose pow rounds differently).
--
-- Re-export the fixture whenever the Lua under test changes on purpose (§3), from the
-- repository root (the toolkit is not installed in its venv, hence PYTHONPATH):
--   PYTHONPATH=~/projects/gpu-toolkit ~/projects/gpu-toolkit/.venv/bin/python -m gpu_toolkit.colorgrid \
--     --grid 2000 --seed 1 --export tests/fixtures/gpu/color.lua

local fake = require("helpers.fake_c4")
local fixture = require("fixtures.gpu.color")

local XY_TOL = 1e-12

-- The bulb of the brightness cases: a Hue colour lamp.
local COLOR_LAMP = { has_color = "true", has_cct = "true", mirek_min = "153", mirek_max = "500" }

describe("gpu colorgrid fixture: light.state, light.caps, turnon.blend", function()
	local state, caps, turnon

	before_each(function()
		fake.install_c4()
		package.loaded["light.state"] = nil
		package.loaded["light.caps"] = nil
		package.loaded["light.turnon"] = nil
		state = require("light.state")
		caps = require("light.caps")
		turnon = require("light.turnon")
	end)

	-- A light as HUE_CONFIGURE describes it (all strings), from the case's bulb.
	local function light(bulb)
		local st = state.new()
		state.configure(st, { rid = "l1", has_color = bulb.has_color, has_cct = bulb.has_cct,
			mirek_min = bulb.mirek_min, mirek_max = bulb.mirek_max })
		return st
	end

	local function near(want, got, what)
		assert.is_number(got, what)
		assert.is_true(math.abs(want - got) <= XY_TOL,
			string.format("%s: want %.17g, got %.17g", what, want, got))
	end

	local run = {}

	-- HUE_STATE on/brightness -> LIGHT_BRIGHTNESS_CURRENT.
	function run.hue_brightness(case)
		local st = state.new()
		state.apply_hue(st, { on = case.on, brightness = case.brightness })
		assert.equal(case.want.proxy, state.to_proxy_brightness(st))
	end

	-- SET_BRIGHTNESS_TARGET -> HUE_SET on/brightness/rate.
	function run.proxy_brightness(case)
		local params = state.from_brightness_target(light(COLOR_LAMP), case.target, nil)
		assert.equal(case.want.on, params.on)
		assert.equal(case.want.brightness, params.brightness)
		assert.equal(case.want.rate, params.rate)
	end

	-- A whole level out, the bridge's report back (a house value or an assumed quantizer's).
	function run.brightness_round_trip(case)
		local st = light(COLOR_LAMP)
		local params = state.from_brightness_target(st, case.target, 0)
		assert.equal(case.want.brightness, params.brightness)
		state.apply_hue(st, { on = "true", brightness = case.report })
		assert.equal(case.want.proxy, state.to_proxy_brightness(st))
	end

	-- A colour-temperature report -> LIGHT_COLOR_CURRENT_X/Y with mode 1.
	function run.proxy_color_ct(case)
		local st = state.new()
		state.apply_hue(st, { on = "true", mirek = case.mirek, color_mode = "ct" })
		local x, y, mode = state.to_proxy_color(st)
		near(case.want.x, x, "x")
		near(case.want.y, y, "y")
		assert.equal(case.want.mode, mode)
	end

	-- The same report sent back as the proxy's SET_COLOR_TARGET: the mirek the bulb gets.
	function run.ct_round_trip(case)
		local st = light(case.bulb)
		state.apply_hue(st, { on = "true", mirek = case.mirek, color_mode = "ct" })
		local x, y, mode = state.to_proxy_color(st)
		near(case.want.x, x, "x")
		near(case.want.y, y, "y")
		assert.equal(case.want.mode, mode)
		assert.same(case.want.fields, (state.color_fields(st, x, y, mode)))
	end

	-- A Kelvin picked on the proxy, as its xy with mode 1 [assumed: the proxy converts with the
	-- controller's ColorCCTtoXY], -> the mirek the bulb gets.
	function run.kelvin(case)
		local x, y = C4:ColorCCTtoXY(case.kelvin)
		near(case.want.x, x, "x")
		near(case.want.y, y, "y")
		local fields, why = state.color_fields(light(case.bulb), x, y, state.MODE_CCT)
		assert.same(case.want.fields, fields)
		assert.equal(case.want.reason, why)
	end

	-- SET_COLOR_TARGET xy and mode -> the HUE_SET colour fields, or why none.
	function run.color_fields(case)
		local fields, why = state.color_fields(light(case.bulb), case.x, case.y, case.mode)
		assert.same(case.want.fields, fields)
		assert.equal(case.want.reason, why)
	end

	-- An xy report -> LIGHT_COLOR_CURRENT_X/Y with mode 0, or nothing for an xy outside 0..1.
	function run.hue_xy(case)
		local st = state.new()
		state.apply_hue(st, { on = "true", x = case.x, y = case.y })
		local x, y, mode = state.to_proxy_color(st)
		assert.equal(case.want.x, x)
		assert.equal(case.want.y, y)
		assert.equal(case.want.mode, mode)
	end

	-- HUE_CONFIGURE -> the colour DYNAMIC_CAPABILITIES_CHANGED.
	function run.caps(case)
		assert.same(case.want.caps, caps.params(light(case.bulb)))
	end

	-- The Dim/On blend at a level, then the HUE_SET colour fields of what it gives.
	function run.blend(case)
		local c = turnon.blend(case.dim, case.on_color, case.level, case.top)
		near(case.want.x, c.x, "x")
		near(case.want.y, c.y, "y")
		assert.equal(case.want.mode, c.mode)
		local fields, why = state.color_fields(light(case.bulb), c.x, c.y, c.mode)
		assert.same(case.want.fields, fields)
		assert.equal(case.want.reason, why)
	end

	it("is a colorgrid fixture of at most about 300 cases, every kind known", function()
		assert.equal("colorgrid", fixture.tool)
		assert.is_true(#fixture.cases > 0 and #fixture.cases <= 320)
		for i, case in ipairs(fixture.cases) do
			assert.is_function(run[case.kind], string.format("case %d: unknown kind %s", i, tostring(case.kind)))
		end
	end)

	for i, case in ipairs(fixture.cases) do
		local name = string.format("#%d %s (%s)%s", i, case.kind, case.why,
			case.label and (": " .. case.label) or "")
		it(name, function()
			run[case.kind](case)
		end)
	end
end)
