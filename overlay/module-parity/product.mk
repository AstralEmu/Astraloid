# SPDX-License-Identifier: MPL-2.0
# First-boot defaults of the old module. This fragment must be inherited from
# overlay/product.mk with:
#   $(call inherit-product, vendor/extra/module-parity/product.mk)
PRODUCT_PACKAGES += \
    astraloid-parity \
    AstraloidChargingOverlay
