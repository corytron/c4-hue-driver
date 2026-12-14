-- luacheck: no max line length (one put per line)
-- Hand-worked keypad cases for tests/helpers/keypad_replay.lua (#641,
-- docs/keypad-latency-design.md §6), in the format of the GPU fixture
-- (tests/fixtures/gpu/keypad.lua). Each case's `puts` were worked out by
-- reading the code, not by running the replay; the reasoning is in the
-- comments. Constants (code as of 30e0476): HOLD_AFTER_MS 400, DIM_AFTER_ON_MS
-- 600, DOUBLE_TAP_MS 600, FALLBACK_MS 1000, HOLD_TICK_MS 100 (common/device.lua,
-- hue_light/driver.lua); DEBOUNCE_MS 80 after every queue set(), urgent or
-- not, one PUT in flight per rid (bridge/commands.lua); STOP_MODE "level",
-- STOP_GLIDE_MS 1000. Rates are the defaults: click 3000 ms, hold 5000 ms.
-- A put's t is when it leaves Director's FIFO; the k-th put is answered
-- service[k] ms later. Every light here is a dimmable white lamp (no colour
-- rides on a target).
--
-- `expect` holds checks on the levels the proxy heard, for the spec.

return {
	cases = {
		-- 1. One tap of the top button on a light at 40 %.
		-- Press at 0 (no ramp, no previous press: judged plain), click at 100:
		-- dev.on_click -> while on, turnon.while_on goes to the On preset (the
		-- Default On Brightness, 100) -> tap(100, click_up 3000, distance 60)
		-- -> set_brightness(100, 3000 x 60 / 100 = 1800, urgent) -> HUE_SET at
		-- 100 -> queue set, debounce 80 -> PUT at 180, urgent so no token.
		-- The report (180 + 0.6 x 40 + 50 = 254) is the ramp's target, held
		-- back until the ramp ends at 100 + 1800 = 1900 (D10).
		{ id = "hand-1-tap", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 100, button = 0, action = 2 } },
			service = { 40 },
			reports = { 50 },
			puts = {
				{ t = 180, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":100},"dynamics":{"duration":1800}}' },
			},
			expect = { changed = { { t = 1900, level = 100 } } },
		},

		-- 2. A tap, then a stop push on the other button 900 ms later.
		-- The tap as in case 1: ramp record from 40 to 100 over 1800 ms, started
		-- at 100 (the send). Press of the bottom button at 1000: not the same
		-- button (no double-tap window), a ramp runs -> stopped: on_ramp_stop ->
		-- stop_ramp: estimate 40 + 60 x 900 / 1800 = 70 -> HUE_SET brightness
		-- 70, rate STOP_GLIDE_MS 1000, urgent; the proxy hears CHANGED 70 at
		-- once. Debounce -> PUT at 1080 (the tap's PUT was answered at 220).
		-- The click at 1100 is swallowed. Real-timing note: the stop leaves the
		-- controller 80 ms after the press, and the lamp then glides for 1 s.
		{ id = "hand-2-tap-stop", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 100, button = 0, action = 2 },
				{ t = 1000, button = 1, action = 1 }, { t = 1100, button = 1, action = 2 } },
			service = { 40, 40 },
			reports = { 50, 50 },
			puts = {
				{ t = 180, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":100},"dynamics":{"duration":1800}}' },
				{ t = 1080, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":70},"dynamics":{"duration":1000}}' },
			},
			expect = { changed = { { t = 1000, level = 70 } } },
		},

		-- 3. A hold of the top button on a light at 40 %, released at 2000.
		-- The hold timer fires at 400: on -> start_ramp from shown() = 40, up:
		-- hold_plan gives to 100, full 5000, duration 3000, step 2 per tick ->
		-- HUE_DIM up, duration 5000 -> dim_fields -> queue (whole-range start:
		-- urgent) -> PUT at 480. Ticks every 100 ms from 400: at 2000 (the tick
		-- due at 2000 runs before the release at the same instant) 16 ticks ->
		-- 72. Release -> finish: HUE_DIM stop, level 72 -> PUT at 2080, a bare
		-- dimming_delta stop (the level stays in the queue for a refused stop).
		-- The bridge reports 68 (2080 + 24 + 300 = 2404): the lamp lagged the
		-- estimate (it started 80 ms + the service later than the tile).
		{ id = "hand-3-hold-light", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 2000, button = 0, action = 0 } },
			service = { 40, 40 },
			reports = { false, { 300, 68 } },
			puts = {
				{ t = 480, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 2080, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
			},
			expect = { changing = { { t = 400, level = 40, target = 100, rate = 3000 } }, changed = { { t = 2404, level = 68 } } },
		},

		-- 4. A hold of the bottom button on a zone light of 6 lamps at 50 %,
		-- released at 1500 (by the Button Link route).
		-- Hold at 400 -> HUE_DIM down, 5000 -> zone_lights:dim -> group_hold:
		-- 6 lit members <= PER_LIGHT_MAX -> per-light: light queue set() for
		-- lamp1..lamp6 in member order, each its own debounce timer, all due at
		-- 480 and fired in that order -> six transfers into Director's FIFO at
		-- once: lamp1 leaves at 480 (service 40), lamp2 at 520 (41), lamp3 at
		-- 561 (42), lamp4 at 603 (43), lamp5 at 646 (44), lamp6 at 690 (45). The
		-- last lamp starts 210 ms after the first. Release at 1500 -> one HUE_DIM
		-- stop -> group_hold:finish -> a stop to each lamp, debounced to 1580,
		-- then the FIFO again: 1580 (46), 1626 (47), 1673 (48), 1721 (49), 1770
		-- (50), 1820. The last lamp stops 240 ms after the first, and 320 ms
		-- after the release: it keeps dimming that long.
		{ id = "hand-4-hold-zone6", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
			device = { kind = "zone", lamps = 6, level = 50, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "link",
			events = { { t = 0, button = 1, action = 1 }, { t = 1500, button = 1, action = 0 } },
			service = { 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51 },
			reports = { false, false, false, false, false, false, { 300, 45 }, { 300, 45 }, { 300, 44 }, { 300, 44 }, { 300, 43 }, { 300, 43 } },
			puts = {
				{ t = 480, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 520, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 561, q = "light", rid = "lamp3", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 603, q = "light", rid = "lamp4", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 646, q = "light", rid = "lamp5", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 690, q = "light", rid = "lamp6", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 1580, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1626, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1673, q = "light", rid = "lamp3", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1721, q = "light", rid = "lamp4", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1770, q = "light", rid = "lamp5", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1820, q = "light", rid = "lamp6", body = '{"dimming_delta":{"action":"stop"}}' },
			},
		},

		-- 5. A rapid reversal on a light at 40 %: hold top, release at 900, press
		-- bottom 50 ms later and hold it until 2200; the up's stop PUT takes
		-- 500 ms (a slow answer).
		-- Up start at 480 (answered 520). Release at 900 -> stop -> PUT at 980,
		-- in flight until 1480. Bottom press at 950: no ramp record (a hold is
		-- none), another button -> plain; its hold timer fires at 1350: on ->
		-- start_ramp down from shown(), which is still the cache's 40: the up's
		-- stop has neither been reported nor assumed (its fallback is due at
		-- 980 + 1000), so the tile's estimate restarts from the level before
		-- the up hold, not from about 50. HUE_DIM down -> set() at 1350,
		-- debounce due 1430 -> flush finds the stop in flight and returns -> the
		-- stop's answer at 1480 flushes it: PUT at 1480, 130 ms after the hold
		-- began. Release at 2200 -> stop -> PUT at 2280.
		{ id = "hand-5-reversal", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 900, button = 0, action = 0 },
				{ t = 950, button = 1, action = 1 }, { t = 2200, button = 1, action = 0 } },
			service = { 40, 500, 40, 40 },
			reports = { false, false, false, false },
			puts = {
				{ t = 480, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 980, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1480, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 2280, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
			},
			expect = { changing = { { t = 400, level = 40, target = 100, rate = 3000 }, { t = 1350, level = 40, target = 1, rate = 1950 } } },
		},

		-- 6. A tap stopped 50 ms after its click, before its PUT left: the stop
		-- merges into the waiting start.
		-- Tap click at 100 -> HUE_SET 100 over 1800 -> set(), debounce due 180.
		-- Bottom press at 150: the ramp record exists (begin_ramp runs when the
		-- send succeeds, before the bridge has sent anything) -> stop_ramp:
		-- estimate 40 + 60 x 50 / 1800 = 41.67 -> 42 -> HUE_SET 42 over 1000,
		-- urgent -> merged into the pending absolute (brightness 42, rate 1000)
		-- and the debounce re-armed -> one PUT at 230. The tap's start never
		-- reaches Hue.
		{ id = "hand-6-merged-stop", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 100, button = 0, action = 2 },
				{ t = 150, button = 1, action = 1 }, { t = 250, button = 1, action = 2 } },
			service = { 40 },
			reports = { 50 },
			puts = {
				{ t = 230, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":42},"dynamics":{"duration":1000}}' },
			},
		},

		-- 7. A hold from off on a zone light of 2 lamps, released at 2500.
		-- Hold at 400, off -> set_brightness(1, 0): HUE_SET on, brightness 1,
		-- rate 0 (not urgent) -> zone_lights:set -> the group queue (a token
		-- of its burst of 3) -> PUT at 480 on group1. dim_after_on at 1000:
		-- st.on is still false unless the report came: it did (480 + 24 + 50 =
		-- 554, both lamps on at 1) -> start_ramp up from 1 -> HUE_DIM up 5000
		-- -> group_hold: both lamps lit (the bridge's models follow the
		-- report) -> per-light starts at 1080 and 1120. Release at 2500 ->
		-- stops at 2580 and 2620.
		{ id = "hand-7-zone2-hold-from-off", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
			device = { kind = "zone", lamps = 2, level = 30, on = false, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 2500, button = 0, action = 0 } },
			service = { 40, 40, 40, 40, 40 },
			reports = { 50, false, false, false, false },
			puts = {
				{ t = 480, q = "group", rid = "group1", body = '{"on":{"on":true},"dimming":{"brightness":1}}' },
				{ t = 1080, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 1120, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 2580, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 2620, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"stop"}}' },
			},
		},
	},
}
