# SPDX-License-Identifier: MPL-2.0
# Pixel shift of every panel from system_server (L16). This fragment must be
# inherited from overlay/product.mk with:
#   $(call inherit-product, vendor/extra/pixel-shift/product.mk)
PRODUCT_PACKAGES += \
    astraloid-pixelshift-service \
    AstraloidPixelShiftOverlay

# _EXTRA appends after the platform jars whatever the makefile inheritance order
# (build/make/core/product.mk), as device/google/atv/products/atv_system_ext.mk does.
PRODUCT_SYSTEM_SERVER_JARS_EXTRA += system_ext:astraloid-pixelshift-service
