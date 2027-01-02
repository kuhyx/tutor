#!/bin/bash

# ============================================================================
# gate_steps.sh -- the CLAUDE.md `test` gate as one command per line.
#
# The todoImplementer no-limit runner reads the CLAUDE.md `gate-steps` bullet
# and runs each line as its own step under a 60 s cut, at 20 % CPU (about 3
# cores). Its fresh worktree has no .venv (uv.lock is not in git: the venv
# comes from setup_dev.sh), so `.venv/bin/python -m pytest -q` exited 127
# there (tutor:nolimit-gate, 2026-12-14), and the whole suite would not fit
# one 60 s step anyway. So: the venv first, then the suite in slices of at
# most SLICE_FILES test files on JOBS workers, then the `toolchain` test
# (real Lean + Mathlib, ~35 s) on its own, then the lock window.
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO_DIR
# pyproject's [tool.pytest.ini_options] testpaths
readonly TEST_DIRS=(tests tutor/tests packages/code_runner/code_runner/tests)
readonly SLICE_FILES=16
readonly JOBS=3
readonly PYTEST=".venv/bin/python -m pytest -q -p no:cacheprovider"

main() {
    local -a files
    mapfile -t files < <(cd "$REPO_DIR" && find "${TEST_DIRS[@]}" -name 'test_*.py' | sort)
    ((${#files[@]} > 0)) || {
        echo "gate_steps: no test files under ${TEST_DIRS[*]}" >&2
        exit 2
    }
    echo "scripts/setup_dev.sh"
    local k
    for ((k = 0; k < ${#files[@]}; k += SLICE_FILES)); do
        echo "${PYTEST} -n ${JOBS} -m 'not toolchain' ${files[*]:k:SLICE_FILES}"
    done
    echo "${PYTEST} -m toolchain"
    echo "cd packages/tutor_gate && flutter test --reporter=compact"
}

main "$@"
