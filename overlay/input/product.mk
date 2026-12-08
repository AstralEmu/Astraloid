# SPDX-License-Identifier: MPL-2.0
# thor-inputd is built by Soong as a system_ext binary and installs its own
# init rc through the init_rc property. This fragment must be inherited from
# overlay/product.mk with:
#   $(call inherit-product-if-exists, vendor/extra/input/product.mk)
PRODUCT_PACKAGES += thor-inputd
