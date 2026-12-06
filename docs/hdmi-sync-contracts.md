# 2.0 contracts: the Hue Sync Box driver, its messages and the bridge's changes

The contracts that go with [`hdmi-sync-design.md`](hdmi-sync-design.md)
(#514). Status: **reviewed with the owner on 2026-11-13** (decisions O1 to
O16 of the design, section 10). Names, ids and texts here become fixed at
release. Each builder works against this text and nothing else, and a
change to it goes through the coordinator.

**Amended 2026-12-04 (#602):** the box rests awake and Control4 runs it
([`syncbox-awake-design.md`](syncbox-awake-design.md), decisions AD1 to
AD12, its 2.6 and 16.4). Rows and paragraphs it changes keep their text and
carry a dated note or a "(#602)" mark; names and ids it adds are marked
the same way and become fixed at release like the rest.

**Amended 2026-12-04 (#603):** the time-of-day periods are removed and the
sync's levels are set once per room session
([`syncbox-levels-design.md`](syncbox-levels-design.md), decisions LD1 to
LD7, its 2.1 and 9.5). Rows and paragraphs it changes keep their text and
carry a dated note marked #603 (C1.4, C1.6, C1.9, C3, C4); it adds no name
or id that programming sees.

- C1 is the box driver's Composer and programming surface (`driver.xml`).
- C2 is the part of the box's API the driver uses, and the state model.
- C3 is the Lua modules and their interfaces.
- C4 is AV routing and sequencing.
- C5 is the messages between the bridge and the box.
- C6 is the bridge's changes.
- C7 is the light, zone light and scene changes while lamps stream.
- C8 is tests, fixtures and placeholders.
- C9 is build, release and docs.

Facts marked [verified] or [assumed] in the research stay as marked there. A
contract item that rests on an [assumed] fact names the probe or check that
settles it.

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
([`syncbox-wirings-research.md`](syncbox-wirings-research.md) §7.1): **no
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
| Firmware | STRING | the box's version and API level. Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) 4.9) also its automatic update hour on the controller's clock and an update waiting: `3.6.0 (API level 14); updates at 03:00; update 3.7.0 waiting`, or `; automatic updates off` | yes |
| Box ID | STRING | the paired `uniqueId` | yes |
| Box Address | STRING | the address in use | yes |
| Sync Boxes Found | DYNAMIC_LIST | the boxes discovery found, for Pair Sync Box | no |
| Entertainment Area | DYNAMIC_LIST | the box's areas by name; selecting one writes `hueTarget` | no |
| Inputs | STRING | `1 Apple TV (on), 2 PlayStation, 3 —, 4 —`; one input on HSB3 | yes |
| Sync | STRING | `Video, high, brightness 100 %` or `Off (passthrough)` or `Power save` | yes |
| Bridge Link | STRING | `Hue Bridge 001788fffe123abc, connected` / `busy` / `invalid area` / `not linked` | yes |
| HDMI 1 Sync Mode … HDMI 4 Sync Mode | LIST | Automatic, Video, Game, Music, Do not sync / Automatic (by the input's type; an audio-only route is Music; design 5.3, O5). HSB3 shows only HDMI 1 | no |
| Day Starts, Night Starts | STRING | `07:00`, `22:00` (24-hour; checked). **Removed 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 2.1, 2.2): the periods go with no property in their place; an update drops the rows and their values, and each room session gets brightness 200 and `intense` once (3.2, 3.3) | no |
| Evening Starts | STRING | `-60` minutes from sunset (minutes, checked). **Removed 2026-12-04** (#603, LD1, 2.1) | no |
| Day Intensity, Evening Intensity, Night Intensity | LIST | Subtle, Moderate, High, Intense / High, Moderate, Subtle. **Removed 2026-12-04** (#603, LD1, 2.1) | no |
| Day Brightness, Evening Brightness, Night Brightness | RANGED_INTEGER | 0–200 % / 100, 100, 70. **Removed 2026-12-04** (#603, LD1, 2.1) | no |
| At Room Off | LIST | Power save, Stop syncing and keep the picture / Power save (O6). **Removed 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD1, 3.2): Room Off stops syncing and keeps the picture, and the box rests awake; an install that had Power save selected stops syncing at Room Off (3.3) | no |
| When The Source Leaves The Box | LIST | Stop syncing and keep the picture, Power save / Stop syncing and keep the picture (O6). **Removed 2026-12-04** (#602, AD1, 3.2): a source that leaves the box stops syncing and keeps the picture | no |
| Input Switching | STRING | what the box does by itself: `By the box: HDMI CEC and hot-plug; auto-sync on HDMI 1, 2`. **Since 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD6, 4.9): `Kept off by Control4`, naming a key the box refuses, one that keeps coming back on, or `linkAutoSync` that stays the box's own (Follow Room None on a second output, N4) | yes |
| When Sync Ends By Itself | LIST | Resume after an HDMI change only, Resume unless someone stopped it, Leave it / Resume after an HDMI change only (#586, [`syncbox-resync-design.md`](syncbox-resync-design.md) 8). **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) N5, section 9): with the box's auto-sync kept off, `Leave it` means a resync ends the sync and nothing resumes it | no |
| Sync Interruptions | STRING | `none`, `5 in the last 24 h; last 20:41, 3 s, resumed`, `Not kept: Control4 has not started this sync` (#586, 7.3) | yes |
| Periods | STRING | the current period and the sunset's source, e.g. `Day until 18:00. No location is set in the project: 19:00 stands in for sunset` (stage 4, #568). **Removed 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 2.1): with the sunset look-up | yes |

### C1.5 Actions

| Action | Parameters | Does |
|---|---|---|
| Pair Sync Box | Box (DYNAMIC_LIST: the Sync Boxes Found, or "Type an address"), Address (STRING) | Identity check, then a 2-minute window for the button |
| Sync Box Settings | What (CUSTOM_SELECT, as Pair Sync Box: Let Control4 choose inputs; Restore the box's input switching; the wiring choices and their Restore; the name choices while the names differ; Resume Sync Now while the Resume Guard has released and Control4's plan still says sync, #586). **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) 4.9, 7.2, 4.6): Let Control4 choose inputs and Restore the box's input switching are gone, since the driver keeps the box's own automations off by itself; added, each listed only while it applies: `Wake the box again on HDMI n now` (the cure of a sync with no picture; `Re-seat HDMI n now` under the re-seat), `Repair a sync with no picture by itself again` (the cure watch) and `Wake the box while the room is off again` (the sink watch) | The offers (design 5.4, 5.8; stage 4) |
| Diagnostics | What (LIST: Check the box now; Read everything from the box now; Show the box's raw state in the Lua output) | As the bridge's Diagnostics |
| Forget Pairing | Confirm (LIST: No, Yes) | Deletes the registration; keeps the device. Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) 4.9): first puts back the box's own settings the driver turned off and reads them, then deletes the registration |

### C1.6 Commands (programming)

| Command | Parameters |
|---|---|
| Start Sync | —. **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.2, 4.2): sends `{"syncActive": true}` only, with no period's levels; its description: `Start syncing NAME` |
| Stop Sync | — |
| Toggle Sync | — |
| Set Sync Mode | Mode (LIST: Video, Music, Game) |
| Set Intensity | Intensity (LIST: Subtle, Moderate, High, Intense) |
| Next Intensity | — (Subtle → Moderate → High → Intense → Subtle). **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD5, 4.2): steps down, Intense → High → Moderate → Subtle → Intense, and a value not known gives Intense; its description: `Step the sync intensity of NAME down to the next one (Intense, High, Moderate, Subtle, Intense)` |
| Set Brightness | Brightness (RANGED_INTEGER 0–200 %, where 100 % leaves the picture's brightness as is) |
| Adjust Brightness | Step (RANGED_INTEGER −200 to 200; the buttons send ±10) |
| Set Entertainment Area | Area (DYNAMIC_LIST) |
| Apply Sync Settings | Mode, Intensity, Brightness, Area, Start (LIST: Leave, Start, Stop): each optional, sent as one PUT, the mode before the intensity |
| Power Save | —. **Refused since 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD7, 3.4): kept in its place for old programming; it sends nothing, and Last Action says the box stays awake. Its description: `Kept for old programming: does nothing, the box stays awake` |
| Wake | — |
| Select HDMI Input | Input (LIST: HDMI 1 … HDMI 4). Its description warns that the Control4 room does not follow it. |
| Get Ready (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) 5.4) | —. Wakes the box and puts it on Control4's input where the wiring names one; starts no sync |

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
| 16 | Sync Ready (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) 5.4, 5.5) |
| 17 | Sync Not Ready (#602) |

Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) 3.4,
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
| Sync Ready (`BOOL_SYNC_READY`; #602, [`syncbox-awake-design.md`](syncbox-awake-design.md) 5.4) | BOOL |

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
    persisted; #602, [`syncbox-awake-design.md`](syncbox-awake-design.md)
    5.4, 5.5)

Every variable is set before the event that reports its change fires. At
start, variables come from persisted values, and no event fires for a value
that did not change (design 5.5).

**Manual and scheduled values.** The period's intensity and brightness
apply when sync starts and at each period boundary. A manual change
(buttons, commands, remotes) holds until the source changes or sync stops,
and the period boundaries skip it while it holds (design 5.3).
**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md) 7.4, 7.6): a cure's
stop, inside its window, is no sync stop: a hand-set hold stays, and the
cure's start carries the levels the box had. A level or sync-mode write
from Control4 during a cure's seconds is folded into the cure's start.
**Superseded 2026-12-04** (#603,
[`syncbox-levels-design.md`](syncbox-levels-design.md) LD1 to LD3, 3.2 to
3.5, 4.2, 4.3): no period, no boundary and no hold remain. When a room
turns on and Control4 syncs, the driver writes brightness 200 and `intense`
for video, game and music once, and sends neither again until the room's
next off edge (3.4); a change from the Hue app, the box or programming
stays for that session. Control4's level commands claim their field when
they land, and the session's write leaves a claimed field out. INTENSITY,
BRIGHTNESS and events 4 and 5 follow the read that shows the write, as for
any change. Of the #602 note, the hold is gone; the fold stands, and a
level folded into the cure's start claims when that start lands (LC40).

## C2. The box's API as the driver uses it

From `syncbox-api-research.md` §2. The base is `https://<address>/api/v1`,
with `Authorization: Bearer <token>` on keyed requests.

| Request | Keyed | Used for |
|---|---|---|
| `GET /api/v1/device` | no | Identity before pairing and before every first keyed request (C3, `identity`) |
| `POST /api/v1/registrations` `{appName, instanceName}` | no | Pairing; answers code 16 until the button is held, then `{registrationId, accessToken}` |
| `DELETE /api/v1/registrations/<id>` | yes | Forget Pairing |
| `GET /api/v1` | yes | The whole state, every poll |
| `PUT /api/v1/execution` | yes | `mode`, `syncActive`, `hdmiActive`, `hdmiSource`, `hueTarget`, `brightness`, `incrementBrightness`, the mode's `intensity` |
| `PUT /api/v1/behavior` | yes | Only on the offers' clicks: per input `input<n>.cecInputSwitch`, `input<n>.hpdInputPortSwitch` (API level 10) and `input<n>.linkAutoSync`; on HSB1 and HSB2 the box-wide `hpdInputSwitch` (`syncbox-api-research.md` §2.8). **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD6, AD10, 4.9): by the driver itself, with no click, for the box's own automations: `inactivePowersave`, `cecPowersave`, `usbPowersave`, `hpdInputSwitch` and per input `cecInputSwitch`, `hpdInputPortSwitch`, `linkAutoSync`, each set to 0 and only where the last read showed it on (`linkAutoSync` not on a second output with Follow Room None, N4); the recorded values go back at Forget Pairing and, best effort, at the device's removal. By a click only for the wiring (`arcBypassMode`, `soloMode`) |

- **`appName`** is `c4-hue`. **`instanceName`** is the Control4 device's
  name, cut to the box's limit.
- **Polling:** every 5 s while the box is on, 30 s in power save, 1 s after
  a command, and at once on a bridge hint (at most once per 2 s). It backs
  off to 60 s after failures. Connect timeout 3 s, total 6 s; one request
  in flight; bodies over 256 KB refused.
- **Amended 2026-12-04** (#602,
  [`syncbox-awake-design.md`](syncbox-awake-design.md) AD11, 4.8): events
  first, the timer only where no event can replace it. A bridge hint reads
  at once (at most once per 2 s); any write, Control4's or the driver's own,
  reads 1 s later and then every 5 s for 30 s (`AFTER_WRITE_MS`). The timer:
  2 s while a sync runs under the Resume Guard; 5 s in a session that does
  not sync or syncs unguarded; **60 s at rest** (`IDLE_MS`), awake or
  asleep; 30 s while asleep during a session; 60 s after three failures. A
  cure reads every second for at most 35 s, a re-seat for at most 15 s; an
  input put-back and a plan stop each add one confirming read 1 s later.
- **The driver's own execution writes** (#602,
  [`syncbox-awake-design.md`](syncbox-awake-design.md) 4.3, 7.4, 8.2, 8.4):
  the keep-awake wake `{"hdmiActive": true}` alone, in a PUT of its own
  (AR2); the cure's `{"mode": "powersave"}` on the wired input, its wake
  alone and its start (the one power save the driver sends, R7); the input
  put-back `{"hdmiSource": ...}` alone; and the plan stop
  `{"syncActive": false}` for a sync Control4 did not ask for while its plan
  says off or Do not sync. Each carries its own tag and none counts as
  Control4's word.
- **Offline** after 5 minutes without an answer, as #428.

**The state model** (`syncbox/state.lua` builds it from `GET /api/v1`; every
value through `num.lua`, every text capped by `http.peer_text`):

| Field | From | Values |
|---|---|---|
| `id`, `name`, `model`, `firmware`, `api_level` | `device` | `model` is one of `HSB1`, `HSB2`, `HSB3`, `HSC001`, else `unknown` |
| `inputs` | `hdmi.input1`…`input4` | a list of `{n, name, type, status}`, as many as the box has |
| `power` | `execution.hdmiActive` | `on` / `powersave` |
| `mode` | `execution.mode` | `video`, `music`, `game`, `passthrough`, `powersave`, `unknown` |
| `syncing` | `execution.syncActive` | true / false |
| `input` | `execution.hdmiSource` | 1–4 |
| `area` | `execution.hueTarget` | the id, and its name from `hue.groups` |
| `brightness` | `execution.brightness` | 0–200 |
| `intensity` | `execution.<mode>.intensity` | `subtle`, `moderate`, `high`, `intense` |
| `bridge` | `hue.bridgeUniqueId`, `hue.connectionState` | the id, and the state (`connected`, `streaming`, `busy`, `invalidgroup` …) |
| `standalone` | `hue.operatingMode` (API level 14) | true on an HSB3 in standalone mode |
| `behavior` | `behavior` | the input switching and auto-sync flags, for Input Switching and the offers. **Amended 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) 4.9): all seven keys of the box's own automations (the four box-wide, the three per input), for the driver's own settings write and the Input Switching row; the wiring keys as before |
| `awake`, `picture` (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) 4.1, 6.1) | `execution`, `hdmi` | `awake`: true in passthrough or a sync mode with `hdmiActive` true, false in power save, nil when the two disagree; `picture`: true for real specs with `videoSyncSupported` true, false for "no signal" specs with the flag not true, nil otherwise |
| `action`, `update`, `update_available` (#602, 4.5, 4.9) | `device` | the firmware action (`none` at rest; gate 5 of keep-awake), the automatic update and its hour, an update waiting |

Unknown values never stop the driver. A field a model lacks is absent, never
required.

## C3. Lua modules (`src/hue_syncbox/`)

`driver.lua` wires these modules together, as the bridge's `driver.lua`
does. Each module has its own spec.

| Module | Interface (sketch; builders refine names, never behaviour) |
|---|---|
| `syncbox/client.lua` | `client.new(ctx)`; `c:get(path, cb)`, `c:put(path, body, cb)`, `c:post(path, body, cb)`, `c:delete(path, cb)`; `cb(ok, status, decoded, err)`. Uses `common/https.lua`. One request in flight, a queue behind it, keyed only after `identity:ok()`. |
| `syncbox/identity.lua` | `identity.new(ctx)`; `i:check(address, cb)`: TLS self-check plus `GET /device` and its `uniqueId`; `i:ok()`; `i:recheck(cb)` |
| `syncbox/pairing.lua` | `pairing.new(ctx)`; `p:open(address, done)`: the 2-minute window, POST once a second, the N-9 rule; `p:forget(done)` |
| `syncbox/poller.lua` | `poller.new(ctx)`; `p:start()`, `p:stop()`, `p:soon(reason)` (after a command or a hint); the cadence of C2 |
| `syncbox/state.lua` | `state.from_api(raw, prev)` → the model of C2 plus the list of changes since `prev` |
| `syncbox/queue.lua` | `queue.new(ctx)`; `q:set(fields, tag)` coalesces execution fields to their latest; `q:flush()`: one PUT, mode before intensity; `on_done(tag, ok, state)` |
| `syncbox/av.lua` | The proxy side of C4: `av.received(command, params)` → intents for the queue; `av.confirm(state)` → `INPUT_OUTPUT_CHANGED`, `ON`, `OFF` notifies |
| `syncbox/discovery.lua` | `_huesync._tcp` through `common/mdns.lua`, with the #490 rules; candidates are listed only after their id answered over the pinned connection |
| `syncbox/link.lua` | The `HUE_SYNCBOX` binding (C5) |
| `syncbox/programming.lua` | Commands, events, conditionals and variables (C1.6–C1.9) |
| `syncbox/offers.lua` | The Sync Box Settings choices and Attention |
| `syncbox/guard.lua` | The Resume Guard (#586, [`syncbox-resync-design.md`](syncbox-resync-design.md) 3, 6.2): the intent, the evidence ladder, the hold and the gated resume; the Control4 view |
| `syncbox/periods.lua` | The Day, Evening and Night periods: `periods.new(ctx)`, `p:current(now)`, `p:next_boundary(now)`, the sunset source (the Scheduler Agent's daily sunset entry if a driver hears it fire, else the sunset computed from the project's location; a clock time stands in when neither works); and the manual hold. **Removed 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 2.1, 2.2): the module goes whole, with its boundary timer and its holds; their PersistData key `syncbox_period_holds` is deleted once at late init |
| `syncbox/awake.lua` (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) section 4, 16.2) | Keep-awake: `awake.new(ctx)`; `a:observe(model)`, `a:failed()`, `a:started(origin)`, `a:room_off()`, `a:status()`, `a:reset(why)`. Wakes a box that sleeps with `{"hdmiActive": true}` alone, within its gates and back-off, and holds a wake where it could turn a TV on (R5) |
| `syncbox/seat.lua` (#602, sections 5 to 8, 16.2) | The seat record and the inputs at risk, the start recipes (`s:start_plan`), the no-picture watchdog, the cure (and the re-seat behind `seat.REMEDY`), the input put-back during a session, the stop of a sync Control4 did not ask for, the cure's window and the view held through it |
| `syncbox/own.lua` (#602, 4.9, 16.2) | The box's own automations kept off: `own.new(ctx)`; `o:observe(model)`, `o:record()`, `o:restore(done)` (Forget Pairing), `o:restore_blind()` (`OnDriverRemovedFromProject`), `o:row()`, `o:reset(why)` |
| `syncbox/levels.lua` (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) section 3, 9.2) | The session's levels: `levels.new(ctx)`; `l:observe(model)`, `l:started(origin)`, `l:room_off(source)`, `l:claim(field, mode)`, `l:baseline(kind)`, `l:followed()`, `l:reset(why)`, `l:status()`, `l:describe()`. Once per room session, at the read that shows a Control4 start land, writes brightness 200 and `intense` for the three modes, leaving out what Control4 claimed; one record per box, persisted under `syncbox_levels` |

Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) 16.2):
`offers.lua` keeps the wiring offer, its Restore, Resume Sync Now and the
repair choices, and the input-switching choices are gone; `queue.lua` takes
`{ alone = true }` (a wake in a PUT of its own, AR2); `client.lua` takes
`{ final = true }` for the one request of `OnDriverRemovedFromProject`;
`poller.lua` gains `IDLE_MS`, `AFTER_WRITE_MS` and `p:set_idle(flag)` (4.8);
`state.lua` gains the fields of C2; `guard.lua` reads the seat module's
window (section 9); `av.lua` and `follow.lua` run the pre-flight and report
the session and the plan (5.2, 8.2, 8.4).

Since #603 ([`syncbox-levels-design.md`](syncbox-levels-design.md) 9.2):
`queue.lua` takes the mode objects `video`, `game` and `music` (each
`{ intensity }` only) and `{ once = true }`, an entry that ends at the
first read after the box's answer (3.6); `state.lua` gains
`model.intensities`; `programming.lua` claims a level at its write's
landing and steps Next Intensity down; `av.lua` queues no period fields;
`guard.lua` counts `levels` among the driver's kinds.

**Sunset source, decided in stage 4 (#568):** computed on the controller from
`C4:GetProjectProperty("Latitude"/"Longitude")` (the location Director uses
for its own sunrise and sunset) with the standard solar formulas; the
Scheduler Agent's sunset entries are for Composer programming and call no
driver back. Without a usable location, 19:00 stands in and the row says why.
The Periods row shows today's sunset, which roughly locates the house: treat
it as private in public reports.
**Superseded 2026-12-04** (#603,
[`syncbox-levels-design.md`](syncbox-levels-design.md) LD1, 2.1): the
sunset look-up goes with the periods and the Periods row; the driver no
longer reads the project's location.

**Moved into `src/common/`** before the box driver exists (beta stage 1):
- `common/https.lua`: the bridge's HTTPS core, with its CA bundle, peer
  text and transfer caps as parameters;
- `common/tlscheck.lua`;
- `common/mdns.lua`.

The bridge's modules call them, and the bridge's specs pass unchanged.

## C4. AV routing and sequencing

| From the proxy (5001) | The driver |
|---|---|
| `ON` | Queues `hdmiActive: true`; sends `ON` to the proxy once the box reads on |
| `SET_INPUT {INPUT, OUTPUT, AUDIO, VIDEO}` | Input n = `INPUT − 999` for video or `− 2999` for audio; an n the box lacks is refused with Last Action `Not switched: this box has 1 HDMI input`. Queues one PUT: `hdmiSource: inputN`, wake if in power save, `syncActive: true` with the input's mode (its HDMI n Sync Mode; `Automatic` by the input's type, Music for an audio-only route) and the period's intensity and brightness (design 5.3). `Do not sync` sends only the input. Confirms `INPUT_OUTPUT_CHANGED {INPUT, OUTPUT, AUDIO, VIDEO}` only when a read shows the input. Retries every 2 s, 4 tries, then Last Action `Not switched: the box did not change input`. **Amended 2026-12-04** (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md) 2.1, 3.2, 3.3): the start carries no intensity or brightness; at the first Control4 start of a room session, the levels follow in a write of their own once a read shows the start |
| `OFF` | The At Room Off setting (default `mode: powersave`); `OFF` to the proxy once done. **Superseded 2026-12-04** (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md) AD1, 3.1): `syncActive: false`, the box stays awake in passthrough; `OFF` to the proxy once a read shows it (at once on a box not syncing) |
| `DISCONNECT_OUTPUT` without `OFF` | The When The Source Leaves The Box setting (default `syncActive: false`, HDMI on). **Superseded 2026-12-04** (#602, AD1, 3.1): always `syncActive: false`, HDMI on; the property is gone |
| `CONNECT_OUTPUT` | Nothing beyond noting it |
| `BINDING_CHANGE_ACTION {BINDING_ID, IS_BOUND}` | Notes which inputs are bound (for Inputs and the source names) |
| `GET_AUDIO_INPUTS`, `SET_ROOM_BINDING_NAME`, volume and tone commands | Ignored |

Changes the box makes by itself are reported only in properties, variables
and events (C1), never as AV notifications that would move a room.

**Amended 2026-12-04** (#602,
[`syncbox-awake-design.md`](syncbox-awake-design.md)):
- **The pre-flight** (AD3, 5.2, 5.3): a start from rest (`ON`, `SET_INPUT`;
  behind a receiver the room's change) waits for one read no older than
  2 s, at most 3 s, and Director's commands that arrive meanwhile join it.
  The seat record then picks the start: one PUT where the box slept on
  Control4's input (with no `hdmiSource` for the input an asleep box
  already reads); the start, then the cure on a sync with no picture after
  10 s, where the input is at risk (SR0). A change while watching does not
  wait.
- **The box's own changes** are no longer reported only (AQ3, AQ5; AD8,
  AD10): during a session an input Control4 did not select is put back at
  once, in every wiring (8.2), and a sync whose last Control4 word is not a
  start is stopped once per link while Control4's plan says off or Do not
  sync (8.4). They are still reported in properties, variables and events,
  and still never sent as AV notifications: Director itself is never
  corrected.

Probes P1–P7 (Control4 research §6) settle the command order at Room Off,
the parameter shapes, and whether `PREV_DEV_LIST` matters. The contract is
amended from their results before beta stage 3.

## C5. Bridge ↔ box messages (binding `HUE_SYNCBOX`)

**Amended 2026-12-05 (#613,
[`syncbox-restore-design.md`](syncbox-restore-design.md) 5.7, DD19, DD23):**
the box tells the bridge about the room's power and Control4's sync clicks,
so that the bridge captures the room's light when the room powers on or a
sync is started from Control4 and returns it when the room powers off or the
sync is stopped from Control4. Every addition is additive: an older peer
ignores what it does not know (an older bridge's dispatcher logs one debug
line for `HUE_SYNCBOX_ROOM`; an older box never says `sessions`, so its area
keeps #602's per-stop put-back). The rows they change carry a "(#613)" mark;
the names they add become fixed at release like the rest.

All values are strings, as the existing messages are. `device_id` (stage 2,
#534): Control4 gives a receiver no sender identity (#483), so the bridge
answers only a device it sees bound on its connection 2. The stream label
names a box only when exactly one bound box of this bridge has the area.

| Message | Direction | Params | Meaning |
|---|---|---|---|
| `HUE_SYNCBOX_HELLO` | box → bridge | `device_id`, `box_id`, `bridge_id` (the box's own link), `area_id` | At late init and on binding |
| `HUE_SYNCBOX_CONFIGURE` | bridge → box | `bridge_id`, `match` (`true` when the box is linked to this bridge), `areas` (JSON list of `{id, name, type, status, lamps, rooms}`; `lamps` a count, `rooms` the Control4 room names of its lamps) | The answer to a hello, and after every resync |
| `HUE_SYNCBOX_AREA` | bridge → box | `id`, `status` (`active`/`inactive`), `streamer` (`this_box`/`other`/`none`) | A stream starts or stops on any area. The box reads its own state at once; nothing else changes |
| `HUE_SYNCBOX_STOP_AREA` | box → bridge | `area_id` | When the box reports the bridge busy as it starts syncing (O12, automatic): the bridge PUTs `action: stop` on the area with its own key (check T6), then the box starts its sync and fires Sync Taken Over |
| `HUE_SYNCBOX_GOODBYE` | box → bridge | `device_id`, `box_id` | Unbind or removal |
| `HUE_SYNCBOX_STATE` | box → bridge | `device_id`, `box_id`, `bridge_id`, `area_id`, `syncing` | Stage 4 (#568): the box's sync state changed, or it got an AREA; the stream label and W10's guard read it. HELLO carries `syncing` too. Since #586 both carry `keeping` (`"true"` while the Resume Guard holds through a resync): the bridge defers the put-back and holds the label and the lamps' streaming state for at most `KEEP_CAP_S`. Since #602 ([`syncbox-awake-design.md`](syncbox-awake-design.md) 7.6) `keeping` is also `"true"` while a cure's window runs, so its few seconds of stop put no lamp back. (#613) Both also carry `sessions` (`"true"`: this box sends `HUE_SYNCBOX_ROOM`) and `room` (`on`, `off` or `unknown`: the box's current view of the room); `link:update` sends a STATE when only `room` or `sessions` changed, so a room change follows its ROOM event within milliseconds. **A STATE's `room` is the box's view and nothing more**: the bridge reads it for `session_of` and never drops a capture or cancels a return on it. Only a HELLO reconciles: one that says `off` drops a capture taken with the room `on` or `unknown` when no return is armed (a `room_off` was missed), keeps a capture taken with the room `off`, and runs an armed return (`session.reconcile`). A HELLO resets the box's ROOM `seq` state on the bridge. An area is session-managed only while a bound box that names it said `sessions` in its last HELLO or STATE |
| `HUE_SYNCBOX_STOPPED` | bridge → box | `area_id`, `ok`, `reason` (`stopped`, `another_box`, `no_area`, `not_linked`, `failed`, `busy`), `by`, `detail` | Stage 4: the answer to a `STOP_AREA` |
| `HUE_SYNCBOX_ASK_HELLO` | bridge → box | none | Stage 4: to a device bound on connection 2 the bridge has no hello from (each resync, at most once per device per run, and on binding); the box answers with HELLO, `syncing` included. Only a hint |
| `HUE_SYNCBOX_ROOM` (#613) | box → bridge | `device_id`, `box_id`, `bridge_id`, `area_id`, `event` (`room_on`, `room_off`, `user_enable`, `user_disable`), `at` (decimal epoch milliseconds, `C4:GetTime` at the first signal, written with `%.0f`), `seq` (a decimal counter, increasing for the whole run of the box driver), `via` (`director`, `room`, `stop`, `navigator`, `programming` or `follow`: for logs only), `ambient` (optional, `bright` or `dim`: the box's verdict on its bound wall sensor's last usable reading, left out when it has none) | The room powered on or off by the wiring's own edge (#603's edge table), or a Control4 start or stop of the sync (the Navigator's Hue Sync button, programming's Start, Stop or Toggle Sync), sent when the write is queued. `room_on` and `user_enable` capture, `room_off` and `user_disable` return ([`syncbox-restore-design.md`](syncbox-restore-design.md) 2.2). Sent only when the box knows its area and a bridge is bound; nothing without one of the four events or a time. No `mode` field is sent |

The trust rules of #483 apply on both sides:
- A box acts on bridge messages only as hints.
- The bridge acts on `STOP_AREA` only for an area that exists, and logs the
  sender.
- The bridge's key never travels.
- (#613) The bridge acts on `HUE_SYNCBOX_ROOM` under rules no weaker than
  `STOP_AREA`'s, because a forged `room_off` would recall a scene: only from
  a device Director shows bound on connection 2; a known box that sent a
  hello, with an equal `box_id`; this bridge's id when the message gives
  one; the `area_id` that box reported; one of the four events; `at` and
  `seq` digits only; at most four per ten seconds per box; and
  `session.accept`'s timing rules (an `at` no more than 30 s behind or 5 s
  ahead of the bridge's clock, a `seq` newer than the box's last since its
  HELLO, the same event for the same area within 5 s taken once). Anything
  else is dropped with a debug line. Unknown values of `sessions`, `room`,
  `via` and `ambient` are read as left out, so a newer box's word never
  unlinks it. Residual risk: a forged message with the box's device id and a
  very large `seq` would hold the box's real events back until its next
  HELLO, since the bridge cannot tell who sent it (#483).

## C6. The bridge's changes (`src/hue_bridge/`)

- **Resync.** Two more GETs: `/resource/entertainment_configuration` and
  `/resource/entertainment`. `hue_model` keeps areas (id, name, type,
  status, active_streamer, channel lamps) and each lamp's `mode`.
- **Events.** Area `update` events and a lamp's `mode` changes are handled.
  A stream start or stop sends `HUE_SYNCBOX_AREA` to every bound box, and
  the light messages of C7.
- **Composer.**
  - A new row, **Entertainment Areas**: `Living Room TV (5 lamps, syncing:
    Living Room sync box) | Office (3 lamps)`.
  - New events on the bridge, **Sync Started** (id 1) and **Sync Stopped**
    (id 2), with the area in the bridge's Last Action. These are the first
    events on the bridge driver.
- **The connection.** Provider connection id 2 "Hue Sync Boxes", class
  `HUE_SYNCBOX` (design 4.2).
- **After a sync ends (O11).**
  - The bridge keeps each streamed lamp's state from before the stream:
    its last state reported before `mode` turned `streaming`. Commands that
    arrived during the stream are not applied (design 6.3).
  - At the stream's end, a lamp whose end state differs is set back through
    the existing queues, coalesced per room or zone where every lamp of it
    goes to the same state.
  - A Hue Bridge property **After A Sync Ends** (LIST: Put the lights back,
    As Hue decides / Put the lights back) switches this.
  - Check T7 settles when Hue's own end state lands, so the restore comes
    after it.
  - **Amended 2026-12-05** (#602,
    [`syncbox-awake-design.md`](syncbox-awake-design.md) AD9, 10.2; the
    owner's decision of 2026-12-05, AQ4 reversed; it replaces the last word
    of 2026-12-04). With Put the lights back, every lamp that streamed gets
    one PUT of its **state from before the sync** at the end, always, even
    where its view already matches (PB1, PB3), whatever was asked of it
    during the sync, from Control4 or Hue (a Hue automation included): that
    is overridden. The capture is taken once, before the stream, never from
    a streaming lamp or the driver's own put-back (PB2). The PUT carries on,
    brightness, colour (a gradient's points and an effect included) and the
    fade, `dynamics.duration` = 3000 ms (`PUT_BACK_FADE_MS`). A lamp that
    never streamed gets nothing. The wait is 3 s after the last lamp's
    normal report where a bound box names the area, 12 s otherwise (PB3b).
    Control4's commands to a streaming lamp, or to a zone light whose lamps
    all stream, are refused as in C7 under both values (PB12); a command
    given in the last 10 s before the sync ends, or after, is merged into the
    put-back (R8, PB11: a Goodnight's off fades the lamp out). As Hue
    decides: no put-back (PB5). A change that reached a lamp after its
    stream ended (a person, the Hue app, a motion sensor) drops its put-back
    (PB13). Last Action after a restore names what went back: `Lights put
    back after the sync: <area> (<n> lamps, their state from before the
    sync)`; the other endings are `the command given as the sync ended` and
    `their state from before the sync, or the command given as it ended`.
    The scene-aware restore (the room's scene recalled after the film) is
    #613.
- **Never written:** areas, and their "light state after streaming"
  setting. A stream is stopped only through `STOP_AREA` (O12), which writes
  only `{"action": "stop"}` to the area, and never for a stream a bound box of
  this project reports (W10; a 3 s grace when two boxes start together).

## C7. Lights, zone lights and scenes while lamps stream

- **`HUE_STATE`** gains `streaming` (`"true"`/`"false"`) and
  `stream_label` (who streams: the box device's name, or `another app`).
  `docs/lights-design.md` is amended.
- **Zone lights** get `streaming_lamps` and `lamps` counts with their
  state. Their state is computed from the lamps that are not streaming.
- **Hue Scenes** get `streaming_lamps` with `HUE_SCENE_GROUP`. Keypad Follows
  "Room/zone lights" reads only the lamps that are not streaming.
- **A light device whose lamp streams:**
  - Status reads `Syncing with the TV (<stream_label>)`.
  - It never goes offline because of the stream.
  - A command is answered at once with the known state (CHANGING, then
    CHANGED at the level it knows), and Last Action reads `Not changed:
    the lamp follows the TV while it syncs (<stream_label>)`. This is the
    Q9 default; the other answer ends the sync first.
- **Amended 2026-12-05** (#602,
  [`syncbox-awake-design.md`](syncbox-awake-design.md) AD9, PB11, PB12;
  it replaces the amendment of 2026-12-04 and its `stream_keeps`): a command
  to a streaming lamp, or to a zone light whose lamps all stream, is refused
  as above under both After A Sync Ends values; the bridge refuses a zone
  light's command too. The light passes a refused `HUE_SET` on to the
  bridge (a hold is not), which never sends it to Hue but notes it for the
  lamp, so a command given in the last 10 s before the sync ends, or after,
  goes with the put-back (C6, R8). `HUE_STATE` carries no `stream_keeps`.
- **Departure D21** in `docs/c4-lighting-guidelines.md`: while a stream
  runs, Hue reports no state for a streamed lamp, so L6, L9, L53 and L68
  cannot be met then. Amended for #602 there (2026-12-05): the device keeps
  the state from before the sync, which the put-back restores.
- **Checks T0–T9** settle what the bridge answers, before beta stage 1
  merges.

## C8. Tests, fixtures and placeholders

- **The fake box** in `tests/helpers/fake_c4.lua`: a responder for `C4:url`
  transfers to a box address, answering from a fixture state and recording
  PUTs. The AV switch proxy in the fake runtime (a second `<proxy>` parsed).
- **`tests/fixtures/hue_syncbox.lua`:** hand-written from the public field
  names (never copied from Signify's examples), one state per model (HSB1,
  HSB2, HSB3 with a bridge, HSB3 standalone), and the error answers. It is
  replaced by recordings from a real box when one is available.
- **New placeholders** before the first fixture is committed:
  - a box id `0a1b2c3d4e5f`, invented, because real ids start with an OUI
    the secrets check refuses;
  - a box address `10.0.2.150`.

  Both go into `.gitleaks.toml`'s allowlist and `CLAUDE.md`; the address is
  allowlisted since 2026-11-13, the id with the first fixture.
  `src/hue_syncbox/certs/` is allowlisted like the bridge's certs.
- **The ledger** (`tests/fixtures/ledger.lua`) gains the box driver's rows.
  The `lua_limits` rule applies.

## C9. Build, release and documentation

- **Build.** `tools/build.sh` builds `hue_syncbox.c4z` with the others. The
  release attaches five packages. `deploy/house.yaml` names `hue_syncbox`
  in the first 2.0 desired-state PR. The brief reads the box device's
  Status when one exists.
- **Docs.**
  - `src/hue_syncbox/www/documentation.html`, the new manual, in the shape
    the other tabs share.
  - The bridge manual gains a chapter on sync boxes and entertainment
    areas.
  - The Hue Light and Scene manuals gain "While the TV syncs".
  - The README and `docs/status.md` follow.
- **`SECURITY.md`** gains the box: its CA pin, the token, the address
  follow-up's residual risk.
- **`CHANGELOG.md`:** each PR adds its lines.
- **The codename for 2.0** goes into `.github/codenames.json` and its blurb
  into `.github/codename-notes.json` before the first build.
- **The `until 2.0` promises** (Q15) are settled in that same first commit,
  so the ledger spec passes.
