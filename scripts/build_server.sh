#!/bin/bash
# ============================================================================
# build_server.sh DIR -- the Dart server of the tutor, built from DIR (a
# checkout) into DIR/server: bin/tutor and the library beside it. A release
# copies that folder; scripts/tutor_program.sh starts it.
# ============================================================================
set -euo pipefail

readonly QUEUED=75 # what a build ends with while it still waits for its turn
cd "${1:?usage: build_server.sh DIR}"
OUT="$PWD/server"
readonly OUT

cd packages/tutor_server
dart pub get --enforce-lockfile >/dev/null
# In packages/tutor_server/build, which git does not see.
rm -rf build/cli
while :; do
    rc=0
    dart build cli -o build/cli || rc=$?
    ((rc == QUEUED)) || break
done
((rc == 0)) || exit "$rc"
build/cli/bundle/bin/tutor --help >/dev/null
rm -rf "$OUT"
mv build/cli/bundle "$OUT"
echo "server build: $OUT"
