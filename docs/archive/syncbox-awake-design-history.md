# syncbox-awake-design: history

Sections moved out of [`syncbox-awake-design.md`](../syncbox-awake-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 1. The problem and the evidence

### 1.1 What the owner saw

On the house's box (a Hue Play HDMI Sync Box 8K, HSB2, firmware 3.6.0, on a
receiver's second, mirror, HDMI output; box input 1; the box's own HDMI
output not connected; one entertainment area with one gradient lightstrip):
the box and the Hue app said sync ran while the lamp was black, very dim
white, or frozen. #598 records three faults behind it. Two are ours (the
bridge driver's put-back); the third is the box: woken from power save while
it sat on another input, it syncs with no picture.

### 1.2 What was measured (2026-12-03 and 2026-12-04)

**2026-12-03.** Starts, receiver on and playing unless noted. Times are from the box's own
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

**2026-12-04, 01:25 to 01:42** (VM probe, the house box on the receiver's
second output, receiver playing 4K60 Dolby Vision; "power save on input n"
is `{"hdmiSource": n}`, 4 to 5 s, `{"mode": "powersave"}`, 30 s; "the start"
is `{"mode": "video", "syncActive": true}`; picture is non-zero specs and
`videoSyncSupported` true; every time is the log's, one clock, counted from
the PUT named; the script's own waits show there about a second longer):

| Id | Sequence | Result |
|---|---|---|
| AM1 | read only | AF15 |
| AM2, AM22 | power save on input 1; `{"hdmiActive": true}` alone; 22 s; the start [house #602 01:26:16 to :39] | passthrough on input 1 at the first read (0.6 s); specs 5.4 s, `linked` 8.6 s after the wake; the box synced by itself at 13.0 s (`linkAutoSync` 1); the start's first read 1.7 s later shows the picture |
| AM3 | power save on input 2; `{"hdmiSource": "input1"}` while asleep (200; the box stays asleep and reads input 1); the wake; the start [01:26:56 to 01:27:52] | **no picture** in 15 s |
| AM4 | power save on input 2; the wake; 4 s; input 3; 4 s; input 1 and the start [01:28:27 to 01:29:20] | **no picture** in 15 s |
| AM5 | power save on input 2; one PUT wake, input 1 and start; 2 s later input 2 for 3 s and back [01:29:57 to 01:30:52] | **no picture** in 20 s |
| re-seat after AM3, AM4, AM5 | input 2 for 4 s by the log, then input 1 [01:27:54, 01:29:22, 01:30:54] | **no picture** in 20 s, three times |
| AM20 | stuck by the one-PUT start; input 2, then input 1 after 1 s and after 2 s by the log (the script's away 0 s and 1 s) [01:32:08, 01:33:08] | picture after 5.7 s and 5.8 s |
| re-seat | stuck by AM3's sequence (the selection while asleep), input 2 for 4 s, back [01:38:40, 01:42:03] | picture after 5.7 s, twice |
| AM23, the cure | stuck on input 1, by the one-PUT start (three runs) or by the wake, input 3, input 1 and the start (two), for 10 to 12 s; `{"mode": "powersave"}`; 3 to 4 s; `{"hdmiActive": true}` alone; 2 to 3 s; the start [01:34:09, 01:36:21, 01:37:31, 01:39:43, 01:40:53] | **picture 2.4 s after the start, 5 runs of 5**: 5 s after the wake, 8 to 9 s after the power save; the sync stopped 6 to 7 s, from the power save's PUT to the start's |
| LM1 (#603) | in video mode `{"game": {...}, "music": {...}}`, then the one levels PUT with all three modes and brightness [01:34:27, 01:34:32] | both taken (SB47 holds) |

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
| AF8 | The Hue app's "off" put the box in power save; a wake 11 s later on the same, wired input repaired a box that had synced with no picture | [house #598 21:57:04, 21:57:14], n=1; repeated five times of five on 2026-12-04 (AF20) |
| AF9 | An ordinary resync (24 to 60 Hz, HDR to Dolby Vision) goes to `passthrough` with specs `0 x 0` for 6 to 11 s, then the box syncs again by itself (the house box's auto-sync) | [house #598 22:10:34 to :40, 22:14:23 to :34, 21:59:04 to :11] |
| AF10 | The bridge: a stream's start and stop carry only `mode`; the area's status comes first and the lamp's `mode` about 1.0 s later; no end-state report follows a stop; after a stop the lamp keeps the last streamed frame until a command reaches it; a PUT to a streaming lamp answers 200 and changes only the REST view | [house #598: starts 21:41:24, 21:56:01, 22:10:40; stops 21:40:37, 21:53:14, 22:10:49; PUT 21:49:55] |
| AF11 | With a 1 s VM poll, the driver's poll and the Hue app all reading the box, 5 TLS handshakes timed out in about 150 s (about 4 %) | [house #598 22:26 to 22:28]; a failed read is not "asleep" |
| AF12 | The Resume Guard held two deliberate stops from the Hue app as resyncs (`held as a resync (link)`), because the input had never read `linked` during that sync | [house #598 21:53:15, 21:56:54] |
| AF13 | After the box's button moved the input, the driver logged the change and did nothing; Status kept `Video, …, brightness … %` | [house #598 22:04:43] |
| AF14 | The house box's wiring reads `second_output` (`soloMode` 1, `arcBypassMode` 0, AF15): the driver's Follow Room writes at Room On (21:41:24, 22:14:04) come only from `follow.lua`, which acts only on that wiring [code: `syncbox/follow.lua` header; `syncbox/state.lua:490-497`] | the wiring [house #602 AM1]; the writes inferred |
| AF15 | The house box's own settings: `inactivePowersave`, `cecPowersave`, `usbPowersave`, `hpdInputSwitch` and `arcBypassMode` 0, `soloMode` 1; on input 1, the wired input, `linkAutoSync` and `cecInputSwitch` 1 (0 on the others); `device.action` reads `none` at rest; auto-update on | [house #602 AM1, read only] |
| AF16 | `{"hdmiActive": true}` alone wakes a box in power save into passthrough on its input (the first read, 0.6 s); on the input it slept on, receiver playing, specs 5.4 s and `linked` 8.6 s after the wake; with that input's `linkAutoSync` 1 the box then syncs by itself (video, 13.0 s after the wake) | [house #602 01:26:16 to :29, AM2, AM22]; SB34 on hardware |
| AF17 | `hdmiSource` sent while the box sleeps answers 200, the source reads the new input and the box stays asleep (SB39's unverified half); woken on that input and started, the box syncs with no picture: an input selected while asleep is not the input the box slept on | [house #602 01:27:26 to :52, AM3; the same setup at 01:38:22 and 01:41:45] |
| AF18 | After a sleep on another input, every route to input 1 tried gave a sync with no picture at first: the selection in the wake PUT, 2.5 s or 20 s after the wake, while asleep (AF17), as the second switch after the wake (through input 3), and the one-PUT start followed at once by input 2 for 3 s and back: 12 starts of 12 on 2026-12-04 and the four of 2026-12-03 | [house #598 22:16:46, 22:21:19, 22:29:43; 21:41 inferred, U3]; [house #602 AM3, AM4, AM5 and the nine setups of AM20, AM23 and the later runs] |
| AF19 | The re-seat (another input for 1 to 4 s, then back) on a box stuck as AF18: a picture 4.4 to 6.8 s after the box was back in 4 runs on 2026-12-03 and 5.7 to 5.8 s in 4 on 2026-12-04 (8 in all; 1 s away as good as 3 or 4 s, AM20; 7 to 10 s from the away write); no picture in 20 s in 4 runs, all on 2026-12-04 and each right after an AM3, AM4 or AM5 sequence. No rule separates them: AM3's setup was re-seated in vain once and with a picture twice later | [house #598, 1.2's remedies]; [house #602 01:27:54, 01:29:22, 01:30:29, 01:30:54 (none); 01:32:08, 01:33:08, 01:38:40, 01:42:03 (picture)] |
| AF20 | **The cure**: a box stuck with no picture on input 1 for 10 to 12 s (by the one-PUT start three times, by the wake, input 3, input 1 and the start twice), then `{"mode": "powersave"}`, 3 to 4 s, `{"hdmiActive": true}` alone, 2 to 3 s, the start: a picture 2.4 s after the start, 5 s after the wake, 8 to 9 s after the power save, 5 runs of 5. Every wake of a box that went to sleep while it was **awake on** the wired input brought the picture: 10 of 10 in the #602 comment's tally (five ordinary starts, five cures), nine of them traced here: the five cures, AM2, 1.2's 22:14:04 and 22:32:12, and AF8's Hue-app sleep and wake at 21:57:14 (a stuck box repaired: the cure by another hand rather than an ordinary start). Not measured: the cure on a box stuck by a selection while asleep (AF17; those runs were healed by the re-seat, AM32) | [house #602 01:34:09, 01:36:21, 01:37:31, 01:39:43, 01:40:53]; AF8 |
| AF21 | In video mode the box takes `{"game": {...}, "music": {...}}` for modes it is not in, and the one levels PUT with all three modes and brightness | [house #602 01:34:27 to :35, LM1]; SB47 holds; the #603 contract's |

### 1.3 What the evidence does not settle

- **U1, the rule behind the stuck input** (re-measured 2026-12-04). On
  2026-12-03 two rules fitted every run: **H-a**, the first input switch
  after any wake is lost; **H-b**, an input other than the one the box woke
  on links only the second time the box is switched to it from another
  input. Both are refuted: H-a by AM4, where input 1 was the second switch
  after the wake and had no picture; H-b by AM5 and by the re-seat after
  AM4, where the second switch to input 1 had none either; and AM3 shows
  that the input the box *reads* at the wake is not what counts (AF17). The
  rule itself stays unknown. What the measurements do show, and all the
  driver needs: a wake gives the picture on the input the box was **awake
  on** when it went to sleep (AF20, 10 of 10); every route to another input
  after a sleep failed at first (AF18, 16 of 16); a re-seat afterwards
  worked 8 times in 12, with no rule found for the 4 failures (AF19). The
  two "awake box links at once" runs of 2026-12-03 fit: at 22:09:25 the box
  went back to the input it had slept on and had had a picture on since the
  wake, and at 22:28:34 to an input a re-seat had already given a picture
  since the wake. What is not measured: a box that woke on the input it
  slept on with no signal, left it and came back (5.3 counts that input at
  risk), and a cure on a box that had sat on B for less than the 10 to 12 s
  of AF20's (AM30). So the seat record keeps the input the box slept on
  (5.3), the remedy is the one sequence that never failed, a sleep and wake
  on the wired input (section 7), and the no-picture watchdog (section 6) is
  the safety net.
- **U2, where it applies.** One HSB2 on firmware 3.6.0, on one receiver's
  mirror output. In the stuck state the input reads `plugged` (+5 V
  present) and gets no signal, so the receiver's output-2 handshake may be
  the cause rather than the box (the owner suspected the mirror port); the
  runs of 2026-12-04 do not tell the two apart either. In line, behind a
  receiver, HSB1 and HSB3 it is [assumed: unknown], and so is whether the
  cure works there. The fakes carry it as an option per scenario, not as a
  rule of every box (16.1, agent G).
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
  by up to 2 to 3 s. Every constant here comes from the box's log, except
  the cure's (`CURE_SLEEP_MS`, `CURE_START_MS`), which come from the probe's
  log of 2026-12-04 on the VM's clock (3 to 4 s and 2 to 3 s between the
  PUTs, where the script waited 3 s and 2 s; AF20).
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

### 2.6 Rules and rows this contract amends

The coordinator writes a dated pointer to this contract at each; history
stays as written.

| Where | Today | Becomes |
|---|---|---|
| `hdmi-sync-design.md` O6, 5.2 ("OFF ... puts the box in power save"), 5.3, 3.2 ("power (wake, power save)"), 5.8 (a followed room's power "drive[s] sync start, mode and power save"); contracts C1.4 (two rows), C4 (`OFF`, `DISCONNECT_OUTPUT`) | Room Off puts the box in power save by default | AD1: Room Off and a leaving source stop syncing; both rows removed (3.2); power is a wake only, Power Save is refused (3.4); the driver's only power save is the cure's few seconds (R7, 7.4) |
| `edge-cases-syncbox.md` I2, I3, I5, recommendation 7, open question 6 ("stop syncing and put the box in power save") | the TV's off leaves the box asleep; one write wakes and selects; Room Off powers the box down | section 4 wakes it; the one-write wake plus input is the measured stuck recipe, and so is every other route to an input after a sleep on another (AF18, 5.3); Room Off stops syncing |
| `edge-cases-syncbox.md` C14; `syncbox-wirings-research.md` W15 | nothing sent at start; "waking ... the box at start" forbidden | nothing at start **except the wake and the settings write**, after the identity check and two reads (4.7, 4.9), by the owner's decision; what those reads show is the baseline, not a move to undo (8.2, 8.4, N7). W23 and I15 stand as written for a contact after a silence |
| `syncbox-resync-design.md` rule 5 ("never wake a box on a read"), row S7 ("wake blind; write the idle timer") | | scoped to the guard: the guard still never wakes, writes `behavior` or resumes after a sleep; keep-awake and the cure are separate owners with their own rules (section 4, 7.4), and `own.lua` writes the idle timer by the owner's decision (AQ1, 4.9) |
| `syncbox-resync-design.md` S10 (auto-sync against an off plan: not guarded) | | decided (AQ5, confirmed): the box's auto-sync is turned off (4.9) and a sync whose last Control4 word is not a start is stopped once per link (8.4, R3) |
| `syncbox-resync-design.md` S17 (a sync `linkAutoSync` started on the plan's source is kept) | | unchanged, and rarer: `linkAutoSync` is off (4.9) except under W2 (N4), so after a resync the guard's own resume brings the sync back, not the box (section 9) |
| `syncbox-resync-design.md` rows R8 and K5 (at 6 tries in 10 minutes, release `budget`), section 9 of this file | a resync the box heals itself is `healed`, not a try | a resume that is confirmed is taken off the budget; one that does not land or fails inside `CONFIRM_MS` still counts (section 9) |
| `syncbox-resync-design.md` K21 and the property row of its section 8 ("Leave it" is "today's behaviour exactly"); the When Sync Ends By Itself help text in `driver.xml` | the box's auto-sync heals a resync under `Leave it` | `Leave it`: a resync ends the sync and nothing resumes it, since the box's auto-sync is off (N5); the help text says so |
| `syncbox-resync-design.md` rung 4 | a missing link is evidence | only once a picture was seen, or while the sync is young (section 9) |
| `syncbox-resync-design.md` rung 0 (a sleep releases `power`), the HOLDING rows (Sync Interrupted, `SYNC_INTERRUPTED`), `HOLD_MS`, the storm and the budget | | inside the seat module's cure window (7.6) a sleep and a stop are the driver's own: no release, no classification, no event, no count; the guard holds silently, as a provisional hold does, and is ARMED again when the sync returns (section 9). A window that closes with no sync leaves the guard no hold time (`HOLD_MS` counted from the cure's sleep): one resume at once, then SUSPENDED (section 9) |
| `syncbox-resync-design.md` 7.5 (`keeping` true while the guard is ARMED or HOLDING) | | also while a cure window runs, with or without a guard intent (7.6) |
| `hdmi-sync-design.md` 5.3 and contracts C1.9 (a manual change holds "until the source changes or sync stops") | | a cure's stop, inside its window, is no sync stop: a hand-set hold stays, and the cure's start carries the levels the box had (7.4, 7.6). **Superseded 2026-12-04 in its hold** (#603, [`syncbox-levels-design.md`](../syncbox-levels-design.md) LD1 to LD3, LC37): the periods and their holds are removed; the cure's start still carries the levels the box had, and the session's levels are never written inside a seat window or while a remedy runs (its 3.2, 3.8) |
| `syncbox-wirings-research.md` W2 ("On a second output the box runs on its own settings (its auto-sync)") | | stands for `linkAutoSync` (N4): under W2 it stays the box's own; the box's other automations are kept off there too (4.9) |
| `edge-cases-syncbox.md` rule 4, I1, open question 3 and recommendation 5 ("no switch back"); design O4 ("never switches back") and 5.2 ("the driver never switches back ... handing inputs to Control4 is offered"); contracts C4's last paragraph (the box's own changes "reported only"); `syncbox-resync-design.md` rule 2 ("the one exception", "never overrules an outside choice"), row S12 (Never: "switch back"; release `input_changed`) and rung 2's row, and the header of `follow.lua` ("acts on nothing the box does by itself"), which rule 2 names | | reversed by the owner (AQ3): during a session an input Control4 did not select is put back at once, whatever the other input holds, in every wiring (8.2); the guard's `input_changed` release is followed by the put-back and `guard:adopt("input_fix")`, or by the route's own start when the move ended the sync, and one Last Action line replaces the guard's. Rule 2's exception widens to the put-back and the plan stop (8.4). The box's changes are still reported, and Director itself is still never corrected |
| `edge-cases-syncbox.md` rule 5, B24, I7, recommendation 6, open question 2 (auto-sync left to the box at first); design O4's first half ("offered off with one reversible click"), O18 ("offers to turn the box's CEC behaviours off"), 3.2 ("Offered, never automatic: handing input selection to Control4"), 5.4 ("One reversible click ... Never changed by itself") and 5.8 ("The offer of 5.4 covers every CEC behaviour"); `hdmi-sync-stage4-design.md` §1 item 4 and §5 ("turned off or restored only by a click"); `syncbox-resync-design.md` V9 | | reversed by the owner (AQ1, AQ5) for the sync box: the driver turns them off by itself and keeps them off for the box's deployment (4.9), `linkAutoSync` under W2 excepted (N4). The Hue Bridge's automation audit (#280) keeps its click: it is about the bridge, not the box |
| `edge-cases-syncbox.md` §7 ("no writes to the power-save settings"); `offers.lua` header ("usbPowersave, inactivePowersave never written", "never written by itself", "Attention only for input switching") | | written by the driver itself (AQ1, 4.9); "Let Control4 choose inputs" and "Restore the box's input switching" leave Sync Box Settings; the wiring offer keeps its click |
| `hdmi-sync-contracts.md` C1.5 (Sync Box Settings: Let Control4 choose inputs and its Restore), C1.6 (Power Save), C2 (`PUT /behavior` "only on the offers' clicks"; the state model's `behavior` row, "the input switching and auto-sync flags") | | C1.5: both choices gone (4.9); C1.6: Power Save kept and refused (3.4); C2: `PUT /behavior` by the driver itself for the automations (4.9), by a click for the wiring; the state model reads all seven keys of 4.9 |
| `hdmi-sync-contracts.md` C1.5 (the actions) and C1.6 (the commands); this file's 2026-12-04 Sync Box Settings choices `Wake the box again on HDMI n now` and `Repair a sync with no picture by itself again` (16.4) | | (2026-12-05, AD13) C1.5: a sixth action, **Fix Sync Picture**, no parameter, sort order 3 after Sync Box Settings (the actions after it move down one: an action's sort order only orders Composer's list, FUND `15_composerpro_interface_into_the_sdk/_6-ACTIONS.md`), and neither Sync Box Settings choice (the action replaces the first; the cure watch, which the second cleared, is withdrawn); C1.6: **Fix Sync Picture** appended as the fifteenth command, sort order 14, no parameter, the same handler as the action (7.7) |
| `edge-cases-syncbox.md` C4, C5, recommendation 14 (at a delete only the bridge's tombstone; Forget Device only deletes the registration) | | C4: at `OnDriverRemovedFromProject` the box's own values are also sent back once, best effort (4.9, AC67), and the registration still stays; C5: Forget Pairing first puts the box's own values back and reads them (AC68) |
| `hdmi-sync-design.md` 6.3; contracts C6 ("a lamp whose end state differs is set back"); `hdmi-sync-stage1-design.md` §2, §4.3; resync design V8 | the put-back only "wherever Hue's end state differs" | always, to every lamp that streamed, with its state from before the sync and a fade of `PUT_BACK_FADE_MS` in the same PUT (section 10, 2026-12-05) |
| `hdmi-sync-design.md` O11, 6.3 ("commands that came during the stream are not applied"), O9, section 10 ("Commands during a sync are not applied"); contracts C6 ("Commands that arrived during the stream are not applied"), C7 ("a command is answered at once with the known state"); `hdmi-sync-stage1-design.md` §2 T3 ("they do not send one (O9)"), §4.3 ("Commands that came in during the stream are never applied"), §4.5, §5.1 (the bridge queues no `HUE_SET` or `HUE_DIM` for a streaming lamp, the light driver sends none, a zone light whose lamps all stream included); `lights-design.md` (its header, a streaming lamp's device "sends no commands"; its Messages paragraph on `HUE_STATE`'s `streaming`); `zone-light-design.md` §5 (a zone light whose lamps all stream behaves as a light whose lamp streams); `c4-lighting-guidelines.md` D21 ("commands that came during the stream are not applied"), L87's 2.0 note | | **stand again** (AQ4 reversed 2026-12-05): the reversal of 2026-12-04 (commands to a streaming lamp sent and kept in the bridge's view, the last word applied, `stream_keeps` in `HUE_STATE`) is withdrawn, and the coordinator's pointers of 2026-12-04 at each place are replaced by one of 2026-12-05. A command to a streaming lamp, or to a zone light whose lamps all stream, is refused again under both After A Sync Ends values (PB12), and what is asked during a stream is not applied (PB1, PB6). Three amendments remain: the put-back always sends (row above) and fades; the bridge driver itself now refuses a zone light's command while all its lamps stream (stage 1 §5.1 left that to the light driver), because the light driver passes a refused `HUE_SET` on to the bridge for R8; and a command given as the sync ends is applied (R8, PB11) |
| `entertainment-areas-research.md` 5.2 and 5.3 (a streamed lamp's device gets "no reports", "No events while the stream runs"; a command "not sent" by default) | | a research note, kept as history; under 2026-12-05's rules a command to a streaming lamp is not sent to Hue (PB12); whether an event follows a Hue-side change to a streaming lamp's view is measured by AM26 and decides only what the device shows meanwhile (PB6b) |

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
| **A** keep-awake and cadence | new `src/hue_syncbox/syncbox/awake.lua` (with the `cure` class: nothing inside a cure window, a box still asleep after it woken at once, 4.4), new `tests/spec/syncbox_awake_spec.lua`; `src/hue_syncbox/syncbox/poller.lua` (`IDLE_MS` 60 s, `AFTER_WRITE_MS`, the asleep cadence at rest, 4.8), `tests/spec/syncbox_poller_spec.lua` |
| **B** routing and the pre-flight | `src/hue_syncbox/syncbox/av.lua`, `follow.lua` (header included), `room.lua` and `periods.lua` (comments only); `tests/spec/syncbox_av_spec.lua`, `syncbox_follow_spec.lua`; also the session (the Listen session behind a receiver included, its start through `start_plan`, AC113), the put-back's target in a session and at rest, and the plan of 8.2 and 8.4 (`av:session()`, `follow:session()`, 16.2). **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](../syncbox-levels-design.md) 2.1): `periods.lua` is deleted whole by #603, so its comments go with it |
| **C** the seat: no picture, the cure (and the re-seat behind `seat.REMEDY`; since 2026-12-05 the sequence, AD13), its folds and aborts, the start recipes, input put-back, plan stop, the seat record, the window and the view | new `src/hue_syncbox/syncbox/seat.lua`, new `tests/spec/syncbox_seat_spec.lua` |
| **D** guard, state, queue | `src/hue_syncbox/syncbox/guard.lua` (the cure's window and its close with no sync, section 9), `state.lua`, `queue.lua` (the `alone` write, AR2, 16.2); `tests/spec/syncbox_guard_spec.lua`, `syncbox_state_spec.lua`, `syncbox_queue_spec.lua` |
| **E** programming, offers and the box's own settings | `src/hue_syncbox/syncbox/programming.lua` (Power Save refused), `offers.lua` (header included; the two input-switching choices removed, the wiring offer and Resume Sync Now kept), new `src/hue_syncbox/syncbox/own.lua` (4.9, the W2 exception included), `client.lua` (the `final` request of 4.9); `tests/spec/syncbox_programming_spec.lua`, `syncbox_offers_spec.lua`, new `tests/spec/syncbox_own_spec.lua`, `syncbox_client_spec.lua` |
| **F** the bridge's put-back (rewritten 2026-12-05) | `src/hue_bridge/bridge/entertainment.lua` (PB1 to PB14 of 2026-12-05: the capture with PB2 (b)'s overlay, the faded body, `e:asked` and the late window, PB13 rewritten; `RESTORE_FETCH`, `KEEP_COMMANDS` and what served them withdrawn), `lights.lua` (`stream_keeps` withdrawn; `lamp_changed` kept for PB13), `zone_lights.lua` (`stream_keeps` and PB12's sending withdrawn; a zone light whose lamps all stream refused at the bridge; `e:asked` for each member lamp of a group command), `hue_model.lua` (unchanged: the gradient points and effect stay, N2); `tests/spec/entertainment_spec.lua`, `lights_streaming_spec.lua`, `lights_spec.lua`, `zone_lights_spec.lua`, `hue_model_spec.lua` (unchanged); in its hand-back the snippets for the coordinator's `src/hue_bridge/driver.lua` (the refusal of `main` for `HUE_SET` and `HUE_DIM` under both values, with `e:asked`; the load-group member hooks' `e:asked`; `HUE_SCENE_RECALL` and `HUE_SCENE_OFF` noting their lamps; `restore_fields` carrying the fade as `rate`; the entertainment ctx's `recall`; After A Sync Ends back to a log line) and `src/hue_light/driver.lua` (the refusal of `main`, and a refused `HUE_SET` passed on to the bridge for PB11) |
| **G** fakes and the box's rules | `docs/syncbox-behaviour.md` (SB130 to SB140 below, SB34 and SB39 verified, SB74 and SB125 amended), `tests/helpers/fake_syncbox.lua`, `tools/fakebox/model.py` (also an option `reset_behavior` that puts `behavior` back to the defaults at a `firmware` event, for AC66; the `stuck_input` option cured by a sleep and wake on B, and a re-seat that heals as the option `reseat_heals` says), `tests/fixtures/hue_syncbox.lua`, `hue_syncbox.json`, `syncbox_scenarios.json`, `docs/fakebox-design.md` (its event list), `tests/spec/fake_syncbox_spec.lua`, `syncbox_scenarios_spec.lua`, `syncbox_fixtures_json_spec.lua`, `tools/tests/test_fakebox_model.py`, `test_fakebox_scenarios.py` |
| **H** the probe | `tools/fakebox/conformance.py` (the restore ends with the box awake on its wired input with a picture, by the cure's sleep and wake there when it has none (AF20), never asleep on another input, and every `behavior` key at its first value: `plan_restore` and `c_powersave` today put it to sleep wherever it is; steps AM6, AM8, AM13's box half, AM24, AM25, AM30, AM31, AM32 as opt-in steps; AM2 to AM5, AM20, AM22's first half and AM23 ran on 2026-12-04 from one-off VM scripts and need no step), `tools/tests/test_fakebox_conformance.py` |
| **I** end to end and manuals | `tests/e2e/syncbox_e2e.lua` (`BR.hue_follow` stops with no `lamp_state`, as the real bridge; the fake bridge keeps each lamp's real output and its REST view apart, and a PUT to a streaming lamp changes only the view, as AF10, with an option for whether an event follows that change (PB6b; both runs give the capture); "no PUT asks for power save but the cure's sleep, each followed by its wake" replaces the bad-pair check; scenarios for the put-back (rewritten 2026-12-05) with nothing asked (one faded PUT of the capture), a Control4 command during the sync (refused, `Not changed: ...`, not applied: the capture goes), a Hue change during the sync (overridden), Goodnight (the off within the late window applied, faded), an off 15 s before the stop (dropped), a zone light with some lamps streaming (its other lamps keep the command, the streaming lamp gets its capture), a scene recalled as the sync ends (recalled again after the stream), a Watch scene's dim just before the sync (in the capture), the cure on a stuck start (no lamp put back, no Sync Interrupted, no Power Save or Sync Ready event, the cure 10 s after an at-risk start) and Room Off during it (the wake alone on a second output, none in line), a brightness press folded into it, its start lost (one guard resume, then the put-back), the re-seat under `seat.REMEDY = "reseat"`, the button put-back, a setting turned back on, an auto-sync stopped), `tools/e2e_syncbox.sh` if needed, `src/hue_syncbox/www/documentation.html`, `src/hue_bridge/www/documentation.html`, `src/hue_light/www/documentation.html` (a command to a syncing lamp: refused as before #602, applied only as the sync ends), `docs/composer-checklist.md` (section V), `CHANGELOG.md`, `README.md` (its power-save line); runs `tools/check_doc_tabs.py`; starts after B to G land |
| **Coordinator** | this file; `src/hue_syncbox/driver.lua` (also the settings write's place in `route.on_read`, Forget Pairing's put-back, `OnDriverRemovedFromProject` and `OnDriverDestroyed` sparing its `final` request, Control4's last word in `tko.set`, `tko.set`'s cancel of a keep-awake wake not yet out and its hand-off to `s:fold` inside a cure window (7.5), `p:set_idle`, the bridge link's `keeping` true while the guard keeps or a cure window runs, the seat module's view composed over the guard's, the Sync Box Settings choices of the cure and the cure watch), `src/hue_syncbox/driver.xml` (Power Save's description, the When Sync Ends By Itself help text for `Leave it`), `src/hue_bridge/driver.lua` (F's snippets, 2026-12-05), `src/hue_bridge/driver.xml` (After A Sync Ends comment and help, 2026-12-05), `src/hue_light/driver.lua` (F's snippet, 2026-12-05), `tests/spec/drivers_spec.lua` (the bridge driver's put-back hooks), `tests/spec/syncbox_driver_spec.lua`, `tests/spec/light_driver_spec.lua`, `tests/fixtures/ledger.lua`, `tools/build.sh` (no change expected), `CLAUDE.md`, `docs/README.md` (the index), `docs/status.md`, and the amendments of 2.6 in `docs/hdmi-sync-contracts.md`, `hdmi-sync-design.md`, `hdmi-sync-stage4-design.md`, `edge-cases-syncbox.md`, `syncbox-resync-design.md`, `syncbox-wirings-research.md`, `hdmi-sync-stage1-design.md`, `lights-design.md`, `zone-light-design.md`, `entertainment-areas-research.md`, `c4-lighting-guidelines.md`; the VM scripts of AM14, AM15, AM16 and AM26 (never shipped); integration |

Briefs are self-contained: the paths of this file and the documents it builds
on, the signatures of 16.2, the specs of 16.3 each agent owns, the facts of
1.2, the owner's answers of 2.1 (AQ4's reversal of 2026-12-05 included,
verbatim) with the readings R3 to R8 and the nearest
behaviours N1 to N7 of 2.2, and for C, E, F
and I the instruction to read the Control4 sources of section 12 (for F and
I since 2026-12-05 also the fade's reasoning there). `driver.lua` stays within the limits of
[`driver-locals-design.md`](../driver-locals-design.md): the machines live in
`awake.lua` and `seat.lua`, and the driver only wires.

**AD13 (2026-12-05), one builder**, since the change crosses few files and
each touches the others' texts: `syncbox/seat.lua` (the sequence, the
manual run, the cure watch and `seat.REMEDY` withdrawn) and
`tests/spec/syncbox_seat_spec.lua`; `syncbox/programming.lua` (the
command) and `tests/spec/syncbox_programming_spec.lua`; `syncbox/offers.lua`
(the remedy's and the cure watch's choices withdrawn) and
`tests/spec/syncbox_offers_spec.lua`; `hue_syncbox/driver.lua` and
`driver.xml` (the action, the command, `route.fix_picture`) and
`tests/spec/syncbox_driver_spec.lua`; `tests/fixtures/ledger.lua` (the
action and the command in E30); `tests/e2e/syncbox_e2e.lua` (a stuck start
healed by the re-seat; one cured by the escalation; the action; the
command); `src/hue_syncbox/www/documentation.html`,
`docs/composer-checklist.md` section V and `CHANGELOG.md`.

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
               seat,         -- the seat module (window: keep-awake stays out of a cure, 4.3, 7.6)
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
                             -- class adds "cure" (4.4): never counted in wakes_hour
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
              send,          -- (fields, tag, cb) -> through tko.set; tags { kind = "cure",
                             --    step = "seat" | "sleep" | "wake" | "start" }, { kind =
                             --    "reseat", step = "away" | "back" }, { kind = "input_fix" }
                             --    and { kind = "plan_stop" }
              cancel,        -- (kind) -> cancels its own queued writes (never a cure's wake
                             --    once its sleep is out, 7.4)
              hurry,         -- (ms or nil) -> poller:hurry, at most a cure's window and wait
                             --    (35 s) or RESEAT_WAIT_MS
              gated,         -- () -> true while gates 4 to 6 of 4.5 hold (a Control4 write
                             --    waiting, a take-over, a firmware action or build change,
                             --    overheating, undervolt): no cure starts (7.4)
              wiring,
              target,        -- () -> n or nil, why: the input Control4 last selected (in a
                             --    session until the route changes; at rest until the next Room
                             --    On or Off), else Control4's input (8.1, 8.2)
              bound,         -- () -> { [n] = true }: the inputs with a Composer connection
              watching,      -- () -> "start" | "watching" | "rest" | "off" | "unknown": a session
                             --    through the box (start: no picture yet on this route); unknown
                             --    after a restart before Director routes (W23); in the display
                             --    wirings "off" or "rest" during a cure's sleep means no wake (R5)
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
s:at_risk(n) -> true | false -- 5.3: no picture on n since the wake, and n differs from slept_on
                             --    or a read since the wake showed another input
s:slept_on() -> n | nil      -- the seat record (5.3): the input of the last awake read before
                             --    the last sleep; persisted per box id with awake_on, the input
                             --    of the last awake read (written when it changes)
s:start_plan(fields, model) -> fields, after   -- the pre-flight's hook: the start's fields
                             --    and after = "cure" when SR0 cures after landing; under SR3
                             --    the fields shrink to the wake (or nothing) and after = "seat"
s:remedy_now(n, done) -> true | false, why   -- Fix Sync Picture (7.7, rewritten 2026-12-05): one
                             --    run of the sequence on n, else Control4's input, else the input
                             --    the running sync started on; false and why when refused at once
                             --    (nothing sent, done not called); done(ok, text) once at its end.
                             --    A Control4 start-type intent: the driver tells keep-awake and,
                             --    when the box syncs, sets the last word to start (8.4)
s:fold(fields, tag, cb) -> true | false   -- tko.set, for a Control4 write inside a cure window:
                             --    true when it names only the wake, levels or a sync mode and is
                             --    folded into the cure's start (cb answered when it lands); false
                             --    for anything else, which goes to the queue and aborts (7.4)
s:window() -> { kind = "cure" | "reseat" | "input_fix", input, away, back, until_ms } | nil
                             -- the guard (rung 0 and the silent hold for a cure, rung 2 and
                             --    gate 4 for a re-seat), keep-awake, the put-back, the plan stop
                             --    and the driver's keeping read it (7.6, section 9)
s:view(model) -> model       -- HDMI_INPUT held at the target during a re-seat; POWER "on",
                             --    the sync on in its mode and HDMI_INPUT held during a cure (7.5)
s:selected(n)                -- a Control4 input selection (8.2's target); ends a fight hold
s:status() -> { dark, dark_since, curing, reseating, manual, tries, at_risk, note, attention,
                fixes, fight_held, plan_stopped, seat_pending, gave_up, held }
                             -- manual: a Fix Sync Picture run goes on (2026-12-05: remedy, offers
                             --    and cure_watch withdrawn with seat.REMEDY and the cure watch)
                             -- seat_pending: SR4 will follow (Ready waits for its close, 5.5)
-- removed from the first draft: s:switch_back (AQ3: no click, the put-back is automatic);
-- removed 2026-12-04: s:before_wake (SR1 withdrawn, 4.3), s:reseat_now (now s:remedy_now)
-- removed 2026-12-05 (AD13): s:clear_cure_watch, seat.REMEDY, CURE_SINK_MS
s:reset(why)
seat.RECIPE = "SR0"          -- or "SR3" (5.3; AM30)
seat.SEAT_AT_REST = false    -- true: SR4 (5.3; AM6, AM30)
seat.C = { NO_PICTURE_MS = 20000, NO_PICTURE_AT_RISK_MS = 10000, NO_PICTURE_READS = 5,
           CURE_SLEEP_MS = 3000, CURE_STEP_MS = 5000, CURE_START_MS = 2000,
           CURE_WAIT_MS = 15000, CURE_WINDOW_MS = 20000,
           RESEAT_AWAY_MS = 1000,
           RESEAT_WAIT_MS = 10000,   -- 2026-12-05: no picture this long after the box is back on B:
                                     --    the cure (7.4 step 4); was the re-seat's own 15 s
           REMEDY_TRIES = 2, REMEDY_GAP_MS = 30000, REMEDY_BUDGET = 6,
           REMEDY_BUDGET_WINDOW_MS = 3600000,
           INPUT_CONFIRM_MS = 1000, FIGHT_MAX = 3, FIGHT_WINDOW_MS = 60000,
           PLAN_STOP_CONFIRM_MS = 1000, FIRMWARE_SETTLE_MS = 120000,
           HURRY_MS = 1000 }
-- removed from the first draft: INPUT_SETTLE_MS, INPUT_FIX_BUDGET, INPUT_FIX_WINDOW_MS (AQ3);
-- PLAN_STOP_GRACE_MS (8.4 reads Control4's last word, not a grace); removed 2026-12-04:
-- BEFORE_WAKE_MAX_MS (SR1), RESEAT_TRIES, RESEAT_GAP_MS, RESEAT_BUDGET and
-- RESEAT_BUDGET_WINDOW_MS (now REMEDY_*, shared by the cure and the re-seat)

-- syncbox/queue.lua (D)
q:set(fields, tag, cb, { alone = true })   -- sent in a PUT of its own, never merged; a write set
                             --    while it waits or is out is held until the first read after its
                             --    answer (whatever that read shows), then goes as usual (AR2): the
                             --    keep-awake wake and the cure's wake

-- syncbox/state.lua (D): model.awake (4.1); model.picture = true | false | nil (specs not
-- "no signal" and videoSyncSupported true | specs "no signal" and the flag not true | no specs);
-- model.action, model.update = { auto, hour }, model.update_available (text or nil)

-- syncbox/guard.lua (D)
guard.new{ ..., constants = { LINK_GRACE_MS = 20000 }, seat_window = function() end }
-- tag kinds keep_awake, cure, reseat, input_fix, plan_stop: ignored by written and landed;
-- origin "driver"
-- a seat_window() of kind "cure": no power release, the stop held silently (no event, no
-- SYNC_INTERRUPTED, keeping true, the view held), no resume, no count; the sync's return an
-- uncounted heal; a window that closes with no sync: HOLD_MS counted from the cure's sleep, a
-- stop with evidence "cure" (Sync Interrupted), one resume at once from the first awake read
-- (rung 0 off until then, at most CURE_WAIT_MS), SUSPENDED and keeping false if it does not land
-- (section 9)
g:adopt("input_fix")         -- accepted in every wiring when wanted() names the box's source
                             --    and the box still syncs (else the seat's resume, 8.2)
-- the budget: a confirmed resume is taken off try_times; a failed try stays (section 9)
guard.CONSTANTS: FLAP_RESUMES = 6, FLAP_COUNT_MS = 600000, FLAP_WINDOW_MS = 30000
                             -- amended 2026-12-04 (section 9, AR8): a confirmed resume
                             --    counts when the link drops again within 30 s of its
                             --    confirmation with the same contentSpecs as the drop before;
                             --    more than 6 in 10 minutes release budget at the next write,
                             --    until a new Control4 start (or a reset)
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
                       -- it sends nothing and says so (3.4); "Fix Sync Picture" appended
                       -- after Get Ready (2026-12-05, 7.7)
programming.TEXT.power_save = { no = "Not done: %s stays awake; the driver no longer lets it rest in power save (#602)" }
p:ready(flag)                -- the driver's settled Ready (5.5), from the seat module's view inside
                             --    a cure window: variable first, then the event
deps.started(origin), deps.get_ready(done), deps.selected(n)
deps.fix_picture(done) -> ok, text   -- 2026-12-05 (7.7): the driver's route.fix_picture; text
                             --    said at once (the refusal, or the run's first line); done(ok,
                             --    text) once at the run's end, its text said then
programming.TEXT.fix_picture = { no = "Fix Sync Picture not done" }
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
choices also list, from deps: "Wake the box while the room is off again" (awake's sink latch);
-- removed 2026-12-05 (AD13): "Wake the box again on HDMI n now" and "Repair a sync with no
-- picture by itself again", OFFER_REMEDY, OFFER_CURE_WATCH and the deps remedy_offer, remedy,
-- cure_watch_offer, cure_watch_clear (the Fix Sync Picture action replaces the first; the cure
-- watch is withdrawn)
-- removed from the first draft: offers.AWAKE and "Switch the box back to HDMI n" (8.2 does it)

-- hue_bridge/bridge/entertainment.lua (F), rewritten 2026-12-05
entertainment.RESTORE_AFTER_S = 3, RESTORE_UNBOUND_S = 12   -- PB3b, unchanged
entertainment.PUT_SETTLE_S = 3        -- PB2 (b): an answered PUT without its echo; PB13's late echo (AM16)
entertainment.PUT_BACK_FADE_MS = 3000 -- PB3: dynamics.duration of every put-back body (12; AM14)
entertainment.LATE_COMMAND_S = 10     -- PB11 (R8): 0 builds the strict reading (AM17)
entertainment.LATE_KEEP = 16          -- PB11: notes kept per held lamp, oldest dropped
entertainment.HUE_END_STATE = false   -- PB13's end-state clause only (AM15)
entertainment.state_body(state, model, extras, duration_ms) -> body
                             -- PB3: duration_ms adds dynamics.duration to an on and an off body
e:capture(rid, before)       -- PB2: (a) or (c), then (b): ctx.queued's pending and in-flight
                             --    fields, an answer of e:sent younger than PUT_SETTLE_S and the
                             --    notes of e:asked on top (overlay), in the order they went to Hue
                             --    (a light PUT where it went out, e:sending; the pending one last);
                             --    a colour among them drops gradient and effect, and a put-back's
                             --    own points and effect come back with its colour (N2, AC118)
e:sending(rid, body)         -- review fix 2026-12-05: the light queue put a PUT for the lamp on
                             --    the wire (the driver's send, after carry_extra): its place in the
                             --    order (a sequence number) and its body's fields, a put-back's
                             --    gradient points and effect included, kept while ctx.queued says
                             --    it is in flight and handed to its answer (e:sent)
e:sent(rid, body)            -- the light queue answered a PUT for the lamp (Control4's or a
                             --    put-back): recorded for every lamp, held or not, until its echo
                             --    (lamp_changed) or PUT_SETTLE_S (PB2 (b)), ordered where it went
                             --    out (e:sending), its gradient and effect included (N2, AC118)
e:asked(rid, word, how)      -- a Control4 command for the lamp reached the bridge (PB11, PB13);
                             --    word: light fields (on, brightness, x, y, mirek; a stop's
                             --    level), { scene = scene_rid }, or nil (a hold, a dim, a level:
                             --    not carried); how (review fix 2026-12-05): "group" for a group
                             --    command or a Hue Scene's recall, off, dim or level that went to
                             --    Hue, "refused" for one that never did (to a streaming lamp, or
                             --    to a zone light whose lamps all stream), nil for a light command.
                             --    Held and reading as syncing (is_streaming, a keep included):
                             --    noted with its time (at most LATE_KEEP; a nil word is not
                             --    carried), and, for "group" only, the time kept for PB13's late
                             --    echo (no echo follows a refused command). Held, not syncing,
                             --    after its normal report: the put-back is dropped (PB13 (a)), not
                             --    for "refused". Held before its own streaming report: nothing.
                             --    Not held: its fields kept as on their way to the lamp until its
                             --    echo or PUT_SETTLE_S (PB2 (b); a scene word has none, nor a
                             --    "refused" one)
e:body(rid) -> body, word    -- what the restore would send now: the capture with the late
                             --    commands so far merged (PB3, PB11), the fade included; nil for
                             --    a lamp with no capture
ctx.recall(scene_rid)        -- new, optional: recall a Hue Scene again after the stream (PB11);
                             --    the driver's state.scenes:recall({ rid = scene_rid })
ctx.queued(rid)              -- kept: the light queue's pending and in-flight fields (PB2 (b),
                             --    and PB13 at the restore); a pending put-back's gradient and
                             --    effect beside its fields as `extra` (the body's shapes; the
                             --    driver's carry_extra keeps them out of the queue, AC118)
ctx.on_restored(area, count, how)   -- how: "before" (every lamp its capture), "late" (a late
                             --    command merged for every lamp sent), "mixed"; RESTORED_HOW's
                             --    texts: "their state from before the sync", "the command given as
                             --    the sync ended", "their state from before the sync, or the
                             --    command given as it ended"
-- withdrawn 2026-12-05 with the last word: RESTORE_FETCH, LIGHT_PATH, fetch_view and its
-- fetching, taking and gen; KEEP_COMMANDS, e:keep_command, e:held, e:keeps(), apply_kept and the
-- capture's `kept`; e:unechoed and the capture's echo_due from the light queue (PB13 reads
-- e:asked's times instead); the capture's `word` at the normal report; the restore's overlay of
-- the view, an answer and the queue (moved to the capture, PB2 (b)); RESTORED_HOW "asked";
-- ctx.lights' on_container use. Kept: e:lamp_changed, e:lamp_mode, e:settle, e:pre_sync,
-- the keep window, overlay, snapshot, the gradient and effect helpers.
-- removed from the first draft: e:shown_state, e:command (LATE_COMMAND_S is back, PB11)

-- hue_bridge/bridge/lights.lua (F), 2026-12-05
-- HUE_STATE carries no stream_keeps (withdrawn with lights:stream_keeps and
-- lights:tell_stream_keeps); lights:view_changed still tells e:lamp_changed (PB13 (b))

-- hue_bridge/bridge/zone_lights.lua (F), 2026-12-05
-- HUE_STATE carries no stream_keeps (withdrawn with zone_lights:stream_keeps,
-- tell_stream_keeps, kept_lamps, keep_for_lamps and kept_hold)
zl:set(params)               -- every lamp of the group streams (all_stream): no grouped_light
                             --    PUT; e:asked(light_rid, fields without rate, urgent or group,
                             --    "refused") for each member; the device answered with its known
                             --    state (send_state(rid, "streaming")); true. Otherwise as on main,
                             --    then e:asked(light_rid, fields, "group") for each member lamp
zl:dim(params)               -- every lamp streams: refused, answered with the known state, nothing
                             --    noted; otherwise as on main, then e:asked(light_rid, nil, "group")
                             --    for each member lamp

-- hue_bridge/bridge/hue_model.lua (F)
-- unchanged since 2026-12-04: the normalised light carries gradient (its points),
-- gradient_mode and effect, read only, for the capture (N2); HUE_STATE unchanged

-- hue_bridge/driver.lua (coordinator, F's snippets), 2026-12-05
-- HUE_SET, HUE_DIM for a lamp that reads as syncing: nothing queued, answered with
--    lights:send_state(rid, "streaming"), as on main, under both After A Sync Ends values;
--    HUE_SET first e:asked(rid, set_fields without rate, urgent or group, "refused");
--    otherwise as on main, HUE_SET's e:asked(rid, fields) before batching (HUE_DIM:
--    e:asked(rid, nil), after its refusal and before batching)
-- the two load-group set_light hooks (amended at review, 2026-12-05): no e:asked of their
--    own, since the HUE_SET and HUE_DIM handlers note every request before batching (a load
--    group's request for a streaming member included); a streaming member left out as on main
-- HUE_SCENE_RECALL: e:asked(lamp, { scene = rid }, "group") for each lamp of the scene's
--    room or zone (scenes:group_lamps of scenes:group_rid_of; `all`: every lamp the lights
--    module models), after the recall as on main (PB12-F's refusal withdrawn); HUE_SCENE_OFF
--    the same with { on = false }; HUE_SCENE_DIM, HUE_SCENE_LEVEL with nil
-- the light queue's send: e:sending(rid, body) as the PUT goes out (after carry_extra adds
--    a put-back's gradient and effect), e:sent(rid, body) on its answer; carry_extra's
--    q.extra_of(rid) gives ctx.queued a pending put-back's `extra` (review fix 2026-12-05)
-- restore_fields(body): also body.dynamics.duration -> fields.rate (the fade)
-- the entertainment ctx: recall = function(scene_rid) ... state.scenes:recall({ rid = scene_rid })
-- After A Sync Ends: a log line, as on main (no tell_stream_keeps)

-- hue_light/driver.lua (coordinator, F's snippet), 2026-12-05
-- send_light while syncing(): as on main (refused(name): Last Action `Not changed: ...`, the
--    caller's failed-send path), and before that, for a HUE_SET only, send(name, params without
--    `group`) so the bridge notes it (PB11); a HUE_DIM passes nothing on. st.stream_keeps,
--    refusing() and kept_text() withdrawn

-- hue_syncbox/driver.lua (coordinator)
-- tko.set keeps st.c4_word = "start" | "stop" | nil beside st.own_start (8.4); cancels a
-- keep_awake write not yet out for a Control4 write; inside a cure window offers a Control4
-- write to seat:fold first (7.5, 7.4 step 10)
-- the bridge link's keeping = guard:status().keeping or a seat:window() of kind "cure" (7.6)
-- the programming view = seat:view(guard's view of the model) (7.5)
-- route.fix_picture(done) -> ok, text   -- 2026-12-05 (7.7): the refusals the driver knows (not
--    paired, not answering), then seat:remedy_now(nil, done); keep-awake's started("fix_picture");
--    st.c4_word = "start" when the view syncs; the first Last Action line. The Composer action and
--    the programming command Fix Sync Picture reach it through programming's handler
--    (one dispatch key, Fix_Sync_Picture)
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
  confirming reads asked through `soon`; the wake sent `alone` and
  cancelled by a Control4 write set before it goes out; inside a cure
  window nothing is written and no class is counted, and a box still asleep
  at the first read after it is woken at once (class `cure`), outside the
  budget, through gate 5, and in the display wirings held as a `cec_usb`
  sleep after a Room Off inside the window and under the bypass hold, none
  of it on a second output.
- **B:** Room Off sends `{syncActive=false}` in each wiring and `OFF` once
  landed; no code path of `av.lua` or `follow.lua` sends `mode=powersave`,
  `hdmiActive=false` or `toggleHdmiActive` (the cure's sleep is `seat.lua`'s
  alone); a start from rest waits for a fresh read, zapping does
  not; the start's fields pass through `start_plan`, Listen's behind a
  receiver included (a music start into an at-risk input, AC113); a wake
  start on the input the box slept on carries no `hdmiSource`; behind a receiver a
  source change and Resume Sync Now name Control4's input; `session()`
  reports `unknown` after a restart until Director routes, `off` only after
  a Control4 `OFF` or an off room, and `selected` follows every Control4
  input write (at rest until the next Room On or Off); behind a receiver a
  room that listens is a session with plan `sync` after `OFF` and after the
  source leaves the box, its target the receiver's connection.
- **C:** each clause of 6.1 and each row of 6.3; the debounce and the
  at-risk bound; the seat record: `slept_on` from the last awake read, an
  input selected while asleep not counted, switching to B (once, twice,
  away and back) not ending the risk, a box that woke on B, left it and
  came back at risk, a picture on B, the next sleep or a cure on B ending
  it, across a restart (`awake_on` persisted; the asleep read's input only
  with no record); SR0 cures at the at-risk bound (10 s) in every wiring,
  in the display wirings with the output linked; the cure's steps in order
  (the input if needed, the sleep, a read that shows it asleep, 3 s, the
  wake alone in an `alone` PUT, a read that shows it awake, 2 s, the start
  `{mode, syncActive}` plus only the levels that differ and no
  `hdmiSource`), the wake at `CURE_STEP_MS` with no asleep read, the window
  from the sleep to the sync's return or 20 s, the gates (SR3 and SR4 with
  the guard not armed), the aborts (Room Off, a leaving source, a Follow
  Room change, a Control4 input write or stop: no start; a sleep not yet
  out cancelled; the wake sent alone once the sleep is out, the Control4
  write after one read; in the display wirings no wake after Room Off or a
  leaving source), the folds (`fold`: a level, mode or Wake write into the
  start, no abort, its callback at the start's landing), a firmware action
  read before the wake ending the try, a read of another input after the
  wake, the second try only on `REMEDY_GAP_MS`; the sequence (2026-12-05,
  AD13): the re-seat first and its success with no cure, the cure 10 s
  after the box is back on B, the cure alone with no away input or when the
  re-seat's write is not taken, a late picture before the cure's sleep, the
  re-seat's aborts with no cure, one try counted per sequence, a read with
  no dark verdict after the escalation holding the cure up to the cap and
  then failing the try (its second try, its give-up), an abort with the plan
  unchanged counted as a failed try, the poller kept hurried through a late
  re-seat;
  `remedy_now` (Fix Sync Picture, 7.7): its refusals, a run with no
  verdict, with a picture, with the box asleep (two awake reads, an asleep
  one not counted) or not syncing, over the budget, with no free input on a
  box with a picture (nothing sent), its texts; SR3 (its start the plan's
  own) and SR4 (success at an awake read on B, no second try, the view's
  sync off, `seat_pending` until its close) behind their constants; the away input rules (unplugged
  unbound only by itself, plugged unbound too for Fix Sync Picture; never a
  connected input) and the back write after Room Off; the bounds (2
  sequences, 6 an hour, Fix Sync Picture's runs counted); the view held
  through a cure (no event, Ready unmoved); the input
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
  rung 2 for a re-seat; a cure's window: no `power` release, the stop held
  silently with no Sync Interrupted and `keeping` true, no resume, no count
  in the storm or the budget, the sync's return an uncounted heal, a
  window closing with no sync a stop with evidence `cure` with `HOLD_MS`
  counted from the sleep (Sync Interrupted, one resume at once, rung 0 off
  for a box still asleep until it wakes or `CURE_WAIT_MS`, SUSPENDED and
  `keeping` false when the resume does not land); the queue's `alone`
  write (never merged; a write set meanwhile held until the first read
  after its answer); the five tag kinds ignored by `written` and `landed`; a resync
  with `linkAutoSync` 0 resumed by the guard; seven resyncs in ten minutes,
  each resumed and confirmed, all resumed; seven failed tries in ten minutes
  release `budget`; under `Leave it` a resync ends the sync; `g:adopt`
  refuses a box that no longer syncs; `model.awake` and `model.picture` for
  every combination; the `device` fields read.
- **E:** variable 11 appended and volatile; events 16 and 17 only on a
  settled change, never at the baseline, and not for a cure; Get Ready
  wakes and selects, starts no sync, and under `SEAT_AT_REST` raises Ready
  only after SR4's window; Power Save sends nothing and says so (`lets it
  rest`); Fix Sync Picture (2026-12-05) appended after Get Ready, asks the
  driver, says its refusal or its first line at once and its outcome
  later, and is a start-type intent only when the run began; `own.lua`: the first write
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
- **F** (rewritten 2026-12-05): PB1 to PB14 each, among them: every
  streamed lamp put back with its capture though its REST view already
  reads it, in one PUT with `dynamics.duration` 3000, an on body and a bare
  off alike; the capture goes though the view changed during the stream (a
  Hue-side change, a group command, a scene recall: each overridden); a
  never-streamed lamp untouched; the capture never replaced by a fetch, an
  event, a keep, a cure's stop or a put-back's echo; PB2 (b): a Control4 PUT
  queued, in flight, or answered without its echo when the area goes active
  is in the capture, and so are a zone light's command noted for the lamp
  less than `PUT_SETTLE_S` before and the last sync's put-back still on its
  way, a colour among them dropping the gradient and the effect; first sight after
  a reload; PB4's lamp with no capture; a gradient lamp's points and an
  effect sent from the capture, with the fade; the late window: a light
  command noted 5 s before the area's stop merged (a bare off fades out),
  one noted 15 s before dropped, one noted after the stop during a keep
  merged, several merged in order, a colour among them dropping the
  gradient and the effect, a scene as the latest late command recalled
  again once through `ctx.recall` with no put-back for its lamps, a hold
  (`nil`) not carried, `LATE_COMMAND_S = 0` merging nothing, at most
  `LATE_KEEP` notes; PB13: `e:asked` after the lamp's normal report drops
  its put-back, a view change after it drops it, a view change less than
  `PUT_SETTLE_S` after a group note made while the lamp streamed does not,
  a light-queue PUT pending or in flight at the restore drops it,
  `HUE_END_STATE` exempts the first `RESTORE_AFTER_S`; `e:asked` on a lamp
  held before its own streaming report does nothing; As Hue decides sends
  nothing, late commands included; the 12 s wait for an unbound area;
  `on_restored`'s `how` ("before", "late", "mixed"). Withdrawn with the last
  word: the specs of `RESTORE_FETCH`, `KEEP_COMMANDS`, `keeps()`,
  `keep_command`, `held`, the view as the body, and `stream_keeps` in
  `HUE_STATE` for a light and a zone light (each asserts the field is
  absent now). `zone_lights`: a set on a zone whose lamps all stream sends
  no grouped_light PUT, notes the fields for each lamp and answers the
  known state; a dim there is refused; a zone with some lamps streaming
  sends as on `main` and notes each member.
- **G:** the fakes gain SB130 to SB140 and the options `stuck_input`
  (SB132), set per scenario, off by default, on in the house's second-output
  scenarios, cured by a sleep and wake on B (SB138), `reseat_heals` (SB133:
  `true` or `false` per scenario), and `reset_behavior` (AC66); scenarios for
  the stuck start by each route of AF18, the cure, the re-seat that heals
  and the one that does not, a selection while asleep, the button, the idle
  timer at 1 minute, the Hue-app off, a
  setting turned back on, a firmware event that resets `behavior`, and a
  per-input partial `behavior` PUT (merged, as 4.9 assumes).
- **Coordinator:** the driver spec: both rows gone; Room Off in each wiring;
  the wake at start after two reads; the settings write at the same reads;
  Forget Pairing puts the box's own values back before the registration
  goes; `OnDriverRemovedFromProject` sends the blind restore and
  `OnDriverDestroyed` does not cancel it, a read in flight or not; Power
  Save refused; Status and Last Action texts of 4.10, 6.4, 8.2 and 8.4;
  Ready settled; `tko.set` exemptions for the five tag kinds, and Control4's
  last word (`start` after each start-type write named in 8.4, `stop` after
  a stop, Room Off or a route to a no-sync plan, untouched by an input-only
  write or a driver tag, the cure's start included); `p:set_idle` per 4.8;
  `keeping` true to the bridge through a cure window, with and without a
  guard intent; the programming view through a cure (no event 1 to 3, 9,
  10, 13, 14, 16, 17, `SYNC_READY` unmoved); `tko.set` cancelling a
  keep-awake wake not yet out and handing a level write inside a cure
  window to `s:fold`; Fix Sync Picture (2026-12-05, 7.7): the action and
  the command declared (sort order 3 among the actions, 14 among the
  commands), one handler for both, its refusals (not paired, a repair
  running, the guard holding), the last word `start` only on a syncing box,
  a stuck start healed by the re-seat with no power save, one cured by the
  escalation 10 s after the re-seat; a driver
  built with the fakes sends power save only as a cure's sleep, each
  followed by its wake (or, in the display wirings after Room Off inside
  the cure, by the next start's), and never a wake in one PUT with
  `hdmiSource` or a start. The bridge driver spec (`drivers_spec.lua`,
  rewritten 2026-12-05): `HUE_SET` and `HUE_DIM` to a streaming lamp queue
  nothing and answer the known state under both After A Sync Ends values,
  a `HUE_SET` noted through `e:asked`; a load group's streaming member left
  out and noted; `HUE_SCENE_RECALL` and `HUE_SCENE_OFF` note their lamps and
  still go to Hue; a put-back leaves the light queue with
  `dynamics.duration` 3000 and its gradient points; After A Sync Ends sends
  the devices nothing. The light driver spec (rewritten 2026-12-05): a
  command to a syncing lamp, and to a zone light whose lamps all stream, is
  refused with `Not changed: ...` and the device keeps its state, whatever
  the bridge's After A Sync Ends; a refused `HUE_SET` is passed on to the
  bridge without `group`, a `HUE_DIM` is not; a `HUE_STATE` with a
  `stream_keeps` field (a bridge of the 2026-12-04 build) changes nothing.

New rules for [`syncbox-behaviour.md`](../syncbox-behaviour.md) (agent G), each
[verified: house #598] or [verified: house #602] on one HSB2, firmware
3.6.0, on a receiver's second output (rewritten 2026-12-04 where the night's
runs changed them):

- **SB130** With no signal on the selected input, `contentSpecs` reads `0 x
  0 @ 0 - SDR` and `videoSyncSupported` false (AF4).
- **SB131** The picture's fields come first; `linked` follows 2.7 to 5.9 s
  later (AF5).
- **SB132** After a sleep while awake on input A, a selection of input B by
  any route (in the wake PUT, 2.5 s or 20 s after the wake, while asleep
  before it, as the second switch after the wake, or followed at once by
  another input and back) stays `plugged` with SB130's values while the box
  syncs and streams, 16 starts of 16 (AF18); the same input again,
  `hdmiActive` again, or `syncActive` off and on change nothing. Scope as
  U2: a fake option, not a rule of every box.
- **SB133** On a box stuck as SB132, another input for 1 to 4 s and back
  gives B a picture (specs and `videoSyncSupported`) in 4.4 to 6.8 s after
  the back write, the input still reading `plugged` then on 2026-12-04, the
  sync and the area unchanged, 8 times in 12;
  in the other 4 nothing links in 20 s, with no rule found (AF19). The fake
  takes it as an option per scenario (`reseat_heals`).
- **SB134** A box that has had a picture on an input since its last wake
  links a change back to it at once (1.1 s, or within one read while
  syncing).
- **SB135** A wake on the input the box was awake on when it went to sleep,
  the source playing, gives a picture in 2.4 to 6.5 s (AF20: 10 of 10; an
  input selected while asleep does not count, SB140).
- **SB136** A short press of the box's button selects the next input and
  keeps the mode.
- **SB137** A resync is passthrough for 6 to 11 s, then the box syncs again
  by itself (with the house's auto-sync on).
- **SB138** The cure: a box stuck as SB132 on B for 10 to 12 s, put in
  power save, woken 3 to 4 s later by `{"hdmiActive": true}` alone and
  started 2 to 3 s after that, each PUT alone, has a picture 2.4 s after
  the start, 5 runs of 5 (AF20).
- **SB139** `{"hdmiActive": true}` alone wakes a box in power save into
  passthrough on its current input at the first read; with that input's
  `linkAutoSync` 1 the box then syncs by itself once the input links (13 s
  after the wake; AF16).
- **SB140** `hdmiSource` sent in power save answers 200; the source reads the
  new input and the box stays asleep (AF17).
- SB34 becomes [verified: house #602] (AF16); SB39's "keeps the mode" half
  becomes [verified: house #598] and its unverified half (a selection in
  power save sticks without waking the box) [verified: house #602] (AF17);
  SB74 gains "an input that never read `linked` does not end a sync"; SB125
  gains the fourth case, "accepted and held with no link".

### 16.4 Documents to update

- The amendments of 2.6, each a dated pointer to this file (coordinator).
- `docs/hdmi-sync-contracts.md`: C1.4 (the two rows gone; the Firmware row's
  text; the Input Switching row's `Kept off by Control4`), C1.5 (Sync Box
  Settings: the two input-switching choices gone, the sink latch's choice
  added; the action Fix Sync Picture, 7.7, the cure's and the cure watch's
  choices of 2026-12-04 withdrawn with AD13; Forget Pairing puts the box's own values back before
  it deletes the registration), C1.6 (Get Ready; Power Save refused; Fix
  Sync Picture, 7.7), C1.7
  (events 16 and 17), C1.8 (the conditional), C1.9 (the eleventh variable),
  C2 (the cadence of 4.8 in place of its Polling line; `behavior` written by
  the driver itself, 4.9; the state model's `behavior` row reads all seven
  keys; the plan stop), C3 (`awake.lua`, `seat.lua`, `own.lua`), C4 (`OFF`,
  `DISCONNECT_OUTPUT`, the pre-flight, the input put-back, its last
  paragraph), C6 and C7 (rewritten 2026-12-05: the put-back always sends
  the state from before the sync with the fade, and R8's late commands; no
  `stream_keeps`; a command to a streaming lamp refused as before #602, a
  zone light's whose lamps all stream refused by the bridge too; the
  2026-12-04 text on the last word replaced).
- `docs/lights-design.md` and `docs/zone-light-design.md` (coordinator,
  rewritten 2026-12-05): the 2026-12-04 paragraphs on `stream_keeps` and on
  commands sent to a streaming lamp go; a command to a streaming lamp, or to
  a zone light whose lamps all stream, is refused as before #602, a refused
  `HUE_SET` passed on to the bridge for R8; the zone light's bridge-side
  refusal and its notes (`e:asked`).
- `docs/hdmi-sync-design.md` (O11, 6.3), `docs/hdmi-sync-stage1-design.md`
  (§2, §4.3, §5.1, §5.2), `docs/entertainment-areas-research.md` (5.2,
  5.3), `docs/edge-cases-syncbox.md` and `docs/syncbox-resync-design.md`
  (V8 and the rows that name the last word) (coordinator, 2026-12-05): each
  pointer of 2026-12-04 to the last word becomes one of 2026-12-05 to AD9
  and 10.2 (2.6).
- `docs/hdmi-sync-stage4-design.md` (coordinator): §1 item 4 and §5 point
  at 4.9 (the box's own settings kept off by the driver).
- `docs/syncbox-behaviour.md` (agent G): SB63 and SB121's notes point at
  AC65 and AC66; the partial per-input object of SB60 marked [assumed until
  AM25]; SB130 to SB140 and the verified halves above.
- `docs/c4-lighting-guidelines.md`: the notes of section 12.
- `docs/composer-checklist.md` section V (agent I): the rows gone, Room Off
  leaves the box awake, the two input-switching choices gone, the new
  choices, events, variable, conditional and commands, Power Save refused,
  the Fix Sync Picture action and command and the sequence's texts
  (2026-12-05), AM18's checks.
- `docs/status.md` ("Now"), `docs/README.md` (this file in the index of
  `docs/`, not the front page: it is a design contract), `README.md` (its
  power-save line).
- **The #603 contract** (`docs/syncbox-levels-design.md`, on
  `design/syncbox-levels-603`, not this branch; its writer, briefed by the
  coordinator) is stale against this revision in five places: its tag
  table lists "#602's three" kinds, now five with `cure` and `plan_stop`
  (7.5); it counts Power Save as a Control4 stop, which is now refused
  (3.4); its 3.7 says the wake is the only write at start, and the settings
  write rides the same reads (4.7); its 3.5 relies on the box's own restart
  of a sync after a resync (its LF8) and on the box's auto-sync (its line
  179), which is now kept off (4.9, section 9); and the cure stops and
  starts a sync for a few seconds inside a window the levels must ignore,
  its start carrying the levels the box had, and a Control4 level write
  (the Sync Intensity button, a brightness change) in those seconds is
  folded into that start rather than sent (7.4 step 10, 7.6). It also reads the
  plan stop's test (Control4's last word, 8.4), the 60 s cadence at rest
  (4.8), and its LM1, measured on 2026-12-04 (AF21).
  **Settled 2026-12-05** (#603,
  [`syncbox-levels-design.md`](../syncbox-levels-design.md) 1.5): its revision
  of that day, against `main` after this contract shipped as
  `v2.0-beta.7`, takes up all five and the three it reads. `levels` joins
  the five driver kinds as a sixth (its 3.8); Power Save, refused, is no
  off edge (3.4, LC42); nothing of it is written at driver start (3.7); it
  relies on the guard's resume rather than the box's auto-sync, and on the
  box keeping its levels across that resume [assumed until its LM3] (3.5,
  LC7); the levels never go inside a seat window or while a remedy runs, a
  remedy waits for a levels write, a folded Control4 start counts and a
  folded level claims (3.2, 3.8, LC37 to LC40); the plan stop is no off
  edge (3.4, LC15); under the 60 s cadence the levels go at the read that
  shows the start land, and an adoption outside a read asks for one read
  (3.2); and LM1 (AF21) means its LQ2 is not asked (section 8).
- The Documentation tabs (agent I): on the box, rest awake, keep-awake and
  its texts, the box's own automations kept off by the driver and put back by
  Forget Pairing (Forget Pairing before deleting the device), Power Save
  refused, Ready and the dealer's gate (and that a Navigator pick cannot be
  held), the no-picture texts and the sequence (since 2026-12-05: the
  re-seat first, invisible on the house, then a few seconds of power save on
  the wired input when there is still no picture 10 s later, visible on the
  house; after 10 or 20 s with no picture; never left asleep but where
  Room Off in line or behind a receiver comes during it; a press during it
  kept for the repaired sync; the Fix Sync Picture action and command, its
  refusals and texts), the input put-back during a film (a person's pick on the box is
  undone), the plan stop (a Control4
  start is never stopped), `Leave it` after #602, Follow Room None keeping
  the box's auto-sync, the LED; on the bridge (rewritten 2026-12-05), the
  put-back rules: every lamp that synced fades over 3 s back to its state
  from before the sync, whatever was done to it during the film; a command
  given as the sync ends is applied (R8, with Goodnight as the example);
  a scene recalled during the film stays only on the lamps that did not
  sync; As Hue decides; the `Lights put back ...` texts; on the light, a
  command to a syncing lamp is refused as before #602 (`Not changed: ...`)
  and not applied afterwards, except in the last seconds before the sync
  ends. The 2026-12-04 texts on the last word and `Kept for after the sync`
  go from all three tabs and from the glossary.

### 16.5 The CHANGELOG line

Under `## Unreleased` (agent I), and the 2.0 lines that say Room Off puts
the box in power save are edited in place (they are unreleased). Written
to the owner's answers of 2026-12-04, since 2026-12-05 to AQ4's reversal,
and since the evening of 2026-12-05 to R7 as decided (AD13: the repair's
two steps and Fix Sync Picture): the sentences on the lights after a sync are replaced (the
"last word" text of 2026-12-04 goes). The two 2.0 entries the build of
2026-12-04 edited for the last word go back to `main`'s text with the
fade, "always" and R8 added, as follows: the Added entry on After A Sync
Ends reads "With `Put the lights back`, the default, the bridge fades
every lamp that synced back to the state it had just before the sync, a
few seconds after it ends, whatever was asked of it during the sync (a
command given in the last seconds before the sync ends is applied); with
`As Hue decides` it leaves them as Hue's own setting for the area leaves
them. Hue's setting is never changed (#514, #602)."; and the Changed entry
on Hue Lights says, in place of its "with the Hue Bridge's After A Sync
Ends = Put the lights back a command to it is sent and kept for after the
sync ..." clause, `main`'s "a command to it is no longer shown as done but
is answered at once with the state the light shows, and Last Action says
why", with "(#514, #602)" at its end.

```markdown
- The Hue Sync Box now rests awake in every wiring and Control4 runs it:
  Room Off stops syncing and keeps the picture, and the box no longer rests
  in power save (a box woken from power save on another input could sync
  with no picture). The At Room Off and When The Source Leaves The Box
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
  on the input Control4 connects) and fixes what is off, before the start
  where it can and by the repair below where it cannot; it cannot hold back
  the receiver or the TV, so programming gets a Sync Ready variable, Sync
  Ready and Sync Not Ready events, a Sync Ready conditional and a Get Ready
  command for scenes that want to wait. A sync with no picture now shows on
  Status, and the driver repairs it by itself in two steps: first it
  switches the box to a free input for a second and back, which nobody
  saw on a receiver's second output; if there is still no picture 10
  seconds later, it puts the box in power save for a few seconds on the
  wired input and wakes it there, the one power save it still sends (on a
  receiver's second output the TV shows
  the receiver's "no signal" screen for those seconds). It repairs after 10
  seconds without a picture when the start followed a wake on another
  input, after 20 seconds otherwise, at most twice a sync and six times an
  hour. The new action Fix Sync Picture, and a programming command of the
  same name for a Navigator button or a remote, run the same repair once,
  at once. The power save never leaves the box asleep, except in line or
  behind a receiver when the room turns off or leaves the box during those
  seconds, where the box wakes at the next start through it. A repair that
  brings the sync back
  raises none of the sync box's Sync Interrupted, Power Save, Powered On or
  Sync Ready events, and the Hue Bridge puts no light back during it (the
  bridge's own Sync Stopped and Sync Started still fire, as for an HDMI
  resync); a Sync Intensity or brightness press in those seconds is kept
  for the repaired sync. The Resume Guard no longer
  takes a stop for an HDMI resync when the sync never had a picture. With
  After A Sync Ends = Put the lights back, the lights come back up like
  they do at the movies: a few seconds after a sync ends, every lamp that
  synced fades over 3 seconds back to its state from before the sync, a
  gradient's colours included, whatever was done to it during the film. A
  Control4 command to a lamp that syncs is not applied, as before, and says
  so on Last Action; a change made in the Hue app or by a Hue automation
  during the film is undone at the end; a command given in the last 10
  seconds before the sync ends, such as a Goodnight button's off, is
  applied as it ends. The bridge now puts every lamp that synced back every
  time (it skipped a lamp whose Hue view already matched, which then kept
  the TV's last colour), and no longer takes a change made to a lamp during
  one sync for its state before the next (#602).
```

## 17. Order, release and done

1. This contract on the branch; the PR opened with "Closes #602" at the first
   integrated commit; the `question` issue with AQ1 to AQ5 (#606, answered
   2026-12-04, the readings of AQ4 and AQ5 confirmed and LQ1 decided the
   same day; AQ4 reversed on 2026-12-05, recorded there and on #613; the
   readings R3 to R8 and the nearest behaviours N2 and N4 to N7
   posted there for the owner's look, R7 first, R8 and the fade's 3 s with
   the reversal; AM10's outcome posted there and R7 decided on 2026-12-05,
   AD13).
2. **Before the code that depends on them:** AM6, AM14, AM24, AM25, AM26,
   AM30 and AM32 (about fifteen minutes of the VM probe, a few of them with
   the owner for the receiver and his eyes on the lamp); AM1 to AM5, AM20,
   AM22's first half and AM23 ran on 2026-12-04, and AM10 on 2026-12-05
   (section 14). The build
   does not wait for them: agent C builds SR0 with the cure first (since
   2026-12-05 the sequence of AD13, the re-seat first, and `seat.REMEDY`
   withdrawn), SR3 and SR4 behind `seat.RECIPE` and `seat.SEAT_AT_REST`; agent E
   builds the per-input write as 4.9 assumes, with the whole-object fallback
   behind `own.WHOLE_INPUT`; agent F builds PB3's faded body with its
   fallbacks named and PB11 behind `LATE_COMMAND_S` (since 2026-12-05;
   PB12-F behind `KEEP_COMMANDS` and the restore's GET behind
   `RESTORE_FETCH` are withdrawn with the last word, and their code goes).
3. **Wave 1**, in parallel: A, B, C, D, E, F, G, H (the signatures of 16.2
   are fixed here, so none waits for another's interface). **Wave 2:** I,
   once B to G have landed. The coordinator integrates `driver.lua`,
   `driver.xml` and the bridge driver meanwhile.
4. `tools/check.sh` (end to end included) and `tools/build.sh` pass; five
   packages build. A dev build goes to the house only through
   `serve_install.py` for the measurements that need the driver (AM7, AM17,
   AM28, AM29); AM10 ran from the VM probe with the owner's eyes on the TV
   on 2026-12-05 (section 14).
5. **Release:** a prerelease `v2.0-beta.7` with the CHANGELOG line. AM10's
   outcome (the cure visible on the house's second output, the re-seat
   not) went to the owner, who decided R7 as AD13: the sequence, automatic,
   and Fix Sync Picture. No `<capabilities>`, proxy or connection change
   (the action and the command are additions), so no controller reboot
   [assumed: AM18]; the brief names what to read afterwards (the rows gone,
   the new items, the Fix Sync Picture action in the device's Actions).
6. **Done**, on the house: Room Off leaves the box awake in passthrough; the
   box's own automations read off after the first reads and are off again
   within one read after the Hue Sync app turns one on; a sleep is woken at
   the read that shows it (within a minute at rest; an `outside` sleep about
   10 s after that) and said; Power Save from programming does nothing and
   says so; a button press during a film is switched back within about 3 s;
   a sync the box starts by itself with the room off is stopped, and one
   Control4 started is not; at rest the box is read once a minute; a Room On
   after the button moved the box gives a picture; a start into an input at
   risk ends with a picture without a person, within about 20 s of the start
   when the re-seat heals it and about 35 s when the cure follows (the
   steps said on Last Action); Fix Sync Picture in Composer and from a
   programmed button runs the same repair once and says what it did or why
   it did not; a cure that brings the sync back
   raises none of the box's Sync Interrupted, Power Save, Powered On or Sync
   Ready events, puts no lamp back and leaves the box awake; no wake shares
   a PUT with an input or a start; the driver sends no other power save; a dark sync shows
   on Status within 20 s and is repaired; a Hue-app stop of a dark sync is
   released `unexplained`; every Room Off fades the lamp back over about
   3 s to its state from before the film, whatever was asked of it during
   the film (a Control4 command, refused at the time; a change from the Hue
   app or a Hue automation, undone), and a Goodnight's off given with Room
   Off fades it out instead (R8); the Hue Light device reads `Not changed:
   the lamp follows the TV while it syncs (...)` for a command during the
   film and keeps showing the lamp's state from before it (2026-12-05).

## 19. How the research conflicts were settled

| Conflict | Settled | Why |
|---|---|---|
| The box's power-save settings: a default-Yes property (sleep paths) against one offered click (inventory, lifecycle, both critiques) | offered, AQ1; **re-decided 2026-12-04 by the owner: the driver turns them off by itself (AD6)** | then: rule 5 and B24; now: Control4 is the orchestrator |
| Re-applying them on drift | FORBIDDEN; **re-decided 2026-12-04: AUTOMATIC, for the box's whole deployment, with a back-off (4.9)** | then: a later manual change in the Hue app must win; now: "maintained throughout the lifespan" |
| A "Keep The Box Awake: No" property | not built, AQ2; **2026-12-04: no sleep path at all (AD7)** | it would bring power save back as a supported mode and double the test matrix |
| The last word (2026-12-04, AQ4): the bridge driver keeps refused Control4 commands and merges them, or Control4's commands are sent and the bridge's own view holds every word | the bridge's view (PB1, PB12), the merge as PB12-F behind a constant; **re-decided 2026-12-05 by the owner (AQ4 reversed): neither; the capture wins, commands to a streaming lamp are refused as before #602, and the view, PB12-F, `RESTORE_FETCH` and `stream_keeps` go** | then: the bridge already kept the last word field by field for every source; now: "queueing them up doesn't make for a coherent user experience at the end of the film" |
| The Goodnight race under the capture rule (2026-12-05): strict (every command during the sync refused and dropped), or a window as the sync ends | a window: `LATE_COMMAND_S` (10 s) before the area's own stop, or after it, R8 for the owner's eye; strict one constant away | Room Off and the lights' off reach Director together and the off reaches the bridge before the box's stop, so the strict rule fades the room back up after Goodnight; a command in the last seconds is no change "you aren't even thinking about any more". The area's stop rather than the box's `keeping` and `syncing` (the first draft's PB11): the bridge sees it for every streamer, at the cost of a longer window |
| Where R8's command waits (2026-12-05): replayed by the light driver at the device's sync end, or noted at the bridge and merged into the put-back | noted at the bridge (`e:asked`), merged into the put-back | a replay races the put-back, and on a zone light with only some lamps streaming its repeat changes no view, so the put-back would undo it; the bridge already sees every group command and scene recall, and the merge needs no new message to Hue |
| The fade's length (2026-12-05): the proxy's default rate per device, Hue's own default transition, or a constant | a constant, 3 s (12) | the bridge does not know a device's default rate, a lamp not imported has none and it reads 0 until set; Hue's default is a snap; 3 s is these drivers' Control4 tap over the whole range (L16) |
| AQ5's stop (2026-12-04): every time, or once per link | once per link (8.4, R3) | the box's auto-sync fires on a link (SB73); a start again on the same link came from something else, likely a person |
| The plan stop's test (reviews, 2026-12-04): "the guard holds no intent and no Control4 start in the last 10 s", or Control4's last word | Control4's last word (8.4) | the guard releases a Control4 start whose plan reads off and holds none under `Leave it`, so the first test stopped Control4's own starts |
| `linkAutoSync` off everywhere, or left alone where nothing else starts the box (reviews, 2026-12-04) | off, except under W2 (N4); `Leave it` changes meaning (N5); both for the owner's eye | AQ5's "turn all those things off"; under W2 Control4 plans nothing, so off would leave the box inert |
| The guard's budget with auto-sync off: unchanged, or failures only | a confirmed resume is off the budget (section 9) | every resync became a try, so a source that changes format often would give up |
| Writes at the contact reads (reviews, 2026-12-04) | the wake and the settings only; the input and the sync seen then are a baseline (4.7, N7) | W15 forbids replaying the room at start; nothing Control4 saw move |
| The device's view of a streaming lamp: assumed from AF10, or a GET at the restore | built both ways behind `RESTORE_FETCH`, chosen by AM26 (N1); **withdrawn 2026-12-05**: the put-back sends the capture, and what the device shows meanwhile is PB6b's follow-up on AM26 | AF10 measured the REST view, not the event stream; D21 and L6 say Hue reports nothing for a streamed lamp |
| A gradient lamp under "always send" | the body carries its points and effect while nothing was asked of its colour (N2); **since 2026-12-05 always, from the capture** | the house lamp is a gradient strip; one colour would flatten it at every sync end |
| The blind restore at a delete: through the client's queue, or a final request | a final request that cancels the one in flight (4.9) | `OnDriverDestroyed` cancels the queue, and a read may be in flight |
| The input outside a session (2026-12-04; the owner spoke of sessions only) | put back on a receiver's second output; nothing at rest in the display wirings (R4) | invisible on a second output; a switch at rest could reach the TV in the display wirings (AR9) |
| Power Save redefined as "stop syncing, stay awake" (inventory D1) | rejected | a command named power save must not do something else |
| Remove the rows, or only the item with a migration | remove the rows | one item left serves no purpose; no undocumented stored-item behaviour, no `UpdateProperty` migration |
| The wake recipe for a box asleep elsewhere (four versions) | SR0 as shipped, SR1 and SR2 behind a constant, chosen by AM3 to AM6; **re-decided 2026-12-04 by AM3 to AM5: SR1 and SR2 withdrawn (measured failures), SR0's remedy the cure, SR3 and SR4 behind constants (5.3)** | then: none of the proposed sequences ran; now: every route to another input after a sleep failed (AF18), and only a wake on the input the box slept on gave the picture every time (AF20). AR2 keeps `hdmiSource` out of the keep-awake wake for AR2's own reason (a wake is a wake), and now also because a selection while asleep does not count (AF17) |
| `woke_elsewhere` (sleep paths) and `reseat_pending` (lifecycle) | one seat record (5.3), persisted per box id, the union of H-a and H-b; **re-decided 2026-12-04: `slept_on`, the input of the last awake read before the sleep; switching does not end the risk, a picture or a sleep does** | then: the same flag, conservative until AM4; now: H-a and H-b refuted (U1) |
| The remedy for a sync with no picture (2026-12-04): the re-seat (8 of 12), the re-seat first and the cure after, or the cure | the cure (7.4), on the no-picture verdict in every wiring (10 s after a start into an input at risk), automatic, with the cure watch in the display wirings; the re-seat behind `seat.REMEDY`; the cure's power save put to the owner as R7; **re-decided 2026-12-05 by the owner after AM10 (AD13): the re-seat first and the cure when there is still no picture 10 s after it, automatic in every wiring; Fix Sync Picture as an action and a command** | then: the cure never failed (10 of 10) and is quicker on expectation than a re-seat that fails one time in three; it needs no away input (HSB3, every input used) and selects no picture Control4 did not route; the owner's "no power save" was about resting, and AQ2 asked for exactly this kind of reason; now: the cure is visible on the house (the receiver's "no signal" screen, AM10) and the re-seat is not, so the re-seat first spares two stuck starts in three that screen, and the cure still repairs the rest |
| The cure's stop against the guard, keep-awake, the bridge's keep and the periods (2026-12-04) | one window (`seat:window()`, kind `cure`) that each reads: the guard holds silently and counts nothing, keep-awake stays out, `keeping` stays true, the periods see no stop (7.6) | a deliberate stop of a few seconds must not raise an interruption, put a lamp back, spend a budget or release a hand-set level |
| The cure's wake and a Control4 write (review, 2026-12-04): merged in one PUT, as the queue's latest-wins would, or kept apart | apart: both wakes `alone`, a Control4 write after the first read (AR2, 7.4) | the merged PUT of a wake, an input and a start is AF18's stuck PUT; the cost is one read of delay, rarely |
| The cure's wake after Room Off or a leaving source in the display wirings (review): sent at once, or held | held under R5 until the next start through the box (7.4 step 10) | the TV has just been sent to standby or shows another input, and the sink watch cannot latch on a cure's wake (4.6); on a second output it goes at once |
| SR0's cure at an at-risk start (review): at once after the start lands, or at the at-risk verdict | at the verdict, 10 s on B, in every wiring (5.3) | every measured cure followed 10 to 12 s on B (AF20); a box only seconds on B is AM30's open case; AM30 may shorten it |
| The cure watch in the display wirings (review): automatic with the watch, or OFFERED until a tester | automatic on the verdict, the watch's limit stated, the offer named as the alternative in R7; **withdrawn 2026-12-05 (AD13): no watch, automatic** | then: the owner's AR12 (Control4 repairs without a click) and AR9's "reactive" are met; the limit is for his eye; now: "should happen automatically", and a watch that only made the cure offered was the offered-only path he ruled out |
| A window that closes with no sync (review): a fresh `HOLD_MS` from the close, or counted from the sleep | counted from the sleep: one resume at once, then SUSPENDED (7.6, section 9) | the bridge's cap counts from the area's stop, so a fresh hold would put the lamps back while the guard still meant to resume |
| A Control4 level write during a cure (review): an abort, or folded | folded into the cure's start (7.4 step 5.7) | an abort left the box in passthrough with no start for the rest of the window, for a press made because the lamp looked dim |
| The at-risk rule for the input the box slept on, after it left it (review) | at risk until a picture on it (5.3) | no run shows such a box linking at once; a false "at risk" costs one cure |
| Input correction: at once (no picture), after 15 s (lifecycle), report only (sleep paths) | 15 s, only away from unplugged and unconnected inputs, under AQ3; **re-decided 2026-12-04 by the owner: at the first confirmed read, whatever the other input holds, with a fight bound (AD8)** | then: O4 is the owner's, a person stepping through inputs must reach HDMI 3; now: "change it back no questions" |
| A target from "the input last seen with a picture" or "HDMI 1" | FORBIDDEN | Control4's connections are the source of truth (8.1) |
| The away input "else any other" | unplugged and unconnected only; plugged offered; connected FORBIDDEN (the re-seat only, since 2026-12-04) | PP 116/_1 |
| Idle cadence 5, 10 or 30 s | 10 s; **re-decided 2026-12-04 by the owner's polling constraint: 60 s, events first (4.8)** | then: halves the load; now: no rule at rest has a deadline (the pre-flight reads fresh, the bridge's area event reads at once), and Online's five-minute rule still gets four reads |
| Wake budgets (three versions) | 6 an hour overall; yield only after unexplained repeats; the idle timer always woken; **2026-12-04: no yield, no give-up; past 6 an hour a back-off of one wake per 10 minutes (AD7)** | the owner's "make sure it's awake", and AQ2's "no" |
| "One read in three timed out" (sleep paths) | about 4 % (5 in about 150 s) | the box's log |
| `linked` lags specs "3 to 4 s" | 2.7 to 5.9 s (n=9) | the box's log |
| `cecPowersave` in two offers | moved to the awake offer, with a migration of an existing record; **2026-12-04: one module (`own.lua`) and one record for every automation key, the inputs offer's record migrated into it (4.9)** | one writer per key; a beta house's values from before its click still go back at Forget Pairing |
| Extending `is_guard_tag` keeps writes out of `tko.set`'s cancel (no picture) | false: `tko.set` cancels before it reads the tag; 7.5 names each hook | [code: `driver.lua:1614-1631`] |
| `av.lua:605` as a second hazard (owner's-rules critique) | not a hazard: `_leave` tests for "Power save" explicitly | [code: `syncbox/av.lua:605`] |
| Ready including "no pending re-seat" | excluded, as is the picture | it would deadlock a dealer's gate on a second output |
| A per-firmware re-seat counter row | not built | house fact-gathering stays in VM tools |
| The sequence's wait before the cure (2026-12-05): a fixed time after the back write, after its landing, or the guard's link grace | 10 s after the back write lands (`RESEAT_WAIT_MS`, 7.4 step 4) | the healed re-seats gave the picture 4.4 to 6.8 s after the box was back (AF19); the landing is the first read that shows the box back, the same clock the measurements used; 20 s would leave a dim lamp twice as long for the one stuck start in three that needs the cure |
| A sequence and the budgets (2026-12-05): each step a try, or the sequence one | the sequence one try (7.4 step 8) | the owner's "count a sequence as one try"; the cure, the one power save, keeps its bound of two an episode and six an hour |
| Fix Sync Picture and the hour's budget: refused when spent, or counted only | counted, never refused (7.7) | a person's word, as the click of 2026-12-04 was; the budget bounds the driver's own loop, and a run fills it so the driver stops sooner |
| Fix Sync Picture: one handler for the action and the command, or two | one (the dispatch key `Fix_Sync_Picture`) | one behaviour and one set of texts; Composer's LUA_ACTION and programming's command reach the same name (13) |
| `ledMode` offered | left out | not asked for; `edge-cases-syncbox.md` §7 |
