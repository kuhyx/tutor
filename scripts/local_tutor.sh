#!/bin/bash
# ============================================================================
# The real tutor on one local subject, with no Firebase account: the app, the
# server and a database emulator, all on 127.0.0.1. Claude gets the cards, the chat
# and the source files that it reads.
#
# Usage: scripts/local_tutor.sh KIT SOURCE [--no-open]
#   KIT     the subject's folder (scripts/local_tutor.py says what it holds)
#   SOURCE  the folder that Claude may read (Read, Grep and Glob, nothing else)
# Progress stays in KIT/data and the web build in KIT/web (delete it to rebuild).
# Ports: TUTOR_LOCAL_PORT (8790) and TUTOR_LOCAL_DB_PORT (8789). Ctrl+C stops it.
# ============================================================================
set -euo pipefail

if [[ $# -lt 2 ]]; then sed -n '3,11p' "$0"; exit 2; fi
kit="$(cd "$1" && pwd)" source_dir="$(cd "$2" && pwd)" no_open="${3:-}"
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly kit source_dir no_open repo
readonly port="${TUTOR_LOCAL_PORT:-8790}" db_port="${TUTOR_LOCAL_DB_PORT:-8789}"
readonly data="${TUTOR_LOCAL_DATA:-$kit/data}" web="${TUTOR_LOCAL_WEB:-$kit/web}"
readonly py="${TUTOR_LOCAL_PYTHON:-$repo/.venv/bin/python}"
readonly db="http://127.0.0.1:$db_port"
readonly url="http://127.0.0.1:$port/app/?db=$db&keep=1"
readonly closed="http://127.0.0.1:9" # nobody listens there: services this mode lacks

show() { [[ "$no_open" == --no-open ]] || xdg-open "$url" >/dev/null 2>&1 || true; }

build_app() { # in a copy: the checkout keeps its own Firebase config
    local copy="$HOME/.cache/tutor-local/src" flutter
    flutter="${FLUTTER:-$HOME/fvm/versions/$(sed -n 's/.*"flutter": *"\(.*\)".*/\1/p' "$repo/app/.fvmrc")/bin/flutter}"
    mkdir -p "$copy"
    rsync -a --delete --exclude build --exclude .dart_tool --exclude .git --exclude .venv "$repo/" "$copy/"
    (
        cd "$copy/app"
        "$flutter" pub get
        "$(dirname "$flutter")/dart" run tool/write_firebase_config.dart --placeholder
        "$flutter" build web --release --no-pub -O1 --no-wasm-dry-run --no-source-maps \
            --no-tree-shake-icons --no-web-resources-cdn -t tool/e2e/main.dart \
            -o build/web_e2e --base-href /app/
    )
    cp -r "$copy/app/build/web_e2e" "$web"
}

if curl -sf -m 3 -o /dev/null "http://127.0.0.1:$port/api/state"; then
    echo "already running: $url  (stop it: fuser -k $port/tcp)"
    show
    exit 0
fi
[[ -f "$web/index.html" ]] || build_app
jar="$(find "$HOME/.cache/firebase/emulators" -name 'firebase-database-emulator-v*.jar' 2>/dev/null | sort -V | tail -1)"
[[ -n "$jar" ]] || { echo "no database emulator: run firebase setup:emulators:database" >&2; exit 1; }

export TUTOR_DATA="$data" TUTOR_DECK_DIR="$kit/deck" TUTOR_WEBAPP_DIR="$web" \
    TUTOR_KEY="$data/local.key" TUTOR_IMAGE_CACHE="$data/cache/images" \
    TUTOR_SOURCE_CACHE="$data/cache/sources" TUTOR_WIKI_CACHE="$data/cache/wiki" \
    TUTOR_ANKI_COLLECTION="$data/none.anki2" XDG_STATE_HOME="$data/state" \
    TUTOR_THEORY_PHASE="$data/theory_phase.json" TUTOR_GUARD_DATA="$data/guard" \
    FOCUS_PROJECT_DATA="$data/focus" TUTOR_LOCAL_MODEL_URL="$closed" \
    TUTOR_GUARD_THEORY_URL="$closed/api/theory" PYTHONPATH="$repo"

java -jar "$jar" --host 127.0.0.1 --port "$db_port" >/dev/null 2>&1 &
db_pid=$! server_pid=""
trap 'kill $db_pid $server_pid 2>/dev/null || true' EXIT
trap 'exit 130' INT TERM
until curl -sf -o /dev/null "$db/.json"; do
    kill -0 "$db_pid" 2>/dev/null || { echo "the database did not start (port $db_port)" >&2; exit 1; }
    sleep 0.3
done
"$py" "$repo/scripts/local_tutor.py" --db "$db" --port "$port" --kit "$kit" --source "$source_dir" &
server_pid=$!
until curl -sf -o /dev/null "http://127.0.0.1:$port/api/state"; do
    kill -0 "$server_pid" 2>/dev/null || exit 1
    sleep 0.3
done
echo "tutor: $url  (Ctrl+C stops it)"
show
wait "$server_pid"
