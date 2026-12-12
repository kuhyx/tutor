#!/bin/bash
# ============================================================================
# test_chunks.sh -- the full app suite + coverage gate, in calls under 60 s.
#
# `flutter test --total-shards` splits TESTS, not files: every shard still
# compiles all ~180 test files (~37 s), so no shard ever got faster. This
# splits the FILES into CHUNKS groups instead. Each call runs the next chunk
# not yet green, then more while the call is under BUDGET_S; when every
# chunk is green it merges their lcov and runs tool/check_coverage.dart.
# Repeat until it prints "All tests passed" (exit 0); exit 75 = call again.
#
# Progress lives in build/test_chunks/<key>/, keyed by a hash of lib/, test/,
# tool/ and pubspec.lock: any edit starts over, an unchanged tree resumes.
#
# Usage (from anywhere): app/tool/test_chunks.sh [--fresh]
# The compact reporter keeps the "All tests passed!" verdict on CI (auto picks github there).
# Every call ends under BUDGET_S: a started chunk is never one that would not fit (the slowest so far is the guess).
# Needs: fvm (CI has plain flutter: used when fvm is absent), lcov, sha256sum; ~/.claude/scripts/capped.sh when present.
# ============================================================================

set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly APP_DIR
# 48 chunks of ~5 files: every chunk is one `flutter test` that holds a build slot
# (the board flags a slot held > 60 s). 20-file chunks (12 chunks) took 60-74 s at
# load 15-20 (idle I/O class, CPU cap); 5-file chunks take ~8 s under the same load.
readonly CHUNKS="${TEST_CHUNKS:-48}"
readonly BUDGET_S="${TEST_CHUNK_BUDGET_S:-40}"  # a call ends before this: another chunk starts only if the slowest one so far still fits
readonly CAPPED="$HOME/.claude/scripts/capped.sh"
readonly PENDING=75
# fvm pins the SDK on the dev box; CI installs it directly, so no fvm there.
if command -v fvm >/dev/null; then FLUTTER=(fvm flutter) DART=(fvm dart); else FLUTTER=(flutter) DART=(dart); fi

die() { echo "test_chunks: $*" >&2; exit 1; }

tree_key() {
    # Content hash of everything a test result depends on.
    (cd "$APP_DIR" && find lib test tool pubspec.lock -type f \( -name '*.dart' -o -name '*.json' -o -name pubspec.lock \) -print0 \
        | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)
}

chunk_files() {
    # Every CHUNKS-th test file, starting at index $1 (stable sorted order).
    (cd "$APP_DIR" && find test -name '*_test.dart' | sort | awk -v k="$CHUNKS" -v i="$1" 'NR % k == i')
}

run_chunk() {
    local i="$1" state="$2" log
    log="$state/chunk_$i.log"
    local -a files runner=()
    mapfile -t files < <(chunk_files "$i")
    [[ -x "$CAPPED" ]] && runner=(env CAP_CPU_PCT=20 CAP_MEM=4G "$CAPPED")
    echo "chunk $((i + 1))/$CHUNKS: ${#files[@]} files"
    local rc=0
    (cd "$APP_DIR" && "${runner[@]}" "${FLUTTER[@]}" test --reporter=compact --no-pub --no-dds --concurrency=4 \
        --coverage --coverage-path "$state/chunk_$i.info" "${files[@]}") >"$log" 2>&1 || rc=$?
    # The build lock's own "waited its cap, place parked" exit: ask for another call, not a failure.
    if [[ $rc -eq $PENDING ]] && grep -q 'buildlock:' "$log" && ! grep -q 'Some tests failed' "$log"; then
        echo "pending: chunk $((i + 1))/$CHUNKS waits for a build slot; run again"
        exit "$PENDING"
    fi
    # A SIGTERMed run can exit 0: trust only the reporter's last verdict.
    if [[ $rc -ne 0 ]] || ! grep -q 'All tests passed!' "$log"; then
        grep -E '^\s*(Expected|Actual|Which)|\[E\]|Some tests failed|^Failing|test/.*_test\.dart' "$log" | tail -30
        die "chunk $((i + 1)) failed (rc=$rc); full log: $log"
    fi
    touch "$state/chunk_$i.ok"
}

finish() {
    local state="$1" i
    local -a merge=()
    for ((i = 0; i < CHUNKS; i++)); do merge+=(-a "$state/chunk_$i.info"); done
    lcov --quiet "${merge[@]}" -o "$APP_DIR/coverage/lcov.info" --ignore-errors empty,inconsistent >/dev/null
    (cd "$APP_DIR" && "${DART[@]}" run tool/check_coverage.dart coverage/lcov.info) || die "coverage gate failed"
    echo "All tests passed ($CHUNKS chunks, key $(basename "$state"))"
}

main() {
    command -v lcov >/dev/null || die "lcov missing: sudo pacman -S lcov"
    local key state start i
    key="$(tree_key)"
    state="$APP_DIR/build/test_chunks/$key-k$CHUNKS"
    [[ "${1:-}" == "--fresh" ]] && rm -rf "$APP_DIR/build/test_chunks"
    mkdir -p "$state" "$APP_DIR/coverage"
    start=$SECONDS
    local slowest=0 t0
    for ((i = 0; i < CHUNKS; i++)); do
        [[ -f "$state/chunk_$i.ok" ]] && continue
        if ((SECONDS - start + slowest >= BUDGET_S)); then
            echo "pending: chunk $((i + 1))/$CHUNKS next; run again"
            exit "$PENDING"
        fi
        t0=$SECONDS
        run_chunk "$i" "$state"
        ((SECONDS - t0 > slowest)) && slowest=$((SECONDS - t0))
        echo "chunk $((i + 1))/$CHUNKS passed ($((SECONDS - start)) s)"
    done
    finish "$state"
}

main "$@"
