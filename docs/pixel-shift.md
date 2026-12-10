# Pixel shift of the OLED panels on Android 17

Status: **delivered** by `overlay/pixel-shift`, a service inside system_server,
without any framework patch (route approved by the owner on 2026-12-10). It
publishes no binder interface, asks for no permission and shows no notification.
Not yet observed on a device (section 7).

Paths starting with `overlay/`, `scripts/` or `tests/` are in this repository;
all others are relative to the synced `android-17.0.0_r1` (`lineage-24.0`) tree.

## 1. The delivered service

Every 60 s of uptime the offset advances by one pixel along a serpentine walk of
the square of radius 4 px, the scheme of
`BurnInProtectionHelper#adjustOffsets`, and is applied to every enumerated
display that is not virtual or overlay (a recording or cast target is not a
panel). No display id is written anywhere. On shutdown the walk stops and every
panel goes back to (0, 0). Radius and interval are the two constants of
`PixelShiftService`.

| Piece | Proof |
|---|---|
| Walk, bounded and continuous | `overlay/pixel-shift/src/org/astraloid/server/pixelshift/PixelShiftPath.java`, tested by `tests/pixel-shift/PathTest.java` |
| Service, enumeration, reset | `overlay/pixel-shift/src/org/astraloid/server/pixelshift/PixelShiftService.java` |
| Jar and overlay, modelled on `tv-services` | `overlay/pixel-shift/Android.bp`; `frameworks/opt/tv/tvsystem/services/services/Android.bp` |
| On the system_server classpath | `overlay/pixel-shift/product.mk` (`PRODUCT_SYSTEM_SERVER_JARS_EXTRA`, as `device/google/atv/products/atv_system_ext.mk:33`; the list is described in `build/make/core/product.mk`) |
| Class started from the framework array | `frameworks/base/services/java/com/android/server/SystemServer.java:3298-3310` |
| The array is empty upstream and may be overlaid | `frameworks/base/core/res/res/values/config.xml:5606`; `frameworks/base/core/res` declares no `<overlayable>` |
| Nothing else of this device sets the array | the only other values in the tree are in `frameworks/opt/tv` and `device/google/sdv`, not part of this product |
| The framework burn-in helper does not compete for the offset | `frameworks/base/core/res/res/values/config.xml:4368` (`config_enableBurnInProtection` is false, no override in `device/ayn` or `hardware/ayn`) |
| Input follows the shifted picture | `frameworks/base/services/core/java/com/android/server/display/DisplayDevice.java:453-457` (the viewport's physical frame is the projected display rect) |

`DisplayManager` has no `getDisplayIds()` method: the ids come from
`DisplayManager.getDisplays()`
(`frameworks/base/core/java/android/hardware/display/DisplayManager.java:897`).

## 2. Proof: Android 17 exposes no display token to Java

The old module's `thor-shift` ran as `app_process` and reflectively called
`SurfaceControl.getPhysicalDisplayToken(long)`, then
`SurfaceControl$Transaction#setDisplayProjection`. Sections 2 to 4 show why
that cannot be ported as an app or a daemon.

| Claim | Proof |
|---|---|
| `SurfaceControl` has no physical-display member at all | A full-text search of `frameworks/base/core/java/android/view/SurfaceControl.java` for `PhysicalDisplay` returns no match |
| Its display natives take an already-obtained token from the caller | `frameworks/base/core/java/android/view/SurfaceControl.java:214-249` |
| The projection wrapper is still present but hidden | `frameworks/base/core/java/android/view/SurfaceControl.java:4480-4495`; listed as max-target-O in `frameworks/base/boot/hiddenapi/hiddenapi-max-target-o.txt:61365` |
| The surviving token getter lives in the server package | `frameworks/base/services/core/java/com/android/server/display/DisplayControl.java:105-114` |
| It is backed by native code only reachable through that server class | `frameworks/base/services/core/jni/com_android_server_display_DisplayControl.cpp:178-183` and its JNI table at `195-198` |
| Its production callers are all in system_server | `frameworks/base/services/core/java/com/android/server/display/LocalDisplayAdapter.java:142,149,1815-1820` |
| No binder method exposes a token | `frameworks/base/core/java/android/hardware/display/IDisplayManager.aidl` has no token member; `frameworks/base/core/java/android/hardware/display/DisplayManagerGlobal.java` has no wrapper |

The getter that remains (`DisplayControl`) is in package
`com.android.server.display`, compiled into `services`, not on an app
classpath.

## 3. Proof: the framework's own burn-in protection is system_server-only

The framework already implements exactly the requested behaviour, but inside
system_server:

| Step | Proof |
|---|---|
| Burn-in protection is bound to the default display only | `frameworks/base/services/core/java/com/android/server/policy/BurnInProtectionHelper.java:120` (`getDisplay(Display.DEFAULT_DISPLAY)`) |
| It asks the display service to shift the projection | `BurnInProtectionHelper.java:153,275,291` (`DisplayManagerInternal.setDisplayOffsets(...)`) |
| `DisplayManagerInternal` is an in-process service, not a binder interface | `frameworks/base/services/core/java/com/android/server/display/DisplayManagerService.java:798` (`publishLocalService(DisplayManagerInternal.class, new LocalService())`); the API itself is `frameworks/base/core/java/android/hardware/display/DisplayManagerInternal.java:280-290` |
| The implementation stores the offset | `DisplayManagerService.java:6585` (`class LocalService extends DisplayManagerInternal`), `:6797-6800` (method), `:3590-3606` (internal setter) |
| The offset is applied to the display projection | `frameworks/base/services/core/java/com/android/server/display/LogicalDisplay.java:857-865` (orientation-aware offset), `:875-876` (commit), `:980-983` (setter) |
| The transaction is submitted with the server's own token | `frameworks/base/services/core/java/com/android/server/display/DisplayDevice.java:372-393`, especially `:392` |

There is **no app-facing counterpart**: `IDisplayManager.aidl` has no
`setDisplayOffsets`, and neither `DisplayManagerGlobal` nor `DisplayManager`
wraps it. An app cannot reach a `LocalService` of system_server.

## 4. The native shortcut and its privilege cost

The native stacks still support the old mechanism:

- `SurfaceComposerClient::getPhysicalDisplayToken(PhysicalDisplayId)`:
  `frameworks/native/libs/gui/include/gui/SurfaceComposerClient.h:443-445`,
  implementation `frameworks/native/libs/gui/SurfaceComposerClient.cpp:1297-1300`,
  AIDL `frameworks/native/libs/gui/aidl/android/gui/ISurfaceComposer.aidl:139`.
- `Transaction::setDisplayProjection(...)`:
  `SurfaceComposerClient.h:923-934`, implementation
  `SurfaceComposerClient.cpp:2479-2488`.

But SurfaceFlinger strips the projection change unless the caller holds
`ACCESS_SURFACE_FLINGER`:

```
frameworks/native/libs/gui/LayerState.cpp:569-574
    if (what & DisplayState::eDisplayProjectionChanged) {
        if (!(permissions & layer_state_t::Permission::ACCESS_SURFACE_FLINGER)) {
            what &= ~DisplayState::eDisplayProjectionChanged;
            ALOGE("Stripped attempt to set eDisplayProjectionChanged in sanitize");
```

That permission is `signature`-only
(`frameworks/base/core/res/AndroidManifest.xml:7291-7293`) and maps to the
broad SurfaceFlinger permission set
(`frameworks/native/libs/gui/LayerStatePermissions.cpp:27-33`). A
`system_ext` app could therefore reach the mechanism only by (a) holding the
same signature permission as WindowManager/SurfaceFlinger clients and (b)
binding a JNI shim against private `libgui`
(`frameworks/native/libs/gui/Android.bp:633,650`). That is not least
privilege, and it re-creates the private-ABI dependency that broke the original
tool.

## 5. Routes not taken

An app calling a new `IDisplayManager` method, or an extension of
`BurnInProtectionHelper` to every display, both need a framework patch carried
on every rebase. A JNI shim on `libgui` needs `ACCESS_SURFACE_FLINGER`
(section 4). The system_server service needs neither.

## 6. Checks

- `bash tests/test.sh` runs `tests/pixel-shift/test.sh` (walk on the host JVM,
  packaging contract, installed paths); the CI job installs the JDK.
- With the tree tools: `javac` 21 (`-source 8`, boot classpath made of
  `core-oj`, `core-libart`, `framework.jar` and `services.core.unboosted`)
  compiles both sources without error; `aapt2` links the overlay against
  `framework-res` and the array holds the service class.

## 7. Unverified on device

No ROM was built and no console was used.

- Soong build, dexpreopt checks of the new system_server jar, and boot.
- Service start, and no crash or SELinux denial in system_server.
- The offset actually visible on both panels, including after rotation.
- Touch accuracy while shifted.
- Whether the 4 px black edge is noticeable.
