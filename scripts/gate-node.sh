#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Quality gate of the Thor Assistant UI, the node language of tk gate: a clean
# install from the lockfile, then the linter, the formatter check and the
# dependency audit. The Makefile targets gate-<category>-node call it.
#
# Usage: scripts/gate-node.sh [all|lint|format|audit]   (default: all)
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ui=$root/overlay/thor-assistant/ui
stage=${1:-all}
case $stage in
    all | lint | format | audit) ;;
    *)
        echo "usage: scripts/gate-node.sh [all|lint|format|audit]" >&2
        exit 2
        ;;
esac
command -v node >/dev/null 2>&1 || { echo "node is missing from the host" >&2; exit 1; }
command -v npm >/dev/null 2>&1 || { echo "npm is missing from the host" >&2; exit 1; }
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR

cd "$ui"
# npm 12 refuses a remote tarball unless the install allows it; older majors
# reject the flag, so add it only when the major needs it.
npm_flags=(--no-audit --no-fund)
(( $(npm --version | cut -d. -f1) >= 12 )) && npm_flags+=(--allow-remote=all)
npm ci "${npm_flags[@]}"

case $stage in
    lint) npm run lint ;;
    format) npm run format:check ;;
    audit) npm audit --audit-level=high ;;
    all)
        npm run lint
        npm run format:check
        npm audit --audit-level=high
        ;;
esac
