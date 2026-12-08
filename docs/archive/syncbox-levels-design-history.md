# syncbox-levels-design: history

Sections moved out of [`syncbox-levels-design.md`](../syncbox-levels-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 2. What is removed

### 2.1 The removal

| Kind | What goes | Where |
|---|---|---|
| Properties | Periods (STRING, read-only); Day Starts, Evening Starts, Night Starts (STRING); Day, Evening and Night Intensity (LIST); Day, Evening and Night Brightness (RANGED_INTEGER 0 to 200); the comment above them; the periods in the header comment of `<properties>` | [code: `driver.xml:28-36, 282-383`] |
| Driver | `periods = require(...)`, `K.PERIODS`, the `per` local and its comment, the periods block (`PERIOD_ROWS`, `per.props`, `build`, `settings`, `av_settings`, `fill`, `release`, `source_changed`, `boundary`, `row` and the nine property handlers), `per.source_changed` in `route.room_change` and the comment of `route.received` that names the period's settings, `periods` and `period` in `prg.build`, `per.row()` in `prg.on_read` and `prg.start`, `m.periods` in `prg.start` and `prg.stop`, `per.fill` in `tko.set`, the guard's `"rearmed"` branch that re-applied a period at a resume, `st.boundary_due` and the boundary applied at a cure window's close, `per.build`, av's `period` dependency, and the period words in the comments (the file's header, `st.av_view`, `route.view`, `route.build`, `OnDriverDestroyed`). `st.av_view` itself stays: the guard's view and the seat's window use it | [code: `driver.lua:27-38, 108, 210-211, 318, 331-333, 1219-1221, 1242-1247, 1559-1569, 1655, 1838-1840, 2051-2220, 2560-2569, 2586, 2598, 2628, 2720-2725, 2954-2957, 2969-2973, 3982, 3999, 4049, 4166, 4327`] |
| Module | `syncbox/periods.lua`, whole: the periods, the sunset from `C4:GetProjectProperty` (no other source file calls it), the boundary timer, the holds and their PersistData key `syncbox_period_holds` | [code: `syncbox/periods.lua:1-1015`; `periods.HOLD_KEY` at 193] |
| Programming | the `periods` and `period` dependencies and their header text; `_periods`, `_release` and every release (a stop, an input change, an interruption's end); `_held`, `_period_settings`, `_fill`, `manual` and `_write`'s holds; Start Sync, Set Sync Mode and Apply Sync Settings no longer add levels | [code: `syncbox/programming.lua:7-9, 39-40, 55-56, 63-82, 176-184, 431-434, 660-668, 692-702, 759-763, 957-1022, 1061-1111, 1230-1242, 1258-1259, 1453-1514, 1535-1536`] |
| av | the `period` dependency, `_queue_mode`'s period fields, and `_send`'s "refused, retry without them" fallback | [code: `syncbox/av.lua:13, 110-111, 416, 631-643, 858-863`] |
| Comments | `follow.lua`'s "until stage 4's periods", `guard.lua`'s "no period fields", `tests/helpers/fake_c4.lua`'s note that `periods.lua` reads the location (the fake `GetProjectProperty` stays: it is the runtime's), Start Sync's `<description>` (the `<name>` stays) | [code: `syncbox/follow.lua:117-119`; `syncbox/guard.lua:1862`; `tests/helpers/fake_c4.lua:664-675`; `driver.xml:544`] |
| Specs | `tests/spec/syncbox_periods_spec.lua` (whole); the Periods test of `c4_userdata_spec.lua`; the period tests and expectations of `syncbox_driver_spec.lua`, `syncbox_programming_spec.lua`, `syncbox_av_spec.lua`; the `period` tags of `syncbox_guard_spec.lua`; the periods suite of `tests/e2e/syncbox_e2e.lua` and its names in `tools/e2e_syncbox.sh`; ledger row E24 | 9.4 |
| Documents | the manual's section 7 and the period words elsewhere in it; the unreleased 2.0 periods entry of `CHANGELOG.md` and the Periods sentence of its #593 fix; `README.md`'s time-of-day line; dated pointers in the design, contracts, stage 4, resync and awake documents | 9.5 |

What stays, unchanged: the commands Set Intensity, Next Intensity (its order
changes, LD5), Set Brightness, Adjust Brightness and Apply Sync Settings with
its Intensity and Brightness; events 4 Intensity Changed and 5 Brightness
Changed; the variables INTENSITY and BRIGHTNESS; the conditionals
LIST_INTENSITY and NUMBER_BRIGHTNESS; the four UI Buttons and Sync
Intensity's four icon states in `<capabilities>`.

### 2.2 What an update does to an install that has the values set

- **The rows and their values go.** Properties may be added and removed in
  an update [verified: FUND
  `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`]; that the
  stored value goes with its row is [assumed: `simplify-research-compat.md`
  §5.1 records "row and value gone", seen going from dev to release builds,
  as #602 3.3 relied on for At Room Off]. Even if Director replayed a stored
  value at late init, no handler is left, and `common/dispatch.lua` logs one
  debug line and does nothing [code: `common/dispatch.lua:27-31, 52-56, 79-84`].
- **The holds key is deleted once**: at late init, when
  `C4:PersistGetValue("syncbox_period_holds")` returns a value,
  `C4:PersistDeleteValue("syncbox_period_holds")` [verified: API
  `26.5_persistence/_2-PersistDeleteValue.md`, from 2.10.0] and a debug line
  says so. Nothing reads it any more.
- **The box keeps what the last period or person set** until the first
  session write: the next time the room turns on it gets 200 and Intense in
  every mode (3.3). Nothing is written at the update (3.7; LF13).
- **No reboot.** Properties and commands live under `<config>`, the
  capabilities directly under `<devicedata>` [verified: XML
  `7_xml_data_hierarchy/_0-header.md`]; no `<capabilities>`, proxy or
  connection changes, so no "Restart Director?" and no controller reboot
  [house: `status.md`, a property-only change installed with no reboot, build
  185]. LM4 confirms it.
- **Programming keeps working.** No command, event, variable or conditional
  is removed or renumbered [verified: FUND `14_.../_2-...md`]. Two command
  descriptions change: Start Sync to `Start syncing NAME`, Next Intensity to
  `Step the sync intensity of NAME down to the next one (Intense, High,
  Moderate, Subtle, Intense)`. Programming names commands by `<name>`, which
  stays [assumed: Composer shows the new descriptions on existing lines;
  LM4]. The house has no programming on the box.
- **No one-time Last Action** at the update: nothing stored tells an install
  that had periods from a new one, so it would also show on a fresh install.
  The CHANGELOG and the manual say it.

## 7. Measurements

Each takes about a minute or less. "VM probe" is a one-off VM script under a
registration the coordinator holds, or an opt-in step of
`tools/fakebox/conformance.py`, never a shipped driver feature, and it
restores every value it read first; "Composer" is the Windows Composer
session ([`composer-remote.md`](../composer-remote.md)); "owner" is the owner's
hands or eyes, one step at a time. None blocks the build.

| # | When | What | Who | Time | Decides |
|---|---|---|---|---|---|
| LM1 | **done** 2026-12-04 01:34:27 to :35 | in video mode `{"game": {...}, "music": {...}}`, then the one levels PUT with all three modes and brightness: both taken [house #602, AF21] | VM probe | — | SB47 on the house box; one PUT carries all three; LQ2 not asked |
| LM2 | during the build | a `--dev` build paired with the VM's fake box in a scratch in-line room (as #557 P9 ran; never the house box): a source through the box, a source that bypasses it, then Room Off: does `OFF` reach the box? | Composer | 1 min | LC20 |
| LM3 | with #602's AM13 when it runs, else alone | brightness and the three intensities in the reads before and after a box restart, a power save and wake, and a stop and start by a write (`{"syncActive": false}`, then `{"mode": "video", "syncActive": true}`) | VM probe | +0, or 60 s | LC7, LC30: the manual's wording only |
| LM4 | after the install of the beta | the ten rows gone and the rest in order; no "Restart Director?"; Driver Version; the new descriptions of Start Sync and Next Intensity in programming; no Lua error at late init and the holds-key line in the log | Composer | 2 x 1 min | 2.2's assumed rows |
| LM5 | after the install | (1) Room Off; in the Hue app brightness 50 and Subtle. (2) Room On to a synced source: the Sync row `Video, intense, brightness 200 %` and the Last Action line. (3) One press of Sync Intensity: High. (4) Brightness 150 in the Hue app: it stays. (5) Another source through the box: still 150 and High. (6) Room Off, then Room On: 200 and Intense again | owner, the Composer session reading the rows | 6 x under 1 min | done (9.7) |
| LM6 | with #602's AM7, or from the log after the install | the time from the room's change to the levels PUT, and whether it was started or adopted | owner and Composer's log | +0 | the 1 to 3 s at old levels (3.2) |

## 9. Implementation split

### 9.1 Writers (one per file)

Split: four Lua agents on disjoint modules with their specs (A to D), two
document agents (F, G), all in wave 1; the end-to-end agent E in wave 2,
once A to D have landed; the coordinator integrates the driver meanwhile. No
agent runs `git`; others edit the rest of the checkout at the same time.
Each Lua agent runs `luacheck` on its files, `busted` on its specs and
`python3 tools/lua_limits.py`; F and G run `python3 tools/check_links.py`,
F also `python3 tools/check_doc_tabs.py`. Conventions: Lua 5.1, tabs,
`.luacheckrc`, busted style, the fake C4 runtime
(`tests/helpers/fake_c4.lua`; `C4` is userdata on the controller, so no
`type(C4) == "table"` test, `c4_userdata_spec.lua`), the fake box
(`tests/helpers/fake_syncbox.lua`, `tools/fakebox/`), placeholders only, no
DriverWorks call beyond those named here or already used. Every brief names
this file, #602's contract (sections 4.5, 4.7, 4.8, 4.9, 7.4 to 7.6, 8.4,
16.2), `syncbox-behaviour.md` SB42 to SB57 and CLAUDE.md. The fakes already
apply all three mode objects of one PUT [code: `tests/helpers/fake_syncbox.lua:1163-1172`,
`tools/fakebox/model.py:1021-1024`] and LM1 agrees, so no agent edits them;
an agent that finds a gap tells the coordinator.

| Agent | Wave | Files | Task |
|---|---|---|---|
| **A** levels | 1 | new `src/hue_syncbox/syncbox/levels.lua`; new `tests/spec/syncbox_levels_spec.lua` | the module of 9.2: the record and its persistence (3.1), the trigger and the gates (3.2), the body and its two `once` entries (3.3), the off edges per wiring (3.4), the outcomes (3.6), driver start (3.7), claims (4.2), the texts and `describe` (4.3), the old holds key deleted once at `new` (2.2) |
| **B** queue and state | 1 | `src/hue_syncbox/syncbox/queue.lua`, `src/hue_syncbox/syncbox/state.lua`; `tests/spec/syncbox_queue_spec.lua`, `tests/spec/syncbox_state_spec.lua` | the mode-object fields (`video`, `game`, `music`), `opts.once` and `queue.OVERRIDDEN` (3.6, 9.2); `model.intensities` |
| **C** programming | 1 | `src/hue_syncbox/syncbox/programming.lua`; `tests/spec/syncbox_programming_spec.lua` | the periods out (2.1), `deps.claim` at each level write's landing (4.2), `effective()` with mode objects and `model.intensities`, Next Intensity steps down (LD5), the header's rules |
| **D** routing and guard | 1 | `src/hue_syncbox/syncbox/av.lua`; `src/hue_syncbox/syncbox/follow.lua` (its header comment only); `src/hue_syncbox/syncbox/guard.lua` (`DRIVER_KINDS` and comments); `tests/spec/syncbox_av_spec.lua`, `tests/spec/syncbox_guard_spec.lua` | av without `period` (`_queue_mode` queues `{ mode, syncActive = true }` only, `_send` without the fallback); `levels` a driver kind; the period words in comments; the guard spec's `period` tags |
| **F** owner documents | 1 | `src/hue_syncbox/www/documentation.html`, `docs/composer-checklist.md` (a new section W after V), `CHANGELOG.md`, `README.md` | 9.5's manual, checklist and README; 9.6's CHANGELOG line and in-place edits |
| **G** design documents | 1 | `docs/hdmi-sync-design.md`, `docs/hdmi-sync-contracts.md`, `docs/hdmi-sync-stage4-design.md`, `docs/syncbox-resync-design.md`, `docs/syncbox-awake-design.md`, `docs/syncbox-behaviour.md`, `docs/syncbox-wirings-research.md`, `docs/hdmi-sync-stage2-design.md`, `docs/hdmi-sync-stage3-design.md` | 9.5's dated pointers (history kept as written) and SB47's house marker |
| **E** end to end | 2, after A to D land | `tests/e2e/syncbox_e2e.lua`, `tools/e2e_syncbox.sh` | a levels suite in place of the periods suite; the programming and buttons suites' expectations (9.4) |
| **Coordinator** | throughout | this file; `src/hue_syncbox/driver.lua`, `src/hue_syncbox/driver.xml`; `tests/spec/syncbox_driver_spec.lua`, `tests/fixtures/ledger.lua` (E24); deleting `src/hue_syncbox/syncbox/periods.lua` and `tests/spec/syncbox_periods_spec.lua`; `tests/spec/c4_userdata_spec.lua` (its Periods test), `tests/helpers/fake_c4.lua` (its comment); `docs/README.md` (the index entry's words), `docs/status.md` ("Now"); `tools/build.sh` and `CLAUDE.md` (no change expected, 9.3) | 9.3's wiring, the integration, `tools/check.sh` and `tools/build.sh`, the commits, the PR and the GitHub steps of 9.7 |

### 9.2 Signatures (fixed here)

```
-- syncbox/levels.lua (A). Pure Lua 5.1, no C4 call (every C4 call is the
-- driver's, passed in), no timer, every dependency called under pcall.
local l = levels.new{
	now, log,                  -- now() -> ms; common/log.lua's shape
	persist_get, persist_set, persist_delete,   -- C4:PersistGetValue, SetValue, DeleteValue
	box_id,                    -- () -> the paired, trusted box's id, else nil: nothing sent, nothing kept
	send,                      -- (fields, tag, cb, opts) -> true | false, why: m.tq:set; cb(tag, ok, model, why, detail)
	cancel,                    -- (kind) -> m.tq:cancel_kind(kind, "cancelled")
	idle,                      -- () -> m.tq:idle()
	blocked,                   -- () -> true while gate 4 of 3.2 holds (route.levels_blocked)
	wiring,                    -- () -> "in_line" | "behind_receiver" | "second_output"
	followed,                  -- () -> true while Follow Room names a room (st.followed ~= nil)
	room,                      -- () -> "off" | "on" | "bypass" | "unknown" (route.session().room)
	soon,                      -- (why) -> poller:soon
	notify,                    -- ("say", text): Last Action
	constants }                -- optional overrides of levels.C (specs)
l:observe(model)               -- every good read, last in route.on_read: the first read after the start
                               --    (3.7), then the write when due and the gates hold (3.2)
l:started(origin)              -- a Control4 start landed: "av" | "follow" | "manual" | "driver"; or "adopt"
l:room_off(source)             -- "director" | "room" | "stop": an off edge where 3.4 makes it one
l:room_on(source)              -- "director": Director's ON or input; clears `off` where Director's OFF
                               --    is the off edge (3.1; added 2026-12-05)
l:claim(field, mode)           -- "brightness"; or "intensity" with "video" | "game" | "music" | nil (all three)
l:baseline(kind)               -- a followed room's first state: "watch" | "listen" | "off" | "unknown" (3.7)
l:followed()                   -- Follow Room changed by the dealer's pick (3.7)
l:reset(why)                   -- "forget" | "box": the record deleted (Forget Pairing; another box paired)
l:status() -> { armed, off, due, claims = { brightness, video, game, music }, tries,
                last = { at, outcome, sent } }
l:describe() -> { lines }      -- Diagnostics
levels.C = { BRIGHTNESS = 200, INTENSITY = "intense", MODES = { "video", "game", "music" }, TRIES = 2 }
levels.KIND = "levels"; levels.KEY = "syncbox_levels"; levels.OLD_KEY = "syncbox_period_holds"
levels.TEXT = { landed, kept, failed, refused }   -- 4.3's texts

-- syncbox/queue.lua (B)
q:set(fields, tag, cb, opts)   -- opts.once (3.6): after a 2xx the entry rides no later PUT and ends
                               --    at the first read after it: ok when the read shows it, else
                               --    queue.OVERRIDDEN ("overridden"); without an answer, retried as
                               --    today; with a 2xx and no read, TRIES misses end it "not landed"
-- fields video, game, music: { intensity = "subtle" | "moderate" | "high" | "intense" } and nothing
-- else (copied on set); conflicts and `shows` compare them by content, not by reference; in the body
-- at their place in queue.ORDER (already there); an `intensity` merged with a `mode` of the same name
-- goes into that mode's object over the waiting one; shown by model.intensities;
-- body_of's text "video.intensity=intense"

-- syncbox/state.lua (B)
model.intensities = { video = i, game = i, music = i }   -- each nil when the read lacks the object or
                                                         -- its intensity, "unknown" for a text not
                                                         -- known; in state.FIELDS after "intensity";
                                                         -- model.intensity unchanged

-- syncbox/programming.lua (C)
deps.claim(field, mode)        -- in place of the periods' hold, at the write's landing (4.2);
                               -- deps.periods, deps.period, p:manual go
-- effective(): the effective mode's object in the target, then a bare intensity, then
--    model.intensities[mode] for a mode the target changes to (4.2)
-- C.next_intensity: Intense, High, Moderate, Subtle, Intense; unknown -> Intense

-- syncbox/av.lua (D): deps.period goes; _queue_mode queues { mode, syncActive = true } only
-- syncbox/guard.lua (D): guard.DRIVER_KINDS gains levels (origin "driver")
```

### 9.3 The driver's wiring (coordinator)

In `src/hue_syncbox/driver.lua`, each call under `try` or `pcall` (a failure
logs and never breaks a read or a write):

1. **Build** `m.levels` in `route.build` after `m.awake` [code:
   `driver.lua:4147-4163`]: `box_id` as keep-awake's (`st.paired and
   trusted() and st.box_id`), `send` through `m.tq:set`, `cancel` through
   `m.tq:cancel_kind(kind, "cancelled")`, `idle` through `m.tq:idle()`,
   `blocked` as `route.levels_blocked()`, `wiring` as `route.wiring`,
   `followed` as `st.followed ~= nil`, `room` as `route.session().room`,
   `soon` as keep-awake's, `notify` to `last_action`, PersistData as
   `route.build`'s (with `C4:PersistDeleteValue` for `persist_delete`).
2. **`route.levels_blocked()`**: `st.take ~= nil`, a seat window
   (`try(m.seat, "window")`), the seat's `curing` or `reseating`,
   `route.firmware_gated()`, or `st.model` overheating or undervolt.
3. **`route.remedy_gated()`** also holds while a `levels` entry is in the
   queue [code: `driver.lua:2912-2916`], so no remedy write shares a PUT with
   it (3.8).
4. **`route.on_read`**: `try(m.levels, "observe", model)` after
   `try(m.preflight, "observe", model)` [code: `driver.lua:1109-1110`].
5. **`tko.set`**: the periods' `per.fill` goes [code: `driver.lua:1838-1840`].
   In the landing wrapper of the Control4 path [code: `driver.lua:1872-1878`],
   on ok: a write that starts a sync and does not stop one calls
   `m.levels:started(mod.guard.origin_of(tag))`; one that stops a sync calls
   `m.levels:room_off("stop")`. In the fold branch [code:
   `driver.lua:1841-1850`] the callback handed to `s:fold` is wrapped the same
   way for a start (the guard's hooks stay out of the fold, as shipped).
   `levels` needs nothing else here: it takes the driver's path (3.8).
6. **Follow's `adopt` dependency** [code: `driver.lua:4069-4071`] calls
   `m.levels:started("adopt")` before the guard's adopt. The seat's `adopt`
   (`input_fix`) does not.
7. **The off edges**: `route.received` calls `m.levels:room_off("director")`
   beside keep-awake's `room_off` at `OFF` [code: `driver.lua:1264-1265`];
   `route.room_change` calls `m.levels:room_off("room")` at every kind
   `"off"` [code: `driver.lua:1226-1230`; keep-awake's call there stays
   outside in line]. Added 2026-12-05: `route.received` also calls
   `m.levels:room_on("director")` at `ON`, `SET_INPUT` and
   `SET_OUTPUT_INPUT` (3.1); the module decides by the wiring.
8. **Baselines and picks**: `route.room_baseline` calls
   `m.levels:baseline(state.kind)` [code: `driver.lua:1203-1212`]; the
   Follow Room handler calls `m.levels:followed()` after `fr.apply(true)`
   [code: `driver.lua:999-1019`].
9. **Resets**: `pairing_done` calls `m.levels:reset("box")` beside keep-awake's
   and the seat's [code: `driver.lua:3372-3377`] when the paired box id
   changes (amended 2026-12-05: not when the same box is paired again, 3.7);
   Forget Pairing
   (`route.forget`) calls `m.levels:reset("forget")` [code:
   `driver.lua:1304-1317`].
10. **Programming**: `prg.build` drops `periods` and `period` and passes
    `claim = function(field, mode) try(m.levels, "claim", field, mode) end`
    [code: `driver.lua:1564-1589`].
11. **av**: `route.build` drops `period = per.av_settings` [code:
    `driver.lua:4049`].
12. **Diagnostics**: "Show the box's raw state" adds `l:describe()`'s lines
    after keep-awake's [code: `driver.lua:3647-3657`].
13. **The removal of 2.1** in `driver.lua` and `driver.xml`; in
    `driver.xml` also the descriptions of Start Sync and Next Intensity (2.2)
    [code: `driver.xml:542-546, 589-593`].
14. **`OnDriverDestroyed`**: nothing (the levels module has no timer); its
    comment loses the period timer.

`driver.lua` loses the periods block and gains about fifteen lines, so it
stays well within [`driver-locals-design.md`](../driver-locals-design.md)'s
limits (`python3 tools/lua_limits.py`). **`tools/build.sh`** needs no
change, but it packages only the files git tracks [code:
`tools/build.sh:152-167`]: the coordinator adds `levels.lua` to the index
before building, and a tracked `periods.lua` deleted from the working tree
is already left out. **`CLAUDE.md`**: no change expected.

### 9.4 Specs

**Removed:** `tests/spec/syncbox_periods_spec.lua` (whole); the Periods test
of `tests/spec/c4_userdata_spec.lua` and its mentions (header, `after_each`);
in `syncbox_driver_spec.lua` the periods clock note (65-68), the property
order's ten names (468), the period defaults (501-512), the period fields of
the sync starts (1134, 2209, 2764), `describe("the periods")` (2199-2320),
and K15's, K20's and K50's period assertions (2493-2494, 2997-3057); in
`syncbox_programming_spec.lua` `stub_periods` and every `periods.releases`
or `periods.asked` assertion (59-88, 317-484, 592-607); in
`syncbox_av_spec.lua` the period tests (295, 789-791); in
`syncbox_guard_spec.lua` the `{ kind = "period" }` tags (292-295, 2761),
which become a programming intensity write; the periods suite of
`tests/e2e/syncbox_e2e.lua` (2743-2844) and `S4.project`'s `location`
option (2201-2214) if nothing else uses it. Ledger E24 is replaced by a row
with gate `{ "auto" }` whose proof is the driver spec's "sets full brightness
and intensity once per room session".

**Added (examples, not a limit):**

- **A:** armed, a start lands, one write with 3.3's body at that read; a
  second start, a source change, a mode change, a guard resume, a cure's
  start and an adoption in the same session write nothing; each off edge of
  3.4's table re-arms and cancels a waiting write, and each source that is
  not one for the wiring does nothing (`"director"` behind a receiver with a
  room that answers; `"stop"` in line); claims leave out brightness or one
  mode, a claim with no mode leaves out all three; nothing left gives no
  PUT; a mode the read lacks is left out; the gates (asleep, not idle,
  blocked) hold the write and the next read that passes them sends it;
  `not landed` gives one more write, then Last Action; `refused` and
  `overridden` are never retried; origin `"manual"` while the room is off
  (`room()` `"off"`, or `"unknown"` with `off`) keeps the record armed, with
  `room()` reading `"on"` or `"bypass"` it spends it whatever `off` says, a
  read that shows the room on and Director's `ON` where Director's word is
  the room's clear `off`, `"av"` does not keep it and clears `off`, and on a
  second output with Follow Room None a manual start after a Control4 stop
  spends it; 3.7's
  rows, the pick's baseline ignored; the record per box id survives a
  restart and ignores another id; the old holds key deleted once; the texts.
- **B:** mode objects valid only as `{ intensity }`, copied and compared by
  content; the body order; a `mode` plus `intensity` over a waiting mode
  object of that mode; a bare `intensity` and a mode object both kept in one
  PUT; `once` ends ok or `overridden` at the first read after a 2xx, rides no
  later PUT, is retried without an answer and ends `not landed` after
  `TRIES` checks with no read; `cancel_kind("levels")`; `model.intensities`
  for every combination (all three, one missing, an unknown text, no
  execution).
- **C:** Start Sync sends `{syncActive=true}` only and Set Sync Mode `{mode}`
  only; each level command claims at its landing with the right mode (the
  write's, the read's sync mode, `lastSyncMode`, all three) and not when it
  ends otherwise; Start, Stop, Toggle and Mode claim nothing; Next Intensity
  steps down from each value and gives Intense from none; Next Intensity and
  Sync Brighter right after a waiting levels write step from Intense and
  200; no periods dependency is left.
- **D:** `SET_INPUT`, Listen behind a receiver, a followed room's source and
  Resume Sync Now queue `{mode, syncActive}` with no level fields in each
  wiring; the guard ignores `levels` in `written`, `landed` and `refused`,
  and `origin_of` gives `driver`.
- **Coordinator (driver spec):** the ten rows gone; one levels PUT after Room
  On in each wiring, with the fake box; nothing at a source change, a mode
  change, the guard's resume, a cure, or Toggle off and on with a room; in
  line `OFF` re-arms; behind a receiver `OFF` while the room listens does
  not; second output with Follow Room None, a Control4 stop re-arms; an
  adoption sends; a start through a take-over sends, after it; a macro's Set
  Intensity before the start is kept; the levels wait while a seat window is
  open and a remedy waits while a levels write waits; the holds key deleted
  at late init; nothing written at driver start; a levels write cancels no
  take-over and no keep-awake wake.
- **E:** a levels suite in place of the periods suite (its box and id slot,
  `0A1B2C3D4E6B`): Room On gives 200 and Intense in all three modes; a change
  made on the box holds through a source change and a resync; Room Off and
  On gives full again. The programming and buttons suites expect Intense and
  200 after a room-on or a Start Sync with the room off (LC16), Sync
  Intensity steps to High, and Sync Brighter stays at 200.

### 9.5 Documents

- **The manual** (F): section 7 becomes "7. Intensity and brightness", anchor
  `levels`, with its contents link (the links check reads anchors in
  Documentation tabs): full once per room session, what stays the owner's,
  the claim rule, the off edge per wiring with LC9's departure, LC11's
  residue, Sync Brighter at 200, how a dealer programs levels by the clock,
  and 4.4's table for custom buttons; the period words in sections 1, 5, 6,
  9, 10 and 15 (today's lines 38, 74, 151, 268, 325 to 340, 365, 385, 407,
  497, 520, 523 and 524: the contents link, the writes list, Watching a
  source, the resync's levels bullet, the Hue Sync and Sync Intensity rows,
  the "change by hand" bullet, Start Sync, Set Intensity, Next Intensity,
  Apply Sync Settings, Intensity Changed, the property list); Next
  Intensity's and Sync Intensity's order (LD5).
- **`docs/composer-checklist.md`** (F): a section W after #602's V, steps
  192 on, with LM4 and LM5.
- **`README.md`** (F): its time-of-day line (155-156) becomes full levels once
  per room session.
- **Dated pointers** (G), history kept as written: `hdmi-sync-design.md` 5.3
  and its later mentions (369, 652, 684-685); `hdmi-sync-contracts.md` C1.4
  (the rows), C1.6 (Next Intensity's order, Start Sync), C1.9 ("Manual and
  scheduled values"), C3 (the periods module and the sunset paragraph), C4
  (the `SET_INPUT` row's period intensity); `hdmi-sync-stage4-design.md` its
  title line, §1 item 3 and §4; `syncbox-resync-design.md` 3.6, 7.6, the
  driver hooks table (`rearmed`), S13, K15, K20, K44; `syncbox-awake-design.md`
  2.6's row on 5.3 and C1.9, 7.5's `per.fill` row, 7.6's "Periods and holds",
  AC109, 16.1's `periods.lua` comments and 16.4's paragraph on this contract
  (settled here, 1.5); `syncbox-behaviour.md` SB47: the house marker from LM1
  ([house #602 01:34:27 to :35], AF21); history pointers in
  `syncbox-wirings-research.md` (349), `hdmi-sync-stage2-design.md` (34),
  `hdmi-sync-stage3-design.md` (34).
- **`docs/status.md`** ("Now") and **`docs/README.md`** (coordinator): this
  file stays in the index of `docs/`, not on the front page (a design
  contract); its entry's words follow LD2.

### 9.6 The CHANGELOG line

Under `## Unreleased`, `### Changed`, after #602's entry (F). The unreleased
2.0 entry that introduced the periods (under `### Added`) is removed, the
#593 fix under `### Fixed` loses its Periods clause ("made Periods read `No
location is set in the project` although the project has one (#584),"; the
sentence goes on "The same cause made the box's timers count ..."), and the
Added entry on the four buttons says "Sync Intensity steps down through
Intense, High, Moderate and Subtle" (all unreleased, so edited in place, as
#602 did):

```markdown
- The Hue Sync Box no longer sets the sync's intensity and brightness by the
  time of day: the Day, Evening and Night periods, their nine properties,
  the Periods row and the sunset look-up are gone, and nothing replaces
  them in Composer. Instead, each time a room turns on and Control4 starts
  syncing (or finds the box already syncing what the room plays), the box
  gets full brightness (200 %) and the most intense setting in video, game
  and music, once, a second or two after the sync starts. A change made in
  the Hue app, on the box or by Control4 programming then stays until the
  room turns off, through source and mode changes, HDMI resyncs and the
  driver's picture repair, and a level that Control4 programming set since
  the room last turned off is never overwritten. On a receiver's second
  output with Follow Room set to None, where the driver cannot see the
  room, a Control4 stop ends the session instead. Next Intensity and the
  Sync Intensity button now step down: Intense, High, Moderate, Subtle,
  then Intense again. Set Intensity and Set Brightness still set any level
  from programming, a keypad, a remote or a custom button (#603).
```

### 9.7 Order, release and done

1. **Until the build ships** (coordinator, under the owner's standing
   approval, if not done yet): the Windows session sets the house's six
   period Intensity and Brightness rows to Intense and 200. A boundary then
   sends nothing (it sends only what differs, LF7), so the house gets the
   maximum at every start until #603 ships. Retitle #603 (its title still
   says "never overrides").
2. **#602 merged** (PR #605, `v2.0-beta.7`, build 755, on the house), and the
   branch is rebased onto `main`. **LM1 ran** (AF21).
3. **The build** on `design/syncbox-levels-603`, PR #607 (a draft until the
   checks pass; its body says "Closes #603 (and ends #601)", and the
   coordinator makes the second "Closes #601" so both close at the merge):
   wave 1, A, B, C, D, F and G at once
   (9.2 fixes every interface); wave 2, E. The coordinator integrates
   `driver.lua` and `driver.xml` meanwhile (9.3).
4. `tools/check.sh` (end to end included) and `tools/build.sh` pass; five
   packages build.
5. **Release:** the next 2.0 prerelease, `v2.0-beta.8` "Luthen" (the 2.0
   blurb exists), with 9.6's line; then the desired-state PR and the deploy
   through the Windows session (`docs/release-checklist.md`). No
   `<capabilities>`, proxy or connection change, so no controller reboot
   [assumed: LM4]. After the merge, the code-scanning issue is read and
   #603 and #601 are closed with the PR and the build.
6. **Done** on the house: LM4 and LM5 pass; the Sync row reads Intense and
   200 after Room On; one Sync Intensity press gives High; a Hue-app change
   survives a source change; Room Off and On sets full again.
