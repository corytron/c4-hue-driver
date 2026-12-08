# GPU checks (VM-side, #627)

The VM host has a shared NVIDIA RTX 4080 (16 GB, CUDA 13) and the toolkit
`~/projects/gpu-toolkit` (its own local git repository, outside this one).
The owner's rule (2026-12-08): anything that runs correctly on the GPU runs
there, even at equal speed, to keep the CPU free; every project reviews its
tests and designs for more uses. This contract is what #627 builds for this
repository. None of it is a driver feature: nothing under `src/` changes,
and CI stays CPU-only.

## 1. The pattern

Each check has two halves.

- **A tool in `gpu_toolkit`** (`gpu_toolkit/<tool>.py`,
  `tests/test_<tool>.py`, `results/<tool>.md`), following that repository's
  README rules: the GPU only through `gpu_toolkit.gpu.acquire(need_mb)`, a
  CPU fallback (`GPU_TOOLKIT_DEVICE=cpu`, all cores), `--bench` run only
  under `flock ~/projects/gpu-toolkit/.bench.lock`, no idle VRAM, tabs, no
  network, no secrets or LAN data. It runs a port of the Lua logic (or a
  generator of inputs) over millions of cases and writes a small set of
  cases, the failures first and then a fixed-seed sample, with `--export`.
- **A committed fixture and a busted spec in this repository**
  (`tests/fixtures/gpu/<name>.lua`, `tests/spec/gpu_<name>_spec.lua`). The
  spec drives the real Lua module with each exported case and checks what
  the tool predicted. It keeps the port honest: a port that drifts from the
  Lua makes the spec fail in CI, where no GPU is needed. A fixture file is
  a Lua chunk that returns a table, written by the tool, headed by a comment
  naming the tool, its version (the toolkit's git commit), the seed and the
  command that wrote it, and holds at most about 300 cases so the spec
  stays under a second.

A violation the tool finds in the real logic (not in its port) is a
finding: the agent reports it with the trace and does not change `src/`.
The coordinator opens an issue for each.

## 2. The checks

| Name | Lua under test | Tool | What it checks |
|---|---|---|---|
| `syncqueue` | `src/hue_syncbox/syncbox/queue.lua` | `syncqueue_sim` | random bursts of power, input and sync writes from Director's routing and Follow Room, with the box's answers delayed, failing or lost: one PUT in flight at a time, a burst folds into one PUT with the latest values, the box ends in the state last asked for, no write reverses a later one, every caller's callback runs once (invariants from `docs/hdmi-sync-stage3-design.md` §3 and contracts C3, C4 of `docs/hdmi-sync-contracts.md`) |
| `throttle` | `src/hue_light/light/throttle.lua` | `throttle_sim` | random Hue level reports and timer firings: at most one LIGHT_BRIGHTNESS_CHANGED per window, on and off edges at once, the last level reported always sent exactly, nothing sent after close (`docs/light-events-design.md` §6.4, #433 D12 to D15, row L7 of `docs/c4-lighting-guidelines.md`) |
| `color` | `src/hue_light/light/state.lua`, `caps.lua` | `colorgrid` | every proxy brightness 0..100 and Hue brightness, every Kelvin and mirek in range, and an xy grid over each Hue gamut, both directions: round trips that drift, off-by-one rounding, clamping at the gamut and CCT edges; the conversions the fake runtime stands in for (`C4:ColorCCTtoXY`, `C4:ColorXYtoCCT`) are ported as the fake does them |
| `sse` | `src/hue_bridge/bridge/sse.lua` | `ssefuzz` | mutated event streams (split at every byte boundary, CR/LF/CRLF mixes, long lines, empty data lines, comments, BOM, bytes at the MAX_LINE and MAX_EVENT bounds): no error, events equal to a reference parser's, `overflowed` exactly when a bound is passed; generation on the GPU, parsing in `lua5.1` on the CPU, one process per core |
| icons | `tools/make_icons.py` | (none new) | the shading pass in torch on the GPU when the toolkit's venv is importable (numpy otherwise, as today), the output within SSIM 0.999 of the numpy path; `--diff` renders to a temporary folder and compares with the committed PNGs through `gpu_toolkit.imgdiff` |

The owner dropped a sixth candidate, a sweep of `bridge/daylight.lua`'s sun
position (2026-12-08).

## 3. Running them

```
~/projects/gpu-toolkit/.venv/bin/python -m gpu_toolkit.<tool> --trials N [--seed S]
~/projects/gpu-toolkit/.venv/bin/python -m gpu_toolkit.<tool> --export tests/fixtures/gpu/<name>.lua
busted tests/spec/gpu_<name>_spec.lua
```

Re-export a fixture whenever the Lua under test changes on purpose, and
commit it with that change. CI runs only the busted half.
