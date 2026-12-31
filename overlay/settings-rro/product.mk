# SPDX-License-Identifier: MPL-2.0
# SettingsProvider rotation defaults RRO (tk-ddd6df): auto-rotate off and the landscape
# lock (user_rotation 0), both copied into the settings database at creation. A console
# that already has a database takes the same two values once at boot from the parity
# step locked_landscape (overlay/module-parity), because an update never recreates the
# database. Inherited from overlay/product.mk with:
#   $(call inherit-product, vendor/extra/settings-rro/product.mk)
PRODUCT_PACKAGES += AstraloidSettingsProviderOverlay
