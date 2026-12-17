#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the Thor media apps (L17): the OLED screensaver and the
# system equalizer are built from source by Soong as platform-signed system_ext
# apps, with no prebuilt APK, no su helper and notices for the JamesDSP preset.
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
dream=$root/overlay/thor-dream
eq=$root/overlay/thor-eq
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

# Soong modules: built from source, platform APIs, platform-signed, system_ext.
for spec in "ThorDream|$dream|30" "ThorEq|$eq|28"; do
    IFS='|' read -r name app minsdk <<< "$spec"
    bp=$app/Android.bp
    [ -f "$bp" ] || die "Android.bp is missing for $name"
    for want in \
        "name: \"$name\"" \
        'srcs: ["src/**/*.java"]' \
        'manifest: "AndroidManifest.xml"' \
        'platform_apis: true' \
        'certificate: "platform"' \
        'system_ext_specific: true' \
        "min_sdk_version: \"$minsdk\"" \
        'target_sdk_version: "33"'; do
        has "$bp" "$want" "Android.bp ($name)"
    done
    lacks "$bp" 'apk:' "Android.bp ($name) ships a prebuilt"
    lacks "$bp" 'prebuilt_apk' "Android.bp ($name) ships a prebuilt"
done
has "$dream/Android.bp" 'asset_dirs: ["assets"]' 'Android.bp (ThorDream)'
has "$eq/Android.bp" 'resource_dirs: ["res"]' 'Android.bp (ThorEq)'

# Each app owns its product fragment; overlay/product.mk is wired separately.
has "$dream/product.mk" 'PRODUCT_PACKAGES += ThorDream' 'thor-dream/product.mk'
has "$dream/product.mk" 'vendor/extra/thor-dream/product.mk' 'thor-dream/product.mk'
has "$eq/product.mk" 'PRODUCT_PACKAGES += ThorEq' 'thor-eq/product.mk'
has "$eq/product.mk" 'vendor/extra/thor-eq/product.mk' 'thor-eq/product.mk'

# Only source is shipped: no APK, DEX, class, JAR, native library or key.
for app in "$dream" "$eq"; do
    artifact=$(find "$app" -type f \( -name '*.apk' -o -name '*.dex' \
        -o -name '*.class' -o -name '*.jar' -o -name '*.so' \
        -o -name '*.keystore' -o -name '*.idsig' \) -print -quit)
    [ -z "$artifact" ] || die "a binary artifact is committed: $artifact"
done

# Neither app shells out: no su, no exec, no /data/adb helper.
if grep -REn -I -w 'su' "$dream" "$eq" \
    || grep -REn -I -e 'Runtime' -e 'ProcessBuilder' \
        -e '/system/bin/su' -e '/product/bin/su' -e '/data/adb' "$dream" "$eq"; then
    die "the media app sources use a su or exec helper"
fi

# No host-specific path leaks into the shipped files.
if grep -REn -I -e '/home/' -e '/tmp/' "$dream" "$eq"; then
    die "a host-specific path is committed in the media app sources"
fi

# Manifests: parse them instead of matching text.
python3 - "$dream" "$eq" <<'PY'
import sys
import xml.etree.ElementTree as ET

dream, eq = sys.argv[1], sys.argv[2]
A = '{http://schemas.android.com/apk/res/android}'

m = ET.parse(dream + '/AndroidManifest.xml').getroot()
assert m.get('package') == 'com.thor.dreams', 'dream package'
sdk = m.find('uses-sdk')
assert sdk is not None, 'dream uses-sdk is missing'
assert sdk.get(A + 'minSdkVersion') == '30', 'dream minSdk must be 30'
assert sdk.get(A + 'targetSdkVersion') is None, 'targetSdk belongs to Android.bp'
app = m.find('application')
assert app.get(A + 'allowBackup') == 'false', 'dream allowBackup'
assert app.find('activity') is None, 'the dream app must stay out of the launcher'
svc = app.find('service')
assert svc.get(A + 'name') == '.ThorDreamService', 'dream service name'
assert svc.get(A + 'exported') == 'true', 'the system must bind the dream service'
assert svc.get(A + 'permission') == 'android.permission.BIND_DREAM_SERVICE', 'dream permission'
filt = svc.find('intent-filter')
assert filt is not None, 'dream intent filter is missing'
assert {i.get(A + 'name') for i in filt.findall('action')} == {
    'android.service.dreams.DreamService',
}, 'dream intent action'
assert {i.get(A + 'name') for i in filt.findall('category')} == {
    'android.intent.category.DEFAULT',
}, 'dream intent category'

m = ET.parse(eq + '/AndroidManifest.xml').getroot()
assert m.get('package') == 'com.thor.eq', 'eq package'
assert m.get(A + 'versionCode') is None, 'the platform build owns versionCode'
assert m.get(A + 'versionName') is None, 'the platform build owns versionName'
sdk = m.find('uses-sdk')
assert sdk is not None, 'eq uses-sdk is missing'
assert sdk.get(A + 'minSdkVersion') == '28', 'eq minSdk must be 28 (DynamicsProcessing is API 28)'
assert sdk.get(A + 'targetSdkVersion') is None, 'targetSdk belongs to Android.bp'
uses = {p.get(A + 'name') for p in m.findall('uses-permission')}
assert uses == {
    'android.permission.RECEIVE_BOOT_COMPLETED',
    'android.permission.MODIFY_AUDIO_SETTINGS',
    'android.permission.FOREGROUND_SERVICE',
}, 'eq permissions'
app = m.find('application')
assert app.get(A + 'persistent') == 'true', 'the EQ must stay persistent'
assert app.get(A + 'allowBackup') == 'false', 'eq allowBackup'
recv = app.find('receiver')
assert recv.get(A + 'name') == '.BootReceiver', 'eq receiver name'
acts = {i.get(A + 'name') for i in recv.find('intent-filter').findall('action')}
assert acts == {
    'android.intent.action.BOOT_COMPLETED',
    'android.intent.action.LOCKED_BOOT_COMPLETED',
}, 'eq boot actions'
assert recv.get(A + 'exported') == 'true', 'BOOT_COMPLETED must still reach the receiver'
svc = app.find('service')
assert svc.get(A + 'name') == '.EqService', 'eq service name'
# F16: nothing outside the app binds the equalizer; BOOT_COMPLETED needs no export.
assert svc.get(A + 'exported') == 'false', 'eq service must not be exported'
assert svc.get(A + 'stopWithTask') == 'false', 'eq service must outlive the task'
PY

# The build property drives the merged manifest. Keep it at the API level the
# equalizer needs, so a later edit cannot silently reintroduce the NewApi build
# errors lint reports for DynamicsProcessing (API 28).
eq_minsdk=$(sed -n 's/.*min_sdk_version: "\([0-9]*\)".*/\1/p' "$eq/Android.bp")
(( eq_minsdk >= 28 )) || die "eq min_sdk_version is $eq_minsdk, DynamicsProcessing needs 28"

# The screensaver is an inline asset: no external script, no network need.
asset=$dream/assets/screensaver.html
[ -s "$asset" ] || die 'the screensaver asset is missing'
lacks "$asset" '<script src=' 'screensaver.html'
js=$dream/src/com/thor/dreams/ThorDreamService.java
has "$js" 'extends DreamService' 'ThorDreamService'
has "$js" 'file:///android_asset/screensaver.html' 'ThorDreamService'
has "$js" 'setScreenBright(false)' 'ThorDreamService'
has "$js" 'setInteractive(false)' 'ThorDreamService'
has "$js" 'setFullscreen(true)' 'ThorDreamService'
has "$js" 'new SecondScreenPresentation' 'ThorDreamService'
has "$js" 'Display.DEFAULT_DISPLAY' 'ThorDreamService'

# The EQ applies the 18-band preset through DynamicsProcessing.
eqjs=$eq/src/com/thor/eq/EqService.java
has "$eqjs" 'import android.media.audiofx.DynamicsProcessing;' 'EqService'
has "$eqjs" 'new DynamicsProcessing.Eq(true, true, numBands)' 'EqService'
has "$eqjs" 'new DynamicsProcessing.Limiter(' 'EqService'
has "$eqjs" 'new DynamicsProcessing.Config.Builder(' 'EqService'
has "$eqjs" 'startForeground(1, n);' 'EqService'
has "$eqjs" 'START_STICKY' 'EqService'
python3 - "$eqjs" <<'PY'
import sys
src = open(sys.argv[1]).read()
def bands(name):
    start = src.index(name + ' =')
    start = src.index('{', start) + 1
    end = src.index('}', start)
    body = ' '.join(src[start:end].splitlines())
    return [v.strip() for v in body.split(',') if v.strip()]
assert len(bands('EQ_FREQS')) == 18, 'EQ_FREQS must hold 18 bands'
assert len(bands('EQ_GAINS')) == 18, 'EQ_GAINS must hold 18 bands'
PY

# Notices: the JamesDSP preset provenance and the Android 17 API proof.
notices=$root/docs/media-notices.md
[ -f "$notices" ] || die 'the media notices are missing'
for want in 'JamesDSP' 'GPL-3.0' 'Android 17' 'ThorDream' 'ThorEq' 'prebuilt APK'; do
    has "$notices" "$want" 'media notices'
done
for want in     'DreamService.java:846'     'WebView.java:2067'     'DynamicsProcessing.java:721'     'ForegroundServiceTypePolicy.java:155-162'; do
    has "$notices" "$want" 'media notices'
done

echo "media tests passed"
