#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Publish a staged build. A build of a commit other than the one of the latest release creates the
# next release v<major>.<minor> (major: the version-major file; minor: the one after the latest tag,
# from 0) with the ROM zip and the flash images. A rebuild of the same commit only adds its dated
# ROM zip to that release, and the retention applies. Releases of other tags are never touched.
# The GitHub REST API through curl, never the gh CLI: the self-hosted runner has no gh (run
# 49072041497 stopped on "gh: command not found" in the release job).
# Needs GH_TOKEN (contents: write) and GH_REPO in the environment.
# Usage: release-publish.sh plan <commit> <build dir> <run number>
#            prints MODE=new|append, TAG=, VERSION= and STAMP= lines
#        release-publish.sh publish <stage dir> <tag> <new|append> <commit>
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

# Every page of a list endpoint, one JSON object per line.
api_list() { # <path without query>
    local path=$1 page=1 body line
    local -a rows
    while :; do
        body=$(api_call GET "$path?per_page=100&page=$page") || return 1
        body=$(printf '%s' "$body" | "$PYTHON" -I -c 'import json, sys
rows = json.load(sys.stdin)
for row in rows:
    print(json.dumps(row))
if len(rows) < 100:
    print("__end__")') || return 1
        mapfile -t rows <<< "$body"
        for line in "${rows[@]}"; do
            [ "$line" = __end__ ] && return 0
            [ -z "$line" ] || printf '%s\n' "$line"
        done
        page=$((page + 1))
    done
}

# A field of one JSON object on stdin, by its path.
json_field() { # <key>...
    "$PYTHON" -I -c 'import json, sys
value = json.load(sys.stdin)
for key in sys.argv[1:]:
    value = value[key]
print(value)' "$@"
}

# The assets of the release as "<id>\t<name>\t<digest>" lines.
release_assets() { # <release id>
    local rows
    rows=$(api_list "/releases/$1/assets") || return 1
    printf '%s' "$rows" | "$PYTHON" -I -c 'import json, sys
for line in sys.stdin:
    asset = json.loads(line)
    print("%d\t%s\t%s" % (asset["id"], asset["name"], asset.get("digest") or ""))'
}

# The name of the zip of the first build among release_assets lines on stdin: the oldest stamp.
first_zip() {
    cut -f2 | awk '/^astraloid-.*\.zip$/' | sort -t- -k3,3V | awk 'NR == 1'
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

# The commit a tag points to, through an annotated tag object when there is one.
tag_commit() { # <tag>
    local ref sha
    ref=$(api_call GET "/git/ref/tags/$1") || return 1
    sha=$(printf '%s' "$ref" | json_field object sha) || return 1
    if [ "$(printf '%s' "$ref" | json_field object type)" = tag ]; then
        sha=$(api_call GET "/git/tags/$sha" | json_field object sha) || return 1
    fi
    printf '%s\n' "$sha"
}

plan() { # <commit> <build dir> <run number>
    local commit=$1 src=$2 run=$3 major_file major releases refs latest next head tag mode zip
    major_file=${ASTRALOID_MAJOR_FILE:-$(dirname "${BASH_SOURCE[0]}")/../version-major}
    major=$(cat "$major_file") || die "cannot read the major version: $major_file"
    [[ $major =~ ^[1-9][0-9]*$ ]] || die "$major_file must hold a positive integer, got: $major"
    [[ $run =~ ^[0-9]+$ ]] || die "invalid run number: $run"
    zip=$(find "$src" -maxdepth 1 -type f -name 'lineage-*.zip')
    [[ ${zip##*/} =~ ^lineage-[^-]+-([0-9]{8})-(.+)$ ]] || die "one ROM zip is expected in $src"
    local date=${BASH_REMATCH[1]} suffix=${BASH_REMATCH[2]}

    releases=$(api_list /releases) || die "cannot list the releases"
    refs=$(api_call GET "/git/matching-refs/tags/v$major.") || die "cannot list the tags"
    # "<minor of the latest published release, or -1> <next free minor>"
    local versions
    versions=$(printf '%s' "$releases" | "$PYTHON" -I -c 'import json, re, sys
pattern = re.compile(r"v%s\.(\d+)" % sys.argv[1])
published, used = [-1], [-1]
for line in sys.stdin:
    release = json.loads(line)
    match = pattern.fullmatch(release["tag_name"])
    if match and not release["draft"]:
        published.append(int(match[1]))
for ref in json.loads(sys.argv[2]):
    match = pattern.fullmatch(ref["ref"].removeprefix("refs/tags/"))
    if match:
        used.append(int(match[1]))
print(max(published), max(used + published) + 1)' "$major" "$refs") || die "cannot read the releases"
    read -r latest next <<< "$versions"

    mode=new
    tag=v$major.$next
    if (( latest >= 0 )); then
        head=$(tag_commit "v$major.$latest") || die "cannot resolve the tag v$major.$latest"
        if [ "$head" = "$commit" ]; then
            mode=append
            tag=v$major.$latest
        fi
    fi

    local stamp=$date version=${tag#v}
    if [ "$mode" = append ]; then
        # The zip of the first build is never replaced: a different rebuild of the same day is
        # published under the date followed by its run number.
        local id assets sum
        id=$(api_call GET "/releases/tags/$tag" | json_field id) || die "the release $tag does not exist"
        assets=$(release_assets "$id") || die "cannot list the assets of $tag"
        sum=$(sha256sum -- "$zip")
        if [ "$(printf '%s\n' "$assets" | first_zip)" = "astraloid-$version-$date-$suffix" ] \
            && ! grep -qF -- "sha256:${sum%% *}" <<< "$assets"; then
            stamp=$date.$run
        fi
    fi
    printf 'MODE=%s\nTAG=%s\nVERSION=%s\nSTAMP=%s\n' "$mode" "$tag" "$version" "$stamp"
}

# The id of the draft of a new release, created when an earlier run left none. A release stays a
# draft until every file is there: a failed publication never becomes the latest release.
draft_release() { # <tag> <commit> <version> <day>
    local releases id data
    releases=$(api_list /releases) || return 1
    id=$(printf '%s' "$releases" | "$PYTHON" -I -c 'import json, sys
for line in sys.stdin:
    release = json.loads(line)
    if release["draft"] and release["tag_name"] == sys.argv[1]:
        print(release["id"])
        break' "$1") || return 1
    if [ -z "$id" ]; then
        data=$("$PYTHON" -I -c 'import json, sys
tag, commit, version, day = sys.argv[1:]
print(json.dumps({"tag_name": tag, "target_commitish": commit, "draft": True,
    "name": "Astraloid v%s (%s)" % (version, day),
    "body": "Signed Astraloid v%s for the AYN Thor. Flash boot, dtbo, vbmeta, vendor_boot and "
        "recovery, then sideload the ROM zip. Rebuilds of the same sources add dated ROM zips "
        "here; the flash images are those of the first build." % version}))' "$@") || return 1
        id=$(api_call POST /releases -H 'Content-Type: application/json' --data "$data" | json_field id) \
            || return 1
    fi
    printf '%s\n' "$id"
}

publish() { # <stage dir> <tag> <new|append> <commit>
    local stage=$1 tag=$2 mode=$3 commit=$4 id here f name aid row sum
    local -a files assets zips
    [ -d "$stage" ] || die "no such stage directory: $stage"
    zips=("$stage"/astraloid-*.zip)
    if [ ! -f "${zips[0]}" ] || (( ${#zips[@]} != 1 )); then die "one staged ROM zip is expected in $stage"; fi
    [[ ${zips[0]##*/} =~ ^astraloid-([^-]+)-([0-9]{4})([0-9]{2})([0-9]{2}) ]] \
        || die "unexpected ROM file name: ${zips[0]##*/}"
    local version=${BASH_REMATCH[1]} day=${BASH_REMATCH[2]}-${BASH_REMATCH[3]}-${BASH_REMATCH[4]}
    here=$(dirname "${BASH_SOURCE[0]}")
    case $mode in
        new)
            [ "$tag" = "v$version" ] || die "the staged zip is version $version, not $tag"
            files=("$stage"/*)
            id=$(draft_release "$tag" "$commit" "$version" "$day") || die "cannot create the release $tag" ;;
        append)
            files=("${zips[0]}")
            id=$(api_call GET "/releases/tags/$tag" | json_field id) || die "the release $tag does not exist"
            [ "$tag" = "v$version" ] || die "the staged zip is version $version, not $tag" ;;
        *) die "the mode is new or append, got: $mode" ;;
    esac

    # REST refuses a second asset of the same name: an asset already there is replaced, which is
    # what a rerun must do; the zip of the first build is left as it is when the bytes are equal.
    for f in "${files[@]}"; do
        name=${f##*/}
        row=$(release_assets "$id") || die "cannot list the assets of $tag"
        aid=$(printf '%s\n' "$row" | awk -F'\t' -v n="$name" '$2 == n {print $1}')
        if [ -n "$aid" ] && [ "$mode" = append ] && [ "$name" = "$(printf '%s\n' "$row" | first_zip)" ]; then
            sum=$(sha256sum -- "$f")
            grep -qF -- "sha256:${sum%% *}" <<< "$row" \
                || die "the zip of the first build of $tag is never replaced: $name"
            continue
        fi
        [ -z "$aid" ] || release_delete "$aid"
        upload_call POST "/releases/$id/assets?name=$name" \
            -H 'Content-Type: application/octet-stream' --upload-file "$f" > /dev/null \
            || die "cannot upload $name to the release $tag"
    done

    if [ "$mode" = new ]; then
        api_call PATCH "/releases/$id" -H 'Content-Type: application/json' \
            --data '{"draft": false, "make_latest": "true"}' > /dev/null \
            || die "cannot publish the release $tag"
        return 0
    fi

    row=$(release_assets "$id") || die "cannot list the assets of $tag"
    mapfile -t assets <<< "$row"
    (( ${#assets[@]} > 0 )) || die "the release $tag lists no asset after the upload"
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        aid=$(printf '%s\n' "${assets[@]}" | awk -F'\t' -v n="$name" '$2 == n {print $1; exit}')
        [ -n "$aid" ] || die "cannot find the asset $name in the release"
        release_delete "$aid"
        printf 'deleted the old asset %s\n' "$name"
    done < <(printf '%s\n' "${assets[@]}" | cut -f2 | "$here/release-prune.sh")
}

main() {
    local command=${1:-}
    case "$command $#" in
        "plan 4"|"publish 5") ;;
        *) die "usage: release-publish.sh plan <commit> <build dir> <run number> | publish <stage dir> <tag> <new|append> <commit>" ;;
    esac
    shift
    [ -n "${GH_TOKEN:-}" ] || die "GH_TOKEN is not set: the release job passes the job token"
    [ -n "${GH_REPO:-}" ] || die "GH_REPO is not set"
    config=$(mktemp -d "${TMPDIR:-/tmp}/release-publish.XXXXXX")/curl.conf
    (umask 077 && printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN" > "$config")
    "$command" "$@"
}

main "$@"
