#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Host tests for the thor-input mapping engine, plus an aarch64 cross-build when
# clang is present. Everything temporary stays in TMPDIR.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
work=$(mktemp -d "$TMPDIR/thor-input-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

cc=${CC:-cc}
echo "[host] compiling pure logic"
"$cc" -std=c99 -O2 -Wall -Wextra -Werror -I"$root/overlay/input" \
    "$root/tests/input/test_main.c" \
    "$root/overlay/input/mapping.c" \
    "$root/overlay/input/discovery.c" \
    -o "$work/test_mapping"
"$work/test_mapping"

echo "[host] daemon lifecycle (real thor-inputd.cpp, fake uinput and binder)"
for unit in daemon_policy mapping discovery; do
    "$cc" -std=c99 -O2 -Wall -Wextra -Werror -I"$root/overlay/input" \
        -c "$root/overlay/input/$unit.c" -o "$work/$unit.o"
done
"${CXX:-c++}" -std=c++17 -O2 -U_FORTIFY_SOURCE -Wall -Wextra -Werror -pthread \
    -I"$root/tests/input/stubs" -I"$root/overlay/input" \
    "$root/tests/input/test_daemon.cpp" \
    "$work/daemon_policy.o" "$work/mapping.o" "$work/discovery.o" \
    -Wl,--wrap=open,--wrap=close,--wrap=ioctl,--wrap=opendir \
    -o "$work/test_daemon"
"$work/test_daemon"

echo "[host] touch keyboard override"
javac -Xlint:all -Werror -d "$work/java" \
    "$root/overlay/thor-assistant/src/com/thor/assistant/ImeOverride.java" \
    "$root/tests/input/ImeOverrideTest.java"
java -cp "$work/java" com.thor.assistant.ImeOverrideTest

echo "[host] panel restore after dreaming"
javac -Xlint:all -Werror -d "$work/java" \
    "$root/overlay/thor-assistant/src/com/thor/assistant/DreamRestore.java" \
    "$root/tests/input/DreamRestoreTest.java"
java -cp "$work/java" com.thor.assistant.DreamRestoreTest

echo "[host] layout merge (per-game profile over the controller style)"
javac -Xlint:all -Werror -d "$work/java" \
    "$root/overlay/thor-assistant/src/com/thor/assistant/MappingEntry.java" \
    "$root/overlay/thor-assistant/src/com/thor/assistant/LayoutMerge.java" \
    "$root/tests/input/LayoutMergeTest.java"
java -cp "$work/java" com.thor.assistant.LayoutMergeTest

echo "[host] mapping profiles (active, rename, delete)"
javac -Xlint:all -Werror -d "$work/java" \
    "$root/overlay/thor-assistant/src/com/thor/assistant/LayoutProfiles.java" \
    "$root/tests/input/LayoutProfilesTest.java"
java -cp "$work/java" com.thor.assistant.LayoutProfilesTest

echo "[host] panel control values"
javac -d "$work/java" \
    "$root/overlay/thor-assistant/src/com/thor/assistant/ControlValues.java" \
    "$root/tests/input/ControlValuesTest.java"
java -cp "$work/java" com.thor.assistant.ControlValuesTest

echo "[host] compiling daemon policy"
"$cc" -std=c99 -O2 -Wall -Wextra -Werror -I"$root/overlay/input" \
    "$root/tests/input/test_daemon_policy.c" \
    "$root/overlay/input/daemon_policy.c" \
    -o "$work/test_daemon_policy"
"$work/test_daemon_policy"

echo "[contract] L7 daemon packaging"
aidl_file="$root/overlay/input/aidl/thor/input/IThorInput.aidl"
grep -q 'package thor.input;' "$aidl_file" \
    || { echo "FAIL: AIDL package is wrong" >&2; exit 1; }
for method in start sendLine stop isRunning; do
    grep -q "\b$method(" "$aidl_file" \
        || { echo "FAIL: AIDL method $method is missing" >&2; exit 1; }
done

grep -q 'name: "thor-inputd"' "$root/overlay/input/Android.bp" \
    || { echo "FAIL: Soong module thor-inputd is missing" >&2; exit 1; }
grep -q 'system_ext_specific: true' "$root/overlay/input/Android.bp" \
    || { echo "FAIL: thor-inputd is not a system_ext module" >&2; exit 1; }
grep -q 'init_rc: \["thor-inputd.rc"\]' "$root/overlay/input/Android.bp" \
    || { echo "FAIL: thor-inputd.rc is not installed by Soong" >&2; exit 1; }
grep -q 'thor_input_aidl-cpp' "$root/overlay/input/Android.bp" \
    || { echo "FAIL: thor-inputd does not link the AIDL C++ backend" >&2; exit 1; }

grep -q '^service thor-inputd /system_ext/bin/thor-inputd$' "$root/overlay/input/thor-inputd.rc" \
    || { echo "FAIL: init service is wrong" >&2; exit 1; }
grep -q '^    user nobody$' "$root/overlay/input/thor-inputd.rc" \
    || { echo "FAIL: the daemon must run as nobody" >&2; exit 1; }
grep -q '^    group input uhid$' "$root/overlay/input/thor-inputd.rc" \
    || { echo "FAIL: the daemon needs the input and uhid groups" >&2; exit 1; }
grep -q '^    capabilities$' "$root/overlay/input/thor-inputd.rc" \
    || { echo "FAIL: the daemon must drop all capabilities" >&2; exit 1; }
grep -q '^    interface aidl thor.input$' "$root/overlay/input/thor-inputd.rc" \
    || { echo "FAIL: the AIDL interface is not declared" >&2; exit 1; }

grep -q '^type thor_input, domain, coredomain;$' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: thor_input must be a coredomain (system_ext entrypoint neverallow)" >&2; exit 1; }
grep -q 'init_daemon_domain(thor_input)' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: thor_input is not an init daemon domain" >&2; exit 1; }
grep -q 'add_service(thor_input, thor_input_service)' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: thor_input_service is not published" >&2; exit 1; }
grep -q 'permission_service:service_manager find' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: the daemon cannot query the permission service" >&2; exit 1; }
grep -q 'input_device:chr_file' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: the daemon cannot read the physical gamepad" >&2; exit 1; }
grep -q 'uhid_device:chr_file' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: the daemon cannot write /dev/uinput" >&2; exit 1; }
grep -q '^allow thor_assistant_app thor_input_service:service_manager find;$' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: thor_assistant_app cannot discover thor.input" >&2; exit 1; }
grep -q '^binder_call(thor_assistant_app, thor_input)$' "$root/overlay/sepolicy/thor_input.te" \
    || { echo "FAIL: thor_assistant_app cannot call the daemon" >&2; exit 1; }
if grep -Eq '^[^#]*(platform_app|priv_app)' "$root/overlay/sepolicy/thor_input.te"; then
    echo "FAIL: seapp_contexts maps the assistant to thor_assistant_app, not platform_app or priv_app" >&2
    exit 1
fi
grep -q 'thor-inputd u:object_r:thor_input_exec:s0' "$root/overlay/sepolicy/file_contexts" \
    || { echo "FAIL: thor-inputd has no file label" >&2; exit 1; }
grep -q 'thor.input u:object_r:thor_input_service:s0' "$root/overlay/sepolicy/service_contexts" \
    || { echo "FAIL: thor.input has no service label" >&2; exit 1; }
grep -q 'SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS += vendor/extra/sepolicy' "$root/overlay/BoardConfigExtra.mk" \
    || { echo "FAIL: the system_ext policy directory is not included" >&2; exit 1; }
grep -q 'PRODUCT_PACKAGES += thor-inputd' "$root/overlay/input/product.mk" \
    || { echo "FAIL: the product fragment does not install thor-inputd" >&2; exit 1; }

if grep -Eq '(/data/adb|ProcessBuilder|/dev/rstouch)' "$root/overlay/input/thor-inputd.cpp"; then
    echo "FAIL: the daemon still relies on the su helper path" >&2
    exit 1
fi
if grep -Eq '/dev/input/event[0-9]' "$root/overlay/input/thor-inputd.cpp"; then
    echo "FAIL: the daemon hardcodes an event number" >&2
    exit 1
fi
grep -q 'com.thor.assistant.permission.CONTROL_INPUT' "$root/overlay/input/thor-inputd.cpp" \
    || { echo "FAIL: the caller permission check is missing" >&2; exit 1; }
grep -q 'checkPermission' "$root/overlay/input/thor-inputd.cpp" \
    || { echo "FAIL: the daemon does not check the caller permission" >&2; exit 1; }
grep -q 'THOR_EVIOCGID' "$root/overlay/input/thor-inputd.cpp" \
    || { echo "FAIL: the virtual gamepad does not read the source identity" >&2; exit 1; }
if grep -q 'dev_setup(g_gp_fd, 0x5448, 0x0002' "$root/overlay/input/thor-inputd.cpp"; then
    echo "FAIL: the virtual gamepad still uses a fixed identity" >&2
    exit 1
fi

aidl_bin=${AIDL:-}
if [ -z "$aidl_bin" ] && command -v aidl >/dev/null 2>&1; then
    aidl_bin=$(command -v aidl)
fi
if [ -n "$aidl_bin" ]; then
    echo "[aidl] compiling the interface"
    mkdir -p "$work/aidl-cpp" "$work/aidl-java"
    "$aidl_bin" --lang=cpp -I"$root/overlay/input/aidl" \
        -h"$work/aidl-cpp" -o"$work/aidl-cpp" "$aidl_file"
    "$aidl_bin" --lang=java -I"$root/overlay/input/aidl" \
        -o"$work/aidl-java" "$aidl_file"
else
    echo "[aidl] skipped: no compiler in PATH (set AIDL=/path/to/aidl to enable)"
fi

echo "[source] /dev/rstouch is gone"
if grep -q '/dev/rstouch' "$root/overlay/input/thor-input.c" \
        "$root/overlay/input/mapping.c" "$root/overlay/input/discovery.c"; then
    echo "FAIL: /dev/rstouch is still referenced" >&2
    exit 1
fi

if command -v clang >/dev/null 2>&1; then
    echo "[cross] aarch64 freestanding build"
    clang --target=aarch64-linux-gnu -ffreestanding -nostdlib -static -O2 \
        -fno-stack-protector -fuse-ld=lld -Wall -Wextra -Werror \
        -o "$work/thor-input" \
        "$root/overlay/input/thor-input.c" \
        "$root/overlay/input/mapping.c" \
        "$root/overlay/input/discovery.c"
    grep -q 'aarch64' <<< "$(file "$work/thor-input")" \
        || { echo "FAIL: cross build is not aarch64" >&2; exit 1; }
    # The linker merges overlapping string literals: test a fragment that
    # survives (same check as the module's build script).
    grep -aq 'Thor Virtual Gam' "$work/thor-input" \
        || { echo "FAIL: virtual gamepad name missing" >&2; exit 1; }
    if grep -aq '/dev/rstouch' "$work/thor-input"; then
        echo "FAIL: cross binary still contains /dev/rstouch" >&2
        exit 1
    fi
    echo "[cross] aarch64 OK: $(file -b "$work/thor-input")"
else
    echo "[cross] skipped: clang not found"
fi

echo "input tests passed"
