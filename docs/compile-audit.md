# Compile audit of the overlay (L32)

The overlay carries Java apps, a native daemon, Soong modules and SELinux policy
that Android only compiles inside a full tree. This page records the audit that
looked for what the first Soong, javac and checkpolicy passes would reject, and
the two defects it found. Every path below is relative to the synced tree
(Lineage 24, Android 17) unless it starts with `overlay/` or `tests/`, which are
relative to this repository.

## What was run

The tree's own tools, on the overlay as it stands, not a reimplementation:

| Tool | Sources | Result |
| --- | --- | --- |
| `javac` (JDK 21, `-source 11`), platform stubs + `framework.jar` + the AIDL stub | `ThorAssistant` (16 classes), `ThorDream` (3), `ThorEq` (2) | no error |
| `aidl --lang=java`, `--lang=cpp` | `overlay/input/aidl/thor/input/IThorInput.aidl` | no error; the generated stub compiles |
| `clang++ -target aarch64-linux-android34 -std=c++17 -Wall -Wextra -Werror` | `thor-inputd.cpp`, `thor-hardware-permissions.cpp`, `daemon_policy.c`, `mapping.c`, `discovery.c` | no error |
| `aapt2 link` with `framework-res` | the three app manifests and resources | no error |
| `m4`, `checkpolicy`, `build_sepolicy filter_out`, `secilc -N`, `checkfc`, `checkseapp` | the overlay policy and its context files | no error |

The invocation of each run is recorded in the note of ticket `tk-6a99d2`.

## Defects found and fixed

### 1. `ThorAssistant` declared API 30 and calls an API 31 overload

- `overlay/thor-assistant/src/com/thor/assistant/ThorOverlay.java:65`,
  `ThorTopOverlay.java:62,105` call
  `Context#createWindowContext(Display, int, Bundle)`.
- The tree: `frameworks/base/core/java/android/content/Context.java:8439` is that
  overload; the API 30 one without a `Display` is at `:8411`.
  `prebuilts/sdk/current/public/data/api-versions.xml:15401` gives
  `createWindowContext(I, Bundle)` as `since="30"` and `:15402` gives
  `createWindowContext(Display, I, Bundle)` as `since="31"`.
- Why it fails the build: for a module whose `min_sdk_version` is below the
  compile SDK, Soong adds `NewApi` to the lint checks it turns into errors
  (`build/soong/java/lint.go:35`; `--disable_check NewApi` is refused in that
  case at `:393-394`).
- Fix: `min_sdk_version` and `minSdkVersion` are 31 now, and
  `tests/assistant/test.sh` fails below 31.

### 2. `ThorEq` declared API 26 and uses `DynamicsProcessing` (API 28)

- `overlay/thor-eq/src/com/thor/eq/EqService.java:61-88` builds
  `DynamicsProcessing`, its `Eq`, `EqBand`, `Limiter` and `Config.Builder`.
- The tree: `prebuilts/sdk/current/public/data/api-versions.xml:39773` marks the
  whole class `since="28"`; the members used are at
  `frameworks/base/media/java/android/media/audiofx/DynamicsProcessing.java:182`
  (constructor), `:477` (`EqBand`), `:721` (`Eq`), `:917` (`Limiter`), `:1236`
  (`Config`).
- Fix: `min_sdk_version` and `minSdkVersion` are 28 now, and
  `tests/media/test.sh` fails below 28.

Both are lint-stage defects, not javac ones: Soong registers a per-module
`<module>-lint` target and the global `lint-check`; a plain `m bacon` does not
build them.

## The four earlier fixes, re-verified against the tree

| Fix | Proof |
| --- | --- |
| `thor_input` and `thor_hardware` are `coredomain` | `system/sepolicy/private/domain.te:1256-1264` neverallows `entrypoint` on a non-vendor `file_type` for `{ domain -coredomain }`; `:1250-1254` allows it to `coredomain`, and both executables are `system_file_type` |
| `thor.input` reachable from the assistant | `overlay/sepolicy/seapp_contexts:1` maps `com.thor.assistant` to `thor_assistant_app` |
| `WRITE_SECURE_SETTINGS` in the privapp allowlist | `frameworks/base/core/res/AndroidManifest.xml:5775-5776`: `signature\|privileged\|development\|role\|installer` |
| `RECEIVER_EXPORTED` on the debug receiver | `frameworks/base/core/java/android/content/Context.java:3660` (target 34+ must pass one of the two flags for a non-system broadcast), constant at `:846`; `overlay/thor-assistant/Android.bp:17` sets `target_sdk_version "current"` |

## Checked and found consistent

- Every imported class, method and field exists with the used signature,
  including hidden ones: `ServiceManager.getService`,
  `PowerManager.shutdown(boolean)` (`PowerManager.java:3036`),
  `ActivityTaskManager.getInstance()` (`ActivityTaskManager.java:144`),
  `TaskStackListener.onTaskMovedToFront` (`TaskStackListener.java:109`).
- Every permission the three manifests request exists in
  `frameworks/base/core/res/AndroidManifest.xml`; the privileged ones are all in
  the allowlist.
- Every SELinux type the overlay declares comes from public platform policy or
  from `hardware/ayn/sepolicy`, and no new type collides with a platform one.
- Every Soong property used by the overlay's `Android.bp` files belongs to the
  module type that declares it.

## Limits

- Soong itself was not run: a ROM build was in progress on the build server and
  nothing was synced. The modules were checked against the Soong sources and by
  running the individual tools.
- `javac` ran as JDK 21 with `-source 11`; Soong uses turbine and javac with the
  same platform stubs.
- The `neverallow` check of the merged policy could not be reproduced by hand:
  the base type attributes are regenerated, so a rebuilt policy differs from the
  shipped one. Compilation and the context checks are proven; the `neverallow`
  status of the merged policy is not.
- Nothing was observed on a device: no boot, no service start, no sysfs write.
