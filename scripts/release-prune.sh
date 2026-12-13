#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Retention of the dated builds in a release. Reads the asset names of the release on stdin and
# prints the names to delete, one per line. An asset belongs to a dated build when its name is
# lineage-<version>-<date>-... (the ROM zip) or <date>-... (what release-stage.sh adds); every
# other asset is an original of the release and is never listed. The ASTRALOID_RELEASE_KEEP
# newest dates (default 4) are kept.
# Usage: <asset names> | release-prune.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

keep=${ASTRALOID_RELEASE_KEEP:-4}
case $keep in
    ''|*[!0-9]*|0) die "ASTRALOID_RELEASE_KEEP must be a positive integer, got: $keep" ;;
esac
(( $# == 0 )) || die "usage: release-prune.sh < asset names"

dated_re_zip='^astraloid-[^-]+-([0-9]{8})-'
dated_re_other='^([0-9]{8})-'

date_of() { # <asset name>: prints the build date, nothing for an original asset
    if [[ $1 =~ $dated_re_zip || $1 =~ $dated_re_other ]]; then printf '%s\n' "${BASH_REMATCH[1]}"; fi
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
    mapfile -t kept < <(printf '%s\n' "${dates[@]}" | sort -u -r | head -n "$keep")
    keep_list=$'\n'$(printf '%s\n' "${kept[@]}")$'\n'
    for name in "${names[@]}"; do
        date=$(date_of "$name")
        [ -n "$date" ] || continue
        [[ $keep_list == *$'\n'"$date"$'\n'* ]] || printf '%s\n' "$name"
    done
}

main
