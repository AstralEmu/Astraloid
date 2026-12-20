#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the preinstalled app pack (L21): Obtainium, its licenses
# and the emulation pack are resolved from the latest upstream release at build
# time, verified against the digest the API publishes, and no version, asset
# name or checksum is maintained by hand. The emulation pack is redistributable
# (Unlicense), Cocoon is not bundled, and the old module's installer spoofing is
# not reproduced.
#
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
apps=$root/overlay/apps
docs=$root/docs/apps.md
inc=$root/scripts/in-container.sh

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }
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

[ -d "$apps" ] || die "overlay/apps is missing"

# Sources: upstream repositories and asset patterns, never a version or hash.
sources=$apps/apps.sources
[ -f "$sources" ] || die "apps.sources is missing"
for var in OBTAINIUM_REPO OBTAINIUM_ASSET_PATTERN OBTAINIUM_LICENSE_PATH \
    PACK_REPO PACK_ASSET_PATTERN PACK_LICENSE_PATH \
    ARGOSY_REPO ARGOSY_ASSET_PATTERN ARGOSY_APP_ID \
    AURORA_STORE_URL AURORA_STORE_APP_ID AURORA_DROID_URL AURORA_DROID_APP_ID \
    MICROG_GMS_URL MICROG_GMS_APP_ID MICROG_COMPANION_URL MICROG_COMPANION_APP_ID \
    SHIZUKU_REPO SHIZUKU_ASSET_PATTERN SHIZUKU_LICENSE_PATH SHIZUKU_NATIVE_LIBS; do
    has "$sources" "$var=" "apps.sources"
done
for absent in '_VERSION=' '_SHA256=' '_ASSET=' 'v1.7.5' 'v8.2.0'; do
    lacks "$sources" "$absent" "apps.sources (hand-maintained pin)"
done
[ ! -e "$apps/obtainium.pin" ] || die "the hand-pinned obtainium.pin must be gone"
[ ! -e "$apps/obtainium-source-offer.txt" ] \
    || die "the source offer is generated at build time, not committed"

# Resolver: GitHub releases API, published digest, checksum-file fallback,
# license verified against the contents API blob hash.
resolver=$apps/resolve-apps.sh
[ -f "$resolver" ] || die "resolve-apps.sh is missing"
bash -n "$resolver" || die "resolve-apps.sh has a syntax error"
[ -x "$resolver" ] || die "resolve-apps.sh is not executable"
for want in \
    'https://api.github.com/repos/$repo/releases/latest' \
    'api.github.com/repos/$repo/contents/' \
    'APPS_ABI' \
    'sha256:' \
    '.sha256' \
    'SHA256SUMS' \
    'git-blob' \
    'publishes no digest'; do
    has "$resolver" "$want" "resolve-apps.sh"
done
lacks "$resolver" 'http://' "resolve-apps.sh (plain HTTP)"

# Fetch script: strict HTTPS, retries, hash check, atomic install, offer.
fetch=$apps/fetch-apps.sh
[ -f "$fetch" ] || die "fetch-apps.sh is missing"
bash -n "$fetch" || die "fetch-apps.sh has a syntax error"
[ -x "$fetch" ] || die "fetch-apps.sh is not executable"
for want in \
    "--proto '=https'" \
    "--proto-redir '=https'" \
    '--tlsv1.2' \
    '--retry 3' \
    'mktemp' \
    'mv -f' \
    'sha256sum' \
    'checksum mismatch' \
    'resolve-apps.sh' \
    'APPS_PIN'; do
    has "$fetch" "$want" "fetch-apps.sh"
done
lacks "$fetch" 'http://' "fetch-apps.sh (plain HTTP)"

# The source offer is a template filled from the resolved pin.
template=$apps/obtainium-source-offer.txt.in
[ -f "$template" ] || die "the source offer template is missing"
for want in '@OBTAINIUM_VERSION@' '@OBTAINIUM_URL@' '@OBTAINIUM_SHA256@' \
    'GNU General Public License' 'version 3'; do
    has "$template" "$want" "obtainium-source-offer.txt.in"
done
lacks "$template" 'v1.7.5' "the source offer template (hand-pinned version)"

# No committed app file may hold a version tag or a 64-hex checksum.
if grep -RInE --exclude=test.sh -e '\bv[0-9]+\.[0-9]+\.[0-9]+' -e '[0-9a-f]{64}' "$apps"; then
    die "a hand-maintained version or checksum is committed in overlay/apps"
fi

# Soong: upstream-presigned product app, unprivileged; fetched files only.
bp=$apps/Android.bp
[ -f "$bp" ] || die "Android.bp is missing"
for want in \
    'name: "Obtainium"' \
    'apk: "Obtainium.apk"' \
    'presigned: true' \
    'dex_preopt:' \
    'enabled: false' \
    'product_specific: true' \
    'name: "obtainium-emulation-pack"' \
    'src: "obtainium-emulation-pack.json"' \
    'filename_from_src: true' \
    'sub_dir: "obtainium"' \
    'name: "Obtainium-LICENSE"' \
    'name: "obtainium-emulation-pack-LICENSE"' \
    'name: "obtainium-source-offer"' \
    'src: "obtainium-source-offer.txt"' \
    'name: "default-permissions-obtainium"' \
    'src: "default-permissions-obtainium.xml"' \
    'sub_dir: "default-permissions"' \
    'name: "obtainium-pack-source"' \
    'src: "resolved.pin"' \
    'filename: "obtainium.pin"' \
    'name: "moe.shizuku.privileged.api"' \
    'apk: "Shizuku.apk"' \
    'filename: "Shizuku.apk"' \
    'skip_preprocessed_apk_checks: true' \
    'name: "shizuku_libadb"' \
    'name: "shizuku_librish"' \
    'name: "shizuku_libshizuku"' \
    'stem: "libadb"' \
    'stem: "librish"' \
    'stem: "libshizuku"' \
    'compile_multilib: "64"' \
    'strip: {' \
    'name: "astraloid-shizuku"' \
    'src: "astraloid-shizuku.sh"' \
    'init_rc: ["astraloid-shizuku.rc"]' \
    'name: "default-permissions-shizuku"' \
    'name: "privapp-permissions-shizuku"' \
    'name: "Shizuku-LICENSE"' \
    'name: "Shizuku-API-LICENSE"' \
    'name: "Shizuku-NOTICE"'; do
    has "$bp" "$want" "Android.bp"
done
has "$bp" 'preprocessed: true' "Android.bp (targetSdk >= 30: Soong refuses a presigned APK without it)"
lacks "$bp" 'src: "obtainium.pin"' "Android.bp (the pin is resolved at build time)"
lacks "$bp" 'certificate:' "Android.bp (a presigned APK must not set a certificate)"
lacks "$bp" 'platform_apis: true' "Android.bp (the app is not a platform app)"
lacks "$bp" 'system_ext_specific: true' "Android.bp (the app is a product app)"
# Only Obtainium is unprivileged: Shizuku's manager must be a privileged app.
# The check reads the Obtainium module block alone, never the whole file.
lacks <(awk '/^android_app_import \{/ { block = "" } { block = block $0 "\n" }
    /^\}/ { if (block ~ /name: "Obtainium"/) printf "%s", block }' "$bp") \
    'privileged: true' "Android.bp (the Obtainium app is unprivileged)"
if grep -Rin -e 'cocoon' "$apps"; then
    die "Cocoon must not be bundled in overlay/apps"
fi

# The old module installed the APK through the Play Store installer with `pm install`:
# the overlay must not contain that command. The Play Store package name appears only
# as the id of the microG Companion entry the owner asked for (tk-fc9de3).
if grep -RIn -e 'pm install' "$apps" ||
    grep -RIn -e 'com.android.vending' "$apps" |
    grep -v ':MICROG_COMPANION_APP_ID=com\.android\.vending$'; then
    die "the old installer spoofing must not be reproduced"
fi

# No fetched binary or generated file is committed.
artifact=$(find "$apps" -type f \( -name '*.apk' -o -name '*.idsig' \
    -o -name '*.dex' -o -name '*.jar' -o -name '*.so' \) -print -quit)
[ -z "$artifact" ] || die "a fetched artifact is committed: $artifact"
for fetched in Obtainium.apk Obtainium-LICENSE.txt \
    obtainium-emulation-pack.json emulation-pack-LICENSE.txt \
    Shizuku.apk Shizuku-LICENSE.txt shizuku-libs \
    resolved.pin obtainium-source-offer.txt; do
    [ ! -e "$apps/$fetched" ] || die "$fetched must be resolved, not committed"
done

# Product fragment.
frag=$apps/product.mk
[ -f "$frag" ] || die "overlay/apps/product.mk is missing"
for want in \
    'PRODUCT_PACKAGES +=' \
    'Obtainium' \
    'obtainium-emulation-pack' \
    'Obtainium-LICENSE' \
    'obtainium-emulation-pack-LICENSE' \
    'obtainium-source-offer' \
    'default-permissions-obtainium' \
    'moe.shizuku.privileged.api' \
    'shizuku_libadb' 'shizuku_librish' 'shizuku_libshizuku' \
    'astraloid-shizuku' 'default-permissions-shizuku' 'privapp-permissions-shizuku' \
    'Shizuku-LICENSE' 'Shizuku-API-LICENSE' 'Shizuku-NOTICE' \
    'AstraloidShizukuTile' \
    "\$(call inherit-product, vendor/extra/apps/product.mk)"; do
    has "$frag" "$want" "overlay/apps/product.mk"
done

# Build hook: the target ABI comes from the build, the fetch runs after breakfast.
has "$inc" 'get_build_var TARGET_CPU_ABI' "scripts/in-container.sh (ABI resolved from the build)"
has "$inc" 'fetch-apps.sh /tree/vendor/extra/apps' "scripts/in-container.sh (fetch hook)"

# No host-specific path in the shipped files or the documentation.
if grep -RIn --exclude=test.sh -e '/home/' -e '/tmp/' "$apps" "$root/tests/apps" "$docs"; then
    die "a host-specific path is committed"
fi

# Documentation: rolling resolution, offline path, licenses, exclusions.
[ -f "$docs" ] || die "docs/apps.md is missing"
for want in \
    'latest release' 'apps.sources' 'resolve-apps.sh' 'resolved.pin' \
    'APPS_PIN' 'digest' 'TARGET_CPU_ABI' 'checksum file' \
    'GPL-3.0' 'Unlicense' 'Cocoon' 'not bundled' 'com.android.vending' \
    'bash /astraloid/overlay/apps/fetch-apps.sh /tree/vendor/extra/apps' \
    "\$(call inherit-product, vendor/extra/apps/product.mk)" \
    'tests/apps/test.sh'; do
    has "$docs" "$want" "docs/apps.md"
done
has "$docs" 'Superseded content (2026-12-11, tk-3efbeb)' \
    "docs/apps.md (the historical pins are labelled)"

# Resolver and fetch logic, with a stub curl and the real sha256sum. The stub
# records API calls and downloads separately, so idempotence and the offline
# pin path are measured, not assumed.
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
tmp=$(mktemp -d "$TMPDIR/l21-apps-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

fixtures=$tmp/fixtures
mkdir -p "$fixtures"
printf 'fixture apk\n' > "$fixtures/Obtainium.apk"
printf '{"apps":[{"id":"org.example.app"}],"settings":{}}\n' > "$fixtures/pack.json"
printf 'fixture GPL text\n' > "$fixtures/obtainium-license.txt"
printf 'fixture Unlicense text\n' > "$fixtures/pack-license.txt"
printf 'fixture Apache text\n' > "$fixtures/shizuku-license.txt"
# The Shizuku APK is a zip whose libraries sit under lib/<abi>/, as upstream ships them.
python3 -I - "$fixtures/Shizuku.apk" <<'PY'
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1], "w") as archive:
    for lib in ("libadb.so", "librish.so", "libshizuku.so"):
        archive.writestr("lib/arm64-v8a/" + lib, b"\x7fELF fixture " + lib.encode())
    archive.writestr("classes.dex", b"dex fixture")
PY
apk_sha=$(sha256sum "$fixtures/Obtainium.apk" | awk '{print $1}')
shizuku_sha=$(sha256sum "$fixtures/Shizuku.apk" | awk '{print $1}')
pack_sha=$(sha256sum "$fixtures/pack.json" | awk '{print $1}')
printf '%s\n' "$apk_sha" > "$fixtures/apk.sha256"

tag=v9.9.9
pack_tag=v8.8.8
arm_asset=app-arm64-v8a-release.apk
x86_asset=app-x86_64-release.apk
pack_asset=obtainium-emulation-pack-$pack_tag.json
shizuku_tag=v9.9.9-thedjchi
shizuku_asset=shizuku-$shizuku_tag.apk
zero_sha=0000000000000000000000000000000000000000000000000000000000000000

write_release() { # <out> <repo> <tag> <asset1> <sha1|-> <asset2> <sha2|-> <checksum|->
    python3 - "$@" <<'PY'
import json
import sys

out, repo, tag, a1, s1, a2, s2, cs = sys.argv[1:9]


def asset(name, sha):
    return {
        "name": name,
        "browser_download_url":
            "https://github.com/%s/releases/download/%s/%s" % (repo, tag, name),
        "digest": None if sha == "-" else "sha256:" + sha,
    }


assets = [asset(a1, s1), asset(a2, s2)]
if cs != "-":
    assets.append({
        "name": cs,
        "browser_download_url":
            "https://github.com/%s/releases/download/%s/%s" % (repo, tag, cs),
        "digest": "sha256:" + "0" * 64,
    })
json.dump({"tag_name": tag, "assets": assets}, open(out, "w", encoding="utf-8"))
PY
}

write_contents() { # <out> <repo> <tag> <fixture> <path> [bad]
    python3 - "$@" <<'PY'
import base64
import hashlib
import json
import sys

out, repo, tag, fixture, path = sys.argv[1:6]
bad = len(sys.argv) > 6 and sys.argv[6] == "bad"
with open(fixture, "rb") as handle:
    data = handle.read()
blob = "0" * 40 if bad else hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
json.dump({
    "encoding": "base64",
    "size": len(data),
    "sha": blob,
    "content": str(base64.b64encode(data), "ascii"),
    "download_url": "https://raw.githubusercontent.com/%s/%s/%s" % (repo, tag, path),
}, open(out, "w", encoding="utf-8"))
PY
}

cat > "$tmp/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
out=/dev/stdout
url=
headers_to=
write_out=
if_none_match=
printf '%s\n' "$*" >> "$FIXTURE_DIR/argv.log"
while [ "$#" -gt 0 ]; do
    case $1 in
        --output|-o) out=$2; shift 2 ;;
        --dump-header) headers_to=$2; shift 2 ;;
        --write-out) write_out=$2; shift 2 ;;
        --header) [[ $2 != If-None-Match:* ]] || if_none_match=${2#If-None-Match: }; shift 2 ;;
        --config) cat -- "$2" >> "$FIXTURE_DIR/config.log"; shift 2 ;;
        --proto|--proto-redir|--retry|--retry-delay|--max-time) shift 2 ;;
        --tlsv1.2|--fail|--silent|--show-error|--location) shift ;;
        http://*|https://*) url=$1; shift ;;
        *) shift ;;
    esac
done
[ -n "$url" ] || exit 2
bump() {
    local file=$FIXTURE_DIR/$1 n=0
    [ -f "$file" ] && n=$(cat "$file")
    printf '%s\n' "$((n + 1))" > "$file"
}
# An API answer carries the ETag of the fixture, when it has one, and answers 304 to a request
# that sends that ETag back.
api_answer() { # <fixture file>
    local code=200
    : > "${headers_to:-/dev/null}"
    if [ -f "$FIXTURE_DIR/etag" ]; then
        printf 'HTTP/2 200\r\nETag: %s\r\n\r\n' "$(cat "$FIXTURE_DIR/etag")" > "${headers_to:-/dev/null}"
        [ "$if_none_match" != "$(cat "$FIXTURE_DIR/etag")" ] || code=304
    fi
    if [ "$code" = 200 ]; then cp "$1" "$out"; else : > "$out"; bump api304; fi
    case $write_out in *http_code*) printf '%s' "$code" ;; esac
}
case $url in
    https://api.github.com/repos/*/releases/latest)
        bump api
        repo=${url#https://api.github.com/repos/}
        repo=${repo%/releases/latest}
        api_answer "$FIXTURE_DIR/release-${repo//\//-}.json" ;;
    https://api.github.com/repos/*/contents/*)
        bump api
        repo=${url#https://api.github.com/repos/}
        repo=${repo%%/contents/*}
        api_answer "$FIXTURE_DIR/contents-${repo//\//-}.json" ;;
    *Shizuku*LICENSE*)
        bump download
        cp "$FIXTURE_DIR/shizuku-license.txt" "$out" ;;
    *shizuku-*.apk)
        bump download
        cp "$FIXTURE_DIR/Shizuku.apk" "$out" ;;
    *Obtainium-Emulation-Pack*LICENSE*)
        bump download
        cp "$FIXTURE_DIR/pack-license.txt" "$out" ;;
    *Obtainium*LICENSE*)
        bump download
        cp "$FIXTURE_DIR/obtainium-license.txt" "$out" ;;
    *app-arm64-v8a-release.apk.sha256|*app-x86_64-release.apk.sha256)
        bump download
        cp "$FIXTURE_DIR/apk.sha256" "$out" ;;
    *app-arm64-v8a-release.apk|*app-x86_64-release.apk)
        bump download
        cp "$FIXTURE_DIR/Obtainium.apk" "$out" ;;
    *obtainium-emulation-pack-*.json)
        bump download
        cp "$FIXTURE_DIR/pack.json" "$out" ;;
    *) exit 22 ;;
esac
SH
chmod +x "$tmp/curl"

cat > "$tmp/curl-fail" <<'SH'
#!/usr/bin/env bash
exit 7
SH
chmod +x "$tmp/curl-fail"

# The API answers and the downloads are cached in a directory of the test, never in the user's.
# A runner's own token is not sent to the stub: the token tests set theirs.
cache=$tmp/cache
export APPS_CACHE_DIR=$cache
unset GITHUB_TOKEN GH_TOKEN

run_resolver() { # <out> [abi]
    local out=$1 abi=${2-arm64-v8a}
    APPS_SOURCES=$sources CURL=$tmp/curl FIXTURE_DIR=$fixtures APPS_ABI=$abi \
        bash "$resolver" "$out"
}

run_fetch() { # <pin> <destination>
    APPS_PIN=$1 CURL=$tmp/curl FIXTURE_DIR=$fixtures APPS_ABI=arm64-v8a \
        bash "$fetch" "$2"
}

# Every scenario starts with no counter, no logged request and an empty cache.
reset_counts() {
    rm -rf "$fixtures/api" "$fixtures/api304" "$fixtures/download" "$fixtures/etag" \
        "$fixtures/argv.log" "$fixtures/config.log" "$cache"
}
count() { cat "$fixtures/$1" 2>/dev/null || echo 0; }

write_release "$fixtures/release-ImranR98-Obtainium.json" ImranR98/Obtainium \
    "$tag" "$arm_asset" "$apk_sha" "$x86_asset" "$apk_sha" -
write_release "$fixtures/release-RJNY-Obtainium-Emulation-Pack.json" \
    RJNY/Obtainium-Emulation-Pack "$pack_tag" "$pack_asset" "$pack_sha" \
    obtainium-emulation-pack-v0.0.0.json "$pack_sha" -
write_release "$fixtures/release-thedjchi-Shizuku.json" thedjchi/Shizuku \
    "$shizuku_tag" "$shizuku_asset" "$shizuku_sha" shizuku-debug.apk - -
write_contents "$fixtures/contents-thedjchi-Shizuku.json" thedjchi/Shizuku \
    "$shizuku_tag" "$fixtures/shizuku-license.txt" LICENSE
argosy_tag=v7.7.7
argosy_asset=argosy-$argosy_tag.apk
argosy_sha=$(printf 'argosy fixture' | sha256sum | awk '{print $1}')
write_release "$fixtures/release-rommapp-argosy-launcher.json" rommapp/argosy-launcher \
    "$argosy_tag" "$argosy_asset" "$argosy_sha" "argosy-$argosy_tag-arm64.apk" "$argosy_sha" -
write_contents "$fixtures/contents-ImranR98-Obtainium.json" ImranR98/Obtainium \
    "$tag" "$fixtures/obtainium-license.txt" LICENSE.txt
write_contents "$fixtures/contents-RJNY-Obtainium-Emulation-Pack.json" \
    RJNY/Obtainium-Emulation-Pack "$pack_tag" "$fixtures/pack-license.txt" LICENSE

# Nominal resolution: latest tag, derived asset name, published digest.
reset_counts
if ! run_resolver "$tmp/pin" > "$tmp/resolve.log" 2>&1; then
    cat "$tmp/resolve.log" >&2
    die "the resolver failed"
fi
# shellcheck disable=SC1090
source "$tmp/pin"
[ "$OBTAINIUM_VERSION" = "$tag" ] || die "wrong Obtainium tag: $OBTAINIUM_VERSION"
[ "$OBTAINIUM_ASSET" = "$arm_asset" ] || die "wrong Obtainium asset: $OBTAINIUM_ASSET"
[ "$OBTAINIUM_SHA256" = "$apk_sha" ] || die "wrong Obtainium digest: $OBTAINIUM_SHA256"
[ "$OBTAINIUM_URL" = "https://github.com/ImranR98/Obtainium/releases/download/$tag/$arm_asset" ] \
    || die "wrong Obtainium URL: $OBTAINIUM_URL"
[ "$PACK_VERSION" = "$pack_tag" ] || die "wrong pack tag: $PACK_VERSION"
[ "$PACK_ASSET" = "$pack_asset" ] || die "wrong pack asset: $PACK_ASSET"
[ "$PACK_SHA256" = "$pack_sha" ] || die "wrong pack digest: $PACK_SHA256"
for var in OBTAINIUM_LICENSE_URL OBTAINIUM_LICENSE_SHA256 PACK_LICENSE_URL \
    PACK_LICENSE_SHA256 SHIZUKU_LICENSE_URL SHIZUKU_LICENSE_SHA256; do
    [ -n "${!var:-}" ] || die "the resolved pin does not define $var"
done
has "$tmp/resolve.log" \
    "resolved ImranR98/Obtainium $tag: $arm_asset sha256:$apk_sha" \
    "the build log (resolved version and digest)"
has "$tmp/resolve.log" \
    "resolved RJNY/Obtainium-Emulation-Pack $pack_tag: $pack_asset sha256:$pack_sha" \
    "the build log (resolved pack version and digest)"
# Shizuku: the fork's release, its universal asset name derived from the tag,
# and the published digest.
[ "$SHIZUKU_VERSION" = "$shizuku_tag" ] || die "wrong Shizuku tag: $SHIZUKU_VERSION"
[ "$SHIZUKU_ASSET" = "$shizuku_asset" ] || die "wrong Shizuku asset: $SHIZUKU_ASSET"
[ "$SHIZUKU_SHA256" = "$shizuku_sha" ] || die "wrong Shizuku digest: $SHIZUKU_SHA256"
[ "$SHIZUKU_URL" = "https://github.com/thedjchi/Shizuku/releases/download/$shizuku_tag/$shizuku_asset" ] \
    || die "wrong Shizuku URL: $SHIZUKU_URL"
has "$tmp/resolve.log" \
    "resolved thedjchi/Shizuku $shizuku_tag: $shizuku_asset sha256:$shizuku_sha" \
    "the build log (resolved Shizuku version and digest)"
# The listed RomM launcher: latest release and published digest, no license, no download.
[ "$ARGOSY_VERSION" = "$argosy_tag" ] || die "wrong Argosy tag: $ARGOSY_VERSION"
[ "$ARGOSY_ASSET" = "$argosy_asset" ] || die "wrong Argosy asset: $ARGOSY_ASSET"
[ "$ARGOSY_SHA256" = "$argosy_sha" ] || die "wrong Argosy digest: $ARGOSY_SHA256"
[ -z "${ARGOSY_LICENSE_URL:-}" ] || die "Argosy is not redistributed: no license is resolved"
has "$tmp/resolve.log" \
    "resolved rommapp/argosy-launcher $argosy_tag: $argosy_asset sha256:$argosy_sha" \
    "the build log (resolved Argosy version and digest)"

# The ABI is an input of the build, never a name written in the repository.
run_resolver "$tmp/pin-x86" x86_64 > /dev/null
[ "$(sed -n 's/^OBTAINIUM_ASSET=//p' "$tmp/pin-x86")" = "$x86_asset" ] \
    || die "the x86_64 asset was not derived from APPS_ABI"
expect_failure "missing ABI" "APPS_ABI" \
    env APPS_SOURCES="$sources" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" APPS_ABI= \
    bash "$resolver" "$tmp/pin-noabi"
expect_failure "API failure" "cannot resolve the latest release" \
    env APPS_SOURCES="$sources" CURL="$tmp/curl-fail" FIXTURE_DIR="$fixtures" \
    APPS_ABI=arm64-v8a bash "$resolver" "$tmp/pin-noapi"

# Fetch with the resolved pin: four downloads, hashes checked, offer rendered.
reset_counts
run_fetch "$tmp/pin" "$tmp/dest" > "$tmp/fetch.log" 2>&1
[ "$(count download)" = 6 ] || die "expected 6 downloads, got $(count download)"
for pair in \
    "Obtainium.apk|$apk_sha" \
    "obtainium-emulation-pack.json|$pack_sha" \
    "Obtainium-LICENSE.txt|$(sha256sum "$fixtures/obtainium-license.txt" | awk '{print $1}')" \
    "emulation-pack-LICENSE.txt|$(sha256sum "$fixtures/pack-license.txt" | awk '{print $1}')" \
    "Shizuku.apk|$shizuku_sha" \
    "Shizuku-LICENSE.txt|$(sha256sum "$fixtures/shizuku-license.txt" | awk '{print $1}')"; do
    IFS='|' read -r name want <<< "$pair"
    got=$(sha256sum "$tmp/dest/$name" | awk '{print $1}')
    [ "$got" = "$want" ] || die "$name: expected $want, got $got"
done
# The three server libraries are extracted from the verified APK for the target
# ABI, with fixed names the init script and the Soong modules rely on.
for lib in libadb.so librish.so libshizuku.so; do
    [ -f "$tmp/dest/shizuku-libs/$lib" ] || die "the fetch did not extract $lib"
done
[ "$(find "$tmp/dest/shizuku-libs" -type f | wc -l)" = 3 ] \
    || die "the fetch extracted more than the three server libraries"
has "$tmp/fetch.log" "resolved: Shizuku $shizuku_tag sha256:$shizuku_sha" \
    "the fetch log (resolved Shizuku version and digest)"
[ -f "$tmp/dest/apps/org.example.app.json" ] || die "the fetch did not split the pack per app"
argosy_entry=$tmp/dest/apps/com.nendo.argosy.json
[ -f "$argosy_entry" ] || die "the fetch did not list Argosy"
has "$argosy_entry" '"url": "https://github.com/rommapp/argosy-launcher"' "the Argosy entry"
has "$argosy_entry" '"categories": ["Frontend"]' "the Argosy entry"
for pair in com.aurora.store:AuroraStore com.aurora.adroid:auroradroid; do
    aurora_entry=$tmp/dest/apps/${pair%:*}.json
    [ -f "$aurora_entry" ] || die "the fetch did not list ${pair%:*}"
    has "$aurora_entry" "\"url\": \"https://gitlab.com/AuroraOSS/${pair#*:}\"" "the ${pair%:*} entry"
    has "$aurora_entry" '"overrideSource": "GitLab"' "the ${pair%:*} entry"
    has "$aurora_entry" '"categories": ["Utilities"]' "the ${pair%:*} entry"
done
for id in com.google.android.gms com.android.vending; do
    microg_entry=$tmp/dest/apps/$id.json
    [ -f "$microg_entry" ] || die "the fetch did not list $id"
    has "$microg_entry" '"url": "https://github.com/microg/GmsCore"' "the $id entry"
    has "$microg_entry" 'Do not install if Google apps were added by hand.' "the $id entry"
done
has "$tmp/dest/apps/com.android.vending.json" '\"versionDetection\": false' \
    "the companion entry (version tracked by release tag)"
offer=$tmp/dest/obtainium-source-offer.txt
[ -s "$offer" ] || die "the source offer was not generated"
for want in "$tag" "https://github.com/ImranR98/Obtainium/tree/$tag" \
    "$OBTAINIUM_URL" "$apk_sha"; do
    has "$offer" "$want" "the generated source offer"
done
# Idempotence and the offline path: a second fetch with the resolved pin reads
# no API and re-downloads nothing.
before=$(count download)
api_before=$(count api)
run_fetch "$tmp/pin" "$tmp/dest" > /dev/null
[ "$(count download)" = "$before" ] || die "a second fetch re-downloaded pinned files"
[ "$(count api)" = "$api_before" ] || die "a pinned fetch called the API"

# Default fetch: it resolves first, without APPS_PIN.
reset_counts
APPS_SOURCES=$sources CURL=$tmp/curl FIXTURE_DIR=$fixtures APPS_ABI=arm64-v8a \
    bash "$fetch" "$tmp/dest-auto" > /dev/null
[ "$(count api)" -ge 4 ] || die "the default fetch did not resolve the releases"
[ -f "$tmp/dest-auto/resolved.pin" ] || die "the default fetch wrote no resolved.pin"

# A build from an earlier pin records it for Soong, as a resolving build does.
APPS_PIN=$tmp/dest-auto/resolved.pin CURL=$tmp/curl FIXTURE_DIR=$fixtures \
    APPS_ABI=arm64-v8a bash "$fetch" "$tmp/dest-pinned" > /dev/null
cmp "$tmp/dest-auto/resolved.pin" "$tmp/dest-pinned/resolved.pin" \
    || die "a fetch from APPS_PIN wrote no resolved.pin"

# Rate limit of the API. Without an ETag from the server every call is a full answer.
reset_counts
run_resolver "$tmp/pin-r1" > /dev/null
calls=$(count api)
[ "$calls" -ge 4 ] || die "the resolver made $calls API calls"
[ "$(count api304)" = 0 ] || die "a 304 answer without any stored ETag"
[ ! -e "$fixtures/config.log" ] || die "an Authorization header was sent without a token"
# With an ETag the stored answer is revalidated: same request, 304, same pin.
reset_counts
printf '"etag-v1"' > "$fixtures/etag"
run_resolver "$tmp/pin-e1" > /dev/null
[ "$(count api304)" = 0 ] || die "the first run had a stored answer"
if grep -q 'If-None-Match' "$fixtures/argv.log"; then die "the first run sent If-None-Match"; fi
run_resolver "$tmp/pin-e2" > "$tmp/resolve-304.log"
[ "$(count api304)" = "$calls" ] || die "expected $calls 304 answers, got $(count api304)"
grep -Fq 'not modified (cached)' "$tmp/resolve-304.log" || die "the 304 answer was not logged"
grep -Fq 'If-None-Match: "etag-v1"' "$fixtures/argv.log" || die "the stored ETag was not sent"
cmp "$tmp/pin-e1" "$tmp/pin-e2" || die "a 304 answer changed the pin"
# A new ETag is a full answer again, and the new ETag is stored.
printf '"etag-v2"' > "$fixtures/etag"
before=$(count api304)
run_resolver "$tmp/pin-e3" > /dev/null
[ "$(count api304)" = "$before" ] || die "a changed ETag was answered 304"
run_resolver "$tmp/pin-e4" > /dev/null
grep -Fq 'If-None-Match: "etag-v2"' "$fixtures/argv.log" || die "the new ETag was not stored"
# A cache entry without its ETag is never used: the call is unconditional.
rm "$cache"/api/*.etag
: > "$fixtures/argv.log"
run_resolver "$tmp/pin-e5" > /dev/null
if grep -q 'If-None-Match' "$fixtures/argv.log"; then die "If-None-Match sent without a stored ETag"; fi
# The token reaches curl through a configuration file, never on the command line; GITHUB_TOKEN
# wins over GH_TOKEN; a token that would break the configuration file is refused.
reset_counts
GITHUB_TOKEN=token-from-github run_resolver "$tmp/pin-t1" > /dev/null
grep -Fqx 'header = "Authorization: Bearer token-from-github"' "$fixtures/config.log" \
    || die "the token was not sent"
if grep -Fq token-from "$fixtures/argv.log"; then die "the token is on a command line"; fi
reset_counts
GH_TOKEN=token-from-gh run_resolver "$tmp/pin-t2" > /dev/null
grep -Fq 'Bearer token-from-gh' "$fixtures/config.log" || die "GH_TOKEN was not used"
reset_counts
GITHUB_TOKEN=token-from-github GH_TOKEN=token-from-gh run_resolver "$tmp/pin-t3" > /dev/null
if grep -Fq token-from-gh "$fixtures/config.log"; then die "GH_TOKEN won over GITHUB_TOKEN"; fi
expect_failure "token with a quote" "the GitHub token holds" \
    env GITHUB_TOKEN='bad"token' APPS_SOURCES="$sources" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    APPS_ABI=arm64-v8a bash "$resolver" "$tmp/pin-t4"
# Downloads are cached under their digest: an unchanged source is not downloaded again, and
# a damaged cache entry is not trusted.
reset_counts
run_fetch "$tmp/pin" "$tmp/dest-c1" > /dev/null
[ "$(count download)" = 6 ] || die "the first fetch made $(count download) downloads"
run_fetch "$tmp/pin" "$tmp/dest-c2" > "$tmp/fetch-cache.log"
[ "$(count download)" = 6 ] || die "the cache did not stop the downloads: $(count download)"
grep -Fq 'restored from the download cache' "$tmp/fetch-cache.log" || die "the cache hit was not logged"
cmp "$tmp/dest-c1/Obtainium.apk" "$tmp/dest-c2/Obtainium.apk" || die "the cached APK differs"
[ -f "$cache/downloads/$apk_sha" ] || die "the cache is not keyed by the digest"
printf 'damaged' > "$cache/downloads/$apk_sha"
run_fetch "$tmp/pin" "$tmp/dest-c3" > /dev/null
[ "$(count download)" = 7 ] || die "a damaged cache entry was not downloaded again"
[ "$(sha256sum < "$cache/downloads/$apk_sha" | awk '{print $1}')" = "$apk_sha" ] \
    || die "the damaged cache entry was not replaced"
reset_counts

# A checksum mismatch is fatal and leaves no file behind.
sed "s/^OBTAINIUM_SHA256=.*/OBTAINIUM_SHA256=$zero_sha/" "$tmp/pin" > "$tmp/pin-bad"
expect_failure "checksum mismatch" "checksum mismatch" \
    env APPS_PIN="$tmp/pin-bad" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    bash "$fetch" "$tmp/dest-bad"
[ ! -e "$tmp/dest-bad/Obtainium.apk" ] || die "a mismatched APK was installed"
left=$(find "$tmp/dest-bad" -maxdepth 1 -type f -name '*.??????' -print -quit)
[ -z "$left" ] || die "a temporary file was left after a mismatch: $left"

expect_failure "download failure" "cannot download" \
    env APPS_PIN="$tmp/pin" CURL="$tmp/curl-fail" FIXTURE_DIR="$fixtures" \
    bash "$fetch" "$tmp/dest-fail"
[ ! -e "$tmp/dest-fail/Obtainium.apk" ] || die "a failed download installed an APK"
# The resolver refuses a download URL carrying a control character or a shell
# metacharacter: the pin line is sourced unquoted by fetch-apps.sh, so no such
# character may survive into the pin. The refused pin is never written.
cp "$fixtures/release-ImranR98-Obtainium.json" "$tmp/obtainium-keep.json"
poison_url() { # <tail appended to the still-valid download URL>
    python3 - "$fixtures/release-ImranR98-Obtainium.json" "$tag" "$arm_asset" "$apk_sha" "$1" <<'PY'
import json
import sys

out, tagr, asset, sha, tail = sys.argv[1:6]
url = "https://github.com/ImranR98/Obtainium/releases/download/%s/%s%s" % (tagr, asset, tail)
json.dump({"tag_name": tagr, "assets": [
    {"name": asset, "browser_download_url": url, "digest": "sha256:" + sha}
]}, open(out, "w", encoding="utf-8"))
PY
}
poison_url $'\n;injected'
expect_failure "URL with a control character" "must not have" run_resolver "$tmp/pin-url-nl"
[ ! -e "$tmp/pin-url-nl" ] || die "the refused URL was written to the pin"
poison_url ';injected'
expect_failure "URL with a shell metacharacter" "must not have" run_resolver "$tmp/pin-url-semi"
[ ! -e "$tmp/pin-url-semi" ] || die "the refused URL was written to the pin"
cp "$tmp/obtainium-keep.json" "$fixtures/release-ImranR98-Obtainium.json"
# A reused pin whose URL could become a command is refused before anything is downloaded.
grep -v '^OBTAINIUM_URL=' "$tmp/pin" > "$tmp/pin-evil"
printf 'OBTAINIUM_URL=https://github.com/ImranR98/Obtainium/releases/download/%s/%s\\;injected\n' "$tag" "$arm_asset" >> "$tmp/pin-evil"
expect_failure "metacharacters in a pin URL" "must not have" \
    env APPS_PIN="$tmp/pin-evil" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    bash "$fetch" "$tmp/dest-evil"
[ ! -e "$tmp/dest-evil/Obtainium.apk" ] || die "a poisoned pin installed an APK"
# No digest: the release's checksum file is used and verified.
write_release "$fixtures/release-ImranR98-Obtainium.json" ImranR98/Obtainium \
    "$tag" "$arm_asset" - "$x86_asset" - "$arm_asset.sha256"
reset_counts
run_resolver "$tmp/pin-checksum" > /dev/null
[ "$(sed -n 's/^OBTAINIUM_SHA256=//p' "$tmp/pin-checksum")" = "$apk_sha" ] \
    || die "the checksum file was not used"
run_fetch "$tmp/pin-checksum" "$tmp/dest-checksum" > /dev/null
[ "$(count download)" = 7 ] || die "expected 7 downloads (checksum file included)"

printf 'not-a-hash\n' > "$fixtures/apk.sha256"
expect_failure "malformed checksum file" "no SHA-256" \
    env APPS_SOURCES="$sources" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    APPS_ABI=arm64-v8a bash "$resolver" "$tmp/pin-badsum"

printf '%s\n' "$zero_sha" > "$fixtures/apk.sha256"
run_resolver "$tmp/pin-wrongsum" > /dev/null
expect_failure "wrong checksum file" "checksum mismatch" \
    env APPS_PIN="$tmp/pin-wrongsum" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    bash "$fetch" "$tmp/dest-wrongsum"

# A Shizuku APK that carries no library for the target ABI, or misses one of the
# three the server loads, stops the build instead of shipping a server that
# cannot start. The fixture is rewritten and its digest written into the pin.
cp "$fixtures/Shizuku.apk" "$tmp/Shizuku.apk"
rewrite_shizuku_apk() { # <member>...
    python3 -I - "$fixtures/Shizuku.apk" "$@" <<'PY'
import sys
import zipfile

out, *members = sys.argv[1:]
with zipfile.ZipFile(out, "w") as archive:
    for member in members:
        archive.writestr(member, b"\x7fELF fixture")
PY
}
pin_with_shizuku_sha() { # <out>
    local sha
    sha=$(sha256sum "$fixtures/Shizuku.apk" | awk '{print $1}')
    sed "s/^SHIZUKU_SHA256=.*/SHIZUKU_SHA256=$sha/" "$tmp/pin" > "$1"
}
rewrite_shizuku_apk lib/x86_64/libadb.so lib/x86_64/librish.so lib/x86_64/libshizuku.so
pin_with_shizuku_sha "$tmp/pin-noabi-libs"
expect_failure "Shizuku libraries for another ABI" \
    "no native library for ABI arm64-v8a" \
    env APPS_PIN="$tmp/pin-noabi-libs" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    APPS_ABI=arm64-v8a bash "$fetch" "$tmp/dest-noabi-libs"
rewrite_shizuku_apk lib/arm64-v8a/libadb.so lib/arm64-v8a/librish.so
pin_with_shizuku_sha "$tmp/pin-missing-lib"
expect_failure "Shizuku library missing from the APK" \
    "does not ship libshizuku.so for ABI arm64-v8a" \
    env APPS_PIN="$tmp/pin-missing-lib" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    APPS_ABI=arm64-v8a bash "$fetch" "$tmp/dest-missing-lib"
cp "$tmp/Shizuku.apk" "$fixtures/Shizuku.apk"

# No digest and no checksum file: the resolver refuses instead of trusting it.
write_release "$fixtures/release-ImranR98-Obtainium.json" ImranR98/Obtainium \
    "$tag" "$arm_asset" - "$x86_asset" - -
expect_failure "no published digest" "publishes no digest" \
    env APPS_SOURCES="$sources" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    APPS_ABI=arm64-v8a bash "$resolver" "$tmp/pin-nodigest"

# A license whose content does not match the published blob hash is refused.
write_release "$fixtures/release-ImranR98-Obtainium.json" ImranR98/Obtainium \
    "$tag" "$arm_asset" "$apk_sha" "$x86_asset" "$apk_sha" -
write_contents "$fixtures/contents-ImranR98-Obtainium.json" ImranR98/Obtainium \
    "$tag" "$fixtures/obtainium-license.txt" LICENSE.txt bad
expect_failure "license blob mismatch" "license blob mismatch" \
    env APPS_SOURCES="$sources" CURL="$tmp/curl" FIXTURE_DIR="$fixtures" \
    APPS_ABI=arm64-v8a bash "$resolver" "$tmp/pin-badlicense"

# The helper app that once imported the pack is gone: the boot script replaces it.
lacks "$frag" 'AstraloidAppList' "overlay/apps/product.mk (replaced by astraloid-applist)"
[ ! -e "$apps/importer" ] || die "overlay/apps/importer must not exist"
records=$(python3 -I "$root/scripts/module-info.py" "$root" obtainium-emulation-pack)
grep -Fq '/product/' <<< "$records" || die "obtainium-emulation-pack is not installed on product"

# Boot script filling Obtainium's list, run against a fake storage.
applist=$apps/applist
has "$frag" 'astraloid-applist' "overlay/apps/product.mk"
has "$frag" 'vendor/extra/apps/apps/*.json' "overlay/apps/product.mk"
has "$apps/fetch-apps.sh" 'split-pack.py' "fetch-apps.sh"
for want in 'user media_rw' 'group media_rw ext_data_rw package_info' 'capabilities CHOWN' \
    'on property:sys.boot_completed=1 && property:sys.user.0.ce_available=true'; do
    has "$applist/astraloid-applist.rc" "$want" "astraloid-applist.rc"
done
[ ! -e "$root/overlay/sepolicy/astraloid_applist.te" ] \
    || die "the app domain is declared once, by the build patch"
lacks "$root/overlay/sepolicy/file_contexts" 'astraloid_applist_exec' \
    "file_contexts (the domain moved to the platform private policy)"

# The neverallow exemption is the one build patch of the app-data route. The
# type lives in the platform private policy: a system_ext type cannot be named
# by the platform policy (ROM run 49000728453), and a new public attribute fails
# se_freeze_test (ROM run 49014954662).
patch=$apps/sepolicy/domain-applist.patch
[ -f "$patch" ] || die "the app-data neverallow patch is missing"
[ "$(grep -c '^+  -astraloid_obtainium_prefs$' "$patch")" = 8 ] \
    || die "the neverallow patch must exempt astraloid_obtainium_prefs in all eight app-data rules"
if grep -q '^+  -astraloid_applist_trusted$' "$patch"; then
    die "the neverallow patch must not add a public attribute"
fi
if grep -q '^+  -mlstrustedsubject$' "$patch"; then
    die "the neverallow patch must not exempt the whole mlstrustedsubject class"
fi
has "$root/scripts/lib.sh" 'overlay/apps/sepolicy/domain-applist.patch' "scripts/lib.sh"
has "$root/scripts/lib.sh" 'clean -q -f -- private/astraloid_applist.te' \
    "scripts/lib.sh (the created policy file is removed)"
has "$root/scripts/lib.sh" 'private/astraloid_obtainium_prefs.te' \
    "scripts/lib.sh (the created prefs policy file is removed)"
# plat_file_contexts_data_test runs checkfc -t over private/file_contexts and
# contexts/file_contexts_test_data: each file_contexts line needs its test entry,
# or the ROM build fails (ROM run 49040989135). The two executables therefore
# have their lines in both files, and the sync restore covers the test data file.
for exe in astraloid-applist astraloid-obtainium-prefs; do
    case $exe in
        astraloid-applist) exec_type=astraloid_applist_exec ;;
        *) exec_type=astraloid_obtainium_prefs_exec ;;
    esac
    [ "$(grep -c "^+/system_ext/bin/$exe u:object_r:${exec_type}:s0\$" "$patch")" = 1 ] \
        || die "the neverallow patch must label /system_ext/bin/$exe in private/file_contexts"
    [ "$(grep -c "^+/system_ext/bin/$exe *${exec_type}\$" "$patch")" = 1 ] \
        || die "the neverallow patch must add /system_ext/bin/$exe to contexts/file_contexts_test_data"
done

awk '/checkout -q -- private\/domain\.te/{p=1} p{print} /contexts\/file_contexts_test_data/{if(p) exit}' \
    "$root/scripts/lib.sh" | grep -q 'contexts/file_contexts_test_data' \
    || die "scripts/lib.sh must restore contexts/file_contexts_test_data"
# A build that ran an older revision of the patch left public/attributes modified in
# the persistent runner tree; ROM run 49026611165 then failed se_freeze_test on that
# leftover alone. The restore must put the public API back too, on a real repository.
awk '/checkout -q -- private\/domain\.te/{p=1} p{print} /public\/attributes/{if(p) exit}' \
    "$root/scripts/lib.sh" | grep -q 'public/attributes' \
    || die "scripts/lib.sh must restore public/attributes (leftover of an older patch)"
restored=$tmp/restore-sepolicy
mkdir -p "$restored/system/sepolicy/private" "$restored/system/sepolicy/public" \
    "$restored/system/sepolicy/contexts"
for f in private/domain.te private/mlstrustedsubject.te private/file_contexts \
    contexts/file_contexts_test_data; do
    printf 'upstream\n' > "$restored/system/sepolicy/$f"
done
printf 'upstream\n' > "$restored/system/sepolicy/public/attributes"
git -C "$restored/system/sepolicy" init -q
git -C "$restored/system/sepolicy" add .
git -C "$restored/system/sepolicy" -c user.name=t -c user.email=t@localhost commit -qm upstream
# The patch creates this file untracked, as it does in the real tree.
printf 'created\n' > "$restored/system/sepolicy/private/astraloid_applist.te"
printf 'created\n' > "$restored/system/sepolicy/private/astraloid_obtainium_prefs.te"
printf 'leftover attribute\n' > "$restored/system/sepolicy/public/attributes"
printf 'leftover entry\n' > "$restored/system/sepolicy/contexts/file_contexts_test_data"
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    restore_appdata_neverallows "$restored"
) || die "restore_appdata_neverallows failed"
[ "$(cat "$restored/system/sepolicy/public/attributes")" = upstream ] \
    || die "restore_appdata_neverallows left public/attributes modified"
[ "$(cat "$restored/system/sepolicy/contexts/file_contexts_test_data")" = upstream ] \
    || die "restore_appdata_neverallows left the file_contexts test data modified"
[ ! -e "$restored/system/sepolicy/private/astraloid_applist.te" ] \
    || die "restore_appdata_neverallows left the created private policy file"
[ ! -e "$restored/system/sepolicy/private/astraloid_obtainium_prefs.te" ] \
    || die "restore_appdata_neverallows left the created prefs policy file"
has "$inc" 'patch_appdata_neverallows /astraloid /tree' "scripts/in-container.sh (build)"
has "$inc" 'restore_appdata_neverallows /tree' "scripts/in-container.sh (sync)"

# The patch is a build input: prove it applies to the upstream policy blocks
# before the ROM build (CI run 48985349244 failed three hours in on a
# hand-written patch whose last line had no final newline). The fixtures are the
# exact upstream excerpts of the synced Lineage tree: private/domain.te lines
# 1764-1883, private/mlstrustedsubject.te, the end of private/file_contexts, and
# public/attributes around 'attribute mlstrustedsubject;'. A changed hunk or a
# truncated file fails here.
fixture=$root/tests/apps/fixtures/domain-te-neverallows.te
[ -f "$fixture" ] || die "the neverallow patch fixture is missing"
fixture_appdata=$root/tests/apps/fixtures/mlstrustedsubject-te-neverallows.te
[ -f "$fixture_appdata" ] || die "the mlstrustedsubject fixture is missing"
fixture_contexts=$root/tests/apps/fixtures/private-file-contexts
[ -f "$fixture_contexts" ] || die "the file_contexts fixture is missing"
fixture_attributes=$root/tests/apps/fixtures/public-attributes
[ -f "$fixture_attributes" ] || die "the public attributes fixture is missing"
fixture_data=$root/tests/apps/fixtures/file-contexts-test-data
[ -f "$fixture_data" ] || die "the file_contexts test data fixture is missing"
sepolicy=$tmp/sepolicy-fixture
make_sepolicy_fixture() {
    rm -rf "$sepolicy"
    mkdir -p "$sepolicy/private" "$sepolicy/public" "$sepolicy/contexts"
    cp "$fixture" "$sepolicy/private/domain.te"
    cp "$fixture_appdata" "$sepolicy/private/mlstrustedsubject.te"
    cp "$fixture_contexts" "$sepolicy/private/file_contexts"
    cp "$fixture_attributes" "$sepolicy/public/attributes"
    cp "$fixture_data" "$sepolicy/contexts/file_contexts_test_data"
    git -C "$sepolicy" init -q
}
make_sepolicy_fixture
git -C "$sepolicy" apply "$patch" || die "the neverallow patch does not apply to the upstream fixtures"
[ "$(grep -c '^  -astraloid_obtainium_prefs$' "$sepolicy/private/domain.te")" = 5 ] \
    || die "the neverallow patch did not exempt the type in all five domain.te rules"
[ "$(grep -c '^  -astraloid_obtainium_prefs$' "$sepolicy/private/mlstrustedsubject.te")" = 3 ] \
    || die "the neverallow patch did not exempt the type in all three mlstrustedsubject.te rules"
cmp "$fixture_attributes" "$sepolicy/public/attributes" \
    || die "the neverallow patch must not change the public API"
has "$sepolicy/private/file_contexts" \
    '/system_ext/bin/astraloid-applist u:object_r:astraloid_applist_exec:s0' \
    "private/file_contexts (app list)"
has "$sepolicy/private/file_contexts" \
    '/system_ext/bin/astraloid-obtainium-prefs u:object_r:astraloid_obtainium_prefs_exec:s0' \
    "private/file_contexts (prefs helper)"
has "$sepolicy/contexts/file_contexts_test_data" \
    '/system_ext/bin/astraloid-applist                                 astraloid_applist_exec' \
    "contexts/file_contexts_test_data (app list)"
has "$sepolicy/contexts/file_contexts_test_data" \
    '/system_ext/bin/astraloid-obtainium-prefs                         astraloid_obtainium_prefs_exec' \
    "contexts/file_contexts_test_data (prefs helper)"
te=$sepolicy/private/astraloid_applist.te
[ -f "$te" ] || die "the neverallow patch did not create private/astraloid_applist.te"
if grep -Ev '^#' "$te" | grep -Eq 'permissive|dac_override|astraloid_applist_trusted'; then
    die "the app domain must not be permissive, bypass DAC or need a public attribute"
fi
has "$te" 'type astraloid_applist, domain, coredomain;' "astraloid_applist.te (domain)"
has "$te" 'type astraloid_applist_exec, exec_type, file_type, system_file_type;' \
    "astraloid_applist.te (exec type)"
has "$te" 'allow astraloid_applist media_rw_data_file:file create_file_perms;' \
    "astraloid_applist.te (media storage)"
has "$te" 'allow astraloid_applist self:capability chown;' "astraloid_applist.te (hand-over)"
lacks "$te" 'mlstrustedsubject' "astraloid_applist.te (no MLS trust: the prefs domain keeps it)"
lacks "$te" 'app_data_file' "astraloid_applist.te (no private-data write: the prefs domain keeps it)"
prefs=$sepolicy/private/astraloid_obtainium_prefs.te
[ -f "$prefs" ] || die "the neverallow patch did not create private/astraloid_obtainium_prefs.te"
if grep -Ev '^#' "$prefs" | grep -Eq 'permissive|dac_override'; then
    die "the prefs domain must not be permissive or bypass DAC"
fi
has "$prefs" 'type astraloid_obtainium_prefs, domain, coredomain;' "astraloid_obtainium_prefs.te (domain)"
has "$prefs" 'type astraloid_obtainium_prefs_exec, exec_type, file_type, system_file_type;' \
    "astraloid_obtainium_prefs.te (exec type)"
has "$prefs" 'typeattribute astraloid_obtainium_prefs mlstrustedsubject;' "astraloid_obtainium_prefs.te (MLS)"
has "$prefs" 'allow astraloid_obtainium_prefs self:process setfscreate;' "astraloid_obtainium_prefs.te (creation context)"
has "$prefs" 'allow astraloid_obtainium_prefs self:capability { setuid setgid };' "astraloid_obtainium_prefs.te (UID drop)"
has "$prefs" 'allow astraloid_obtainium_prefs app_data_file:dir create_dir_perms;' "astraloid_obtainium_prefs.te (app data dir)"
has "$prefs" 'allow astraloid_obtainium_prefs app_data_file:file {' "astraloid_obtainium_prefs.te (app data file)"
lacks "$prefs" 'relabelto' "astraloid_obtainium_prefs.te (fscreate only, no relabel)"
# A patch without its final newline is corrupt: the check must refuse it.
printf '%s' "$(cat "$patch")" > "$tmp/truncated.patch"
make_sepolicy_fixture
if git -C "$sepolicy" apply --check "$tmp/truncated.patch" >/dev/null 2>&1; then
    die "a truncated neverallow patch was accepted"
fi
# The synced tree, when this host has one, is the real target of the build. A
# copy of the five files the patch touches receives it, then the tree's own
# checkfc replays plat_file_contexts_data_test on file_contexts and its test
# data: an entry without its test line fails there (ROM run 49040989135).
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
if [ -e "$tree/system/sepolicy/.git" ]; then
    git -C "$tree/system/sepolicy" apply --check "$patch" \
        || die "the neverallow patch no longer applies to the synced tree: update overlay/apps/sepolicy/domain-applist.patch"
    checkfc=$tree/out/host/linux-x86/bin/checkfc
    if [ -x "$checkfc" ]; then
        treecheck=$tmp/sepolicy-tree
        mkdir -p "$treecheck/private" "$treecheck/public" "$treecheck/contexts"
        for f in private/domain.te private/mlstrustedsubject.te private/file_contexts \
            public/attributes contexts/file_contexts_test_data; do
            git -C "$tree/system/sepolicy" show "HEAD:$f" > "$treecheck/$f"
        done
        git -C "$treecheck" init -q
        git -C "$treecheck" apply "$patch" \
            || die "the neverallow patch does not apply to the synced tree files"
        "$checkfc" -t "$treecheck/private/file_contexts" \
            "$treecheck/contexts/file_contexts_test_data" \
            || die "checkfc -t fails on the patched file_contexts and test data"
    fi
fi

# Obtainium preferences: the template, the helper and its boot service.
prefs=$apps/prefs
has "$frag" 'obtainium-prefs' "overlay/apps/product.mk"
has "$frag" 'astraloid-obtainium-prefs' "overlay/apps/product.mk"

# Config packs (tk-99f2e6): the mirror list is data installed by the product and
# read by Thor Assistant; one "<owner/repo>" line per mirror and nothing else: no
# pack id, asset name, URL, version or checksum (a pack is a release asset named
# <package id>.zip, detected for each installed app).
has "$frag" 'config-packs-sources' "overlay/apps/product.mk"
has "$bp" 'name: "config-packs-sources"' "Android.bp (config pack sources)"
has "$bp" 'sub_dir: "astraloid"' "Android.bp (config pack sources path)"
[ -f "$apps/config-packs.sources" ] || die "config-packs.sources is missing"
python3 - "$apps/config-packs.sources" <<'PY'
import re
import sys

lines = [l.strip() for l in open(sys.argv[1], encoding="utf-8")]
mirrors = [l for l in lines if l and not l.startswith("#")]
if not mirrors:
    raise SystemExit("config-packs.sources names no mirror")
for line in mirrors:
    if len(line.split()) != 1:
        raise SystemExit("not a lone <owner/repo>, a pack id or an asset name is listed: " + line)
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*", line):
        raise SystemExit("bad repository: " + line)
    if "://" in line or ".zip" in line:
        raise SystemExit("a URL or an asset has no place in the sources file: " + line)
PY
for want in 'user media_rw' 'group media_rw package_info' 'capabilities SETUID SETGID' \
    '/product/etc/obtainium/obtainium-prefs.xml' 'dev.imranr.obtainium' \
    'start astraloid-obtainium-prefs'; do
    has "$prefs/astraloid-obtainium-prefs.rc" "$want" "astraloid-obtainium-prefs.rc"
done
for want in 'flutter.categories' 'name="flutter.groupBy">category' \
    'name="flutter.updateInterval" value="1440"' 'name="flutter.welcomeShown" value="true"' \
    'name="flutter.firstRun" value="false"' 'name="flutter.googleVerificationWarningShown"'; do
    has "$prefs/obtainium-prefs.xml" "$want" "obtainium-prefs.xml"
done
# Silent installs through the preinstalled Shizuku service, declared as the Play Store.
has "$prefs/obtainium-prefs.xml" '<string name="flutter.installMethod">shizuku</string>' \
    "obtainium-prefs.xml (Shizuku installer)"
has "$prefs/obtainium-prefs.xml" '<boolean name="flutter.shizukuPretendToBeGooglePlay" value="true" />' \
    "obtainium-prefs.xml (installer identity)"
lacks "$prefs/obtainium-prefs.xml" 'rootPretendToBeGooglePlay' "obtainium-prefs.xml (no root on this ROM)"
has "$prefs/obtainium-prefs.c" 'packages.list' "obtainium-prefs.c (UID from the package list)"
has "$prefs/obtainium-prefs.c" 'getfilecon' "obtainium-prefs.c (data directory context)"
has "$prefs/obtainium-prefs.c" 'setfscreatecon' "obtainium-prefs.c (creation context)"
has "$prefs/obtainium-prefs.c" 'setresuid' "obtainium-prefs.c (UID drop)"
has "$prefs/obtainium-prefs.c" 'setresgid' "obtainium-prefs.c (GID drop)"
lacks "$prefs/obtainium-prefs.c" '/data/user/0' "obtainium-prefs.c (data dir from packages.list)"
lacks "$prefs/obtainium-prefs.c" 'dac_override' "obtainium-prefs.c (no DAC bypass)"

# The merge is the same code on the host and on the device.
cc=${CC:-cc}
"$cc" -std=c11 -O2 -Wall -Wextra -Werror -I "$prefs" -fsyntax-only \
    "$prefs/obtainium-prefs.c" || die "the prefs helper does not compile on the host"
"$cc" -std=c11 -O2 -Wall -Wextra -Werror -DASTRALOID_ANDROID=1 -fsyntax-only \
    -I "$prefs" -I "$root/tests/apps/stub" "$prefs/obtainium-prefs.c" \
    || die "the prefs helper does not compile for the device"
"$cc" -std=c11 -O2 -Wall -Wextra -Werror -I "$prefs" \
    "$prefs/prefs-merge.c" "$root/tests/apps/test_prefs_merge.c" -o "$tmp/test_prefs_merge" \
    || die "cannot build the prefs merge test"
"$tmp/test_prefs_merge" || die "the prefs merge test failed"
fake=$tmp/applist
mkdir -p "$fake/bin" "$fake/source" "$fake/data"
# The test user cannot give files away: record the requests instead.
printf '#!/bin/sh\necho "$@" >> "%s"\n' "$fake/chown.log" > "$fake/bin/chown"
chmod +x "$fake/bin/chown"
printf '{"id":"a"}\n' > "$fake/source/a.json"
printf '{"id":"b"}\n' > "$fake/source/b.json"
printf 'other 10001 0\ndev.imranr.obtainium 10123 0\n' > "$fake/packages.list"
run_applist() {
    PATH=$fake/bin:$PATH APPLIST_SOURCE=$fake/source APPLIST_DATA_ROOT=$fake/data \
        APPLIST_PACKAGES=$fake/packages.list sh "$applist/astraloid-applist.sh"
}
list=$fake/data/dev.imranr.obtainium/files/app_data
run_applist
cmp "$fake/source/a.json" "$list/a.json" || die "first boot: a.json not seeded"
cmp "$fake/source/b.json" "$list/b.json" || die "first boot: b.json not seeded"
[ "$(stat -c %a "$list")" = 2770 ] || die "wrong app_data mode"
[ "$(stat -c %a "$list/a.json")" = 660 ] || die "wrong entry mode"
grep -q "^10123:$(stat -c %g "$fake/data") " "$fake/chown.log" || die "entries not handed to Obtainium"
rm "$list/a.json"
printf 'edited by the user\n' > "$list/b.json"
printf '{"id":"c"}\n' > "$fake/source/c.json"
run_applist
[ ! -e "$list/a.json" ] || die "an app removed by the user came back"
[ "$(cat "$list/b.json")" = 'edited by the user' ] || die "a user entry was overwritten"
[ -f "$list/c.json" ] || die "a new app of a newer ROM was not added"
rm -r "$fake/data/dev.imranr.obtainium"
printf 'other 10001 0\n' > "$fake/packages.list"
run_applist
[ ! -e "$fake/data/dev.imranr.obtainium" ] || die "seeded for an uninstalled Obtainium"
printf 'dev.imranr.obtainium 10123 0\n' > "$fake/packages.list"
rm "$fake/source/"*.json
expect_failure "no app entry" "no app entry" run_applist

# Android/data appears late (vold mounts the emulated volume after the trigger):
# the script waits for it; a stub sleep creates it, so the test sleeps for nothing.
printf '{"id":"a"}\n' > "$fake/source/a.json"
rm -r "$fake/data"
printf '#!/bin/sh\nmkdir -p "%s"\n' "$fake/data" > "$fake/bin/sleep"
chmod +x "$fake/bin/sleep"
run_applist
[ -f "$list/a.json" ] || die "the script did not wait for Android/data"
rm -r "$fake/data" "$fake/bin/sleep"
printf '#!/bin/sh\n:\n' > "$fake/bin/sleep"
chmod +x "$fake/bin/sleep"
expect_failure "storage never mounted" "is missing after 2s" env APPLIST_WAIT=2 \
    PATH="$fake/bin:$PATH" APPLIST_SOURCE="$fake/source" APPLIST_DATA_ROOT="$fake/data" \
    APPLIST_PACKAGES="$fake/packages.list" sh "$applist/astraloid-applist.sh"

# A symlink in any component the script copies through is refused: it would redirect the
# seeded files, written by a process that can chown, to a place the link's owner chose.
printf '{"id":"a"}\n' > "$fake/source/a.json"
app=$fake/data/dev.imranr.obtainium
for link in "$app" "$app/files" "$app/files/app_data"; do
    rm -rf "$fake/data" "$fake/elsewhere"
    mkdir -p "$fake/elsewhere" "$(dirname "$link")"
    ln -s "$fake/elsewhere" "$link"
    expect_failure "symlink at ${link#"$fake/data/"}" "symlink" run_applist
    [ -z "$(ls -A "$fake/elsewhere")" ] || die "files written through the symlink at $link"
done
# The entry and its temporary name are links too.
for name in a.json .a.json.part; do
    rm -rf "$fake/data" "$fake/elsewhere"
    mkdir -p "$fake/elsewhere" "$list"
    ln -s "$fake/elsewhere/target" "$list/$name"
    expect_failure "symlink as $name" "symlink" run_applist
    [ ! -e "$fake/elsewhere/target" ] || die "$name was written through a symlink"
done
# The directories above the data root are copied through too: a link there
# redirects every write below it, and the wait loop follows it.
rm -rf "$fake/data" "$fake/elsewhere" "$fake/root"
mkdir -p "$fake/elsewhere/data/dev.imranr.obtainium/files/app_data" "$fake/root"
ln -s "$fake/elsewhere" "$fake/root/hop"
expect_failure "symlink above the data root" "symlink" \
    env PATH="$fake/bin:$PATH" APPLIST_SOURCE="$fake/source" \
    APPLIST_DATA_ROOT="$fake/root/hop/data" APPLIST_PACKAGES="$fake/packages.list" \
    sh "$applist/astraloid-applist.sh"
[ ! -e "$fake/elsewhere/data/dev.imranr.obtainium/files/app_data/a.json" ] \
    || die "files written through a symlink above the data root"

echo "apps tests passed"
