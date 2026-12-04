# 2.0 sync box rests awake: keep-awake, ready before video, a sync with no picture, and the put-back

The coordinator's contract for issue #602 (part of #514), written on
2026-12-03 against `main` at 4892af2 (the house runs `v2.0-beta.6`, build
739). It follows the hardware findings of #598 and the owner's decisions of
the same evening. Status: **contract, before any code.** It waits for the
owner's answers to AQ1 to AQ5 (section 15) and for the measurements marked
"before" in section 14. Every builder works against this text; a change goes
through the coordinator.

Branch `feature/rest-awake-602`, created from `main` by the coordinator
before any agent starts; the PR carries "Closes #602". Nine agents edit
disjoint files at the same time (section 16).

It builds on the 2.0 design ([`hdmi-sync-design.md`](hdmi-sync-design.md)),
the contracts ([`hdmi-sync-contracts.md`](hdmi-sync-contracts.md)), the
Resume Guard ([`syncbox-resync-design.md`](syncbox-resync-design.md)), the
lifecycle cases ([`edge-cases-syncbox.md`](edge-cases-syncbox.md)), the
fakes' rules ([`syncbox-behaviour.md`](syncbox-behaviour.md)), the wirings
research ([`syncbox-wirings-research.md`](syncbox-wirings-research.md)), the
Control4 research ([`syncbox-control4-research.md`](syncbox-control4-research.md)),
the API research ([`syncbox-api-research.md`](syncbox-api-research.md)), the
probes ([`syncbox-probes.md`](syncbox-probes.md)) and the lighting checklist
([`c4-lighting-guidelines.md`](c4-lighting-guidelines.md)). Six research
notes (every way the box ends up asleep; what changes in the driver; what
Control4 allows before video; a sync with no picture and the input; the
bridge's put-back; the lifecycle cases) and two critiques (completeness; the
owner's rules) were written on 2026-12-03 as working notes of the session
that cut this contract. What they settled is in sections 3 to 11, how their
conflicts were settled is in section 19, and the coordinator archives them in
GitHub Discussions.

**Markers.** [house #598 hh:mm:ss] is a measurement on the house's box that
evening: the box's own fields read once a second by a read-only VM script,
the bridge's event stream recorded on the VM, and Composer's log of both
drivers (the raw notes stay on the VM; the tables are in the #598 comment of
2026-12-03). [code: file:line] is `main` at 4892af2. [verified: SDK file]
cites the DriverWorks documentation under `~/c4-tools/reference/` (prefixes
in Sources). SBnn is a rule of [`syncbox-behaviour.md`](syncbox-behaviour.md)
with its own marker. [assumed] is not measured and not documented.

## 1. The problem and the evidence

### 1.1 What the owner saw

On the house's box (a Hue Play HDMI Sync Box 8K, HSB2, firmware 3.6.0, on a
receiver's second, mirror, HDMI output; box input 1; the box's own HDMI
output not connected; one entertainment area with one gradient lightstrip):
the box and the Hue app said sync ran while the lamp was black, very dim
white, or frozen. #598 records three faults behind it. Two are ours (the
bridge driver's put-back); the third is the box: woken from power save while
it sat on another input, it syncs with no picture.

### 1.2 What was measured (2026-12-03)

Starts, receiver on and playing unless noted. Times are from the box's own
log (one read a second), which is the clock every constant below uses
(1.3, U5).

| Box rested in | Input at the start | Result |
|---|---|---|
| Power save | already input 1; the driver's one-PUT start, receiver powering on [house #598 22:14:04] | specs 6.5 s after the wake, `linked` 10.5 s |
| Power save | already input 1; the one-PUT start [house #598 22:32:12] | specs 2.4 s, `linked` 8.3 s (the test script's own reads timed 5.3 s) |
| Power save | already input 1; a start from the Hue app [house #598 21:57:14] | picture |
| Power save | another input; `hdmiSource` in the wake PUT, receiver powering on [house #598 21:41:24] | no picture until the Hue app stopped sync 12 minutes later |
| Power save | another input; `hdmiSource` in the wake PUT [house #598 22:16:46] | no picture for 3 minutes, until the remedies |
| Power save | another input; wake, `hdmiSource` 2.5 s later [house #598 22:21:19] | no picture for 93 s, until a re-seat |
| Power save | another input; wake, `hdmiSource` 20 s later [house #598 22:29:43] | no picture for 33 s, until a re-seat |
| Passthrough (awake, sync off) | another input; `hdmiSource` in the start PUT [house #598 22:28:34] | specs 1.1 s after the PUT (script: 1.4 s); this box had switched inputs since its last wake (U1) |

Remedies on the stuck box, each watched for 15 s [house #598 22:18:57 to
22:20:03, 22:22:55, 22:30:38]:

| Remedy | Result |
|---|---|
| `hdmiSource` to the same input again | no picture |
| `hdmiActive` true again | no picture |
| `syncActive` false, 3 s, true | no picture |
| `hdmiSource` to another input, 3 s, back | specs 6.8 s, 4.4 s and 5.2 s after the read that showed the box back (n=3 timed by the box's log, four runs in all); the box kept `syncActive` true and the area active throughout |

Facts the sections below rest on:

| # | Fact | Status |
|---|---|---|
| AF1 | `hdmiActive` turns false at every entry into power save and true at every wake (SB4) | [house #598, n=10: 22:10:47 to 22:32:12] |
| AF2 | A `linked` selected input reads `plugged` once the box is in power save (SB72) | [house #598 22:10:47.6] |
| AF3 | Only the selected input ever reads `linked`: input 1 read `plugged` whenever the box selected input 2, its source still playing | [house #598 22:15:53, 22:27:41, 22:28:50] |
| AF4 | With no signal on the selected input the box reports `contentSpecs` `0 x 0 @ 0 - SDR`, `videoSyncSupported` false; `audioSyncSupported` may still read true | [house #598 22:09:14]; settles Q7 of the resync design |
| AF5 | The picture's fields come first: `contentSpecs` and `videoSyncSupported` change, and the input reads `linked` 2.7 to 5.9 s later | [house #598, n=9: 22:09:25, 22:10:37, 22:14:11, 22:14:30, 22:20:03, 22:23:04, 22:28:35, 22:30:48, 22:32:15] |
| AF6 | A sync with no picture is neither refused nor reverted: `syncActive` true, `hue.connectionState` streaming, the area active, the input `plugged`, specs as AF4, for up to 12 minutes | [house #598 21:41 to 21:53]; a fourth case for SB125 |
| AF7 | A short press of the box's button selects the next input and keeps the sync mode (input 1 to 2; `syncActive` stayed true) | [house #598 22:04:43] |
| AF8 | The Hue app's "off" put the box in power save; a wake 11 s later on the same, wired input repaired a box that had synced with no picture | [house #598 21:57:04, 21:57:14], n=1 |
| AF9 | An ordinary resync (24 to 60 Hz, HDR to Dolby Vision) goes to `passthrough` with specs `0 x 0` for 6 to 11 s, then the box syncs again by itself (the house box's auto-sync) | [house #598 22:10:34 to :40, 22:14:23 to :34, 21:59:04 to :11] |
| AF10 | The bridge: a stream's start and stop carry only `mode`; the area's status comes first and the lamp's `mode` about 1.0 s later; no end-state report follows a stop; after a stop the lamp keeps the last streamed frame until a command reaches it; a PUT to a streaming lamp answers 200 and changes only the REST view | [house #598: starts 21:41:24, 21:56:01, 22:10:40; stops 21:40:37, 21:53:14, 22:10:49; PUT 21:49:55] |
| AF11 | With a 1 s VM poll, the driver's poll and the Hue app all reading the box, 5 TLS handshakes timed out in about 150 s (about 4 %) | [house #598 22:26 to 22:28]; a failed read is not "asleep" |
| AF12 | The Resume Guard held two deliberate stops from the Hue app as resyncs (`held as a resync (link)`), because the input had never read `linked` during that sync | [house #598 21:53:15, 21:56:54] |
| AF13 | After the box's button moved the input, the driver logged the change and did nothing; Status kept `Video, …, brightness … %` | [house #598 22:04:43] |
| AF14 | The house box's wiring reads `second_output`: the driver's Follow Room writes at Room On (21:41:24, 22:14:04) come only from `follow.lua`, which acts only on that wiring [code: `syncbox/follow.lua` header; `syncbox/state.lua:490-497`] | inferred; no behaviour snapshot of the house box exists (AM1) |

### 1.3 What the evidence does not settle

- **U1, the rule behind the stuck input.** Four times the box woke on input
  A and the first selection of input B then never linked (22:16:46,
  22:21:19, 22:29:43; 21:41 inferred, U3). Two rules fit every run:
  **H-a**, the first input switch after any wake is lost; **H-b**, an input
  other than the one the box woke on links only the second time the box is
  switched to it from another input (selecting the input it is already on
  changed nothing, 1.2's remedies). The two
  "awake box links at once" runs do not tell them apart: at 22:09:25 the box
  had woken on input 1 at 21:57:14 and the button had moved it to 2, so the
  switch back to 1 was its second switch and back to the input it woke on;
  at 22:28:34 the box had woken on input 2 at 22:21:19 and had been
  re-seated since. The cure is therefore chosen by measurements (AM3 to
  AM6, section 14), and the no-picture watchdog (section 6) ships whatever
  they show, as the safety net.
- **U2, where it applies.** One HSB2 on firmware 3.6.0, on one receiver's
  mirror output. In the stuck state the input reads `plugged` (+5 V
  present) and gets no signal, so the receiver's output-2 handshake may be
  the cause rather than the box (the owner suspected the mirror port). In
  line, behind a receiver, HSB1 and HSB3 it is [assumed: unknown]. The
  fakes carry it as an option per scenario, not as a rule of every box
  (16.1, agent G).
- **U3, how 21:41 started on another input.** The button press that moved
  the box was at 22:04:43, later. The 21:41:24 PUT carried `hdmiSource`
  because `follow.lua` adds it when the model's input differs from the
  Composer binding's, or when there is no model [code:
  `syncbox/follow.lua:230-242`]. Either the box was on another input before
  21:41 for a cause not on record (its own CEC or hot-plug switching, the
  day's probe runs), or the driver had no model then. AM19 reads the
  Composer log for the state line before 21:41:24.
- **U4, the freeze #598 was opened for** (19:23 and 19:35 to 19:37: a
  resync, then the box's own auto-sync restart, frozen dim colours, cleared
  by a Hue-app stop and start) may be a different fault: no input change and
  no wake elsewhere is on record, sync off and on cleared it (it did not clear
  the stuck input), and a Hue smart scene was recalled on the streaming lamp
  at 19:38:36. This contract does not claim to fix it; #598 stays open for
  it. The no-picture watchdog reads the box's HDMI fields only, so a lamp
  that freezes while the box shows a picture is invisible to it.
- **U5, two clocks.** The test script's step times and the box's log differ
  by up to 2 to 3 s. Every constant here comes from the box's log.
- **U6, time awake.** "However long the box has been awake" was tested only
  up to 20 s after a wake (22:29:43 to 22:30:05). Nothing here depends on the
  fault fading with time.

### 1.4 What the drivers did wrong

- The sync box driver kept reporting a sync with no picture as a good sync,
  armed the Resume Guard on it, and left the box on the wrong input after the
  button press (AF13). Its model already holds the input status, the specs
  and the support flag [code: `syncbox/state.lua:244-326`]; nothing reads
  them while a sync runs except the guard's spec signature.
- The Resume Guard read "the input is not linked" as evidence of an HDMI
  change for a sync that never had a picture (AF12), held two deliberate
  stops for 20 s, fired Sync Interrupted and kept the bridge's keep (section
  9).
- The bridge driver's put-back sent `off` twice to a lamp nobody had turned
  off, and once sent nothing to a lamp that stayed in the TV's last colour
  with the room off (section 10).

## 2. The owner's decisions, and what they mean

### 2.1 The decisions (owner, 2026-12-03, verbatim)

> "For all wiring topologies, lets just design for rest awake, not power
> save. I'm gonna go out on a limb and assume the thing will always work
> better if its not coming out of sleep. We actually want to poll it
> periodically and make sure it's awake and not sleeping, and check for that
> before we allow a video scene to power on if a sync box is part of it."

Earlier the same evening:

> "I think we should get creative about solo mode with mirror ports, like we
> should never allow the box into power save mode, or if we do, we wake the
> box and set the input before the AVR is turned on and allow the box to
> settle, then allow the AVR to come up after that."

The house was set to `At Room Off` = `Stop syncing and keep the picture` that
evening as the interim setting [house #598, Composer read-back].

### 2.2 What they mean here

| # | Decision | Where |
|---|---|---|
| AD1 | The box rests awake in every wiring. The driver never sends power save by itself; Room Off and a source that leaves the box stop syncing and keep the picture | section 3 |
| AD2 | The driver checks on every read that the box is awake and wakes it when it sleeps, within bounds it says on Last Action | section 4 |
| AD3 | Before a sync starts in a room whose video passes the box, the box is checked (awake, on the input Control4 connects) and what is off is fixed first | section 5 |
| AD4 | The earlier idea (the box set first, the receiver after) becomes the standing state: an awake box already waits on its input. Where a dealer builds the start in programming, the driver offers what that scene needs to wait (5.4) | sections 4, 5 |
| AD5 | A sync with no picture is shown and repaired within bounds; the input Control4 expects is kept; the guard and the put-back faults are fixed | sections 6 to 10 |

### 2.3 What Control4 allows, in plain words

No DriverWorks mechanism lets one driver delay, gate or order another
device's power-on or input (5.1, verified across the API, proxy and XML
documentation). When a room starts video, Director sends every device on the
path its commands at once (the house measured `ON`, `CONNECT_OUTPUT` and
`SET_INPUT` to an in-line box within about 12 ms [house: #557 comments]). So
"check before we allow a video scene to power on" cannot be a hold on the
receiver or the TV. What ships instead:

1. **Readiness as a standing state.** The box rests awake, and the poll
   keeps it awake (section 4), so the check has already passed whenever
   video starts.
2. **A pre-flight inside the driver** at each start from rest: one fresh
   read, then the fix (wake, input) before the sync starts, in parallel with
   the receiver's and the TV's own boot, which took 6.5 s or more to give the
   box a picture on the house (5.2).
3. **A sync start gated on that read**: the driver's own sync starts only
   after the check (5.2).
4. **For scenes a dealer builds** (a keypad button, a programmed Watch): a
   Sync Ready variable, events and conditional and a Get Ready command, so
   the scene can wait for the box before it selects the source (5.4). A
   Navigator Watch pick reaches Director before any programming runs and
   cannot be held by a driver or by programming.

### 2.4 What the owner should know

- **The interim setting probably still lets the box sleep.** With
  `inactivePowersave` at the box's default (20 minutes, [assumed: F8 of
  `edge-cases-syncbox.md`]) and nothing linked after Room Off, the box goes
  to power save about 20 minutes after every Room Off (SB77). That is
  harmless while nothing moves its input before the next start. Nothing is
  changed on the box from here; AM1 reads the value.
- **Events 9 and 10 fire at night** until the box's own power-save triggers
  are off: each sleep fires Power Save and each wake Powered On (they stay
  honest, C1.9). With the idle timer at 20 minutes that is about three pairs
  an hour. The manual and the CHANGELOG say so.
- **Firmware updates.** Whether the box installs its nightly update while
  awake is unknown and takes longer than a minute to learn; it is parked
  (section 18) and watched on the Firmware row.
- **Auto-sync becomes likely.** A box that rests in passthrough syncs by
  itself when a source links, whatever Control4's plan says (SB73); before,
  power save prevented it. AQ5.
- **In line and behind a receiver ship partly assumed.** The stuck input,
  whether a woken box wakes the TV over CEC, and what the TV shows from a box
  whose input is dark are unmeasured there (section 14, parked). The acts
  that would be visible in those wirings are offered or reactive, not
  proactive (AR9).

### 2.5 Rules behind every section

They extend the eight rules of `edge-cases-syncbox.md` and the nine of the
resync design.

1. **AR1. Awake is the rest state.** The driver sends power save only on
   Control4 programming's explicit Power Save command (AQ2), never by itself.
2. **AR2. A wake is a wake.** The keep-awake write is `{"hdmiActive": true}`
   alone (SB34): never `mode` or `syncActive`, which start a sync (SB31,
   SB32), and never `hdmiSource` in the same PUT. A selection made before a
   wake (recipe SR1, 5.3) is its own earlier PUT.
3. **AR3. A failed read is never "asleep".** An unknown or contradictory
   state writes nothing (4.1).
4. **AR4. Control4 owns inputs.** Input writes go only toward Control4's
   own input: Director's route or a Composer connection (8.1), never a
   guessed one. Automatically only away from an input that reads `unplugged`
   and has no Composer connection (AQ3); everything else is offered.
5. **AR5. The box's own settings change only by a click** (rule 5 and B24
   of `edge-cases-syncbox.md`), unless the owner answers AQ1 otherwise.
6. **AR6. A re-seat runs only on evidence** (an input at risk, 5.3, or a
   dark sync, section 6), is bounded, is invisible to programming, is tagged,
   and is kept by the guard.
7. **AR7. Control4 wins.** Any Control4 write supersedes a keep-awake, re-seat
   or input-fix write; a Control4 stop or Power Save is never undone.
8. **AR8. Every loop has a clock, a cap and an end**, and a Last Action line
   for every give-up.
9. **AR9. Every wiring, every house.** Nothing depends on this house. Where
   a fault is measured (a receiver's second output) the driver acts ahead of
   it; where it is not (in line, behind a receiver) the driver acts only on
   what it sees (a dark sync), because there any input change shows on the
   TV. Below, **the display wirings** are in line and behind a receiver,
   where the box's own output carries the picture.
10. **AR10. No CEC reliance, no internet.** Only the box's own API is read.
11. **AR11. No new steady reads.** Keep-awake rides the poll; a re-seat
    hurries the poll to 1 s for at most 15 s (AF11).

### 2.6 Rules and rows this contract amends

The coordinator writes a dated pointer to this contract at each; history
stays as written.

| Where | Today | Becomes |
|---|---|---|
| `hdmi-sync-design.md` O6, 5.3; contracts C1.4 (two rows), C4 (`OFF`, `DISCONNECT_OUTPUT`) | Room Off puts the box in power save by default | AD1: Room Off and a leaving source stop syncing; both rows removed (3.2) |
| `edge-cases-syncbox.md` I2, I3, I5, recommendation 6 | the TV's off leaves the box asleep; one write wakes and selects; Room Off powers the box down | section 4 wakes it; the one-write wake plus input is the measured stuck recipe (5.3); Room Off stops syncing |
| `edge-cases-syncbox.md` C14; `syncbox-wirings-research.md` W15 | nothing sent at start; "waking ... the box at start" forbidden | nothing at start **except the wake**, after the identity check and two reads (4.7), by the owner's decision |
| `syncbox-resync-design.md` rule 5 ("never wake a box on a read"), row S7 ("wake blind; write the idle timer") | | scoped to the guard: the guard still never wakes, writes `behavior` or resumes after a sleep; keep-awake is a separate owner with its own rules (section 4) |
| `syncbox-resync-design.md` S10 (auto-sync against an off plan: not guarded) | | far likelier under rest awake; AQ5 decides |
| `syncbox-resync-design.md` rung 4 | a missing link is evidence | only once a picture was seen, or while the sync is young (section 9) |
| `edge-cases-syncbox.md` rule 4, I1, Q3; design O4 ("never switches back") | | a narrow exception if the owner answers AQ3 yes (8.2) |
| `edge-cases-syncbox.md` §7 ("no writes to the power-save settings"); `offers.lua` header ("usbPowersave, inactivePowersave never written") | | written by the offered "Keep the box awake" click only (4.9), or as AQ1 decides |
| `hdmi-sync-design.md` 6.3; `hdmi-sync-stage1-design.md` §2, §4.3; resync design V8 | the put-back only "wherever Hue's end state differs" | always, to every lamp that streamed (section 10) |

## 3. Rest awake

### 3.1 Room Off, and a source that leaves the box

- **In line and behind a receiver** (`syncbox/av.lua`): `OFF` queues
  `{"syncActive": false}` and tells the proxy `OFF` once a read shows it;
  `DISCONNECT_OUTPUT` without `OFF` (When The Source Leaves The Box) queues
  `{"syncActive": false}`. `ON` and `OFF` only show a power state in Composer
  and Navigator [verified: PP `8_audio_video_switch_proxy_commands/_27-OFF.md`,
  `_28-ON.md`], so Navigator showing the box off while it rests awake is only
  that display. The behind-a-receiver Listen path (#536) is unchanged.
- **A receiver's second output** (`syncbox/follow.lua`): the off plan and
  the leave plan are both `{"syncActive": false}`.
- A box that is not syncing reads the write as done at once (SB33: in
  passthrough `syncActive` false changes nothing), so `OFF` reaches the proxy
  without a wait.

### 3.2 The two properties go

`At Room Off` and `When The Source Leaves The Box` would each keep a single
item, so both rows are removed from `driver.xml` rather than shortened.
Properties may be removed in a driver update [verified: FUND
`14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`]; 2.0 has
shipped only as betas, and the contracts fix names at release
([`hdmi-sync-contracts.md`](hdmi-sync-contracts.md), its header). Removing
the rows also removes the code that reads them, and with it three hazards:

- `av.lua:581` reads `keep = prop == KEEP_PICTURE`, so any other text,
  a nil property included, meant power save [code: `syncbox/av.lua:581`].
  (`_leave` at 605 tests for "Power save" explicitly and is safe.)
- `follow.lua:209-211` `is_power_save` matched "power save" as a
  case-insensitive substring of any text, and `DEFAULT_AT_ROOM_OFF` was power
  save [code: `syncbox/follow.lua:98, 209-218`].
- `route.setting` falls back to the first item, "Power save", for an
  unknown stored value [code: `driver.lua:170, 741-757`].

The tests' ledger (`tests/fixtures/ledger.lua` E16 and the rows that name the
two properties) records the removal as a decision.

### 3.3 An install that has Power save selected

- After "Add or Update Driver" the rows and their stored values are gone
  [assumed: `simplify-research-compat.md` §5.1 records "row and value gone"
  for a removed property, seen going from dev to release builds]. Nothing
  reads them any more, so whatever Director keeps cannot act. Composer check
  AM18 confirms the rows are gone and nothing asks for a restart.
- Room Off then stops syncing. The box, asleep since the last Room Off, is
  woken at the first reads after the update (4.7), and the seat module
  records it as woken on its current input (5.3), so the next start that
  names another input is handled as at risk.
- Last Action once, at the first read after the update: `At Room Off: the
  box now stays awake and only stops syncing (#602)`. The CHANGELOG says the
  same (16.5).

### 3.4 The power surface for programming

Nothing is removed or renumbered: removing events, commands or variables
breaks dealers' programming [verified: FUND
`14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`].

| Item | Today | Under rest awake |
|---|---|---|
| Event 9 Powered On, event 10 Power Save | fire on POWER changes | unchanged; they now fire for the box's own sleeps and the driver's wakes too (honest, C1.9). Descriptions in `driver.xml` say so |
| Variable `POWER` (eighth, `on` or `powersave`) | | unchanged; variable ids follow `AddVariable`'s order, so it stays [code: `syncbox/programming.lua:153-164`] |
| Conditional `BOOL_POWERED_ON` | | unchanged |
| Command Wake | `{"hdmiActive": true}` | unchanged; also ends a Control4 power-save order and a yield (4.4) |
| Command Power Save | `{"mode": "powersave"}` | AQ2. Recommended: honoured as today, and remembered: keep-awake leaves the box asleep (a persisted order, per box id) until Control4 next starts it (4.4). Last Action `Put the box in power save (Control4 programming); it stays asleep until Control4 next starts it` |

Redefining Power Save under its old name as "stop syncing and stay awake" is
rejected: a command named "Put NAME in power save" that silently did
something else breaks "report what is known" (rule 7) and the spirit of the
update rule above.

## 4. The keep-awake check

### 4.1 Awake, asleep, unknown; rested; ready for video

`syncbox/state.lua` adds one derived field, `model.awake`:

| `model.awake` | When |
|---|---|
| `true` | `hdmiActive` true and `mode` one of `passthrough`, `video`, `game`, `music` |
| `false` | `mode` `powersave` and `hdmiActive` false or absent |
| nil (unknown) | anything else: the two disagree, an unknown mode text, both absent, or no read |

SB4 holds on hardware (AF1), so a disagreement means a box or a firmware the
driver does not know: it writes nothing and the Sync row reads `unknown
(<mode>)` as today. A syncing box is awake.

Two stronger states are named, and keep-awake enforces neither:

- **Rested**: awake, not syncing, and on Control4's input where the wiring
  names one (8.1). Ready (5.5) is built on it.
- **Ready for video**: rested, plus a picture on that input once a source
  plays. It cannot be known at rest on a second output (AF3: the input reads
  `linked` only while selected and with a signal), so nothing waits for it.

### 4.2 When it runs

On every good read, after the guard and the seat module have seen it
(`route.on_read`, [code: `driver.lua:1043-1055`]). It adds no read: today the
poller reads every 5 s while the box is awake and every 30 s in power save
[code: `syncbox/poller.lua:87-88`]; the cadence for a box at rest is 4.8.

### 4.3 The wake

- `{"hdmiActive": true}` alone through `tko.set`, tag `{ kind =
  "keep_awake" }`. In power save it goes to passthrough on the current
  input (SB34, [verified: the field's meaning in openHAB's channel types];
  never seen alone on the house box: AM2).
- It is never sent while a Control4 write waits in the queue or a take-over
  runs; any Control4 write supersedes it (the queue's latest-wins, and its
  `opposes` already sets a power-off against a wake [code:
  `syncbox/queue.lua:185-191`]).
- It neither arms nor clears the guard; the guard's rung 0 still releases
  `power` and never resumes after a sleep (AR2, section 9).
- When the box is asleep on an input that is not Control4's input, the
  seat module is asked first (`seat:before_wake`, 16.2): under recipe SR1
  (5.3) it selects Control4's input while the box sleeps; otherwise it lets
  the wake go at once and records the wake (5.3).
- Powered On fires when a read shows the box awake (the box did wake), and
  Last Action names the cause (4.10).

### 4.4 Why the box slept, and what each cause gets

Every sleep the driver did not order is classified at the first read that
shows it, from what preceded it:

| Class | Told by | Keep-awake |
|---|---|---|
| `control4` | the sleep follows programming's Power Save (tag `power_save`) or a persisted Control4 order is set | no wake (FORBIDDEN without a click); the order holds until Control4 next starts the box: Director's `ON` or `SET_INPUT`, a behind-a-receiver room start, Follow Room's sync plan, Start Sync, Toggle Sync or the Hue Sync button when they start, Set Sync Mode to a sync mode, Apply Sync Settings that starts, Resume Sync Now, Wake, Get Ready. It also ends when a read shows the box awake by any cause |
| `idle` | `behavior.inactivePowersave` above 0, and the sleep comes at least that many minutes, less one, after the box last synced or last showed a `linked` port | wake at once (gates 4.5); Attention with the offer (4.9) |
| `cec_usb` | `cecPowersave` or `usbPowersave` 1, and the sleep comes within `CEC_WINDOW_MS` (60 s) of Control4's Room Off or of the box's output leaving `linked` | second output: wake at once. In line and behind a receiver: with Control4's room off, wake, then the sink watch (4.6); with the room on (a person turned the TV off by its own remote), wait until Control4's next `OFF` or start. Attention with the offer |
| `contact` | the first reads after a silence of `SILENCE_MS` (20 s) or more: a reboot, a power cut, Wi-Fi, the driver's own start | wake after the contact settle (4.7) |
| `outside` | none of the above: the Hue Sync or Hue app (AF8), another API client (Home Assistant's power switch writes `mode` [verified per `syncbox-api-research.md` §2.6: its `switch.py:33-41`]), a preset that holds power save (SB49), a learned IR code, the box's button | wake once, after `OUTSIDE_SETTLE_MS` (10 s) and two reads that both show it asleep. A second `outside` sleep within `YIELD_WINDOW_MS` (10 minutes) of that wake **yields**: no more wakes until Control4 next starts the box (the list of `control4`); Status says so |

Two Control4 registrations (another controller or a dealer's test project,
B3 of `edge-cases-syncbox.md`): when a read shows another registration's
`lastUsed` moving just before an `outside` sleep [assumed: when `lastUsed`
moves, SB88; AM12], the yield comes at the first such sleep and Attention
says another controller or app controls the box. The other registration is
never deleted.

### 4.5 Gates (all at the moment of the write)

1. Paired, the identity trusted, online, the registration not refused
   (B5, B6).
2. `model.awake` false (never nil), and the class's own read rule (4.4).
3. No Control4 order, no yield, no give-up, no deferral (4.4, 4.6).
4. No Control4 write waiting in the queue (`q:target()` empty) and no
   take-over asking or waiting.
5. No firmware action: `device.action` absent or reading its idle value
   [assumed: `none`; the actions themselves are `doSoftwareRestart`,
   `doFirmwareUpdate`, `checkForFirmwareUpdates`, verified per
   `syncbox-api-research.md` §2.5; AM1 reads the idle value], and no
   firmware or build change seen in the last `FIRMWARE_SETTLE_MS` (120 s).
   The driver never sends `action` or `update` (SB111).
6. Neither `device.overheating` nor `device.undervolt` (B25; a wake could
   defeat the box's own protection).
7. The budget has room (4.6).

### 4.6 Bounds

- **Budget:** at most `BUDGET` (6) wakes in a rolling hour per box, a wake
  that did not land included. Then keep-awake gives up until Control4 next
  starts the box or the Wake command, with Attention naming the likeliest
  class. A box woken by its own idle timer at the default 20 minutes (3 an
  hour) never reaches it, so it is always woken and the Attention points at
  the click (4.9); only a timer set shorter than 10 minutes can reach the
  budget, and then the same Attention says why the wakes stopped.
- **Yield:** 4.4, `outside`.
- **Sink watch** (in line and behind a receiver, with Control4's room off):
  after a wake, if a read within `SINK_WATCH_MS` (30 s) shows the box's
  output `linked`, the wake has probably woken the TV or the receiver over
  HDMI [assumed: unmeasured, AM9 on a second output and a tester in line].
  Keep-awake then stops waking that box while the room is off (persisted per
  box id); the pre-flight wakes it at the next start (5.2). Attention says
  so, and Sync Box Settings offers `Wake the box while the room is off
  again`.
- **Switched power:** a silence that starts within about 60 s of Room Off and
  ends after Room On, twice, raises one Attention (`the box loses power with
  the room: give it constant power`) and nothing else.

### 4.7 Driver start, a restart, contact after silence

The poller fires `on_online` only after its five-minute offline rule [code:
`syncbox/poller.lua` `OFFLINE_AFTER_MS`; `driver.lua:2565`], so a 30-second
reboot never calls it. Keep-awake keeps its own clock of the last good read:

- **At driver start** (an Update Driver, a Director restart, a controller
  reboot) and **after any silence of `SILENCE_MS` (20 s) or more**: the wake
  goes only after two good reads at least `CONTACT_GAP_MS` (10 s) apart that
  both show the box asleep, with the identity check passed and the same
  firmware and build (a change waits `FIRMWARE_SETTLE_MS`). This is the one
  write allowed at start (2.6, W15 and C14 amended). No input, mode or sync
  is sent at start; the room's state is not replayed (W15, W23 stand).
- A persisted Control4 order (4.4) and a persisted sink-watch latch survive a
  restart [verified: API `26.5_persistence/_4-PersistSetValue.md`: a table
  value is kept with the device; values set before late init are queued].
- A restored project brings back old persisted values; an order is honoured
  but ends at Control4's next start as always, and an old seat record (5.3)
  applies only to a box with the same id.

### 4.8 Cadence and request rate

- **At rest: `IDLE_MS` 10 s** (new in `poller.lua`), while the box is awake,
  not syncing, the guard IDLE, no re-seat running, and Control4 routes
  nothing through it (in line and behind a receiver: no route; second
  output: the followed room off, or no room followed). The driver sets it
  with `p:set_idle(bool)`.
- Unchanged otherwise: 5 s while awake, 30 s asleep (only while keep-awake
  does not act: an order, a yield, a give-up, a gate), 60 s after three
  failures, the guard's 2 s and 1 s, 1 s after a write, hints at least 2 s
  apart (1 s while hurried) [code: `syncbox/poller.lua:87-96`].
- **Why 10 s:** a box resting awake read every 5 s costs 720 requests an
  hour all day (before #602 a box in power save cost 120); 10 s halves that,
  and a sleep is still seen within about 10 s. The pre-flight's own fresh read
  (5.2) covers the seconds before a start, so a slower idle cadence costs no
  correctness. No request limit is published (`syncbox-api-research.md`
  §2.13); the box serves one request at a time, and the only failures on
  record came with three clients and a 1 s poll (AF11).

### 4.9 The box's own settings

| Setting | Treatment |
|---|---|
| `inactivePowersave` (SB61, SB77), `cecPowersave` (SB75), `usbPowersave` (SB76, HSB1 and HSB2) | **OFFERED** (AQ1): one reversible Sync Box Settings choice, `Keep the box awake (turn off its own power save)`, listed while any of them is on. One `PUT /behavior` with only the keys the box has and that are on, set to 0 (flags travel as 0 or 1, SB60; a key the box lacks refuses the whole PUT, SB62). The values are recorded before the PUT, keyed by the box id, as the input offer records its own; `Restore the box's own power save` puts back exactly those. Writing them does not wake the box (SB63 [assumed]). Attention from the first read that sees one on |
| the same, after the click, turned on again (the Hue app, a firmware update, a factory reset) | Attention and the offer again; **FORBIDDEN** to rewrite them by itself: a person who turned idle power save back on in the Hue app must not be silently overruled (AR5) |
| `cecPowersave` in today's "Let Control4 choose inputs" | moves to the new offer, so each key has one writer and one Restore. At load, an existing input-offer record's `cecPowersave` entry moves into the new record for the same box id (said in the log once), so a beta house's Restore still puts it back. "Let Control4 choose inputs" keeps the input switches and `linkAutoSync` |
| `cecInputSwitch`, `hpdInputSwitch`, `hpdInputPortSwitch`, `linkAutoSync` | the existing offer (V9 of the resync design); `linkAutoSync` also gets AQ5's Attention |
| `arcBypassMode`, `soloMode` | the existing wiring offer |
| `device.update` (auto-update and its UTC hour), the version available, `lastCheckedUpdate` | read and shown on the Firmware row (`3.6.0 (API level 14); updates at 03:00`, local time; `; update 3.7.0 waiting`) [assumed: the field names of `syncbox-api-research.md` §2.5; agent D checks them against the fixtures] |
| `overheating`, `undervolt`, `wifiState` | read and reported (B25) |
| `ledMode`, `device.action`, `device.update`, `bluetooth`, the bridge link, `/ir`, `/presets`, `hdrMode` | never written (`edge-cases-syncbox.md` §7, SB111). An awake box's LED at night is the Hue Sync app's setting; the manual says so |

### 4.10 What the owner sees

| Where | Text |
|---|---|
| Status, waking | `Waking the box from power save` |
| Status, Control4's order | `Power save (Control4 programming); wakes at the next start` |
| Status, yielded | `Power save (turned off outside Control4); wakes at the next start` |
| Status, deferred | `Power save (the TV turned off); wakes at Room Off or the next start` |
| Status, a gate | `Power save (firmware update)`, `Power save (overheating)` |
| Last Action, one wake | `Woke the sync box from power save (its own idle power save)`; `... (it slept while the controller restarted)`; `... (it was turned off outside Control4)` |
| Last Action, repeated | one line per hour per class: `Woke the sync box from power save 3 times in the last hour (its own idle power save; Keep the box awake in Sync Box Settings stops it)` |
| Attention, idle | `Living Room Sync Box goes to power save by itself (its idle timer, 20 minutes): Keep the box awake in Sync Box Settings` |
| Attention, CEC or USB | `Living Room Sync Box goes to power save when the TV turns off (its CEC power save): Keep the box awake in Sync Box Settings` |
| Attention, budget | `The sync box keeps going to power save (6 times in the last hour); the driver stopped waking it until Control4 next starts it` |
| Attention, sink watch | `Waking the sync box seems to turn on the TV or receiver; the driver no longer wakes it while the room is off` |
| Attention, two registrations | `Another controller or app controls this box (2 Control4 registrations)` |

Attention is the end of the Status row plus one log warning in this driver
(V11 of the resync design). Every text stays within the row's 256 bytes.

## 5. Ready before video

### 5.1 What Control4 allows

| Mechanism | What the documentation says | Can it hold back the receiver or TV? |
|---|---|---|
| The box's `ON`, `OFF` and `INPUT_OUTPUT_CHANGED` | `ON` and `OFF` only show a power state [verified: PP `8_audio_video_switch_proxy_commands/_27-OFF.md`, `_28-ON.md`]; Director did not wait for the box's `ON` before `SET_INPUT` [house: #557 comments] | No |
| `<config>` `power_delay`, `power_command_delay`, `power_command_needed`, `power_management_method` | elements of a device's own `<config>`, shown in a sample TV driver, with no documented meaning [verified: XML `15_common_xml/_53-powermanagementmethod.md`, `_54-powercommanddelay.md`, `_55-powerdelay.md`, `_56-powercommandneeded.md`] | No: another device's own driver, undocumented |
| IR `delayafter` | per IR code of the device itself [verified: XML `15_common_xml/_65-delayafter.md`] | No |
| Room commands (`C4:SendToDevice` to the room) | a driver could turn a room off or select a source | **FORBIDDEN**: Control4 owns source selection and pathing and discourages drivers from selecting other devices [verified: PP `116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`] |
| Wiring the box into the path on a second output | a path the cables do not have (choice C of `syncbox-wirings-research.md` §4.1) | **FORBIDDEN**; the manual already says so |
| A "not ready" icon on the Hue Sync button | icon states live in `<capabilities>` | Not done: a capabilities change costs every install a controller reboot |

Nothing documented differs between OS 3.x and 4.x for any of this; every API
used is at or below the 3.3.0 floor (section 13). So readiness is prepared
beforehand and checked in parallel, and dealer-built scenes can wait for it.

### 5.2 The pre-flight

1. **The trigger.** In line and behind a receiver, Director's `ON` or
   `SET_INPUT`, and behind a receiver `av:room_changed`; on a second output,
   Follow Room's plan after the room's 1 s settle [code:
   `syncbox/room.lua:131-132`] (Director sends that box nothing, house P11).
2. **A fresh read, for a start from rest only.** When the box was not
   syncing at its last read and nothing was routed through it (or the
   followed room was off), the start waits for a read no older than
   `FRESH_MS` (2 s): `p:soon("preflight")`, at most `PREFLIGHT_MAX_MS` (3 s),
   then the last read. A change while watching (zapping, a mode change) does
   not wait, so in-line zapping gains no delay. The receiver and the TV boot
   in parallel; on the house the receiver took 6.5 s to give the box a
   picture (1.2).
3. **The branch**, from that read (5.3 for the recipes):

   | The box | The start |
   |---|---|
   | awake, on Control4's input, not at risk | one PUT `{mode, syncActive, ...}` as today |
   | awake, on another input, not at risk | one PUT with `hdmiSource` as today (AF table: 1.1 s) |
   | asleep, on Control4's input | one PUT with the wake, as today (AF table: 2.4 to 6.5 s to specs) |
   | asleep on another input, or awake with Control4's input at risk | the recipe of 5.3 |
   | unknown, offline, refused | as today: nothing sent, the last known state answered (I15, W23) |

4. **The sync start is gated on that read**: nothing starts before the
   check. A start the box refuses is reported as today.
5. **After the start lands**: the no-picture watchdog (section 6) and, on a
   second output with the input at risk, the re-seat at once (5.3).
6. **Room Off during a pre-flight or a re-seat**: the off plan supersedes
   (the queue's latest-wins); the seat module aborts and still sends its
   back write if it left the box on the away input, so the box rests on
   Control4's input (7.6).

### 5.3 Inputs at risk, and the start recipes

**The seat record** (in `syncbox/seat.lua`, persisted per box id): at the
read that shows the box leave power save, whoever woke it, `woke_on` is the
input of the last read that showed it asleep (or the current input when none
was seen). From then, **a start or a fix that switches the box to Control4's
input B is at risk** when B differs from `woke_on`, the box has not been
switched to B since that wake, and no read since has shown a picture on B
(non-zero specs and `videoSyncSupported` true). The test is made before the
write; the start remembers it selected an at-risk input until a read shows a
picture on B, a re-seat ends, or the plan changes. This is the union of H-a
and H-b (U1): conservative under H-a, exact under H-b. The record ends at a
picture on B or at the next sleep.

| Recipe | Steps | Status | Used |
|---|---|---|---|
| **SR0** (the default as shipped) | the start as today; when B is at risk: on a second output, a re-seat (section 7) as soon as a read shows the box syncing on B; in line and behind a receiver, the watchdog with its at-risk bound (`NO_PICTURE_AT_RISK_MS`, 10 s) | re-seat measured to link (n=3 timed, each after 30 s or more of no picture); applied at once after the start is AM5 | until the measurements say otherwise |
| **SR1** | asleep on another input: `{"hdmiSource": B}` alone, a read that shows B while still asleep, then the wake (keep-awake) or the start with the wake (pre-flight). The box then wakes on B, the case measured to work (1.2) | needs AM3: does a selection in power save stick without waking the box (SB39's unverified half), and does the wake then link? | everywhere, if AM3 holds; at rest only under AQ3's conditions (8.2) |
| **SR2** | after a wake on another input at rest, with Control4's input known and AQ3's conditions: away 3 s, then B; the record ends only at a later picture on B | needs AM4 (H-a or H-b) and AM6 (does it hold when the signal arrives later?) | at rest on a second output and behind a receiver, if AM4 and AM6 hold |

`seat.RECIPE` names the recipe; switching it is a one-line change plus its
specs. **FORBIDDEN** in every recipe: the measured stuck sequence (a wake on
another input, then B) with no re-seat or watchdog after it.

### 5.4 What programming gets

All additions; no id changes [verified: FUND
`14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`].

| Item | Detail |
|---|---|
| Variable `SYNC_READY` (BOOL), the eleventh | added last in `OnDriverInit` [verified: API `36_variable/_1-AddVariable.md`: variables belong in OnDriverInit, or programming on them may fail after a Director restart]; volatile like `SYNC_INTERRUPTED` (starts at 0, never persisted) |
| Event 16 Sync Ready, event 17 Sync Not Ready | fired only on a settled change (the new value on two reads at least 2 s apart), the variable set first (C1.9); never at the baseline after a start [verified: API `7_event/_4-FireEventByID.md`, from 2.8.0, not in OnDriverInit] |
| Conditional `BOOL_SYNC_READY` "Sync Ready" | through `TestCondition` like the other BOOL conditionals [verified: FUND `10_conditionals/_4-USINGTHETESTCONDITIONFUNCTION.md`, `_8-XMLINABOOLEANTYPECONDITIONAL.md`] |
| Command Get Ready | wakes the box (4.3, with SR1 where it applies) and puts it on Control4's input where the wiring names one (8.1); starts no sync. A Control4 start-type intent: it ends an order and a yield (4.4). Last Action `Getting the sync box ready on HDMI 1` |

**The dealer's gate** (for the manual): a button or scene that wants the box
ready first does "If Sync Ready, select the Watch source; otherwise run Get
Ready and set a user variable `pending`", and on Sync Ready "If `pending`,
select the source and clear `pending`". It needs no programming delay (whether
Composer offers one is not in the SDK documentation; AM18 asks the Composer
session). It holds back only the starts the dealer builds, and it costs the
box's time to be ready before the receiver starts, so it pays only if AM6
shows that "the box set first, the receiver after" avoids the stuck input
where a start from rest does not.

### 5.5 Ready per wiring

`SYNC_READY` is 1 when the box is paired, trusted, online and not refused;
`model.awake` true; the bridge link `connected`, `streaming` or `busy` (a
start would sync or take over, O12) or not reported; an area set; no firmware
action; and, where the wiring names Control4's input (8.1), the box is on
it. **A picture is not part of it**, and neither is an input at risk: on a
second output the box sees a picture only after the receiver is on, so a gate
that waited for either before turning the receiver on would never open.

| Wiring | Control4's input in Ready |
|---|---|
| In line | none: Director sets the input at route time. Ready means awake and able to sync |
| Behind a receiver | the input Composer connects to the receiver when exactly one is connected (`av:bound_inputs`) [code: `syncbox/av.lua:864`]; otherwise none |
| Receiver's second output | the Composer connection from the receiver's second output (`sources:upstream().first_input`, choice B) [code: `syncbox/sources.lua:271-283`]; with choice A (no connection), none, and Attention says to make it |

## 6. A sync with no picture

### 6.1 The definition

A read is **dark** when all of these hold:

1. `syncing` true, `mode` video or game, `model.awake` true. Music is
   reported only (W18 already says "no sound"); AF4 shows the audio flag can
   read true on a dark input, so music darkness cannot be told.
2. `bridge.state` `streaming` (otherwise it is a bridge problem: B18, B19,
   E8, the guard's gates 5 and 6).
3. The selected input is Control4's input (8.1), or, where the wiring names
   none, the input the sync started on. Another input is the wired-input case
   (section 8).
4. The selected input's status reads `plugged`. `unplugged` (no cable, the
   source fully off) is legitimate; `unknown` or absent gives no verdict.
5. `specs` reported and `specs.none` true (AF4). A box that sends no
   `contentSpecs` is never judged.
6. `videoSyncSupported` not true.
7. In line and behind a receiver: the box's output reads `linked` or is not
   reported (the TV or receiver side is up). On a second output the output
   is ignored, as the guard already ignores it there [code:
   `syncbox/guard.lua:1132`; SB129].

### 6.2 The debounce

- Dark on every read for `NO_PICTURE_MS` (20 s) and on at least
  `NO_PICTURE_READS` (5) reads (the guard reads every 2 s while a sync is
  armed). The clock starts at the latest of: the start's landing, the end of
  a re-seat, a Control4 input write landing, and the last read that was not
  dark. `NO_PICTURE_AT_RISK_MS` (10 s) applies instead while the input is at
  risk (5.3).
- Why 20 s: the slowest good start measured gave specs 6.5 s after the wake
  and `linked` at 10.5 s, with the receiver powering on (1.2), so 20 s is
  three times the picture's own time. A resync is not dark (it reads
  `syncing` false, AF9). A receiver slower than that (other models are
  [assumed: up to about 30 s]) costs at most one re-seat that shows nothing
  yet, on a second output where it is invisible; AM7 measures a cold start.
- **One constant with the guard.** The guard's `LINK_GRACE_MS` (section 9)
  is the same value: both mean "how long a sync may take to get its
  picture". The driver passes `seat.C.NO_PICTURE_MS` to the guard at build.
- Any read that is not dark ends the episode; "picture back" is non-zero
  specs and `videoSyncSupported` true on one read (AF5: `linked` comes later
  and only confirms it).

### 6.3 Darkness that is legitimate, and how each case is told

| Case | Told by | Status |
|---|---|---|
| No cable, the source fully off | the input reads `unplugged` (clause 4) | [assumed: what `unplugged` means] |
| A source asleep that keeps +5 V | **not told apart**: it reads like the stuck box. The cost is bounded by the re-seat's tries, then `is the source on?` | [assumed]; AM21 |
| The receiver off or booting (behind a receiver, second output) | Room Off ends the plan; booting is covered by the debounce; a receiver in standby may read `unplugged` | [assumed]; AM21 |
| A resync the guard rides out | `syncing` false (clause 1) | [house #598] AF9 |
| A format the box cannot sync | specs present and the flag false: clause 5 fails; reported with the guard's gate-10 words, never re-seated | [code: `syncbox/guard.lua`, gate 10] |
| Music mode | clause 1 | |
| The TV off, in line or behind a receiver | the output not `linked` (clause 7) | [assumed] |
| Another app streaming | `busy` (clause 2) | |
| The box on another input | clause 3; section 8 | AF7 |
| A sync Control4 did not start (the Hue app, the box's auto-sync, in line after a Director restart) | dark is reported; no automatic re-seat (7.2) | |
| Overheating, undervolt | not excluded; B25's text leads Status; re-seats stay bounded | [assumed] |

### 6.4 What the owner sees

| Where | Text |
|---|---|
| Status, dark | `...; no picture on HDMI 1 (no signal while syncing)` appended to the sync text, as the guard's note is today [code: `driver.lua:604-611`] |
| Status, dark but legitimate | after the same debounce, with no remedy: `...; no picture on HDMI 1 (no cable or the source is off)` for an input that reads `unplugged`; `...; no picture (the TV or receiver is off)` for an output that is not linked in the display wirings |
| Status, re-seating | `...; no picture on HDMI 1: re-seating the input` |
| Last Action, success | `No picture on HDMI 1 for 20 s while syncing: re-seated the input (via HDMI 3); picture back after 6 s` |
| Last Action, at risk | `HDMI 1 was selected right after the box woke on HDMI 2: re-seated it (via HDMI 3)` |
| Last Action, give-up | `Still no picture on HDMI 1 after re-seating it twice; stopped trying (Re-seat HDMI 1 in Sync Box Settings tries again)` |
| Status, give-up | `...; no picture on HDMI 1 (re-seated twice; is the source on?)`, with Attention |

No new event or variable for "no picture" (section 18).

## 7. The input re-seat

### 7.1 Facts

- On the stuck box, the same input again, `hdmiActive` again and `syncActive`
  off and on change nothing; another input for 3 s and back gives specs 4.4
  to 6.8 s after the box is back (1.2). The box keeps `syncActive` true and
  the area active through it (SB39's "keeps the mode", now [house #598]).
- While the box sits on the away input the lamp shows what the box streams
  from an empty input, a very dim white [house #598 22:08]; the dark sync
  already looked like that.

### 7.2 When, per wiring

| Wiring | Is a re-seat visible on the TV? | Class |
|---|---|---|
| Receiver's second output | No: the TV is fed by the receiver's main output [assumed: the receiver does not resync its main output when output 2 re-seats; AM10] | AUTOMATIC: on a dark verdict (section 6) and, under SR0, at once when the input is at risk (5.3) |
| Behind a receiver, in line | Yes: every input change shows on the box's output. With a dark input the TV already shows nothing from the box [assumed: AM parked for a tester] | AUTOMATIC on a dark verdict only (AR9), with a plugged-away input OFFERED only; FORBIDDEN with the output not linked or the input unplugged |
| HSB3 (one input) | impossible | report only |
| Any wiring: a sync Control4 did not start, a plan that is not sync, the guard HOLDING or SUSPENDED, over the budget | | OFFERED only (`Re-seat HDMI n now` in Sync Box Settings) |

A re-seat runs only while the guard is ARMED and not confirming: HOLDING and
SUSPENDED are the guard's own states with their own clocks. A box in power
save is never re-seated (it is woken first, section 4).

### 7.3 The away input

- **Automatic:** the lowest-numbered input other than Control4's that reads
  `unplugged` and has no Composer connection (`sources:upstream`, through
  `GetBoundProviderDevice` [verified: API
  `32_serial_network_device/_4-GetBoundProviderDevice.md`; not during
  OnDriverInit]).
- **Offered only:** an input that reads `plugged` with no Composer
  connection: its source could show for 3 s, or wake if the box passes CEC on
  an input change [assumed].
- **FORBIDDEN:** an input with a Composer connection: selecting it would
  select another Control4 device's picture, which Control4 advises drivers
  against [verified: PP
  `116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`].
- With no automatic away input (every input used, HSB3): report only, and
  the offered click where a plugged unbound input exists. The power-save
  and wake cure (AF8, n=1) is not used until AM23 measures it.

### 7.4 The sequence and its bounds

1. Trigger: a dark verdict (6.2), or SR0's at-risk rule (5.3).
2. Two good reads at least 1 s apart before the first write (AF11).
3. `{"hdmiSource": away}` alone, tag `{ kind = "reseat", step = "away" }`;
   the poller hurried to 1 s for at most `RESEAT_WAIT_MS`.
4. A read that shows the away input; `RESEAT_AWAY_MS` (3 s) after it,
   `{"hdmiSource": B}`, tag `{ kind = "reseat", step = "back" }`. The back
   write is queued only after that read: the queue's latest-wins would
   otherwise supersede the away write before it is sent [code:
   `syncbox/queue.lua` header, "Latest wins"].
5. A picture within `RESEAT_WAIT_MS` (15 s; the measured worst is 6.8 s):
   success. Otherwise a second try `RESEAT_GAP_MS` (30 s) later; at most
   `RESEAT_TRIES` (2) per episode, `RESEAT_BUDGET` (6) per hour per box. Then
   give up (6.4) until the plan changes or the click.

### 7.5 Tags and the driver's hooks

The writes of this contract carry three tag kinds, `keep_awake` (4.3),
`reseat` (7.4) and `input_fix` (8.2). For each hook:

| Hook | What it does with the three kinds |
|---|---|
| The guard's `written` and `landed` | ignored, as guard writes are [code: `syncbox/guard.lua:159-161, 766, 773`] |
| The guard's `origin_of` | a new origin `driver`, never `av` [code: `syncbox/guard.lua:165`] |
| `tko.set`'s cancel of a take-over in progress | does not apply; and none of the three is sent while a take-over asks or waits [code: `driver.lua:1614-1617` cancels for any write today] |
| `tko.set`'s `st.own_start` bookkeeping | untouched (a re-seat names `hdmiSource`, which would clear it today) [code: `driver.lua:1624-1628`] |
| `per.fill` | not filled (it fills follow's string tags only) |
| `av:confirm` and `INPUT_OUTPUT_CHANGED` | none: Director's route is not touched |
| Programming | during a re-seat `HDMI_INPUT` is held at B by the seat module's view, so HDMI Input Changed (event 6) does not fire twice and no notification goes; keep-awake's wake fires Powered On honestly; an input fix fires event 6 for both real moves |
| The queue | any Control4 write supersedes them; a re-seat's back write is still sent after Room Off (the box should rest on Control4's input) unless a Control4 write names an input |

### 7.6 Interactions

- **The Resume Guard.** `seat:window()` returns `{ away, back, until_ms }`
  while a re-seat or an input fix runs; rung 2 accepts those inputs then. A
  stop inside the window is evidence `reseat` (classified as a resync, not
  counted for the storm or the budget), and gate 4 waits for the back input.
- **Releases during a re-seat.** Room Off, a person's stop, a source that
  leaves the box, a Follow Room change: abort, cancel the timer, send the back
  write if the box was left on the away input. A Control4 write that names an
  input: no back write (that write wins).
- **The box's own input switching** during the 3 s: the away input is
  unplugged, so it brings no hot-plug event (SB71 [assumed]); a CEC Active
  Source from another source in that window could move the box (SB70) and
  the back write would undo it. That residue is accepted and logged.
- **The bridge.** The area stays active through a re-seat (7.1), so no
  put-back is armed; `KEEP_CAP_S` (25 s) covers 3 s plus 15 s if a model
  drops sync on an input change [assumed not, SB39].
- **Periods and holds.** Sync stays on through a re-seat, so no boundary is
  re-applied and no hand-set hold is released.

## 8. The wired input

### 8.1 Control4's input, per wiring

| Wiring | Control4's input | At rest |
|---|---|---|
| In line | the input of Director's route while routed (`av.route`, cleared at `OFF`) [code: `syncbox/av.lua:567-570`] | none |
| Behind a receiver | the route's input while routed; else the one input Composer connects to the receiver (5.5) | that connection, when exactly one |
| Receiver's second output | `sources:upstream().first_input` (choice B) | the same |

**FORBIDDEN:** any other source of a target for an automatic write: "the
input last seen with a picture", "HDMI 1 because dealers wire HDMI 1", a
learned input that follows a moved cable. Control4's connections are the
owner's drags (rule 1 of `edge-cases-syncbox.md`); a guess would switch a
correctly cabled box onto an empty input, and once remembered it would make
the later fix (moving the Composer connection) harder. Where no target is
known, the switch is only offered, with the hint `connect the receiver's
second output to HDMI n in Composer`.

Two gaps behind a receiver are fixed with this contract: a room's source
change queues only the mode [code: `syncbox/av.lua:748-773`], and
`resume_now` does not re-select the input there [code:
`syncbox/av.lua:830-837`]; both name Control4's input when the box is on
another.

### 8.2 Input correction (AQ3)

| Case | Class |
|---|---|
| Control4 watches or routes through the box; the box moved to an input that reads `unplugged` and has no Composer connection (its button, AF7) | **AUTOMATIC if the owner answers AQ3 yes**: after `INPUT_SETTLE_MS` (15 s) with no further change (a person stepping through inputs with the button can reach HDMI 3), at most `INPUT_FIX_BUDGET` (3) an hour, tag `input_fix`, then `guard:adopt("input_fix")` when the plan says sync. Otherwise OFFERED |
| The box moved to an input that reads `plugged` or `linked`, or has a Composer connection (a person's choice of picture, I1, S12) | report and OFFERED `Switch the box back to HDMI 1` |
| At rest | nothing: the next start names Control4's input (5.2) and an awake box links it; Get Ready does it on Control4's request |
| In line at rest | nothing (no target) |
| Second output with Follow Room None (W2) | report only: Control4 expresses no plan |

Last Action for an automatic fix: `The box was moved to HDMI 2 (nothing
connected there); put it back on HDMI 1, where Control4 connects the
receiver`. The guard's own `input_changed` line is not written for a move the
seat module will fix (one line for the pair). Past the budget, Attention
points at "Let Control4 choose inputs".

The measured case fits the first row: the button moved the box from 1 to 2
during a sync, and the switch back linked at once [house #598 22:04:43,
22:09:25].

### 8.3 What "Control4 is the source of truth" means here

Control4 decides which picture the box carries: its route, or Follow Room's
plan and the Composer connection. Every box-side input change goes to the
driver's own Status, variable and event; Director itself cannot be corrected,
because it ignores unsolicited notifications and does not run pathing in
reverse [verified: PP
`116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`].
The driver restores Control4's input by itself only where the change cannot
be a person's choice of picture (nothing connected and no Composer
connection), and only under AQ3; everywhere else Control4's next command wins
and a click is offered meanwhile.

## 9. The Resume Guard fix

**The defect.** Rung 4 counts "the selected input does not read `linked`" as
evidence of an HDMI change [code: `syncbox/guard.lua:1127-1136, 1151-1153`].
For a sync that never had a picture that is a condition, not a change. At
21:53:15 the guard held the Hue app's stop of a dark sync for 20 s, fired
Sync Interrupted, set `SYNC_INTERRUPTED`, kept the bridge's keep (which led
to the put-back `off` at 21:53:39), showed `waiting for the signal on HDMI 1`
while the TV had a picture, and went SUSPENDED; had a link come, it would
have restarted a sync a person had stopped, against rule 4 of the resync
design ("a deliberate stop wins"). The same happened at 21:56:54 (AF12).

**The fix.** Two fields, `picture_seen` and `synced_at`:

- Both reset when an intent is armed and when the runtime is cleared.
- `synced_at` is the read that showed the box start syncing under this
  intent (the arming, a heal, a resume).
- `picture_seen` is set on any armed read whose selected input reads
  `linked` **or** whose specs are not "no signal" with `videoSyncSupported`
  true (AF5: the picture's fields come first), and on a heal or resume from
  that read.
- Rung 4's link clause counts only when `picture_seen` is true, or when
  `synced_at` is less than `LINK_GRACE_MS` (20 s, the same constant as
  `NO_PICTURE_MS`, 6.2) ago: a start sent while the source still wakes keeps
  its evidence.
- Rung 5 (specs) still catches a resync in the first seconds, before
  `linked`. The bridge clause of rung 4 is unchanged.

A prototype made during the research passes the 227 existing guard specs
plus four new ones and the driver and scenario specs; the guard agent
re-implements it with `picture_seen` in place of the prototype's link-only
flag. New specs: a Hue-app stop after 30 s dark is released `unexplained`
and offered, with no interruption; a stop inside the grace is still `link`;
a picture seen and then lost is evidence at any age; a dark heal does not
inherit `picture_seen`.

Not a defect, kept: at 21:56:02 the SUSPENDED guard "healed" the Hue app's
own start (S11).

## 10. The bridge driver's put-back

### 10.1 The two faults, from the code

- **Fault 2, the skip.** `run_restore` sends a lamp only when its kept state
  differs from the lights module's model, which is the bridge's REST view
  [code: `bridge/entertainment.lua:781-813`, the test at 799]. A stream never
  changes that view and the bridge reports no end state (AF10), so after a
  sync with no command during it the PUT is skipped and the lamp keeps the
  TV's last frame (22:10:49). The spec "sends nothing ... when every lamp is
  as it was" encodes the skip, and the end-to-end fake plays an end-state
  report the real bridge does not send (`tests/e2e/syncbox_e2e.lua`,
  `BR.hue_follow`).
- **Fault 1, the capture.** The kept state is copied from the REST view at
  the area's start (`keep_lamps`), at a lamp's streaming report
  (`lamp_mode`), and after every fetch for an active area [code:
  `bridge/entertainment.lua:538-547, 578-596, 861-865`], on the assumption
  that the view keeps describing the lamp. It does only until something
  writes to it (AF10). On the evening, the first put-back `off` (21:40:41)
  landed while the lamp read normal, so the next sync kept `off`; a PUT
  during that stream changed only the REST view; the stop sent `off` again
  (21:53:39). Under O11 as written that second `off` repeats a true pre-sync
  state; the real defect is the chain. The first `off` probably undid a
  sunset smart scene that had lit the lamp while it streamed [assumed: a
  scene went inactive one second after it; the capture before it predates
  the recorder]. That is O11 working as written against a Hue automation:
  AQ4.
- **Also found:** `keep_lamps` keeps a state for every lamp of the area,
  and the restore puts back every lamp that is not streaming now, so a lamp
  of the area that never streamed (unreachable, say) loses a command it
  really obeyed during the stream.

### 10.2 The rules

Terms: a lamp is **held** from the first of its area's active status or its
own streaming report until its put-back is queued or dropped; its **kept
state** is `pre[rid]` with a `source` and a `streamed` flag added.

| # | Rule | Status |
|---|---|---|
| PB1 | **One capture per held period, never replaced**: no REST report replaces the kept state while the lamp streams, while a kept area holds it (#586), between its stop and its put-back, or at a fetch; across a resync's flaps and a second area that streams it | AF10 |
| PB2 | **Which read counts**, in order: (a) `before`, the REST view while the lamp still reads normal at the start of its held period (the area's status precedes the lamp's mode by about 1.0 s, AF10); after an event-stream outage, `lamp_mode`'s `before`; (b) `put_back`, the state of the lamp's own put-back when that was queued less than `PUT_SETTLE_S` (3 s) ago (its PUT or its echo may not be in yet) [assumed: the echo comes within 3 s; AM16]; (c) `first_sight`, the REST view when the lamp already streams at its first report (a reload, a stream that began during an outage), logged as such | (c) is a departure, 12 |
| PB3 | **Always send, only to lamps that streamed**: at the restore, every lamp of the area that reported streaming in its held period (or was held by a keep), does not stream now, and is held by no other active or kept area, gets one PUT of its kept state whatever its REST view reads (`entertainment.body` as today: a bare off, or on with brightness and colour in one body). A lamp that never streamed gets nothing and its state is dropped. `differs`, its margins and its specs go | the lamp keeps the last frame (AF10); **before code, AM14**: does the bridge pass on a PUT equal to its REST view? If not, PB3's fallback: one PUT one brightness step (0.4 %) away, then the exact state 100 ms later |
| PB3b | **The wait**: `RESTORE_AFTER_S` (3 s) after the last lamp's normal report when a bound box names the area; `RESTORE_UNBOUND_S` (12 s) otherwise ("another app"), because nothing keeps those streams through a resync and PB3 would otherwise light the room for the rest of every pause. A stream that returns cancels the restore, as today | box resyncs pause 6 to 11 s (AF9); other streamers [assumed alike] |
| PB4 | **A streamed lamp with an empty kept state** (no model at capture) is sent its REST view at the restore, logged; a lamp with no model then gets nothing | departure, 12 |
| PB5 | **As Hue decides**: no PUT, the kept state dropped at the stop, as today; the log and the property's help say the lamps may keep the TV's last colours. Hue's "light state after streaming" is never written (H19) | departure, 12; AM15 reads the house area's `end_state` |
| PB6 | **Commands during the stream** are not applied (O11): the kept state goes out whatever the REST view became through a scene, a zone light's group command, the Hue app or a Hue automation (except PB11) | AF10 for a light PUT; group commands and scene recalls [assumed alike] |
| PB6b | **What the device shows while held**: the lamp's `HUE_STATE` carries its kept state (on, brightness, colour), not the REST view, in the event fan-out and in the answer to a refused command [code: `hue_bridge/driver.lua:1838-1841, 1883-1885`]; a lamp released with no put-back (PB5, a lamp that never streamed) gets its REST view at its streaming-false report. The device then shows all through the stream the state the lamp will return to, and the put-back changes nothing Control4 shows | makes D21's own sentence true (12) |
| PB7 | **The keep window** (#586) unchanged: no restore while the area is kept; the cap arms it; then PB3 always sends. A deliberate stop taken for a resync costs at most `KEEP_CAP_S` + `RESTORE_AFTER_S` (28 s) of the TV's last frame (24.2 s measured, 21:53); telling the two apart is the guard's job (section 9) | |
| PB8 | **Several areas sharing a lamp**: one held period across areas, the kept state from the first area's start; put back once, when the last area holding it stops; equal bodies merge in the light queue (latest wins) | [assumed: one stream per bridge at a time] |
| PB9 | **A lamp not imported into Control4**: as any lamp; no device hears it; Last Action counts it | AF10 (the house lamp was not imported) |
| PB10 | **A driver reload mid-sync**: kept states stay in memory only; a lamp that streams at the first fetch gets a `first_sight` state and is put back; a lamp that reads normal at the first fetch is never put back (the module did not see its stop). Gap: a reload inside the keep window or the wait leaves the lamp in the TV's last frame. Persisting kept states is not done (it would improve only the first-sight case) | departure, 12 |
| PB11 | **A Control4 command as the sync ends wins** (AQ4's recommended option): a Control4 command to a held lamp (a light command, or a zone light's that includes it) that the bridge driver refused because the lamp streamed is merged into the kept state when it came at most `LATE_COMMAND_S` (5 s) before the stop began; one that came after the stop began is merged the same way; a lamp that already read normal when the command was sent got it, and is not put back. "The stop began" is the earliest of a bound box's `keeping` or `syncing` going false for the area (the box sends it at enqueue, resync design 7.5) and the area's inactive status. A Control4 Hue Scene recall in that window is not merged: the kept state goes as PB3 says, and the log says so. While held, the device shows the merged state (PB6b) | the Goodnight race: Room Off and lights-off together; AM17 tunes the constant |

An undelivered put-back is unchanged: the queue retries for up to 30 s,
then `on_undelivered` gives the device the bridge's last word.

## 11. Corner cases

Classes: **AUTOMATIC** (done and said), **OFFERED** (one click accepts),
**FORBIDDEN** (never without a click), none. Placeholders: Living Room, Living
Room Sync Box, 10.0.2.150.

### 11.1 The box

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC1 | The box sleeps by its idle timer after Room Off, in any wiring (SB77; on a second output even with a picture on the input) | wakes it (4.4 `idle`), every time | AUTOMATIC; the click OFFERED (4.9) | writing `behavior` | Attention idle; one Last Action line an hour |
| AC2 | CEC standby or the TV's USB supply drops (Control4's TV-off at Room Off; the TV's own remote) | second output: wake. Display wirings, room off: wake, then the sink watch; room on: wait for Control4's next `OFF` or start | AUTOMATIC; the click OFFERED | waking against a person's TV-off with the room on | Status deferred; Attention CEC |
| AC3 | The Hue Sync or Hue app turns the box off (AF8) | one wake after 10 s; a second within 10 minutes yields until Control4's next start | AUTOMATIC once | a loop against a person | Status yielded |
| AC4 | Another API client, a preset holding power save, a learned IR code | as AC3 | AUTOMATIC once | writing `/ir` or `/presets` | as AC3 |
| AC5 | Programming's Power Save command | honoured and remembered until Control4's next start (AQ2) | none | waking it by itself | Status order |
| AC6 | An install with At Room Off = Power save is updated | rows removed; Room Off stops syncing; the sleeping box woken after two reads; the seat record set | AUTOMATIC | reading a stored "Power save" | Last Action once (3.3) |
| AC7 | The box's button, short press, during a film | input correction under AQ3, else report and offer | AUTOMATIC under AQ3; OFFERED | switching back from a plugged or connected input | Last Action (8.2) |
| AC8 | The button held 3 s (pairing, SB82); a long hold (factory reset, [assumed]) | nothing; a reset then reads as B6 | none | registering or choosing an area by itself | B6's texts |
| AC9 | A power cut or a reboot | after 20 s of silence, wake only after two asleep reads 10 s apart, the identity checked; the seat record set if it woke elsewhere | AUTOMATIC | writing before the identity check (rule 6) | Last Action `... (it answered again after a restart)` |
| AC10 | Power switched with the room (TV USB, a switched outlet) | Attention after the second time | AUTOMATIC report | anything else | Attention switched power |
| AC11 | A firmware update (the update hour, or from the Hue app) | no wake while `action` is busy or for 120 s after a build change | none | sending `action` or `update` | Status firmware; the Firmware row |
| AC12 | Overheating or undervolt | no wake while either | none | defeating the box's protection | B25's texts |
| AC13 | The registration refused, the box forgotten or reset (B5, B6, SB87) | nothing is written | none | | B5, B6 |
| AC14 | Wi-Fi lost, the box unreachable (B13), its address changed (B11) | nothing while silent; AC9 at contact | none | counting a failed read as asleep | B13, B11 |
| AC15 | An unknown mode, or `hdmiActive` and `mode` disagree | no write | none | | `unknown (<mode>)` |
| AC16 | The box replaced (B7, B8) | the old box's records, order and seat record never applied; the offers come again | AUTOMATIC | | B7, B8, then AC1's Attention |
| AC17 | HSB3 (one input) | no re-seat, no input fix | none | | dark texts (6.4) |
| AC18 | HSB1 (has `usbPowersave`, no `soloMode`) | the same rules; the fault [assumed] | as each row | | |
| AC19 | The box slow or timing out (AF11) | no extra reads for keep-awake; a re-seat starts after two good reads | AUTOMATIC | | |
| AC20 | Wiring changed on the box (W22, S19) | the target re-derived; the seat record and the sink latch reset | AUTOMATIC | | W22 |

### 11.2 Control4

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC21 | Room Off | `{"syncActive": false}`; `OFF` to the proxy once landed | AUTOMATIC | power save | Sync `Off (passthrough)` |
| AC22 | Room On, the box awake on Control4's input | one PUT start | AUTOMATIC | | |
| AC23 | Room On, the box asleep on Control4's input | one PUT with the wake | AUTOMATIC | | |
| AC24 | Room On, the box asleep elsewhere, or its input at risk | the recipe (5.3) | AUTOMATIC | the stuck sequence with no follow-up | Last Action at risk (6.4) |
| AC25 | Room On, the box awake on another input (the button at rest) | one PUT with the input | AUTOMATIC | | |
| AC26 | Zapping while watching | as today; no fresh read | AUTOMATIC | | |
| AC27 | Controller reboot, Director restart, Update Driver while the box slept | the wake after two reads (4.7); nothing else | AUTOMATIC | an input, mode or sync at start | Last Action `... (it slept while the controller restarted)` |
| AC28 | A reboot while Control4's order holds | stays asleep (persisted) | none | | Status order |
| AC29 | A project restored from a backup | an order honoured and ended at the next start; a seat record only for the same box id; Restore offered only for values that still differ from the box's | AUTOMATIC | applying a record of another box | |
| AC30 | The device deleted in Composer | nothing sent to the box; its settings stay as the click left them | none | writes at delete (`OnDriverRemovedFromProject`) | the manual; Forget Pairing's Last Action names what stays changed and Restore is offered before it |
| AC31 | Two controllers or projects on one box | yield at the first unexplained sleep after another registration's `lastUsed` moved | AUTOMATIC | deleting the other registration | Attention two registrations |
| AC32 | Second output, Follow Room None (W2) | keep-awake wakes; no input fix; a dark sync the box started gets Attention and the offered re-seat | AUTOMATIC wake; OFFERED re-seat | an automatic re-seat | Status dark |
| AC33 | The room watches a source that bypasses the box (in line, behind a receiver) | keep-awake waits until Room Off or a source through the box; no re-seat | none | a re-seat; a wake that may disturb the TV | |
| AC34 | Wake, Get Ready, Start Sync or the Hue Sync button while ordered, yielded or given up | Control4's intent: wakes, ends the order, the yield, the give-up | AUTOMATIC | | |
| AC35 | A dealer gate waits for Sync Ready | Ready can become true at rest; events on settled changes | AUTOMATIC | Ready waiting for a picture or the at-risk record | events 16, 17 |
| AC36 | A Navigator Watch pick | cannot be held; the pre-flight runs in parallel | AUTOMATIC | holding the room or other devices | |
| AC37 | OS 3.x and 4.x | no difference; additions only; no `<capabilities>` change | none | | |

### 11.3 Hue, people, several boxes

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC38 | The area deleted or renamed; `invalidgroup` | keep-awake, the seat and Ready look at the box's HDMI and power only; Ready reads 0 with no area | AUTOMATIC | reading "not syncing" as "no picture" | E3 |
| AC39 | The box loses its bridge link (B18, E14) | keep-awake and the input go on; the watchdog is off (clause 2) | AUTOMATIC | stopping rest awake | B18 |
| AC40 | Another app streams (`busy`) | no re-seat | none | | |
| AC41 | Hue's end state during a re-seat | the area stays active; no put-back | none | | |
| AC42 | A person steps through inputs with the button | the 15 s settle; a plugged input is reported and offered | OFFERED | an instant put-back | I1's Status |
| AC43 | A person picks an input in the Hue Sync app (plugged) | report only | none | switching back | I1's Status |
| AC44 | A house that wants the box dark for weeks | programming's Power Save (AQ2) or the plug | none | | Status order |
| AC45 | The awake box's LED lights a room at night | nothing; the manual points to the Hue Sync app | none | writing `ledMode` | the manual |
| AC46 | A person stops sync in the Hue app during a dark sync | the guard releases `unexplained` (section 9); no re-seat without a sync intent | AUTOMATIC | a resume or a re-seat after the stop | Last Action `unexplained` |
| AC47 | Several boxes | per box: clocks, budgets, records | AUTOMATIC | shared bounds | |
| AC48 | Two boxes chained on one TV (B27) | each bounded on its own [assumed rare] | AUTOMATIC | | |
| AC49 | One box in two rooms' paths (C12) | the target from Director's route or the followed room | AUTOMATIC | | |
| AC50 | A whole-house power cut | per box; nothing synchronised | AUTOMATIC | | |

### 11.4 Interactions with what exists

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC51 | The Resume Guard against a re-seat or input fix | tags ignored; the window for rung 2; adopt after a fix (7.5, 7.6) | AUTOMATIC | an intent dropped by our own write | |
| AC52 | The guard's rung 0 against keep-awake | a wake never resumes a sync | AUTOMATIC | resuming after a sleep | |
| AC53 | Programming during a re-seat | `HDMI_INPUT` held; no event 6, no `INPUT_OUTPUT_CHANGED` | AUTOMATIC | | the log and Last Action keep it |
| AC54 | The queue | keep-awake waits for Control4's writes; Control4 supersedes every driver write | AUTOMATIC | | |
| AC55 | Auto-sync on an awake box at Room On (a Do-not-sync source, Listen) or in an off room at night | AQ5 | OFFERED (recommended) | stopping it by itself (unless AQ5 says so) | Attention `The box started syncing by itself in Living Room, which is off (its auto-sync on HDMI 2): Let Control4 choose inputs turns it off` |
| AC56 | The poll | no separate keep-awake poll; 10 s at rest | AUTOMATIC | | |

### 11.5 The bridge's put-back

| # | Case | What the bridge driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC57 | A stream ends, After A Sync Ends = Put the lights back | each streamed lamp gets its kept state (PB3) | AUTOMATIC | skipping a lamp because the view matches | Last Action `Lights put back after the sync` after every stop |
| AC58 | As Hue decides | nothing sent (PB5) | AUTOMATIC | writing the area's end state | the help text |
| AC59 | A lamp of the area that never streamed | nothing sent | AUTOMATIC | reverting it | |
| AC60 | Goodnight: Room Off and lights-off together | the Control4 command wins (PB11) | AUTOMATIC | putting the lamp back on | |
| AC61 | A command during the stream | not applied (PB6, AQ4); the device shows the kept state (PB6b) | AUTOMATIC | looking delivered (L87) | Last Action `Not changed: the lamp follows the TV ...` |
| AC62 | A stop the module did not see (a reload) | PB10 | AUTOMATIC | putting back after an unseen stop | |
| AC63 | A lamp not imported into Control4 | put back like any lamp | AUTOMATIC | | Last Action counts it |
| AC64 | An unbound stream pauses (another app) | 12 s wait (PB3b) | AUTOMATIC | lighting the room per pause | |

## 12. Control4 guidelines

The lighting sources are the light_v2 best practice and extras (BP
`_50-LIGHTV2BESTPRACTICE.md`, EX `_51-LIGHTV2EXTRAS.md`), the light_v2 proxy
protocol (LV2) and the checklist
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md). Every brief for
agents C, E, F and I names them as required reading (16.1). The sync box
itself is an AV switch with UI Buttons; L58 puts the UI Button outside the
Lighting menu.

| Rule here | Guideline | How it meets it |
|---|---|---|
| PB3 (always send, one body) | BP "Handling Consecutive Brightness and Color commands": brightness and colour arriving together are combined | one PUT carries on, brightness and colour |
| PB3 (a bare off) | BP "Setting Color while the Light is Off": no turn-on just to set a colour | an off kept state goes as a bare off; no colour is pushed to a lamp that stays off |
| PB3, PB6b | L6, L68, D3 | the put-back's report reaches the proxy as any Hue-side change, CHANGED only |
| PB3, PB6b | L9, L53 | after the sync the lamp matches its device; while held, the device and its LEDs show the state the lamp returns to, as D21 already says they do |
| PB6b, PB6 | L87, FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md` | a command refused while the lamp streams never looks delivered: the device keeps the state the lamp will take, not a REST view the command changed |
| PB3 (never-streamed lamp) | L9, L53 | a command such a lamp obeyed stands, so it keeps matching its device |
| PB11 | L6, L9: Control4's own dimmers end in the state of the last command a person gave | a Control4 command that comes as the sync ends is the lamp's state after it (a narrow exception to O11) |
| PB3b | Control4's own lighting never flickers its state (resync design section 14) | the 12 s wait spans another app's resync pauses |
| The re-seat's 3 s away step | D21: while a lamp streams, Control4 neither sees nor changes it | the lamp shows what the box streams (dim white, 7.1), already dark before; within D21 |
| The box's Ready, events and command | LV2 not involved; UI Button icons (UIB `106_ui_button_protocol_notifications/_1-ICONCHANGED.md`) unchanged | no capabilities change |
| The re-seat hidden from `HDMI_INPUT` and event 6 | `edge-cases-syncbox.md` rule 7, "report what is known" | a narrow exception: the driver's own bounded transient, always in the log and in Last Action |

**Departures**, each forced by Hue and written under D21 by the coordinator:

- **PB5 (As Hue decides):** the lamp keeps the TV's last colours and its device
  shows the state from before the stream until the next command; L6, L9 and
  L53 are not met for that time. Hue reports nothing about what a stream
  leaves on the lamp (AF10).
- **PB2(c) and PB4 (first sight, an empty kept state):** the REST view may
  hold a PUT made during the stream; after a reload nothing better is known,
  because Hue reports no state for a streamed lamp.
- **PB10 (a reload in the keep window or the wait):** the lamp keeps the TV's
  last frame until a command.
- **PB3b (an unbound stream):** for up to 12 s after another app's stream
  ends the lamp keeps the TV's last colour.

The coordinator adds a dated "Current (#602)" note under D21 and on L6, L9,
L53, L68 and L87 in `c4-lighting-guidelines.md`, in this sense: Hue reports
nothing when a stream ends; the bridge always sends every streamed lamp its
kept state; As Hue decides leaves the TV's last colours while the device
shows the earlier state; while a lamp streams its device shows its kept
state; a Control4 command as the sync ends wins. No row changes status.

## 13. SDK facts used

| Claim | Source | Status |
|---|---|---|
| `ON` and `OFF` only drive a power display in Composer and Navigator; anything else is the driver's | PP `8_audio_video_switch_proxy_commands/_27-OFF.md`, `_28-ON.md` | verified |
| Control4 owns source selection and pathing, ignores unsolicited AV notifications, does not run pathing in reverse; drivers should not select other devices, and if they do it should be dealer-selectable | PP `116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md` | verified |
| Properties may be added and removed in an update (retyping is risky); events, commands and variables must not be removed or renumbered; proxies and connections must not be removed | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md` | verified |
| Variables are added in OnDriverInit | API `36_variable/_1-AddVariable.md` | verified |
| `FireEventByID` from 2.8.0, not in OnDriverInit | API `7_event/_4-FireEventByID.md` | verified |
| `PersistSetValue` keeps tables; values before late init are queued | API `26.5_persistence/_4-PersistSetValue.md` | verified |
| `SetTimer` one-shot or repeating, not in OnDriverInit | API `34_timer/_1-SetTimer.md` | verified |
| `RegisterVariableListener` from 1.6.0 (room.lua's room variables) | API `36_variable/_10-RegisterVariableListener.md`, `_12-ListofRoomVariables.md` | verified |
| `GetBoundProviderDevice` (sources.lua) | API `32_serial_network_device/_4-GetBoundProviderDevice.md` | verified |
| BOOL conditionals through `TestCondition` | FUND `10_conditionals/_4-USINGTHETESTCONDITIONFUNCTION.md`, `_8-XMLINABOOLEANTYPECONDITIONAL.md` | verified |
| `power_command_delay` and its siblings have no documented meaning | XML `15_common_xml/_53` to `_56` | verified (as a negative) |
| No documented way for a driver to delay or veto another device's power-on or input | the files above, and nothing else found under `~/c4-tools/reference/` | verified as a negative |
| A removed property's row and value go away after an update | `simplify-research-compat.md` §5.1 | [assumed: seen dev to release; not documented] |
| New events, a command, a conditional and a variable appear after "Add or Update Driver" without a controller reboot | they are not `<capabilities>` | [assumed, as Q10 of the resync design; AM18] |

No DriverWorks call is used beyond these and those the driver already makes
(`C4:PersistGetValue`, `C4:SendToDevice` for the bridge link, the proxy
notifications of stage 3).

## 14. Measurements

Each takes about a minute or less; each restores the box afterwards (the
box ends awake and re-seated on its wired input, never asleep on another
input). "VM probe" is a VM script or `tools/fakebox/conformance.py` under a
registration the coordinator holds (as on 2026-12-03), never a shipped
driver feature; "owner" is the owner's hands or eyes, one step at a time;
"Composer" is the Windows Composer session (`composer-remote.md`).

**Before the seat code** (they choose the recipe of 5.3):

| # | What | Who | Time | Decides |
|---|---|---|---|---|
| AM1 | Read the house box's whole `behavior` and `device` blocks (`inactivePowersave`, `cecPowersave`, `usbPowersave`, `soloMode`, `arcBypassMode`, per-input `linkAutoSync` and input switches, `action`, `update`, the available version, `lastCheckedUpdate`) | VM probe, read only | instant | AF14; the gate 5 idle value; whether AC1 and AC55 apply on the house |
| AM2 | Power save on input 1, receiver playing: `{"hdmiActive": true}` alone; read for 10 s (mode, source, `syncActive`, link, specs); then `{mode, syncActive}`; time to picture | VM probe | 40 s | SB34 on hardware; the rest-awake flow (a wake into passthrough, a start later) |
| AM3 | Power save on input 2: `{"hdmiSource": "input1"}` alone; read 5 s (switched? still asleep?); then the wake; then the start; picture within 15 s? | VM probe | 50 s | SR1; SB39's unverified half |
| AM4 | Power save on input 2: the wake alone; 3 s; `hdmiSource` input 3 (unplugged); 3 s; input 1; the start; picture? | VM probe | 50 s | H-a against H-b (U1) |
| AM5 | Power save on input 2: one PUT wake plus input 1 plus start; as soon as a read shows input 1, away 3 s and back; picture? | VM probe | 30 s | SR0's re-seat at once |
| AM6 | Room off (receiver off): power save on input 2; wake; input 1 with no signal; once with an away and back, once without; then Room On; picture? | VM probe and owner (the room) | 2 x 60 s | SR2; whether the cure holds at rest; whether the dealer gate pays (5.4) |

**During the build** (they tune constants and settle assumptions):

| # | What | Who | Time | Decides |
|---|---|---|---|---|
| AM7 | The box resting awake in passthrough on input 1, receiver off, then Room On: time from the room's change (driver log) to specs and to `linked`; does auto-sync start before Follow Room's PUT, and in which mode? | owner and VM probe | 60 s | `NO_PICTURE_MS`; the main rest-awake case, never measured; AQ5's urgency |
| AM8 | `inactivePowersave` 1, the box in passthrough on the second output: once with the receiver off, once with input 1 linked; does it sleep at about 60 s? Restore | VM probe (and owner for the receiver) | 2 x 70 s | SB77 and SB129; AC1 on this wiring |
| AM9 | Room off, box in power save: the wake alone; do the receiver or the TV wake or change input? | VM probe and owner's eyes | 30 s | the sink watch on a second output (4.6) |
| AM10 | During play: one re-seat; does the TV's picture blank or resync? | VM probe and owner's eyes | 20 s | AUTOMATIC re-seat on a second output (7.2) |
| AM11 | A short press of the box's button while it is in power save: does it wake, and on which input? | owner | 15 s | AC7, the seat record |
| AM12 | In the Hue app: the box's power off, then separately its sync toggle off; mode, `hdmiActive` and every registration's `lastUsed` before and after | owner and VM probe | 2 x 30 s | `outside` attribution, the two-registrations yield (4.4); resync Q6 and Q11 |
| AM13 | The Hue app's restart of the box: the silence, then mode, input and `behavior`; do clicked 0 values persist? | owner and VM probe | 60 s | AC9, SB120 |
| AM14 | As Hue decides; stop a sync from Control4; one PUT of the lamp's exact REST view: does the lamp leave the TV's last frame? | VM probe on the bridge (the recorder's key) and owner's eyes | 30 s | PB3 or its fallback; **before PB3 is coded** |
| AM15 | Read the area's "light state after streaming" (`behavior_instance`, its `end_state`) | VM probe on the bridge, read only | instant | PB5's help text |
| AM16 | One PUT from the VM with the recorder on the same clock: time to its echo | VM probe on the bridge | 30 s | `PUT_SETTLE_S` |
| AM17 | A sync running; Room Off and the room's lights off within 1 s (a Goodnight button) | owner (keypad) or Composer, with the recorder | 30 s | PB11, `LATE_COMMAND_S` |
| AM18 | After "Add or Update Driver": both rows gone, no restart asked, no Lua error; programming that names Power Save, Wake, Powered On and the Power Save event still resolves; the house programming on events 9 and 10 listed; whether Composer programming offers a delay | Composer | 4 x 1 min | 3.3, 5.4, section 13's last row |
| AM19 | The Composer log's box state line before 21:41:24 on 2026-12-03, if still there | Composer, read only | 1 min | U3 |
| AM20 | On a stuck box, an away time of 0 s and of 1 s instead of 3 s | VM probe | 2 x 25 s | `RESEAT_AWAY_MS` |
| AM21 | The receiver in standby, then a source put to sleep by its own remote while syncing: what the box's input reads | owner and VM probe | 2 x 30 s | 6.3's two assumed rows |
| AM22 | `linkAutoSync` 1 on input 1 with a source linked; power save; the wake alone: does it auto-sync? Restore | VM probe | 60 s | AC55, SB73 |
| AM23 | On a box stuck with no picture on input 1: power save, 3 s, the wake alone on input 1; picture? | VM probe | 40 s | the cure for HSB3 and for a box with every input used (7.3) |

**Parked** (longer than a minute, or other hardware): whether the box
installs its auto-update while awake; whether an update resets `behavior`; an
in-line box (a tester's): does a wake turn the TV on over CEC, does the TV
show anything from a dark input, does the stuck input happen there; HSB1 and
other firmware; whether the fault fades after hours awake. None blocks a
build.

## 15. Questions for the owner

The coordinator opens one issue labelled `question` with these five, the
recommended option first in each.

- **AQ1. The box's own power-save triggers** (its idle timer, its CEC
  standby power save, its USB power save). **Recommended: offer one
  reversible click, "Keep the box awake" in Sync Box Settings, with an
  Attention as soon as a read shows one of them on; meanwhile the driver
  wakes the box whenever it sleeps.** This keeps the standing rule that the
  box's own automations change only by a click (rule 5, B24). Alternative:
  the driver turns them off by itself at the first read after the update,
  records the old values and offers Restore (a departure from rule 5 for
  these three settings).
- **AQ2. Should the box ever sleep?** **Recommended: only when Control4
  programming's Power Save command puts it there; the driver honours it and
  remembers it across restarts until Control4 next starts the box (Watch, a
  sync start, Wake, Get Ready), which wakes it safely; no Composer
  property.** Alternatives: (b) also a Composer property "Keep The Box
  Awake" (Yes/No) so a dealer can let the box sleep by its own settings; (c)
  never: the Power Save command is refused and Last Action says so.
- **AQ3. When the box's input is moved while Control4 watches through it**
  (its button, the Hue Sync app, its own input switching): **Recommended: the
  driver puts it back by itself only when the new input has nothing connected
  (it reads unplugged) and no Composer connection, after 15 seconds with no
  further change, at most 3 times an hour, said on Last Action; any other
  input is only reported, with a "Switch back" click.** This is a narrow
  exception to O4 ("the driver never switches back"). Alternative: O4 stands
  as is: report only, with the click.
- **AQ4. A Control4 command to a lamp while it streams** (a scene, Goodnight,
  a zone light). **Recommended: keep O11, so the lamp returns to its state
  from before the sync and its device shows that state throughout, except
  that a Control4 command that comes as the sync ends (Room Off and a
  lights-off together, as Goodnight does) wins.** A Hue automation's change
  during the film (the sunset scene of #598) is then undone at the end, as
  O11 says. Alternative: the last word wins: at the end the lamp gets the
  state Hue's view holds, every command and Hue automation of the film
  included, which reverses O11, part of O9 and L87.
- **AQ5. A sync the box starts by itself** (its auto-sync on link) while
  Control4's plan says off or "Do not sync", which is far likelier now that
  the box rests awake. **Recommended: report it on Attention and offer to
  turn the box's auto-sync off (Let Control4 choose inputs already does);
  never stop it by itself.** Alternative: the driver stops such a sync by
  itself, once per link, while the plan says off or "Do not sync".

## 16. Implementation split

### 16.1 Writers (one per file)

No agent runs `git`; others edit the rest of the checkout at the same time.
Each runs `luacheck` on its files, `busted` on its specs and `python3
tools/lua_limits.py`; the Python agents add `python3 -m unittest` on their
tests and `ruff`. Conventions: Lua 5.1, tabs, `.luacheckrc`, busted style,
the fake C4 runtime (`tests/helpers/fake_c4.lua`), the fake box
(`tests/helpers/fake_syncbox.lua`), placeholders only.

| Agent | Files |
|---|---|
| **A** keep-awake and cadence | new `src/hue_syncbox/syncbox/awake.lua`, new `tests/spec/syncbox_awake_spec.lua`; `src/hue_syncbox/syncbox/poller.lua`, `tests/spec/syncbox_poller_spec.lua` |
| **B** routing and the pre-flight | `src/hue_syncbox/syncbox/av.lua`, `follow.lua` (header included), `room.lua` and `periods.lua` (comments only); `tests/spec/syncbox_av_spec.lua`, `syncbox_follow_spec.lua` |
| **C** the seat: no picture, re-seat, input fix, the seat record | new `src/hue_syncbox/syncbox/seat.lua`, new `tests/spec/syncbox_seat_spec.lua` |
| **D** guard, state, queue | `src/hue_syncbox/syncbox/guard.lua`, `state.lua`, `queue.lua`; `tests/spec/syncbox_guard_spec.lua`, `syncbox_state_spec.lua`, `syncbox_queue_spec.lua` |
| **E** programming and offers | `src/hue_syncbox/syncbox/programming.lua`, `offers.lua` (header included); `tests/spec/syncbox_programming_spec.lua`, `syncbox_offers_spec.lua` |
| **F** the bridge's put-back | `src/hue_bridge/bridge/entertainment.lua`, `lights.lua`, `zone_lights.lua` (PB11's zone commands only); `tests/spec/entertainment_spec.lua`, `lights_streaming_spec.lua`, `lights_spec.lua`, `zone_lights_spec.lua`; the snippet for the coordinator's `src/hue_bridge/driver.lua` (the refusal path, PB6b, PB11) in its hand-back |
| **G** fakes and the box's rules | `docs/syncbox-behaviour.md` (SB130 to SB137 below, SB39 verified, SB74 and SB125 amended), `tests/helpers/fake_syncbox.lua`, `tools/fakebox/model.py`, `tests/fixtures/hue_syncbox.lua`, `hue_syncbox.json`, `syncbox_scenarios.json`, `docs/fakebox-design.md` (its event list), `tests/spec/fake_syncbox_spec.lua`, `syncbox_scenarios_spec.lua`, `syncbox_fixtures_json_spec.lua`, `tools/tests/test_fakebox_model.py`, `test_fakebox_scenarios.py` |
| **H** the probe | `tools/fakebox/conformance.py` (the restore ends with the box awake and re-seated on its wired input, never asleep on another input: `plan_restore` and `c_powersave` today put it to sleep wherever it is; steps AM2 to AM6, AM8, AM20, AM22 as opt-in steps), `tools/tests/test_fakebox_conformance.py` |
| **I** end to end and manuals | `tests/e2e/syncbox_e2e.lua` (`BR.hue_follow` stops with no `lamp_state`, as the real bridge; the fake bridge keeps each lamp's real output; "no PUT ever asks for power save" replaces the bad-pair check; the put-back, Goodnight and re-seat scenarios), `tools/e2e_syncbox.sh` if needed, `src/hue_syncbox/www/documentation.html`, `src/hue_bridge/www/documentation.html`, `docs/composer-checklist.md` (section V), `CHANGELOG.md`, `README.md` (its power-save line); runs `tools/check_doc_tabs.py`; starts after B to G land |
| **Coordinator** | this file; `src/hue_syncbox/driver.lua`, `src/hue_syncbox/driver.xml`, `src/hue_bridge/driver.lua`, `src/hue_bridge/driver.xml` (After A Sync Ends help text), `tests/spec/syncbox_driver_spec.lua`, `tests/fixtures/ledger.lua`, `tools/build.sh` (no change expected), `CLAUDE.md`, `docs/README.md` (the index), `docs/status.md`, and the amendments of 2.6 in `docs/hdmi-sync-contracts.md`, `hdmi-sync-design.md`, `edge-cases-syncbox.md`, `syncbox-resync-design.md`, `syncbox-wirings-research.md`, `hdmi-sync-stage1-design.md`, `entertainment-areas-research.md`, `c4-lighting-guidelines.md`; integration |

Briefs are self-contained: the paths of this file and the documents it builds
on, the signatures of 16.2, the specs of 16.3 each agent owns, the facts of
1.2, and for C, E, F and I the instruction to read the Control4 sources of
section 12. `driver.lua` stays within the limits of
[`driver-locals-design.md`](driver-locals-design.md): the machines live in
`awake.lua` and `seat.lua`, and the driver only wires.

### 16.2 Signatures (fixed here)

```
-- syncbox/awake.lua (A)
a = awake.new{ now, after, log, persist_get, persist_set,
               box_id,       -- () -> the box's id (records are keyed by it)
               send,         -- (fields, tag, cb) -> through tko.set; tag { kind = "keep_awake" }
               pending,      -- () -> true while a Control4 write waits in the queue
               takeover,     -- () -> true while a take-over asks or waits
               wiring,       -- () -> "in_line" | "behind_receiver" | "second_output"
               room,         -- () -> "off" | "on" | "bypass" | "unknown": Control4's room for
                             --    this box (bypass: on, watching a source that skips the box)
               seat,         -- the seat module (before_wake)
               notify }      -- (what, ...): "say", text, attention; "status"
a:observe(model)             -- every good read, after the guard and the seat
a:failed()                   -- a read that brought no state
a:ordered()                  -- programming's Power Save landed: the Control4 order
a:started(origin)            -- any Control4 start-type intent (4.4): ends the order, yield, give-up
a:room_off()                 -- Control4's Room Off (for the cec_usb window and the sink watch)
a:status() -> { state, class, reason, attention, offer, wakes_hour, last }
                             -- state: "awake" | "waking" | "ordered" | "yielded" | "deferred"
                             --        | "gated" | "gave_up" | "unknown"
a:reset(why)                 -- Forget Pairing, a new box, refused, wiring change
awake.C = { SILENCE_MS = 20000, CONTACT_GAP_MS = 10000, FIRMWARE_SETTLE_MS = 120000,
            OUTSIDE_SETTLE_MS = 10000, YIELD_WINDOW_MS = 600000, CEC_WINDOW_MS = 60000,
            BUDGET = 6, BUDGET_WINDOW_MS = 3600000, SINK_WATCH_MS = 30000,
            COALESCE_MS = 3600000 }

-- syncbox/poller.lua (A)
poller.IDLE_MS = 10000
p:set_idle(flag)             -- the at-rest cadence (4.8); ignored while hurried, failing or asleep

-- syncbox/seat.lua (C)
s = seat.new{ now, after, log, persist_get, persist_set, box_id,
              send,          -- (fields, tag, cb) -> through tko.set; tags { kind = "reseat",
                             --    step = "away" | "back" } and { kind = "input_fix" }
              cancel,        -- (kind) -> cancels its own queued writes
              hurry,         -- (ms or nil) -> poller:hurry, at most RESEAT_WAIT_MS
              wiring,
              target,        -- () -> n or nil, why: Control4's input (8.1)
              bound,         -- () -> { [n] = true }: the inputs with a Composer connection
              watching,      -- () -> "start" | "watching" | "rest" | "off": Control4 routes or
                             --    watches through the box (start: no picture yet on this route)
              guard,         -- () -> state, confirming, plan ("sync" | other), origin
              allow_fix,     -- () -> true when the owner's AQ3 answer allows input correction
              notify }       -- "say", text, attention; "view"; "status"
s:observe(model)             -- every good read, after the guard
s:at_risk(n) -> true | false -- 5.3
s:start_plan(fields, model) -> fields, after   -- the pre-flight's hook: the start's fields
                             --    (SR1 may split them) and "reseat" when SR0 re-seats after landing
s:before_wake(model, go)     -- keep-awake's hook: go() at once, or after SR1's selection showed,
                             --    never more than 8 s later
s:reseat_now(n, done)        -- the offered click
s:switch_back(done)          -- the offered click
s:window() -> { away, back, until_ms } | nil    -- the guard's rung 2 and gate 4 (7.6)
s:view(model) -> model       -- HDMI_INPUT held at the target during a re-seat
s:status() -> { dark, dark_since, reseating, tries, at_risk, note, attention, offers }
s:reset(why)
seat.RECIPE = "SR0"
seat.C = { NO_PICTURE_MS = 20000, NO_PICTURE_AT_RISK_MS = 10000, NO_PICTURE_READS = 5,
           RESEAT_AWAY_MS = 3000, RESEAT_WAIT_MS = 15000, RESEAT_TRIES = 2,
           RESEAT_GAP_MS = 30000, RESEAT_BUDGET = 6, RESEAT_BUDGET_WINDOW_MS = 3600000,
           INPUT_SETTLE_MS = 15000, INPUT_FIX_BUDGET = 3, INPUT_FIX_WINDOW_MS = 3600000,
           HURRY_MS = 1000, BEFORE_WAKE_MAX_MS = 8000 }

-- syncbox/state.lua (D): model.awake (4.1); model.picture = true | false | nil (specs not
-- "no signal" and videoSyncSupported true | specs "no signal" and the flag not true | no specs);
-- model.action, model.update = { auto, hour }, model.update_available (text or nil)

-- syncbox/guard.lua (D)
guard.new{ ..., constants = { LINK_GRACE_MS = 20000 }, seat_window = function() end }
-- tag kinds keep_awake, reseat, input_fix: ignored by written and landed; origin "driver"
g:adopt("input_fix")         -- accepted in every wiring when wanted() names the box's source

-- syncbox/av.lua, syncbox/follow.lua (B)
deps.preflight(go)           -- the driver's: go(model) once, with a read no older than FRESH_MS
                             --    (2 s), or the last read after PREFLIGHT_MAX_MS (3 s)
deps.start_plan(fields, model) -> fields, after    -- seat:start_plan
deps.started(origin)         -- awake:started; av and follow call it at every start they queue
-- removed: av.ROOM_OFF_PROPERTY, av.LEAVES_PROPERTY, av.POWER_SAVE, the settings
-- dependency of follow, follow.POWER_SAVE, follow.DEFAULT_AT_ROOM_OFF, is_power_save

-- syncbox/programming.lua (E)
programming.VARIABLES: { name = "SYNC_READY", type = "BOOL", default = "0", volatile = true }
                       -- appended, the eleventh
programming.EVENTS.SYNC_READY = 16, SYNC_NOT_READY = 17
programming.CONDITIONALS: { name = "BOOL_SYNC_READY", label = "Sync Ready", kind = "BOOL",
                            var = "SYNC_READY" }
programming.COMMANDS: ... "Get Ready" appended
p:ready(flag)                -- the driver's settled Ready (5.5): variable first, then the event
deps.ordered(), deps.started(origin), deps.get_ready(done)

-- syncbox/offers.lua (E)
offers.AWAKE = { "inactivePowersave", "cecPowersave", "usbPowersave" }   -- its own record
                             -- AWAKE_KEY and Restore; cecPowersave leaves BOX_WIDE, an existing
                             -- inputs record's entry migrates at load
choices also list, from deps: "Re-seat HDMI n now" (seat), "Switch the box back to HDMI n"
(seat), "Wake the box while the room is off again" (awake's sink latch)

-- hue_bridge/bridge/entertainment.lua (F)
entertainment.RESTORE_UNBOUND_S = 12, PUT_SETTLE_S = 3, LATE_COMMAND_S = 5
e:shown_state(rid) -> the kept state while held, else nil   -- PB6b, read by lights
e:command(rid, fields, sent)  -- the bridge driver tells it of every Control4 command to a lamp
                              --    (sent false: refused because it streams); PB11
```

Every entry is pcall-wrapped by the driver: a failure logs, falls back to
today's behaviour, and never breaks a read or a write.

### 16.3 Specs to add (each agent's own; examples, not a limit)

- **A:** a box in power save after Room Off is woken by one `{hdmiActive}`
  PUT and nothing else; an unknown state writes nothing; a Control4 order
  survives a restart and ends at `started`; an `outside` sleep is woken once
  and the second within 10 minutes yields; the budget gives up at the
  seventh wake and Attention names the class; the idle class is woken every
  time with a 20-minute timer (a fake clock over three hours); contact after
  25 s of silence waits for two reads 10 s apart; a build change waits 120 s;
  overheating blocks; a take-over or a waiting Control4 write blocks; the sink
  watch latches and persists; the poller's 10 s idle cadence.
- **B:** Room Off sends `{syncActive=false}` in each wiring and `OFF` once
  landed; no code path sends `mode=powersave` but programming's command; a
  start from rest waits for a fresh read, zapping does not; the start's
  fields pass through `start_plan`; behind a receiver a source change and
  Resume Sync Now name Control4's input.
- **C:** each clause of 6.1 and each row of 6.3; the debounce and the
  at-risk bound; the seat record across a wake on another input, a picture,
  a sleep, a restart; SR0 on a second output re-seats once after landing;
  the away input rules (unplugged unbound only; never a connected input); the
  back write after Room Off; the bounds (2 tries, 6 an hour); the input fix
  under `allow_fix` and its settle; HSB3 reports only; the view holds
  `HDMI_INPUT`.
- **D:** the guard fix's four cases (section 9); `seat_window` accepted by
  rung 2; the three tag kinds ignored by `written` and `landed`;
  `model.awake` and `model.picture` for every combination; the `device`
  fields read.
- **E:** variable 11 appended and volatile; events 16 and 17 only on a
  settled change, never at the baseline; Get Ready wakes and selects, starts
  no sync; Power Save calls `ordered`; the awake offer records, writes only
  the keys present and on, restores, migrates `cecPowersave` from an inputs
  record, and is offered again when a value comes back on.
- **F:** PB1 to PB11 each, among them: every streamed lamp put back though
  its REST view already reads its kept state; a bare off though the view
  reads off; a never-streamed lamp untouched; a REST change during the
  stream never kept; a stream that starts within 3 s of a put-back keeps the
  put-back's state; the 12 s wait for an unbound area; a Goodnight off within
  5 s of the stop wins; `HUE_STATE` carries the kept state while held.
- **G:** the fakes gain SB130 to SB137 and an option `stuck_input` (SB132)
  set per scenario, off by default, on in the house's second-output
  scenarios; scenarios for the stuck start, the re-seat, the button, the idle
  timer at 1 minute, and the Hue-app off.
- **Coordinator:** the driver spec: both rows gone; Room Off in each wiring;
  the wake at start after two reads; Status and Last Action texts of 4.10
  and 6.4; Ready settled; `tko.set` exemptions for the three tag kinds; a
  driver built with the fakes never sends power save on its own.

New rules for [`syncbox-behaviour.md`](syncbox-behaviour.md) (agent G), each
[verified: house #598] on one HSB2, firmware 3.6.0, on a receiver's second
output:

- **SB130** With no signal on the selected input, `contentSpecs` reads `0 x
  0 @ 0 - SDR` and `videoSyncSupported` false (AF4).
- **SB131** The picture's fields come first; `linked` follows 2.7 to 5.9 s
  later (AF5).
- **SB132** After a wake from power save on input A, the first selection of
  input B (in the wake PUT, 2.5 s or 20 s later) stays `plugged` with SB130's
  values while the box syncs and streams; the same input again, `hdmiActive`
  again, or `syncActive` off and on change nothing. Scope as U2: a fake
  option, not a rule of every box.
- **SB133** Another input for 3 s and back links B in 4.4 to 6.8 s, the sync
  and the area unchanged.
- **SB134** A box that has switched since its last wake links an input
  change at once (1.1 s, or within one read while syncing).
- **SB135** A wake on the input with the source gives a picture in 2.4 to
  6.5 s.
- **SB136** A short press of the box's button selects the next input and
  keeps the mode.
- **SB137** A resync is passthrough for 6 to 11 s, then the box syncs again
  by itself (with the house's auto-sync on).
- SB39's "keeps the mode" half becomes [verified: house #598]; SB74 gains
  "an input that never read `linked` does not end a sync"; SB125 gains the
  fourth case, "accepted and held with no link".

### 16.4 Documents to update

- The amendments of 2.6, each a dated pointer to this file (coordinator).
- `docs/hdmi-sync-contracts.md`: C1.4 (the two rows gone; the Firmware row's
  text), C1.5 (the new Sync Box Settings choices), C1.6 (Get Ready), C1.7
  (events 16 and 17), C1.8 (the conditional), C1.9 (the eleventh variable),
  C2 (the cadence; `behavior` written by the awake offer), C3 (`awake.lua`,
  `seat.lua`), C4 (`OFF`, `DISCONNECT_OUTPUT`, the pre-flight).
- `docs/c4-lighting-guidelines.md`: the notes of section 12.
- `docs/composer-checklist.md` section V (agent I): the rows gone, Room Off
  leaves the box awake, the new choices, events, variable, conditional and
  command, AM18's checks.
- `docs/status.md` ("Now"), `docs/README.md` (this file in the index of
  `docs/`, not the front page: it is a design contract), `README.md` (its
  power-save line).
- Both drivers' Documentation tabs (agent I): rest awake, keep-awake and
  its texts, the awake offer and Restore, Ready and the dealer's gate (and
  that a Navigator pick cannot be held), the no-picture texts and the
  re-seat, the input fix, events 9 and 10 at night until the click, the
  LED; on the bridge, the put-back rules and As Hue decides.

### 16.5 The CHANGELOG line

Under `## Unreleased` (agent I), and the 2.0 lines that say Room Off puts
the box in power save are edited in place (they are unreleased). The
coordinator adjusts the wording to the owner's AQ answers:

```markdown
- The Hue Sync Box now rests awake in every wiring: Room Off stops syncing
  and keeps the picture, and the driver no longer puts the box in power save
  by itself (a box woken from power save on another input could sync with
  no picture). The At Room Off and When The Source Leaves The Box
  properties are gone; an install that had Power save selected now stops
  syncing at Room Off. The driver checks on every read that the box is
  awake and wakes it when it sleeps (its own idle timer, the TV's CEC
  standby, the Hue Sync app, a power cut), within limits it states on Last
  Action, and leaves it asleep after programming's Power Save command until
  Control4 next starts it; its Powered On and Power Save events now follow
  those sleeps and wakes. Keep the box awake in Sync Box Settings turns the
  box's own power-save triggers off, and Restore puts them back. Before a
  sync starts the driver checks the box (awake, on the input Control4
  connects) and fixes what is off; it cannot hold back the receiver or the
  TV, so programming gets a Sync Ready variable, Sync Ready and Sync Not
  Ready events, a Sync Ready conditional and a Get Ready command for scenes
  that want to wait. A sync with no picture now shows on Status, and the
  driver re-seats the input (another input for 3 seconds, then back) within
  limits. The Resume Guard no longer takes a stop for an HDMI resync when the
  sync never had a picture. The Hue Bridge now puts every lamp that streamed
  back to its state from before the sync every time (it skipped a lamp whose
  Hue view already matched, which then kept the TV's last colour), never
  takes that state from a view the stream had changed, shows that state on
  the light's device while it streams, and lets a Control4 command that
  comes as the sync ends win (#602).
```

## 17. Order, release and done

1. This contract on the branch; the PR opened with "Closes #602" at the first
   integrated commit; the `question` issue with AQ1 to AQ5.
2. **Before the seat code:** AM1 to AM6 and AM14 (about ten minutes of the
   VM probe, two of them with the owner for the receiver). The build does not
   wait for them: agent C builds SR0 first, SR1 and SR2 behind
   `seat.RECIPE`.
3. **Wave 1**, in parallel: A, B, C, D, E, F, G, H (the signatures of 16.2
   are fixed here, so none waits for another's interface). **Wave 2:** I,
   once B to G have landed. The coordinator integrates `driver.lua`,
   `driver.xml` and the bridge driver meanwhile.
4. `tools/check.sh` (end to end included) and `tools/build.sh` pass; five
   packages build. A dev build goes to the house only through
   `serve_install.py` for the measurements that need the driver (AM7, AM17).
5. **Release:** a prerelease `v2.0-beta.7` with the CHANGELOG line. No
   `<capabilities>`, proxy or connection change, so no controller reboot
   [assumed: AM18]; the brief names what to read afterwards (the rows gone,
   the new items).
6. **Done**, on the house: Room Off leaves the box awake in passthrough; a
   sleep the box takes by itself is woken within about 10 s and said; a Room
   On after the button moved the box gives a picture; a start into an input
   at risk ends with a picture without a person (re-seat said on Last
   Action); a dark sync shows on Status within 20 s; a Hue-app stop of a dark
   sync is released `unexplained`; every Room Off puts the lamp back to its
   pre-sync state (or lets Goodnight win); the Hue Light device shows the
   kept state while the lamp streams.

## 18. Out of scope

- **The freeze of #598's body** (19:23, 19:35 to 19:37; U4): #598 stays open
  for it, with its replay (the XBOX hop; the resync and the box's own
  restart) on one clock.
- **Holding the receiver, the TV or the room** for the box, in any form
  (5.1).
- **Programming events or a variable for "no picture"**, and a programming
  command to re-seat: the offered click and the texts cover it; added later
  if a dealer asks (additions are allowed).
- **A dealer property "When Sync Has No Picture"**: the re-seat selects only
  the box's own unconnected input, so the advice that driver-made selections
  of other devices be dealer-selectable does not apply.
- **A Navigator "not ready" icon**: a capabilities change.
- **`ledMode`**, `/ir`, `/presets`, the firmware actions, Bluetooth, the
  bridge link (4.9).
- **Persisting the bridge's kept states** (PB10).
- **Healing by the box** (`linkAutoSync` as an intent): still the resync
  design's section 17.
- **The parked measurements** of section 14; HSB1 and in-line testers.
- Several bridges, cameras, standalone boxes (O2).

## 19. How the research conflicts were settled

| Conflict | Settled | Why |
|---|---|---|
| The box's power-save settings: a default-Yes property (sleep paths) against one offered click (inventory, lifecycle, both critiques) | offered, AQ1 | rule 5 and B24; a property default is not a click |
| Re-applying them on drift | FORBIDDEN | a later manual change in the Hue app must win |
| A "Keep The Box Awake: No" property | not built, AQ2 | it would bring power save back as a supported mode and double the test matrix |
| Power Save redefined as "stop syncing, stay awake" (inventory D1) | rejected | a command named power save must not do something else |
| Remove the rows, or only the item with a migration | remove the rows | one item left serves no purpose; no undocumented stored-item behaviour, no `UpdateProperty` migration |
| The wake recipe for a box asleep elsewhere (four versions) | SR0 as shipped, SR1 and SR2 behind a constant, chosen by AM3 to AM6 | none of the proposed sequences ran; the data does not blame the wake PUT itself (the input in the PUT, 2.5 s and 20 s later all failed alike). AR2 keeps `hdmiSource` out of the keep-awake wake for AR4's reason (no input write by itself), not for that one |
| `woke_elsewhere` (sleep paths) and `reseat_pending` (lifecycle) | one seat record (5.3), persisted per box id, the union of H-a and H-b | the same flag; conservative until AM4 |
| Input correction: at once (no picture), after 15 s (lifecycle), report only (sleep paths) | 15 s, only away from unplugged and unconnected inputs, under AQ3 | O4 is the owner's; a person stepping through inputs must reach HDMI 3 |
| A target from "the input last seen with a picture" or "HDMI 1" | FORBIDDEN | Control4's connections are the source of truth (8.1) |
| The away input "else any other" | unplugged and unconnected only; plugged offered; connected FORBIDDEN | PP 116/_1 |
| Idle cadence 5, 10 or 30 s | 10 s | halves the load, the pre-flight's fresh read covers a start (4.8) |
| Wake budgets (three versions) | 6 an hour overall; yield only after unexplained repeats; the idle timer always woken | the owner's "make sure it's awake" |
| "One read in three timed out" (sleep paths) | about 4 % (5 in about 150 s) | the box's log |
| `linked` lags specs "3 to 4 s" | 2.7 to 5.9 s (n=9) | the box's log |
| `cecPowersave` in two offers | moved to the awake offer, with a migration of an existing record | one writer per key; a beta house's Restore still works |
| Extending `is_guard_tag` keeps writes out of `tko.set`'s cancel (no picture) | false: `tko.set` cancels before it reads the tag; 7.5 names each hook | [code: `driver.lua:1614-1631`] |
| `av.lua:605` as a second hazard (owner's-rules critique) | not a hazard: `_leave` tests for "Power save" explicitly | [code: `syncbox/av.lua:605`] |
| Ready including "no pending re-seat" | excluded, as is the picture | it would deadlock a dealer's gate on a second output |
| A per-firmware re-seat counter row | not built | house fact-gathering stays in VM tools |
| `ledMode` offered | left out | not asked for; `edge-cases-syncbox.md` §7 |

## Sources

Prefixes for the DriverWorks documentation under `~/c4-tools/reference/`
(read for reference only; nothing is copied here): **API**
`docs-driverworks-api/source/includes/`; **PP**
`docs-driverworks-proxyprotocol/source/includes/`; **FUND**
`docs-driverworks-fundamentals/source/includes/`; **XML**
`docs-driverworks-xml/source/includes/`; **UIB**
`docs-driverworks-proxyprotocol-uibutton/source/includes/`; **LV2**
`docs-driverworks-proxyprotocol-lightv2/source/includes/`; **BP** and **EX**
`docs-driverworks-fundamentals/source/includes/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`
and `_51-LIGHTV2EXTRAS.md`.

The box's fields and actions as the project's API research reads them from
open-source clients (aiohuesyncbox, Home Assistant's huesyncbox, openHAB):
[`syncbox-api-research.md`](syncbox-api-research.md) §2.5 to §2.13, cited by
file and line there; nothing of Signify's login-walled documentation is used.

The project's own: [`hdmi-sync-design.md`](hdmi-sync-design.md),
[`hdmi-sync-contracts.md`](hdmi-sync-contracts.md),
[`hdmi-sync-stage1-design.md`](hdmi-sync-stage1-design.md),
[`hdmi-sync-stage3-design.md`](hdmi-sync-stage3-design.md),
[`hdmi-sync-stage4-design.md`](hdmi-sync-stage4-design.md),
[`syncbox-resync-design.md`](syncbox-resync-design.md),
[`edge-cases-syncbox.md`](edge-cases-syncbox.md),
[`syncbox-behaviour.md`](syncbox-behaviour.md),
[`syncbox-wirings-research.md`](syncbox-wirings-research.md),
[`syncbox-control4-research.md`](syncbox-control4-research.md),
[`syncbox-probes.md`](syncbox-probes.md),
[`entertainment-areas-research.md`](entertainment-areas-research.md),
[`simplify-research-compat.md`](simplify-research-compat.md),
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md),
[`fakebox-design.md`](fakebox-design.md),
[`offline-design.md`](offline-design.md),
[`driver-locals-design.md`](driver-locals-design.md),
[`composer-remote.md`](composer-remote.md),
[`composer-checklist.md`](composer-checklist.md); issues #514, #557, #586,
#598, #602.
