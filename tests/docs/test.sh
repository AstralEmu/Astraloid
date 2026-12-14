#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# docs/install.md: linked paths and file:line references exist, the README links it.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
doc=$root/docs/install.md
fail() { printf 'docs test: %s\n' "$*" >&2; exit 1; }

[ -f "$doc" ] || fail "docs/install.md is missing"
grep -q 'docs/install.md' "$root/README.md" || fail "README.md does not link docs/install.md"

# Relative markdown links must point to an existing file.
while IFS= read -r target; do
    [ -e "$root/docs/${target%%#*}" ] || fail "broken link in docs/install.md: $target"
done < <(grep -oE '\]\([^)#:]+(#[^)]*)?\)' "$doc" | sed -E 's/^\]\(//; s/\)$//')

# `path:line` or `path:first-last` references: the file exists and has that many lines.
refs=0
bt=$(printf '\140')
while IFS= read -r ref; do
    file=${ref%%:*}
    range=${ref#*:}
    last=${range##*-}
    [ -f "$root/$file" ] || fail "reference to a missing file: $ref"
    lines=$(wc -l < "$root/$file")
    (( last <= lines )) || fail "reference past the end of $file ($lines lines): $ref"
    refs=$((refs + 1))
done < <(grep -oE "${bt}[A-Za-z0-9_./-]+\.(md|sh|yml|xml|mk|bp|py):[0-9]+(-[0-9]+)?${bt}" "$doc" | tr -d "$bt")
(( refs > 0 )) || fail "no file:line reference found: the pattern is broken"

# Every command step of the install flow must be present, and nothing is claimed without a mark.
for want in 'fastboot flash recovery recovery.img' 'adb -d sideload' 'Apply from ADB' \
    'Format data / factory reset' '**Unverified**' 'https://wiki.lineageos.org/devices/odin2thor/install/'; do
    grep -qF -- "$want" "$doc" || fail "docs/install.md lacks: $want"
done
for section in 'Unlock the bootloader' 'Flash the recovery' 'Install the ROM' 'First boot' \
    'Update' 'Backup' 'Known limits'; do
    grep -qE "^## $section" "$doc" || fail "docs/install.md lacks the section: $section"
done
echo "docs tests passed"
