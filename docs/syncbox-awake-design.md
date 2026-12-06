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
10.2, the cases in 11, the measurements in 14, the record in 15). In the
night of 2026-12-04 (01:25 to 01:42) the VM probe measured AM1 to AM5,
AM20, AM22, AM23 and #603's LM1 on the house box (#602); the revision of
the same day carries them: the facts AF15 to AF21 and U1 (1.2, 1.3), the
remedy for a sync with no picture, which becomes **a short sleep and wake
on the wired input** (the cure, section 7), the start recipes (5.3), the
reading R7 (2.2), the cases (11), the measurements (14), the split (16)
and the CHANGELOG line (16.5); a review of that revision the same day set
the cure's wake apart from Control4's writes, held it where R5 holds a wake,
defined its end when the sync does not come back, and moved the cure at a
start into an input at risk to AF20's measured 10 s (5.3, 7.4, 7.6). On
2026-12-05 the owner reversed his answer to AQ4 (#606, #613): the bridge's
put-back always fades each lamp back to its state from before the sync,
and nothing asked of a synced lamp during the sync is applied at the end;
the revision of that day carries it into 2.1, 2.2 (AD9, R8, N1 to N3),
2.4, 2.6, 7.6, 10, 11.5, 12, 14, 15, 16, 17, 18 and 19, and withdraws what
the last-word rule of 2026-12-04 had added. Later on 2026-12-05 AM10 ran on
the house (the cure is visible on a receiver's second output, the re-seat
is not) and the owner decided R7 (#606): the remedy for a sync with no
picture is **a sequence**, the re-seat first and the cure if there is still
no picture, automatic in every wiring, and a Composer action and a
programming command, **Fix Sync Picture**, run it once by hand; the
revision of that day carries it into 2.1, 2.2 (AD13), 2.4, 2.5, 2.6, 3.4,
5.2, 5.3, 6.2 to 6.4, section 7 (rewritten, 7.7 new), 8.4, 11.6, 12, 13,
14, 15, 16, 17, 18 and 19, and withdraws the cure watch, `seat.REMEDY` and
the Sync Box Settings click that offered the cure. The
code that depends on a measurement
marked "before" in section 14 waits for it; the build itself does not
(17.2). The coordinator's readings R3 to R8 and the nearest behaviours N1
to N7 (2.2; N1 and N3 withdrawn 2026-12-05) are built as written and
posted to #606 for the owner's look.
Every builder works against this text; a change goes through the
coordinator.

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
2026-12-03). [house #602 hh:mm:ss] is a measurement on the house's box in
the night of 2026-12-04 by the VM probe's scripts, one read a second on the
VM's clock, receiver playing (the raw logs stay on the VM; the table is the
#602 comment "Box measurements, 2026-12-04"). [code: file:line] is `main` at 4892af2. [verified: SDK file]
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
the sync, not only Control4's commands (reversed 2026-12-05, below); AQ5
confirmed, a sync the box starts
by itself while Control4's plan says off is stopped by the driver; LQ1 (the
Sync Intensity button's order) is "step down", carried by the #603 contract.

**AQ4 reversed (owner, 2026-12-05, verbatim; recorded on #606 and #613):**

> "The rule for retriggering a zone or room if someone changed those lights
> during the film: override their changes in deference to what the original
> state was. And in fact I'd like to do that for queued changes to the sync
> lights during an active sync. I think queueing them up doesn't make for a
> coherent user experience at the end of the film. You want the lights to
> come back up like they do at the movies. Or in the case of a bright room
> just fade away. That's a better outcome in nearly any scenario I can think
> of as opposed to going g to some color and level you may have set and
> aren't even thinking about any more."

**R7 decided (owner, 2026-12-05, #606, verbatim)**, after AM10 showed the
cure visible on the house's second output and the re-seat invisible (14),
and the coordinator recommended the re-seat first and the cure after it:

> "Lets take your reccomendation, yes the cure sequence, including
> escalting to the second cure if needed, should happen automatically,
> also there should be an action to do it in composer as a one off, as well
> as the ability to trigger the cure sequence manually in control4
> programming."

So a sync with no picture gets the sequence of section 7 by itself in every
wiring, and the Fix Sync Picture action and command run it once on demand
(AD13, 7.7).

So the state from before the sync wins again, as O11 had it, and the
put-back fades (AD9, 10.2). The scene-aware restore the same words ask for
(recall the room's or zone's scene from before the sync; off or warm white
by the room's light; fade up or away) is #613, its own contract built on
this one, and not part of #602 (18).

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
(rule 5 and B24 of `edge-cases-syncbox.md`) and O4 ("the driver never
switches back"). O11 (commands during a sync are not applied; the lamps go
back to their state from before it) was reversed on 2026-12-04 by the first
answer to AQ4 and stands again since 2026-12-05, amended only by "always
send", the fade and R8 (10.2). The amended rules are listed in 2.6; the
questions as asked and each answer are in section 15.

### 2.2 What they mean here

| # | Decision | Where |
|---|---|---|
| AD1 | The box rests awake in every wiring. The driver never rests it in power save (AR1, AD7; its one power save is the cure's few seconds, R7); Room Off and a source that leaves the box stop syncing and keep the picture | section 3 |
| AD2 | The driver checks on every read that the box is awake and wakes it when it sleeps, within bounds it says on Last Action | section 4 |
| AD3 | Before a sync starts in a room whose video passes the box, the box is checked (awake, on the input Control4 connects) and what is off is fixed: before the start where it can be, and by the cure after it where the input is at risk (5.3) | section 5 |
| AD4 | The earlier idea (the box set first, the receiver after) becomes the standing state: an awake box already waits on its input, where it slept on that input; after a wake elsewhere that input waits at risk, and the start gets the cure (SR0), or SR4 at rest where it is on (5.3). Where a dealer builds the start in programming, the driver offers what that scene needs to wait (5.4) | sections 4, 5 |
| AD5 | A sync with no picture is shown and repaired within bounds, by the sequence of AD13 (the re-seat, then the cure if needed); the input Control4 expects is kept; the guard and the put-back faults are fixed | sections 6 to 10 |
| AD6 | AQ1: once the box is paired, the driver turns the box's own power-save triggers off by itself and keeps them off for as long as the box is deployed in Control4: it writes them again whenever a read shows one on. No click. The values the box had are recorded once, so that Forget Pairing, and on a best-effort basis the device's removal, can put them back | 4.9 |
| AD7 | AQ2: the box never rests asleep. No sleep path: the driver never sends power save to rest the box, programming's Power Save command is kept for old programming but refused, no property lets the box sleep, and a box that sleeps anyway is woken. The one power save the driver sends is the cure's (a reading, R7, for his eye): 3 to 5 s asleep on the wired input, on a sync with no picture, ended by its own wake (held only where R5 holds a wake in the display wirings) | 3.4, 4.4 to 4.6, 7 |
| AD8 | AQ3: during a video or audio session through the box, an input Control4 did not select is put back at once, whatever the other input holds, in every wiring. No port conditions and no hourly cap; one bound against a fight loop, stated as engineering | 8.2 |
| AD9 | AQ4, **reversed 2026-12-05** (the first answer, "the last word wins", 2026-12-04, is withdrawn): the state from before the sync wins. When a sync ends, the bridge sends every lamp that streamed its state from before the sync, captured while it still read normal (PB2), whatever was asked of it during the sync, from Control4 or from Hue (the Hue app, a switch, a scene, a Hue automation): what was asked is overridden. The put-back always sends (the lamp keeps the TV's last frame otherwise, AF10) and fades, in one PUT with a transition of `PUT_BACK_FADE_MS` (3 s, 12). A Control4 command to a streaming lamp is refused as before #602 (D21) and says so; the one exception is a command given in the last seconds as the sync ends (R8) | 10.2 |
| AD10 | AQ5: the driver turns the box's own automations off by itself and keeps them off, as AD6 (auto-sync on link, CEC and hot-plug input switching; `linkAutoSync` under W2 is N4). A sync whose last Control4 word is not a start, while Control4's plan says off or Do not sync, is stopped by the driver (**confirmed 2026-12-04, #606**); a Control4 start is never stopped | 4.9, 8.4 |
| AD11 | The owner's polling constraint: events trigger the reads wherever one exists; the timer reads only where none can, each cadence stated with its rule and the reason no event replaces it; at rest the box is read every 60 s, fewer reads than a box resting in power save cost before | 4.8, AR11 |
| AD12 | LQ1: step down (Intense, High, Moderate, Subtle, then Intense again) | the #603 contract |
| AD13 | R7, **decided 2026-12-05** (the owner's words in 2.1): the remedy for a sync with no picture is a sequence, the input re-seat first (invisible on the house, AM10) and, when the box still has no picture `RESEAT_WAIT_MS` (10 s) after it is back on the wired input, the cure (a power save of a few seconds on that input, its wake and the start: visible on the house, but 11 of 11). AUTOMATIC in every wiring on the no-picture verdict, within the per-episode and per-hour bounds, a sequence counting as one try; the cure watch and every "offered only" path of the cure go. A Composer action and a programming command, both **Fix Sync Picture**, run the sequence once now, with no verdict needed, within the same gates, counted toward the hour's budget | 7, 7.7 |

**Readings the owner has not stated in his own words**, each the
coordinator's, marked for him to see; each is built as written unless he
says otherwise (R1 and R2 of the first revision, on AQ4 and AQ5, are now in
AD9 and AD10: the owner confirmed both, and reversed AQ4's on 2026-12-05).
R7, the one place where the driver sends the power save he said no to,
read as the "reason that solves a problem" his AQ2 answer asked for, was
**decided by the owner on 2026-12-05 as AD13** (the sequence, the action and
the command); its row below keeps the reading as it was put to him, and
AD13 and section 7 are what is built:

| # | Reading | Why | Where |
|---|---|---|---|
| R3 | A sync started from the Hue Sync app or another client while Control4's plan says off is stopped once too (the driver cannot reliably tell it from the box's own start); started again on the same link, it stands and is reported | AQ5's confirmed stop, bounded once per link as AQ5's alternative was | 8.4 |
| R4 | Outside a session the box is put back on Control4's input only on a receiver's second output with a room followed, where the TV cannot see it; the target there is the input Control4 last selected since the last Room On or Off, else the Composer connection. In the display wirings nothing is written at rest and the next start names Control4's input | the owner spoke only of an active session | 8.2 |
| R5 | In the display wirings a wake is held back where it could turn the TV or receiver on: the **sink watch**, latched per box once a wake was seen to wake the TV, holds the wakes while Control4 does not watch through the box until its Sync Box Settings choice clears it (the pre-flight wakes the box at each start); the **bypass hold**, while the room watches a source that skips the box, until Room Off or a start through the box; and a **`cec_usb` sleep** (the TV just went to standby), until Control4's next start-type intent; the last two also hold **a cure's wake** when Room Off (as a `cec_usb` sleep) or a source that skips the box (the bypass hold) comes during the cure's seconds of sleep (the sink watch cannot see a cure's wake, 4.6), until the next start through the box, which wakes it on the input it slept on (7.4). On a receiver's second output none of them applies | a wake that powers a TV on outside Control4 creates the problem AQ2's answer asks the driver not to create | 4.4, 4.6, 7.4, AC2, AC33, AC100 |
| R6 | A stop from the Hue app or another client while Control4's plan says sync stands: the guard releases it `unexplained` and does not resume it (resync rule 4, "a deliberate stop wins"; section 9), as a person's stop always has | the owner decided what is undone (the input during a session, a sync against an off plan, a sleep, the box's settings); he did not name a person's stop, and undoing it would fight the person in the room | 2.5 AR12, section 9, AC46 |
| R7 | **Decided 2026-12-05 as AD13**: the re-seat first, the cure only when the box still has no picture 10 s after it, automatic in every wiring (no cure watch, no offered-only path), and Fix Sync Picture as a Composer action and a programming command (7, 7.7). As put to the owner on 2026-12-04: **The cure sends power save** (new, 2026-12-04): on a sync with no picture that Control4 started, the driver puts the box in power save for 3 to 5 s on the wired input, wakes it and starts the sync again (the picture 8 to 9 s after the power save on the house). It is the one power save the driver sends: never a resting state (its wake goes even when the cure is interrupted, except where R5 holds a wake in the display wirings and while a firmware action runs), never from programming (Power Save stays refused), bounded (2 tries an episode, 6 an hour) and logged. In every wiring it runs on the no-picture verdict: 20 s without a picture, or 10 s after a start into an input at risk, the time AF20's stuck boxes had sat on it. On a receiver's second output it is automatic; whether the TV sees anything of it there is AM10, run before the house install (17.5), whose outcome is reported here for the owner. In line and behind a receiver it is automatic too, and it turns itself off for a box where it seems to turn the TV or receiver off (the cure watch, 7.2); that watch sees only the box's output link, so a TV or receiver that switches input or shows its own screen while it keeps the link is not seen, and it latches only after one such harm per box [assumed either way: unmeasured in those wirings]. The alternative there is OFFERED only until a tester's run. The alternative everywhere, one constant away (`seat.REMEDY`), is the re-seat | AQ2's "no" was about resting ("not for power saving reasons at least"), and AQ2 left a door open for "a reason that solves a problem": AM23 and four more runs gave the picture 5 times of 5, 10 of 10 with the ordinary wakes (AF20), where the re-seat gave it 8 times of 12 (AF19); the cure also needs no other input, so it works on HSB3 and on a box with every input used, and selects no picture Control4 did not route | 3.4, 7, AD7, AC97 to AC115 |
| R8 | **A Control4 command given as the sync ends is applied** (new, 2026-12-05): a Control4 light command to a lamp that streams, refused at the time like any (PB12), is the lamp's state after the sync when it came at most `LATE_COMMAND_S` (10 s) before its area's stop, or after the stop while the lamp still read as syncing; the put-back carries it, with the fade (PB11). Older commands are not applied (AD9). `LATE_COMMAND_S = 0` builds the strict reading: every command during the sync refused and dropped | the owner's words are about "queued changes ... during an active sync" and "some color and level you may have set and aren't even thinking about any more"; a Goodnight button sends Room Off and the lights' off to Director at once, and the off reaches the bridge a second or more before the box's stop does, so under the strict reading the room would fade back up after Goodnight. A command in the last seconds is the person's word at the end of the film, not a change queued during it, and Control4's own dimmers end in the state of the last command they were given (L9) | 10.2 PB11, AC60, AC123 |

**Nearest behaviours, for the owner's eye**: where an answer cannot be
carried out exactly as said (the reviews of 2026-12-04 found each), what is
built instead and why. Each is built as written unless he says otherwise:

| # | Answer | What cannot be done as said | What is built | Where |
|---|---|---|---|---|
| N1 | (withdrawn 2026-12-05 with the last word: the put-back sends the capture, not the bridge's view, so whether the lights module sees a streaming lamp's view at once no longer decides what the lamp gets; `RESTORE_FETCH` goes. What it still decides, what the device shows during the sync, is PB6b's follow-up on AM26) | | | PB6b |
| N2 | AQ4 (2026-12-05): "what the original state was" | the house lamp is a gradient lightstrip; a body of one colour flattens a gradient and stops an effect, and a dynamic or smart scene running before the sync cannot be restarted from a still view | the capture carries the lamp's gradient points and its effect, and the put-back sends them with it [assumed shapes, AM26's GET]; a dynamic or smart scene that ran before the sync comes back as its colours at the capture, still, until #613 recalls the scene itself. Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) 2.4): in a room session the scene itself is recalled (a dynamic scene moves again, a time-based scene is activated at the slot current when the room goes off); a lamp's gradient points and effect still go with its own put-back where the plan gives it one (Put each lamp back only, a failed return's fallback, an area with no session) | PB3, PB14, 12 |
| N3 | (withdrawn 2026-12-05: PB12-F, the bridge driver keeping refused commands for the end, served the last word; under AD9 nothing asked during the sync is kept, R8's last seconds aside) | | | |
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
   video starts, where the box slept on Control4's input; after a wake
   elsewhere that input waits at risk (5.3), and the start gets the cure
   after it (SR0), or SR4's sleep and wake at rest where it is on.
2. **A pre-flight inside the driver** at each start from rest: one fresh
   read, then the start the seat record calls for (5.2): the one-PUT start
   where the box slept on Control4's input, else the start and then the
   cure (SR0), in parallel with the receiver's and the TV's own boot, which
   took 6.5 s or more to give the box a picture on the house (1.2).
3. **A sync start gated on that read**: the driver's own sync starts only
   after the check (5.2).
4. **For scenes a dealer builds** (a keypad button, a programmed Watch): a
   Sync Ready variable, events and conditional and a Get Ready command, so
   the scene can wait for the box before it selects the source (5.4). A
   Navigator Watch pick reaches Director before any programming runs and
   cannot be held by a driver or by programming.

### 2.4 What the owner should know

- **The interim setting already keeps the house box awake.** AM1 read its
  idle timer, CEC and USB power save at 0 (AF15), so after Room Off it stays
  in passthrough until something outside Control4 turns it off. Its
  auto-sync and CEC switching on HDMI 1 are on, so a source that links at
  rest may start a sync by itself (AF16) until the first reads after the
  update turn both off (AD6, 4.9). Nothing is changed on the box from here.
- **A sync with no picture is repaired in two steps** (AD13, his decision
  of 2026-12-05, section 7). First the re-seat: the box goes to a free
  input for a second and back to the wired one, invisible on the house
  (AM10) and healing 8 stuck boxes of 12 (AF19). If the box still has no
  picture 10 s after it is back, the cure: a power save of 3 to 5 s on the
  wired input, its own wake and the start, which never failed (11 of 11)
  but on the house shows the receiver's "no signal" screen on the TV for
  those seconds and makes the lamp flicker (AM10). **The one power save
  the driver still sends is the cure's.** The sequence runs by itself after
  20 s with no picture, or 10 s after a start into an input at risk (a
  start after the box woke on another input), in every wiring, at most
  twice a sync and six times an hour; a box with no free input to re-seat
  through gets the cure at once. The **Fix Sync Picture** action (in the
  device's Actions in Composer) and the programming command of the same
  name run it once at once, when someone sees a problem (7.7). In line and
  behind a receiver the cure's few seconds may be seen on the TV; the cure
  watch that stopped it there is gone with his decision. The box is not
  left asleep by the cure, except in those wirings when Room Off or a
  source that skips the box comes during its seconds of sleep: the box
  then wakes at the next start through it (R5). A repair that brings the
  sync back raises none of the sync box's Power Save, Powered On, Sync
  Interrupted, Sync Ready or Sync Not Ready events, and the bridge puts no
  lamp back during it (7.6); the Hue Bridge's own Sync Stopped and Sync
  Started still fire for a cure, as for an HDMI resync.
- **Events 9 and 10 stay quiet at night.** With the box's own triggers off
  (AD6), a sleep is rare: a setting that came back on, the Hue Sync app, a
  power cut. Each one still fires Power Save and each wake Powered On (they
  stay honest, C1.9); the cure's own seconds fire neither (7.5).
- **Firmware updates.** Whether the box installs its nightly update while
  awake is unknown and takes longer than a minute to learn; it is parked
  (section 18) and watched on the Firmware row. An update that resets the
  box's settings is undone at the first reads after it (AC66).
- **Auto-sync.** A box that rests in passthrough would sync by itself when a
  source links, whatever Control4's plan says (SB73; the house box did, 13 s
  after a wake, AF16); before, power save prevented it. The driver turns auto-sync off (AD10) and stops a sync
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
- **The lights after a film** (AD9, 2026-12-05). With After A Sync Ends =
  Put the lights back, a few seconds after the sync ends every lamp that
  synced fades over 3 s back to its state from before the sync (its
  gradient's colours included), whatever was done to it during the film:
  a Hue Light or zone light command is refused while the lamp syncs, as
  before #602, and says so on Last Action; a change from the Hue app, a
  switch, a scene or a Hue automation is undone at the end. A command
  given in the last 10 s before the sync stops, or after, is applied as
  the sync ends (R8: a Goodnight button's off). A scene that was running
  before the film comes back as its colours, not as the scene; recalling
  the room's own scene is #613.
- **In line and behind a receiver ship partly assumed.** The stuck input,
  whether a woken box wakes the TV over CEC, what the TV shows from a box
  whose input is dark, and what a TV or receiver does when the box sleeps
  for a few seconds and wakes (the cure) are unmeasured there (section 14, parked). The acts
  that would be visible in those wirings are offered or reactive, not
  proactive (AR9), except the input put-back of AD8 and the repair of a
  dark sync of AD13, which the owner decided for every wiring.

### 2.5 Rules behind every section

They extend the eight rules of `edge-cases-syncbox.md` and the nine of the
resync design.

1. **AR1. Awake is the rest state.** The driver never rests the box in
   power save and never sends power save (`mode` `powersave`, `hdmiActive`
   false, `toggleHdmiActive`) to rest it, by itself or for programming: the
   Power Save command is refused (AQ2, 3.4). **The one power save it sends
   is the cure's** (AD13, 7.4): `{"mode": "powersave"}` on the wired input,
   on a sync with no picture that the re-seat did not repair (or on a box
   with no input to re-seat through), by itself or for Fix Sync Picture
   (the owner's action and command, 7.7), 3 to 5 s, ended by the cure's own wake, which is
   sent even when the cure is interrupted, with two exceptions: in the
   display wirings, when Room Off or a source that skips the box comes
   during those seconds, R5 holds it until the next start through the box;
   and a firmware action read during them leaves it to keep-awake's gate 5.
   A cure is a repair of seconds, never a resting state.
2. **AR2. A wake is a wake.** The keep-awake write and the cure's wake are
   `{"hdmiActive": true}` alone, in a PUT of their own (the queue's `alone`,
   16.2; SB34, on hardware AF16): never with `mode` or `syncActive`, which
   start a sync (SB31, SB32), never with `hdmiSource`, and never merged with
   a Control4 write, which waits for the first read after the wake's answer
   (a wake merged with Control4's input and start is AF18's stuck PUT). No
   input is selected while the box sleeps to choose where it wakes: the box
   takes such a selection, and it does not count (AF17).
3. **AR3. A failed read is never "asleep".** An unknown or contradictory
   state writes nothing (4.1). *Amended 2026-12-04:* a `device.action` the
   driver does not know is not such a state but a gate with a clock (4.5,
   gate 5): it holds the driver's writes `FIRMWARE_SETTLE_MS` from the
   first read that showed it, then counts as idle while the same value
   reads, said once on Attention, so a value no document names cannot hold
   keep-awake, the box's own settings and the cure for good (AR8).
4. **AR4. Control4 owns inputs.** Input writes go only toward Control4's
   own input: the input Control4 last selected, Director's route or a
   Composer connection (8.1), never a guessed one, except the bounded away
   step of the re-seat, the sequence's first step (AR6, 7.3); the cure
   itself selects only Control4's input. During a session an input Control4 did not
   select is put back at once, whatever the other input holds (AQ3, 8.2).
5. **AR5. The box's own automations are off while Control4 runs the box**
   (AQ1, AQ5): the driver turns them off by itself once the box is paired,
   writes them again whenever a read shows one on, and records the box's
   own values once so they can go back when the box leaves Control4 (4.9);
   under W2 `linkAutoSync` stays the box's own (N4). This replaces rule 5
   and B24 of `edge-cases-syncbox.md` for the sync box; the wiring settings
   (`arcBypassMode`, `soloMode`) still change only by a click, and the
   picture settings are never written (4.9).
6. **AR6. A remedy runs only on evidence** (an input at risk at a start,
   5.3, or a dark sync, section 6; at rest only under SR4, and by Get Ready,
   where `seat.SEAT_AT_REST` is on) **or on a person's word** (Fix Sync
   Picture, the owner's action and command, 7.7). The sequence (the
   re-seat, then the cure) is bounded, is invisible to programming, is
   tagged, and is kept by the guard and by the bridge (7.6).
7. **AR7. Control4 wins.** Any Control4 write supersedes a keep-awake,
   cure, re-seat, input-fix or plan-stop write, with two exceptions: a
   cure's wake after its sleep still goes, alone, and a Control4 write
   follows it at the first read after it (AR1, AR2, 7.4); and Control4's
   level and sync-mode writes during a cure are folded into its start, a few
   seconds later, rather than ending it (7.4 step 10). A settings write is
   never sent while a Control4 write waits, and one already out delays a
   Control4 write by at most its own request (4.9). A Control4 stop is never
   undone, and a Control4 start is never stopped by the driver (8.4).
8. **AR8. Every loop has a clock and a bound**, and a Last Action line when
   the bound is reached. Where the owner said "always" (a sleeping box is
   woken, a setting is kept off) the bound is a back-off that slows the
   driver down, never an end; elsewhere (the sequence, the input
   put-back) it ends the loop until Control4 acts again. Each bound is engineering
   against a fight with a person or another controller, not a policy. A
   person's Fix Sync Picture (7.7) is no loop of the driver's: it runs one
   at a time, only when asked, and counts toward the sequence's hourly
   bound, which then stops the driver's own repairs sooner.
   *Amended 2026-12-04:* the guard's resumes of a link that drops more
   than `CONFIRM_MS` after each one are such a loop, since a confirmed
   resume is off the try budget (section 9). A confirmed resume that does
   not hold (the link drops again within `FLAP_WINDOW_MS`, 30 s, of its
   confirmation, with the same contentSpecs as the drop before) counts:
   more than `FLAP_RESUMES` (6) of them in `FLAP_COUNT_MS` (10 minutes)
   end the guard's keeping for that link until Control4 starts the box
   again. A source's own resyncs (a new picture format, or a drop later
   than 30 s) never count.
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
    settings ride those reads (GET `/api/v1` carries `behavior`, SB1); the
    sequence hurries the poll to 1 s for at most its re-seat (the away
    step, then `RESEAT_WAIT_MS` after the box is back) and the cure's
    window and wait (35 s, 7.4), and an input put-back and a plan stop
    each add one confirming read (AF11).
12. **AR12. Control4 is the orchestrator** (owner, 2026-12-04). For the box
    it orchestrates, the driver acts without a click on what the owner
    decided: the box's own automations (AQ1, AQ5, 4.9), a sleep (AQ2,
    section 4), the input during a session (AQ3, 8.2) and a sync against an
    off plan (AQ5, 8.4); and, by R7 as he decided it on 2026-12-05 (AD13), a
    sync with no picture (the sequence, section 7). Anything else that happens outside Control4's
    purview is reported, not undone: a person's stop from the Hue app while
    the plan says sync stands (R6). Only the box's own API is written;
    Director, the room and other devices are never commanded (5.1).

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
| `hdmi-sync-design.md` 5.3 and contracts C1.9 (a manual change holds "until the source changes or sync stops") | | a cure's stop, inside its window, is no sync stop: a hand-set hold stays, and the cure's start carries the levels the box had (7.4, 7.6). **Superseded 2026-12-04 in its hold** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1 to LD3, LC37): the periods and their holds are removed; the cure's start still carries the levels the box had, and the session's levels are never written inside a seat window or while a remedy runs (its 3.2, 3.8) |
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

## 3. Rest awake

### 3.1 Room Off, and a source that leaves the box

- **In line and behind a receiver** (`syncbox/av.lua`): `OFF` queues
  `{"syncActive": false}` and tells the proxy `OFF` once a read shows it;
  `DISCONNECT_OUTPUT` without `OFF` (When The Source Leaves The Box) queues
  `{"syncActive": false}`. `ON` and `OFF` only show a power state in Composer
  and Navigator [verified: PP `8_audio_video_switch_proxy_commands/_27-OFF.md`,
  `_28-ON.md`], so Navigator showing the box off while it rests awake is only
  that display. The behind-a-receiver Listen path (#536) is unchanged,
  except that its wake and input write (`{"hdmiActive": true, "hdmiSource":
  "input1"}`, AF18's route on a box that slept elsewhere [code:
  `syncbox/av.lua:547-555`]) passes through `start_plan` like any start
  (5.2, AC113).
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
  records the input it slept on (5.3: with no seat record for the box yet,
  the input it reads asleep), so the next start that names another input is
  handled as at risk.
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
| Event 9 Powered On, event 10 Power Save | fire on POWER changes | unchanged; they fire for the rare sleep the box still takes (a setting that came back on, the Hue Sync app, a power cut) and for the driver's wake after it (honest, C1.9). The cure's seconds fire neither: the seat module's view holds POWER (7.5). Descriptions in `driver.xml` say so |
| Variable `POWER` (eighth, `on` or `powersave`) | | unchanged; variable ids follow `AddVariable`'s order, so it stays [code: `syncbox/programming.lua:153-164`] |
| Conditional `BOOL_POWERED_ON` | | unchanged |
| Command Wake | `{"hdmiActive": true}` | unchanged; wakes at once through the back-off and any hold of R5, and resets the back-off (4.6); the sink-watch latch itself stays until its Sync Box Settings choice |
| Command Power Save | `{"mode": "powersave"}` | **refused (AQ2)**: nothing is sent; Last Action `Not done: Living Room Sync Box stays awake; the driver no longer lets it rest in power save (#602)`; logged once per run at warning level so a dealer finds the programming that still calls it. The command keeps its name, its place and its sort order, because commands must not be removed from a released driver [verified: FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`]; its description in `driver.xml` becomes `Kept for old programming: does nothing, the box stays awake` [assumed: a description may change in an update; AM18 checks that programming naming it still resolves] |

Redefining Power Save under its old name as "stop syncing and stay awake" is
rejected: a command named "Put NAME in power save" that silently did
something else breaks "report what is known" (rule 7) and the spirit of the
update rule above. Refusing it is not that: nothing is done, and Last Action
says so. Room Off already stops syncing (3.1), so programming that called
Power Save at Room Off loses nothing it needed.

The owner will reconsider a sleep path only for "a reason that solves a
problem rather than creates one" (AQ2). Every problem on record but one
comes from a sleep the box rested in (1.2). **The one exception is the
cure** (R7, section 7): AF8's power save and wake on the same, wired input
repaired a box that synced with no picture, and on 2026-12-04 AM23 and four
more runs repeated it five times of five (AF20), where the re-seat failed
one time in three (AF19). The coordinator read it as the reason AQ2 left
open (R7), and the owner decided it on 2026-12-05 (AD13), after AM10 showed
the cure visible on the house's second output and the re-seat not: the
remedy for a sync with no picture is the re-seat first and the cure only
when the re-seat did not bring the picture (section 7). It is no sleep
path: no property and no schedule can ask for it, programming reaches it
only through Fix Sync Picture, which runs the whole sequence once on a
person's word (7.7; the owner asked for it), it lasts 3 to 5 s, and its
own wake ends it, sent even when it is interrupted, except where R5 holds a
wake in the display wirings (AR1). Programming's Power Save stays refused.
A house that wants the box dark for weeks unplugs it (AC44).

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
  "keep_awake" }`, in a PUT of its own (the queue's `alone`, AR2, 16.2). In
  power save it goes to passthrough on the current input (SB34, [verified:
  house #602 AM2, AF16: passthrough at the first read, 0.6 s]); a box whose
  input still has `linkAutoSync` 1 then syncs by itself once the input
  links (AF16), which the driver's settings write prevents (4.9).
- It is never sent while a Control4 write waits in the queue or a take-over
  runs. A Control4 write set before it goes out cancels it (`tko.set`,
  7.5): that write, planned by `start_plan`, carries its own wake where it
  needs one (5.2). One set while it is out waits for the first read after
  its answer, so the wake never shares a PUT with Control4's input or
  start (the queue's merge would otherwise join them, since a wake opposes
  only a power off [code: `syncbox/queue.lua:185-210`]).
  **Deviation (2026-12-04, the build's review):** only a Control4 write
  that wakes the box (`hdmiActive` true, or a start) cancels it, since only
  such a write carries its own wake; any other (a level, a stop, Room Off, an
  input alone) waits behind it as one set while it is out does, so Room Off
  still leaves the box awake (AD1) without a second wake.
- It neither arms nor clears the guard; the guard's rung 0 still releases
  `power` and never resumes after a sleep (AR2, section 9).
- No input is selected before the wake (AR2): the first revision's recipe
  SR1, a selection while the box sleeps, is a measured failure (AM3, AF17),
  and `seat:before_wake` is gone. The wake goes at once on whatever input
  the box sleeps on; the seat module notes the input it slept on from its
  own reads (5.3). At rest on a receiver's second output with a room
  followed, R4's put-back then moves it to Control4's input, which leaves
  that input at risk for the next start (5.3; SR4 behind a constant). At
  rest in the display wirings no input is written (R4), and the next start
  names Control4's input.
- Inside the seat module's cure window (7.6) keep-awake writes nothing: the
  sleep is the cure's, and the cure wakes the box itself (4.4, class
  `cure`).
- Powered On fires when a read shows the box awake (the box did wake), and
  Last Action names the cause (4.10).

### 4.4 Why the box slept, and what each cause gets

The driver orders no sleep but the cure's few seconds (AR1, 7.4), which
keep-awake leaves to the cure (class `cure`); every other sleep is one it
did not order. Each is classified at the first read that shows it, from what
preceded it, for the Last Action line and for the setting to write again;
**every class is woken** (AQ2), and the class only decides when (R5 is the
one departure, in the display wirings). A sleep's moment lies between the
last read that showed the box awake and the first that shows it asleep; a
window below counts when it overlaps that span, so a slower cadence (4.8)
only widens it:

| Class | Told by | Keep-awake |
|---|---|---|
| `cure` | the sleep comes inside the seat module's cure window (`seat:window()` of kind `cure`, 7.6): the driver's own `{"mode": "powersave"}`, tag `cure` | nothing inside the window (the cure wakes it, 7.4); a read after the window that still shows it asleep (the cure's wake lost or refused, or a cure ended by a firmware action) is woken at once, with no settle, through the gates of 4.5; in the display wirings, when Control4's Room Off (`a:room_off()`) came inside the window it is held as a `cec_usb` sleep is, and while `room()` reads `bypass` under the bypass hold (R5, 4.6); never counted toward `BUDGET`; Last Action names it (4.10) |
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
   (`none` [verified: house #602 AM1, AF15]; the actions themselves are
   `doSoftwareRestart`, `doFirmwareUpdate`, `checkForFirmwareUpdates`,
   verified per `syncbox-api-research.md` §2.5), and no
   firmware or build change seen in the last `FIRMWARE_SETTLE_MS` (120 s).
   The driver never sends `action` or `update` (SB111).
   *Amended 2026-12-04:* only the three firmware actions above hold the
   gate for as long as one reads (`checkForFirmwareUpdates` during a
   background check: `syncbox-behaviour.md` I184; a restart and an update:
   SB111). Absent, `""` and `none` are idle. Any other value, including a
   value that is not text (`state.lua` maps it to `unknown`), holds the
   gate `FIRMWARE_SETTLE_MS` from the first read that showed it and then
   counts as idle for as long as the same value reads, with one Attention
   line naming the value (keep-awake's, also on Last Action: `Living Room
   Sync Box has reported the device action "…" for 2 minutes; the driver
   does not know it and no longer waits for it`, gone when the box reports
   no action again) and a debug log line; a new value starts its own
   clock. Without this an unknown value at rest held keep-awake, the box's
   own settings (4.9), the cure (7.4) and Ready (5.5) for good (AR3, AR8).
   The clock is `syncbox/state.lua`'s `state.action_gate`, one per owner
   of the gate, each fed at every good read: keep-awake, `own.lua`, the
   seat module (`seat.C.FIRMWARE_SETTLE_MS`, keep-awake's value) and the
   driver (Ready and the gates it hands `own.lua` and the seat module).
6. Neither `device.overheating` nor `device.undervolt` (B25; a wake could
   defeat the box's own protection).

The gates delay a wake; none cancels it. A wake held by a gate goes at the
first read after the gate opens.

### 4.6 Bounds

- **Back-off** (against a fight loop, AR8): after `BUDGET` (6) wakes in a
  rolling hour per box, a wake that did not land included and the cure's
  own wakes not counted (class `cure`), keep-awake wakes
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
  a tester in line, AM9 for a second output]. A cure's wake can never
  latch it (the cure runs only with the output `linked`, 6.1 clause 7),
  which is why R5 holds a cure's wake after Room Off or a source that
  skips the box instead of watching it (7.4). The poller reads every 5 s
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

The driver's own writes (a wake, a cure's steps, a re-seat, a put-back, a
plan stop, a settings write) get the same `AFTER_COMMAND_MS` read and `AFTER_WRITE_MS`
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

The guard's 1 s while hurried (#586) and a remedy's 1 s (a cure for at
most `CURE_WINDOW_MS` plus `CURE_WAIT_MS`, 35 s; the re-seat for at most
`RESEAT_WAIT_MS`, 15 s; 7.4) are transitions: no event reports the box's
steps through them.

`p:set_idle(flag)`: the driver sets it true while no session runs (in line
and behind a receiver: no route and no Listen session, 8.2; second output:
the followed room off, or no room followed), the box is not syncing, the
guard is IDLE and no remedy runs; the poller ignores it while hurried,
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

AM1 read the house box (HSB2, API level 14, AF15): the four box-wide keys
0, and on input 1 `linkAutoSync` and `cecInputSwitch` 1, so on the house
the first write turns those two off. HSB1 has the same seven (its `hdrMode` and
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
   **Deviation (2026-12-04, the build's review):** none either while a
   cure's window is open (7.6): the client serves one request at a time, so
   a settings PUT between the cure's sleep and wake would lengthen the
   sleep; the key is written at the first read after the window.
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

The cure's `{"mode": "powersave"}` (7.4) is an execution write, not a
setting: it changes none of these keys, and none of them makes it last.

What the box does by itself with no setting for it (passing a source's CEC
on to the TV [assumed], its button) cannot be turned off through its API:
SB70 to SB77 name the only settings. The input put-back (8.2) and the plan
stop (8.4) undo what such acts change during a session or against an off
plan (AR12).

### 4.10 What the owner sees

| Where | Text |
|---|---|
| Status, waking | `Waking the box from power save` |
| Status, held | `Power save (waking it could turn the TV on); wakes at the next start` (the sink watch, a `cec_usb` sleep, and a cure ended by Room Off, R5); `Power save (the room watches a source that skips the box); wakes at Room Off or a start through the box` (the bypass hold, R5) |
| Status, a gate | `Power save (firmware update)`, `Power save (overheating)` |
| Status, backed off | `Power save (it keeps going to sleep); next wake in 8 min` |
| Last Action, one wake | `Woke the sync box from power save (its idle power save was on again; turned it off)`; `... (it slept while the controller restarted)`; `... (it was turned off outside Control4)`; `... (it stayed asleep after the picture repair)` (class `cure`) |
| Last Action, repeated | one line per hour per class: `Woke the sync box from power save 3 times in the last hour (turned off outside Control4)` |
| Last Action, the first settings write | `Turned off Living Room Sync Box's own automations so Control4 decides: idle power save (20 min), CEC power save, USB power save, auto-sync on HDMI 1 and 2, CEC switching on HDMI 1 (#602)`; on the house (AF15): `... so Control4 decides: auto-sync on HDMI 1, CEC switching on HDMI 1 (#602)` |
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
   | awake, on another input, Control4's input not at risk (it had a picture since the wake) | one PUT with `hdmiSource` as today (1.2: 1.1 s) |
   | asleep, having slept on Control4's input (the seat record, 5.3) | one PUT with the wake, as today, with no `hdmiSource` (`start_plan` drops a selection of the input the box already reads: the measured wakes on the input slept on carried none, and AR2 keeps the two apart) (1.2: 2.4 to 6.5 s to specs; AF20) |
   | asleep on another input, asleep on Control4's input selected while it slept (AF17), or awake with Control4's input at risk | the recipe of 5.3 (SR0: the start, then the cure on the at-risk verdict; on the AF17 route the cure is [inferred from AF20], AM32) |
   | unknown, offline, refused | as today: nothing sent, the last known state answered (I15, W23) |

4. **The sync start is gated on that read**: nothing starts before the
   check. A start the box refuses is reported as today.
5. **After the start lands**: the no-picture watchdog (section 6), with its
   at-risk bound (`NO_PICTURE_AT_RISK_MS`, 10 s) while the input is at
   risk, and the sequence (the re-seat, then the cure) on its verdict
   where 7.2 lets it run (SR0, 5.3).
6. **Room Off during a pre-flight or a remedy**: the off plan supersedes
   (the queue's latest-wins) and the seat module aborts. A cure whose sleep
   is not yet out sends nothing more (its sleep cancelled). One whose sleep
   is out still sends its wake, alone, and Room Off's `{"syncActive":
   false}` follows at the first read after it; in the display wirings it
   sends none, and the box stays asleep under R5's hold until Control4's
   next start through it, which wakes it on the input it slept on (7.4). A
   re-seat that left the box on the away input still sends its back write.
   So the box rests awake on Control4's input wherever R5 does not hold it
   (7.4, 7.6).

### 5.3 Inputs at risk, and the start recipes

**The seat record** (in `syncbox/seat.lua`, persisted per box id;
rewritten 2026-12-04 from U1): at the read that shows the box asleep,
whoever put it there, `slept_on` is the input of the last read that showed
it **awake** before that read. The seat module persists both `slept_on` and
that last awake input (`awake_on`, written only when it changes), so a
sleep across a driver restart or a silence is recorded from the last awake
read before it (AC9, AC108). An input selected while the box sleeps does
not count (AF17), so the input an asleep box reads is used only when no
seat record exists for its box id (a first install, a new box) [assumed:
nobody selected an input while it slept]. A cure's sleep on B sets
`slept_on` to B like any other. From the read that shows the box awake
again, whoever woke it, **an input B is at risk** while no read since that
wake has shown a picture on B (non-zero specs and `videoSyncSupported`
true) and either B differs from `slept_on` or a read since the wake has
shown the box on another input than B (a box that woke on B with no signal,
left it and came back is not measured, U1, so it counts as at risk; on a
second output a false "at risk" costs one re-seat nobody sees there, AM10,
and the cure only where the box still has no picture after it). Switching to
B, once or twice, or away and back, does not end it (AF18, AF19). It ends
at a picture on B (a box that had a picture on B since its wake links B
again at once: 1.2's 22:09:25 and 22:28:34, SB134) or at the next sleep (a
new `slept_on`). The test is made before the write; the start remembers it
selected an at-risk input until a read shows a picture on B, a remedy ends,
or the plan changes. The first revision's union of H-a and H-b goes with
them (U1).

| Recipe | Steps | Status | Used |
|---|---|---|---|
| **SR0** (the default as shipped; rewritten 2026-12-04; since 2026-12-05 the sequence, AD13) | the start as today; when B is at risk, the sequence (section 7: the re-seat, then the cure if there is still no picture 10 s after it) on the watchdog's verdict with its at-risk bound (`NO_PICTURE_AT_RISK_MS`, 10 s of dark reads on B, 6.2), in every wiring, where 7.2 lets it run | measured: the at-risk start synced with no picture 16 times of 16 (AF18); the re-seat 10 s or more after such a start gave the picture 8 times of 12 (AF19: its 4 failures came right after AM3 to AM5, one of them 2 s after the start), and the cure after 10 to 12 s of it on B 5 times of 5 (AF20); whether a cure sooner after the start works too is AM30's; on the AF17 route (a selection while asleep) the cure is [inferred from AF20], AM32; a cure that runs while the receiver still boots leaves the box awake on the input it slept on, which links when the signal comes [inferred from 1.2's 22:14:04, n=1, a wake of a box that had slept after a picture; AM6] | everywhere, until AM30 says otherwise |
| SR1 (withdrawn 2026-12-04) | asleep on another input: `{"hdmiSource": B}` alone while asleep, then the wake | **measured failure** (AM3, AF17): the box takes the selection and stays asleep, but woken on B it syncs with no picture | never |
| SR2 (withdrawn 2026-12-04) | after a wake on another input at rest: away 3 s, then B | **measured failure** (AM4: the wake, input 3, input 1 gave no picture; AF18) | never |
| **SR3** (new) | a start with the box asleep on another input, or awake with B at risk: the wake alone if it sleeps, `{"hdmiSource": B}` alone, a read that shows B, then the cure's sleep, wake and start (7.4) in place of the start, so the box wakes on the input it was awake on. The cure's start is then the plan's own start: it carries the start's fields, tag and callback (av's or follow's), so the guard arms on its landing and Control4's last word is `start` (8.4) | [inferred from AF20: every wake of a box that slept awake on B gave the picture; in AF20's cures the box had sat on B for 10 s or more before the sleep]; the sequence itself, with the box only a read on B before the sleep, is AM30 | on a second output, in place of SR0, if AM30 holds (it saves the stuck start's 10 s or so of a dim lamp) |
| **SR4** (new) | at rest on a receiver's second output with a room followed (R4), after the box woke on another input and the put-back moved it to B: the cure's sleep and wake on B with no start, so the box rests awake on the input it slept on. Its window closes at the first read that shows the box awake on B, which is its success (no picture is asked at rest); no second try; the view holds the sync as it was, off (7.5) | inferred as SR3; whether a box that woke on B with no signal links when the receiver comes on later is AM6 | at rest on a second output only, if AM6 and AM30 hold (`seat.SEAT_AT_REST`, off as shipped) |

`seat.RECIPE` names the start recipe (`"SR0"` or `"SR3"`) and
`seat.SEAT_AT_REST` turns SR4 on; switching either is a one-line change plus
its specs. **FORBIDDEN** in every recipe: a measured stuck sequence (a wake
on another input, then B by any route of AF18) with no cure or watchdog
after it; a selection while asleep used to choose where the box wakes
(AR2); and SR1, SR2 or the re-seat at once after the start (AM5) as the
remedy. The sequence's re-seat is none of these: it comes on the verdict,
10 s or more after the start, and the cure follows it when it does not
heal (AD13, 7.4).

### 5.4 What programming gets

All additions; no id changes [verified: FUND
`14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`].

| Item | Detail |
|---|---|
| Variable `SYNC_READY` (BOOL), the eleventh | added last in `OnDriverInit` [verified: API `36_variable/_1-AddVariable.md`: variables belong in OnDriverInit, or programming on them may fail after a Director restart]; volatile like `SYNC_INTERRUPTED` (starts at 0, never persisted) |
| Event 16 Sync Ready, event 17 Sync Not Ready | fired only on a settled change (the new value on two reads at least 2 s apart), the variable set first (C1.9); never at the baseline after a start [verified: API `7_event/_4-FireEventByID.md`, from 2.8.0, not in OnDriverInit] |
| Conditional `BOOL_SYNC_READY` "Sync Ready" | through `TestCondition` like the other BOOL conditionals [verified: FUND `10_conditionals/_4-USINGTHETESTCONDITIONFUNCTION.md`, `_8-XMLINABOOLEANTYPECONDITIONAL.md`] |
| Command Get Ready | wakes the box (4.3) and puts it on Control4's input where the wiring names one (8.1), with SR4's sleep and wake on that input where `seat.SEAT_AT_REST` is on; starts no sync. A Control4 start-type intent: it wakes through the back-off and any hold of R5, and resets the back-off (4.6); its input is a Control4 selection (8.2). On a box that slept on another input, Get Ready without SR4 is AM4's route (the wake, then B): Ready then reads 1 on a box whose start will still need the cure (SR0, 5.3), since Ready leaves the at-risk record out (5.5); with `seat.SEAT_AT_REST` on, Ready rises only after SR4's window closes (7.6). Last Action `Getting the sync box ready on HDMI 1` |

**The dealer's gate** (for the manual): a button or scene that wants the box
ready first does "If Sync Ready, select the Watch source; otherwise run Get
Ready and set a user variable `pending`", and on Sync Ready "If `pending`,
select the source and clear `pending`". It needs no programming delay (whether
Composer offers one is not in the SDK documentation; AM18 asks the Composer
session). It holds back only the starts the dealer builds, and it costs the
box's time to be ready before the receiver starts, so it pays only if AM6
shows that "the box set first, the receiver after" avoids the stuck input
where a start from rest does not (with SR4; without it, an at-risk start
gets the cure anyway, SR0).

### 5.5 Ready per wiring

`SYNC_READY` is 1 when the box is paired, trusted, online and not refused;
`model.awake` true; the bridge link `connected`, `streaming` or `busy` (a
start would sync or take over, O12) or not reported; an area set; no firmware
action; and, where the wiring names Control4's input (8.1), the box is on
it. **A picture is not part of it**, and neither is an input at risk: on a
second output the box sees a picture only after the receiver is on, so a gate
that waited for either before turning the receiver on would never open.
Inside a cure window Ready is computed from the seat module's view (the box
held awake on B, 7.5), so a cure moves neither `SYNC_READY` nor events 16
and 17. Where `seat.SEAT_AT_REST` is on, a put-back or Get Ready that will
be followed by SR4 does not raise Ready at its input write: Ready rises
when SR4's window closes, so a dealer's gate does not open on a box about
to sleep for its few seconds.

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
  a remedy (a re-seat's window closing at its back write's landing, a
  cure's window closing), a
  Control4 input write landing, and the last read that was not dark. `NO_PICTURE_AT_RISK_MS` (10 s) applies instead while the input is at
  risk (5.3): the time AF20's stuck boxes had sat dark on B before the cure
  that gave them the picture. Within an episode a new verdict of this clock
  after a failed sequence starts no second try; 7.4 step 9's `REMEDY_GAP_MS`
  does.
- Why 20 s: the slowest good start measured gave specs 6.5 s after the wake
  and `linked` at 10.5 s, with the receiver powering on (1.2), so 20 s is
  three times the picture's own time. A resync is not dark (it reads
  `syncing` false, AF9). A receiver slower than that (other models are
  [assumed: up to about 30 s]) costs at most one sequence that shows
  nothing yet (its re-seat invisible, AM10; its cure, if the receiver is
  still booting, the boot's own blank screen), and the box then wakes on
  the input it slept on, which links when the signal comes (1.2's
  22:14:04); AM7 measures a cold start.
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
| A source asleep that keeps +5 V | **not told apart**: it reads like the stuck box. The cost is bounded by the remedy's tries (two sequences: each a re-seat, invisible, and a cure of about 9 s, which shows the receiver's "no signal" screen on the house, AM10), then `is the source on?` | [assumed]; AM21 |
| The receiver off or booting (behind a receiver, second output) | Room Off ends the plan; booting is covered by the debounce; a receiver in standby may read `unplugged` | [assumed]; AM21 |
| A resync the guard rides out | `syncing` false (clause 1) | [house #598] AF9 |
| A format the box cannot sync | specs present and the flag false: clause 5 fails; reported with the guard's gate-10 words, never cured or re-seated | [code: `syncbox/guard.lua`, gate 10] |
| Music mode | clause 1 | |
| The TV off, in line or behind a receiver | the output not `linked` (clause 7) | [assumed] |
| Another app streaming | `busy` (clause 2) | |
| The box on another input | clause 3; section 8 | AF7 |
| A sync Control4 did not start (the Hue app, the box's auto-sync, in line after a Director restart) | while Control4's plan says off or Do not sync and its last word is not a start, it is stopped (8.4); otherwise dark is reported, with no automatic remedy (7.2) | |
| Overheating, undervolt | not excluded from the verdict; B25's text leads Status; no step of the sequence while either holds (7.4's gates) | [assumed] |

### 6.4 What the owner sees

| Where | Text |
|---|---|
| Status, dark | `...; no picture on HDMI 1 (no signal while syncing)` appended to the sync text, as the guard's note is today [code: `driver.lua:604-611`] |
| Status, dark but legitimate | after the same debounce, with no remedy: `...; no picture on HDMI 1 (no cable or the source is off)` for an input that reads `unplugged`; `...; no picture (the TV or receiver is off)` for an output that is not linked in the display wirings |
| Status, dark and not repaired by itself (7.2's last rows) | `...; no picture on HDMI 1 (no signal while syncing; Fix Sync Picture repairs it)` |
| Status, the sequence (rewritten 2026-12-05) | `...; no picture on HDMI 1: re-seating the input` through the re-seat and its wait, `...; no picture on HDMI 1: waking the box again on it` through the cure (the sync text held through the cure, 7.5); for Fix Sync Picture `...; Fix Sync Picture on HDMI 1: re-seating the input` and `...; Fix Sync Picture on HDMI 1: waking the box again on it` |
| Last Action, success by the re-seat | `No picture on HDMI 1 for 20 s while syncing: re-seated the input (via HDMI 3); picture back after 7 s` (the seconds as measured, from the sequence's first write) |
| Last Action, success by the cure after the re-seat | `No picture on HDMI 1 for 20 s while syncing: re-seated the input (via HDMI 3), still no picture 10 s later, so put the box in power save for 4 s and woke it on HDMI 1; picture back after 23 s` |
| Last Action, success by the cure alone | `... put the box in power save for 4 s and woke it on HDMI 1 (no free input to re-seat it through); picture back after 9 s`; a re-seat whose write the box did not take: `... could not re-seat the input, so put the box in power save for 4 s and woke it on HDMI 1; ...`, or, with the picture back before the cure's sleep, `... could not re-seat the input; picture back after 3 s` |
| Last Action, at risk | `HDMI 1 was selected after the box woke on HDMI 2 and had no picture for 10 s: ` followed by the steps as above |
| Last Action, Fix Sync Picture (7.7) | at once `Fix Sync Picture on HDMI 1: re-seating the input, then a short power save and wake if there is still no picture` (with no free input, `Fix Sync Picture on HDMI 1: a short power save and wake if there is no picture (no free input to re-seat it through)`); at the end, with no free input on a box that shows a picture, `Fix Sync Picture on HDMI 1: the box shows a picture there, so nothing was sent (no free input to re-seat it through)`, else `Fix Sync Picture on HDMI 1: ` followed by the steps, `; picture back after 7 s` (or `; picture there after 2 s (it was there before too)`, or nothing on a box that does not sync and got the cure, whose wake ends it); `Fix Sync Picture on HDMI 1: still no picture after ` the steps `; is the source on?`; `Fix Sync Picture on HDMI 1 ended: ` and why (Control4 acted, the box did not answer); refused: `Fix Sync Picture not done: ` and why (7.7) |
| Last Action, SR4 (where `seat.SEAT_AT_REST` is on) | `Woke the box again on HDMI 1 so it is ready (it had woken on HDMI 2)` |
| Status, music at risk (a Listen start behind a receiver, 7.2) | `...; HDMI 1 may have no signal (the box woke on HDMI 2): Fix Sync Picture repairs it`, with Attention |
| Last Action, over the hour's budget | `No picture on HDMI 1 while syncing; not repaired by itself (6 repairs in the last hour; Fix Sync Picture repairs it now)` |
| Last Action, give-up | `Still no picture on HDMI 1 after repairing it twice; stopped trying (Fix Sync Picture, in the device's Actions or from programming, tries again)` |
| Status, give-up | `...; no picture on HDMI 1 (repaired twice; is the source on?)`, with Attention `Still no picture on HDMI 1: is the source on? (Fix Sync Picture repairs it again)` |
| (withdrawn 2026-12-05) | the cure watch's Attention and the `seat.REMEDY = "reseat"` texts |

Every step of a remedy is logged at info level with its tag, and a give-up
at warning level. No new event or variable for "no picture" (section 18).

## 7. The remedy: the re-seat, then the cure (the sequence)

Rewritten 2026-12-04 from the night's measurements (AF16 to AF20), and
again on 2026-12-05 from AM10 and the owner's decision of R7 (AD13, his
words in 2.1): the remedy for a sync with no picture is **a sequence**. The
input re-seat goes first, because AM10 saw it invisible on the house; when
the box still has no picture `RESEAT_WAIT_MS` (10 s) after it is back on the
wired input, the cure follows, because it never failed. Both are
automatic in every wiring, and Fix Sync Picture (7.7) runs the same
sequence once on a person's word. `seat.REMEDY`, which chose one or the
other, and the cure watch are withdrawn.

### 7.1 Facts

- **The re-seat** (AF19): another input for 1 to 4 s and back gave a
  picture 4.4 to 6.8 s after the box was back in 8 runs of 12, 1 s away as
  good as 3 or 4 s (AM20); counted from its first write, 7 to 8 s with 1 s
  away and 9 to 10 s with 4 s away [house #602 01:32:08, 01:33:08,
  01:38:40, 01:42:03]; the box kept `syncActive` true and the area active
  through it (SB39's "keeps the mode", [house #598]). Its 4 failures came
  right after AM3, AM4 and AM5, one of them 2 s after the stuck start
  (AM5); no rule separates them (U1). While the box sat on the away input
  the lamp showed what the box streams from an empty input, a very dim
  white [house #598 22:08]; the dark sync already looked like that.
  **Invisible on the house** (AM10, 2026-12-05: input 2 for 3 s, then
  input 1, during play on the receiver's second output; the video stayed
  smooth, twice).
- **The cure** (AF20): on a box stuck with no picture on input 1 for 10 to
  12 s, `{"mode": "powersave"}`, 3 to 4 s, `{"hdmiActive": true}` alone, 2
  to 3 s, then the start: a picture 2.4 s after the start, 5 s after the
  wake, 8 to 9 s after the power save, five runs of five, after two of the
  stuck routes (the one-PUT start, three times; the wake, input 3, input 1
  and the start, twice) [house #602 01:34:09 to 01:41:02]. With the ordinary
  wakes, every wake of a box that went to sleep while awake on the wired
  input brought the picture: 10 of 10 (nine traced, AF20), **11 of 11 with
  AM10's**. Every PUT of it was sent alone; the only longer sleep of a
  stuck box on record is AF8's 11 s (n=1). **Visible on the house** (AM10:
  power save about 4 s, the wake, the start; the picture and the sync back
  about 3 s after the start; meanwhile the TV showed the receiver's own
  "no signal" screen and the lamp flickered). So on a receiver's second
  output the box's sleep makes the receiver re-handshake its main output
  too: U2's suspected cause is seen, and the cure's assumed invisibility
  there is not so.
- **What failed on the same box**: the same input again, `hdmiActive` again,
  `syncActive` off and on (1.2); selecting B while asleep (AM3, AF17); B as
  the second switch after the wake (AM4); the re-seat at once after the
  stuck start (AM5); and the re-seat later, 4 times of 12 (AF19).
- **What each costs.** The re-seat keeps the sync and the area (above): no
  stop, nothing for the bridge, the guard or programming to see but the
  input (7.6). The cure stops the stream for 6 to 7 s (the power save's PUT
  to the start's by the probe's log), so the bridge's area goes inactive and
  the lamp keeps its last frame (AF10) unless a put-back writes to it: the
  keep prevents that (7.6); AM10 saw it flicker as the stream stopped and
  started. While the box sleeps its own output carries nothing: on a
  receiver's second output the receiver re-handshakes its main output
  (AM10); in line and behind a receiver the TV or the receiver loses the
  box's signal for those seconds [assumed: parked].
- **Why the sequence** (AD13): the re-seat heals two stuck boxes in three
  where nobody saw it on a receiver's second output (AM10; in line and
  behind a receiver it may make the TV or receiver handshake again, 7.2
  [assumed]); the cure heals the rest where the re-seat did not,
  at the price of a few seconds of "no signal" on the TV. Together they
  bring the picture every time on the house (the cure never failed) and
  show the TV's blank screen only one time in three. The cure needs no away
  input, so a box that has none (HSB3, every input used) gets it alone.
  Its price in time: a stuck start that the re-seat heals has its picture
  about 7 s after the verdict, one that needs the cure about 23 s after it
  (7.4).

### 7.2 When, per wiring

| Wiring | What the sequence shows | Class |
|---|---|---|
| Receiver's second output | the re-seat nothing (AM10, twice); the cure the receiver's "no signal" screen on the TV for a few seconds and a lamp that flickers (AM10); the lamp stays as dim as the dark sync otherwise | AUTOMATIC on a dark verdict (section 6): 20 s, or 10 s after a start into an input at risk (SR0, 5.3) |
| In line, behind a receiver | on a dark verdict the TV already shows nothing from the box [assumed: parked for a tester]; the re-seat may make the TV or receiver handshake again (a second or two of its own blank or "no signal" screen) [assumed], the cure a few seconds with no signal from the box and a new handshake after the wake [assumed: no TV or receiver turns off or changes input when its source sleeps for a few seconds; parked] | AUTOMATIC on a dark verdict only (AR9), the at-risk bound included; FORBIDDEN with the output not linked or the input unplugged (6.1 clauses 4 and 7). **The cure watch of 2026-12-04 is withdrawn** (AD13: "should happen automatically"): what the cure does to a TV or receiver in these wirings stays parked (section 14), and the sequence's bounds (two an episode, six an hour, 7.4) are what limits it |
| HSB3 (one input), a box with every input used or plugged | the cure alone (no away input, 7.3) | as its wiring |
| A music sync (Listen behind a receiver, a music start): no dark verdict exists (6.1 clause 1) | | a music start into an input at risk (5.3) gets Status and Attention naming Fix Sync Picture (6.4); nothing automatic |
| Any wiring: a sync Control4 did not start, a plan that is not sync, the guard not ARMED or confirming (HOLDING and SUSPENDED have their own clocks; IDLE under `Leave it` or Do not sync; SR3 and SR4 excepted, 7.4), over the hour's budget | | not automatic: Status names Fix Sync Picture (6.4), whose run is the person's (7.7) |

A box in power save is never repaired: it is woken first (section 4), and
the seat record then decides (5.3).

### 7.3 The away input (the re-seat's)

The cure selects no other input, so nothing here applies to it.

- **Automatic:** the lowest-numbered input other than Control4's that reads
  `unplugged` and has no Composer connection (`sources:upstream`, through
  `GetBoundProviderDevice` [verified: API
  `32_serial_network_device/_4-GetBoundProviderDevice.md`; not during
  OnDriverInit]).
- **Fix Sync Picture only** (a person's word, 7.7, as the Sync Box Settings
  click of 2026-12-04 was): with no automatic one, an input that reads
  `plugged` with no Composer connection: its source could show for a
  second, or wake if the box passes CEC on an input change [assumed]. AQ3's
  "whatever the other input holds" is about putting Control4's input back
  (8.2); the away step instead selects a picture Control4 did not route, so
  its rules stay as they were.
- **FORBIDDEN:** an input with a Composer connection: selecting it would
  select another Control4 device's picture, which Control4 advises drivers
  against [verified: PP
  `116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`].
- With no away input (every input used or connected, HSB3): the sequence
  starts at the cure (7.4 step 5).

### 7.4 The sequence and its bounds

1. **Trigger:** a dark verdict (6.2; under SR0 its at-risk bound, 10 s,
   5.3) where 7.2 makes it automatic, or Fix Sync Picture (7.7). SR3 and
   SR4 (5.3, behind their constants) are the cure alone, with no re-seat:
   they are start recipes, not a repair of a dark sync.
2. **Gates**, at each write: two good reads of the box awake at least 1 s
   apart before the first write (AF11; a read that shows the box asleep
   starts them again, so a run on a box asleep waits for two awake reads,
   7.7); the box awake; no Control4 write waiting in the
   queue and no take-over asking or waiting (gate 4 of 4.5); no firmware
   action and no firmware or build change in the last `FIRMWARE_SETTLE_MS`
   (gate 5); neither overheating nor undervolt (gate 6); for a verdict's
   sequence the guard ARMED and not confirming (7.2), for Fix Sync Picture
   the guard not HOLDING; for SR3 (the plan's start pending, the guard not
   armed yet) and SR4 (at rest, the guard IDLE) neither; for a verdict's
   cure after the escalation, the dark verdict itself (step 4). A gate that holds
   before a step delays it, at most until the job's cap
   (`CURE_WINDOW_MS` + `CURE_WAIT_MS`, 35 s, from the trigger or from the
   escalation), when the try ends as failed; once the cure's sleep is out,
   only an abort or a firmware action (below) changes the steps.
3. **The re-seat**, where an away input exists (7.3) and the box has more
   than one input: `{"hdmiSource": away}` alone, tag `{ kind = "reseat",
   step = "away" }`, the poller hurried to 1 s; a read that shows the away
   input; `RESEAT_AWAY_MS` (1 s, AM20) after it, `{"hdmiSource": B}`, tag `{
   kind = "reseat", step = "back" }`. The back write is queued only after
   that read: the queue's latest-wins would otherwise supersede the away
   write before it is sent [code: `syncbox/queue.lua` header, "Latest
   wins"]. The poller stays hurried through the re-seat and its wait, also
   when the step began late in the trigger's cap (a box that woke late): the
   re-seat's window and wait bound it, and the escalation arms its own cap.
   A box not on B at Fix Sync Picture (moved there at rest) gets the
   back write alone: it comes to B from another input, which is what a
   re-seat does. The window (kind `reseat`, 7.6) runs from the away write
   until the back write lands, at most `RESEAT_WAIT_MS` after the away write
   (then the back write goes at once). The sequence is counted as one try
   at its first write (step 8).
4. **Its success, or the escalation.** A read that shows a picture on B
   (non-zero specs and `videoSyncSupported` true, and the box syncing where
   it synced at the trigger) at any time after the back write is the
   sequence's success: no cure. Otherwise, `RESEAT_WAIT_MS` (10 s) after
   the back write landed (a read showed the box back on B), the cure
   follows. **Why 10 s:** the re-seats that healed gave the picture 4.4 to
   6.8 s after the box was back (AF19; AM20's 5.7 and 5.8 s), and the
   picture's fields come before the link (AF5: `linked` 2.7 to 5.9 s
   later; SB134: an input that had a picture links back within about a
   second), so 10 s covers the slowest measured heal with about 3 s to
   spare; a longer wait only lengthens a dim lamp, a shorter one would cure
   boxes the re-seat was about to heal. It is the at-risk bound's own
   length, the time AF20's boxes sat dark before the cure. A picture that
   comes after the escalation began but before the cure's sleep is out is
   the re-seat's late success: no cure (the box put on B by the cure's
   input step included). **For a verdict's sequence the dark verdict is one
   of the cure's gates** (review of 2026-12-05): a read on B that shows no
   dark verdict after the escalation (in line or behind a receiver, a TV
   that handshakes again after the re-seat and reads the output `plugged`
   for a moment; a blip of the bridge's state; an input that reads `linked`
   with no signal) holds the cure as a gate does, since 7.2 forbids the cure
   with the output not linked or the input unplugged; the next dark read
   lets it go; held up to the cap, the try ends as failed (step 8). The try
   is already counted, so it never just ends there: an episode left with a
   counted try, no second try and no give-up would show a dark sync with no
   repair and no hint. Where nothing was sent before the picture (no free
   input and the box already on B), there is no repair to claim: a verdict's
   sequence ends as its verdict does (Status loses the dark note, nothing
   said), and Fix Sync Picture says `the box shows a picture there, so
   nothing was sent` (7.7).
5. **The cure** (the escalation, or the sequence's first step with no away
   input; a re-seat whose away or back write the box refused or did not
   take also escalates, since the cure needs no other input). The gates of
   step 2 apply at its first write; the re-seat's own reads count as the
   two good reads. Then, as written on 2026-12-04:
   1. **The input**, only if the box is not on B (Fix Sync Picture with no
      re-seat, SR3; a dark verdict is judged on B, 6.1): `{"hdmiSource":
      B}` alone, tag `{ kind = "cure", step = "seat" }`, and a read that
      shows the box awake on B.
   2. **The window opens** (`seat:window()`, kind `cure`, 7.6) with the
      sleep write, and the poller is hurried to 1 s.
   3. **The sleep:** `{"mode": "powersave"}` alone, tag `{ kind = "cure",
      step = "sleep" }`.
   4. **The wake:** at a read that shows the box asleep (`model.awake`
      false), `CURE_SLEEP_MS` (3 s) after it, `{"hdmiActive": true}` alone
      in a PUT of its own (the queue's `alone`, AR2, 16.2), tag `{ kind =
      "cure", step = "wake" }`; if no read shows it asleep within
      `CURE_STEP_MS` (5 s) of the sleep's answer, the wake goes then anyway.
      The wake is queued only after that read (the sleep write is then
      done), or at `CURE_STEP_MS`: queued earlier, the queue's latest-wins
      would end the sleep as superseded before it is sent or confirmed,
      since a wake opposes a power off [code: `syncbox/queue.lua` header,
      "Latest wins"]. A Control4 write set while the wake waits or is out
      waits for the first read after its answer, so the wake shares no PUT
      with an input or a start (AF18's stuck PUT). A read before the wake
      that shows a firmware action (gate 5) ends the try as failed: the
      cure sends nothing more, its window closes, and keep-awake wakes the
      box under its own gate 5 (class `cure`, 4.4). [measured: 3 to 4 s from
      the sleep's PUT to the wake's, no read between (AF20); with the
      asleep read first the box sleeps about 4 to 5 s. Of a box stuck as
      AF18, only these, AM10's about 4 s and AF8's 11 s (n=1) were
      measured; the longer sleeps of AM2 and 1.2 were of boxes that slept
      after a picture]
   5. **The start:** at a read that shows the box awake on B, and not
      before `CURE_START_MS` (2 s) after the wake landed, `{"mode": <the
      sync mode the box had>, "syncActive": true}`, the measured body
      (AF20), plus only those fields that differ from the read after the
      wake among the intensity, brightness and area the last read before
      the sleep showed and the Control4 level and mode writes folded in
      (step 7, latest wins) [assumed: a sleep keeps the box's levels, so the
      rest is usually empty; a hand-set level survives either way, 7.6]; no
      `hdmiSource`, tag `{ kind = "cure", step = "start" }`. Under SR3 it is
      the plan's own start (5.3); under SR4, and for a box that did not sync
      when the cure began (Fix Sync Picture at rest), there is none: the
      wake ends it. A box whose `linkAutoSync` is still on (W2, N4; a box
      that ignores the 0) may already sync by itself (AF16); the start then
      changes nothing. A read after the wake that shows another input (an
      input switching setting back on) ends the try: `{"hdmiSource": B}`
      (Control4's target, AR4), and the try counts as failed.
   6. **The window closes** at the first read after the start that shows
      the box syncing on B (under SR4 and with no start, the first read
      that shows the box awake on B), at the try's end, or
      `CURE_WINDOW_MS` (20 s) after the sleep write, whichever comes first.
      A window that closes with no sync goes to the guard, which resumes
      once at once (7.6, section 9).
   7. **Aborts and folds.** Room Off, a source that leaves the box, a
      Follow Room change, a Control4 input write (one that names
      `hdmiSource`) and a Control4 stop (`syncActive` false) end the cure
      at its next step, and no start is sent. Control4 writes that name
      only the wake, the levels (intensity, brightness, the mode objects) or
      a sync mode do not end it: `tko.set` hands them to the seat module
      (`s:fold`, 16.2), which folds them into the cure (the wake it sends
      anyway; the levels and the mode into its start, latest wins) and
      answers their callbacks when the start lands, so a Sync Intensity
      press or a brightness change in those seconds is kept and the cure
      goes on (AC112). An abort before the sleep's PUT is out cancels the
      sleep and sends nothing more. An abort after the sleep and before the
      wake landed leaves the wake to go, alone, the Control4 write following
      it at the first read after its answer (AR1, AR2): always on a
      receiver's second output; in the display wirings a wake not yet sent
      is not sent after Room Off or a source that skips the box, where R5
      holds it (the TV has just been sent to standby, or shows another
      input, and the sink watch cannot see a cure's wake, 4.6): the box then
      stays asleep until Control4's next start through it, when the
      pre-flight wakes it on B, the input it slept on (5.2's one-PUT case).
      A Control4 start that follows a cure's wake is planned by
      `start_plan` from the seat record like any start (5.2): the cure's
      sleep made `slept_on` B, so a start on B is the one-PUT case, and a
      start on another input is at risk and gets SR0 there. A Control4
      write that puts the box in power save does not exist (AR1).
   8. **Success** is a picture within `CURE_WAIT_MS` (15 s) of the start
      (the measured 2.4 s; AM10's about 3 s; a receiver that still boots
      gives it later, 6.2); under SR4 and with no start, the box awake on B
      (no picture is asked then), with no second try.
6. **Aborts of the re-seat.** Room Off, a source that leaves the box, a
   Follow Room change, a Control4 stop, and a person's stop (the box no
   longer syncing where it synced at the trigger) end the sequence: during
   the away step the back write still goes (the box should rest on
   Control4's input), unless a Control4 write names an input, which wins
   (no back write); during the wait after the back write, at once. Nothing
   escalates after an abort. A Control4 level or mode write during the
   re-seat goes to the queue as usual: the sync never stopped.
7. **The cure's own aborts and folds** are step 5.7; the cure's sleep, once
   out, is still ended by its own wake.
8. **Bounds** (AD13: "count a sequence as one try"): a sequence is one try,
   counted at its first write (the away write, or the cure's sleep where
   there is no re-seat). A failed try is one whose cure (or, with no cure
   reached, whose re-seat) ended without a picture or did not run to its
   end, an abort that leaves Control4's plan as it was included (the box
   dropping the sync during the wait and the guard resuming it dark, a
   Control4 write of the same input); an abort by a plan change ends the
   episode instead; a second try, the whole sequence again, `REMEDY_GAP_MS` (30 s)
   after the failed one, once the guard is ARMED on the sync again; within
   an episode only this clock starts the second try (the watchdog, whose
   clock restarts at a window's close, 6.2, gives no second verdict for
   it); at most `REMEDY_TRIES` (2) per episode and `REMEDY_BUDGET` (6) per
   hour per box, Fix Sync Picture's runs included (7.7). Then give up (6.4)
   until the plan changes or Fix Sync Picture. So the cure, the one power
   save, runs at most twice an episode and six times an hour, as before.
9. **End to end on the house:** a re-seat that heals, 7 to 8 s from the
   away write to the picture (AM20); one that does not, 1 s away, about a
   second to land, 10 s, then the cure's 8 to 9 s (AF20; AM10 alike: about
   4 s asleep, the picture about 3 s after the start): about 21 to 23 s
   from the first write. After an at-risk start the verdict comes 10 s after the
   start, so the picture at about 17 s, or about 33 s with the cure.

### 7.5 Tags and the driver's hooks

The execution writes of this contract carry five tag kinds, `keep_awake`
(4.3), `cure` (7.4 step 5, steps `seat`, `sleep`, `wake`, `start`), `reseat`
(7.4 step 3, steps `away`, `back`; the sequence's first step), `input_fix` (8.2) and `plan_stop` (8.4). The
settings write of 4.9 is a `PUT /behavior` through the client, as the
offers' are, and touches none of these hooks. For each hook:

| Hook | What it does with the five kinds |
|---|---|
| The guard's `written` and `landed` | ignored, as guard writes are [code: `syncbox/guard.lua:159-161, 766, 773`] |
| The guard's `origin_of` | a new origin `driver`, never `av` [code: `syncbox/guard.lua:165`] |
| `tko.set`'s cancel of a take-over in progress | does not apply; and none of the five is sent while a take-over asks or waits [code: `driver.lua:1614-1617` cancels for any write today] |
| `tko.set`'s `st.own_start` bookkeeping, and Control4's last word kept beside it (8.4) | both untouched (a re-seat names `hdmiSource`, which would clear `own_start` today; a cure's start names `syncActive`, which would set it) [code: `driver.lua:1624-1628`]; under SR3 the cure's start is the plan's own start and sets them as that start would (5.3); Fix Sync Picture itself is a Control4 start-type intent and sets the last word to `start` when the box syncs at the run (7.7, 8.4) |
| `tko.set`'s Control4 path | cancels a keep-awake wake that is not yet out (4.3); inside a cure window hands a Control4 write that names only the wake, the levels or a sync mode to `s:fold` (7.4 step 5.7), and sends the rest as usual, which ends the cure; outside a cure window (the re-seat and its wait included) every Control4 write goes as usual, and the seat module sees its effect at the next read (7.4 step 6) |
| `per.fill` | not filled (it fills follow's string tags only). **Removed 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.1, 3.8): `per.fill` goes with the periods. #603 adds a sixth driver kind, `levels`, with its own hooks (its 3.8): like these five it goes from `tko.set` straight to the queue and the guard ignores it; unlike them no view holds it, so the reads that show it fire events 4 and 5, and `route.remedy_gated` waits while one is in the queue, so no remedy step shares a PUT with it |
| `av:confirm` and `INPUT_OUTPUT_CHANGED` | none: Director's route is not touched; an input fix restores the input Director already believes |
| Programming | during a re-seat `HDMI_INPUT` is held at B by the seat module's view, so HDMI Input Changed (event 6) does not fire twice and no notification goes; **during a cure's window** the seat module's view holds `POWER` `on`, the sync on in the mode it had (under SR4, off as it was) and `HDMI_INPUT` at B (over the guard's own held view, 7.6), and Ready is computed from that view (5.5), so none of events 1 to 3 (Sync Started, Stopped, Mode Changed), 9 and 10 (Powered On, Power Save), 13 and 14 (Sync Interrupted, Resumed), 16 and 17 (Sync Ready, Sync Not Ready) fires for it, the variables (`SYNC_READY` included) do not move and no notification goes (the cure's `seat` step, a real move to Control4's input, fires event 6 as an input fix does); a window that closes with no sync hands the stop to the guard, whose own events then fire (7.6); keep-awake's wake fires Powered On honestly; an input fix fires event 6 for both real moves; a plan stop fires the sync events as any stop does |
| The queue | any Control4 write supersedes them, the folds of 7.4 step 5.7 aside; a re-seat's back write is still sent after Room Off (the box should rest on Control4's input) unless a Control4 write names an input; a cure's wake is still sent after its sleep whatever comes (7.4's aborts; R5's holds and a firmware action excepted), alone (`alone`, 16.2): a Control4 write waits for the first read after it; keep-awake's wake is `alone` too, and cancelled by a Control4 write set before it goes out |

### 7.6 Interactions

`seat:window()` returns `{ kind, input, away, back, until_ms }` while a
remedy or an input fix runs: kind `cure` from the cure's sleep write until
its window closes (7.4 step 5.6), kind `reseat` from the away write until the
back write lands, kind `input_fix` from the put-back's write until it lands.
Between a re-seat's back write landing and the cure's sleep (the
sequence's wait, 7.4 step 4) no window is open: the sync runs as the box
shows it, dark, and every owner below sees it as it is.
A deliberate stop of a few seconds, the cure's, must not count as an
interruption or put a lamp back; each owner below is told so by the window.
These promises hold for a cure that brings the sync back; one whose window
closes with no sync is a real interruption, and the guard's rules take it
from there (below).

- **The Resume Guard and the cure.** A read inside a cure window that shows
  the box asleep or not syncing is the driver's own step, not a sleep or a
  stop: rung 0 does not release `power`, the guard classifies nothing,
  resumes nothing (the cure's own start is the resume), fires nothing (no
  Sync Interrupted, `SYNC_INTERRUPTED` unchanged, no Sync Resumed after) and
  counts nothing (neither the storm nor the budget). It holds the view as a
  provisional hold does (resync design 3.2: `syncing` true in the intent's
  mode, no new row text) and keeps `keeping` true. At the first read that
  shows the box syncing again it is ARMED on the same intent, as after a
  heal that is not counted, and its `picture_seen` and `synced_at` (section
  9) restart with that read.
- **The window closes with no sync** (the start refused or lost, the box
  slow to answer, AF11). The guard's hold is counted from the cure's sleep
  write, so `HOLD_MS` (20 s) has run out with the window: the stop is
  classified as a resync with evidence `cure` at the close, and Sync
  Interrupted fires then (the sync is interrupted). The guard resumes once
  at once, a try in its budget, at the first read after the close that
  shows the box awake; a box still asleep then (the cure's wake lost, a
  firmware action) keeps rung 0 off, as inside the window, until
  keep-awake's wake of class `cure` lands, for at most `CURE_WAIT_MS` (15 s)
  after the close. If that resume does not land, the guard goes SUSPENDED
  and `keeping` false, as a hold that runs out does, and the bridge's
  put-back runs (PB3); if it holds, Sync Resumed fires. The bridge's cap
  (`KEEP_CAP_S`, 25 s from the area's stop, which follows the sleep write)
  normally sees the stream back first; a resume that comes after it finds
  the lamps put back, and the stream takes them again. Where no guard
  intent is armed (Fix Sync Picture under `Leave it` or Do not sync),
  nothing resumes: the driver's own `keeping` goes false at the close.
- **The Resume Guard and the re-seat.** Rung 2 accepts the away and back
  inputs inside the window. A stop inside it is evidence `reseat`
  (classified as a resync, not counted for the storm or the budget), and
  gate 4 waits for the back input.
- **Keep-awake** writes nothing inside a cure window and classifies no sleep
  there (4.3, 4.4); a box still asleep at the first read after the window is
  woken at once, class `cure`, through the gates of 4.5 and R5's holds, not
  counted toward its budget.
- **Ready** (5.5) is computed from the seat module's view inside a cure
  window, so `SYNC_READY` and events 16 and 17 do not move for a cure;
  under `seat.SEAT_AT_REST`, Ready rises only when SR4's window closes.
- **The bridge's keep (#586).** The box's `keeping` stays true through a
  cure: the guard holds silently (above), and where no guard intent is armed
  (Fix Sync Picture under `Leave it` or Do not sync) the driver sends `keeping`
  true for the window itself (16.2). So the bridge keeps the area: no
  put-back (PB7), the stream label holds, and the lamps keep reading as
  streaming (resync design 7.5). `KEEP_CAP_S` (25 s) outlasts
  `CURE_WINDOW_MS` (20 s). The lamp keeps its last frame (AF10), the dark
  sync's dim white, until the stream returns: no flash to its state from
  before the sync, no change at all. A Control4 command to a lamp in those
  seconds is refused like any while the lamp reads as syncing (PB12), and
  noted for R8: if the cure's window closes with no sync and the put-back
  runs, a command given in those seconds is the lamp's end state (PB11);
  if the sync comes back, it is dropped at the final stop (2026-12-05). A cure whose
  window closes with no sync leaves the keep to the guard (above): one
  resume at once, then `keeping` false if it does not land, or the cap,
  whichever comes first; the put-back then runs (PB3). The bridge's own
  Sync Started and Sync Stopped events describe the area's stream and fire
  for the cure as for a resync (resync design 7.5). SR4 stops no stream, so
  there is nothing to keep.
- **The bridge and the re-seat.** The area stays active through a re-seat
  (7.1), so no put-back is armed; `KEEP_CAP_S` (25 s) covers 1 s plus 10 s
  if a model drops sync on an input change [assumed not, SB39]. A cure that
  follows the re-seat starts the cap's clock afresh at its own sleep (the
  area's stop).
- **The input put-back** (8.2) never acts inside a window: the cure's `seat`
  step and the re-seat's away step are Control4's.
- **The plan stop** (8.4) never acts inside a window, and the cure's start is
  no sync Control4 did not ask for: the cure runs by itself only for a sync
  whose last Control4 word is `start` (driver tags leave it untouched,
  7.5), and Fix Sync Picture on a syncing box is itself a Control4
  start-type intent that sets it (7.7, 8.4), so the plan stop does not undo
  a sync it repaired.
- **Releases during a remedy.** Room Off, a source that leaves the box, a
  Follow Room change, a Control4 input write or a Control4 stop: abort and
  cancel the timers (7.4's aborts); a cure whose sleep is out still sends
  its wake, except where R5 holds it in the display wirings, and a re-seat
  that left the box on the away input still sends its back write. A
  Control4 write that names an input: no back write (that write wins).
  Control4's level and sync-mode writes during a cure are folded into its
  start, not aborts (7.4 step 5.7). During a re-seat or its wait a person's
  stop also ends the sequence, with no cure after it (7.4 step 6); during a cure a person's stop or a Hue-app power off cannot be
  told from the cure's own steps, and the cure's wake and start override it
  (AC111).
- **The box's own input switching** during the window: the driver keeps it
  off (4.9), so neither a hot-plug event (SB71) nor a CEC Active Source
  (SB70) moves the box then; if a setting came back on and one does, the
  re-seat's back write or the cure's `{"hdmiSource": B}` (7.4 step 5.5) undoes
  it. That residue is accepted and logged.
- **Periods and holds.** Sync stays on through a re-seat, so no boundary is
  re-applied and no hand-set hold is released. Through a cure the sync
  stops for seconds inside the window, which `periods.lua` never sees (the
  view holds the sync on): no hand-set hold is released, no boundary is
  re-applied at the cure's start, and that start carries the levels the box
  had (7.4 step 5.5). A boundary that falls inside the window is applied at its
  close. **Superseded 2026-12-04** (#603,
  [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 3.2, 3.8,
  LC37 to LC40): no periods, boundaries or holds remain, and no boundary is
  applied at a window's close. The cure's start still carries the levels
  the box had. The session's levels never go while a seat window is open
  or a remedy runs, and a remedy's first step waits while a levels write
  is in the queue; a Control4 start folded into the cure's start counts as
  the session's start when that start lands, and a folded level claims its
  field then.

### 7.7 Fix Sync Picture: the action and the command (new 2026-12-05, AD13)

The owner asked for "an action to do it in composer as a one off, as well
as the ability to trigger the cure sequence manually in control4
programming" (2.1). Both are additions (no id moves, no capability, no
proxy), so they reach an installed driver with "Add or Update Driver" and
no controller reboot [assumed, as 5.4's additions; AM18].

- **The Composer action** `Fix Sync Picture`, no parameter, in the
  device's Actions after Sync Box Settings (sort order 3; the actions after
  it move down one, since an action's sort order only orders Composer's list
  [verified: FUND `15_composerpro_interface_into_the_sdk/_6-ACTIONS.md`]).
  Composer sends it to `ExecuteCommand` as `LUA_ACTION` with the action's
  `<command>` in `ACTION` [verified: FUND
  `12.3_custom_select_implementation/_1-Overview.md`], which the driver's
  dispatch unwraps to `Fix_Sync_Picture` [code: `common/dispatch.lua`].
- **The programming command** `Fix Sync Picture`, no parameter, appended as
  the fifteenth command (sort order 14, after Get Ready), its description
  `Fix the sync picture of NAME now: re-seat its input, then a short power
  save and wake if there is still no picture`. Director sends a device
  specific command to `ExecuteCommand` under its `<name>` [verified: FUND
  `9_commands/_1-COMMANDS.md`], so it reaches the same `Fix_Sync_Picture`
  handler as the action: one behaviour, one set of texts. It is usable
  wherever programming runs a device command: a Navigator custom button, a
  keypad or remote button's programming, a scene. Appending a command keeps
  every id and sort order of the others [verified: FUND
  `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`].
- **What it does:** one run of the sequence (7.4) now, on B, Control4's
  input (8.1; the session's target), else the input the running sync
  started on (6.1 clause 3). No dark verdict is needed ("a person saw a
  problem"): the box may even show a picture, and then the re-seat ends at
  the picture it sees after it, with no cure, and Last Action says the
  picture was there before too, so the person learns the box sees one. The
  away input may be a plugged one with no Composer connection where no
  unplugged one exists (7.3). On a box that does not sync, the cure, if
  reached, sends no start: its wake ends it.
- **The gates** are 7.4 step 2's, the guard's as for a person's run (not
  HOLDING); a gate that holds delays a step, up to the job's cap, as for
  the driver's own sequence.
- **Refused at once**, nothing sent, Last Action `Fix Sync Picture not
  done: <why>`: not paired (`the box is not paired; run Pair Sync Box
  first`); the box not answering (offline, its identity not checked, its
  registration refused: the Status words); no read yet; no wired input
  known (`the driver does not know the box's wired input` and, on a second
  output, `connect the receiver's second output to the box's HDMI input in
  Composer`; in line with nothing routed and no sync, `nothing is routed
  through the box`); a repair already running, the driver's own or another
  run (`the box is being repaired already (re-seating HDMI 1)` or
  `(waking the box again on HDMI 1)`), which goes on; an input put-back on
  its way (`the driver is putting the box back on HDMI 1`); a firmware
  action (gate 5, `the box is busy with a firmware action`); overheating or
  undervolt (gate 6, `the box reports overheating`); the Resume Guard
  holding a resync (`the sync is being started again after an HDMI change;
  try again in a few seconds`), since the guard's own resume is the repair
  then.
- **Not refused:** no dark verdict; music; `Leave it`; a sync Control4 did
  not start; the box asleep (below); the hour's budget spent (the person's
  word: a run counts toward the budget, so the driver's own repairs stop
  sooner, but it is never refused by it).
- **A Control4 start-type intent** (4.6, 8.4): keep-awake is told
  (`a:started`), so a box asleep is woken at once through its back-off and
  R5's holds, and the run waits for two awake reads 1 s apart (the poller
  hurried), at most the job's cap; when the box is syncing at the run,
  Control4's last word becomes `start`, so the plan stop leaves the sync it
  repairs alone. A box that does not sync keeps the last word as it was.
- **Counted:** one try toward `REMEDY_BUDGET`; it starts the episode afresh
  (its tries and a give-up reset, as the click of 2026-12-04 did), so after
  a run that does not bring the picture the driver's own second try may
  follow `REMEDY_GAP_MS` later where a dark verdict holds.
- **Last Action:** at once `Fix Sync Picture on HDMI 1: re-seating the
  input, then a short power save and wake if there is still no picture`
  (with no free input to re-seat through, `Fix Sync Picture on HDMI 1: a
  short power save and wake if there is no picture (no free input to
  re-seat it through)`: the cure runs only where the box shows no picture
  at its first write, step 4, so a box with no free input that shows a
  picture gets nothing and Last Action says `Fix Sync Picture on HDMI 1:
  the box shows a picture there, so nothing was sent (no free input to
  re-seat it through)`); at the end the texts of 6.4. A programming command's outcome is said the
  same way as the action's: they are one handler.
- **One at a time.** A run is refused while the sequence runs (above), and
  the automatic sequence never starts while a run goes on. A dealer's
  programming that calls the command on a timer is the dealer's loop: each
  run is said in Last Action and the log, and the driver's own repairs stop
  at the hour's budget that such runs fill.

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
module's back write or the cure's `seat` step; else Control4's input of 8.1. During a session a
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
| Outside a session (R4, the coordinator's reading): on a receiver's second output with a room followed | the same put-back to the target at rest (Control4's last selection since the last Room On or Off, else the Composer connection's input): the TV is fed by the receiver's main output, so it is invisible there [assumed; AM10 saw the re-seat, two input switches, invisible there on 2026-12-05], and it keeps the box rested (4.1) for the next start and for Ready (5.5); the same fight bound |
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
property (the owner's "no questions"). The cure selects no other input at
all; the re-seat's away step, the sequence's first step, which does select
a picture Director did not route, keeps its narrower rules (7.3).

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
  the put-back's `resume` (8.2), Fix Sync Picture run while the box syncs
  (7.7; since 2026-12-05 in place of the offered cure's click) and, under
  SR3, the cure's start that stands
  for the plan's start (5.3). The guard's own resume passes none of
  `tko.set`'s hooks and needs none: it resumes a Control4 start, whose word
  is already `start`;
- `stop` after a Control4 write that stops it (`syncActive` false: Stop
  Sync, Room Off, a source that leaves the box), and after a Control4 route
  change to a source whose plan does not sync;
- untouched by an input-only write and by the five driver tags (7.5), the
  cure's start included (SR3 aside, above).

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
The house box's auto-sync started a sync at a wake with `linkAutoSync` 1
(AM22, AF16); whether one happens at all with it written 0, and whether a
stopped one starts again on the same link, is AM31.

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

**The cure's window** (new, 2026-12-04; 7.6). The cure stops the sync for a
few seconds on purpose, so the guard reads `seat_window()` on every read: a
window of kind `cure` turns rung 0's `power` release off, holds the stop
silently as a provisional hold (no Sync Interrupted, `SYNC_INTERRUPTED`
unchanged, `keeping` true, the view held), resumes nothing and counts
nothing; the sync's return inside the window is an uncounted heal that
restarts `picture_seen` and `synced_at`. A window that closes with no sync
leaves the guard no hold time, because the bridge's cap counts from the
area's stop [code: `bridge/entertainment.lua:98, 370, 381`] and a fresh
`HOLD_MS` from the close [code: `syncbox/guard.lua:1219`] would outlast it:
`HOLD_MS` is counted from the cure's sleep write, the stop is classified as
a resync with evidence `cure` at the close (Sync Interrupted fires,
`_classify` [code: `syncbox/guard.lua:1242-1244`]), one resume goes at once
from the first read that shows the box awake (rung 0 stays off for a box
still asleep then until keep-awake's `cure` wake lands, at most
`CURE_WAIT_MS` after the close), and the guard goes SUSPENDED with
`keeping` false if that resume does not land (7.6). The guard's specs gain
these cases (agent D).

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
  *Amended 2026-12-04 (AR8):* taken off the budget, the confirmed resumes
  had no bound: a link that drops more than 3 s (`CONFIRM_MS`) after each
  resume was resumed about every 10 s for good. A confirmed resume that
  **does not hold** now counts toward a cap of its own: it counts when the
  link drops again within `FLAP_WINDOW_MS` (30 s) of the resume's
  confirmation and the sync that drop ends had the same contentSpecs as
  the sync the drop before ended (the guard's `sync_sig` at each drop). A
  drop later than that, or one after a change of picture format (the
  sources this section takes confirmed resumes off the budget for: Apple
  TV frame-rate matching, HDR switching, channel zapping, which can
  resync eight times in ten minutes legitimately), does not count; nor
  does a stop of the driver's own cure or re-seat. More than
  `FLAP_RESUMES` (6) counted resumes in `FLAP_COUNT_MS` (600 s) end the
  guard's keeping for that link at the
  moment of the next resume's write, released `budget` with the existing
  words (`Sync keeps dropping on HDMI n; stopped resuming`, its Attention,
  the Resume Sync Now offer, and Sync Resume Given Up as the pause ends),
  said once on Last Action. A new Control4 start counts afresh: a start
  written through `tko.set` (a source picked, Start Sync, Resume Sync
  Now) or follow's adoption of a start plan the box already shows; until
  then neither `g:adopt("input_fix")` nor the adoption at the first read
  (when When Sync Ends By Itself goes from Leave it back to resuming)
  keeps that link again, so the line is not said twice. A reset (a wiring
  change, a re-pair) also counts afresh. A link that drops within 30 s of
  each of seven confirmed resumes in ten minutes, the format unchanged, is
  released at the eighth resume; ten format-change resyncs, or drops 60 s
  after each resume, are all resumed. Diagnostics shows both budgets.
  Specs: "a link that drops after every confirmed resume: seven resumed,
  the eighth released budget, said once", "after that release a
  put-back's adoption does not keep the link again; Control4's own start
  does", "a new Control4 start counts the confirmed resumes afresh",
  "resumes that did not hold older than FLAP_COUNT_MS do not count",
  "eight format-change resyncs in ten minutes keep syncing (frame-rate and
  HDR matching)", "eight drops, each within 30 s of the confirmed resume
  before it, release budget", "drops 60 s after the confirmed resume do
  not count", "a reset says so in the log, not a Control4 start" and
  "after that release Leave it and back does not adopt the link at the
  first read; Control4's start does".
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
  the recorder]. That was O11 working as written against a Hue automation,
  and under the owner's decision of 2026-12-05 (AQ4 reversed) it is again
  what he wants: a change made during the film is undone at the end. The
  chain is cut by the capture rules (PB2), not by the view: one capture per
  held period, taken while the lamp still reads normal, never replaced by a
  fetch, an event or a command while it streams, with a put-back or a
  Control4 PUT still on its way to the lamp on top of the view. (The
  last-word rule of 2026-12-04 cut it by sending the view instead; it is
  withdrawn.)
- **Also found:** `keep_lamps` keeps a state for every lamp of the area,
  and the restore puts back every lamp that is not streaming now, so a lamp
  of the area that never streamed (unreachable, say) loses a command it
  really obeyed during the stream.

### 10.2 The rules

Rewritten 2026-12-05 (AQ4 reversed, 2.1): the state from before the sync
wins. No rule is renumbered; each row says what changed. The last-word rule
of 2026-12-04 (the put-back sends the bridge's view; commands to a
streaming lamp sent and kept there; `RESTORE_FETCH`, PB12-F and
`stream_keeps`) is withdrawn.

Terms: a lamp is **held** from the first of its area's active status or its
own streaming report until its put-back is queued or dropped. Its
**capture** is its state from before the sync, `pre[rid]` with a `source`
and a `streamed` flag (PB2): on, brightness, colour, and a gradient's points
and an effect (N2). It is what the put-back sends. A **late command** is a
Control4 command for a held lamp that came, while the lamp still read as
syncing, at most `LATE_COMMAND_S` before the stop of the area that puts it
back, or after that stop (R8, PB11).

| # | Rule | Status |
|---|---|---|
| PB1 | **The capture wins** (rewritten 2026-12-05; AQ4 reversed, AD9): the put-back sends each lamp its capture, whatever the bridge's REST view reads and whatever was asked of the lamp during the sync, from Control4 (refused, PB12), a zone light's group command or a Hue Scene recall that reached its view, the Hue app, a Hue switch or a Hue automation (PB6). R8's late commands are the one exception (PB11). The view decides nothing at the restore: the restore's GET (`RESTORE_FETCH`) and the in-flight overlay at the restore go | the owner, 2026-12-05; AF10 |
| PB2 | **The capture, one per held period, never replaced** (rewritten 2026-12-05: the first draft's PB1 and PB2 back, with its read (b) generalised). Which read counts, in order: (a) `before`, the REST view while the lamp still reads normal at the start of its held period (the area's status precedes the lamp's mode by about 1.0 s, AF10); after an event-stream outage, `lamp_mode`'s `before`. (b) **What was on its way to the lamp then goes on top**, field by field: a light PUT for it still queued or in flight in the light queue, or answered less than `PUT_SETTLE_S` (3 s) ago without its echo, and the fields of a group command noted for it (`e:asked`) less than `PUT_SETTLE_S` ago without its echo, at the moment of the capture (`ctx.queued`, `e:sent`, `e:asked`): a Control4 command given just before the sync (a Watch scene that dims the room and starts the film, AC116), or the bridge's own put-back of the sync before (a new sync within seconds of the last, AC118), so a capture never takes a stale view that a PUT of ours had not reached yet (the first draft's read (b), the put-back's state, widened to a Control4 PUT); they go on in the order they went to Hue (a light PUT where it went out, `e:sending`, not where its answer came; the queue's pending PUT last); a command refused before it reached Hue is not among them; a colour among them drops the view's gradient points and effect, and a put-back's own points and effect (in its body, or kept beside a pending put-back's fields) come back with its colour (review fixes 2026-12-05). (c) `first_sight`, the REST view when the lamp already streams at its first report (a reload mid-sync, a stream that began during an event-stream outage), logged as such: the only record there is, and it carries any change made to the view during the sync before the reload (departure, 12; the alternative, nothing, leaves the TV's last frame, #598 fault 2). **Never replaced** (#598 fault 1, where a fetch during the stream copied a view a PUT had changed into the capture): no fetch, no event, no Control4 or Hue change while the lamp streams or a kept area holds it (#586), between its stop and its put-back, and no echo of a PUT (the put-back's own included) touches it; across a resync's flaps, a cure's stop (7.6) and a second area that streams it (PB8). It serves PB3's body, Last Action and PB4 | AF10; (b) [assumed: the echo comes within 3 s; AM16]; (c) departure, 12 |
| PB3 | **Always send, only to lamps that streamed, in one faded PUT** (rewritten 2026-12-05): at the restore, every lamp of the area that reported streaming in its held period (or was held by a keep), does not stream now, is held by no other active or kept area and is not dropped by PB13, gets one PUT of its capture, R8's late commands merged over it (PB11), whatever its REST view reads: the stream leaves the lamp in the TV's last frame (AF10), and a view that already reads the capture is no reason to skip it (#598 fault 2). The body (`entertainment.state_body`): a bare off, or on with brightness and colour together; for a lamp whose capture holds gradient points or an active effect, those too (N2: always, since they are the lamp's own state from before; a colour merged from a late command drops them, as an asked colour would outside a sync); and in that same PUT `dynamics.duration` = `PUT_BACK_FADE_MS` (3000 ms), the fade (12), on an on body and an off body alike. A lamp that never streamed gets nothing. `differs`, its margins and its specs stay gone. Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) DD8, DD21, DD25, 2.2, 2.8): for an area whose bound box reports sessions and holds a capture, this rule no longer runs at a stop: a stop nobody caused sends nothing (the lamps keep the TV's last frame), and the room's power-off or a Control4 stop runs #613's plan (the Hue scene, the Advanced Lighting scene, or off or a warm white; a lamp's own capture only under Put each lamp back only or as a fallback). For an area with no session this rule stands. In both, the fade goes by the end state, Lights Come Up Over (default 10 s) and Lights Fade Away Over (default 5 s); `PUT_BACK_FADE_MS` only when the driver gives no setting | the lamp keeps the last frame (AF10); **before code, AM14**: does the bridge pass on a faded PUT equal to its REST view, for an on capture and an off capture, does the lamp fade from the TV's last frame, and does a gradient come back with it? If the bridge drops a PUT equal to its view: for an on capture, one PUT one brightness step (0.4 %) away with the fade, then the exact state with the fade 100 ms later; for an off capture, the first that reaches a lamp still in the TV's last frame, in this order: the faded off, a bare off, then the step-away on and the faded off 100 ms later (a departure from BP's "no turn-on just to set a colour", 12, only if the first two fail). [assumed: the CLIP v2 shapes of a light's `gradient` points and its effect, checked by agent F against AM26's GET of the house strip; that a duration beside an effect is taken as the transition: if AM14 shows the effect run for the duration and stop, a body with an effect goes without the fade] |
| PB3b | **The wait**: `RESTORE_AFTER_S` (3 s) after the last lamp's normal report when a bound box names the area; `RESTORE_UNBOUND_S` (12 s) otherwise ("another app"), because nothing keeps those streams through a resync and PB3 would otherwise light the room for the rest of every pause. A stream that returns cancels the restore, as today (unchanged 2026-12-05; the fade starts when the wait ends) | box resyncs pause 6 to 11 s (AF9); other streamers [assumed alike] |
| PB4 | **A streamed lamp with no capture** (the lights module had no model of it when its held period began, nor at its first report) gets nothing, logged; a lamp with a capture and no model at the restore is sent its capture, its colour temperature kept within Hue's 153 to 500 mirek (rewritten 2026-12-05: the capture is now every lamp's body, so only its absence is a case) | departure for the lamp with no capture, 12 |
| PB5 | **As Hue decides**: no PUT, the capture and any late command dropped at the stop, as before #602; the log and the property's help say the lamps may keep the TV's last colours. A Control4 command to a streaming lamp is refused, as under Put the lights back (PB12): the two values differ only in the put-back. Hue's "light state after streaming" is never written (H19) (rewritten 2026-12-05) | departure, 12; AM15 reads the house area's `end_state` |
| PB6 | **What is asked during the stream is not applied** (rewritten 2026-12-05; O11 restored, the owner's "override their changes in deference to what the original state was"): a Control4 light command (refused, PB12), a zone light's group command that reached a streaming lamp's view (a zone or room light with only some lamps streaming sends, PB12), a Hue Scene recall (PB14), the Hue app, a Hue switch or a Hue automation: whatever reached the bridge's view of a streaming lamp, the capture goes back at the end (PB1), R8's late commands aside (PB11) | AF10 for a light PUT; [assumed: a group command, a scene recall and a Hue automation change only a streaming lamp's view, as a light PUT does; AM26 (b) to (d) check whether one ends the lamp's stream instead, in which case the lamp left the sync, reads normal, and PB13 lets it keep that change] |
| PB6b | **What the device shows while held** (rewritten 2026-12-05: D21 as before #602): the bridge's view as Hue reports it, which reads the lamp's state from before the sync, since the stream never changes it (AF10). Status `Syncing with the TV (<stream_label>)`. A Control4 command is refused and answered at once with that state (CHANGING closed by CHANGED at the known level, a colour target at the known colour), Last Action `Not changed: the lamp follows the TV while it syncs (<stream_label>)` (`Not changed: the lamps follow the TV while they sync (<stream_label>)` on a zone light) [code: main's `hue_light/driver.lua` `send_light` and `refused`; main's `hue_bridge/driver.lua` refusal answer `send_state(rid, "streaming")`]. The put-back's echo then changes nothing the device shows, so no light event fires for the put-back, except: a late command's state (PB11) reaches the device with the put-back's echo; and a Hue-side change that reached the view during the sync shows on the device only if Hue reports it [assumed: AM26 (d) records whether an event follows], until the put-back's echo returns it to the capture (a departure, 12). If AM26 shows that such an event comes, the coordinator puts the capture over the view in a held lamp's `HUE_STATE` (the first draft's PB6b), so the device keeps the state the lamp returns to all through the sync; no owner question | D21; [assumed: AM26 (d)] |
| PB7 | **The keep window** (#586) unchanged: no restore while the area is kept; the cap arms it; then PB3 always sends. A deliberate stop taken for a resync costs at most `KEEP_CAP_S` + `RESTORE_AFTER_S` (28 s) of the TV's last frame (24.2 s measured, 21:53), then the fade; telling the two apart is the guard's job (section 9). **The cure's stop** (7.6) is kept the same way: the box says `keeping` true through the cure's window, so its few seconds of stop put no lamp back and the stream's return cancels nothing that was armed; the bridge driver changes nothing for it | the keep [house #586]; the cure's stop: 6 to 7 s from the sleep's PUT to the start's by the probe's log, the bridge's area not recorded that night [house #602, AF20], well inside `KEEP_CAP_S`; a cure whose window closes with no sync is the guard's (7.6), and its put-back may come at the cap |
| PB8 | **Several areas sharing a lamp**: one held period across areas, the capture from the first area's start; put back once, when the last area holding it stops, with that capture and the late commands of that last area's stop (rewritten 2026-12-05); equal bodies merge in the light queue (latest wins) | [assumed: one stream per bridge at a time] |
| PB9 | **A lamp not imported into Control4**: as any lamp (its capture goes back); no device hears it; Last Action counts it | AF10 (the house lamp was not imported) |
| PB10 | **A driver reload mid-sync** (rewritten 2026-12-05): a lamp that streams at the first fetch is held with its `first_sight` capture (PB2 (c)) and put back at its stop: exact, unless something changed its view during the sync before the reload, which the put-back then carries back; a lamp that reads normal at the first fetch is never put back (the module did not see its stop); the late commands noted before the reload are lost. Gap: a reload inside the keep window or the wait leaves the lamp in the TV's last frame. Nothing is persisted (18). Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) DD12, DD18, 2.3): a room session's capture is now persisted, bounded and validated under `restore_session` (the Hue bridge's own id, at most 14 h old, the area and its lamps still there, applied only when the box's first HELLO does not say the room is off), and a return armed within 2 minutes of the restart runs once; first sight stays the fallback for a lamp with no valid record and takes no scene fact. Scene facts' rids, words, the ring and the trail stay memory only. For an area with no session this rule stands | departure, 12 |
| PB11 | **As the sync ends: the late window** (rewritten 2026-12-05; R8, for the owner's eye; the first draft's PB11 back, with the stop taken at the area's own stop). A Control4 command for a held lamp that comes, while the lamp still reads as syncing, at most `LATE_COMMAND_S` (10 s) before the stop of the area that puts it back, or after that stop (during the second before the lamp's normal report, or a keep), is the person's word at the end of the film, not a change queued during it: the Goodnight race, where Room Off and the lights' off reach Director together and the off reaches the bridge a second or more before the box's stop does. It is refused at the time like any (PB12); the light driver passes a refused `HUE_SET` on to the bridge, which never sends it to Hue but notes it for the lamp with its time (`e:asked(rid, fields)`), and so for a zone or room light's command (each of its lamps that stream), a load group's request for a streaming member and a Hue Scene's Off (`{ on = false }` for each lamp of its room or zone). At the restore the late commands merge over the capture in the order given (`overlay`: the colour, then the brightness, then an explicit on), and the put-back carries them with the fade. A Hue Scene recall counts as well (`e:asked(rid, { scene = rid })` for each lamp of its room or zone): when the latest late command for a lamp is a recall, that lamp gets no put-back and the scene is recalled again once after the stream (`ctx.recall`, one recall per scene for all its lamps), so a dynamic scene moves. A hold (`HUE_DIM`), a Hue Scene's dim or level and a ramp's time are not carried (their end is unknown; the fade replaces the time). Older commands are dropped (PB6), and so is everything under As Hue decides (PB5). A command after the lamp's normal report is sent to the lamp and is PB13's. `LATE_COMMAND_S = 0` builds the strict reading (every command during the sync refused and dropped). The notes are memory only, at most `LATE_KEEP` (16) per lamp, oldest dropped | R8; [assumed: 10 s covers a Goodnight press to the area's stop, a slow box request included (AF11); AM17 measures it] |
| PB12 | **Control4 commands to a streaming lamp are refused, as before #602** (rewritten 2026-12-05: stage 1 §5.1 and D21 restored; the sending of 2026-12-04 and its PB12-F withdrawn), under both After A Sync Ends values: the light driver's refusal for a Hue Light and for a zone or room light whose lamps all stream (`send_light` while syncing; a zone light reads `streaming` "true" then [code: `bridge/zone_lights.lua`, `stream_fields`]), and the bridge driver's for a light (`HUE_SET`, `HUE_DIM`: nothing queued, answered with the known state, `send_state(rid, "streaming")`, as on `main`) and, new, for a zone light whose lamps all stream (no grouped_light PUT; answered the same way), because the light driver passes a refused `HUE_SET` on to the bridge for PB11. `HUE_STATE` carries no `stream_keeps` (withdrawn). A zone or room light with only some lamps streaming sends as before (stage 1 §5.1): its other lamps obey, and its streaming lamps' views take it and are overridden at the end (PB6). A load group's member that streams is left out of the batch, as on `main`. A Hue Scene recall is sent as before (stage 1 §5.2, "Recall is unchanged"; PB12-F's refusal withdrawn), its streaming lamps overridden at the end (PB14) | the owner, 2026-12-05; D21 |
| PB13 | **A change that reached the lamp after its stream** (rewritten 2026-12-05): after the lamp's own streaming-false report and before its put-back is sent, (a) a Control4 command for it reaches the bridge (`e:asked` on a held lamp that no longer streams: a light command, a group command, a Hue Scene recall or Off, a hold; the lamp obeys it, since it no longer streams), or (b) its view changes by anything but its own put-back (a Hue automation, the Hue app or a switch at that moment): the change reached the lamp itself, and its put-back is dropped, since it would undo a word given after the sync ended. At the restore a lamp whose light-queue PUT is still pending or in flight (`ctx.queued`) is dropped the same way. Not for (b) the late echo of a group command or a Hue Scene recall noted while the lamp still streamed (`e:asked`'s "group": one that went to Hue; a light command refused during the sync never reached Hue, so no echo of it follows and it excuses nothing, review fix 2026-12-05): a view change less than `PUT_SETTLE_S` after such a note reached only the view, so the put-back goes (it replaces the light queue's in-flight test of 2026-12-04, since no light PUT goes to a streaming lamp now). **Hue's own end state**: where AM15 shows the area applies a "light state after streaming", that change lands after the lamp's normal report and is no word of anyone's: a view change in the first `RESTORE_AFTER_S` after the report does not drop the put-back (`HUE_END_STATE`), so the put-back overrides Hue's end state as it overrides any change during the sync (its other use of 2026-12-04, the last word taken from the view at the report, goes) | [assumed: a command reaches a lamp that reads normal, AF10's "until a command reaches it"; an echo arrives within about a second: AM16, AM17]; AF10's "no end-state report" was one area, hence AM15 |
| PB14 | **A scene recalled during the stream** (rewritten 2026-12-05), from Control4 or the Hue app, is overridden at the end like any change (PB1, PB6): its lamps that streamed get their capture back; its lamps that did not stream keep it (PB3 never touches them), so a room can end half in the scene; a Control4 recall as the sync ends is recalled again after the stream (PB11). A dynamic or smart scene that ran **before** the sync comes back as its colours at the capture, not moving (N2). Recalling the room's or zone's own scene from before the sync is #613 (18). Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) RD1, RD4, 2.2 to 2.4): in a room session the scene that was active before the room powered on (or before a Navigator started the sync) is recalled itself, for its whole room or zone, so the room no longer ends half in the film's scene: the film's scene is overridden on every lamp of the returned scope, those that did not stream included; a dynamic scene moves again and a time-based scene is activated again. Outside a session this rule stands | departure for the scene before the sync, 12; [assumed: a recall changes only a streaming lamp's view; AM26 (c), (d)] |

An undelivered put-back is unchanged: the queue retries for up to 30 s,
then `on_undelivered` gives the device the state the bridge knows (#428 D8).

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
| AC5 | Programming's Power Save command | refused: nothing sent, Last Action and a log warning (3.4, AQ2) | AUTOMATIC refusal | never (AQ2): sending power save for programming (the cure's few seconds are the driver's own, R7, AC106) | Last Action `Not done: ... stays awake` |
| AC6 | An install with At Room Off = Power save is updated | rows removed; Room Off stops syncing; the sleeping box woken after two reads; the seat record set; the box's own automations turned off (4.9) | AUTOMATIC | reading a stored "Power save" | Last Action twice (3.3) |
| AC7 | The box's button, short press, during a film | put back at once on Control4's input, whatever the other input holds (8.2, AQ3) | AUTOMATIC | | Last Action (8.2) |
| AC8 | The button held 3 s (pairing, SB82); a long hold (factory reset, [assumed]) | nothing; a reset then reads as B6 | none | registering or choosing an area by itself | B6's texts |
| AC9 | A power cut or a reboot | after 20 s of silence, wake only after two asleep reads 10 s apart, the identity checked; the seat record keeps the input of the last awake read before the silence as the one it slept on (5.3) | AUTOMATIC | writing before the identity check (rule 6) | Last Action `... (it answered again after a restart)` |
| AC10 | Power switched with the room (TV USB, a switched outlet) | Attention after the second time | AUTOMATIC report | anything else | Attention switched power |
| AC11 | A firmware update (the update hour, or from the Hue app) | no wake and no settings write while `action` is busy or for 120 s after a build change; then both as usual (AC66) | none | sending `action` or `update` | Status firmware; the Firmware row |
| AC12 | Overheating or undervolt | no wake while either | none | defeating the box's protection | B25's texts |
| AC13 | The registration refused, the box forgotten or reset (B5, B6, SB87) | nothing is written | none | | B5, B6 |
| AC14 | Wi-Fi lost, the box unreachable (B13), its address changed (B11) | nothing while silent; AC9 at contact | none | counting a failed read as asleep | B13, B11 |
| AC15 | An unknown mode, or `hdmiActive` and `mode` disagree | no write | none | | `unknown (<mode>)` |
| AC16 | The box replaced (B7, B8) | the old box's records (its own values, the seat record, the sink latch) never applied; the new box's values recorded at its first reads, then its automations turned off | AUTOMATIC | putting one box's values on another | B7, B8, then the settings Last Action |
| AC17 | HSB3 (one input) | the cure as in its wiring (it needs no other input); no re-seat, no input fix; its settings without `usbPowersave` and `hpdInputSwitch` (SB62) | as its wiring (7.2) | sending a key it lacks | dark texts (6.4) |
| AC18 | HSB1 (has `usbPowersave` and `hpdInputSwitch`; `soloMode` only from API level 14) | the same rules; the fault [assumed]; `hdrMode` and `forceDoviNative` never written | as each row | | |
| AC19 | The box slow or timing out (AF11) | no extra reads for keep-awake; a cure or a re-seat starts after two good reads; a cure's wake goes at `CURE_STEP_MS` without a read that shows the sleep (7.4) | AUTOMATIC | leaving the box asleep for want of a read | |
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
| AC24 | Room On, the box asleep elsewhere, or its input at risk | the recipe (5.3): SR0, the start, then the sequence if no read has shown a picture 10 s after it lands (the at-risk bound, in every wiring, 7.2): the re-seat, and the cure 10 s after the box is back on B if there is still no picture | AUTOMATIC | the stuck sequence with no follow-up; a selection while asleep to choose the wake's input (SR1) | Last Action at risk (6.4) |
| AC25 | Room On, the box awake on another input (the button at rest) | one PUT with the input | AUTOMATIC | | |
| AC26 | Zapping while watching | as today; no fresh read | AUTOMATIC | | |
| AC27 | Controller reboot, Director restart, Update Driver while the box slept | the wake after two reads (4.7); the settings checked at the same reads (4.9); what the reads show of the input and the sync is the baseline (8.2, 8.4); nothing else | AUTOMATIC | an input, mode or sync at start | Last Action `... (it slept while the controller restarted)` |
| AC28 | (withdrawn) A reboot while a Control4 power-save order holds | no such order exists: Power Save is refused (AQ2); a reboot is AC27 | | | |
| AC29 | A project restored from a backup | a seat record and a record of the box's own values only for the same box id; a backup older than the pairing has no record, so the next first reads record the box's current values (the driver's own zeros) and say so in the log | AUTOMATIC | applying a record of another box | |
| AC30 | The device deleted in Composer | AC67: the box's own values sent back once, best effort; the registration stays | AUTOMATIC (best effort) | deleting the registration | the manual; Forget Pairing first is the sure way |
| AC31 | Two controllers or projects on one box | both keep the same settings off (no fight); every sleep is woken; a sync the other project starts while this room is off and this driver's last word is not a start is stopped once per link (8.4), then left running; Attention once | AUTOMATIC | deleting the other registration | Attention two registrations |
| AC32 | Second output, Follow Room None (W2) | keep-awake wakes; the power-save triggers and the input switching kept off, `linkAutoSync` left as the box's own and its recorded values put back when Follow Room is set to None (N4); no input fix (no session); no plan stop (no plan); a dark sync the box started is shown with `Fix Sync Picture repairs it` (6.4), and Fix Sync Picture runs the sequence on a person's word (with `linkAutoSync` on, the box syncs again by itself after a cure's wake, AF16) | AUTOMATIC wake and settings; the repair by Fix Sync Picture | an automatic repair | Status dark |
| AC33 | The room watches a source that bypasses the box (in line, behind a receiver) | a sleeping box is woken only at Room Off or a source through the box (R5); no cure or re-seat; no input fix (no session through the box) | none | a cure or a re-seat; a wake that may switch the TV to the box | Status held |
| AC34 | Wake, Get Ready, Start Sync or the Hue Sync button during the back-off or a hold | Control4's intent: wakes at once and resets the back-off (4.6) | AUTOMATIC | | |
| AC35 | A dealer gate waits for Sync Ready | Ready can become true at rest; events on settled changes; a cure moves neither (5.5); under `seat.SEAT_AT_REST`, Ready rises after SR4's window | AUTOMATIC | Ready waiting for a picture or the at-risk record | events 16, 17 |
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
| AC39 | The box loses its bridge link (B18, E14) | keep-awake and the input go on; the watchdog is off (clause 2), so no cure | AUTOMATIC | stopping rest awake | B18 |
| AC40 | Another app streams (`busy`) | no cure, no re-seat | none | | |
| AC41 | Hue's end state during a re-seat or a cure | a re-seat: the area stays active, no put-back; a cure: the area is kept (`keeping` true), no put-back (7.6, PB7) | none | | |
| AC42 | A person steps through inputs with the button during a session | each step put back (8.2, AQ3); the fight bound ends it after three | AUTOMATIC | | Last Action put-back; Attention input fight |
| AC43 | A person picks an input in the Hue Sync app during a session (plugged or linked) | put back at once (8.2, AQ3); at rest, AC75 | AUTOMATIC | | Last Action put-back |
| AC44 | A house that wants the box dark for weeks | the plug: the box goes silent, Online false after 5 minutes (B13), nothing is written; programming's Power Save is refused (AQ2) | none | never (AQ2): a sleep path | B13's texts |
| AC45 | The awake box's LED lights a room at night | nothing; the manual points to the Hue Sync app | none | writing `ledMode` | the manual |
| AC46 | A person stops sync in the Hue app during a dark sync, or during any sync Control4 plans | the guard releases `unexplained` (section 9); the stop stands (R6); no cure or re-seat without a sync intent | AUTOMATIC | a resume, a cure or a re-seat after the stop | Last Action `unexplained` |
| AC47 | Several boxes | per box: clocks, budgets, records | AUTOMATIC | shared bounds | |
| AC48 | Two boxes chained on one TV (B27) | each bounded on its own [assumed rare] | AUTOMATIC | | |
| AC49 | One box in two rooms' paths (C12) | the target from Director's route or the followed room | AUTOMATIC | | |
| AC50 | A whole-house power cut | per box; nothing synchronised | AUTOMATIC | | |

### 11.4 Interactions with what exists

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC51 | The Resume Guard against a cure, a re-seat, an input fix or a plan stop | tags ignored; the window: a cure held silently and not counted, rung 2 for a re-seat; adopt after a fix, or the route's own start when the move ended the sync (7.5, 7.6, 8.2); a plan stop only where Control4's last word is not a start (8.4) | AUTOMATIC | an intent dropped by our own write | |
| AC52 | The guard's rung 0 against keep-awake and the cure | a wake never resumes a sync; inside a cure's window rung 0 does not release `power` (section 9) | AUTOMATIC | resuming after a sleep; releasing the intent for the cure's own sleep | |
| AC53 | Programming during a re-seat or a cure | a re-seat: `HDMI_INPUT` held, no event 6, no `INPUT_OUTPUT_CHANGED`; a cure: `POWER`, the sync, `HDMI_INPUT` and `SYNC_READY` held, none of events 1 to 3, 9, 10, 13, 14, 16, 17 (7.5) | AUTOMATIC | | the log and Last Action keep it |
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

Rewritten 2026-12-05 (AQ4 reversed): the rows keep their numbers; AC84 is
withdrawn; AC116 to AC126 are new. Placeholders as above; the lamp is the
Living Room TV's gradient strip.

| # | Case | What the bridge driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC57 | A stream ends, After A Sync Ends = Put the lights back, nothing asked during it | each streamed lamp gets its capture in one PUT with the 3 s fade, though its view already reads it (PB1, PB3) | AUTOMATIC | skipping a lamp because the view matches; a put-back with no fade | Last Action `Lights put back after the sync: Living Room TV (1 lamp, their state from before the sync)` |
| AC58 | As Hue decides | nothing sent after the sync, late commands included (PB5); Control4 commands during the stream refused, as under Put the lights back | AUTOMATIC | writing the area's end state | the help text |
| AC59 | A lamp of the area that never streamed | nothing sent. Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) RD1, 2.2 "Never touched", section 4 departure 1): such a lamp still gets no PUT of its own and never the warm white, but it returns to the scene from before the room powered on when it lies in a recalled room or zone (the owner's override) | AUTOMATIC | reverting it | |
| AC60 | Goodnight: Room Off and the room's lights off together | the off is refused while the lamp streams, noted, and comes at most `LATE_COMMAND_S` before the area's stop, so the put-back carries it: the lamp fades out (PB11, R8); an off that comes after the lamp's normal report is sent and reaches the lamp, and its put-back is dropped (PB13) | AUTOMATIC (R8) | fading the lamp back up after Goodnight | the device's `Not changed: ...` at the press, then the off when the put-back lands; the bridge's `(1 lamp, the command given as the sync ended)` |
| AC61 | A Control4 command to a lamp during the stream (a light, a zone or room light whose lamps all stream, a keypad), more than `LATE_COMMAND_S` before the sync ends | refused and answered with the known state; not sent to Hue; not applied at the end: the capture goes (PB6, PB12) | AUTOMATIC | applying it at the end; showing it as done | Last Action `Not changed: the lamp follows the TV while it syncs (Living Room Sync Box)` (`the lamps follow the TV while they sync ...` on a zone light) |
| AC62 | A stop the module did not see (a reload) | PB10 | AUTOMATIC | putting back after an unseen stop | |
| AC63 | A lamp not imported into Control4 | put back like any lamp | AUTOMATIC | | Last Action counts it |
| AC64 | An unbound stream pauses (another app) | 12 s wait, then the fade (PB3b) | AUTOMATIC | lighting the room per pause | |
| AC79 | A Hue automation, the Hue app or a Hue switch changes a lamp during the stream (the sunset smart scene of #598) | it reaches only the bridge's view; overridden at the end: the capture goes (PB1, PB6, the owner's 2026-12-05 decision); the device shows the change meanwhile only if Hue reports it (PB6b, AM26) | AUTOMATIC | keeping it after the film | Last Action `... (their state from before the sync)` |
| AC80 | A Control4 command and a Hue automation both during one stream | neither is applied; the capture goes; a Control4 command in the late window is (PB11) | AUTOMATIC | | |
| AC81 | A Hue Scene recalled during the stream (from Control4 or the Hue app) | its streaming lamps get their capture at the end; its lamps that do not stream keep the scene (PB14); a Control4 recall in the late window is recalled again after the stream (PB11). Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) RD1, RC21, 2.5): in a room session the scene from before the room powered on is recalled for its whole scope at the return, overriding the film's scene on its lamps that did not stream too; a recall in the 10 s before the room goes off is a word and is recalled again (PB11) | AUTOMATIC | | |
| AC82 | A scene recalled as the sync ends, after the lamp read normal | it reached the lamp; that lamp's put-back is dropped (PB13 (a) for a Control4 recall, (b) for the Hue app's), so a dynamic scene keeps moving | AUTOMATIC | a put-back over it | |
| AC83 | A Control4 command to a streaming lamp under As Hue decides | refused, as under Put the lights back (PB5, PB12); nothing sent after the sync | AUTOMATIC | a command that would never be applied looking kept | Last Action `Not changed: the lamp follows the TV ...` |
| AC84 | (withdrawn 2026-12-05 with PB12-F: no command is sent to a streaming lamp, so whether one would end its stream decides nothing) | | | | |
| AC92 | A gradient lamp, or a lamp with an effect, before the sync | put back with its gradient points or its effect as the capture holds them, with the fade (PB3, N2) [assumed shapes, AM26's GET]; a late command's colour flattens it, as it would outside a sync | AUTOMATIC | flattening a gradient to one colour | |
| AC93 | A keypad hold or a tap ramp on a held lamp | refused like any command (PB12); a tap ramp's target as the sync ends counts as a late command with the fade in place of its ramp time, a hold does not count (PB11) | AUTOMATIC | a relative dim of unknown end merged into the put-back | |
| AC116 | A Watch scene dims the room and starts the film at once | the dim's PUT, still queued, in flight or unechoed when the area goes active, is part of the capture (PB2 (b)): after the film the lamp comes back to the dimmed level, the room as the scene left it, not as it was before the scene. Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) DD17, DD20, A2): reversed for an area with a session: the capture is as of the room's first signal less 3 s (at a Navigator's press, the press, with PB2 (b)'s overlay), so the scene from before Watch comes back, not the Watch look; a dealer who wants the Watch look programs it on the event Lights Put Back. An area with no session keeps this row | AUTOMATIC | capturing the stale view under the dim | |
| AC117 | A Control4 command in the second between the area going active and the lamp's own streaming report | the lamp does not stream yet, so the command is sent and the lamp obeys it until the stream takes it; it came after the capture, so it is overridden at the end like any change during the sync (PB2, PB6) | AUTOMATIC | replacing the capture with it | |
| AC118 | A new sync starts within seconds of the last put-back | the put-back still queued, in flight or unechoed is the new capture (PB2 (b)), never the view it had not reached | AUTOMATIC | capturing the TV's last frame or a stale view (#598 fault 1) | |
| AC119 | A person's command, the Hue app or a motion sensor changes the lamp after the sync ended but before its put-back | the change reached the lamp; its put-back is dropped (PB13), so the person's word stands | AUTOMATIC | fading the lamp over a word given after the film | |
| AC120 | A zone or room light with only some lamps streaming, commanded during the film | sent as before: its other lamps obey at once and keep it; its streaming lamps get their capture at the end (PB6, PB12); a command in the late window reaches them too, through the put-back (PB11) | AUTOMATIC | refusing the lamps that do not stream | Status `2 of 6 lamps syncing with the TV` |
| AC121 | A Control4 command while the put-back fades | the command goes as usual (the lamp no longer streams and is no longer held); Hue takes the newer PUT from where the fade has reached; if the put-back is still in the light queue, the queue merges them, the command's fields winning (bridge/commands.lua) | AUTOMATIC | finishing the fade over the command | |
| AC122 | A dynamic or smart scene ran before the film | it comes back as its colours at the capture, still (N2, PB14). Current (#613, 2026-12-05; [`syncbox-restore-design.md`](syncbox-restore-design.md) 2.4, RC7, RC8): in a room session the scene itself is recalled, a dynamic one moving again and a time-based one activated at the slot current when the room goes off | AUTOMATIC | | the manual; #613 recalls the scene itself |
| AC123 | A command given more than `LATE_COMMAND_S` before the sync ends that the person still meant as the room's state after the film (a Goodnight that programming delays, or a dim at the credits that the film then outlasts) | dropped: the capture goes (PB6, PB11) | AUTOMATIC | | the device's `Not changed: ...` at the time; the manual says a command during a sync is not applied afterwards |
| AC124 | After A Sync Ends changed during a sync | read when the restore runs (`after_sync()` in `run_restore`, as today); devices hear nothing new, since both values refuse commands (no `stream_keeps`) | AUTOMATIC | | |
| AC125 | The bridge restarts or reloads between a refused late command and the stop | the note is lost with the memory; the capture goes (or first sight, PB10) | none | persisting notes | |
| AC126 | Mixed builds for a moment (an Update Driver that reaches the drivers one at a time) | a light driver of 2.0 beta 6 refuses locally and passes nothing on, so a late command has no note and the capture goes; this light driver on a beta 6 bridge passes a refused `HUE_SET` on, which that bridge refuses for a light but sends as a group PUT for a zone light whose lamps all stream (its views change; that bridge's put-back decides); the five packages install together (`deploy.py`), so it lasts seconds | none | | |

### 11.6 The sequence and Fix Sync Picture (R7, new 2026-12-04; rewritten 2026-12-05, AD13)

| # | Case | What the driver does | Class | Never without a click | The owner sees |
|---|---|---|---|---|---|
| AC97 | Second output: a dark sync Control4 started, or a start into an input at risk (SR0) | the sequence (7.4) on the verdict, 20 s dark or 10 s after an at-risk start: the re-seat (invisible, AM10), and when the box still has no picture 10 s after it is back, the cure: the sleep, 3 to 5 s, the wake alone, the start, about 9 s to the picture, the receiver's "no signal" screen on the TV meanwhile and a flickering lamp (AM10) | AUTOMATIC (AD13) | a sleep that is not ended by the cure's own wake | Status re-seating, then curing; Last Action success or at risk (6.4) |
| AC98 | In line or behind a receiver: a dark sync Control4 started, the box's output linked | the sequence on the verdict only (20 s, or 10 s at an at-risk start); the TV already shows nothing from the box; the re-seat may make it handshake again for a second or two, the cure gives a few seconds with no signal from the box [assumed either way: parked]; no cure watch (withdrawn 2026-12-05) | AUTOMATIC on the verdict (AD13, AR9) | a repair ahead of the verdict; a repair with the output not linked or the input unplugged | as AC97 |
| AC99 | (withdrawn 2026-12-05 with the cure watch, AD13: the sequence is automatic in every wiring; what the cure does to a TV or receiver in line and behind a receiver stays parked, section 14, and the sequence's bounds limit it) | | | | |
| AC100 | Room Off, a source that leaves the box, a Follow Room change, a Control4 input write or a Control4 stop during a cure | the cure ends at its next step and sends no start; a sleep not yet out is cancelled; once the sleep is out its wake goes alone and the Control4 write follows at the first read after it, except in the display wirings after Room Off or a source that skips the box, where the box stays asleep under R5's hold until Control4's next start through it, which wakes it on the input it slept on; a Control4 start after the wake is planned from the seat record (7.4 step 10) | AUTOMATIC | a wake in one PUT with an input or a start; leaving the box asleep on a second output | Last Action of the Control4 act; Status held (4.10) |
| AC101 | The cure's wake lost, refused, or the box silent after the sleep | keep-awake wakes it at the first read after the window, at once (class `cure`, its gates applying); the guard keeps rung 0 off until that wake lands and then resumes once (7.6); the try counts as failed; a silence of 20 s is a contact (4.7) | AUTOMATIC | waiting for `OUTSIDE_SETTLE_MS` or two asleep reads | Last Action `... (it stayed asleep after the picture repair)` |
| AC102 | The cure's stop at the bridge, for a cure that brings the sync back | `keeping` true through the window: no put-back, the label and the lamps' streaming flag held; a Control4 command in those seconds refused like any during the sync, and dropped at the final stop since the sync came back (7.6, PB7, PB11, PB12; 2026-12-05) | AUTOMATIC | a lamp flashed to its pre-sync state for the cure's seconds | `Not changed: ...` for such a command; nothing else on the lamps' devices |
| AC103 | The cure's stop seen by the guard, keep-awake, the put-back, the plan stop and programming, for a cure that brings the sync back | none of them acts or counts inside the window; the sync box's events 1 to 3, 9, 10, 13, 14, 16 and 17 do not fire and `SYNC_READY` does not move (7.5, 7.6, section 9); the Hue Bridge's own Sync Stopped and Sync Started fire, as for a resync | AUTOMATIC | an interruption, a Power Save event or a budget try for the driver's own step | the log and Last Action keep it |
| AC104 | Two sequences in an episode give no picture (a source asleep with +5 V, a fault neither the re-seat nor the cure reaches), or six in an hour | give up until the plan changes or Fix Sync Picture (7.4 step 8) | AUTOMATIC bound | an unbounded cycle of sleeps | Status give-up and Attention (6.4) |
| AC105 | A gate at the trigger: a firmware action or a build change in the last 120 s, overheating, undervolt, a take-over, a Control4 write waiting | the sequence waits for the gate, at most its cap (35 s), then the try fails; once the cure's sleep is out the wake goes, a firmware action (AC114) and R5's holds (AC100) excepted (7.4) | AUTOMATIC | a sleep during a firmware action or under the box's own protection | Status dark |
| AC106 | Programming's Power Save, or a dealer who wants the cure from programming | Power Save refused as AC5; programming's Fix Sync Picture runs the whole sequence once (the re-seat first; the cure only if needed), the owner's decision of 2026-12-05 (7.7) | AUTOMATIC refusal of Power Save; Fix Sync Picture as asked | a sleep path from programming (AQ2): a power save on its own, or one left asleep | Last Action `Not done: ... stays awake`; Fix Sync Picture's texts (6.4) |
| AC107 | A cure on a box whose `linkAutoSync` is still on (Fix Sync Picture under W2, a setting back on) | the box syncs by itself after the wake (AF16); the cure's start changes nothing | AUTOMATIC | | |
| AC108 | The driver restarts inside a cure window (Update Driver, a Director restart) with the box asleep | the window is memory only and goes; keep-awake's start rules (4.7) wake the box after two reads 10 s apart, on B, the input the persisted seat record says it slept on; what the reads show of the sync is the baseline (N7) | AUTOMATIC | leaving the box asleep; a start at driver start | Last Action `... (it slept while the controller restarted)` |
| AC109 | A period boundary, or a hand-set level, around a cure | the window hides the stop from `periods.lua`: no hold released; a boundary inside the window applied at its close; the cure's start carries the levels the box had (7.4, 7.6). **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LC37, LC38): no periods and no holds; the cure's start carries the levels the box had, and the session's levels, when due, wait for the window's end | AUTOMATIC | dropping a hand-set level for the driver's own step | |
| AC110 | (withdrawn 2026-12-05: the owner decided R7, AD13; `seat.REMEDY` and its "reseat" alternative go, the re-seat being the sequence's first step) | | | | |
| AC111 | A person stops the sync or turns the box off in the Hue app inside a cure window | not seen: it cannot be told from the cure's own steps, and the cure's wake and start override it; a stop after the window stands (R6, section 9) | none | | the log |
| AC112 | A Sync Intensity or brightness press, a mode change or a Wake from Control4 during a cure | folded into the cure (`s:fold`): the levels and the mode go with its start, latest wins; the cure goes on (7.4 step 10) | AUTOMATIC | dropping the press; ending the cure for it | the press's own Last Action when the start lands |
| AC113 | Behind a receiver, a Listen (music) start into an input at risk | the start as `start_plan` plans it (av's Listen write no longer bypasses it); no automatic repair, since music gives no dark verdict (6.1 clause 1): Status and Attention name Fix Sync Picture, which runs the sequence on a person's word (6.4, 7.7) | the repair by Fix Sync Picture | an automatic repair with no evidence of darkness | Status music at risk (6.4) |
| AC114 | A firmware action read during the cure's sleep | the try ends as failed and the cure sends nothing more; keep-awake wakes the box under its gate 5 once the action ends and the build settles (7.4 step 6) | AUTOMATIC | a wake into a firmware action | Status firmware (4.10) |
| AC115 | The cure's start lost or refused, or the box slow (AF11): the window closes with no sync | the guard, its hold counted from the cure's sleep: Sync Interrupted, one resume at once, Sync Resumed if it holds, else SUSPENDED, `keeping` false and the put-back (7.6, section 9) | AUTOMATIC | a fresh 20 s hold that outlasts the bridge's cap | the guard's texts |
| AC127 | The re-seat heals the stuck box (8 times in 12, AF19) | a picture within `RESEAT_WAIT_MS` (10 s) of the box being back on B ends the sequence: no cure, no power save, the sync and the area untouched (7.4 step 4) | AUTOMATIC | a cure after a picture | Last Action `... re-seated the input (via HDMI 3); picture back after 7 s` |
| AC128 | The re-seat does not heal (4 times in 12) | the cure 10 s after the box is back on B, the re-seat's reads as its two good reads, its gates at its sleep (7.4 step 5) | AUTOMATIC | a second re-seat in the same try; waiting longer than the measured heals need | Status curing; Last Action `... still no picture 10 s later, so put the box in power save ...` |
| AC129 | No away input: HSB3, every other input connected in Composer or plugged (a plugged one only for Fix Sync Picture, 7.3) | the sequence starts at the cure | AUTOMATIC | an away step to a connected input, or to a plugged one by itself | Last Action `... (no free input to re-seat it through)` |
| AC130 | The box refuses the away or back input, or it does not land | the cure follows at once, putting the box on B first if it is not there (7.4 steps 5 and 5.1) | AUTOMATIC | giving up on a sync the cure could repair | Last Action `... could not re-seat the input, so ...` |
| AC131 | The picture comes after the 10 s, before the cure's sleep is out (a gate held it, a slow read) | the re-seat's late success: no cure (7.4 step 4) | AUTOMATIC | a sleep after a picture | Last Action the re-seat's success |
| AC132 | A person's stop (the Hue app, the box's button) or a Control4 stop, Room Off, a source that leaves the box or a Follow Room change during the re-seat or its wait | the sequence ends; during the away step the back write still goes unless a Control4 write names an input; nothing escalates (7.4 step 6; R6) | AUTOMATIC | a cure after a stop, which would restart the sync a person stopped | the stop's own Last Action |
| AC133 | A Sync Intensity or brightness press, or a Control4 input write, during the re-seat or its wait | the press goes as usual (the sync never stopped) and a cure waits for it to land (gate 4); a Control4 input write ends the sequence (no back write when it comes during the away step) | AUTOMATIC | holding a Control4 write for the re-seat | the press's own Last Action |
| AC134 | In line or behind a receiver, the re-seat on a dark verdict | the TV already shows nothing from the box; the away input's nothing may make it handshake again for a second or two [assumed: parked]; Fix Sync Picture on a box with a picture shows that handshake, the person's ask | AUTOMATIC on the verdict; Fix Sync Picture as asked | a re-seat ahead of the verdict by itself | |
| AC135 | Fix Sync Picture while the sequence or a cure runs (the driver's own, another run, SR3, SR4) | refused at once; the running one goes on (7.7) | AUTOMATIC refusal | two repairs at once | `Fix Sync Picture not done: the box is being repaired already (...)` |
| AC136 | Fix Sync Picture while the Resume Guard holds a resync | refused at once: the guard's own resume is the repair then; try again in a few seconds (7.7) | AUTOMATIC refusal | a re-seat or a sleep in the middle of the guard's hold | `Fix Sync Picture not done: the sync is being started again after an HDMI change; ...` |
| AC137 | Fix Sync Picture with the box asleep (outside Control4, a held wake of R5, the back-off) | a Control4 start-type intent: keep-awake wakes the box at once through its back-off and holds; the run waits for two awake reads, then the sequence on B; the box not awake within the cap (35 s): the run ends (7.7) | AUTOMATIC | a re-seat or a sleep on a box asleep | Last Action the run's end |
| AC138 | Fix Sync Picture while the box shows a picture | the re-seat runs (invisible on a second output, AM10) and ends at the picture: no cure; Last Action says the picture was there before too (7.7) | as asked | a cure on a box with a picture | `Fix Sync Picture on HDMI 1: re-seated the input (via HDMI 3); picture there after 2 s (it was there before too)` |
| AC139 | Fix Sync Picture with the box not syncing (the room off, Do not sync, `Leave it` after a resync) | the re-seat; with no picture 10 s later (a source off), the cure with no start: the box rests awake on B, having slept there, so B is no longer at risk; the last word is left as it was (7.7) | as asked | a sync started for it | Last Action the steps |
| AC140 | Fix Sync Picture with no wired input known (in line with nothing routed and no sync; a second output with no Composer connection) | refused with the hint (7.7) | AUTOMATIC refusal | a guessed input (8.1) | `Fix Sync Picture not done: the driver does not know the box's wired input ...` |
| AC141 | Fix Sync Picture after a give-up, or over the hour's budget | runs, counts toward the budget and starts the episode afresh, so the driver's own second try may follow 30 s after a failed run (7.4 step 8, 7.7) | as asked | refusing a person's word for the driver's own bound | the run's texts |
| AC142 | Programming that calls Fix Sync Picture again and again (a dealer's timer, a button held in a loop) | each run while none runs; refused while one runs; each run said in Last Action and the log; the driver's own repairs stop at the hour's budget the runs fill (7.7) | as asked | | Last Action each run |
| AC143 | Fix Sync Picture during a firmware action, overheating, undervolt, an input put-back on its way, or before the driver's first read | refused at once with the reason (7.7) | AUTOMATIC refusal | a write the gates forbid | `Fix Sync Picture not done: ...` |
| AC144 | Fix Sync Picture before the driver's late init (a Director restart, an update) | it waits for late init and runs then, as every programming command does (`common/device.lua`), the action included (one handler) | AUTOMATIC | | |
| AC145 | In line or behind a receiver, the TV or receiver handshakes again after the re-seat (its output reads `plugged` for a read or two), or the bridge's state blips, between the escalation and the cure's sleep | the cure waits, as at a gate, while a read on B shows no dark verdict, and goes at the next dark read; still none at the cap (35 s): the try fails, so the second try follows 30 s later where a dark verdict holds, and after two the give-up (7.4 steps 2, 4 and 8; review of 2026-12-05) | AUTOMATIC | a sleep with the output not linked; a counted try that ends with no second try, no give-up and no hint | Status curing, then dark; the give-up's texts |
| AC146 | Fix Sync Picture with no free input (HSB3, every input connected or plugged) on a box that shows a picture | nothing is sent: a picture on B ends the sequence before the cure (7.4 step 4); the first line says the cure comes only with no picture (7.7) | as asked | a cure on a box with a picture; a Last Action that claims a re-seat nobody sent | `Fix Sync Picture on HDMI 1: the box shows a picture there, so nothing was sent (no free input to re-seat it through)` |
| AC147 | The box drops the sync during the re-seat's wait (or a Control4 write names the same input) and the guard resumes it, still dark | the sequence ends with no cure (7.4 step 6); the try counts as failed since the plan did not change, so the second try follows 30 s later on the dark verdict (7.4 step 8) | AUTOMATIC | an episode stuck with a try and no second one | Status dark, then re-seating |

## 12. Control4 guidelines

The lighting sources are the light_v2 best practice and extras (BP
`_50-LIGHTV2BESTPRACTICE.md`, EX `_51-LIGHTV2EXTRAS.md`), the light_v2 proxy
protocol (LV2) and the checklist
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md). Every brief for
agents C, E, F and I names them as required reading (16.1), and the
coordinator reads them for the light driver's change (PB12, PB11). The sync
box itself is an AV switch with UI Buttons; L58 puts the UI Button outside
the Lighting menu. The put-back's rows were rewritten on 2026-12-05 (AQ4
reversed): this is close to the original O11, with "always send", the fade
and R8 added.

**The fade, `PUT_BACK_FADE_MS` = 3000 ms.** One PUT per lamp carries the
capture and `dynamics.duration` = 3000 (PB3). Why a fade, and why 3 s:

- **Control4's lighting moves, it does not jump.** BP "Brightness Target
  API" describes a dimmer's change as a transition to a target over a rate,
  which the proxy is told of (`LIGHT_BRIGHTNESS_CHANGING`) and Customer
  Interfaces animate; LV2's `brightness_rate_min` and `brightness_rate_max`
  (LV2 caps `_1.5-BRIGHTNESSRATEMIN`, `_1-BRIGHTNESSRATEMAX`) give every
  light a ramp range, which these drivers declare as 0 to 6 000 000 ms (L11,
  `turn-on-design.md` D20). A put-back that snaps a lamp from the TV's
  colour to its evening state in Hue's own short default transition is not
  what a Control4 dimmer does; the owner asked for the lights to "come back
  up like they do at the movies. Or in the case of a bright room just fade
  away".
- **3 s is these drivers' Control4 feel for a change over the whole
  range.** Control4 publishes no default rates [assumed, L16]; #421 D3 set
  the default click rate to 3000 ms for the whole range, "slow enough to
  catch with a second tap" (L15, L16, verified on the house). The put-back
  usually changes colour and brightness at once, often over most of the
  range (a saturated frame to warm white, or to off), so it takes the time a
  person's tap on these drivers takes to cross the whole range: never
  faster than Control4 would move the light, and over within a few seconds
  of the restore's own wait (PB3b), the room as it was about 6 s after the
  last lamp left the sync.
- **Not the proxy's default rate.** LV2's `SET_BRIGHTNESS_RATE_DEFAULT`
  (`_21.3-SETBRIGHTNESSRATEDEFAULT`, L23) is a rate per Control4 device for
  generic on and off, Navigators and customer scenes, kept by the light
  driver: the bridge does not know it, a lamp not imported (PB9) has none,
  and it reads 0 until the proxy sends one, which would give no fade at all.
- **Within Hue's limits.** A CLIP v2 light PUT has one `dynamics.duration`
  for colour and brightness together (D9), so one PUT carries both and the
  fade (BP "Handling Consecutive Brightness and Color commands"); the bridge
  accepts `dynamics.duration` on a light and honours it there
  (`lights-design.md`, verified 2026-10-21, 2026-10-23 and #249), up to the
  6 000 000 ms these drivers already use as Hue's ceiling (#430 D20
  [assumed for a light]); an off with a duration fades a light out before
  it goes off (L18: the bottom tap's timed off, `on` false with
  `dynamics.duration`, verified on the house 2026-10-22) [assumed for a
  lamp leaving a stream, and for a gradient's points: AM14 checks both with
  the owner's eyes]. The light queue's
  token bucket (10 a second, burst 10) sends a whole area's put-backs within
  about a second.

The constant is the owner's to tune after AM14; nothing else depends on it.

| Rule here | Guideline | How it meets it |
|---|---|---|
| PB3 (always send, one body) | BP "Handling Consecutive Brightness and Color commands": brightness and colour arriving together are combined | one PUT carries on, brightness, colour and the fade (one duration, D9) |
| PB3 (a bare off) | BP "Setting Color while the Light is Off": no turn-on just to set a colour | an off capture goes as a bare off with the fade; no colour is pushed to a lamp that stays off |
| PB3 (the fade) | BP "Brightness Target API"; LV2 caps `_1-BRIGHTNESSRATEMAX`, `_1.5-BRIGHTNESSRATEMIN`; L11, L15, L16, L23; D9 | the lamp moves to its state from before the sync over 3 s, the time a Control4 tap on these drivers takes over the whole range, in one PUT (above) |
| PB1, PB6 (the capture wins) | L6, L9 and how Control4's own dimmers behave: a dimmer ends in the state of the last command it was given | **not met, by the owner's decision** (departure below): after the sync the lamp is in its state from before the sync, not in the state of a command given during it |
| PB11 (R8, the late window) | L9 and the same dimmer behaviour, for a command given as the sync ends | met: a Goodnight's off, or any command in the last `LATE_COMMAND_S` before the stop, is the lamp's state after the sync |
| PB12, PB6b | L87, FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md` | a command to a streaming lamp never looks delivered: it is refused, answered at once with the known state, and Last Action says why (D21 as before #602); R8's note to the bridge never reaches Hue and changes nothing the device shows |
| PB5 (As Hue decides) | L87 | refused as under Put the lights back; nothing is sent after the sync, so nothing looks kept |
| PB3, PB6b | L68, D3 | the device keeps the state Hue reported from before the sync, so the put-back's echo usually changes nothing and fires no event; a late command's state fires its events when the put-back's echo comes, as CHANGED (D3) |
| PB3, PB6b | L9, L53 | after the sync the lamp matches its device (its capture, or its late command); while held, the device and its LEDs show the state the lamp returns to (D21 as before #602) |
| PB3 (never-streamed lamp) | L9, L53 | a command such a lamp obeyed stands, so it keeps matching its device |
| PB13 | Control4's own lighting never repeats a command over a newer one | a word given after the sync (a person, the Hue app, a motion sensor) is not overwritten by a put-back |
| PB3b | Control4's own lighting never flickers its state (resync design section 14) | the 12 s wait spans another app's resync pauses |
| The cure's stop of a few seconds (7.4, 7.6) | D21; the keep of #586 (resync design 7.5); Control4's own lighting never flickers its state (resync design section 14) | the area is kept, so no put-back runs; a Control4 command in those seconds is refused as during any sync (PB12); the lamp holds its last streamed frame, the dark sync's dim white, until the stream returns (AF10): it never flashes to its state from before the sync; AM10 saw it flicker on the house as the box's stream stopped and started (2026-12-05), which is the box's stream, not a Control4 command, and which the sequence's re-seat first spares two stuck starts in three; its device keeps `Syncing with the TV (<box name>)`; within D21. A cure whose sync does not come back ends as a resync the guard could not heal (7.6): the put-back then runs as after any stop |
| The re-seat's away step (the sequence's first step, 1 s) | D21: while a lamp streams it follows the TV, and Control4's commands to it are refused | the lamp shows what the box streams from the away input (dim white, 7.1), as dark as before; a re-seat ends no stream (7.1), so nothing is put back early; within D21 |
| The box's Ready, events and commands (Get Ready; Fix Sync Picture, 7.7) | LV2 not involved; UI Button icons (UIB `106_ui_button_protocol_notifications/_1-ICONCHANGED.md`) unchanged | no capabilities change |
| The cure hidden from `POWER`, the sync, `SYNC_READY` and events 1 to 3, 9, 10, 13, 14, 16 and 17 (a cure that brings the sync back); the re-seat hidden from `HDMI_INPUT` and event 6 | `edge-cases-syncbox.md` rule 7, "report what is known" | a narrow exception: the driver's own bounded transient of seconds, always in the log and in Last Action; the Status row says the box is being woken again (6.4) |

**Departures**, written under D21 by the coordinator. All but the first are
forced by Hue; the first is the owner's own exception (as D20 is, in the
checklist's departures table):

- **PB1, PB6 (what was asked during the sync is not applied):** a command
  given during the film, from Control4 or from Hue, does not decide the
  lamp's state after it, where a Control4 dimmer ends in its last command
  (L6, L9 for that case). Hue would allow keeping it (the bridge's view
  holds it, AF10; the build of 2026-12-04 did); the owner chose a coherent
  end of the film over it on 2026-12-05 (2.1). R8 keeps the one case where
  the command is the person's word at the end (PB11).
- **PB12, PB6b (a command refused while the lamp streams):** as D21 before
  #602: Hue gives Control4 no way to change a streamed lamp before the
  stream ends (AF10), and with the capture winning a kept command would be
  applied nowhere, so it is refused and said.
- **PB6b (a Hue-side change shown during the sync):** only if AM26 shows
  that Hue reports a streaming lamp's view change: the device shows the
  change until the put-back's echo returns it (L9, L53, L68 for that time),
  until the coordinator holds the capture over the view (PB6b).
- **PB3 (the fade's events):** Hue reports where a light is, never where it
  is going (D3); where the device's state changes at the put-back (a late
  command, a Hue-side change it showed), the proxy hears CHANGED when the
  echo comes, with no CHANGING for the fade.
- **PB5 (As Hue decides):** the lamp keeps the TV's last colours and its
  device shows the bridge's view until the next command; L6, L9 and L53 are
  not met for that time. Hue reports nothing about what a stream leaves on
  the lamp (AF10).
- **PB4 (no capture):** the lamp keeps the TV's last frame until a command;
  nothing better is known.
- **PB10 (a reload mid-sync):** the capture is the view at first sight,
  which carries any change made during the sync before the reload; a reload
  in the keep window or the wait leaves the lamp in the TV's last frame
  until a command.
- **PB14, N2 (a scene and the put-back):** a scene recalled during the film
  is undone on the lamps that synced and kept on the others, so a room can
  end half in it; a dynamic or smart scene that ran before the film comes
  back as its colours, not moving. Hue reports no per-lamp motion for a
  scene; #613 recalls the scene itself.
- **PB3 (a gradient or an effect, N2):** until agent F's fields are checked
  against the house strip (AM26's GET), a gradient lamp may come back in one
  colour and an effect may stop.
- **PB3 (the off fallback):** only if AM14 shows the bridge drops both the
  faded off and a bare off equal to its view, an off capture goes as a
  step-away on and the faded off 100 ms later, a brief turn-on BP advises
  against; nothing else reaches a lamp still showing the TV's last frame.
- **PB11 (the window's edges):** a command given more than
  `LATE_COMMAND_S` before the sync ends is not applied though the person
  may have meant it for after the film, and a hold given as the sync ends
  is not carried (L42's hold has no known end).
- **PB3b (an unbound stream):** for up to 12 s after another app's stream
  ends the lamp keeps the TV's last colour.

Withdrawn with the last word (2026-12-05): the departures for PB12's holds
and ramps on a held lamp, for PB12-F, and for PB1 and PB6b without the event
(N1). PB2 (c), first sight, is a departure again (PB10).

The coordinator replaces the dated "Current (#602, 2026-12-04)" note under
D21, and its pointers on L6, L9, L53, L68 and L87, in
`c4-lighting-guidelines.md` with one of 2026-12-05, in this sense: Hue
reports nothing when a stream ends and a lamp keeps the TV's last frame
until a command reaches it (AF10); the bridge always sends every streamed
lamp its state from before the sync, in one PUT that fades over 3 s,
whatever was asked during the sync, from Control4 or Hue; a Control4
command to a streaming lamp, or to a zone light whose lamps all stream, is
refused under both After A Sync Ends values and answered with the known
state, as D21 says; a command given in the last 10 s before the sync ends,
or after, is the lamp's state after it (R8); As Hue decides sends nothing
afterwards and leaves the TV's last colours. D21's sentences "the bridge
puts each streamed lamp back to its state from before it" and "commands
that came during the stream are not applied" are true again, with "always"
and the fade added and R8 as the one exception; its "Superseded 2026-12-04"
marker becomes "Amended 2026-12-05". The owner's exception (the first
departure above) is written there as D20's is. No row changes status.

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
| A Composer action reaches `ExecuteCommand` as `LUA_ACTION`, its `<command>` in the `ACTION` parameter (Fix Sync Picture, 7.7) | FUND `12.3_custom_select_implementation/_1-Overview.md` | verified |
| An action's `<sort_order>` only orders Composer's Actions list: zero or more, all actions or none, no two alike (Fix Sync Picture at 3, the others after it moved down one) | FUND `15_composerpro_interface_into_the_sdk/_6-ACTIONS.md` | verified |
| A programming command reaches `ExecuteCommand` under its `<name>`, its parameters by `<param>` name; `<sort_order>` zero-based (Fix Sync Picture, the fifteenth, 14) | FUND `9_commands/_1-COMMANDS.md` | verified |
| A command may be added in an update, never removed or renumbered (Fix Sync Picture appended) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md` | verified |
| An action and a programming command with one name reach one handler of the driver's | `common/dispatch.lua` unwraps `LUA_ACTION` to its `ACTION`; nothing in the SDK forbids an action's `<command>` naming a command | [code]; the SDK is silent (a negative) |
| The action Fix Sync Picture and the command appear after "Add or Update Driver" without a controller reboot | neither is `<capabilities>` | [assumed; AM18] |

No DriverWorks call is used beyond these and those the driver already makes
(`C4:PersistGetValue`, `C4:SendToDevice` for the bridge link, the proxy
notifications of stage 3, and `OnDriverRemovedFromProject`, which the box
driver already defines for the bridge's goodbye [code:
`hue_syncbox/driver.lua:3471-3477`]).

## 14. Measurements

Each takes about a minute or less; each restores the box afterwards (the
box ends awake on its wired input with a picture, by the cure's sleep and
wake there when it has none, AF20, never asleep on another input; and every
`behavior` key it wrote back at the value it read first, so that the
driver's first reads record the box's own values, 4.9). "VM probe"
is a VM script or `tools/fakebox/conformance.py` under a registration the
coordinator holds (as on 2026-12-03), never a shipped driver feature;
"owner" is the owner's hands or eyes, one step at a time; "Composer" is the
Windows Composer session (`composer-remote.md`).

**Measured, 2026-12-04** (01:25 to 01:42, VM probe on the house box, the
receiver playing; the #602 comment "Box measurements, 2026-12-04"; the raw
logs stay on the VM). They leave the open lists below:

| # | What | Result | Settled |
|---|---|---|---|
| AM1 | Read the house box's `behavior` and `device` blocks | AF15 | AF14 (`soloMode` 1: the second output); gate 5's idle value `none` (4.5); on the house the first settings write turns off `linkAutoSync` and `cecInputSwitch` on input 1, and its Last Action (4.10); the interim setting does not let the box sleep by its own timers (2.4) |
| AM2 | Power save on input 1, receiver playing: `{"hdmiActive": true}` alone; reads; then the start | AF16: passthrough at once on input 1, specs 5.4 s, `linked` 8.6 s, the box synced by itself (AM22); the start's first read 1.7 s later shows the picture | SB34 on hardware (4.3, AR2); the rest-awake flow: a wake on the input the box slept on gives the picture |
| AM3 | Power save on input 2: `{"hdmiSource": "input1"}` alone; reads; the wake; the start | AF17: the selection taken, the box still asleep reading input 1; **no picture** in 15 s | SB39's unverified half; **SR1 withdrawn**; the seat record ignores a selection made while asleep (5.3) |
| AM4 | Power save on input 2: the wake; 4 s; input 3; 4 s; input 1; the start | **no picture** in 15 s | **H-a refuted** (U1); **SR2 withdrawn** |
| AM5 | Power save on input 2: one PUT wake, input 1 and start; at once away 3 s and back | **no picture** in 20 s, nor after a second re-seat | SR0's re-seat at once withdrawn; **H-b refuted** (with the failed re-seat after AM4) |
| AM20 | On a stuck box, away 0 s and 1 s by the script (1 s and 2 s by its log) | picture after 5.7 s and 5.8 s | `RESEAT_AWAY_MS` 1 s for the alternative (7.4) |
| AM22, first half | `linkAutoSync` 1 on input 1, power save, the wake alone: does it auto-sync? | yes: video, 13.0 s after the wake, 4.4 s after `linked` (AF16) | SB73 at a wake; 8.4's backstop is needed while the setting is on; the second half is AM31 |
| AM23, and four more | On a box stuck with no picture on input 1 for 10 to 12 s: power save, 3 to 4 s, the wake alone, 2 to 3 s, the start | **picture 2.4 s after the start, 5 of 5** (AF20) | the cure is the remedy (section 7), put to the owner as R7; the reason AQ2 asked for (3.4, 15); SR0's at-risk bound of 10 s (5.3) |
| LM1 (#603) | Mode objects for modes the box is not in; the one levels PUT | both taken (AF21) | the #603 contract (SB47) |

The re-seats that ran between these runs (AF19) bring the re-seat's record
to 8 of 12.

**Measured, 2026-12-05** (the house box on the receiver's second output,
during play; VM probe and the owner's eyes on the TV; posted on #606):

| # | What | Result | Settled |
|---|---|---|---|
| AM10 | During play on the house (second output): one cure (power save about 4 s, the wake, the start), then the input re-seat (input 2 for 3 s, then input 1), twice | **the cure is visible**: the picture and the sync came back about 3 s after the start, but meanwhile the TV showed the receiver's own "no signal" screen and the lamp flickered (U2's re-handshake of the receiver's main output, seen); **the re-seat is invisible**: the video stayed smooth, both times. The week's tally on stuck boxes: the re-seat 8 of 12 (AF19), the cure 11 of 11 (AF20 and this run) | R7 decided by the owner as AD13: the sequence, the re-seat first (section 7); the cure stays automatic on a second output though visible, as the sequence's escalation |

**Before the code that depends on them** (AM30 and AM6 choose SR3 and
SR4 of 5.3; AM32 checks the cure under the driver's own settings; AM24 and
AM25 the settings write of 4.9; AM14 the put-back's faded body of section
10 and AM26 what Hue does with a change to a streaming lamp, both
rewritten 2026-12-05; AM10 ran on 2026-12-05, above):

| # | What | Who | Time | Decides |
|---|---|---|---|---|
| AM24 | The box-wide keys, one at a time: `PUT /behavior` with the key at 0 (or, already 0, at 1 and then 0), read it back once a second for 5 s (mode, input, `syncActive` unchanged?), then its first value, read back; `inactivePowersave` also at 10000 (SB61's range) | VM probe | 4 x 15 s | that the four box-wide writes land and read back (SB60, SB61, SB62 on hardware); that a settings write changes nothing at once (SB63's first half) |
| AM25 | The per-input keys: `{"input1": {"linkAutoSync": 0}}` alone, read back: did `input1`'s `cecInputSwitch` and `hpdInputPortSwitch` keep their values? The same for each key on `input2`; then the first values back | VM probe | 45 s | whether a partial input object is merged (4.9's assumed shape); if not, the write sends each input's whole object, as read |
| AM32 | With `linkAutoSync` 0 on input 1 (AM25's write, the probe's own): a box stuck with no picture on input 1 (the one-PUT start after a sleep on input 2), then the cure (7.4) with a read that shows it asleep before the wake; picture? Twice; a third time with the box stuck by AF17's route (input 1 selected while asleep on input 2, the wake, the start); then the first values back | VM probe | 3 x 50 s | that the cure holds under the driver's own settings: all ten good wakes of AF20 ran with input 1's `linkAutoSync` 1 [assumed: it plays no part in the link]; the wake after a read rather than after a fixed 3 s (7.4 step 6); the cure on the AF17 route, which no run has tried (5.2) |
| AM30 | Receiver playing: power save on input 2; the wake alone; `{"hdmiSource": "input1"}`; a read that shows it; then at once the cure's sleep, 3 s, the wake, the start; picture within 15 s? Twice | VM probe | 2 x 50 s | SR3 (5.3): whether a box only a read on B before the sleep wakes with the picture, as AF20's boxes, 10 s or more on B, did; and so whether SR0's at-risk bound (10 s, 6.2) may be shortened |
| AM6 | Room off (receiver off): power save on input 2; the wake; input 1 with no signal; then (a) nothing more, (b) the cure's sleep and wake on input 1 with no start (SR4), (c) the one-PUT start into input 1 at Room On and the cure 10 s after it, while the receiver boots (SR0); then Room On (for a and b); picture without a remedy? | VM probe and owner (the room) | 3 x 60 s | SR4; whether a box that woke on B links a signal that comes later (it did once, 1.2's 22:14:04, with the wake during the receiver's boot, a box that had slept after a picture); SR0's cure during the receiver's boot; whether the dealer gate pays (5.4) |
| AM14 | Rewritten 2026-12-05: the put-back now always sends the capture with a fade. After A Sync Ends set to As Hue decides for the run (so no build sends a put-back), a sync running on the house area, the recorder on; each run stops the sync from Control4 (Room Off) and waits for the lamp's normal report. (1) **On capture:** the strip on before the sync, then one PUT of its exact REST view with `dynamics.duration` 3000 (the gradient's points and effect as its view holds them); (2) **off capture:** the strip off before the sync (a VM PUT off before the start), then the faded bare off; (3) after (2), a bare `on` from the VM: which colour does the strip come on in (the TV's last frame or its colour from before)? Each time: does the strip leave the TV's last frame, does it fade over about 3 s (owner's eyes), does its gradient come back, and did an `update` event follow? If (1) or (2) leaves the TV's last frame, PB3's fallbacks in order, each once | VM probe on the bridge (the recorder's key) and owner's eyes | 3 x 30 s | PB3's faded body, or its fallback, for every put-back (the body always equals the view when nothing changed it), the on body and the off body apart; whether a gradient fades with it; `PUT_BACK_FADE_MS` as the owner sees it; (3) whether an off capture should carry its colour (a finding for #613, not a change here): **before PB3's body is coded** |
| AM26 | Rewritten 2026-12-05: no command goes to a streaming lamp now, so (a), (e) and (f) of 2026-12-04 (a light PUT, a relative dim and a timed PUT to a streaming lamp) go. After A Sync Ends set to As Hue decides for the run, a gradient scene set on the strip, then a sync running on the house area, the recorder on: (b) one `grouped_light` PUT to its room (a zone light with only some lamps streaming sends one, PB12), (c) one scene recall that includes it, (d) the Hue app's scene recall (owner): after each, does the lamp keep following the TV (owner's eyes), what does its REST view read, and **did an `update` event for the lamp follow** in the recorder? Then a GET of the strip (its gradient points and effect as the bridge gives them, for agent F). Then After A Sync Ends back as it was | VM probe on the bridge with the recorder, owner's eyes | 3 x 15 s | PB6's "alike" for a group command and a recall (if one ends the lamp's stream instead, the lamp leaves the sync and PB13 lets it keep the change); PB6b's follow-up (an event: the capture over the view in `HUE_STATE`); the gradient fields (PB3, N2); **before PB3's gradient body and PB6b are final** (the build does not wait, 17.2) |

**During the build** (they tune constants and settle assumptions):

| # | What | Who | Time | Decides |
|---|---|---|---|---|
| AM7 | The box resting awake in passthrough on input 1, having woken there, receiver off, then Room On: time from the room's change (driver log) to specs and to `linked`; does auto-sync start before Follow Room's PUT, and in which mode? | owner and VM probe | 60 s | `NO_PICTURE_MS`; the main rest-awake case, never measured; whether 8.4's stop is needed (with AM31) |
| AM8 | `inactivePowersave` 1, the box in passthrough on the second output: once with the receiver off, once with input 1 linked; does it sleep at about 60 s? Restore | VM probe (and owner for the receiver) | 2 x 70 s | SB77 and SB129; what a drifted idle timer costs on this wiring before the next read turns it off (AC65); optional now that the driver keeps it at 0 |
| AM9 | Room off, box in power save, on the second output: the wake alone; do the receiver or the TV wake or change input? | VM probe and owner's eyes | 30 s | whether R5 must extend to a second output: if the receiver wakes, a wake at rest there is held as in the display wirings, with the box's selected input going `linked` after the wake as the evidence in place of its output (today the sink watch applies only in the display wirings, 4.6) |
| AM11 | A short press of the box's button while it is in power save: does it wake, and on which input? | owner | 15 s | AC75 (a press at rest) and the seat record (5.3) |
| AM12 | In the Hue app: the box's power off, then separately its sync toggle off, then its sync toggle on; mode, `hdmiActive` and every registration's `lastUsed` before and after | owner and VM probe | 3 x 30 s | `outside` attribution and the two-registrations Attention (4.4); the "started by another app" text of 8.4 (R3); resync Q6 and Q11 |
| AM13 | `PUT /behavior` with the box-wide keys at 0 (the probe's own write); the Hue app's restart of the box: the silence, then mode, input and `behavior`: did the 0 values persist? Then every key back at its first value | owner and VM probe | 60 s | AC9, SB120; how often AC65's re-assertion should be needed |
| AM15 | Read the area's "light state after streaming" (`behavior_instance`, its `end_state`) | VM probe on the bridge, read only (the coordinator's script) | instant | PB5's help text; PB13's end-state clause |
| AM16 | One PUT from the VM with the recorder on the same clock: time to its echo; once more as a `grouped_light` PUT to the strip's room | VM probe on the bridge | 2 x 30 s | `PUT_SETTLE_S`: PB2 (b)'s unechoed PUT at a capture and PB13's late echo of a group command (2026-12-05) |
| AM17 | A sync running; Room Off and the room's lights off within 1 s (a Goodnight button); once more with a Hue Scene recall in place of the off; once more with the lights' off 15 s before Room Off (rewritten 2026-12-05) | owner (keypad) or Composer, with the recorder and the dev build's log | 3 x 30 s | PB11 (R8) and PB13: when the area's stop and the lamp's normal report come after the press, so `LATE_COMMAND_S` (10 s) covers a Goodnight with margin and no more; that the off fades the lamp out, the scene is recalled again after the stream, and the early off is dropped (the lamp fades back to its capture) |
| AM18 | After "Add or Update Driver": both rows gone, no restart asked, no Lua error; the Sync Box Settings list without the two input-switching choices; programming that names Power Save (its new description), Wake, Powered On and the Power Save event still resolves; the house programming on events 9 and 10 and on Power Save listed; the driver's log shows no `OnDriverRemovedFromProject` line for the update; whether Composer programming offers a delay | Composer | 5 x 1 min | 3.3, 3.4, 4.9, 5.4, section 13's rows |
| AM19 | The Composer log's box state line before 21:41:24 on 2026-12-03, if still there | Composer, read only | 1 min | U3 |
| AM21 | The receiver in standby, then a source put to sleep by its own remote while syncing: what the box's input reads | owner and VM probe | 2 x 30 s | 6.3's two assumed rows |
| AM31 | AM22's second half. With a source linked on input 1 and `linkAutoSync` 1: after the box auto-syncs at a wake (AF16), `{"syncActive": false}` (8.4's stop): passthrough, and does it start again on the same link? Then `linkAutoSync` 0 (AM25's write), power save, the same wake: no sync? Restore | VM probe | 60 s | AC55, AC76, SB73; whether 8.4's backstop is ever needed with the setting off; R3's "once per link" |
| AM27 | A scratch sync box device in Composer paired with the VM's fake box (`tools/fakebox`, never the house box), its fake settings turned off by the driver; then the device deleted, once at rest and once with a read in flight (the fake box holding a `GET` for 3 s): does the fake box log the `PUT /behavior` from `OnDriverRemovedFromProject`? | Composer and the VM's fake box | 3 x 1 min | AC67's and AC95's best effort; the manual's wording |
| AM28 | During a film on the house: one short press of the box's button (owner); the driver's Last Action and the box's log: time to the put-back, and to the picture on input 1 again | owner and the dev build's log | 30 s | 8.2's timing; that the put-back after a button press links at once (SB134) |
| AM29 | On a dev build, a sync running on the house: one Control4 command to the lamp (a level from its tile), then Room Off more than `LATE_COMMAND_S` later (rewritten 2026-12-05): does the lamp fade back to its state from before the sync, ignoring the command, and did its Hue Light device read `Not changed: the lamp follows the TV while it syncs (...)` and keep its state meanwhile? | owner's eyes and the dev build's log, with the recorder | 30 s | PB1, PB6b and PB12 end to end |

**Parked** (longer than a minute, or other hardware): whether the box
installs its auto-update while awake; whether an update resets `behavior`
(handled either way: AC66 writes it again); an in-line box (a tester's):
does a wake turn the TV on over CEC (R5), does the TV show anything from a
dark input, does the stuck input happen there and does the cure reach it,
what the re-seat and the cure's sleep and wake do to the TV (no signal for
a few seconds, a new handshake, a switch to another input or the TV's own
screen, or worse; since 2026-12-05 no cure watch looks for it, AD13), what
an input put-back looks like on the TV; HSB1 and other firmware (which keys each refuses, AC71);
whether a real Hue automation (a timer, a smart scene's own transition)
changes a streaming lamp's view as AM26's recalls do (since 2026-12-05 it
is overridden at the end either way, PB6; it decides only what the device
shows meanwhile, PB6b); whether the fault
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
  the box never rests asleep. The driver sends no power save to rest it;
  the Power Save command stays in `driver.xml` (it cannot be removed) and
  is refused; no property; a
  sleeping box is always woken, with the gates and back-off of 4.5 and 4.6
  (3.4, 4.4), R5's holds in the display wirings excepted. **Since
  2026-12-04:** the one candidate "reason that solves a problem", AF8's
  power save and wake on the wired input (n=1 then), held five times of
  five in AM23 and four more runs, and 10 of 10 with the ordinary wakes
  (AF20), where the re-seat gave the picture 8 times of 12 (AF19). The
  coordinator reads it as the reason AQ2 asked for and builds it as the
  remedy for a sync with no picture, a few seconds that end with the
  cure's own wake, never a resting state (R7, section 7); Power Save from
  programming stays refused and no sleep path exists. The owner decided
  R7 on 2026-12-05 (AD13, below): the cure stays, as the escalation of the
  re-seat.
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
  **Reversed 2026-12-05** (the owner, recorded on #606 as AQ4 reversed and
  on #613, verbatim as in 2.1): "The rule for retriggering a zone or room
  if someone changed those lights during the film: override their changes
  in deference to what the original state was. And in fact I'd like to do
  that for queued changes to the sync lights during an active sync. I think
  queueing them up doesn't make for a coherent user experience at the end
  of the film. You want the lights to come back up like they do at the
  movies. Or in the case of a bright room just fade away. That's a better
  outcome in nearly any scenario I can think of as opposed to going g to
  some color and level you may have set and aren't even thinking about any
  more." **Decided (AD9, rewritten):** the bridge sends every
  lamp that streamed its state from before the sync, captured while it
  still read normal (PB2), whatever was asked during the sync, in one PUT
  that fades over `PUT_BACK_FADE_MS` (3 s, 12); a Control4 command to a
  streaming lamp is refused as before #602 under both After A Sync Ends
  values (PB12); a Hue automation's change during the sync is overridden at
  the end (PB6). The one exception is a command given as the sync ends (R8,
  PB11), the coordinator's reading for his eye. What the first answer
  added is withdrawn: the put-back from the bridge's view, the sending of
  commands to a streaming lamp and their `Kept for after the sync` text,
  `stream_keeps`, `RESTORE_FETCH`, PB12-F and `KEEP_COMMANDS`, N1 and N3.
  The scene-aware restore his words also ask for is #613 (18). On
  hardware, AM14 now decides the faded body and its fallback, AM26 only
  what a group command or a recall does to a streaming lamp and the
  gradient's fields, AM17 the late window.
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
constraint**, carried by 4.8 (AD11). On 2026-12-05 (#606, #613): **AQ4
reversed**, above.

- **R7, decided 2026-12-05** (#606). Put to him on 2026-12-04: the cure
  sends power save for 3 to 5 s on a sync with no picture, automatic in
  every wiring on the no-picture verdict, with the cure watch in the
  display wirings and the re-seat one constant away. AM10 then showed, on
  the house, the cure visible (the receiver's "no signal" screen on the TV,
  a flickering lamp) and the re-seat invisible; the coordinator
  recommended the re-seat first and the cure only when it does not heal.
  **Answer:** "Lets take your reccomendation, yes the cure sequence,
  including escalting to the second cure if needed, should happen
  automatically, also there should be an action to do it in composer as a
  one off, as well as the ability to trigger the cure sequence manually in
  control4 programming." **Decided (AD13):** the sequence of section 7,
  automatic in every wiring on the verdict, a sequence counting as one try
  of the per-episode and per-hour bounds; the cure watch, the offered-only
  path of the cure in the display wirings, `seat.REMEDY` and the Sync Box
  Settings click `Wake the box again on HDMI n now` go; the Composer action
  and the programming command Fix Sync Picture (7.7) run the sequence once
  on a person's word, with no verdict needed, within the same gates, and
  count toward the hour's budget.

**Settled by measurement** (2026-12-04, section 14): U1's two rules (both
refuted), the recipes SR1 and SR2 (withdrawn), SR0's remedy (the cure)
and its at-risk bound (10 s on B, AF20's dwell), AF14's wiring, the house
box's own settings (AF15) and the idle value of gate 5.

**Still open** for the owner's look, and none of it blocks the build (each
is built as written in 2.2 unless he says otherwise; the coordinator posts
them to #606):

1. **R7: decided on 2026-12-05** (above), no longer open.
2. **R3**: a sync started from the Hue app while Control4's plan says off is
   stopped once per link; a second start on the same link stands (8.4).
3. **R4**: outside a session, the input is put back only on a receiver's
   second output with a room followed, to Control4's last selection since
   the last Room On or Off (8.2). He spoke only of an active session.
4. **R5**: in the display wirings a wake is held back where it could turn
   the TV or receiver on (the sink watch, the bypass hold, a `cec_usb`
   sleep, and a cure interrupted by Room Off or a source that skips the
   box), a narrow departure from "always woken" because such a wake
   creates the problem AQ2's answer warns against.
5. **R6**: a stop from the Hue app while Control4's plan says sync stands
   (resync rule 4); the driver undoes only what he decided.
6. **N1 to N7**: where an answer cannot be carried out exactly as said,
   the nearest behaviour (2.2): gradients, effects and a dynamic scene from
   before the sync (N2), auto-sync under W2 (N4), `Leave it` (N5), in line
   after a restart (N6), the baseline at driver start (N7); N1 and N3 were
   withdrawn on 2026-12-05 with the last word.
7. **R8** (new, 2026-12-05): a Control4 command given in the last
   `LATE_COMMAND_S` (10 s) before the sync ends, or after, is applied as
   the sync ends (a Goodnight button's off); every earlier one is not. The
   strict alternative, `LATE_COMMAND_S = 0`, would fade the room back up
   after a Goodnight press. Also for his eye: `PUT_BACK_FADE_MS`, 3 s, seen
   in AM14.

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
| **B** routing and the pre-flight | `src/hue_syncbox/syncbox/av.lua`, `follow.lua` (header included), `room.lua` and `periods.lua` (comments only); `tests/spec/syncbox_av_spec.lua`, `syncbox_follow_spec.lua`; also the session (the Listen session behind a receiver included, its start through `start_plan`, AC113), the put-back's target in a session and at rest, and the plan of 8.2 and 8.4 (`av:session()`, `follow:session()`, 16.2). **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.1): `periods.lua` is deleted whole by #603, so its comments go with it |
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
[`driver-locals-design.md`](driver-locals-design.md): the machines live in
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

New rules for [`syncbox-behaviour.md`](syncbox-behaviour.md) (agent G), each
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
  [`syncbox-levels-design.md`](syncbox-levels-design.md) 1.5): its revision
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

## 18. Out of scope

- **The freeze of #598's body** (19:23, 19:35 to 19:37; U4): #598 stays open
  for it, with its replay (the XBOX hop; the resync and the box's own
  restart) on one clock.
- **Holding the receiver, the TV or the room** for the box, in any form
  (5.1).
- **Programming events or a variable for "no picture"**: the texts cover
  it; added later if a dealer asks (additions are allowed). (The programming
  command to repair was out of scope until the owner asked for it on
  2026-12-05: Fix Sync Picture, 7.7, runs the whole sequence, never a power
  save on its own, so it is no sleep path, AQ2.)
- **A dealer property "When Sync Has No Picture"**: the cure selects no
  input and the re-seat only the box's own unconnected input, so the advice
  that driver-made selections of other devices be dealer-selectable does
  not apply; the owner decided the remedy (AD13), automatic everywhere.
- **A cure watch, or any "offered only" path, for the cure in the display
  wirings** (withdrawn 2026-12-05, AD13): what the cure does to a TV or a
  receiver there stays parked (section 14); the sequence's bounds limit it.
- **A Navigator "not ready" icon**: a capabilities change.
- **A sleep path of any kind** (a property, a honoured Power Save, a
  schedule): refused by the owner (AQ2) until a reason "that solves a
  problem rather than creates one" is found. The cure is not one: a few
  seconds on evidence, ended by its own wake (R7).
- **A dealer property for the input put-back or the settings**: the owner's
  "no questions" (AQ3) and "maintained throughout the lifespan" (AQ1).
- **`ledMode`**, `/ir`, `/presets`, the firmware actions, Bluetooth, the
  bridge link, the picture settings (4.9).
- **Persisting the bridge's captures and late commands** (PB10): since
  2026-12-05 a reload mid-sync falls back to the view at first sight (PB2
  (c), a departure), exact unless the view changed during the sync before
  the reload; persisting would improve only that rare case and the
  keep-window gap.
- **The scene-aware restore** (#613, the owner's 2026-12-05 words): after
  a sync, recalling the scene that was on before it (for a lamp, a room or a
  zone), overriding changes made during the film, off or warm white by the
  room's light (a local Hue motion sensor's light level, never the
  internet), fading up or away. It needs its own corner-case research and
  contract and builds on this one; #602 only fades each lamp back to its own
  state from before the sync (PB3), so a dynamic or smart scene comes back
  still (N2, PB14). Current (#613, 2026-12-05): no longer out of scope; built by
  [`syncbox-restore-design.md`](syncbox-restore-design.md) on the owner's answers
  A1 to A4: captured when the room powers on or a Navigator starts the sync,
  returned when the room powers off or a Navigator stops it (not at the
  stream's stop); bright from a Control4 wall sensor bound to the box, else
  the sun with 30 minutes of margin (the Hue motion sensors' light level is
  built but ships off); a Control4 Advanced Lighting scene activated once its
  probes pass; the session's capture persisted (DD12).
- **A CHANGING for the put-back's fade** on the lamp's device (PB3's
  departure): the device keeps its state through the sync, so the fade
  changes nothing it shows in the usual case.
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
#280, #514, #557, #586, #598, #602 (the measurements of 2026-12-04), #603,
#606 (the owner's answers).
