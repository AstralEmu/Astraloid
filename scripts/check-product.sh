#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Verify a built product tree against the overlay (L26): every file an overlay
# module installs, as derived from its Android.bp by scripts/module-info.py, must
# be present at the derived path, and the branded boot animation must have
# replaced the upstream one. Nothing here names a module or a path by hand.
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

# Branding: the installed animation is a copy of the artwork, not the upstream one.
source_zip=$repo_dir/overlay/branding/bootanimation.zip
built_zip=$out/product/media/bootanimation.zip
[ -f "$built_zip" ] || die "the boot animation is missing from the built image"
[ "$(sha256sum -- "$built_zip" | cut -d' ' -f1)" = "$(sha256sum -- "$source_zip" | cut -d' ' -f1)" ] \
    || die "product/media/bootanimation.zip is not the Astraloid animation: TARGET_BOOTANIMATION did not apply"

# Recovery: every picture of the overlay is in the built ramdisk, byte for byte.
art=$repo_dir/overlay/branding/recovery
[ -d "$art" ] || die "overlay/branding/recovery is missing"
for picture in "$art"/res-*/*.png; do
    density=${picture#"$art"/}
    name=${density#*/}
    built_picture=$out/recovery/root/res/images/$name
    [ -f "$built_picture" ] || die "the recovery is missing $name"
    cmp -s -- "$picture" "$built_picture" || die "the recovery picture $name is not the Astraloid one"
done

# The images the release publishes must all exist.
for image in boot dtbo vbmeta vendor_boot recovery; do
    [ -s "$out/$image.img" ] || die "the build produced no $image.img"
done

# The overlay only counts if the product configuration consumed it.
grep -q 'ro\.astraloid\.version' "$out/product/etc/build.prop" \
    || die "ro.astraloid.version is missing from product/etc/build.prop: the overlay product fragment was not inherited"

printf 'image: %d overlay files present, Astraloid boot animation and recovery in place\n' "$checked"
