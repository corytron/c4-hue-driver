-- luacheck: no max line length (one put per line)
-- Hand-worked keypad cases for tests/helpers/keypad_replay.lua (#641,
-- docs/keypad-latency-design.md §6), in the format of the GPU fixture
-- (tests/fixtures/gpu/keypad.lua). Each case's `puts` were worked out by
-- reading the code, not by running the replay; the reasoning is in the
-- comments. Constants (code of 30e0476 with the #641 fixes): HOLD_AFTER_MS
-- 400, DIM_AFTER_ON_MS 600, DOUBLE_TAP_MS 600, FALLBACK_MS 1000, HOLD_TICK_MS
-- 100 (common/device.lua, hue_light/driver.lua); after a queue set() an
-- urgent state arms 0 (the 1 ms timer floor), anything else DEBOUNCE_MS 80,
-- one PUT in flight per rid (bridge/commands.lua); STOP_MODE "level",
-- STOP_GLIDE_MS 150; a hold's release puts its estimate into the cache and
-- to the proxy at once (finish). Rates are the defaults: click 3000 ms, hold
-- 5000 ms.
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
		-- 100 -> queue set, urgent: the 1 ms timer -> PUT at 101, no token.
		-- The report (101 + 0.6 x 40 + 50 = 175) is the ramp's target, held
		-- back until the ramp ends at 100 + 1800 = 1900 (D10).
		{ id = "hand-1-tap", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 150, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 100, button = 0, action = 2 } },
			service = { 40 },
			reports = { 50 },
			puts = {
				{ t = 101, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":100},"dynamics":{"duration":1800}}' },
			},
			expect = { changed = { { t = 1900, level = 100 } } },
		},

		-- 2. A tap, then a stop push on the other button 900 ms later.
		-- The tap as in case 1: ramp record from 40 to 100 over 1800 ms, started
		-- at 100 (the send). Press of the bottom button at 1000: not the same
		-- button (no double-tap window), a ramp runs -> stopped: on_ramp_stop ->
		-- stop_ramp: estimate 40 + 60 x 900 / 1800 = 70 -> HUE_SET brightness
		-- 70, rate STOP_GLIDE_MS 150, urgent; the proxy hears CHANGED 70 at
		-- once. Urgent -> PUT at 1001 (the tap's PUT was answered at 141).
		-- The click at 1100 is swallowed. Real-timing note: the stop leaves the
		-- controller 1 ms after the press, and the lamp then glides for 150 ms.
		{ id = "hand-2-tap-stop", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 150, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 100, button = 0, action = 2 },
				{ t = 1000, button = 1, action = 1 }, { t = 1100, button = 1, action = 2 } },
			service = { 40, 40 },
			reports = { 50, 50 },
			puts = {
				{ t = 101, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":100},"dynamics":{"duration":1800}}' },
				{ t = 1001, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":70},"dynamics":{"duration":150}}' },
			},
			expect = { changed = { { t = 1000, level = 70 } } },
		},

		-- 3. A hold of the top button on a light at 40 %, released at 2000.
		-- The hold timer fires at 400: on -> start_ramp from shown() = 40, up:
		-- hold_plan gives to 100, full 5000, duration 3000, step 2 per tick ->
		-- HUE_DIM up, duration 5000 -> dim_fields -> queue (whole-range start:
		-- urgent) -> PUT at 401. Ticks every 100 ms from 400: at 2000 (the tick
		-- due at 2000 runs before the release at the same instant) 16 ticks ->
		-- 72. Release -> finish: HUE_DIM stop, level 72 -> PUT at 2001, a bare
		-- dimming_delta stop (the level stays in the queue for a refused stop);
		-- the proxy hears the estimate 72 at once. The bridge reports 68 (2001
		-- + 24 + 300 = 2325), which corrects it.
		{ id = "hand-3-hold-light", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 150, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 2000, button = 0, action = 0 } },
			service = { 40, 40 },
			reports = { false, { 300, 68 } },
			puts = {
				{ t = 401, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 2001, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
			},
			expect = { changing = { { t = 400, level = 40, target = 100, rate = 3000 } }, changed = { { t = 2000, level = 72 }, { t = 2325, level = 68 } } },
		},

		-- 4. A hold of the bottom button on a zone light of 6 lamps at 50 %,
		-- released at 1500 (by the Button Link route).
		-- Hold at 400 -> HUE_DIM down, 5000 -> zone_lights:dim -> group_hold:
		-- 6 lit members <= PER_LIGHT_MAX -> per-light: light queue set() for
		-- lamp1..lamp6 in member order, each its own 1 ms timer (urgent), all due
		-- at 401 and fired in that order -> six transfers into Director's FIFO at
		-- once: lamp1 leaves at 401 (service 40), lamp2 at 441 (41), lamp3 at
		-- 482 (42), lamp4 at 524 (43), lamp5 at 567 (44), lamp6 at 611 (45). The
		-- last lamp starts 210 ms after the first. Release at 1500 -> one HUE_DIM
		-- stop -> group_hold:finish -> a stop to each lamp, due at 1501, then
		-- the FIFO again: 1501 (46), 1547 (47), 1594 (48), 1642 (49), 1691
		-- (50), 1741. The last lamp stops 240 ms after the first, and 241 ms
		-- after the release: it keeps dimming that long.
		{ id = "hand-4-hold-zone6", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 150, stop_mode = "level" },
			device = { kind = "zone", lamps = 6, level = 50, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "link",
			events = { { t = 0, button = 1, action = 1 }, { t = 1500, button = 1, action = 0 } },
			service = { 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51 },
			reports = { false, false, false, false, false, false, { 300, 45 }, { 300, 45 }, { 300, 44 }, { 300, 44 }, { 300, 43 }, { 300, 43 } },
			puts = {
				{ t = 401, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 441, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 482, q = "light", rid = "lamp3", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 524, q = "light", rid = "lamp4", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 567, q = "light", rid = "lamp5", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 611, q = "light", rid = "lamp6", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 1501, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1547, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1594, q = "light", rid = "lamp3", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1642, q = "light", rid = "lamp4", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1691, q = "light", rid = "lamp5", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1741, q = "light", rid = "lamp6", body = '{"dimming_delta":{"action":"stop"}}' },
			},
		},

		-- 5. A rapid reversal on a light at 40 %: hold top, release at 900, press
		-- bottom 50 ms later and hold it until 2200; the up's stop PUT takes
		-- 500 ms (a slow answer).
		-- Up start at 401 (answered 441). Release at 900 -> stop -> PUT at 901,
		-- in flight until 1401; finish put its estimate 50 into the cache at
		-- once. Bottom press at 950: no ramp record (a hold is none), another
		-- button -> plain; its hold timer fires at 1350: on -> start_ramp down
		-- from shown(), the cache's 50 (before #641 it was still the pre-hold
		-- 40, the stop neither reported nor assumed). HUE_DIM down -> set() at
		-- 1350, due 1351 -> flush finds the stop in flight and returns -> the
		-- stop's answer at 1401 flushes it: PUT at 1401, 51 ms after the hold
		-- began. Release at 2200 -> stop -> PUT at 2201.
		{ id = "hand-5-reversal", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 150, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 900, button = 0, action = 0 },
				{ t = 950, button = 1, action = 1 }, { t = 2200, button = 1, action = 0 } },
			service = { 40, 500, 40, 40 },
			reports = { false, false, false, false },
			puts = {
				{ t = 401, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 901, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 1401, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"down","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 2201, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
			},
			expect = { changing = { { t = 400, level = 40, target = 100, rate = 3000 }, { t = 1350, level = 50, target = 1, rate = 2450 } } },
		},

		-- 6. A tap stopped while its PUT is in flight: the stop waits for the
		-- answer (one PUT in flight per rid). Before #641 a stop 50 ms after the
		-- click merged into the waiting start; with the 1 ms timer for urgent
		-- states the start has left by then.
		-- Tap click at 100 -> HUE_SET 100 over 1800 -> PUT at 101 (service 40,
		-- answered 141). Bottom press at 120: the ramp record exists ->
		-- stop_ramp: estimate 40 + 60 x 20 / 1800 = 40.67 -> 41 -> HUE_SET 41
		-- over 150, urgent; the proxy hears CHANGED 41 at once -> set() at 120,
		-- due 121 -> flush finds the start in flight -> the answer at 141
		-- flushes it: PUT at 141.
		{ id = "hand-6-stop-behind-inflight", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 150, stop_mode = "level" },
			device = { kind = "light", lamps = 1, level = 40, on = true, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 100, button = 0, action = 2 },
				{ t = 120, button = 1, action = 1 }, { t = 220, button = 1, action = 2 } },
			service = { 40, 40 },
			reports = { 50, 50 },
			puts = {
				{ t = 101, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":100},"dynamics":{"duration":1800}}' },
				{ t = 141, q = "light", rid = "lamp1", body = '{"on":{"on":true},"dimming":{"brightness":41},"dynamics":{"duration":150}}' },
			},
			expect = { changed = { { t = 120, level = 41 } } },
		},

		-- 7. A hold from off on a zone light of 2 lamps, released at 2500.
		-- Hold at 400, off -> set_brightness(1, 0): HUE_SET on, brightness 1,
		-- rate 0 (not urgent: DEBOUNCE_MS 80) -> zone_lights:set -> the group
		-- queue (a token of its burst of 3) -> PUT at 480 on group1. dim_after_on at 1000:
		-- st.on is still false unless the report came: it did (480 + 24 + 50 =
		-- 554, both lamps on at 1) -> start_ramp up from 1 -> HUE_DIM up 5000
		-- -> group_hold: both lamps lit (the bridge's models follow the
		-- report) -> per-light starts (urgent) at 1001 and 1041. Release at
		-- 2500 -> stops at 2501 and 2541.
		{ id = "hand-7-zone2-hold-from-off", variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 150, stop_mode = "level" },
			device = { kind = "zone", lamps = 2, level = 30, on = false, click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
			route = "proxy",
			events = { { t = 0, button = 0, action = 1 }, { t = 2500, button = 0, action = 0 } },
			service = { 40, 40, 40, 40, 40 },
			reports = { 50, false, false, false, false },
			puts = {
				{ t = 480, q = "group", rid = "group1", body = '{"on":{"on":true},"dimming":{"brightness":1}}' },
				{ t = 1001, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 1041, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' },
				{ t = 2501, q = "light", rid = "lamp1", body = '{"dimming_delta":{"action":"stop"}}' },
				{ t = 2541, q = "light", rid = "lamp2", body = '{"dimming_delta":{"action":"stop"}}' },
			},
		},
	},
}
