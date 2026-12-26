# SPDX-License-Identifier: MPL-2.0
# The Astraloid remainder of the preinstalled app pack: Obtainium and Shizuku
# themselves are the lineage-linux apps module (declared in
# .github/workflows/build.yml, linux_modules); this fragment installs what the
# module does not do: the emulation pack and its resolved pin, the Obtainium
# preference extension (the installer identity the module leaves out) and the
# first-boot list filler, the config-pack mirror list and the Settings tile.
# The Shizuku server, its libraries and its license texts are the module's
# outputs.
# This fragment must be inherited from overlay/product.mk with:
#   $(call inherit-product, vendor/extra/apps-ast/product.mk)
PRODUCT_PACKAGES += \
    obtainium-emulation-pack \
    obtainium-emulation-pack-LICENSE \
    astraloid-apps-pin \
    astraloid-obtainium-prefs-xml \
    astraloid-obtainium-prefs \
    astraloid-applist \
    config-packs-sources \
    AstraloidShizukuTile

# One JSON per app of the pack, split by fetch-apps.sh; the boot script copies
# them into Obtainium's list. The ids are known only once the pack is fetched.
PRODUCT_COPY_FILES += $(foreach f,$(wildcard vendor/extra/apps-ast/apps/*.json),\
    $(f):$(TARGET_COPY_OUT_PRODUCT)/etc/obtainium/apps/$(notdir $(f)))
