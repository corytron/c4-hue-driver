# Control4 ⇄ Philips Hue driver

@~/projects/.c4-shared/CLAUDE.md

Custom Control4 DriverWorks drivers for Philips Hue through the bridge's local API: CLIP v2 only (`/clip/v2/...`), HTTPS only, `hue-application-key` header, SSE event stream (`/eventstream/clip/v2`) instead of polling. Works with the Hue Bridge (v2, square) and the Hue Bridge Pro. Five packages from `src/*/driver.xml`: `hue_bridge`, `hue_light`, `hue_scene`, `hue_motion`, `hue_syncbox` (`.c4z` in `build/`). Personal project for one home, public under Apache 2.0.

- **Current state: `docs/status.md`** (what runs on the house, what is open). Docs index and layout: `docs/README.md` (design contracts `docs/*-design.md`, history in `docs/archive/`).
- GitHub project board 1 "Hue driver". Add every issue to it: `gh project item-add 1 --owner corytron --url <issue>` (the code-scanning triage issue too: `GITHUB_TOKEN` can't).

## Targets

Control4 OS 3.x and 4.x (house runs 3.4.3), Composer Pro 3.x-era and date-versioned releases; `<minimum_os_version>` 3.3.0 in every `driver.xml`. Lua 5.1 sandbox, documented DriverWorks APIs only. Hue Bridge Pro (BSB003) is the house bridge.

## Placeholders (public repo: no real LAN data, keys, bridge ids or project names)

10.0.2.143 bridge, 10.0.2.150 sync box (.151, .152 for a moved or second box), 0A1B2C3D4E5F sync box id, 192.0.2.7 VM, 001788fffe123abc bridge id. Never commit Hue application keys, certificates or the dev key.

## Commands

- `tools/setup-checks.sh` once (lint tools into `~/.local/bin`, no sudo); `tools/check.sh` before every commit = the four CI jobs (`--strict` in CI; `--only <name>...` for a subset). Alone: `luacheck src tests tools`, `busted tests`, `python3 tools/lua_limits.py` (180 locals / 50 upvalues, #373), `python3 tools/check_links.py` (also `--unlinked`).
- `tools/build.sh` builds the five packages at once (`<version>` = git commit count); `--dev` adds the dev loop and Lua command window: never install it as production, never hand it out (it carries the dev key).
- Dev loop (only with a `--dev` build installed): `tools/devserver.py`, `tools/devctl.py status|run|set|reload|wait|log|pin|unpin`; see `docs/dev-loop.md`. Bundles are signed with `~/.config/c4-hue-driver/devkey`: never print, commit or report it. Keep the loop pinned while agents edit `src/`.
- `JOBS=N` caps the processes each tool runs at once (default `nproc`; `JOBS=1` serial). New tools are designed parallel from the start. Serial on purpose: tests inside one busted spec file, and anything that talks to the bridge or GitHub (`regress.sh`, `deploy.py`, `labels_sync.py`, probes).

## GPU sims follow the driver (owner, 2026-12-08)

`docs/gpu-checks-design.md` §2 lists the Lua each GPU sim in `~/projects/gpu-toolkit` models (room session, sync box queue, light throttle, colour, SSE parser, icons). A PR that changes that Lua updates the sim's port and re-exports its fixture (`tests/fixtures/gpu/<name>.lua`) in the same PR; `tests/spec/gpu_<name>_spec.lua` fails in CI when sim and driver disagree. Never re-export just to make a spec pass: find which side is wrong first (§4). This overrides the host-wide "GPU only when asked" default for this repo.

## Deploy (GitOps)

The house runs a GitHub release, never a VM build: `docs/cicd-gitops-design.md`, `docs/release-checklist.md`. `tools/ship.sh X.Y[-beta.N] [--note TEXT]` cuts the release (Release workflow, which also opens its Announcements discussion), waits for it, then runs `python3 tools/deploy.py start --tag vX.Y` (verifies hashes and provenance, writes `build/release/<tag>/BRIEF.md` for the Windows session). Send the brief, then `done --devices N` | `failed --note` | `record`; `status` compares the newest release with the newest `house` deployment. No desired-state PR, no drift issue; `deploy/house.yaml` holds only drivers and bridge settings. A `<capabilities>` change needs the owner to reboot the controller from System Manager (`start --note`). Non-release installs (dev build, feature-branch test): `python3 -I tools/serve_install.py <packages>` (only those files; never serve `build/release/` whole, #481), then `deploy.py record --no-manifest` (or `--build N-dev`). Composer automation: `docs/composer-remote.md`, `tools/composer/Composer.psm1`.

## Lighting

Lighting work follows Control4's own dimmers and keypads: checklist `docs/c4-lighting-guidelines.md`. Every lighting contract has a "Control4 guidelines" section; every lighting brief names the checklist rows that apply and tells the agent to read the light_v2 best practice and extras (`~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/27_proxy_specific_info/_50-LIGHTV2BESTPRACTICE.md`, `_51-LIGHTV2EXTRAS.md`) and the keypad and UI button proxy protocols.

## Local tools

`~/c4-tools/drivers-driverpackager/` (official packager), `~/c4-tools/drivers-common-public/` (Snap One helper libraries: read only, never vendor into `src/`), `~/c4-tools/reference/` (DriverWorks docs, read only).

## Hue references

CLIP v2 docs: https://developers.meethue.com/develop/hue-api-v2/ (full reference needs a developer login; ask Cory to paste a page). Key: POST `/api` with `{"devicetype": "...", "generateclientkey": true}` after the link button is pressed.

## Licensing

Snap One's DriverWorks docs and libraries and Signify's login-walled docs are restricted: never copy passages into the repo, never vendor Snap One code. Keep the trademark and non-affiliation lines of NOTICE and the manuals. Releases are GitHub releases with the five `.c4z` files attached.
