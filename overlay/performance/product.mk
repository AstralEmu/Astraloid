# SPDX-License-Identifier: MPL-2.0
# Performance governor of the old module (L18). astraloid-perfd is built by
# Soong as a vendor binary and installs its own init rc. This fragment must be
# inherited from overlay/product.mk with:
#   $(call inherit-product-if-exists, vendor/extra/performance/product.mk)
PRODUCT_PACKAGES += astraloid-perfd
