#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Verify a built product tree against the overlay (L26): every file an overlay
# module installs, as derived from its Android.bp by scripts/module-info.py, must
# be present at the derived path, the branded boot animation must have replaced
# the upstream one, and the launcher of the image must be the regular
# Launcher3QuickStep, never a Go variant (tk-56d5fd). Nothing derived from an
# overlay module is named by hand; the launcher paths are the only exception, and
# they are named with the comment that justifies them.
# Usage: check-product.sh <product-out-dir> [repository]
set -euo pipefail
repo_dir=$(cd "${2:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)
# shellcheck source=scripts/lib.sh
source "$repo_dir/scripts/lib.sh"

out=${1:-}
[ -n "$out" ] || die "usage: check-product.sh <product-out-dir> [repository]"
[ -d "$out" ] || die "no such product output directory: $out"

info=$repo_dir/scripts/module-info.py
modules=$(python3 "$info" "$repo_dir" --list) || die "cannot list the overlay modules"
checked=0
for module in $modules; do
    records=$(python3 "$info" "$repo_dir" "$module") \
        || die "cannot resolve the overlay module $module"
    while IFS=$'\t' read -r key _ path; do
        [ "$key" = INSTALL ] || continue
        checked=$((checked + 1))
        [ -f "$out$path" ] || die "$module: $path is missing from the built image"
    done <<< "$records"
done
(( checked > 0 )) || die "the overlay installs no file: nothing to check"

# Signing: an overlay APK that Soong signs with a certificate of the build must carry the
# certificate of the framework. A build tree reused with another key set installs the APK it
# already had, and every signature-only permission of that app is denied at boot (Thor
# Assistant, console 156ea02, 2026-12-17: "Access denied, requires:
# android.permission.CONTROL_DISPLAY_BRIGHTNESS", crash loop at every start).
apksigner=${APKSIGNER:-$out/../../../host/linux-x86/bin/apksigner}
[ -x "$apksigner" ] || die "apksigner not found at $apksigner: set APKSIGNER"
# apksigner runs `java` from PATH and this check runs outside the build container: it needs a
# JDK the runner may not have. The tree carries one, so use it; a missing JDK stops the check
# loudly instead of reading "no certificate" (exit 127 with the message swallowed, run
# 50168082972: the verify step failed six seconds in with no output at all).
# A prebuilt JDK can be incomplete: its launcher loads libjli.so from its own lib directory,
# and a stale or partly fetched one dies with "libjli.so: cannot open shared object file"
# (run 50352785931). Every candidate is started once; a broken one is named on stderr and
# skipped, so the newest JDK that actually runs is the one apksigner gets.
java_start_error() { # <java> -> prints the first line of its failure and returns that failure
    "$1" -version 2>&1 | head -n 1
}
if [ -n "${APKSIGNER_JAVA:-}" ]; then
    [ -x "$APKSIGNER_JAVA" ] || die "APKSIGNER_JAVA is not an executable: $APKSIGNER_JAVA"
    error=$(java_start_error "$APKSIGNER_JAVA") \
        || die "APKSIGNER_JAVA cannot start: $APKSIGNER_JAVA: $error"
else
    APKSIGNER_JAVA=
    rejected=
    while read -r candidate; do
        [ -x "$candidate" ] || continue
        if error=$(java_start_error "$candidate"); then
            APKSIGNER_JAVA=$candidate
            break
        fi
        printf 'warning: skipping the JDK prebuilt %s: %s\n' "$candidate" "$error" >&2
        rejected="$rejected $candidate: $error;"
    done <<< "$(printf '%s\n' "$out"/../../../../prebuilts/jdk/jdk*/linux-x86/bin/java | sort -V -r)"
    if [ -z "$APKSIGNER_JAVA" ]; then
        path_java=$(command -v java) || path_java=
        if [ -n "$path_java" ] && error=$(java_start_error "$path_java"); then
            APKSIGNER_JAVA=$path_java
        else
            die "apksigner needs a java that starts: none on PATH${path_java:+ ($path_java: $error)} and no usable prebuilts/jdk under $(cd "$out/../../../.." && pwd)${rejected:+:$rejected}"
        fi
    fi
fi
PATH=$(cd "$(dirname "$APKSIGNER_JAVA")" && pwd):$PATH
# Sets 'certificate' instead of printing it: a command substitution would swallow the failure
# of the tool and leave the caller to read an empty string as "no certificate".
certificate_of() { # <apk>
    local text
    text=$("$apksigner" verify --print-certs "$1" 2>&1) \
        || die "apksigner cannot read $1: $text"
    certificate=$(printf '%s\n' "$text" | sed -n 's/.*certificate SHA-256 digest: //p' | sort -u)
}
framework_apk=$out/system/framework/framework-res.apk
[ -f "$framework_apk" ] || die "the build produced no system/framework/framework-res.apk"
certificate_of "$framework_apk"
framework_certificate=$certificate
[ -n "$framework_certificate" ] \
    || die "cannot read the signing certificate of system/framework/framework-res.apk"
signed_apks=0
for module in $(python3 "$info" "$repo_dir" --signed); do
    found=0
    while IFS=$'\t' read -r key _ path; do
        [ "$key" = INSTALL ] || continue
        case $path in *.apk) ;; *) continue ;; esac
        found=$((found + 1))
        certificate_of "$out$path"
        got=$certificate
        [ "$got" = "$framework_certificate" ] \
            || die "$module: $path is signed with ${got:-no certificate}, not with the framework certificate $framework_certificate (a build tree reused with another key set keeps the old APK: drop out/soong/.intermediates/vendor/extra and rebuild)"
        signed_apks=$((signed_apks + 1))
    done <<< "$(python3 "$info" "$repo_dir" "$module")"
    (( found > 0 )) || die "$module carries a certificate of the build but installs no APK"
done

# Branding: the installed animation is a copy of the artwork, not the upstream one.
source_zip=$repo_dir/overlay/branding/bootanimation.zip
built_zip=$out/product/media/bootanimation.zip
[ -f "$built_zip" ] || die "the boot animation is missing from the built image"
[ "$(sha256sum -- "$built_zip" | cut -d' ' -f1)" = "$(sha256sum -- "$source_zip" | cut -d' ' -f1)" ] \
    || die "product/media/bootanimation.zip is not the Astraloid animation: TARGET_BOOTANIMATION did not apply"

# Recovery: the built ramdisk carries the Astraloid pictures, byte for byte. Only one
# density is installed, so a built picture must equal one of our versions of that name.
art=$repo_dir/overlay/branding/recovery
images=$out/recovery/root/res/images
[ -d "$art" ] || die "overlay/branding/recovery is missing"
[ -d "$images" ] || die "the recovery ramdisk has no images directory"
branded=0
for built_picture in "$images"/*.png; do
    name=${built_picture##*/}
    ours=$(sha256sum -- "$art"/res-*/"$name" 2>/dev/null | cut -d' ' -f1) || continue
    [ -n "$ours" ] || continue
    got=$(sha256sum -- "$built_picture" | cut -d' ' -f1)
    grep -qx -- "$got" <<< "$ours" || die "the recovery picture $name is not the Astraloid one"
    branded=$((branded + 1))
done
(( branded > 0 )) || die "the build installed no Astraloid recovery picture"

# Launcher: the image carries the regular Launcher3QuickStep and never a Go variant of it.
# The Linux module stack once installed every Soong app the Launcher3 fork declares, and both
# Go APKs declare overrides: [Launcher3QuickStep] (Android.bp of packages/apps/Launcher3), so
# the Go launcher took the place of the regular one and became HOME. Its device_profiles.xml
# holds only the 4x4 "Go Device" grid while the launcher rewrites pref_fixed_landscape_mode
# from the LineageOS overlay default config_defaultFixedLandscape, so every grid is dropped by
# the fixed-landscape filter and HOME crash loops ("No display option with canBeDefault=true";
# ROM 7ac11c4 = run 51079133014, console 156ea02, tk-56d5fd). The module contract excludes both
# Go Soong modules from the product now (lineage-linux L47); a build that lost that exclusion
# fails here. These are the only install paths of the check that no overlay module derives: the
# launcher ships from packages/apps/Launcher3.
for go_launcher in Launcher3Go Launcher3QuickStepGo; do
    [ ! -e "$out/system_ext/priv-app/$go_launcher/$go_launcher.apk" ] \
        || die "$go_launcher.apk is installed: the Go launcher replaced the regular Launcher3QuickStep and crash loops (tk-56d5fd)"
done
[ -e "$out/system_ext/priv-app/Launcher3QuickStep/Launcher3QuickStep.apk" ] \
    || die "system_ext/priv-app/Launcher3QuickStep/Launcher3QuickStep.apk is missing: the image has no regular launcher"

aapt2=${AAPT2:-$out/../../../host/linux-x86/bin/aapt2}
[ -x "$aapt2" ] || die "aapt2 not found at $aapt2: set AAPT2"

# First-boot palette: the built framework overlay seeds Material You from the home wallpaper.
# LineageOS ships a fixed teal seed in its own vendor overlay; if it wins, the wizard and the
# system UI open teal until the wallpaper palette replaces it (docs/defaults.md).
defaults_path=$(python3 "$info" "$repo_dir" AstraloidDefaultsOverlay | awk -F'\t' '$1 == "INSTALL" {print $3; exit}')
[ -n "$defaults_path" ] || die "AstraloidDefaultsOverlay installs nothing"
theme=$("$aapt2" dump resources "$out$defaults_path" | sed -n '/array\/theming_defaults/,/^$/p')
grep -Fq 'TONAL_SPOT|home_wallpaper' <<< "$theme" \
    || die "the built overlay does not seed the palette from the home wallpaper: the first boot would wear the LineageOS colours"

# Setup wizard: every fixed colour of the upstream brand is replaced (sources and built APKs),
# and nothing the wallpaper decides is frozen.
if [ -d "$repo_dir/overlay/branding/setupwizard" ]; then
    tree=${TREE:-$out/../../../..}
    wizard_src=$tree/packages/apps/SetupWizard
    [ -d "$wizard_src" ] || die "no setup wizard sources at $wizard_src: set TREE"
    python3 "$repo_dir/scripts/wizard-colors.py" audit "$wizard_src" \
        "$repo_dir/overlay/branding/setupwizard/res" \
        || die "the setup wizard sources have a fixed colour the overlay does not replace"
    python3 "$repo_dir/scripts/wizard-colors.py" check "$aapt2" "$out/system/framework/framework-res.apk" \
        "$out/system_ext/priv-app/LineageSetupWizard/LineageSetupWizard.apk" \
        "$out/system_ext/overlay/AstraloidSetupWizardOverlay.apk" \
        || die "the setup wizard colours are not the Astraloid ones"
fi

# The images the release publishes must all exist.
for image in boot dtbo vbmeta vendor_boot recovery; do
    [ -s "$out/$image.img" ] || die "the build produced no $image.img"
done

# The overlay only counts if the product configuration consumed it.
grep -q 'ro\.astraloid\.version' "$out/product/etc/build.prop" \
    || die "ro.astraloid.version is missing from product/etc/build.prop: the overlay product fragment was not inherited"

printf 'image: %d overlay files present, Astraloid boot animation and recovery in place\n' "$checked"
printf 'image: %d overlay APKs carry the framework certificate\n' "$signed_apks"
