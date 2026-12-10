#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Compile every C and C++ source of the overlay with the host clang, -Werror.
# Sources that need generated headers are compiled by the tests that generate
# them; this stage covers the freestanding and daemon sources.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cc=${CC:-clang}
cxx=${CXX:-clang++}
command -v "$cc" >/dev/null || { echo "gate-native: clang is required" >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/gate-native.XXXXXX")
trap 'rm -rf "$work"' EXIT
fail=0
while IFS= read -r src; do
    dir=$(dirname "$src")
    case $src in
        *.c) "$cc" -std=c11 -D_GNU_SOURCE -Wall -Wextra -Werror -fsyntax-only -I"$dir" "$src" || fail=1 ;;
        *.cpp) "$cxx" -std=c++17 -Wall -Wextra -Werror -fsyntax-only -I"$dir" -I"$root/overlay/input" "$src" || fail=1 ;;
    esac
done < <(git -C "$root" ls-files 'overlay/*.c' 'overlay/*.cpp' 'overlay/*.cc')
[ "$fail" = 0 ] || { echo "gate-native: a source does not compile" >&2; exit 1; }
echo "gate-native: ok"
