#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the Shizuku integration (tk-f9f972): the init service that
# starts the server as the shell user, the three native libraries, the default
# permission grant to Obtainium, the Settings tile that replaces the launcher
# icon, the Launcher3 hide patch and the shipped license texts. No ROM build and
# no device are used.
#
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
apps=$root/overlay/apps
tile=$apps/shizuku-tile
docs=$root/docs/apps.md

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
tmp=$(mktemp -d "$TMPDIR/l21-shizuku-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

[ -d "$apps" ] || die "overlay/apps is missing"
info() { python3 -I "$root/scripts/module-info.py" "$root" "$1"; }
installs_of() { sed -n 's/^INSTALL\t[0-9]*\t//p' <<< "$(info "$1")"; }

# The APK path the init script runs is the one Soong derives from Android.bp,
# never a second copy written by hand.
apk=$(installs_of moe.shizuku.privileged.api)
[ "$apk" = "/system/priv-app/moe.shizuku.privileged.api/Shizuku.apk" ] \
    || die "the manager installs at '$apk'"
has "$apps/astraloid-shizuku.sh" "$apk" "astraloid-shizuku.sh (APK path derived by Soong)"

# The server's linker namespace only searches /system/lib64 (proven on the
# Thor): the three libraries must install there, and the script must use it.
for lib in libadb librish libshizuku; do
    path=$(installs_of "shizuku_$lib")
    [ "$path" = "/system/lib64/$lib.so" ] \
        || die "the $lib module installs at '$path'"
done
script=$apps/astraloid-shizuku.sh
has "$script" 'libdir=/system/lib64' "astraloid-shizuku.sh (library path)"
for want in '#!/system/bin/sh' 'app_process' 'rikka.shizuku.server.ShizukuService' \
    'export CLASSPATH=' '-Dshizuku.library.path=' '--nice-name=shizuku_server' \
    'exec '; do
    has "$script" "$want" "astraloid-shizuku.sh"
done
for absent in 'su ' 'setenforce' '/data/local/tmp' 'sh -c'; do
    lacks "$script" "$absent" "astraloid-shizuku.sh (no root escalation)"
done

# The init service runs the server as the shell user, once boot is complete,
# and as a disabled service so nothing starts it earlier.
rc=$apps/astraloid-shizuku.rc
has "$rc" 'service astraloid-shizuku /system/bin/sh /system/bin/astraloid-shizuku' \
    "astraloid-shizuku.rc (service command)"
for want in 'class late_start' 'user shell' 'group shell' 'seclabel u:r:shell:s0' \
    'disabled' 'on property:sys.boot_completed=1' 'start astraloid-shizuku'; do
    has "$rc" "$want" "astraloid-shizuku.rc"
done
lacks "$rc" 'user root' "astraloid-shizuku.rc (the server runs as shell, never root)"
has "$root/overlay/apps/product.mk" 'astraloid-shizuku' "overlay/apps/product.mk"

# The one permission Obtainium needs from the server is granted by default, for
# that package only, and stays revocable.
defaults=$apps/default-permissions-shizuku.xml
[ -f "$defaults" ] || die "default-permissions-shizuku.xml is missing"
for want in '<exception package="dev.imranr.obtainium">' \
    'moe.shizuku.manager.permission.API_V23' 'fixed="false"'; do
    has "$defaults" "$want" "default-permissions-shizuku.xml"
done
lacks "$defaults" 'moe.shizuku.privileged.api' \
    "default-permissions-shizuku.xml (the manager grants nothing to itself)"
lacks "$defaults" 'fixed="true"' "default-permissions-shizuku.xml (the grant must stay revocable)"

privapp=$apps/privapp-permissions-shizuku.xml
has "$privapp" '<privapp-permissions package="moe.shizuku.privileged.api">' \
    "privapp-permissions-shizuku.xml"
has "$privapp" 'android.permission.WRITE_SECURE_SETTINGS' "privapp-permissions-shizuku.xml"
[ "$(grep -c '<permission ' "$privapp")" = 1 ] \
    || die "privapp-permissions-shizuku.xml must grant exactly one permission"

# Licenses: the fork's Apache-2.0 text is fetched and verified at build time
# like Obtainium's, the Shizuku-API MIT text is committed, and the NOTICE says
# what is shipped and how.
has "$apps/.gitignore" '/Shizuku-LICENSE.txt' ".gitignore (the fork license is fetched)"
has "$apps/fetch-apps.sh" 'Shizuku-LICENSE.txt' "fetch-apps.sh (fork license downloaded and verified)"
has "$apps/Shizuku-API-LICENSE.txt" 'MIT License' "Shizuku-API-LICENSE.txt"
has "$apps/Shizuku-API-LICENSE.txt" 'RikkaW' "Shizuku-API-LICENSE.txt"
notice=$apps/Shizuku-NOTICE
[ -f "$notice" ] || die "Shizuku-NOTICE is missing"
for want in 'thedjchi' 'Apache License' 'Version 2.0' 'MIT License' 'unmodified' \
    'libadb.so' 'librish.so' 'libshizuku.so' '/system/lib64' \
    'moe.shizuku.privileged.api' 'Shizuku name'; do
    has "$notice" "$want" "Shizuku-NOTICE"
done
lacks "$notice" 'v13' "Shizuku-NOTICE (no version pin)"

# Settings tile: a platform-signed system_ext app whose exported activity is the
# Settings homepage entry; it opens the manager by component and shows nothing.
[ -d "$tile" ] || die "overlay/apps/shizuku-tile is missing"
has "$tile/Android.bp" 'name: "AstraloidShizukuTile"' "tile Android.bp"
for want in 'certificate: "platform"' 'privileged: true' 'system_ext_specific: true' \
    'min_sdk_version: "31"' 'java_version: "11"'; do
    has "$tile/Android.bp" "$want" "tile Android.bp"
done
manifest=$tile/AndroidManifest.xml
has "$manifest" 'package="org.astraloid.shizukutile"' "tile manifest"
has "$manifest" '<action android:name="com.android.settings.action.EXTRA_SETTINGS" />' \
    "tile manifest (Settings action)"
has "$manifest" 'com.android.settings.category.ia.homepage' "tile manifest (homepage category)"
# The group key must be one of the top-level categories of the Settings layout,
# checked in the synced tree when it is present (the key name itself is checked
# below, with the other row-look keys).
group=$(sed -n 's/.*android:value="\(top_level_[a-z_]*\)".*/\1/p' "$manifest" | head -1)
[ -n "$group" ] || die "the tile manifest names no top-level group"
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
if [ -f "$tree/packages/apps/Settings/res/xml/top_level_settings_expressive.xml" ]; then
    grep -Fq "android:key=\"$group\"" "$tree/packages/apps/Settings/res/xml/top_level_settings_expressive.xml" \
        || die "the tile group key names no category of the Settings homepage: $group"
fi
# TileUtils queries the action WITH the category, so the intent filter must declare it too:
# without it the query matches nothing and Settings shows the section header with no row
# (proven on the console 2026-12-13).
has "$manifest" '<category android:name="com.android.settings.category.ia.homepage" />' \
    "tile manifest (category in the intent filter)"
has "$manifest" 'android:name="com.android.settings.summary"' "tile manifest (row summary)"
has "$tile/res/values/strings.xml" '<string name="tile_summary">' "tile strings (summary)"
# Row look (tk-dd3719): the exact meta-data names SettingsLib TileUtils reads. A wrong name is
# silently ignored and the row comes out flat, outside the cards, without an icon.
for want in 'android:name="com.android.settings.group_key"' \
    'android:value="top_level_system_info_category"' \
    'android:name="com.android.settings.icon"' \
    'android:name="com.android.settings.icon_color_scheme"' \
    'android:name="com.android.settings.order"'; do
    has "$manifest" "$want" "tile manifest (row look)"
done
lacks "$manifest" 'android:name="com.android.settings.drawer.group_key"' \
    "tile manifest (a name nothing reads)"
has "$manifest" 'android:exported="true"' "tile manifest (Settings must resolve it)"
lacks "$manifest" 'android.intent.category.LAUNCHER' "tile manifest (no launcher icon)"
[ "$(installs_of AstraloidShizukuTile)" = \
    "/system_ext/priv-app/AstraloidShizukuTile/AstraloidShizukuTile.apk" ] \
    || die "the tile is not installed on system_ext as a privileged app"
java=$tile/src/org/astraloid/shizukutile/ShizukuSettingsActivity.java
has "$java" 'moe.shizuku.privileged.api' "ShizukuSettingsActivity.java (manager package)"
has "$java" 'moe.shizuku.manager.MainActivity' "ShizukuSettingsActivity.java (manager activity)"
has "$java" 'ActivityNotFoundException' "ShizukuSettingsActivity.java (missing manager)"
has "$java" 'finish()' "ShizukuSettingsActivity.java (the tile shows nothing)"
has "$root/overlay/apps/product.mk" 'AstraloidShizukuTile' "overlay/apps/product.mk"

# Launcher: the manager is hidden by the existing patch mechanism. The patch is
# a generated diff, one component, with its final newline; it applies to the
# upstream excerpt of the synced tree and to the tree's own HEAD revision.
patch=$root/overlay/branding/launcher/hide-shizuku.patch
[ -f "$patch" ] || die "the launcher hide patch is missing"
component=moe.shizuku.privileged.api/moe.shizuku.manager.MainActivity
has "$patch" "+        <item>$component</item>" "hide-shizuku.patch"
[ "$(grep -c '^+.*<item>' "$patch")" = 1 ] \
    || die "the launcher patch must hide exactly one component"
[ "$(tail -c 1 "$patch" | wc -l)" = 1 ] || die "the launcher patch has no final newline"
fixture=$tmp/fixture
mkdir -p "$fixture/res/values"
cp "$root/tests/shizuku/fixtures/launcher-config.xml" "$fixture/res/values/config.xml"
git -C "$fixture" init -q
git -C "$fixture" apply "$patch" || die "the launcher patch does not apply to the upstream excerpt"
grep -Fq "<item>$component</item>" "$fixture/res/values/config.xml" \
    || die "the launcher patch did not hide the manager"
git -C "$fixture" checkout -q -- res/values/config.xml 2>/dev/null || true
printf '%s' "$(cat "$patch")" > "$tmp/truncated.patch"
if git -C "$fixture" apply --check "$tmp/truncated.patch" >/dev/null 2>&1; then
    die "a truncated launcher patch was accepted"
fi
# The synced tree, when this host has one: the patch must apply to its HEAD
# revision, read without touching the worktree.
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
launcher=$tree/packages/apps/Launcher3
if [ -e "$launcher/.git" ]; then
    head=$tmp/head
    mkdir -p "$head/res/values"
    git -C "$launcher" show HEAD:res/values/config.xml > "$head/res/values/config.xml" \
        || die "cannot read the synced Launcher3 config.xml"
    git -C "$head" init -q
    git -C "$head" apply --check "$patch" \
        || die "the launcher patch no longer applies to the synced tree: regenerate overlay/branding/launcher/hide-shizuku.patch"
fi
# Every patch of the directory is applied, in sorted order, by the build.
has "$root/scripts/lib.sh" "set -- \"\$patches\"/*.patch" "scripts/lib.sh (every launcher patch)"
has "$root/scripts/lib.sh" 'for patch in "$@"; do' "scripts/lib.sh (sorted application)"
lacks "$root/scripts/lib.sh" 'launcher/screen-choice.patch"' \
    "scripts/lib.sh (no patch is named one by one)"

# Documentation: what runs, what is granted and what the user can revoke.
[ -f "$docs" ] || die "docs/apps.md is missing"
for want in 'Shizuku' 'thedjchi' 'Apache-2.0' 'API_V23' 'revocable' \
    'default-permissions-shizuku' 'astraloid-shizuku' 'AstraloidShizukuTile' \
    'filtered_components' '/system/lib64' 'init service'; do
    has "$docs" "$want" "docs/apps.md"
done
has "$root/README.md" 'Shizuku' "README.md"

echo "shizuku tests passed"
