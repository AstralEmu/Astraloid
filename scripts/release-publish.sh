#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Add a staged build to an existing release and apply the retention. The release is edited, never
# created: it is the latest human release, whose original assets stay untouched. Needs gh, with
# GH_TOKEN (contents: write) and GH_REPO in the environment.
# Usage: release-publish.sh <stage dir> <release tag>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

main() {
    (( $# == 2 )) || die "usage: release-publish.sh <stage dir> <release tag>"
    local stage=$1 tag=$2 doomed name
    local -a files
    [ -d "$stage" ] || die "no such stage directory: $stage"
    [ -n "$tag" ] || die "no release tag"
    files=("$stage"/*)
    [ -f "${files[0]}" ] || die "nothing staged in $stage"
    command -v gh >/dev/null || die "gh is required"
    here=$(dirname "${BASH_SOURCE[0]}")

    gh release view "$tag" > /dev/null || die "the release $tag does not exist: it is edited, never created"
    gh release upload "$tag" "${files[@]}" --clobber
    doomed=$(gh release view "$tag" --json assets --jq '.assets[].name' | "$here/release-prune.sh")
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        gh release delete-asset "$tag" "$name" --yes
        printf 'deleted the old asset %s\n' "$name"
    done <<< "$doomed"
}

main "$@"
