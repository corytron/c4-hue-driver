# 2.0 sync box rests awake: keep-awake, ready before video, a sync with no picture, and the put-back

The coordinator's contract for issue #602 (part of #514), written on
2026-12-03 against `main` at 4892af2 (the house runs `v2.0-beta.6`, build
739). It follows the hardware findings of #598 and the owner's decisions of
the same evening. Status: **contract, before any code.** The owner answered
AQ1 to AQ5 on 2026-12-04 (#606), and the same morning confirmed the two
readings of AQ4 and AQ5, decided LQ1 (#603's) and set a design constraint on
polling; this revision of the same day carries all of it into every section
it reaches (the decisions in 2.1 and 2.2, the rules in 2.5, the amended
rules in 2.6, the cadence in 4.8, the settings in 4.9, the input and the
plan stop in 8.2 and 8.4, the resync budget in section 9, the put-back in
10.2, the cases in 11, the measurements in 14, the record in 15). The code
that depends on a measurement marked "before" in section 14 waits for it;
the build itself does not (17.2). The coordinator's readings R3 to R6 and
the nearest behaviours N1 to N7 (2.2) are built as written and posted to
#606 for the owner's look. Every builder works against this text; a change
goes through the coordinator.

The contract is on branch `design/syncbox-rest-awake-602`, cut from `main`;
the build lands on the same branch (one branch and one PR per feature), and
the PR carries "Closes #602". Nine agents edit disjoint files at the same
time (section 16).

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

**The answers to AQ1 to AQ5 (owner, 2026-12-04, #606, verbatim):**

> "1) is it possible to disable them programatically once the box is learned
> by the driver. If so thats preferenctial and should be maintained
> throughout the lifespan of the sync box's deployment within control4. 2)
> no, not for power saving reasons at least. give me a reason that solves a
> problem rather than creates one and maybe i'll reconsider. 3) if the box's
> input get moved while a video or audio scene is active and control4 didn't
> orchestarate it? change it back no questions. doesn't mater if the ports
> are empty or occupied. It's too much churn to try and account for things
> happening outside of control4 purview.4) agree we should queue up whatever
> was asked of the light during sync and apply the end state, if nothing is
> asked during sync we apply the before sync state. if thats possible? 5) if
> the box starts a sync by itself due to some automation mechanism, it means
> the user didn't RTFM and turn all those things off, which we should be,
> just like we turn CEC off everywhere we can to cut down on source changes
> and auto power ons. we're trying to make control4 the high level
> orchetrator. everything else should be deferring to c4"

**Closing the open points (owner, 2026-12-04, #606):** AQ4 confirmed,
"whatever was asked of the light" includes a Hue automation's change during
the sync, not only Control4's commands; AQ5 confirmed, a sync the box starts
by itself while Control4's plan says off is stopped by the driver; LQ1 (the
Sync Intensity button's order) is "step down", carried by the #603 contract.

**A design constraint (owner, 2026-12-04, #606):** "minimise polling; prefer
streamed events wherever one exists" ("polling is always expensive"). The
bridge's event stream and Control4's own events trigger a read of the box;
the timer's read is the fallback for what no event reports, at the slowest
cadence that still meets each rule, faster only for the seconds a
transition needs, and the contract states each cadence with the reason no
event can replace it (4.8).

The principle behind all five: **Control4 is the orchestrator, and for the
device it orchestrates the driver acts without a click.** For the sync box
this reverses the earlier "only by a click" rule for the box's own settings
(rule 5 and B24 of `edge-cases-syncbox.md`), O4 ("the driver never switches
back") and O11 wherever the last word differs from the state before the
sync. The amended rules are listed in 2.6; the questions as asked and each
answer are in section 15.

### 2.2 What they mean here

| # | Decision | Where |
|---|---|---|
| AD1 | The box rests awake in every wiring. The driver never sends power save (AR1, AD7); Room Off and a source that leaves the box stop syncing and keep the picture | section 3 |
| AD2 | The driver checks on every read that the box is awake and wakes it when it sleeps, within bounds it says on Last Action | section 4 |
| AD3 | Before a sync starts in a room whose video passes the box, the box is checked (awake, on the input Control4 connects) and what is off is fixed first | section 5 |
| AD4 | The earlier idea (the box set first, the receiver after) becomes the standing state: an awake box already waits on its input. Where a dealer builds the start in programming, the driver offers what that scene needs to wait (5.4) | sections 4, 5 |
| AD5 | A sync with no picture is shown and repaired within bounds; the input Control4 expects is kept; the guard and the put-back faults are fixed | sections 6 to 10 |
| AD6 | AQ1: once the box is paired, the driver turns the box's own power-save triggers off by itself and keeps them off for as long as the box is deployed in Control4: it writes them again whenever a read shows one on. No click. The values the box had are recorded once, so that Forget Pairing, and on a best-effort basis the device's removal, can put them back | 4.9 |
| AD7 | AQ2: the box never sleeps. No sleep path: the driver sends power save never, programming's Power Save command is kept for old programming but refused, no property lets the box sleep, and a box that sleeps anyway is woken | 3.4, 4.4 to 4.6 |
| AD8 | AQ3: during a video or audio session through the box, an input Control4 did not select is put back at once, whatever the other input holds, in every wiring. No port conditions and no hourly cap; one bound against a fight loop, stated as engineering | 8.2 |
| AD9 | AQ4: the last word wins. What is asked of a lamp during a sync, from Control4 or from Hue (a Hue automation's change included: **confirmed 2026-12-04, #606**), is applied when the sync ends; when nothing was asked, the lamp gets its state from before the sync. The put-back always sends | 10.2 |
| AD10 | AQ5: the driver turns the box's own automations off by itself and keeps them off, as AD6 (auto-sync on link, CEC and hot-plug input switching; `linkAutoSync` under W2 is N4). A sync whose last Control4 word is not a start, while Control4's plan says off or Do not sync, is stopped by the driver (**confirmed 2026-12-04, #606**); a Control4 start is never stopped | 4.9, 8.4 |
| AD11 | The owner's polling constraint: events trigger the reads wherever one exists; the timer reads only where none can, each cadence stated with its rule and the reason no event replaces it; at rest the box is read every 60 s, fewer reads than a box resting in power save cost before | 4.8, AR11 |
| AD12 | LQ1: step down (Intense, High, Moderate, Subtle, then Intense again) | the #603 contract |

**Readings the owner has not stated in his own words**, each the
coordinator's, marked for him to see; each is built as written unless he
says otherwise (R1 and R2 of the first revision, on AQ4 and AQ5, are now in
AD9 and AD10: the owner confirmed both):

| # | Reading | Why | Where |
|---|---|---|---|
| R3 | A sync started from the Hue Sync app or another client while Control4's plan says off is stopped once too (the driver cannot reliably tell it from the box's own start); started again on the same link, it stands and is reported | AQ5's confirmed stop, bounded once per link as AQ5's alternative was | 8.4 |
| R4 | Outside a session the box is put back on Control4's input only on a receiver's second output with a room followed, where the TV cannot see it; the target there is the input Control4 last selected since the last Room On or Off, else the Composer connection. In the display wirings nothing is written at rest and the next start names Control4's input | the owner spoke only of an active session | 8.2 |
| R5 | In the display wirings a wake is held back where it could turn the TV or receiver on: the **sink watch**, latched per box once a wake was seen to wake the TV, holds the wakes while Control4 does not watch through the box until its Sync Box Settings choice clears it (the pre-flight wakes the box at each start); the **bypass hold**, while the room watches a source that skips the box, until Room Off or a start through the box; and a **`cec_usb` sleep** (the TV just went to standby), until Control4's next start-type intent. On a receiver's second output none of the three applies | a wake that powers a TV on outside Control4 creates the problem AQ2's answer asks the driver not to create | 4.4, 4.6, AC2, AC33 |
| R6 | A stop from the Hue app or another client while Control4's plan says sync stands: the guard releases it `unexplained` and does not resume it (resync rule 4, "a deliberate stop wins"; section 9), as a person's stop always has | the owner decided what is undone (the input during a session, a sync against an off plan, a sleep, the box's settings); he did not name a person's stop, and undoing it would fight the person in the room | 2.5 AR12, section 9, AC46 |

**Nearest behaviours, for the owner's eye**: where an answer cannot be
carried out exactly as said (the reviews of 2026-12-04 found each), what is
built instead and why. Each is built as written unless he says otherwise:

| # | Answer | What cannot be done as said | What is built | Where |
|---|---|---|---|---|
| N1 | AQ4: "apply the end state" | whether the lights module **sees** a change to a streaming lamp's view at once is unmeasured: D21, L6 and `entertainment-areas-research.md` 5.2 say Hue reports nothing for a streamed lamp (AF10 measured the REST view only) | if AM26 shows the event stream carries it, as written; if not, the put-back reads the bridge's view with one GET before it sends, so the lamp still gets its last word, but the device shows a Hue-side change only when the sync ends, and a Control4 command from its own target | PB1, PB6b, 12 |
| N2 | AQ4: "apply the before sync state" | the house lamp is a gradient lightstrip; a body of one colour flattens a gradient and stops an effect, and a dynamic or smart scene cannot be restarted from a still view | the body also carries the lamp's gradient points and its effect when nothing was asked of its colour [assumed shapes, AM26]; a dynamic scene comes back still (PB14) | PB3, PB14, 12 |
| N3 | AQ4: "queue up whatever was asked" | if AM26 shows a command ends a lamp's stream, the bridge cannot hold it | PB12-F: the bridge driver keeps Control4's commands and applies them at the end; Hue-side changes still come through the view; the device shows a kept command only when the sync ends; a Hue Scene recall from Control4 is refused while one of its lamps is held (new) | PB12, 12 |
| N4 | AQ5: "turn all those things off" | on a receiver's second output with Follow Room None (W2) Control4 plans nothing for the box, and its own auto-sync is the only thing that starts it; off, that box never syncs again unless programming or an app starts it | there, `linkAutoSync` stays the box's own (and its recorded values go back when Follow Room is set to None); every other automation is kept off. Alternative: off there too, and the manual says to set Follow Room | 4.9, AC32 |
| N5 | AQ5, with When Sync Ends By Itself = `Leave it` | `Leave it` was "today's behaviour exactly", which relied on the box healing every resync by its auto-sync (AF9); with auto-sync off, nothing heals it | `Leave it` now means a resync ends the sync and nothing resumes it; its help text says so. Alternative: leave `linkAutoSync` on under `Leave it` (an exception to AD10) | 9, 2.6 |
| N6 | AQ5, in line after a Director restart or an Update Driver mid-film | the guard does not adopt in line (Director's plan is unknown until it routes again, W23), and the box no longer heals a resync | a resync then ends the sync; the next Control4 start (a source change, Room On) starts it again | 9, AC91 |
| N7 | AQ3: "change it back no questions" | at driver start Control4 has seen no move: the box may already be on another input, or syncing against an off plan, before the first read (W15's baseline) | what the first two reads show is the baseline, reported, not undone; a later move or start is put back or stopped, and the next Control4 selection or start names Control4's input anyway | 4.7, 8.2, 8.4, AC94 |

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

- **The interim setting probably still lets the box sleep** until this
  build is installed. With `inactivePowersave` at the box's default (20
  minutes, [assumed: F8 of `edge-cases-syncbox.md`]) and nothing linked after
  Room Off, the box goes to power save about 20 minutes after every Room Off
  (SB77). Nothing is changed on the box from here; AM1 reads the value. The
  first reads after the update turn it off (AD6, 4.9).
- **Events 9 and 10 stay quiet at night.** With the box's own triggers off
  (AD6), a sleep is rare: a setting that came back on, the Hue Sync app, a
  power cut. Each one still fires Power Save and each wake Powered On (they
  stay honest, C1.9).
- **Firmware updates.** Whether the box installs its nightly update while
  awake is unknown and takes longer than a minute to learn; it is parked
  (section 18) and watched on the Firmware row. An update that resets the
  box's settings is undone at the first reads after it (AC66).
- **Auto-sync.** A box that rests in passthrough would sync by itself when a
  source links, whatever Control4's plan says (SB73); before, power save
  prevented it. The driver turns auto-sync off (AD10) and stops a sync
  Control4 did not ask for while its plan says off (8.4).
- **The box no longer keeps a person's input during a film.** Its button,
  the Hue Sync app or another client moving the input while Control4
  watches or listens through the box is undone in every wiring (AD8): within
  about 3 s while a sync runs under the Resume Guard (2 s reads), within
  about 6 s in a session that does not sync or syncs unguarded (Do not sync,
  music, `Leave it`: 5 s reads), and at the next read at rest on a second
  output (R4, up to a minute). The manual says so.
- **Fewer reads than before** (AD11): at rest the box is read every 60 s
  (before #602 a box resting in power save was read every 30 s); events
  trigger a read at once (4.8). So the box's rows and events lag a change
  made outside Control4 at rest by up to a minute.
- **The box's auto-sync is off, so the guard heals every resync.** A resume
  that holds no longer counts against the guard's budget (section 9);
  `Leave it` now means a resync ends the sync (N5); in line after a
  Director restart a resync ends the sync until the next Control4 start
  (N6); a second output with Follow Room None keeps the box's own auto-sync
  (N4).
- **In line and behind a receiver ship partly assumed.** The stuck input,
  whether a woken box wakes the TV over CEC, and what the TV shows from a box
  whose input is dark are unmeasured there (section 14, parked). The acts
  that would be visible in those wirings are offered or reactive, not
  proactive (AR9), except the input put-back of AD8, which the owner
  decided for every wiring.

### 2.5 Rules behind every section

They extend the eight rules of `edge-cases-syncbox.md` and the nine of the
resync design.

1. **AR1. Awake is the rest state.** The driver never sends power save
   (`mode` `powersave`, `hdmiActive` false, `toggleHdmiActive`), by itself
   or for programming: the Power Save command is refused (AQ2, 3.4).
2. **AR2. A wake is a wake.** The keep-awake write is `{"hdmiActive": true}`
   alone (SB34): never `mode` or `syncActive`, which start a sync (SB31,
   SB32), and never `hdmiSource` in the same PUT. A selection made before a
   wake (recipe SR1, 5.3) is its own earlier PUT.
3. **AR3. A failed read is never "asleep".** An unknown or contradictory
   state writes nothing (4.1).
4. **AR4. Control4 owns inputs.** Input writes go only toward Control4's
   own input: the input Control4 last selected, Director's route or a
   Composer connection (8.1), never a guessed one, except a re-seat's
   bounded away step (AR6, 7.3). During a session an input Control4 did not
   select is put back at once, whatever the other input holds (AQ3, 8.2).
5. **AR5. The box's own automations are off while Control4 runs the box**
   (AQ1, AQ5): the driver turns them off by itself once the box is paired,
   writes them again whenever a read shows one on, and records the box's
   own values once so they can go back when the box leaves Control4 (4.9);
   under W2 `linkAutoSync` stays the box's own (N4). This replaces rule 5
   and B24 of `edge-cases-syncbox.md` for the sync box; the wiring settings
   (`arcBypassMode`, `soloMode`) still change only by a click, and the
   picture settings are never written (4.9).
6. **AR6. A re-seat runs only on evidence** (an input at risk, 5.3, or a
   dark sync, section 6), is bounded, is invisible to programming, is tagged,
   and is kept by the guard.
7. **AR7. Control4 wins.** Any Control4 write supersedes a keep-awake,
   re-seat, input-fix or plan-stop write; a settings write is never sent
   while a Control4 write waits, and one already out delays a Control4 write
   by at most its own request (4.9). A Control4 stop is never undone, and a
   Control4 start is never stopped by the driver (8.4).
8. **AR8. Every loop has a clock and a bound**, and a Last Action line when
   the bound is reached. Where the owner said "always" (a sleeping box is
   woken, a setting is kept off) the bound is a back-off that slows the
   driver down, never an end; elsewhere (a re-seat, the input put-back) it
   ends the loop until Control4 acts again. Each bound is engineering
   against a fight with a person or another controller, not a policy.
9. **AR9. Every wiring, every house.** Nothing depends on this house. Where
   a fault is measured (a receiver's second output) the driver acts ahead of
   it; where it is not (in line, behind a receiver) the driver acts only on
   what it sees (a dark sync), because there any input change shows on the
   TV, and, during a session, on the input put-back the owner decided for
   every wiring (AQ3, 8.2). Below, **the display wirings** are in line and
   behind a receiver, where the box's own output carries the picture.
10. **AR10. No CEC reliance, no internet.** Only the box's own API is read.
11. **AR11. Events first, fewer steady reads** (owner, 2026-12-04, AD11).
    A read is triggered by an event wherever one exists (the bridge's area
    events, Control4's own commands); the timer reads only where none can,
    at the cadence 4.8 states with its rule; at rest that is 60 s, fewer
    reads than a box resting in power save cost before. Keep-awake and the
    settings ride those reads (GET `/api/v1` carries `behavior`, SB1); a
    re-seat hurries the poll to 1 s for at most 15 s, and an input put-back
    and a plan stop each add one confirming read (AF11).
12. **AR12. Control4 is the orchestrator** (owner, 2026-12-04). For the box
    it orchestrates, the driver acts without a click on what the owner
    decided: the box's own automations (AQ1, AQ5, 4.9), a sleep (AQ2,
    section 4), the input during a session (AQ3, 8.2) and a sync against an
    off plan (AQ5, 8.4). Anything else that happens outside Control4's
    purview is reported, not undone: a person's stop from the Hue app while
    the plan says sync stands (R6). Only the box's own API is written;
    Director, the room and other devices are never commanded (5.1).

### 2.6 Rules and rows this contract amends

The coordinator writes a dated pointer to this contract at each; history
stays as written.

| Where | Today | Becomes |
|---|---|---|
| `hdmi-sync-design.md` O6, 5.2 ("OFF ... puts the box in power save"), 5.3, 3.2 ("power (wake, power save)"), 5.8 (a followed room's power "drive[s] sync start, mode and power save"); contracts C1.4 (two rows), C4 (`OFF`, `DISCONNECT_OUTPUT`) | Room Off puts the box in power save by default | AD1: Room Off and a leaving source stop syncing; both rows removed (3.2); power is a wake only, Power Save is refused (3.4) |
| `edge-cases-syncbox.md` I2, I3, I5, recommendation 7, open question 6 ("stop syncing and put the box in power save") | the TV's off leaves the box asleep; one write wakes and selects; Room Off powers the box down | section 4 wakes it; the one-write wake plus input is the measured stuck recipe (5.3); Room Off stops syncing |
| `edge-cases-syncbox.md` C14; `syncbox-wirings-research.md` W15 | nothing sent at start; "waking ... the box at start" forbidden | nothing at start **except the wake and the settings write**, after the identity check and two reads (4.7, 4.9), by the owner's decision; what those reads show is the baseline, not a move to undo (8.2, 8.4, N7). W23 and I15 stand as written for a contact after a silence |
| `syncbox-resync-design.md` rule 5 ("never wake a box on a read"), row S7 ("wake blind; write the idle timer") | | scoped to the guard: the guard still never wakes, writes `behavior` or resumes after a sleep; keep-awake is a separate owner with its own rules (section 4), and `own.lua` writes the idle timer by the owner's decision (AQ1, 4.9) |
| `syncbox-resync-design.md` S10 (auto-sync against an off plan: not guarded) | | decided (AQ5, confirmed): the box's auto-sync is turned off (4.9) and a sync whose last Control4 word is not a start is stopped once per link (8.4, R3) |
| `syncbox-resync-design.md` S17 (a sync `linkAutoSync` started on the plan's source is kept) | | unchanged, and rarer: `linkAutoSync` is off (4.9) except under W2 (N4), so after a resync the guard's own resume brings the sync back, not the box (section 9) |
| `syncbox-resync-design.md` rows R8 and K5 (at 6 tries in 10 minutes, release `budget`), section 9 of this file | a resync the box heals itself is `healed`, not a try | a resume that is confirmed is taken off the budget; one that does not land or fails inside `CONFIRM_MS` still counts (section 9) |
| `syncbox-resync-design.md` K21 and the property row of its section 8 ("Leave it" is "today's behaviour exactly"); the When Sync Ends By Itself help text in `driver.xml` | the box's auto-sync heals a resync under `Leave it` | `Leave it`: a resync ends the sync and nothing resumes it, since the box's auto-sync is off (N5); the help text says so |
| `syncbox-resync-design.md` rung 4 | a missing link is evidence | only once a picture was seen, or while the sync is young (section 9) |
| `syncbox-wirings-research.md` W2 ("On a second output the box runs on its own settings (its auto-sync)") | | stands for `linkAutoSync` (N4): under W2 it stays the box's own; the box's other automations are kept off there too (4.9) |
| `edge-cases-syncbox.md` rule 4, I1, open question 3 and recommendation 5 ("no switch back"); design O4 ("never switches back") and 5.2 ("the driver never switches back ... handing inputs to Control4 is offered"); contracts C4's last paragraph (the box's own changes "reported only"); `syncbox-resync-design.md` rule 2 ("the one exception", "never overrules an outside choice"), row S12 (Never: "switch back"; release `input_changed`) and rung 2's row, and the header of `follow.lua` ("acts on nothing the box does by itself"), which rule 2 names | | reversed by the owner (AQ3): during a session an input Control4 did not select is put back at once, whatever the other input holds, in every wiring (8.2); the guard's `input_changed` release is followed by the put-back and `guard:adopt("input_fix")`, or by the route's own start when the move ended the sync, and one Last Action line replaces the guard's. Rule 2's exception widens to the put-back and the plan stop (8.4). The box's changes are still reported, and Director itself is still never corrected |
| `edge-cases-syncbox.md` rule 5, B24, I7, recommendation 6, open question 2 (auto-sync left to the box at first); design O4's first half ("offered off with one reversible click"), O18 ("offers to turn the box's CEC behaviours off"), 3.2 ("Offered, never automatic: handing input selection to Control4"), 5.4 ("One reversible click ... Never changed by itself") and 5.8 ("The offer of 5.4 covers every CEC behaviour"); `hdmi-sync-stage4-design.md` §1 item 4 and §5 ("turned off or restored only by a click"); `syncbox-resync-design.md` V9 | | reversed by the owner (AQ1, AQ5) for the sync box: the driver turns them off by itself and keeps them off for the box's deployment (4.9), `linkAutoSync` under W2 excepted (N4). The Hue Bridge's automation audit (#280) keeps its click: it is about the bridge, not the box |
| `edge-cases-syncbox.md` §7 ("no writes to the power-save settings"); `offers.lua` header ("usbPowersave, inactivePowersave never written", "never written by itself", "Attention only for input switching") | | written by the driver itself (AQ1, 4.9); "Let Control4 choose inputs" and "Restore the box's input switching" leave Sync Box Settings; the wiring offer keeps its click |
| `hdmi-sync-contracts.md` C1.5 (Sync Box Settings: Let Control4 choose inputs and its Restore), C1.6 (Power Save), C2 (`PUT /behavior` "only on the offers' clicks"; the state model's `behavior` row, "the input switching and auto-sync flags") | | C1.5: both choices gone (4.9); C1.6: Power Save kept and refused (3.4); C2: `PUT /behavior` by the driver itself for the automations (4.9), by a click for the wiring; the state model reads all seven keys of 4.9 |
| `edge-cases-syncbox.md` C4, C5, recommendation 14 (at a delete only the bridge's tombstone; Forget Device only deletes the registration) | | C4: at `OnDriverRemovedFromProject` the box's own values are also sent back once, best effort (4.9, AC67), and the registration still stays; C5: Forget Pairing first puts the box's own values back and reads them (AC68) |
| `hdmi-sync-design.md` 6.3; contracts C6 ("a lamp whose end state differs is set back"); `hdmi-sync-stage1-design.md` §2, §4.3; resync design V8 | the put-back only "wherever Hue's end state differs" | always, to every lamp that streamed (section 10) |
| `hdmi-sync-design.md` O11, 6.3 ("commands that came during the stream are not applied"), O9, section 10 ("Commands during a sync are not applied"); contracts C6 ("Commands that arrived during the stream are not applied"), C7 ("a command is answered at once with the known state"); `hdmi-sync-stage1-design.md` §2 T3 ("they do not send one (O9)"), §4.3 ("Commands that came in during the stream are never applied"), §4.5, §5.1 (the bridge queues no `HUE_SET` or `HUE_DIM` for a streaming lamp, the light driver sends none, a zone light whose lamps all stream included); `lights-design.md` (its header, a streaming lamp's device "sends no commands"; its Messages paragraph on `HUE_STATE`'s `streaming`); `zone-light-design.md` §5 (a zone light whose lamps all stream behaves as a light whose lamp streams); `c4-lighting-guidelines.md` D21 ("commands that came during the stream are not applied"), L87's 2.0 note | | reversed by the owner (AQ4) where the last word differs from the state before the sync: with After A Sync Ends = Put the lights back a command to a streaming lamp, or to a zone light whose lamps all stream, is sent, the bridge keeps it in its view, and the put-back applies the last word (PB1, PB6, PB12); with As Hue decides the refusal stays (PB5). O9 stands in its first half: the sync keeps running and the device says so |
| `entertainment-areas-research.md` 5.2 and 5.3 (a streamed lamp's device gets "no reports", "No events while the stream runs"; a command "not sent" by default) | | a research note, kept as history: with Put the lights back a command is sent (PB12); whether an event follows a change to a streaming lamp's view is measured by AM26 (PB1, N1) |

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
- The same first reads turn the box's own automations off (4.9) and say so
  in a second Last Action line, so a beta house learns both at once.

### 3.4 The power surface for programming

Nothing is removed or renumbered: removing events, commands or variables
breaks dealers' programming [verified: FUND
`14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`].

| Item | Today | Under rest awake |
|---|---|---|
| Event 9 Powered On, event 10 Power Save | fire on POWER changes | unchanged; they fire for the rare sleep the box still takes (a setting that came back on, the Hue Sync app, a power cut) and for the driver's wake after it (honest, C1.9). Descriptions in `driver.xml` say so |
| Variable `POWER` (eighth, `on` or `powersave`) | | unchanged; variable ids follow `AddVariable`'s order, so it stays [code: `syncbox/programming.lua:153-164`] |
| Conditional `BOOL_POWERED_ON` | | unchanged |
| Command Wake | `{"hdmiActive": true}` | unchanged; wakes at once through the back-off and any hold of R5, and resets the back-off (4.6); the sink-watch latch itself stays until its Sync Box Settings choice |
| Command Power Save | `{"mode": "powersave"}` | **refused (AQ2)**: nothing is sent; Last Action `Not done: Living Room Sync Box stays awake; the driver no longer puts it in power save (#602)`; logged once per run at warning level so a dealer finds the programming that still calls it. The command keeps its name, its place and its sort order, because commands must not be removed from a released driver [verified: FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`]; its description in `driver.xml` becomes `Kept for old programming: does nothing, the box stays awake` [assumed: a description may change in an update; AM18 checks that programming naming it still resolves] |

Redefining Power Save under its old name as "stop syncing and stay awake" is
rejected: a command named "Put NAME in power save" that silently did
something else breaks "report what is known" (rule 7) and the spirit of the
update rule above. Refusing it is not that: nothing is done, and Last Action
says so. Room Off already stops syncing (3.1), so programming that called
Power Save at Room Off loses nothing it needed.

The owner will reconsider a sleep path only for "a reason that solves a
problem rather than creates one" (AQ2). Every problem on record but one
comes from the sleep (1.2). **The one candidate**, for the owner and not
built: AF8 (n=1), a power save and a wake on the same, wired input repaired
a box that synced with no picture; it would be the only remedy where no
re-seat is possible (HSB3, or a box with every input used, 7.3). AM23
measures whether it holds; only if it does does the coordinator put it to
the owner as that reason (15), and nothing sends power save before he
answers. A house that wants the box dark for weeks unplugs it (AC44).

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
- When the box is asleep on an input that is not Control4's input, at a
  start anywhere, or at rest on a receiver's second output with a room
  followed (R4), the seat module is asked first (`seat:before_wake`, 16.2):
  under recipe SR1 (5.3) it selects Control4's input while the box sleeps;
  otherwise it lets the wake go at once and records the wake (5.3). At rest
  in the display wirings no input is written (R4): the wake goes at once,
  and the next start names Control4's input.
- Powered On fires when a read shows the box awake (the box did wake), and
  Last Action names the cause (4.10).

### 4.4 Why the box slept, and what each cause gets

The driver never orders a sleep (AR1), so every sleep is one it did not
order. Each is classified at the first read that shows it, from what
preceded it, for the Last Action line and for the setting to write again;
**every class is woken** (AQ2), and the class only decides when (R5 is the
one departure, in the display wirings). A sleep's moment lies between the
last read that showed the box awake and the first that shows it asleep; a
window below counts when it overlaps that span, so a slower cadence (4.8)
only widens it:

| Class | Told by | Keep-awake |
|---|---|---|
| `idle` | `behavior.inactivePowersave` above 0 (it came back on: AC65, AC66), and the sleep comes at least that many minutes, less one, after the box last synced or last showed a `linked` port | wake at once (gates 4.5); `inactivePowersave` written 0 again (4.9) |
| `cec_usb` | `cecPowersave` or `usbPowersave` 1 (it came back on), and the sleep comes within `CEC_WINDOW_MS` (60 s) of Control4's Room Off or of the box's output leaving `linked` | the key written 0 again (4.9); on a receiver's second output, wake at once; in line and behind a receiver the TV has just gone to standby, so the wake is held until Control4's next start-type intent (R5), when the pre-flight wakes it |
| `contact` | the driver's own start, or the first good read after two or more failed reads in a row spanning `SILENCE_MS` (20 s) or more, from the first of them to that good read: a reboot, a power cut, Wi-Fi (a gap between two good reads is never a silence, whatever the cadence, and one failed read at rest is AF11's ordinary loss) | wake after the contact settle (4.7) |
| `outside` | none of the above: the Hue Sync or Hue app (AF8), another API client (Home Assistant's power switch writes `mode` [verified per `syncbox-api-research.md` §2.6: its `switch.py:33-41`]), a preset that holds power save (SB49), a learned IR code, the box's button | wake after `OUTSIDE_SETTLE_MS` (10 s) and two reads that both show it asleep, every time; a person who keeps turning it off meets the back-off (4.6), never a yield |

The `control4` class of the first draft (programming's Power Save
remembered as an order) is gone with the command's refusal (3.4): no
Control4 order to sleep exists. A beta house never had one persisted (the
order was never built).

Two Control4 registrations (another controller or a dealer's test project,
B3 of `edge-cases-syncbox.md`): when a read shows another registration's
`lastUsed` moving just before an `outside` sleep [assumed: when `lastUsed`
moves, SB88; AM12], Attention says another controller or app controls the
box, and the wake still goes. The other registration is never deleted.

### 4.5 Gates (all at the moment of the write)

1. Paired, the identity trusted, online, the registration not refused
   (B5, B6).
2. `model.awake` false (never nil), and the class's own read rule (4.4).
3. No sink-watch, bypass or `cec_usb` hold (4.4, 4.6, R5), and the back-off's
   clock has run out (4.6).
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

The gates delay a wake; none cancels it. A wake held by a gate goes at the
first read after the gate opens.

### 4.6 Bounds

- **Back-off** (against a fight loop, AR8): after `BUDGET` (6) wakes in a
  rolling hour per box, a wake that did not land included, keep-awake wakes
  at most once per `BACKOFF_MS` (10 minutes) until an hour passes with fewer;
  it never stops. Attention names the likeliest class and says the box keeps
  going to sleep (another controller, an app, a setting the box will not
  keep). With the box's own triggers off (4.9) only a person or another
  client can reach it. Control4's start-type intents (Watch, a sync start,
  Wake, Get Ready) wake at once whatever the back-off says, and reset it.
- **Sink watch** (in line and behind a receiver; a departure from AQ2 marked
  R5): after a wake while Control4 does not watch through the box, if a read
  within `SINK_WATCH_MS` (30 s) shows the box's output going from not
  `linked` to `linked`, and the last read before the sleep had shown the
  output not `linked` (so the TV was already off; SB72: an output linked
  before a sleep reads linked again after any wake, which would latch the
  watch falsely after a Hue-app off with the TV on, AF8), the wake has
  probably woken the TV or the receiver over HDMI [assumed: unmeasured;
  a tester in line, AM9 for a second output]. The poller reads every 5 s
  through that window (4.8). A wake that powers a TV on outside Control4 is the problem the owner
  asked the driver not to create, so keep-awake then holds that box's wakes
  while Control4 does not watch through it (latched, persisted per box id,
  because it describes the wiring, not one night); the pre-flight wakes it at
  the next start (5.2). Attention says so, and Sync Box Settings offers
  `Wake the box while the room is off again`, which clears the latch.
- **Bypass** (in line and behind a receiver, R5): while Control4's room
  watches a source whose path skips the box, a sleeping box is woken only at
  Room Off or a start through the box, because the TV shows another input
  and a wake could switch it to the box [assumed: CEC from a waking box;
  unmeasured]. On a second output the wake goes at once.
- **Switched power:** reads that fail from the first read after Room Off's
  landing (no good read between) until after Room On, twice, raise one
  Attention (`the box loses power with the room: give it constant power`)
  and nothing else.

### 4.7 Driver start, a restart, contact after silence

The poller fires `on_online` only after its five-minute offline rule [code:
`syncbox/poller.lua` `OFFLINE_AFTER_MS`; `driver.lua:2565`], so a 30-second
reboot never calls it. Keep-awake keeps its own clock of the last good read
and counts a silence only from failed reads (4.4 `contact`):

- **At driver start** (an Update Driver, a Director restart, a controller
  reboot) and **after a silence of `SILENCE_MS` (20 s) or more**: the wake
  goes only after two good reads at least `CONTACT_GAP_MS` (10 s) apart that
  both show the box asleep, with the identity check passed and the same
  firmware and build (a change waits `FIRMWARE_SETTLE_MS`). Keep-awake asks
  for the second read `CONTACT_GAP_MS` after the first (4.8), so the wait is
  10 s, not a cadence.
- **What is written then.** At driver start the wake and the settings write
  of 4.9 are the only writes (2.6: W15 and C14 amended): the settings write
  rides the same two reads, since it changes nothing the box does at once
  (SB63 [assumed]). No input, mode or sync is sent at start.
- **The baseline.** What those two reads show of the input and of the sync
  is a baseline, reported and not acted on: the input put-back (8.2) and the
  plan stop (8.4) act only on a move or a sync start seen after it (N7).
  Control4's own next selection or start names its input anyway (5.2).
- **At contact after a silence**, W23 and I15 stand as written: if
  Control4 switched while the box was silent, its current state is applied
  once at contact if it differs, and the missed sequence is never replayed
  (`syncbox-wirings-research.md` W23, `edge-cases-syncbox.md` I15). The
  baseline above applies to everything else.
- A persisted sink-watch latch and the record of the box's own values (4.9)
  survive a restart [verified: API `26.5_persistence/_4-PersistSetValue.md`:
  a table value is kept with the device; values set before late init are
  queued]. Control4's last word (8.4) does not: it is memory only, nil at
  start.
- A restored project brings back old persisted values; an old seat record
  (5.3) and an old record of the box's own values apply only to a box with
  the same id (AC29).

### 4.8 Cadence: events first, the timer only where none exists

The owner's constraint (AD11): events trigger a read wherever one exists,
and the timer's read is the fallback at the slowest cadence that meets the
rule it serves. The box itself pushes nothing: everything it does by itself
is seen only by a read (`syncbox-api-research.md` §2.12: no client of the
box has an event stream, a long-poll or a webhook, verified in their code;
that the box offers none is [assumed]).

**Reads on an event** (at once; the first two rows exist today, `AFTER_WRITE_MS` excepted; the others are this contract's):

| Event | Read | Source |
|---|---|---|
| The bridge reports the box's entertainment area going active or inactive (the `AREA` hint, C5) | one read at once, at most one per `HINT_GAP_MS` (2 s) | [code: `hue_syncbox/driver.lua:3103-3108`; `syncbox/poller.lua:92`] |
| Any Control4 write to the box: Director's `ON`, `SET_INPUT`, `OFF`, `DISCONNECT_OUTPUT`; Follow Room's plan; programming; Get Ready; Resume Sync Now | one read `AFTER_COMMAND_MS` (1 s) after it, then `ON_MS` (5 s) for `AFTER_WRITE_MS` (30 s, new) | [code: `syncbox/poller.lua:91`] |
| A start from rest | the pre-flight's fresh read (5.2) | |
| The driver's start, a contact | the first read, then keep-awake's confirming read `CONTACT_GAP_MS` later (4.7) | new |
| An `outside` sleep's first read; a read that shows an input moved; a read that shows a sync against an off plan; a read that shows Ready change | one more read `OUTSIDE_SETTLE_MS` (10 s), `INPUT_CONFIRM_MS` (1 s), `PLAN_STOP_CONFIRM_MS` (1 s) or 2 s later (4.4, 8.2, 8.4, 5.4) | new |

The driver's own writes (a wake, a re-seat, a put-back, a plan stop, a
settings write) get the same `AFTER_COMMAND_MS` read and `AFTER_WRITE_MS`
window: that covers the sink watch (4.6), Get Ready and Ready's settled
change (5.4), and Room Off's landing.

**The timer's reads**, each with the rule that needs it and why no event
can replace it:

| Box state | Cadence | Rules it serves | Why no event replaces it |
|---|---|---|---|
| A session, a sync running, the guard armed | 2 s, the guard's (unchanged) | the guard's rungs 4 and 5 (a resync); the input put-back (AQ3, 8.2); the no-picture watchdog (6.2) | a moved input and a dark input leave the area active at the bridge (AF6, AF7), so no bridge event comes; a resync ends the stream and the bridge's event reads the box at once, but the guard's rungs and its confirming window need the reads after it, which no event gives; Control4 sends nothing |
| A session that does not sync or syncs unguarded (Do not sync, music, `Leave it`; a guard HOLDING or SUSPENDED has its own clocks) | 5 s, `ON_MS` (unchanged) | the input put-back (AQ3) | an input change ends no stream (AF7), and on a Do-not-sync source none runs |
| At rest, awake | **60 s, `IDLE_MS` (new)** | keep-awake (4.4), the settings' re-assertion (4.9), R4's put-back (8.2), Ready (5.5), the box's rows and events | none of them has a deadline at rest: every Control4 start reads fresh first (5.2); a sync that starts at rest raises the bridge's area event and a read at once; a sleep, a setting turned on or an input moved at rest acts on nothing until the next start. 60 s still gives Online's five-minute rule (`OFFLINE_AFTER_MS`, #428 D1) four reads or more, and the rows show a change made outside Control4 at rest within a minute |
| Asleep while keep-awake cannot act (a gate, the back-off, a hold of R5) | 60 s at rest; 30 s, `POWERSAVE_MS`, during a session (unchanged) | the gate's end (4.5), the hold's end | a gate's end (a firmware action, overheating) and a person's wake are reported by no event; at rest the next start wakes the box anyway (5.2) |
| Failing | 60 s after three failures (unchanged) | Online | — |

The guard's 1 s while hurried (#586) and the re-seat's 1 s for at most
`RESEAT_WAIT_MS` (15 s, 7.4) are transitions, unchanged.

`p:set_idle(flag)`: the driver sets it true while no session runs (in line
and behind a receiver: no route and no Listen session, 8.2; second output:
the followed room off, or no room followed), the box is not syncing, the
guard is IDLE and no re-seat runs; the poller ignores it while hurried,
failing, or inside `AFTER_WRITE_MS` of any write. Whether the box is awake
or asleep does not change the cadence at rest.

**Cost.** At rest 60 requests an hour (before #602 a box resting in power
save cost 120, at 30 s; the first revision of this contract proposed 360 at
10 s); a session costs what it costs today. No request limit is published
(`syncbox-api-research.md` §2.13); the box serves one request at a time, and
the only failures on record came with three clients and a 1 s poll (AF11).

### 4.9 The box's own settings

**The box's own automations are kept off: AUTOMATIC, no click (AQ1, AQ5).**
The module is `syncbox/own.lua` (agent E, 16.1). The keys, each only where
the box has it:

| Key | Scope and models (SB62) | What it does while on | Off | Key and meaning |
|---|---|---|---|---|
| `inactivePowersave` | box; every model | power save after that many idle minutes (SB77) | 0 (SB61: 0 is off) | [verified: S1 `models/behavior.py:72-73`] |
| `cecPowersave` | box; every model | power save on the TV's CEC standby (SB75) | 0 | [verified: S1 `models/behavior.py:74-75`] |
| `usbPowersave` | box; HSB1 and HSB2 | power save when the TV's USB supply drops (SB76) | 0 | [verified: S1 `models/behavior.py:76-77`] |
| `hpdInputSwitch` | box; HSB1 and HSB2 | switches to any source plugged in or powered on (SB71) | 0 | [verified: S1 `models/behavior.py:78-79`] |
| `inputN.cecInputSwitch` | per input; every model | switches to an input whose source sends CEC Active Source (SB70) | 0 | [verified: S1 `models/behavior.py:37-38`] |
| `inputN.hpdInputPortSwitch` | per input; API level 10 and later | the hot-plug switch per input (SB71) | 0 | [verified: S1 `models/behavior.py:43-44`] |
| `inputN.linkAutoSync` | per input; every model (`input1` only on HSB3) | starts syncing when that input and the output link (SB73) | 0 | [verified: S1 `models/behavior.py:39-40`] |

The house box (HSB2, API level 14) has all seven, per input on four inputs
[assumed until AM1 reads it]. HSB1 has the same seven (its `hdrMode` and
`forceDoviNative` are picture settings and never written); HSB3 lacks
`usbPowersave` and `hpdInputSwitch` and has `input1` only (SB62). The
driver never relies on that list: it sends only keys the last read showed.

**What is verified and what is assumed for these writes.**

- The keys, their scopes and their models are shown by S1 (SB62's
  sources). On hardware none has been written by this project: the house
  conformance run left SB60 to SB63 "not checked"
  (`build/conformance/report.md`, kept on the VM). AM24 and AM25 write each
  one and read it back.
- Flags travel as 0 or 1 (SB60 [verified: S1 release 0.1.7,
  `models/behavior.py:9-23`]); `true` or `false` is refused [assumed, SB60].
- A per-input object in `PUT /behavior` (`{"input1": {"linkAutoSync": 0}}`)
  changes only the keys it names [assumed: SB60 shows that writes take
  `inputN` objects, not whether a partial one is merged; AM25]. The offers
  already send this shape [code: `syncbox/offers.lua:412-417`]; a `PUT` to
  `/behavior/input1` is refused (SB60). If AM25 shows a partial object is
  not merged, the write sends each input's whole object as the last read
  showed it, with the keys of the table at 0 (`own.WHOLE_INPUT`, a constant
  agent E builds both ways behind, 17.2).
- A key the box lacks refuses the whole PUT with 13 and changes nothing
  [assumed: SB62, SB18, SB20], hence only the keys read are sent.
- A settings write acts at the next event, not at once (SB63 [assumed]), so
  it switches no input, starts no sync and wakes nothing: it is invisible.
- The values survive a restart of the box (SB120's "the state kept"
  [assumed]; AM13) and a firmware update (SB121, accepted without a house
  check). Where they do not, the re-assertion below puts them back.

**When it writes.**

1. **First write.** At the first good reads once the box is learned: after
   Register, and for an existing install the first reads after the update;
   after the identity check and two good reads at least `CONTACT_GAP_MS`
   (10 s) apart (4.7). One `PUT /behavior` with every key of the table that
   the read shows not 0, set to 0. Nothing on, nothing sent.
2. **Re-assertion** for the box's whole deployment: at any later good read
   that shows one of them not 0 (the Hue Sync app, a firmware update, a
   factory reset and a new registration), the same PUT with those keys. A
   read with no `behavior`, or a value the driver does not know, writes
   nothing (AR3). The first reads after a driver start are the first write's
   reads, not a re-assertion (4.7).
3. **Gates:** paired, identity trusted, online, the registration not
   refused; no firmware action and none in the last `FIRMWARE_SETTLE_MS`
   (gate 5 of 4.5); no Control4 write waiting in the queue (`q:target()`
   empty), so Control4 wins (AR7); one `PUT /behavior` of ours out at a time
   (the wiring offer's included); none while a take-over asks or waits (the
   box serves one request at a time, ST2). A settings PUT already out delays
   a Control4 write that arrives then by at most its own request.
4. **Refusals:** a 13 means a key the box lacks after all: one PUT per key,
   once, finds it; that key is remembered per box id and firmware build and
   not sent again on that build, and the others go. A 15 is logged and
   tried again at the next read under the back-off. No answer: the next read
   tells, and the write counts toward the key's `SETTING_FIGHT_MAX` like a
   key that came back on, so a box that never answers a settings PUT meets
   the back-off.
5. **Back-off** (AR8): a key written again more than `SETTING_FIGHT_MAX` (3)
   times in a rolling hour is then written at most once per
   `SETTING_BACKOFF_MS` (1 hour) until an hour passes with fewer; it is never
   left on for good. Attention names the key and the likely cause.
6. **The one exception, W2 (N4).** On a receiver's second output with
   Follow Room None, Control4 plans nothing for the box and its own
   auto-sync is the only thing that starts it (`syncbox-wirings-research.md`
   W2), so `own.lua` does not write `linkAutoSync` there; the power-save
   triggers and the input switching are kept off as everywhere. When a room
   is followed, `linkAutoSync` goes to 0 at the next read; when Follow Room
   is set back to None (the dealer's click on the property), one PUT puts
   the recorded `linkAutoSync` values back, the keys that differ from the
   last read only. In line and behind a receiver Director's routing carries
   the plan, so there is no exception there.

**The record of the box's own values.**

- Before the first PUT for a box id, the values the read shows for every key
  of the table are recorded, persisted plain under `syncbox_box_own`, keyed
  by the box id, as the offers keep theirs [verified: API
  `26.5_persistence/_4-PersistSetValue.md`]. The record is written once per
  box id and never replaced while it exists: a re-assertion, a firmware
  reset or a factory reset of the same box leaves it as first written.
- **Migration** (a beta house that clicked "Let Control4 choose inputs"): at
  load, that record (`syncbox_input_offer`) for the same box id holds the
  values from before the click and takes precedence over what the box reads
  now (Control4's own 0); logged once, then that record goes.
- **Put back**, each time exactly the recorded keys the box still has and
  that differ from its last read:
  - **Forget Pairing**: before the registration is deleted, one PUT with the
    recorded values and a read that shows them; Last Action names what went
    back; then the registration is deleted as today. If the PUT fails,
    Forget Pairing still deletes the registration and Last Action names the
    settings left off (the Hue Sync app can turn them on).
  - **The device deleted in Composer**: the same PUT once from
    `OnDriverRemovedFromProject`, unconfirmed, and not cancelled by
    `OnDriverDestroyed` [verified: API
    `22_miscellaneous/_26-OnDriverRemovedFromProject.md`: called when a
    driver is removed or deleted from a project, for final commands to a
    device, from 2.1.0]. Whether the request leaves the controller before
    the driver is unloaded is [assumed: unknown]; AM27 checks it against the
    fake box. The manual says: Forget Pairing first, then delete the device.
  - **Not at Update Driver**: the box stays deployed [assumed: an in-place
    update does not call `OnDriverRemovedFromProject`; AM18 reads the log].
- **The blind send at a delete.** The client keeps one request in flight
  and starts the next from the last one's end [code: `syncbox/client.lua`
  header, "The queue"], and `OnDriverDestroyed` calls `client:cancel_all()`
  [code: `hue_syncbox/driver.lua:3479-3501`]; at rest a read is out every
  60 s, and some reads are slow (AF11). So the PUT of
  `OnDriverRemovedFromProject` is a **final** request: it cancels the
  request in flight and those waiting and starts at once, and `cancel_all`
  spares it (agent E's `client:put(..., { final = true })`, 16.2). AM27
  runs once with a read in flight at the delete.
- **No Restore choice.** A Restore while the box stays in Control4 would be
  undone at the next read (AD6). "Let Control4 choose inputs" and "Restore
  the box's input switching" leave Sync Box Settings (contracts C1.5
  amended); the Input Switching row (C1.4) reads `Kept off by Control4` and
  names any key the box refused.

**What stays offered, read only or never written:**

| Setting | Treatment |
|---|---|
| `arcBypassMode`, `soloMode` | the existing wiring offer, a click: they describe the cables, not an automation |
| `device.update` (auto-update and its UTC hour), the version available, `lastCheckedUpdate` | read and shown on the Firmware row (`3.6.0 (API level 14); updates at 03:00`, local time; `; update 3.7.0 waiting`) [assumed: the field names of `syncbox-api-research.md` §2.5; agent D checks them against the fixtures] |
| `overheating`, `undervolt`, `wifiState` | read and reported (B25) |
| `ledMode`, `device.action`, `device.update`, `bluetooth`, the bridge link, `/ir`, `/presets`, `hdrMode`, `forceDoviNative`, `hpdOutputEnableMs` | never written (SB111; `edge-cases-syncbox.md` §7 for these). An awake box's LED at night is the Hue Sync app's setting; the manual says so |

What the box does by itself with no setting for it (passing a source's CEC
on to the TV [assumed], its button) cannot be turned off through its API:
SB70 to SB77 name the only settings. The input put-back (8.2) and the plan
stop (8.4) undo what such acts change during a session or against an off
plan (AR12).

### 4.10 What the owner sees

| Where | Text |
|---|---|
| Status, waking | `Waking the box from power save` |
| Status, held | `Power save (waking it could turn the TV on); wakes at the next start` (the sink watch and a `cec_usb` sleep, R5); `Power save (the room watches a source that skips the box); wakes at Room Off or a start through the box` (the bypass hold, R5) |
| Status, a gate | `Power save (firmware update)`, `Power save (overheating)` |
| Status, backed off | `Power save (it keeps going to sleep); next wake in 8 min` |
| Last Action, one wake | `Woke the sync box from power save (its idle power save was on again; turned it off)`; `... (it slept while the controller restarted)`; `... (it was turned off outside Control4)` |
| Last Action, repeated | one line per hour per class: `Woke the sync box from power save 3 times in the last hour (turned off outside Control4)` |
| Last Action, the first settings write | `Turned off Living Room Sync Box's own automations so Control4 decides: idle power save (20 min), CEC power save, USB power save, auto-sync on HDMI 1 and 2, CEC switching on HDMI 1 (#602)` |
| Last Action, a setting back on | once an hour per key: `Turned Living Room Sync Box's auto-sync on HDMI 1 off again (it was turned on outside Control4)` |
| Last Action, Forget Pairing | `Forgot Living Room Sync Box: put back its own settings (idle power save 20 min, auto-sync on HDMI 1); its registration on the box is removed` |
| Attention, a setting fight | `Something keeps turning Living Room Sync Box's auto-sync on HDMI 1 back on (3 times in the last hour; the Hue Sync app or another controller): the driver turns it off once an hour` |
| Attention, a refused key | `Living Room Sync Box refuses to turn off its CEC power save (code 13): it may sleep when the TV turns off` |
| Attention, back-off | `Living Room Sync Box keeps going to power save (6 times in the last hour; turned off outside Control4): the driver wakes it every 10 minutes` |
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
| **SR1** | asleep on another input: `{"hdmiSource": B}` alone, a read that shows B while still asleep, then the wake (keep-awake) or the start with the wake (pre-flight). The box then wakes on B, the case measured to work (1.2) | needs AM3: does a selection in power save stick without waking the box (SB39's unverified half), and does the wake then link? | everywhere, if AM3 holds; at rest only where 8.2's rest rule puts the input back (a receiver's second output, R4) |
| **SR2** | after a wake on another input at rest, with Control4's input known: away 3 s, then B; the record ends only at a later picture on B | needs AM4 (H-a or H-b) and AM6 (does it hold when the signal arrives later?) | at rest on a second output only (R4), if AM4 and AM6 hold; the away input under 7.3's rules |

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
| Command Get Ready | wakes the box (4.3, with SR1 where it applies) and puts it on Control4's input where the wiring names one (8.1); starts no sync. A Control4 start-type intent: it wakes through the back-off and any hold of R5, and resets the back-off (4.6); its input is a Control4 selection (8.2). Last Action `Getting the sync box ready on HDMI 1` |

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
| A sync Control4 did not start (the Hue app, the box's auto-sync, in line after a Director restart) | while Control4's plan says off or Do not sync and its last word is not a start, it is stopped (8.4); otherwise dark is reported, with no automatic re-seat (7.2) | |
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
  an input change [assumed]. AQ3's "whatever the other input holds" is about
  putting Control4's input back (8.2); the away step instead selects a
  picture Control4 did not route, so its rules stay as they were.
- **FORBIDDEN:** an input with a Composer connection: selecting it would
  select another Control4 device's picture, which Control4 advises drivers
  against [verified: PP
  `116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`].
- With no automatic away input (every input used, HSB3): report only, and
  the offered click where a plugged unbound input exists. The power-save
  and wake cure (AF8, n=1) is not used: the driver never sends power save
  (AR1). It is the one candidate "reason that solves a problem" for a sleep
  path, put to the owner only if AM23 shows it holds (3.4, 15).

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

The execution writes of this contract carry four tag kinds, `keep_awake`
(4.3), `reseat` (7.4), `input_fix` (8.2) and `plan_stop` (8.4). The
settings write of 4.9 is a `PUT /behavior` through the client, as the
offers' are, and touches none of these hooks. For each hook:

| Hook | What it does with the four kinds |
|---|---|
| The guard's `written` and `landed` | ignored, as guard writes are [code: `syncbox/guard.lua:159-161, 766, 773`] |
| The guard's `origin_of` | a new origin `driver`, never `av` [code: `syncbox/guard.lua:165`] |
| `tko.set`'s cancel of a take-over in progress | does not apply; and none of the four is sent while a take-over asks or waits [code: `driver.lua:1614-1617` cancels for any write today] |
| `tko.set`'s `st.own_start` bookkeeping, and Control4's last word kept beside it (8.4) | both untouched (a re-seat names `hdmiSource`, which would clear `own_start` today) [code: `driver.lua:1624-1628`] |
| `per.fill` | not filled (it fills follow's string tags only) |
| `av:confirm` and `INPUT_OUTPUT_CHANGED` | none: Director's route is not touched; an input fix restores the input Director already believes |
| Programming | during a re-seat `HDMI_INPUT` is held at B by the seat module's view, so HDMI Input Changed (event 6) does not fire twice and no notification goes; keep-awake's wake fires Powered On honestly; an input fix fires event 6 for both real moves; a plan stop fires the sync events as any stop does |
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
- **The box's own input switching** during the 3 s: the driver keeps it off
  (4.9), so neither a hot-plug event (SB71) nor a CEC Active Source (SB70)
  moves the box then; if a setting came back on and one does, the back write
  undoes it. That residue is accepted and logged.
- **The input put-back** (8.2) never acts on the re-seat's own away step:
  `seat:window()` marks it as Control4's.
- **The bridge.** The area stays active through a re-seat (7.1), so no
  put-back is armed; `KEEP_CAP_S` (25 s) covers 3 s plus 15 s if a model
  drops sync on an input change [assumed not, SB39].
- **Periods and holds.** Sync stays on through a re-seat, so no boundary is
  re-applied and no hand-set hold is released.

## 8. The wired input

### 8.1 Control4's input, per wiring

A later Control4 selection (programming's Select HDMI Input, Get Ready)
takes over from these as the put-back's target, during a session and at
rest (8.2).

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
known, nothing is switched, and Status gives the hint `connect the
receiver's second output to HDMI n in Composer`. AQ3's "no questions" does
not widen this: it says when to put Control4's input back, not where a
target may come from.

Two gaps behind a receiver are fixed with this contract: a room's source
change queues only the mode [code: `syncbox/av.lua:748-773`], and
`resume_now` does not re-select the input there [code:
`syncbox/av.lua:830-837`]; both name Control4's input when the box is on
another.

### 8.2 Input correction (AQ3, decided)

**A session** is Control4 watching or listening through the box, whatever
the sync plan is (a sync mode, Do not sync, music):

- in line and behind a receiver, a route through the box (Director's
  `SET_INPUT` or `ON` for it, until `OFF` or a source that leaves the box);
- behind a receiver, also the room listening while Listen behind the
  receiver syncs (`av.LISTEN_BEHIND_RECEIVER` "sync", #536): that music sync
  starts at Director's `OFF` or at the source leaving the box, and goes on
  after them [code: `syncbox/av.lua:574-580, 598-603, 755-761`]; its plan is
  sync (music) and its target the input Composer connects to the receiver
  (5.5);
- on a receiver's second output, the followed room on.

**The target** is the input Control4 last selected: a Director `SET_INPUT`,
a start's `hdmiSource`, programming's Select HDMI Input, Get Ready, the seat
module's back write; else Control4's input of 8.1. During a session a
selection holds until the route changes; at rest (R4) a selection by
programming or Get Ready holds until the next Room On or Room Off, then the
Composer connection's input again. A Control4 selection is never a move to
undo.

**The baseline** (N7). At driver start and at contact after a silence, what
4.7's two contact reads show is a baseline: a box already on another input
then is reported, not put back (W15's baseline, C14; W23 and I15 apply what
Control4 changed while the box was silent). The put-back acts on a move seen
after the baseline; Control4's next selection or start names the target
anyway (5.2).

| Case | Class |
|---|---|
| During a session the box reads another input than the target, after the baseline, and no Control4 input write is queued, in flight or inside the seat module's window (7.6): its button (AF7), the Hue Sync app, another client, a box switching by itself because a setting came back on | **AUTOMATIC** in every wiring, whatever the other input holds (unplugged, plugged, linked, a Composer connection), at the first read that shows the move confirmed by one more read at least `INPUT_CONFIRM_MS` (1 s) later (the poller hurried once; AR3). **The box still syncs, or the plan does not sync:** `{"hdmiSource": target}` alone (SB39: it selects the input [verified: S1 `models/execution.py:51-52`] and keeps the mode [verified: house #598, AF7 and the re-seats of 1.2]), tag `input_fix`; then `guard:adopt("input_fix")` when the plan says sync (`g:adopt` accepts only a box that syncs [code: `syncbox/guard.lua:1608`]). **The plan says sync and the confirming read shows `syncing` false** (the move ended the sync: SB74, a move to an unplugged input, a model that drops sync on an input change; with `linkAutoSync` off nothing restarts it): the put-back is the route's own start, `resume` (av's or follow's `resume_now`, 8.1's gap behind a receiver fixed), which names the target and the plan's mode and arms the guard on landing. The seat module's at-risk test (5.3) applies to either like any switch to B |
| **A fight loop** (engineering, AR8): the box moved again within `FIGHT_WINDOW_MS` (60 s) of a put-back, `FIGHT_MAX` (3) times in a row; a put-back the box refuses, or one that does not land (the box asleep, SB39), counts as one move | the put-backs stop, in a session or at rest, until Control4 selects an input or starts the box again, and Attention says what is happening; no hourly cap otherwise. A target the box refuses outright (a 15 for an input the model lacks, SB40: an HSB3 with a Composer connection on its input 2) is reported with the hint of 8.1 and not tried again on that model until the target changes |
| No target known (in line after a Director restart, until Director routes again: W23, C14) | report only: there is no Control4 input to restore |
| Outside a session (R4, the coordinator's reading): on a receiver's second output with a room followed | the same put-back to the target at rest (Control4's last selection since the last Room On or Off, else the Composer connection's input): the TV is fed by the receiver's main output, so it is invisible there [assumed: AM10], and it keeps the box rested (4.1) for the next start and for Ready (5.5); the same fight bound |
| Outside a session (R4): in line and behind a receiver | nothing: in line there is no target at rest, and behind a receiver a switch with the room off could reach the TV [assumed, AR9]; the next start names Control4's input (5.2), and Get Ready does it on Control4's request |
| Second output with Follow Room None (W2) | report only: Control4 expresses no plan, so there is no session |
| HSB3 (one input) | nothing can move |

Last Action for a put-back: `The box was moved to HDMI 2 outside Control4;
put it back on HDMI 1, where Control4 routes Apple TV`; when the move ended
the sync, `...; put it back on HDMI 1 and started syncing again`. The
guard's own `input_changed` line is not written for a move the seat module
puts back (one line for the pair). At the fight bound, Attention: `Something
keeps moving Living Room Sync Box off HDMI 1 (3 times in a minute): the
driver stopped switching it back until Control4 next selects a source`. A
refused target, Attention: `Living Room Sync Box refuses HDMI 2: connect
the receiver's second output to an input it has in Composer`.

The measured case fits the first row: the button moved the box from 1 to 2
during a sync, and the switch back linked at once [house #598 22:04:43,
22:09:25]. The time to undo a move follows the cadence (4.8): about 2 to 3 s
while a sync runs under the guard (2 s reads and the 1 s confirming read),
about 5 to 6 s in a session that does not sync or syncs unguarded (5 s
reads), and up to a minute at rest on a second output (60 s reads).

The owner's answer overrides a person: a person who picks another input
with the box's button or the Hue Sync app during a film sees it undone.
That is the decision ("change it back no questions"); the manual says so,
and points to Control4 for choosing a source.

### 8.3 What "Control4 is the source of truth" means here

Control4 decides which picture the box carries: its route, or Follow Room's
plan and the Composer connection. Every box-side input change goes to the
driver's own Status, variable and event; Director itself cannot be corrected,
because it ignores unsolicited notifications and does not run pathing in
reverse [verified: PP
`116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`].
So the box is made to match Director, never the other way: during a session
the driver puts Control4's input back by itself, whatever the other input
holds (AQ3). The same PP file advises drivers against selecting other
devices, and asks that a selection a driver does make be dealer-selectable;
the put-back selects no device Director did not route, it restores
Director's own route on this driver's own box, so it gets no dealer
property (the owner's "no questions"). The re-seat's away step, which does
select a picture Director did not route, keeps its narrower rules (7.3).

### 8.4 A sync Control4 did not start (AQ5, decided and confirmed; R3)

The driver turns the box's auto-sync off (4.9), so this is the backstop for
a setting that came back on, a box that ignores it, or another client.

**Control4's last word for the box**, kept by the driver in `tko.set`
beside `st.own_start` [code: `hue_syncbox/driver.lua:1614-1631`] but not
cleared by an input write, memory only and nil at driver start:

- `start` after any Control4 write that starts a sync (`syncActive` true,
  or a sync `mode`: SB31, SB32; the driver's `starts_sync` and `stops_sync`
  already tell them apart [code: `hue_syncbox/driver.lua:1575, 1600`]): av's
  and follow's starts, programming's Start Sync, Toggle Sync (the Hue Sync
  UI button), Set Sync Mode and Apply Sync Settings when they start one
  [code: `syncbox/programming.lua:1063-1083`], Resume Sync Now, a take-over,
  the put-back's `resume` (8.2). The guard's own resume passes none of
  `tko.set`'s hooks and needs none: it resumes a Control4 start, whose word
  is already `start`;
- `stop` after a Control4 write that stops it (`syncActive` false: Stop
  Sync, Room Off, a source that leaves the box), and after a Control4 route
  change to a source whose plan does not sync;
- untouched by an input-only write and by the four driver tags (7.5).

The guard's intent is no test here: it is released at the next read when
Control4 starts a sync while the plan reads off [code: `syncbox/guard.lua:984-992`,
`_check_wanted`], and under When Sync Ends By Itself = `Leave it` it holds
none [code: `syncbox/guard.lua:776, 840, 920`]. **A Control4 start is never
stopped by the driver** (AR7).

**The plan** is Control4's, positively known:

- in line, `off` after Director's `OFF` until its next `ON` or `SET_INPUT`,
  `no_sync` while the route's source is Do not sync;
- behind a receiver, from the room's state as `av:wanted()` reads it
  [code: `syncbox/av.lua:781-813`], never from Director's `OFF` alone: a
  room that listens while Listen behind the receiver syncs is `sync`
  (music, 8.2), a room off is `off`, a source through the box that is Do
  not sync is `no_sync`;
- on a second output, `off` while the followed room is off, `no_sync` while
  Follow Room's plan is Do not sync;
- otherwise `unknown` (after a restart before Director routes, W23; Follow
  Room None, W2).

| Case | What the driver does | Class |
|---|---|---|
| A sync seen after the baseline (4.7, N7) while Control4's last word is not `start` and the plan is `off` or `no_sync` | `{"syncActive": false}` alone, tag `plan_stop` (SB33: a box that syncs goes to passthrough [verified: S3 `channel-types.xml:154`]; the same write the driver already sends at Room Off, 3.1), after two reads at least `PLAN_STOP_CONFIRM_MS` (1 s) apart that both show it syncing; **once per link**: a sync that starts again on the same link (the selected input never left `linked` since the stop) is left running and reported, because something other than the link started it again, likely a person (R3) | AUTOMATIC (AQ5, confirmed) |
| The same with the plan `unknown` | reported only: nothing says Control4 wants it off (AR3) | none |
| A sync already running at the baseline (driver start, contact) | reported only (N7); a later stop and start is the first row | none |
| Control4's last word is `start` (programming's Start Sync with the room off, Toggle Sync after `OFF` in line, any start under `Leave it`) | nothing: Control4 started it | none |
| A sync while the plan says sync on that source (the Hue app's start; under W2 the plan is `unknown`, the second row) | the Resume Guard's rules: adopted (S11, S17) | as today |
| A sync on another input than Control4's during a session | 8.2 puts the input back; the plan then decides as above | AUTOMATIC |

Most such starts are seen at once: a sync that starts streams to the
bridge, whose area event reads the box (4.8); the timer's read covers a box
the bridge driver does not hear.

Last Action: `Stopped a sync Control4 did not ask for (Living Room is off;
it started by itself on HDMI 2)`; for a Do-not-sync source, `Stopped a sync
Control4 did not ask for (Apple TV is set to Do not sync; it started by
itself on HDMI 1)`; when another registration's `lastUsed` moved just before
[assumed: SB88, AM12], `(started by another app)` in place of `(it started
by itself ...)`. Left running on the same link: Attention `Living Room Sync
Box was started again outside Control4 while Living Room is off; left
running`.

The stop releases the stream, so the bridge's put-back runs (section 10).
Whether a sync the box starts by itself happens at all with `linkAutoSync`
written 0 is AM22.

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

**With the box's auto-sync off.** With `linkAutoSync` kept off (4.9), the
box no longer starts a sync again by itself after a resync (AF9 was the
house's auto-sync); the guard's own resume, one write after evidence of an
HDMI change, brings it back. Three consequences, each decided here:

- **The budget.** Today a resync the box heals itself is counted `healed`,
  not a try [code: `syncbox/guard.lua:1039-1057`]; now every resync becomes
  a guard try, and `BUDGET_TRIES` (6 in `BUDGET_WINDOW_MS`, 600 s) [code:
  `syncbox/guard.lua:100-101, 1428-1431`] would release `budget` (Sync
  Resume Given Up) on a source that changes format often: frame-rate
  matching, HDR switching, zapping between 1080i and 720p. So a resume that
  is **confirmed** (the sync held through its confirming window,
  `CONFIRM_MS`) is taken off the budget's list; one that does not land, or
  ends with evidence inside `CONFIRM_MS` (row R15 of the resync design: a
  failed try), stays on it. A storm still doubles the stable window, and
  seven failed tries in ten minutes still release `budget` (K5 for
  failures). This amends R8 and K5 of the resync design (2.6).
- **`Leave it`** (When Sync Ends By Itself): no guard, as before, and now
  nothing heals a resync either, so a resync ends the sync until Control4
  starts it again (N5). The property's help text says so: `Leave it: a sync
  that ends by itself, an HDMI resync included, stays off`. This amends K21
  (2.6).
- **In line after a Director restart or an Update Driver mid-film**: the
  guard does not adopt in line [code: `syncbox/guard.lua:976`, `~=
  "in_line"`], because Director's plan is unknown until it routes again
  (W23); so a resync of that sync ends it until the next Control4 start (a
  source change, Room On) (N6).

The guard's specs gain "a resync with auto-sync off is resumed by the
guard", "seven resyncs in ten minutes, each resumed and confirmed, are all
resumed", "seven failed tries in ten minutes release `budget`" and "under
`Leave it` a resync ends the sync" (agent D).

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
  the recorder]. That was O11 working as written against a Hue automation.
  Under the owner's answer to AQ4 the last word wins (PB1; Hue automations
  included, confirmed 2026-12-04): the sunset
  scene would have stood, and the capture no longer decides what the lamp
  gets, so the chain cannot form.
- **Also found:** `keep_lamps` keeps a state for every lamp of the area,
  and the restore puts back every lamp that is not streaming now, so a lamp
  of the area that never streamed (unreachable, say) loses a command it
  really obeyed during the stream.

### 10.2 The rules

Terms: a lamp is **held** from the first of its area's active status or its
own streaming report until its put-back is queued or dropped. Its **last
word** is the bridge's REST view of it (on, brightness, colour; a
gradient's points and an effect, PB3) as the lights module models it, under
any Control4 PUT for it still queued or waiting for its echo. Its **capture** is `pre[rid]` with a `source` and a `streamed` flag
added; under the owner's AQ4 answer it no longer decides what the lamp gets.

| # | Rule | Status |
|---|---|---|
| PB1 | **The last word is the bridge's own view** (AQ4, decided): while a lamp streams, a PUT to it answers 200 and changes only the bridge's REST view (AF10), and the stream itself never changes that view (10.1). So the view holds whatever was asked of the lamp during the sync, from any source, field by field as the bridge keeps it (a brightness-only command keeps the colour); when nothing was asked, it still holds the state from before the sync. The put-back's body is the lamp's last word at the restore; a Control4 PUT for it queued, in flight, or sent less than `PUT_SETTLE_S` (3 s) ago without its echo yet [assumed: the echo comes within 3 s; AM16] wins over the model. **How the module learns the view** (N1): the lights model is fed by the event stream and by fetches only, and whether an event follows a change to a streaming lamp's view is [assumed: the event stream reports a streaming lamp's view changes; D21, L6 and `entertainment-areas-research.md` 5.2 say Hue reports nothing for a streamed lamp, which was said of the stream's frames; AM26 records it]. If AM26 shows no such event, the restore first reads the view with one GET of the light collection (the request `lights:fetch_all` makes [code: `bridge/lights.lua:144, 719`]) and sends what it reads, with a Control4 PUT still queued or in flight on top; `PUT_SETTLE_S` is then not needed, since a PUT answered before the GET is in what it reads (`entertainment.RESTORE_FETCH`, a constant agent F builds both ways behind, as PB12-F) | AF10 for one light PUT (n=1); a zone's group command, a scene recall and a Hue automation [assumed alike: AM26]; the events [assumed: AM26] |
| PB2 | **The capture**, kept for each held period and never replaced: (a) `before`, the REST view while the lamp still reads normal at the start of its held period (the area's status precedes the lamp's mode by about 1.0 s, AF10); after an event-stream outage, `lamp_mode`'s `before`; (c) `first_sight`, the REST view when the lamp already streams at its first report, logged as such. It serves Last Action (`their state from before the sync` or `what was asked during the sync`) and PB4 only. The first draft's (b) `put_back` read is now PB1's in-flight rule | AF10 |
| PB3 | **Always send, only to lamps that streamed**: at the restore, every lamp of the area that reported streaming in its held period (or was held by a keep), does not stream now, and is held by no other active or kept area, gets one PUT of its last word (`entertainment.body` as today: a bare off, or on with brightness and colour in one body). **A gradient or an effect** (N2): a body of one colour flattens a gradient lamp's points [assumed: a single `color.xy` sets every point] and ends an effect, and the house lamp is a gradient lightstrip (1.1). So for a lamp whose view reports gradient points or an active effect, the body also carries them, as the view holds them, while the view's colour still equals its capture's (nothing was asked of its colour during the sync); a colour asked during the sync wins alone. The normalised light gains both fields, which `hue_model.lua` does not read today [code: `bridge/hue_model.lua` header, "Shapes consumed"; `bridge/entertainment.lua:167`, `PRE_FIELDS`] [assumed: the CLIP v2 shapes of a light's `gradient` points and its effect; agent F checks them against a GET of the house strip recorded with AM26]. A lamp that never streamed gets nothing. `differs`, its margins and its specs go | the lamp keeps the last frame (AF10); **before code, AM14**, which now decides every put-back, since its body always equals the bridge's view: does the bridge pass on a PUT equal to its REST view? It runs twice, with the view on and with the view off (a Control4 off sent during the stream, then the stop: the lamp that was off before the film, or Goodnight). If the bridge drops a PUT equal to its view, PB3's fallback for an on word: one PUT one brightness step (0.4 %) away, then the exact state 100 ms later; for an off word, the first off body AM14 shows reaching a lamp still showing the TV's last frame, tried in this order: a bare off, an off with `dynamics.duration`, then the step-away on and the off 100 ms later (a departure from BP's "no turn-on just to set a colour", 12, only if the first two fail) |
| PB3b | **The wait**: `RESTORE_AFTER_S` (3 s) after the last lamp's normal report when a bound box names the area; `RESTORE_UNBOUND_S` (12 s) otherwise ("another app"), because nothing keeps those streams through a resync and PB3 would otherwise light the room for the rest of every pause. A stream that returns cancels the restore, as today | box resyncs pause 6 to 11 s (AF9); other streamers [assumed alike] |
| PB4 | **A streamed lamp with no model at the restore** (the lights module never read it) is sent its capture, logged; with neither, nothing | departure, 12 |
| PB5 | **As Hue decides**: no PUT, the capture dropped at the stop, as today; the log and the property's help say the lamps may keep the TV's last colours. A Control4 command to a streaming lamp is refused as today (D21), since no put-back would ever apply it; Hue-side changes still reach the bridge's view, and the device as PB6b says. Hue's "light state after streaming" is never written (H19) | departure, 12; AM15 reads the house area's `end_state` |
| PB6 | **What is asked during the stream wins** (AQ4; reverses O11 where the two differ): a Control4 light command (PB12), a zone light's group command, a Hue Scene recall, the Hue app, a Hue switch or a Hue automation (confirmed 2026-12-04, #606); each lands in the bridge's view, and the last of them, field by field, is what the lamp gets at the end | AF10 for a light PUT; [assumed: a scene recall, a group command and a Hue automation change a streaming lamp's view as a light PUT does; AM26] |
| PB6b | **What the device shows while held**: the bridge's view as Hue reports it, with no kept state put over it: the state the lamp will take when the sync ends. Status `Syncing with the TV (<stream_label>)`; a Control4 command's Last Action `Kept for after the sync: the lamp follows the TV while it syncs (<stream_label>)`. The put-back's echo then changes nothing the device shows, so the light's events fire when the word is given, not when the lamp takes it [code: the refusal answer of `hue_bridge/driver.lua:1838-1841, 1883-1885` stays only for PB5]. **If no event reports a streaming lamp's view** (PB1, N1): the device shows a Control4 command from its own target (the light driver takes a command as done after its ramp when no echo comes, `entertainment-areas-research.md` 5.2), and a Hue-side change only when the restore's GET or the put-back reports it, at the sync's end | [assumed: the event, AM26]; the device shows the last word at once, the lamp at the end: departure, 12; without the event, a further departure (12) |
| PB7 | **The keep window** (#586) unchanged: no restore while the area is kept; the cap arms it; then PB3 always sends. A deliberate stop taken for a resync costs at most `KEEP_CAP_S` + `RESTORE_AFTER_S` (28 s) of the TV's last frame (24.2 s measured, 21:53); telling the two apart is the guard's job (section 9) | |
| PB8 | **Several areas sharing a lamp**: one held period across areas, the capture from the first area's start; put back once, when the last area holding it stops, with its last word then; equal bodies merge in the light queue (latest wins) | [assumed: one stream per bridge at a time] |
| PB9 | **A lamp not imported into Control4**: as any lamp; no device hears it; Last Action counts it | AF10 (the house lamp was not imported) |
| PB10 | **A driver reload mid-sync**: a lamp that streams at the first fetch is held and put back with its last word at its stop, which is exact under AQ4 (the bridge kept its view through the reload); a lamp that reads normal at the first fetch is never put back (the module did not see its stop). Gap: a reload inside the keep window or the wait leaves the lamp in the TV's last frame. Nothing is persisted | departure for the gap only, 12 |
| PB11 | **As the sync ends** (the Goodnight race, Room Off and lights-off together): a Control4 command then is sent like any other (PB12); if it reached a lamp that still streamed, it is in the view and the put-back carries it; if the lamp already read normal, it reached the lamp itself and PB13 applies. A Hue Scene recall in that window is no exception. The first draft's `LATE_COMMAND_S` merge window goes | AM17 checks the race on the house |
| PB12 | **Control4 commands to a streaming lamp are sent** while After A Sync Ends is `Put the lights back`: the light driver's refusal (`send_light` while syncing [code: `hue_light/driver.lua:366-368, 397-415`]), for a Hue Light and for a zone or room light whose lamps all stream (a zone light reads `streaming` "true" then [code: `bridge/zone_lights.lua:514-523`]; stage 1 §5.1, D21), and the bridge driver's (`hue_bridge/driver.lua:1838-1841, 1883-1885`) step aside, and `HUE_SET` and `HUE_DIM` go out for a held lamp as for any lamp. A zone light with only some lamps streaming already sends (stage 1 §5.1), and a Hue Scene recall is sent as today (stage 1 §5.2, "Recall is unchanged"). **Relative dims and ramps** wait for AM26 (e) and (f): until they are measured, the bridge driver sends a held lamp's hold or tap ramp as its end state, dropping the hold's `dimming_delta` start and sending the stop's level as one state PUT [code: a stop carries its level, `hue_bridge/driver.lua:1857-1885`], and a `HUE_SET` with no `dynamics.duration`; a zone light whose lamps all stream likewise. The answer reaches the device as any change (PB6b). With `As Hue decides` the refusal stays (PB5). The bridge tells its lights and zone lights which applies in `HUE_STATE` (`stream_keeps` `"true"` or `"false"` while `streaming` is `"true"`), so the light driver knows whether to send a command and which Last Action to write | AF10 (n=1); **AM26 before PB12 is coded**: does a command to a streaming lamp leave the stream alone? If not, fallback PB12-F (N3): the refusal stays, and the bridge driver keeps each refused Control4 command per lamp, field by field, merged over the bridge's view at the put-back (the first draft's PB11 merge, over the whole held period); a Hue Scene recall from Control4 is then refused too (new under PB12-F, a departure, 12); Hue-side changes still come through the view; the device shows the bridge's view as D21 does today, a kept command's Last Action reads `Kept for after the sync ...`, and the device takes the command's state only when the put-back lands (a departure, 12) |
| PB13 | **A change that reached the lamp after its stream**: when a lamp's view changes after its own streaming-false report and before its put-back is sent, by anything but its own put-back (a Goodnight off, a scene recalled as the sync ends, a Hue automation at that moment), the change reached the lamp itself; its put-back is dropped, since it would only repeat the change or stop a dynamic scene. Not for the late echo of a Control4 PUT the bridge driver sent before that report: that command reached only the view, so the put-back goes. **Hue's own end state**: where AM15 shows the area's "light state after streaming" applies a state, the bridge's change lands after the lamp's normal report and is no word of anyone's; then the last word is taken from the view at that report, and a view change in the first `RESTORE_AFTER_S` after it neither drops the put-back nor becomes its body (a Control4 command then still wins through the in-flight rule of PB1) | [assumed: a command reaches a lamp that reads normal, AF10's "until a command reaches it"; a Hue-side change's echo arrives within about a second, so a late echo of a change made during the stream is rare: AM16, AM17]; AF10's "no end-state report" was one area, hence AM15 |
| PB14 | **A scene recalled during the stream**: the view holds each lamp's state from the scene, and the put-back sends that state per lamp (PB3). A dynamic scene or a Hue smart scene recalled during the sync comes back as its colours at the recall, not moving, and the bridge may then read the scene inactive. If AM26 shows the scene still reads active at the restore, the coordinator may instead recall the scene again for its held lamps (the same last word; no owner question) | departure, 12; [assumed; AM26] |

An undelivered put-back is unchanged: the queue retries for up to 30 s,
then `on_undelivered` gives the device the bridge's last word.

## 11. Corner cases

Classes: **AUTOMATIC** (done and said), **OFFERED** (one click accepts),
**FORBIDDEN** (never without a click), none. In the "Never without a click"
column, "never (AQn)" marks an act no click allows any more. Placeholders: Living Room, Living
Room Sync Box, 10.0.2.150.

### 11.1 The box

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC1 | The box's idle timer: on at pairing (the default 20 minutes), or back on later (AC65, AC66) | turned off at the first reads (4.9); a sleep by it before that is woken (4.4 `idle`) and the key written 0 again | AUTOMATIC (AQ1) | | Last Action for the settings write (4.10) |
| AC2 | CEC standby or the TV's USB supply drops (Control4's TV-off at Room Off; the TV's own remote) with `cecPowersave` or `usbPowersave` back on | the key written 0 again; on a second output, wake at once; in the display wirings the wake is held until Control4's next start-type intent, since the TV has just gone to standby (R5) | AUTOMATIC (AQ1, AQ2; R5) | a wake that may turn the TV back on | Last Action one wake; Status held |
| AC3 | The Hue Sync or Hue app turns the box off (AF8) | wake after 10 s and two asleep reads, every time; past 6 an hour, the back-off (one wake per 10 minutes, 4.6) | AUTOMATIC (AQ2) | never (AQ2): a stop to waking | Status backed off; Attention back-off |
| AC4 | Another API client, a preset holding power save, a learned IR code | as AC3 | AUTOMATIC (AQ2) | writing `/ir` or `/presets` | as AC3 |
| AC5 | Programming's Power Save command | refused: nothing sent, Last Action and a log warning (3.4, AQ2) | AUTOMATIC refusal | never (AQ2): sending power save | Last Action `Not done: ... stays awake` |
| AC6 | An install with At Room Off = Power save is updated | rows removed; Room Off stops syncing; the sleeping box woken after two reads; the seat record set; the box's own automations turned off (4.9) | AUTOMATIC | reading a stored "Power save" | Last Action twice (3.3) |
| AC7 | The box's button, short press, during a film | put back at once on Control4's input, whatever the other input holds (8.2, AQ3) | AUTOMATIC | | Last Action (8.2) |
| AC8 | The button held 3 s (pairing, SB82); a long hold (factory reset, [assumed]) | nothing; a reset then reads as B6 | none | registering or choosing an area by itself | B6's texts |
| AC9 | A power cut or a reboot | after 20 s of silence, wake only after two asleep reads 10 s apart, the identity checked; the seat record set if it woke elsewhere | AUTOMATIC | writing before the identity check (rule 6) | Last Action `... (it answered again after a restart)` |
| AC10 | Power switched with the room (TV USB, a switched outlet) | Attention after the second time | AUTOMATIC report | anything else | Attention switched power |
| AC11 | A firmware update (the update hour, or from the Hue app) | no wake and no settings write while `action` is busy or for 120 s after a build change; then both as usual (AC66) | none | sending `action` or `update` | Status firmware; the Firmware row |
| AC12 | Overheating or undervolt | no wake while either | none | defeating the box's protection | B25's texts |
| AC13 | The registration refused, the box forgotten or reset (B5, B6, SB87) | nothing is written | none | | B5, B6 |
| AC14 | Wi-Fi lost, the box unreachable (B13), its address changed (B11) | nothing while silent; AC9 at contact | none | counting a failed read as asleep | B13, B11 |
| AC15 | An unknown mode, or `hdmiActive` and `mode` disagree | no write | none | | `unknown (<mode>)` |
| AC16 | The box replaced (B7, B8) | the old box's records (its own values, the seat record, the sink latch) never applied; the new box's values recorded at its first reads, then its automations turned off | AUTOMATIC | putting one box's values on another | B7, B8, then the settings Last Action |
| AC17 | HSB3 (one input) | no re-seat, no input fix; its settings without `usbPowersave` and `hpdInputSwitch` (SB62) | none | sending a key it lacks | dark texts (6.4) |
| AC18 | HSB1 (has `usbPowersave` and `hpdInputSwitch`; `soloMode` only from API level 14) | the same rules; the fault [assumed]; `hdrMode` and `forceDoviNative` never written | as each row | | |
| AC19 | The box slow or timing out (AF11) | no extra reads for keep-awake; a re-seat starts after two good reads | AUTOMATIC | | |
| AC20 | Wiring changed on the box (W22, S19) | the target re-derived; the seat record and the sink latch reset | AUTOMATIC | | W22 |
| AC65 | A setting someone turns back on in the Hue Sync app (auto-sync, an input switch, a power-save trigger) | written 0 again at the next read (4.8: within a minute at rest, 5 s or 2 s in a session); past 3 an hour for that key, once an hour (4.9); `linkAutoSync` under W2 excepted (N4) | AUTOMATIC (AQ1, AQ5) | never (AQ1): leaving it on for good | Last Action a setting back on; Attention a setting fight |
| AC66 | A firmware update that resets the box's settings to their defaults (SB121 says they are kept [assumed]) | after the 120 s settle, every reset key written 0 again; the record of the box's own values untouched | AUTOMATIC | replacing the record with the defaults | Last Action a setting back on |
| AC67 | The device deleted in Composer (the box leaves Control4) | one PUT of the recorded values from `OnDriverRemovedFromProject`, best effort and unconfirmed (4.9); the registration stays (C4) | AUTOMATIC | deleting the registration | the manual: Forget Pairing first |
| AC68 | Forget Pairing | the recorded values put back and read, then the registration deleted (4.9) | click (as today) | | Last Action Forget Pairing |
| AC69 | The box moved to another controller or project, without Forget Pairing on the old one | the old driver, while it runs, keeps the same settings off (both want 0, no fight; AC31); the new driver records what it first reads, likely the old project's zeros, so its own Forget Pairing later puts back zeros | AUTOMATIC | carrying a record between projects | the manual: Forget Pairing on the old project first |
| AC70 | A factory reset, then Register again (B6) | nothing while refused; after Register the defaults are written 0 again; the record kept from the first sight, the box id the same [assumed: F2] | AUTOMATIC | registering by itself | B6, then the settings Last Action |
| AC71 | A key the box refuses (13: a model or firmware without it) | one PUT per key finds it; skipped on that build; the rest written (4.9) | AUTOMATIC | sending it again on that build | Attention a refused key |
| AC72 | A fight over a setting (another controller with other settings, a box that will not keep one) | the back-off: once an hour per key (4.9) | AUTOMATIC | a write per read for ever | Attention a setting fight |

### 11.2 Control4

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC21 | Room Off | `{"syncActive": false}`; `OFF` to the proxy once landed; behind a receiver while the room listens, the music sync goes on (#536) | AUTOMATIC | never (AQ2): power save | Sync `Off (passthrough)` |
| AC22 | Room On, the box awake on Control4's input | one PUT start | AUTOMATIC | | |
| AC23 | Room On, the box asleep on Control4's input | one PUT with the wake | AUTOMATIC | | |
| AC24 | Room On, the box asleep elsewhere, or its input at risk | the recipe (5.3) | AUTOMATIC | the stuck sequence with no follow-up | Last Action at risk (6.4) |
| AC25 | Room On, the box awake on another input (the button at rest) | one PUT with the input | AUTOMATIC | | |
| AC26 | Zapping while watching | as today; no fresh read | AUTOMATIC | | |
| AC27 | Controller reboot, Director restart, Update Driver while the box slept | the wake after two reads (4.7); the settings checked at the same reads (4.9); what the reads show of the input and the sync is the baseline (8.2, 8.4); nothing else | AUTOMATIC | an input, mode or sync at start | Last Action `... (it slept while the controller restarted)` |
| AC28 | (withdrawn) A reboot while a Control4 power-save order holds | no such order exists: Power Save is refused (AQ2); a reboot is AC27 | | | |
| AC29 | A project restored from a backup | a seat record and a record of the box's own values only for the same box id; a backup older than the pairing has no record, so the next first reads record the box's current values (the driver's own zeros) and say so in the log | AUTOMATIC | applying a record of another box | |
| AC30 | The device deleted in Composer | AC67: the box's own values sent back once, best effort; the registration stays | AUTOMATIC (best effort) | deleting the registration | the manual; Forget Pairing first is the sure way |
| AC31 | Two controllers or projects on one box | both keep the same settings off (no fight); every sleep is woken; a sync the other project starts while this room is off and this driver's last word is not a start is stopped once per link (8.4), then left running; Attention once | AUTOMATIC | deleting the other registration | Attention two registrations |
| AC32 | Second output, Follow Room None (W2) | keep-awake wakes; the power-save triggers and the input switching kept off, `linkAutoSync` left as the box's own and its recorded values put back when Follow Room is set to None (N4); no input fix (no session); no plan stop (no plan); a dark sync the box started gets Attention and the offered re-seat | AUTOMATIC wake and settings; OFFERED re-seat | an automatic re-seat | Status dark |
| AC33 | The room watches a source that bypasses the box (in line, behind a receiver) | a sleeping box is woken only at Room Off or a source through the box (R5); no re-seat; no input fix (no session through the box) | none | a re-seat; a wake that may switch the TV to the box | Status held |
| AC34 | Wake, Get Ready, Start Sync or the Hue Sync button during the back-off or a hold | Control4's intent: wakes at once and resets the back-off (4.6) | AUTOMATIC | | |
| AC35 | A dealer gate waits for Sync Ready | Ready can become true at rest; events on settled changes | AUTOMATIC | Ready waiting for a picture or the at-risk record | events 16, 17 |
| AC36 | A Navigator Watch pick | cannot be held; the pre-flight runs in parallel | AUTOMATIC | holding the room or other devices | |
| AC37 | OS 3.x and 4.x | no difference; additions only; no `<capabilities>` change; `OnDriverRemovedFromProject` is from 2.1.0, below the 3.3.0 floor | none | | |
| AC73 | Programming's Select HDMI Input or Get Ready, during a session or at rest | a Control4 selection: it becomes the put-back's target, during a session until the route changes, at rest until the next Room On or Off (8.2) | AUTOMATIC | putting it back to the route's input or the Composer connection's | |
| AC74 | A fight over the input (a person pressing the button again and again, another client) | put back each time; at the third move within 60 s of a put-back, the put-backs stop until Control4 next selects an input or starts the box (8.2) | AUTOMATIC | an unbounded loop of switches | Attention input fight |
| AC75 | The input moved while no session runs (R4) | second output with a room followed: put back to Control4's last selection since the last Room On or Off, else the Composer connection's input, at the next read; in line and behind a receiver: nothing until the next start or Get Ready (8.2) | AUTOMATIC on a second output | a switch at rest the TV could show | Ready reads 0 until it is back (5.5) |
| AC76 | A sync the box starts by itself while Control4's room is off or its plan is Do not sync, and Control4's last word is not a start | stopped after two reads, once per link (8.4, AQ5 confirmed) | AUTOMATIC | a stop while the plan is unknown; a stop after a Control4 start | Last Action plan stop |
| AC77 | A sync started from the Hue Sync app while Control4's room is off | stopped once like AC76; started again on the same link, left running and reported (8.4, R3) | AUTOMATIC once | stopping a repeat on the same link | Attention left running |
| AC85 | Behind a receiver, the room listens (Listen, #536) after Room Off: the box's button pressed, or a sync restarted from the Hue app | a session (8.2): the input put back to the receiver's connection; the plan is sync (music), so no plan stop | AUTOMATIC | stopping the music sync Control4 wants | Last Action put-back |
| AC86 | Programming's Start Sync or the Hue Sync button while the followed room is off, after `OFF` in line, or under `Leave it` | Control4's last word is `start`: the sync stands; the guard may release it (`room_off`), the driver never stops it (8.4, AR7) | none | a plan stop | |
| AC94 | The driver starts mid-film (Update Driver, a Director restart) with the box already on another input, or syncing while the plan is off | the baseline: reported, not undone (4.7, N7); a later move or start is put back or stopped; the next Control4 selection or start names Control4's input | none | undoing what Control4 never saw change | Status, the Input row |

### 11.3 Hue, people, several boxes

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC38 | The area deleted or renamed; `invalidgroup` | keep-awake, the seat and Ready look at the box's HDMI and power only; Ready reads 0 with no area | AUTOMATIC | reading "not syncing" as "no picture" | E3 |
| AC39 | The box loses its bridge link (B18, E14) | keep-awake and the input go on; the watchdog is off (clause 2) | AUTOMATIC | stopping rest awake | B18 |
| AC40 | Another app streams (`busy`) | no re-seat | none | | |
| AC41 | Hue's end state during a re-seat | the area stays active; no put-back | none | | |
| AC42 | A person steps through inputs with the button during a session | each step put back (8.2, AQ3); the fight bound ends it after three | AUTOMATIC | | Last Action put-back; Attention input fight |
| AC43 | A person picks an input in the Hue Sync app during a session (plugged or linked) | put back at once (8.2, AQ3); at rest, AC75 | AUTOMATIC | | Last Action put-back |
| AC44 | A house that wants the box dark for weeks | the plug: the box goes silent, Online false after 5 minutes (B13), nothing is written; programming's Power Save is refused (AQ2) | none | never (AQ2): a sleep path | B13's texts |
| AC45 | The awake box's LED lights a room at night | nothing; the manual points to the Hue Sync app | none | writing `ledMode` | the manual |
| AC46 | A person stops sync in the Hue app during a dark sync, or during any sync Control4 plans | the guard releases `unexplained` (section 9); the stop stands (R6); no re-seat without a sync intent | AUTOMATIC | a resume or a re-seat after the stop | Last Action `unexplained` |
| AC47 | Several boxes | per box: clocks, budgets, records | AUTOMATIC | shared bounds | |
| AC48 | Two boxes chained on one TV (B27) | each bounded on its own [assumed rare] | AUTOMATIC | | |
| AC49 | One box in two rooms' paths (C12) | the target from Director's route or the followed room | AUTOMATIC | | |
| AC50 | A whole-house power cut | per box; nothing synchronised | AUTOMATIC | | |

### 11.4 Interactions with what exists

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC51 | The Resume Guard against a re-seat, an input fix or a plan stop | tags ignored; the window for rung 2; adopt after a fix, or the route's own start when the move ended the sync (7.5, 7.6, 8.2); a plan stop only where Control4's last word is not a start (8.4) | AUTOMATIC | an intent dropped by our own write | |
| AC52 | The guard's rung 0 against keep-awake | a wake never resumes a sync | AUTOMATIC | resuming after a sleep | |
| AC53 | Programming during a re-seat | `HDMI_INPUT` held; no event 6, no `INPUT_OUTPUT_CHANGED` | AUTOMATIC | | the log and Last Action keep it |
| AC54 | The queue | keep-awake waits for Control4's writes; Control4 supersedes every driver write | AUTOMATIC | | |
| AC55 | Auto-sync on an awake box at Room On (a Do-not-sync source, Listen) or in an off room at night | `linkAutoSync` is kept off (4.9), so it should not happen; if it does, the plan stop (8.4) | AUTOMATIC (AQ5, confirmed) | a stop while the plan is unknown, or after a Control4 start | Last Action `Stopped a sync Control4 did not ask for (...)` |
| AC56 | The poll | events first; no separate keep-awake or settings poll; 60 s at rest, unchanged in a session (4.8) | AUTOMATIC | a steady read no rule needs | |
| AC78 | The settings write and an execution write at the same moment | different paths, one request at a time (ST2); the settings PUT is not sent while a Control4 write waits, and one already out delays a Control4 write by at most its own request (4.9, AR7) | AUTOMATIC | | |
| AC87 | A put-back whose move ended the sync (SB74, a move to an unplugged input) | the route's own start: the input back and the sync started again, the guard armed on landing (8.2) | AUTOMATIC | leaving the box in passthrough on Control4's input while the plan says sync | Last Action put-back and started again |
| AC88 | A put-back the box refuses (an input the model lacks) or that does not land | counts as a fight move; a refused target is reported and not tried again on that model until the target changes (8.2) | AUTOMATIC | a put-back every read for ever | Attention refused target |
| AC89 | Seven HDMI resyncs in ten minutes (frame-rate matching), the box's auto-sync off | each resumed by the guard; a confirmed resume is off the budget, so none gives up (section 9) | AUTOMATIC | giving up on a sync that heals | |
| AC90 | When Sync Ends By Itself = `Leave it`, an HDMI resync | the sync ends and stays off until Control4 starts it again (N5) | none | a resume under `Leave it` | the help text |
| AC91 | In line, an HDMI resync after a Director restart, before Director routes again | the sync ends (not adopted, plan unknown); the next Control4 start brings it back (N6) | none | adopting while the plan is unknown | |
| AC95 | The device deleted in Composer while a read is in flight | the blind restore cancels the read and goes at once; `cancel_all` spares it (4.9) | AUTOMATIC (best effort) | | |
| AC96 | A settings PUT with no answer | counts toward that key's back-off (4.9) | AUTOMATIC | a write per read for ever | Attention a setting fight |

### 11.5 The bridge's put-back

| # | Case | What the bridge driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC57 | A stream ends, After A Sync Ends = Put the lights back, nothing asked during it | each streamed lamp gets its last word, which is its state from before the sync (PB1, PB3) | AUTOMATIC | skipping a lamp because the view matches | Last Action `Lights put back after the sync (their state from before the sync)` |
| AC58 | As Hue decides | nothing sent (PB5); Control4 commands during the stream refused as today | AUTOMATIC | writing the area's end state | the help text |
| AC59 | A lamp of the area that never streamed | nothing sent | AUTOMATIC | reverting it | |
| AC60 | Goodnight: Room Off and lights-off together | the off is sent; it is the last word whether it reached the streaming lamp's view or the lamp itself (PB11, PB13) | AUTOMATIC | putting the lamp back on | |
| AC61 | A Control4 command to a lamp during the stream (a light, a zone or room light whose lamps all stream, a keypad) | sent; the bridge keeps it in its view; the device shows it (from its own target if no event comes, N1); applied when the sync ends (PB6, PB12, AQ4) | AUTOMATIC | dropping it | Last Action `Kept for after the sync: the lamp follows the TV ...` (`the lamps follow the TV ...` on a zone light) |
| AC62 | A stop the module did not see (a reload) | PB10 | AUTOMATIC | putting back after an unseen stop | |
| AC63 | A lamp not imported into Control4 | put back like any lamp | AUTOMATIC | | Last Action counts it |
| AC64 | An unbound stream pauses (another app) | 12 s wait (PB3b) | AUTOMATIC | lighting the room per pause | |
| AC79 | A Hue automation, the Hue app or a Hue switch changes a lamp during the stream (the sunset smart scene of #598) | in the bridge's view; the device shows it [assumed: an event comes, AM26; else at the sync's end, N1]; applied when the sync ends (PB6, AQ4 confirmed) | AUTOMATIC | undoing it at the end | Last Action `Lights put back after the sync (what was asked during the sync)` |
| AC80 | A Control4 command and a Hue automation both during one stream | the later wins field by field, as the bridge keeps its view (PB1) | AUTOMATIC | | |
| AC81 | A Hue Scene recalled during the stream (from Control4 or the Hue app) | the scene's state per lamp in the view; sent per lamp at the end; a dynamic or smart scene comes back still (PB14) | AUTOMATIC | | |
| AC82 | A scene recalled as the sync ends, after the lamp read normal | it reached the lamp; that lamp's put-back is dropped (PB13), so a dynamic scene keeps moving | AUTOMATIC | a put-back over it | |
| AC83 | A Control4 command to a streaming lamp under As Hue decides | refused as today (PB5) | AUTOMATIC | a command that would never be applied looking kept | Last Action `Not changed: the lamp follows the TV ...` |
| AC84 | A command to a streaming lamp turns out to reach the lamp after all (AM26 fails) | PB12-F (N3): refused and kept by the bridge driver, merged over the view at the put-back; the device shows the bridge's view until then and takes the command's state when the put-back lands; a Hue Scene recall from Control4 refused during the sync | AUTOMATIC | | Last Action `Kept for after the sync ...`; on a scene, `Not recalled: its lamps follow the TV while they sync (<stream_label>)` |
| AC92 | A gradient lamp, or a lamp with an effect, before the sync; nothing asked of its colour during it | put back with its gradient points or its effect as the view holds them (PB3, N2) [assumed shapes] | AUTOMATIC | flattening a gradient to one colour | |
| AC93 | A keypad hold or a tap ramp on a held lamp | its end level kept in the bridge's view as one state PUT at the stop, no `dimming_delta`, until AM26 (e) and (f) (PB12) | AUTOMATIC | a relative dim of unknown effect on the view | |

## 12. Control4 guidelines

The lighting sources are the light_v2 best practice and extras (BP
`_50-LIGHTV2BESTPRACTICE.md`, EX `_51-LIGHTV2EXTRAS.md`), the light_v2 proxy
protocol (LV2) and the checklist
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md). Every brief for
agents C, E, F and I names them as required reading (16.1), and the
coordinator reads them for the light driver's change (PB12). The sync box
itself is an AV switch with UI Buttons; L58 puts the UI Button outside the
Lighting menu.

| Rule here | Guideline | How it meets it |
|---|---|---|
| PB3 (always send, one body) | BP "Handling Consecutive Brightness and Color commands": brightness and colour arriving together are combined | one PUT carries on, brightness and colour |
| PB3 (a bare off) | BP "Setting Color while the Light is Off": no turn-on just to set a colour | an off last word goes as a bare off; no colour is pushed to a lamp that stays off |
| PB1, PB6 (the last word) | L6, L9 and how Control4's own dimmers behave: a dimmer ends in the state of the last command it was given, whoever gave it | met in the end state: after the sync the lamp is in the state of the last word, Control4's or Hue's, exactly as a Control4 dimmer would be; closer to Control4's own behaviour than O11 was |
| PB1, PB6 | L6 (Hue-side changes reach the proxy promptly) | met for the device if an event follows a change to a streaming lamp's view [assumed: AM26]: a Hue-side change during the stream then reaches the proxy at once; the lamp shows it only at the end (D21). If no event comes, a Hue-side change reaches the proxy only at the sync's end (departure, below) |
| PB12, PB6b | L87, FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md` | a command is not dropped and is not shown as done on the lamp: it is delivered to the bridge (200), kept there, and applied when the sync ends; Status says the lamp syncs and Last Action says the command is kept for after the sync. The device shows the state the lamp will take, which is a departure for the length of the stream (below) |
| PB5 (As Hue decides) | L87 | a command that nothing would apply is refused as today and never looks kept |
| PB3, PB6b | L68, D3 | Control4 changes during the stream reach the proxy as CHANGED when they are given (from the bridge's echo, or from the device's own target if no event comes), and Hue-side changes likewise if the event comes [assumed: AM26]; the put-back's echo then changes nothing on the device, so the events fire when the word is given, not when the lamp takes it (departure, below) |
| PB3, PB6b | L9, L53 | after the sync the lamp matches its device; while held, the device and its LEDs show the state the lamp returns to (D21 as amended) |
| PB3 (never-streamed lamp) | L9, L53 | a command such a lamp obeyed stands, so it keeps matching its device |
| PB13 | Control4's own lighting never repeats a command over a newer one | a change that reached the lamp after its stream is not overwritten by a put-back |
| PB3b | Control4's own lighting never flickers its state (resync design section 14) | the 12 s wait spans another app's resync pauses |
| The re-seat's 3 s away step | D21 as amended (below): while a lamp streams it follows the TV, and Control4's commands wait in the bridge's view for the stream's end | the lamp shows what the box streams from the away input (dim white, 7.1), as dark as before; a re-seat ends no stream (7.1), so no command is applied early and none is lost; within D21 |
| The box's Ready, events and command | LV2 not involved; UI Button icons (UIB `106_ui_button_protocol_notifications/_1-ICONCHANGED.md`) unchanged | no capabilities change |
| The re-seat hidden from `HDMI_INPUT` and event 6 | `edge-cases-syncbox.md` rule 7, "report what is known" | a narrow exception: the driver's own bounded transient, always in the log and in Last Action |

**Departures**, each forced by Hue and written under D21 by the coordinator:

- **PB6b, PB12 (the device shows the last word while the lamp streams):**
  for the length of the stream a device, its tile and its LEDs show the
  state the lamp will take, not the TV's light it shows; a command looks
  done on the device before the lamp takes it (L9, L53, L87 for that time).
  Hue gives Control4 no way to change a streamed lamp before the stream ends
  (AF10), and the owner chose to keep what was asked rather than drop it
  (AQ4); Status and Last Action say so.
- **PB6b (events at the word, not at the lamp):** Light On, Light Off and
  Brightness Changed fire when the command or the Hue-side change is given,
  during the stream, and not again when the put-back reaches the lamp (L68
  timing). Firing them twice would report a change the device already
  showed.
- **PB5 (As Hue decides):** the lamp keeps the TV's last colours and its
  device shows the bridge's view until the next command; L6, L9 and L53 are
  not met for that time. Hue reports nothing about what a stream leaves on
  the lamp (AF10).
- **PB4 (no model at the restore):** the capture goes instead, which may
  miss a change made during the stream; nothing better is known.
- **PB10 (a reload in the keep window or the wait):** the lamp keeps the TV's
  last frame until a command.
- **PB14 (a dynamic or smart scene recalled during the stream):** it comes
  back as its colours at the recall, not moving; Hue reports no per-lamp
  motion for a scene.
- **PB1, PB6b without the event (N1, if AM26 shows none):** a Hue-side
  change to a streaming lamp reaches its device only when the sync ends
  (the restore's GET or the put-back), and a Control4 command shows from
  the device's own target (L6, L68 for that time). Hue reports nothing
  else to read.
- **PB3 (a gradient or an effect, N2):** until agent F's fields are checked
  against the house strip (AM26), a gradient lamp may come back in one
  colour and an effect may stop; with the fields, only a colour asked
  during the sync flattens a gradient, as it would outside a sync.
- **PB3 (the off fallback):** only if AM14 shows the bridge drops both a
  bare off and an off with `dynamics.duration` equal to its view, an off
  last word goes as a step-away on and the off 100 ms later, a brief
  turn-on BP advises against; nothing else reaches a lamp still showing the
  TV's last frame.
- **PB12 (holds and ramps on a held lamp):** until AM26 (e) and (f), the
  view takes a hold's or a ramp's end level in one step (L42's ramp is not
  carried); the lamp shows nothing of it until the sync ends anyway.
- **PB12-F (N3, only if AM26 shows a command ends the stream):** a kept
  Control4 command shows on its device only when the put-back lands (L9,
  L53, L87 for the length of the stream), and a Hue Scene recall from
  Control4 is refused while one of its lamps is held, since it would end
  that lamp's stream; the refusal says so on Last Action and does not look
  delivered (L87).
- **PB3b (an unbound stream):** for up to 12 s after another app's stream
  ends the lamp keeps the TV's last colour.

The first draft's departure for PB2(c) (first sight) goes: under the last
word the bridge's view at a reload is exactly what the lamp should get.

The coordinator adds a dated "Current (#602)" note under D21 and on L6, L9,
L53, L68 and L87 in `c4-lighting-guidelines.md`, in this sense: Hue reports
nothing when a stream ends; the bridge always sends every streamed lamp its
last word; with Put the lights back a Control4 command to a streaming lamp,
or to a zone light whose lamps all stream, is sent and kept by the bridge
for the stream's end, and its device shows it at once (a Hue-side change
too, if AM26 shows the event); whatever was asked last, from Control4 or Hue, is the lamp's
state after the sync, and with nothing asked its state from before; As Hue
decides refuses such commands as before and leaves the TV's last colours.
D21's sentence "commands that came during the stream are not applied"
changes accordingly. No row changes status.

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
| `OnDriverRemovedFromProject` is called when a driver is removed or deleted from a project, for cleanup and final commands to a device, from 2.1.0 | API `22_miscellaneous/_26-OnDriverRemovedFromProject.md` | verified |
| `OnDriverDestroyed` follows at a delete, an update and a Director shutdown, and the driver's timers are killed in it | API `22_miscellaneous/_24-OnDriverDestroyed.md`; FUND `28_api_specific_info/_3-DRIVERINIANDDESTRUCT.md` | verified |
| An HTTPS request started in `OnDriverRemovedFromProject` leaves the controller before the driver is unloaded | none | [assumed: unknown; AM27] |
| An in-place Update Driver does not call `OnDriverRemovedFromProject` | the file above names removal and deletion only | [assumed; AM18 reads the log] |
| A removed property's row and value go away after an update | `simplify-research-compat.md` §5.1 | [assumed: seen dev to release; not documented] |
| A command's description may change in an update while its name and place stay | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md` forbids removing or renumbering, says nothing of descriptions | [assumed; AM18] |
| New events, a command, a conditional and a variable appear after "Add or Update Driver" without a controller reboot | they are not `<capabilities>` | [assumed, as Q10 of the resync design; AM18] |

No DriverWorks call is used beyond these and those the driver already makes
(`C4:PersistGetValue`, `C4:SendToDevice` for the bridge link, the proxy
notifications of stage 3, and `OnDriverRemovedFromProject`, which the box
driver already defines for the bridge's goodbye [code:
`hue_syncbox/driver.lua:3471-3477`]).

## 14. Measurements

Each takes about a minute or less; each restores the box afterwards (the
box ends awake and re-seated on its wired input, never asleep on another
input, and every `behavior` key it wrote back at the value it read first, so
that the driver's first reads record the box's own values, 4.9). "VM probe"
is a VM script or `tools/fakebox/conformance.py` under a registration the
coordinator holds (as on 2026-12-03), never a shipped driver feature;
"owner" is the owner's hands or eyes, one step at a time; "Composer" is the
Windows Composer session (`composer-remote.md`).

**Before the code that depends on them** (AM2 to AM6 choose the recipe of
5.3; AM24 and AM25 the settings write of 4.9; AM14 and AM26 the put-back of
section 10):

| # | What | Who | Time | Decides |
|---|---|---|---|---|
| AM1 | Read the house box's whole `behavior` and `device` blocks (`inactivePowersave`, `cecPowersave`, `usbPowersave`, `hpdInputSwitch`, `soloMode`, `arcBypassMode`, per input `linkAutoSync`, `cecInputSwitch` and `hpdInputPortSwitch`, `action`, `update`, the available version, `lastCheckedUpdate`) | VM probe, read only | instant | AF14; the gate 5 idle value; which keys the first settings write turns off on the house, and its Last Action |
| AM24 | The box-wide keys, one at a time: `PUT /behavior` with the key at 0 (or, already 0, at 1 and then 0), read it back once a second for 5 s (mode, input, `syncActive` unchanged?), then its first value, read back; `inactivePowersave` also at 10000 (SB61's range) | VM probe | 4 x 15 s | that the four box-wide writes land and read back (SB60, SB61, SB62 on hardware); that a settings write changes nothing at once (SB63's first half) |
| AM25 | The per-input keys: `{"input1": {"linkAutoSync": 0}}` alone, read back: did `input1`'s `cecInputSwitch` and `hpdInputPortSwitch` keep their values? The same for each key on `input2`; then the first values back | VM probe | 45 s | whether a partial input object is merged (4.9's assumed shape); if not, the write sends each input's whole object, as read |
| AM2 | Power save on input 1, receiver playing: `{"hdmiActive": true}` alone; read for 10 s (mode, source, `syncActive`, link, specs); then `{mode, syncActive}`; time to picture | VM probe | 40 s | SB34 on hardware; the rest-awake flow (a wake into passthrough, a start later) |
| AM3 | Power save on input 2: `{"hdmiSource": "input1"}` alone; read 5 s (switched? still asleep?); then the wake; then the start; picture within 15 s? | VM probe | 50 s | SR1; SB39's unverified half |
| AM4 | Power save on input 2: the wake alone; 3 s; `hdmiSource` input 3 (unplugged); 3 s; input 1; the start; picture? | VM probe | 50 s | H-a against H-b (U1) |
| AM5 | Power save on input 2: one PUT wake plus input 1 plus start; as soon as a read shows input 1, away 3 s and back; picture? | VM probe | 30 s | SR0's re-seat at once |
| AM6 | Room off (receiver off): power save on input 2; wake; input 1 with no signal; once with an away and back, once without; then Room On; picture? | VM probe and owner (the room) | 2 x 60 s | SR2; whether the cure holds at rest; whether the dealer gate pays (5.4) |
| AM14 | As Hue decides; run twice: (1) the view on: stop a sync from Control4, then one PUT of the lamp's exact REST view; (2) the view off: a VM PUT `off` to the streaming lamp during the sync, the stop, then a bare off; if the lamp keeps the TV's last frame, an off with `dynamics.duration`; then the step-away on and the off 100 ms later. Each time: does the lamp leave the TV's last frame? | VM probe on the bridge (the recorder's key) and owner's eyes | 2 x 30 s | PB3 or its fallback for every put-back (the body always equals the view), the on body and the off body apart; moved here from the build list: **before PB3 is coded** |
| AM26 | After A Sync Ends set to As Hue decides for the run (so the release build sends no put-back), a gradient scene set on the strip, then a sync running on the house area, the recorder on: (a) one light PUT to the streaming lamp (brightness and colour), (b) one `grouped_light` PUT to its room, (c) one scene recall that includes it, (d) the Hue app's scene recall (owner), (e) a `dimming_delta` up for 2 s, then its stop, (f) one light PUT with `dynamics.duration`: after each, does the lamp keep following the TV (owner's eyes), what does its REST view read, and **did an `update` event for the lamp follow** in the recorder? Then a GET of the strip (its gradient points and effect as the bridge gives them, for agent F); after (c), does the scene still read active once the sync stops? Then After A Sync Ends back as it was | VM probe on the bridge with the recorder, owner's eyes | 6 x 15 s | PB12 or its fallback PB12-F; PB1's event or `RESTORE_FETCH` (N1); PB6's "alike" for group commands and recalls; how holds and ramps go to a held lamp (PB12); the gradient fields (PB3, N2); PB14's re-recall option; **before PB12 and PB1's restore are coded** |

**During the build** (they tune constants and settle assumptions):

| # | What | Who | Time | Decides |
|---|---|---|---|---|
| AM7 | The box resting awake in passthrough on input 1, receiver off, then Room On: time from the room's change (driver log) to specs and to `linked`; does auto-sync start before Follow Room's PUT, and in which mode? | owner and VM probe | 60 s | `NO_PICTURE_MS`; the main rest-awake case, never measured; whether 8.4's stop is needed (with AM22) |
| AM8 | `inactivePowersave` 1, the box in passthrough on the second output: once with the receiver off, once with input 1 linked; does it sleep at about 60 s? Restore | VM probe (and owner for the receiver) | 2 x 70 s | SB77 and SB129; what a drifted idle timer costs on this wiring before the next read turns it off (AC65); optional now that the driver keeps it at 0 |
| AM9 | Room off, box in power save, on the second output: the wake alone; do the receiver or the TV wake or change input? | VM probe and owner's eyes | 30 s | whether R5 must extend to a second output: if the receiver wakes, a wake at rest there is held as in the display wirings, with the box's selected input going `linked` after the wake as the evidence in place of its output (today the sink watch applies only in the display wirings, 4.6) |
| AM10 | During play: one re-seat; does the TV's picture blank or resync? | VM probe and owner's eyes | 20 s | AUTOMATIC re-seat on a second output (7.2) |
| AM11 | A short press of the box's button while it is in power save: does it wake, and on which input? | owner | 15 s | AC75 (a press at rest) and the seat record (5.3) |
| AM12 | In the Hue app: the box's power off, then separately its sync toggle off, then its sync toggle on; mode, `hdmiActive` and every registration's `lastUsed` before and after | owner and VM probe | 3 x 30 s | `outside` attribution and the two-registrations Attention (4.4); the "started by another app" text of 8.4 (R3); resync Q6 and Q11 |
| AM13 | `PUT /behavior` with the box-wide keys at 0 (the probe's own write); the Hue app's restart of the box: the silence, then mode, input and `behavior`: did the 0 values persist? Then every key back at its first value | owner and VM probe | 60 s | AC9, SB120; how often AC65's re-assertion should be needed |
| AM15 | Read the area's "light state after streaming" (`behavior_instance`, its `end_state`) | VM probe on the bridge, read only (the coordinator's script) | instant | PB5's help text; PB13's end-state clause |
| AM16 | One PUT from the VM with the recorder on the same clock: time to its echo | VM probe on the bridge | 30 s | `PUT_SETTLE_S` |
| AM17 | A sync running; Room Off and the room's lights off within 1 s (a Goodnight button); once more with a scene recall in place of the off | owner (keypad) or Composer, with the recorder | 2 x 30 s | PB11 and PB13: does an off or a recall sent as the sync ends reach the lamp, and when does the lamp read normal? |
| AM18 | After "Add or Update Driver": both rows gone, no restart asked, no Lua error; the Sync Box Settings list without the two input-switching choices; programming that names Power Save (its new description), Wake, Powered On and the Power Save event still resolves; the house programming on events 9 and 10 and on Power Save listed; the driver's log shows no `OnDriverRemovedFromProject` line for the update; whether Composer programming offers a delay | Composer | 5 x 1 min | 3.3, 3.4, 4.9, 5.4, section 13's rows |
| AM19 | The Composer log's box state line before 21:41:24 on 2026-12-03, if still there | Composer, read only | 1 min | U3 |
| AM20 | On a stuck box, an away time of 0 s and of 1 s instead of 3 s | VM probe | 2 x 25 s | `RESEAT_AWAY_MS` |
| AM21 | The receiver in standby, then a source put to sleep by its own remote while syncing: what the box's input reads | owner and VM probe | 2 x 30 s | 6.3's two assumed rows |
| AM22 | With a source linked on input 1, at rest: `linkAutoSync` 1, power save, the wake alone: does it auto-sync? If so, `{"syncActive": false}` (8.4's stop): passthrough, and does it start again on the same link? Then `linkAutoSync` 0 (AM24's write), the same wake: no sync? Restore | VM probe | 60 s | AC55, AC76, SB73; whether 8.4's backstop is ever needed with the setting off |
| AM23 | On a box stuck with no picture on input 1: power save, 3 s, the wake alone on input 1; picture? | VM probe | 40 s | only whether AF8's cure is put to the owner as the one "reason that solves a problem" for a sleep path (3.4, 15); the driver sends no power save either way (AR1) |
| AM27 | A scratch sync box device in Composer paired with the VM's fake box (`tools/fakebox`, never the house box), its fake settings turned off by the driver; then the device deleted, once at rest and once with a read in flight (the fake box holding a `GET` for 3 s): does the fake box log the `PUT /behavior` from `OnDriverRemovedFromProject`? | Composer and the VM's fake box | 3 x 1 min | AC67's and AC95's best effort; the manual's wording |
| AM28 | During a film on the house: one short press of the box's button (owner); the driver's Last Action and the box's log: time to the put-back, and to the picture on input 1 again | owner and the dev build's log | 30 s | 8.2's timing; that the put-back after a button press links at once (SB134) |
| AM29 | On a dev build, a sync running on the house: one Control4 command to the lamp, then Room Off: does the lamp take the command's state at the end, and what did its Hue Light device show meanwhile? | owner's eyes and the dev build's log, with the recorder | 30 s | PB1 and PB6b end to end (the stop from Control4 that AM26 cannot run before PB12 is coded) |

**Parked** (longer than a minute, or other hardware): whether the box
installs its auto-update while awake; whether an update resets `behavior`
(handled either way: AC66 writes it again); an in-line box (a tester's):
does a wake turn the TV on over CEC (R5), does the TV show anything from a
dark input, does the stuck input happen there, what an input put-back looks
like on the TV; HSB1 and other firmware (which keys each refuses, AC71);
whether a real Hue automation (a timer, a smart scene's own transition)
changes a streaming lamp's view as AM26's recalls do (AQ4, confirmed to
count); whether the fault
fades after hours awake. None blocks a build.

## 15. Decisions on the questions

The coordinator asked five questions in issue #606 (labelled `question`),
the recommended option first in each; the owner answered all five on
2026-12-04 (his words in 2.1). Each question in short, the answer, and what
it changed:

- **AQ1. The box's own power-save triggers** (its idle timer, its CEC
  standby power save, its USB power save). Recommended then: one reversible
  "Keep the box awake" click with an Attention; the alternative: the driver
  turns them off by itself. **Answer:** "is it possible to disable them
  programatically once the box is learned by the driver. If so thats
  preferenctial and should be maintained throughout the lifespan of the sync
  box's deployment within control4." **Decided (AD6):** it is possible
  through `PUT /behavior` (SB60 to SB62; on hardware AM24). The driver turns
  them off at the first reads once the box is paired and writes them again
  whenever a read shows one on, for as long as the box is deployed; the
  box's own values are recorded once and go back at Forget Pairing, and best
  effort at the device's removal (4.9). No click, no Restore choice.
- **AQ2. Should the box ever sleep?** Recommended then: only on
  programming's Power Save, remembered until Control4's next start; the
  alternatives were a dealer property, or never. **Answer:** "no, not for
  power saving reasons at least. give me a reason that solves a problem
  rather than creates one and maybe i'll reconsider." **Decided (AD7):**
  never. The driver sends no power save; the Power Save command stays in
  `driver.xml` (it cannot be removed) and is refused; no property; a
  sleeping box is always woken, with the gates and back-off of 4.5 and 4.6
  (3.4, 4.4), R5's holds in the display wirings excepted. One candidate
  "reason that solves a problem" is on record, AF8's power save and wake
  cure (n=1), the only remedy for a dark sync where no re-seat is possible;
  it is put to the owner only if AM23 shows it holds, and nothing is built
  for it before he answers (3.4).
- **AQ3. The input moved while Control4 watches through the box.**
  Recommended then: put back only from an unplugged, unconnected input,
  after 15 s, at most 3 an hour; else a click. **Answer:** "if the box's
  input get moved while a video or audio scene is active and control4
  didn't orchestarate it? change it back no questions. doesn't mater if the
  ports are empty or occupied. It's too much churn to try and account for
  things happening outside of control4 purview." **Decided (AD8):** during
  a session, put back at the first confirmed read, whatever the other input
  holds, in every wiring; no port conditions and no hourly cap; one fight
  bound (three moves within a minute of a put-back) as engineering (8.2).
- **AQ4. A Control4 command to a lamp while it streams.** Recommended then:
  keep O11, with a Control4 command as the sync ends winning; the
  alternative: the last word wins, Hue automations included. **Answer:**
  "agree we should queue up whatever was asked of the light during sync and
  apply the end state, if nothing is asked during sync we apply the before
  sync state. if thats possible?" **Decided (AD9):** possible, because a
  PUT to a streaming lamp answers 200 and changes only the bridge's view
  (AF10): that view is the queue. With Put the lights back a Control4
  command is sent and kept by the bridge, Hue-side changes land there too,
  and the put-back always sends the lamp its last word, which with nothing
  asked is its state from before the sync (10.2). As Hue decides keeps the
  refusal (PB5). **Confirmed 2026-12-04:** a Hue automation's change during
  the sync counts as asked (#606). On hardware, AM14 and AM26 decide the
  details before the code (PB3's fallback, the event or the restore's GET,
  PB12-F); what cannot be done exactly as said is N1 to N3.
- **AQ5. A sync the box starts by itself** while Control4's plan says off or
  Do not sync. Recommended then: report and offer to turn auto-sync off; the
  alternative: stop it, once per link. **Answer:** "if the box starts a sync
  by itself due to some automation mechanism, it means the user didn't RTFM
  and turn all those things off, which we should be, just like we turn CEC
  off everywhere we can to cut down on source changes and auto power ons.
  we're trying to make control4 the high level orchetrator. everything else
  should be deferring to c4". **Decided (AD10):** the driver turns the box's
  automations off itself and keeps them off, as AQ1 (4.9); a sync whose last
  Control4 word is not a start, while the plan is positively off or Do not
  sync, is stopped, once per link (8.4). **Confirmed 2026-12-04:** such a
  sync is stopped by the driver (#606). Where this cannot be done exactly
  as said: N4 to N6.

**Decided since** (#606, 2026-12-04): **LQ1** (the Sync Intensity button's
order), step down, carried by the #603 contract
(`docs/syncbox-levels-design.md`, on its own branch); and the **polling
constraint**, carried by 4.8 (AD11).

**Still open** for the owner's look, and none of it blocks the build (each
is built as written in 2.2 unless he says otherwise; the coordinator posts
them to #606):

1. **R3**: a sync started from the Hue app while Control4's plan says off is
   stopped once per link; a second start on the same link stands (8.4).
2. **R4**: outside a session, the input is put back only on a receiver's
   second output with a room followed, to Control4's last selection since
   the last Room On or Off (8.2). He spoke only of an active session.
3. **R5**: in the display wirings a wake is held back where it could turn
   the TV or receiver on (the sink watch, the bypass hold, a `cec_usb`
   sleep), a narrow departure from "always woken" because such a wake
   creates the problem AQ2's answer warns against.
4. **R6**: a stop from the Hue app while Control4's plan says sync stands
   (resync rule 4); the driver undoes only what he decided.
5. **N1 to N7**: where an answer cannot be carried out exactly as said,
   the nearest behaviour (2.2): the device's view of a streaming lamp (N1),
   gradients and effects (N2), PB12-F (N3), auto-sync under W2 (N4),
   `Leave it` (N5), in line after a restart (N6), the baseline at driver
   start (N7).
6. **A reason for a sleep path** (AQ2): AF8's cure, put to him only if
   AM23 shows it holds (3.4).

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
| **A** keep-awake and cadence | new `src/hue_syncbox/syncbox/awake.lua`, new `tests/spec/syncbox_awake_spec.lua`; `src/hue_syncbox/syncbox/poller.lua` (`IDLE_MS` 60 s, `AFTER_WRITE_MS`, the asleep cadence at rest, 4.8), `tests/spec/syncbox_poller_spec.lua` |
| **B** routing and the pre-flight | `src/hue_syncbox/syncbox/av.lua`, `follow.lua` (header included), `room.lua` and `periods.lua` (comments only); `tests/spec/syncbox_av_spec.lua`, `syncbox_follow_spec.lua`; also the session (the Listen session behind a receiver included), the put-back's target in a session and at rest, and the plan of 8.2 and 8.4 (`av:session()`, `follow:session()`, 16.2) |
| **C** the seat: no picture, re-seat, input put-back, plan stop, the seat record | new `src/hue_syncbox/syncbox/seat.lua`, new `tests/spec/syncbox_seat_spec.lua` |
| **D** guard, state, queue | `src/hue_syncbox/syncbox/guard.lua`, `state.lua`, `queue.lua`; `tests/spec/syncbox_guard_spec.lua`, `syncbox_state_spec.lua`, `syncbox_queue_spec.lua` |
| **E** programming, offers and the box's own settings | `src/hue_syncbox/syncbox/programming.lua` (Power Save refused), `offers.lua` (header included; the two input-switching choices removed, the wiring offer and Resume Sync Now kept), new `src/hue_syncbox/syncbox/own.lua` (4.9, the W2 exception included), `client.lua` (the `final` request of 4.9); `tests/spec/syncbox_programming_spec.lua`, `syncbox_offers_spec.lua`, new `tests/spec/syncbox_own_spec.lua`, `syncbox_client_spec.lua` |
| **F** the bridge's put-back | `src/hue_bridge/bridge/entertainment.lua` (PB1's `RESTORE_FETCH`, PB3's bodies, PB13's end-state clause), `lights.lua` (`stream_keeps` in `HUE_STATE`, PB12), `zone_lights.lua` (`stream_keeps` in its `HUE_STATE` while all its lamps stream, PB12's group commands), `hue_model.lua` (the normalised light gains its gradient points and its effect, PB3); `tests/spec/entertainment_spec.lua`, `lights_streaming_spec.lua`, `lights_spec.lua`, `zone_lights_spec.lua`, `hue_model_spec.lua`; in its hand-back the snippets for the coordinator's `src/hue_bridge/driver.lua` (the refusal only under As Hue decides, PB5, PB12; a held lamp's hold or ramp as its end state; under PB12-F a Hue Scene recall refused while one of its lamps is held) and `src/hue_light/driver.lua` (`send_light` for a light and a zone light, and the Last Action of PB6b) |
| **G** fakes and the box's rules | `docs/syncbox-behaviour.md` (SB130 to SB137 below, SB39 verified, SB74 and SB125 amended), `tests/helpers/fake_syncbox.lua`, `tools/fakebox/model.py` (also an option `reset_behavior` that puts `behavior` back to the defaults at a `firmware` event, for AC66), `tests/fixtures/hue_syncbox.lua`, `hue_syncbox.json`, `syncbox_scenarios.json`, `docs/fakebox-design.md` (its event list), `tests/spec/fake_syncbox_spec.lua`, `syncbox_scenarios_spec.lua`, `syncbox_fixtures_json_spec.lua`, `tools/tests/test_fakebox_model.py`, `test_fakebox_scenarios.py` |
| **H** the probe | `tools/fakebox/conformance.py` (the restore ends with the box awake and re-seated on its wired input, never asleep on another input, and every `behavior` key at its first value: `plan_restore` and `c_powersave` today put it to sleep wherever it is; steps AM2 to AM6, AM8, AM13's box half, AM20, AM22, AM23, AM24, AM25 as opt-in steps), `tools/tests/test_fakebox_conformance.py` |
| **I** end to end and manuals | `tests/e2e/syncbox_e2e.lua` (`BR.hue_follow` stops with no `lamp_state`, as the real bridge; the fake bridge keeps each lamp's real output and its REST view apart, and a PUT to a streaming lamp changes only the view, as AF10, with an option for whether an event follows that change (N1, both runs); "no PUT ever asks for power save" replaces the bad-pair check; scenarios for the put-back with nothing asked, a Control4 command and a Hue change during the sync, Goodnight, a scene as the sync ends, the re-seat, the button put-back, a setting turned back on, an auto-sync stopped), `tools/e2e_syncbox.sh` if needed, `src/hue_syncbox/www/documentation.html`, `src/hue_bridge/www/documentation.html`, `src/hue_light/www/documentation.html` (a command to a syncing lamp), `docs/composer-checklist.md` (section V), `CHANGELOG.md`, `README.md` (its power-save line); runs `tools/check_doc_tabs.py`; starts after B to G land |
| **Coordinator** | this file; `src/hue_syncbox/driver.lua` (also the settings write's place in `route.on_read`, Forget Pairing's put-back, `OnDriverRemovedFromProject` and `OnDriverDestroyed` sparing its `final` request, Control4's last word in `tko.set`, `p:set_idle`), `src/hue_syncbox/driver.xml` (Power Save's description, the When Sync Ends By Itself help text for `Leave it`), `src/hue_bridge/driver.lua`, `src/hue_bridge/driver.xml` (After A Sync Ends help text), `src/hue_light/driver.lua` (F's snippet), `tests/spec/syncbox_driver_spec.lua`, `tests/spec/light_driver_spec.lua`, `tests/fixtures/ledger.lua`, `tools/build.sh` (no change expected), `CLAUDE.md`, `docs/README.md` (the index), `docs/status.md`, and the amendments of 2.6 in `docs/hdmi-sync-contracts.md`, `hdmi-sync-design.md`, `hdmi-sync-stage4-design.md`, `edge-cases-syncbox.md`, `syncbox-resync-design.md`, `syncbox-wirings-research.md`, `hdmi-sync-stage1-design.md`, `lights-design.md`, `zone-light-design.md`, `entertainment-areas-research.md`, `c4-lighting-guidelines.md`; the VM scripts of AM14, AM15, AM16 and AM26 (never shipped); integration |

Briefs are self-contained: the paths of this file and the documents it builds
on, the signatures of 16.2, the specs of 16.3 each agent owns, the facts of
1.2, the owner's answers of 2.1 with the readings R3 to R6 and the nearest
behaviours N1 to N7 of 2.2, and for C, E, F
and I the instruction to read the Control4 sources of section 12. `driver.lua` stays within the limits of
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
               soon,         -- (why) -> p:soon: the confirming reads of 4.4 and 4.7 (4.8)
               notify }      -- (what, ...): "say", text, attention; "status"
a:observe(model)             -- every good read, after the guard and the seat
a:failed()                   -- a read that brought no state (a silence is counted from these
                             --    only, never from the gap between two good reads, 4.4)
a:started(origin)            -- any Control4 start-type intent (4.6): wakes through the back-off
                             --    and a hold, and resets the back-off
a:room_off()                 -- Control4's Room Off (for the cec_usb window and the sink watch)
a:status() -> { state, class, reason, attention, offer, wakes_hour, last, next_ms }
                             -- state: "awake" | "waking" | "held" | "gated" | "backed_off"
                             --        | "unknown"  (no "ordered", "yielded" or "gave_up": AQ2)
a:reset(why)                 -- Forget Pairing, a new box, refused, wiring change
awake.C = { SILENCE_MS = 20000, CONTACT_GAP_MS = 10000, FIRMWARE_SETTLE_MS = 120000,
            OUTSIDE_SETTLE_MS = 10000, CEC_WINDOW_MS = 60000,
            BUDGET = 6, BUDGET_WINDOW_MS = 3600000, BACKOFF_MS = 600000,
            SINK_WATCH_MS = 30000, COALESCE_MS = 3600000 }
-- removed from the first draft: a:ordered(), YIELD_WINDOW_MS (AQ2)

-- syncbox/poller.lua (A)
poller.IDLE_MS = 60000        -- at rest, awake or asleep (4.8)
poller.AFTER_WRITE_MS = 30000 -- after any write, ON_MS (5 s) before IDLE_MS applies again
p:set_idle(flag)             -- the at-rest cadence (4.8); ignored while hurried, failing or
                             --    inside AFTER_WRITE_MS of a write

-- syncbox/seat.lua (C)
s = seat.new{ now, after, log, persist_get, persist_set, box_id,
              send,          -- (fields, tag, cb) -> through tko.set; tags { kind = "reseat",
                             --    step = "away" | "back" }, { kind = "input_fix" } and
                             --    { kind = "plan_stop" }
              cancel,        -- (kind) -> cancels its own queued writes
              hurry,         -- (ms or nil) -> poller:hurry, at most RESEAT_WAIT_MS
              wiring,
              target,        -- () -> n or nil, why: the input Control4 last selected (in a
                             --    session until the route changes; at rest until the next Room
                             --    On or Off), else Control4's input (8.1, 8.2)
              bound,         -- () -> { [n] = true }: the inputs with a Composer connection
              watching,      -- () -> "start" | "watching" | "rest" | "off" | "unknown": a session
                             --    through the box (start: no picture yet on this route); unknown
                             --    after a restart before Director routes (W23)
              plan,          -- () -> "sync" | "no_sync" | "off" | "unknown": Control4's plan, "off"
                             --    and "no_sync" only when positively known (8.4); behind a
                             --    receiver from the room's state (a Listen session is "sync")
              last_word,     -- () -> "start" | "stop" | nil: Control4's last word (8.4)
              resume,        -- (done) -> the route's own start (av's or follow's resume_now),
                             --    for a put-back whose move ended the sync (8.2)
              pending_input, -- () -> true while a Control4 input write is queued or in flight
              guard,         -- () -> state, confirming, plan ("sync" | other), origin
              notify }       -- "say", text, attention; "view"; "status"
-- removed from the first draft: allow_fix (AQ3 is decided)
s:contact()                  -- driver start or a contact after a silence: the next two contact
                             --    reads (4.7) are the baseline, never a move or a start (N7)
s:observe(model)             -- every good read, after the guard
s:at_risk(n) -> true | false -- 5.3
s:start_plan(fields, model) -> fields, after   -- the pre-flight's hook: the start's fields
                             --    (SR1 may split them) and "reseat" when SR0 re-seats after landing
s:before_wake(model, go)     -- keep-awake's hook: go() at once, or after SR1's selection showed,
                             --    never more than 8 s later; at rest SR1 selects only on a
                             --    receiver's second output with a room followed (R4, 4.3)
s:reseat_now(n, done)        -- the offered click
s:window() -> { away, back, until_ms } | nil    -- the guard's rung 2 and gate 4 (7.6); the
                             --    put-back ignores a move inside it (7.6, 8.2)
s:view(model) -> model       -- HDMI_INPUT held at the target during a re-seat
s:selected(n)                -- a Control4 input selection (8.2's target); ends a fight hold
s:status() -> { dark, dark_since, reseating, tries, at_risk, note, attention, offers,
                fixes, fight_held, plan_stopped }
-- removed from the first draft: s:switch_back (AQ3: no click, the put-back is automatic)
s:reset(why)
seat.RECIPE = "SR0"
seat.C = { NO_PICTURE_MS = 20000, NO_PICTURE_AT_RISK_MS = 10000, NO_PICTURE_READS = 5,
           RESEAT_AWAY_MS = 3000, RESEAT_WAIT_MS = 15000, RESEAT_TRIES = 2,
           RESEAT_GAP_MS = 30000, RESEAT_BUDGET = 6, RESEAT_BUDGET_WINDOW_MS = 3600000,
           INPUT_CONFIRM_MS = 1000, FIGHT_MAX = 3, FIGHT_WINDOW_MS = 60000,
           PLAN_STOP_CONFIRM_MS = 1000,
           HURRY_MS = 1000, BEFORE_WAKE_MAX_MS = 8000 }
-- removed from the first draft: INPUT_SETTLE_MS, INPUT_FIX_BUDGET, INPUT_FIX_WINDOW_MS (AQ3);
-- PLAN_STOP_GRACE_MS (8.4 reads Control4's last word, not a grace)

-- syncbox/state.lua (D): model.awake (4.1); model.picture = true | false | nil (specs not
-- "no signal" and videoSyncSupported true | specs "no signal" and the flag not true | no specs);
-- model.action, model.update = { auto, hour }, model.update_available (text or nil)

-- syncbox/guard.lua (D)
guard.new{ ..., constants = { LINK_GRACE_MS = 20000 }, seat_window = function() end }
-- tag kinds keep_awake, reseat, input_fix, plan_stop: ignored by written and landed;
-- origin "driver"
g:adopt("input_fix")         -- accepted in every wiring when wanted() names the box's source
                             --    and the box still syncs (else the seat's resume, 8.2)
-- the budget: a confirmed resume is taken off try_times; a failed try stays (section 9)
-- removed: g:intent() (8.4 reads Control4's last word, not the guard)

-- syncbox/av.lua, syncbox/follow.lua (B)
deps.preflight(go)           -- the driver's: go(model) once, with a read no older than FRESH_MS
                             --    (2 s), or the last read after PREFLIGHT_MAX_MS (3 s)
deps.start_plan(fields, model) -> fields, after    -- seat:start_plan
deps.started(origin)         -- awake:started; av and follow call it at every start they queue
av:session(), follow:session() -> { state = "start" | "watching" | "rest" | "off" | "unknown",
                                    plan = "sync" | "no_sync" | "off" | "unknown",
                                    selected = n or nil }   -- 8.2's session, target and 8.4's plan;
                                 -- selected: the input Control4 last wrote (in a session until
                                 -- the route changes, at rest until the next Room On or Off);
                                 -- behind a receiver a Listen session is "watching", plan "sync"
deps.selected(n)             -- the driver's: programming's Select HDMI Input and Get Ready
                             --    tell av or follow the input Control4 chose (8.2)
-- removed: av.ROOM_OFF_PROPERTY, av.LEAVES_PROPERTY, av.POWER_SAVE, the settings
-- dependency of follow, follow.POWER_SAVE, follow.DEFAULT_AT_ROOM_OFF, is_power_save

-- syncbox/programming.lua (E)
programming.VARIABLES: { name = "SYNC_READY", type = "BOOL", default = "0", volatile = true }
                       -- appended, the eleventh
programming.EVENTS.SYNC_READY = 16, SYNC_NOT_READY = 17
programming.CONDITIONALS: { name = "BOOL_SYNC_READY", label = "Sync Ready", kind = "BOOL",
                            var = "SYNC_READY" }
programming.COMMANDS: ... "Get Ready" appended; "Power Save" kept in its place, refused:
                       -- it sends nothing and says so (3.4)
programming.TEXT.power_save = { no = "Not done: %s stays awake; the driver no longer puts it in power save (#602)" }
p:ready(flag)                -- the driver's settled Ready (5.5): variable first, then the event
deps.started(origin), deps.get_ready(done), deps.selected(n)
-- removed from the first draft: deps.ordered() (AQ2)

-- syncbox/own.lua (E): the box's own automations, kept off (4.9)
o = own.new{ client, now, log, persist_get, persist_set, persist_delete, box_id,
             gated,          -- () -> true while 4.9's gates hold (firmware, take-over, a PUT out,
                             --    a Control4 write waiting)
             autosync_own,   -- () -> true on a second output with Follow Room None (W2, N4)
             notify }        -- "say", text; "attention", text or nil; "row", text
o:observe(model)             -- every good read: the first write, then re-assertion and back-off
o:record() -> { v, box_id, at, values = { ["inactivePowersave"] = 20, ["input1.linkAutoSync"] = 1,
                ... } } | nil
o:restore(done)              -- Forget Pairing: PUT the recorded values, read them, done(ok, text)
o:restore_blind()            -- OnDriverRemovedFromProject: one final PUT, no callback
o:row() -> text              -- the Input Switching row (C1.4)
o:reset(why)                 -- a new box id: its record starts at the next first sight
own.KEY = "syncbox_box_own"
own.BOX_WIDE = { "inactivePowersave", "cecPowersave", "usbPowersave", "hpdInputSwitch" }
own.PER_INPUT = { "cecInputSwitch", "hpdInputPortSwitch", "linkAutoSync" }
own.C = { SETTING_FIGHT_MAX = 3, SETTING_FIGHT_WINDOW_MS = 3600000,
          SETTING_BACKOFF_MS = 3600000 }
own.WHOLE_INPUT = false      -- true sends each input's whole object (AM25's fallback, 4.9)

-- syncbox/client.lua (E)
c:put(path, body, cb, { final = true })   -- cancels the request in flight and those waiting,
                             --    starts at once; c:cancel_all() spares it (4.9)

-- syncbox/offers.lua (E)
-- removed: OFFER_LET, OFFER_RESTORE and their labels ("Let Control4 choose inputs",
-- "Restore the box's input switching"); its record KEY is read once at load by own.lua for
-- the migration (4.9), then deleted. Kept: the wiring offer, OFFER_WIRING_RESTORE, OFFER_RESUME.
choices also list, from deps: "Re-seat HDMI n now" (seat), "Wake the box while the room is off
again" (awake's sink latch)
-- removed from the first draft: offers.AWAKE and "Switch the box back to HDMI n" (8.2 does it)

-- hue_bridge/bridge/entertainment.lua (F)
entertainment.RESTORE_UNBOUND_S = 12, PUT_SETTLE_S = 3
entertainment.RESTORE_FETCH = false   -- true: the restore GETs the lights first (PB1, N1; AM26)
entertainment.KEEP_COMMANDS = false   -- true: PB12-F (N3; AM26)
e:keeps() -> true | false    -- After A Sync Ends is Put the lights back (PB12 sends; PB5 refuses)
e:body(rid) -> fields        -- PB1's last word: the lights model under any PUT still in flight,
                             --    with the gradient points and the effect of PB3 (N2)
-- removed from the first draft: LATE_COMMAND_S, e:shown_state, e:command (PB6b, PB11 rewritten)

-- hue_bridge/bridge/lights.lua, zone_lights.lua (F)
-- HUE_STATE gains stream_keeps ("true" | "false") while streaming is "true" (PB12); for a zone
-- light while all its lamps stream

-- hue_bridge/bridge/hue_model.lua (F)
-- the normalised light gains gradient (its points) and effect, read only; HUE_STATE unchanged

-- hue_syncbox/driver.lua (coordinator)
-- tko.set keeps st.c4_word = "start" | "stop" | nil beside st.own_start (8.4)
```

Every entry is pcall-wrapped by the driver: a failure logs, falls back to
today's behaviour, and never breaks a read or a write.

### 16.3 Specs to add (each agent's own; examples, not a limit)

- **A:** a box in power save after Room Off is woken by one `{hdmiActive}`
  PUT and nothing else; an unknown state writes nothing; every class is
  woken (no order, no yield); an `outside` sleep is woken after 10 s and two
  asleep reads, every time; the seventh wake in an hour starts the back-off
  (one wake per 10 minutes, never a stop) and Attention names the class; a
  Control4 start wakes through the back-off and resets it; contact after
  25 s of failed reads waits for two reads 10 s apart, and a 60 s gap
  between two good reads is no silence; a build change waits 120 s;
  overheating blocks until it clears, then the wake goes; a take-over or a
  waiting Control4 write blocks; the sink watch latches and persists, and
  does not latch when the output read `linked` before the sleep; the bypass
  hold and the `cec_usb` hold in the display wirings, until the next
  start-type intent, none on a second output; the poller's 60 s idle
  cadence, awake or asleep, its 5 s window after any write, and the
  confirming reads asked through `soon`.
- **B:** Room Off sends `{syncActive=false}` in each wiring and `OFF` once
  landed; no code path sends `mode=powersave`, `hdmiActive=false` or
  `toggleHdmiActive`; a start from rest waits for a fresh read, zapping does
  not; the start's fields pass through `start_plan`; behind a receiver a
  source change and Resume Sync Now name Control4's input; `session()`
  reports `unknown` after a restart until Director routes, `off` only after
  a Control4 `OFF` or an off room, and `selected` follows every Control4
  input write (at rest until the next Room On or Off); behind a receiver a
  room that listens is a session with plan `sync` after `OFF` and after the
  source leaves the box, its target the receiver's connection.
- **C:** each clause of 6.1 and each row of 6.3; the debounce and the
  at-risk bound; the seat record across a wake on another input, a picture,
  a sleep, a restart; SR0 on a second output re-seats once after landing;
  the away input rules (unplugged unbound only; never a connected input); the
  back write after Room Off; the bounds (2 tries, 6 an hour); the input
  put-back during a session from an unplugged, a plugged, a linked and a
  connected input alike, after one confirming read, in each wiring; never
  inside the seat window or while a Control4 input write is out; programming's
  Select HDMI Input becomes the target, in a session until the route
  changes and at rest until the next Room On or Off; a button move that
  ends the sync is put back through `resume` and synced again; a refused or
  unlanded put-back counts as a fight move, and a refused target is not
  tried again on that model; the fight hold at the third move within 60 s,
  in a session and at rest, and its end at `selected` or a start; at rest
  on a second output with a room followed put back, under Follow Room None
  and in the display wirings not; no target, report only; nothing acted on
  at the two contact reads after `contact()`, a move after them put back;
  the plan stop after two reads while the plan is off or `no_sync` and the
  last word is not `start`, once per link, never while `unknown`; kept: a
  Start Sync with the followed room off, a Toggle Sync after `OFF` in line
  under `Leave it`, a Listen sync behind a receiver after `OFF`; HSB3
  reports only; the view holds `HDMI_INPUT`.
- **D:** the guard fix's four cases (section 9); `seat_window` accepted by
  rung 2; the four tag kinds ignored by `written` and `landed`; a resync
  with `linkAutoSync` 0 resumed by the guard; seven resyncs in ten minutes,
  each resumed and confirmed, all resumed; seven failed tries in ten minutes
  release `budget`; under `Leave it` a resync ends the sync; `g:adopt`
  refuses a box that no longer syncs; `model.awake` and `model.picture` for
  every combination; the `device` fields read.
- **E:** variable 11 appended and volatile; events 16 and 17 only on a
  settled change, never at the baseline; Get Ready wakes and selects, starts
  no sync; Power Save sends nothing and says so; `own.lua`: the first write
  turns off only the keys present and not 0, in one PUT, after two reads;
  nothing on, nothing sent; the record written once before the first PUT,
  never replaced (a re-assertion, a firmware reset); a key back on written
  again at the next read; the back-off after three in an hour; a 13 split
  into one PUT per key and the refused key skipped on that build; the gates;
  the migration of an inputs record; `restore` at Forget Pairing sends only
  recorded keys the box still has and that differ; `restore_blind` sends one
  `final` PUT without a callback; a PUT with no answer counts toward the
  back-off; nothing sent while a Control4 write waits; under W2
  `linkAutoSync` is never written, and setting Follow Room back to None
  puts its recorded values back; `WHOLE_INPUT` sends each input's whole
  object; another box id's record never applied; `offers.lua` no longer
  lists the two input-switching choices. `client.lua`: a `final` request
  cancels the one in flight and those waiting, starts at once, and survives
  `cancel_all`.
- **F:** PB1 to PB14 each, among them: every streamed lamp put back though
  its REST view already reads its last word; the body is the view at the
  restore, with a PUT still in flight on top; nothing asked during the
  stream gives the state from before it; a Control4 command and a REST change
  from Hue during the stream both win, the later field by field; a bare off
  though the view reads off; a never-streamed lamp untouched; a change after
  the lamp read normal drops its put-back (PB13), unless the area applies an
  end state of its own; a scene recalled during the stream goes back per
  lamp; the 12 s wait for an unbound area; with `RESTORE_FETCH` the restore
  GETs the lights once and sends what it reads, a PUT in flight on top;
  a gradient lamp's points and an effect carried while nothing was asked of
  its colour, and not after a colour was asked; `HUE_STATE` carries the view
  and `stream_keeps`, for a light and for a zone light whose lamps all
  stream; under As Hue decides a command to a streaming lamp is refused as
  today; with `KEEP_COMMANDS` (PB12-F) a refused command is kept and merged
  over the view at the put-back.
- **G:** the fakes gain SB130 to SB137 and the options `stuck_input`
  (SB132), set per scenario, off by default, on in the house's second-output
  scenarios, and `reset_behavior` (AC66); scenarios for the stuck start, the
  re-seat, the button, the idle timer at 1 minute, the Hue-app off, a
  setting turned back on, a firmware event that resets `behavior`, and a
  per-input partial `behavior` PUT (merged, as 4.9 assumes).
- **Coordinator:** the driver spec: both rows gone; Room Off in each wiring;
  the wake at start after two reads; the settings write at the same reads;
  Forget Pairing puts the box's own values back before the registration
  goes; `OnDriverRemovedFromProject` sends the blind restore and
  `OnDriverDestroyed` does not cancel it, a read in flight or not; Power
  Save refused; Status and Last Action texts of 4.10, 6.4, 8.2 and 8.4;
  Ready settled; `tko.set` exemptions for the four tag kinds, and Control4's
  last word (`start` after each start-type write named in 8.4, `stop` after
  a stop, Room Off or a route to a no-sync plan, untouched by an input-only
  write or a driver tag); `p:set_idle` per 4.8; a driver built with the
  fakes never sends power save. The bridge driver spec: a held lamp's hold
  goes as one state PUT at the stop's level, no `dimming_delta`. The light
  driver spec: with `stream_keeps` true a command to a syncing lamp, and to
  a zone light whose lamps all stream, is sent and Last Action reads `Kept
  for after the sync ...`; with false it is refused as today.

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
  text; the Input Switching row's `Kept off by Control4`), C1.5 (Sync Box
  Settings: the two input-switching choices gone, the re-seat and the sink
  latch choices added; Forget Pairing puts the box's own values back before
  it deletes the registration), C1.6 (Get Ready; Power Save refused), C1.7
  (events 16 and 17), C1.8 (the conditional), C1.9 (the eleventh variable),
  C2 (the cadence of 4.8 in place of its Polling line; `behavior` written by
  the driver itself, 4.9; the state model's `behavior` row reads all seven
  keys; the plan stop), C3 (`awake.lua`, `seat.lua`, `own.lua`), C4 (`OFF`,
  `DISCONNECT_OUTPUT`, the pre-flight, the input put-back, its last
  paragraph), C6 and C7 (the last word, `stream_keeps` for lights and zone
  lights, commands to a streaming lamp sent under Put the lights back).
- `docs/lights-design.md` and `docs/zone-light-design.md` (coordinator):
  `HUE_STATE`'s `stream_keeps`; a command to a streaming lamp, or to a zone
  light whose lamps all stream, sent under Put the lights back.
- `docs/hdmi-sync-stage4-design.md` (coordinator): §1 item 4 and §5 point
  at 4.9 (the box's own settings kept off by the driver).
- `docs/syncbox-behaviour.md` (agent G): SB63 and SB121's notes point at
  AC65 and AC66; the partial per-input object of SB60 marked [assumed until
  AM25].
- `docs/c4-lighting-guidelines.md`: the notes of section 12.
- `docs/composer-checklist.md` section V (agent I): the rows gone, Room Off
  leaves the box awake, the two input-switching choices gone, the new
  choices, events, variable, conditional and command, Power Save refused,
  AM18's checks.
- `docs/status.md` ("Now"), `docs/README.md` (this file in the index of
  `docs/`, not the front page: it is a design contract), `README.md` (its
  power-save line).
- **The #603 contract** (`docs/syncbox-levels-design.md`, on
  `design/syncbox-levels-603`, not this branch; its writer, briefed by the
  coordinator) is stale against this revision in four places: its tag
  table lists "#602's three" kinds, now four with `plan_stop` (7.5); it
  counts Power Save as a Control4 stop, which is now refused (3.4); its 3.7
  says the wake is the only write at start, and the settings write rides the
  same reads (4.7); its 3.5 relies on the box's own restart of a sync after
  a resync (its LF8) and on the box's auto-sync (its line 179), which is now
  kept off (4.9, section 9). It also reads the plan stop's test (Control4's
  last word, 8.4) and the 60 s cadence at rest (4.8).
- The Documentation tabs (agent I): on the box, rest awake, keep-awake and
  its texts, the box's own automations kept off by the driver and put back by
  Forget Pairing (Forget Pairing before deleting the device), Power Save
  refused, Ready and the dealer's gate (and that a Navigator pick cannot be
  held), the no-picture texts and the re-seat, the input put-back during a
  film (a person's pick on the box is undone), the plan stop (a Control4
  start is never stopped), `Leave it` after #602, Follow Room None keeping
  the box's auto-sync, the LED; on the bridge, the put-back rules (the last
  word), As Hue decides; on the light, a command to a syncing lamp is kept
  for after the sync.

### 16.5 The CHANGELOG line

Under `## Unreleased` (agent I), and the 2.0 lines that say Room Off puts
the box in power save, or that commands to a syncing lamp are not applied,
are edited in place (they are unreleased). Written to the owner's answers
of 2026-12-04:

```markdown
- The Hue Sync Box now rests awake in every wiring and Control4 runs it:
  Room Off stops syncing and keeps the picture, and the driver never puts
  the box in power save (a box woken from power save on another input could
  sync with no picture). The At Room Off and When The Source Leaves The Box
  properties are gone; an install that had Power save selected now stops
  syncing at Room Off. Once the box is paired the driver turns its own
  automations off and keeps them off for as long as the box is in the
  project (its idle, CEC and USB power save, its CEC and hot-plug input
  switching, its auto-sync), turning one off again whenever it comes back
  on; Forget Pairing puts the box's own settings back, so run it before
  deleting the device. "Let Control4 choose inputs" and its Restore are gone
  from Sync Box Settings, since the driver now does it by itself. The
  programming command Power Save is kept for old programming but does
  nothing, and says so. A box that sleeps anyway is woken (within limits it
  states on Last Action); its Powered On and Power Save events follow those
  sleeps and wakes. While Control4 watches or listens through the box, an
  input someone else selects (the box's button, the Hue Sync app) is
  switched back at once, and a sync Control4 did not ask for while the room
  is off is stopped (a sync Control4 started is never stopped). With the
  box's own auto-sync off, the Resume Guard brings a sync back after every
  HDMI resync, and a resume that holds no longer counts toward giving up;
  When Sync Ends By Itself = Leave it now lets a resync end the sync; a box
  on a receiver's second output with Follow Room None keeps its own
  auto-sync. At rest the box is read once a minute, and at once on the Hue
  Bridge's word that a sync started or stopped. Before a sync starts the
  driver checks the box (awake,
  on the input Control4 connects) and fixes what is off; it cannot hold back
  the receiver or the TV, so programming gets a Sync Ready variable, Sync
  Ready and Sync Not Ready events, a Sync Ready conditional and a Get Ready
  command for scenes that want to wait. A sync with no picture now shows on
  Status, and the driver re-seats the input (another input for 3 seconds,
  then back) within limits. The Resume Guard no longer takes a stop for an
  HDMI resync when the sync never had a picture. With After A Sync Ends =
  Put the lights back, the last word now wins: a Control4 command to a lamp
  that syncs with the TV is kept by the Hue Bridge and applied when the sync
  ends, as is a change made in the Hue app or by a Hue automation, and the
  light's device shows a Control4 command at once; with nothing asked the
  lamp goes back to its state from before the sync, a gradient's colours
  included. The bridge now puts every lamp that
  streamed back every time (it skipped a lamp whose Hue view already
  matched, which then kept the TV's last colour) (#602).
```

## 17. Order, release and done

1. This contract on the branch; the PR opened with "Closes #602" at the first
   integrated commit; the `question` issue with AQ1 to AQ5 (#606, answered
   2026-12-04, the readings of AQ4 and AQ5 confirmed and LQ1 decided the
   same day; the readings R3 to R6 and the nearest behaviours N1 to N7
   posted there for the owner's look).
2. **Before the code that depends on them:** AM1 to AM6, AM14, AM24 to AM26
   (about fifteen minutes of the VM probe, a few of them with the owner for
   the receiver and his eyes on the lamp). The build does not wait for
   them: agent C builds SR0 first, SR1 and SR2 behind `seat.RECIPE`; agent E
   builds the per-input write as 4.9 assumes, with the whole-object fallback
   behind `own.WHOLE_INPUT`; agent F builds PB12 with PB12-F behind
   `KEEP_COMMANDS` and PB1 with the restore's GET behind `RESTORE_FETCH`.
3. **Wave 1**, in parallel: A, B, C, D, E, F, G, H (the signatures of 16.2
   are fixed here, so none waits for another's interface). **Wave 2:** I,
   once B to G have landed. The coordinator integrates `driver.lua`,
   `driver.xml` and the bridge driver meanwhile.
4. `tools/check.sh` (end to end included) and `tools/build.sh` pass; five
   packages build. A dev build goes to the house only through
   `serve_install.py` for the measurements that need the driver (AM7, AM17,
   AM28, AM29).
5. **Release:** a prerelease `v2.0-beta.7` with the CHANGELOG line. No
   `<capabilities>`, proxy or connection change, so no controller reboot
   [assumed: AM18]; the brief names what to read afterwards (the rows gone,
   the new items).
6. **Done**, on the house: Room Off leaves the box awake in passthrough; the
   box's own automations read off after the first reads and are off again
   within one read after the Hue Sync app turns one on; a sleep is woken at
   the read that shows it (within a minute at rest; an `outside` sleep about
   10 s after that) and said; Power Save from programming does nothing and
   says so; a button press during a film is switched back within about 3 s;
   a sync the box starts by itself with the room off is stopped, and one
   Control4 started is not; at rest the box is read once a minute; a Room On
   after the button moved the box gives a picture; a start into an input at
   risk ends with a picture without a person (re-seat said on Last Action);
   a dark sync shows on Status within 20 s; a Hue-app stop of a dark sync is
   released `unexplained`; every Room Off puts the lamp in its last word
   (its pre-sync state when nothing was asked; Goodnight's off; a Control4
   or Hue change made during the film); the Hue Light device shows that last
   word while the lamp streams.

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
- **A sleep path of any kind** (a property, a honoured Power Save, a
  schedule): refused by the owner (AQ2) until a reason "that solves a
  problem rather than creates one" is found.
- **A dealer property for the input put-back or the settings**: the owner's
  "no questions" (AQ3) and "maintained throughout the lifespan" (AQ1).
- **`ledMode`**, `/ir`, `/presets`, the firmware actions, Bluetooth, the
  bridge link, the picture settings (4.9).
- **Persisting the bridge's captures** (PB10): under the last word the
  bridge's own view survives a reload, so only the keep-window gap is left.
- **The Hue Bridge's automation audit** (#280): it keeps its click; AQ1 and
  AQ5 are about the sync box's own settings.
- **Healing by the box** (`linkAutoSync` as an intent, the resync design's
  section 17): moot, since the box's auto-sync is kept off (4.9) except
  under W2 (N4), where Control4 holds no intent.
- **The parked measurements** of section 14; HSB1 and in-line testers.
- Several bridges, cameras, standalone boxes (O2).

## 19. How the research conflicts were settled

| Conflict | Settled | Why |
|---|---|---|
| The box's power-save settings: a default-Yes property (sleep paths) against one offered click (inventory, lifecycle, both critiques) | offered, AQ1; **re-decided 2026-12-04 by the owner: the driver turns them off by itself (AD6)** | then: rule 5 and B24; now: Control4 is the orchestrator |
| Re-applying them on drift | FORBIDDEN; **re-decided 2026-12-04: AUTOMATIC, for the box's whole deployment, with a back-off (4.9)** | then: a later manual change in the Hue app must win; now: "maintained throughout the lifespan" |
| A "Keep The Box Awake: No" property | not built, AQ2; **2026-12-04: no sleep path at all (AD7)** | it would bring power save back as a supported mode and double the test matrix |
| The last word (2026-12-04, AQ4): the bridge driver keeps refused Control4 commands and merges them, or Control4's commands are sent and the bridge's own view holds every word | the bridge's view (PB1, PB12), the merge as PB12-F behind a constant | the bridge already keeps the last word field by field for every source, Hue Scene recalls included, and keeps it through a reload; one PUT measured (AF10), the rest by AM26 |
| AQ5's stop (2026-12-04): every time, or once per link | once per link (8.4, R3) | the box's auto-sync fires on a link (SB73); a start again on the same link came from something else, likely a person |
| The plan stop's test (reviews, 2026-12-04): "the guard holds no intent and no Control4 start in the last 10 s", or Control4's last word | Control4's last word (8.4) | the guard releases a Control4 start whose plan reads off and holds none under `Leave it`, so the first test stopped Control4's own starts |
| `linkAutoSync` off everywhere, or left alone where nothing else starts the box (reviews, 2026-12-04) | off, except under W2 (N4); `Leave it` changes meaning (N5); both for the owner's eye | AQ5's "turn all those things off"; under W2 Control4 plans nothing, so off would leave the box inert |
| The guard's budget with auto-sync off: unchanged, or failures only | a confirmed resume is off the budget (section 9) | every resync became a try, so a source that changes format often would give up |
| Writes at the contact reads (reviews, 2026-12-04) | the wake and the settings only; the input and the sync seen then are a baseline (4.7, N7) | W15 forbids replaying the room at start; nothing Control4 saw move |
| The device's view of a streaming lamp: assumed from AF10, or a GET at the restore | built both ways behind `RESTORE_FETCH`, chosen by AM26 (N1) | AF10 measured the REST view, not the event stream; D21 and L6 say Hue reports nothing for a streamed lamp |
| A gradient lamp under "always send" | the body carries its points and effect while nothing was asked of its colour (N2) | the house lamp is a gradient strip; one colour would flatten it at every sync end |
| The blind restore at a delete: through the client's queue, or a final request | a final request that cancels the one in flight (4.9) | `OnDriverDestroyed` cancels the queue, and a read may be in flight |
| The input outside a session (2026-12-04; the owner spoke of sessions only) | put back on a receiver's second output; nothing at rest in the display wirings (R4) | invisible on a second output; a switch at rest could reach the TV in the display wirings (AR9) |
| Power Save redefined as "stop syncing, stay awake" (inventory D1) | rejected | a command named power save must not do something else |
| Remove the rows, or only the item with a migration | remove the rows | one item left serves no purpose; no undocumented stored-item behaviour, no `UpdateProperty` migration |
| The wake recipe for a box asleep elsewhere (four versions) | SR0 as shipped, SR1 and SR2 behind a constant, chosen by AM3 to AM6 | none of the proposed sequences ran; the data does not blame the wake PUT itself (the input in the PUT, 2.5 s and 20 s later all failed alike). AR2 keeps `hdmiSource` out of the keep-awake wake for AR2's own reason (a wake is a wake; SR1's selection is its own earlier PUT), not for that one |
| `woke_elsewhere` (sleep paths) and `reseat_pending` (lifecycle) | one seat record (5.3), persisted per box id, the union of H-a and H-b | the same flag; conservative until AM4 |
| Input correction: at once (no picture), after 15 s (lifecycle), report only (sleep paths) | 15 s, only away from unplugged and unconnected inputs, under AQ3; **re-decided 2026-12-04 by the owner: at the first confirmed read, whatever the other input holds, with a fight bound (AD8)** | then: O4 is the owner's, a person stepping through inputs must reach HDMI 3; now: "change it back no questions" |
| A target from "the input last seen with a picture" or "HDMI 1" | FORBIDDEN | Control4's connections are the source of truth (8.1) |
| The away input "else any other" | unplugged and unconnected only; plugged offered; connected FORBIDDEN | PP 116/_1 |
| Idle cadence 5, 10 or 30 s | 10 s; **re-decided 2026-12-04 by the owner's polling constraint: 60 s, events first (4.8)** | then: halves the load; now: no rule at rest has a deadline (the pre-flight reads fresh, the bridge's area event reads at once), and Online's five-minute rule still gets four reads |
| Wake budgets (three versions) | 6 an hour overall; yield only after unexplained repeats; the idle timer always woken; **2026-12-04: no yield, no give-up; past 6 an hour a back-off of one wake per 10 minutes (AD7)** | the owner's "make sure it's awake", and AQ2's "no" |
| "One read in three timed out" (sleep paths) | about 4 % (5 in about 150 s) | the box's log |
| `linked` lags specs "3 to 4 s" | 2.7 to 5.9 s (n=9) | the box's log |
| `cecPowersave` in two offers | moved to the awake offer, with a migration of an existing record; **2026-12-04: one module (`own.lua`) and one record for every automation key, the inputs offer's record migrated into it (4.9)** | one writer per key; a beta house's values from before its click still go back at Forget Pairing |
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
[`lights-design.md`](lights-design.md),
[`zone-light-design.md`](zone-light-design.md),
[`simplify-research-compat.md`](simplify-research-compat.md),
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md),
[`fakebox-design.md`](fakebox-design.md),
[`offline-design.md`](offline-design.md),
[`driver-locals-design.md`](driver-locals-design.md),
[`composer-remote.md`](composer-remote.md),
[`composer-checklist.md`](composer-checklist.md),
[`hue-automation-audit-design.md`](hue-automation-audit-design.md); issues
#280, #514, #557, #586, #598, #602, #606 (the owner's answers).
