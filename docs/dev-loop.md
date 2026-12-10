# Dev loop: incremental modules and live deploy (L27)

A full ROM build takes hours. A change to one overlay module can be built in
the existing tree and pushed to a connected console in a minute:

    ./astraloid module ThorAssistant
    ./astraloid deploy ThorAssistant

`module` runs `m <module>` inside the same container as `./astraloid build`;
`deploy` runs on the host, where adb lives. `scripts/deploy-module.sh <module>`
is the standalone form of `./astraloid deploy`.

## Module name and installed path

`<module>` is the Soong module name declared in `overlay/**/Android.bp`. The
installed path is derived from the module's own Blueprint properties by
`scripts/module-info.py`; no path, package or module list is hardcoded:

| Blueprint property | Derived installed path |
| --- | --- |
| `system_ext_specific` / `vendor` or `vendor_specific` / `product_specific` / default | partition `system_ext` / `vendor` / `product` / `system` |
| `android_app`, `android_app_import` | `/<partition>/app/<name>/<name>.apk`, or `/<partition>/priv-app/<name>/<name>.apk` with `privileged: true` (`build/soong/java/app.go:853`) |
| `runtime_resource_overlay` | `/<partition>/overlay/[<theme>/]<name>.apk` (`build/soong/java/rro.go:210`) |
| `cc_binary` | `/<partition>/bin/[<relative_install_path>/]<name>` |
| `cc_binary` with `init_rc` | also `/<partition>/etc/init/<rc basename>` |
| `prebuilt_etc` | `/<partition>/etc/[<sub_dir>/]<filename, src basename or name>` |
| `java_library` with `installable: true` | `/<partition>/framework/<name>.jar` |
| `required: [...]` | the required modules' files are pushed too |

The same records carry the app package from its `AndroidManifest.xml`, the init
service declared by `init_rc`, and whether deploy must restart an app or a
service. Build-only modules (`aidl_interface`, libraries) can be built with
`module`; `deploy` refuses them because they install no device artifact.

Examples of module names: `ThorAssistant`, `ThorDream`, `ThorEq`,
`thor-inputd`, `thor-hardware-permissions`, `AstraloidDefaultsOverlay`,
`Obtainium`.

`./astraloid module` validates the name on the host before starting a
container, so a typo fails immediately. `tests/devloop/test.sh` exercises the
derivation against the real overlay and against a synthetic module, so adding a
module to an `Android.bp` needs no script change.

## Deploy

`scripts/deploy-module.sh <module>` (also `./astraloid deploy <module>`)
does, in order:

1. derive every installed file from the module's `Android.bp` and require the
   host artifact under `$ASTRALOID_HOME/tree/out/target/product/<device>/`
   (or `$ANDROID_PRODUCT_OUT`);
2. require `adb get-state` to report `device`;
3. `adb root`, then verify that `adb shell id -u` returns 0 (a production
   build refuses root with a clear error);
4. `adb remount`, then write and remove a test file on each target partition:
   a refused remount or a still read-only partition stops the deploy;
5. create the target directories, `adb push` every file, set its mode
   (`0755` for binaries, `0644` otherwise) and run `restorecon -RF`;
6. restart the app: when a launcher activity resolves, `am force-stop` then
   `am start -n <activity>`; otherwise kill its process (force-stop would
   leave an activity-less app in the stopped state; a sticky service is
   restarted by the system, otherwise the next start loads the new build). Or
   restart the init service (`stop`, `start`, then verify that
   `init.svc.<service>` is `running`). A one-shot service is started once and
   may finish as `stopped`; it is not stopped first.

Init parses `.rc` files and PackageManager reads permission XML and app
manifests at boot. Deploying a changed init service definition, permission file
or manifest therefore still needs a reboot; replacing a binary, APK body or
asset and restarting the process works live.

`ADB` overrides the adb binary. `ASTRALOID_HOME`, `ASTRALOID_DEVICE` and
`ANDROID_PRODUCT_OUT` follow the build settings; `ASTRALOID_DEVICE` uses the
same default as the build.

### Failure modes

| Situation | Message |
| --- | --- |
| no adb device | `no adb device: connect the Thor console with USB debugging enabled` |
| production build | `adb root refused: the device does not run a debuggable build` |
| verity enabled | `adb remount refused: ... (run adb disable-verity, reboot, then retry)` |
| module not built | `artifact not found: ... (run ./astraloid module <name> first)` |
| build-only module | `module <name> installs no device artifact ... nothing to deploy` |

`adb root` and `adb remount` are development-only. Nothing in CI calls the
deploy helper.

## Prebuilt modules

`apply_overlay` uses `rsync --delete`, so it removes the files fetched for a
prebuilt module. `module` runs the `fetch-*.sh` script sitting next to the
module's `Android.bp` before Soong reads it; for `Obtainium` that is
`overlay/apps/fetch-apps.sh`, which verifies every pinned SHA-256. A module
whose directory holds a `ui/package.json` first rebuilds the Thor Assistant UI
bundles that the app's `asset_dirs` consume.

## Verification

    bash tests/test.sh

`tests/devloop/test.sh` covers the installed-path derivation and the deploy
failure modes with a stub adb. `astraloid`, `scripts/*.sh`, `tests/test.sh`
and `tests/devloop/test.sh` pass shellcheck 0.9.0 and 0.12.0 with `-x` and no
disable.

## Unverified

- No ROM build was run, as the task forbids it: `m <module>`, the generated
  artifact paths and the existence checks in `scripts/in-container.sh` are not
  proven against a real LineageOS tree. The Blueprint parsing of
  `scripts/module-info.py` is covered by the host tests, not by Soong.
- No device was connected: `adb root`, `adb remount`, push, `restorecon`, app
  restart and init service restart are exercised only against the stub adb in
  `tests/devloop/test.sh`. The console's remount mode (overlayfs or
  `disable-verity`) and the exact `am start` behaviour after replacing a
  system APK were not observed.
- The SELinux context of pushed files is best-effort: `restorecon -RF` runs,
  but a new binary or a new path still needs a matching policy; validating it
  needs an enforcing build (the ticket note keeps `setenforce 0` for function
  only).
