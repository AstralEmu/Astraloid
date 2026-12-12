#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Pixel shift (L16): the walk on the host JVM, then the packaging contract.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
work=$(mktemp -d "$TMPDIR/pixel-shift-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

die() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }

d=$root/overlay/pixel-shift
src=$d/src/org/astraloid/server/pixelshift
command -v javac >/dev/null || die "a JDK (javac) is required for the pixel shift tests"
javac -d "$work" "$src/PixelShiftPath.java" "$src/PixelShiftSchedule.java" \
    "$root/tests/pixel-shift/PathTest.java" "$root/tests/pixel-shift/ScheduleTest.java"
java -cp "$work" org.astraloid.server.pixelshift.PathTest
java -cp "$work" org.astraloid.server.pixelshift.ScheduleTest

# shellcheck disable=SC2016
has "$root/overlay/product.mk" '$(call inherit-product, vendor/extra/pixel-shift/product.mk)' 'product wiring'
has "$d/product.mk" 'PRODUCT_SYSTEM_SERVER_JARS_EXTRA += system_ext:astraloid-pixelshift-service' 'system_server classpath'
has "$d/Android.bp" 'installable: true' 'Android.bp'
has "$d/AndroidManifest.xml" 'android:isStatic="true"' 'overlay manifest'
class=$(sed -n 's:.*<item>\(.*\)</item>.*:\1:p' "$d/res/values/config.xml")
[ -f "$d/src/${class//.//}.java" ] || die "the registered class '$class' has no source"
# Every enumerated display, never an id.
if grep -En 'DEFAULT_DISPLAY|setDisplayOffsets\([0-9]' "$src/PixelShiftService.java"; then
    die "no display id may be written in the service"
fi
has "$src/PixelShiftService.java" 'apply(0, 0)' 'reset on stop'

records=$(python3 "$root/scripts/module-info.py" "$root" astraloid-pixelshift-service)
for want in /system_ext/framework/astraloid-pixelshift-service.jar \
    /system_ext/overlay/AstraloidPixelShiftOverlay.apk; do
    grep -Fq -- "$want" <<< "$records" || die "module-info: missing $want"
done

echo "pixel shift tests passed"
