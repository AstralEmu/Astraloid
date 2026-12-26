#!/system/bin/sh
# SPDX-License-Identifier: MPL-2.0
# The vendor post-boot script sets swappiness to 100. On this zram-only device,
# 0 keeps anonymous pages in RAM in preference to zram until memory pressure
# forces a swap, which is the value the old module used.
# kernel-post-boot must have stopped first: property changes of init.svc.*
# never run property-trigger actions (tk-ef0a60), so the wait is on the
# property value, here, bounded; on timeout the value stays untouched.
slept=0
while [ "$(getprop init.svc.kernel-post-boot)" != stopped ]; do
    if [ "$slept" -ge 120 ]; then
        log -t astraloid-defaults "kernel-post-boot never stopped; swappiness left untouched"
        exit 1
    fi
    sleep 1
    slept=$((slept + 1))
done
if [ -w /proc/sys/vm/swappiness ]; then
    echo 0 > /proc/sys/vm/swappiness
fi
