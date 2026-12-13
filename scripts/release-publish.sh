#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Add a staged build to an existing release and apply the retention. The release is edited, never
# created: it is the latest human release, whose original assets stay untouched.
# The GitHub REST API through curl, never the gh CLI: the self-hosted runner has no gh (run
# 49072041497 stopped on "gh: command not found" in the release job).
# Needs GH_TOKEN (contents: write) and GH_REPO in the environment.
# Usage: release-publish.sh <stage dir> <release tag>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

api=https://api.github.com
CURL=${CURL:-curl}
PYTHON=${PYTHON:-python3}

config=
trap 'rm -rf "${config%/*}"' EXIT

# One GitHub REST call. The token reaches curl through a private configuration file, never on a
# command line: every user of the machine can read the command lines in /proc.
api_call() { # <method> <path> [curl option...]
    local method=$1 path=$2
    shift 2
    "$CURL" --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --tlsv1.2 --retry 3 --retry-delay 2 --max-time 600 \
        --config "$config" -X "$method" -H 'Accept: application/vnd.github+json' \
        "$@" "$api/repos/$GH_REPO$path"
}

# The assets of the release as "<id>\t<name>" lines, every page.
release_assets() { # <release id>
    local id=$1 page=1 body line
    local -a rows
    while :; do
        body=$(api_call GET "/releases/$id/assets?per_page=100&page=$page") || return 1
        mapfile -t rows < <(printf '%s' "$body" | "$PYTHON" -I -c 'import json, sys
rows = json.load(sys.stdin)
for asset in rows:
    print("%d\t%s" % (asset["id"], asset["name"]))
if len(rows) < 100:
    print("__end__")')
        for line in "${rows[@]}"; do
            [ "$line" = __end__ ] && return 0
            printf '%s\n' "$line"
        done
        page=$((page + 1))
    done
}

release_delete() { # <asset id>
    api_call DELETE "/releases/assets/$1" > /dev/null
}

# --upload-file streams the file: --data-binary loads it whole into memory and curl 8.5.0
# refuses the ROM zip with "out of memory" (run 49137044705).
# A write to the upload host, with the same private configuration file. Release assets are
# uploaded to uploads.github.com: the same path on api.github.com answers 404 (run
# 49118981453: the first POST /releases/<id>/assets returned 404).
upload_call() { # <method> <path> [curl option...]
    local method=$1 path=$2
    shift 2
    "$CURL" --fail --silent --show-error --proto '=https' --proto-redir '=https' \
        --tlsv1.2 --retry 3 --retry-delay 2 --max-time 600 \
        --config "$config" -X "$method" -H 'Accept: application/vnd.github+json' \
        "$@" "${UPLOADS:-https://uploads.github.com}/repos/$GH_REPO$path"
}

main() {
    (( $# == 2 )) || die "usage: release-publish.sh <stage dir> <release tag>"
    local stage=$1 tag=$2 id here f name aid
    local -a files assets
    [ -d "$stage" ] || die "no such stage directory: $stage"
    [ -n "$tag" ] || die "no release tag"
    files=("$stage"/*)
    [ -f "${files[0]}" ] || die "nothing staged in $stage"
    [ -n "${GH_TOKEN:-}" ] || die "GH_TOKEN is not set: the release job passes the job token"
    [ -n "${GH_REPO:-}" ] || die "GH_REPO is not set"
    here=$(dirname "${BASH_SOURCE[0]}")
    config=$(mktemp -d "${TMPDIR:-/tmp}/release-publish.XXXXXX")/curl.conf
    (umask 077 && printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN" > "$config")

    id=$(api_call GET "/releases/tags/$tag" | "$PYTHON" -I -c 'import json, sys
print(json.load(sys.stdin)["id"])') \
        || die "the release $tag does not exist: it is edited, never created"

    # REST refuses a second asset of the same name: an asset this build date already published is
    # replaced, which is what a rerun of the same date must do.
    for f in "${files[@]}"; do
        name=${f##*/}
        aid=$(release_assets "$id" | awk -F'\t' -v n="$name" '$2 == n {print $1}') || exit 1
        [ -z "$aid" ] || release_delete "$aid"
        upload_call POST "/releases/$id/assets?name=$name" \
            -H 'Content-Type: application/octet-stream' --upload-file "$f" > /dev/null \
            || die "cannot upload $name to the release $tag"
    done

    mapfile -t assets < <(release_assets "$id")
    (( ${#assets[@]} > 0 )) || die "the release $tag lists no asset after the upload"
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        aid=$(printf '%s\n' "${assets[@]}" | awk -F'\t' -v n="$name" '$2 == n {print $1; exit}')
        [ -n "$aid" ] || die "cannot find the asset $name in the release"
        release_delete "$aid"
        printf 'deleted the old asset %s\n' "$name"
    done < <(printf '%s\n' "${assets[@]}" | cut -f2 | "$here/release-prune.sh")
}

main "$@"
