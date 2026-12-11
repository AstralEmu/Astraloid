# Astraloid

Unofficial custom ROM for the AYN Thor dual-screen handheld, based on LineageOS.
Not affiliated with or endorsed by LineageOS or AYN. Work in progress.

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

Release publishing is prepared but disabled. Once the
`ASTRALOID_RELEASE_PUBLISH` repository variable is `true`, every scheduled build
publishes a GitHub release and the update feed on GitHub Pages (source: GitHub
Actions); a manual run publishes when it names a `release_tag`.

## Signing

`./astraloid` signs with the keys of `ASTRALOID_KEYS_DIR` (default
`$HOME/.android-certs`, a `vendor/lineage-priv/keys` directory with its
`keys.mk`, created as the [LineageOS signing guide](https://wiki.lineageos.org/signing_builds)
describes). It is mounted read-only into the build, never copied. A development
build signed with the public AOSP test keys is explicit:

    ASTRALOID_SIGNING=test ./astraloid

Back the directory up: a console only accepts updates signed with the keys of the
ROM it runs. On the CI runner, set the `ASTRALOID_KEYS_DIR` repository variable
to a path the container engine sees. Anyone who can push a branch and start a
build on that runner can read the keys.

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
