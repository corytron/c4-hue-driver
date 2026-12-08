# cicd-gitops-design: history

Sections moved out of [`cicd-gitops-design.md`](../cicd-gitops-design.md) on 2026-12-08 (#631) to keep the contract short. History and evidence only: where this file and the contract disagree, the contract wins.

## 2. Files and owners

| Path | Owner | Purpose |
| --- | --- | --- |
| `docs/cicd-gitops-design.md` | coordinator | this contract |
| `deploy/house.yaml` | coordinator (schema §6) | desired state of the house |
| `.github/labels.json` | coordinator | labels, now with `ci`, `deploy`, `dependencies` |
| `ruff.toml` | coordinator | Python lint settings (line length 120, rules E F W I B) |
| `CLAUDE.md`, `docs/status.md` | coordinator | working rules, current state |
| `.github/workflows/ci.yml` | agent **workflows** | the four required jobs (§4) |
| `.github/workflows/release.yml` | agent workflows | attested release on tag push or dispatch (§5) |
| `.github/workflows/drift.yml` | agent workflows | desired vs observed (§7) |
| `.github/workflows/labels.yml` | agent workflows | labels from `labels.json` (§8) |
| `.github/workflows/scorecard.yml` | agent workflows | OpenSSF Scorecard, weekly and on push (§4.5) |
| `.github/workflows/dependabot-auto-merge.yml` | agent workflows | auto-merge for action-pin updates (§8) |
| `.github/release.yml`, `.github/dependabot.yml`, `.gitleaks.toml`, `.github/zizmor.yml`, `.github/actionlint.yaml` (if needed) | agent workflows | release-note categories, update schedule, scan rules, linter settings |
| `tools/deploy.py`, `tools/labels_sync.py`, `tools/tests/test_*.py`, lint fixes in the existing `tools/*.py` | agent **tooling** | the deploy and drift tool, label sync, their unit tests |
| `tools/check.sh`, `tools/setup-checks.sh`, `README.md`, `CONTRIBUTING.md`, `docs/release-checklist.md`, `docs/README.md`, `SECURITY.md` | agent **checks-and-docs** | one check script for VM and CI, its installer, the documents |
| `tools/requirements-checks.txt` | coordinator (#222) | hash-pinned Python check tools (§3) |
| `.github/workflows/code-scanning-triage.yml`, `tools/code_scanning_issue.py`, `tools/tests/test_code_scanning_issue.py` | coordinator (#222) | the one code scanning issue (§4.6) |

Current (2026-10-25, build 316): there is no `.github/zizmor.yml`; zizmor
runs with its defaults at `--min-severity medium`
(`tools/check.sh:check_workflows`).

Everything else in the checkout is edited by others at the same time. No
agent runs `git`; the coordinator integrates and commits on the branch
`ci/cicd-gitops-204` (PR "Closes #204").

Conventions: Python 3.12, standard library only (`tools/` has no
dependencies; `pyyaml` is **not** assumed: `deploy/house.yaml` is written in
the flat `key: value` subset §6 defines and parsed with a few lines), `ruff`
clean under `ruff.toml`, unit tests with `unittest` under `tools/tests/`
(`python3 -m unittest discover -s tools/tests -v`), shell scripts bash with
`set -euo pipefail` and shellcheck clean, workflows actionlint and zizmor
clean, every action pinned to a full commit SHA with the version in a
trailing comment (`uses: actions/checkout@<sha> # v7.0.0`), every job with
`timeout-minutes` and the least `permissions:` it needs (the workflow level
sets `permissions: {}` or `contents: read`, jobs add what they need).
Dates and build numbers in documents are absolute.

## 3. One script runs the checks: `tools/check.sh`

`tools/check.sh [--strict] [--only <name>...]`

Runs, in this order, printing one line per check (`ok`, `FAIL`, `skip
(<tool> not installed)`), and exits 1 if any failed; `--strict` turns every
skip into a failure (CI uses it, so nothing is silently skipped on the
runner). Since #456 the checks run at the same time, each one's output kept
apart and reported in this order as soon as it and every check before it are
done, so the output is that of a serial run; `secrets` starts once
`python-lint` is done (ruff may write `.ruff_cache` while gitleaks reads the
tree). `JOBS` caps how many checks run at once and how many processes each
parallel tool starts (default `nproc`; `JOBS=1` runs everything serially):

| Name | Command | Scope |
| --- | --- | --- |
| `lua-lint` | `luacheck src tests tools`, as shards of files on every core (`tools/parallel.py luacheck`, which prints what one luacheck run prints) | as today |
| `lua-test` | `busted tests`, one busted a spec file on every core (`tools/parallel.py busted`: the output of every file that failed or printed more than its progress line, then busted's total) | as today |
| `shell` | `shellcheck -S style` | `tools/*.sh`, `setup-vm.sh` if present in the repository (it is not today) |
| `python-lint` | `ruff check tools` and `ruff format --check tools` | `tools/**/*.py` |
| `python-test` | `python3 -B -m unittest discover -s tools/tests`, one process a test module (`tools/parallel.py unittest`, then unittest's summary of the whole run; `-B`: no `__pycache__`, whose constant-folded test vectors the `secrets` tree scan would flag) | `tools/tests` |
| `xml` | well-formedness of every `src/*/driver.xml` with `python3 -c` and `xml.etree` (no xmllint: it needs apt) | `src/*/driver.xml` |
| `powershell` | `pwsh -c "Invoke-ScriptAnalyzer -Path tools/composer -Recurse -Severity Error -EnableExit"` | `tools/composer/*.psm1`; skip when `pwsh` is missing (the VM has none; GitHub's Ubuntu runners have it) |
| `workflows` | `actionlint` then `zizmor --min-severity medium .github/workflows` | `.github/workflows/*.yml` |
| `secrets` | `gitleaks dir . --config .gitleaks.toml --no-banner --redact` and, at the same time, `gitleaks git . --config .gitleaks.toml --no-banner --redact --log-opts=<refs>`: on the VM `--all`, the history of every local ref (branches, tags, stashes, remote-tracking refs), because a stale tag or branch can hold history that never reached GitHub and a `--tags` or `--mirror` push would publish it (security review 2026-10-25, finding 14); in CI (`GITHUB_ACTIONS=true`) `HEAD`, the history a pull request publishes (its `fetch-depth: 0` checkout also holds every other branch and tag, whose findings are not the pull request's) | tree and history |
| `house` | `python3 tools/deploy.py validate` (§6; offline: schema and value checks only) | `deploy/house.yaml` |
| `changelog` | `python3 tools/changelog.py check --file CHANGELOG.md` | `CHANGELOG.md` against `docs/changelog-design.md` |
| `links` | `python3 tools/check_links.py` | every link in every tracked Markdown file and in every driver's Documentation tab (`src/*/www/documentation.html`: three then, four since 1.1) resolves (files and heading anchors); `--unlinked` lists the documents `README.md` does not reach, for the owner's decision on what the front page links (never a failure) |
| `doc-tabs` | `python3 tools/check_doc_tabs.py` (since 2026-11-13, #492; security review 2026-11-13, I-7), one process a file | every `src/*/www/*.html`: nothing runs or fetches from outside the package (no `script`, `iframe`, `frame`, `object`, `embed`, `applet`, `form`, `base` or `link` element, no meta refresh, no `on…=` attribute, no conditional comment; `src`, `srcset`, `background` and the other fetched addresses, and CSS `url()`, only relative paths inside `www/`; links only in-page, relative, `http`, `https` or `mailto`; no `@import`, `expression()` or `behavior`). `tools/build.sh` runs it again on each staged tab, the changelog filled in |

`tools/setup-checks.sh` installs what the VM lacks into `~/.local/bin`
without `sudo`. `ruff`, `zizmor` and `shellcheck-py` come from
`tools/requirements-checks.txt`, which pins each by version and by the
sha256 of every file PyPI has for it; they are installed one at a time with
`python3 -m pip install --require-hashes --no-deps --only-binary=:all:
--user --break-system-packages`, so pip refuses an unlisted hash, any
dependency and any source build. `actionlint` and `gitleaks` are pinned
release binaries whose sha256 the script carries and verifies; when a
release URL fails, the script fetches the same asset by its pinned id from
the REST API (#419). Today:
ruff 0.17.2, zizmor 1.31.1, shellcheck-py 0.10.0.1, actionlint 1.7.12,
gitleaks 8.30.1. Current (2026-11-13, #478): ruff 0.17.3, zizmor 1.31.1,
shellcheck-py 0.11.0.1, actionlint 1.7.12, gitleaks 8.30.1
(`tools/requirements-checks.txt`, `tools/setup-checks.sh`; Dependabot
moves the first three). CI runs the same script (ubuntu-latest has `shellcheck`
and `pwsh` already; the script skips what is present). Since #456 it
installs in three lanes at the same time (the pip packages one after
another, actionlint, gitleaks) and prints their lines in the order above;
`JOBS=1` runs the lanes one after another. It prints each
tool's version at the end. Without `python3 -m pip` it fails with a clear
line: the hash check is pip's, so there is no `pipx` or `uv` fallback.

## 10. Done when

- A PR on this branch shows the four jobs green; `tools/check.sh --strict`
  passes on the VM after `tools/setup-checks.sh` (with `powershell`
  skipped: no `pwsh` on the VM, so the VM run is `--strict` with
  `--only` everything but `powershell`, and the contract says so).
- `v1.0` re-cut from the merge commit by the dispatch path carries the
  packages, `SHA256SUMS.txt`, `manifest.json` and the attestation bundle,
  and the generated notes.
  Current (2026-10-25): `v1.0` carries the seven files of §5.2, the
  in-toto file included (read with `gh release view v1.0`).
- `deploy/house.yaml` set to that build in a PR; the drift workflow opens
  `Deploy v1.0 (build N) to the house`; `deploy.py start` → the Windows
  session installs from the GitHub URLs → `deploy.py done` → the issue is
  closed by the tool, the environment page shows the deployment, `deploy.py
  status` exits 0.
- Branch protection, repository settings, labels, tag ruleset, CodeQL as §8.
- README (badges, "How a change reaches the house"), CONTRIBUTING (the
  checks, `tools/check.sh`), `docs/release-checklist.md` (release by
  dispatch, deploy by `deploy.py`, no build-number stamping: the README
  and status link to the Releases and Environments pages instead),
  `CLAUDE.md` (Deploy section), `docs/status.md`, this document, and a
  Discussions post of the hand-backs.
