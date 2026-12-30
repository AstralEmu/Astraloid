#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Release of a build: a new commit gets release v<major>.<minor> with the ROM zip and the flash images, a
# rebuild of the same commit adds its dated zip to it. curl is a stub that keeps a fake repository.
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

# Staging: the ROM zip under the Astraloid version and the five flash images, nothing else.
make_build() { # <dir> <date> [zip bytes]
    mkdir -p "$1"
    head -c "${3:-3000}" /dev/urandom > "$1/astraloid-24.0-$2-UNOFFICIAL-odin2thor.zip"
    printf 'version=%s\n' "$2" > "$1/build-info.txt"
    printf '<manifest/>\n' > "$1/manifest-synced.xml"
    local image
    for image in boot dtbo vbmeta vendor_boot recovery; do printf '%s' "$image" > "$1/$image.img"; done
    (cd "$1" && sha256sum -- * > SHA256SUMS)
}
resum() { (cd "$1" && rm SHA256SUMS && sha256sum -- * > SHA256SUMS); }
make_build "$tmp/b1" 20261201
"$stage" "$tmp/b1" "$tmp/s1" 1.0 > /dev/null
want='astraloid-1.0-20261201-UNOFFICIAL-odin2thor.zip boot.img dtbo.img recovery.img vbmeta.img vendor_boot.img '
got=$(cd "$tmp/s1" && printf '%s\n' * | sort | tr '\n' ' ')
[ "$got" = "$want" ] || die "staged names: $got"
cmp "$tmp/b1/astraloid-24.0-20261201-UNOFFICIAL-odin2thor.zip" "$tmp/s1/astraloid-1.0-20261201-UNOFFICIAL-odin2thor.zip"
for image in boot dtbo vbmeta vendor_boot recovery; do cmp "$tmp/b1/$image.img" "$tmp/s1/$image.img"; done
expect_failure "non-empty stage" "not empty" "$stage" "$tmp/b1" "$tmp/s1" 1.0
expect_failure "bad version" "<major>.<minor>" "$stage" "$tmp/b1" "$tmp/s-ver" 24
printf 'x' >> "$tmp/b1/build-info.txt"
expect_failure "bad source checksum" "source checksums do not match" "$stage" "$tmp/b1" "$tmp/s-bad" 1.0
make_build "$tmp/b2" 20261201
printf 'x' > "$tmp/b2/astraloid-24.0-20261202-UNOFFICIAL-odin2thor.zip"
resum "$tmp/b2"
expect_failure "two zips" "several ROM zips" "$stage" "$tmp/b2" "$tmp/s-two" 1.0
make_build "$tmp/b4" 20261201
rm "$tmp/b4/vbmeta.img"
resum "$tmp/b4"
expect_failure "missing image" "has no vbmeta.img" "$stage" "$tmp/b4" "$tmp/s-img" 1.0
# A zip of 2 GiB is refused, never split (a sparse file: no disk is used).
make_build "$tmp/b3" 20261201
truncate -s 2147483648 "$tmp/b3/astraloid-24.0-20261201-UNOFFICIAL-odin2thor.zip"
resum "$tmp/b3"
expect_failure "2 GiB zip" "never split" "$stage" "$tmp/b3" "$tmp/s-big" 1.0

# Retention on a fake listing: only dated zips are listed; the first and the 4 newest stay.
zip_of() { printf 'astraloid-1.0-%s-UNOFFICIAL-odin2thor.zip' "$1"; }
listing() {
    printf '%s\n' boot.img recovery.img notes.txt
    local d
    for d in 20261201 20260801 20260901 20261001 20261101.12 20261101 20261301; do zip_of "$d"; echo; done
}
got=$(listing | "$prune" | sort | tr '\n' ' ')
[ "$got" = "$(zip_of 20260901) $(zip_of 20261001) " ] || die "pruned: $got"
got=$(listing | ASTRALOID_RELEASE_KEEP=2 "$prune" | wc -l)
[ "$got" = 4 ] || die "keep=2 should delete 4 assets, got $got"
[ -z "$(printf '%s\n' boot.img notes.txt | "$prune")" ] || die "a file of the first build was listed"
[ -z "$(printf '' | "$prune")" ] || die "an empty release listed assets"
expect_failure "bad keep" "positive integer" env ASTRALOID_RELEASE_KEEP=0 "$prune"

# Publication against a stub curl that keeps releases, tags and assets in one JSON file.
mkdir "$tmp/bin"
cat > "$tmp/bin/curl" <<'PY'
#!/usr/bin/env python3
import hashlib, json, os, sys
args = sys.argv[1:]
with open(os.environ["GH_LOG"], "a") as log:
    log.write(" ".join(args) + "\n")
method = args[args.index("-X") + 1]
url = next(a for a in args if a.startswith("https://"))
with open(os.environ["GH_STATE"]) as handle:
    state = json.load(handle)
releases, tags = state["releases"], state["tags"]
api = "https://api.github.com/repos/AstralEmu/Astraloid"
up = "https://uploads.github.com/repos/AstralEmu/Astraloid"
path = url.split("?")[0]
# GH_FLAKY names a file holding how many calls to the tag listing still fail like a dropped network.
flaky = os.environ.get("GH_FLAKY")
if flaky and "/git/matching-refs/" in path and os.path.exists(flaky):
    with open(flaky) as handle:
        left = int(handle.read())
    if left > 0:
        with open(flaky, "w") as handle:
            handle.write(str(left - 1))
        sys.stderr.write("curl: (6) Could not resolve host: api.github.com\n")
        sys.exit(6)


def done(value=None):
    with open(os.environ["GH_STATE"], "w") as handle:
        json.dump(state, handle)
    if value is not None:
        print(json.dumps(value))
    sys.exit(0)


def release(rid):
    return next(r for r in releases if r["id"] == int(rid))


def fresh():
    state["last"] += 1
    return state["last"]


if method == "GET" and path == api + "/releases":
    done([{k: r.get(k) for k in ("id", "tag_name", "draft", "body", "target_commitish")} for r in releases])
if method == "GET" and path.startswith(api + "/git/matching-refs/tags/"):
    prefix = path.rsplit("/", 1)[1]
    done([{"ref": "refs/tags/" + t} for t in tags if t.startswith(prefix)])
if method == "GET" and path.startswith(api + "/git/ref/tags/"):
    done({"object": {"type": "commit", "sha": tags[path.rsplit("/", 1)[1]]}})
if method == "GET" and path.startswith(api + "/releases/tags/"):
    name = path.rsplit("/", 1)[1]
    found = [r for r in releases if r["tag_name"] == name and not r["draft"]]
    if not found:
        sys.exit(22)
    done({"id": found[0]["id"]})
if method == "GET" and path.endswith("/assets"):
    done(release(path.split("/")[-2])["assets"])
if method == "POST" and path == api + "/releases":
    data = json.loads(args[args.index("--data") + 1])
    data.update(id=fresh(), assets=[])
    releases.append(data)
    done({"id": data["id"]})
if method == "PATCH" and path.startswith(api + "/releases/"):
    target = release(path.rsplit("/", 1)[1])
    target.update(json.loads(args[args.index("--data") + 1]))
    tags.setdefault(target["tag_name"], target["target_commitish"])
    done({})
if method == "POST" and path.startswith(up + "/releases/"):
    name = url.split("name=")[1]
    if name == os.environ.get("GH_FAIL_UPLOAD"):
        sys.exit(22)
    target = release(path.split("/")[-2])
    assert name not in [a["name"] for a in target["assets"]], name
    with open(args[args.index("--upload-file") + 1], "rb") as handle:
        digest = hashlib.sha256(handle.read()).hexdigest()
    target["assets"].append({"id": fresh(), "name": name, "digest": "sha256:" + digest})
    done({})
if method == "DELETE" and path.startswith(api + "/releases/assets/"):
    aid = int(path.rsplit("/", 1)[1])
    for r in releases:
        r["assets"] = [a for a in r["assets"] if a["id"] != aid]
    done()
sys.exit("unexpected curl call: %s %s" % (method, url))
PY
chmod +x "$tmp/bin/curl"
export GH_LOG=$tmp/curl.log GH_STATE=$tmp/state.json GH_TOKEN=t GH_REPO=AstralEmu/Astraloid
export ASTRALOID_MAJOR_FILE=$tmp/major
echo 1 > "$ASTRALOID_MAJOR_FILE"
# The channel release of the old rule stays as it is.
printf '%s' '{"last": 10, "tags": {"astraloid": "c0"}, "releases": [{"id": 1, "tag_name": "astraloid",
"draft": false, "assets": [{"id": 2, "name": "20261213-boot.img", "digest": ""}]}]}' > "$GH_STATE"
q() { python3 -I -c 'import json, sys
state = json.load(open(sys.argv[1]))
releases = {r["tag_name"]: r for r in state["releases"]}
print(eval(sys.argv[2]))' "$GH_STATE" "$1"; }
assets() { q "' '.join(sorted(a['name'] for a in releases['$1']['assets']))"; }
digest_of() { q "[a['digest'] for a in releases['$1']['assets'] if a['name'] == '$2']"; }
# The release text is built from the commits: a throwaway repository stands in for ours.
git init -q "$tmp/relrepo"
relcommit() { # <message>: prints the new commit
    echo "$1" >> "$tmp/relrepo/log"
    git -C "$tmp/relrepo" add log
    git -C "$tmp/relrepo" -c user.name=t -c user.email=t@example.invalid commit -q -m "$1"
    git -C "$tmp/relrepo" rev-parse HEAD
}
c1=$(relcommit "first change")
c2=$(relcommit "second change")
publish_in_repo() { ( cd "$tmp/relrepo" && PATH=$tmp/bin:$PATH "$publish" "$@" ); }
n=0
MODE='' TAG='' VERSION='' STAMP='' PREVIOUS=''
run_release() { # <commit> <date> <run number>: what the release job does with a fresh build
    n=$((n + 1))
    make_build "$tmp/p$n" "$2"
    publish_in_repo plan "$1" "$tmp/p$n" "$3" > "$tmp/plan"
    # shellcheck disable=SC1091
    source "$tmp/plan"
    "$stage" "$tmp/p$n" "$tmp/ps$n" "$VERSION" "$STAMP" > /dev/null
    publish_in_repo publish "$tmp/ps$n" "$TAG" "$MODE" "$1" "$PREVIOUS" > /dev/null
}
images='boot.img dtbo.img recovery.img vbmeta.img vendor_boot.img'
run_release "$c1" 20260801 1
[ "$MODE $TAG $VERSION" = "new v1.0 1.0" ] || die "first release: $MODE $TAG $VERSION"
[ "$(assets v1.0)" = "$(zip_of 20260801) $images" ] || die "first release assets: $(assets v1.0)"
[ "$(q "releases['v1.0']['name']")" = 'Astraloid v1.0 (2026-08-01)' ] || die "release title"
[ "$(q "releases['v1.0']['draft'], releases['v1.0']['target_commitish']")" = "(False, '$c1')" ] \
    || die "the release is not published on its commit"
# The release text is the commit subjects since the previous release, then the footer the plan
# reads back; the first release says how many commits it shows.
# The build of $c1 is the first one, so everything reachable from it is shown: one commit here.
[ "$(q "releases['v1.0']['body'].splitlines()[0]")" = "Changes of this first Astraloid release (the last 1 commits):" ] \
    || die "first release text: $(q "releases['v1.0']['body']")"
[[ $(q "releases['v1.0']['body']") == *"* first change"* ]] \
    || die "the commit subjects are missing from the release text: $(q "releases['v1.0']['body']")"
[ "$(q "releases['v1.0']['body'].rstrip().splitlines()[-1]")" = "<!-- astraloid-release commit=$c1 -->" ] \
    || die "the release text carries no machine-readable footer"
# The plan reads the commit back from that footer: a rebuild of the same commit appends, and the
# tag is not resolved through the API at all.
PATH=$tmp/bin:$PATH publish_in_repo plan-version "$c1" > "$tmp/pv"
grep -qx 'MODE=append' "$tmp/pv" || die "the plan did not read the commit from the release text: $(cat "$tmp/pv")"
grep -qx "TAG=v1.0" "$tmp/pv" || die "plan-version tag: $(cat "$tmp/pv")"
grep -qx "PREVIOUS=v1.0" "$tmp/pv" || die "plan-version previous: $(cat "$tmp/pv")"
PATH=$tmp/bin:$PATH publish_in_repo plan-version "$c2" > "$tmp/pv"
grep -qx 'MODE=new' "$tmp/pv" || die "a new commit must open a release: $(cat "$tmp/pv")"
grep -qx "TAG=v1.1" "$tmp/pv" || die "plan-version next tag: $(cat "$tmp/pv")"
# A dropped network on the tag listing is retried a bounded number of times, then reported.
printf 2 > "$tmp/flaky"
GH_FLAKY=$tmp/flaky ASTRALOID_API_RETRY_DELAY=0 publish_in_repo plan-version "$c2" > "$tmp/pv" \
    || die "plan-version died on two network errors instead of retrying"
grep -qx 'TAG=v1.1' "$tmp/pv" || die "plan-version after a retry: $(cat "$tmp/pv")"
printf 99 > "$tmp/flaky"
if GH_FLAKY=$tmp/flaky ASTRALOID_API_ATTEMPTS=3 ASTRALOID_API_RETRY_DELAY=0 publish_in_repo plan-version "$c2" > /dev/null 2>&1; then
    die "plan-version succeeded while the network stayed down"
fi
[ "$(cat "$tmp/flaky")" = 96 ] || die "the retry is not bounded to ASTRALOID_API_ATTEMPTS: $(cat "$tmp/flaky") left of 99"
# The text of a later build is what changed since the release that precedes it, nothing older.
PATH=$tmp/bin:$PATH publish_in_repo describe "$c2" v1.0 > "$tmp/next-body"
grep -qx 'Changes since v1.0:' "$tmp/next-body" || die "the new text has no header: $(cat "$tmp/next-body")"
grep -qx '\* second change' "$tmp/next-body" || die "the new text misses the new commit: $(cat "$tmp/next-body")"
if grep -q 'first change' "$tmp/next-body"; then die "the text repeats an older commit"; fi
[ "$(tail -n 1 "$tmp/next-body")" = "<!-- astraloid-release commit=$c2 -->" ] \
    || die "the new text carries no machine-readable footer: $(cat "$tmp/next-body")"
# Rebuilds of the same commit add their zip only; the first build and 4 newest zips stay.
run=1
for d in 20260901 20261001 20261101 20261201 20261301; do
    run=$((run + 1))
    run_release "$c1" "$d" "$run"
    [ "$MODE $TAG" = "append v1.0" ] || die "rebuild: $MODE $TAG"
done
want="$(zip_of 20260801) $(zip_of 20261001) $(zip_of 20261101) $(zip_of 20261201) $(zip_of 20261301) $images"
[ "$(assets v1.0)" = "$want" ] || die "retention: $(assets v1.0)"
# A rerun of the same job replaces its zip and deletes nothing more.
( cd "$tmp/relrepo" && PATH=$tmp/bin:$PATH "$publish" publish "$tmp/ps$n" v1.0 append "$c1" - ) > /dev/null
[ "$(assets v1.0)" = "$want" ] || die "a rerun changed the asset list"
[ "$(assets astraloid)" = 20261213-boot.img ] || die "the old channel release was touched"
# A new commit opens the next minor; a failed publication stays a draft and is filled again.
if (GH_FAIL_UPLOAD=dtbo.img; export GH_FAIL_UPLOAD; run_release "$c2" 20261302 7) 2> "$tmp/err"; then
    die "a failed upload passed"
fi
grep -q 'cannot upload dtbo.img' "$tmp/err" || die "failed upload: $(cat "$tmp/err")"
[ "$(q "releases['v1.1']['draft']")" = True ] || die "a partial release was published"
n=$((n + 1))
run_release "$c2" 20261302 7
[ "$MODE $TAG" = "new v1.1" ] || die "new commit: $MODE $TAG"
[ "$(q "[r['tag_name'] for r in state['releases']].count('v1.1'), releases['v1.1']['draft']")" = "(1, False)" ] \
    || die "the draft was not reused"
next_zip=astraloid-1.1-20261302-UNOFFICIAL-odin2thor.zip
[ "$(assets v1.1)" = "$next_zip $images" ] || die "v1.1 assets: $(assets v1.1)"
[ "$(assets v1.0)" = "$want" ] || die "a new release changed the previous one"
# A same-day rebuild never replaces the zip of the first build.
first=$(digest_of v1.1 "$next_zip")
run_release "$c2" 20261302 8
[ "$MODE $STAMP" = "append 20261302.8" ] || die "same-day rebuild: $MODE $STAMP"
[ "$(digest_of v1.1 "$next_zip")" = "$first" ] || die "the first zip changed"
[[ $(assets v1.1) == *20261302.8-* ]] || die "the same-day rebuild is missing"
# A draft another run staged for a different commit is never taken over: its assets and
# its text belong to that commit, so a publication of this build under its tag would
# clobber them, add nothing of its own and leave the tag resolving there.
foreign() { # <state file> <argument...>: one publication against its own repository state
    ( cd "$tmp/relrepo" && PATH=$tmp/bin:$PATH GH_LOG="$tmp/foreign.log" GH_STATE="$1" \
        "$publish" "${@:2}" )
}
printf '{"last": 30, "tags": {}, "releases": [{"id": 21, "tag_name": "v1.3", "draft": true,
"target_commitish": "%s", "assets": [{"id": 22, "name": "boot.img", "digest": ""},
{"id": 23, "name": "astraloid-1.3-20261401-UNOFFICIAL-odin2thor.zip", "digest": "sha256:earlier"}],
"body": "theirs <!-- astraloid-release commit=%s -->"}]}' "$c1" "$c1" > "$tmp/foreign.json"
make_build "$tmp/foreign" 20261402
"$stage" "$tmp/foreign" "$tmp/foreign-s" 1.3 > /dev/null
expect_failure "draft of another commit" "not a draft of this commit" \
    foreign "$tmp/foreign.json" publish "$tmp/foreign-s" v1.3 new "$c2" -
grep -q '"boot.img"' "$tmp/foreign.json" || die "the refused draft lost an image"
grep -q 'astraloid-1.3-20261401-UNOFFICIAL-odin2thor.zip' "$tmp/foreign.json" \
    || die "the refused draft lost its zip"
if grep -q 'assets?name=' "$tmp/foreign.log"; then die "the refused draft was uploaded to"; fi
# The same refusal when the draft carries no footer proving it is this commit's, even
# though its target is this one: a publication would silently keep its body.
printf '{"last": 31, "tags": {}, "releases": [{"id": 24, "tag_name": "v1.3", "draft": true,
"target_commitish": "%s", "assets": [{"id": 25, "name": "boot.img", "digest": ""}],
"body": "theirs, without the commit footer"}]}' "$c2" > "$tmp/nofooter.json"
expect_failure "draft without a footer" "not a draft of this commit" \
    foreign "$tmp/nofooter.json" publish "$tmp/foreign-s" v1.3 new "$c2" -
# The same-commit draft itself is still filled again: that is the release-job retry.
printf '{"last": 32, "tags": {}, "releases": [{"id": 26, "tag_name": "v1.3", "draft": true,
"target_commitish": "%s", "assets": [], "body": "ours <!-- astraloid-release commit=%s -->"}]}' "$c2" "$c2" > "$tmp/ours.json"
foreign "$tmp/ours.json" publish "$tmp/foreign-s" v1.3 new "$c2" - > /dev/null
[ "$(GH_STATE="$tmp/ours.json" q "releases['v1.3']['draft'], len(releases['v1.3']['assets'])")" = "(False, 6)" ] \
    || die "the same-commit draft was not filled"
# A new major starts at minor 0.

echo 2 > "$ASTRALOID_MAJOR_FILE"
run_release "$c2" 20261303 9
[ "$MODE $TAG" = "new v2.0" ] || die "new major: $MODE $TAG"
echo zero > "$ASTRALOID_MAJOR_FILE"
expect_failure "bad major" "positive integer" publish_in_repo plan "$c2" "$tmp/p$n" 1
printf '{"last": 0, "tags": {}, "releases": []}' > "$tmp/empty.json"
expect_failure "unknown release" "does not exist" env -C "$tmp/relrepo" PATH="$tmp/bin:$PATH" GH_STATE="$tmp/empty.json" \
    "$publish" publish "$tmp/ps1" v1.0 append "$c1" -
# Assets are uploaded to uploads.github.com: the same path on api.github.com answers 404
# (run 49118981453).
grep -Eq -- '-X POST .*https://uploads.github.com/repos/AstralEmu/Astraloid/releases/[0-9]+/assets\?name=' "$GH_LOG" \
    || die "the upload does not go through the release assets API"
if grep -Eq -- '-X POST .*https://api.github.com/repos/AstralEmu/Astraloid/releases/[0-9]+/assets' "$GH_LOG"; then
    die "the upload goes to the API host, which answers 404"
fi
# The zip is streamed: --data-binary loads it whole into memory and fails on the ROM zip.
grep -Eq -- '--upload-file [^ ]*\.zip .*https://uploads\.github\.com/' "$GH_LOG" \
    || die "the zip is not streamed with --upload-file"
if grep -q -- '--data-binary' "$GH_LOG"; then die "an upload loads its file into memory"; fi
grep -Eq -- '-X DELETE .*https://api.github.com/repos/AstralEmu/Astraloid/releases/assets/' "$GH_LOG" \
    || die "no asset was ever deleted"

# A markdown-only push needs no ROM build; everything else does.
needed=$root/scripts/rom-needed.sh
[ -x "$needed" ] || die "scripts/rom-needed.sh is missing or not executable"
git init -q "$tmp/repo"
commit() { # <file>: prints the new commit
    echo x >> "$tmp/repo/$1"
    git -C "$tmp/repo" add "$1"
    git -C "$tmp/repo" -c user.name=t -c user.email=t@example.invalid commit -q -m "$1"
    git -C "$tmp/repo" rev-parse HEAD
}
base=$(commit code.sh)
doc=$(commit README.md)
code=$(commit code.sh)
needs() { (cd "$tmp/repo" && "$needed" "$@"); }
[ "$(needs push "$base" "$doc")" = rom=false ] || die "a markdown push builds the ROM"
[ "$(needs push "$base" "$code")" = rom=true ] || die "a code push does not build"
[ "$(needs push 0000000000000000000000000000000000000000 "$doc")" = rom=true ] || die "a new branch does not build"
[ "$(needs schedule "" "$doc")" = rom=true ] || die "the schedule does not build"

# The workflow: monthly cron, no split, the helpers, the publication switch.
wf=$root/.github/workflows/build.yml
grep -Fq 'cron: "0 3 1 * *"' "$wf" || die "the build is not scheduled monthly"
if grep -Eq 'split-release|reassemble' "$wf"; then die "the release job splits the zip"; fi
# Releases are created by the publish script, per commit, never by a channel step of the workflow.
if grep -Eq 'ASTRALOID_RELEASE_TAG|release_tag|/releases/latest' "$wf"; then
    die "the release job still extends a channel release"
fi
grep -Fq "release-publish.sh plan \"\$GITHUB_SHA\"" "$wf" || die "the release is not chosen from the built commit"
grep -Fq "release-publish.sh publish release-assets \"\$TAG\" \"\$MODE\" \"\$GITHUB_SHA\"" "$wf" \
    || die "the release job does not publish the planned release"
grep -Fq "(github.event_name == 'push' && github.ref == 'refs/heads/main') ||" "$wf" \
    || die "a push to main does not publish"
grep -Fq "github.event_name == 'schedule' ||" "$wf" \
    || die "the monthly schedule does not publish"
# Release and Pages run for refs/heads/main only (skipped, not failed, on flow, any other ref, and a
# dispatch from another ref); push on main publishes; the monthly build does not run off main.
rel_if=$(awk '/^  release:/{r=1} r&&/^    if:/{f=1} f{print} f&&/\}\}$/{exit}' "$wf")
case $rel_if in
    *"github.ref == 'refs/heads/main'"*) ;;
    *) die "the release job is not gated on refs/heads/main" ;;
esac
case $rel_if in
    *"vars.ASTRALOID_RELEASE_PUBLISH != 'false'"*) ;;
    *) die "the release job lost its publish switch" ;;
esac
# A called run (workflow_call) publishes nothing: it would act in the caller's repository.
case $rel_if in
    *"github.event_name != 'workflow_call'"*) ;;
    *) die "the release job does not refuse a workflow_call" ;;
esac
pages_if=$(awk '/^  pages:/{p=1} p&&/^    if:/{print; exit}' "$wf")
case $pages_if in
    *"github.ref == 'refs/heads/main'"*) ;;
    *) die "the pages job is not gated on refs/heads/main" ;;
esac
case $pages_if in
    *"github.event_name != 'workflow_call'"*) ;;
    *) die "the pages job does not refuse a workflow_call" ;;
esac
rom_if=$(awk '/^  rom:/{r=1} r&&/^    if:/{f=1} f{print} f&&/\}\}$/{exit}' "$wf")
case $rom_if in
    *"github.event_name != 'schedule'"*"github.ref == 'refs/heads/main'"*) ;;
    *) die "the scheduled ROM build is not limited to main" ;;
esac
# A push has no inputs.signing: the build signing defaults to release, and the gate step
# keeps it (tk-376a86: release signing and the key directory only on main and flow).
grep -Fq "REQUESTED_SIGNING: \${{ inputs.signing || 'release' }}" "$wf" \
    || die "a push to main does not sign with the release keys"
grep -Fq "signing_ref_gate \"\$BUILT_REF\" \"\$REQUESTED_SIGNING\"" "$wf" \
    || die "the rom job does not gate the signing mode on the built ref"
grep -Fq "signing_keys_allowed \"\$BUILT_REF\" \\" "$wf" \
    || die "the rom job does not take the key directory off an unallowed ref"
# A test-signed build is never published, and a publication never runs without its ROM build.
grep -Fq "inputs.signing == 'release'" "$wf" || die "a test-signed dispatch could publish"
grep -Fq "grep -qx 'signing=release' dist/build-info.txt" "$wf" \
    || die "the release job does not verify the release signing"
# The release text, the guard against a divergent tag and the feed's inputs.
grep -Fq "scripts/release-publish.sh plan-version \"\$GITHUB_SHA\"" "$wf" \
    || die "the ROM job does not resolve the release version it bakes"
grep -Fq 'ASTRALOID_RELEASE_VERSION=' "$wf" || die "the ROM job passes no release version to the build"
grep -Fq 'release=%s' "$wf" || die "build-info.txt does not record the baked release"
grep -Fq 'the build baked release=' "$wf" || die "the release job does not refuse a tag the build did not bake"
grep -Fq 'release-publish.sh describe' "$wf" || die "the release job builds no release text"
# shellcheck disable=SC2016  # the searched text is literal, never expanded here
grep -Fq '"$RUNNER_TEMP/release-body.md"' "$wf" || die "the release text does not reach the feed and the release"
# shellcheck disable=SC2016  # the searched text is literal, never expanded here
grep -Fq 'publish release-assets "$TAG" "$MODE" "$GITHUB_SHA" "$PREVIOUS"' "$wf" \
    || die "the publication does not get the previous tag"
# shellcheck disable=SC2016  # make syntax, matched literally
grep -Fq 'ro.astraloid.release=$(ASTRALOID_RELEASE_VERSION)' "$root/overlay/product.mk" \
    || die "the product does not carry the Astraloid release version"
grep -Fq 'ASTRALOID_RELEASE_VERSION=' "$root/astraloid" \
    || die "the entry point does not pass the release version into the container"
# The check reads PRODUCT_PRODUCT_PROPERTIES as a word list (soong_ui prints the whole list
# on one line): its behaviour is exercised in tests/test.sh, its wiring is asserted here.
# shellcheck disable=SC2016  # matched literally
grep -Fq 'want=ro.astraloid.release=$2' "$root/scripts/lib.sh" \
    || die "scripts/lib.sh does not look for the baked release version"
# shellcheck disable=SC2016  # matched literally
grep -Fq 'verify_release_property "$product_props" "$ASTRALOID_RELEASE_VERSION"' \
    "$root/scripts/in-container.sh" \
    || die "the build does not verify the baked release version"
grep -Eq '^    needs: rom$' "$wf" || die "the release job does not wait for the ROM build"
grep -Fq 'scripts/rom-needed.sh' "$wf" || die "markdown-only pushes are not detected"
grep -Fq "needs.scope.outputs.rom == 'true'" "$wf" || die "the ROM job ignores the detection"
grep -Fq "needs: [test, lint, scope]" "$wf" || die "the ROM job no longer waits for tests and lint"
[[ $(cat "$root/version-major") =~ ^[1-9][0-9]*$ ]] || die "version-major does not hold a major version"
git -C "$root" ls-files --error-unmatch version-major > /dev/null 2>&1 \
    || die "version-major is not committed: a CI checkout would have no major version"
# The runner has no gh CLI: the release steps go through the REST API with curl.
if grep -Eq -- '(^|[^-[:alnum:]])gh (release|api)' "$wf"; then die "the release job still calls gh"; fi
# The job is on by default; the variable set to false is the off switch (owner order).
grep -Fq "ASTRALOID_RELEASE_PUBLISH != 'false'" "$wf" \
    || die "release publication is not on by default"
for want in scripts/release-stage.sh scripts/release-publish.sh ASTRALOID_RELEASE_PUBLISH; do
    grep -Fq "$want" "$wf" || die "the release job does not use $want"
done

# tk-a1ba70: the published ROM is a user build; local and branch builds and the test-signed
# dispatch stay userdebug (the owner console keeps adb root). The ROM job picks the variant
# with the release job's own condition, verbatim, so the two gates cannot drift apart.
variant=$(awk '/ASTRALOID_VARIANT:/ {print}' "$wf")
[ -n "$variant" ] || die 'the ROM build sets no ASTRALOID_VARIANT'
count=$(awk '/ASTRALOID_VARIANT:/ {++n} END {print n + 0}' "$wf")
[ "$count" = 1 ] || die 'more than one ASTRALOID_VARIANT in build.yml'
vexpr=$(printf '%s\n' "$variant" | sed -e 's/^ *ASTRALOID_VARIANT: *//' -e 's/^[$][{][{]//' -e 's/[}][}][[:space:]]*$//' \
    -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
relif=$(awk '
    /^  release:/ {rel=1; next}
    rel && grab==0 && /^    if: >-$/ {grab=1; next}
    grab && /^      / {sub(/^ +/, ""); line=line (line=="" ? "" : " ") $0; next}
    grab {exit}
    END {print line}' "$wf")
[ -n "$relif" ] || die 'the release job condition was not found'
relcond=$(printf '%s\n' "$relif" | sed -e 's/^[$][{][{]//' -e 's/[}][}][[:space:]]*$//')
vn=$(printf '%s\n' "$vexpr" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -s ' ')
rel=$(printf '%s\n' "$relcond" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -s ' ')
case $vn in *" && 'user' || 'userdebug'") ;; *) die "the published build is not a user build: $vn" ;; esac
case $vn in *"$rel"*) ;; *) die 'the variant gate is not the release job condition' ;; esac
case $vn in *"github.event_name != 'workflow_call'"*) ;; *) die 'a called run would also build user' ;; esac
case $vn in *"vars.ASTRALOID_RELEASE_PUBLISH != 'false'"*) ;; *) die 'the release off switch does not guard the variant' ;; esac
case $vn in *"inputs.signing == 'release'"*) ;; *) die 'a test-signed dispatch would also build user' ;; esac
grep -Fq 'ASTRALOID_VARIANT:-userdebug' "$root/astraloid" || die 'the local default variant left userdebug'
variantline=$(awk '/ASTRALOID_VARIANT:/ {print NR; exit}' "$wf")
relnum=$(awk '/^  release:/ {print NR; exit}' "$wf")
[ -n "$variantline" ] || variantline=0
[ -n "$relnum" ] || relnum=99999
[ "$variantline" -lt "$relnum" ] || die 'the variant is not set in the ROM job before the release job'

echo "release tests passed"
