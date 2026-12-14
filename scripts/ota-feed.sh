#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Build the OTA feed the LineageOS Updater reads.
#
# Usage: ota-feed.sh <release dir> <download base url> <output dir> <Astraloid version> [<description file>]
#   <release dir>        holds the published ROM zip (astraloid-<version>-<date>-<type>-<device>.zip)
#   <download base url>  where that zip is served, ending with /
#   <output dir>         receives api/v2/devices/<device>/builds, the path the Updater requests
#   <Astraloid version>  the "version" of the entry, shown by the Updater as the build it offers
#                        (v1.x); the zip name carries the same Astraloid version
#   <description file>   the release text, carried by the entry and shown in the update row
#                        (absent: the entry carries none and the app shows what it showed before)
#
# The Updater deserialises a list of NetworkUpdate objects
# (packages/apps/Updater/app/src/main/java/org/lineageos/updater/data/source/network/NetworkUpdate.kt):
# datetime, type, version, and files[] with filename, os_patch_level, os_sdk_level, sha256,
# size and url. Every value comes from the zip itself (its META-INF/com/android/metadata and
# its bytes), never from a hand-written list, so the feed cannot advertise a digest, a size or
# a timestamp the release does not have.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

zip_name_re='^astraloid-([^-]+)-([0-9]{8}(\.[0-9]+)?)-([A-Za-z]+)-([A-Za-z0-9_-]+)\.zip$'

main() {
    (($# == 4 || $# == 5)) \
        || die "usage: ota-feed.sh <release dir> <download base url> <output dir> <Astraloid version> [<description file>]"
    local src=$1 base=$2 out=$3 version=$4 description_file=${5:-} zip name date type device meta ts patch sdk size sha description=

    case $base in
        https://*/) ;;
        https://*) die "the download base URL must end with / (it prefixes the file name): $base" ;;
        *) die "the download base URL must use https: $base" ;;
    esac
    [ -d "$src" ] || die "no such release directory: $src"

    zip=$(find "$src" -maxdepth 1 -type f -name 'astraloid-*.zip' | sort)
    [ -n "$zip" ] || die "no ROM zip in $src: the feed is built from a finished build"
    [ "$(printf '%s\n' "$zip" | wc -l)" = 1 ] \
        || die "several ROM zips in $src: the feed advertises exactly one build"
    name=${zip##*/}
    [[ $name =~ $zip_name_re ]] \
        || die "unexpected ROM file name (astraloid-<version>-<date>-<type>-<device>.zip expected): $name"
    date=${BASH_REMATCH[2]}
    type=${BASH_REMATCH[4]}
    device=${BASH_REMATCH[5]}
    zip_version=${BASH_REMATCH[1]}
    [[ $version =~ ^v?[0-9]+(\.[0-9]+)*$ ]] || die "invalid Astraloid version: $version"
    # The version of the entry must be the one of the zip it advertises.
    [ "${version#v}" = "$zip_version" ] \
        || die "the Astraloid version $version is not the one of $name ($zip_version)"
    if [ -n "$description_file" ]; then
        [ -f "$description_file" ] || die "no such description file: $description_file"
        # The sentinel keeps the file's trailing newlines, which a command substitution drops.
        description=$(cat -- "$description_file" && printf x) \
            || die "cannot read $description_file"
        description=${description%x}
    fi

    meta=$(unzip -p "$zip" META-INF/com/android/metadata 2>/dev/null) \
        || die "cannot read META-INF/com/android/metadata from $name"
    ts=$(sed -n 's/^post-timestamp=//p' <<< "$meta" | head -n 1)
    sdk=$(sed -n 's/^post-sdk-level=//p' <<< "$meta" | head -n 1)
    patch=$(sed -n 's/^post-security-patch-level=//p' <<< "$meta" | head -n 1)
    # A feed entry without these three would be rejected or crash the Updater.
    [[ $ts =~ ^[0-9]+$ ]] || die "the zip metadata carries no post-timestamp: $name"
    [[ $sdk =~ ^[0-9]+$ ]] || die "the zip metadata carries no post-sdk-level: $name"
    [ -n "$patch" ] || die "the zip metadata carries no post-security-patch-level: $name"

    size=$(stat -c %s "$zip")
    sha=$(sha256sum -- "$zip")
    sha=${sha%% *}

    mkdir -p "$out/api/v2/devices/$device"
    local target=$out/api/v2/devices/$device/builds
    python3 -I - "$target" "$device" "$version" "$type" "$ts" "$sdk" "$patch" "$size" "$sha" \
        "$base$name" "$name" "$date" "$description" <<'PY'
import json
import sys
import time

target, device, version, reltype, ts, sdk, patch, size, sha, url, name, date, description = sys.argv[1:]
stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(int(ts)))
entry = {
    "datetime": int(ts),
    "type": reltype,
    "version": version,
    # The release text the Updater shows in the update row (tk-2645e6); left out when absent,
    # so an entry without one reads exactly as before.
    **({"description": description} if description else {}),
    "files": [{
        "filename": name,
        "os_patch_level": patch,
        "os_sdk_level": int(sdk),
        "sha256": sha,
        "size": int(size),
        "url": url,
        "date": stamp,
        "datetime": int(ts),
        "filepath": "/" + name,
    }],
    "date": stamp,
}
with open(target, "w", encoding="utf-8") as handle:
    json.dump([entry], handle, indent=2, sort_keys=True)
    handle.write("\n")
print("feed: %s %s %s %s %s bytes" % (device, version, reltype, name, size))
PY
}

main "$@"
