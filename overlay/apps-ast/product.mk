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
    default-permissions-obtainium \
    obtainium-pack-source \
    obtainium-prefs \
    astraloid-applist \
    astraloid-obtainium-prefs \
    moe.shizuku.privileged.api \
    shizuku_libadb \
    shizuku_librish \
    shizuku_libshizuku \
    astraloid-shizuku \
    config-packs-sources \
    default-permissions-shizuku \
    privapp-permissions-shizuku \
    Shizuku-LICENSE \
    Shizuku-API-LICENSE \
    Shizuku-NOTICE \
    AstraloidShizukuTile

# One JSON per app of the pack, split by fetch-apps.sh; the boot script copies
# them into Obtainium's list. The ids are known only once the pack is fetched.
PRODUCT_COPY_FILES += $(foreach f,$(wildcard vendor/extra/apps/apps/*.json),\
    $(f):$(TARGET_COPY_OUT_PRODUCT)/etc/obtainium/apps/$(notdir $(f)))
