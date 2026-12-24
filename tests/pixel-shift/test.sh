#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Pixel shift (L16) is a lineage-linux extension module since tk-fdb604: the ROM
# installs it through the shared linux-android action with the other baseline
# modules (build.yml, linux_modules; see tests/linux-modules/test.sh). This check
# refuses the hard-coded copy and its inherit line in the overlay.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)

die() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }

[ ! -e "$root/overlay/pixel-shift" ] \
    || die "overlay/pixel-shift hard-codes the pixel-shift module: the ROM takes it from lineage-linux"
# shellcheck disable=SC2016
if grep -F -- 'vendor/extra/pixel-shift/product.mk' "$root/overlay/product.mk"; then
    die "overlay/product.mk must not inherit the pixel-shift copy: the module integration wires it"
fi
wf=$root/.github/workflows/build.yml
has "$wf" 'apps defaults pixel-shift' 'build.yml (the baseline module list names pixel-shift)'
grep -Fq -- 'uses: AstralEmu/lineage-linux/.github/actions/linux-android' "$wf" \
    || die 'the baseline modules are not installed through the shared linux-android action'
if grep -F 'AstralEmu/lineage-linux/.github/actions/linux-android@flow' "$wf"; then
    die 'the action is pinned to a full lineage-linux sha, never to a moving ref'
fi

echo "pixel shift tests passed"

