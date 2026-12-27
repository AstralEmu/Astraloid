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
# The moved app keeps running: the task is reparented to the other panel, never restarted.
has 'options.setLaunchDisplayId(displayId)' 'the move would not target the other panel'
has 'startActivityFromRecents(' 'the move would restart the app instead of moving its task'
# A card of the other panel, listed in the top recents, opens on its own panel.
has 'launchDisplayId = this@TaskView.displayId' 'a card would open on the panel that lists it'
# A label appended at the end of the file lands after the closing root: aapt2 then
# drops it and the panel keeps the English wording. A line is inside the root only
# when the hunk shows context after it, so an append with no trailing context is out.
for id in move_to_top_screen move_to_bottom_screen; do
    awk -v file="+++ b/quickstep/res/values/strings.xml" -v id="name=\"$id\"" \
        '/^\+\+\+ / { here = ($0 == file); next }
         here && /^\+/ && index($0, id) && !added { added = NR }
         here && /^ / && added && !after { after = NR }
         END { exit !(added && after) }' "$patch" \
        || die "$id in values is appended after the closing root"
done
# Translations never travel inside the patch: the English source stays there and a
# static overlay carries every locale (tk-fe6926), because a values-<locale> hunk of
# a patched app would have to be rewritten for each of them.
if grep -q '/res/values-' <<<"$(sed -n 's|^+++ b/||p' "$patch")"; then
    die 'the patch carries translated resources: translations belong to a static overlay'
fi
rro=$root/overlay/branding/launcher-strings
[ -f "$rro/res/values/strings.xml" ] || die 'the launcher strings overlay is missing'
for id in move_to_top_screen move_to_bottom_screen launch_on_top_screen launch_on_bottom_screen; do
    grep -Fq "name=\"$id\"" "$rro/res/values/strings.xml" \
        || die "the launcher strings overlay does not translate $id"
done
grep -Fq 'android:targetPackage="com.android.launcher3"' "$rro/AndroidManifest.xml" \
    || die 'the launcher strings overlay does not target the launcher'
grep -Fq 'AstraloidLauncherStringsOverlay' "$root/overlay/branding/product.mk" \
    || die 'the launcher strings overlay is not installed'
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
    git -C "$head" apply "$patch" || die 'the patch no longer applies to the synced tree'
    # The applied strings must parse: a well-formedness error would ship English in French.
    command -v python3 >/dev/null || die 'python3 is required to read the patched strings'
    python3 - "$head" <<'PY'
import sys
import xml.etree.ElementTree as ET

head = sys.argv[1]
path = f"{head}/quickstep/res/values/strings.xml"
names = [entry.get("name") for entry in ET.parse(path).getroot()]
for name in ("move_to_top_screen", "move_to_bottom_screen"):
    if names.count(name) != 1:
        raise SystemExit(f"recents: values/strings.xml: {name} is not a resource")
PY
fi
# A card of the other panel is black without a fresh snapshot (tk-f6a3bf): the app open there is
# visible, the system holds no stored snapshot of it and the live tile covers the default
# display only. Both thumbnail loaders of TaskThumbnailCache must fall back to a taken snapshot.
snap=$root/overlay/branding/launcher/recents-other-panel-snapshot.patch
shas() { grep -Fq -- "$1" "$snap" || die "$2"; }
[ -f "$snap" ] || die 'the other panel snapshot patch is missing'
[ "$(tail -c 1 "$snap" | wc -l)" = 1 ] || die 'the snapshot patch has no final newline'
shas 'activityManagerWrapper.takeTaskThumbnail(key.id, lowResolution)' \
    'a task of the other panel keeps no snapshot'
shas 'key.displayId == Display.DEFAULT_DISPLAY' 'the default display would be snapshotted too'
shas 'if (taken.thumbnail != null) return taken' 'the stored snapshot would win over a fresh one'
# The recents list asks first without making a request (shouldMakeRequestIfNeeded = false): that
# read must not reuse a held or cached copy of the other panel either. The copy preloaded 90 ms
# after the app starts is its starting window, and that read returned it with no system call
# (tk-f6a3bf, console 156ea02: binder trace of the first opening).
shas 'val useHeld = isReusable(task.key)' 'the held copy of the other panel is reused'
if grep -qE '^\+.*useHeld = .*shouldMakeRequestIfNeeded' "$snap"; then
    die 'a read that makes no request would still serve the stale copy of the other panel'
fi
if grep -qE '^\+.*([Dd]isplayId(\(\))?) *[=!]= *[0-9]' "$snap"; then
    die 'no display id may be written in the snapshot patch'
fi
if [ -e "$launcher/.git" ]; then
    cache=quickstep/src/com/android/quickstep/TaskThumbnailCache.kt
    snapdir=$tmp/snap
    git init -q "$snapdir"
    mkdir -p "$snapdir/$(dirname "$cache")"
    git -C "$launcher" show "HEAD:$cache" >"$snapdir/$cache"
    git -C "$snapdir" apply "$snap" || die 'the snapshot patch no longer applies to the synced tree'
    # A copy held or cached for the other panel is stale: every reuse is guarded, and every
    # request goes through the loader that takes a fresh snapshot.
    guards=$(grep -cE 'isReusable\((task\.)?key\) &&|useHeld &&' "$snapdir/$cache")
    hits=$(grep -cE '[Tt]humbnail(Data)?\?\.thumbnail != null &&' "$snapdir/$cache")
    [ "$guards" -ge "$hits" ] || die "$hits cache hits for $guards panel guards"
    [ "$(grep -cE 'val thumbnailData = loadThumbnail\(' "$snapdir/$cache")" = 3 ] \
        || die 'the three thumbnail requests must use the fallback'
fi
echo 'recents: ok'
