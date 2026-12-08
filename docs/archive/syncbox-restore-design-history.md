# syncbox-restore-design: history

Sections moved out of [`syncbox-restore-design.md`](../syncbox-restore-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

### 1.3 What this contract decides where the research disagreed

Four research notes fed the first version of this contract (the Hue side, the
Control4 side, the code survey and the source lifecycle) and five fed the
amendment after the owner's answers (the Advanced Lighting agent from the open
web, from public code and from the local SDK, the ambient sensors and the sun,
and the box driver's triggers). Where they differed, or an owner rule left a
choice open, the choice is made here and carries its reason. A row marked
"retired" or "reversed" says what the owner's answers replaced. The owner's
questions are in section 8; every row below not repeated there is decided.

| # | Question | Decided | Why |
|---|---|---|---|
| DD1 | When is "bright" read: at the capture, or at the restore? | **The sun at the restore; for a sensor, the evidence of bright comes from the capture (taken before the film) and the reading at the restore can only veto.** Once per room per restore. | A film that crosses sunset must not be judged by a capture-time sun, so the sun is read when the room goes off. A sensor's reading at the restore is raised by the lamps' frozen last frame and the screen (a reading above 100 lux at that moment can be the sync's own light, [assumed], RM9; a Control4 sensor at a wall switch sees the same lamps), so "bright" rests on what the sensor read before the film, and a low reading at the restore (the room is dark now) still wins (2.6). |
| DD2 | Which sensor, and is it authoritative? | **A3's order: (1) a Control4 wall device's ambient sensor that the dealer bound to the sync box (DD24), one device; (2) the sun. Hue light sensors (a valid one in the lamp's room, and the outdoor Hue sensor, known by its model, SML002 or SML004 [verified: `docs/motion-hue-research.md` 85], each at its own threshold) are built and tested against fixtures but ship off, `daylight.USE_HUE_SENSORS = false` (OQ21); when on they sit between (1) and (2).** A usable sensor decides both ways, with a threshold above what a screen and its lamps produce; the sun decides when no sensor is usable or the capture took no sensor reading. A Hue sensor in no room that is not an outdoor model is ignored (when on). | Spill from a screen only adds light, so a low reading is trustworthy and the sun must not overrule a measurement of a shaded room; a high one proves bright only when taken before the stream (DD1). The owner named two sources, the Control4 sensors and, otherwise, the sun (A3). The Hue sensors are the project's earlier path; their 100 and 400 lux thresholds are [assumed] and unmeasured (the house has none, RM9), and one reading of a dim hallway room at noon would override the sun that A3 asked for, so they ship off until RM9 measures them. An unplaced indoor Hue sensor is not an outdoor sensor, and a threshold chosen for sunset would mislabel it (RC57, RC86). The house has no Hue light sensor and no sensor binding yet, so there the sun is the live path until the Windows session binds one wall device (6.5 step 7, RM18). |
| DD3 | Return to the scene when a person spoke as the room went off? | **No: a word to any lamp of the scene's scope, Control4's or Hue's, between `since` (the trigger less 10 s, never before the area first went active in the session) and the moment the restore sends, cancels the return of that scope** and the default (off or warm white) for the sync's scope. A Hue-side word is defined narrowly (2.5: an `on` flip, a step in brightness or colour on a lamp no dynamic or time-based scene is animating, another scene becoming active), never the animation of a dynamic scene and never our own echo or the burst of our own activation (DD26). One anchor serves both kinds: Hue-side words are buffered while any area is active, kept, holds an open session or has a restore waiting, so a Hue dimmer's Goodnight 6 s before the trigger counts as Control4's does. A word earlier than `since`, one made after a self-stop included, is overridden at the return (RD1, OQ2). | R8 already makes a command given as the sync ends the person's word for the streamed lamp; a Goodnight (Room Off programming that turns the room's lights off) reaches the room's other lamps at once and a whole-room return 3 s later would light a room the person just turned off (the research's EN4, K16: working-note labels; the primary text is R8 and AC60). The return only fills silence, and **Room Off programming that sets the lights is how a dealer keeps the room dark**; a dealer who wants the scene and more uses the event Lights Put Back (2.9). A dynamic scene animates its lamps all the time (`docs/edge-cases-hue.md` 93 [community]), so animation cannot be a word or RC7 could never recall. OQ2. |
| DD4 | Which overlapping active scenes are recalled? | **Per lamp one winner; the distinct winners are recalled, oldest activation first.** A schedule beats the slot scene it plays. | A second recall ends the first for shared lamps (V10, V11); recalling every active scene would stack fades. Overlapping active ordinary scenes were never measured (RM7). |
| DD5 | A room or zone scene that reaches beyond the sync's rooms, or the whole home? | **Recalled only when every lamp of its group is a lamp of the area or of the Hue room of one of the area's lamps; a whole-home scene is never recalled.** Such lamps get their own put-back. The same reach rule judges the Hue members of an Advanced Lighting scene (2.7); its other members are the dealer's and are not judged. | L58 (its #469 O4 note, `scene-tracking-design.md` O4): a scene belongs to its mapped room; a whole-house or multi-room override reaches rooms nobody was in. (L59 is the Scenes-view row and says nothing of rooms.) OQ4. |
| DD6 | The room was dimmed after the scene was recalled, and Hue still says the scene is active. | **One rule by level** (2.4): the scene's own mean level against the mean of the lamps' views over the scene's targets as of the capture. Within 5 points, recall as designed; further apart, recall at the lamps' level (`recall.dimming`), which flattens a scene whose lamps sat at different levels. | Hue keeps a scene active through a group dim (V11), so "active" does not mean "at the scene's look". `recall.dimming` sets every lamp to one level (#41) and whether it flattens or scales was never measured (RM4). A per-lamp PUT after the recall would keep the exact dim but ends the scene in Hue (V11), so it is a rung of the fallback ladder (2.4), off by default. |
| DD7 | A time-based scene was active. | **Activate it again** (the schedule, the slot that is current when the room goes off, its own transition), never the slot scene. | Recalling a slot scene stops the schedule (V11). The schedule is what the person had running; time went by. The 3 s fade is not available: `duration` on an activate was accepted, with unknown effect (V6, RM6). OQ5. |
| DD8 | Fade lengths. | **By end state**, two dealer properties on the bridge: Lights Come Up Over (default 10 s) for a put-back that ends on, Lights Fade Away Over (default 5 s) for one that ends off. `PUT_BACK_FADE_MS` (3000) is the module's fallback when the driver passes none. | "Like at the movies" is slower than a tap's 3 s; a fade is one `dynamics.duration` per PUT (D9). The owner tunes them after seeing it once. The times differ from the lamps' own Click Rate and bypass the proxy's default rate: departure 8. An Advanced Lighting activation takes no time from this driver: the scene fades at its own rates (departure 9). OQ7. |
| DD9 | Does an off lamp turn on warm white after every sync? | **Retired by A2: no exception for music.** When no scene covered the lamp (DD22), the room's light decides whatever the sync's mode was: bright, off; dim or dark, warm white; not at all when Warm White Level is 0. The sync's mode is not sent to the bridge. | The coordinator's carve-out ("after music the pre-sync state wins unchanged") is not in the owner's A2, which gives no exception, and a return that happens when the room goes off no longer has a sync to judge by. If the owner wants the exception back, the mode returns to the wire in one additive field (OQ3). |
| DD10 | A third value for After A Sync Ends. | **Put each lamp back only**: at the same triggers, each lamp that synced gets its own captured state with the new fade times; no Hue scene recall, no Advanced Lighting activation, no warm white; an off capture goes back off. Additive LIST item. | The dealer's escape from a room-wide override and from an activation that re-runs a scene; costs one list item. The two existing values keep their stored text, so the new item is named to differ from `Put the lights back` by more than a word. |
| DD11 | Does the bridge identify and activate a Control4 Advanced Lighting scene? | **Yes (A1, A2).** At a capture trigger the bridge finds the agent, reads which scenes are active and which hold a device, zone or room of the sync's lamps, and keeps the one that covers most of them (its id and name); at the return it checks both again and sends `ACTIVATE_SCENE`. The route is the research's (2.7, 5.12) and **every call is [assumed] on OS 3.4.3 until the probes AP1, AP4, AP5, AP9 and AP10 pass; until then nothing is read from the agent at a trigger (`als.ENABLED` gates the capture as well as the return); each call is guarded and bounded (DD29), a failure at the return puts the scene's Hue lamps back by their own captured state, and a failure at the capture leaves no fact, so the lamps take DD22's default.** Never `DEACTIVATE_SCENE`, never REST, a token, the cloud, full ALS or brute-force registration. A programming hook, the event Lights Put Back with two variables, is added. | The owner asked for it (A1, A2). The reasons the first version gave against activating (no documented way to learn the agent's id; the command's direction is ambiguous in the SDK; re-running loads that are already right; a Hue driver acting on other brands' loads) are answered by the research: a documented lookup call plus a file name that three unrelated projects and a 2017 listing show, a documented agent command sent to the agent itself, and the side effect accepted and written down (DD26). What stays unproven is that the agent accepts a third-party driver's calls on OS 3.4.3, which AP4 and AP9 measure. |
| DD12 | Is anything persisted? | **Yes, one record: the session's capture (2.3), bounded and validated** (reverses PB10 and the first version's DD12 for that record only), under one persisted key, `restore_session`, deleted through `PersistDeleteValue` when the session ends. Scene facts' rids, words, recall stamps, the ring and the trail stay memory only. | A session now lasts hours, from the room on to the room off, and this project is updated in place often; a reload in the middle would lose the return for the whole film where the old window was seconds. The record is applied only when the box's first hello does not say the room is off (2.3 "Keeping the capture"), so a backup restore brings back at most a capture the box contradicts at once. The SDK asks drivers not to persist runtime state that offers no benefit [verified: `FUND/24_persisting_driver_data/_1-PERSISTINGDRIVERDATA.md`; the benefit here is the return after a reload during a film]. Its Control4 content, an Advanced Lighting scene's id and name, follows SL13. OQ16. |
| DD13 | Where do sunrise and sunset come from, and how wide is the margin? | A **new bridge module `bridge/daylight.lua`**: sunrise and sunset from `C4:GetProjectProperty("Latitude")` and `("Longitude")`, worked out **in epoch seconds** (the owner's own Modern Forms `fan/sun.lua`, rewritten here: no time zone, no DST), read at every verdict (no cache). **Dark from 30 minutes before sunset to 30 minutes after sunrise (A3).** The Scheduler agent's `GET_SUNRISE_SUNSET` is an optional first source, switched on only after the probe AP6 passes, with the calculation as its fallback and cross-check. | Director derives sunrise and sunset from the project's location [verified: `FUND/28_api_specific_info/_1-GEOLOCATION.md`]. The SDK pages have no getter, but Snap One's own library asks the Scheduler agent for the day's times [verified: `~/c4-tools/drivers-common-public/global/lib.lua` 1565-1599, read only and never copied], local to Director and without internet; whether it answers on OS 3.4.3, and in which time convention, is AP6's. The calculation is confirmed on the house [house: `docs/status.md` of the Modern Forms project 140-150, its Night line; #584, #593] and agrees within three minutes of an independent method [house: that project's `sun_spec.lua`]. The retired `periods.lua` is not reused: it is sunset only, zone-dependent and carried the `type(C4)` bug of #593. Hue's own `geolocation` resource gives a sunset and no sunrise [community: aiohue model], so it cannot give "sunrise plus 30" (RM12). Director's geolocation service is a web service and is never used (RD5). |
| DD14 | Sources: hold or apply a stored mode on a double mismatch, or when twins make the match ambiguous? | **Hold it and offer one click** (3.2, SL3). | A silently wrong "Do not sync" or Game on an unrelated device costs more than one click. |
| DD15 | Offer a replacement by position when the name differs? | **Yes**, one click, never applied (3.2, SL5). | The house's own case, a new driver at the same place, is the common one. |
| DD16 | A sync that was only a blip (a Hue Sync app start the driver stops against an off plan (AD10, R3), a hot-plug, a cure). | **Retired by A4.** The return no longer depends on how long a stream ran: nothing is triggered by a stop, so `MIN_SYNC_S` (90 s) and the gate of 2.2 are removed. A blip inside a session is a self-stop and puts nothing back; a blip with no open session is #602's per-stop put-back (DD25). | A4 makes the room's power and the click the only triggers; the lamp of a blip with no session still goes back one by one, as in beta 8, and a blip in a session leaves the film's capture where it is. |
| DD17 | A Watch scene dims the room and the film starts within a second: which is "the scene before the sync"? | **The scene that was active when the room powered on, as of the first signal, not the Watch look (A2).** What Watch did a moment later is not in the capture (DD20). This reverses AC116 for an area with a session; an area with no open session keeps AC116 (DD25). | A2 says to capture what is active when the room powers on and to return to it. The Watch look comes back by itself only if programming recalls it (the event Lights Put Back, 2.9). |
| DD18 | A driver reload in the middle of a session or a sync: what is known? | **The persisted capture, when it validates (DD12, 2.3); otherwise a first-sight capture of the lamp's own state with no scene fact, as before.** | The lights resync before the scenes, so the catalogue is not synced at that moment and may name a scene recalled during the film (RC14); a wrong recall reaches the whole room. RC18, PB10. |
| DD19 | What starts a capture, and what starts the return? | **Four events from the box (A4): `room_on` and `user_enable` capture; `room_off` and `user_disable` return.** Nothing else does: not a film ending, not a stream starting or stopping by itself. `room_on` is an edge only from a state that was positively off. A Control4 Start, Stop or Toggle Sync from programming counts like the Navigator's click (the same act from a macro; **an extension of A4, which names only the Navigator: OQ18**); a stop that the driver issued itself (plan stop, cure, re-seat, guard) does not. **A `user_disable` returns while the room may still be on** (the person only turned the sync off and keeps watching): the lamps then go to the scene captured before the room powered on, not to the Watch look (DD17, DD20), which is what A4's "clicking to disable" says literally (OQ19). | A4 names the room's power and the Navigator's click. Programming's Start Sync is the usual last step of a Watch macro and its Stop Sync a Room Off macro's; downstream of the entry neither differs from a click (the same write, the same queue tag), so only a Control4 origin counts and the driver's own stops stay self-stops. The room's edges are the ones #603 already defines per wiring (5.8b). |
| DD20 | "The scene that is active when the room powers on" is read how? | **As of the first signal: the lamps' views from a short ring, the Hue scenes from a trail, both in bridge memory, and the Advanced Lighting scenes by one read made at once; all at the box's `at` less `LOOKBACK_S` (3 s) for a `room_on` or a programmed start, and at the press for a Navigator click (no lookback, and the "on its way" overlay of PB2 (b) applies).** | The room's first signal comes before anything the Watch macro does, but the bridge learns of it later (the followed room's state is settled for a second; the area goes active seconds after); reading "now" would capture Watch's own look. Hue's events give the history for free; the agent gives none, so its read must be quick (`ASOF_READ_MAX_S`) and an Advanced Lighting scene is captured only if it is in time and agrees with the lamps' views as of the trigger (2.7, DD29). A person who presses a scene and then the button wants that scene, hence no lookback at a click. |
| DD21 | What happens to the lamps when a sync stops by itself? | **Nothing, for an area with an open session: no put-back, no recall, no activation; the capture is kept, and the lamps hold the TV's last frame, as Hue leaves them, until the room goes off, someone clicks, or a person or an automation commands them.** A stream that returns takes its lamps again under the same capture. | A4 says a stop is no trigger. Hue ends a stream with no final state and the bridge writes none (H19, [code: `entertainment.lua` 10-25]), so the last frame stays [verified: #598 AF10]. This is the plain result of the owner's rule and the owner's eyes decide whether it is right (OQ14). The Hue Light devices kept the pre-sync state through the film (PB6b), so Control4 shows the room as it was. |
| DD22 | When no scene was active: what do the sync lights do? | **Every sync lamp that no scene covers, whether the capture says it was off or on: off when the room is bright (a bare off, the away fade), a warm white at Warm White Level (default 40 %) when it is dim or dark (A2, A3), the come-up fade; a lamp with no capture state gets nothing (PB4). A lamp's exact captured state comes back only under Put each lamp back only, and as the fallback of a scene return that failed; the constant `restore.EXACT_ON` (default `false`) would make a lamp captured on keep its exact state (OQ15).** | The first amendment read A2's "if none was active" as RD4's rule 3, "the lamp was off", and kept the exact state of a lamp that was on, asking OQ15. Both reviews of it found that A2's text, which is binding and overrides the contract where they differ, does not condition the default on the lamp having been off, and an open question's default must not contradict it; the exact state stays one constant away. The cost is named in OQ15: a lamp a person had on by hand, or whose scene a nudge ended in Hue (RC5), goes to the default after the film. |
| DD23 | How many captures, when is one replaced, and when is it dropped? | **One capture per area per session; the return consumes it.** A capture trigger (a `room_on` or a `user_enable`) while one is held: (a) a return is pending: it cancels the return and keeps the capture (a room bounce, or a click right after a disable); (b) else, **while nothing has streamed in the session and no lamp of the area streams, a `room_on` or a Navigator's `user_enable` replaces the capture** with a fresh one (A2's second moment: a scene recalled at 20:30 and a click at 21:00 captures that scene, not the one from 19:00, and a `room_on` whose film never started does not keep its capture for 14 h); a programmed `user_enable` keeps the held capture, logged (a Watch macro's last step must not capture the Watch look, DD17; OQ17 asks about the Navigator after a Watch macro); (c) **once any lamp has streamed, the capture is kept**, logged (a second one would take the film's frozen frame), until the age cap `SESSION_MAX_H` (14 h) lets a `room_on` replace it. A `user_enable` with the room off is a session with no room edge, closed by a click, the next `room_off` or the age cap. **Only a HELLO may drop a capture, never a STATE**: a hello that says the room is off drops a capture taken with the room `on` or `unknown` when no return is armed (a missed `room_off`: a missed edge never restores); it does not drop a capture taken with the room `off` (a click session: the hello says nothing new) and it never drops an armed return, which runs (2.2 step 3, 2.3). The capture stores `room_at` (`on`, `off`, `unknown`) for that. The return runs only if some lamp of the area streamed during the session. | A capture taken twice would take the film's frozen frame as the pre-state; one that nothing streamed under has no frozen frame, so replacing it gives A2's second capture moment its effect (the first amendment's never-replace made a click dead whenever a `room_on` had come first, and kept a stale capture for 14 h after a missed `room_off`); a Room Off in a room that never synced must light nothing, or every Room Off in a sync room would recall a scene; restoring from a missed edge could light a room at 03:00. A STATE carries the room's view too (5.7) and arrives within milliseconds of the `ROOM` event, before the return has run, so a rule that let it drop the capture would drop it in every normal Room Off. |
| DD24 | The Control4 ambient sensor. | **Optional, dealer-bound, read by the sync box driver:** a new consumer connection of class `AMBIENT_LEVEL` on the box, bound in Composer to the "Ambient Light Level (Source)" output of a wall dimmer or switch in the room; the box keeps the last reading, snapshots it at each trigger and judges it against the dealer property Ambient Bright From (default 50 of 255); **a bright reading counts however old (the device reports on change only, so silence is a steady room), a dim one only while it is younger than `DIM_TRUST_S` (6 h)**; the bridge combines it by DD1 and DD2. **One device can be bound (a connection takes one source). Unbound, a dim reading that old, or no reading since the bind: nothing changes and the sun decides.** | A3 asks for it. Nothing in the SDK documents a route, and the one that works was measured on this house's OS 3.4.3 by the owner's Modern Forms driver, which later withdrew its own use of it after it misbehaved (reports on change only, a zero first message, silence after a driver update) [house: that project's `docs/ambient-pause-design.md`, #233]. The safeguards of 5.8b answer each: the persisted source binding for the re-bind, the validation of #214, the first message and the dim-age rule, which is the one that answers a night reading that outlives the night (#233). It is an undocumented route (departure 10) and optional by A3. |
| DD25 | What if there is no session, or the box or the bridge is older? | **#602's per-stop put-back, unchanged.** An area is session-managed only while a bound box that names it has said `sessions` in its last HELLO or STATE and a capture is held; otherwise a stop puts the lamps back one by one as in beta 8 (no scene, no warm white, no Advanced Lighting). A new box with an old bridge and an old box with a new bridge therefore behave as before. **This is a stop acting as a trigger, which A4 says it is not, for the syncs with no session, and it is the reason for it: with no capture there is nothing to return to and the lamps would hold the TV's last frame for ever.** The flows are listed in RC137 and put to the owner as OQ20; the manual and the CHANGELOG say "a sync that stops by itself changes nothing" only **inside a session** (the room powered on, or a Navigator started the sync). | A stream nobody scoped (a Hue app start with the room off, an unbound "another app" stream) has no room events and must not freeze its lamps for ever. Additive messages are ignored by older peers (the existing C5 rule). |
| DD26 | What does the return by activation do? | **It re-runs the whole Advanced Lighting scene, and the manual says so:** every member is sent again (a dimmer changed during the film too), Is Invoked and Becomes Active fire again (programming bound to them runs again), the Hue members arrive as ordinary per-lamp commands (Hue ends any Hue scene over those lamps), and the scene fades at its own rates. The bridge knows its own burst: commands for the scene's lamps (a Hue Scene device's recall and `scene_word` included) in the window after the send are not words (2.5). **The bridge cannot see a person's word to a non-Hue member**: a Room Off programming that turns only Control4 dimmers off sends it nothing, so the activation can light them again. A dealer's Room Off normally turns the scene's Hue members off too, which is a word and cancels the return; where it does not, the manual says so and Put each lamp back only is the escape. Listening to the non-Hue members' Light State is out of scope (section 9). | `ACTIVATE_SCENE` always runs, even for a scene that is active [verified: `LV2/45_Light_V2_advanced_lighting_scene/_4.3-ACTIVATESCENE.md`]. The owner asked for the return (A1, A2); Put each lamp back only is the dealer's escape. |
| DD27 | Order and overlap of the returns. | **Per sync lamp one source: an Advanced Lighting scene that covers it, else a Hue scene, else its capture. Hue recalls go first, oldest first; the Advanced Lighting activation follows the last recall's answer, so a lamp that both cover ends in the agent's targets. Several active Advanced Lighting scenes: the one that covers most of the area's lamps, ties to the lowest id. A Hue scene that is a member of the chosen Advanced Lighting scene (through a Hue Scene device) is not recalled by itself.** | The agent offers no order of activation and no completion, so two activations would end in a list order; one recall per distinct Hue scene already followed DD4. |
| DD28 | How long does a return wait, and what does a dropped capture do to the lamps? | **A return waits for the area's stream to end, at most `RETURN_WAIT_MAX_S` (60 s) from its trigger, then `RESTORE_AFTER_S`; at 60 s it runs the tree for the lamps that do not stream, skips the others (Last Action says how many) and consumes the capture. A dropped capture (a hello that says off, the age cap, Forget Pairing, an area change) sends nothing and says so in Last Action** (2.2 step 5). | A stream that never ends after the room went off (the box offline, another app holding the area, a stuck guard hold) must not leave a return armed for 14 h, and a stop of a stream that returns later is no trigger. A drop is not one of A4's four moments, so the contract does not act on it; the lamps stay as the TV left them and the owner is told. A bare off to the lamps the capture says were off could never light a room and is the alternative of OQ22. |
| DD29 | How is the agent read, and what stops a wrong scene being captured? | **Nothing is read while `als.ENABLED` is false. When on: one `GET_SCENE_LIST` per trigger and `GET_SCENE` only for the active scenes that are not "(Toggle)" companions, at most `MAX_SCENE_READS` (8), their members cached per id and name for `MEMBERS_TTL_S` (1 h); a call is synchronous in the bridge's one Lua thread, so `CAPTURE_BUDGET_MS` (1500) is checked between calls, and a trigger after a call that took longer than `SLOW_MS` (1000) skips the agent for `SLOW_SKIP_S` (600). A scene becomes the Advanced Lighting fact only if (a) its sync-lamp members are not all off (an all-off look such as a Goodnight scene, which tracking reads active whenever the lamps are off, counts as none active) and (b) the targets of its comparable Hue members agree with those lamps' views as of `t_cap`; otherwise there is no fact and the log says why.** | `SendUIRequest` is synchronous and its latency unknown (AP4), and a capture runs at every `room_on`, music and bypass uses included. The read happens when the message arrives, a second or more after the first signal in the followed-room wiring (5.8b), when a Watch macro's own Advanced Lighting activation may already have run and tracking may report it active: (b) rejects that scene, whose targets are not the lamps' views before it. Tracking-based scenes read active without being invoked, and returning to an Off scene would fire Is Invoked and Becomes Active (lock doors, arm the alarm) at the end of every film: (a) rejects it, so A2's default applies instead. A false rejection costs only the default of DD22, never a wrong scene. |

### 1.4 What the two reviews of the answers' amendment changed

Two adversarial reviews read the contract and the research after the owner's
answers went in, one for literal fidelity to A1 to A4 and for the lifecycle,
one for accuracy and buildability against the code. Both found the same
blocking defect, a second blocking one and a third that held against the
owner's text; the rest are lifecycle and build defects. Each finding was
checked against the contract text, the code and the SDK before it was applied.

| Finding | The contract now |
|---|---|
| A STATE, which now carries `room`, dropped the capture within milliseconds of a `room_off`, before the return ran (both reviews) | only a HELLO may drop, never while a return is armed, never a capture taken with the room off; the capture stores `room_at`, an armed return is persisted, and a restart inside its wait runs it (DD23, 2.3, 5.7, 5.13) |
| A Navigator's click did nothing whenever a `room_on` had captured first, and a stale capture lived 14 h after a missed `room_off` | the capture is replaced while nothing has streamed, kept once a lamp has streamed or for a programmed start (DD23, OQ17) |
| A2's default was read for a lamp that was off only | every sync lamp that no scene covers (DD22, OQ15) |
| Two Hue sensor tiers sat between A3's two sources, on unmeasured thresholds | built and tested, shipped off (DD2, OQ21) |
| Programming's Start and Stop as triggers, a disable click returning while the room is on, and the syncs that keep beta 8's put-back were silent choices | kept as built; each is now an owner question (DD19, DD25, OQ18 to OQ20, RC137) |
| An unbounded wait for the stream to end; every drop path silent about the lamps | `RETURN_WAIT_MAX_S`; a table of the drops with nothing sent and Last Action saying so (DD28, 2.2 step 5, OQ22) |
| An empty ring and trail after any restart; `before_capture` without the ring it reads | one baseline view per lamp and one `from = 0` record per group, seeded at every resync; `view_at` passed in (2.3, 5.4, 5.5) |
| The agent read at every `room_on`, ungated, unbounded, with an "as of" it cannot give, and an Off scene captured as the scene before | gated by `als.ENABLED`, budgeted, cached; an all-off scene is none and the capture must agree with the lamps' views as of the trigger (DD29, 2.7) |
| Members mapped to lamps through registry proxy ids that are filled lazily | resolved through the same `proxy_of` the names module uses, cached, the nil case specified (5.6, 5.12) |
| The fallback row "membership from the project XML" had no code | deleted: an AP4 failure ends the read side (2.7) |
| The persistence record had no key, no delete, no bound on its size, and the wrong bridge id | key `restore_session`, `PersistDeleteValue`, scene facts stored once, the Hue bridge id (2.3, 5.5, 5.10) |
| The ambient route re-bound without its source binding, validated less than the owner's own driver did, and kept a dim reading for 12 h | persisted source binding, #214's validation, the dim-age rule, one device (DD24, 5.8b) |
| A second Advanced Lighting write in RM14, probes after the merge, the dev-loop `Run Lua` and the stubs unowned | AP10 and its gates, probes before the merge whenever the owner is free, `devtools.lua` and `git add -N` owned (6.1, 6.5, research 9) |

**Not changed, with the reason.** A fifth trigger at a source change (A4 names
four, and the click covers the person who wants a capture); a Light State
listener on the non-Hue members of an Advanced Lighting scene, to hear Room Off
programming that touches only them (a new subsystem for a case a dealer's Room
Off rarely produces; the limit is named in DD26 and the manual, section 9); a
property that excludes scenes by name (the all-off rule of DD29 covers the
known case, and a setting nobody will set is a cost, L74, L76); trimming the
working-note labels (they are pointers for the archive, the header says so,
and each row that uses one names its primary source).

## 5. Interfaces

Lua 5.1, tabs, `.luacheckrc`, busted, the fake C4 runtime
(`tests/helpers/fake_c4.lua`). Every new function is pcall-safe at its call
site in the driver, as `entertainment:protect` is. A builder changes only
the files 6.1 gives it; where an interface here and a builder's need
conflict, the builder stops and tells the coordinator.

### 5.0 Names and constants

| Name | Value | In | Meaning |
|---|---|---|---|
| `entertainment.WORD_KEEP_S` | 60 | entertainment | with no restore waiting and no open session, a word is forgotten after this many seconds (2.5) |
| `entertainment.HUE_REREAD_S` | 10 | entertainment | Hue's late re-read of a fade [verified: `docs/tap-stop-design.md` 236]; the own window of 2.5 is the answer plus `PUT_SETTLE_S` plus, for a fade, the fade plus this |
| `entertainment.UP_MS`, `AWAY_MS` | 10000, 5000 | entertainment | the defaults of the two fade properties; the driver passes them in `ctx.settings` when a property reads empty. Without a `ctx.settings` at all the module uses `PUT_BACK_FADE_MS` (3000) for both and builds no warm white |
| `entertainment.WARM_LEVEL` | 40 | entertainment | `Warm White Level (%)` default; 0 means never |
| `entertainment.PUT_BACK_FADE_MS` | 3000 | entertainment | unchanged; the fallback fade |
| `entertainment.LATE_COMMAND_S`, `LATE_KEEP`, `PUT_SETTLE_S`, `RESTORE_AFTER_S`, `RESTORE_UNBOUND_S`, `KEEP_CAP_S` | 10, 16, 3, 3, 12, 25 | entertainment | unchanged (`RESTORE_UNBOUND_S` and `KEEP_CAP_S` belong to the legacy put-back of DD25 only) |
| `entertainment.LAMPS_ONLY` | `"Put each lamp back only"` | entertainment | the third value; `AFTER_SYNC` lists `PUT_BACK`, `AS_HUE`, `LAMPS_ONLY` |
| `session.LOOKBACK_S` | 3 | session | the as-of lookback for a `room_on` or a programmed start (2.3, DD20); RM8 tunes it |
| `session.ACCEPT_PAST_S`, `ACCEPT_FUTURE_S` | 30, 5 | session | the window in which a trigger's `at` is accepted against the bridge's clock (2.3) |
| `session.DEDUP_S` | 5 | session | the same event for the same area within this many seconds is one (RC93), unless an event of the other kind (capture or return) for the area was accepted between them: a room bounce or a re-click is real (DD23 (a)) |
| `session.RING_KEEP_S`, `RING_MAX`, `RING_SPACING_S` | 30, 16, 5 | session | the lamp ring (2.3) |
| `session.TRAIL_MAX` | 4 | session | records per group in the scene trail (2.3) |
| `session.SESSION_MAX_H` | 14 | session | the age cap of a session (DD23) |
| `session.PERSIST_MAX` | 64 per area, 128 in all | session | lamps in the persisted record (2.3) |
| `session.RETURN_WAIT_MAX_S` | 60 | session | the longest a return waits for the area's stream to end before it runs for the lamps that do not stream (2.2 step 3, DD28) |
| `session.RETURN_RESUME_S` | 120 | session | an armed return older than this at the first resync after a restart is dropped, not run (2.3) |
| `session.SELF_STOP_SAY_S` | 30 | session | a self-stop is written to Last Action only after a stream that ran this long (2.9) |
| `restore.EXACT_ON` | `false` | restore | `true` would give a lamp captured on, with no covering scene, its exact state instead of DD22's default (OQ15) |
| `als.ENABLED` | `false` until the probes pass | als | the switch of 2.7 "Gating by the probes": while it is false nothing is read from the agent, at a capture or a return |
| `als.MATCH_TOL` | 20 | als | percentage points by which a scene's level for a Hue Light member may differ from the lamp's brightness as of `t_cap` and still agree (2.7 "The capture", step 5; tuned by AP5 and AP10) |
| `als.MAX_SCENE_READS`, `als.MEMBERS_TTL_S` | 8, 3600 | als | the most `GET_SCENE` calls one trigger makes, and how long a scene's members are cached by id and name (DD29) |
| `als.CAPTURE_BUDGET_MS`, `als.SLOW_MS`, `als.SLOW_SKIP_S` | 1500, 1000, 600 | als | the time after which a capture stops reading (checked between calls), the duration of a call after which the agent is skipped, and for how long (DD29) |
| `als.AGENT_C4I` | `"control4_agent_adv_lighting.c4i"` | als | the file name the lookup uses; [reported: S1, S2, S6, S8, S13] |
| `als.ASOF_READ_MAX_S` | 3 | als | the agent is read no later than this after `at` (2.3) |
| `als.BURST_S` | 5 | als | `ALS_BURST_S` of 2.5 and 2.7; AP9 and AP10 measure the burst. (`als.VERIFY_S` of the first version is gone: the shipped module reads nothing after an activation) |
| `restore.LEVEL_TOL` | 5 | restore | 2.4 |
| `restore.LADDER`, `REPEAT_AFTER_S` | `{ "recall" }`, 2 | restore | the ladder of 2.4 and its `repeat` delay |
| `restore.WARM_KELVIN`, `WARM_XY` | 2700, `{ x = 0.4599, y = 0.4106 }` | restore | 2.6 (one home for them: `restore`, not `entertainment`) |
| `daylight.ROOM_BRIGHT_LUX`, `OUTDOOR_BRIGHT_LUX` | 100, 400 | daylight | 2.6 (used only while `USE_HUE_SENSORS` is true) |
| `daylight.USE_HUE_SENSORS` | `false` until RM9 measures the thresholds | daylight | sources 2 and 3 of 2.6; false skips them, so A3's two sources are the Control4 sensor and the sun (DD2, OQ21) |
| `daylight.SUN_MARGIN_MIN` | 30 | daylight | 2.6, A3 (the first version had 60) |
| `daylight.STAND_IN` | sunrise 420, sunset 1140 (local minutes after midnight, 07:00 and 19:00) | daylight | 2.6 |
| `daylight.USE_AGENT`, `AGENT_DIFF_MIN` | `false` until AP6 passes, 10 | daylight | DD13: the Scheduler agent's times as the first source; the minutes by which agent and calculation may differ before one line says so (never the values) |
| `ambient.DIM_TRUST_S`, `BIND_SETTLE_MS`, `REBIND_MS` | 21600, 5000, 30000 | ambient | 5.8b: the age after which a dim reading is no verdict (a bright one is kept however old), the first message after a bind that is ignored, and the delay of the re-bind after late init. (`FRESH_S`, 12 h, of the first version is gone) |
| `ambient.BRIGHT_FROM` | 50 | ambient | the default of the box's property `Ambient Bright From` [assumed: the house profile's Bright Room value, the Modern Forms project's `ambient-pause-design.md`]; RM18 calibrates it |
| `hue_model.SCENE_TARGETS_MAX` | 48 | hue_model | 5.4 |
| `scenes.SEQ_KEEP_S`, `RECALL_ECHO_S` | 60, 5 | scenes | the age after which a recall stamp is dropped; the window in which a status that turns a scene active is taken to be this module's own recall (5.4) |

Removed from the first version: `restore.MIN_SYNC_S` (A4, DD16),
`daylight.NOON_SLACK_MIN` and `daylight.os_offset` (the sun is worked out in
epoch seconds).

### 5.1 `src/hue_bridge/bridge/restore.lua` (new, writer A)

The planner of 2.2 to 2.7: **pure** (no C4 call, no timer, no I/O, no clock
except `input.now`), deterministic (rid order, scenes by `seq` then rid). It
decides; the entertainment module executes. **It requires nothing from
`bridge.entertainment`**: `entertainment.lua` requires `bridge.restore`, and
Lua 5.1's `require` fails on a loop, so the shapes that live in
`entertainment` (`state_body`, `put_back_body`) are injected below. A spec may
pass the real `entertainment.state_body`. It does not talk to the agent: the
caller reads the agent's current answer (2.7 "The return", step 1) and passes
it in.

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
	after = "Put the lights back" | "Put each lamp back only",
	fade_ms = <PUT_BACK_FADE_MS>,                 -- used for up and away when settings is nil
	settings = { up_ms, away_ms, warm_level } | nil,   -- nil: no warm white, one fade; warm_level 0: never
	state_body = function(state, model, extras, duration_ms) -> body,   -- entertainment.state_body, injected
	lamps = { {                                   -- streamed in the session, not held elsewhere, rid order
		rid,
		cap = { on, brightness, x, y, mirek, color_mode, gradient, gradient_mode, effect },   -- the state as of the trigger
		body_of = function(duration_ms) -> body, word, kind, scene_rid | nil,   -- entertainment:put_back_body's result for this lamp (capture, late notes merged), with the given fade
		model = { has_color, has_cct, mirek_min, mirek_max, min_dim, online } | nil,
		room = <Hue room rid> | nil,
		scene = <Hue fact of 2.3> | nil,
		light = { bright, source, sensor } | nil,   -- the capture's sensor reading (2.6), nil when none; source may be "wall sensor"
		notes = { { at, word } ... },             -- the late notes in the window, oldest first
		reached = bool,                           -- PB13: a Hue-side word reached it since `since` (2.5)
		busy = bool,                              -- a light-queue PUT pending or in flight
	}, ... },
	scenes = { [scene rid] = S | false },         -- S below; false: the scene is gone
	als = { fact = <Advanced Lighting fact of 2.7>, ok = bool, why = <text> | nil,
	        scope = { [lamp rid] = true } } | nil,    -- ok: the caller's check of 2.7 step 1 (the agent answered, id and name match); scope: every lamp the scene's Hue members reach
	als_enabled = bool,                           -- `als.ENABLED`
	exact_on = bool,                              -- `restore.EXACT_ON`: a lamp captured on, no scene, gets step 4 instead of step 3 (OQ15)
	sync_scope = { [lamp rid] = true },           -- the area's lamps and the lamps of their Hue rooms
	blocked = function(set) -> bool,              -- a lamp of `set` is held or streamed by another area
	said = function(set) -> bool,                 -- 2.5: a word for any lamp of `set` since `since`
	bright = function(room_rid, pre) -> { bright = bool, source = text, sensor = bool } | nil,   -- pre: the first lamp's `light` of that room; the driver binds the box's `ambient` verdict
}
S = { exists = true, smart = bool, name, group_rid, group_type,
      scope = { set = { [rid] = true }, n, complete = bool, all = bool },
      targets = { rid, ... } | nil, level_design }
```

`plan`:

```lua
plan = {
	recalls = { {                                 -- Hue scenes, oldest first; overlapping ones are chained by the caller
		scene, kind = "scene" | "smart", action, duration_ms | nil, brightness | nil,
		name, group_rid,
		lamps = { rid, ... },                     -- the area's covered lamps
		repeat_after_s = <number> | nil,          -- the ladder's `repeat` rung (2.4), nil when not in restore.LADDER
		after_puts = { { rid, body }, ... } | nil,     -- the ladder's last rung, nil when not in restore.LADDER
		fallback = { { rid, body }, ... },        -- sent when it answers "failed", or cannot start
	}, ... },
	activations = { {                             -- at most one (DD27); after the last recall's answer
		id, name,
		lamps = { rid, ... },                     -- the area's lamps it covers
		fallback = { { rid, body }, ... },        -- sent when the call errors or is refused after the plan
	} },
	late_scenes = { { scene, lamps = { rid... }, fallback = { { rid, body }, ... } }, ... },   -- PB11's recall again, as today
	puts = { { rid, body, kind = "before" | "late" | "warm" | "off",
	           why = nil | "bright" | "word" | "scene" | "warm_off" | "lamps_only" }, ... },
	skipped = { { rid, scene = bool, why = <text> }, ... },
	report = { recalled = { { name, kind, group_rid, lamps = n, level = n | nil }, ... },
	           activated = { name, lamps = n, others = n | nil } | nil, before = n, late = n,
	           off = { n, bright = n, word = n, scene = n, source = <text|nil> },
	           warm = { n, source = <text|nil> }, notes = { <text>, ... } },
}
```

Rules the planner implements (each is a spec): the tree of 2.2; the eligibility
of 2.4 in full for Hue scenes, with `skipped` carrying the text of 2.9 for each
refusal (`a command came as the room went off`, `another sync holds a lamp of
it`, `it reaches beyond the sync's rooms`, `the scene is gone`, `a whole-home
scene`); **the Advanced Lighting rules of 2.7**: covered only when `als_enabled`
and `als.ok`, every lamp of `als.scope` is in `sync_scope`, nothing said a word
for `als.scope`, none of it is blocked, After A Sync Ends is not `LAMPS_ONLY`;
a Hue scene that the fact lists in `hue_scenes` is not recalled (DD27); a
refusal makes the fact's lamps uncovered and gives them `fallback` puts; the
level row of 2.4; the ladder's rungs from `restore.LADDER`; **rule 3 of 2.2 for
every uncovered lamp that has a capture state, whether the capture says on or
off (DD22), and rule 4 only under `after = LAMPS_ONLY`, for a lamp captured on
when `exact_on`, for the fallback, and for a lamp whose own late field notes
merge over its capture (`body_of`'s kind `late`: step 1 of 2.2, RC33, the
person's last word for that lamp)**; rule 3's order and
the warm body of 2.6 (`warm_level` 0 is a bare off); the fades of 2.8 by end
state (an off body gets `away_ms`, any other gets `up_ms`); `bright` is asked
at most once per room; a lamp with `reached` or `busy` is a word for each scope
holding it and is itself skipped (no entry in `puts`); a lamp whose model says
`online == false` gets no PUT (RC28); every `body` is built by
`input.state_body` or by the lamp's `body_of`. There is no length of sync and
no sync mode in the input (A4, DD9).

### 5.2 `src/hue_bridge/bridge/daylight.lua` (new, writer B)

Pure apart from `get_property`, `now` and `ask_agent`, all injected. The solar
part is the owner's own `fan/sun.lua` of the Modern Forms driver
(`~/projects/c4-modernforms-driver/src/modernforms_fan/fan/sun.lua` and its
spec `tests/spec/sun_spec.lua`: Apache-2.0, NOAA's public formulas, no Snap One
code), rewritten here under a header that cites its origin; the coordinator
copies both into `build/restore-ref/` (gitignored) before writer B starts. The
retired `periods.lua` is not the reference (DD13).

```lua
local daylight = require("bridge.daylight")
daylight.location(lat_text, lon_text) -> lat, lon | nil, reason     -- plain decimal text, ranges; 0 and 0 is unset
daylight.events(lat, lon, epoch) -> sorted { { at = <epoch s>, kind = "rise" | "set" }, ... }
daylight.bright(lat, lon, epoch, lag_s, lead_s) -> bright, next_change | nil, polar | nil
        -- bright when some sunrise + lag_s <= epoch < the sunset after it - lead_s; a day on which
        -- sunrise + lag_s is not before sunset - lead_s has no window and reads dark (RC96);
        -- polar day is bright, polar night dark, by the sun's altitude where events are missing
local d = daylight.new{ get_property = fn(name) -> string | nil,    -- default C4:GetProjectProperty
                        now = fn() -> epoch seconds,                -- default os.time
                        ask_agent = fn(day, month, year) -> xml | nil,   -- the Scheduler agent's GET_SUNRISE_SUNSET (DD13); nil: not used
                        log = common.log }
d:sun(t) -> { bright = bool, source = "sun" | "clock", polar = nil | "day" | "night" }
d:verdict{ phase = "capture" | "return", ambient = "bright" | "dim" | nil,
           room_lux = n | nil, out_lux = n | nil,
           pre = { bright, source, sensor } | nil, now = t | nil }
        -> { bright = bool, source = "wall sensor" | "light sensor" | "outdoor sensor" | "sun" | "clock", sensor = bool }
```

`verdict` follows 2.6: `ambient` first, then `room_lux`, then `out_lux`, then the
sun; **`room_lux` and `out_lux` are ignored while `daylight.USE_HUE_SENSORS` is
false (the shipped value)**, so A3's two sources are `ambient` and the sun, and
the Hue branch is tested with the constant set true in the spec. At the `capture` phase a sensor's own reading is the answer (bright at or
above its threshold) and the answer is stored as `cap.light` when a sensor
gave it; at the `return` phase a reading below the threshold is dim, one at or
above it is bright only when `pre` says bright, dim when `pre` says dim, and
the next source down's when `pre` is nil; `sensor` is true when the answer
rested on a sensor. `ambient` is already a verdict of the box (5.8b), so it is
taken as bright or dim as given.

`d:sun` reads `Latitude` and `Longitude` through `C4:GetProjectProperty` **at
every call, with no cache** (decimal degrees as text; both spellings' cases are
tried, as the retired module did [assumed: the form; the fake runtime says so,
`tests/helpers/fake_c4.lua` 664-676; RM10 is settled for the house: the
location is readable]), uses `daylight.bright(..., SUN_MARGIN_MIN * 60,
SUN_MARGIN_MIN * 60)` on the controller's epoch seconds, and falls back to
`STAND_IN` by the local clock (`os.date("*t")` minutes after midnight, with the
same margins) and `source = "clock"` for an unset, unparsable or out-of-range
location, 0 and 0, or a clock before 2020. **When `daylight.USE_AGENT` is true
and `ask_agent` is given** (DD13, after AP6), `d:sun` first asks it for the
day's sunrise and sunset (the reply's `sunrise` and `sunset` elements, each
with an `hour` and a `minute`, in the convention AP6 shows) and, when the
answer is sensible (a sunrise before a sunset), uses those with the margins; it
still runs the calculation, and when the two differ by more than
`AGENT_DIFF_MIN` one log line says so (no value); an unusable agent answer
falls back to the calculation. The module **never logs** a coordinate or a time
of sunrise or sunset, and no text it returns holds one.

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
nothing. It is the Hue sensors' path of 2.6, which A3 does not name and
which ships off (`USE_HUE_SENSORS`, DD2, OQ21); the method is built and
specified so that RM9 can switch it on: a bridge with no light sensor (the house's) gets empty `rooms`
and `outdoor` and the verdict falls through to the sun.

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

A cut list reads as unknown everywhere (2.3, RC11, RC88): `before_capture` puts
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

- **Activation order and the trail.** `scenes.seq` (a counter) and
  `scenes.active_seq[rid]`: stamped when a status item or state item makes a
  scene active that was not, when a recall or activate is sent (any scene,
  registered or not), and at a full resync for the scenes already active
  (ordinary ones in the order of their `last_recall`, the later first stamped
  higher; a time-based scene with no order known is stamped 0). Cleared when a
  scene goes inactive or is deleted. `scenes.recalled[rid] = { at, action }`
  records the recalls this module sent, dropped after `SEQ_KEEP_S`. **The
  trail (2.3)** is kept beside them, one `session.trail_new()` per group
  (5.13), a record added at each of those moments and closed (`to`) when the
  scene goes inactive or is deleted, so that `scenes:before_capture` can say
  which scene was active over a group as of a moment [code: the hook points are
  `scenes.lua` 1899-1901, 1979-1981 and 2308-2386]; it holds records only for
  groups that hold a lamp of an area whose box reports sessions.
- **`scenes:before_capture(lamps, t_cap, busy, overlay, view_at)` → `facts,
  notes`** (formerly `before_sync`): 2.3, one fact per lamp that has one (never
  asked for a first-sight capture), as of `t_cap`; `busy` and `overlay` apply
  only for a Navigator's press (2.3 step 4); `notes` a list of text for the log
  (`skipped: whole-home scene`, `dropped: a command is on its way`, ...). It
  uses the trail, `group_lamps` (with its own `memo` table, one per call), the
  stamps above and `scenes:slot_scene`; `level_now` is the mean of
  `brightness` over the fact's `targets` whose view **as of `t_cap`** is on,
  not `group_level` and not the model's present view. **The ring belongs to the
  entertainment module and the scenes module has its own context
  (`module_ctx()`, [code: `src/hue_bridge/driver.lua` 2942]), so the ring
  arrives as the argument `view_at(rid, t)`**, which the driver binds to
  `entertainment:view_at` in the `scene_before` wiring of 5.5; a nil `view_at`
  reads as "unknown" and gives `level_now` nil. It reads `self.ctx.now()`. The
  trail and the scene stamps are seeded at every full resync (2.3).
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

Everything new is additive; **with none of the new `ctx` fields, or with no
session-managed area, the module behaves as today** (its 133 specs keep passing,
except where a spec asserts a fade that a ctx now supplies, and
`entertainment_spec.lua` 273, which asserts that `AFTER_SYNC` is exactly two
items: writer E edits that one line to three). The session rules, ring and
trail live in `bridge/session.lua` (5.13, writer L), the agent in `bridge/als.lua`
(5.12, writer K); this module wires them and executes the plan.

`ctx` fields (all optional):

| Field | Meaning |
|---|---|
| `session(area_id)` → `{ managed = bool, room = "on" / "off" / "unknown" / nil }` | whether a bound box that names the area said `sessions` (DD25), and the room it last reported (5.7); absent: no area is managed and the module is #602's. The box's ambient verdict arrives with each event, in `info.ambient` |
| `scene_before(lamps, t_cap, busy, overlay)` → `{ [rid] = fact }` | 2.3, called at a capture trigger for the area's lamps together, never for a first-sight capture; `busy` is `function(rid) -> bool` over the module's own in-flight sources and counts only for a Navigator's press. The driver's closure binds `view_at` (below) as the fifth argument of `scenes:before_capture` (5.4) |
| `view_at(rid, t)` → the lamp's view as of `t` | 2.3's ring (kept by this module: `lamp_changed` feeds it) |
| `scene_now(scene_rid)` → `S` or nil | at the return, for each fact's scene |
| `recall_scene(rid, opts, done)` → bool | 5.4's `recall_by_rid` |
| `als_capture(area, lamps, at, t_cap)` → `fact` or nil, `note` | 2.7 "The capture": does nothing while `als.ENABLED` is false; looks the agent up and reads it at once within the budget; passes `{ at, t_cap, view_at = function(rid) return <this module's view_at(rid, t_cap)> end }` to `als:capture` for the agreement check of 2.7 step 5; never raises |
| `als_check(fact)` → `ok, why, scope` | 2.7 "The return" step 1 and the reach scope: the agent still answers, id and name match; `scope` is every lamp the scene's Hue members reach |
| `als_activate(fact, done)` → bool | sends `ACTIVATE_SCENE` once, marks the scene's lamps own for `als.BURST_S` (this module's `self.own`, and the window `asked` and `scene_word` consult), calls `done("ok")` when sent or `done("failed", text)`; it reads nothing afterwards |
| `bright(room_rid, pre, ambient, phase)` → `{ bright, source, sensor }` | the driver composes the box's `ambient`, `motion:light_levels()` and `daylight:verdict` (5.2); called at the capture (`phase` "capture", no `pre`) and at the return (`phase` "return", with the capture's `light`) |
| `dynamic_over(lamp_rid)` → bool | 5.4: a dynamic or time-based scene animates the lamp |
| `settings()` → `{ up_ms, away_ms, warm_level }` | the three dealer properties, read when the restore runs |
| `room_lamps(lamp_rid)` → `room_rid, set` or nil | the lamp's Hue room and its lamps |
| `persist_get(key)`, `persist_set(key, value)`, **`persist_delete(key)`** | the module context's own [code: `src/hue_bridge/driver.lua` 637-638]; the session record of 2.3 under `restore_session`. **`persist_delete` is new** (the coordinator adds it to this context, calling `C4:PersistDeleteValue`): persisting an empty value does not remove a key [verified: `API/26.5_persistence/_4-PersistSetValue.md`], and the end of a session must remove the record. A nil `persist_delete` makes the module write a tombstone `{}` instead, which the loader treats as no record |
| `on_restored(area, count, how, detail)` | as today (called once per restore with `count > 0`), gains a fourth argument, `plan.report`, and moves from "when the sends were issued" to "when the decision is complete" (2.4); with no recall in the plan the two moments are the same as today |
| `on_decided(area, result, detail)` | new: called once per return decision when it is complete, **including a decision with `count == 0`**; `result` is `restored`, `yielded` or `nothing` (2.9); it is what writes `Last Put-Back`, sets the variables and fires the event |
| `on_held(area, text)` | new: called when the held state of an area changes (a capture taken, dropped or consumed): writes `Held Room State` (2.9) |

New entry points, called by the driver (5.6) after `session.accept` (5.13) has
passed a message from the box:

```lua
entertainment:session_event(area_id, event, info)   -- event: "room_on" | "room_off" | "user_enable" | "user_disable"; info: { at = <epoch ms>, via, seq, ambient }
entertainment:session_hello(area_id, room)          -- the box's HELLO (never a STATE) said room "on" | "off" | "unknown": the reconcile of DD23, `session.reconcile` with the armed flag
entertainment:session_text(area_id)                 -- the line of `Held Room State`
```

Changes:

- **A capture at a trigger** (2.2, 2.3). `session_event` with a capture event
  for an area that `ctx.session` calls managed takes the capture for every lamp
  of the area at once: the view as of `t_cap` from the ring (`view_at`), the
  Hue facts from `ctx.scene_before`, the Advanced Lighting fact from
  `ctx.als_capture`, `cap.light` from `ctx.bright(room, nil, info.ambient,
  "capture")` for each lamp's room, `cap.source = "session"`, `streamed =
  false`, `self.sessions[area.id] = { at, trigger, room_at, ambient,
  started = nil, als, armed = nil }`, and persists the record. For a trigger
  while a capture is held it asks `session.on_capture(held, pending, age_h,
  event, via, streamed)` (5.13), which answers `capture`, `ignore`,
  `cancel_return` or `replace` by DD23 (a pending return first; then, with
  nothing streamed and no lamp streaming, a `room_on` or a Navigator's
  `user_enable` replaces and a programmed one is ignored; with a lamp streamed,
  ignore unless a `room_on` finds the age cap passed), and acts on the answer,
  logging it. `keep_lamps` and `lamp_mode`'s own capture at the area's
  start **take no new capture for a lamp that already holds a session capture**
  (they mark it `streamed = true` and record `self.sessions[area.id].started`
  the first time the area goes active, which is the floor of `since`); for a
  lamp with none (an area with no open session, a lamp added since) they
  capture as today, and a first-sight capture takes no scene fact and no
  `light` (DD18, RC18).
- **A stop of a session-managed area** (`transition(area, false)` with an open
  session) **neither calls `start_restore` nor drops the capture** (DD21): it
  records the stop, tells `on_held`/Last Action the one self-stop line of 2.9,
  and returns. `covered()` counts an open session, so `prune` and `lamp_mode`
  do not drop the capture at the first self-stop. A stream that returns
  continues the session. An area with no open session, or one that is not
  managed, takes today's path (`start_restore`, DD25).
- **A return at a trigger.** `session_event` with a restore event, for an area
  with an open session, builds the same `restores[area.id]` record as
  `start_restore` does, with `stopped_at` = the trigger's `at` in seconds and
  `since` as 2.1, and reuses `check_restores` and its wait (no lamp of the area
  streams, **at most `RETURN_WAIT_MAX_S` from the trigger**, then
  `RESTORE_AFTER_S`); it persists `return_armed_at` when it arms; with no lamp
  that streamed in the session, it drops the capture silently (2.2, step 4). A
  capture trigger while a return is pending cancels it (`cancel_restore`,
  DD23). `put_lamps_back` runs as 2.2 says, consumes the capture and deletes
  the persisted record (`ctx.persist_delete`). **`session_hello(area_id,
  room)`** (a HELLO only) calls `session.reconcile(record, room, now_s)`: with a
  return armed (within `RETURN_RESUME_S`) it runs it (`room` `off` confirms a
  missed edge, the return is the answer), else a hello of `off` over a capture taken with the room `on`
  or `unknown` drops it (2.2 step 5: nothing sent, Last Action says so), and
  anything else keeps it. A STATE reaches this module in no way: the box's
  `room` view is read by `ctx.session` for text only.
- **The ring and the trail.** `lamp_changed` adds each view to the lamp's
  ring (`session.ring_new`, 5.13) for every lamp the bridge models while a
  bound box reports sessions (not only the lamps of an area: a scene's scope
  and a zone reach other lamps), at most once per `RING_SPACING_S` while
  `ctx.dynamic_over(rid)`; **it seeds one baseline view per lamp, stamped time
  0, at the first resync after a start, at every full resync and when a box
  first reports sessions** (2.3), and `view_at(rid, t)` answers by the rule of
  2.3 (newest at or before `t`, else the oldest, else the model's present view);
  the scenes module keeps the trail (5.4) and seeds it the same way.
- **Words** (2.5). `self.words[rid]`, `self.own[rid]`, `self.recalled_until`;
  `asked` records every word it is told about for every lamp, whatever the
  word, `how` or the lamp's state or capture, before its existing logic.
  `lamp_changed` records a Hue-side word (`how = "hue"`) for a lamp that is not
  streaming (a held lamp that never streamed included, which today it ignores,
  1161) **while any area is active, kept, holds an open session or has a
  restore waiting**, when the change is an `on` flip, or touches the view and
  `ctx.dynamic_over(rid)` is not true; and it is not inside the lamp's own
  window (`self.own`, `self.recalled_until`: from the send until the answer
  plus `PUT_SETTLE_S` plus, for a fade, the fade plus `HUE_REREAD_S`; and for
  the scene's lamps from an Advanced Lighting `ACTIVATE_SCENE` until
  `als.BURST_S`). **`cap.reached` is re-anchored for a session**: only words at
  or after `since` count (the stream-end anchor of PB13 goes, TR7), so that a
  Hue automation hours after a self-stop does not drop the lamp's return; the
  same filter applies, so a lamp with no running scene keeps today's rule for
  an area with no session. `entertainment:scene_word(lamps, scene)` records a
  word (`how = "hue_scene"`) for each lamp of a scene's group that is not the
  lamp's own captured scene. `self.own[rid]` is stamped from `e:sending` and
  `e:sent` for a body this module queued, tracked by a mark `send_back` sets,
  not at the queueing (the light queue paces the PUT). Words are pruned by age
  against the oldest `since` any waiting restore or open session could need;
  with none, by `WORD_KEEP_S`. `e:said(set, since)` is true when any lamp of
  `set` has a word at or after `since`; the restore passes `since` = the later
  of the trigger's `at` less `LATE_COMMAND_S` and `self.sessions[area.id].started`
  (for an area with no session, today's anchor).
- **`put_lamps_back`** becomes: gather the lamps as today (held elsewhere,
  streaming, no capture: skipped, `self.pre[rid]` dropped as today); read the
  agent for the Advanced Lighting fact (`ctx.als_check`); build `restore.plan`'s
  input (`state_body` and each lamp's `body_of` injected, the lamps' `light`,
  `als`, `bright` bound to the box's `ambient` at the return); call it; execute.
- **Execution.** `puts` through `send_back`; `late_scenes` through
  `recall_again` as today (a plain recall, no fade, a person's command);
  each `recalls` entry through `ctx.recall_scene(scene, { action, duration =
  duration_ms, brightness }, done)`, chained when scopes overlap; `done` as
  2.4; a recall that cannot start (`false`) sends its `fallback` at once;
  `self.recalled_until` is set for its scope's lamps; **the `activations`
  entry goes through `ctx.als_activate(fact, done)` after the last recall's
  answer** (DD27): `"failed"` or a `false` return sends its `fallback`. A lamp
  covered by a recall or an activation gets no PUT, except the ladder's
  `after_puts` and the fallback. **Every deferred send (a chained recall, a
  `repeat`, `after_puts`, the activation, a fallback) is checked again when it
  goes** (2.4, "Deferred sends"): `is_streaming`, `held_active`, `busy`, and
  `e:said({ lamp }, T0)` for the lamp, each skipped lamp logged; a chained
  recall and the activation ask `e:said(scope, T0)` first.
- **Reporting.** The restore's Last Action text and `Last Put-Back` are written
  once through `on_restored` and `on_decided` when the decision is complete
  (every recall answered or timed out, the activation sent, every follow-up
  issued or skipped); `count` counts lamps put back by a PUT or covered by a
  recall or an activation. `how` is `scene` when only recalls and activations
  were sent, today's `before`, `late` or `mixed` when per-lamp puts of those
  kinds were, and **nil for a warm-white or bare-off PUT**: those are described
  by `detail`'s pieces only (`RESTORED_HOW` gains only `scene`; a nil `how`
  prints no clause, as `restored_text` does today).
- **`after_sync()`**: `AS_HUE` takes no capture and drops any held (a session
  that exists is dropped, DD23) as before; `PUT_BACK` and `LAMPS_ONLY` put
  back, the latter with `plan.after = LAMPS_ONLY`.
- **Texts.** `entertainment.restored_text(area, count, how, detail)`: the
  pieces of 2.9 from `detail` (`plan.report`), joined by `; `, after the
  existing `(N lamps` or alone when only a scene was recalled; with no
  `detail` the output is byte-for-byte today's. `entertainment.RESTORED_HOW`
  gains `scene = "the scene from before the sync"`. A new
  `entertainment.short_text(area, detail)` builds the 75-character line of
  `Last Put-Back`, and `entertainment.held_text(area, session)` the line of
  `Held Room State`.

### 5.6 Bridge `driver.lua` and `driver.xml` (coordinator)

**`driver.lua`.** Everything is wired inside `new_entertainment()` (6
upvalues; `OnDriverLateInit` already has 44 of the 50 allowed, so nothing new
is captured there, `docs/driver-locals-design.md`): `session` from
`state.syncboxes:session_of` (5.7); `scene_before`, `scene_now` and
`dynamic_over` from `state.scenes`; `recall_scene` to
`state.scenes:recall_by_rid`; `als_capture`, `als_check` and `als_activate`
from one lazily created `als.new{ member_of = ... }` (5.12), whose `member_of`
reads the bridge's own registry of its child devices (lights, zone lights, Hue
Scene devices) by proxy id and protocol id (the same source as `Lights
Report`), **resolves a child that has no `proxy_id` yet through the same
`proxy_of` the names context uses [code: `driver.lua` 2986-2989,
`C4:GetBoundConsumerDevices(device_id, 5001)`], caching the answer** (the
registry fills `proxy_id` lazily: `lights.lua` 418 returns the entry's field
only, and `names.lua` 334-344 and `devtools.lua` 466-480 fill it on demand),
and uses `state.scenes:group_lamps(room, memo)` for what a zone, room or Hue
Scene device reaches; the `scene_before` closure binds the entertainment
module's `view_at` into `before_capture`'s fifth argument; `persist_delete`
(`C4:PersistDeleteValue`) joins the entertainment context's `persist_get` and
`persist_set`; `bright` from the
box's `ambient` verdict, `state.motion:light_levels()` and a lazily created
`daylight.new{ ask_agent = ... }` (5.2); `settings` from the three properties
(clamped to their ranges, `Warm White Level` 0 to 100); `room_lamps` from
`state.lights:hue_room_of(state.lights.models[rid])` and
`state.scenes:group_lamps(room, memo)` (the bridge driver has no
`state.groups`; the lights module owns `groups`, and `group_lamps` needs its
`memo` table); `after_sync` returns the three values; `on_restored` writes
Last Action; `on_decided` writes `Last Put-Back`, sets the variables with
`C4:SetVariable` and fires `C4:FireEventByID(3)`; `on_held` writes `Held Room
State`. The scenes module's `ctx.scene_activated` is passed to
`entertainment:scene_word` with the scene's lamps. **The new command
`HUE_SYNCBOX_ROOM`** is handled through the dispatcher beside the hello and
state commands: `state.syncboxes:room_event(...)` checks it, with `session.accept`'s timing
rules (5.7, 5.13), and `entertainment:session_event` acts; the
hello handler, **and not the state handler**, also calls
`entertainment:session_hello(area_id, room)` (DD23: a STATE carries the room's
view and drops nothing). It is **not** in `EARLY_QUEUED` [code: `src/hue_bridge/driver.lua`
2272-2273]: before late init it is dropped with a warn (a capture needs live
state anyway; a restore trigger that early has no capture to restore from).
The two switches, `als.ENABLED` and `daylight.USE_AGENT`, are constants of
their modules that the coordinator flips when the probes pass (2.7), not
properties.

**Two changes to existing handlers.** (1) In `HUE_DIM` (`driver.lua` 2020-2050)
the `is_streaming` check returns at 2029 before `note_asked(rid, nil)` at
2040, whereas `HUE_SET` notes first (1983): a hold given to a streaming lamp
as the room goes off is therefore no word today. The coordinator moves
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
- two read-only properties, `Last Put-Back` and `Held Room State`;
- the event `Lights Put Back`, id 3, `sort_order` 3, description "When NAME
  has finished putting the lights back after a sync";
- **no `<capabilities>` change**, so no Director restart or controller reboot
  for a capability (L82). The build is installed by Update Driver in place;
  that the new event, variables, rows and list item appear without a reboot is
  [assumed] (2.8, RM16).

### 5.7 The box's room and click events, on the wire and on the bridge's side (writer H)

The box tells the bridge about the room's power and the Navigator's click
(DD19) so that the capture and the return happen at those moments. Every
addition is **additive** to C5: an older peer ignores what it does not know.

- **The new message `HUE_SYNCBOX_ROOM`**, box to bridge, through the same link
  as HELLO, STATE and STOP_AREA ([code: `syncbox/link.lua` header 11-21,
  284-322]; built at `src/hue_syncbox/driver.lua` 1399-1425):

  | Field | Value |
  |---|---|
  | `device_id`, `box_id`, `bridge_id`, `area_id` | as every C5 message (checked by `link.params`, `link.lua` 275-282) |
  | `event` | `room_on`, `room_off`, `user_enable` or `user_disable` |
  | `at` | decimal epoch milliseconds, `C4:GetTime` at the first signal (2.3) |
  | `seq` | a decimal counter, per run of the box driver, increasing |
  | `via` | `director`, `room`, `stop`, `navigator`, `programming` or `follow`: informational, for logs and Last Action |
  | `ambient` | optional, `bright` or `dim`: the box's own verdict on its wall sensor's last fresh reading (5.8b); left out when none |

  All values are strings like every C5 parameter (C5, `link.lua` 48-56; empty
  values are dropped). It is sent only when the box knows its area and a bridge
  is bound (`driver.lua` 1389-1395).
- **`HUE_SYNCBOX_HELLO` and `HUE_SYNCBOX_STATE`** gain `sessions` (`"true"`: this
  box sends the events above) and `room` (`on`, `off` or `unknown`: the box's
  current view); `link:update` compares `room` too (`link.lua` 310-312, where
  it compares `syncing` and `keeping` only today), so a change of the room's
  state goes out as a STATE, within milliseconds of the `ROOM` event that
  caused it. **The STATE's `room` is the box's view and nothing more**:
  `syncboxes:session_of` reads it for text, and it never drops a capture or
  cancels a return; only a HELLO reconciles (DD23, RC132). The first version's
  `mode` is **not** sent (DD9, OQ3).
- **`bridge/syncboxes.lua`** (`syncboxes:room_event`) accepts a ROOM message
  under the rules of STOP_AREA (#483), no weaker, because a forged `room_off`
  would recall a scene: only from a device Director shows bound (`greet` and
  `is_bound`, `syncboxes.lua` 372-386, 723-733), a known box that sent a hello,
  an `area_id` equal to that box's reported area, an equal `box_id`, one of the
  four words, and at most four per ten seconds per box; **the timing rules, an
  `at` within `session.ACCEPT_PAST_S` and `ACCEPT_FUTURE_S` of the bridge's
  clock, a `seq` newer than the box's last this run (a HELLO resets it) and the
  `DEDUP_S` dedupe, are one pure function, `session.accept` (5.13), which
  `syncboxes:room_event` calls with the box's own state table**; anything else
  is dropped with a debug line (RC107). `checked_hello` reads only named fields, so the new
  ones of HELLO and STATE are read and unknown ones still ignored (`syncboxes.lua`
  654-685). `syncboxes:session_of(area_id)` answers `{ managed, room }` for a
  bound box that names the area, `managed` being true while its last HELLO or
  STATE said `sessions = "true"`; a stream that no bound box names is not
  managed (DD25). The accepted event goes to `entertainment:session_event`
  (5.5).
- **Old and new together** (RC108): a new box with an old bridge gets one debug
  line per message from the old bridge's dispatcher [code: `common/dispatch.lua`
  27-31] and keeps #602's behaviour; an old box with a new bridge never says
  `sessions`, so its area is not managed.
- **A HELLO that says the room is off** is reconciled by
  `entertainment:session_hello` (DD23, `session.reconcile`): with a return
  armed the return runs; else a capture taken with the room `on` or `unknown`
  is dropped (the room-off edge was missed: the box was down, an update, and a
  return from a missed edge could light a room at 03:00; nothing is sent to the
  lamps, 2.2 step 5); a capture taken with the room `off` (a click session) is
  kept. A STATE with any `room` does none of this. A HELLO is sent only when the
  box (re)starts, its bridge, id or area changes, or the bridge asks
  (`ASK_HELLO`), so it is rare; the armed-return and `room_at` rules above are
  what keep one that does coincide with a `ROOM` event harmless.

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

### 5.8b The sync box's triggers and its ambient sensor (writers M and N)

**`syncbox/triggers.lua`** (new, writer M) turns what the box driver already
knows into the four events of 2.2. It reuses #603's room session and off-edge
table instead of inventing a second one [code: `syncbox/levels.lua` 477-493,
`_off_now` 528-531; `syncbox-levels-design.md` 3.1, 3.4]: `levels.lua` gains
two small public methods and no change of behaviour, `levels:edge(source)` (the
answer of `_is_edge`) and `levels:off_prior()` (the answer of `_off_now`, read
before a signal clears it), so that the events and the levels cannot diverge.

```lua
local triggers = require("syncbox.triggers")
local t = triggers.new{
	send = fn(event, info) -> bool,        -- builds and sends HUE_SYNCBOX_ROOM through link (5.7); the coordinator's wiring
	area = fn() -> area_id | nil,          -- model.area; nil: nothing is sent
	bound = fn() -> bool,                  -- a bridge is bound
	now_ms = fn() -> epoch ms,             -- C4:GetTime
	ambient = fn(at) -> "bright" | "dim" | nil,   -- ambient:snapshot(at) (below): as of the event's `at`
	levels = levels, log = log,
}
t:room(kind, via, first_ms)   -- kind "on" | "off"; first_ms: the first signal's time when the caller knows it earlier than now
t:user(kind, via)             -- kind "enable" | "disable"; via "navigator" | "programming"; called BEFORE the write is queued
t:view() -> "on" | "off" | "unknown"   -- for HELLO and STATE (5.7)
```

The rules (each a spec):

- **`room_on`** is emitted only when `levels:off_prior()` says the room was
  positively off (the AV model's `is_off`, the followed room's kind off, #603's
  persisted `off`), never from unknown or from a baseline (RC91), and never for
  a source change while the room is on (RC92). Its signals are `route.received`
  for `ON`, `SET_INPUT` and `SET_OUTPUT_INPUT` (in line, and behind a receiver
  with no room that answers) and `route.room_change` with the followed room's
  state leaving `off` (every other wiring) [code: `driver.lua` 1252-1286,
  1227-1248]; the prior state is read **before** `levels` clears it; the first
  signal of a power-on defines `at` and the later ones are ignored (RC93). The
  followed room's change is settled for 1000 ms before it is reported
  [code: `room.lua` 135, 585-614]; `room.lua` stores the first change's time
  (`pending_since`, 605), **but `settled()` clears it before it calls
  `change` (`room.lua` 573-582), so writer M reads it into a local first** and
  passes it as a third argument of the `change` call (582), which `t:room` takes
  as `first_ms`. **The message goes out when the change is reported, that is
  after the settle, with `at` = `first_ms`: the bridge hears a followed-room
  `room_on` about a second after `at`** (a Director `ON` is sent at once), and
  that second is why 2.3 and DD29 treat the agent read as evidence of which
  scene is active and not of when.
- **`room_off`** is emitted at the edge #603 already defines per wiring, by
  `levels:edge(source)`: in line, Director's OFF; behind a receiver, the
  followed room's kind going `off` while the room answers, else Director's OFF;
  on a second output, the followed room going off, else (no room at all) only a
  Control4 stop that lands, which is a `user_disable` and is sent once, not
  twice [code: `levels.lua` 477-493; `driver.lua` 1853-1871; 3.4's table].
  Room Off is a `DISCONNECT_OUTPUT` and then `OFF` 15 ms later; the `OFF` is the
  edge, the disconnect alone is not [house: #557 P9, P10; `av.lua` 1022-1111].
- **`user_enable` and `user_disable`** come from the Navigator's Hue Sync press
  (`SELECT` on binding 5002, `prg.select`, `programming:button`, `C.toggle_sync`,
  `start_sync` or `stop_sync` [code: `driver.lua` 3689-3699, 1647-1657;
  `programming.lua` 1526-1536, 1202-1208]) with `via` = `navigator`, and from a
  Composer-programmed Start, Stop or Toggle Sync (`driver.lua` 1719-1726) with
  `via` = `programming`; **the direction is the model's effective one**
  (`_effective()`, `programming.lua` 906-960), so a press after a self-stop
  reads as an enable (RC98). `t:user` is called when the write is queued, never
  at `levels_landing` (too late: the stream is already running), and **inside
  `C.start_sync` and `C.stop_sync` (`programming.lua` 1194-1200)**, the one
  place both entries meet and the direction is known: `C.toggle_sync` picks one
  of them from `_effective()` (1202-1207), so a call in `prg.select` or in
  `C.toggle_sync` would decide the direction twice. `P:button` (1526-1536) sets
  `via = "navigator"` for the command it runs and `P:command` clears it when
  the handler returns; a command from `dispatch.commands` (`driver.lua`
  1719-1726) leaves it unset, which reads as `programming`. A stop the
  driver issued itself (plan stop, cure, re-seat, guard) is not one:
  `mod.guard.origin_of(tag)` tells the origin, and only a Control4 origin
  counts (DD19). The `SELECT` parameter key names (the room device id and the
  menu name [verified: `docs-driverworks-proxyprotocol/.../107_ui_button_proxy_commands/_1-SELECT.md`
  for what the command carries]) are not recorded in the repository and are
  logged at debug by the existing line (`driver.lua` 3783-3794); RM17 reads
  them once, and the build does not depend on them.
- Every message is sent with `ambient` = `ambient:snapshot(at)` when there is a
  verdict, and `sessions = "true"` is in HELLO and STATE whenever this module
  is present. **No state of its own is persisted** (#603's `off` is).

**`syncbox/ambient.lua`** (new, writer N) reads a Control4 wall device's ambient
sensor the one way that works on this house's OS 3.4.3, which the owner's Modern
Forms driver measured and then withdrew its own use of [house: that project's
`docs/ambient-pause-design.md` AP1 to AP5, AP-D1 to AP-D4, AP-D20; #233]. It is
undocumented (departure 10); the safeguards are the ones that project's
measurements asked for.

- **The connection.** `driver.xml` gains a consumer connection, id 6000 (free in
  `src/hue_syncbox/driver.xml` at 9b499db), name `Ambient Light Level
  (Follower)`, type 1, `consumer` True, class `AMBIENT_LEVEL`, hidden False. The
  dealer binds one wall device's "Ambient Light Level (Source)" output to it in
  Composer's Connections (the Windows session can bind it, the programming drags
  of `docs/composer-remote.md`). A connection change needs no controller reboot
  [house: the same project]. Unbound, nothing changes.
- **The reading** arrives in `ExecuteCommand` as the command
  `AMBIENT_LIGHT_LEVEL` with string parameters `GROUP` (the device's id), `LEVEL`
  (0 to 255, raw, not lux) and `TARGET` (a small number, unused); nothing arrives
  in `ReceivedFromProxy`; `OnBindingChanged` reports the bind and the unbind.
- **What counts.** A `LEVEL` that is a whole number from 0 to 255; one within
  `BIND_SETTLE_MS` (5 s) of a bind is ignored (the first message after a bind
  reads 0, RC124); **the owner's own driver's rules of its 1.10 (#214) hold
  here: once the bound device's id is known a reading without `GROUP` is
  ignored, and a `GROUP` longer than 32 characters is no device id and is
  ignored, bound or not**; the bound device is asked of Director at late init
  with `C4:GetBoundProviderDevice` so the check holds from the start (until the
  bound device reports, the state stays unknown); `ExecuteCommand` is open to
  any driver (#483), so these checks are what keep a forged
  `AMBIENT_LIGHT_LEVEL` from steering the verdict; an unbind forgets the
  reading at once (RC123). The device reports on change only, so a steady room
  sends nothing: the **last reading and the time it arrived** are kept, and
  they are forgotten at an unbind and at a driver start (nothing is persisted),
  not by age (RC126).
- **The re-bind.** After a driver start or update the device sends nothing until
  it is bound again, so `REBIND_MS` (30 s) after late init the module unbinds and
  binds again **only when the dealer had bound it**, through the driver's
  `st.timers` and `disarm` convention (one-shot, not a bare `C4:SetTimer`), and
  never binds a device the dealer did not bind (RC125) [the bind and unbind APIs:
  verified, `API/9_helper/_1-bind.md`, `_19-unbind.md`]. **`C4:Bind` needs the
  provider's output binding id, and `GetBoundProviderDevice` returns a device,
  not a binding id** [verified: `API/9_helper/_1-bind.md`], so the module
  **persists the output the last `OnBindingChanged` reported** (key
  `syncbox_ambient_source`) and re-binds with it, else with 400, the Ambient Light
  Level (Source) of Control4's keypad dimmers and switches, as the owner's
  Modern Forms driver does [house: `ambient-pause-design.md` AP-D20; 400 was
  measured on a keypad dimmer, **[assumed]** for a wall switch, so RM18 reads
  the source binding id of the house's switch]. The connection takes **one**
  source: one wall device per box.
- **The verdict.** `ambient:snapshot(at)` returns `bright` when the last reading
  received at or before `at` (the newest with no `at`; the module keeps the
  newest readings for this, `ambient.HISTORY_MAX`, 8) is at or above the property `Ambient Bright From` (default 50,
  `ambient.BRIGHT_FROM`; RM18 calibrates it), however old; `dim` when below
  **and younger than `DIM_TRUST_S` (6 h)**; nil when there is no binding, no
  reading since the bind settled, or a dim reading that old (the sun then
  decides, DD24). It is asked as of the first signal of a trigger, before the
  Watch macro can have changed the room, even when the message goes out after
  the followed room's settle (RC128), and sent with it.
  `ambient:attention()` is the short Status tail of 2.9, only for a bound
  sensor that gives no verdict.
- **Not used:** `GET_AMBIENT_LEVEL` (a driver's request is answered to Composer
  and never to the driver [house: the same project, AP5]), polling, a variable
  (the SDK lists none for these devices, and the keypad and the dimmer expose
  none [house: the same project's `keypad-led-dimming-sdk-research.md` section
  3]), and any device the dealer did not bind. A sensor at a hall switch or
  beside a lamp reads that spot and not the room (RC127); the dealer picks the
  device by the binding, which is the natural per-room choice.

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
**Triggers and ambient.** The driver builds `m.triggers` and `m.ambient`
(fields of `m`, not new locals, 5.11) and wires them: `route.received` calls
`m.triggers:room("on" or "off", "director")` at its top for `ON`, `SET_INPUT`,
`SET_OUTPUT_INPUT` and `OFF`, reading `levels:off_prior()` first;
`route.room_change` calls it for the followed room's edges with
`pending_since` (read before `settled()` clears it); **`C.start_sync` and
`C.stop_sync` alone call `m.triggers:user`**, before the write is queued, through
a programming dependency `user(event, via)` (`prg.select` and `C.toggle_sync`
do not: the direction is only known inside the two, 5.8b), with `via` from the
flag `P:button` sets;
`ExecuteCommand` routes `AMBIENT_LIGHT_LEVEL` to `m.ambient:command`;
`OnBindingChanged` for the `AMBIENT_LEVEL` connection to `m.ambient:binding`
(which persists the source binding id); `OnDriverLateInit` arms
`m.ambient:late_init()` (the bound-device lookup and the re-bind timer). The state sender gives `link`
`m.triggers:view()` and the `sessions` flag instead of the first version's
`mode`, and `link` sends `HUE_SYNCBOX_ROOM` for each event (5.7).
`OnDriverLateInit(dit)` still ignores `dit`.

### 5.10 Persisted data and migration

| Data | Today | After | Migration |
|---|---|---|---|
| bridge session record (the capture, 2.3) | none: captures are memory, PB10 | one persisted record under `restore_session`, scene facts stored once per scene, bounded at `PERSIST_MAX` lamps per area, carrying the Hue bridge's id, validated at start and deleted at the return with `PersistDeleteValue` (DD12, 2.3) | none to run; absent means no session; a record that fails its validation is dropped |
| bridge scene facts' rids, words, recall stamps, ring, trail | memory | memory | none |
| `syncbox_source_modes` | `{ ["<id>"] = { mode, name } }` | the same keys, each entry adding `file`, `kind`, `slot`, `room`, `at` (SL2) | none to run: an old entry works on its name and gains the fields at its next sighting (SL3, SC38); an older build reading the new table keeps `mode` and `name` and drops the rest when it saves (the loader keeps only those two [code: `sources.lua` 320-321, 335]), which only costs the fingerprints |
| bridge properties | After A Sync Ends: two items | three items; three new properties; `Last Put-Back`, `Held Room State`; two variables | a stored `Put the lights back` or `As Hue decides` keeps its meaning; the new properties start at their defaults |
| sync box properties and connections | none of these | the property `Ambient Bright From`, the connection 6000 and one persisted value, `syncbox_ambient_source` (the output binding the last `OnBindingChanged` reported, for the re-bind, 5.8b) | the property starts at 50; the connection starts unbound; the value is absent until a bind, and the re-bind then uses 400 |
| C5 messages | `syncing`, `keeping` | and `sessions`, `room` on HELLO and STATE, and the new message `HUE_SYNCBOX_ROOM` | additive; an older peer ignores them |

### 5.11 Limits

`python3 tools/lua_limits.py` stays at 0 problems. The bridge driver's
`OnDriverLateInit` is at 44 of 50 upvalues and its main chunk at 139 of 180
locals, so the coordinator adds nothing to either (the variables go in
`OnDriverInit`, whose budget is separate; the new modules are created inside
`new_entertainment()`); `entertainment.lua`'s heaviest function has 40 locals,
so the plan lives in `restore.lua`, the agent in `als.lua` and the session's
rules in `session.lua` for that reason; `sources.lua` has 24, and the sync box
driver's main chunk 120 of 180, to which `m.triggers` and `m.ambient` add
fields of `m` and no local.

### 5.12 `src/hue_bridge/bridge/als.lua` (new, writer K)

The Advanced Lighting agent's client, built from the research
([`advanced-lighting-agent-research.md`](../advanced-lighting-agent-research.md)
sections 7 and 10): **every call in a protected call, every answer checked for
shape, every failure `nil, why`, never an error**; no REST, token, cloud, full
ALS, brute-force registration or `RegisterDeviceEvent`; no `require` of
anything not packaged; Lua 5.1 patterns for the XML (no library); the XML
reply capped (256 KB) and the names capped (64 characters). The calls go
through an injected `c4` table (default the `C4` global, **each method called
with the colon inside a closure**, as the dev build's proxy table needs,
`docs/dev-loop.md`), so a spec drives the module with a fake agent
(`tests/helpers/fake_als.lua`, new, this writer's: the shared `fake_c4.lua`
stays the writer F's).

```lua
local als = require("bridge.als")
local a = als.new{
	c4 = <table> | nil,                       -- GetDevicesByC4iName, GetDevices, SendUIRequest, SendToDevice
	log = common.log,
	now = fn() -> epoch ms,
	member_of = fn(device_id) -> { lamps = { rid, ... }, scene = <Hue scene rid> | nil, group = <Hue group rid> | nil } | nil,
	                                          -- the bridge's registry of its child devices, by proxy id and protocol id, with `proxy_of` for a child that has no proxy id yet (5.6); nil: not a Hue child of ours, or unresolved (RC145)
}
a:find() -> agent_id | nil, why              -- C4:GetDevicesByC4iName(als.AGENT_C4I): the first key; fallback C4:GetDevices{ C4iNames }; looked up at each trigger, never persisted
a:list() -> { { id, name, active, ramp }, ... } | nil, why        -- SendUIRequest(agent, "GET_SCENE_LIST", {}): one scene_info per scene
a:scene(id) -> { id, name, toggle_id, members = { { device_id, elements }, ... } } | nil, why   -- SendUIRequest(agent, "GET_SCENE", { SCENE_ID = id })
a:capture(lamps, opts) -> fact | nil, note   -- 2.7 "The capture", steps 0 to 7: nothing while not ENABLED or inside a SLOW_SKIP_S window; list; drop companions by name before reading; read each remaining active scene (members cache, MAX_SCENE_READS, CAPTURE_BUDGET_MS); map members through member_of; drop an all-off look and a scene that disagrees with `opts.view_at(rid)`; keep the one covering most lamps (ties: lowest id). opts = { at, t_cap, view_at = fn(lamp rid) -> view as of t_cap | nil }
a:check(fact, sync_scope) -> ok, why, scope  -- 2.7 "The return" step 1: the agent answers, the scene exists, id and name match (without case), then one fresh GET_SCENE (never the cache); scope = every lamp its Hue members reach
a:activate(fact) -> true | false, why        -- SendToDevice(agent, "ACTIVATE_SCENE", { SCENE_ID = id }), once
```

(The first version's `a:active_ids()`, a read after the activation for the log,
is gone: the shipped module asks nothing after it, 2.7.)

`fact = { id, name, members = <n>, cover = { [lamp rid] = true }, hue_scenes = {
rid, ... }, at }`. `a:capture` is called with the time budget of
`als.ASOF_READ_MAX_S` and `als.CAPTURE_BUDGET_MS` (it reads `opts.at` and
`now()`, checks the budget between calls, and returns nil with a note when
late or spent); it logs each call's duration in milliseconds, remembers the last
one for the `SLOW_MS` rule, and keeps the members cache keyed by scene id and
name for `MEMBERS_TTL_S` (a renamed scene misses it). A scene is
relevant by 2.7's definition and a companion is never chosen (2.7, RC112). The
module sends nothing but `ACTIVATE_SCENE`, and only from `a:activate`. It is not
a probe: the probes of the research's section 9 are dev-build chunks, and
`als.ENABLED` ships `false` (2.7).

### 5.13 `src/hue_bridge/bridge/session.lua` (new, writer L)

The session's rules and the two memory structures, **pure** (no C4 call, no
timer, no I/O, no clock except what the caller passes); required by
`entertainment.lua` and `scenes.lua`, requiring nothing of them.

```lua
local session = require("bridge.session")
session.t_cap(event, via, at_ms) -> seconds                -- 2.3's table: at less LOOKBACK_S for room_on and a programmed start, at for a Navigator's press
session.accept(state, msg, now_ms) -> ok, why              -- RC93, RC107: `at` window, `seq` newer, DEDUP_S dedupe; state is the caller's table per box, updated
session.on_capture(held, pending, age_h, event, via, streamed) -> "capture" | "ignore" | "cancel_return" | "replace"   -- DD23, RC101, RC129 to RC131: held = a capture exists; pending = a return is armed; streamed = a lamp streamed in the session or streams now; event "room_on" | "user_enable"; via "navigator" | "programming" | ...
session.ring_new(opts) -> ring     -- ring:add(at_s, view), ring:at(t_s) -> view | nil, ring:prune(now_s); RING_KEEP_S, RING_MAX, RING_SPACING_S
session.trail_new() -> trail       -- trail:open(rec), trail:close(scene_rid, to_s), trail:as_of(t_s) -> rec | nil, trail:prune(now_s); TRAIL_MAX records
session.encode(record) -> table | nil, why                 -- plain data only, scene facts once per scene rid, at most PERSIST_MAX lamps per area and 128 in all (2.3); `room_at` and `return_armed_at` included
session.decode(table, ok) -> record | nil, why             -- v, Hue bridge id, age at most SESSION_MAX_H, typed and ranged fields; `ok.area(id)` and `ok.lamp(rid)` are the caller's existence checks; a tombstone `{}` is no record
session.reconcile(record, room, now_s) -> "keep" | "drop" | "run_return"   -- DD23, called for a HELLO only, never a STATE: a return armed within RETURN_RESUME_S of now_s -> "run_return" (older: "drop"); else room "off" with record.room_at "on" or "unknown" -> "drop"; otherwise "keep" (a hello of "on" or "unknown", or of "off" over a capture taken with the room off)
```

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
looks like. Every lighting brief (A, B, C, D, E, K, L) tells its agent to read
`docs/c4-lighting-guidelines.md` and the SDK sources of section 4; K's also
the research [`advanced-lighting-agent-research.md`](../advanced-lighting-agent-research.md),
M's and N's also `docs/syncbox-levels-design.md` and the Modern Forms notes
named in 5.8b. **The Advanced Lighting route is built against a fake agent
whatever the probes say and is switched on only by them (2.7)**, so the build
does not wait for the controller.

### 6.1 Writers

| Writer | Creates or edits | Reads (never edits) | Owns the specs |
|---|---|---|---|
| **A** the planner | `src/hue_bridge/bridge/restore.lua` (new) | 2.2 to 2.7, 5.1 (it requires nothing from `entertainment.lua`) | `tests/spec/restore_spec.lua` (new) |
| **B** daylight | `src/hue_bridge/bridge/daylight.lua` (new) | 2.6, 5.2, `build/restore-ref/` (the Modern Forms `fan/sun.lua` and its spec, copied there by the coordinator), `tests/helpers/fake_c4.lua` (`GetProjectProperty`) | `tests/spec/daylight_spec.lua` (new) |
| **C** light level | `src/hue_bridge/bridge/motion.lua` | 2.6, 5.3, `motion_model.lua` (`model_id`), `tests/fixtures/hue_motion.lua` | additions to `tests/spec/motion_spec.lua` |
| **D** scenes | `src/hue_bridge/bridge/scenes.lua`, `src/hue_bridge/bridge/hue_model.lua` | 2.3, 2.4, 2.5, 5.4, 5.13, `groups.lua`; `scenes.lua` requires `bridge.session` for `trail_new`, so D's spec registers a stub in `package.preload["bridge.session"]` until L lands | additions to `tests/spec/scenes_spec.lua` and `tests/spec/hue_model_spec.lua` |
| **E** the session in the put-back | `src/hue_bridge/bridge/entertainment.lua` | 2.1 to 2.9, 5.1, 5.5, 5.13 | additions to `tests/spec/entertainment_spec.lua`, and the one assertion at its line 273 (`AFTER_SYNC` becomes three items) |
| **F** sources | `src/hue_syncbox/syncbox/sources.lua`, `tests/helpers/fake_c4.lua` (the helpers of 5.8 only) | section 3, 5.8 | additions to `tests/spec/syncbox_sources_spec.lua` |
| **G** wiring | `src/hue_syncbox/syncbox/follow.lua` | 3.3 (SC19 to SC23), 5.8 | additions to `tests/spec/syncbox_follow_spec.lua` |
| **H** the wire | `src/hue_syncbox/syncbox/link.lua`, `src/hue_bridge/bridge/syncboxes.lua` | 5.7, `docs/hdmi-sync-contracts.md` C5 | additions to `tests/spec/syncbox_link_spec.lua` and `tests/spec/syncboxes_spec.lua` |
| **I** end to end | `tests/e2e/syncbox_e2e.lua`, `tests/fixtures/hue_restore.lua` (new), `tools/e2e_syncbox.sh` (a `restore` suite with the bridge in the same process, as `awake-bridge`, and a box-id slot after `0A1B2C3D4E78`; the script enumerates suites, fake-box groups and ids, so a new scenario set runs in `check.sh --only e2e` only if the script names it) | the whole contract, `tests/helpers/fake_als.lua` | the scenarios of 6.3 |
| **J** documents | `src/hue_bridge/www/documentation.html`, `src/hue_syncbox/www/documentation.html`, `docs/edge-cases-syncbox.md`, `docs/syncbox-wirings-research.md` (the W21 row), `docs/hdmi-sync-contracts.md` (C5), `docs/composer-checklist.md`, `docs/syncbox-awake-design.md` (dated "Current (#613, 2026-12-05)" notes only: PB3, PB10, PB14, N2, AC59, AC81, AC116, AC122, the out-of-scope item of 18; no rule is renumbered or reworded) | the whole contract | none |
| **K** the agent | `src/hue_bridge/bridge/als.lua` (new), `tests/helpers/fake_als.lua` (new) | 2.7, 5.12, the research | `tests/spec/als_spec.lua` (new) |
| **L** the session's rules | `src/hue_bridge/bridge/session.lua` (new) | 2.2, 2.3, 5.13 | `tests/spec/session_spec.lua` (new) |
| **M** the box's triggers | `src/hue_syncbox/syncbox/triggers.lua` (new), `src/hue_syncbox/syncbox/levels.lua` (the two public methods only), `src/hue_syncbox/syncbox/room.lua` (`pending_since` as a third argument), `src/hue_syncbox/syncbox/programming.lua` (the `user` dependency) | 2.2, 5.7, 5.8b, `docs/syncbox-levels-design.md` 3.1 and 3.4 | `tests/spec/syncbox_triggers_spec.lua` (new), additions to the levels, room and programming specs |
| **N** the ambient sensor | `src/hue_syncbox/syncbox/ambient.lua` (new) | 2.6, 5.8b, the Modern Forms notes named there | `tests/spec/syncbox_ambient_spec.lua` (new) |
| **Coordinator** | `src/hue_bridge/driver.lua` (the wiring of 5.6, the `HUE_DIM` note before its streaming return, the variables in `OnDriverInit`, the `HUE_SYNCBOX_ROOM` handler, the entertainment context's `persist_delete`), `src/hue_bridge/driver.xml`, **`src/hue_bridge/bridge/devtools.lua` (the dev loop's `Run Lua` command, `docs/syncbox-probes.md` 2.1, which no writer above owns) with `tests/spec/devtools_run_spec.lua` (new)**, `src/hue_syncbox/driver.lua` (5.9), `src/hue_syncbox/driver.xml` (the connection 6000 and the property), `tests/fixtures/ledger.lua`, `CHANGELOG.md`, `docs/c4-lighting-guidelines.md` (D21 as amended by #613, the departures of section 4, pointers on L2, L6, L9, L12, L44, L53, L62, L63), `docs/status.md` (`docs/README.md` already carries this contract's index line) | everything | additions to `tests/spec/drivers_spec.lua` and `tests/spec/syncbox_driver_spec.lua` |

Dependencies between writers are the interfaces of section 5 and nothing
else: A and E build against 5.1 (E with a stub planner until A lands, then
against the real one), E also against 5.12 and 5.13 (stubs until K and L land),
D (with a `package.preload` stub of `trail_new` until L lands) and the
coordinator against 5.4, F, G against 5.8, H against 5.7 and 5.13
(`session.accept`, a stub until L lands), M against 5.7 and N's `snapshot` (a
stub until N lands). A change to an interface goes
through the coordinator.

### 6.2 What each writer's specs cover (examples, not a limit)

- **A**: the order of the tree (a late scene beats a captured scene; a covered
  lamp gets no PUT; off, bright; off, dim; off and Warm White Level 0; **on,
  with no scene: the same default as off (DD22), and its exact state only under
  `LAMPS_ONLY` or `exact_on`, and as a failed scene return's fallback; a lamp
  with no capture state gets nothing**; on, with a scene: covered); **the Advanced Lighting rules:
  covered only when enabled and `ok`, refused for a scope beyond the sync's
  (the fallback puts), refused after a word, refused when blocked, never under
  `LAMPS_ONLY`, a Hue scene that the fact lists not recalled, one activation at
  most, after the recalls**; every refusal of 2.4 with its text (a word,
  another sync, reach, a gone scene, a whole-home scene, a lamp not in the
  scene's targets, a cut target list read as unknown); the level rows (within
  5, further apart, dynamic, `level_now` nil); the ladder (`{ "recall" }`, with
  `repeat`, with `after_puts`); nested recalls ordered oldest first; `fallback`
  contents; the warm body for a colour-temperature lamp, a colour-only lamp, a
  white-only lamp, a lamp with a high `min_dim`, a gradient strip; the fades by
  end state; `bright` asked once per room and the capture's `light` passed;
  `reached` and `busy` as words; `online == false`; `LAMPS_ONLY`; no
  `settings`; no `require` of `bridge.entertainment`; determinism; and that no
  input names a sync length or a mode.
- **B**: sunrise and sunset for two placeholder locations on fixed dates
  against an independent calculation within three minutes (the Modern Forms
  spec's method), **epoch seconds with no time zone: the same answer for any
  `TZ`**, a polar day and night, the 30-minute margins both ends, **a day
  shorter than the margins (RC96: the 69.65 N placeholder on 15 January reads
  dark all day)**, the verdict's order (a wall sensor both ways, **the Hue
  sensor in the room and the outdoor sensor both ways with `USE_HUE_SENSORS`
  true, and ignored with it false, the shipped value**, **the capture's reading:
  bright and bright, bright and dim, no capture, low at the return**, the sun,
  the clock), the capture phase taking a sensor's own reading, an unset, an
  unparsable, an out-of-range and a 0 and 0 location, a clock before 2020, the
  location read at every call, `get_property` raising, **`USE_AGENT` with an
  agent reply (sensible, nonsensical, nil, differing from the calculation by
  more than `AGENT_DIFF_MIN`: one log line without a value)**, and that no log
  line or returned text holds a coordinate or a time of day.
- **C**: readings grouped by room, `outdoor` only for SML002 and SML004 and
  never for another unplaced sensor, the highest of two sensors, `enabled` and
  `valid` and zigbee filters (a missing `valid` counts), a lux out of range,
  the bridge away, a sensor with no motion service, a reading that changes by
  event, a bridge with no light sensor (empty).
- **D**: the decode of `targets`, `targets_cut`, `level` (the fixture's
  scenes, a scene with no action that is on, a scene of 49 targets, an update
  item with and without `actions`); **the trail** (a record opened at a status
  item, at a recall and at a resync, closed at inactive and at a delete; as of
  a moment before, at and after each; a scene recalled within `PUT_SETTLE_S`
  before `t_cap`; at most `TRAIL_MAX` records); `before_capture` for RC1 to
  RC17 as of `t_cap` (one spec each: a one-lamp zone, a room, two active scenes
  by `seq`, `last_recall` at a resync, a schedule over its slot scene, a
  whole-home scene, an unknown group, a scene that does not list the lamp, **a
  recall after `t_cap` that is not in the capture**, a `busy` lamp at a press
  and not at a `room_on`, an unsynced catalogue, a stale time-based catalogue,
  an unknown level), **`level_now` from the lamps' views as of `t_cap`, not the
  group's level and not the present view**, a cut list giving `targets = nil`;
  `scene_now`; **`dynamic_over`** (a dynamic scene, a time-based scene, a
  static scene, a lamp outside the scope); `recall_by_rid` with `ok`, `failed`
  (a 404, a timeout, a registered scene re-linked in flight), `superseded`,
  **an unregistered scene answering `ok` and `failed` (not `superseded`)**, a
  time-based scene, `assume_level` and `restore_level`; **`ctx.scene_activated`
  for a status that turns a scene active and not for this module's own
  recall**; the existing specs of `recall` unchanged.
- **E**: **a capture at each trigger** (a `room_on` as of `at` less 3 s: a lamp
  changed after it keeps its earlier view; a programmed start the same; a
  Navigator's press as of the press with the "on its way" overlay; a trigger
  outside the window ignored); the Hue facts, the Advanced Lighting fact and
  the `light` reading in the capture and in `pre_sync` (none for first sight);
  **DD23 in full** (a programmed second trigger ignored; a Navigator's press
  and a `room_on` over a capture nothing streamed under replace it; over one a
  lamp streamed under, ignored; any capture trigger over a pending return
  cancels it; the age cap; **ROOM then STATE, STATE then ROOM and both in one
  tick: the STATE drops nothing and the return runs; a click session across a
  STATE with `room` off survives; a hello that says off drops a capture taken
  with the room on or unknown, keeps one taken with the room off, and runs an
  armed return; a restart inside the return's wait runs it once, an older armed
  return is dropped**); **the wait's cap: a stream that never ends runs the
  tree at `RETURN_WAIT_MAX_S` for the lamps that do not stream; every drop path
  of 2.2 step 5 sends nothing and says so**; **a self-stop of a session-managed area puts
  nothing back, recalls and activates nothing, keeps the capture, writes the one
  Last Action line, and a stream that returns continues the session; an area
  with no open session or not managed puts back at the stop exactly as today
  (every existing spec)**; **a return at `room_off` and at `user_disable`, after
  the wait, once, consuming the capture and clearing the record; no lamp
  streamed in the session: nothing at all and the capture dropped silently**;
  **persistence** (written at the capture, at the arming of a return and on a
  `streamed` change, the first lamp's at once and later ones debounced; deleted
  at the return with `persist_delete`, or a tombstone where there is none;
  applied after a start only when the Hue bridge id, the age, the area and the
  lamps validate and the hello does not contradict it; none, first sight; scene
  facts stored once);
  **the ring and the trail** (seeded at the first resync and at every full
  resync: a lamp that never changed has its baseline, a scene already active
  has its `from = 0` record, so a Watch macro's first change is not the
  "before"; an empty ring gives the model's present view);
  **the Advanced Lighting capture at the entertainment level** (nothing read
  while `als.ENABLED` is false; a scene whose targets disagree with the lamps'
  views as of `t_cap` is not captured; an all-off scene is none);
  words (every `asked`, **a hold given to a streaming lamp**, `lamp_changed`
  before and after a stop, **a dynamic scene running over a non-streamed lamp
  must not cancel the recall, and a lamp's own late re-read after a fade must
  not count**, an `on` flip, a step, `scene_word`, a held lamp that never
  streamed, the module's own echo from `sending` and `sent`, **the activation's
  own burst for `als.BURST_S` and a person's command after it**, `since` for a
  session shorter than 10 s with the floor of the area's first start, a
  Hue-side Goodnight 6 s before the trigger, **a change after a self-stop but
  before `since` overridden**); `put_lamps_back` through the plan for each row
  of the tree; recall and activation execution (chained overlapping recalls,
  `done` ok, failed, superseded, a recall that cannot start, **the activation
  after the last recall's answer, its failure sending the fallback**); **the
  deferred-send checks** (a command between the plan and the recall's answer;
  a chained recall cancelled by a newer word); no PUT for a covered lamp; the
  fades from `ctx.settings`; `after_sync` with the three values; `on_restored`
  at the completion, `on_decided` for a decision of all words, `on_held` at
  each change; the texts, `short_text` and `held_text`; and **every existing
  spec unchanged** with none of the new ctx fields, apart from the one
  assertion of 5.5.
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
- **H**: ROOM built and parsed (the four events, `at`, `seq`, `via`, `ambient`),
  the identity rules one by one (an unbound device, an unknown box, a wrong
  area or box id, the rate limit, an unknown event word), a stale or future
  `at` and a `seq` not newer (a HELLO resetting it) refused through
  `session.accept` (a stub of L's until it lands), HELLO and STATE with
  `sessions` and `room` (and `link:update` sending a STATE when only `room`
  changed, **the bridge reading that STATE's `room` for the view and for
  nothing else: no call into the entertainment module**), `session_of` for a bound box and for none, an older box (no
  `sessions`) and an older bridge's ignoring of the new fields, and that the
  first version's `mode` is gone.
- **K**: the lookup (the first key; the fallback; an empty table; an error),
  the list parsed (scene_info records, `is_active` true and false, a malformed
  or empty or oversized reply, a name with control characters), `GET_SCENE`
  members, **companions dropped by name before they are read and by
  `toggle_id`**, relevance for each
  member kind (a Hue Light device, a zone or room light device, a Hue Scene
  device, a non-Hue device, a scene that shares only the Control4 room, **a
  child with no registry proxy id resolved through `proxy_of`, and one that
  cannot be: RC145**), **one
  winner by coverage with ties to the lowest id**, **nothing read while
  `ENABLED` is false**, the freshness budget (a read
  later than `ASOF_READ_MAX_S` gives nil and a note), **`CAPTURE_BUDGET_MS`
  stopping the reads between calls, `MAX_SCENE_READS`, the members cache by id
  and name with its TTL (a renamed scene misses it), a call slower than
  `SLOW_MS` skipping the agent for `SLOW_SKIP_S`, an all-off scene dropped, a
  scene that disagrees with the lamps' views dropped (and kept when its
  comparable members agree, and when it has none, marked unchecked)**, `check` (the scene gone,
  renamed, renumbered, the agent silent, the scope returned, **one fresh
  `GET_SCENE` and never the cache**), `activate` (the
  call sent once with the id; an error), no call at all before a trigger, and
  that nothing but `ACTIVATE_SCENE` is ever sent and nothing is read after it.
- **L**: `t_cap` for each event and via; `accept` (the window both ways, a
  `seq` not newer, `DEDUP_S`); `on_capture` for each case of DD23 (**a pending
  return; a Navigator's press, a programmed start and a `room_on`, each with
  and without a lamp streamed; the age cap**); the ring
  (the view as of a time before, at and after entries, the oldest entry when
  none is older, **the seeded baseline at time 0, an empty ring**, `RING_MAX`,
  `RING_KEEP_S`, the spacing); the trail (**a record seeded with `from = 0`**);
  `encode` (plain data only, bounded, **scene facts once per scene rid, 64 lamps
  per area and 128 in all**) and `decode` (a wrong Hue bridge id, an old
  record, a missing area or lamp, a mistyped field, **a tombstone**);
  `reconcile` for on, off and unknown **crossed with `room_at` on, off and
  unknown and with an armed return fresh, stale and absent**;
  no clock read, no global.
- **M**: `room_on` from a positively off state in each wiring and not from
  unknown (RC91), not for a source change while on (RC92), one event for
  several signals (RC93), `at` of the first signal and the followed room's
  `pending_since` **(read before `settled()` clears it, and sent about a
  second after `at` in the followed-room wiring)**; `room_off` at exactly
  #603's edge in each wiring (and a
  `DISCONNECT_OUTPUT` alone not one); a Navigator's press and a programmed
  Start, Stop and Toggle Sync as `user_enable` and `user_disable` with the
  model's effective direction, **sent when the write is queued, from inside
  `C.start_sync` and `C.stop_sync` only (a toggle gives one event, not two),
  `via` from the `P:button` flag and cleared after it**, a stop the
  driver issued itself not one, the second output with no room giving one
  `user_disable` and not two; nothing sent with no area or no bound bridge; the
  view for HELLO and STATE; `levels:edge` and `levels:off_prior` agreeing with
  `_is_edge` and `_off_now` and every existing levels spec unchanged.
- **N**: a reading stored with its time; the first message after a bind
  ignored; a wrong `GROUP` ignored; a non-numeric or out-of-range `LEVEL`
  ignored; **a reading with no `GROUP` ignored once the bound device is known, a
  `GROUP` over 32 characters ignored, the bound device asked of Director at late
  init**; an unbind forgetting the reading; **a bright reading kept however old
  and a dim one older than `DIM_TRUST_S` giving no verdict**; the verdict at,
  above and below `Ambient Bright From`; nil with no
  binding; the re-bind after late init only when the dealer had bound it, once,
  through `st.timers`, never when unbound, **with the persisted source binding
  and with 400 when none is stored**; the short Status tail for a bound
  sensor with no verdict only; no variable, no `GET_AMBIENT_LEVEL`, no polling.
- **Coordinator**: `drivers_spec.lua`: a scene active at the trigger and the
  recall PUT's body at the return (action, duration from the properties, no
  `dimming` when the level matches) with no PUT to its lamps; **an Advanced
  Lighting fact and the one `SendToDevice` of `ACTIVATE_SCENE` at the return
  with a fake agent, none when `als.ENABLED` is false**; the new properties,
  the list's third item, the event, the two variables, `Last Put-Back` and
  `Held Room State`; the fade of 3000 asserted today becomes the property's;
  the `HUE_DIM` note for a streaming lamp; the `HUE_SYNCBOX_ROOM` handler.
  `syncbox_driver_spec.lua`: the reconcile at start before the row, and on the
  events (OnItemAdded, OnItemRemoved included), the Status tail's short forms,
  the list items and their actions, **the four events from the right entry
  points, `AMBIENT_LIGHT_LEVEL` routed to the module and the connection's
  `OnBindingChanged`**.

### 6.3 End to end (writer I)

The fake bridge `BR` (`tests/e2e/syncbox_e2e.lua` 4175-4500) keeps each lamp's
REST view apart from what it shows (AF10) and plays the area's status and the
lamps' mode around the box's sync. It has no scene status change, no scene
recall effect on lamps, no scene status events, no `light_level` service
and no motion sensor [code: `tests/e2e/syncbox_e2e.lua` 4175-4500 as of 9b499db]. Writer I adds them
(`tests/fixtures/hue_restore.lua` holds the scenes, their actions and the
sensor; `tests/fixtures/hue_motion.lua` is reused for the `light_level` body),
registers the suite in `tools/e2e_syncbox.sh` (6.1), and writes the scenarios.
The fake box sends the four events at the moments of 2.2; the fake agent of
`tests/helpers/fake_als.lua` answers `GET_SCENE_LIST` and `GET_SCENE`, records
`ACTIVATE_SCENE` and plays the burst of per-lamp commands:

1. a room scene static before the room powers on: the room_on captures it as of
   the first signal, a Watch scene recalled a second later is not the capture;
   a stream that starts, runs and stops by itself puts **nothing** back (no PUT
   to any lamp, no recall) and keeps the lamps as the fake bridge leaves them;
   the room_off then sends `PUT /scene/<rid>` `recall.action` `static` with the
   come-up `duration`, no PUT to the covered lamps, and the scene is static
   again; the capture is consumed;
2. a dynamic scene, with the fake bridge sending light updates for the
   non-streamed lamps through the wait: `dynamic_palette`, and the recall is
   not cancelled;
3. a time-based scene: `PUT /smart_scene/<rid>` `activate`;
4. a lamp off, **and the same lamp on by hand**, no scene, no sensor, the
   project's location and a fake clock at night: warm white at 40 % at the
   room_off; by day: a bare off with the away fade; the clock set 20 minutes
   before sunset reads dark (the margin of 30), 40 minutes before it reads
   bright; **a lamp captured on keeps its exact state under Put each lamp back
   only**;
5. the same with **a bound wall sensor** (the `ambient` field of the events)
   deciding first, a bright reading old and a dim one older than 6 h (the sun
   decides), and with a fixture `light_level` sensor in the room **ignored
   while `USE_HUE_SENSORS` is false and, with it set true in the fake, both
   ways**, a reading that is high only at the return (the veto and the
   capture's reading);
6. a Goodnight at the room_off (Room Off programming that turns the room's
   lamps off inside the window): no recall, no warm white, the late note
   merged as today; and the same by a Hue-side `on` flip 6 s before the
   trigger;
7. a recall that answers 404: the lamps get their own put-back;
8. a music sync: an off lamp goes back off in a bright room and to warm white
   in a dim one, as for any sync (no exception);
9. **a mixed Advanced Lighting scene (ALS enabled in the fake):** the capture
   reads the scene active through the fake agent and the room_off sends one
   `ACTIVATE_SCENE` with its id after the Hue recalls; the burst of per-lamp
   PUTs that the fake agent plays is not a word and does not cancel the
   fallback; **the same with the agent silent, with the scene renamed, with a
   Hue member beyond the sync's rooms: nothing is activated and the scene's
   Hue members take their own put-back by their captured state (the
   fallback); with `als.ENABLED` false nothing is read from the agent at the
   capture either, and the lamps take the default of DD22**; nothing is ever
   sent to a non-Hue device by this driver (a fake dimmer in the project hears
   no `SendToDevice` of ours) and nothing is read after the activation;
10. the sessions: a room_on with no sync and a room_off drop silently; a
    `user_enable` click and a `user_disable` click return at once and a later
    room_off finds none; a hello that says the room is off drops a held
    capture taken with the room on; a bridge restart between the events keeps
    the capture (persisted, validated) and a restart with a hello that says off
    does not; a box that never says `sessions` gets #602's per-stop put-back;
11. #609: a source replaced, the offer, the click; a restored project with a
    reissued id: held; the Status tail's short form;
12. **the order of the box's messages**: a `room_off` followed within
    milliseconds by the STATE that carries `room` off: the return still runs
    (the STATE drops nothing); the STATE first, then the ROOM, the same; and a
    click session (`user_enable` with the room off) across the STATE that the
    stream's start produces survives to the disable click;
13. **a Navigator click with a capture held and nothing streamed** (a `room_on`
    at 19:00 captured Evening, a scene recalled at 20:30, the click at 21:00):
    the click's capture is the one returned; a programmed start in the same
    position keeps Evening; once a lamp has streamed a second click's capture
    is ignored;
14. **a captured-on lamp with no scene** under A2's default, by day and by
    night, and with `restore.EXACT_ON` set true in the fake: its exact state;
15. **the unbounded wait**: the fake bridge keeps a lamp streaming after the
    `room_off`; at 60 s the tree runs for the other lamps, the streaming lamp
    is skipped and Last Action says so;
16. **a bridge restart inside a pending return's wait** (a hello that says off:
    the return runs once) and **a restart with the return armed 3 minutes
    before** (dropped as a missed edge); the first lamp's `streamed` flag
    survives a reload within 5 s;
17. **two boxes, one shared lamp** (RC104): one capture per lamp from the first
    area, the lamp returned when the last session holding it ends;
18. **a `room_off` while the previous return's recall and fade are in flight**:
    no second return; a Room Off programming turn-off goes through and replaces
    the fade;
19. **Advanced Lighting guards**: a Watch scene that tracking already reports
    active at the read (its targets differ from the lamps' views as of
    `t_cap`): not captured; an all-off scene tracked active: none, the default
    applies; a call slower than `SLOW_MS`: the next trigger skips the agent;
    the members cache serves a second trigger with one request; a member whose
    proxy id the registry lacks and `proxy_of` resolves;
20. **the drops** of 2.2 step 5: a hello of off over a capture taken with the
    room on, the age cap, Forget Pairing: nothing is sent to any lamp and Last
    Action says so;
21. **the syncs with no session** (RC137): a Hue app start with the room off, an
    unbound stream, a room already on with no capture held: #602's per-stop
    put-back at every stop.

### 6.4 Documents, the manuals and the CHANGELOG

- **Manuals (J).** The Hue Bridge manual's section on syncing gains "When the
  room goes off after a sync": the three values; when the capture is taken (the
  room powering on or a sync started from a Navigator, as of a moment before)
  and when it comes back (the room powering off or a Navigator stopping the
  sync; a click to stop while the room is still on returns the scene from
  before the room powered on, DD19, OQ19), and that **inside a session (the
  room powered on, or a Navigator started the sync) a sync that stops by itself
  changes nothing: the lamps stay as the TV left them until then** (DD21), while
  a sync with no session (a Hue app start with the room off, a room that was
  already on when the bridge held no capture) is put back at its stop, lamp by
  lamp, as before (DD25, RC137); a capture that is dropped sends nothing and
  Last Action says so (2.2 step 5); what comes back and in what
  order (2.2); the Hue scene and the Advanced Lighting scene, said plainly
  that returning to an Advanced Lighting scene **activates it again, which
  re-runs every member (a dimmer changed during the film too) and the
  programming bound to its events, and that Put each lamp back only avoids it**
  (DD26), **that a Room Off programming that turns off only a scene's Control4
  dimmers is not seen by the bridge, so the activation can light them again**
  (the dealer's Room Off normally turns the Hue lamps off too, which is seen),
  that the route is the controller's own calls to its Advanced
  Lighting agent, undocumented by Control4, that it was verified on OS 3.4.3 on
  a date or is off (2.7), and that nothing leaves the controller; the
  room-wide override and its limits (2.4, DD5); the last ten seconds and the
  wait, and that Room Off programming that sets the lights is how a dealer
  keeps a room dark (2.5, DD3); the default when no scene was on, **for every
  sync light whether it was off or on**, and where
  "bright" comes from (2.6): a wall dimmer's or switch's ambient sensor bound to
  the sync box (one device), else the sun with 30 minutes of
  margin from the project's location, that without a sensor an overcast room
  reads bright (A2's "cloudy days" needs the binding), and that a Warm White
  Level of 0 turns the warm white off; the
  two fade properties and the warm-white level; the event Lights Put Back, its
  two variables (`Lights Put Back Area` and `Lights Put Back Result`, and why a
  two-box house conditions on the area), `Last Put-Back` and `Held Room State`;
  the pattern "when the room goes off, activate a Control4 scene" and that
  Sync Stopped is no longer the moment of the return; and that the scene before
  the room turned on, not the Watch look, is what comes back (DD17).
  The Hue Sync Box manual's Source Sync Modes section gains what happens when
  a source is replaced, renamed or restored (3.3, 3.5), that the guess is
  automatic and a stored mode is offered, the several-connections hint and
  that HDMI n Sync Mode belongs to the input.
- **Composer checklist (J).** New steps for RM1 to RM18 that are owner steps,
  and the house checks of 7, among them **a step after the install that reads
  the new properties, the list's third item, the event Lights Put Back, the two
  variables and the box's new connection and property** (as steps 166 and 168
  did for the sync box), and says what to do if one is missing (RM16); the
  step that binds one wall device's ambient output to the box (RM18).
- **CHANGELOG (coordinator)**, the lines for `## Unreleased` (the sub-section
  in brackets: the file has `Added`, `Changed` and `Fixed` there), written for
  owners and dealers, with the issue numbers. The A2 default below says "a sync
  light", off or on, and A3's Hue sensors are not mentioned while they ship off
  (DD2, OQ21):
  - [Changed] "Hue Bridge and Hue Sync Box: the room comes back as it was before the
    film. When the room powers on, or a sync is started from a Navigator or
    from programming (Start Sync, Toggle Sync), the Hue scene that is on (a
    lamp's, a room's or a zone's, a dynamic one or a time-based one) is
    remembered; when the room powers off, or a Navigator or programming stops
    the sync, it comes back: a Hue scene is recalled for its whole room or
    zone and fades up over Lights Come Up Over (10 s). The return of a
    Control4 Advanced Lighting scene that holds the sync lights is built but
    switched off in this release, until it has been measured on a controller
    running OS 3.4.3: meanwhile its Hue lights come back like any other, and
    programming on the bridge's new event Lights Put Back can activate it.
    Once the room has powered on or a sync was started from Control4, a sync
    that stops by itself changes nothing; a sync started any other way (the
    Hue app with the room off) is put back at its stop, light by light, as
    before. (When `als.ENABLED` is switched on after the probes, this line
    changes back to "an Advanced Lighting scene is activated again, which
    re-runs all of its lights and its programming".) Where no scene was
    on, every sync light, whether it was off or on, fades out in daylight and
    fades to a warm white at Warm White Level (40 %) when it is dim, by a wall
    dimmer's ambient sensor if one is bound to the box, else the sun (dark from
    30 minutes before sunset to 30 minutes after sunrise); a level of 0 for
    Warm White Level turns the warm white off. A command given in the last 10
    seconds before the room goes off, or while the lights wait to come back, is
    respected (#613)."
  - [Added] "Hue Bridge: After A Sync Ends has a third value, Put each lamp back only,
    which puts each lamp that synced back to its own state at the same moments,
    with the new fade times and no scene or activation; new event Lights Put
    Back with two variables, and Last Put-Back and Held Room State rows
    (#613)."
  - [Added] "Hue Sync Box: new Ambient Light Level connection and Ambient Bright From
    property, to use one wall dimmer's or switch's ambient sensor (optional,
    unbound changes nothing) (#613)."
  - [Added] "Hue Sync Box: a source replaced, renamed or restored from a backup keeps
    its Source Sync Mode where that is safe and is offered the old mode where
    it is not; nothing is ever applied to a different device by itself; Forget
    gone sources and a way to decline an offer; with several connections on
    the second output the box no longer picks the lowest silently (#609)."

### 6.5 Order, verification and done

1. The coordinator commits this contract on the branch, copies the Modern
   Forms `fan/sun.lua` and its spec to `build/restore-ref/` and opens the PR.
2. Writers A to N start together, in the background, at the model and effort
   `CLAUDE.md` names. While they run the coordinator does 5.6 and 5.9, adds the
   dev loop's `Run Lua` command (`docs/syncbox-probes.md` 2.1; it is not in
   `src/hue_bridge/bridge/devtools.lua` at 9b499db, and it is a prerequisite of
   the probes, so it is built first) so that the probe chunks of
   the research can run, and prepares the dev install (a `--dev` build served
   with `serve_install.py`, no `<capabilities>` change, no reboot).
   **`tools/build.sh` stages only git-tracked files** (`stage_tracked` reads
   `git ls-files --cached`), so before the dev build the coordinator runs `git
   add -N` on every new module and spec (`restore.lua`, `daylight.lua`,
   `als.lua`, `session.lua`, `triggers.lua`, `ambient.lua`, `fake_als.lua`), or
   the build ships without them; the research document is untracked until then
   too, and `check_links` reports its links as broken until it is added.
3. Each writer runs, before handing back, `luacheck` on its files,
   `busted` on its spec files and `python3 tools/lua_limits.py`; a new module
   has no `require` of anything not packaged and no Lua 5.2 feature.
4. The coordinator integrates, runs `tools/check.sh --strict` (lint, tests,
   limits, links), the end-to-end run and `tools/build.sh`, and reviews the
   diff against this contract.
5. **The probes AP1 to AP10** of the research's section 9 run on the house from
   the dev build **before the PR merges whenever the owner is free** (A1 says
   "measure it, then give it a try", and a beta that ships with the switch off
   before any probe has run only half does that), one step at a time, AP9
   and then AP10 last and alone; their findings go to #613 as comments with
   placeholders. They decide `als.ENABLED` and `daylight.USE_AGENT` (2.7, DD13),
   **flipped in the same PR**; the PR does not wait for the owner: if he is not
   free it merges with both `false` and a second PR flips them.
6. **Done** when: all checks pass; every RC and SC row has a spec or an e2e
   scenario or says in the PR why not; no `<capabilities>` change appears in
   a `driver.xml` diff (the box's new connection is not one); no coordinate,
   address, key or house name is in the diff; `docs/c4-lighting-guidelines.md`
   carries the D21 amendment; the manuals and the CHANGELOG say what 6.4 lists.
7. It ships as the next 2.0 prerelease. **After the install the Windows session
   binds one bedroom wall device's Ambient Light Level (Source) output to the
   box's new connection** (Composer's Connections, top-pane row to the lower
   list, under the standing approval, `docs/composer-remote.md`), after RM18
   has read which devices have one; without it A2's "cloudy days" is unmet on
   the house (2.6). The measurements of section 7 follow
   on the house, one step at a time; none blocks the build or the merge, and the
   build says in its notes whether the Advanced Lighting return is on and
   whether a wall sensor is bound.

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
| RM8 | A `room_on` with Debug Mode on both drivers: the box's first signal (its `proxy ... at N ms` line, [code: `driver.lua` 3783-3794]) against the bridge's scene-recall and lamp event times, for a Watch scene that is a Hue Scene recall and for one that is an Advanced Lighting scene (per-lamp targets), and in the followed-room wiring with its 1 s settle | the owner starts Watch once with the recorder on | `LOOKBACK_S` (DD20), RC12, RC13, RC66, `ASOF_READ_MAX_S` | 3 s and 3 s |
| RM9 | A room sensor's reading with the TV on, at night and in bright content, **at the capture, at the film's last frame and after the film; whether the sync's own lamps push the end reading past 100 lux** | needs a sensor: a tester's bridge or a borrowed sensor; **the house has none** | the 100 and 400 lux thresholds (DD2) and the capture's reading of 2.6 | `USE_HUE_SENSORS` stays false (the Hue branch is off until this measures its thresholds, DD2, OQ21); the sun is the house's live path |
| RM10 | **Settled for the house:** the project's latitude and longitude read as decimal text and the sun calculation runs on OS 3.4.3 [house: #584, #593; the Modern Forms project's Night line]; the controller's zone offset no longer matters (epoch seconds, DD13) | | the sun path (2.6) | the calculation; the clock stand-in when the location is unusable |
| RM11 | A lamp that is off turned on by one body `{ on, brightness, mirek, duration 10000 }`: does the fade start from 0 (the owner's eyes), does a gradient strip take the mirek | one PUT on one lamp | the warm white (2.6, RC50) | as designed |
| RM12 | **Answered on paper:** Hue's `geolocation` resource gives a sunset time and a day type and no sunrise [community: aiohue model], so it cannot give "sunrise plus 30"; an optional read-only look at its keys (never a value) on the VM would confirm | the VM, read-only, if wanted | DD13 | not used |
| RM13 | The id kind of the followed room's variable 1000 and of `GetBoundProviderDevice` (`GetDevices` on each; its own example treats the return as an id, which supports reading it as a proxy id, [assumed]), what `C4:GetDeviceData(id, "manufacturer")` and `"model"` answer for a protocol id, **and the whole text of the Source Sync Modes row as it stands (3.4)** | a read from the Windows session or the dev loop | SL1, SC9, 3.4 | lookups by the id and its other ids |
| RM14 | The Advanced Lighting agent: the probes **AP1 to AP10** of [`advanced-lighting-agent-research.md`](../advanced-lighting-agent-research.md) section 9 (find the agent; the project XML's agent items; the agent's variables and data; the scene list and the active scenes; one scene's members mapped to our Hue Light proxy ids; the Scheduler agent's sunrise and sunset; a census of the wall devices' variables (AP7, which only adds a variable route if one exists: the contract reads the sensor by its connection, DD24); the agent's events for the test scene; and the two writes, `ACTIVATE_SCENE` on a throwaway one-member scene (AP9) and then on a throwaway **mixed** scene, a Hue lamp and a dimmer (AP10: its `is_active`, the dimmer's re-drive, the burst's length at the bridge, tracking afterwards), each refused in code unless its gates hold), then, as a later check and no gate, a real mixed scene before a 20 s sync and after: its LED and Navigator state, and the lag of `is_active` behind an activation | the dev loop's `Run Lua` (a prerequisite, built first, 6.5) or the bridge's Lua command window driven by the Windows session; the throwaway scenes made and removed by the Windows session; AP8's stimulus a Composer activation, a Navigator tap only as its fallback, the plan's one owner step | `als.ENABLED` (2.7, DD11), `ASOF_READ_MAX_S`, `als.MATCH_TOL`, `als.SLOW_MS` and `als.BURST_S`; AP6: `daylight.USE_AGENT` (DD13) | both switches `false`: the Hue-state path and the calculation |
| RM15 | The house box's connections in Composer: exactly one input of the box has a connection? (SC20 changes the second output's behaviour: today the lowest input is taken silently) | a read from the Windows session before the install, or the reconcile's log line `connected: ...` once the beta runs | whether the house would lose its put-back target and `hdmiSource` | ships; the Status says `several HDMI connections` |
| RM16 | After the Update Driver in place: do the three new properties, the list's third item, the event Lights Put Back, the two variables, the two read-only rows, and the box's connection and property appear without a controller reboot | a read from the Windows session, in Programming and on the properties | 2.8's [assumed] | assumes yes; the checklist step says what to do if not |
| RM17 | The `SELECT` parameter keys of one Navigator press (the room device id and the menu name the command carries) | one press with Debug Mode on, read from the box's existing log line | what the box may log about a click (5.8b); the build does not depend on it | none |
| RM18 | The box's room's wall devices: which have an "Ambient Light Level (Source)" output (a Connections read from the Windows session); on a dev build bind one to the box, log readings for a minute with the sensor covered and uncovered, confirm that a driver update then needs the re-bind and that unbinding returns the device to Independent; **read the source binding id of the house's wall switch and dimmer (the re-bind persists the one `OnBindingChanged` reports and defaults to 400, measured on a keypad dimmer only)**; calibrate the raw value in that room (night with the lamps off, evening with the lamps on, overcast noon, sunny noon, the TV on) | a read from the Windows session, then the dev loop | the default of Ambient Bright From (DD24), RC123 to RC127 | 50; unbound |

Parked, because each needs more than a minute or other hardware: a scene's
status after a bridge reboot; a lamp that is unreachable at a recall and
returns (does it catch up); two areas that share a lamp; a week of the
default fades.
