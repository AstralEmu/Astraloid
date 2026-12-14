#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Retention of the dated builds in a release. Reads the asset names of the release on stdin and
# prints the names to delete, one per line. An asset belongs to a dated build when its name is
# astraloid-<version>-<date>-... (the ROM zip); every
# other asset is an original of the release and is never listed. The oldest zip belongs to the
# first build of the release, like its flash images, and is kept; so are the
# ASTRALOID_RELEASE_KEEP newest dates (default 4).
# Usage: <asset names> | release-prune.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

keep=${ASTRALOID_RELEASE_KEEP:-4}
case $keep in
    ''|*[!0-9]*|0) die "ASTRALOID_RELEASE_KEEP must be a positive integer, got: $keep" ;;
esac
(( $# == 0 )) || die "usage: release-prune.sh < asset names"

dated_re_zip='^astraloid-[^-]+-([0-9]{8}(\.[0-9]+)?)-.*\.zip$'

date_of() { # <asset name>: prints the build date, nothing for an original asset
    if [[ $1 =~ $dated_re_zip ]]; then printf '%s\n' "${BASH_REMATCH[1]}"; fi
}

main() {
    local name date
    local -a names=() dates=()
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        names+=("$name")
        date=$(date_of "$name")
        [ -z "$date" ] || dates+=("$date")
    done
    (( ${#dates[@]} > 0 )) || return 0
    local -a kept
    local keep_list
    mapfile -t kept < <(printf '%s\n' "${dates[@]}" | sort -u -V -r | head -n "$keep"
        printf '%s\n' "${dates[@]}" | sort -V | head -n 1)
    keep_list=$'\n'$(printf '%s\n' "${kept[@]}")$'\n'
    for name in "${names[@]}"; do
        date=$(date_of "$name")
        [ -n "$date" ] || continue
        [[ $keep_list == *$'\n'"$date"$'\n'* ]] || printf '%s\n' "$name"
    done
}

main
