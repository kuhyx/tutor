#!/bin/bash
# ============================================================================
# One-command deploy: build the desktop web app, then put it live with
# tutor_deploy.sh (fresh release, smoke test, wait for idle, restart
# tutor.service). Idempotent; exits non-zero unless the smoke test passes.
# The phone app ships through CI-signed release APKs, not from here.
#
# It ships the committed HEAD only. It builds and deploys from a throwaway
# detached worktree of HEAD, never the working tree: another change may sit
# uncommitted in ~/src/tutor (2026-12-07: media/crop edits), and copying the
# working tree would have put it live. The uncommitted files it leaves out
# are listed first. The gitignored Firebase config is copied in, and the
# snapshot borrows this checkout's .venv (tutor_launch.sh's python).
# ============================================================================
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
readonly REPO
readonly SNAP_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/tutor-deploy"
readonly FIREBASE_LOCAL="app/lib/config/firebase_local.dart"
readonly QUEUED=75  # what a build ends with while it still stands in the board's queue
SNAP=""

cleanup() {
    if [[ -n "$SNAP" ]]; then
        git -C "$REPO" worktree remove --force "$SNAP" 2>/dev/null || rm -rf "$SNAP"
        git -C "$REPO" worktree prune
    fi
}
trap cleanup EXIT

warn_unshipped() {
    local dirty
    dirty="$(git -C "$REPO" status --porcelain --untracked-files=all)"
    [[ -z "$dirty" ]] && return 0
    echo "Not shipped (uncommitted in $REPO; commit it to deploy it):"
    printf '%s\n' "$dirty" | sed 's/^/  /'
}

make_snapshot() {
    mkdir -p "$SNAP_ROOT"
    SNAP="$(mktemp -d -p "$SNAP_ROOT" "snap-XXXXXX")"
    git -C "$REPO" worktree add --quiet --detach "$SNAP" HEAD
    if [[ -f "$REPO/$FIREBASE_LOCAL" ]]; then
        cp "$REPO/$FIREBASE_LOCAL" "$SNAP/$FIREBASE_LOCAL"
    fi
    ln -s "$(readlink -f "$REPO/.venv")" "$SNAP/.venv"
    echo "Deploying $(git -C "$SNAP" log --oneline -1 HEAD)"
}

# In a board session one call waits 40 s for a build slot, then ends with 75; the
# same command from the same folder keeps its place. A rerun of this script makes
# a new snapshot, so it went to the back of the queue each time (2026-12-24).
build_web() {
    local rc
    while :; do
        rc=0
        (cd "$SNAP/app" && fvm flutter build web --release --no-pub -O1 --no-wasm-dry-run --no-source-maps --no-tree-shake-icons --base-href /app/) || rc=$?
        ((rc == QUEUED)) || return "$rc"
    done
}

warn_unshipped
make_snapshot
# Same JS as a plain `build web --release --base-href /app/`, minus work that
# only costs time: pub get runs once as its own step (--no-pub), and the wasm
# dry run (compiles wasm to a scratch dir, prints warnings, writes no output)
# is off. Under machine load the plain build overran 60 s.
"$SNAP/scripts/check_web_build_config.sh" --source-only "$SNAP/app"
(cd "$SNAP/app" && fvm flutter pub get)
build_web
# Not exec: the trap removes the snapshot once the release is copied and live.
"$SNAP/scripts/tutor_deploy.sh" "$@"
