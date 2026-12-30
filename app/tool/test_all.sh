#!/bin/bash
# ============================================================================
# test_all.sh -- the full app suite and its coverage gate, in one call.
#
# A few `flutter test --coverage` jobs, one after the other: the screens
# (test/ui) in UI_PARTS parts, and everything else. The build wrapper (SHIMS) reads
# app/dart_test.yaml ("one-bundle-coverage") and compiles each job's test
# files as a few bundles, not one by one. One job of everything took 48 s,
# and the 60 s cap, which also counts the wait for a build slot, killed it
# four times in a row on 2026-12-26; at load 70-120 half the screens in one
# job were killed too (2026-12-30). A part that passed is remembered, so after a
# kill only the others run again.
#
# A green tree is remembered by a hash of lib/, test/, tool/, pubspec.lock and
# dart_test.yaml: a second call on the same tree ends at once.
#
# Usage (from anywhere): [TEST_ALL_UI_PARTS=6] app/tool/test_all.sh [--fresh]
#   Prints "All tests passed" and exits 0. Exit 75 = call again: no build slot,
#   or the parts so far took so long that the next (about 17 s) would run into
#   the 60 s cap.
# Needs: fvm, sha256sum, ~/.claude/scripts/capped.sh, and todoImplementer's
# build wrapper. Without the wrapper every test file compiles by itself: right,
# but 1-5 min.
# ============================================================================
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly APP_DIR
readonly CAPPED="$HOME/.claude/scripts/capped.sh"
readonly SHIMS="$HOME/.cache/todoImplementer/shims"
readonly STATE="build/test_all"
readonly QUEUED=75
readonly UI_PARTS="${TEST_ALL_UI_PARTS:-2}" # more of them, each shorter, on a loaded machine
readonly START_REST_S="${TEST_ALL_START_REST_S:-38}" # start no further part later than this

cd "$APP_DIR"
mkdir -p "$STATE"
[[ "${1:-}" == "--fresh" ]] && rm -f "$STATE"/*green

# Everything a test result depends on.
key="$(find lib test tool pubspec.lock dart_test.yaml -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)"
if [[ -f "$STATE/green" && "$(<"$STATE/green")" == "$key" ]]; then
    echo "All tests passed (tree $key, remembered)"
    exit 0
fi

# The wrapper that bundles the test files is only on a board session's PATH. In any other shell each file compiled
# by itself, and no part, however small, got under the cap (2026-12-30).
[[ ! -x "$SHIMS/fvm" || ":$PATH:" == *":$SHIMS:"* ]] || export PATH="$SHIMS:$PATH"

runner=()
# TODOIMPL_BUILD_CAP: the build queue's wait counts against the 60 s, and a slot taken after 40 s of it
# left the run 20 s and a kill. Give up after 8 s instead (exit 75, the place is kept).
[[ -x "$CAPPED" ]] && runner=(env CAP_CPU_PCT=20 CAP_MEM=4G "TODOIMPL_BUILD_CAP=${TEST_ALL_QUEUE_WAIT_S:-8}" "$CAPPED")
# run_part <name> <test path...>: one job; its coverage goes to coverage/<name>.info.
run_part() {
    local name="$1" rc=0
    shift
    local log="$STATE/$name.log" info="coverage/$name.info"
    if [[ -f "$info" && -f "$STATE/$name.green" && "$(<"$STATE/$name.green")" == "$key" ]]; then
        return 0
    fi
    rm -f "$info" # an old one must not pass the gate for this run
    "${runner[@]}" fvm flutter test --no-pub --coverage --coverage-path="$info" --reporter=compact "$@" >"$log" 2>&1 || rc=$?
    if ((rc == QUEUED)) && ! grep -q 'Some tests failed' "$log"; then
        echo "pending: no build slot yet; run again"
        exit "$QUEUED"
    fi
    # A run that was killed can exit 0: trust only the reporter's last verdict.
    if ((rc != 0)) || ! grep -q 'All tests passed!' "$log"; then
        tr '\r' '\n' <"$log" | grep -E '^\s*(Expected|Actual|Which)|\[E\]|Error:|Some tests failed|^Failing|TIME CAP' | tail -30 || true
        echo "test_all: $name failed (rc=$rc); full log: $APP_DIR/$log" >&2
        exit 1
    fi
    echo "$key" >"$STATE/$name.green"
}

rest=()
for dir in test/*/; do
    [[ "$dir" == test/ui/ || -z "$(find "$dir" -name '*_test.dart' -print -quit)" ]] || rest+=("${dir%/}")
done
# enough_time <part>: ends the call when <part> would run into the 60 s cap.
enough_time() {
    ((SECONDS > START_REST_S)) || return 0
    echo "pending: the parts before $1 passed in ${SECONDS} s and are remembered; run again"
    exit "$QUEUED"
}
infos=()
for ((part = 0; part < UI_PARTS; part++)); do
    # Every UI_PARTS-th screen test file, so the parts are about as long.
    mapfile -t files < <(find test/ui -name '*_test.dart' | sort | awk -v n="$UI_PARTS" -v p="$part" 'NR % n == p')
    name="ui_$((part + 1))of$UI_PARTS"
    enough_time "$name"
    run_part "$name" "${files[@]}"
    infos+=("coverage/$name.info")
done
enough_time rest
run_part rest "${rest[@]}"
fvm dart run tool/check_coverage.dart "${infos[@]}" coverage/rest.info
echo "$key" >"$STATE/green"
echo "All tests passed (tree $key)"
