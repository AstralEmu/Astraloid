#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Charge limit 75, resume 70. LineageOS uses the recharge margin resource only
# when the health HAL does not advertise bypass; the Thor kernel switches one
# charging node, so the product turns bypass off for the HAL.
# Run from tests/module-parity/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
d=$root/overlay/module-parity
die() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }

# The product fragment, which overlay/product.mk inherits, turns bypass off.
# shellcheck disable=SC2016 # the Make expression must stay literal
bypass_call='$(call soong_config_set_bool,lineage_health,charging_control_supports_bypass,false)'
has "$d/product.mk" "$bypass_call" 'product.mk'
has "$root/overlay/product.mk" 'vendor/extra/module-parity/product.mk' 'product wiring'
if grep -RIn 'charging_control_supports_bypass,true' "$root/overlay" >/dev/null; then
    die "an overlay re-enables bypass: the margin falls back to 1"
fi

# The margin resource, its target package and the installed overlay module.
has "$d/res/values/config.xml" 'config_chargingControlBatteryRechargeMargin' 'margin resource'
has "$d/AndroidManifest.xml" 'android:targetPackage="lineageos.platform"' 'overlay target'
has "$d/Android.bp" 'name: "AstraloidChargingOverlay"' 'overlay module'
has "$d/astraloid-parity.sh" 'lineage_setting charging_control_charging_limit 75' 'charge limit'

python3 - "$d/product.mk" "$d/res/values/config.xml" "$d/astraloid-parity.sh" <<'PY'
import re
import sys

product, config, script = sys.argv[1:4]

# The HAL advertises bypass by default (Android.bp:80-84); only an explicit
# false in the product turns it off.
call = re.search(r"soong_config_set_bool,lineage_health,charging_control_supports_bypass,(true|false)",
                 open(product).read())
bypass = (call.group(1) == "true") if call else True
margin = int(re.search(r'config_chargingControlBatteryRechargeMargin">(\d+)<', open(config).read()).group(1))
limit = int(re.search(r'charging_control_charging_limit\s+(\d+)', open(script).read()).group(1))

# The HAL is built with toggle mode by default (Android.bp:92-95); BYPASS is
# added only by its compile-time flag.
modes = {"TOGGLE"}
if bypass:
    modes.add("BYPASS")

# Toggle.java:71-77: margin 1 when (BYPASS|TOGGLE) is supported, else the resource.
effective = 1 if {"BYPASS", "TOGGLE"} <= modes else margin

# Toggle.java:251-256: stop at the limit; once limited, stay stopped while the
# level is at or above limit - margin.
def stops(pct, limited):
    return pct >= limit - effective if limited else pct >= limit

assert bypass is False, "the product must turn bypass off"
assert effective == 5, "recharge margin is %d, the module's is 5" % effective
assert not stops(74.0, False), "charging must run below the limit"
assert stops(75.0, False), "charging must stop at the limit"
assert stops(70.0, True), "at the margin threshold charging must stay off"
assert not stops(69.9, True), "below the margin threshold charging must resume"
print("charging: limit %d, margin %d, resumes below %d" % (limit, effective, limit - effective))
PY

# When the synced tree is present, check the upstream contract this relies on.
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
if [ -f "$tree/hardware/lineage/interfaces/health/aidl/default/Android.bp" ]; then
    python3 - "$tree" <<'PY'
import re
import sys

tree = sys.argv[1]
bp = open(tree + "/hardware/lineage/interfaces/health/aidl/default/Android.bp").read()
cc = open(tree + "/hardware/lineage/interfaces/health/aidl/default/ChargingControl.cpp").read()
toggle = open(tree + "/lineage-sdk/lineage/lib/main/java/org/lineageos/platform/internal/"
              "health/ccprovider/Toggle.java").read()

block = re.search(r'select\(soong_config_variable\("lineage_health", '
                  r'"charging_control_supports_bypass"\), \{(.*?)\}\)', bp, re.S)
assert block, "the health HAL no longer selects charging_control_supports_bypass"
body = block.group(1)
assert 'true: ["-DHEALTH_CHARGING_CONTROL_SUPPORTS_BYPASS"]' in body, "the true case lost the define"
assert re.search(r'false:\s*\[\]', body), "the false case no longer compiles the define out"
assert 'default: ["-DHEALTH_CHARGING_CONTROL_SUPPORTS_BYPASS"]' in body, "the default no longer advertises bypass"
assert '#ifdef HEALTH_CHARGING_CONTROL_SUPPORTS_BYPASS' in cc, "getSupportedMode lost the bypass guard"
assert 'ChargingControlSupportedMode::BYPASS' in cc, "getSupportedMode no longer reports BYPASS"
assert re.search(r'isHALModeSupported\(\s*ChargingControlSupportedMode\.BYPASS \| '
                 r'ChargingControlSupportedMode\.TOGGLE\)', toggle), "Toggle no longer keys the margin on BYPASS|TOGGLE"
assert 'mChargingLimitMargin = 1;' in toggle, "Toggle no longer forces margin 1 with bypass"
assert 'config_chargingControlBatteryRechargeMargin' in toggle, "Toggle no longer reads the margin resource"
print("charging: upstream contract checked in %s" % tree)
PY
else
    printf 'charging: synced tree absent (%s), upstream contract not rechecked\n' "$tree"
fi

echo "charging margin test passed"
