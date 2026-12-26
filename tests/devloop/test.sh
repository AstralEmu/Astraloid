#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the dev loop (L27): installed-path derivation from the
# overlay Android.bp and the adb deploy helper, driven by a stub adb. No ROM
# build and no real device are used.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

assert_record() { # <label> <repository> <module> <record>
    local label=$1 repository=$2 module=$3 want=$4 got
    got=$(module_info "$repository" "$module") \
        || die "$label: cannot resolve $module"
    grep -Fqx -- "$want" <<< "$got" \
        || die "$label: missing record '$want' in: $got"
}

refute_record() { # <label> <repository> <module> <record>
    local label=$1 repository=$2 module=$3 want=$4 got
    got=$(module_info "$repository" "$module") \
        || die "$label: cannot resolve $module"
    ! grep -Fqx -- "$want" <<< "$got" \
        || die "$label: unexpected record '$want' in: $got"
}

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

# The real overlay: every source-built module derives its installed path,
# package, init service and restart kind from its own Android.bp.
assert_record "assistant apk" "$root" ThorAssistant \
    $'INSTALL\t0644\t/system_ext/priv-app/ThorAssistant/ThorAssistant.apk'
assert_record "assistant package" "$root" ThorAssistant $'PACKAGE\tcom.thor.assistant'
assert_record "assistant restart" "$root" ThorAssistant $'RESTART\tapp'
assert_record "assistant ui" "$root" ThorAssistant $'UI\t1'
assert_record "assistant required permission" "$root" ThorAssistant \
    $'INSTALL\t0644\t/system_ext/etc/permissions/privapp-permissions-thor-assistant.xml'
assert_record "assistant required default permission" "$root" ThorAssistant \
    $'INSTALL\t0644\t/system_ext/etc/default-permissions/default-permissions-thor-assistant.xml'
assert_record "assistant required hardware gid" "$root" ThorAssistant \
    $'INSTALL\t0644\t/system_ext/etc/permissions/astraloid-hardware-gid.xml'

assert_record "dream apk" "$root" ThorDream \
    $'INSTALL\t0644\t/system_ext/app/ThorDream/ThorDream.apk'
assert_record "dream package" "$root" ThorDream $'PACKAGE\tcom.thor.dreams'
refute_record "dream has no generated ui" "$root" ThorDream $'UI\t1'

assert_record "eq apk" "$root" ThorEq $'INSTALL\t0644\t/system_ext/app/ThorEq/ThorEq.apk'
assert_record "eq package" "$root" ThorEq $'PACKAGE\tcom.thor.eq'

assert_record "daemon binary" "$root" thor-inputd     $'INSTALL\t0755\t/system_ext/bin/thor-inputd'
assert_record "daemon init rc" "$root" thor-inputd     $'INSTALL\t0644\t/system_ext/etc/init/thor-inputd.rc'
assert_record "daemon service" "$root" thor-inputd $'SERVICE\tthor-inputd'
assert_record "daemon restart" "$root" thor-inputd $'RESTART\tservice'

assert_record "hardware binary" "$root" thor-hardware-permissions     $'INSTALL\t0755\t/system_ext/bin/thor-hardware-permissions'
assert_record "hardware service" "$root" thor-hardware-permissions \
    $'SERVICE\tthor-hardware-permissions'
assert_record "hardware one-shot" "$root" thor-hardware-permissions $'ONESHOT\t1'
refute_record "daemon is not one-shot" "$root" thor-inputd $'ONESHOT\t1'

assert_record "vendor overlay" "$root" AstraloidDefaultsOverlay \
    $'INSTALL\t0644\t/vendor/overlay/AstraloidDefaultsOverlay.apk'
assert_record "vendor partition" "$root" AstraloidDefaultsOverlay $'PARTITION\tvendor'

assert_record "prebuilt file" "$root" obtainium-emulation-pack \
    $'INSTALL\t0644\t/product/etc/obtainium/obtainium-emulation-pack.json'
assert_record "prebuilt type" "$root" obtainium-emulation-pack $'TYPE\tprebuilt_etc'
assert_record "prebuilt partition" "$root" obtainium-emulation-pack $'PARTITION\tproduct'

assert_record "aidl type" "$root" thor_input_aidl $'TYPE\taidl_interface'
refute_record "aidl installs nothing" "$root" thor_input_aidl $'INSTALL'
expect_failure "unknown module" "unknown overlay module" \
    module_info "$root" NotAModule

# A synthetic module proves the mapping is derived, not a module list.
fixture=$tmp/fixture
mkdir -p "$fixture/scripts" "$fixture/overlay/widget/configs"
cp "$root/scripts/module-info.py" "$fixture/scripts/module-info.py"
cat > "$fixture/overlay/widget/Android.bp" <<'BP'
// SPDX-License-Identifier: MPL-2.0
android_app {
    name: "Widget",
    srcs: ["src/**/*.java"],
    manifest: "AndroidManifest.xml",
    system_ext_specific: true,
    required: ["widget-config"],
}

cc_binary {
    name: "widgetd",
    srcs: ["widgetd.c"],
    vendor: true,
    init_rc: ["widgetd.rc"],
}

cc_binary {
    name: "oneshotd",
    srcs: ["oneshotd.c"],
    system_ext_specific: true,
    init_rc: ["oneshotd.rc"],
}

prebuilt_etc {
    name: "widget-config",
    src: "configs/widget.conf",
    filename_from_src: true,
    sub_dir: "widget",
    product_specific: true,
}

cc_binary {
    name: "nestedd",
    srcs: ["nestedd.c"],
    relative_install_path: "widget",
    system_ext_specific: true,
}

prebuilt_etc {
    name: "widget-renamed",
    src: "configs/widget.conf",
    filename: "renamed.conf",
    system_ext_specific: true,
}
BP
cat > "$fixture/overlay/widget/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
          package="org.example.widget" />
XML
cat > "$fixture/overlay/widget/widgetd.rc" <<'RC'
service widgetd /vendor/bin/widgetd
    class main
    user system
RC
cat > "$fixture/overlay/widget/oneshotd.rc" <<'RC'
service oneshotd /system_ext/bin/oneshotd
    class core
    oneshot
RC
assert_record "fixture app" "$fixture" Widget \
    $'INSTALL\t0644\t/system_ext/app/Widget/Widget.apk'
assert_record "fixture package" "$fixture" Widget $'PACKAGE\torg.example.widget'
assert_record "fixture required" "$fixture" Widget $'REQUIRED\twidget-config'
assert_record "fixture required install" "$fixture" Widget \
    $'INSTALL\t0644\t/product/etc/widget/widget.conf'
assert_record "fixture binary" "$fixture" widgetd $'INSTALL\t0755\t/vendor/bin/widgetd'
assert_record "fixture rc" "$fixture" widgetd $'INSTALL\t0644\t/vendor/etc/init/widgetd.rc'
assert_record "fixture service" "$fixture" widgetd $'SERVICE\twidgetd'
assert_record "fixture one-shot" "$fixture" oneshotd $'ONESHOT\t1'
assert_record "fixture etc" "$fixture" widget-config \
    $'INSTALL\t0644\t/product/etc/widget/widget.conf'
assert_record "fixture nested binary" "$fixture" nestedd \
    $'INSTALL\t0755\t/system_ext/bin/widget/nestedd'
assert_record "fixture renamed etc" "$fixture" widget-renamed \
    $'INSTALL\t0644\t/system_ext/etc/renamed.conf'

# The deploy helper against a stub adb. No device is touched.
fakebin=$tmp/bin
mkdir -p "$fakebin"
cat > "$fakebin/adb" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_ADB_LOG"
case ${1:-} in
    get-state)
        if [ "${FAKE_ADB_MODE:-ok}" = no_device ]; then exit 1; fi
        printf 'device\n'
        ;;
    root)
        if [ "${FAKE_ADB_MODE:-ok}" = root_refused ]; then
            printf 'adbd cannot run as root in production builds\n'
        else
            printf 'restarting adbd as root\n'
        fi
        ;;
    wait-for-device) ;;
    remount)
        if [ "${FAKE_ADB_MODE:-ok}" = remount_refused ]; then
            printf 'remount failed\n' >&2
            exit 1
        fi
        printf 'remount succeeded\n'
        ;;
    shell)
        shift
        remote="$*"
        case $remote in
            'id -u')
                if [ "${FAKE_ADB_MODE:-ok}" = root_refused ]; then
                    printf '2000\n'
                else
                    printf '0\n'
                fi
                ;;
            touch*) printf 'writable\n' ;;
            'mkdir -p '*) ;;
            'pm list packages -f')
                printf 'package:/system_ext/priv-app/ThorAssistant/ThorAssistant.apk=com.thor.assistant\n'
                ;;
            'cmd package resolve-activity --brief '*)
                printf 'No activity found\n' >&2; exit 1
                ;;
            'pidof '*)
                if [ ! -f "$FAKE_ADB_LOG.pid" ]; then
                    : > "$FAKE_ADB_LOG.pid"
                    printf '1234\n'
                fi
                ;;
            'kill '*) ;;
            'am force-stop '*) ;;
            'am start -n '*) ;;
            'getprop init.svc.thor-inputd') printf 'running\n' ;;
            'getprop init.svc.thor-hardware-permissions') printf 'stopped\n' ;;
            'stop '*|'start '*) ;;
            'chmod '*) ;;
            'restorecon '*) ;;
        esac
        ;;
    push) ;;
esac
SH
chmod +x "$fakebin/adb"

home=$tmp/home
out=$home/tree/out/target/product/odin2thor
mkdir -p "$out/system_ext/priv-app/ThorAssistant" \
    "$out/system_ext/etc/permissions" "$out/system_ext/etc/default-permissions" \
    "$out/system_ext/bin" "$out/system_ext/etc/init"
mkdir -p "$out/system_ext/app/ThorPackWriter" "$out/product/etc/obtainium"
printf 'apk\n' > "$out/system_ext/priv-app/ThorAssistant/ThorAssistant.apk"
printf 'apk\n' > "$out/system_ext/app/ThorPackWriter/ThorPackWriter.apk"
printf 'json\n' > "$out/product/etc/obtainium/obtainium-emulation-pack.json"
printf 'xml\n' > "$out/system_ext/etc/permissions/privapp-permissions-thor-assistant.xml"
printf 'xml\n' > "$out/system_ext/etc/default-permissions/default-permissions-thor-assistant.xml"
printf 'xml\n' > "$out/system_ext/etc/permissions/astraloid-hardware-gid.xml"
printf 'binary\n' > "$out/system_ext/bin/thor-inputd"
printf 'rc\n' > "$out/system_ext/etc/init/thor-inputd.rc"
printf 'binary\n' > "$out/system_ext/bin/thor-hardware-permissions"
printf 'rc\n' > "$out/system_ext/etc/init/thor-hardware-permissions.rc"
log=$tmp/adb.log
: > "$log"

FAKE_ADB_LOG=$log FAKE_ADB_MODE=ok ADB=$fakebin/adb ASTRALOID_HOME=$home \
    bash "$root/scripts/deploy-module.sh" ThorAssistant >/dev/null
for want in \
    "root" \
    "remount" \
    "push $out/system_ext/priv-app/ThorAssistant/ThorAssistant.apk /system_ext/priv-app/ThorAssistant/ThorAssistant.apk" \
    "push $out/system_ext/etc/permissions/privapp-permissions-thor-assistant.xml /system_ext/etc/permissions/privapp-permissions-thor-assistant.xml" \
    "push $out/system_ext/etc/default-permissions/default-permissions-thor-assistant.xml /system_ext/etc/default-permissions/default-permissions-thor-assistant.xml" \
    "push $out/system_ext/etc/permissions/astraloid-hardware-gid.xml /system_ext/etc/permissions/astraloid-hardware-gid.xml" \
    "push $out/system_ext/app/ThorPackWriter/ThorPackWriter.apk /system_ext/app/ThorPackWriter/ThorPackWriter.apk" \
    "pidof com.thor.assistant" \
    "kill 1234"; do
    grep -Fq -- "$want" "$log" || die "deploy app: missing '$want' in the adb log"
done
if grep -Fq -- "am force-stop com.thor.assistant" "$log"; then
    die "deploy app: force-stop would leave an activity-less app stopped"
fi

# A prebuilt data file deploys as is: no package, so nothing restarts. The
# presigned-APK deploy now belongs to the apps module of lineage-linux: no
# overlay module carries one any more.
: > "$log"
FAKE_ADB_LOG=$log FAKE_ADB_MODE=ok ADB=$fakebin/adb ASTRALOID_HOME=$home \
    bash "$root/scripts/deploy-module.sh" obtainium-emulation-pack >/dev/null
for want in \
    "mkdir -p /product/etc/obtainium" \
    "push $out/product/etc/obtainium/obtainium-emulation-pack.json /product/etc/obtainium/obtainium-emulation-pack.json" \
    "chmod 0644 /product/etc/obtainium/obtainium-emulation-pack.json" \
    "restorecon -RF /product/etc/obtainium/obtainium-emulation-pack.json"; do
    grep -Fq -- "$want" "$log" || die "deploy prebuilt: missing '$want' in the adb log"
done
if grep -Fq -- 'am force-stop' "$log"; then
    die "deploy prebuilt: a data file has no process to stop"
fi
if grep -Fq -- 'am start' "$log"; then
    die "deploy prebuilt: a data file has nothing to start"
fi

if grep -Fq -- 'am start' "$log"; then
    die "deploy prebuilt: a data file has nothing to start"
fi

expect_failure "deploy a module-carried app" "cannot resolve the overlay module Obtainium" \
    bash "$root/scripts/deploy-module.sh" Obtainium

: > "$log"
FAKE_ADB_LOG=$log FAKE_ADB_MODE=ok ADB=$fakebin/adb ASTRALOID_HOME=$home \
    bash "$root/scripts/deploy-module.sh" thor-inputd >/dev/null
for want in \
    "push $out/system_ext/bin/thor-inputd /system_ext/bin/thor-inputd" \
    "push $out/system_ext/etc/init/thor-inputd.rc /system_ext/etc/init/thor-inputd.rc" \
    "stop thor-inputd" \
    "start thor-inputd"; do
    grep -Fq -- "$want" "$log" || die "deploy service: missing '$want' in the adb log"
done

# A one-shot service is started, never stopped, and may finish as stopped.
: > "$log"
FAKE_ADB_LOG=$log FAKE_ADB_MODE=ok ADB=$fakebin/adb ASTRALOID_HOME=$home \
    bash "$root/scripts/deploy-module.sh" thor-hardware-permissions >/dev/null
for want in \
    "push $out/system_ext/bin/thor-hardware-permissions /system_ext/bin/thor-hardware-permissions" \
    "push $out/system_ext/etc/init/thor-hardware-permissions.rc /system_ext/etc/init/thor-hardware-permissions.rc" \
    "start thor-hardware-permissions"; do
    grep -Fq -- "$want" "$log" || die "deploy one-shot: missing '$want' in the adb log"
done
if grep -Fq -- "stop thor-hardware-permissions" "$log"; then
    die "deploy one-shot: a one-shot service must not be stopped"
fi

expect_failure "deploy without a device" "no adb device" \
    env FAKE_ADB_LOG="$log" FAKE_ADB_MODE=no_device ADB="$fakebin/adb" ASTRALOID_HOME="$home" \
    bash "$root/scripts/deploy-module.sh" ThorAssistant
expect_failure "deploy without root" "adb root refused" \
    env FAKE_ADB_LOG="$log" FAKE_ADB_MODE=root_refused ADB="$fakebin/adb" ASTRALOID_HOME="$home" \
    bash "$root/scripts/deploy-module.sh" ThorAssistant
expect_failure "deploy without remount" "adb remount refused" \
    env FAKE_ADB_LOG="$log" FAKE_ADB_MODE=remount_refused ADB="$fakebin/adb" ASTRALOID_HOME="$home" \
    bash "$root/scripts/deploy-module.sh" ThorAssistant
expect_failure "deploy without an artifact" "artifact not found" \
    env FAKE_ADB_LOG="$log" FAKE_ADB_MODE=ok ADB="$fakebin/adb" ASTRALOID_HOME="$tmp/empty" \
    bash "$root/scripts/deploy-module.sh" ThorAssistant
expect_failure "deploy a build-only module" "installs no device artifact" \
    env FAKE_ADB_LOG="$log" FAKE_ADB_MODE=ok ADB="$fakebin/adb" ASTRALOID_HOME="$home" \
    bash "$root/scripts/deploy-module.sh" thor_input_aidl

# The single entry point rejects bad arguments before any container runs.
expect_failure "module usage" "usage:" "$root/astraloid" module
expect_failure "deploy usage" "usage:" "$root/astraloid" deploy
expect_failure "unknown step" "usage:" "$root/astraloid" bogus
expect_failure "entry unknown module" "unknown overlay module" \
    "$root/astraloid" module NotAModule
