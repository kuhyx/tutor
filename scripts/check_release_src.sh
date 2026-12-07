#!/bin/bash
# ============================================================================
# Refuse to copy a release from a tree with uncommitted work in it. The copy
# takes every file on disk, so a deploy from ~/src/tutor while another change
# sat half-done there (2026-12-07: someone's media/crop edits) would ship it.
# deploy.sh builds from a clean snapshot of HEAD, so it always passes.
#
# Usage: check_release_src.sh <dir>
# Exit 0 = clean (or not a git checkout), 1 = refused (the files on stderr).
# ============================================================================
set -euo pipefail

[[ $# -eq 1 ]] || { echo "usage: $0 <dir>" >&2; exit 2; }
readonly SRC="$1"

git -C "$SRC" rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
dirty="$(git -C "$SRC" status --porcelain --untracked-files=all)"
[[ -z "$dirty" ]] && exit 0
{
    echo "Refusing the release: $SRC has uncommitted work the copy would ship:"
    printf '%s\n' "$dirty" | sed 's/^/  /'
    echo "Deploy with scripts/deploy.sh (it builds a clean snapshot of HEAD),"
    echo "or pass --allow-dirty to tutor_deploy.sh if you mean to ship it."
} >&2
exit 1
