# Charging control

Astraloid does not install a third-party charging daemon. The LineageOS health
HAL already provides charging control on the Thor, and the synced device tree
enables it. This page records the proof, so a future device-tree update that
drops the configuration is noticed instead of silently losing the feature.

## Device tree

The Thor product inherits the shared Qualcomm device tree:

- `device/ayn/odin2thor/device.mk:45` inherits
  `device/ayn/qcs8550-common/common.mk`.
- `device/ayn/qcs8550-common/common.mk:188` adds
  `vendor.lineage.health-service.default` to the product.
- `device/ayn/qcs8550-common/common.mk:190` sets the Soong variable
  `lineage_health.charging_control_charging_path` to
  `/sys/class/qcom-battery/charging_enabled`.

No other Lineage Health variable is needed:
`hardware/lineage/interfaces/health/aidl/default/Android.bp:74-79` defaults the
enabled and disabled values to `1` and `0`, and lines 92-95 enable toggle mode
by default. `ChargingControl.cpp:23-27` compiles the path into the HAL, which
declares `vendor.lineage.health.IChargingControl/default` in
`vendor.lineage.health-service.default.xml:1-8`.

## Sysfs node

`/sys/class/qcom-battery/charging_enabled` is the battery-charger class
attribute of the AYN kernel driver:

- `kernel/ayn/qcs8550/drivers/power/supply/qti_battery_charger.c:2379` names the
  class `qcom-battery`.
- `kernel/ayn/qcs8550/drivers/power/supply/qti_battery_charger.c:1954-1989`
  parses a boolean with `kstrtobool`: `1` restores the thermal charge current,
  `0` sets the charge current to zero.
- `kernel/ayn/qcs8550/drivers/power/supply/qti_battery_charger.c:1992-2001`
  exposes the state and registers the `charging_enabled` attribute.

The health service runs as `system`
(`hardware/lineage/interfaces/health/aidl/default/vendor.lineage.health-service.default.rc:1-4`),
and `device/ayn/qcs8550-common/init/ueventd.qcom.rc:621` gives the node mode
`0660` with owner and group `system`.

## Settings > Battery

`packages/apps/LineageParts/src/org/lineageos/lineageparts/health/ChargingControlSettings.java`
(the charging control page) talks to the platform service through
`lineageos.health.HealthInterface`. With toggle mode the platform selects the
`Toggle` provider, which implements the automatic schedule, the manual schedule
and the charge limit by switching `charging_enabled` at the configured level
(`lineage-sdk/lineage/lib/main/java/org/lineageos/platform/internal/health/ccprovider/Toggle.java:86-100,237-256`).
The kernel exposes no separate charge-limit nodes, and none are needed.

## Conclusion

The device tree already declares charging control, so Astraloid adds no
`overlay/power` fragment. The only action this ticket takes is this record.

Verified against the synced `lineage-24.0` sources; no ROM build was run.
