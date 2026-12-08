# keypad-design: history

Sections moved out of [`keypad-design.md`](../keypad-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## Hardware findings (2026-10-22, builds 144 and 146 installed)

The proxy creates only the "Brightness Stop" and "Color Stop" Button Links
from the capabilities (current, 2026-11-08, #421 D7: the light's
`SET_BRIGHTNESS_STOP` now stops a running ramp at Hue; that the Brightness
Stop link sends it is **[assumed]** until the house check of the contract's
section 7); the Top, Bottom and Toggle Button Links are
connections the **protocol driver declares itself** (ids 200, 201, 202,
class BUTTON_LINK, provider side, shown under the light's Control Outputs
in Composer), and a bound keypad button delivers `DO_PUSH`, `DO_RELEASE`
and `DO_CLICK` on that binding id rather than `BUTTON_ACTION` [verified:
public light_v2 drivers on GitHub; the SDK's jumpstart template calls the
base id "ButtonLinkBindingIDBase"]. Both drivers now declare the three
connections and route the binding commands into the same button logic;
`BUTTON_ACTION` on the proxy binding stays as the proxy's own route.
Current (2026-11-10, #432 F10, D4): until 1.5 the driver notified the
proxy of nothing for these link presses, so the proxy had nothing to fire
the light's own button events from. The link handlers now notify
`BUTTON_ACTION` by the rule in "The light's own button events and Set All
LEDs (#432)" at the end; `BUTTON_ACTION` from the proxy is echoed as
before.

Install behaviour seen on the house (build 141 → 144 → 146):

- 144 changed the light's **capabilities** (`click_rates`, `hold_rates`,
  `supports_default_on`): Composer asked "Restart Director?" for
  `hue_light.c4z`. After the restart the bridge ran 144, but the existing
  light device still reported 141 and read "Not bound to a Hue Bridge"
  although Composer showed it bound; a right-click Update Driver ("Versions
  are equal", overwrite) did not change it. A device re-created under 144
  reported a blank Driver Version until a second per-device overwrite
  brought it to 144. (Explained since: "Restart Director?" does not restart
  Director; see "Install findings" below.)
- 146 added the three Button Link **connections**: no restart prompt; the
  existing device showed Top, Bottom and Toggle Button Link under Control
  Outputs at once and read 146. **Existing devices pick up new connections
  on an ordinary "Add or Update Driver or Agent…"; nothing has to be
  re-created.**
- The links are outputs of the light (provider side); a keypad button's
  output is bound to them in Connections by hand.

Open: the light reading "Not bound" while bound after a Director restart
suggests the binding is not yet visible to `GetBoundProviderDevice` at late
init after a restart, and the light never looks again until a binding
event. Fixed (branch `binding-recheck`, merged; in every build since):
when unbound at late init, the
light and scene drivers look again at 5, 15, 30 and 60 s, greet the bridge
as soon as the binding is visible, and stop on a binding event, on destroy,
or after the last check.

Tested on the house with build 150 (2026-10-22 19:12–19:23): Composer has
no Director restart command and System Manager runs elevated, out of the
Windows session's reach, so the owner rebooted the controller by hand from
System Manager. Composer lost Director at 19:12:58 and was idle again at
19:20:35; the bridge's event feed was back at 19:19:28. The light read
"Right Bedside Light (Hue color lamp)", Online, version 150 at all 19 reads
between 19:21:03 and 19:22:33 and never "Not bound". Whether the re-check
ran or the binding was visible at late init cannot be told from Composer
(its Lua pane does not replay startup lines). Note the original failure
followed a Director restart forced by a driver update, not a reboot; the
outcome after a reboot is verified, the re-check path itself is not.

## Verification

Specs in `tests/spec/light_driver_spec.lua` and `scene_driver_spec.lua`
(tap, preset, hold and release, echo notifications, persisted rates).
Current (2026-10-25, build 316): the shared machine has its own spec,
`tests/spec/device_spec.lua`.
Hardware: bind a switch's buttons to a light's Button Links in Composer's
Connections (a drag; by hand), tap and hold; the manual's chapter "Using
the lights from Control4" describes the setup. Superseded (2026-10-27,
#312): the Windows session can make the binding by a synthesized drag
from the keypad's own row (`docs/composer-remote.md`, "Learned
2026-10-27").
Current (2026-11-10, #432): the house checks of the button events and
`SET_ALL_LED` are `docs/composer-checklist.md` section R, steps 133 to 137.

## The light's own button events and Set All LEDs (#432)

The owner decided on 2026-11-09 (comments on #432 and #433) that Hue Light
devices (single, zone and room lights) and Hue Scene devices fire their
own button events in Composer programming, as a Control4 dimmer does, and
take the proxy's `SET_ALL_LED`. The contract is
[`light-events-design.md`](../light-events-design.md); it also throttles the
light's Hue-side level reports (#433), which this file does not cover.
Written 2026-11-10, before the house checks.

Decisions, in short (D, E and F numbers are the contract's):

- **Capabilities (D2).** Both `driver.xml` declare `has_button_events` and
  `multi_click` True (`src/hue_light/driver.xml:167-168`,
  `src/hue_scene/driver.xml:133-134`). Both are static, so the 1.5 reboot
  from System Manager brings them. `multi_click` is the default and is from
  OS 3.4.2; older OS versions ignore it [assumed]. No event, command,
  property, variable, connection or persisted key is added.
- **Which presses (D3).** Every press that reaches the device, by either
  route, fires its events, whatever the device then does: a tap, a stop, a
  press swallowed inside the double-tap window, or a press dropped because
  the device is unbound, offline or forgotten. The events describe the
  buttons, not the light.
- **The link route (D4).** A Button Link press notifies the proxy as the
  proxy route's echo would: `BUTTON_ACTION` 1 at `DO_PUSH`; 2 when the press
  ends as a click (`DO_CLICK`, or `DO_RELEASE` before the hold time); 0
  when it ends after a hold (`DO_RELEASE`, or `DO_CLICK` on a held press).
  Exactly one release follows each notified push: a `DO_PUSH` on a button
  still marked down first notifies the missing release (a lost
  `DO_RELEASE`, guidelines row L47), and the click some keypads send after
  a hold's release, which the 1 s click guard ignores, notifies nothing.
- **The proxy route (D5).** The echo stays exactly as before: every action,
  as received, before the machine runs. It also sets and clears the
  button's down mark, so mixed sequences stay consistent.
- **Counting taps (D6).** Per button, in the shipped 600 ms window. Each
  press that `judge()` sees counts one, up to 3. A press outside the window
  first closes any open sequence on that button, then starts a new one
  with a count of 1. A press that becomes a hold takes its count back and
  closes the sequence at once. The window's end (600 ms after the sequence's last
  press) closes it. A sequence that closes with a count of 1 or more is
  notified (D7). Because 400 < 600, a sequence never closes while its last
  press is undecided.
- **How the count reaches the proxy (D7).** `device.BUTTON_EVENTS_MODE` in
  `src/common/device.lua`: `"count"` (the default) sends
  `CLICK_COUNT {BUTTON_ID, COUNT}` at the close; `"action"` sends
  `BUTTON_ACTION {BUTTON_ID, ACTION = 1 + COUNT}` (2, 3 or 4) at the close
  instead, and notifies 0 for every link release. Which of the two the
  proxy fires Single, Double and Triple Tap from is not documented (F8):
  checklist step 134 picks the mode on the house, a Lua-only change.
- **Tap-stop unchanged (D8).** The window, the stop on the press, the
  swallowed clicks, the click guard and the holds act as in 1.4 ("Tap ramps
  and tap stops (#421)" above). The notifications go beside the machine,
  never in place of a decision: a double tap fires Double Tap while the
  first tap's ramp keeps going, and a tap that stops a ramp counts as a
  tap, so it fires Single Tap.
- **Two devices, two sets of events (D9).** A keypad button bound to a
  light's link fires the keypad's own events on the keypad and the light's
  events on the light [assumed: as a Control4 keypad bound to a Control4
  dimmer does]. The manuals tell dealers to program one of the two for a
  given press, and warn that programming on a light's button event that
  presses the same light's button repeats itself (E14).
- **Shipped whatever the house shows (D10).** The capabilities ride the 1.5
  reboot even if neither mode fires the tap events; the mode can be fixed
  later without a reboot. Press and Release, which the `BUTTON_ACTION`
  notification documents, are expected to work either way.
- **`SET_ALL_LED` (D11).** `COLOR`, a 6-digit hex string read as
  `SET_BUTTON_COLOR`'s colours are (lower-cased), sets all six colours (on
  and off of buttons 0, 1 and 2) and persists them under the existing keys
  `button_<n>_on_color` and `button_<n>_off_color`. Then it sends
  `BUTTON_COLORS` on each link (200, 201, 202), `BUTTON_INFO` for each
  button and, when the on state is known, `MATCH_LED_STATE` on each link. A
  bad or missing `COLOR` changes nothing, logs a warning and resends
  `BUTTON_INFO` with the colours kept, so Composer shows the truth. It works
  in any device state (unbound, offline). A later `SET_BUTTON_COLOR`
  changes single colours again. On a scene the LEDs still follow the on
  state that On State Follows defines (`docs/scene-led-design.md`).

The rule in mode `"count"` ("down" is a per-button mark, set by a notified
push and cleared by a notified release):

| Input on button b | Notified now | Counting (D6) |
|---|---|---|
| Proxy `BUTTON_ACTION` a | `BUTTON_ACTION {b, a}` (the echo, unchanged) | press: counts; release: nothing |
| `DO_PUSH`, b not down | `BUTTON_ACTION {b, 1}` | counts |
| `DO_PUSH`, b down (release lost) | `BUTTON_ACTION {b, 0}`, then `{b, 1}` | counts |
| `DO_RELEASE` before the hold time, b down | `BUTTON_ACTION {b, 2}` | nothing |
| `DO_RELEASE` after a hold, b down | `BUTTON_ACTION {b, 0}` | nothing (the hold closed the sequence) |
| `DO_CLICK`, b down, not held | `BUTTON_ACTION {b, 2}` | nothing, or counts when no press is on record |
| `DO_CLICK`, b down, held | `BUTTON_ACTION {b, 0}` | nothing |
| `DO_CLICK` or `DO_RELEASE`, b not down (the guard's click; a click after PUSH, RELEASE) | nothing | nothing |
| A hold starts on b | nothing | the press's count is taken back; the sequence closes |
| The sequence closes with count n ≥ 1 | `CLICK_COUNT {b, n}` | ends |
| `cancel_timers()` (`OnDriverDestroyed`) | `BUTTON_ACTION {b, 0}` for each b still down | open sequences dropped |

Mode `"action"` differs in two places only: a link release notifies 0 in
every case, and the close notifies `BUTTON_ACTION {b, 1 + n}` instead of
`CLICK_COUNT`. Examples on Top in mode `"count"`: a tap notifies `{0,1}`
`{0,2}` and, 600 ms after the press, `CLICK_COUNT {0,1}`; a double tap
`{0,1}` `{0,2}` `{0,1}` `{0,2}` and then `CLICK_COUNT {0,2}`, while the
first tap's ramp goes on; a hold `{0,1}` and at the release `{0,0}`, with
no count; a tap and then a hold within 600 ms `{0,1}` `{0,2}` `{0,1}`,
`CLICK_COUNT {0,1}` as the hold starts, and later `{0,0}`.

Where it lives: `src/common/device.lua`, one machine for both drivers
(`device.BUTTON_EVENTS_MODE`; per device the `down` and `taps` state;
`close_taps`, `count_tap`, `uncount_tap`, `notify_press`,
`notify_release`; `dispatch.proxy["SET_ALL_LED"]`). Its specs are in
`tests/spec/device_spec.lua` (the contract's §8.1 names each test).

Lifecycle (the contract's §4): a keypad bound to a link fires the light's
events from its first press, and a new keypad gets the colours on its
`REQUEST_BUTTON_COLORS` (E1, E2). A driver update installed before the
reboot sends the notifications, but Composer lists no events until the
reboot (E7). An update in the middle of a press notifies the release of
each button still down at `OnDriverDestroyed` (E9). A Director restart or
a reboot in the middle of a tap sequence loses that sequence's count
(E10). Rolled back to 1.4, the device lists no events after the next
reboot, and programming written on them stays in the project and never
runs [assumed]; 1.4 reads the colours under the same keys (E11). Presses
on Hue's own switches never fire these events, because the bridge reports
what lamps do, not which switch moved them (E16; departure D19 of
`docs/c4-lighting-guidelines.md`, which retires its D15).

To verify on the house: `docs/composer-checklist.md` section R. Steps 133
to 136 cover the events: listed in Programming; the proxy route through
the dev loop's `Watch Events` and `Proxy Command` (step 134 settles
`BUTTON_EVENTS_MODE`); the link route with the owner's hands; and a tap
that stops still counting. Step 137 covers `SET_ALL_LED`. In
`docs/c4-lighting-guidelines.md`, row L46 stays Partial until step 134
shows the events fire, and L52 meets.

This section supersedes, above: the link presses notifying nothing
("Hardware findings") and the echo of the press row being the only
notification ("Driver behaviour"). Holds, the click guard, the tap ramps
and stops, the LEDs following the on state and `SET_BUTTON_COLOR` are
unchanged.

### Messages (new or extended)

| Message | Direction | Params (all strings) | Meaning |
|---|---|---|---|
| `HUE_SCENE_DIM` | scene → bridge | `rid`, `device_id`, `direction` (`up` / `down` / `stop`), `duration` (ms, up/down only) | Dim the scene's group: one grouped_light PUT `{"dimming_delta":{"action":"up"/"down","brightness_delta":100},"dynamics":{"duration":<ms>}}` to start, `{"dimming_delta":{"action":"stop"}}` to stop. Relative, so the scene's colours and per-light differences are kept. `stop` and `dynamics` on a grouped_light were assumed; **verified on the house with build 154 (2026-10-23)**. Corrected (2026-10-25, #249): build 154 showed that Hue accepts the body (HTTP 200), not that it ramps. Measured, Hue ignores `dynamics.duration` for a grouped_light `dimming_delta` and covers the whole delta in about a second, so the `stop` comes too late and the lights end at full or off. From 1.3 the bridge turns this message into per-light dims or timed group steps ("Group holds (1.3, #249)"). |
| `HUE_SCENE_RECALL` | scene → bridge | adds optional `brightness` (1–100) | Recall with `recall.dimming.brightness` override (used for "hold top while off": recall at 1 %; since the dimmer also for a slider target from off). |
| `HUE_SCENE_GROUP` | bridge → scene | `rid`, and `on` (`true`/`false`) and/or `other_active` (`true`) | The scene's room/zone grouped_light turned on/off (from the event feed or the resync), or another scene of the same group became active. Sent at resync (current `on`) and on change. Since 2026-10-23 also `level`, the group's brightness, and sent in a hello answer (`docs/scene-dimmer-design.md`). |

### Bridge (`src/hue_bridge/bridge/scenes.lua`)

- `scenes:dim(params)` resolves the device's entry like recall/off
  (`entry_for_command`), finds the scene's group's `grouped_light_rid`
  and calls `ctx.group_dim(grouped_rid, body)`; returns true when queued.
  `duration` is clamped to 0–6 000 000. Gone scene or no grouped_light:
  log and return false.
- `scenes:recall` passes a valid `brightness` param as
  `body.recall.dimming = { brightness = n }`.
- Group on/off: the module keeps `group_on[grouped_rid]` from the resync
  (one extra GET `/clip/v2/resource/grouped_light` in `fetch_all`) and from
  `grouped_light` items in `on_container` (`item.on.on`). On a change it
  sends `HUE_SCENE_GROUP {rid, on}` to every linked scene device whose
  group owns that grouped_light; after each resync it sends the current
  value to every linked device.
- Other scene active: when a scene status event makes scene B `static` or
  `dynamic_palette`, every other linked scene device of B's group gets
  `HUE_SCENE_GROUP {rid, other_active = "true"}`.

### Coordinator (`src/hue_bridge/driver.lua`)

`ctx.group_dim(rid, body)` → `state.group_queue:set(rid, body)` (returns
true when queued); `dispatch.commands["HUE_SCENE_DIM"]` →
`state.scenes:dim(params)`.
Current (2026-10-25, build 316): `group_dim` hands the queue the fields
`{ dim, delta, rate, level }` taken from the body, and the queue builds
the PUT ("Queue support" below); the group queue sends one request a
second with a burst of 3, and a hold's start and stop skip that bucket
(`src/hue_bridge/driver.lua:new_group_queue`,
`src/hue_bridge/bridge/commands.lua:urgent`; `docs/zone-light-design.md`
Decision 9).
Current (1.3, #249): `group_dim` hands every call to
`bridge/group_hold.lua` (`gh:dim(grouped_light_rid, body, level)`), which
sends a hold's start and stop to the lit member lights through the light
queue (1 to 10 lit; every member for a hold up from off), or timed group
steps (more than 10, or while a smart scene runs or a scene plays
dynamically there), and passes everything else to the group queue with
the same fields (`docs/group-hold-design.md` G1 to G6a).

### Scene device (`src/hue_scene/driver.lua`)

- **On state**: `effective_on = is_on() or dimmed_on`. `dimmed_on` is set
  when a hold-dim starts from this device's own buttons (or a hold-recall
  from off); it keeps the tile and LEDs on when Hue then reports the scene
  inactive. Cleared by `HUE_SCENE_GROUP on=false`, by `other_active`, by
  this device's OFF / bottom tap / toggle-off, and replaced by a normal
  recall. `LIGHT_BRIGHTNESS_CHANGED` is 100/0 from `effective_on`.
  Superseded (2026-10-23): `dimmed_on` became `held_on`, set by any
  activation (Control4, keypad or Hue app), persisted, and ended only by
  the group going off, another scene of the group, or this device's OFF;
  the level reported is the group's brightness. See
  `docs/scene-dimmer-design.md`, Behaviour.
- **Hold** (DO_PUSH on 200/201/202 or BUTTON_ACTION press, still down after
  400 ms): top (or toggle while off) → if on, `HUE_SCENE_DIM up` with the
  hold-up rate; if off, `HUE_SCENE_RECALL {brightness=1}` then
  `HUE_SCENE_DIM up` 600 ms later. Bottom (or toggle while on) → if on,
  `HUE_SCENE_DIM down` with the hold-down rate; if off, nothing. Release
  after a hold → `HUE_SCENE_DIM stop`. Hold rates persist
  (`SET_HOLD_RATE_UP/DOWN`), default 5000 ms; `driver.xml` declares
  `hold_rates` True, `hold_rate_min` 1000. Since the dimmer a hold also
  sends the proxy `LIGHT_BRIGHTNESS_CHANGING` toward 100 or 1 at its start
  and settles on the group's level reports after the release; since 1.3
  (#243) its `RATE` covers only the distance left, so the tile keeps pace
  with the lamps.
  Current (2026-10-25, build 316): a time-based scene held from off is
  started instead, and the dim up follows once the bridge reports its
  group on with a level (1.5 s at the latest) while the button is still
  down (`docs/smart-scenes-design.md` Decision 4;
  `src/hue_scene/driver.lua:start_smart_hold`).
- A click arriving within 1 s after a hold's release on the same button is
  ignored (some keypads may send it).
  Current (2026-11-08, #421 D1, D4): a press within 600 ms of the previous
  press on the same button is part of a double tap and its click is
  swallowed, so a double tap on toggle leaves the scene on; held, it is a
  hold as usual. Scene taps stay a recall or an off, with no ramp to
  stop. Superseded (2026-11-09, owner, #421 S-D1 to S-D6): a top tap (or
  toggle while off) recalls the scene with a duration of
  `click up × (100 − level) / 100`, a bottom tap (or toggle while on)
  turns the group off with a duration of `click down × level / 100`, and
  a press outside the window while that fade runs stops it with the
  grouped_light `dimming_delta` stop, so each lamp keeps its own level.
  Time-based scenes keep instant taps. See "Tap ramps and tap stops
  (#421)", "Scenes (2026-11-09)".

### Queue support (`src/hue_bridge/bridge/commands.lua`)

A `dim` field (`up`/`down`/`stop`) builds the `dimming_delta` body (with an
optional `delta` for `brightness_delta`, default 100, added for the scene
slider in `docs/scene-dimmer-design.md`); a dim
replaces a pending brightness or on/off and vice versa. If the bridge
refuses a stop with a non-retriable error, the queue writes a fallback
brightness: the stop's `level` (lights), else the group level recorded at
the ramp's start (`scenes.group_level`, from grouped_light reports) moved by
the elapsed share of the ramp (scenes). Without either the ramp runs to its
end and a warning is logged.
Current (1.3, #249): the group fallback now serves only the holds that
still go to the grouped_light (no lit member, `docs/group-hold-design.md`
G6). A per-light group hold's stops carry no `level` and the light queue
has no `level_of`, so a lamp whose stop is refused runs to the end of its
ramp, with the warning; a stepped hold sends no stop (G4, G5).
### Light parity (owner, 2026-10-23: "whatever capabilities we implement for scenes get intelligently carried over to the individual light driver as well")

- Holds on a Hue Light use the same native relative dim as the scene:
  `HUE_DIM {rid, direction up|down|stop, duration, level}` → the light's
  queue sends `dimming_delta` up/down with `dynamics.duration`, then a bare
  `stop`. The device keeps its 100 ms estimate and sends it as `level` with
  the stop; the proxy's tile settles on the bridge's next report, or on the
  estimate after the fallback time.
- Hold top (or toggle) while the light is off: on at 1 %, then dim up
  600 ms later. Hold bottom while off: nothing (it used to turn the light
  on dimmed).
- LED state, button colours, `has_leds`, hold rates and the 1 s click
  suppression after a hold are the same in both drivers.
- Not verified on hardware: the light's `HUE_DIM` hold and LEDs (the house
  has no Hue Light device now, and `docs/status.md` lists holds and LEDs as
  verified on a scene only).
  2026-10-25 (dev build 284, `docs/design.md` "Hardware pass of 2026-10-25
  night"): the light driver's hold path ran on a zone light, a Hue Light
  device whose `HUE_DIM` the bridge sends to its room or zone: a top hold
  from off released at 800 ms turned it on at 1 % and sent no dim, and a
  hold down followed by a click 100 ms after the release sent dim down and
  stop and ignored the click. A single light's `HUE_DIM` is still not
  seen.
- Current (2026-10-25, #232, #234): `HUE_DIM` up or down carries the whole
  hold rate, at most 6 000 000 ms (the bound the bridge holds zone and scene
  holds to), and the bridge asks for the whole range, so Hue dims at 100 %
  per hold rate from any level; the proxy's CHANGING and the 100 ms
  estimate keep the share of the rate the distance takes, the same speed.
  Until then `HUE_DIM` carried that share with the whole range, so a hold
  from 50 % ran Hue at twice the tile's speed. The whole range rather than
  the distance left: a zone light's lamps below its average still reach the
  end while the button is held, and the start still skips the bridge's
  request bucket (`commands.urgent`). That Hue keeps the speed and stops at
  the end of the range is assumed until the hold on the house that #232
  asks for.
  Measured 2026-10-25 (#249): on a single **light** Hue honours the
  duration and the stop (a lamp held for about 3 s of a 10 s ramp ended
  near 46 %); on a **grouped_light** it ignores the duration and covers the
  whole delta in about a second, so a zone light's hold ran to the end.
  Current (1.3, #249): a zone or room light's `HUE_DIM` reaches each lit
  lamp with the whole rate, each ramping from its own level (1 to 10 lit),
  or becomes timed group steps (more than 10 lit, or a smart or dynamic
  scene playing on the zone); "Group holds (1.3, #249)" below. A single
  Hue Light's hold is unchanged.
