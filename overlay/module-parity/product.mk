# SPDX-License-Identifier: MPL-2.0
# First-boot defaults of the old module. This fragment must be inherited from
# overlay/product.mk with:
#   $(call inherit-product, vendor/extra/module-parity/product.mk)
PRODUCT_PACKAGES += \
    astraloid-parity \
    AstraloidChargingOverlay

# The health HAL advertises every charging mode it was built with; this kernel
# only switches its charging node. With bypass advertised, lineage-sdk forces
# the recharge margin to 1 %, ignoring AstraloidChargingOverlay's 5 %. The old
# module paused at 75 and resumed at 70 (docs/charging.md).
$(call soong_config_set_bool,lineage_health,charging_control_supports_bypass,false)
