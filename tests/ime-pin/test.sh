#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The keyboard's pin button and the framework side that honours it (tk-ba0999).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
b=$root/overlay/branding
fw=$b/framework/ime-pinned-secondary-display.patch
ime=$b/latinime/pin-keyboard-secondary-display.patch

has() { grep -qF -- "$2" "$1" || die "$3: '$2' missing from $1"; }

# The framework picks the display when a field takes the focus: pinned by default (setting unset
# reads 1), no display id in the code, and the display is detected, never named.
has "$fw" 'SETTING_IME_PINNED_TO_SECONDARY_DISPLAY, 1,' 'pinned by default'
has "$fw" 'dc.getDisplayInfo().type == Display.TYPE_INTERNAL' 'only built-in displays'
has "$fw" '!dc.isDefaultDisplay' 'the secondary display is detected'
has "$fw" 'dc.getBaseImePolicy() == DISPLAY_IME_POLICY_LOCAL' 'the display must be able to host a keyboard'
has "$fw" 'if (imeHiddenByPolicy) {' 'a hidden-by-policy display stays hidden'
has "$fw" 'mWindowManagerInternal.getPinnedImeDisplayId()' 'the keyboard service asks the window manager'
has "$fw" 'defaultDc = pinnedDc != null ? pinnedDc' 'the pinned display hosts the keyboard of the other displays'
! grep -qE '^\+.*(displayId|DisplayId) *(==|=) *[0-9]' "$fw" || die 'the framework patch hardcodes a display id'

# The keyboard side: same setting name, default pinned, hidden without a second built-in panel.
key=$(grep -oE '"astraloid_ime_[a-z_]+"' "$fw" | tr -d '"')
[ -n "$key" ] || die 'the framework setting name was not found'
has "$ime" "\"$key\"" 'the keyboard writes the setting the framework reads'
has "$ime" 'Settings.System.getInt(context.getContentResolver(), SETTING, 1) != 0' 'pinned by default'
has "$ime" 'DeviceProductInfo.CONNECTION_TO_SINK_BUILT_IN' 'the button needs a second built-in panel'
has "$ime" 'hasSecondaryBuiltInDisplay(context) && Settings.System.canWrite(context)' 'no button without the right to write'
has "$ime" 'android.permission.WRITE_SETTINGS' 'preinstalled apps get WRITE_SETTINGS from the manifest'
has "$ime" 'suggestions_strip_pin_key' 'the button is in the keyboard strip'
has "$ime" 'new View[] { mFloatKey, mSplitKey, mPinKey }' 'the strip content starts after every start-side key'
has "$ime" 'setHorizontalMargins(mImportantNoticeStrip, start, end)' 'the important notice starts after the pin key too'
has "$ime" 'privileged: true' 'the settings provider only lets privileged apps write an unregistered system setting'
has "$fw" 'WindowManagerInternal.SETTING_IME_PINNED_TO_SECONDARY_DISPLAY' 'both services observe the one setting name'
has "$fw" '&& !(mDisplayId == mWmService.mPinnedImeDisplayId' \
    'a re-pin: the pinned display, which has no input target of its own, is not told to hide'
has "$fw" 'controlTarget.getWindow() == null' 'a re-pin: the empty control target of the pinned display hides nothing'
has "$fw" 'reportImeRequestToPinnedHost' 'the hosting display is told when the field asks for the keyboard'
# A keyboard on the bottom panel copies the focused field above its keys (tk-06cd10): only on a
# secondary built-in panel, never for the floating keyboard, and NO_EXTRACT_UI does not hide it.
mirror=$b/latinime/mirror-field-secondary-display.patch
has "$mirror" 'display.getDisplayId() != Display.DEFAULT_DISPLAY' 'only off the default display'
has "$mirror" 'DeviceProductInfo.CONNECTION_TO_SINK_BUILT_IN' 'only a built-in panel'
has "$mirror" 'editorInfo.inputType == InputType.TYPE_NULL' 'a field that takes no text has no copy'
has "$mirror" 'mIsFloatingKeyboardEnabled' 'the floating keyboard leaves the screen visible'
has "$mirror" 'android.R.style.Theme_DeviceDefault_DayNight' 'the copy follows the light and dark theme'
has "$mirror" 'android.R.attr.colorBackground' 'its background is a theme attribute'
! grep -qE '^\+.*(#[0-9a-fA-F]{6}|0x[0-9a-fA-F]{8}|Color\.(WHITE|BLACK|GRAY))' "$mirror" || die 'the copy hardcodes a colour'
has "$mirror" 'public void onUpdateExtractingVisibility' 'NO_EXTRACT_UI does not hide the copy'
for patch in "$fw" "$ime" "$mirror"; do
    [ "$(tail -c 1 "$patch" | wc -l)" = 1 ] || die "$patch has no final newline"
done

# LatinIME patches: applied in order on a git checkout, repeatable, undone before a sync, a created
# file removed, loud when stale.
lt=$tmp/tree/packages/inputmethods/LatinIME
mkdir -p "$lt" "$tmp/repo/overlay/branding/latinime"
printf 'one\n' > "$lt/a.txt"
git -C "$lt" init -q
git -C "$lt" add .
git -C "$lt" -c user.name=t -c user.email=t@localhost commit -qm upstream
printf -- '--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-one\n+two\n' > "$tmp/repo/overlay/branding/latinime/p1.patch"
printf -- '--- /dev/null\n+++ b/new.txt\n@@ -0,0 +1 @@\n+created\n' > "$tmp/repo/overlay/branding/latinime/p2.patch"
patch_latinime "$tmp/repo" "$tmp/tree"
patch_latinime "$tmp/repo" "$tmp/tree"
[ "$(cat "$lt/a.txt")" = two ] || die 'the LatinIME patch was not applied'
[ -f "$lt/new.txt" ] || die 'the LatinIME patch created no file'
printf 'local\n' > "$lt/other.txt"
restore_latinime "$tmp/repo" "$tmp/tree"
[ "$(cat "$lt/a.txt")" = one ] || die 'restore_latinime kept the patch'
[ ! -e "$lt/new.txt" ] || die 'restore_latinime kept a created file'
[ -f "$lt/other.txt" ] || die 'restore_latinime discarded a file no patch writes'
printf -- '--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-other\n+two\n' > "$tmp/repo/overlay/branding/latinime/p1.patch"
if (patch_latinime "$tmp/repo" "$tmp/tree") 2>/dev/null; then die 'a stale LatinIME patch was accepted'; fi

# A build that ran an older patch revision leaves its edits behind; the receipt written by the
# apply records them: the next restore undoes what a dropped revision left and keeps the edits
# of the project's other patch writers (the Linux module integration: module-engine.sh runs
# patch_framework, whose restore runs while the module patches stand). ROM build 2026-12-31: a
# stale InputView.java edit still called the removed ShellKeyBar.keypadPanelShown().
ro=$tmp/oldrepo/overlay/branding/latinime
ol=$tmp/oldtree/packages/inputmethods/LatinIME
mkdir -p "$ro" "$ol"
printf 'one\n' > "$ol/a.txt"
printf 'view\n' > "$ol/InputView.txt"
printf 'plain\n' > "$ol/module.txt"
git -C "$ol" init -q
git -C "$ol" add .
git -C "$ol" -c user.name=t -c user.email=t@localhost commit -qm upstream
printf -- '--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-one\n+two\n' > "$ro/p1.patch"
printf -- '--- a/InputView.txt\n+++ b/InputView.txt\n@@ -1 +1 @@\n-view\n+stale\n' > "$ro/p2.patch"
printf -- '--- /dev/null\n+++ b/old-new.txt\n@@ -0,0 +1 @@\n+old\n' > "$ro/p3.patch"
patch_latinime "$tmp/oldrepo" "$tmp/oldtree"
receipt=$tmp/oldtree/out/.astraloid-patch-receipts/packages_inputmethods_LatinIME
for want in a.txt InputView.txt old-new.txt; do
    grep -qxF "$want" "$receipt" || die "the patch receipt lost '$want'"
done
rm "$ro/p2.patch" "$ro/p3.patch"
printf 'module\n' > "$ol/module.txt"
printf 'module-new\n' > "$ol/other-writer.txt"
restore_latinime "$tmp/oldrepo" "$tmp/oldtree"
[ "$(cat "$ol/InputView.txt")" = view ] || die 'restore_latinime kept a stale edit of a dropped patch'
[ ! -e "$ol/old-new.txt" ] || die 'restore_latinime kept a file a dropped patch created'
[ "$(cat "$ol/module.txt")" = module ] || die 'restore_latinime dropped another patch source'
[ -f "$ol/other-writer.txt" ] || die 'restore_latinime dropped another patch source (created file)'
patch_latinime "$tmp/oldrepo" "$tmp/oldtree"
[ "$(cat "$ol/a.txt")" = two ] || die 'the reduced LatinIME patch was not applied'
[ "$(cat "$ol/module.txt")" = module ] || die 'the patch step lost another patch source edit'
[ "$(cat "$receipt")" = a.txt ] || die 'the patch receipt kept dropped targets after the apply'
has "$root/scripts/in-container.sh" 'restore_latinime /astraloid /tree' 'sync restores the LatinIME patches'
has "$root/scripts/in-container.sh" 'patch_latinime /astraloid /tree' 'build patches LatinIME'

# The synced tree, when this host has one: both patches must apply to the HEAD revision.
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
check_patch_head() { # <project> <patch>
    local repo=$1 patch=$2 path head
    [ -e "$repo/.git" ] || return 0
    head=$tmp/head-$(basename "$patch" .patch)
    mkdir -p "$head"
    git -C "$head" init -q
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        if git -C "$repo" cat-file -e "HEAD:$path" 2>/dev/null; then
            mkdir -p "$head/$(dirname "$path")"
            git -C "$repo" show "HEAD:$path" > "$head/$path"
        fi
    done < <(patch_targets "$patch")
    git -C "$head" apply --check "$patch" || die "the patch $patch no longer applies to the synced tree: regenerate it"
}
check_patch_head "$tree/frameworks/base" "$fw"
check_patch_head "$tree/packages/inputmethods/LatinIME" "$ime"
check_patch_head "$tree/packages/inputmethods/LatinIME" "$mirror"
printf 'ime-pin: ok\n'
