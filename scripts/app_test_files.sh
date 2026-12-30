#!/bin/bash

# ============================================================================
# Run named test files of the Flutter app, each in its own short run.
#
# Usage: scripts/app_test_files.sh test/ui/stats_screen_test.dart [more...]
#   Prints the failures and one summary line. Exit 0 = all passed, 1 = not.
#
# Why not one `flutter test` of them all: todoImplementer's build wrapper lets
# a run of ONE file pass the queue of full builds, and more than one waits in
# it (2026-12-30: 27 builds ahead, no test started in 15 min).
#
# Why a build folder in RAM: each run reads and rewrites a compile cache of
# 110 MB. On the busy drive one file took 41 s, and in RAM 10 s (2026-12-30).
# `build-dir` in flutter's settings names the folder. It must be a path below
# app/ without `..`, so it is a link, app/build/ram<lane>, made anew each time.
# ============================================================================

set -euo pipefail

readonly SHIMS="$HOME/.cache/todoImplementer/shims"
readonly RAM="${APP_TEST_RAM-/dev/shm}" # empty: never
readonly RAM_FREE_MB=2000
readonly WIDTH=2 # runs at once, each with its own build folder
readonly FILE_CAP_S=55
readonly QUEUE_WAIT_S=8 # the cap counts the queue's wait too: give up then (75, the place is kept) and ask again
readonly QUEUED=75
readonly KILLED=124 # by timeout

(($#)) || { echo "usage: ${0##*/} test/<path>_test.dart..." >&2; exit 2; }
cd "$(dirname "${BASH_SOURCE[0]}")/../app"
[[ ! -x "$SHIMS/fvm" || ":$PATH:" == *":$SHIMS:"* ]] || export PATH="$SHIMS:$PATH"
for file in "$@"; do
    [[ -f "$file" ]] || { echo "no such test file: app/$file" >&2; exit 2; }
done

logs="$(mktemp -d)"
trap 'rm -rf -- "$logs"' EXIT

# ram_build <lane>: prints a flutter settings folder whose build folder is in
# RAM. Prints nothing when RAM is short: that run uses app/build.
ram_build() {
    local free dir
    [[ -n "$RAM" && -w "$RAM" ]] || return 0
    free="$(df --output=avail -m "$RAM" | tail -1)"
    ((free >= RAM_FREE_MB)) || return 0
    # The checkout's path is in the name: two worktrees must not share one.
    dir="$RAM/tutor-app-test.$UID.$(pwd -P | sha256sum | cut -c1-8)/$1"
    mkdir -p "$dir/build" build
    ln -sfn "$dir/build" "build/ram$1"
    /usr/bin/python3 - "${XDG_CONFIG_HOME:-$HOME/.config/flutter}/settings" "$dir" "build/ram$1" <<'PY'
import json, os, sys
source, folder, build = sys.argv[1:]
try:
    with open(source, encoding="utf-8") as f:
        settings = json.load(f)
except (OSError, ValueError):
    settings = {}
settings["build-dir"] = build
with open(os.path.join(folder, "settings"), "w", encoding="utf-8") as f:
    json.dump(settings, f)
PY
    printf '%s\n' "$dir"
}

# run_lane <lane> <file...>: its files, one after the other.
run_lane() {
    local lane="$1" config file log rc tries
    shift
    config="$(ram_build "$lane")"
    for file in "$@"; do
        log="$logs/${file//\//_}.log" tries=0
        while :; do
            rc=0
            env ${config:+"XDG_CONFIG_HOME=$config"} "TODOIMPL_BUILD_CAP=$QUEUE_WAIT_S" timeout "$FILE_CAP_S" \
                fvm flutter test --no-pub --reporter=compact "$file" >"$log" 2>&1 || rc=$?
            # The first run in a new folder compiles everything, and the cap can kill it. Its compile cache stays:
            # one more try.
            ((rc == QUEUED || (rc == KILLED && tries++ == 0))) || break
            sleep 1
        done
        # A killed run can exit 0: only the reporter's own verdict counts.
        if ((rc == 0)) && grep -q 'All tests passed!' "$log"; then
            touch "$log.ok"
        else
            echo "FAIL $file (rc=$rc)"
            tr '\r' '\n' <"$log" | grep -aE '^\s*(Expected|Actual|Which)|\[E\]|Error:' | cut -c1-200 | head -20 || true
        fi
    done
}

for ((lane = 0; lane < WIDTH; lane++)); do
    mine=()
    for ((i = lane + 1; i <= $#; i += WIDTH)); do mine+=("${!i}"); done
    ((${#mine[@]})) && run_lane "$lane" "${mine[@]}" &
done
wait
passed="$(find "$logs" -name '*.ok' | wc -l)"
echo "app: $passed of $# test file(s) passed in ${SECONDS} s"
((passed == $#))
