#!/bin/bash
# ============================================================================
# phone_backend.sh -- tutor's server on the phone, as claude-phone starts it.
#
# Env: PHONE_BACKEND_TOKEN, PHONE_BACKEND_PORT, PHONE_MODEL_URL. Prints the
# line BACKEND_READY once /api/phone/status answers, then stays in the
# foreground. The venv is named by a hash of the dependency files, so it is
# built only when they change and every later start needs no network.
# Never print the token or the model's address.
# ============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO_DIR
readonly VENVS="${PHONE_BACKEND_VENVS:-${HOME}/.cache/phone-backend/tutor-venvs}"

: "${PHONE_BACKEND_TOKEN:?is not set}" "${PHONE_BACKEND_PORT:?is not set}"
export PYTHONUNBUFFERED=1

hash="$(cd "$REPO_DIR" && cat pyproject.toml packages/code_runner/pyproject.toml |
    sha256sum | cut -c1-16)"
venv="${VENVS}/${hash}"

build() {
    rm -rf "$venv"
    python3 -m venv "$venv" &&
        "${venv}/bin/python" -m pip install --quiet --no-deps \
            -e "${REPO_DIR}/packages/code_runner" &&
        "${venv}/bin/python" -m pip install --quiet -e "$REPO_DIR" &&
        touch "${venv}/.done"
}

if [[ ! -f "${venv}/.done" ]]; then
    mkdir -p "$VENVS"
    echo "installing the dependencies, this takes minutes"
    if build; then
        for old in "$VENVS"/*; do
            [[ "$old" == "$venv" ]] || rm -rf "$old"
        done
    else
        rm -rf "$venv"
        venv=""
        for old in "$VENVS"/*; do
            [[ -f "${old}/.done" ]] && venv="$old"
        done
        if [[ -z "$venv" ]]; then
            echo "the install failed and there is no earlier one"
            exit 1
        fi
        echo "the install failed: starting on the earlier one"
    fi
fi

cd "$REPO_DIR"
"${venv}/bin/python" -m tutor phone --port "$PHONE_BACKEND_PORT" &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
trap 'exit 143' INT TERM HUP

# The token stays in the environment: an argument would show in the process list.
answers() {
    "${venv}/bin/python" -c '
import os, urllib.request
url = "http://127.0.0.1:%s/api/phone/status" % os.environ["PHONE_BACKEND_PORT"]
auth = {"Authorization": "Bearer " + os.environ["PHONE_BACKEND_TOKEN"]}
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
opener.open(urllib.request.Request(url, headers=auth), timeout=5).close()
' 2>/dev/null
}

until answers; do
    if ! kill -0 "$server" 2>/dev/null; then
        echo "the server stopped before it answered"
        exit 1
    fi
    sleep 0.5
done
echo BACKEND_READY
wait "$server"
