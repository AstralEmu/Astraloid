# SPDX-License-Identifier: MPL-2.0
# The Astraloid remainder of the preinstalled app pack: Obtainium and Shizuku
# themselves are the lineage-linux apps module (declared in
# .github/workflows/build.yml, linux_modules); this fragment installs what the
# module does not do: the emulation pack and its resolved pin, the Obtainium
# preference defaults and the first-boot list filler, the Shizuku server boot
# service and the libraries extracted from the module's verified APK, the
# config-pack mirror list and the Settings tile.
# This fragment must be inherited from overlay/product.mk with:
#   $(call inherit-product, vendor/extra/apps-ast/product.mk)
PRODUCT_PACKAGES += \
    obtainium-emulation-pack \
    obtainium-emulation-pack-LICENSE \
    astraloid-apps-pin \
    obtainium-prefs \
    astraloid-obtainium-prefs \
    astraloid-applist \
    shizuku_libadb \
    shizuku_librish \
    shizuku_libshizuku \
    astraloid-shizuku \
    config-packs-sources \
    Shizuku-API-LICENSE \
    Shizuku-NOTICE \
    AstraloidShizukuTile

# One JSON per app of the pack, split by fetch-apps.sh; the boot script copies
# them into Obtainium's list. The ids are known only once the pack is fetched.
PRODUCT_COPY_FILES += $(foreach f,$(wildcard vendor/extra/apps-ast/apps/*.json),\
    $(f):$(TARGET_COPY_OUT_PRODUCT)/etc/obtainium/apps/$(notdir $(f)))
