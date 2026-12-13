#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Release of a dated build: the ROM zip is published whole into the latest release, the original
# assets stay, the 4 newest dated builds are kept. gh is a stub that keeps the asset list of a fake release.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
export LC_ALL=C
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
stage=$root/scripts/release-stage.sh
prune=$root/scripts/release-prune.sh
publish=$root/scripts/release-publish.sh
for s in "$stage" "$prune" "$publish"; do [ -x "$s" ] || die "$s is missing or not executable"; done
[ ! -e "$root/scripts/split-release.sh" ] || die "the split helper must not exist: the zip is published whole"
[ ! -e "$root/scripts/reassemble.sh" ] || die "the reassemble helper must not exist: the zip is published whole"

# Staging: the zip keeps its name, the others carry the date, the checksum file covers what is staged.
make_build() { # <dir> <date> [zip bytes]
    mkdir -p "$1"
    head -c "${3:-3000}" /dev/urandom > "$1/lineage-24.0-$2-UNOFFICIAL-odin2thor.zip"
    printf 'version=%s\n' "$2" > "$1/build-info.txt"
    printf 'img' > "$1/boot.img"
    (cd "$1" && sha256sum -- * > SHA256SUMS)
}
make_build "$tmp/b1" 20261201
"$stage" "$tmp/b1" "$tmp/s1" > /dev/null
want='20261201-SHA256SUMS 20261201-boot.img 20261201-build-info.txt astraloid-24.0-20261201-UNOFFICIAL-odin2thor.zip '
got=$(cd "$tmp/s1" && printf '%s\n' * | sort | tr '\n' ' ')
[ "$got" = "$want" ] || die "staged names: $got"
cmp "$tmp/b1/lineage-24.0-20261201-UNOFFICIAL-odin2thor.zip" "$tmp/s1/astraloid-24.0-20261201-UNOFFICIAL-odin2thor.zip"
(cd "$tmp/s1" && sha256sum --check --strict --quiet 20261201-SHA256SUMS)
expect_failure "non-empty stage" "not empty" "$stage" "$tmp/b1" "$tmp/s1"
printf 'x' >> "$tmp/b1/build-info.txt"
expect_failure "bad source checksum" "source checksums do not match" "$stage" "$tmp/b1" "$tmp/s-bad"
make_build "$tmp/b2" 20261201
printf 'x' > "$tmp/b2/lineage-24.0-20261202-UNOFFICIAL-odin2thor.zip"
(cd "$tmp/b2" && rm SHA256SUMS && sha256sum -- * > SHA256SUMS)
expect_failure "two zips" "several ROM zips" "$stage" "$tmp/b2" "$tmp/s-two"
# A zip of 2 GiB is refused, never split (a sparse file: no disk is used).
make_build "$tmp/b3" 20261201
truncate -s 2147483648 "$tmp/b3/lineage-24.0-20261201-UNOFFICIAL-odin2thor.zip"
(cd "$tmp/b3" && rm SHA256SUMS && sha256sum -- * > SHA256SUMS)
expect_failure "2 GiB zip" "never split" "$stage" "$tmp/b3" "$tmp/s-big"

# Retention on a fake listing: originals are never listed, the 4 newest dates stay.
listing() {
    printf '%s\n' Astraloid.zip notes.txt \
        astraloid-24.0-20260801-UNOFFICIAL-odin2thor.zip 20260801-boot.img 20260801-SHA256SUMS \
        astraloid-24.0-20260901-UNOFFICIAL-odin2thor.zip 20260901-boot.img \
        astraloid-24.0-20261001-UNOFFICIAL-odin2thor.zip \
        astraloid-24.0-20261101-UNOFFICIAL-odin2thor.zip 20261101-boot.img \
        astraloid-24.0-20261201-UNOFFICIAL-odin2thor.zip 20261201-boot.img
}
got=$(listing | "$prune" | sort | tr '\n' ' ')
want='20260801-SHA256SUMS 20260801-boot.img astraloid-24.0-20260801-UNOFFICIAL-odin2thor.zip '
[ "$got" = "$want" ] || die "pruned: $got"
got=$(listing | ASTRALOID_RELEASE_KEEP=2 "$prune" | wc -l)
[ "$got" = 6 ] || die "keep=2 should delete 6 assets, got $got"
[ -z "$(printf '%s\n' Astraloid.zip notes.txt | "$prune")" ] || die "an original asset was listed"
[ -z "$(printf '' | "$prune")" ] || die "an empty release listed assets"
expect_failure "bad keep" "positive integer" env ASTRALOID_RELEASE_KEEP=0 "$prune"

# Publication against a stub curl that keeps the assets of the release in a file.
mkdir "$tmp/bin"
cat > "$tmp/bin/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$GH_LOG"
base=https://api.github.com/repos/AstralEmu/Astraloid
uploads=https://uploads.github.com/repos/AstralEmu/Astraloid
method=GET url=
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    case ${args[i]} in
        -X) method=${args[i + 1]} ;;
        https://*) url=${args[i]} ;;
    esac
done
case "$method $url" in
    "GET $base/releases/tags/$FAKE_TAG") printf '{"id": 1, "tag_name": "%s"}\n' "$FAKE_TAG" ;;
    "GET $base/releases/tags/"*) exit 22 ;;
    "GET $base/releases/1/assets?per_page=100&page="*)
        python3 -I -c 'import json, sys
rows = [line.rstrip("\n").split("\t", 1) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
print(json.dumps([{"id": int(i), "name": n} for i, n in rows]))' "$GH_ASSETS" ;;
    "POST $uploads/releases/1/assets?name="*)
        name=${url##*name=}
        id=$(( $(wc -l < "$GH_ASSETS") + 100 ))
        printf '%s\t%s\n' "$id" "$name" >> "$GH_ASSETS" ;;
    "DELETE $base/releases/assets/"*)
        id=${url##*/}
        awk -F'\t' -v i="$id" '$1 != i' "$GH_ASSETS" > "$GH_ASSETS.new"
        mv "$GH_ASSETS.new" "$GH_ASSETS" ;;
    *) echo "unexpected curl call: $method $url" >&2; exit 2 ;;
esac
SH
chmod +x "$tmp/bin/curl"
export GH_LOG=$tmp/curl.log GH_ASSETS=$tmp/assets FAKE_TAG=v1.0 GH_TOKEN=t GH_REPO=AstralEmu/Astraloid
printf '1\tAstraloid.zip\n2\tnotes.txt\n' > "$GH_ASSETS"
names() { cut -f2 "$GH_ASSETS"; }
publish_date() { # <date>
    make_build "$tmp/p$1" "$1"
    "$stage" "$tmp/p$1" "$tmp/ps$1" > /dev/null
    PATH=$tmp/bin:$PATH "$publish" "$tmp/ps$1" "$FAKE_TAG" > /dev/null
}
for d in 20260801 20260901 20261001 20261101 20261201; do publish_date "$d"; done
grep -qxF 'Astraloid.zip' <<< "$(names)" || die "the original asset was removed"
grep -qxF 'notes.txt' <<< "$(names)" || die "the original notes were removed"
count=$(names | grep -c '^astraloid-.*\.zip$')
[ "$count" = 4 ] || die "expected 4 dated builds, got $count"
if grep -q 20260801 <<< "$(names)"; then die "the oldest build was kept"; fi
grep -qxF '20261201-boot.img' <<< "$(names)" || die "the newest build lost a file"
# Assets are uploaded to uploads.github.com: the same path on api.github.com answers 404
# (run 49118981453).
grep -Eq -- '-X POST .*https://uploads.github.com/repos/AstralEmu/Astraloid/releases/1/assets\?name=' "$GH_LOG" \
    || die "the upload does not go through the release assets API"
if grep -Eq -- '-X POST .*https://api.github.com/repos/AstralEmu/Astraloid/releases/1/assets' "$GH_LOG"; then
    die "the upload goes to the API host, which answers 404"
fi
# The zip is streamed: --data-binary loads it whole into memory and fails on the ROM zip.
grep -Eq -- '--upload-file [^ ]*\.zip .*https://uploads\.github\.com/' "$GH_LOG" \
    || die "the zip is not streamed with --upload-file"
if grep -q -- '--data-binary' "$GH_LOG"; then die "an upload loads its file into memory"; fi
grep -Eq -- '-X DELETE .*https://api.github.com/repos/AstralEmu/Astraloid/releases/assets/' "$GH_LOG" \
    || die "no asset was ever deleted"
if grep -q -- '-X POST https://api.github.com/repos/AstralEmu/Astraloid/releases$' "$GH_LOG"; then
    die "a release was created: it must be edited"
fi
# A rerun of the same date replaces its assets and deletes nothing more.
before=$(names | sort)
rm -rf "$tmp/p20261201" "$tmp/ps20261201"
publish_date 20261201
[ "$before" = "$(names | sort)" ] || die "a rerun changed the asset list"
expect_failure "unknown release" "does not exist" env PATH="$tmp/bin:$PATH" "$publish" "$tmp/ps20261201" v9.9

# The workflow: monthly cron, no split, the helpers, the publication switch.
wf=$root/.github/workflows/build.yml
grep -Fq 'cron: "0 3 1 * *"' "$wf" || die "the build is not scheduled monthly"
if grep -Eq 'split-release|reassemble' "$wf"; then die "the release job splits the zip"; fi
# With no release at all the job creates the channel once; every later build edits it.
grep -Eq -- '-X POST' "$wf" || die "the release job cannot create the first release"
grep -Fq 'api/releases"' "$wf" || die "the first release is not posted to the releases API"
grep -Fq 'ASTRALOID_RELEASE_TAG' "$wf" || die "the first release has no fixed tag"
# The runner has no gh CLI: the release steps go through the REST API with curl.
if grep -Eq -- '(^|[^-[:alnum:]])gh (release|api)' "$wf"; then die "the release job still calls gh"; fi
grep -Fq '/releases/latest' "$wf" || die "the release job does not find the latest release"
grep -Fq 'release_tag' "$wf" || die "a dispatch cannot name its release"
# The job is on by default; the variable set to false is the off switch (owner order).
grep -Fq "ASTRALOID_RELEASE_PUBLISH != 'false'" "$wf" \
    || die "release publication is not on by default"
for want in scripts/release-stage.sh scripts/release-publish.sh ASTRALOID_RELEASE_PUBLISH; do
    grep -Fq "$want" "$wf" || die "the release job does not use $want"
done
echo "release tests passed"
