# hdmi-sync-design: history

Sections moved out of [`hdmi-sync-design.md`](../hdmi-sync-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 1. The owner's request (2026-11-13)

"enable the use of all of the HDMI sync functions that hue supports with the
optional HDMI boxes, supporting all available models of that box and
features of that box. In control4 I'd want the ability to use the hdmi box
like any HDMI switcher, with auto routing and sequencing once the
connections are made, and programmatic control in c4 over the hdmi box. We
need to understand how the concept of entertainment zones in Hue,
associated with the sycn boxes will best translate over to control4. first
guess is that an entertainment zone should map to a room in c4."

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
     [`syncbox-levels-design.md`](../syncbox-levels-design.md) LD1): the
     periods this stage built (#568) are removed; each room session gets
     full brightness and intensity once instead.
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
[`syncbox-awake-design.md`](../syncbox-awake-design.md) 7.4, 7.6): the cure
stops and starts a sync with no picture for a few seconds. That stop,
inside the cure's window, is no sync stop: a hand-set hold stays, and the
cure's start carries the levels the box had.

**Superseded 2026-12-04** (#603,
[`syncbox-levels-design.md`](../syncbox-levels-design.md) LD1 to LD4, 3.2 to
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
[`syncbox-awake-design.md`](../syncbox-awake-design.md) AD1, 3.1, 3.2): O6's
power save at Room Off is withdrawn. Both cases stop syncing and keep the
picture, and the box rests awake in every wiring. The properties At Room
Off and When The Source Leaves The Box are removed; an install that had
Power save selected now stops syncing at Room Off (3.3).
