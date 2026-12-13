#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Stage one dated build for upload to an existing release. The ROM zip is published whole (GitHub
# accepts release assets below 2 GiB) as astraloid-<version>-<date>-<type>-<device>.zip.
# Every other file is renamed <date>-<name>, so the assets of several builds live side by side in
# one release, and a <date>-SHA256SUMS lists the staged files under their published names.
# Usage: release-stage.sh <build dir> <stage dir>
#   <build dir>  the rom artifact: one lineage-<version>-<date>-<type>-<device>.zip, SHA256SUMS
#   <stage dir>  must not exist or be empty
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

github_asset_limit=2147483648
zip_name_re='^lineage-[^-]+-([0-9]{8})-[A-Za-z]+-[A-Za-z0-9_-]+\.zip$'

main() {
    (( $# == 2 )) || die "usage: release-stage.sh <build dir> <stage dir>"
    local src=$1 out=$2 zip name date size f base
    [ -d "$src" ] || die "no such directory: $src"
    [ -f "$src/SHA256SUMS" ] || die "no SHA256SUMS in $src"
    (cd "$src" && sha256sum --check --strict --quiet SHA256SUMS) \
        || die "source checksums do not match"
    if [ -e "$out" ] && [ -n "$(ls -A "$out")" ]; then die "stage directory is not empty: $out"; fi

    zip=$(find "$src" -maxdepth 1 -type f -name 'lineage-*.zip' | sort)
    [ -n "$zip" ] || die "no ROM zip in $src"
    [ "$(printf '%s\n' "$zip" | wc -l)" = 1 ] || die "several ROM zips in $src: one build is staged at a time"
    name=${zip##*/}
    [[ $name =~ $zip_name_re ]] \
        || die "unexpected ROM file name (lineage-<version>-<date>-<type>-<device>.zip expected): $name"
    date=${BASH_REMATCH[1]}
    size=$(stat -c %s "$zip")
    (( size < github_asset_limit )) \
        || die "the ROM zip is $size bytes: GitHub refuses release assets of $github_asset_limit bytes or more, and the zip is never split"

    mkdir -p "$out"
    for f in "$src"/*; do
        [ -f "$f" ] || continue
        base=${f##*/}
        case $base in
            SHA256SUMS) continue ;;
            # Published under the name of this ROM, not of its base.
            "$name") base=astraloid-${name#lineage-}; ln -- "$f" "$out/$base" 2>/dev/null || cp -- "$f" "$out/$base" ;;
            *) ln -- "$f" "$out/$date-$base" 2>/dev/null || cp -- "$f" "$out/$date-$base" ;;
        esac
    done
    (cd "$out" && sha256sum -- * > "$date-SHA256SUMS" && sha256sum --check --strict --quiet "$date-SHA256SUMS") \
        || die "cannot write the staged checksums"
    printf 'staged build %s in %s\n' "$date" "$out"
}

main "$@"
