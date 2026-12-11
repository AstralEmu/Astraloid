# Astraloid

Unofficial custom ROM for the AYN Thor dual-screen handheld, based on LineageOS.
Not affiliated with or endorsed by LineageOS or AYN. Work in progress.

## Why Astraloid

Plain LineageOS runs on the Thor but knows nothing of its second screen, its LEDs, its fan
or its gamepad layout, and it ships none of the AYN software. The stock AYN ROM has those,
but it is a closed image. Astraloid adds the console-specific features as open source overlays
on top of LineageOS 24 (Android 17), built from source and rebuilt on a schedule.

Everything below is derived from files of this repository and of its wiki (`docs/`).
Each item carries one of two labels:

- **Built in the ROM**: the source is in `overlay/`, wired into the product, and covered by host
  tests and lint. A ROM containing the overlay was built (`scripts/check-product.sh` passes on it,
  see `docs/Handoff-Current-State.md`).
- **Verified on the console**: observed on a real Thor. Any feature never run on the console is
  labelled **built, not yet verified on device**.

At the time of writing the on-device verification is thin: the panels, the sysfs paths of the
backlights and the cause of a WebView crash were measured on a console (`docs/Technique-Displays.md`,
`docs/Handoff-Current-State.md`); the features listed as not verified were not run there yet.

### What the ROM adds

| Feature | What it does | Where | Status |
| --- | --- | --- | --- |
| Thor Assistant, bottom screen | Platform-signed system app with a React UI on the second panel. Controls: stick LEDs (eight zones), backlight of both panels, fan, display mode, focus lock, theme, trigger mode, bottom-screen volume, refresh-rate sync, battery watchdog. Gauges: battery, CPU and RAM, thermal zones, GPU ring, refresh rate | `overlay/thor-assistant/`, `overlay/hardware/thor-hardware/`, `docs/hardware.md` | Built in the ROM; not yet verified on device (the console runs showed a WebView crash, whose cause was proven and fixed in the source, `docs/Handoff-Current-State.md`) |
| Gamepad mapping | A `thor-input` helper and `thor-inputd` daemon turn the physical pad into a virtual gamepad with optional keyboard, mouse and touch events; the virtual pad keeps the identity of the source pad so emulators keep their profiles | `overlay/input/`, `overlay/input/README.md` | Built in the ROM; host-tested (`tests/input/`); not yet verified on device |
| Equalizer | Thor EQ applies an 18-band preset system-wide with Android `DynamicsProcessing` | `overlay/thor-eq/`, `docs/media-notices.md` | Built in the ROM; not yet verified on device |
| OLED screensaver | Thor Screen Shield, a DreamService drawing on both panels, enabled by default (also on sleep) without overriding a later user choice | `overlay/thor-dream/`, `overlay/defaults/res/values/config.xml`, `docs/defaults.md` | Built in the ROM; not yet verified on device |
| Pixel shift for the OLED panels | A system_server service moves the picture of every real display by one pixel every 60 s inside a 4 px radius, and resets it at shutdown; no framework patch | `overlay/pixel-shift/`, `docs/pixel-shift.md` | Built in the ROM; walk tested on the host (`tests/pixel-shift/`); not yet verified on device |
| Performance governor | `astraloid-perfd`, a vendor daemon, samples CPU and GPU load every 300 ms and moves the CPU floors and the GPU power level; ported from the old thor-module with a run-time discovery of clusters and GPU nodes | `overlay/performance/`, `docs/performance.md` | Built in the ROM; host-tested (`tests/performance/`); not yet verified on device |
| System defaults | Swappiness set after the vendor post-boot script, screensaver defaults; no country or locale is forced | `overlay/defaults/`, `docs/defaults.md` | Built in the ROM; not yet verified on device |
| Dual-screen behaviour | Long press on the top and on the bottom launcher offers "Top screen" or "Bottom screen" to open an app (a tap still opens it on the touched screen); the default wallpaper is centred on the bottom screen; the primary screen is the top panel | `overlay/branding/launcher/screen-choice.patch`, `overlay/branding/framework/wallpaper-offset.patch`, `docs/Technique-Displays.md` | Built in the ROM (patches applied at build time); the two-panel layout was measured on the console; the long press menu and the wallpaper centring are not yet verified on device |
| Obtainium, emulation pack, Argosy | Obtainium is preinstalled as a product app together with the Obtainium Emulation Pack; the Argosy launcher entry is added to the list that is offered to Obtainium after first boot. Versions and digests are resolved at build time | `overlay/apps/`, `docs/apps.md` | Built in the ROM; the list import and the first run were not yet verified on device |
| First-boot wizard rebranded | The LineageOS wizard says Astraloid, uses the Astraloid logo and welcome animation and Astraloid colours; the wizard diagnostics step is removed | `overlay/branding/setupwizard/`, `docs/branding.md` | Built in the ROM; not yet verified on device |
| Boot animation, names, wallpaper | Owner boot animation, "Astraloid" in About and in Settings, default wallpaper, launcher icon | `overlay/branding/`, `docs/branding.md` | Built in the ROM; not yet verified on device |
| Recovery branding | Recovery and fastbootd with the Astraloid logo and colours; console LEDs blue in the recovery | `overlay/branding/recovery/`, `scripts/lib.sh` (`brand_recovery`) | Built in the ROM; the look on a console is not yet verified |
| Charging control | Charge limit and schedules in Settings > Battery. The LineageOS health HAL provides it and the device tree enables it; Astraloid adds no code and records the proof so that losing it is noticed | `docs/charging.md` | Provided by the base tree, checked against sources only; not yet verified on device |
| Rolling release builds | No hand-maintained version pin: the apps are resolved from their latest upstream release and their digest is verified; LineageOS follows its branch; the CI also builds on a weekly schedule | `overlay/apps/resolve-apps.sh`, `docs/Technique-Rolling-Release.md`, `.github/workflows/build.yml` | Built into the build scripts; the OTA channel and signing are not done |
| CI | Rules, lint, host tests, audit and end-to-end gate on hosted runners; the ROM build and the release run on a self-hosted runner; the repository never builds on a pull request | `.github/workflows/tk.yml`, `.github/workflows/build.yml` | In use |

### Comparison

The stock and LineageOS columns only state what this repository documents. A cell that says
"not documented" means the repository has no source for it, not that the feature is absent.

| | Stock AYN ROM | LineageOS (device tree for the Thor) | Astraloid |
| --- | --- | --- | --- |
| Source | Closed image | Open source | Open source, MPL-2.0 overlay (`LICENSE`) |
| Android version | An Android 13 firmware is required to install the ROMs (`docs/install.md`) | Android 17 (`lineage-24.0`) | Android 17 (`lineage-24.0`) |
| Second-screen launcher | Yes, stock behaviour (`docs/Handoff-Decisions.md`) | Yes, a secondary home on the bottom panel (`docs/Technique-Displays.md`) | Same, plus a "Top screen" / "Bottom screen" long press choice |
| Thor Assistant (LEDs, fan, brightness, gauges) | AYN's own software, not documented here | No | Yes, open source, built from the repository |
| Gamepad mapping and mouse mode | AYN's own software, not documented here | No | Yes, `overlay/input/` |
| Pixel shift for OLED | Not documented | No | Yes, every real panel |
| System equalizer | Not documented | No | Yes, Thor EQ |
| OLED screensaver | Not documented | No | Yes, Thor Screen Shield, on by default |
| Performance governor | Not documented | Vendor defaults only | `astraloid-perfd` |
| Charging control | Not documented | Yes (health HAL) | Yes, inherited |
| Emulation app list | Not documented | No | Obtainium and the emulation pack preinstalled, Argosy entry |
| Branding (wizard, boot animation, recovery) | AYN's | LineageOS | Astraloid |
| Updates | AYN's | LineageOS Updater channel | Not available yet: no OTA channel and no release signing (`docs/Technique-OTA.md`) |
| Release builds | AYN's | Official | Rolling, weekly CI build; test keys, development only |

### Presentation video

A presentation video will be linked here once one exists.

- Video link: to be added

## Build

Needs podman or docker, about 400 GB of disk and ideally 64 GB of RAM. The free
space is checked before anything runs: 400 GiB for a fresh tree, 50 GiB once it
holds build outputs; `ASTRALOID_MIN_DISK_GIB` overrides both. The container
builds the Thor Assistant UI with Node.js 22, so no Node install is needed on
the host.

    ./astraloid precheck  # check ASTRALOID_HOME and the free disk space
    ./astraloid sync      # fetch LineageOS and the device sources
    ./astraloid build     # build the ROM
    ./astraloid stop      # remove a build container left by a killed build
    ./astraloid           # both

The same command runs in CI. Settings are environment variables:
`ASTRALOID_HOME` (sources and outputs, absolute path, default `$XDG_CACHE_HOME/astraloid`),
`ASTRALOID_MIN_DISK_GIB` (default 400), `ASTRALOID_JOBS`, `ASTRALOID_CPUS` (default: half the CPUs),
`ASTRALOID_MEMORY_GIB` (optional container memory cap, the rest goes to swap; unset: no cap), `ASTRALOID_SYNC_JOBS` (default 4: android.googlesource.com answers `RESOURCE_EXHAUSTED` and HTTP 429 above its per-IP quota), `CCACHE_DIR` (compiler cache directory shared with the build container, default `$ASTRALOID_HOME/ccache`; the CI runner sets it), `ASTRALOID_CCACHE_GIB` (cache size, default 50 for our own directory, otherwise the cache's own limit), `ASTRALOID_SYNC_ATTEMPTS` (sync attempts, default 8, resumed each time), `ASTRALOID_SYNC_RETRY_DELAY` (seconds, default 60, multiplied by the attempt number), `ASTRALOID_VARIANT`, `CONTAINER_ENGINE`.

Builds are signed with the public AOSP test keys: for development only.

## Back up the console

Before flashing, back up the console with [bkerler/edl](https://github.com/bkerler/edl):
see `docs/install.md`, "Backup".

## Install

See `docs/install.md` for the AYN Thor: bootloader, flashing from recovery, first
boot, update, backup and known limits. Steps that were not checked on a device are
marked as unverified there.

After a build, `scripts/check-product.sh <product out dir>` checks the tree
`./astraloid build` produced against the overlay: every file a module installs,
at the path its `Android.bp` derives, the branded boot animation in place of the
upstream one, and `ro.astraloid.version` in `product/etc/build.prop`. The CI build
runs it before it packages the ROM, so an image that lost the overlay fails
instead of shipping.

## Dev loop

Build one overlay module incrementally in the existing tree, then push it to a
connected Thor console without rebuilding the ROM image:

    ./astraloid module ThorAssistant   # m ThorAssistant in the build container
    ./astraloid deploy ThorAssistant   # adb root, remount, push, restart

`module` takes a Soong module name declared in `overlay/**/Android.bp`. The
installed device path is derived from that file, so a new module works without
editing the scripts. `deploy` also runs standalone as
`scripts/deploy-module.sh <module>`.

The console must be connected with USB debugging enabled. `deploy` runs
`adb root`, `adb remount`, pushes every installed file of the module
(including its required permission files) to the derived path, and restarts
the app (starting its launcher activity, or killing its process when it has
none) or the init service. It fails with a clear message when adb reports no
device, when root is refused (production build), or when `adb remount` is
refused: run `adb disable-verity` once, reboot, then retry. A changed init
`.rc`, permission XML or app manifest still needs a reboot; replacing a binary
or APK body restarts live. `ADB` overrides the adb binary. See
`docs/dev-loop.md`.

## CI

`.github/workflows/tk.yml` runs the gate (rules, lint, test, audit, e2e) on
GitHub-hosted runners, free for this public repository.
`.github/workflows/build.yml` runs the host tests and the lint on GitHub-hosted
runners too, then the ROM build and the release on the self-hosted runner. Its
labels come from the `ASTRALOID_RUNNER_LABELS` repository variable (a JSON
array; default `["self-hosted","linux","x64"]`, the labels of a runner
registered with its defaults). The repository never triggers on `pull_request`:
the ROM build executes on that runner and this repository is public, so a fork
must not reach it. Workflow permissions are read-only except for the disabled
release job. `docs/` is a symlink to the wiki checkout kept next to the
repository, so CI clones it there; for a local clone, clone
`https://github.com/AstralEmu/Astraloid.wiki.git` next to it.

The `ASTRALOID_HOME` repository variable names an absolute persistent directory on the runner with room for the tree (400 GiB free on the first run). Without it the workflow uses an `astraloid` directory next to the runner's checkout directory (visible to the container engine, which the home of the runner user was not), so set the variable if that disk is too small; the precheck fails with the free space it found. Each build
uploads the ROM zip, `build-info.txt`, `SHA256SUMS` and `manifest-synced.xml`
(the `repo manifest -r` of the synced revisions). The build fails loudly when
LineageOS stops including `vendor/extra`, when a project of
`manifests/astraloid.xml` is missing from the tree, or when the overlay property
`ro.astraloid.version` is absent from the product configuration.

Release publishing is prepared but disabled. After signing and the OTA channel
(L5), set the `ASTRALOID_RELEASE_PUBLISH` repository variable to `true` and run
the workflow manually with a `release_tag`.

`tests/test.sh` keeps its temporary files in `$HOME/.cache/astraloid/tmp`
unless `TMPDIR` says otherwise.

## Layout

- `overlay/`: copied to `vendor/extra`, which LineageOS includes by itself.
  `overlay/thor-assistant/` is the platform-signed Thor Assistant system app,
  built from source; its UI bundles are generated during the build.
- `manifests/`: device sources added to the LineageOS manifest.
- `container/`, `scripts/`: build environment and steps.
- `docs/`: design notes and proofs per feature; `docs/compile-audit.md` is the
  overlay compile audit.
- `docs/thor-assistant-third-party-notices.md`: licences and AYN interop facts
  for the bundled assistant UI.

## License

MPL-2.0 for the files of this repository. LineageOS, the kernel and the vendor
blobs keep their own licenses.
