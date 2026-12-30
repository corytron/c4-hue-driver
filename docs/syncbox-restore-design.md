# 2.0 sync box restore: the scene before the sync, the room's light and the lifecycle of the sources

**Current sections** (a section marked *archived* keeps only a pointer; its history is in the archive file [`archive/syncbox-restore-design-history.md`](archive/syncbox-restore-design-history.md)):

1. [Contents](#contents)
2. [1. The problem and the owner's decisions](#1-the-problem-and-the-owners-decisions)
3. [2. #613: the return at the end of a room session](#2-613-the-return-at-the-end-of-a-room-session)
4. [3. #609: sources and their lifecycle](#3-609-sources-and-their-lifecycle)
5. [4. Control4 guidelines](#4-control4-guidelines)
6. [5. Interfaces](#5-interfaces) *(archived)*
7. [6. The build split](#6-the-build-split) *(archived)*
8. [7. Hardware measurements](#7-hardware-measurements) *(archived)*
9. [8. Open questions for the owner](#8-open-questions-for-the-owner)
10. [9. Out of scope](#9-out-of-scope)
11. [Sources](#sources)


The coordinator's contract for #613 (a room's sync session: the room's light is
captured when the room powers on or a Navigator starts a sync, and comes back
when the room powers off or a Navigator stops it: the scene that was on,
Hue's or Control4's, or a fade to off or to a warm white) and #609 (the sync
box driver's per-source choices, and what happens to them when a source is
deleted, re-added, replaced, renamed, moved or restored from a backup).
Written on 2026-12-05 against `main` at 9b499db (v2.0-beta.8, build 760, which
the house runs), on branch `design/syncbox-restore-613`. Status: **contract,
2026-12-05, amended three times the same day**: after three reviews (completeness,
accuracy of the API and Hue claims, implementability against the code), then
after **the owner's answers A1 to A4** (1.2), which move the capture and
the return from the stream's start and stop to the room's power and the
Navigator's click, add Control4 Advanced Lighting scenes and an optional
Control4 ambient sensor, and set the sun's margins at 30 minutes, and then
after **two adversarial reviews of that amendment** (fidelity to A1 to A4 and
completeness of the lifecycle; accuracy and buildability against the code),
whose findings and what was done about each are in 1.4. The
research behind the second amendment is
[`advanced-lighting-agent-research.md`](advanced-lighting-agent-research.md)
(the agent, with its probe plan AP1 to AP10 and unknowns U1 to U13), a survey of
Control4's ambient sensors and of sunrise and sunset in DriverWorks, and a
survey of the box driver's room and click signals; the coordinator archives
the last two in GitHub Discussions like the other research notes. The
amendments are in the text, not appended; no code yet. The PR for the build
says "Closes #613" and "Closes #609". Every builder works against this text; a
change goes through the coordinator.

It builds on #602's put-back ([`syncbox-awake-design.md`](syncbox-awake-design.md)
section 10, PB1 to PB14, and section 12) and keeps its rules where they still
fit: the pre-sync state still wins, nothing done to the synced lamps during
the sync is queued or applied, a lamp is held while it streams, and the late
window of R8 still holds as a person's word. It changes three of its rules
**for an area whose box reports sessions** (DD19 to DD25): the capture is
taken when the room powers on or a sync is started from a Navigator, not at
the area's start, so AC116's "the Watch look is the pre-sync state" goes (A2);
the lamps are put back when the room powers off or a Navigator stops the sync,
not at every stop of the stream, so PB3's trigger goes and a stop that nobody
clicked puts nothing back **in a session** (A4); and the capture is persisted (PB10, DD12). It
replaces PB14's and N2's "a scene that ran before the film comes back as its
colours, not moving" with the scene itself, and the "scene-aware restore is
#613, not this" notes of #602 and of the checklist's D21. **An area with no
open session** (a sync started from the Hue app with the room off, a stream
that no bound box names, an older box, a room that was already on when no
capture was held: RC137) **keeps #602's put-back unchanged** (DD25, OQ20). It follows #603 ([`syncbox-levels-design.md`](syncbox-levels-design.md))
and leaves it untouched; it reuses its room session and its off edges (5.8b).

**Markers.** [code: file:line] is `main` at 9b499db. [verified: doc] cites a
file under `~/c4-tools/reference/` (`LV2` =
`docs-driverworks-proxyprotocol-lightv2/source/includes/`, `API` =
`docs-driverworks-api/source/includes/`, `FUND` =
`docs-driverworks-fundamentals/source/includes/`, `BP` =
`FUND/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`) or a repository
document, a spec or a fixture. [house: ...] is a hardware finding recorded in
the repository or in an issue. [community: ...] is a public model or
integration (aiohue, openHAB), read, not measured. [reported: Sn] is a public
source of the Advanced Lighting research ([`advanced-lighting-agent-research.md`](advanced-lighting-agent-research.md)
section 11, with that document's trust letters A to E), read by research
passes on 2026-12-05 and not re-fetched; APn and Un are that document's probes
and unknowns. [assumed] is not measured
and not documented: the build treats it as a default and says so, and
section 7 lists the reads that settle it. #602's AFnn, ACnn, AMnn, PBnn,
Rnn and Nn name its facts, cases, measurements, rules and open items.
Placeholders: Living Room, Living Room TV, Evening, Apple TV, Game Console,
10.0.2.143 (bridge), 10.0.2.150 (box), 0A1B2C3D4E5F (box id),
001788fffe123abc (bridge id). The CLIP v2 and Control4 claims that nothing in
the repository or the SDK pages supports are tagged [assumed]; where a row's
only support was a working-note label, it now carries its primary source or
the tag. The project's location, the Hue bridge's and
the house's own names never appear in a log line, a Last Action text, a
fixture, a spec or a document. Labels in an evidence column that look like
EN4, K16, LL2, SC8 (d), LC6, R-b, R-d or R-e, and V1 to V14 (the smart-scene
checks of `smart-scenes-research.md` 7), name rows of the working notes the
four research agents wrote on 2026-12-05 and the coordinator archives in
GitHub Discussions; they are pointers for the archive, not evidence: each row
here says what it relies on, so none needs them to be read.

## Contents

- [1. The problem and the owner's decisions](#1-the-problem-and-the-owners-decisions)
- [2. #613: the return at the end of a room session](#2-613-the-return-at-the-end-of-a-room-session)
- [3. #609: sources and their lifecycle](#3-609-sources-and-their-lifecycle)
- [4. Control4 guidelines](#4-control4-guidelines)
- [5. Interfaces](#5-interfaces)
- [6. The build split](#6-the-build-split)
- [7. Hardware measurements](#7-hardware-measurements)
- [8. Open questions for the owner](#8-open-questions-for-the-owner)
- [9. Out of scope](#9-out-of-scope)
- [Sources](#sources)

## 1. The problem and the owner's decisions

### 1.1 What exists

Today, at every stop of a stream, #602 sends every lamp that streamed its
capture, its state from before the sync, in one PUT that fades over `PUT_BACK_FADE_MS` (3000
ms): on, brightness, colour, a gradient's points and an effect, with a late
command (R8) merged over it [code: `src/hue_bridge/bridge/entertainment.lua`
`put_lamps_back` 1503, `put_back_body` 1389, `state_body` 1304]. It has no
scene knowledge: the one scene it knows is a Hue Scene the person recalled in
the last 10 s of the sync, which is recalled again after the stream (PB11,
`recall_again` 1458). A scene that ran before the film comes back as the
lamp's colours at the capture, still: a dynamic scene stops moving, a
time-based scene stops running, and the room's other lamps, which never
streamed, keep whatever anyone did to them during the film (AC59, PB14).

Five things the code cannot do today, which the research found:

1. **The bridge driver keeps a scene's status, not its content.** The
   catalogue holds `{ rid, name, group_rid, group_type, id_v1, active,
   last_recall, auto_dynamic, speed }` and drops the scene's `actions`
   [code: `src/hue_bridge/bridge/hue_model.lua` 644-745], so it cannot say
   which lamps a scene holds or at what level, and it records no order of
   activation.
2. **Only a Hue Scene device's scene can be recalled.** `scenes:recall`
   needs a registry entry and answers "unregistered scene ignored" for any
   other rid [code: `scenes.lua` `entry_for_command` 2052, `recall` 2278,
   wired as `ctx.recall` at `src/hue_bridge/driver.lua` 2770]. A scene
   played from the Hue app, or one nobody imported, cannot be recalled by
   the put-back; the recall also has no completion callback, so a failed
   answer cannot fall back to the lamps' own put-back.
3. **No "bright".** Nothing in `src` reads a Hue light sensor's lux for this
   purpose, reads a Control4 ambient sensor or computes the sun. The only
   sunset code the project ever had (`periods.lua`, #568) went with #603.
4. **No room or click signal reaches the bridge.** The box tells the bridge
   `syncing` and `keeping` and nothing else (HELLO, STATE, STOP_AREA) [code:
   `src/hue_syncbox/syncbox/link.lua` 284-322]. A Navigator's disable click,
   a Room Off and a stream that ended by itself all arrive as the same STATE
   and the same area-inactive event, and #602's put-back is armed by the
   area's stop whatever caused it [code: `entertainment.lua` `transition`
   1191-1213, `start_restore` 1225-1238]. The box driver already knows the
   room's edges (#603's room session and its off-edge table, [code:
   `src/hue_syncbox/syncbox/levels.lua` 477-493]) and the Navigator's press
   [code: `src/hue_syncbox/driver.lua` 3689-3699, 1647-1657], but tells
   nobody.
5. **No history, and no Advanced Lighting client.** The bridge keeps the
   current view of its lamps and scenes only [code: `scenes.lua`
   `active_scenes` 1117-1133, `on_scene_item` 1876-1929], so "the scene that
   was on just before a moment" cannot be read back; and no code in `src`
   finds Control4's Advanced Lighting agent, asks it which scenes are active
   or activates one (no `SendUIRequest`, `RegisterDeviceEvent` or
   `GetProjectItems` for agents anywhere in `src`).

The sync box driver keeps one store keyed by a Control4 device id, the
Source Sync Modes (`syncbox_source_modes`, `src/hue_syncbox/syncbox/sources.lua`
90), and #609's first data point shows the Source Sync Modes row after the
game console's driver was replaced on 2026-12-04: "Game Console: Game
(guessed from its driver)". Section 3 reads that observation.

### 1.2 The decisions (owner)

Quoted or paraphrased from #613 and #609 and the brief that opened this work
(RD), and **the owner's answers of 2026-12-05 on this contract (A1 to A4)**.
Where an A differs from an RD or from a decision of 1.3, the A governs and the
row says it was amended.

| # | Decision | Date |
|---|---|---|
| RD1 | When a room's or zone's scene is recalled at the end, the lamps someone changed during the film are overridden "in deference to the original state". Changes to the synced lamps themselves during the sync are not queued either (#606 AQ4 reversed). The end of a sync fades: up to the original state "like at the movies", or away to off in a bright room. | 2026-12-05 (#613) |
| RD2 | #613 goes ahead now and takes #609 (source lifecycle) with it, on one branch and in one contract, this one. #608 is dropped. | 2026-12-05 (#613, #609) |
| RD3 | If the scene that was on before the sync is a Control4 Advanced Lighting scene that mixes Hue lamps with Control4's own loads (dimmers, switches, other drivers' lights), the restore must account for it and handle it. **Carried out by A1 and A2: the driver finds the agent, reads which scene is active and activates it again (2.7).** | 2026-12-05 (#613, added) |
| RD4 | The restore was: (1) a Hue scene on that lamp alone was active before the sync: recall it again at its level; (2) a scene on a room or zone that includes the lamp was active: recall the room's or zone's scene for the whole room or zone at its level, overriding what anyone did to the other lamps during the film; (3) the lamp was off before the sync: off again when the room is bright, a warm white at a moderate level when it is dim or dark; (4) the Advanced Lighting scene of RD3. **Amended by A2: the scene is the one active when the room powers on or a sync is started from a Navigator (not when the stream starts), it comes back when the room powers off or a Navigator stops the sync (not when the stream stops), and (3) reads "no scene was active and the lamp was off" (DD22).** | 2026-12-05 (brief) |
| RD5 | The pre-sync state always wins. Control4 is the orchestrator. No internet reliance: never a weather service. Minimise polling; prefer the event stream. Follow Control4's lighting guidelines; a departure only where Hue cannot do what Control4 expects, written down with its reason. **Amended by A3: "bright" is a Control4 wall device's ambient sensor where the dealer bound one, else the sun with a margin of 30 minutes; Hue light sensors, which the first version used, are built and tested but ship off (DD2, OQ21).** | standing |
| RD6 | Before anything acts on its own over the life of the system, decide per lifecycle case what is automatic, what is only offered and what is forbidden without a click; automation that makes a later manual fix harder is wrong. | `CLAUDE.md`, standing |

**The owner's answers, 2026-12-05** (#613, on this contract, PR #621; the text
as the owner gave it, in the order given):

> 1. **Mixed Control4 Advanced Lighting scenes:** measure an undocumented
>    route to the Advanced Lighting agent, after mining the internet heavily
>    for information on undocumented APIs; then give it a try.
> 2. **What comes back, and when:** if a Hue scene or an Advanced Lighting
>    scene that includes a device, zone or room the sync lights are part of
>    is active **when the room powers on or someone clicks to start sync on a
>    Navigator**, capture it and return to it **when the room goes back off**
>    after the film. If none was active, the default depends on the room's
>    ambient brightness: on a bright day the sync lights fade out and stay
>    off; on cloudy days or after dark they fade to a mild warm white.
> 3. **Bright or dim:** optionally use the ambient light sensors of Control4
>    wall switches and dimmers that have them. Otherwise use the system's
>    sunrise and sunset, offset: dark from 30 minutes before sunset to 30
>    minutes after sunrise.
> 4. **Triggers:** not films ending or stopping, but the room powering on,
>    powering off, or someone clicking to enable or disable sync from a
>    Navigator.

The brief that carried these answers into this amendment words answer 1 as
"how a driver can learn which ALS scene is active and activate one", and
answer 4's click as the sync box's Hue Sync button on a Navigator; the quote
above is the owner's own comment on #613.

| A | Carried out by | Where |
|---|---|---|
| A1 | the agent's route from the research (find it, read the active scenes and their members, activate one), measured by the probes AP1 to AP10 before it is switched on, with the Hue members restored by state wherever a probe or a call fails | 2.7, DD11, DD26, DD27, DD29, 5.12, RM14 |
| A2 | a capture at the room's power-on or a Navigator's click (the later of two, while nothing has streamed: DD23), as of the trigger, of the Hue scenes, the Advanced Lighting scenes and the lamps' state; the return at the restore trigger; no scene active **for a lamp, whether it was off or on**: off in a bright room, warm white in a dim one | 2.2, 2.3, 2.4, DD17, DD20, DD22, DD23 |
| A3 | Control4 ambient sensor (one device, dealer-bound), else the sun at 30 minutes before sunset to 30 after sunrise; Hue light sensors off by default | 2.6, DD1, DD2, DD13, DD24, 5.2, 5.8b |
| A4 | four events from the box; a stop that nobody caused is a self-stop and touches nothing; nothing depends on how long a sync ran | 2.2, DD16, DD19, DD21, DD25, 5.7, 5.8b |

**Settled by the answers and removed from section 8:** OQ1 (A1: the driver
activates the scene), OQ9 (A4: the length of a sync no longer matters), OQ10
(A2: the scene before the room turned on, not the Watch look), OQ11 (A4: how a
sync ended is the trigger itself) and OQ12 (A3: sensors, then the sun, and no
`Room Light` property). Where an answer left a reading open, 1.3 says which
reading the contract takes and section 8 asks (OQ14 to OQ23). **Where the
first amendment's reading went beyond or against the literal text of an answer,
the literal text now governs and the other reading is the question**: A2's
"if none was active" covers every sync lamp, not only one that was off (DD22,
OQ15); A3's two sources are the Control4 sensor and the sun (DD2, OQ21); A4's
four triggers are the only ones that act, and programming's Start, Stop and
Toggle Sync as triggers is an extension that OQ18 puts to the owner.

### 1.3 What this contract decides where the research disagreed

Moved to the archive (history, not current): [1.3 What this contract decides where the research disagreed](archive/syncbox-restore-design-history.md#13-what-this-contract-decides-where-the-research-disagreed).

### 1.4 What the two reviews of the answers' amendment changed

Moved to the archive (history, not current): [1.4 What the two reviews of the answers' amendment changed](archive/syncbox-restore-design-history.md#14-what-the-two-reviews-of-the-answers-amendment-changed).

## 2. #613: the return at the end of a room session

### 2.1 Terms

- **Trigger, session, self-stop.** A **trigger** is one of the four events of
  2.2 that the sync box driver sends the bridge: `room_on` and `user_enable`
  capture, `room_off` and `user_disable` return. A **session** is the span in
  which an area's capture is held (an **open session**): from the first
  capture trigger the bridge accepts to the return, or to the moment the
  capture is dropped (2.2, 2.3). A **self-stop** is any stop of the area's
  stream that no restore trigger caused: the film or the source ends, an
  input change, a resync that outlasts the keep window, the box's HDMI loss,
  the Hue app's stop, the driver's own plan stop, cure, re-seat or guard stop.
- **Held lamp, capture, late window, late command**: as #602's 10.2. The
  capture is `pre[rid]`; for an open session it exists from the trigger, for
  every lamp of the area (not from the area's start), and gains `scene`
  (2.3), `als` (2.7), `light` (2.6) and `streamed` (the lamp streamed in this
  session).
- **As of** a moment `t`: the state the bridge's own memory holds for `t` (the
  ring and the trail of 2.3) or, for the agent, the one read made at once (2.7).
- **Scene fact** (`cap.scene`): what was known as of the capture about the Hue
  scene that was active over the lamp, or nil. The **Advanced Lighting fact**
  (`cap.als`) is the same for the agent's scene (2.7).
- **Scope** of a scene: the lamps of its group (a room's devices' lights, a
  zone's lights) [code: `scenes:group_lamps` 968, which needs its `memo`
  table]. The **sync's scope**: the area's lamps and the lamps of the Hue
  room of each of them. One rule everywhere (2.2 step 3, 2.5, 2.6) uses the
  sync's scope; a lamp with no scene fact has no scope of its own.
- **Covered lamp**: a lamp that streamed, whose Hue scene fact or Advanced
  Lighting fact still holds at the return (the scene exists, its group still
  holds the lamp, and its target list, when known, names the lamp; for the
  agent's scene, the check of 2.7) and that the plan returns a scene for.
- **Word**: two kinds, one anchor.
  - A **Control4 word** is a command that reached the bridge for a lamp: any
    command (a light command, a group command, a Hue Scene recall, off, dim
    or level, a hold), whether sent or refused. A hold given to a streaming
    lamp is one too: today's `HUE_DIM` returns before it notes it, which 5.6
    changes.
  - A **Hue-side word** is a change a person or an automation made on the
    Hue side, defined narrowly in 2.5: an `on` flip, a step in brightness or
    colour on a lamp no dynamic or time-based scene is animating, or another
    scene becoming active over the lamp. It is never the animation of a
    dynamic scene, a slot transition, this module's own echo, Hue's late
    re-read of a fade or the burst of this module's own Advanced Lighting
    activation (2.5).
  - The **anchor**: a word counts when it came at or after `since`, where
    `since` = the later of the trigger's `at` less `LATE_COMMAND_S` and the
    moment the area first went active in the session, and before the restore
    sends. Control4 words are noted whenever they come; Hue-side words are
    buffered continuously while any area is active, kept, holds an open
    session or has a restore waiting (2.5), so the two kinds meet the same
    window. A word newer than the plan also cancels the deferred sends of 2.4.
- **Bright** (2.6): the verdict for a room.

### 2.2 Triggers, the session and the decision tree

**The four triggers** (A4, DD19). The sync box driver tells the bridge; nothing
else starts or ends a capture or a return (the wire is 5.7, the box's side
5.8b):

| Trigger | What it is | Does |
|---|---|---|
| `room_on` | the room powers on: Director's ON or input command, or the followed room's state leaving off, from a state that was positively off (#603's edge table, 5.8b). Several signals for one power-on (ON, then the input, then the room variable) are one trigger and the first defines `at` | captures, as of `at` less `LOOKBACK_S` |
| `user_enable` | a Control4 start of a sync: the Navigator's Hue Sync button when it starts one, or programming's Start or Toggle Sync (RC95, OQ18). It is sent when the write is queued, so a start the box then refuses (a Do not sync source, an offline box) still counts, which is harmless without a stream | captures (DD23: a Navigator's press replaces a capture nothing has streamed under, a programmed start keeps the held one): at the press for a Navigator, as of `at` less `LOOKBACK_S` for programming |
| `room_off` | the room powers off, by the wiring's own off edge (#603, 5.8b) | returns |
| `user_disable` | a Control4 stop of a sync: the Navigator's Hue Sync button when it stops one, or programming's Stop or Toggle Sync. Sent when the write is queued, so a stop the box refuses still returns; a return needs a lamp that streamed (step 4), so it is harmless without a stream | returns, with the room possibly still on (DD19, OQ19) |

A stop that none of these caused is a **self-stop**, and it is a trigger of
nothing.

**The session.**

1. *Open.* A capture trigger for an area with no capture held opens a session:
   the bridge takes the capture (2.3) and keeps it. A capture trigger while
   one is held follows DD23: **a return pending** is cancelled and the
   capture kept, whichever trigger it is (a room bounce, or a click right
   after a disable); **nothing has streamed in the session and no lamp
   streams**: a `room_on` or a Navigator's `user_enable` replaces the capture,
   a programmed `user_enable` keeps it (logged); **a lamp has streamed**: the
   capture is kept (logged), unless it is older than `SESSION_MAX_H` and the
   trigger is a `room_on`, which replaces it.
2. *During.* A sync may start, stop and resume any number of times. Each lamp
   that streams is marked `streamed`; the capture stays; **nothing is put back
   at a stop** (a self-stop, DD21): the lamps hold the last frame the TV
   streamed, as Hue leaves them, until the room goes off, someone clicks, or a
   person or an automation commands them; a stream that returns takes them
   again under the same capture. The Hue Light devices kept the pre-sync state
   (PB6b), so Control4 shows the room as it was. Words are noted all the time
   (2.5).
3. *Return.* A restore trigger arms the return: `stopped_at` is the trigger's
   `at`, `since` as 2.1. It waits until no lamp of the area streams, **at most
   `RETURN_WAIT_MAX_S` (60 s) from the trigger**, then
   `RESTORE_AFTER_S` (3 s), so that the dealer's Room Off programming has its
   second to speak (2.5); it runs the tree below **once** and consumes the
   capture. At the 60 s the tree runs for the lamps that do not stream and
   skips the others, and Last Action says how many (`N lamps still streaming:
   left`): a stream that never ends (the box offline, another app holding the
   area, a stuck guard hold) cannot hold a return for 14 h (DD28, RC135). A
   return armed while the area still streams (the box's own stop follows a
   Room Off by a second or two) simply waits; the capture is consumed when
   the return **runs**, not when it is armed, so the stop that a trigger
   itself causes is still a stop of an open session, and **neither that stop
   nor the STATE that follows the trigger drops the capture** (DD23). **The
   arming is persisted** (`return_armed_at`, 2.3), so a restart inside the wait
   runs the return after the first resync instead of losing it. A restore
   trigger with no capture held does nothing of its own: after a
   `user_disable`'s return, the later `room_off` finds none, and the stop of a
   stream that ran with no session is an ordinary stop of an area with none
   (DD25). A `room_off` that comes while an earlier return's recall or fade is
   in flight finds the capture already consumed and does nothing: the dealer's
   Room Off commands go through and replace the fade from where it is (RC38,
   RC138).
4. *No streaming, no return.* The tree runs only if some lamp of the area
   streamed during the session (`cap.streamed`): a Room Off in a room whose
   film never synced puts nothing back, recalls nothing and lights nothing,
   and the capture is dropped silently (there is no decision, so no event
   Lights Put Back either).
5. *Dropped without a return.* Nothing is sent to any lamp at a drop (DD28,
   OQ22): a lamp that streamed stays as the TV left it, and Last Action says
   so once. Per path:

   | Path | Why it drops | The lamps | Last Action |
   |---|---|---|---|
   | a hello that says the room is off, no return armed, the capture taken with the room `on` or `unknown` (DD23) | a `room_off` was missed: the box or the bridge was down, an update | nothing sent: a return from a missed edge could light a room at 03:00 | `held room state dropped: the room went off unseen; N lamps stay as the TV left them` |
   | the age cap `SESSION_MAX_H` (a `room_on` over an older capture replaces it; a resync that finds one that old drops it) | the session outlived any plausible film | nothing sent | `held room state dropped: older than 14 hours; N lamps stay as they are` |
   | Forget Pairing, an area change at the box | the capture belongs to a pairing or an area that is gone | nothing sent | `held room state dropped: the pairing changed` |
   | After A Sync Ends set to As Hue decides | no capture is taken at all | none | none |
   | a persisted record that fails its validation (2.3) | another bridge, too old, an area or a lamp gone | the first-sight capture of the lamps that stream (DD18) | none, a log line |

   OQ22 asks whether a drop where the room is known to be off should send the
   streamed lamps a bare off (which can never light a room); the contract does
   not, because a drop is not one of A4's four moments.

An area with no open session is not under any of this: its stream's stops put
the lamps back one by one exactly as #602 does (DD25).

**The tree.** Run once per area, in `run_restore`, after the wait above and
only under After A Sync Ends values that put the lights back. Inputs are read
at that moment, except each lamp's capture, scene fact and Advanced Lighting
fact, which were taken at the trigger and are never recomputed (2.3).

```
for every lamp of the area that streamed in the session and is not held by
another area, streaming now, or kept elsewhere (the checks of today's
put_lamps_back):

 0. A change reached it since `since` (a word, 2.5), or a PUT for it is
    pending or in flight: it is NOT put back, as today. A change that
    reached it counts only when it is a Hue-side word (2.5): the animation of
    a dynamic or time-based scene running over the lamp is no change that
    reached it, and neither is the burst of our own activation (DD26).
    Either is also a word for every scope that holds it (2.5).
 1. The latest late note for it (PB11) is a Hue scene the person recalled in
    that window: the scene is recalled again once, as today, with no fade
    (the person's own command). Late field notes merge over its capture, as
    today. This lamp takes no part in 2 to 4 below.
 2. Its Hue scene fact or its Advanced Lighting fact holds, the scene is
    eligible and nothing said a word in its scope (2.4, 2.5, 2.7): the lamp is
    COVERED. It gets no PUT of its own. The returns of 2.4 and 2.7 put the
    scene back for its whole scope: Hue recalls first, then the Advanced
    Lighting activation (DD27). If a return fails, the lamp gets its own
    put-back instead (the fallback); a return that another command
    superseded is left alone.
 3. Not covered, whether the capture says the lamp was off or on (DD22, A2):
      - a word in the sync's scope, or the room is bright, or a scene is
        returned for the lamp's room in this same restore: a bare off with
        the away fade (never a group off);
      - else, the room is dim or dark and Warm White Level is not 0 and
        After A Sync Ends is "Put the lights back": a warm white at the
        moderate level, with the come-up fade;
      - else a bare off.
 4. Only under Put each lamp back only, for a lamp captured on when
    `restore.EXACT_ON` is true (default false, OQ15), and as the fallback of a
    scene return that failed: the lamp's capture, with the late notes
    merged, the come-up fade (a gradient's points and an effect included, as
    PB3 and N2 say); a capture that says off is a bare off. A lamp with no
    capture state (`on` nil) gets nothing (PB4).
```

Under Put each lamp back only, steps 2 and 3 do not apply: every lamp gets
step 4.
Every lamp the plan covers is listed, with its reason, in the log; every
decision that is not the plain case says so in Last Action (2.9). Whatever the
plan sends later than the plan itself (a chained recall, an activation, a
fallback) is checked again when it goes (2.4, "Deferred sends").

**Never touched.** A lamp that never streamed gets no PUT of its own (AC59,
PB3), and the warm white never turns on a lamp that did not stream. It does
get a scene returned over it when it lies in a returned scope: that is RD1's
override, and the owner's own exception to D21's "nothing but the streamed
lamps" (section 4, departure 1).

### 2.3 What "the scene before the room turned on" is: the capture

**When.** At the first capture trigger the bridge accepts for an area (2.2), or
at a later one that replaces a capture nothing has streamed under (DD23), once
per session, in memory and persisted (below). The capture is taken for
every lamp of the area at once (the lamps of its entertainment configuration);
the lamps of the scopes it finds are only looked at, to know whom a return
reaches, and get no capture of their own.

It is **as of** a moment `t_cap` (DD20):

| Trigger | `t_cap` | The "on its way" overlay of PB2 (b) |
|---|---|---|
| `room_on` | `at` less `LOOKBACK_S` (3 s) | no |
| `user_enable` by programming | `at` less `LOOKBACK_S` | no |
| `user_enable` by a Navigator's press | `at`, the press | yes: a command on its way to a lamp is the person's intent |

`at` is the box's clock at the first signal, in epoch milliseconds (5.7); the
bridge reads the same controller's clock [assumed, and trivially so]. A
trigger whose `at` is more than `ACCEPT_PAST_S` (30 s) behind the bridge's
clock or `ACCEPT_FUTURE_S` (5 s) ahead of it is ignored and logged: a late
message must not capture a state that has moved on, and must not return at a
time nobody chose.

**What the bridge keeps to answer "as of"** (memory only, bounded, for every
lamp and group the bridge models while a bound box reports sessions, and
nothing otherwise, so a house with no such box behaves as before):

- *The lamp ring.* Per lamp, its newest views (the lights module's per-lamp
  model: on, brightness, colour, mirek, gradient, effect), each with the time
  the bridge heard it, kept for `RING_KEEP_S` (30 s) plus the newest older
  entry, at most `RING_MAX` (16); while a dynamic or time-based scene animates
  the lamp (`ctx.dynamic_over`) at most one entry per `RING_SPACING_S` (5 s)
  (a dynamic scene changes a lamp about once a second, `docs/edge-cases-hue.md`
  93 [community]), the newest view it leaves out held apart until a later
  entry supersedes it, so a static look that ends a dynamic burst is never
  lost. Filled by the lights module's per-lamp change
  (`entertainment:lamp_changed`, which runs after the model is updated, so the
  entry is the new view). **Seeded**: one baseline entry per lamp from the
  model, stamped time 0 ("before anything seen"), at the first resync after a
  start, at every full resync and when a box first reports sessions, so a lamp
  that has not changed since the driver started still has a view older than
  any `t_cap` (without it a Watch macro's first change would be the only entry
  and would read as the state before it); pruning keeps the newest entry older
  than `RING_KEEP_S`, which is that baseline for such a lamp. The view as of
  `t_cap` is the newest entry at or before it; with none at or before it (the
  lamp was first seen after `t_cap`) the oldest entry (first sight, PB2 (c));
  with no entry at all, the model's present view.
- *The scene trail.* Per Hue group (room or zone), a ring of at most
  `TRAIL_MAX` (4) records `{ scene, smart, action, from, to }`, stamped with
  the bridge's clock when a status item makes a scene active, when this module
  sends a recall or an activate (registered scene or not), and when the scene
  goes inactive or is deleted (`to`). The scene active over a group as of
  `t_cap` is the record with `from` at or before `t_cap` and `to` nil or after
  it. This extends `scenes.seq` and `active_seq` of 5.4, which clear at
  inactive and so cannot answer "as of" [code: `scenes.lua` 1899-1901,
  1979-1981, 2308-2386 are the hook points]. **Seeded**: at every full resync
  each scene already active gets a record with `from = 0`, so that a `t_cap`
  earlier than the resync (a bridge restarted an instant before the room
  powered on) still finds the scene that was on; a group with no active scene
  has none. The seed carries no time, so after a restart a scene recalled just
  after `t_cap`, before the resync read it, reads as active before it and is
  returned: a known limit, accepted (#637).
- *The agent.* Nothing: it keeps no history. One read, made when the message
  arrives and in any case no later than `ASOF_READ_MAX_S` (3 s) after `at`,
  with the scenes' `is_active` as the agent says (2.7). Tracking follows the
  lamps' reports, so it lags a scene's activation by the ramp and Hue's round
  trip, and a read this soon still shows the scene that was on before the
  Watch macro's burst [assumed: AP8, AP9 and AP10 measure the lag, RM14].
  **The read is later than the first signal, and the contract does not
  pretend otherwise**: in the followed-room wiring the ROOM message goes out
  when the room's change is reported, after its 1000 ms settle (5.8b), so the
  read is a second or more after `at`, and a Watch macro's own Advanced
  Lighting activation may already have run and tracking may already report it
  active. The read is therefore evidence of which scene is active, not of
  when: the capture keeps a scene only if its targets agree with the lamps'
  views as of `t_cap` (2.7 "The capture", DD29), which a Watch scene
  activated after `t_cap` does not.

**What is captured.** Per lamp: the lamp's state as of `t_cap` (`cap`, PB2's
fields, `source = "session"`); the Hue scene fact; the lamp's covering
Advanced Lighting fact (2.7); `light` (2.6: a Hue sensor's reading now, kept
only when the verdict rests on a sensor, and the box's `ambient` verdict from
the message); `streamed = false`. Per session: the trigger, `at`, the area and
`room_at`, the box's view of the room when the capture was taken (`on` for a
`room_on`; for a click the box's view then: `on`, `off` or `unknown`), which
decides what a later hello may drop (DD23).

**The Hue scene fact**, for each lamp:

1. Candidates are the scenes the trail says were active as of `t_cap` over a
   group that holds the lamp: ordinary scenes whose status then was `static`
   or `dynamic_palette`, and time-based scenes whose `state` was `active`
   while `smart_fresh`, registered or not (`scenes:active_scenes` 1117). Nothing
   is read when the scene catalogue has not synced (`scenes.synced`, RC14).
2. A candidate covers the lamp when its group holds the lamp
   (`group_lamps(group, memo).set`) and, when the candidate's target list is
   known, names the lamp (RC11). A target list cut at `SCENE_TARGETS_MAX` is
   unknown, not short (5.4). A scene whose group type is not `room` or `zone`
   (`bridge_home`, a service or private group, or a group that is not cached)
   is not a candidate that can be recalled: if any such scene was active over
   the lamp, the lamp has no fact (RC9, RC10).
3. A scene recalled less than `PUT_SETTLE_S` before `t_cap` counts as active
   even if the catalogue has not heard it (`scenes` stamps every recall it
   sends, RC12): the stamp is a trail record; it wins over any scene of an
   overlapping group that was active before.
4. **At a Navigator's press only** (no lookback): if `busy(rid)` is true for
   any lamp of a candidate's scope, the candidate is dropped (RC13): a
   per-lamp command on its way will end the scene in Hue within a second (one
   lamp changed, [verified: `docs/design.md` 1065-1068;
   `docs/smart-scenes-research.md` 7, V11]), the catalogue has not heard it,
   and the lamp's capture already carries that command (PB2 (b), AC116). At a
   `room_on` the lookback does this work: a command that reached the bridge
   after `t_cap` is in neither the view as of `t_cap` nor the trail, and the
   capture is the state before it.
5. **Winner** among the remaining candidates, in this order: a time-based
   scene beats the slot scene it is playing (`scenes:slot_scene`, 5.4); the
   higher activation sequence wins (`seq`, stamped by the scenes module when
   it hears a status become active or sends a recall; at a resync scenes
   already active are ordered by `last_recall`, the later first, and a
   time-based scene with no order known counts as the oldest); with no order
   known, the narrowest group wins; then rid order. The winner's fields make
   the fact:

```
fact = { scene = <rid>, smart = bool, name = <text, capped, for texts only>,
         action = "static" | "dynamic_palette" | "activate",
         group_rid, group_type = "room" | "zone",
         level_now = <number | nil>,       -- the mean of the lamps' views over the scene's targets, as of t_cap
         level_design = <number | nil>,    -- the scene's own mean level (hue_model, 5.4)
         targets = { rid, ... } | nil,     -- the lamps the scene lists, or nil: unknown (none listed, or cut)
         seq = <number> }
```

`action` follows the status as of `t_cap`, never a bare `active` (which would
start a dynamic scene the person recalled as static): `static`,
`dynamic_palette`, or `activate` for a time-based scene.

**`level_now`** is the mean of `brightness` over the fact scene's `targets`
whose lamp view as of `t_cap` is on, read from the ring; nil when `targets` is
unknown or none of them is on (RC16). **The group's `dimming.brightness` is
not used**: Hue derives it for the whole group as the average of the lights
that are on [community: `docs/edge-cases-hue.md` 37], so it moves with a lit
lamp the scene does not list (RC11), an auto-grown lamp (RC25) or an
unreachable one, with no dimming at all. [assumed: with no dimming the lamps'
views equal the scene's levels within the rounding of Hue's brightness; RM5
reads one scene both ways.]

**What is not read from Control4 for a Hue scene.** The scene Control4's tile
shows is not used, only Hue's status (RC5): a scene that a hand change ended
is not the pre-sync state; the exact per-lamp capture holds the hand change.
The Advanced Lighting scenes are the agent's own answer (2.7), a different
thing from a tile.

**The Watch flow (DD17).** The commonest start of a film is a Control4 Watch
macro: the room powers on, the lights dim (a Hue Scene recall, or an Advanced
Lighting scene's per-lamp commands) and the sync starts, within a second or
two. The capture is as of the room's first signal less three seconds, so what
the macro did is not in it: after the film the room returns to what was on
before Watch, an Evening for example, and not to the Watch look. This reverses
#602's AC116 for an area with a session (it brought the Watch look back); an
area with no open session keeps AC116 (DD25). A dealer who wants the Watch
look, or any other look, after the film says so with programming on the event
Lights Put Back (2.5, 2.9).

**Keeping the capture** (DD12, DD23). The record is stored under one persisted
key, `restore_session`, through the module context [code: `levels.lua`
237-242 stores its record the same way]. The entertainment module's context has
`persist_get` and `persist_set` only [code: `src/hue_bridge/driver.lua`
637-638: `new_entertainment()` is built on `module_ctx`, 2726-2728], and persisting an empty value removes nothing [verified:
`API/26.5_persistence/_4-PersistSetValue.md`], so the coordinator adds a
**`persist_delete`** that calls `C4:PersistDeleteValue` [verified:
`_2-PersistDeleteValue.md`; `src/hue_light/driver.lua` 154 uses it], and the end
of the session deletes the key. The record is `{ v, hue_bridge_id, saved_at,
areas[area_id] = { at, trigger, room_at, return_armed_at, return_ambient (the
room_off's wall sensor verdict, for a return resumed after a restart, RC133), ambient, als,
lamps[rid] = { cap fields, streamed }, scenes[scene rid] = <scene fact> } }`.
**`hue_bridge_id` is the Hue bridge's own id** (`state.creds.bridge_id`, the
form of `001788fffe123abc`), not Control4's device id (`module_ctx.bridge_id`
is `C4:GetDeviceID()`): only the Hue id protects against a project restored
against another bridge. **Size**: a scene fact is stored once per scene rid and
referenced by the lamps (its target list can name 48 lamps), at most
`PERSIST_MAX` (64) lamps per area and 128 in all; an area over the bound is
held in memory only, logged once. It is written at the capture, at the arming
of a return (`return_armed_at`) and on a change of `streamed`: **the first lamp
that streams writes at once**, because the return's condition is that some lamp
streamed and a reload inside a debounce must not lose it; later flips are
debounced to one write in 5 s. A lamp that joins the session with a capture
that already streamed is such a change of `streamed` for the record (#637).
After a start the bridge applies it at its
first resync, only if the Hue bridge id is the same, its age is at most
`SESSION_MAX_H`, the area and each lamp still exist, and **the first hello of
the area does not contradict it** (`session.reconcile`, 5.13): a hello that
says `off` drops a capture taken with the room `on` or `unknown` unless a
return is armed (a `room_off` was missed: never restore from a missed edge,
DD23); a hello that says `on` or `unknown` keeps it; until a hello arrives it
waits, unapplied. **An armed return** whose `return_armed_at` is within
`RETURN_RESUME_S` (120 s) of the restart runs once after the first resync (a
restart inside the wait must not lose the return, and a hello of `off` there
only confirms it); an older one is dropped as a missed edge. Scene facts are Hue rids that the
eligibility checks of 2.4 validate at use; the Advanced Lighting fact is the
agent's scene id and name, which the return verifies against the agent before
it acts and never acts on when either differs (2.7; SL13). No Control4 device
id is stored, so a project restored from a backup that renumbers everything
turns the fact into the Hue-state restore, never into a wrong scene. A
reload in the middle of a sync with no valid record falls back to a
first-sight capture: **a driver reload mid-sync (`cap.source ==
"first_sight"`) takes no scene fact and no `light` reading** (DD18, RC18): the
lights resync before the scenes [code: `src/hue_bridge/driver.lua` 920-935;
`docs/scenes-design.md` 58], so the catalogue has not synced at that moment,
and later it may name a scene recalled during the film. Such a lamp has its
own state only (PB10).

### 2.4 The recall: which scenes, how, at what level

**One recall per distinct scene** among the covered lamps of the area,
`kind` `scene` (a `PUT /scene/<rid>` with `recall`) or `smart` (a `PUT
/smart_scene/<rid>` with `recall.action = "activate"`). The plan orders the
recalls oldest `seq` first, wider group first when no order is known; recalls
whose scopes overlap run one after the other (the next starts when the
previous answers, whatever the answer, and only after the checks of "Deferred
sends"), the others at once. A lamp in two recalled scopes gets both, the
later one last (RC4). **The Advanced Lighting activation of 2.7 follows the
last recall's answer** (DD27), so that a lamp which both cover ends in the
agent's targets.

**Eligibility at the restore.** A Hue scene is recalled only if, at the restore:

- it still exists in the catalogue (RC22) and its group still holds each
  lamp it is recalled for (RC24);
- its group type is `room` or `zone`, its scope is complete
  (`group_lamps(...).complete`: false for an uncached group or a room device
  missing from the cache; a service or private group reads complete with no
  lamp, so the refusal rests on `group_type`, RC10), and **every lamp of its
  scope is a lamp of the sync's scope** (DD5, RC9, RC10): a room that is one
  of the sync's rooms qualifies, a zone inside the sync's rooms qualifies, a
  zone that also holds lamps of other rooms does not;
- **no lamp of its scope is streaming, held by another active area, or kept
  by another area** (PB8, RC29): a recall that reaches a streaming lamp is
  unmeasured and could end its stream (AM26 (c) [assumed]); the area's lamps
  then take their own put-back and Last Action says why;
- **nothing said a word in its scope** (2.5, RC33 to RC35);
- the bridge is reachable: `ctx.recall_scene` returns true when the PUT
  started. When it cannot start (bridge away), the covered lamps take their
  own put-back at once, through the light queue's retry (30 s, then the
  device is told the state the bridge knows, #428 D8).

**The body.** `PUT /scene/<rid>`, `recall = { action, duration, dimming? }`.
`duration` is the come-up time of 2.8 in ms [verified for a static recall:
`recall.duration` fades a scene in, `docs/tap-stop-design.md` 241 (S1),
`docs/status.md` 419-428, hardware 2026-11-09]. **That a `dynamic_palette`
recall honours `duration` (the palette fading in) and `recall.dimming` is
[assumed]**: `docs/scenes-design.md` 53 and `docs/edge-cases-hue.md` 89 list
`duration` as to be confirmed, and V11 measured group brightness only; RM3
and RM4 cover a dynamic scene. A time-based scene's activate carries no
`duration` (V6: accepted, effect unknown).

**The level, "at its level".** The recall puts the scene back at the level
the room had at the capture. Hue keeps a scene active through a group dim
(V11), so the planner compares `level_now` with `level_design`
(`LEVEL_TOL` = 5), both as 2.3 defines them:

| Case | The recall |
|---|---|
| `level_now` or `level_design` unknown, or they differ by 5 or less | as designed: no `dimming` |
| they differ by more than 5 (an ordinary scene, static or dynamic) | `dimming.brightness` = `level_now` (rounded, 1 to 100): every lamp at the lamps' mean level. A scene whose lamps sat at different levels is **flattened** to that one level (departure 6). That is the smaller surprise: the scene's own look would jump a dimmed late-night room brighter, and a per-lamp PUT after the recall would keep the exact dim but end the scene in Hue (V11) |
| a time-based scene | `activate`, no `dimming` (DD7, RC8) |

The rows are a build default until RM4 and RM5 measure what `dimming` does to
a scene with different lamp levels (flatten or scale; if it scales, nothing is
lost) and what a group dim does to per-lamp ratios; the planner's constants
and these rows are all that changes. [assumed: a dynamic recall takes
`dimming`.]

**If the recall does not move the lamps in the TV's last frame (RM3).** The
plan carries the ladder `restore.LADDER`, an ordered list of rungs chosen by
one constant, so that RM3 changes the constant and not the contract:

| Rung | What it sends | Note |
|---|---|---|
| `recall` | the recall above, once per scene | always |
| `repeat` | the same recall once more, `REPEAT_AFTER_S` (2) after the first answers `ok` | for a room the first recall left in the TV's frame |
| `after_puts` | each covered lamp that streamed gets its capture, with the fade, on the last recall's answer: the exact pre-sync state, dim included | a per-lamp change ends the scene in Hue (V11), so the scene's tile and the keypad LEDs bound to it read `inactive` through the scenes bookkeeping although the room looks like the scene; hence the last rung |

Shipped: `restore.LADDER = { "recall" }`. The view cannot confirm that the
lamps moved (the stream never changes the view, AF10); RM3 is the owner's
eyes on the first restore.

**The answer.** `ctx.recall_scene(rid, opts, done)` calls `done` once:
`"ok"` (the PUT answered 200), `"failed"` (a failed or missing answer, a 404
for a scene deleted during the film, a timeout, or a registered scene that was
re-linked, forgotten or gone while the PUT was in flight), or `"superseded"`
(a later recall or off of the same scene took over: `recall_gen[rid] ~= gen`).
**Currency for an unregistered scene is `recall_gen[rid] == gen` alone**:
`scenes:still_current` answers false for any rid with no registry entry
[code: `scenes.lua` 2071-2077], so reusing it would answer `superseded` for
every scene played from the Hue app, which is the case this feature exists
for, and `superseded` sends nothing (no fallback on a 404). `"failed"` sends
each covered lamp its own put-back (the capture with the late notes merged,
the fade) through the check below; `"ok"` sends the next rung's sends where
the ladder has them; `"superseded"` sends nothing, because the person's
command is the newer word and a put-back would undo it.

**Deferred sends.** The plan is made once, at T0, when the wait ends.
Whatever goes later than T0 (a chained recall, a `repeat`, `after_puts`, the
fallback of a `failed` answer) is checked again when it goes, per lamp, and
skipped and logged when the lamp streams again, is held by another active
area (`held_active`), is `busy` (a light-queue PUT pending or in flight), or
has a word newer than T0 (a Control4 command in the 240 ms or so before a
recall answers, a Hue-side word, 2.5). A chained recall n+1 asks `said(scope,
T0)` again before it goes and is cancelled for its scope by a newer word, and
the Advanced Lighting activation asks it too for the scene's Hue members
(2.7). The
lamps' captures are dropped at T0 as today, which does not matter: `asked`
records every word for every lamp, whatever its capture (2.5), so a skipped
lamp stays protected. The decision is **complete** when every recall has
answered or timed out and every follow-up send has been issued or skipped;
that moment writes Last Action and `Last Put-Back` and fires the event Lights
Put Back (2.9).

**What the recall does for Control4.** The scenes module's own bookkeeping
runs for any recalled scene, registered or not: the catalogue's status, the
`other_active` message to the Hue Scene devices of overlapping groups
(`send_other_active`), the group level it assumes while `dimming` is given
(`assume_level`, with `restore_level` on a failed answer), `HUE_SCENE_STATE`
to the scene's own device when it has one [code: `scenes.lua` 2308-2395].
Hue Scene devices' tiles and keypad LEDs therefore agree with Hue after the
restore (2.9). The internal recall never counts as a Control4 command: it is
not fanned out as a word (`note_asked` is called by the dispatcher, not by
`scenes`, [code: `driver.lua` 1868, 1884]).

**After the return left.** A stream that starts after the return was sent is a
new stream: the room's next `room_on` or a click opens a new session with a
new capture, which reads the returned scene through the trail (RC12, RC20);
with no trigger (an app start with the room off) the area has no open session
and #602's per-stop put-back applies (DD25). The lamps of a returned scope that
the new stream takes are held by it, and the room's other lamps stay in the
returned scene for the rest of the film. That is the result the owner's rules
give, not a fault: the return was sent when the stream was off (RC39).

### 2.5 A person's word as the room goes off beats the automatic return (DD3)

RD1 overrides what was done during the film. It does not override a person who
speaks as the room goes off. The case this adds to R8: a Goodnight (Room Off
and the room's lights off) given in the seconds around the trigger reaches the
room's non-streaming lamps at once and stays, and a whole-room return 3 s later
would light them again. Room Off programming that sets the lights is the
dealer's way to keep the room dark; the return only fills silence.

**The rule.** A word, as defined in 2.1, for any lamp of a scene's scope
cancels that scene's return (its covered lamps take their own put-back, which
is itself subject to PB11 and PB13 as today). A word for any lamp of the
sync's scope also cancels the warm-white rule of 2.6 for the area's lamps, and
a lamp that was off goes back off. **One window for both kinds of word**: from
`since` (`LATE_COMMAND_S`, 10 s, before the trigger, never earlier than the
moment the area first went active in the session, RC37) to the moment the
restore sends, which includes the wait after the trigger (until no lamp of the
area streams, then `RESTORE_AFTER_S`, 3 s, 2.2). The same constant covers all
of it (AM17 measures whether 10 s is enough). A change made earlier in the
session, after a self-stop for one, is not a word: it is overridden at the
return (RD1, OQ2).

**What counts, by path.**

| A word is | Noted by | For |
|---|---|---|
| a light command (HUE_SET, HUE_DIM), sent or refused; a hold counts even for a streaming lamp (5.6) | `entertainment:asked(rid, word, how)` | its lamp |
| a zone or room light's group command | `zone_lights` calls `asked` for each member lamp | each member |
| a Hue Scene's recall, off, dim or level | `note_asked(nil, word, scene_rid, "group")` fans out to each lamp of the scene's group (`driver.lua` 1868; the whole home's lamps for a `bridge_home` scene) | each lamp of that group |
| a load group's request | the same notes as its member commands | its members |
| a Hue-side `on` flip of a lamp that is not streaming | `entertainment:lamp_changed` | its lamp |
| a Hue-side step in brightness or colour of a lamp that no dynamic or time-based scene is animating | `lamp_changed`, with `ctx.dynamic_over(rid)` | its lamp |
| another scene becoming active over the lamp (the Hue app, a Hue switch, an automation, a schedule starting), not recalled by this module and not the lamp's own pre-sync scene | `scenes` tells `ctx.scene_activated`; the driver calls `entertainment:scene_word` | each lamp of that scene's group |
| a change that reached a held lamp since `since` (PB13, re-anchored for a session: not its stream's end), or a PUT pending for it | `cap.reached`, the light queue | its lamp |

**Which Hue-side changes are words, narrowly.** The Hue event stream reports
a lamp's view whenever it changes, and `lights.lua` hands every view change
to the entertainment module without a cause [code: `lights.lua` 1124-1140;
`entertainment.lua` 1154-1176]. Left as "any change", a dynamic scene would
cancel its own recall: it animates its lamps all the time, "light updates
arrive continuously, one container per second at most"
[community: `docs/edge-cases-hue.md` 93], and a time-based scene's slot
transitions change views too. So:

- an `on` flip is always a word;
- a change in brightness, colour, mirek, gradient or effect is a word unless
  `ctx.dynamic_over(rid)` says a dynamic or time-based scene is animating
  the lamp (a scene with status `dynamic_palette`, or a time-based scene
  `active`, whose group holds the lamp, [code: `scenes:scene_running_on` 1213
  reads the same for a grouped_light; 5.4]). For such a lamp the signals are
  the `on` flip and another scene becoming active; a hand dim under a running
  dynamic scene is left to the level rule of 2.4;
- the same filter applies wherever `cap.reached` is set from a view change
  (step 0 of 2.2): the animation of a dynamic scene resuming on a held lamp
  after its stream is no change that reached the lamp. A lamp with no running
  scene keeps today's rule (any view change after the report, PB13), so
  beta 8's behaviour for plain lamps is unchanged;
- a lamp that is **held but never streamed** (it has a capture with
  `streamed` false, or none) is not streaming, so its Hue-side changes are
  words like any non-held lamp's (today `lamp_changed` ignores a capture with
  no `normal_at`, [code: 1161]);
- a lamp that **streamed before a restart and does not stream after it** has
  given its normal report before the record is applied, so that moment stands
  for the report (`normal_at`): its Hue-side changes from then on are words, as
  without the restart. The resync's own reads tell no change and are none
  (#637). The same stamp serves #602's put-back when no bound box manages the
  area any more and its session ends at the stop: a command or a change that
  comes to such a lamp after that, before the put-back is sent, counts as
  having reached it, and the lamp is left alone;
- when the scene read (`GET /scene`) of the first resync after a start fails,
  the scene catalogue is empty and `ctx.dynamic_over` knows no running scene:
  until a full resync has read the scenes, a dynamic scene's own animation of a
  lamp counts as words.

**What does not count.** The echo of this module's own PUTs (`self.own[rid]`),
the recall's own echo on any lamp of its scope (the recall is internal, so
no word was recorded for it: `self.recalled_until`), and Hue's late re-read
of a fade [verified: `docs/tap-stop-design.md` 236, the bridge reads a lamp
about 10 s after a fade's planned end and emits a correcting value, 57.31
against 57.6]. All three share one window per lamp: from the send until its
answer plus `PUT_SETTLE_S`, plus, for a faded PUT or recall, the fade length
plus `HUE_REREAD_S` (10). **The burst of this module's own Advanced Lighting
activation** is a fourth: the per-lamp commands that the agent sends the scene's
Hue lamps arrive at the bridge as ordinary light commands, and those for the
scene's lamps from the send until `ALS_BURST_S` (5 s, which AP9 and AP10 measure) later
are this module's own, not words (DD26). The same window covers the recall of
a Hue Scene device that the activation causes (the dispatcher's fan-out
for the scene's group) and `entertainment:scene_word` for a scene whose group
overlaps the activation's lamps: `als.BURST_S` is applied in `asked` and in
`scene_word` alike. A person's command inside that window is not seen as one,
a cost that is a few seconds long. `own` is stamped when the light queue sends the PUT
and when it answers (`e:sending`, `e:sent`, [code: `driver.lua` 841-850]) for
a body this module queued, not when it queues it, because the queue paces the
PUT and the echo can come later than `PUT_SETTLE_S` after the queueing. Also
not a word: a change before `since`, and any command during the film earlier
than `since` (overridden, RD1). Control4 words are never filtered by these
windows.

**Storage.** `entertainment.words[rid]`, a list of `{ at, how }`, at most
`LATE_KEEP` (16) per lamp. Entries are dropped by age against the oldest
`since` that any waiting restore could need, never by a fixed age while one
waits (a kept area, `KEEP_CAP_S` 25 s, plus the wait of up to 12 s plus the
10 s window reaches 47 s); with none waiting, entries older than
`WORD_KEEP_S` (60 s) drop when one is added. Memory only. `asked` records every word it
is told about for every lamp, held or not, whatever the word (a nil word, a
hold, a level and a refused command included): today it keeps `on_way`
fields for an unheld lamp and drops the rest [code: `entertainment.lua`
1008-1017]. Hue-side words are recorded **continuously while any area is
active, kept, holds an open session or has a restore waiting**, not only after
a stop, so that the anchor above holds for both kinds; with no area in any of
those states nothing is recorded.

**The late scene as a word.** A late Hue Scene recall by the person (PB11)
is also a word for the scope of the scene it recalls: the pre-sync scenes
over those lamps are cancelled, and the person's scene is recalled again as
PB11 says.

**Control4 programming that wants the room back.** Room Off programming runs
at the same moment as the `room_off` trigger and sends its commands within the
wait: they are words, so the automatic return yields to them; that is how a
dealer keeps a room dark after a film. Programming started by the new event
Lights Put Back (2.9) runs when the decision is complete, after every return
has answered and its follow-up sends were issued, so it wins by order over
what the restore sent. Either gives a dealer the pattern "when the room goes
off, activate Control4 scene X" with no conflict. **The event Sync Stopped
(event 2) fires at the area's stop, which under sessions can be hours before
the return, so it is no longer the moment the return happens**; the manual says
so. An Advanced Lighting scene started at Lights Put Back re-drives its Hue
members mid-fade, and a per-lamp change ends the returned Hue scene in Hue
(V11); the manual says so (2.7). With two boxes the event is bridge-wide: the
dealer's condition reads the variable that names the area (2.9). The manual
says it.

### 2.6 The default: the lamp that was off, and "bright"

**Which lamps.** Every lamp that streamed and that no return covers, whether
its capture says `on = false` or `on = true` (DD22, A2: "if none was active" is
not conditioned on the lamp having been off). A lamp with no capture state
(`on = nil`) gets nothing, as PB4 says. `restore.EXACT_ON` (default false)
would keep a lamp captured on at its exact state (step 4 of 2.2, OQ15).

**Off or warm, in order.** Under "Put each lamp back only" this table does not
apply: a lamp captured off gets a bare off, whatever the room's light (the
#602 behaviour), and a lamp captured on its exact state (step 4 of 2.2).

| # | Condition | The lamp gets |
|---|---|---|
| 1 | a word in the sync's scope (2.5) | a bare off, the away fade |
| 2 | the lamp's room, or a room whose lamps include it, has a scene returned in this restore (the room comes back lit by its own scene, and the lamp was no part of it, RC45) | a bare off, the away fade |
| 3 | the verdict for the lamp's room is bright | a bare off, the away fade (A2: "fade out and stay off") |
| 4 | Warm White Level is 0 | a bare off, the away fade |
| 5 | otherwise | **warm white** (A2: "a mild warm white"): on, brightness `Warm White Level` (default 40 %), `color_temperature.mirek` 370 (2700 K) clamped to the lamp's own mirek range, `dynamics.duration` = the come-up time |

A bare off is `{ on = { on = false }, dynamics = { duration = away } }`
(PB3's body for an off capture), sent only to this lamp, never to the
group (a group off would end the scenes of lamps that did not stream, V9).

**The warm white body.** Capability-aware, per lamp, from its model
(`hue_model.caps`, 458): a lamp with colour temperature gets the mirek
(within `mirek_min` to `mirek_max`, `state_body` already clamps, 1304);
a colour-only lamp gets the xy of 2700 K (0.4599, 0.4106 [assumed: the usual
CIE 1931 Planckian values; the spec checks them against the Kim cubic
approximation]); a white-only dimmable lamp gets on and brightness only; the
level is never below the lamp's `min_dim`. A gradient strip gets the flat
warm white and no gradient points; whether its mirek is taken is RM11. The
level is `settings.warm_level` (the dealer property, 2.8, 0 meaning never)
and the kelvin is `restore.WARM_KELVIN` (a constant, 2700, the house's Default
On colour, `docs/turn-on-design.md`).

**Bright: the verdict for a room** (`daylight:verdict`, 5.2), asked once per
room per restore. The sources, in the owner's order (A3, DD2), the first that
is usable decides:

1. **A Control4 wall device's ambient sensor** that the dealer bound to the sync
   box (DD24, 5.8b). The box judges its own reading and sends a verdict,
   `ambient` = `bright` or `dim`, with each trigger's message: the last
   reading before `at` at a capture, the last reading then at a return.
   The sensor is the box's room's, not a Hue room's, so one verdict serves
   every lamp of the area; one device can be bound. Not usable: no binding, no
   reading since the bind settled, **a dim reading older than `DIM_TRUST_S` =
   6 h** (the device reports on change only, so a bright reading stands however
   old, silence being a steady room, but a night reading that outlived the
   night is the failure that ended the owner's Modern Forms use of this
   sensor, #233; the sun then decides, which is the same answer whenever the
   sun also says dark), or the box is older. Source: "wall sensor".
2. **A Hue light sensor in the lamp's room**, where one exists (the house has
   none). **Off by default: `daylight.USE_HUE_SENSORS` is false until RM9
   measures the thresholds (DD2, OQ21); sources 2 and 3 are skipped while it
   is.** The valid `light_level` readings of the sensors whose Hue room is
   the lamp's room (`motion:light_levels()`, 5.3): `enabled` not false, `valid`
   not false (the flag is a deprecated field that is still sent [verified:
   `docs/motion-hue-research.md` 140]; a missing flag counts as valid), the
   sensor's zigbee status connected, a lux within 0 to 100 000, and the bridge
   not away. If there are any, the highest is the room's reading, compared with
   `ROOM_BRIGHT_LUX` (100). Source: "light sensor".
3. **The outdoor Hue sensor** (off by default with source 2). A Hue sensor in
   no room whose model is an outdoor one: `model_id` SML002 (the fixture's porch sensor,
   `tests/fixtures/hue_motion.lua`) or SML004 [verified: `docs/motion-hue-research.md`
   85, Philips' own table of the outdoor models]; `motion_model.lua` keeps
   `model_id` and `product_name`. Same, with `OUTDOOR_BRIGHT_LUX` (400), the
   lux of sunset itself [assumed]. Source: "outdoor sensor". An unplaced sensor
   of any other model is ignored (an indoor sensor left unplaced would be
   judged by a sunset threshold, RC86); a sensor in another room is not
   borrowed (RC56).
4. **The sun** (A3). Bright when `sunrise + SUN_MARGIN_MIN <= now < sunset -
   SUN_MARGIN_MIN`, with `SUN_MARGIN_MIN` = 30: **dark from 30 minutes before
   sunset until 30 minutes after sunrise**. The times are worked out from the
   project's latitude and longitude in epoch seconds, so the time zone and
   daylight saving never matter (5.2), and the location is read at every
   verdict, so a dealer's change applies at once (the SDK's `OnLatitudeChanged`
   and `OnLongitudeChanged`, events 53 and 54, would serve a cache and none is
   kept, [verified: `API/7_event/_1-RegisteringforSystemEvents.md`]). A day
   shorter than the two margins together has no bright window and reads dark
   (RC96). Source: "sun". The Scheduler agent's own sunrise and sunset
   (`GET_SUNRISE_SUNSET`, which Snap One's library asks for) replaces the
   calculation as the first source only after the probe AP6 passes, the
   calculation staying its cross-check (DD13, 5.2).
5. **No usable location** (unset, unparsable, out of range, 0 and 0, or a
   controller clock before 2020): the stand-in, sunrise 07:00 and sunset 19:00
   by the controller's local clock, with the same margins, logged once and said
   in Last Action as "clock". Polar day (the sun up all day) is bright, polar
   night is dark.

**How a sensor's two readings combine** (sources 1 to 3; DD1). The reading
taken for the capture, before the film, and the reading at the return:

- reading at the return dim: dim (the room is dark now, the screen only adds
  light);
- reading at the return bright and the capture's reading bright: bright;
- reading at the return bright and the capture's reading dim: dim (the rise is
  the sync's own light, [assumed], RM9);
- reading at the return bright and no capture reading (a first-sight capture,
  a sensor that appeared later): the next source down decides (a wall sensor
  falls to a Hue sensor where `USE_HUE_SENSORS` is on, then the sun), since the reading at the return alone
  cannot prove bright: the sync's own lamps may have raised it.

The location is private data: no coordinate, nor a sunrise or sunset time,
appears in a log line, in Last Action, in a property or in a document. The text
says only the source.

**Why sensor first, and why the return's reading only vetoes.** The owner's order
is the Control4 sensor where there is one, then the sun (A3). A screen's spill
and the streaming strips only raise a reading, so a low reading at the return is
true; a high reading there can be the sync's own light (100 lux against a TV's
few lux at a shelf is [assumed], a Control4 wall sensor that reads 0 to 255 at
its switch sees the lamps' frozen last frame the same way, and a sensor beside a
strip may read more), so only a reading taken before the film proves bright. A
Hue sensor reports about every five minutes and sooner on a large change
[community: `docs/motion-hue-research.md` 417], and a Control4 sensor reports on
change only, so a reading can be old; that only matters for a room that changed
within the last minutes, a bright reading is kept however old, and a dim one
older than 6 hours is not trusted (5.8b; a bind or a driver update leaves no
reading until the room's light changes, so the first film after one is
decided by the sun, RC124, RC125). Hue's CLIP v2 has no dark or daylight flag, so the Hue thresholds are
ours [assumed: `docs/motion-hue-research.md` 150-152]; the Control4 threshold is
the dealer's property Ambient Bright From (5.8b). The Hue thresholds are
constants in `daylight.lua`, tuned by build after RM9; they are not dealer
properties (one house, no settings that nobody will set).

**What the owner asked, and what the house can meet.** A2 reads "on a bright
day the sync lights fade out and stay off; on cloudy days or after dark they
fade to a mild warm white". The sun alone sees "after dark" and not "cloudy";
a sensor sees both. **The house has no Hue light sensor** (the bridge has no
motion sensors; its one MotionAware area uses lamps [house: `docs/status.md`
205-206, 507-510]) **but its bedroom has wall devices with ambient sensors**
(a keypad dimmer and two switches [house: the Modern Forms project's
`docs/ambient-pause-design.md` section 0]), so the owner's own A3 option is the
way to meet "cloudy" there: bind one device's "Ambient Light Level (Source)"
output to the box in Composer; **the Windows session does it after the beta's
install, under the standing approval (6.5 step 7)**, and RM18 reads which
devices of the box's room have one and calibrates it. Until then the verdict is
the sun's alone: an overcast, dim bedroom at 14:00 reads bright and an off
lamp goes back off, and a windowless room reads bright all day by the sun;
A2's "cloudy days" is unmet without the binding, and the manual says so. The
Hue sensor path (off by default, OQ21) is tested against fixtures
(`tests/fixtures/hue_motion.lua`, a `light_level` body at raw 18027) and a
tester's bridge.

### 2.7 The Control4 Advanced Lighting scene: finding it, returning to it, and the mixed case

The owner's RD3, A1 and A2. A Control4 Advanced Lighting scene (ALS) can hold
Hue Light devices, a zone or room light, a Hue Scene device, and Control4's own
dimmers, switches and other drivers' lights, in one scene. This subsection says
what a driver can see, the route the research found, what the capture and the
return do about each part, and what is never done. The research is
[`advanced-lighting-agent-research.md`](advanced-lighting-agent-research.md);
its section 9 is the probe plan. **Every call of the route is [assumed] on OS
3.4.3 until the probes pass**: the public evidence is from OS 4.2.1 and 4.3 and
from a virtual Director 3.3.3, and none is from 3.4.3 (U1 to U13 there).

**What a light driver and the bridge can see [verified: LV2 and API files].**

- Our Hue Light and Hue Scene devices declare `reduced_als_support`, not
  `advanced_scene_support` [code: `src/hue_light/driver.xml` 184,
  `src/hue_scene/driver.xml` 144]. With it the Advanced Lighting Scene Agent
  sends each member its own `SET_BRIGHTNESS_TARGET` and `SET_COLOR_TARGET`,
  and the device is allowed into scenes without multi-element support or
  flash [verified:
  `LV2/45_Light_V2_advanced_lighting_scene/_1.3-REDUCEDALSSUPPORT.md`;
  `LV2/5_light_v2_capabilities/22-REDUCEDALSSUPPORT.md`]. The two pages
  differ on the ramp: `_1.3` says such a driver must handle
  `RAMP_SCENE_UP`, `RAMP_SCENE_DOWN` and `STOP_SCENE_RAMP`, while `22-` says
  it receives `SET_BRIGHTNESS_TARGET`, `SET_COLOR_TARGET`,
  `SET_BRIGHTNESS_STOP` and `SET_COLOR_STOP`; this contract relies only on
  the target commands, which both name. No scene id and no marker says a
  scene sent them: the commands' parameters are the target, the rate and,
  for On modes, a preset id [verified:
  `LV2/10_light_v2_commands/_1.5-SETBRIGHTNESSTARGET.md`, `_9.6-SET_COLOR_TARGET.md`].
  At the bridge they arrive as ordinary `HUE_SET` commands, or for a Hue
  Scene device as `HUE_SCENE_RECALL`.
- The two capabilities cannot both be true; the full one asks the driver to
  parse `PUSH_SCENE` XML, support multi-element scenes and the scene
  commands [verified: `LV2/5_light_v2_capabilities/_1.2-ADVANCEDSCENESUPPORT.md`].
  Whether switching it is a static `<capabilities>` change is **not settled
  by the SDK, whose pages disagree**: `5_light_v2_capabilities/_1.2` says it
  became a dynamic capability with OS 4.2.1 and `LV2/3_whats_new/_6-WhatsNewin421.md`
  agrees, while `45_.../_1.2`, `5_.../21-` and `_34-` say "No". On OS 3.x,
  which the house runs (3.4.3), take it as static (a controller reboot from
  System Manager, L82). **It is not used**: the return needs only the
  agent's own commands.
- The agent has no variables a driver could read [verified:
  `.../_2-Variables.md`]. It has events (Scene Activated, Deactivated, All
  Members 100 %, All Members 0 %, Scene Invoked, ids built from the scene
  id: five per scene) provided for programming "or other drivers" [verified:
  `.../_3-Events.md`, `_3.1-SCENEACTIVATED.md`, `_3.5-SCENEINVOKED.md`]; a
  driver may register for another driver's event with
  `C4:RegisterDeviceEvent` (from OS 2.9.0), which its own page says is meant
  for two drivers made in support of each other [verified:
  `API/7_event/_5-RegisterDeviceEvent.md`, `_4.1-OnDeviceEvent.md`].
- `ACTIVATE_SCENE` is one of **the agent's own commands**, bound calls "for use
  by Navigators, Composer Programming and other services", each with an integer
  `SCENE_ID`; an activation runs every time, even when the scene is already
  active, and fires the scene's events [verified: `.../_4-AsyncCommands.md`,
  `_4.3-ACTIVATESCENE.md`]. The same names also go in the other direction, from
  the agent to a full-ALS light (`5_.../_1.2-ADVANCEDSCENESUPPORT.md`), which is
  why the first version of this contract found the direction ambiguous. The
  section that lists them under the agent reads as meaning that the command is
  sent to the agent, but its introduction repeats the proxy page's text ("the
  Proxy supports"), so that is weak evidence: **[assumed] until AP9 and AP10
  show an agent that acts on a third-party driver's call**. `DEACTIVATE_SCENE` always activates the scene named as the Toggle ID
  (its page is a copy of the toggle text, `_4.4-DEACTIVATESCENE.md`) and
  releases the scene without giving the loads their old levels back
  [reported: S6, pyControl4 pull request 74, trust C]: it is no undo.
  Documentation says nothing on whether the agent accepts a third-party
  driver's call.

**The route** (the research's section 7; the probes are its section 9). The
trust letters are the research's (A: Snap One or Control4 text, C: public
code that claims real-hardware testing, D: public code with no such claim).

| Need | Call | Evidence | Probe |
|---|---|---|---|
| Find the agent | `C4:GetDevicesByC4iName("control4_agent_adv_lighting.c4i")`, the first key is the agent's device id; fallbacks `C4:GetDevices({ C4iNames = ... })` and the agent items of `C4:GetProjectItems("AGENTS")` | The call is documented (1.6.0; 2.10.0), and Snap One's own library finds the Scheduler agent exactly so [verified: `~/c4-tools/drivers-common-public/global/lib.lua` 1579, `msp.lua` 1417, read only]. The file name is in three unrelated public projects (one checked against Director 3.3.3 and a read-only controller) and a 2017 controller listing [reported: S1, S2, S6, S8, S13; C and D] | AP1, AP2 |
| Which scenes are active | `C4:SendUIRequest(agent, "GET_SCENE_LIST", {})`: XML, one `scene_info` per scene with `scene_id`, `name`, `is_active`, `ramp_capable` | The shape is read from a controller by an external client and the same data is polled for `is_active` over REST by real integrations [reported: S2, S6 to S8; C and D]; `SendUIRequest` to an agent is documented for the History agent [verified: `FUND/12.5_Events/_5-HISTORYEVENTNOTIFY.md`] and used by Snap One for the Scheduler. That Lua gets the same reply on 3.4.3 is **contested** (one public driver says "a driver cannot ask", another says the answer may come back empty, a third saw it on OS 4.3 with a fake reply as its only test [reported: S1, S4, S3]) | AP4 |
| Which lights a scene holds | `C4:SendUIRequest(agent, "GET_SCENE", { SCENE_ID = n })`: `AdvScene` with members (`device_id`, per-load targets); a second source is the agent's `state` in `GetProjectItems("AGENTS")` | [reported: S2, S5, S21; C and D]; a member's `device_id` is the light's proxy id by the public code, ours by the house's id rule only if U5 confirms (the house's proxy = protocol + 1 is "not a rule", [code: `docs/edge-cases-control4.md` 297]) | AP5, AP2 |
| Activate a scene | `C4:SendToDevice(agent, "ACTIVATE_SCENE", { SCENE_ID = n })` | A documented agent command (above); four public drivers and tools send it from Lua, two pyControl4 pull requests claim hardware over REST, one group-lighting driver shipped it on 2026-12-05 [reported: S1, S3 to S7; C for the REST claims, D for the Lua uses] | AP9 and AP10, the only writes |
| Events (a supplement) | `C4:RegisterDeviceEvent(agent, id * 5 + k)` and `OnDeviceEvent`: scene = floor(id / 5), kind = id mod 5 | The ids are documented; delivery from this agent is untested; the state is event-sourced, so a scene active before the driver started is never heard. **Not part of the build; AP8 measures it and a result may widen a settle window** | AP8 |
| Not used | REST (it needs a bearer token; the cloud route breaks RD5; the technician-certificate-header trick of one public library is an identity spoof of the controller's auth broker and is never run, even read-only [reported: S16]); full ALS; brute-force event registration; comparing the lamps with each scene's targets (a heavy fallback of the research, [reported: S1]); `DEACTIVATE_SCENE` or `TOGGLE_SCENE` as a restore; writing, creating or renaming scenes | | none |

**Guards and timing.** Every call is made in a protected call and its answer
checked for shape (`scene_info`, `AdvScene`); an error, a nil, an empty or a
malformed answer is a failure that leaves the Hue-state path as it is. The agent
is looked up at the trigger, never in `OnDriverInit`, never persisted, never
hardcoded (ids differ by project, [reported: S6]): the Safe Usage table lists
`GetDevicesByC4iName`, `GetDeviceVariables`, `GetProjectItems` and `SendToDevice`
as unsafe before late init, and an agent can start after a driver's late init
[verified: `API/22_miscellaneous/_25.2-SafeUsageTable.md`;
`API/7_event/_5.2-RegisterEvents.md`]. A request is synchronous and its
latency is unknown (AP4 measures it): **it blocks the bridge's one Lua thread,
which also runs the lights, the event stream and the scenes, and a call cannot
be interrupted**, so a budget can only be checked between calls. The bridge
therefore reads nothing while `als.ENABLED` is false; asks once per trigger
(one `GET_SCENE_LIST`, then `GET_SCENE` only for the active scenes that are not
companions, at most `MAX_SCENE_READS` of them, their members cached per scene
id and name for `MEMBERS_TTL_S`, so a trigger usually needs the list alone);
stops reading once `CAPTURE_BUDGET_MS` is spent; **skips the agent for
`SLOW_SKIP_S` after any call that took longer than `SLOW_MS`**; and never
loops, never reads while a stream is starting and polls nothing. A capture runs
at every `room_on` and every start from a Navigator or programming, a sync
following or not (music, a bypassing source); that is the cost of capturing at
the room's power, and the number of reads and their milliseconds are in the
log. The calls are wrapped in one module that a spec can drive with a fake
agent (5.12).

**The capture (A2).** At a capture trigger (2.3) the bridge:

0. does nothing while `als.ENABLED` is false, or inside a `SLOW_SKIP_S` window
   (the guards above);
1. looks the agent up and reads `GET_SCENE_LIST`, no later than
   `ASOF_READ_MAX_S` after `at`;
2. keeps the scenes with `is_active` true, drops the **companions** (step 3)
   and reads `GET_SCENE` for each of the rest, from the members cache where it
   is fresh, within the budget;
3. the **companions**: Composer makes a "<name> (Toggle)" scene at the
   scene id plus one that reads the same `is_active` as its base scene
   [reported: S6, S8]. A scene is a companion when it is named "<name>
   (Toggle)" while a scene named "<name>" exists, which is known from the list
   alone, or when it is the `toggle_id` of another scene read in step 2 (65535
   means none). A companion is never read and never chosen: activating it would
   activate the base scene's Toggle look, not the captured one (RC112; U9, the
   3.4.3 "toggle change" of the release notes, is what AP4 shows as it is);
4. calls a scene **relevant** when one of its members' `device_id` is the proxy
   (or the protocol id: AP5 settles which) of the Hue Light device of one of
   the area's lamps, of a zone or room light device whose Hue group holds one,
   or of a Hue Scene device whose group holds one. The mapping from a child
   device to its proxy is **not** the registry's `proxy_id` alone, which is
   filled lazily [code: `lights.lua` 418 returns only the entry's field]: the
   module asks the registry, and where it has none, `proxy_of`, the call the
   names module already uses (`C4:GetBoundConsumerDevices(device_id, 5001)`,
   [code: `src/hue_bridge/driver.lua` 2986-2989]), caches the answer and
   logs a child it cannot resolve (RC145); **a scene that only shares the
   Control4 room counts for nothing**: A2 names the device, zone or room the
   sync lights belong to (OQ23);
5. **drops a scene that cannot be what was on** (DD29): (a) if every member of
   it that is one of the sync's lamps (a Hue Light device) has its level
   enabled at 0, it is an all-off look (a Goodnight scene, which tracking reads
   active whenever the lamps are off): none active (RC142); (b) the targets of
   its comparable Hue members (a Hue Light device whose element has an enabled
   level) must agree with those lamps' views as of `t_cap` from the ring (`on`
   matches a level above 0, and an on lamp's brightness within
   `als.MATCH_TOL`, 20 points): a Watch scene that was activated after `t_cap`
   and that tracking already reports does not agree with the lamps as they were
   (RC141). A scene with no comparable member (only Hue Scene devices, zone or
   room lights) is kept, marked unchecked in the log; Hue Scene devices'
   members are not compared (the Hue scene's own catalogue level is not an
   Advanced Lighting target). The element units (a level 0 to 100, an enabled
   flag) are [assumed] until AP5;
6. keeps **one** of the rest, the one that covers most of the area's lamps
   (ties: the lowest id; DD27), as the Advanced Lighting fact, `{ id, name,
   members, cover = { [lamp rid] = true }, hue_scenes = { rid, ... }, at }`,
   and logs the others (RC113: their non-Hue members are not restored);
7. on any failure, a read later than `ASOF_READ_MAX_S`, a spent budget, or a Hue
   registry that has not synced, keeps no fact (RC110, RC111) and the lamps
   take DD22's default; the Hue-state capture stands for the fallback and for
   Put each lamp back only.

**The return (A2).** After the Hue recalls (DD27), for the Advanced Lighting
fact, if `als.ENABLED`:

1. look the agent up again and read the list: the scene must still exist and
   still carry the captured name (compared without case): **id and name must
   both match, or nothing is activated** (RC114; a scene deleted and made again
   under the same name in Composer matches by id and name and so is activated,
   where Hue's scenes match by rid alone and a recreated one is a gone scene,
   RC139); then read `GET_SCENE` for that one scene, never from the cache, so
   that step 2 judges the members as they are now;
2. the reach rule of DD5 for the Hue members: every Hue lamp the scene holds
   (through its devices, zone or room lights and Hue Scene devices) lies in the
   sync's scope, else refuse (RC116); its non-Hue members are the dealer's and
   are not judged;
3. nothing said a word in the scope of the scene's Hue members since `since`
   (2.5), and none of those lamps streams, is held by another active area or
   kept by another (PB8, RC29);
4. send `ACTIVATE_SCENE` once; mark the scene's lamps as this module's own for
   `ALS_BURST_S` (2.5). **No read follows in the shipped module**: a read for
   the log is one more synchronous request, against the project's rule to
   minimise them, and AP9 and AP10 measure the lag of `is_active` and the
   colour-tolerance question (U8, RC118) with the probe chunks;
5. on any refusal or an error, the scene's Hue lamps that this area streamed get
   their own put-back (the fallback) and Last Action says why; there is no
   further retry (RC117, RC28).

**What the activation does** (DD26; the research's 8.3). It re-drives every member of
the scene, Hue lamps and Control4 dimmers and other drivers' lights alike,
including a dimmer someone changed during the film; it fires the scene's Is
Invoked and Becomes Active events, so programming bound to them runs again (a
virtual-light extender that drives a blind or a relay from the scene runs too);
it reaches our Hue members as ordinary per-lamp commands, which end any Hue
scene covering those lamps (V11: the Hue app then shows no active scene where a
Hue recall would show one); the scene fades at its own rates, not the Lights
Come Up Over of 2.8 (departure 9); and it is asynchronous, so `is_active` and
the lamps arrive after the call. The manual says all of this, and that Put each
lamp back only is the escape. At the room's off it also meets Control4's own
Room Off programming, usually in the same second; the interface cannot order
the two, and the contract does: a word in the window cancels the return
(2.5, OQ2).

**Gating by the probes** (A1: "measure it, then give it a try"). The code for
the route is built and specified against a fake agent whatever the probes say,
and the constant `als.ENABLED` ships `false` until the coordinator has the
results, **which are taken before the PR merges whenever the owner is free
(6.5 step 5), so that "measure it, then give it a try" is what ships**; the PR
does not wait for him, and merges with the switch off if he is not. The probes
are dev-build chunks run from the dev loop or the Windows session, never a
shipped feature (the rule against one-off tooling in drivers), and AP9 and
AP10 are the two writes. What each outcome makes the build do:

| Outcome (the research's 9.5) | The build |
|---|---|
| AP1, AP4, AP5, AP9 and AP10 pass | `als.ENABLED = true`, flipped in the same PR: capture and return as above; the manual says what an activation re-runs |
| AP4 or AP5 fails | the read side ends: `als.ENABLED` stays false and the lamps take the Hue-state path below. **The project XML of AP2 is research only: no code reads it**; if AP4 fails and AP2 shows a live `state`, the coordinator amends this contract and writer K builds an XML reader then |
| The reads pass and AP9 or AP10 changes nothing, or errors | `als.ENABLED` stays false: with no activation to send an Advanced Lighting scene has no part, its lamps take DD22's default, and the event Lights Put Back is the hook |
| AP1 fails | no Advanced Lighting fact at all; the Hue-state path; the manual says why |
| AP9: the lamp changes but `is_active` stays false for a Hue colour scene | enabled for what the agent reads active; the manual names the limit; reading the lamps against the scenes' targets is the owner's decision |
| AP10: the mixed scene's burst at the bridge outlasts `als.BURST_S`, or its dimmer does not move, or tracking reads it inactive afterwards | `als.BURST_S` is set from the burst; the other two are findings for the owner and the manual, not gates |

**The Hue-state path** (where no Advanced Lighting fact exists: a house with no
such scenes, a capture that failed or was rejected, `als.ENABLED` false): a lamp
with no Hue scene fact either takes DD22's default (step 3 of 2.2); where a fact
exists and its return fails or is refused, the scene's Hue lamps get their own
captured state (the fallback, steps 2 and 4 of 2.2); the non-Hue members are
left to Control4 programming on the event
Lights Put Back. **What is never done:** REST, a token, the cloud, full ALS,
brute-force registration, the auth broker, `DEACTIVATE_SCENE` or
`TOGGLE_SCENE`, writing a scene, or looking the agent up before late init.

**The cases, with their own numbers** (RC62 to RC76 in 2.10's table, repeated
here by the situation they answer):

| Situation at the capture | What Hue and the agent show | The return |
|---|---|---|
| The scene's Hue members are Hue Light devices only (RC62) | Hue: no active scene (each lamp changed); the agent: active when its tracking matches | The agent says active: activate it (the Hue lamps return by its targets, the other members too). The agent says inactive (the dealer's tracking, a colour tolerance): no Advanced Lighting fact, and no scene was active as far as A2 can tell, so the lamps take DD22's default (this is also why RC5-like nudges cost the exact look, OQ15) |
| The scene holds one Hue Scene device and Control4 dimmers (RC63) | that Hue scene active; the agent active | activate the Advanced Lighting scene (it recalls the Hue scene through its device and sets the dimmers); that Hue scene is not recalled separately (DD27) |
| A Hue Scene device and then per-lamp tweaks (RC64; the order inside one activation is not defined) | tweaks after the recall: Hue inactive; recall last: Hue active | the agent's answer decides the Advanced Lighting fact; the lamps' views as of the trigger are exact either way |
| A zone or room light is a member (a group-level PUT) (RC65) | the Hue scene, if any, still active (V11) | the activation re-drives the group level; the level rule of 2.4 is for Hue recalls only |
| The scene's commands were still on their way at the first signal (RC66) | Hue has not heard yet; the agent's tracking lags | the read at once still shows the scene before them, so that scene is captured; if it already shows the new one, the agreement check of DD29 (the targets against the lamps' views as of `t_cap`) rejects it (RC141); a read later than `ASOF_READ_MAX_S` captures none (RC111) |
| An Advanced Lighting scene is activated during the film, or **the Watch scene itself is an Advanced Lighting scene** (RC67) | for streamed lamps Hue shows only the view | RD1: the captured scene returns over its members, the film's scene is overridden, the non-Hue members included. The capture precedes Watch (DD17, DD20), so the pre-Watch scene returns |
| An Advanced Lighting scene is activated in the window around the trigger, or after it (RC68) | | a word: the return yields; the scene's Hue members arrive as ordinary commands |
| An Advanced Lighting scene is deactivated during the film (a Goodnight more than 10 s before the trigger) (RC69) | | RD1: the scene returns; the manual says so and gives the pattern |
| A non-Hue dimmer lights the room (RC70) | | it changes what a sensor reads, which is what "bright" means; non-Hue loads are returned only by an activation, and reading other drivers' light state (`C4:RegisterVariableListener` on a light_v2 proxy) is out of scope (section 9) |
| A Hue Scene device whose Recall As is dynamic is in the scene (RC71) | `dynamic_palette` | the activation recalls it as the device is set to |
| A Hue lamp in the scene that is not imported into Control4 (PB9) (RC72) | it has no device, so it is no member | not covered by any Advanced Lighting fact: put back like any lamp with no scene (DD22) |
| The Hue members were changed by hand during the film (RC73) | | the activation re-drives them and the agent's tracking follows |
| Programming on Sync Stopped activates the scene (RC74) | | Sync Stopped fires at the self-stop, hours before the return (2.5): a word only if it falls in the window |
| Programming on Lights Put Back activates a scene (RC75) | | runs after the return and wins by order (2.5) |
| Two areas share a lamp of the scene's members (PB8) (RC76) | | RC29: no activation while another area holds or streams one of them |

**Keypad LEDs, tiles and scene tracking afterwards.** While the film runs, the
Hue Light devices keep the pre-sync state (PB6b, D21), so an Advanced Lighting
scene that was active before the film stays "active" for its Hue members
through it. After the return by activation, the agent's own tracking and the
keypad LEDs it drives follow the members' reports as for any activation; a Hue
member that was changed during the film returns at the activation, its
device's state changes back and tracking follows [assumed: tracking
re-evaluates from the lamps' reported levels; its colour tolerance is
`color_trace_tolerance`, L37, Partial, so a rounded xy may keep a scene
inactive, as with any activation of Hue colour today]. Advanced Lighting scene
tracking of Hue lights through a third-party driver was unreliable in 2019
[verified there: `docs/edge-cases-ux.md` 55, a c4forums report], hence AP10's
measurement of one throwaway mixed scene (a Hue lamp and a dimmer) before and
after an activation, and RM14's check of a real one before and after a film.

### 2.8 Fades and dealer properties

**By end state, not by direction** (DD8). A put-back is one PUT with one
`dynamics.duration` for colour and brightness (D9); a time by distance as
L15 describes cannot be expressed, so the time is flat.

| Put-back ends | Time | Property | Default | Range |
|---|---|---|---|---|
| on: a recalled scene, a lamp's on capture, a warm white | Lights Come Up Over (s) | on the bridge | 10 | 1 to 60 |
| off: a bare off (the default's off, an off capture) | Lights Fade Away Over (s) | on the bridge | 5 | 1 to 60 |

and `Warm White Level (%)`, default 40, **0 to 100, where 0 means never**
(2.6): the dealer's off switch for the warm white, for a house or a room
where a lamp coming on by itself is unwelcome. They sit beside After A
Sync Ends, are RANGED_INTEGER with tooltips (L74), and are read when the
restore runs, so a change during a sync applies at its end (as AC124 says for
After A Sync Ends). Hue's own ceiling for a duration is 6 000 000 ms
[community: aiohue, `docs/edge-cases-hue.md` 89]; these drivers' own bound is
the same (`scenes.DIM_MAX_DURATION`, `DURATION_MAX_MS`, #430 D20), and 60 s is
well inside it. Why these numbers: 3 s (PB3's constant) is these drivers'
default click rate for the whole range and the fade of a plain put-back; the
owner's "like at the movies" calls for a slower rise, 10 s, and a quicker fade
away, 5 s, which is these drivers' default hold rate (L16). Control4
publishes no default rates [assumed: L16]. The owner tunes them after
watching it once (OQ7). `entertainment.PUT_BACK_FADE_MS` (3000) stays the
module's constant when the driver gives no setting, so the unit specs and any
older wiring behave as before. **"Put each lamp back only" also takes the two
fade properties** (its lamps are put back with the new times, not beta 8's
3 s): it keeps beta 8's plan, not its fade.

The properties live on the bridge, not on the light devices: lamps with no
Control4 device exist (PB9), and the bridge does not know a device's own
rates. They are not Control4 rates and never go through the proxy's
`UPDATE_BRIGHTNESS_RATE_DEFAULT` (L23); departure 8 says so.

**An Advanced Lighting activation takes no time from this driver.** The agent's
`ACTIVATE_SCENE` carries a scene id and nothing else; the scene fades at the
rates its dealer gave each member, and the Hue members' `SET_BRIGHTNESS_TARGET`
carries the rate as the proxy gives it. So Lights Come Up Over applies to Hue
recalls and to a lamp's own put-back, never to an activation (departure 9).

**Install, and capabilities.** The bridge gains three properties, one list
item, one event, two variables and two read-only rows (`Last Put-Back`, `Held
Room State`); the sync box gains one property (`Ambient Bright From`) and one
consumer connection of class `AMBIENT_LEVEL` (DD24). **No driver's
`<capabilities>` changes**: the Advanced Lighting route uses
`C4:GetDevicesByC4iName`, `C4:SendUIRequest` and `C4:SendToDevice`, which need
no capability; full ALS (`advanced_scene_support`, static on OS 3.x, 2.7) is
not used; and a connection is not a capability, a connection-only change taking
effect at once [house: `CLAUDE.md`, Environment; the Modern Forms project's
`docs/ambient-pause-design.md` AP-D1, which added the same kind of connection
and needed no reboot]. **So this build needs no controller reboot from System
Manager**; had it needed full ALS or any `<capabilities>` change, it would, and
the brief to the Windows session would say so. That the new event, variables,
list item, rows and connection **appear after an Update Driver in place is
[assumed]**: the precedent for a property is `docs/scene-tracking-design.md`
387, itself tagged [assumed]; for events, `docs/hdmi-sync-stage1-design.md`
361 and this bridge's own events 1 and 2; for a variable, the sync box's
(`docs/composer-checklist.md` step 168, Q10 of `docs/syncbox-resync-design.md`),
also [assumed]. The SDK allows adding properties, events, variables and
connections and warns only against removing or renumbering them [verified:
`FUND/14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`]. The
Composer checklist gets a step after the install (J, 6.4, RM16) that reads
the new rows, the event, the two variables and the connection, and says what
to do if one is missing (select another device and come back once; if still
missing, the install needs the controller's reboot after all).

### 2.9 What the owner sees, in Composer and in programming

**Last Action** (the bridge's, wrapped on up to six rows of about 72
characters, L73, L88). Every text of a return starts with the existing `Lights
put back after the sync: <area> (...)`; the parentheses hold pieces joined by
`; `. It is written once, when the decision is complete (2.4), so it can say
what a failed recall or activation led to. The capture of 2.3 writes no Last
Action (the property `Held Room State` below shows it):

| Piece | Example |
|---|---|
| a scene | `scene Evening recalled for Living Room, 6 lamps, up over 10 s` |
| a scene at the lamps' level | `scene Evening recalled at 40 %: the room was dimmed` |
| a time-based scene | `scene Golden hours activated for Living Room` |
| an Advanced Lighting scene | `Advanced Lighting scene Evening activated: 3 lamps and 2 other loads` |
| lamps from before | `1 lamp, their state from before the sync` (existing) |
| a late command | `1 lamp, the command given as the sync ended` (existing) |
| off, bright | `1 lamp off: the room is bright (light sensor)` |
| off, because a scene came back | `1 lamp off: the room is back in its scene` |
| warm white | `1 lamp warm white 40 %: the room is dim (sun)` |
| a self-stop | `the sync stopped on its own at 22:14: the lamps stay as the TV left them` (written at the self-stop of a stream that ran at least `SELF_STOP_SAY_S`, 30 s, not at a return) |
| lamps still streaming at the wait's cap | `2 lamps still streaming: left as they are` |
| an all-off scene skipped | `Advanced Lighting scene Goodnight is an all-off look: not captured` (log; Last Action only when it decided the default) |
| a scene that does not agree | `Advanced Lighting scene Evening was not the room's look before the trigger: not captured` (log) |
| a dropped capture | the four texts of 2.2 step 5 |
| a word | `scene Evening not recalled: a command came as the room went off` |
| another sync | `scene Evening not recalled: another sync holds a lamp of it` |
| reach | `scene Evening not recalled: it reaches beyond the sync's rooms` |
| the bridge | `scene Evening not recalled: the bridge did not answer; lamps put back` |
| the agent | `Advanced Lighting scene Evening not activated: the agent did not answer; 3 lamps put back` |
| a renamed or gone scene | `Advanced Lighting scene Evening not activated: it changed since; 3 lamps put back` |
| beyond the room | `Advanced Lighting scene Evening not activated: it reaches beyond the sync's rooms; 3 lamps put back` |
| a lamp | `1 lamp not put back: it was unreachable` |
| a deferred send skipped | `1 lamp not put back: a command came meanwhile` |

The source in the brackets is one of "wall sensor", "light sensor", "outdoor
sensor", "sun" or "clock" (2.6) and never a coordinate or a time. The
self-stop line is the one place the bridge says out loud that it did nothing
(DD21); it carries the clock time of the stop, which is the controller's and
not the house's location, and it is written only after a stream that ran at
least `SELF_STOP_SAY_S` (30 s), so a hot-plug or a cure's blip does not churn
Last Action. That is a rule of the text only: the stop touches nothing either
way.

**New read-only property `Last Put-Back`** (one line, at most 75 characters,
L73): the last restore's decision for the area, because Last Action rolls
over with every import and rename: `Living Room TV: scene Evening back, 1
lamp warm white`. Empty until the first restore after a start. It is the
last restore of any area (one line); the two variables below say which. **Both
rows are truncated in code at 75 characters** (the scene's name is capped
first, then the line), since real names are longer than the placeholders here.

**New read-only property `Held Room State`** (one line, at most 75 characters,
L73): what the bridge holds for the return, so that the owner can see before
the film that the capture was taken: `Living Room TV: scene Evening, 6
lamps` or `Living Room TV: Advanced Lighting scene Evening, 4 lamps`, `Living
Room TV: 4 lamps, no scene`, or `Living Room TV: nothing held`; with two boxes
the last change of any area, and the log keeps each. It names a scene, never a
coordinate or a time.

**New programming event `Lights Put Back`, id 3** (`sort_order` 3; "When
NAME has finished putting the lights back after a sync"), fired by the
bridge with `C4:FireEventByID(3)` **once per area per restore decision, when
the decision is complete** (2.4, 2.7: every recall answered or timed out, the activation sent, every
follow-up send issued or skipped), **whatever the result**, including a
decision that was all words, all lamps unreachable, or nothing to send, so
that dealer programming never silently fails to run. It does not fire under
As Hue decides (there is no restore). Two read-only string variables, added
in `OnDriverInit` [verified: `API/36_variable/_1-AddVariable.md` says variables
need to be added there; precedent `src/hue_motion/driver.lua` 617-622] and
set with `C4:SetVariable` before the event fires [verified: `API/36_variable/_7-SetVariable.md`,
as the motion driver reads it], say what happened: `Lights Put Back Area`
(the area's name) and `Lights Put Back Result`: `restored` (a recall or a PUT
was sent), `yielded` (nothing sent because a person's word stood) or
`nothing` (no lamp needed anything, or none could be reached). The event is
bridge-wide: with two sync boxes "when the room goes off, activate scene X"
cannot say which area returned from the event alone, so the dealer adds a
condition on `Lights Put Back Area`. Events 1 and 2 are unchanged: Sync Stopped
still fires at the area's stop, which under sessions can be hours before the
return, so it is no longer the moment commands count as words (2.5). Ids are
fixed forever (L79). The new event and variables are
[assumed] to appear after Update Driver without a reboot (2.8).

**After A Sync Ends** gains a third item, **`Put each lamp back only`** (2.2,
DD10); the stored values, `Put the lights back` and `As Hue decides`, keep
their text and their meaning (a stored value that matched no item would fall
back to the default), so only the new item is worded to stand apart from
`Put the lights back` in a LIST. Its tooltip names all three: `Put the
lights back` (the scene, the Advanced Lighting scene, the lamps and the warm
white, at the room's off or the click), `Put each lamp back only` (each lamp
that synced gets its own state at that moment; no scene, no activation, no warm
white), `As Hue decides`.

**On the sync box.** One new property, `Ambient Bright From` (RANGED_INTEGER 0 to
255, default 50, tooltip: the reading of the bound wall device at or above
which the room counts as bright; unbound, nothing changes), and one new
connection, `Ambient Light Level (Follower)`, that the dealer binds to a wall
dimmer's or switch's "Ambient Light Level (Source)" output in Composer (DD24,
5.8b). The box's Status names the binding only when the dealer bound one and
no verdict is in use (no reading since the bind settled, or a dim one older
than 6 h: `ambient sensor: no recent reading`, short form), never
otherwise: unbound is the normal case and says nothing.

**Tiles and LEDs.** A Hue Scene device's tile after a recall reads on at the
room's level, and the Hue Scene devices of overlapping groups read 0,
through the scenes module's bookkeeping (T1, T2, `docs/scene-tracking-design.md`).
If the scene was already the tile's scene (held on through the film) no event
fires; if someone changed scenes during the film the tile flips back at the
end and the proxy fires Light On and Light Off for each flip (L68): true, and
the manual says it. Keypad LEDs bound to a Hue Scene device follow
`Keypad Follows` as before (`scene-tracking-design.md` D9 and D13). A Hue
Light device's events fire for every lamp whose state the restore changes
from what its device kept (Light On for a warm-white lamp, with no CHANGING
for the fade: D3). Rules keyed on those events will see them; the right hook
for "the restore happened" is the event Lights Put Back. A per-lamp PUT after
a recall (the ladder's last rung, 2.4, not shipped) would show the scene's
tile and LEDs `inactive` while the room looks like the scene.

### 2.10 Corner cases

Class: **auto** (the driver does it by itself and says so), **offered** (a
click accepts), **forbidden** (never without a click; here, never by itself).
"Evidence" names the research, the code or the measurement; [assumed] is
settled by section 7. The rows RC91 to RC146 (table G; RC147 and RC148 sit in
table D, where they belong) are new with the
owner's answers; where an older row says "the sync starts" or "the restore", it
means the capture's trigger and the return of 2.2.

**A. Which scene was on (the capture).**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC1 | One ordinary scene active over the lamp's room | fact with `action` from the status; recalled at the end | auto | status shapes [verified: `docs/design.md` 1055-1073]; which action reproduces a status [assumed] |
| RC2 | A scene of a zone that holds only this lamp (RD4 rule 1) | the same machinery; the recall touches only that lamp | auto | rooms hold devices, zones hold lights [verified: `docs/zone-light-design.md`; `groups.lua`] |
| RC3 | A scene of a room or zone that holds the lamp and others (rule 2) | recalled for the whole scope, overriding the other lamps | auto | RD1 |
| RC4 | Two scenes active over the lamp (room R and zone Z, or a schedule and its slot scene) | one winner per lamp (2.3); distinct winners recalled oldest first, overlapping ones in sequence; a schedule beats its slot scene | auto | V10, V11 for time-based scenes; ordinary overlap unmeasured: RM7 |
| RC5 | A scene recalled, then one lamp changed by hand before the film | Hue says inactive: no fact; the capture holds the hand change (it is what comes back under Put each lamp back only; otherwise the lamps take DD22's default, RC148); Control4's tile may still read on (its on rule) and is left alone | auto | V11; `docs/scene-tracking-design.md` O2, D2 |
| RC6 | The scene is active but the room was dimmed since (a Control4 slider, a zone light, the Hue app) | the level row of 2.4: the lamps' mean level against the scene's, recalled at the lamps' level when they differ by more than 5 (an uneven scene is flattened, departure 6) | auto | V11: a group dim keeps a scene active; RM4, RM5 |
| RC7 | A dynamic scene was running | recalled `dynamic_palette` with the come-up fade, as far as Hue honours it; never `static`, never a per-lamp PUT | auto | a per-lamp PUT cannot restart dynamics (N2, AC122); whether the status stays `dynamic_palette` while the lamp streams is RM1; that a dynamic recall honours `duration` and `dimming` is [assumed], RM3 and RM4 |
| RC8 | A time-based scene was running | `activate` the schedule: the slot current at the end, its own transition, the schedule keeps running | auto | V4, V7, V10, V11; the end behaviour [assumed], RM6; OQ5 |
| RC9 | A whole-home (`bridge_home`) scene is active over the lamp | no recall of any scene for the lamp; per-lamp put-back; Last Action says why | forbidden | DD5; L58 (the #469 O4 note: a scene belongs to its mapped room) |
| RC10 | The scene's group is a service or private group, or not cached, or its scope is incomplete | no recall; per-lamp put-back; logged | forbidden | the refusal rests on `group_type` (`group_lamps` reports `complete = true, n = 0` for a service or private group and `complete = false` only for an uncached group or a room device missing from the cache) [code: `scenes.lua` 968-1010]; no tile is ended on a guess (D7) |
| RC11 | The scene lists targets and not this lamp (an API-made scene, or a lamp added since), or its list was cut at `SCENE_TARGETS_MAX` | a listed set that omits the lamp: the lamp is not covered by that scene, has its own put-back, and the scene is still recalled for the lamps it covers; **a cut list is unknown** (`targets_cut`, 5.4), so the lamp is treated as covered when its group holds it | auto | [assumed: an API-made scene can list some lamps only]; targets are kept from the decode (5.4) |
| RC12 | A scene recall is in flight when the room powers on (a Watch scene that is a Hue Scene recall) | the capture is as of the first signal less `LOOKBACK_S`, and the Watch recall comes after the first signal, so it is not in the trail as of `t_cap`: the scene before Watch is the fact (DD17, DD20, RC82). A person who recalls a scene less than `LOOKBACK_S` before the room powers on gets the scene before that one: the price of the lookback, which RM8 tunes | auto | recall PUT answered in about 240 ms, status 9 to 15 ms after the PUT, lamps within 1 s [verified: `docs/design.md` 1088-1091] |
| RC13 | A per-lamp command or an Advanced Lighting burst is on its way to a lamp of the scene's scope at the trigger | at a `room_on` or a programmed start the lookback leaves it out: the capture is the state before it (DD20); at a Navigator's press (no lookback) the scene fact is dropped and the lamp's capture carries the command (PB2 (b)); Hue will say inactive in a second | auto | the fault AC116 fixed for lamps, PB2 (b); RM8 |
| RC14 | The scene catalogue has not synced (a resync is pending, the bridge is away) | no fact; per-lamp put-back | auto | `scenes.synced` |
| RC15 | The time-based catalogue is not fresh (`smart_fresh` false) | time-based scenes are not candidates | auto | `scenes.lua` 1124 |
| RC16 | The scene's targets are unknown, or none of them is on at the capture | `level_now` nil: recall as designed | auto | 2.3 |
| RC17 | The active scene is itself an "all off" look | recalled; its look is the pre-sync state | auto | the scene's own word wins over rule 3 |
| RC18 | A driver reload in the middle of a session or a sync | the persisted capture applies if it validates (RC105); otherwise **no scene fact** (DD18) and no `light` reading: the lamp's own first-sight state is all there is | auto | DD12, PB10, PB2 (c); the lights resync before the scenes (`driver.lua` 920-935) |
| RC19 | A lamp that already streams at its first report | the same as RC18 | auto | PB2 (c) |
| RC20 | A room_on or a click within seconds of the last return | the return's recall is a trail record and its own targets are the lamps' state as of the trigger (RC102): no stale fact | auto | AC118 |
| RC21 | A different scene was recalled during the film (Control4 or the Hue app) | overridden: the scene from the capture returns over its scope; the film's scene was never the pre-sync state | auto | RD1; PB14 amended |

**B. During the film.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC22 | The pre-sync scene was deleted during the film | at the restore it is not in the catalogue: per-lamp put-back, logged; a recall that answers 404 falls back the same way | auto | deleting a room or zone deletes its scenes [assumed]; a deleted target deletes the smart scene (V14) |
| RC23 | The pre-sync scene was edited during the film | the recall plays the edited scene; the rid is the identity; the target list is updated by the stream item | auto | `last_actions_update.source` autogrow [community: aiohue] |
| RC24 | A lamp moved to another room or left the zone during the film | at the restore the scene's group must still hold the lamp and its targets must still name it; else that lamp has its own put-back and the scene is still recalled for the lamps that stayed | auto | room membership belongs to the device [community: `docs/edge-cases-hue.md` 2] |
| RC25 | Another lamp joined or left the scene's group | the recall plays on whatever the group holds; the new lamp gets the scene's look (autogrow); documented as "the scene", not "the exact lamp set" | auto | autogrow [community: aiohue, as RC23]; [assumed] on the house |
| RC26 | The event stream dropped during the film | the capture is in memory and never refreshed; a quick resync skips the scene catalogue [code: `driver.lua` 917-925], so "does the scene exist" may be stale: a 404 falls back | auto | `driver.lua` 917-925 |
| RC27 | The bridge or Director restarted during the film | RC18 and RC105: the persisted capture returns if it validates; none, and the first-sight capture of the lamps that stream | auto | DD12, PB10 |
| RC28 | A lamp is unreachable at the restore (`online` false) | no PUT and no `after_puts` for it, logged, never retried later (a retry minutes later could undo someone's change); a recall is not skipped | auto | a PUT answers 200 and the bridge's view lags [verified: `docs/edge-cases-hue.md` 59, row "Bulb unreachable"] |
| RC29 | Another active or kept area holds, or a stream runs on, a lamp of the scene's scope | no recall of that scene; this area's lamps take their own put-back; Last Action says so | auto | PB8; AM26 (c) [assumed] |
| RC30 | A time-based slot boundary passed during the film | the end activate shows the new current slot | auto | V4, V7 (the schedule keeps running); [assumed] for the boundary itself |
| RC31 | Control4 Room Off programming turned the lights off more than 10 s before the trigger | overridden: the lights return (RD1); the manual says so and offers the Lights Put Back pattern; the dealer's escapes are Put each lamp back only and, for the warm white alone, Warm White Level 0; Room Off programming at the trigger is a word (RC34) | auto | RD1; R8 and AM17's third run (the early off is dropped) |
| RC32 | A Hue automation (a sunset schedule) changed lamps during the film | overridden at the end like any change; one that starts inside the window is another scene becoming active, a word (RC35) | auto | the #598 evening; AC79 |

**C. The end.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC33 | Goodnight inside the late window: Room Off and the room's lights off | the off is a word for the room's lamps: no recall, no warm white; the streamed lamp's late note merges as PB11 says (the lamp fades out) | auto | R8, AC60 |
| RC34 | A Control4 word after the trigger and before the return (Room Off programming, a keypad press) | the same; the wait after the trigger is the window | auto | PB13 widened; AM17 measures 10 s |
| RC35 | A Hue-side word (2.5: an `on` flip, a step on a lamp no dynamic or time-based scene animates, another scene becoming active) to a lamp of the scope between `since` and the restore | no recall of the scopes holding it | auto | PB13 (b) widened to the scope; an automation's lighting as people leave means the room comes up anyway |
| RC36 | The person recalls a Hue Scene as the room goes off | PB11's recall again; the captured scenes over that scene's lamps are cancelled; the same scene as the captured one is recalled once | auto | PB11 |
| RC37 | The first seconds of a session's sync | words earlier than the moment the area first went active in the session are not counted: the Watch macro's commands must not cancel the return of a very short session | auto | the Watch scene's start commands |
| RC38 | A command arrives while the fade runs | it goes through (the lamp no longer streams); Hue takes the newer PUT from where the fade is | auto | AC121 |
| RC39 | The stream returns before the return runs, or the room goes off and on again | the return is cancelled and the capture kept (a room bounce, DD23). **After the return was sent**, 2.4 "After the return left" says what the new stream does | auto | PB2, AC118; 2.4 |
| RC40 | The recall fails (404, timeout, bridge offline) | the covered lamps take their own put-back (checked again when it goes, RC80); superseded: nothing | auto | `done` results (2.4) |
| RC41 | After A Sync Ends changes during the sync | read when the restore runs | auto | AC124 |
| RC42 | The restore sends a recall and lamp PUTs in one tick | lamps covered by a recall get no PUT of their own (a recall would overtake it); the exceptions are the ladder's `after_puts` and the fallback, both sent on the recall's answer and checked again (2.4) | auto | [assumed: a recall sent in the same second overtakes a PUT to a lamp of its scene; RM2 reads it] |
| RC43 | A scene recall's echo reaches a lamp of another area | no recall of a scope that holds a lamp held by another area (RC29), so there is no such echo; this module's own recall echo is ignored for its window (2.5) | auto | RC29, PB8 |

**D. Rule 3 and the light.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC44 | A lamp off, no scene, the room is bright | a bare off with the away fade (never a group off) | auto | RD4 rule 3; V9 |
| RC45 | A lamp off, the room's scene is recalled in this restore and does not hold the lamp | off: the room is lit by its scene | auto | decision of 2.6; OQ6 |
| RC46 | A lamp off, the scene covers the lamp and its action for the lamp is off | the scene's word | auto | RC17 |
| RC47 | A lamp off, the room is dim or dark | warm white at 40 % over the come-up time | auto | RD4 rule 3 |
| RC48 | A white-only, a colour-only, a no-CT lamp | the warm body of 2.6 for its capabilities | auto | `hue_model.caps`; `state_body` does not check them, so the planner does |
| RC49 | The sync's mode was music | the default applies as for any sync: off in a bright room, warm white in a dim one; no exception (DD9 retired) | auto | A2; OQ3 |
| RC50 | A gradient strip that was off | flat warm white, no gradient points | auto | RM11 |
| RC51 | A lamp that never streamed | untouched by rule 3 and any PUT; it takes a recall only as a member of a recalled scope | auto | AC59, RD1 |
| RC52 | The lamp's level would be below `min_dim` | the level is raised to `min_dim` | auto | D5 |
| RC53 | After A Sync Ends is "Put each lamp back only" | no recall, no activation, no warm white; each lamp that synced gets its own captured state at the trigger, an off capture a bare off whatever the room's light; the new fades | auto | DD10 |
| RC147 | A lamp that was **on**, by hand or from an app, with no scene covering it at the trigger | the same default as a lamp that was off: off in a bright room, warm white in a dim one (A2's "if none was active" is not conditioned on the lamp's state); its exact state comes back only under Put each lamp back only, or with `restore.EXACT_ON` (OQ15) | auto | DD22; OQ15 |
| RC148 | A lamp that was on in a scene a hand change ended in Hue (RC5), or in a scene the agent does not read active (RC115) | no scene fact, so the same default as RC147: the look is not returned, the sync lamps go off or to warm white; the cost of the literal reading, named in OQ15 | auto | DD22; RC5, RC115; OQ15 |

**E. The light verdict.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC54 | A valid Hue sensor in the lamp's room, and no wall sensor in use | its highest valid lux decides both ways (100 lux) | auto | DD2 |
| RC55 | Two sensors in one room | the highest valid reading | auto | a covered sensor reads low; Hue's combination rule for `grouped_light_level` is not documented [community]; the module does not fetch it |
| RC56 | A sensor in another room | not borrowed | auto | [assumed: a reading from another room may not describe this one]; no room-sharing rule exists in Hue |
| RC57 | The outdoor sensor (a sensor in no room whose model is SML002 or SML004) and no indoor sensor in the lamp's room | its lux decides at 400 lux, as every sensor verdict does (the capture's reading, 2.6) | auto | fixture: the outdoor sensor, `tests/fixtures/hue_motion.lua`; models [verified: `docs/motion-hue-research.md` 85] |
| RC58 | The sensor is disabled, invalid, unreachable, or the bridge is away | ignored | auto | `motion.lua` 1023 |
| RC59 | No sensor, or a bright reading at the return with no capture reading | the sun, from the project's location, 30 minutes of margin each side (A3) | auto | DD13, 2.6 |
| RC60 | The location is unset, unparsable, out of range or 0 and 0, or the controller's clock is before 2020 | the stand-in by the local clock (07:00 and 19:00), logged once and said as "clock"; never a guess from the time zone | auto | the geolocation page warns that a dealer's location may be wrong [verified: `API/8.5_geolocation/_0-Header.md`] |
| RC61 | Polar day or night, a DST change, a controller clock off | polar day is bright and polar night dark; epoch seconds, so a DST change or a time zone never matters; a clock far off is the controller's | auto | RM10 settled: the location is readable and the calculation runs on the house (the Modern Forms project's Night line, #593) |
| RC62 to RC76 | the mixed Control4 Advanced Lighting scene | 2.7's table, one number per situation | auto | 2.7 |

The ALS rows RC62 to RC76 are numbered as follows (2.7's table): RC62 Hue Light
devices only; RC63 a Hue Scene device and dimmers; RC64 recall then tweaks
(order undefined); RC65 a zone or room light member (group-level PUT); RC66 the
scene's commands still on their way at the first signal; RC67 activated during
the film, or the Watch scene itself; RC68 activated in the window around the
trigger or after it; RC69 deactivated during the film; RC70 a non-Hue dimmer
changes what a sensor reads; RC71 a dynamic Hue Scene device; RC72 a Hue lamp
not imported into Control4 (PB9: put back like any lamp); RC73 the Hue members
changed by hand mid-film; RC74 programming on Sync Stopped; RC75 programming on
Lights Put Back; RC76 two areas (PB8) and a scene across them (RC29).


**F. Added by the 2026-12-05 reviews.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC77 | (retired by A4) A sync shorter than `MIN_SYNC_S` | no longer a case: nothing depends on how long a sync ran. A blip in a session is a self-stop (RC97); a blip with no session is #602's per-stop put-back (RC109) | auto | DD16; AD10, R3 |
| RC78 | A dynamic or time-based scene animates the room's non-streamed lamps through the film and the wait | their light events are not words; the recall is not cancelled by them | auto | `docs/edge-cases-hue.md` 93 [community]; 2.5 |
| RC79 | A hand change on a lamp under a running dynamic scene | an `on` flip, or another scene becoming active, is a word; a bare brightness change is left to the level rule | auto | V11 (a group dim keeps the scene); 2.5 |
| RC80 | A Control4 command, or a Hue-side word, for a covered lamp arrives between the plan and the recall's answer, or between chained recalls | the deferred sends re-check: the lamp is skipped, the next chained recall for its scope is cancelled | auto | 2.4 "Deferred sends" |
| RC81 | Hue re-reads a lamp about 10 s after a fade's planned end and emits a correcting value | not a word: inside the own window (the fade plus 10 s), and below a step anyway | auto | `docs/tap-stop-design.md` 236 [verified] |
| RC82 | A Watch scene dims the room and the film starts within a second | the capture is as of the first signal, so the scene before Watch is the pre-sync state and comes back (DD17, DD20); the Watch look returns only through programming on Lights Put Back | auto | A2; AC116 reversed for sessions and kept for an area with no open session (DD25) |
| RC83 | A lamp that was off in a room that is dim by day (overcast) or bright by the sun but windowless | the sun's verdict stands: off by day, whatever the room, unless a wall sensor is bound (RC122) | auto | 2.6 |
| RC84 | A Hue dimmer switch used as Goodnight 6 s before the trigger turns the room off | a Hue-side `on` flip inside the window: a word, no recall, no warm white | auto | 2.5, DD3 |
| RC85 | A room sensor beside the TV reads high at the return | the reading at the return cannot prove bright; the capture's reading decides, and a low reading at the return still vetoes | auto | 2.6; RM9 |
| RC86 | A sensor in no room that is not an outdoor model | ignored | auto | `motion_model.lua` keeps `model_id` |
| RC87 | The capture took no sensor reading (first sight, no reading yet) and the end reading is bright | the sun decides | auto | 2.6 |
| RC88 | A scene with more than `SCENE_TARGETS_MAX` targets | its target list is unknown, not short: no lamp is called uncovered by it, no `level_now` is computed | auto | 5.4 |
| RC89 | A Hue-side word on a lamp of the area that is held but never streamed | a word like any non-held lamp's | auto | 2.5 |
| RC90 | The recall's `done` never arrives (a timeout) | the HTTP layer's timeout answers `failed`; the decision completes then | auto | `scenes.lua` `ctx.http` callback |

**G. Added by the owner's answers of 2026-12-05 (A1 to A4).**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC91 | A room_on from an unknown prior state (the driver just started, in line, the first SET_INPUT after a Director restart) | not an edge, no message: a source change while the room is on would capture the film's frozen frame; only a state that is positively off counts (the AV model's `is_off`, the followed room's kind off, #603's persisted `off`) | auto | [code: `levels.lua` `_off_now` 528-531]; DD19 |
| RC92 | A source change while the room is on (SET_INPUT while on, a watch-to-watch change) | not an edge, no message | auto | DD19 |
| RC93 | Several signals for one power-on (ON, then SET_INPUT video and audio; or ON and the room variable) | the first defines `at`, the later ones are ignored; the bridge is idempotent per area and event within `DEDUP_S` (5 s) | auto | [code: `av.lua` 443, 1012, 1027, 1135 set and clear `is_off`] |
| RC94 | A room_on with no sync ever (the source bypasses the box, Do not sync) | the capture is taken and dropped silently at the room_off because no lamp streamed: no recall, no warm white, no fade. Essential: otherwise every Room Off in a sync room would recall a scene | auto | DD23, 2.2 |
| RC95 | A Control4 Start, Stop or Toggle Sync from programming | counts like the Navigator's click (`via` = programming), with `LOOKBACK_S` for a start; a programmed start keeps a held capture (DD23); the two entries meet at `C.start_sync` and `C.stop_sync`, where the direction is known, and are told apart there by a flag `P:button` sets (5.8b); a stop the driver issued itself (plan stop, cure, re-seat, guard) is a self-stop. An extension of A4's Navigator click, so OQ18 | auto | DD19; [code: `driver.lua` 1647-1657, 1719-1726; `programming.lua` 1194-1207, 1526-1536] |
| RC96 | A day shorter than the two margins together (the edge of a polar region) | no bright window, so dark: shifting each event and taking the last one before now would read bright after the sun had set; each sunrise is paired with the sunset after it, and the window exists only when sunrise + 30 min is before sunset - 30 min | auto | the ambient survey's B5, reproduced on a placeholder at 69.65 N on 15 January |
| RC97 | A self-stop of any kind (the film or the source ends, an input change, a resync beyond the keep window, HDMI loss, the Hue app's stop, a guard, plan or cure stop) | nothing is put back, recalled or activated; the capture is kept; the lamps hold the TV's last frame; Last Action says so once; a stream that returns takes its lamps under the same capture | auto | A4, DD21; #598 AF10; OQ14 |
| RC98 | The Hue Sync button is pressed after a self-stop | the direction follows the model, so it reads off and is an ENABLE: a `user_enable` while a capture is held, a lamp having streamed, is ignored and logged (the lamps are in the TV's frozen frame and capturing again would take it as the pre-state: DD23 (c)); it cannot put the lamps back (offered, not built: a "Put The Lights Back Now" programming command that sends `user_disable`, OQ14) | auto | [code: `programming.lua` 1202-1208]; DD23 |
| RC99 | A Navigator disable, then the room goes off | the disable's return consumes the capture; the later room_off finds none and does nothing; a room_off that comes while the return is still pending is one return only, the timer re-armed from the later trigger (the 60 s cap of the wait still counts from the first) and `since` taken from it | auto | DD23 |
| RC100 | A click enables a sync with the room off (a keypad programmed Start Sync, #603 LC16) | a session with no room edge, `room_at` `off`: captured at the click, returned at a disable click or the next room_off, and dropped at `SESSION_MAX_H`; **the STATE that the stream's start produces says `room` off and drops nothing, and a hello that says off does not drop a capture taken with the room off** (DD23) | auto | `syncbox-levels-design.md` LC16 |
| RC101 | A room_on while a capture is held | a return pending: it is cancelled and the capture kept (a room bounce); none pending and nothing has streamed in the session: replaced by a fresh capture (a missed room_off leaves a capture no stream froze, so a stale scene is the worse pre-state); a lamp has streamed and the capture is younger than `SESSION_MAX_H`: kept (the frozen frame is a worse pre-state than a stale scene); older: replaced | auto | DD23; [code: `entertainment.lua` `cancel_restore` 1195] |
| RC102 | A room_on while the previous return is still fading (the 10 s come-up) | the lamps' views are mid-fade and Hue says the returned scene is active: the return's own targets (the `own` window of 2.5) are the capture for those lamps and the returned scene is the scene fact | auto | 2.5 |
| RC103 | A room_off while the stream still runs (the Resume Guard hold releases "room_off", and the box's own stop follows by a second or two) | the return is armed and waits until no lamp streams (at most `RETURN_WAIT_MAX_S`, RC135), then `RESTORE_AFTER_S`; the STATE that follows the ROOM event drops nothing (DD23) | auto | [code: `guard.lua` 1299, 1832]; 2.2 |
| RC104 | Two rooms, two boxes, a shared lamp | one capture per lamp, from the first area (PB8); the lamp is returned when the last session holding it ends | auto | PB8 |
| RC105 | The bridge restarts between the capture and the return | the persisted capture applies at the first resync if the Hue bridge id, its age, the area and the lamps validate and the box's first hello does not contradict it (`on` or `unknown` keeps it; `off` drops a capture taken with the room on or unknown, unless a return was armed within `RETURN_RESUME_S`, which runs once); with no hello it waits; with no valid record the first-sight capture of RC18 | auto | DD12, DD18, DD23; 2.3 |
| RC106 | The bridge is away at the return | a recall or an activation cannot start: the covered lamps take their own put-back through the light queue's retry (30 s, then the devices are told what the bridge knows, #428 D8), and nothing later (RC28) | auto | 2.4 |
| RC107 | A stale, forged or misrouted trigger (`at` outside the window, a device Director does not show bound, an area or box id that is not the box's, a `seq` not newer) | ignored and logged: a forged room_off would recall a scene, so the checks are no weaker than STOP_AREA's (#483) | auto | 5.7 |
| RC108 | An older box with a new bridge, or a newer box with an older bridge | an older bridge ignores the message (one debug line) and keeps #602's put-back; the new bridge treats an area as session-managed only while a bound box said `sessions` and a capture is held | auto | DD25; [code: `common/dispatch.lua` 27-31, `syncboxes.lua` 654-685] |
| RC109 | An unbound stream ("another app"), a Hue app start with the room off, a blip with no session | no events exist, no session: #602's per-stop put-back, lamp by lamp | auto | DD25 |
| RC110 | The agent cannot be found (an empty lookup, another file name, an OS that lists it differently) | no Advanced Lighting fact; the lamps take DD22's default, and the Hue-state capture stands for the fallback and for Put each lamp back only; logged once per run | auto | 2.7; AP1 |
| RC111 | The agent's list errors, is empty, is slow, or is read later than `ASOF_READ_MAX_S` after `at` | no Advanced Lighting fact for this capture (a call slower than `SLOW_MS` also skips the agent for `SLOW_SKIP_S`, RC144); the Hue-state capture stands | auto | 2.7; AP4 |
| RC112 | A "(Toggle)" companion is active | never chosen: it is the `toggle_id` of another scene or, failing that, named so; activating it would not return the captured scene | auto | 2.7; U9 |
| RC113 | Several relevant Advanced Lighting scenes are active | the one that covers most of the area's lamps (ties: the lowest id); the others are logged | auto | DD27 |
| RC114 | The captured Advanced Lighting scene was renamed, deleted or renumbered during the film (a project restore, a dealer's edit) | id and name must both match at the return, else nothing is activated and its Hue lamps take their own put-back | auto | 2.7; SL13 |
| RC115 | A scene of Hue colours never reads `is_active` (the colour tolerance, U8; a light that caps below the scene's level) | not captured as an Advanced Lighting scene: no scene was active as far as A2 can tell, so its Hue lamps take DD22's default | auto | AP9; the research's section 6 |
| RC116 | An Advanced Lighting scene holds a Hue member beyond the sync's scope (a whole-home Hue Scene device) | not activated (DD5): its Hue lamps take their own put-back; its non-Hue members are the dealer's and unjudged | auto | DD5 |
| RC117 | `SendToDevice` errors, or the agent ignores the call | the scene's Hue lamps take their own put-back; Last Action says why; no retry | auto | 2.7; AP9 |
| RC118 | `is_active` after the activation (a colour scene may never read active, U8) | not read by the shipped module (a read is one more synchronous request); AP9 and AP10 measure the lag and the colour tolerance; no second action | auto | 2.7 |
| RC119 | The activation's own per-lamp burst reaches the bridge | not a word for `ALS_BURST_S`; a person's command in that window is not seen, a few seconds | auto | DD26 |
| RC120 | The activation fires Is Invoked and Becomes Active | the dealer's programming bound to them runs again; the manual says so; Put each lamp back only avoids it | auto | DD26 |
| RC121 | The chosen Advanced Lighting scene holds a Hue Scene device whose scene is also a Hue scene fact | the Hue scene is not recalled by itself: the activation includes it | auto | DD27 |
| RC122 | No Control4 ambient binding | nothing changes: the verdict is the sun's (a Hue sensor only when `USE_HUE_SENSORS` is on); no Status text | auto | DD24 |
| RC123 | The dealer unbinds the wall device while the driver runs, or the sensor is turned off in the device's own settings (the connection vanishes) | `OnBindingChanged` says unbound: the sensor drops out at once and its last reading is forgotten | auto | [verified: `API/22_miscellaneous/_23-OnBindingChanged.md`]; ambient survey A1, A4 |
| RC124 | The first message after a bind reads 0 | not a reading: ignored for `BIND_SETTLE_MS` (5 s) after a bind; **until the room's light next changes the box has no reading, so the sun decides** | auto | [house: the Modern Forms project's `ambient-pause-design.md` AP3; its 1.10 note: nothing arrives after a bind in a steady room] |
| RC125 | After a driver start or update the device sends nothing until it is bound again | the box unbinds and binds again `REBIND_MS` (30 s) after late init, **through the source binding it persisted (else 400)**, only when the dealer had bound it, never otherwise; the first film after an update is decided by the sun until the light changes (RC124) | auto | [house: the same, AP-D20] |
| RC126 | The last reading is a dim one older than `DIM_TRUST_S` (6 h), or the device went silent | a dim reading that old is not a verdict: the sun decides (the same answer whenever the sun also says dark); a bright reading stands however old (silence is a steady room); a bound sensor with no verdict shows in the Status tail | auto | ambient survey A6.3; #233 |
| RC127 | The sensor is at a switch in a hall or beside a lamp | it reads that spot, not the room; the dealer chooses the device; the manual says so | auto | ambient survey A5 |
| RC128 | A reading at the capture that the Watch macro has already changed | the snapshot is the last reading received before `at` (the device reports on change only, so a reading after `at` cannot be in it) | auto | DD20 |
| RC129 | A Navigator click starts a sync, a capture is held and nothing has streamed (a `room_on` came first) | replaced: the click's capture, as of the press with the "on its way" overlay, is the one kept; the earlier is logged. A scene recalled at 20:30 and a click at 21:00 captures that scene, not the one from 19:00 | auto | DD23 (b); A2's second moment; OQ17 |
| RC130 | A programmed Start Sync with a capture held (a Watch macro's last step) | the held capture is kept, logged. With none held (the room already on, no edge), it captures as of `at` less `LOOKBACK_S`, which is the Watch look if the macro's scene recall came more than 3 s earlier: `LOOKBACK_S` is the only protection, and OQ18 asks whether programming should count at all | auto | DD19, DD23; OQ18 |
| RC131 | A capture trigger while a return is pending (a click right after a disable, a room bounce) | any capture trigger cancels the pending return and keeps the capture; the stream that follows takes its lamps under it | auto | DD23 (a); 2.2 |
| RC132 | `ROOM` then `STATE`, `STATE` then `ROOM`, both in one tick, or a STATE that carries a stale `room` | a STATE updates the box's view (for `Held Room State`'s text and the log) and nothing else: it never drops a capture and never cancels a return; only a HELLO reconciles | auto | DD23; 5.7, 5.13 |
| RC133 | The bridge restarts inside a return's wait; the first hello says the room is off | an armed return whose `return_armed_at` is within `RETURN_RESUME_S` (120 s) runs once after the first resync; an older one is dropped as a missed edge | auto | 2.3 |
| RC134 | A hello that says off while a capture taken with the room off is held (a click session) | kept: the hello says nothing new; closed by a click, the next `room_off` or the age cap | auto | DD23 |
| RC135 | The stream never ends after the trigger (the box offline, another app holds the area, a stuck guard hold) | at `RETURN_WAIT_MAX_S` (60 s) the tree runs for the lamps that do not stream, skips the others, consumes the capture, and Last Action says how many lamps were left | auto | DD28 |
| RC136 | A drop: a hello that says off, the age cap, Forget Pairing, an area change | nothing is sent to any lamp; Last Action says so once; a lamp that streamed stays as the TV left it | auto | DD28; 2.2 step 5; OQ22 |
| RC137 | **The syncs with no session**: (1) no bound box, or an older box that never says `sessions`; (2) a room that was already on when no capture was held (a first install, a capture dropped by RC136, a `room_on` from an unknown state, RC91) and a sync then started from the Hue app or by programming; (3) an unbound "another app" stream, a Hue app start with the room off | #602's per-stop put-back, lamp by lamp, at every stop: no scene, no warm white, no Advanced Lighting. A4 says a stop is no trigger, and these are the syncs where it acts as one, because with no capture there is nothing to return to and the lamps would hold the TV's last frame for ever; the manual and the CHANGELOG say "a sync that stops by itself changes nothing" only inside a session | auto | DD25; OQ20 |
| RC138 | A `room_off` while an earlier return's recall or fade is still in flight | the capture was consumed when that return ran, so there is no second return; the dealer's Room Off commands go through and replace the fade from where it is | auto | RC38; 2.2 step 3 |
| RC139 | A scene deleted and made again with the same name (the Hue app's edit flow) | a Hue scene is matched by rid, so the remade one is a gone scene (RC22) and its lamps take their own put-back; an Advanced Lighting scene is matched by id and name, so one remade at the same id and name is activated (the dealer's own edit) and one at another id is gone (RC114) | auto | RC22, RC114 |
| RC140 | A reload within 5 s of the first lamp streaming | the first lamp's `streamed` flag is written at once, so the return is not lost; only later flips are debounced | auto | 2.3 |
| RC141 | The read shows the scene that Watch activated (the followed-room wiring reads a second or more after the first signal) | the agreement check rejects it: its targets differ from the lamps' views as of `t_cap`; no fact; the lamps take DD22's default | auto | DD29 |
| RC142 | An all-off Advanced Lighting scene reads active (a Goodnight scene tracked "Is Off", active whenever the lamps are off) | not captured, none active: returning to it would fire Is Invoked and Becomes Active (lock doors, arm the alarm) at the end of every film; DD22's default applies | auto | DD29 |
| RC143 | Room Off programming that touches only the non-Hue members of the captured Advanced Lighting scene | invisible to the bridge: the activation can light them again; the manual says so and Put each lamp back only is the escape | auto | DD26; section 9 |
| RC144 | An agent call slower than `SLOW_MS` | reads stop at `CAPTURE_BUDGET_MS`; the agent is skipped for `SLOW_SKIP_S` and the log says so once | auto | DD29 |
| RC145 | A member's proxy id is not in the registry and `proxy_of` cannot resolve it | that child is unresolved, logged once; a scene whose only relevant members are unresolved is not relevant | auto | 2.7 "The capture" step 4; 5.12 |
| RC146 | A `user_disable` with the room still on (a click, or a programmed Stop to pause) | the return runs at once: the room goes to the scene captured before it powered on, and the Watch look is gone (DD17, DD19); a later enable captures anew, as the room then is | auto | DD19; OQ18, OQ19 |

## 3. #609: sources and their lifecycle

#609 asks what the sync box driver keys by a Control4 device id, proxy id or
name, and what it does when the thing behind that key is deleted, re-added,
replaced by another driver for the same hardware, renamed, moved, restored
from a backup, or never gave a hint of what it is. The answer, case by case,
is the owner's rule RD6: automatic, offered (one click) or forbidden without
a click, where automation that makes a later manual fix harder is wrong.

### 3.1 What is keyed by what

One store holds a Control4 id as its key. Everything else per source is read
when needed.

| State | Key | Where | Kind |
|---|---|---|---|
| **Source Sync Modes** `syncbox_source_modes`: `{ ["<id>"] = { mode, name } }`, at most 64 (`STORE_MAX`), read once per run and cached | the id the Source list gave: the upstream provider's id, or the id the followed room selected | `syncbox/sources.lua` 90, `modes()` 306-330, `set_mode` 356 | persisted (`PersistSetValue`), the only one keyed by a Control4 device id |
| `syncbox_follow_room`: `{ mode = own/none/room, id, name }` | a Control4 room id, with the name it had | `syncbox/room.lua` | persisted; W24 already compares the stored name with the id's name at the first check of a run |
| `syncbox_seat`, `syncbox_awake`, `syncbox_levels`, `syncbox_box_own`, `syncbox_wiring_offer`, `syncbox_name_pair` | the box's own hardware id (12 hex), never a Control4 id; applied only to the same box (AC29, B7) | `seat.lua`, `awake.lua`, `levels.lua`, `own.lua`, `offers.lua`, `names.lua` | persisted |
| `syncbox_token`, `registration_id`, `box_id`, `address`, `syncbox_wiring`, `syncbox_rows`, `syncbox_offline_since`, `syncbox_rest_awake` | this device | `syncbox/store.lua` 36-41 | persisted |
| `syncbox_area`, `syncbox_programming.area` | Hue entertainment area ids, with the repoint table (`areas.lua` 83) | `syncbox/areas.lua` | persisted; Hue-side lifecycle, handled, unchanged |
| HDMI 1 to 4 Sync Mode | the box's input number, that is the cable | `driver.xml` 201-256 | a property; Director keeps it with the device |
| `sources.seen` (at most 64 ids the followed room selected), `follow.up` cache (ids bound to HDMI 1 to 4 and what sits behind them), `av.bound` (BINDING_CHANGE_ACTION), `f.chosen` and `a.chosen` (the input Control4 last selected), `st.offers_said`, `st.path_offered`, `st.follow_said` | ids | `sources.lua`, `follow.lua`, `av.lua`, `driver.lua` | memory only, gone at every driver start |
| the wired input of #602 section 8 | nothing stored per source: the route's input, or the one input Composer connects (`av.lua` 969-981, `follow.lua` 679-686) | read live | derived |
| the Game and Music guesses | nothing: `GAME_HINTS` over the protocol driver's file name, `MUSIC_PROXIES` over the proxy's | `sources.lua` | derived, stateless |
| the bridge's `syncboxes` | the box's device id, memory only, forgotten on GOODBYE or unbind, asked again by `ASK_HELLO` after a restart | `bridge/syncboxes.lua` | nothing outlives a box device |
| the bridge's session record (DD12): per area, the capture's lamp states, Hue scene facts and the Advanced Lighting fact | the entertainment area id and Hue rids; the Advanced Lighting scene's Control4 scene id, always with its name | `bridge/session.lua`, `entertainment.lua` | persisted on the bridge; validated at use (SL13); cleared at the return |

No programming line carries a source id: Set Source Sync Mode is an action
(`driver.xml` 323-433), not a command, so there is no stale-value problem of
the kind a stored command parameter has.

### 3.2 The rules (SL)

| # | Rule |
|---|---|
| SL1 | **Identity.** A source is its proxy's Control4 device id; a protocol id resolves to its proxy through `describe(id).ids`. A stored setting is found by the id asked, else by any other id of the same device (`ids`), and is written under the id the Source list or the room gave. Which kind of id each path returns (the room's variable 1000, `GetBoundProviderDevice`) is [assumed] a proxy id and is read once (RM13); the rule holds either way |
| SL2 | **What an entry carries.** `mode`, `name` and, new, `file` (the protocol driver's file as `describe` gives it, `driver_file`, lower case), `kind` (the proxy kind), `slot` (where the source was last connected, below), `room` (the room's name as `GetDevices`' `roomName` gives it, capped; read only to tell twins apart, SL3) and `at` (`os.time` of the last write). Refreshed only through the one classifier of SL3 (a fingerprint is never overwritten on sight), and written only when something changed. An entry saved before this change has none of them, a **legacy entry**, and keeps working on its name alone; it gains them at its next sighting classified *same* or *renamed* |
| SL3 | **A stored mode applies only while the id still looks like the device it was stored for.** One classifier, `S:classify`, used by `reconcile`, `candidates` and `setting`, gives each stored entry one verdict. With the device present: **same** when name and file both equal what is stored; **renamed** when the file equals, the name differs and no other present device shares that file (the name is refreshed); **driver changed** when the name equals and the file differs (the same device with another driver, the mode applies and the file is refreshed, logged); **held** when both differ, **or** when another present device shares the entry's file and either the names differ or, the names being equal, the stored room is known and differs (two consoles or two Apple TVs share a file and often a name, and a restore that reissues ids can hand one's stored mode to the other, SC37). A **legacy entry** (no file) is *same* when the name equals and *renamed* when it differs, which is today's behaviour: the mode applies by id, and holding every renamed legacy entry would turn the first upgrade into a wall of clicks; it gains its fingerprint then (SC38). A held entry is not applied, is shown, and costs one click (SL5, `keep`); the guess is used meanwhile. The room is read for twins only: a source moved to another room with a unique name and file is *same* (SC6) |
| SL4 | **Gone entries are never pruned by the driver.** A lookup that fails or answers nothing is "unknown" for any step that changes data (as `describe`'s "gone" and "error" already differ). Only a click forgets: the Source list's `Forget gone sources`, or picking the source with Automatic |
| SL5 | **Offers, never applied by themselves.** A candidate is a present, unset source that is connected upstream of the box or was seen selected in the followed room. It matches a gone entry **by name** (equal, case-insensitive) **or by slot** (equal on both sides, where the entry's slot is known). An offer is made only when exactly one candidate matches and no signal points at a second one; with several gone entries wanting one candidate, the one with the latest `at` is offered. The text names the signal and the stored mode. **An offer can be declined** (`decline:<from>`): that stops its Status tail until the next driver start (memory only; the permanent end is forgetting the gone entry, SL15). While an offer waits the unset candidate follows the guess (Game from a driver file, Music from a proxy kind), which can contradict an explicit mode stored on the gone entry (Video, say); the offer's text names the stored mode so the owner sees both (SC40) |
| SL6 | **Re-validated at the click.** `from` is still gone, `to` still present and unset, the signal still holds, no second candidate has appeared; else the click answers "that offer is gone; open the Source list again". A restore that brings the old device back between opening the list and the click must never move a live device's mode. A `source:<id>` or `keep:<id>` pick is checked present at the click |
| SL7 | **Waiting offers and holds are visible beyond Last Action.** The Status ends with a short form while one waits (3.5), the Source Sync Modes row marks it, and Last Action says it once per run per pair, as today |
| SL8 | **The guess is stateless.** Game from the driver's file name and Music from the proxy kind are recomputed from whichever device is present, labelled "(guessed from its driver)", and never stored. A replaced source is therefore re-guessed by itself and nothing is lost that was never kept |
| SL9 | **Anything derived from Composer's connections is read live and never learned.** Exactly one connection to the box's HDMI inputs gives a target; several, or none, give no target and a hint, in every wiring (today the second output takes the lowest input silently, SC20) |
| SL10 | **Box-level records stay keyed by the box id; project-level ones belong to the device.** A device deleted and added again loses its pairing, Source Sync Modes, Follow Room and HDMI n Sync Modes, and nothing tries to recover them (there is nothing to recover from). Update Driver in place is the rule, and the manual says so |
| SL11 | **One reconciliation per start, plus the events that mean something changed.** `reconcile` runs **synchronously inside `route.start`, before `route.sources_row()`**, so that nothing refreshes a fingerprint first (`candidates` is reached through `summary` at every sighting, SL14); again at late init plus 5 s, once a run, and then on OnPIP, OnItemNameChanged and the documented OnItemAdded and OnItemRemoved [verified: `API/7_event/_1-RegisteringforSystemEvents.md`], coalesced to one run per second, all registered by name through `C4SystemEvents` as the driver registers OnPIP and OnItemNameChanged today (`src/hue_syncbox/driver.lua` 4101-4120). OnItemAdded and OnItemRemoved are the signals for the added and deleted cases (SC1 to SC4); OnPIP fires when bindings, names or media change, which the driver already relies on (the comment at `driver.lua` 4101-4106), and the reconcile is idempotent, so an extra trigger costs one coalesced run. No recurring timer, no polling; the one-shot timer follows the driver's `st.timers` and `disarm` convention (`driver.lua` 384-403, 4232-4234), not a bare `C4:SetTimer`. **OnProjectRestored and OnItemMoved are not registered**: neither is in the SDK's event pages; their ids are known only from Snap One's library (`~/c4-tools/drivers-common-public/global/handlers.lua` 76 and 194, read only) and from `docs/edge-cases-control4.md` 61 and 3.6, whose restore test is still pending (234); OnItemMoved has never been seen on the house [house: `docs/scene-rooms-research.md` E11]. A restore is expected to reload the project and read as a driver start: `OnDriverLateInit` receives `DIT_STARTUP` for "Director starting or a new project being loaded" [verified: `API/22_miscellaneous/_25.1-OnDriverLateInit.md`], **[assumed] for a restore** (`edge-cases-control4.md` 3.6 pairs OnProjectRestored with `DIT_STARTUP`), and a restore that raises only OnItemAdded events is covered by the added-case trigger. The driver ignores the `dit` argument today and keeps ignoring it |
| SL12 | **No programming command takes a source parameter.** If one is ever added it stores id and name and resolves them in one place, as `areas.lua` repoints, because a programming line keeps the value it was written with |
| SL13 | **#613 persists one record, the session's capture** (DD12). A target it stores (a Hue scene rid, an Advanced Lighting scene's id and name, a lamp) follows SL1 to SL4: id and name, validated by name before use, never pruned by the driver, otherwise only offered. For the capture, "never pruned" means that it is dropped only by the return, by a fresh capture that replaces it while nothing has streamed (DD23), the age cap, a HELLO (never a STATE) that says the room is off over a capture taken with the room on or unknown, Forget Pairing or an area change, or a failed validation, and that a mismatch is never acted on (the lamps take the fallback or the default), so nothing is applied to a different scene by itself |
| SL14 | **One classifier, applied in one order.** `S:candidates` today overwrites a stored name whenever it differs from the device's, on every call [code: `sources.lua` 464-467], and `route.start` reaches it through `sources_row` and `summary` before any reconcile [code: `driver.lua` 4097, called from `OnDriverLateInit` at 4175]. It must call the classifier of SL3 and refresh a name only for *same*, *renamed* and *driver changed*; otherwise a reissued id's stored name would be replaced by the new device's before SL3 sees it, and the held case would never fire |
| SL15 | **Forgetting never takes an offer's source.** `Forget gone sources` forgets every gone entry that has no waiting offer, and its item reads `Forget gone sources (2 gone, 1 has an offer)` while one waits; it has no undo, so it must not remove what an offer still needs. Declining an offer (SL5) makes its entry forgettable. Picking a gone source with Automatic still forgets it, as today |

**The slot.** Where a source was connected when last seen, as text: the
box's HDMI input and the binding on the receiver the source feeds,
`"<n>:<binding>"` (for example `"1:1003"`: the source feeds the receiver's
input 1003, which the box's HDMI 1 reads). It exists only for a source `upstream()` found (`via` and `via_binding`, new,
5.8); a source only seen selected in the room has no slot, and its entry
keeps whatever slot it had. A source that feeds the box directly (in line) is
not a candidate at all: `upstream()` puts the provider of each of the box's
inputs in `inputs` and only what feeds those providers in `sources` [code:
`sources.lua` 278-299], and an in-line input is keyed by its own cable, HDMI n
Sync Mode (SC23), so a slot of the form `"<n>:0"` cannot occur.

### 3.3 The lifecycle cases (SC)

Class: **auto**, **offered**, **forbidden** (never without a click), **none**.

**A. A source with a stored mode.**

| # | Case | Today | Rule | Class | The owner sees |
|---|---|---|---|---|---|
| SC1 | Deleted in Composer, nothing replaces it | the entry stays, row `Apple TV: Music (device gone)`, the Source list keeps it, picking it with Automatic forgets it [code: `sources.lua` `candidates` 456, `entry_text` 504] | kept (SL4); the list gains `Forget gone sources`, one click that forgets every gone entry **that has no waiting offer** and says how many; while an offer waits the item reads `Forget gone sources (2 gone, 1 has an offer)` (SL15) | auto keep; forgetting offered | the row's `(device gone)`; the list item |
| SC2 | The same source deleted and added again: new ids, same name | W21: exactly one present unset source of the same name gives an offer, once in Last Action, first in the Source list; the click moves the mode [code: `sources.lua` 547, `accept` 565-576] | offered, with the signal named; re-validated at the click (SL5, SL6) | offered; forbidden: applying it by itself | `Offer: Apple TV (device 91) replaces a source set to Music: give it Music`; the Status tail |
| SC3 | Replaced by another driver for the same hardware, same name (the game console of 2026-12-04) | the stored mode (if any) is offered as SC2; the **guess is made again** from the new driver | the mode: offered; the guess: auto and stateless (SL8) | as stated | the new device's own line, `Game Console: Game (guessed from its driver)` |
| SC4 | Replaced by another driver, a different name, at the same place (same slot) | nothing offered: the offer is by name only, so the gone entry stays and the new source reads Automatic | offered by slot (SL5), the text names why | offered; forbidden: applying it | `Offer: Console (device 91) is connected where Game Console (device 41, gone) was: give it Game` |
| SC5 | Renamed in Composer, same id | the stored name follows at the next sighting [code: `sources.lua` `candidates` 456-466]; the rename branch of `OnSystemEvent` runs `fr.check()` and `ofr.renamed()` and returns before `route.sources_row()` [code: `driver.lua` 4125-4132], so the row waits for the next OnPIP | the row is refreshed on a rename too, coalesced (SL11); a stored name is never overwritten by the fallback `device N` that `describe` uses when both name reads fail [code: `sources.lua` 208] | auto | the row with the new name |
| SC6 | Moved to another room | nothing depends on a source's room; `room_id` is read and unused | nothing; **nothing is ever keyed by a source's room** | none | nothing |
| SC7 | A new source added | it reads by the precedence set > Listen > file guess > kind > Video, stores nothing, and appears once connected upstream or selected in the room | unchanged | auto | its line after the next OnPIP, or when the Source list opens |
| SC8 | The project restored from a backup (ids may come back, or be reissued, and the store may be older or newer than the project) | the stored mode is applied by id to whatever device now has the id; Follow Room has W24, sources have nothing | **reconcile at start (SL11)**: each stored entry is classified by SL3: *same*, *renamed*, *driver changed*, *held* or *gone* (kept); a legacy entry (no file) matches on its name alone (SC38) | auto for same, renamed, driver changed and gone; **held is offered** (`keep:<id>`: keep it for this device, or forget it); forbidden: applying a held entry, pruning anything | the row `Turntable: Video (the Game stored for Game Console is held)`; the Status tail; one log line `source modes: 5 kept, 1 renamed, 1 held, 2 gone` |
| SC9 | A driver that gives no hint of what it is | `proxy_kind` is nil for a combo driver; Game only from a file name with a hint; Music only for the named proxies; else Video | Video by default (safe and visible); the stored setting is the fix, one visit. A hint from `C4:GetDeviceData(id, "manufacturer"/"model")` is **not** in this build: Director's answer for a protocol id on 3.4.3 is unknown [assumed], RM13 reads it first | auto | the source reads `Video` |
| SC10 | Two sources with the same name | both rows read alike, `Apple TV: Video` | when two or more present or stored sources share a name, each row and list item adds its id and room: `Apple TV (device 41, Den): Video` (the room from `GetDevices`' `roomName` [verified: `API/22_miscellaneous/_9-GetDevices.md`]) | auto | the disambiguated text |
| SC11 | Several gone entries of one name and one replacement | each yields an offer to the same target | the most recent (`at`) is offered, the text adds `(was device N)` | offered | one offer |
| SC12 | A "Do not sync" source is replaced (the highest-consequence loss: the replacement reads Automatic and syncs a source that bypasses the box, #602's dark watchdog and re-seat territory) | offered like any, in Last Action once | offered like any, but it is also in the Status tail and the row until it is answered or declined (SL7), not one transient line. **The cost is stated in OQ8**: until the click the replacement reads Automatic and a sync of a source that bypasses the box can run into the dark watchdog, the re-seat and the cure's visible power-save. The alternative, holding a replacement out of sync until the click, applies a mode to a device by itself and is OQ13, not built | offered | the Status tail `sources: 1 offer waits` (long form in the log) |
| SC13 | Which kind of id is the key | the room's variable 1000 and `GetBoundProviderDevice` are assumed proxy ids; `setting()` and `set_mode` use only the exact id, `describe` collects `ids` | lookups try the id, then the device's other ids (SL1); RM13 settles the kind | auto | nothing |
| SC14 | A click on an offer or a pick made from a list opened earlier | `accept` checks only that `from` has a record and `to` has none [code: 565-576] | re-validated (SL6) | auto | `that offer is gone; open the Source list again` |
| SC15 | The store is full (64) and some entries are gone | `set_mode` refuses `too many sources with a sync mode of their own` | the refusal adds how many are gone and names the cure: `(2 of them are gone: Forget gone sources in the Source list)` | auto | the refusal text |
| SC16 | A lookup fails (an error, an empty answer) | `describe` answers `"error"`, which is not `"gone"` | unchanged; nothing changes data on "unknown" (SL4) | none | |
| SC17 | A device deleted after the backup comes back with its id | its stored mode applies again (it matches); that is why nothing is pruned | unchanged | auto | |
| SC18 | The id is now another device (a reissued id) | the old mode would apply to it | held (SC8) | offered | as SC8 |
| SC37 | Two present sources share a driver file (two Apple TVs, two consoles), often a name, and a restore reissues their ids | the stored mode of one applies to the other: its name or its file matches | the stored mode is not taken to be the other's: held when the names differ, or the names are equal and the stored room differs (SL3); one click each | offered | the held row of SC8 |
| SC38 | A legacy entry (saved before this change, no `file`) whose name differs from the device now at its id | applied by id, its name refreshed silently | *renamed*: the mode applies as today and the fingerprint is written; the first upgrade costs no clicks | auto | nothing |
| SC39 | An offer the owner does not want | it waits in the Status tail and Last Action until answered; there is no decline | `decline:<from>` ends its Status tail until the next start; forgetting the gone entry ends it for good (SL15) | offered | the picker item `Not this one: keep Apple TV (device 91) as it is` |
| SC40 | An offer waits and the unset candidate's guess contradicts the gone entry's stored mode (Game guessed, Video stored) | the guess applies; the offer's text names the new device's mode only | the guess applies meanwhile; the offer's text names the stored mode too | auto guess; offered mode | the offer's own text |

**B. The wired input** (#602 section 8; nothing is stored per source).

| # | Case | Today | Rule | Class | The owner sees |
|---|---|---|---|---|---|
| SC19 | A connection moved in Composer (HDMI n to m) | the target follows Composer: `follow.refresh` at OnPIP and BINDING_CHANGE_ACTION, `av.bound` event-fed; Control4's last selection stays the target until Room On or Off (8.2) | unchanged; learning an input is forbidden (8.1) | auto | |
| SC20 | Several connections to the box (a leftover left behind a move) on the second output | behind a receiver: exactly one connection, else none (`av.lua` 977-979). On the second output the lowest connected input is the target and the start's `hdmiSource` [code: `sources.lua` 283, `follow.lua` 317, 684] with no check | **exactly one connection gives a target in every wiring; several give none** (SL9): `upstream()` returns `first_input` only when one input has a provider, and `connected` (the sorted list of inputs that have one) always; the second-output plan writes no `hdmiSource` and has no put-back target, and Status says `several HDMI connections` (long form in the log: `Composer connects sources to HDMI 1 and HDMI 2 of the box: remove one`). **This changes live behaviour on the second output**, where the lowest input is taken silently today, so RM15 reads the house's `connected` list before the build ships: a house with a leftover second connection would lose its put-back target and its `hdmiSource` | forbidden: guessing | the Status tail `several HDMI connections` |
| SC21 | The cable moved without Composer (the picture is on HDMI 3, Composer says 2) | the put-back moves the box to Composer's input; the fight bound stops after 3 moves in 60 s and says so | unchanged: never learn the other input; the hint of `edge-cases-syncbox.md` C6 is a documentation item, with no code in this build | none | the fight's own Attention text |
| SC22 | The seat record after a re-cable | a stale `slept_on`/`awake_on` costs at most one false "at risk", cleared by `reset("wiring")` | unchanged | none | |
| SC23 | In line, HDMI n Sync Mode | keyed by the cable: a replaced source on the input keeps it, a moved source leaves it behind | unchanged; the manual says it belongs to the input; settings are never moved between inputs on a device guess | none; forbidden: moving them | the manual |

**C. The followed room** (already handled in #557, W3 to W24; confirmed, not
changed).

| # | Case | Rule | Class |
|---|---|---|---|
| SC24 | The followed room renamed | the id stands, the label and Status follow, Last Action once (W3) | auto |
| SC25 | The room deleted | follows nothing, never another room; Status note and Last Action once | auto; nothing picked for the owner |
| SC26 | Deleted and made again with the same name | one same-name room is offered, two or more none; the offer is in Last Action only (a Status line is not added in this build) | offered |
| SC27 | Two rooms with the same name | the list labels add `(room N)`; no offer | auto |
| SC28 | The box device moved to another room | the default `own` follows it, said once; an explicit room stays with a Status note | auto |
| SC29 | A restored project | W24: an explicit room whose name differs from the stored one is not followed until a click | auto hold, offered |

**D. The box, and the bridge.**

| # | Case | Rule | Class |
|---|---|---|---|
| SC30 | The box device deleted and added again | new device id, empty store: pairing, Source Sync Modes, Follow Room and HDMI n Sync Modes are lost. Nothing tries to recover them (SL10); the manual says Update Driver in place, and that the Source Sync Modes row is a readable record to note first | forbidden to recover |
| SC31 | A different physical box under the same device | box-id records are ignored for another box (B7, AC29); Source Sync Modes and Follow Room carry over, correctly: they describe the project | auto |
| SC32 | Forget Pairing, then pair again | `route.forget` clears seat, awake, levels, wiring; sources and Follow Room stay | auto |
| SC33 | A restored project with an older pairing | a refused token, one click to register (AC29, B5) | offered |
| SC34 | The box renamed in Composer or in the Hue Sync app | the names rule (Q5, N1 to N34) | auto |
| SC35 | The bridge driver replaced | binding 1's OnBindingChanged brings the hello (`driver.lua` 4196-4210) | auto |
| SC36 | A Hue entertainment area deleted and made again | `areas.lua`'s repoint table, unchanged | auto |

### 3.4 What the 2026-12-04 observation shows, and what it does not

The row read `Game Console: Game (guessed from its driver)` after the
console's driver was replaced: old proxy gone, new device and proxy ids, same
name, its HDMI Out bound to the same receiver input. #609's first comment
quotes that one row and the owner's reading, "the per-source list is matched
by name today"; it says nothing about other rows, so **that no `(device gone)`
row was present is [assumed]** (RM13 reads the row again). The single row does
**not** show matching by name: had a mode been stored for the old device, the
row would also have carried a `(device gone)` line. What fits it is the
stateless guess: the new driver's file name holds `xbox` (a `GAME_HINTS`
entry) and its proxy is a media player, so `describe` gave the file hint and
`mode_for` answered Game [code: `sources.lua` `guessed_game`, `mode_for` 414].
The next selection of the new device reads Game too, computed fresh. Nothing
was lost because nothing was stored; what can be lost on a replacement is a
stored mode, above all "Do not sync" (the manual tells dealers to use it for a
source that does not pass the box), and that is what SC2 to SC4, SC8 and SC12
protect.

### 3.5 Composer texts, all of them

Length. The Source list's items are one line each: the longest offer text is
94 characters and `entry_text` allows 96. Composer clips a *row* at about 75
characters [house: `docs/edge-cases-automations.md` 142], and the Source Sync
Modes summary row (up to 16 entries joined by "; ") already runs past that
today; whether the drop-down clips an *item* is [assumed: it shows it whole or
wrapped, as today's offer text does]. The Status joins its parts with "; " and
has no length cap in the driver [code: `driver.lua` `status_text` 590-645]:
the new parts use the short forms below (`ofr.attention_parts(true)`, as the
existing parts do), so they add at most about 25 characters each, and the long
form goes to the log.

| Where | Text |
|---|---|
| Source list, an offer by name | `Offer: Apple TV (device 91) replaces a source set to Music: give it Music` |
| Source list, an offer by slot | `Offer: Console (device 91) is connected where Game Console (device 41, gone) was: give it Game` |
| Source list, a held entry | `Held: Turntable has Game stored for Game Console: keep it` (picks `keep:<id>`) |
| Source list, declining an offer | `Not this one: keep Apple TV (device 91) as it is` (picks `decline:<from>`) |
| Source list, gone entries | `Forget gone sources (2)`, or `Forget gone sources (2 gone, 1 has an offer)` (picks `forget:gone`) |
| Source Sync Modes row, a held entry | `Turntable: Video (the Game stored for Game Console is held)` |
| Source Sync Modes row, duplicates | `Apple TV (device 41, Den): Video` |
| Status tail, short forms | `sources: 1 offer waits`, `sources: 1 mode held`, `several HDMI connections` |
| log, the long forms | `Source Sync Modes: 1 offer waits (see Set Source Sync Mode)`, `Source Sync Modes: 1 stored mode is held (see Set Source Sync Mode)`, `the box has several connections in Composer (HDMI 1, HDMI 2)` |
| Last Action after `forget:gone` | `Source Sync Modes: forgot 2 sources that are gone` |
| Last Action after `keep:<id>` | `Source Sync Mode of Turntable: Game (kept for this device)` |
| Last Action after `decline:<from>` | `Source Sync Modes: offer for Apple TV declined until the next start` |
| Last Action, a refusal at the cap | `Set Source Sync Mode: not set (too many sources with a sync mode of their own; 2 of them are gone: Forget gone sources in the Source list)` |
| log, once per reconcile | `source modes: 5 kept, 1 renamed, 1 held, 2 gone; connected: 1,2` |

## 4. Control4 guidelines

Sources, as [`c4-lighting-guidelines.md`](c4-lighting-guidelines.md) section
2 names them: BP (`FUND/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`),
EX (`_51-LIGHTV2EXTRAS.md`), the light_v2 proxy protocol (LV2) and
Control4's dealer pages. Every brief for the builders of 6.1 (A, B, C, D, E,
K, L, M, N and the coordinator's driver work) names them and the checklist as
required reading. The return is the lighting feature, and so are the Advanced
Lighting scene it activates and the wall device's ambient sensor it reads; the
Source Sync Modes of #609 are not lighting (L58 puts a UI Button outside the
Lighting menu), so section 3 meets no row.

| Rows | Guideline (paraphrased) | How this feature meets it |
|---|---|---|
| L2, L4, L55 | a transition is reported with CHANGING, closed by CHANGED | **not met for the restore's fade**, the same departure #602's PB3 wrote: Hue reports where a light is, never where it is going (D3), so the device's state changes when Hue's echo comes, as CHANGED only; the device kept the pre-sync state through the film, so for a lamp put back exactly nothing changes and no event fires (PB6b) |
| L6, L9, L53, L68, L64 | outside changes reach the proxy; a light that is on never reads off; LEDs and tiles show the real state; events fire for every change | met after the restore (the devices match the lamps again, and every change that the restore makes reaches them as an echo); **not met, by the owner's decision, for what was asked during the film**, now over the scope of a returned scene and over the members of an activated Advanced Lighting scene, not only the streamed lamps (departure 1); **and not met between a self-stop and the return**: the lamps hold the TV's last frame while the Hue Light devices still show the pre-sync state, as they do during the film (PB6b, departure 11); a Hue Scene device's tile and keypad follow the scenes module's bookkeeping (2.4, 2.9) |
| L7 | do not flood the proxy with intermediate levels | unchanged: a Hue Light device throttles its reports to one a second, the last exact; a recalled room settles lamp by lamp within a second or two |
| L10, L11, L15, L16, L23 | rates are declared and enforced; Control4's own feel is a tap's ramp; the proxy keeps a default rate | the fades are bridge properties in whole seconds, 1 to 60, one `dynamics.duration` per PUT, inside the 6 000 000 ms these drivers already declare; **not met as to the rate itself** (departure 8): the times are not the lamps' own Click Rate Up and Down (default 3 s, L16) and bypass the proxy's default rate (the bridge does not know a device's rate, a lamp with no device exists, and the default reads 0 until the proxy sends one); an Advanced Lighting activation fades at the scene's own rates, which this driver cannot set (departure 9) |
| L12 | `supports_brightness_stop`: a ramp can be stopped where it is (`SET_BRIGHTNESS_STOP`), for scene ramps, the Daylight Agent and the Brightness Stop link | unchanged: the devices declare and handle it for the ramps they run; the bridge's fade is not a device ramp |
| L44 | a tap while the light is ramping stops it at the level it has reached | **not met during a bridge-owned fade** (departure 4): the devices run no ramp, so a tap does not stop it; with a 10 s come-up this is visible, so the default of 10 s is the owner's to tune (OQ7) |
| L17, L20, L31, L32, L33, L35 | turn-on goes to the On preset and the Default On colour; a colour set while off does not turn the light on; warm dim | the warm white is an **owner's exception** (departure 2): a bridge-initiated turn-on, which Control4's own lighting never does except by programming or a schedule; it meets the spirit: 2700 K, the house's Default On colour, capability-aware (L27, L28), never below `min_dim`, never to a lamp that did not stream, cancelled by any word in the scope (2.5), given only when the lamp streamed in a session and no scene was active (DD22), and switched off by Warm White Level 0; the lamp's own Default On Brightness and Colour live in its light device, not in the bridge, so using them is a follow-up (section 9). Warm dim is for brightness commands (D12); the restore's colour is fixed |
| L27, L28 | capabilities per bulb; colour temperature in range | the warm body is built from `hue_model.caps` and clamped to the lamp's mirek range (2.6) |
| BP "Handling Consecutive Brightness and Color commands", D9 | brightness and colour sent together are combined | one PUT per lamp carries on, brightness, colour and the fade; a recall is one request per scene |
| BP "Setting Color while the Light is Off" | do not turn on only to set a colour | an off lamp that goes back off gets a bare off, no colour; the warm white is an explicit turn-on, departure 2 |
| BP "Brightness Target API" | a change is a target over a rate | the fade is the rate; the proxy is not told the target (departure 3) |
| L58, L59 | lighting lives in the Lighting menu; scenes belong in the Scenes view (L59 is Partial and unchanged); a scene belongs to its mapped room (the #469 O4 note under L58, `docs/scene-tracking-design.md` O4) | a Hue scene is recalled only inside the sync's rooms and never the whole home (DD5, RC9); an Advanced Lighting scene is activated only when its Hue members lie inside them (2.7, RC116) |
| L62, L63 | join Advanced Lighting scenes with `reduced_als_support`; check the held ramp | the devices are unchanged, and the row stays Partial: **the bridge now finds the agent, reads which scenes are active and activates one** (2.7) by calls and requests that are undocumented for a third party (departure 9), [assumed] on OS 3.4.3 until the probes AP1 to AP10 (RM14); ALS has never been exercised on the house, so the first activation is AP9's, on a throwaway one-member scene, and AP10's second write, on a throwaway mixed one, follows |
| L71, L79 | events are sorted, ids are fixed | the new event Lights Put Back has `sort_order` 3 and id 3, never reused; the two new variables are added in `OnDriverInit` and never renamed or re-typed; events 1 and 2 unchanged |
| L73, L74 | information rows read-only, status fits the column, editable properties have tooltips | `Last Put-Back`, `Held Room State` and the two variables are read-only, each row at most 75 characters; the three new bridge properties and the box's `Ambient Bright From` carry tooltips (Warm White Level says 0 means never; Ambient Bright From says unbound changes nothing); Last Action texts are one decision per piece; the sync box's Status tail uses short forms (3.5, 2.9) |
| L76 | actions are for setup | no action is added |
| L82, L84 | prefer dynamic capabilities; declare the minimum OS | **no `<capabilities>` change in any driver, so no controller reboot** (2.8): the agent route needs no capability, full ALS is not used, and the box's new connection is a connection; that the new event, variables, list item, rows and connection appear after Update Driver without a reboot is [assumed] (2.8, RM16); the minimum OS stays 3.3.0 (`FireEventByID` is from 2.8.0 [verified: `API/7_event/_4-FireEventByID.md`], `GetProjectProperty` from 3.0.0 [verified: `API/24_properties/_2-GetProjectProperty.md`], `AddVariable` from 1.6.0 [verified: `API/36_variable/_1-AddVariable.md`], `SendUIRequest` from 2.9.0, `GetDevicesByC4iName` from 1.6.0 and `GetDevices` by file name from 2.10.0 [verified: `API/22_miscellaneous/_36-SendUIRequest.md`, `API/25_proxy/_4-GetDevicesByC4iName.md`, `API/22_miscellaneous/_9-GetDevices.md`], `C4:GetTime` from 3.2.3 [verified: `API/34_timer/_2-GetTime.md`]) |
| L87, L88, L89 | a command must not look delivered while the bridge cannot be reached; status says what is wrong; a command is retried for a bounded time | a restore that cannot start its recall puts the lamps back through the light queue's retry (30 s, then the device is told what the bridge knows, #428 D8); Last Action says `scene ... not recalled: the bridge did not answer; lamps put back` |
| the SDK's documented APIs only (`CLAUDE.md`) | stick to documented APIs | **not met, departures 9 and 10:** the Advanced Lighting agent's file name and its two read requests, and the ambient sensor's connection class and command, are undocumented; each is optional (A1, A3), guarded, measured before it is switched on (AP1 to AP10, RM18) and fails soft to what the contract did without it |

**Departures**, written under D21 by the coordinator, as #602 wrote its own.
The first two are the owner's exceptions (as D20 and D21's first departure
are); the rest follow from what Hue or Control4 offers, or are this
contract's own choices, each with its reason:

1. **The override reaches the lamps that did not stream** (RD1): a lamp of a
   recalled room or zone that never streamed returns to the scene, whatever
   anyone did to it during the film. Control4's dimmer ends in its last
   command (L6, L9). Hue would allow keeping it. The owner's own exception.
2. **A sync lamp comes on warm white, or goes off, whatever it was before**, in
   a dim room after a video or game sync (RD4 rule 3, A2): an off lamp is
   turned on (a driver-initiated turn-on, L17, L31) and a lamp that was on
   with no scene is not given back its own state. The owner's own exception;
   cancelled by any word, given only when the lamp streamed in a session and no
   scene covered it, and switched off by Warm White Level 0 (OQ15 asks whether
   a lamp that was on should keep its exact state).
3. **No CHANGING for the fade** (L2, L4): forced by Hue (D3).
4. **No tap-stop during the fade** (L12's neighbour L44): the devices are
   not told a ramp. Not forced by Hue: the bridge could tell a device `{
   target, duration }` so it runs its own ramp bookkeeping; not built
   (section 9).
5. **A time-based scene returns at its own transition and at the slot
   current when the room goes off** (RC8): forced by Hue, where an activate takes
   no usable duration (V6) and a slot scene cannot be recalled without
   ending the schedule (V11).
6. **A dim since the scene was recalled flattens a scene whose lamps sit at
   different levels** (RC6): forced by Hue, where `recall.dimming` sets
   every lamp to one level (#41); the exact per-lamp dim would need a PUT
   after the recall, which ends the scene in Hue (V11) and is the ladder's
   last rung (2.4), off. If RM4 shows `dimming` scales instead, this
   departure goes.
7. **(Retired by A1.)** The first version restored a mixed Advanced Lighting
   scene for its Hue members only, for want of an API; the scene is now found
   and activated whole (2.7), and departures 9 and 10 carry what that costs.
8. **The fade times are not the lamps' own rates** (L10, L11, L15, L16,
   L23): the owner's "like at the movies" (OQ7) asks for 10 s up and 5 s
   away, the bridge does not know a device's Click Rate or the proxy's
   default rate, and a lamp with no device has neither. Not forced by Hue:
   a light-to-bridge message could carry the device's rate; not built
   (section 9).
9. **An Advanced Lighting scene is returned by a third-party driver's
   `ACTIVATE_SCENE`, found through an undocumented file name and read through
   undocumented requests** (DD11, DD26): Control4's own programming and
   Navigators send the same command, so the departure is the route (nothing in
   the SDK says a driver may, and the agent's lookup name and its `GET_SCENE_LIST`
   and `GET_SCENE` are only evidenced by other projects), the side effects on
   other brands' loads and on the programming bound to the scene's events, and
   the scene's own fade in place of Lights Come Up Over. Forced by the owner's
   A1 and A2 and by the missing API; fails soft to the Hue-state path.
10. **The ambient sensor is read through an undocumented connection class
    (`AMBIENT_LEVEL`) and command (`AMBIENT_LIGHT_LEVEL`)** (DD24): Control4
    documents no route, the one that works was measured on this house, and it
    has quirks (change-only reports, a zero first message, silence after a
    driver update) that the box answers (5.8b). Optional by A3 and dealer-bound,
    one device at a time: unbound, the driver behaves as without it.
11. **No put-back at a self-stop** (DD21): the lamps hold the TV's last frame
    while the Hue Light devices show the pre-sync state, as they do during the
    film (PB6b). Forced by A4 and by Hue, which ends a stream with no final
    state; Control4's guidance has no word on it. OQ14.

No row changes status.

## 5. Interfaces

Moved to the archive (history, not current): [5. Interfaces](archive/syncbox-restore-design-history.md#5-interfaces).

## 6. The build split

Moved to the archive (history, not current): [6. The build split](archive/syncbox-restore-design-history.md#6-the-build-split).

## 7. Hardware measurements

Moved to the archive (history, not current): [7. Hardware measurements](archive/syncbox-restore-design-history.md#7-hardware-measurements).

## 8. Open questions for the owner

Each has the default the build uses unless he answers otherwise. Everything
else in this contract is decided (1.3). The questions the owner's answers of
2026-12-05 settled (OQ1, OQ9, OQ10, OQ11 and OQ12) are gone (1.2); the numbers
of the others are kept, OQ14 to OQ16 came with the answers, and OQ17 to OQ23
come from the two reviews of them (1.4): each of those is a place where the
contract took a reading or an extension of the owner's text, said so, and asks.

| # | Question | Default |
|---|---|---|
| OQ2 | A word (a Control4 command; a Hue-side `on` flip or step on a lamp no dynamic scene animates; another scene becoming active) to any lamp of a returned room or zone in the last 10 s before the trigger, or while the lights wait (Room Off programming that turns the lights off, a keypad press, the Hue app or a Hue switch), cancels the room-wide return and the warm white; a change made earlier in the session, after a self-stop for one, is overridden. Right? It extends R8, which covers only the streamed lamp, and it means that a house whose Room Off programming turns the room's lights off never sees the scene come back: that programming is the dealer's way to keep a room dark | yes |
| OQ3 | Does the warm white apply after music too? A2 gives no exception and the contract follows it; an exception would put the sync's mode back on the wire (one additive field) | yes, it applies: no exception |
| OQ4 | A room or zone scene is recalled only when every lamp of it is a lamp of the sync's rooms; a whole-home scene never. A zone that also reaches other rooms is not recalled (the lamps of the sync get their own state). The same reach rule judges the Hue members of an Advanced Lighting scene, whose non-Hue members are not judged. Right? | yes |
| OQ5 | A time-based scene comes back at the slot that is current when the room goes off, with its own transition (minute-long), not the slot from before the film and not a 3 s fade | yes |
| OQ6 | A lamp that was off, whose room's own scene comes back in the same restore, goes back off (the room is lit by its scene) rather than warm white | yes |
| OQ7 | The fades: Lights Come Up Over 10 s, Lights Fade Away Over 5 s, Warm White Level 40 % (0 turns the warm white off). Tune after watching it once | 10, 5, 40 |
| OQ8 | Sources: a replacement that has another name is offered the old mode by where it is connected, and a stored mode whose device now looks like another (or like a twin of another) is held until a click; nothing is ever applied by itself. **The cost**: until the click, a replacement of a "Do not sync" source reads Automatic and can sync a source that bypasses the box (the dark watchdog, the re-seat, the cure's visible power-save). The alternative is OQ13 | yes, both; the cost accepted |
| OQ13 | SC12's alternative: while an offer waits for a gone "Do not sync" entry, hold the unset replacement out of sync until the click (a mode applied to a device by itself, visibly, with the old entry still there). Want it? | no |
| OQ14 | A sync that stops by itself changes nothing (A4): at the end of a film that runs to its credits the lamps hold the TV's last frame until the room goes off, someone clicks, or someone commands them, while Control4 shows the room as it was. Is that what is wanted? An alternative the build does not contain: a programming command `Put The Lights Back Now` that sends the same trigger as `user_disable` | accept: nothing at a self-stop, no command |
| OQ15 | **A2's "if none was active" now applies to every sync lamp** (DD22): a lamp that was on by hand or from an app, or in a scene that a nudge ended in Hue (RC5) or that the agent does not read active (RC115), goes off in a bright room and to warm white in a dim one after the film, not back to its exact state. That is the literal text of the binding answer, and the cost is that the pre-sync state (PB1; RD5's "the pre-sync state always wins") no longer wins for such a lamp. The other reading: only a lamp that was off gets A2's default, a lamp that was on returns to its exact state (`restore.EXACT_ON` = true, one constant). Which? | A2's literal reading: the default for every lamp no scene covers |
| OQ16 | The session's capture is persisted (bounded, validated, dropped by a hello that says the room is off, and an armed return resumed after a restart) so that a driver update during a film does not lose the return; it reverses #602's PB10 for this one record. Right? | yes |
| OQ17 | A Navigator click replaces a capture that nothing has streamed under (A2: capture "when the room powers on or when someone clicks to start sync on a Navigator"). After a Watch macro that powered the room on and recalled a Watch look, a person who then starts the sync from the Navigator therefore captures the Watch look, and that is what comes back at the room's off. Or should the first capture win, as it does for a programmed Start Sync? | the click replaces; a programmed start keeps the first |
| OQ18 | Programming's Start Sync, Stop Sync and Toggle Sync count like the Navigator's click (A4 names only the Navigator). Their protection against a Watch macro's Start Sync capturing the Watch look is a held capture and `LOOKBACK_S` (3 s) only, and a Stop Sync in an intermission macro triggers a whole-room return. Keep, or restrict the triggers to the Navigator (a programmed Start would then keep any held capture and a programmed Stop would do nothing)? | as built: they count |
| OQ19 | A `user_disable` (the Hue Sync button, or a programmed Stop) returns at once, with the room possibly still on: a person who only turned the sync off and keeps watching sees the lamps go to the scene from before the room powered on, not the Watch look. Right (A4: clicking to disable is a trigger), or return only at the room's off, the disable click leaving the lamps as the TV left them, with an optional `Put The Lights Back Now` command? | as built |
| OQ20 | A sync with no session (RC137: no bound box, an older box, a Hue app start with the room off, a room already on when no capture was held) keeps #602's put-back, light by light, at every stop, though A4 says a stop is no trigger: with no capture there is nothing to return to. Right? The alternative leaves those lamps in the TV's last frame, like a self-stop in a session. | yes, #602's put-back |
| OQ21 | Hue light sensors (a valid one in the lamp's room, the outdoor model) are built and tested but ship off (`daylight.USE_HUE_SENSORS`), so A3's two sources are the Control4 sensor and the sun. The house has none, and their 100 and 400 lux thresholds are unmeasured. On, they sit between the two. | off |
| OQ22 | A dropped capture (a hello that says the room went off unseen, the age cap, Forget Pairing) sends nothing and says so: the lamps stay as the TV left them. The alternative is a bare off to the lamps the capture says were off, which could never light a room. | nothing sent |
| OQ23 | An Advanced Lighting scene counts when it holds a sync lamp's own device, or a zone, room or Hue Scene device that holds it; a scene that only holds other lamps of the same Hue room, or only shares the Control4 room, counts for nothing. A2's "the room the sync lights belong to" can be read more widely. And when several relevant scenes are active, one is captured and the others' non-Hue members are not restored (RC113). | the narrow reading |

## 9. Out of scope

Each with its reason; none is needed by the build.

- **Full ALS** (`advanced_scene_support`: a `<capabilities>` change that is
  static on OS 3.x and, by one SDK page, dynamic from 4.2.1, the pages
  disagree, 2.7), **`RegisterDeviceEvent` on the agent as a source of truth**
  (a supplement the probe AP8 measures, not built), **REST, a token, the cloud
  and the controller's auth broker**, **comparing the lamps with each scene's
  targets** to catch a scene the agent reads inactive (the research's route 4;
  the owner decides after AP9; the agreement check of DD29 compares only the
  one scene the agent already named, never searches), **reading the agent's
  state from the project XML** (`GetProjectItems("AGENTS")`: its liveness is
  [assumed] and no writer builds it; 2.7 "Gating by the probes"), and
  **writing, creating or renaming an
  Advanced Lighting scene**: 2.7, DD11. (Identifying and activating the scene
  is no longer out of scope: A1, A2.)
- **Counting non-Hue loads as light in "bright", and hearing a person's word to
  a non-Hue member of an Advanced Lighting scene**, by listening to other
  drivers' Light State variable (`C4:RegisterVariableListener` on a light_v2
  proxy is documented [verified: `LV2/30_Light_v2_variables/_0-HEADER.md`,
  `API/36_variable/_10-RegisterVariableListener.md`]): a new listener
  subsystem. The first use is a gain nobody has shown; the second is real but
  rare, since a dealer's Room Off normally turns the Hue members off too, which
  the bridge hears (DD26, RC143), so the limit is written in the manual and
  Put each lamp back only is the escape. If the owner wants it, the follow-up is
  a listener on variable 1000 of the one captured scene's non-Hue members,
  registered while the capture is held and treated as a word for the scene's
  scope; AP10 reads those variables with `C4:GetDeviceVariable` to show whether
  they move.
- **An exclusion list or property for Advanced Lighting scenes** that must never
  be activated by name (a setting nobody will set, L74, L76): the all-off rule of
  DD29 covers the known case, a Goodnight scene.
- **Telling a light device the fade** (a `{ target, duration }` message so the
  device runs its own ramp, sends CHANGING and lets a tap stop it): not built;
  departure 4.
- **The lamp's own Default On Brightness and Colour for the warm white**: they
  live in the light device; it needs a light-to-bridge message.
- **Carrying a late target's `RATE` into the put-back** (a Goodnight ramp that
  takes 30 s fades the strip in 5 s while the rest takes 30): PB11 keeps "a
  ramp's time is not carried".
- **An offered click for a whole-home scene or a multi-room zone.** There is no
  surface for it at the end of a sync; RC9 and DD5 refuse them.
- **Persisting the scene facts, words, ring and trail across a driver reload**
  (PB10 stands for them; the session's capture alone is persisted, DD12).
- **Hue's own `geolocation` resource and Director's geolocation service** for
  sunset: the first is local but gives a sunset and no sunrise, so it cannot
  give "sunrise plus 30 minutes" (DD13, RM12); the second is a web service
  (RD5).
- **A per-area switch** for the override and the warm white, a **`Room Light`
  property** that forces the verdict, and the **sync's mode on the wire**:
  settled or made unnecessary by A2 to A4 (OQ3 would bring the mode back).
- **A programming command `Put The Lights Back Now`** that sends a
  `user_disable`: OQ14.
- **A fifth capture trigger at a source change while the room is on**: A4 names
  four, a capture there could take the film's frozen frame (RC91, RC92), and a
  person who wants a fresh capture clicks the Navigator (DD23). The syncs that
  run with no capture keep #602's put-back (RC137, OQ20).
- **More than one ambient sensor per box**: a connection takes one source
  (DD24); averaging several wall devices is not built.
- **The sync box reading any other sensor** (a Hue sensor, a variable) or
  polling the wall device: the ambient route is the one bound connection of
  5.8b.
- **A dealer property for the Hue lux thresholds**: one house; they are
  constants until RM9 (the Control4 threshold is a property, DD24).
- **The deleted-room offer in Status** (SC26), a hint text for a cable moved
  without Composer (SC21), seeding `av.bound` from `upstream()` after a restart
  (the code assumes Director sends `BINDING_CHANGE_ACTION` again), and
  `GetDeviceData` hints for a driver with no hint (SC9).
- **Several bridges**, and any change to the Hue Light, Hue Scene and Hue
  Motion drivers: none is needed.

## Sources

Repository documents: [`syncbox-awake-design.md`](syncbox-awake-design.md)
(10, 11.5, 12, 15, 16, 18), [`tap-stop-design.md`](tap-stop-design.md) (236,
241), [`edge-cases-ux.md`](edge-cases-ux.md) (55),
[`edge-cases-automations.md`](edge-cases-automations.md) (142),
[`scene-rooms-research.md`](scene-rooms-research.md) (E11),
[`hdmi-sync-stage1-design.md`](hdmi-sync-stage1-design.md) (361),
[`composer-checklist.md`](composer-checklist.md) (steps 166 and 168),
[`syncbox-resync-design.md`](syncbox-resync-design.md) (Q10), [`syncbox-levels-design.md`](syncbox-levels-design.md),
[`c4-lighting-guidelines.md`](c4-lighting-guidelines.md),
[`scene-tracking-design.md`](scene-tracking-design.md),
[`smart-scenes-research.md`](smart-scenes-research.md) (7: V1 to V14),
[`smart-scenes-design.md`](smart-scenes-design.md),
[`scenes-design.md`](scenes-design.md), [`design.md`](design.md) (1053-1091),
[`edge-cases-hue.md`](edge-cases-hue.md),
[`edge-cases-control4.md`](edge-cases-control4.md),
[`edge-cases-syncbox.md`](edge-cases-syncbox.md),
[`syncbox-wirings-research.md`](syncbox-wirings-research.md) (W21),
[`motion-hue-research.md`](motion-hue-research.md),
[`hdmi-sync-contracts.md`](hdmi-sync-contracts.md) (C5),
[`hdmi-sync-design.md`](hdmi-sync-design.md),
[`turn-on-design.md`](turn-on-design.md),
[`driver-locals-design.md`](driver-locals-design.md),
[`entertainment-areas-research.md`](entertainment-areas-research.md),
[`advanced-lighting-agent-research.md`](advanced-lighting-agent-research.md)
(the agent, its sources S1 to S21, the probes AP1 to AP10),
[`syncbox-probes.md`](syncbox-probes.md) (2.1, the `Run Lua` command),
[`dev-loop.md`](dev-loop.md), [`composer-remote.md`](composer-remote.md),
[`status.md`](status.md). From the owner's other project, Modern Forms
(read, in `~/projects/c4-modernforms-driver`): `src/modernforms_fan/fan/sun.lua`
and `tests/spec/sun_spec.lua`, `docs/ambient-pause-design.md`,
`docs/keypad-led-dimming-sdk-research.md`, `docs/room-dark-pause-design.md`.
The ambient-sensor and sunrise survey and the box-trigger survey of
2026-12-05 are archived in GitHub Discussions.

Code read: `src/hue_bridge/bridge/entertainment.lua`, `scenes.lua`,
`hue_model.lua`, `motion.lua`, `motion_model.lua`, `groups.lua`,
`zone_lights.lua`, `syncboxes.lua`, `src/hue_bridge/driver.lua` and
`driver.xml`, `src/hue_light/driver.xml`, `src/hue_scene/driver.xml`,
`src/hue_syncbox/syncbox/sources.lua`, `follow.lua`, `av.lua`, `room.lua`,
`offers.lua`, `store.lua`, `link.lua`, `programming.lua`, `guard.lua`,
`levels.lua`, `src/hue_syncbox/driver.lua` and `driver.xml`,
`src/hue_bridge/bridge/devtools.lua`, `src/common/dispatch.lua`;
specs and fixtures `tests/spec/entertainment_spec.lua`, `scenes_spec.lua`,
`syncbox_sources_spec.lua`, `tests/fixtures/hue_resources.lua`,
`hue_motion.lua`, `ledger.lua`, `tests/helpers/fake_c4.lua`,
`tests/e2e/syncbox_e2e.lua`.

SDK reference (`~/c4-tools/reference/`, read, never copied):
`docs-driverworks-proxyprotocol-lightv2/source/includes/45_Light_V2_advanced_lighting_scene/`
(`_1.2-ADVANCEDSCENESUPPORT.md`, `_1.3-REDUCEDALSSUPPORT.md`,
`_2-Variables.md`, `_3-Events.md`, `_3.1-SCENEACTIVATED.md`,
`_3.5-SCENEINVOKED.md`, `_4-AsyncCommands.md`, `_4.1` to `_4.5`
(`_4.3-ACTIVATESCENE.md`, `_4.4-DEACTIVATESCENE.md`)),
`.../5_light_v2_capabilities/22-REDUCEDALSSUPPORT.md`, `_1.2-ADVANCEDSCENESUPPORT.md`,
`21-ADVANCEDSCENESUPPORT.md`, `_34-ADVANCEDSCENESUPPOPRT.md`,
`.../3_whats_new/_6-WhatsNewin421.md`,
`.../10_light_v2_commands/_1.5-SETBRIGHTNESSTARGET.md`, `_9.6-SET_COLOR_TARGET.md`,
`.../30_Light_v2_variables/_0-HEADER.md`;
`docs-driverworks-fundamentals/source/includes/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`,
`.../28_api_specific_info/_1-GEOLOCATION.md`, `_3-DRIVERINIANDDESTRUCT.md`,
`.../14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`;
`docs-driverworks-api/source/includes/24_properties/_2-GetProjectProperty.md`,
`.../8.5_geolocation/_0-Header.md`,
`.../28_scheduler_agent_add_event/_9-AddDailySunsetOffsetEntry.md`,
`.../7_event/_4-FireEventByID.md`, `_4.1-OnDeviceEvent.md`,
`_5-RegisterDeviceEvent.md`, `_1-RegisteringforSystemEvents.md` (OnPIP,
OnItemAdded, OnItemRemoved, OnItemNameChanged, OnLatitudeChanged and
OnLongitudeChanged), `_5.5-RegisterSystemEvent.md`,
`.../22_miscellaneous/_9-GetDevices.md`, `_8-GetDeviceData.md`,
`_17-GetProjectItems.md`, `_25.1-OnDriverLateInit.md`,
`_25.2-SafeUsageTable.md`, `_36-SendUIRequest.md`, `_23-OnBindingChanged.md`,
`.../25_proxy/_4-GetDevicesByC4iName.md`, `.../7_event/_5.2-RegisterEvents.md`,
`.../9_helper/_1-bind.md`, `_19-unbind.md`, `.../34_timer/_2-GetTime.md`,
`.../27_scheduler_agent/_1-Overview.md`,
`.../32_serial_network_device/_4-GetBoundProviderDevice.md`,
`.../34_timer/_1-SetTimer.md`,
`.../36_variable/_1-AddVariable.md`, `_7-SetVariable.md`,
`_10-RegisterVariableListener.md`, `_12-ListofRoomVariables.md` (room
variable 1000; its id kind is not stated);
`docs-driverworks-fundamentals/source/includes/12.5_Events/_5-HISTORYEVENTNOTIFY.md`;
`docs-driverworks-proxyprotocol/source/includes/107_ui_button_proxy_commands/_1-SELECT.md`.
Snap One's helper library (`~/c4-tools/drivers-common-public/global/lib.lua`
1565-1599 and `msp.lua` 1417) was read for how it finds an agent and asks the
Scheduler agent for the sun, never copied.

