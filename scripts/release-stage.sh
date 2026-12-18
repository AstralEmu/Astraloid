#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Stage the published files of one build, and nothing else: the ROM zip, whole (GitHub accepts
# release assets below 2 GiB), as astraloid-<version>-<date>-<type>-<device>.zip, and the images
# flashed before it (LineageOS install page of the Thor: boot, dtbo, vbmeta, vendor_boot, and the
# recovery). build-info.txt, the synced manifest and SHA256SUMS stay in the CI artifact.
# Usage: release-stage.sh <build dir> <stage dir> <Astraloid version> [<date stamp>]
#   <build dir>   the rom artifact: one astraloid-<version>-<date>-<type>-<device>.zip, SHA256SUMS
#   <stage dir>   must not exist or be empty
#   <date stamp>  replaces the date of the build (release-publish.sh plan gives it)
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

github_asset_limit=2147483648
zip_name_re='^astraloid-[^-]+-([0-9]{8})-([A-Za-z]+-[A-Za-z0-9_-]+\.zip)$'
flash_images=(boot.img dtbo.img vbmeta.img vendor_boot.img recovery.img)

main() {
    (( $# == 3 || $# == 4 )) \
        || die "usage: release-stage.sh <build dir> <stage dir> <Astraloid version> [<date stamp>]"
    local src=$1 out=$2 version=$3 stamp=${4:-} zip name size f
    [[ $version =~ ^[0-9]+\.[0-9]+$ ]] || die "the Astraloid version must be <major>.<minor>, got: $version"
    [ -d "$src" ] || die "no such directory: $src"
    [ -f "$src/SHA256SUMS" ] || die "no SHA256SUMS in $src"
    (cd "$src" && sha256sum --check --strict --quiet SHA256SUMS) \
        || die "source checksums do not match"
    if [ -e "$out" ] && [ -n "$(ls -A "$out")" ]; then die "stage directory is not empty: $out"; fi

    zip=$(find "$src" -maxdepth 1 -type f -name 'astraloid-*.zip' | sort)
    [ -n "$zip" ] || die "no ROM zip in $src"
    [ "$(printf '%s\n' "$zip" | wc -l)" = 1 ] || die "several ROM zips in $src: one build is staged at a time"
    name=${zip##*/}
    [[ $name =~ $zip_name_re ]] \
        || die "unexpected ROM file name (astraloid-<version>-<date>-<type>-<device>.zip expected): $name"
    local rest=${BASH_REMATCH[2]}
    stamp=${stamp:-${BASH_REMATCH[1]}}
    [[ $stamp =~ ^[0-9]{8}(\.[0-9]+)?$ ]] || die "invalid date stamp: $stamp"
    local published=astraloid-$version-$stamp-$rest
    size=$(stat -c %s "$zip")
    (( size < github_asset_limit )) \
        || die "the ROM zip is $size bytes: GitHub refuses release assets of $github_asset_limit bytes or more, and the zip is never split"
    for f in "${flash_images[@]}"; do
        [ -f "$src/$f" ] || die "the build has no $f: a release holds every image flashed before the ROM"
    done

    mkdir -p "$out"
    ln -- "$zip" "$out/$published" 2>/dev/null || cp -- "$zip" "$out/$published"
    for f in "${flash_images[@]}"; do
        ln -- "$src/$f" "$out/$f" 2>/dev/null || cp -- "$src/$f" "$out/$f"
    done
    printf 'staged %s in %s\n' "$published" "$out"
}

main "$@"
