# Astraloid

Unofficial custom ROM for the AYN Thor dual-screen handheld, based on LineageOS.
Not affiliated with or endorsed by LineageOS or AYN. Work in progress.

## What Astraloid is for

The AYN Thor ships with a stock AYN ROM. LineageOS runs on it, but a plain
LineageOS has none of the Thor-specific software: no control app for the second
screen, no OLED protection, no first-boot setup for a gaming handheld. Until now
that was added with a Magisk module (the `thor-module` project), which needs
root and breaks when the base ROM changes. Astraloid builds the same behaviour
into the ROM image itself, from source, on top of the official LineageOS
`odin2thor` device: no root, no module to install, rebuilt from upstream on a
schedule.

Source of the "plain LineageOS" findings below: `thor-module/docs/LINEAGE-BASELINE.md`
(a fresh LineageOS `odin2thor` build measured on a console, 2026-12-07). Source of
every Astraloid claim: the file paths given next to it and the pages of `docs/`.

## Status labels

Every feature carries one of two labels. They are not decoration.

- **Built in the ROM source**: the files named next to it are in this repository,
  are wired into the product and are covered by the host tests
  (`bash tests/test.sh`). It was not necessarily built into an image or run.
- **Verified on the console**: the feature ran on an AYN Thor with code from this
  tree and the result is recorded in `docs/`. The evidence is named where it is
  used: a ROM image built from this tree (ROM `c02e22c`, 2026-12-12) or the module
  built from this tree and pushed with `./astraloid deploy` onto that ROM. A
  mechanism proven only with a test overlay pushed by hand stays "built". At the
  time of writing, the wallpaper offset, the first-boot palette seed with the
  wizard colours, the assistant running without its previous crash, its
  notification behaviour and the brightness of both panels are in this state;
  everything else is written **built, not yet verified on device**. Every page of
  `docs/` that describes a feature ends with a list of what was not run on a
  device, and the entries below follow it.

## Comparison

"Not documented" means this repository has no measurement or source for that cell.
It does not mean the stock ROM lacks the feature.

| | Stock AYN ROM | Plain LineageOS (odin2thor) | Astraloid | Status |
| --- | --- | --- | --- | --- |
| Bottom screen control app (Thor Assistant) | AYN userspace reacts to the `dual_screen_*`, fan and LED settings (`LINEAGE-BASELINE.md`) | No AYN app besides `org.lineageos.settings.ayn` (AynParts) (`LINEAGE-BASELINE.md`) | `overlay/thor-assistant`, system app, no su, no root | the app ran on the console without its previous crash (module pushed); its other controls built, not yet verified on device |
| Stick LEDs, backlights, fan from the app | Not documented | Nodes exist (`/sys/class/leds`, `pwm1`, backlights) but nothing drives them | `overlay/hardware/thor-hardware`, supplementary group, SELinux policy in `overlay/sepolicy` | backlight brightness verified on the console (module pushed); LEDs and fan built, not yet verified on device |
| Gamepad remap and touch mapping per game | Stock touch injection through `/dev/rstouch` (what the module assumed) | `/dev/rstouch` absent; the module's mapping broke (`LINEAGE-BASELINE.md`) | `overlay/input` (`thor-inputd`, `thor-input`) on `uinput`, mirrors the real gamepad | built, not yet verified on device |
| Performance governor | Not documented | Default governors; idle CPU floors and GPU 680 MHz awake measured in `LINEAGE-BASELINE.md` | `overlay/performance` (`astraloid-perfd`), port of the module governor | built, not yet verified on device |
| OLED pixel shift | Not documented | None (`config_enableBurnInProtection` is false, `docs/pixel-shift.md`) | lineage-linux pixel-shift module, service in system_server (`build.yml` baseline modules, `tests/pixel-shift`) | built, not yet verified on device |
| Top screen is the primary display | Top, "stock AYN behaviour" (`docs/Handoff-Decisions.md`) | Top is the default display, the bottom one hosts its own launcher (`docs/Technique-Displays.md`) | Not changed: the cause of "the bottom feels primary" is not proven (`docs/Technique-Displays.md`) | open |
| Launch menu for top or bottom screen | Not documented | None | Long press entries "Top screen" / "Bottom screen" (`overlay/branding/launcher/screen-choice.patch`) | built, not yet verified on device |
| Wallpaper centred on the bottom screen | Not documented | Offset defaults to the left edge on display 1 (`docs/branding.md`) | `overlay/branding/framework/wallpaper-offset.patch` | verified on the console, ROM `c02e22c` |
| Preinstalled Obtainium and emulation pack | Not documented | None | Obtainium: the lineage-linux apps module (declared to the linux-android action in `build.yml`); emulation pack and list: `overlay/apps-ast` (latest release resolved at build time, checksum verified, `docs/apps.md`) | built, not yet verified on device |
| Argosy launcher preinstalled | Not documented | None | Entry in the Obtainium list, resolved to the latest stable release at build time (`overlay/apps-ast/apps.sources`, `docs/apps.md`); the APK is fetched and verified by Obtainium on the device | built, not yet verified on device |
| First-boot wizard | Not documented | LineageOS wizard, upstream colours, diagnostics page | `overlay/branding/setupwizard` and `overlay/branding/diagnostics`: Astraloid name, logo and colours, no diagnostics page, opens Obtainium at the end (`overlay/apps-ast/setupwizard.patch`) | palette seed and wizard colours verified on the console (module pushed); the rest built, not yet verified on device |
| Boot animation | Not documented | LineageOS animation | `overlay/branding/bootanimation.zip` | built, not yet verified on device |
| Recovery | Not documented | LineageOS recovery | Branded recovery and LED colour (`overlay/branding/recovery`) | built, not yet verified on device |
| Root needed for the Thor features | Magisk module (`thor-module`) | Magisk module, many parts broken | No | by construction, see `docs/hardware.md` |
| Charging limit | Not documented | Native: `vendor.lineage.health.IChargingControl` on `charging_enabled` (`docs/charging.md`) | None added: the module's ACC 70-75 configuration was dropped by the owner and `overlay/module-parity` sets no charging default; LineageOS keeps its own defaults (tk-bec8e5) | documented; the LineageOS control was observed on the console (`dumpsys lineagehealth`) |
| Install prerequisite | Not documented | Not documented | The Thor needs the firmware of an Android 13 stock version before flashing (`docs/install.md`, "Before you start") | documented |
| Updates from the console | Not documented | LineageOS Updater channel with the Astraloid feed on GitHub Pages | OTA feed on GitHub Pages built from the zip metadata (`scripts/ota-feed.sh`), and a GitHub release per built change (`scripts/release-stage.sh`, `scripts/release-publish.sh`, `docs/release.md`), signed with the keys of the runner | built, not yet verified on device |
| Up to date with upstream | Vendor updates | Official nightlies | Monthly scheduled build on `lineage-24.0` (`.github/workflows/build.yml`) | CI, see below |

## What Astraloid adds

### Thor Assistant on the bottom screen

`overlay/thor-assistant` is a platform-signed system app (`overlay/thor-assistant/Android.bp`)
with a React UI built during the ROM build (`overlay/thor-assistant/ui`). It runs at a normal
app UID and receives hardware access through the `system_ext_astraloid_hw` group
(`overlay/thor-assistant/permissions/astraloid-hardware-gid.xml`, `docs/hardware.md`); no su binary is used.
Status: the app ran on the console without its previous crash, its brightness control on both panels worked,
and with the notification permission revoked the service kept running with no notification
(module built from this tree and pushed, `docs/Handoff-Rapport.md`, 2026-12-11); every other control is
built, not yet verified on device.

- Controls: display mode dual, top or bottom; focus lock auto, top or bottom; dark, light or system
  theme; 60 or 120 Hz refresh rate; controller style Nintendo, Xbox or mouse; trigger mode normal or arrow
  (`overlay/thor-assistant/ui/src/App.tsx`, `ThorJsBridge.java`).
- Gauges: CPU, GPU, RAM and power rings, plus FPS, CPU temperature, fan and battery readouts
  (`App.tsx`, `ThorJsBridge.java`).
- Button mode (optional, off by default): the pad's HOME button drives the top screen and its BACK button
  the bottom one, short press for back, long press for home (`ButtonMode.java`, `ThorKeyService.java`).
  Status: built, not yet verified on device.
- Stick LEDs: on or off and a colour, written to the eight LED zones (`docs/hardware.md`, "Stick LEDs").
- Brightness and volume for both screens, the top one, or the bottom one (`docs/hardware.md`, "Backlights";
  `ThorBottomVolume.java`).
- Fan: the duty cycle is shown, and the fan node is made writable by the helper. The thermal governor can
  override a manual value (`docs/hardware.md`, "Fan"). The fan slider was removed to match the module UI.
- Triggers, remap and touch mapping per game: a top-screen overlay edits layouts per package, the mapping engine
  and `overlay/input` apply them (`ThorTopOverlay.java`, `ThorMappingEngine.java`, `overlay/input/README.md`).
- 18-band system equalizer: `overlay/thor-eq`, Android `DynamicsProcessing`, preset values from JamesDSP, no code taken (`docs/media-notices.md`).
- Screensaver: `overlay/thor-dream` ("Thor Screen Shield"), enabled by default through a resource overlay
  (`overlay/defaults-rro`, `docs/defaults.md`; the first-boot settings keys and the swappiness service
  are the lineage-linux defaults module).

The assistant crashed on the console with the previous system-UID design
(`docs/Handoff-Current-State.md`, tk-d67422). The normal-UID design in this tree is
the fix, and the console ran that build after a reboot with no crash
(`docs/Handoff-Rapport.md`, 2026-12-11). The app asks for no notification
permission, as the module did (`overlay/thor-assistant/AndroidManifest.xml`); with
the permission revoked on the console the service kept running and no notification
was recorded (`docs/Handoff-Rapport.md`, same day). The LED, fan, trigger and FPS
paths still need a ROM built with the hardware group and its policy
(`docs/Handoff-Rapport.md`, 2026-12-11).

### Performance governor

`astraloid-perfd` (`overlay/performance/governor.c`) reproduces the module's dynamic governor: demand is the
maximum of CPU and GPU load, with an instant rise, a 12 percent decay and a transition hold, and it switches
`schedutil` and `walt`. Clusters, CPU count and GPU nodes are read at run time. It was compared once to the shell
original over random load traces, with identical results (`docs/performance.md`).
Status: built, not yet verified on device. The page lists what is open: `msm_performance` may not be loaded,
and other services may overwrite the floors.

### Pixel shift for the OLED panels

Pixel shift moved to a lineage-linux extension module (tk-fdb604): the ROM installs it through the shared
linux-android action with the other baseline modules (`.github/workflows/build.yml`, `linux_modules`;
`tests/pixel-shift` refuses any hard-coded copy in the overlay). It stays a service inside system_server: a
few pixels of motion on every real panel over time, with no framework patch, no binder interface, no
notification and no permission (`docs/pixel-shift.md`). Status: built, not yet verified on device.

### Two screens

- Long press on a launcher offers "Top screen" and "Bottom screen" for the app; a tap still launches on the touched
  screen (`overlay/branding/launcher/screen-choice.patch`, `docs/Technique-Displays.md`). Built, not yet verified
  on device.
- Recents open on the top screen only and list the tasks of both screens; each card offers "Move to top screen" or
  "Move to bottom screen", which reparents the running task to the other screen instead of restarting it, and the
  AYN hold opens that same list from either screen
  (`overlay/branding/launcher/recents-both-panels.patch`, `docs/Technique-Displays.md`). Built, not yet verified
  on device.
- The default wallpaper is centred on the bottom screen (`overlay/branding/framework/wallpaper-offset.patch`,
  `docs/branding.md`). Verified on the console in ROM `c02e22c`: `dumpsys window wallpaper`
  reports `mWallpaperX=0.5` on display 1 and the logo sits at the panel centre.
- The bottom screen dims before sleep like the top one instead of barely changing
  (`overlay/branding/framework/dim-panel-ratio.patch`, `docs/Technique-Displays.md`). Built, not
  yet verified on device.
- The bottom panel is a touch surface only: no system gesture, navigation button or taskbar, the whole
  panel is usable. Back and home use the physical keys. The top screen and external displays are unchanged
  (`overlay/branding/launcher/no-gesture-secondary-display.patch`,
  `overlay/branding/framework/edge-back-internal-display.patch`, `docs/Technique-Displays.md`).
  Built, not yet verified on device.
- Open: making the top screen the primary one in practice. The framework already treats it as the default display;
  what makes the bottom feel primary is not proven, so nothing was changed (`docs/Technique-Displays.md`).

### Preinstalled apps

Obtainium and Shizuku themselves are the lineage-linux apps module (tk-fdb604): `build.yml` declares both to the
shared linux-android action (`linux_modules`), which resolves their latest releases, verifies the digests, keeps
the upstream signatures and grants the declared permissions (`tests/linux-modules/test.sh`). The overlay keeps
what the module does not do: it installs Obtainium's emulation pack (83 entries, metadata only) and fills the
Obtainium list once at first boot without a prompt (`overlay/apps-ast/applist`); the wizard ends by opening
Obtainium. Pack versions are never written by hand: `resolve-apps.sh` takes the latest release, and a download
whose checksum does not match fails the build (`docs/apps.md`, `docs/Technique-Rolling-Release.md`).
Cocoon is deliberately not bundled, its repository has no license. The Argosy launcher (`rommapp/argosy-launcher`) is added to the Obtainium list
from `overlay/apps-ast/apps.sources`, as are Aurora Store and Aurora Droid from their gitlab.com releases, and
optional microG (Services and Companion, never preinstalled) from github.com/microg (nothing of them shipped),
and the permission grants of the two apps are declared in `build.yml` (`docs/apps.md`). Status: built, not yet
verified on device.

Shizuku (the thedjchi fork, Apache-2.0) is preinstalled and active with no setup: the apps module installs it
privileged and grants Obtainium's Shizuku permission by default (revocable), an init service starts its server
as the shell user at boot, the server libraries are extracted from the module's verified APK at build time, the
manager has no launcher icon, and its tile sits in Settings (`overlay/apps-ast`, `overlay/branding/launcher`,
`docs/apps.md`). This is what lets Obtainium install and update apps silently like a store. Status: built, not yet
verified on device.

### Branding

- First-boot wizard: name, logo, Lottie welcome and colours of the Astraloid palette, with a build-time check
  that no stock accent colour is left; the diagnostics page is removed (`overlay/branding/setupwizard`,
  `overlay/branding/diagnostics`, `docs/branding.md`).
- About phone and Settings entry name, plus the version logo (`AstraloidSdkOverlay`, `AstraloidPartsOverlay`).
- Default wallpaper (`overlay/branding/wallpaper`), boot animation (`overlay/branding/bootanimation.zip`, 1920 x 1080,
  225 frames) and branded recovery with a blue LED (`overlay/branding/recovery`).
- Names are overridden in every Android locale since 2026-12-18 (tk-fe6926): every string Astraloid adds
  or rebrands ships in the 150 locales of the framework plus the 13 LineageOS-only ones, and the
  translations are machine written, not native reviewed (`docs/branding.md`). Status: the wizard colours,
  the first-boot palette seed and the wallpaper were seen on the console (`docs/branding.md`); the boot
  animation, the recovery and the translations are built, not yet verified on device.
  `scripts/check-product.sh` checks the built tree.

### Defaults and module parity

Restored from the module as first-boot defaults that a user change is never overwritten by: screen timeout, night mode,
lock screen off, Wi-Fi scan throttling off, and a debloat list (`overlay/module-parity`, `docs/defaults.md`).
Auto-rotate is off by default and the console boots landscape-locked: the SettingsProvider overlay pins auto-rotate
off and user rotation 0 for a freshly created settings database (`overlay/settings-rro`), and a console that already
carries a database takes both once at boot (`overlay/module-parity`, `docs/defaults.md`). The
lock screen is off by default, as in the module: this is a security trade-off. The first-boot Material You palette is
seeded from the Astraloid wallpaper, not the LineageOS teal, so the wizard and system UI open in the Astraloid colours
(`overlay/defaults`, `docs/branding.md`, tk-2fa174); the seed was verified on the console with the module pushed.
Swappiness is set after the vendor script (`overlay/defaults`).
Status: the palette seed verified on the console (`docs/branding.md`); the other defaults and the swappiness action
are built, not yet verified on device.

### Charging control

LineageOS already provides it on the Thor through its health HAL; Astraloid adds no daemon and sets no default
limit. The sources are recorded so that a device-tree change that drops it is noticed (`docs/charging.md`).
Settings > Battery uses it. Status: LineageOS's control was observed on the console (`dumpsys lineagehealth`,
`docs/charging.md`); Astraloid adds no default and no daemon.

### Rolling release and CI

Upstream versions are resolved at build time, never pinned by hand (`docs/Technique-Rolling-Release.md`); the LineageOS
projects follow `lineage-24.0`. CI runs the host tests and lint on GitHub-hosted runners and a monthly ROM build on the
self-hosted runner. Release publishing is on by default (`docs/release.md`); `ASTRALOID_RELEASE_PUBLISH=false`
disables it. A push to `main` (markdown-only pushes excepted), the monthly schedule and a release-signed dispatch
build and publish. A build of a new commit creates release `v<major>.<minor>` (major: `version-major`) with the ROM
zip and the `boot`, `dtbo`, `vbmeta`, `vendor_boot` and `recovery` images; a rebuild of the same commit adds its
dated ROM zip to it, and the first and four newest zips are kept. The Updater feed is published on GitHub Pages
(`scripts/release-stage.sh`, `scripts/release-publish.sh`, `scripts/ota-feed.sh`, `docs/Technique-OTA.md`). The
Pages feed needs Settings > Pages > Source = GitHub Actions once.

The build tooling is the owner-decided exact pin (tk-b62c0a): the base image and the lint images by
manifest digest, the `repo` launcher by checksum, the GitHub actions by commit SHA (`tests/pins/test.sh`
refuses a floating tag). Refreshing one is a deliberate edit of its value; everything else keeps resolving
at build time (`docs/Technique-Rolling-Release.md`).

## Not done

- Most of the above was not run on a console. What was: the wallpaper offset (ROM
  `c02e22c`), and, with the module built from this tree and pushed, the first-boot
  palette and wizard colours, the assistant without its previous crash, its
  notification behaviour and the brightness of both panels (`docs/branding.md`,
  `docs/Handoff-Rapport.md`). The LED, fan, trigger, pixel-shift, governor,
  Obtainium and OTA paths were not run on a device.
- No release has been published yet: the release job is on by default and the first publication is the next
  release-signed build; the Pages feed waits for Settings > Pages > Source = GitHub Actions. The top screen as
  practical primary screen is open.
- Items the module did that were deliberately not ported are listed in `docs/defaults.md`, "Not ported".

## Presentation video

Placeholder: a link to a presentation video will go here once one exists. There are no screenshots on purpose,
none was taken from a console.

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

A build signs with your private keys and stops without them ([Signing](#signing)).
`./astraloid` runs two containers: the UI (`npm ci`, vite) is built in a prepare
container that mounts neither the signing keys nor the writable compiler cache,
then `m` runs in a compile container that mounts both. A compromised dependency
never shares a container with the release keys. The prepare container still writes
the shared source tree (the sync and the overlay need it), so a compromised
dependency can plant files the later `m` step reads; the split removes the direct
key read, not that shared-tree path.

A dispatch of the build workflow takes `linux_modules`: the space-separated names
of the [lineage-linux](https://github.com/AstralEmu/lineage-linux) extension
modules to add to the ROM (`linux` adds the PcWayland compositor and the
PcTerminal container daemon). An empty value builds the ROM of today. With a
value, the build calls the shared action of lineage-linux before the sync (it
prepares the local manifest of each module and writes the module list for the
later steps), `scripts/module-engine.sh` wraps the container engine so the
integration of the modules runs in the keyless prepare container, right after the
prepare phase, and the build runs two additional verify steps before the outputs
are collected.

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
must not reach it. Workflow permissions are read-only except for the
release and Pages jobs. `docs/` is a symlink to the wiki checkout kept next to the
The release keys of the runner sign only `main` and `flow` (a step of the `rom`
job reads the built ref, refuses any other one and takes the key directory off
a test build). The reviewers of the `rom-release` environment are a repository
setting the owner keeps; no workflow file can declare them.
repository, so CI clones it there; for a local clone, clone
`https://github.com/AstralEmu/Astraloid.wiki.git` next to it.

The `ASTRALOID_HOME` repository variable names an absolute persistent directory on the runner with room for the tree (400 GiB free on the first run). Without it the workflow uses an `astraloid` directory next to the runner's checkout directory (visible to the container engine, which the home of the runner user was not), so set the variable if that disk is too small; the precheck fails with the free space it found. Each build
uploads the ROM zip, `build-info.txt`, `SHA256SUMS` and `manifest-synced.xml`
(the `repo manifest -r` of the synced revisions). The build fails loudly when
LineageOS stops including `vendor/extra`, when a project of
`manifests/astraloid.xml` is missing from the tree, or when the overlay property
`ro.astraloid.version` is absent from the product configuration.

Release publishing is on by default; the `ASTRALOID_RELEASE_PUBLISH` repository
variable set to `false` disables it (`docs/release.md` gives what each build publishes).
A test-signed build is never published. The Pages feed
needs Settings > Pages > Source = GitHub Actions once.
The release and Pages jobs run only on `refs/heads/main` (skipped, not failed, on `flow`, on any other ref and on
a dispatch from them), so a PR merged into `main` builds with the release keys and publishes, and the monthly
rebuild publishes only when it runs from `main`. GitHub runs a schedule from the default branch of the repository.

## Signing

`./astraloid` signs with the keys of `ASTRALOID_KEYS_DIR` (default
`$HOME/.android-certs`, a `vendor/lineage-priv/keys` directory with its
`keys.mk`, created as the [LineageOS signing guide](https://wiki.lineageos.org/signing_builds)
describes). It is mounted read-only into the compile container, never copied;
the prepare container that builds the UI has neither the keys nor a writable
compiler cache. A development build signed with the public AOSP test keys is explicit:

    ASTRALOID_SIGNING=test ./astraloid

Back the directory up: a console only accepts updates signed with the keys of the
ROM it runs. On the CI runner, set the `ASTRALOID_KEYS_DIR` repository variable
to a path the container engine sees. CI builds sign with those keys only on `main` and `flow`: a dispatch of any
other branch runs with the AOSP test keys, or is refused when release signing
was asked for, and the key directory is cleared for it. The branch protection
of the two refs and the reviewers of the `rom-release` environment stay in the
repository settings, where no workflow file of this repository can reach.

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
