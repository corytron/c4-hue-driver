# Lights, rooms and scenes: lifecycle contract

**Current sections** (a section marked *archived* keeps only a pointer; its history is in the archive file [`archive/import-design-history.md`](archive/import-design-history.md)):

1. [1. Three rules](#1-three-rules)
2. [2. Scope and order](#2-scope-and-order)
3. [3. Registry v2](#3-registry-v2)
4. [4. Messages (additions to `docs/lights-design.md`)](#4-messages-additions-to-docslights-designmd)
5. [5. Resync and reconciliation](#5-resync-and-reconciliation)
6. [6. Bridge properties and actions](#6-bridge-properties-and-actions)
7. [7. Light-side changes](#7-light-side-changes)
8. [8. Picker mechanics](#8-picker-mechanics)
9. [9. Scenes (feature `scenes`, contract to be finalised after import-ui)](#9-scenes-feature-scenes-contract-to-be-finalised-after-import-ui)
10. [10. Open questions for the owner](#10-open-questions-for-the-owner) *(archived)*
11. [11. Hardware probes (dev loop unless marked Composer)](#11-hardware-probes-dev-loop-unless-marked-composer) *(archived)*
12. [12. Build split for import-ui (one writer per file)](#12-build-split-for-import-ui-one-writer-per-file) *(archived)*
13. [13. Module interfaces](#13-module-interfaces) *(archived)*


The contract for two features: **import-ui** (add lights one at a time or in
bulk into chosen Control4 rooms, with a Hue room → Control4 room mapping and
the lifecycle handling that makes later manual fixes easy) and **scenes**
(one Control4 switch per Hue scene). It condenses the three research
documents written first — `docs/edge-cases-hue.md` (the bridge side),
`docs/edge-cases-control4.md` (Director and Composer), `docs/edge-cases-ux.md`
(what is automatic, offered or forbidden) — into decisions. Where the three
disagreed, the resolution is stated and marked **[resolved]**. Everything
marked **[Q n]** is an open question in §10 with the default the text uses.

Status markers as in the research documents: [verified: …], [assumed],
[community: …]. The research documents hold the evidence; this one holds
the decisions. `docs/lights-design.md` stays the contract for what already
exists (messages, coalescer, light driver mapping); this document extends it.

**Current (2026-10-24):** both features are built and verified on the
house (2026-10-21/22; `docs/design.md`, "import-ui" and "Scenes build"),
with every §10 default as written. §9 was finalised by
`docs/scenes-design.md`, and on 2026-10-23 the scene device became a dimmer
with a broader on rule (`docs/scene-dimmer-design.md`); those spots, the
"(mapped room)" value and the development-only `Lights Report` are marked
below. The present is in `docs/status.md`.

## 1. Three rules

1. **The project is the owner's.** The driver creates, renames, binds,
   unbinds or re-points a Control4 device only from an action the owner
   clicked. `C4:AddDevice` is documented for user-initiated use only
   [verified: API 9/_0.1]; nothing in an event, a resync or a startup ever
   creates or removes a device, and nothing ever moves one (no API exists
   [verified: sweep of the API docs]).
   Superseded in part (2026-11-05, release 1.2, #334, owner's answers D6
   and D7 in `docs/simplify-actions-design.md` §1.8): creating, deleting
   and moving stay a click, but two things now happen without one. A
   rename on either side renames the other (lights, scenes, motion
   sensors; never rooms, zones or zone lights; Control4 wins when both
   changed), and a linked device whose rid is gone is re-pointed by itself
   to a new rid that carries the same radio (MAC), §6 below. Link Devices'
   adoption by remembered rid at start and at bind was already automatic.
2. **Nothing is lost by waiting.** Every detected change (new light, gone
   light, rename, room move, deleted device) is cached, counted in a bridge
   property and logged, so the owner can act on it from Composer whenever he
   likes, without the Hue-side event having to recur.
3. **The Control4 device is the identity; the Hue rid is re-pointable.**
   Programming, Advanced Lighting Scenes and Navigators reference the proxy
   id [verified: PP 64/_0]. Replacing a bulb, a bridge or a scene must never
   mean deleting a device: the registry entry keeps the device and swaps the
   rid. Each light also persists its own rid, name and model, so a lost
   bridge registry is rebuilt from the lights instead of a second import
   doubling the project.

## 2. Scope and order

| Feature | Branch | Contents |
| --- | --- | --- |
| **import-ui** | `import-ui` from `main` | Registry v2 and its states (§3); messages (§4); resync growth and reconciliation (§5); bridge properties and actions incl. `Add Light`, `Import All New Lights`, room mapping, Re-link, Forget, Link Devices, Adopt Hue Names (§6); light-side changes (§7); picker mechanics (§8); the ALS flag [Q 13]. |
| **scenes** | `scenes` from `main`, after import-ui merges | `hue_scene.c4z` switch per Hue scene; scene registry; `Add Scene` / `Add All Scenes Of Room`; `status.active` mirroring; recall options (§9). Its contract is §9 here; it reuses everything in §3–§8. (Superseded 2026-10-21: the contract became `docs/scenes-design.md`; the device is a dimmer since build 160, `docs/scene-dimmer-design.md`.) |
| Later, not now | — | Bridge replacement adoption (`replacesbridgeid`, Re-link By Name/MAC — detection and a clear message are in import-ui, automation is not. Current (2026-10-25, build 316): the detection is the identity check, `Status` "Bridge at <ip> reports ID <id>, expected <id>; nothing is sent until the address is corrected", `Pair Bridge` refuses the new bridge until `Forget Pairing` (#236, `bridge/pairing.lua:other_bridge`), and `replacesbridgeid` is not read: `hue_bridge/driver.lua:verify_identity`); smart scenes (24 h scenes; research and a draft awaiting the owner in `docs/smart-scenes-research.md`); `Push Names To Hue`; room devices (grouped_light); Composer-tree nesting (3.4.2+ only). |

Both features change `driver.xml` (new properties, actions, a new driver),
so each ends with a Composer "Update Driver" of the bridge and the light,
and scenes adds a new `hue_scene.c4z`. Lua-only steps in between go through
the dev loop as usual. (As done: Driver ▸ "Add or Update Driver or Agent…"
for all three files updates every device in place; since 2026-10-22 the
house runs release builds without the dev loop, `docs/status.md`.)

## 3. Registry v2

Persisted on the bridge under `hue_lights` as today, keyed by rid; existing
v1 entries `{device_id, proxy_id, name, model, caps}` are upgraded in place
at late init (missing fields filled from the next resync; `state = "linked"`).

```
hue_lights[rid] = {
  device_id, proxy_id,            -- today; proxy id from AddDevice's info or
                                  -- GetBoundConsumerDevices(device_id, 5001), never derived
  name, device_name, model, caps, -- today + the Hue device's name (what the Hue app shows)
  device_rid, mac_address,        -- owner device; zigbee_connectivity.mac_address (recovery key)
  service_id, id_v1,              -- multi-light devices; "#12" for list labels
  hue_room_rid, hue_room,         -- derived at every resync/room event; the label is kept so the
                                  -- startup HUE_CONFIGURE can carry it before any GET
  state,                          -- "linked" | "gone" | "unbound" | "tombstone"
  gone_since, unbound_since,      -- os.time() when the state was entered
  created_room_id, created_at,    -- where and when AddDevice put it
  name_dismissed,                 -- the Hue name the owner accepted differing from [Q 10]
}
hue_rooms[group_rid] = { c4_room_id, c4_room_name, hue_name, type = "room"|"zone" }
hue_tombstones[rid] = { name, device_name, deleted_at }   -- see "tombstone" below
hue_rooms_automapped = "done"     -- the one-time Map Rooms By Name of [Q 5] has run
```

Current (2026-10-25, build 316): these entry fields are the registry's
schema (`lights.ENTRY_FIELDS` with `registry.OWN_FIELDS`): any other
persisted field is dropped at load (#48 R9), and a refresh after a full GET
clears `device_name`, `model`, `device_rid`, `mac_address`, `service_id` and
`id_v1` once the bridge no longer supplies them (`lights.REFRESH_CLEARS`,
`bridge/owner.lua:refresh_fields`, #56).

States and what moves an entry between them:

| State | Meaning | Entered by | Shown as |
| --- | --- | --- | --- |
| `linked` | device exists, bound, rid on the bridge | import, `Add Light`, Re-link, Link Devices, auto-adopt | light `Status`: "Desk Lamp (Hue white and color ambiance)" |
| `gone` | device exists, rid no longer on the bridge | a light `delete` event [Q 11] or a full successful GET without the rid | light `Status`: "Gone from the Hue bridge since <date>; re-link or Forget"; `ONLINE_CHANGED false`; bridge `Lights` counts it as missing |
| `unbound` | device exists but is not bound to this bridge | startup reconcile (`GetBoundConsumerDevices` lacks the id while `GetDevices` still returns it) or `OnBindingChanged(false)` | bridge `Lights`: "1 unbound device"; the light shows its existing "Not bound to a Hue Bridge" |
| `tombstone` | the device was deleted in Composer | `HUE_GOODBYE`, or reconcile finds the id in neither the bound set nor `GetDevices` | moved to `hue_tombstones`; the rid is listed in `Add Light` as "Desk Lamp #12 (deleted from Composer <date>)" |

Current (2026-10-25, build 316): `gone` is also entered at the device's
hello when a full GET of this run lacks its rid, and when an AddDevice
answers for a light deleted in Hue meanwhile (#48 R6;
`bridge/owner.lua:answer_device`, `added`). An `unbound` entry is counted in
`Lights` ("…, 1 unbound, …") and named in `Attention` ("1 unbound device:
Desk Lamp #12 (device 1036) (bind it to this bridge in Composer, or Forget
Light)"; `owner:attention_items`).

**[resolved]** The UX document auto-forgets a deleted device's entry; the
Control4 document keeps a tombstone so an import never silently re-creates
what the owner deleted; the Hue document calls it `unbound`. The contract
does all three in order: the entry leaves `hue_lights` (so Re-link and
Forget targets stay clean), a tombstone remembers it, **`Import All New
Lights` skips tombstoned rids** and lists them, and only `Add Light` (a
deliberate single add) re-creates such a light, which clears the tombstone
[Q 4].

A `gone` entry is never dropped on its own: a bulb deleted by mistake in the
Hue app is re-added in minutes with a new rid [assumed: UUIDs are minted per
device record], and its programming must survive. `Re-link` (swap the rid,
keep everything else) and `Forget` are the exits.

## 4. Messages (additions to `docs/lights-design.md`)

| Command | Direction | Params | When |
| --- | --- | --- | --- |
| `HUE_HELLO` | light → bridge | `rid`, **`device_id`** (new), `name`, `model` (the light's persisted copies) | as today; `device_id` lets the bridge adopt a bound light whose rid the registry lacks |
| `HUE_GOODBYE` | light → bridge | `rid`, `device_id` | from the light's `OnDriverRemovedFromProject` [verified: API 22/_26; assumed `SendToDevice` works there — probe 2]. Verified 2026-10-21 (`docs/design.md`, "Composer Pro 3.4.2 UI"): the goodbye reaches the bridge, tombstone written, before Director's own notices |
| `HUE_FORGET` | light → bridge | `rid`, `device_id` | from the light's `Forget This Light` action; the bridge runs Forget for that entry and answers `HUE_FORGOTTEN` |
| `HUE_FORGOTTEN` | bridge → light | `rid`, `name` | after `Forget`; the light shows "Forgotten by the bridge (was Hue light Desk Lamp #12). Delete this device in Composer, or bind it again and use Link Devices" and drops proxy commands |
| `HUE_CONFIGURE` | bridge → light | as today **plus `hue_room`** (Hue room name or ""), **`id_v1`**, **`state`** ("linked"/"gone") | as today, and after every room or state change. As built: `state` goes only as "gone" (with `gone_since`), absent while linked |
| `HUE_STATE`, `HUE_SET`, `DEV_RELOAD` | — | unchanged | — |

Current (2026-10-25, build 316): the names the bridge sends are display
names (`util.display_name`: control characters removed, trimmed, at most
100 characters; #217): `HUE_CONFIGURE` `name`, `model` and `hue_room`, and
`HUE_FORGOTTEN` `name` (`bridge/lights.lua:configure_params`,
`bridge/owner.lua:forget`). The registry keeps Hue's own.

Early messages: a `HUE_HELLO` that reaches the bridge before its registry is
loaded is queued and answered after `configure_all` (today it is lost and
only `configure_all` saves it) [verified: hardware log "HUE_HELLO from
unregistered light" × 47 after every bridge reload]. A `HUE_CONFIGURE` or
`HUE_STATE` that reaches a light before its `OnDriverLateInit` is buffered
and applied after it (`UpdateProperty`/`SendToProxy` are unsafe before late
init [verified: API 22/_25.2]).

Current (2026-10-25, build 316): the driver keeps up to 200 `HUE_HELLO` and
`HUE_SCENE_HELLO` that arrive before its late init and drops any other
message then (`hue_bridge/driver.lua:replay_early_commands`); a module keeps
the hellos that arrive before its `load()` and answers them in
`configure_all`, at most 200 for the lights and the zone lights
(`bridge/owner.lua:hello`, `EARLY_HELLOS_MAX`).

Auto-adopt **[resolved, Q 3]**: on `HUE_HELLO` with a rid the registry
lacks, a `device_id`, and no other entry holding that rid: register
`{device_id, name, model, state="linked"}` and complete it from the model at
the next resync; log "adopted Desk Lamp (device 2043) from its own
persisted rid". Two devices claiming one rid: neither is adopted and
`Attention` names both. All three documents agree this is automatic: the
device itself is the evidence and nothing in the project changes.

Current (2026-10-25, build 316): as [Q 3] says, the device must be in the
bridge's bound list (an unknown list adopts nothing, #48); the hello's
`name` and `model` count only as strings (#48 R11), and a rid that this
run's full GET lacks is adopted as `gone` (`bridge/owner.lua:hello`,
`adopt`).

## 5. Resync and reconciliation

The resync after every stream (re)connect grows from `/light`, `/device`,
`/zigbee_connectivity` to also `/room`, `/zone`, `/bridge_home` and (for
scenes) `/scene`. Probe 8 measures the single `GET /clip/v2/resource`
[verified: CLIP API list] against seven serial GETs; the coordinator picks
whichever stays under about two seconds on the house bridge. Decided
2026-10-21: serial GETs, never the single one (588 KB); the lights' six,
then the scenes' `/scene`, `/smart_scene` and, since the keypad feature,
`/grouped_light` (`docs/design.md`, "Project APIs").

Reconciliation runs after every resync, before the per-light `HUE_STATE`
fan-out, in this order:

1. **Project side** (cheap, two calls): `GetBoundConsumerDevices(bridge, 1)`
   and `GetDevices({C4iNames="hue_light.c4z"})` [verified: API 32/_3, 22/_9].
   Entry id bound → fine; present but not bound → `unbound`; absent from both
   → tombstone. A failed or empty `GetDevices` means "unknown", never
   "deleted" [assumed: semantics of a deleted id — probe 2].
   Current (2026-10-25, build 316): `GetBoundConsumerDevices` answers nil
   when nothing is bound (verified 2026-10-25, `docs/design.md`, "Hardware
   facts of the 2026-10-25 dev pass"): one nil is unknown and changes
   nothing, a second nil at least 5 s later means nothing is bound
   (`bridge/project.lua:bound_set`, `NIL_CONFIRM_S`). Entries an add or an
   import has just created wait for the next reconcile (#48;
   `bridge/registry.lua:reconcile`, `skip`).
2. **Lights**: registry rid absent from `/light` → `gone` (+ `ONLINE_CHANGED
   false`); back again → `linked`; rid on the bridge with no entry and no
   tombstone → the `Add Light` list, with a hint when a `gone` entry has the
   same `mac_address` or the same name ("looks like Hallway Lamp; re-link?").
3. **Rooms**: device → room from `room.children` (devices), light → zones
   from `zone.children` (lights) [verified: Core Concepts]; refresh
   `hue_room_rid`, every mapping's `hue_name`, and each light's `Hue Room`
   through `HUE_CONFIGURE`. Compare each linked device's Control4 room
   (`GetDevices` → `roomId`) with the room its Hue room maps to; mismatches
   feed `Room Audit`, nothing else.
4. **Scenes** (feature scenes): §9.
5. Rebuild `Attention`, `Lights`, `Room Mappings` and every picker list; then
   the `HUE_STATE` fan-out as today.

Stream events keep doing what they do today (per-light state, names), plus:
`add` of a light → cache + `Add Light` list + `Attention`; `delete` of a
light → `gone` [Q 11]; room/zone `update` → step 3 for the affected rooms.
Every handler is idempotent and resolves owners through the cache, because
`delete` items carry only id and type [community: aiohue] and item order
within a container is undocumented.

The bridge also gets `OnBindingChanged` (log all five params; a `false` for
binding 1 marks the entry `unbound` and re-enumerates one second later, as
the SDK sample does [verified: sample idc_controller]) and
`OnBindingValidate` accepting only `HUE_BRIDGE` [verified: API 32/_26].
Current (2026-10-25, build 316): the five params are logged in Debug Mode
only; a burst of changes gets one reconcile a second later, and one more
6 s after that when the bound list answered nil
(`hue_bridge/driver.lua:OnBindingChanged`, `confirm_unbound_later`).

## 6. Bridge properties and actions

Read-only properties:

| Property | Contents | Empty |
| --- | --- | --- |
| `Lights` (exists) | "47 on bridge, 47 imported, 2 new, 1 missing, 0 unbound, 1 deleted" | "0 imported" |
| `Attention` (new) | up to six items joined with "; ": new lights, missing lights, unbound devices, name differences [Q 10], broken mappings, offline > 24 h [Q 8]. As built: one item per kind, plus one per light two devices claim and then the scenes' items, each naming three at most and then "+N more"; a rename in Composer refreshes it within seconds (`OnItemNameChanged`) | "None" |
| `Last Action` (new) | result of the last click: "Added Porch to Outdoor (device 2051)", "Not added: pick a light first" | "" |
| `Room Mappings` (new) | "Hall → Hall; Kitchen → Kitchen; Office → (Control4 room gone); Porch → (unmapped); Downstairs (zone) → Living Room" | "None; use Map Rooms By Name" |
| `Room Mappings` (since 2026-10-24) | A `DYNAMIC_LIST` (Composer clips a value at about 75 characters): the row shows "5 Hue rooms and zones; 1 unmapped (open the list to read)", the drop-down one "Hue → Control4" line per group; a pick snaps back to the summary | "None; use Map Rooms By Name" |

Current (2026-10-25, build 316): `Lights` is a `DYNAMIC_LIST` like
`Room Mappings`: the row shows the summary, the drop-down one "<Hue room>:
<light>" line per light with its state (`bridge/lights.lua:list_items`).
`Attention` starts with the TLS check's item when that check failed and
ends with the zone lights' items (`hue_bridge/driver.lua:attention_text`). A
long `Last Action` continues on `Last Action (2)` to `(6)`, word-wrapped at
72 characters, unused rows hidden (`last_action`).

Current (2026-11-05, release 1.2, #334): `Attention` wraps the same way,
on `Attention (2)` to `(6)`; a text longer than six rows ends in "… (Lua
output)" and is logged in full whatever Debug Mode says, as Last Action's
overflow is (`show_attention`, `log.always`; #334 §4 finding 1). Since the
third wave of 1.2 the bridge's own items come after the TLS items and
before the modules' (`away.items`): the paired bridge away an hour
("missing" once mDNS and the sweep found it nowhere, else "not answering
at <ip>"), the stream down an hour while the bridge answers, the paired
bridge heard elsewhere than at a typed address, and for 24 h a move the
follow-up made. A new light or motion sensor with a re-link hint is an
item of its own, "N new light(s) on the bridge may be a replacement /
replacements: … (Link Device)", since Import All New skips it; the plain
item lists only the others and ends "(Import All New or Add From Hue)",
for sensors too (areas "(Add From Hue)"; §4 finding 8). `Room Mappings` lines end in how each was
made, " (by name)", " (by hand)", " (before 1.2)", or read "(no mapping,
by hand)", "(unmapped)" or "(unmapped; Control4 room <x> matches)"; the
row reads "None yet (Set Room Mapping makes one)" while no group is cached
and no mapping exists. The `Lights`, `Scenes`, `Zone Lights` and `Motion
Sensors` lines of a linked device in another Control4 room than its Hue
room or zone maps to end in " (in <room> instead of <mapped room>)", or "
(in <room>; mapped room gone)" (`owner:room_marks`).

Actions (all plain `LUA_ACTION`s; the two with pickers carry
`CUSTOM_SELECT` params, §8):

| Action | Params | Does |
| --- | --- | --- |
| `Add Light` | `Light` (unimported + tombstoned rids), `Room` (Control4 rooms, default "(mapped room)") | one `AddDevice` into the chosen room; mapping only pre-selects [Q 9]; clears a tombstone |
| `Import All New Lights` (renames `Import Lights`) | — | every unimported, non-tombstoned rid into its mapped room; **skips** lights whose Hue room is unmapped and lists them in `Last Action` [Q 1]; since #344 (2026-11-05) also **skips** a light that looks like the replacement of a gone or unbound device (`relink_hint`: same MAC, else same name) and lists it for Re-link; idempotent by rid; never renames, moves or rebinds |
| `Re-link Device To Light` | `Device` (gone + unbound entries), `Light` (unimported rids) | swaps the rid in the entry; `HUE_CONFIGURE` with the new caps; device, name, room, bindings, programming untouched |
| `Link Devices` | — | adopts bound `hue_light` devices the registry lacks: by the rid they announce, else by exact unique name; reports each |
| `Forget Light` | `Device` (any entry) | removes the entry, `C4:Unbind(device, 1)` [verified: API 9/_19], sends `HUE_FORGOTTEN`; the device stays for the owner to delete; the rid returns to `Add Light` |
| `Adopt Hue Names` | — | `C4:RenameDevice(proxy_id, hue name)` for every linked device whose Composer name differs [verified: API 22/_32]; lists the renames |
| `Accept Names As They Are` | — | records `name_dismissed` for every current difference [Q 10] |
| `Set Room Mapping` | `Hue Room` (rooms, then zones), `Room` (Control4 rooms + "(no mapping)") | writes `hue_rooms` |
| `Map Rooms By Name` | — | exact, case-insensitive, trimmed matches only; never overrides; reports [Q 5] |
| `Room Audit` | — | lists every linked device whose Control4 room differs from its Hue room's mapping: "Desk Lamp is in Hall; Hue says Office → drag it to Office in Composer if you want it there" [Q 12] |
| `Lights Report` (exists) | — | now also prints state, Hue room, MAC and tombstones. Superseded (2026-10-22): development builds only; it is not in `driver.xml` and release builds drop the handler with the other diagnostics (`docs/code-analysis-2026-10-22.md`, item 10) |

Everything a click does is also a log line; a click during an import or a
resync is refused with "Busy: importing; try again in a moment"; empty
pickers hold one explanatory entry that the action rejects into `Last
Action`.

Current (2026-11-05, release 1.2, #334): the bridge's 29 actions became 9
(`docs/simplify-actions-design.md` §1.2 and §3.3; the old command strings
stay hidden aliases until 2.0). The rows of this contract that change:
Current (2026-11-13, #478): ten since 1.5, which added Hue Automations
(#280, `docs/hue-automation-audit-design.md` D20).
Current (2.0, #514, 2026-11-14): as announced, 2.0 removes those hidden
aliases; the old command strings no longer answer.

| Action (1.2) | Params | Does |
| --- | --- | --- |
| `Import All New` (replaces `Import All New Lights` and `Import All New Motion Sensors`) | — | the lights' import as above (fresh GET, mapped rooms only, tombstones skipped, likely replacements skipped and listed for Link Device), then the motion sensors' import (never MotionAware areas); each runs the automatic re-link below first, so a light or sensor it re-linked is no longer new: not added, and named in its part, "…; re-linked 1 by radio: Garage White", the re-link writing no `Last Action` of its own (contract §3.2, §4 finding 10); one `Last Action`, "<lights' part> \| Motion: <motion part>"; idempotent by rid; never renames, moves or rebinds |
| `Add From Hue` (replaces `Add Light`, `Add Zone Light`, `Add Scene`, `Add All Scenes Of Room`, `Add Motion Sensor`, `Add Motion Area`) | `What` (a CUSTOM_SELECT with folders: `f:lights`, `f:groups`, `f:scenes`, `f:scenes:<group_rid>`, `f:motion`; leaves `light:<rid>`, `group:<rid>`, `scene:<rid>`, `sensor:<rid>`, `area:<rid>`, `all:lights`, `all:motion`), `Room` (as `Add Light`'s) | routes the pick to the module that owned the old action, with its texts, refusals and guards; a single pick goes into `Room` (empty = "(mapped room)"); `all:lights`, `all:motion` and a picked `f:scenes:<group_rid>` (all scenes of that room or zone) use the mappings; single selection only (verified on OS 3.4.2, contract §2.3); clears a tombstone as `Add Light` did |
| automatic re-link by MAC (part of `Re-link Device To Light`'s job; D7) | — (no click) | on every lights or motion registry refresh: a new rid whose MAC equals that of exactly one gone device of the same kind (gone = linked, rid absent from the last successful full read; never a tombstoned or forgotten one) is re-pointed to it as `Re-link Device To Light` did, `Last Action` (at a refresh or a stream event; inside Import All New the import's result names it) "Re-linked Desk Lamp to its bulb (same radio, new Hue id)" ("… to its sensor …" for a motion sensor; a bridge reset: one summary, "Re-linked 47 devices by radio: Lamp 1, Lamp 2, Lamp 3 +44 more"; also when a new light or sensor appears on the event stream), and the Hue thing takes the Composer name (names research N16); several candidates, a multi-light device whose position does not decide, or a new rid that has a device already stay suggestions in `Link Device`; scenes, zone lights and MotionAware areas have no MAC and are only suggested (contract §3.2, M1 to M9) |

`Link Device` (`Device`, `To`) replaces the four Re-link actions and Link
Devices: its `Device` list holds the gone and unbound devices by kind,
each with an unambiguous suggestion appended, naming the Hue thing and the
reason once (§4 finding 5): "Lamp 5 (device 1213, gone since 10-22) →
Lamp 5 [Bedroom] #9 (suggested: same name in the same Hue room)", the
reasons "same radio", "same name in the same Hue room", "same name in the
same group" (scenes) and "same name" (zone lights), " (suggested)" alone
without one; and a first row,
"dev:suggested" ("Every device with a suggested match (<n>)", or "Every
bound device the bridge does not know yet, by its own id or name" with
none), that applies every suggestion and then runs Link Devices' adoption
of bound devices the registry lacks (by announced rid, else by exact
unique name); a bare device has no row of its own. Name suggestions need
the same name in the same Hue room (lights, motion) or group (scenes),
the same one being the same rid or, failing that, the same label
(`owner.same_group`, §4 finding 9: after a bridge reset every room has a
new rid; a room and a zone of one name stay apart); zone lights are
suggested a gone device's zone or room of the same name and type. Every
folder of Add From Hue's What, Link Device's Device and To and Forget
Device's Device starts with a labelled row of ours, "Back to all folders"
(value `f:top`, read as the top) or "Back to Scenes" from a room's scene
folder, beside Composer's own Back link, which answers only a double-click
on its word (§4 finding 14). `Forget Device` (`Device`, `Confirm`) replaces the
Forget actions of the bridge and the devices; `Resolve Names` replaces
Adopt Hue Names and Accept Names As They Are; Map Rooms By Name and Room
Audit run by themselves: a group the driver has not seen before is mapped
by exact unique name (never over a mapping, a hand choice, one made before
1.2 or a removed one; a fresh installation maps at its first read, the
update from a build that ran Map Rooms By Name maps nothing and records
every group as seen), a by-name mapping whose Control4 room was deleted is
re-pointed to the one room of that name after a full read, and `Last
Action` names what was mapped ("Mapped …", "Re-mapped by name (the Control4
room was deleted): …", each followed by the ambiguous names when there are
any); a pass that maps nothing writes no `Last Action`, only the log line
"lights: rooms: not mapped, the name is ambiguous (Set Room Mapping): …"
(§4 finding 11); Room Audit is the mark on the list rows
above. The manual's chapter 13 has the full table of where every action
went.

Current (2026-10-25, build 316): `Link Devices`, `Adopt Hue Names` and
`Accept Names As They Are` run for the lights, the scenes and the zone
lights in one click, through the shared code
(`bridge/owner.lua:link_devices`, `adopt_hue_names`, `accept_names`). Names
are compared as display names: the name match trimmed and case-insensitive
(`util.name_key`), and Adopt Hue Names renames to the display name of the
Hue name, which Accept Names As They Are records (#217;
`owner:name_differences`).

Rooms come from `C4:GetDevicesByC4iName("roomdevice.c4i")` → `{[roomId] =
name}` [verified: Control4's own `lib.lua` uses it; undocumented in the API]
with floor names from `C4:GetProjectHierarchy()` [verified: API 22/_15;
its `type` strings are undocumented — probe 4]. Labels: "Floor / Room",
room id appended when two rooms share a name.

## 7. Light-side changes

- Persist `hue_name` and `hue_model` next to `hue_rid`; send them in
  `HUE_HELLO` with `device_id = C4:GetDeviceID()`.
- `OnDriverRemovedFromProject` → `HUE_GOODBYE`.
- Buffer `HUE_CONFIGURE`/`HUE_STATE` until late init.
- New read-only property `Hue Room`; `Status` texts for `gone` and
  forgotten; `Hue Light ID` shows "#12 (rid…)" when `id_v1` is known.
- Actions `Adopt Hue Name` (rename this device's proxy to the Hue name) and
  `Forget This Light` (asks the bridge to Forget it). Gone since 1.2
  (#334): a Hue Light has no actions; the names sync by themselves and the
  bridge's `Forget Device` releases it.
- **ALS** [Q 13]: `reduced_als_support = True` in `driver.xml` plus
  `SET_BRIGHTNESS_STOP` / `SET_COLOR_STOP` handlers (stop = settle the pending
  target at the light's current reported value) [verified: PP 63/22]. Both
  flags were False before this feature, which kept every Hue light out of
  Advanced Lighting Scenes; `reduced_als_support` is True since, in the
  light and the scene driver.
- Names: the Control4 name is set once at creation and then belongs to the
  owner; no rename ever happens from an event. The creation name is the Hue
  **device** name for single-light devices (the Hue app shows the device
  name; `light.metadata` is deprecated in the reference [community:
  openhue]) and the light's own name for multi-light devices.
  Current (2026-10-25, build 316): also the light's own name when the
  device name has nothing to show; AddDevice gets the `util.display_name`
  of it, or "Hue light" when nothing of it can be shown
  (`bridge/lights.lua:creation_name`, `bridge/owner.lua:new_device_name`;
  #217).

## 8. Picker mechanics

**[resolved]** The UX document proposed `DYNAMIC_LIST` properties plus
plain actions (comma-delimited, not persisted, three clicks per add); the
Control4 document proposed `CUSTOM_SELECT` action parameters. The
Fundamentals say `CUSTOM_SELECT` "is available for both actions and
commands", that the List type works on operating systems before 4.0.0 and
that only Search and Filter are "inconsistent" there [verified: FUND 12.3
Overview]. The contract therefore uses **`CUSTOM_SELECT` List params** on
`Add Light`, `Re-link Device To Light`, `Forget Light` and `Set Room
Mapping`: one click opens a dialog with the dropdowns, which is the
behaviour the owner described from the original Hue driver. Each list is
built on demand by the named Lua function from the last resync (no
persistence problem, no comma problem); entries are `{text, value}` pairs
where `value` is the rid or room id and `text` is "Porch [Outdoor] #53" /
"Ground / Kitchen". Composer 3.x rendering is confirmed once on the first
dev build with the new `driver.xml` (probe 7; confirmed 2026-10-21,
`docs/design.md`, "Composer Pro 3.4.2 UI"); the fallback, if it renders
badly, is the `DYNAMIC_LIST` scheme from `docs/edge-cases-ux.md` §6, which
the same list-building functions can feed.

## 9. Scenes (feature `scenes`, contract to be finalised after import-ui)

Superseded (2026-10-21): finalised as `docs/scenes-design.md` (`Add Scene`
has a Scene picker and a Room picker); the device and its state changed
again on 2026-10-23 (`docs/scene-dimmer-design.md`). The bullets below are
the original plan.

- One **`hue_scene.c4z`** per scene: a `light_v2` switch (`<dimmer>False`),
  consumer binding 1 `HUE_BRIDGE` like a light, never a flipped `hue_light`
  (a driver must not change its proxy type across updates [verified: FUND
  14/_2]). Registry `hue_scenes[rid] = {device_id, proxy_id, name,
  group_rid, group_name, group_type, recall_as, state, …}` with the same
  states as lights. Superseded (2026-10-23): a dimmer since build 160; see
  `docs/scene-dimmer-design.md`, Behaviour.
- Created only by `Add Scene` (`Hue Room` picker then `Scene` picker) or
  `Add All Scenes Of Room`; placed in the mapped room unless `Room` is
  chosen. Hue creates about seven default scenes per room, so nothing is
  auto-created. Room scene device name `<Scene>` [Q 2]; zone scenes
  `<Zone> <Scene>`.
- ON = `PUT /clip/v2/resource/scene/<rid> {"recall":{"action":"active"}}`
  (`active` honours `auto_dynamic`; per-device `Recall As` chooses
  `active`/`static`/`dynamic_palette`) [community: openhue/aiohue; PUT exists
  verified: CLIP API list] [Q 7]. OFF = the scene's group `grouped_light`
  off, coalesced per group (1/s limit) [Q 6]. (As built, the group queue
  enforces no 1/s limit; `docs/scenes-design.md` §1, OFF.
  Current (2026-10-25, build 316): it does since the zone lights, one PUT a
  second with a burst of three; `hue_bridge/driver.lua:new_group_queue`,
  `docs/zone-light-design.md` Decision 9.)
- State: ON while `status.active` is `static`/`dynamic_palette`, OFF when
  `inactive`, from `scene` stream items (seen on hardware inside a
  grouped_light container [verified: hardware 2026-10-21]) and from `/scene`
  in every resync; one forum post claims no event for app recalls, so probe 10
  tests app, Hue-dimmer and API triggers. Superseded (2026-10-23): on from
  any activation until the group turns off, another scene of the group
  becomes active or the device turns it off (the on rule); the level is the
  group's brightness; see `docs/scene-dimmer-design.md`, Behaviour.
- A scene deleted in Hue keeps its device: `Status` explains, ON logs and
  reports OFF at once, `Re-link Scene` and `Forget` are offered. Smart scenes
  are not in v1 (listed in the log only).

## 10. Open questions for the owner

Moved to the archive (history, not current): [10. Open questions for the owner](archive/import-design-history.md#10-open-questions-for-the-owner).

## 11. Hardware probes (dev loop unless marked Composer)

Moved to the archive (history, not current): [11. Hardware probes (dev loop unless marked Composer)](archive/import-design-history.md#11-hardware-probes-dev-loop-unless-marked-composer).

## 12. Build split for import-ui (one writer per file)

Moved to the archive (history, not current): [12. Build split for import-ui (one writer per file)](archive/import-design-history.md#12-build-split-for-import-ui-one-writer-per-file).

## 13. Module interfaces

Moved to the archive (history, not current): [13. Module interfaces](archive/import-design-history.md#13-module-interfaces).
