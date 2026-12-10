# SPDX-License-Identifier: MPL-2.0
# Obtainium and its optional emulation pack. The APK is upstream-signed and
# fetched at build time by overlay/apps/fetch-apps.sh; no APK is committed.
# This fragment must be inherited from overlay/product.mk with:
#   $(call inherit-product, vendor/extra/apps/product.mk)
PRODUCT_PACKAGES += \
    Obtainium \
    obtainium-emulation-pack \
    Obtainium-LICENSE \
    obtainium-emulation-pack-LICENSE \
    obtainium-source-offer \
    AstraloidAppList
