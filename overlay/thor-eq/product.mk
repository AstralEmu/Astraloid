# SPDX-License-Identifier: MPL-2.0
# Thor EQ is built by Soong as a platform-signed system_ext app.
# This fragment must be inherited from overlay/product.mk with:
#   $(call inherit-product-if-exists, vendor/extra/thor-eq/product.mk)
PRODUCT_PACKAGES += ThorEq
