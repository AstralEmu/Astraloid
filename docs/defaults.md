# System defaults (L20)

This overlay restores the system defaults that the old Magisk module applied
and that still make sense on a public LineageOS 24 ROM. Every upstream claim
below cites the synced LineageOS source tree; the paths are relative to its
root. Paths inside the old module are relative to that module.

The ROM is public: it must not force a country or a locale. Nothing in this
overlay sets one, and `tests/defaults/test.sh` rejects any attempt to add one.

## Implemented

### swappiness

| | |
| --- | --- |
| Old module | `service.sh:141-149` wrote 0 to `/proc/sys/vm/swappiness`. |
| Upstream | The vendor post-boot script writes 100 to the same file (`vendor/ayn/qcs8550-common/proprietary/vendor/bin/init.kernel.post_boot.sh:131`). It runs from the `kernel-post-boot` oneshot service, started on `sys.boot_completed=1` (`vendor/ayn/qcs8550-common/proprietary/vendor/etc/init/hw/init.qti.kernel.rc:153-158,160-168`). |
| Mechanism | A vendor init service that runs after the vendor one has stopped: `on property:init.svc.kernel-post-boot=stopped` starts `astraloid-swappiness` (`overlay/defaults/init/astraloid-defaults.rc`). init publishes `init.svc.<name>=stopped` when a oneshot service exits (`system/core/init/service.cpp:337`, documented in `system/core/init/README.md:907`). |

The trigger is a state transition, not a second `sys.boot_completed` handler:
the ordering between two actions on the same property would depend on rc parse
order, while the `init.svc` property is set after the vendor script has
actually exited.

The write goes through a small script run by `/vendor/bin/sh`
(`overlay/defaults/init/astraloid-defaults.sh`), in the same service form as
the vendor post-boot service itself. An init `write` builtin was rejected:
it would run in the init domain, for which the tree declares no write access
to this file, while the vendor service already proves that the
`/vendor/bin/sh` path can write it.

### Screensaver defaults

| | |
| --- | --- |
| Old module | `customize.sh:154-171` set `screensaver_enabled=1`, `screensaver_activate_on_sleep=1` and `screensaver_components=com.thor.dreams/.ThorDreamService` (secure settings). |
| Upstream | On a fresh database, `SettingsProvider` seeds those three settings from framework resources: `config_dreamsEnabledByDefault`, `config_dreamsActivatedOnSleepByDefault` and `config_dreamsDefaultComponent` (`frameworks/base/packages/SettingsProvider/src/com/android/providers/settings/DatabaseHelper.java:2219-2226`, called from `onCreate` at `:180`). AOSP defaults are true, false and the DeskClock dream (`frameworks/base/core/res/res/values/config.xml:2883,2887,2892`). |
| Mechanism | A static RRO on the `android` package overriding those three resources (`overlay/defaults/res/values/config.xml`). The component is the DreamService installed by the thor-dream fragment (L17), `com.thor.dreams/.ThorDreamService`. |

The RRO is applied before the settings database is created: the system server
starts `OverlayManagerService` at
`frameworks/base/services/java/com/android/server/SystemServer.java:1438-1439`
and installs the system providers later, at `:1664`. Preinstalled vendor
overlays are trusted to override resources that carry no `overlayable`
declaration (`frameworks/base/services/core/java/com/android/server/om/IdmapManager.java:265-273`;
the framework resources declare none). The device tree already ships a static
vendor overlay on `android` with priority 275
(`device/ayn/odin2thor/overlay/Frameworks-Thor-Overlay/AndroidManifest.xml:8-10`),
so this overlay uses the same partition and a higher priority (300).

A default only applies while the setting has no value: a user who changes the
screensaver keeps that choice across updates. The old module re-applied the
values on every boot (`service.sh:376-392`); that behaviour is deliberately
not reproduced, because a ROM default must not override a user setting.

## Dropped

Each item below is either already done by upstream, is a user preference, or
would require an upstream patch or a bootloader change.

| Old default | Reason |
| --- | --- |
| `ro.boot.wificountrycode=FR` (`system.prop`) | A public ROM must not force a country. `ro.boot.*` properties are imported from the bootloader or bootconfig by first-stage init (`system/core/init/property_service.cpp:1386,1395,1404`); a product property cannot set them. Upstream already derives the country from telephony and the locale (`packages/modules/Wifi/service/java/com/android/server/wifi/WifiCountryCode.java:60` and its fallback chain). Fixing it would need a bootloader change or an upstream patch. |
| `ime_fixed=1`, `ime_show_on_second=1`, `screen_focus_lock=1` | Not read anywhere in the synced sources (tree-wide search: no match); they are stock-ROM framework keys and would need a framework patch. Upstream already allows the IME on the bottom screen: the device display settings mark it `shouldShowIme="true"` (`device/ayn/odin2thor/configs/display/display_settings.xml:8-12`), read as the base settings before the data overlay (`frameworks/base/services/core/java/com/android/server/wm/DisplayWindowSettingsProvider.java:54-67`), and per-display focus is enabled (`hardware/ayn/overlay/dualscreen/DualScreenFrameworksResCommon/res/values/config.xml:14`). |
| `show_ime_with_hard_keyboard=1` | The only default for this key is applied by the 124 to 125 settings upgrade (`frameworks/base/packages/SettingsProvider/src/com/android/providers/settings/SettingsProvider.java:4664`), not by fresh database creation (`DatabaseHelper.java:180` loads `loadSettings`, which has no such key). Making it a fresh default needs an upstream patch. |
| `wifi_sleep_policy=2` | Already the AOSP default (`frameworks/base/packages/SettingsProvider/res/values/defaults.xml:53`, loaded at `DatabaseHelper.java:2325`). |
| `wifi_scan_throttle_enabled=0` | The default is hardcoded to true and has no resource (`packages/modules/Wifi/service/java/com/android/server/wifi/WifiSettingsConfigStore.java:83`). Changing it needs a runtime `settings put`, which is not a ROM default. |
| `screen_off_timeout=300000`, `ui_night_mode=2` | User preferences. Upstream defaults are 60 s (`defaults.xml:21`) and unset; a ROM must not choose them for the user. |
| `lockscreen.disabled=1` | A user preference, and it weakens the lock screen. Upstream default is false (`defaults.xml:89`). |
| `burn_in_protection=1` (secure) | AOSP defines `burn_in_protection` only for Wear OS (`Settings.Global.Wearable`, `frameworks/base/core/java/android/provider/Settings.java:21438`); there is no `Settings.Secure` key and no phone framework consumer. Pixel shift for this device is owned by L16 (`docs/pixel-shift.md`). |
| `alert_window_notification_state_com.thor.assistant=0` | Per-app assistant suppression, owned by the assistant app (L11), not a system default. |
| `system/usr/keylayout/gpio-keys.kl` | A gamepad key map, not a system default; input is owned by L8 to L13. |
| Periodic re-application of screen timeout and screensaver | Replaced by real defaults, which are applied once when the setting is absent and then leave the user in control. |

## Build integration

`overlay/defaults/product.mk` is the product fragment. `overlay/product.mk`
must inherit it with exactly:

```make
$(call inherit-product-if-exists, vendor/extra/defaults/product.mk)
```

The fragment installs the RRO, the init rc file and the swappiness helper.
It must not edit `overlay/product.mk` itself: each overlay owns its fragment
so independent changes do not conflict.

## Tests

`tests/defaults/test.sh` checks the fragment wiring, the Soong module, the
manifest, the exact set of overridden resources, the component against the
thor-dream manifest, the init service and trigger, the written value, the
absence of any forced country or locale, and the absence of host paths. It
runs from `tests/test.sh`.

## Unverified

- No build was run (a ROM build was already running) and nothing was synced.
  The Soong module was not compiled.
- The RRO defaults and the init trigger were proven against the sources, not
  observed on a device. In particular, the first boot that creates the
  settings database is the only boot where the RRO defaults are copied.
- SELinux policy for the vendor partition is proprietary and not in the
  synced trees. The service deliberately reuses the vendor post-boot service
  form (`/vendor/bin/sh` plus a script) so it runs with the same domain and
  permissions as the service that already writes this file.
