# offline-design: history

Sections moved out of [`offline-design.md`](../offline-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 1. Findings

### 1.1 Control4

| # | Fact | Source |
|---|---|---|
| C1 | The light_v2 proxy starts every device online, for older drivers that never reported. The driver reports changes with `ONLINE_CHANGED { STATE }`. While a light is offline its UI functions are disabled. | [verified: `docs-driverworks-proxyprotocol-lightv2/source/includes/35_Light_v2_protocol_notifications.5_Light_v2_protocol_notifications/_15-ONLINECHANGED.md`] |
| C2 | `GET_SETUP`'s sample answer lists `ONLINE_CHANGED` among the setup values. | [verified: `docs-driverworks-proxyprotocol-lightv2/source/includes/10_light_v2_commands/_16.5-GETSETUP.md:28`] |
| C3 | Fundamentals, dropped connections: a driver should notice that its connection is down (a heartbeat or poll, then a forced reconnect), and handle commands sent meanwhile. A command sent while the device is unavailable fails, and may need to be sent again. The sample polls every 5 s and reconnects after three missed answers. It names no time after which a device counts as offline. | [verified: `docs-driverworks-fundamentals/source/includes/23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md`] |
| C4 | The motion driver's proxy is `contactsingle_motionsensor` (`src/hue_motion/driver.xml:150`). The contact proxy's notifications are `CLOSED`, `OPENED`, `STATE_CLOSED` and `STATE_OPENED` only, so it has **no online mechanism**. The motion driver's own `Online` variable, row and Offline/Online events (ids 5 and 6) are the only ones. | [verified: `docs-driverworks-proxyprotocol/source/includes/112_non_proxy_device_contacts_notifications/` lists those four files; `docs/motion-design.md:76,94-95`] |
| C5 | `C4:SendToDevice` returns nothing and gives no confirmation that the message arrived. Whether it runs the receiver's `ExecuteCommand` before it returns is not documented. | [verified: `docs-driverworks-api/source/includes/32_serial_network_device/_19-SendToDevice.md`]; synchronicity [assumed: unknown] |
| C6 | Static capability changes need a controller reboot on OS 3.4.2. Lua-only changes take effect at once. | [verified: `docs/c4-lighting-guidelines.md` L82; project rules] |

### 1.2 What "unreachable" means in the code today

The bridge driver measures the outage in `src/hue_bridge/bridge/away.lua`.
The fields live in the driver's `state` table (`src/hue_bridge/driver.lua:87-93`).

| Signal | When it is set | When it ends | Source |
|---|---|---|---|
| `stream_down_ms` | Any stream status that is not "Connected since…", including deliberate stops. | The next connect's tier decision. | [verified: `away.lua:215-240`, `:242-257`] |
| A drop of a running stream | `stream_status` sees `was_up` and `stream:running()`. That arms the identity check after `CHECK_S` = 60 s. | — | [verified: `away.lua:225-228`, `:78`] |
| Identity check | Runs at start, at an address change, and 60 s after a drop. It is a keyless `GET /api/0/config`. Until it passes, `identity_ok ~= true` and `bridge_request` refuses every keyed request with "bridge identity not verified yet". A failure is retried every 30 s. | Passing calls `away:answered(ip)`. | [verified: `identity.lua:157-233`, `:54`; `driver.lua:387-395`] |
| `unreachable_ms`, `away_ms` | The identity check found nothing answering (`away:unreachable`), or another bridge at the address (`away:other_bridge`, `away_ms` only). | `away:answered`. | [verified: `away.lua:162-204`] |
| Address follow-up | `want_find` once `unreachable_ms` is 300 s old (`FIND_AFTER_S`), at the last good address only. | — | [verified: `away.lua:76`, `:198-200`] |
| `key_rejected` | A 401/403 on the stream, or one confirmed by a keyed `GET /clip/v2/resource/bridge`. Stops the stream. The background re-check runs at 5 min, 15 min, 1 h, then hourly. | Pair Bridge, an address change, a re-check or connection check that the bridge accepts. | [verified: `driver.lua:340-385`, `:1161-1210`] |
| TLS `not_pinned`, unsupported model | `identity_ok = false` or `tls_verdict = "not_pinned"`: nothing keyed goes out. | The next start or address change. | [verified: `identity.lua:115-150`, `:186-197`] |
| Attention | Bridge away or missing an hour; stream down an hour while the bridge answers. | When the cause ends. | [verified: `away.lua:122-160`, `:67`] |

Facts about how fast an outage is noticed:

- **Request timeouts.** Every `C4:url` request has a 5 s connect timeout and
  a 15 s total timeout. [verified: `src/hue_bridge/bridge/http.lua:26-27`]
- **Silence.** The bridge sends no keepalive on the stream. A connection
  whose far end died without closing it is noticed only by the silence
  watchdog: 600 s by default, 60–3600 s. TCP keepalive would take about 2 h.
  [verified: `docs/design.md:312`, `docs/raw-stream-design.md:320-324`,
  `stream.lua:64`, `netstream.lua:129`]
- **Bridge restart.** A bridge that restarts closes the stream, which
  reconnects with a backoff of 1 to 60 s.
  [verified: `docs/edge-cases-hue.md:108`, `stream.lua:65-66`]
- **Motion.** The motion module has its own grace: 60 s after the stream
  goes down, every motion device says "Bridge not answering since 14:02;
  motion not current". Online is left alone ("about the sensor, not the
  bridge"). [verified: `bridge/motion.lua:156`, `:989`, `:1339-1352`;
  `docs/edge-cases-motion.md:253,280`]

### 1.3 How the bridge talks to devices

- **Messages.** Bridge → light: `HUE_CONFIGURE`, `HUE_STATE`,
  `HUE_FORGOTTEN`. Bridge → scene: `HUE_SCENE_CONFIGURE`, `HUE_SCENE_STATE`,
  `HUE_SCENE_GROUP`, `HUE_SCENE_FORGOTTEN`. Bridge → motion:
  `HUE_MOTION_CONFIGURE`, `HUE_MOTION_STATE`, `HUE_MOTION_FORGOTTEN`.
  Devices → bridge: the `*_HELLO`, `*_GOODBYE`, `*_FORGET` messages, plus
  `HUE_SET`, `HUE_DIM` and the scene commands. No message today carries the
  bridge's own state. [verified: `grep '"HUE_[A-Z_]*"' src`;
  `docs/lights-design.md:42-49`; `docs/scenes-design.md:54`]
- **Unknown commands.** `common/dispatch.lua` routes `ExecuteCommand` by
  name, so a device driver of an older build ignores a message it does not
  know. [verified: `src/common/dispatch.lua:36-46`]
- **Shared plumbing.** All three device drivers build on
  `common/device.lua` (`device.new`, `after_late_init`). Every `src/common/`
  file ships in every `.c4z`. [verified: `src/hue_motion/driver.lua:187-196`;
  `tools/build.sh:103`]
- **Device ids.** `zone_lights:device_ids()` and `motion:device_ids()`
  return `{ [device_id] = true }`. The lights and scenes registries hold
  `device_id` per entry. [verified: `zone_lights.lua:245`, `motion.lua:464`,
  `owner.lua:434-443`]

### 1.4 Commands and what the tile shows today

- **Hue Light, zone and room lights**:
  - The device sends `HUE_SET`/`HUE_DIM` with `C4:SendToDevice`. Its
    `send()` fails only when no bridge is bound.
  - After a send that "succeeds", `arm()` starts a fallback at the ramp plus
    `FALLBACK_MS` = 1000 ms. If no `HUE_STATE` has confirmed by then, the
    target goes into the cache and out as `CHANGED`.
  - With the bridge gone, the tile therefore shows the requested level a
    second after the ramp. This is L87's complaint.
  - #421 D10 holds back reports during a ramp until the ramp ends.
  - [verified: `src/hue_light/driver.lua:23-25`, `:415-439`, `:606-648`;
    `docs/tap-stop-design.md`]
- **Bridge queue** (`bridge/commands.lua`):
  - The queue debounces 80 ms. `set()` always arms a timer, so `flush()`
    runs from a timer or from a previous PUT's `done()`, never inside the
    device's own message.
  - A PUT that fails with a transport error, 429 or 5xx is retried for up to
    30 s after the last change, then dropped (L89, #43). Other 4xx answers
    are dropped at once. So are the final refusals ("not paired",
    "key rejected", "TLS check failed").
  - "bridge identity not verified yet" carries no HTTP code, so it is
    retried.
  - **The device is never told about a failure.**
  - [verified: `commands.lua:25-36`, `:49-58`, `:354-376`, `:476-536`]
- **Scenes**:
  - A recall is one PUT without a retry. On failure, the bridge sends
    `HUE_SCENE_STATE` with the current status, `reason = "recall"`.
  - The scene device's own fallback (2000 ms) may already have assumed the
    recall. A synchronous refusal (identity not verified) answers inside the
    `HUE_SCENE_RECALL` handler.
  - OFF goes through the grouped_light queue. The bridge reports "inactive"
    at once, before the PUT.
  - Level moves also use the grouped_light queue. Their failures are not
    reported.
  - [verified: `bridge/scenes.lua:1661-1685`, `:1870-1887`, `:1981-2024`;
    `src/hue_scene/driver.lua:29`, `:34`]
- **The manuals say so.** The light manual states the current behaviour, as
  do the bridge manual's "When the bridge is offline" and the scene manual.
  [verified: `src/hue_light/www/documentation.html:35`,
  `src/hue_bridge/www/documentation.html:234-239`,
  `src/hue_scene/www/documentation.html:42`]

### 1.5 Per-light reachability today

- Hue reports a bulb's Zigbee reachability in `zigbee_connectivity.status`.
  Anything but `connected` reaches the device as `HUE_STATE online=false`.
  [verified: `bridge/lights.lua:1240-1259`; `docs/edge-cases-hue.md:59`]
- The light's `is_online()` is `blocker() == nil and st.online ~= false`.
  `blocker()` covers forgotten, unbound, no rid, gone and no lights. A scene
  is online when `blocker() == nil`. [verified:
  `src/hue_light/driver.lua:227-249`; `src/hue_scene/driver.lua:203-219`]
- A motion device's Online is the sensor's, from `HUE_MOTION_STATE online`.
  [verified: `src/hue_motion/driver.lua:636-651`, `:1214-1216`]

## 7. Implementation split

Disjoint file sets. Each part runs its own specs, `luacheck` on its files,
and `busted` on its specs. Lua 5.1, tabs, `.luacheckrc`, the fake C4 runtime
under `tests/`.

| Part | Owns (create or edit) | Specs |
|---|---|---|
| A: bridge link | `src/hue_bridge/bridge/link.lua` (new), `src/hue_bridge/bridge/away.lua`, `src/hue_bridge/bridge/devtools.lua` | `tests/spec/link_spec.lua` (new), `tests/spec/away_spec.lua` |
| B: undelivered on the bridge | `src/hue_bridge/bridge/commands.lua`, `lights.lua`, `zone_lights.lua`, `scenes.lua` | `tests/spec/commands_spec.lua`, `lights_spec.lua`, `zone_lights_spec.lua`, `scenes_spec.lua` |
| C: light and scene devices | `src/common/link.lua` (new), `src/common/device.lua`, `src/hue_light/driver.lua`, `src/hue_scene/driver.lua` | `tests/spec/common_link_spec.lua` (new), `device_spec.lua`, `light_driver_spec.lua`, `scene_driver_spec.lua` |
| D: motion device | `src/hue_motion/driver.lua` | `tests/spec/motion_driver_spec.lua` |
| E: documentation | the four `src/*/www/documentation.html`, `docs/c4-lighting-guidelines.md`, `docs/edge-cases-hue.md`, `docs/edge-cases-motion.md`, `docs/lights-design.md`, `docs/scenes-design.md`, `docs/motion-design.md` | `python3 tools/check_links.py` |

- Part D uses `dev.link_offline()` and `common/link.lua` from Part C. Both
  are fixed by §6. D may stub them in its spec until C lands.
- **Coordinator:** `src/hue_bridge/driver.lua` (§6.6), a new
  `tests/spec/offline_roundtrip_spec.lua` (end to end through the fake
  harness), `tests/fixtures/ledger.lua` (a G row: the
  `HUE_BRIDGE_LINK` message for `hue_light`, `hue_scene` and `hue_motion`),
  `CHANGELOG.md`, `docs/composer-checklist.md` (§8.2), `docs/status.md`.
  No `driver.xml` and no `tools/build.sh` change.
- **Siblings.** `docs/turn-on-design.md` (#429, #427, #430) and
  `docs/load-groups-design.md` (#435) may also touch
  `src/hue_light/driver.lua` and `src/common/device.lua`. The coordinator
  runs Part C after or apart from their device-side parts, never at the same
  time on the same files.

## 9. Reboot and changelog

- **Controller reboot:** none. No `driver.xml` change (D16). Lua and the
  Documentation tabs only, effective at the update.
- **`CHANGELOG.md`, `## Unreleased`:**

```
### Changed
- When the Hue bridge has not answered, or has refused the pairing, for 5
  minutes, every Hue Light, zone light, room light and Hue Scene goes
  offline: Navigators disable its tile and keypad buttons do nothing until
  the bridge answers again, when they come back by themselves. The Hue
  Bridge's Attention says why. Shorter outages, such as a bridge restart,
  change nothing (#428).
- A Hue Motion Sensor's Online turns No after the same 5 minutes, and its
  Offline event fires; its motion state stays as it was. Programming that
  uses Online or the Offline event now also sees a long bridge outage
  (#428).
- A command that does not reach the Hue bridge no longer shows as done: the
  tile and keypad LEDs go back to what the light last reported (#428).
```

## 10. Open questions for the owner

Answered by the owner on 2026-11-09: yes, motion devices go offline after the same 5 minutes (D14).

1. **Motion Online and the Offline event during a long bridge outage
   (D14).** The contact proxy has no online notification. The only "where it
   applies" for a motion device is its own Online, which fires the Offline
   event other programming may use (for battery or sensor faults, say).
   Recommended: yes, after the same 5 minutes, as decided in D14. The
   alternative is to leave motion Online alone (today's rule) and rely on its
   Status text.
