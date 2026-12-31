# SPDX-License-Identifier: MPL-2.0
# Installed as vendor/extra: vendor/lineage/config/common.mk inherits this file when
# present, so Astraloid is added without patching any upstream repository.

# Thor Assistant is built from source as a platform-signed privileged system_ext
# app. Android.bp pulls its permission allowlist and default grants with it.
PRODUCT_PACKAGES += \
    ThorAssistant

# Unprivileged AIDL input service used by Thor Assistant.
$(call inherit-product, vendor/extra/input/product.mk)

# Second-screen screensaver and audio equalizer.
$(call inherit-product, vendor/extra/thor-dream/product.mk)
$(call inherit-product, vendor/extra/thor-eq/product.mk)

# The preinstalled app pack: Obtainium and Shizuku are the lineage-linux apps
# module (declared in .github/workflows/build.yml, linux_modules); the Astraloid
# remainder around them is the apps-ast fragment.
$(call inherit-product-if-exists, vendor/extra/apps-ast/product.mk)

# Stick LEDs, fan and backlight helpers.
$(call inherit-product, vendor/extra/hardware/product.mk)

# Boot animation and logos.
$(call inherit-product, vendor/extra/branding/product.mk)

# The framework defaults RRO. The first-boot settings keys and the swappiness
# service are the lineage-linux defaults module; the palette-seed RRO stays ours.
$(call inherit-product-if-exists, vendor/extra/defaults-rro/product.mk)

# CPU and GPU performance governor.
$(call inherit-product, vendor/extra/performance/product.mk)

# First-boot defaults of the old module.
$(call inherit-product, vendor/extra/module-parity/product.mk)

# The SettingsProvider rotation defaults RRO (tk-ddd6df).
$(call inherit-product, vendor/extra/settings-rro/product.mk)

PRODUCT_PRODUCT_PROPERTIES += \
    ro.astraloid.version=$(ASTRALOID_VERSION) \
    ro.astraloid.release=$(ASTRALOID_RELEASE_VERSION) \
    lineage.updater.uri=https://astralemu.github.io/Astraloid/api/v2/devices/{device}/builds

# The Updater (packages/apps/Updater, DeviceInfoUtils.PROP_UPDATER_URI) replaces
# {device} with ro.lineage.device. scripts/ota-feed.sh writes that path from the
# zip itself and the release workflow deploys it to GitHub Pages; before the first
# release the Updater reports that the check failed.
