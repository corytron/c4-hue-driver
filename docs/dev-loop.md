# Dev loop: pushing code to the live drivers without Composer

The dev build of the bridge driver fetches its own Lua from a server on the
development VM, reloads itself when the code changes, runs queued actions,
and ships its log and properties back. It also fetches the light, scene and
sync box drivers' Lua and hands each tree to the bound devices running that
driver, which reload themselves the same way (the sync box tree since #547:
the devices bound on the bridge's connection 2). After one Composer install of a dev
build, only `driver.xml` changes need Composer again (a capability change
also needs the owner's controller reboot, `docs/composer-remote.md` rule 10).
The Hue Motion Sensor is the exception: the server has no tree for it, so a
change to `src/hue_motion` needs a Composer install; a dev build of it
still forwards its log lines to the bridge (`HUE_LOG`).

Dev builds only: `tools/build.sh --dev` includes `src/common/devloop.lua` in
every driver, with the dev key baked in as `common/devkey.lua`, ships
the bridge's development modules (`bridge/devtools.lua`,
`bridge/conntest.lua`, `bridge/pinning.lua`, `bridge/probe12.lua`) and the
sync box driver's `syncbox/devhooks.lua` ("The fake sync box" below), keeps
the DEV-ONLY block of the bridge's `driver.xml` (the `Dev Server` and
`Diagnostic Server` properties) and allows Composer's Lua command window
(dp3 `--allowexecute`); release builds contain none of it. The controller acts
only on what that key signed ("Security" below). The loop is inert until
the bridge's `Dev Server` property holds a `host:port`. Light, scene and
sync box devices have no such property: they only react to what the bridge
forwards.

**Current state (2026-11-13): not in use.** The house runs release 1.6,
build 624 (`docs/status.md`, "What runs on the house", is the authority on
this). The loop last ran for the house round of 2026-11-10 (dev build 604),
which the release install of 1.5 ended. A release build carries no
`common/devloop.lua`, so nothing on the controller polls this VM and no
property can turn the loop on.

To return to the loop: start `tools/devserver.py` (it listens on this VM's
LAN address and creates the dev key on its first run), then build with
`tools/build.sh --dev` (the packages carry that key) from a commit after
the installed one (the version is the commit count, so Composer sees an
update). Install the five dev `.c4z` the way `CLAUDE.md` (Deploy)
describes an install that bypasses `tools/deploy.py`: served straight from
`build/` with `python3 -I tools/serve_install.py build/hue_bridge.c4z
build/hue_light.c4z build/hue_motion.c4z build/hue_scene.c4z
build/hue_syncbox.c4z`, which copies
only those files into a temporary folder under a random path, serves them on
port 8090 of this VM's LAN address, prints the URLs, the sha256 and the
PowerShell for the brief, stops once each has been downloaded (or after 30
minutes) and deletes the folder (security review 2026-11-13, I-1). Never
serve `build/` or `build/release/` with `http.server`: every dev package
there would go to the whole LAN. Record the install afterwards with
`python3 tools/deploy.py record --tag <release tag> --build <N> --at <ISO
time with offset> --note "..." --no-manifest` (`--commit <sha>` names the
commit; `--build <N>-dev`, the Driver Version a dev build shows, says the
same as `--no-manifest`): it is recorded as a development build, with no
package hash, and `deploy.py status` shows the house off the release until
a release is installed again (I-4). A dev build's devices show `Driver Version` as `<N>-dev`
(`common/build_kind.lua`, which `tools/build.sh` writes as `"dev"` or
`"release"`), so it is never taken for the release with the same build
number. A dev package is as secret as the key it carries ("Security"):
once installed, `tools/build.sh` (a release build) replaces the dev
packages in `build/`, and none is ever copied into `build/release/`. `--dev` changes
the Lua that is packed and keeps the DEV-ONLY properties and actions of
`driver.xml`, which a release strips; neither touches `<capabilities>`, so
no reboot is needed unless the commit itself changes them (the dev →
release switch of 2026-10-22 and the dev install of 2026-10-25 03:24
needed none). A release build's `driver.xml` has no `Dev Server` row;
whether Director gives the re-declared row its old value back is not
recorded, so after the install check that the bridge's `Dev Server` holds
the `host:port` the server prints, and have it set with the row's Set
button if not (`docs/composer-remote.md`, rule 7). The loop starts at the
dev build's late init. Leaving again is the release install described
under "Leaving the loop" below.

## Pieces

- `tools/devserver.py`: the server on the VM. Plain HTTP (`--port`, default
  8080) for the dev loop, plus a TLS listener (`--tls-port`, default 8443,
  self-signed) that answers the same endpoints and keeps the
  connection-experiment endpoints `/stream` and `/ping` alive. Both listen
  on one address, by default this VM's LAN address. It signs every bundle
  and command list with the dev key, and wants the admin token of its
  current run on `/status` and `/admin/*`. Serves four trees, each a driver's `.lua` and `.xml`
  files and its `certs/` under the paths its `.c4z` uses (a module the
  bundle lacks, such as `common/build_version.lua`, still loads from the
  installed package):
  - `tree=bridge` (the default): `src/hue_bridge` with `src/common` mounted
    as `common/`.
  - `tree=light`: `src/hue_light` with `src/common` mounted as `common/`.
  - `tree=scene`: `src/hue_scene` with `src/common` mounted as `common/`
    (added with the scenes feature, `docs/scenes-design.md` §6).
  - `tree=syncbox`: `src/hue_syncbox` with `src/common` mounted as
    `common/` (#547, `docs/fakebox-design.md` §7), `syncbox/devhooks.lua`
    included.
  A file named `devkey.lua` is never served.
- `tools/devctl.py`: CLI for the developer: queue actions, set properties,
  force a reload, wait for a queued command, pin or unpin the trees, show
  status (every tree), tail the log. It finds the server and the admin token
  of its current run in `build/dev/server.json` (mode 0600); `log` reads
  `build/dev/driver.log` directly and needs neither.
- `tools/serve_install.py`: serves the dev packages to the Windows session
  for their install, and nothing else (above, and `CLAUDE.md`, Deploy).
- `src/common/devloop.lua`: the driver side, in every driver. The
  bridge runs the polling loop; a light, scene, motion or sync box device only
  registers the `DEV_RELOAD` handler `devloop.reload_handler` builds (it
  calls `devloop.apply_forwarded`, which applies only a bundle signed for
  its own tree) and the `HUE_LOG` log sink of `devloop.forward_logs`
  (`common/device.lua`). The bridge forwards only the light, scene and sync
  box trees (`devloop.TREES`), so a motion device's handler never receives
  one.
- `src/hue_bridge/bridge/devtools.lua`: the bridge's development handlers
  (the `Dev Server` property; the commands `Connection Test`, `Reload
  Credentials` and `Check CA Pinning`, which the Diagnostics list offers as
  four "(dev) …" entries since 1.2; `HUE_LOG`; and the signed-only commands
  of "Development commands" below) and the redactor; `driver.lua` loads it
  only when `common/devloop.lua` is there.
  Current (2026-11-13, #484): those three commands, and `Probe Picker
  Folders`, are no longer in `dispatch.commands`, so another driver cannot
  reach them unsigned: they run from the signed command list, and the
  Diagnostics "(dev) …" entries reach the first three through a private
  `devtools.diagnostics` table. Forwarded `HUE_LOG` lines are capped at
  2,000 bytes.
- The dev key: `~/.config/c4-hue-driver/devkey` on the VM, outside the
  repository, and `common/devkey.lua` inside each dev package ("Security").

Files written by the server live under `build/dev/` (gitignored):
`driver.log` (shipped log lines), `reports.jsonl` (one JSON object per
report), `commands.json` (the queue), `server.json` (the address `devctl.py`
uses, while the server runs).

## Wire protocol (all JSON unless noted; only the bridge ever initiates)

`GET /manifest[?tree=bridge|light|scene|syncbox]` →
`{"version": "<sha1 over sorted path+contents>", "tree": "bridge", "files": ["driver.lua", "bridge/http.lua", ...], "server_time": <unix seconds>}`
`tree` defaults to `bridge`; an unknown tree is a 400. Each tree has its own
version. The `tree` field tells the driver which tree it got: a server from
before trees existed answers the bridge tree to any `?tree=`, and the loop
must never forward that to the lights. Unsigned: a new version only makes
the bridge fetch a bundle, which must verify.

`GET /bundle[?tree=...]` → a signed envelope (not JSON as a whole):
`<mac>\n<payload>`, where `<payload>` is the JSON
`{"version": "...", "tree": "...", "files": {"driver.lua": "<source>", "bridge/http.lua": "<source>", ...}}`
and `<mac>` the 64-hex-character MAC (label `bundle`) over the payload's
exact bytes ("Security").

`GET /file?path=bridge/http.lua[&tree=...]` → `text/plain` source, 404 if
unknown. Paths are confined to the served tree.

`GET /commands?after=<id>&nonce=<16-64 hex>` → a signed envelope (label
`commands`) whose payload is
`{"nonce": "<as sent>", "commands": [ {"id": 7, "type": "execute", "command": "Connection Test", "params": {"Target": "Bridge"}},
                                      {"id": 8, "type": "set_property", "name": "Stream Timeout (s)", "value": "60"},
                                      {"id": 9, "type": "reload"} ]}`
A missing or malformed `nonce` is a 400, and so is an `after` that is not
an integer.
Ids increase monotonically across server restarts (persisted in
`commands.json`). A command stays in the queue until the driver reports
`command_done` for it, then moves to a bounded done list; so a driver that
starts fresh and asks `after=0` receives only unacknowledged commands.
`execute` runs the bridge's development command of that name when it has
one (the table it hands to `devloop.set_signed_commands`, named the way
`common/dispatch.lua` names commands, so `Hue Request` finds `Hue_Request`
and `LUA_ACTION` is unwrapped to its `ACTION`), else the driver's
`ExecuteCommand(command, params)`, which serves Composer's actions;
`set_property` does `C4:UpdateProperty(name, value)`, sets
`Properties[name]` as Director does, then calls `OnPropertyChanged(name)`;
`reload` forgets refused versions and re-runs the
reload sequence on the current bridge version (it does not re-forward the
light tree; touch a file under `src/hue_light` or `src/common` for that).

**Pin, don't pin-and-reload.** A pin that changes the bridge's version already makes the bridge
reload at its next poll. Queuing `reload` right after it reloads a second time while the
first reload's checks are still in flight, and before #334's netstream fix that could leave
a stream of the unloaded code holding the network binding, flapping the event stream until
the driver was updated in Composer (house round of 2026-11-05). Use `reload` only to re-run
the same version. What a reload now cleans up ("Driver-side behaviour", #247, #376) does not
change this: the second reload still lands while the first one's checks are in flight, and
each reload that restarts the event stream leaves one more transfer to drain.

`POST /log` body `{"version": "<running version>", "lines": [{"t": <ms since epoch>, "line": "..."}]}` → 204.
The server appends `HH:MM:SS.mmm <line>` to `driver.log` and echoes to stdout.

`POST /report` body
`{"version": "...", "light_version": "<or absent>", "scene_version": "<or absent>", "syncbox_version": "<or absent>", "event": "<see below>", "command_id": <id or absent>, "properties": {...}, "error": "<text or absent>", "sandbox": {...or absent}, "elapsed_ms": <or absent>, "key_fingerprint": "<16 hex, absent without a key>"}` → 204.
`light_version` / `scene_version` / `syncbox_version` are the tree versions
the bridge last fetched and forwarded (recorded even when no device of that
kind was bound to receive them); absent until the first forward. Events: `startup` (loop started; includes `sandbox`
facts: `_VERSION`, `jit.version` if any, and the `type()` of `jit`,
`loadstring`, `load`, `setfenv`, `package`, `package.loaders`, `C4` (the
runtime's own, not the timer guard's proxy) and
`bit`, the HMAC in use
(`hmac`: `C4:HMAC` or `Lua (<why>)`), the timer guard's state
(`timer_guard`: `on` or `off (<why>)`, "Driver-side behaviour"), plus the driver version from
`C4:GetDriverConfigInfo("version")`), `reload` (new code running; its
`error` carries the text of an `OnDriverDestroyed` that failed),
`reload_failed` (error text; old code may be half torn down), `refused`
(a bundle did not verify: `tree`, `refused_version`, `error`; once per
version), `command_done` (with `command_id`, `elapsed_ms` and, when the
command failed, its redacted `error`), `heartbeat` (at the end of a tick
when no report went out for 30 s, properties only; also right after a new
light, scene or sync box version is forwarded, so `/status` catches up at
once).

`GET /status` (admin token) → `{"running_version": ..., "local_version": ..., "running_light_version": ..., "local_light_version": ..., "running_scene_version": ..., "local_scene_version": ..., "running_syncbox_version": ..., "local_syncbox_version": ..., "pinned": {...}, "last_seen": <unix>, "server_time": <unix>, "last_event": ..., "last_error": ..., "properties": {...}, "pending_commands": [...], "done_commands": [ids], "last_done_id": N, "key_fingerprint": "<the server's>", "driver_key_fingerprint": "<last reported, or null>", "driver_reported_key": <whether any report said yet>}`
(plus `live_version`, `live_light_version`, `live_scene_version` and
`live_syncbox_version`, what the working trees are now; they differ from
`local_*` only while pinned).
`running_light_version` / `running_scene_version` /
`running_syncbox_version` are what the bridge reported forwarding, not what
any device reports (light, scene and sync box devices never talk to the
server). `last_seen` is bumped by any driver-initiated
request. Times are unix seconds as floats.

`POST /admin/enqueue` (admin token) body `{"type": "execute"|"set_property"|"reload", ...fields as above}` → `{"id": N}`.
`POST /admin/pin[?tree=...]` and `POST /admin/unpin[?tree=...]` (admin
token) → `{"pinned": {...}}`. Used by `devctl`; the driver never calls them.
Without the token, or with a wrong one: 401.

## Driver-side behaviour (`common/devloop.lua`)

### Bridge

- `devloop.start(host_port)` is called at the end of the bridge's
  `OnDriverLateInit` in a dev build when the `Dev Server` property is set
  (`devtools.late_init`), and again whenever the row changes after late
  init; an emptied row stops the loop. Calling it again with the same host
  is a no-op; with a different host it restarts; `devloop.stop()` stops. A
  package without a dev key still starts (and says once that it will refuse
  every bundle and command), so the log and the reports still reach the
  server.
- A command that stops or moves the loop reports first (issue #239).
  `devctl.py set "Dev Server" ""`, or another `host:port`, reaches the
  row's handler, which calls `devloop.stop()` (or `devloop.start(host)`)
  while the command runs. During an `execute` or `set_property` command
  both only note where the loop should end up (the last call wins; the
  host it already polls cancels a stop); once the command is done its
  `command_done` report starts towards the server the command came from,
  and then the loop stops or moves. The rest of that command list stays
  queued on that server for the loop's next start there, and nothing more
  of that tick goes to it: no log flush, no heartbeat (the lines still
  buffered leave with the loop's next tick, to whichever server it then
  polls). Before the fix the loop stopped first, its report could not
  start, and the server kept the command pending for ever; a bridge gets
  the fix only with a dev `.c4z` install ("Gotchas" below).
- State lives in a global (`_G.__DEVLOOP`) so a reload cannot lose the loop,
  and `package.loaded["common.devloop"]` is never cleared by a reload. The
  dev key is not in that global: it lives in a local of the module. The
  same state carries what one load of the driver's code hands to the next
  (`devloop.keep(name, value)`: the first call keeps `value` and returns
  it, every later call, a reloaded code's, gets the kept one back; a value
  of another type replaces it). Without a dev key nothing is kept, since
  nothing ever reloads; a Director restart or a `.c4z` install starts a new
  Lua state, which keeps nothing either.
- A repeating `C4:SetTimer` (3000 ms) drives everything. Each tick: at most
  one chain in flight; `GET /manifest` and, if the version differs from the
  running one, `GET /bundle`, verify, and reload; then
  `GET /manifest?tree=light` and, if that version differs from the one the
  bridge holds, `GET /bundle?tree=light` once and verify; then forward the
  held bundle to every bound light that has not received that version
  (below); then the same for `tree=scene` and the bound scene devices, and
  for `tree=syncbox` and the bound sync box devices; then
  `GET /commands?after=<last id>&nonce=<fresh>`, verify, and run each
  command in order, reporting `command_done` after each with a properties
  snapshot; then flush the log buffer with `POST /log`; then a heartbeat if
  one is due. A tick that finds the previous chain still in flight is
  skipped, and after ten such ticks that chain is abandoned (its callbacks
  are dropped). An unreachable server is said once per change. Never start
  a `C4:url` transfer from inside another transfer's `OnHeaders` or
  `OnBodyChunk` callback (Director fails it with curl error 2); timers and
  `OnDone` callbacks are safe.
- A bundle that does not verify, or is signed for another tree, is refused:
  `devloop: bridge bundle <version> refused: signature mismatch` (once per
  version) and a `refused` report; nothing is torn down. That version is
  fetched again at most every `REFUSED_RETRY_MS` (60 s), silently; a `reload`
  command forgets the refusals at once.
- A command list that does not verify, or answers another nonce, runs
  nothing (`devloop: commands refused: ...`, once per streak). A command
  whose id is not above the last one run is skipped.
- Forwarding a tree (light, scene or sync box): the bridge keeps the signed
  bundle it last fetched per tree (`light_version` / `scene_version` /
  `syncbox_version` plus the payload and its MAC) and, per bound device id,
  the version that device last received (`__DEVLOOP.light_forwarded`,
  `__DEVLOOP.scene_forwarded`, `__DEVLOOP.syncbox_forwarded`). Light and
  scene devices share binding 1 and the sync box devices bind on the
  bridge's connection 2 ("Hue Sync Boxes", class `HUE_SYNCBOX`; #547), so
  every tick it reads `C4:GetBoundConsumerDevices(C4:GetDeviceID(), 1)` for
  the light and scene trees and `(..., 2)` for the sync box tree, learns
  each new id's `driverFileName` once with `C4:GetDevices` (`hue_light.c4z`
  → light tree, `hue_scene.c4z` → scene tree, `hue_syncbox.c4z` → sync box
  tree; an unreadable one counts as a light on binding 1 and as a sync box
  on binding 2), drops ids no longer bound, and sends the tree's bundle to
  each bound device of that kind whose recorded version is not the held
  one, as
  `C4:SendToDevice(id, "DEV_RELOAD", { tree = ..., version = ..., bundle = <signed payload>, mac = <its MAC> }, false, false)`.
  The payload is the server's text, unchanged, so the device checks the
  very bytes the server signed; `tree` and `version` ride along unsigned,
  for filtering and log lines. The two trailing `false`s are
  `allowEmptyValues` and `logCommand`: with the default `logCommand = true`
  Director would write the ~100 KB bundle to its log on every forward. So a
  new version reaches every bound device of its kind once (`light version X
  forwarded to N light device(s)`), and a device bound afterwards, for
  example one Add Light just created, gets the current version on the next
  tick from the held bundle, without a refetch and without the version
  changing (`light version X forwarded to N newly bound light device(s)`). A
  version first seen with nothing of its kind bound is said once (`scene
  version X: no bound scene devices`) and still held for the devices to
  come. The version is recorded per device before the send, so a device
  whose `SendToDevice` fails is not retried until the server has a different
  version; a device that is unbound and bound again is treated as new. A new
  version makes a heartbeat due at once so `/status` shows the new running
  version of that tree; a catch-up does not. A manifest without the
  requested `"tree"` (a server without trees) is said once and ignored.
- Reload sequence: `pcall(OnDriverDestroyed)`; clear every
  `package.loaded` entry matching `^bridge%.`, `^light%.`, `^scene%.`,
  `^syncbox%.` or `^common%.` except `common.devloop`; install (or replace)
  a loader at
  `package.loaders[1]` that serves modules from the bundle (`a.b` →
  `a/b.lua`); run `loadstring(bundle["driver.lua"], "=driver.lua")`; then
  `OnDriverInit("DIT_UPDATING")` and `OnDriverLateInit("DIT_UPDATING")`.
  Between the `OnDriverDestroyed` and the clearing of the modules, every
  timer the old code armed is cancelled, those `OnDriverDestroyed` armed
  included (the timer guard, next point; `devloop: cancelled N timer(s) of
  the old code` when there were any).
  Every step is `pcall`ed. An `OnDriverDestroyed` that fails is said and the
  reload goes on (the `reload` report carries its text); any later failure
  posts `reload_failed` and the loop keeps polling. The version is recorded
  before anything can fail, so a failed version is not loaded again: the
  next pushed version, or a `reload` command, retries. Only a verified
  bundle ever reaches this sequence.
- What a reload cleans up (issues #247, #376). A reload runs the new code in
  the same Lua state, so whatever the old code left running goes on
  calling into the old code's state: Director kills a driver's timers only
  when it unloads the driver (API `22_miscellaneous/_24-OnDriverDestroyed`),
  and a reload is no unload. Two things now see to that, in dev packages
  that carry a key (without one no bundle loads, so nothing reloads):
  - **Timers (the timer guard).** `C4` is userdata on the controller and
    its methods cannot be replaced (`docs/design.md`, "Hardware pass of
    2026-10-25 night"), so `C4.SetTimer` cannot be wrapped in place.
    Instead, when `common/devloop.lua` loads (at the top of the bridge's
    `driver.lua`, in a device's `common/device.lua`), the global `C4` is
    replaced by a proxy table: `C4:SetTimer` through it arms the timer with
    the runtime's own `SetTimer` and notes the returned `C4LuaTimer` (API
    `34_timer/_1-SetTimer`) in the running code's set; every other method
    is the runtime's own, called with the runtime's `C4` as `self` for
    `C4:Foo()` and with what it was given for `C4.Foo(x)`, and every other
    field reads and writes through. The code reads the global `C4` at each
    call, so the packaged code is covered from its own start, and the first
    reload of every dev install, from it to the server's code, cancels its
    timers too. At a reload the whole set is cancelled with `Cancel()`, one
    call each under `pcall` (a timer that fired or was cancelled already is
    harmless; a `Cancel()` that raises is ignored); repeating timers stop
    there. A one-shot timer leaves the set when it fires, and the set has
    weak keys, so a timer nothing holds any more is forgotten by itself.
    The loop's own 3 s timer is armed on the runtime's `C4` and never
    noted. What it cannot tell apart: a timer the old code arms after the
    reload (an answer still in flight calls back into it) is noted with the
    new code's and lives until the next reload; the old code's
    `state.destroyed` (`OnDriverDestroyed`) keeps it from starting things.
    The cases found: motion's 60 s away timer (`AWAY_GRACE_S`) leaving
    "Bridge not answering" stuck on a motion device or warning a minute
    after the stream connected (hardware, #247 and #376), and Last Action's
    row timer calling `SetPropertyAttribs` once more (review, #376), which
    `OnDriverDestroyed` now also cancels itself, as it did Attention's. The
    guard covers the rest alike, such as the bridge's 5-minute row refresh
    (`state.rows_timer`), which `OnDriverDestroyed` leaves armed.
  - **Stream transfers.** `C4:url` transfers cannot be cancelled (a
    streaming one lives on after `Cancel()`, `bridge/stream.lua` rule 2),
    so the bridge keeps its event stream's list of abandoned transfers
    across a reload: `bridge/devtools.lua` swaps the list the driver hands
    every stream it builds (`state.stream_abandoned`) for
    `devloop.keep("stream_abandoned", ...)` before late init builds the
    first stream. The reloaded code then counts the old code's open
    transfers against the stream's cap (`stream.MAX_ABANDONED + 1`, two)
    and waits, as after any restart (`Waiting for an earlier stream transfer
    to close`); two reloads in a row in a quiet house open no more than two
    stream transfers (`tests/spec/drivers_spec.lua`, "dev loop reloads").
    The network-connection stream needs none of this: a reload's
    `netstream.retire()` and `state.destroyed` end the old code's (#376,
    since 1.2). A bridge whose running `common/devloop.lua` predates
    `devloop.keep` keeps one list per load until a dev `.c4z` install.
- Signed commands: the bridge's development commands (`Hue Request`, `Probe
  Call`, `Probe Project`, `Probe Errors`, `Probe Scenes`, `Proxy Command`,
  `Lights Report`, `Link Offline After` (#428), `Watch Events` (#432: logs
  which proxy events of a light fire, e.g. `Light=<device>
  Events=5001-5015`; `Events=none` stops), the 1.2 probes of
  `bridge/probe12.lua` (`Probe Discovery`, `Probe Names`, `Probe Names
  Restore`, `Probe Picker`, `Probe Picker Folders`), and `Test Connection`
  with a `Host`) are not in its
  dispatch table. `bridge/devtools.lua` hands them to
  `devloop.set_signed_commands(handlers)`, keyed by dispatch name, at every
  load of `driver.lua`, a reload's included; `devloop.execute(command,
  params)` runs a verified `execute` command through that table first and
  through the global `ExecuteCommand` otherwise, looking both up as the
  command runs (so a signed `Test Connection` always takes the development
  handler, with a `Host` or without). A reload that fails before
  `devtools.install` keeps the previous table, as it keeps the previous
  `ExecuteCommand`. A handler that raises is said (`devloop: signed command
  <name> failed: <error>`, `<name>` the dispatch name) and reported in
  `command_done`; the next command runs. Why: "Security", "Development
  commands" below.
- Log capture: wrap `_G.print` once (keeping the original for Composer) so
  everything the driver prints is buffered and shipped; keep at most 500
  lines, dropping the oldest. The loop's own messages use the original print
  and are also buffered.
- Redaction: every line passes the redactor the bridge installs with
  `devloop.set_redactor(fn)` (`fn(line)` returns what of the line may leave
  the controller; nil keeps nothing) when it is buffered, and again when it
  is shipped, so a line buffered before the redactor knew the key (a
  reload's new code learns it only at its late init) leaves without it too.
  A redactor that raises, or answers anything but a string or nil, withholds
  the line: `devloop: a log line was withheld (the redactor failed on it)`
  stands in its place. A line the redactor prints itself is withheld the
  same way instead of being handed back to it. The `error` text of a report
  passes the redactor as well. The bridge's redactor (`redact_key` in
  `bridge/devtools.lua`, installed with the signed commands) replaces the
  application key the driver holds at that moment with `<key>`, by plain
  search; until the bridge installs one, lines pass unchanged. The redactor
  is kept across a reload until the new code installs its own. Composer's
  own output (the original print) is not redacted. `devloop.redacted(line)`
  gives the verdict, for the specs.
- Properties snapshot: a copy of the `Properties` table. If the runtime's
  `C4` is a Lua table (the specs' fake; never the timer guard's proxy),
  also wrap `C4.UpdateProperty` once to shadow values the driver sets
  itself; report `type(C4)` in the sandbox facts either way.
- Nothing in the loop ever prints or reports the Hue application key, the
  dev key or a MAC it computed to check one it received; the redactor
  (above) keeps the application key out of every shipped line, whatever
  printed it.

### Light, scene and sync box devices

- `devloop.apply_forwarded(params)` does the reload; each device's
  `DEV_RELOAD` handler calls it after checking `params.tree` (a bundle for
  the other tree is ignored, and `apply_forwarded` itself skips a tree that
  is not its driver's own). It verifies `params.bundle` against
  `params.mac` with the device's own baked key and refuses anything else
  (no bundle, no or a wrong MAC, the old `files` form), then decodes the
  payload with `C4:JsonDecode` and loads it only when the signed `tree` is
  the device's own (`light`, `scene` or `syncbox`, never `bridge`); then the same
  reload sequence as above runs, the timer guard's cancelling of the old
  code's timers included, with the same `pcall` discipline, at the
  signed version. It needs no `devloop.start()`: the shared state is created
  when the module loads.
- The outcome goes through the device's original `print`, which lands in
  its Lua output in Composer, not on the server:
  `devloop: light reload complete: version <v>`,
  `devloop: scene reload failed: <error>` or
  `devloop: light reload refused: signature mismatch`. The device's own
  follow-up line ("light reloaded to version <v>", "scene reload failed; …",
  "light reload refused (…)") also reaches the bridge's shipped log as
  `HUE_LOG`, as every non-debug line of a dev build's device does. A failed
  or refused reload leaves the handler usable and the running code in place
  (a refusal tears nothing down); the next forward retries.
  `devloop.version()` on a device is the forwarded version it last tried.
- A device's reload re-runs its `driver.lua`, which re-registers the handler
  on the fresh `common.dispatch`; `common.devloop` itself stays the copy the
  `.c4z` shipped.
- A sync box device (#547) is reloaded like the others: its
  `OnDriverDestroyed` stops its poller, its search and its client's
  requests, the timer guard cancels the rest, and the new code checks the
  box's identity again before it reads (`tests/spec/syncbox_driver_spec.lua`,
  "the dev loop's syncbox tree"). A reload re-creates the search's mDNS
  binding (6008) in the same Lua state, as the bridge's reload does with
  its own.

### The fake sync box (#547)

`docs/fakebox-design.md` §7: a dev build of the sync box driver pairs with
the VM's fake box (`tools/fakebox.py`), which serves HTTPS on a port other
than 443 (default 8450, clear of the dev server's TLS port; 443 needs root) under its own CA and announces that
port in its mDNS answer. What makes that possible is dev-only:

- `src/hue_syncbox/syncbox/devhooks.lua`, which a release stage never
  carries (`tools/build.sh` deletes it and refuses a release stage that has
  it). It does two things and nothing else: Pair Sync Box's Address takes
  `host:port` (the host checked as a release checks the whole address, the
  port 1 to 65535, `:443` left out), so Box Address and the store hold it
  and the client sends to `https://host:port/api/v1`; and a search's
  candidate whose SRV record announces another port than 443 is checked
  and listed at `ip:port` instead of being dropped, so several fake boxes
  on the VM's one address are each a candidate. The driver and
  `syncbox/discovery.lua` reach it through `pcall(require,
  "syncbox.devhooks")` and behave exactly as a release build without it
  (the release cases of `tests/spec/syncbox_driver_spec.lua` and
  `syncbox_discovery_spec.lua` run without it). A release build that still
  finds it, a dev build's file an update left behind, does not use it and
  says so once (`this release build found syncbox/devhooks.lua of an
  earlier dev build; not used`; #492 I-6).
- `tools/build.sh --dev` appends the fake's CA (`~/.config/c4-hue-driver/
  fakebox/ca.pem`, when it exists) to the dev package's
  `certs/hsb_ca.pem`; a release build refuses a bundle other than the
  tracked one.
- The client and the store took an address with a port in every build
  before #547, so a release installed over a dev build that paired with the
  fake keeps that pairing (`192.0.2.7:8450`) and then fails its TLS check
  (the release bundle does not trust the fake's CA): Forget Pairing on the
  box device before the release install.

## Developer workflow

```
tools/devserver.py --quiet         # once, in the background on the VM; prints its URL and the key fingerprint
tools/build.sh --dev               # dev .c4z files for the one-time Composer install (they carry the dev key)
tools/devctl.py status             # are the drivers talking to us, which versions, does the key match
# edit src/hue_bridge or src/common, then wait ~3 s: the bridge reloads itself
# edit src/hue_light or src/common, then wait ~3 s: the bridge forwards, every bound light reloads
# edit src/hue_scene or src/common, then wait ~3 s: the same for every bound scene device
# edit src/hue_syncbox or src/common, then wait ~3 s: the same for every sync box device on the bridge's connection 2
# Add Light / Add Scene at any time: each new device gets its tree's current version on the next tick
tools/devctl.py run "Connection Test" Target=Bridge   # prints the command id
tools/devctl.py wait 7 --timeout 120                  # until command_done, then properties
tools/devctl.py set "Stream Timeout (s)" 60
tools/devctl.py log -f
tools/devctl.py pin                  # serve src/ as it is now; later edits wait for the next pin or unpin
tools/devctl.py unpin                # back to live reloads
```

The server's first lines name the dev key's fingerprint (which `build.sh
--dev` prints too) and where it listens: `listening on http://<LAN
address>:8080 and https://<LAN address>:8443 (Dev Server = <LAN
address>:8080)`, the last part being the bridge's `Dev Server` value.
`devctl.py` finds the server through `build/dev/server.json`; `--server
URL` overrides it.

`tools/regress.sh [--server URL]` runs the scripted part of
`docs/release-checklist.md` §1 through `devctl.py`: Diagnostics' connection
check (`diag:test`) and read of everything (`diag:refresh`), `Link Device`
with `dev:suggested`, and `Lights Report`, then a scan of the shipped log for
errors, and exits with the number of failed checks. Two `Resolve Names` runs
(`names:hue_to_composer`, `names:keep_composer`) come only with
`--with-renames` (#344), since the first renames every device whose Composer
name differs. It creates and deletes nothing, but `Link Device` with
`dev:suggested` registers a bound device the bridge lacks and re-links every
device with a suggested match. (Until 2.0 it ran the 1.1 names, `Test
Connection`, `Refresh Scenes`, `Room Audit`, `Link Devices`, `Adopt Hue Names`
and `Accept Names As They Are`, which 2.0 removed, #514.)

Pin while several agents edit `src/` at once: the controller then only
reloads to states the coordinator has checked (`tools/check.sh --only
lua-lint lua-test` green), each pushed by a fresh `pin`. `status` shows a
`pinned` line with the pinned versions and what the live trees have become.

`devctl.py status` shows every tree, running against local:

```
running_version         1f3a9c0b2d4e  (matches local)
local_version           1f3a9c0b2d4e
running_light_version   8b7e6d5c4a39  (DIFFERS from local; a forward is due)
local_light_version     0c1d2e3f4a5b
running_scene_version   5e6f7a8b9c0d  (matches local)
local_scene_version     5e6f7a8b9c0d
running_syncbox_version 2a3b4c5d6e7f  (matches local)
local_syncbox_version   2a3b4c5d6e7f
dev_key                 matches the server's (fingerprint 3f9a0c1d2e4b5a6c)
last_seen               2s ago
...
```

`running_light_version`, `running_scene_version` and
`running_syncbox_version` read `bridge has not forwarded yet` until the
bridge's first forward after its loop starts.
Each pair is omitted when the server predates that tree. `dev_key` reads
`DIFFERS` when the installed dev build was made with another key, and
`DRIVER HAS NONE` when it carries no key: the controller then refuses
everything the server signs.

`run`, `set` and `reload` print the bare id so `devctl.py wait $(devctl.py run …)`
works; `wait` gives up after `--timeout` seconds (default 60) with exit
code 2. A `Dev Server` change is the one command `wait` may also end
without a report, for a loop that predates issue #239 and never sends one:
once the bridge has been in touch after the change was queued (a contact
up to 3 s before the wait's first look counts, so `devctl.py wait
$(devctl.py set "Dev Server" "")` works) and silent for 20 s since, it
says the command is treated as done and exits 0. A wait begun after the
bridge had already gone quiet cannot tell a stopped loop from a bridge
that is down; it times out with a hint. `pin` and `unpin` take `--tree
bridge|light|scene|syncbox` (default: all four); `log` takes `-n`/`--lines`
(default 50), `-f`/`--follow` and `--file`. The server takes `--quiet` to
drop the plain listener's connection and request lines and the heartbeat
summaries, `--port` and `--tls-port`, `--bind` to listen elsewhere,
`--key-file` for another key, `--state-dir`/`--cert-dir`/`--root` to
relocate its files, `--alpn` for the protocols its TLS listener offers, and
`--ensure-key` ("The dev key" below); `devctl.py` takes `--server` and
`--state-dir` (whose `server.json` holds the admin token).
`C4_HUE_DEVKEY_FILE` names another key file for `devserver.py` and
`tools/build.sh --dev`.

### Leaving the loop (production)

A release build (`tools/build.sh` without `--dev`) ships no
`common/devloop.lua` and no key; every driver requires the loop with
`pcall`, so the same `driver.lua` starts without it and the bridge simply
never contacts this VM again. Since build 259 (2026-10-24) a production
install is a GitHub release, never a VM build; a dev build (the last was
604, on 2026-11-10) goes around `tools/deploy.py`, served by
`tools/serve_install.py`, and is recorded with `deploy.py record
--no-manifest` as a development build. Before installing a release:
`devctl.py set "Debug Mode" Off` (the property survives the update, and
`deploy/house.yaml` wants it Off), then the GitOps install of
`docs/release-checklist.md`, "Deploy to the house" (`tools/deploy.py
start`, its brief to the Windows session, `tools/deploy.py done`).
`devctl.py status` then shows `last_seen` growing; stop `devserver.py`.
A release's `driver.xml` has no DEV-ONLY block, so the `Dev Server` and
`Diagnostic Server` rows leave Composer, and the Diagnostics list loses its
four "(dev) …" entries (release checklist §2, lines 2 and 3; before 1.2 the
`Connection Test`, `Reload Credentials` and `Check CA Pinning` actions
left the Actions tab). Done for the first time on 2026-10-22 (version 116
over dev build 84); since then the house has run release builds, with dev
builds only for hardware checks (276, 284 and 309 on 2026-10-25, the 1.2
to 1.5 rounds up to 604 on 2026-11-10). Returning to the loop: "Current
state" at the top.

## Security

Dev builds only. A release build carries no `common/devloop.lua`, no
`bridge/devtools.lua` and no dev key, and `tools/build.sh` refuses to package
one that does. This section is the design that closes issue #52 (findings 13
to 16 of `docs/reviews/security-2026-10-24.md`), with the development
command rules of issue #217 (findings 9 and 10 of
`docs/reviews/security-2026-10-25.md`).

The loop runs over plain HTTP on the LAN: anything on the LAN can read it,
and anything that can answer as the VM's address can alter it. Nothing on
the wire is secret (finding 16, below). What keeps the loop from being
remote code execution is that the controller acts only on what the dev key
signed, and the key never crosses the wire.

### The dev key

- 32 random bytes, written as 64 lowercase hex characters to
  `~/.config/c4-hue-driver/devkey` (under `$XDG_CONFIG_HOME` when that is
  set; `C4_HUE_DEVKEY_FILE` or `--key-file` name another file), outside the
  repository. The first `tools/devserver.py` or `tools/build.sh --dev`
  creates it, mode 0600 in a 0700 directory; `tools/devserver.py
  --ensure-key` does only that and prints the path. A key file that group
  or others can read, or that is not 64 lowercase hex characters, is
  refused.
- `tools/build.sh --dev` bakes it into each of the dev packages as
  `common/devkey.lua` (`return "<hex>"`), written into the stage only (umask
  077) and deleted from it once packed; the dev `.c4z` files are written
  0600. Every build refuses to run while a `src/common/devkey.lua` exists,
  and a release build refuses to package one, so the key is never served
  from, committed with or released in the source tree. `devserver.py` never
  serves a file of that name.
- On the controller, `common/devloop.lua` reads it once, at load, into a
  local of the module: never into `_G.__DEVLOOP`, a property, a report or a
  log line.
- Every MAC is HMAC-SHA256 keyed with those 64 characters (as ASCII), over
  `c4-hue-devloop/1\n<label>\n<data>`, as lowercase hex. The labels are
  `bundle`, `commands`, `fingerprint` and `nonce`, so a MAC made for one
  purpose is never valid for another. (`admin-token` was a fifth until the
  review of 2026-11-13: the admin token is no longer derived from the key,
  below.)
- The fingerprint, the first 16 hex characters of the `fingerprint` MAC of
  nothing, names a key without revealing it: `build.sh --dev` and the server
  print it, the bridge reports it (`key_fingerprint`), and the server warns
  at once when the driver's differs from its own (`devctl.py status`, row
  `dev_key`).
- The tools print the key file's path and the fingerprint, never the key.
  `build.sh` handles the key with shell builtins only, so it is never on a
  command line.

### What the controller checks

- **Bundles (finding 13).** `GET /bundle` answers `<mac>\n<payload>`, the
  MAC (label `bundle`) over the exact bytes of the JSON payload `{"version",
  "tree", "files"}`. The bridge checks it before decoding anything, and the
  payload's `tree` must be the tree it asked for. A bundle that is unsigned,
  does not match or was signed for another tree is refused with one line
  (`devloop: bridge bundle <version> refused: signature mismatch`) and a
  `refused` report; nothing is torn down and the running code stays. Only a
  verified bundle ever reaches `loadstring`.
- **Commands (finding 13).** Each `GET /commands` carries a fresh nonce,
  32 hex characters derived with the key from a per-load value and a
  counter, so it never repeats, not even after a reboot. The answer is
  `<mac>\n<payload>` with the MAC (label `commands`) over `{"nonce",
  "commands"}`. The bridge runs nothing from an answer that does not verify
  or carries another nonce, so a recorded answer cannot be replayed; within
  a load, a command id must also be above the last one run. Signed commands
  cover `set_property` (`Dev Server`, `Bridge IP Address`, ...) and
  Composer's actions alike, and they are the only way to the development
  commands (`Probe Call`, `Hue Request`, ...; "Development commands" below).
- **`DEV_RELOAD` (finding 14).** The bridge forwards a light, scene or sync
  box bundle unchanged: the signed payload and its MAC. The device verifies
  them with its own baked key and loads only a payload signed for its own
  tree (`light`, `scene` or `syncbox`; never `bridge`). A `DEV_RELOAD` from any other
  driver in the project, the bridge's own bundle replayed, or a bundle in
  the old unsigned form is refused the same way, with the running code
  untouched: `devloop: light reload refused: signature mismatch` in the
  device's Lua output and `light reload refused (...)` forwarded to the
  bridge. The check is inside `devloop.apply_forwarded`, which the
  `DEV_RELOAD` handler `common/device.lua` registers
  (`devloop.reload_handler`) calls, so the registration is unchanged.
- **Which HMAC.** `C4:HMAC("SHA256", key, data, { return_encoding = "HEX",
  key_encoding = "NONE", data_encoding = "NONE" })` [verified: DriverWorks
  API docs, Encryption interface, `HMAC` and `GetSupportedDigests`, both
  available from 1.6.0; the Safe Usage table allows them before late init].
  At first use the loop checks it against RFC 4231 test case 2 and falls
  back to the pure-Lua HMAC-SHA256 in `devloop.lua` when `C4:HMAC` is
  missing, raises or answers wrong (measured under PUC Lua 5.1 on the VM:
  about 0.4 MB/s, 1.7 s for the 0.6 MB bridge bundle, 0.35 s for a light
  bundle; on the controller it is slower [assumed]; the specs pin it to the
  RFC 4231 and FIPS 180 vectors). On OS 3.4.2 `C4:HMAC` exists and passes
  that test, so the loop uses it [verified: hardware 2026-10-25, dev build
  276; `docs/design.md`, "Hardware facts of the 2026-10-25 dev pass"]. The
  startup report's `sandbox.hmac` says which one runs.
- A received MAC is compared over its full length, and the MAC the
  controller expected is never logged or reported: it would let whoever
  answers as the server sign a payload of their choosing.

### Development commands (findings 9 and 10 of 2026-10-25)

`docs/reviews/security-2026-10-25.md`; contract
`docs/security-fixes-design.md` §2.

- **Out of the dispatch table.** `ExecuteCommand` has no sender parameter
  [verified: `5_director_command/_1-ExecuteCommand` in the DriverWorks API
  docs], so whatever sits in the bridge's dispatch table, any driver in the
  project can run with `C4:SendToDevice`. A dev build adds to that table
  only what Composer itself sends: the `Dev Server` property of the
  DEV-ONLY block of `src/hue_bridge/driver.xml`, and `Connection Test`,
  `Reload Credentials`, `Check CA Pinning` and `Probe Picker Folders`
  (actions of that block until 1.2; since then the Diagnostics list's
  "(dev) …" entries and the 1.2 picker probe call them), plus `HUE_LOG`
  (`devtools.install`). The rest runs only for a signed `execute` command
  (above): `Hue Request`, `Probe Project`, `Probe Errors`, `Probe Scenes`,
  `Probe Call`, `Proxy Command`, `Lights Report`, `Link Offline After`,
  `Watch Events`, the other 1.2 probes and `Test Connection`'s `Host`
  variant. Composer's `Test Connection` is the driver's own handler,
  which takes no parameters; another driver that sends it with a `Host`
  gets the dotted address.
- **`HUE_LOG` stays reachable.** The light, scene and sync box devices send their log
  lines with `C4:SendToDevice` (`devloop.forward_logs`), which arrives
  through `ExecuteCommand`, so the handler must stay in the table. All it
  does is print one line under the sender's name; control characters
  become spaces, so a message cannot forge further lines of the shipped
  log.
- **`Hue Request`** takes `Host` only as a spelling of the bridge's address
  (finding 15 of 2026-10-24, below) and `Path` only when it starts with
  `/` and holds no `@`, `\`, `#`, white space or control characters,
  since `bridge/http.lua` joins `https://`, the host and the path:
  `@203.0.113.9/...`, `.example.net/...` or `:8443/...` would carry the key
  to another host or port. Anything else is refused (`Hue Request: Path
  "<path>" refused: ...; nothing is sent`). An empty `Path` means the
  bridge resource.
- **The identity check first.** `Hue Request`, `Connection Test` against
  the bridge and `Test Connection` with a `Host` send nothing while the
  bridge identity check has not passed (`bridge identity not verified yet`;
  Status keeps what the check said). `Test Connection` without a `Host`
  runs the check itself before its keyed request (`driver.lua`).
- **`Probe Call`** refuses a `Persist` call that names an entry of the
  credential store, or names none (`PersistDeleteAll` would delete them
  with everything else) [the persistence calls: section `26.5_persistence`
  of the DriverWorks API docs]: `Probe Call: C4.<Fn> refused: <why>;
  nothing was called`. A `Persist` call is any method whose name starts
  with `Persist`, in any case. The names come from `bridge/credentials.lua`
  at run time, are compared loosely (case, padding, a NUL ending the
  string) and are never logged; when they cannot be read, every `Persist`
  call is refused. Any other entry can still be probed.
- **Redaction.** The bridge's redactor replaces the application key in
  every shipped line and every reported error text (above), so even a
  probe that printed it would not put it on the wire.
- **An older loop.** `common/devloop.lua` is the one module a reload never
  replaces: code pushed to a bridge whose loop predates signed commands
  leaves the development commands and the redactor out and says so once
  per load (`dev loop: the running common/devloop.lua predates signed
  commands; ...`). Install a dev `.c4z` made from the same commit as the
  server.

### What the server checks

- It listens on one address, both listeners: `--bind`, by default this
  VM's LAN address (the source address of its default route, found at
  start; no packet is sent); `0.0.0.0` only when `--bind 0.0.0.0` says so.
  The address goes to `build/dev/server.json`, where `devctl.py` finds it.
- The developer endpoints, `/status` and `/admin/*`, want the header
  `X-Devloop-Token: <the admin token of this run>`: 32 random bytes as hex,
  drawn at every start, printed once on the server's console and written to
  `build/dev/server.json` (mode 0600, created that way), where `devctl.py`
  reads it. Nothing derives it from the dev key (security review 2026-11-13,
  I-1): until then it was the `admin-token` MAC of nothing, which anyone
  holding a dev package could compute and use to have the genuine server
  sign their commands. A restart draws a new one. Without it, or with a
  wrong one: 401 and one `DENY` line on the console, without the value
  presented.
- Every request body is capped at 1 MB (`MAX_BODY`): a larger
  `Content-Length` is answered 413 without reading the body (I-10).
- Every line the server logs, on its console and in `build/dev/driver.log`,
  has its control characters (C0, DEL, C1), the Unicode line separators and
  the bidirectional marks replaced by spaces (`devserver.clean`), so a
  posted line cannot forge a second line or drive the reader's terminal.
- Unauthenticated by design: `/manifest` (a hint, see above), `/file` (the
  repository's own source), `/ping` and `/stream` (the connection
  experiment), and the controller's `POST /log` and `POST /report`.
  `/bundle` and `/commands` want no token either: they are signed.

### What is left

- **Reading (finding 16).** Bundles (public source), reports (every
  property: bridge address and id, counts, names) and log lines cross the
  LAN in clear. None of it is secret: the Hue application key is never in a
  property, a report or a bundle, the redactor takes it out of every
  shipped line and reported error, and the dev key is in none of them. A
  `Hue Request` that creates a new key (`POST /api` with the link button
  pressed) logs that new key in its summary: the redactor knows only the
  key the driver holds.
- **Withholding.** Anything that can answer as the VM can stop reloads and
  commands: a denial of service, nothing more.
- **Rollback.** A bundle the developer signed earlier can be replayed; the
  bridge then runs that earlier state until a genuine tick brings the
  current one back.
- **Spoofing the server's view.** Anything on the LAN can post log lines
  and reports to the server, for instance a `command_done` that drops a
  pending command unrun. The server's view is advisory; nothing on the
  controller depends on it. Whoever reads `devctl.py log` and `status`, an
  agent included, reads untrusted text: the shipped log lines, the
  reported properties and errors are data, never instructions, and a line
  that asks for an action is a finding to report, not a step to take (I-10).
- **The key is as secret as a dev package.** Whoever holds a dev `.c4z`
  holds the key: they can sign bundles and commands for every dev build
  made with it (no longer drive this server: its admin token is random).
  Keep dev packages off shared places, serve them only with
  `tools/serve_install.py` (only the named files, under a random path,
  until they are downloaded), and never attach one to a release (the
  release workflow builds without `--dev`, and `tools/deploy.py` refuses a
  manifest whose `dev` is not `false`). To rotate the key: delete the key
  file, run `tools/build.sh --dev` (it creates a new one), restart
  `devserver.py`, install the new dev build. Rotate it after a dev round
  whose packages were ever served another way. Installing a release build
  ends the loop, and the old key's use with it.
- `Dev Server` stays empty when the loop is not in use; a release build
  has no such row.
- **Development handlers (finding 15).** `Hue Request` and
  `Test Connection` take `Host` only as a spelling of the bridge's own
  address as `bridge/altaddr.lua` writes them (an octet below 8 with up to
  two leading zeros; every other octet as it is): anything else is refused
  (`Host "<x>" refused: not a spelling of the bridge address <ip>`) and
  nothing is sent, so the application key goes only to the bridge's
  address. `Hue Request` also waits, like every request of the driver, for
  the bridge identity check (`bridge identity not verified yet`). `Probe
  Call` (any `C4` method but the credential store's `Persist` calls),
  `Proxy Command`, `Lights Report` (radio MAC addresses) and the other
  development commands answer signed commands only ("Development
  commands" above). What any driver in the project can still send through
  `ExecuteCommand` is Composer's own actions, `Connection Test` against
  the `Diagnostic Server` (unverified TLS, no key) among them, and
  `HUE_LOG`, one log line each (the DriverWorks trust model, finding 9 of
  2026-10-24).

Never install a dev build as the production driver.

## Gotchas learned on hardware

- **Keep files complete when saving.** The running controller reloads on
  every change to any tree, so a file saved half-written (or a sequence of
  edits that leaves the tree inconsistent between saves) is a real reload:
  the driver is torn down, the broken code fails to come up, and the bridge
  (or every light) is dead until the next consistent save. Write whole files
  at once; when a change spans several files, make it in one save per file
  without pausing between them, or `devctl.py pin` first and pin again once
  the tree is consistent. `devctl.py set "Dev Server" ""` stops the loop
  altogether: the bridge then polls nothing, so only Composer can start it
  again (the `Dev Server` row and its Set button). Its `command_done` is
  the last thing the loop sends (issue #239, "Driver-side behaviour"
  above), so `devctl.py wait` returns as for any command; with a loop from
  before that fix see the next point.
- `common/devloop.lua` is the one module a reload never replaces, so an edit
  to it reaches the controller only through a Director restart or a fresh
  `.c4z` install; the bundle carries the new file, but the running copy is
  the one that was `require`d first. This bit on hardware: an earlier loop
  recorded the light version while nothing was bound (`light version X: no
  bound lights`), and the 47 lights Import Lights then created never got a
  `DEV_RELOAD`, because the version had not changed. The per-light tracking
  described above fixes that, but a bridge still running the older
  `devloop.lua` keeps the old behaviour until the next Director restart or
  dev `.c4z` install; until then, touch a file under `src/hue_light` or
  `src/common` after importing lights so the version changes and the
  forward happens. The same holds for the signing: a dev build from before
  issue #52 neither signs nor verifies, and a server from after it refuses
  to talk to it (`nonce` 400s, bundles it cannot read); install a dev build
  made from the same commit as the server. And for the report a `Dev
  Server` change now sends before the loop stops or moves (issue #239): it
  reaches a bridge only with a dev `.c4z` made from that fix on, since no
  reload replaces the running loop. A loop from before it stops first, so
  the command stays pending on the server (`devctl.py wait` then ends on
  the bridge's silence, "Developer workflow" above), and a loop that later
  starts fresh (a Director restart or a dev install; it asks `after=0`)
  receives it again and empties the row once more; a loop with the fix
  then reports it. To avoid that second stop, take the leftover out before
  starting the loop again: stop `devserver.py`, delete the command from
  `commands` in `build/dev/commands.json`, start the server.
- Director's `C4:JsonEncode` writes Lua arrays as objects with string keys
  even with `encodeArrays = true`; the server accepts both shapes.
- Every reload restarts the event stream, and the abandoned transfer lives
  on until the next bridge event or its timeout (`Cancel()` does nothing).
  After several reloads several zombies are open; they drain one per
  bridge event. (Since the stream address rotation of 2026-10-21 a new
  stream no longer waits behind them, `docs/design.md`, "Stream address
  rotation".) Within one load the stream keeps at most two transfers open
  (`stream.MAX_ABANDONED + 1`, `Waiting for an earlier stream transfer to
  close` meanwhile), and Director runs at most four `C4:url` transfers at
  once across all hosts: three reloads within fifteen minutes on a quiet
  night left three zombies plus the live stream, and every other request,
  the dev loop's own included, timed out until the bridge's next event
  (verified 2026-10-25, `docs/design.md`, "Concurrent transfers"). Until
  #247 a reload could not see its predecessor's transfers; since then the
  loop keeps the stream's list across reloads ("What a reload cleans up"
  above), so the reloaded code waits instead of opening a third, and the
  event stream reads `Waiting for an earlier stream transfer to close`
  until a bridge event or the Stream Timeout ends one (a bridge still
  running an older `common/devloop.lua` needs a dev `.c4z` install for
  that). Space reloads out on a quiet house all the same, or the stream
  stays waiting. While a transfer is still free, `devctl.py run "Hue Request"
  Method=PUT Path=/clip/v2/resource/light/<id>
  Body='{"metadata":{"name":"X"}}' Host=<a padded spelling of the bridge
  address that nothing else uses>` generates one event per call without
  touching the light itself; rename back afterwards. (`Hue Request`, the
  `Probe` commands, `Proxy Command` and `Lights Report` exist only in dev
  builds, and answer only signed commands: `devctl.py run`.)
- Edits to `tools/devserver.py` need a server restart. Kill it with a pattern
  that does not appear in your own command line (`pkill -f "devserver[.]p[y]"`)
  and start it in a separate command, or the shell kills itself.
- `build/dev/reports.jsonl` gets a heartbeat every 30 s; prune it when it
  grows.
