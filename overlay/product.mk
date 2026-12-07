# SPDX-License-Identifier: MPL-2.0
# Installed as vendor/extra: vendor/lineage/config/common.mk inherits this file when
# present, so Astraloid is added without patching any upstream repository.

PRODUCT_PRODUCT_PROPERTIES += \
    ro.astraloid.version=$(ASTRALOID_VERSION)
