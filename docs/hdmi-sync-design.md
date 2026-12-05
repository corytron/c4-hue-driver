# 2.0: Hue Play HDMI Sync Boxes and entertainment areas in Control4

The design spec for issue #514, the first feature of the 2.x release train.
Status: **reviewed with the owner on 2026-11-13; his decisions are O1 to O16
in section 10**, and O17 and O18 were added on 2026-11-16 (#531). Nothing here is built. Where a decision changed the first
proposal, the text below follows the decision.

**Amended 2026-12-04 (#602).** The owner's answers of 2026-12-03 and
2026-12-04 make the box rest awake and let Control4 run it
([`syncbox-awake-design.md`](syncbox-awake-design.md), its decisions AD1 to
AD12 and the rules it amends in its 2.6). The text below stays as it was
decided; a dated **Superseded 2026-12-04** or **Amended 2026-12-04** note
after a passage says what changed and points at the decision.

**Amended 2026-12-04 (#603).** The owner's decisions of 2026-12-03 and
2026-12-04 remove the time-of-day periods: each time a room turns on and
Control4 syncs, the driver sets full brightness and the most intense
setting once, and Next Intensity steps down
([`syncbox-levels-design.md`](syncbox-levels-design.md), its decisions LD1
to LD7). The passages they change keep their text and carry a dated note
marked #603 (5.3, 5.6, 5.7, 9.3, section 10).

The wire-level details every builder works against are in
[`hdmi-sync-contracts.md`](hdmi-sync-contracts.md).

The research it rests on, all of 2026-11-13:

| Document | What it settles |
|---|---|
| [`syncbox-api-research.md`](syncbox-api-research.md) | The devices, the box's local API, TLS, discovery, pairing, polling, what the box does by itself |
| [`entertainment-areas-research.md`](entertainment-areas-research.md) | Areas on the bridge, lamps while streaming, the mapping to Control4, checks T0 to T9 |
| [`syncbox-control4-research.md`](syncbox-control4-research.md) | The AV switch model, routing and sequencing, programming, Navigator, probes P1 to P7 |
| [`edge-cases-syncbox.md`](edge-cases-syncbox.md) | 85 lifecycle cases: B (box), E (areas), C (Control4), I (interaction) |
| [`syncbox-architecture-research.md`](syncbox-architecture-research.md) | A fifth driver, networking, security, integration, testing, the release train |
| [`syncbox-comparables-research.md`](syncbox-comparables-research.md) | Other Control4 drivers, Home Assistant and others, Hue's Sync app, the lessons |

## 1. The owner's request (2026-11-13)

"enable the use of all of the HDMI sync functions that hue supports with the
optional HDMI boxes, supporting all available models of that box and
features of that box. In control4 I'd want the ability to use the hdmi box
like any HDMI switcher, with auto routing and sequencing once the
connections are made, and programmatic control in c4 over the hdmi box. We
need to understand how the concept of entertainment zones in Hue,
associated with the sycn boxes will best translate over to control4. first
guess is that an entertainment zone should map to a room in c4."

## 2. What 2.0 delivers, in one paragraph

A new driver, **Hue Sync Box** (`hue_syncbox.c4z`), adds each sync box to
Control4 as a standard HDMI switch.
- **Routing.** The dealer draws the HDMI connections in Composer once (each
  source into a box input, the box's output into the TV). Control4's own
  routing then picks the box's input whenever someone watches a source,
  powers the box with the room, and switches it off at Room Off.
- **Syncing.** Whenever Control4 routes a source through the box, the box
  syncs in that source's mode: video for an Apple TV, game for a console,
  music for an audio-only source. Intensity and brightness follow the time
  of day and are easy to adjust by hand.
- **Programming.** Start and stop sync, the mode, intensity, brightness,
  entertainment area and power, with events, conditionals and variables.
  Navigators get four Watch-menu buttons: Hue Sync, Sync Brighter, Sync
  Dimmer and Sync Intensity.
- **Areas.** An entertainment area belongs to the box that drives it. Its
  Control4 rooms are worked out from its lamps.
- **Lights while syncing.** The Hue Light, zone light and Hue Scene devices
  learn when their lamps are syncing and say so, instead of showing a
  command as done while the lamp keeps following the TV. When a sync ends,
  the lights go back to what they were set to before it started.

**Superseded 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) AD1, AD9; amended 2026-12-05): Room Off
stops syncing and the box stays awake, so it is not switched off at Room
Off (3.1). When a sync ends, the lights fade back to their state from
before it, whatever was asked of them during the sync, except a command
given in its last seconds (R8; 10.2). The last word of 2026-12-04 is
withdrawn (the owner, 2026-12-05).

## 3. Scope

### 3.1 Devices

| Device | `deviceType` | HDMI | In 2.0 |
|---|---|---|---|
| Hue Play HDMI Sync Box (original, now also sold as "4K") | `HSB1` | 4 in, 1 out | Yes |
| Hue Play HDMI Sync Box 8K | `HSB2` | 4 in, 1 out, eARC | Yes |
| Hue Play HDMI Sync Box 4K (2026) | `HSB3` | 1 in, 1 out | Yes, linked to a Hue bridge (O2). Standalone (Bluetooth) mode is not supported: the box device says so and keeps switching HDMI |
| Hue Play Screen Sync camera | `HSC001` | none | No (O2) |

The model is read from the box's `deviceType` at run time, never from the
product name. Signify now calls two different boxes "4K". One driver covers
every model, and each model shows only the controls it has.

### 3.2 In

- HDMI switching through Control4's routing: inputs, power, Room Off.
- Syncing whenever Control4 routes a source through the box, in the mode
  that source calls for, at the intensity and brightness of the time of
  day, adjustable by hand (O5, 5.3).
- Sync control: start, stop and toggle; mode (video, music, game); intensity
  (subtle, moderate, high, intense); brightness; entertainment area; power
  (wake, power save); one combined "Apply Sync Settings" command.
- The box's state in Composer (properties), in programming (events,
  conditionals, variables) and on Navigators (a Watch-menu button).
- Pairing, discovery, identity, offline handling and Forget, as the bridge
  has them.
- The bridge reads entertainment areas and each lamp's streaming mode, and
  the light devices behave honestly while their lamps stream.
- Offered, never automatic: handing input selection to Control4 (turning
  off the box's own input switching).
- Automatic, as the owner decided: taking over a sync another app runs
  (O12), and putting the lights back as they were when a sync ends (O11).

**Superseded 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md)):
- **Power** is a wake only (AD7, 3.4): programming's Power Save is kept for
  old programming and refused, and the driver never rests the box in power
  save. The one power save it sends is the cure's few seconds on the wired
  input, on a sync with no picture (R7, 7.4).
- **Handing input selection to Control4** is automatic (AD6, AD10, 4.9):
  once the box is paired the driver turns the box's own automations off by
  itself (its input switching, its auto-sync and its power-save triggers)
  and keeps them off while the box is in the project; a second output with
  Follow Room None keeps its own auto-sync (N4). During a session an input
  Control4 did not select is put back (AD8, 8.2).
- **Putting the lights back** always sends the state from before the sync,
  faded over 3 s, a command given in the last seconds of the sync merged
  (AD9, 10.2; amended 2026-12-05, the last word withdrawn).

### 3.3 Out of 2.0

- Running an entertainment stream from Control4 (DriverWorks has no DTLS).
- Creating, editing or deleting entertainment areas (the Hue app's job).
- The box's Wi-Fi, IR learning, presets, Dolby Vision and HDR
  settings, and its bridge link. These stay in the Hue Sync app; some are
  shown as read-only facts.
- A light_v2 "sync brightness" tile (O8: commands, variables and
  Watch-menu buttons instead).
- HSB3 in standalone mode and the Screen Sync camera (O2).
- Several Hue bridges (still later work).

## 4. Architecture

### 4.1 A fifth driver

**`hue_syncbox.c4z`**, one Control4 device per box. It talks HTTPS directly
to its own box, because the box has its own local API and the bridge does
not proxy it. It keeps working when the Hue bridge is away: switching HDMI
is the box's own job, and a TV must keep its sources while the bridge
reboots (edge cases I14, C20).

This is the first time a driver other than the Hue Bridge talks to Hue
hardware. The reason goes into `docs/design.md`: the box is a separate
device with its own API, and putting it behind the bridge would make HDMI
switching depend on the bridge.

### 4.2 Its link to the Hue Bridge driver (optional)

A new provider connection on the Hue Bridge driver, **id 2 "Hue Sync Boxes",
class `HUE_SYNCBOX`**, and a consumer connection on the box. Boxes stay out
of binding 1, so the light, scene and motion registries never see them. This
is a connection change, not a capability change, so it needs no reboot.

When bound, the bridge tells the box about entertainment areas and stream
starts and stops. These messages only make the box read its own state
sooner; they never set the box's state. When unbound, the box works fully
except for area names from the bridge, which it also gets from its own API.

### 4.3 Shared code

- The HTTPS core, the TLS self-check and the mDNS parser move from
  `src/hue_bridge/bridge/` into `src/common/`, parameterised. The bridge's
  existing specs prove its behaviour is unchanged.
- The box driver reuses `common/device.lua`, `dispatch.lua`, `log.lua`,
  `num.lua` and `link.lua`, as the motion driver does.
- `tools/build.sh` builds a fifth package by itself.

## 5. The box in Control4

### 5.1 An AV switch

The box is an **`avswitch`** proxy device between the sources and the TV.
- **Connections.** Four HDMI inputs (video 1000–1003, audio 3000–3003) and
  one HDMI output (video 2000, audio 4000). Audio is included so Control4
  can build "video with audio" paths through the box.
- **Every model declares four inputs.** Connections can only be added in a
  later release, and a capability change costs a controller reboot. On a
  one-input box (HSB3), a route to inputs 2–4 is refused with a clear Last
  Action.
- **Capabilities.** 4/1 video and audio, no volume, no separate audio and
  video switching. They are frozen before `v2.0-beta.1`.

### 5.2 Routing and sequencing

Control4 owns routing. The driver carries it out and never steers it.

- **ON** wakes the box. Syncing starts with the input's mode once
  `SET_INPUT` names the input (5.3).
- **SET_INPUT** switches the box to HDMI n. The driver wakes the box first
  if needed, switches, reads the input back, and only then confirms with
  `INPUT_OUTPUT_CHANGED`. The command goes through one queue per box. A
  write that does not land is retried (2 s, up to 4 tries, the starting
  values from Snap One's template; probe P2 may adjust them), then answered
  as undelivered.
- **OFF** (Room Off) stops syncing and puts the box in power save.
  **DISCONNECT_OUTPUT** with the room still on (its source no longer passes
  the box) stops syncing and keeps the picture (5.3).
- **Changes made outside Control4** (the Hue Sync app, the box's own CEC or
  hot-plug switching) are reported in the box's properties, variables and
  events. They never move a Control4 room, and the driver never switches
  back. Control4's Watch screen can then be out of step: that is why
  handing inputs to Control4 is offered (5.4). One exception (#586,
  [`syncbox-resync-design.md`](syncbox-resync-design.md) rule 2): the
  Resume Guard restores Control4's own intent, never an outside choice. It
  only resumes a sync Control4 started, after evidence of an HDMI change,
  under a plan that still says sync.

**Superseded 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md)):
- **OFF** (AD1, 3.1): Room Off stops syncing (`{"syncActive": false}`) and
  the box stays awake in passthrough; `OFF` reaches the proxy once a read
  shows it. A source that leaves the box does the same.
- **SET_INPUT and ON** (5.2, 5.3): a start from rest waits for one fresh
  read (the pre-flight). Where the box slept on the input Control4 routes,
  the start goes as one PUT; into an input at risk (the box woke on
  another), the start is followed by the cure when no picture comes within
  10 s (SR0).
- **The driver switches back** (AQ3, AD8, 8.2): reversed by the owner.
  While Control4 watches or listens through the box (a session), an input
  Control4 did not select is put back at once, whatever the other input
  holds, in every wiring; on a receiver's second output with a room
  followed, also at rest (R4). The box's changes are still reported, and
  Director itself is still never corrected. Handing inputs to Control4 is
  no longer an offer (5.4 below). The exception of rule 2 of the Resume
  Guard widens to the put-back and to the stop of a sync Control4 did not
  ask for (8.4).

### 5.3 What routing does to sync (O5, O6)

**Every source syncs, in its own way.** When Control4 routes a source
through the box, the box syncs, in the mode that source calls for:

| Source | Mode | How the driver knows |
|---|---|---|
| Video (Apple TV, a set-top box, a disc player) | Video | The input's type in the Hue Sync app (`appletv`, `roku`, `settopbox` …), else the default |
| Game console | Game | The input's type (`xbox`, `playstation`, `nintendoswitch`) |
| Audio only | Music | The route: `SET_INPUT` with audio and no video (a Listen source), or an input typed `avreceiver`, `soundbar`, `music` |

Each input has a **HDMI n Sync Mode** property: `Automatic` (the table
above, the default), `Video`, `Game`, `Music`, or `Do not sync`. The dealer
can override the guess per input.

**Intensity and brightness follow the time of day.**
- Three periods, **Day**, **Evening** and **Night**, each with its own
  intensity and brightness (properties). Day and Night start at clock times
  (proposed 07:00 and 22:00). **Evening starts 1 hour before the
  controller's sunset**, with the offset as a property (the owner,
  2026-11-13). Proposed levels: Day High and 100 %, Evening Moderate and
  100 %, Night Subtle and 70 %.
- How the driver learns the sunset time is a contract item (C1.4 and C3):
  the SDK's Scheduler Agent has daily sunset entries
  (`docs-driverworks-api/…/28_scheduler_agent_add_event/_9-AddDailySunsetOffsetEntry.md`).
  Whether a driver hears its own entry fire, or must compute the sunset
  from the project's location, is checked before beta stage 4. If neither
  works, a clock time stands in, and the property says so.
- The period's settings apply when sync starts, and again at each period
  boundary while syncing.
- **A manual adjustment** (a Watch-menu button, a remote, a Halo button, a
  keypad, programmed button presses) is never overridden by a period
  boundary (the owner, 2026-11-13). It holds until the source changes or
  sync stops.

**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) 7.4, 7.6): the cure
stops and starts a sync with no picture for a few seconds. That stop,
inside the cure's window, is no sync stop: a hand-set hold stays, and the
cure's start carries the levels the box had.

**Superseded 2026-12-04** (#603,
[`syncbox-levels-design.md`](syncbox-levels-design.md) LD1 to LD4, 3.2 to
3.5): the owner removed the periods ("Remove all the time of day stuff and
just go for max brightness and intensity all the time"). The three periods,
their properties, the sunset look-up, the boundaries and the holds are
gone, and no property takes their place. When a room turns on and Control4
syncs, the driver writes brightness 200 and the intensity `intense` for
video, game and music in one write, once, a second or two after the sync
starts; it sends neither again until the room has been off and comes on
again. A change from the Hue app, the box or programming stays for the rest
of that session, through source and mode changes, a resync and the
driver's picture repair, and a level Control4 programming set since the
room last turned off is left as it is (4.2). Of the #602 note above, the
hold is gone with the periods; the cure's start still carries the levels
the box had (LC37). Levels that follow the room's light are #604's.

**When the box leaves the path:**

| What happens | The box |
|---|---|
| Room Off (`OFF`) | Stops syncing and goes to power save |
| The room stays on but its source no longer passes the box (`DISCONNECT_OUTPUT` without `OFF`) | Stops syncing and keeps the picture (passthrough) |

Probe P4 confirms which command Director sends in each case; the contract
follows it.

**Superseded 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) AD1, 3.1, 3.2): O6's
power save at Room Off is withdrawn. Both cases stop syncing and keep the
picture, and the box rests awake in every wiring. The properties At Room
Off and When The Source Leaves The Box are removed; an install that had
Power save selected now stops syncing at Room Off (3.3).

### 5.4 One owner for input switching

The box switches inputs by itself when a source wakes it over HDMI CEC or
hot-plug, auto-syncs per input, and goes to power save on the TV's standby
or after idle time. Each is a `behavior` setting on the box.

The driver treats these like the Hue automations of 1.5:
- **Shown** on the box device.
- **On Attention** when the box's input switching is on while Control4
  routes through it.
- **One reversible click** ("Let Control4 choose inputs") turns the box's
  CEC and hot-plug switching off; "Restore the box's input switching" puts
  it back.
- **Never changed by itself.**

**Superseded 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) AD6, AD10, 4.9):
reversed by the owner (AQ1, AQ5) for the sync box. Once the box is paired
the driver turns these settings off by itself, with no click: the
power-save triggers (`inactivePowersave`, `cecPowersave`, `usbPowersave`),
the input switching (`hpdInputSwitch`, and per input `cecInputSwitch` and
`hpdInputPortSwitch`) and auto-sync (`linkAutoSync`). It keeps them off for
as long as the box is in the project, writing a key again whenever a read
shows it on, with a back-off against a fight. On a receiver's second output
with Follow Room None, `linkAutoSync` stays the box's own (N4). The values
the box had are recorded once: Forget Pairing puts them back, and so does
deleting the device, best effort. "Let Control4 choose inputs" and
"Restore the box's input switching" leave Sync Box Settings; the Input
Switching row reads `Kept off by Control4`. The Hue Bridge's automation
audit (#280) keeps its click: it is about the bridge, not the box.

### 5.5 Programming

The names and ids are fixed at release; the contract lists them all.

- **Commands:** Start Sync, Stop Sync, Toggle Sync, Set Sync Mode, Set
  Intensity, Next Intensity, Set Brightness, Adjust Brightness, Set
  Entertainment Area, Apply Sync Settings (each field optional, sent in the
  box's order), Power Save, Wake. Select HDMI Input is listed with a
  warning that the room does not follow it.
- **Events:** Sync Started, Sync Stopped, Sync Mode Changed, Intensity
  Changed, Brightness Changed, HDMI Input Changed (from any cause),
  Entertainment Area Changed, Sync Taken Over, Powered On, Power Save, Online,
  Offline.
- **Conditionals:** Sync Active, Sync Mode, Intensity, HDMI Input,
  Brightness, Powered On, Online.
- **Variables** (read-only, set before their events fire, as on the motion
  driver): SYNC_ACTIVE, SYNC_MODE, INTENSITY, BRIGHTNESS, HDMI_INPUT,
  HDMI_INPUT_NAME, ENTERTAINMENT_AREA, POWER, ONLINE.
- **No events at start-up** for values that did not change, so a Director
  restart during a film never runs "sync started" programming again.

**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) AD7, 3.4, 5.4): Power
Save keeps its name and place for old programming but is refused: it sends
nothing and says so on Last Action. Added: the command Get Ready, the
events Sync Ready and Sync Not Ready, the conditional Sync Ready and the
variable SYNC_READY. Powered On and Power Save still fire for the rare
sleep the box takes and the driver's wake after it; the cure's seconds fire
neither.

### 5.6 Navigator, remotes and keypads (O7, O16)

Four **UI Buttons** (`uibutton` proxies) in the room's Watch menu:

| Button | Does | Icon shows |
|---|---|---|
| Hue Sync | Toggles sync | Sync on or off |
| Sync Brighter | Brightness +10 points | — |
| Sync Dimmer | Brightness −10 points | — |
| Sync Intensity | The next intensity (Subtle → Moderate → High → Intense → Subtle). **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD5): steps down, Intense → High → Moderate → Subtle → Intense | The current intensity |

Halo and other remotes, keypads and touchscreens' custom buttons get the
same four through programming commands. Proxies are fixed for good once
released, so the four are frozen before `v2.0-beta.1`.

### 5.7 The box device's Composer surface

- **Properties:** Driver Version, Debug Mode, Status, Online, Last Action
  (with continuation rows), Sync Box, Model, Firmware, Box ID, Box Address,
  Sync Boxes Found, Entertainment Area, Inputs, Sync, Bridge Link, the
  settings of 5.3 (each input's sync mode, the three periods, the Room Off
  and out-of-path behaviours), and Input Switching (what the box does by
  itself).
- **Actions**, kept few as 1.2 decided:
  - **Pair Sync Box:** pick a found box or type an address, then hold its
    button.
  - **Sync Box Settings:** the offers of 5.4 and the wiring (5.8).
  - **Diagnostics.**
  - **Forget Pairing.**

**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) 3.2, 4.9): the Room
Off and out-of-path properties are removed (AD1); Input Switching reads
`Kept off by Control4` (AD6); Sync Box Settings loses the input-switching
offers of 5.4 and gains the repair choices of a sync with no picture (the
cure, its watch) and of the sink watch; Forget Pairing first puts the box's
own settings back.

**Amended 2026-12-04** (#603,
[`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 2.1, 2.2): the
three periods' properties are removed too (Periods; Day, Evening and Night
Starts, Intensity and Brightness), and no row takes their place.

### 5.8 Every wiring, and no CEC (O17, O18)

The drivers are open source for anyone, so the box works in each of the
three wirings its own settings know, not only the house's (O17):

| Wiring | Signal path | Box setting | What Director sends the box | Where the sync mode comes from |
|---|---|---|---|---|
| **In line** | sources → box → receiver or TV | neither | `ON`, `SET_INPUT` n, `OFF` (5.2) | The input (5.3) |
| **Behind a receiver** | sources → receiver → box → TV | `arcBypassMode` | `ON`, `SET_INPUT` 1 for every source, `OFF` | The room's current source |
| **From a receiver's second output** | sources → receiver → TV, and the receiver's second HDMI output → box, with nothing on the box's output | `soloMode` | Nothing: the box is in no path Director builds | The room's current source |

- **In line** is sections 5.1 to 5.3 as written.
- **Behind a receiver.** In Composer the receiver's HDMI output binds to
  the box's input 1 and the box's output to the TV. Every source arrives on
  the same input, so `SET_INPUT` cannot say which source it is. The mode
  comes from the room's current source (its Control4 device), and the
  Sync Mode properties are kept per source instead of per HDMI input. Room
  Off and a box that leaves the path behave as in 5.3.
- **From a second output.** Director never routes through the box, so the
  driver follows a room instead (a **Follow Room** property). That room's
  power and current source drive sync start, mode and power save, as in
  5.3. An audio-only source syncs only if the receiver sends its audio on
  the second output; that is checked on the house (#531).
- **The wiring is the box's.** The driver reads `arcBypassMode` and
  `soloMode`, shows the wiring, and offers to change it with one reversible
  click under Sync Box Settings. It never changes it by itself (as 5.4).

**Superseded 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) AD1, 3.1): on a second
output the followed room drives sync start, mode and stop; its off plan and
its leave plan both stop syncing, and the box stays awake. The wiring
offer keeps its click (4.9).

**No CEC (O18).** Control4 orchestrates power, the signal path and volume.
The driver relies on nothing the box learns over CEC. The offer of 5.4
covers every CEC behaviour of the box: input switching (`cecInputSwitch`,
`hpdInputSwitch`, `hpdInputPortSwitch`) and power save on the TV's standby
(`cecPowersave`).

**Superseded 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) AD6, AD10, 4.9): every
CEC behaviour of the box is turned off by the driver itself and kept off,
not offered (the note under 5.4). The driver still relies on no CEC.

**Open before stage 3** (research for #531, verified versus assumed as
usual):
- How a driver learns a room's power and current source.
  `C4:RegisterVariableListener` exists
  (`docs-driverworks-api/…/36_variable/`); whether it works on a room's
  variables, on OS 3.x and 4.x, is not verified. A probe settles it.
- How Composer connects a box behind a receiver or on a second output, and
  what Director sends it then. Probes P1 to P7 get a case for each wiring.
- How a Listen (audio-only) source shows in the room's variables.

Stage 2 (the client, pairing, identity and state) is the same in every
wiring.

## 6. Entertainment areas

### 6.1 The mapping (the owner's question)

The owner's first guess was that an entertainment area maps to a Control4
room. The research found that this breaks in common cases:
- an area can span two rooms (E6);
- one TV can have several areas: a music area and a film area (E7);
- two boxes can share one area (B27);
- Hue's own PC and TV apps sync areas with no box at all.

No ecosystem the comparables research found maps an area to a room.

**Proposed: the area belongs to the box that drives it.**
- It is the box's **Entertainment Area** setting, picked from the areas the
  box lists, stored by id and followed through renames.
- The area's Control4 rooms are derived from its lamps through the
  existing Hue room to Control4 room mappings. They are shown as
  information and never stored.
- The box device sits in its TV's room, so in the common case (one box, one
  TV, one room, an area of that room's lamps) the area "is" that room. The
  first choice offered is the area whose lamps are in the box's room. It is
  never chosen silently.

**The owner chose this (O3)** over a strict "area = room" mapping.

### 6.2 What the bridge learns

- The resync reads `entertainment_configuration` and `entertainment` (two
  more GETs). Each lamp's `mode` (`normal` or `streaming`) is kept.
- The event stream's area and lamp changes mark streams starting and
  stopping.
- The bridge shows the areas in a new row, and fires two new events, Sync
  Started and Sync Stopped (with the area's name), for any streamer: a box,
  or Hue's own apps (O10).

### 6.3 Lights while their lamps stream

Today a streamed lamp's device keeps its old state, and a command to it
looks delivered while the lamp keeps following the TV (guideline L87). The
proposed behaviour:

| Device | While its lamps stream |
|---|---|
| Hue Light | Shows the last state Hue reported, never goes offline because of the stream, and Status reads "Syncing with the TV (Living Room sync box)". A command is answered at once with the known state, and Last Action says why (O9). |
| Zone light with some lamps streaming | State from the lamps that are not streaming; commands go out as today and the other lamps obey; Status "2 of 6 lamps syncing with the TV". |
| Zone light with all lamps streaming | As a Hue Light. |
| Hue Scene | Recalled as today; Keypad Follows "Room/zone lights" reads only the lamps that are not streaming; Status says which lamps keep syncing. |
| Hue Motion Sensor | Unchanged, unless check T8 shows MotionAware stops while its lamps stream. |

**When the stream ends, the lights go back to what they were set to before
it started (O11).**
- The bridge keeps each streamed lamp's last state from before the stream.
  Hue keeps reporting it while the lamp streams, so the light devices show
  it all along.
- At the stream's end, wherever Hue's end state differs from that state, the
  bridge restores it, coalesced per room or zone where it can.
- A Control4 command that came in during the stream, and was answered
  without changing the lamp (O9), is not applied at the end: **the lamps go
  back to their state from before the sync, nothing else** (the owner,
  2026-11-13).
- A Hue Bridge property, **After A Sync Ends**, chooses `Put the lights back`
  (the default) or `As Hue decides`. Hue's own "light state after
  streaming" setting is never written.
- The restore is a Control4 change: programming sees it like any other.

**Amended 2026-12-05** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) AD9, 10.2; the owner's
decision of 2026-12-05, AQ4 reversed: "override their changes in deference
to what the original state was"; it replaces the last word of 2026-12-04).
With After A Sync Ends = `Put the lights back`:
- **The state from before the sync wins** (PB1, PB6): what was asked of a
  lamp during the sync, from Control4 or from Hue (the Hue app, a switch, a
  scene, a Hue automation), is overridden; the lamp gets its state from
  before the sync (a gradient's points and an effect included, N2), as
  this section first said.
- **Always sent, faded** (PB3): every lamp that streamed gets one PUT at the
  end, even where Hue's view already matches, because the lamp keeps the
  TV's last frame until a command reaches it (AF10); the PUT fades over 3 s
  (`dynamics.duration` 3000). A lamp that never streamed gets nothing.
- **A command to a streaming lamp is refused** (PB12), as in the table
  above, to a Hue Light or to a zone light whose lamps all stream. One
  given in the last 10 s before the sync ends, or after, is merged into the
  put-back (R8, PB11): a Goodnight's off fades the lamp out.
- With `As Hue decides` nothing is sent after the sync (PB5).
- The scene-aware restore (the room's scene recalled after the film, off or
  warm by the room's light) is #613.

O9 stands in its first half: the sync keeps running and the device says
so.

This departs from the lighting guidelines while a stream runs (L6, L9, L53,
L68): Hue reports no state for a streamed lamp. That departure is **D21**,
written into `docs/c4-lighting-guidelines.md` with the reason.

## 7. Pairing, identity, security

### 7.1 Pairing and discovery

- **Adding a box.** The dealer adds the Hue Sync Box driver from Composer's
  list, like any AV switch, in the TV's room (O13). The bridge's Add From
  Hue does not offer boxes.
- **Finding the box.** By mDNS `_huesync._tcp` (local only, with the
  discovery rules of #490) or a typed address.
- **Pairing.** Pair Sync Box opens a 2-minute window while the owner holds
  the box's button for about 3 s. The token is stored in encrypted
  PersistData, never shown, never logged, and sent only to the paired box.
  The registration is named after the Control4 device, so the owner can
  find it in the Hue Sync app.
- **Forget Pairing** deletes the box's registration. Deleting the device in
  Composer leaves the registration on the box.
- **Amended 2026-12-04** (#602,
  [`syncbox-awake-design.md`](syncbox-awake-design.md) AD6, 4.9): Forget
  Pairing first puts back the box's own settings that the driver turned
  off, reads them, then deletes the registration. Deleting the device sends
  them back once, best effort, and still leaves the registration.

### 7.2 Identity

The box is keyed by its `uniqueId`, the 12-hex id on its label and in its
certificate.
- **TLS.** The leaf certificate chains to Hue's `root-hsb` CA. The driver
  pins that CA (`certs/hsb_ca.pem`), checks the leaf's name against the
  paired id with an unkeyed `GET /api/v1/device`, and runs the decoy TLS
  self-check, all before the first keyed request of every start and every
  new address.
- **A moved box** is followed by its id. The same residual risk as #491
  goes into `SECURITY.md`.
- **A box with a new id** (a replacement) is only suggested, never linked
  by itself.
- **A factory-reset box** is the same box: its id stays, only the token
  goes, so the owner pairs it again.

### 7.3 Security

The rules of the 2026-11-13 review apply from the first line:
- every number through `common/num.lua`, every peer text capped;
- one request in flight per box, with bodies over 256 KB refused;
- redirects refused on keyed requests;
- messages from other drivers trusted only as hints.

The bridge's key never reaches the box driver. The driver never changes the box's bridge link or its area list without a
click.
- **Taking over** another app's stream is automatic, as the owner decided
  (O12). When the box reports the bridge busy, the box asks the bridge to
  stop that area's stream and starts its own. Last Action and the Sync
  Taken Over event say whose sync it replaced. Home Assistant does the
  same.

## 8. Lifecycle defaults (from `edge-cases-syncbox.md`)

- Nothing is created by itself. Discovery lists and hints; a box device is
  added by a click; registering needs the owner's hand on the box.
- The 5-minute offline rule, the refused-key re-check and the "undelivered"
  answer work per box as on the bridge (#428). A bridge outage never takes
  the box offline.
- Anything programming refers to (an area, a preset) can be re-pointed in
  one place. When Hue re-creates an area under a new id, the same-name
  successor is offered once, never applied by itself.
- Two-way names for the box's name, as 1.2 decided for lights, scenes and
  motion sensors. Input names are only shown and offered (O14).

## 9. Testing and the release train

### 9.1 Without a box

- **Specs.** A fake box in `tests/helpers/fake_c4.lua` (a responder for
  HTTPS transfers to its address), hand-written fixtures from the public
  field names (`tests/fixtures/hue_syncbox.lua`), and the AV switch proxy in
  the fake runtime.
- **Probes P1–P7** on the house through the dev loop. They need no box, but
  they change one room's AV connections in Composer while they run. They
  settle what Director sends at Room Off, the parameter shapes and the
  command order.
- **Checks T0–T9** of the entertainment research. Any sync source can
  stream to a bridge area, including Hue's desktop Sync app, so most need
  no box. They settle what the bridge reports and answers while lamps
  stream.

### 9.2 With a box

Pairing, real fixtures recorded from the box (which replace the
hand-written ones), routing through the box, CEC fights, and power save.
**The house has an 8K box (HSB2, O1)** in the bedroom, wired today
sources → box → AV receiver → TV (in line). The receiver has a second HDMI
output, so the owner may move the box to it (the second-output wiring,
5.8); the house then checks that wiring, and the other two are covered by
the fake box and probes. Whether the receiver's second output carries audio
for an audio-only source is a house check (#531). These checks need the
owner's hands for the button.

### 9.3 Releases

- **2.0 begins the 2.x train.** The minimum OS stays 3.3.0, no existing
  device changes, and every driver keeps its capabilities. The new box
  driver's capabilities and connection ids are frozen before
  `v2.0-beta.1`. The bridge's new connection needs no reboot. The scene,
  light and zone light changes of 6.3 are Lua only.
- **Prereleases.** `v2.0-beta.N`, as for motion (#268): the house where a
  box exists, an outside tester otherwise.
- **The promises "until 2.0".** The 37 hidden 1.1 action aliases and the
  hidden On State Follows property go in 2.0, as announced (O15), in the
  first commit that names 2.0.
- **Build order.** Four beta stages, each one PR:
  1. The `common/` move and the bridge's entertainment awareness, with the
     light devices of 6.3. Testable now, with T0–T9.
  2. The box driver's client, pairing, identity and state.
  3. The AV switch, routing and sequencing (P1–P7).
  4. Programming, the four UI Buttons, the time-of-day periods and the
     offers. **Amended 2026-12-04** (#603,
     [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1): the
     periods this stage built (#568) are removed; each room session gets
     full brightness and intensity once instead.

## 10. The owner's decisions (2026-11-13)

The proposed answers went to the owner question by question (issue #517).
His answers, quoted where they changed the proposal:

| # | Question | Decision |
|---|---|---|
| O1 | Hardware | The house has a **Hue Play HDMI Sync Box 8K (HSB2)** |
| O2 | Models | **Bridge-linked boxes only:** HSB1, HSB2, HSB3 with a bridge. No standalone mode, no camera |
| O3 | Areas | **The box owns its area**, picked from its list; its Control4 rooms are derived |
| O4 | Input switching | **Control4 owns inputs.** The box's own switching is offered off with one reversible click; the driver never switches back. **Superseded 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md)): the first half by AD6 and AD10 (the driver turns the box's switching off by itself and keeps it off, 4.9); the second by AD8 (during a session an input Control4 did not select is put back at once, 8.2). "Control4 owns inputs" stands |
| O5 | Selecting a source | Changed: "I always want syncing, but I want to do different things depending on the source. If it's an apple TV you'd get movie style syncing, if it's a game console you switch to the game mode, if it's an audio only source you get the music style syncing. The brightness or intensity of the syncing depends on time of day, but can be manually adjusted easily from navigators or remotes, or halo remotes or touch screens" (5.3). **Superseded 2026-12-04 in its time of day** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1 to LD3, LD6): "Remove all the time of day stuff and just go for max brightness and intensity all the time": full brightness and intensity once per room session; adjusting them from Navigators, remotes, Halo remotes and touch screens stands (4.4) |
| O6 | Room Off | Changed: "If the room turns off power save, if the box drops out of the path but room still on, stop sync, keep picture" (5.3). **Superseded 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD1): "For all wiring topologies, lets just design for rest awake, not power save": Room Off stops syncing and keeps the picture too |
| O7 | Navigator | **Watch-menu buttons** (5.6) |
| O8 | Sync brightness as a light | **No:** commands, a variable, the buttons |
| O9 | A command to a syncing lamp | **Leave the sync running and say so**. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD9, PB12): stands in its first half; with After A Sync Ends = Put the lights back the command is also sent, kept by the bridge and applied when the sync ends |
| O10 | Streams with no box | **The bridge's Sync Started and Sync Stopped events**, for any streamer |
| O11 | After a sync ends | Changed: "Go back to whatever those lights were set to before sync started" (6.3). **Superseded 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD9): "we should queue up whatever was asked of the light during sync and apply the end state, if nothing is asked during sync we apply the before sync state": the last word wins, a Hue automation's change included. **Reversed 2026-12-05** (#606 AQ4, #613): "override their changes in deference to what the original state was": the state from before the sync again, always sent, faded, a command given as the sync ends aside (R8) |
| O12 | Another app is syncing | Changed: **take over silently** (7.3) |
| O13 | Adding a box | **From Composer's driver list** only |
| O14 | Names | **Two-way for the box's name**; input names only offered |
| O15 | The "until 2.0" promises | **Removed in 2.0 as announced** |
| O16 | Adjusting from Navigators and remotes | **Several Watch-menu buttons:** Hue Sync, Sync Brighter, Sync Dimmer, Sync Intensity (5.6) |
| O17 | Wirings (2026-11-16, #531) | "I'd still want the sync box driver to work in all the modes, this driver isn't just for me": **in line, behind a receiver, and from a receiver's second output** (5.8) |
| O18 | CEC (2026-11-16, #531) | "I want control 4 to orchestrate the power and signal path and volume control": **the driver relies on no CEC**, and offers to turn the box's CEC behaviours off (5.8). **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD6, AD10): the driver turns them off by itself and keeps them off (4.9); it still relies on no CEC |

Settled the same day, after the first round:
- **The house's box** is in the bedroom: sources → box → AV receiver → TV
  today; it may move to the receiver's second output (9.2, 5.8).
- **The periods:** Evening starts 1 hour before the controller's sunset; a
  manual adjustment is never overridden by a period boundary (5.3).
  **Superseded 2026-12-04** (#603,
  [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1 to LD3): the
  periods are removed. The levels are set once per room session, and a
  change from the Hue app, the box or programming stays until the room
  turns off (5.3).
- **Commands during a sync** are not applied when it ends; the lamps go
  back to their state from before the sync (6.3). **Superseded 2026-12-04**
  (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD9): with
  Put the lights back, what was asked during the sync is what the lamps get
  when it ends, and their state from before the sync only when nothing was
  asked.

**Added 2026-12-04 (#602, owner, #606):** the answers AQ1 to AQ5 and the
decisions AD1 to AD12 of
[`syncbox-awake-design.md`](syncbox-awake-design.md) 2.1 and 2.2 (the box
rests awake; its own automations are kept off by the driver; an input
Control4 did not select is put back during a session; the last word wins
when a sync ends (amended 2026-12-05: the state from before the sync
wins, R8 aside); a sync Control4 did not ask for is stopped while its plan
says off or Do not sync).

**Added 2026-12-04 (#603, owner, #606):** the decisions LD1 to LD7 of
[`syncbox-levels-design.md`](syncbox-levels-design.md) 1.3: the time-of-day
periods are removed; when a room turns on and Control4 syncs, the driver
sets brightness 200 and the intensity `intense` for video, game and music
in one write, once, and sends neither again until the room has been off and
comes on again; Next Intensity and the Sync Intensity button step down,
Intense, High, Moderate, Subtle, then Intense (LQ1, #606); levels that
follow the room's light are #604's.
