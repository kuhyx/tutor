#!/bin/bash
# ============================================================================
# build_web.sh APP_DIR -- the desktop web build of a deploy, into
# APP_DIR/build/web, compiled only when an input of it changed.
#
# The compile is 35 s of one CPU on a quiet PC and took 62-70 s on a full one
# (2026-12-24), with a build slot held all along. deploy.sh builds in a new
# folder each time, so Flutter's own cache never helped, and about every second
# change of this repo does not touch the app. So a finished build is kept
# under a hash of everything it is made from, and used again for the same hash.
#
# Same JS as a plain `build web --release --base-href /app/`, minus work that
# only costs time: pub get is a step of its own (--no-pub), and the wasm dry
# run (compiles wasm to a scratch dir, prints warnings, writes no output) is off.
# Needs: fvm, a `pub get` in APP_DIR. TUTOR_WEB_CACHE moves the kept builds.
# ============================================================================
set -euo pipefail

readonly CACHE="${TUTOR_WEB_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/tutor-deploy/web}"
readonly KEEP=3
readonly QUEUED=75 # what a build ends with while it still stands in the board's queue
readonly BUILD=(fvm flutter build web --release --no-pub -O1 --no-wasm-dry-run
    --no-source-maps --no-tree-shake-icons --base-href /app/)

cd "${1:?usage: build_web.sh APP_DIR}"

# Packages are pinned by pubspec.lock and Flutter by .fvmrc; tutor_core is a
# folder of this repo; lib/ holds the Firebase config. The generated l10n code is an output of the build.
inputs_hash() {
    {
        printf '%s\n' "${BUILD[*]}"
        find .fvmrc lib ../packages/tutor_core/lib web assets pubspec.yaml pubspec.lock l10n.yaml -type f \
            -not -path 'lib/l10n/gen/*' -print0 | sort -z | xargs -0 sha256sum
    } | sha256sum | cut -d' ' -f1
}

# In a board session one call waits 40 s for a build slot, then ends with 75; the
# same command from the same folder keeps its place. A rerun of deploy.sh makes
# a new snapshot, so it went to the back of the queue each time (2026-12-24).
compile() {
    local rc
    while :; do
        rc=0
        "${BUILD[@]}" || rc=$?
        ((rc == QUEUED)) || return "$rc"
    done
}

# Under its final name only when complete: a deploy may be cut off at any time.
keep() {
    local part
    mkdir -p "$CACHE"
    part="$(mktemp -d -p "$CACHE" part-XXXXXX)"
    cp -R build/web "$part/web"
    rm -rf "${CACHE:?}/$1"
    mv -T "$part" "$CACHE/$1"
    find "$CACHE" -mindepth 1 -maxdepth 1 -name 'part-*' -mmin +60 -exec rm -rf {} +
    find "$CACHE" -mindepth 1 -maxdepth 1 -not -name 'part-*' -printf '%T@ %p\0' |
        sort -zrn | tail -zn "+$((KEEP + 1))" | cut -zd' ' -f2- | xargs -0r rm -rf
}

key="$(inputs_hash)"
if [[ -f "$CACHE/$key/web/main.dart.js" ]]; then
    rm -rf build/web
    mkdir -p build
    # No -p: tutor_deploy.sh refuses a build older than the sources beside it.
    cp -R "$CACHE/$key/web" build/web
    touch "$CACHE/$key"
    echo "web build: the app is unchanged, the kept build ${key:0:12} is used"
    exit 0
fi
compile
keep "$key"
