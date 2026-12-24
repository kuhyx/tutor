#!/bin/bash
# The nightly checks on kuhy's PC (todoImplementer nightly.py). Every check runs,
# also after a red one; the red ones are named at the end.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

red=()
check() { # check <name> <command...>; exit 75 means the build queue is busy
    local name=$1 rc
    shift
    echo "== $name"
    while :; do
        rc=0
        "$@" || rc=$?
        ((rc == 75)) || break
    done
    ((rc == 0)) || red+=("$name")
}

check venv scripts/setup_dev.sh
check pre-commit bash -c '.venv/bin/python -m pip install --quiet pre-commit &&
    SKIP=dependency-freshness,flutter-analyze,pytest .venv/bin/pre-commit run --all-files'
check pytest env TUTOR_TESTS_NEED_SANDBOX=1 \
    xvfb-run -a .venv/bin/python -m pytest -p no:cacheprovider -q -n 4
check firebase-config bash -c 'cd app && fvm dart run tool/write_firebase_config.dart --placeholder'
# One call runs every chunk and then the 100 % coverage gate.
check app env TEST_CHUNK_BUDGET_S=2400 app/tool/test_chunks.sh

if ((${#red[@]})); then
    echo "nightly: red: ${red[*]}" >&2
    exit 1
fi
echo "nightly: all green"
