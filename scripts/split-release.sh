#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Prepare release assets: GitHub refuses release assets of 2 GiB or more, so every file above
# the part size is cut into numbered parts. Usage: split-release.sh <source dir> <output dir>
#   SHA256SUMS        checksums of every published asset (parts and small files)
#   SHA256SUMS.whole  checksums of the files that were split, used by reassemble.sh
# ASTRALOID_RELEASE_PART_BYTES sets the part size (default 2000000000, must stay below 2 GiB).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

github_asset_limit=2147483648
part_bytes=${ASTRALOID_RELEASE_PART_BYTES:-2000000000}

main() {
    (( $# == 2 )) || die "usage: split-release.sh <source dir> <output dir>"
    local src=$1 out=$2 f name
    case $part_bytes in
        ''|*[!0-9]*|0) die "ASTRALOID_RELEASE_PART_BYTES must be a positive integer, got: $part_bytes" ;;
    esac
    (( part_bytes < github_asset_limit )) \
        || die "part size $part_bytes must be below the GitHub asset limit of $github_asset_limit bytes"
    [ -d "$src" ] || die "no such directory: $src"
    if [ -e "$out" ] && [ -n "$(ls -A "$out")" ]; then die "output directory is not empty: $out"; fi
    if [ -f "$src/SHA256SUMS" ]; then
        (cd "$src" && sha256sum --check --strict --quiet SHA256SUMS) \
            || die "the source checksums do not match, refusing to publish"
    fi
    mkdir -p "$out"
    : > "$out/SHA256SUMS.whole"
    for f in "$src"/*; do
        [ -f "$f" ] || continue
        name=${f##*/}
        [ "$name" = SHA256SUMS ] && continue
        if (( $(stat -c %s "$f") > part_bytes )); then
            (cd "$src" && sha256sum -- "$name") >> "$out/SHA256SUMS.whole"
            split --bytes="$part_bytes" --numeric-suffixes --suffix-length=3 -- "$f" "$out/$name.part"
        else
            cp -- "$f" "$out/$name"
        fi
    done
    (cd "$out" && find . -maxdepth 1 -type f ! -name 'SHA256SUMS*' -printf '%f\n' | LC_ALL=C sort \
        | xargs -r -d '\n' sha256sum -- > SHA256SUMS)
    # The whole-file list is itself a published asset.
    (cd "$out" && sha256sum -- SHA256SUMS.whole >> SHA256SUMS)
    (cd "$out" && sha256sum --check --strict --quiet SHA256SUMS)
}

main "$@"
