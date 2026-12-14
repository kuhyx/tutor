#!/bin/bash
# Print the steps that let the pytest commit hook pass on the staged tree, one
# command per line, each under 60 s. The no-limit runner (todoImplementer,
# CLAUDE.md `commit-prep`) stages its autofix or bump change, runs this, then
# each line as its own step, then commits. Its bump touches pyproject.toml,
# which the hook refuses without a pass stamp, and its worktree may have no
# .venv yet (ticket e3dab91f). Stdout holds commands only.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -x .venv/bin/python ]] || echo "scripts/setup_dev.sh"
python3 scripts/pytest_stamp.py steps 2>/dev/null
