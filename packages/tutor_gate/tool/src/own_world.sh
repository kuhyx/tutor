#!/bin/bash
# own_world.sh REAL PROGRAM...: runs PROGRAM where the home REAL is read only.
# It becomes the program, so a signal to this process reaches it.
set -euo pipefail
real="$1"
shift
mount --rbind "$real" "$real"
mount -o remount,ro,bind "$real"
exec "$@"
