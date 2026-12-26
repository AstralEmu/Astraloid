#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the system defaults (L20): swappiness through a vendor
# init service, screensaver defaults through a static RRO, and the documented
# reason for every old default that is not reproduced. A public ROM forces no
# country and no locale.
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
d=$root/overlay/defaults
doc=$root/docs/defaults.md
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

[ -d "$d" ] || die "overlay/defaults is missing"
[ -f "$doc" ] || die "docs/defaults.md is missing"

# Product fragment: package and the two vendor files, with the inherit line.
mk=$d/product.mk
has "$mk" 'PRODUCT_PACKAGES += AstraloidDefaultsOverlay' 'product fragment'
has "$mk" 'vendor/extra/defaults/product.mk' 'product fragment'
# The make variable is literal in the fragment, not a shell expansion.
# shellcheck disable=SC2016
has "$mk" 'vendor/extra/defaults/init/astraloid-defaults.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/astraloid-defaults.rc' 'product fragment'
# shellcheck disable=SC2016
has "$mk" 'vendor/extra/defaults/init/astraloid-defaults.sh:$(TARGET_COPY_OUT_VENDOR)/bin/astraloid-defaults.sh' 'product fragment'

# Soong: static vendor RRO, no system_ext app and no signing certificate.
bp=$d/Android.bp
has "$bp" 'runtime_resource_overlay {' 'Android.bp'
has "$bp" 'name: "AstraloidDefaultsOverlay"' 'Android.bp'
has "$bp" 'vendor: true' 'Android.bp'
lacks "$bp" 'system_ext_specific' 'Android.bp'
lacks "$bp" 'certificate:' 'Android.bp'

# Init: service after the vendor post-boot oneshot, same shell form.
rc=$d/init/astraloid-defaults.rc
has "$rc" 'service astraloid-swappiness /vendor/bin/sh /vendor/bin/astraloid-defaults.sh' 'init rc'
has "$rc" 'user root' 'init rc'
has "$rc" 'disabled' 'init rc'
has "$rc" 'oneshot' 'init rc'
has "$rc" 'start astraloid-swappiness' 'init rc'
has "$rc" 'on property:sys.boot_completed=1' 'init rc'
has "$rc" 'on charger' 'init rc'
# init.svc.* property changes never dispatch property-trigger actions on this
# ROM (console replay of the kernel-post-boot transition, tk-ef0a60): the
# trigger stays on sys.boot_completed/charger and the helper waits on the
# property value itself.
if grep -Eq 'on property:init.svc' "$rc"; then die "init rc: an init.svc trigger never acts (tk-ef0a60)"; fi

# Helper: only the documented sysctl, guarded by writability.
sh=$d/init/astraloid-defaults.sh
has "$sh" '[ -w /proc/sys/vm/swappiness ]' 'swappiness helper'
has "$sh" 'echo 0 > /proc/sys/vm/swappiness' 'swappiness helper'
lacks "$sh" 'echo 100' 'swappiness helper'
# The wait on the vendor oneshot state is in the helper, bounded.
has "$sh" 'getprop init.svc.kernel-post-boot' 'swappiness helper'
has "$sh" '-ge 120' 'swappiness helper'
has "$sh" 'exit 1' 'swappiness helper'

# The overlay forces no country, no locale and no user preference.
if grep -REn -I \
    -e 'ro\.boot\.wificountrycode' \
    -e 'persist\.sys\.locale' \
    -e 'ro\.product\.locale' \
    -e 'settings put' \
    -e '/data/adb' \
    -e '/home/' \
    -e '/tmp/' "$d" >/dev/null; then
    die "overlay/defaults forces a country, locale or user preference"
fi

# One resource file only: no leftover stock-only keys.
[ "$(find "$d/res" -type f | wc -l)" -eq 1 ] || die "unexpected resource files"

# XML: overlay contract, exact resource set, component matches ThorDream.
python3 - "$root" "$d" <<'PY'
import sys
import xml.etree.ElementTree as ET

root, d = sys.argv[1], sys.argv[2]
A = '{http://schemas.android.com/apk/res/android}'

manifest = ET.parse(d + '/AndroidManifest.xml').getroot()
assert manifest.get('package') == 'org.astraloid.overlay.defaults', manifest.get('package')
overlays = manifest.findall('overlay')
assert len(overlays) == 1, len(overlays)
overlay = overlays[0]
assert overlay.get(A + 'targetPackage') == 'android'
assert overlay.get(A + 'isStatic') == 'true'
# The AYN device overlay on android is 275, the LineageOS framework overlay 300 (the
# source of the teal first-boot palette seed): this overlay has to win over both.
assert int(overlay.get(A + 'priority')) > 300

res = ET.parse(d + '/res/values/config.xml').getroot()
got = {}
arrays = {}
for element in res:
    key = (element.tag, element.get('name'))
    if element.tag == 'string-array':
        arrays[key] = [item.text for item in element.findall('item')]
    else:
        got[key] = (element.text or '').strip()
want = {
    ('bool', 'config_dreamsEnabledByDefault'): 'true',
    ('bool', 'config_dreamsActivatedOnSleepByDefault'): 'true',
    ('string', 'config_dreamsDefaultComponent'): 'com.thor.dreams/.ThorDreamService',
}
assert got == want, got
# The Material You palette of the first boot follows the home wallpaper instead of
# LineageOS's fixed teal seed (#63a3ad), so the wizard and the system UI open on the
# Astraloid wallpaper palette (ThemeOverlayController, first boot of a new user).
assert arrays == {
    ('string-array', 'theming_defaults'): ['*|TONAL_SPOT|home_wallpaper']
}, arrays

dream = ET.parse(root + '/overlay/thor-dream/AndroidManifest.xml').getroot()
assert dream.get('package') == 'com.thor.dreams'
services = [s for s in dream.iter('service') if s.get(A + 'name') == '.ThorDreamService']
assert len(services) == 1, len(services)
PY

# Documentation: each mechanism, each dropped family and the wiring are written.
for want in \
    'swappiness' \
    'config_dreamsDefaultComponent' \
    'sys.boot_completed=1' \
    'ro.boot.wificountrycode' \
    'show_ime_with_hard_keyboard' \
    'wifi_scan_throttle_enabled' \
    'burn_in_protection' \
    'Unverified' \
    'vendor/extra/defaults/product.mk'; do
    has "$doc" "$want" 'docs/defaults.md'
done
lacks "$doc" '/home/' 'docs/defaults.md'
lacks "$doc" '/tmp/' 'docs/defaults.md'

echo "defaults tests passed"
