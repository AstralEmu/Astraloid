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
SYSTEM_EXT_PUBLIC_SEPOLICY_DIRS += vendor/extra/sepolicy/public

# Performance governor SELinux policy: it names vendor sysfs types.
BOARD_VENDOR_SEPOLICY_DIRS += vendor/extra/sepolicy/vendor

# Thor hardware GID. board_config.mk includes this file after the device
# BoardConfig.mk, whose TARGET_FS_CONFIG_GEN := names
# device/ayn/qcs8550-common/config.fs, so this append reaches the AID generator.
TARGET_FS_CONFIG_GEN += vendor/extra/config.fs

# Filesystems the Thor kernel does not enable (btrfs, ntfs3). The device
# BoardConfig.mk sets TARGET_KERNEL_CONFIG as a name list resolved under
# <TARGET_KERNEL_SOURCE>/arch/<arch>/configs; build/make/core/board_config.mk
# includes this file after it, so this entry is merged last and its settings
# override the earlier fragments. scripts/in-container.sh copies
# overlay/kernel/astraloid.config to that directory before the build and stops
# when this line is gone.
TARGET_KERNEL_CONFIG += astraloid.config
