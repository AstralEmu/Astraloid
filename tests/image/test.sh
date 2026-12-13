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
cp "$root/scripts/lib.sh" "$root/scripts/module-info.py" "$root/scripts/check-product.sh" "$fixture/scripts/"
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
printf 'animation\n' > "$fixture/overlay/branding/bootanimation.zip"
check=$fixture/scripts/check-product.sh

built=$tmp/out
mkdir -p "$built/system_ext/etc" "$built/product/media" "$built/product/etc"
cp "$fixture/overlay/widget/configs/widget.conf" "$built/system_ext/etc/widget.conf"
cp "$fixture/overlay/branding/bootanimation.zip" "$built/product/media/bootanimation.zip"
printf 'ro.astraloid.version=test\n' > "$built/product/etc/build.prop"
mkdir -p "$fixture/overlay/branding/recovery/res-xxhdpi" "$built/recovery/root/res/images"
printf 'logo\n' > "$fixture/overlay/branding/recovery/res-xxhdpi/logo_image.png"
cp "$fixture/overlay/branding/recovery/res-xxhdpi/logo_image.png" "$built/recovery/root/res/images/logo_image.png"
for image in boot dtbo vbmeta vendor_boot recovery; do printf 'image\n' > "$built/$image.img"; done

"$check" "$built" "$fixture" >/dev/null || die "a complete image was rejected"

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
grep -q '^image: 2 overlay files present' <<< "$("$check" "$built" "$fixture")" \ 51c27e1 (fix(#tk-d77582): no grep -q on a pipe, so shellcheck 0.12 passes on the host (#tk-d77582))
    || die "the check does not count the newly declared file"

echo "image tests passed"
