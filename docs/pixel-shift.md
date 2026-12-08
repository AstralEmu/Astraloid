# Pixel shift for the second OLED panel on Android 17

Status: **no safe mechanism exists to run this from a `system_ext` component
without a framework patch.** The only unpatched route requires
`android.permission.ACCESS_SURFACE_FLINGER`, a signature permission that grants
full SurfaceFlinger control, so it fails the least-privilege requirement. This
document records the proof and the options; it is the deliverable for that
reason. No app, native daemon or product fragment is added by this change.

Verified against the synced `android-17.0.0_r1` (`lineage-24.0`) tree. All
paths below are relative to the AOSP tree root.

## 1. What the previous implementation used

`thor-shift` runs as `app_process` and reflectively calls:

1. `android.view.SurfaceControl.getPhysicalDisplayToken(long)` to obtain the
   physical display token;
2. `android.view.SurfaceControl$Transaction#setDisplayProjection(IBinder, int,
   Rect, Rect)` to translate the display projection.

Call 1 no longer exists on the Java side. Call 2 still exists but needs a token
that an app can no longer obtain (sections 2 and 3).

## 2. Proof: Android 17 exposes no display token to Java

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

## 5. Options

### A. Framework patch: expose the existing offset path over `IDisplayManager` (recommended)

Reuse the proven server path instead of touching SurfaceFlinger from an app:

1. `frameworks/base/core/res/AndroidManifest.xml`: add a signature permission
   `android.permission.CONTROL_DISPLAY_OFFSETS`.
2. `frameworks/base/core/java/android/hardware/display/IDisplayManager.aidl`:
   add `@EnforcePermission("CONTROL_DISPLAY_OFFSETS") void setDisplayOffsets(int
   displayId, int x, int y);`.
3. `DisplayManagerService.java`: implement the binder method next to the other
   display methods; it forwards to the existing
   `setDisplayOffsetsInternal(displayId, x, y)`.
4. `DisplayManagerGlobal.java` and `DisplayManager.java`: add the hidden
   wrapper (`@RequiresPermission`), update `core/api/system-current.txt` with
   `make update-api`.
5. Build the `system_ext` app as the other Thor modules do
   (`android_app`, `platform_apis: true`, `certificate: "platform"`,
   `system_ext_specific: true`), add it to its own
   `overlay/<module>/product.mk` fragment, and grant only
   `CONTROL_DISPLAY_OFFSETS` through its privapp allowlist. The manifest sets
   `android:usesNonSdkApi="true"` to call the hidden wrapper
   (`frameworks/base/core/java/android/content/pm/PackageParser.java:3666-3667`).
   The app enumerates panels with `DisplayManager` (no hardcoded IDs), walks a
   bounded offset, and resets it to `(0, 0)` when disabled. No `su`, no shell
   uid, and system_server keeps the SurfaceFlinger privilege.

Cost: a small framework patch per platform rebase. Benefit: least privilege,
same code path as the framework's own burn-in protection, no native ABI.

### B. No framework patch: JNI against `libgui` (rejected)

A `system_ext` app with a JNI library calling
`getPhysicalDisplayToken`/`setDisplayProjection` and holding
`ACCESS_SURFACE_FLINGER` would work without a framework patch, but grants the
app full SurfaceFlinger control and depends on a private platform ABI. Rejected
against the least-privilege requirement.

### C. Framework-side: apply burn-in protection to every OLED display

Extend `BurnInProtectionHelper` (or `PhoneWindowManager`'s instantiation) to
drive a configured list of display IDs instead of only
`Display.DEFAULT_DISPLAY`. No app at all; the policy moves into the framework.
Still a framework patch, and it couples the ROM to a modified framework class
on every rebase.

## 6. Scope of this change

- Added: this document.
- Not added: app sources, native sources, Soong module, product fragment.
  There is no component to wire, so no `product.mk` fragment is produced.
- `tests/test.sh` is unaffected: no code, script or manifest changed.

## 7. Verification status

- Proven by reading the synced tree listed above; every claim carries a
  `file:line`.
- Not verified in this environment: no ROM build and no on-device check were
  run, and the host test suite was not executed (the shell tool could not write
  its temporary files: `EDQUOT` on the volume holding the Claude temporary
  directory). Option A must be built and checked on the device before it is
  adopted.
