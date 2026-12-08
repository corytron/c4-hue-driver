# design: history

Sections moved out of [`design.md`](../design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

### Keypad buttons (2026-10-22, `docs/keypad-design.md`)

A Control4 switch run as a 2-button keypad reaches a light through the
light_v2 proxy's Button Link inputs as `BUTTON_ACTION` (button 0/1/2,
action 1 press, 2 click, 0 release after hold), which the proxy forwards to
the protocol driver and expects echoed back **[verified: Light V2 proxy
protocol reference, cloned to `~/c4-tools/reference/`]**. Both device
drivers answer it: the light taps to the On preset or off over the click
rates and ramps on a hold (timed Hue target to the end of the range, a
100 ms estimate tick, the release writes the reached level); the scene
recalls, turns off or toggles.

Superseded (2026-10-23): holds now use Hue's relative dim on lights and
scenes (`dimming_delta` with a ramp, `stop` on release), and both drivers
drive the keypad LEDs; see "Keypad and scene dimmer: verified on hardware"
below.

`SET_PRESET_LEVEL` and the rate commands
persist per device; `supports_default_on` is declared to receive the
preset **[assumed until a switch is bound on hardware]**.

Superseded (2026-10-24): `hide_proxy_properties`, declared by both device
drivers, keeps the preset, rate and LED colour settings out of Composer,
so the defaults apply (same section below). Superseded (2026-10-25, #59):
both now declare it False, so the settings show in Composer after the
controller reboot the capability change needs.

Current (2026-10-25, build 316): one press, click and release machine in
`common/device.lua` (#57, `dev.button_action`) serves both drivers and both
routes, the proxy's `BUTTON_ACTION` (echoed back) and `DO_PUSH`,
`DO_RELEASE` and `DO_CLICK` on the links 200–202. A press still down after
400 ms is a hold: top, or toggle while off, dims up; bottom, or toggle while
on, dims down; down from off does nothing. A hold from off turns the device
on at 1 % and dims up 600 ms later (a time-based scene starts instead, and
the dim follows once its look is on); a click on the same button within
1 s of a hold's release is ignored. The settings a driver declares (the light:
Default On Brightness 1–100 % and the click and hold rates; the scene: the
hold rates; rates 0–86400000 ms) persist per device, are confirmed to the
proxy with a bare-value notification (`PRESET_LEVEL`, `CLICK_RATE_UP`, …)
at late init and after each `SET_*`, and a value out of range is refused; a
persisted one out of range is deleted and the default used
(`report_setting`, `in_range`, `load_settings`). Seen on the house on
2026-10-25 ("Hardware pass of 2026-10-25 night", #59).

Current (2026-11-13, #478): a hold on a scene, zone light or room light
ramps lamp by lamp or in steps since 1.3 (#249,
`docs/group-hold-design.md`); since 1.4 (#421, `docs/tap-stop-design.md`)
a light's tap ramps over the click rate, whose default is 3000 ms each way
(`common/device.lua`, `SETTINGS`), a second tap after the double-tap
window stops the ramp, a scene's tap fades over a fixed 3 s, and
`SET_BRIGHTNESS_STOP` stops the lamp; since 1.5 the light fires its own
button events (#432, `docs/light-events-design.md`).

On hardware (builds 144 and 146): the Top, Bottom and Toggle Button Links
are connections the driver declares (ids 200–202, BUTTON_LINK outputs),
not something the proxy creates; a capability change made Composer ask for
a Director restart and left an existing light on the old version until a
per-device overwrite, while the connection change in 146 reached the
existing device at once with no restart. Details and the open "Not bound
after a Director restart" item in `docs/keypad-design.md`.

Superseded (2026-10-24): Yes to "Restart Director?" does not restart
Director; existing devices keep their old capabilities until the owner
reboots the controller from System Manager (the per-device overwrite did
not update the existing light either). The "Not bound" item was fixed by
the binding re-check of build 150 and tested with a reboot. Both in the
section below.

Composer Pro 3.4.2 offers no "Restart Director" command in any menu or
on the controller's context menu; System Manager (Tools > System Manager,
`Sysman.exe`) requires administrator rights, so input from the unelevated
Windows session is dropped and only the owner can reboot from it. A full
controller reboot took Director about seven and a half minutes to come
back to Idle in Composer.

### Keypad and scene dimmer: verified on hardware (2026-10-22 to 2026-10-24)

Contracts: `docs/keypad-design.md` and `docs/scene-dimmer-design.md`. House
setup: the "Bedside Lights Switch", a Control4 switch run as a 2-button
keypad with Buttons Control Load off, has its top and bottom buttons bound
by hand in Connections to the Top and Bottom Button Links of the Hue Scene
"Shine" (device 1162, Master Bedroom room).

- **Installing capability changes** (light 144: `click_rates`,
  `hold_rates`, `supports_default_on`; 154: `has_leds` on both, the
  scene's `hold_rates`; scene 160: `dimmer`, `set_level`):
  Composer asks "Restart Director?", and Yes does **not** restart Director;
  the existing devices keep their old capabilities (after 144 an existing
  light still reported 141). A controller reboot from System Manager
  (elevated, so the owner's hands only) loads them. A `<connections>`
  change (146: the Button Links) and Lua changes reach existing devices at
  once **[verified 2026-10-22 and 2026-10-24]**.
- **Binding re-check, build 150 (2026-10-22).** A light or scene device that
  sees no bridge binding at late init looks again 5, 15, 30 and 60 s after
  start and greets the bridge once it does. Reboot test 19:12–19:23 (the
  owner's reboot): Composer lost Director at 19:12:58 and was idle again at
  19:20:35, the event stream was back at 19:19:28, and the Right Bedside
  Light read "Right Bedside Light (Hue color lamp)", Online, version 150 at
  all 19 reads from 19:21:03 to 19:22:33, never "Not bound" **[verified]**.
  Whether the re-check ran or the binding was visible at late init cannot be
  told from Composer, so the re-check path itself is **[assumed]**. Still so
  on 2026-10-25 (#41): the dev loop's log starts at late init, and after
  that day's reboot no device logged "still not bound"; the path is
  `schedule_recheck` in `common/device.lua`, pinned by `device_spec`.
- **Light Button Links**: taps on a light through its Button Links
  **[verified 2026-10-22, `docs/status.md`]**. The relative hold on a light
  resource (since 2026-10-23: `HUE_DIM` with the hold rate scaled by the
  distance, the 100 ms estimate sent with the stop as a fallback level) and
  the light's keypad LEDs are **[assumed]**: no Hue Light device has been
  in the project since. Current (2026-10-25): the zone lights (2026-10-24)
  run the Hue Light driver, and the shared keypad machine was driven on a
  zone light through its Lua window on 2026-10-25 ("Hardware pass of
  2026-10-25 night"); a hold on a single light resource is still
  **[assumed]**.
- **Scene hold-to-dim, build 154 (2026-10-23).** On the Bedside Lights
  Switch, taps play Shine and turn its room off, and holding top or bottom
  brightens or dims the room with Shine's colours and per-light differences
  kept, stopping on release: Hue accepts `dimming_delta` up/down with
  `brightness_delta` and `dynamics.duration`, and the bare
  `{"dimming_delta":{"action":"stop"}}`, on a **grouped_light**
  **[verified]**. Corrected 2026-10-25 (#249): Hue accepts those bodies, but
  on a grouped_light it ignores `dynamics.duration` and covers the whole
  delta in about a second, so a hold ran to the end; "stopping on release"
  was an observation, not a measured ramp. A single light honours the
  duration and the stop. 1.3 ramps group holds lamp by lamp or in steps
  (`docs/group-hold-design.md`).
- **Scene dimmer, build 160 (2026-10-24).** Installed with "Add or Update
  Driver or Agent…"; "Restart Director?" did not load the new capabilities,
  the owner's reboot from System Manager did (Director lost 23:55:14, back
  23:57:33). After File » Refresh Navigators the Shine tile in the Control4
  app on the owner's iPhone shows a slider with the room's percentage and
  behaves correctly, and the switch's LEDs follow Shine between 0 % and on
  **[verified]**.
- **The scene device now** (`src/hue_scene/driver.lua`): its level is the
  room or zone's grouped_light `dimming.brightness`, sent by the bridge in
  `HUE_SCENE_GROUP {level}` at every resync, on change and with a hello
  answer, shown in whole percents (100 while unknown, 0 while off) and
  passed to the proxy at most once a second. The slider while on sends
  `HUE_SCENE_LEVEL` (a relative `dimming_delta` by the difference from the
  last known group level, an absolute group brightness while none is
  known); 0 % turns the group off; a level from off recalls the scene with
  `recall.dimming.brightness`; 100 % from off recalls it as designed. **On
  rule**, replacing the keypad contract's `dimmed_on`: on from any
  activation (Control4, keypad, Hue app) until the group turns off, another
  scene of the group becomes active or the device turns it off, whatever
  Hue later says about the scene; persisted as `held_on`.
  Current (2026-11-13, #478): the on rule stays, but since 1.6 (#469,
  `docs/scene-tracking-design.md`) the tile shows the room's level only
  while its own scene is on and reads 0 otherwise; the slider, ON and
  Toggle of a scene that is not playing switch the room to it; and
  **Keypad Follows** (formerly On State Follows, 1.1, `docs/scene-led-design.md`)
  decides only what a bound keypad treats as on.
- **Keypad LEDs** (both device drivers): on every on/off change, at late
  init and when a keypad binds to a link, `MATCH_LED_STATE` on links
  200–202 and `BUTTON_INFO` to the proxy **[verified: Snap One's
  `c4hook_light_v2.lua`; on hardware for Shine, 2026-10-24]**.
- **Proxy settings hidden** (`docs/status.md`, 2026-10-24): both device
  drivers have declared `hide_proxy_properties` True from the start, so
  Composer shows none of the proxy's own settings (no On preset, no click or
  hold rates, no button LED colours) and the commands that would carry them
  cannot come from Composer. The defaults apply: preset 100 %, click
  250 ms, hold 5 s for the full range, blue LEDs (top and toggle lit while
  on, bottom lit while off). On OS 3.4.2 the capability is static (dynamic
  only from OS 4.2.1 **[verified: light_v2 proxy reference, "What's New in
  4.2.1"]**), so showing them is a capability change and needs a reboot.
  Superseded (2026-10-25, #59): both device drivers declare
  `hide_proxy_properties` False (the XML route, since the run-time switch
  exists only from OS 4.2.1), so after the install the settings appear once
  the owner has rebooted the controller from System Manager; the commands
  they send reach the handlers above **[assumed until a setting is changed
  on the house]**. Seen 2026-10-25 after the owner's reboot (dev build 284):
  the settings page appears on light and scene devices, and a changed hold
  rate reaches the driver and its next hold ("Hardware pass of 2026-10-25
  night").
- **Not yet seen on hardware:** the Hue-app side of the on rule and the
  level (a dim, the room off, another scene played in the Hue app), a slider
  move from off at a level, the absolute fallback, `held_on` across a
  restart (`docs/composer-checklist.md`, section I). Seen since (2026-10-25,
  "Hardware pass of 2026-10-25 night"): a level from off (Shine at 1 %,
  #41), the scenes' group level following a change made in Hue, and the
  room turned off from the room light ending Shine's on state (#39). Still
  not seen: another scene played in the Hue app, the absolute fallback,
  `held_on` across a restart.

### Lights: verified on hardware (2026-10-21, through the dev loop)

- Import Lights created 47 devices one at a time, bound and registered
  them with real capabilities; `Lights` ended at "47 lights on bridge, 47
  imported, 47 new". The `AddDevice` callback is `(protocolId,
  parsed-XML info)` with child nodes `protocol`/`proxy`; proxy id =
  protocol id + 1 on this controller.
- Resync after a reconnect: 47 `HUE_STATE` messages in 270 ms.
- Command path end to end: `SET_LEVEL 30` into a light's `light_v2` proxy
  → the light driver's `HUE_SET` at the bridge → one PUT 82 ms later (the
  debounce) → the bridge's own event 110 ms after that → lamp at 30.04 %.
  `RAMP_TO_LEVEL 60 TIME 1000` and `OFF` behaved the same.
  `SET_BRIGHTNESS_TARGET` sent to the proxy with `SendToDevice` did nothing
  while `ON`/`OFF`/`SET_LEVEL`/`RAMP_TO_LEVEL` worked **[verified]**.
- Navigator slider: a move arrives as `SET_BRIGHTNESS_TARGET`
  { `LIGHT_BRIGHTNESS_TARGET` = 20, `RATE` = 0 } **[verified]**. The lamp
  went to 20 %, but the bridge then reported `brightness` 20.16 and a
  `LIGHT_BRIGHTNESS_CHANGED` carrying that decimal left the proxy at
  0 %/off (the UI "returned to 0"); 100 and 0 worked, and whether the
  integer fallback or the decimal event reported first made it look
  intermittent. The proxy-protocol reference types the parameter as a
  double, so this is observed behaviour, not documented. The light driver
  now reports whole percents (never 0 while on); with that, the lamp Hue
  reported at 20.16 read 20 % and slider moves to 25, 60, 100 and off all
  stuck **[verified on hardware, 2026-10-21]**.
- The light's `light_v2` proxy is a bound *consumer* of the protocol
  driver's binding 5001: `GetBoundConsumerDevices(protocolId, 5001)` finds
  it; `GetBoundProviderDevice` returns the protocol driver itself.
- `DEV_RELOAD` with a ~40 KB `files` param reached all 47 lights three
  times; each push produced 47 fresh `HUE_HELLO` greetings, so every light
  applied the bundle and re-ran its startup.
- Director decodes JSON `null` as an empty table (a light's
  `color_temperature.mirek` while in xy mode arrives as `{}`); the model only
  accepts numbers, so this is harmless, but any code that tests `~= nil`
  on decoded JSON must remember it.
- Most of the house's lights were unpowered during these tests; only the
  Desk Lamp was exercised.

### Project APIs: verified on hardware (2026-10-21, `Probe Project` / `Probe Call`)

For the import-ui design (`docs/import-design.md`), probed through the dev
loop on OS 3.4.2:

- `C4:GetProjectHierarchy()` returns one nested table keyed by location id;
  every node has `name` and a **numeric** `type` (2 site, 3 building,
  4 floor, 8 room) and its children as further numeric keys; rooms have
  none. The house: site → building → 4 floors → 16 rooms.
- `C4:GetDevicesByC4iName("roomdevice.c4i")` → `{ [roomId] = roomName }`
  for all 16 rooms: the cheap room list (undocumented, used by Control4's
  own `lib.lua`).
- `C4:GetDevices(filter)`: `DeviceIds` and `C4iNames` are comma-separated
  **strings** (a table raises "DeviceIds should be a string"). Returns
  `{ [id] = { deviceName, driverFileName, roomId, roomName, proxies =
  { [proxyId] = { deviceName, driverFileName = "light_v2.c4i" } } } }`;
  no `proxies` key for a driver without proxies (the bridge). The protocol
  device carries the display name AddDevice gave ("Left Bedside Light" on
  both 1080 and its proxy 1081); a hand-added, never-linked `hue_light` shows
  the driver name "Hue Light" — there is one such device (1034) in the
  project today, the manual install that preceded the first import.
  Superseded (2026-10-22): device 1034 was linked as Vanity 3 that day and
  deleted with every other light device in the full reset ("import-ui:
  verified on hardware").
- `C4:GetBoundConsumerDevices(bridge, 1)` → `{ [protocolId] = "Hue Light" }`:
  the value is the driver's `<name>`, not the Composer name; 47 entries,
  ids 1036–1128 step 2.
- `C4:GetDeviceDisplayName(id)` returns the Composer name for a protocol id
  and for a proxy id alike.
- `C4:UpdateProperty` on an undeclared name and `C4:SendToDevice` to a
  non-existent id both return nil silently; nothing is logged.
- `C4:GetBoundProviderDevice(1034, 1)` on a device with **nothing bound**
  returns the **number 0**, not the nil the API doc promises (2026-10-22).
  Lua takes 0 for true, so until that day both the light and the scene
  driver showed "Bound; waiting for the bridge" on a never-bound device
  and sent their hello to device 0; `bound_bridge()` (in
  `common/device.lua` since 2026-10-24) now treats 0 as nil.
- `C4:Bind(1033, 1, 1034, 1, "HUE_BRIDGE")` (provider bridge, consumer
  light, run from the bridge through `Probe Call`) made the binding at
  once: Director raised `OnBindingChanged(1, HUE_BRIDGE, true, 1034, 1)` on
  the bridge in the same millisecond, the light answered with `HUE_HELLO`
  5 ms later and the call returned the class string. The Windows session
  could not start Composer's Connections drag with synthesized mouse input
  (two attempts, nothing happened), so this is the way to bind a device
  from here when the owner is not at Composer (2026-10-22).
  Superseded (2026-10-22): `Probe Call`, `Hue Request` and the other probes
  exist only in dev builds (`docs/code-analysis-2026-10-22.md`, item 10),
  and the house runs release builds: binding there is the owner's drag in
  Connections, or a dev build installed for the purpose.
  Superseded (2026-10-27, #312): the Windows session's synthesized drag
  binds too, once it starts on the consumer's own row in the upper pane
  of Connections (verified with a keypad's Button Link; from a light's
  `Hue Bridge` input **[assumed]**), so a binding on a release build need
  not wait for the owner (`docs/composer-remote.md`, "Learned 2026-10-27:
  Connections and Programming by synthetic drag (#312)").
- Hue side: 16 rooms (9.9 KB), 7 zones (6.6 KB), 1 bridge_home (1.3 KB),
  125 scenes (351 KB). The single `GET /clip/v2/resource` returns 497
  items, 588 KB, in 1 s. Room `children` are devices, zone `children`
  lights, bridge_home's are rooms plus the room-less devices and it has no
  `metadata`; rooms carry an extra `geometry` block we ignore. Decision:
  the import feature's resync adds `/room`, `/zone` and `/bridge_home` as
  three more serial GETs (18 KB together); the scenes feature decides how
  to handle its 351 KB separately, and nothing fetches everything at once.

### Scenes: verified on hardware (2026-10-21, `Probe Scenes` and `Hue Request`)

- The house bridge holds 125 scenes in 13 groups (zones carry most:
  Basement 27, Downstairs 16, Whole House 14, Bedside Lights 12; rooms
  2–11 each; Study none) and 15 smart scenes ("Golden hours …"); `GET
  /scene` is 351 KB, `/smart_scene` 20 KB. Every scene carries
  `status.active` ("inactive"/"static"/"dynamic_palette"),
  `status.last_recall`, `auto_dynamic` and `speed`.
- Recall `PUT /scene/<rid> {"recall":{"action":"active"}}` → HTTP 200 with
  the scene's ResourceIdentifier; the bridge streamed a `scene` item **9 ms
  later in its own container** (status → "static"), then `light × 6` and
  `grouped_light × 5` in the next second.
- Switching one member light off by hand → `light` item, then one container
  with `grouped_light × 3, scene`: the scene's status is pushed when any
  member changes, as the research assumed from openHAB **[verified]**. Scene
  status mirroring onto a switch device therefore needs no polling.
  Superseded (2026-10-24, build 160): the scene device is a dimmer that
  follows the on rule, not `status.active` alone ("Keypad and scene dimmer"
  above).
- `GET /scene/<rid>` after the recall: `"status":{"active":"static",
  "last_recall":"…Z"}`, `"auto_dynamic":false`, `"speed":0.603`.

### Scenes build: verified on hardware (2026-10-21, dev loop, branch `scenes`)

- The bridge with `bridge/scenes.lua` loaded on the controller; the first
  resync after the stream connected did the lights' six GETs, then
  `GET /scene` (351 KB) and `/smart_scene`: "125 scenes cached, 15 smart
  scenes (not listed in v1)", "125 scenes on the bridge not imported",
  "scene resync done: 0 state messages" — all within 1.4 s of the connect.
  No errors; the lights' resync and state fan-out unchanged.
- **First scene device on hardware** (21:10–21:15): `Add Scene` from
  Composer created "Bedside Lights Nightlight" (protocol 1132, proxy 1133)
  in the Master Bedroom in 900 ms (`OnItemAdded` × 2, AddDevice callback,
  `OnBindingValidate`, `OnBindingChanged`, the device's rid-less hello, then
  `HUE_SCENE_CONFIGURE` + `HUE_SCENE_STATE inactive`). A Navigator tap ON
  sent `HUE_SCENE_RECALL action=active duration=750` → one `PUT
  /scene/<rid> {"recall":{"action":"active","duration":750}}` → the bridge
  answered `STATE static` (reason recall) after 240 ms and the stream's
  `scene` item confirmed it 15 ms later; the two bedside lights' events
  followed within a second. OFF sent `HUE_SCENE_OFF` → one `PUT
  /grouped_light/<zone's grouped_light> {"on":{"on":false}}`, both lights
  reported off 360 ms later and the `scene` item went inactive in the same
  container as the grouped_light updates **[verified]**.
  Superseded (2026-10-24, build 160): the device is a dimmer; ON and OFF
  work as here, and its tile also shows the group's level.
- **Scene lifecycle through Composer (rounds 5–6, 21:28–21:54)**: `Add All
  Scenes Of Room` on Patio created "Ibiza" and "Lily" in the Patio room
  (room scenes carry no prefix; zone scenes carry the zone's name) and
  refused a second run with "No new scenes in Patio (2 on bridge, 2
  imported)"; deleting a scene device in Composer produced "…, 1 deleted"
  and the tombstone entry "Patio: Ibiza (deleted from Composer 2026-10-21)"
  at the end of the `Add Scene` picker, and re-adding worked; `Forget Scene`
  gave "Forgot Ibiza (device 1138): unbound and left in the project for you
  to delete; …" and the device's "Forgotten by the bridge (was Hue scene
  Ibiza). …". A scene created through the API appeared in the picker from
  its `add` event; deleting it on the Hue side marked its device gone within
  60 ms ("Scene deleted in Hue since 2026-10-21 21:35; ON does nothing;
  re-link or Forget", `Attention` "1 scene missing from the bridge: …");
  `Re-link Scene` moved the device to the "Read" scene ("Re-linked device
  1140 (was C4 Test Scene) to Bedside Lights (zone): Read"), `Attention`
  then flagged the name difference and the device's `Adopt Hue Name`
  renamed it to "Bedside Lights Read" **[all verified on hardware]**.
- **`Recall As` works; Composer's Set button was the missing step.** A
  property edited in Composer's grid (combo or text) is only sent to Director
  when the row's **Set** button — which appears beside the value, with
  Cancel, the moment it differs — is clicked; Enter or leaving the field
  keeps the new value in the grid only, and the grid later reverts to
  Director's value. Director's `Properties` table for the device confirmed
  it (`HUE_DUMP`); after Set, the device recalled as
  `{"recall":{"action":"static"}}` **[verified 22:03–22:04]**.
- Two bugs found by reading the device's page from the Windows session: the
  bridge sent the group *label* ("Bedside Lights (zone)") as `group_name`
  while the device appends "(zone)" itself, and the bridge's
  `HUE_SCENE_HELLO` handler passed the params in the rid's place, so a
  registered scene's hello was never answered — after the dev loop's reload
  of the new device it stayed on Status "Nightlight" with an empty `Online`.
  Both fixed the same hour.
- Scene devices themselves need `hue_scene.c4z` installed through Composer
  before `Add Scene` can create one; that and the switch round trip are the
  Composer checklist's section H.
  Superseded (2026-10-24): section H now describes the dimmer; the keypad
  and dimmer steps are section I.

### Stream address rotation: verified on hardware (2026-10-21, branch `stream-rotate`)

With the stream rotating over 7 spellings of the bridge address (PR #6):
a fresh load on spelling 1, the one the previous instance's cancelled
transfer still occupied, waited more than 40 s as before; the next two
reloads picked spellings 2 and 3 and connected **200 ms and 160 ms** after
the attempt, resync included within a second. The rotation index survives
a reload, so reconnects after a driver update or a watchdog restart no
longer queue behind the zombie.

### import-ui: verified on hardware (2026-10-21, dev loop)

- Resync = six serial GETs (`light`, `device`, `zigbee_connectivity`,
  `room`, `zone`, `bridge_home`) in about 350 ms, then "16 rooms, 7 zones,
  1 bridge_home cached" and the per-light room derivation (47 info lines
  the first time, none after).
- The one-time Map Rooms By Name at the first resync of the build mapped
  9 Hue rooms to Control4 rooms of the same name (Dining, Foyer, Kitchen,
  Living Room, Master Bathroom, Master Bedroom, Office, Patio, Study) and
  listed the 7 Hue rooms and 7 zones with no Control4 twin; a second run
  reports "Nothing new to map; 9 already mapped (kept)".
- Startup reconcile against `GetBoundConsumerDevices` and `GetDevices`:
  `Lights` = "47 on bridge, 47 imported, 0 new, 0 missing, 0 unbound,
  0 deleted"; proxy ids that the first import never recorded were filled
  from binding 5001 (1036 → 1037 and so on); every entry carries id_v1, Hue
  room and MAC.
- Room Audit issued one `GetDevices` with all 47 ids and reported "26 of
  26 are not in the room their Hue room maps to" (every light still sits
  in the placeholder room the import used).
- Log lines written before `devloop.start()` runs at the end of late init
  (credentials summary, startup reconcile counts) do not reach the shipped
  log; they are only in Director's own output.
- Composer "Update Driver" to the v69 dev build (16:18): the installed Lua
  started, the dev loop saw the pinned version and reloaded to it within
  3 s, the lights were forwarded, and the new properties appeared with the
  expected texts (`Attention` "None"; `Room Mappings` listing 9 mapped
  rooms, 7 unmapped rooms and 7 unmapped zones; `Last Action` holding the
  full Room Audit text, about 3 KB, displayed without truncation).
  Superseded (2026-10-24, #121 and #68): the owner found that Composer
  shows a value on one line of about 75 characters and clips the rest;
  `Room Mappings` became a drop-down list, and since build 247 `Last
  Action` is word-wrapped at 72 characters onto the rows `Last Action (2)`
  to `(6)`.
- **G23, the bare device (2026-10-22, Windows session + dev loop).** The
  hand-added "Hue Light" (device 1034, room "Room") was bound with
  `C4:Bind` (above); the bridge logged "device 1034 bound but not
  registered; its hello or Link Devices adopts it" and the light's hello
  came with an empty name. `Attention` stayed "None" and `Lights` unchanged:
  a bound, never-linked device is not an "unbound" entry. **Link Devices**
  → "not linked 1: Hue Light (device 1034): no unimported Hue light has
  that name; rename the device in Composer to the Hue light's exact name
  and run Link Devices again". **Forget Light** on Vanity 3 (device 1130)
  → registry entry dropped, `OnBindingChanged(…, false, 1130, 1)` 30 ms
  later, "Forgot Vanity 3 #92 (device 1130): unbound and left in the
  project for you to delete; the Hue light is listed under Add Light
  again", `Attention` "1 new light on the bridge: Vanity 3 [Master
  Bathroom] #92 (Add Light or Import All New Lights)", `Lights` "46
  imported, 1 new". The Windows session renamed 1034 to "Vanity 3" in the
  tree; **Link Devices** → "adopted Vanity 3 (device 1034) by its name",
  the light's state delivered to 1034 80 ms later (reason=hello), `Last
  Action` "Linked 1 device: Vanity 3 (device 1034) to Vanity 3 [Master
  Bathroom] #92 by name | Scenes: All 2 bound scene devices are
  registered", `Attention` back to "None", `Lights` "47 imported". Composer
  showed the programmatic binding in Connections as `Connected To` "Hue
  Bridge->Hue Lights"; the bare device's Properties read `Status` "Bound;
  waiting for the bridge" with every Hue field empty, and after the link
  `Status` "Vanity 3 (Hue color lamp)", `Hue Light ID` "#92 (6adf99eb…)",
  `Hue Room` "Master Bathroom", `Online` "Offline" (the bulb is unpowered).
  The Forget Light picker lists "[42] Vanity 3 #92 (device 1130)"; the
  forgotten device reads "Forgotten by the bridge (was Hue light Vanity 3
  #92). Delete this device in Composer, or bind it again and use Link
  Devices", `Online` "Offline", `Last Action` "Forgotten by the bridge".
  Device 1034 keeps its own room ("Room"): linking never moves a device.
  The old device 1130 is left for the owner to delete.
- **Full reset of the light devices (2026-10-22 12:3x–12:47, production
  build 116).** The owner chose to delete every light device still in the
  placeholder room rather than drag them: 12 by hand (plus device 1130),
  then the Windows session deleted the remaining 35 one at a time (prompt
  "Are you sure you want to delete the item '<name>'?", about 5.5 s per
  device including the row-count check), 131 → 96 tree rows. The bridge
  kept up with every `OnItemRemoved`/`OnBindingChanged`: `Lights` went
  "35 imported, 12 deleted" → "47 on bridge, 0 imported, 0 new, 0 missing,
  0 unbound, 47 deleted", `Attention` stayed "None" (a Composer delete is
  deliberate, so it is not raised), and `Add Light` listed all 47 as "<name>
  [<Hue room>] #<n> (deleted from Composer 2026-10-22)" with no live entry,
  the dialog opening with empty pickers this time. The two scene devices
  and the bridge were untouched; the stream's watchdog reconnect during the
  deletes was harmless. The way back is `Add Light` per light with
  "(mapped room)" for the 23 lights whose Hue room is mapped, and a room
  choice (or `Set Room Mapping` first) for the 24 whose Hue rooms have no
  Control4 twin yet.
  As of 2026-10-24 (`docs/status.md`): no Hue Light device is in the
  project, the Right Bedside Light re-added under build 125 included; all
  47 lights are remembered as deleted.
- Actions driven through the dev loop (`devctl run`): `Set Room Mapping`
  "Mapped Mini Bar (zone) → Kitchen" then "Removed the mapping for Mini Bar
  (zone)"; `Link Devices` "All 47 bound devices are registered";
  `Import All New Lights` "No new lights on the bridge (47 on bridge, 47
  imported)"; `Adopt Hue Names` "No Composer names differ from the Hue
  names"; `Add Light` without a light "Not added: pick a light first" and
  with an imported one "Not added: Vanity 4 #93 is already imported (device
  1122)"; a click during the import's fetch is refused with "Busy:
  importing; try again in a moment". Before the first room GET of a run,
  `Set Room Mapping` says "Not mapped: Hue room … is not on the bridge
  (connect the event stream and try again)" — the groups come with the
  first resync or import.

### Composer Pro 3.4.2 UI: verified through the Windows session (2026-10-21)

Observed by the Claude Code session on the Windows VM (`docs/composer-remote.md`
on branch `composer-remote`) with UI Automation, nothing changed in the
project:

- **CUSTOM_SELECT action parameters render.** An action with params opens
  a modal "Action Parameter List" dialog: one row per parameter (label,
  read-only value, a "…" button) plus OK/Cancel; "…" opens a "Select"
  dialog holding a plain list (SysListView32) of exactly the strings the
  driver's list function returned — arrows (→), parentheses and the "…" in
  "#46 (e0e51794…)" all intact. OK stays disabled until an item is chosen.
  `Add Light` showed "(every light on the bridge is imported)" and the 16
  rooms as "First Floor / Kitchen", "Second / Office", "Attic / Room" …;
  `Set Room Mapping` listed the 23 Hue rooms and zones with their mappings;
  `Forget Light` the 47 devices as "Bar Bottom #80 (device 1036)".
- **The Actions tab lists actions in the reverse of their `driver.xml`
  order** (Forget Pairing at the top, Pair Bridge at the bottom), so every
  action now carries `<sort_order>` (3.3.0+).
- Properties pages read verbatim: the light's `Status` "Left Bedside Light
  (Hue color lamp)", `Hue Light ID` "#46 (e0e51794…)", `Hue Room` "Master
  Bedroom", `Online` "Online"; the bridge's 2.7 KB `Last Action` text in
  full. A `Room Audit` click from Composer reached the driver (log 17:02:36)
  and rewrote the same text. Superseded (2026-10-24, #121 and #68): on
  screen Composer clips a value at about 75 characters ("import-ui:
  verified on hardware" above).
- Composer's controls are UIA `Pane`s with meaningful `Name`/`ClassName`
  but no patterns: reading works through UIA, clicking through `SendInput`
  at the reported rectangles; pickers and the System Design tree are
  `SysListView32` controls read cross-process (`LVM_GETITEMTEXT`).
- **Renaming a device in Composer fires `OnItemNameChanged`** to a driver
  registered for it (probe 3): the `data` is a c4soap XML string,
  `<c4soap async="1" name="OnItemNameChanged" result="0"><param name="iditem"
  type="ulong">1073</param><param name="name" type="string">…</param><param
  name="itemtype" type="ulong">7</param><param name="idroom"
  type="ulong">1019</param></c4soap>` — `iditem` is the **proxy** id
  (Downlight 4 is protocol 1072, proxy 1073), `itemtype` 7, and the room id
  rides along **[verified on hardware 2026-10-21 17:10]**. Three seconds
  later the bridge's `Attention` read "1 Hue name differs from the Composer
  names: Downlight 4Downlight 4x is Downlight 4 in Hue (…)" after its next
  refresh. No `OnBindingChanged` for a rename.
- **Deleting a light device in Composer** (Vanity 3, protocol 1120, proxy
  1121, 17:22:09): the light's `OnDriverRemovedFromProject` ran first and
  its `HUE_GOODBYE` reached the bridge (tombstone written) **before**
  Director's own notices: `OnItemRemoved` for the proxy (`iditem` 1121,
  `idparent` 1120, `itemtype` 7), then `OnBindingChanged(1, HUE_BRIDGE,
  false, 1120, 1)`, then `OnItemRemoved` for the protocol device (`iditem`
  1120, `idparent` 1019 = its room, `itemtype` 6) — about a second after
  the goodbye. `Lights` read "47 on bridge, 46 imported, 0 new, 0 missing,
  0 unbound, 1 deleted" **[verified on hardware]**.
- **`Add Light` re-creating it** (17:23:05): `OnItemAdded` for the protocol
  (1130, parent = the room 756, `itemtype` 6) and the proxy (1131, parent
  1130, `itemtype` 7) arrive before the `AddDevice` callback; then
  `OnBindingValidate(1, HUE_BRIDGE)`, `OnBindingChanged(…, true, 1130, 1)`,
  the new light's rid-less `HUE_HELLO`, and the registry entry re-created
  with the tombstone cleared, all within 400 ms. The Composer dialog left
  `Room` empty rather than pre-selecting "(mapped room)"; an empty value
  means the mapping and was accepted. So `itemtype` 6 = protocol device,
  7 = proxy; `OnItemAdded`/`OnItemRemoved` carry the room id.
- **Property edits commit only through the row's Set button** (see the
  scenes section): automation must click it; a human usually does without
  noticing. `Set-ComposerProperty` did the whole sequence on 2026-10-22
  (combo arrow, focus check, stepping the list, Enter, the row's Set,
  3 s, re-read) for `Debug Mode` On → Off and `Recall As` Static → "As set
  in Hue" on a scene device, about 6 s each, Director confirming both.
- **Connections cannot be made with synthesized mouse input.** The
  Connections view reads fine through UIA (upper pane "Control & Audio
  Video Connections" with the device's `Hue Bridge` input row, lower pane
  "HUE_BRIDGE Output Devices" listing the bridge with its 47 existing
  connections), but two drag attempts from the bridge row onto the input
  row (stepped `SetCursorPos` with button down/up, and `mouse_event` with a
  held jiggle) started no OLE drag. Binding a device without the owner's
  hands is done from the bridge with `C4:Bind` through `Probe Call`
  (Project APIs section).
  Superseded (2026-10-22): release builds have no `Probe Call`; the keypad
  bindings on the house were made by hand in Connections.
  Superseded (2026-10-27, #312): a synthesized drag does bind when it
  starts on the selected device's own row in the upper pane and drops on
  the matching row of the lower list (verified with a keypad's Button
  Link); a drag from the lower list, where both attempts above started,
  never begins. Method and the day's other Connections and Programming
  findings: `docs/composer-remote.md`, "Learned 2026-10-27: Connections
  and Programming by synthetic drag (#312)".
- **The "Action Parameter List" dialog remembers the last values per
  action** (seen 2026-10-21 21:30: a later `Add Scene` opened pre-filled
  with the previous Scene and Room). An empty `Room` therefore cannot be
  relied on after the first use; "(mapped room)" (value "") must be picked
  explicitly when the mapping is wanted, and every picker re-chosen.
- **Installing a new build**: Driver ▸ "Add or Update Driver or Agent…"
  accepts several `.c4z` files at once ("Select Driver or Agent…" dialog)
  and answers "Update Succeeded … successfully added: hue_scene.c4z" then
  "… successfully updated: hue_bridge.c4z, hue_light.c4z, hue_scene.c4z";
  it **also pushes the new version to every existing device** — the bridge
  and the 47 lights read `Driver Version` 84 straight away, the bridge
  restarted and its stream reconnected within seconds. A right-click
  "Update Driver" afterwards opens "Select c4i file to add…", warns
  "Versions are equal. Do you want to overwrite…?" and, on Yes, reports
  "successfully updated" without saying which devices it touched — so the
  menu route is the one to use, and "Update Driver" is only for forcing a
  same-version reload **[verified 2026-10-21]**. `sort_order` put the 23
  bridge actions in exactly the intended order.
  Superseded in part (2026-10-24): true for Lua and connection changes; a
  capability change also needs a controller reboot ("Keypad and scene
  dimmer" above).
- **Production build 116 over dev build 84 (2026-10-22 12:30, Windows
  session)**: the three release `.c4z` (no `common/devloop.lua`, no
  `--allowexecute`) fetched from this VM over HTTP, hashes checked, installed
  in one "Add or Update Driver or Agent…" pass; the dialog read "Update
  Succeeded: Drivers or agents were successfully updated: hue_bridge.c4z,
  hue_light.c4z, hue_scene.c4z". The bridge stopped polling the dev server
  within 20 s, its stream was back 8 s after the install, and 55 s later
  every sampled device (bridge, two lights, one scene) read `Driver Version`
  116 with its state intact: Paired, 47 of 47 lights, 2 scenes, Attention
  None, the pairing and registry untouched. The `Debug Mode` set to Off
  through the dev loop a few minutes earlier survived. Composer still shows
  the bridge's **Lua tab** for the release build (whether it executes is
  untested); the dev-only `Dev Server` and `Diagnostic Server` rows remain
  with their last values, ignored by the release code.
  Correction (2026-10-24): `Dev Server` is ignored, but release builds keep
  the `Connection Test` action, whose "Diagnostic Server" target reads that
  property (`Connection_Test`, since 2026-10-24 in `src/hue_bridge/bridge/devtools.lua`, dev builds only).
  Current (2026-10-25, build 316): `Connection Test`, `Reload Credentials`,
  `Check CA Pinning` and the `Diagnostic Server` and `Dev Server` rows sit in
  the DEV-ONLY blocks of `src/hue_bridge/driver.xml`, which `tools/build.sh`
  strips from release builds; a release build has none of them.
- **Build 125: Documentation tab and icons (2026-10-22 13:27, Windows
  session)**: installed the same way over 116; every device read 125 a
  minute later with state intact. The tab strip became "Properties |
  Actions | Documentation | Lua" on all three drivers (so the Lua tab's
  x offset moved from 144 to 239 px; Documentation is at 173). The
  Documentation tab is a WebBrowser control with back/forward and a "View
  External Documentation" button; a plain static HTML file named by
  `<documentation file="www/documentation.html"/>` renders in it with its
  `img/` pictures and raised no prompt. The bridge's `<small>`/`<large
  image_source="c4z">` icons showed in the tree and the List View at once;
  the light and scene devices created under build 116 kept the light_v2
  proxy's standard bulb icon although their `<proxy>` carries the documented
  c4z attributes, and the Items pane's search results show the generic
  placeholder for all three drivers. The "(mapped room)" entry with value
  "mapped" enables the Select dialog's OK button. A light added under 125
  (Right Bedside Light, device 1144) **does** show the dial-remote icon in
  the tree next to the 116-made device's bulb: **a proxy device's small
  icon is stamped at creation** from the driver's `<proxy small_image>`,
  so existing devices keep theirs until re-created. The room List View's
  32 px tile stayed the light_v2 standard bulb for both, so the `<proxy
  large_image>` did not take there (cause unknown; not pursued). The Items
  pane shows the generic placeholder for Control4's own Hue drivers too.
  Superseded (2026-10-22, build 135, next entry): what is stamped at
  creation is whether the build declared a custom icon; such a device
  follows later icon changes.
- **Build 135: manual second edition and second-generation icons
  (2026-10-22 14:21, Windows session)**: same install route, every device
  at 135 a minute later. The Documentation tab shows the 13 chapters plus
  Glossary, in-page links scroll, pictures render; the scene device's
  Actions tab lists Adopt Hue Name before Forget This Scene now that it
  has `sort_order`. Icons: the bridge changed at once (tree and List
  View); the light created under build 125 (which already had a custom
  proxy icon) **changed to the new icon with the update**, while the light
  created under 116 and the scene devices created before any custom icon
  still show Composer's standard bulb. So a proxy device follows the
  driver's icon once it was created under a build that declared one, and
  a device created without one keeps the default for good. Composer keeps
  the Documentation tab's scroll position until another device is
  selected.
- **Builds 141–160 (2026-10-22 to 2026-10-24)**: same install route; the
  findings (a capability change needs a controller reboot, connection and
  Lua changes do not; the reboot test of build 150; the scene dimmer
  install) are in "Keypad and scene dimmer: verified on hardware" above.
  The icon rule as `docs/status.md` states it: a light or scene device
  shows the driver's 16 px icon in the tree if it was created under a
  build that declared one; the 32 px List View tile stays the standard
  light icon.

## Hardware facts of the 2026-10-25 dev pass (build 276, OS 3.4.2, Bridge Pro)

- **TLS self-check (#53):** the request with the decoy CA bundle failed with
  curl error 60 ("SSL peer certificate or SSH remote key was not OK"): the
  controller honours `ssl_cabundle`, and with the CA probe's refusal of a
  public site ("Certificates") trust is pinned to the Signify roots (the
  decoy alone shows that the bundle is consulted, not that it replaces the
  store: "TLS self-check in release builds"). No TLS session verified with
  the real bundle was reused.
- **HMAC (#52):** `C4:HMAC` exists on OS 3.4.2 and reproduces RFC 4231 test
  case 2, so the dev loop uses it rather than its Lua fallback.
- **GetBoundConsumerDevices (#48):** a binding with nothing bound (the
  bridge's bindings 2 and 77) answers `nil`; the bridge's binding 1 answers a
  table of the four bound devices. The modules read one nil as unknown and a
  second nil 5 s later as nothing bound (`bridge/project.lua`).
- **Unknown application key (#44):** HTTP 403 with an HTML body on CLIP v2
  GETs and on the event stream (see "A rejected key").

## Hardware pass of 2026-10-25 night (dev builds 276 and 284, OS 3.4.2)

Run from the VM through the signed dev loop (`Proxy Command`, `Hue Request`)
and the devices' Lua command windows (Composer round 38 and 40); every
bedroom light kept at 1–3 % at the owner's request.

- **Commands into a light_v2 proxy with `SendToDevice`:** `ON`, `OFF`,
  `SET_LEVEL` and `RAMP_TO_LEVEL` work (known); `SET_COLOR_TARGET` is
  forwarded to the driver but always with `LIGHT_COLOR_TARGET_MODE=0`,
  whatever mode was sent, so a temperature cannot be injected that way
  (round 38: a direct `ReceivedFromProxy` with mode 1 arrives as 1). A
  Navigator temperature pick arrives with `LIGHT_COLOR_TARGET_MODE=1` and a
  colour pick with 0 (the driver's own "first SET_COLOR_TARGET params"
  lines, 2026-10-22). Lua code typed into a device's Lua window cannot
  replace `C4` methods (`C4` is userdata).
- **Zone light (Bedside Lights):** a 1 % level from off is one grouped_light
  PUT and both lamps read 1.19 %; a colour pick is one xy PUT; a temperature
  pick (mode 1) is one `color_temperature` PUT (mirek 366 for 2700 K) and Hue
  reports the lamps in ct mode; a colour set while off is stored and goes
  out with the turn-on in the same PUT; a change made in Hue reaches both
  zone and room devices and the scene devices' group level within a second.
- **Issue #39:** OFF on the room light (Master Bedroom Lights) is one
  grouped_light PUT and Shine and Golden hours report off with level 0. A
  member added to the zone in Hue reaches the live device as a new
  configuration (`light_count` 3, then 2 after the restore) within seconds;
  every bulb in this house has colour and colour temperature (mirek 153–500
  or 50–1000), so no capability change can be produced here. A slider burst
  of 50 targets in 5 s on the zone made 9 grouped_light PUTs (a burst of 3,
  then one a second, the latest value winning) and no 429.
- **Issue #65:** during that drag the bridge sent 10 event containers in
  about 7 s, at most 2 a second.
- **Issue #41:** a 1 % level on Shine from off recalled the scene with a
  brightness override: both lamps at 1.19 % in the scene's own colours. The
  boot path of the binding re-check is not visible in the shipped log (the
  dev loop starts at late init); after the reboot every device was bound
  and configured within seconds and none logged "still not bound".
- **Issue #59, after the controller reboot:** the light_v2 proxy's own
  settings page appears in Composer above the driver's "Advanced
  Properties" on light and scene devices (default on brightness, click
  rates, hold ramp rates, LED colours, and colour on mode on lights). A
  field commits on Enter and arrives as, for example, `SET_HOLD_RATE_DOWN
  RATE=2000`; a hold down from 3 % then went out with a 40 ms duration
  (2000 × 2 %). The drivers did not answer with the notification the proxy
  stores (`HOLD_RATE_DOWN` and its siblings), so Composer kept showing the
  old value and an edit back to it sent nothing; fixed 2026-10-25
  (`common/device.lua` reports every setting at late init and after every
  change).
- **Keypad (dev build 284, the shared state machine of #57), through the
  Lua windows:** a hold of the top button from off released at 800 ms turns
  the zone on at 1 % (one PUT) and sends no dim; a hold down then a click
  100 ms after the release sends dim down and stop, and the click is
  ignored; a bottom tap is OFF with the proxy's click rate (0.75 s); on
  Shine a hold from off recalls the scene at 1 % and sends no dim, and a
  bottom tap turns the room off.
- **Capability changes:** Composer asks "Restart Director?" once per driver
  whose capabilities changed ("hue_light.c4z requires a Director restart
  after update…", then the same for hue_scene.c4z).

### TLS self-check in release builds (2026-10-25, #53; limits and blocking since #217)

Pinning rests on one behaviour observed on OS 3.4.2: Director applies a
relative `ssl_cabundle` from the driver's directory instead of the system
store, and fails closed when it cannot (above); the SDK documents the same
"instead of" **[verified: API 35_url/_12-SetOption]**. Another OS release
might handle the option otherwise, and with hostname checking off a keyed
request could then accept a certificate that does not chain to the Signify
roots. Until #53 only `Check CA Pinning` (dev builds) could notice. The
release bridge driver now checks by itself
(`src/hue_bridge/bridge/tlscheck.lua`, `tests/spec/tlscheck_spec.lua`;
contracts `docs/review-leftovers-design.md` and, for the limits and the
blocking rule, `docs/security-fixes-design.md`):

- **When**: after the identity check (`GET /api/0/config`, no key) has
  confirmed the paired bridge id and before the first keyed request of each
  start and of each new bridge address.
- **How**: one more `GET /api/0/config` to the bridge with `ssl_cabundle`
  set to a decoy bundle, `certs/decoy_ca.pem` (a self-signed CA made for
  this purpose, its private key discarded, so no certificate chains to it),
  and `ssl_verify_peer` on. `tlscheck.run(ip, callback)` uses `bridge.http`
  and the relative path, never the key.
- **What a refusal proves**: the configured bundle is consulted, and the
  bridge's chain is not trusted without it. A controller that ignored the
  option while its own store trusted the bridge, skipped peer verification
  when a bundle is named, or served the decoy request from a session the
  real bundle verified would answer it: `not_pinned`.
- **What it cannot prove** (security review 2026-10-25, finding 3):
  - That the bundle *replaces* the system store. A controller that adds the
    named file to the store, as `ssl_cacerts` does on OS 3.4.2 (above),
    refuses the bridge's private Signify chain against store plus decoy just
    as against the decoy alone, so it reads `pinned` while its keyed
    requests would accept any publicly trusted certificate. Only a peer with
    a public-CA certificate tells the two apart: `Check CA Pinning`, run once
    in a dev build after every OS upgrade (`docs/release-checklist.md`). A
    release that adds instead of replacing would break the documented
    semantics **[assumed: none does]**.
  - Anything against an active attacker. The decoy request is easy to
    recognise on the wire (the first TLS handshake after the identity GET),
    so whoever can drop it makes the check `inconclusive` at will.
- **Verdicts and what the driver does** (the TLS gate in
  `src/hue_bridge/bridge/identity.lua` since #373):
  - `pinned` (the request fails certificate verification): the expected
    answer. The driver records the running Director version,
    `C4:GetVersionInfo().version` **[verified: API
    5_director_command/_2-GetVersionInfo]**, in the persisted value
    `tls_pinned_on` (`tlscheck.remember_pinned()`; unencrypted, it is no
    secret), and keyed requests may go.
  - `not_pinned` (it gets an HTTP answer, whatever the status): keyed
    requests stop, `Status` reads `TLS check failed: nothing is sent (see
    Attention)`, `Attention` reads `TLS check failed: the controller
    accepted the bridge without its Signify roots; keyed requests stopped
    (see the manual)` (the manual's chapter 12, "The TLS check", asks the
    owner to report it as an issue). The verdict sticks until the next start
    or address change (finding 2): a later check never lifts it, and every
    keyed send refuses meanwhile (module requests, the stream address
    self-check, the event stream, `Connect Event Stream`, `Test
    Connection`).
  - `inconclusive` (a timeout or connection error): pinning is a property of
    the OS, not of the network, so this passes only on a Director version
    that has answered `pinned` before (`tlscheck.pinned_before()`); it is
    logged and asked again at the next identity check. On any other version
    (the first start of a build with this rule, the first after an OS
    update, a controller whose version cannot be read) nothing is sent,
    `Status` reads `TLS check inconclusive (<detail>): nothing is sent;
    checking again in 30 s`, and the identity check, and with it this
    check, runs again every 30 s until an answer is conclusive.
- **Test Connection** (finding 1): it carries the key, so it waits for the
  identity check like every keyed request. While the current address's
  identity is not confirmed it runs the identity check, and with it this
  check, first (`Status`: `Testing: checking the bridge identity first`),
  and sends its keyed `GET /clip/v2/resource/bridge` only once both passed,
  waiting across the 30 s retries if need be; a different bridge id or a
  failed TLS check ends it. A different bridge id therefore comes from the
  unkeyed `/api/0/config`: `Status` reads `Bridge at <ip> reports ID <id>,
  expected <id>; nothing is sent until the address is corrected`. The
  identity check keeps one waiter per purpose (stream, test), so a test does
  not drop the stream's pending start; an address change or `Forget Pairing`
  drops them all. After `not_pinned` the test refuses: `Test refused: TLS
  check failed; nothing is sent (see Attention)`. The comparison with the id
  in the keyed answer stays. A rejected key does not stop it: it is the one
  way to show that the key works again ("A rejected key", below).
- **Why a decoy**: the check needs nothing but the bridge (no public site,
  no internet access, no name resolution), and it exercises the very option
  every keyed request relies on, on the controller that runs the driver, at
  every start. It does not depend on the OS release: on OS 4.x (#53,
  CLAUDE.md investigation 3) the first start after an upgrade reports by
  itself whether the configured bundle is consulted, without a dev build;
  whether it replaces the store still takes the one `Check CA Pinning` run
  above.
- **Verified** 2026-10-25 on the house (dev build 276, which runs the same
  check; "Hardware facts of the 2026-10-25 dev pass" below): OS 3.4.2
  refuses the decoy with curl error 60, as it refused a public site with the
  bundle in place (the CA probe above). Until then this was assumed. The
  code of #217 answered `pinned` on the house too (its branch through the
  dev loop on a dev build, 2026-10-25, issue #217).
- `Check CA Pinning` stays in dev builds; since #46 (L5) it answers
  `inconclusive` rather than `pinned` when its second request fails for a
  reason other than certificate verification (timeout, DNS, connection
  refused). It is the only test of the first limit above.

### A rejected key (2026-10-25, #44)

- **[verified 2026-10-25 on the house Bridge Pro, software 2071524040]**: an
  unknown application key gets **HTTP 403** on `GET
  /clip/v2/resource/bridge` and on `/eventstream/clip/v2`, with an HTML
  body, not JSON. A revoked key is an unknown key to the bridge **[assumed:
  the same 403]**. The JSON `unauthorized user` body in
  `docs/edge-cases-hue.md` is from the v1 API; CLIP v2 sends none on these
  paths, so the driver goes by the status code alone.
- **Behaviour.** Before: a non-200 answer to the stream request was an
  abort, so a 401 or 403 was retried as an outage (every 60 s at most, with
  the same key) and `Status` stayed `Paired` (security review 2026-10-24,
  finding 8). Now a 401 or 403 on the event stream stops the stream (no
  reconnect), and a keyed REST request answered 401 or 403 does the same
  (since #217 only once a second request confirms it, below):
  `Status` reads `Key rejected by the bridge (HTTP <code>): re-pair with
  Pair Bridge`, `Event Stream` reads `Stopped: key rejected (HTTP <code>)`,
  and `bridge_request` answers `{ ok = false, err = "key rejected", code =
  <code> }` at once for keyed requests until `Pair Bridge` succeeds or
  `Bridge IP Address` changes. The command queues end such a pending state
  without retrying (#43).
- **Confirmed before the lock, and lifted by a test (#217, security review
  2026-10-25, finding 4).** Whether CLIP v2 answers 403 to anything but an
  unknown key is not known **[assumed: Signify's error list is behind a
  login]**, and one refusal for another reason stopped the feed and every
  command until someone pressed the link button. Now a 401 or 403 to a keyed
  module request answers that request with `HTTP <code>` and sends one keyed
  `GET /clip/v2/resource/bridge` (one at a time, however many refusals
  arrive); only a 401 or 403 to that GET locks. The stream's 401/403, the
  stream address self-check and `Test Connection` lock at once: they ask the
  key-only endpoint or the bridge resource. While locked, `Connect Event
  Stream` refuses too (`Event Stream`: `Not connected: key rejected`; after
  `not_pinned`, `Not connected: TLS check failed`), so the rejected key is
  not presented again, except by `Test Connection`, the one way to show that
  the key works again: a 200 with the paired bridge id clears the lock, logs
  it and starts the stream again, and `Status` reads the test's `Test OK:
  …`. `Pair Bridge` and an address change clear it as before.

### Stream address rotation (2026-10-21)

The zombie problem above bit on every dev-loop reload and every watchdog
reconnect: the new stream transfer went to the same padded spelling as the
abandoned one and queued behind it, so `Event Stream` sat in "Connecting"
until the next bridge event or the old transfer's timeout (600 s by
default). Fix: the stream never reuses the spelling of the transfer it
replaces, so the two are on different Director queues.

- **Family.** `altaddr.stream_family(ip)` returns an ordered list of
  spellings: every combination of 1-, 2- and 3-digit widths over the octets
  below 8, minus the dotted spelling (commands) and the all-2-digit one
  (`for_check`), capped at `altaddr.FAMILY_MAX` (8). The first entry is
  `padded(ip, 3)` (all 3-digit; `for_stream` was folded into it 2026-10-24), then the widths count down octet by octet:
  for `10.0.2.143` that is `10.000.002.143`, `10.000.02.143`, `10.000.2.143`,
  `10.00.002.143`, `10.00.2.143`, `10.0.002.143`, `10.0.02.143` (7). An
  address with one paddable octet (`198.51.100.5`) has a one-entry family,
  `198.51.100.005`: no rotation, today's behaviour, and the property says so.
  No paddable octet: nil, single-queue fallback as before. Only forms
  measured on hardware are generated (2- and 3-digit padding, mixed per
  octet, see the scheduling notes); 4-digit padding would give one-octet
  addresses a second spelling but is unmeasured, so it is left out.
- **Pick.** The self-check is unchanged (one GET via `for_check`, which no
  stream ever uses, so it can never queue behind a zombie). Once it passes
  the driver keeps the family; every time the stream connects it takes the
  entry after the one the previous transfer used, wrapping around. "Previous"
  is the in-memory last pick, or after a reload the value persisted under
  `hue_stream_spelling` (`C4:PersistSetValue`), or none, which gives the
  first entry. The pick is persisted before the transfer starts, so a
  reloaded driver skips the spelling its predecessor's zombie holds.
  Rotating on every connect, not only after an abandoned transfer, is
  deliberate: a clean end (server close, timeout, failed connect) leaves no
  zombie, and moving on anyway keeps the rule simple and the zombie-free
  spelling the least recently used one.
- **Property.** `Stream Address` shows the spelling in use and the mode:
  `10.000.02.143 (own queue, rotating over 7 spellings; commands use
  10.0.2.143)`, or `… (own queue, no second spelling to rotate; …)` for a
  one-entry family. The single-queue text is unchanged. Superseded
  (2026-10-24, build 184, #121): shorter texts that fit Composer's column
  (`stream_address_text` in `src/hue_bridge/driver.lua`): `10.000.002.143
  (own queue, spelling 1 of 7)`, and `198.51.100.005 (own queue, the only
  spelling)` for a one-entry family; the single-queue text is `<ip> (shared
  queue with commands: <reason>)` (`choose_stream_address`).
- **Stream module.** `bridge/stream.lua` already asks `opts.connection()`
  afresh on every connect; it now records the spelling it used in
  `stats.address` and logs it.

Verified vs assumed: that distinct host texts get distinct queues is
**[verified]** for the dotted, 2-digit and 3-digit spellings (the self-check
on the 2-digit spelling goes through while a zombie sits on the 3-digit
one); that every pair of family members is likewise separate is
**[assumed]** from the host-text key; mixed widths per octet resolving is
**[verified]** (`10.00.2.143`). That the persisted pick is readable by the
next reload is **[assumed]**: the store can lag by moments
(`bridge/credentials.lua`), a reload is seconds or more later. Hardware
check (`docs/composer-checklist.md` E): two reloads a minute apart must each
show "Connected since" within seconds and a different `Stream Address`.

## Concurrent transfers (verified 2026-10-25)

Director runs at most **four** `C4:url` transfers at once, across all hosts.
Seen on the house (OS 3.4.2, dev build 276, a quiet night): after three
dev-loop reloads within fifteen minutes, three abandoned event-stream
transfers (each still open, waiting for its next callback, rule 2 of
`bridge/stream.lua`) plus the live stream were open; from that moment every
other transfer timed out after 15 s, GETs to the bridge's dotted address
and requests to the dev server on another host alike. At 01:00:00 the
bridge's hourly `geolocation` update reached all four streams, the
abandoned ones aborted on that callback, and everything flowed again at
once. With one abandoned transfer fewer (00:48), the same GETs went
through.

Consequence for production: the watchdog was the only other source of
abandoned transfers, and since release 1.0 (Stream Timeout 3600, watchdog
600) a quiet night could leave up to five of them open, enough to stall
every command until the next bridge event. The stream therefore tracks the
transfers it abandoned (until their next callback or their own timeout,
shared across stream rebuilds) and the watchdog opens a new transfer only
while none may still be open (`stream.MAX_ABANDONED = 1`): at most two
stream transfers, two left for commands. The cost: after a bridge restart in
a quiet house that followed a watchdog reconnect, the feed may stay stale
until the abandoned transfer's own timeout (at most Stream Timeout) or the
next bridge event. Dev-loop reloads still leave one abandoned transfer each
(a reload starts a new Lua module in the same state and cannot know the old
one's), so repeated reloads in a quiet house can still reach the limit; a
bridge event drains them.

Since 2026-10-25 (#217, security review finding 5) the cap covers every
path, not only the watchdog: a new stream transfer waits while two may be
open (`stream:connect`, `wait_for_close`; `Event Stream` reads `Waiting for
an earlier stream transfer to close`), and a stop, an oversized line and
the watchdog all count the transfer they give up (`drop_transfer`).
