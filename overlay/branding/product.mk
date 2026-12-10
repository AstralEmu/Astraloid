# SPDX-License-Identifier: MPL-2.0
# ROM names. The boot animation is set by TARGET_BOOTANIMATION in overlay/BoardConfigExtra.mk.
# overlay/product.mk inherits this fragment with:
#   $(call inherit-product, vendor/extra/branding/product.mk)

# Static resource overlays: LineageOS names on the about-phone screen (L29).
PRODUCT_PACKAGES += \
    AstraloidSdkOverlay \
    AstraloidPartsOverlay \
    AstraloidSetupWizardOverlay \
    AstraloidWallpaperOverlay
