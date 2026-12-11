# SPDX-License-Identifier: MPL-2.0
# Supplementary GID of the Thor hardware attributes. Thor Assistant runs at a
# normal app UID (WebView refuses system-UID processes) and receives this group
# through its signature HARDWARE permission; thor-hardware-permissions gives the
# LED, backlight and fan attributes mode 0660 for it.
# The AID name starts with its partition and its value sits in that partition's
# range, or build/make/tools/fs_config/fs_config_generator.py stops the build:
# system_ext, 7500-7999 (android_filesystem_config.h). The group is generated into
# /system_ext/etc/group as system_ext_astraloid_hw.
[AID_SYSTEM_EXT_ASTRALOID_HW]
value:7500
