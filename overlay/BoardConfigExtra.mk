# SPDX-License-Identifier: MPL-2.0
# Board settings contributed by the Astraloid overlay. Included by
# build/make/core/board_config.mk.

# Astraloid boot animation, through the variable LineageOS reads for it: the upstream
# bootanimation.zip module then copies this file instead of generating one, so the
# product keeps a single rule for product/media/bootanimation.zip. The path is relative
# to the tree root. This file is read before vendor/lineage/config/BoardConfigSoong.mk,
# which turns the variable into a Soong config value.
TARGET_BOOTANIMATION := vendor/extra/branding/bootanimation.zip

# Thor input daemon SELinux policy, private to the system_ext partition.
SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS += vendor/extra/sepolicy

# Performance governor SELinux policy: it names vendor sysfs types.
BOARD_VENDOR_SEPOLICY_DIRS += vendor/extra/sepolicy/vendor
