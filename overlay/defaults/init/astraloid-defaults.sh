#!/system/bin/sh
# SPDX-License-Identifier: MPL-2.0
# The vendor post-boot script sets swappiness to 100. On this zram-only device,
# 0 keeps anonymous pages in RAM in preference to zram until memory pressure
# forces a swap, which is the value the old module used.
if [ -w /proc/sys/vm/swappiness ]; then
    echo 0 > /proc/sys/vm/swappiness
fi
