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

bash "$feed" "$tmp/build" https://example.invalid/releases/download/v1/ "$tmp/site" 24.0 >/dev/null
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
assert entry["version"] == "24.0", entry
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
expect_failure "no zip" "no ROM zip" bash "$feed" "$tmp" https://example.invalid/ "$tmp/o1" 24.0
mkdir -p "$tmp/two"
cp "$tmp/build"/*.zip "$tmp/two/"
cp "$tmp/build"/*.zip "$tmp/two/astraloid-1.0-20261212-UNOFFICIAL-odin2thor.zip"
expect_failure "two zips" "exactly one build" bash "$feed" "$tmp/two" https://example.invalid/ "$tmp/o2" 24.0

mkdir -p "$tmp/badname"
cp "$tmp/build"/*.zip "$tmp/badname/astraloid-odin2thor.zip"
expect_failure "file name" "unexpected ROM file name" \
    bash "$feed" "$tmp/badname" https://example.invalid/ "$tmp/o3" 24.0

mkdir -p "$tmp/nometa"
printf 'payload\n' > "$tmp/nometa/payload.bin"
(cd "$tmp/nometa" && zip -q -X astraloid-1.0-20261211-UNOFFICIAL-odin2thor.zip payload.bin)
expect_failure "no metadata" "cannot read META-INF/com/android/metadata" \
    bash "$feed" "$tmp/nometa" https://example.invalid/ "$tmp/o4" 24.0

mkdir -p "$tmp/nots"
make_zip "$tmp/nots" astraloid-1.0-20261211-UNOFFICIAL-odin2thor.zip "" 37 2026-12-01
expect_failure "no timestamp" "no post-timestamp" \
    bash "$feed" "$tmp/nots" https://example.invalid/ "$tmp/o5" 24.0

expect_failure "http base" "must use https" \
    bash "$feed" "$tmp/build" http://example.invalid/ "$tmp/o6" 24.0
expect_failure "base without slash" "must end with /" \
    bash "$feed" "$tmp/build" https://example.invalid/releases "$tmp/o7" 24.0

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
# The feed names an asset of the tag the release job publishes, and its "version" stays the
# LineageOS one read from the built zip: the Astraloid version must never reach that field.
has "$root/.github/workflows/build.yml" "releases/download/\${{ env.TAG }}/" 'build.yml (feed URL of the published tag)'
has "$root/.github/workflows/build.yml" "lineage=\${zips[0]#dist/lineage-}" 'build.yml (LineageOS version read from the zip name)'
has "$root/.github/workflows/build.yml" \
    "scripts/ota-feed.sh release-assets \"\$BASE\" feed \"\${lineage%%-*}\"" \
    'build.yml (feed gets the LineageOS version, not the Astraloid one)'
# A property that is not ro.* holds at most 91 characters.
uri=$(sed -n 's/^ *lineage\.updater\.uri=//p' "$root/overlay/product.mk")
((${#uri} <= 91)) || die "lineage.updater.uri is longer than an Android property value"
grep -q 'ASTRALOID_RELEASE_PUBLISH' "$root/.github/workflows/build.yml" \
    || die 'the feed must stay behind the release switch'

echo "ota tests passed"
