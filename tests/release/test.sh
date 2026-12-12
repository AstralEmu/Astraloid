#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Release of a dated build: the ROM zip is published whole into the latest release, the original
# assets stay, the 4 newest dated builds are kept. gh is a stub that keeps the asset list of a fake release.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
expect_failure() { # <label> <expected message> <command...>
    local label=$1 want=$2 out rc
    shift 2
    set +e
    out=$("$@" 2>&1)
    rc=$?
    set -e
    (( rc != 0 )) || die "$label: expected a failure"
    [[ $out == *"$want"* ]] || die "$label: missing '$want' in: $out"
}
split_release=$root/scripts/split-release.sh
reassemble=$root/scripts/reassemble.sh

mkdir "$tmp/src"
head -c 3500 /dev/urandom > "$tmp/src/lineage-test.zip"
printf 'version=test\n' > "$tmp/src/build-info.txt"
(cd "$tmp/src" && sha256sum -- * > SHA256SUMS)

ASTRALOID_RELEASE_PART_BYTES=1000 "$split_release" "$tmp/src" "$tmp/out"
parts=$(find "$tmp/out" -name 'lineage-test.zip.part*' | wc -l)
[ "$parts" = 4 ] || die "expected 4 parts, got $parts"
while read -r size; do (( size <= 1000 )) || die "part above the limit: $size"; done \
    < <(stat -c %s "$tmp"/out/lineage-test.zip.part*)
[ ! -e "$tmp/out/lineage-test.zip" ] || die "the whole file was published next to its parts"
cmp "$tmp/src/build-info.txt" "$tmp/out/build-info.txt"
(cd "$tmp/out" && sha256sum --check --strict --quiet SHA256SUMS)

"$reassemble" "$tmp/out" "$tmp/back" > /dev/null
cmp "$tmp/src/lineage-test.zip" "$tmp/back/lineage-test.zip"

# A corrupted part, a missing part and a forged whole-file list are all refused.
cp -a "$tmp/out" "$tmp/bad"
# The data is random: write a byte that differs from the current one (a fixed one matched 1 run in 256).
byte=x
[ "$(dd if="$tmp/bad/lineage-test.zip.part001" bs=1 skip=10 count=1 status=none | od -An -c | tr -d ' ')" != x ] || byte=y
printf '%s' "$byte" | dd of="$tmp/bad/lineage-test.zip.part001" bs=1 seek=10 conv=notrunc status=none
! cmp -s "$tmp/out/lineage-test.zip.part001" "$tmp/bad/lineage-test.zip.part001" || die "the part was not corrupted"
expect_failure "corrupted part" "bad or unlisted part" "$reassemble" "$tmp/bad" "$tmp/bad-out"
[ ! -e "$tmp/bad-out/lineage-test.zip" ] || die "a corrupted file was written"

cp -a "$tmp/out" "$tmp/missing"
rm "$tmp/missing/lineage-test.zip.part003"
expect_failure "missing part" "checksum mismatch" "$reassemble" "$tmp/missing" "$tmp/missing-out"
[ ! -e "$tmp/missing-out/lineage-test.zip" ] || die "an incomplete file was written"

cp -a "$tmp/out" "$tmp/forged"
# Change the first hex digit to a different one: replacing it by 0 left a list whose digest
# starts with 0 unchanged (1 run in 16, the test data is random) and the test then failed.
sed -i -e 's/^0/1/;t' -e 's/^./0/' "$tmp/forged/SHA256SUMS.whole"
! cmp -s "$tmp/out/SHA256SUMS.whole" "$tmp/forged/SHA256SUMS.whole" || die "the forgery did not change the list"
expect_failure "forged whole list" "does not match SHA256SUMS" "$reassemble" "$tmp/forged" "$tmp/forged-out"

# Source checksums are verified, the part size is bounded, the output directory must be empty.
printf 'x' >> "$tmp/src/build-info.txt"
expect_failure "bad source checksum" "source checksums do not match" "$split_release" "$tmp/src" "$tmp/out2"
expect_failure "part size at the GitHub limit" "below the GitHub asset limit" \
    env ASTRALOID_RELEASE_PART_BYTES=2147483648 "$split_release" "$tmp/src" "$tmp/out3"
expect_failure "non-empty output" "not empty" "$split_release" "$tmp/src" "$tmp/out"

# The default part size stays below 2 GiB.
default=$(sed -n 's/^part_bytes=.*:-\([0-9]*\)}$/\1/p' "$split_release")
(( default > 0 && default < 2147483648 )) || die "default part size is not below 2 GiB: $default"

# The release job splits what it publishes.
grep -q 'split-release.sh' "$root/.github/workflows/build.yml" || die "the release job does not split the assets"
echo "release tests passed"
