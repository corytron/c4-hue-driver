# Composer checklist

What only Composer, a Navigator, a keypad or the Hue app can show, as steps
for the owner and the Windows session (`docs/composer-remote.md`). Each
section was written for the build it names in its heading; sections A to K
were checked against the code of build 316 on 2026-10-25 (issue #231), and
each later section against the code of its own release. A **Done** line
under a step says when it was checked on the house and what it showed, in
the words of that day; **Open** means it has not been checked yet. Step
numbers never change, because issues and Discussions cite them. What runs
on the house and what is open overall is `docs/status.md`; the engineering
record behind each result is `docs/design.md`.

**The actions today** (since 1.5): the Hue Bridge has ten (Pair Bridge,
Import All New, Add From Hue, Link Device, Forget Device, Resolve Names,
Set Room Mapping, Hue Automations, Diagnostics, Forget Pairing), the Hue
Light and Hue Scene none, the Hue Motion Sensor one (Test Motion
Programming). Release 1.2 (#334) cut the bridge's actions to nine and made
much of what was a click a background task; section L holds its checks and
the table of where each old action went. Release 1.5 added the tenth, Hue
Automations (#280, section N). The steps of sections A to K keep the action
names of the build they were written for, as the record of what was
checked; repeat one today through the action that replaced it (section L's
table).

## Before you start

- **Release builds.** The house runs release builds (no dev loop, no Lua
  command window); `docs/status.md` names the one installed now. Since
  build 259 (2026-10-24, 23:11) a release reaches the house from GitHub
  (`docs/release-checklist.md`, "Deploy to the house"): `tools/deploy.py
  start` writes the brief, and the Windows Claude session downloads the
  four files of the release from their GitHub URLs (checksums checked)
  and installs them (step 1). A development build goes on the house only
  when the developer asks for a test (the last was dev build 604 on
  2026-11-10), and a release replaces it afterwards.
- **Capability changes need a reboot.** If an install makes Composer ask
  "Restart Director?", answer Yes, but it does not restart Director: the
  devices keep their old capabilities until you reboot the controller from
  System Manager (Tools > System Manager; it runs elevated, so only you can
  operate it). Then choose File » Refresh Navigators. Builds that change only
  Lua or connections take effect at once. Composer has no "Restart Director"
  command of its own.
- **Logs.** A device's Lua output is in its **Lua** tab in Composer. When a
  step asks for it, set that device's `Debug Mode` to On first and back to
  Off afterwards. A release build ships nothing to the VM; a development
  build ships the bridge's log to the dev server (`docs/dev-loop.md`).
- A quoted property or result text is the exact text to expect; `<…>`
  stands for a value that varies. Where a step does not quote, paste what
  you see.

The house as it was when sections A to I were written (history; the house
today is `docs/status.md`, "What runs on the house"):

The house on 2026-10-24: build 160 on the three drivers of the time, paired with the Hue
Bridge Pro; one Hue Scene device, "Shine" (device 1162, Master Bedroom, Hue
scene Shine of the Master Bedroom room); **no Hue Light devices** (all 47
deleted in Composer on 2026-10-22 and remembered as deleted); the "Bedside
Lights Switch" bound to Shine's Top and Bottom Button Links; the "Floor Lamp
Switch" bound to nothing. Steps that need a light start with Add Light
(step 21).

The house on 2026-10-25 (`docs/status.md`): dev build 309 on all five Hue
devices since 03:24; besides Shine, a second Hue Scene device, "Golden
hours" (device 1164, the Master Bedroom's time-of-day scene, created
2026-10-24), and two zone lights made with Add Zone Light on 2026-10-24,
"Bedside Lights" (device 1166, the Hue zone of the two bedside lamps) and
"Master Bedroom Lights" (device 1168, the whole room); still no Hue Light
device for a single lamp, and the switches bound as above.

## A. Install and update

1. Driver » "Add or Update Driver or Agent…", select `hue_bridge.c4z`,
   `hue_light.c4z`, `hue_motion.c4z` and `hue_scene.c4z` of the same build, Open. Expect
   "Update Succeeded: Drivers or agents were successfully updated:
   hue_bridge.c4z, hue_light.c4z, hue_motion.c4z, hue_scene.c4z", and within a minute every
   Hue device showing the new `Driver Version`. All four files belong in the
   project even with no device of a type: the bridge creates lights and
   scenes from them (Add Light, Add Scene; from 1.2 Import All New and Add
   From Hue). Never add a Hue Light or Hue Scene
   device by hand. A right-click "Update Driver" is only for reloading the
   same version ("Versions are equal. Do you want to overwrite…?").
   - **Done** for every build since 84 (2026-10-21), the last being 160
     (2026-10-24), through the Windows session; since then builds 184 to
     259 on 2026-10-24 (259 the first from a GitHub release through
     `tools/deploy.py`, round 34) and dev builds 276, 284 and 309 on
     2026-10-25 (`docs/composer-remote.md`, History).
2. The update is **in place**. Never delete and re-add the bridge: a
   re-added bridge has a new device id and an empty store, so the pairing
   and every device link are lost. Expect on the bridge within a minute:
   `Status` "Paired"; `Event Stream` "Connected since <HH:MM:SS>" (with ",
   <n> containers, last <HH:MM:SS>" once events arrive, and the reconnect
   count after a reconnect); `Attention` "None"; `Lights` "47 lights on
   bridge, 0 imported, 0 new, 47 deleted" (the house on 2026-10-25; two
   single lights were added back on 2026-10-26); `Scenes` "<n>
   scenes + <m> time-based on bridge, <k> imported, <w> new" (126 + 15 on
   the bridge and 2 imported on 2026-10-25); `Zone Lights` "7 zones + 16
   rooms on bridge, 2 imported, <w> new", <w> counting the zones and rooms
   that have lights and no device; `Motion Sensors` in the same wording
   (step 52). Since #325 the four rows share it: what is on the bridge,
   imported and new, then ", <g> missing", ", <u> unbound" and ", <d>
   deleted" only when not 0; before, `Zone Lights` read "7 zones, 16 rooms
   on bridge; 2 imported" and `Scenes` "<n> + <m> time-based on bridge, <k>
   imported, <d> deleted". Corrected 2026-10-25: this step was written when
   `Scenes` read "<n> on bridge, 1 imported, 0 missing, 0 unbound, <d>
   deleted" and a release build still showed the `Dev Server` and
   `Diagnostic Server` rows; the release builds of 1.0 and later have
   neither row.
   - **Done 2026-10-22** (production build 116 over dev build 84): the
     pairing, the registry and `Debug Mode` kept, the stream back 8 s after
     the install.
   - **If Composer asked "Restart Director?"**: reboot the controller as
     described under "Before you start", wait until Composer has Director
     again (7.5 min on 2026-10-22, under 3 min on 2026-10-24), choose File »
     Refresh Navigators, then check this step again. **Done 2026-10-24** for
     build 160 (Director lost at 23:55:14, back at 23:57:33; Shine became a
     dimmer only after the reboot).

## B. Importing lights (done; how lights come back)

3. The first import. **Done 2026-10-21** (dev build): "Import Lights"
   created 47 devices one at a time, bound and registered; `Lights` ended
   "47 lights on bridge, 47 imported, 47 new". Since the import-ui build
   (2026-10-21) the actions are **Import All New Lights** (every new light
   into its mapped room) and **Add Light** (one light, step 21); since 1.2
   **Import All New** and **Add From Hue**. On 2026-10-25 every
   light was remembered as deleted, so Import All New Lights created nothing
   and answered "Added no lights; skipped 47 deleted in Composer (Add Light
   re-creates one): <name> #<n> (deleted 2026-10-22), …"; a light comes back
   with Add Light (Add From Hue since 1.2).
4. After adding a light, open it in Composer:
   - Properties: `Status` "<Hue name> (<model>)", for example "Left Bedside
     Light (Hue color lamp)"; `Hue Light ID` "#<n> (<first 8 hex digits>…)";
     `Hue Name`, `Model` and `Hue Room` filled; `Online` "Online" while the
     bulb has power; `Driver Version` the build. No rows for click or hold
     rates, the On preset or button LED colours (step 35). Superseded
     (2026-10-25, #59): those settings of the light_v2 proxy now show above
     the driver's rows (step 35).
   - Connections: its "Hue Bridge" input already connected, `Connected To`
     "Hue Bridge->Hue Lights"; under Control Outputs the Top, Bottom and
     Toggle Button Links.
   - **Done 2026-10-21** (Left Bedside Light: "Left Bedside Light (Hue color
     lamp)", "#46 (e0e51794…)", "Master Bedroom", "Online"); the Button Links
     since build 146 (2026-10-22).
5. Import All New Lights a second time: no new device, and "No new lights on
   the bridge (<n> on bridge, <n> imported)" when nothing is deleted, or
   step 3's text. A new device is a bug. **Done 2026-10-21/22** (dev loop:
   "No new lights on the bridge (47 on bridge, 47 imported)").

The lights were left in the bridge's room after the first import; on
2026-10-22 the owner deleted them all instead of dragging them to their
rooms (step 20). Moving a device never touches its binding.

## C. Two-way state (needs a light: step 21 first)

6. Open the light's room in a Navigator. In the Hue app, turn the light off
   and on and change its brightness: the tile follows each change within
   1–2 s (the bridge reports once a second) and the bridge's `Events
   Received` rises. **Open** for a light on a Navigator; the bridge's fan-out
   of Hue events to the devices is verified (2026-10-21, dev loop).
7. A Hue dimmer switch or a Hue automation acting on the light: the same.
   **Open.**
8. Cut the bulb's power at the lamp: its `Online` turns "Offline" and the
   tile is disabled, possibly only after minutes (Hue is slow to notice);
   with power back it returns to "Online". Note the times. **Open** (an
   unpowered bulb read "Offline" on 2026-10-22; no timings taken).

## D. Control from Control4 (needs a light)

9. On the light's tile: tap on and off, then drag the slider to 25 %, 60 %,
   100 % and 0 %. The bulb responds within about a second and the slider
   settles on the level Hue reports, in whole percents (Hue answers 20 as
   20.16, the tile shows 20 %); 0 % is off, and a level from off turns the
   bulb on at that level. **Done 2026-10-21** (Desk Lamp: 25, 60, 100 and
   off all stuck).
10. A colour bulb offers a colour wheel and a colour temperature control, a
    white-ambiance bulb only the temperature, a white-only bulb neither. Pick
    a colour, then a temperature: the bulb follows each. Paste the
    temperature range offered (the bulb's own, roughly 2000–6500 K). (Until
    2026-10-25 the step also asked for the line "first SET_COLOR_TARGET
    params: …" from the light's Lua tab; build 316 no longer writes it.)
    **Done 2026-10-25 from the record:**
    the driver's own lines of 2026-10-22 show both kinds of pick from the
    phone on colour bulbs, a colour as `LIGHT_COLOR_TARGET_MODE=0` with X and
    Y, a temperature as mode 1 (e.g. X 0.317 Y 0.327, sent to Hue as mirek
    159); every bulb in this house has colour and temperature, so the
    white-ambiance and white-only cases cannot be shown here. The probe line
    is removed (`docs/design.md`, hardware pass of 2026-10-25).
11. Colour while off: turn a colour bulb off, pick a colour if the Navigator
    allows it (the bulb stays off), then turn it on: it comes on in that
    colour. **Done 2026-10-25** on a zone light (Bedside Lights): a
    temperature set while off sent nothing, and the turn-on carried it in the
    same PUT.
12. Slider spam: say when you start, drag one light's slider back and forth
    for five seconds, say when you stop. The bulb follows with a short lag
    and ends at the slider's final position; the bridge's `Event Stream`
    stays "Connected since …". With the bridge's `Debug Mode` On, paste its
    Lua output for those seconds: at most about ten "PUT light" lines a
    second and no 429. **Done 2026-10-25** on a zone light: 50 slider
    targets in five seconds became 9 grouped_light PUTs (the group queue: a
    burst of 3, then one a second; the latest value won), no 429, the stream
    stayed connected. A single light's queue (ten a second) was not run: the
    house has no Hue Light device; its pacing is pinned by `commands_spec`.

## E. The dev loop (on the house only for a test)

The house runs release builds, so nothing here applies unless the developer
installs a development build for a test (dev builds 276, 284 and 309 on
2026-10-25; `docs/status.md` says what runs now). With one, the developer
pushes Lua to the bridge and its devices from the VM (`docs/dev-loop.md`),
reads the bridge's log there, and runs the development commands (`Hue
Request`, `Probe Call`, `Lights Report` and the other probes; since #217,
2026-10-25, through signed dev-loop commands only) and the development
entries Composer shows on a dev build (until 1.2 the actions `Connection
Test`, `Reload Credentials` and `Check CA Pinning`; since 1.2 the four
"(dev) …" entries of the Diagnostics list); a light's or scene's reload line
appears only in its own Lua tab. The Hue Motion Sensor takes no code from
the loop: a change to it needs a Composer install.

- Stream address rotation, with `Event Stream Transport` = Web transfer
  only (since #317 the default network connection reads "<address>
  (network connection, binding 6001)" and does not rotate): after each
  reconnect `Event Stream` shows "Connected since" within seconds, and
  `Stream Address` shows a different spelling of the bridge address than
  before, "<spelling> (own queue, spelling <i> of <k>)" ("(own queue, the
  only spelling)" when the address has one octet below 8,
  "<address> (shared queue with commands: <reason>)" when the stream
  cannot have its own, such as an address with no octet below 8). The
  release build rotates the same way at every reconnect. **Done 2026-10-21** (dev loop,
  PR #6): two reloads took the second and third spelling and connected 200
  and 160 ms after the attempt; the row then read "<spelling> (own queue,
  rotating over <k> spellings; commands use <bridge address>)", reworded
  for Composer's column since.

## F. Controller restart and a long run

13. (spike step 12) Restart. Composer has no "Restart Director" command, so
    the test is a controller reboot from System Manager (yours). Expect,
    without touching anything: the bridge's `Status` "Paired", `Event
    Stream` "Connected since …", `Lights` and `Scenes` unchanged; every device
    bound (a device that cannot see its binding at start looks again 5, 15,
    30 and 60 s later, so allow a minute before taking "Not bound to a Hue
    Bridge" as a fault); tiles showing the real state (Shine ON at its room's
    percentage if it was on before); colour controls still on colour bulbs.
    Toggle something in the Hue app to confirm the stream.
    - **Done 2026-10-22 19:12–19:23** (build 150): Composer lost Director at
      19:12:58 and had it back, idle, at 19:20:35; the event stream was back
      at 19:19:28 (the pairing survived); the Right Bedside Light read "Right
      Bedside Light (Hue color lamp)", Online, version 150 at all 19 reads
      from 19:21:03 to 19:22:33, never "Not bound". **Again 2026-10-24**
      (build 160), Shine working afterwards. Not checked: tiles and colour
      controls of lights after a reboot.
14. (spike step 13) Long run: after at least an hour with the defaults, paste
    `Event Stream`, `Events Received` and `Lights`, and say whether a tile
    still follows the Hue app. **Open** as a recorded check (the house has
    run release builds since 2026-10-22).

## G. Rooms and lifecycle (the import-ui build, 2026-10-21)

All of this is in build 316 too. Verified through the dev loop on
2026-10-21: six resource GETs per resync, the one-time room auto-map (9 Hue
rooms matched Control4 rooms by name), Room Audit and Map Rooms By Name.
Steps 17, 20, 22 and 24 need a Hue Light device; step 21 adds one.

16. Bridge Properties: `Attention` ("None" when nothing needs you), `Last
    Action` (the result of your last click, continued on `Last Action (2)`
    to `(6)` when long), `Room Mappings` and `Lights` ("47 lights on bridge,
    0 imported, 0 new, 47 deleted" today). Since 2026-10-24 `Room Mappings`,
    `Lights`, `Scenes` and `Zone Lights` are drop-downs (`docs/status.md`,
    "Composer properties fit the column"): the row shows the summary and the
    list every item, and a pick snaps back to the summary. `Room Mappings`
    reads "<n> Hue rooms and zones;
    <u> unmapped (open the list to read)", and its list holds one "<Hue
    room> → <Control4 room>" line each ("Dining → Dining", "Basement
    Hallway → (unmapped)", a zone ending "(zone)"). When this step was
    checked, `Room Mappings` was one line ("Dining → Dining; Foyer → Foyer;
    …"). The arrows must render as arrows. **Done 2026-10-21**
    (`Attention` "None"; `Room Mappings` with 9 mapped rooms, 7 unmapped
    rooms and 7 unmapped zones; `Lights` "47 on bridge, 47 imported, 0 new, 0
    missing, 0 unbound, 0 deleted"; arrows intact).
17. A light's Properties: `Hue Room` (its Hue room's name), `Hue Light ID`
    "#<n> (<8 hex digits>…)", `Last Action`; its Actions tab: Adopt Hue Name
    above Forget This Light. **Done 2026-10-21** (Left Bedside Light: "Master
    Bedroom", "#46 (e0e51794…)"). From 1.2 (#334) the Actions tab is empty
    (step 75).
18. The bridge's Actions tab, top to bottom, on a release build (29
    actions): Pair Bridge, Add Light, Import All New Lights, Add Zone Light,
    Re-link Device To Light, Re-link Zone Light, Link Devices, Forget Light,
    Adopt Hue Names, Accept Names As They Are, Set Room Mapping, Map Rooms By
    Name, Room Audit, Add Scene, Add All Scenes Of Room, Re-link Scene,
    Forget Scene, Refresh Scenes, Refresh All, Add Motion Sensor, Import All
    New Motion Sensors, Add Motion Area, Re-link Motion Device, Forget Motion
    Device, Log Motion Diagnostics, Test Connection, Connect Event Stream,
    Disconnect Event Stream, Forget Pairing; a development build has
    Connection Test, Reload Credentials and Check CA Pinning before Forget
    Pairing (32). **Superseded in 1.2 (#334)**: 9 actions on a release
    build and on a development build alike (step 75). Click **Add Light**: a dialog with two pickers.
    `Light` lists the lights without a device, those deleted in Composer
    last as "<name> [<Hue room>] #<n> (deleted from Composer <date>)" (today
    all 47), or "(every light on the bridge is imported)" when there is
    none; `Room` lists "(mapped room)" then your rooms as "<Floor> / <Room>".
    Cancel. **Done 2026-10-21** (the dialog and lists render, the 23 actions
    of that development build in order, before Add Zone Light and Re-link
    Zone Light existed); **2026-10-22** the `Light` list held all 47 as
    deleted.
19. **Set Room Mapping**: pick a Hue room without a Control4 twin and the
    Control4 room it should default to, OK: `Last Action` "Mapped <Hue room>
    → <room>" and `Room Mappings` updated. **Done 2026-10-21/22** ("Mapped
    Mini Bar (zone) → Kitchen", then "Removed the mapping for Mini Bar
    (zone)"; the dialog listed the 23 Hue rooms and zones).
20. **Room Audit**: `Last Action` reads "<k> of <m> are not in the room their
    Hue room maps to: <light> is in <room>; Hue says <Hue room> → drag it to
    <room> in Composer if you want it there; …". Drag a few, run it again:
    they leave the list. Nothing is moved for you. **Done 2026-10-21** ("26
    of 26 are not in the room their Hue room maps to"; a click from Composer
    reached the driver). The drags were never done: the owner deleted the
    lights instead (2026-10-22).
21. **Delete and re-add** (the tombstone flow), which is also how any light
    comes back. Delete a light device in Composer: within seconds `Lights`
    ends "…, <d> deleted" with `<d>` one higher ("…, 1 deleted" when
    nothing else is) and `Attention` says nothing (a Composer delete is
    deliberate). Then **Add Light**: pick the light (listed with "(deleted
    from Composer <date>)") and pick "(mapped room)" or a room explicitly
    (the dialog remembers your last values), OK: `Last Action` "Added <name>
    #<n> to <room> (device <id>)", the device in that room with its Hue name,
    its tile working. Import All New Lights skips a deleted light by name
    (step 3's text). **Done 2026-10-21 17:22–17:23** (Vanity 3: "47 on
    bridge, 46 imported, 0 new, 0 missing, 0 unbound, 1 deleted", re-added
    within 400 ms, an empty `Room` accepted as the mapping) and **2026-10-22**
    (all 47 deleted, `Attention` stayed "None"; the Right Bedside Light
    re-added under build 125, since deleted again).
22. **Rename** a light in Composer (say "Downlight 4" → "Downlight Four"):
    within a minute `Attention` reads "1 Hue name differs from the Composer
    names: Downlight Four is Downlight 4 in Hue (Adopt Hue Names or Accept
    Names As They Are)". **Adopt Hue Names** renames it back: `Last Action`
    "Renamed 1 device: Downlight Four → Downlight 4 (device <id>) | Scenes:
    No Composer names differ from the Hue scene names | Zone lights: No
    Composer names differ from the Hue zone and room names" (the zone
    lights' part since build 196). Rename it again and click **Accept Names
    As They Are**: `Attention` drops the item. **Done in part 2026-10-21** (a
    rename raised the `Attention` item within seconds); Adopt and Accept on
    a real difference are **open**.
23. **The bare "Hue Light" device** (one added by hand). **Done 2026-10-22**
    (device 1034, bound from a development build with `C4:Bind` because
    Composer's drag cannot be automated): `Status` "Bound; waiting for the
    bridge", `Attention` and `Lights` unchanged; **Link Devices** "not linked
    1: Hue Light (device 1034): no unimported Hue light has that name; rename
    the device in Composer to the Hue light's exact name and run Link Devices
    again"; after **Forget Light** on Vanity 3 and renaming 1034 to "Vanity
    3", **Link Devices** "Linked 1 device: Vanity 3 (device 1034) to Vanity 3
    [Master Bathroom] #92 by name | Scenes: All 2 bound scene devices are
    registered". To repeat it on the release build, bind the device by
    dragging the bridge's "Hue Lights" output onto its "Hue Bridge" input in
    Connections.
24. **Re-link** is for a bulb replaced or deleted on the Hue side: its device
    reads "Gone from the Hue bridge since <date time>; re-link or Forget" and
    Re-link Device To Light's `Device` list offers it as "<name> (device
    <id>, gone since <MM-DD>)"; pick the replacement in `Light`: "Re-linked
    device <id> (was <old>) to <new> [<Hue room>] #<n>", the device keeping
    its name, room and programming. A device you ran Forget Light on is not
    offered; it comes back by binding it again and Link Devices. **Open**
    (no spare bulb).

## H. Scenes (the scenes build, 2026-10-21; a dimmer since build 160)

`hue_scene.c4z` must be in the project (step 1) before Add Scene can create a
device. Verified through the dev loop on 2026-10-21: the scene catalogue GET
at every resync, recall and status events, the bridge's scene actions.

25. Bridge Properties: `Scenes` "<n> scenes + <t> time-based on bridge, <m>
    imported, <w> new" once the stream has done its first full read, then ",
    <g> missing", ", <u> unbound" and ", <d> deleted" when not 0 ("<m>
    imported" alone before; "<t>" is "?" until the time-based scenes are
    read). Written when it read "<n> on bridge, <m> imported, 0 missing, 0
    unbound, <d> deleted"; reworded 2026-10-24 (time-based scenes, build
    180, and Composer's column) and for #325 (one wording for the four list
    rows; "<n> + <t> time-based on bridge, <m> imported, <d> deleted"
    before, missing and unbound only when not zero). The Actions tab has Add
    Scene, Add All Scenes Of Room, Re-link Scene, Forget Scene and Refresh
    Scenes between Room Audit and Test Connection. **Done 2026-10-21** (the
    scene actions run from Composer). From 1.2 (#334) Add From Hue, Link
    Device, Forget Device and Diagnostics take their place (step 75).
26. **Add Scene**: the `Scene` list holds every scene without a device as
    "<Room>: <Scene>", zones as "<Zone> (zone): <Scene>", dynamic ones ending
    " (dynamic)", grouped by room, those deleted in Composer last; since
    build 180 a room's or zone's time-based scenes come first in its group
    as "<Room>: <name> (time-based)", and an ordinary scene a schedule uses
    ends " (in <schedule>)". `Room` offers "(mapped room)" first. A zone
    scene with "(mapped room)" while the zone is unmapped: "Not added:
    Nightlight: Hue room Bedside Lights (zone) not mapped; pick a room, or
    Set Room Mapping first". With a room picked:
    "Added <scene> to <room> (device <id>)" and a dimmer tile (a switch
    before build 160), named like the scene for a room scene ("Shine") or
    with the zone's name in front for a zone scene ("Bedside Lights
    Nightlight"). **Done 2026-10-21** (Bedside Lights Nightlight, device
    1132, Master Bedroom); today's device is Shine (1162).
27. Tap the tile ON: the scene's lights take the scene within a second and
    the tile shows ON with the room's percentage. Tap OFF: the whole room or
    zone goes off with one request and the tile shows OFF (0 %). Change one
    of the scene's lights by hand (Hue app or its own tile): since build 160
    the scene tile **stays ON** and shows the room's new percentage (before,
    it dropped to OFF); the room turned off, or another scene of it played,
    turns the tile OFF (step 47). **Done 2026-10-21** for ON and OFF
    (Nightlight: the bridge confirmed the recall after 240 ms, the lights
    were off 360 ms after OFF).
28. The scene's Properties: `Status` "Hue scene <scene> in <room>" ("Hue
    scene Shine in Master Bedroom"; a zone ends "(zone)"), `Hue Scene`, `Hue
    Room`, `Hue Scene ID` "#<id> (<8 hex digits>…)", `Recall As` "As set in
    Hue", `Online` "Online", and no rate or LED colour rows (step 35;
    superseded 2026-10-25, #59: the proxy's hold rates and LED colours now
    show). A time-based scene has no `Recall As` row and reads "Hue
    time-based scene <name> in <room>; now <slot> (from <HH:MM>)" or "…;
    not running".
    Change `Recall As` to "Static", click the row's **Set** button, tap ON:
    the scene is set once instead of played (with the bridge's `Debug Mode`
    On, its Lua tab shows the recall "as static"). Actions: Adopt Hue Name
    above Forget This Scene (from 1.2 none, step 75). **Done 2026-10-21 22:03–22:04** (after Set the
    recall went out as static) and **2026-10-22** ("Static" → "As set in
    Hue" through the Set button).
29. **Add All Scenes Of Room** with a mapped room that has scenes: "Added <k>
    scenes of <Hue room> to <room>: <scene> (device <id>), …", one tile
    each; run again: "No new scenes in <Hue room> (<k> on bridge, <k>
    imported)", or "No new scenes in <Hue room> (<n> scenes and <t>
    time-based on bridge, <k> imported)" where the room has time-based
    scenes (they are added too, after the ordinary ones). **Done
    2026-10-21** on Patio (Ibiza and Lily; the second run "No new scenes in
    Patio (2 on bridge, 2 imported)").
30. Delete a scene device in Composer: `Scenes` ends "…, <d> deleted" with
    `<d>` one higher ("…, 1 deleted" when nothing else is); Add
    Scene lists it last as "<Room>: <Scene> (deleted from Composer <date>)"
    and re-adding works; Add All Scenes Of Room skips it: "Added no scenes;
    skipped 1 deleted in Composer (Add Scene re-creates one): <scene>
    (deleted <date>)". **Done 2026-10-21** (Ibiza; the bulk-skip text not
    recorded).
31. **Forget Scene** on one device: "Forgot <scene> (device <id>): unbound
    and left in the project for you to delete; the Hue scene is listed under
    Add Scene again"; the device's `Status` "Forgotten by the bridge (was Hue
    scene <scene>). Delete this device in Composer, or bind it again and use
    Link Devices". Delete it in Composer. **Done 2026-10-21** (Ibiza, device
    1138).
32. A scene deleted in the Hue app (use a throw-away one): its device reads
    "Scene deleted in Hue since <date time>; ON does nothing; re-link or
    Forget", `Online` "Offline", and `Attention` "1 scene missing from the
    bridge: …"; **Re-link Scene** points the device at another scene
    ("Re-linked device <id> (was <old>) to <Room>: <Scene>") and the tile
    works again; Adopt Hue Name then renames it. **Done 2026-10-21** (a test
    scene made through the API; device 1140 re-linked to "Bedside Lights
    (zone): Read" and renamed "Bedside Lights Read").

## I. Keypads and the scene dimmer (builds 146–160)

The contracts are `docs/keypad-design.md` and `docs/scene-dimmer-design.md`;
the owner's manual (chapters 9.4 and 11) says the same in prose.

Setup (done for Shine on the Bedside Lights Switch):

33. The switch: in its Properties tick "Use as 2 Button Keypad" and leave
    "Buttons Control Load" unticked. Its own load then follows programming
    only, so keep it at 100 % (a "when the project loads" program, for
    example) so the Hue bulbs keep power. Set its "LED Behavior" to the
    option that follows the connected device: "Push/Release" only lights a
    button while it is pressed. **Done** for the Bedside Lights Switch
    (Buttons Control Load off; its LEDs follow Shine, 2026-10-24).
34. Connections: select the Hue Scene (or Hue Light) device. Its Control
    Outputs list "Top Button Link", "Bottom Button Link" and "Toggle Button
    Link". Drag the switch's Top button onto Top Button Link and its Bottom
    button onto Bottom Button Link; a one-button keypad goes to Toggle Button
    Link. As soon as a button is bound its LED shows the device's state: top
    lit blue while the device is on, bottom lit blue while it is off.
    **Done** by 2026-10-23 (Bedside Lights Switch → Shine).
35. The device's Properties show no rows for click or hold rates, the On
    preset or button LED colours: the drivers hide the proxy's own settings
    (`hide_proxy_properties`), so the defaults apply (a tap on a light ramps
    over 250 ms, a hold covers the full range in 5 s, the On preset is
    100 %, the LEDs are blue). Showing them would be a capability change
    (a reboot). **Open** as a recorded check (`docs/status.md` states it).
    Superseded (2026-10-25, #59): the drivers now declare
    `hide_proxy_properties` False. After the install and the owner's
    controller reboot, a Hue Light lists the On preset, click and hold rates
    and LED colours and a Hue Scene its hold rate and LED colours (the
    scene declares no click rates and no On preset); the defaults above
    stay until you change one. A change reaches the driver at once, and the
    driver answers with the value in use, so Composer keeps showing it; a
    value out of range (preset 1–100 %, rates 0–86400000 ms) is not taken.
    Change a hold rate once and see it on a keypad (#59's hardware check).
    **Done 2026-10-25 except on a keypad** (dev builds of the night, after
    the reboot; `docs/design.md`, "Hardware pass of 2026-10-25 night"): the
    proxy's settings page appeared above the driver's "Advanced Properties"
    on light (a zone light) and scene devices; a field commits on Enter and
    arrives as `SET_HOLD_RATE_DOWN RATE=2000`, and a hold down from 3 % then
    went out over 40 ms; Composer kept the value once the drivers answered
    with the bare value (rounds 41 and 42, `common/device.lua`). **Open**: a
    changed rate on a physical keypad.
    Superseded (2026-11-08, #421): the click rates default to 3 s each and
    are the time of the whole range; step 88 reads them back on every Hue
    Light device.

A Hue Scene on the keypad (Shine):

36. Tap top: Shine plays within about a second; the tile shows ON with the
    room's percentage; the top LED lights and the bottom goes dark. Tap top
    again after a dim: Shine plays again at its own brightness. Tap bottom:
    the whole Master Bedroom room turns off, the tile shows OFF, the bottom
    LED lights. **Done 2026-10-23** (taps) and **2026-10-24** (LEDs, build
    160).
37. With Shine on, hold top (longer than about half a second): the room
    brightens while you hold, Shine's colours and the differences between
    its lights kept, and stops where you let go; 1 % to 100 % takes about
    5 s. Hold bottom: it dims and stops where you let go. The tile stays ON;
    its percentage moves at most once a second and settles on the level Hue
    reports about a second after you let go. Letting go never also plays or
    turns off the scene. **Done 2026-10-23** (build 154: hold-to-dim works).
    Reopened 2026-10-25 (#249): measured, every such hold ran to full or
    off in about a second, because Hue ignores the ramp time on a dim of a
    whole room or zone; the 2026-10-23 pass saw the hold stop, not ramp.
    **Open** for 1.3 (`docs/group-hold-design.md`): on a room or zone with
    up to 10 lamps on, a hold down from 100 % released after about 2.5 s
    (2 s of dimming after the 0.4 s hold delay, at the default 5 s for the
    range) ends at roughly 60 %, the lamps' differences kept and lamps that
    were off still off; on more than 10, the same hold moves in steps of
    20 %, one a second, and so does any hold while a time-of-day scene runs
    in the room or a scene plays there with moving colours, which keep
    running.
38. With the room off, hold top: Shine starts at its dimmest (1 %), the LEDs
    show on at once, and it brightens until you let go. Hold bottom while
    off: nothing happens. **Done in part 2026-10-25** through Shine's Lua
    command window (dev build 284; `docs/design.md`, "Hardware pass of
    2026-10-25 night"): a top hold from off, released at 800 ms, recalled
    Shine at 1 % and sent no dim, and a bottom tap turned the room off.
    **Open**: a longer hold, the LEDs, a physical keypad.

A Hue Light on a keypad (needs a light; the Floor Lamp Switch is free):

39. Add Light (step 21) for the lamp, then bind the switch's buttons to the
    light's Top and Bottom Button Links as in step 34.
40. Tap top: the light goes to 100 % (the On preset) over 250 ms, from off
    or from any lower level, and the top LED lights. Tap bottom: off over
    250 ms, and the bottom LED lights. (100 % and 250 ms are the defaults;
    since #59 they are the light's own On preset and click rates, step 35.)
    Superseded (2026-11-08, #421): a tap ramps over the click rate, now
    3 s for the whole range by default, and a later tap stops the ramp;
    section M (steps 88 to 95).
41. With the light on, hold top: it brightens until you let go (the full
    range in about 5 s) and stays at the level reached; the tile settles on
    the level Hue reports, or on the driver's estimate a second later. Hold
    bottom: it dims toward the minimum, never off, and stops where you let
    go. With the light off, hold top: it comes on at 1 % and brightens from
    about half a second later. Hold bottom while off: nothing.
42. Turn the light off and on in the Hue app: the tile and the keypad LEDs
    follow within 1–2 s.
    - **Done 2026-10-22** for taps through a light's Button Links
      (`docs/status.md`). **Open** for 40–42 as described: holds have used
      Hue's own relative dim, and the light has driven the keypad LEDs, only
      since 2026-10-23, and no Hue Light device has been in the project
      since.
    - **Done in part 2026-10-25** on a zone light (a Hue Light device of
      kind group) through its Lua command window (dev build 284;
      `docs/design.md`, "Hardware pass of 2026-10-25 night"): a top hold
      from off, released at 800 ms, turned it on at 1 % (one PUT) and sent
      no dim; a bottom hold with a click 100 ms after the release sent dim
      down and stop, and the click was ignored; a bottom tap turned it off
      over the proxy's click rate (0.75 s on that device).

The scene dimmer (Shine):

43. After installing a build that changes the scene's capabilities, as 160
    did, the tile shows only on and off until the controller is rebooted and
    Navigators are refreshed (step 2); afterwards it has a slider and a
    percentage. **Done 2026-10-24.**
44. With Shine on, the percentage is the Master Bedroom's brightness as Hue
    reports it: the average of the lights that are on, in whole percents
    (100 % until Hue has reported one). Compare it with the room's brightness
    in the Hue app. **Done 2026-10-24** (a slider with the room's percentage
    in the Control4 app on the owner's iPhone).
45. With Shine on, drag the slider to about 30 %: within about a second the
    room dims, Shine's colours and the differences between its lights kept,
    and the tile settles on the level Hue reports. Drag to 80 %: it
    brightens the same way. **Done 2026-10-24** ("behaves correctly").
46. Drag to 0 %: the room turns off with one request, the tile shows OFF and
    the bottom LED lights. From off, drag to 40 %: Shine plays with its
    lights at 40 % and the tile shows ON at 40 %. From off, a tap or 100 %
    plays Shine as designed. **Done 2026-10-24** for 0 % and back on (the
    LEDs follow between 0 % and on); playing at a level from off is **open**.
47. The Hue app and the on rule (Shine on first):
    - Dim the room in the Hue app: Shine's tile stays ON and its percentage
      follows within 1–2 s; the LEDs stay on.
    - Change one of the room's lights in the Hue app (colour or level): the
      tile stays ON. Hue no longer calls Shine active, but the device keeps
      it on until the room goes off.
    - Turn the room off in the Hue app or with a Hue dimmer switch: the tile
      shows OFF and the LEDs follow.
    - Play Shine from the Hue app: the tile shows ON at the room's
      percentage.
    - Play another Master Bedroom scene from the Hue app: Shine's tile shows
      OFF although the room stays lit.
    - **Open.**
48. The on state across a restart (only when a reboot suits you): with Shine
    on after a dim, reboot the controller; afterwards the tile is still ON at
    the room's percentage. **Open.**
49. Programming (optional): a "when Shine turns off" event fires when the
    room is turned off in the Hue app and when another of its scenes is
    played (step 47), and a "when Shine turns on" event when Shine is played
    from the Hue app. **Open.**

## J. Motion sensors and MotionAware areas (1.1 beta 1, #268)

Written on 2026-10-26, before the build, from the contract
(`docs/motion-design.md`) and the texts of `docs/edge-cases-motion.md`
(EC) §6; check every quoted text against the build that ships as
`v1.1-beta.1`. The owner's manual says the same in prose (chapter 14, and
the Hue Motion Sensor's own Documentation tab). The house has the Hue
Bridge Pro and no motion sensor or MotionAware area, so steps 50 to 60
are the smoke test without sensors: EC §10 items 1 to 4 and the probes H1
to H4 of `docs/motion-control4-research.md` (C4R) §8. H5 (a
`C4:RecordHistory` probe in a dev build) is not part of beta 1 (contract
D11). Steps 61 to 72 are the tester's first round: C4R T1 to T8, the
questions of `docs/motion-hue-research.md` (HR) §7.1 and EC §10 items 5
to 8. His results arrive as Beta feedback issues, or through the owner,
and are summed up on #268.

The house smoke test (no sensor; the Windows session, with the owner for
the drag in step 59 and the reboot in step 58):

50. **Install the prerelease** (C4R H1; contract §7). Use Driver » "Add or
    Update Driver or Agent…" and select the four files of `v1.1-beta.1`
    (`hue_bridge.c4z`, `hue_light.c4z`, `hue_motion.c4z`,
    `hue_scene.c4z`), then Open. Expect Composer's "Update Succeeded"
    message naming all four (paste it: the new driver may be listed as
    added, the other three as updated) and **no "Restart Director?"**. The
    motion driver declares no `<capabilities>`, and the other three change
    none. Within a minute every Hue device shows the new `Driver Version`.
    If Composer does ask, note which driver it names, then reboot as under
    "Before you start".
    - **Done:** open.
51. **Nothing regresses** (contract §7). On the bridge, expect `Status`
    "Paired", `Event Stream` "Connected since <HH:MM:SS>", and `Attention`,
    `Lights`, `Scenes` and `Zone Lights` as before the install (step 2).
    Shine plays and turns off from its tile, and the zone light Bedside
    Lights switches from its tile. Disconnect Event Stream, then Connect
    Event Stream: the feed is back within seconds. The full read then runs
    lights, scenes, zone lights and then motion (contract §4.4), and the
    rows are unchanged.
    - **Done:** open.
52. **The bridge's new row and actions.** Properties has a `Motion Sensors`
    row right after `Zone Lights`: one drop-down for sensors and areas
    together. Paste its summary and the lines of its list. The house has no
    sensor and no area, so expect the summary "0 sensors + 0 areas on
    bridge, 0 imported, 0 new" ("0 imported" alone until the first full read
    after the install; it read "0 sensors and 0 areas on the bridge; 0
    added" before #325) and no line under it. The Actions tab has Add Motion
    Sensor, Import All New Motion Sensors, Add Motion Area, Re-link Motion
    Device, Forget Motion Device and Log Motion Diagnostics. Paste the full
    order of the tab, 29 buttons on a release build (27 at 1.1 beta 1,
    before Refresh All and Import All New Motion Sensors; 22 before 1.1), so that the quick reference in the manual's
    chapter 13 and the caption of its picture in chapter 5 can follow it.
    Superseded in 1.2 (#334): the bridge has no motion actions of its own
    (step 75).
    - **Done:** open.
53. **Add Motion Sensor and Add Motion Area with nothing to add** (EC §10
    item 4; EC B5). Open Add Motion Sensor and open its `Sensor` list:
    paste the one line it holds, since the house bridge has no sensor
    (expected "(no motion sensors on the bridge)"; "(no motion sensors
    fetched yet; connect the event stream)" before the first full read).
    Its `Room` list has "(mapped room)" first. Cancel. Do the same with
    Add Motion Area and its `Area` list: the Bridge Pro serves the area
    types but has no area (expected "(no MotionAware areas on the
    bridge)"). Then open each dialog again, leave the lists empty and click
    OK: paste the refusal in `Last Action` (expected "Not added: pick a
    motion sensor first" and "Not added: pick a MotionAware area first").
    Nothing is created.
    - **Done:** open.
54. **Log Motion Diagnostics** (contract §4.3; HR §7.2 items 1 and 2).
    Select the bridge and open its **Lua** tab, then its Actions tab. Click
    Log Motion Diagnostics and return to the Lua tab within 20 seconds.
    Expect `Last Action` "Motion diagnostics start in 20 seconds: open
    this bridge's Lua tab now. The pass and 10 minutes of events follow;
    copy them into the Beta feedback issue.", then in the Lua output (each
    line of the diagnostics starts with "Hue Bridge: diag: ") the pass and
    its last line "Motion diagnostics: pass done (0 sensors, 0 areas, <n>
    automations); capturing events for 10 minutes." After the ten minutes
    `Last Action`, and the Lua output, read "Motion diagnostics done: <n>
    items of events logged. Copy the Lua output into the Beta feedback
    issue." Paste the whole pass, and check:
    - the bridge's model and firmware, and the types `/resource/clip`
      serves, with `motion_area_configuration`, `convenience_area_motion`
      and `security_area_motion` among them;
    - `motion_area_configuration` answered with no items, and
      `motion_area_candidate` with a list of the house's compatible lights
      or a 404;
    - whether any room or zone lists `grouped_motion` without a sensor
      (expected: none);
    - the type counts, cameras, contact sensors and grouped motion
      included;
    - the house's Hue automations (`behavior_instance`, at most 40), each
      named by its script, with names as "name#N" and every time of day
      shown as the literal text "<clock>";
    - **the redaction on real data**: no room, zone or light name in clear
      (names read "name#1", "name#2"), no id longer than its first 4
      characters and "…", no MAC address, no bridge id, and no time of
      day in any line (the capture counts seconds from the start of the
      pass, "+12.40s");
    - **Composer's pane** (`docs/composer-remote.md` rule 13): are the
      lines of the pass all there, although the Actions tab was showing
      when they were written? If some are missing, say which. The manual
      (14.15) gives testers this same procedure and needs the answer.
    - **Done:** open.
55. **The stock proxy file** (C4R H4; read only). On the Windows PC, find
    `contactsingle_motionsensor.c4i` among Composer's own drivers (search
    Composer Pro's installation folder) and paste its path.
    - **Done:** open.
56. **A motion device added by hand** (C4R H2; contract §7). Select a
    room, open Items » Search, type "Hue Motion" and double-click "Hue
    Motion Sensor" (manufacturer Philips Hue; paste the driver's name and
    model as the search lists them). Expect:
    - in the tree, Control4's motion sensor icon, not a Hue icon;
    - Properties: the proxy's rows first (Invert Sensor unticked, Enable
      Debounce Timer, Debounce Time (ms) 100, State, Verified "No"), then
      the driver's rows under Advanced Properties in the contract's order:
      Driver Version, Status, Online, Enabled, Kind, Hue Name, Hue Room,
      Model, Hue Motion, Light Level, Temperature, Battery, Occupancy Hold
      Time (s) ("0"), Last Action, Debug Mode. Paste which of them a device
      without a kind shows. `Status` reads "Not bound to a Hue Bridge";
    - Actions: Refresh From Bridge, Test: Motion, Test: No Motion (from 1.2
      only Test Motion Programming, step 87);
    - Connections: a "Hue Bridge" control input and a "Temperature"
      output, and no visible proxy connection;
    - Programming, the device's events: senses motion, stops sensing
      motion, Light Level Changed, Temperature Changed, Battery Low, Battery
      Normal, Offline, Online, Switched Off In Hue, Switched On In Hue. Its
      conditionals: is sensing motion, is not sensing motion, State is
      Verified, then the driver's own, worded as in `driver.xml`: Online,
      Enabled in the Hue app, Battery Low, Light Level (lux), Temperature C,
      Battery Level (%). Its variables: ContactState, StateVerified,
      LastActionTime, Online, Enabled, Light Level, Temperature C,
      Temperature F, Battery Level, Battery Low.
    - **Done:** open.
57. **Test: Motion and Test: No Motion** (C4R H3; contract §7; from 1.2 the
    one action Test Motion Programming, step 87). Make two
    NUMBER variables first (Agents » Variables, "Motion Test On" and
    "Motion Test Off"). In Programming, add "when <test device> senses
    motion: increment Motion Test On" and the same for "stops sensing
    motion" with "Motion Test Off". Then:
    - Test: Motion: State "Open", Verified "Yes", Motion Test On +1, and
      `Last Action` saying it was a test (the build writes "Test: motion
      sent; Hue's state returns within 30 s"; paste it);
    - Test: No Motion within 30 s: State "Closed", Motion Test Off +1;
    - Test: Motion, then wait 40 s without a click: expect State "Closed"
      again 30 s after the click and Motion Test Off +1, since a device
      that knows no Hue state goes back to what it showed before the first
      test (Closed), as a change; paste State and both variables;
    - the variables `ContactState` and `StateVerified` in Composer while
      Open and while Closed (C4R §2.1 expects `ContactState` true while
      Closed);
    - in the Control4 app, Security » Locks & Sensors: the test device is
      listed, with History entries for the changes (C4R T3, here without a
      sensor). Note whether notifications can be switched on for it
      (OS 3.4).
    - **Done:** open.
58. **Verified across a restart** (EC §10 item 1, as far as a device
    without a sensor can show it; only when a reboot suits you). Leave the
    test device Closed with Verified "Yes" (Test: No Motion). Reboot the
    controller from System Manager, then read State, Verified and `Status`
    on the test device, and the two variables. Verified "No" means the
    proxy forgets at a restart and waits for the device's first state (EC
    §0.2, assumed there). The device sends nothing after a start until the
    bridge reports (EC C12), so with no sensor it stays that way until a
    test. Expect neither event fired (the variables unchanged), and
    `Status` "Not bound to a Hue Bridge" and `Online` "No" after the first
    minute (it is not connected, and a device still unbound a minute after
    its start treats that as a disconnection). EC §10 item 2, a state that
    changed during the restart, needs a sensor: step 69.
    - **Done:** open.
59. **A hand-added device connected** (EC C1; optional, needs the owner's
    hands, since the Windows session cannot drag). Connect the test
    device's "Hue Bridge" input to the bridge's "Hue Lights" output.
    `Status` reads "Bound; waiting for the bridge". On the bridge, Link
    Devices: paste the motion part of `Last Action` (no unimported motion
    sensor has the test device's name). Disconnect it again: `Status` "Not
    bound to a Hue Bridge", and `Attention` gains no item, since the
    device was never linked.
    - **Done:** open.
60. **Delete the test device** (EC §10 item 3; EC C4). Delete it in
    Composer (select it, Delete, Yes). The test program's events go with
    it: Programming no longer lists them. That is why the manual says
    re-link, never delete. The bridge's `Motion Sensors` and `Attention`
    stay as they were, since the device was never linked. Delete the two
    test variables.
    - **Done:** open.

The tester's first round (his system, his sensors; he follows the manual's
chapter 14, and the owner passes on these steps and the answers):

61. **His setup** (C4R T1 and §9 questions 1 to 4; HR §7.1 item 1).
    Collect:
    - the Control4 OS and Composer Pro versions;
    - the bridge's `Bridge Model` and `Bridge Firmware`;
    - the sensors, by model id in the Hue app (indoor SML001 or SML003,
      outdoor SML002 or SML004), and how many;
    - the MotionAware areas, if any (Bridge Pro only);
    - how he programs motion today (Timer agents, or a hold on the device);
    - whether he wants temperature on Navigators or in a thermostat.
    - **Done:** open.
62. **Install** as in step 50 on his system: no "Restart Director?", every
    Hue device on the new `Driver Version`, and a `Motion Sensors` row
    that lists his sensors and areas. Paste the summary and the list.
    - **Done:** open.
63. **Diagnostics first** (C4R T8; HR §6 and §7.1 items 1 to 9; EC §10
    item 5). Run Log Motion Diagnostics before adding any device,
    following the manual's 14.15. During the ten minutes:
    - walk past each sensor twice, waiting in between until it reports no
      motion;
    - switch on a lamp next to one sensor;
    - walk through each area.

    He reads the output for private data, then posts it in a Beta
    feedback issue. From it we read:
    - the served types, and whether the deprecated fields are still sent
      (HR §7.1 item 2);
    - the sensitivity and its status (item 5), and whether sensors are
      children of rooms and which groups carry `grouped_motion` (item 7);
    - the battery state (item 8);
    - for an area: its group, participants and health, and which of its
      two services changes on a walk-through (item 9; EC §10 item 7 in
      part);
    - the order and timing of the motion items around one walk past, and
      whether `changed` is on every item (EC §10 item 5; EC R6);
    - how long motion stays true after the last movement, and whether
      anything arrives while movement continues (HR §7.1 item 3);
    - how often light level and temperature arrive (item 4).
    - **Done:** open.
64. **One sensor added** (C4R T2). Add Motion Sensor with the sensor and
    "(mapped room)" or a room: "Added <sensor> to <room> (device <id>)".
    Its Properties: `Status` "Hue motion sensor <name> in <Hue room>",
    `Kind` "Motion sensor", `Model` "<product name> (<model id>)", `Online`
    "Yes", `Enabled` "Yes", and `Hue Motion`, `Light Level`, `Temperature`
    and `Battery` filled; Verified "Yes" once the first state has arrived.
    With a test program as in step 57: walk in, and State turns "Open" and
    "senses motion" fires; leave, and it turns "Closed" and "stops sensing
    motion" fires. Time, three times, from the last movement to Closed
    (Hue's own hold).
    - **Done:** open.
65. **In the Control4 app** (C4R T3). Security » Locks & Sensors lists the
    sensor, with its history, and notifications can be switched on for it
    (OS 3.4).
    - **Done:** open.
66. **Occupancy Hold Time** (contract D10). Set it to 60 and click Set.
    Walk past and leave: `Hue Motion` reads "No motion since <HH:MM>"
    while State stays Open; about 60 s later State turns Closed and "stops
    sensing motion" fires once. Walk past again during the hold: it stays
    Open, and the hold starts again in full at the next "no motion". Set
    it back to 0.
    - **Done:** open.
67. **The temperature output** (C4R T4; contract D16). Add the
    Temperature Display driver to the sensor's room and connect its
    "Temperature In" to the motion device's "Temperature" output. Expect
    the display to show the temperature on a Navigator. Optionally,
    connect the output to a thermostat with a remote sensor input: does it
    take the value, and does it still use it after 20 minutes of steady
    temperature? A thermostat is reported to drop readings older than 15
    minutes, and the contract has no periodic re-send (only each full read
    sends the last value again).
    - **Done:** open.
68. **Light level, temperature, battery** (C4R T5). The device's rows and
    variables agree with the Hue app. Light Level Changed fires when a
    lamp next to the sensor is switched on (a test program as in step 57).
    - **Done:** open.
69. **A restart** (C4R T6; EC §10 item 2; EC R4; only when a reboot suits
    him). With the room empty and the sensor Closed, reboot the
    controller. Afterwards State is Closed, Verified "Yes" once the bridge
    has reported, and no event fired. Then reboot again while someone
    walks in during the restart: "senses motion" fires once after the
    start, late but never twice.
    - **Done:** open.
70. **Switched off, and unreachable** (EC §10 item 6; EC S7, S8, S9).
    Switch the sensor off in the Hue app while it shows motion. Expect:
    - State Closed at once, and "stops sensing motion" fires once;
    - `Enabled` "Switched off in the Hue app", and Switched Off In Hue
      fires;
    - `Status` "Switched off in the Hue app; no motion is reported";
    - `Attention` "1 motion sensor switched off in the Hue app: <name>".

    Switch it on: `Enabled` "Yes", and Switched On In Hue fires. Then
    remove its batteries and time how long it takes until `Online` reads
    "No" and `Status` "Not reachable since <HH:MM>; motion not current",
    with the contact left as it was. After an hour, at the bridge's next
    refresh of its rows (click Room Audit), `Attention` shows "1 motion
    sensor not reachable for more than 1 h: <name>". Put the batteries
    back: `Online` "Yes", and the item leaves `Attention` at once.
    - **Done:** open.
71. **One MotionAware area** (C4R T7; EC §10 items 7 and 8; EC A5, A6,
    A9; a Bridge Pro with an area only). Add Motion Area: "Added <area> to
    <room> (device <id>)". `Kind` and `Model` read "MotionAware area", and
    `Status` "MotionAware area <name> in <room or zone>" ("MotionAware area
    <name> (whole home)" for the whole home). Walk through: Open, then
    Closed, as in step 64. Pause the area in the Hue app and resume it:
    "Paused in the Hue app; no motion is reported", `Enabled` and the two
    events. Switch one of its lights off at the wall: `Status` "Area
    degraded: <n> of its <m> lights not responding" (or "Area degraded in
    Hue; check that its lights are powered", or "Area recovering in Hue");
    is motion still reported? If he uses the area for security as well as
    for lights, switch its use in the Hue app: does the device still
    follow motion?
    - **Done:** open.
72. **Optional: a sensor deleted and paired again** (HR §7.1 item 10; EC
    S5, S4, S6). With Log Motion Diagnostics capturing, delete the sensor
    in the Hue app and pair it again. Expect:
    - the device reads "Sensor deleted in Hue since <date>; re-link or
      Forget", and fires "stops sensing motion" once if it showed motion;
    - the new sensor appears in `Attention` at once, with a re-link hint:
      "1 new motion sensor on the bridge: <label> (same radio as <name>,
      device <id>; re-link?) (Add Motion Sensor)";
    - Re-link Motion Device points the old device at it, and its
      programming keeps working.
    - From 1.2 (#334): the sensor paired again keeps its radio, so its old
      device is re-linked by itself (`Last Action` "Re-linked <name> to its
      sensor (same radio, new Hue id)"); a new sensor with the old one's
      name in its Hue room reads "1 new motion sensor on the bridge may be
      a replacement: <label> (looks like <name>, device <id>; re-link?)
      (Link Device)", and Link Device points the old device at it.
    - **Done:** open.

## K. Raise Level By and Restore Saved Level (#297)

Written on 2026-10-26, before the build, from the contract
(`docs/relative-level-design.md`); check every quoted text against the
build that brings the two commands. The owner's manual says the same in
prose (chapter 10, with this setup as its example, and the Hue Light's own
Documentation tab). The commands change no `<capabilities>`, so the
install needs no reboot. The Windows session reads Composer; the owner
makes the Programming drags (synthesized drags start no OLE drag,
`docs/composer-remote.md`) and walks. Superseded (2026-10-27, #312): the
Windows session's drags build programming and bind Connections too
(`docs/composer-remote.md`, "Learned 2026-10-27"); the owner only walks.

73. **The house setup** (contract §3): the two Foyer lamps get 30 points
    brighter when the MotionAware area senses motion, and go back to their
    own levels 5 minutes after the last movement.
    - Install the build in place, all four files, as in step 50. Expect no
      "Restart Director?" and every Hue device on the new `Driver Version`.
    - The house has no Hue Light device for a single lamp (all deleted on
      2026-10-22, step 21). Add each Foyer lamp with Add Light and `Room`
      "(mapped room)" (Foyer → Foyer): "Added <name> #<n> to Foyer
      (device <id>)". Paste both.
    - On the area's motion device, set `Occupancy Hold Time (s)` to 30 for
      the checks below and click Set (300 at the end). The area's Hue
      automation stays at "do nothing" on motion and on no motion
      (`docs/status.md`), so only Control4 moves the lamps.
    - Programming: select a Foyer lamp among the actions and paste where
      Composer lists Raise Level By and Restore Saved Level, the two
      commands' parameters with their ranges (expected `Points` 1 to 100
      and `Ramp (ms)` 0 to 60000), the values Composer fills in before any
      change (whether it offers the defaults 30 and 1000 is not known), and
      how a dragged line reads in the script. Then the four drags: on the
      motion device's event "senses motion", Raise Level By with `Points`
      30 and `Ramp (ms)` 1000 for each lamp; on its event "stops sensing
      motion", Restore Saved Level with `Ramp (ms)` 1000 for each.
    - The walk: set one lamp to 40 % and switch the other off, then walk
      through the Foyer. Within about two seconds the first fades to
      70 %, `Last Action` "Raised from 40 % to 70 % (saved 40 %)", and the
      second comes on at 30 % (paste its `Last Action`). Leave: about 10 s
      after the last movement the motion device's `Hue Motion` reads "No
      motion since <HH:MM>" while State stays Open; 30 s later "stops
      sensing motion" fires, the first lamp fades back to 40 %
      ("Restored to 40 %") and the second goes off (paste its `Last
      Action`). Note the time from the last movement to the restore
      (expected about 40 s).
    - Changed meanwhile: walk through again and, before the restore, set
      the first lamp to 55 % in the Hue app. When the motion stops it
      stays at 55 % ("Not restored: changed to 55 % since the raise; saved
      level forgotten"), and the second goes off as before. The next walk
      raises the first from 55 % to 85 %, `Last Action` "Raised from
      55 % to 85 % (saved 55 %)".
    - Set `Occupancy Hold Time (s)` to 300 and click Set: the house setup.
      From the next end of motion the lamps go back about 5 min 10 s after
      the last movement.
    - **Done:** open.

## L. Release 1.2: nine actions and the background tasks (#334)

Written on 2026-11-05 from the contract
(`docs/simplify-actions-design.md`, sections 1.2, 1.3, 1.8, 1.9, 2.3 and 3)
and the research it cites, and checked the same day against the code of
the 1.2 branch (#334): the quoted texts are the ones the code writes, with
`<…>` where a value goes; brought in line with the third wave of the code
(Bridges Found, the bridge's own Attention items, the identity check after
an outage, the Back rows, the Link Device suggestions) the same day. Check
every quoted text against the first 1.2 build and paste what differs. The owner's manual says the same in prose:
chapter 1 ("What the driver does by itself"), 4 (Bridges Found, the pairing
window, a moved bridge), 5 ("The nine actions"), 8.2 (names), 8.3 (re-link
by radio), chapter 12 (Diagnostics) and chapter 13 (where the old actions
went). Reading and cancelling dialogs is always fine; steps that add,
forget or rename say so and undo what they did.

| Action up to 1.1 | From 1.2 |
| --- | --- |
| Pair Bridge | Pair Bridge (a 2-minute window for the link button) |
| Add Light, Add Zone Light, Add Scene, Add All Scenes Of Room, Add Motion Sensor, Add Motion Area | Add From Hue (folders; a room's scene folder picked as a whole adds all its scenes) |
| Import All New Lights, Import All New Motion Sensors | Import All New |
| Re-link Device To Light, Re-link Zone Light, Re-link Scene, Re-link Motion Device | Link Device (by itself for a bulb or sensor back with the same radio) |
| Link Devices | by itself at start and bind; name matches by the first line of Link Device |
| Forget Light, Forget Scene, Forget Motion Device, Forget This Light, Forget This Scene | Forget Device (with Confirm) |
| Adopt Hue Names, Accept Names As They Are, Adopt Hue Name (light, scene) | names sync both ways by themselves; Resolve Names for what waits |
| Set Room Mapping | Set Room Mapping (rows Hue Room, Control4 Room) |
| Map Rooms By Name, Room Audit | by themselves (new Hue rooms mapped by name; a mark on the list rows) |
| Refresh Scenes, Refresh All, Refresh From Bridge (motion) | by themselves; Diagnostics ▸ Read everything from the bridge now |
| Test Connection, Connect Event Stream, Disconnect Event Stream, Log Motion Diagnostics | Diagnostics (and the key re-check by itself) |
| Connection Test, Reload Credentials, Check CA Pinning (dev) | entries of Diagnostics in a development build |
| Forget Pairing | Forget Pairing (with Confirm) |
| Test: Motion, Test: No Motion | Test Motion Programming |

74. **Install in place** (all four files, step 1 or the deploy brief). The
    1.2 drivers change no `<capabilities>`, so expect no "Restart
    Director?"; if Composer asks, note which driver it names and reboot as
    under "Before you start". Within a minute every Hue device shows the new
    `Driver Version`; the bridge `Status` "Paired", `Event Stream`
    "Connected since <HH:MM:SS>", and `Lights`, `Scenes`, `Zone Lights`
    and `Motion Sensors` as before the install (step 2). `Room Mappings`
    keeps every mapping, each line now ending "(before 1.2)"; nothing is
    mapped by itself at the update. Paste `Attention`: names that already
    differed at the update are listed, "<n> names differ between Composer
    and Hue (Resolve Names)" (nothing is renamed by itself). `Last Action`
    may show, once, "Names: <n> names differ between Composer and Hue
    (Resolve Names: "Composer names to Hue" sends the Composer names);
    other renames now sync both ways" (or "Names: every Composer name
    agrees with Hue; renames now sync both ways"), unless a later text
    replaced it; paste it if so.
    - **Done:** open.
75. **The actions, counted.** The bridge's Actions tab, top to bottom:
    Pair Bridge, Import All New, Add From Hue, Link Device, Forget Device,
    Resolve Names, Set Room Mapping, Diagnostics, Forget Pairing: **9**, on a
    release build and on a development build (whose four extra entries are
    in the Diagnostics list, step 84). A Hue Light's Actions tab (a zone
    light's too): **0**, empty. A Hue Scene's: **0**. A Hue Motion Sensor's:
    **1**, Test Motion Programming. Paste each list. Since 1.5 (#280) the
    bridge has **10**: Hue Automations sits between Set Room Mapping and
    Diagnostics (section N).
    - **Done:** open.
76. **Bridges Found** (manual chapter 4). Properties has a `Bridges Found`
    row right below `Bridge IP Address`. Expect the summary "Paired with Hue
    Bridge Pro (BSB003) at <address>"; open its list: a paired driver
    searches only when asked, so it holds "Search again" and, while no
    search has found a bridge, the search of every address, naming the
    networks it would search, the one of `Bridge IP Address` first
    ("Search every address of <a.b.c>.x (about 2 minutes)", or "… of
    <a.b.c>.x and <d.e.f>.x (about 4 minutes)" when the controller is on
    another network; paste it, and leave it: it takes minutes). Pick
    "Search again" and click the row's **Set**: the row reads "Looking for
    Hue bridges on the network..." for a few seconds, then the summary
    again, and `Last Action` says what the search found, for example
    "Bridges Found: 1 Hue bridge found by mDNS" (paste it). Open the list
    again: "(paired) Hue Bridge Pro - <name> - <address> - <last 6 of the
    bridge id>", any other bridge on the network, then "Search again". Pick
    the paired bridge and Set: nothing changes (expected `Last Action`
    "Already paired with this bridge at <address>"). Do not pick another
    bridge: it is refused while paired ("Not changed: … is another bridge;
    to pair it instead, run Forget Pairing first").
    - **Done:** open.
77. **Add From Hue: the folders** (contract §2.3 and §3.4). Open the
    dialog and the `What` list: paste the top level (expected "Lights
    (<n>)", "Zones and rooms (<n>)", "Scenes (<n> in <m> rooms)" and, with
    the MotionAware area, "Motion sensors and areas (<n>)"; a folder with
    nothing to add is left out, and with nothing at all the one line
    "(everything on the bridge is in Control4 already)"). Double-click the
    scenes' folder: one folder per Hue room or zone, "<room>: <k> scenes";
    double-click one: its first line is "Back to Scenes", then "All scenes
    of <room> not in Control4 yet", then its scenes ("<scene>",
    "(time-based)" first, "(dynamic)", "(in <schedule>)", deleted ones last
    with their date). Composer may show its own "Back" link as well: paste
    where it shows (whether Composer draws both has not been seen yet).
    Double-click the text of "Back to Scenes": the scenes' folder returns,
    and its first line, "Back to all folders", returns to the top the same
    way; Composer's "Back" answers only a double-click on the word itself.
    Open the lights' folder: "Back to all folders", then "All <n> new
    lights, each into its mapped room" (when there are new lights); the
    lights follow as "<name> [<Hue room>] #<n>". Open `Room`: "(mapped
    room)" first. Paste each level. Then **Cancel**: a click on OK would
    add devices. Optional, only for scenes you want on the house: pick one
    room's folder itself (one click, not a double-click), set `Room` to
    "(mapped room)" (with a room picked it answers "Not added: all new
    scenes of a room or zone go each into the room its Hue room maps to;
    set Room to (mapped room), or pick one") and OK: "Added <k> scenes of
    <Hue room> to <room>: …".
    - **Done:** open.
78. **Import All New** (one click, no dialog). With nothing new, paste
    `Last Action`: the lights' part (today "Added no lights; skipped <d>
    deleted in Composer (Add From Hue re-creates one): …" or "No new lights
    on the bridge (…)"), then " | Motion: " and the motion part. A bulb or
    sensor the import re-linked by its radio is named in its part,
    "…; re-linked <n> by radio: <names>", with no "Re-linked …" text of
    its own. A new device is a bug.
    - **Done:** open.
79. **Link Device** (manual 8.3, 8.6). Open `Device`: its first line is
    "Every device with a suggested match (<n>)", or "Every bound device the
    bridge does not know yet, by its own id or name" when nothing is
    suggested; then a folder per kind ("Lights (<n>)", "Zone lights (<n>)",
    "Scenes (<n>)", "Motion sensors and areas (<n>)"; a lone kind is listed
    directly), each starting with "Back to all folders", with the gone or
    unbound devices; a device with a suggestion names it once, then the
    Hue thing and the reason: "<name> (device <id>, gone since <MM-DD>) →
    <Hue thing> (suggested: <reason>)", the reason "same radio", "same name
    in the same Hue room" (lights, motion), "same name in the same group"
    (scenes) or "same name" (zone lights, "<zone> (zone light, device
    <id>, gone since <MM-DD>) → <zone> (zone) (suggested: same name)").
    Open `To`: "(its suggested match)" first, then folders by kind (a
    room's folder of scenes starts with "Back to Scenes"). Paste both, then
    Cancel (OK on the first line would link). Open it again, leave both rows empty and click OK: `Last
    Action` "Not linked: pick a device under Device first". Nothing
    changes.
    - **Done:** open.
80. **Confirm** on Forget Device and Forget Pairing (contract §3.3). Add a
    throwaway zone light first (Add From Hue, the zones and rooms folder,
    a zone, "(mapped room)", OK). **Forget Device**: pick it, leave
    `Confirm` at "No", OK: `Last Action` "Not forgotten: choose Yes,
    forget" and the device unchanged. Again with "Yes, forget": "Forgot
    <zone> (zone, device <id>): unbound and left in the project for you to
    delete"; delete the device in Composer. **Forget Pairing** with
    `Confirm` "No" only: "Not forgotten: choose Yes, forget", `Status` still
    "Paired". Never answer "Yes, forget" on Forget Pairing on the house.
    - **Done:** open.
81. **Names both ways** (manual 8.2; names research §8 tests T4 and T5).
    Rename a light device in Composer (F2), for example "Foyer Lamp 1" to
    "Foyer Lamp One": within seconds the Hue app shows the new name and
    `Last Action` reads "Name sent to Hue: Foyer Lamp One (was Foyer Lamp 1
    in Hue)". Rename it back in the Hue app: the device follows in Composer
    within seconds, `Last Action` "Name taken from Hue: Foyer Lamp 1
    (device <id>, was Foyer Lamp One)", and the name does not bounce back.
    Do the same with the scene Shine, and with the MotionAware area's
    device. Then type a name of 33 characters on the light: nothing is sent,
    `Attention` lists "1 name Hue refused: <name> (33 characters, Hue takes
    32) (Resolve Names)"; restore the name in Composer and the item goes. Zone and room lights are not
    synced: rename one in Composer and the Hue room keeps its name.
    - **Done:** open.
82. **Resolve Names** (manual 8.2). Open its `Names` list and paste it:
    "Composer names to Hue (all <n>)" first, "Hue names to Composer (all
    <n>)", then two lines per waiting device ("<name>: send it to Hue (Hue
    has <Hue name>)", "<name>: rename it to <Hue name> from Hue"), or the
    one line "(every name agrees between Composer and Hue)". Cancel, unless the owner decides how the differences found at
    the update are settled (step 74).
    - **Done:** open.
83. **A moved bridge address** (manual chapter 4; contract D5, D12). The
    safe half: type an address in `Bridge IP Address` where no bridge
    answers, for example an unused one of the house's network, and click
    Set. Within a minute `Status` reads "Bridge at <typed> not reachable
    (…); checking again in 30 s". The driver must not overwrite the typed
    address by itself (an address that never answered is the owner's to
    correct): it asks the network once by mDNS (`Bridges Found` reads
    "Looking for Hue bridges on the network..." for a few seconds, and
    `Last Action` is not written), then `Attention` offers the paired
    bridge: "Bridge <last 6 of the bridge id> answers at <address>, not at
    the typed <typed>: pick it in Bridges Found" (paste it). Open `Bridges
    Found`: it lists "(paired) Hue Bridge Pro - …"; pick that line and
    Set: `Last Action` "Bridge IP Address set to <address>, where the
    paired bridge answers", the `Attention` item goes, `Status` "Paired"
    again and the feed back within seconds. The automatic half needs the
    owner's router (optional, not blocking the release; about six
    minutes): change the bridge's DHCP reservation and restart the bridge.
    A minute after the feed drops, `Status` reads "Checking the bridge at
    <old> before anything is sent", then "Bridge at <old> not reachable
    (…); checking again in 30 s", and `Event Stream` "Not connected:
    bridge identity not verified yet". About five minutes after the bridge
    stops answering, `Bridge IP Address` changes by itself, `Last Action`
    reads "The bridge moved from <old> to <new> (found by mDNS): Bridge IP
    Address updated; reserve its address in the router", `Attention` shows
    the same text (for a day), and the lights follow again. Paste both. Put
    the reservation back afterwards (the driver follows the bridge back the
    same way).
    - **Done:** open.
84. **Diagnostics** (manual chapter 12). Open its `What` list and paste it:
    Check the connection now; Read everything from the bridge now;
    Reconnect the event stream; Stop the event stream until the next
    start; Log motion diagnostics (10 minutes); on a development build also
    "(dev) Connection experiment: the bridge", "(dev) Connection
    experiment: the diagnostic server", "(dev) Reload credentials" and
    "(dev) Check CA pinning". Run "Check the connection now": `Last Action`
    "Check the connection now: started (the result shows in Status)", then
    `Status` "Test OK: HTTP 200 via <address> in <n> s, bridge <id>". Run
    "Read everything from the bridge now": `Last Action` "Refreshed from
    the bridge: Lights: … | Scenes: … | Zone lights: … | Motion: …". Run "Reconnect the
    event stream": `Event Stream` "Connected since <a new time>". Do not run
    "Stop the event stream" without "Reconnect" right after it.
    - **Done:** open.
85. **What the driver did by itself** (manual chapter 1). `Room Mappings`:
    paste three lines; each ends in how it was made, " (by name)", " (by
    hand)", " (before 1.2)", or reads "(no mapping, by hand)", "(unmapped)"
    or "(unmapped; Control4 room <x> matches)". `Lights`, `Scenes`, `Zone
    Lights` and `Motion Sensors`: a device that sits in another Control4
    room than its Hue room or zone maps to ends its line in " (in <room>
    instead of <mapped room>)" (paste one, if any). Set the bridge's `Debug
    Mode` to On for a few minutes, open its Lua tab and paste the
    background-task lines that appear, one per run: "housekeeping: <job>
    (<trigger>): OK: <what it did>; <n> requests, <s> s", for example
    "housekeeping: stream_down_read (timer): OK: quick resync; 15
    requests, 2.1 s" ("failed: …" for a failed run, written whatever Debug
    Mode says); set it back to Off.
    - **Done:** open.
86. **Attention wraps** (contract §1.3). When `Attention` is longer than the
    column (step 74's item, for example), it continues on the rows
    `Attention (2)` to `Attention (6)` right below it, wrapped at 72
    characters as `Last Action` is, and the action named at the end of an
    item is readable; the rows that are not needed are hidden. A text
    longer than six rows ends in "… (Lua output)", and the Lua output holds
    it in full, "Hue Bridge: Attention: <text>", whatever `Debug Mode`
    says. Paste the rows.
    - **Done:** open.
87. **Test Motion Programming** (manual 14.6) on the MotionAware area's
    device, with step 57's two variables and programs: with the device
    Closed, click it: State "Open", Motion Test On +1, `Last Action` "Test:
    motion sent; Hue's state returns within 30 s"; click it again within
    30 s: State "Closed", Motion Test Off +1, `Last Action` "Test: no
    motion sent; back to Hue's state, the test is over"; click once more and wait 40 s: State back
    to Hue's (Closed in an empty room) 30 s after the click.
    - **Done:** open.

## M. Tap ramps and tap stops (#421)

Written on 2026-11-08 from the contract (`docs/tap-stop-design.md`,
decisions D1 to D15 and the rule of its section 3), before the build; check
every quoted text against the first build that brings it and paste what
differs. The owner's manual says the same in prose: the Hue Light's own
Documentation tab and the bridge's chapter 11. The Hue Light changes no
`<capabilities>`. A build that also lists click rates on the Hue Scene
changes the scene's (`click_rates` True in its `driver.xml`;
`docs/keypad-design.md`, "Tap ramps and tap stops (#421)"), and then the
install needs the owner's reboot from System Manager before step 89. The
dev-loop measurement of the contract's section 7
(`docs/tap-stop-research-hue.md` §9, L1 to L11 and Z1 to Z7) came first;
it is not a Composer step. Updated on 2026-11-09 from its results (the
contract's section 10): a light's stop sends the device's estimate with a
one-second glide, so the lamp halts and settles within a second and Hue
reports the same level at once; zone and room lights ramp and stop as one
group; and the owner extended tap fades and tap stops to Hue Scene
devices, time-of-day scenes excepted (steps 96 to 98). The owner taps the
switches and watches the lamps; the Windows session reads Composer, sets
`Debug Mode`, makes the drags and pastes the Lua output. Each step takes
under a minute.

Setup: a Hue Light device for one lamp, bound to a switch run as a
2-button keypad (steps 33, 34 and 39); a zone light of two or three lamps
for step 94; the light's Default On Brightness at 100; for steps 96 to 98,
a Hue Scene device of an ordinary scene whose lamps sit at clearly
different levels, and one of a time-of-day scene (the bridge's manual,
9.11), each bound to a switch as in steps 33 and 34. Wait for each ramp
to end, about 3 s, before the next tap unless a step says otherwise. Set
the device's `Debug Mode` to On for steps 89 to 98 (the light's, then the
scene's) and back to Off at the end: its Lua tab then shows each command from the proxy as
`ReceivedFromProxy <binding> <command>` and each notice to it as `-> proxy
<command> <parameters>`.

88. **Install, and the click rates read back** (contract D15 and section 7
    item 3). Install in place, all four files (step 1 or the deploy brief):
    expect no "Restart Director?" unless the build lists click rates on the
    Hue Scene (section intro; then answer Yes and the owner reboots the
    controller from System Manager), and every Hue device on the new
    `Driver Version`. Then, on every Hue Light device (single lights, zone lights
    and room lights), read Click Rate Up and Click Rate Down on the proxy's
    settings page above "Advanced Properties" (step 35) and paste both for
    each device as found. A device whose rates were never edited shows
    `3.000` for both; any other value was stored by an earlier edit (the
    zone light of step 42 ran at 0.75 s). Set each one that differs to
    `3.000` and press Enter: Composer keeps `3.000` once the driver
    answers. If Composer refuses `3.000`, or shows a smaller value after
    Enter, stop there and paste it: issue #430's explicit maximum comes
    first (contract D15). Leave the hold rates (`5.000`) and the Default On
    Brightness as they are. On a Hue Scene device, once Composer lists
    them, Click Rate Up and Click Rate Down read `3.000`; paste them.
    - **Done:** open.
89. **A tap ramps, up and down** (contract D2 and D3; rule rows 1 to 6).
    Light off: tap top once. The lamp brightens smoothly to 100 % in about
    3 s (time it), the top LED lights within about a second, and the Lua
    tab shows one `-> proxy LIGHT_BRIGHTNESS_CHANGING` at the tap, with
    `LIGHT_BRIGHTNESS_TARGET=100` and `RATE` near 3000, then one
    `LIGHT_BRIGHTNESS_CHANGED` with 100 at the end; paste both. Tap bottom:
    it fades to off in about 3 s, and the bottom LED lights at the end. Set
    the light to 50 % with the slider and tap bottom: off in about 1.5 s.
    Set the Default On Brightness to 40 (Enter), the light to 80 %, and tap
    top: it dims to 40 % in about 1.2 s; tap top again: nothing changes (a
    `LIGHT_BRIGHTNESS_CHANGED` with 40, no CHANGING). Put the Default On
    Brightness back to 100. With the light off, tap bottom: nothing.
    - **Done:** open.
90. **A second tap stops** (contract D5; rule row "ramping, a press
    outside the window"). Light off: tap top, and about 1.5 s later tap top
    again: the lamp halts about half bright and settles there within a
    second, with no visible jump, and stays on; the Lua tab shows one
    `LIGHT_BRIGHTNESS_CHANGED` with the estimate (near 50) at the second
    tap and no second CHANGING. Paste the tile's level at once, about 5 s
    later and about 15 s later: with the glide Hue reports the same level
    at once, so it should not move (paste it if it does). A few seconds later tap bottom: it fades to off from there.
    From 100 %: tap bottom, and about 1.5 s later tap **top**: it stops
    near half and does not turn round. Optional, the edge: from 100 %, tap
    bottom and tap again just before the end (about 2.8 s): the lamp stays
    on, at 1 % or more.
    - **Done:** open.
91. **A double tap does nothing** (contract D4 and section 7 item 2;
    `docs/tap-stop-research-c4.md` §9 items 1 and 2). Light off: tap top
    twice quickly, well within half a second: the lamp ramps to 100 % as
    for one tap and does not stop. Paste every `ReceivedFromProxy` line of
    a single tap and of the double tap, in order and with their times: the
    order of `DO_PUSH`, `DO_RELEASE` and `DO_CLICK`, the gap between the
    two pushes, and any command not named here. With the light on, double
    tap bottom: it fades to off and does not stop. Light off: tap top, and
    tap again about 0.8 s later: outside the window, so this one stops the
    ramp. The keypad's own window: put a program on the switch's
    double-tap event for its top button (a variable change will do; the
    Windows session's drags, `docs/composer-remote.md`), double tap with
    growing gaps and note the longest gap that still fires it (expected
    about half a second; the driver's window is 600 ms). Note whether
    `DO_CLICK` comes later on the button with double-tap programming than
    without, and that the lamp ramps on while the program runs. Remove the
    program afterwards.
    - **Done:** open.
92. **A hold during a ramp** (rule row "that press held past
    `HOLD_AFTER_MS`"). Light off: tap top, and about 1 s later press and
    hold bottom: the lamp stops, then dims from there while held, and stays
    where you let go, never off. From 100 %: tap bottom, and about 1 s
    later hold top: it stops, then brightens until you let go. A tap on the
    same button within a second of letting go is ignored, as in step 41.
    Paste the Lua lines from the second press to the release.
    - **Done:** open.
93. **The tile moves and freezes; ramps from elsewhere stop too** (contract
    D6, D10 and D11; section 9 rows 10, 11 and 13). With the light's room
    open in the Control4 app or on a touch screen, tap top from off: the
    tile's slider moves smoothly up to 100 % over about 3 s rather than
    jumping at the end (paste what it does). Tap top from off and again
    about 1.5 s later: the slider stops where the lamp stopped and stays
    there. A ramp from
    programming: with a program that sets the light to 100 % with a 10 s
    ramp, on an event the owner can fire (a spare keypad button's tap, for
    example; the Windows session's drags), fire it with the light off and
    tap top on the light's switch about 3 s later: the lamp and the tile
    stop near 30 %. Fire it again and, during the ramp, pick a colour on
    the tile if it has a colour wheel: the driver keeps the ramp going
    (whether Hue does after a colour change has not been measured; paste
    what the lamp does). Remove the program afterwards.
    - **Done:** open.
94. **A zone light** (contract D14; `docs/tap-stop-research-hue.md` §9, Z1
    and Z2). Bind a switch to a zone light of two or three lamps (step 34).
    Tap top from off: every lamp brightens together to 100 % over about
    3 s. Tap top from off and again about 1.5 s later: every lamp stops
    near half, settling within a second, and the tile with them. Tap
    bottom: they fade to off. The measurement's Z1 and Z2 showed a zone
    fading over its whole time and its stop smooth on every lamp (contract
    section 10); if the lamps jump in about a second instead, or the second
    tap finds them at the end already, paste what they did. A hold still moves the lamps one by one,
    as in step 37. Optional: the same on a room light.
    - **Done:** open.
95. **The Brightness Stop link** (contract D7 and section 7 item 2;
    `docs/tap-stop-research-c4.md` §9 item 3). In Connections, select the
    Hue Light and paste where Composer lists its "Brightness Stop" link
    (the proxy creates it; `docs/keypad-design.md`, "Hardware findings").
    Bind a spare keypad button to it, as in step 34. Tap top on the light's
    switch from off and press the spare button about 1.5 s later: the lamp
    stops where it is, and the Lua tab shows `ReceivedFromProxy <binding>
    SET_BRIGHTNESS_STOP` (paste whatever arrives). Press the spare button
    again with the light still: nothing changes. Unbind the spare button
    afterwards.
    - **Done:** open.
96. **A scene tap fades in and out** (contract §10.1, S-D1, S-D2 and S-D6;
    the house measurement S1 and S4, in the contract's section 10). On the switch bound to the ordinary scene's
    device, with its room or zone off: tap top once. The scene fades in
    over about 3 s (time it), each lamp to its own level of the scene, and
    the top LED lights within about a second; the scene's Lua tab shows
    one `-> proxy LIGHT_BRIGHTNESS_CHANGING` at the tap, with `RATE` near
    3000, then one `LIGHT_BRIGHTNESS_CHANGED` at the end; paste both. Tap
    bottom: the room or zone fades out to off over about 3 s from full, or
    its share from a lower level (paste the tile's level before the tap
    and the time). If a toggle button is bound: a tap fades the scene in
    while it is off and out while it is on. Double tap top from off, well
    within half a second: the scene fades in as for one tap and does not
    stop. With the scene playing as designed, tap top: the lamps stay as
    they are (paste the Lua lines).
    - **Done:** open.
97. **A scene stop keeps the look** (contract §10.1, S-D3 and S-D4;
    measurement S2 to S4). Scene off: tap top, and about 1.5 s later tap
    top again: every lamp halts partway, each at its own level, so the
    lamps that are brighter in the scene stay brighter: the scene's look,
    dimmer, not every lamp at one level. The Lua tab shows one
    `LIGHT_BRIGHTNESS_CHANGED` with the estimate at the second tap and no
    second CHANGING; paste the tile's level at once and about 15 s later
    (Hue's report of the real level comes about 10 s after the fade would
    have ended and may move it). With the scene playing: tap bottom, and
    about 1.5 s later tap **top**: the lamps stop lit, dimmer, and do not
    turn round. Scene off: tap top, and about 1 s later press and hold
    top: the fade stops, then the lamps brighten smoothly from where they
    stopped until you let go, with no jump first. Optional, the Brightness
    Stop link: bind a spare button to the scene's "Brightness Stop" link
    as in step 95, tap top from off and press the spare button about 1.5 s
    later: the fade stops the same way, and the Lua tab shows
    `ReceivedFromProxy <binding> SET_BRIGHTNESS_STOP`; unbind it
    afterwards.
    - **Done:** open.
98. **A time-of-day scene stays instant** (contract §10.1, S-D5). On the
    switch bound to the time-of-day scene's device, with its room or zone
    off: tap top. The schedule starts within about a second with the time
    slot's look, with no 3-second fade; paste the Lua lines. Tap top again
    about 1.5 s later: there is no fade to stop, and the look stays the
    time slot's (paste what the lamps do). Tap bottom: the schedule stops
    and the room or zone turns off at once, with no fade. Double tap top
    from off: the schedule starts once, and the second tap changes
    nothing.
    - **Done:** open.

## N. Hue automation audit (#280)

Written on 2026-11-09 from the contract
(`docs/hue-automation-audit-design.md`, sections 6.2 to 6.5 and the house
checks of section 8), before the build; check every quoted text against
the first build that brings it and paste what differs. The owner's manual
says the same in prose: the bridge's chapter 15 ("Hue automations"). The
feature adds one property and one action to the Hue Bridge and changes no
`<capabilities>`, so the install needs no reboot. The house bridge's only
Hue automation today is its MotionAware area's, set to Do nothing on
2026-10-26 (Discussion #290), so the first run should show no conflict.
The reads of step 101 need a `--dev` build and the dev loop's `Hue Request`
(`docs/dev-loop.md`). Standing approval covers every write here; each one
is put back at once. Each step takes under a minute.

99. **The row after install** (HC1). On the bridge's Properties page the
    **Hue Automations** row reads `1 on bridge, 0 on Control4 lights, 0
    disabled by Control4` (or the house's current count; paste it). Open
    its drop-down: it shows `Does nothing: <area> (MotionAware), Control4
    decides`, and its last line is `Not seen here: other apps' v1 rules,
    Hue Labs, Alexa, Google, Apple Home routines`. **Attention** has no
    automation item. The bridge's Lua output shows no `PUT` to
    `behavior_instance`. Paste the row, the drop-down lines and Attention.
    - **Done:** open.
100. **A full read leaves it unchanged** (HC2). **Diagnostics** ▸
     `Read everything from the bridge now`. The **Hue Automations** row reads
     as in step 99, and **Last Action** names the read. Paste both.
     - **Done:** open.
101. **The area's automation refuses a switch-off** (HC3; dev loop,
     `Hue Request`). Send `PUT /clip/v2/resource/behavior_instance/<the
     area's instance>` with `{"enabled": false}`. Paste the HTTP status and
     the error words (expected: 400). If the bridge accepts it, send
     `{"enabled": true}` at once and note whether motion kept reaching the
     area's Hue Motion device meanwhile.
     - **Done:** open.
102. **A Hue schedule on a Control4 lamp, end to end** (HC4; the owner's
     phone, about a minute). In the Hue app make a Lighting schedule on one
     lamp that has a Hue Light device. Within seconds the **Hue Automations**
     row lists it under `On Control4 lights`, and **Attention** names it in
     its `… on Control4 lights: <name> (Hue Automations)` item (paste the
     item as written).
     Run **Hue Automations** ▸ `Disable in Hue (…)` ▸ the schedule:
     **Last Action** reads `Disabled in Hue: <name>. It stays on the bridge
     and shows as off in the Hue app; Hue Automations ▸ Restore turns it on
     again.`, and the Hue app shows the schedule off. Run **Hue
     Automations** ▸ `Restore (…)` ▸ the schedule: it is on again, and
     **Last Action** says it is now kept. Disable it once more, edit it in
     the Hue app while it is disabled, and paste whether it comes back
     enabled and whether it keeps its id (the row's line, and the Lua
     output). Delete it in the Hue app: the row drops it. Read the Hue app
     steps texts of the contract's section 6.5 (MotionAware, motion sensor,
     Hue switch, Mimic presence) against the app's labels and paste every
     label that differs.
     - **Done:** open.
103. **The record survives an update and a reboot** (HC5). With one Hue
     automation disabled by Control4 (step 102's schedule, made again),
     update the bridge driver in place, then reboot the controller: after
     each, the **Hue Automations** row still lists it as
     `Disabled by Control4 <date>`. Restore it and delete it in the Hue
     app afterwards.
     - **Done:** open.

## O. Turn-on behaviour, colour presets and rate ranges (#429, #427, #430)

Written on 2026-11-09 from the contract (`docs/turn-on-design.md`,
decisions D1 to D27, the rules of its §4 and the checks T0 to T12 of its
§9.2), before the build; check every quoted text against the first build
that brings it and paste what differs. The owner's manual says the same in
prose: the Hue Light's own Documentation tab ("On Mode", "Colours"), the
Hue Scene's ("Keypad settings") and the bridge's chapter 11. This build
changes the capabilities of `hue_light.c4z` and `hue_scene.c4z`: answer
Yes to "Restart Director?" for each, then the owner reboots the controller
from System Manager. Contract D27 installs it first as a `--dev` build, so
that the parsers can be fixed Lua-only through the dev loop and the
release needs no second reboot. The Windows session reads Composer, sets
fields and `Debug Mode` and pastes the Lua output (standing approval: no
need to ask); the owner taps and watches lamps. Each step takes under a
minute.

Setup: one Hue Light device for a single lamp, bound to a switch run as a
2-button keypad (steps 33, 34 and 39); one zone light of two lamps, bound
to a switch for step 108 (step 34); one Hue Scene device, bound to a switch
for step 116. `Debug Mode` On on the light, the zone light and the scene
for steps 106 to 116, and on the Hue Bridge where a step asks for its PUT
lines; Off on all of them at the end. A device's Lua tab then shows each
command from the proxy as `ReceivedFromProxy <binding> <command>` and each
notice to it as `-> proxy <command> <parameters>`; the bridge's shows each
request to Hue as `PUT <resource> <id>: <body>`. The contract's checks
speak of "the HUE_SET line": the light does not log what it sends the
bridge, so the bridge's PUT line is where its `mirek` shows.

104. **Before the build (read only)** (T0; contract §2.3 and D10). On the
    light, the zone light and the scene, read the proxy's settings page
    above "Advanced Properties" (step 35): every field name and value,
    especially Default On Brightness, any On Mode, the colour on mode, the
    On colour, the Dim colour and its checkbox, and any default rate.
    Paste them.
    - **Done:** open.
105. **Install and reboot** (T1; contract §7.1, D20 to D22). Install all
     four files in place (step 1 or the deploy brief); "Restart Director?"
     for the light and the scene drivers: Yes; the owner reboots the
     controller from System Manager. Every Hue device shows the new
     `Driver Version`. The settings page now shows a brightness On Mode
     (Preset, Previous) and a colour on mode with Preset, Previous and
     Fade; the scene shows Click Rate Up and Down at `3.000`. Type `7000`
     into a hold rate: refused or brought back to at most `6000`; type
     `6000`: kept; then set it back to `5.000`. In Programming, the light
     still offers "Ramp to level" with times up to 6000 s. Paste.
     - **Done:** open.
106. **Default On Brightness** (T2; contract D4 and D7). Set it to 60 on
     the light (Enter). Paste the Lua lines (expect
     `UPDATE_BRIGHTNESS_PRESET` and/or `SET_PRESET_LEVEL`). Light off, tap
     top: 60 %; the CHANGING line shows
     `LIGHT_BRIGHTNESS_TARGET_PRESET_ID=1`. Set it back to 100.
     - **Done:** open.
107. **Previous on a lamp** (T3; contract D5, D6 and D25). Set On Mode to
     Previous (paste the `UPDATE_BRIGHTNESS_ON_MODE` line). Slider to
     35 %, tap bottom, tap top: back at 35 %. Off again, tap the Navigator
     tile: 35 %; paste which command arrived (`SET_BRIGHTNESS_TARGET` with
     a preset id, or `DYNAMIC_ON`). Light at 35 %, tap top: it goes to the
     Default On Brightness. Set On Mode back to Preset.
     - **Done:** open.
108. **Previous on a zone** (T4; contract D6). On Mode Previous on the zone
     light. In the Hue app set its lamps to 20 % and 80 %. Turn the zone
     off from its tile, then tap top on its switch: each lamp comes back
     at its own level (owner watching). Set it back to Preset.
     - **Done:** open.
109. **On and Dim colours** (T5; contract D10, D11, D13 and D14). On the
     light: On colour 2700 K, Dim colour 2200 K with its checkbox ticked,
     colour on mode Preset (paste the `UPDATE_COLOR_*` lines). Pick red on
     the Navigator, turn the light off, tap top: it comes on warm white
     (2700 K) at 100 %. Slider to 50: a little warmer. Pick blue: blue;
     slider to 70: stays blue. Off and on again: 2700 K.
     - **Done:** open.
110. **Dim on a fade-out** (T6; contract D12). Light at 100 %, tap bottom:
     it fades warmer as it goes off over about 3 s; the bridge's PUT line
     carries `mirek`. Paste.
     - **Done:** open.
111. **A hold** (T7; contract D15). Light at 100 %, hold bottom to about
     40 % and let go: the colour stays during the hold, then within about
     1.5 s glides warmer.
     - **Done:** open.
112. **Fade** (T8; contract D13 and D14). Colour on mode Fade with On
     4000 K and Dim 2000 K. Slider to 1, 50 and 100: about 2000 K, 3000 K
     and 4000 K (owner watching; paste the bridge's PUT lines). Pick red,
     then slider to 60: back to the fade colour.
     - **Done:** open.
113. **Previous colour** (T9; contract D11). Colour on mode Previous. Pick
     red, off, tap top: red. Then set the light to what the owner chose
     (contract §11): On colour 2700 K, the Dim colour's checkbox unticked,
     colour on mode Preset.
     - **Done:** open.
114. **What the driver learned** (T10; contract D19 and §7.3). After a
     restart of the light's driver with `Debug Mode` On (a Director
     restart, or a reload through the dev loop while the `--dev` build of
     contract D27 is installed), paste the light's `GET_SETUP` debug line
     and the first `UPDATE_COLOR_ON_MODE` line seen in step 109 or 112.
     - **Done:** open.
115. **Default rate** (T11; contract D8). If the page shows a brightness
     default rate, set it to 2 s: the tile's turn-on, and "Turn On" in
     programming, now fade in over 2 s (a program on a spare keypad
     button's tap will do, as in step 93; remove it afterwards). Set the
     rate back.
     - **Done:** open.
116. **The scene** (T12; contract D1 and D21). Its tile turns it on as
     designed (lamps at their scene levels). Set its Click Rate Up to
     `1.000`: a top tap from off fades it in over about 1 s. Set it back to
     `3.000`. Then set `Debug Mode` Off on every device of this section.
     - **Done:** open.

## P. Bridge outage: devices offline (#428)

Written on 2026-11-09 from the contract (`docs/offline-design.md`, its
§8.2), before the build; check every quoted text against the first build
that brings it and paste what differs. The owner's manual says the same in
prose: the bridge's chapter 4 ("When the bridge is offline") and 14.10,
and the section "When the Hue bridge does not answer" of the Hue Light's
and the Hue Scene's own Documentation tabs. Nothing in `driver.xml`
changes, so the install needs no controller reboot. The steps need a
`--dev` build with the dev loop (`docs/dev-loop.md`): its signed command
shortens the 5 minutes to 30 seconds for the run, which a release build
cannot do. The Windows session reads Composer, sets fields and `Debug Mode`
and pastes the Lua output (standing approval: no need to ask); the owner
taps the Navigator and the keypad and watches the lamp. Each step takes
under a minute.

Setup: `Debug Mode` On on the Hue Bridge and on one Hue Light that is
bound to a switch run as a 2-button keypad (steps 33, 34 and 39), for
steps 117 to 122; Off on both at the end.

117. **Short offline time for the test.** `tools/devctl.py run
     "Link_Offline_After" Seconds=30`. The bridge's **Last Action** reads
     `Link Offline After: Hue devices go offline after 30 s of bridge
     trouble, for this run`.
     - **Done:** open.
118. **Make the bridge unreachable.** Note the Hue Bridge's **Bridge IP
     Address**, then set it to an address nothing answers at (for example
     `192.0.2.250`) and click Set. Within a few seconds **Status** reads
     `Bridge at 192.0.2.250 not reachable (…); checking again in 30 s`.
     Paste **Status** and **Event Stream**.
     - **Done:** open.
119. **A command during the grace** (within 30 s of step 118). On a
     Navigator, tap the Hue Light's tile from off to on. The tile does not
     stay on: within about a second it shows the light off again. The
     light's Lua output shows the `HUE_STATE` with reason `undelivered`.
     Paste the tile and the lines.
     - **Done:** open.
120. **Offline after 30 s.** About 30 s after step 118: every Hue Light,
     zone light, room light and Hue Scene tile is disabled on the
     Navigator. Their **Status** reads `Hue Bridge not answering since
     <time>` and **Online** reads `Offline`. The Hue Bridge's **Attention**
     reads `Hue devices offline since <time>: the bridge has not answered
     since <time>; they come back by themselves when it answers` (it may
     also offer the bridge's real address in Bridges Found, because the
     address was typed by hand: leave that item). A Hue Motion Sensor, if
     the project has one, reads **Online** `No` and **Status** `Hue Bridge
     not answering since <time>; motion not current`. The bridge's Lua
     output has `Hue devices offline: the bridge has not answered since
     <time> (not_answering); <n> devices told`. Paste each.
     - **Done:** open.
121. **Keypad while offline.** Tap the top button of the keypad bound to
     the Hue Light: the lamp does nothing, the LED stays as it was, and the
     light's Lua output says the command was dropped. Paste the line.
     - **Done:** open.
122. **Back online.** Set **Bridge IP Address** back to the noted value and
     click Set. Within a few seconds **Status** reads `Paired`, **Event
     Stream** `Connected since …`, every tile is usable again and shows the
     lamps' real state, the Attention item is gone, and the motion device
     reads **Online** `Yes`. The bridge's Lua output has `Hue devices
     online: the bridge answers again after <duration>; <n> devices told`.
     Paste the rows and the time from the Set to usable tiles.
     - **Done:** open.
123. **Release build.** Install the release build as usual (the deploy
     brief; a release install ends the dev loop). The 30 s setting is gone
     (5 minutes again). Nothing else to check. Set `Debug Mode` Off on the
     bridge and the light if it is still On.

## Q. Load groups (#435)

Written on 2026-11-09 from the contract (`docs/load-groups-design.md`,
decisions D1 to D18, assumptions A1 to A10 and the checks H0 to H8 of its
§8.2), before the build; check every quoted text against the first build
that brings it and paste what differs. The owner's manual says the same in
prose: the Hue Light's own Documentation tab ("Load groups") and the
bridge's chapter 11 ("Load groups"). Step 99 (H0) comes before any code
and needs no new build. The build changes the capabilities of
`hue_light.c4z` (`load_group_support`): answer Yes to "Restart Director?",
then the owner reboots the controller from System Manager; the release
that carries it (1.5, with #429 and #427) needs that one reboot in all.
The Windows session reads Composer, adds and deletes the test Load Group,
picks its members, makes the drags, sets `Debug Mode` and pastes the Lua
output (standing approval: no need to ask); the owner watches the lamps
where a step says so. Each step takes under a minute.

Setup: a Hue zone of two lamps, with a Hue Light device for each lamp
and a zone light for the zone (the bridge's Add From Hue; its manual,
chapter 7); one more Hue Light device for a lamp in another Hue room, for
step 127; a switch run as a 2-button keypad for step 128 (step 33). Set
`Debug Mode` On on the two lamps and on the Hue Bridge for steps 126 to
107, and back to Off at the end. A light's Lua tab then shows each command
from the proxy as `ReceivedFromProxy <binding> <command>`, its JOIN, LEAVE
and sync changes, and the first group command of each name in full; the
bridge's shows each `HUE_SET` and `HUE_DIM` with ` group <id>` when a
group command caused it, and one line per group command, for example
`load group 1234: 6 lights in 40 ms: Kitchen (room) as 1 request, 2
lights alone`.

124. **Control4's Load Group, before any code** (H0; contract D17, A1 to
    A4, A7 and A8). Read only, plus one temporary device. In Composer,
    search Items for "Load Group". Add one to a test room, open its
    Properties and Documentation tabs and screenshot them. Open its member
    picker and note which devices it offers: Hue devices should not appear
    yet. Then delete it. Record in #435: the driver's name, its properties
    (sync, level reporting), and what its documentation says about
    members, commands and keypads. If it does not take third-party lights
    on OS 3.4.2, or works much unlike A1 to A3, stop: the coordinator
    opens a `question` issue for the owner before any code (D17).
    - **Done:** open.
125. **Install, reboot, and the picker** (H1; contract D1, D2 and §9).
     Install all four files in place (step 1 or the deploy brief): Composer
     asks "Restart Director?" for the Hue Light; answer Yes, then the owner
     reboots the controller from System Manager, then File » Refresh
     Navigators. Every Hue Light device (single lights, zone lights and
     room lights) shows a new row `Load Groups` right under `Status`,
     reading `None`; paste one. Add a Load Group to a test room: its picker
     offers Hue Light devices (a single light, a zone light, a room light)
     and no Hue Scene device. Paste the list it offers.
     - **Done:** open.
126. **Two lamps join** (H2; contract D6, D7 and D16). Add the two lamps of
     the zone to the Load Group. Each lamp's `Load Groups` row names the
     group, for example `Test Group`. Each lamp's Lua tab shows the
     `JOIN_GROUP` it received and the join: paste those lines, with the
     parameters where they show, since their spelling (underscores or
     spaces) matters. Then turn the group on from its tile and paste the
     bridge's lines for it: each lamp's `HUE_SET … group <id>` with its
     time, and the `load group <id>: …` line. The gap between the two
     lamps' requests sets the batch wait (`BATCH_MS`, 150 ms in the
     contract).
     - **Done:** open.
127. **Together, or one after another** (H3; contract D8 and §2.4). Owner
     watching. From a Navigator, turn the group on, off, and set it to 40 %.
     The two lamps move together, and the bridge's line names the zone
     (or a Hue room of just those two lamps) `as 1 request`. Then take one
     of the two lamps out of the group and put in the lamp from the other
     Hue room, so the group's lamps make up no whole Hue room or zone: on,
     off and 40 % again. The line says
     `2 lights alone`; the owner says whether a stagger between the lamps
     is visible. Put the second lamp of the zone back for the next steps.
     - **Done:** open.
128. **A keypad on the group** (H4; contract D3, D9, D12, D14 and A7). In
     Connections, bind the switch's buttons to the Load Group (paste what
     the Load Group offers to bind to). Tap top, tap bottom, double tap
     top, hold top and let go, hold bottom and let go, and tap during a
     ramp. Paste which group commands reach each lamp (its
     `ReceivedFromProxy … GROUP_…` lines and the parameters of the first
     of each name), and say whether each hold stops where it is let go and
     whether the switch's LED follows the group. Optional (L44): while a
     group ramp runs, tap a lamp's own switch, if it has one: only that
     lamp stops.
     - **Done:** open.
129. **Keep loads in sync** (H5; contract D13 and A4). Turn the Load
     Group's "keep loads in sync" on: both lamps go to one level, and each
     `Load Groups` row reads `<group name> (in sync)`. Change one lamp in
     the Hue app and record whether the other follows. Neither driver
     passes such a change on (D13), so a follow is the Load Group's doing.
     Turn the setting off again; the rows lose `(in sync)`.
     - **Done:** open.
130. **Leave, and delete the group** (H6; contract D6, E3 and A8). Remove
     one lamp from the group: its `Load Groups` row reads `None`. Delete
     the Load Group, and paste the other lamp's row: `None` means it heard
     `LEAVE_GROUP`; the group's name or `device <id> (not found)` means it
     did not (harmless, contract E3). Add a new Load Group with both lamps
     for the next steps.
     - **Done:** open.
131. **After a restart** (H7; contract A6 and E19). Composer has no
     "Restart Director" command (step 13), so this is a controller reboot
     from System Manager, by the owner; the next reboot that happens
     anyway will do. Afterwards both lamps' `Load Groups` rows are
     unchanged; paste whether a `JOIN_GROUP` came again in the lamps' Lua
     tabs. A group command still moves both lamps.
     - **Done:** open.
132. **The zone light and its lamps in one group** (H8; contract D8 a and
     E21). Add the zone light of the same zone to the group, so it holds
     the zone light and both its lamps. Turn the group on, off and to
     40 %: each time the bridge's line says `1 request` and the lamps move
     together.
     - **Done:** open.

## R. The light's own button events, Set All LEDs, Hue-side reports (#432, #433)

Written on 2026-11-10 from the contract (`docs/light-events-design.md`,
decisions D1 to D17 and the checks of its §8.2), before the build; check
every quoted text against the first build that brings it and paste what
differs. The owner's manual says the same in prose: the Hue Light's own
Documentation tab ("Button events and Set All LEDs", "Changes made in
Hue") and the Hue Scene's ("Button events and Set All LEDs"). The build
changes the capabilities of `hue_light.c4z` and `hue_scene.c4z`
(`has_button_events`, `multi_click`), so run these steps on the 1.5 dev
build with its capabilities live, after the owner's reboot of the
controller from System Manager (`docs/turn-on-design.md` D27: one reboot
for all of 1.5). Steps 134 and 135 need the dev loop (`docs/dev-loop.md`):
its signed `Watch Events` command logs each button event the device's
proxy fires, with the controller's clock, which a release build cannot
do. The Windows session reads Composer, sets fields and `Debug Mode` and
pastes the Lua output; the coordinator runs `tools/devctl.py` and pastes
the bridge's `event …` lines (standing approval: no need to ask). The
owner presses keypad buttons and drags sliders in the Hue app where a step
says so. Each step takes under a minute.

Setup: `Debug Mode` On on the devices a step names, Off on all of them at
the end. A device's Lua tab then shows each command from the proxy as
`ReceivedFromProxy <binding> <command>` and each notice to it as
`-> proxy <command> <parameters>`. Step 134 picks
`BUTTON_EVENTS_MODE` (`src/common/device.lua`, `"count"` or `"action"`,
contract D7) before the release is built (contract §8.3).

133. **The events are listed** (#432 D2). In Programming, select a Hue
     Light, a zone light and a Hue Scene device. Each lists Top, Bottom
     and Toggle with Press, Release, Single Tap, Double Tap and Triple Tap
     (paste the list for one device, in Composer's own words). Before the
     reboot they are absent.
     - **Done:** open.
134. **Proxy route, no hands** (D5, D7). `tools/devctl.py run "Watch
     Events" Light=<zone light> Events=5001-5015`. Then, through
     `tools/devctl.py run "Proxy Command" Light=<zone light>
     Command=BUTTON_ACTION`: Top press (`BUTTON_ID=0 ACTION=1`), then
     click (`ACTION=2`). Then the same twice within 0.3 s. Then a press, a
     1.5 s wait, and a release (`ACTION=0`). Paste the `event …` lines.
     Expected in mode `"count"`: the tap gives Top Push and Top Single
     (Single about 0.6 s after the press), and perhaps Top Release. The
     double gives two Pushes and one Top Double, no Single. The hold gives
     Push and Release, no tap event. If Single fires at the click, or
     twice, or with the Double, or if no tap event fires at all, the
     coordinator sets `BUTTON_EVENTS_MODE = "action"` (Lua only), reloads
     through the dev loop and repeats. Record which mode passed in #432.
     - **Done:** open.
135. **Link route, the owner's hands, under a minute** (D4, D6). With
     Watch Events on the device a keypad is bound to (the bedroom switch
     and Golden hours, or a zone light bound to a switch for the test as
     in step 94): tap top once, double tap top, triple tap top, hold top
     about 2 s. Same expectations as step 134 (Triple instead of Double
     for the triple). The light: the first tap ramps; the second and third
     taps of a multi-tap change nothing (tap-stop D4). No
     `ReceivedFromProxy 5001 BUTTON_ACTION` appears after a link press, so
     the proxy sends nothing back (paste the Lua lines). The keypad's own
     double-tap programming, if any, still fires.
     - **Done:** open.
136. **A tap that stops still counts** (D8). Tap top from off, and about
     1.5 s later tap top again: the ramp stops as in 1.4, and the events
     show two separate Single taps.
     - **Done:** open.
137. **Set All LEDs** (#432 D11). Read and paste the device's six LED
     colours first. `tools/devctl.py run "Proxy Command" Light=<device>
     Command=SET_ALL_LED COLOR=ff0000` on the device bound to the keypad,
     with `Debug Mode` On on it. Composer's LED colour rows read
     ff0000 for all six, and the keypad's bound buttons show red lit and
     unlit (owner glance, optional). Then set the six colours back as
     read, in Composer.
     - **Done:** open.
138. **Hue-side reports, once a second** (#433 D12). On a single Hue
     Light: drag its slider in the Hue app slowly for about 5 s, then let
     go. The Lua tab shows at most one `LIGHT_BRIGHTNESS_CHANGED` per
     second during the drag, and the last one equals the Hue app's final
     level within a point, at most about 1 s after letting go. Turn it off
     in the Hue app: the tile and LEDs go off within about a second. Paste
     the timestamps.
     - **Done:** open.
139. **A Control4 ramp after a Hue drag** (#433 D13). Drag in the Hue app,
     and within a second start a timed level from the Navigator (or
     `tools/devctl.py run "Proxy Command" Light=<light>
     Command=SET_BRIGHTNESS_TARGET LIGHT_BRIGHTNESS_TARGET=80 RATE=3000`).
     The tile animates to 80 without jumping back to the Hue level partway.
     - **Done:** open.

## S. Scene tracking and scene rooms (#469)

Written on 2026-11-12 from the contract (`docs/scene-tracking-design.md`,
decisions D1 to D13, the room rule P1 to P6, the surfaces S1 to S8 and its
"Checks on the house"), before the build; check every quoted text against
the first build that brings it and paste what differs (the contract lets
the builder shorten the refusal texts to fit a row). The owner's manual
says the same in prose: the bridge's chapter 6 ("Scenes stay in their
room"), 9.2 to 9.10 and chapter 11 ("Keypad Follows"), and the Hue
Scene's own Documentation tab. Lua and properties only: no
`<capabilities>` change, so no controller reboot [assumed: the new
Keypad Follows row appears after "Add or Update Driver or Agent…", as
Recall As did]. None of these steps blocks the release. The Windows
session reads Composer, runs the bridge's actions, sets properties and
`Debug Mode`, removes the one test connection and deletes the test device
(standing approval: no need to ask); the owner moves sliders in the
Control4 app on the iPhone and plays scenes in the Hue app where a step
says so, and glances at the bedroom switch. Each step takes under a
minute.

Setup: two ordinary (not time-of-day) Hue Scene devices of one Control4
room, called A and B below (paste which: on the house, two of the Master
Bedroom's), the switch run as a 2-button keypad that is bound to a scene
device of that room (the bedroom switch; paste which device), and a scene
of the same Hue room that has no device (paste its name). `Debug Mode` On
on the Hue Bridge and on A and B for steps 142 to 147, Off on all of them
at the end (step 154). Steps 150 to 154 make one test scene device and
remove it again.

Current (2.0, #514, 2026-11-14): steps 140 and 141 are history for 1.6 to
1.8. As announced, 2.0 removes the hidden On State Follows and the
one-time copy of its value into Keypad Follows
(`docs/scene-tracking-design.md` D12). A scene device updated from 1.5 or
earlier straight to 2.0 reads Keypad Follows `Room/zone lights`, the
default: set it to `This scene` by hand where On State Follows read that.
The house's two scene devices carried their value on 2026-11-13 (step
141).

140. **Before the update: the old values** (contract D12). On every Hue
     Scene device, read **On State Follows** and paste `<device>: <value>`
     (`Room/zone lights` or `This scene`). Read only.
     - **Done: 2026-11-13, build 624, passed.** Shine and Golden hours both
       read `Room/zone lights`.
141. **Install, and Keypad Follows carries the value** (contract check 7;
     D12). Install the build in place (step 1, or the deploy brief).
     Composer should not ask "Restart Director?"; paste what it asks if it
     does. On every Hue Scene device: **Driver Version** is the new build,
     **Keypad Follows** sits below **Recall As** with the value step 140
     read for **On State Follows**, and **On State Follows** is no longer
     shown. Paste each device's **Keypad Follows**. If the row is missing,
     select another device and come back once; if it is still missing,
     paste the Properties page and stop here.
     - **Done: 2026-11-13, build 624, passed.** No "Restart Director?";
       all eight devices at Driver Version 624; Keypad Follows reads
       `Room/zone lights` on Shine and Golden hours, and On State Follows
       is gone.
142. **The slider switches scenes** (contract check 1; D1, D4). In the
     Control4 app, on the room's Lighting page, the owner taps A's tile on:
     A reads on at the room's level and B reads 0. Then the owner drags B's
     slider to about 40 %: within about a second the room's lamps take B's
     look at 40 %, B reads about 40 and A reads 0. Then the owner taps A's
     tile: A plays and reads on, and B goes to 0 (a tap arrives as ON or
     TOGGLE, and both play a scene that is not active). Paste both tiles
     after each move, and A's and B's Lua lines.
     - **Done:** open.
143. **A dim moves only its own tile** (contract check 3; T3, T4). With A
     playing, the owner drags A's slider to about 60 % in the Control4
     app: A reads about 60 and B stays at 0. Then the owner dims the room
     to about 30 % in the Hue app: within a second or two A reads about 30
     and B still reads 0. Paste both tiles.
     - **Done:** open.
144. **A scene with no device** (contract check 2; T8, D9). In the Hue
     app the owner plays the room's scene that has no device: within a
     second or two every scene tile of the room reads 0, and the bedroom
     switch's LEDs stay lit (its device's **Keypad Follows** is
     `Room/zone lights`; owner's glance). Paste the tiles and the bridge's
     Lua lines of that moment.
     - **Done:** open.
145. **An overlapping zone's scene** (contract check 4; D7). Play A from
     the Control4 app (it must be a scene of the Master Bedroom room).
     Then in the Hue app the owner plays a scene of the Bedside Lights
     zone, whose lamps belong to that room: within a second or two A's
     tile goes to 0, although the zone is another Hue group. Paste A's
     tile and the bridge's Lua lines of that moment.
     - **Done:** open.
146. **The resync puts the tiles right** (contract check 5; D7). Play A
     from the Control4 app. On the bridge, **Diagnostics** ▸ `Stop the
     event stream until the next start`: **Event Stream** reads
     `Stopped`. In the Hue app the owner plays B (or the scene without a
     device). Then **Diagnostics** ▸ `Reconnect the event stream`. Within
     a few seconds of `Connected since …`, A reads 0, and B reads on if it
     was B. Paste **Event Stream** and the tiles, and the bridge's Lua
     lines from the reconnection.
     - **Done:** open.
147. **Keypad Follows chooses only the keypad** (D9, D12). While another
     scene lights the room (after step 144 or 146), on the device the
     bedroom switch is bound to, set **Keypad Follows** to `This scene`
     and click Set: the switch's LEDs go off at once (owner's glance) and
     the device's tile does not change. Set it back to the value step 141
     read and click Set: the LEDs light again. Paste the row before and
     after, and the device's Lua lines.
     - **Done:** open.
148. **The folders name their room** (S1, S4, P6). Read only. **Add From
     Hue** ▸ **What** ▸ the scenes' folder: paste its lines. Each reads
     `<Hue room> → <Control4 room>: <n> scenes`, sorted by Control4 room,
     with those that have no room last (`… → (unmapped; Set Room Mapping
     first): …`, `… → (no mapping): …`, `… → (Control4 room gone): …`)
     and `(whole home) → (unmapped): …` if the bridge has scenes for the
     whole home. Open the Master Bedroom's folder: its first line reads
     `All <n> scenes of Master Bedroom into Master Bedroom`. Cancel. Then
     **Set Room Mapping** ▸ **Hue Room**: paste the list; `(whole home)`
     is in it when the bridge has such scenes, and unmapped lines carry
     the offers of the manual's chapter 6 where they apply. Cancel.
     - **Done: 2026-11-13, build 624, passed.** The scene folders name
       their Control4 room as described.
149. **Refused in the wrong room** (contract check 6; P2, P1). **Add From
     Hue**: **What** = a scene of the Master Bedroom's folder without a
     device (paste which), **Room** = another room than the Master
     Bedroom (the bridge's own room, say). OK: nothing is created, and
     **Last Action** reads `Not added: <scene> belongs to Hue room Master
     Bedroom, which maps to Control4 room Master Bedroom, not <room>; set
     Room to (mapped room), or change the mapping with Set Room Mapping`.
     If step 148 showed a folder without a room, open it (it has no `All
     …` line), pick one of its scenes with **Room** `(mapped room)`, OK:
     `Not added: Hue room <name> is not mapped to a Control4 room; map it
     with Set Room Mapping (…), then add again`. Nothing changes.
     - **Done: 2026-11-13, build 624, passed.** Both refusals read as
       designed, and nothing was created.
150. **The mapped room picked by hand is accepted** (the contract's room
     table, R = M). **Add From Hue**: the same scene as in step 149,
     **Room** = the Master Bedroom picked as `<Floor> / Master Bedroom`,
     not `(mapped room)`. OK: **Last Action** reads `Added <scene> to
     Master Bedroom (device <id>)`. This is the test device of steps 151
     to 154; paste its id.
     - **Done:** open.
151. **Optional: a drag stays free and marked** (S6). Drag the test
     device to another room in the System Design tree (the bridge's room,
     say), then **Diagnostics** ▸ `Read everything from the bridge now`.
     The bridge's **Scenes** list has its line as `Master Bedroom: <scene>
     → device <id> (in <room> instead of Master Bedroom)`, and the
     device's **Status** still reads `Hue scene <scene> in Master
     Bedroom` with **Online** `Online`. Paste both. If the drag does not
     take, say so and go on with step 153.
     - **Done:** open.
152. **Optional, after step 151: the mapping's result counts it** (S5).
     **Set Room Mapping**: **Hue Room** = the Master Bedroom's line,
     **Control4 Room** = the Master Bedroom. OK: **Last Action** reads
     `Mapped Master Bedroom → Master Bedroom; 1 scene device is in another
     room (its row says where)`. The mapping stays the same; its line
     in **Room Mappings** then reads `(by hand)` where it may have read
     `(by name)` or `(before 1.2)`, which is harmless. Skip the step to
     keep the old mark.
     - **Done:** open.
153. **Link Device refuses a scene of another room** (contract check 6;
     P3, S2). In **Connections**, select the test device and remove its
     **Hue Bridge** connection (the bridge counts it as unbound). **Link
     Device** ▸ **Device**: paste the scene devices' lines; the test
     device's line names the Control4 room it sits in, `Master Bedroom:
     <scene> (device <id> in <room>…)`. Pick it, and under **To** a scene
     of a Hue room that maps to another Control4 room than the one the
     device sits in (the Kitchen's, say). OK: nothing is linked, and
     **Last Action** reads `Not linked: device <id> is in <room>; <scene>
     belongs to Hue room <Hue room>, which maps to <Control4 room>; pick a
     scene of a Hue room mapped to <room>, or change the mapping with Set
     Room Mapping`. Do not link the test device to another scene: the
     link would rename that Hue scene to the device's name.
     - **Done:** open.
154. **Clean up.** **Forget Device**: **Device** = the test device,
     **Confirm** = `Yes, forget`. OK: **Last Action** reads `Forgot
     <scene> (device <id>): unbound and left in the project for you to
     delete; the Hue scene is listed under Add From Hue again`. Delete the
     device in Composer. Set `Debug Mode` Off on the bridge, A and B.
     Paste the bridge's **Scenes** row.
     - **Done:** open.

## T. 2.0 beta stage 1: entertainment areas and syncing (#514)

Written on 2026-11-14 from the stage 1 contract
(`docs/hdmi-sync-stage1-design.md` §4.3, §4.4, §5.1 and §5.2; the design
is `docs/hdmi-sync-design.md` §6), before any stage 1 build was installed;
check every quoted text against the first stage 1 build on the house and
paste what differs. The owner's manual says the same in prose: the
bridge's chapter 16 ("Entertainment areas and syncing") and "While the TV
syncs" on the Hue Light's and the Hue Scene's own Documentation tabs. Lua,
properties and events only: no `<capabilities>` change, so no controller
reboot [assumed: the new rows and events appear after "Add or Update
Driver or Agent…", as Keypad Follows did in step 141]. These steps are
not the research's checks T0 to T9
(`docs/entertainment-areas-research.md` §4.5), which run through the dev
loop or a probe before stage 1 merges; a step that leans on one names it.
None of these steps blocks the beta. The Windows session reads Composer,
sets properties and `Debug Mode`, and adds and removes the optional test
programming and the test device (standing approval: no need to ask); the
owner starts and stops the syncs, uses the Control4 app on the iPhone and
watches the lamps. Each step takes under a minute.

**Which steps need a sync.** Steps 155 to 158 and 165 need none. Steps
159 to 164 need a sync to an entertainment area: the bedroom's Hue Play
HDMI Sync Box 8K syncing a source, or Hue's Sync app on a computer or a
phone syncing to an area. Stage 1 calls every streamer `another app`, the
box included.

Setup: one entertainment area whose lamps have Control4 devices (step 156
lists the areas; paste which): a Hue Light device for one of its lamps, a
zone light whose lamps all belong to the area, a zone light with only some
of its lamps in it (often the whole Hue room), and a Hue Scene device of
the Hue room or zone that holds those lamps (paste which). Where the house
has no such device, skip that part of the step and say so. If no Hue
Light device stands for a lamp of the area, add one before step 159 with
**Add From Hue** (the lamp, **Room** `(mapped room)`) and paste its id;
step 165 removes it. `Debug Mode` On on the Hue Bridge and the devices
used for steps 159 to 164, Off on all of them at the end (step 165).

155. **Install: no reboot, two new rows** (contract §4.4). Install the
     stage 1 build in place (step 1, or the brief). Composer should not
     ask "Restart Director?"; paste what it asks if it does. On every Hue
     device **Driver Version** is the new build. On the Hue Bridge,
     **Entertainment Areas** (read-only) and **After A Sync Ends** are
     shown after **Hue Automations**. Paste both rows. If a row is
     missing, select another device and come back once; if it is still
     missing, paste the Properties page and stop here.
     - **Done:** open.
156. **The Entertainment Areas row reads the areas** (§4.4; check T0). No
     sync running. Read only. The row lists every entertainment area of
     the bridge by name, sorted by name, each with its number of lamps,
     for example `Living Room TV (5 lamps) | Office (3 lamps)`, or reads
     `None` when the bridge has no area. The owner compares the names and
     lamp counts with the areas the Hue app shows. Paste the row, and say
     which area steps 159 to 164 use.
     - **Done:** open.
157. **After A Sync Ends shows its two values** (§4.4, O11). No sync
     needed. The row reads `Put the lights back`, the default. Open its
     list: it holds `Put the lights back` and `As Hue decides`, nothing
     else. Cancel. Paste the row and the list.
     - **Done:** open.
158. **Sync Started and Sync Stopped in Programming** (§4.4, O10). No
     sync needed. In Programming, select the Hue Bridge device: its events
     are **Sync Started** and **Sync Stopped**, in that order (paste the
     list in Composer's own words). Optional, to see them fire in steps
     159 and 163: under Sync Started add one action that is easy to see
     and moves no lamp of the area (a light of another room on, say), and
     under Sync Stopped its opposite; paste what was added. Step 165
     removes it.
     - **Done:** open.
159. **A sync starts** (needs a sync; §4.4, O10; check T1). The owner
     starts a sync to the area of step 156 and says when and with what
     (the sync box, or Hue's Sync app on a computer or phone). Within a
     second or two the bridge's **Last Action** reads `Sync started:
     <area>`, and **Entertainment Areas** shows that area as `<area> (<n>
     lamps, syncing: another app)`. If step 158 added test programming,
     its Sync Started action ran. Paste both rows and the bridge's Lua
     lines of that moment.
     - **Done:** open.
160. **A light whose lamp syncs** (needs a sync; §5.1; check T2).
     With the sync running, on the Hue Light device of a lamp in the area:
     **Status** reads `Syncing with the TV (another app)` and **Online**
     stays `Online`. The owner taps its tile, then drags its slider, in
     the Control4 app: the lamp keeps following the TV, the tile goes back
     at once to what it showed, and the device's **Last Action** reads
     `Not changed: the lamp follows the TV while it syncs (another app)`.
     The bridge's Lua output has no `PUT` for that lamp. Paste the
     device's **Status**, **Online** and **Last Action**, the tile before
     and after, and the Lua lines of the device and the bridge.
     - **Done:** open.
161. **Zone lights while their lamps sync** (needs a sync; §5.1; check
     T4). With the sync running:
     - On the zone light whose lamps all sync: **Status** reads `Syncing
       with the TV (another app)`. The owner taps its tile: the lamps keep
       following the TV, the tile goes back at once, and **Last Action**
       reads `Not changed: the lamps follow the TV while they sync
       (another app)`.
     - On the zone light with only some of its lamps in the area:
       **Status** reads `<k> of <n> lamps syncing with the TV`. Its tile
       shows the lamps that do not sync: on while any of them is on, at
       the average level of those that are on. The owner drags its slider
       to about 30 %: those lamps go to about 30 %, and the syncing lamps
       keep following the TV.

     Paste each zone light's **Status**, **Last Action** and tile.
     - **Done:** open.
162. **A scene whose lamps sync** (needs a sync; §5.2; check T5). With
     the sync running, on the Hue Scene device of the Hue room or zone
     that holds the syncing lamps (Shine or Golden hours, if they are in
     the Master Bedroom): **Status** ends with `; <n> lamps keep syncing
     with the TV`, or `; 1 lamp keeps syncing with the TV` for one.
     Optional: the owner plays the scene from the Control4 app; the lamps
     that do not sync take it, and the syncing lamps keep following the
     TV. Paste **Status**, and what the lamps did if the scene was played.
     - **Done:** open.
163. **The sync stops, and the lamps go back** (needs the sync of step
     159 to stop; §4.3, §4.4, O11; check T7). **After A Sync Ends** reads
     `Put the lights back`. The owner notes how the area's lamps were
     before step 159, then stops the sync at its source and says when.
     Within a second or two the bridge's **Last Action** reads `Sync
     stopped: <area>`, and **Entertainment Areas** reads `<area> (<n>
     lamps)` again. Hue then applies its own setting for the area (paste
     what the Hue app says it is). A few seconds after the last lamp has
     left the sync, every lamp of the area whose state differs from the
     one it had before the sync is set back to it, and **Last Action**
     reads `Lights put back after the sync: <area> (<n> lamps)`; when
     every lamp already matched, no such line follows. Commands sent
     during the sync are not applied now. Lamps outside the area keep
     what steps 161 and 162 gave them. Every device's **Status** returns
     to its usual text. Paste the bridge's Lua lines from the stop to the
     put-back (they keep both texts once **Last Action** has moved on),
     what the lamps did (owner), each device's **Status**, and whether
     the Sync Stopped action of step 158 ran.
     - **Done:** open.
164. **Optional: As Hue decides** (needs a sync; §4.3). Set **After A
     Sync Ends** to `As Hue decides` and click Set. The owner starts a
     sync to the same area, waits a few seconds and stops it: **Last
     Action** reads `Sync started: <area>`, then `Sync stopped: <area>`,
     and no `Lights put back …` line follows; the bridge's Lua output
     reads `entertainment: After A Sync Ends is As Hue decides: the lamps
     of <area> stay as Hue leaves them`, and the lamps stay as Hue's own
     setting leaves them. Set **After A Sync Ends** back to `Put the
     lights back`. Paste the Lua lines.
     - **Done:** open.
165. **Clean up.** No sync needed. Remove the test programming of step
     158, if any. If the setup added a test light device, **Forget
     Device** it (**Confirm** `Yes, forget`) and delete it in Composer.
     **After A Sync Ends** reads `Put the lights back`. Set `Debug Mode`
     Off on the bridge and the devices used. Paste the bridge's
     **Entertainment Areas** and **After A Sync Ends** rows.
     - **Done:** open.

## U. 2.0 beta 5: sync that survives HDMI changes (#586)

Written on 2026-12-03 from the contract
([`syncbox-resync-design.md`](syncbox-resync-design.md) §7, §8, §13 and
§16 items 5 and 6), before the build; check every quoted text against the
first build that brings it and paste what differs (the contract lets the
builder shorten a text to fit a row). The owner's manual says the same in
prose: the Hue Sync Box device's Documentation tab, section 6 ("Sync that
survives HDMI changes"), and the bridge's 16.2 and 16.4. Lua, properties,
events and a variable only: no `<capabilities>` change, so no controller
reboot for them [assumed, the contract's Q10: the new events, variable and
rows appear after "Add or Update Driver or Agent…", as the rows of step 155
did; steps 166 and 168 settle it]. If the controller has not been rebooted
since beta 4 (the buttons' icons), install this build directly: one reboot
covers both. The Windows session reads Composer, sets properties and
`Debug Mode`, runs the actions, and adds and removes the optional test
programming (standing approval: no need to ask); the owner works the Apple
TV and watches the TV, the lamps and the Control4 app. None of these steps
blocks the beta. Each takes under a minute.

Setup: the bedroom's Hue Sync Box device, connected to the Hue Bridge's
**Hue Sync Boxes**, and a Hue Light device for one lamp of the box's
entertainment area (step 156 lists the areas; paste which). Steps 170 to
175 need a sync that **Control4 started**: the bedroom watching the Apple
TV through the box, with a film playing. `Debug Mode` On on the box device
and the Hue Bridge for steps 170 to 175, Off on both at the end (step 177).
**Sync Resume Given Up** is not checked here: it needs 10 minutes without a
signal (the fakes cover it).

166. **Install: the two new rows, no reboot** (Q10; contract §8). Install
     the build in place (step 1, or the deploy brief). Paste what Composer
     asks, if anything. On the box device: **Driver Version** is the new
     build; **When Sync Ends By Itself** is shown and reads `Resume after
     an HDMI change only`; **Sync Interruptions** (read-only) is shown and
     reads `none`, or `Not kept: Control4 has not started this sync` if
     the box syncs in line since before the install (the driver keeps
     nothing across a restart). Paste both rows and where Composer puts
     them. If a row is missing, select another device and come back once;
     if it is still missing, paste the Properties page and stop here: the
     new rows need the reboot after all.
     - **Done:** open.
167. **When Sync Ends By Itself lists three values** (§8). Read only. Open
     its list: `Resume after an HDMI change only`, `Resume unless someone
     stopped it` and `Leave it`, nothing else. Cancel. Paste the list.
     - **Done:** open.
168. **The new events and the variable in Programming** (Q10; contract
     §7.2). Read only. In Programming, select the box device: its events
     end with **Sync Interrupted**, **Sync Resumed** and **Sync Resume
     Given Up**, after **Offline**; its variables end with
     `SYNC_INTERRUPTED`, after `ONLINE`, reading false. Paste both lists
     in Composer's own words. If they are missing after step 166 passed,
     select another device and come back once; if still missing, paste
     what Composer shows: the events need the reboot after all.
     Optional, to see them fire in steps 170 to 174: under each of **Sync
     Stopped**, **Sync Interrupted** and **Sync Resumed** add one action
     that is easy to see and moves no lamp of the area (increment a NUMBER
     variable made for it in Agents » Variables, say); paste what was
     added. Step 177 removes it.
     - **Done:** open.
169. **No Resume Sync Now while nothing was let go** (§8). Read only.
     **Sync Box Settings** ▸ **What**: paste the list. `Resume Sync Now` is
     not in it. Cancel.
     - **Done:** open.
170. **A format change is held and resumed** (§16 item 6; R1, R2). With the
     sync of the setup running, the owner changes the Apple TV's format
     (Settings, Video and Audio, Format: 4K SDR 60 Hz to 4K Dolby Vision)
     or starts a 24 Hz film with Match Frame Rate on, and says when.
     Within a few seconds the box's **Sync** row reads `Paused: HDMI
     changed on HDMI 1, resuming` (its input), **Status** `Sync paused by
     an HDMI change; resuming` or a `Waiting for …` text, and
     `SYNC_INTERRUPTED` true. Within about 20 seconds the sync is back:
     **Sync** reads its usual text, `SYNC_INTERRUPTED` false, **Sync
     Interruptions** counts it (for example `1 in the last 24 h; last
     <HH:MM>, <n> s, resumed`);
     **Sync Interrupted** and **Sync Resumed** fired and **Sync Stopped**
     did not (the test programming); the **Hue Sync** button's icon stayed
     on in the Control4 app; the lamps follow the TV again (owner). Paste
     the rows and the box device's `guard:` lines in its Lua output. If the
     sync was not resumed and **Last Action** reads `Sync ended with no sign
     of an HDMI change; not resumed. …`, the box showed no sign of this
     change: paste it all the same, it is a finding for the probe
     (contract §13.4).
     - **Done:** open.
171. **The lights hold through a pause** (§7.5, §16 item 6; D21). During
     step 170's pause (or a repeat of it), read the Hue Light device of
     the setup: its **Status** stays `Syncing with the TV (<box device's
     name>)` throughout. The bridge's Lua output (and its **Last Action**,
     in turn) shows `Sync stopped: <area>` and `Sync started: <area>` (the
     bridge's own events fire for each resync), and no `Lights put back
     after the sync: …` line comes in between. The owner says whether the lamps went back to their state
     from before the sync at any moment (expected: no). Paste the light's
     **Status** and the bridge's Lua lines of the pause.
     - **Done:** open.
172. **The screensaver** (R3; §16 item 6). With the sync of the setup
     running, the owner pauses the film and starts the Apple TV's
     screensaver (its Screen Saver settings, Start Now), waits 20 seconds,
     then ends it and plays again. Paste which of these happened at the
     screensaver's start and, if the sync was resumed then, at its end:
     (a) held and resumed as in step 170;
     or (b) not resumed, **Sync Stopped** fired about a second after the
     stop, **Last Action** reads `Sync ended with no sign of an HDMI
     change; not resumed. Resume Sync Now in Sync Box Settings starts it
     again (When Sync Ends By Itself)` and **Sync Interrupted** did not
     fire. Never a resume without a sign under the default. Paste the
     rows and the `guard:` lines.
     - **Done:** open.
173. **Resume Sync Now** (§8; R3, D6). If step 172 ended in (b), go on from
     there; otherwise the owner stops the sync with the box's button
     (signal steady, film playing) and the result is (b) of step 172.
     **Sync Box Settings** ▸ **What** now lists `Resume Sync Now`: pick
     it, OK. The sync starts again in the Apple TV's mode, **Sync
     Started** fires, and **Last Action** says so. Open **Sync Box
     Settings** again: `Resume Sync Now` is gone. Cancel. Paste **Last
     Action** and both lists.
     - **Done:** open.
174. **A press during a pause stops it** (§7.1, §16 item 6). Only if step
     170 was held. The owner repeats step 170's format change and, within
     10 seconds, taps the
     **Hue Sync** button in the Control4 app. The sync stops and stays
     stopped: **Sync Stopped** fires, `SYNC_INTERRUPTED` reads false, the
     icon goes off, and **Sync Box Settings** ▸ **What** does not list
     `Resume Sync Now`. Paste the rows and the `guard:` lines. Tap **Hue
     Sync** again to start the sync for the next step.
     - **Done:** open.
175. **Optional: Leave it** (§8). Set **When Sync Ends By Itself** to
     `Leave it` and click Set: **Sync Interruptions** reads `Off (When Sync
     Ends By Itself: Leave it)`. The owner repeats step 170's format
     change: the sync ends, **Sync Stopped** fires at the next read of the
     box (within 5 seconds), **Sync Interrupted** does not, and nothing is
     resumed (the earlier betas' behaviour). Set it back to `Resume after an HDMI change only` and tap
     **Hue Sync** to start the sync again. Paste the rows.
     - **Done:** open.
176. **The counters** (§13.4, §16 item 6). **Diagnostics** ▸ `Show the
     box's raw state in the Lua output`, OK. Besides the box's state, the
     box device's Lua output holds the Resume Guard's state, its last 10
     transitions and its counts of stops by kind (resyncs by link and by
     format, stops with no sign, stops right after a resume). Paste those
     lines, with names and addresses replaced by placeholders; the counts
     should match steps 170 to 175.
     - **Done:** open.
177. **Clean up.** Remove the test programming of step 168, if any, and
     its variables. **When Sync Ends By Itself** reads `Resume after an
     HDMI change only`. Set `Debug Mode` Off on the box device and the
     Hue Bridge. Paste **Sync Interruptions**.
     - **Done:** open.

## V. 2.0 beta 7: the sync box rests awake (#602)

Written on 2026-12-04 from the contract
([`syncbox-awake-design.md`](syncbox-awake-design.md) §3, §4.9, §4.10,
§5.4, §6.4, §8.2, §8.4, §13 and AM18 of §14), before the build; check every
quoted text against the first build that brings it and paste what differs.
Steps 187 and 188 were added on 2026-12-05 for the bridge's put-back (§10.2,
the owner's AQ4 reversed: the lamps fade back to their state from before the
film, R8's Goodnight aside; AM17 and AM29 of §14), and steps 189 and 190 the
same evening for the owner's decision of R7 (AD13, §7 and §7.7: a sync with
no picture is repaired by the input re-seat first and the power save and
wake only if that does not bring the picture; the action and the
programming command **Fix Sync Picture** run it once).
The owner's manual says the same in prose: the Hue Sync Box device's
Documentation tab, section 5 ("The box rests awake", "Control4 runs the
box", "Ready before video", "A sync with no picture") and section 11, and
the bridge's 16.3 and 16.4. Lua, properties removed, an action, two
commands, two events, a conditional and a variable only: no `<capabilities>`
change, so no controller reboot [assumed, AM18: step 178 settles it]. The Windows
session reads Composer, runs the actions and the programming commands
(standing approval: no need to ask); the owner presses the box's button,
uses the Hue Sync app and watches the TV and the lamp. None of these steps
blocks the beta. Each takes under a minute.

Setup: the bedroom's Hue Sync Box device, as for section U. `Debug Mode`
On on the box device for steps 182 to 186 and 189 to 190, Off at the end (step 191). The Hue
Bridge's **After A Sync Ends** reads `Put the lights back` (the default) for
steps 187 and 188.
**Forget Pairing is not run on the house** (it would unpair the box): the
put-back of the box's own settings it starts is covered by the fakes.

178. **Install: the two rows gone, no reboot** (§3.2, §3.3; AM18). Install
     the build in place (step 1, or the deploy brief). Paste what Composer
     asks, if anything (expected: nothing). On the box device: **Driver
     Version** is the new build; **At Room Off** and **When The Source
     Leaves The Box** are gone from Properties; the **Actions** tab lists
     **Pair Sync Box**, **Sync Box Settings**, **Fix Sync Picture**, **Set
     Source Sync Mode**, **Diagnostics** and **Forget Pairing**, in that
     order; **Input Switching** reads
     `Kept off by Control4` (or names what it is still turning off, for a
     minute at most). The box device's Lua output holds no error and no
     `OnDriverRemovedFromProject` line for the update. Paste the
     Properties page.
     - **Done:** open.
179. **The box's own automations turned off** (§4.9, §4.10; AF15). Read
     only. Within a minute of the install, **Last Action** (and its
     continuation rows) read `Turned off <box name>'s own automations so
     Control4 decides: auto-sync on HDMI 1, CEC switching on HDMI 1 (#602)`
     on the house box; if the box was asleep at the install, a line `At
     Room Off: the box now stays awake and only stops syncing (#602)` and a
     `Woke the sync box from power save (…)` line come too. In the Hue Sync
     app (owner): HDMI 1's auto-sync and CEC switching read off. Paste the
     lines.
     - **Done:** open.
180. **Sync Box Settings without the input-switching choices** (§4.9,
     §2.6). Read only. **Sync Box Settings** ▸ **What**: paste the list.
     `Let Control4 choose inputs` and `Restore the box's input switching`
     are gone; the wiring choices remain (on the house, `Set the box to In
     line …` and `Set the box to Behind a receiver …`), and `Resume Sync
     Now` and `Wake the box while the room is off again` appear only when
     they apply. Since 2026-12-05 (AD13) no `Wake the box again on HDMI 1
     now` or `Repair a sync with no picture by itself again` is ever
     listed: the action **Fix Sync Picture** replaces the first, and the
     second is withdrawn. Cancel.
     - **Done:** open.
181. **Programming: the new items, and the old ones still resolve** (§3.4,
     §5.4; AM18). Read only. In Programming, select the box device: its
     commands include **Get Ready** after **Select HDMI Input** and **Fix
     Sync Picture** after **Get Ready**, its description `Fix the sync
     picture of <box name> now: re-seat its input, then a short power save
     and wake if there is still no picture`, and
     **Power Save** is still listed, its description `Kept for old
     programming: does nothing, the box stays awake`; its events end with
     **Sync Ready** and **Sync Not Ready**, after **Sync Resume Given Up**;
     its conditionals include **Sync Ready**; its variables end with
     `SYNC_READY`, after `SYNC_INTERRUPTED`, reading true. List the house
     programming that names **Power Save** (the command), **Wake**,
     **Powered On** or the **Power Save** event, and paste whether each
     still resolves. Paste whether Composer's programming offers a delay
     action (§5.4's dealer gate). If an item is missing, select another
     device and come back once; if still missing, paste what Composer
     shows: it needs the reboot after all.
     - **Done:** open.
182. **Room Off leaves the box awake** (§3.1, AD1). The bedroom watching
     the Apple TV through the box, the owner turns the room off. Within a
     few seconds the box device's **Sync** row reads `Off (passthrough)`,
     not `Power save`, and still does a minute later; the Hue Sync app shows
     the box on and not syncing (owner). Paste **Sync**, **Status** and
     **Last Action**, and what Navigator shows for the box.
     - **Done:** open.
183. **Power Save is refused** (§3.4; AC5). In Programming, run the box
     device's **Power Save** command once (the session's own test, removed
     afterwards). **Last Action** reads `Not done: <box name> stays awake;
     the driver no longer lets it rest in power save (#602)`; **Sync** does
     not change; the box device's Lua output has one warning naming the
     command. Paste them.
     - **Done:** open.
184. **The box's button during a film** (§8.2, AQ3; AM28). The bedroom
     watching the Apple TV through the box, the owner presses the box's
     button once, short, and says when. Within about 3 seconds **Last
     Action** reads `The box was moved to HDMI 2 outside Control4; put it
     back on HDMI 1…`, and the picture and the lamp's sync come back on
     HDMI 1 (owner). The Control4 app's Watch screen never changes. Paste
     **Last Action**, the box's `seat:` lines and how long the picture took
     (owner).
     - **Done:** open.
185. **A setting turned back on** (§4.9; AC65). In the Hue Sync app the
     owner turns HDMI 1's auto-sync back on. Within a minute (the next read
     at rest) **Last Action** reads `Turned <box name>'s auto-sync on HDMI 1
     off again (it was turned on outside Control4)`, and the Hue Sync app
     shows it off again (owner). Paste both.
     - **Done:** open.
186. **Get Ready and Sync Ready** (§5.4, §5.5). Room off, run the box
     device's **Get Ready** command. **Last Action** reads `Getting the sync
     box ready on HDMI 1` (or without the input where the wiring names
     none); `SYNC_READY` reads true, and **Sync Ready** did not fire again
     if it already was. Paste the variable and **Last Action**.
     - **Done:** open.
187. **The lamp after a film: the state from before it, faded** (§10.2 PB1,
     PB3, PB12; AM29). The bedroom watching the Apple TV through the box, the
     lamp syncing. In Navigator, move the lamp's slider (its Hue Light
     device) once. The device's **Last Action** reads `Not changed: the lamp
     follows the TV while it syncs (<box name>)`, the slider springs back,
     and the lamp keeps following the TV (owner). More than 10 seconds
     later the owner turns the room off. About 4 seconds after the sync
     stops (about 1 second until the lamp reads normal, then the 3 second
     wait) the lamp starts to fade, and about 7 seconds after the stop it
     is back at the state it had before the film, not at the slider's level
     (owner); the Hue Bridge's
     **Last Action** reads `Lights put back after the sync: <area> (1 lamp,
     their state from before the sync)`. Paste both **Last Action** rows and
     what the lamp did (owner).
     - **Done:** open.
188. **Goodnight: the lamp fades out** (§10.2 PB11, R8; AM17). Room On and
     the film again, the lamp on before it. Turn the lamp off and the room
     off within a second of each other (a Goodnight button, or both from
     Navigator). The lamp's device reads `Not changed: …` at the off; when
     the sync stops the lamp fades out over about 3 seconds and stays off,
     never lit again (owner); the Hue Bridge's **Last Action** reads `Lights
     put back after the sync: <area> (1 lamp, the command given as the sync
     ended)`. Paste both **Last Action** rows, the seconds from the press to
     the fade (owner), and the bridge's log lines naming the area.
     - **Done:** open.
189. **Fix Sync Picture, the action** (§7.7, AD13; AC138). The bedroom
     watching the Apple TV through the box, the lamp syncing with the
     picture. Run the box device's action **Fix Sync Picture** once. At once
     **Last Action** reads `Fix Sync Picture on HDMI 1: re-seating the
     input, then a short power save and wake if there is still no
     picture`; within about 10 seconds it reads `Fix Sync Picture on HDMI
     1: re-seated the input (via HDMI n); picture there after N s (it was
     there before too)`, and no power save was sent (the box's `seat:` lines
     name no `cure:sleep`). The owner says whether the TV showed anything
     (expected: nothing, as AM10's re-seat) and whether the lamp changed.
     Paste both **Last Action** lines, the `seat:` lines and what the owner
     saw. If a dark sync is on hand (a start after the box woke on another
     input), run it then instead: the lines then read `re-seated the input
     (via HDMI n)` and, if that did not bring the picture, `still no
     picture 10 s later, so put the box in power save for N s and woke it on
     HDMI 1; picture back after N s`, the TV showing the receiver's "no
     signal" screen for those seconds (AM10).
     - **Done:** open.
190. **Fix Sync Picture, the programming command** (§7.7). In Programming,
     run the box device's command **Fix Sync Picture** once (the session's
     own test, removed afterwards; on the house a Navigator custom button
     would call it the same way). **Last Action** reads as in step 189.
     Then run it twice within a second: the second reads `Fix Sync Picture
     not done: the box is being repaired already (re-seating HDMI 1)`.
     Paste the lines.
     - **Done:** open.
191. **Clean up.** Remove the test programming of steps 183 and 190, if any.
     Set `Debug Mode` Off on the box device. Paste **Status** and **Input
     Switching**.
     - **Done:** open.

## W. 2.0 beta 8: full levels once per room session (#603)

Written on 2026-12-05 from the contract
([`syncbox-levels-design.md`](syncbox-levels-design.md) §2.2, §3.2 to §3.5,
§4.2 to §4.4, and LM4, LM5 and LM6 of §7), before the build; check every
quoted text against the first build that brings it and paste what differs.
The owner's manual says the same in prose: the Hue Sync Box device's
Documentation tab, section 7 ("Intensity and brightness"), and sections 9
and 10 for Next Intensity's new order. The time-of-day periods are gone:
each time the room turns on, the box gets brightness 200 % and the
intensity Intense in video, game and music, once, and a change made after
that stays until the room turns off. Ten properties removed and two command
descriptions changed only: no `<capabilities>` change, so no controller
reboot [assumed, LM4: step 192 settles it]. The Windows session reads
Composer and the Lua output (standing approval: no need to ask); the owner
turns the room on and off, presses the Sync Intensity button, uses the Hue
Sync app and says what the box shows there. None of these steps blocks the
beta. Each takes under a minute; do them one at a time.

Setup: the bedroom's Hue Sync Box device, as for sections U and V. `Debug
Mode` On on the box device **before** the install, so that step 192 sees
the lines of the driver's start, and Off at the end (step 200). The Sync
Intensity button on one of the bedroom's menus in Navigator (the manual's
section 9); without it, the box device's **Next Intensity** command, run
from Programming, stands in for it in step 196. The house has no
programming on the box device.

192. **Install: the ten rows gone, no reboot** (§2.2; LM4). Install the
     build in place (step 1, or the deploy brief). Paste what Composer
     asks, if anything (expected: nothing, no "Restart Director?"). On the
     box device: **Driver Version** is the new build; **Periods**, **Day
     Starts**, **Evening Starts**, **Night Starts**, **Day Intensity**,
     **Evening Intensity**, **Night Intensity**, **Day Brightness**,
     **Evening Brightness** and **Night Brightness** are gone from
     Properties, and the rows before and after them keep their order
     (**Follow Room** and **Source Sync Modes**, then **When Sync Ends By
     Itself**). The box device's Lua output holds no error at the driver's
     start, and, if the old periods had stored anything, a line saying
     their stored key (`syncbox_period_holds`) was deleted. No levels go to
     the box at the install: no levels write in the Lua output. Paste the
     Properties page and those lines.
     - **Done:** open.
193. **Programming: the new descriptions** (§2.2, §4.4; LM4). Read only. In
     Programming, select the box device: its commands are the same, in the
     same order; **Start Sync**'s description reads `Start syncing <box
     name>` and **Next Intensity**'s `Step the sync intensity of <box name>
     down to the next one (Intense, High, Moderate, Subtle, Intense)`;
     **Set Intensity** (Subtle, Moderate, High, Intense), **Set
     Brightness**, **Adjust Brightness** and **Apply Sync Settings** are
     there as before, and the events **Intensity Changed** and **Brightness
     Changed**, the conditionals **Intensity** and **Brightness** and the
     variables `INTENSITY` and `BRIGHTNESS` too. If a description still
     reads the old text, select another device and come back once; paste
     what Composer shows.
     - **Done:** open.
194. **Room off: the Hue Sync app's levels** (LM5 (1)). The bedroom off,
     the box not syncing. In the Hue Sync app the owner sets the brightness
     to 50 % and the video mode's intensity to Subtle. Within a minute (the
     next read at rest) the box device's `BRIGHTNESS` reads 50, and
     `INTENSITY` reads `subtle` if the box last synced in video; **Sync**
     reads `Off (passthrough)`. No levels go to the box: no levels write
     in the Lua output. Paste the two variables and **Sync**.
     - **Done:** open.
195. **Room On: full, once** (§3.2, §3.3, §4.3; LM5 (2), LM6). The owner
     turns the bedroom on to the Apple TV through the box and says when.
     Within a few seconds **Sync** reads `Video, intense, brightness 200 %
     on <area>` and **Last Action** `Sync set to full for this session:
     brightness 200 %, intensity Intense (video…)`, naming video and each
     other mode that was not at Intense already; `INTENSITY` reads
     `intense` and `BRIGHTNESS` 200. The Hue Sync app shows 200 % and
     Intense (owner). Paste **Sync**, **Last Action**, the variables, and
     the Lua output's lines from the room's change to the levels write,
     with their times: the seconds from the room turning on to the levels
     write, and whether the sync was started or adopted (LM6).
     - **Done:** open.
196. **One press of Sync Intensity: High** (§4.2, LD5; LM5 (3)). The owner
     presses the Sync Intensity button once in Navigator (or the session
     runs **Next Intensity** once from Programming). **Sync** reads
     `Video, high, brightness 200 % on <area>`, **Last Action** `Intensity
     high`, and the button's icon shows three bars. Paste **Sync**, **Last
     Action** and what the icon shows.
     - **Done:** open.
197. **A change in the Hue Sync app stays** (§3.5, LC10; LM5 (4)). In the
     Hue Sync app the owner sets the brightness to 150 %. Within about 5
     seconds **Sync** reads `Video, high, brightness 150 % on <area>`, and a
     minute later it still does; **Last Action** has no new line about the
     levels, and the Lua output no levels write. Paste **Sync** both times.
     - **Done:** open.
198. **Another source: still 150 % and High** (§3.5, LC5; LM5 (5)). The
     owner picks another of the bedroom's sources that passes the box, one
     that syncs in video (**Source Sync Modes**), then the Apple TV again.
     After each, **Sync** reads `Video, high, brightness 150 % on <area>`,
     and nothing about the levels is written or sent. If the bedroom has no
     other such source, the owner presses the **Hue Sync** button twice
     instead (stop, then start: a stop and a start within the session,
     LC8) and says so. Paste **Sync** after each change.
     - **Done:** open.
199. **Room Off, then Room On: full again** (§3.4, LC17; LM5 (6)). The owner
     turns the bedroom off, waits until **Sync** reads `Off (passthrough)`,
     then turns it on to the Apple TV again. Within a few seconds **Sync**
     reads `Video, intense, brightness 200 % on <area>` and **Last Action**
     `Sync set to full for this session: brightness 200 %, intensity
     Intense (video)` (other modes named only if they were not at Intense).
     Paste **Sync**, **Last Action** and the levels lines of the Lua
     output.
     - **Done:** open.
200. **Clean up.** Run **Diagnostics** ▸ `Show the box's raw state in the
     Lua output` and paste its line on the session's levels (armed or
     spent, Control4's claims, the last write), names and addresses
     replaced by placeholders. Set `Debug Mode` Off on the box device. The
     owner sets the Hue Sync app as wanted for the evening: the change
     stays until the room next turns off. Paste **Status**.
     - **Done:** open.

## X. 2.0 beta 9: the room comes back after the film, and the sources' lifecycle (#613, #609)

Written on 2026-12-06 from the contract
([`syncbox-restore-design.md`](syncbox-restore-design.md) §2.2 to §2.9,
§3.3, §3.5, §5.6 to §5.9 and RM1 to RM18 of §7), before the build; check
every quoted text against the first build that brings it and paste what
differs. The owner's manuals say the same in prose: the Hue Bridge device's
Documentation tab, chapter 17 ("When the room goes off after a sync") and
16.4, and the Hue Sync Box device's sections 4, 5 ("When a source is
deleted, replaced, renamed or restored") and 13 ("A wall sensor for bright
or dim"). With the box device connected to the bridge, the bridge now
remembers the room's lights when the room powers on or a sync is started
from Control4, and brings them back when the room powers off or the sync is
stopped from Control4: the Hue scene that was on, recalled for its whole
room or zone, or, where none was on, the lamps that synced off in daylight
and a warm white when it is dim; a sync that stops by itself changes nothing
until then. The Advanced Lighting return ships switched off (`als.ENABLED`
false) until its probes pass (step 217). New on the bridge: three
properties, a third value of **After A Sync Ends**, two read-only rows, the
event **Lights Put Back** and two variables; on the box device: the
connection **Ambient Light Level (Follower)** and the property **Ambient
Bright From**. No `<capabilities>` change, so no controller reboot
[assumed, RM16: step 202 settles it]. The Windows session reads Composer and
the Lua output and makes the one connection of step 205 (standing approval:
no need to ask); the owner turns the room on and off, presses the Hue Sync
button, covers a sensor and watches the lamps. None of these steps blocks
the beta, and none of the measurements of §7 that run on the VM (RM1, RM2,
RM4 to RM7, RM12) is a step here. Each step takes under a minute; do them
one at a time, and the owner's steps only when he is free (no film on).

Setup: the bedroom's Hue Sync Box device, connected to the Hue Bridge
(**Hue Sync Boxes**), as for sections V and W. `Debug Mode` On on the Hue
Bridge and on the box device **before** the install, so that step 202 sees
the lines of the drivers' start, and Off at the end (step 218). The Hue
Bridge's **After A Sync Ends** reads `Put the lights back` (the default),
except in step 215. "The scene" below is a Hue scene of the bedroom's Hue
room, for example the one its Hue Scene device plays; "the lamp" is the
lamp of the bedroom's entertainment area. The house has no programming on
the box device and none on the bridge's events.

201. **Before the install: the box's HDMI connections** (§3.3 SC20; RM15).
     Read only, from the Windows session, before the build goes on. In
     Composer's **Connections** view, select the bedroom's Hue Sync Box
     device and list every HDMI input (**HDMI 1** to **HDMI 4**, video and
     audio) that has a connection, with what it connects to. Expected for
     the house (a receiver's second output): none, or exactly one. With
     two or more, this beta takes none: the start names no input and the
     input is not put back during a film, and **Status** ends `Attention:
     several HDMI connections`; say so before the install, so the developer
     can decide which connection goes. Paste the list.
     - **Done:** open.
202. **Install: the new rows, no reboot** (§2.8, §2.9, §5.6; RM16). Install
     the build in place (step 1, or the deploy brief). Paste what Composer
     asks, if anything (expected: nothing, no "Restart Director?"). On the
     Hue Bridge: **Driver Version** is the new build; beside **After A Sync
     Ends** the rows **Lights Come Up Over (s)** (`10`), **Lights Fade Away
     Over (s)** (`5`) and **Warm White Level (%)** (`40`), each with a
     tooltip; **After A Sync Ends** still reads `Put the lights back` and its
     list holds `Put the lights back`, `As Hue decides` and `Put each lamp
     back only`; the read-only rows **Last Put-Back** (empty) and **Held
     Room State**. On the box device: **Ambient Bright From** (`50`). The
     two devices' Lua output holds no error at the start. Paste both
     Properties pages and the list's items. **If a row or the list's third
     item is missing:** select another device, come back once and read
     again; if it is still missing, the install needs the controller's
     reboot after all: say so, and the owner reboots the controller from
     System Manager (step 1's note), then File » Refresh Navigators.
     - **Done:** open.
203. **Programming and Connections: the event, the variables, the
     connection** (§2.9, §5.8b; RM16). Read only. In **Programming**, select
     the Hue Bridge: its events are **Sync Started**, **Sync Stopped** and
     **Lights Put Back** (`When <bridge name> has finished putting the
     lights back after a sync`), in that order; among its variables,
     `Lights Put Back Area` and `Lights Put Back Result` (both empty). The
     box device's commands, events and variables are as in section W. In
     **Connections**, the box device lists the input **Ambient Light Level
     (Follower)**, unbound. If one is missing, the same as step 202. Paste
     what Programming and Connections show.
     - **Done:** open.
204. **The bedroom's wall devices with an ambient sensor** (§2.6, DD24;
     RM18). Read only, from the Windows session. In **Connections**, for each
     wall dimmer, keypad dimmer and switch in the bedroom, whether it has an
     output **Ambient Light Level (Source)**, and where each sits in the room
     (the owner says, if the session cannot tell: by the door, beside a
     lamp). Paste the list. Nothing is connected in this step.
     - **Done:** open.
205. **Connect one wall sensor to the box** (§6.5 step 7, DD24; RM18). The
     Windows session connects the **Ambient Light Level (Source)** output of
     the bedroom wall device the owner picks from step 204 (one away from
     the lamps; the keypad dimmer if in doubt) to the box device's
     **Ambient Light Level (Follower)**: in **Connections**, the box
     device's row in the top pane, dragged to the wall device in the lower
     list (`docs/composer-remote.md`). Then the box device's Lua output (its
     `Debug Mode` On) shows the bind with the wall device's id and the
     output's binding number, and the wall device's Sensing reads Source.
     The owner covers the sensor with a hand for 20 seconds, then uncovers
     it: the Lua output shows readings (`LEVEL`) that fall and rise again
     (the first one after the bind reads 0 and is ignored). Paste the bind
     line with its binding number (400 is expected for a keypad dimmer; a
     switch's is RM18's question), the readings with their times, and what
     **Status** reads (expected: no `ambient sensor` part once a reading
     came). The calibration of **Ambient Bright From** (readings at night
     with the lamps off, in the evening with them on, at an overcast and a
     sunny noon, with the TV on) is parked: paste a reading whenever one of
     those moments comes, never wait for one.
     - **Done:** open.
206. **The sensor after an update** (§5.8b; RM18, RC125). At the next
     install of the box driver after step 205 (this beta's, a later one or
     a reinstall of the same file), 30 seconds after the driver's start the
     box device's Lua output shows the connection made again (`ambient
     sensor: the connection to device <id> was made again after the driver
     started (output <n>, …`), and a cover of the sensor brings a reading.
     Paste the line and the reading. If no reading comes, the re-bind did
     not work: paste the warning line instead.
     - **Done:** open.
207. **Source Sync Modes after the update** (§3.4, §3.5, SL11; RM13). Read
     only. On the box device: the whole text of **Source Sync Modes** as it
     stands (the Game Console line of 2026-12-04 included), and the Lua
     output's line from the driver's start `source modes: <n> kept, <n>
     renamed, <n> held, <n> gone; connected: <inputs>`. Then open the action
     **Set Source Sync Mode** and paste every entry of its **Source** list
     (expected: no `Offer:`, `Held:` or `Forget gone sources` entry unless a
     row reads `(device gone)`); close it with Cancel. **Status** ends with
     no `sources:` part unless one waits. Paste all of it.
     - **Done:** open.
208. **The id kinds** (SL1, SC9; RM13). Only while a `--dev` build is
     installed for the probes of step 217, never on the release: the
     developer runs the reads of RM13 through the dev loop's `Run Lua`
     (the kind of id the followed room's variable 1000 and
     `GetBoundProviderDevice` give for the bedroom's sources, and what
     `C4:GetDeviceData(<id>, "manufacturer")` and `"model"` answer for a
     protocol id). The Windows session pastes nothing here unless asked.
     - **Done:** open.
209. **Room On: the room remembered** (§2.3, DD17, DD20; RM8). Owner step.
     The bedroom off, the lamp off, the scene on in the bedroom (from its
     Hue Scene device or the Hue app) and left a minute. The owner turns the
     bedroom on to the Apple TV through the box (as he usually starts a
     film, Watch programming included) and says when. Within a few seconds
     the bridge's **Held Room State** reads `<area>: scene <the scene>, <n>
     lamps` (or `<area>: <n> lamps, no scene`, if the scene was not active
     in Hue any more), and the lamp syncs. Paste **Held Room State**, and
     from the Lua output with their times: the box device's first-signal
     line for the room's change and its `HUE_SYNCBOX_ROOM` line (`room_on`,
     via `follow`), and the bridge's lines for the message and the capture.
     The seconds between the first signal and the bridge's capture, and
     anything the Watch programming did to the lights in them, are RM8's
     answer.
     - **Done:** open.
210. **Room Off: the scene comes back** (§2.2, §2.4, §2.9; RM3). Owner
     step, after the film of step 209 has synced for at least a minute. The
     owner turns the bedroom off and watches the lamp and the room. About 4
     seconds after the sync stops (the wait, then 3 seconds) the scene is
     recalled for the bedroom's Hue room and fades up over about 10 seconds:
     the lamp from the TV's last colours to the scene, and the room's other
     lamps to the scene too, whatever was done to them during the film
     (owner: did the lamp fade from the TV's last frame, or jump, or stay?
     That is RM3). The bridge's **Last Action** reads `Lights put back after
     the sync: <area> (scene <the scene> recalled for <room>, <n> lamps, up
     over 10 s)`, **Last Put-Back** `<area>: scene <the scene> back`,
     **Held Room State** `<area>: nothing held`; the variables
     `Lights Put Back Area` and `Lights Put Back Result` read `<area>` and
     `restored`. Paste the rows, the variables and what the owner saw.
     - **Done:** open.
211. **No scene: off or a warm white** (§2.6, DD22; RM11). Owner step,
     whenever he is free (after dark it shows the warm white, in daylight
     the off; either passes, and nobody waits for the other). The bedroom
     off, no Hue scene active in its room (the lamps set by hand, or all
     off), the room turned on to the Apple TV and synced for a minute, then
     turned off. After dark (by the sun: from 30 minutes before sunset) the
     lamp fades up to a warm white at 40 % over about 10 seconds; in
     daylight it fades out over about 5 seconds and stays off. With the wall
     sensor of step 205 connected, a covered sensor before the film counts
     as dim whatever the sun says. **Last Action** reads `Lights put back
     after the sync: <area> (… 1 lamp warm white 40 %: the room is dim
     (sun))`, or `(… 1 lamp off: the room is bright (sun))`, with `wall
     sensor` in the bracket when the sensor decided. Paste **Last Action**,
     **Last Put-Back**, and whether the warm white faded up from the TV's
     last colours or from dark (owner: RM11). The developer may send the
     lamp one warm-white body from the VM instead, for the owner's eyes
     only.
     - **Done:** open.
212. **A sync that stops by itself: nothing moves** (§2.2 step 2, DD21;
     OQ14). Owner step. The bedroom on and syncing with the scene
     remembered (step 209's start). The owner stops the sync in the Hue Sync
     app (a stop that is not Control4's) after at least 30 seconds. The lamp
     keeps the TV's last colours and nothing comes back; the box device
     does not resume it (`Sync ended with no sign of an HDMI change; not
     resumed. …`); the bridge's **Last Action** reads `Sync stopped: <area>
     (the sync stopped on its own at <hh:mm>: the lamps stay as the TV left
     them)` and **Held Room State** still names the scene. Then the owner
     presses the **Hue Sync** button in Navigator once: the sync starts
     again and **Held Room State** is unchanged (the first remembered room
     stays once a lamp has synced). Paste both **Last Action** rows and
     **Held Room State** twice.
     - **Done:** open.
213. **A Navigator stop with the room on** (§2.2, DD19, OQ19; RM17). Owner
     step, from step 212's sync. The owner presses the **Hue Sync** button
     once to stop the sync and keeps the TV on: about 4 seconds later the
     room comes back to the scene, as in step 210, with the room still on.
     The box device's Lua output (its `Debug Mode` On) has the press's
     `SELECT` line with its parameter names (RM17) and the
     `HUE_SYNCBOX_ROOM` line (`user_disable`, via `navigator`). Then the
     owner turns the room off: nothing more happens (**Held Room State**
     already reads `nothing held`). Paste the two box lines, the bridge's
     **Last Action** and what the owner saw.
     - **Done:** open.
214. **Goodnight wins** (§2.5, DD3; OQ2). Owner step. The room on and
     syncing with the scene remembered. The owner turns the bedroom's Hue
     lights off (the Hue Scene device's off, or a keypad) and the room off
     within a few seconds of each other. The scene does **not** come back:
     the lamp fades out and stays off, and the room's other lamps stay off.
     **Last Action** reads `Lights put back after the sync: <area> (…)`
     naming `scene <the scene> not recalled: a command came as the room went
     off` or `1 lamp off: a command came as the room went off`;
     `Lights Put Back Result` reads `yielded` or `restored` (the lamp's off
     was sent). Paste **Last Action**, **Last Put-Back** and the variables.
     - **Done:** open.
215. **Put each lamp back only** (§2.2, DD10). Set the bridge's **After A
     Sync Ends** to `Put each lamp back only` and click **Set**. Owner step:
     the scene on, the room on and synced for a minute, the room off. The
     lamp alone fades back to its own state from before the film (about 10
     seconds; 5 to off); the room's other lamps are not touched; no scene is
     recalled. **Last Action** reads `Lights put back after the sync: <area>
     (1 lamp, their state from before the sync)`. Set **After A Sync Ends**
     back to `Put the lights back`. Paste that **Last Action** and what the
     owner saw.
     - **Done:** open.
216. **An update in the middle of a film** (§2.3, DD12, RC105). Only if an
     install falls during a film by itself; never started for this step.
     After it, **Held Room State** names the remembered room again once the
     box device has greeted the bridge, and the room's off brings it back
     as in step 210. Paste **Held Room State** after the install and
     **Last Action** after the room's off.
     - **Done:** open.
217. **The Advanced Lighting probes** (§2.7; RM14,
     [`advanced-lighting-agent-research.md`](advanced-lighting-agent-research.md)
     section 9). Only with a `--dev` build installed and the owner free, one
     probe at a time in the order of that section, AP1 to AP8 read-only,
     then AP9 and last AP10 alone (the two writes, each on a throwaway
     scene the Windows session makes and removes). The probes run from the
     dev loop's `Run Lua` or the bridge's Lua command window; their findings
     go to #613 as comments with placeholders, and decide `als.ENABLED` and
     `daylight.USE_AGENT`. A release goes back on afterwards. Paste what
     each probe's chunk prints, names and ids replaced.
     - **Done:** open.
218. **Clean up.** Set `Debug Mode` Off on the Hue Bridge and the box
     device. **After A Sync Ends** reads `Put the lights back`; the wall
     sensor of step 205 stays connected. Paste the bridge's **Held Room
     State** and **Last Put-Back**, and the box device's **Status**.
     - **Done:** open.

## What to paste back

For each step: the property texts as shown, what the Navigator, keypad or
lamp did, the times where asked, and the Lua output of the device a step
names (its Lua tab in Composer). When something differs from the
expectation, the exact wording matters: it tells us which code path ran.
