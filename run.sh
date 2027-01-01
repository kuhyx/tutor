#!/bin/bash

# ============================================================================
# Open the Tutor (the +1 h gaming / +60 min shutdown earner).
#
# Opens the desktop app (the Flutter web build at /app/ in a Chrome --app
# window of the first browser that starts). If the live server answers, just
# open it. Otherwise start tutor.service (the frozen live release, never
# the working tree), installing the unit or deploying a first release when
# missing. The server is the unit, so closing this terminal never kills a
# session mid-block. Clicked from the i3 bar and the control panel too.
#
# On the PC that does not run the tutor now (kuhy has two; elsewhere() below),
# tutor-peer.service brings the other PC's server to the same port, so the app
# opens here all the same.
# ============================================================================

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPO
# tutor.service's port (fixed in systemd/tutor.service). TUTOR_DESKTOP_PORT
# aims the launcher at a sandbox server instead (scripts/e2e_i3_handover.sh);
# a sandbox is never started from here.
readonly LIVE_PORT=8778
readonly PORT="${TUTOR_DESKTOP_PORT:-$LIVE_PORT}"
readonly UNIT="tutor.service"
readonly PEER="tutor-peer.service"
readonly URL="http://127.0.0.1:$PORT/"
readonly LIVE_ROOT="$HOME/.local/lib/tutor-live"  # current/ = tutor.service cwd
readonly LOG="$HOME/.local/state/tutor/server.log"
# The interpreter tutor.service runs (its ExecStart: the frozen release has no
# .venv of its own); TUTOR_PYTHON replaces it in tests.
readonly PYTHON="${TUTOR_PYTHON:-$HOME/src/tutor/.venv/bin/python}"
# Deep link opened in the app (`--route /focus?start=1`), set by option parsing.
APP_ROUTE=""
# Fixed port (above) and fixed profile: the desktop app's sign-in and its
# offline review queue live in this profile's storage, keyed by origin.
# Changing either silently signs the window out and hides queued reviews.
readonly PROFILE="${TUTOR_DESKTOP_PROFILE:-$HOME/.local/share/tutor-desktop/profile}"
OPEN=1
# A browser that fails within this many seconds did not start. The guard
# wrapper may take 5 s of it (its hosts check waits for another run).
readonly START_S=10

usage() {
    echo "Usage: $(basename "$0") [--no-open] [--route /path[?query]]"
    echo "  --no-open   start the tutor if needed and print its URL only"
    echo "  --route R   open the app on route R (/focus?start=1 starts the timer)"
    exit 0
}

# Opens the app in the first of these browsers that starts; TUTOR_BROWSER wins.
# An installed one may not start: on 2027-01-01 an upgrade took a library from
# chromium, it ended with 127 each time, and the lock held an empty screen.
# Helium is kuhy's everyday browser, and the same Chromium as the profile.
open_window() {
    local b rc began
    for b in "${TUTOR_BROWSER:-}" chromium google-chrome-stable helium-browser; do
        command -v "${b:-none set}" >/dev/null || continue
        rc=0 began=$SECONDS
        # --class: the window groups as "tutor", not as the browser. Own
        # XDG_CONFIG_HOME: Arch's launcher would read chromium-flags.conf,
        # whose claude-in-chrome extension opens a sign-in window beside the
        # app (seen on Xvfb). The guard wrapper's extensions still load.
        # No --force-device-scale-factor: it is process-wide (wrong on the
        # QHD monitor); the app scales itself per display (lib/ui/ui_scale.dart).
        XDG_CONFIG_HOME="$PROFILE.xdg" setsid --wait "$b" --app="$(app_url)" \
            --user-data-dir="$PROFILE" \
            --class=tutor --password-store=basic --no-first-run \
            >/dev/null 2>&1 || rc=$?
        # 0: closed, or the route went to the open window. Late: a crash, and
        # kuhy does not expect a new window then.
        if ((rc == 0 || SECONDS - began >= START_S)); then return 0; fi
        echo "run.sh: $b did not start (exit $rc); trying the next browser"
    done
    setsid -f xdg-open "$(app_url)" >/dev/null 2>&1
}

# The app's address; Flutter web routes live in the fragment (#/focus).
app_url() {
    echo "${URL}app/${APP_ROUTE:+#$APP_ROUTE}"
}

# A /learn, /review or /rework route is handed to the tutor window that is already open
# (web/index.html). i3 keeps that window on its own workspace, and a page
# cannot raise itself from one that is not shown: the route would land out of
# sight (scripts/e2e_i3_handover.sh). So i3 shows that window first; the new
# one then opens beside it and closes. No tutor window, an i3 that does not
# answer in 2 s, or no i3 at all: the launch goes on as before.
show_open_window() {
    [[ "$APP_ROUTE" == /learn/* || "$APP_ROUTE" == /review/* \
        || "$APP_ROUTE" == /rework/* || "$APP_ROUTE" == /edit/* ]] || return 0
    timeout 2 i3-msg '[class="^tutor$"] focus' >/dev/null 2>&1 || true
}

# Whether the other PC runs the tutor: system-maintenance's failover lets
# tutor.service start only on the PC that holds failover/active.
elsewhere() {
    [[ -e "$HOME/.config/systemd/user/$UNIT.d/failover.conf" \
        && ! -e "${XDG_RUNTIME_DIR:-/run/user/$UID}/failover/active" ]]
}

# The lock's /review/<subject>/<module> asks for a review the window shows from
# the log. A failed write leaves review_due.json reading more due than is true,
# so re-publish that subject's rows now, from the live release like the service
# (`python -m tutor review-due`). Detached, so the window never waits; its
# stderr (and a failing exit's message) go to the server log. Live port only,
# and only where the tutor runs: the log here is an old copy when it does not.
heal_review_due() {
    ! elsewhere || return 0
    [[ "$PORT" == "$LIVE_PORT" \
        && "$APP_ROUTE" =~ ^/review/([A-Za-z0-9_.-]+)/[A-Za-z0-9_.-]+$ ]] || return 0
    mkdir -p "$(dirname "$LOG")"
    setsid -f env -C "$LIVE_ROOT/current" "$PYTHON" -m tutor review-due \
        "${BASH_REMATCH[1]}" >>"$LOG" 2>&1
}

open_ui() {
    mkdir -p "$PROFILE" "$PROFILE.xdg" "$(dirname "$LOG")"
    show_open_window
    # In the background: it waits for the browser to end, the caller must not.
    open_window </dev/null >>"$LOG" 2>&1 &
}

is_up() {
    # 5 s: the answer may come from the other PC, over a phone's hotspot.
    curl -sf -m 5 "${URL}api/state" >/dev/null
}

wait_up() {
    local _
    for _ in {1..40}; do
        is_up && return 0
        sleep 0.5
    done
    return 1
}

# The live unit; install.sh installs it (and deploys a first release).
start_server() {
    if elsewhere; then
        # restart: it may wait minutes for its next try, or hold a dead line.
        systemctl --user restart "$PEER"
    elif ! systemctl --user cat "$UNIT" >/dev/null 2>&1; then
        "$REPO/install.sh"
    elif [[ ! -d "$LIVE_ROOT/current" ]]; then
        echo "No live release yet; deploying one."
        "$REPO/scripts/tutor_deploy.sh"
    else
        systemctl --user start "$UNIT"
    fi
}

main() {
    if is_up; then
        echo "Tutor already running."
    elif [[ "$PORT" != "$LIVE_PORT" ]]; then
        echo "No tutor on sandbox port $PORT." >&2
        exit 1
    else
        local from log="$LOG"
        from="$(readlink -f "$LIVE_ROOT/current" || echo 'a new release')"
        if elsewhere; then
            from="the other PC"
            log="journalctl --user -u $PEER"
        fi
        echo "Starting tutor from $from..."
        start_server
        wait_up || { echo "Tutor did not start; see $log" >&2; exit 1; }
    fi
    echo "Tutor: $(app_url)"
    if [[ $OPEN -eq 1 ]]; then
        heal_review_due
        open_ui
    fi
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --no-open) OPEN=0; shift ;;
        --route)
            [[ -n "${2:-}" && "$2" =~ ^/([A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*)?(\?[A-Za-z0-9_.=\&-]*)?$ ]] \
                || { echo "--route needs a path like /focus?start=1" >&2; exit 1; }
            APP_ROUTE="$2"; shift 2 ;;
        -h | --help) usage ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

main
