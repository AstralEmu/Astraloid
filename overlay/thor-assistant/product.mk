# SPDX-License-Identifier: MPL-2.0
# Thor Assistant is built by Soong as a platform-signed system_ext app.
# This fragment must be inherited from overlay/product.mk with:
#   $(call inherit-product-if-exists, vendor/extra/thor-assistant/product.mk)
PRODUCT_PACKAGES += \
    ThorAssistant
