#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Recents on the top panel only, listing both panels, with a move action (tk-07c392).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
patch=$root/overlay/branding/launcher/recents-both-panels.patch
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
die() { echo "recents: $*" >&2; exit 1; }
has() { grep -Fq -- "$1" "$patch" || die "$2"; }

[ -f "$patch" ] || die 'the recents launcher patch is missing'
[ "$(tail -c 1 "$patch" | wc -l)" = 1 ] || die 'the patch has no final newline'

# The pure panel rules are a new file of the patch: extract it and run it on the host.
routing=quickstep/src/com/android/quickstep/util/PanelRouting.java
command -v javac >/dev/null || die 'a JDK (javac) is required'
git -C "$tmp" init -q
git -C "$tmp" apply --include="$routing" "$patch"
javac -Xlint:all -Werror -d "$tmp/classes" "$tmp/$routing" "$root/tests/branding/PanelRoutingTest.java"
java -cp "$tmp/classes" PanelRoutingTest

has 'RecentsFilterState.getPanelFilter(' 'the top list does not include the other panel'
has 'BuiltInPanels.isListedOn(' 'a moved card would leave the list'
has 'TaskShortcutFactory.MOVE_TO_SCREEN,' 'the move action is not registered'
has 'recentsDisplayId(type, displayId)' 'recents could open on the lower panel'
for values in values values-fr; do
    for id in move_to_top_screen move_to_bottom_screen; do
        awk -v file="+++ b/quickstep/res/$values/strings.xml" -v id="name=\"$id\"" \
            '/^\+\+\+ / { here = ($0 == file) } here && /^\+/ && index($0, id) { found = 1 }
             END { exit !found }' "$patch" || die "missing label $id in $values"
    done
done
if grep -qE '^\+.*([Dd]isplayId(\(\))?) *[=!]= *[0-9]' "$patch"; then
    die 'no display id may be written in the patch'
fi

# The synced tree, when this host has one: the patch must apply to its HEAD revision.
launcher=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree/packages/apps/Launcher3
if [ -e "$launcher/.git" ]; then
    head=$tmp/head
    git init -q "$head"
    while IFS= read -r path; do
        if git -C "$launcher" cat-file -e "HEAD:$path" 2>/dev/null; then
            mkdir -p "$head/$(dirname "$path")"
            git -C "$launcher" show "HEAD:$path" >"$head/$path"
        fi
    done < <(sed -n 's|^+++ b/||p' "$patch")
    git -C "$head" apply --check "$patch" || die 'the patch no longer applies to the synced tree'
fi
echo 'recents: ok'
