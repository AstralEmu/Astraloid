# Hardware control (L14)

Thor Assistant drives the stick LEDs, both panel backlights, the fan and the
display refresh rate without AYN settings keys and without su. It runs with the
system UID and writes only the sysfs nodes proved below; everything else uses a
framework API.

Status: source-complete, not built and not observed on a device (a ROM build
was already running; nothing was synced).

## Execution model

| Claim | Proof |
| --- | --- |
| The app shares the system UID. | `overlay/thor-assistant/AndroidManifest.xml:4` |
| It is platform-signed, privileged and installed in system_ext. | `overlay/thor-assistant/Android.bp:12-15` |
| Its domain is `thor_assistant_app`, not the broad `system_app`. | `overlay/sepolicy/seapp_contexts:1` |
| The domain is a coredomain app domain. | `overlay/sepolicy/thor_assistant.te` (`type ... coredomain`, `app_domain()`) |
| This is the model already used by AynParts. | `hardware/ayn/packages/AynParts/AndroidManifest.xml:7`, `hardware/ayn/sepolicy/qti/private/seapp_contexts:1`, `hardware/ayn/sepolicy/qti/private/aynparts_app.te:1-21` |
| No su binary is executed anywhere in the app. | `tests/assistant/test.sh` asserts the absence of `/product/bin/su` and of the old shell engine in `ThorJsBridge.java` |

The app was previously an ordinary unprivileged app that shelled out to su for
every sysfs write. The shell engine, the command queue and the su path are
removed. Framework settings go through `Settings.System`; audio goes through
`AudioManager`; only the four hardware nodes below are opened directly.

## Stick LEDs

The htr3212 LED controller is declared for the Thor in the device tree
(`kernel/ayn/qcs8550-devicetrees/moorechip/kalamap-ayn-odin2-thor.dtsi:3`,
`leds/kalamap-moorechip-leds-htr3212.dtsi`) and exposes eight multicolor zones,
four per stick: `/sys/class/leds/{left,right}:stick:{0..3}`.

| Claim | Proof |
| --- | --- |
| The nodes receive mode 0660 and owner system:system. | `hardware/ayn/init/ueventd.ayn.rc:15-19` |
| init reads the ueventd file the AYN package installs. | `system/core/init/ueventd.cpp:126-133`: a normal device parses `/system/etc/ueventd.rc`; `hardware/ayn/init/Android.bp` installs the AYN rules as that file (`device_specific`) |
| The canonical device subtrees carry the public attribute `vendor_sysfs_ayn_leds_type`. | `hardware/ayn/sepolicy/qti/vendor/genfs_contexts:2-11`, `hardware/ayn/sepolicy/qti/public/attributes:1`, `hardware/ayn/sepolicy/qti/vendor/file.te:8` |
| AynParts is granted the same access, which proves the attribute is usable from system_ext private policy. | `hardware/ayn/sepolicy/qti/private/aynparts_app.te:20` |
| `multi_intensity` is the multicolor class attribute ("r g b", 0-255). | `kernel/ayn/qcs8550/drivers/leds/led-class-multicolor.c:32-91` |

The app writes `brightness` and `multi_intensity` on all eight zones, and
reads them back for the UI. The policy grants `rw_dir_file` on the existing
public attribute; no new sysfs label is needed for LEDs.

## Backlights

Both panels register a raw backlight device named `panel0-backlight` and
`panel1-backlight`:

| Claim | Proof |
| --- | --- |
| The device name is built as `panel%u-backlight`. | `kernel/ayn/qcs8550-modules/qcom/opensource/display-drivers/msm/sde/sde_connector.c:244` |
| Its parent is the DRM card device (`dev->dev`), which places it under `.../drm/card0/`. | `sde_connector.c:246`; the app's existing `measured_fps` read uses the same `.../drm/card0/` base (`ThorJsBridge.java`) |
| `max_brightness` comes from the panel configuration. | `sde_connector.c:242-243` |
| Both `brightness` and `max_brightness` are chowned system:system by the device init. | `device/ayn/qcs8550-common/init/init.qcom.rc:220-223` |

The top panel mirrors `Settings.System.SCREEN_BRIGHTNESS` (0-255) into its
0-4095 sysfs scale. The bottom panel has no framework owner, so its level is
kept in the app's shared preferences and converted with the log law that was
measured on the device; see the constants and comments in `ThorJsBridge.java`.

## Fan

The fan is a standard `pwm-fan` device on the PM8550 PWM channel referenced
by `&pm8550_pwm_2` (the DT comments it as pwm4).

| Claim | Proof |
| --- | --- |
| The Thor device tree enables the node. | `kernel/ayn/qcs8550-devicetrees/moorechip/thermal/kalamap-moorechip-thermal.dtsi:28-40` (`status = "ok"`, `compatible = "pwm-fan"`, `pwms = <&pm8550_pwm_2 ...>`) |
| That file is included by the board DTS. | `kalamap-moorechip-common.dtsi:4`, included from `kalamap-ayn-odin2.dtsi:1`; the Thor DTS includes the same common file at line 1 |
| The driver registers a hwmon device named `pwmfan`. | `kernel/ayn/qcs8550/drivers/hwmon/pwm-fan.c:436` |
| The driver is named `pwm-fan`, and the driver core creates the `device` and `driver` symlinks that identify its parent. | `pwm-fan.c:534` (`.name = "pwm-fan"`); `drivers/base/core.c:3152-3154` (`device`); `drivers/base/dd.c:428` (`driver`) |
| The `pwm1` attribute is mode 0644. | `pwm-fan.c:169-170` returns `0644` for `hwmon_pwm` |
| `CONFIG_SENSORS_PWM_FAN` is enabled for this board. | `device/ayn/qcs8550-common/BoardConfigCommon.mk:88-93` lists `vendor/moorechip/kalama_GKI.config` last; that file sets `CONFIG_SENSORS_PWM_FAN=m` at line 36, overriding the earlier `# CONFIG_SENSORS_PWM_FAN is not set` (`vendor/kalama_GKI.config:462`) |

The hwmon index is allocated at runtime, so neither the app nor the policy can
hardcode it. The app and the helper list `/sys/class/hwmon` and identify the
fan by reading each hwmon's `device/driver` symlink: the last component is
`pwm-fan` for the fan. Reading a sysfs symlink is granted to every domain
(`system/sepolicy/private/domain.te:213`, `sysfs:lnk_file { getattr read }`),
so no generic sysfs attribute is opened. The app then writes `pwm1` (0-255,
exposed as 0-100 percent).

The attribute is created root:root 0644. ueventd cannot be extended: a normal
device parses only `/system/etc/ueventd.rc` (`system/core/init/ueventd.cpp:126-133`),
which the AYN package already owns, and init itself is forbidden to write sysfs
(`system/sepolicy/private/init.te:856`). A small root helper therefore hands
the file to the system UID once per boot:

- `overlay/hardware/thor-hardware/thor-hardware-permissions.cpp` finds the
  `pwmfan` hwmon directory and applies `chown 1000:1000` and `chmod 0660` to
  `pwm1`.
- `thor-hardware-permissions.rc` runs it once as root with only `CHOWN` and
  `FOWNER` capabilities, after `sys.boot_completed=1` so the module is loaded.
- `overlay/sepolicy/thor_hardware.te` grants it the fan subtree and those two
  capabilities only.

The same PWM is a thermal cooling device (`cooling-levels` in the DT node), so
a manual value lasts until the thermal governor next updates the fan. This is a
hardware policy conflict, not a bug in the app; the UI still reports the
current duty cycle.

## Screen modes and refresh rate

Refresh rate uses the framework settings `peak_refresh_rate` and
`min_refresh_rate` through `Settings.System` (60 or 120 Hz). Brightness is
described above. Per-panel on/off and the old "display mode" selector are
dropped; see below.

## SELinux

| Claim | Proof |
| --- | --- |
| The app runs as `android.uid.system` and is platform-signed, so seapp_contexts maps it to `thor_assistant_app` with `system_app_data_file`, the same pattern as AynParts. | `overlay/thor-assistant/AndroidManifest.xml:4` (`sharedUserId`); `overlay/thor-assistant/Android.bp:13` (`certificate: "platform"`); `overlay/sepolicy/seapp_contexts:1`; precedent `hardware/ayn/packages/AynParts/AndroidManifest.xml:7` and `hardware/ayn/sepolicy/qti/private/aynparts_app.te:1-21` |
| genfscon labels the inode reached by walking the dentry, not the `/sys/class` symlink path. | `kernel/ayn/qcs8550/security/selinux/hooks.c:1361` (`dentry_path_raw`) |
| The canonical backlight paths are `/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0/panel{0,1}-backlight`. | Derived from `sde_connector.c:244-247` (device name, parent) |
| The canonical fan path is `/devices/platform/soc/c42d000.qcom,spmi/spmi-0/0-01/c42d000.qcom,spmi:qcom,pm8550@1:pwm-fan@0`. | SPMI controller node `kalama.dtsi:3362`; PMIC and fan nodes `kalamap-moorechip-thermal.dtsi:29-30`; controller named `spmi-%d` (`spmi/spmi.c:453`), SPMI device named `%d-%02x` (`spmi.c:67`), platform child named by `of_device_make_bus_id` (`of/platform.c:74-97`), populated by the PMIC driver (`mfd/qcom-spmi-pmic.c:156`) |
| These three subtrees are labelled `thor_sysfs_backlight`, `thor_sysfs_fan` and `thor_sysfs_hwmon`. The last one is the class directory `/sys/devices/virtual/hwmon`, which the app and the helper must list to find the dynamic `hwmonN` index. | `overlay/sepolicy/genfs_contexts` |
| Path traversal needs no rule beyond the baseline every domain has: directory search on `sysfs` and read on `sysfs` symlinks (`system/sepolicy/private/domain.te:213,271`). The `/sys/class/leds` class symlink is itself labelled `sysfs_leds` (`system/sepolicy/private/genfs_contexts:137`), and following a symlink checks `lnk_file:read` on its inode (`kernel/ayn/qcs8550/security/selinux/hooks.c:3149-3168`), so the app gets exactly that one extra permission. | `overlay/sepolicy/thor_assistant.te`; `system/sepolicy/private/genfs_contexts:137` |
| The app writes only the three labelled types plus the existing AYN LED attribute. | same file: `rw_dir_file` on `thor_sysfs_backlight`, `thor_sysfs_fan` and `vendor_sysfs_ayn_leds_type` |
| init cannot be used to relabel or write sysfs. | `system/sepolicy/private/init.te:856` (`neverallow init sysfs:file { open write }`) |
| sysfs does not support extended attributes, so `restorecon`/setfilecon is not an option. | genfscon is the only labelling mechanism for sysfs; the policy uses it |

The app gets no write permission outside the three labelled hardware types and
the AYN LED attribute. Its only other reads are `sysfs_thermal` and
`proc_stat`; both are public types.

## Read-only metrics

These were moved off sysfs where the platform offers an interface:

| Metric | Source |
| --- | --- |
| Battery level and current | `BatteryManager` properties `BATTERY_PROPERTY_CAPACITY` and `BATTERY_PROPERTY_CURRENT_NOW` (`frameworks/base/core/java/android/os/BatteryManager.java:429-443`) |
| Battery voltage | `Intent.ACTION_BATTERY_CHANGED` sticky extra `BatteryManager.EXTRA_VOLTAGE` (millivolts) |
| Display refresh rate | `Display.getMode().getRefreshRate()`, through `ThorDisplays.primary()` |
| CPU frequency, RAM | `sysfs_devices_system_cpu` and `proc_meminfo`, already readable by every app domain (`domain.te:221`, `app.te:510`) |
| CPU usage | `/proc/stat`; the policy grants `proc_stat:file r_file_perms` to this domain |
| Thermal zones | `sysfs_thermal`; the policy grants `r_dir_file` to this domain |

The GPU clock (`gpuclk`) and the SDE `measured_fps` node are labelled by vendor
policy to types the platform policy cannot reference, and vendor policy grants
them only to specific vendor domains. The current GPU clock is therefore
dropped from the UI; the refresh-rate readout comes from the framework.

## Dropped, with reasons

A full-text search of `frameworks/base`, `device/ayn`, `hardware/ayn` and this
overlay returns no reader for these AYN settings keys, so a UI that writes them
would control nothing:

| Dropped | Reason |
| --- | --- |
| `dual_screen_display_mode` | No consumer. Per-panel power has no public Android 17 API; SurfaceFlinger display power is internal, and forcing it from an app would need a framework patch outside this scope. Brightness and refresh rate remain. |
| `sys.temp.disabled.touch` | No consumer, and no touch-enable node is proved in the synced sources. |
| `screen_focus_lock` | No consumer; focus follows the real input device, which is owned by thor-inputd. |
| `trigger_input_mode`, `joystick_*`, `global_gamepad_to_mouse_mode` | Superseded by `thor-inputd` (L13), which owns mapping through its AIDL interface. Writing the old keys would fight it. |
| `tcc_theme_mode` | No consumer. |
| `secondary_screen_volume_level` and the separate bottom volume slider | The device exposes one media stream; `AudioManager` has no per-panel stream volume. One media slider is kept. |
| GPU current clock and GPU busy readouts | `gpuclk` is labelled `vendor_sysfs_kgsl_gpuclk`, a vendor type that platform policy cannot reference and vendor policy grants only to `untrusted_app_25`; there is no framework API for the current GPU clock. `gpubusy` has no producer in the synced kernel sources, and the only sm8550 label for it is a `file_contexts` line (`device/qcom/sepolicy_vndr/sm8550/generic/vendor/kalama/file_contexts:309`), which cannot apply to sysfs (the SELinux table above explains why); the vendor grant (`device/qcom/sepolicy_vndr/sm8550/generic/vendor/common/domain.te:64`) therefore targets a type that no node receives, and no platform API exposes GPU load. Both readouts are dropped. |

The su-driven per-panel on/off commands (`panel0`/`panel1` backlight zeroing)
are dropped for the same reason: they were not a display mode, they only made a
panel dark, and the framework could re-apply brightness at any time.

## Build integration

The policy directory is already exported by
`overlay/BoardConfigExtra.mk` (`SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS += vendor/extra/sepolicy`).
The new files are picked up from there.

The product fragment is `overlay/hardware/product.mk`. As required by the
overlay layout, `overlay/product.mk` is not edited here; it must gain exactly:

```make
$(call inherit-product-if-exists, vendor/extra/hardware/product.mk)
```

## Tests

`tests/assistant/test.sh` checks the absence of every dropped key and of the
su engine, the presence of the sysfs paths and the framework calls, the
manifest permission set and shared UID, the new SELinux files, the helper, the
product fragment, and the proofs quoted above in this document. The UI build
(`npm ci && npm run build`) still runs from the same test.

## Unverified

- No build was run. The Java, the C++ helper, the SELinux policy and the UI
  were not compiled; the ROM build that was already running was left alone.
- Nothing was synced, and no device was reachable (`adb devices` listed
  nothing). The canonical backlight and fan dentry names are derived from the
  kernel and device-tree sources, not observed in a live `/sys`.
- `CONFIG_SENSORS_PWM_FAN=m` builds the driver as a module. Whether the vendor
  module list loads it on this image was not verified. If it is not loaded, the
  helper logs that no pwm-fan hwmon device exists and the fan controls are no-ops.
- `hardware/ayn/init/Android.bp` installs the AYN ueventd rules with
  `device_specific`; that they end up in the `/system/etc/ueventd.rc` read by
  init was read from the sources, not checked on an image.
- The thermal governor can override a manual fan value; the next thermal update
  wins.
- The SELinux policy was not compiled. It relies on public types and macros
  (`sysfs_thermal`, `proc_stat`, `app_domain`, `r_dir_file`), plus the LineageOS
  `rw_dir_file` macro from `device/lineage/sepolicy/common/public/te_macros`
  (`sepolicy.mk` exports that directory globally); a policy build would confirm
  the attribute and `genfscon` syntax.
- The bottom-panel log law was calibrated earlier on the device; it was not
  re-measured here.
- Changing the app to the system UID is a new install identity. Data written by
  an older unprivileged installation is not migrated; this is a fresh feature.
