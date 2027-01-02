#!/bin/bash
# Both versions of the lock on hidden X servers. See tool/verify_nested.dart.
# Needs: Xvfb, xdotool, setxkbmap, ImageMagick, faketime, unshare, and what the
# Python lock needs. With BUILT=1 it takes the last build and makes none.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo="$(cd ../.. && pwd)"
if [[ -z "${BUILT:-}" ]]; then
    "$repo/scripts/build_server.sh" "$repo"
    "$repo/scripts/build_gate.sh" "$repo"
fi
dart run tool/verify_nested.dart "$repo" "$@"
