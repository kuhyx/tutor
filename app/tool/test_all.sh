#!/bin/bash
# ============================================================================
# test_all.sh -- the full app suite and its coverage gate, in one call (~45 s).
#
# One `flutter test --coverage` of everything. The build wrapper behind
# capped.sh reads app/dart_test.yaml ("one-bundle-coverage") and compiles all
# test files as a few bundles, not one by one: 41 s for 264 files on
# 2026-12-25. The 48 chunks this script ran before took ten minutes or more,
# because each chunk compiled the app again.
#
# A green tree is remembered by a hash of lib/, test/, tool/, pubspec.lock and
# dart_test.yaml: a second call on the same tree ends at once.
#
# Usage (from anywhere): app/tool/test_all.sh [--fresh]
#   Prints "All tests passed" and exits 0. Exit 75 = no build slot, call again.
# Needs: fvm, sha256sum, ~/.claude/scripts/capped.sh. Without capped.sh every
# test file compiles by itself: right, but 1-5 min.
# ============================================================================
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly APP_DIR
readonly CAPPED="$HOME/.claude/scripts/capped.sh"
readonly STATE="build/test_all"
readonly QUEUED=75

cd "$APP_DIR"
mkdir -p "$STATE"
[[ "${1:-}" == "--fresh" ]] && rm -f "$STATE/green"

# Everything a test result depends on.
key="$(find lib test tool pubspec.lock dart_test.yaml -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)"
if [[ -f "$STATE/green" && "$(<"$STATE/green")" == "$key" ]]; then
    echo "All tests passed (tree $key, remembered)"
    exit 0
fi

runner=()
[[ -x "$CAPPED" ]] && runner=(env CAP_CPU_PCT=20 CAP_MEM=4G "$CAPPED")
log="$STATE/run.log"
rm -f coverage/lcov.info # an old one must not pass the gate for this run
rc=0
"${runner[@]}" fvm flutter test --no-pub --coverage --reporter=compact >"$log" 2>&1 || rc=$?
if ((rc == QUEUED)) && ! grep -q 'Some tests failed' "$log"; then
    echo "pending: no build slot yet; run again"
    exit "$QUEUED"
fi
# A run that was killed can exit 0: trust only the reporter's last verdict.
if ((rc != 0)) || ! grep -q 'All tests passed!' "$log"; then
    tr '\r' '\n' <"$log" | grep -E '^\s*(Expected|Actual|Which)|\[E\]|Error:|Some tests failed|^Failing|TIME CAP' | tail -30 || true
    echo "test_all: failed (rc=$rc); full log: $APP_DIR/$log" >&2
    exit 1
fi
fvm dart run tool/check_coverage.dart coverage/lcov.info
echo "$key" >"$STATE/green"
echo "All tests passed (tree $key)"
