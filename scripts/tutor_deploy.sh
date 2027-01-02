#!/bin/bash
# ============================================================================
# Put a verified tutor change live at once, without disturbing the session.
#
# The live server runs from a frozen release copy, never from the working
# tree, so half-finished edits in ~/src/tutor are never served. A deploy:
#   1. copies a new release (refused while the source tree has uncommitted
#      work, which the copy would ship; deploy.sh copies a clean snapshot),
#   2. smoke-tests it on a scratch port against a copy of today's sessions
#      and the guard's C3 row (it must start, resume the session the live
#      release resumes on the same copy, redirect / to /app/ and serve the
#      Flutter web build there),
#   3. waits until no reply is in flight (the newest log ends on no learner),
#   4. points `current` at it and restarts tutor.service (install.sh), whose
#      graceful stop drains the old server; the release resumes the session.
# The apps talk through the RTDB relay, which queues requests while the
# server is down; the next one lands on the new code.
# ============================================================================

set -euo pipefail

SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_NAME
REPO="$(cd "$(dirname "$0")/.." && pwd)"
readonly REPO
readonly LIVE_ROOT="$HOME/.local/lib/tutor-live"  # current/ = tutor.service cwd
readonly DATA="${TUTOR_DATA:-$HOME/.local/share/tutor}"
# The live server; it owns the port, the relay and deck-source env, the log.
readonly UNIT="${TUTOR_UNIT:-tutor.service}"
readonly PORT=8778
readonly WEB_BUILD="fvm flutter pub get && fvm flutter build web --release --no-pub -O1 --no-wasm-dry-run --no-source-maps --no-tree-shake-icons --base-href /app/"
SRC="$REPO"
WAIT_LIMIT=300
ALLOW_DIRTY=0
KEEP_RELEASES=5
TEMP_DIR=""
SMOKE_PID=""

cleanup() {
    if [[ -n "$SMOKE_PID" ]]; then
        kill "$SMOKE_PID" 2>/dev/null || true
    fi
    if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
        rm -rf "$TEMP_DIR"
    fi
}

trap cleanup EXIT

usage() {
    echo "Usage: $SCRIPT_NAME [--src DIR] [--wait SECONDS] [--allow-dirty]"
    echo "  --src DIR   copy the release from DIR instead of this repo"
    echo "  --allow-dirty  copy uncommitted work in DIR too (refused by default)"
    echo "  --wait S    longest wait for an in-flight reply to finish (default 300)"
    exit 0
}

port_pid() {
    ss -ltnpH "sport = :$1" | grep -o 'pid=[0-9]*' | head -n1 | cut -d= -f2
}

session_of() {
    curl -s -m 5 "http://127.0.0.1:$1/api/state" | jq -r '.session_id // empty' || true
}

# Only today's newest session survives a restart (engine.resume_latest).
resumable() { [[ "$1" == "$(date +%Y%m%d)-"* ]] && printf '%s\n' "$1" || true; }

# Start a scratch server from $1 on port $2 in its own systemd unit; log to $3.
launch() {
    "$REPO/scripts/tutor_launch.sh" "$1" "$2" "$3"
}

# A server on the port outside the unit (a pre-unit launch) blocks its start.
stop_stray() {
    local pid main
    pid="$(port_pid "$PORT" || true)"
    main="$(systemctl --user show -p MainPID --value "$UNIT")"
    if [[ -n "$pid" && "$pid" != "$main" ]]; then
        echo "Stopping pid $pid (on :$PORT outside $UNIT)"
        kill -TERM "$pid"
        # uvicorn finishes in-flight requests before it exits.
        while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
    fi
}

# A port nothing listens on, so the smoke test can only ever talk to the release.
free_port() {
    local port
    for port in $(seq $((PORT + 10000)) $((PORT + 10100))); do
        if [[ -z "$(port_pid "$port" || true)" ]]; then
            printf '%s\n' "$port"
            return 0
        fi
    done
    echo "No free scratch port" >&2
    exit 1
}

# Up to a minute or more: on a busy machine a start takes longer than 10 s.
wait_listening() {
    for _ in $(seq 600); do
        if [[ -n "$(port_pid "$1" || true)" ]]; then
            return 0
        fi
        sleep 0.1
    done
    return 1
}

copy_release() {
    # A bundle built without the Firebase config paints one error glyph.
    "$REPO/scripts/check_web_build_config.sh" "$SRC/app"
    ((ALLOW_DIRTY)) || "$REPO/scripts/check_release_src.sh" "$SRC"
    mkdir -p "$1"
    rsync -a --exclude .venv --exclude .git --exclude __pycache__ \
        --exclude node_modules --exclude build "$SRC/" "$1/"
    # The Flutter web build (/app/) is built as its own step, not here: it is
    # slow, and a release must never ship a build older than the app source.
    local web="$SRC/app/build/web"
    if [[ ! -f "$web/main.dart.js" ]]; then
        echo "No web build; first run: (cd app && $WEB_BUILD)" >&2
        exit 1
    fi
    if [[ -n "$(find "$SRC/app/lib" "$SRC/packages/tutor_core/lib" "$SRC/app/web" "$SRC/app/pubspec.lock" \
        -newer "$web/main.dart.js" -print -quit)" ]]; then
        echo "The web build is older than app/; rebuild: (cd app && $WEB_BUILD)" >&2
        exit 1
    fi
    # The Dart server beside it, also a step of its own (build_server.sh).
    local server="$SRC/server/bin/tutor"
    if [[ ! -x "$server" || -n "$(find "$SRC/packages" -path '*/lib/*' \
        -name '*.dart' -newer "$server" -print -quit)" ]]; then
        echo "No new server build; first run: scripts/build_server.sh $SRC" >&2
        exit 1
    fi
    # And the lock window (build_gate.sh): without it the lock would be Python.
    local gate="$SRC/gate/tutor_gate"
    if [[ ! -x "$gate" || -n "$(find "$SRC/packages" \
        \( -path '*/lib/*.dart' -o -path '*/tutor_gate/linux/runner/*' \) \
        -newer "$gate" -print -quit)" ]]; then
        echo "No new lock window; first run: scripts/build_gate.sh $SRC" >&2
        exit 1
    fi
    mkdir -p "$1/app/build"
    rsync -a "$web/" "$1/app/build/web/"
}

# shellcheck source-path=SCRIPTDIR source=_tutor_deploy_smoke.sh
source "$(dirname "${BASH_SOURCE[0]}")/_tutor_deploy_smoke.sh"

newest_log() {
    local files=("$DATA/sessions/$(date +%Y%m%d)"-*.jsonl)
    if [[ -e "${files[-1]}" ]]; then
        printf '%s\n' "${files[-1]}"
    fi
}

# A reply is in flight while the newest log ends on the learner's message.
wait_idle() {
    local log ticks=0
    log="$(newest_log)"
    [[ -z "$log" ]] && return 0
    while [[ "$(tail -n1 "$log" | jq -r '.type // empty' 2>/dev/null)" == "learner" ]]; do
        if ((ticks == 0)); then
            echo "A reply is in flight; waiting for it to finish..."
        fi
        if ((ticks >= WAIT_LIMIT * 5)); then
            echo "Reply still in flight after ${WAIT_LIMIT}s; not restarting." >&2
            exit 1
        fi
        sleep 0.2
        ticks=$((ticks + 1))
    done
}

prune_releases() {
    local releases=() i excess
    mapfile -t releases < <(find "$LIVE_ROOT/releases" -mindepth 1 -maxdepth 1 -type d | sort)
    excess=$((${#releases[@]} - KEEP_RELEASES))
    for ((i = 0; i < excess; i++)); do
        rm -rf "${releases[i]}"
    done
}

# The python of tutor_program.sh: for the commands that are not in Dart yet,
# the gate, and the way back. Not this checkout's.
unit_python() {
    printf '%s\n' "${TUTOR_PYTHON:-$HOME/src/tutor/.venv/bin/python}"
}

# Install the pyproject pins the live venv lacks, so a bumped pin (httpx, a
# kuhyx/utils tag) reaches the live server; fails unless the venv is current.
sync_live_deps() {
    local py left
    local -a need
    py="$(unit_python)"
    [[ -x "$py" ]] || { echo "No python of $UNIT: $py" >&2; return 1; }
    mapfile -t need < <(cd "$SRC" && "$py" -m tutor.live_deps pyproject.toml)
    if ((${#need[@]})); then
        echo "Installing into the live venv: ${need[*]}"
        if "$py" -m pip --version >/dev/null 2>&1; then
            "$py" -m pip install --quiet "${need[@]}" || return 1
        else  # a uv-made venv has no pip
            uv pip install --quiet --python "$py" "${need[@]}" || return 1
        fi
    fi
    left="$(cd "$SRC" && "$py" -m tutor.live_deps pyproject.toml)" || return 1
    [[ -z "$left" ]] || { echo "The live venv still lacks: $left" >&2; return 1; }
    # The relay needs crdt-sync and httpx in it.
    "$py" -c 'from crdt_sync import unlock_e2e; import nacl, argon2, httpx' ||
        { echo "The live venv lacks the relay deps; run scripts/setup_dev.sh" >&2; return 1; }
}

# The unit files belong to the release: a change of what they start must come
# with the release that has it.
sync_units() {
    local name dir="$HOME/.config/systemd/user"
    for name in tutor.service tutor-draw.service tutor-gate.service; do
        [[ -f "$dir/$name" ]] || continue
        cmp -s "$1/systemd/$name" "$dir/$name" ||
            install -m 644 "$1/systemd/$name" "$dir/$name"
    done
    systemctl --user daemon-reload
}

main() {
    local release before after
    systemctl --user cat "$UNIT" >/dev/null 2>&1 ||
        { echo "$UNIT is not installed; run $REPO/install.sh" >&2; exit 1; }
    command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }
    sync_live_deps || exit 1
    release="$LIVE_ROOT/releases/$(date +%Y%m%d-%H%M%S)"
    copy_release "$release"
    echo "Release copied: $release"

    # In memory (about 20 MB): the scratch servers fsync each file they write,
    # and on a busy disk one fsync took 40 s and more (2026-12-30).
    TEMP_DIR="$(mktemp -d -p "$([[ -w /dev/shm ]] && echo /dev/shm || echo "${TMPDIR:-/tmp}")")"
    baseline_session >"$TEMP_DIR/before"
    before="$(<"$TEMP_DIR/before")"
    smoke_test "$release" "$before"

    wait_idle
    stop_stray
    ln -sfn "$release" "$LIVE_ROOT/current"
    sync_units "$release"
    systemctl --user restart "$UNIT"
    wait_listening "$PORT" ||
        { echo "Live server did not start; journalctl --user -u $UNIT" >&2; exit 1; }
    after="$(session_of "$PORT")"
    echo "Live on :$PORT from $release (pid $(port_pid "$PORT"))"
    if [[ -n "$before" && "$before" != "$after" ]]; then
        echo "WARNING: session was '$before', now '$after'" >&2
        exit 1
    fi
    echo "Session '${after:-none}' carried over."
    prune_releases
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --src) SRC="$(cd "$2" && pwd)"; shift 2 ;;
        --wait) WAIT_LIMIT="$2"; shift 2 ;;
        --allow-dirty) ALLOW_DIRTY=1; shift ;;
        -h | --help) usage ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

main "$@"
