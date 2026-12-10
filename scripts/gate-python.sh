#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Python quality gate of the build helpers (scripts/*.py), run from the repository root:
# formatting and lint (ruff), types (mypy), tests with 100% line and branch coverage of
# scripts/ (pytest + pytest-cov), and a Bandit scan at medium severity. Every stage runs;
# the exit status is non-zero when any of them fails.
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
# The toolchain "make install-toolchain" (tk gate --install) provisions lives in the
# tk gate cache, one venv per repository identity; a worktree shares it with its clone.
if [ -z "$venv" ]; then
    cache=${XDG_CACHE_HOME:-$HOME/.cache}/tk
    for candidate in "$cache"/gate-venv "$cache"/gate-venv-*/; do
        candidate=${candidate%/}
        if [ -x "$candidate/bin/python" ] && [ -x "$candidate/bin/ruff" ]; then
            venv=$candidate
            break
        fi
    done
fi

failed=0
missing() { # <name> <tool> <hint>
    printf 'FAIL %-10s %s is missing (%s): run "make install-toolchain" or set PYTHON_GATE_VENV\n' \
        "$1" "$2" "$3" >&2
    failed=1
}

resolve() { # <tool>: print the executable, non-zero when there is none
    if [ -n "$venv" ] && [ -x "$venv/bin/$1" ]; then
        printf '%s\n' "$venv/bin/$1"
    elif command -v "$1" >/dev/null 2>&1; then
        command -v "$1"
    else
        return 1
    fi
}

stage() { # <name> <tool> [arguments...]
    local name=$1 tool=$2 exe
    shift 2
    if ! exe=$(resolve "$tool"); then
        missing "$name" "$tool" "the stage runs $tool"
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

# pytest must carry pytest-cov, or --cov would be an unknown option rather than a coverage run.
if pytest_exe=$(resolve pytest); then
    interpreter=$(dirname "$pytest_exe")/python
    [ -x "$interpreter" ] || interpreter=python3
    if "$interpreter" -c "import pytest_cov" >/dev/null 2>&1; then
        stage tests pytest -q --cov --cov-branch --cov-fail-under=100
    else
        missing tests pytest-cov "the interpreter of $pytest_exe cannot import pytest_cov"
    fi
else
    missing tests pytest "the stage runs pytest with pytest-cov"
fi

exit "$failed"
