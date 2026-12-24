# SPDX-License-Identifier: MPL-2.0
# Framework defaults RRO (L20): the screensaver defaults, the ThorDream dream
# component and the Material You palette seed that the settings database copies
# at creation. The first-boot settings keys and the swappiness service are the
# lineage-linux defaults module (build.yml, linux_modules); this fragment
# carries only the RRO. Inherited from overlay/product.mk with:
#   $(call inherit-product-if-exists, vendor/extra/defaults-rro/product.mk)
PRODUCT_PACKAGES += AstraloidDefaultsOverlay
