#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Python quality gate of the build helpers (scripts/*.py), run from the repository root:
# formatting and lint (ruff), types (mypy), tests with 100% line and branch coverage of
# scripts/, and a Bandit scan at medium severity. Every stage runs; the exit status is
# non-zero when any of them fails.
#
# The tools come from $PYTHON_GATE_VENV, then .venv/ or venv/ in the repository, then
# PATH. "make install-toolchain" provisions the set the tk gate runs.
set -uo pipefail

root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
cd "$root" || exit 1

venv=${PYTHON_GATE_VENV:-}
if [ -z "$venv" ]; then
    for candidate in "$root/.venv" "$root/venv"; do
        if [ -x "$candidate/bin/python" ]; then
            venv=$candidate
            break
        fi
    done
fi

failed=0
stage() { # <name> <tool> [arguments...]
    local name=$1 tool=$2 exe
    shift 2
    exe=$tool
    if [ -n "$venv" ] && [ -x "$venv/bin/$tool" ]; then
        exe=$venv/bin/$tool
    elif ! command -v "$tool" >/dev/null 2>&1; then
        printf 'FAIL %-10s %s is not installed: run "make install-toolchain" or set PYTHON_GATE_VENV\n' \
            "$name" "$tool" >&2
        failed=1
        return
    fi
    if "$exe" "$@"; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s\n' "$name"
        failed=1
    fi
}

stage format ruff format --check scripts tests
stage lint ruff check scripts tests
stage types mypy --exclude '(^|/)(\.tk|\.venv|venv)/' .
stage security bandit -q -r scripts --severity-level medium
stage tests pytest -q --cov --cov-branch --cov-fail-under=100

exit "$failed"
