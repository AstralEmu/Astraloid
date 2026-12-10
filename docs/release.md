# Release delivery

GitHub refuses release assets of 2 GiB (2147483648 bytes) or more, and a ROM zip is larger. The
`release` job of `.github/workflows/build.yml` therefore publishes the build in parts.

## What is published

The `rom` job copies the five flashable images next to the zip, so a release holds the whole
installation: the ROM zip, the boot stack, and the branded recovery.

`scripts/split-release.sh <source dir> <output dir>` takes the `rom` artifact and writes:

- every file above the part size as `<name>.part000`, `<name>.part001`, ... (default part size
  2000000000 bytes, set `ASTRALOID_RELEASE_PART_BYTES` to change it; values of 2 GiB or more are refused);
- smaller files (`build-info.txt`, `manifest-synced.xml`, `boot.img`, `dtbo.img`, `vbmeta.img`,
  `vendor_boot.img`, `recovery.img`) unchanged;
- `SHA256SUMS`: checksums of every published asset;
- `SHA256SUMS.whole`: checksums of the files that were split (also listed in `SHA256SUMS`).

The source `SHA256SUMS` is verified first and the output is verified after writing.

## Installing from a release

Download every asset of the release into one directory, then, from a clone of the repository at the
release tag:

```
scripts/reassemble.sh <download dir> [output dir]
```

The script checks `SHA256SUMS.whole` against `SHA256SUMS`, each part against `SHA256SUMS`, concatenates
the parts and compares the result to `SHA256SUMS.whole`. A corrupted or missing part fails and no
output file is left. Without the script: `sha256sum --check --ignore-missing SHA256SUMS`, then
`cat <name>.part* > <name>`, then compare with `SHA256SUMS.whole`.

## Enabling the job

The job is disabled. It runs only for a manual dispatch with a `release_tag` while the
`ASTRALOID_RELEASE_PUBLISH` repository variable is `true`; scheduled and push builds never publish.

## Open decisions (L5, not decided here)

- Signing keys: the ROM is not signed with release keys, and the release carries no signature besides
  the checksums (which prove integrity, not origin).
- OTA host: where OTA updates are served from is undecided; GitHub releases are only a download channel.

## Verified and not verified

Verified by `tests/release/test.sh`: split, reassemble and `cmp`, a corrupted part, a missing part, a
forged whole-file list, a bad source checksum, the part size bound. Not verified: a real run of the
`release` job (disabled, and no CI ROM run is allowed from this change), and an upload of a real
multi-GiB asset.
