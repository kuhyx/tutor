#!/bin/bash
# ============================================================================
# Which tutor the units of this PC run: the Dart one, or the Python one, the
# way back. Both use the same files. Usage: scripts/pc_side.sh dart|python|status
# The switch restarts tutor.service; the page and the phone wait for that.
# ============================================================================
set -euo pipefail

readonly LIVE="$HOME/.local/lib/tutor-live/current"
readonly SIDE="${TUTOR_SIDE_FILE:-$HOME/.config/tutor/python_side}"

side() { if [[ -e "$SIDE" ]]; then echo python; else echo dart; fi; }

was="$(side)"
case "${1:-}" in
    python)
        mkdir -p "$(dirname "$SIDE")"
        : >"$SIDE"
        ;;
    dart)
        "$LIVE/server/bin/tutor" --help >/dev/null || {
            echo "pc_side: no Dart program in $LIVE: run scripts/deploy.sh" >&2
            exit 1
        }
        rm -f "$SIDE"
        ;;
    status) ;;
    *)
        echo "usage: scripts/pc_side.sh dart|python|status" >&2
        exit 2
        ;;
esac
if [[ "$(side)" != "$was" ]]; then systemctl --user try-restart tutor.service; fi
side
