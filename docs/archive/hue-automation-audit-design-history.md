# hue-automation-audit-design: history

Sections moved out of [`hue-automation-audit-design.md`](../hue-automation-audit-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 2. Findings

Markers: **[verified: …]** = read in code (`file:line`), an SDK doc file, a
recorded house diagnostics run, or code that parses real bridges;
**[community: …]** = an issue, forum post or PR description, plausible but
not shown by code or a dump; **[assumed]** = not shown anywhere yet. The full
public-source research, with every URL, is
[`hue-automations-research.md`](../hue-automations-research.md) (cited below as
HAR §n); its lifecycle draft is
[`edge-cases-automations.md`](../edge-cases-automations.md) (EAD).

### 2.1 Hue's automation model (CLIP v2)

| # | Finding | Status |
| --- | --- | --- |
| F1 | Every automation the Hue app makes, and every switch, sensor or MotionAware set-up, is a `behavior_instance`: one configured copy of a `behavior_script` that ships with the bridge firmware. Clients cannot add scripts. | [verified: HAR §1.1, openhue and aiohue models] |
| F2 | `behavior_instance` fields: `id`, `script_id`, `enabled`, `status` (`initializing`, `running`, `disabled`, `errored`), `last_error`, `configuration` (shape per script, no public schema), `dependees[]` (`{target {rid, rtype}, level critical or non_critical}`), `metadata.name`, optional `state`, `migrated_from` (a v1 path such as `/resourcelinks/12`), `id_v1`. | [verified: HAR §1.3, aiohue `behavior_instance.py`] |
| F3 | `behavior_script` fields: `id`, `metadata.name`, `metadata.category` (`automation`, `accessory`, `entertainment`, `other`; empty on older firmware), `description`, schema file names (never the schema), `version`, `max_number_instances`. The same script id names the same script on every bridge. | [verified: HAR §1.2, openHAB and Home Assistant dumps] |
| F4 | A PUT on an instance accepts `enabled`, `configuration`, `metadata.name` and `trigger` (start/stop for run-on-demand scripts). POST exists; DELETE is in no public model. | [verified: HAR §1.3; DELETE assumed] |
| F5 | `{"enabled": false}` works on `automation`-category instances with a toggle in the app: Home Assistant and openHAB write it. | [verified: HAR §6.1; Home Assistant `homeassistant/components/hue/switch.py`, read 2026-11-09 via the GitHub API: `is_user_automation` keeps only Hue-app automations] |
| F6 | On `accessory` and `entertainment` instances the bridge refuses `enabled`, or accepts it and the device keeps working. Home Assistant removed its switches for them for that reason. | [verified: Home Assistant PR #177671, merged 2026-08-01, read 2026-11-09] |
| F7 | Play/stop automations (Mimic presence; Timers) start and stop through `trigger`; their `enabled` is a setting the Hue app does not show. | [community: HAR §6.1, Home Assistant PR #177691] |
| F8 | `status` is not a reliable on/off: a disabled instance read `initializing` in one dump. `enabled` is the flag to read. | [verified: HAR §1.3] |
| F9 | `dependees` mix triggers (a switch's device and buttons, a sensor, an area) with targets (rooms, zones, lights, scenes). Deleting a critical dependee deletes the instance. | [verified: HAR §1.5, aiohue docstrings]; the cascade [assumed, by analogy with smart scenes] |
| F10 | Targets live in `configuration`: `where[]` (`group {rid, rtype}`, optional `items[]` of lights), `what[]` (`recall` of a scene or recipe), per-button `where`, per-slot `recall`. Every `{rid, rtype}` object anywhere in `configuration` is a reference whose `rtype` says what it is. | [verified: HAR §1.4, dumps]; "every object is a reference" [assumed: holds on every dump] |
| F11 | Button actions are strings or objects under keys named `action`: `do_nothing`, `all_off`, `dim_up`, `dim_down`, `{recall {rid, rtype: scene}}`, `last_on`. | [verified: HAR §1.4, openHAB and aiohue dumps] |
| F12 | The event stream carries `behavior_instance` items. | `update` [verified: house, Discussion #290: both saves in the Hue app arrived as live updates]; `add`, `delete` [assumed: as every other resource; openHAB handles both, HAR §1.7] |
| F13 | Nothing in any event says which automation changed a light. The audit can say what could fire, never what fired. | [assumed: no such field in any public model] |
| F14 | v1 rules, v1 schedules and Hue Labs formulas are invisible to CLIP v2, as are Alexa, Google Home, Apple Home and Home Assistant automations. | [community: HAR §5] |
| F15 | No rate limit is published for behaviour resources; Signify's general guidance applies. | [assumed: HAR §6.4; [design.md](../design.md) "Commands and rate limiting"] |

### 2.2 The house (Hue Bridge Pro BSB003, OS 3.4.x controller)

| # | Finding | Status |
| --- | --- | --- |
| H1 | The bridge serves 14 behaviour scripts, among them `67d9…` "Hue Accessories" (`accessory`), `bba7…` "Motion Sensor" (`accessory`), `7238…` "Schedule" (`automation`) and `e73b…` "Timers" (`automation`). | [verified: house diagnostics 2026-10-26, issue #268] |
| H2 | **The only Hue automation on the house bridge** is the one the app forced onto the MotionAware area. It is an instance of "Hue Accessories" (`accessory`), not an `automation`. | [verified: same run] |
| H3 | Its shape: `configuration.source` = the `motion_area_configuration`; `configuration.motion.motion_service` = the `convenience_area_motion`; `configuration.motion.where` = one Hue room; `configuration.motion.when.timeslots[]`, each with `start_time`, `on_motion.recall_single[{action {recall scene}}]`, `on_no_motion.after.minutes`, `on_no_motion.recall_single[{action "all_off"}]`. Dependees, all critical: the area, the room, three scenes, the convenience service. | [verified: same run] |
| H4 | The owner set it to one time slot with **Do nothing** on motion and on no motion and saved it. The stream showed `on_motion.recall_single=[{action="do_nothing"}]`, then the same on `on_no_motion`; the scenes dropped out of `dependees`. **Motion still reached Control4 within about 1 s and no light changed.** | [verified: house, Discussion #290, 2026-10-26] |
| H5 | The area acts on one Hue room while its own group is the whole home (`bridge_home`). | [verified: issue #268] |
| H6 | The recipe of H4 is already in the bridge manual (§14.13, `src/hue_bridge/www/documentation.html:1148`). | [verified: code] |

### 2.3 MotionAware: skipping or backing out Hue's automation

| Way | Motion keeps reaching Control4? | Verdict | Status |
| --- | --- | --- | --- |
| Skip it at creation | Not possible: the app asks for lights, alerts (paid plan) or both. | — | [verified: HAR §3.4, Philips Hue support article] |
| One slot, **Do nothing** on motion and on no motion, saved | **Yes** | **Recommended** | [verified: house, H4] |
| Light control on, every light deselected | Yes, per two Homey threads | Second choice | [community: HAR §3.3] |
| Light control off (the area controls no lights) | No: areas stopped reporting | Never | [community: HAR §3.3] |
| Pause or switch off the area (`motion_area_configuration.enabled` false) | No: health `not_running` | Never | [verified: [motion-hue-research.md](../motion-hue-research.md); community: HAR §3.3] |
| Delete the area's automation | Assumed no, as above | Never | [assumed; the manual already says so, H6] |
| `{"enabled": false}` on the area's instance | — | Refused, HTTP 400 | [community: HAR §3.2, Home Assistant issues #153935, #160393]; and it is `accessory` (H2), which F6 rules out anyway |
| Rewrite its `configuration` to Do nothing from the driver | Yes, if the bridge takes it (H4 shows the target shape) | Not in 1.5 (D9, Q2) | [assumed] |

So the answer to the owner's first ask: **back it out in the Hue app with
Do nothing, never switch the area off.** The audit recognises the result as
"does nothing" (D5) and stops listing it as a conflict.

### 2.4 Switches and sensors

- A switch's or sensor's behaviour is an `accessory` instance (dimmer
  switch, tap dial, wall module, smart button, motion sensor, contact
  sensor) [verified: HAR §4, H1]. The `button` services only report presses
  [verified: aiohue `button.py`, HAR §4.1].
- The API cannot switch them off (F6). The Hue app can: change what the
  buttons or time slots do, or reset the device and hand it to "another
  app" [community: HAR §4.3].
- A motion sensor's `motion.enabled` false stops it reporting at all, which
  would blind Control4's Hue Motion device too [verified:
  [motion-hue-research.md](../motion-hue-research.md) §1.3, §4.1]. Forbidden.
- Legacy v1 rules made by third-party apps can hold switch set-ups too; the
  audit cannot see them (F14).

### 2.5 The code today

| What | Where | Status |
| --- | --- | --- |
| Keyed requests: `bridge_request({method, path, body}, cb)`, which also sees a rejected key (403) | `src/hue_bridge/driver.lua:387` | [verified] |
| The resync chain: lights → scenes (full tier only) → zone lights → motion, rows refreshed after | `src/hue_bridge/driver.lua:702` | [verified] |
| Stream fan-out to each module's `on_container`; rows refreshed on `add`/`delete` and on some motion updates | `src/hue_bridge/driver.lua:844`, `:550` | [verified] |
| Attention: one string built from each module's items, joined with "; ", word-wrapped onto six rows | `src/hue_bridge/driver.lua:583`, `:638`; `bridge/rows.lua` | [verified] |
| List rows: `rows:list(name, summary, items)`, a pick snaps back | `src/hue_bridge/driver.lua:632`; `bridge/rows.lua:1` | [verified] |
| Pickers: CUSTOM_SELECT functions, folders verified on OS 3.4.2; one picker cannot see another's value | [simplify-actions-design.md](../simplify-actions-design.md) §2.3 | [verified: house build 447] |
| Diagnostics ▸ "Read everything from the bridge now" runs the full resync | `src/hue_bridge/driver.lua:2094` | [verified] |
| Motion diagnostics already read `behavior_script` and `behavior_instance`, redacted | `src/hue_bridge/bridge/motion_diag.lua:174` | [verified] |
| Room and zone member lights | `bridge/zone_lights.lua:312` (`member_lights`), `:301` (`group_of`) | [verified] |
| Persistence keys are prefixed `hue_`; values may be tables | [design.md](../design.md) "Storage"; `C4:PersistSetValue` in `~/c4-tools/reference/docs-driverworks-api/source/includes/26.5_persistence/_4-PersistSetValue.md` | [verified] |
| PersistSetValue values survive an update in place and a reboot; deleting and re-adding the driver loses them | [design.md](../design.md) "Storage" | [verified: house] |
| The controller registry is for global values; Snap One says drivers should not keep state there | `~/c4-tools/reference/docs-driverworks-api/source/includes/26_registry/_1-Introduction.md` | [verified] |
| `OnDriverRemovedFromProject` runs when a driver is deleted, for final clean-up | `~/c4-tools/reference/docs-driverworks-api/source/includes/22_miscellaneous/_26-OnDriverRemovedFromProject.md` | [verified]; not defined in `driver.lua` today |
| New properties and actions in `<config>` need no reboot: beta 4 added the On State Follows property and installed in place with no Restart Director prompt | [status.md](../status.md) (beta 4 install, 2026-10-27) | [verified] |
| 1.2 already lifted D7 for names (two-way names) | [simplify-actions-design.md](../simplify-actions-design.md) §3.1, Q7 | [verified] |

## 7. Implementation split

| Part | Owns (creates or edits only these) | Done when |
| --- | --- | --- |
| A model | `src/hue_bridge/bridge/automation_model.lua`, `tests/spec/automation_model_spec.lua`, `tests/fixtures/hue_automations.lua` (new: invented ids in the shapes of H3, H4 and HAR §1.8: a wake up, a schedule, a timer, coming home, mimic presence started and stopped, a dimmer switch, a tap dial, a MotionAware set-up before and after Do nothing, a motion sensor set-up, light state after streaming, an unknown script, a smoke alarm) | `busted tests/spec/automation_model_spec.lua` passes; `luacheck` clean |
| B owner | `src/hue_bridge/bridge/automations.lua`, `tests/spec/automations_spec.lua` (uses part A's fixture file read-only; builds against 6.1's model interface, stubbing it until A lands) | `busted tests/spec/automations_spec.lua` passes; `luacheck` clean |
| C docs | the docs row of 6.7 | `python3 tools/check_links.py` passes |
| Coordinator | `driver.lua`, `driver.xml`, roundtrip spec, ledger, `CLAUDE.md`, `docs/status.md` | `tools/check.sh` and `tools/build.sh` pass |

Conventions for every part: Lua 5.1, tabs, `.luacheckrc`, busted with the
fake C4 runtime under `tests/`, every callback body `pcall`-wrapped, one GET
at a time. Others edit the rest of the checkout at the same time; no part
runs `git`. Every lighting brief names section 5's rows and the guideline
sources.

## 9. Reboot and changelog

**No controller reboot** for this feature: it adds one property and one
action in `<config>` and changes Lua only; no driver's `<capabilities>`
changes (section 2.5). It can ride in 1.5 beside the capability changes of
the sibling features without adding a reboot of its own.

`CHANGELOG.md`, `## Unreleased`:

```
### Added
- The Hue Bridge checks the automations stored on the Hue bridge (schedules,
  wake-ups, timers, coming home, motion and MotionAware set-ups, Hue switches)
  and lists them on a new Hue Automations row; the ones that move lights
  Control4 controls by themselves appear in Attention. The new Hue Automations
  action switches a chosen one off in Hue with one click (never deletes it),
  remembers what it switched off and turns it back on with Restore, or keeps it
  on the Hue side on purpose. Set-ups the bridge does not let other apps switch
  off, such as a MotionAware area's, get the Hue app steps instead (#280).
```

## 10. Open questions for the owner

All three answered by the owner on 2026-11-09: as recommended (a tenth action; no automatic rewrite in 1.5; switches on the row only).

| # | Question | Recommendation |
| --- | --- | --- |
| Q1 | A tenth bridge action, **Hue Automations** (D20), or fold the remedy into an existing action? | **A tenth action.** Nothing existing fits, and one picker keeps it to one click. |
| Q2 | Later, should the driver itself make a MotionAware or motion sensor set-up "Do nothing" (a configuration write, the original saved for Restore), instead of giving the Hue app steps (D9)? | **Not in 1.5.** The app recipe is verified and the house's area already uses it; revisit only if a tester asks, after a round-trip test on a spare area. |
| Q3 | Hue switches that act on Control4 lights: row only (D21), or Attention until kept? | **Row only.** A person pressing a switch is not an automation acting alone. |

## 11. What is surprising

- The house bridge's only Hue automation is the MotionAware one, and it is
  an `accessory` set-up of the "Hue Accessories" script, which the API
  cannot switch off. On the house the remedy is therefore never the
  one-click Disable but the app recipe, which the owner already applied on
  2026-10-26. The first run on the house should show no conflict at all.
- After Do nothing, the room stays in `where` and `dependees`; only the
  `action` values show that the automation acts on nothing (D5). A rule
  based on `dependees` alone would report a false conflict on the house.
- Turning an area's light control off, which sounds like the obvious way,
  stops the area reporting motion [community].
## 8. Test plan

**`automation_model_spec.lua`** (part A):

- script parsing: category present, empty, unknown value → `other`.
- refs: every `{rid, rtype}` in `configuration` and `dependees`; a dimmer's
  button-id keys are not refs; malformed items skipped.
- D4: trigger rtypes never targets; `entertainment_configuration` ignored.
- D5: the MotionAware fixture after Do nothing is inert; before it is not; a
  dimmer with one `recall` and three `do_nothing` is not inert; a wake up
  (no `action` key) is never inert.
- D7: each fixture's `fires`; mimic presence started vs stopped; unknown →
  `own`.
- D6: `remedy` is `disable` only for automation-category, non-play/stop,
  non-safety.
- `kind` for every fixture, shape before id; a known id with a new name.
- `update`: an `enabled`-only update; a `configuration` update changes refs
  and signature; `metadata.name` only changes the signature.

**`automations_spec.lua`** (part B), with a fake `http` and a fake
`control4`:

- resync: full reads both types once, quick reads none; script re-read on a
  new script id and on a firmware change; a failed GET marks nothing.
- evaluate: conflict vs shared vs elsewhere vs does-nothing vs can't tell
  (D8); D3 via a zone light and via a scene device; partial overlap (H12).
- keep: lapses only for new lights (D10); Stop keeping; Restore keeps (D15).
- Disable path R1 to R5: write-ahead persisted before the PUT; 2xx + still
  enabled → refused mark; 4xx; timeout → pending, resolved by the next
  read; bulk with mixed results, no rollback.
- Restore path R6, R7, D16 (`other:<rid>`), D24 (`forget:`).
- H6: an update with `enabled` true on a disabled entry → on again,
  Attention, no write.
- H10/D23: a successful read without the instance drops the entry with one
  `log.always`; a failed read keeps it.
- D12: refusal mark cleared by a firmware change.
- picker: folder labels, empty folders left out, folder picks refused,
  empty-picker row.
- summary under 75 characters with every count; drop-down order; the
  coverage line always last; Attention texts singular and plural.
- load: malformed store parts dropped with a log line; another bridge id →
  `other`.
- No PUT is ever sent from `resync`, `on_container`, `evaluate` or `load`
  (a spy on `http` across a simulated stream of every fixture event).

**`automations_roundtrip_spec.lua`** (coordinator): the driver with the
fake runtime: a full resync fills the row; an import makes a conflict
appear on Attention; Disable through `dispatch.commands["Hue_Automations"]`
sends exactly one PUT then one GET; Forget Pairing's Last Action names the
disabled ones; the quick tier sends no behaviour GET; `OnDriverRemovedFromProject`
logs and sends nothing.

**House checks** (for `docs/composer-checklist.md`; through the Windows
session and, for the reads, the dev loop's Hue Request in a `--dev` build,
[dev-loop.md](../dev-loop.md); the coordinator can fold them into the sibling
`docs/house-checks-plan.md`; standing approval covers every write, each put
back at once):

```
Hue automation audit (#280)
- HC1 After install: Hue Automations row reads "1 on bridge, 0 on Control4 lights,
  0 disabled by Control4" (or the house's current count); its drop-down shows
  "Does nothing: <area> (MotionAware), Control4 decides" and the coverage line last.
  Attention has no automation item. Lua output: no PUT to behavior_instance.
- HC2 Diagnostics > Read everything from the bridge now: the row is unchanged,
  Last Action names the read.
- HC3 (dev loop, Hue Request) PUT {"enabled": false} on the area's instance:
  record the HTTP status and error words (expected 400); if accepted, PUT
  {"enabled": true} at once and note whether motion kept reaching the device.
- HC4 (owner's phone, about a minute) In the Hue app make a Lighting schedule on
  one Control4 lamp. The row lists it under "On Control4 lights" and Attention
  names it within seconds. Hue Automations > Disable in Hue > pick it: Last Action
  confirms; the Hue app shows it off. Hue Automations > Restore > pick it: on
  again, now kept. Edit it in the app while disabled once, and record whether it
  comes back enabled and keeps its id. Delete it in the app: the row drops it.
  Read the steps texts of 6.5 against the app's labels.
- HC5 Driver update in place and a controller reboot with one automation disabled:
  the row still says "Disabled by Control4" afterwards.
```
