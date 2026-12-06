# Control4's Advanced Lighting agent: what a driver can read from it and send to it

Research for #613, the owner's answer A1 of 2026-12-05 (mixed Control4
Advanced Lighting scenes: "mine the internet heavily for the undocumented
interface of Control4's Advanced Lighting agent, then measure an undocumented
route on the controller and give it a try"). Written on 2026-12-05 on branch
`design/syncbox-restore-613` from three read-only research passes of the same
day (the open web, public code, the local SDK copy). Status: **research, with
a probe plan; nothing in it was measured on a controller.** It does not
change the contract by itself: [`syncbox-restore-design.md`](syncbox-restore-design.md)
sections 2.7, DD11, DD13, OQ1 and RM14 were written before the owner's
answers and the coordinator amended them from this text; they are amended
again from the probe results. **Amended the same day after two adversarial
reviews of it and of the contract (the contract's 1.4):** a tenth probe, AP10,
the plan's second write, on a mixed scene (the first version had one write and
the contract's RM14 asked for a second without a plan); the agent's read
budget and the fact that a request blocks the bridge's one Lua thread (8.2);
the sensor route and the sun's margin reconciled with the contract (7.5, 10);
the command's direction stated as weak evidence, not as settled (1, D6); and
the Snap One library's local-time reading of the agent's sunrise (7.5). Where
this text and the contract differ, the contract governs.

**Markers.** [verified: SDK path] is a file under `~/c4-tools/reference/`
(`LV2` = `docs-driverworks-proxyprotocol-lightv2/source/includes/`, `API` =
`docs-driverworks-api/source/includes/`, `FUND` =
`docs-driverworks-fundamentals/source/includes/`, `KP` =
`docs-driverworks-proxyprotocol-keypad/source/includes/`) that the author
read for this document. [verified: Snap One library] is a file of
`~/c4-tools/drivers-common-public/`, read only and never vendored.
[code: path] is this repository. [reported: Sn] is a public source of
section 11, read by a research pass on 2026-12-05 and **not re-fetched by the
author of this document**; its trust letter is from the scale below.
[assumed] is neither documented nor measured. The probes of section 9 are
what turns [assumed] into a result. Placeholders as everywhere in this
repository: 10.0.2.143 bridge, 10.0.2.150 box, 0A1B2C3D4E5F box id,
001788fffe123abc bridge id; no scene name, device name, coordinate or
sunrise or sunset time of the house appears here.

**Trust scale for the public sources.** A = Snap One or Control4 text, or the
local SDK copy. B = shipped commercial vendor documentation (says what a
product does, not how). C = public code that claims real-hardware testing.
D = public code with no verification claim. Most of the public code found
is from the last months of 2026, much of it written with AI help, with few or
no stars, so even a "works on my controller" line stays a lead. E = second-hand: the page itself
could not be opened (HTTP 403, a bot wall) and only a search summary was
seen.

## Contents

- [1. Summary](#1-summary)
- [2. What the feature needs from the agent](#2-what-the-feature-needs-from-the-agent)
- [3. What is documented](#3-what-is-documented)
- [4. What is undocumented but evidenced](#4-what-is-undocumented-but-evidenced)
- [5. What is unknown](#5-what-is-unknown)
- [6. When a scene counts as active](#6-when-a-scene-counts-as-active)
- [7. Candidate routes, ranked](#7-candidate-routes-ranked)
- [8. Risks](#8-risks)
- [9. Probe plan for the house controller](#9-probe-plan-for-the-house-controller)
- [10. What the contract should assume until the probes run](#10-what-the-contract-should-assume-until-the-probes-run)
- [11. Sources and files read](#11-sources-and-files-read)

## 1. Summary

Every call a driver needs exists in some form. Finding the agent and sending
it a scene to activate rest on documented APIs and a documented command; the
file name and the two read requests are undocumented but shown by several
independent public projects; nothing public shows any of it running on the
house's OS (3.4.3).

| Need | Best route | Evidence | Settled by |
|---|---|---|---|
| Find the agent | `C4:GetDevicesByC4iName("control4_agent_adv_lighting.c4i")`, the first key is the agent's device id | The call is documented; Snap One's own library finds the Scheduler agent exactly this way; the file name is in three unrelated public projects, one of them checked against Director 3.3.3 and a read-only real controller, and in a 2017 file listing (S1, S2, S6, S8, S13) | AP1 |
| Which scenes are active | `C4:SendUIRequest(agent, "GET_SCENE_LIST", {})`, XML with one `scene_info` per scene: `scene_id`, `name`, `is_active`, `ramp_capable` | The reply's shape is read from a controller by an external client (S2); the same data over REST is polled for `is_active` by real integrations (S6, S7, S8); `SendUIRequest` to an agent is documented for the History agent and used by Snap One for the Scheduler. That Lua gets the same reply on 3.4.3 is [assumed] | AP4 |
| Which lights a scene holds | `C4:SendUIRequest(agent, "GET_SCENE", {SCENE_ID = n})`, `AdvScene` with each member's `device_id` and per-load target; second source `C4:GetProjectItems("AGENTS")` | S2, S5, S21 and S1's REST detail read these records; Lua access is [assumed] | AP5, AP2 |
| Activate a scene | `C4:SendToDevice(agent, "ACTIVATE_SCENE", {SCENE_ID = n})` | A documented agent command; four public drivers and tools send it from Lua and two clients over REST (S1, S3, S4, S5, S6, S7); two pyControl4 pull requests claim hardware over REST (the first by S1's author); S1 shipped it in a release on 2026-12-05. Acceptance from a third-party driver on 3.4.3 is [assumed] | AP9 and AP10, the only writes |
| Sunrise and sunset (A3) | `C4:SendUIRequest(scheduler agent, "GET_SUNRISE_SUNSET", {day, month, year})` | In Snap One's own library, local to Director, no internet; absent from the SDK pages | AP6 |
| Ambient light of a wall switch (A3) | the contract's connection route (DD24): a consumer connection of class `AMBIENT_LEVEL` bound in Composer to the device's ambient output, the reading arriving as the command `AMBIENT_LIGHT_LEVEL` | Nothing in the SDK; measured on this house's OS 3.4.3 by the owner's Modern Forms driver (its `ambient-pause-design.md`), which matches the binding names that one unverified repository shows (S18) | AP7 is a census of the devices' variables only |

**What changes in the contract's text.** (1) DD11(a), "a driver cannot learn
the agent or the scene id by any documented call", stays true only of the
word "documented": a documented call plus an undocumented file name does it
(section 7.1). (2) The "direction is ambiguous" worry of 2.7 is only
weakened by the SDK: `ACTIVATE_SCENE` and its siblings are listed as the
agent's own commands, which reads as "sent to the agent" (section 3, row D6),
but the section's introduction repeats the proxy page's text, so that is weak
evidence and the call's acceptance from a third-party driver is [assumed] until
AP9 and AP10; the same names also go from the agent to a full-ALS light, which
is the other direction. (3) DD13, "the SDK has no
sunrise or sunset getter", is true of the SDK pages and false of Snap One's
own code (section 7.5). (4) The old stance "the driver never activates an
Advanced Lighting scene" is overridden by A1 and A2; its side effect
remains and the return-to-scene design must say so (section 8.3).

**What to assume until the probes run** is section 10; the short form is
that every call is wrapped so that its failure leaves the Hue-only restore of
RD4 (1) to (3) exactly as already designed.

## 2. What the feature needs from the agent

The owner's answers, as they reach the agent (2026-12-05, #613):

- **A1.** Mixed scenes (Hue lamps plus Control4 loads): find out how a driver
  learns which scene is active and activates one, measure it, try it.
- **A2.** If a Hue scene or an Advanced Lighting scene that includes a device,
  zone or room the sync lights belong to is active when the room powers on
  or when someone clicks to start sync on a Navigator, capture it, and return
  to it when the room goes off after the film. If none was active: fade the
  sync lights out and leave them off on a bright day, fade to a mild warm
  white on cloudy days or after dark.
- **A3.** Bright or dim: optionally the ambient light sensors of Control4 wall
  switches and dimmers; otherwise the system's sunrise and sunset, dark from
  30 minutes before sunset to 30 minutes after sunrise.
- **A4.** The triggers are the room powering on or off and a sync enabled or
  disabled from a Navigator, not a film ending.

So the agent has to give the driver, at a trigger and without polling:

| Id | Need |
|---|---|
| N1 | The agent's device id, found by the driver (ids differ by project). |
| N2 | The scenes that are active at that instant, several at once being possible. |
| N3 | For each, whether it holds a device the sync lights belong to: the lamp's own Hue Light device, a zone or room light device that contains the lamp, or a Hue Scene device of such a group. |
| N4 | Later, at the room's off, a way to activate the captured scene. |
| N5 | Enough identity to notice that the captured scene was renamed or deleted during the film, so the restore can fall back to the Hue state. |
| N6 | Sunrise and sunset (A3), and optionally an ambient reading. |

## 3. What is documented

Everything here was read in the local SDK copy.

| Id | What the SDK says | Cite |
|---|---|---|
| D1 | An agent is a singleton, self-proxy driver outside the room structure; third-party agents exist from OS 3.1.3. A built-in agent such as this one is native and described nowhere else in the SDK | [verified: FUND 22_driver_agents/_1-DRIVERWORKSAGENTS.md] |
| D2 | Director refers to a first-party agent by a file name: the History agent's log line names the Navigation agent `control4_agent_navigation.c4i`, which suggests (and does not prove) the form `control4_agent_<x>.c4i` for the others | [verified: FUND 12.5_Events/_5-HISTORYEVENTNOTIFY.md] |
| D3 | `C4:GetDevicesByC4iName(name)` returns a table of device ids (OS 1.6.0); it must not run in OnDriverInit; its example is a light, so the page does not say whether agents are covered. `C4:GetDevices({C4iNames = "a.c4i,b.c4i"})` (2.10.0) returns a table keyed by device id, each value holding `driverFileName`, `deviceName`, `roomID` and more | [verified: API 25_proxy/_4-GetDevicesByC4iName.md; API 22_miscellaneous/_9-GetDevices.md] |
| D4 | `C4:GetProjectItems` takes the filter `AGENTS` (1.6.0) and returns XML; what that XML holds for scenes is not documented | [verified: API 22_miscellaneous/_17-GetProjectItems.md] |
| D5 | The Safe Usage table lists `GetDevicesByC4iName`, `GetDeviceVariables`, `GetProjectItems` and `SendToDevice` as NO before OnDriverLateInit; `RegisterDeviceEvent` is not in the table | [verified: API 22_miscellaneous/_25.2-SafeUsageTable.md] |
| D6 | The agent's commands, "Bound Call, aka SendToDevice in Lua", for "Navigators, Composer Programming and other services like Voice Control", each with an integer `SCENE_ID`: `ACTIVATE_SCENE` (always runs and fires its events, even if the scene is already active), `DEACTIVATE_SCENE` (always activates the scene named as the Toggle ID, so a scene with no Toggle scene has no real off), `TOGGLE_SCENE` (activates the scene if inactive, otherwise its toggle scene), `RAMP_SCENE_UP`, `RAMP_SCENE_DOWN`, `STOP_RAMP_SCENE`. The section's introduction is a copy of the proxy page's text ("the Proxy supports"), so it is weak evidence that a third-party driver is meant to send them | [verified: LV2 45_Light_V2_advanced_lighting_scene/_4-AsyncCommands.md, _4.1 to _4.5] |
| D7 | `C4:SendToDevice(idDevice, command, tParams)` sends a command message to the specified driver (1.6.0, not in OnDriverInit); the documented example addresses a light | [verified: API 32_serial_network_device/_19-SendToDevice.md] |
| D8 | The agent's events: Scene Activated = scene id times 5, Deactivated +1, All Members 100% +2 and All Members 0% +3 (these two not exposed to Composer), Scene Invoked +4 (fires whenever the agent is told to activate, also when already active). The page says events can be used "for Composer Programming or other drivers"; it prints the Activated id with a typo, the other four fix it | [verified: LV2 45_.../_3-Events.md, _3.1 to _3.5] |
| D9 | The agent "does not currently have any enabled variables" | [verified: LV2 45_.../_2-Variables.md] |
| D10 | `C4:RegisterDeviceEvent(deviceID, eventID)` (2.9.0) registers for another driver's event; Director then calls the global `OnDeviceEvent(firingDeviceId, eventId)`, which carries no payload; the page says the API is meant for two drivers made in support of each other. `UnregisterDeviceEvent` and `UnregisterAllDeviceEvents` undo it | [verified: API 7_event/_5-RegisterDeviceEvent.md, _4.1-OnDeviceEvent.md, _6-UnRegisterAllDeviceEvents.md, _7-UnRegisterDeviceEvent.md] |
| D11 | `C4:SendUIRequest(id, request, tParams)` (2.9.0) sends a request to another driver by proxy or protocol id, needs a table (an empty one when there is nothing to send), and returns XML; the receiving driver must implement `UIRequest`. Its one documented use on a native agent: before OS 3.4.0 drivers sent `RECORD_HISTORICAL_EVENT` to the History agent this way to get the event's UUID back | [verified: API 22_miscellaneous/_36-SendUIRequest.md; FUND 12.5_Events/_5-HISTORYEVENTNOTIFY.md] |
| D12 | Load order matters between a driver and an agent: a registration with the History agent fails when the driver's late init ran first, and the API retries every 30 seconds | [verified: API 7_event/_5.2-RegisterEvents.md] |
| D13 | Reduced ALS, which the Hue Light and Hue Scene drivers declare: the agent sends each member its own `SET_BRIGHTNESS_TARGET` and `SET_COLOR_TARGET`; the driver sees no scene id and no marker that a scene sent them. Three pages describe the ramp commands differently (the contract's 2.7 already says so) | [verified: LV2 45_.../_1.3-REDUCEDALSSUPPORT.md; LV2 5_light_v2_capabilities/22-REDUCEDALSSUPPORT.md; LV2 10_light_v2_commands/_1.5-SETBRIGHTNESSTARGET.md, _9.6-SET_COLOR_TARGET.md; code: `src/hue_light/driver.xml` 184, `src/hue_scene/driver.xml` 144] |
| D14 | Full ALS (`advanced_scene_support`): the driver gets a `PUSH_SCENE` XML (its schema is in no local file) when it comes online and must implement `ACTIVATE_SCENE`, the ramp commands and `STOP_SCENE_RAMP`; the pages disagree on whether the capability is dynamic (contract 2.7) | [verified: LV2 45_.../_1.2-ADVANCEDSCENESUPPORT.md; LV2 5_light_v2_capabilities/_1.2-ADVANCEDSCENESUPPORT.md] |
| D15 | ALS watches member lights through their level and colour notifies; flooding `LIGHT_LEVEL` makes scene tracking inaccurate; "the same colour" is decided by `color_trace_tolerance` (default delta 1.0, CIELab since 3.3.1) | [verified: FUND 27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md; LV2 5_light_v2_capabilities/_13.5-COLORTRACETOLERANCE.md] |
| D16 | The Scheduler agent API creates daily events at sunrise or sunset with an offset of up to 360 minutes, "based on data provided by Director"; they are programming events and the pages name no callback to the creating driver | [verified: API 28_scheduler_agent_add_event/_6-AddDailySunriseOffsetEntry.md, _9-AddDailySunsetOffsetEntry.md; API 27_scheduler_agent/_1-Overview.md] |
| D17 | The project's `Latitude` and `Longitude` are readable (`C4:GetProjectProperty`, 3.0.0), and Director derives sunrise and sunset from the project's location | [verified: API 24_properties/_2-GetProjectProperty.md; FUND 28_api_specific_info/_1-GEOLOCATION.md] |
| D18 | The keypad `BUTTON_LINK` binding: commands `DO_PUSH`, `DO_CLICK`, `DO_RELEASE`, `REQUEST_BUTTON_COLORS`, `SET_BUTTON_COLOR`; notifications `BUTTON_COLORS`, `MATCH_LED_STATE` | [verified: KP 62_keypad_button_link_bindings/_1-KEYPADBUTTONLINKBINDINGS.md] |
| D19 | **Absent**: no SDK page mentions ambient light, illuminance or lux data of a Control4 switch or dimmer, and no light_v2 variable carries one | [verified by absence: all eight SDK repositories; LV2 30_Light_v2_variables/_0-HEADER.md] |
| D20 | **Absent**: any request that lists scenes, any variable or call that names the active scene, and the content of the agent's project XML | [verified by absence in the same files] |

The SDK's own Snap One helper library shows the same lookup and request
pattern for a first-party agent, in code that is not in the SDK pages:
`IsDayTime` finds the Scheduler agent with `next(C4:GetDevicesByC4iName(
"control4_agent_scheduler.c4i"))` (a comment names id 100100), then asks it
`C4:SendUIRequest(agent, "GET_SUNRISE_SUNSET", {day, month, year})` and reads
the `sunrise` and `sunset` elements' `hour` and `minute` out of the XML
reply [verified: Snap One library `global/lib.lua` 1565 to 1599]. The same
library finds a third-party-format agent by its `.c4z` name
(`recentlyplayed-agent.c4z`) [verified: Snap One library `global/msp.lua`
1417]. This shows that a Lua driver can look a first-party agent up by file
name and send it a UI request on the Director versions that library
targets; it does not say which OS. The library compares the reply's hour and
minute with the controller's local clock (`os.date('*t')`'s hour and minute),
so it treats the agent's sunrise and sunset as local time, a hint of the
convention that AP6 confirms or not on 3.4.3; the contract's own calculation
works in epoch seconds and has no such question (contract DD13).

## 4. What is undocumented but evidenced

Each row says what was found and where; the trust letter is the scale at the
top. The same facts often appear in several projects; "independent" means no
shared author or template.

| Id | Finding | Sources | Trust |
|---|---|---|---|
| F1 | The ALS agent's file name is `control4_agent_adv_lighting.c4i`. A group-lighting driver finds the agent with `C4:GetDevicesByC4iName` inside a protected call, takes the first id and falls back to an id the dealer typed into its settings; a Rust client for Director checks the name against Director 3.3.3 and a read-only real controller; a Home Assistant integration's tests and a pyControl4 pull request see the string `control4_agent_adv_lighting` (no extension) as a REST item's `proxy` field, the pull request on an OS 4.2.1 controller; a 2017 listing of a controller's `/mnt/internal/drivers` shows the OS 2.x agents as compiled `.c4l` files, among them `control4_agent_adv_lighting.c4l`, `control4_agent_lightingscenes.c4l` (the older Lighting Scenes agent) and `control4_agent_light_properties.c4l` | S1, S2, S6, S8, S13 | C/D, three independent projects; the 2017 list D |
| F2 | Agent ids differ by project (the Scheduler's is 100100 in a comment of Snap One's library and in sample projects); never hardcode one | S6, S20 | C/D |
| F3 | Activating: `ACTIVATE_SCENE` with `SCENE_ID` sent to the agent's own device. Shipped in a group-lighting driver's release of 2026-12-05 (it holds its own light-following for five seconds first, because a scene sets every light where it wants it), in a voice-shortcut driver, in an occupancy driver (hardware still listed as open in its README) and in a command-line tool marked unverified; over REST as a `POST` of the same command to the agent's item by a Homebridge plugin and by two pyControl4 pull requests, 63 ("verified on a controller with 16 scenes", by the author of S1) and 74 ("works against my OS 4.2.1 CORE3 controller", by another) | S1, S3, S4, S5, S6, S7 | C for the REST claims, D for the Lua uses |
| F4 | Semantics of activation, from pull request 74: it is asynchronous and returns before the ramp ends, so `is_active` can lag; `DEACTIVATE_SCENE` releases the scene and does not give the loads back the levels they held before | S6 | C |
| F5 | Reading the list: the agent answers a request `GET_SCENE_LIST` with one `scene_info` element per scene holding `scene_id`, `name`, `is_active` and `ramp_capable`; `GET_SCENE` answers an `AdvScene` element with the members. An external client drives the agent through Director's `SendToDevice` with a device command and reads the synchronous reply (its comment: which scenes are on is the agent's to say). The REST list returns the same data as JSON with extra fields `full_on`, `full_off`, `user_defined` and `lock_loads`. A voice-shortcut driver reads `scene_info` in Lua after `SendUIRequest` and says it saw `GET_SCENE_LIST` "on OS 4.3", but its only test is a fake reply | S2, S3, S6 | C for the shape, D for the Lua path |
| F6 | The Lua path is contested: the group-lighting driver states "a driver cannot ask the controller for its scenes" and reads them in a Composer tab through REST instead (probably meaning "no documented way"); an occupancy driver tries `GET_SCENES`, `GET_SCENE_LIST` and `GET_ALL_SCENES` by `SendUIRequest` and says the answer "may come back empty" | S1, S4 | D |
| F7 | Real clients poll `is_active` from the REST list (`/api/v1/agents/advanced_lighting`); the Home Assistant fixture shows `true` on both a scene and its "(Toggle)" companion | S6, S7, S8 | C/D |
| F8 | Composer creates a companion scene named "<name> (Toggle)" at the scene id plus one; it reports the same `is_active` as its base scene; a toggle id of 65535 means "none"; scene ids are integers from 0 | S6, S8, S2 | C/D |
| F9 | The project XML: agent items (type 9) keep their data in an escaped `state` element that for this agent holds `AdvScene` records (`name`, `scene_id`, `toggle_id`, `is_active`) with `all_members`, each `AdvSceneMember` holding `device_id`, `track_lvl` and `all_elements` of `element` (`delay`, `level`, `levelEnabled`, `levelRate`, `colorEnabled`, `colorX`, `colorY`, `colorMode`, `colorTemperature`), as parsed from a saved project file. That Lua's `C4:GetProjectItems("AGENTS")` includes the `state` is [assumed] by everyone who uses it; the only public fixtures hold just the Scheduler agent. A member's `device_id` is the light's proxy item id | S1, S2, S5, S21 | C/D |
| F10 | Events from the agent: no public project shows a working registration against it. An occupancy driver has the id arithmetic of D8; one reading of its code finds no registration call, another that it registers scene ids 0 to 199 for ten minutes to learn the scenes by listening, and either way it publishes no result. The delivery of a device event across vendors on a live Director is shown for a relay driver | S4, S9 | D for the agent, C for the mechanism |
| F11 | Identity of an active scene is unpublished but possible: commercial drivers read each scene's "current state", cache the list and offer a "Refresh Advanced Lighting Scenes" action, list only scenes that have a Toggle scene, switch relays when a scene is active, and activate or deactivate a scene from outside; another creates, renames and removes scenes in the agent on commissioning (so the agent can also be written, which this feature never does) | S11, S14 | B |
| F12 | Full ALS from the public side: the agent pushes each scene's id and elements to a full-ALS light as `PUSH_SCENE` (parameters `SCENE_ID`, `ELEMENTS`, `FLASH`, `IGNORE_RAMP`, `FROM_GROUP`) and sends it `ACTIVATE_SCENE`, the ramp and stop commands; the undocumented names `CLEAR_ALL_SCENES`, `PUSH_SCENE`, `REMOVE_SCENE`, `ALL_SCENES_PUSHED` are listed in an issue of the SDK's own repository, which Snap One's staff answered with "needs Engineering" before archiving the repository; an ESPHome driver's ALS support is "verified against a real ESPHome bulb". Reduced-ALS drivers never see ids | S10, S17, S19 | C |
| F13 | The REST interface: `GET /api/v1/agents/advanced_lighting` and `.../{scene_id}` list scenes and members with a bearer token; `POST /api/v1/items/<agent>/commands` sends commands. A Lua driver has no token: pyControl4 gets one from the cloud, and one public library mints one from the controller's own auth broker by sending headers that imitate a technician's certificate (unverified on hardware by its own pull request) | S1, S6, S7, S16 | C/D |
| F14 | A Control4 scene has the programming events Is Invoked, Becomes Active and Becomes Inactive for the dealer; it tracks each load as Don't Track, Is Off, Is On, On At Level or At Scene Final Level, and is Active when All or Any of the tracked loads match; the Composer docs say each scene has read-only length variables (a possible enumerator, [assumed]) | S12, S14 | A (the dealer page), E (the forum summaries) |
| F15 | Release notes of OS 4.0 name ALS tracking fixes when the brightness preset changes (LIGHT-4147, LIGHT-3877) and "Implement New OnDataFromDriver notifications" for the agent (LIGHT-3655); the notes list OS 3.4.3 as "bug fixes and Advanced Lighting scene toggle change" (2024-11-20), without saying what the change is. The house runs 3.4.3 | S15 | A (title lines only) |
| F16 | Sunrise and sunset: besides S20, a lighting helper's repository names wired and wireless ambient-light bindings (`AMBIENT_LEVEL`, `AMBIENT_LEVEL_COMPANION`) and a command `AMBIENT_LIGHT_LEVEL` with `GROUP` and `LEVEL`; a commercial ambient light manager exists as a separate driver | S18, S11 | D, B |

**Licences.** S1 and S3 are AGPL-3.0; S2 and S17 declare none
(NOASSERTION); S4 and S8 have none; S5, S7 and S16 are MIT; S9 and S21 are
Apache-2.0. This repository is Apache-2.0 and never vendors any of them: the
document cites and paraphrases, and quotes only identifiers (command names,
parameter names, a file name), which are facts of Control4's interface and not
a project's expression. Section 8.5 says what that means
for the build.

## 5. What is unknown

| Id | Unknown | Settled by |
|---|---|---|
| U1 | Whether the file name and the lookup work on OS 3.4.3, and what `GetDevicesByC4iName` returns as the value | AP1 |
| U2 | Whether the project XML of `AGENTS` lists the agent and holds its scenes, members and `is_active`, and whether `is_active` there is live or a design-time snapshot | AP2 |
| U3 | Whether `GetDeviceVariables` or `GetDeviceData` of the agent list anything (the per-scene length variables of the dealer page, a scene enumerator) | AP3 |
| U4 | Whether Lua's `SendUIRequest` to the agent answers `GET_SCENE_LIST` and `GET_SCENE` on 3.4.3, with the shape of F5, and how long a call takes | AP4, AP5 |
| U5 | Whether a member's `device_id` equals our Hue Light proxy id (the protocol id plus one on the house, "not a rule", [code: `docs/edge-cases-control4.md` 5.1, hardware]) or something else | AP5 |
| U6 | Whether a registration for the agent's events is delivered to `OnDeviceEvent`, for which offsets (0 to 4), in what order, and how far `is_active` lags the events | AP8 |
| U7 | Whether a scene activated by Control4 itself and one activated by a driver's `SendToDevice` behave the same: events, the members' commands, `is_active`, the time it takes | AP8 against AP9 |
| U8 | Whether ALS tracking calls a scene of Hue lamps active after our driver's lamps report the scene's level and colour temperature (the colour tolerance question of the contract's L37), or leaves it inactive | AP9 |
| U9 | What the OS 3.4.3 "Advanced Lighting scene toggle change" is, and whether it changes `DEACTIVATE_SCENE`, `TOGGLE_SCENE` or the companion scenes | not probed; AP4 shows the companions as they are |
| U10 | Whether scene ids survive a Director restart and a project restore unchanged, and whether a deleted scene's id is ever reused | not probed; the capture stores id and name and checks both (section 10) |
| U11 | Whether the Scheduler agent answers `GET_SUNRISE_SUNSET` on 3.4.3, in which time convention, and whether it agrees with the contract's own solar calculation | AP6 |
| U12 | Whether any Control4 dimmer or switch of the house exposes an ambient light variable, and its unit and rate | AP7 |
| U13 | Whether Snap One's terms say anything about a third-party driver using an undocumented agent request. No statement was found in the SDK pages; this is not legal advice and not a probe's question | the owner |

## 6. When a scene counts as active

The capture of A2 needs "a scene is active", and Control4 defines that
(F14): each load of a scene is tracked in one of five modes, and the scene is
Active when all of its tracked loads, or any one of them, match, by the
dealer's choice. Several consequences for the design:

- `is_active` is a **tracking-based, dealer-configured answer**, not "the last
  scene someone invoked". A scene whose loads are all Don't Track may never
  read active; a scene invoked and then changed by hand by one load reads
  inactive; two overlapping scenes can both be active; a scene and its
  "(Toggle)" companion read the same (F8), so the companions are skipped when
  scenes are counted.
- Hue lamps take part by reporting level and colour through the light_v2
  proxy; the colour match uses `color_trace_tolerance` (D15). Hue stores xy
  in the lamp's gamut and colour temperature in whole mirek, so a scene's
  stated colour and the lamp's reported colour can differ slightly
  (`docs/c4-lighting-guidelines.md` departure D8, L37, L63): a colour scene of
  Hue lamps may never read active (U8). Forum reports of a scene stuck
  Inactive when a light caps at 90 percent against a 100 percent target are
  second-hand (E).
- Activation is asynchronous (F4) and the tracking follows the lamps' own
  reports, so `is_active` can lag an activation by the ramp and the Hue
  round trip. A capture taken the instant a room powers on, when programming
  may be activating its scene in the same second, can read the scene as
  inactive. The capture needs a settle rule that AP8 and AP9 measure (the
  scene's ramp and the Hue round trip are the likely floor, [assumed]). The
  opposite error is as real: a read taken a second or more after the first
  signal, as in the followed-room wiring, can find the Watch scene already
  active and the scene before it already inactive; the contract's answer is to
  read once and keep a scene only if its targets agree with the lamps' views as
  of the trigger (its DD29), not to wait.
- A scene can stay active while a Hue lamp changes: Hue ends its own scene on
  a per-lamp change, but the Control4 scene's tracking is separate and
  re-evaluates from the lamps' reports (contract 2.7, [assumed]).
- A mixed scene's non-Hue loads report through their own drivers; the sync
  never touches them, so a scene that mixes Hue lamps and Control4 dimmers
  can read active at the capture and still be fully right at the end.

## 7. Candidate routes, ranked

Rank is by the strength of the evidence that the route works for a Lua
driver on the house, then by cost. A "no" is a route this feature does not
take whatever the probes say.

### 7.1 Finding the agent (N1)

| Rank | Route | Why | Cost and risk | Probe |
|---|---|---|---|---|
| 1 | `C4:GetDevicesByC4iName("control4_agent_adv_lighting.c4i")`, take `next(table)` | Documented call, the pattern Snap One uses for the Scheduler; the file name from three independent projects and a 2017 listing (F1); the first key is the id in Snap One's own use | Name or `.c4i`/`.c4l` form on 3.4.3 [assumed]; not in OnDriverInit (D3, D5); the lookup is done at a trigger, never cached across a restart | AP1 |
| 2 | `C4:GetDevices({C4iNames = "control4_agent_adv_lighting.c4i"})` | Documented (2.10.0), gives `driverFileName` and `deviceName` as a cross-check | Same name dependence | AP1 |
| 3 | Read the type-9 items of `C4:GetProjectItems("AGENTS")` and take the one whose `c4i` or `config_data_file` holds `adv_lighting` | The machine tells its own name, which settles rows 1 and 2 if they fail | A large string; whether native agents are listed [assumed] | AP2 |
| no | Ask the dealer to type the id into a property (what S1 offers as its fallback) | Works anywhere | A click, against the owner's rule of no manual steps; a fallback for a controller where 1 to 3 fail, decided then | none |

### 7.2 Reading which scenes are active (N2)

| Rank | Route | Why | Cost and risk | Probe |
|---|---|---|---|---|
| 1 | `C4:SendUIRequest(agent, "GET_SCENE_LIST", {})` once at each trigger | One call, the live `is_active` of every scene; the reply shape is read from a controller (F5); the request pattern is documented for another agent (D11) and is Snap One's own for the Scheduler | The Lua path on 3.4.3 is [assumed] (F6 contests it); an XML string to parse; latency unknown; `is_active` is tracking-based (section 6) | AP4 |
| 2 | `C4:GetProjectItems("AGENTS")`, the agent's `state` | Same records (F9), no request name to guess | Whether Lua's output has the `state`, and whether its `is_active` is live, are [assumed]; the XML can be large | AP2 |
| 3 | Events: `C4:RegisterDeviceEvent(agent, scene*5 + k)`, `OnDeviceEvent` | Documented ids (D8); no polling; delivery across vendors is shown (F10) | Needs the scene ids first (rank 1 or 2); event-sourced, so a scene that was active before the driver started is never heard; delivery from this agent untested. A supplement for a settle window and for learning the lag, not a source of truth | AP8 |
| 4 | Compare each member lamp with the scene's per-load targets, as S1 does (its tolerances: level within 2, colour temperature 3 percent, xy 0.02, read after the lights have stopped changing for a few seconds) | Answers where the agent says inactive because of the dealer's tracking choice or the colour tolerance | Needs member and target data (7.3) and the lamps' state (a non-Hue member's through its light_v2 proxy variables, Light State 1000 and Brightness 1001 [verified: LV2 30_Light_v2_variables/_0-HEADER.md]); re-implements the agent's tracking and drifts from it; heavy | AP5 supplies the data |
| 5 | A `BUTTON_LINK` per scene bound in Composer, `MATCH_LED_STATE` as the scene's state | Control4's own way of showing a scene on a keypad (D18) | One binding per scene by the dealer; what the scene sends on that link is [assumed] | none |
| 6 | Dealer programming: "Becomes Active" runs a Hue Bridge action that records the scene | Documented, always works | Per-scene wiring by hand; the opposite of automatic. The pattern the manual may mention beside the event Lights Put Back | none |
| no | Full ALS (`advanced_scene_support`): `PUSH_SCENE` gives the driver the scene ids | Learns ids without a request | A static capability (a controller reboot on OS 3.x, contract 2.7), the driver must then run multi-element scenes and the scene commands itself; every owner's lights change; far bigger than the feature | none |
| no | REST `GET /api/v1/agents/advanced_lighting` | The richest data (F13) | Needs a bearer token a driver does not have; the cloud route breaks "no internet reliance"; the technician-certificate header trick is an identity spoof of the controller's auth broker (section 8.6) | none |

### 7.3 Which lights a scene holds (N3, N5)

| Rank | Route | Why | Cost and risk | Probe |
|---|---|---|---|---|
| 1 | `C4:SendUIRequest(agent, "GET_SCENE", {SCENE_ID = n})`, the `AdvSceneMember` elements | One scene's members and per-load targets (F5, F9); the same record as the REST detail | Lua path [assumed]; a member's `device_id` is the light's proxy id by the public code (F9), ours by the house's id rule if U5 confirms | AP5 |
| 2 | The agent's `state` in `GetProjectItems("AGENTS")` | All scenes in one read | As 7.2 rank 2 | AP2 |

A scene is relevant to a sync when one member's id is the proxy of the sync
lamp's Hue Light device, of a zone or room light device whose Hue group
contains the lamp, or of a Hue Scene device of such a group; deciding the
exact set is the contract's, and the registry already knows the groups. Store
the scene's id and name with the capture (N5): the restore checks that the
id still answers with the same name before it activates anything.

### 7.4 Activating a scene (N4)

| Rank | Route | Why | Cost and risk | Probe |
|---|---|---|---|---|
| 1 | `C4:SendToDevice(agent, "ACTIVATE_SCENE", {SCENE_ID = n})` | A documented command (D6) with six public users (F3), two pull requests with hardware claims over REST | Acceptance from a third-party driver on 3.4.3 [assumed]; every member is re-driven (8.3) | AP9 |
| no | `DEACTIVATE_SCENE` as an "undo" | The SDK says it activates the toggle scene; pull request 74 says it does not restore levels (D6, F4) | Not a restore. The put-back activates the captured scene and never deactivates the sync's | none |
| no | `TOGGLE_SCENE` | Only meaningful when the scene is active: it then activates the toggle scene | Wrong semantics for a put-back | none |
| no | A `BUTTON_LINK` `DO_PUSH` on a binding made to the scene | Control4's keypad way | One Composer binding per scene | none |
| no | REST `POST .../commands` | Same command as rank 1 | Needs the token (7.2) | none |

### 7.5 Sunrise, sunset and a sensor (N6, A3)

**Sun.** The contract's DD13 computes sunrise and sunset from the project's
latitude and longitude, because the SDK pages have no getter. Snap One's own
library has one: the Scheduler agent answers `GET_SUNRISE_SUNSET` (the
parameters are `day`, `month` and `year`; the reply's `sunrise` and `sunset`
elements each hold an `hour` and a `minute`) [verified: Snap One library
`global/lib.lua` 1565 to 1599]. It is local to Director, uses the project's
location, needs no internet and returns the times Control4's own programming
uses, which is what "the system's sunrise and sunset" in A3 asks for. Rank 1
behind AP6; the DD13 calculation stays as the fallback and as AP6's
cross-check. A3's window is "dark from 30 minutes before sunset until 30
minutes after sunrise", which the contract carries at 30 minutes both ends
(the first version had 60). That the Scheduler agent answers on 3.4.3, and in
which time convention the hour and minute are, is [assumed] until AP6; the
library's own use (section 3) reads them as local time.

**Sensor.** The SDK says nothing (D19), but the contract does not wait on a
variable: it reads the sensor through a connection (DD24), the one route
that the owner's Modern Forms driver measured on this house's OS 3.4.3 (a
consumer connection of class `AMBIENT_LEVEL`, bound in Composer to the wall
device's ambient output, the reading arriving as the command
`AMBIENT_LIGHT_LEVEL` with `GROUP`, `LEVEL` and `TARGET`), which also matches
what one unverified repository (F16) names and what a commercial separate
driver implies. AP7 is therefore a census of the variable names of the house's
Control4 dimmers and switches, and nothing depends on its result: a variable
that reads like an illuminance would be a second route, never a replacement
for the connection. A sensor beside the sync's own lights reads the sync (the
contract's DD1 and DD2 caution), so a Control4 sensor is only useful read
before the stream, and a dim reading counts only while it is recent (DD24).

## 8. Risks

### 8.1 OS 3.x against 4.x

- Every API above is documented from an OS far below 3.4.3: `SendToDevice`
  and `GetProjectItems` 1.6.0, `GetDevicesByC4iName` 1.6.0, `GetDeviceVariables`
  2.8.0, `SendUIRequest` and `RegisterDeviceEvent` 2.9.0, `GetDevices` and
  `GetDeviceData` 2.10.0. The agent's behaviour is native and not versioned
  by the SDK.
- The public evidence is from OS 4.2.1 and 4.3 (S1, S3, S6), Director 3.3.3
  as a virtual Director (S2) and OS 2.x for the file list (S13). Nothing is
  from 3.4.3. The OS 4.0 release notes mention ALS changes and list OS 3.4.3 as
  having an "Advanced Lighting scene toggle change" (F15) whose content is
  unknown. The house is the only place that counts,
  and a tester on 4.x needs the same probes.
- The agent file may be a compiled `.c4l` on some OS versions (F1, S13): AP1
  tries both spellings.
- Any build that uses these calls reads the answer defensively (protected
  calls, a shape check, a timeout) and degrades to the Hue-only restore, and
  records the OS at which it was last verified in its manual.

### 8.2 Composer and Director behaviour

- Load order: an agent can start after a driver's late init (D12). A lookup
  made at a trigger (a room powering on, a click) is long after every late
  init and sidesteps it; nothing may look up or register at OnDriverInit
  (D3, D5), and a registration made early needs a retry.
- Composer creates "(Toggle)" companions and their ids; the dealer's
  tracking choices (section 6) decide `is_active`; a dealer can rename,
  delete or re-create a scene at any time. Scene ids and names are the only
  identity (N5, U10).
- A project restore or a replaced controller can renumber everything; the
  capture's id-and-name check turns that into a Hue-state restore, never a
  wrong scene.
- The dev build's `C4` is a proxy table (the timer guard, `docs/dev-loop.md`):
  the probes call methods with the colon, inside closures, which is the form
  the guard documents.
- A request to the agent is synchronous and its latency is unknown (AP4
  measures it). Ask only at a trigger, never in a loop and never while the
  Hue stream or a sync is starting. **A synchronous request blocks the
  bridge's one Lua thread, which also runs the lights, the event stream and the
  scenes, and a call cannot be interrupted**, so a time budget can be checked
  only between calls. The reads at a capture are one `GET_SCENE_LIST` and one
  `GET_SCENE` per active, non-companion scene, so their number grows with the
  scenes that tracking reads active (a scene tracked "Is Off" can leave dozens
  active, section 6); the contract bounds them (cached members, a cap on the
  reads, a budget, a skip after a slow call: its DD29) and AP4 records the
  latency of each call and of a full capture's worth, which is what sets those
  numbers.
- Registering for events: no limit is documented. AP8 registers five ids per
  scene; run it for the test scene first and for every scene only after
  that. This repository's own `Watch Events` allows 64 ids a call, a guard of
  ours.

### 8.3 What activating a scene does (the side effect the old stance avoided)

`ACTIVATE_SCENE` always runs, even for an active scene (D6). So at the room's
off the put-back:

- re-drives **every** member, Hue lamps and Control4 dimmers and other
  drivers' lights alike, including a dimmer someone changed during the film;
- fires the scene's **Is Invoked** and **Becomes Active** events (D8), so any
  Composer programming bound to them runs again, including virtual-light
  extenders that drive blinds, relays and contacts from a scene; the manual
  must say so;
- reaches our own Hue members as ordinary per-lamp `SET_BRIGHTNESS_TARGET` and
  `SET_COLOR_TARGET` commands (D13), which the bridge sees as the "words"
  that cancel an automatic recall (the contract's 2.5): the restore has to
  recognise the burst it started itself and must not take it for a later
  command or for a new capture;
- ends any Hue scene that covers those lamps, since Hue ends a scene on a
  per-lamp change (`docs/design.md` 1065 to 1068; V11 of
  `docs/smart-scenes-research.md`): the Hue app
  shows no active scene afterwards, where a Hue recall would show one;
- is asynchronous (F4): `is_active` and the lamps arrive after the call.

At the room's off the put-back also meets Control4's own room-off
programming, which usually turns lights off in the same second. Whether the
scene returns before, after or against it is a contract question (A4), not an
interface one; it is noted here because the interface cannot order the two.

### 8.4 The meaning of "active"

Section 6: tracking-based, dealer-configured, lagging, shared with the
companion scene, possibly never true for a Hue colour scene. A capture that
depends on `is_active` alone misses scenes the dealer left untracked and
those a colour tolerance blocks. Route 4 of 7.2 covers them at a cost; whether
to build it is decided after AP9's tracking result (U8).

### 8.5 Licensing and policy

- AGPL-3.0 code (S1, S3) must not enter this repository, even rephrased
  closely: the build is written from the SDK's command names and the
  contract, with the file name, request names and element names as the only
  borrowed facts. Repositories with no licence (S4, S8) or an undeclared one
  (S2, S17) are read-only references.
- Snap One's documentation and library are paraphrased and cited, never
  copied (the project's licensing rule); the AP6 request is our own text
  built from the library's request name and field names.
- Using an undocumented request is a support and compatibility risk, not a
  known licence breach: no SDK page restricts it (U13). A shipped feature
  that relies on one can break with an OS update, so it must fail soft, say
  so in the manual, and carry the OS it was verified on.

### 8.6 Security

- No probe and no feature may use the REST interface's token routes. The
  public library that mints a controller token by sending headers that
  imitate a technician's certificate to the auth broker on the controller
  (S16) is an identity spoof; it is not used, not run read-only either, and
  flagged here so nobody tries it. The cloud route breaks the owner's rule
  of no internet reliance.
- A REST read with the token of a technician's own Composer session would be an
  independent cross-check of AP4 and AP5; it is not in the plan, the owner
  would decide it knowingly, and never through the header trick above.
- Probes run only through the signed dev loop or the Windows session's Lua
  window, on a `--dev` build, and print nothing they read to anywhere but the
  private shipped log.

### 8.7 Private data

AP2, AP3 and the raw-head lines of AP4 and AP5 can print scene and device
names; AP6 prints two numbers that place the house within a few degrees.
The lines go to the shipped log, `build/dev/driver.log`, which is gitignored
and private; they are never pasted into an issue, a Discussion or a document
(reports use "Test Scene", "scene A", and "sunrise before sunset").

## 9. Probe plan for the house controller

Ten probes, AP1 to AP10, numbered in the order they run: seven read-only
(AP1 to AP7), one that only listens (AP8), and **two writes, AP9 and AP10**,
each gated on the reads and the second on the first. They are RM14 of the
contract. (The first version of this plan had nine probes and one write, and
the contract's RM14 then asked for a second activation, of a mixed scene, with
no probe, no gate and no chunk; AP10 is that activation planned.) Nothing here
runs from a shipped feature; the probes are development-build chunks that the
coordinator may keep under `tools/probes/` beside P8 to P12. **They run before
the contract's PR merges whenever the owner is free** (contract 6.5 step 5), and
`Run Lua`, which most of them need, is a prerequisite that the coordinator
builds first.

### 9.1 What reaches the controller

`tools/devctl.py run` queues **signed named commands** for the bridge; it does
not run free-form Lua. At the commit this was written, `Run Lua`, the command
that would run a chunk, is only specified (`docs/syncbox-probes.md` section
2.1) and is not in `src/hue_bridge/bridge/devtools.lua`. So there are three
ways to run a probe on a `--dev` build, and the snippets below work with the
last two:

1. **`Probe Call`, today, no code**: one C4 method by name, arguments a JSON
   array, the result dumped into the shipped log
   (`tools/devctl.py run "Probe Call" Fn=<method> 'Args=[...]'`). It
   expresses AP1, AP3, AP4, AP5, AP6 and AP9's send as one-liners, but parses
   nothing and guards nothing; each probe lists its form.
2. **`Run Lua`**, once the coordinator adds it (the handler is written out in
   `docs/syncbox-probes.md` 2.1): `tools/devctl.py run "Run Lua" Name=ap4
   Scene=9 Code="$(cat chunk.lua)"`; every `Key=Value` reaches the chunk as a
   string in `PROBE_PARAMS`.
3. **The bridge's Lua command window in Composer**, driven by the Windows
   session with the brief of `docs/syncbox-probes.md` 2.2; works today. A
   line `PROBE_PARAMS = { Scene = "9" }` goes above the chunk.

Conventions are those of `tools/probes/`: `PROBE_PARAMS` read once and
cleared, every line starts `probe AP<n>`, values from other drivers are
printed with control characters and the backslash as `\ddd`, long values in
numbered pieces of 700 bytes. Everything runs **on the bridge** (the driver
file `hue_bridge.c4z`), where `print` is shipped by the dev loop.

**Preconditions**, in order, all one-time:

1. A dev build is on the house: it runs a release-built prerelease today
   (`deploy/house.yaml`, v2.0-beta.8, build 760), so `tools/build.sh --dev`
   is served with `python3 -I tools/serve_install.py` and installed in place
   by the Windows session (`docs/dev-loop.md`). No `<capabilities>` change
   (unless the commit also makes one), so no reboot; record it with
   `deploy.py record --no-manifest`.
2. `tools/devserver.py` runs; `tools/devctl.py status` shows the loop talking
   and the key matching; `tools/devctl.py pin` so that no reload cancels a
   probe's timers while the probes run (`unpin` after).
3. **The test scene**, made by the Windows session in Composer under the
   standing approval and removed by it afterwards: an Advanced Lighting scene
   named uniquely (here "Test Scene"), with exactly **one** member, one Hue
   Light in a room nobody is in, set to a level and a colour temperature
   that differ from the lamp's present state (so the scene is inactive now
   and the colour tolerance of U8 is exercised), tracking "At Scene Final
   Level", Composer's toggle companion left as Composer makes it. The session
   also reads the scene's programming events (Is Invoked, Becomes Active,
   Becomes Inactive) and reports whether anything is wired to them; AP9 does
   not run if something is. The lamp's state is read and noted before AP9
   (`Lights Report`, or the Hue Light device's own log).
4. `tools/devctl.py set "Debug Mode" On` on the bridge for the AP9 window so
   the Hue Light driver's per-command lines, which are debug-level
   [assumed], are in the shipped log; Off again afterwards
   (`deploy/house.yaml` wants it Off).
5. No sync is running and the room of the test lamp is empty.

### 9.2 The shared prelude

Every probe below is this prelude followed by its own snippet (the chunk to
run is the two concatenated). It reads `PROBE_PARAMS`, finds the agent
(`Agent=<id>` overrides), and gives `say`, `long`, `ask`, `num` and `flag`;
`ask` times one `SendUIRequest` and returns the XML text or nil. Lua 5.1 and
C4 calls only; every call is in a protected call; nothing is written to the
project.

```lua
local P = rawget(_G, "PROBE_PARAMS")
rawset(_G, "PROBE_PARAMS", nil)
if type(P) ~= "table" then P = {} end
local NAME = "control4_agent_adv_lighting.c4i"
local function ms()
	local ok, t = pcall(function() return C4:GetTime() end)
	return ok and tonumber(t) or os.time() * 1000
end
local function clean(v) -- control characters and "\" as \ddd: a value cannot forge a log line
	return (tostring(v):gsub("[%c\\]", function(c) return string.format("\\%03d", c:byte()) end))
end
local function say(n, fmt, ...)
	local ok, m = pcall(string.format, fmt, ...)
	print("probe AP" .. tostring(n) .. " " .. (ok and m or clean(fmt)))
end
local function long(n, head, text, max) -- numbered pieces of 700 bytes
	text = tostring(text):sub(1, max or 4200)
	local k = math.max(1, math.ceil(#text / 700))
	for i = 1, k do say(n, "%s[%d/%d] %s", head, i, k, clean(text:sub((i - 1) * 700 + 1, i * 700))) end
end
local function field(info, key) return type(info) == "table" and info[key] or nil end
local function find_agent(c4i)
	local ok, t = pcall(function() return C4:GetDevicesByC4iName(c4i or NAME) end)
	return ok and type(t) == "table" and tonumber((next(t))) or nil
end
local AGENT = tonumber(P.Agent) or find_agent()
local function ask(tag, req, params, target) -- one UI request, timed; the XML or nil
	local t0 = ms()
	local ok, r = pcall(function() return C4:SendUIRequest(target or AGENT, req, params or {}) end)
	say(tag, "SendUIRequest %s: %s in %d ms%s", req, ok and type(r) or "error", ms() - t0,
		(ok and type(r) == "string") and (", " .. #r .. " bytes") or (ok and "" or (" " .. clean(r))))
	return ok and type(r) == "string" and r or nil
end
local function num(rec, tag) return tonumber(rec:match("<" .. tag .. ">%s*(%-?%d+)%s*</" .. tag .. ">")) end
local function flag(rec, tag) return rec:match("<" .. tag .. ">%s*(%a+)%s*</" .. tag .. ">") end
```

### 9.3 The probes

#### AP1. Find the agent (read-only)

*Today without code:* `tools/devctl.py run "Probe Call" Fn=GetDevicesByC4iName
'Args=["control4_agent_adv_lighting.c4i"]'`.

```lua
-- AP1: find the agent (read-only)
for _, name in ipairs({ NAME, "control4_agent_adv_lighting.c4l", "control4_agent_lightingscenes.c4i" }) do
	local ok, t = pcall(function() return C4:GetDevicesByC4iName(name) end)
	if not ok or type(t) ~= "table" then
		say(1, "GetDevicesByC4iName %s: %s", name, ok and type(t) or "error " .. clean(t))
	else
		local n = 0
		for id, v in pairs(t) do
			n = n + 1
			say(1, "GetDevicesByC4iName %s: key %s value %s", name, clean(id), type(v) == "table" and "<table>" or clean(v))
		end
		if n == 0 then say(1, "GetDevicesByC4iName %s: empty", name) end
	end
end
local ok, t = pcall(function() return C4:GetDevices({ C4iNames = NAME }) end)
if ok and type(t) == "table" then
	for id, info in pairs(t) do
		say(1, "GetDevices C4iNames: id %s file %s name %s room %s", clean(id), clean(field(info, "driverFileName")),
			clean(field(info, "deviceName")), clean(field(info, "roomID")))
	end
else
	say(1, "GetDevices C4iNames: %s", ok and type(t) or "error " .. clean(t))
end
say(1, "agent id used by the other probes: %s", tostring(AGENT))
```

**Expect** (placeholders; ids and names are the house's):

```
probe AP1 GetDevicesByC4iName control4_agent_adv_lighting.c4i: key <id> value <text or <table>>
probe AP1 GetDevicesByC4iName control4_agent_adv_lighting.c4l: empty
probe AP1 GetDevicesByC4iName control4_agent_lightingscenes.c4i: empty
probe AP1 GetDevices C4iNames: id <id> file control4_agent_adv_lighting.c4i name <text> room 0
probe AP1 agent id used by the other probes: <id>
```

**Decides.** One id under `.c4i`: route 1 of 7.1 stands; the contract's lookup
is `GetDevicesByC4iName` at a trigger, and what the value is (a name, a
table) is recorded. The id only under `.c4l`: the lookup tries both
spellings. Nothing under either: AP2 reads the real name; if AP2 lists no
Advanced Lighting agent, stop, the whole feature stays on RD4's Hue-only
restore. A `lightingscenes` hit means the older Lighting Scenes agent is
installed too: AP2 and AP4 say which one holds the house's scenes. An error
from the call itself (the API missing, "not a function") ends routes 1 and 2
of 7.1; AP2 and AP3 still run.

#### AP2. What the project XML says about agents (read-only)

*Today without code:* `Probe Call Fn=GetProjectItems 'Args=["AGENTS"]'` logs
the whole text, which may be large; the chunk prints counts and file names
and the text only with `Dump=yes` (up to 60 KB, and the dev loop keeps 500
lines, so dump once).

```lua
-- AP2: what the project XML says about agents (read-only). Counts and file names only; Dump=yes logs the text.
local ok, xml = pcall(function() return C4:GetProjectItems("AGENTS") end)
if not ok or type(xml) ~= "string" then return say(2, "GetProjectItems AGENTS: %s", ok and type(xml) or "error " .. clean(xml)) end
say(2, "AGENTS xml: %d bytes", #xml)
for _, tag in ipairs({ "AdvScene", "scene_id", "AdvSceneMember", "is_active", "<state>", "adv_lighting", "scheduler" }) do
	local n = 0
	for _ in xml:gmatch(tag) do n = n + 1 end
	say(2, "occurrences of %s: %d", tag, n)
end
local seen = {}
for tag in pairs({ c4i = 1, config_data_file = 1, proxy = 1 }) do
	for v in xml:gmatch("<" .. tag .. ">([^<]*)</" .. tag .. ">") do
		if not seen[tag .. v] then seen[tag .. v] = true; say(2, "<%s> %s", tag, clean(v)) end
	end
end
local at = xml:find("adv_lighting", 1, true)
if at then long(2, "context of the first adv_lighting", xml:sub(math.max(1, at - 300), at + 500)) end
if P.Dump == "yes" then long(2, "dump", xml, 60000) end
```

**Expect:** `AGENTS xml: <n> bytes`; counts for `AdvScene`, `scene_id`,
`AdvSceneMember`, `is_active` (the strings occur escaped inside `state`, and
the counts include them), `<state>`, `adv_lighting`, `scheduler`; one line
per distinct `c4i`, `config_data_file` or `proxy` value; the 800 bytes
around the first `adv_lighting`.

**Decides.** `AdvScene` count above zero: Lua gets the agent's `state`, so 7.2
rank 2 and 7.3 rank 2 are real, and the text is the offline cross-check for
AP4 and AP5; whether its `is_active` moves is read later by comparing a
second run of AP2 after AP9. Count zero with the agent listed: scenes are
not in the project XML; AP4 and AP5 are the only readers. The agent not
listed at all: native agents are not in `AGENTS`, AP1's lookup is the only
finder, and `.c4i` names cannot be read from the XML.

#### AP3. The agent's variables and device data (read-only)

*Today without code:* `Probe Call Fn=GetDeviceVariables 'Args=[<agent>]'` and
`Probe Call Fn=GetDeviceData 'Args=[<agent>]'`.

```lua
-- AP3: the agent's variables and device data (read-only)
local ok, vars = pcall(function() return C4:GetDeviceVariables(AGENT) end)
if ok and type(vars) == "table" then
	local n = 0
	for id, info in pairs(vars) do
		n = n + 1
		if n <= 40 then say(3, "variable %s: %s", clean(id), clean(field(info, "name") or field(info, "Name") or info)) end
	end
	say(3, "GetDeviceVariables: %d variable(s)", n)
else
	say(3, "GetDeviceVariables: %s", ok and type(vars) or "error " .. clean(vars))
end
local ok2, data = pcall(function() return C4:GetDeviceData(AGENT) end)
if ok2 and type(data) == "string" then
	say(3, "GetDeviceData: %d bytes", #data)
	long(3, "devicedata", data, 1400)
else
	say(3, "GetDeviceData: %s", ok2 and type(data) or "error " .. clean(data))
end
```

**Expect:** either `GetDeviceVariables: 0 variable(s)` (the SDK's statement,
D9) or lines `variable <id>: <name>`; and `GetDeviceData: <n> bytes` with the
agent's `devicedata` (the first two XML levels only [verified: API
22_miscellaneous/_8-GetDeviceData.md]). Variable names may carry scene names
(section 8.7).

**Decides.** Variables that name scenes (the dealer page's per-scene length
variables): an enumerator of scene ids and names needing no request; note
the ids and compare with AP4. None: the SDK page holds and nothing here is
used. The device data, if there is any, shows how the agent describes itself
(an `agent` tag, a driver file name) and is read for orientation only.

#### AP4. The scene list and which scenes are active (read-only)

*Today without code:* `Probe Call Fn=SendUIRequest
'Args=[<agent>,"GET_SCENE_LIST",{}]'`.

```lua
-- AP4: the scene list and which scenes are active (read-only). Param Name = the test scene's name (case ignored).
local xml = ask(4, P.Request or "GET_SCENE_LIST")
if xml then
	local total, active = 0, 0
	for rec in xml:gmatch("<scene_info>(.-)</scene_info>") do
		total = total + 1
		local name = rec:match("<name>(.-)</name>") or ""
		if flag(rec, "is_active") == "true" then active = active + 1 end
		say(4, "scene %s active=%s ramp=%s toggle=%s name_bytes=%d%s", tostring(num(rec, "scene_id")),
			tostring(flag(rec, "is_active")), tostring(flag(rec, "ramp_capable")), tostring(num(rec, "toggle_id")), #name,
			(P.Name and name:lower() == P.Name:lower()) and " TEST" or "")
	end
	say(4, "%d scene record(s), %d active", total, active)
	if total == 0 then long(4, "raw head", xml, 1400) end
end
```

**Expect** (with `Name=<the test scene's name>`):

```
probe AP4 SendUIRequest GET_SCENE_LIST: string in <ms> ms, <n> bytes
probe AP4 scene <id> active=<true|false> ramp=<true|false> toggle=<id or nil> name_bytes=<n>
...
probe AP4 scene <id> active=false ramp=true toggle=<id or nil> name_bytes=<n> TEST
probe AP4 <n> scene record(s), <k> active
```

**Decides.** Records parsed, a `TEST` line, `is_active` read: route 1 of 7.2
works; the latency is recorded, for one call and for a whole capture's worth
(a list and every active scene's members; the contract asks the agent only at
triggers, and a synchronous call cannot be moved off the bridge's thread, so a
call over a second makes the contract skip the agent for ten minutes, its
DD29, and the numbers there are set from this);
whether the companions read the same as their base scene (F8) and whether the
list carries `toggle_id` are recorded. A string with zero records: the raw
head is printed; read it, and `Request=GET_SCENES` then `Request=GET_ALL_SCENES`
(the other names public code tried) once each. Still nothing, or `nil`, or an
error text: the Lua `SendUIRequest` route does not work on 3.4.3; AP9 does
**not** run (it cannot be gated); the contract builds no other reader (its 2.7
gating table), so no Advanced Lighting scene is captured and the lamps take its
default, unless the coordinator amends the contract to read AP2's state (which
it does only if AP2 found it live) and writer K builds that reader.

#### AP5. One scene's members and which drivers they are (read-only)

*Today without code:* `Probe Call Fn=SendUIRequest
'Args=[<agent>,"GET_SCENE",{"SCENE_ID":"<id>"}]'`.

```lua
-- AP5: one scene's members and which drivers they are (read-only). Param Scene = the scene id.
local id = tonumber(P.Scene)
if not id then return say(5, "Scene=<id> is required") end
local xml = ask(5, "GET_SCENE", { SCENE_ID = tostring(id) })
if xml then
	local members, ids = 0, {}
	for m in xml:gmatch("<AdvSceneMember>(.-)</AdvSceneMember>") do
		members = members + 1
		local dev, last = num(m, "device_id"), nil
		for el in m:gmatch("<element>(.-)</element>") do last = el end
		say(5, "member device %s track %s level %s (enabled %s) colour enabled %s", tostring(dev), tostring(num(m, "track_lvl")),
			tostring(last and last:match("<level>%s*(%-?[%d%.]+)%s*</level>")), tostring(last and flag(last, "levelEnabled")),
			tostring(last and flag(last, "colorEnabled")))
		if dev then ids[#ids + 1] = dev; ids[#ids + 1] = dev - 1 end -- a light's proxy, and its protocol driver
	end
	say(5, "scene %d: %d member(s); toggle id %s", id, members, tostring(num(xml, "toggle_id")))
	if members == 0 then long(5, "raw head", xml, 1400) end
	local ok, t = pcall(function() return C4:GetDevices({ DeviceIds = table.concat(ids, ",") }) end)
	if ok and type(t) == "table" then
		for did, info in pairs(t) do say(5, "device %s is %s", clean(did), clean(field(info, "driverFileName") or info)) end
	end
end
```

**Expect** (run with the test scene's id, then with one scene that mixes Hue
lamps and a Control4 dimmer, any one the owner has):

```
probe AP5 member device <proxy id> track <n> level <pct> (enabled true) colour enabled <bool>
probe AP5 scene <id>: <n> member(s); toggle id <id>
probe AP5 device <proxy id> is <driver file of the proxy, e.g. a light_v2 file>
probe AP5 device <proxy id minus one> is hue_light.c4z
```

**Decides.** A member id that is the `proxy` of a line of `Lights Report` (the
dev command that lists each registered light's protocol device and proxy
ids), and whose id minus one is `hue_light.c4z` as the chunk's last lines
show: members are our lights' proxy ids (U5), so N3 is a set-membership test
on proxy ids. Id minus one is only the house's observed pairing, "not a
rule" [code: `docs/edge-cases-control4.md` 5.1], so `Lights Report` is the
authority; the same mixed scene shows how a Control4 dimmer's member id
reads. Ids that match nothing: the mapping of 7.3 is revised before any
code. Zero members with a raw head: the element names differ from F9, read
the head and amend the parsers. The `level` lines of the test scene are the
targets AP9's tracking result is read against. The toggle id of a scene
without a toggle scene is 65535.

#### AP6. Sunrise and sunset from the Scheduler agent (read-only, A3)

*Today without code:* two calls, `Probe Call Fn=GetDevicesByC4iName
'Args=["control4_agent_scheduler.c4i"]'` for the Scheduler's id, then `Probe
Call Fn=SendUIRequest
'Args=[<scheduler>,"GET_SUNRISE_SUNSET",{"day":5,"month":12,"year":2026}]'`
with the day of the run.

```lua
-- AP6: today's sunrise and sunset from the Scheduler agent (read-only). The two numbers go only to the private log.
local sched = find_agent("control4_agent_scheduler.c4i")
if not sched then return say(6, "no Scheduler agent found") end
local d = os.date("*t")
local xml = ask(6, "GET_SUNRISE_SUNSET", { day = d.day, month = d.month, year = d.year }, sched)
local function minute_of_day(tag)
	local part = xml and xml:match("<" .. tag .. ">(.-)</" .. tag .. ">") or ""
	local h, m = num(part, "hour"), num(part, "minute")
	return h and m and (h * 60 + m) or nil
end
local rise, fall, now = minute_of_day("sunrise"), minute_of_day("sunset"), d.hour * 60 + d.min
if rise and fall then
	say(6, "sunrise %d sunset %d now %d (minute of day); dark with 30-minute margins: %s", rise, fall, now,
		tostring(now < rise + 30 or now >= fall - 30))
elseif xml then
	long(6, "raw", xml, 700)
end
```

**Expect:** `SendUIRequest GET_SUNRISE_SUNSET: string in <ms> ms, <n> bytes`,
then `sunrise <m> sunset <m> now <m> (minute of day); dark with 30-minute
margins: <true|false>`. The two numbers go only to the private log (8.7).

**Decides.** A sensible pair (sunrise in the morning hours, sunset in the
evening ones, sunrise before sunset) and `dark` agreeing with the sky outside
at the moment of the run: GET_SUNRISE_SUNSET is the first choice for A3, with
its time convention (local or UTC) recorded and the DD13 calculation kept as
fallback. The coordinator compares the pair, on the VM and privately, with
the contract's calculation (DD13's planned `bridge/daylight.lua`, or the same
NOAA formulas run by hand) for the project's location; a difference over a
few minutes is investigated before either is trusted. No Scheduler
found, `nil`, an error or odd values: DD13 stands as written and the A3
margin changes to 30 minutes only in the calculation.

#### AP7. Does a Control4 dimmer or switch expose an ambient light variable? (read-only, A3)

The chunk first lists the native (non-`.c4z`) driver files of the project
with counts, so the coordinator and the Windows session can pick the ids of
one wall dimmer and one switch from Composer's tree and run it again with
`Ids=<id>,<id>`.

```lua
-- AP7: does a Control4 dimmer or switch expose an ambient light variable? (read-only). Param Ids = device ids, comma list.
local census = {}
local ok, all = pcall(function() return C4:GetDevices({}) end)
if ok and type(all) == "table" then
	for _, info in pairs(all) do
		local f = tostring(field(info, "driverFileName") or "?")
		if not f:find("%.c4z$") then census[f] = (census[f] or 0) + 1 end -- native drivers, not packaged ones
	end
end
for f, n in pairs(census) do say(7, "native driver file %s x%d", clean(f), n) end
local WORDS = { "amb", "lux", "illum", "photo", "daylight", "light_level", "lightlevel", "sensor" }
for id in tostring(P.Ids or ""):gmatch("%d+") do
	local ok2, vars = pcall(function() return C4:GetDeviceVariables(tonumber(id)) end)
	local n = 0
	for vid, info in pairs(ok2 and type(vars) == "table" and vars or {}) do
		n = n + 1
		local nm = tostring(field(info, "name") or field(info, "Name") or ""):lower()
		for _, w in ipairs(WORDS) do
			if nm:find(w, 1, true) then say(7, "device %s variable %s: %s", id, clean(vid), clean(nm)); break end
		end
	end
	say(7, "device %s: %d variable(s)%s", id, n, ok2 and "" or (", error " .. clean(vars)))
end
```

**Expect:** `native driver file <file> xN` lines, then for each id
`device <id>: <n> variable(s)` and a `device <id> variable <vid>: <name>` line
for every variable whose name contains one of `amb`, `lux`, `illum`, `photo`,
`daylight`, `light_level`, `lightlevel`, `sensor`.

**Decides.** A variable that reads like an illuminance: read its value and
how often it changes (a listener, not a poll); the sensor option of A3 gets a
design, with the sync-light contamination of section 7.5. None: the option is
dropped and A3 is the sun rule alone, which the contract already allows. A
device whose variables cannot be listed is recorded as unreadable.

#### AP8. Listen to the agent's events (read-only; registers listeners only)

Start it for the **test scene only** (`Scenes=<id>`, five registrations),
for ten minutes (`Minutes=10`), before the stimulus; run it with
`Scenes=all` only later, and `Stop=yes` ends it at once. Registration is a
listener; nothing is sent to the agent. For each event it says which scene
and which kind and then, once per burst, one second and five seconds later,
which scenes the agent calls active. That is a pair of reads after a signal,
never a poll.

```lua
-- AP8: listen to the agent's events and say which scenes are active a moment after each (read-only; registers
-- listeners only). Params: Scenes = "all" or ids, comma list; Minutes (1 to 120, default 30); Stop = yes.
local old = rawget(_G, "__ALS_PROBE")
if type(old) == "table" and old.stop then old.stop("replaced by a new run") end
if P.Stop == "yes" or not AGENT then return end
local ids = {}
if (P.Scenes or "all") == "all" then
	for rec in (ask(8, "GET_SCENE_LIST") or ""):gmatch("<scene_info>(.-)</scene_info>") do ids[#ids + 1] = num(rec, "scene_id") end
else
	for s in tostring(P.Scenes):gmatch("%d+") do ids[#ids + 1] = tonumber(s) end
end
local KIND = { [0] = "activated", "deactivated", "all members 100", "all members 0", "invoked" }
local state = { regs = {}, inner = rawget(_G, "OnDeviceEvent"), last = nil, stopped = false, pending = false }
local function active_now()
	local out = {}
	for rec in (ask(8, "GET_SCENE_LIST") or ""):gmatch("<scene_info>(.-)</scene_info>") do
		if flag(rec, "is_active") == "true" then out[#out + 1] = tostring(num(rec, "scene_id")) end
	end
	return table.concat(out, ",")
end
local function handler(dev, ev, ...)
	if not state.stopped and tonumber(dev) == AGENT then
		local e, t = tonumber(ev) or -1, ms()
		say(8, "event %d = scene %d %s t=%d +%s ms", e, math.floor(e / 5), KIND[e % 5] or "?", t, state.last and (t - state.last) or "-")
		state.last = t
		if not state.pending then -- one pair of reads per burst of events, never a poll
			state.pending = true
			C4:SetTimer(1000, function() say(8, "1 s after the event: active scenes [%s]", active_now()) end)
			C4:SetTimer(5000, function() state.pending = false; say(8, "5 s after the event: active scenes [%s]", active_now()) end)
		end
	end
	if type(state.inner) == "function" then return state.inner(dev, ev, ...) end
end
state.stop = function(why)
	state.stopped = true
	for _, e in ipairs(state.regs) do pcall(function() C4:UnregisterDeviceEvent(AGENT, e) end) end
	if rawget(_G, "OnDeviceEvent") == handler then rawset(_G, "OnDeviceEvent", state.inner) end
	rawset(_G, "__ALS_PROBE", nil)
	say(8, "stop: %s; %d registration(s) removed", why, #state.regs)
end
rawset(_G, "OnDeviceEvent", handler)
rawset(_G, "__ALS_PROBE", state)
for _, sid in ipairs(ids) do
	for k = 0, 4 do
		local ok, err = pcall(function() C4:RegisterDeviceEvent(AGENT, sid * 5 + k) end)
		if ok then state.regs[#state.regs + 1] = sid * 5 + k else say(8, "register %d: error %s", sid * 5 + k, clean(err)) end
	end
end
C4:SetTimer(math.min(math.max(tonumber(P.Minutes) or 30, 1), 120) * 60000, function() state.stop("Minutes elapsed") end)
say(8, "listening: %d registration(s) for %d scene(s) on agent %s", #state.regs, #ids, tostring(AGENT))
```

**The stimulus** (the Navigator activation of the plan): the Windows session
activates the test scene from Composer (the Advanced Lighting agent's own
view, or a one-line programming action that activates it, run from the
programming editor; both [assumed] available) and says which it used. If
neither can be done, one tap of a Navigator button bound to the test scene is
the plan's only owner step: one ask, wait for "done". Then the lamp is put
back to its recorded state with `tools/devctl.py run "Proxy Command"
Light=<test lamp> Command=SET_BRIGHTNESS_TARGET LIGHT_BRIGHTNESS_TARGET=<n>
RATE=0` (a command to our own Hue Light, not to the agent), which also shows
whether the scene goes inactive when a member changes and which event says so.

**Expect:**

```
probe AP8 listening: 5 registration(s) for 1 scene(s) on agent <id>
probe AP8 event <5n+4> = scene <n> invoked t=<ms> +- ms
probe AP8 event <5n> = scene <n> activated t=<ms> +<ms> ms
probe AP8 1 s after the event: active scenes [<ids>]
probe AP8 5 s after the event: active scenes [<ids>]
probe AP8 event <5n+1> = scene <n> deactivated t=<ms> +<ms> ms      (after the lamp is put back)
```

**Decides.** Events 4 and 0 arrive (the order, and the gap between them, are
recorded): events are usable as a supplement, the id arithmetic of D8 holds
(`floor(id / 5)` and `id mod 5`), and the capture's settle window is read
off the gaps and the two reads. Events 2 and 3 arrive too: "all members at 0
percent" is available as an off signal. Nothing arrives although AP4, run
once more after the stimulus, shows the test scene `active=true`: a
registration against a first-party agent is ignored for third-party drivers,
and events are dropped from the design; reading at triggers (AP4) stays. A
registration error is recorded with its text. The lag between the events and
the reads is the evidence for the "capture right at power-on" rule: the
capture reads `is_active` after a settle of at least that lag, or, if the lag
is longer than the room's on action, uses AP8's events inside the window as
well.

#### AP9. The first write: activate the test scene

Gated on every AP9 item of 9.4. It refuses unless the scene id matches the given
name, the scene has exactly the given number of members (default one) and
`Confirm=activate` is present; it then sends the command once and reads the
agent's list 1, 3 and 10 seconds later. AP8 is running meanwhile and logs the
events; the Hue Light driver's own lines (Debug Mode On) show the commands
that reach the lamp.

*The one-liner without guards, which this plan does not use:* `Probe Call
Fn=SendToDevice 'Args=[<agent>,"ACTIVATE_SCENE",{"SCENE_ID":<id>}]'`.

```lua
-- AP9: THE ONE WRITE. ACTIVATE_SCENE for the named test scene, after the checks of 9.4 pass in code too.
-- Params: Scene (id), Name (its exact name), Members (how many members it must have, default 1), Confirm=activate.
local id, want, members = tonumber(P.Scene), P.Name, tonumber(P.Members) or 1
if not (AGENT and id and want and P.Confirm == "activate") then
	return say(9, "refused: needs Scene, Name and Confirm=activate (Members optional)")
end
local rec
for r in (ask(9, "GET_SCENE_LIST") or ""):gmatch("<scene_info>(.-)</scene_info>") do
	if num(r, "scene_id") == id then rec = r end
end
if not rec or (rec:match("<name>(.-)</name>") or ""):lower() ~= want:lower() then
	return say(9, "refused: scene %d is not named as given", id)
end
local n = 0
for _ in (ask(9, "GET_SCENE", { SCENE_ID = tostring(id) }) or ""):gmatch("<AdvSceneMember>") do n = n + 1 end
if n ~= members then return say(9, "refused: the scene has %d member(s), not %d", n, members) end
say(9, "before: active=%s", tostring(flag(rec, "is_active")))
local t0 = ms()
local ok, err = pcall(function() C4:SendToDevice(AGENT, "ACTIVATE_SCENE", { SCENE_ID = id }) end)
say(9, "SendToDevice ACTIVATE_SCENE %d t=%d: %s", id, t0, ok and "returned" or "error " .. clean(err))
for _, delay in ipairs({ 1000, 3000, 10000 }) do
	C4:SetTimer(delay, function()
		local mine, total = nil, 0
		for r in (ask(9, "GET_SCENE_LIST") or ""):gmatch("<scene_info>(.-)</scene_info>") do
			local on = flag(r, "is_active") == "true"
			if on then total = total + 1 end
			if num(r, "scene_id") == id then mine = on end
		end
		say(9, "+%d ms: test scene active=%s; %d scene(s) active in all", ms() - t0, tostring(mine), total)
	end)
end
```

**Expect:**

```
probe AP9 before: active=false
probe AP9 SendToDevice ACTIVATE_SCENE <id> t=<ms>: returned
probe AP9 +<ms> ms: test scene active=<true|false>; <k> scene(s) active in all     (at about 1 s, 3 s, 10 s)
```

with, from AP8, `event <5n+4> ... invoked` and `event <5n> ... activated`, and
from the Hue Light driver the arrival of its `SET_BRIGHTNESS_TARGET` and
`SET_COLOR_TARGET` for the lamp, and the lamp visibly changing.

**Decides.**

- Lamp changes, events 4 and 0 fire, the Hue Light driver logs the targets:
  the route works. Section 7.4 rank 1 becomes the put-back's call. Recorded:
  the time from the call to the lamp, to the events, to `is_active`; the
  commands' parameters and rate; whether the burst arrives as ordinary
  `HUE_SET` commands at the bridge and how long it lasts (the window the
  restore must recognise as its own, 8.3).
- Lamp changes but `is_active` stays false at 10 s: the tracking tolerance
  question (U8) is answered "inactive for a Hue colour scene". The capture
  cannot rely on `is_active` for colour scenes; route 4 of 7.2 is decided
  against that, and the manual says which scenes the put-back can return to.
- `returned` but nothing changes and no event: the agent ignores a
  third-party `SendToDevice` on 3.4.3, or the name or parameter differs. Stop.
  The coordinator decides whether to try a variant (AP9 sends one command and
  AP10, if AP9 passes, one more);
  the put-back falls back to DD11 as written (Hue members by state, Lights
  Put Back for programming). Reading scenes is then of no use to the
  put-back, so it is not built.
- An error from `SendToDevice`: recorded with its text; same as the previous
  outcome.
- Side effects not expected: another scene reading active, the companion
  scene changing, a keypad LED, a Control4 load other than the test lamp
  moving. Any of these is a finding and stops the round.

#### AP10. The second write: activate a throwaway mixed scene

What the feature meets in a house is a scene that mixes a Hue lamp with a
Control4 dimmer, and AP9's one-member scene cannot show how that behaves. AP10
is AP9's chunk run with `Members=2 Mixed=yes Dimmer=<the dimmer's proxy id>`
against a second throwaway scene, "Test Scene Mixed", made and removed by the
Windows session: one Hue Light in a room nobody is in (the AP9 lamp may be
reused) and **one Control4 dimmer whose load does not matter** (an unused or
unoccupied-room load, named by the Windows session before the run), tracking
"At Scene Final Level" on both, levels that differ from their present state,
the toggle companion left as Composer makes it. It adds four things to AP9, all
read-only around the one `ACTIVATE_SCENE` send: the dimmer's light_v2
variables, Light State (1000) and Brightness Percent (1001) [verified: LV2
`30_Light_v2_variables/_0-HEADER.md`; `C4:GetDeviceVariable` is documented from
1.6.0, API `36_variable/_5-GetDeviceVariable.md`], read before the send and
at 1, 3 and 10 s; the scene's `is_active` at the same moments (AP9's list
reads); the count and the time span of the commands that reach the Hue member
at the bridge (Debug Mode On, the Hue Light driver's and the bridge's
per-command lines, [assumed] debug-level), which is the burst the contract's
`als.BURST_S` must cover; and, after the lamp and the dimmer are put back to
their recorded states, whether the scene goes inactive and which of AP8's
events says so.

```lua
-- AP10 additions to AP9's chunk. Param Dimmer = the proxy id of the dimmer member (AP5's member line).
local dimmer = tonumber(P.Dimmer)
local function dimmer_state(tag)
	if not dimmer then return end
	local ok1, on = pcall(function() return C4:GetDeviceVariable(dimmer, 1000) end) -- Light State
	local ok2, pct = pcall(function() return C4:GetDeviceVariable(dimmer, 1001) end) -- Brightness Percent
	say(10, "dimmer %d %s: state=%s brightness=%s", dimmer, tag, ok1 and clean(on) or "error", ok2 and clean(pct) or "error")
end
-- Call dimmer_state("before") just before the SendToDevice line, and dimmer_state("+" .. delay) inside each timer.
```

**Expect:** AP9's lines (with the probe number read as 10), and
`probe AP10 dimmer <id> before: state=<0|1> brightness=<pct>` then the same at
`+1000`, `+3000` and `+10000`.

**Decides.** The dimmer moves to the scene's level and the Hue lamp follows, the
list shows the mixed scene `active=true` at some point: the mixed return works
as 2.7 of the contract says, and the burst's span sets `als.BURST_S`. The Hue
lamp moves and the dimmer does not (or the reverse): a finding for the owner
and the manual (which members an activation reaches), not a gate. `is_active`
stays false for the mixed scene although both moved: tracking of a mixed scene
is the dealer's configuration or the colour tolerance (U8); the manual names
it. The dimmer's variables do not change at all although its load moved: the
variable route to hearing a person's word at a non-Hue member (contract 9) is
dead too. Anything beyond the two members moving (another scene reading
active, another load changing) stops the round.

### 9.4 Order, gates and stops

Order: AP1, then AP2 and AP3, AP4, AP5 (test scene, then the mixed scene, then
one real mixed scene the owner has), AP6, AP7, then AP8 for the test scene, then
the stimulus and the lamp's put-back, then AP9, then, if AP9 passed, AP10 with
AP8 listening for the mixed scene. Reads are repeatable; AP9 and AP10 each run
once.

Gates for AP9, every one read from the log or the Windows session, none
assumed:

1. AP1 found exactly one agent id.
2. AP4 parsed the list, found the `TEST` scene by its exact name, and read its
   `is_active`.
3. AP5, for the test scene, shows exactly one member, whose id is the proxy
   of the test lamp in `Lights Report`, a Hue Light of the empty room.
4. The Windows session reports no programming wired to the scene's events and
   a toggle companion that does nothing else.
5. AP8 is listening without a registration error.
6. No sync is running; the test lamp's state is noted; the room is empty.

Gates for AP10, on top of every AP9 gate that still applies:

1. AP9 passed: the lamp changed, events 4 and 0 fired, and nothing unexpected
   moved.
2. AP5, for the mixed scene, shows exactly two members: the test Hue Light of
   the empty room and one dimmer, which the Windows session names with its room
   and its load, harmless to move; its proxy id is the `Dimmer` parameter.
3. The Windows session reports no programming wired to the mixed scene's events
   and a toggle companion that does nothing else.
4. The lamp's and the dimmer's present states are noted (the dimmer's two
   variables are read by `dimmer_state("before")`), and the scene's levels
   differ from both.
5. AP8 is listening for the mixed scene's id without a registration error, and
   Debug Mode is On.
6. No sync is running; the room is empty.

Stops: any Lua error from a probe; AP1 empty twice; AP4 empty or an error
(no AP9, no AP10, and AP8 only if the test scene's id was learned another way);
a side effect of AP9's or AP10's list above. Afterwards, in this order: AP8
with `Stop=yes`; the test lamp and the dimmer back to their recorded states; the
Windows session deletes the test scenes and, if they were made, their
companions; `tools/devctl.py unpin`; `Debug Mode` Off; the run's findings go to
issue #613 as a comment with the placeholders, and the report to the
Discussions archive.

### 9.5 After the probes

| Outcome | Contract |
|---|---|
| AP1, AP4, AP5, AP9 and AP10 pass | Capture at the triggers by `GET_SCENE_LIST` and `GET_SCENE`; relevance by member proxy ids; put-back by `ACTIVATE_SCENE`; the burst recognised (`als.BURST_S` from AP10's span); the manual says what activation re-runs (8.3) |
| AP4 or AP5 fails, AP2 holds the state | Research only: **the contract builds no reader of the project XML** (its 2.7 gating table), so the read side ends and the Hue-only restore stands; if AP4 fails and AP2's `state` proves live (compare two AP2 runs), the coordinator amends the contract and writer K builds an XML reader then, with activity from the XML or, failing that, events from AP8's registrations since the driver started |
| Reads pass, AP9 or AP10 does nothing | There is nothing to activate: `als.ENABLED` stays false, Advanced Lighting scenes have no part and their lamps take the contract's default, Lights Put Back for programming |
| AP1 fails | DD11 as written; the manual says why |
| AP9's tracking stays inactive for the colour scene | Capture of scenes that read active only; the manual names the limit; route 4 of 7.2 is the owner's decision |
| AP10: the dimmer or the Hue member does not move, the burst outlasts `als.BURST_S`, or the mixed scene reads inactive afterwards | Findings for the owner and the manual, not gates; `als.BURST_S` is set from the span |

## 10. What the contract should assume until the probes run

1. **Everything about the agent is [assumed].** The file name
   `control4_agent_adv_lighting.c4i`, the lookup, the two requests, the
   events and the activation each have public evidence and none has been
   seen on OS 3.4.3. The build, if started earlier, calls each in a protected
   call, checks the shape of what comes back and falls back to the Hue-only
   restore of RD4 (1) to (3) on any failure, which is also the behaviour of a
   house with no Advanced Lighting scenes.
2. **The agent is looked up at a trigger, never at init, never cached across
   a restart, never hardcoded.** The driver asks the agent only at the
   triggers of A4 (room power on or off, sync enabled or disabled from a
   Navigator) and polls nothing; events, if AP8 allows them, only widen a
   settle window.
3. **`is_active` is dealer-configured and tracking-based** (section 6): several
   scenes can be active, companions are skipped, a scene may be active that
   nobody invoked, and a colour scene of Hue lamps may never read active.
   The capture keeps what the agent says and does not guess beyond it.
4. **Relevance is member ids.** A scene is relevant when a member is the proxy
   of the sync lamp's Hue Light device, of a zone or room light device whose
   group holds the lamp, or of a Hue Scene device of such a group; whether a
   scene that only shares the Control4 room counts is the contract's
   decision, not a guess here.
5. **The capture stores the scene's id and name** and the restore checks
   both before it activates anything; a mismatch or a vanished scene means
   the Hue-state restore, never another scene.
6. **The put-back activates the captured scene and never deactivates the
   sync's.** It accepts that activation re-drives every member, fires the
   scene's events and re-runs programming bound to them (8.3), and says so in
   the manual. The bridge recognises the burst it started so the burst is not
   read as a later command or a new capture (the contract's 2.5).
7. **No REST, no token, no cloud, no full ALS, no brute-force registration,
   no use of the controller's auth broker.**
8. **Sunrise and sunset:** the DD13 calculation stays the build's source until
   AP6 shows the Scheduler agent's answer is good; then the Scheduler is the
   first choice and the calculation the fallback and the cross-check. A3's
   margin is 30 minutes. The Control4 wall-device sensor is read through the
   contract's connection (DD24), whose route the owner's Modern Forms driver
   measured, and not through anything in this research; the sun rule is the A3
   default, and DD2's Hue sensors ship off.
9. **Mixed scenes that the agent does not report active** are restored as
   RD4 (1) to (3) already say, through their Hue members by state.
10. **Nothing in a shipped build is a probe.** The dev-build chunks of
    section 9 stay development tooling (the rule against one-off tooling in
    drivers).
11. **Reads are bounded, gated and never repeated.** Nothing is read from the
    agent while the switch `als.ENABLED` is off; a capture asks for one list and
    for the members of the active, non-companion scenes only, from a cache where
    it can, inside a budget checked between calls (a request blocks the
    bridge's Lua thread and cannot be interrupted, 8.2); a call slower than a
    second makes the agent skipped for ten minutes; and the shipped module reads
    nothing after an activation (the lag of `is_active` is AP9's and AP10's to
    measure, not the module's to poll). The contract's DD29 has the numbers.
12. **A scene is captured only if it can have been what was on.** Tracking-based
    scenes read active without being invoked, so a scene whose lamps are all
    off (a Goodnight look) is none, and a scene whose targets disagree with the
    lamps' views as of the trigger is not captured (the read can run a second
    or more after the first signal, when a Watch macro's own scene may already
    read active). The contract's DD29 and 2.7.

## 11. Sources and files read

Public sources, as reported by the research passes of 2026-12-05 (not
re-fetched by the author of this document). Licences as found; trust letters
as in the scale at the top.

| Id | Source | Licence | Used for |
|---|---|---|---|
| S1 | https://github.com/skialpine/control4-group-lighting (`drivers/light_group/driver.lua`, `www/html/index.html`, docs, changelog; created 2026-11-10, pushed 2026-12-05) | AGPL-3.0 | file name, activate call, its own comparison of lights with scene targets, the REST tab, release of 2026-12-05 (C/D) |
| S2 | https://github.com/The1TrueJoe/openComposer (`crates/c4/src/agents.rs`, `devicecommand.rs`, `agent_ops.rs`, `app/src/agent_views.rs`) | none declared | the agent's name against Director 3.3.3 and a read-only controller, the list and scene reply shapes, event ids (C) |
| S3 | https://github.com/krishy2/control4-siri-shortcuts (`src/voice/catalog.lua`, `commands.lua`) | AGPL-3.0 | `GetDevices` by file name, `GET_SCENE_LIST` by `SendUIRequest`, activation (D) |
| S4 | https://github.com/MechNizm/intelligent_occupancy (`drivers/main/lib/scenes.lua`, `driver.lua`, README) | none | guessed request names, brute-force registration, open checks (D) |
| S5 | https://github.com/dmurray14/c4-cli (project tree fixtures, `driver_main.lua`) | MIT | `state` layout, activation marked unverified (D) |
| S6 | https://github.com/lawtancool/pyControl4, pull requests 63 and 74 | per repository | REST list and activation with hardware claims, toggle companions, semantics of activate and deactivate (C) |
| S7 | https://github.com/The1TrueJoe/homebridge-control4-local (`src/control4/director.ts`, `src/platform.ts`, `src/scenes.ts`) | MIT | REST activation, polling of `is_active` (C/D) |
| S8 | https://github.com/Brantone/hass-control4 (`custom_components/control4/scene.py`, fixtures, tests) | none | the `proxy` field, `is_active` on a scene and its companion (D) |
| S9 | https://github.com/DirectorLink/DirectorLink (`docs/VALIDATION.md`, 2026-09-27) | Apache-2.0 | cross-vendor `RegisterDeviceEvent` delivery on a live Director (C) |
| S10 | https://github.com/finitelabs/control4-esphome, pull request 58 | per repository | full-ALS chain verified against a real bulb (C) |
| S11 | Domosapiens drivers on drivercentral.io: Advanced Lighting Selector, Group, Timer, Extender and the Ambient Light Manager | commercial | feasibility of scene state and activation, mechanism unpublished (B) |
| S12 | https://docs.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/example_use_the_advanced_lighting.htm | Snap One text, paraphrased | tracking options, programming events, per-scene length variables (A) |
| S13 | https://pastebin.com/BjNfHGCu (2017-06-04) | n/a | OS 2.x agent file list with `.c4l` names (D) |
| S14 | c4forums.com threads (14197 read once through a third-party reader; 21221, 22952, 24478, 14334, 16393 as search summaries) and a zencontrol article on scene sync (403) | n/a | tracking behaviour, scene writers (E) |
| S15 | Control4 OS 4.0 release notes (Rev AU), https://docs.control4.com/docs/product/control4-software/dealer-release-notes/english/revision/AU/control4-software-release-notes-rev-au.pdf | Snap One text, title lines only | ALS fixes, the 3.4.3 toggle change (A) |
| S16 | https://github.com/The1TrueJoe/control4-navigator-sink-lib (`driver/driver.lua`, `mint_token()`) | MIT | the certificate-header spoof of the auth broker, **not used** (D) |
| S17 | https://github.com/snap-one/drivers-template-code-public (light proxy template) | NOASSERTION | the full-ALS commands a light receives; read only (Snap One's own template, licence undeclared) |
| S18 | https://github.com/tylamb19/Control4-LightingHelper | none declared | ambient-level bindings (D) |
| S19 | https://github.com/control4/docs-driverworks/issues/4 (archived repository) | Snap One text | the undocumented ALS command names, left open (A for the gap's existence) |
| S20 | `~/c4-tools/drivers-common-public/global/lib.lua` and `msp.lua` (local) | Snap One, read only | Scheduler lookup and `GET_SUNRISE_SUNSET`, third-party agent lookup (A) |
| S21 | https://github.com/charwliu/homesense (`reference/control4/parse_project.py`, parsed from a real saved project file) | Apache-2.0 | the `state` layout of agent items (C/D) |

Local SDK files cited (all read for this document): `FUND`
`22_driver_agents/_1-DRIVERWORKSAGENTS.md`, `12.5_Events/_5-HISTORYEVENTNOTIFY.md`,
`27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`,
`28_api_specific_info/_1-GEOLOCATION.md`; `LV2` `45_Light_V2_advanced_lighting_scene/`
(`_1.2`, `_1.3`, `_2-Variables`, `_3-Events`, `_3.1` to `_3.5`, `_4-AsyncCommands`,
`_4.1` to `_4.5`), `5_light_v2_capabilities/` (`_1.2`, `22-REDUCEDALSSUPPORT`,
`_13.5-COLORTRACETOLERANCE`), `10_light_v2_commands/` (`_1.5`, `_9.6`),
`30_Light_v2_variables/_0-HEADER.md`; `API` `22_miscellaneous/` (`_8-GetDeviceData`,
`_9-GetDevices`, `_12-GetDeviceVariables`, `_17-GetProjectItems`,
`_25.2-SafeUsageTable`, `_36-SendUIRequest`), `25_proxy/_4-GetDevicesByC4iName`,
`7_event/` (`_4.1`, `_5`, `_5.2`, `_6`, `_7`), `32_serial_network_device/_19-SendToDevice`,
`34_timer/_1-SetTimer`, `24_properties/_2-GetProjectProperty`,
`27_scheduler_agent/_1-Overview`, `28_scheduler_agent_add_event/_6` and `_9`;
`KP` `62_keypad_button_link_bindings/_1-KEYPADBUTTONLINKBINDINGS.md`.
Repository files: [`syncbox-restore-design.md`](syncbox-restore-design.md),
[`dev-loop.md`](dev-loop.md), [`syncbox-probes.md`](syncbox-probes.md),
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md),
[`edge-cases-control4.md`](edge-cases-control4.md), `deploy/house.yaml`,
`src/hue_bridge/bridge/devtools.lua` (`Probe Call`, `Watch Events`),
`src/hue_light/driver.xml`, `src/hue_scene/driver.xml`, `tools/probes/`.
