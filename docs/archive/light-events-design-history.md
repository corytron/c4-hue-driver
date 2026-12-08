# light-events-design: history

Sections moved out of [`light-events-design.md`](../light-events-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 2. Findings

Each claim is marked [verified: where] or [assumed]. "LV2" is
`~/c4-tools/reference/docs-driverworks-proxyprotocol-lightv2/source/includes/`;
"KP" is `~/c4-tools/reference/docs-driverworks-proxyprotocol-keypad/source/includes/`;
"PP" is `~/c4-tools/reference/docs-driverworks-proxyprotocol/source/includes/`;
"API" is `~/c4-tools/reference/docs-driverworks-api/source/includes/`.
Nothing here quotes those pages; they are paraphrased.

### 2.1 Button events: what makes them fire

| # | Finding | Evidence |
|---|---|---|
| F1 | `has_button_events` is a Composer capability. True puts the driver's button events into programming. It defaults to false and is not dynamic. | [verified: LV2 `5_light_v2_capabilities/_26-HASBUTTONEVENTS.md`] |
| F2 | `multi_click` defaults to true and is not dynamic. False removes press, release, single, double and triple click programming from Composer. It exists from OS 3.4.2. | [verified: LV2 `5_light_v2_capabilities/_28.5-multiclick.md`; PP `3_whats_new/_7-WHATSNEWIN342.md`] |
| F3 | The light_v2 keypad events are numbered 5001 + action + 5 × button. The actions are 0 release, 1 push, 2 single, 3 double, 4 triple. The buttons are 0 top, 1 bottom, 2 toggle. So Top is 5001 to 5005, Bottom 5006 to 5010, Toggle 5011 to 5015. The proxy provides and manages these events. | [verified: LV2 `25_light_v2_events/_0-HEADER.md`] |
| F4 | The `BUTTON_ACTION` notification tells the proxy a button changed state. Its action values are 0 release, 1 push, 2 single tap, 3 double tap, 4 triple tap: the same numbers as the events in F3. After a push the proxy expects a release; without one, later pushes fail. The page prints the parameter name as `ACTIO` (a typo; the drivers send `ACTION`, and the proxy-route echo works with it). | [verified: LV2 `35_Light_v2_protocol_notifications.5_Light_v2_protocol_notifications/_1-BUTTONACTION.md`; echo in `src/common/device.lua:800-807`] |
| F5 | The `BUTTON_ACTION` command (proxy route) uses 0 for a release after a hold, 1 for a press and 2 for a release as a click. The driver must echo each one with the same values. Without the echo of a press, the proxy invents a second press when it sees the click. | [verified: LV2 `10_light_v2_commands/_1-BUTTONACTION.md`] |
| F6 | The `CLICK_COUNT` notification (`BUTTON_ID`, `COUNT`) tells the light_v2 proxy that a button was clicked several times. The keypad proxy's notification of the same name is what it uses to fire its single, double and triple click events. | [verified: LV2 `35_…/_3-CLICKCOUNT.md`; KP `61_keypad_protocol_notifications/_2-CLICKCOUNT.md`] |
| F7 | Snap One's public keypad template reports each tap of a multi-tap as a push and a click notification, then one `CLICK_COUNT` with the number of taps, also for a single tap. Its light_v2 template sends neither echo nor `CLICK_COUNT` and handles no `SET_ALL_LED`. | [verified: GitHub `snap-one/drivers-template-code-public`, `c4hooks/c4hook_keypad.lua` (`ClickTimerExpired`) and `c4hooks/c4hook_light_v2.lua`, read 2026-11-09; nothing copied] |
| F8 | Which notification the light_v2 proxy fires Single, Double and Triple from is not documented: `CLICK_COUNT` (F6, F7) or `BUTTON_ACTION` 2, 3 and 4 (F4). Whether a `BUTTON_ACTION` 2 (the click echo) already fires Single Tap is not documented either. | [assumed: settled by house check P3, D7] |
| F9 | The keypad link page lists only push, click and release over a Button Link, and nothing goes back over the link for them. It says newer devices have double and triple click calls that older drivers never adopted, without naming them. | [verified: KP `62_keypad_button_link_bindings/_1-KEYPADBUTTONLINKBINDINGS.md`] |
| F10 | On the house, keypads reach the light through Button Link connections the driver declares itself (ids 200 to 202), as `DO_PUSH`, `DO_RELEASE` and `DO_CLICK`. The proxy never sees those presses. Today the driver notifies nothing for them, so the proxy has nothing to fire events from. | [verified: hardware 2026-10-22, `docs/keypad-design.md` "Hardware findings"; `src/common/device.lua:809-827`] |
| F11 | `C4:SendToProxy` sends a NOTIFY when the binding id is 1000 or more, so `notify()` on 5001 sends notifications. | [verified: API `25_proxy/_6-SendToProxy.md`; `src/common/device.lua:228-236`] |
| F12 | A driver can listen to another device's events with `C4:RegisterDeviceEvent(deviceId, eventId)` and the `OnDeviceEvent(firingDeviceId, eventId)` callback (OS 2.9.0). This lets a dev build see which of F3's events fire. That it works on a proxy's events is [assumed]. | [verified: API `7_event/_5-RegisterDeviceEvent.md`, `7_event/_4.1-OnDeviceEvent.md`] |
| F13 | The light_v2 What's New pages list no change to button events or LEDs after 3.3.2, including 3.4.2 and 4.2.1. | [verified: LV2 `3_whats_new/`, grep for button, LED, click] |
| F14 | Composer's help: double and triple tap events fire for taps about half a second apart, and Press and Release fire during them too. | [verified: C4-LIGHTING, as cited in `docs/tap-stop-research-c4.md` §1.3, §1.4] |
| F15 | The dev loop's `Proxy Command` sends any light_v2 command to a light, zone light or scene device's proxy, as programming would. So `BUTTON_ACTION` and `SET_ALL_LED` can be sent without anyone's hands. | [verified: `src/hue_bridge/bridge/devtools.lua:424-479`] |

### 2.2 The shipped button machine (1.4)

- One machine in `src/common/device.lua` serves both drivers and both
  routes. A press is judged when it arrives, by `judge()`
  (`src/common/device.lua:680`). Within `DOUBLE_TAP_MS` = 600 ms of the
  previous press on the same button it is `multi`, and its click is
  swallowed. Outside the window, while a ramp runs, it stops the ramp, and
  its click is swallowed [verified: `src/common/device.lua:102`, `:680-693`;
  `docs/tap-stop-design.md` D4, D5].
- A press still down after `HOLD_AFTER_MS` = 400 ms becomes a hold. A hold
  clears the button's window [verified: `src/common/device.lua:92`, `:696-706`].
- After a hold's release, a click on that button within `CLICK_GUARD_MS` =
  1000 ms is ignored (some keypads send one) [verified: `:94`, `:741-745`].
- Because 400 < 600, every press has become either a tap or a hold by the
  time its window ends [verified: the constants above].
- The proxy route echoes every action before the machine runs, a swallowed
  one too [verified: `src/common/device.lua:800-807`].

### 2.3 LEDs today

- Per-button on and off colours are persisted under
  `button_<n>_on_color` and `button_<n>_off_color` (`n` = 0, 1, 2), with
  Control4's defaults when unset [verified: `src/common/device.lua:79-83`,
  `:183`, `:462-468`].
- `SET_BUTTON_COLOR` stores one button's colours, then sends `BUTTON_COLORS`
  on that button's link and `BUTTON_INFO` to the proxy [verified:
  `:836-856`].
- The LEDs follow `dev.is_on()`: `MATCH_LED_STATE` on each link and
  `BUTTON_INFO` per button, resent when the on state changes or a keypad is
  bound [verified: `:470-512`].
- There is no `SET_ALL_LED` handler [verified: grep of `src/`]. The command
  takes one parameter, `COLOR`, a 6-digit hex RGB string, and returns
  nothing [verified: LV2 `10_light_v2_commands/_13-SET_ALL_LED.md`].
- On a Hue Scene device the LED colours are handled by the same code, and
  On State Follows decides only what "on" means
  (`docs/scene-led-design.md`).

### 2.4 Level reports today

- Light device: every `HUE_STATE` that changes the cached level becomes one
  `LIGHT_BRIGHTNESS_CHANGED`, with nothing in between [verified:
  `src/hue_light/driver.lua:802-827`, `:298-306`].
- The bridge sends at most about two event containers a second [verified:
  `docs/design.md`, issue #65 line: 10 containers in about 7 s].
- A zone or room light gets the grouped_light's level in the same
  `HUE_STATE` path [verified: `src/hue_bridge/bridge/zone_lights.lua:528-609`].
- `HUE_STATE` carries `reason`: `event` for stream changes, `hello`,
  `resync` or `import` for full states [verified:
  `src/hue_bridge/bridge/owner.lua:503`, `:911`, `:1218`;
  `src/hue_bridge/bridge/lights.lua:1145`, `:1232`].
- The Hue Scene device throttles its level reports
  [verified: `src/hue_scene/driver.lua:36-38`, `:401-434`]:
  - with no window open, a report goes out at once and opens a window of
    `LEVEL_REPORT_MS` = 1000 ms;
  - a report inside the window only marks it;
  - at the window's end, the level now goes out if it differs from the last
    one sent, and a new window opens.
- In the scene, on/off edges and reports that settle a pending command go
  out directly [verified: `src/hue_scene/driver.lua:1371-1403`].
- During a Control4 ramp (tap-stop D10), the light holds the bridge's
  reports back, out of the cache and away from the proxy. It releases them
  as the ramp's one CHANGED at its end. A report the ramp cannot explain
  ends the ramp and goes through [verified: `src/hue_light/driver.lua:464-524`].
- The light sends `LIGHT_BRIGHTNESS_CHANGING` at two sites (`:626`
  `set_brightness`, `:1321` the hold's `start_ramp`) and
  `LIGHT_BRIGHTNESS_CHANGED` at three (`:303` `report_brightness`, `:638`
  and `:1332`, the unsent-command paths) [verified: grep].

## 7. Implementation split

Parts with disjoint files, buildable in parallel. Others are editing the
rest of the checkout at the same time. No agent runs git. Conventions: Lua
5.1, tabs, `.luacheckrc`, busted with the fake C4 runtime
(`tests/helpers/fake_c4.lua`: `c4.advance`, `c4.fire_timers`,
`c4:GetTime`), comments citing `#432 D<n>` or `#433 D<n>` and marking
DriverWorks claims [verified: …] or [assumed]. Every brief tells its agent
to read `docs/c4-lighting-guidelines.md`, the light_v2 best practice
(`~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`,
`_51-LIGHTV2EXTRAS.md`), and the protocol pages of §2. Done means:
`luacheck src tests tools`, `busted tests` and `python3 tools/lua_limits.py`
pass (except what §7's notes say another part fixes).

| Part | Files it owns | What |
|---|---|---|
| A | `src/common/device.lua`, `tests/spec/device_spec.lua`, `tests/spec/scene_driver_spec.lua` (only expectations its change breaks), `tests/fixtures/ledger.lua` | §3.1, §6.3, D11. Ledger: add `{ proxy_command = "SET_ALL_LED", driver = "hue_light" }` to row L9, and an `auto` path "the light's own button events" proved by the device_spec test "a double tap sends CLICK_COUNT 2 once, and the second tap still changes nothing", and an `auto` path "Hue-side level reports throttled" proved by the light_driver_spec test "Hue-side level reports reach the proxy at most once a second, the last one exact" (Part C writes it under exactly that title) |
| B | `src/hue_light/light/throttle.lua` (new), `tests/spec/light_throttle_spec.lua` (new) | §6.4 |
| C | `src/hue_light/driver.lua`, `tests/spec/light_driver_spec.lua` | §6.5, against §6.4's interface. Also: the test "a click on binding 200 turns on to the preset, on 201 off, with no proxy echo" (around line 2482) becomes "… with the link notifies". It expects `BUTTON_ACTION {0,1}`, `{0,2}` per Part A, so it fails until Part A lands |
| D | `src/hue_bridge/bridge/devtools.lua`, `tests/spec/devtools_events_spec.lua` (new; stubs `C4.RegisterDeviceEvent` in the spec) | §6.6 |
| E | `src/hue_light/www/documentation.html`, `src/hue_scene/www/documentation.html`, `docs/keypad-design.md` (a new section "The light's own button events and Set All LEDs (#432)" at the end, with "Current (…)" notes where earlier text says the light notifies nothing for link presses) | The manuals: the 15 events, when they fire (D3), the keypad's own events beside them and the loop warning (D9), Set All LEDs (D11), and the once-a-second Hue-side reports (D12) |

**Coordinator** (integration; not given to agents):

- `src/hue_light/driver.xml`, `src/hue_scene/driver.xml` (§6.1), done first
  so specs read them;
- `tests/spec/drivers_spec.lua` if a test pins the capability list;
- `CHANGELOG.md`, `docs/c4-lighting-guidelines.md` (L7, L46, L52 and §5
  D14, D15);
- `docs/composer-checklist.md` (paste §8.2), `docs/status.md`,
  `docs/README.md` (index this file);
- `tools/check.sh`, `tools/build.sh`, commits.

**Shared with siblings.**

- `src/common/device.lua`: turn-on edits the `SETTINGS` maxima there.
- `src/hue_light/driver.lua` and `tests/spec/light_driver_spec.lua`:
  turn-on and load groups edit the turn-on path and add commands there.
- `src/hue_light/www/documentation.html`: turn-on edits it as well.
- The edits are textually apart. The coordinator either runs these parts
  one after the other on the same file, or gives a file's work for both
  contracts to one agent. Any CHANGING a sibling adds must use §6.5's
  `changing()`.

## 9. Reboot and changelog

**Reboot: yes**, for D2 only (`has_button_events` and `multi_click` in
`hue_light.c4z` and `hue_scene.c4z`). Composer asks "Restart Director?";
Yes does not load them; the owner reboots the controller from System
Manager. This rides the same reboot as the other 1.5 capability changes.
`SET_ALL_LED`, the link notifications and the throttle are Lua and work at
once on install.

`CHANGELOG.md`, under `## Unreleased`, `### Changed`:

```markdown
- Hue Light and Hue Scene devices now fire their own button events in
  Programming, as a Control4 dimmer does: Press, Release, Single Tap,
  Double Tap and Triple Tap on the Top, Bottom and Toggle buttons, for
  presses from keypads bound to their Button Links. The keypad's own button
  events still fire on the keypad; program one or the other for a press.
  The events appear after the controller is rebooted from System Manager
  following the update (#432).
- The light's Set All LEDs command now sets every button's LED colour, lit
  and unlit, on Hue Light and Hue Scene devices, and the colours are kept
  (#432).
- A level change made in the Hue app, on a Hue dimmer switch or by a Hue
  automation now reaches Control4 at most once a second while it moves, and
  ends on the exact level, so programming on Brightness Changed fires less
  often. Turning a light on or off in Hue still shows at once (#433).
```

## 10. Open questions for the owner

Coordinator, 2026-11-09: as recommended, colour reports are not throttled in 1.5 (the owner's standing approval; revisit if the house shows colour floods).

Everything else is settled above, or by house step 100's rule (D7).

1. **Throttle colour reports too?** Row L7 and #433 are about levels
   (D16). A colour drag in the Hue app reaches Control4 at the bridge's pace
   of up to about two a second, and each one fires Color Changed.
   Recommended: not now. Revisit only if colour programming fires too
   often in practice.
