#!/bin/sh
# Create the remote-tip regression fixture for the archive layout benchmark.
# Pass the printed path as TEST_RUNNER_GITUP_BENCHMARK_REPOSITORY to xcodebuild.
set -eu

source_repo=${1:-"$(dirname "$0")/../Third-Party/libgit2"}
objects=$(git -C "$source_repo" rev-parse --path-format=absolute --git-path objects)
tip=$(git -C "$source_repo" rev-parse HEAD)
fixture=$(mktemp -d "${TMPDIR:-/tmp}/gitup-crowded-history.XXXXXX")
git init --quiet --bare "$fixture"
printf '%s\n' "$objects" > "$fixture/objects/info/alternates"
git -C "$fixture" update-ref refs/heads/main "$tip"
git -C "$fixture" symbolic-ref HEAD refs/heads/main

# Project every sixth first-parent ancestor as a separate remote tip.
git -C "$source_repo" rev-list --first-parent --max-count=481 "$tip" > "$fixture/ancestors.tmp"
awk 'NR > 1 && (NR - 1) % 6 == 0 { print "create refs/remotes/archive/tip-" n+0, $1; n++ }' \
    "$fixture/ancestors.tmp" | git -C "$fixture" update-ref --stdin
rm "$fixture/ancestors.tmp"
printf '%s\n' "$fixture"
