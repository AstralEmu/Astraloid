#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the branding (L28): the boot animation replaces the
# LineageOS one, and the launcher icon is generated from the two SVG logos.
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
b=$root/overlay/branding
app=$root/overlay/thor-assistant
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }

TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
tmp=$(mktemp -d "$TMPDIR/branding.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Boot animation: desc.txt grammar, and every frame of every part is present.
python3 -I - "$b/bootanimation.zip" <<'PY'
import re
import sys
import zipfile

z = zipfile.ZipFile(sys.argv[1])
names = set(z.namelist())
lines = z.read("desc.txt").decode().split("\n")
head = lines[0].split()
if len(head) != 3 or not all(v.isdigit() for v in head) or int(head[2]) <= 0:
    raise SystemExit("desc.txt header must be: <width> <height> <fps>")
parts = []
for line in lines[1:]:
    if not line.strip():
        continue
    fields = line.split()
    if len(fields) < 4 or fields[0] not in ("p", "c") or not fields[1].isdigit() or not fields[2].isdigit():
        raise SystemExit("bad part line: %r" % line)
    parts.append(fields[3])
if not parts:
    raise SystemExit("desc.txt declares no part")
for part in parts:
    frames = sorted(n for n in names if re.fullmatch(re.escape(part) + r"/[^/]+\.(png|jpg)", n))
    if not frames:
        raise SystemExit("part %s has no frame" % part)
bad = z.testzip()
if bad:
    raise SystemExit("corrupt member: %s" % bad)
PY

# Boot animation wiring: upstream's own variable, so one module installs product/media/bootanimation.zip.
# A second module with that file name made kati fail (CI run 48552237238: overriding commands for target).
has "$root/overlay/BoardConfigExtra.mk" 'TARGET_BOOTANIMATION := vendor/extra/branding/bootanimation.zip' 'BoardConfigExtra.mk'
[ ! -e "$b/Android.bp" ] || die "overlay/branding/Android.bp: a module of the overlay must not install bootanimation.zip next to upstream's"
if grep -Rn --include=Android.bp -e 'bootanimation' "$root/overlay"; then
    die "an overlay module mentions bootanimation: the upstream module already installs it"
fi
if grep -q 'astraloid-bootanimation' "$b/product.mk"; then die "product fragment still installs the removed module"; fi
has "$root/overlay/product.mk" 'vendor/extra/branding/product.mk' 'overlay/product.mk'

# ROM names (L29): static overlays on the LineageOS platform resources and LineageParts.
has "$b/product.mk" 'AstraloidSdkOverlay' 'product fragment'
has "$b/product.mk" 'AstraloidPartsOverlay' 'product fragment'
has "$b/sdk/Android.bp" 'name: "AstraloidSdkOverlay"' 'sdk Android.bp'
has "$b/parts/Android.bp" 'name: "AstraloidPartsOverlay"' 'parts Android.bp'
for m in "sdk lineageos.platform org.astraloid.overlay.sdk" "parts org.lineageos.lineageparts org.astraloid.overlay.parts"; do
    # shellcheck disable=SC2086
    set -- $m
    python3 -I - "$b/$1" "$2" "$3" <<'PY'
import sys
import xml.etree.ElementTree as ET

A = "{http://schemas.android.com/apk/res/android}"
d, target, package = sys.argv[1:]
root = ET.parse(d + "/AndroidManifest.xml").getroot()
assert root.get("package") == package, root.get("package")
overlays = root.findall("overlay")
assert len(overlays) == 1, len(overlays)
o = overlays[0]
assert o.get(A + "targetPackage") == target, o.get(A + "targetPackage")
assert o.get(A + "isStatic") == "true"
assert int(o.get(A + "priority")) > 0
PY
done
python3 -I - "$b" <<'PY'
import glob
import sys
import xml.etree.ElementTree as ET

b = sys.argv[1]
for module in ("sdk", "parts"):
    default = ET.parse("%s/%s/res/values/strings.xml" % (b, module)).getroot()
    names = {s.get("name") for s in default.findall("string")}
    assert names, module
    for text in (s.text or "" for s in default.findall("string")):
        assert "Lineage" not in text, "%s: LineageOS still shown: %s" % (module, text)
    for path in glob.glob("%s/%s/res/values-*/strings.xml" % (b, module)):
        root = ET.parse(path).getroot()
        for s in root.findall("string"):
            assert s.get("name") in names, "%s: %s is not in the default strings" % (path, s.get("name"))
            assert "Lineage" not in (s.text or ""), "%s: LineageOS still shown" % path
PY
python3 -I "$root/scripts/svg-to-vector.py" --plain "$b/logo_couleur.svg" "$tmp/logo.xml"
cmp "$tmp/logo.xml" "$b/parts/res/drawable/logo_lineage.xml" \
    || die "logo_lineage.xml is stale: run scripts/svg-to-vector.py --plain"

# Setup wizard (first boot): name, logo and welcome animation.
has "$b/product.mk" 'AstraloidSetupWizardOverlay' 'product fragment'
has "$b/setupwizard/Android.bp" 'name: "AstraloidSetupWizardOverlay"' 'setupwizard Android.bp'
has "$b/setupwizard/AndroidManifest.xml" 'android:targetPackage="org.lineageos.setupwizard"' 'setupwizard manifest'
has "$b/setupwizard/res/values/strings.xml" '<string name="os_name" translatable="false">Astraloid</string>' 'setupwizard name'
cmp "$tmp/logo.xml" "$b/setupwizard/res/drawable/logo.xml" \
    || die "setupwizard logo.xml is stale: run scripts/svg-to-vector.py --plain"
python3 -I "$root/tests/branding/check_lottie.py" "$b/setupwizard/res/raw/lottie_welcome.json"

# The build names its package after the project: a patch of vendor/lineage's bacon target,
# applied on a git checkout, repeatable, undone before a sync, loud when stale.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    vendor=$tmp/pkg/vendor/lineage
    mkdir -p "$vendor/build/tasks"
    # The make variables of the fixture are literal, not shell expansions.
    # shellcheck disable=SC2016
    printf '%s\n' '# -----------------------------------------------------------------' '# Lineage OTA update package' '' \
        'LINEAGE_TARGET_PACKAGE := $(PRODUCT_OUT)/lineage-$(LINEAGE_VERSION).zip' '' \
        'SHA256 := prebuilts/build-tools/path/$(HOST_PREBUILT_TAG)/sha256sum' '' > "$vendor/build/tasks/bacon.mk"
    cp "$vendor/build/tasks/bacon.mk" "$tmp/bacon.orig"
    git -C "$vendor" init -q
    git -C "$vendor" add -A
    git -C "$vendor" -c user.name=t -c user.email=t@localhost commit -qm upstream
    patch_package_name "$root" "$tmp/pkg"
    patch_package_name "$root" "$tmp/pkg"
    grep -qF "LINEAGE_TARGET_PACKAGE := \$(PRODUCT_OUT)/astraloid-" "$vendor/build/tasks/bacon.mk" \
        || die "the build still names its package after LineageOS"
    restore_package_name "$root" "$tmp/pkg"
    cmp "$vendor/build/tasks/bacon.mk" "$tmp/bacon.orig" || die "the package name patch was not undone"
    printf 'other\n' > "$vendor/build/tasks/bacon.mk"
    git -C "$vendor" -c user.name=t -c user.email=t@localhost commit -qam moved
    if (patch_package_name "$root" "$tmp/pkg") 2>/dev/null; then die "a stale package name patch passed"; fi
)
for f in restore_package_name patch_package_name; do
    grep -q "^    $f /astraloid /tree\$" "$root/scripts/in-container.sh" || die "in-container.sh does not call $f"
done

# Diagnostics removal: applied on a git checkout, repeatable, undone before a sync, loud when stale.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    wizard=$tmp/diag/packages/apps/SetupWizard
    vendor=$tmp/diag/vendor/lineage
    defaults=overlay/common/lineage-sdk/defaults.xml
    patches=$tmp/diagrepo/overlay/branding/diagnostics
    mkdir -p "$wizard" "$vendor/${defaults%/*}" "$patches"
    printf 'step\n' > "$wizard/script.xml"
    printf 'true\n' > "$vendor/$defaults"
    for repo in "$wizard" "$vendor"; do
        git -C "$repo" init -q
        git -C "$repo" add .
        git -C "$repo" -c user.name=t -c user.email=t@localhost commit -qm upstream
    done
    printf -- '--- a/script.xml\n+++ b/script.xml\n@@ -1 +1 @@\n-step\n+none\n' > "$patches/setupwizard.patch"
    printf -- '--- a/%s\n+++ b/%s\n@@ -1 +1 @@\n-true\n+false\n' "$defaults" "$defaults" > "$patches/vendor-lineage.patch"
    remove_diagnostics "$tmp/diagrepo" "$tmp/diag"
    remove_diagnostics "$tmp/diagrepo" "$tmp/diag"
    [ "$(cat "$wizard/script.xml")" = none ] || die 'the setup wizard patch was not applied'
    [ "$(cat "$vendor/$defaults")" = false ] || die 'the diagnostics default patch was not applied'
    restore_diagnostics "$tmp/diag"
    [ -z "$(git -C "$wizard" status --porcelain)$(git -C "$vendor" status --porcelain)" ] \
        || die 'restore_diagnostics left changes behind'
    printf -- '--- a/script.xml\n+++ b/script.xml\n@@ -1 +1 @@\n-gone\n+none\n' > "$patches/setupwizard.patch"
    if (remove_diagnostics "$tmp/diagrepo" "$tmp/diag") 2>/dev/null; then die 'a stale diagnostics patch was accepted'; fi
)

# The app list patch applies after the diagnostics one and a stale one stops the build.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    has "$root/scripts/in-container.sh" 'open_apps_after_setup /astraloid /tree' 'in-container.sh'
    has "$root/overlay/apps-ast/setupwizard.patch" '+        openAppList(context)' 'wizard patch'
    wizard=$tmp/open/packages/apps/SetupWizard
    mkdir -p "$wizard" "$tmp/openrepo/overlay/apps-ast"
    printf 'finish\n' > "$wizard/utils.kt"
    git -C "$wizard" init -q
    printf -- '--- a/utils.kt\n+++ b/utils.kt\n@@ -1 +1 @@\n-finish\n+open\n' > "$tmp/openrepo/overlay/apps-ast/setupwizard.patch"
    open_apps_after_setup "$tmp/openrepo" "$tmp/open"
    [ "$(cat "$wizard/utils.kt")" = open ] || die 'the app list wizard patch was not applied'
    if (open_apps_after_setup "$tmp/openrepo" "$tmp/open") 2>/dev/null; then die 'a stale app list patch was accepted'; fi
)

# Default wallpaper: the same picture under every qualifier LineageOS ships one for,
# so that none of the upstream variants is picked instead.
has "$b/product.mk" 'AstraloidWallpaperOverlay' 'product fragment'
has "$b/wallpaper/AndroidManifest.xml" 'android:targetPackage="android"' 'wallpaper manifest'
for q in nodpi sw600dp-nodpi sw720dp-nodpi hdpi xhdpi xxhdpi xxxhdpi; do
    cmp "$b/wallpaper/res/drawable-nodpi/default_wallpaper.jpg" \
        "$b/wallpaper/res/drawable-$q/default_wallpaper.jpg" || die "wallpaper missing or different: $q"
done

# Launcher icon: the committed vectors equal what the converter produces from the logos.
python3 -I "$root/scripts/svg-to-vector.py" "$b/logo_couleur.svg" "$tmp/fg.xml"
python3 -I "$root/scripts/svg-to-vector.py" "$b/logo_gris.svg" "$tmp/mono.xml"
cmp "$tmp/fg.xml" "$app/res/drawable/ic_launcher_foreground.xml" \
    || die "ic_launcher_foreground.xml is stale: run scripts/svg-to-vector.py"
cmp "$tmp/fg.xml" "$b/setupwizard/res/drawable/ic_launcher_foreground.xml" \
    || die "the wizard ic_launcher_foreground.xml is stale: run scripts/svg-to-vector.py"
for lesson in "$b"/setupwizard/res/raw/lottie_system_nav_*.json; do
    python3 -I -c 'import json, sys; json.load(open(sys.argv[1]))' "$lesson"
done
cmp "$tmp/mono.xml" "$app/res/drawable/ic_launcher_monochrome.xml" \
    || die "ic_launcher_monochrome.xml is stale: run scripts/svg-to-vector.py"
printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="1" height="1"/></svg>' > "$tmp/bad.svg"
if python3 -I "$root/scripts/svg-to-vector.py" "$tmp/bad.svg" "$tmp/bad.xml" 2>/dev/null; then
    die "the converter accepted an SVG without a path"
fi

has "$app/AndroidManifest.xml" 'android:icon="@mipmap/ic_launcher"' 'manifest'
for f in "$app/res/mipmap-anydpi-v26/ic_launcher.xml" "$app/res/drawable/ic_launcher_background.xml"; do
    python3 -I -c 'import sys, xml.etree.ElementTree as E; E.parse(sys.argv[1])' "$f"
done
has "$app/res/mipmap-anydpi-v26/ic_launcher.xml" '<monochrome android:drawable="@drawable/ic_launcher_monochrome" />' 'adaptive icon'
# Recovery branding: applied on a git checkout, repeatable, undone before a sync, loud when stale.
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
fake=$tmp/repo
rec=$tmp/tree/bootable/recovery
mkdir -p "$fake/scripts" "$fake/overlay/branding/recovery/res-xxhdpi" "$rec/res-xxhdpi/images"
cp "$root/scripts/recovery-images.py" "$fake/scripts/"
python3 -I - "$rec/res-xxhdpi/images" <<'PY'
import struct, sys, zlib
def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 3, 0, 0, 0))
       + chunk(b"PLTE", bytes((0x7c, 0x4d, 0xff))) + chunk(b"IDAT", zlib.compress(b"\0\0")) + chunk(b"IEND", b""))
for name in ("icon.png", "logo_image.png"):
    open(sys.argv[1] + "/" + name, "wb").write(png)
PY
printf 'black\n' > "$rec/ui.cpp"
git -C "$rec" init -q
git -C "$rec" add .
git -C "$rec" -c user.name=t -c user.email=t@localhost commit -qm upstream
printf 'ours\n' > "$fake/overlay/branding/recovery/res-xxhdpi/logo_image.png"
printf -- '--- a/ui.cpp\n+++ b/ui.cpp\n@@ -1 +1 @@\n-black\n+night\n' > "$fake/overlay/branding/recovery/colors.patch"
ayn=$tmp/tree/hardware/ayn
mkdir -p "$ayn/services/recovery_rgb"
printf 'purple\n' > "$ayn/services/recovery_rgb/main.cpp"
git -C "$ayn" init -q
git -C "$ayn" add .
git -C "$ayn" -c user.name=t -c user.email=t@localhost commit -qm upstream
printf -- '--- a/services/recovery_rgb/main.cpp\n+++ b/services/recovery_rgb/main.cpp\n@@ -1 +1 @@\n-purple\n+blue\n' > "$fake/overlay/branding/recovery/led.patch"
brand_recovery "$fake" "$tmp/tree"
brand_recovery "$fake" "$tmp/tree"
[ "$(cat "$ayn/services/recovery_rgb/main.cpp")" = blue ] || die 'the recovery LED patch was not applied'
[ "$(cat "$rec/ui.cpp")" = night ] || die 'the recovery color patch was not applied'
[ "$(cat "$rec/res-xxhdpi/images/logo_image.png")" = ours ] || die 'the recovery logo was not replaced'
LC_ALL=C grep -q "PLTE$(printf '\075\126\304')" "$rec/res-xxhdpi/images/icon.png" || die 'the purple of the icon was not turned midnight blue'
restore_recovery "$tmp/tree"
[ -z "$(git -C "$rec" status --porcelain)" ] || die 'restore_recovery left changes behind'
[ -z "$(git -C "$ayn" status --porcelain)" ] || die 'restore_recovery left the LED patch behind'
printf -- '--- a/ui.cpp\n+++ b/ui.cpp\n@@ -1 +1 @@\n-white\n+night\n' > "$fake/overlay/branding/recovery/colors.patch"
if (brand_recovery "$fake" "$tmp/tree") 2>/dev/null; then die 'a stale recovery patch was accepted'; fi
grep -q '^--- a/recovery_ui/screen_ui.cpp' <<< "$(head -n 1 "$b/recovery/colors.patch")" \
    || die 'colors.patch is not a unified diff of the recovery'
for density in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
    for name in logo_image logo_image_switch fastbootd loop00000 loop00029; do
        [ -s "$b/recovery/res-$density/$name.png" ] || die "missing recovery picture: $density/$name"
    done
done
# Launcher screen choice: applied on a git checkout, repeatable, undone before a sync, loud when stale.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    launcher=$tmp/launch/packages/apps/Launcher3
    patches=$tmp/launchrepo/overlay/branding/launcher
    mkdir -p "$launcher" "$patches"
    printf 'tap\n' > "$launcher/menu"
    git -C "$launcher" init -q
    git -C "$launcher" add .
    git -C "$launcher" -c user.name=t -c user.email=t@localhost commit -qm upstream
    printf -- '--- a/menu\n+++ b/menu\n@@ -1 +1 @@\n-tap\n+choice\n' > "$patches/screen-choice.patch"
    patch_launcher "$tmp/launchrepo" "$tmp/launch"
    patch_launcher "$tmp/launchrepo" "$tmp/launch"
    [ "$(cat "$launcher/menu")" = choice ] || die 'the launcher patch was not applied'
    restore_launcher "$tmp/launch"
    [ -z "$(git -C "$launcher" status --porcelain)" ] || die 'restore_launcher left changes behind'
    # A patch that creates a file: the runner tree persists between runs, so the second build
    # finds it (run 49415041006: "already exists in working directory"), also after the patch
    # that created it was renamed or dropped.
    printf -- '--- /dev/null\n+++ b/panel\n@@ -0,0 +1 @@\n+routing\n' > "$patches/zz-new-file.patch"
    patch_launcher "$tmp/launchrepo" "$tmp/launch"
    patch_launcher "$tmp/launchrepo" "$tmp/launch"
    [ "$(cat "$launcher/panel")" = routing ] || die 'the file-creating launcher patch was not applied'
    rm "$patches/zz-new-file.patch"
    restore_launcher "$tmp/launch"
    [ -z "$(git -C "$launcher" status --porcelain)" ] || die 'restore_launcher left a created file behind'
    printf -- '--- a/menu\n+++ b/menu\n@@ -1 +1 @@\n-other\n+choice\n' > "$patches/screen-choice.patch"
    if (patch_launcher "$tmp/launchrepo" "$tmp/launch") 2>/dev/null; then die 'a stale launcher patch was accepted'; fi
    has "$root/scripts/in-container.sh" 'restore_launcher /tree' 'sync restores the launcher'
    has "$root/scripts/in-container.sh" 'patch_launcher /astraloid /tree' 'build patches the launcher'
)


# The build can sync either launcher: the LineageOS one, or the PC Launcher3 of the linux
# module, which replaces LineageOS/android_packages_apps_Launcher3 in the lineage-linux
# contract (modules/linux/manifest.xml, Launcher3 commit
# 0d4b98ed5b7e2119c4b4d27f319302d39945be09). The fixtures are the QuickstepLauncher.java
# of both trees at the revisions the patches were written for; refresh them whenever the
# patch or its fork copy is regenerated.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    qstep=quickstep/src/com/android/launcher3/uioverrides/QuickstepLauncher.java
    for side in lineage pc; do
        fixture=$root/tests/branding/fixtures/$side-QuickstepLauncher.java
        [ -f "$fixture" ] || die "missing launcher fixture: $side"
        dir=$tmp/launch-$side/packages/apps/Launcher3
        mkdir -p "$dir/$(dirname "$qstep")"
        cp "$fixture" "$dir/$qstep"
        git -C "$dir" init -q
        case $side in
            lineage) patchfile=$b/launcher/screen-choice.patch ;;
            pc)      patchfile=$b/launcher-fork/screen-choice.patch ;;
        esac
        git -C "$dir" apply --include="$qstep" "$patchfile" \
            || die "the $side launcher does not take $patchfile"
        grep -Fq "                TOP_SCREEN, BOTTOM_SCREEN," "$dir/$qstep" \
            || die "the screen-choice entries are not in the $side shortcut list"
    done
    # The PC patch must keep the Linux jump list of the fork behind our entries.
    forkfile=$tmp/launch-pc/packages/apps/Launcher3/$qstep
    first=$(grep -n 'TOP_SCREEN, BOTTOM_SCREEN,' "$forkfile" | head -1 | cut -d: -f1)
    jump=$(grep -n 'shortcuts.addAll(0, LinuxApps' "$forkfile" | head -1 | cut -d: -f1)
    [ -n "$jump" ] && [ "$first" -lt "$jump" ] \
        || die 'the PC launcher Linux jump list is broken by the patch'
)

# The routing of patch_launcher: the launcher with the fork marker takes the fork copy,
# the stock launcher never sees it, and a stale fork copy stops the build like the others.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    repo=$tmp/routrepo
    for variant in stock pc; do
        tree=$tmp/route-$variant
        rm -rf "$repo" "$tree"
        mkdir -p "$tree/packages/apps/Launcher3/src/com/android/launcher3/model" \
            "$repo/overlay/branding/launcher" "$repo/overlay/branding/launcher-fork"
        launcher=$tree/packages/apps/Launcher3
        printf 'tap\n' > "$launcher/menu"
        if [ "$variant" = pc ]; then
            printf 'module\n' > "$launcher/src/com/android/launcher3/model/LinuxApps.kt"
        fi
        git -C "$launcher" init -q
        git -C "$launcher" add .
        git -C "$launcher" -c user.name=t -c user.email=t@localhost commit -qm upstream
        printf -- '--- a/menu\n+++ b/menu\n@@ -1 +1 @@\n-tap\n+stock\n' > "$repo/overlay/branding/launcher/screen-choice.patch"
        printf -- '--- a/menu\n+++ b/menu\n@@ -1 +1 @@\n-tap\n+fork\n' > "$repo/overlay/branding/launcher-fork/screen-choice.patch"
        patch_launcher "$repo" "$tree"
        exp=stock
        [ "$variant" = pc ] && exp=fork
        [ "$(cat "$launcher/menu")" = "$exp" ] \
            || die "patch_launcher routed the $variant launcher to: $(cat "$launcher/menu")"
        restore_launcher "$tree"
        [ -z "$(git -C "$launcher" status --porcelain)" ] || die 'restore_launcher left changes behind'
    done
    # A stale fork copy stops the PC launcher build too.
    stale=$tmp/routstale
    stree=$tmp/route-stale
    rm -rf "$stale" "$stree"
        mkdir -p "$stree/packages/apps/Launcher3/src/com/android/launcher3/model" \
            "$stale/overlay/branding/launcher" "$stale/overlay/branding/launcher-fork"
    launcher=$stree/packages/apps/Launcher3
    printf 'tap\n' > "$launcher/menu"
    printf 'module\n' > "$launcher/src/com/android/launcher3/model/LinuxApps.kt"
    git -C "$launcher" init -q
    git -C "$launcher" add .
    git -C "$launcher" -c user.name=t -c user.email=t@localhost commit -qm upstream
    printf -- '--- a/menu\n+++ b/menu\n@@ -1 +1 @@\n-tap\n+stock\n' > "$stale/overlay/branding/launcher/screen-choice.patch"
    printf -- '--- a/menu\n+++ b/menu\n@@ -1 +1 @@\n-gone\n+fork\n' > "$stale/overlay/branding/launcher-fork/screen-choice.patch"
    if (patch_launcher "$stale" "$stree") 2>/dev/null; then
        die 'a stale launcher fork patch was accepted'
    fi
)
# fallback, on a git checkout, repeatable, undone before a sync, loud when stale.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    settings=$tmp/settings/packages/apps/Settings
    patches=$tmp/settingsrepo/overlay/branding/settings
    mkdir -p "$settings" "$patches"
    printf 'lineage\n' > "$settings/version.kt"
    git -C "$settings" init -q
    git -C "$settings" add .
    git -C "$settings" -c user.name=t -c user.email=t@localhost commit -qm upstream
    printf -- '--- a/version.kt\n+++ b/version.kt\n@@ -1 +1 @@\n-lineage\n+release\n' > "$patches/about-version.patch"
    patch_settings "$tmp/settingsrepo" "$tmp/settings"
    patch_settings "$tmp/settingsrepo" "$tmp/settings"
    [ "$(cat "$settings/version.kt")" = release ] || die 'the Settings patch was not applied'
    restore_settings "$tmp/settings"
    [ -z "$(git -C "$settings" status --porcelain)" ] || die 'restore_settings left changes behind'
    printf -- '--- a/version.kt\n+++ b/version.kt\n@@ -1 +1 @@\n-other\n+release\n' > "$patches/about-version.patch"
    if (patch_settings "$tmp/settingsrepo" "$tmp/settings") 2>/dev/null; then die 'a stale Settings patch was accepted'; fi
    has "$root/scripts/in-container.sh" 'restore_settings /tree' 'sync restores Settings'
    has "$root/scripts/in-container.sh" 'patch_settings /astraloid /tree' 'build patches Settings'
)
about=$b/settings/about-version.patch
[ -s "$about" ] || die 'the Settings about-version patch is missing'
[ "$(tail -c 1 "$about" | od -An -tx1 | tr -d ' \n')" = 0a ] \
    || die 'the Settings patch has no final newline'
has "$about" 'ro.astraloid.release' 'about-version.patch (the release property)'
has "$about" 'KEY_LINEAGE_VERSION_PROP' 'about-version.patch (the build string stays the fallback)'
# The Kotlin file declares LINEAGE_VERSION_PROPERTY, not the Java class's KEY_LINEAGE_VERSION_PROP:
# the fallback call with the wrong name compiled nowhere and failed ROM run 50442698251.
has "$about" 'SystemProperties.get(LINEAGE_VERSION_PROPERTY,' 'about-version.patch (Kotlin fallback constant)'
if grep -Fq -- 'SystemProperties.get(LINEAGE_VERSION_PROP,' "$about"; then
    die 'about-version.patch: the Kotlin half calls the Java-only KEY_LINEAGE_VERSION_PROP'
fi

# Boot animation refresh: the generated copy of upstream is dropped when ours changed, kept otherwise.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    has "$root/scripts/in-container.sh" 'refresh_bootanimation /astraloid /tree' 'in-container.sh'
    anim=$tmp/anim
    gen=$anim/tree/out/soong/.intermediates/vendor/lineage/bootanimation/gen
    mkdir -p "$anim/repo/overlay/branding" "$gen"
    printf 'first\n' > "$anim/repo/overlay/branding/bootanimation.zip"
    printf 'old\n' > "$gen/bootanimation.zip"
    refresh_bootanimation "$anim/repo" "$anim/tree"
    [ ! -e "$gen/bootanimation.zip" ] || die 'the generated animation survived a first build'
    mkdir -p "$gen"
    printf 'kept\n' > "$gen/bootanimation.zip"
    refresh_bootanimation "$anim/repo" "$anim/tree"
    [ "$(cat "$gen/bootanimation.zip")" = kept ] || die 'an unchanged animation was regenerated'
    printf 'second\n' > "$anim/repo/overlay/branding/bootanimation.zip"
    refresh_bootanimation "$anim/repo" "$anim/tree"
    [ ! -e "$gen/bootanimation.zip" ] || die 'a changed animation did not invalidate the generated copy'
    rm "$anim/repo/overlay/branding/bootanimation.zip"
    if (refresh_bootanimation "$anim/repo" "$anim/tree") 2>/dev/null; then die 'a missing animation was accepted'; fi
)

# Framework patches: every patch of overlay/branding/framework is applied in sorted order on a
# git checkout, repeatable, undone before a sync, loud when stale, and the restore touches only
# the files the patches write.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    wm=services/core/java/com/android/server/wm
    base=$tmp/framework/frameworks/base
    patches=$tmp/frameworkrepo/overlay/branding/framework
    mkdir -p "$base/$wm" "$patches"
    printf 'left\n' > "$base/$wm/WallpaperController.java"
    printf 'three\n' > "$base/$wm/DisplayPolicy.java"
    printf 'untouched\n' > "$base/$wm/Task.java"
    git -C "$base" init -q
    git -C "$base" add .
    git -C "$base" -c user.name=t -c user.email=t@localhost commit -qm upstream
    printf -- '--- a/%s/WallpaperController.java\n+++ b/%s/WallpaperController.java\n@@ -1 +1 @@\n-left\n+centre\n' "$wm" "$wm" \
        > "$patches/wallpaper-offset.patch"
    printf -- '--- a/%s/DisplayPolicy.java\n+++ b/%s/DisplayPolicy.java\n@@ -1 +1 @@\n-three\n+gesture\n' "$wm" "$wm" \
        > "$patches/zz-second.patch"
    patch_framework "$tmp/frameworkrepo" "$tmp/framework"
    patch_framework "$tmp/frameworkrepo" "$tmp/framework"
    [ "$(cat "$base/$wm/WallpaperController.java")" = centre ] || die 'the wallpaper offset patch was not applied'
    [ "$(cat "$base/$wm/DisplayPolicy.java")" = gesture ] || die 'a second framework patch was not applied'
    printf 'local\n' > "$base/$wm/Task.java"
    restore_framework "$tmp/frameworkrepo" "$tmp/framework"
    [ "$(cat "$base/$wm/WallpaperController.java")" = left ] || die 'restore_framework kept the wallpaper offset patch'
    [ "$(cat "$base/$wm/DisplayPolicy.java")" = three ] || die 'restore_framework kept a second framework patch'
    [ "$(cat "$base/$wm/Task.java")" = local ] || die 'restore_framework discarded a file no patch writes'
    # The receipt of the apply records an older revision: its dropped leftover is undone,
    # the edit of another patch source (the module) is kept, also once the receipt exists.
    printf 'old\n' > "$base/$wm/OldView.java"
    git -C "$base" add "$wm/OldView.java"
    git -C "$base" -c user.name=t -c user.email=t@localhost commit -qm upstream-old
    printf -- '--- a/%s/OldView.java\n+++ b/%s/OldView.java\n@@ -1 +1 @@\n-old\n+stale\n' "$wm" "$wm" \
        > "$patches/aa-old.patch"
    patch_framework "$tmp/frameworkrepo" "$tmp/framework"
    rm "$patches/aa-old.patch"
    printf 'module\n' > "$base/$wm/Task.java"
    restore_framework "$tmp/frameworkrepo" "$tmp/framework"
    [ "$(cat "$base/$wm/OldView.java")" = old ] || die 'restore_framework kept a leftover of a dropped patch'
    [ "$(cat "$base/$wm/Task.java")" = module ] || die 'restore_framework dropped another patch source'
    printf -- '--- a/%s/DisplayPolicy.java\n+++ b/%s/DisplayPolicy.java\n@@ -1 +1 @@\n-other\n+gesture\n' "$wm" "$wm" \
        > "$patches/zz-second.patch"
    if (patch_framework "$tmp/frameworkrepo" "$tmp/framework") 2>/dev/null; then die 'a stale framework patch was accepted'; fi
    has "$root/scripts/in-container.sh" 'restore_framework /astraloid /tree' 'sync restores the framework patches'
    has "$root/scripts/in-container.sh" 'patch_framework /astraloid /tree' 'build patches the framework'
    has "$b/framework/wallpaper-offset.patch" '!mDisplayContent.isDefaultDisplay ? 0.5f' 'centred on a secondary display'
)


# Panel dim ratio (tk-515538): DisplayDimModifier computes the dim level from absolute
# config values only, so the bottom panel working under that level barely changes
# (measured: top 0.5098 -> 0.05, bottom 0.0835 -> only 0.0435). The framework patch adds
# a dim ratio resource and caps the dim level at that fraction of each panel's own
# brightness. The patched modifier is compiled with the tree javac against test stubs
# and run with the measured panel values, and the patch must apply on the synced tree
# HEAD when present, read-only.
(
    patch=$b/framework/dim-panel-ratio.patch
    pkg=$root/tests/branding/clamper
    clamper=services/core/java/com/android/server/display/brightness/clamper
    res=core/res/res/values
    has "$patch" 'config_screenBrightnessDimRatioFloat' 'dim ratio resource'
    has "$patch" 'name="config_screenBrightnessDimRatioFloat" format="float" type="dimen"' 'dim ratio resource item'
    has "$patch" '<java-symbol type="dimen" name="config_screenBrightnessDimRatioFloat" />' 'dim ratio java symbol'
    has "$patch" 'currentBrightness * mScreenBrightnessDimRatio' 'the dim level is capped by the ratio'
    [ -d "$pkg" ] || die 'the dim ratio contract fixtures are missing'
    astraloid_home=${ASTRALOID_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/astraloid}
    tree=$astraloid_home/tree
    fb=$tree/frameworks/base
    jdk=$tree/prebuilts/jdk/jdk21/linux-x86/bin
    if [ ! -x "$jdk/javac" ] || [ ! -f "$fb/$clamper/DisplayDimModifier.java" ]; then
        printf 'framework sources absent: the dim ratio contract test was not replayed\n'
    else
        rm -rf "$tmp/dim-ratio"
        dim=$tmp/dim-ratio
        mkdir -p "$dim/fwrepo/$res" "$dim/fwrepo/$clamper" "$dim/classes"
        cp "$fb/$res/config.xml" "$fb/$res/symbols.xml"\
            "$dim/fwrepo/$res/"
        cp "$fb/$clamper/DisplayDimModifier.java" "$dim/fwrepo/$clamper/"
        git -C "$dim/fwrepo" init -q
        git -C "$dim/fwrepo" add .
        git -C "$dim/fwrepo" apply "$patch" \
            || die 'the dim ratio patch does not apply to the tree excerpt'
        ratio=$(grep -F 'name="config_screenBrightnessDimRatioFloat"' "$dim/fwrepo/$res/config.xml" \
            | head -n 1 | sed 's/^.*>\([^<]*\)<.*$/\1/')
        case $ratio in '' | *[!0-9.]*) die "the dim ratio resource does not parse: $ratio";; esac
        mapfile -t fixtures < <(find "$pkg" -name '*.java' | sort)
        "$jdk/javac" -d "$dim/classes" "${fixtures[@]}" \
            "$dim/fwrepo/$clamper/DisplayDimModifier.java" \
            || die 'the patched DisplayDimModifier does not compile with the tree javac'
        "$jdk/java" -cp "$dim/classes" com.android.server.display.brightness.clamper.DimRatioTest "$ratio" \
            || die 'the dim ratio contract failed on the measured panel values'
        # The build runs patch_framework over the synced tree: a patch that no longer
        # applies there stops the build. Reject it here, read-only, without touching the tree.
        git -C "$tree/frameworks/base" apply --check "$patch" \
            || die 'the dim panel ratio patch no longer applies: regenerate it from the synced tree'
    fi
)
# Gesture navigation on the bottom panel: the launcher stops forcing 3-button navigation there.
# A built-in display follows the device interaction mode; an external one keeps 3 buttons.
launcher_patch=$b/launcher/navigation-mode-secondary-display.patch
[ -f "$launcher_patch" ] || die 'the navigation mode launcher patch is missing'
has "$launcher_patch" 'display.getType() != Display.TYPE_INTERNAL' 'external displays keep 3-button nav'
has "$launcher_patch" 'return DisplayController.getNavigationMode(this);' 'the taskbar follows the device mode'
! grep -qE '^\+[[:space:]]+return NavigationMode\.THREE_BUTTONS;' "$launcher_patch" \
    || die 'the launcher patch still forces 3-button navigation somewhere'
# The bottom panel is a touch screen (tk-e798bc): a built-in secondary display gets no taskbar,
# so no navigation button and no inset, and no swipe-up monitor, so no system gesture.
# External displays keep the upstream behaviour.
nogesture_patch=$b/launcher/no-gesture-secondary-display.patch
[ -f "$nogesture_patch" ] || die 'the no-gesture launcher patch is missing'
has "$nogesture_patch" '+        if (displayId != mPrimaryDisplayId && display.getType() == Display.TYPE_INTERNAL) {' 'no taskbar on a built-in secondary display'
has "$nogesture_patch" '+                mDisplayModelFactory.newModel(mUiCoroutineDispatcher, this::createInputResource);' 'the swipe-up monitor is filtered'
has "$nogesture_patch" '+                && display.getType() == Display.TYPE_INTERNAL) {' 'no monitor on a built-in secondary display'
if grep -qE '^\+.*(getDisplayId\(\)|displayId) *[=!]= *[0-9]' "$nogesture_patch"; then
    die 'no display id may be written in the launcher patch'
fi
# A built-in secondary panel gets no back gesture handler either, desktop capable or not.
edge_patch=$b/framework/edge-back-internal-display.patch
has "$edge_patch" '+                if (isBuiltInSecondaryDisplay(display)) {' 'no back handler on a display added later'
has "$edge_patch" '+                    if (isBuiltInSecondaryDisplay(display)) {' 'no back handler on a display present at start'
has "$edge_patch" '+                && display.getType() == Display.TYPE_INTERNAL;' 'external displays keep the back gesture'
# The wizard and Settings offer the zones SettingsLib lists, upstream without Paris.
timezone_patch=$b/framework/timezone-paris.patch
has "$timezone_patch" '+    <timezone id="Europe/Paris" display_label="Paris"></timezone>' 'Paris is offered as a time zone'

for patch in "$launcher_patch" "$nogesture_patch" "$b/framework/edge-back-internal-display.patch" "$timezone_patch"; do
    [ "$(tail -c 1 "$patch" | wc -l)" = 1 ] || die "$patch has no final newline"
done

# The synced tree, when this host has one: each new patch must apply to the HEAD revision of
# the files it touches, read without touching the worktree.
check_patch_head() { # <repository> <patch>
    local repo=$1 patch=$2 path head
    [ -e "$repo/.git" ] || return 0
    head=$tmp/head-$(basename "$patch" .patch)
    rm -rf "$head"
    mkdir -p "$head"
    git -C "$head" init -q
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        mkdir -p "$head/$(dirname "$path")"
        if git -C "$repo" cat-file -e "HEAD:$path" 2>/dev/null; then
            git -C "$repo" show "HEAD:$path" > "$head/$path" \
                || die "cannot read $path from the synced tree"
        else
            # Only a file the patch creates may be missing: one that upstream starts to
            # ship is copied above, and the creation then fails to apply.
            grep -Fxq -- "+++ b/$path" < <(grep -A1 -Fx -- '--- /dev/null' "$patch") \
                || die "$path is missing from the synced tree"
            rm -f "$head/$path"
        fi
    done < <(patch_targets "$patch")
    git -C "$head" apply --check "$patch" \
        || die "the patch $patch no longer applies to the synced tree: regenerate it"
}
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
check_patch_head "$tree/packages/apps/Launcher3" "$launcher_patch"
check_patch_head "$tree/packages/apps/Launcher3" "$nogesture_patch"
check_patch_head "$tree/frameworks/base" "$b/framework/edge-back-internal-display.patch"
check_patch_head "$tree/frameworks/base" "$timezone_patch"
check_patch_head "$tree/packages/apps/Settings" "$about"
for id in launch_on_top_screen launch_on_bottom_screen; do
    grep -q "^+.*<string name=\"$id\">" "$b/launcher/screen-choice.patch" || die "missing launcher label: $id"
done
# The bottom panel wears Android's own status bar at all times (owner): its launcher hides
# the navigation bars only, or the assistant falls back to its own clock and battery.
p=$b/launcher/secondary-status-bar.patch
[ -f "$p" ] || die 'the bottom launcher patch that keeps the Android status bar is missing'
has "$p" '+        controller.hide(WindowInsets.Type.navigationBars());' 'secondary-status-bar.patch'
has "$p" '-        controller.hide(WindowInsets.Type.systemBars());' 'secondary-status-bar.patch'

# The tap path decides the screen of a plain launch: the patch must not touch it.
! grep -q 'views/ActivityContext' "$b/launcher/screen-choice.patch" || die 'the launcher patch must not force launch targets'
# The Updater app (tk-2645e6): a static overlay on org.lineageos.updater carrying the Astraloid
# palette, the mark of the update card, the launcher icon and every LineageOS string the user
# can read, plus the build-time patch that gives the app the release text and its own version.
u=$b/updater
overlay_patch=$root/overlay/updater/updater.patch
has "$b/product.mk" 'AstraloidUpdaterOverlay' 'product fragment'
has "$u/Android.bp" 'name: "AstraloidUpdaterOverlay"' 'updater Android.bp'
has "$u/Android.bp" 'system_ext_specific: true' 'updater Android.bp (same partition as the app)'
python3 -I - "$u" "$root/scripts/wizard-colors.py" <<'PY'
import re
import sys
import xml.etree.ElementTree as ET

A = "{http://schemas.android.com/apk/res/android}"
u, wizard = sys.argv[1:]
root = ET.parse(u + "/AndroidManifest.xml").getroot()
assert root.get("package") == "org.astraloid.overlay.updater", root.get("package")
(overlay,) = root.findall("overlay")
assert overlay.get(A + "targetPackage") == "org.lineageos.updater", overlay.get(A + "targetPackage")
assert overlay.get(A + "isStatic") == "true"
assert int(overlay.get(A + "priority")) >= 300, overlay.get(A + "priority")

# One source of truth for the brand: the midnight blue and the logo yellow of the recovery
# branding and the setup wizard, not a copy of them.
text = open(wizard, encoding="utf-8").read()
blue = re.search(r'^BLUE = "(#[0-9A-F]{6})"', text, re.M).group(1)
yellow = re.search(r'^YELLOW = "(#[0-9A-F]{6})"', text, re.M).group(1)


def rgb(value):
    return tuple(int(value[i:i + 2], 16) for i in (1, 3, 5))


def luminance(value):
    def channel(c):
        c /= 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (channel(c) for c in rgb(value))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


config = ET.parse(u + "/res/values/config.xml").getroot()
colors = {c.get("name"): "".join(c.itertext()).strip() for c in config.findall("color")}
assert colors["brand_primary"] == blue, colors["brand_primary"]
assert colors["brand_sheen"] == yellow, colors["brand_sheen"]
assert colors["on_brand_surface"] == "#FFFFFF", colors["on_brand_surface"]
# The pattern is the card's lighter tint of the primary, never a foreign hue.
primary, pattern = rgb(colors["brand_primary"]), rgb(colors["brand_pattern"])
assert all(lo < hi < 255 for lo, hi in zip(primary, pattern)), colors["brand_pattern"]
# White on the card stays readable (WCAG AA for normal text needs 4.5:1).
contrast = (1.05) / (luminance(colors["brand_primary"]) + 0.05)
assert contrast >= 4.5, contrast

# Every user-visible LineageOS string of the app is replaced, and no other host is introduced.
strings = {s.get("name"): "".join(s.itertext()).strip()
           for s in ET.parse(u + "/res/values/strings.xml").getroot().findall("string")}
expected = {"brand_name", "header_build_version", "list_build_version",
            "list_build_version_date", "export_path", "header_download_url",
            "report_issue_url", "menu_changelog_url", "updater_server_url",
            "blocked_update_info_url"}
assert set(strings) == expected, sorted(set(strings) ^ expected)
shown = dict(strings)
shown.update({s.get("name"): "".join(s.itertext()).strip() for s in config.findall("string")})
for name, value in shown.items():
    assert "Lineage" not in value, "%s still names LineageOS: %s" % (name, value)
    for url in re.findall(r"https?://[^\s<\"]+", value):
        assert url.startswith(("https://github.com/AstralEmu/Astraloid",
                               "https://astralemu.github.io/Astraloid")), (name, url)
assert strings["brand_name"] == "Astraloid"
PY
# The mark the card scales is the converter's output, in the aspect UpdaterCard computes.
python3 -I "$root/scripts/svg-to-vector.py" --plain --pad-width 2.5 "$b/logo_gris.svg" "$tmp/mark.xml"
cmp "$tmp/mark.xml" "$u/res/drawable/lineage_mark_tight.xml" \
    || die "overlay/branding/updater/res/drawable/lineage_mark_tight.xml is stale: run scripts/svg-to-vector.py --plain --pad-width 2.5"
python3 -I - "$u/res/drawable/lineage_mark_tight.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

A = "{http://schemas.android.com/apk/res/android}"
root = ET.parse(sys.argv[1]).getroot()
width = float(root.get(A + "width").removesuffix("dp"))
height = float(root.get(A + "height").removesuffix("dp"))
assert abs(width / height - 2.5) < 1e-9, (width, height)
PY
# The launcher icon is the Astraloid one, and its ground is the one of the other Astraloid app.
python3 -I "$root/scripts/svg-to-vector.py" "$b/logo_couleur.svg" "$tmp/updater-foreground.xml"
cmp "$tmp/updater-foreground.xml" "$u/res/drawable/ic_launcher_foreground.xml" \
    || die "the Updater launcher icon is stale: run scripts/svg-to-vector.py"
python3 -I - "$app/res/drawable/ic_launcher_background.xml" "$u/res/drawable/ic_launcher_background.xml" <<'PY'
import re
import sys

# The same icon ground as the other Astraloid app: one flat rectangle of its dark colour.
colours = []
for path in sys.argv[1:]:
    text = open(path, encoding="utf-8").read()
    found = re.findall(r'fillColor="(#[0-9A-Fa-f]{6})"|<solid android:color="(#[0-9A-Fa-f]{6})"', text)
    colours.append({a or b for a, b in found})
    assert "rectangle" in text or "rect" in text or "h108" in text, path
assert colours[0] == colours[1] and len(colours[0]) == 1, colours
PY

# The build-time patch: a real diff, undone before a sync like the framework's, applied by the build.
[ -s "$overlay_patch" ] || die "overlay/updater/updater.patch is missing"
# Room writes the schema of a new database version into the sources during the build; the
# patch carries it, so restore_updater removes it before a sync.
db_version=$(sed -n 's/^+@Database(.*version = \([0-9]*\),.*/\1/p' "$overlay_patch")
[ -n "$db_version" ] || die "the Updater patch no longer bumps the database version"
has "$overlay_patch" "+++ b/schemas/org.lineageos.updater.data.source.local.UpdatesDatabase/$db_version.json" 'the Updater patch (Room schema)'
[ "$(head -n 1 "$overlay_patch")" = "diff --git a/app/src/main/java/org/lineageos/updater/data/Update.kt b/app/src/main/java/org/lineageos/updater/data/Update.kt" ] \
    || die "overlay/updater/updater.patch is not a git diff of the Updater sources"
[ "$(tail -c 1 "$overlay_patch" | wc -l)" = 1 ] || die "overlay/updater/updater.patch has no final newline"
for want in 'patch_updater /astraloid /tree' 'restore_updater /astraloid /tree'; do
    grep -Fq "$want" "$root/scripts/in-container.sh" || die "in-container.sh does not call $want"
done
has "$root/scripts/lib.sh" 'overlay/updater/*.patch' 'scripts/lib.sh (restore_updater)'
has "$overlay_patch" '@SerialName("description") val description: String?' 'the feed description is read'
has "$overlay_patch" 'val PROP_RELEASE = "ro.astraloid.release"' 'the shown version comes from ro.astraloid.release'
has "$overlay_patch" 'R.string.list_build_version_branded' 'the update label is built from brand_name'
# ro.lineage.build.version stays the platform version: the patch never removes or renames it,
# the shown value falls back to it, and the SDK-level checks of InstallUtils are untouched.
! grep -Eq '^-.*ro\.lineage\.build\.version' "$overlay_patch" \
    || die "the patch must not remove or rename ro.lineage.build.version"
grep -q 'PROP_BUILD_VERSION = "ro.lineage.build.version"' "$overlay_patch" \
    || die "the patch must keep reading ro.lineage.build.version as the deviceInfo fallback"
! grep -Eq '^[-+].*(isMajorUpdateAllowed|osSdkLevel <|sdkLevel)' "$overlay_patch" \
    || die "the patch must not touch the SDK-level install checks"
check_patch_head "$tree/packages/apps/Updater" "$overlay_patch"

# The synced app, when this host has it: every user-visible LineageOS string of its default
# resources must be covered by the overlay, so an upstream release that adds one fails here.
if [ -d "$tree/packages/apps/Updater/app/src/main/res" ]; then
    python3 -I - "$tree/packages/apps/Updater/app/src/main/res" "$u" <<'PY'
import sys
import xml.etree.ElementTree as ET

res, overlay = sys.argv[1:]


def shown(path):
    out = {}
    for kind in ("string", "color"):
        for node in ET.parse(path).getroot().findall(kind):
            out[node.get("name")] = "".join(node.itertext())
    return out


target = shown(res + "/values/strings.xml")
target.update(shown(res + "/values/config.xml"))
covered = set(shown(overlay + "/res/values/strings.xml")) | set(
    shown(overlay + "/res/values/config.xml"))
left = sorted(n for n, v in target.items() if "LineageOS" in v and n not in covered)
assert not left, "user-visible LineageOS strings the overlay leaves: %s" % left
PY
fi

printf 'branding: ok\n'
