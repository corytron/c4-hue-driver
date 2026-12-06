# 2.0 sync box restore: the scene before the sync, the room's light and the lifecycle of the sources

The coordinator's contract for #613 (after a sync ends, the bridge driver
puts back more than the lamp's own state) and #609 (the sync box driver's
per-source choices, and what happens to them when a source is deleted,
re-added, replaced, renamed, moved or restored from a backup). Written on
2026-12-05 against `main` at 9b499db (v2.0-beta.8, build 760, which the house
runs), on branch `design/syncbox-restore-613`. Status: **contract,
2026-12-05, amended the same day after three reviews** (completeness,
accuracy of the API and Hue claims, implementability against the code); the
amendments are in the text, not appended; no code yet. The PR for the build
says "Closes #613" and "Closes #609". Every builder works against this text;
a change goes through the coordinator.

It builds on #602's put-back ([`syncbox-awake-design.md`](syncbox-awake-design.md)
section 10, PB1 to PB14, and section 12), which it does not contradict: the
pre-sync state still always wins, nothing done to the synced lamps during
the sync is queued or applied, the capture is one per held period and never
replaced, and the late window of R8 still holds. It replaces PB14's and
N2's "a scene that ran before the film comes back as its colours, not
moving" with the scene itself, and the "scene-aware restore is #613, not
this" notes of #602 and of the checklist's D21. It follows #603
([`syncbox-levels-design.md`](syncbox-levels-design.md)) and leaves it
untouched.

**Markers.** [code: file:line] is `main` at 9b499db. [verified: doc] cites a
file under `~/c4-tools/reference/` (`LV2` =
`docs-driverworks-proxyprotocol-lightv2/source/includes/`, `API` =
`docs-driverworks-api/source/includes/`, `FUND` =
`docs-driverworks-fundamentals/source/includes/`, `BP` =
`FUND/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`) or a repository
document, a spec or a fixture. [house: ...] is a hardware finding recorded in
the repository or in an issue. [community: ...] is a public model or
integration (aiohue, openHAB), read, not measured. [assumed] is not measured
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
- [2. #613: the restore at the end of a sync](#2-613-the-restore-at-the-end-of-a-sync)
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

After a sync, #602 sends every lamp that streamed its capture, its state
from before the sync, in one PUT that fades over `PUT_BACK_FADE_MS` (3000
ms): on, brightness, colour, a gradient's points and an effect, with a late
command (R8) merged over it [code: `src/hue_bridge/bridge/entertainment.lua`
`put_lamps_back` 1503, `put_back_body` 1389, `state_body` 1304]. It has no
scene knowledge: the one scene it knows is a Hue Scene the person recalled in
the last 10 s of the sync, which is recalled again after the stream (PB11,
`recall_again` 1458). A scene that ran before the film comes back as the
lamp's colours at the capture, still: a dynamic scene stops moving, a
time-based scene stops running, and the room's other lamps, which never
streamed, keep whatever anyone did to them during the film (AC59, PB14).

Three things the code cannot do today, which the research found:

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
   purpose or computes the sun. The only sunset code the project ever had
   (`periods.lua`, #568) went with #603.

The sync box driver keeps one store keyed by a Control4 device id, the
Source Sync Modes (`syncbox_source_modes`, `src/hue_syncbox/syncbox/sources.lua`
90), and #609's first data point shows the Source Sync Modes row after the
game console's driver was replaced on 2026-12-04: "Game Console: Game
(guessed from its driver)". Section 3 reads that observation.

### 1.2 The decisions (owner)

Quoted or paraphrased from #613 and #609 and the brief that opened this work.

| # | Decision | Date |
|---|---|---|
| RD1 | When a room's or zone's scene is recalled at the end, the lamps someone changed during the film are overridden "in deference to the original state". Changes to the synced lamps themselves during the sync are not queued either (#606 AQ4 reversed). The end of a sync fades: up to the original state "like at the movies", or away to off in a bright room. | 2026-12-05 (#613) |
| RD2 | #613 goes ahead now and takes #609 (source lifecycle) with it, on one branch and in one contract, this one. #608 is dropped. | 2026-12-05 (#613, #609) |
| RD3 | If the scene that was on before the sync is a Control4 Advanced Lighting scene that mixes Hue lamps with Control4's own loads (dimmers, switches, other drivers' lights), the restore must account for it and handle it. | 2026-12-05 (#613, added) |
| RD4 | The restore is: (1) a Hue scene on that lamp alone was active before the sync: recall it again at its level; (2) a scene on a room or zone that includes the lamp was active: recall the room's or zone's scene for the whole room or zone at its level, overriding what anyone did to the other lamps during the film; (3) the lamp was off before the sync: off again when the room is bright, a warm white at a moderate level when it is dim or dark; (4) the Advanced Lighting scene of RD3. | 2026-12-05 (brief) |
| RD5 | The pre-sync state always wins. Control4 is the orchestrator. No internet reliance: "bright" is a Hue motion sensor's `light_level` through CLIP v2, or the sun from the project's location as the fallback, never a weather service. Minimise polling; prefer the event stream. Follow Control4's lighting guidelines; a departure only where Hue cannot do what Control4 expects, written down with its reason. | standing |
| RD6 | Before anything acts on its own over the life of the system, decide per lifecycle case what is automatic, what is only offered and what is forbidden without a click; automation that makes a later manual fix harder is wrong. | `CLAUDE.md`, standing |

### 1.3 What this contract decides where the research disagreed

Four research notes fed this contract (the Hue side, the Control4 side, the
code survey and the source lifecycle). Where they differed, or an owner rule
left a choice open, the choice is made here and carries its reason. The
owner's questions are in section 8; every row below not repeated there is
decided.

| # | Question | Decided | Why |
|---|---|---|---|
| DD1 | When is "bright" read: at the capture, or at the end? | **The sun at the end; for a sensor, the evidence of bright comes from the capture and the end reading can only veto.** Once per room per restore. | A film that crosses sunset must not be judged by a capture-time sun, so the sun is read at the end. A sensor's end reading is raised by the screen and the streaming strips (a reading above 100 lux at the last frame can be the sync's own light, [assumed], RM9), so "bright" rests on what the sensor read before the stream, and a low reading at the end (the room is dark now) still wins (2.6). |
| DD2 | Is an indoor sensor a bright-only signal, or authoritative? | **A valid sensor in the lamp's room decides, with a threshold above what a screen and its lamps produce. The outdoor sensor, known by its model (SML002, SML004 [verified: `docs/motion-hue-research.md` 85]), decides the same way at its own threshold. A sensor in no room that is not an outdoor model is ignored. The sun decides when no usable sensor exists or the capture took no sensor reading.** | Spill from a screen only adds light, so a low reading is trustworthy and the sun must not overrule a measurement of a shaded room; a high one proves bright only when taken before the stream (DD1). An unplaced indoor sensor is not an outdoor sensor, and a threshold chosen for sunset would mislabel it (RC57, RC86). The house has no light sensor, so there the sun is the live path (RM9, section 7). |
| DD3 | Recall the room-wide scene when a person spoke at the end? | **No: a word to any lamp of the scene's scope, Control4's or Hue's, between `since` (the stop less 10 s) and the moment the restore sends, cancels the recall of that scope** and the warm-white rule for the sync's scope. A Hue-side word is defined narrowly (2.5: an `on` flip, a step in brightness or colour on a lamp no dynamic or time-based scene is animating, another scene becoming active), never the animation of a dynamic scene and never our own echo. One anchor serves both kinds: Hue-side words are buffered while any area is active, kept or waiting, so a Hue dimmer's Goodnight 6 s before the stop counts as Control4's does. | R8 already makes a command given as the sync ends the person's word for the streamed lamp; a Goodnight's off reaches the room's other lamps at once and a whole-room recall 3 s later would light a room the person just turned off (the research's EN4, K16: working-note labels; the primary text is R8 and AC60). The restore only fills silence. A dynamic scene animates its lamps all the time (`docs/edge-cases-hue.md` 93 [community]), so animation cannot be a word or RC7 could never recall. OQ2. |
| DD4 | Which overlapping active scenes are recalled? | **Per lamp one winner; the distinct winners are recalled, oldest activation first.** A schedule beats the slot scene it plays. | A second recall ends the first for shared lamps (V10, V11); recalling every active scene would stack fades. Overlapping active ordinary scenes were never measured (RM7). |
| DD5 | A room or zone scene that reaches beyond the sync's rooms, or the whole home? | **Recalled only when every lamp of its group is a lamp of the area or of the Hue room of one of the area's lamps; a whole-home scene is never recalled.** Such lamps get their own put-back. | L58 (its #469 O4 note, `scene-tracking-design.md` O4): a scene belongs to its mapped room; a whole-house or multi-room override reaches rooms nobody was in. (L59 is the Scenes-view row and says nothing of rooms.) OQ4. |
| DD6 | The room was dimmed after the scene was recalled, and Hue still says the scene is active. | **One rule by level** (2.4): the scene's own mean level against the mean of the lamps' views over the scene's targets at the capture. Within 5 points, recall as designed; further apart, recall at the lamps' level (`recall.dimming`), which flattens a scene whose lamps sat at different levels. | Hue keeps a scene active through a group dim (V11), so "active" does not mean "at the scene's look". `recall.dimming` sets every lamp to one level (#41) and whether it flattens or scales was never measured (RM4). A per-lamp PUT after the recall would keep the exact dim but ends the scene in Hue (V11), so it is a rung of the fallback ladder (2.4), off by default. |
| DD7 | A time-based scene was active. | **Activate it again** (the schedule, the slot that is current when the film ends, its own transition), never the slot scene. | Recalling a slot scene stops the schedule (V11). The schedule is what the person had running; time went by. The 3 s fade is not available: `duration` on an activate was accepted, with unknown effect (V6, RM6). OQ5. |
| DD8 | Fade lengths. | **By end state**, two dealer properties on the bridge: Lights Come Up Over (default 10 s) for a put-back that ends on, Lights Fade Away Over (default 5 s) for one that ends off. `PUT_BACK_FADE_MS` (3000) is the module's fallback when the driver passes none. | "Like at the movies" is slower than a tap's 3 s; a fade is one `dynamics.duration` per PUT (D9). The owner tunes them after seeing it once. The times differ from the lamps' own Click Rate and bypass the proxy's default rate: departure 8. OQ7. |
| DD9 | Does an off lamp turn on warm white after every sync? | **After video, game and a stream whose mode is unknown; not after music; not at all when Warm White Level is 0.** A music sync's end gives the lamp back off. | The warm white is the owner's exception to "the pre-sync state wins", given for the movies. After music the pre-sync state wins unchanged. Needs the sync mode from the box (5.7). Level 0 is the dealer's off switch (2.8, OQ11). OQ3. |
| DD10 | A third value for After A Sync Ends. | **Put each lamp back only** (the #602 plan: the streamed lamps get their own state and PB11's late scene is recalled again, no room-wide recall, no warm white), additive LIST item, with the new fade properties. | The dealer's escape from a room-wide override; costs one list item. The two existing values keep their stored text, so the new item is named to differ from `Put the lights back` by more than a word. |
| DD11 | Does the bridge identify a Control4 Advanced Lighting scene? | **No.** A mixed scene is restored through its Hue members by state, which is what it set (2.7); the driver never activates an Advanced Lighting scene. A programming hook, the event Lights Put Back with two variables, is added. | Nothing documented identifies an active scene or hands a driver the agent's id (2.7 facts); the activate command's direction is itself ambiguous in the SDK; activating one would re-run loads that are already right and make a Hue driver act on other brands' loads. OQ1. |
| DD12 | Is anything persisted? | **No** (PB10 stands). Captures, scene facts and words are memory only. | A driver reload mid-sync falls back to first sight (RC18). Any persisted target would have to follow #609's rules (3.2, SL11). |
| DD13 | Where does sunset come from? | A **new bridge module `bridge/daylight.lua`**, the old `periods.lua`'s solar code rewritten, from `C4:GetProjectProperty("Latitude")` and `("Longitude")`, read at every verdict (no cache), plus sunrise and a margin. | The SDK has no sunrise or sunset getter: the Scheduler Agent's sunset entries are for Composer programming ("based on data provided by Director") and that they call no driver back is inferred, not documented [verified: `API/27_scheduler_agent/_1-Overview.md`, `API/28_scheduler_agent_add_event/_9-AddDailySunsetOffsetEntry.md`; inferred: `docs/hdmi-sync-contracts.md` 334-345]. The project location is what Director uses for sunrise and sunset [verified: `FUND/28_api_specific_info/_1-GEOLOCATION.md`]. Director's geolocation service is a web service that gives a country and is never used (RD5). Hue's own `geolocation` resource exists (the bridge's hourly update reached every stream [house: `docs/design.md` 1608]) and is local to the bridge, so it fits RD5, but its body has never been read here (RM12): it stays out of the build until RM12 shows a sunset field. |
| DD14 | Sources: hold or apply a stored mode on a double mismatch, or when twins make the match ambiguous? | **Hold it and offer one click** (3.2, SL3). | A silently wrong "Do not sync" or Game on an unrelated device costs more than one click. |
| DD15 | Offer a replacement by position when the name differs? | **Yes**, one click, never applied (3.2, SL5). | The house's own case, a new driver at the same place, is the common one. |
| DD16 | A sync that was only a blip (a Hue Sync app start the driver stops against an off plan (AD10, R3), a hot-plug, a cure). | **Under `MIN_SYNC_S` (90 s, the area's stop less the moment it went active) nothing but the per-lamp put-back runs: no scene recall (PB11's late scene aside), no warm white; an off lamp goes back off with the away fade.** | The room-wide override and the warm white are for a film someone watched; a sync of seconds lit nothing, and a lamp coming on warm white at 23:00 after one is a surprise. The cost is that a dynamic scene that ran before a blip comes back as its still colours, as in beta 8. A bound box's Resume Guard keep (`keeping`) is a different thing: it covers a pause, not an abort. OQ9. |
| DD17 | A Watch scene dims the room and the film starts within a second: which is "the scene before the sync"? | **The Watch look**, as #602 decided for the lamps (AC116): what the lamps were told in the seconds before the area went active is the pre-sync state, and a Hue scene recalled then is the scene before the sync (RC12, RC82). A later Evening is not restored by this feature. | It is the same rule the lamp capture already follows, so the scene and the lamps cannot disagree. Remembering the scene before the Watch recall needs a per-group memory with its own windows; it is described in OQ10 and not built. |
| DD18 | A driver reload mid-sync (first sight): is a scene fact taken? | **No.** A first-sight capture has the lamp's own state only, and no scene fact. | The lights resync before the scenes (`src/hue_bridge/driver.lua` 920-935), so the catalogue is not synced at that moment (RC14), and when it is it may name a scene recalled during the film. A wrong recall reaches the whole room. RC18, PB10. |

## 2. #613: the restore at the end of a sync

### 2.1 Terms

- **Held lamp, capture, late window, late command**: as #602's 10.2. The
  capture is `pre[rid]`; it gains two fields, `scene` (2.3) and `light`
  (2.6).
- **Scene fact** (`cap.scene`): what was known at the capture about the
  scene that was active over the lamp, or nil.
- **Scope** of a scene: the lamps of its group (a room's devices' lights, a
  zone's lights) [code: `scenes:group_lamps` 968, which needs its `memo`
  table]. The **sync's scope**: the area's lamps and the lamps of the Hue
  room of each of them. One rule everywhere (2.2 step 3, 2.5, 2.6) uses the
  sync's scope; a lamp with no scene fact has no scope of its own.
- **Covered lamp**: a lamp that streamed, whose scene fact still holds at
  the restore (the scene exists, its group still holds the lamp, and its
  target list, when known, names the lamp) and that the plan recalls a scene
  for.
- **Sync length**: the area's stop less the moment it went active
  (`started`, new in the entertainment module). Unknown (a driver reload, a
  first-sight capture) reads as long enough.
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
    dynamic scene, a slot transition, this module's own echo or Hue's late
    re-read of a fade.
  - The **anchor**: a word counts when it came at or after `since`, where
    `since` = the later of the stop less `LATE_COMMAND_S` and the moment the
    area went active, and before the restore sends. Control4 words are noted
    whenever they come; Hue-side words are buffered continuously while any
    area is active, kept or waiting (2.5), so the two kinds meet the same
    window. A word newer than the plan also cancels the deferred sends of 2.4.
- **Bright** (2.6): the verdict for a room.

### 2.2 The decision tree

Run once per area, in `run_restore`, after the wait of PB3b and only under
After A Sync Ends values that put the lights back. Inputs are read at that
moment, except each lamp's capture and scene fact, which were taken at the
start and are never recomputed (2.3).

```
for every lamp of the area that streamed and is not held by another area,
streaming now, or kept elsewhere (the checks of today's put_lamps_back):

 A. GATE. The sync lasted less than MIN_SYNC_S (2.1, DD16): only steps 0, 1
    and 4 apply, and an off capture goes back as a bare off with the away
    fade. No recall except PB11's, no warm white, no room-wide override.
 0. A change reached it after its stream (PB13), or a PUT for it is pending
    or in flight: it is NOT put back, as today. A change that reached it
    counts only when it is a Hue-side word (2.5): the animation of a dynamic
    or time-based scene running over the lamp is no change that reached it.
    Either is also a word for every scope that holds it (2.5).
 1. The latest late note for it (PB11) is a scene the person recalled as the
    sync ended: that scene is recalled again once, as today, with no fade
    (the person's own command). Late field notes merge over its capture, as
    today. This lamp takes no part in 2 to 4 below.
 2. Its scene fact holds, the scene is eligible and nothing said a word in
    its scope (2.4, 2.5): the lamp is COVERED. It gets no PUT of its own.
    One recall per distinct scene (2.4) puts the scene back for its whole
    scope, at the fade of 2.8. If that recall fails, the lamp gets its own
    put-back instead (the fallback); a recall that another command
    superseded is left alone.
 3. Not covered and the capture says the lamp was OFF (rule 3, 2.6):
      - a word in the sync's scope, or the room is bright, or a scene is
        recalled for the lamp's room in this same restore: off again, a bare
        off with the away fade (never a group off);
      - else, the room is dim or dark and the sync's mode is not music and
        Warm White Level is not 0 and After A Sync Ends is "Put the lights
        back": a warm white at the moderate level, with the come-up fade;
      - else off.
 4. Not covered and the capture says ON: its capture, with the late notes
    merged, the come-up fade (a gradient's points and an effect included, as
    PB3 and N2 say).
```

Every lamp the plan covers is listed, with its reason, in the log; every
decision that is not the plain case says so in Last Action (2.9). Whatever
the plan sends later than the plan itself (a chained recall, a fallback) is
checked again when it goes (2.4, "Deferred sends").

**Never touched.** A lamp that never streamed gets no PUT of its own (AC59,
PB3), and rule 3 never turns on a lamp that did not stream. It does get a
scene recalled over it when it lies in a recalled scope: that is RD1's
override, and the owner's own exception to D21's "nothing but the streamed
lamps" (section 4, departure 1).

### 2.3 What "the scene before the sync" is: the capture

**When.** At the same moment as the lamp's own capture, `keep_lamps(area)`
(`entertainment.lua` 1079) and `lamp_mode`'s capture (1119), once per held
period, memory only, never replaced while the lamp streams or a kept area
holds it, dropped with `pre[rid]`. **A driver reload mid-sync (first sight,
`cap.source == "first_sight"`) takes no scene fact** (DD18, RC18): the lights
resync before the scenes [code: `src/hue_bridge/driver.lua` 920-935;
`docs/scenes-design.md` 58], so the catalogue has not synced at that moment,
and later it may name a scene recalled during the film. Such a lamp has its
own state only (PB10); the capture also takes no `light` reading (2.6).

**How.** The entertainment module asks `ctx.scene_before(lamps, busy)` once
for the lamps that start a held period together (never for a first-sight
capture). The scenes module (`scenes:before_sync`, 5.4) answers a table `{
[lamp rid] = fact }` and a list of decisions for the log. `busy(rid)` is the
entertainment module's "something is on its way to this lamp" test (a
light-queue PUT pending or in flight, an answered PUT or a noted command less
than `PUT_SETTLE_S` old, `entertainment:on_its_way`'s sources, 918-942).

For each lamp:

1. Candidates are the scenes active in the catalogues, registered or not
   (`scenes:active_scenes` 1117): ordinary scenes with status `static` or
   `dynamic_palette`, and time-based scenes whose `state` is `active` while
   `smart_fresh`. Nothing is read when the scene catalogue has not synced
   (`scenes.synced`, RC14).
2. A candidate covers the lamp when its group holds the lamp
   (`group_lamps(group, memo).set`) and, when the candidate's target list is
   known, names the lamp (RC11). A target list cut at `SCENE_TARGETS_MAX` is
   unknown, not short (5.4). A scene whose group type is not `room` or `zone`
   (`bridge_home`, a service or private group, or a group that is not cached)
   is not a candidate that can be recalled: if any such scene is active over
   the lamp, the lamp has no fact (RC9, RC10).
3. A scene recalled less than `PUT_SETTLE_S` before the capture counts as
   active even if the catalogue has not heard it (`scenes` stamps every
   recall it sends, RC12); it wins over any scene of an overlapping group
   that was active before. A Watch scene that dims the room is that recall
   (DD17, RC82).
4. **If `busy(rid)` is true for any lamp of a candidate's scope, the
   candidate is dropped for this capture** (RC13): a per-lamp command on its
   way will end the scene in Hue within a second (one lamp changed,
   [verified: `docs/design.md` 1065-1068; `docs/smart-scenes-research.md` 7,
   V11]), the catalogue has not heard it, and the lamp's capture already
   carries that command (PB2 (b), AC116). The lamp then has no fact.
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
         level_now = <number | nil>,       -- the mean of the lamps' own views over the scene's targets, at capture
         level_design = <number | nil>,    -- the scene's own mean level (hue_model, 5.4)
         targets = { rid, ... } | nil,     -- the lamps the scene lists, or nil: unknown (none listed, or cut)
         seq = <number> }
```

`action` follows the status at capture, never a bare `active` (which would
start a dynamic scene the person recalled as static): `static`,
`dynamic_palette`, or `activate` for a time-based scene.

**`level_now`** is the mean of `brightness` over the fact scene's `targets`
whose lamp view is on at the capture, read from the lights module's per-lamp
models before the stream's effect (`self.ctx.lights.models`); nil when
`targets` is unknown or none of them is on (RC16). **The group's
`dimming.brightness` is not used**: Hue derives it for the whole group as
the average of the lights that are on [community: `docs/edge-cases-hue.md`
37], so it moves with a lit lamp the scene does not list (RC11), an
auto-grown lamp (RC25) or an unreachable one, with no dimming at all.
[assumed: with no dimming the lamps' views equal the scene's levels within
the rounding of Hue's brightness; RM5 reads one scene both ways.]

**What is not read from Control4.** The scene Control4's tile shows is not
used, only Hue's status (RC5): a scene that a hand change ended is not the
pre-sync state; the exact per-lamp capture holds the hand change.

**The Watch flow (DD17).** The commonest start of a film is a Control4 Watch
scene that dims the room, sometimes as a Hue Scene recall and sometimes as an
Advanced Lighting scene's per-lamp commands, a second or so before the area
goes active. #602 already decided what that means for the lamps: the
capture takes what was on its way (PB2 (b), AC116), so after the film the
lamp comes back to the Watch look, "the room as the scene left it, not as it
was before the scene". This contract keeps the two consistent: a Hue Scene
recalled in those seconds is the scene fact (RC12), and a per-lamp burst
drops the fact (RC13) and leaves the lamps' exact capture. The consequence
for a room that was in an Evening look before Watch is that the Evening look
does not come back by itself; the Control4 way to get it back is programming
on Lights Put Back (2.5, 2.9). OQ10 asks whether the owner wants more.

### 2.4 The recall: which scenes, how, at what level

**One recall per distinct scene** among the covered lamps of the area,
`kind` `scene` (a `PUT /scene/<rid>` with `recall`) or `smart` (a `PUT
/smart_scene/<rid>` with `recall.action = "activate"`). The plan orders the
recalls oldest `seq` first, wider group first when no order is known; recalls
whose scopes overlap run one after the other (the next starts when the
previous answers, whatever the answer, and only after the checks of "Deferred
sends"), the others at once. A lamp in two recalled scopes gets both, the
later one last (RC4).

**Eligibility at the restore.** A scene is recalled only if, at the restore:

- the sync lasted at least `MIN_SYNC_S` (DD16);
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
T0)` again before it goes and is cancelled for its scope by a newer word. The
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

**After the recall left.** A stream that returns after the recall was sent
(an unannounced stop: a source swap, a hot-plug; a bound box's `keeping`
covers the usual resyncs) takes its lamps again, and the room's other lamps
stay in the recalled scene for the rest of the film; the next capture reads
that scene through the scenes module's stamp (RC12, RC20). That is the
result the owner's rules give, not a fault: the recall was sent when the
stream was off (RC39).

### 2.5 A person's word at the end beats the automatic restore (DD3)

RD1 overrides what was done during the film. It does not override a person
who speaks as the film ends. The case this adds to R8: a Goodnight (Room Off
and the room's lights off) given within the last seconds reaches the room's
non-streaming lamps at once and stays, and a whole-room recall 3 s later
would light them again.

**The rule.** A word, as defined in 2.1, for any lamp of a scene's scope
cancels that scene's recall (its covered lamps take their own put-back, which
is itself subject to PB11 and PB13 as today). A word for any lamp of the
sync's scope also cancels the warm-white rule of 2.6 for the area's lamps,
and a lamp that was off goes back off. **One window for both kinds of word**:
from `since` (`LATE_COMMAND_S`, 10 s, before the stop, never earlier than the
moment the area went active, RC37) to the moment the restore sends, which
includes the wait of PB3b after the stop (3 s with a bound box, 12 s without).
The same constant covers all of it (AM17 measures whether 10 s is enough).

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
| a change that reached a held lamp after its stream (PB13), or a PUT pending for it | `cap.reached`, the light queue | its lamp |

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
  no `normal_at`, [code: 1161]).

**What does not count.** The echo of this module's own PUTs (`self.own[rid]`),
the recall's own echo on any lamp of its scope (the recall is internal, so
no word was recorded for it: `self.recalled_until`), and Hue's late re-read
of a fade [verified: `docs/tap-stop-design.md` 236, the bridge reads a lamp
about 10 s after a fade's planned end and emits a correcting value, 57.31
against 57.6]. All three share one window per lamp: from the send until its
answer plus `PUT_SETTLE_S`, plus, for a faded PUT or recall, the fade length
plus `HUE_REREAD_S` (10). `own` is stamped when the light queue sends the PUT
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
active, kept or has a restore waiting**, not only after a stop, so that the
anchor above holds for both kinds; with no area in any of those states
nothing is recorded.

**The late scene as a word.** A late Hue Scene recall by the person (PB11)
is also a word for the scope of the scene it recalls: the pre-sync scenes
over those lamps are cancelled, and the person's scene is recalled again as
PB11 says.

**Control4 programming that wants the room back.** Programming started by
Sync Stopped (event 2, fired at the area's stop, before the wait) sends its
commands within the wait: they are words, so the automatic recall yields to
them. Programming started by the new event Lights Put Back (2.9) runs when
the decision is complete, after every recall has answered and its follow-up
sends were issued, so it wins by order over what the restore sent. Either
gives a dealer the pattern "when the sync ends, activate Control4 scene X"
with no conflict. An Advanced Lighting scene started at that event re-drives
its Hue members mid-fade, and a per-lamp change ends the recalled Hue scene
in Hue (V11); the manual says so (2.7). With two boxes the event is
bridge-wide: the dealer's condition reads the variable that names the area
(2.9). The manual says it.

### 2.6 Rule 3: the lamp that was off, and "bright"

**Which lamps.** A lamp that streamed, whose capture says `on = false`, that
no recall covers. A lamp with no capture state (`on = nil`) gets nothing, as
PB4 says.

**Off or warm, in order.** Under "Put each lamp back only" every row is a
bare off (the #602 behaviour), whatever the room's light.

| # | Condition | The lamp gets |
|---|---|---|
| 1 | the sync lasted less than `MIN_SYNC_S` (DD16) | a bare off, the away fade |
| 2 | a word in the sync's scope (2.5) | a bare off, the away fade |
| 3 | the lamp's room, or a room whose lamps include it, has a scene recalled in this restore (the room comes back lit by its own scene, and the lamp was no part of it, RC45) | a bare off, the away fade |
| 4 | the verdict for the lamp's room is bright | a bare off, the away fade |
| 5 | the sync's mode is `music` (DD9), or Warm White Level is 0 | a bare off, the away fade |
| 6 | otherwise | **warm white**: on, brightness `Warm White Level` (default 40 %), `color_temperature.mirek` 370 (2700 K) clamped to the lamp's own mirek range, `dynamics.duration` = the come-up time |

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
room per restore. It combines the sensors' readings now with the reading the
capture took (`cap.light`, below).

1. **A sensor in the lamp's room.** The valid `light_level` readings of the
   sensors whose Hue room is the lamp's room (`motion:light_levels()`, 5.3):
   `enabled` not false, `valid` not false (the flag is a deprecated field
   that is still sent [verified: `docs/motion-hue-research.md` 140]; a
   missing flag counts as valid), the sensor's zigbee status connected, a lux
   within 0 to 100 000, and the bridge not away. If there are any, the
   highest is the room's reading, compared with `ROOM_BRIGHT_LUX` (100).
   Source: "light sensor".
2. **The outdoor sensor.** A sensor in no room whose model is an outdoor one:
   `model_id` SML002 (the fixture's porch sensor, `tests/fixtures/hue_motion.lua`)
   or SML004 [verified: `docs/motion-hue-research.md` 85, Philips' own table of
   the outdoor models]; `motion_model.lua` keeps `model_id` and `product_name`. Same, with `OUTDOOR_BRIGHT_LUX`
   (400), the lux of sunset itself [assumed]. Source: "outdoor sensor". An
   unplaced sensor of any other model is ignored (an indoor sensor left
   unplaced would be judged by a sunset threshold, RC86); a sensor in another
   room is not borrowed (RC56).
3. **The capture's reading.** When a lamp's capture is taken, before the
   stream's light exists, the entertainment module asks `ctx.bright(room)`
   for the lamp's Hue room and keeps the answer in `cap.light` when its
   source is a sensor (never for a first-sight capture, taken mid-stream).
   At the restore, for a sensor verdict: **the end reading can only veto**.
   - end reading dim: dim (the room is dark now, the screen only adds light);
   - end reading bright and `cap.light` bright: bright;
   - end reading bright and `cap.light` dim: dim (the rise is the sync's own
     light, [assumed], RM9);
   - end reading bright and no `cap.light`: the sun decides (the end reading
     alone cannot prove bright, since the sync's own lamps may have raised
     it).
4. **No usable sensor: the sun.** Bright when
   `sunrise + SUN_MARGIN_MIN <= now < sunset - SUN_MARGIN_MIN`
   (`SUN_MARGIN_MIN` = 60, the retired Evening period's "one hour before
   sunset", `docs/hdmi-sync-design.md` 253-258), computed from the project's
   latitude and longitude by the standard solar formulas and the
   controller's own clock. Source: "sun". The location is read at every
   verdict, so a dealer's change applies at once (the SDK's
   `OnLatitudeChanged` and `OnLongitudeChanged`, events 53 and 54, would
   serve a cache and none is kept, [verified: `API/7_event/_1-RegisteringforSystemEvents.md`]).
5. **No usable location** (unset, unparsable, or a longitude that puts solar
   noon more than `NOON_SLACK_MIN` = 240 minutes from the clock's noon, a
   wrong location or time zone): the stand-in, sunrise 07:00 and sunset
   19:00, with the same margins, logged once and said in Last Action as
   "clock". Polar day (the sun up all day) is bright, polar night is dark.

The location is private data: no coordinate, nor a sunrise or sunset time,
appears in a log line, in Last Action, in a property or in a document. The
text says only the source.

**Why sensor first, and why the end reading only vetoes.** The owner's order
is a sensor, then the sun. A screen's spill and the streaming strips only
raise a reading, so a low reading at the end is true; a high reading at the
end can be the sync's own light (100 lux against a TV's few lux at a shelf
is [assumed], and a sensor beside a strip at the last frame may read more),
so only a reading taken before the stream proves bright. The sensor
reports about every five minutes and sooner on a large change [community:
`docs/motion-hue-research.md` 417], so a reading can be five minutes old,
which only matters for a room that changed within five minutes. Hue's CLIP
v2 has no dark or daylight flag, so the thresholds are ours [assumed:
`docs/motion-hue-research.md` 150-152]. They are constants in `daylight.lua`,
tuned by build after RM9; they are not dealer properties (one house, no
settings that nobody will set).

**What the owner asked, and what the house can meet.** #613's rule 3 reads
"off again when it is bright outside; a warm white at a moderate level when
it is cloudy, raining or dark". Without a weather service (RD5) the verdict
can know "dark" from the sun and, with a Hue light sensor in the room,
"cloudy" as the room sees it; it cannot see rain or cloud from the sun's
position. **The house has no Hue light sensor** (the bridge has no motion
sensors; its one MotionAware area uses lamps [house: `docs/status.md`
205-206, 507-510]), so there the verdict is the sun's alone: an overcast,
dim living room at 14:00 reads bright and an off lamp goes back off, and a
windowless room reads bright all day by the sun. The sensor path is tested
against fixtures (`tests/fixtures/hue_motion.lua`, a `light_level` body at
raw 18027) and a tester's bridge. The ways to meet the owner's wording on
the house are a Hue light sensor in the room, or a dealer's setting that
forces the verdict; the second is OQ12 and is not built by default.

### 2.7 The Control4 Advanced Lighting scene that mixes Hue lamps and Control4 loads

The owner's RD3. A Control4 Advanced Lighting scene (ALS) can hold Hue Light
devices, a zone or room light, a Hue Scene device, and Control4's own
dimmers, switches and other drivers' lights, in one scene. This subsection
says what a driver can see, what the restore does about each part, and what
it never does.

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
  System Manager, L82). It is not planned either way. The `PUSH_SCENE` XML
  format is not in the local reference.
- The agent has no variables a driver could read [verified:
  `.../_2-Variables.md`]. It has events (Scene Activated, Deactivated, All
  Members 100 %, All Members 0 %, Scene Invoked, ids built from the scene
  id) provided for programming "or other drivers" [verified: `.../_3-Events.md`,
  `_3.1-SCENEACTIVATED.md`, `_3.5-SCENEINVOKED.md`]. A driver may register
  for another driver's event with `C4:RegisterDeviceEvent` and
  `OnDeviceEvent`, a documented API (from OS 2.9.0) that its own page says
  is meant for two drivers made in support of each other [verified:
  `API/7_event/_5-RegisterDeviceEvent.md`, `_4.1-OnDeviceEvent.md`]. The
  agent's device id and its scenes' ids are not given to a driver by any
  documented call: `C4:GetProjectItems("AGENTS")` is a documented filter,
  and what its XML holds for scenes is not documented [verified:
  `API/22_miscellaneous/_17-GetProjectItems.md`; the rest [assumed]]. ALS
  has never been exercised on the house (L63, #431 [code:
  `docs/c4-lighting-guidelines.md` 203]).
- `ACTIVATE_SCENE` and `DEACTIVATE_SCENE` take a scene id, and an
  activation runs every time, even when the scene is already active
  [verified: `.../_4-AsyncCommands.md`, `_4.3-ACTIVATESCENE.md`]. **That the
  agent accepts them from a driver is [assumed]**: `_4-AsyncCommands.md`
  describes them as the proxy's bound calls "for use by Navigators, Composer
  Programming and other services", `5_.../_1.2-ADVANCEDSCENESUPPORT.md` lists
  `ACTIVATE_SCENE` among the commands a full-ALS light driver must implement
  (the opposite direction, agent to driver), and `_4.4-DEACTIVATESCENE.md` is
  a copy of the toggle text ("always activates the scene referenced as the
  Toggle ID"). Whatever the direction, nothing documented tells a driver
  which device or which id to address.

**What Hue shows after an ALS scene ran.** Each Hue member lamp received its
own target, a per-lamp PUT, and Hue ends any scene covering a lamp when that
lamp changes [verified: `docs/design.md` 1065-1068; V11]. So in the usual
case Hue says "no active scene" for the room, and the lamps' own capture
holds exactly what the ALS scene set (PB2). The exceptions are the cases that
keep Hue's status active: a Hue Scene device inside the ALS scene (its
recall), and a zone or room light inside it (a group-level PUT leaves a
scene active, V11).

**The decisions (DD11, OQ1).**

1. **Identification: none.** The bridge does not detect an Advanced Lighting
   scene, and no `RegisterDeviceEvent` is added. The restore needs none: the
   Hue members of a mixed scene are restored by what Hue shows (the table
   below), and the non-Hue members were never touched by the sync.
2. **Only the Hue members are restored, by state.** A Hue driver does not
   activate an Advanced Lighting scene at the end of a sync, for four
   reasons: (a) a driver cannot learn the agent or the scene id by any
   documented call; (b) `ACTIVATE_SCENE` always runs, so it would re-ramp
   dimmers that are already right; (c) the dimmers were not taken over by the
   sync, and someone may have changed a kitchen dimmer during the film, which
   Control4 expects to stand; (d) it makes a Hue driver act on other brands'
   loads, against "Control4 is the orchestrator".
3. **Control4 programming does the rest**, with the pattern of 2.5 and the
   event Lights Put Back (2.9): "when the sync ends, activate Evening". The
   scene's commands reach the Hue members as words (inside the wait they
   cancel the automatic recall; after it they run after the restore).
4. **Whether a driver may activate one at all** is answered as: the command
   exists, its direction is ambiguous in the SDK (above) and the addressing is
   not documented; so it is not built, and the build does not depend on it. If the owner reopens it (OQ1), the first step is a
   read-only look, from the VM or the Windows session and not from a shipped
   feature (the rule against one-off tooling in drivers): does
   `C4:GetProjectItems("AGENTS")` list the agent and its scenes with ids, and
   does `RegisterDeviceEvent` receive Scene Activated [assumed, RM14].

**The cases, with their own numbers** (RC62 to RC76, in 2.10's table, and
repeated here by the situation they answer):

| Situation at the capture | What Hue shows | The restore |
|---|---|---|
| The ALS scene's Hue members are Hue Light devices only | no active scene (each member lamp changed) | per-lamp capture, exact: rules 3 and 4 (RC62) |
| The scene includes one Hue Scene device and Control4 dimmers | that Hue scene active | rule 2 recalls it; the dimmers are untouched (RC63) |
| The scene includes a Hue Scene device and then per-lamp tweaks (order inside one activation is not defined) | tweaks after the recall: inactive; recall last: active | whichever Hue shows is what the lamps hold, so the restore matches the lamps either way (RC64) |
| The scene includes a zone or room light (a group-level absolute PUT) | the Hue scene, if any, still active (V11) | the level rule of 2.4 decides: recall as designed, at the dimmed level, or lamps exact (RC65) |
| The ALS scene's commands are still on their way at the start | Hue has not heard yet | `busy` drops the scene fact; the capture carries the commands (RC66) |
| An ALS scene is activated during the film | for streamed lamps Hue shows only the view | the pre-sync state returns over the Hue members, the non-Hue members keep the scene: the room ends half in it, as PB14 already says and RD1 allows (RC67) |
| **The Watch scene itself is an ALS scene** (Hue lamps and dimmers, activated a second before the film starts; the commonest mixed case) | the lamps' per-lamp targets, Hue says no active scene | the Hue lamps return to the Watch look at their capture (DD17, AC116); the dimmers were never taken over by the sync and stay at the Watch look. Nothing in this feature restores an Evening that preceded Watch, and the room does not end half in the Evening look: it ends in the Watch look, Hue lamps and dimmers alike. The pattern for more is programming on Lights Put Back (RC67, RC82, OQ10) |
| An ALS scene is activated in the last 10 s, or after the stop | | a word: the automatic recall yields; the scene's Hue members take it through PB11 or arrive as ordinary commands (RC68) |
| An ALS scene is deactivated during the film (a Goodnight more than 10 s early) | | RD1: the lights return at the end; the manual says so and gives the pattern (RC69) |
| A non-Hue dimmer lights the room | | it changes what a sensor reads, which is what "bright" means (RC70); non-Hue loads are not counted otherwise: reading other drivers' light state (`C4:RegisterVariableListener` on a light_v2 proxy) is documented and out of scope here (section 9) |
| A Hue Scene device whose Recall As is dynamic is in the ALS scene | `dynamic_palette` | recalled `dynamic_palette` (RC71) |

**Keypad LEDs, tiles and scene tracking afterwards.** While the film runs,
the Hue Light devices keep the pre-sync state (PB6b, D21), so an ALS scene
that was active before the film stays "active" for its Hue members through
it. After an exact put-back or a recall to the same state nothing changes at
the devices and no event fires. A Hue member that was changed during the film
(a non-streamed lamp, or the streamed lamp's refused command, which changes
nothing) returns at the override, the device's state changes back and ALS
tracking follows it [assumed: tracking re-evaluates from the lamps' reported
levels; its colour tolerance is `color_trace_tolerance`, L37, Partial, so a
rounded xy may keep a scene inactive, as with any ALS activation of Hue
colour today]. Advanced Lighting scene tracking of Hue lights through a third-party driver
was unreliable in 2019 [verified there: `docs/edge-cases-ux.md` 55, a
c4forums report], hence RM14's house check of one mixed scene before and after
a film.

### 2.8 Fades and dealer properties

**By end state, not by direction** (DD8). A put-back is one PUT with one
`dynamics.duration` for colour and brightness (D9); a time by distance as
L15 describes cannot be expressed, so the time is flat.

| Put-back ends | Time | Property | Default | Range |
|---|---|---|---|---|
| on: a recalled scene, a lamp's on capture, a warm white | Lights Come Up Over (s) | on the bridge | 10 | 1 to 60 |
| off: a bare off (rule 3 off, an off capture) | Lights Fade Away Over (s) | on the bridge | 5 | 1 to 60 |

and `Warm White Level (%)`, default 40, **0 to 100, where 0 means never**
(rule 3): the dealer's off switch for the warm white, for a house or a room
where a lamp coming on by itself is unwelcome (OQ11). They sit beside After A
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

**Install.** Three properties, one list item, one event and two variables
change the bridge's `driver.xml` and Lua but **not its `<capabilities>`**, so
no controller reboot is needed for a capability. That the new event, the two
variables and the new list item **appear after an Update Driver in place is
[assumed]**: the precedent for a property is `docs/scene-tracking-design.md`
387, itself tagged [assumed]; for events, `docs/hdmi-sync-stage1-design.md`
361 and this bridge's own events 1 and 2; for a variable, the sync box's
(`docs/composer-checklist.md` step 168, Q10 of `docs/syncbox-resync-design.md`),
also [assumed]. The SDK allows adding properties, events and variables and
warns only against removing or renumbering them [verified:
`FUND/14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`]. The
Composer checklist gets a step after the install (J, 6.4, RM16) that reads
the new rows, the event and the two variables, and says what to do if the
event or a variable is missing (select another device and come back once; if
still missing, the install needs the controller's reboot after all).

### 2.9 What the owner sees, in Composer and in programming

**Last Action** (the bridge's, wrapped on up to six rows of about 72
characters, L73, L88). Every text starts with the existing `Lights put back
after the sync: <area> (...)`; the parentheses hold pieces joined by `; `. It
is written once, when the decision is complete (2.4), so it can say what a
failed recall led to:

| Piece | Example |
|---|---|
| a scene | `scene Evening recalled for Living Room, 6 lamps, up over 10 s` |
| a scene at the lamps' level | `scene Evening recalled at 40 %: the room was dimmed` |
| a time-based scene | `scene Golden hours activated for Living Room` |
| lamps from before | `1 lamp, their state from before the sync` (existing) |
| a late command | `1 lamp, the command given as the sync ended` (existing) |
| off, bright | `1 lamp off: the room is bright (light sensor)` |
| off, because a scene came back | `1 lamp off: the room is back in its scene` |
| warm white | `1 lamp warm white 40 %: the room is dim (sun)` |
| a short sync | `3 lamps one by one: the sync was shorter than 90 s` |
| a word | `scene Evening not recalled: a command came as the sync ended` |
| another sync | `scene Evening not recalled: another sync holds a lamp of it` |
| reach | `scene Evening not recalled: it reaches beyond the sync's rooms` |
| the bridge | `scene Evening not recalled: the bridge did not answer; lamps put back` |
| a lamp | `1 lamp not put back: it was unreachable` |
| a deferred send skipped | `1 lamp not put back: a command came meanwhile` |

The source in the brackets is one of "light sensor", "outdoor sensor", "sun"
or "clock" (2.6) and never a coordinate or a time.

**New read-only property `Last Put-Back`** (one line, at most 75 characters,
L73): the last restore's decision for the area, because Last Action rolls
over with every import and rename: `Living Room TV: scene Evening back, 1
lamp warm white`. Empty until the first restore after a start. It is the
last restore of any area (one line); the two variables below say which.

**New programming event `Lights Put Back`, id 3** (`sort_order` 3; "When
NAME has finished putting the lights back after a sync"), fired by the
bridge with `C4:FireEventByID(3)` **once per area per restore decision, when
the decision is complete** (2.4: every recall answered or timed out, every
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
bridge-wide: with two sync boxes "when the sync ends, activate scene X" cannot
say which area ended from the event alone, so the dealer adds a condition on
`Lights Put Back Area`. Events 1 and 2 are unchanged: Sync Stopped still fires
at the area's stop, before the wait, and is the moment whose commands count
as words (2.5). Ids are fixed forever (L79). The new event and variables are
[assumed] to appear after Update Driver without a reboot (2.8).

**After A Sync Ends** gains a third item, **`Put each lamp back only`** (2.2,
DD10); the stored values, `Put the lights back` and `As Hue decides`, keep
their text and their meaning (a stored value that matched no item would fall
back to the default), so only the new item is worded to stand apart from
`Put the lights back` in a LIST. Its tooltip names all three: `Put the
lights back` (the scene, the lamps and the warm white), `Put each lamp back
only` (each lamp that synced gets its own state; no scene, no warm white),
`As Hue decides`.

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
settled by section 7.

**A. Which scene was on (the capture).**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC1 | One ordinary scene active over the lamp's room | fact with `action` from the status; recalled at the end | auto | status shapes [verified: `docs/design.md` 1055-1073]; which action reproduces a status [assumed] |
| RC2 | A scene of a zone that holds only this lamp (RD4 rule 1) | the same machinery; the recall touches only that lamp | auto | rooms hold devices, zones hold lights [verified: `docs/zone-light-design.md`; `groups.lua`] |
| RC3 | A scene of a room or zone that holds the lamp and others (rule 2) | recalled for the whole scope, overriding the other lamps | auto | RD1 |
| RC4 | Two scenes active over the lamp (room R and zone Z, or a schedule and its slot scene) | one winner per lamp (2.3); distinct winners recalled oldest first, overlapping ones in sequence; a schedule beats its slot scene | auto | V10, V11 for time-based scenes; ordinary overlap unmeasured: RM7 |
| RC5 | A scene recalled, then one lamp changed by hand before the film | Hue says inactive: no fact; the capture holds the hand change; Control4's tile may still read on (its on rule) and is left alone | auto | V11; `docs/scene-tracking-design.md` O2, D2 |
| RC6 | The scene is active but the room was dimmed since (a Control4 slider, a zone light, the Hue app) | the level row of 2.4: the lamps' mean level against the scene's, recalled at the lamps' level when they differ by more than 5 (an uneven scene is flattened, departure 6) | auto | V11: a group dim keeps a scene active; RM4, RM5 |
| RC7 | A dynamic scene was running | recalled `dynamic_palette` with the come-up fade, as far as Hue honours it; never `static`, never a per-lamp PUT | auto | a per-lamp PUT cannot restart dynamics (N2, AC122); whether the status stays `dynamic_palette` while the lamp streams is RM1; that a dynamic recall honours `duration` and `dimming` is [assumed], RM3 and RM4 |
| RC8 | A time-based scene was running | `activate` the schedule: the slot current at the end, its own transition, the schedule keeps running | auto | V4, V7, V10, V11; the end behaviour [assumed], RM6; OQ5 |
| RC9 | A whole-home (`bridge_home`) scene is active over the lamp | no recall of any scene for the lamp; per-lamp put-back; Last Action says why | forbidden | DD5; L58 (the #469 O4 note: a scene belongs to its mapped room) |
| RC10 | The scene's group is a service or private group, or not cached, or its scope is incomplete | no recall; per-lamp put-back; logged | forbidden | the refusal rests on `group_type` (`group_lamps` reports `complete = true, n = 0` for a service or private group and `complete = false` only for an uncached group or a room device missing from the cache) [code: `scenes.lua` 968-1010]; no tile is ended on a guess (D7) |
| RC11 | The scene lists targets and not this lamp (an API-made scene, or a lamp added since), or its list was cut at `SCENE_TARGETS_MAX` | a listed set that omits the lamp: the lamp is not covered by that scene, has its own put-back, and the scene is still recalled for the lamps it covers; **a cut list is unknown** (`targets_cut`, 5.4), so the lamp is treated as covered when its group holds it | auto | [assumed: an API-made scene can list some lamps only]; targets are kept from the decode (5.4) |
| RC12 | A scene recall is in flight when the sync starts (a Watch scene that is a Hue Scene recall) | the scenes module's own stamp makes that scene the active one: it is the scene before the sync (DD17, RC82) | auto | recall PUT answered in about 240 ms, status 9 to 15 ms after the PUT, lamps within 1 s [verified: `docs/design.md` 1088-1091]; the box's stream starts about 1 s after the area goes active |
| RC13 | A per-lamp command or an ALS burst is on its way to a lamp of the scene's scope at the capture | the scene fact is dropped for this capture; the lamp's capture carries the command (PB2 (b)); Hue will say inactive in a second | auto | the fault AC116 fixed for lamps, PB2 (b); RM8 |
| RC14 | The scene catalogue has not synced (a resync is pending, the bridge is away) | no fact; per-lamp put-back | auto | `scenes.synced` |
| RC15 | The time-based catalogue is not fresh (`smart_fresh` false) | time-based scenes are not candidates | auto | `scenes.lua` 1124 |
| RC16 | The scene's targets are unknown, or none of them is on at the capture | `level_now` nil: recall as designed | auto | 2.3 |
| RC17 | The active scene is itself an "all off" look | recalled; its look is the pre-sync state | auto | the scene's own word wins over rule 3 |
| RC18 | A driver reload mid-sync (first sight) | **no scene fact** (DD18) and no `light` reading: the lamp's own first-sight state is all there is; nothing persisted | auto | PB10, PB2 (c); the lights resync before the scenes (`driver.lua` 920-935) |
| RC19 | A lamp that already streams at its first report | the same as RC18 | auto | PB2 (c) |
| RC20 | A new sync within seconds of the last restore | the last restore's recall is in the scenes module's stamp (RC12) and its put-backs are on their way (AC118): no stale fact | auto | AC118 |
| RC21 | A different scene was recalled during the film (Control4 or the Hue app) | overridden: the scene from the capture returns over its scope; the film's scene was never the pre-sync state | auto | RD1; PB14 amended |

**B. During the film.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC22 | The pre-sync scene was deleted during the film | at the restore it is not in the catalogue: per-lamp put-back, logged; a recall that answers 404 falls back the same way | auto | deleting a room or zone deletes its scenes [assumed]; a deleted target deletes the smart scene (V14) |
| RC23 | The pre-sync scene was edited during the film | the recall plays the edited scene; the rid is the identity; the target list is updated by the stream item | auto | `last_actions_update.source` autogrow [community: aiohue] |
| RC24 | A lamp moved to another room or left the zone during the film | at the restore the scene's group must still hold the lamp and its targets must still name it; else that lamp has its own put-back and the scene is still recalled for the lamps that stayed | auto | room membership belongs to the device [community: `docs/edge-cases-hue.md` 2] |
| RC25 | Another lamp joined or left the scene's group | the recall plays on whatever the group holds; the new lamp gets the scene's look (autogrow); documented as "the scene", not "the exact lamp set" | auto | autogrow [community: aiohue, as RC23]; [assumed] on the house |
| RC26 | The event stream dropped during the film | the capture is in memory and never refreshed; a quick resync skips the scene catalogue [code: `driver.lua` 917-925], so "does the scene exist" may be stale: a 404 falls back | auto | `driver.lua` 917-925 |
| RC27 | The bridge or Director restarted during the film | RC18; a Director restart loses every capture (PB10) | auto | PB10 |
| RC28 | A lamp is unreachable at the restore (`online` false) | no PUT and no `after_puts` for it, logged, never retried later (a retry minutes later could undo someone's change); a recall is not skipped | auto | a PUT answers 200 and the bridge's view lags [verified: `docs/edge-cases-hue.md` 59, row "Bulb unreachable"] |
| RC29 | Another active or kept area holds, or a stream runs on, a lamp of the scene's scope | no recall of that scene; this area's lamps take their own put-back; Last Action says so | auto | PB8; AM26 (c) [assumed] |
| RC30 | A time-based slot boundary passed during the film | the end activate shows the new current slot | auto | V4, V7 (the schedule keeps running); [assumed] for the boundary itself |
| RC31 | Control4 Room Off programming turned the lights off more than 10 s before the end | overridden: the lights return (RD1); the manual says so and offers the Lights Put Back pattern; the dealer's escapes are Put each lamp back only and, for the warm white alone, Warm White Level 0; a per-area switch is OQ11 | auto | RD1; R8 and AM17's third run (the early off is dropped) |
| RC32 | A Hue automation (a sunset schedule) changed lamps during the film | overridden at the end like any change; one that starts inside the window is another scene becoming active, a word (RC35) | auto | the #598 evening; AC79 |

**C. The end.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC33 | Goodnight inside the late window: Room Off and the room's lights off | the off is a word for the room's lamps: no recall, no warm white; the streamed lamp's late note merges as PB11 says (the lamp fades out) | auto | R8, AC60 |
| RC34 | A Control4 word after the stop and before the restore (the programming started by Sync Stopped, a keypad press) | the same; the wait of PB3b is the window | auto | PB13 widened; AM17 measures 10 s |
| RC35 | A Hue-side word (2.5: an `on` flip, a step on a lamp no dynamic or time-based scene animates, another scene becoming active) to a lamp of the scope between `since` and the restore | no recall of the scopes holding it | auto | PB13 (b) widened to the scope; an automation's lighting as people leave means the room comes up anyway |
| RC36 | The person recalls a Hue Scene as the sync ends | PB11's recall again; the pre-sync scenes over that scene's lamps are cancelled; the same scene as the pre-sync one is recalled once | auto | PB11 |
| RC37 | The first seconds of a sync | words earlier than the moment the area went active are not counted; a sync shorter than `MIN_SYNC_S` takes no room-wide restore at all (RC77) | auto | the Watch scene's start commands must not cancel the restore |
| RC38 | A command arrives while the fade runs | it goes through (the lamp no longer streams); Hue takes the newer PUT from where the fade is | auto | AC121 |
| RC39 | The stream returns before the restore | the restore is cancelled, the capture and scene fact kept. **After the recall was sent**, a stream that returns (an unannounced stop) takes its lamps again and the room's other lamps stay in the scene: the designed result, 2.4 | auto | PB2, AC118; 2.4 "After the recall left" |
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
| RC49 | The sync's mode was music | off, not warm white | auto | DD9; OQ3 |
| RC50 | A gradient strip that was off | flat warm white, no gradient points | auto | RM11 |
| RC51 | A lamp that never streamed | untouched by rule 3 and any PUT; it takes a recall only as a member of a recalled scope | auto | AC59, RD1 |
| RC52 | The lamp's level would be below `min_dim` | the level is raised to `min_dim` | auto | D5 |
| RC53 | After A Sync Ends is "Put each lamp back only" | no recall, no warm white; an off capture goes as a bare off, whatever the room's light; the new fades | auto | DD10 |

**E. The light verdict.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC54 | A valid sensor in the lamp's room | its highest valid lux decides both ways (100 lux) | auto | DD2 |
| RC55 | Two sensors in one room | the highest valid reading | auto | a covered sensor reads low; Hue's combination rule for `grouped_light_level` is not documented [community]; the module does not fetch it |
| RC56 | A sensor in another room | not borrowed | auto | [assumed: a reading from another room may not describe this one]; no room-sharing rule exists in Hue |
| RC57 | The outdoor sensor (a sensor in no room whose model is SML002 or SML004) and no indoor sensor in the lamp's room | its lux decides at 400 lux, as every sensor verdict does (the capture's reading, 2.6) | auto | fixture: the outdoor sensor, `tests/fixtures/hue_motion.lua`; models [verified: `docs/motion-hue-research.md` 85] |
| RC58 | The sensor is disabled, invalid, unreachable, or the bridge is away | ignored | auto | `motion.lua` 1023 |
| RC59 | No sensor, or a bright end reading with no capture reading | the sun, from the project's location, 60 minutes of margin each side | auto | DD13, 2.6 |
| RC60 | The location is unset, unparsable, or does not fit the clock | the clock stand-in, logged and said; never a guess from the time zone | auto | `NOON_SLACK_MIN`; the geolocation page warns that a dealer's location may be wrong [verified: `API/8.5_geolocation/_0-Header.md`] |
| RC61 | Polar day or night, a DST change, a controller clock off | day with no sunset is bright, no sunrise is dark; the controller's `os.time` and zone offset; a clock far off is the controller's | auto | RM10 reads the clock and the property's form |
| RC62 to RC76 | the mixed Control4 Advanced Lighting scene | 2.7's table and the list below, one number per situation | auto | 2.7 |

The ALS rows RC62 to RC76 are numbered as follows: RC62 Hue Light devices
only; RC63 a Hue Scene device and dimmers; RC64 recall then tweaks (order
undefined); RC65 a zone or room light member (group-level PUT); RC66 the
burst still on its way; RC67 activated during the film, or the Watch scene itself; RC68 activated in the
last 10 s or after the stop; RC69 deactivated during the film; RC70 a non-Hue
dimmer changes what a sensor reads; RC71 a dynamic Hue Scene device; RC72 a
mixed scene with a Hue lamp not imported into Control4 (PB9: put back like
any lamp); RC73 the Hue members changed by hand mid-film (ALS tracking
returns with the override); RC74 programming on Sync Stopped activates the
scene (words, RC34); RC75 programming on Lights Put Back activates the scene
(runs after, wins); RC76 two areas (PB8) and a mixed scene across them (RC29).


**F. Added by the 2026-12-05 reviews.**

| # | Case | Behaviour | Class | Evidence |
|---|---|---|---|---|
| RC77 | A sync shorter than `MIN_SYNC_S` (90 s): the driver stopped a sync an app started against an off plan, a hot-plug, a cure | the per-lamp put-back only; no recall except PB11's, no warm white, an off lamp goes back off | auto | DD16; AD10, R3 |
| RC78 | A dynamic or time-based scene animates the room's non-streamed lamps through the film and the wait | their light events are not words; the recall is not cancelled by them | auto | `docs/edge-cases-hue.md` 93 [community]; 2.5 |
| RC79 | A hand change on a lamp under a running dynamic scene | an `on` flip, or another scene becoming active, is a word; a bare brightness change is left to the level rule | auto | V11 (a group dim keeps the scene); 2.5 |
| RC80 | A Control4 command, or a Hue-side word, for a covered lamp arrives between the plan and the recall's answer, or between chained recalls | the deferred sends re-check: the lamp is skipped, the next chained recall for its scope is cancelled | auto | 2.4 "Deferred sends" |
| RC81 | Hue re-reads a lamp about 10 s after a fade's planned end and emits a correcting value | not a word: inside the own window (the fade plus 10 s), and below a step anyway | auto | `docs/tap-stop-design.md` 236 [verified] |
| RC82 | A Watch scene dims the room and the film starts within a second | the Watch look is the pre-sync state, for the lamps and for the scene fact (a recalled Hue scene wins, a per-lamp burst drops the fact); an Evening that preceded Watch is not restored by this feature | auto | DD17, AC116; OQ10 |
| RC83 | A lamp that was off in a room that is dim by day (overcast) or bright by the sun but windowless | the sun's verdict stands: off by day, whatever the room; no sensor, no better answer | auto | 2.6; OQ12 |
| RC84 | A Hue dimmer switch used as Goodnight 6 s before the stop turns the room off | a Hue-side `on` flip inside the window: a word, no recall, no warm white | auto | 2.5, DD3 |
| RC85 | A room sensor beside the TV reads high at the film's last frame | the end reading cannot prove bright; the capture's reading decides, and a low end reading still vetoes | auto | 2.6; RM9 |
| RC86 | A sensor in no room that is not an outdoor model | ignored | auto | `motion_model.lua` keeps `model_id` |
| RC87 | The capture took no sensor reading (first sight, no reading yet) and the end reading is bright | the sun decides | auto | 2.6 |
| RC88 | A scene with more than `SCENE_TARGETS_MAX` targets | its target list is unknown, not short: no lamp is called uncovered by it, no `level_now` is computed | auto | 5.4 |
| RC89 | A Hue-side word on a lamp of the area that is held but never streamed | a word like any non-held lamp's | auto | 2.5 |
| RC90 | The recall's `done` never arrives (a timeout) | the HTTP layer's timeout answers `failed`; the decision completes then | auto | `scenes.lua` `ctx.http` callback |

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
| SL13 | **#613 persists nothing** (DD12). A target #613 or a later feature stored (a scene rid, a room, a Control4 scene id) would follow SL1 to SL4: id and name, validated by name before use, never pruned, otherwise only offered |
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
Control4's dealer pages. Every brief for the builders of 6.1 (A, B, C, D, E
and the coordinator's driver work) names them and the checklist as required
reading. The restore is the lighting feature; the Source Sync Modes of #609
are not lighting (L58 puts a UI Button outside the Lighting menu), so
section 3 meets no row.

| Rows | Guideline (paraphrased) | How this feature meets it |
|---|---|---|
| L2, L4, L55 | a transition is reported with CHANGING, closed by CHANGED | **not met for the restore's fade**, the same departure #602's PB3 wrote: Hue reports where a light is, never where it is going (D3), so the device's state changes when Hue's echo comes, as CHANGED only; the device kept the pre-sync state through the film, so for a lamp put back exactly nothing changes and no event fires (PB6b) |
| L6, L9, L53, L68, L64 | outside changes reach the proxy; a light that is on never reads off; LEDs and tiles show the real state; events fire for every change | met after the restore (the devices match the lamps again, and every change that the restore makes reaches them as an echo); **not met, by the owner's decision, for what was asked during the film**, now over the scope of a recalled scene and not only the streamed lamps (departure 1); a Hue Scene device's tile and keypad follow the scenes module's bookkeeping (2.4, 2.9) |
| L7 | do not flood the proxy with intermediate levels | unchanged: a Hue Light device throttles its reports to one a second, the last exact; a recalled room settles lamp by lamp within a second or two |
| L10, L11, L15, L16, L23 | rates are declared and enforced; Control4's own feel is a tap's ramp; the proxy keeps a default rate | the fades are bridge properties in whole seconds, 1 to 60, one `dynamics.duration` per PUT, inside the 6 000 000 ms these drivers already declare; **not met as to the rate itself** (departure 8): the times are not the lamps' own Click Rate Up and Down (default 3 s, L16) and bypass the proxy's default rate (the bridge does not know a device's rate, a lamp with no device exists, and the default reads 0 until the proxy sends one) |
| L12 | `supports_brightness_stop`: a ramp can be stopped where it is (`SET_BRIGHTNESS_STOP`), for scene ramps, the Daylight Agent and the Brightness Stop link | unchanged: the devices declare and handle it for the ramps they run; the bridge's fade is not a device ramp |
| L44 | a tap while the light is ramping stops it at the level it has reached | **not met during a bridge-owned fade** (departure 4): the devices run no ramp, so a tap does not stop it; with a 10 s come-up this is visible, so the default of 10 s is the owner's to tune (OQ7) |
| L17, L20, L31, L32, L33, L35 | turn-on goes to the On preset and the Default On colour; a colour set while off does not turn the light on; warm dim | the warm white is an **owner's exception** (departure 2): a bridge-initiated turn-on, which Control4's own lighting never does except by programming or a schedule; it meets the spirit: 2700 K, the house's Default On colour, capability-aware (L27, L28), never below `min_dim`, never to a lamp that did not stream, cancelled by any word in the scope (2.5), never after a sync shorter than `MIN_SYNC_S`, and switched off by Warm White Level 0; the lamp's own Default On Brightness and Colour live in its light device, not in the bridge, so using them is a follow-up (section 9). Warm dim is for brightness commands (D12); the restore's colour is fixed |
| L27, L28 | capabilities per bulb; colour temperature in range | the warm body is built from `hue_model.caps` and clamped to the lamp's mirek range (2.6) |
| BP "Handling Consecutive Brightness and Color commands", D9 | brightness and colour sent together are combined | one PUT per lamp carries on, brightness, colour and the fade; a recall is one request per scene |
| BP "Setting Color while the Light is Off" | do not turn on only to set a colour | an off lamp that goes back off gets a bare off, no colour; the warm white is an explicit turn-on, departure 2 |
| BP "Brightness Target API" | a change is a target over a rate | the fade is the rate; the proxy is not told the target (departure 3) |
| L58, L59 | lighting lives in the Lighting menu; scenes belong in the Scenes view (L59 is Partial and unchanged); a scene belongs to its mapped room (the #469 O4 note under L58, `docs/scene-tracking-design.md` O4) | a scene is recalled only inside the sync's rooms and never the whole home (DD5, RC9) |
| L62, L63 | join Advanced Lighting scenes with `reduced_als_support`; check the held ramp | unchanged and Partial: ALS has never been exercised on the house; the mixed-scene claims of 2.7 are [assumed] until RM14 |
| L71, L79 | events are sorted, ids are fixed | the new event Lights Put Back has `sort_order` 3 and id 3, never reused; the two new variables are added in `OnDriverInit` and never renamed or re-typed; events 1 and 2 unchanged |
| L73, L74 | information rows read-only, status fits the column, editable properties have tooltips | `Last Put-Back` and the two variables are read-only, the row at most 75 characters; the three new properties carry tooltips (Warm White Level says 0 means never); Last Action texts are one decision per piece; the sync box's Status tail uses short forms (3.5) |
| L76 | actions are for setup | no action is added |
| L82, L84 | prefer dynamic capabilities; declare the minimum OS | no `<capabilities>` change, so no controller reboot for a capability; that the new event, variables and list item appear after Update Driver without a reboot is [assumed] (2.8, RM16); the minimum OS stays 3.3.0 (`FireEventByID` is from 2.8.0 [verified: `API/7_event/_4-FireEventByID.md`], `GetProjectProperty` from 3.0.0 [verified: `API/24_properties/_2-GetProjectProperty.md`], `AddVariable` from 1.6.0 [verified: `API/36_variable/_1-AddVariable.md`]) |
| L87, L88, L89 | a command must not look delivered while the bridge cannot be reached; status says what is wrong; a command is retried for a bounded time | a restore that cannot start its recall puts the lamps back through the light queue's retry (30 s, then the device is told what the bridge knows, #428 D8); Last Action says `scene ... not recalled: the bridge did not answer; lamps put back` |

**Departures**, written under D21 by the coordinator, as #602 wrote its own.
The first two are the owner's exceptions (as D20 and D21's first departure
are); the rest follow from what Hue or Control4 offers, or are this
contract's own choices, each with its reason:

1. **The override reaches the lamps that did not stream** (RD1): a lamp of a
   recalled room or zone that never streamed returns to the scene, whatever
   anyone did to it during the film. Control4's dimmer ends in its last
   command (L6, L9). Hue would allow keeping it. The owner's own exception.
2. **An off lamp comes on warm white** in a dim room after a video or game
   sync (RD4 rule 3): a driver-initiated turn-on (L17, L31). The owner's own
   exception; cancelled by any word, never after music or a sync under
   `MIN_SYNC_S`, and switched off by Warm White Level 0.
3. **No CHANGING for the fade** (L2, L4): forced by Hue (D3).
4. **No tap-stop during the fade** (L12's neighbour L44): the devices are
   not told a ramp. Not forced by Hue: the bridge could tell a device `{
   target, duration }` so it runs its own ramp bookkeeping; not built
   (section 9).
5. **A time-based scene returns at its own transition and at the slot
   current when the film ends** (RC8): forced by Hue, where an activate takes
   no usable duration (V6) and a slot scene cannot be recalled without
   ending the schedule (V11).
6. **A dim since the scene was recalled flattens a scene whose lamps sit at
   different levels** (RC6): forced by Hue, where `recall.dimming` sets
   every lamp to one level (#41); the exact per-lamp dim would need a PUT
   after the recall, which ends the scene in Hue (V11) and is the ladder's
   last rung (2.4), off. If RM4 shows `dimming` scales instead, this
   departure goes.
7. **A mixed Advanced Lighting scene is restored for its Hue members only**
   (DD11): not a guideline departure but a missing API (no documented
   discovery of the agent or the scene id) and a design choice; Control4
   programming restores the rest.
8. **The fade times are not the lamps' own rates** (L10, L11, L15, L16,
   L23): the owner's "like at the movies" (OQ7) asks for 10 s up and 5 s
   away, the bridge does not know a device's Click Rate or the proxy's
   default rate, and a lamp with no device has neither. Not forced by Hue:
   a light-to-bridge message could carry the device's rate; not built
   (section 9).

No row changes status.

## 5. Interfaces

Lua 5.1, tabs, `.luacheckrc`, busted, the fake C4 runtime
(`tests/helpers/fake_c4.lua`). Every new function is pcall-safe at its call
site in the driver, as `entertainment:protect` is. A builder changes only
the files 6.1 gives it; where an interface here and a builder's need
conflict, the builder stops and tells the coordinator.

### 5.0 Names and constants

| Name | Value | In | Meaning |
|---|---|---|---|
| `entertainment.WORD_KEEP_S` | 60 | entertainment | with no restore waiting, a word is forgotten after this many seconds (2.5) |
| `entertainment.HUE_REREAD_S` | 10 | entertainment | Hue's late re-read of a fade [verified: `docs/tap-stop-design.md` 236]; the own window of 2.5 is the answer plus `PUT_SETTLE_S` plus, for a fade, the fade plus this |
| `entertainment.UP_MS`, `AWAY_MS` | 10000, 5000 | entertainment | the defaults of the two fade properties; the driver passes them in `ctx.settings` when a property reads empty. Without a `ctx.settings` at all the module uses `PUT_BACK_FADE_MS` (3000) for both and builds no warm white |
| `entertainment.WARM_LEVEL` | 40 | entertainment | `Warm White Level (%)` default; 0 means never |
| `entertainment.PUT_BACK_FADE_MS` | 3000 | entertainment | unchanged; the fallback fade |
| `entertainment.LATE_COMMAND_S`, `LATE_KEEP`, `PUT_SETTLE_S`, `RESTORE_AFTER_S`, `RESTORE_UNBOUND_S`, `KEEP_CAP_S` | 10, 16, 3, 3, 12, 25 | entertainment | unchanged |
| `entertainment.LAMPS_ONLY` | `"Put each lamp back only"` | entertainment | the third value; `AFTER_SYNC` lists `PUT_BACK`, `AS_HUE`, `LAMPS_ONLY` |
| `restore.MIN_SYNC_S` | 90 | restore | DD16: under it, the per-lamp put-back only |
| `restore.LEVEL_TOL` | 5 | restore | 2.4 |
| `restore.LADDER`, `REPEAT_AFTER_S` | `{ "recall" }`, 2 | restore | the ladder of 2.4 and its `repeat` delay |
| `restore.WARM_KELVIN`, `WARM_XY` | 2700, `{ x = 0.4599, y = 0.4106 }` | restore | 2.6 (one home for them: `restore`, not `entertainment`) |
| `daylight.ROOM_BRIGHT_LUX`, `OUTDOOR_BRIGHT_LUX` | 100, 400 | daylight | 2.6 |
| `daylight.SUN_MARGIN_MIN`, `NOON_SLACK_MIN` | 60, 240 | daylight | 2.6 |
| `daylight.STAND_IN` | sunrise 420, sunset 1140 (minutes after midnight, 07:00 and 19:00) | daylight | 2.6 |
| `hue_model.SCENE_TARGETS_MAX` | 48 | hue_model | 5.4 |
| `scenes.SEQ_KEEP_S`, `RECALL_ECHO_S` | 60, 5 | scenes | the age after which a recall stamp is dropped; the window in which a status that turns a scene active is taken to be this module's own recall (5.4) |

### 5.1 `src/hue_bridge/bridge/restore.lua` (new, writer A)

The planner of 2.2 to 2.6: **pure** (no C4 call, no timer, no I/O, no clock
except `input.now`), deterministic (rid order, scenes by `seq` then rid). It
decides; the entertainment module executes. **It requires nothing from
`bridge.entertainment`**: `entertainment.lua` requires `bridge.restore`, and
Lua 5.1's `require` fails on a loop, so the shapes that live in
`entertainment` (`state_body`, `put_back_body`) are injected below. A spec may
pass the real `entertainment.state_body`.

```lua
local restore = require("bridge.restore")
local plan = restore.plan(input)
```

`input` (every field optional except `lamps`; a missing function or table
reads as "unknown", never as an error):

```lua
input = {
	area = { id, name },
	now = <os.time number>,
	sync_s = <number> | nil,                       -- the sync length (2.1); nil unknown, which reads as long enough
	after = "Put the lights back" | "Put each lamp back only",
	mode = "video" | "game" | "music" | nil,      -- the sync's mode; nil unknown
	fade_ms = <PUT_BACK_FADE_MS>,                 -- used for up and away when settings is nil
	settings = { up_ms, away_ms, warm_level } | nil,   -- nil: no warm white, one fade; warm_level 0: never
	state_body = function(state, model, extras, duration_ms) -> body,   -- entertainment.state_body, injected
	lamps = { {                                   -- streamed, not held elsewhere, rid order
		rid,
		cap = { on, brightness, x, y, mirek, color_mode, gradient, gradient_mode, effect },
		body_of = function(duration_ms) -> body, word, kind, scene_rid | nil,   -- entertainment:put_back_body's result for this lamp (capture, late notes merged), with the given fade
		model = { has_color, has_cct, mirek_min, mirek_max, min_dim, online } | nil,
		room = <Hue room rid> | nil,
		scene = <fact of 2.3> | nil,
		light = { bright, source, sensor } | nil,   -- the capture's sensor reading (2.6), nil when none
		notes = { { at, word } ... },             -- the late notes in the window, oldest first
		reached = bool,                           -- PB13: a Hue-side word reached it after its stream (2.5)
		busy = bool,                              -- a light-queue PUT pending or in flight
	}, ... },
	scenes = { [scene rid] = S | false },         -- S below; false: the scene is gone
	sync_scope = { [lamp rid] = true },           -- the area's lamps and the lamps of their Hue rooms
	blocked = function(set) -> bool,              -- a lamp of `set` is held or streamed by another area
	said = function(set) -> bool,                 -- 2.5: a word for any lamp of `set` since `since`
	bright = function(room_rid, pre) -> { bright = bool, source = text, sensor = bool } | nil,   -- pre: the first lamp's `light` of that room
}
S = { exists = true, smart = bool, name, group_rid, group_type,
      scope = { set = { [rid] = true }, n, complete = bool, all = bool },
      targets = { rid, ... } | nil, level_design }
```

`plan`:

```lua
plan = {
	gate = "short" | nil,                         -- the sync was under MIN_SYNC_S (2.2 step A)
	recalls = { {                                 -- oldest first; overlapping ones are chained by the caller
		scene, kind = "scene" | "smart", action, duration_ms | nil, brightness | nil,
		name, group_rid,
		lamps = { rid, ... },                     -- the area's covered lamps
		repeat_after_s = <number> | nil,          -- the ladder's `repeat` rung (2.4), nil when not in restore.LADDER
		after_puts = { { rid, body }, ... } | nil,     -- the ladder's last rung, nil when not in restore.LADDER
		fallback = { { rid, body }, ... },        -- sent when it answers "failed", or cannot start
	}, ... },
	late_scenes = { { scene, lamps = { rid... }, fallback = { { rid, body }, ... } }, ... },   -- PB11's recall again, as today
	puts = { { rid, body, kind = "before" | "late" | "warm" | "off",
	           why = nil | "short" | "bright" | "word" | "scene" | "music" | "warm_off" | "lamps_only" }, ... },
	skipped = { { rid, scene = bool, why = <text> }, ... },
	report = { recalled = { { name, kind, group_rid, lamps = n, level = n | nil }, ... }, before = n, late = n,
	           off = { n, bright = n, word = n, scene = n, music = n, short = n, source = <text|nil> },
	           warm = { n, source = <text|nil> }, notes = { <text>, ... } },
}
```

Rules the planner implements (each is a spec): the tree of 2.2 including the
gate; the eligibility of 2.4 in full, with `skipped` carrying the text of 2.9
for each refusal (`a command came as the sync ended`, `another sync holds a
lamp of it`, `it reaches beyond the sync's rooms`, `the scene is gone`, `a
whole-home scene`); the level row of 2.4; the ladder's rungs from
`restore.LADDER`; rule 3's order and the warm body of 2.6 (`warm_level` 0 is
a bare off); the fades of 2.8 by end state (an off body gets `away_ms`, any
other gets `up_ms`); `bright` is asked at most once per room; a lamp with
`reached` or `busy` is a word for each scope holding it and is itself skipped
(no entry in `puts`); a lamp whose model says `online == false` gets no PUT
(RC28); every `body` is built by `input.state_body` or by the lamp's
`body_of`.

### 5.2 `src/hue_bridge/bridge/daylight.lua` (new, writer B)

Pure apart from `get_property` and `now`, both injected.

```lua
local daylight = require("bridge.daylight")
local d = daylight.new{ get_property = fn(name) -> string | nil,   -- default C4:GetProjectProperty
                        now = fn() -> os.time, log = common.log }
d:times(t) -> { sunrise = <os.time>, sunset = <os.time>, source = "sun" | "clock",
                polar = nil | "day" | "night" }                  -- the controller-local day of t
d:verdict{ room_lux = n | nil, out_lux = n | nil, pre = { bright, source, sensor } | nil, now = t | nil }
        -> { bright = bool, source = "light sensor" | "outdoor sensor" | "sun" | "clock", sensor = bool }
daylight.solar(lat, lon, y, m, day) -> sunrise_utc_min, sunset_utc_min | nil, "day" | "night"   -- the NOAA formulas
daylight.os_offset(t) -> seconds east of UTC, from os.date("*t") against os.date("!*t")
```

`verdict` follows 2.6: `room_lux` first, then `out_lux`; a sensor reading
below the threshold is dim; one at or above it is bright only when `pre` says
bright, dim when `pre` says dim, and the sun's when `pre` is nil; `sensor` is
true when the answer rested on a sensor (the capture stores such an answer as
`cap.light`). It reads `Latitude` and `Longitude` through
`C4:GetProjectProperty` **at every call, with no cache** (decimal degrees as
text [assumed: the form; the fake runtime says so, `tests/helpers/fake_c4.lua`
664-676; RM10 reads it]), tries both spellings' cases as the retired module
did, rejects a location whose solar noon is more than `NOON_SLACK_MIN`
minutes from the clock's noon, and then uses `STAND_IN` and says
`source = "clock"`. It **never logs** a coordinate or a time of sunrise or
sunset, and no text it returns holds one. The old code is the repository's
own: the coordinator copies the module and its spec as they were before #603
removed them (the commit before `a99bbaa`; added in `86a6385`, #568, as
`src/hue_syncbox/syncbox/periods.lua` and `tests/spec/syncbox_periods_spec.lua`)
into `build/restore-ref/` (gitignored) before writer B starts; the writer
rewrites it as this module and adds sunrise, the margins and `verdict`
(nothing is copied back as it was).

### 5.3 `src/hue_bridge/bridge/motion.lua` (writer C)

One new method, no new request and no new timer. The readings it reads are
already there: the module GETs every sensor's `light_level` at every resync
(`RESOURCES`, 139), keeps registered and unregistered sensors' readings
(`keep_resource` 526, `on_resource_item` 1625) and the stream feeds them.

```lua
motion:light_levels() -> { rooms = { [room rid] = { lux = <highest>, n = <count> } },
                           outdoor = { lux = <highest> | nil, n = <count> }, away = bool }
```

Only sensors with a record in `sensor_records` (devices that own a `motion`
service) count: a `light_level` on a device without one is invisible, as
today. A reading counts when `enabled ~= false`, `valid ~= false` (a missing
flag counts as valid: `light_level_valid` is a deprecated field, still sent,
`motion_model.lua` 11-12), its lux is within 0 to 100 000 (the filter of
1023), and the sensor's zigbee reading, when there is one, says `connected`
(with none, the sensor is usable, S13). The sensor's room is `record.room`.
A sensor in no room is `outdoor` **only when its `model_id` is SML002 or
SML004** (the record keeps `model_id` and `product_name`, `motion_model.lua`
54-55, 390-391); an unplaced sensor of any other model is ignored. While the
bridge is away (`self.away_since`) the answer is `away = true` and holds
nothing.

### 5.4 `src/hue_bridge/bridge/hue_model.lua` and `scenes.lua` (writer D)

**`hue_model.scene` and `update_scene`** keep three new fields, small data
read at decode and replaced when an update item carries `actions`; a status
or rename item leaves them alone, and none is reported as a changed field
(like `id_v1`):

```lua
scene.targets     = { rid, ... } | nil   -- actions[].target with rtype "light", order kept, deduped, at most 48; nil when no actions came
scene.targets_cut = true | nil           -- set when the scene listed more than SCENE_TARGETS_MAX targets: the list is then unknown, never short
scene.level       = <integer> | nil      -- the mean of action.dimming.brightness over the actions that are on (action.on.on ~= false) and carry a level, rounded
```

A cut list reads as unknown everywhere (2.3, RC11, RC88): `before_sync` puts
`targets = nil` in the fact and `level_now = nil`, so no lamp past the 48th is
called uncovered. Memory: Lua 5.1 interns strings, so a light's rid shared by
many scenes is one string and the lists cost table slots (at most 48 per scene,
about 100 KB for the house's 125 scenes in the worst case [assumed]), which
`docs/scenes-design.md` 12-14 and 58 (125 scenes, 351 KB raw, `actions`
dropped on purpose) leaves room for. The action shape is [verified:
`tests/fixtures/hue_resources.lua` 277-290: each action is `{ target = { rid,
rtype = "light" }, action = { on, dimming, color or color_temperature } }`].
The decode still drops `palette` and `metadata.image`.

**`scenes.lua`** (the existing `recall`, `activate`, `send_recall`,
`entry_for_command` keep their behaviour and specs):

- **Activation order.** `scenes.seq` (a counter) and `scenes.active_seq[rid]`:
  stamped when a status item or state item makes a scene active that was
  not, when a recall or activate is sent (any scene, registered or not), and
  at a full resync for the scenes already active (ordinary ones in the order
  of their `last_recall`, the later first stamped higher; a time-based scene
  with no order known is stamped 0). Cleared when a scene goes inactive or is
  deleted. `scenes.recalled[rid] = { at, action }` records the recalls this
  module sent, dropped after `SEQ_KEEP_S`.
- **`scenes:before_sync(lamps, busy, settle_s)` → `facts, notes`**: 2.3, one
  fact per lamp that has one (never asked for a first-sight capture), `notes` a
  list of text for the log (`skipped: whole-home scene`, `dropped: a command is
  on its way`, ...). It uses `active_scenes`, `group_lamps` (with its own
  `memo` table, one per call), the stamps above and `scenes:slot_scene`;
  `level_now` is the mean of `brightness` over the fact's `targets` whose
  model in `self.ctx.lights.models` is on, not `group_level`. It reads
  `self.ctx.now()`.
- **`scenes:slot_scene(record)`** → the rid of the scene the time-based
  record's current slot targets, or nil. Unlike `slot_targets` (1502) it
  does not need a registry entry.
- **`scenes:scene_now(rid, memo)`** → `S` of 5.1, or nil when the scene is not
  in a catalogue (`group_lamps` needs the `memo` table, 968-972).
- **`scenes:dynamic_over(lamp_rid, memo)`** → bool: a scene with status
  `dynamic_palette`, or a time-based scene `active` while `smart_fresh`,
  whose group's scope holds the lamp (the lamp-level counterpart of
  `scene_running_on`, 1213). Wired as `ctx.dynamic_over` (2.5).
- **`scenes:recall_by_rid(rid, opts, done)`** → `started, why`. `opts = {
  action, duration, brightness }`. Works for any scene in the catalogue,
  registered or not, and for a time-based one (an `activate`, `duration` and
  `brightness` ignored). **It is a refactor, not a wrapper**: `send_recall`
  and `activate` take an `entry` and read `entry.device_id` for logs and state
  (2310, 2352-2353), `recall` calls `release_recalls(keep)` first (2290) and
  opens the recall window, and `still_current` answers false for a rid with
  no registry entry (2071-2077). So the shared body is split into a part that
  needs no entry (the PUT, the catalogue's status, `send_other_active`,
  `assume_level` with `restore_level` on failure, the generation) and a part
  that needs one (`HUE_SCENE_STATE` to the scene's device, the window, the
  log's label). Currency for an unregistered scene is `recall_gen[rid] ==
  gen` alone; a registered scene re-linked, forgotten or gone while in flight
  answers `"failed"`, not `"superseded"` (2.4). Calls `done("ok")`,
  `done("failed", text)` or `done("superseded")` exactly once; returns false,
  `why` when no PUT started (the scene is not in the catalogue, the bridge is
  away).
- **`ctx.scene_activated(rid, group_rid, smart)`** (optional, pcall-wrapped by
  the driver): called when a status or state item turns a scene active that
  was not and that this module did not recall itself (no `recalled[rid]`
  stamp within `RECALL_ECHO_S`): the Hue app, a Hue switch, an automation, a
  schedule's slot. The driver passes it on as `entertainment:scene_word`
  (5.5, 2.5).

### 5.5 `src/hue_bridge/bridge/entertainment.lua` (writer E)

Everything new is additive; **with none of the new `ctx` fields, the module
behaves as today** (its 133 specs keep passing, except where a spec asserts a
fade that a ctx now supplies, and `entertainment_spec.lua` 273, which asserts
that `AFTER_SYNC` is exactly two items: writer E edits that one line to three).

`ctx` fields (all optional):

| Field | Meaning |
|---|---|
| `scene_before(lamps, busy)` → `{ [rid] = fact }` | 2.3, called from `keep_lamps` and from `lamp_mode`'s capture for the lamps that start a held period together, never for a first-sight capture; `busy` is `function(rid) -> bool` over the module's own in-flight sources |
| `scene_now(scene_rid)` → `S` or nil | at the restore, for each fact's scene |
| `recall_scene(rid, opts, done)` → bool | 5.4's `recall_by_rid` |
| `bright(room_rid, pre)` → `{ bright, source, sensor }` | the driver composes `motion:light_levels()` and `daylight:verdict`; called at the capture (no `pre`) and at the restore (with the capture's `light`) |
| `dynamic_over(lamp_rid)` → bool | 5.4: a dynamic or time-based scene animates the lamp |
| `mode(area_id)` → `"video"` / `"game"` / `"music"` / nil | the bound box's sync mode (5.7) |
| `settings()` → `{ up_ms, away_ms, warm_level }` | the three dealer properties, read when the restore runs |
| `room_lamps(lamp_rid)` → `room_rid, set` or nil | the lamp's Hue room and its lamps |
| `on_restored(area, count, how, detail)` | as today (called once per restore with `count > 0`), gains a fourth argument, `plan.report`, and moves from "when the sends were issued" to "when the decision is complete" (2.4); with no recall in the plan the two moments are the same as today |
| `on_decided(area, result, detail)` | new: called once per restore decision when it is complete, **including a decision with `count == 0`**; `result` is `restored`, `yielded` or `nothing` (2.9); it is what writes `Last Put-Back`, sets the variables and fires the event |

Changes:

- **Capture** adds `cap.scene` (nil when `ctx.scene_before` is absent or
  answers none) and `cap.light` (the capture's sensor reading, 2.6: from
  `ctx.bright(room)` for the lamp's room, kept only when its `sensor` is
  true), neither for a first-sight capture (DD18, RC18); `e:pre_sync(rid)`
  copies them. They are taken once per held period and dropped with
  `pre[rid]`. `self.started[area.id]` records the moment the area went active
  (nil after a reload); the sync length is `stopped_at - started`.
- **Words** (2.5). `self.words[rid]`, `self.own[rid]`, `self.recalled_until`;
  `asked` records every word it is told about for every lamp, whatever the
  word, `how` or the lamp's state or capture, before its existing logic.
  `lamp_changed` records a Hue-side word (`how = "hue"`) for a lamp that is not
  streaming (a held lamp that never streamed included, which today it ignores,
  1161) **while any area is active, kept or has a restore waiting**, not only
  after a stop, when the change is an `on` flip, or touches the view and
  `ctx.dynamic_over(rid)` is not true; and it is not inside the lamp's own
  window (`self.own`, `self.recalled_until`: from the send until the answer
  plus `PUT_SETTLE_S` plus, for a fade, the fade plus `HUE_REREAD_S`). The same
  filter decides `cap.reached` for a held lamp after its stream (2.5), so a
  lamp with no running scene keeps today's rule. `entertainment:scene_word(lamps,
  scene)` records a word (`how = "hue_scene"`) for each lamp of a scene's
  group that is not the lamp's own pre-sync scene. `self.own[rid]` is stamped
  from `e:sending` and `e:sent` for a body this module queued, tracked by a
  mark `send_back` sets, not at the queueing (the light queue paces the PUT).
  Words are pruned by age against the oldest `since` any waiting restore
  needs; with none waiting, by `WORD_KEEP_S`. `e:said(set, since)` is true
  when any lamp of `set` has a word at or after `since`; the restore passes
  `since` = the later of the stop less `LATE_COMMAND_S` and `self.started`.
- **`put_lamps_back`** becomes: gather the lamps as today (held elsewhere,
  streaming, no capture: skipped, `self.pre[rid]` dropped as today); build
  `restore.plan`'s input (`state_body` and each lamp's `body_of` injected,
  `sync_s`, the lamps' `light`); call it; execute.
- **Execution.** `puts` through `send_back`; `late_scenes` through
  `recall_again` as today (a plain recall, no fade, a person's command);
  each `recalls` entry through `ctx.recall_scene(scene, { action, duration =
  duration_ms, brightness }, done)`, chained when scopes overlap; `done` as
  2.4; a recall that cannot start (`false`) sends its `fallback` at once;
  `self.recalled_until` is set for its scope's lamps. A lamp covered by a
  recall gets no PUT, except the ladder's `after_puts` and the fallback. **Every
  deferred send (a chained recall, a `repeat`, `after_puts`, a fallback) is
  checked again when it goes** (2.4, "Deferred sends"): `is_streaming`,
  `held_active`, `busy`, and `e:said({ lamp }, T0)` for the lamp, each skipped
  lamp logged; a chained recall asks `e:said(scope, T0)` first.
- **Reporting.** The restore's Last Action text and `Last Put-Back` are written
  once through `on_restored` and `on_decided` when the decision is complete
  (every recall answered or timed out, every follow-up issued or skipped);
  `count` counts lamps put back by a PUT or covered by a recall. `how` is
  `scene` when only recalls were sent, today's `before`, `late` or `mixed`
  when per-lamp puts of those kinds were, and **nil for a warm-white or
  bare-off PUT**: those are described by `detail`'s pieces only
  (`RESTORED_HOW` gains only `scene`; a nil `how` prints no clause, as
  `restored_text` does today).
- **`after_sync()`**: `AS_HUE` drops the captures as before; `PUT_BACK` and
  `LAMPS_ONLY` put back, the latter with `plan.after = LAMPS_ONLY`.
- **Texts.** `entertainment.restored_text(area, count, how, detail)`: the
  pieces of 2.9 from `detail` (`plan.report`), joined by `; `, after the
  existing `(N lamps` or alone when only a scene was recalled; with no
  `detail` the output is byte-for-byte today's. `entertainment.RESTORED_HOW`
  gains `scene = "the scene from before the sync"`. A new
  `entertainment.short_text(area, detail)` builds the 75-character line of
  `Last Put-Back`.

### 5.6 Bridge `driver.lua` and `driver.xml` (coordinator)

**`driver.lua`.** Everything is wired inside `new_entertainment()` (6
upvalues; `OnDriverLateInit` already has 44 of the 50 allowed, so nothing new
is captured there, `docs/driver-locals-design.md`): `scene_before`,
`scene_now` and `dynamic_over` from `state.scenes`; `recall_scene` to
`state.scenes:recall_by_rid`; `bright` from `state.motion:light_levels()` and a
lazily created `daylight.new{}`; `mode` from `state.syncboxes:mode_of`;
`settings` from the three properties (clamped to their ranges, `Warm White
Level` 0 to 100); `room_lamps` from `state.lights:hue_room_of(state.lights.models[rid])`
and `state.scenes:group_lamps(room, memo)` (the bridge driver has no
`state.groups`; the lights module owns `groups`, and `group_lamps` needs its
`memo` table); `after_sync` returns the three values; `on_restored` writes
Last Action; `on_decided` writes `Last Put-Back`, sets the variables with
`C4:SetVariable` and fires `C4:FireEventByID(3)`. The scenes module's
`ctx.scene_activated` is passed to `entertainment:scene_word` with the
scene's lamps.

**Two changes to existing handlers.** (1) In `HUE_DIM` (`driver.lua` 2020-2050)
the `is_streaming` check returns at 2029 before `note_asked(rid, nil)` at
2040, whereas `HUE_SET` notes first (1983): a hold given to a streaming lamp
as the film ends is therefore no word today. The coordinator moves
`note_asked(rid, nil, nil, streaming and "refused" or nil)` above the
streaming return, so 2.1's "whether sent or refused" holds for a hold too.
(2) `OnDriverInit` adds the two read-only string variables `Lights Put Back
Area` and `Lights Put Back Result` with `C4:AddVariable` (variables are added
in `OnDriverInit` [verified: `API/36_variable/_1-AddVariable.md`]; precedent
`src/hue_motion/driver.lua` 617-622, where an existing variable keeps its
value and `AddVariable` answers false); `OnDriverInit` is a different
function from `OnDriverLateInit`, so its upvalue budget is its own (checked
by `lua_limits.py`).

**`driver.xml`** of the bridge:

- three properties beside After A Sync Ends: `Lights Come Up Over (s)`
  (RANGED_INTEGER, 1 to 60, default 10), `Lights Fade Away Over (s)` (1 to 60,
  default 5), `Warm White Level (%)` (0 to 100, default 40, 0 meaning never),
  each `<readonly>false</readonly>` with a `<tooltip>`;
- `After A Sync Ends` gains the item `Put each lamp back only` (the LIST's
  other items and the default keep their text and meaning, R7), its tooltip
  names all three;
- a read-only property `Last Put-Back`;
- the event `Lights Put Back`, id 3, `sort_order` 3, description "When NAME
  has finished putting the lights back after a sync";
- **no `<capabilities>` change**, so no Director restart or controller reboot
  for a capability (L82). The build is installed by Update Driver in place;
  that the new event, variables and list item appear without a reboot is
  [assumed] (2.8, RM16).

### 5.7 The sync's mode on the bridge's side (writer H)

The box tells the bridge which mode its sync ran in, so that rule 3's warm
white skips music (DD9). It is a hint that can only withhold a light, so a
wrong value is harmless.

- **Source of the mode.** The box model, for every wiring and every starter:
  `m.mode` while a sync runs and `m.last_sync_mode` for the stop, read as
  `seat.lua` 324-328, `guard.lua` 862 and `programming.lua` 902 already read
  it (`SYNC_MODES[m.mode] and m.mode or (SYNC_MODES[m.last_sync_mode] and
  m.last_sync_mode)`; fields set at `state.lua` 521-525). **`follow.lua`'s
  `sync_fields` is not the source**: `follow.lua` acts only on a receiver's
  second output (its header says nothing from it in line and behind a
  receiver) and its field is what the driver asked for, not what the box runs,
  so in the other two wirings the mode would stay nil and the music exception
  would never apply. The coordinator hands `link` the model's mode.
- **Wire (C5, additive).** `HUE_SYNCBOX_HELLO` and `HUE_SYNCBOX_STATE` gain an
  optional parameter `mode`, one of `video`, `game`, `music`, a string like
  every parameter of C5, left out while the box does not know a mode or is an
  older driver. An older bridge ignores it.
- **`syncbox/link.lua`** sends it while `syncing` is true and keeps the last
  one for the STATE that reports the stop, so the bridge reads it after the
  sync ends.
- **`bridge/syncboxes.lua`** accepts only those three words (anything else is
  dropped with a debug line and the rest of the message stands), keeps
  `box.mode` while `syncing` is true and after it, until the box syncs again
  or leaves, and answers `syncboxes:mode_of(area_id)` for a bound box that
  names the area (the match `label_for` uses): its latest mode, or nil. A
  stream that no bound box names has no mode, which reads as "unknown":
  warm white applies (2.6).

### 5.8 The sync box's sources and wiring (writers F and G)

**`syncbox/sources.lua`** (F). Additions; every existing call keeps its
signature, and the stored-entry fields of SL2 are validated at load (`file`
through `check_file`, `kind` through `base_of`, `slot` against
`^%d+:%d+$`, `room` capped like a name, `at` a non-negative integer; anything
else dropped):

```lua
s:classify(id, entry, d, present) -> "same" | "renamed" | "driver_changed" | "held" | "gone"   -- SL3, the one classifier; `present` is the pass's list of described devices, for twins
s:reconcile(box_id, up) -> { kept, renamed, held, gone, changed }   -- classifies every stored entry, refreshes fingerprints, records the held ones in memory, caches the offers and counts for `attention`, saves when changed
s:held(id) -> nil | { mode, stored_name, name }                 -- an entry that is held
s:setting(id) -> mode | nil          -- nil for a held entry; the id, then the device's other ids (SL1)
s:attention(box_id) -> text | nil    -- the Status tail of 3.5 (short form), read from the cache the last `reconcile` or `offers` pass left; it makes no request itself
s:offers(box_id, up) -> { { from_id, to_id, name, mode, signal = "name" | "slot", text } }   -- SL5
s:accept(from_id, to_id) -> true | false, reason                -- re-validated (SL6)
s:keep(id) -> true | false           -- the click on a held entry: the fingerprint is refreshed, the mode applies
s:decline(from_id) -> true | false   -- SL5: memory only
s:forget_gone() -> n                 -- the click: every gone entry that has no waiting offer is forgotten (SL15)
s:gone_count() -> n, offered_n
s:candidates(box_id, up)  -- items gain `held`, `slot`, `duplicate` (the name is shared); a stored name is refreshed only through `classify`
s:entry_text(item)    -- the texts of 3.5, 96 characters at most
s:upstream(box_id)    -- each source gains `via_binding` (the receiver's binding it feeds); the result gains `connected` (sorted inputs that have a provider); `first_input` only when exactly one does
s:set_mode(...)       -- the refusal at the cap names the gone entries (SC15); a stored name is never replaced by `device N`
```

**One `upstream` walk per pass.** `upstream()` costs up to 4 inputs times
`UPSTREAM_INPUTS` (100) `GetBoundProviderDevice` calls plus describes
[code: `sources.lua` 271-302], and `reconcile`, `sources_row`, `source_offers`
and the status each reach it. A pass computes `up` once and passes it to the
functions above (`up` nil: the function walks, as today); `status_text()`
rebuilds at every `refresh_status` and calls `attention`, which reads the
cache only, as the `st.source_offers` pattern does.

`describe` also returns `room_name` (capped, from `GetDevices`' `roomName`).
`mode_for` consults the held verdict through `setting`. `tests/helpers/fake_c4.lua`
gains `fake.rename_device(id, name)`, `fake.replace_device(id, opts)` (the old
device gone, a new one with new ids and optionally another name or driver
file, the old one's bindings given to it) and, for the restore case, the
ability to hand a store older or newer than the project (a spec writes the
persisted table before building the module).

**`syncbox/follow.lua`** (G). `F:_target` and `sync_fields` read
`up.first_input` as before, which is now nil for several connections; a new
`F:connection_hint(short)` returns `several HDMI connections` (short) or `the
box has several connections in Composer (HDMI 1, HDMI 2)` (long) while
`up.connected` has more than one and the wiring is the second output, else
nil; the start writes no `hdmiSource` and the put-back has no target then.

### 5.9 The sync box `driver.lua` (coordinator)

`route.start()` calls `m.sources:reconcile(...)` **synchronously, before
`route.sources_row()`** (SL11, SL14), and `route.reconcile()` calls it again
once at late init plus 5 s (a one-shot timer through `st.timers` and `disarm`,
not a recurring one) and, coalesced to one run per second, on OnPIP, on
OnItemAdded and OnItemRemoved (registered with OnPIP and OnItemNameChanged in
`route.register_pip`, by name through `C4SystemEvents`) and in the
OnItemNameChanged branch of `OnSystemEvent` (which today returns before
`route.sources_row()`). Each run logs the one line of 3.5, then
`route.sources_row()`. `ofr.attention_parts(short)` adds `m.sources:attention`
and `m.follow:connection_hint(short)`, each in its short form when `short` is
true. `SourceList()` gains the `keep:<id>`, `decline:<from>` and `forget:gone`
items; `actions.source_mode` handles them with the Last Action texts of 3.5.
The state sender gives `link` the sync's mode from the model (5.7).
`OnDriverLateInit(dit)` still ignores `dit`.

### 5.10 Persisted data and migration

| Data | Today | After | Migration |
|---|---|---|---|
| bridge captures, scene facts, words, recall stamps | memory | memory | none; PB10 stands |
| `syncbox_source_modes` | `{ ["<id>"] = { mode, name } }` | the same keys, each entry adding `file`, `kind`, `slot`, `room`, `at` (SL2) | none to run: an old entry works on its name and gains the fields at its next sighting (SL3, SC38); an older build reading the new table keeps `mode` and `name` and drops the rest when it saves (the loader keeps only those two [code: `sources.lua` 320-321, 335]), which only costs the fingerprints |
| bridge properties | After A Sync Ends: two items | three items; three new properties; `Last Put-Back`; two variables | a stored `Put the lights back` or `As Hue decides` keeps its meaning; the new properties start at their defaults |
| C5 messages | `syncing`, `keeping` | and `mode` | additive; an older peer ignores it |

### 5.11 Limits

`python3 tools/lua_limits.py` stays at 0 problems. The bridge driver's
`OnDriverLateInit` is at 44 of 50 upvalues and its main chunk at 139 of 180
locals, so the coordinator adds nothing to either (the variables go in
`OnDriverInit`, whose budget is separate); `entertainment.lua`'s heaviest
function has 40 locals, the logic of the plan lives in `restore.lua` for that
reason; `sources.lua` has 24, and the sync box driver's main chunk 120 of 180.

## 6. The build split

One branch (`design/syncbox-restore-613`), one PR ("Closes #613", "Closes
#609"). **One writer per file**; each brief names the exact files its agent
may create or edit, says that others are editing the rest of the checkout at
the same time, and tells the agent not to run `git`, contact a device or the
network, or write to GitHub. The coordinator integrates, runs
`tools/check.sh` (every check CI runs) and `tools/build.sh`, and commits.
Every brief is self-contained: the paths of this contract and of the
documents it names, the conventions (Lua 5.1, tabs, `.luacheckrc`, busted
style, the fake C4 runtime), the hardware facts that matter, and what done
looks like. Every lighting brief (A, B, C, D, E) tells its agent to read
`docs/c4-lighting-guidelines.md` and the SDK sources of section 4.

### 6.1 Writers

| Writer | Creates or edits | Reads (never edits) | Owns the specs |
|---|---|---|---|
| **A** the planner | `src/hue_bridge/bridge/restore.lua` (new) | 2.2 to 2.6, 5.1 (it requires nothing from `entertainment.lua`) | `tests/spec/restore_spec.lua` (new) |
| **B** daylight | `src/hue_bridge/bridge/daylight.lua` (new) | 2.6, 5.2, `build/restore-ref/` (the retired solar code and its spec), `tests/helpers/fake_c4.lua` (`GetProjectProperty`) | `tests/spec/daylight_spec.lua` (new) |
| **C** light level | `src/hue_bridge/bridge/motion.lua` | 2.6, 5.3, `motion_model.lua` (`model_id`), `tests/fixtures/hue_motion.lua` | additions to `tests/spec/motion_spec.lua` |
| **D** scenes | `src/hue_bridge/bridge/scenes.lua`, `src/hue_bridge/bridge/hue_model.lua` | 2.3, 2.4, 2.5, 5.4, `groups.lua` | additions to `tests/spec/scenes_spec.lua` and `tests/spec/hue_model_spec.lua` |
| **E** the put-back | `src/hue_bridge/bridge/entertainment.lua` | 2.2 to 2.9, 5.1, 5.5 | additions to `tests/spec/entertainment_spec.lua`, and the one assertion at its line 273 (`AFTER_SYNC` becomes three items) |
| **F** sources | `src/hue_syncbox/syncbox/sources.lua`, `tests/helpers/fake_c4.lua` (the helpers of 5.8 only) | section 3, 5.8 | additions to `tests/spec/syncbox_sources_spec.lua` |
| **G** wiring | `src/hue_syncbox/syncbox/follow.lua` | 3.3 (SC19 to SC23), 5.8 | additions to `tests/spec/syncbox_follow_spec.lua` |
| **H** the mode field | `src/hue_syncbox/syncbox/link.lua`, `src/hue_bridge/bridge/syncboxes.lua` | 5.7, `docs/hdmi-sync-contracts.md` C5 | additions to `tests/spec/syncbox_link_spec.lua` and `tests/spec/syncboxes_spec.lua` |
| **I** end to end | `tests/e2e/syncbox_e2e.lua`, `tests/fixtures/hue_restore.lua` (new), `tools/e2e_syncbox.sh` (a `restore` suite with the bridge in the same process, as `awake-bridge`, and a box-id slot after `0A1B2C3D4E78`; the script enumerates suites, fake-box groups and ids, so a new scenario set runs in `check.sh --only e2e` only if the script names it) | the whole contract | the scenarios of 6.3 |
| **J** documents | `src/hue_bridge/www/documentation.html`, `src/hue_syncbox/www/documentation.html`, `docs/edge-cases-syncbox.md`, `docs/syncbox-wirings-research.md` (the W21 row), `docs/hdmi-sync-contracts.md` (C5), `docs/composer-checklist.md`, `docs/syncbox-awake-design.md` (dated "Current (#613, 2026-12-05)" notes only: PB14, N2, AC59, AC81, AC122, the out-of-scope item of 18; no rule is renumbered or reworded) | the whole contract | none |
| **Coordinator** | `src/hue_bridge/driver.lua` (the wiring of 5.6, the `HUE_DIM` note before its streaming return, the variables in `OnDriverInit`), `src/hue_bridge/driver.xml`, `src/hue_syncbox/driver.lua`, `tests/fixtures/ledger.lua`, `CHANGELOG.md`, `docs/c4-lighting-guidelines.md` (D21 as amended by #613, the departures of section 4, pointers on L2, L6, L9, L12, L44, L53), `docs/status.md` (`docs/README.md` already carries this contract's index line) | everything | additions to `tests/spec/drivers_spec.lua` and `tests/spec/syncbox_driver_spec.lua` |

Dependencies between writers are the interfaces of section 5 and nothing
else: A and E build against 5.1 (E with a stub planner until A lands, then
against the real one), D and the coordinator against 5.4, F, G and H against
5.7 and 5.8. A change to an interface goes through the coordinator.

### 6.2 What each writer's specs cover (examples, not a limit)

- **A**: the order of the tree (a late scene beats a pre-sync scene; a
  covered lamp gets no PUT; off, bright; off, dim; off and music; off and
  Warm White Level 0; on); **the gate: a sync under `MIN_SYNC_S` gets the
  per-lamp put-back only, an off lamp a bare off, no recall but PB11's**; every
  refusal of 2.4 with its text (a word, another sync, reach, a gone scene, a
  whole-home scene, a lamp not in the scene's targets, a cut target list read
  as unknown); the level rows (within 5, further apart, dynamic, `level_now`
  nil); the ladder (`{ "recall" }`, with `repeat`, with `after_puts`); nested
  recalls ordered oldest first; `fallback` contents; the warm body for a
  colour-temperature lamp, a colour-only lamp, a white-only lamp, a lamp with
  a high `min_dim`, a gradient strip; the fades by end state; `bright` asked
  once per room and the capture's `light` passed; `reached` and `busy` as
  words; `online == false`; `LAMPS_ONLY`; no `settings`; no `require` of
  `bridge.entertainment`; determinism.
- **B**: sunrise and sunset for two placeholder locations on fixed dates
  against an independent calculation within two minutes, a DST date, polar
  day and night, the margins, the verdict's order (a sensor in the room both
  ways, an outdoor sensor both ways, **the capture's reading: bright and
  bright, bright and dim, no capture, low at the end**, the sun, the clock),
  an unset, an unparsable and a clock-inconsistent location, the location read
  at every call, `get_property` raising, and that no log line or returned text
  holds a coordinate or a time of day.
- **C**: readings grouped by room, `outdoor` only for SML002 and SML004 and
  never for another unplaced sensor, the highest of two sensors, `enabled` and
  `valid` and zigbee filters (a missing `valid` counts), a lux out of range,
  the bridge away, a sensor with no motion service, a reading that changes by
  event.
- **D**: the decode of `targets`, `targets_cut`, `level` (the fixture's
  scenes, a scene with no action that is on, a scene of 49 targets, an update
  item with and without `actions`); `before_sync` for RC1 to RC17 (one spec
  each: a one-lamp zone, a room, two active scenes by `seq`, `last_recall` at a
  resync, a schedule over its slot scene, a whole-home scene, an unknown
  group, a scene that does not list the lamp, a recall in flight, a `busy`
  lamp, an unsynced catalogue, a stale time-based catalogue, an unknown
  level), **`level_now` from the lamps' views over the scene's targets, not the
  group's level (a lit lamp outside the scene must not move it)**, a cut list
  giving `targets = nil`; `scene_now`; **`dynamic_over`** (a dynamic scene, a
  time-based scene, a static scene, a lamp outside the scope); `recall_by_rid`
  with `ok`, `failed` (a 404, a timeout, a registered scene re-linked in
  flight), `superseded`, **an unregistered scene answering `ok` and `failed`
  (not `superseded`)**, a time-based scene, `assume_level` and
  `restore_level`; **`ctx.scene_activated` for a status that turns a scene
  active and not for this module's own recall**; the existing specs of
  `recall` unchanged.
- **E**: the fact and the `light` reading in the capture and in `pre_sync`
  (none for first sight); words (every `asked`, **a hold given to a
  streaming lamp**, `lamp_changed` before and after a stop, **a dynamic scene
  running over a non-streamed lamp must not cancel the recall, and a lamp's
  own late re-read after a fade must not count**, an `on` flip, a step,
  `scene_word`, a held lamp that never streamed, the module's own echo from
  `sending` and `sent`, `since` for a sync shorter than 10 s, a Hue-side
  Goodnight 6 s before the stop); `put_lamps_back` through the plan for each
  row of the tree; recall execution (chained overlapping recalls, `done` ok,
  failed, superseded, a recall that cannot start); **the deferred-send
  checks (a command between the plan and the recall's answer; a chained
  recall cancelled by a newer word)**; no PUT for a covered lamp; the fades
  from `ctx.settings`; `after_sync` with the three values; `on_restored` at
  the completion and `on_decided` for a decision of all words; the texts and
  `short_text`; and **every existing spec unchanged** with none of the new
  ctx fields, apart from the one assertion of 5.5.
- **F**: SC1 to SC18 and SC37 to SC40, one spec each (a deleted source, a
  source added again with the same name, replaced with the same name,
  replaced with another name at the same slot, renamed, moved, a new one, a
  store older than the project, a store with a reissued id (held), twins
  with a reissued id, a driver with no hint, two sources with one name, two
  gone entries and one replacement, a "Do not sync" source replaced, an id of
  another kind, an offer clicked after the state changed, a full store, a
  failing lookup, a device that returns with its id, a legacy entry renamed,
  a driver changed in place, an offer declined, `Forget gone sources`
  leaving an offer's entry), **`candidates` called before `reconcile` does
  not overwrite a fingerprint**, the validation of the new fields at load, one
  `upstream` walk per pass, and that a build that reads an old table works.
- **G**: several connections give no target, no `hdmiSource` and the hint
  (short and long); one connection gives both; `connected` lists them; the
  hint is nil in line.
- **H**: the mode on HELLO and STATE (sent while syncing, kept for the stop,
  left out when unknown), the bridge's parse (the three words, anything else
  dropped, the message otherwise taken), `mode_of` for a bound box and for no
  box, an older box.
- **Coordinator**: `drivers_spec.lua`: a scene active at the start and the
  recall PUT's body (action, duration from the properties, no `dimming` when
  the level matches) with no PUT to its lamps; the new properties, the list's
  third item, the event, the two variables and `Last Put-Back`; the fade of
  3000 asserted today becomes the property's; the `HUE_DIM` note for a
  streaming lamp. `syncbox_driver_spec.lua`: the reconcile at start before
  the row, and on the events (OnItemAdded, OnItemRemoved included), the Status
  tail's short forms, the list items and their actions.

### 6.3 End to end (writer I)

The fake bridge `BR` (`tests/e2e/syncbox_e2e.lua` 4175-4500) keeps each lamp's
REST view apart from what it shows (AF10) and plays the area's status and the
lamps' mode around the box's sync. It has no scene status change, no scene
recall effect on lamps, no scene status events, no `light_level` service
and no motion sensor [code: `tests/e2e/syncbox_e2e.lua` 4175-4500 as of 9b499db]. Writer I adds them
(`tests/fixtures/hue_restore.lua` holds the scenes, their actions and the
sensor; `tests/fixtures/hue_motion.lua` is reused for the `light_level` body),
registers the suite in `tools/e2e_syncbox.sh` (6.1), and writes the scenarios:

1. a room scene static before the film: the end sends `PUT /scene/<rid>`
   `recall.action` `static` with the come-up `duration`, no PUT to the
   covered lamps, and the scene is static again;
2. a dynamic scene, with the fake bridge sending light updates for the
   non-streamed lamps through the wait: `dynamic_palette`, and the recall is
   not cancelled;
3. a time-based scene: `PUT /smart_scene/<rid>` `activate`;
4. a lamp off, no scene, no sensor, the project's location and a fake clock
   at night: warm white at 40 %; by day: a bare off with the away fade;
5. the same with a fixture `light_level` sensor in the room, both ways, and a
   reading that is high only at the end (the veto and the capture's reading);
6. a Goodnight in the late window: no recall, no warm white, the late note
   merged as today; and the same by a Hue-side `on` flip 6 s before the stop;
7. a recall that answers 404: the lamps get their own put-back;
8. a music sync: an off lamp goes back off;
9. a mixed Advanced Lighting scene: a burst of per-lamp PUTs before the
   start, Hue's scene status inactive, an exact per-lamp restore, nothing sent
   to any non-Hue device (a fake dimmer in the project hears no `SendToDevice`);
10. a sync of 40 s: the per-lamp put-back only, an off lamp back off;
11. #609: a source replaced, the offer, the click; a restored project with a
    reissued id: held; the Status tail's short form.

### 6.4 Documents, the manuals and the CHANGELOG

- **Manuals (J).** The Hue Bridge manual's section on syncing gains "After a
  sync ends": the three values; what comes back and in what order (2.2); the
  room-wide override and its limits (2.4, DD5); the last ten seconds and the
  wait (2.5); a sync shorter than 90 seconds (DD16); the warm white and
  "bright" and where the sun comes from (2.6), said plainly that the project's
  location is used and nothing leaves the controller, that without a Hue light
  sensor the sun is the whole answer (an overcast room reads bright), and that
  a Warm White Level of 0 turns the warm white off; the two fade properties
  and the warm-white level; the event Lights Put Back, its two variables
  (`Lights Put Back Area` and `Lights Put Back Result`, and why a two-box
  house conditions on the area) and `Last Put-Back`; the pattern "when the
  sync ends, activate a Control4 scene", and that the Watch look, not an
  earlier Evening, is the state before the sync (DD17); a mixed Advanced
  Lighting scene (2.7) in plain words: its Hue lamps come back, its other
  loads are left, program the rest.
  The Hue Sync Box manual's Source Sync Modes section gains what happens when
  a source is replaced, renamed or restored (3.3, 3.5), that the guess is
  automatic and a stored mode is offered, the several-connections hint and
  that HDMI n Sync Mode belongs to the input.
- **Composer checklist (J).** New steps for RM1 to RM16 that are owner steps,
  and the house checks of 7, among them **a step after the install that reads
  the new properties, the list's third item, the event Lights Put Back and
  the two variables in Programming** (as steps 166 and 168 did for the sync
  box), and says what to do if the event or a variable is missing (RM16).
- **CHANGELOG (coordinator)**, the lines for `## Unreleased`, written for
  owners and dealers, with the issue numbers:
  - "Hue Bridge: when a sync ends, the room comes back as it was: the Hue
    scene that was on (a lamp's, a room's or a zone's, a dynamic one or a
    time-based one) is recalled for its whole room or zone and fades up, over
    Lights Come Up Over (10 s). A lamp that was off goes back off when the
    room is bright (a Hue light sensor in the room, or the sun) and comes on
    warm white at Warm White Level (40 %) when it is dim, after video and
    games; a level of 0 for Warm White Level turns the warm white off. A
    command given in the last 10 seconds of the sync, or while the lights wait
    to come back, is respected; a sync shorter than 90 seconds only puts each
    lamp back (#613)."
  - "Hue Bridge: After A Sync Ends has a third value, Put each lamp back only,
    the 2.0 beta 8 plan (each lamp that synced gets its own state) with the
    new fade times; new event Lights Put Back with two variables, and a Last
    Put-Back row (#613)."
  - "Hue Sync Box: a source replaced, renamed or restored from a backup keeps
    its Source Sync Mode where that is safe and is offered the old mode where
    it is not; nothing is ever applied to a different device by itself; Forget
    gone sources and a way to decline an offer; with several connections on
    the second output the box no longer picks the lowest silently (#609)."

### 6.5 Order, verification and done

1. The coordinator commits this contract on the branch, copies the retired
   solar code to `build/restore-ref/` and opens the PR.
2. Writers A to J start together, in the background, at the model and effort
   `CLAUDE.md` names. While they run the coordinator does 5.6 and 5.9.
3. Each writer runs, before handing back, `luacheck` on its files,
   `busted` on its spec files and `python3 tools/lua_limits.py`; a new module
   has no `require` of anything not packaged and no Lua 5.2 feature.
4. The coordinator integrates, runs `tools/check.sh --strict` (lint, tests,
   limits, links), the end-to-end run and `tools/build.sh`, and reviews the
   diff against this contract.
5. **Done** when: all checks pass; every RC and SC row has a spec or an e2e
   scenario or says in the PR why not; no `<capabilities>` change appears in
   a `driver.xml` diff; no coordinate, address, key or house name is in the
   diff; `docs/c4-lighting-guidelines.md` carries the D21 amendment; the
   manuals and the CHANGELOG say what 6.4 lists.
6. It ships as the next 2.0 prerelease. The measurements of section 7 follow
   on the house, one step at a time; none blocks the build or the merge.

## 7. Hardware measurements

Each is a read, or one step of the owner's, and takes about a minute or less;
none blocks the build, and the build's default is stated. Writes need the
owner free (no TV session); reads are always allowed (`docs/handoff-2026-12-05.md`'s
rule). Raw logs stay under `build/` (gitignored); findings go to #613 as
comments. Coordinates, the controller's location and any address are never
recorded.

| # | What | How | Settles | Until then the build |
|---|---|---|---|---|
| RM1 | Scene status through a sync: a static scene, then a dynamic one; the statuses before, 10 s and 60 s into the stream, and after the stop; **and whether `light` events keep arriving for the area's lamps and the room's other lamps while a dynamic scene runs and after the stop, and whether the stop itself changes a scene's status** | the VM's box probe starts and stops a sync on the area; read-only GETs of `/scene` and the event recorder | whether the status survives a stream (RC7, 2.3 "never trust the status at the end"), and the event stream the word filter of 2.5 faces | trusts the capture, not the status at the end; the filter of 2.5 |
| RM2 | After the put-back's per-lamp PUT, does the scene go inactive within a second, and is a recall of it right after static again | one PUT, one GET | whether only a recall returns Hue to "that scene is on" ([assumed]; V11 says a per-lamp change ends a scene) | recalls |
| RM3 | A recall with `duration` on a lamp just out of the stream, its view equal to the scene: does the bridge send it, and does the fade start from the TV's last frame (the owner's eyes); **and for a `dynamic_palette` scene: does the recall honour `duration`** | the first restore of the beta that has this build; the same question as #602's AM14 for recalls | the visible fade of 2.8, and which rungs of the ladder in 2.4 ship (`restore.LADDER`) | as designed: one recall |
| RM4 | `recall.dimming` 50 on a scene whose lamps sit at different levels: every lamp at 50, or in proportion; **and on a dynamic scene** | one PUT, one GET of the lamps | the level row of 2.4 (DD6) and departure 6 | the row as written (flatten) |
| RM5 | After an absolute group brightness on a static scene, are per-lamp ratios kept; then a recall as designed and with `dimming`; **and does the grouped_light's `dimming.brightness` differ from the lamps' own mean when a lit lamp outside the scene is in the group (why 2.3 reads the lamps)** | two PUTs and the lamps' and the group's GETs | the same | the row as written |
| RM6 | A time-based `activate` with `duration` 3000: how long the room takes to settle (read at 5 s and 20 s; the 60 s transition is not waited for) | one PUT, two reads | DD7 | activate with no duration |
| RM7 | A room scene, then a zone scene over one lamp: the room's status; a lamp in two zones with a scene each; a zone over two rooms; **a dynamic scene running: the rate and shape of the light events per lamp** | three PUTs, GETs, the recorder | DD4, and the word filter of 2.5 | winner by `seq`, one recall each |
| RM8 | A Watch scene's recall and the sync's start within a second, and a Watch ALS scene (per-lamp targets) and the start: what the catalogue says at the area's active status and when `inactive` lands | the owner starts Watch once with the recorder on | RC12, RC13, RC66 | `busy` and the recall stamp |
| RM9 | A room sensor's reading with the TV on, at night and in bright content, **at the capture, at the film's last frame and after the film; whether the sync's own lamps push the end reading past 100 lux** | needs a sensor: a tester's bridge or a borrowed sensor; **the house has none** | the 100 and 400 lux thresholds (DD2) and the capture's reading of 2.6 | the constants of 2.6; the sun is the house's live path |
| RM10 | The controller's clock and zone offset, and the form of the project's latitude and longitude | the Lua command window of a dev build or a read from the Windows session; record only the form (decimal text, a sign, empty), never the values | the sun path (2.6) | the clock stand-in when the form is not as assumed |
| RM11 | A lamp that is off turned on by one body `{ on, brightness, mirek, duration 10000 }`: does the fade start from 0 (the owner's eyes), does a gradient strip take the mirek | one PUT on one lamp | the warm white (2.6, RC50) | as designed |
| RM12 | One read-only `GET /clip/v2/resource/geolocation`: its **keys only**, never a value: does it hold a sunset time or a day type | the VM, read-only | whether Hue's own sun data could replace the project's location (DD13) | not used |
| RM13 | The id kind of the followed room's variable 1000 and of `GetBoundProviderDevice` (`GetDevices` on each; its own example treats the return as an id, which supports reading it as a proxy id, [assumed]), what `C4:GetDeviceData(id, "manufacturer")` and `"model"` answer for a protocol id, **and the whole text of the Source Sync Modes row as it stands (3.4)** | a read from the Windows session or the dev loop | SL1, SC9, 3.4 | lookups by the id and its other ids |
| RM14 | (a) whether `C4:GetProjectItems("AGENTS")` lists the Advanced Lighting agent and its scenes with ids, and whether a `RegisterDeviceEvent` for Scene Activated is delivered; (b) one mixed scene (a Hue lamp and a dimmer) before a 20 s sync and after: its LED and Navigator state | (a) a read; (b) one owner step | OQ1, 2.7 | Hue members by state, no identification |
| RM15 | The house box's connections in Composer: exactly one input of the box has a connection? (SC20 changes the second output's behaviour: today the lowest input is taken silently) | a read from the Windows session before the install, or the reconcile's log line `connected: ...` once the beta runs | whether the house would lose its put-back target and `hdmiSource` | ships; the Status says `several HDMI connections` |
| RM16 | After the Update Driver in place: do the three new properties, the list's third item, the event Lights Put Back and the two variables appear without a controller reboot | a read from the Windows session, in Programming and on the bridge's properties | 2.8's [assumed] | assumes yes; the checklist step says what to do if not |

Parked, because each needs more than a minute or other hardware: a scene's
status after a bridge reboot; a lamp that is unreachable at a recall and
returns (does it catch up); two areas that share a lamp; a week of the
default fades.

## 8. Open questions for the owner

Each has the default the build uses unless he answers otherwise. Everything
else in this contract is decided (1.3).

| # | Question | Default |
|---|---|---|
| OQ1 | A mixed Control4 Advanced Lighting scene: restore its Hue lamps by state and leave its other loads to Control4 programming, with the event Lights Put Back as the hook, or have the driver activate the whole scene? The second needs a read first (RM14 (a)), is [assumed] possible and not documented, and would re-run loads that are already right | the Hue lamps only; never activate a scene from the driver |
| OQ2 | A word (a Control4 command; a Hue-side `on` flip or step on a lamp no dynamic scene animates; another scene becoming active) to any lamp of a recalled room or zone in the last 10 s of the sync, or while the lights wait (a Goodnight's off, a keypad press, programming started by Sync Stopped, the Hue app or a Hue switch), cancels the room-wide recall and the warm white. Right? It extends R8, which covers only the streamed lamp | yes |
| OQ3 | Does the warm white apply after music too? | no: after video, game and a stream whose mode is not known; music gives the lamp back off |
| OQ4 | A room or zone scene is recalled only when every lamp of it is a lamp of the sync's rooms; a whole-home scene never. A zone that also reaches other rooms is not recalled (the lamps of the sync get their own state). Right? | yes |
| OQ5 | A time-based scene comes back at the slot that is current when the film ends, with its own transition (minute-long), not the slot from before the film and not a 3 s fade | yes |
| OQ6 | A lamp that was off, whose room's own scene comes back in the same restore, goes back off (the room is lit by its scene) rather than warm white | yes |
| OQ7 | The fades: Lights Come Up Over 10 s, Lights Fade Away Over 5 s, Warm White Level 40 % (0 turns the warm white off). Tune after watching it once | 10, 5, 40 |
| OQ8 | Sources: a replacement that has another name is offered the old mode by where it is connected, and a stored mode whose device now looks like another (or like a twin of another) is held until a click; nothing is ever applied by itself. **The cost**: until the click, a replacement of a "Do not sync" source reads Automatic and can sync a source that bypasses the box (the dark watchdog, the re-seat, the cure's visible power-save). The alternative is OQ13 | yes, both; the cost accepted |
| OQ9 | A sync shorter than 90 s only puts each lamp back (no scene recall, no warm white), so an app start the driver stops, a hot-plug or a cure lights nothing. Right, and is 90 s the number? | yes, 90 s |
| OQ10 | The Watch look is the state before the sync, as #602 decided for the lamps (AC116): a Watch scene that dims the room a second before the film is what comes back, and an Evening that preceded Watch does not. The way to get it back is programming on Lights Put Back. The alternative is a per-group memory of the scene that stood for at least 30 s before the last recall, forgotten after 2 minutes, recalled instead (a new stamp in the scenes module; it would disagree with the lamps' capture, and in a mixed Advanced Lighting setup it would leave the Hue lamps in Evening and the dimmers in the Watch look). Which? | the Watch look |
| OQ11 | RD1's override and the warm white have two switches, both bridge-wide: Put each lamp back only (it also drops scene recall) and Warm White Level 0. A per-area switch (keyed by the entertainment area or the box's followed room), or knowing how the sync ended (Room Off against an input change), is not built; a bedroom film on a sleep timer ends at 02:00 and the scene or warm white comes on. Want one? | not built |
| OQ12 | "Bright" on a house with no Hue light sensor is the sun alone: an overcast, dim room reads bright, and a windowless room too (2.6). A dealer property `Room Light` (Automatic, Dim, Bright) would force the verdict. Want it? | not built |
| OQ13 | SC12's alternative: while an offer waits for a gone "Do not sync" entry, hold the unset replacement out of sync until the click (a mode applied to a device by itself, visibly, with the old entry still there). Want it? | no |

## 9. Out of scope

Each with its reason; none is needed by the build.

- **Identifying or activating a Control4 Advanced Lighting scene**, full ALS
  (`advanced_scene_support`: a `<capabilities>` change that is static on OS
  3.x and, by one SDK page, dynamic from 4.2.1, the pages disagree, 2.7),
  `RegisterDeviceEvent` on the agent: DD11, OQ1, RM14.
- **Counting non-Hue loads as light in "bright"**, by listening to other
  drivers' Light State variable (`C4:RegisterVariableListener` on a light_v2
  proxy is documented [verified: `LV2/30_Light_v2_variables/_0-HEADER.md`,
  `API/36_variable/_10-RegisterVariableListener.md`]): a new listener
  subsystem for an unproven gain.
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
- **Persisting captures across a driver reload** (PB10).
- **Hue's own `geolocation` resource and Director's geolocation service** for
  sunset: the first exists (its hourly update reached every stream,
  `docs/design.md` 1608) and is local, but its body is unseen, so it stays out
  until RM12 shows a sunset field; the second is a web service (RD5).
- **The reason for the stop beside `mode` in C5** (a guard stop or a Room Off,
  so that such a stop never gets warm white) and a per-area switch: OQ11.
- **A per-group memory of the scene before a Watch recall**, and **a `Room
  Light` property**: OQ10, OQ12.
- **A dealer property for the lux thresholds**: one house; they are constants
  until RM9.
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
[`status.md`](status.md).

Code read: `src/hue_bridge/bridge/entertainment.lua`, `scenes.lua`,
`hue_model.lua`, `motion.lua`, `motion_model.lua`, `groups.lua`,
`zone_lights.lua`, `syncboxes.lua`, `src/hue_bridge/driver.lua` and
`driver.xml`, `src/hue_light/driver.xml`, `src/hue_scene/driver.xml`,
`src/hue_syncbox/syncbox/sources.lua`, `follow.lua`, `av.lua`, `room.lua`,
`offers.lua`, `store.lua`, `link.lua`, `src/hue_syncbox/driver.lua`;
specs and fixtures `tests/spec/entertainment_spec.lua`, `scenes_spec.lua`,
`syncbox_sources_spec.lua`, `tests/fixtures/hue_resources.lua`,
`hue_motion.lua`, `ledger.lua`, `tests/helpers/fake_c4.lua`,
`tests/e2e/syncbox_e2e.lua`.

SDK reference (`~/c4-tools/reference/`, read, never copied):
`docs-driverworks-proxyprotocol-lightv2/source/includes/45_Light_V2_advanced_lighting_scene/`
(`_1.2-ADVANCEDSCENESUPPORT.md`, `_1.3-REDUCEDALSSUPPORT.md`,
`_2-Variables.md`, `_3-Events.md`, `_3.1-SCENEACTIVATED.md`,
`_3.5-SCENEINVOKED.md`, `_4-AsyncCommands.md`, `_4.3-ACTIVATESCENE.md`,
`_4.4-DEACTIVATESCENE.md`),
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
`.../27_scheduler_agent/_1-Overview.md`,
`.../32_serial_network_device/_4-GetBoundProviderDevice.md`,
`.../34_timer/_1-SetTimer.md`,
`.../36_variable/_1-AddVariable.md`, `_7-SetVariable.md`,
`_10-RegisterVariableListener.md`, `_12-ListofRoomVariables.md` (room
variable 1000; its id kind is not stated).

