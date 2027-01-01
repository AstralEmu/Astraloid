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
    'min_sdk_version: "31"' \
    'target_sdk_version: "current"' \
    'name: "privapp-permissions-thor-assistant"' \
    'name: "default-permissions-thor-assistant"' \
    'name: "astraloid-hardware-gid"' \
    'src: "permissions/astraloid-hardware-gid.xml"' \
    'filename_from_src: true' \
    '"astraloid-hardware-gid",'; do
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
    'android.permission.REBOOT',
    'android.permission.MANAGE_ACTIVITY_TASKS',
    'android.permission.WRITE_SECURE_SETTINGS',
    'android.permission.NETWORK_SETTINGS',
    'android.permission.MODIFY_AUDIO_SETTINGS',
):
    assert name in uses, 'missing uses-permission ' + name
sdk = m.find('uses-sdk')
assert sdk is not None and sdk.get(A + 'minSdkVersion') == '31', 'minSdk must be 31'
assert sdk.get(A + 'targetSdkVersion') is None, 'targetSdk belongs to Android.bp (current)'
assert m.get(A + 'sharedUserId') is None, 'the app must not share the system UID (WebView refuses it)'
perms = {p.get(A + 'name'): p for p in m.findall('permission')}
control = perms.get('com.thor.assistant.permission.CONTROL_INPUT')
assert control is not None, 'missing CONTROL_INPUT permission declaration'
assert control.get(A + 'protectionLevel') == 'signature'
hardware = perms.get('com.astraloid.permission.HARDWARE')
assert hardware is not None, 'missing HARDWARE permission declaration'
assert hardware.get(A + 'protectionLevel') == 'signature', 'HARDWARE must be signature'
assert 'com.astraloid.permission.HARDWARE' in uses, 'the app must request its HARDWARE permission'
application = m.find('application')
assert application.get(A + 'allowBackup') == 'false'
# Owner rule: no notification. As in the Magisk module the right is never requested.
assert 'android.permission.POST_NOTIFICATIONS' not in uses, 'POST_NOTIFICATIONS must not be requested'
assert application.get(A + 'persistent') is None, 'the module app is not persistent'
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
    'android.permission.INJECT_EVENTS',
    'android.permission.MODIFY_AUDIO_ROUTING',
    'android.permission.MODIFY_DAY_NIGHT_MODE',
    'android.permission.REBOOT',
    'android.permission.SYSTEM_ALERT_WINDOW',
    'android.permission.WRITE_SECURE_SETTINGS',
    'android.permission.WRITE_SETTINGS',
    'android.permission.NETWORK_SETTINGS',
}
dflt = ET.parse(app + '/permissions/default-permissions-thor-assistant.xml').getroot()
exc = dflt.find('exception')
assert exc.get('package') == 'com.thor.assistant'
assert {p.get('name') for p in exc.findall('permission')} == {
    'android.permission.POST_NOTIFICATIONS',
}
gid = ET.parse(app + '/permissions/astraloid-hardware-gid.xml').getroot()
gid_perm = gid.find('permission')
assert gid_perm is not None and gid_perm.get('name') == 'com.astraloid.permission.HARDWARE'
gid_group = gid_perm.find('group')
assert gid_group is not None and gid_group.get('gid') == 'system_ext_astraloid_hw'
PY

# Java: the 3-arg startForeground and the
# signature permission on the button broadcast are present. The settings/input
# su engine stays for L7.
js=$app/src/com/thor/assistant/ThorJsBridge.java
svc=$app/src/com/thor/assistant/ThorAssistantService.java
lacks "$js" 'PowerManager' 'ThorJsBridge (no OLED repair poweroff)'
lacks "$js" 'startOledRepair' 'ThorJsBridge (the OLED repair is gone)'
lacks "$js" 'reboot -p' 'ThorJsBridge'
lacks "$js" '"/product/bin/su", "-c"' 'ThorJsBridge'
has "$svc" 'ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE' 'ThorAssistantService'
has "$svc" 'android.Manifest.permission.DUMP, null, Context.RECEIVER_EXPORTED);' 'ThorAssistantService'
has "$svc" 'ActivityTaskManager.getInstance().registerTaskStackListener' 'ThorAssistantService'
has "$svc" 'onTaskMovedToFront' 'ThorAssistantService'
has "$svc" 'taskInfo.topActivity' 'ThorAssistantService'
has "$svc" 'Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES' 'ThorAssistantService'
# F18: the key service is added once, then a marker records that this app did
# it. An absent entry after that means the user removed it on purpose, so the
# boot-time repair must not re-add it and undo their choice. The marker is
# recorded for a list that was already on too (an install upgraded from the old
# module), and the whole repair waits for the unlocked store: before unlock the
# secure list reads empty, so a write would drop the other services and record
# an enable that never happened.
has "$svc" 'getSharedPreferences(' 'ThorAssistantService (key service marker)'
has "$svc" 'key_service_enabled_by_app' 'ThorAssistantService (key service marker)'
has "$svc" 'isUserUnlocked()' 'ThorAssistantService (key service before unlock)'
python3 - "$svc" <<'PY'
import sys
src = open(sys.argv[1]).read()
gate = src.index('getBoolean(')
write = src.index('Settings.Secure.putString(')
record = src.index('putBoolean(')
assert gate < write < record, 'the marker must gate the accessibility write and record it'
start = src.index('if (!present) {')
span = src[start:record]
assert span.count('{') == span.count('}'), \
    'the marker must also be recorded when the service was already enabled'
PY
lacks "$svc" 'action.tcc.button.key.event' 'ThorAssistantService'
lacks "$svc" 'FOREGROUND_PACKAGE_CHANGED' 'ThorAssistantService'
lacks "$svc" 'registerReceiver(tccReceiver' 'ThorAssistantService'
key=$app/src/com/thor/assistant/ThorKeyService.java
[ -f "$key" ] || die 'ThorKeyService.java is missing'
has "$key" 'extends AccessibilityService' 'ThorKeyService'
has "$key" 'FLAG_REQUEST_FILTER_KEY_EVENTS' 'ThorKeyService'
has "$key" 'KeyEvent.KEYCODE_F24' 'ThorKeyService'
has "$key" 'public boolean onKeyEvent' 'ThorKeyService'
has "$key" 'KeyEvent.KEYCODE_APP_SWITCH' 'ThorKeyService (long press opens recents)'
has "$key" 'INJECT_INPUT_EVENT_MODE_ASYNC' 'ThorKeyService (recents through injection)'
# Button mode (tk-3533c1): optional, off by default, HOME drives the top panel
# and BACK the bottom one. The press logic has no platform dependency and runs
# on the host; the service only feeds it gamepad keys and injects the result.
command -v javac >/dev/null || die 'a JDK (javac) is required for the button mode test'
button=$(mktemp -d)
javac -d "$button" "$app/src/com/thor/assistant/ButtonMode.java" \
    "$root/tests/assistant/ButtonModeTest.java" || die 'the button mode test does not compile'
java -cp "$button" com.thor.assistant.ButtonModeTest || die 'the button mode test failed'
rm -rf "$button"
for want in \
    'KeyEvent.KEYCODE_HOME' \
    'KeyEvent.KEYCODE_BACK' \
    'InputDevice.SOURCE_GAMEPAD' \
    'getBoolean(ButtonMode.PREF, false)' \
    'ThorDisplays.secondary(this)' \
    'Display.DEFAULT_DISPLAY' \
    'setDisplayId(' \
    'ViewConfiguration.getLongPressTimeout()'; do
    has "$key" "$want" 'ThorKeyService (button mode)'
done
has "$js" 'public boolean getButtonMode()' 'ThorJsBridge (button mode)'
has "$js" 'getBoolean(ButtonMode.PREF, false)' 'ThorJsBridge (button mode off by default)'
has "$js" 'public void setButtonMode(boolean enabled)' 'ThorJsBridge (button mode)'
has "$app/ui/src/App.tsx" 'bridge()?.setButtonMode(' 'App.tsx (button mode toggle)'
has "$app/ui/src/App.tsx" 'b.getButtonMode()' 'App.tsx (button mode state)'
has "$app/AndroidManifest.xml" 'android.permission.INJECT_EVENTS' 'manifest (recents injection)'
has "$app/permissions/privapp-permissions-thor-assistant.xml" 'android.permission.INJECT_EVENTS' 'privapp allowlist'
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

# Development hooks follow the build: the DevTools socket and the ADB debug
# receiver are off in a release build (tk-a1ba70, audit F4/F17). WebView.java
# states that remote debugging "allows the state of any WebView in the app to
# be inspected and modified by the user via adb ... a security liability and
# should not be enabled in production builds"; the receiver is a second path
# into the same bridge. DebugMode turns them on for a debuggable app (the eng
# and userdebug builds set the flag) or on a deliberate ro.thor.assistant.debug.
dbg=$app/src/com/thor/assistant/DebugMode.java
[ -f "$dbg" ] || die 'DebugMode.java is missing'
has "$dbg" 'ApplicationInfo.FLAG_DEBUGGABLE' 'DebugMode'
has "$dbg" '"ro.thor.assistant.debug"' 'DebugMode'
has "$dbg" 'SystemProperties.getBoolean(PROPERTY, false)' 'DebugMode'
lacks "$top" 'setWebContentsDebuggingEnabled(true)' 'ThorTopOverlay (remote debugging is unconditional)'
has "$top" 'WebView.setWebContentsDebuggingEnabled(DebugMode.enabled(context))' 'ThorTopOverlay (remote debugging follows DebugMode)'
python3 - "$svc" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
m = re.search(r'if \(DebugMode\.enabled\(this\)\) \{[^{}]*'
              r'dbgReceiver = new DebugReceiver[^{}]*'
              r'registerReceiver\(dbgReceiver, new IntentFilter\(ACTION_DEBUG\),[^{}]*'
              r'Context\.RECEIVER_EXPORTED\);', src, re.S)
assert m, 'the debug receiver is not registered inside the DebugMode guard'
PY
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

# hide() must destroy the WebView, not only removeView it: a re-added WebView
# paints nothing because its Chromium renderer dies with the detached view, so
# after a dream cycle the window is back in dumpsys and the panel shows the app
# behind it (console 156ea02, ROM c02e22c, tk-bfe1ef). show() must therefore
# build a fresh view, exactly as ThorTopOverlay does for its edit window.
python3 - "$ov" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
start = src.find('public void hide()')
end = src.find('public void toggle()')
assert start >= 0 and end > start, 'ThorOverlay.hide() is missing'
hide = src[start:end]
for pat in (r'removeView\(',
            r'webView\.destroy\(\)',
            r'webView\s*=\s*null',
            r'windowManager\s*=\s*null',
            r'windowContext\s*=\s*null',
            r'initialized\s*=\s*false',
            r'pageLoaded\s*=\s*false'):
    assert re.search(pat, hide), 'ThorOverlay.hide(): %s is missing' % pat
show = src[src.find('public void show()'):start]
assert 'init();' in show, 'ThorOverlay.show() does not rebuild a hidden overlay'
PY
has "$top" 'ThorDisplays.primary(context)' 'ThorTopOverlay'
lacks "$top" 'getDisplay0' 'ThorTopOverlay'
if grep -Eq 'getDisplayId[[:space:]]*\(\)[[:space:]]*==[[:space:]]*[0-9]' \
        "$disp" "$ov" "$top"; then
    die 'a display id is still hardcoded'
fi

# Every overlay window covers its whole panel. With the default insets a window
# stops above the navigation bar: on display 0 the gesture bar is transparent,
# so the app behind showed through a 48 px strip (tk-f30e33, console 156ea02,
# dumpsys window displays: navigationBars frame [0,1032][1920,1080]
# visible=true). The two overlay windows opt out of both inset types and
# sides; a new one must do the same.
python3 - "$ov" "$top" <<'PY'
import re, sys
sites = 0
for path in sys.argv[1:]:
    src = open(path).read()
    for m in re.finditer(r'new WindowManager\.LayoutParams\(', src):
        add = src.find('addView(', m.end())
        assert add > m.end(), path + ': a LayoutParams never reaches the window manager'
        window = src[m.start():add]
        assert '.setFitInsetsTypes(0)' in window, path + ': an overlay fits the system-bar insets'
        assert '.setFitInsetsSides(0)' in window, path + ': an overlay fits the system-bar sides'
        sites += 1
assert sites == 2, 'expected the two overlay windows, found %d' % sites
PY

# The virtual touchscreen and the mapping page both use the measured panel size.
has "$eng" 'ThorDisplays.size(ThorDisplays.primary(context))' 'ThorMappingEngine'
lacks "$eng" 'RAW_W' 'ThorMappingEngine'
lacks "$eng" 'RAW_H' 'ThorMappingEngine'
# A remap acts as the built-in pad: the per-game profile is merged over the
# controller style instead of the style hiding the saved per-game file.
has "$eng" 'LayoutMerge.merge(perApp, ctrlStyleEntries)' 'ThorMappingEngine'
lacks "$eng" 'loadLayout(ctrlStyleEntries, true);' 'ThorMappingEngine'
has "$app/src/com/thor/assistant/LayoutMerge.java" 'public static List<MappingEntry> merge' 'LayoutMerge'
# Mapping profiles are independent (tk-c1fb85): saving a slot no longer copies
# itself into pkg.json, which is the default profile's own file, and the engine
# applies the profile the user picked.
lacks "$app/ui/src/App.tsx" 'saveLayout(pkg, json)' 'App.tsx (a slot save must not overwrite the default profile)'
has "$app/ui/src/App.tsx" 'bridge()?.setActiveLayout(pkg, currentSlot)' 'App.tsx (the saved slot becomes the game profile)'
# Only the check mark changes the game profile (tk-bdf9b4): browsing the menu
# and then cancelling must keep the last validated one.
lacks "$app/ui/src/App.tsx" 'setActiveLayout(pkg, slot)' 'App.tsx (picking a profile must not validate it)'
has "$app/ui/src/App.tsx" 'bridge()?.getActiveLayout(pkg)' 'App.tsx (the editor opens on the validated profile)'
has "$app/ui/src/App.tsx" 'bridge()?.renameProfile(pkg, currentSlot' 'App.tsx (rename)'
has "$app/ui/src/App.tsx" 'bridge()?.deleteProfile(pkg, currentSlot)' 'App.tsx (delete)'
has "$app/ui/src/App.tsx" "aria-label={t('ui.renameProfile')}" 'App.tsx (icon-only rename)'
has "$app/ui/src/App.tsx" "aria-label={deleteArmed ? t('ui.confirmDelete') : t('ui.deleteProfile')}" 'App.tsx (icon-only delete)'
has "$js" 'public boolean setActiveLayout(String pkg, String slot)' 'ThorJsBridge'
has "$js" 'public String getActiveLayout(String pkg)' 'ThorJsBridge'
has "$js" 'public boolean renameProfile(String pkg, String from, String to)' 'ThorJsBridge'
has "$js" 'public boolean deleteProfile(String pkg, String slot)' 'ThorJsBridge'
has "$eng" 'profiles().readActive(currentPkg)' 'ThorMappingEngine (the active profile is loaded)'
has "$app/src/com/thor/assistant/LayoutProfiles.java" 'pkg + ".slot"' 'LayoutProfiles (profile pointer file)'
lacks "$eng" '1080' 'ThorMappingEngine'
lacks "$eng" '1920' 'ThorMappingEngine'
has "$js" 'public int getDisplayWidth()' 'ThorJsBridge'
has "$js" 'public int getDisplayHeight()' 'ThorJsBridge'
lacks "$app/ui/src/App.tsx" 'DISPLAY_W = 1080' 'App.tsx'
lacks "$app/ui/src/App.tsx" 'DISPLAY_H = 1920' 'App.tsx'
has "$app/ui/src/App.tsx" 'getDisplayWidth()' 'App.tsx'
has "$app/ui/src/App.tsx" 'getDisplayHeight()' 'App.tsx'


# L14: hardware control without AYN settings keys and without su. The app runs
# at a normal app UID with the hardware supplementary GID, writes only the sysfs
# nodes proved in docs/hardware.md, and uses framework APIs for the rest.
for want in \
    '/sys/class/leds' \
    'multi_intensity' \
    'setBrightness(panel.getDisplayId(), value)' \
    'setPanelBrightness(ThorDisplays.primary(context), Math.min(255, clamped) / 255f)' \
    'setPanelBrightness(ThorDisplays.secondary(context), bottomSysfs(clamped) / 4095f)' \
    '/sys/class/hwmon' \
    '"pwm-fan"' \
    '"pwm1"' \
    'AudioManager' \
    'Settings.System'; do
    has "$js" "$want" 'ThorJsBridge (L14)'
done
# The AYN settings keys have no reader on LineageOS: every restored control is
# implemented by the app, never by writing a key nothing consumes.
for gone in \
    'dual_screen_display_mode' 'sys.temp.disabled.touch' \
    'screen_focus_lock' 'secondary_screen_volume_level' 'trigger_input_mode' \
    'global_gamepad_to_mouse_mode' 'tcc_theme_mode' \
    'Runtime.getRuntime' 'ProcessBuilder' 'exec(' 'shell('; do
    lacks "$js" "$gone" 'ThorJsBridge (L14)'
done

# The panel has the module's sections, and every control calls a bridge method
# the app implements.
ui=$app/ui/src/App.tsx
src=$app/src/com/thor/assistant
# Every visible title and slider label is a translated string (tk-fe6926): the
# English text lives in i18n.ts only, and acronyms such as FPS or GPU read the
# same in every language, so they stay literals.
for key in ui.controllerStyle ui.triggerMode ui.displayMode ui.volume \
    ui.brightness ui.focusLock ui.ambientLight ui.buttonMode ui.theme; do
    has "$ui" "t('$key')" 'App.tsx (module UI)'
done
has "$ui" '<SectionTitle>FPS</SectionTitle>' 'App.tsx (module UI)'
for label in "label={t('ui.both')} value={vBoth}" "label={t('ui.top')} value={vTop}" \
    "label={t('ui.bottom')} value={vBot}" "label: 'GPU'"; do
    has "$ui" "$label" 'App.tsx (module UI)'
done
lacks "$ui" 'setFanMode' 'App.tsx (the module UI has no fan control)'
while read -r method; do
    grep -Eq "public [A-Za-z]+(\[\])? $method\(" "$js" \
        || die "the UI calls $method, which the bridge does not implement"
done < <(grep -rhoE 'bridge\(\)\?\.[A-Za-z]+|b\.(get|set)[A-Za-z]+' "$app/ui/src" \
    | sed -E 's/.*\.//' | sort -u)

# The pack writer is the only component allowed into other apps' data.
writer=$app/pack-writer/AndroidManifest.xml
has "$writer" 'android.permission.ACCESS_MTP' 'pack writer manifest'
lacks "$writer" 'android.permission.INTERNET' 'pack writer (no network)'
lacks "$app/AndroidManifest.xml" 'android.permission.ACCESS_MTP' 'assistant (no right on other apps)'
has "$app/pack-writer/src/com/thor/assistant/PackWriterProvider.java" 'enforceCallingPermission' 'pack writer caller check'
has "$app/Android.bp" '"ThorPackWriter"' 'Android.bp (the writer ships with the assistant)'

# ── Config packs (tk-98547f) ─────────────────────────────────────────────────
# Host tests of the resolution, the archive, the three-way merge, the per-file
# decision and the shared-storage store: the same classes the app runs.
pack_work=$(mktemp -d "${TMPDIR:-/tmp}/thor-packs.XXXXXX")
pack_src=$src
javac -Xlint:all -Werror -J-Dpack.repo="$root" -d "$pack_work" \
    "$pack_src/Json.java" "$pack_src/PackManifest.java" "$pack_src/PackDiff.java" \
    "$pack_src/PackMerge.java" "$pack_src/PackApply.java" \
    "$pack_src/PackArchive.java" "$pack_src/PackSources.java" "$pack_src/PackClient.java" \
    "$pack_src/PackStore.java" "$pack_src/PackRefresh.java" \
    "$root/tests/assistant/PackRefreshTest.java" \
    "$app/pack-writer/src/com/thor/assistant/PackPolicy.java" \
    "$root/tests/assistant/PackPolicyTest.java" \
    "$root/tests/assistant/PackManifestTest.java" "$root/tests/assistant/PackDiffTest.java" \
    "$root/tests/assistant/PackMergeTest.java" "$root/tests/assistant/PackApplyTest.java" \
    "$root/tests/assistant/PackArchiveTest.java" "$root/tests/assistant/PackStoreTest.java" \
    "$root/tests/assistant/PackClientTest.java" \
    || die 'the config pack classes do not compile on the host'
for pack_test in PackManifestTest PackDiffTest PackMergeTest PackApplyTest PackArchiveTest \
        PackStoreTest PackClientTest PackPolicyTest PackRefreshTest; do
    java -cp "$pack_work" -Dpack.repo="$root" "com.thor.assistant.$pack_test" \
        || die "$pack_test failed"
done
rm -rf "$pack_work"

# The service side of the packs (tk-211b50), on the real ConfigPacks class with
# host stand-ins for the platform: the list is loaded at service start, stays
# readable while the mirrors answer, and is checked again when the network
# comes up after boot.
service_work=$(mktemp -d "${TMPDIR:-/tmp}/thor-config-packs.XXXXXX")
mapfile -t stub_srcs < <(find "$root/tests/assistant/stubs" -name '*.java')
javac -d "$service_work" "${stub_srcs[@]}" \
    "$pack_src/Json.java" "$pack_src/PackManifest.java" "$pack_src/PackDiff.java" \
    "$pack_src/PackMerge.java" "$pack_src/PackApply.java" \
    "$pack_src/PackArchive.java" "$pack_src/PackSources.java" "$pack_src/PackClient.java" \
    "$pack_src/PackStore.java" "$pack_src/PackRefresh.java" \
    "$pack_src/ConfigPacks.java" \
    "$root/tests/assistant/ConfigPacksTest.java" \
    || die 'ConfigPacks does not compile on the host'
java -cp "$service_work" com.thor.assistant.ConfigPacksTest || die 'the config pack service test fails'
rm -rf "$service_work"

# The bottom panel's WebView is built after boot, before the first AYN press
# (tk-211b50). It is only built: the page still loads once the window is attached.
python3 - "$ov" "$svc" <<'PY'
import re, sys
overlay = open(sys.argv[1]).read()
service = open(sys.argv[2]).read()
prepare = re.search(r'public void prepare\(\) \{(.*?)\n    \}', overlay, re.S)
assert prepare and 'init();' in prepare.group(1), 'ThorOverlay.prepare() does not build the view'
assert 'addView' not in prepare.group(1) and 'loadUrl' not in prepare.group(1), \
    'ThorOverlay.prepare() must not show or load the panel'
start = service[service.find('public int onStartCommand'):service.find('public void onDestroy')]
helper = re.search(r'private void prepareOverlay\(\) \{(.*?)\n    \}', service, re.S)
assert 'prepareOverlay();' in start and helper and 'overlay::prepare' in helper.group(1) \
    and 'isUserUnlocked()' in helper.group(1), 'ThorAssistantService does not prepare the panel at start'
assert 'overlay.release()' in service[service.find('public void onDestroy'):], \
    'a prepared, never shown view is not released'
PY

# The pack writer is a separate APK: it sees only the thor-pack-storage-srcs
# filegroup and its own sources. Compile exactly that set (its Android-free
# files), so a reference to a class outside it fails here and not in the ROM build.
writer_work=$(mktemp -d "${TMPDIR:-/tmp}/thor-writer.XXXXXX")
mapfile -t shared_srcs < <(awk '/name: "thor-pack-storage-srcs"/ { in_group = 1 }
    in_group && /^}/ { exit }
    in_group && /\.java"/ { gsub(/[ ",]/, ""); print }' "$app/Android.bp")
[ "${#shared_srcs[@]}" -gt 0 ] || die 'Android.bp: thor-pack-storage-srcs lists no source'
mapfile -t own_srcs < <(grep -rL '^import android' "$app/pack-writer/src")
javac -Xlint:all -Werror -d "$writer_work" "${shared_srcs[@]/#/$app/}" "${own_srcs[@]}" \
    || die 'the pack writer does not compile from its own source set'
rm -rf "$writer_work"

# The app resolves the packs and never hardcodes a repository, a URL or a version.
[ -f "$pack_src/ConfigPacks.java" ] || die 'ConfigPacks.java is missing'
has "$js" 'configPacks.refresh()' 'ThorJsBridge (packs)'
has "$js" 'configPacks.apply(id)' 'ThorJsBridge (packs)'
has "$js" 'configPacks.deny(id)' 'ThorJsBridge (packs)'
has "$pack_src/ConfigPacks.java" '/product/etc/astraloid/config-packs.sources' 'ConfigPacks (sources file)'
lacks "$pack_src/ConfigPacks.java" 'github.com/AstralEmu' 'ConfigPacks (no repository in code)'
lacks "$pack_src/PackClient.java" 'AstralEmu/Astraloid-config-packs' 'PackClient (no repository in code)'
has "$app/AndroidManifest.xml" 'android.permission.INTERNET' 'manifest (pack download)'
has "$pack_src/ConfigPacks.java" 'getPackageInfo(pkg, 0)' 'ConfigPacks (a pack only for an installed app)'
has "$pack_src/ConfigPacks.java" 'client.catalog(source).available(this::installed)' 'ConfigPacks (packs detected per installed app)'
has "$pack_src/ConfigPacks.java" 'content.manifest.requirePackage(pack.id)' 'ConfigPacks (pack.json matches the asset package)'
has "$pack_src/ConfigPacks.java" 'worker.execute(this::runLoad)' 'ConfigPacks (the loader task is guarded)'
has "$pack_src/ConfigPacks.java" 'catch (RuntimeException e) {' 'ConfigPacks (an unchecked failure never ends the loader thread)'
has "$pack_src/PackClient.java" 'catch (RuntimeException e) {' 'PackClient (a refused network is a refused pack)'
has "$app/AndroidManifest.xml" 'android.permission.QUERY_ALL_PACKAGES' 'manifest (installed app lookup)'
lacks "$pack_src/ConfigPacks.java" 'source.id' 'ConfigPacks (no pack id from the sources file)'
lacks "$pack_src/PackSources.java" 'assetPattern' 'PackSources (no asset pattern)'
has "$pack_src/ConfigPacks.java" 'getApplicationIcon(pack.id)' 'ConfigPacks (real app icon)'
has "$pack_src/ConfigPacks.java" 'info.loadLabel(pm)' 'ConfigPacks (app name)'
has "$pack_src/ConfigPacks.java" 'synchronized boolean download(String id)' 'ConfigPacks (one pack at a time)'
has "$pack_src/ConfigPacks.java" 'if (!isLinked(pack.id)) {' 'ConfigPacks (a pack not downloaded is never fetched by auto update)'
has "$js" 'downloadConfigPack' 'ThorJsBridge (download)'
has "$js" 'isConfigPacksFailed' 'ThorJsBridge (a failed pass is readable)'
has "$js" 'unlinkConfigPack' 'ThorJsBridge (unlink)'
has "$js" 'getSystemPalette' 'ThorJsBridge (system colours)'
# Ready with the console (tk-211b50): the bottom WebView is built at service
# start, and the pack list survives a start before the network is up.
has "$ov" 'public void prepare()' 'ThorOverlay (WebView built ahead)'
has "$svc" 'mainHandler.post(overlay::prepare)' 'ThorAssistantService (WebView built at start)'
has "$pack_src/ConfigPacks.java" 'registerDefaultNetworkCallback(network)' 'ConfigPacks (the network callback is registered)'
has "$pack_src/ConfigPacks.java" 'NET_CAPABILITY_VALIDATED' 'ConfigPacks (the retry rides the validated network alone)'
has "$pack_src/ConfigPacks.java" 'if (pass.failed()) refresh();' 'ConfigPacks (the validated transition retries a failed pass)'
has "$pack_src/ConfigPacks.java" 'main.postDelayed(retry, delay);' 'ConfigPacks (the backoff of a failed pass is scheduled)'
has "$pack_src/ConfigPacks.java" 'main.removeCallbacks(retry);' 'ConfigPacks (stop and success cancel the backoff)'
has "$pack_src/ConfigPacks.java" '"packs: check start"' 'ConfigPacks (one line at pass start)'
has "$pack_src/ConfigPacks.java" '"packs: check ok"' 'ConfigPacks (one line at pass end)'
has "$app/AndroidManifest.xml" 'android.permission.ACCESS_NETWORK_STATE' 'manifest (network callback)'
has "$pack_src/ConfigPacks.java" 'registerCallback(callback)' 'ConfigPacks (install callback)'
has "$pack_src/ConfigPacks.java" 'onPackageAdded' 'ConfigPacks (auto-apply on install)'
# The merge keeps three versions per file: base (what the last pack applied,
# with its digest), ours (on disk), theirs (the new pack).
has "$pack_src/ConfigPacks.java" 'PackApply.plan(snapshot, ours, wanted)' 'ConfigPacks (three-way plan)'
has "$pack_src/ConfigPacks.java" 'store.readBase(id, dest, record.sha256)' 'ConfigPacks (base verified by digest)'
has "$pack_src/ConfigPacks.java" 'store.writeBase(id, entry.dest, result.base)' 'ConfigPacks (base snapshot written)'
has "$pack_src/ConfigPacks.java" 'PackStore.sha256(result.base)' 'ConfigPacks (only the applied lines become the base)'
has "$pack_src/PackMerge.java" 'nextBase' 'PackMerge (the next base snapshot)'
lacks "$pack_src/ConfigPacks.java" 'setHunk' 'ConfigPacks (no per-line choice)'

# Report UI: a read-only report of what the merge did per file (lines kept,
# updated, added), icon-only apply-all / deny-all, no per-line prompt, and the
# v1 limit on screen. No colour is written in the component.
view=$app/ui/src/components/config-packs.tsx
i18n=$app/ui/src/lib/i18n.ts
[ -f "$view" ] || die 'the config pack view is missing'
for want in \
    "t('pack.applyAll')" "t('pack.denyAll')" "t('pack.kept')" "t('pack.updated')" \
    "t('pack.added')" "t('pack.limit')" 'text-pack-del' 'text-pack-add' \
    'applyConfigPack(' 'denyConfigPack(' 'aria-label=' 'tFile(file.status)' \
    'downloadConfigPack(' 'unlinkConfigPack(' 'setConfigPackAuto(' 'refreshConfigPacks(' \
    'UnlinkIcon' 'Download01Icon' 'RefreshIcon' 'pack.linked' 'pack.icon' 'retryOnOpen('; do
    has "$view" "$want" 'config-packs.tsx'
done
has "$app/ui/src/lib/pack-sync.ts" 'isConfigPacksFailed()' 'pack-sync.ts'
# Touch targets (tk-ac3a01): Settings measures 48 dp buttons on the console
# (bottom panel: 1 px = 0.0605 mm, so 48 dp = 96 px = 5.8 mm). A pack row is a
# 56 dp list row, its app tile 32 dp, its action icon 20 dp; the round buttons
# are 48 dp and no control falls back to the shadcn 28/36 dp sizes.
for want in 'h-14 w-full' 'h-12 px-4' 'size-12' 'size-8 shrink-0' 'size={20}'; do
    has "$view" "$want" 'config-packs.tsx (touch target)'
done
lacks "$view" 'icon-sm' 'config-packs.tsx (no 28 dp icon button)'
lacks "$view" 'h-9 w-full' 'config-packs.tsx (no 36 dp row)'
lacks "$view" 'h-18' 'config-packs.tsx (no 72 dp row)'
lacks "$view" 'size-16' 'config-packs.tsx (no 64 dp button)'
lacks "$view" 'setConfigPackHunk' 'config-packs.tsx (no per-line choice)'
lacks "$view" "segment" 'config-packs.tsx (no line segments on screen)'
lacks "$view" 'side-by-side' 'config-packs.tsx (read-only report)'
if grep -nE '#[0-9a-fA-F]{3,8}|hsl\(' "$view"; then
    die 'config-packs.tsx writes a colour instead of a theme token'
fi

# Every screen takes the system palette (tk-ac3a01): the root module reads the
# Material roles from the bridge before React renders, index.css binds them per
# light/dark class, and no screen keeps a colour of its own.
pal=$app/ui/src/lib/palette.ts
css=$app/ui/src/index.css
mk=$app/ui/src/components/mapping-keys.tsx
[ -f "$pal" ] || die 'the palette module is missing'
for want in 'getSystemPalette' 'roles' '--sys-' 'applyColorScheme' 'initSystemTheme' \
    'useColorScheme' 'cssColor'; do
    has "$pal" "$want" 'lib/palette.ts'
done
# In System mode the light/dark class comes from the platform's resolved night
# bit, not from the WebView media query: a service-owned window keeps its own
# theme, so prefers-color-scheme answered "light" while Android was dark and the
# panel went white on a black OS (console 156ea02, owner report 2026-12-16).
has "$pal" 'isNightMode' 'lib/palette.ts (night bit from the platform)'
has "$js" 'public boolean isNightMode()' 'ThorJsBridge (resolved night bit)'
# An open panel follows a theme change without being reopened: the two overlays
# re-apply the palette from onConfigurationChanged.
for overlay in ThorOverlay.java ThorTopOverlay.java; do
    has "$app/src/com/thor/assistant/$overlay" 'window.__thorTheme' "$overlay (live theme)"
    has "$app/src/com/thor/assistant/$overlay" 'registerComponentCallbacks' "$overlay (config change)"
done
has "$pal" '__thorTheme' 'lib/palette.ts (re-apply hook)'
has "$app/ui/src/main.tsx" 'initSystemTheme()' 'main.tsx (palette applied at the root)'
# Measured on the console (2026-12-15), Settings on the top panel: its window
# is the surface_container role, its list cards and tiles the surface_bright
# role, its search field surface_container_lowest; the roles are the ones this
# app resolves itself (DevTools palette of the same WebView).
for want in '--background: var(--md-surface-container);' '--card: var(--md-surface-bright);' \
    '--popover: var(--md-surface-container-high);' '--primary: var(--md-primary);' \
    '--md-surface-bright: var(--sys-surface_bright-dark, Canvas);' \
    '--md-surface-container-lowest: var(--sys-surface_container_lowest-light, Canvas);' \
    '--secondary: var(--md-secondary-container);' '--border: var(--md-outline-variant);' \
    '--sys-surface-light' '--sys-surface-dark' '--sys-primary-dark'; do
    has "$css" "$want" 'index.css (system role token)'
done
for screen in "$ui" "$mk"; do
    if grep -nE '#[0-9a-fA-F]{3,8}|hsl\(' "$screen"; then
        die "$screen writes a colour instead of a system token"
    fi
done
# index.css binds the shadcn and drawing tokens to the system roles: a literal
# there would keep one screen of the app off the palette. The two controller brand
# colours are the exception the owner ordered on 2026-12-16 (Nintendo red, Xbox
# green, like the TDP control): a pad is identified by its maker's colour, which no
# wallpaper palette can supply. They are allowed by their exact line and nothing
# else is, so every other colour still has to be a system role.
python3 - "$css" <<'PY'
import re
import sys

path = sys.argv[1]
lines = open(path, encoding="utf-8").read().splitlines()
brand = {"--glyph-nintendo: #e60012;", "--glyph-xbox: #107c10;"}
present = {line.strip() for line in lines}
missing = brand - present
assert not missing, "the controller brand colours changed: %s" % sorted(missing)
colour = re.compile(r"#[0-9a-fA-F]{3,8}|hsl\(")
offenders = [line for line in lines if colour.search(line) and line.strip() not in brand]
assert not offenders, "index.css writes a colour instead of a system role: %s" % offenders[:3]
PY
has "$css" '--glyph-nintendo: #e60012;' 'index.css (Nintendo brand colour)'
has "$css" '--glyph-xbox: #107c10;' 'index.css (Xbox brand colour)'
has "$mk" 'var(--kb-key)' 'mapping-keys.tsx (keyboard from the system roles)'
has "$mk" 'var(--kb-key-bound)' 'mapping-keys.tsx (bound key from the system roles)'
# The keyboard keys are touch targets too: 48 dp tall like every other control.
# 19 columns of 48 dp need 1056 dp and the popup has 928, so a key is 40 dp wide
# (the proportion of a system keyboard) and the drawing is fitted to the room
# left instead of being clipped at the popup edge.
has "$mk" 'const UNIT = 40' 'mapping-keys.tsx (40 dp wide keys)'
has "$mk" 'const ROW_H = 48' 'mapping-keys.tsx (48 dp tall keys)'
has "$ui" 'function FitBox' 'App.tsx (the drawings are fitted, not clipped)'
has "$app/ui/src/components/ui/slider.tsx" 'relative flex min-h-12 w-full' 'slider.tsx (48 dp slider)'
has "$pack_src/ConfigPacks.java" '"surface", "surface_bright", "surface_dim"' \
    'ConfigPacks (the surface roles Settings uses)'
has "$ui" '--chart-cpu' 'App.tsx (rings from the system roles)'
has "$ui" 'applyColorScheme(mode)' 'App.tsx (the Theme control repaints the tokens)'
# 48 dp in the shared primitives and on every tab, 56 dp rows.
has "$app/ui/src/components/ui/button.tsx" "'h-12 gap-2 px-5 text-base" 'button.tsx (48 dp default)'
has "$app/ui/src/components/ui/button.tsx" "icon: 'size-12'" 'button.tsx (48 dp icon)'
has "$app/ui/src/components/ui/toggle.tsx" "'h-12 min-w-12 px-4 has-data" 'toggle.tsx (48 dp)'
has "$app/ui/src/components/ui/tabs.tsx" 'group-data-horizontal/tabs:h-12' 'tabs.tsx (48 dp tab)'
has "$app/ui/src/components/ui/tabs.tsx" 'after:h-[3px]' 'tabs.tsx (Material 3 indicator)'
has "$ui" 'className="h-12 p-0 gap-1 w-full justify-start bg-transparent"' 'App.tsx (48 dp tab bar)'
# The Display Mode tiles are controls too: three Cards sized by their own
# padding measured 88 px = 44 dp on the console (156ea02), the only control
# under 48 dp. They carry the shared h-12 like every other control.
has "$ui" "'h-12 cursor-pointer transition-colors'" 'App.tsx (48 dp Display Mode tile)'
# Typography: Settings draws with the platform face (Roboto, reached through
# system-ui); the bundled Outfit and Geist Mono made every screen read as a web
# page next to Settings (owner, console 156ea02). The three families resolve to
# the system stack and no font package is imported.
lacks "$css" '@fontsource' 'index.css (no bundled web font)'
for want in '--font-sans: system-ui' '--font-heading: system-ui' '--font-mono: system-ui'; do
    has "$css" "$want" 'index.css (platform typography)'
done
# A group header is plain text in Settings ("Applications ouvertes recemment",
# measured on the console): no icon, 14 sp, medium, on-surface-variant.
python3 - "$ui" <<'PY'
import re, sys

src = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r'function SectionTitle\((.*?)\)\s*\{(.*?)\n\}', src, re.S)
assert m, "SectionTitle is missing"
assert "icon" not in m.group(1), "the group header takes an icon"
body = m.group(2)
assert "HugeiconsIcon" not in body, "the group header draws an icon"
assert "text-sm" in body and "font-medium" in body, "the group header is not 14 sp medium"
assert "text-muted-foreground" in body, "the group header is not in the on-surface-variant role"
PY
# A Material 3 primary tab carries a 24 dp icon on its 48 dp tab.
python3 - "$ui" <<'PY'
import re, sys

src = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r'<TabsList[^>]*>(.*?)</TabsList>', src, re.S)
assert m, "the tab bar is missing"
icons = m.group(1).count("size={24}")
assert icons == 3, "the tab icons are not 24 dp (%d found)" % icons
PY
# No dashboard scrolls (owner order 2026-12-16, fourth time, widened to every
# dashboard). The tabs and the mapping popup lay their content out to fit the
# panel; the only vertical scrollers left are the two app lists of Packs. This
# replaces the assertion that the tabs must carry overflow-y-auto.
python3 - "$ui" "$app/ui/src/components/config-packs.tsx" <<'PY'
import re, sys

src = open(sys.argv[1], encoding="utf-8").read()
for tab in ("hw", "ctrl"):
    m = re.search(r'TabsContent\s+value="%s"\s+className="([^"]*)"' % tab, src)
    assert m, "the %s tab is missing" % tab
    assert "overflow-y-auto" not in m.group(1), "the %s tab scrolls vertically" % tab
    assert "overflow-hidden" in m.group(1), "the %s tab does not clip to the panel" % tab
popup = re.search(r'pt-2\.5 pb-3 flex flex-col gap-2 ([^"]*)"', src)
assert popup and "overflow-y-auto" not in popup.group(1), "the mapping popup scrolls vertically"
packs = open(sys.argv[2], encoding="utf-8").read()
assert packs.count("overflow-y-auto") == 2, "the two app lists of Packs must keep their own scroll"
PY
# The Java side resolves the Material roles, not only the 13 reference tones.
has "$pack_src/ConfigPacks.java" '"system_" + role + "_light"' 'ConfigPacks (light role colours)'
has "$pack_src/ConfigPacks.java" '"system_" + role + "_dark"' 'ConfigPacks (dark role colours)'
has "$pack_src/ConfigPacks.java" 'ROLES' 'ConfigPacks (role names)'
has "$app/ui/src/index.css" '--color-pack-add: var(--pack-add);' 'index.css (theme token)'
has "$app/ui/src/index.css" '--color-pack-del: var(--pack-del);' 'index.css (theme token)'
has "$i18n" "'pack.applyAll':" 'i18n (English key)'
has "$i18n" "'pack.file.large':" 'i18n (too-large outcome)'
# The English source stays plain English: the translations are generated data in
# ui/src/lib/locales/<tag>.json, one file per Android locale, checked by
# tests/i18n/test.sh. No language switch, no accented character, no French word
# in the source.
lacks "$i18n" 'french' 'i18n (no French dictionary)'
lacks "$i18n" 'getLanguage' 'i18n (no language switch)'
lacks "$js" 'getLanguage' 'ThorJsBridge (no language switch)'
lacks "$app/ui/src/App.tsx" 'getLanguage' 'App.tsx (no language switch)'
lacks "$view" 'Checkbox' 'config-packs.tsx (Auto is a button, not a checkbox row)'
python3 - "$i18n" "$view" <<'PY'
import re, sys
french = re.compile(
    r"\b(le|la|les|des|du|une|un|pour|avec|sans|dans|aucun|aucune|tout|tous|toutes|"
    r"appliquer|appliqu\w*|refuser|fermer|voir|valider|annuler|fichiers?|conserv\w*|"
    r"paquets?|configurations? de|mises?|ajout\w*|supprim\w*|retir\w*|v\w*rifi\w*|"
    r"modifi\w*|erreur|echec|attente|disponible|telecharg\w*|actualiser)\b",
    re.I)
for path in sys.argv[1:]:
    text = open(path, 'rb').read().decode('utf-8')
    if any(ord(c) > 127 for c in text):
        raise SystemExit(path + ': non-ASCII character (the packs UI is English only)')
    for number, line in enumerate(text.splitlines(), 1):
        for literal in re.findall(r"'([^'\n]*)'|`([^`\n]*)`", line):
            for part in literal:
                hit = french.search(part)
                if hit:
                    raise SystemExit('%s:%d: French word "%s" in the packs UI' % (path, number, hit.group(0)))
PY

# The docs state the format, the conflict choice and the v1 limit.
packs_doc=$root/docs/Technique-Config-Packs.md
[ -f "$packs_doc" ] || die 'docs/Technique-Config-Packs.md is missing'
for want in 'pack.json' 'config-packs.sources' 'SHA-256' 'shared storage' \
    '/data/data' 'out of scope' 'LauncherApps' 'three-way' 'base snapshot' \
    'tests/assistant/PackManifestTest.java'; do
    has "$packs_doc" "$want" 'docs/Technique-Config-Packs.md'
done

# Display mode: black window per disabled panel, backlight off, AYN restore.
screens=$src/ThorScreenControls.java
has "$screens" 'TYPE_SECURE_SYSTEM_OVERLAY' 'display mode'
has "$js" 'screens.applyBlanking(mode)' 'display mode'
has "$js" 'setPanelBrightness(ThorDisplays.secondary(context), 0f)' 'display mode'
has "$app/AndroidManifest.xml" 'android.permission.CONTROL_DISPLAY_BRIGHTNESS' 'brightness'
for t in vendor_sysfs_ayn_leds vendor_sysfs_joystick; do
    has "$root/overlay/sepolicy/vendor/astraloid_mls.te" "typeattribute $t mlstrustedobject;" 'MLS write'
done
has "$root/overlay/sepolicy/thor_assistant.te" 'type thor_sysfs_fan, fs_type, sysfs_type, mlstrustedobject;' 'MLS write'
has "$src/ThorAssistantService.java" 'isBottomScreenOff()' 'display mode (AYN button)'
# Focus lock and theme.
has "$screens" 'addUniqueIdAssociationByDescriptor' 'focus lock'
# The game only sees the virtual gamepad once a mapping layout is loaded, so the
# lock must bind it too: filtering virtual devices made the control inert for
# the player (tk-617240, owner: auto broken).
lacks "$screens" 'device.isVirtual()' 'focus lock (virtual gamepads are locked too)'
lacks "$screens" 'BOOT_COUNT' 'focus lock (the choice of the user survives a reboot)'
has "$screens" 'setNightMode' 'theme'
# Trigger mode: driver attribute, handed over by the helper, allowed by policy.
node=/sys/class/moorechip-joystick/joystick/triggers
has "$js" "$node" 'trigger mode'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" "$node" 'trigger mode'
has "$root/overlay/sepolicy/thor_hardware.te" 'allow thor_hardware vendor_sysfs_joystick_type:file setattr;' 'trigger mode'
has "$root/overlay/sepolicy/thor_assistant.te" 'rw_dir_file(thor_assistant_app, vendor_sysfs_joystick_type)' 'trigger mode'
# Bottom volume.
has "$src/ThorBottomVolume.java" 'getPlayerProxy().setVolume(' 'bottom volume'
has "$src/ThorBottomVolume.java" 'getAllRootTaskInfosOnDisplay' 'bottom volume'
has "$src/ThorAssistantService.java" 'onTasksChanged()' 'bottom volume'
# GPU ring.
has "$root/overlay/sepolicy/public/attributes" 'attribute thor_gpu_reader;' 'GPU policy'
has "$root/overlay/sepolicy/public/attributes" 'attribute thor_sysfs_reader;' 'panel sysfs policy'
has "$root/overlay/BoardConfigExtra.mk" 'SYSTEM_EXT_PUBLIC_SEPOLICY_DIRS += vendor/extra/sepolicy/public' 'GPU policy'
has "$root/overlay/sepolicy/thor_assistant.te" 'typeattribute thor_assistant_app thor_gpu_reader;' 'GPU policy'
has "$root/overlay/sepolicy/vendor/astraloid_gpu.te" 'r_dir_file(thor_gpu_reader, vendor_sysfs_kgsl)' 'GPU policy'
# Module background duties.
has "$src/ThorDeviceServices.java" 'setUserPreferredDisplayMode' 'FPS sync'
has "$src/ThorDeviceServices.java" 'shutdown(false, null, false)' 'battery watchdog'
# Signature and privileged permissions the controls need.
for perm in INTERNAL_SYSTEM_WINDOW ASSOCIATE_INPUT_DEVICE_TO_DISPLAY MODIFY_DAY_NIGHT_MODE \
    MODIFY_AUDIO_ROUTING MODIFY_USER_PREFERRED_DISPLAY_MODE; do
    has "$app/AndroidManifest.xml" "android.permission.$perm" 'manifest'
done
for perm in MODIFY_DAY_NIGHT_MODE MODIFY_AUDIO_ROUTING NETWORK_SETTINGS; do
    has "$app/permissions/privapp-permissions-thor-assistant.xml" "android.permission.$perm" 'privapp'
done
has "$js" 'BatteryManager.BATTERY_PROPERTY_CAPACITY' 'ThorJsBridge (L14)'
has "$js" 'BatteryManager.EXTRA_VOLTAGE' 'ThorJsBridge (L14)'
has "$js" 'ACTION_BATTERY_CHANGED' 'ThorJsBridge (L14)'
has "$svc" 'setScanThrottleEnabled(false)' 'ThorAssistantService (wifi scan throttle default)'
has "$svc" 'astraloid_default_wifi_scan_throttle' 'ThorAssistantService (wifi scan throttle once-key)'
has "$js" '/sys/class/drm/sde-crtc-0/measured_fps' 'ThorJsBridge (module FPS readout)'
has "$root/overlay/sepolicy/vendor/astraloid_gpu.te" 'allow thor_gpu_reader vendor_sysfs_graphics:file r_file_perms;' 'FPS readout'
lacks "$js" '/sys/class/power_supply' 'ThorJsBridge (L14)'
has "$js" 'gpu_busy_percentage' 'ThorJsBridge (L14)'
has "$js" 'gpuclk' 'ThorJsBridge (L14)'
has "$js" 'public int getFanMode()' 'ThorJsBridge (L14)'
lacks "$js" 'setFanMode' 'ThorJsBridge (L14)'
has "$app/ui/src/App.tsx" "label: t('ui.fan')" 'App.tsx (L14)'

# SELinux: a dedicated app domain, canonical-path labels for backlight and fan,
# and the one-shot helper that hands the root-owned pwm1 attribute to system.
for f in \
    "$root/overlay/sepolicy/thor_assistant.te" \
    "$root/overlay/sepolicy/thor_hardware.te" \
    "$root/overlay/sepolicy/genfs_contexts" \
    "$root/overlay/sepolicy/seapp_contexts" \
    "$root/overlay/config.fs" \
    "$root/overlay/BoardConfigExtra.mk" \
    "$root/overlay/thor-assistant/permissions/astraloid-hardware-gid.xml" \
    "$root/overlay/sepolicy/vendor/astraloid_sysfs.te" \
    "$root/overlay/hardware/product.mk" \
    "$root/overlay/hardware/thor-hardware/Android.bp" \
    "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" \
    "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.rc" \
    "$root/docs/hardware.md"; do
    [ -f "$f" ] || die "L14 file is missing: $f"
done
appte=$root/overlay/sepolicy/thor_assistant.te
for want in \
    'type thor_assistant_app, domain, coredomain;' \
    'type thor_sysfs_hwmon, fs_type, sysfs_type;' \
    'r_dir_file(thor_assistant_app, thor_sysfs_hwmon)' \
    'app_domain(thor_assistant_app)' \
    'net_domain(thor_assistant_app)' \
    'rw_dir_file(thor_assistant_app, thor_sysfs_backlight)' \
    'rw_dir_file(thor_assistant_app, thor_sysfs_fan)' \
    'vendor_sysfs_ayn_leds_type' \
    'r_dir_file(thor_assistant_app, sysfs_thermal)' \
    'allow thor_assistant_app proc_stat:file r_file_perms;' \
    'allow thor_assistant_app sysfs:dir search;' \
    'allow thor_assistant_app sysfs_leds:dir search;' \
    'allow thor_assistant_app sysfs_leds:lnk_file read;'; do
    has "$appte" "$want" 'thor_assistant.te'
done
has "$appte" 'typeattribute thor_assistant_app thor_sysfs_reader;' 'thor_assistant.te (panel sysfs traversal)'
lacks "$appte" 'sysfs:dir r_dir_perms' 'thor_assistant.te'
lacks "$appte" 'typeattribute thor_assistant_app mlstrustedsubject;' 'thor_assistant.te'
lacks "$appte" 'allow thor_assistant_app system_app_data_file' 'thor_assistant.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'type thor_hardware, domain, coredomain;' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'init_daemon_domain(thor_hardware)' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'r_dir_file(thor_hardware, thor_sysfs_hwmon)' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'r_dir_file(thor_hardware, thor_sysfs_backlight)' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'allow thor_hardware sysfs:dir search;' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'typeattribute thor_hardware thor_sysfs_reader;' 'thor_hardware.te (panel sysfs traversal)'
has "$root/overlay/sepolicy/thor_hardware.te" 'allow thor_hardware sysfs_leds:dir r_dir_perms;' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'allow thor_hardware thor_sysfs_backlight:file setattr;' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'allow thor_hardware vendor_sysfs_ayn_leds_type:file setattr;' 'thor_hardware.te'
lacks "$root/overlay/sepolicy/thor_hardware.te" 'sysfs:dir r_dir_perms' 'thor_hardware.te'
has "$root/overlay/sepolicy/thor_hardware.te" 'capability { chown fowner }' 'thor_hardware.te'
for want in \
    'genfscon sysfs /devices/platform/soc/ae00000.qcom,mdss_mdp/backlight/panel0-backlight' \
    'genfscon sysfs /devices/platform/soc/ae00000.qcom,mdss_mdp/backlight/panel1-backlight' \
    'genfscon sysfs /class/backlight' \
    'genfscon sysfs /devices/virtual/hwmon' \
    'genfscon sysfs /class/hwmon' \
    'genfscon sysfs /devices/platform/soc/c42d000.qcom,spmi/spmi-0/0-01/c42d000.qcom,spmi:qcom,pm8550@1:pwm-fan@0'; do
    has "$root/overlay/sepolicy/genfs_contexts" "$want" 'genfs_contexts'
done
has "$root/overlay/sepolicy/seapp_contexts" 'domain=thor_assistant_app' 'seapp_contexts'
has "$root/overlay/sepolicy/seapp_contexts" 'user=_app seinfo=platform isPrivApp=true name=com.thor.assistant domain=thor_assistant_app type=app_data_file levelFrom=all' 'seapp_contexts'
lacks "$root/overlay/sepolicy/genfs_contexts" 'drm/card0/panel0-backlight' 'genfs_contexts'
has "$root/overlay/config.fs" '[AID_SYSTEM_EXT_ASTRALOID_HW]' 'config.fs'
has "$root/overlay/config.fs" 'value:7500' 'config.fs'
# build/make/tools/fs_config/fs_config_generator.py refuses an AID without a partition
# prefix or outside that partition's range, and bionic resolves a name of
# /system_ext/etc/group only with the system_ext_ prefix (grp_pwd.cpp). This overlay's
# groups live in system_ext (AID_SYSTEM_EXT_RESERVED: 7500-7999).
python3 -I - "$root/overlay/config.fs" <<'PY' || die 'config.fs: an AID breaks the system_ext rule'
import configparser
import sys

config = configparser.ConfigParser()
config.read(sys.argv[1], encoding='utf-8')
aids = [s for s in config.sections() if s.startswith('AID_')]
assert aids, 'no AID section'
for section in aids:
    assert section.startswith('AID_SYSTEM_EXT_'), section
    assert 7500 <= int(config[section]['value'], 0) <= 7999, section
PY
has "$root/overlay/BoardConfigExtra.mk" 'TARGET_FS_CONFIG_GEN += vendor/extra/config.fs' 'BoardConfigExtra.mk'
has "$root/overlay/sepolicy/vendor/astraloid_sysfs.te" 'allow thor_sysfs_reader vendor_sysfs_graphics:dir search;' 'astraloid_sysfs.te'
lacks "$root/overlay/sepolicy/vendor/astraloid_sysfs.te" 'allow domain ' 'astraloid_sysfs.te'
if grep -RFq 'sysfs:file' "$root/overlay/sepolicy"; then
    die 'a generic sysfs:file allow reappeared: the app writes labelled nodes only'
fi
has "$root/overlay/sepolicy/file_contexts" 'thor_hardware_exec' 'file_contexts'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" '"pwm-fan"' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" 'device/driver' 'thor-hardware-permissions'
has "$js" 'Os.readlink' 'ThorJsBridge (L14)'
has "$js" 'device/driver' 'ThorJsBridge (L14)'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" 'chown(' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" '0660' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" 'getgrnam(kGroupName)' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" '"system_ext_astraloid_hw"' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" '"/sys/class/leds"' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" '"/sys/class/backlight"' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" 'multi_intensity' 'thor-hardware-permissions'
lacks "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" '1000' 'thor-hardware-permissions'
lacks "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.cpp" '7500' 'thor-hardware-permissions'
has "$root/overlay/hardware/thor-hardware/thor-hardware-permissions.rc" 'sys.boot_completed=1' 'thor-hardware-permissions.rc'
has "$root/overlay/hardware/product.mk" 'thor-hardware-permissions' 'hardware/product.mk'

# docs/hardware.md must keep the proofs and the written reasons for every drop.
hw=$root/docs/hardware.md
for want in \
    'ueventd.ayn.rc:15-19' 'init.qcom.rc:220-223' 'sde_connector.c:244' \
    'kalamap-moorechip-thermal.dtsi:28-40' 'pwm-fan.c:436' \
    '## Dropped, with reasons' '## Unverified' \
    'dual_screen_display_mode' 'sys.temp.disabled.touch' 'screen_focus_lock' \
    'trigger_input_mode' 'global_gamepad_to_mouse_mode' 'tcc_theme_mode' \
    'secondary_screen_volume_level'; do
    has "$hw" "$want" 'docs/hardware.md'
done

# The app is part of the product; the UI bundles are generated, never committed.
has "$root/overlay/product.mk" 'ThorAssistant' 'product.mk'
[ ! -e "$app/assets/white.html" ] || die 'the removed OLED repair asset is back'
[ ! -e "$app/assets/assistant.html" ] || die 'a generated UI bundle is committed'
[ ! -e "$app/assets/mapping.html" ] || die 'a generated UI bundle is committed'

# Build image and in-container order: Node >= 22.12. The UI is built in the
# prepare phase, which mounts neither the signing keys nor the writable ccache
# (tk-65d43f); the compile phase checks the bundles and never runs npm.
has "$root/container/Containerfile" 'node_22.x' 'Containerfile'
has "$root/container/Containerfile" 'apt-get install -y --no-install-recommends nodejs' 'Containerfile'
has "$root/scripts/in-container.sh" 'npm ci --no-audit --no-fund' 'in-container.sh'
has "$root/scripts/in-container.sh" 'npm run build' 'in-container.sh'
has "$root/scripts/in-container.sh" 'major < 22 || (major == 22 && minor < 12)' 'in-container.sh'
python3 - "$root/scripts/in-container.sh" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()

def body(function):
    match = re.search(r"^%s\(\) \{\n(.*?)^\}" % function, text, re.M | re.S)
    if match is None:
        raise SystemExit("%s is missing from in-container.sh" % function)
    return match.group(1)

for function in ("do_prepare_build", "do_prepare_module"):
    function_body = body(function)
    overlay = function_body.rfind("apply_overlay /astraloid /tree")
    ui = function_body.find("build_ui")
    if not -1 < overlay < ui:
        raise SystemExit("%s: build_ui must run after apply_overlay" % function)
for function in ("do_build", "do_module"):
    function_body = body(function)
    for forbidden in ("apply_overlay /astraloid /tree", "build_ui"):
        if forbidden in function_body:
            raise SystemExit("%s: the compile phase must not call %s" % (function, forbidden))
    verify = function_body.find("verify_built_ui")
    build = function_body.find("m -j")
    if not -1 < verify < build:
        raise SystemExit("%s: verify_built_ui must run before m" % function)
PY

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

# Every screen in every locale at the panel viewport: no text overflows, wraps or is clipped.
render=0
node "$root/tests/assistant/render.mjs" "$tmp/ui/dist/index.html" || render=$?
case $render in
    0) ;;
    3) die 'a label of the UI does not fit its panel' ;;
    *) die "the render test could not run (exit $render): see the error above" ;;
esac

# Every colour class a screen writes exists in the built stylesheet: a role the
# theme does not register is silently dropped when the classes are merged, and
# the control then draws no colour at all. bg-secondary-container was such a
# name: the selected Display Mode tile rendered the page background, so the
# current mode showed nothing (console 156ea02, 2026-12-17), while the two
# unselected tiles kept their card fill.
python3 - "$tmp/ui" <<'PY'
import pathlib
import re
import sys

ui = pathlib.Path(sys.argv[1])
css = (ui / "dist/index.html").read_text(encoding="utf-8")
token = re.compile(
    r"(?<![-\w])(?:bg|text|border|ring|fill|stroke|divide|from|via|to)"
    r"-[a-z][a-z0-9]*(?:-[a-z0-9]+)*(?:/[0-9]+)?"
)
# Prefixed words that are not a colour: the layout utilities of the same family.
layout = {
    "bg-clip-padding", "border-b", "border-l", "border-l-0", "border-t", "border-t-0",
    "outline-hidden", "outline-none", "text-base", "text-center", "text-lg",
    "text-left", "text-right", "text-sm", "text-xl", "text-xs",
}
# The CSS system colours: a class that resolves without a theme entry.
stock = {"transparent", "current", "inherit", "none"}
used = set()
for path in sorted((ui / "src").rglob("*.tsx")):
    used.update(token.findall(path.read_text(encoding="utf-8")))
styles = " ".join(re.findall(r"<style[^>]*>(.*?)</style>", css, re.S))
missing = []
for name in sorted(used):
    if name in layout:
        continue
    role = name.rsplit("/", 1)[0].split("-", 1)[1]
    if role in stock:
        continue
    # A selector: the class name, its slash escaped, then '{', ',' or a state.
    needle = name.replace("/", "\\/")
    if not any(needle + sep in styles for sep in "{,:"):
        missing.append(name)
assert not missing, "the built stylesheet has no rule for %s" % ", ".join(missing)
PY

# The system status bar is a window above the bottom overlay, which covers the
# whole panel (tk-f30e33). While the bar is visible the panel starts below it
# and leaves clock and battery to it: its own header would be a second clock
# under the first (tk-12f60a). The real component is rendered, both ways.
cat > "$tmp/ui/status-bar.test.mjs" <<'JS'
import assert from 'node:assert/strict'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { createServer } from 'vite'

const server = await createServer({ server: { middlewareMode: true, ws: false }, appType: 'custom' })
try {
  // App.tsx reads window when it loads, so the page exists before the import.
  globalThis.window = { location: { search: '' } }
  const { default: App } = await server.ssrLoadModule('/src/App.tsx')
  const render = (inset) => {
    window.ThorBridge = { getStatusBarInset: () => inset }
    return renderToStaticMarkup(createElement(App))
  }
  const clock = />\d\d:\d\d</
  for (const inset of [24, 37]) {
    const under = render(inset)
    assert.doesNotMatch(under, clock, 'a second clock is drawn under the status bar')
    assert.match(under, new RegExp(`padding-top:${inset}px`), 'the content runs under the status bar')
  }
  const alone = render(0)
  assert.doesNotMatch(alone, /padding-top:[1-9]/)
  assert.match(alone, clock, 'no status bar: the panel has to show the time itself')
  assert.match(alone, /padding-top:0/, 'no status bar: nothing to leave room for')
} finally {
  await server.close()
}
JS
( cd "$tmp/ui" && node status-bar.test.mjs ) || die 'the panel content collides with the status bar'
# A row that names no app (a mirror that cannot be read) carries only its
# error: no empty icon tile and no action icon that would do nothing.
cat > "$tmp/ui/packs-rows.test.mjs" <<'JS'
import assert from 'node:assert/strict'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { createServer } from 'vite'

// usePalette reads the theme class and the bridge at render time.
globalThis.document = { documentElement: { classList: { contains: () => true } } }
// i18n.ts picks the dictionary from navigator.language at load time: pin the
// English source so these assertions do not depend on the language of the host.
Object.defineProperty(globalThis, 'navigator', { value: { language: 'en-US' }, configurable: true })
const packs = [
  { id: '', repo: '', version: '', tag: '', state: 'error', linked: false, label: '', icon: '', error: 'mirror not found', files: 0, changes: 0 },
  { id: 'com.example.app', repo: '', version: '1', tag: 'v1', state: 'idle', linked: false, label: 'Example', icon: '', error: '', files: 1, changes: 0 },
]
globalThis.window = {
  ThorBridge: {
    getSystemPalette: () => '{}',
    getConfigPacks: () => JSON.stringify(packs),
    getConfigPack: () => 'null',
    getConfigPackAuto: () => true,
    isConfigPacksLoading: () => false,
  },
}
const server = await createServer({ server: { middlewareMode: true, ws: false }, appType: 'custom' })
try {
  const { default: ConfigPacksView } = await server.ssrLoadModule('/src/components/config-packs.tsx')
  const html = renderToStaticMarkup(createElement(ConfigPacksView))
  // The message is translated (tk-fe6926): compare with the dictionary, never an English literal.

  const { t } = await server.ssrLoadModule('/src/lib/i18n.ts')
  const empty = '>' + t('pack.none') + '<'
  // A row without an app id is a failed mirror: its error is the text on the row.
  assert.match(html, />mirror not found</, 'the failed mirror is not rendered as text')
  const tiles = html.match(/class="flex size-\d+ /g) ?? []
  assert.equal(tiles.length, 1, 'only a row that names an app gets an icon tile')
  assert.ok(!html.includes(empty), 'the empty message is shown beside a compatible app')
  // Only failures (owner, 2026-12-31): the errors are the tab content, not the empty message.
  packs.splice(1)
  const failed = renderToStaticMarkup(createElement(ConfigPacksView))
  assert.match(failed, />mirror not found</, 'the failed mirror is not shown on an app-less tab')
  assert.ok(!failed.includes(empty), 'the empty message is shown where the error belongs')
  assert.doesNotMatch(failed, /class="flex size-\d+ /, 'a failed mirror got an icon tile')
  // A mirror list that is genuinely empty is the only pack.none message.
  packs.length = 0
  globalThis.window.ThorBridge.isConfigPacksLoading = () => false
  const blank = renderToStaticMarkup(createElement(ConfigPacksView))
  assert.ok(blank.includes('items-center justify-center') && blank.includes(empty),
    'the empty state does not show the translated message')
  // The first pass is still running: no verdict yet, so no empty message.
  packs.splice(0, 1, { id: '', state: 'checking', error: '' })
  const waiting = renderToStaticMarkup(createElement(ConfigPacksView))
  assert.ok(!waiting.includes(empty), 'the empty message is shown while the first check runs')
  assert.doesNotMatch(waiting, /class="flex size-\d+ /, 'a running check drew a verdict row')
  // The first check is still running: an empty list is not an answer yet.
  packs.length = 0
  globalThis.window.ThorBridge.isConfigPacksLoading = () => true
  const loading = renderToStaticMarkup(createElement(ConfigPacksView))
  assert.ok(!loading.includes(empty), 'the empty message is shown while the list loads')

} finally {
  await server.close()
}
JS
( cd "$tmp/ui" && node packs-rows.test.mjs ) || die 'a failed mirror is not rendered on the packs tab'
# Opening the tab retries a failed pass (tk-211b50): the page must read the
# state again right after the request, else the polling effect (which only
# follows a running pass) never starts and the old error stays on screen.
cat > "$tmp/ui/pack-open.test.mjs" <<'JS'
import assert from 'node:assert/strict'
import { createServer } from 'vite'

const server = await createServer({ server: { middlewareMode: true, ws: false }, appType: 'custom' })
try {
  const { retryOnOpen } = await server.ssrLoadModule('/src/lib/pack-sync.ts')
  const calls = []
  const bridge = (failed) => ({
    isConfigPacksFailed: () => failed,
    refreshConfigPacks: () => { calls.push('refresh'); return true },
  })
  assert.equal(retryOnOpen(bridge(true), () => calls.push('reload')), true)
  assert.deepEqual(calls, ['refresh', 'reload'], 'the page did not read the state after the retry request')
  calls.length = 0
  assert.equal(retryOnOpen(bridge(false), () => calls.push('reload')), false)
  assert.deepEqual(calls, [], 'a healthy tab asked for a retry')
  assert.equal(retryOnOpen(undefined, () => calls.push('reload')), false, 'no bridge must not throw')
  assert.deepEqual(calls, [])
  // A pass the service starts on its own must be seen by a tab showing the error.
  const { pollDelay } = await server.ssrLoadModule('/src/lib/pack-sync.ts')
  assert.equal(pollDelay({ loading: true, checking: false, failed: false }), 1200, 'a running pass is not followed')
  assert.equal(pollDelay({ loading: false, checking: true, failed: false }), 1200, 'a checking row is not followed')
  assert.equal(pollDelay({ loading: false, checking: false, failed: true }), 3000, 'a failed state is not watched')
  assert.equal(pollDelay({ loading: false, checking: false, failed: false }), null, 'a healthy idle tab polls')
} finally {
  await server.close()
}
JS
( cd "$tmp/ui" && node pack-open.test.mjs ) || die 'opening the packs tab does not reread the state after the retry'
# The inset is measured on the window, never assumed, and follows the bar.
for want in 'setOnApplyWindowInsetsListener' 'WindowInsets.Type.statusBars()' \
    'bridge.setStatusBarInset(' 'statusBarInset' 'getDisplayMetrics().density'; do
    has "$ov" "$want" 'ThorOverlay (status bar inset)'
done
has "$js" 'public int getStatusBarInset()' 'ThorJsBridge (status bar inset)'

# The build property drives the merged manifest. Keep it at the API level the
# window overlays need (createWindowContext with an explicit Display is API 31),
# so a later edit cannot silently reintroduce the NewApi build errors lint
# reports for ThorOverlay.java and ThorTopOverlay.java.
minsdk=$(sed -n 's/.*min_sdk_version: "\([0-9]*\)".*/\1/p' "$app/Android.bp")
(( minsdk >= 31 )) || die "min_sdk_version is $minsdk, createWindowContext(Display,...) needs 31"

# Camera service discovery (tk-3e31e4): the WebView inside the overlay windows
# runs Chromium's camera availability observer, which needs the media.camera
# service lookup. The grant must stay find-only and the manifest keeps no
# CAMERA permission, so nothing in the app can open a camera.
lacks "$app/AndroidManifest.xml" 'android.permission.CAMERA' 'camera permission'
has "$root/overlay/sepolicy/thor_assistant.te" 'allow thor_assistant_app cameraserver_service:service_manager find;' 'camera service discovery'
lacks "$root/overlay/sepolicy/thor_assistant.te" 'cameraserver_service:service_manager add' 'camera service discovery'

echo "assistant tests passed"
