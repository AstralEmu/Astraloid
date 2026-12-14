#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract test for the Paris time zone label (tk-f29018): the framework patch adds the
# SettingsLib zone entry with an explicit display_label and the patched ZoneGetter reads
# that attribute by name, while a zone without it keeps the long/exemplar name heuristic.
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
patch=$root/overlay/branding/framework/timezone-paris.patch
xml=packages/SettingsLib/res/xml/timezones.xml
zonegetter=packages/SettingsLib/src/com/android/settingslib/datetime/ZoneGetter.java

TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
tmp=$(mktemp -d "$TMPDIR/timezone.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

[ -f "$patch" ] || die "the Paris time zone patch is missing: $patch"

# The file is a git diff of the synced tree, not the filtered summary a viewer prints.
[ "$(head -n 1 "$patch")" = "diff --git a/$xml b/$xml" ] \
    || die 'the time zone patch does not start at diff --git'
[ "$(tail -c 1 "$patch" | wc -l)" = 1 ] || die 'the time zone patch has no final newline'

# Exactly the two files, and no locale-specific resource: the label is a proper noun.
paths=$(sed -n 's|^diff --git a/\(.*\) b/.*|\1|p' "$patch")
expected=$(printf '%s\n%s' "$xml" "$zonegetter")
[ "$paths" = "$expected" ] || die "the time zone patch touches unexpected files: $paths"

# One zone entry is added, with its label, and no existing entry is changed.
added=$(awk '/^\+.*<timezone / { n++ } END { print n + 0 }' "$patch")
[ "$added" = 1 ] || die "the patch adds $added zone entries; exactly one (Paris) is expected"
grep -qxF '+    <timezone id="Europe/Paris" display_label="Paris"></timezone>' "$patch" \
    || die 'the added entry is not Europe/Paris with display_label="Paris"'
removed=$(awk '/^-.*<timezone / { n++ } END { print n + 0 }' "$patch")
[ "$removed" = 0 ] || die 'the patch changes an existing zone entry'

# The Java half reads both attributes by name, has no zone literal, and keeps the old path.
java=$(sed -n '/^diff --git .*ZoneGetter\.java/,$p' "$patch")
added_java=$(awk '/^\+\+\+/ { next } /^\+/' <<< "$java")
grep -qF 'getAttributeValue(null, KEY_ID)' <<< "$added_java" \
    || die 'the zone id is not read by name'
grep -qF 'getAttributeValue(null, KEY_DISPLAY_LABEL)' <<< "$added_java" \
    || die 'the display label is not read by name'
if grep -qF 'getAttributeValue(0)' <<< "$added_java"; then die 'an attribute is still read by position'; fi
if grep -qF 'Europe/' <<< "$java"; then die 'the Java half names a zone: the label must stay data'; fi
grep -qF 'data.displayLabels.get(olsonId)' <<< "$added_java" \
    || die 'the label is not looked up by zone id'
grep -qF 'if (displayLabel != null)' <<< "$added_java" || die 'the label is not optional'
# The old branches are outside the hunks, so they are checked on the applied file below;
# here the patch must at least not remove a line of the heuristic.
removed_names=$(awk '/^-/ && !/^---/ && (/preferLongName/ || /getExemplarLocationName/ || /getZoneLongName/) { n++ } END { print n + 0 }' <<< "$java")
[ "$removed_names" = 0 ] || die 'the patch removes a line of the zone name heuristic'

# The synced tree, when this host has one: the patch applies to the HEAD revision of both
# files, patch_framework applies it twice the same way, and restore_framework puts the
# upstream files back byte for byte.
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree/frameworks/base
if [ -e "$tree/.git" ]; then
    pristine=$tmp/pristine
    mkdir -p "$pristine"
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        mkdir -p "$pristine/$(dirname "$path")"
        git -C "$tree" show "HEAD:$path" > "$pristine/$path" \
            || die "cannot read $path from the synced tree"
    done < <(patch_targets "$patch")
    checkdir=$tmp/checkdir
    cp -a "$pristine/." "$checkdir"
    git -C "$checkdir" apply --check "$patch" \
        || die 'the patch no longer applies to the synced tree HEAD'
    git -C "$checkdir" apply "$patch" || die 'the patch failed to apply to the synced tree HEAD'

    grep -qxF '    <timezone id="Europe/Paris" display_label="Paris"></timezone>' "$checkdir/$xml" \
        || die 'the applied timezones.xml has no labelled Paris entry'
    grep -qxF '    <timezone id="Europe/Brussels"></timezone>' "$checkdir/$xml" \
        || die 'the applied timezones.xml changed the Brussels entry'
    patched=$checkdir/$zonegetter
    grep -qF 'final String displayLabel = data.displayLabels.get(olsonId);' "$patched" \
        || die 'the applied ZoneGetter does not look up the label'
    grep -qF 'if (preferLongName) {' "$patched" \
        || die 'the applied ZoneGetter lost the long name path of local zones'
    grep -qF 'timeZoneNames.getExemplarLocationName(' "$patched" \
        || die 'the applied ZoneGetter lost the exemplar location path'

    # The tree's own aapt2 compiles and links the patched XML with the extra attribute
    # intact, which is what the runtime parser reads. The list on a console stays
    # unverified: ZoneGetter needs the platform runtime.
    root_tree=$(cd "$tree/../.." && pwd)
    aapt2=$root_tree/out/host/linux-x86/bin/aapt2
    sdk=$root_tree/prebuilts/sdk/current/public/android.jar
    if [ -x "$aapt2" ] && [ -f "$sdk" ]; then
        mkdir -p "$tmp/aapt/res/xml"
        cp "$checkdir/$xml" "$tmp/aapt/res/xml/timezones.xml"
        printf '<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="org.astraloid.tztest"/>\n' \
            > "$tmp/aapt/AndroidManifest.xml"
        "$aapt2" compile -o "$tmp/aapt/res.zip" "$tmp/aapt/res/xml/timezones.xml" \
            || die 'aapt2 refused the labelled timezones.xml'
        "$aapt2" link -o "$tmp/aapt/app.apk" --manifest "$tmp/aapt/AndroidManifest.xml" \
            -I "$sdk" "$tmp/aapt/res.zip" || die 'aapt2 could not link the labelled timezones.xml'
        dump=$("$aapt2" dump xmltree "$tmp/aapt/app.apk" --file res/xml/timezones.xml) \
            || die 'cannot dump the compiled timezones.xml'
        grep -qF 'display_label="Paris"' <<< "$dump" \
            || die 'the compiled timezones.xml lost the display_label attribute'
    fi

    repo=$tmp/repo
    base=$tmp/tree/frameworks/base
    mkdir -p "$repo/overlay/branding/framework" "$base/$(dirname "$xml")" "$base/$(dirname "$zonegetter")"
    cp "$patch" "$repo/overlay/branding/framework/"
    cp "$pristine/$xml" "$base/$xml"
    cp "$pristine/$zonegetter" "$base/$zonegetter"
    git -C "$base" init -q
    git -C "$base" add .
    git -C "$base" -c user.name=t -c user.email=t@localhost commit -qm upstream
    patch_framework "$repo" "$tmp/tree"
    patch_framework "$repo" "$tmp/tree"
    grep -qxF '    <timezone id="Europe/Paris" display_label="Paris"></timezone>' "$base/$xml" \
        || die 'patch_framework did not apply the Paris label twice the same way'
    restore_framework "$repo" "$tmp/tree"
    [ -z "$(git -C "$base" status --porcelain)" ] || die 'restore_framework left changes behind'
    cmp "$pristine/$xml" "$base/$xml" || die 'restore_framework did not put timezones.xml back'
    cmp "$pristine/$zonegetter" "$base/$zonegetter" || die 'restore_framework did not put ZoneGetter.java back'
else
    printf 'note: no synced tree at %s, the HEAD checks are skipped\n' "$tree" >&2
fi

echo "timezone label tests passed"
