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
# The server in Dart; its tests compare it with the Python one.
for package in tutor_core code_runner claude_agent tutor_server; do
    check "$package" bash -c 'cd "packages/$1" && dart pub get --enforce-lockfile >/dev/null &&
        dart analyze --fatal-infos && dart test -r failures-only' _ "$package"
done
# The lock window; the server above starts it.
check tutor_gate bash -c 'cd packages/tutor_gate && flutter pub get --enforce-lockfile >/dev/null &&
    dart analyze --fatal-infos && flutter test --no-pub -r failures-only'
check firebase-config bash -c 'cd app && fvm dart run tool/write_firebase_config.dart --placeholder'
# The whole app suite, then the 100 % coverage gate.
check app app/tool/test_all.sh

if ((${#red[@]})); then
    echo "nightly: red: ${red[*]}" >&2
    exit 1
fi
echo "nightly: all green"
