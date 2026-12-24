#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the built-image check (L26): every overlay module's installed
# file must be present at the path its Android.bp derives, the branded boot
# animation must have replaced the upstream one, and the overlay property must
# be in the product configuration. A fixture tree stands in for a real build.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/image.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
expect_failure() { # <label> <expected message> <command...>
    local label=$1 want=$2 out rc
    shift 2
    set +e
    out=$("$@" 2>&1)
    rc=$?
    set -e
    (( rc != 0 )) || die "$label: expected a failure"
    [[ $out == *"$want"* ]] || die "$label: missing '$want' in: $out"
}

fixture=$tmp/repo
mkdir -p "$fixture/scripts" "$fixture/overlay/widget/configs" "$fixture/overlay/branding"
cp "$root/scripts/lib.sh" "$root/scripts/module-info.py" "$root/scripts/check-product.sh" "$root/scripts/wizard-colors.py" "$fixture/scripts/"
cat > "$fixture/overlay/widget/Android.bp" <<'BP'
// SPDX-License-Identifier: MPL-2.0
prebuilt_etc {
    name: "widget",
    src: "configs/widget.conf",
    filename: "widget.conf",
    system_ext_specific: true,
}
BP
printf 'key=value\n' > "$fixture/overlay/widget/configs/widget.conf"
mkdir -p "$fixture/overlay/defaults"
cat > "$fixture/overlay/defaults/Android.bp" <<'BP'
// SPDX-License-Identifier: MPL-2.0
runtime_resource_overlay {
    name: "AstraloidDefaultsOverlay",
    vendor: true,
}
BP
printf 'animation\n' > "$fixture/overlay/branding/bootanimation.zip"
check=$fixture/scripts/check-product.sh

built=$tmp/out
mkdir -p "$built/system_ext/etc" "$built/product/media" "$built/product/etc"
cp "$fixture/overlay/widget/configs/widget.conf" "$built/system_ext/etc/widget.conf"
cp "$fixture/overlay/branding/bootanimation.zip" "$built/product/media/bootanimation.zip"
printf 'ro.astraloid.version=test\n' > "$built/product/etc/build.prop"
# The launcher the image carries: the regular Launcher3QuickStep (the Go variants
# crash loop, see the launcher cases below).
mkdir -p "$built/system_ext/priv-app/Launcher3QuickStep"
printf 'apk\n' > "$built/system_ext/priv-app/Launcher3QuickStep/Launcher3QuickStep.apk"
mkdir -p "$fixture/overlay/branding/recovery/res-xxhdpi" "$built/recovery/root/res/images"
printf 'logo\n' > "$fixture/overlay/branding/recovery/res-xxhdpi/logo_image.png"
cp "$fixture/overlay/branding/recovery/res-xxhdpi/logo_image.png" "$built/recovery/root/res/images/logo_image.png"
for image in boot dtbo vbmeta vendor_boot recovery; do printf 'image\n' > "$built/$image.img"; done

# Setup wizard colours: the stand-in aapt2 prints the "APK" it is given.
mkdir -p "$fixture/overlay/branding/setupwizard" "$built/system/framework" \
    "$built/system_ext/priv-app/LineageSetupWizard" "$built/system_ext/overlay"
cat > "$tmp/aapt2" <<'SH'
#!/bin/sh
cat "$3"
SH
chmod +x "$tmp/aapt2"
export AAPT2=$tmp/aapt2
# Signing stand-in: the certificate of an APK stands for its file contents here.
cat > "$tmp/apksigner" <<'SH'
#!/bin/sh
printf 'V3.0 Signer: certificate SHA-256 digest: %s\n' "$(sha256sum "$3" | cut -d' ' -f1)"
SH
chmod +x "$tmp/apksigner"
export APKSIGNER=$tmp/apksigner
printf '    resource 0x01060060 color/system_primary_light\n' > "$built/system/framework/framework-res.apk"
printf '    resource 0x7f060001 color/accent\n      () @0x01060060\n    resource 0x7f060002 color/brand\n      () #ff167c80\n' \
    > "$built/system_ext/priv-app/LineageSetupWizard/LineageSetupWizard.apk"
wizard_overlay=$built/system_ext/overlay/AstraloidSetupWizardOverlay.apk
printf '    resource 0x7f010001 color/brand\n      () #ff3d56c4\n' > "$wizard_overlay"
# The built framework overlay: the first-boot palette seed has to be ours.
defaults_overlay=$built/vendor/overlay/AstraloidDefaultsOverlay.apk
mkdir -p "${defaults_overlay%/*}"
printf '    resource 0x7f010000 array/theming_defaults\n      () (array) size=1\n        ["*|TONAL_SPOT|home_wallpaper"]\n' \
    > "$defaults_overlay"
# The sources of the wizard: one fixed colour of the upstream brand, replaced by the overlay.
export TREE=$tmp/tree
mkdir -p "$TREE/packages/apps/SetupWizard/app/src/main/res/values" "$fixture/overlay/branding/setupwizard/res/values"
printf '<resources><color name="brand">#167C80</color></resources>\n' \
    > "$TREE/packages/apps/SetupWizard/app/src/main/res/values/colors.xml"
printf '<resources><color name="brand">#3D56C4</color></resources>\n' \
    > "$fixture/overlay/branding/setupwizard/res/values/colors.xml"

"$check" "$built" "$fixture" >/dev/null || die "a complete image was rejected"

cp "$wizard_overlay" "$tmp/overlay.apk"
: > "$wizard_overlay"
expect_failure "wizard brand colour left" "is a fixed colour of the upstream brand" "$check" "$built" "$fixture"
printf '    resource 0x7f010001 color/accent\n      () #ff3d56c4\n' > "$wizard_overlay"
expect_failure "wallpaper colour frozen" "freezes a wallpaper colour" "$check" "$built" "$fixture"
cp "$tmp/overlay.apk" "$wizard_overlay"
cp "$fixture/overlay/branding/setupwizard/res/values/colors.xml" "$tmp/brand.xml"
printf '<resources/>\n' > "$fixture/overlay/branding/setupwizard/res/values/colors.xml"
expect_failure "wizard source colour left" "brand #167C80 is left" "$check" "$built" "$fixture"
cp "$tmp/brand.xml" "$fixture/overlay/branding/setupwizard/res/values/colors.xml"

cp "$defaults_overlay" "$tmp/defaults.apk"
printf '    resource 0x7f010000 array/theming_defaults\n      () (array) size=1\n        ["*|TONAL_SPOT|#63a3ad"]\n' \
    > "$defaults_overlay"
expect_failure "lineage palette seed" "the first boot would wear the LineageOS colours" "$check" "$built" "$fixture"
cp "$tmp/defaults.apk" "$defaults_overlay"

mv "$built/system_ext/etc/widget.conf" "$tmp/kept.conf"
expect_failure "missing overlay file" "is missing from the built image" "$check" "$built" "$fixture"
mv "$tmp/kept.conf" "$built/system_ext/etc/widget.conf"

printf 'upstream animation\n' > "$built/product/media/bootanimation.zip"
expect_failure "upstream boot animation" "TARGET_BOOTANIMATION did not apply" "$check" "$built" "$fixture"
cp "$fixture/overlay/branding/bootanimation.zip" "$built/product/media/bootanimation.zip"

printf 'upstream logo\n' > "$built/recovery/root/res/images/logo_image.png"
expect_failure "upstream recovery logo" "is not the Astraloid one" "$check" "$built" "$fixture"
cp "$fixture/overlay/branding/recovery/res-xxhdpi/logo_image.png" "$built/recovery/root/res/images/logo_image.png"

mv "$built/recovery/root/res/images/logo_image.png" "$tmp/logo.png"
expect_failure "recovery logo missing" "the build installed no Astraloid recovery picture" "$check" "$built" "$fixture"
mv "$tmp/logo.png" "$built/recovery/root/res/images/logo_image.png"

rm "$built/recovery.img"
expect_failure "recovery image missing" "the build produced no recovery.img" "$check" "$built" "$fixture"
printf 'image\n' > "$built/recovery.img"

mv "$built/product/etc/build.prop" "$tmp/build.prop"
printf 'ro.build.type=userdebug\n' > "$built/product/etc/build.prop"
expect_failure "overlay not applied" "ro.astraloid.version is missing" "$check" "$built" "$fixture"
mv "$tmp/build.prop" "$built/product/etc/build.prop"

expect_failure "no product output" "no such product output directory" "$check" "$tmp/absent" "$fixture"

# Launcher: the Linux module stack once installed every Soong app the Launcher3 fork
# declares (ROM run 51079133014); both Go APKs carry overrides: [Launcher3QuickStep], so
# the Go launcher took its place on the image and HOME crash looped: the Go
# device_profiles.xml holds only the 4x4 "Go Device" grid while the launcher rewrites
# pref_fixed_landscape_mode from the LineageOS overlay default (tk-56d5fd, console
# 156ea02). No Go APK may reach system_ext/priv-app of an image again.
mkdir -p "$built/system_ext/priv-app/Launcher3QuickStepGo"
printf 'apk\n' > "$built/system_ext/priv-app/Launcher3QuickStepGo/Launcher3QuickStepGo.apk"
expect_failure "go quickstep installed" "the Go launcher replaced the regular Launcher3QuickStep" \
    "$check" "$built" "$fixture"
rm -rf "$built/system_ext/priv-app/Launcher3QuickStepGo"
mkdir -p "$built/system_ext/priv-app/Launcher3Go"
printf 'apk\n' > "$built/system_ext/priv-app/Launcher3Go/Launcher3Go.apk"
expect_failure "launcher3 go installed" "the Go launcher replaced the regular Launcher3QuickStep" \
    "$check" "$built" "$fixture"
rm -rf "$built/system_ext/priv-app/Launcher3Go"
mv "$built/system_ext/priv-app/Launcher3QuickStep/Launcher3QuickStep.apk" "$tmp/kept.launcher"
expect_failure "regular launcher missing" "the image has no regular launcher" "$check" "$built" "$fixture"
mv "$tmp/kept.launcher" "$built/system_ext/priv-app/Launcher3QuickStep/Launcher3QuickStep.apk"

# The module list comes from the overlay, not from a list in the script.
cat > "$fixture/overlay/widget/Android.bp" <<'BP'
// SPDX-License-Identifier: MPL-2.0
prebuilt_etc {
    name: "widget",
    src: "configs/widget.conf",
    filename: "widget.conf",
    system_ext_specific: true,
}
prebuilt_etc {
    name: "second",
    src: "configs/widget.conf",
    filename: "second.conf",
    system_ext_specific: true,
}
BP
expect_failure "new module uncovered" "second: /system_ext/etc/second.conf is missing" "$check" "$built" "$fixture"
printf 'second\n' > "$built/system_ext/etc/second.conf"
grep -q '^image: 3 overlay files present' <<< "$("$check" "$built" "$fixture")" \
    || die "the check does not count the newly declared file"

# Signing: an overlay APK the build signs must carry the framework certificate. A tree reused
# with another key set installs the APK it already had, and every signature-only permission of
# that app is then denied at boot (Thor Assistant, console 156ea02, 2026-12-17).
mkdir -p "$fixture/overlay/signed" "$built/system/app/Signed"
cat > "$fixture/overlay/signed/Android.bp" <<'BP'
// SPDX-License-Identifier: MPL-2.0
android_app {
    name: "Signed",
    certificate: "platform",
}
BP
cp "$built/system/framework/framework-res.apk" "$built/system/app/Signed/Signed.apk"
grep -q '^image: 1 overlay APKs carry the framework certificate' <<< "$("$check" "$built" "$fixture")" \
    || die "the check does not verify the certificate of a signed overlay APK"
printf 'signed with another key set\n' > "$built/system/app/Signed/Signed.apk"
expect_failure "foreign signing key" "not with the framework certificate" "$check" "$built" "$fixture"
cp "$built/system/framework/framework-res.apk" "$built/system/app/Signed/Signed.apk"

# apksigner is a script that runs `java` from PATH, and the check runs on the runner, outside the
# build container: the JDK of the tree must be the one it finds.
deep=$tmp/synced/out/target/product/device
jdk=$tmp/synced/prebuilts/jdk/jdk21/linux-x86/bin
mkdir -p "${deep%/*}" "$jdk"
cp -R "$built" "$deep"
printf '#!/bin/sh\n' > "$jdk/java"
chmod +x "$jdk/java"
cat > "$tmp/apksigner-java" <<'SH'
#!/bin/sh
case $(command -v java) in
    */prebuilts/jdk/*) ;;
    *) echo 'java: not the JDK of the tree' >&2; exit 127 ;;
esac
java -version >/dev/null 2>&1 || {
    echo 'java: cannot start' >&2
    exit 127
}
printf 'V3.0 Signer: certificate SHA-256 digest: %s\n' "$(sha256sum "$3" | cut -d' ' -f1)"
SH
chmod +x "$tmp/apksigner-java"
APKSIGNER=$tmp/apksigner-java "$check" "$deep" "$fixture" >/dev/null \
    || die "the certificate check does not run apksigner with the JDK of the tree"

# The newest JDK prebuilt is tried first; one that cannot start is skipped and named. A stale
# tree carries a launcher whose lib directory is missing, which is exactly what run 50352785931
# printed; the stub below prints that message and fails the way the loader does.
broken=$tmp/synced/prebuilts/jdk/jdk25/linux-x86/bin
mkdir -p "$broken"
cat > "$broken/java" <<'SH'
#!/bin/sh
echo 'java: error while loading shared libraries: libjli.so: cannot open shared object file: No such file or directory' >&2
exit 127
SH
chmod +x "$broken/java"
APKSIGNER=$tmp/apksigner-java "$check" "$deep" "$fixture" >/dev/null 2>"$tmp/skip.log" \
    || die "a prebuilt JDK that cannot start stops the check instead of being skipped"
grep -q 'skipping the JDK prebuilt .*/jdk25/.*libjli.so' "$tmp/skip.log" \
    || die "the skipped JDK prebuilt is not named: $(cat "$tmp/skip.log")"
expect_failure "unusable APKSIGNER_JAVA" "APKSIGNER_JAVA cannot start" \
    env APKSIGNER="$tmp/apksigner-java" APKSIGNER_JAVA="$broken/java" "$check" "$deep" "$fixture"
rm -rf "$tmp/synced/prebuilts/jdk/jdk25"

# A runner without java and without the tree JDK stops the check with a reason, never with a
# silent "no certificate" (run 50168082972: exit 127, no output at all).
minbin=$tmp/minbin
mkdir -p "$minbin"
for tool in bash sh env dirname basename sed sort tail head cut tr wc sha256sum awk grep find cat python3; do
    command -v "$tool" >/dev/null && ln -sf "$(command -v "$tool")" "$minbin/$tool"
done
expect_failure "no java anywhere" "apksigner needs a java" \
    env PATH="$minbin" APKSIGNER="$tmp/apksigner-java" "$check" "$built" "$fixture"
expect_failure "unusable APKSIGNER_JAVA" "APKSIGNER_JAVA is not an executable" \
    env APKSIGNER_JAVA="$tmp/absent-java" "$check" "$built" "$fixture"

# A failing apksigner is reported with its own message: no stderr to /dev/null.
cat > "$tmp/apksigner-broken" <<'SH'
#!/bin/sh
echo 'java: not found' >&2
exit 127
SH
chmod +x "$tmp/apksigner-broken"
expect_failure "apksigner reports its failure" "apksigner cannot read" \
    env APKSIGNER="$tmp/apksigner-broken" "$check" "$built" "$fixture"

# The check runs in the build container: the runner host has no usable java (run 50193126592:
# "libjli.so: cannot open shared object file"). No signing key is mounted and nothing is built.
cat > "$tmp/engine" <<'SH'
#!/bin/sh
case $1 in
    --version) echo 'podman version 0' ;;
    run) printf '%s\n' "$*" >> "$ENGINE_LOG" ;;
esac
SH
chmod +x "$tmp/engine"
mkdir -p "$tmp/nokeys"
HOME="$tmp/nokeys" ENGINE_LOG="$tmp/engine.log" CONTAINER_ENGINE="$tmp/engine" \
    ASTRALOID_HOME="$tmp/check-home" ASTRALOID_MIN_DISK_GIB=0 "$root/astraloid" check >/dev/null \
    || die "./astraloid check failed without signing keys"
[ "$(wc -l < "$tmp/engine.log")" = 1 ] || die "check must run exactly one container"
grep -q '/astraloid/scripts/in-container.sh check check$' "$tmp/engine.log" \
    || die "check does not run the check phase in the container"
if grep -Eq 'lineage-priv|CCACHE_DIR' "$tmp/engine.log"; then die "check mounts the keys or the cache"; fi
grep -Fq 'check:check) do_check ;;' "$root/scripts/in-container.sh" || die "in-container.sh has no check phase"
grep -Fq './astraloid check' "$root/.github/workflows/build.yml" \
    || die "the workflow checks the image outside the build container"

echo "image tests passed"
