# 2.0 sync box levels: full brightness and intensity once per room session, and the periods removed

The coordinator's contract for issue #603 (part of #514), written on
2026-12-04 against `main` at 59179b7, the commit that holds #602's contract.
Status: **contract, before any code.** It is built after #602 (the sync box
rests awake, [`syncbox-awake-design.md`](syncbox-awake-design.md)) merges, on
a branch cut from `main` then (9.6), so the line numbers below will move. It
closes #603 and #601 and leaves #604 in the backlog. Every builder works
against this text; a change goes through the coordinator.

It builds on the 2.0 design ([`hdmi-sync-design.md`](hdmi-sync-design.md)
5.3), the contracts ([`hdmi-sync-contracts.md`](hdmi-sync-contracts.md) C1.4,
C1.6, C1.9, C3, C4), stage 4, where the periods were designed
([`hdmi-sync-stage4-design.md`](hdmi-sync-stage4-design.md)), the Resume
Guard ([`syncbox-resync-design.md`](syncbox-resync-design.md)), the fakes'
rules ([`syncbox-behaviour.md`](syncbox-behaviour.md)) and #602's contract,
which it does not contradict: after #602 the box rests awake, Room Off only
stops syncing, and nothing but the wake is written at driver start. Two
research notes (an inventory of what goes; the corner cases of a once per
session write) and one critique of both were written on 2026-12-03 and
2026-12-04 as working notes; what they settled is in sections 2 to 5 and 8,
and the coordinator archives them in GitHub Discussions.

**Markers.** [code: file:line] is `main` at 59179b7. [house #598 hh:mm:ss]
and [house #557 Pn] are measurements on the house's box recorded in those
issues; [house 2026-12-03] is the owner's own finding that day. [verified:
SDK file] cites the DriverWorks documentation under `~/c4-tools/reference/`
(prefixes in Sources). SBnn is a rule of `syncbox-behaviour.md` with its own
marker. [assumed] is not measured and not documented. Placeholders: Living
Room, Living Room Sync Box.

## 1. The problem and the owner's decisions

### 1.1 What happened

The time-of-day periods of stage 4 (#568) chose the sync's intensity and
brightness by the clock: Day, Evening (from the project's sunset) and Night,
each with its own values, applied at every sync start and again at each
boundary. On the house the Night period sent the lowest intensity and 70 %
brightness while the room was in use [house #598: the Night boundary at
22:00:01 sent only `intensity` subtle], and #601 found that a period value
changed in Composer waited for the next start or boundary. #603 removes the
periods; #601 ends with them; #604 holds the backlog item for levels that
follow the room's light.

### 1.2 The decisions (owner, 2026-12-03, verbatim)

> "I've noticied the intensity setting coming out of the driver is alway the
> least intense ... I basically never want that level of intensity. either
> max intensity, or one behind that are the only valid options for me. but I
> should be able to change it in the hue app or via programming and have it
> stick. Also The brightness here ... is too low for working in a room. So I
> think we really need to cancel the feature based on time of day and figure
> out a way to key off of amient lighting. Remove all the time of day stuff
> and just go for max brightness and intensity all the time, and then we need
> to put figuring out ambient light reactivity into our backlog."

Asked whether the driver sets the maximum once or never:

> "Set once"

and then, correcting it:

> "not on a new install, I meant on a new invocation. Basically if I turn on
> a video scene, you set it once, and dont touch it again until the next time
> we turn the room on."

### 1.3 What they mean here

| # | Decision | Where |
|---|---|---|
| LD1 | The periods go: the Periods row, Day, Evening and Night Starts, Intensity and Brightness, the sunset look-up from the project's location, the boundary timer, and every place that applies a period at a start or a resume. No property takes their place | section 2 |
| LD2 | When a room turns on and Control4 syncs, the driver writes brightness 200 and the highest intensity, `intense`, one time, for video, game and music | 3.2, 3.3 |
| LD3 | It writes neither again until the room has been off and comes on again. A change from the Hue app, the box or Control4 programming stays for the rest of that session, through source changes, mode changes and a sync resumed after an HDMI resync | 3.5, section 4 |
| LD4 | Levels that follow the room's light are #604's | section 10 |

### 1.4 Facts the rule rests on

| # | Fact | Status |
|---|---|---|
| LF1 | Brightness runs 0 to 200 (100 leaves the picture as it is); the Hue app's slider covers the same range | SB42 [verified per its sources]; the range of the app [house 2026-12-03] |
| LF2 | Intensities are subtle, moderate, high, intense, and the box keeps one per mode (video, game, music); brightness is one value for all modes | [house 2026-12-03]; SB44, SB47; `state.lua` reads one mode's today [code: `syncbox/state.lua:337-341`] |
| LF3 | A bare `{"intensity": i}` sets the current sync mode's, or `lastSyncMode`'s when not syncing | SB44 [verified per its sources; outside sync assumed] |
| LF4 | A mode object (`{"game": {"intensity": i}}`) sets that mode whether it is current or not and changes no mode | SB47 [verified per its sources]; on the house box only the current mode's object is on record, in start PUTs answered 200 [house #598 22:16:46, 22:21:20]; a mode that is not current is LM1 |
| LF5 | One PUT applies the mode objects, then `intensity`, then `brightness` | SB55 [verified in part] |
| LF6 | The box checks a PUT whole: one refused field refuses all of it | SB56 [assumed] |
| LF7 | Today the start PUT carries brightness and the mode's intensity; a boundary PUT carries only what differs | [house #598 21:41:24, 22:00:01]; [code: `driver.lua:1866-1880`, `1902-1938`; `syncbox/av.lua:422-442`] |
| LF8 | The mode's intensity survives the box's own restart of a sync after a resync | [house #598, the box's log: intense before and after 22:10:33 to :40; subtle before and after 22:14:23 to :34] |
| LF9 | A write ends only when a read shows it; otherwise it is sent again every `RETRY_MS` (2 s), up to `TRIES` (4); every waiting write rides every PUT | [code: `syncbox/queue.lua` header, "Confirmation and retries"] |

## 2. What is removed

### 2.1 The removal

| Kind | What goes | Where |
|---|---|---|
| Properties | Periods (STRING, read-only); Day Starts, Evening Starts, Night Starts (STRING); Day, Evening and Night Intensity (LIST); Day, Evening and Night Brightness (RANGED_INTEGER 0 to 200); the comment above them | [code: `driver.xml:281-382`] |
| Driver | `periods = require(...)`, `K.PERIODS`, the `per` local, the periods block (`per.props`, `build`, `settings`, `av_settings`, `fill`, `release`, `source_changed`, `boundary`, `row` and the nine handlers), `per.row()` in `prg.on_read`, `m.periods` in `prg.start` and `prg.stop`, the guard's `"rearmed"` branch that re-applied a period at a resume, av's `period` dependency, programming's `periods` and `period` dependencies | [code: `driver.lua:96, 194-195, 308-309, 1440-1441, 1515, 1809-1972, 2276-2281, 2294, 2306, 2413-2418, 3241, 3290`] |
| Module | `syncbox/periods.lua`, whole: the periods, the sunset from `C4:GetProjectProperty` (no other file calls it), the boundary timer, the holds and their PersistData key `syncbox_period_holds` | [code: `syncbox/periods.lua:1-1006`] |
| Programming | `_periods`, `_release` and the releases at stop, input change and interruption, `_held`, `_period_settings`, `_fill`, `manual` and `_write`'s holds; Start Sync, Set Sync Mode and Apply Sync Settings no longer add levels | [code: `syncbox/programming.lua:340, 547, 579-589, 646-650, 793-858, 897-944, 1063-1073, 1092, 1150, 1182-1242`] |
| av | the period fields of `_queue_mode` and its "refused, retry without them" fallback | [code: `syncbox/av.lua:422-442`] |
| Comments | `follow.lua:72-73` ("until stage 4's periods"), `guard.lua:1436` ("no period fields"), the header of `driver.lua` and of `driver.xml`, Start Sync's `<description>` (the `<name>` stays) | |
| Specs | `tests/spec/syncbox_periods_spec.lua` (whole); the Periods test of `c4_userdata_spec.lua`; the period tests and expectations of `syncbox_driver_spec.lua`, `syncbox_programming_spec.lua`, `syncbox_av_spec.lua`; the periods suite of `tests/e2e/syncbox_e2e.lua` and its names in `tools/e2e_syncbox.sh`; ledger row E24 | 9.3 |
| Documents | the manual's section 7; the unreleased 2.0 periods entry of `CHANGELOG.md` and the Periods sentence of its #593 fix; `README.md`'s time-of-day line; dated pointers in the design, contracts, stage 4, resync and awake documents | 9.4 |

What stays, unchanged: the commands Set Intensity, Next Intensity (its order
is LQ1), Set Brightness, Adjust Brightness and Apply Sync Settings with its
Intensity and Brightness; events 4 Intensity Changed and 5 Brightness
Changed; the variables INTENSITY and BRIGHTNESS; the conditionals
LIST_INTENSITY and NUMBER_BRIGHTNESS; the UI Buttons Sync Brighter, Sync
Dimmer and Sync Intensity and Sync Intensity's four icon states in
`<capabilities>`. `st.av_view` stays (the guard's view uses it) [code:
`driver.lua:2394`].

### 2.2 What an update does to an install that has the values set

- **The rows and their values go.** Properties may be added and removed in
  an update [verified: FUND
  `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`]; that the
  stored value goes with its row is [assumed: `simplify-research-compat.md`
  §5.1 records "row and value gone", seen going from dev to release builds,
  as #602 3.3 relies on]. Even if Director replayed a stored value at late
  init, no handler is left, and `common/dispatch.lua` logs one debug line and
  does nothing [code: `common/dispatch.lua:27-31, 80-84`].
- **The holds key is deleted once** at late init with
  `C4:PersistDeleteValue("syncbox_period_holds")` [verified: API
  `26.5_persistence/_2-PersistDeleteValue.md`, from 2.10.0], and a debug line
  says so. Nothing reads it any more.
- **The box keeps what the last period or person set** until the first
  session write: the next time the room turns on it gets 200 and Intense in
  every mode (3.3). Nothing is written at the update (3.7).
- **No reboot.** Properties and commands live under `<config>`, the
  capabilities directly under `<devicedata>` [verified: XML
  `7_xml_data_hierarchy/_0-header.md`]; no `<capabilities>`, proxy or
  connection changes, so no "Restart Director?" and no controller reboot
  [house: `status.md`, a property-only change installed with no reboot, build
  185]. LM4 confirms it.
- **Programming keeps working.** No command, event, variable or conditional
  is removed or renumbered [verified: FUND `14_.../_2-...md`]. Only Start
  Sync's description text changes, to `Start syncing NAME`; programming
  names commands by `<name>`, which stays [assumed: Composer shows the new
  description on existing lines; LM4]. The house has no programming on the
  box.
- **No one-time Last Action** at the update: nothing stored tells an install
  that had periods from a new one, so it would also show on a fresh install.
  The CHANGELOG and the manual say it.

## 3. The one rule

### 3.1 The session and its record

A **room session** runs from Control4's room turning on to its turning off,
as 3.4 defines the off edge per wiring. A session belongs to one box:
brightness and intensity are the box's state. The module
`syncbox/levels.lua` keeps, per box, one record:

| Field | Meaning |
|---|---|
| `armed` | the session's levels have not been written yet |
| `claims` | the fields Control4's own commands set since the last off edge: `brightness`, and `video`, `game`, `music` for an intensity (4.2) |
| `due` | a Control4 start landed or Follow Room adopted while armed; not persisted |
| `tries` | writes made in this session (at most `TRIES`, 2); not persisted |

`armed` and `claims` are persisted under the PersistData key
`syncbox_levels` with the box's id [verified: API
`26.5_persistence/_4-PersistSetValue.md`, a table is kept], so that a Director
restart in the middle of a film never writes again.

### 3.2 When the levels go

1. **The trigger**, while `armed`:
   - a **Control4 sync start lands**: a write through `tko.set` that starts a
     sync and does not stop one (`starts_sync` and not `stops_sync`
     [code: `driver.lua:1575, 1600`]), with one of the tags below, and a read
     shows it (the queue's ok). A start that lands through a take-over
     counts;
   - or **Follow Room adopts** a sync the box already shows (its own
     auto-sync or the Hue app beat Control4's plan, more likely once the box
     rests awake, #602 AQ5) [code: `syncbox/follow.lua:353-358, 518-519`].

   | Writer | Tag | Counts |
   |---|---|---|
   | av (Director's `SET_INPUT`, Listen behind a receiver, a followed room's source behind a receiver, Resume Sync Now) | `{ kind = "sync" }` | yes |
   | Follow Room (second output) | `"follow:sync:<mode>"` | yes |
   | Programming: Start Sync, Toggle Sync and the Hue Sync button when they start, Set Sync Mode, Apply Sync Settings that starts | `{ kind = "programming", write = "start" \| "mode" \| "apply" }` | yes |
   | The Resume Guard's resume | `{ kind = "guard" }` | no |
   | #602: keep-awake, re-seat, input fix, Get Ready | `keep_awake`, `reseat`, `input_fix` | no |
   | This contract's own write | `{ kind = "levels" }` | no |

2. **The moment.** The trigger makes the record `due`. The write goes at once
   when the queue is idle (`q:idle()`), as it is inside a start's landing
   callback when nothing else waits; otherwise at the first good read after
   which it is idle. Never while the last read shows the box asleep
   (`model.awake` false, #602 4.1): settings applied in power save without a
   wake (SB50) are unmeasured, and #602 keeps every write but the wake away
   from a sleeping box. So the sync runs about 1 to 3 s at the box's old
   levels first (LM6 times it).
3. **Spent.** The record stops being `armed` when the write is queued, or
   when nothing is left to write (3.3). One exception: when #602's `room()`
   reads `"off"` at that moment (programming started the sync with the room
   off, LC16), the write goes and the record stays armed, because the room
   turning on is the next invocation.

The write is queued only when nothing else waits, so it never joins a start,
a wake, an input, #602's writes or another Control4 write already in the
queue: a box that refused a mode object would refuse the whole PUT (LF6) and
the start with it. That is why it goes after the start instead of in it. A
Control4 level command that comes after it may share its PUT (3.3, LC13).

### 3.3 What is written

Computed from the last good read when the write goes:

| Field | Value | Left out when |
|---|---|---|
| `brightness` | `200` | claimed since the last off edge; the read shows 200 |
| `video`, `game`, `music` | `{"intensity": "intense"}` each | that mode is claimed; the read shows it at intense; the read reports no object for that mode (a box that does not report a mode may not take it, LF6) |

The usual body (keys in the box's order, SB55; the encoder decides the
order on the wire [code: `syncbox/queue.lua` header]):

```json
{"video": {"intensity": "intense"}, "game": {"intensity": "intense"}, "music": {"intensity": "intense"}, "brightness": 200}
```

After a dealer's macro set video's intensity to High before the start:

```json
{"game": {"intensity": "intense"}, "music": {"intensity": "intense"}, "brightness": 200}
```

When nothing is left, no PUT goes, the record is spent and a debug line says
`levels: already full`. Nothing else is ever written: no mode, no
`syncActive`, no `backgroundLighting`, no palette.

It goes as **two queue entries** queued in the same call, so they share one
PUT (the queue's 100 ms coalesce): `{ brightness }` with tag `{ kind =
"levels", part = "brightness" }`, and the mode objects with tag `{ kind =
"levels", part = "intensity" }`, both with `opts.once` (3.6). Two entries
because a Control4 Set Brightness in the same moment supersedes only the
brightness part (the queue's latest-wins on a shared key), while a bare
`intensity` shares no key with a mode object and the box applies it after the
mode objects (SB55), so the command wins in the same PUT.

### 3.4 What ends a session (the off edge)

| Wiring | The off edge | Not an off edge |
|---|---|---|
| In line | Director's `OFF` to the box [house #557 P9, P10: Room Off is `DISCONNECT_OUTPUT`, then `OFF` 15 ms later] | `DISCONNECT_OUTPUT` alone (a source that bypasses the box); any stop by Control4, the Hue app or the box |
| Behind a receiver, Follow Room set | the followed room's selected device going to 0 (`room.lua` kind `"off"`, after its 1 s settle) [code: `syncbox/room.lua:131-132, 234-240`] | Director's `OFF`: while the room listens it is not Room Off and music sync goes on (#536) [code: `syncbox/av.lua:574-580`] |
| Behind a receiver, Follow Room None | Director's `OFF` | as in line |
| Second output, Follow Room set | the followed room's kind `"off"` | any stop |
| Second output with Follow Room None, or no wiring known | a Control4 stop that lands: Stop Sync, Toggle Sync or the Hue Sync button when they stop, Apply Sync Settings with Stop, Power Save | the box's or the Hue app's stop. A departure: no other boundary exists here (LC9) |

At the off edge: `armed` true, `claims` cleared, and a levels write still
waiting is cancelled (`q:cancel_kind("levels")` [code:
`syncbox/queue.lua:615-629`]), because the off plan `{"syncActive": false}`
shares no key with it and does not oppose it, so the queue would otherwise
still send it after Room Off. A write already sent stays. One driver hook,
`route.room_off(source)`, calls both #602's `awake:room_off()` and
`levels:room_off(source)`, so the two features share one definition of Room
Off and one measurement of its gap (LM2).

### 3.5 What never re-sends it

Within a session, none of these writes the levels again: a source change (in
line, behind a receiver, Follow Room's new plan); a mode change (a source of
another mode, Set Sync Mode, Apply Sync Settings' Mode); the box's own
restart of a sync after a resync (LF8); the Resume Guard's resume; Resume
Sync Now; Hue Sync off and on, Stop and Start (where the wiring has a room
signal, 3.4); Power Save and Wake from programming; #602's wake, re-seat,
input fix and Get Ready; a wiring change on the box; the box restarting or
losing power; a controller reboot, Director restart or Update Driver.
**FORBIDDEN without a click:** writing the levels again over a change from the
Hue app, the box or programming within the session.

### 3.6 How the write ends

The queue gains one option, `once` (9.2): the entry ends at the first read
after the box's 2xx answer, whatever that read shows, and never rides a
later PUT. Until that read it stays in `q:target()`, so programming's
`effective()` steps from it (4.2). Without an answer (no status, a 5xx) it is
sent again as today.

| End | What follows |
|---|---|
| ok: the first read after the 2xx shows it | Last Action (4.3) |
| `overridden`: that read shows another value (the Hue app or the box changed it in that second) | the value stays; a debug line; never sent again |
| superseded: a Control4 command took the field | the command's value stays (it is also a claim) |
| not landed, not sent, busy | `due` again: one more try at the next idle read; after `TRIES` (2) writes in the session, Last Action and spent |
| refused (code 13 or 15) | no retry (the same PUT gets the same answer [code: `syncbox/queue.lua` header]); Last Action with the box's words; spent. If LM1 fails this is the house's case, and LQ2 decides before the build |
| cancelled (an off edge) | armed by that edge |

### 3.7 Driver start and the record

Nothing is written at driver start (W15, #602 4.7: the wake stays the only
write allowed then). A pending write does not survive a restart.

| When | The record |
|---|---|
| A followed room's baseline, kind `"off"` | armed; claims kept only if the record was already armed (the room was off before the restart), else cleared |
| A followed room's baseline, `"watch"` or `"listen"` | spent: a session runs and is never overridden |
| A followed room's baseline, `"unknown"` | as persisted |
| No room followed, a record for this box | as persisted |
| No record for this box (the first start after the update, a new box) and no room followed | armed, unless the first good read shows the box syncing (then spent) |
| Follow Room set to another room by the dealer | armed, claims cleared; the catch-up start that click brings [code: `syncbox/follow.lua:384-396`] counts as a Control4 start. A plain baseline never calls the hook (#602 4.7 holds) |
| Forget Pairing; a box with another id (B7, B8) | the record goes; the new box follows the "no record" row |
| A wiring change (W22) | kept |

### 3.8 Tags and the driver's hooks

| Hook | With `{ kind = "levels" }` |
|---|---|
| The guard's `written` and `landed` | ignored, listed with the guard's own kind and #602's three (it already ignores writes of numbers only [code: `syncbox/guard.lua:785-789`]; the list makes it explicit) |
| `tko.set`'s cancel of a take-over in progress | does not apply: the levels never end a take-over [code: `driver.lua:1615-1617` cancels for any write today] |
| `tko.set`'s `st.own_start` | untouched (no start, no stop, no input) [code: `driver.lua:1623-1628`] |
| The levels trigger itself | a levels write is not a start |
| #602's keep-awake gate 4 ("no Control4 write waiting") | a waiting levels write holds the wake back for about a second; harmless |
| Programming | it does not hear the write as its own; the reads that show it set the variables and fire the events (4.3) |

## 4. What stays the owner's

### 4.1 People and apps

- **The Hue app, the box, the Hue Sync app:** any change after the levels
  landed stays for the session (3.5), including one made between the 2xx and
  the confirming read (3.6). A change made after the room turned on but
  before the levels reach the box (about 1 to 5 s) is overwritten: the
  driver cannot see it in time (LC11). A change made while the room is off is
  overwritten at the next room-on, which is the owner's "set it once" per
  invocation.
- **Nothing replaces the periods.** A dealer who wants levels by the clock
  programs them: When Sync Started, a time condition, Set Intensity or Set
  Brightness. Control4's command wins (4.2).

### 4.2 Programming and the Watch-menu buttons

- **Claims.** Set Intensity, Next Intensity, Set Brightness, Adjust
  Brightness, Apply Sync Settings with an Intensity or a Brightness, and the
  Watch-menu buttons (Sync Brighter, Sync Dimmer, Sync Intensity run Adjust
  Brightness and Next Intensity [code: `syncbox/programming.lua:200-205`])
  claim their field from the last off edge on: `brightness`, or the
  intensity of the mode the box puts it on (the mode the write names, else
  the mode it syncs or a waiting start names, else `lastSyncMode`, LF3; when
  none is known, all three). Programming calls `deps.claim(field, mode)`
  where it called the periods' hold. A claim made while the room is off
  carries into the next session, so a dealer's evening schedule is kept; a
  claim ends only at the next off edge, never at a source or mode change.
- **No command adds levels.** Start Sync sends `{"syncActive": true}` only,
  Set Sync Mode `{"mode": m}` only, Apply Sync Settings exactly its
  parameters. Today's carry of a held intensity into a new mode goes [code:
  `syncbox/programming.lua:839-858`].
- **The first second.** `effective()` reads the mode object of a waiting or
  unconfirmed levels write for its mode before `intensity` [code:
  `syncbox/programming.lua:747-781`], so Next Intensity and the buttons
  pressed just after Room On step from Intense and 200, not from the old
  read. Sync Brighter at 200 changes nothing (Adjust Brightness clamps at
  200 [code: `syncbox/programming.lua:1123-1133`]); the manual says so.
- **Next Intensity's order** is LQ1.

### 4.3 Variables, events, icons and texts

| Item | With the levels |
|---|---|
| INTENSITY (the current or last sync mode's), BRIGHTNESS | set by the read that shows the write; a mode that is not current changes no variable |
| Events 4 Intensity Changed, 5 Brightness Changed | fire once at that read, the variable set first (C1.9); nothing fires when the values were already full. **FORBIDDEN** to suppress them for the driver's own write |
| Conditionals LIST_INTENSITY, NUMBER_BRIGHTNESS | follow the variables |
| Sync Intensity's icon (UI Button 5005) | follows INTENSITY; its four states are unchanged [verified: UIB `106_ui_button_protocol_notifications/_1-ICONCHANGED.md`] |
| The Sync row | `Video, intense, brightness 200 %` from the reads, as today |
| Last Action, landed | `Sync set to full for this session: brightness 200 %, intensity Intense (video, game, music)`, listing only what was sent, and `; kept Control4's brightness` or `; kept Control4's video intensity` for a claim. Not written when nothing was sent |
| Last Action, failed | `Full sync brightness and intensity did not reach the box (<why>); it keeps its own until the room next turns on` |
| Last Action, refused | `The box refused full sync brightness and intensity (<the box's words>); it keeps its own until the room next turns on` |
| New rows, properties, events, commands, variables, conditionals | none |

## 5. Corner cases

Classes: **AUTOMATIC** (done and said), **OFFERED** (one click accepts),
**FORBIDDEN** (never without a click), none.

| # | Case | What the driver does | Class |
|---|---|---|---|
| LC1 | Room On to a source through the box; the first Control4 start lands (any wiring; video, game or music, Listen included) | one levels PUT (3.3); Last Action | AUTOMATIC |
| LC2 | Second output: the box's auto-sync or the Hue app already syncs what Follow Room plans | adopted, no start PUT; the levels PUT anyway | AUTOMATIC |
| LC3 | In line: the doubled `ON`, `CONNECT_OUTPUT`, `SET_INPUT` burst 10 to 18 ms apart [house #557 P9] | one session; the second start finds the record spent or due | none |
| LC4 | Room On to a Do not sync source, or one that bypasses the box | armed, nothing written; the first Control4 start in the session writes | none, then AUTOMATIC |
| LC5 | Source change within the session | nothing | none; re-sending FORBIDDEN |
| LC6 | Mode change within the session | nothing; each mode keeps the session's Intense or a person's choice | none |
| LC7 | HDMI resync: the box's own restart of the sync, the guard's resume | nothing (LF8) | none |
| LC8 | Hue Sync off and on, Stop and Start, Resume Sync Now, where the wiring has a room signal | nothing | none |
| LC9 | Second output with Follow Room None (or no wiring known): a Control4 stop, then a start | the levels again: the stop is the off edge there, as no other boundary exists. A departure, written in the manual | AUTOMATIC |
| LC10 | The Hue app, the box or the Hue Sync app changes a level after the levels landed, or between the 2xx and the confirming read | stays for the session (3.6) | re-applying FORBIDDEN |
| LC11 | The Hue app changes a level after Room On, before the levels reach the box | overwritten; the manual says so | AUTOMATIC |
| LC12 | A Control4 level command since the last off edge: a macro "Watch; Set Intensity High", programming on Sync Started, a schedule while the room is off | claimed: the levels leave that field or mode out | AUTOMATIC |
| LC13 | A Control4 level command while the levels wait in the queue | supersedes the brightness part, or wins in the same PUT for the intensity (SB55); also a claim | AUTOMATIC |
| LC14 | Sync Brighter, Sync Dimmer, Sync Intensity right after Room On | step from the session's values (4.2) | AUTOMATIC |
| LC15 | The Hue app, the Hue Sync app or the box's auto-sync starts a sync while the room is off | nothing; #602 AQ5 reports it | writing FORBIDDEN |
| LC16 | Programming starts sync while the room is off (a keypad's Hue Sync) | the levels once; the record stays armed for the room's next on | AUTOMATIC |
| LC17 | Room Off (3.4) | armed, claims cleared, a waiting write cancelled | AUTOMATIC |
| LC18 | Room on and off within a second | the waiting write cancelled; one already sent stays | AUTOMATIC |
| LC19 | Behind a receiver, `OFF` while the room listens (#536) | not an off edge; the music sync that goes on writes nothing | none |
| LC20 | In line: Room Off while the room watches a source that bypasses the box | if `OFF` does not reach the box (LM2), the record stays spent and the next room-on writes nothing; the box keeps the last session's values (full, or a person's). Accepted: a missing write rather than an unwanted one; the box never re-arms at a bare `DISCONNECT_OUTPUT` | none |
| LC21 | Controller reboot, Director restart, Update Driver within a session | nothing; 3.7's rows | none; any write at start FORBIDDEN |
| LC22 | Driver start with the followed room off | armed; nothing sent | none |
| LC23 | The first start after the update | 3.7: the baseline, else armed unless the box syncs | none |
| LC24 | The box unreachable at Room On (offline, refused, TLS) | no start lands; when it answers and a Control4 start lands or Follow Room adopts, the levels go if still armed | AUTOMATIC once |
| LC25 | The levels write not landed, not sent or busy | one more try, then Last Action | AUTOMATIC, bounded |
| LC26 | The levels write refused (a box that will not take a mode object) | no retry; Last Action; LM1 and LQ2 settle the house before the build | AUTOMATIC report |
| LC27 | Already full, or a mode the read does not report | no PUT, or that mode left out | none |
| LC28 | Another app streams the area; a take-over | the levels follow the start that lands through the take-over and never cancel it; a levels-only PUT gets no code 16 [assumed] | AUTOMATIC |
| LC29 | #602's wake, re-seat, input fix, Get Ready; a sleep and wake while the room is on | nothing: their tags never trigger | none |
| LC30 | The box restarts or loses power within a session | nothing; if LM3 shows it lost its levels, it keeps what it has until the next room-on | putting them back FORBIDDEN |
| LC31 | Follow Room set to another room by the dealer | armed, claims cleared; its catch-up start writes (the dealer's click) | AUTOMATIC |
| LC32 | Forget Pairing; the box replaced (B7, B8) | the record goes; the new box starts as LC23 | AUTOMATIC |
| LC33 | A wiring change on the box (W22) | kept | none |
| LC34 | Two boxes in one room; one box in two rooms' paths (C12) | one record per box id; each box once per its own session | AUTOMATIC |
| LC35 | An install updated with the periods set | rows and values gone [assumed]; the holds key deleted; the next room-on writes full (2.2) | AUTOMATIC |
| LC36 | Per-room, per-source or per-mode levels, a level property, any clock, ambient light | not here (#604) | FORBIDDEN in this change |

## 6. Control4 guidelines

No lighting rule of [`c4-lighting-guidelines.md`](c4-lighting-guidelines.md)
is touched: the sync box is an AV switch whose UI Buttons stay in the Watch
menu (L58), the lamps a sync streams stay under D21, and L79 is met because
only properties are removed [verified: FUND
`14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`].

## 7. Measurements

Each takes about a minute or less. "VM probe" is a one-off VM script under a
registration the coordinator holds (as on 2026-12-03) or an opt-in step of
`tools/fakebox/conformance.py`, never a shipped driver feature, and it
restores every value it read first; "Composer" is the Windows Composer
session ([`composer-remote.md`](composer-remote.md)); "owner" is the owner's
hands or eyes, one step at a time.

| # | When | What | Who | Time | Decides |
|---|---|---|---|---|---|
| LM1 | **before agent B's mode-object code** | while video syncs: read; PUT `{"game": {"intensity": "intense"}, "music": {"intensity": "intense"}, "brightness": 200}`; read: game and music Intense, video's unchanged, mode video, still syncing. Then in passthrough `{"video": {"intensity": "intense"}}` alone; read. Restore. (Not conformance's whole `settings` check, which also writes `behavior`, against #602's AQ1) | VM probe | 30 s | SB47 on the house box; whether one PUT carries all three modes; LQ2 |
| LM2 | during the build, a `--dev` build paired with the fake box in a scratch in-line room, as #557 P9 ran | a source through the box, a source that bypasses it, then Room Off: does `OFF` reach the box? | Composer | 1 min | LC20; #602's in-line `room()` has the same gap, so one run serves both |
| LM3 | with #602's AM13 and AM2 | add brightness and the three intensities to the reads before and after the box's restart and a power save and wake | VM probe | +0 | LC30 |
| LM4 | after the install of the beta | the ten rows gone and the rest in order; no "Restart Director?"; Driver Version; Start Sync's new description in programming; no Lua error at late init and the holds-key line in the log | Composer | 2 x 1 min | 2.2's assumed rows |
| LM5 | after the install | (1) Room Off; brightness 50 and Subtle in the Hue app. (2) Room On to a synced source: the Sync row `Video, intense, brightness 200 %` and the Last Action line. (3) Brightness 150 in the Hue app: it stays. (4) Another source through the box: still 150. (5) Room Off, then Room On: 200 again | owner, the Composer session reading the rows | 5 x under 1 min | done (9.6) |
| LM6 | with #602's AM7 | the time from the room's change to the levels PUT, and whether it was started or adopted | owner and Composer's log | +0 | the 1 to 3 s at old levels (3.2) |

## 8. Questions for the owner

The coordinator puts these in the `question` issue, the recommended option
first.

- **LQ1. The Sync Intensity button and Next Intensity: which way should they
  step?** **Recommended: step down, Intense, High, Moderate, Subtle, then
  Intense again (a value not known gives Intense), so one press from the
  session's Intense gives High, the "one behind" you named.** Today one
  press from Intense gives Subtle [code: `syncbox/programming.lua:1106-1111`],
  the level you never want. The command keeps its name and id; its
  description changes, and every house gets the new order. Alternative:
  keep today's order, Subtle, Moderate, High, Intense, Subtle.
- **LQ2. Asked only if LM1 shows the box will not set a mode it is not in.**
  **Recommended: each mode gets Intense at its first Control4 sync of the
  session (the start's own mode only, with brightness 200 at the first), so
  a later switch to a console still finds game at Intense.** That costs one
  write at a mode change, once per mode per session. Alternative: only the
  mode the room starts in gets Intense; a later mode keeps whatever the box
  holds, which may be a period's old Subtle.

**Settled here, not asked** (each from the owner's own words or the project's
rules):

- No property: no "Leave as they are", no level picker ("just go for max
  brightness and intensity all the time"); #604 decides levels, and a
  property can be added later [verified: FUND `14_.../_2-...md`].
- All three modes in one write, not only the starting mode ("max ... all the
  time"); a music (Listen) start counts.
- A change to a mode's intensity is that mode's only; nothing is written at a
  mode change ("dont touch it again").
- Only Control4's own commands claim, from the last off edge; a Hue-app
  change before the levels land is overwritten (LC11). Reads are never
  compared to guess a person's intent: that was the holds machinery.
- Programming's Start Sync while the room is off writes and does not spend
  the next room-on (LC16).
- The levels go after the start lands, not inside its PUT (3.2).
- No rewrite after the box restarts (LC30); no fallback write after a refusal
  unless LM1 fails (LQ2).
- In line, Room Off after a bypass source: measured (LM2), and the residue
  accepted if confirmed (LC20).
- Two older defects found on the way go to their own issues, not this one:
  a level command superseding a start entry that waits for its confirming
  read, which also leaves the guard unarmed [code:
  `syncbox/queue.lua:383-409`, `syncbox/guard.lua:848-860`] (after #603 only
  Apply Sync Settings with Start plus a level still carries both); and a bare
  `intensity` sent before a start #602's pre-flight holds lands on
  `lastSyncMode`'s (LF3).

## 9. Implementation split

### 9.1 Writers (one per file)

The branch is cut from `main` after #602 merges (9.6). No agent runs `git`;
others edit the rest of the checkout at the same time. Each runs `luacheck`
on its files, `busted` on its specs and `python3 tools/lua_limits.py`.
Conventions: Lua 5.1, tabs, `.luacheckrc`, busted style, the fake C4 runtime
(`tests/helpers/fake_c4.lua`), the fake box (`tests/helpers/fake_syncbox.lua`),
placeholders only. Every brief names this file, #602's contract and
`syncbox-behaviour.md` SB42 to SB57.

| Agent | Wave | Files |
|---|---|---|
| **A** levels | 1 | new `src/hue_syncbox/syncbox/levels.lua`, new `tests/spec/syncbox_levels_spec.lua` |
| **B** queue and state | 1 | `src/hue_syncbox/syncbox/queue.lua`, `state.lua`; `tests/spec/syncbox_queue_spec.lua`, `syncbox_state_spec.lua`. The fakes already apply all three mode objects of one PUT [code: `tests/helpers/fake_syncbox.lua:949-958`, `tools/fakebox/model.py:736-741`], so they are not edited; should LM1 contradict SB47, B also owns them with `tests/spec/fake_syncbox_spec.lua` and `tools/tests/test_fakebox_model.py` |
| **C** programming | 1 | `src/hue_syncbox/syncbox/programming.lua`, `tests/spec/syncbox_programming_spec.lua` |
| **D** routing and guard | 1 | `src/hue_syncbox/syncbox/av.lua`, `follow.lua` (its header comment only), `guard.lua` (the `levels` kind and the comment at 1436); `tests/spec/syncbox_av_spec.lua`, `syncbox_guard_spec.lua` |
| **F** manual and owner documents | 1 | `src/hue_syncbox/www/documentation.html`, `docs/composer-checklist.md` (a section after #602's V), `CHANGELOG.md`, `README.md` (its time-of-day line); runs `tools/check_doc_tabs.py` and `tools/check_links.py` |
| **E** end to end | 2, after A to D land | `tests/e2e/syncbox_e2e.lua`, `tools/e2e_syncbox.sh` |
| **Coordinator** | | this file; `src/hue_syncbox/driver.lua`, `src/hue_syncbox/driver.xml`, `tests/spec/syncbox_driver_spec.lua`, `tests/fixtures/ledger.lua` (E24); deleting `src/hue_syncbox/syncbox/periods.lua` and `tests/spec/syncbox_periods_spec.lua`; `tests/spec/c4_userdata_spec.lua`, `tests/helpers/fake_c4.lua` (its comment naming `periods.lua`; the fake `GetProjectProperty` stays for the e2e helper); `docs/README.md`, `docs/status.md`, `docs/syncbox-behaviour.md` (SB47's marker after LM1); the pointers of 9.4; `tools/build.sh` and `CLAUDE.md` (no change expected); integration |

### 9.2 Signatures (fixed here)

```
-- syncbox/levels.lua (A)
l = levels.new{ now, log, persist_get, persist_set,
                box_id,      -- () -> the paired box's id, or nil
                send,        -- (fields, tag, cb, opts) -> through tko.set; tag { kind = "levels",
                             --    part = "brightness" | "intensity" }, opts { once = true }
                cancel,      -- (kind) -> q:cancel_kind(kind)
                idle,        -- () -> q:idle()
                room,        -- () -> "off" | "on" | "bypass" | "unknown": #602's helper
                notify }     -- ("say", text): Last Action
l:baseline(kind)             -- a followed room's first state (3.7)
l:first_read(model)          -- the first good read of a box with no record (3.7)
l:room_off(source)           -- an off edge (3.4); source "director" | "room" | "stop"
l:followed()                 -- Follow Room set to another room by the dealer
l:started(origin)            -- a Control4 start landed ("av", "follow", "programming"), or "adopt"
l:claim(field, mode)         -- "brightness"; or "intensity" with "video" | "game" | "music" | nil (all)
l:observe(model)             -- every good read, after the queue: sends when due and idle (3.2)
l:status() -> { armed, due, claims, tries, last }
l:reset(why)                 -- Forget Pairing, another box id
levels.BRIGHTNESS = 200; levels.INTENSITY = "intense"; levels.MODES = { "video", "game", "music" }
levels.KEY = "syncbox_levels"; levels.OLD_KEY = "syncbox_period_holds"; levels.TRIES = 2

-- syncbox/queue.lua (B)
q:set(fields, tag, cb, opts) -- opts.once (3.6): ends at the first read after a 2xx, ok or
                             --    queue.OVERRIDDEN ("overridden"); never in a later PUT; without
                             --    an answer, retried as today
-- fields video, game, music: { intensity = "subtle" | "moderate" | "high" | "intense" } and nothing
-- else; compared by content, not by reference; in the body at their place in queue.ORDER; an
-- `intensity` for the same mode in the same body wins; shown by model.intensities

-- syncbox/state.lua (B)
model.intensities = { video = i, game = i, music = i }   -- each nil when the read lacks the object;
                                                         -- model.intensity unchanged

-- syncbox/programming.lua (C)
deps.claim(field, mode)      -- in place of the periods' hold; deps.periods and deps.period go
-- effective(): a target's mode object for the effective mode before t.intensity (4.2)
-- C.next_intensity: LQ1's order

-- syncbox/av.lua (D): deps.period goes; _queue_mode queues { mode, syncActive = true } only
-- syncbox/guard.lua (D): tag kind "levels" ignored by written and landed
```

The driver (coordinator): `tko.set(q, fields, tag, cb, opts)` passes `opts`
on and exempts `levels` from the take-over cancel; its landing hook calls
`m.levels:started(origin)` for the tags of 3.2; follow's `adopt` dependency
calls it with `"adopt"`; `route.room_off(source)` (3.4) calls #602's awake
and the levels; `route.on_read` calls `m.levels:observe(model)` after the
queue; a programming stop that lands calls `route.room_off("stop")` only on
the wirings of 3.4's last row; the room's baseline calls `l:baseline`,
`fr.apply` on a dealer's change calls `l:followed`, `route.forget` and a new
box id call `l:reset`; late init deletes `levels.OLD_KEY` once. Every entry is
pcall-wrapped: a failure logs and never breaks a read or a write.
`driver.lua` loses the periods block, which keeps it well within
[`driver-locals-design.md`](driver-locals-design.md)'s limits.

### 9.3 Specs

**Removed:** `tests/spec/syncbox_periods_spec.lua` (whole); the Periods test
of `tests/spec/c4_userdata_spec.lua`; in `syncbox_driver_spec.lua` the period
defaults, the property order's ten names, `describe("the periods")`, K15's,
K20's and K50's period assertions, and the "high, 100 %" starts that came
from Day; in `syncbox_programming_spec.lua` `stub_periods`, the holds
through a resync, Start Sync with the period, the "manual changes" block; in
`syncbox_av_spec.lua` the period fields on `SET_INPUT` and Resume Sync Now;
the periods suite of `tests/e2e/syncbox_e2e.lua` and `S4.project`'s
`location` option. Ledger E24 is replaced by a row with gate `{ "auto" }`
whose proof is the driver spec's "sets full brightness and intensity once per
room session".

**Added (examples, not a limit):**

- **A:** armed, a start lands, one write with 3.3's body; a second start,
  a source change, a mode change and a guard resume write nothing; each off
  edge re-arms and cancels a waiting write; claims leave out brightness or one
  mode; nothing left gives no PUT; a mode the read lacks is left out; not
  landed gives one more try, then Last Action; refused and overridden are
  never retried; `room()` "off" keeps the record armed; 3.7's rows; the
  record per box id survives a restart and ignores another id.
- **B:** mode objects valid only as `{ intensity }`; the body order; a bare
  `intensity` for the current mode wins over its mode object in one PUT;
  `once` ends ok or `overridden` at the first read after a 2xx, is left out of
  a later PUT, and is retried without an answer; `cancel_kind("levels")`;
  `model.intensities` for every combination.
- **C:** Start Sync sends `{syncActive=true}` only and Set Sync Mode `{mode}`
  only; each level command claims its field and the right mode; Start, Stop,
  Toggle and Mode claim nothing; Next Intensity right after the levels steps
  from Intense; LQ1's order; no periods dependency is left.
- **D:** `SET_INPUT`, Listen and Resume Sync Now queue `{mode, syncActive}`
  with no level fields in each wiring; the guard ignores `levels`.
- **Coordinator (driver spec):** the ten rows gone; one levels PUT after Room
  On in each wiring, with the fakes; nothing at a source change, a mode
  change, the guard's resume, or Toggle off and on with a room; in line
  `OFF` re-arms; behind a receiver `OFF` while the room listens does not;
  second output with Follow Room None, a Control4 stop re-arms; adopt sends;
  a macro's Set Intensity before the start is kept; the holds key deleted at
  late init; nothing written at driver start; a take-over is not cancelled by
  a levels write.
- **E:** a levels suite in place of the periods suite: Room On gives 200 and
  Intense in all three modes; a change made on the box holds through a source
  change and a resync; Room Off and On gives full again. The programming and
  buttons suites expect Intense and 200 after Room On, and Sync Brighter
  clamps at 200.

### 9.4 Documents

- **The manual** (agent F): section 7 becomes "7. Intensity and brightness"
  with a new anchor and its contents link (the links check reads anchors in
  Documentation tabs): full once per room session, what stays the owner's,
  the claim rule, LC9's departure, LC11's residue, Sync Brighter at 200, how a
  dealer programs levels by the clock; and the period words in sections 1,
  5, 6, 9, 10 and 15.
- **`docs/composer-checklist.md`** (agent F): a section after #602's V with
  LM4 and LM5.
- **Dated pointers** (coordinator), history kept as written:
  `hdmi-sync-design.md` 5.3 and the O5 quote; `hdmi-sync-contracts.md` C1.4
  (the rows), C1.6 (Next Intensity, Start Sync), C1.9 ("Manual and scheduled
  values"), C3 (the periods module and the sunset paragraph), C4 (the
  `SET_INPUT` row's period intensity); `hdmi-sync-stage4-design.md` §1.3 and
  §4; `syncbox-resync-design.md` 3.6, 7.6, S13, K15, K20, K44;
  `syncbox-awake-design.md` 7.5's `per.fill` row, 7.6's "Periods and holds"
  and 16.1's `periods.lua` comments (moot once this lands); optional history
  pointers in `syncbox-wirings-research.md`, `hdmi-sync-stage2-design.md`,
  `hdmi-sync-stage3-design.md`.
- **`docs/status.md`** ("Now") and **`docs/README.md`**: this file in the
  index of `docs/`, not on the front page (a design contract).

### 9.5 The CHANGELOG line

Under `## Unreleased` (agent F). The unreleased 2.0 entry that introduced the
periods is removed, and the #593 fix loses "The same cause made Periods
read ..." (both unreleased, so edited in place, as #602 does). The
coordinator adjusts the last sentence to LQ1's answer:

```markdown
- The Hue Sync Box no longer sets the sync's intensity and brightness by the
  time of day: the Day, Evening and Night periods, their nine properties,
  the Periods row and the sunset look-up are gone. Instead, each time a room
  turns on and Control4 starts syncing (or finds the box already syncing
  what the room plays), the box gets full brightness (200 %) and the most
  intense setting in video, game and music, once. A change made in the Hue
  app, on the box or by Control4 programming then stays until the room turns
  off, through source and mode changes and HDMI resyncs, and a level that
  Control4 programming set since the room last turned off is never
  overwritten. On a receiver's second output with Follow Room set to None,
  where the driver cannot see the room, a Control4 stop ends the session
  instead. Next Intensity and the Sync Intensity button now step down:
  Intense, High, Moderate, Subtle (#603).
```

### 9.6 Order against #602, release and done

1. **Now, with no build** (coordinator, under the owner's standing
   approval): the Windows session sets the house's six period Intensity and
   Brightness rows to Intense and 200. A boundary then sends nothing (it sends
   only what differs, LF7), so the house gets the maximum at every start
   until #603 ships. Retitle #603 (its title still says "never overrides").
2. **#602 merges first.** It edits `av.lua`, `follow.lua`, `programming.lua`,
   `queue.lua`, `state.lua`, `guard.lua`, `driver.lua`, `driver.xml`, the
   manual, the checklist and the CHANGELOG, the same files as here; building
   both at once would give every file two writers. #602's agent B edits only
   comments in `periods.lua`, which #603 then deletes.
3. **LM1** before agent B writes the mode-object code; if it fails, LQ2 is
   asked and 3.3 is amended before the wave starts.
4. Branch `feature/levels-603` from `main` after #602's merge; the PR carries
   "Closes #603" and "Closes #601" from its first integrated commit. Wave 1:
   A, B, C, D, F at once (9.2 fixes every interface); wave 2: E. The
   coordinator integrates `driver.lua` and `driver.xml` meanwhile.
5. `tools/check.sh` (end to end included) and `tools/build.sh` pass; five
   packages build.
6. **Release:** the next 2.0 prerelease with 9.5's line. No `<capabilities>`,
   proxy or connection change, so no controller reboot [assumed: LM4].
7. **Done** on the house: LM4 and LM5 pass; the Sync row reads Intense and
   200 after Room On; a Hue-app change survives a source change; Room Off and
   On sets full again.

## 10. Out of scope

- **Levels that follow the room's light** (#604): what can measure it (a Hue
  motion sensor's light level, a Control4 light sensor, the room's lights),
  how a level maps to brightness and intensity, and its own corner cases. No
  code until that contract exists.
- A property for the session's levels, per-room, per-source or per-mode
  levels, or any clock (LC36).
- `backgroundLighting`, the music palette, presets.
- The two older defects of section 8, each in its own issue.
- Writing the levels before the start or inside its PUT (3.2); a later change
  may do it once LM1 holds and LM6 shows the delay matters.

## Sources

Prefixes for the DriverWorks documentation under `~/c4-tools/reference/`
(read for reference only; nothing is copied here): **API**
`docs-driverworks-api/source/includes/`; **FUND**
`docs-driverworks-fundamentals/source/includes/`; **XML**
`docs-driverworks-xml/source/includes/`; **UIB**
`docs-driverworks-proxyprotocol-uibutton/source/includes/`.

| Claim | Source | Status |
|---|---|---|
| Properties may be added and removed in an update; events, commands and variables must not be removed or renumbered | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md` | verified |
| `PersistDeleteValue` removes a key, from 2.10.0 | API `26.5_persistence/_2-PersistDeleteValue.md` | verified |
| `PersistSetValue` keeps a table | API `26.5_persistence/_4-PersistSetValue.md` | verified |
| Properties, commands and conditionals sit in `<config>`, capabilities directly in `<devicedata>` | XML `7_xml_data_hierarchy/_0-header.md` | verified |
| A UI Button's icon state is set by its notification; the states are declared once | UIB `106_ui_button_protocol_notifications/_1-ICONCHANGED.md` | verified |
| A removed property's row and value go away after an update | `simplify-research-compat.md` §5.1 | [assumed: seen dev to release; not documented] |

No DriverWorks call is used beyond `C4:PersistDeleteValue` and those the
driver already makes. The box's fields come from the project's own rules
([`syncbox-behaviour.md`](syncbox-behaviour.md)); nothing of Signify's
login-walled documentation is used.

The project's own: [`hdmi-sync-design.md`](hdmi-sync-design.md),
[`hdmi-sync-contracts.md`](hdmi-sync-contracts.md),
[`hdmi-sync-stage4-design.md`](hdmi-sync-stage4-design.md),
[`syncbox-resync-design.md`](syncbox-resync-design.md),
[`syncbox-awake-design.md`](syncbox-awake-design.md),
[`syncbox-behaviour.md`](syncbox-behaviour.md),
[`edge-cases-syncbox.md`](edge-cases-syncbox.md),
[`syncbox-wirings-research.md`](syncbox-wirings-research.md),
[`simplify-research-compat.md`](simplify-research-compat.md),
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md),
[`driver-locals-design.md`](driver-locals-design.md),
[`composer-remote.md`](composer-remote.md),
[`composer-checklist.md`](composer-checklist.md); issues #514, #557, #568,
#598, #601, #602, #603, #604.
