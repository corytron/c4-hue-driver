# import-design: history

Sections moved out of [`import-design.md`](../import-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 10. Open questions for the owner

Defaults in **bold** are what the text above assumes. Status (2026-10-24):
every default was built as written and stands; Q6 and Q7 carry over to the
scene dimmer (OFF turns the room or zone off; `Recall As` "As set in Hue").
For Q12 the owner then took the other road: on 2026-10-22 he deleted the
47 light devices instead of dragging them (`docs/design.md`, "Full reset of
the light devices"); none has been re-added (`docs/status.md`).

1. Bulk import, unmapped Hue rooms: **skip and list them** (never a
   surprise) or put them in the bridge's room as the scaffold did?
2. Room scene device names: **`<Scene>`** in the mapped room, or `<Room>
   <Scene>` everywhere for programming-list clarity?
3. Auto-adopt on `HUE_HELLO`: **automatic** when exactly one bound device
   carries a rid the bridge lacks, or always a click (`Link Devices`)?
4. A light deleted in Composer: **tombstone, skipped by bulk import,
   re-creatable only by `Add Light`**, or forget it entirely so bulk import
   brings it back?
5. `Map Rooms By Name`: **run once automatically** at the first resync of
   the new build (exact matches only, affects only future adds) or require
   the click? (The UX document recommends the click; the default here is
   the one-time run because all 47 lights already exist and it makes
   `Room Audit` useful immediately.)
6. Scene OFF: **turn the scene's room/zone off** (what a switch suggests) or
   only clear the toggle?
7. Dynamic scenes: **`Recall As` = "As set in Hue"** (`active`) or always
   static for a predictable Control4 ON?
8. `Attention` nag for offline lights: **24 h**, or never (most of the
   house's lamps are on wall switches)?
9. `Add Light` with no mapping and no room chosen: **refuse with a message**
   or default to the bridge's room?
10. Hue-name differences: **count them in `Attention` until dismissed**, or
    never, leaving `Hue Name` as the only hint?
11. A Hue `delete` event for a light: **mark `gone` immediately** or wait for
    the next full GET?
12. The 47 lights already in the bridge's room: **`Room Audit` prints the
    drag list** and you drag them, or a one-off "Forget all, delete all,
    import again with mappings" while nothing references them yet? (Audit is
    the path that still works next year; deletion costs nothing today.)
13. **Enable Advanced Lighting Scene membership** (`reduced_als_support`,
    needs the light `driver.xml` update) now, or leave Hue lights out of ALS?

## 11. Hardware probes (dev loop unless marked Composer)

Run before or alongside the build; results go into `docs/design.md`.
Status (2026-10-24): the results are in `docs/design.md` ("Project APIs",
"import-ui", "Composer Pro 3.4.2 UI", "Scenes"); none is recorded for 9
and 11, and 10 only for API recalls. The probe actions (`Probe Project`,
`Probe Errors`, `Probe Scenes`, `Probe Call`, `Hue Request`) exist only in
development builds. Current (2026-10-25, build 316): there they answer
signed dev-loop commands only, not Composer actions
(`bridge/devtools.lua:install`).

1. Log all five `OnBindingChanged` params in both drivers across a Director
   restart and a bind/unbind in Composer (Composer for the bind).
2. Delete one unpowered test light in Composer (Composer): what the bridge
   sees (`OnBindingChanged`, `HUE_GOODBYE`, system events), what
   `GetDevices` returns for the dead id, whether `SendToDevice` to it errors.
3. Register `OnItemAdded/NameChanged/Removed/Moved`, `OnDeviceUserInitiatedRemove`
   and `OnPIP`; dump their XML while renaming, moving and deleting a light
   and a room (Composer).
4. Dump `GetProjectHierarchy()` and `GetDevicesByC4iName("roomdevice.c4i")`;
   record the `type` strings and whether floors appear.
5. `UpdateProperty("Nonexistent", "x")` and `SendToDevice(99999, …)`: error or
   silence.
6. Add a bare `hue_light` by hand (Composer): Status, tile, the rid-less
   `HUE_HELLO`; bind it; confirm auto-adopt refuses (no rid) and `Link
   Devices` by name works.
7. First dev build with the new `driver.xml`: how Composer 3.x renders the
   `CUSTOM_SELECT` dialogs (Composer).
8. `GET /clip/v2/resource` size and time on the house bridge; `/room`,
   `/zone`, `/scene` sizes.
9. Rename a light via PUT `/device/<id>` and via PUT `/light/<id>`: which
   resources emit updates, in which order.
10. Scenes: recall from the app, from a Hue dimmer and via API; confirm the
    `scene` status items; create and delete a throwaway zone with a scene and
    log the delete cascade.
11. Spare bulb (when one is available): add, delete, re-add in the Hue app;
    compare rids and `mac_address`.

## 12. Build split for import-ui (one writer per file)

| Agent | Owns | Done when |
| --- | --- | --- |
| Registry & reconcile | `src/hue_bridge/bridge/registry.lua` (new: v2 records, states, tombstones, migration, reconcile against bound/present sets), `tests/spec/registry_spec.lua` | specs cover every state transition in §3 and the v1 upgrade |
| Groups model | `src/hue_bridge/bridge/groups.lua` (new: rooms, zones, bridge_home → device/light membership; labels), `hue_model.lua` additions for `/room`, `/zone`, `/device` MAC, `id_v1`, `service_id`; `tests/spec/groups_spec.lua`, `hue_model_spec.lua` | fixtures from the house bridge parse; room moves update membership |
| Lights integration | `src/hue_bridge/bridge/lights.lua` (resync growth, reconciliation order, `add`/`delete` events, auto-adopt, re-link/forget/link, early-HELLO queue), `tests/spec/lights_spec.lua`, `roundtrip_spec.lua` | the §5 order is observable in specs; import skips tombstones and unmapped rooms |
| Light driver | `src/hue_light/driver.lua`, `light/state.lua`, `driver.xml`, `tests/spec/light_driver_spec.lua` | §7 complete, incl. buffering and ALS stops |
| Fake runtime | `tests/helpers/fake_c4.lua` (`GetDevices`, `GetDevicesByC4iName`, `GetProjectHierarchy`, `Unbind`, `RenameDevice`, `OnBindingChanged` delivery, CUSTOM_SELECT param plumbing), `fake_harness_spec.lua` | the other agents' specs run against it |
| Coordinator | `src/hue_bridge/driver.lua`, `src/hue_bridge/driver.xml` (properties, actions, CUSTOM_SELECT params), `docs/`, `CLAUDE.md`, probes through the dev loop, integration, Composer instructions | lint, tests, `tools/build.sh`, hardware probes 1–9 recorded |

Dependencies: the registry and groups modules are pure Lua and need nothing
from the others; the light driver and the fake runtime are independent of
them; the lights integration consumes registry, groups and the fake's new
calls, so it starts once those three have landed. The coordinator does the
bridge `driver.lua`/`driver.xml` work and the probes in the meantime. The
interfaces every agent builds against are §13.

## 13. Module interfaces

Signatures are the contract; bodies are the agent's. Every module stays
pure Lua 5.1 (no C4 calls) except where a C4 call is the module's purpose.

### `bridge/registry.lua`

Persistence through injected functions, as `lights.lua` does today
(`persist_get(name)`, `persist_set(name, value)`); `now` injected for tests.

```lua
local registry = require("bridge.registry")
local reg = registry.new({ persist_get = fn, persist_set = fn, now = os.time, log = log })
reg:load() -> counts            -- reads "hue_lights", "hue_rooms", "hue_tombstones";
                                -- upgrades v1 entries in place (state = "linked", other new fields nil)
reg:save()                      -- writes the three keys; callers save after a batch of changes
reg:get(rid) -> entry | nil
reg:by_device(device_id) -> rid, entry | nil
reg:add(rid, fields) -> entry   -- new "linked" entry, created_at = now(); clears a tombstone for rid;
                                -- returns nil, "exists" when rid already has an entry
reg:update(rid, fields) -> entry | nil        -- shallow merge; nil for an unknown rid
reg:set_state(rid, state) -> changed          -- stamps gone_since / unbound_since when entering, clears when leaving
reg:relink(old_rid, new_rid) -> entry | nil, err   -- moves the entry under new_rid, state "linked"; refuses when
                                                   -- new_rid has an entry; clears a tombstone for new_rid
reg:forget(rid) -> entry | nil                -- removes the entry, no tombstone
reg:tombstone(rid) -> tomb | nil              -- removes the entry; hue_tombstones[rid] = { name, device_name, deleted_at }
reg:tombstones() -> table rid -> tomb
reg:clear_tombstone(rid)
reg:rids(state?) -> array of rids sorted by name (every state when nil)
reg:entries() -> the table rid -> entry (read-only use)
reg:counts() -> { linked = n, gone = n, unbound = n, tombstones = n }
reg:reconcile({ bound = { [device_id] = true }, present = { [device_id] = true } | nil })
    -> { unbound = { rid... }, relinked = { rid... }, tombstoned = { rid... } }
    -- bound: devices bound to the bridge now; present: hue_light devices in the project, nil = unknown.
    -- linked and not bound but present → "unbound"; unbound and bound again → "linked" (relinked);
    -- not bound and not present (present known) → tombstone. With present nil nothing is tombstoned.
reg:room_mapping(group_rid) -> mapping | nil
reg:set_room_mapping(group_rid, { c4_room_id, c4_room_name, hue_name, type })
reg:remove_room_mapping(group_rid)
reg:room_mappings() -> table group_rid -> mapping
```

Entry fields are §3's. `state` is one of `"linked"`, `"gone"`, `"unbound"`;
tombstones live in their own table.

Current (2026-10-25, build 316): `registry.new` also takes `keys` (the
scenes and the zone lights persist under their own names) and `fields` (the
owner module's schema, #48 R9); `relink` takes the new record's `fields` as
a third argument; `reconcile` also takes `skip` (entries the caller has just
created, left alone) and changes nothing when `bound` is not a table
(unknown, #48) (`bridge/registry.lua:new`, `relink`, `reconcile`).

### `bridge/groups.lua` and `hue_model.lua` additions

```lua
local groups = require("bridge.groups")
local g = groups.new()
g:absorb(items)          -- array of raw CLIP items of type room / zone / bridge_home (a full GET);
                         -- replaces every cached group of each type that appears in items
g:apply(item, kind)      -- one stream item, kind "update" | "add" | "delete"; returns true when something changed
g:group(rid) -> { rid, type = "room"|"zone"|"bridge_home", name, children = { rid... },
                  child_rtype = "device"|"light"|"room", grouped_light_rid, id_v1 } | nil
g:groups(type?) -> array sorted by name; nil = rooms then zones
g:room_of_device(device_rid) -> group_rid | nil
g:label(rid) -> "Kitchen" | "Downstairs (zone)" | "(no room)" for nil or unknown
```

`hue_model.group(item)` parses one raw room/zone/bridge_home item into the
shape above (children as `{ rid, rtype }` pairs reduced to rids plus one
`child_rtype`; `services` give `grouped_light_rid`); `hue_model.update_group(group,
item)` merges a partial update (a `children` array replaces the whole list).
`hue_model.light(item)` gains `id_v1` and `service_id`;
`hue_model.connectivity(item)` gains `mac_address`;
`hue_model.registry_configure_params(rid, entry, extra)` (the live-light
variant `configure_params(light, device, extra)` was removed 2026-10-24)
merges the scalar fields of `extra` (`hue_room`, `id_v1`, `state`) into the
result as strings.

### `tests/helpers/fake_c4.lua` additions

A project model shared by every env of one harness run:
`fake.project = { rooms = { [id] = { name, floor_id, floor_name } }, devices = { [id] = { name, room_id, c4i, proxy_id } } }`,
with `fake.add_room(id, name, floor_id, floor_name)`, `fake.move_device(id, room_id)`,
`fake.rename_room(id, name)`, `fake.delete_room(id)` and
`fake.delete_device(id)` (runs that driver env's `OnDriverRemovedFromProject`
then `OnDriverDestroyed("DIT_LOADED")`, removes its bindings and delivers
`OnBindingChanged(…, false, …)` to the other side, removes it from the
project). `C4:AddDevice` registers the new device (and its proxy) in the
project under the room it was given.

New C4 methods, shapes from the API docs named in `docs/edge-cases-control4.md` §0:
`C4:GetDevices(filter, locationFilter)` (filter `{ DeviceIds = {…} }` or
`{ C4iNames = "hue_light.c4z" }`; returns `{ [id] = { deviceName, roomId,
roomName, driverFileName, proxies, protocol } }`), `C4:GetDevicesByC4iName(c4i)`
(`{ [id] = name }`; `"roomdevice.c4i"` lists the rooms),
`C4:GetProjectHierarchy(location?)`, `C4:Unbind(consumerId, consumerBinding)`
(delivers `OnBindingChanged(…, false, …)` to both envs of a pair, as `C4:Bind`
delivers `true`), `C4:RenameDevice(id, name)` (recorded in `c4.renamed`,
project updated), `C4:GetDeviceDisplayName(id)`. `fake.custom_select(env,
fn_name, ...)` calls the named global list function of a driver env and
returns its list, for CUSTOM_SELECT specs.

### `bridge/lights.lua` integration interface (what `driver.lua` calls)

`driver.lua` (coordinator) and `lights.lua` (integration agent) are written
at the same time against this. Existing methods stay (`new`, `load`,
`configure_all`, `resync`, `on_container`, `limits`, `proxy_for`, `entry`,
`ids_from`, `summary`, `send_state`, `push`); `import` becomes `import_new`.
Every result text is what `driver.lua` writes to `Last Action` and logs.

`ctx` gains the project calls, wrapped by `driver.lua` so `lights.lua`
stays free of C4 (the fake has the same calls for specs):

```lua
ctx.now = os.time
ctx.project = {
  rooms = function() return C4:GetDevicesByC4iName("roomdevice.c4i") end,   -- { [room_id] = name }
  hierarchy = function() return C4:GetProjectHierarchy() end,               -- floors for labels (numeric types: 4 floor, 8 room)
  devices = function(filter) return C4:GetDevices(filter) end,              -- filter { DeviceIds = "1,2" } or { C4iNames = "hue_light.c4z" }
  bound = function() return C4:GetBoundConsumerDevices(C4:GetDeviceID(), 1) end,  -- { [device_id] = driver name }
  unbind = function(device_id) C4:Unbind(device_id, 1) end,
  rename = function(proxy_id, name) C4:RenameDevice(proxy_id, name) end,
  display_name = function(id) return C4:GetDeviceDisplayName(id) end,
}
```

```lua
lights:reconcile() -> { unbound = {rid...}, relinked = {rid...}, tombstoned = {rid...} }
    -- §5 step 1 against ctx.project.bound() and ctx.project.devices{ C4iNames = "hue_light.c4z" };
    -- called by driver.lua at late init after load(), and by lights.lua itself after every resync and import
lights:add_light(rid, room_id, done)       -- one AddDevice into room_id, or into the light's mapped room when nil;
                                           -- refuses (done(false, text)) when neither exists [Q 9]; clears a tombstone
lights:import_new(done)                    -- every unimported, non-tombstoned rid with a mapped room; done(ok, text) lists skips
lights:relink(device_id, new_rid) -> ok, text      -- registry relink + HUE_CONFIGURE/HUE_STATE to the device
lights:link_devices() -> text              -- adopt bound hue_light devices the registry lacks (by announced rid, else exact name)
lights:forget(device_id) -> ok, text       -- registry forget + ctx.project.unbind + HUE_FORGOTTEN
lights:adopt_hue_names() -> text           -- ctx.project.rename(proxy_id, hue name) where the Composer name differs
lights:accept_names() -> text              -- records name_dismissed for every current difference
lights:set_room_mapping(group_rid, room_id) -> ok, text    -- room_id nil removes the mapping
lights:map_rooms_by_name() -> text         -- exact, case-insensitive, trimmed; never overrides
lights:room_audit() -> text                -- devices whose Control4 room differs from their Hue room's mapping
lights:attention() -> text                 -- "None" when nothing
lights:room_mappings_text() -> text
lights:summary() -> text                   -- "47 on bridge, 47 imported, 2 new, 1 missing, 0 unbound, 1 deleted"
lights:picker_lights() -> { { text, value = rid }... }        -- unimported + tombstoned, re-link suggestions first
lights:picker_relink_devices() -> { { text, value = device_id }... }   -- gone + unbound entries
lights:picker_forget_devices() -> { { text, value = device_id }... }   -- every entry
lights:picker_hue_rooms() -> { { text, value = group_rid }... }        -- rooms then zones, each with its mapping
lights:picker_rooms(mode) -> { { text, value = room_id }... }   -- "Floor / Room" from ctx.project.rooms/hierarchy;
                                           -- mode "add" puts "(mapped room)" value "" first, mode "mapping" puts
                                           -- "(no mapping)" value "none" first
                                           -- Superseded (2026-10-22, build 125): "(mapped room)" has the value
                                           -- "mapped" (an empty value left Composer's Select dialog with OK
                                           -- disabled); tonumber() makes it nil, the mapping
lights:hello(rid, params)                  -- params.device_id/name/model: auto-adopt per §4; returns true when answered
lights:goodbye(params)                     -- HUE_GOODBYE: tombstone
lights:forget_request(params)              -- HUE_FORGET from a light: same as forget(device_id)
lights:on_binding_changed(binding, class, bound, other_id)   -- binding 1 false → "unbound" (then reconcile 1 s later)
```

Current (2026-10-25, build 316): `configure_all`, `resync`, `entry`, `push`,
`reconcile`, `relink`, `link_devices`, `forget`, `adopt_hue_names`,
`accept_names`, `picker_relink_devices`, `picker_forget_devices`, `hello`,
`goodbye`, `forget_request` and `on_binding_changed` are
`bridge/owner.lua`'s, which the scenes and the zone lights share (#56);
`link_devices(skip_ids)` and `room_audit(extra)` take the zone lights'
devices (`docs/zone-light-design.md` §6).

Picker values arrive as strings in the action params (`tonumber` room and
device ids); an empty list holds one entry whose value is "" and every
action refuses "" with a `Last Action` text. `driver.lua` refreshes
`Lights`, `Attention` and `Room Mappings` after every action, resync and
import; `lights.lua` saves the registry once per such batch.

### Light driver (`src/hue_light/*`)

`HUE_HELLO` carries `rid`, `device_id` (`C4:GetDeviceID()`), `name`, `model`
(persisted as `hue_name`, `hue_model` next to `hue_rid`, refreshed from each
`HUE_CONFIGURE`). `OnDriverRemovedFromProject` sends `HUE_GOODBYE { rid,
device_id }`. `HUE_FORGOTTEN` sets the forgotten `Status` text, `Online`
"Offline", `ONLINE_CHANGED false`, and drops proxy commands with that
reason. `HUE_CONFIGURE`/`HUE_STATE` received before `OnDriverLateInit` are
buffered and applied after it. New property `Hue Room` (read-only); `Hue
Light ID` shows "#12 (e0e51794…)" when `id_v1` is known. `Status` for state
"gone": "Gone from the Hue bridge since <date>; re-link or Forget" (since
1.2: "…; Link or Forget Device"). Actions:
`Adopt Hue Name` (`C4:RenameDevice(proxy_id, hue name)`; the proxy id is the
first key of `C4:GetBoundConsumerDevices(C4:GetDeviceID(), 5001)` [verified:
hardware]) and `Forget This Light` (sends `HUE_FORGET`). `driver.xml`:
`reduced_als_support` True; `SET_BRIGHTNESS_STOP` and `SET_COLOR_STOP` settle
the pending target by reporting the cached value as CHANGED.
