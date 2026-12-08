# SPDX-License-Identifier: MPL-2.0
# System defaults recovered from the old module (L20). This fragment must be
# inherited from overlay/product.mk with:
#   $(call inherit-product-if-exists, vendor/extra/defaults/product.mk)

# Static RRO carrying the screensaver defaults on the android package.
PRODUCT_PACKAGES += AstraloidDefaultsOverlay

# The swappiness action and its helper run from /vendor, next to the vendor
# post-boot script whose value they override.
PRODUCT_COPY_FILES += \
    vendor/extra/defaults/init/astraloid-defaults.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/astraloid-defaults.rc \
    vendor/extra/defaults/init/astraloid-defaults.sh:$(TARGET_COPY_OUT_VENDOR)/bin/astraloid-defaults.sh
