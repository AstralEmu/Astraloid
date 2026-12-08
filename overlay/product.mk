# SPDX-License-Identifier: MPL-2.0
# Installed as vendor/extra: vendor/lineage/config/common.mk inherits this file when
# present, so Astraloid is added without patching any upstream repository.

# Thor Assistant is built from source as a platform-signed privileged system_ext
# app. Android.bp pulls its permission allowlist and default grants with it.
PRODUCT_PACKAGES += \
    ThorAssistant

# Unprivileged AIDL input service used by Thor Assistant.
$(call inherit-product, vendor/extra/input/product.mk)

PRODUCT_PRODUCT_PROPERTIES += \
    ro.astraloid.version=$(ASTRALOID_VERSION)
