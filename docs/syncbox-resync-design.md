# 2.0 sync that survives an HDMI resync: the Resume Guard

The coordinator's contract for issue #586 (part of #514), written on
2026-12-03 against `main` at build 723 (beta 4), branch
`feature/resync-hold-586`, and revised the same day after two adversarial
reviews (correctness and attribution, feasibility and evidence). Every
finding of the reviews is resolved in the text below or answered in the
Review log (section 18). Status: **built on branch `feature/resync-hold-586` (PR #587), awaiting the owner's probe visits and the house test.** Every
builder works against this text; a change goes through the coordinator.

**Amended 2026-12-04 (#602).** The box now rests awake and its auto-sync
is kept off, a sync with no picture gets a short sleep and wake on the
wired input (the cure), and the owner reversed "never switch back"
([`syncbox-awake-design.md`](syncbox-awake-design.md), its 2.6 and section
9). The rows and rules that contract changes keep their text and carry a
dated note.

**Amended 2026-12-04 (#603).** The time-of-day periods are removed
([`syncbox-levels-design.md`](syncbox-levels-design.md) LD1 to LD3): no
period boundary, no `per.fill` and no hold remain, so what this contract
says of them (3.1's period boundary, 3.3's confirm row, 3.6, 6.2's
`rearmed` and `released`, 7.6, S13, K15, K20, K28, K44) is history, with a
dated note where it is written out. The session's levels are written once
per room session, after the first Control4 start lands, and never by a
resume (that contract's LC7).

It builds on the 2.0 design ([`hdmi-sync-design.md`](hdmi-sync-design.md) 5.2
to 5.8, O1 to O18), the contracts ([`hdmi-sync-contracts.md`](hdmi-sync-contracts.md)
C1 to C5), the stage contracts for routing and for programming
([`hdmi-sync-stage3-design.md`](hdmi-sync-stage3-design.md),
[`hdmi-sync-stage4-design.md`](hdmi-sync-stage4-design.md)), the lifecycle
cases ([`edge-cases-syncbox.md`](edge-cases-syncbox.md)) and the fakes'
rules ([`syncbox-behaviour.md`](syncbox-behaviour.md)). Three research
notes (what a real box does on a resync, what build 723 does today, the
lifecycle cases) and three strategy drafts were written on 2026-12-03 as
working notes of the session that cut this contract; what they settled is
in sections 2, 4, 9 and 13, and the coordinator archives the reports in
GitHub Discussions.

## 1. The problem, and what this delivers

The owner's report (2026-12-03, the bedroom's Hue Play HDMI Sync Box 8K,
in line): once sync runs, anything that blanks the picture and renegotiates
the HDMI link ends it: the box leaves sync, and Control4 still believes the
room is watching that source, so its intent and the box drift apart and the
viewer loses sync without asking. Which mode the box then reads is not
known yet (passthrough is the assumption, Q13). Named causes: SDR to HDR
or Dolby Vision, a frame-rate change (Dolby Vision 60 Hz to 24 Hz), the
Apple TV's screensaver after a few minutes of pause (the first thing
noticed), an input change on the AV receiver.

No public source documents this or shows sync surviving it; every
integration polls and none re-engages (the one maintainer who tried an
automatic restart found it hard to do and still allow a deliberate stop).
That last half is this design problem. What 2.0 gains:

1. **The Resume Guard** (`syncbox/guard.lua`). It keeps one in-memory
   intent, "Control4 wants sync on this source", set when a sync start
   Control4 sent has landed (or is seen to have, 3.1) or adopted when the
   box already shows the sync the plan wants (3.8), and cleared at once by
   every deliberate stop. When the box leaves sync by itself it classifies
   the stop from the box's own reads, holds quietly through an HDMI resync,
   and sends one idempotent start when the signal is stable and Control4's
   plan still says sync. A stop that leaves no sign of an HDMI change is
   released as a person's and offered back with one click: that is the
   shipped default. The guard never fights a deliberate stop, never takes
   another app's stream, never wakes the box on a read and never sends
   anything at start (section 3).
2. **Honest layers** (section 7). The rows, Status and the log show the box
   as it is. Control4's view (the variables, the events, the Hue Sync
   button's icon) holds "syncing" for up to `HOLD_MS` (20 seconds as
   shipped) of a resync, so a
   screensaver does not run "Sync Stopped" programming twice. A new
   variable, two new events and a row say what is going on; a stop that
   lasts is reported as one.
3. **A property**, "When Sync Ends By Itself", and one offered click,
   "Resume Sync Now" (section 8).
4. **A put-back and stream-label hold on the bridge** (section 7.5): while
   a box keeps its intent, the bridge does not put the lamps back to their
   pre-sync state after a short stop and the Hue Light devices keep reading
   "Syncing with the TV", so a resync neither flashes the room nor flips a
   light's state once per flap.
5. **A real-box probe** (section 13) with two owner visits and one button
   press, which fixes the constants and reports, per trigger, whether the
   box's own readings show the change.

No `<capabilities>` change, no proxy or connection change, no new command
or conditional.

## 2. Scores: three strategies judged

The three drafts:
- **A, the Keep**: a driver-held intent, set where every write passes, a
  ladder that classifies a stop from reads, a hold, a gated resume.
- **B, box-native first**: write the box's own `linkAutoSync` flag as the
  intent (a lease), report debounced, send a backstop start.
- **C, state honesty first**: the same idea as A with three layers kept
  apart (raw truth, Control4's view, an interruption layer), a more eager
  default and more surfaces.

Scores 1 (poor) to 5 (strong), on the six criteria of the request. The
weights are the coordinator's reading of the owner's two hard requirements,
keeping sync engaged and never fighting a stop (both doubled).

| Criterion | Weight | A | B | C | Why |
|---|---|---|---|---|---|
| Keeps sync engaged when intended | 2 | 4 | 3 | 5 | C resumes an unexplained stop once; A leaves it by default and misses a flap that falls between two reads. B is fastest only if the box re-fires auto-sync on a re-link, which no source shows, and then needs A's backstop anyway |
| Never fights a deliberate stop | 2 | 5 | 2 | 3 | A clears intent at enqueue and resumes only on evidence. C resumes one unseen outside stop (probation limits it to one). B's flag outlives the driver, has no memory of a stop, and a lost disarm lets the box sync against Room Off |
| State honesty in Control4 | 1 | 4 | 4 | 5 | C's three layers, coalesced Last Action and counters are the best statement of it; A has the held view and the variable but fewer words |
| Works in every wiring, any dealer | 1 | 4 | 3 | 4 | A and C ask the wiring for its plan per read. A and C gate on "input and output linked", which cannot hold on a receiver's second output where the box's output has nothing on it (B saw it); this contract fixes it (3.5). B's flag is doubtful there |
| Simplicity and testability | 1 | 3 | 2 | 3 | A and C are pure modules with a clock; both carry a ten-state machine or many surfaces (this contract needs four states and flags). B adds a second owner of a persistent box setting, writes `behavior` outside a click (contracts C2 allows it only on an offer) and couples failure |
| No CEC, no internet | 1 | 5 | 4 | 5 | A and C read link status and signal specs; B leans on an undocumented box feature and a setting that outlives the driver |
| **Weighted total (max 40)** | | **34** | **23** | **33** | |

**The spine is A.** A and C are one architecture (an intent kept in
Control4, a hold, a gated resume) and differ in policy and presentation.
C's presentation differences are layers that sit on A's machine at little
cost, while A's machine (enqueue-time clearing at the one write choke
point, the evidence ladder, the gates, the link-absence clock, the budget)
cannot be bolted onto C afterwards. B fails the owner's second requirement
and the project's rule that a persistent box setting is only changed by a
click.

**Grafted from C:** the presentation layers (the held view, the
interruption variable and events, coalesced Last Action, a counters row),
the probation of 60 seconds after a resume, the confirm step after a
resume, the wait for content the box cannot sync, deferring a period
boundary, and the bridge hint.
**Not grafted from C: its default policy.** C resumes an unexplained stop
once ("resume unless someone stopped it"). That is the choice that scores 3
on never fighting a stop, and the owner's second requirement is a hard
one, so the shipped default is A's: **resume only a stop with HDMI
evidence** (the selected input or the output stopped reading `linked`, the
parsed `contentSpecs` changed, or the bridge link was lost). A stop with no
such evidence is released as a person's (the box's button, the Hue Sync
app, a voice command, an IR code look the same from here) and offered back
with "Resume Sync Now"; it is never resumed by default. C's policy stays as
an opt-in value of the property (8). What the default costs, plainly: a
stop that leaves no sign (a screensaver that changes neither the link nor
the specs, if the probe finds one) is not resumed. Widening the default
needs an owner decision recorded in a `question` issue, taken with the
probe's per-trigger result (13.4) and the house counters (13.4) in front of
him; until then nothing here resumes without evidence.
**Grafted from B:** the output-port rule for a receiver's second output, the
probe's setting and restoring of `linkAutoSync` to learn whether a re-link
fires it, and adopting a box that heals by itself without a duplicate
start. **Kept from the lifecycle research:** the case ids R, D, S, M and
the ladder's order.
**Rejected:** writing `linkAutoSync` as a lease (B). Healing by the box
stays a possible later offer (17).
**New in this contract:** four states with flags instead of ten states; one
`keeping` field to the bridge that covers a stop before the hold starts (the
drafts' `holding` raced the bridge's 3-second restore); the resume write
has one fixed shape that needs no extra read; the mode follows what the box
showed and the plan is compared by source, not by mode; the take-over
exemption (3.6); the unsent-write hole (3.1); a Control4 start into its own
blackout waits for the link instead of being forgotten (3.1); the
self-measurement counters (13.4).

## 3. The guard

### 3.1 Intent: who sets it, who clears it

The intent is `{ origin, input, mode, key, since, landed_at }` in memory
only. It is never persisted and nothing is sent at start (edge cases C14,
W15).

- `origin`: `av` (Director's `SET_INPUT`, `ON`; behind a receiver also
  `av:room_changed` and an `OFF` while the room listens), `follow` (Follow
  Room's plan on a second output), `manual` (every `programming` start:
  Start Sync, Toggle, Apply Sync Settings, the Hue Sync button), `adopted`
  (3.8).
- `input` is the box's input when the intent was armed and never follows
  the box: a read that shows the box syncing on another input releases
  `input_changed` (S12), even if `key` is unchanged. `mode` follows the box
  while it syncs (an app's mode change is reported and never reverted,
  D2).
- `key` is the wiring's own name for the source being synced (3.5); the
  guard asks the wiring for it on every read.

**One choke point.** Every execution write reaches the box through
`tko.set` (`src/hue_syncbox/driver.lua`; `m.tq`, the wrapped queue that
`av`, `follow`, `programming`, `areas` and the driver's period boundary
use). One path does not: `tko.retry`, the take-over's second try, calls the
raw queue (`m.queue.set`). Its landing is delivered through `answer()` to the
callback `tko.set` captured as `original`, so the guard's landing hook is
put in `tko.set` as a wrapper of `cb or q.on_done` **before** `original` is
captured. Then `tko.busy` and `tko.retry` carry it, and a start that lands
through a take-over arms the intent like any other (a hook placed after the
capture would miss exactly the take-over's landing, and the next resync
would never be resumed).

The guard hooks `tko.set` twice:

- **At enqueue** (`g:written`), before the write is queued, the intent and
  any pending start are cleared by every write that opposes a start:
  `syncActive=false`, `mode=passthrough`, `mode=powersave`,
  `hdmiActive=false` (the writes `queue.lua`'s `opposes` sets against a
  start), and by every write that names `hdmiSource`. That covers Stop
  Sync, Toggle, Power Save, Apply Sync Settings with Start=Stop, the Hue
  Sync button, `av`'s OFF, leave and disconnect, follow's off and leave
  plans, and Select HDMI Input. A guard write can therefore never sit
  behind a stop, and the queue's latest-write-wins (`conflict`, `opposes`)
  also supersedes a guard write already queued. Writes of numbers only
  (intensity, brightness, background, `hueTarget`) touch nothing. A write
  that both names `hdmiSource` and starts sync (follow's `sync_fields`)
  clears first and then records its start. When `q:set` refuses a write
  (`false` returned), `tko.set` tells the guard so, and the record is
  dropped.
- **When a start lands** (`g:landed`), through the callback wrapper above,
  with `ok` and the queue's `why`.

**A start, pending and landed.** A write that starts sync (`syncActive=true`,
or a mode of video, game or music) first clears any intent (a new start
replaces it), then records a **pending start**: `{ origin, fields, key }`,
with `key` taken from `wanted()` at that moment (the writers set their
route or room state before they queue, so it names the new source). A
pending start ends one of these ways:

1. **Landed.** The queue's callback says ok, **or** a read shows the box
   syncing on the input and in the mode the write named (when it named
   them) while the pending start still exists. The second way is needed
   because the queue calls a write landed only when every field shows
   (`queue.lua` `landed`/`shows`): a period's intensity or brightness that
   the box rounds would leave the write retrying while the box already
   syncs, and the guard would stay IDLE. The intent is armed from that
   read: input and mode from the box, key from `wanted()` now, `landed_at`
   now.
2. **Not landed** (the queue's four tries, about 8 seconds, `queue.lua`
   `RETRY_MS`, `TRIES`) with no clearing write since. For an `av` or
   `follow` start the guard goes to SUSPENDED (3.3), with the clocks
   running: Control4 means sync, and the likeliest cause is the source's own
   blackout (an AVR input change, an Apple TV that needs about 10 seconds
   to wake): the start went into it. This is the owner's AVR-input case. A
   `manual` start is dropped, as today: a person asked now and reads "Not
   syncing". The SUSPENDED intent is built from the pending record: `origin`
   and `key` from it, `mode` = `fields.mode`, `input` = `fields.hdmiSource`
   when the write named one (follow), else the box's selected input when the
   write failed (in line the input write lands first and the key names it).
   Gate 4 compares the box's input with it; the guard never selects an input.
3. **Refused** (13 or 15), **superseded** or **cancelled** (a later write
   replaced it, a wiring change cleared the queue): the record is dropped;
   a later start has its own.
4. **Busy** (16): `tko.busy` takes over (O12) and the same callback hears
   the outcome later.

**The unsent-write hole.** A plan the box already shows is not sent
(`follow.differs`: a `{syncActive=false}` is skipped while the box reads
not syncing), so a stop plan during a hold may enqueue nothing and clear
nothing. Therefore the guard also asks the wiring's `wanted()` on every
read, not only at resume: a key that changed, or a plan that is off, releases
the intent at that read (3.5). A release never relies on a later write to
supersede a guard write still queued: every release, and every reset, also
cancels the guard's own queued write through its `cancel` dependency (only
writes tagged `{kind="guard"}`), so a resume retried by the queue cannot
land after the guard let the intent go (review, 2026-12-03). The opposite hole, a start plan skipped
because the box already shows it, is closed by adoption (3.8).

**Lint.** A spec fixes the one fact the attribution rests on: `m.queue`
appears in `driver.lua` only in `route.build` (where it is created and handed
to `tko.wrap`), `tko.retry`, the queue's clear (`route.set_wiring`,
`route.forget`) and the module-teardown list, and every module (`av`,
`follow`, `programming`, `areas`) and the driver's period boundary use
`m.tq`. The spec scans the source for it and also builds the driver with a
raw queue double and asserts that no module holds the double. (A rule of the
form "every `:set(` goes through `tko.set`" cannot be decided from the text:
`av.lua`'s `self.queue:set` is wrapped only because the driver passes
`m.tq`, and `tko.set` and `tko.retry` call the raw queue themselves.)

### 3.2 Telling a resync from a stop (reads only)

A stop is a read that shows `syncing` false after a read that showed it true
with the intent armed and no clearing write. The ladder runs on the first
such read and on each fast read after it; the first match wins. Before it,
on every read while armed, holding or suspended, the `wanted()` check of 3.5
and rung 2's input check run (a deliberate or Control4-side change needs no
stop to be seen).

| Rung | Evidence | Verdict |
|---|---|---|
| 0 | `mode` or `power` is power save | release `power`: never wake blind (S7) |
| 1 | `bridge.state` has read `busy` for `BUSY_RELEASE_MS` | release `other_app` (D3, M1). Before that, `busy` only closes gate 5 and the ladder goes on: a flap that came with `busy` is still classified by rungs 4 and 5, and a stop with no evidence stays a silent provisional hold while `busy` lasts (Q5: a stale slot after the box's own stop clears sooner) |
| 2 | the box's selected input is not the intent's | release `input_changed`: the box switched itself (I1, S12) |
| 3 | `bridge.state` is `unauthorized`, `uninitialized` or `invalidgroup` | release `bridge_lost`: Status as today (B18, E3) |
| 4 | the selected input does not read `linked`, or (wiring not `second_output`) the output does not, or `bridge.state` is `disconnected` or `connecting` (the box lost its stream; SB93 [assumed], S1) | **resync**: HOLDING |
| 5 | the parsed `contentSpecs` (size, whole hertz, SDR/HDR/Dolby Vision) differ from the last read taken while syncing | **resync**, even if the flap fell between two reads: HOLDING |
| 6 | (build step 2, only if the probe allows, 13.4) another registration's `lastUsed` changed since the previous read | release `person`: an app used the box (D1) |
| 7 | none of the above: linked, steady, specs the same | **unexplained**: the policy decides |

Rung 6 sits below 4 and 5 because an open Hue Sync app reads the box
constantly: its trace may only break a tie, never veto a resync.

**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) section 9, 7.6, 8.2):
- **Rung 0.** Inside the seat module's cure window (`seat_window()` of
  kind `cure`) the sleep and the stop are the driver's own: no `power`
  release, no classification, no event, no count; the stop is held
  silently, as a provisional hold is. Outside the window rung 0 stands.
- **Rung 2.** The `input_changed` release stands, and during a session the
  seat module then puts the input back (AQ3) and calls
  `guard:adopt("input_fix")`, or the route's own start brings the sync back
  when the move ended it; one Last Action line covers the pair. Inside a
  re-seat's window rung 2 accepts its away and back inputs.
- **Rung 4.** A missing link on the selected input is evidence only once a
  picture was seen under the intent (`picture_seen`), or while the sync is
  young (`LINK_GRACE_MS`, 20 s from the arming, a heal or a resume): a sync
  that never had a picture is a condition, not a change (AF12). The output
  and bridge clauses are unchanged.

**The bridge's `AREA` message is not evidence.** `syncboxes:on_stream`
(`hue_bridge/bridge/syncboxes.lua`) sets `streamer` to `this_box` when the
box's own area is the one that changed and `other` otherwise: it compares
area ids and says nothing about who streams. So the guard reads neither
another app nor a peer box from it, and does not use
`tko.peer_syncing()`, which is set only after this box's own refused
take-over. The message stays what it is today, a hint to read the box now
(V2). A peer box or another app on the area shows as `busy` on this box's
read (rung 1).

**The provisional hold.** A stop with no evidence on its first read is held
**provisionally** for one fast read (at least 1 second later). A provisional
hold is silent: the view holds "syncing" and the reads speed up, nothing
else changes (no variable, no event, no new row text, `keeping` stays 1),
so a person's stop never fires Sync Interrupted under the default policy
(7.2). If evidence appears (rungs 4 or
5) the verdict is resync and the hold is classified (3.3). If not, the
policy decides:

- **`Resume after an HDMI change only`** (the default): the stop is released
  `unexplained` with the Last Action line of 7.4 and "Resume Sync Now" is
  offered. Control4's view goes honest at that moment (Sync Stopped fires
  about a second late).
- **`Resume unless someone stopped it`** (opt-in): the stop is held as
  unexplained, classified, and resumed once (3.3); a second unexplained stop
  inside `probation_until` is released `probation`.

An unexplained stop inside `probation_until` is released `probation` under
either policy.

Four measures keep the unexplained class small:
- **Faster reads while armed** (3.3): 2 seconds while a sync is intended and
  shown, 1 second while holding. Home Assistant has polled a box at 2 s
  (docs/syncbox-api-research.md 2.12).
- **The spec comparison** catches a flap shorter than two reads.
- **The bridge hint.** When the box is bound to the bridge, its `AREA`
  message already triggers a read (`driver.lua`, the `area` branch calling
  `poller:soon("bridge hint")`); while hurried the hint's gap is 1 second,
  not 2.
- **Self-measurement** (13.4): the guard counts how every stop was
  classified, and the house's own numbers inform the owner's decision on
  the default.

### 3.3 The state machine

Four states; a few flags carry the rest.

| State | Meaning | Reads | Control4's view |
|---|---|---|---|
| IDLE | no intent | regular (5 s) | raw |
| ARMED | an intent, and the box shown syncing on its input | every `READ_ARMED_MS` | raw |
| HOLDING | a stop classified as a resync (or held provisionally, or unexplained under the opt-in policy) | every `READ_HOLD_MS` | held: `syncing` true, the intent's mode; once classified, `SYNC_INTERRUPTED` 1 and the rows of 7.3; while provisional, no new row text, `keeping` stays 1 (it stays 1 once classified too) |
| SUSPENDED | `HOLD_MS` passed and the box still does not sync, or an `av` or `follow` start did not land (3.1) | `READ_ARMED_MS` for 60 s, then regular | raw; `SYNC_INTERRUPTED` stays 1 if it was 1 and is 0 for a start that never landed; `keeping` 0 |

Flags: `provisional` (HOLDING until its second read), `confirming` (ARMED for
`CONFIRM_MS` after a resume or a self-heal), `probation_until`, `resuming`
(a guard write in the queue), `tries`, `episode_since`, `busy_since`,
`unknown_since`, and the rolling lists for the storm and the budget.

**Timers, not checks at a read.** `HOLD_MS`, `WAIT_MS`, `GIVE_UP_MS`,
`BUSY_RELEASE_MS` and `UNKNOWN_MS` are timers (the guard's `after`), because
no read may come (the box may be silent through a renegotiation). When one
fires the guard acts and `notify`s, and the driver does what a read would:
`programming:observe` with the new view, `prg.icons()`, the rows and Status.

| From | Event | To | What happens |
|---|---|---|---|
| IDLE | a start lands (or is seen to have, 3.1) | ARMED | intent set from the box's read and the wiring's key; `keeping` true to the bridge at once |
| IDLE | adoption (3.8) | ARMED | nothing is sent (S5) |
| IDLE | an `av` or `follow` start did not land (3.1) | SUSPENDED | the episode and `WAIT_MS` clocks start; Last Action is the queue's own "Not syncing" |
| ARMED | a stop with rung 4 or 5 evidence | HOLDING | classified: `SYNC_INTERRUPTED` 1, then Sync Interrupted fires (once per episode); reads speed up; `keeping` stays 1 |
| ARMED | a stop with no evidence on its first read, outside `probation_until` | HOLDING, `provisional` | silent (3.2): no new row text, `keeping` stays 1; the next fast read decides |
| HOLDING, `provisional` | the next fast read shows evidence | HOLDING | classified as above |
| HOLDING, `provisional` | no evidence and the box reads `busy` | HOLDING, `provisional` | the verdict waits, still silent, until `busy` ends (then the policy decides) or has lasted `BUSY_RELEASE_MS` (release `other_app`) |
| HOLDING, `provisional` | no evidence, policy `evidence` | IDLE | released `unexplained`; offered |
| HOLDING, `provisional` | no evidence, policy `unless_stopped` | HOLDING | classified (unexplained); resumed once |
| ARMED | a verdict of rung 0, 2, 3 or 6, a clearing write, a `wanted()` release, or a policy change to "Leave it" | IDLE | released with a reason (3.7) |
| ARMED | a stop inside `probation_until` with no evidence | IDLE | released `probation` (D9): a person; no third try, no provisional hold |
| HOLDING | the box shows syncing again (its own auto-sync, S11, or our resume) | ARMED | `confirming`; `probation_until` set at this read; the intent follows the box's mode and a different input releases; no start is sent if it is already back |
| HOLDING | the `HOLD_MS` timer | SUSPENDED | the view goes honest: Sync Stopped fires; variables and icon update; the guard keeps trying |
| HOLDING or SUSPENDED | every gate holds for the stable window | (same) | one guard write, a try (3.6) |
| HOLDING or SUSPENDED | a rung 0 to 3 or 6 verdict, a clearing write, a `wanted()` release, `busy` for `BUSY_RELEASE_MS` | IDLE | released |
| HOLDING or SUSPENDED | the `WAIT_MS` timer (link absence), the `GIVE_UP_MS` timer, the budget spent, or a refused start | IDLE | given up: Sync Resume Given Up fires (the event only while `SYNC_INTERRUPTED` was 1, 7.2), Last Action, Attention where 7.4 says |
| SUSPENDED | the box shows syncing again | ARMED | Sync Started fires (honest), `confirming`; Sync Resumed fires at the confirm only if `SYNC_INTERRUPTED` was 1 |
| ARMED, `confirming` | syncing on two reads at least 1 s apart, `CONFIRM_MS` after landing | ARMED | confirmed: `SYNC_INTERRUPTED` 0; Sync Resumed fires (if it was 1); the period boundary is applied (7.6) |
| ARMED, `confirming` | a stop **with evidence** (rung 4 or 5) inside `CONFIRM_MS` | HOLDING | a failed try (backoff step); not a storm; Sync Resumed does not fire |
| ARMED, `confirming` | a stop **with no evidence** inside `CONFIRM_MS` | IDLE | released `probation`: a person stopped it right after the resume (D9); no further try |

`probation_until` is set at the **landing read** of a resume or a heal, not
at the confirm, so the first `CONFIRM_MS` is protected as much as the 60
seconds after it. A resume whose start reverts within seconds with the link,
the specs and the bridge all steady (a box that cannot stream, HA-FORUM 95,
102) reads exactly like a person's stop and is released `probation`; that is
the price of never fighting a stop, and gate 10 keeps the guard from
starting content the box says it cannot sync.

A storm (3 evidenced resyncs in 60 seconds) doubles the stable window and
nothing else changes. The budget is the other limit: 6 tries in 10 minutes;
when it is spent the guard releases `budget`, Attention says so, and the
Resume Sync Now click is offered.

**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) section 9, 7.6):
- **The budget.** With the box's auto-sync kept off, the guard's own resume
  heals every resync, so a resume that is **confirmed** (held through
  `CONFIRM_MS`) is taken off the budget's list; one that does not land, or
  ends with evidence inside `CONFIRM_MS`, still counts. The storm rule is
  unchanged.
- **The cure's window.** While the seat module's cure runs, the HOLDING
  rows above do not apply to its stop: the guard holds silently (no Sync
  Interrupted, `SYNC_INTERRUPTED` unchanged, `keeping` true, the view held),
  resumes nothing and counts nothing for the storm or the budget, and the
  sync's return inside the window is an uncounted heal back to ARMED. A
  window that closes with no sync leaves no hold time: `HOLD_MS` is counted
  from the cure's sleep, the stop is classified with evidence `cure` (Sync
  Interrupted fires), one resume goes at once from the first read that
  shows the box awake, and the guard goes SUSPENDED with `keeping` false if
  it does not land.

**Bounded.** `GIVE_UP_MS` runs from the first stop of an episode (the entry
into HOLDING or SUSPENDED from ARMED or IDLE) and is reset only by a
**confirmed** resume or a release. A failed try inside `CONFIRM_MS` does
not reset it. At expiry the guard releases `wait` and Last Action names the
gate that blocked (7.4). `WAIT_MS` counts continuous link absence only; the
two clocks together bound every wait, with the link up or down.

A **self-heal** (the box syncs again by itself, S11) is adopted without a
write. If the healed mode is not the intent's, the intent follows the box
(D2); the guard never writes a corrective mode. A healed input that is not
the intent's releases `input_changed` first.

### 3.4 Timers and constants

All live in one table in `guard.lua`, overridable through `guard.new` for
specs. The probe may change them (13.4).

| Constant | Default | Why |
|---|---|---|
| `READ_ARMED_MS` | 2000 | a 2 to 8 s resync is seen as stop and relink, not an unexplained gap; 2 s is Home Assistant's former interval (api-research 2.12) and no floor is published (2.13); only while a sync is intended and shown. The probe watches the box's service time (13.0) |
| `READ_HOLD_MS` | 1000 | the poller's floor (`poller.AFTER_COMMAND_MS`); the driver's client sends one request at a time |
| `HOLD_MS` | 20000 | re-lock 1 to 10 s [assumed] plus the stable window plus a start; longer is an honest stop. Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) section 9): after a cure's window that closes with no sync, counted from the cure's sleep, not from the close |
| `STABLE_MS` | 3000 | at least two reads 1 s apart with every gate true and the parsed specs equal; a transient `linked` before HDCP finishes would start sync into a blank screen. The probe sets it from the shortest accepted start (13.4) |
| `STABLE_STORM_MS` | 6000 | during a storm |
| `CONFIRM_MS` | 3000 | a start accepted and then off again after a couple of seconds is reported by users (HA-FORUM 95, 102); two reads of syncing end it |
| `WAIT_MS` | 600000 | of continuous link absence only (the selected input, or the output where it counts, not `linked`; one read of `linked` for the stable window resets it). Beyond it a returning source is a new viewing. It is shorter than the box's own 20-minute idle power save (`inactivePowersave`, rung 0). Waiting with the link up is bounded by `GIVE_UP_MS`, not by this |
| `GIVE_UP_MS` | 1800000 | 30 minutes from the first stop of an episode (3.3): the bound on every wait whatever gate is closed |
| `BUSY_RELEASE_MS` | 12000 | `busy` is a gate, not a verdict; a stale stream slot after the box's own stop lasted about 10 s with third-party streamers [assumed, Q5], so `other_app` is released only after `busy` outlasts it |
| `UNKNOWN_MS` | 60000 | a `wanted()` that reads unknown (3.5) holds the intent this long |
| tries | 0, 5 s, 15 s, then every 30 s | each only when the gates pass, counted from the previous try's **callback** (landed, not landed or refused), never from the send; the queue's own resends (4 x 2 s) are inside one try |
| `TRANSIENT_16_MS` | 10000, twice | code 16 with the bridge `connected` or `streaming` and no `busy`: a stale stream slot [assumed]; a third 16 releases `backoff` |
| `PROBATION_MS` | 60000 | longer than any flap train (D9) |
| storm | 3 evidenced stops in 60 s | |
| budget | 6 tries in 600 s | Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) section 9): a confirmed resume is taken off the list; failed tries stay |
| `HURRY_MIN_MS` | 1000 | `poller:hurry` never reads faster |

### 3.5 The wirings' plans, and the gates

The guard asks the wiring through one function, `wanted()`, which is
**tri-state** plus a key. It returns `kind, key`:

| `kind` | Meaning |
|---|---|
| `"sync"`, with `key` | Control4's plan syncs this source |
| `"off"` | the room is off, or the plan is a stop (At Room Off, a source that leaves) |
| `"none"` | no plan: nothing routed, or the source is set to "Do not sync" |
| `"unknown"` | it cannot be told for the moment (the followed room's kind reads `unknown` after a listener hiccup, `room.lua`; no room state yet) |

The guard compares by source, never by mode. On every read (3.2):

| `wanted()` | Intent with a key | Intent armed with no plan (a manual start, key none) |
|---|---|---|
| `sync`, the same key | keep | release `route` (a plan has appeared: its own start replaces ours) |
| `sync`, another key | release `route` | release `route` |
| `off` | release `room_off` | release `room_off` |
| `none` | release `route` | keep |
| `unknown` | keep for `UNKNOWN_MS`, then release `route` | the same |

It never reads `a.route` or `room_state` itself. The driver passes
`wanted = function() ... end` that picks the wiring's module, and the wiring
as a function too.

| Wiring | `wanted()` | Link judged by | Notes |
|---|---|---|---|
| In line | `av:wanted()`: the input `route.video` or `route.audio` names, `sync` with key `input<n>` unless `_mode_for` says "Do not sync" (`none`); no route is `none` | input and output | a Director restart leaves no route: not adopted until the next Director command |
| Behind a receiver (`arcBypassMode`) | `av:wanted()`: the room's kind: `off` is `off`; `unknown` or no state is `unknown`; `listen` is `sync` with key `room:<source>:listen` when `av.LISTEN_BEHIND_RECEIVER` is `"sync"`, else `none`; `watch` is `sync` with key `room:<source>:watch` when the box is on the path (a route exists), else `none`; "Do not sync" is `none` | input 1 and output | a Control4 receiver change moves the room first, so the key changes and the guard releases (R4); a hand change leaves it (R5). Adopted when both are known (3.8) |
| Second output (`soloMode`) | `F:wanted()`: `plan_second_output` for the room's state: `off` for an off plan, `none` for a leave plan, `sync` with key `room:<source>:<kind>` for a sync plan, `unknown` for an unknown room; any other wiring is `none` | **the selected input only** | the box's output has nothing on it and may never read `linked` (design 5.8); the output is ignored here [assumed, Q9]. Adopted when both are known (3.8) |

A manual start (Start Sync, the Hue Sync button) keeps its own mode. If the
plan said `none` when it was armed (no route, or the source's property says
"Do not sync"), its key stays none and the table above releases it only when
a plan appears or the room goes off.

**Gates**: all must hold on every read of the stable window and again at
the moment of the write. A failed gate closes the window, and the reason
is logged at debug (and is the "blocking gate" of Status and Last Action).
A field the box's level does not report (nil: an older level, K27) passes;
a value the box reports as "no signal" does not.

1. The guard is HOLDING or SUSPENDED; the policy is not "Leave it".
2. The box is online and trusted, `power` is on. The guard never wakes the
   box **on a read**: SB31 and SB32 wake a box from power save, so the one
   residue is a TV-off power save that arrives between the last read (at most
   `READ_HOLD_MS` old) and the PUT.
3. The selected input reads `linked`, and the output where it counts; the
   parsed specs, where the box reports them, are not "no signal" (`""` or
   `0 x 0 @ 0`) and are equal on every read of the window (specs absent on
   every read count as equal).
4. The box's input is the intent's.
5. `bridge.state` is `connected` or `streaming` (SB91; a stale `streaming`
   read must not block every resume), or not reported. Never `busy`,
   `disconnected`, `connecting`, `unauthorized`, `uninitialized` or
   `invalidgroup`.
6. No other streamer: `bridge.state` is not `busy` (the same read as gate 5:
   a peer box or another app on the area shows as `busy`); no take-over in
   progress (`tko`'s `st.take`: `tko.set` cancels a take-over that is not yet
   retrying for any newer write, so a guard write must wait).
7. The queue's `target()` holds no pending stop or opposing write.
8. `wanted()` equals the intent (the table above), asked again at the moment
   of the write. `unknown` keeps the intent for `UNKNOWN_MS` but never
   writes: the resume waits until `wanted()` reads the intent's key again
   (review, 2026-12-03).
9. No guard write is pending (`resuming`; identical writes do not conflict in
   the queue, so duplicates would queue up), and the try and budget clocks
   allow it.
10. Video or game: `videoSyncSupported` is not false; music:
    `audioSyncSupported` is not false. Content the box cannot sync (Dolby
    Vision on the 4K box, check COMPAT) waits and never hammers; at the
    give-up Last Action says why.

**Status words by blocking gate** (7.3): gate 3 link absent: `Waiting for the
signal on HDMI 1`; gate 3 specs still moving: `Waiting for the picture to
settle on HDMI 1`; gate 5: `Waiting for the Hue Bridge`; gate 6: `Another app
is syncing to <area>; waiting`; gate 10: `Waiting for a signal the box can
sync (HDMI 1)`.

### 3.6 The resume write

One shape: `{ mode = intent.mode, syncActive = true }` through `tko.set`
with tag `{ kind = "guard" }`. It carries no intensity or brightness (the
box keeps its own per mode: SB44 and SB47 give the per-mode fields, and
that they survive a resync is unread [assumed], so a hand-set value survives
only if the box keeps it), no `hdmiActive` and no `hdmiSource` (gates 2 and
4). It is idempotent (SB57 [assumed]): a start while syncing changes
nothing, so a box that heals first is harmless. No read of `lastSyncMode` is
needed.

- **Take-over exemption.** `tko.set` turns a code-16 refusal of any start
  into a take-over of another app's stream (`tko.busy`, O12 is for a start
  asked now). A write tagged `kind="guard"` is exempt: a refusal reaches the
  guard, which treats it as in section 10 and never sends `STOP_AREA`.
- **Period fields.** `per.fill` fills follow-owned starts only
  (`follow.owns` accepts string tags; a guard tag is a table); the contract
  adds a spec for it. **Superseded 2026-12-04** (#603,
  [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.1, 3.5): `per.fill`
  is gone with the periods. The resume still carries no intensity or
  brightness, and a resume never writes the session's levels again (LC7):
  the house box kept each mode's intensity across its own restart of a
  sync after a resync (LF8, house #598), and across the guard's resume it
  is [assumed] until that contract's LM3.
- **Attribution.** `written` and `landed` ignore guard-tagged writes: a
  guard write neither clears nor arms; the read that shows syncing moves
  the guard to ARMED.
- **Click.** "Resume Sync Now" does not use this write: it calls the
  wiring's own start (`av:resume_now()`, `F:resume_now()`), an ordinary start
  that may take over, and arms on landing (3.1).

### 3.7 Release reasons

Every release names its reason in the log, and Last Action says it once
(7.4): the reasons of 7.4's table write its line, and `stop`, `route`,
`room_off`, `power`, `input_changed`, `bridge_lost`, `offline`, `unpaired`,
`refused`, `wiring` and `policy_off` write one line from the cause's own
text.

`stop` (a Control4 stop), `power`, `route` (key changed, no plan, an input
named by a write, or `unknown` for `UNKNOWN_MS`), `room_off`, `other_app`,
`input_changed`, `bridge_lost`, `person`, `unexplained` (the default
policy), `probation`, `budget`, `wait` (`WAIT_MS` or `GIVE_UP_MS`, the
blocking gate named), `backoff` (refused code 13 or 15, or code 16 on a
connected bridge three times), `offline` (the box unreachable past the
five-minute rule), `unpaired` (Forget Pairing, unpair), `refused` (the box
refuses the token, 401 or 403: SB87, the poller's refusal), `wiring` (the
box's wiring changed), `policy_off`.

Forget Pairing, an unbind, `OnDriverDestroyed`, the five-minute offline
rule, a refused token (`poll.on_refused`) and a wiring change
(`route.set_wiring`) call `guard:reset(why)`.

### 3.8 Adoption

Adoption sets an intent without a write of ours, for a sync the plan
already wants. The rules:

1. **When.** Only when both are known: the box's read shows syncing (its
   input and mode) **and** `wanted()` returns `sync` with a key for the
   wirings that have a plan after a restart (behind a receiver and second
   output). The first such read after a driver start, an Update Driver or a
   wiring change adopts. In line nothing is adopted after a Director
   restart (there is no route until Director's next command): the Sync
   Interruptions row says `Not kept: Control4 has not started this sync`
   (7.3).
2. **A skipped start.** When `F:act` skips a start plan because the box
   already shows it (`follow.differs`), it calls `guard:adopt("follow")`, so
   a sync the Hue app or `linkAutoSync` started on the plan's source is kept
   from then on (S17). Behind a receiver `av` queues its start regardless,
   and the landing arms it (3.1).
3. **A heal.** A HOLDING guard whose box syncs again by itself is adopted
   (S11) without a start, as `confirming`.
4. **Never.** A sync in a room that is off, on a source the plan does not
   name, while `bridge.state` is `busy`, or when the policy is "Leave it".
5. An adopted sync is the plan's own, so a stop with no evidence that follows
   is released like any other (3.2); adopting a sync the Hue app started
   adds no resume for a later person's stop under the default policy, and
   under the opt-in policy it earns the usual single resume.

## 4. Rules behind every row

These extend the eight rules of [`edge-cases-syncbox.md`](edge-cases-syncbox.md).

1. **Control4 holds the intent; the box has none.** Memory only.
2. **The guard restores Control4's own intent; it never overrules an
   outside choice.** This is the one exception to rule 4 of
   `edge-cases-syncbox.md` and to design 5.2 ("never corrected by itself"),
   and to the header of `follow.lua` ("acts on nothing the box does by
   itself", W13, W14). It is limited to resuming a sync Control4 started,
   after evidence of an HDMI change, under a plan that still says sync. The
   coordinator adds that sentence to the first two places and agent C to the
   header of `follow.lua` (15).
   **Superseded 2026-12-04** in its "one exception" and its "never
   overrules an outside choice" (#602,
   [`syncbox-awake-design.md`](syncbox-awake-design.md) AD8, AD10, 8.2,
   8.4): the owner reversed "never switch back" (AQ3) and decided AQ5, so
   the exception widens. During a session an input Control4 did not select
   is put back at once, in every wiring, and a sync whose last Control4
   word is not a start is stopped while Control4's plan says off or Do not
   sync. The guard itself still only resumes a sync Control4 started; the
   put-back and the stop belong to the seat module.
3. **Evidence, not guesses.** Verdicts come from the box's reads, the
   queue's tags, Director's commands and the bridge's state as the box
   reads it. The bridge's `AREA` message is a hint to read, never evidence.
4. **A deliberate stop wins.** Cleared at enqueue; a resume is a plan
   recomputed now, never a replayed command; a stop with no evidence shortly
   after a resume stands.
5. **Never**: take another app's stream, wake a box on a read (the one
   residue is a power save that arrives between a read and the PUT, gate
   2), switch an input, write `behavior`, `hue` or `device`, resume into a
   room that is off or on a source Control4 left, resume before the link is
   stable, flash lamps per flap, show `SYNC_ACTIVE` 1 past `HOLD_MS`.
   **Amended 2026-12-04** (#602,
   [`syncbox-awake-design.md`](syncbox-awake-design.md) sections 4 and 7,
   4.9): scoped to the guard. The guard still never wakes a box, writes
   `behavior`, switches an input or resumes after a sleep. Other owners now
   do some of these by the owner's decision, each with its own rules:
   keep-awake wakes a box that sleeps (AQ2, section 4), the cure sleeps and
   wakes it on the wired input (R7, 7.4), the seat module puts an input
   back (AQ3, 8.2), and `own.lua` writes `behavior` to keep the box's own
   automations off, the idle timer included (AQ1, 4.9).
6. **Raw truth stays visible**; Control4's view may lag by `HOLD_MS` and
   says so.
7. **Everything is bounded**: a clock for every wait (`HOLD_MS`, `WAIT_MS`,
   `GIVE_UP_MS`), a budget for every retry, a reason on Last Action for every
   give-up.
8. **Every wiring, every dealer**; nothing house-specific.
9. **No CEC (O18), no internet.** The guard reads link status and signal
   specs from the box's own API. When the box goes to power save by its own
   CEC setting, the guard sees a state (rung 0), it does not rely on it.

## 5. Facts to verify

Verified in the code of build 723 (`src/hue_syncbox/`, `src/hue_bridge/`):

| # | Fact | Where |
|---|---|---|
| V1 | The poller reads every 5 s (30 s in power save, 60 s after 3 failed reads, each read up to 6 s); `soon("command")` reads 1 s after a write; other hints at most 2 s after the previous read started | `syncbox/poller.lua` `ON_MS`, `POWERSAVE_MS`, `FAILING_MS`, `AFTER_COMMAND_MS`, `HINT_GAP_MS`, `_soon_delay`, `_cadence`; `syncbox/client.lua` timeout 6 |
| V2 | The bridge's `AREA` message triggers `poller:soon("bridge hint")` when the box is bound, trusted and not in trouble; its `streamer` field compares area ids | `driver.lua`, the `area` branch of the link handler; `hue_bridge/bridge/syncboxes.lua` `on_stream` |
| V3 | Every writer goes through `tko.set`, except `tko.retry`, which calls the raw queue with its own callback, which answers the writer's callback (`original` of `tko.set`) through `answer`; a code-16 refusal of a start becomes a take-over; `tko.set` cancels a take-over that is not yet retrying for any newer write | `driver.lua` `tko.set`, `tko.busy`, `tko.retry`, `answer`, `starts_sync` |
| V4 | The queue is latest-write-wins with an `opposes` list, resends a write 4 times 2 s apart, then answers "not landed"; identical writes do not conflict; a write lands only when every field shows | `syncbox/queue.lua` `opposes`, `conflict`, `landed`, `RETRY_MS`, `TRIES` |
| V5 | A stop to `SYNC_ACTIVE` 0 fires Sync Stopped and releases the hand-set holds; `prg.icons` follows `programming:icon_state`; programming reads the model through `model_now` | `syncbox/programming.lua` (`_after`, `events_of`, `_effective`), `driver.lua` `prg.icons` |
| V6 | `av` keeps a route and no "sync wanted" flag; `follow` acts on room, wiring and contact changes only and skips an intent the box already shows (`differs`) | `syncbox/av.lua`, `syncbox/follow.lua` |
| V7 | `state.lua` reads each input's name, type and status, not `hdmi.output`, `contentSpecs`, the two support flags or `registrations`; it keeps `link_auto_sync` and `model.wiring` (`in_line`, `behind_receiver`, `second_output`) | `syncbox/state.lua` `read_inputs`, `read_behavior` |
| V8 | The bridge puts lamps back `RESTORE_AFTER_S` = 3 s after the last lamp of an area stops streaming, and a stream that starts again cancels it; `HUE_SYNCBOX_STATE` carries `syncing` and feeds the W10 guard and the stream label (`label_owners`: a box that reports `syncing` false labels nothing); the lamps' `streaming` is the lamp model's flag that the command guard, the zone lights and the scenes read | `hue_bridge/bridge/entertainment.lua` `transition`, `check_restores`, `stream_label`; `bridge/syncboxes.lua` `state`, `label_owners`; `bridge/lights.lua` `is_streaming`; `bridge/zone_lights.lua` `stream_view`. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD9, 10.2 PB3, PB3b; and 2026-12-05): the put-back always sends every lamp that streamed its state from before the sync, faded over 3 s (a command given in the sync's last 10 s merged, R8; the last word of 2026-12-04 withdrawn), not only where Hue's view differs; the wait is 3 s where a bound box names the area, 12 s otherwise |
| V9 | "Let Control4 choose inputs" writes `linkAutoSync` 0 | `syncbox/offers.lua` `PER_INPUT`. **Superseded 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD10, 4.9): the choice is gone; `syncbox/own.lua` writes `linkAutoSync` 0 by itself, except on a second output with Follow Room None (N4) |
| V10 | Order of a good read: `hello(false)` (the bridge's STATE) runs before `route.on_read` (where `av:confirm` ends the queue's writes) and before `prg.on_read`; `route.set_wiring` clears the queue and `av` on a wiring change, `per.boundary` returns while the raw model does not sync, `per.av_settings` reads the raw model | `driver.lua` `poll.on_state`, `route.set_wiring`, `per.boundary`, `per.av_settings` |
| V11 | The box driver has no Attention row: Attention is the end of the Status row plus one log warning | `driver.lua` `ofr.attention_note`, `route.build`'s `follow` notify |
| V12 | The driver stores its own `registration_id` | `syncbox/store.lua` |

The fakes' rules this contract leans on (`syncbox-behaviour.md`), with
their own markers; none is verified against a real box unless marked:

| # | Rule | Status |
|---|---|---|
| FR1 | SB30, SB31, SB32: a mode write, and `{syncActive:true}`, wake a box from power save and sync in the selected input's `lastSyncMode` | [verified: aiohuesyncbox, openHAB, Home Assistant] |
| FR2 | SB39: an input change keeps the mode (the "keeps" half and not waking it) | [verified: the field; the rest assumed] |
| FR3 | SB44, SB47: per-mode intensity fields | [verified: aiohuesyncbox]; whether a mode's value survives a resync is unread |
| FR4 | SB48: `hueTarget` moves the stream | [assumed] |
| FR5 | SB57: a set-value PUT is idempotent | [assumed: no source sends a PUT twice] |
| FR6 | SB73: auto-sync on a fresh link when `linkAutoSync` is 1; a request never starts it | [verified: the flag; the moments assumed] |
| FR7 | SB74: sync ends when the selected input stops reading `linked` | [community: a source turning off] |
| FR8 | SB78: `contentSpecs` is `""` and both support flags false without a link | [verified: what the fields mean; the values assumed, Q7] |
| FR9 | SB88: `lastUsed` moves with each request | [verified: what it means; the moment assumed] |
| FR10 | SB91: a start is refused 16 unless `connectionState` is `connected` or `streaming` | [verified: 16 while another app streams; the other states assumed] |
| FR11 | SB93: a bridge event other than `connected` ends a sync | [assumed] |

From the research (markers as in `syncbox-behaviour.md`):

| # | Fact | Status |
|---|---|---|
| R1 | A resync ends sync, for every kind reported: Dolby Vision to SDR, a screensaver, resolution or HDR change, an AVR input change; and a source turning off (the 4K review) | [community: HA-FORUM posts 105 to 107 (2024-05); AVForums 8K owners; Apple Community; HB-4K] |
| R2 | No firmware note since 2019 mentions resync or an automatic restart; 3.6.0 (8K, 2026-11-26) lists nothing relevant | [verified: RN]; read the house's `firmwareVersion` first |
| R3 | After a resync the box leaves sync; the mode it reads (passthrough), `syncActive` false and `hdmiActive` true are the assumption | [assumed from the owner's report that sync "disengages"; the mode a resync leaves is unread, Q13] |
| R4 | The ending cause is the source blanking and renegotiating; Match Dynamic Range and Match Frame Rate can cause a blank screen or flicker; an AV receiver is an HDCP repeater and resets its source when downstream status changes | [verified: APPLE-SUP, WIKI-HDCP]; the mechanism per box [assumed] |
| R5 | `linkAutoSync` is "start sync when this source and the output link", default 0, per input | [verified: aiohuesyncbox `models/behavior.py`, its test fixture] |
| R6 | Home Assistant's author: no built-in handling; a restart automation was hard to get right; a user's restart automation bounced, stopping and starting every 5 s | [community: HA-FORUM posts 107, 120] |

Open, settled by the probe (13); the design survives each answer except
where it says otherwise:

| # | Question | If it goes the other way |
|---|---|---|
| Q1 | What do the input link, the output link, `contentSpecs` and `hue.connectionState` read during each kind of resync, and for how long? | Short or invisible flaps raise the unexplained share; the per-trigger result goes to the owner (13.4) |
| Q2 | Does a re-link fire `linkAutoSync` when it is 1? | Nothing changes in the guard (it adopts a self-heal, 3.3); a later offer is decided (17) |
| Q3 | Which delay after `linked` does the box accept a start in? | `STABLE_MS` follows |
| Q4 | A start with no link: ignored, accepted then off, or refused 16? | The gates never send into a blackout, so the guard is safe either way; the fakes' default (SB125) follows |
| Q5 | Is the bridge's stream slot freed at once after the box stops, and does `connectionState` read `busy` after the box's own stop? | Stale for up to about 10 s: `TRANSIENT_16_MS` and `BUSY_RELEASE_MS` stand; otherwise the transient retry is unused |
| Q6 | Does another registration's `lastUsed` change when the Hue Sync app stops sync, and how fine is it? | Build step 2 (rung 6) is skipped |
| Q7 | What does `contentSpecs` read with no link: `""` (SB78) or `0 x 0 @ 0 - SDR` (a mock-server fixture of unknown provenance)? | The parser treats both as "no signal"; SB78 is corrected |
| Q8 | Does the output port ever flap during these events? | It stays out of the evidence if it never does |
| Q9 | On a receiver's second output, does the output read `linked`, and does sync need it? | The rule in 3.5 holds either way; the wiring is checked when the owner moves the box or a dealer reports |
| Q10 | Do new `<events>`, a variable and a property in `driver.xml` appear after "Add or Update Driver" without a controller reboot? | They are not `<capabilities>`, so none is expected [assumed; the same assumption the stage 1 Composer steps make, docs/composer-checklist.md]. The first beta that carries them rides the reboot beta 4 already needs, and the brief says what to read afterwards |
| Q11 | Is the Hue Sync app's stop local or relayed by Signify's cloud? | Decides whether rung 6 can work at all |
| Q12 | The mobile app and the box's own stack (HomeKit, voice) leave no trace | Treated as unexplained by design |
| Q13 | **Which `execution.mode` does a resync leave: `passthrough` or `powersave`?** | **Go or no-go.** `powersave` would make rung 0 release every resync and the guard would do nothing; waking blind is forbidden, so this contract is reopened and the owner decides (13.4) |
| Q14 | On a receiver input change made by Control4, which moves first: the room's variables or the box's link? (Probes P8 to P12 of [`syncbox-probes.md`](syncbox-probes.md) have no results yet, and the behind-receiver wiring is unprobed) | The design is safe in either order (R4); the order decides only whether one extra start in the old source's mode can happen |

SDK facts used: the UI Button proxy's `ICON_CHANGED` notification (UIB
`106_ui_button_protocol_notifications/_1-ICONCHANGED.md`, as stage 4 uses
it); the AV switch's unsolicited-notification rule (K2 in
`edge-cases-syncbox.md`): the guard sends no proxy notification of its own.

## 6. Modules and the changes they need

Pure Lua 5.1, tabs, `.luacheckrc`, busted style, the fake C4 runtime.
`driver.lua` is near its locals limit
([`driver-locals-design.md`](driver-locals-design.md)): the machine, the
view and the counters live in `guard.lua`, and `driver.lua` only wires.

### 6.1 The changes

| Module | Change |
|---|---|
| new `syncbox/guard.lua` | the machine, the view, the counters (6.2) |
| `syncbox/state.lua` | New read-only fields: the output's `status`, `contentSpecs` (kept as capped text and parsed: size, whole hertz, range; `""` and `0 x 0 @ 0` read "no signal"), `videoSyncSupported`, `audioSyncSupported`. In build step 2 only: the newest `lastUsed` among registrations other than the stored `registration_id`, kept as an opaque changing value, never a name (state.lua's rule that no registration is copied stays) |
| `syncbox/poller.lua` | `p:hurry(ms, through_failures)` sets the regular cadence while syncing or holding, until `p:hurry(nil)`; never below `HURRY_MIN_MS`; ignored in power save; ignored while failing **unless** `through_failures` (HOLDING sets it, for at most `HOLD_MS`, because three failed 6 s reads would otherwise drop the poller to 60 s in the middle of a hold); the hint gap is 1 s while hurried |
| `syncbox/av.lua` | `A:wanted()`, `A:resume_now()`; no other change |
| `syncbox/follow.lua` | `F:wanted()`, `F:resume_now()`, the `adopt` dependency called when `act` skips a start the box already shows, the header sentence of rule 2 |
| `syncbox/programming.lua` | the tenth variable (volatile) and events 13 to 15; `p:interruption(kind)`; `_after` skips the hold release while `SYNC_INTERRUPTED` is 1; `model_now` is the view; Toggle reads the view |
| `syncbox/link.lua` | `keeping` in `hello` and `update` (6.2) |
| `hue_bridge/bridge/syncboxes.lua` | `keeping` in the box's messages, `s:keeping(area_id)`, the label rule, the `on_keeping` dependency (6.2) |
| `hue_bridge/bridge/entertainment.lua`, `hue_bridge/bridge/lights.lua` | the keep window: no restore, the label and the lamps' `streaming` held (7.5, 6.2) |
| `syncbox/offers.lua` | the "Resume Sync Now" choice |
| `driver.lua` | build the guard in `route.build`; the `tko.set` hook (a wrapper of the callback before `original` is captured) and the take-over exemption; `guard:observe` right after `av:confirm` in `route.on_read`; `prg.on_read` gets the view, the hello gets the raw model plus `keeping`; `model_now` and `per.av_settings` read the view; `route.set_wiring`, `forget`, `poll.on_refused` call `guard:reset`; the `adopt` dependency of `follow`; the guard's `notify` (6.2); the Sync row, Status, Last Action and the Attention text; the `policy` read; Diagnostics prints the counters |
| `driver.xml` | the property, the row, the events |

### 6.2 Signatures (fixed here, so the writers of 15 build against them)

```
-- syncbox/guard.lua (A)
g = guard.new{ now, after, log, constants,
               policy,      -- () -> "evidence" | "unless_stopped" | "off"
               wiring,      -- () -> "in_line" | "behind_receiver" | "second_output"
               wanted,      -- () -> kind, key   (3.5; av:wanted or F:wanted by the wiring)
               send,        -- (fields, tag, cb) -> the queue through tko.set
               target,      -- () -> the queue's pending fields
               takeover,    -- () -> true while a take-over is asking or waiting
               hurry,       -- (ms or nil, through_failures) -> poller:hurry
               notify }     -- (what, a, b), below
g:written(fields, tag)      -- tko.set, at enqueue: clear, or record a pending start
g:landed(fields, tag, ok, why) -- the callback wrapper: arm, drop, or SUSPEND (3.1)
g:refused(fields, tag)      -- tko.set, when q:set returns false: drops the pending
                            -- start (3.1 item 3); clears nothing
g:observe(model, trace)     -- every good read, after av:confirm, before prg.on_read
g:view(model) -> model      -- a copy held while HOLDING, else the model itself
g:status() -> { state, interrupted, keeping, reason, blocking, offer, attention,
                counts, last }
g:click() -> true | false, why   -- Resume Sync Now's check (a plan exists)
g:adopt(origin) -> true | false  -- 3.8
g:reset(why)

notify(what, a, b):
  "keeping", flag        -> the driver calls link:update at once (every transition,
                            including at arming and at a release at enqueue)
  "view"                 -> programming:observe(g:view(model), nil, "guard"),
                            prg.icons(), the rows and Status
  "interruption", kind   -> programming:interruption(kind); kind is "interrupted",
                            "resumed", "given_up" or "released"
  "rearmed"              -> per.boundary(the current period, nil, "resume")
                            (removed 2026-12-04, #603, syncbox-levels-design.md
                            2.1: the driver's branch for it goes, since no
                            period is left to apply)
  "say", text, attention -> Last Action; an attention text is kept in
                            g:status().attention and ends Status (V11)

-- syncbox/av.lua, syncbox/follow.lua (C)
A:wanted() -> kind, key       F:wanted() -> kind, key       (3.5)
A:resume_now() -> true | false, why    F:resume_now() -> true | false, why
follow.new{ ..., adopt = function() end }   -- called by F:act when it skips a start plan

-- syncbox/programming.lua (C)
p:interruption(kind)    -- "interrupted": variable SYNC_INTERRUPTED "1", then event 13
                        -- "resumed": variable "0", then event 14
                        -- "given_up": variable "0", then event 15 only while
                        --             SYNC_INTERRUPTED was 1 (7.2)
                        -- "released": variable "0", no event; when SYNC_ACTIVE then
                        --             reads 0, the periods' holds are released
                        --             (no holds since #603, 2026-12-04: nothing is
                        --             released, syncbox-levels-design.md 2.1)
programming.EVENTS.SYNC_INTERRUPTED = 13, SYNC_RESUMED = 14, SYNC_RESUME_GIVEN_UP = 15
programming.VARIABLES: { name = "SYNC_INTERRUPTED", type = "BOOL", default = "0",
                         volatile = true }   -- added last, never in _save

-- syncbox/poller.lua (B)
p:hurry(ms, through_failures)    p:hurry(nil)

-- syncbox/state.lua (B): model.output = { status }, model.specs = { text, w, h, hz,
-- range, none }, model.video_supported, model.audio_supported (true, false or nil);
-- step 2 only: model.others_used (opaque)

-- syncbox/link.lua (D)
l:hello(box_id, bridge_id, area_id, syncing, keeping)
l:update(box_id, bridge_id, area_id, syncing, keeping)
   -- a change of keeping sends HUE_SYNCBOX_STATE like a change of syncing;
   -- the parameter keeping is "true" or "false", left out when nil

-- hue_bridge/bridge/syncboxes.lua (D)
s:state(params) and s:hello(params) read keeping ("true"/"false"; anything else is
   malformed, as syncing is); box.keeping is nil for an older box
s:keeping(area_id) -> true while a bound box of this bridge that names that area
   says keeping true
label_owners: a box with keeping true counts as syncing true for the label
check_labels: hands over the lamps of areas that are active or kept
deps.on_keeping(area_id): called when a box's keeping or area changes; the bridge
   driver wires it to entertainment:keeping_changed()

-- hue_bridge/bridge/entertainment.lua, bridge/lights.lua (D)
ctx.keeping(area_id) -> bool          (the bridge driver passes s:keeping)
entertainment.KEEP_CAP_S = 25          -- HOLD_MS + 5 s: 20 + 5 as shipped (7.5)
e:kept(area_id) -> true while the area is inactive, stopped less than KEEP_CAP_S
   ago, and ctx.keeping(area_id) is true
e:keeps_lamp(rid) -> true while a kept area holds the lamp
e:keeping_changed()                   re-runs check_restores and releases ended keeps
check_restores: arms no restore timer for a kept area; rechecks at the cap
stream_label(rid): a kept area counts as holding its lamps (the box's name, not
   "another app")
lights: while a lamp's mode reads "normal" and e:keeps_lamp(rid), the lamp model's
   streaming stays true (zone lights, scenes and the command guard read that flag);
   lights:release_stream(rids) sets it false at the end of the keep, reports
   streaming_changed and pushes the lamps' HUE_STATE

-- syncbox/offers.lua (E)
offers:choices() lists { text = "Resume Sync Now (...)", value = "resume:now" } while
   deps.resume_offer() returns text; offers:choose("resume:now", done) calls
   deps.resume() and done(ok, text)
```

Every entry is pcall-wrapped by the driver: a guard failure logs, falls back
to the raw view and never breaks a read or a write.

**Where `observe` runs** (V10): `hello(false)` runs before `route.on_read`, so
a keeping change that arming or a release makes during a read is sent by
`notify("keeping")` itself, not left to the next read. `guard:observe` runs
inside `route.on_read` right after `call(m.av, "confirm", model)` (which ends
the queue's writes and so fires the landing hook) and before `prg.on_read`,
which receives `g:view(model)`.

## 7. What Control4 sees

### 7.1 Three layers

| Layer | Fed from | Shows |
|---|---|---|
| Raw truth | the model as read | the Sync row, Status, the log, the bridge's `syncing` |
| Control4's view | `guard:view(model)` | `SYNC_ACTIVE`, `SYNC_MODE`, the Sync Started and Sync Stopped events, the Hue Sync button's icon, Toggle |
| Interruption | the guard's status | `SYNC_INTERRUPTED`, Sync Interrupted, Sync Resumed, Sync Resume Given Up, the Sync Interruptions row |

While HOLDING (provisional or classified) the view is the model with
`syncing` true and the intent's mode. A press of the Hue Sync button during
a hold therefore reads "on" and stops sync, which clears the intent. During
SUSPENDED the view is raw, so the same press starts sync, which is an
ordinary start.

### 7.2 Variable and events (appended; no id changes)

| Item | Id | When |
|---|---|---|
| Variable `SYNC_INTERRUPTED` (BOOL), the tenth, added last in `OnDriverInit` and never persisted | | 1 from the **classified** entry into HOLDING until a resume is confirmed (0, Sync Resumed) or the guard releases (0); a provisional hold and a start that never landed leave it 0 |
| Event Sync Interrupted | 13 | once per episode on the classified entry into HOLDING, after the variable is set; not on re-entry from `confirming` |
| Event Sync Resumed | 14 | once when `CONFIRM_MS` passes after a resume or a self-heal while the variable was 1 |
| Event Sync Resume Given Up | 15 | when the guard releases for `wait`, `budget` or `backoff` while `SYNC_INTERRUPTED` was 1 |

A deliberate stop or a person's stop fires only Sync Stopped, as today.
Under `Resume unless someone stopped it` an unexplained stop is held as a
resync and does fire Sync Interrupted. No new conditional: a Variable conditional on `SYNC_INTERRUPTED` serves.
Sync Stopped fires when the hold expires or a stop is released, with the
same payload as today; Sync Started fires when a SUSPENDED guard resumes.

### 7.3 Rows

| Row | Text |
|---|---|
| Sync | raw, plus while holding (classified): `Paused: HDMI changed on HDMI 1, resuming`. The driver composes it from `state.describe(...).sync` and the guard's status; the persisted rows (`saved.store`) keep the raw text |
| Status | `Sync paused by an HDMI change; resuming` while HOLDING (classified), the waiting words of 3.5 by blocking gate while SUSPENDED or waiting, and `Attention: ...` at its end after a `budget` or `backoff` release, until the offer ends (the next start, a stop, or a change of plan) |
| Sync Interruptions (new, read-only) | `none`; `5 in the last 24 h; last 20:41, 3 s, resumed` (the list is in memory, so a restart restarts it); `Not kept: Control4 has not started this sync` while the box syncs and no intent is armed (in line after a Director restart, or a sync another app started); `Off (When Sync Ends By Itself: Leave it)` |

Every text stays inside the row's cap (256 bytes); builders may shorten.

### 7.4 Last Action and Attention

In this driver Attention is the end of the Status row plus one log warning
(V11), as for the input switching.

A clean resume writes nothing; one coalesced line per 10 minutes says
`Sync resumed 3 times after HDMI changes (last 4 s)`. Gives and releases
write one line each (builders may shorten to fit a row):

| Reason | Last Action | Attention |
|---|---|---|
| `unexplained` | `Sync ended with no sign of an HDMI change; not resumed. Resume Sync Now in Sync Box Settings starts it again (When Sync Ends By Itself)` | no |
| `person` | `Sync stopped in the Hue Sync app; not resumed` | no |
| `probation` | `Stopped again right after a resume; not resumed again` | no |
| `other_app` | `Not resumed: another app is syncing to <area>` | no |
| `wait`, link absence | `Not resumed: no signal for 10 minutes` | no |
| `wait`, `GIVE_UP_MS` | `Not resumed after 30 minutes: <the blocking gate in words>` | no |
| `budget` | `Sync keeps dropping on HDMI 1; stopped resuming` | yes: `The sync box keeps losing its picture on HDMI 1. Check the source's Match Dynamic Range and Match Frame Rate, or use Resume Sync Now in Sync Box Settings` |
| `backoff` | `Not resumed: the box refused to start sync (<reason>)` | yes, once |
| content not supported | `Waiting for a signal the box can sync (HDMI 1)` | no |

"Resume Sync Now" is offered after a release for `unexplained`, `person`,
`probation`, `other_app`, `budget`, `backoff` or `wait`, while `wanted()`
still says `sync`; never after a Control4 stop, `route`, `room_off`, `power`,
`input_changed`, `bridge_lost`, `offline`, `unpaired`, `refused`, `wiring`
or `policy_off`. The offer ends at the next arming, a clearing write or a
change of plan.

### 7.5 The bridge: `keeping`

`HUE_SYNCBOX_STATE` gains an appended field `keeping` (`"true"` or
`"false"`), and the HELLO carries it too when it carries `syncing`. The box
sends it true while the guard is ARMED or HOLDING (classified or
provisional), false otherwise, and sends a change at once when the guard
clears (at enqueue, before the box stops) or arms (at the landing read),
because the box's STATE would otherwise lag a read behind (V10). The bridge
therefore knows a deliberate stop before the area goes inactive. `syncing`
stays the raw value.

**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) 7.6): `keeping` is
also true while the seat module's cure window runs, with or without a
guard intent, so the cure's few seconds of stop put no lamp back and the
stream's return cancels nothing.

The bridge: while a bound box that streams, or last streamed, to an area
says `keeping` true, the area is **kept** and three things hold:

- **No put-back.** `check_restores` arms no restore timer for the area. It
  arms it when the box says false (3 seconds later, as today) or after
  `KEEP_CAP_S` from the area's stop, whichever is first; a stream that starts
  again cancels the restore as today. `KEEP_CAP_S` = `HOLD_MS` + 5 s, so 25
  seconds as shipped (20 + 5): the cap outlasts the box's hold by a read or
  two, and when the probe changes `HOLD_MS` (13.4) the cap follows.
- **The stream label holds.** `label_owners` counts a keeping box as
  syncing, and `stream_label` counts a kept area as holding its lamps, so
  the label stays the box's own name and does not read "another app".
- **The lamps keep reading as streaming.** While a kept lamp's `mode` reads
  `normal`, its model keeps `streaming` true, so the Hue Light devices keep
  `Syncing with the TV (<box name>)`, do not flip once per flap, and a
  command to such a lamp is answered at once with the state it knows (D21,
  `hdmi-sync-stage1-design.md` 4.5) instead of being sent into a stream the
  resume will take back. The zone lights, the scenes and the command guard
  read the same lamp flag and follow without a change of their own. When the
  keep ends (the box says false, the cap, or the stream returns) the held
  flag is released, the lamps' state is pushed and the put-back is armed.

An older bridge ignores the field and behaves as today; an older box never
sends it. A box that is forgotten or goes away counts as false.

The bridge's own Sync Started and Sync Stopped events describe the area's
stream and still fire for each resync; programming that wants the room's
intent uses the box's events. The manual says so, and says that Hue's own
"light state after streaming" setting for the area (the lamps' end state at
every stop, which this project never writes) should be "last state", or
every resync darkens or changes the lamps for its duration.

### 7.6 Periods, programming and the proxy

- **Holds.** A hand-set intensity or brightness hold survives a resync: the
  view keeps `SYNC_ACTIVE` 1, the resume carries no period fields, and the
  box keeps its own values (when it does, 3.6). `programming:_after` skips
  the hold release when `SYNC_ACTIVE` goes to 0 while `SYNC_INTERRUPTED` is
  1 (the honest stop of SUSPENDED), and `p:interruption("released")` releases
  the holds when the guard releases with sync off. `per.av_settings` reads
  the view, so a same-input `SET_INPUT` during a hold does not release a
  hold on the raw passthrough reading. **Superseded 2026-12-04** (#603,
  [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.1, 3.5): there
  are no holds and no `per.av_settings`; `programming:_after` and
  `p:interruption("released")` release nothing. A level a person set stays
  for the room session whatever the guard does, since the session's levels
  are written once and never by a resume (LC7, LC10).
- **A boundary during a pause** is not lost. `per.boundary` returns while the
  raw model does not sync (V10), so when the guard returns to ARMED
  (`notify("rearmed")`) the driver applies the current period unless a hold
  is set. **Superseded 2026-12-04** (#603,
  [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 2.1): there
  is no boundary to lose, and the driver does nothing at
  `notify("rearmed")`.
- **No proxy notification.** The guard sends no `INPUT_OUTPUT_CHANGED`,
  `ON` or `OFF`; Director's route is never touched.

## 8. Properties, actions and the XML

| Item | Detail |
|---|---|
| Property **When Sync Ends By Itself** (LIST) | `Resume after an HDMI change only` (default, the safe one), `Resume unless someone stopped it` (opt-in: also resumes an unexplained stop once, then probation), `Leave it`. "Leave it" is today's behaviour exactly: no guard, 5 s reads, no hold, Sync Stopped at once. A change of the property takes effect at the next read; "Leave it" releases `policy_off` at once. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) N5, section 9): "today's behaviour" relied on the box's auto-sync healing every resync, which is now kept off; so `Leave it` means a resync ends the sync and nothing resumes it, and its help text says so: `Leave it: a sync that ends by itself, an HDMI resync included, stays off` |
| Property **Sync Interruptions** (STRING, read-only) | 7.3 |
| Sync Box Settings choice **Resume Sync Now** | listed only while the guard has released for one of the reasons of 7.4 and the wiring's `wanted()` still says `sync`; it calls `av:resume_now()` or `F:resume_now()`, an ordinary start |
| Events 13 to 15, variable 10 | 7.2 |
| Diagnostics, "Show the box's raw state in the Lua output" | also prints the guard's state, its last 10 transitions and the counts per rung (13.4) |

The timers are constants, not properties; a dealer has one control. The
coordinator updates contracts C1.4 (two rows), C1.5 (the choice), C1.7
(events 13 to 15), C1.9 (the tenth variable), C3 (`guard.lua`) and C5
(`keeping`). `<capabilities>` is unchanged.

CHANGELOG line for `## Unreleased`, under Added (#586); its seconds follow
`HOLD_MS` (13.4):

```markdown
- The Hue Sync Box keeps sync going through an HDMI resync, the blackout
  when a source changes between SDR, HDR and Dolby Vision, changes its
  frame rate or starts its screensaver, or the AV receiver changes input,
  whenever the box's own readings show the change. When Control4 started a
  sync and the box drops out of it with a sign of an HDMI change, the driver
  holds the sync quietly for up to its hold time (20 seconds as shipped)
  and starts it again once the picture is stable. A stop with no such sign is taken as a person's (the
  box's button, the Hue Sync app, a voice command) and is not resumed: Last
  Action says so, and Resume Sync Now in Sync Box Settings starts it again.
  The driver never restarts a sync that Control4 stopped, never takes a
  stream from another app and never wakes the box on its own reads. Status,
  Last Action and
  a new Sync Interruptions row say what happened. New: a Sync Interrupted
  variable, events (Sync Interrupted, Sync Resumed, Sync Resume Given Up),
  a property When Sync Ends By Itself, and Resume Sync Now in Sync Box
  Settings. The Hue Bridge no longer puts the lamps back, or flips their
  "Syncing with the TV" state, for the few seconds of a resync (#586).
```

## 9. Edge cases

Classes as in `edge-cases-syncbox.md`: **auto** (the guard does it and says
so), **offered** (one click accepts), **click** (forbidden without a click:
it happens only when the owner starts it), **none**. Ids follow the lifecycle
research of 2026-12-03.

### 9.1 Resyncs

| # | Case | Tell apart | Class | Never |
|---|---|---|---|---|
| R1 | SDR, HDR, Dolby Vision change | link or specs differ (rung 4, 5) | auto | resume before the stable window; fire Sync Stopped and Started |
| R2 | Frame-rate change (60 Hz to 24 Hz, a 24 Hz title with Match Frame Rate, VRR or ALLM) | the whole-hertz rate differs | auto | the same |
| R3 | Apple TV screensaver, start and end (the owner's first case) | as R1 when it renegotiates; if it changes neither the link nor the specs the stop is unexplained | auto with evidence; otherwise released `unexplained` and offered (default), one resume then probation under the opt-in policy | read the screensaver as "no sync wanted": the driver cannot see a source's UI; resume without evidence by default |
| R4 | Receiver input changed by Control4 (behind a receiver) | the room moved first, so `wanted()` changes; if the flap comes first, the key changes at the next read (Q14) | auto: release `route` (an honest Sync Stopped), then `av`'s own start for the new source (into the receiver's blackout it waits, R14). Safe in either order: the worst case is one extra start in the old source's mode that the plan's own start replaces within seconds | leave anything running against the plan |
| R5 | Receiver input changed by hand | a flap with the key unchanged | auto with evidence: resume in the mode shown | correct the receiver or the room |
| R6 | TV picture or HDMI mode change; the TV power-cycled | output flap (in line, behind a receiver), then inputs | auto while the box stays out of power save; when the TV's CEC or USB standby puts the box in power save (`cecPowersave`, `usbPowersave`) rung 0 releases `power`; on a second output the output is ignored | switch input; wake |
| R7 | HDCP or EDID renegotiation, a cable glitch | a short flap; may fall between reads | auto with evidence; else unexplained (released and offered by default) | resume on no evidence by default |
| R8 | A storm, 3 or more evidenced stops in 60 s | the stop count | auto, quiet (stable window x2); at 6 tries in 10 min, release `budget`; offered: Resume Sync Now. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) section 9): a confirmed resume no longer counts as a try; seven failed tries in ten minutes still release `budget` | one resume per flap; Attention spam |
| R9 | A long dropout: source asleep, off by its own remote (SB74), standby | the link stays down past `HOLD_MS` | auto within `WAIT_MS` of link absence; the honest stop shows at `HOLD_MS` | `SYNC_ACTIVE` 1 past `HOLD_MS`; wake blind |
| R10 | The source returns after `WAIT_MS` | no intent | click: Director's `SET_INPUT`, the Hue Sync button, Resume Sync Now | resume a stale intent |
| R11 | A resync within the queue's retry window after a start | the start has not landed | the queue's own resends (today); the pending start (3.1) is dormant until it lands or, for `av` and `follow`, R14 | two writers on one start |
| R12 | A flap the box heals before the next read | no stop seen | none | an event for nothing |
| R13 | Content the box cannot sync after the flap | `videoSyncSupported` false | auto-wait; Last Action says why | hammer the box |
| R14 | A start Control4 itself sends into its own blackout (an AVR input change, an Apple TV that needs 10 s to wake) | an `av` or `follow` start that did not land after the queue's tries, no clearing write since | auto: SUSPENDED, a start once the link is stable; `WAIT_MS` and `GIVE_UP_MS` apply; the variable stays 0 | send into the blackout; the same for a manual start (dropped, as today) |
| R15 | A stop with HDMI evidence inside `CONFIRM_MS` of a resume | rung 4 or 5 | auto: a failed try, the backoff; not a storm | count it as a person's stop |

### 9.2 Deliberate stops

| # | Case | Tell apart | Class | Never |
|---|---|---|---|---|
| D1 | The Hue Sync app stops sync | build step 2: another registration changed; otherwise unexplained | released `person` once rung 6 sees it; else the policy: default released `unexplained` and offered | resume after a trace; `STOP_AREA` |
| D2 | The app changes mode, intensity or area while syncing | still syncing | none: report; the intent's mode follows | revert it |
| D3 | Another app takes the area | `busy` on the box's read for `BUSY_RELEASE_MS` | click: release `other_app`, offered | `STOP_AREA` from a resume (O12 is for a start asked now); release on the first `busy` read |
| D4 | Control4 stops: Stop, Toggle, Hue Sync button, Power Save, Apply with Start=Stop, `av` OFF, leave, disconnect, follow's off and leave | the write | cleared at enqueue. Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) AD7, 3.4) Power Save is refused and sends nothing, so it clears nothing | a guard write behind a stop |
| D5 | Room Off, DISCONNECT_OUTPUT, a source set to Do not sync | a write, or `wanted()` at the next read | cleared; At Room Off applies as today. **Superseded 2026-12-04** in its "At Room Off" (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD1, 3.1): the property is gone; Room Off stops syncing and the box stays awake | sync in an off room |
| D6 | The box's button, IR remote, or a Control4 IR code that matches a box code | no trace, steady | default: released `unexplained` and offered; opt-in: one resume, then D9 | claim certainty; resume by default |
| D7 | Voice assistant, Hue cloud, the box's own HomeKit | no local trace | as D6 | claim certainty |
| D8 | A Hue scene or automation on the area's lamps | the stream is unaffected [assumed] | none | stop the stream |
| D9 | A stop with no evidence within `PROBATION_MS` of a resume or heal landing, inside `CONFIRM_MS` included, signal steady | no evidence | click: release `probation` | a further try |
| D10 | Select HDMI Input by command while armed | the write names `hdmiSource` | the guard lets go; the room does not follow it either (design 5.5) | switch back |

### 9.3 System events

| # | Case | Tell apart | Class | Never |
|---|---|---|---|---|
| S1 | The bridge restarts or is out of reach | `disconnected`, `connecting`; the box answers | auto: HOLDING; resume once `connected` or `streaming`; `GIVE_UP_MS` applies (the link is up, so not `WAIT_MS`); not a try | a code-16 loop |
| S2 | The box's bridge key lost or the area gone | `unauthorized`, `uninitialized`, `invalidgroup` | click: release `bridge_lost`; Status as today (B18, E3) | choose another area |
| S3 | The area edited | the lamps change | auto: the area still exists | |
| S4 | Box reboot, firmware update, power loss | silence about 30 s (SB120), then passthrough | auto: at contact, after the identity check, within the five-minute rule | replay commands |
| S5 | Director restarts, or Update Driver | the first read | adoption (3.8): behind a receiver and on a second output when the box syncs and the plan names a source; in line, not until the next Director command (the row says so); sends nothing; mid-dropout nothing resumes | any write at start (C14, W15) |
| S6 | The box's address changes | timeouts, the same id found | auto: found by id, then S4 | send the token to another host |
| S7 | Power save in a long dropout (`inactivePowersave`, the TV's CEC off, USB off) | `power` powersave | none: release `power`. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) sections 4 and 7, 4.9): for the guard, as written; the triggers are now kept off by `own.lua` (AQ1), keep-awake wakes a box that sleeps anyway (AQ2), and inside a cure's window the sleep is the driver's own (no release) | wake blind; write the idle timer (the guard; keep-awake and `own.lua` do so by the owner's decision) |
| S8 | A music route | `audioSyncSupported` true, video false | auto: judged by audio | resume as video |
| S9 | Game mode | the shown mode | auto: the intent's mode, not another input's `lastSyncMode` | |
| S10 | `linkAutoSync` starts a sync Control4 means off | no intent | offered, outside this contract (17); not guarded. **Decided 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD10, 4.9, 8.4, R3): the box's auto-sync is turned off by the driver, and a sync whose last Control4 word is not a start, while Control4's plan says off or Do not sync, is stopped once per link (the seat module, not the guard) | auto-stop (the guard; the seat module's plan stop is the owner's decision) |
| S11 | The box resumes by itself | back to syncing | auto: adopt, no start sent | race the box |
| S12 | The box switched input itself (I1) | the box's input is not the intent's, at any read | none: release `input_changed`; report. **Superseded 2026-12-04** in its "switch back" (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD8, 8.2): reversed by the owner (AQ3). The guard still releases `input_changed`; during a session the seat module then puts Control4's input back at once, whatever the other input holds, and calls `guard:adopt("input_fix")`, or starts the route again when the move ended the sync; one Last Action line replaces the guard's | resume on the wrong input; switch back (the guard; since #602 the seat module does, AQ3); let the intent's input follow the box |
| S13 | A period boundary during the pause | | auto: applied after the resume, unless held. **Superseded 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, LC7, LC10): no period boundary exists; nothing is applied after a resume, and a level a person set stays for the room session | overwrite a hand hold |
| S14 | Hue's end state at each stop (E13) | not ours | none | write it |
| S15 | The box unreachable past five minutes | the poller's offline rule | release `offline` | resume on return without the identity check |
| S16 | The box's token revoked in the Hue app (SB87, 401 or 403) | the poller's refusal | click: release `refused`; pair again | resume with a refused token |
| S17 | A start plan skipped because the box already shows it (`follow.differs`) | `F:act` skips | auto: `guard:adopt("follow")`; a sync the Hue app or `linkAutoSync` started on the plan's source is kept. **Unchanged 2026-12-04, and rarer** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) 4.9, N4, section 9): `linkAutoSync` is kept off except on a second output with Follow Room None, so after a resync the guard's own resume brings the sync back, not the box (S11 likewise) | keep a sync on a source the plan does not name |
| S18 | The followed room's kind reads `unknown` for a moment (a listener hiccup) | `wanted()` `unknown` | auto: the intent is held for `UNKNOWN_MS`, then released `route` | release on a hiccup; hold forever |
| S19 | The box's wiring changes mid-hold (the offer click, the Hue app) | `route.set_wiring` | auto: `guard:reset("wiring")`, released `wiring`; the new path starts clean | resume on the old path |

### 9.4 Several boxes and rooms

| # | Case | Tell apart | Class | Never |
|---|---|---|---|---|
| M1 | Two boxes, one area (B27, W10) | `busy` on this box's read (a peer or another app) | auto: resume only when the area is not busy; `busy` for `BUSY_RELEASE_MS` releases `other_app` | take over from a peer; two resumes together |
| M2 | Follow Room: the source changes in the dropout | `wanted()` | auto: the plan wins; release; follow's own `changed` start | replay the old source |
| M3 | The followed room goes off in the dropout | `wanted()` | cleared at the next read | resume in an off room |
| M4 | Second output: the output never reads `linked` | the wiring | auto: input only (3.5) | wait forever for the output |

## 10. Failure handling

- **Code 16** is never taken over from a guard write. With `bridge.state`
  `busy`: gate 5 and 6 stay closed and the guard waits; `BUSY_RELEASE_MS` of
  `busy` releases `other_app`. With `connected` or `streaming` and no `busy`:
  a stale slot, `TRANSIENT_16_MS` twice, then `backoff`. With `connecting`
  or `disconnected`: no write, not a try.
- **Codes 13 and 15** are permanent: release `backoff` with the reason.
- **A write that lands and reverts** inside `CONFIRM_MS`: with evidence it is
  a failed try (the backoff), not a storm; with none it is released
  `probation` (3.3).
- **Box silence** is the poller's offline logic; the intent survives until
  the five-minute rule, then `offline`. While HOLDING, the hurried cadence
  holds through failed reads (`through_failures`, 6.1).
- **No link**: nothing is sent unless the gates hold (Q4 is unknown; the
  gates are safe either way).
- **A guard error** logs, falls back to the raw view and releases.

## 11. Fakes and rules to add

Both fakes (`tests/helpers/fake_syncbox.lua`, `tools/fakebox/model.py`) and
[`syncbox-behaviour.md`](syncbox-behaviour.md) gain these rules, numbered
from SB123 (SB122 is the highest used), each [assumed] until the probe
settles it and listed in its section 16:

- **SB123** A `resync` event: input, `down_ms`, optional new `contentSpecs`,
  ports dropped (`input`, `output`, `both`), `heals` (`none`, or `box`: the
  box restarts itself by SB73). Within `down_ms` the dropped ports read
  `plugged`, `contentSpecs` reads empty (SB78) or `0 x 0 @ 0 - SDR` (an
  option, Q7), the box reads passthrough with `hdmiActive` true and
  `lastSyncMode` kept (an option `mode`: `powersave`, Q13), and the stream
  stops; after it the ports read `linked` with the new specs. The Python
  model gets a timed second step.
- **SB124** An output-port loss ends sync like SB74 (switchable), except
  with `soloMode` 1 (SB129).
- **SB125** A start with no link on the selected input: option `ignored`
  (syncActive stays false, the default, I16), `reverts` (true, then false
  after 2 s) or `refused16`.
- **SB126** An `app_stop` event: another registration's PUT ends sync with
  the link steady and moves that registration's `lastUsed` (SB88).
- **SB127** `linkAutoSync` after a re-link: option `fires` or `silent`, so
  both worlds are tested.
- **SB128** After the box stops, the area stays `active` for `hold_ms`
  (default 0; the stale slot of Q5), the connection state reads `busy` or
  `connected` as an option, and a start inside it reads 16.
- **SB129** With `soloMode` 1 the output reads `unplugged` and a sync needs
  only the input.

The event list of [`fakebox-design.md`](fakebox-design.md) section 4 gains
`resync` and `app_stop` (agent F).

## 12. Scenarios and tests

Specs (`tests/spec/syncbox_guard_spec.lua`, table-driven, a fake clock) and
the end-to-end suites `resync-in-line`, `resync-receiver` and
`resync-second-output` beside the `routing-*` ones (`tools/e2e_syncbox.sh`).
Each case names what must happen.

| # | Case | Must |
|---|---|---|
| K1 | A 3 s resync with new specs | one guard PUT after the stable window; no Sync Stopped or Started; `SYNC_ACTIVE` 1; Sync Interrupted then Sync Resumed once each |
| K2 | The flap fell between reads, the specs changed | rung 5: HOLDING, a resume |
| K3 | Stop Sync (Control4) while HOLDING | no PUT; Sync Stopped once; the view honest |
| K4 | An app stop with a steady link | default: a silent provisional hold (no variable, no event), then released `unexplained`: no PUT, Last Action, Resume Sync Now listed, Sync Stopped once; "Resume unless someone stopped it": one PUT, a second stop inside 60 s released `probation`, no second PUT |
| K5 | A storm of 3 in 60 s, then 7 tries in 10 min | the stable window doubles; then `budget`, Attention, Resume Sync Now listed. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) section 9): for failed tries; seven resyncs in ten minutes, each resumed and confirmed, are all resumed |
| K6 | A 12-minute dropout | the stop shows at `HOLD_MS` (20 seconds as shipped; `SYNC_INTERRUPTED` 1), `wait` at 10 min of absence, no PUT on return |
| K7 | The source returns at 4 minutes | SUSPENDED resumes: Sync Started and Sync Resumed |
| K8 | Code 16 with `busy`; `connecting` | no `STOP_AREA`; no PUT while busy; `busy` for 12 s releases `other_app`; `connecting`: no PUT, not a try |
| K9 | The room goes off or changes source (second output, behind a receiver) in the hold | released at the next read; no PUT |
| K10 | `SET_INPUT` to another input in the hold (in line) | the old intent cleared at enqueue; the new start arms on landing |
| K11 | A box reboot (SB120) in the hold | no PUT before contact and identity; a resume after |
| K12 | A peer box syncs the area | `busy`: waits; `other_app` after 12 s; Last Action |
| K13 | The box heals itself (SB127 `fires`) | zero guard PUTs; Sync Resumed once; probation starts |
| K14 | A Director restart while syncing | second output and behind a receiver adopt the intent from the first read with both known and send nothing; in line it is not adopted and the row says so |
| K15 | A hand-set intensity hold, a resync | the hold survives; the PUT has no period fields (`per.fill` ignores a guard tag); `_after` skips the release while `SYNC_INTERRUPTED` is 1. **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) 9.4): no hold and no `per.fill`; the resume's PUT carries no intensity or brightness, and nothing writes the session's levels again after it (LC7); the period assertions leave the driver spec |
| K16 | Toggle (the Hue Sync button) while HOLDING | stops; no `syncActive=true` follows |
| K17 | An output-only flap (in line); on a second output, SB129 | HOLDING and a resume; the second output resumes on the input alone |
| K18 | Music route; video not supported | resume as music by audio; unsupported content waits and resumes when supported |
| K19 | A write that reverts inside `CONFIRM_MS` with evidence | a failed try; Sync Resumed does not fire |
| K20 | A period boundary during the pause | applied after the resume unless held. **Withdrawn 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 9.4): no boundary exists; its assertions leave the driver spec |
| K21 | The property "Leave it" | today's behaviour exactly, including `syncbox_driver_spec.lua`'s Last Action check. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) N5): with the box's auto-sync off, a resync under `Leave it` ends the sync and nothing resumes it |
| K22 | Power save in the hold | released, no wake |
| K23 | The box switched input itself | released, no switch back. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD8, 8.2): no switch back by the guard; during a session the seat module puts the input back and the guard adopts it (`input_fix`) |
| K24 | The bridge and `keeping` | no restore while true; a Control4 stop sends false before the area stops; the cap of `KEEP_CAP_S` = `HOLD_MS` + 5 s (25 s as shipped); an old bridge ignores the field; the label stays the box's name and the lamps keep `streaming` true while kept, a command to a kept lamp is answered with the known state, and both end with `keeping` false, the cap or the stream's return |
| K25 | Lint: the one raw-queue path | the source scan and the raw-queue double of 3.1 |
| K26 | `poller:hurry` | 2 s armed, 1 s holding, never under 1 s, ignored in power save, hint gap 1 s |
| K27 | `state.lua` fields | absent on an older level (HSB3, API level 7) read nil without an error; `contentSpecs` parsing |
| K28 | `tko.set` and the guard tag | no take-over on code 16; `per.fill` ignores it. **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.1): `per.fill` is gone; the take-over half stands |
| K29 | Order of effects | variables set before events; `SYNC_INTERRUPTED` before Sync Interrupted; nothing at start |
| K30 | A person's stop inside `CONFIRM_MS` with the link steady | released `probation`; no PUT; Sync Resumed does not fire |
| K31 | A start that lands through a take-over (`tko.retry`) | the guard arms through the callback wrapper; a later resync is resumed |
| K32 | An `AREA` message for another area, or with `streamer` "other" | no release, no evidence; the hint only reads the box |
| K33 | `busy` for 8 s after the box's own stop, then free; `busy` for 13 s | the first resumes after the stable window; the second releases `other_app` |
| K34 | An `av` start into an AVR blackout does not land after 8 s; a `manual` start in the same case | `av`: SUSPENDED, `SYNC_INTERRUPTED` stays 0, a start once the link is stable; `manual`: dropped, "Not syncing" as today |
| K35 | The link is up and gate 10 stays closed for 30 minutes | `wait` at `GIVE_UP_MS`, Last Action names the gate; Status words by gate |
| K36 | The box's wiring changes mid-hold | `route.set_wiring` calls `guard:reset("wiring")`; released `wiring` |
| K37 | A provisional hold | silent: no variable, no event, no new row text, `keeping` stays 1; under the default policy a person's stop fires Sync Stopped only |
| K38 | The box re-syncs on another input with the same key | released `input_changed`; the intent's input never moves |
| K39 | `wanted()` unknown for 30 s, then for 70 s; a known different key | held at 30 s; released `route` at 60 s; released at once on a different key |
| K40 | Arming and every release reach the bridge | `notify("keeping")` sends STATE in the same read, including at arming and a release at enqueue before the box stops |
| K41 | `HOLD_MS`, `WAIT_MS`, `GIVE_UP_MS`, `BUSY_RELEASE_MS` and `UNKNOWN_MS` fire with no read | the view goes honest, `programming:observe` runs, the icon and rows update |
| K42 | `p:hurry` through failures | HOLDING keeps the hurried cadence after three failed reads, for at most `HOLD_MS`; the slow cadence returns after |
| K43 | A second try while one guard write is pending | none: identical writes do not conflict in the queue, so `resuming` gates it; the delay counts from the callback |
| K44 | A start whose period field the box rounds | armed from the read that shows syncing. **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.1, 3.2, 3.8, section 8): no start carries a period field; the session's levels go in a write of their own after the start lands, tagged `levels`, a driver kind the guard ignores. Arming from the read that shows syncing (3.1 item 1) stays for a start that also carries a level, which after #603 only Apply Sync Settings with Start and a level does |
| K45 | The TV's power-cycle puts the box in power save | released `power`, no wake |
| K46 | `follow.differs` skips a start plan | `adopt`: a sync started on the plan's source is kept; on another source it is not |
| K47 | A nil `bridge.state`, nil output status or nil specs; empty specs | nil passes the gates; "no signal" blocks gate 3 |
| K48 | The box refuses the token mid-hold | `guard:reset("refused")`, released `refused` |
| K49 | `A:wanted()`, `F:wanted()`, `A:resume_now()`, `F:resume_now()` | the return shapes of 3.5 and 6.2 by wiring |
| K50 | A same-input `SET_INPUT` during a hold | `per.av_settings` reads the view: a hand-set hold is kept |

Who covers which case: guard-level cases K1 to K8, K10 to K13, K14 (the
adoption rules of 3.8), K17 to K19, K22, K23, K30, K33 to K35, K37 to K39,
K43 to K45 and K47 are agent A's; K26, K27 and K42 are B's; K9, K14
(`wanted()` after a restart, by wiring), K15 (programming's half), K16,
K29, K46 and K49 are C's; K24 is D's; K14 (the row text), K15 (the
`per.fill` half), K20, K21, K25, K28, K31, K32, K36, K40, K41, K48 and K50
are E's.

The end-to-end suites drive the Python fake through its control channel
(`fb.event("resync", ...)`) and count the execution PUTs: exactly one after
a resync with evidence; none after a deliberate stop; none when the box
heals; for an `app_stop`, none under the default (released, offered) and one
under the opt-in policy, then a held stop; the second-output suite checks
SB129.

## 13. The real-box probe and the owner's hands

Run from the VM as `hands --step 6` of
[`tools/fakebox/conformance.py`](../tools/fakebox/conformance.py) (the
existing hands-on steps 2 to 5 are in section 16 of
`syncbox-behaviour.md`). It inherits that probe's pacing (one request in
flight), its identity proof before any token leaves the VM, its guards and
its restore, and adds what a recording of several minutes needs (13.0). It
**reads and writes the box only**; its recorder of the bridge's event stream
(13.0) is a separate, read-only reader. The Hue app is closed during every
recording and opened only for the app stop.

**The house driver.** Whether the house driver is paired to the real box
and polling it now is unknown: its Status read "Not paired" on 2026-11-18
and the owner has hooked the box up since. The probe assumes neither. Phase
0 reads `registrations` (count, app names, each `lastUsed` against the box's
clock) during its 20 seconds of reads: a registration other than the probe's
whose `lastUsed` advances about every 5 seconds is a poller (the driver's
app name is `c4-hue`, the Hue app has its own). The probe cannot stop the
driver (it runs on the controller, and Forget Pairing would cost the owner a
button press to pair again), so it **accounts for it**: each row of the
recording carries a "shared with a poller" mark, the service times are
reported with it, and the replay (13.3) models only the driver's own reads as
the ones that count. If a poller is present and an answer takes more than 400
ms the record backs off (13.0). Before visit 1 the coordinator has the
Windows session read the box device's Status in Composer
([`composer-remote.md`](composer-remote.md)): while the build-723 driver is
paired and routing, a source change made through Control4 would write to the
box in the middle of a trial, so the owner changes sources by hand, at the
source or the receiver, not through Control4, and the log notes which it was.

### 13.0 What the probe adds

- **A pending-restore file.** Before the first write the probe writes
  `pending-restore.json` (0600, beside `probe.json` under
  `~/.config/c4-hue-driver/fakebox/`, never in the repository) with
  everything the visit will change: each input's `linkAutoSync`, `hdmiSource`,
  `mode`, `lastSyncMode`, the three modes' intensity and background,
  `brightness`, `hueTarget`. `forget`, `run` and `hands` apply it first and
  delete it once a read confirms. SIGTERM and SIGHUP are turned into the same
  orderly restore as a keyboard interrupt (`conformance.py` handles only
  `KeyboardInterrupt` today and holds its snapshot in memory, so a kill would
  leave the box with `linkAutoSync` 1, starting sync against Room Off, S10).
- **The record's pace.** One read every 500 ms (the existing floor of the
  probe is 250 ms between requests; Home Assistant polls at 3 s and
  Homebridge at 5 s, api-research 2.12, and nothing says the box tolerates a
  few requests a second while it streams, ST2 and ST3). It backs off to 1 s
  when any answer takes more than 400 ms and stays there; every read's
  service time is recorded.
- **What is recorded** on every read: `execution` (mode, `syncActive`,
  `hdmiActive`, `hdmiSource`, `lastSyncMode`, `brightness`, the three modes'
  intensity), every port's status including the output, `contentSpecs`, both
  support flags, `hue.connectionState`, the target group's `active` and
  `owner`, and each registration's `lastUsed` by app name. The numeric
  settings are recorded before and after each flap (K15). Each trigger and
  each probe write is marked on the same clock.
- **The bridge recorder.** A read-only reader of the bridge's event stream
  (`/eventstream/clip/v2`, server-sent events) that records the area's
  `status` and `active_streamer` and the lamps' `mode` with the VM's
  timestamps beside the box record. It takes the application key from a file
  outside the repository (0600, `--bridge-key-file`; never printed, never in
  a report; the bridge's address is a placeholder in every output). **No
  bridge key was found on the VM on 2026-12-03** (`~/.config/c4-hue-driver/`
  holds the dev key and the fake box's CA only, and the repository's bridge
  tools go through the dev loop, `tools/smart_scene_probe.py` and
  `tools/regress.sh`), so the coordinator arranges one once: a press of the
  **bridge's** link button, separate from the probe's one press on the box. Fallback if
  that cannot be arranged: the bridge driver's Debug Mode on for the session,
  its log read through the Windows session; it gives the area's transitions on
  the controller's clock, coarser than the recorder, and Q5 and the keep
  window use it then.

### 13.1 No hands

**Phase 0, read-only:** `firmwareVersion`, `apiLevel`, every `behavior` flag
(`linkAutoSync` per input, `hpdInputSwitch`, `hpdInputPortSwitch`,
`cecInputSwitch`, `arcBypassMode`, `soloMode`, `inactivePowersave`),
`hue.connectionState`, the selected input, the registrations (count, app
names), and 20 seconds of reads: the service time, who else polls (above),
and whether the probe's own `lastUsed` ticks (its resolution, Q6, SB88).

**Phase H, hands-free, restored at the end** (run with the room empty: the
lamps and the TV picture change, as in `run`):
- **Q4**: select an input that reads `plugged` or `unplugged`, then PUT
  `syncActive` true; record whether it is ignored, accepted and then off, or
  refused 16. If every input is linked, Q4 waits for visit 1's Apple TV
  sleep.
- **Q5**: PUT `syncActive` false, then true 0.25 s later, ten times; record
  code 16 or not each time, and `hue.connectionState` and the area's
  `active` one second after each stop (does it read `busy`?).
- **Q7**: the existing table-A SB78 check (`syncbox-behaviour.md` section
  16): each input in turn, `contentSpecs` with and without a link.

### 13.2 The owner's hands: two visits, one button press

The one press: hold the box's button about 3 seconds once (the probe's
`register`, skipped when `probe.json` already holds a registration). The
second registration of the earlier design (`register --twice`) is dropped: the
real Hue app is the "other registration" for Q6 and Q11, and the probe's own
`lastUsed` ticks (13.1) already show SB88's resolution.

**Visit 1, about 20 minutes, `linkAutoSync` as found** (the trial round).
Sync is running in Video on the Apple TV's input and a film is playing. The
probe asks for each trigger in turn, 60 seconds apart, and marks it:

| Trigger | What the owner does |
|---|---|
| Screensaver | Apple TV Settings, Screen Saver, Start Now; wait 20 s; resume |
| Format | Video and Audio, Format: 4K SDR 60 Hz to 4K Dolby Vision and back, once each way |
| Frame rate | a 24 Hz title with Match Frame Rate on: start it, stop it |
| Receiver | the AV receiver: another input and back |
| Source asleep | put the Apple TV to sleep, wake it after a minute |
| App stop | the Hue Sync app (opened only for this): stop sync with the signal steady |

**The restart trial** runs on the natural flaps of this round. After each
flap, once the link reads `linked` again, the probe sends one PUT
`{"syncActive": true}` at a delay after the first `linked` read, one delay per
flap, rotating 0.25, 1, 2, 5 and 11 seconds over at least six flaps (the
round has about ten). It records the HTTP status and code, the time to
`syncActive` true, any flip back inside 10 s and the area's state (the box's
own view and the bridge recorder's). After a refused or late trial the probe
sends a start at +15 s, so sync is back for the next trigger. A trial counts
only when the box has not restarted itself first. One more PUT with the Apple
TV asleep settles Q4 if phase H could not.

**Visit 2, about 15 minutes, `linkAutoSync` 1 on that input** (set by the
probe, restored from the pending file): the screensaver start and end, and
the format change twice each way. **No trial PUT in this round**: it asks
only whether a re-link fires `linkAutoSync` (Q2), and a PUT at +0.25 s would
hide it. The visit may follow visit 1 in one sitting. At the owner's option
and last, the existing hands step 4 (the bridge's network cable out for about
a minute while the box syncs) settles SB93, which rung 4 and S1 cite; without
it SB93 stays [assumed]. Hands steps 2 and 3 are not run for this contract:
visit 1's Apple TV sleep and visit 2 give the same evidence on SB73, SB74 and
SB78, and SB71 is not used here.

If the owner can move the box to the receiver's second output later, visit 1's
triggers run once more there (Q9); otherwise that wiring waits for a dealer's
report. The behind-receiver wiring is unprobed (Q14).

### 13.3 What it settles

Which changes end sync and what each reads during it and for how long (Q1,
Q7, Q8); which `execution.mode` a resync leaves (Q13); whether a re-link fires
`linkAutoSync` and when (Q2); the shortest accepted start delay (Q3); a start
with no link (Q4); whether the area is freed at once and whether the box
reads `busy` after its own stop (Q5); whether `lastUsed` discriminates (Q6,
Q11); the box's firmware.

The report **replays the record** at every phase offset the record's step
allows of the driver's own cadence (2 s with the bridge hint, 5 s without:
four and ten offsets at 500 ms) and counts, per trigger, how many stops would
have shown rung 4 or 5 evidence. It reports `n` per trigger and per cause,
not percentages: a round has too few flaps for one. The report and the
candidate fixtures go under `build/conformance/` with the probe's redaction
(placeholders 10.0.2.150, 0A1B2C3D4E5F).

### 13.4 From results to constants and the default

| Result | Decision |
|---|---|
| A resync leaves `powersave` (Q13) in any trigger | **No-go.** Rung 0 would release every resync and waking blind is forbidden: this contract is reopened and the owner decides |
| Per trigger (screensaver start, screensaver end, format change including the 24 Hz title, receiver input, Apple TV sleep): **evidence is reliable** when every flap of that trigger shows rung 4 or 5 evidence at every replay offset, with and without the bridge hint, with `n` of at least 2 | Reported per trigger with `n`. The shipped default stays `Resume after an HDMI change only` whatever it shows. A trigger below "every flap" (the screensaver start, if it leaves no link or spec change) goes into one `question` issue for the owner, with the house counters: widen the default, set `Resume unless someone stopped it` for his house only, or leave the Apple TV's screensaver off. Under that opt-in policy a screensaver end inside 60 s of its start is released `probation` anyway |
| `L` the longest flap measured | `HOLD_MS` = max(10 s, 1.5 L, rounded up), at most 30 s; the bridge's `KEEP_CAP_S` = `HOLD_MS` + 5 s follows (7.5) |
| `d` the shortest accepted start delay (the trial round) | `STABLE_MS` = max(2 s, d + 1 s) |
| `lastUsed` finer than 1 s and it moves for the app stop | build step 2 (rung 6) |
| A re-link fires `linkAutoSync` (visit 2) | `n` per cause is reported; the candidate for the later offer (17); no change to the guard |
| A start with no link is ignored, reverts or is refused | SB125's default is fixed; the guard is unchanged |
| The area is stale for `s` seconds, or the box reads `busy` after its own stop | `TRANSIENT_16_MS` = s + 1 s and `BUSY_RELEASE_MS` = max(12 s, s + 2 s); if neither ever shows, the transient retry stays as a safety |
| Which moves first on a receiver change (Q14) | recorded; the design is safe either way |

After the install, **self-measurement** keeps the numbers honest on the
house: the guard counts each stop by the rung that classified it
(evidenced resyncs, unexplained releases, probation releases, person
releases) and the transitions; Diagnostics prints them. The coordinator
reads them after a week and puts them in the same `question` issue. The
counters are a general diagnostic any dealer can read in the Diagnostics
output, not house-specific tooling.

## 14. Control4 guidelines

The lighting guidelines ([`c4-lighting-guidelines.md`](c4-lighting-guidelines.md))
cover lights, scenes and keypads. The sync box is an AV switch with four
UI Button proxies, and L58 puts the UI Button in the experience menus, not
the Lighting menu. What applies:

- **UI Button icons** follow the state through `ICON_CHANGED` (UIB
  `106_ui_button_protocol_notifications/_1-ICONCHANGED.md`, as stage 4
  does). The Hue Sync icon follows Control4's view: on while HOLDING.
  **Departure**, with its reason: for at most `HOLD_MS` the icon and
  `SYNC_ACTIVE` say "syncing" while the box has left sync, because a
  resync is not a stop the viewer made and Control4 programming would
  otherwise run twice per screensaver. The honest signals are one read away
  (the variable `SYNC_INTERRUPTED`, the Sync row, Status), a Toggle press
  during the hold stops, and "Leave it" restores the old behaviour.
- **AV pathing** (K2 in `edge-cases-syncbox.md`): Director owns the path.
  The guard sends no notification and selects nothing; a route change by
  Director clears the intent.
- **Lighting**: a resync must behave as Control4's own lighting does, which
  never flickers its state. While a box keeps its intent the bridge defers
  the put-back, **and** the Hue Light devices keep their stream state:
  `Syncing with the TV (<box name>)`, no flip per flap, and a command is
  answered at once with the known state as during any stream (7.5, D21, L6,
  L53, L68, L87). The lamps are put back to their state from before the sync,
  never to a commanded one, only later. **Departure**, with its reason: for at
  most `KEEP_CAP_S` after a stream stops, the lamps read as syncing while Hue
  reports them idle, because the box keeps its intent and the viewer did not
  stop the sync; it ends when the box says `keeping` false, at the cap or when
  the stream returns. The coordinator adds a note under D21 in
  `docs/c4-lighting-guidelines.md`; no row changes status.
  **Amended 2026-12-05** in its put-back (#602,
  [`syncbox-awake-design.md`](syncbox-awake-design.md) AD9, 10.2, 12; it
  replaces the last word of 2026-12-04): a command to a held lamp is
  refused as before (PB12), and the lamps are put back to their state from
  before the sync, faded over 3 s, whatever was asked of them during the
  sync, from Control4 or Hue; a command given in the sync's last 10 s is
  merged (R8). The keep itself is unchanged, and a cure's stop is kept the
  same way (PB7).
- **Dealer view**: every state the guard holds is visible in a row, and
  nothing happens that the Documentation tab does not say.

## 15. Writers (one per file)

No agent runs `git`; others edit the rest of the checkout at the same time;
each runs `luacheck`, `busted tests`, `python3 tools/lua_limits.py` on its
own files.

| Agent | Files |
|---|---|
| **A** guard | new `src/hue_syncbox/syncbox/guard.lua`, `tests/spec/syncbox_guard_spec.lua` |
| **B** reads and cadence | `src/hue_syncbox/syncbox/state.lua`, `poller.lua`, `tests/spec/syncbox_state_spec.lua`, `syncbox_poller_spec.lua` |
| **C** wirings and programming | `src/hue_syncbox/syncbox/av.lua`, `follow.lua` (the header sentence of rule 2 included), `programming.lua`, `tests/spec/syncbox_av_spec.lua`, `syncbox_follow_spec.lua`, `syncbox_programming_spec.lua` |
| **D** link and bridge | `src/hue_syncbox/syncbox/link.lua`, `src/hue_bridge/bridge/syncboxes.lua`, `entertainment.lua`, `lights.lua`, `tests/spec/syncbox_link_spec.lua`, `syncboxes_spec.lua`, `entertainment_spec.lua`, `lights_spec.lua`, `lights_streaming_spec.lua` |
| **E** driver | `src/hue_syncbox/driver.lua` (including the Sync row, Status and Attention text and the raw text in the persisted rows), `driver.xml`, `syncbox/offers.lua`, `tests/spec/syncbox_driver_spec.lua`, `syncbox_offers_spec.lua`, `tests/fixtures/ledger.lua` (runs after A to D land their interfaces) |
| **F** fakes | `tests/helpers/fake_syncbox.lua`, `tools/fakebox/model.py`, `tests/fixtures/hue_syncbox.lua`, `hue_syncbox.json`, `syncbox_scenarios.json`, `docs/syncbox-behaviour.md` (SB123 to SB129, the step 6 row of table B and section 16), `docs/fakebox-design.md` (section 4's event list: `resync`, `app_stop`), `tests/spec/fake_syncbox_spec.lua`, `syncbox_scenarios_spec.lua`, `tools/tests/test_fakebox_model.py`, `test_fakebox_scenarios.py` |
| **G** probe | `tools/fakebox/conformance.py`, new `tools/fakebox/recorder.py` (the bridge event-stream reader), `tools/tests/test_fakebox_conformance.py`, new `tools/tests/test_fakebox_recorder.py` (step 6 against the Python fake; the rule ids are fixed here; its tests that need F's `resync` event run once F lands) |
| **H** end to end and manuals | `tests/e2e/syncbox_e2e.lua` (also the test of the coordinator's `src/hue_bridge/driver.lua` wiring for `keeping`), `tools/e2e_syncbox.sh`, `src/hue_syncbox/www/documentation.html` (a "Sync that survives HDMI changes" section: what it does, the property and its default, the events, the Apple TV's Match Dynamic Range and Match Frame Rate, Hue's "light state after streaming", what it does not do), `src/hue_bridge/www/documentation.html` (the put-back and label hold), `docs/composer-checklist.md` (the new rows, events, variable, property and the Q10 check), `CHANGELOG.md` (the line in 8); runs `tools/check_doc_tabs.py`; starts after E and F |
| Coordinator | this file, `src/hue_bridge/driver.lua` (the wiring for `keeping`: `ctx.keeping`, `on_keeping`; snippets from D; tested by H's `tests/e2e/syncbox_e2e.lua`), `tools/build.sh`, `CLAUDE.md`, `docs/README.md`, `docs/status.md`, `docs/hdmi-sync-contracts.md` (C1.4, C1.5, C1.7, C1.9, C3, C5), `docs/edge-cases-syncbox.md` and `docs/hdmi-sync-design.md` (the rule-2 sentence; `follow.lua`'s is C's), `docs/c4-lighting-guidelines.md` (the D21 note), integration |

Briefs are self-contained: the doc paths above, Lua 5.1, tabs, the fake C4
runtime, the signatures of 6.2 and the cases of section 12 each agent owns,
and for A, B, C, D and E the instruction to read the two Control4 sources of
section 14. Agents spawn as the coordinator's CLAUDE.md says.

## 16. Order, release and done

1. The contract (this file) on the branch; the PR opened with "Closes
   #586" on the first integrated commit.
2. In parallel, wave 1: agents A, B, C, D, F and G start from the contract
   (the signatures of 6.2 are fixed here, so none waits on another for an
   interface; G's tests that need `resync` run after F). Wave 2:
   E, once A to D land their interfaces. Wave 3: H, once E and F have landed
   (the end-to-end suites need F's `resync` event and E's wiring).
3. The owner's two probe visits (13.2) run whenever he has the time, and
   the coordinator arranges the bridge key if the owner can press the
   bridge's button; otherwise the Debug Mode fallback of 13.0 applies. The
   build uses the constants of 3.4 until then, and the results (13.4) are a
   one-line change each. The rung-6 follow-up waits for the probe. The
   default needs no probe to be safe, so the build ships without it; when
   the results are in the coordinator opens the one `question` issue of
   13.4.
4. `tools/check.sh` (end to end included) and `tools/build.sh` pass; five
   packages build. A dev build is served with `serve_install.py` only for
   hardware tests.
5. **Release.** A prerelease `v2.0-beta.5`, with the CHANGELOG line. It
   changes no `<capabilities>`. If the owner has not yet rebooted the
   controller for beta 4 (the buttons' icons), install beta 5 directly and
   one reboot covers both; the brief names the new events, the variable and
   the properties to read afterwards (Q10).
6. **Done**: the checks pass; on the house, with the box and the real Apple
   TV, each trigger the probe showed evidence-reliable for (13.4), shorter
   than the hold, leaves sync running with no Sync Stopped; each trigger it
   did not (a screensaver start that leaves no sign, say) ends with Sync
   Stopped, the Last Action line and Resume Sync Now offered, never a
   resume; a Hue Sync button press during a hold stops it; the Hue Light
   devices keep "Syncing with the TV" through a hold; and the Diagnostics
   counters read as expected.

## 17. Not in this contract

- **A manual start that never landed** (a person's Start Sync into a
  blackout): left as today, "Not syncing". The same family for `av` and
  `follow` starts is in (3.1, R14).
- **Healing by the box** (`linkAutoSync` on for the routed input) as an
  offered, reversible click: decided by the probe's Q2 and, if offered,
  next to "Let Control4 choose inputs", which turns it off today (V9). Never
  automatic: a box that starts sync by itself would act against Room Off and
  Do not sync (S10).
- **Resuming without evidence by default**: an owner decision (13.4).
- **Persisting the intent** across a Director restart: no (C14, W15).
- **Waking a box** to look for a returning link: never.
- **Telling a screensaver from a film**: the driver cannot see a source's
  UI, so a screensaver is synced as the picture it shows.
- **Several bridges, cameras, standalone boxes** (O2).

## 18. Review log

The two reviews (correctness and attribution: C1 to C20; feasibility and
evidence: F1 to F14) were checked against the code of build 723 before
anything was written. All 34 findings hold as findings; the list below is
what was refined, partly applied or rests on a fact the reviews did not know.
The coordinator's decisions (the safe default, the bounded wait, the held
stream label) are applied as decided.

- **C3**: applied by deleting the evidence, not by the review's alternative
  of comparing `msg.id` with `model.area`: `link.lua` already carries the
  message's area id and the box's own area is the only one it can compare,
  so the guard reads nothing from `AREA`; the message stays a hint to read.
- **C7 and F1**: resolved by the coordinator's decision, not by the reviews'
  wording. The default is evidence-only (section 2); the per-trigger
  evidence test is the review's, with "every flap" at every replay offset and
  `n` reported, because a round has too few flaps for percentages.
- **C16**: applied with one refinement: adopting a sync another app started is
  kept, but only when the plan names that source (3.8), and the default
  policy adds no resume for it.
- **C17**: refined. "Gate 3 must require non-empty specs" would block forever
  on a level that reports no `contentSpecs` at all, so a missing field passes
  and a reported "no signal" blocks.
- **C1**: applied; the trade-off is written (3.3): a start that reverts with
  everything steady is released `probation`, indistinguishable from a
  person's stop.
- **F4**: applied, but the review's fix assumes a bridge key on the VM and
  there is none (13.0). Creating one takes a press of the bridge's link
  button, which the coordinator must arrange; the Debug Mode fallback is
  written in case it cannot be.
- **F5**: dropping `register --twice` leaves SB85 and SB86 (a second press,
  another registration's token) unsettled by this probe; nothing here needs
  them, and the existing step 1 still settles them when run.
- **F6**: the "12 to 20 times Home Assistant's interval" compares 250 ms with
  Home Assistant's 3 s (12 times) and Homebridge's 5 s (20 times); the fix
  (500 ms, backoff at 400 ms) stands either way.
- **F2, F3, F7 to F14, C2, C4 to C6, C8 to C15, C18 to C20**: applied as
  written, with the markers, tables and tests of sections 3 to 15 carrying
  them. C20 is also answered by the note in 13: whether the house driver
  polls the box is unknown, so the probe accounts for it.
- **Found while verifying**: the bridge's label rule (`label_owners`) treats a
  box that reports `syncing` false as labelling nothing, and `stream_label`
  reads only active areas, so holding the label needed both changed
  (7.5, 6.2), and `check_labels` had to include kept areas.

A verifier then checked the revision and found fifteen regressions (R-1 to
R-15):

- **R-1** (gate 3 and nil specs, 3.5): verifier: applied.
- **R-2** (the SUSPENDED intent's fields, 3.1 item 2): verifier: applied.
- **R-3** (Sync Resume Given Up only while interrupted, 3.3 and 6.2):
  verifier: applied.
- **R-4** (rung 6 in the release rows, 3.3): verifier: applied.
- **R-5** (`g:refused`, 6.2): verifier: applied.
- **R-6** (ownership: `lights_streaming_spec.lua` to D, K46 to C, K14 split,
  H's end-to-end test of the bridge wiring; 12 and 15): verifier: applied.
- **R-7** (K41 names all five timers): verifier: applied.
- **R-8** (`BUSY_RELEASE_MS` from the probe, `KEEP_CAP_S` = `HOLD_MS` + 5 s
  = 25 s as shipped; 6.2, 7.5, 13.4, K24): verifier: applied.
- **R-9** (the hold's seconds follow `HOLD_MS`; 1, 8, K6): verifier: applied.
- **R-10** (Sync Interrupted under the opt-in policy, 7.2): verifier:
  applied.
- **R-11** (V3: `tko.retry`'s own callback answers `original` through
  `answer`, checked in `driver.lua`): verifier: applied.
- **R-12** (CHANGELOG: never wakes the box on its own reads): verifier:
  applied.
- **R-13** (the bridge key or the Debug Mode fallback; the rung-6 follow-up,
  16): verifier: applied.
- **R-14** (Last Action for the reasons without a 7.4 row, 3.7): verifier:
  applied.
- **R-15** (provisional holds keep `keeping` 1 with no new row text, 3.2
  and 3.3; G's tests wait for F, 16): verifier: applied.

**Build review (2026-12-03).** Six lens reviewers read the built branch;
each finding was checked by an adversarial verifier. Confirmed and fixed:
B-1 a release left the guard's resume retrying in the queue (3.1, the
`cancel` dependency); B-2 a resume could be written while `wanted()` read
`unknown` (gate 8); B-3 a lamp whose `normal` report reached the bridge
before its area's stop missed the keep (7.5); B-4 a keep whose cap timer
could not be armed never ended (7.5); B-5 (from the end-to-end suite) a
standing Resume Sync Now offer survived "Leave it" (7.4). Refused: the
resume mode falling back to `video` (it needs a model with no mode, which
a sync never has).

## Sources

Public sources named by short id; nothing of Signify's or Snap One's
login-walled documentation is copied here.

- RN: https://www.philips-hue.com/en-us/support/release-notes/philips-hue-play-hdmi-sync-box
- COMPAT: https://www.philips-hue.com/en-us/support/hue-sync-compatibility
- aiohuesyncbox (`models/behavior.py`, `execution.py`, `hdmi.py`, `enums.py`, `errors.py`, `tests/test_compatibility.py`): https://github.com/mvdwetering/aiohuesyncbox
- HA-FORUM, posts 78 to 88, 95, 102, 105 to 107, 120: https://community.home-assistant.io/t/philips-hue-play-hdmi-sync-box-custom-integration/204772
- huesyncbox (Home Assistant) issues 22 and 166: https://github.com/mvdwetering/huesyncbox
- AVForums 8K owners (a search summary; the page refused fetching): https://www.avforums.com/threads/philips-hue-play-hdmi-sync-box-8k.2508459/page-4
- Apple Community threads 254520111 and 256059799 (search summaries): https://discussions.apple.com/thread/254520111
- APPLE-SUP: https://support.apple.com/en-us/102277
- WIKI-HDCP: https://en.wikipedia.org/wiki/HDCP_repeater_bit
- HB-4K: https://hueblog.com/2026/10/12/philips-hue-play-hdmi-sync-box-4k-review/
- The project's own: [`syncbox-api-research.md`](syncbox-api-research.md) (2.12 polling, 2.13 limits, 4 what the box does by itself), [`syncbox-comparables-research.md`](syncbox-comparables-research.md), [`syncbox-wirings-research.md`](syncbox-wirings-research.md), [`syncbox-probes.md`](syncbox-probes.md), [`fakebox-design.md`](fakebox-design.md), [`offline-design.md`](offline-design.md), [`hdmi-sync-stage1-design.md`](hdmi-sync-stage1-design.md) (the put-back), [`composer-remote.md`](composer-remote.md).
