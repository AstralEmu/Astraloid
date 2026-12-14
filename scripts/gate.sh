#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Compile checks of the C, C++ and Java sources, the languages tk gate has no
# built-in stage for. Every source is compiled with -Werror: the portable code
# by the host toolchain, the freestanding aarch64 code for the device target,
# and the platform daemon against the binder stubs of tests/input/stubs. The
# ROM build (Soong) stays the compiler of record for the platform headers and
# the AIDL code it generates; tests/input, tests/performance and
# tests/pixel-shift compile and run the logic itself.
#
# Usage: scripts/gate.sh [c|c++|java]   (default: all three)
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cc=${CC:-cc}
cxx=${CXX:-c++}
clang=${CLANG:-clang}
javac=${JAVAC:-${JAVA_HOME:+$JAVA_HOME/bin/}javac}
work=$(mktemp -d "${TMPDIR:-/tmp}/astraloid-gate.XXXXXX")
trap 'rm -rf "$work"' EXIT
fail=0

bad() { echo "FAIL: $*" >&2; fail=1; }

# A source that only builds for the device (inline asm, freestanding) is
# compiled for aarch64 instead of being skipped.
check_c() {
    local src
    while IFS= read -r src; do
        if "$cc" -std=c11 -D_GNU_SOURCE -Wall -Wextra -Werror -fsyntax-only \
                -I"$root/$(dirname "$src")" "$root/$src" 2>"$work/err"; then
            continue
        fi
        if "$clang" --target=aarch64-linux-gnu -ffreestanding -nostdlib \
                -Wall -Wextra -Werror -fsyntax-only "$root/$src" 2>"$work/err"; then
            continue
        fi
        cat "$work/err" >&2
        bad "C source does not compile: $src"
    done < <(git -C "$root" ls-files 'overlay/*.c')
}

check_cxx() {
    local src
    while IFS= read -r src; do
        if ! "$cxx" -std=c++17 -Wall -Wextra -Werror -fsyntax-only \
                -I"$root/tests/input/stubs" -I"$root/overlay/input" \
                -I"$root/$(dirname "$src")" "$root/$src" 2>"$work/err"; then
            cat "$work/err" >&2
            bad "C++ source does not compile: $src"
        fi
    done < <(git -C "$root" ls-files 'overlay/*.cpp')
}

# Only the sources with no platform dependency compile on a host: the logic
# the JVM tests exercise. The platform classes need the framework jars Soong
# builds; tk gate cannot judge them on a hosted runner.
check_java() {
    local files=(
        overlay/thor-assistant/src/com/thor/assistant/ImeOverride.java
        overlay/thor-assistant/src/com/thor/assistant/ControlValues.java
        tests/input/ControlValuesTest.java
        overlay/thor-assistant/src/com/thor/assistant/ButtonMode.java
        tests/assistant/ButtonModeTest.java
        overlay/pixel-shift/src/org/astraloid/server/pixelshift/PixelShiftPath.java
        tests/input/ImeOverrideTest.java
        overlay/thor-assistant/src/com/thor/assistant/DreamRestore.java
        tests/input/DreamRestoreTest.java
        tests/pixel-shift/PathTest.java
        overlay/pixel-shift/src/org/astraloid/server/pixelshift/PixelShiftSchedule.java
        tests/pixel-shift/ScheduleTest.java
    )
    ( cd "$root" && "$javac" -d "$work/java" "${files[@]}" ) \
        || bad "the host-compilable Java sources do not compile"
}

case ${1:-all} in
    c) check_c ;;
    c++) check_cxx ;;
    java) check_java ;;
    all) check_c; check_cxx; check_java ;;
    *) echo "usage: scripts/gate.sh [c|c++|java]" >&2; exit 2 ;;
esac
[ "$fail" = 0 ] || exit 1
echo "gate checks passed"
