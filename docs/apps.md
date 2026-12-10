# Preinstalled apps (L21)

This overlay adds one upstream application to the product: Obtainium v1.7.5.
The APK is not committed. The build fetches it from the upstream release,
pins the version and verifies its SHA-256; the same rule applies to the
optional Obtainium emulation pack and to both license texts.

## Shipped files

| Item | Version | License | Installed path |
| --- | --- | --- | --- |
| Obtainium | v1.7.5 | GPL-3.0 | `/product/app/Obtainium/Obtainium.apk` |
| Obtainium emulation pack | v8.2.0 | Unlicense | `/product/etc/obtainium/obtainium-emulation-pack.json` |
| Obtainium license | v1.7.5 | GPL-3.0 | `/product/etc/obtainium/Obtainium-LICENSE.txt` |
| Emulation pack license | v8.2.0 | Unlicense | `/product/etc/obtainium/emulation-pack-LICENSE.txt` |
| Obtainium source offer | v1.7.5 | - | `/product/etc/obtainium/obtainium-source-offer.txt` |

`android_app_import` keeps the upstream signature (`presigned: true`, with
`preprocessed: true`: the APK targets SDK 30 or later, so Soong must not
re-sign or re-align it; proven by `build/soong/scripts/check_prebuilt_presigned_apk.py`
and CI run 48433718934) and installs the APK as a normal unprivileged product app. The pack and the
notices are `prebuilt_etc` files under `/product/etc/obtainium`.

## Pins

`overlay/apps/obtainium.pin` is the single source of truth. Every URL is
versioned and every download is checked before it is moved into place.

| Artifact | Size | SHA-256 |
| --- | ---: | --- |
| `app-arm64-v8a-release.apk` | 34,089,646 | `dd80da62348d5ad57a8d53ef4247f90d4f58c396a4ab797218ca3eb6d3b96918` |
| `obtainium-emulation-pack-v8.2.0.json` | 93,931 | `d489b5479acf96ac539be7f795b24c44ffacd7fe8161705c18532dd90c3bb683` |
| Obtainium `LICENSE.txt` | 35,149 | `3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986` |
| Emulation pack `LICENSE` | 1,211 | `6b0382b16279f26ff69014300541967a356a666eb0b91b422f6862f6b7dad17e` |

Source offer: the complete corresponding source for Obtainium v1.7.5 is
<https://github.com/ImranR98/Obtainium/tree/v1.7.5>. The same text is
installed on the device in `obtainium-source-offer.txt`.

The emulation pack is a configuration file, not an app. It is installed
read-only at `/product/etc/obtainium/obtainium-emulation-pack.json` and
defines 83 app entries; it does not install them. The pack is metadata only:
each referenced application keeps its own license and is downloaded by
Obtainium from its own source. On a user build the system file picker may not
expose `/product/etc`; if it does not, pull the file with `adb pull` and import
it from the host. The import was not exercised on a device.

## Cocoon is not bundled

Cocoon (`rip.moth.cocoonshell`) is not shipped. On 2026-12-08 the upstream
repository `KansoMirai/CocoonFE` (the former `inssekt/CocoonFE` redirect)
reported no license through the GitHub API (`license: null`) and its
`/license` endpoint returned 404. No redistribution terms were found on the
repository or on `cocoon-shell.com`. Bundling it in a public ROM without a
license would not be redistributable. It can be added only with a written
redistribution permission from the author, or if the project publishes a
license that allows it.

## Installer spoofing is not reproduced

The old Magisk module installed the same APK with:

    pm install -r -i com.android.vending --user 0 <apk>

That overrides the installer package to the Play Store. This overlay does not
reproduce it: the APK is a product preinstall parsed by PackageManager at
first boot, it keeps the upstream signature, and no `pm install` runs at
runtime. The only packaging change is the normal system preinstall path.

## Build integration

`overlay/apps/product.mk` is the product fragment. `overlay/product.mk` must
inherit it with exactly:

    $(call inherit-product, vendor/extra/apps/product.mk)

`scripts/in-container.sh` must fetch the artifacts after every
`apply_overlay` that precedes a build, because `apply_overlay` uses
`rsync --delete` and removes them from `vendor/extra`. Add exactly this line
after `apply_overlay /astraloid /tree` and before the first `m` invocation:

    bash /astraloid/overlay/apps/fetch-apps.sh /tree/vendor/extra/apps

Without that line, Soong fails on the missing `Obtainium.apk` instead of
silently shipping an unverified file. `tests/test.sh` runs
`tests/apps/test.sh` with the other contract tests.

## Verification

From the repository root:

    bash tests/apps/test.sh
    bash tests/test.sh

The apps test checks the pins, the Soong modules, the product fragment, the
absence of committed binaries, the absence of installer spoofing, the absence
of Cocoon in the overlay, the documentation, and the fetch logic with a stub
`curl` (nominal, idempotent, checksum mismatch, download failure). The fetch
logic test uses real `sha256sum`.

## Not verified in this change

- No full ROM build was run: a build was already running, and the task
  forbids sync/build. Soong parsing of `overlay/apps/Android.bp` and the
  installed paths are not proven by a build.
- The emulation pack import was not exercised on a device.
- The GPL source offer was not reviewed by a lawyer; it points at the exact
  upstream tag and installs the license text.
- The APK ABI is `arm64-v8a`, matching the Thor target; no other ABI is
  fetched.
