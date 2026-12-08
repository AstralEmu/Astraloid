#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for Thor Assistant as a platform-signed privileged system_ext
# app (L11): Soong wiring, manifest permissions, generated UI, no committed
# bundle. Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
app=$root/overlay/thor-assistant
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

# Soong module: built from source, platform-signed, privileged, system_ext.
bp=$app/Android.bp
for want in \
    'name: "ThorAssistant"' \
    'srcs: ["src/**/*.java"]' \
    'asset_dirs: ["assets"]' \
    'platform_apis: true' \
    'certificate: "platform"' \
    'privileged: true' \
    'system_ext_specific: true' \
    'min_sdk_version: "30"' \
    'target_sdk_version: "current"' \
    'name: "privapp-permissions-thor-assistant"' \
    'name: "default-permissions-thor-assistant"'; do
    has "$bp" "$want" "Android.bp"
done

# Manifest and permission lists: parse them instead of matching text.
python3 - "$app" <<'PY'
import sys, xml.etree.ElementTree as ET
app = sys.argv[1]
A = '{http://schemas.android.com/apk/res/android}'
m = ET.parse(app + '/AndroidManifest.xml').getroot()
uses = {p.get(A + 'name') for p in m.findall('uses-permission')}
for name in (
    'android.permission.RECEIVE_BOOT_COMPLETED',
    'android.permission.SYSTEM_ALERT_WINDOW',
    'android.permission.WRITE_SETTINGS',
    'android.permission.FOREGROUND_SERVICE',
    'android.permission.FOREGROUND_SERVICE_SPECIAL_USE',
    'android.permission.POST_NOTIFICATIONS',
    'android.permission.REBOOT',
    'android.permission.MANAGE_ACTIVITY_TASKS',
    'android.permission.WRITE_SECURE_SETTINGS',
):
    assert name in uses, 'missing uses-permission ' + name
sdk = m.find('uses-sdk')
assert sdk is not None and sdk.get(A + 'minSdkVersion') == '30', 'minSdk must be 30'
assert sdk.get(A + 'targetSdkVersion') is None, 'targetSdk belongs to Android.bp (current)'
perm = m.find('permission')
assert perm is not None, 'missing app permission declaration'
assert perm.get(A + 'name') == 'com.thor.assistant.permission.CONTROL_INPUT'
assert perm.get(A + 'protectionLevel') == 'signature'
application = m.find('application')
assert application.get(A + 'allowBackup') == 'false'
service = application.find('service')
assert service.get(A + 'name') == '.ThorAssistantService'
assert service.get(A + 'exported') == 'false'
assert service.get(A + 'foregroundServiceType') == 'specialUse'
prop = service.find('property')
assert prop is not None
assert prop.get(A + 'name') == 'android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE'
assert prop.get(A + 'value'), 'the specialUse subtype property needs a value'
receiver = application.find('receiver')
assert receiver.get(A + 'exported') == 'true'
assert receiver.get(A + 'directBootAware') == 'true'
assert {i.get(A + 'name') for i in receiver.find('intent-filter')} == {
    'android.intent.action.LOCKED_BOOT_COMPLETED',
    'android.intent.action.BOOT_COMPLETED',
}
priv = ET.parse(app + '/permissions/privapp-permissions-thor-assistant.xml').getroot()
pp = priv.find('privapp-permissions')
assert pp.get('package') == 'com.thor.assistant'
assert {p.get('name') for p in pp.findall('permission')} == {
    'android.permission.REBOOT',
    'android.permission.SYSTEM_ALERT_WINDOW',
    'android.permission.WRITE_SETTINGS',
}
dflt = ET.parse(app + '/permissions/default-permissions-thor-assistant.xml').getroot()
exc = dflt.find('exception')
assert exc.get('package') == 'com.thor.assistant'
assert {p.get('name') for p in exc.findall('permission')} == {
    'android.permission.POST_NOTIFICATIONS',
}
PY

# Java: PowerManager replaces the su poweroff; the 3-arg startForeground and the
# signature permission on the button broadcast are present. The settings/input
# su engine stays for L7.
js=$app/src/com/thor/assistant/ThorJsBridge.java
svc=$app/src/com/thor/assistant/ThorAssistantService.java
has "$js" 'import android.os.PowerManager;' 'ThorJsBridge'
has "$js" 'pm.shutdown(false)' 'ThorJsBridge'
lacks "$js" 'pm.reboot("shutdown")' 'ThorJsBridge'
lacks "$js" 'reboot -p' 'ThorJsBridge'
lacks "$js" '"/product/bin/su", "-c"' 'ThorJsBridge'
has "$svc" 'ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE' 'ThorAssistantService'
has "$svc" 'ActivityTaskManager.getInstance().registerTaskStackListener' 'ThorAssistantService'
has "$svc" 'onTaskMovedToFront' 'ThorAssistantService'
has "$svc" 'taskInfo.topActivity' 'ThorAssistantService'
has "$svc" 'Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES' 'ThorAssistantService'
lacks "$svc" 'action.tcc.button.key.event' 'ThorAssistantService'
lacks "$svc" 'FOREGROUND_PACKAGE_CHANGED' 'ThorAssistantService'
lacks "$svc" 'registerReceiver(tccReceiver' 'ThorAssistantService'
key=$app/src/com/thor/assistant/ThorKeyService.java
[ -f "$key" ] || die 'ThorKeyService.java is missing'
has "$key" 'extends AccessibilityService' 'ThorKeyService'
has "$key" 'FLAG_REQUEST_FILTER_KEY_EVENTS' 'ThorKeyService'
has "$key" 'KeyEvent.KEYCODE_F24' 'ThorKeyService'
has "$key" 'public boolean onKeyEvent' 'ThorKeyService'
has "$app/AndroidManifest.xml" 'android.permission.REBOOT' 'manifest'
has "$app/AndroidManifest.xml" 'android.accessibilityservice.AccessibilityService' 'manifest'
has "$app/AndroidManifest.xml" 'android.permission.BIND_ACCESSIBILITY_SERVICE' 'manifest'
has "$app/res/xml/thor_key_service.xml" 'canRequestFilterKeyEvents="true"' 'thor_key_service.xml'
has "$app/Android.bp" 'resource_dirs: ["res"]' 'Android.bp'

# The right stick is ABS_RX/ABS_RY (codes 3/4) in every layer: the input driver
# mirrors the source axes, the overlay forwards the matching MotionEvent axes,
# and the UI binds and saves those codes instead of ABS_Z/ABS_RZ (2/5).
top=$app/src/com/thor/assistant/ThorTopOverlay.java
has "$top" 'e.getAxisValue(MotionEvent.AXIS_RX)' 'ThorTopOverlay'
has "$top" 'e.getAxisValue(MotionEvent.AXIS_RY)' 'ThorTopOverlay'
lacks "$top" 'MotionEvent.AXIS_Z)' 'ThorTopOverlay'
lacks "$top" 'MotionEvent.AXIS_RZ)' 'ThorTopOverlay'
has "$app/ui/src/App.tsx" "type: 3, code:  4,  mode: 'n'" 'App.tsx'
has "$app/ui/src/App.tsx" "type: 3, code:  4,  mode: 'p'" 'App.tsx'
has "$app/ui/src/App.tsx" "type: 3, code:  3,  mode: 'n'" 'App.tsx'
has "$app/ui/src/App.tsx" "type: 3, code:  3,  mode: 'p'" 'App.tsx'
has "$app/ui/src/App.tsx" "def.id === 'lsc' ? 1 : 4" 'App.tsx'
has "$app/ui/src/components/mapping-keys.tsx" 'type: 3, code: 3 },   // ABS_RX' 'mapping-keys.tsx'
has "$app/ui/src/components/mapping-keys.tsx" 'type: 3, code: 4 },   // ABS_RY' 'mapping-keys.tsx'
me=$app/src/com/thor/assistant/MappingEntry.java
has "$me" '(e.code == -1) ? 0 : 3' 'MappingEntry'
has "$me" '(e.code == -1) ? 1L : 4L' 'MappingEntry'

# Panels are discovered through DisplayManager: ids differ between ROMs (the
# stock firmware exposes the bottom panel as 4, LineageOS as 1) and a panel
# resolution can change with a display override. No code may depend on either.
disp=$app/src/com/thor/assistant/ThorDisplays.java
ov=$app/src/com/thor/assistant/ThorOverlay.java
eng=$app/src/com/thor/assistant/ThorMappingEngine.java
[ -f "$disp" ] || die 'ThorDisplays.java is missing'
has "$disp" 'dm.getDisplays()' 'ThorDisplays'
has "$disp" 'dm.getDisplay(Display.DEFAULT_DISPLAY)' 'ThorDisplays'
has "$disp" 'Display.TYPE_INTERNAL' 'ThorDisplays'
has "$disp" 'Display.TYPE_VIRTUAL' 'ThorDisplays'
has "$disp" 'Display.TYPE_OVERLAY' 'ThorDisplays'
has "$disp" 'd.isValid()' 'ThorDisplays'
has "$disp" 'display.getRealSize(size)' 'ThorDisplays'
has "$disp" 'display.getMode()' 'ThorDisplays'
has "$ov" 'ThorDisplays.secondary(context)' 'ThorOverlay'
lacks "$ov" 'getDisplay4' 'ThorOverlay'
has "$ov" 'Log.w(TAG, "no secondary display' 'ThorOverlay'
has "$top" 'ThorDisplays.primary(context)' 'ThorTopOverlay'
lacks "$top" 'getDisplay0' 'ThorTopOverlay'
if grep -Eq 'getDisplayId[[:space:]]*\(\)[[:space:]]*==[[:space:]]*[0-9]' \
        "$disp" "$ov" "$top"; then
    die 'a display id is still hardcoded'
fi

# The virtual touchscreen and the mapping page both use the measured panel size.
has "$eng" 'ThorDisplays.size(ThorDisplays.primary(context))' 'ThorMappingEngine'
lacks "$eng" 'RAW_W' 'ThorMappingEngine'
lacks "$eng" 'RAW_H' 'ThorMappingEngine'
lacks "$eng" '1080' 'ThorMappingEngine'
lacks "$eng" '1920' 'ThorMappingEngine'
has "$js" 'public int getDisplayWidth()' 'ThorJsBridge'
has "$js" 'public int getDisplayHeight()' 'ThorJsBridge'
lacks "$app/ui/src/App.tsx" 'DISPLAY_W = 1080' 'App.tsx'
lacks "$app/ui/src/App.tsx" 'DISPLAY_H = 1920' 'App.tsx'
has "$app/ui/src/App.tsx" 'getDisplayWidth()' 'App.tsx'
has "$app/ui/src/App.tsx" 'getDisplayHeight()' 'App.tsx'

# The app is part of the product; the UI bundles are generated, never committed.
has "$root/overlay/product.mk" 'ThorAssistant' 'product.mk'
[ -f "$app/assets/white.html" ] || die 'the OLED repair asset is missing'
[ ! -e "$app/assets/assistant.html" ] || die 'a generated UI bundle is committed'
[ ! -e "$app/assets/mapping.html" ] || die 'a generated UI bundle is committed'

# Build image and in-container order: Node >= 22.12, build_ui after apply_overlay
# and before m.
has "$root/container/Containerfile" 'node_22.x' 'Containerfile'
has "$root/container/Containerfile" 'apt-get install -y --no-install-recommends nodejs' 'Containerfile'
has "$root/scripts/in-container.sh" 'npm ci --no-audit --no-fund' 'in-container.sh'
has "$root/scripts/in-container.sh" 'npm run build' 'in-container.sh'
has "$root/scripts/in-container.sh" 'major < 22 || (major == 22 && minor < 12)' 'in-container.sh'
mapfile -t lines < <(grep -n -e '^    build_ui$' -e 'apply_overlay /astraloid /tree' -e 'm -j' "$root/scripts/in-container.sh")
build_line=$(printf '%s\n' "${lines[@]}" | awk -F: '$2 == "    build_ui" { print $1 }')
overlay_line=$(printf '%s\n' "${lines[@]}" | awk -F: '$2 ~ /apply_overlay/ { print $1 }' | tail -1)
m_line=$(printf '%s\n' "${lines[@]}" | awk -F: '$2 ~ /m -j/ { print $1 }')
(( overlay_line < build_line && build_line < m_line )) \
    || die "build_ui must run after apply_overlay and before m ($overlay_line/$build_line/$m_line)"

# Build-only tooling is a devDependency; the lockfile agrees.
python3 - "$app/ui" <<'PY'
import json, sys
ui = sys.argv[1]
pkg = json.load(open(ui + '/package.json'))
for name in ('shadcn', 'vite-plugin-singlefile'):
    assert name in pkg['devDependencies'], name + ' must be a devDependency'
    assert name not in pkg['dependencies'], name + ' must not be a runtime dependency'
assert pkg['engines']['node'] == '>=22.12.0'
lock = json.load(open(ui + '/package-lock.json'))
root = lock['packages']['']
for name in ('shadcn', 'vite-plugin-singlefile'):
    assert name in root['devDependencies'], 'lockfile root lacks ' + name
    assert name not in root['dependencies']
PY

# Notices for every bundled npm package and the AYN interop identifiers.
notices=$root/docs/thor-assistant-third-party-notices.md
[ -f "$notices" ] || die 'third-party notices are missing'
for want in 'MIT licence' 'Apache License 2.0' 'SIL Open Font License 1.1' \
    'react' 'hugeicons' 'class-variance-authority' 'Geist Mono' 'AYN interoperability'; do
    has "$notices" "$want" 'third-party notices'
done

# The UI really builds and stays a single self-contained ASCII bundle. Node is
# only required on the host for this test; the ROM build uses the container.
if ! command -v node >/dev/null || ! command -v npm >/dev/null; then
    die 'node and npm are required to test the Thor Assistant UI'
fi
node -e 'const [a,b]=process.versions.node.split(".").map(Number);
  process.exit((a === 20 && b >= 19) || (a >= 22 && (a > 22 || b >= 12)) ? 0 : 1)' \
    || die "Node.js 20.19+ or 22.12+ is required to build the UI, found $(node --version)"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
tmp=$(mktemp -d "$TMPDIR/thor-assistant-ui.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp -a "$app/ui/." "$tmp/ui"
npm_flags=(--no-audit --no-fund)
(( $(npm --version | cut -d. -f1) >= 12 )) && npm_flags+=(--allow-remote=all)
( cd "$tmp/ui" && TMPDIR="$tmp" npm ci "${npm_flags[@]}" && TMPDIR="$tmp" npm run build ) \
    || die 'npm ci && npm run build failed'
[ -s "$tmp/ui/dist/index.html" ] || die 'the UI build produced no dist/index.html'
! grep -Eq '<script[^>]+src=' "$tmp/ui/dist/index.html" \
    || die 'the UI bundle is not self-contained (external script)'
python3 - "$tmp/ui/dist/index.html" <<'PY'
import sys
data = open(sys.argv[1], 'rb').read()
assert all(b < 128 for b in data), 'the UI bundle contains non-ASCII bytes'
PY

echo "assistant tests passed"
