# hdmi-sync-contracts: history

Sections moved out of [`hdmi-sync-contracts.md`](../hdmi-sync-contracts.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## C1. `src/hue_syncbox/driver.xml`

- **Basics.** `<name>Hue Sync Box</name>`, manufacturer Philips Hue, model
  "Hue Play HDMI Sync Box (local API)", `control` `lua_gen`,
  `controlmethod` `ip` (lower case, #610), `minimum_os_version` 3.3.0, `<script jit="1">`.

### C1.1 Proxies

| Id | Proxy | Name | Why |
|---|---|---|---|
| 5001 | `avswitch` | Hue Sync Box | The HDMI switch (design 5.1) |
| 5002 | `uibutton` | Hue Sync | Toggles sync; icon on/off (design 5.6, O7, O16) |
| 5003 | `uibutton` | Sync Brighter | Brightness +10 points |
| 5004 | `uibutton` | Sync Dimmer | Brightness −10 points |
| 5005 | `uibutton` | Sync Intensity | The next intensity; icon shows the current one |

### C1.2 Connections (fixed for good once released)

| Id | Type | Name | Consumer | Class | Proxy binding |
|---|---|---|---|---|---|
| 1000–1003 | 5 video | HDMI 1 … HDMI 4 | True | `HDMI` | 5001 |
| 2000 | 5 video | HDMI Out | False | `HDMI` | 5001 |
| 3000–3003 | 6 audio | HDMI 1 … HDMI 4 | True | `HDMI` | 5001 |
| 4000 | 6 audio | HDMI Out | False | `HDMI` | 5001 |
| 1 | 1 control | Hue Bridge | True | `HUE_SYNCBOX` | — |

Input n of the box is video 999+n and audio 2999+n. The output is 2000 and
4000. All four inputs exist on every model (design 5.1).

Left out on purpose, for every wiring of design 5.8
([`syncbox-wirings-research.md`](../syncbox-wirings-research.md) §7.1): **no
room binding** (a room's video endpoint stays the TV) and **no Power
Manager binding**. The AV connections are frozen in practice, not only
add-only: the capability counts must match them, so adding one later is a
capability change and a controller reboot. Properties and actions can still
be added.

### C1.3 Capabilities (frozen before `v2.0-beta.1`)

- `video_consumer_count` 4, `video_provider_count` 1.
- `audio_consumer_count` 4, `audio_provider_count` 1.
- `can_switch` True, `has_discrete_input_select` True.
- `can_switch_separately` False, `requires_separate_switching` False.
- `can_upclass` False, `can_downclass` False.
- Every volume, mute, tone and loudness capability False.
- `has_audio_signal_sense` False, `has_video_signal_sense` False.
- Stage 4 adds `navigator_display_option` for the Hue Sync and Sync
  Intensity buttons (their icons); that beta needs one controller reboot,
  and the frame is final from then (stage 2 contract §9a).

### C1.4 Properties

| Name | Type | Values / default | Read-only |
|---|---|---|---|
| Driver Version | STRING | the build (`<build>-dev` on dev builds) | yes |
| Debug Mode | LIST | Off, On / Off (turns itself Off after 8 h, #493) | no |
| Status | STRING | e.g. `Syncing video on HDMI 2 (Apple TV) to Living Room TV` | yes |
| Online | STRING | `Online` / `Offline since <time>` | yes |
| Last Action, Last Action (2)–(6) | STRING | as on the bridge | yes |
| Sync Box | STRING | the box's name in the Hue Sync app | yes |
| Model | STRING | e.g. `Hue Play HDMI Sync Box 8K (HSB2)` | yes |
| Firmware | STRING | the box's version and API level. Since #602 ([`syncbox-awake-design.md`](../syncbox-awake-design.md) 4.9) also its automatic update hour on the controller's clock and an update waiting: `3.6.0 (API level 14); updates at 03:00; update 3.7.0 waiting`, or `; automatic updates off` | yes |
| Box ID | STRING | the paired `uniqueId` | yes |
| Box Address | STRING | the address in use | yes |
| Sync Boxes Found | DYNAMIC_LIST | the boxes discovery found, for Pair Sync Box | no |
| Entertainment Area | DYNAMIC_LIST | the box's areas by name; selecting one writes `hueTarget` | no |
| Inputs | STRING | `1 Apple TV (on), 2 PlayStation, 3 —, 4 —`; one input on HSB3 | yes |
| Sync | STRING | `Video, high, brightness 100 %` or `Off (passthrough)` or `Power save` | yes |
| Bridge Link | STRING | `Hue Bridge 001788fffe123abc, connected` / `busy` / `invalid area` / `not linked` | yes |
| HDMI 1 Sync Mode … HDMI 4 Sync Mode | LIST | Automatic, Video, Game, Music, Do not sync / Automatic (by the input's type; an audio-only route is Music; design 5.3, O5). HSB3 shows only HDMI 1 | no |
| Day Starts, Night Starts | STRING | `07:00`, `22:00` (24-hour; checked). **Removed 2026-12-04** (#603, [`syncbox-levels-design.md`](../syncbox-levels-design.md) LD1, 2.1, 2.2): the periods go with no property in their place; an update drops the rows and their values, and each room session gets brightness 200 and `intense` once (3.2, 3.3) | no |
| Evening Starts | STRING | `-60` minutes from sunset (minutes, checked). **Removed 2026-12-04** (#603, LD1, 2.1) | no |
| Day Intensity, Evening Intensity, Night Intensity | LIST | Subtle, Moderate, High, Intense / High, Moderate, Subtle. **Removed 2026-12-04** (#603, LD1, 2.1) | no |
| Day Brightness, Evening Brightness, Night Brightness | RANGED_INTEGER | 0–200 % / 100, 100, 70. **Removed 2026-12-04** (#603, LD1, 2.1) | no |
| At Room Off | LIST | Power save, Stop syncing and keep the picture / Power save (O6). **Removed 2026-12-04** (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) AD1, 3.2): Room Off stops syncing and keeps the picture, and the box rests awake; an install that had Power save selected stops syncing at Room Off (3.3) | no |
| When The Source Leaves The Box | LIST | Stop syncing and keep the picture, Power save / Stop syncing and keep the picture (O6). **Removed 2026-12-04** (#602, AD1, 3.2): a source that leaves the box stops syncing and keeps the picture | no |
| Input Switching | STRING | what the box does by itself: `By the box: HDMI CEC and hot-plug; auto-sync on HDMI 1, 2`. **Since 2026-12-04** (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) AD6, 4.9): `Kept off by Control4`, naming a key the box refuses, one that keeps coming back on, or `linkAutoSync` that stays the box's own (Follow Room None on a second output, N4) | yes |
| When Sync Ends By Itself | LIST | Resume after an HDMI change only, Resume unless someone stopped it, Leave it / Resume after an HDMI change only (#586, [`syncbox-resync-design.md`](../syncbox-resync-design.md) 8). **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) N5, section 9): with the box's auto-sync kept off, `Leave it` means a resync ends the sync and nothing resumes it | no |
| Sync Interruptions | STRING | `none`, `5 in the last 24 h; last 20:41, 3 s, resumed`, `Not kept: Control4 has not started this sync` (#586, 7.3) | yes |
| Periods | STRING | the current period and the sunset's source, e.g. `Day until 18:00. No location is set in the project: 19:00 stands in for sunset` (stage 4, #568). **Removed 2026-12-04** (#603, [`syncbox-levels-design.md`](../syncbox-levels-design.md) LD1, 2.1): with the sunset look-up | yes |

### C1.5 Actions

| Action | Parameters | Does |
|---|---|---|
| Pair Sync Box | Box (DYNAMIC_LIST: the Sync Boxes Found, or "Type an address"), Address (STRING) | Identity check, then a 2-minute window for the button |
| Sync Box Settings | What (CUSTOM_SELECT, as Pair Sync Box: Let Control4 choose inputs; Restore the box's input switching; the wiring choices and their Restore; the name choices while the names differ; Resume Sync Now while the Resume Guard has released and Control4's plan still says sync, #586). **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) 4.9, 7.2, 4.6): Let Control4 choose inputs and Restore the box's input switching are gone, since the driver keeps the box's own automations off by itself; added, each listed only while it applies: `Wake the box again on HDMI n now` (the cure of a sync with no picture; `Re-seat HDMI n now` under the re-seat), `Repair a sync with no picture by itself again` (the cure watch) and `Wake the box while the room is off again` (the sink watch) | The offers (design 5.4, 5.8; stage 4) |
| Diagnostics | What (LIST: Check the box now; Read everything from the box now; Show the box's raw state in the Lua output) | As the bridge's Diagnostics |
| Forget Pairing | Confirm (LIST: No, Yes) | Deletes the registration; keeps the device. Since #602 ([`syncbox-awake-design.md`](../syncbox-awake-design.md) 4.9): first puts back the box's own settings the driver turned off and reads them, then deletes the registration |

### C1.6 Commands (programming)

| Command | Parameters |
|---|---|
| Start Sync | —. **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](../syncbox-levels-design.md) 2.2, 4.2): sends `{"syncActive": true}` only, with no period's levels; its description: `Start syncing NAME` |
| Stop Sync | — |
| Toggle Sync | — |
| Set Sync Mode | Mode (LIST: Video, Music, Game) |
| Set Intensity | Intensity (LIST: Subtle, Moderate, High, Intense) |
| Next Intensity | — (Subtle → Moderate → High → Intense → Subtle). **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](../syncbox-levels-design.md) LD5, 4.2): steps down, Intense → High → Moderate → Subtle → Intense, and a value not known gives Intense; its description: `Step the sync intensity of NAME down to the next one (Intense, High, Moderate, Subtle, Intense)` |
| Set Brightness | Brightness (RANGED_INTEGER 0–200 %, where 100 % leaves the picture's brightness as is) |
| Adjust Brightness | Step (RANGED_INTEGER −200 to 200; the buttons send ±10) |
| Set Entertainment Area | Area (DYNAMIC_LIST) |
| Apply Sync Settings | Mode, Intensity, Brightness, Area, Start (LIST: Leave, Start, Stop): each optional, sent as one PUT, the mode before the intensity |
| Power Save | —. **Refused since 2026-12-04** (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) AD7, 3.4): kept in its place for old programming; it sends nothing, and Last Action says the box stays awake. Its description: `Kept for old programming: does nothing, the box stays awake` |
| Wake | — |
| Select HDMI Input | Input (LIST: HDMI 1 … HDMI 4). Its description warns that the Control4 room does not follow it. |
| Get Ready (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) 5.4) | —. Wakes the box and puts it on Control4's input where the wiring names one; starts no sync |

### C1.7 Events (ids fixed; never renumbered)

| Id | Event |
|---|---|
| 1 | Sync Started |
| 2 | Sync Stopped |
| 3 | Sync Mode Changed |
| 4 | Intensity Changed |
| 5 | Brightness Changed |
| 6 | HDMI Input Changed |
| 7 | Entertainment Area Changed |
| 8 | Sync Taken Over (the box replaced another app's sync, O12) |
| 9 | Powered On |
| 10 | Power Save |
| 11 | Online |
| 12 | Offline |
| 13 | Sync Interrupted (an HDMI resync paused sync; the Resume Guard holds, #586) |
| 14 | Sync Resumed |
| 15 | Sync Resume Given Up |
| 16 | Sync Ready (#602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) 5.4, 5.5) |
| 17 | Sync Not Ready (#602) |

Since #602 ([`syncbox-awake-design.md`](../syncbox-awake-design.md) 3.4,
7.5): Powered On and Power Save fire for the rare sleep the box still takes
and for the driver's wake after it. A cure that brings the sync back fires
none of 1 to 3, 9, 10, 13, 14, 16 and 17, and a re-seat does not fire 6:
the driver's own repair of a few seconds is held out of Control4's view.

### C1.8 Conditionals

| Conditional | Type |
|---|---|
| Sync Active | BOOL |
| Sync Mode | LIST: Video, Music, Game, Off |
| Intensity | LIST: Subtle, Moderate, High, Intense |
| HDMI Input | LIST: HDMI 1 … HDMI 4 |
| Brightness | NUMBER |
| Powered On | BOOL |
| Online | BOOL |
| Sync Ready (`BOOL_SYNC_READY`; #602, [`syncbox-awake-design.md`](../syncbox-awake-design.md) 5.4) | BOOL |

### C1.9 Variables (`C4:AddVariable` in this order, in `OnDriverInit`)

1. SYNC_ACTIVE (BOOL)
2. SYNC_MODE (STRING: video, music, game, off)
3. INTENSITY (STRING)
4. BRIGHTNESS (NUMBER, 0–200)
5. HDMI_INPUT (INT, 1–4)
6. HDMI_INPUT_NAME (STRING)
7. ENTERTAINMENT_AREA (STRING, the name)
8. POWER (STRING: on, powersave)
9. ONLINE (BOOL)
10. SYNC_INTERRUPTED (BOOL; never persisted; #586)
11. SYNC_READY (BOOL; volatile like SYNC_INTERRUPTED, starts at 0, never
    persisted; #602, [`syncbox-awake-design.md`](../syncbox-awake-design.md)
    5.4, 5.5)

Every variable is set before the event that reports its change fires. At
start, variables come from persisted values, and no event fires for a value
that did not change (design 5.5).

**Manual and scheduled values.** The period's intensity and brightness
apply when sync starts and at each period boundary. A manual change
(buttons, commands, remotes) holds until the source changes or sync stops,
and the period boundaries skip it while it holds (design 5.3).
**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](../syncbox-awake-design.md) 7.4, 7.6): a cure's
stop, inside its window, is no sync stop: a hand-set hold stays, and the
cure's start carries the levels the box had. A level or sync-mode write
from Control4 during a cure's seconds is folded into the cure's start.
**Superseded 2026-12-04** (#603,
[`syncbox-levels-design.md`](../syncbox-levels-design.md) LD1 to LD3, 3.2 to
3.5, 4.2, 4.3): no period, no boundary and no hold remain. When a room
turns on and Control4 syncs, the driver writes brightness 200 and `intense`
for video, game and music once, and sends neither again until the room's
next off edge (3.4); a change from the Hue app, the box or programming
stays for that session. Control4's level commands claim their field when
they land, and the session's write leaves a claimed field out. INTENSITY,
BRIGHTNESS and events 4 and 5 follow the read that shows the write, as for
any change. Of the #602 note, the hold is gone; the fold stands, and a
level folded into the cure's start claims when that start lands (LC40).
