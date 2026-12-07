# Astraloid

Unofficial custom ROM for the AYN Thor dual-screen handheld, based on LineageOS.
Not affiliated with or endorsed by LineageOS or AYN. Work in progress.

## Build

Needs podman or docker, about 400 GB of disk and ideally 64 GB of RAM.

    ./astraloid sync    # fetch LineageOS and the device sources
    ./astraloid build   # build the ROM
    ./astraloid         # both

The same command runs in CI. Settings are environment variables:
`ASTRALOID_HOME` (sources and outputs, default `$XDG_CACHE_HOME/astraloid`),
`ASTRALOID_JOBS`, `ASTRALOID_CPUS` (default: half the CPUs), `ASTRALOID_SYNC_JOBS`, `ASTRALOID_VARIANT`, `CONTAINER_ENGINE`.

Builds are signed with the public AOSP test keys: for development only.

## Layout

- `overlay/`: copied to `vendor/extra`, which LineageOS includes by itself.
- `manifests/`: device sources added to the LineageOS manifest.
- `container/`, `scripts/`: build environment and steps.

## License

MPL-2.0 for the files of this repository. LineageOS, the kernel and the vendor
blobs keep their own licenses.
