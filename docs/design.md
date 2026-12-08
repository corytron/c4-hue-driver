# Design notes

**Current sections** (a section marked *archived* keeps only a pointer; its history is in the archive file [`archive/design-history.md`](archive/design-history.md)):

1. [Overview (current, 2026-11-13, build 624; 2.0 beta stage 1 added 2026-11-14)](#overview-current-2026-11-13-build-624-20-beta-stage-1-added-2026-11-14)
2. [Targets](#targets)
3. [Driver structure](#driver-structure)
4. [Networking](#networking)
5. [Lights](#lights)
6. [Discovery](#discovery)
7. [Commands and rate limiting](#commands-and-rate-limiting)
8. [Color mapping](#color-mapping)
9. [Storage](#storage)
10. [Hardware facts of the 2026-10-25 dev pass (build 276, OS 3.4.2, Bridge Pro)](#hardware-facts-of-the-2026-10-25-dev-pass-build-276-os-342-bridge-pro) *(archived)*
11. [Concurrent transfers (verified 2026-10-25)](#concurrent-transfers-verified-2026-10-25) *(archived)*
12. [Hardware pass of 2026-10-25 night (dev builds 276 and 284, OS 3.4.2)](#hardware-pass-of-2026-10-25-night-dev-builds-276-and-284-os-342) *(archived)*


> Addresses: the house's own LAN addresses were replaced on 2026-10-24 by placeholders of the same shape (`10.0.2.143` for the bridge, `192.0.2.7` for this VM), per CLAUDE.md; the behaviour described is unchanged.

**How to read this file.** The "Overview" below is kept current; it names
the four drivers and the modules and points to the feature contracts in
`docs/`. Everything after it is the engineering history: dated sections
stay as written, and where behaviour changed later a dated "Superseded
(date): …" or "Current (date): …" line says so at that spot. On 2026-10-25
(#231) the sections that describe behaviour were checked against the code
of build 316, and on 2026-11-13 (#478) the decisions that changed since
were marked against build 624. `docs/status.md` is the one page that says
what is released, what runs on the house and what is open; where this
notebook and `docs/status.md` disagree about the present, `docs/status.md`
and the code win.

How the work gets done (process, not architecture): every change that can
be split into parts touching disjoint files is built by parallel agents
against a contract written first, with one coordinator integrating,
testing and committing; see "Working with agents" in `CLAUDE.md`. Testing
on the controller goes through the dev loop (`docs/dev-loop.md`), so a
change can be pushed, reloaded and exercised on hardware without Composer.

Superseded (2026-10-22): since production build 116 the house runs release
builds without the dev loop, installed through Composer by the Windows
session; a capability change also needs the owner's controller reboot
(`docs/status.md`, "How builds reach the house"; "Keypad and scene dimmer:
verified on hardware" below). The dev loop serves development builds only.

Superseded (2026-10-25): releases are cut by the Release workflow and
reach the house through the GitOps flow (`deploy/house.yaml`,
`tools/deploy.py`, `docs/cicd-gitops-design.md`; CLAUDE.md "Deploy").
Dev builds still serve hardware checks; since #52 the dev loop acts only
on what the dev key signed (`docs/dev-loop.md`, "Security").

Status key: **[verified]** = checked in the DriverWorks docs, Control4's sample
drivers, Signify's Hue developer docs (Core Concepts, Using HTTPS, Hue Bridge
Discovery and the CLIP v2 API reference, as of 2025), or independent sources;
**[assumed]** = not yet confirmed, to be tested on the real controller or bridge.

## Overview (current, 2026-11-13, build 624; 2.0 beta stage 1 added 2026-11-14)

**Four drivers**, installed together from one release (`tools/build.sh`
packs one `.c4z` per `src/<name>/driver.xml`):

| Driver | Package | Proxy | What one device is |
| --- | --- | --- | --- |
| Hue Bridge | `hue_bridge.c4z` | its own (`hue_bridge`) | one Hue bridge: pairing, every HTTPS request, the event stream, the registry of the other devices, Attention |
| Hue Light | `hue_light.c4z` | `light_v2` (binding 5001) | one Hue light, or a whole Hue room or zone as one zone light |
| Hue Scene | `hue_scene.c4z` | `light_v2` (binding 5001) | one Hue scene, ordinary or time-of-day |
| Hue Motion Sensor | `hue_motion.c4z` (since 1.1) | `contactsingle_motionsensor` (binding 5001) | one Hue motion sensor, or a MotionAware area (Bridge Pro only) |

- **Where they run.** Meant for Control4 OS 3.x and 4.x (minimum OS 3.3.0
  in every `driver.xml`, "Targets" below); run so far on OS 3.4 only, so
  OS 4.x has not been tried. CLIP API v2 only; run with a Hue Bridge Pro
  (the house) and a Hue Bridge v2 (an outside tester on the 1.1 betas,
  #309). One bridge per Hue Bridge device.
- **Bindings and messages.** The bridge's provider binding 1 (class
  `HUE_BRIDGE`, "Hue Lights") serves every device; each device's consumer
  binding 1 ("Hue Bridge") is made by the bridge with `C4:Bind` when it
  creates the device. Bridge and devices talk with `C4:SendToDevice` in
  both directions (the `HUE_*` messages, "Lights" below and each
  contract). Lights and scenes also declare the Top, Bottom and Toggle
  Button Links (200–202); the motion device a Temperature output (2).
- **Only the bridge talks to Hue**, over HTTPS with the
  `hue-application-key` header, pinned to Signify's roots
  (`certs/hue_ca_bundle.pem`). Before any request that carries the key,
  the bridge checks the bridge's identity without the key and the
  controller's pinning with a decoy bundle ("TLS self-check" below;
  `bridge/identity.lua`, `bridge/tlscheck.lua`).
- **The event stream** runs on a raw SSL network connection by default
  (Event Stream Transport `Network connection`, binding 6001,
  `bridge/netstream.lua`, since 1.1, #317, `docs/raw-stream-design.md`
  §0); `Web transfer`, the `C4:url` stream of 1.0 (`bridge/stream.lua`
  with the padded-address queues below), is the fallback. Every connect is
  followed by a resync.
- **By itself** (1.2, `docs/simplify-actions-design.md`): the background
  tasks of `bridge/housekeeping.lua` read the bridge in tiers, find a moved
  bridge on the LAN (`bridge/discovery.lua`, `mdns.lua`, `sweep.lua`; never
  the internet), map new Hue rooms by name, sync names both ways and
  re-link a returned bulb by its radio. Nothing is created, deleted or
  moved without a click.
- **Ten actions** on the bridge (`bridge/actions.lua`): Pair Bridge, Import
  All New, Add From Hue, Link Device, Forget Device, Resolve Names, Set
  Room Mapping, Hue Automations, Diagnostics, Forget Pairing. The 1.1
  commands, hidden aliases from 1.2 to 1.8, are gone since 2.0 (#514), as
  announced: an old name is an unknown command (`tests/spec/ledger_spec.lua`
  section 5). The Hue Light and Hue Scene have no actions; the motion
  device has Test Motion Programming.
- **Entertainment areas** (2.0 beta stage 1, #514,
  `docs/hdmi-sync-design.md` §6): the bridge reads Hue's entertainment
  areas and which lamps stream (`bridge/entertainment.lua`), lists them in
  the Entertainment Areas row, and fires Sync Started and Sync Stopped for
  any streamer. A light whose lamp syncs, or a zone light all of whose
  lamps sync, says so and sends no command; a zone light or a scene with
  some lamps syncing says how many and still reaches the others. When a
  sync ends, the bridge puts the lamps back as they were before it (After
  A Sync Ends). A driver for the Hue Play HDMI Sync Box comes in a later
  2.0 beta.
- **Modules.** `src/hue_bridge/bridge/` holds the bridge's modules (one
  lifecycle base, `owner.lua`, under `lights.lua`, `scenes.lua`,
  `zone_lights.lua` and `motion.lua`; `entertainment.lua` beside them; the
  command queues in `commands.lua`; the registry in `registry.lua`);
  `src/hue_light/light/`
  the light's state, turn-on, load group, capability and report-throttle
  logic;
  `src/common/` what every device driver shares (`device.lua`, the keypad
  machine and the proxy plumbing; `dispatch.lua`, `log.lua`, `link.lua`;
  `devloop.lua` in dev builds only, `docs/dev-loop.md`), and since 2.0 the
  network code the bridge configures for itself (`https.lua`,
  `tlscheck.lua`, `mdns.lua`; the bridge's own modules of those names are
  thin wrappers). Lua 5.1 limits
  are checked by `tools/lua_limits.py` (`docs/driver-locals-design.md`).
- **Where the detail is:** pairing and bridges
  `docs/bridge-compat-design.md`; import, rooms and lifecycle
  `docs/import-design.md` and `docs/simplify-actions-design.md`; lights
  `docs/lights-design.md`, `docs/zone-light-design.md`,
  `docs/turn-on-design.md`, `docs/load-groups-design.md`,
  `docs/light-events-design.md`; keypads `docs/keypad-design.md`,
  `docs/group-hold-design.md`, `docs/tap-stop-design.md`; scenes
  `docs/scenes-design.md`, `docs/scene-dimmer-design.md`,
  `docs/smart-scenes-design.md`, `docs/scene-tracking-design.md`; motion
  `docs/motion-design.md`; outages `docs/offline-design.md`; Hue
  automations `docs/hue-automation-audit-design.md`; entertainment areas
  and sync boxes `docs/hdmi-sync-design.md`; the index of all of them is
  `docs/README.md`.

## Targets

- Controller: OS 3.4.2 today; must keep working on OS 4.x.
  Current (2026-11-13, #478): the house controller reports OS 3.4.3 (the
  diagnostics of 2026-10-26, `3.4.3.727848-res`); the notes of 2026-10-25
  and before say 3.4.2.
- `driver.xml` declares `<minimum_os_version>3.3.0</minimum_os_version>`
  (all four drivers' since 1.1).
  3.3.0 introduced the light_v2 brightness-target and color APIs
  (`SET_COLOR_TARGET`, `LIGHT_COLOR_CHANGED`, CCT capabilities,
  `C4:ColorXYtoCCT` and friends) **[verified]**.
- Lua: `<script jit="1">` loads the driver under LuaJIT, which has Lua 5.1
  semantics **[verified]**. Tests run under `lua5.1`.
- Nothing in the design depends on 4.x-only APIs (dynamic commands and
  conditionals are 4.1+, so they're not used) **[verified]**.
- Hue: CLIP API v2 is the current local API; there is no v3 **[verified]**.
  Bridge models are `BSB002` (square bridge) and `BSB003` (Bridge Pro)
  **[verified: the house bridge reports `modelid` BSB003]**. Its certificate
  verified against the two bundled roots **[verified on hardware]**.

## Driver structure

Two drivers, the pattern Control4's own `idc_controller`/`idc_client` samples
use **[verified]**:

- **Hue Bridge** (`hue_bridge.c4z`): a combo driver with a provider CONTROL
  binding (id 1, class `HUE_BRIDGE`). It owns pairing, the HTTPS client, the
  event stream, the command queue, and rooms, zones and scenes for programming.
- **Hue Light** (`hue_light.c4z`): one per Hue light. It has a light_v2 proxy
  (binding 5001) and a consumer binding (id 1, class `HUE_BRIDGE`).

One provider binding serves many consumers: `GetBoundConsumerDevices` returns
a table **[verified]**. Lights are created from a bridge action with
`C4:AddDevice` (3.2.0+, must be user-initiated) and bound with `C4:Bind`.
The two drivers talk through `C4:SendToDevice` in both directions.

Superseded (2026-10-21): a third driver, **Hue Scene** (`hue_scene.c4z`),
shows one Hue scene per device through a light_v2 proxy and binds to the
bridge like a light (`docs/scenes-design.md`); a dimmer since build 160
(`docs/scene-dimmer-design.md`). Since 2026-10-22 the light and scene
drivers also declare Top, Bottom and Toggle Button Links (ids 200–202).
Since 2026-10-24 (build 196) a Hue Light device can also stand for a Hue
zone or room, driven through its grouped_light (kind "group",
`docs/zone-light-design.md`). Since 2026-10-25 the bridge's lights, scenes
and zone lights share one lifecycle base, `bridge/owner.lua` (#56), and the
two device drivers share `common/device.lua` (their plumbing since
2026-10-24, the keypad machine since #57).

Current (2026-11-13, #478): **four drivers** since 1.1. The fourth, **Hue
Motion Sensor** (`hue_motion.c4z`, #268, `docs/motion-design.md`), stands
for a Hue motion sensor or a MotionAware area through Control4's stock
`contactsingle_motionsensor` proxy, binds to the bridge like the others
and uses `common/device.lua` too. The table is in "Overview" above.

## Networking

- HTTPS only, port 443. Signify forbids falling back to plain HTTP, and CLIP v2
  has never supported it **[verified]**. The driver has no HTTP code path.
- REST calls: `C4:url()` with `ssl_cabundle` naming the bundled roots (not
  `ssl_cacerts`, which adds to the system store; "Certificates" below) and
  `ssl_verify_host=false`, since the certificate's CN is the bridge ID, not the
  IP **[verified API]**.
- Keep consecutive requests on one connection; the bridge also supports TLS
  session tickets **[verified Signify guidance]**. Whether `C4:url()` reuses
  connections between transfers is **[assumed]**.
- Current (2026-10-25, build 316): every request that carries the key goes
  through `bridge_request` in `src/hue_bridge/driver.lua`. It answers at
  once with one refusal while one holds (`keyed_refusal`: `not paired`,
  `TLS check failed`, `key rejected`), sends nothing until the unkeyed
  identity check (`bridge/identity.lua` since #373: `GET /api/0/config` must report the
  paired bridge id) and the TLS self-check below have passed for the
  current start and address, and drops any TLS table the caller passed. A
  keyed request refuses redirects: a 3xx answer ends it as `redirect
  refused (HTTP <code>)` (`http.request`; security review 2026-10-25,
  finding 7). A request path must start with `/` (`http.url`; finding 10).

### Certificates

- `src/hue_bridge/certs/` holds Signify's two private root CAs. Both are
  byte-identical to the bundle on Signify's "Using HTTPS" page, and to copies
  in openHAB, callionica/hue and LumaSync **[verified]**.
- How the bundle reaches `C4:url`, established on OS 3.4.2 by the spike's
  CA probe (five hardware runs) **[verified]**:
  - The `.c4z` is extracted on disk to `/opt/control4/var/drivers/c4z/<name>/`.
  - `ssl_cabundle` is prefixed with that directory (not the sandbox): a path
    relative to the archive works, an absolute path fails with curl error
    77. It replaces the system CA bundle, so trust is pinned to the two
    Signify roots; the **Check CA Pinning** action confirmed that a public
    CA-signed site is rejected with it (curl error 60).
  - `ssl_cacerts` is opened by Director itself: absolute paths work, relative
    paths fail with an asynchronous `LUA_ERROR` and no callback (so the
    documented "relative to the .c4z" is true for `ssl_cabundle` only). It
    adds to the system bundle and therefore pins nothing; with hostname
    checking off that would accept any publicly-trusted certificate.
  - `SANDBOX:/` and `C4Z:/` aliases are not understood by either option.
  - The sandbox is `/control4/drivers/lua/sandbox/<device id>`; the
    `/lua/sandbox/<id>` in the File API docs is an abbreviation.
  - The Bridge Pro's certificate verifies against the bundle.

  Design: the bundle ships in the archive as `certs/hue_ca_bundle.pem`
  (generated from the two PEMs by `tools/gen_ca_bundle.sh`; a spec fails on
  drift) and `bridge/http.lua` uses `ssl_cabundle = "certs/hue_ca_bundle.pem"`
  for every bridge request. Requests to public hosts use the system CAs with
  hostname checking (`mode = "system"`). Current (2026-10-25, build 316):
  there is no `mode` option, and the release drivers ask no public host;
  only the dev-build diagnostics do, with the system CAs and hostname
  checking (`conntest.TLS_SYSTEM`, `pinning.TLS_SYSTEM`: `ssl_cabundle =
  false`). A request may lay its own `ssl_*` options over the bundle's
  (`req.tls`, `http.options`): in release code only the TLS self-check
  does, and `bridge_request` clears them for every keyed request.
- Bridge IDs are 16 hex digits, compared lower-case. The discovery endpoint
  returns lower case (`001788fffe100491`), `/api/0/config` upper case
  (`001788FFFE25B8F8`) **[verified]**.

### TLS self-check in release builds (2026-10-25, #53; limits and blocking since #217)

Moved to the archive (history, not current): [TLS self-check in release builds (2026-10-25, #53; limits and blocking since #217)](archive/design-history.md#tls-self-check-in-release-builds-2026-10-25-53-limits-and-blocking-since-217).

### A rejected key (2026-10-25, #44)

Moved to the archive (history, not current): [A rejected key (2026-10-25, #44)](archive/design-history.md#a-rejected-key-2026-10-25-44).

### Event stream

- `GET /eventstream/clip/v2` with `Accept: text/event-stream` and the
  `hue-application-key` header **[verified]**.
- Each SSE message has an `id:` line and a `data:` line holding a JSON array of
  containers. Each container has `creationtime`, `id`, `type` (`update`,
  `add`, `delete`, `error`) and `data`: partial resources in GET format, with
  only the changed properties **[verified]**.
- The bridge sends at most one container per second. A property that changed
  twice in that second only reports its last value, and changes to several
  resources are grouped in one container **[verified]**. Observed
  2026-10-25 (#65, dev build 284): during a slider drag on a zone light the
  Bridge Pro sent 10 containers in about 7 s, at most 2 a second ("Hardware
  pass of 2026-10-25 night").
- On HTTP/1.1 the stream needs its own connection, separate from REST calls
  **[verified]**. `C4:url()` cannot provide that second connection on OS
  3.4.2 (see below).
- Not documented: keepalive or heartbeat messages, resuming with
  `Last-Event-ID`, connection limits **[unknown]**. Design for the worst case:
  a watchdog reconnects on silence, and every reconnect is followed by a full
  GET resync. Since 2026-10-25 the watchdog opens no new transfer while an
  earlier one may still be open ("Concurrent transfers").
- Spike transport: `C4:url()` with `OnBodyChunk`. Results on OS 3.4.2, from
  the bridge and from a controlled experiment against a multithreaded HTTPS
  test server on the LAN whose connection log was inspected (the **Connection
  Test** action, `bridge/conntest.lua`) **[verified]**:
  - `OnBodyChunk` delivers data live, without buffering: chunks the test
    server sent every 2000 ms were logged by the driver every ~2000 ms, the
    first one 9 ms after the headers. Against the bridge, events with
    per-second ids likewise arrived long before the 3600 s transfer timeout.
  - The bridge sends no keepalive on the stream: 300 s of silence tripped the
    watchdog, which reconnected cleanly. So in a quiet house the stream will
    be reopened every watchdog period; the period can be long, but there is
    no application-level liveness signal to rely on.
  - **While a `C4:url()` streaming transfer to a host is open, Director opens
    no second connection to that host.** A GET to the streaming host started
    from a timer or an `OnDone` callback timed out after the full 15 s (curl
    28); two concurrent GETs timed out the same way; and the test server saw
    exactly one connection, the stream's. A GET to a different host succeeded
    meanwhile. The same timeout seen earlier against the bridge (`GET
    /clip/v2/resource/bridge` with the stream open) is therefore Director's
    doing, not the bridge's. The stream cannot share `C4:url()` with light
    commands on this OS.
  - A `C4:url()` transfer started from inside another transfer's `OnHeaders`
    callback fails at once with curl error 2 "Failed initialization" (2 ms).
    Transfers started from timers and from `OnDone` callbacks work. Rule:
    never start a transfer from within `OnHeaders` or `OnBodyChunk`; defer it
    with a 1 ms `C4:SetTimer`. `stream.lua` defers `on_connected` that way,
    and `conntest.lua` its step 2.
  - `C4LuaUrl:Cancel()` does not stop an active streaming transfer: after
    `Cancel()` the body chunks kept arriving every 2 s, and the server saw the
    connection close only when the transfer's 300 s total timeout expired.
    Returning `true` from the `OnBodyChunk`/`OnHeaders` callback does abort
    it. `stream.lua` aborts abandoned transfers that way (the generation
    check at the top of every callback); `conntest.lua` does the same after
    its last step.
  - `timeout` covers the total transfer time (default 300 s) **[verified]**,
    so a `C4:url()` stream also reconnects on a schedule.
- Transport for the stream, now the planned design: a raw SSL network
  connection (`CreateNetworkConnection` + `NetPortOptions` with `CACERTFILE`,
  `VERIFY_MODE=peer`, `KEEP_ALIVE`) with the HTTP request and chunked
  transfer decoding written in Lua. It keeps `C4:url()` free for commands,
  has no total-transfer timeout, and TCP keepalive gives dead-peer detection
  the SSE stream itself lacks. `CACERTFILE` is documented as relative to the
  .c4z, the convention `ssl_cabundle` turned out to follow **[assumed until
  tested]**.
  Superseded (2026-10-21): not built; option A below was chosen and runs on
  the house.
  Current (2026-11-13, #478): built after all on 2026-10-27 (#317,
  `docs/raw-stream-design.md` §0, `bridge/netstream.lua`), once a tester's
  controller showed every bridge request timing out while the `C4:url`
  stream held one of Director's four transfers. It is the default since
  1.1 (Event Stream Transport `Network connection`, binding 6001, with
  `CACERTFILE` and `VERIFY_MODE` peer; verified on the house on
  2026-10-27, OS 3.4.3); option A stays as `Web transfer`.

### `C4:url` transfer scheduling on OS 3.4.2 (measured through the dev loop)

All **[verified]** on the controller, with millisecond timings shipped by
the dev loop (`build/dev/driver.log` of 2026-10-20, 20:08–20:26):

- **One active transfer per host at a time, strictly serialized.** A GET to
  the bridge issued while the event stream was open completed at the exact
  moment the stream transfer ended (6929 ms later, 26 ms after the stream's
  timeout); two GETs issued after that took 27 and 38 ms. Against the test
  server on this VM the same GET never reached the server at all. So it is
  not a connection limit but a per-host queue: a transfer waits for the
  previous one to the same host to finish.
- **The queue key is the host text as parsed from the URL.** Sharing a queue
  with `10.0.2.143`: `10.0.2.143:443`, `hue@10.0.2.143`, `@10.0.2.143`
  (all timed out behind the stream). Rejected by curl with error 6
  "Couldn't resolve host name": decimal (`167772815`), hex octets
  (`10.0.2.0x8f`, `0x0a.0x00.0x02.0x8f`), the short form `10.0.655`, and the
  IPv6-mapped `[::ffff:10.0.2.143]`. **Getting their own queue and still
  reaching the bridge: zero-padded octets, `10.000.002.143` and
  `10.00.2.143`** (GET OK in under a second with the stream connected).
  Leading zeros are octal to curl's resolver, so only octets with a value
  below 8 can be padded (`010` means 8: `010.000.002.143` connected to the
  wrong address and hit the 5 s connect timeout). Most home subnets have such
  an octet (`192.168.1.x`, `10.0.x.x`); not all do.
- **`Cancel()` does not end an active transfer.** An abandoned stream only
  dies when its next callback returns `true` (so: on the next event from the
  bridge) or at its total timeout. The driver's reconnect after a reload
  therefore sat in "Connecting" until a `zigbee_connectivity` event arrived.
  The Bridge Pro emits those every so often, which hides the problem most of
  the time, but a quiet bridge would leave a reconnect pending for the whole
  stream timeout.
- A transfer started inside another transfer's `OnHeaders`/`OnBodyChunk`
  fails at once with curl error 2 (timers and `OnDone` are safe).
- `C4:JsonEncode` writes Lua arrays as objects with string keys even with
  `encodeArrays = true` (observed on the `/log` bodies); the dev server
  accepts both shapes. Any Hue request body that needs a real JSON array
  will need a small encoder of our own. As built (2026-10-25, build 316): no
  body the drivers send holds an array (light and grouped_light PUTs, scene
  and time-based scene recalls, the pairing POST), so none was written;
  `http.request` encodes with `C4:JsonEncode(body, false, true)`.

### Two ways to keep commands flowing while the stream is open

**A. Two spellings, one transport.** Keep both on `C4:url`: the stream on a
zero-padded spelling of the bridge address, commands on the dotted one.
Separate queues, so commands never wait for the stream. Same TLS setup (the
bundle pins the chain; hostname checking is already off; the bridge ignored
the odd `Host` header and answered 200). Costs: it relies on an undocumented
scheduler detail and on curl's octal parsing, so the driver must check at
startup that a GET via the padded spelling works and otherwise degrade
(single queue with a short stream timeout); addresses with no octet below 8
cannot use it; and reconnects still queue behind the abandoned stream until
the next event or the stream timeout, which argues for a moderate stream
timeout (minutes, not an hour) plus a resync GET after every reconnect.

**B. Raw SSL network connection for the stream** (`docs/raw-stream-design.md`).
Documented transport, no scheduler interaction with `C4:url`, true
persistent socket with TCP keepalive, no total-transfer timeout. Costs:
~400 lines of new HTTP/chunked plumbing and a fake-runtime extension, plus
its own hardware unknowns, chiefly whether `VERIFY_MODE=peer` tolerates the
certificate's CN being the bridge id.

**Decision (2026-10-21): A**, built and verified through the dev loop.
`bridge/altaddr.lua` derives the spellings; the driver self-checks via the
2-digit padding (`10.00.02.143`), streams on the 3-digit one
(`10.000.002.143`) and keeps commands on the dotted address. Result on the
controller: with the stream connected, `GET /clip/v2/resource/bridge` on the
dotted address returned in 0 s where it had timed out at 15 s before, and
a 47-light listing came back in under a second **[verified]**. Fallback
(self-check fails or no octet below 8): shared queue with the stream
timeout capped at 60 s, shown in the `Stream Address` property. B stays
documented as the alternative if a future OS changes the scheduler.

Current (2026-11-13, #478): B became the default in 1.1 (#317; "Event
stream" above). A runs only with Event Stream Transport `Web transfer`,
and this section and the rotation below apply to that setting alone; with
`Network connection` the stream uses the dotted address and `Stream
Address` reads `<ip> (network connection, binding 6001)`.

Operational notes from the same session: every stream reconnect leaves the
previous transfer alive until its next callback or its timeout, now on the
stream's own spelling, so only the stream itself waits; the abandoned
transfer's last chunk is still parsed and delivered. A dev-loop reload is a
reconnect too, so a day of reloads can queue several zombies; bridge
events drain them one per event (the `Hue Request` dev action can generate
harmless events by renaming a light back and forth). Current (2026-10-25,
build 316): that last chunk reaches the modules at most once, and only
while the current transfer is not connected (`stream:deliver_abandoned`,
#46 L1); how many stream transfers may be open at once is capped
("Concurrent transfers").

### Stream address rotation (2026-10-21)

Moved to the archive (history, not current): [Stream address rotation (2026-10-21)](archive/design-history.md#stream-address-rotation-2026-10-21).

## Lights

How Hue lights become light_v2 devices and how state and commands move
between the two drivers. The full contract (every parameter, the module
layout, the test harness) is `docs/lights-design.md`; this is the summary.

- **Roles.** The bridge driver is the only HTTPS speaker: it imports lights,
  keeps the registry, fans state out, and coalesces and sends commands. The
  light driver (one instance per Hue light) talks only to its bridge with
  `C4:SendToDevice` and to its proxy with `C4:SendToProxy(5001, …)`. The
  bridge lists its lights with `C4:GetBoundConsumerDevices(C4:GetDeviceID(),
  1)` (a table of id → name, or nil) and a light finds its bridge with
  `C4:GetBoundProviderDevice(C4:GetDeviceID(), 1)` **[verified: API docs and
  the idc_client sample]**. The ids are protocol-driver ids.
- **Messages.** All through `C4:SendToDevice(id, command, params)`.
  `ExecuteCommand` does not tell the receiver who sent a message, so every
  message carries the Hue resource id `rid`, and the bridge maps rid → device
  id through its registry. Every param value is a string and receivers
  `tonumber()` what they need **[assumed]**. `SendToDevice` drops a parameter
  whose value is the empty string unless its fourth argument
  (`allowEmptyValues`) is true, and logs the command unless its fifth is
  false **[verified: API docs]**.

  | Direction | Command | Params | When |
  | --- | --- | --- | --- |
  | bridge → light | `HUE_CONFIGURE` | `rid`, `name`, `model`, `has_color`, `has_cct`, `mirek_min`, `mirek_max`, `min_dim` | at import, at bridge startup for every registered light, in answer to `HUE_HELLO` |
  | bridge → light | `HUE_STATE` | `rid`, any of `on`, `brightness` (0–100), `x`, `y`, `mirek`, `color_mode` (`xy`/`ct`), `online`; `reason` = `event`/`resync`/`hello` | each stream event for the light; full state after a (re)connect or a hello |
  | bridge → light | `DEV_RELOAD` | `version`, `files` (JSON text) | dev builds only |
  | light → bridge | `HUE_HELLO` | `rid` ("" while unknown) | light late init and when its binding is made; the bridge answers with `HUE_CONFIGURE` and full `HUE_STATE` when it knows the rid |
  | light → bridge | `HUE_SET` | `rid`, any of `on`, `brightness`, `x`+`y`, `mirek`, `rate` (ms) | every proxy command, after mapping |

  Added since: identity fields in `HUE_HELLO` (`device_id`, `name`,
  `model`) and `HUE_CONFIGURE` (`id_v1`, `hue_room`, `state`,
  `gone_since`), light → bridge `HUE_GOODBYE`, bridge → light
  `HUE_FORGOTTEN` (import-ui, 2026-10-21, `docs/import-design.md`); light →
  bridge `HUE_DIM` {`rid`, `direction` up/down/stop, `duration`, `level`}
  for keypad holds (2026-10-23, `docs/keypad-design.md`); `HUE_LOG` from
  dev builds only; light → bridge `HUE_FORGET` {`rid`, `device_id`} from the
  device's Forget This Light; for zone lights (2026-10-24,
  `docs/zone-light-design.md` §5) `kind`, `group_type`, `light_count` and
  `no_lights` in `HUE_CONFIGURE` and `kind` in `HUE_HELLO`. Current
  (2026-10-25, build 316): `HUE_HELLO` leaves out what the device does not
  know (no `rid` before it has one; the bridge reads that as ""), and
  `DEV_RELOAD` changed (the "Dev loop" item below).

- **Registry.** `{ [rid] = { device_id, name } }`, persisted as a table with
  `C4:PersistSetValue("hue_lights", table)` **[verified: API docs allow
  tables]**, loaded at late init and written on every change; between those
  the in-memory copy is authoritative (see "Storage" for why). Each light
  persists its own rid as `hue_rid`. Current (2026-10-25, build 316):
  `bridge/registry.lua` (registry v2, `docs/import-design.md` §3) keeps far
  more per entry (the proxy id, the Composer name, the model and its
  capabilities, the device and Zigbee identity, the Hue room, the lifecycle
  state and its dates), the tombstones under `hue_tombstones` and the room
  mappings under `hue_rooms`; mutators change memory and the owner module
  saves after a batch (one click, one resync). The scenes and the zone
  lights keep their own instances ("Storage"). A light also persists
  `hue_name`, `hue_model` and `hue_kind`.
- **Import** (the **Import Lights** action, serial). GET
  `/clip/v2/resource/light`, `/device` and `/zigbee_connectivity`. For each
  light whose rid is not in the registry: `C4:AddDevice("hue_light.c4z",
  C4:RoomGetId(), name, callback)`, **one at a time**, the next from the
  callback (47 at once is the risk); in the callback `C4:Bind(bridgeId, 1,
  deviceId, 1, "HUE_BRIDGE")`, the registry entry, `HUE_CONFIGURE` and full
  `HUE_STATE`. `C4:AddDevice` is 3.2.0+ and documented for user-initiated use
  only **[verified: API docs]**; whether Director cares when the action is
  run through the dev loop is **[assumed: untested]**. Lights already in the
  registry get `HUE_CONFIGURE` and state again, which repairs a light that
  lost its persisted rid; a renamed Hue light is logged, not renamed in
  Composer; a registered light gone from the bridge is logged and left
  alone. Progress goes to the `Lights` property ("12 lights on bridge, 12
  imported, 0 new").
  Superseded (2026-10-21, import-ui): the action became **Add Light** (one
  light, into a picked or mapped room) and **Import All New Lights**;
  renames, gone lights and deletions go through `Attention`, Adopt Hue
  Names, Re-link Device To Light, Forget Light and tombstones
  (`docs/import-design.md`).
  Current (2026-11-13, #478): since 1.2 (#334) these are **Add From Hue**
  and **Import All New** (lights, zone lights, scenes and motion alike),
  **Link Device**, **Forget Device** and **Resolve Names**, and names sync
  both ways by themselves (`docs/simplify-actions-design.md`); the 1.1
  names answer as hidden aliases until 2.0.
  Current (2.0, #514, 2026-11-14): as announced, 2.0 removes those
  aliases; the 1.1 names no longer answer.
- **State fan-out and resync.** Each `light` item in a stream container
  becomes a `HUE_STATE` with just the changed fields; a `zigbee_connectivity`
  item maps device → light rids → `HUE_STATE` with `online` (`status ==
  "connected"`). After every stream connect the bridge re-GETs the three
  resources and sends full state (reason `resync`) to every registered
  light, `HUE_CONFIGURE` first at startup, so the connect-then-resync rule
  from "Event stream" covers the lights too. Current (2026-10-25, build
  316): the lights' resync is six serial GETs (`/light`, `/device`,
  `/zigbee_connectivity`, `/room`, `/zone`, `/bridge_home`); the scenes'
  (`/scene`, `/smart_scene`, `/grouped_light`) and the zone lights' (which
  reuse that grouped_light answer) follow it (`on_connected` in
  `new_stream`, `src/hue_bridge/driver.lua`).
- **Coalescer** (`bridge/commands.lua`). One pending state per rid, latest
  value wins; setting `x`/`y` clears `mirek` and vice versa (the bridge
  applies xy and ignores mirek when both are sent **[verified]**). A rid is
  flushed 80 ms after its last change (one `C4:SetTimer` per rid), so a
  brightness and a colour that arrive together become one PUT **[verified:
  light_v2 best practice]**. One PUT in flight per rid; changes made
  meanwhile go after it returns. Global token bucket of 10/s, burst 10
  **[verified: Hue guidance]**. Body: `on`; `dimming.brightness` clamped to
  [`min_dim`, 100], brightness 0 meaning `on:false` and no `dimming`;
  `color.xy` or `color_temperature.mirek` clamped to the light's range;
  `dynamics.duration` when `rate` > 0 **[assumed: the transition field]**.
  PUTs go to `/clip/v2/resource/light/<rid>` on the dotted address, so they
  never queue behind the stream (see the option A decision above). On 429 or
  5xx: retry after 500 ms, doubling to 8 s; other 4xx: drop and log.
  Superseded (2026-10-25, #43): a failure retried that way (a transport
  error without an HTTP code too) is retried for at most 30 s from the
  pending state's last update (`commands.MAX_AGE_S`), then dropped with one
  warning naming its age and the last error; `not paired` and `key
  rejected` end the pending state at once. The grouped_light queue follows
  the same rules. Current (2026-10-25, build 316): `TLS check failed` ends
  it at once too (#217); `color.xy` is clamped to [0, 1], not to the
  light's range (the bridge maps it into the gamut); a keypad hold's start
  and stop skip the bucket (`commands.urgent`); a dim stop the bridge
  refuses is replaced by the level estimate (`commands:stop_fallback`).
- **Brightness and colour mapping.** Proxy → bridge:
  `SET_BRIGHTNESS_TARGET` **[verified: sample light driver]** with target 0 →
  `on=false`, otherwise `on=true, brightness=target`, `RATE` passed through;
  the light replies `LIGHT_BRIGHTNESS_CHANGING` at once **[verified]** and
  `LIGHT_BRIGHTNESS_CHANGED` when the matching `HUE_STATE` arrives, or after
  rate + 1 s if it never does, so the UI never sticks. `SET_COLOR_TARGET`:
  mode 1 (CCT) → `C4:ColorXYtoCCT` → mirek = 1,000,000 / K, clamped; mode 0
  → xy as given (the bridge clamps to the gamut **[verified]**); the exact
  parameter key spelling is **[assumed]**, so the first one received is
  logged in full. A colour set while the light is off is stored and applied
  at the next turn-on **[verified best practice]**. Legacy `ON`, `OFF`,
  `SET_LEVEL` and `RAMP_TO_LEVEL` are handled defensively **[assumed: may
  still arrive from old programming]**. Bridge → proxy: `HUE_CONFIGURE` → a
  single `DYNAMIC_CAPABILITIES_CHANGED` carrying both `supports_*` flags and
  the CCT range in Kelvin **[verified: both flags in one notify is
  required]**; `HUE_STATE` → `LIGHT_BRIGHTNESS_CHANGED` (0 when off),
  `LIGHT_COLOR_CHANGED` (mode 1 via `C4:ColorCCTtoXY(1,000,000 / mirek)` for
  `ct`, mode 0 with the xy for `xy`), `ONLINE_CHANGED`. Notify parameter
  names use underscores **[verified for brightness in the sample driver;
  assumed for colour]**. Superseded (2026-10-25, #216): the driver's own
  lines of 2026-10-22 answered the parameter question (a colour pick
  arrives with `LIGHT_COLOR_TARGET_MODE` 0, a temperature pick with 1, each
  with its X and Y and a `RATE`; checklist D.10), and the log line is gone;
  every spelling in `COLOR_KEYS` (`src/hue_light/driver.lua`) is still
  accepted. Also handled: `TOGGLE`,
  and the Advanced Lighting Scenes stops `SET_BRIGHTNESS_STOP`,
  `SET_COLOR_STOP` and `STOP_SCENE_RAMP`, which send nothing to the bridge
  and answer with the cached value.
- **Dev loop.** The bridge's loop polls the light tree too and forwards
  `DEV_RELOAD` (version plus the bundle as JSON text) to every bound light
  **[assumed: a ~40 KB string param survives `SendToDevice`; chunk it if
  not]**. A dev-build light reloads itself with the same sequence as the
  bridge and reports through its own `print`, which only its Lua output in
  Composer shows. Current (2026-10-25, build 316): `DEV_RELOAD` carries
  {`tree`, `version`, `bundle`, `mac`}, the bundle exactly as the dev server
  signed it, and the device verifies it with its own dev key before it
  reloads (`devloop.apply_forwarded`); scene devices get the scene tree the
  same way, and a device's log lines reach the bridge's shipped log as
  `HUE_LOG` (`devloop.forward_logs`). The ~40 KB parameter reached 47
  lights on 2026-10-21 ("Lights: verified on hardware").

### Keypad buttons (2026-10-22, `docs/keypad-design.md`)

Moved to the archive (history, not current): [Keypad buttons (2026-10-22, `docs/keypad-design.md`)](archive/design-history.md#keypad-buttons-2026-10-22-docskeypad-designmd).

### Keypad and scene dimmer: verified on hardware (2026-10-22 to 2026-10-24)

Moved to the archive (history, not current): [Keypad and scene dimmer: verified on hardware (2026-10-22 to 2026-10-24)](archive/design-history.md#keypad-and-scene-dimmer-verified-on-hardware-2026-10-22-to-2026-10-24).

### Lights: verified on hardware (2026-10-21, through the dev loop)

Moved to the archive (history, not current): [Lights: verified on hardware (2026-10-21, through the dev loop)](archive/design-history.md#lights-verified-on-hardware-2026-10-21-through-the-dev-loop).

### Project APIs: verified on hardware (2026-10-21, `Probe Project` / `Probe Call`)

Moved to the archive (history, not current): [Project APIs: verified on hardware (2026-10-21, `Probe Project` / `Probe Call`)](archive/design-history.md#project-apis-verified-on-hardware-2026-10-21-probe-project--probe-call).

### Scenes: verified on hardware (2026-10-21, `Probe Scenes` and `Hue Request`)

Moved to the archive (history, not current): [Scenes: verified on hardware (2026-10-21, `Probe Scenes` and `Hue Request`)](archive/design-history.md#scenes-verified-on-hardware-2026-10-21-probe-scenes-and-hue-request).

### Scenes build: verified on hardware (2026-10-21, dev loop, branch `scenes`)

Moved to the archive (history, not current): [Scenes build: verified on hardware (2026-10-21, dev loop, branch `scenes`)](archive/design-history.md#scenes-build-verified-on-hardware-2026-10-21-dev-loop-branch-scenes).

### Stream address rotation: verified on hardware (2026-10-21, branch `stream-rotate`)

Moved to the archive (history, not current): [Stream address rotation: verified on hardware (2026-10-21, branch `stream-rotate`)](archive/design-history.md#stream-address-rotation-verified-on-hardware-2026-10-21-branch-stream-rotate).

### import-ui: verified on hardware (2026-10-21, dev loop)

Moved to the archive (history, not current): [import-ui: verified on hardware (2026-10-21, dev loop)](archive/design-history.md#import-ui-verified-on-hardware-2026-10-21-dev-loop).

### Composer Pro 3.4.2 UI: verified through the Windows session (2026-10-21)

Moved to the archive (history, not current): [Composer Pro 3.4.2 UI: verified through the Windows session (2026-10-21)](archive/design-history.md#composer-pro-342-ui-verified-through-the-windows-session-2026-10-21).

## Discovery

Signify's order is mDNS, then the cloud discovery endpoint, then manual IP.
Discovery runs only at setup, or when the stored bridge stops answering
**[verified guidance]**.

As built (2026-10-24, unchanged at build 316): only step 1 exists. There
is no Discover Bridges action and no automatic IP follow-up (`src/` has no
discovery code): a new bridge address is typed into `Bridge IP Address`,
and the pairing survives it.

Current (2026-11-13, #478): since 1.2 (#334,
`docs/simplify-research-discovery.md`) the bridge finds a Hue bridge on
the local network by itself, never through the internet (the owner's
rule; step 2 below is not built): a legacy unicast mDNS query for
`_hue._tcp.local` (`bridge/mdns.lua`, sent by `bridge/discovery.lua`;
answered on the house, 2026-11-05), then a bounded sweep of the subnet
(`bridge/sweep.lua`), each candidate checked as in step 3. The results
show in the `Bridges Found` row at first load, and a paired bridge that
stops answering is looked for by its id (`bridge/away.lua`).

1. **Manual IP** (v1): the `Bridge IP Address` property. A DHCP reservation
   for the bridge is recommended.
2. **Cloud discovery endpoint** (v1): a "Discover Bridges" action calls
   `GET https://discovery.meethue.com`. It returns `[{id, internalipaddress,
   …}]` and an empty array when no bridge is found. It only works if the bridge
   has reached the internet and the controller shares its public IP. Rate
   limit: one request per 15 minutes per client **[verified]**. The driver
   persists the time of the last request and refuses to call sooner. This is a
   public internet service with a normal certificate, so it uses default
   certificate verification, not the Hue roots.
3. **Check each candidate** with `GET https://<ip>/api/0/config`
   (unauthenticated). It returns `bridgeid`, `modelid`, `swversion` and
   others **[verified]**. One valid candidate fills in the IP. Several are
   listed in a property with `C4:UpdatePropertyList` **[verified API]** for
   the user to pick.
4. **IP change**: after pairing, the bridge ID is stored. If the stored IP
   stops answering, the driver queries the discovery endpoint (within its
   rate limit) for that ID and updates the IP.
5. **mDNS** (later, not v1): bridges advertise `_hue._tcp.local`, instance
   name `Philips Hue - <last 6 of bridge ID>`, with TXT keys `bridgeid` and
   `modelid` **[verified]**. DriverWorks has no mDNS API, but `NetConnect`
   accepts a `MULTICAST` type **[verified]**. That would mean building the
   DNS query and parsing the reply in Lua. Whether this works on the
   controller is **[assumed]**.
6. **Not used**:
   - SSDP: Signify deprecated it and disabled it in Q2 2022 **[verified]**.
   - SDDP: Control4's own protocol, which a device has to announce itself
     with. Hue bridges don't **[assumed: the Hue docs don't mention it]**.

## Commands and rate limiting

- Limits: about 10 commands/s to `/resource/light` and at most 1/s to
  `/resource/grouped_light`. The REST API is not for continuous fast streams
  **[verified]**.
- Each light has one pending-state slot where the latest value wins. A short
  debounce (about 50–100 ms) merges brightness and color into one PUT, as the
  light_v2 best-practice doc asks for back-to-back commands **[verified]**.
- Token buckets enforce 10/s for lights and 1/s for groups, with one or two
  requests in flight. How the bridge responds when a client goes over the
  limit (429/503?) isn't documented **[assumed]**; back off on any 429/5xx.
  As built (2026-10-24): the grouped_light queue (scene OFF, holds, slider
  moves) is a second `bridge/commands.lua` queue with its own bucket at the
  same 10/s, burst 10; nothing enforces 1/s for groups.
  Superseded (2026-10-24, zone lights, build 196): the grouped_light queue
  runs at 1/s with a burst of 3 (`docs/zone-light-design.md` Decision 9);
  since 2026-10-25 (#58) it also clamps a zone light's colour temperature to
  the members' common range (Decision 7). Retries: the coalescer's rule
  above (#43). Current (2026-10-25, build 316): one PUT in flight per light
  or group (`commands:flush`), the rest wait in Director's per-host queue;
  a keypad hold's start and stop skip the bucket (`commands.urgent`,
  Decision 9). On the house 50 slider targets in 5 s on a zone light made 9
  grouped_light PUTs (a burst of 3, then one a second) and no 429
  (2026-10-25, #39). Current (2026-11-13, #478): since 1.5 a command that
  covers a whole Hue room or zone from a Control4 load group goes out as
  one grouped_light request (#435, `docs/load-groups-design.md`), and a
  command that never reached the bridge is not shown as done; devices go
  offline after 5 minutes without the bridge (#428,
  `docs/offline-design.md`).
- Rooms and zones are controlled through their `grouped_light` service.
  Scenes are recalled through `/resource/scene/{id}` **[verified: resources
  exist; recall body to be confirmed from the API reference]**.
  Superseded (2026-10-21/23): the recall body `{"recall":{"action":…}}`
  (also with `duration`) and the grouped_light `dimming_delta` with
  `dynamics` and `stop` are verified on hardware (accepted; the duration is
  ignored on a grouped_light, #249); a recall at a level
  (`recall.dimming.brightness`) is **[assumed]**. Verified 2026-10-25 (#41):
  a recall at 1 % set both lamps of Shine to 1.19 % in the scene's own
  colours ("Hardware pass of 2026-10-25 night").

## Color mapping

- Capabilities come from the light resource itself: only lights with a
  `color` object support xy, and only those with `color_temperature` support
  CCT. Never infer them from the model ID **[verified]**.
- light_v2 color is CIE 1931 xy, the same as Hue: pass it through. An xy
  outside the bulb's gamut goes to the closest color it can make. The gamut is
  in the light resource **[verified]**.
- CCT: Kelvin = 1,000,000 / mirek (2000 K = 500 mirek, 6500 K = 153 mirek).
  Per-light limits come from `color_temperature.mirek_schema`
  (`mirek_minimum`/`mirek_maximum`). Out-of-range values go to the closest
  supported one **[verified]**. The CCT min/max are sent in a single
  `DYNAMIC_CAPABILITIES_CHANGED` together with `supports_color` /
  `supports_color_correlated_temperature` **[verified requirement]**.
- Never send `color.xy` and `color_temperature.mirek` in the same PUT: the
  bridge applies xy and ignores mirek **[verified]**. The coalescer keeps only
  the most recent color mode.
- When reporting state, `mirek_valid: true` means the light is in CCT mode
  (report `COLOR MODE=1`); otherwise report xy as full color (`COLOR MODE=0`)
  **[assumed interpretation of mirek_valid]**.
- Brightness: Hue's `dimming.brightness` is a percentage with a minimum above
  zero (`min_dim_level`); minimum brightness is not off **[verified]**.
  C4 brightness 0 maps to `on: false`. RATE (ms) maps to `dynamics.duration`
  **[assumed field for transition time; confirm in the API reference]**.
  Superseded (2026-10-23): the bridge accepts `dynamics.duration` on a light
  (`RAMP_TO_LEVEL` with `TIME` 1000, 2026-10-21) and on a grouped_light
  (keypad holds) **[verified]**.
- A color set while the light is off is stored and applied on the next
  turn-on **[verified best practice]**.
- The bridge's state can lag the bulbs; a power-cycled bulb can take minutes
  to show its real state **[verified]**. The driver reports what the bridge
  reports; `color_trace_tolerance` absorbs rounding. Current (2026-10-25,
  build 316): neither device driver declares `color_trace_tolerance`, so the
  proxy's default applies (light_v2 reference,
  `5_light_v2_capabilities/_13.5-COLORTRACETOLERANCE`).

## Storage

- The application key is stored with `C4:PersistSetValue(name, value, true)`
  (encrypted, 2.10.0+) **[verified]**. Properties only show status.
- `PersistSetValue` writes on its own thread, so `PersistGetValue` may not
  return a value saved moments earlier **[verified: docs, and on hardware
  right after pairing; a later run read back immediately]**. The driver keeps
  what it saved in memory and reads the store only at startup. Updating the
  driver in place in Composer keeps the pairing: the encrypted value survives
  a driver update **[verified on hardware]**. Deleting and re-adding the
  driver does not, because the device ID and sandbox change **[verified]**,
  so always use Composer's update-in-place. Whether the value is readable
  after a Director restart is still **[pending: checklist step 12]**.
  Superseded (2026-10-22): readable after a controller reboot; the event
  stream, which needs the key, was back at 19:19:28 after the build-150
  reboot, and the bridge worked after the 2026-10-24 reboot **[verified]**.
- Persisted alongside it: bridge ID, last known IP, and the time of the last
  discovery-endpoint request.
  As built (2026-10-24): `hue_bridge_id` and `hue_bridge_ip` beside the
  encrypted `hue_app_key` (`bridge/credentials.lua`), no discovery time;
  also `hue_stream_spelling`, `hue_lights`, `hue_rooms`, `hue_tombstones`,
  `hue_scenes` and `hue_scene_tombstones`. Each device keeps its own
  identity, keypad settings and LED colours, a scene also `recall_as` and
  `held_on`. Current (2026-10-25, build 316): also `hue_rooms_automapped`
  (the one-time Map Rooms By Name has run), `hue_zone_lights` and
  `hue_zone_light_tombstones` (zone lights, build 196),
  `hue_scene_forgotten` (devices Forget Scene let go, #47) and
  `tls_pinned_on` (the Director version that answered `pinned`, #217;
  unencrypted, it is no secret). Current (2026-11-13, #478): more since,
  among them the motion registry (`hue_motion`, `hue_motion_tombstones`,
  `hue_motion_forgotten`, 1.1), the network connection's TLS probe ids
  (`netcheck_next_binding`, `netcheck_removed_below`, #317 and #329), the
  rooms mapped by name (`hue_rooms_auto`) and the moved-bridge follow-up
  (`hue_bridge_last_good_ip`, `hue_bridge_moved`, 1.2), the Hue automation
  record (`hue_automations`, 1.5); on the devices `saved_level` (Restore
  Saved Level, #297), `motion_hold` (#371) and `keypad_follows_migrated`
  (1.6). The names are the `*_KEY` constants and `C4:PersistSetValue`
  calls of the modules.

## Hardware facts of the 2026-10-25 dev pass (build 276, OS 3.4.2, Bridge Pro)

Moved to the archive (history, not current): [Hardware facts of the 2026-10-25 dev pass (build 276, OS 3.4.2, Bridge Pro)](archive/design-history.md#hardware-facts-of-the-2026-10-25-dev-pass-build-276-os-342-bridge-pro).

## Concurrent transfers (verified 2026-10-25)

Moved to the archive (history, not current): [Concurrent transfers (verified 2026-10-25)](archive/design-history.md#concurrent-transfers-verified-2026-10-25).

## Hardware pass of 2026-10-25 night (dev builds 276 and 284, OS 3.4.2)

Moved to the archive (history, not current): [Hardware pass of 2026-10-25 night (dev builds 276 and 284, OS 3.4.2)](archive/design-history.md#hardware-pass-of-2026-10-25-night-dev-builds-276-and-284-os-342).
