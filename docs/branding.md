# Branding (L28)

## Boot animation

`overlay/branding/bootanimation.zip` is the owner's animation, shipped as is: 1080 x 1080,
30 fps, one looping part of 330 frames, stored (not compressed) as Android expects.

LineageOS builds `bootanimation.zip` with the `gen-bootanimation.zip` generator and installs it
with `prebuilt_media` in `vendor/lineage/bootanimation/Android.bp` (`vendor/lineage/config/common.mk:134`
adds it to the product). The same file reads the `TARGET_BOOTANIMATION` variable
(`vendor/lineage/config/BoardConfigSoong.mk`) and, when it is set, copies that tree-relative file instead of
generating one. `overlay/BoardConfigExtra.mk` sets it to `vendor/extra/branding/bootanimation.zip`
(`build/make/core/board_config.mk:255` reads that file before `config.mk:502` includes `BoardConfigSoong.mk`).
The product keeps one module and one install rule for `/product/media/bootanimation.zip`; the dark-theme
symlink of upstream points to that name.

A first design declared a second `prebuilt_media` module with `overrides: ["bootanimation.zip"]`. CI run
48552237238 refused it: kati stopped with "overriding commands for target
`out/target/product/odin2thor/product/media/bootanimation.zip`", because both modules were installed.
`tests/branding/test.sh` now rejects any overlay module that mentions the animation.

Not verified yet: that the animation shows on the console (needs a device), and that the built file is the
artwork (the image check `scripts/check-product.sh` compares its SHA-256 after the next build). The generator
copies the file without declaring it as an input, so Ninja does not rebuild the animation when only the zip changes.

The zip weighs about 33 MiB and is committed to the repository: each replacement adds that weight
to the history.

## Logos

`overlay/branding/logo_couleur.svg` and `logo_gris.svg` are the sources (four flat paths each).
`scripts/svg-to-vector.py` converts them to Android VectorDrawables: it scales the artwork into
the safe zone of a 108 dp adaptive icon layer and drops the SVG metadata. The results are
committed under `overlay/thor-assistant/res/drawable/` and checked against the converter by
`tests/branding/test.sh` (a stale file fails the test).

| Layer | File |
| --- | --- |
| foreground | `ic_launcher_foreground.xml` (colour logo) |
| monochrome (themed icons, Android 13+) | `ic_launcher_monochrome.xml` (grey logo) |
| background | `ic_launcher_background.xml` (flat dark) |

The adaptive icon is `res/mipmap-anydpi-v26/ic_launcher.xml`; `ThorAssistant` references it with
`android:icon` and `android:roundIcon`. Thor Assistant is the only overlay app with a launcher
entry: `ThorDream` and `ThorEq` have no activity, so they show no icon.

## ROM names (L29)

Two static resource overlays replace the LineageOS names. All proofs are paths of the synced
`lineage-24.0` tree (`$HOME/.cache/astraloid/tree`); no ROM build was run.

| What the user sees | Where it comes from | Overlay |
| --- | --- | --- |
| About phone, row "LineageOS version" | `packages/apps/Settings/res/xml/my_device_info.xml:150-152` (`@*lineageos.platform:string/lineage_version`); the Kotlin preference reads `org.lineageos.platform.internal.R.string.lineage_version` (`packages/apps/Settings/src/com/android/settings/deviceinfo/firmwareversion/LineageVersionDetailPreference.kt:50`) | `AstraloidSdkOverlay` |
| `lineage_api_level`, `lineage_updates`, `lineageos_system_label` | `lineage-sdk/lineage/res/res/values/strings.xml:9,88,90,92` | `AstraloidSdkOverlay` |
| Settings entry "LineageOS Settings", easter egg title, category | `packages/apps/LineageParts/res/values/strings.xml:9,37,654`; label at `packages/apps/LineageParts/AndroidManifest.xml:38` | `AstraloidPartsOverlay` |
| Logo of the version easter egg (tap the version row) | `R.drawable.logo_lineage` read by `PlatLogoActivity.java:60` and `OctopusDrawable.java:76` in `packages/apps/LineageParts/src/org/lineageos/lineageparts/` | `AstraloidPartsOverlay` (`res/drawable/logo_lineage.xml`) |

`lineageos.platform` is the package of `org.lineageos.platform-res` (`lineage-sdk/lineage/res/AndroidManifest.xml:10`,
`lineage-sdk/Android.bp:7`). The AYN device tree already targets it with a static overlay
(`hardware/ayn/overlay/lineage/LineageSDKOverlayCommon/AndroidManifest.xml:8`, priority 100, `vendor: true`), so the
mechanism and the package name are known to be accepted by the platform; Astraloid uses priority 300.
`org.lineageos.lineageparts` is the package of `packages/apps/LineageParts/AndroidManifest.xml:8`, a
`system_ext` app (`packages/apps/LineageParts/Android.bp:19`), hence `system_ext_specific` for its overlay. Neither target
declares `<overlayable>` (no match in `lineage-sdk/lineage/res/res/values`); the overlay is static and preinstalled, and
`IdmapManager.enforceOverlayable` (`frameworks/base/services/core/java/com/android/server/om/IdmapManager.java:256-274`)
enforces policies for overlays that target Q or later, which is the open point below.

The logo drawable is generated by `scripts/svg-to-vector.py --plain` from `logo_couleur.svg` (256 dp on the
longest side, no adaptive safe zone) and checked by `tests/branding/test.sh`.

Strings are overridden in the default locale only. LineageOS ships these strings in 61 locales (`values-*`);
an overlay value in `values/` does not replace a translated `values-xx` entry of the target, so a device set to
French (or any other translated locale) still shows the upstream wording. A French overlay was written and removed:
the repository guard refuses French text in tracked files. Per-locale overlays need an owner decision on that rule.

Left unchanged on purpose: the "LineageOS statistics" screen (`anonymous_statistics_*`). It names the LineageOS
statistics service that receives the data, so renaming it would misdescribe where the data goes.

### First-boot setup wizard

`AstraloidSetupWizardOverlay` (`overlay/branding/setupwizard/`) targets `org.lineageos.setupwizard`, a
`system_ext` app (`packages/apps/SetupWizard/app/src/main/AndroidManifest.xml:8`). It replaces `os_name`
(not translated upstream, so "Welcome to ..." says Astraloid in every locale), `drawable/logo`,
`raw/lottie_welcome` (generated by `scripts/lottie-logo.py`) and the button colors.

The other strings are overridden in the default locale only. On the diagnostic data page, a translated
locale builds "send data to %s" from `os_name` and therefore names Astraloid, while the data goes to
LineageOS: open point, it needs per-locale overlays.

Not verified: Soong build and rendering on a console.

### Default wallpaper

`AstraloidWallpaperOverlay` (`overlay/branding/wallpaper/`) replaces `drawable/default_wallpaper` of the
framework with the owner's picture (2560x1440, stored as a quality 95 JPEG). LineageOS ships its own under
`vendor/lineage/overlay/common/frameworks/base/core/res/res/` in several qualifiers, so the same file is
given for each of them. It applies while the user has not chosen a wallpaper.

Not verified: Soong build, which panels show it, and the crop on each.

### Recovery

Black background, midnight blue as primary color (frame, menu selection), the yellow of the logo as
secondary color (titles, texts), and the Astraloid logo in place of the LineageOS mark, on the
recovery and fastbootd screens and in the install animation. fastbootd keeps its orange. The colors are constants of the recovery C++ code
(`bootable/recovery/recovery_ui/screen_ui.cpp`, `SetColor`) and the pictures belong to one
`prebuilt_res` module per density, so no overlay can change them. The owner chose to patch upstream
here: `brand_recovery` (`scripts/lib.sh`), run before the build, applies
`overlay/branding/recovery/colors.patch`, copies the pictures of that directory and turns the purple
of the other palette pictures midnight blue (`scripts/recovery-images.py`). The sync restores the upstream files first.
The build stops when the patch no longer applies.

The console LEDs light blue in the recovery instead of purple: `overlay/branding/recovery/led.patch`
changes the color of `hardware/ayn/services/recovery_rgb/main.cpp`. fastboot keeps its orange.

The committed pictures derive from the LineageOS ones (Apache-2.0); regenerate them with
`scripts/recovery-art.py <tree>/bootable/recovery overlay/branding/logo_couleur.svg overlay/branding/recovery`.

Not verified: the look on a console.

### Not verified

- Rendering on a device, and that the Settings row, the Settings entry and the easter egg show the new text and logo.
- Soong acceptance of the two modules and their install paths (needs the ROM build of L26).
- That the platform accepts both static overlays: `enforceOverlayable` returns true for an overlay targeting Q or later,
  so a target without `<overlayable>` needs the overlay to be preinstalled and static; this is the same assumption as
  `AstraloidDefaultsOverlay`. Check `cmd overlay list` on the first build.
- Wording in locales other than the default (see above).
