# zone-light-design: history

Sections moved out of [`zone-light-design.md`](../zone-light-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 1. Problem

A Hue zone (or room) has one `grouped_light` service that turns, dims and
colours all its lights with one request, and Hue reports its on/off and
average brightness. Today the driver uses it only behind Hue Scene devices.
The owner wants the zone itself as a light_v2 light in a Control4 room of
his choosing: tile, slider, colour, keypad Button Links with hold-to-dim and
LEDs, two-way state, and the same lifecycle handling as a light.

### Facts

| Fact | Status |
| --- | --- |
| A grouped_light GET item and its events carry `on.on` (true if any member is lit) and `dimming.brightness` (the average of the lit members), plus `alert`, `signaling`, `owner {rid, rtype}`, `id_v1 "/groups/N"`; a new one also announces `dimming_delta` and `dynamics`. No colour or colour-temperature state has ever appeared in one. | verified on the house for on/brightness (`docs/smart-scenes-research.md` §7 V4, V12; `src/hue_bridge/bridge/scenes.lua` `absorb`, `on_grouped_light`; fixtures `F.events.zone_add`, `F.events.scene_recalled`); "no colour" verified only on every item logged so far, assumed in general [community: openhue `GroupedLightGet`; Home Assistant derives a group's colour from its member lights] |
| A grouped_light PUT accepts `on`, `dimming.brightness`, `dimming_delta` (up/down/stop with `brightness_delta`), `dynamics.duration`. | verified (`docs/design.md` "Keypad and scene dimmer: verified on hardware"; research §7 V11 absolute brightness). Corrected 2026-10-25 (#249): accepted (HTTP 200), but Hue **ignores `dynamics.duration`** on a grouped_light `dimming_delta` and covers the whole delta in about a second; on a light it honours it (`docs/group-hold-design.md` §1) |
| A grouped_light PUT accepts `color.xy`, `color_temperature.mirek` and `color_temperature_delta`; members that cannot follow ignore the part they cannot do. | verified for `color.xy` and `color_temperature.mirek` on the house (2026-10-24, build 199: the owner's colour picks on the Bedside Lights tile reached both lamps); `color_temperature_delta` still assumed [community: openhue `GroupedLightPut`, aiohue] |
| `on=true` on a grouped_light lights every member at its own last brightness and colour (a Zigbee group on). | assumed; check H2 |
| `on=false` on a grouped_light deactivates the scenes of that group (ordinary and time-based); a whole-group `dimming_delta` or absolute `dimming.brightness` keeps them active. | verified (research §7 V9, V11) |
| A zone with no lights has no grouped_light (empty `services`); deleting a zone deletes its grouped_light; a light can be in any number of zones; a room's children are devices, a zone's are lights. | verified (fixtures `F.zone` Attic comment, hardware 2026-10-21; research §7 V14; `bridge/groups.lua` header) |
| Hue asks for at most about one grouped_light request a second (ten for lights). | verified (Core Concepts page saved by the owner, "Limitations") |
| light_v2: `dimmer`, `supports_color`, `supports_color_correlated_temperature`, the CCT min/max and `supports_target` are dynamic capabilities, changed at run time with the `DYNAMIC_CAPABILITIES_CHANGED` notify; the two colour flags must travel in one notify. `hide_proxy_properties` is not dynamic (on OS 3.x; the proxy reference's "What's New in 4.2.1" makes it dynamic from OS 4.2.1). | verified (`~/c4-tools/reference/docs-driverworks-proxyprotocol-lightv2/source/includes/5_light_v2_capabilities/_5-DIMMER.md`, `_30-SUPPORTSCOLOR.md`, `_31-SUPPORTSCOLORCORRELATEDTEMPERATURE.md`, `_8.4-COLORCORRELATEDTEMPERATUREMAX.md`, `_38-HIDEPROXYPROPERTIES.md`; `35_Light_v2_protocol_notifications…/_8-DYNAMICCAPABILITIESCHANGED.md`) |
| The Hue Light driver already sends that notify on every `HUE_CONFIGURE` from `has_color`/`has_cct`/mirek bounds, and the colour controls appeared on the house's lights that way. A later change of the flags on a live device is documented ("capabilities that change during runtime") but not yet seen on the house. | verified / assumed (`src/hue_light/driver.lua` `HUE_CONFIGURE`, `src/hue_light/light/caps.lua`; `docs/status.md`) |
| Add Light = `lights:add_light` → `owner:create`: `C4:AddDevice("hue_light.c4z", room_id, name, cb)`, then `C4:Bind(bridge, 1, protocol_id, 1, "HUE_BRIDGE")`, registry entry, `HUE_CONFIGURE` + `HUE_STATE`. AddDevice is for user-initiated use only. | verified (`src/hue_bridge/bridge/lights.lua`; `~/c4-tools/reference/docs-driverworks-api/source/includes/9_helper/_0.1-AddDevice.md`, `_1-bind.md`) |
| A zone scene's Control4 room: the zone's entry in `hue_rooms` (Set Room Mapping lists zones too), else the `Room` picked, else refused "Not added: <scene>: Hue room <Zone> (zone) not mapped; pick a room, or Set Room Mapping first". Zone scenes are named "<Zone> <Scene>". | verified (`owner.lua` `room_for_add`, `default_room` (in `scenes.lua` until #56); `scenes.lua` `creation_name`; `lights.lua` `set_room_mapping`, `picker_hue_rooms`) |
| `C4:GetDevices({C4iNames="hue_light.c4z"})` returns every device of that driver (used by Link Devices and the reconcile to tell lights from scene devices); `GetBoundConsumerDevices` values are the driver `<name>`, not the Composer name. | verified (`lights.lua` `project_lights`, `link_candidates`, with `link_devices` in `owner.lua` since #56; `docs/design.md` "Project APIs") |
| Adding properties or actions to the bridge's `driver.xml` (it has no `<capabilities>`) and Lua changes take effect with an ordinary "Add or Update Driver"; only a `<capabilities>` change needs the controller reboot. | verified (`docs/status.md` "How builds reach the house"; import-ui and scenes installs, `docs/import-design.md` §2) |
| A deleted device sends `HUE_GOODBYE {rid, device_id}` from `OnDriverRemovedFromProject`; the bridge tombstones the entry; Add Light lists it "(deleted from Composer <date>)" and clears the tombstone. | verified (`src/hue_light/driver.lua`, `owner.lua` `goodbye` (in `lights.lua` until #56), `registry.lua`; hardware 2026-10-22) |
| Hardware (2026-10-24): zone Bedside Lights rid b90ea7b4…, grouped_light 75952a96…, lights Left e0e51794… and Right 686ec9ba…, inside room Master Bedroom (grouped_light 7104cbc3…); two time-based and several ordinary scenes on the zone; the Bedside Lights Switch's buttons are bound to Shine. | verified (`docs/status.md`, research §7) |

## 6. Files and ownership (one writer per file)

- **Bridge module** `src/hue_bridge/bridge/zone_lights.lua` (new) +
  `tests/spec/zone_lights_spec.lua`: `zone_lights.new({ http, send,
  bridge_id, log, now, project, lights, group_set, group_dim, persist_get,
  persist_set })`; `registry.new` with `keys = { lights = "hue_zone_lights",
  tombstones = "hue_zone_light_tombstones", rooms = false }`; entry fields
  `device_id, proxy_id, name, group_type, light_count, caps, id_v1, state,
  gone_since, unbound_since, created_room_id, created_at, name_dismissed`;
  methods as `scenes`: `load/save`, `configure_all`, `resync(done)` (its own
  GET `/clip/v2/resource/grouped_light`), `on_container` (grouped_light,
  room/zone/bridge_home, and `light` items of members, run **after**
  `lights:on_container`), `hello/goodbye/forget_request/on_binding_changed`,
  `set(params)`/`dim(params)` (HUE_SET/HUE_DIM → `ctx.group_set`/`ctx.group_dim`),
  `add(rid, room_id, done)`, `relink`, `forget`, `link_devices(skip)`,
  `adopt_hue_names`, `accept_names`, `summary`, `attention_items`,
  `picker_groups`, `picker_relink_devices`, `picker_forget_devices`,
  `entry(rid)` (its `.device_id`; `device_for` was removed 2026-10-24), `device_ids()`, `is_group(rid)`.
  Current (2026-10-25, build 316): the entry also keeps `no_lights`; these
  fields (`zone_lights.ENTRY_FIELDS` with `registry.OWN_FIELDS`) are the
  schema the registry is given, so any other persisted field is dropped at
  load (#56); the lifecycle methods are `bridge/owner.lua`'s, shared with
  the lights and the scenes.
- **Model and fixtures** `src/hue_bridge/bridge/hue_model.lua` +
  `tests/spec/hue_model_spec.lua`, `tests/fixtures/hue_resources.lua`:
  `hue_model.grouped_light(item)` → `{ rid, owner_rid, owner_type, on,
  brightness }` and `update_grouped_light`; `hue_model.group_caps(lights)`
  (Decision 7) and `hue_model.group_color(lights)` (Decision 8) over a list
  of `hue_model.light` tables; `hue_model.group_configure_params(...)`.
- **Light device** `src/hue_light/driver.lua`, `src/hue_light/light/state.lua`
  + `tests/spec/light_driver_spec.lua`, `light_state_spec.lua`: `hue_kind`
  persisted and sent, kind-aware labels and Status, `no_lights` in
  `blocker()`/`is_online()`; nothing else moves.
- **Commands** `src/hue_bridge/bridge/commands.lua` + `commands_spec.lua`:
  `rate_per_sec`, `burst` options.
- **Lights module** `src/hue_bridge/bridge/lights.lua` + `lights_spec.lua`:
  `link_devices(skip_ids)`, `picker_lights` unchanged (the join is the
  coordinator's), Room Audit accepting a second source of entries.
- **Coordinator**: `src/hue_bridge/driver.lua` (routing by kind, rid and
  device id; `new_group_queue` options; `HueLightList` and the other picker
  joins; `Add_Light` branch; `Zone Lights`; resync and container order
  lights → scenes → zone_lights), `src/hue_bridge/driver.xml` (property),
  both manuals, `docs/status.md`, `.luacheckrc` if a new global appears,
  integration, build, install brief, hardware plan.

## 7. Open questions (recommended answer first)

1. **ON = 100 % or Hue's "last state"?** 100 % (Decision 4), parity with the
   Hue Light; the Hue app keeps its own semantics. Superseded (2026-11-08,
   #233): ON is the device's Default On Brightness, still in parity with
   the Hue Light and still never Hue's "last state". Current (2026-11-09,
   #429): Hue's "last state" is offered as Control4's On Mode Previous, in
   parity with the Hue Light; Preset, the Default On Brightness, stays the
   default.
2. **Absolute slider vs relative moves?** Absolute (Decision 5).
3. **"Add All Zones"?** No: 23 devices in one click is the flood the scenes
   contract avoided; one click per zone is deliberate.
4. **Rooms in v1?** Yes, named "<Room> Lights"; zones verbatim.
5. **Capabilities union or intersection?** Union of flags, intersection of
   CT ranges (Decision 7); a white-only lamp in a colour group ignores colour
   (manual). Intersection would hide colour from the capable lamps.
6. **Colour shown for the group?** First lit member in xy, else ct
   (Decision 8), never "last commanded" (it would lie after a Hue-app change).
7. **Reuse `Add Light` / `Re-link Device To Light` / `Forget Light` or add
   `Add Zone Light` and friends?** Reuse: the owner asked for "a light", the
   Actions tab already holds 20 actions, and the rid tells the bridge which
   module owns the pick. Separate actions are the fallback if the joined
   pickers read badly in Composer.
8. **Group queue at 1/s?** Yes, burst 3 (Decision 9); watch for 429 on the
   dev build and relax to 2/s if drags feel slow.
9. **bridge_home ("all lights") device?** Not in v1; a Whole House zone exists.
10. **Re-link across kinds?** Refused in v1; the registries differ. Revisit if
    a replaced bulb ever needs to become a zone.
11. **Mixed install order** (an old bridge sees `HUE_HELLO kind=group` and
    would adopt the device as a gone light): accept; the deploy installs all
    three files in one dialog and a `Forget Light` repairs it.
12. **Hardware facts to settle before the colour code is final**: H1 (colour
    PUT on a grouped_light) and H2 (what `on=true` restores). If H1 fails for
    `color.xy`, fall back to one PUT per capable member light through the
    light queue (paced at 10/s) and say so in the manual.
