# Thor media apps: third-party notices and Android 17 compatibility

This repository preinstalls two media apps, both built from source by Soong as
platform-signed `system_ext` apps:

| App | Soong module | Source |
|---|---|---|
| Thor Screen Shield (OLED screensaver) | `ThorDream` | `overlay/thor-dream/` |
| Thor EQ (system equalizer) | `ThorEq` | `overlay/thor-eq/` |

No prebuilt APK, DEX, class file, JAR, native library or signing key from the
original development directories is committed. Only source, resources and
assets are shipped; the APK is produced by the platform build.

## Third-party material

### JamesDSP preset values

`overlay/thor-eq/src/com/thor/eq/EqService.java` reproduces the 18-band
frequency/gain table and the limiter/post-gain parameters published with
JamesDSPManager (JamesDSP), which is licensed under GPL-3.0. Only numeric
preset values are reproduced; no JamesDSP source code, binary, resource or
library is included in this repository. The licence text is available at
<https://www.gnu.org/licenses/gpl-3.0.txt>.

Everything else in the two apps is original project code. The repository as a
whole is licensed under MPL-2.0 (see `LICENSE`).

## Android 17 API verification

Verified against the synced `android-17.0.0_r1` (`lineage-24.0`) tree. Every
API the two apps use still exists there:

| API | Proof |
|---|---|
| `DreamService.setScreenBright(boolean)` | `frameworks/base/core/java/android/service/dreams/DreamService.java:846` |
| `DreamService.setInteractive(boolean)` | `frameworks/base/core/java/android/service/dreams/DreamService.java:803` |
| `DreamService.setFullscreen(boolean)` | `frameworks/base/core/java/android/service/dreams/DreamService.java:823` |
| `DreamService.wakeUp()` | `frameworks/base/core/java/android/service/dreams/DreamService.java:1353` |
| `WebView.setDataDirectorySuffix(String)` | `frameworks/base/core/java/android/webkit/WebView.java:2067` |
| `Presentation(Context, Display)` | `frameworks/base/core/java/android/app/Presentation.java:184` |
| `Intent.ACTION_CLOSE_SYSTEM_DIALOGS` | `frameworks/base/core/java/android/content/Intent.java:2859` |
| `DynamicsProcessing(int, int, Config)` | `frameworks/base/media/java/android/media/audiofx/DynamicsProcessing.java:182` |
| `DynamicsProcessing.Eq(boolean, boolean, int)` | `frameworks/base/media/java/android/media/audiofx/DynamicsProcessing.java:721` |
| `DynamicsProcessing.EqBand(boolean, float, float)` | `frameworks/base/media/java/android/media/audiofx/DynamicsProcessing.java:477` |
| `DynamicsProcessing.Limiter(8 args)` | `frameworks/base/media/java/android/media/audiofx/DynamicsProcessing.java:917` |
| `DynamicsProcessing.Config.Builder(9 args)` | `frameworks/base/media/java/android/media/audiofx/DynamicsProcessing.java:1638` |
| `Notification.Builder(Context, String)` | `frameworks/base/core/java/android/app/Notification.java:5131` |
| `Service.startForeground(int, Notification)` | `frameworks/base/core/java/android/app/Service.java:772` |

No API used by these apps was removed, so no replacement was needed.

## Target SDK

Both modules keep `target_sdk_version: "33"`, the level the app code was
written for. The property is explicit because Soong resolves the target SDK of
a `platform_apis` module to the platform level when the property is absent
(`build/soong/java/base.go:900-903`), and the manifest fixer then writes that
value into the merged manifest (`build/soong/java/android_manifest.go:158`).

API 34 behaviours that the code does not implement do not apply to a target 33
app:

- The foreground-service type check is enabled only above API 33
  (`frameworks/base/core/java/android/app/ForegroundServiceTypePolicy.java:155-162`,
  `@EnabledAfter(targetSdkVersion = TIRAMISU)`), so `EqService.startForeground`
  without a type remains valid.
- The receiver export-flag requirement starts at API 34
  (`frameworks/base/core/java/android/content/Context.java:3660`), so the
  screensaver's `registerReceiver` call remains valid.

Raising the target SDK is therefore a separate functional change, not part of
preinstalling the apps.

## Security notes

- Neither app uses `su`, `Runtime.exec`, `ProcessBuilder` or a `/data/adb`
  helper. They call platform APIs only.
- `EqService` is declared `android:exported="true"` with no permission in the
  original app. It is kept as-is and flagged here: the service is already
  persistent and applies a fixed EQ, so the attack surface is limited to
  starting an already-running service.
- `BootReceiver` is exported for the protected `BOOT_COMPLETED` and
  `LOCKED_BOOT_COMPLETED` broadcasts. Third-party apps cannot send protected
  broadcasts.
- `ThorEq` is a persistent system app on `system_ext`: the platform starts
  every system-partition scan with `SCAN_AS_SYSTEM`
  (`frameworks/base/services/core/java/com/android/server/pm/PackageManagerService.java:8602-8616`),
  which sets the package as system
  (`frameworks/base/services/core/java/com/android/server/pm/ScanPackageUtils.java:920-925`),
  and persistence is gated on that system state
  (`frameworks/base/services/core/java/com/android/server/pm/PackageManagerService.java:7368`).

## Product wiring

Each app owns a product fragment: `overlay/thor-dream/product.mk` and
`overlay/thor-eq/product.mk`. They are not inherited by `overlay/product.mk`
yet; the integration adds:

    $(call inherit-product-if-exists, vendor/extra/thor-dream/product.mk)
    $(call inherit-product-if-exists, vendor/extra/thor-eq/product.mk)
