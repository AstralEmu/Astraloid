# Branding (L28)

## Boot animation

`overlay/branding/bootanimation.zip` is the owner's animation, shipped as is: 1080 x 1080,
30 fps, one looping part of 330 frames, stored (not compressed) as Android expects.

LineageOS builds `bootanimation.zip` with the `gen-bootanimation.zip` generator and installs it
with `prebuilt_media` in `vendor/lineage/bootanimation/Android.bp`. The same file offers a
`TARGET_BOOTANIMATION` variable, but it is read through `BoardConfigSoong.mk` and expects a path
inside the tree. The overlay instead declares its own `prebuilt_media` module,
`astraloid-bootanimation`, with `overrides: ["bootanimation.zip"]`, so the upstream module is not
installed and no board variable is needed. `overlay/product.mk` inherits
`overlay/branding/product.mk`, which adds the module to `PRODUCT_PACKAGES`. The install path stays
`/product/media/bootanimation.zip`; the dark-theme symlink of upstream points to that name.

Not verified yet: that the animation shows on the console (needs a build and a device), and
that the Soong `overrides` removes the upstream module in the final image (check the file list
of `out/target/product/odin2thor/product/media` after the first build).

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

Not done: the ROM's own names and logos in Settings (about phone, device-info) and the recovery
logo. They live in LineageOS resources and need a resource overlay on the matching packages, which
is a separate change once the first build shows what the image contains.
