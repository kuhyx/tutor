#!/bin/bash
# ============================================================================
# build_gate.sh DIR -- the lock window of the tutor, built from DIR (a
# checkout) into DIR/gate: tutor_gate and what Flutter needs beside it. A
# release copies that folder; `tutor gate` starts it (scripts/tutor_program.sh).
# ============================================================================
set -euo pipefail

readonly QUEUED=75 # what a build ends with while it still waits for its turn
cd "${1:?usage: build_gate.sh DIR}"
OUT="$PWD/gate"
readonly OUT

cd packages/tutor_gate
flutter pub get --enforce-lockfile >/dev/null
while :; do
    rc=0
    flutter build linux --release --no-pub || rc=$?
    ((rc == QUEUED)) || break
done
((rc == 0)) || exit "$rc"
readonly BUNDLE=build/linux/x64/release/bundle
[[ -x "$BUNDLE/tutor_gate" ]] || {
    echo "build_gate: the build left no lock window" >&2
    exit 1
}
rm -rf "$OUT"
mv "$BUNDLE" "$OUT"
# A build that changed nothing keeps the old time, and the release looks at it.
touch "$OUT/tutor_gate"
echo "gate build: $OUT"
