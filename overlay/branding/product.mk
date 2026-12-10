# SPDX-License-Identifier: MPL-2.0
# Boot animation and ROM names. overlay/product.mk inherits this fragment with:
#   $(call inherit-product, vendor/extra/branding/product.mk)
PRODUCT_PACKAGES += astraloid-bootanimation

# Static resource overlays: LineageOS names on the about-phone screen (L29).
PRODUCT_PACKAGES += \
    AstraloidSdkOverlay \
    AstraloidPartsOverlay
