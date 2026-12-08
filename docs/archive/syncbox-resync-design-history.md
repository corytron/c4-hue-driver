# syncbox-resync-design: history

Sections moved out of [`syncbox-resync-design.md`](../syncbox-resync-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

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
| V8 | The bridge puts lamps back `RESTORE_AFTER_S` = 3 s after the last lamp of an area stops streaming, and a stream that starts again cancels it; `HUE_SYNCBOX_STATE` carries `syncing` and feeds the W10 guard and the stream label (`label_owners`: a box that reports `syncing` false labels nothing); the lamps' `streaming` is the lamp model's flag that the command guard, the zone lights and the scenes read | `hue_bridge/bridge/entertainment.lua` `transition`, `check_restores`, `stream_label`; `bridge/syncboxes.lua` `state`, `label_owners`; `bridge/lights.lua` `is_streaming`; `bridge/zone_lights.lua` `stream_view`. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) AD9, 10.2 PB3, PB3b; and 2026-12-05): the put-back always sends every lamp that streamed its state from before the sync, faded over 3 s (a command given in the sync's last 10 s merged, R8; the last word of 2026-12-04 withdrawn), not only where Hue's view differs; the wait is 3 s where a bound box names the area, 12 s otherwise |
| V9 | "Let Control4 choose inputs" writes `linkAutoSync` 0 | `syncbox/offers.lua` `PER_INPUT`. **Superseded 2026-12-04** (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) AD10, 4.9): the choice is gone; `syncbox/own.lua` writes `linkAutoSync` 0 by itself, except on a second output with Follow Room None (N4) |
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
| Q14 | On a receiver input change made by Control4, which moves first: the room's variables or the box's link? (Probes P8 to P12 of [`syncbox-probes.md`](../syncbox-probes.md) have no results yet, and the behind-receiver wiring is unprobed) | The design is safe in either order (R4); the order decides only whether one extra start in the old source's mode can happen |

SDK facts used: the UI Button proxy's `ICON_CHANGED` notification (UIB
`106_ui_button_protocol_notifications/_1-ICONCHANGED.md`, as stage 4 uses
it); the AV switch's unsolicited-notification rule (K2 in
`edge-cases-syncbox.md`): the guard sends no proxy notification of its own.

## 13. The real-box probe and the owner's hands

Run from the VM as `hands --step 6` of
[`tools/fakebox/conformance.py`](../../tools/fakebox/conformance.py) (the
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
([`composer-remote.md`](../composer-remote.md)): while the build-723 driver is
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
