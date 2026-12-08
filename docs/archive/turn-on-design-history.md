# turn-on-design: history

Sections moved out of [`turn-on-design.md`](../turn-on-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 2. Findings

### 2.1 What Control4 documents

| # | Finding | Source |
|---|---|---|
| F1 | `supports_default_on` is deprecated; drivers should use the brightness on mode capabilities, and declaring both confuses Composer. It is static. | [verified: LV2 caps `_32-SUPPORTSDEFAULTON.md`] |
| F2 | `brightness_on_mode_preset` opts in to presets as On Mode. The driver then tracks preset ids in targets and notifies, and handles `UPDATE_BRIGHTNESS_ON_MODE` and `UPDATE_BRIGHTNESS_PRESET` for turn-ons the proxy does not start. Static. | [verified: LV2 caps `_6-brightnessonmodepreset.md`] |
| F3 | `brightness_on_mode_previous` opts in to Previous. The 3.3.2+ proxy remembers the last non-zero level the driver reported before a CHANGED of 0. On a generic on it sends `SET_BRIGHTNESS_TARGET` with that level. A driver-started turn-on can read the Previous preset. Static. | [verified: LV2 caps `_7-brightnessonmodeprevious.md`] |
| F4 | `UPDATE_BRIGHTNESS_ON_MODE` carries the preset id to turn on to and its level (a convenience). Turn-ons through Button Links and other driver-only paths must honour it. | [verified: LV2 cmds `_20.1-UPDATEBRIGHTNESSONMODE.md`] |
| F5 | `UPDATE_BRIGHTNESS_PRESET` carries COMMAND (ADDED, MODIFIED, REMOVED), the preset id (printed as `ID` on one page, `PRESET ID` on another), NAME and LEVEL. A driver may ignore it or use it (keypad firmware, Daylight Agent). | [verified: LV2 cmds `_20.3-UPDATEBRIGHTNESSPREST.md`, `_20.6-UPDATEBRIGHTNESSPRESET.md`] |
| F6 | The "On" brightness preset has id 1. | [verified: LV2 notif `_16-PRESETLEVEL.md`] |
| F7 | `UPDATE_BRIGHTNESS_RATE_DEFAULT {RATE}` tells the driver the default rate used by old generic on/off, Navigators and customer scenes. `UPDATE_COLOR_RATE_DEFAULT` is the colour twin. With linked colour rates, setting the brightness default also sets the colour one. | [verified: LV2 cmds `_20.2-…`, `_20.5-…`, `_21.3-SETBRIGHTNESSRATEDEFAULT.md`] |
| F8 | `LIGHT_BRIGHTNESS_CHANGING` takes optional `LIGHT_BRIGHTNESS_CURRENT_PRESET_ID` and `LIGHT_BRIGHTNESS_TARGET_PRESET_ID`; `LIGHT_BRIGHTNESS_CHANGED` takes `LIGHT_BRIGHTNESS_CURRENT_PRESET_ID`, only when the level equals that preset. With them the proxy can move the light when a preset's level changes (Daylight Agent). | [verified: LV2 notif `_10.2-…`, `_10.3-…`] |
| F9 | `SET_BRIGHTNESS_TARGET` carries `LIGHT_BRIGHTNESS_TARGET_PRESET_ID` for drivers with On Modes. | [verified: LV2 cmds `_1.5-SETBRIGHTNESSTARGET.md`] |
| F10 | `color_on_mode_preset`, `_previous` and `_fade` opt in to colour on modes. The driver then handles `UPDATE_COLOR_ON_MODE` and `UPDATE_COLOR_PRESET`, and preset ids and origins in colour targets and notifies (`LIGHT_COLOR_TARGET_PRESET_ID`, `…_TARGET_PRESET_ORIGIN`, `…_CURRENT_PRESET_ID`, `…_CURRENT_PRESET_ORIGIN`). All static. | [verified: LV2 caps `_7.2-…`, `_7.3-…`, `_7.4-…`] |
| F11 | Previous colour: the proxy remembers the last colour reported before a brightness CHANGED of 0, and sends it as `SET_COLOR_TARGET` on a generic on. | [verified: LV2 caps `_7.4-coloronmode previous.md`] |
| F12 | Fade: the dealer picks a Dim colour (at 1 %) and an On colour (at 100 %). On every `SET_BRIGHTNESS_TARGET` the driver sets the mix for that level, even without a colour command; the proxy sends no colour on a normal turn-on in this mode. An explicit `SET_COLOR_TARGET` is obeyed, and the next brightness target applies the formula again. | [verified: LV2 caps `_7.2-coloronmodefade.md`; LV2 cmds `_20.4-UPDATECOLORONMODE.md`] |
| F13 | `UPDATE_COLOR_ON_MODE` carries the on preset's id, origin (1 device, 2 Color agent) and its x, y and mode as conveniences, and the same four for the fade preset. The origin texts on that page contradict each other. | [verified: LV2 cmds `_20.4-UPDATECOLORONMODE.md`] |
| F14 | Every colour light has mandatory On and Dim colour presets. The On colour is the colour at the Default On Brightness; the Dim colour at 1 %. In between the colour is interpolated: the page's example (On 4000 K, Dim 2000 K, Default On 80 %) gives 3000 K at 40 % and 4000 K at 80 % and above. The formula applies on a turn-on through `SET_BRIGHTNESS_TARGET` without a colour command and on later targets, until a `SET_COLOR_TARGET` after the turn-on; it resumes after the next off and on. Composer's "enable Dim colour" checkbox only copies the On colour into Dim. `UPDATE_COLOR_PRESET` carries COMMAND, ID, NAME, COLOR X, COLOR Y, COLOR MODE. | [verified: LV2 cmds `_21-UPDATECOLORPRESET.md`] |
| F15 | The Default On Colour is set whenever the device turns on (targets, taps, holds). The Dim colour is used while turning off, but not during a hold down, whose end is unknown. A colour sent while off is kept and applied at the next Control4 turn-on. | [verified: BP "Default On and Dim Colors", "Setting Color while the Light is Off"] |
| F16 | Warm dim as Snap One describes it for a Hue driver: colour temperature linear in brightness between a warm value at 1 % and a cool one at 100 %, on brightness changes only; any colour choice ends it until the next off and on. | [verified: BP "Warm Dim"] |
| F17 | `SET_COLOR_TARGET` from a driver with On Modes can name a preset id and origin. | [verified: LV2 cmds `_9.6-SET_COLOR_TARGET.md`] |
| F18 | `GET_SETUP` is a request a UI sends to the proxy; it answers at once with XML that includes `<brightnesses>` with `<level name=… level=…>` entries and `<colors>` with `<color name=… category=… color_x color_y color_mode …>` entries. The sample shows no preset ids. | [verified: LV2 cmds `_16.5-GETSETUP.md`] |
| F19 | `C4:SendUIRequest(proxyId, request, params)` returns the receiver's XML answer; Snap One's own example sends `ADD_DRIVER_COLOR_PRESET` from a light driver to its proxy this way. That `GET_SETUP` answers the same way is [assumed]. | [verified: API `22_miscellaneous/_36-SendUIRequest.md`; LV2 cmds `_.5-ADDDRIVERCOLORPRESET.md`] |
| F20 | The proxy variable 1300 "Color Presets" holds all configured colour presets as XML, for UIs. `C4:GetDeviceVariable(id, var)` reads another device's variable, not during OnDriverInit. Its XML format is not documented [assumed]. | [verified: LV2 vars `_0-HEADER.md`; API `36_variable/_5-GetDeviceVariable.md`] |
| F21 | From OS 3.3.2 Navigators send `DYNAMIC_ON` / `DYNAMIC_OFF`; a driver without dynamic on gets the On brightness preset. The capability pages say the proxy turns a generic on into `SET_BRIGHTNESS_TARGET` (and `SET_COLOR_TARGET`), so whether a driver ever receives `DYNAMIC_ON` is [assumed]. | [verified: LV2 cmds `_1.3-DYNAMICON.md`, `_1.2-DYNAMICOFF.md`; F3, F11] |
| F22 | `click_rate_max` is static, documented default 1 ms; `hold_rate_max` static, default 86 400 000 ms; `click_rate_min` default 0; `hold_rate_min` default 1000. Programming takes its ramp range from these. | [verified: LV2 caps `_12-…`, `_13-…`, `_15-…`, `_16-…`; BP "Enforcing min/max Capabilities"] |
| F23 | `brightness_rate_min` / `_max` are dynamic, for voice, Navigators and customer scenes, and should be set by every colour light. The capability page allows up to 4 294 967 295 (default 65 535); the dynamic-capabilities page prints "0-INT16 MAX". | [verified: LV2 caps `_1-…`, `_1.5-…`; LV2 notif `_8-DYNAMICCAPABILITIESCHANGED.md`] |
| F24 | `color_rate_behavior` (0 unchangeable, 1 one rate for both, 2 separate), `color_rate_min` / `_max`: dynamic, to be set by every colour light. | [verified: LV2 caps `_8.6-…`, `_8.7-…`, `_8.8-…`] |
| F25 | `color_trace_tolerance` is a CIELab delta from 3.3.1 (default 1.0) but an xy distance on 3.3.0. | [verified: LV2 caps `_13.5-COLORTRACETOLERANCE.md`] |
| F26 | 3.3.2 deprecates `num_buttons`, `ramp_level`, `min_max`, `on_off`, `buttons_are_virtual`, `fixed_ramp_rate`, and deprecates the `PRESET_LEVEL` variable in favour of the on mode preset. The current capability list no longer documents those flags at all. | [verified: LV2 new `_10-WHATSNEWIN332.md`; `ls` of LV2 caps] |

### 2.2 What the code does today

- `src/hue_light/driver.xml:143-169` declares `ramp_level`, `on_off`,
  `min_max` False, `click_rate_min` 0, `hold_rate_min` 1000,
  `supports_default_on` (line 153) and `buttons_are_virtual`; no on mode,
  no maxima [verified]. `src/hue_scene/driver.xml:120-144` declares
  `ramp_level`, `on_off`, `min_max`, `click_rates` False, `hold_rate_min`
  1000, `buttons_are_virtual` [verified].
- `TOGGLE` and `ON` go to `setting("preset")` at rate 0; `OFF` at rate 0
  (`src/hue_light/driver.lua:1198-1207`) [verified]. No `DYNAMIC_ON`,
  `DYNAMIC_OFF` or `UPDATE_*` handler exists anywhere under `src/`
  [verified: grep].
- A top tap goes to the preset from off, from below and from above
  (`driver.lua:1244-1266`) [verified].
- `set_brightness` (`driver.lua:613-653`) sends one CHANGING without preset
  ids, then `HUE_SET`; a colour stored while off rides along through
  `state.from_brightness_target` (`src/hue_light/light/state.lua:256-272`)
  [verified].
- `state.from_color_target` (`state.lua:280-307`) stores a colour when the
  cache says off (`:299`). `state.apply_hue` voids a stored colour when a
  report shows the light on (`:170-176`). So a colour target that arrives
  after a turn-on command but before Hue reports on is stored, then voided:
  it is lost [verified by reading; not seen on the house]. Order matters
  today: colour then brightness works (L13), brightness then colour does
  not.
- `HUE_CONFIGURE` sends one `DYNAMIC_CAPABILITIES_CHANGED` from
  `caps.params` with the colour flags and the CCT range
  (`driver.lua:795`, `src/hue_light/light/caps.lua:24-41`) [verified].
- Keypad settings live in `src/common/device.lua:134-145`: preset 1–100
  (default 100), click and hold rates 0–86 400 000 ms. Each is persisted,
  confirmed to the proxy with a bare value, and refused out of range
  [verified]. The scene loads only the hold rates (`hue_scene/driver.lua:136`)
  and taps with the default 3000 ms click rates it cannot show
  (`:1542-1549`) [verified].
- Holds are capped at 6 000 000 ms (`hue_light/driver.lua:1221`,
  `hue_scene/driver.lua:1627`); the bridge clamps scene and group durations
  there (`bridge/scenes.lua:78`, `bridge/zone_lights.lua:66`). A light's
  `HUE_SET` rate is not clamped (`bridge/commands.lua:252-305`) [verified].
- `HUE_SET` with `on=true` and no brightness is a plain Hue on
  (`bridge/commands.lua:213-219`, `body` `:283-289`) [verified]. On a
  grouped_light, that lights every member at its own last level and colour
  [assumed: `docs/zone-light-design.md` §1, check H2].
- The bridge needs no change for anything below: `HUE_SET` already carries
  on, brightness, x+y or mirek and rate in one PUT.

### 2.3 House facts

- Composer accepted click rates of 3.000 s on the four Hue Light devices on
  2026-11-09, so the documented `click_rate_max` default of 1 ms does not
  apply on OS 3.4.2 [verified: `docs/status.md`, the house settings of 1.4].
- The proxy's settings page shows Default On Brightness, the rates, LED
  colours and, on lights, a colour on mode [verified: `docs/design.md`,
  #59 round]. What it shows as On and Dim colours and as the colour on mode
  today has not been read [assumed]; check T0 reads it before the build.
- A static capability change needs a controller reboot from System Manager;
  "Restart Director?" answered Yes does not load it [verified:
  `docs/keypad-design.md` "Install findings"].
- Every bulb in the house has colour and colour temperature [verified:
  `docs/status.md`], so white-only and CCT-only behaviour is code and specs
  only.

### 2.4 Where the documents disagree

- **Two blend formulas.** The `UPDATE_COLOR_PRESET` page anchors the On
  colour at the Default On Brightness (F14). The fade page anchors it at
  100 % (F12). They describe different modes, so D13 uses each for its own.
- **Explicit colour in fade mode.** The fade page resumes the formula at the
  next brightness target (F12). BP "Warm Dim" ends warm dim until the next
  off and on (F16), but describes a Hue driver's own Extras switch, not the
  proxy's fade mode. D14 follows the fade page for fade mode and the
  `UPDATE_COLOR_PRESET` page for preset mode.
- **Rate maximum type** (F23). D20 declares 6 000 000 in its own notify, so
  a proxy that rejects the value cannot take the colour flags down with it.
- **Parameter spellings.** The `UPDATE_*` pages print names with spaces.
  On the house, `SET_COLOR_TARGET`'s spaced names arrived with underscores
  [verified: `docs/c4-lighting-guidelines.md` §6]. The parsers read both.

## 8. Implementation split

Every part edits only its own files; others edit the rest of the checkout at
the same time; no agent runs git. Every agent reads this file, the
guidelines rows of §6, BP, LV2 caps `_6`, `_7`, `_7.2`–`_7.4`, LV2 cmds
`_20.1`–`_21`, and `docs/tap-stop-design.md`. Lua 5.1, tabs, `.luacheckrc`,
busted with the fake C4 runtime (`tests/helpers/fake_c4.lua`, timers and
`C4:GetTime` included). Comments cite `#429`, `#427`, `#430` with the D
number, and mark DriverWorks claims [verified: …] or [assumed].

| Part | Files it owns | What |
|---|---|---|
| A: turn-on module | `src/hue_light/light/turnon.lua` (new), `tests/spec/light_turnon_spec.lua` (new) | §7.4 complete; D3–D7, D10–D16, D19's parser |
| B: light driver | `src/hue_light/driver.lua`, `src/hue_light/light/state.lua`, `src/hue_light/light/caps.lua`, `tests/spec/light_driver_spec.lua`, `tests/spec/light_state_spec.lua`, `tests/spec/light_caps_spec.lua`, `tests/spec/light_relative_level_spec.lua` (if affected), `tests/spec/zone_light_roundtrip_spec.lua` (if affected) | §4 for the light, built against §7.4's API; §7.2, §7.3, §7.7, §7.8; D17, D19's timer, D20's clamp, D25 |
| C: shared and scene | `src/common/device.lua`, `tests/spec/device_spec.lua`, `src/hue_scene/driver.lua`, `tests/spec/scene_driver_spec.lua` | §7.5; scene: D8, D20 (notify), D21 (`settings` gains `click_up`, `click_down`; the `share` comment), D25 |
| D: documents | `src/hue_light/www/documentation.html`, `src/hue_scene/www/documentation.html`, `src/hue_bridge/www/documentation.html` (only where it describes Default On Brightness, colour on modes or rates), `docs/keypad-design.md`, `docs/lights-design.md`, `docs/zone-light-design.md`, `docs/c4-lighting-guidelines.md`, `docs/composer-checklist.md` | Manuals: On Mode, colours (the light's paragraph on the colour on mode is replaced), rates 0–6 000 000 ms, scene click rates; "Current (date)" notes in the design docs; guidelines rows of §6 and departure D16; the checklist section of §9.2 |
| Coordinator | `src/hue_light/driver.xml`, `src/hue_scene/driver.xml` (§7.1, done first so specs read them), `tests/helpers/fake_c4.lua` (add `SendUIRequest` with a scripted answer and `GetDeviceVariable`, recorded, before agents start), `tests/spec/drivers_spec.lua` if it pins capabilities, `CHANGELOG.md`, `docs/status.md`, `docs/README.md` (index this file), integration, `tools/check.sh`, `tools/build.sh`, commits | |

Part B's specs exercise `turnon.lua` through the driver; until Part A lands
they run against A's file as integrated by the coordinator, so B writes to
the §7.4 API exactly and the coordinator merges A first.

Done for each part: the behaviour of its rows, with specs; `luacheck src
tests tools`, `busted tests` and `python3 tools/lua_limits.py` pass (the
light driver's main chunk has 93 locals today, the scene's 122, limit 180);
Part D also `python3 tools/check_links.py`.

## 10. Reboot, existing devices, changelog

**Reboot: yes, one.** The static changes are exactly §7.1: in
`hue_light/driver.xml` five removals and seven additions, in
`hue_scene/driver.xml` four removals, one change and three additions.
Everything else (rate ranges, colour flags, Lua) is dynamic or code.

**An existing device after the update, before the reboot** (new Lua, old
capabilities): Composer shows the old page. Default On Brightness, click
and hold rates and LED colours are the persisted values, as before.
`SET_PRESET_LEVEL` still arrives. With no `UPDATE_*` heard, the light uses
Preset On at its Default On Brightness (unchanged), and the On colour if
`GET_SETUP` gave one. The default rate is 0, so ON and TOGGLE stay instant.

**After the reboot:** Composer shows On Mode and the colour on modes, and
the scene's click rates (3.000, the values used since 1.4). The proxy keeps
its own Default On Brightness; the driver reports its persisted one at late
init as before, so they agree. A persisted click or hold rate above
6 000 000 ms would be dropped to the default with one warning; the house's
are 3000 and 5000. A turn-on now carries the proxy's On colour; until the
dealer sets the On colour, that is the proxy's default (T0 shows it).

**`CHANGELOG.md`, `## Unreleased`:**

```markdown
### Changed
- Hue Light devices (single lights, zone lights and room lights) follow
  Control4's brightness On Mode. Preset, the default, turns the light on at
  its Default On Brightness as before; Previous turns it on at the level it
  had when it went off, and a zone or room light brings every lamp back at
  its own level. Keypad taps, Turn On, Toggle and Navigator tiles all follow
  it, and the Daylight Agent can follow the light's presets (#429).
- Hue Light devices with colour now turn on in Control4's Default On
  Colour, blend toward the Dim colour at low levels, and fade toward the Dim
  colour when they fade off. Colour On Mode Fade gives Control4's warm dim;
  Previous keeps Hue's last colour, as before this release. **Dealers:** set
  each colour light's On and Dim colours and its Colour On Mode in Composer
  after this update; until then a light turns on in the On colour Composer
  shows (#427).
- Ramp times: lights and scenes accept click, hold and ramp rates up to
  6 000 000 ms (100 minutes), the longest Hue takes; Composer and
  programming now offer that range. Turn On, Turn Off and Toggle use the
  proxy's default brightness rate. Hue Scene devices list Click Rate Up and
  Down, the fade time of a keypad tap (#430).
- This update changes the capabilities of the Hue Light and Hue Scene
  drivers: after installing it, reboot the controller from System Manager
  (#429, #427, #430).
```

## 11. Open questions for the owner

Answered by the owner on 2026-11-09: after the reboot the Windows session sets the house's four Hue Light devices to On colour 2700 K, Dim colour off, both On Modes Preset.

1. **Which On and Dim colours, and which modes, for the house's Hue
   lights?** After the reboot every Control4 turn-on of the four Hue Light
   devices uses the On colour, which is the proxy's default until someone
   sets it (T0 shows what that is). Recommended: the Windows session sets,
   right after the reboot, On colour 2700 K with the Dim checkbox off
   (Dim = On), brightness On Mode Preset and colour on mode Preset on each,
   so every turn-on gives the same warm white and nothing else changes.
   Say if you want warm dim (Fade, for example On 2700 K, Dim 2200 K) or
   Previous (today's colour behaviour) on some of them instead.

Decided here without asking, with reasons in §3: Hue Scene devices get no
On Mode (D1); the minimum OS stays 3.3.0 while the deprecated flags go
(D22); fade mode follows its own Control4 page (D14).
## 9. Tests and house checks

### 9.1 Specs to add

`tests/spec/light_turnon_spec.lua` (A):
- "parses UPDATE_* with underscore and spaced names";
- "an UPDATE_BRIGHTNESS_PRESET for the On preset returns its level";
- "REMOVED of the on mode preset falls back to the On preset";
- "take_setup reads the GET_SETUP sample, with and without ids; junk changes nothing";
- "persists and reloads; a corrupt copy is dropped with a warning";
- "turn_on: Preset at the preset level; unknown id at its level; Previous single from last_on, then cached, then preset; Previous group is native";
- "while_on: Preset gives the mode's level, Previous the On preset";
- "on_color: nil without an On colour, in Previous, without abilities; the On colour at the preset level";
- "blend: the UPDATE_COLOR_PRESET example gives about 3000 K at 40 % (within 20 K)";
- "blend: fade gives Dim at 1, the mix at 50, On at 100; xy for mixed modes; Dim = On gives On";
- "off_color: Dim with a rate, nil at rate 0, nil in Previous";
- "blending: an explicit colour ends Preset, not Fade; the on colour keeps it; foreign ends it; off ends it";
- "color_for_preset finds learned presets by id and origin".

`tests/spec/light_driver_spec.lua` (B), new describes "On Mode (#429)",
"Colour on modes (#427)", "Rate ranges (#430)":
- "ON, TOGGLE, OFF use the default rate after UPDATE_BRIGHTNESS_RATE_DEFAULT; 0 before";
- "a top tap from off in Previous goes to the last reported level";
- "a zone light in Previous sends HUE_SET on without brightness";
- "CHANGING and CHANGED carry preset ids; a slider level clears them";
- "UPDATE_BRIGHTNESS_PRESET for the On preset changes the tap level and sends no PRESET_LEVEL";
- "a turn-on carries the On colour and sends LIGHT_COLOR_CHANGING";
- "a timed off carries the Dim colour; an instant off and a hold do not";
- "a slider move while blending carries the blend; after an explicit colour it does not";
- "a tap stop carries the blend for the estimate";
- "a hold's release sends the blend 500 ms later; a press in between cancels it";
- "SET_COLOR_TARGET with only a preset id uses the learned colour";
- "a colour right after a turn-on goes out (D17)";
- "modes survive a restart (persisted)";
- "GET_SETUP is asked 3 s after late init; a failing call is logged and ignored";
- "rates above 6 000 000 are clamped in HUE_SET";
- "a second DYNAMIC_CAPABILITIES_CHANGED carries the rate ranges";
- "DYNAMIC_ON and DYNAMIC_OFF";
- "a white-only light never sends colour";
- driver.xml: "declares the five on mode capabilities and both maxima; no supports_default_on, ramp_level, on_off, min_max or buttons_are_virtual".

`tests/spec/light_state_spec.lua` and `light_caps_spec.lua` (B):
`color_fields`, `from_brightness_target` with `color` and `native`,
`from_color_target` with `on_soon`, `rate_params`.

`tests/spec/device_spec.lua` (C): "click and hold rates above 6 000 000 are
refused; a persisted 86 400 000 is dropped at load"; "take_setting stores
without a notify"; "rate defaults persist, refuse out of range, default 0".

`tests/spec/scene_driver_spec.lua` (C): "loads and reports the click
rates"; "a tap uses a changed click rate"; "ON, OFF, TOGGLE use the default
rate"; "DYNAMIC_ON recalls, DYNAMIC_OFF turns off"; "sends the rate ranges
at late init and on configure"; driver.xml: "click rates and both maxima,
no deprecated flags".

### 9.2 Text for `docs/composer-checklist.md`

The coordinator pastes this as a new section after M (letter and step
numbers to be set beside the sibling sections; written here as T0–T12).

> ## Turn-on behaviour, colour presets and rate ranges (#429, #427, #430)
>
> From the contract `docs/turn-on-design.md`. This build changes the
> capabilities of `hue_light.c4z` and `hue_scene.c4z`: answer Yes to
> "Restart Director?" for each, then the owner reboots the controller from
> System Manager. The Windows session reads Composer, sets fields and Debug
> Mode and pastes the Lua output (standing approval: no need to ask); the
> owner taps and watches lamps. Each step takes under a minute. Setup: one
> Hue Light device for a single lamp bound to a switch as a 2-button
> keypad, one zone light of two lamps, one Hue Scene device. Debug Mode On
> on the light, the zone light and the scene for these steps, Off at the
> end.
>
> T0. **Before the build (read only).** On the light, the zone light and
> the scene, read the proxy's settings page above "Advanced Properties":
> every field name and value, especially Default On Brightness, any On
> Mode, the colour on mode, the On colour, the Dim colour and its checkbox,
> and any default rate. Paste them.
>
> T1. **Install and reboot.** Install all four files in place; "Restart
> Director?" for the light and the scene drivers: Yes; the owner reboots
> from System Manager. Every Hue device shows the new Driver Version. The
> settings page now shows a brightness On Mode (Preset, Previous) and a
> colour on mode with Preset, Previous and Fade; the scene shows Click Rate
> Up and Down at 3.000. Type 7000 into a hold rate: refused or brought back
> to at most 6000; type 6000: kept. In Programming, the light still offers
> "Ramp to level" with times up to 6000 s. Paste.
>
> T2. **Default On Brightness.** Set it to 60 on the light (Enter). Paste
> the Lua lines (expect `UPDATE_BRIGHTNESS_PRESET` and/or
> `SET_PRESET_LEVEL`). Light off, tap top: 60 %; the CHANGING line shows
> `LIGHT_BRIGHTNESS_TARGET_PRESET_ID=1`. Set it back to 100.
>
> T3. **Previous on a lamp.** Set On Mode to Previous (paste the
> `UPDATE_BRIGHTNESS_ON_MODE` line). Slider to 35 %, tap bottom, tap top:
> back at 35 %. Off again, tap the Navigator tile: 35 %; paste which
> command arrived (`SET_BRIGHTNESS_TARGET` with a preset id, or
> `DYNAMIC_ON`). Light at 35 %, tap top: it goes to the Default On
> Brightness. Set On Mode back to Preset.
>
> T4. **Previous on a zone.** On Mode Previous on the zone light. In the
> Hue app set its lamps to 20 % and 80 %. Turn the zone off from its tile,
> then tap top on its switch: each lamp comes back at its own level (owner
> watching). Set it back to Preset.
>
> T5. **On and Dim colours.** On the light: On colour 2700 K, Dim colour
> 2200 K with its checkbox ticked, colour on mode Preset (paste the
> `UPDATE_COLOR_*` lines). Pick red on the Navigator, turn the light off,
> tap top: it comes on warm white (2700 K) at 100 %. Slider to 50: a little
> warmer. Pick blue: blue; slider to 70: stays blue. Off and on again:
> 2700 K.
>
> T6. **Dim on a fade-out.** Light at 100 %, tap bottom: it fades warmer
> as it goes off over about 3 s; the HUE_SET line carries `mirek`. Paste.
>
> T7. **A hold.** Light at 100 %, hold bottom to about 40 % and let go:
> the colour stays during the hold, then within about 1.5 s glides warmer.
>
> T8. **Fade.** Colour on mode Fade with On 4000 K and Dim 2000 K. Slider
> to 1, 50 and 100: about 2000 K, 3000 K and 4000 K (owner watching; paste
> the HUE_SET lines). Pick red, then slider to 60: back to the fade colour.
>
> T9. **Previous colour.** Colour on mode Previous. Pick red, off, tap top:
> red. Set the colour on mode back to what T0 showed, or to what the owner
> chose (§11 Q1).
>
> T10. **What the driver learned.** After a Director restart, paste the
> light's `GET_SETUP` debug line and the first `UPDATE_COLOR_ON_MODE` line
> seen in T5 or T8.
>
> T11. **Default rate.** If the page shows a brightness default rate, set
> it to 2 s: the tile's turn-on, and "Turn On" in programming, now fade in
> over 2 s. Set it back.
>
> T12. **The scene.** Its tile turns it on as designed (lamps at their
> scene levels). Set its Click Rate Up to 1.000: a top tap fades it in
> over about 1 s. Set it back to 3.000.
