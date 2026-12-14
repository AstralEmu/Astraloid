#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# OTA feed (L5): scripts/ota-feed.sh turns a finished build into the JSON the
# LineageOS Updater reads, from the zip itself. Everything temporary stays in TMPDIR.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/ota.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
feed=$root/scripts/ota-feed.sh
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
expect_failure() { # <label> <expected message> <command...>
    local label=$1 want=$2 out
    shift 2
    if out=$("$@" 2>&1); then die "$label: expected a failure"; fi
    [[ $out == *"$want"* ]] || die "$label: missing '$want' in: $out"
}

[ -x "$feed" ] || die 'scripts/ota-feed.sh is missing or not executable'
bash -n "$feed" || die 'scripts/ota-feed.sh has a syntax error'

# A build as the release job produces it: the zip, its metadata, and nothing else.
make_zip() { # <directory> <name> <timestamp> <sdk> <patch>
    local dir=$1 name=$2 ts=$3 sdk=$4 patch=$5
    mkdir -p "$dir/META-INF/com/android"
    printf 'post-timestamp=%s\npost-sdk-level=%s\npost-security-patch-level=%s\n' \
        "$ts" "$sdk" "$patch" > "$dir/META-INF/com/android/metadata"
    printf 'payload\n' > "$dir/payload.bin"
    (cd "$dir" && zip -q -X "$name" META-INF/com/android/metadata payload.bin)
}

mkdir -p "$tmp/build"
make_zip "$tmp/build" astraloid-1.0-20261211-UNOFFICIAL-odin2thor.zip 1796924107 37 2026-12-01

# The release text of the Updater, as the release job writes it.
printf 'Changes since v0.9:\n\n* one change\n* another\n' > "$tmp/body.md"
bash "$feed" "$tmp/build" https://example.invalid/releases/download/v1/ "$tmp/site" v1.0 "$tmp/body.md" >/dev/null
out=$tmp/site/api/v2/devices/odin2thor/builds
[ -f "$out" ] || die 'the feed was not written at the path the Updater requests'

# The JSON is parsed the way the Updater parses it: a list of entries whose fields exist
# and whose digest and size describe the zip beside them.
python3 -I - "$out" "$tmp/build" <<'PY'
import hashlib
import json
import os
import sys

path, build = sys.argv[1:]
data = json.load(open(path, encoding="utf-8"))
assert isinstance(data, list) and len(data) == 1, data
entry = data[0]
name = "astraloid-1.0-20261211-UNOFFICIAL-odin2thor.zip"
assert entry["datetime"] == 1796924107, entry
assert entry["type"] == "UNOFFICIAL", entry
# The entry offers the Astraloid version: what the app shows, beside the zip it names.
assert entry["version"] == "v1.0", entry
# The release text travels with the entry, what the update row displays.
assert entry["description"] == "Changes since v0.9:\n\n* one change\n* another\n", entry
files = entry["files"]
assert isinstance(files, list) and len(files) == 1, files
f = files[0]
assert f["filename"] == name, f
assert f["url"] == "https://example.invalid/releases/download/v1/" + name, f
assert f["os_sdk_level"] == 37, f
assert f["os_patch_level"] == "2026-12-01", f
raw = open(os.path.join(build, name), "rb").read()
assert f["size"] == len(raw), f
assert f["sha256"] == hashlib.sha256(raw).hexdigest(), f
PY

# Refusals: the feed never invents a value the release does not have.
expect_failure "no zip" "no ROM zip" bash "$feed" "$tmp" https://example.invalid/ "$tmp/o1" v1.0
mkdir -p "$tmp/two"
cp "$tmp/build"/*.zip "$tmp/two/"
cp "$tmp/build"/*.zip "$tmp/two/astraloid-1.0-20261212-UNOFFICIAL-odin2thor.zip"
expect_failure "two zips" "exactly one build" bash "$feed" "$tmp/two" https://example.invalid/ "$tmp/o2" v1.0

mkdir -p "$tmp/badname"
cp "$tmp/build"/*.zip "$tmp/badname/astraloid-odin2thor.zip"
expect_failure "file name" "unexpected ROM file name" \
    bash "$feed" "$tmp/badname" https://example.invalid/ "$tmp/o3" v1.0

mkdir -p "$tmp/nometa"
printf 'payload\n' > "$tmp/nometa/payload.bin"
(cd "$tmp/nometa" && zip -q -X astraloid-1.0-20261211-UNOFFICIAL-odin2thor.zip payload.bin)
expect_failure "no metadata" "cannot read META-INF/com/android/metadata" \
    bash "$feed" "$tmp/nometa" https://example.invalid/ "$tmp/o4" v1.0

mkdir -p "$tmp/nots"
make_zip "$tmp/nots" astraloid-1.0-20261211-UNOFFICIAL-odin2thor.zip "" 37 2026-12-01
expect_failure "no timestamp" "no post-timestamp" \
    bash "$feed" "$tmp/nots" https://example.invalid/ "$tmp/o5" v1.0

expect_failure "http base" "must use https" \
    bash "$feed" "$tmp/build" http://example.invalid/ "$tmp/o6" v1.0
expect_failure "base without slash" "must end with /" \
    bash "$feed" "$tmp/build" https://example.invalid/releases "$tmp/o7" v1.0

# Nothing is written when a check fails.
[ ! -e "$tmp/o4" ] || die 'a failed feed left an output directory behind'

# The ROM points the Updater at the feed, and the release job publishes it.
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
has "$root/overlay/product.mk" 'lineage.updater.uri=https://astralemu.github.io/Astraloid/api/v2/devices/{device}/builds' \
    'overlay/product.mk'
has "$root/.github/workflows/build.yml" 'scripts/ota-feed.sh' 'build.yml (feed step)'
has "$root/.github/workflows/build.yml" 'actions/upload-pages-artifact@' 'build.yml (feed upload)'
has "$root/.github/workflows/build.yml" 'actions/deploy-pages@' 'build.yml (feed publication)'
has "$root/.github/workflows/build.yml" 'scripts/ota-feed.sh release-assets' 'build.yml (feed of the published assets)'
# The feed names an asset of the tag the release job publishes, offers that same release
# as its "version" (what the app shows) and carries the release text. The searched text is
# literal (grep -F), so its shell and workflow expressions must not expand here.
# shellcheck disable=SC2016
has "$root/.github/workflows/build.yml" 'releases/download/${{ env.TAG }}/' 'build.yml (feed URL of the published tag)'
# shellcheck disable=SC2016
has "$root/.github/workflows/build.yml" \
    'scripts/ota-feed.sh release-assets "$BASE" feed "$TAG" "$RUNNER_TEMP/release-body.md"' \
    'build.yml (the feed gets the tag and the release text)'
# shellcheck disable=SC2016
if grep -Fq 'lineage=${zips[0]#dist/lineage-}' "$root/.github/workflows/build.yml"; then
    die 'build.yml still feeds the LineageOS version: the entry must offer the Astraloid one'
fi
# A property that is not ro.* holds at most 91 characters.
uri=$(sed -n 's/^ *lineage\.updater\.uri=//p' "$root/overlay/product.mk")
((${#uri} <= 91)) || die "lineage.updater.uri is longer than an Android property value"
grep -q 'ASTRALOID_RELEASE_PUBLISH' "$root/.github/workflows/build.yml" \
    || die 'the feed must stay behind the release switch'

echo "ota tests passed"
