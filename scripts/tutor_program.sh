#!/bin/bash
# ============================================================================
# The tutor of this release: `tutor_program.sh --port 8778` serves, any other
# words are one command (`review-due SUBJECT`). tutor.service, tutor-draw and
# run.sh all start this one file, so they always run the same side:
#   - the Dart program, server/bin/tutor (scripts/build_server.sh), or
#   - Python, for the commands that are not in Dart yet, and for all of them
#     while the file SIDE is there (scripts/pc_side.sh python, the way back).
# ============================================================================
set -euo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
readonly REPO
readonly PROGRAM="$REPO/server/bin/tutor"
readonly SIDE="${TUTOR_SIDE_FILE:-$HOME/.config/tutor/python_side}"
# The release has no .venv of its own.
readonly PYTHON="${TUTOR_PYTHON:-$HOME/src/tutor/.venv/bin/python}"

python_side() {
    # In the release: `-m tutor` takes the tutor of the folder that it is in.
    cd "$REPO"
    exec "$PYTHON" -m tutor "$@"
}

case "${1:-}" in
    backfill-local | fit-cards | js-cards | migrate | peer | phone | redraft | \
        publish-all | teach | worker) python_side "$@" ;;
esac
if [[ -e "$SIDE" ]]; then python_side "$@"; fi
if [[ ! -x "$PROGRAM" ]]; then
    echo "tutor: no $PROGRAM (scripts/build_server.sh); running Python" >&2
    python_side "$@"
fi
exec "$PROGRAM" "$@"
