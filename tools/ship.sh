#!/usr/bin/env bash
# Cut a release and verify it for the house in one command (docs/release-checklist.md):
# starts the Release workflow for VERSION, waits for that run, then runs
# `deploy.py start --tag vVERSION`, which downloads and verifies the packages and writes
# build/release/vVERSION/BRIEF.md for the Windows Composer session.
#
# Usage: tools/ship.sh VERSION [--note TEXT]
#   VERSION  1.0, or 1.1-beta.1 for a prerelease (a leading v is accepted)
#   --note   quoted in the brief (for example that the build changes <capabilities>)
set -euo pipefail

usage() {
	echo "usage: tools/ship.sh X.Y[-beta.N] [--note TEXT]" >&2
}

version=""
note=""
while [[ $# -gt 0 ]]; do
	case "$1" in
		--note)
			if [[ $# -lt 2 ]]; then
				usage
				exit 2
			fi
			note="$2"
			shift 2
			;;
		-h | --help)
			usage
			exit 0
			;;
		-*)
			usage
			exit 2
			;;
		*)
			if [[ -n "$version" ]]; then
				usage
				exit 2
			fi
			version="${1#v}"
			shift
			;;
	esac
done
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+(-beta\.[1-9][0-9]*)?$ ]]; then
	usage
	exit 2
fi
tag="v$version"

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# The newest run id before the dispatch: the run this script starts is the first one above it.
latest_run() {
	gh run list --workflow release.yml --event workflow_dispatch --limit 1 --json databaseId --jq '.[0].databaseId // 0'
}
before="$(latest_run)"
gh workflow run release.yml -f "version=$version"

run_id=0
for _ in $(seq 1 30); do
	sleep 2
	run_id="$(latest_run)"
	if [[ "$run_id" -gt "$before" ]]; then
		break
	fi
done
if [[ "$run_id" -le "$before" ]]; then
	echo "ship.sh: the Release run did not appear within a minute" >&2
	exit 1
fi
echo "Release run $run_id started for $tag"
gh run watch "$run_id" --exit-status

start=(python3 tools/deploy.py start --tag "$tag")
if [[ -n "$note" ]]; then
	start+=(--note "$note")
fi
"${start[@]}"
echo "Send build/release/$tag/BRIEF.md to the Windows Composer session; then: python3 tools/deploy.py done --devices N (or failed --note TEXT)"
