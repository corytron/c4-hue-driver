# GPU tooling for the Hue drivers (#629)

The owner's rules (2026-12-08, `~/.claude/CLAUDE.md` "GPU first"): the host
claude-code-supervisor has a shared RTX 4080; anything that runs correctly on
it runs there, even at equal speed, to keep the 32 cores free; tools live in
the shared toolkit `~/projects/gpu-toolkit` and follow its README's rules. He
picked four of the five uses proposed for this project. This is the contract
the four builders share.

**Never a driver dependency.** Nothing under `src/` imports, loads or ships
any of this. CI has no GPU and no toolkit: every check here is local and
skips cleanly when the toolkit is absent, as `powershell` skips without
`pwsh`.

## 1. Shared rules

### 1.1 The toolkit side (`~/projects/gpu-toolkit`)

- Each tool is **new files only**: `gpu_toolkit/<tool>.py`,
  `tests/test_<tool>.py`, `results/<tool>.md`. Never edit another tool's
  files, `gpu.py`, `__init__.py` or the README (the coordinator adds the
  README rows). Importing another tool's functions is fine
  (`from gpu_toolkit.fuzzgen import mutate`).
- Take the GPU only through `gpu.acquire(need_mb)`; every tool also runs with
  `GPU_TOOLKIT_DEVICE=cpu`, on all cores. Free VRAM when done.
- Tabs; no network; no secrets or LAN data (placeholders of this repo's
  CLAUDE.md only).
- `--bench` under `flock ~/projects/gpu-toolkit/.bench.lock` on a quiet
  machine (`uptime`, `nvidia-smi` first), the result and verdict in
  `results/<tool>.md`. A benchmark is optional for a builder; if the lock is
  held or the machine is busy, skip it and say so.
- Run with `~/projects/gpu-toolkit/.venv/bin/python -m gpu_toolkit.<tool>`;
  tests with `.venv/bin/python -m unittest tests.test_<tool>` (small sizes,
  CPU and GPU).

### 1.2 The bridge to this repo

- The repo is found from `HUE_REPO` (default `~/projects/c4-hue-driver`).
- Lua under test runs with the system `lua5.1` (Lua 5.1, as on the
  controller), never LuaJIT, with
  `package.path = <repo>/src/?.lua;<repo>/src/hue_bridge/?.lua;<repo>/src/hue_light/?.lua;<repo>/src/hue_syncbox/?.lua;<repo>/tests/?.lua;`
  plus the user's LuaRocks tree (`eval "$(luarocks path)"`, which provides
  `dkjson`, as busted's `.busted` lpath does) and `tests/helpers/fake_c4.lua`
  for the `C4` global.
- **Harnesses live in this repo** under `tests/gpu/<tool>_*.lua` (busted does
  not load them: its ROOT is `tests/spec`). They read one input file and
  write results to stdout, one record per line. Input files use
  fuzzgen's framing: each record a 4-byte big-endian length, then the
  payload (JSON text, or raw bytes for a byte target). One `lua5.1` process
  per core, as `fuzzgen.run_lua` does.
- **`--check`**: every tool has a deterministic mode (fixed seed) that runs
  in under 60 s on the GPU and under 5 minutes on the CPU, prints one summary
  line `<tool>: ok ...` or `<tool>: FAIL ...` with the first counterexample,
  and exits 0 or 1. `tools/gpu_checks.sh` (coordinator) runs all four.
- Bulk work (trials, sweeps, mutations, image maths) runs on the GPU; the
  Lua oracle runs on the CPU and is sampled to what keeps `--check` inside
  its time.

### 1.3 Findings

A tool that finds a real defect in the driver's Lua does not fix `src/`:
the builder reports it with a minimal reproducer (the input, the expected
and actual output, the file and line), the coordinator decides. A finding
that turns out to be the model's or the harness's own error is fixed in the
tool. Each tool's `results/<tool>.md` lists what it found.

### 1.4 Who writes what

| Builder | Toolkit files | This repo's files |
|---|---|---|
| S, sessionsim | `gpu_toolkit/sessionsim.py`, `tests/test_sessionsim.py`, `results/sessionsim.md` | `tests/gpu/sessionsim_replay.lua` |
| C, coloursweep | `gpu_toolkit/coloursweep.py`, `tests/test_coloursweep.py`, `results/coloursweep.md` | `tests/gpu/coloursweep_eval.lua` |
| I, iconshade | `gpu_toolkit/iconshade.py`, `tests/test_iconshade.py`, `results/iconshade.md` | `tools/make_icons.py` |
| F, huefuzz | `gpu_toolkit/huefuzz.py`, `tests/test_huefuzz.py`, `results/huefuzz.md` | `tests/gpu/huefuzz_targets.lua` |
| Coordinator | `README.md` rows | `tools/gpu_checks.sh`, `tools/check.sh` (a `gpu` check), `.luacheckrc` if needed, `CLAUDE.md`, `docs/README.md`, this file |

Nobody runs `git` in either repository; the coordinator commits.

## 2. sessionsim: Monte Carlo of the room session (#613)

**What it models.** The capture and return of the room's light around a
sync, as `docs/syncbox-restore-design.md` defines it (sections 2 and 5,
the RC rows; the owner's answers A2 and A4 in 1.2) and as
`src/hue_bridge/bridge/session.lua`, `restore.lua`, the session functions of
`entertainment.lua` (`session_event`, `capture_lamp`, `plan_input`,
`release_session`, `heir`, `session_hello`, the return cap) and
`src/hue_syncbox/syncbox/triggers.lua` implement it.

**Trials.** Batched on the GPU like `roomsim`: N independent trials, each a
random timeline of up to two areas (two boxes) over 3 to 8 lamps with a
random overlap (shared lamps, RC104), with events drawn from:
room_on, room_off (Director, the Control4 stop edge), user_enable,
user_disable (Navigator, programming), a sync start and a self-stop, a
Hue-app start, lamp commands during a sync (late notes), a box hello with
the room on/off/unknown, a bridge driver restart (persisted record reloaded,
`return_armed_at`/`return_ambient` resumed), a box driver restart, event
reordering within the dedupe window, the age cap, the return-cap timer.

**Invariants** (each a named check; a trial records the first broken one):

- I1 every lamp captured in a session is returned exactly once, by the last
  session holding it, unless the session was dropped by a documented rule
  (DD23 hello, the age cap), and then never;
- I2 nothing is put back on a self-stop, a Hue-app start or stop;
- I3 no PUT to a lamp while it streams;
- I4 one room_on burst is one capture (RC93); an on/off/on bounce is two;
- I5 a restart in the middle loses no capture and duplicates no return;
- I6 the return honours the tree (scene recall over warm white over off) for
  what was captured; bright gives off, dim gives warm white.

**Honesty.** The model is a copy and can drift. `tests/gpu/sessionsim_replay.lua`
replays a trace (the event list of one trial, JSON) through the real
bridge `entertainment` module built the way `tests/spec/entertainment_spec.lua`
builds it (with its stubs, the fake clock and the real `session` and
`restore` modules) and prints the PUTs it makes (lamp, kind). `--check`
runs a fixed number of trials on the GPU and replays a fixed sample (at
least 500 traces, among them every trial that broke an invariant and the
ones covering each event kind) through Lua, and fails when the model and
the Lua disagree or the Lua breaks an invariant. A disagreement where the
Lua is right is the model's bug; where the model is right, a finding (1.3).

## 3. coloursweep: the driver's own colour code

The controller converts between Kelvin and xy (`C4:ColorCCTtoXY`,
`C4:ColorXYtoCCT`); the bridge clamps xy to the bulb's gamut. The driver's
own colour code is what this sweeps:

- `turnon.blend(dim, on, level, top)` in `src/hue_light/light/turnon.lua`
  (#427 D11 to D15): two colour temperatures blend linearly in Kelvin,
  anything else linearly in x and y;
- `state.color_fields(st, x, y, mode)` in `src/hue_light/light/state.lua`:
  a proxy colour to HUE_SET fields (a mirek clamped to the bulb's range, or
  xy passed through), and `state.to_proxy_color`;
- with the fake's conversions (`tests/helpers/fake_c4.lua`: Kim et al. for
  CCT to xy, McCamy for xy to CCT). The real controller's formulas are
  [assumed] of the same family; the tool reports where a result depends on
  that (for example near McCamy's singular point y = 0.1858, where xy to CCT
  divides by zero).

**Sweep.** The GPU computes the reference over dense grids: every xy on a
0.001 grid inside [0,1]², Kelvin 1000 to 25000 by 10, levels 0 to 100,
`top` 1 to 100, bulb mirek ranges (153 to 500, 153 to 454, 50 to 1000 and
single points), the three Hue gamuts A, B, C for the "would the bridge clamp"
column. It marks the regions where outputs are degenerate (singular,
off the locus, out of range, non-monotone) and samples the Lua oracle
densely there and sparsely elsewhere.

**Invariants:** outputs finite (no `nan`, `inf`, `-nan` in a HUE_SET string);
x, y in [0, 1]; mirek an integer string inside the bulb's range; blend
endpoints exact (the Dim colour at the bottom, the On colour at `top`);
a Kelvin blend monotone in level; xy blends on the segment; Lua equal to
the reference within 1e-9 (xy) or 1 mirek.

## 4. iconshade: the icons drawn on the GPU

`tools/make_icons.py` (Pillow, 1241 lines, all cores) draws every committed
icon: lit height maps on a 512 px master, gradients, grain (seeded), drop
shadows, LANCZOS downsampling, per-size unsharp and contrast. It is run by
hand, not by `tools/build.sh` or CI; the PNGs are committed.

- `gpu_toolkit/iconshade.py` provides the array operations make_icons needs
  in torch (height-map lighting, blurs, unsharp mask, LANCZOS resample,
  compositing, seeded grain), each checked against its Pillow counterpart
  in its tests.
- `make_icons.py` uses them when the toolkit imports (found from
  `GPU_TOOLKIT`, default `~/projects/gpu-toolkit`) and `acquire()` gives the
  GPU; otherwise the existing Pillow path runs unchanged. The Pillow path
  stays the reference and must still reproduce the committed PNGs; if it no
  longer does under the venv's Pillow 13, say so and by how much.
- `make_icons.py --check` renders every icon into a temporary directory and
  compares each with the committed file through `imgdiff` (GPU), printing
  the worst SSIM and mean difference. Thresholds are the builder's to set
  from evidence (the GPU path's measured distance from the Pillow path) and
  are written into `results/iconshade.md`.
- Never overwrite a committed icon unless asked: writing stays behind the
  existing flags.

## 5. huefuzz: malformed inputs for the parsers

Targets, each a function the driver runs on data from outside:

1. `sse:feed(chunk)` in `src/hue_bridge/bridge/sse.lua`: the event stream's
   bytes, split at random chunk boundaries;
2. `hue_model.light(item)` and `hue_model.update(light, item)`: decoded
   resource objects with fields of the wrong type, missing, huge, nested;
   seeded from the recorded fixtures under `tests/fixtures/`;
3. `session.decode(raw, ok)` in `src/hue_bridge/bridge/session.lua`: stored
   records, seeded from `session.encode` of valid records, then mutated;
4. the sync box driver's handling of the bridge's messages and of its own
   stored Source Sync Modes entries (`src/hue_syncbox/syncbox/link.lua`,
   `sources.lua`); the builder picks the entry points and names them in
   `results/huefuzz.md`.

The GPU mutates bytes in bulk (reuse `fuzzgen.mutate_torch` by import, or
its own kernels); structured JSON mutations may be generated on the CPU from
the GPU's random streams. The oracle (`tests/gpu/huefuzz_targets.lua`, one
process per core) fails an input on an uncaught Lua error, on a result that
breaks the target's documented types, or on a run past an instruction
budget (`debug.sethook` count hook: a hang). `--check` runs a fixed corpus
per target.

## 6. Integration (coordinator)

- `tools/gpu_checks.sh`: runs the four `--check`s (one at a time; each uses
  the GPU and all cores already), skips with a message when the toolkit's
  venv is absent.
- `tools/check.sh` gains a `gpu` check that runs `tools/gpu_checks.sh`, and
  skips where the venv is absent (CI).
- The toolkit README's table gains the four rows; this repo's CLAUDE.md
  names the commands.
