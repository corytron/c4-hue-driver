# load-groups-design: history

Sections moved out of [`load-groups-design.md`](../load-groups-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 2. Findings

Tags: [verified: file] means read in the SDK reference or the code;
[assumed] means neither shows it. Paths under the SDK reference use the
short names of the checklist (`c4-lighting-guidelines.md` §2): LV2 is
`~/c4-tools/reference/docs-driverworks-proxyprotocol-lightv2/source/includes/`,
BP is `…/docs-driverworks-fundamentals/source/includes/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`,
FUND is `…/docs-driverworks-fundamentals/source/includes/`.

### 2.1 What the light_v2 reference says

| Item | What it says (paraphrased) | Source |
| --- | --- | --- |
| `load_group_support` | Boolean, default false, **not** a dynamic capability. True means the light can take part in load groups and follows the Load Group API's requirements. The requirements themselves are written nowhere in the reference. | [verified: LV2 `5_light_v2_capabilities/_23-LOADGROUPSUPPORT.md`] |
| `JOIN_GROUP` | Sent when the driver is added to a Load Group. Parameters: GROUP ID, the device id of the Load Group driver; KEEP SYNC, 1 or 0. | [verified: LV2 `10_light_v2_commands/_14-JOIN_GROUP.md`] |
| `LEAVE_GROUP` | Sent when the Load Group drops the light. Parameter: GROUP ID. | [verified: LV2 cmds `_15-LEAVE_GROUP.md`] |
| `SET_GROUP_SYNC` | Sent when the group's "keep loads in sync" setting changes. GROUP ID, KEEP SYNC. When it is switched on, a group set-level comes just before it. | [verified: LV2 cmds `_16-SET_GROUP_SYNC.md`] |
| `GROUP_RAMP_TO_LEVEL` | The group ramps to a level. GROUP ID, LEVEL, TIME. | [verified: LV2 cmds `_17-GROUP_RTL.md`] |
| `GROUP_SET_LEVEL` | The group sets a level. GROUP ID, LEVEL. The page's heading spells it `SET_GROUP_LEVEL`, its signature `GROUP_SET_LEVEL`. | [verified: LV2 cmds `_18-GROUP_SET_LVL.md`] |
| `GROUP_START_RAMP` | The group starts a hold ramp. GROUP ID, RAMP UP (1 for up), RATE in ms. | [verified: LV2 cmds `_19-GROUP_START_RAMP.md`] |
| `GROUP_STOP_RAMP` | The group's hold ramp stops. GROUP ID. | [verified: LV2 cmds `_20-GROUP_STOP_RAMP.md`] |
| Delivery | The light_v2 commands are what the proxy accepts from Navigators, programming and services, and it passes many of them on to the protocol driver, which reports the result back with notifies. | [verified: LV2 cmds `_0-HEADER.md`] |
| No colour | None of the group commands carries a colour. A load group is brightness only. | [verified: the pages above] |
| Holds of a group | For a hold of a light, a scene or a group, the driver sends CHANGING toward the end of the range, and CHANGED where the ramp stopped. | [verified: BP "Brightness Target API"] |
| Snap One's own template | The jump-start sample configuration of a light_v2 driver declares `load_group_support` True. | [verified: FUND `26.5_jumpstart/_3-Configuration.md:288`] |
| Minimum OS | No "What's New" page mentions load groups, so no minimum OS is given. | [verified: LV2 `3_whats_new/`, grep] |
| Spellings | The reference prints parameter names with spaces. For `SET_COLOR_TARGET` the house's proxy sent underscores (`LIGHT_COLOR_TARGET_X`). | [verified: `src/hue_light/driver.lua:29-40`, hardware 2026-10-22] |

### 2.2 What the reference does not say (assumed; checked at H0 to H8)

- **A1. The Load Group is a device of its own.** Its device id is the GROUP
  ID [verified: `_14-JOIN_GROUP`]. A dealer adds it in Composer and picks
  its members from the lights that declare `load_group_support` [assumed].
- **A2. No leader.** The Load Group sends each `GROUP_*` to every member,
  each through its own proxy [assumed]. The reference names no leader and
  gives every group command the GROUP ID, which suggests a driver may be in
  several groups and is told which one acts.
- **A3. The Load Group works out its own state.** Its level, its tile and
  its keypad LEDs come from the members' `LIGHT_BRIGHTNESS_*` notifies
  [assumed]. Snap One's Lux Load Group documentation (behind a login) is
  described publicly as reporting the lowest level, the highest level, one
  chosen load, or, with "Keep Loads Synced", the most recently set load, and
  as hiding the members from the UIs while synced (web search, 2026-11-09).
- **A4. Keep sync.** With it on, Control4 keeps the members at one level.
  Who passes on a change made at one member is not documented [assumed: the
  Load Group, watching its members].
- **A5. Rates.** RATE of `GROUP_START_RAMP` is the time of the whole range,
  as a hold rate is (L14). TIME of `GROUP_RAMP_TO_LEVEL` is the ramp's
  length in ms [assumed].
- **A6. JOIN_GROUP comes once**, when the light is added, and not again at
  every Director start [assumed]. So the device persists its memberships.
- **A7. The Load Group's own keypad bindings** turn a tap into
  `GROUP_RAMP_TO_LEVEL` or `GROUP_SET_LEVEL`, and a hold into
  `GROUP_START_RAMP` and `GROUP_STOP_RAMP` [assumed].
- **A8. Deleting a Load Group** sends `LEAVE_GROUP` to each member
  [assumed].
- **A9. Timing.** Director delivers one group command to all members within
  some tens of ms [assumed].
- **A10. Colour lights.** A third-party driver listing on DriverCentral
  (2023, quoted in a search result; the page now answers 404) said Control4
  had no native load group support for colour-wheel lights. Since no group
  command carries a colour, a colour light in a load group dims and switches
  like a white one [assumed]; colour stays per device.

### 2.3 What the drivers do today

- `load_group_support` is False in `src/hue_light/driver.xml:166` and
  `src/hue_scene/driver.xml:139` [verified]. No group command has a handler.
  `common/dispatch.lua:23-27` logs a missing handler at debug and does
  nothing [verified].
- One driver, `hue_light`, serves single lights and zone and room lights
  (kind "group"), so a static capability applies to all three
  [verified: `src/hue_light/driver.lua:1-12`, `docs/zone-light-design.md` §2].
- The light device sends `HUE_SET` (absolute fields, `rate`, `urgent`) and
  `HUE_DIM` (up, down, stop) to the bridge [verified:
  `src/hue_light/driver.lua:613-653`, `:1302-1372`]. The bridge routes a zone
  or room rid to `zone_lights:set` and `zone_lights:dim`, and a light rid to
  the light queue [verified: `src/hue_bridge/driver.lua:1779-1836`].
- **Queues.** The light queue sends at most 10 requests a second after a
  burst of 10, with an 80 ms debounce per light and one request in flight
  per light. The grouped_light queue sends 1 a second after a burst of 3.
  Holds, stops and urgent states skip the bucket
  [verified: `src/hue_bridge/bridge/commands.lua:44-50`, `commands.urgent`;
  `src/hue_bridge/driver.lua:665-690`].
- **Director sends one transfer per host at a time**, strictly in turn. Two
  GETs to the bridge took 27 and 38 ms [verified: `docs/design.md`,
  "`C4:url` transfer scheduling"]. So N lamp requests leave one after
  another, never together.
- The owner's manual already says that a Control4 room Off reaches Hue
  lights one after another, about a tenth of a second per light beyond the
  first ten [verified: `src/hue_bridge/www/documentation.html:737`].
- **What a grouped_light honours.** An absolute change with
  `dynamics.duration` fades over that time [verified: house, 2026-11-09,
  `docs/tap-stop-design.md` §10 Z1]. A `dimming_delta` ignores its duration
  and covers the delta in about a second [verified: house, 2026-10-25,
  `docs/group-hold-design.md` §1]. So a whole-group request is good for
  levels and ramps, and wrong for holds.
- A change to a single light ends a running time-based scene in its room; a
  grouped_light dim leaves it running [verified: `docs/group-hold-design.md`
  G6a].
- `zone_lights:groups():groups()`, `zone_lights:grouped_light_of(rid)` and
  `zone_lights:member_lights(group)` give every Hue room and zone in the
  lights' cache with its grouped_light and member lights, read only
  [verified: `src/hue_bridge/bridge/zone_lights.lua:263-394`].
- The `HUE_SET` a level produces is the same for every lamp, except for a
  colour kept while the lamp was off, which rides along on the turn-on
  [verified: `src/hue_light/light/state.lua:256-272`]. Turn-on colours
  change with #427 (`docs/turn-on-design.md`).
- The light already keeps a ramp record, holds the bridge's reports back
  while a ramp runs, and stops ramps with a glide to the estimate
  [verified: `src/hue_light/driver.lua:366-590`, `docs/tap-stop-design.md`].
  Its hold code is tied to the keypad machine's press record:
  `dev.holding(h)` is true only for the press in progress
  [verified: `src/common/device.lua:644-646`; `src/hue_light/driver.lua:1302-1341`].
- Lua limits: `hue_light/driver.lua` main chunk has 93 locals, the bridge's
  138 of 180 [verified: `python3 tools/lua_limits.py --verbose`, 2026-11-09].
  New logic therefore goes into modules.
- `tools/build.sh` packs each driver's sub-folders whole, so a new module
  under `src/hue_light/light/` or `src/hue_bridge/bridge/` needs no build
  change [verified: `tools/build.sh:153-172`].

### 2.4 The popcorn effect, in numbers

Without this design, a group command to N Hue lamps becomes N `HUE_SET`
messages, N entries in the light queue and N requests that Director sends
one after another.

| Members | Spread of the requests (estimate) |
| --- | --- |
| 4 | about 0.1–0.15 s (Director's turn per request, ~30–40 ms) |
| 10 | about 0.3–0.4 s |
| 20 | about 1.3 s (10 at once, then 10 a second) |

The per-request time is measured for GETs and [assumed] similar for PUTs.
A ramp (a TIME above 0) hides most of the spread, since the fades overlap.
An instant change shows it. With one grouped_light request, Hue moves all
lamps of the room or zone at once [assumed: Hue sends one group message;
watched at H3].

## 7. Implementation split

Disjoint file sets; no agent runs git; others edit the rest of the checkout
at the same time.

| Part | Files it owns |
| --- | --- |
| **A** light module | new `src/hue_light/light/load_group.lua`, new `tests/spec/light_load_group_spec.lua` |
| **B** bridge batching | new `src/hue_bridge/bridge/load_groups.lua`, new `tests/spec/load_groups_spec.lua` |
| **C** queue | `src/hue_bridge/bridge/commands.lua`, `tests/spec/commands_spec.lua` |
| **D** driver-level specs, written against §6 before the glue exists | new `tests/spec/light_load_group_driver_spec.lua`, new `tests/spec/load_group_roundtrip_spec.lua` |
| **E** docs | `src/hue_light/www/documentation.html`, `src/hue_bridge/www/documentation.html` (a load groups section; chapter 11's pacing paragraph), `docs/composer-checklist.md` (section N, text in §8.2), `docs/c4-lighting-guidelines.md` (L67, question 4 answered, the new §5 departure) |
| **Coordinator** | `src/hue_light/driver.lua` (§6.6), `src/hue_light/driver.xml` (§6.1), `src/hue_bridge/driver.lua` (§6.9), `CHANGELOG.md`, `docs/status.md`, `docs/design.md` ("Commands and rate limiting": batches and covers), `docs/README.md` (index entry for this file), H0 before spawning, integration, `tools/check.sh`, `tools/build.sh`, commits |

`tools/build.sh` needs no change (§2.3). Every brief names
`docs/c4-lighting-guidelines.md`, BP, the LV2 pages of §2.1, this contract,
`docs/tap-stop-design.md`, `docs/group-hold-design.md` and
`docs/turn-on-design.md`. Conventions: Lua 5.1, tabs, `.luacheckrc`, busted
with the fake C4 runtime of `tests/`, comments citing `#435 D<n>` and
marking API claims [verified] or [assumed]. Done means `luacheck src tests
tools`, `busted tests`, `python3 tools/lua_limits.py` and (Part E)
`python3 tools/check_links.py` pass.

## 9. Reboot and changelog

- **Reboot.** `load_group_support` is a static capability: after the update
  the owner reboots the controller from System Manager (Composer's "Restart
  Director?" does not load it). It ships in 1.5 with the capability changes
  of #429 and #427, so the release needs one reboot in all. The install
  brief's `start --note` says so. The Lua and the new property need no
  reboot.
- **`CHANGELOG.md`, `## Unreleased`, under `### Added`:**

```
- Hue Light devices (single lights, zone lights and room lights) can join
  Control4 load groups and follow the group's on, off, level, ramp and hold
  commands, so a load group can drive Hue lights in Control4 programming.
  When the Hue lights of a load group make up whole Hue rooms or zones, each
  such room or zone gets one request and its lamps move together; other
  lamps get one request each, a few hundredths of a second apart. Each
  light's new Load Groups row shows its groups. Hue Scene devices cannot
  join. After this update, reboot the controller from System Manager once
  (#435).
```

## 10. Open questions for the owner

Answered by the owner on 2026-11-09: Q1 yes, one request per whole Hue room or zone is on by default; Q2 no, the bridge never propagates "Keep loads in sync".

1. **Covers on by default?** D8 makes members that form whole Hue rooms or
   zones one grouped_light request. It is the only way to make Hue lamps
   move together, and it cuts the requests, but the request then goes to a
   Hue group rather than to each lamp (for example a time-based scene in the
   room may keep running, E24). **Recommended: on**, with `COVER` as the
   switch should H3 show a problem.
2. **If Control4's "keep loads in sync" does not pass Hue-app changes on
   (H5), should the bridge do it?** It would mean the bridge commanding the
   other members whenever one lamp changes outside Control4. **Recommended:
   no** (D13): Control4 owns sync, a loop with the Load Group is possible,
   and Control4 is the source of truth.
