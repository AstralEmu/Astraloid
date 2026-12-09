#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Rebuild the files split by split-release.sh from the downloaded release assets, verifying every
# part and every rebuilt file against the published checksums.
# Usage: reassemble.sh [assets directory (default .)] [output directory (default: assets directory)]
set -euo pipefail
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

main() {
    local dir=${1:-.} dest=${2:-${1:-.}} sum name part got tmp parts
    [ -d "$dir" ] || die "no such directory: $dir"
    [ -f "$dir/SHA256SUMS" ] || die "SHA256SUMS is missing in $dir"
    [ -f "$dir/SHA256SUMS.whole" ] || die "SHA256SUMS.whole is missing in $dir"
    mkdir -p "$dest"
    (cd "$dir" && grep -E ' [*]?SHA256SUMS\.whole$' SHA256SUMS | sha256sum --check --strict --quiet) \
        || die "SHA256SUMS.whole does not match SHA256SUMS"
    while read -r sum name; do
        name=${name#\*}
        case $name in
            ''|*/*|.|..) die "unsafe file name in SHA256SUMS.whole: $name" ;;
        esac
        parts=()
        for part in "$dir/$name".part[0-9][0-9][0-9]; do
            [ -f "$part" ] && parts+=("$part")
        done
        (( ${#parts[@]} > 0 )) || die "no parts found for $name"
        for part in "${parts[@]}"; do
            (cd "$dir" && grep -F -e "  ${part##*/}" SHA256SUMS | sha256sum --check --strict --quiet) \
                || die "bad or unlisted part: ${part##*/}"
        done
        tmp=$(mktemp -p "$dest" ".reassemble.XXXXXX")
        cat -- "${parts[@]}" > "$tmp"
        got=$(sha256sum -- "$tmp" | cut -d' ' -f1)
        if [ "$got" != "$sum" ]; then
            rm -f -- "$tmp"
            die "checksum mismatch for $name (missing part?): expected $sum, got $got"
        fi
        chmod 0644 "$tmp"
        mv -- "$tmp" "$dest/$name"
        printf 'rebuilt %s\n' "$dest/$name"
    done < "$dir/SHA256SUMS.whole"
}

main "$@"
