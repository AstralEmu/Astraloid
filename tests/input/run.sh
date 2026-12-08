#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Host tests for the thor-input mapping engine, plus an aarch64 cross-build when
# clang is present. Everything temporary stays in TMPDIR.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
work=$(mktemp -d "$TMPDIR/thor-input-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

cc=${CC:-cc}
echo "[host] compiling pure logic"
"$cc" -std=c99 -O2 -Wall -Wextra -Werror -I"$root/overlay/input" \
    "$root/tests/input/test_main.c" \
    "$root/overlay/input/mapping.c" \
    "$root/overlay/input/discovery.c" \
    -o "$work/test_mapping"
"$work/test_mapping"

echo "[source] /dev/rstouch is gone"
if grep -q '/dev/rstouch' "$root/overlay/input/thor-input.c" \
        "$root/overlay/input/mapping.c" "$root/overlay/input/discovery.c"; then
    echo "FAIL: /dev/rstouch is still referenced" >&2
    exit 1
fi

if command -v clang >/dev/null 2>&1; then
    echo "[cross] aarch64 freestanding build"
    clang --target=aarch64-linux-gnu -ffreestanding -nostdlib -static -O2 \
        -fno-stack-protector -fuse-ld=lld -Wall -Wextra -Werror \
        -o "$work/thor-input" \
        "$root/overlay/input/thor-input.c" \
        "$root/overlay/input/mapping.c" \
        "$root/overlay/input/discovery.c"
    file "$work/thor-input" | grep -q 'aarch64' \
        || { echo "FAIL: cross build is not aarch64" >&2; exit 1; }
    # The linker merges overlapping string literals: test a fragment that
    # survives (same check as the module's build script).
    grep -aq 'Thor Virtual Gam' "$work/thor-input" \
        || { echo "FAIL: virtual gamepad name missing" >&2; exit 1; }
    if grep -aq '/dev/rstouch' "$work/thor-input"; then
        echo "FAIL: cross binary still contains /dev/rstouch" >&2
        exit 1
    fi
    echo "[cross] aarch64 OK: $(file -b "$work/thor-input")"
else
    echo "[cross] skipped: clang not found"
fi

echo "input tests passed"
