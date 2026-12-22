#!/bin/bash
# Builds the public browser version into app/build/site (~/src/utils/site_app).
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# Built from a copy: this repo may hold a real lib/config/firebase_local.dart,
# which must never reach the public build. The copy gets empty values.
copy=$(mktemp -d -p "${TMPDIR:-/var/tmp}")
trap 'rm -rf "$copy"' EXIT
tar -C "$repo" --exclude=./.git --exclude=./.venv --exclude=build \
    --exclude=.dart_tool --exclude=node_modules --exclude=firebase_local.dart \
    -cf - . | tar -C "$copy" -xf -

cd "$copy/app"
fvm flutter pub get >/dev/null
fvm dart run tool/write_firebase_config.dart --placeholder
fvm flutter build web --release --csp --no-web-resources-cdn --no-source-maps --no-wasm-dry-run \
    --no-wasm-dry-run --base-href "${SITE_BASE:-/apps/tutor/}" \
    --dart-define=SITE_APP=true -t lib/site/main.dart -o build/site

# The stock page speaks of a PC; only the public build is rewritten.
sed -i 's|<meta name="description" content="[^"]*">|<meta name="description" content="Flashcards checked against their source, and a tutor chat that teaches one card at a time. Kept in your own browser.">|' \
    build/site/index.html

# --no-source-maps --no-wasm-dry-run still ships flutter.js.map, and the publisher refuses maps.
find build/site -name '*.map' -delete

rm -rf "$repo/app/build/site"
mkdir -p "$repo/app/build"
cp -r build/site "$repo/app/build/site"
