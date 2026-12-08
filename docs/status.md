# Status of the Hue driver

The page that says what is true now: what is released, what runs on the house, what is open. Brought up to date on 2026-12-08 (#631). Everything older (the dated entries, the 2026-11-13 house inventory, per-release notes, the 1.0 to 1.8 history) is in [`archive/status-history.md`](archive/status-history.md); each release's own list is in [`../CHANGELOG.md`](../CHANGELOG.md); where this page and the code disagree, the code wins.

## Released and installed

- **Latest release: 1.8 "B2EMO", build 644** (2026-11-13). The 2.0 "Luthen" line is in prerelease.
- **The house runs the prerelease `v2.0-beta.10` "Luthen", build 783** (installed 2026-12-08 on 9 devices; PR #638, #637 F1): all five drivers (`hue_bridge`, `hue_light`, `hue_motion`, `hue_scene`, `hue_syncbox`). `python3 tools/deploy.py status` compares the newest release with the newest `house` deployment. Bridge settings: `Stream Timeout (s)` 3600, `Stream Watchdog (s)` 600, `Debug Mode` Off.
- No `<capabilities>` change in beta 10: no controller reboot was needed.
- How a build reaches the house: `docs/cicd-gitops-design.md`, `docs/release-checklist.md` ("Deploy to the house"), CLAUDE.md "Deploy".

## What runs on the house

Controller OS 3.4.3, Composer Pro 3.4.2 on the Windows VM, a Hue Bridge Pro (BSB003), paired. Eight Hue devices as of the 2026-11-13 inventory: the Hue Bridge, two Hue Scene devices and two zone lights in the Master Bedroom, two single-light Hue Light devices (the lamps of the motion programming) and one Hue Motion Sensor device for the Stairwell MotionAware area. The Hue Sync Box device and its fake-box test setup are covered by the 2.0 entries below. The owner saves and backs up the Composer project. Per-device settings and programming: [`archive/status-history.md`](archive/status-history.md), "What runs on the house" (2026-11-13; the Environments page in Composer is the authority).

## 2.0 "Luthen": what the betas deliver (contracts in `docs/`)

- **Beta stage 1 (#514, #521):** entertainment areas on the bridge, lights while an area syncs, the 1.1 aliases removed ([`hdmi-sync-design.md`](hdmi-sync-design.md), [`hdmi-sync-contracts.md`](hdmi-sync-contracts.md)).
- **Beta stage 2 on (#534):** the fifth driver, Hue Sync Box, working in line, behind a receiver or on a receiver's second output, with no CEC (#531; [`hdmi-sync-stage1-design.md`](hdmi-sync-stage1-design.md), [`hdmi-sync-stage2-design.md`](hdmi-sync-stage2-design.md)). Testing without a box: `tools/fakebox.py` (#547).
- **Beta 7, build 755 (#602, [`syncbox-awake-design.md`](syncbox-awake-design.md)):** the box rests awake (its own automations kept off, Power Save from programming refused), Get Ready / Sync Ready / Sync Not Ready, a sync with no picture is repaired (Fix Sync Picture), an input moved during a session is put back, the bridge puts every streamed lamp back after a sync.
- **Beta 8, build 760 (#603, [`syncbox-levels-design.md`](syncbox-levels-design.md)):** the time-of-day periods are gone; brightness 200 and Intense once per room session; a change from the Hue app stays until the room turns off.
- **Beta 9, build 767 (#613 and #609, [`syncbox-restore-design.md`](syncbox-restore-design.md)):** the room's light comes back as it was before the film when the room powers off or a Navigator stops the sync (Hue scene recalled, or warm white in a dim room and off in a bright one, by the box's wall sensor or the sun); stored sync modes follow a renamed or replaced source by click. Control4 Advanced Lighting scenes are built and shipped off (`als.ENABLED`) until the probes AP1 to AP10 of [`advanced-lighting-agent-research.md`](advanced-lighting-agent-research.md) pass on the house.
- **Beta 10, build 783 (#637 F1, PR #638):** a lamp in two entertainment areas is put back once when the room turns off (before, the other area's put-back lit it again a moment later). Found by the room-session GPU sim, which CI now replays against the driver ([`gpu-checks-design.md`](gpu-checks-design.md), PR #628).

## Open

- **Epic #514** (2.0): beta 10 is the latest build; #637 holds the GPU sims' remaining findings. Next, with the owner: probes AP1 to AP10 on a dev build, then a PR that turns on what they prove, and binding one wall device's ambient output to the box ([`syncbox-restore-design.md`](syncbox-restore-design.md) 6.5 and 7); the checks LM4 and LM5 of the levels contract.
- Issues: #606 (question: five decisions of the rest-awake design, answered in the contract), #604 (sync levels that follow ambient light, backlog), #601, #598 (sync box: a frozen lamp after a wall-switch off and a source hop), #597 (sync box at startup), #536 and #531 (follow room, listen behind a receiver), #480 (security review of the driver source), #237 (tag ruleset blocks deletion only), #62 (GitHub Support purge of old PR revisions), #627 and #629 (GPU checks and tooling). `gh issue list --state open` is the authority.
- **Not yet checked on the house** (nothing blocks a release; each is a check of normal use): `docs/composer-checklist.md` section S steps 142 to 147 and 150 to 154 (1.6 scene tracking); from 1.5 the Advanced Lighting scene holds and tracking, the tile taps, the keypad on Golden hours, the keypad taps of sections O, Q and R and a Shine timed ramp that may jump; from 1.3 the group holds, the turn-on guard and the resumed motion hold. The lamp put-back's fade (AM14, AM26) after beta 7 is checked after the install. Details in [`archive/status-history.md`](archive/status-history.md), "Not yet checked on the house".

## Where things are

- Docs index: [`README.md`](README.md); decisions of a feature: its `*-design.md` (current decisions with a section index; history in `archive/`).
- Checks: `tools/check.sh`. Build: `tools/build.sh`. Dev loop: [`dev-loop.md`](dev-loop.md). Composer checklist: [`composer-checklist.md`](composer-checklist.md). Composer automation: [`composer-remote.md`](composer-remote.md).
- Releases so far: 1.0 "Cassian", 1.1 "Brasso", 1.2 "Taramyn", 1.3 "Kerri", 1.4 "Maarva", 1.5 "Kenari", 1.6 "Kassa", 1.7 "Clem", 1.8 "B2EMO"; prereleases `v2.0-beta.1` to `v2.0-beta.10`.
