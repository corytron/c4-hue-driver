# Keypad latency: a GPU Monte Carlo of press-to-lamp delay and stop drift (#641)

Owner report, 2026-12-13: on a 2-button keypad linked to a Hue Light or a zone light,
- a press sometimes responds late, most of all when quickly raising and then lowering;
- after a tap that stops a ramp (going up or down), the lamps keep dimming a little.

The goal is keypad dimming as tight as a Control4 dimmer. The light moves when the button says, and it stops where it was when the stop was pressed. The owner asked for "as much Monte Carlo testing on the GPU as possible" (2026-12-13).

This contract is what the two pieces build against:
- the GPU sim (`~/projects/gpu-toolkit/gpu_toolkit/keypadsim.py`);
- the Lua replay (`tests/helpers/keypad_replay.lua`, `tests/gpu/keypad_replay.lua`, `tests/spec/gpu_keypad_spec.lua`).

The pattern is that of `docs/gpu-checks-design.md`. The torch port runs millions of trials and exports a fixture (`tests/fixtures/gpu/keypad.lua`). A busted spec replays that fixture against the real Lua in CI, which stays CPU-only. Section §4 of that document applies: every later change to the code this sim ports updates the port and the fixture in the same PR.

## 1. What is ported (the keypad path, as of `origin/main` 30e0476)

Every constant below is the code's value. The port takes each of them as a knob with that default, so the variants of §5 can change them.

**Keypad machine** (`src/common/device.lua`):

| Constant | Value |
|---|---|
| `HOLD_AFTER_MS` | 400 |
| `DIM_AFTER_ON_MS` | 600 |
| `CLICK_GUARD_MS` | 1000 |
| `DOUBLE_TAP_MS` | 600 |

- **Push during a ramp:** while a tap ramp runs (`dev.ramp_active`), a push stops it, on any button and outside the double-tap window, and its click is swallowed (#421 D5).
- **Double-tap window:** a press on the same button within `DOUBLE_TAP_MS` of the previous press starts nothing and stops nothing. Held past `HOLD_AFTER_MS`, it still becomes a hold.
- **Click guard:** a click on the same button within `CLICK_GUARD_MS` after a hold's release is ignored.
- **Taps act on the click** (the release), through `dev.on_click`:
  - top, while on, goes to the on preset (`turnon.while_on`); from off, to the turn-on level;
  - bottom goes off;
  - in both cases over `click rate × distance / 100`.
- **A hold starts at `HOLD_AFTER_MS`** (`dev.on_hold`):
  - on: `start_ramp` from `shown()`;
  - off: a 1 % turn-on first, then the dim up after `DIM_AFTER_ON_MS`;
  - down from off does nothing.

**Light driver** (`src/hue_light/driver.lua`):
- **Tap:** `set_brightness(target, rate × distance / 100, urgent, tap)` sends one `HUE_SET` with `brightness`, `rate` and `urgent = "true"`. `begin_ramp` keeps the ramp record, and `ramp_estimate` is linear from the moment of the send.
- **Tap stop** (`stop_ramp`, `STOP_MODE = "level"`): `HUE_SET brightness = max(1, estimate)`, `rate = STOP_GLIDE_MS` (1000), urgent. The cache and the proxy take the estimate at once.
- **Hold** (`start_ramp`, `load_group.hold_plan`): `HUE_DIM direction up|down, duration = full`, where `full` = the hold rate, capped at `HOLD_MAX_MS`. The tile estimate moves at `100 %` per rate and ticks every `HOLD_TICK_MS` = 100.
- **Release** (`finish`): `HUE_DIM stop, level = round(estimate)`, then a fallback of `FALLBACK_MS` = 1000 that assumes the estimate when the bridge has not reported.
- **Default rates:**

  | Rate | Default |
  |---|---|
  | Click Rate Up and Down | 3000 ms |
  | Hold Rate Up and Down | 5000 ms |

  These are the whole range, per `docs/tap-stop-design.md` D3.

**Bridge** (`src/hue_bridge/driver.lua` `HUE_SET`/`HUE_DIM`, `bridge/commands.lua`, `bridge/zone_lights.lua` `dim`, `bridge/group_hold.lua`):

- **Single light:** `HUE_SET` goes through `load_groups.set_fields`, then `queue:set`. `HUE_DIM` goes through `load_groups.dim_fields`, then `queue:set`.
- **Queue** (`commands`):
  - a `DEBOUNCE_MS` = 80 debounce after every `set`, urgent included;
  - one PUT in flight per rid;
  - urgent states take no token;
  - a stop merged onto an unsent start becomes an absolute level (#421 D13).

  The PUT body is `commands.body`.
- **Zone light:**
  - `HUE_SET` goes to the grouped_light queue as one request (`rate_per_sec` 1, `burst` 3; urgent passes).
  - `HUE_DIM` goes through `zone_lights:dim`, then `group_hold:dim`. With 1 to `PER_LIGHT_MAX` = 10 lit lamps it is per-light: one light-queue start per lit lamp in member order, then a stop to each. With more lamps it is stepped, one group step per `STEP_MS` = 1000. Up from all-off takes every member.

## 2. Pipeline model (what the Lua does not contain)

Each stage is a distribution. Its parameters are knobs, and the defaults are below. Each value is marked as verified (with its source) or assumed.

| Stage | Model and default | Status |
|---|---|---|
| K: the keypad event reaches the light driver | uniform 20 to 120 ms | [assumed]. The reference dimmer of §4 gets the same K, so K never counts against Hue. |
| Light driver to bridge driver (`SendToDevice`) | 0 to 3 ms | [assumed] |
| Bridge Lua busy (event processing, other drivers) | 0 ms with p = 0.85; else uniform 5 to 120 ms, delaying the command's arrival at the queue | [assumed] |
| Director's per-host transfer queue | strict FIFO, one transfer at a time to the bridge's host, for PUTs of every queue alike | [verified: `docs/design.md` "C4:url transfer scheduling"] |
| Other transfers to the bridge host | Poisson, one per 20 s, each holding the host 150 to 700 ms (resync GETs, audits) | [assumed] |
| PUT service time (request out to answer back) | lognormal, median 40 ms, p95 90 ms; 2 % uniform 150 to 400 ms | [verified for GETs: 27 and 38 ms, `docs/design.md`; assumed for PUTs and the tail] |
| Bridge applies the PUT | at 60 % of the service time | [assumed] |
| Zigbee to the lamp | per lamp, uniform 20 to 80 ms after the bridge applies it | [assumed] |
| Lamp: absolute `brightness` with `dynamics.duration` D | linear from the lamp's current level to the target over D; replaces any running transition | [verified: Z1, D9; Hue runs "slightly behind linear" (D9 instant), knob `fade_lag_ms`, default 0] |
| Lamp: `dimming_delta up/down` 100 over D | linear at 100/D % per ms toward 100, or toward 1 down (never off); replaces any transition | [verified: E1 on a light; floor at 1 assumed, L4] |
| Lamp: `dimming_delta stop` | freezes the lamp where it is | [verified: L2, E10] |
| Bridge report back (`HUE_STATE`) after an absolute PUT | the target, 50 ms after the bridge applies it | [verified: L1] |
| Bridge report after a `dimming_delta` stop | the lamp's actual level 300 to 800 ms after the stop applies, p = 0.7; else none, and the light's fallback assumes its estimate | [assumed] |

A zone's lamps are separate rids in the light queue, but they share Director's host queue (the FIFO row above).

## 3. Press scripts (the user model)

One trial = one script on one device. Device mix:
- 50 % a single light;
- 50 % a zone of N lit lamps, N uniform 2 to 10 (the owner's Upstairs Hallway has 6).

Each lamp starts at the same level, uniform 5 to 95 % (all on), or 10 % of the time all off.

Rates:
- 60 % the defaults;
- otherwise click rates uniform 500 to 4000 ms and hold rates 2000 to 8000 ms.

A script is 2 to 12 actions, each followed by a gap. The actions:

| Action | Share |
|---|---|
| tap top | 15 % |
| tap bottom | 10 % |
| tap, then a stop push on any button 150 to 3000 ms later (a press and a click 60 to 200 ms apart) | 25 % |
| hold top or bottom, 300 to 4000 ms | 25 % |
| a rapid reversal: hold one button 300 to 1500 ms, then the other within 50 to 600 ms of the release, held 300 to 1500 ms | 20 % |
| a quick repeat of the same button within 100 to 700 ms | 5 % |

The gaps between actions are uniform 50 to 2500 ms.

A tap is a press, then a click 60 to 200 ms later; a hold is a press, then a release. Times are the physical button times. Each event reaches the light driver after its own draw of K.

## 4. Metrics (per press, and per trial)

**The reference dimmer.** It is an ideal Control4 dimmer that gets the same keypad events at the same arrival times and runs the same machine (§1 constants, same rates). It moves its level at once, with no network. A hold moves at 100 % per hold rate from the arrival of `HOLD_AFTER_MS`, and a tap at 100 % per click rate toward its target. A stop freezes it at the moment the stop event arrives. Its trajectory is what "as tight as an APD" means.

For each trial the sim records:
- **lag:** for each action that moves the reference, the time from the event's arrival at the light driver to the first motion of each lamp in the reference's direction. For a zone, the sim records the first and the last lamp (`lag_first`, `lag_last`).
- **stop_err:** after each stop (tap stop or hold release), each lamp's settled level minus the reference's level at the stop. Its sign is in the direction of motion, so positive means overshoot.
- **drift_ms** and **drift_pct:** how long and how far each lamp keeps moving after the reference froze. This is the owner's "additional dimming after I click stop".
- **dead:** an event that moves the reference and moves no lamp within 1500 ms.
- **spread:** for a zone, the largest difference between its lamps' levels, minus the difference they started with, at any instant of a hold.
- **end_err:** the final lamp level minus the reference's final level when the script ends and everything has settled.

Reports give p50, p95 and p99 of each metric, overall and by device kind, action kind and N. They also list the 20 worst trials, decoded from the trial id: the script, the latency draws and the timeline.

## 5. Variants (one knob set each; the sim runs all of them on the same seeds)

| Id | Change |
|---|---|
| V0 | The code as it is. |
| V1 | An urgent state (hold start or stop, tap start or stop) flushes at once: no `DEBOUNCE_MS`. |
| V2 | V1 with `STOP_GLIDE_MS` 1000 replaced by each of 0, 150 and 300 ms. |
| V3 | V1, and the tap stop is `dimming_delta stop` (`STOP_MODE = "stop"`), followed after its answer by the absolute estimate with rate 0, writing the bridge's cache. Measure the step that write causes. |
| V4 | V1 with the stop's level compensated for the pipeline: the estimate is taken at `t_press − C`, where C is the expected delay from the driver to the lamp (knob, default the model's median). This is the level the lamp showed when the owner pressed. Glide 150 ms. |
| V5 | V4, and a zone hold's per-light starts and stops sent with no gap between lamps: one transfer each still, but queued before the first answer. Model note: Director's FIFO still serializes them. This measures only the queue's own share. |
| V6 | Director lanes: commands spread over 2 or 4 host aliases (`docs/design.md`: zero-padded octets get their own queue). Evaluation only; it needs the owner's decision before any code. |

The sim also searches the space: grids over the debounce, stop glide, compensation C and lane count, scored by p95 of |stop_err|, drift_pct and lag_last. The best few go in the report.

## 6. Shared case format (export and replay)

The sim exports up to 300 cases. They are chosen to cover every action kind × {light, zone of 2, 6 and 10 lamps} × every variant knob that changes Lua behaviour (debounce, stop glide, stop mode). The rest are the worst trials of V0. File `tests/fixtures/gpu/keypad.lua`:

```lua
-- luacheck: no max line length (one case per line)
return {
  _toolkit_version = "<gpu-toolkit git short sha>",
  _lua = "<c4-hue-driver git short sha the port follows>",
  cases = {
    { id = 17, variant = "V0", knobs = { debounce_ms = 80, stop_glide_ms = 1000, stop_mode = "level" },
      device = { kind = "light"|"zone", lamps = 6, level = 40, on = true,
                 click_up = 3000, click_down = 3000, hold_up = 5000, hold_down = 5000 },
      events = { { t = 0, button = 0, action = 1 }, { t = 812, button = 0, action = 0 }, ... },
      service = { 41, 38, 52, ... },   -- PUT service times in ms, consumed in the order PUTs leave Director's FIFO
      reports = { ... },                -- per PUT: the bridge's report delay after it applies, or false for none (dimming_delta stop rows)
      puts = { { t = 492, q = "light"|"group", rid = "lamp3", body = '{"dimming_delta":{"action":"up","brightness_delta":100},"dynamics":{"duration":5000}}' }, ... },
    },
  },
}
```

- `events[].t` is the arrival time at the light driver (K already applied). `action`: 1 is a press, 2 a click (a release after a tap), 0 a release after a hold. The machine itself decides click versus hold, so the replay sends the events as `BUTTON_ACTION` on binding 5001, or as `DO_PUSH`/`DO_RELEASE` on the Button Link (200 top, 201 bottom). The sim says which per case (`route = "proxy"|"link"`).
- Bridge-busy delays and other host traffic are folded into `service` and into `t` of the events. The replay has no randomness of its own.
- `puts` is the expected sequence of PUTs as they leave Director's FIFO: time, queue, rid, and the body exactly as `commands.body` encodes it (`C4:JsonEncode` order: the replay compares decoded tables, not text).
- Lamp rids are `lamp1` … `lampN`, and the zone's grouped_light is `group1`.

**Replay** (`tests/helpers/keypad_replay.lua`, `M.replay(case) -> { puts = {...}, levels = {...} }`):
- It loads the real Hue Light driver under `tests/helpers/fake_c4.lua`, configured as a light or a zone light (kind "group"), at the case's level and rates.
- It builds the real bridge pieces as `tests/spec/zone_light_roundtrip_spec.lua` does: `bridge.commands` light and group queues, `bridge.group_hold`, and `bridge.zone_lights:dim`, or for a single light the mapping in `src/hue_bridge/driver.lua` `HUE_SET`/`HUE_DIM`.
- It runs both on one virtual clock.
- Director's FIFO is emulated: one transfer at a time, each answered after its `service` entry.
- Each PUT's bridge report goes back as `HUE_STATE` after its `reports` entry: the absolute target, or for a stop the lamp level the case carries in `reports` (`{ ms, level }`).

The spec (`tests/spec/gpu_keypad_spec.lua`) asserts that every case's replayed `puts` equal the fixture's, with times within ±1 ms. A CLI wrapper (`tests/gpu/keypad_replay.lua`, fuzzgen framing as `tests/gpu/sessionsim_replay.lua`) lets the sim replay sampled trials against the real Lua during `--check`, as sessionsim does.

Variant knobs reach the Lua by patching the loaded source in the replay (`debounce_ms` sets `commands.DEBOUNCE_MS`; `stop_glide_ms` and `stop_mode` substitute the two `local` lines of `src/hue_light/driver.lua` in the chunk before it is loaded). The spec runs only V0 cases until a fix lands. Then the fixture's V0 becomes the fixed code, and the old behaviour stays reachable as `--bug` knobs, as sessionsim's are.

## 7. Control4 guidelines

The fix (§8) brings the keypad closer to what a Control4 dimmer does, and changes no guideline item's status:
- **L12 (brightness stop), `docs/tap-stop-design.md` D5, D7:** a ramp still stops where it is, at the estimate. The glide that softens the stop is now 150 ms instead of 1 s (D9 as amended), so the lamps settle about when a dimmer would.
- **Holds and the light_v2 best practices on ramps:** a hold still dims at the hold rate and stops at the release. The release's level is now known at once, as a dimmer's is, so the next press acts from where the lamps are.
- **Departure:** none new. Zone holds still send one request per lamp through Director's one-at-a-time queue to the bridge. The last lamp of a large zone follows the first by up to a quarter second at p95; the options are in the issue.

## 8. Results (2026-12-14, gpu-toolkit `results/keypadsim.md`)

The setup: 2 million trials per variant, all on the same seeds. OLD is the code before #641, and V0 is the code after it. `--check` gives 6000/6000 equal to the real Lua, and the fixture's 300 cases are equal too.

| p95 | OLD | V0 (#641) | V0 + 4 Director lanes |
|---|---|---|---|
| \|stop error\| | 17.5 % | 14.5 % | 10.0 % |
| lamps still moving after a stop (%) | 13.3 % | 11.4 % | 6.6 % |
| … for how long | 1183 ms | 608 ms | 292 ms |
| lag to the first lamp (p50) | 267 ms (154) | 196 ms (80) | 168 ms (73) |
| lag to the last lamp | 558 ms | 489 ms | 250 ms |
| dead presses | 1.95 % | 0.75 % | 0.70 % |

On a single light the p95 stop error is 4.1 % and the lamp stops moving within 278 ms.

Each fix's share of the gain:
- **No debounce for keypad starts and stops:** all of the lag gain, 93 % of the dead presses, 42 % of the stop error.
- **The release's estimate taken at once:** 85 % of the stop error, including all of the stops more than 10 % off.
- **The 150 ms glide:** 92 % of the motion after a stop.

**What remains:**
- **The p95 tail is the zones.** Each lamp's request waits its turn in Director's per-host queue. The p95 stop error is 16.0 % on a zone and 4.1 % on a single light. Spreading the requests over host aliases (V6) halves the tail, but it needs the owner's decision.
- **One rare branch:** a hold down within the double-tap window of a tap to off. The light still believes the lamp is on while Hue has turned it off, so the hold moves nothing and the release writes "on". This rests on the model's assumption that Hue ignores a dim of a lamp that is off; it needs a house check before any code.
