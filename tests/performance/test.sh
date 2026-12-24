#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Performance governor (L18): host tests of the control loop on a fake sysfs,
# then the packaging contract. Everything temporary stays in TMPDIR.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
work=$(mktemp -d "$TMPDIR/performance-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

die() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }

d=$root/overlay/performance
cc=${CC:-cc}
"$cc" -std=c11 -D_GNU_SOURCE -O2 -Wall -Wextra -Werror -I"$d" \
    "$root/tests/performance/test_governor.c" "$d/governor.c" -o "$work/test_governor"
mkdir "$work/fake" "$work/empty"
"$work/test_governor" "$work/fake" "$work/empty" 2>"$work/log" || { cat "$work/log" >&2; die "governor tests"; }
# A missing node is reported, once.
[ "$(grep -c "cannot write .*fake/sys/kernel/msm_performance/parameters/cpu_min_freq" "$work/log")" = 1 ] \
    || die "a missing node must be reported exactly once per run"
# The daemon itself compiles.
"$cc" -std=c11 -D_GNU_SOURCE -O2 -Wall -Wextra -Werror -I"$d" "$d/main.c" "$d/governor.c" \
    -o "$work/astraloid-perfd"

has "$root/overlay/product.mk" 'vendor/extra/performance/product.mk' 'product wiring'
has "$d/product.mk" 'PRODUCT_PACKAGES += astraloid-perfd' 'product fragment'
has "$d/Android.bp" 'vendor: true' 'Android.bp'
has "$d/Android.bp" 'init_rc: ["astraloid-perfd.rc"]' 'Android.bp'
rc=$d/astraloid-perfd.rc
has "$rc" 'service astraloid-perfd /vendor/bin/astraloid-perfd' 'init rc'
has "$rc" 'on property:sys.boot_completed=1 && property:init.svc.kernel-post-boot=stopped' 'init rc'
grep -Eq '^[[:space:]]+capabilities[[:space:]]*$' "$rc" || die "init rc: every capability must be dropped"
# The cpufreq nodes are system:system 664: reachable through the group, never through a capability.
grep -Eq '^[[:space:]]+group([[:space:]]+[a-z_]+)*[[:space:]]+system([[:space:]]|$)' "$rc" \
    || die "init rc: the service must have the supplementary group system to write cpufreq"
if grep -Eiq '^[[:space:]]+capabilities[[:space:]]+\S' "$rc"; then die "init rc: no capability may replace the group"; fi
has "$root/overlay/BoardConfigExtra.mk" 'BOARD_VENDOR_SEPOLICY_DIRS += vendor/extra/sepolicy/vendor' 'BoardConfig'
te=$root/overlay/sepolicy/vendor/astraloid_perfd.te
has "$te" 'init_daemon_domain(astraloid_perfd)' 'policy'
if grep -Eq 'permissive|capability|[[:space:]]sysfs:' "$te"; then
    die "the governor domain must have no capability and no generic sysfs access"
fi
has "$root/overlay/sepolicy/vendor/file_contexts" 'astraloid_perfd_exec' 'file_contexts'
# Swappiness belongs to the defaults module (tk-fdb604): no second writer.
if grep -rn 'swappiness' "$d"; then die "swappiness is already set by the defaults module"; fi

echo "performance tests passed"
