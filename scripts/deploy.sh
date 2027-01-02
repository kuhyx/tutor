#!/bin/bash
# ============================================================================
# One-command deploy: build the desktop web app
# and the server with its lock window, then put them live with
# tutor_deploy.sh (fresh release, smoke test, wait for idle, restart
# tutor.service). Idempotent; exits non-zero unless the smoke test passes.
# This is the PC half. The phone gets every finished change too (CLAUDE.md):
# ~/.claude/scripts/phone_deploy.sh ~/src/tutor/app --release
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

build_web() {
    "$SNAP/scripts/build_web.sh" "$SNAP/app"
}

warn_unshipped
make_snapshot
"$SNAP/scripts/check_web_build_config.sh" --source-only "$SNAP/app"
(cd "$SNAP/app" && fvm flutter pub get)
build_web
"$SNAP/scripts/build_server.sh" "$SNAP"
"$SNAP/scripts/build_gate.sh" "$SNAP"
# Not exec: the trap removes the snapshot once the release is copied and live.
"$SNAP/scripts/tutor_deploy.sh" "$@"
