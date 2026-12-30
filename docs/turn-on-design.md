# Turn-on behaviour, colour presets and rate ranges: the contract

**Current sections** (a section marked *archived* keeps only a pointer; its history is in the archive file [`archive/turn-on-design-history.md`](archive/turn-on-design-history.md)):

1. [Contents](#contents)
2. [1. Summary](#1-summary)
3. [2. Findings](#2-findings) *(archived)*
4. [3. Decisions](#3-decisions)
5. [4. The rules in one place](#4-the-rules-in-one-place)
6. [5. Lifecycle edge cases](#5-lifecycle-edge-cases)
7. [6. Control4 guidelines](#6-control4-guidelines)
8. [7. Interfaces](#7-interfaces)
9. [8. Implementation split](#8-implementation-split) *(archived)*
10. [9. Tests and house checks](#9-tests-and-house-checks) *(archived)*
11. [10. Reboot, existing devices, changelog](#10-reboot-existing-devices-changelog) *(archived)*
12. [11. Open questions for the owner](#11-open-questions-for-the-owner) *(archived)*


Issues: closes **#429** (brightness On Mode, Preset and Previous, with
preset ids), **#427** (Default On and Dim colours, colour on modes, warm
dim) and **#430** (the ramp and rate ranges Control4 enforces). The owner
decided all three on 2026-11-09: build them together, follow Control4, one
controller reboot. Written 2026-11-09 against `main` at 4910aa3 (release
1.4 "Maarva", build 565). Siblings written at the same time:
`docs/load-groups-design.md` (#435), `docs/offline-design.md` (#428),
`docs/hue-automation-audit-design.md` (#280), `docs/house-checks-plan.md`.

Tags: [verified: …] means read in the SDK reference, the code or a house
record (file and line given); [assumed] means nobody has seen it yet. SDK
short names are those of `docs/c4-lighting-guidelines.md` §2 (LV2 caps,
LV2 cmds, LV2 notif, LV2 vars, LV2 new, BP, API).

## Contents

- [1. Summary](#1-summary)
- [2. Findings](#2-findings)
- [3. Decisions](#3-decisions)
- [4. The rules in one place](#4-the-rules-in-one-place)
- [5. Lifecycle edge cases](#5-lifecycle-edge-cases)
- [6. Control4 guidelines](#6-control4-guidelines)
- [7. Interfaces](#7-interfaces)
- [8. Implementation split](#8-implementation-split)
- [9. Tests and house checks](#9-tests-and-house-checks)
- [10. Reboot, existing devices, changelog](#10-reboot-existing-devices-changelog)
- [11. Open questions for the owner](#11-open-questions-for-the-owner)

## 1. Summary

Today a Hue Light turns on at its Default On Brightness and in whatever
colour it last had. Composer shows a colour on mode and On and Dim colours
that the driver ignores. The rate ranges Control4 enforces are mostly
undeclared.

After this change:

- **Brightness On Mode (#429).** Hue Light devices (single, zone, room)
  declare Control4's On Mode capabilities. Preset (the default, today's
  behaviour) turns the light on at a brightness preset. Previous turns it on
  at the level it had when it went off; on a zone or room light every lamp
  comes back at its own level. Keypad taps, ON, TOGGLE and tiles follow the
  mode. Notifications name presets, so the Daylight Agent can follow.
- **Colour (#427).** Every Control4 turn-on of a colour light carries the
  colour its colour on mode asks for. Preset uses the On colour, blended
  toward the Dim colour at low levels. Fade is Control4's warm dim: colour
  follows brightness from Dim at 1 % to On at 100 %. Previous keeps Hue's
  last colour. A timed turn-off fades toward the Dim colour.
- **Rates (#430).** Every driver declares the ranges it really honours:
  click and hold rates up to 6 000 000 ms (100 minutes), brightness and
  colour rates 0 to 6 000 000 ms, one rate for colour and brightness. The
  proxy's default brightness rate drives ON, OFF and TOGGLE.
- Hue Scene devices get the rate parts and their click rates in Composer,
  but no On Mode (D1).
- All static capability changes land in this release: one reboot.

## 2. Findings

Moved to the archive (history, not current): [2. Findings](archive/turn-on-design-history.md#2-findings).

## 3. Decisions

| # | Decision | Reason |
|---|---|---|
| D1 | **Per driver.** `hue_light` (single lamp, zone light, room light: one driver, one set of static capabilities) gets all three issues. `hue_scene` gets the rate parts of #430 (hold and click maxima, brightness rate range, the default rate), its click rates in Composer (D21) and the dropped deprecated flags (D22), but **no brightness or colour on mode**. `hue_motion` and `hue_bridge` are not lights. | A Hue scene's "on level" is a set of per-lamp levels. A preset below 100 or a Previous level can only be sent as a brightness override, which sets every lamp to one level and loses the scene's look [verified: house, #41, "both lamps at 1.19 %"]. ON already means "the scene as designed". A scene has no colour of its own. The rate parts do make sense: scenes take timed recalls and offs. |
| D2 | **Brightness on mode capabilities.** `hue_light` replaces `supports_default_on` with `brightness_on_mode_preset` True and `brightness_on_mode_previous` True. Never both (F1). | F1, F2, F3. Hue turns on at its last level natively, so Previous costs nothing. |
| D3 | **Default On Mode: Preset, On preset (id 1).** Until the proxy names another mode, a turn-on goes to the On preset at the Default On Brightness, the existing persisted `preset_level`. | Existing devices keep today's behaviour (owner, #429). The proxy's own default is "Default On", the same as Preset On [verified: LV2 new `_10-WHATSNEWIN332.md`]. |
| D4 | **Learning the brightness side.** `UPDATE_BRIGHTNESS_ON_MODE` sets the mode (preset id, its level). `UPDATE_BRIGHTNESS_PRESET` keeps a name → id map for On, Off and Previous (the names that count: §7.4) and the level of the on mode's preset. For the On preset it also stores the level in the existing `preset` setting, **without** echoing `PRESET_LEVEL` (`dev.take_setting`, §7.5), so the proxy and the driver never ping-pong. `SET_PRESET_LEVEL` keeps working as today. The mode and map persist. | F4, F5, F6. No echo: the proxy told us the value, and an echo could loop if the proxy answers every set. |
| D5 | **Which turn-ons follow the mode.** From off: `ON`, `TOGGLE`, `DYNAMIC_ON`, a top tap and a toggle tap. Commands that name a level (`SET_BRIGHTNESS_TARGET`, Raise Level By, Restore Saved Level, the load group `GROUP_*` level commands) go to that level. A hold from off starts at 1 % as today. **While on**, a top tap and `ON` go to the on mode preset's level in Preset mode, and to the On preset (Default On Brightness) in Previous mode. | F4: driver-started turn-ons honour the mode. A hold from off ramps from the bottom on a Control4 dimmer (L43). While on, a turn-on mode has nothing to restore; Control4 ties the top tap to the Default On preset whatever the level [verified: LV2 vars `_0-HEADER.md`, Default On Preset Brightness]. |
| D6 | **Previous.** Single light: `HUE_SET` with `brightness` = the last non-zero level the driver reported to the proxy (`last_on_level`, in memory). Without one: Hue's remembered level from the bridge (`st.brightness`, which Hue keeps while off), else the On preset level. **Zone or room light:** `HUE_SET {on = "true"}` with no brightness, so Hue brings every lamp back at its own level; CHANGING names `last_on_level` (or the cached group level, else the On preset) as target, and no #308 goal is set. A `SET_BRIGHTNESS_TARGET` from off whose `LIGHT_BRIGHTNESS_TARGET_PRESET_ID` is the Previous preset is treated the same on a zone or room light, whatever the On Mode is. | F3: the proxy tracks exactly "last non-zero CHANGED before a 0", which is what `last_on_level` mirrors. A zone's level is its lamps' average; turning them all on at the average would level out the lamps the owner set differently. A Hue group on keeps them [assumed: zone H2]. No goal, because the average after the on is only known from Hue. |
| D7 | **Preset ids in notifies.** CHANGING carries `LIGHT_BRIGHTNESS_TARGET_PRESET_ID` when the target is a preset: the on mode preset at a turn-on, the On preset for a top tap or ON while on, or the id a `SET_BRIGHTNESS_TARGET` carried. Current (#527): an off names no preset. The proxy took the Off preset's id for its target, so the house showed a junk number (-1.07967e+09) in the target variables and, at the ramp's end, in Brightness Percent, on every off from 1.5 on; with no id it takes the target 0. Current (#660, 2026-12-28): the preset the proxy lists first in `GET_SETUP` is never named, whichever it is, nor any preset while the order is unknown (before the D19 read, without an answer, or after an `UPDATE_BRIGHTNESS_PRESET` other than the Previous preset moving, which has the driver read again 3 s later). The proxy garbles the first one [inferred on the house: lights that list Off, On, Previous On gave junk for Off only (#527); the four added since 2026-12-25 list On, Off, Previous On and gave 20 of 20 junk targets for On, while targets without a preset were clean; not in Snap One's documentation]. On those lights the proxy cannot follow the On preset when its level changes (F8); a junk level is worse. CHANGING and CHANGED carry `LIGHT_BRIGHTNESS_CURRENT_PRESET_ID` while the light sits at the preset last targeted (within 1 point). Any target without a preset, or a report off that preset's level, clears it. Only learned ids and On = 1 are ever sent. | F8, F9; L21. |
| D8 | **Default brightness rate.** `UPDATE_BRIGHTNESS_RATE_DEFAULT` and `UPDATE_COLOR_RATE_DEFAULT` are stored and persisted (0 to 6 000 000) in `common/device.lua` for both drivers. `ON`, `OFF`, `TOGGLE`, `DYNAMIC_ON`, `DYNAMIC_OFF` and a `SET_BRIGHTNESS_TARGET` without `RATE` use the brightness default; a `SET_COLOR_TARGET` without a rate uses the colour default. 0 until the proxy sends one. Keypad taps keep the click rates. | F7; L23. With nothing heard, ON and TOGGLE stay instant as today. |
| D9 | **Colour on mode capabilities.** `hue_light` declares `color_on_mode_preset`, `color_on_mode_previous` and `color_on_mode_fade` True. | F10; owner, #427. Static, so they go into this reboot with D2. |
| D10 | **Default colour mode and an On colour nobody set.** Until the proxy names a colour on mode, the mode is Preset with the proxy's **On** colour preset. The driver learns the On and Dim colours from the persisted copies, from `GET_SETUP` at start (D19) and from `UPDATE_COLOR_PRESET`. A light whose On colour nobody set in Composer turns on in whatever On colour the proxy holds (its default); the driver adds no colour of its own. While **no** On colour is known at all, a turn-on sends no colour, so the lamp keeps Hue's last colour as today. | Owner, #427: follow Control4 from this release; the changelog tells dealers to set the On and Dim colours. The proxy always has an On preset (F14), so "unset" cannot be told from "set". Unknown means unchanged. |
| D11 | **Turn-on colour by mode.** Preset: the on mode preset's colour, blended for the turn-on level (D13). Fade: the fade formula for the turn-on level. Previous: no colour; Hue keeps its last colour (and a zone each lamp's own). A colour set while off that is not the on mode colour wins at the next turn-on, and blending stays off for that time on. | F11, F12, F14, F15. Hue keeps the colour of an off lamp, so Previous is Hue's native turn-on. |
| D12 | **Dim colour on a turn-off.** A Control4 turn-off with a rate above 0 (a target of 0, a bottom or toggle tap, OFF or TOGGLE with a default rate, `DYNAMIC_OFF`) carries the Dim colour in the same `HUE_SET`, in Preset and Fade modes. Not with an instant off, not in Previous mode, never during or after a hold. | F15. Hue keeps an off lamp's colour, so the Dim colour also becomes the colour a later Hue-side turn-on shows. An instant off shows nothing, so it is skipped there to keep that side effect to the fades a dealer sees (guidelines departure D16, §6). In Previous mode it would become the remembered colour (F11) and defeat the mode. |
| D13 | **Blend formulas.** `blend(dim, on, level, top)`: `f = (level − 1) / (top − 1)`, clamped to 0..1 (1 when `top` ≤ 1). Preset mode: `top` = the on mode preset's level, `on` = its colour, `dim` = the Dim colour (F14). Fade mode: `top` = 100, `on` and `dim` from `UPDATE_COLOR_ON_MODE` (F12). When both colours are colour temperatures (mode 1), the blend is linear in Kelvin and the result is mode 1 (its xy from `C4:ColorCCTtoXY`); otherwise linear in x and y, mode 0. When Dim equals On (Composer's Dim checkbox off), the result is the On colour at every level. | F14's own example is linear in Kelvin (3000 K at 40 %); BP "Warm Dim" is linear in CCT; F12 gives the xy form. One function covers both modes. |
| D14 | **When blending applies.** Preset mode: from a Control4 turn-on that carried the on mode colour until an explicit colour (D16, not the on colour), a colour change made outside Control4 (§7.4 `foreign_color`), or the light going off. Fade mode: every Control4 brightness target while on gets the formula; an explicit colour is obeyed until the next brightness target. Previous mode: never. | F12, F14; §2.4. |
| D15 | **Blend paths.** Every Control4 brightness target above 0 while blending carries `blend(target)` in its `HUE_SET`: `SET_BRIGHTNESS_TARGET`, taps, ON while on, Raise and Restore, load group level commands. A tap stop's `HUE_SET` (#421 `stop_ramp`) carries `blend(estimate)`. A hold carries none (Hue's `dimming_delta` has no colour curve, D12 of the guidelines); `HOLD_COLOR_DELAY_MS` (500) after its release the driver sends `blend(final level)` over `HOLD_COLOR_GLIDE_MS` (1000). Any brightness or colour command, or a new press, cancels that pending colour. | BP asks colour to follow brightness. A colour merged onto a pending dim stop is dropped by the bridge queue (`docs/tap-stop-design.md` §8), so the colour waits until the stop has gone out. 1000 ms is the stop glide the owner found smooth (#421 §10). |
| D16 | **`SET_COLOR_TARGET`.** Also read `LIGHT_COLOR_TARGET_PRESET_ID` and `…_PRESET_ORIGIN`. Without x and y, look the preset up (the learned colour presets, §7.4). It is the **on colour** when its preset id (and origin, if given) is the on mode preset's, or its xy is within 0.002 and same mode of the on colour: then blending is untouched. Otherwise it is explicit (D14). CHANGING and CHANGED echo the preset id and origin while the light shows that preset. | F10, F17. The proxy may send the on colour itself around a tile's turn-on (F11, F21); that must not end the blend. |
| D17 | **A colour right after a turn-on is sent, not stored.** `from_color_target` stores a colour only when the light is off **and no Control4 turn-on is pending** (a brightness target from off whose report has not come, or a ramp to a level above 0). Otherwise it goes out; the bridge's 80 ms debounce usually folds it into the turn-on's PUT. | §2.2: today brightness-then-colour loses the colour. The proxy's turn-on and ALS scenes may send either order (BP "Handling Consecutive…", L13). |
| D18 | **Bulb abilities.** The colour a decision produces goes through the existing mapping (`state.color_fields`, from `from_color_target`): mirek for a CCT colour on a CCT bulb or on a CCT-only bulb, xy on a colour bulb. A white-only bulb never gets colour; its colour settings do nothing. A zone or room light sends one colour to its grouped_light; members that cannot show it ignore it [verified for xy and mirek reaching colour lamps; ignoring assumed: `docs/zone-light-design.md` §1]. Previous keeps each lamp's own colour. | The mapping is proven (L29). Hue clamps xy to the gamut (guidelines D8). |
| D19 | **Learning presets at start.** At late init the module loads its persisted copies. `SETUP_READ_MS` (3000) later the driver asks its proxy `C4:SendUIRequest(proxy_id, "GET_SETUP", {})` inside `pcall`. If that yields no colour presets it reads `C4:GetDeviceVariable(proxy_id, 1300)`. Both answers go through one lenient parser (§7.4). The raw text is logged once at debug, cut at 2000 characters. What is learned only fills gaps and maps; it never moves a light. | F18–F20. A timer keeps the call out of late init. Persisted copies cover a proxy that answers neither. |
| D20 | **Rate ranges.** Static: `click_rate_max` 6000000 and `hold_rate_max` 6000000 on light and scene. Dynamic: `brightness_rate_min` 0 and `brightness_rate_max` 6000000 on light and scene; `color_rate_behavior` 1, `color_rate_min` 0, `color_rate_max` 6000000 on the light. They go in a **second** `DYNAMIC_CAPABILITIES_CHANGED` sent right after the colour one. `common/device.lua`'s click and hold maxima become 6 000 000, and the light clamps every `HUE_SET` rate to 0..6 000 000. | F22–F24; L10, L11, L36. 6 000 000 ms is the Hue duration ceiling the repo already uses [assumed for a light; the scene and group paths clamp there]. Hue takes one duration per request (guidelines D9), so behaviour 1. A separate notify isolates F23's doubt. |
| D21 | **Scene click rates.** `hue_scene` declares `click_rates` True, `click_rate_min` 0, `click_rate_max` 6000000, and loads `click_up` / `click_down`. | Scene taps fade over the click rates since 1.4 (#421 S-D1), at defaults nobody can change. Static, so now or another reboot later. |
| D22 | **Deprecated flags go.** Remove `ramp_level`, `on_off`, `min_max` and `buttons_are_virtual` from both driver.xml files. `minimum_os_version` stays 3.3.0. | F26; L85. The flags are gone from the current capability list. The drivers declare `dimmer`, `set_level` and `supports_target`, which carry what they once said [assumed for 3.3.0 and 3.3.1, which nobody here runs]. Raising the minimum OS would block updates on those controllers for no gain. Check T1 confirms programming still offers ramps. |
| D23 | **No Extras warm-dim switch.** | Fade mode is Control4's own warm dim, set where dealers set the other colour settings. An Extras switch would be a second way to do the same; L60 stays Not applicable. |
| D24 | **No `color_trace_tolerance`.** | F25: a value that helps on 3.3.1+ (say 2) would match every colour on 3.3.0, our declared minimum. Hue's rounding is small; gamut clamps are too large for any tolerance. L37 stays with #431. |
| D25 | **`DYNAMIC_ON` / `DYNAMIC_OFF` are handled** in case they reach the driver: on per D5, D6 and D11 at the default rate (on a lit light only a report); off per D12 at the default rate. The scene: `turn_on(rate default)` / `turn_off(rate default)`. | F21: harmless if the proxy keeps them; right if it forwards them. |
| D26 | **The driver never moves a light on its own** because of an `UPDATE_*`, a preset change or anything learned at start. | F8: the proxy moves a light at a changed preset (Daylight Agent); moving it here too would double the command. Owner rule: automation only where decided. |
| D27 | **Rollout: one reboot.** Build the whole feature with its final capabilities. Install it first as a `--dev` build (Restart Director? Yes; the owner reboots from System Manager), run checks T1–T12 with Debug Mode on, fix parsers Lua-only through the dev loop. The release then has the same `<capabilities>`, so it needs no second reboot. | One reboot per release (preamble). The `UPDATE_*` parameter names and the order of the proxy's commands can only be seen once the capabilities are live. |

## 4. The rules in one place

`L_on` is the turn-on level of D5/D6; `C(level)` the colour of D11/D13;
"blend" is D14's state.

| Entry point | Light off | Light on |
|---|---|---|
| `ON`, `DYNAMIC_ON` | `L_on` over the default rate, with `C(L_on)` | ON: the D5 while-on level over the default rate, with blend if active. DYNAMIC_ON: report only |
| `TOGGLE` | as ON from off | off over the default rate; Dim colour if rate > 0 (D12) |
| `OFF`, `DYNAMIC_OFF` | report only (as today) | off over the default rate; Dim colour if rate > 0 |
| top tap, toggle tap | `L_on` over the click rate's share, with `C(L_on)` | top: the D5 while-on level, blend if active; toggle: off over click down with the Dim colour |
| bottom tap | nothing | off over click down's share, with the Dim colour |
| `SET_BRIGHTNESS_TARGET` > 0 | that level (zone + Previous preset id: D6), with `C(level)` | that level, blend if active |
| `SET_BRIGHTNESS_TARGET` 0 | report only | off over its rate; Dim colour if rate > 0 |
| hold (top, from off) | on at 1 % with `C(1)`, then the dim | — |
| hold (either way, on) | — | the dim, no colour; 500 ms after the release, `blend(final)` over 1 s if active |
| tap stop, `SET_BRIGHTNESS_STOP` during a ramp | — | the estimate, with `blend(estimate)` if active |
| `SET_COLOR_TARGET` | stored (D17 if a turn-on is pending: sent) | sent; explicit unless the on colour (D16) |
| Raise Level By, Restore Saved Level | the level, with `C(level)` | the level, blend if active |
| `GROUP_SET_LEVEL`, `GROUP_RAMP_TO_LEVEL` (#435) | as `SET_BRIGHTNESS_TARGET` | as `SET_BRIGHTNESS_TARGET` |
| `GROUP_START_RAMP`, `GROUP_STOP_RAMP` (#435) | as a hold | as a hold |
| change made in Hue (app, switch, automation) | nothing from Control4 | nothing; a colour change ends a Preset blend |

`C(level)` is nil (no colour sent) in Previous mode, for a bulb without
colour or colour temperature, and while no On colour is known (D10).

**For `docs/load-groups-design.md` (#435):** the group commands go through
the light driver's own `set_brightness` (level commands) and its hold path
(start and stop ramp), so they get every rule above with no code of their
own. The brightness On Mode does not apply to them: they name a level.

## 5. Lifecycle edge cases

The feature acts on its own in three places: it applies the On colour at
every Control4 turn-on, it learns presets at start, and it keeps persisted
copies. Nothing here creates, removes or renames devices.

| Case | What happens | Decision |
|---|---|---|
| Driver updated, before the reboot (new Lua, old capabilities) | The proxy still sends `SET_PRESET_LEVEL`; no `UPDATE_*` arrive [assumed]. Defaults apply: Preset On brightness (as today), Preset On colour if `GET_SETUP` gave one | Automatic. Same behaviour as after the reboot with untouched settings |
| Driver updated, after the reboot, settings untouched | Composer shows On Mode and colour on mode; the driver uses D3 and D10 | Automatic. The changelog tells dealers to set On and Dim colours |
| Dealer changes On Mode, Default On Brightness, On or Dim colour, colour on mode, default rate | `UPDATE_*` (and `SET_PRESET_LEVEL`) stored and persisted; used from the next command | Automatic. Never moves the light (D26) |
| Daylight Agent changes a preset's level | Stored; the proxy moves the light itself [assumed] | Driver acting on it: forbidden (D26) |
| Dealer removes the preset the On Mode points to | `UPDATE_BRIGHTNESS_PRESET REMOVED`: the mode falls back to the On preset (id 1) | Automatic |
| Controller reboot, Director restart, driver restart | Persisted copies load at late init; `GET_SETUP` refreshes at +3 s; `last_on_level` starts empty (D6 fallbacks) | Automatic |
| Project restored from a backup | Driver persistence and proxy settings come back together [assumed]; `GET_SETUP` reconciles colours | Automatic |
| Device deleted and added again in Composer | New device: proxy defaults, driver defaults (D3, D10); pairing is lost as always | Automatic (deleting is the dealer's click) |
| Persisted value corrupt or out of range | Dropped with one warning, defaults used (L83) | Automatic |
| Old persisted click or hold rate above 6 000 000 | Dropped at load with one warning, the default reported to the proxy (`device.lua` load path) | Automatic |
| Bulb replaced in Hue by one with fewer abilities | Capabilities follow (existing); colour mapped per D18; white-only gets none | Automatic |
| Zone or room gains or loses members, becomes mixed | One colour to the group; members that cannot show it ignore it; Previous keeps each lamp's own | Automatic |
| Colour changed in the Hue app while a Preset blend runs | Blend ends (§7.4 `foreign_color`); nothing is pushed back | Pushing the On colour back: forbidden |
| Light turned on from the Hue app, a Hue switch or a Hue automation | Hue's own turn-on (last level and colour, possibly the Dim colour after a Control4 fade-out, D12) | Correcting it afterwards: forbidden. Control4 applies its colours to Control4 turn-ons only |
| Hue scene recalled on the lamp in Hue | Hue's colours; a Preset blend ends | Automatic |
| Bridge reboot or bridge offline | Commands are retried and dropped as today (#428 for offline display); modes unchanged | Unchanged |
| On or Dim colour outside the bulb's gamut or CCT range | Hue clamps xy; mirek clamped to the bulb's range (existing) | Automatic (guidelines D8) |
| Colour set while the light is off | Kept; it wins at the next Control4 turn-on (D11) | Automatic (BP) |
| Composer's Dim checkbox unticked | Dim equals On; every blend gives the On colour | Automatic |
| Controller on OS 3.3.0 or 3.3.1 | On mode capabilities ignored [assumed]; defaults; colour presets exist from 3.3.0 | Automatic |
| OS 4.x controller | Same documented API [assumed] | Automatic |

## 6. Control4 guidelines

Rows of `docs/c4-lighting-guidelines.md` this contract touches. Status
after the build; [assumed] parts move to [verified] with checks T1–T12.

| Row | How it is met |
|---|---|
| L10 | Met: `click_rate_min` 0 and `click_rate_max` 6000000, `hold_rate_min` 1000 and `hold_rate_max` 6000000 on light and scene (D20, D21), matching the driver's own ranges. |
| L11 | Met: `brightness_rate_min` 0 and `brightness_rate_max` 6000000 in the configure notify (D20); the scene sends them at late init. |
| L17 | Unchanged in Preset mode; in Previous mode the top tap from off goes to the previous level and, while on, to the On preset (D5). |
| L19 | Met as before: TOGGLE from off follows the On Mode. |
| L20 | Met: on mode capabilities replace `supports_default_on`; `UPDATE_BRIGHTNESS_ON_MODE` and `UPDATE_BRIGHTNESS_PRESET` handled; keypad turn-ons follow (D2–D6). |
| L21 | Met: preset ids in CHANGING and CHANGED (D7). Daylight Agent following is [assumed]: the house has none to test. |
| L22 | Still Partial: `DYNAMIC_ON` / `DYNAMIC_OFF` handled (D25); which command a tile tap arrives as is logged in T3 for #431. |
| L23 | Met: `UPDATE_BRIGHTNESS_RATE_DEFAULT` drives ON, OFF, TOGGLE and rate-less targets (D8). |
| L25 | Met as before; the click and hold maxima now 6 000 000 (D20). |
| L31 | Met, and order-proof (D17). |
| L32 | Met: the On colour on every Control4 turn-on (D10, D11). |
| L33 | Met: the Dim colour on timed turn-offs, not holds; the blend on targets (D12–D15). Guidelines departure D16 below for instant offs. |
| L34 | Met: `color_on_mode_preset`, `_previous`, `_fade` and `UPDATE_COLOR_ON_MODE` (D9, D11). |
| L35 | Met through Fade mode (D13, D14): colour follows brightness on targets; during a hold it follows at the release (guidelines D12). |
| L36 | Met: `color_rate_behavior` 1, `color_rate_min` 0, `color_rate_max` 6000000 (D20). |
| L37 | Unchanged (D24); #431 verifies. |
| L60 | Unchanged, Not applicable (D23). |
| L82 | Met: everything that can be dynamic is (rates); the static changes are planned into one reboot (D27). |
| L84 | Unchanged: minimum OS 3.3.0 (D22); the on modes and `brightness_rate_*` need 3.3.2 and are ignored below it [assumed]. |
| L85 | Met: `ramp_level`, `on_off`, `min_max`, `buttons_are_virtual` removed from light and scene (D22). |

**New departure for section 5 of the guidelines**, numbered D16 there
(the implementing PR adds it; not this contract's D16):

| Id | Departure | Reason (Hue) | Rows |
|---|---|---|---|
| D16 | The Dim colour goes only with a turn-off that has a fade time, not with an instant off. | Hue keeps an off lamp's colour and shows it at the next Hue-side turn-on. An instant off would show nothing and only change what a Hue switch later turns on in. | L33 |

## 7. Interfaces

### 7.1 Capabilities (static; the reboot)

`src/hue_light/driver.xml`, inside `<capabilities>`:

- Remove: `<ramp_level>True</ramp_level>`, `<on_off>True</on_off>`,
  `<min_max>False</min_max>`, `<supports_default_on>True</supports_default_on>`,
  `<buttons_are_virtual>True</buttons_are_virtual>`.
- Add, after `<click_rate_min>0</click_rate_min>`:
  `<click_rate_max>6000000</click_rate_max>`.
- Add, after `<hold_rate_min>1000</hold_rate_min>`:
  `<hold_rate_max>6000000</hold_rate_max>`.
- Add, where `supports_default_on` was:
  `<brightness_on_mode_preset>True</brightness_on_mode_preset>`,
  `<brightness_on_mode_previous>True</brightness_on_mode_previous>`,
  `<color_on_mode_preset>True</color_on_mode_preset>`,
  `<color_on_mode_previous>True</color_on_mode_previous>`,
  `<color_on_mode_fade>True</color_on_mode_fade>`.
- Update the comment above `<capabilities>`: on modes (#429, #427), rate
  maxima (#430), and that colour and rate ranges are dynamic.

`src/hue_scene/driver.xml`, inside `<capabilities>`:

- Remove: `<ramp_level>True</ramp_level>`, `<on_off>True</on_off>`,
  `<min_max>False</min_max>`, `<buttons_are_virtual>True</buttons_are_virtual>`.
- Change `<click_rates>False</click_rates>` to `True`, and add after it
  `<click_rate_min>0</click_rate_min>` and
  `<click_rate_max>6000000</click_rate_max>`.
- Add, after `<hold_rate_min>1000</hold_rate_min>`:
  `<hold_rate_max>6000000</hold_rate_max>`.

`minimum_os_version` stays 3.3.0 in both. `hue_bridge` and `hue_motion`
are unchanged.

### 7.2 Dynamic capabilities

Light, in `HUE_CONFIGURE`, right after today's notify (`driver.lua:795`):
a second `DYNAMIC_CAPABILITIES_CHANGED` with `caps.rate_params()`:

```
brightness_rate_min = 0, brightness_rate_max = 6000000,
color_rate_behavior = 1, color_rate_min = 0, color_rate_max = 6000000
```

Scene, at late init (after `dev.load_settings()`) and in
`HUE_SCENE_CONFIGURE`: one `DYNAMIC_CAPABILITIES_CHANGED` with
`dev.rate_caps()` (`brightness_rate_min = 0, brightness_rate_max = 6000000`).

### 7.3 Proxy messages

From the proxy (`ReceivedFromProxy`). Each name is read with underscores
first, then with spaces; the first arrival of each command per driver start
is logged at debug with every parameter.

| Command | Parameters read | Driver |
|---|---|---|
| `UPDATE_BRIGHTNESS_ON_MODE` | `BRIGHTNESS_PRESET_ID`, `BRIGHTNESS_PRESET_LEVEL` | light |
| `UPDATE_BRIGHTNESS_PRESET` | `COMMAND`, `ID` or `PRESET_ID`, `NAME`, `LEVEL` | light |
| `UPDATE_COLOR_ON_MODE` | `COLOR_PRESET_ID`, `COLOR_PRESET_ORIGIN`, `COLOR_PRESET_COLOR_X`, `_Y`, `_MODE`; `COLOR_FADE_PRESET_ID`, `_ORIGIN`, `COLOR_FADE_PRESET_COLOR_X`, `_Y`, `_MODE` | light |
| `UPDATE_COLOR_PRESET` | `COMMAND`, `ID`, `NAME`, `COLOR_X`, `COLOR_Y`, `COLOR_MODE` | light |
| `UPDATE_BRIGHTNESS_RATE_DEFAULT` | `RATE` | both (`device.lua`) |
| `UPDATE_COLOR_RATE_DEFAULT` | `RATE` | both (`device.lua`; the scene ignores it) |
| `DYNAMIC_ON`, `DYNAMIC_OFF` | none | both (D25) |
| `SET_BRIGHTNESS_TARGET` | adds `LIGHT_BRIGHTNESS_TARGET_PRESET_ID`; `RATE` absent → default rate | light; scene: rate default only |
| `SET_COLOR_TARGET` | adds `LIGHT_COLOR_TARGET_PRESET_ID`, `LIGHT_COLOR_TARGET_PRESET_ORIGIN` | light |
| `SET_PRESET_LEVEL` | unchanged | light |

`UPDATE_COLOR_ON_MODE` kind [assumed until T10]: **fade** when the fade x
and y are present with a fade preset id; else **previous** when
`COLOR_PRESET_ID` is the learned "Previous" colour preset; else **preset**
with the on colour from the x, y, mode given (or looked up by id).

To the proxy, added parameters (names verified in F8 and F10):

| Notify | Added |
|---|---|
| `LIGHT_BRIGHTNESS_CHANGING` | `LIGHT_BRIGHTNESS_TARGET_PRESET_ID`, `LIGHT_BRIGHTNESS_CURRENT_PRESET_ID` (D7) |
| `LIGHT_BRIGHTNESS_CHANGED` | `LIGHT_BRIGHTNESS_CURRENT_PRESET_ID` (D7) |
| `LIGHT_COLOR_CHANGING` | sent now also when a turn-on, turn-off or blend carries a colour; `LIGHT_COLOR_TARGET_PRESET_ID`, `…_TARGET_PRESET_ORIGIN`, `…_CURRENT_PRESET_ID`, `…_CURRENT_PRESET_ORIGIN` when a preset is involved (D16) |
| `LIGHT_COLOR_CHANGED` | `LIGHT_COLOR_CURRENT_PRESET_ID`, `…_CURRENT_PRESET_ORIGIN` while the light shows that preset |
| `PRESET_LEVEL` | unchanged: at late init and after `SET_PRESET_LEVEL`; not after `UPDATE_BRIGHTNESS_PRESET` (D4) |

To the bridge: unchanged. `HUE_SET` gains no fields: a colour rides in
`x`+`y` or `mirek`, a zone Previous turn-on is `{rid, on = "true", rate}`.

### 7.4 The module `src/hue_light/light/turnon.lua` (new, pure Lua)

Pure except `C4:ColorXYtoCCT` / `C4:ColorCCTtoXY` (as `state.lua`) and the
persistence functions it is handed. Colours are tables
`{ x =, y =, mode = 0|1, id = n|nil, origin = n|nil }`.

```lua
local turnon = require("light.turnon")
local t = turnon.new({ get = fn(key), set = fn(key, value), delete = fn(key) })

turnon.load(t)                         -- persisted copies; drops bad ones with a warning
-- From the proxy: each returns true when it changed something.
turnon.update_brightness_on_mode(t, params)
turnon.update_brightness_preset(t, params)   -- also returns on_level when the preset is On
turnon.update_color_on_mode(t, params)
turnon.update_color_preset(t, params)
turnon.take_setup(t, xml)              -- GET_SETUP or variable 1300 text; returns presets found

-- Decisions. ctx = { preset = Default On Brightness, group = bool,
--   last_on = last_on_level or nil, cached = st.brightness or nil }
turnon.turn_on(t, ctx)       --> { level = n, preset_id = n|nil, native = bool }
turnon.while_on(t, ctx)      --> { level = n, preset_id = n|nil }   (D5)
turnon.on_color(t, level, ctx)      --> colour | nil  (D10, D11, D13)
turnon.off_color(t, rate)           --> colour | nil  (D12)
turnon.level_color(t, level, ctx)   --> colour | nil  (D14, D15)
turnon.is_on_color(t, x, y, mode, id, origin) --> bool  (D16)
turnon.color_for_preset(t, id, origin)       --> colour | nil
turnon.is_previous_preset(t, id)             --> bool  (D6)
turnon.off_preset_id(t)                      --> n | nil (D7)
-- Blend state (D14):
turnon.started(t, carried_on_color)  -- a Control4 turn-on went out
turnon.explicit_color(t)             -- an explicit colour went out
turnon.foreign_color(t)              -- a colour change made outside Control4
turnon.ended(t)                      -- the light is off
turnon.blend(dim, on, level, top)    -- D13, exported for the spec
turnon.MODE_PRESET, MODE_PREVIOUS, MODE_FADE = "preset", "previous", "fade"
```

`take_setup` reads every `<level …>` (attributes `name`, `level`, `id` if
present) and every `<color …>` (attributes `name`, `category`, `color_x`,
`color_y`, `color_mode`, `id` if present). Names "On", "Off", "Previous",
"Previous On" (brightness) and "On", "Dim", "Previous" (colour) are matched
without case. Malformed text gives 0 and changes nothing.

The Previous brightness preset is the one named "Previous On" or "Previous",
the whole name, in `GET_SETUP` and in `UPDATE_BRIGHTNESS_PRESET` (#669). The
house's proxies list it as "Previous On", id 10 [hardware 2026-12-28]; the
documentation calls it PREVIOUS and gives neither a list with it nor an id
[LV2 caps `_7-brightnessonmodeprevious.md`, LV2 cmds `_16.5-GETSETUP.md`]. A
prefix is not enough: brightness presets can be added, nothing documented in
the list tells an added one from the proxy's own, and a dealer's "Previous
Scene Level" is an ordinary preset with a level. "Previous On" takes the role
from any other preset; "Previous" takes it only while no preset has it, so a
dealer's own "Previous" next to the proxy's "Previous On" stays an ordinary
preset, in whatever order the two arrive. The id is not assumed
either. The name of the Previous colour preset on the house is not recorded;
only "Previous" is matched there [assumed].

`foreign_color` is called by the driver when a `HUE_STATE` reports a colour
while no colour target is pending, and it differs from the colour last
confirmed after a Control4 colour command by more than 0.01 in x or y or 5
mirek.

### 7.5 `src/common/device.lua` additions

- `device.RATE_MAX = 6000000`. `SETTINGS` click and hold `max` = it.
- `dev.take_setting(name, value)`: store and persist a value the proxy
  sent, in range, **without** the confirming notify. Returns true when
  taken.
- `dispatch.proxy["UPDATE_BRIGHTNESS_RATE_DEFAULT"]` and
  `["UPDATE_COLOR_RATE_DEFAULT"]`: `RATE`, 0..`RATE_MAX`, persisted under
  `brightness_rate_default` and `color_rate_default`, loaded in
  `dev.load_settings()`. `dev.rate_default("brightness" | "color")` returns
  it, 0 when never heard. No notify back.
- `dev.rate_caps()` returns `{ brightness_rate_min = 0, brightness_rate_max = RATE_MAX }`.

### 7.6 Persisted keys (per device)

| Key | Owner | Value |
|---|---|---|
| `preset_level` (existing) | device.lua | On preset level, 1–100 |
| `click_rate_up`, `click_rate_down`, `hold_rate_up`, `hold_rate_down` (existing; the scene now also the click ones) | device.lua | 0–6 000 000 |
| `brightness_rate_default`, `color_rate_default` | device.lua | 0–6 000 000 |
| `turnon_brightness` | turnon | `{ id, level }` of the on mode |
| `turnon_color` | turnon | `{ kind, id, origin, x, y, mode, fade_id, fade_origin, fade_x, fade_y, fade_mode }` |
| `turnon_presets` | turnon | `{ on_id, off_id, previous_id, color_on_id, color_dim_id, color_previous_id, on_x, on_y, on_mode, dim_x, dim_y, dim_mode }` |

Flat tables only, as `saved_level` (`driver.lua:973-976`). A "Previous"
brightness level is never persisted (it changes with every off). Builds
before #669 did not know the name "Previous On": for a light whose On Mode is
that preset they stored its level in `turnon_brightness` and no
`previous_id`. The first `GET_SETUP` read (`SETUP_READ_MS` after the start) or
the first `UPDATE_BRIGHTNESS_PRESET` for that preset, whichever comes first,
learns the id and drops the stored level; until then such a light still turns
on at the stored level. With a proxy that does not answer `GET_SETUP` that
lasts until the light's first off, when the proxy updates the preset.

### 7.7 Constants (light driver)

`SETUP_READ_MS = 3000`, `HOLD_COLOR_DELAY_MS = 500`,
`HOLD_COLOR_GLIDE_MS = 1000`, `RATE_MAX = device.RATE_MAX`. In turnon:
`MATCH_XY = 0.002`, `FOREIGN_XY = 0.01`, `FOREIGN_MIREK = 5`.

### 7.8 `src/hue_light/light/state.lua` and `caps.lua`

- `state.color_fields(st, x, y, mode)` → `{ mirek = … }` or `{ x =, y = }`
  or nil, plus why: the mapping now inside `from_color_target`.
- `state.from_brightness_target(st, target, rate, opts)`: `opts.color`
  (fields to add when no stored colour wins), `opts.native` (on only, no
  brightness). Returns also which colour went out: `"stored"`, `"given"` or
  nil.
- `state.from_color_target(st, x, y, mode, rate, opts)`: `opts.on_soon`
  sends instead of storing (D17).
- `caps.rate_params()` (§7.2).

## 8. Implementation split

Moved to the archive (history, not current): [8. Implementation split](archive/turn-on-design-history.md#8-implementation-split).

## 9. Tests and house checks

Moved to the archive (history, not current): [9. Tests and house checks](archive/turn-on-design-history.md#9-tests-and-house-checks).

## 10. Reboot, existing devices, changelog

Moved to the archive (history, not current): [10. Reboot, existing devices, changelog](archive/turn-on-design-history.md#10-reboot-existing-devices-changelog).

## 11. Open questions for the owner

Moved to the archive (history, not current): [11. Open questions for the owner](archive/turn-on-design-history.md#11-open-questions-for-the-owner).
