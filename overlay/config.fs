# SPDX-License-Identifier: MPL-2.0
# Supplementary GID of the Thor hardware attributes. Thor Assistant runs at a
# normal app UID (WebView refuses system-UID processes) and receives this group
# through its signature HARDWARE permission; thor-hardware-permissions gives the
# LED, backlight and fan attributes mode 0660 for it.
# 2999 is inside the OEM AID range (android_filesystem_config.h: 2900-2999) and
# is unused by device/ayn/qcs8550-common/config.fs (2901-2914).
[AID_ASTRALOID_HW]
value:2999
