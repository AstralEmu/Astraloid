#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the framework defaults (L20, tk-fdb604): the first-boot
# settings keys and the swappiness service are the lineage-linux defaults module
# (installed by the ROM build, tests/linux-modules/test.sh); what stays in the
# overlay is the framework RRO that seeds the settings database and the palette.
# A public ROM forces no country and no locale.
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
d=$root/overlay/defaults-rro
doc=$root/docs/defaults.md
wf=$root/.github/workflows/build.yml
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

[ -d "$d" ] || die "overlay/defaults-rro is missing"
[ -f "$doc" ] || die "docs/defaults.md is missing"

# The swappiness init pair and the settings script are the module's now.
[ ! -e "$root/overlay/defaults" ] \
    || die "overlay/defaults hard-codes the defaults module: the ROM takes it from lineage-linux"
lacks "$d/Android.bp" 'sh_binary' 'overlay/defaults-rro/Android.bp (the settings script is the module only)'

# Product fragment: only the RRO, inherited from overlay/product.mk.
mk=$d/product.mk
has "$mk" 'PRODUCT_PACKAGES += AstraloidDefaultsOverlay' 'product fragment'
# shellcheck disable=SC2016
has "$root/overlay/product.mk" "\$(call inherit-product-if-exists, vendor/extra/defaults-rro/product.mk)" 'product wiring'
if grep -F -- 'vendor/extra/defaults/product.mk' "$root/overlay/product.mk"; then
    die "overlay/product.mk must not inherit the defaults copy: the module integration wires it"
fi

# The module list of the ROM build carries the baseline.
has "$wf" 'apps defaults pixel-shift' 'build.yml (the baseline module list names defaults)'

# Soong: static vendor RRO, no system_ext app and no signing certificate.
bp=$d/Android.bp
has "$bp" 'runtime_resource_overlay {' 'Android.bp'
has "$bp" 'name: "AstraloidDefaultsOverlay"' 'Android.bp'
has "$bp" 'vendor: true' 'Android.bp'
lacks "$bp" 'system_ext_specific' 'Android.bp'
lacks "$bp" 'certificate:' 'Android.bp'


# The display rotation defaults ride their own static RRO: accelerometer_rotation and
# user_rotation are Settings.System keys (SettingsProvider), not framework resources,
# and the settings database of an updated console is never recreated, so the same two
# values are also applied exactly once by the parity step locked_landscape
# (overlay/module-parity, tests/module-parity/test.sh).
d2=$root/overlay/settings-rro
[ -d "$d2" ] || die "overlay/settings-rro is missing"
mk2=$d2/product.mk
has "$mk2" 'PRODUCT_PACKAGES += AstraloidSettingsProviderOverlay' 'settings product fragment'
# shellcheck disable=SC2016
has "$root/overlay/product.mk" "\$(call inherit-product, vendor/extra/settings-rro/product.mk)" 'settings-rro wiring'
bp2=$d2/Android.bp
has "$bp2" 'runtime_resource_overlay {' 'settings-rro Android.bp'
has "$bp2" 'name: "AstraloidSettingsProviderOverlay"' 'settings-rro Android.bp'
has "$bp2" 'vendor: true' 'settings-rro Android.bp'
lacks "$bp2" 'certificate:' 'settings-rro Android.bp'
[ "$(find "$d2/res" -type f | wc -l)" -eq 1 ] || die "unexpected resource files in settings-rro"
python3 - "$d2" <<'PY'
import sys
import xml.etree.ElementTree as ET
d = sys.argv[1]
A = '{http://schemas.android.com/apk/res/android}'
manifest = ET.parse(d + '/AndroidManifest.xml').getroot()
assert manifest.get('package') == 'org.astraloid.overlay.settings', manifest.get('package')
overlays = manifest.findall('overlay')
assert len(overlays) == 1, len(overlays)
overlay = overlays[0]
assert overlay.get(A + 'targetPackage') == 'com.android.providers.settings', overlay.get(A + 'targetPackage')
assert overlay.get(A + 'isStatic') == 'true', 'settings-rro overlay is not static'
assert int(overlay.get(A + 'priority')) > 300, int(overlay.get(A + 'priority'))
res = ET.parse(d + '/res/values/defaults.xml').getroot()
got = {}
for element in res:
    got[(element.tag, element.get('name'))] = (element.text or '').strip()
assert got == {
    ('bool', 'def_accelerometer_rotation'): 'false',
    ('integer', 'def_user_rotation'): '0',
}, got
PY

# The overlay forces no country, no locale and no user preference.
if grep -REn -I \
    -e 'ro\.boot\.wificountrycode' \
    -e 'persist\.sys\.locale' \
    -e 'ro\.product\.locale' \
    -e 'settings put' \
    -e '/data/adb' \
    -e '/home/' \
    -e '/tmp/' "$d" "$d2" >/dev/null; then
    die "overlay/defaults-rro forces a country, locale or user preference"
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

# Documentation: the RRO stays here, the settings keys and the swappiness come
# from the module, and the dropped families keep their reasons.
for want in \
    'defaults-rro' \
    'AstraloidDefaultsOverlay' \
    'settings-rro' \
    'AstraloidSettingsProviderOverlay' \
    'def_accelerometer_rotation' \
    'locked_landscape' \
    'theming_defaults' \
    'lineage-linux' \
    'defaults-settings' \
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

