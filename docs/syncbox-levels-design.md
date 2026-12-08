# 2.0 sync box levels: full brightness and intensity once per room session, and the periods removed

**Current sections** (a section marked *archived* keeps only a pointer; its history is in the archive file [`archive/syncbox-levels-design-history.md`](archive/syncbox-levels-design-history.md)):

1. [1. The problem and the owner's decisions](#1-the-problem-and-the-owners-decisions)
2. [2. What is removed](#2-what-is-removed) *(archived)*
3. [3. The one rule](#3-the-one-rule)
4. [4. What stays the owner's](#4-what-stays-the-owners)
5. [5. Corner cases](#5-corner-cases)
6. [6. Control4 guidelines](#6-control4-guidelines)
7. [7. Measurements](#7-measurements) *(archived)*
8. [8. Decisions on the questions](#8-decisions-on-the-questions)
9. [9. Implementation split](#9-implementation-split) *(archived)*
10. [10. Out of scope](#10-out-of-scope)
11. [Sources](#sources)


The coordinator's contract for issue #603 (part of #514). Written on
2026-12-04 against `main` at 59179b7; **revised on 2026-12-05** against
`main` at db5d005, after #602 (the sync box rests awake,
[`syncbox-awake-design.md`](syncbox-awake-design.md)) merged as PR #605 and
shipped as the prerelease `v2.0-beta.7`, build 755, which the house now
runs. Status: **built on the branch** (the modules, their integration, the
specs, the end-to-end runs and the documents), **amended 2026-12-05 after
the build's review** (3.1, 3.2, 3.7, LC4, LC16, LC32, 9.2 to 9.4; below).
The owner decided LQ1 on
2026-12-04 (#606: step down), and LM1 ran on the house box in the night of
2026-12-04 (#602's AF21: one PUT takes all three mode objects and
brightness, also for modes the box is not in). This revision carries both,
brings every section in line with what #602 shipped (1.5 lists what changed
and where), puts the line numbers and helper names at db5d005, and gives a
fresh split (section 9). It closes #603 and #601 and leaves #604 in the
backlog. The build lands on branch `design/syncbox-levels-603` (rebased
onto `main`), PR #607, whose body says "Closes #603" and gains "Closes
#601" with the build. Every builder works against this text; a change goes
through the coordinator.

**Amended 2026-12-05 (the build's review).** Two defects of the first text,
both a second write over a person's change in one session (LD3), are fixed
here and in the code. (1) The record's `off` stayed set while the room was
on without a start (Room On to a Do not sync source, or one that bypasses
the box), so programming's start in that session counted as one with the
room off (LC16) and the session's next start wrote again. `off` now counts
only while `room()` reads `"unknown"`, a read at which `room()` reads the
room on clears it, and so does Director's `ON` or input where Director's
`OFF` is the off edge (`l:room_on("director")`, new in 9.2); the LC16 test
is made as the write goes (3.1, 3.2 step 3). (2) Pair Sync Box with the
box already paired deleted the record, and with a followed room no baseline
came to settle it; the record now goes only when another box is paired
(3.7, LC32, 9.3).

It builds on the 2.0 design ([`hdmi-sync-design.md`](hdmi-sync-design.md)
5.3), the contracts ([`hdmi-sync-contracts.md`](hdmi-sync-contracts.md) C1.4,
C1.6, C1.9, C3, C4), stage 4, where the periods were designed
([`hdmi-sync-stage4-design.md`](hdmi-sync-stage4-design.md)), the Resume
Guard ([`syncbox-resync-design.md`](syncbox-resync-design.md)), the fakes'
rules ([`syncbox-behaviour.md`](syncbox-behaviour.md)) and #602's contract as
shipped, which it does not contradict: the box rests awake, Room Off only
stops syncing, the box's own automations are kept off by the driver, only
the wake and the settings write go out at driver start, Power Save is
refused, and a sync with no picture is repaired by the re-seat and, failing
that, the cure. Two research notes (an inventory of what goes; the corner
cases of a once per session write) and one critique of both were written on
2026-12-03 and 2026-12-04 as working notes; what they settled is in sections
2 to 5 and 8, and the coordinator archives them in GitHub Discussions.

**Markers.** [code: file:line] is `main` at db5d005 (the branch's code is the
same; only documents differ). [house #598 hh:mm:ss] and [house #557 Pn] are
measurements on the house's box recorded in those issues; [house
2026-12-03] is the owner's own finding that day; [house #602 hh:mm:ss] is the
VM probe's run of the night of 2026-12-04 as #602's contract records it.
[verified: SDK file] cites the DriverWorks documentation under
`~/c4-tools/reference/` (prefixes in Sources). SBnn is a rule of
`syncbox-behaviour.md` with its own marker. "#602 X" names section, fact,
case, reading or measurement X of #602's contract (AFnn, ACnn, AMnn, Nn,
4.7, ...). [assumed] is not measured and not documented. Placeholders:
Living Room, Living Room Sync Box, Apple TV.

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
follow the room's light. `v2.0-beta.7` still carries the periods.

### 1.2 The decisions (owner, verbatim)

On 2026-12-03:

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

On 2026-12-04 LQ1 (section 8) was answered, as recorded on #606:

> "**LQ1: step down.** The Sync Intensity button and Next Intensity start
> high and step down (Intense, High, Moderate, Subtle, then Intense again).
> The discrete levels and the stepper must both be usable from programming
> and assignable to custom buttons on Navigators and remotes; the #603
> contract says which commands and buttons provide that (`Set Intensity`
> with a level, `Next Intensity`, the Watch-menu button) and whether anything
> is missing."

### 1.3 What they mean here

| # | Decision | Where |
|---|---|---|
| LD1 | The periods go: the Periods row, Day, Evening and Night Starts, Intensity and Brightness, the sunset look-up from the project's location, the boundary timer, and every place that applies a period at a start, a resume or a cure's close. No property takes their place | section 2 |
| LD2 | When a room turns on and Control4 syncs, the driver writes brightness 200 and the highest intensity, `intense`, one time, for video, game and music | 3.2, 3.3 |
| LD3 | It writes neither again until the room has been off and comes on again. A change from the Hue app, the box or Control4 programming stays for the rest of that session, through source changes, mode changes, a sync resumed after an HDMI resync and the driver's own picture repair | 3.5, section 4 |
| LD4 | Levels that follow the room's light are #604's | section 10 |
| LD5 | LQ1: Next Intensity and the Sync Intensity button step down, Intense, High, Moderate, Subtle, then Intense again; a value not known gives Intense | 4.2 |
| LD6 | The discrete levels and the stepper are usable from programming and assignable to custom buttons on Navigators and remotes | 4.4 |
| LD7 | LM1 measured (#602 AF21): one PUT carries the three mode objects and brightness, a mode the box is not in included; LQ2 is not asked | 3.3, section 8 |

### 1.4 Facts the rule rests on

| # | Fact | Status |
|---|---|---|
| LF1 | Brightness runs 0 to 200 (100 leaves the picture as it is); the Hue app's slider covers the same range | SB42 [verified per its sources]; the range of the app [house 2026-12-03] |
| LF2 | Intensities are subtle, moderate, high, intense, and the box keeps one per mode (video, game, music); brightness is one value for all modes | [house 2026-12-03]; SB44, SB47; `state.lua` reads only the current or last sync mode's today [code: `syncbox/state.lua:515-521`] |
| LF3 | A bare `{"intensity": i}` sets the current sync mode's, or `lastSyncMode`'s when not syncing | SB44 [verified per its sources; outside sync assumed] |
| LF4 | A mode object (`{"game": {"intensity": i}}`) sets that mode whether it is current or not and changes no mode | SB47 [verified per its sources]; **on the house box**: in video mode it took `{"game": {...}, "music": {...}}`, then the one levels PUT with all three modes and brightness [house #602 01:34:27 to :35, AF21] |
| LF5 | One PUT applies the mode objects, then `intensity`, then `brightness` | SB55 [verified in part]; the queue's `ORDER` already places the mode objects there [code: `syncbox/queue.lua:156-160`] |
| LF6 | The box checks a PUT whole: one refused field refuses all of it | SB56 [assumed]; LF4 makes it moot for the levels' own body |
| LF7 | Today the start PUT carries brightness and the mode's intensity from the period; a boundary PUT carries only what differs | [house #598 21:41:24, 22:00:01]; [code: `driver.lua:2093-2122, 2142-2185`; `syncbox/av.lua:631-643, 858-863`; `syncbox/programming.lua:966-1022`] |
| LF8 | The mode's intensity survives the box's own restart of a sync after a resync | [house #598, the box's log: intense before and after 22:10:33 to :40; subtle before and after 22:14:23 to :34] |
| LF9 | A write ends only when a read shows it; otherwise it is sent again every `RETRY_MS` (2 s), up to `TRIES` (4); every waiting write rides every PUT | [code: `syncbox/queue.lua:116-129`, "Confirmation and retries"] |
| LF10 | Since #602 the box's own auto-sync is kept off by the driver, except on a receiver's second output with Follow Room None (#602 4.9, N4); after a resync the Resume Guard's own resume, `{mode, syncActive}` with tag `guard`, brings the sync back (#602 section 9) | [code: `syncbox/own.lua`; `syncbox/guard.lua:1862-1880`]; that the intensities survive a stop and a start by a write as they survive the box's own restart is [assumed from LF8 and SB47: they are the box's kept settings]; LM3 |
| LF11 | Since #602 a sync with no picture is repaired by the re-seat and, if still dark 10 s later, the cure: a few seconds of power save, its own wake and a start, inside a seat window of kind `cure` (from the sleep write until the sync returns, 20 s at most). The cure's start carries the levels the last read before the sleep showed, only where the read after the wake differs; a Control4 write inside that window that names only the wake, `intensity`, `brightness`, a sync mode or `syncActive` true is folded into that start (`s:fold`) | #602 7.4, 7.6; [code: `syncbox/seat.lua:171-172, 1316-1347, 2441-2472`; `driver.lua:1841-1850`] |
| LF12 | Since #602 programming's Power Save is refused: nothing is sent | #602 3.4; [code: `syncbox/programming.lua:1316-1326`] |
| LF13 | Since #602 nothing but the wake and the box's settings write goes out at driver start, after the identity check and two good reads; the settings write is a `PUT /behavior` through the client, never through the queue | #602 4.7, 4.9; [code: `driver.lua:2254-2264`] |
| LF14 | Since #602 the box is read every 60 s at rest, at once on the bridge's area event, 1 s after any write and every 5 s for 30 s after it; during a session every 5 s, every 2 s while the guard is armed | #602 4.8; [code: `syncbox/poller.lua:112-121`] |
| LF15 | Since #602 the driver keeps Control4's last word (`start` or `stop`) and stops a sync that Control4 did not ask for while its plan reads off (the plan stop, tag `plan_stop`) | #602 8.4; [code: `driver.lua:1818-1825`] |
| LF16 | Since #602 `tko.set` passes the driver's own write kinds (`keep_awake`, `cure`, `reseat`, `input_fix`, `plan_stop`: `guard.DRIVER_KINDS`, origin `driver`) straight to the queue, past every hook | #602 7.5; [code: `driver.lua:1794-1834`; `syncbox/guard.lua:164-166, 216-235`] |

### 1.5 What #602 shipped, and what it changes here

#602's contract (its 16.4) named five places where the first text of this
contract was stale, and three it should read. Each is settled here:

| #602 as shipped | What this contract does with it | Where |
|---|---|---|
| Five driver write kinds, not three: `keep_awake`, `cure`, `reseat`, `input_fix`, `plan_stop` | none is a trigger; `levels` joins them as the sixth driver kind, so `tko.set` passes it past every hook | 3.2, 3.8 |
| Power Save is refused (LF12) | no longer one of the Control4 stops that end a session | 3.4, LC42 |
| The wake and the settings write ride the first two reads at driver start (LF13) | nothing of this contract is written at start; a followed room's baseline or the first read decides the record | 3.7 |
| The box's auto-sync kept off; the guard's resume brings a sync back after a resync (LF10) | the guard's resume is no trigger, and the levels rest on the box keeping them across it [assumed, LM3]; Follow Room's adoption of a sync the box already shows becomes rare | 3.2, 3.5, LC2, LC7, LC41, LC43 |
| The cure stops and starts a sync inside a window, its start carrying the levels the box had, and folds Control4 level writes into that start (LF11) | the levels never go inside a seat window or while a remedy runs; a remedy waits while a levels write waits; a folded Control4 start counts and a folded level claims | 3.2, 3.8, 4.2, LC37 to LC40 |
| Control4's last word and the plan stop (LF15) | a levels write leaves the last word alone; the plan stop is no off edge; a sync the Hue app starts with the room off is now stopped by it | 3.4, 3.8, LC15 |
| The cadence: 60 s at rest, events first (LF14) | the levels go at the read that shows the start land; an adoption outside a read asks for one read | 3.2 |
| LM1 measured (AF21) | 3.3 stands as written; LQ2 is not asked | 3.3, section 8 |
| The old text's `room()` helper | is `route.session().room` (`av:session()`, `follow:session()`): `"off"`, `"on"`, `"bypass"` or `"unknown"` [code: `driver.lua:2792-2799`; `syncbox/av.lua:1310-1368`; `syncbox/follow.lua:712-731`] | 3.2, 3.4, 9.2 |
| The old text's `route.room_off(source)` | was not built: keep-awake's `a:room_off()` is called at Director's `OFF` in every wiring and at a followed room's `off` outside in line [code: `driver.lua:1226-1230, 1264-1265`]. The levels keep their own `l:room_off(source)`, called at the same two places and when a Control4 stop lands, and decide per wiring | 3.4, 9.3 |

## 2. What is removed

Moved to the archive (history, not current): [2. What is removed](archive/syncbox-levels-design-history.md#2-what-is-removed).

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
| `off` | the room is off by a room signal: set at an off edge of source `"director"` or `"room"` (3.4's first four rows) and by a followed room's baseline `"off"`; cleared by a room signal that the room is on: a start of origin `"av"`, `"follow"` or `"adopt"` that lands, a baseline `"watch"` or `"listen"`, Director's `ON`, `SET_INPUT` or `SET_OUTPUT_INPUT` where Director's `OFF` is the off edge (in line; behind a receiver with no room that answers: `l:room_on("director")`, 9.3), and any good read at which `room()` reads `"on"` or `"bypass"`. It counts only while `room()` reads `"unknown"` (3.2 step 3). Never set where the off edge is a Control4 stop (3.4's last row) (amended 2026-12-05) |
| `due` | a Control4 start landed or Follow Room adopted while armed, with its origin; not persisted |
| `tries` | writes made in this session (at most `levels.C.TRIES`, 2); not persisted |

`armed`, `claims` and `off` are persisted under the PersistData key
`syncbox_levels`, as `{ id = <box id>, armed, claims, off }` [verified: API
`26.5_persistence/_4-PersistSetValue.md`, a table is kept], so that a
Director restart in the middle of a film never writes again. A record whose
id is not the paired box's is never applied, as the seat's and keep-awake's
records (#602 AC16, AC29).

### 3.2 When the levels go

1. **The trigger**, while `armed`, makes the record `due`:
   - a **Control4 sync start lands**: a write on `tko.set`'s Control4 path
     (not the guard's, not one of the driver's six kinds, 3.8) that starts a
     sync and does not stop one (`starts_sync` and not `stops_sync` [code:
     `driver.lua:1754-1756, 1779-1782`]), when its callback hears ok, that
     is, a read shows it. A start that lands through a take-over counts
     (`tko.busy` and `tko.retry` carry the wrapped callback [code:
     `driver.lua:1872-1887, 1997-2025`]), and so does a Control4 start
     folded into a cure's start, when that start lands (LF11; the fold's
     callback, 9.3). The origin is `guard.origin_of(tag)`: `"av"`,
     `"follow"`, `"manual"` (programming), or `"driver"` for the cure's start
     that stands for the plan's under SR3 (`{ kind = "cure", step = "start",
     plan = true }`, which `tko.set` treats as Control4's [code:
     `driver.lua:1809-1811`]; `seat.RECIPE` ships `"SR0"`);
   - or **Follow Room adopts** a sync the box already shows (the Hue app, or
     programming with the room off, beat Control4's plan): follow's
     `adopt("follow")`, origin `"adopt"` [code: `syncbox/follow.lua:441-451,
     777-783`; `driver.lua:4069-4071`]. Since #602 keeps the box's auto-sync
     off (LF10) this is rare.

   | Writer | Tag | Counts |
   |---|---|---|
   | av: Director's `SET_INPUT`, Listen behind a receiver, a followed room's source behind a receiver, Resume Sync Now, the seat's `resume` after a move ended the sync | `{ kind = "sync", input, mode }` [code: `syncbox/av.lua:840-879`] | yes |
   | Follow Room (second output): a room change, its catch-up, W23's contact, Resume Sync Now | `"follow:sync:<mode>"` [code: `syncbox/follow.lua:458`] | yes |
   | Programming: Start Sync, Toggle Sync and the Hue Sync button when they start, Set Sync Mode, Apply Sync Settings that starts | `{ kind = "programming", command, write = "start" \| "mode" \| "apply" }` [code: `syncbox/programming.lua:1063-1094`] | yes |
   | The Resume Guard's resume | `{ kind = "guard" }` | no |
   | #602: keep-awake's wake, the cure's steps, the re-seat, the input put-back, the plan stop | `keep_awake`, `cure`, `reseat`, `input_fix`, `plan_stop` | no (SR3's plan start aside, above) |
   | #602: Get Ready, Wake, Fix Sync Picture | `{ kind = "programming", write = "wake" \| "input" }`, the seat's own kinds | no: none starts a sync |
   | This contract's own write | `{ kind = "levels", part }` | no |

   `l:started(origin)` marks the record due and asks for one read
   (`soon("levels")`, at most one per `HINT_GAP_MS`, 2 s), for an adoption
   that came outside a read. It writes nothing itself.

2. **The moment.** The write goes from `l:observe(model)`, the last step of
   every good read (`route.on_read`), at the first read at which the record
   is due and all the gates hold:
   1. a paired, trusted box (`box_id()` not nil) whose record is loaded;
   2. the read shows the box awake (`model.awake` true; never nil or false:
      settings applied in power save without a wake, SB50, are unmeasured,
      and #602 keeps every write but the wake away from a sleeping box);
   3. the queue idle (`q:idle()`: no write waits and no PUT is out);
   4. nothing blocks it (`blocked()`, the driver's): no take-over asking or
      waiting, no seat window of any kind, no remedy running (the seat's
      `curing` or `reseating`), no firmware gate (#602 4.5 gate 5), neither
      overheating nor undervolt (gate 6).

   A start's landing is seen in the queue's `observe`, which runs first in
   `route.on_read` [code: `driver.lua:1090`], so in the usual case the levels
   go at the end of the very read that shows the start: the sync runs about
   1 to 3 s at the box's old levels first (LM6 times it). An adoption at
   Room On comes from the pre-flight's fresh read, inside the same
   `route.on_read` [code: `driver.lua:1110`; `syncbox/follow.lua:496-510`],
   so it goes at that read too.
3. **Spent.** The record stops being `armed` when the write is queued, or
   when nothing is left to write (3.3). One exception: a start of origin
   `"manual"` (programming) while the room is off as the write goes (a
   keypad's Hue Sync with the room off, LC16): the write goes and the record
   stays armed, because the room turning on is the next invocation. The room
   is off when `room()` reads `"off"`, or reads `"unknown"` with the record's
   `off` set; a `room()` that reads `"on"` or `"bypass"` is the room on,
   whatever the record says, and a manual start then spends the record (the
   room turned on without a start, LC4). It is judged as the write goes, so a
   write that waited on a gate while the room turned on spends it too. A
   start from av or Follow Room is the room turning on, whatever `room()`
   reads in the second before the room's settle, and clears `off`. `room()`
   alone would not do: behind a receiver with Follow Room None it reads
   `"unknown"` whatever Director sent [code: `syncbox/av.lua:1336-1339`],
   hence the record's own `off`, which Director's `ON` or input clears there
   (3.1). Where the off edge is a Control4 stop (3.4's last row) `off` is never
   set and the exception never applies: there the start after a stop is the
   next session. (Amended 2026-12-05: the first text took the record's `off`
   over a `room()` that read the room on, and judged it at the start too.)

The write is queued only when nothing else waits, so it never joins a start,
a wake, an input or another Control4 write in one PUT, and a remedy's first
write waits for it (3.8), so a cure's sleep never carries it (#602 AR1: the
cure's power save goes alone). A Control4 level command that comes after it
may share its PUT (3.3, LC13).

### 3.3 What is written

Computed from the read at which the write goes:

| Field | Value | Left out when |
|---|---|---|
| `brightness` | `200` | claimed since the last off edge; the read shows 200 |
| `video`, `game`, `music` | `{"intensity": "intense"}` each | that mode is claimed; the read shows it at intense (`model.intensities`, 9.2); the read reports no object for that mode (a box that does not report a mode may not take it) |

The usual body (keys in the box's order, SB55; the encoder decides the
order on the wire [code: `syncbox/queue.lua:70-81`]):

```json
{"video": {"intensity": "intense"}, "game": {"intensity": "intense"}, "music": {"intensity": "intense"}, "brightness": 200}
```

After a dealer's macro set video's intensity to High before the start:

```json
{"game": {"intensity": "intense"}, "music": {"intensity": "intense"}, "brightness": 200}
```

This is the body LM1 sent on the house box while it synced video, and the
box took it, the two modes it was not in included (LF4, #602 AF21). When
nothing is left, no PUT goes, the record is spent and a debug line says
`levels: already full`. Nothing else is ever written: no mode, no
`syncActive`, no `backgroundLighting`, no palette.

It goes as **two queue entries** set in the same call, so they share one
PUT (the queue's 100 ms coalesce): `{ brightness }` with tag `{ kind =
"levels", part = "brightness" }`, and the mode objects with tag `{ kind =
"levels", part = "intensity" }`, both with `opts.once` (3.6). Two entries
because a Control4 Set Brightness in the same moment supersedes only the
brightness part (the queue's latest-wins on a shared key), while a bare
`intensity` shares no key with a mode object and the box applies it after the
mode objects (SB55), so the command wins in the same PUT.

### 3.4 What ends a session (the off edge)

The driver calls `l:room_off(source)` at three places (9.3), and the module
decides by the wiring (`route.wiring()`, in line until a read says
otherwise [code: `driver.lua:1036-1038`]) and by `room()` whether that
source is the off edge:

| Wiring | The off edge | Not an off edge |
|---|---|---|
| In line | Director's `OFF` to the box, `"director"` [house #557 P9, P10: Room Off is `DISCONNECT_OUTPUT`, then `OFF` 15 ms later; code: `driver.lua:1264-1265`, `syncbox/av.lua:1034-1061`] | `DISCONNECT_OUTPUT` alone (a source that bypasses the box); any stop, Control4's or another's |
| Behind a receiver, a followed room that answers (`room()` not `"unknown"`) | the followed room's selected device going to 0 (`room.lua` kind `"off"`, after its 1 s settle), `"room"` [code: `syncbox/room.lua:135, 236-250`; `driver.lua:1214-1234`] | Director's `OFF`: while the room listens it is not Room Off and music sync goes on (#536) [code: `syncbox/av.lua:1041-1052`]; at Room Off the room's own `off` follows it; any stop |
| Behind a receiver, Follow Room None, or a room that does not answer (W16) | Director's `OFF` | as in line |
| Second output, a followed room that answers | the followed room's kind `"off"` | any stop: Follow Room's own off plan is the room's |
| Second output, Follow Room None (W2) or a room that does not answer | a Control4 stop that lands, `"stop"`: Stop Sync, Toggle Sync or the Hue Sync button when they stop, Apply Sync Settings with Stop | the box's, the Hue app's or the driver's own stop (the plan stop, the cure's sleep); programming's Power Save, refused since #602, sends nothing (LF12). A departure: no other boundary exists here (LC9) |

At the off edge: `armed` true, `claims` cleared, `due` and `tries` reset,
`off` set for the sources `"director"` and `"room"`, and every levels write still in the queue is cancelled (`cancel("levels")`:
`q:cancel_kind("levels", "cancelled")` [code: `syncbox/queue.lua:743-768`]),
because the off plan `{"syncActive": false}` shares no key with it and does
not oppose it, so the queue would otherwise still send it after Room Off. A
PUT already out may still land on the box; it is harmless (LC18). The record
is persisted at once.

### 3.5 What never re-sends it

Within a session, none of these writes the levels again: a source change (in
line, behind a receiver, Follow Room's new plan); a mode change (a source of
another mode, Set Sync Mode, Apply Sync Settings' Mode); an HDMI resync,
whether the Resume Guard resumes it (LF10) or the box restarts the sync
itself where its auto-sync is still on (LF8); Resume Sync Now; the seat's
`resume` after an input move ended the sync; Hue Sync off and on, Stop and
Start (where the wiring has a room signal, 3.4); Wake and Get Ready; #602's
keep-awake wake, settings write, re-seat, cure, input put-back, plan stop and
Fix Sync Picture; a wiring change on the box; the box restarting or losing
power; a controller reboot, Director restart or Update Driver.
**FORBIDDEN without a click:** writing the levels again over a change from the
Hue app, the box or programming within the session.

### 3.6 How the write ends

The queue gains one option, `once` (9.2): the entry ends at the first read
after the box's 2xx answer, whatever that read shows, and never rides a
later PUT. Until that read it stays in `q:target()`, so programming's
`effective()` steps from it (4.2). Without an answer (no status, a 5xx) it is
sent again as today; with a 2xx and no read, each check that finds none
counts a miss as today and `TRIES` misses end it `not landed`, with no
resend.

| End | What follows |
|---|---|
| ok: the first read after the 2xx shows it | Last Action (4.3) |
| `overridden`: that read shows another value (the Hue app or the box changed it in that second, or a Control4 intensity in the same PUT won, LC13) | the value stays; a debug line; never sent again |
| `superseded`: a Control4 command took the field before the PUT | the command's value stays (it claims at its landing) |
| `not landed`, `not sent` | `due` again: one more write at the next read that passes the gates; after `TRIES` (2) writes in the session, Last Action and spent |
| `refused` (code 13 or 15) | no retry (the same PUT gets the same answer [code: `syncbox/queue.lua` header]); Last Action with the box's words; spent. LM1 makes it unlikely on the house |
| `cancelled` (an off edge, Forget Pairing, a wiring change's clear) | nothing: the edge or the reset already set the record |

`busy` cannot come: the queue ends `busy` only writes that start a sync, and
sends the rest again at once [code: `syncbox/queue.lua:600-612`].

### 3.7 Driver start and the record

Nothing of this contract is written at driver start: #602 allows only the
wake and the settings write then (LF13; W15). A pending write does not
survive a restart. The levels module is built at late init with the other
modules (`route.build`) and loads the record of the paired box.

| When | The record |
|---|---|
| A followed room's baseline, kind `"off"` | armed and `off`; claims kept if the record was already armed (the room was off before the restart), else cleared |
| A followed room's baseline, `"watch"` or `"listen"` | spent, `off` cleared: a session runs and is never overridden |
| A followed room's baseline, `"unknown"` | as persisted |
| No room followed (in line; Follow Room None in the other wirings), the first good read after the start | as persisted (armed when there is no record: the first start after the update, a new box); spent if that read shows the box syncing and the record's `off` is not set, because a session may run and the driver cannot tell when it began (a missing write rather than an unwanted one, LC21), unless a Control4 start landed before that read in this run: the driver saw that session begin, and the start writes. With `off` set the room was off before the restart and the sync is programming's (LC16): the record stays armed. A `room()` that reads the room on at that read clears `off` first (3.1) |
| Follow Room changed by the dealer's pick (to a room or to None) | armed, claims cleared; the catch-up start that pick brings [code: `syncbox/follow.lua:571-585`; `driver.lua:999-1019`] counts as a Control4 start, and that pick's baseline changes nothing |
| The baselines after a wiring change (W22) or a room that answers again (W16) | as at start (the rows above) |
| Forget Pairing; the pairing of another box (B7, B8) | the record goes; the new box follows the "no record" case |
| Pair Sync Box again with the box already paired (a new token, the same box id) | kept: the same box's session goes on. A followed room sends no new baseline then (Follow Room did not change), so a record deleted here would stay armed and the session's next start would write again (amended 2026-12-05) |
| A wiring change (W22) itself | kept |

### 3.8 Tags and the driver's hooks

`levels` joins `guard.DRIVER_KINDS` [code: `syncbox/guard.lua:164-166`], so
its origin is `driver` and every hook #602 built for its own kinds applies:

| Hook | With `{ kind = "levels" }` |
|---|---|
| The guard's `written`, `landed`, `refused` | ignored, as the driver's kinds are [code: `syncbox/guard.lua:216-218, 866-871, 924-946`] |
| `tko.set` | the driver's path: straight to the queue with its `opts`; no take-over cancelled, no fold, no keep-awake wake cancelled, neither `st.own_start` nor Control4's last word moved [code: `driver.lua:1827-1834`] |
| `route.c4_entries` and what reads it | left out: keep-awake's gate 4 (`pending`), the box's own settings write's gate, the guard's gate 7 (`target`) and the start plan's input check do not wait for it [code: `driver.lua:2811-2841`] |
| `route.remedy_gated` (the seat's `gated`) | **waits for it** (new, 9.3): no remedy step goes while a levels write is in the queue, so the cure's sleep never merges with it; it holds a remedy about a second |
| The levels trigger itself | a levels write is not a start |
| `q:target()` | includes it until it ends: programming's `effective()` reads it (4.2) |
| The seat's cure start | never sees it: the levels do not go inside a window (3.2) |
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

### 4.2 Programming and the buttons

- **Claims.** Set Intensity, Next Intensity, Set Brightness, Adjust
  Brightness, Apply Sync Settings with an Intensity or a Brightness, and the
  buttons that run them (Sync Brighter and Sync Dimmer run Adjust Brightness
  with 10 and -10, Sync Intensity runs Next Intensity [code:
  `syncbox/programming.lua:279-284`]) claim their field when their write
  lands (the queue's ok), calling `deps.claim(field, mode)` where they called
  the periods' hold: `brightness`; or an intensity with the mode it landed
  on, the mode the write named, else the read's sync mode, else its
  `lastSyncMode` (LF3), all three when none is known. A Control4 level write
  folded into a cure's start claims when that start lands (LF11). A claim
  made while the room is off carries into the next session, so a dealer's
  evening schedule is kept; a claim ends only at the next off edge, never at
  a source or mode change. Claiming at the landing rather than at the press
  puts the claim on the mode the box actually changed: a bare intensity
  merged into a start's PUT lands on that start's mode (`queue.body_of`
  [code: `syncbox/queue.lua:278-300`]).
- **No command adds levels.** Start Sync sends `{"syncActive": true}` only,
  Set Sync Mode `{"mode": m}` only, Apply Sync Settings exactly its
  parameters. Today's carry of a held intensity into a new mode goes [code:
  `syncbox/programming.lua:1001-1022`].
- **The first second.** `effective()` takes the intensity of its effective
  mode from a waiting or unconfirmed mode object in `q:target()`, then a bare
  `intensity` over it (the box's order, SB55), and for a mode the target
  changes to, the read's `model.intensities` of that mode [code:
  `syncbox/programming.lua:912-945`]. So Next Intensity and the buttons
  pressed just after Room On step from Intense and 200, not from the old
  read. Sync Brighter at 200 changes nothing (Adjust Brightness clamps at
  200 [code: `syncbox/programming.lua:1296-1300`]); the manual says so.
- **Next Intensity steps down (LD5):** Intense to High, High to Moderate,
  Moderate to Subtle, Subtle to Intense; a value not known (no read yet, an
  unknown text) gives Intense [code today: `syncbox/programming.lua:1273-1278`
  steps up]. One press from the session's Intense gives High, the "one
  behind" the owner named.

### 4.3 Variables, events, icons and texts

| Item | With the levels |
|---|---|
| INTENSITY (the current or last sync mode's), BRIGHTNESS | set by the read that shows the write; a mode that is not current changes no variable |
| Events 4 Intensity Changed, 5 Brightness Changed | fire once at that read, the variable set first (C1.9); nothing fires when the values were already full. **FORBIDDEN** to suppress them for the driver's own write |
| Conditionals LIST_INTENSITY, NUMBER_BRIGHTNESS | follow the variables |
| Sync Intensity's icon (UI Button 5005) | follows INTENSITY; its four states are unchanged [verified: UIB `106_ui_button_protocol_notifications/_1-ICONCHANGED.md`] |
| The Sync row | `Video, intense, brightness 200 % on <area>` from the reads, as today [code: `syncbox/state.lua:716-744`] |
| Last Action, landed | `Sync set to full for this session: brightness 200 %, intensity Intense (video, game, music)`, listing only what was sent and landed, and `; kept Control4's brightness` or `; kept Control4's video intensity` (`video and game`, ...) for a claim. Not written when nothing was sent |
| Last Action, failed | `Full sync brightness and intensity did not reach the box (<why>); it keeps its own until the room next turns on` |
| Last Action, refused | `The box refused full sync brightness and intensity (<the box's words>); it keeps its own until the room next turns on` |
| Diagnostics ("Show the box's raw state") | one line from `l:describe()`: armed or spent, due, the claims, tries, the last outcome and its time |
| New rows, properties, events, commands, variables, conditionals | none |

### 4.4 The levels in programming and on custom buttons (LD6)

What the owner asked for exists today; this contract changes only the
stepper's direction:

| Need | Provided by | Where it can go |
|---|---|---|
| A discrete intensity | **Set Intensity**, parameter Intensity: Subtle, Moderate, High or Intense; **Apply Sync Settings** with an Intensity (and optionally a mode, a brightness, Start) | any programming: a keypad's or a remote's programmable button, a Navigator custom button, a scene, a schedule |
| A discrete brightness | **Set Brightness**, 0 to 200 %; **Apply Sync Settings** with a Brightness | the same |
| The intensity stepper | **Next Intensity** (steps down, LD5); the UI Button **Sync Intensity**, which runs it | programming; the UI Button on a room's experience menus |
| The brightness stepper | **Adjust Brightness**, a step of -200 to 200; the UI Buttons **Sync Brighter** and **Sync Dimmer** (+10, -10) | the same |
| Feedback for a button's LED or a custom icon | the INTENSITY and BRIGHTNESS variables, events 4 and 5, the conditionals LIST_INTENSITY and NUMBER_BRIGHTNESS; Sync Intensity's icon shows the intensity | programming |

The four UI Buttons are UI Button proxies: Navigator shows each as a
shortcut on whichever experience menus the dealer puts it on in Composer's
room settings (Watch is the natural one) [verified: UIB
`103_ui_button_proxy_overview/_1-UIBUTTONPROXYOVERVIEW.md`: a button that
can be placed onto any experience menu, configured through Composer's room
menu controls]; a press sends SELECT and also fires the proxy's Selected
event [verified: UIB `105_ui_button_proxy_events/_1-UIBUTTONEVENTS.md`,
`107_ui_button_proxy_commands/_1-SELECT.md`], so a dealer can hang more
programming on a press. A remote's or keypad's programmable button and a
Navigator custom button run Composer programming, which reaches every
command above [assumed: Control4's dealer tools for custom buttons, which
are not under `~/c4-tools/reference/`; the manual's section 9 already names
them, a Halo remote, a keypad and a touch screen's custom button].

**Nothing is missing.** One thing is not built: a one-press tile of the
driver's own per level (a "Sync Intense" shortcut in Navigator) needs a UI
Button proxy per level, a `<proxies>` and `<capabilities>` change that would
need a controller reboot, and is out of scope (section 10); a custom button
programmed with Set Intensity does the same today. A step-up command
(Previous Intensity) was not asked for; it could be added later, since
commands may be appended (FUND `14_.../_2-...md`).

## 5. Corner cases

Classes: **AUTOMATIC** (done and said), **OFFERED** (one click accepts),
**FORBIDDEN** (never without a click), none.

| # | Case | What the driver does | Class |
|---|---|---|---|
| LC1 | Room On to a source through the box; the first Control4 start lands (any wiring; video, game or music, Listen included) | one levels PUT (3.3) at that read; Last Action | AUTOMATIC |
| LC2 | Second output: the box already syncs what Follow Room plans (the Hue app's start, programming's with the room off, LC16; the box's own auto-sync only where a setting came back on) | adopted, no start PUT; the levels PUT anyway | AUTOMATIC |
| LC3 | In line: the doubled `ON`, `CONNECT_OUTPUT`, `SET_INPUT` burst 10 to 18 ms apart [house #557 P9] | one session; av stages it as one start; the record due once | none |
| LC4 | Room On to a Do not sync source, or one that bypasses the box | armed, nothing written, the record's `off` cleared (3.1); the first Control4 start in the session writes, programming's included, and spends it | none, then AUTOMATIC |
| LC5 | Source change within the session | nothing | none; re-sending FORBIDDEN |
| LC6 | Mode change within the session | nothing; each mode keeps the session's Intense or a person's choice | none |
| LC7 | HDMI resync within the session: the guard's resume (LF10), or the box's own restart where its auto-sync is on (W2) | nothing: neither is a Control4 start; the box keeps each mode's intensity (LF8; across the guard's resume [assumed], LM3) | none |
| LC8 | Hue Sync off and on, Stop and Start, Resume Sync Now, where the wiring has a room signal | nothing (spent) | none |
| LC9 | Second output with Follow Room None (W2), or a followed room that does not answer: a Control4 stop that lands, then a start | the levels again: the stop is the off edge there, as no other boundary exists. A departure, written in the manual | AUTOMATIC |
| LC10 | The Hue app, the box or the Hue Sync app changes a level after the levels landed, or between the 2xx and the confirming read | stays for the session (3.6) | re-applying FORBIDDEN |
| LC11 | The Hue app changes a level after Room On, before the levels reach the box | overwritten; the manual says so | AUTOMATIC |
| LC12 | A Control4 level command since the last off edge: a macro "Watch; Set Intensity High", programming on Sync Started, a schedule while the room is off | claimed at its landing: the levels leave that field or mode out | AUTOMATIC |
| LC13 | A Control4 level command while the levels wait or are out | supersedes the brightness part (a shared key), or wins for the intensity in the same PUT (SB55) or the next (a `once` entry rides no later PUT); also a claim | AUTOMATIC |
| LC14 | Sync Brighter, Sync Dimmer, Sync Intensity right after Room On | step from the session's values (4.2): Sync Intensity gives High, Sync Brighter stays at 200 | AUTOMATIC |
| LC15 | The Hue app, the Hue Sync app or the box's auto-sync starts a sync while the room is off | no levels; #602's plan stop stops it where Control4's plan reads off (#602 8.4), else it is reported | writing FORBIDDEN |
| LC16 | Programming starts sync while the room is off (a keypad's Hue Sync) | the levels once; the record stays armed for the room's next on (origin `"manual"` and the room off as the write goes, 3.2); Control4's last word is `start`, so the plan stop leaves it. On a second output with Follow Room None there is no room signal: that start is a session (LC9). Accepted residue (2026-12-05): where Director's word is the room's (in line; behind a receiver with Follow Room None), a room that turns on to a source off the box's path may send the box nothing; a Start Sync then counts as with the room off, and the session's later start through the box writes once more | AUTOMATIC |
| LC17 | Room Off (3.4) | armed, claims cleared, a waiting write cancelled | AUTOMATIC |
| LC18 | Room on and off within a second | the waiting write cancelled; one already out lands after the stop, harmless | AUTOMATIC |
| LC19 | Behind a receiver, `OFF` while the room listens (#536) | not an off edge; the music sync that goes on writes nothing | none |
| LC20 | In line: Room Off while the room watches a source that bypasses the box | if `OFF` does not reach the box (LM2), the record stays spent and the next room-on writes nothing; the box keeps the last session's values (full, or a person's). Accepted: a missing write rather than an unwanted one; the box never re-arms at a bare `DISCONNECT_OUTPUT` | none |
| LC21 | Controller reboot, Director restart, Update Driver within a session | nothing written; 3.7 (a followed room's baseline, or with no room followed a box that syncs at the first read while `off` is not set, spends the record) | none; any write at start FORBIDDEN |
| LC22 | Driver start with the followed room off | armed; nothing sent | none |
| LC23 | The first start after the update | 3.7: the baseline, else armed unless the box syncs | none |
| LC24 | The box unreachable at Room On (offline, refused, TLS) | no start lands; when it answers, the start that lands (Director's next command, or Follow Room's contact, W23) writes the levels if still armed | AUTOMATIC once |
| LC25 | The levels write not landed or not sent | one more write, then Last Action | AUTOMATIC, bounded |
| LC26 | The levels write refused (a box that will not take a mode object) | no retry; Last Action. Not the house box (LF4) | AUTOMATIC report |
| LC27 | Already full, or a mode the read does not report | no PUT, or that mode left out | none |
| LC28 | Another app streams the area; a take-over | the levels wait while it runs; the start that lands through it counts; a levels-only PUT gets no code 16 [assumed: SB91 judges the result, which syncs nothing new] | AUTOMATIC |
| LC29 | #602's keep-awake wake, settings write, re-seat, input put-back, plan stop, Get Ready, Wake; a sleep and wake while the room is on | nothing: none is a trigger | none |
| LC30 | The box restarts or loses power within a session | nothing; if LM3 shows it lost its levels, it keeps what it has until the next room-on | putting them back FORBIDDEN |
| LC31 | Follow Room changed by the dealer | armed, claims cleared; its catch-up start writes (the dealer's click) | AUTOMATIC |
| LC32 | Forget Pairing; the box replaced (B7, B8) | the record goes; the new box starts as LC23. Pair Sync Box again with the same box keeps it (3.7) | AUTOMATIC |
| LC33 | A wiring change on the box (W22) | kept; a baseline that follows applies as at start | none |
| LC34 | Two boxes in one room; one box in two rooms' paths (C12) | one record per box id; each box once per its own session | AUTOMATIC |
| LC35 | An install updated with the periods set | rows and values gone [assumed]; the holds key deleted; the next room-on writes full (2.2) | AUTOMATIC |
| LC36 | Per-room, per-source or per-mode levels, a level property, any clock, ambient light | not here (#604) | FORBIDDEN in this change |
| LC37 | #602's repair of a sync with no picture within a session (the re-seat; the cure's sleep, wake and start), by itself or by Fix Sync Picture | nothing: driver kinds; the cure's start carries the box's own levels, which after the session write are full or a person's (LF11) | none |
| LC38 | The levels are due while a seat window is open or a remedy runs | they wait for its end and go at the first read that passes the gates (3.2) | AUTOMATIC |
| LC39 | A levels write waits when the no-picture verdict comes | the remedy's first step waits for it, about a second (3.8), so no PUT carries both | AUTOMATIC |
| LC40 | A Control4 start or a level press folded into the cure's start (#602 7.4 step 5.7) | a folded start counts when the cure's start lands; a folded level claims then | AUTOMATIC |
| LC41 | Second output with Follow Room None (W2): the box's own auto-sync, kept there (#602 N4), starts and stops syncs | nothing: no Control4 start; the levels go only with programming's starts, and only programming's stops end the session (LC9) | none |
| LC42 | Power Save from old programming | refused since #602 (LF12): no stop, no off edge, nothing written | none |
| LC43 | When Sync Ends By Itself = `Leave it`: a resync ends the sync and nothing resumes it (#602 N5) | nothing; the next Control4 start of the session finds the record spent | none |
| LC44 | Room On while the box sleeps anyway (a setting back on, a power cut) | the pre-flight wakes it (#602 5.2); the start lands on an awake read; the levels then | AUTOMATIC |
| LC45 | The read shows the box asleep, or awake unknown, while the levels are due | they wait; never sent to a box the last read shows asleep (SB50 unmeasured; #602 writes nothing but the wake to a sleeping box) | none |

## 6. Control4 guidelines

No lighting rule of [`c4-lighting-guidelines.md`](c4-lighting-guidelines.md)
is touched: the sync box is an AV switch whose UI Buttons stay on the
experience menus (L58), the lamps a sync streams stay under D21, and L79 is
met because only properties are removed and two command descriptions change
[verified: FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`].
The UI Buttons, their icon states and the proxies are unchanged (4.4).

## 7. Measurements

Moved to the archive (history, not current): [7. Measurements](archive/syncbox-levels-design-history.md#7-measurements).

## 8. Decisions on the questions

- **LQ1. The Sync Intensity button and Next Intensity: which way should they
  step?** **Answered 2026-12-04 (#606): step down**, Intense, High,
  Moderate, Subtle, then Intense again, as recommended; a value not known
  gives Intense (LD5, 4.2). The command keeps its name, its id and its sort
  order; its description changes (2.2), and every install gets the new
  order. The owner's second half, the discrete levels and the stepper for
  programming and custom buttons, is LD6 and 4.4.
- **LQ2** (each mode set at its own first sync if the box would not take a
  mode it is not in) **is not asked**: LM1 showed the house box takes them
  (LF4). A box that refuses a mode object ends as LC26.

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
- The levels go after the start lands, not inside its PUT (3.2), and never
  inside #602's repair (3.2, 3.8).
- No rewrite after the box restarts (LC30); no fallback write after a
  refusal (LM1 held).
- In line, Room Off after a bypass source: measured (LM2), and the residue
  accepted if confirmed (LC20).
- Two older defects found on the way go to their own issues, not this one:
  a level command superseding a start entry that waits for its confirming
  read, which also leaves the guard unarmed [code: `syncbox/queue.lua:455-459`,
  `syncbox/guard.lua:948-974`] (after #603 only Apply Sync Settings with
  Start plus a level still carries both); and a bare `intensity` sent before
  a start #602's pre-flight holds lands on `lastSyncMode`'s (LF3).

## 9. Implementation split

Moved to the archive (history, not current): [9. Implementation split](archive/syncbox-levels-design-history.md#9-implementation-split).

## 10. Out of scope

- **Levels that follow the room's light** (#604): what can measure it (a Hue
  motion sensor's light level, a Control4 light sensor, the room's lights),
  how a level maps to brightness and intensity, and its own corner cases. No
  code until that contract exists.
- A property for the session's levels, per-room, per-source or per-mode
  levels, or any clock (LC36).
- A UI Button per level (a "Sync Intense" tile of the driver's own): new
  proxies and a controller reboot; a custom button programmed with Set
  Intensity serves (4.4). A step-up command, not asked for.
- `backgroundLighting`, the music palette, presets.
- The two older defects of section 8, each in its own issue.
- Writing the levels before the start or inside its PUT (3.2); a later change
  may do it if LM6 shows the delay matters.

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
| A UI Button goes on any experience menu, set up in Composer's room menu controls | UIB `103_ui_button_proxy_overview/_1-UIBUTTONPROXYOVERVIEW.md` | verified |
| A press sends SELECT and fires the proxy's Selected event | UIB `107_ui_button_proxy_commands/_1-SELECT.md`, `105_ui_button_proxy_events/_1-UIBUTTONEVENTS.md` | verified |
| A removed property's row and value go away after an update | `simplify-research-compat.md` §5.1 | [assumed: seen dev to release; not documented] |
| Custom Navigator and remote buttons run Composer programming | Control4's dealer documentation, not on the VM | [assumed] |

No DriverWorks call is used beyond `C4:PersistDeleteValue` and those the
driver already makes. The box's fields come from the project's own rules
([`syncbox-behaviour.md`](syncbox-behaviour.md)) and the house measurements
above; nothing of Signify's login-walled documentation is used.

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
#598, #601, #602, #603, #604, #606.
