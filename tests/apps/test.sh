#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Contract tests for the preinstalled app pack (L21): Obtainium is fetched at
# build time and pinned by version and SHA-256, the emulation pack is
# redistributable (Unlicense), Cocoon is not bundled, and the old module's
# installer spoofing is not reproduced.
#
# Run from tests/test.sh or directly.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
apps=$root/overlay/apps
docs=$root/docs/apps.md

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

[ -d "$apps" ] || die "overlay/apps is missing"

# Pins: versioned HTTPS URLs, known versions, 64-hex SHA-256.
pin=$apps/obtainium.pin
[ -f "$pin" ] || die "obtainium.pin is missing"
# shellcheck disable=SC1090
source "$pin"
for var in OBTAINIUM_VERSION OBTAINIUM_ASSET OBTAINIUM_SHA256 OBTAINIUM_URL \
    OBTAINIUM_LICENSE_URL OBTAINIUM_LICENSE_SHA256 \
    PACK_VERSION PACK_ASSET PACK_SHA256 PACK_URL \
    PACK_LICENSE_URL PACK_LICENSE_SHA256; do
    [ -n "${!var:-}" ] || die "obtainium.pin does not define $var"
done
[ "$OBTAINIUM_VERSION" = v1.7.5 ] || die "unexpected Obtainium version: $OBTAINIUM_VERSION"
[ "$OBTAINIUM_ASSET" = app-arm64-v8a-release.apk ] \
    || die "unexpected Obtainium asset: $OBTAINIUM_ASSET"
[ "$PACK_VERSION" = v8.2.0 ] || die "unexpected pack version: $PACK_VERSION"
[ "$PACK_ASSET" = obtainium-emulation-pack-v8.2.0.json ] \
    || die "unexpected pack asset: $PACK_ASSET"
for sha in "$OBTAINIUM_SHA256" "$OBTAINIUM_LICENSE_SHA256" "$PACK_SHA256" "$PACK_LICENSE_SHA256"; do
    [ ${#sha} -eq 64 ] || die "a pinned SHA-256 is not 64 characters: $sha"
    case $sha in *[!0-9a-f]*) die "a pinned SHA-256 is not lowercase hex: $sha" ;; esac
done
for url in "$OBTAINIUM_URL" "$OBTAINIUM_LICENSE_URL" "$PACK_URL" "$PACK_LICENSE_URL"; do
    case $url in https://*) ;; *) die "a pinned URL is not HTTPS: $url" ;; esac
done
case $OBTAINIUM_URL in *"/$OBTAINIUM_VERSION/"*) ;; *) die "the Obtainium URL is not versioned: $OBTAINIUM_URL" ;; esac
case $PACK_URL in *"/$PACK_VERSION/"*) ;; *) die "the pack URL is not versioned: $PACK_URL" ;; esac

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
    'src: "obtainium-source-offer.txt"'; do
    has "$bp" "$want" "Android.bp"
done
has "$bp" 'preprocessed: true' "Android.bp (targetSdk >= 30: Soong refuses a presigned APK without it)"
lacks "$bp" 'certificate:' "Android.bp (a presigned APK must not set a certificate)"
lacks "$bp" 'platform_apis: true' "Android.bp (the app is not a platform app)"
lacks "$bp" 'system_ext_specific: true' "Android.bp (the app is a product app)"
lacks "$bp" 'privileged: true' "Android.bp (the app is unprivileged)"
if grep -Rin -e 'cocoon' "$apps"; then
    die "Cocoon must not be bundled in overlay/apps"
fi

# The old module installed the APK through the Play Store installer; the
# overlay must not contain that command or package name.
if grep -RIn -e 'com.android.vending' -e 'pm install' "$apps"; then
    die "the old installer spoofing must not be reproduced"
fi

# No fetched binary or config is committed.
artifact=$(find "$apps" -type f \( -name '*.apk' -o -name '*.idsig' \
    -o -name '*.dex' -o -name '*.jar' -o -name '*.so' \) -print -quit)
[ -z "$artifact" ] || die "a fetched artifact is committed: $artifact"
for fetched in Obtainium.apk Obtainium-LICENSE.txt \
    obtainium-emulation-pack.json emulation-pack-LICENSE.txt; do
    [ ! -e "$apps/$fetched" ] || die "$fetched must be fetched, not committed"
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
    "\$(call inherit-product, vendor/extra/apps/product.mk)"; do
    has "$frag" "$want" "overlay/apps/product.mk"
done

# GPL source offer: exact tag, exact hash, license name.
offer=$apps/obtainium-source-offer.txt
[ -s "$offer" ] || die "the Obtainium source offer is missing"
for want in \
    'GNU General Public License' \
    'version 3' \
    'https://github.com/ImranR98/Obtainium/tree/v1.7.5' \
    "$OBTAINIUM_SHA256"; do
    has "$offer" "$want" "obtainium-source-offer.txt"
done

# Fetch script: strict HTTPS, retries, hash check, atomic install.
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
    'checksum mismatch'; do
    has "$fetch" "$want" "fetch-apps.sh"
done
lacks "$fetch" 'http://' "fetch-apps.sh (plain HTTP)"

# No host-specific path in the shipped files or the documentation.
if grep -RIn --exclude=test.sh -e '/home/' -e '/tmp/' "$apps" "$root/tests/apps" "$docs"; then
    die "a host-specific path is committed"
fi

# Documentation: versions, hashes, licenses, exclusions and exact hook lines.
[ -f "$docs" ] || die "docs/apps.md is missing"
for want in \
    'Obtainium' 'v1.7.5' "$OBTAINIUM_SHA256" 'GPL-3.0' \
    'https://github.com/ImranR98/Obtainium/tree/v1.7.5' \
    'emulation pack' 'v8.2.0' "$PACK_SHA256" 'Unlicense' \
    'Cocoon' 'not bundled' 'com.android.vending' \
    'bash /astraloid/overlay/apps/fetch-apps.sh /tree/vendor/extra/apps' \
    "\$(call inherit-product, vendor/extra/apps/product.mk)" \
    'tests/apps/test.sh'; do
    has "$docs" "$want" "docs/apps.md"
done

# Fetch logic, with a stub curl and the real sha256sum. The stub records each
# download so idempotence is measured, not assumed.
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
tmp=$(mktemp -d "$TMPDIR/l21-apps-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/fixtures"
printf 'fixture apk\n' > "$tmp/fixtures/Obtainium.apk"
printf '{"apps":[],"settings":{}}\n' > "$tmp/fixtures/pack.json"
printf 'fixture GPL text\n' > "$tmp/fixtures/obtainium-license.txt"
printf 'fixture Unlicense text\n' > "$tmp/fixtures/pack-license.txt"
apk_sha=$(sha256sum "$tmp/fixtures/Obtainium.apk" | awk '{print $1}')
pack_sha=$(sha256sum "$tmp/fixtures/pack.json" | awk '{print $1}')
obt_lic_sha=$(sha256sum "$tmp/fixtures/obtainium-license.txt" | awk '{print $1}')
pack_lic_sha=$(sha256sum "$tmp/fixtures/pack-license.txt" | awk '{print $1}')

cat > "$tmp/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
out=
url=
while [ "$#" -gt 0 ]; do
    case $1 in
        --output|-o) out=$2; shift 2 ;;
        --proto|--proto-redir|--retry|--retry-delay|--max-time) shift 2 ;;
        --tlsv1.2|--fail|--silent|--show-error|--location) shift ;;
        http://*|https://*) url=$1; shift ;;
        *) shift ;;
    esac
done
[ -n "$out" ] && [ -n "$url" ] || exit 2
n=0
[ -f "$FIXTURE_DIR/count" ] && n=$(cat "$FIXTURE_DIR/count")
n=$((n + 1))
printf '%s\n' "$n" > "$FIXTURE_DIR/count"
case $url in
    *LICENSE.txt) cp "$FIXTURE_DIR/obtainium-license.txt" "$out" ;;
    *Obtainium-Emulation-Pack*LICENSE) cp "$FIXTURE_DIR/pack-license.txt" "$out" ;;
    *.json) cp "$FIXTURE_DIR/pack.json" "$out" ;;
    *.apk) cp "$FIXTURE_DIR/Obtainium.apk" "$out" ;;
    *) exit 22 ;;
esac
SH
chmod +x "$tmp/curl"

cat > "$tmp/pin" <<EOF
OBTAINIUM_VERSION=v1.7.5
OBTAINIUM_ASSET=app-arm64-v8a-release.apk
OBTAINIUM_SHA256=$apk_sha
OBTAINIUM_URL=https://example.invalid/Obtainium/v1.7.5/app-arm64-v8a-release.apk
OBTAINIUM_LICENSE_URL=https://example.invalid/Obtainium/v1.7.5/LICENSE.txt
OBTAINIUM_LICENSE_SHA256=$obt_lic_sha
PACK_VERSION=v8.2.0
PACK_ASSET=obtainium-emulation-pack-v8.2.0.json
PACK_SHA256=$pack_sha
PACK_URL=https://example.invalid/Obtainium-Emulation-Pack/v8.2.0/obtainium-emulation-pack-v8.2.0.json
PACK_LICENSE_URL=https://example.invalid/Obtainium-Emulation-Pack/v8.2.0/LICENSE
PACK_LICENSE_SHA256=$pack_lic_sha
EOF

run_fetch() { # <pin> <destination>
    APPS_PIN=$1 CURL="$tmp/curl" FIXTURE_DIR="$tmp/fixtures" bash -c '
        set -euo pipefail
        source "$1"
        fetch_apps "$2"
    ' -- "$fetch" "$2"
}

run_fetch "$tmp/pin" "$tmp/dest"
[ "$(cat "$tmp/fixtures/count")" = 4 ] \
    || die "expected 4 downloads, got $(cat "$tmp/fixtures/count")"
for pair in \
    "Obtainium.apk|$apk_sha" \
    "obtainium-emulation-pack.json|$pack_sha" \
    "Obtainium-LICENSE.txt|$obt_lic_sha" \
    "emulation-pack-LICENSE.txt|$pack_lic_sha"; do
    IFS='|' read -r name want <<< "$pair"
    got=$(sha256sum "$tmp/dest/$name" | awk '{print $1}')
    [ "$got" = "$want" ] || die "$name: expected $want, got $got"
done

before=$(cat "$tmp/fixtures/count")
run_fetch "$tmp/pin" "$tmp/dest"
after=$(cat "$tmp/fixtures/count")
[ "$before" = "$after" ] || die "a second fetch re-downloaded pinned files"

sed 's/^OBTAINIUM_SHA256=.*/OBTAINIUM_SHA256=0000000000000000000000000000000000000000000000000000000000000000/' \
    "$tmp/pin" > "$tmp/pin-bad"
set +e
out=$(run_fetch "$tmp/pin-bad" "$tmp/dest-bad" 2>&1)
rc=$?
set -e
(( rc != 0 )) || die "a checksum mismatch was accepted"
[[ $out == *"checksum mismatch"* ]] || die "the mismatch is not reported: $out"
[ ! -e "$tmp/dest-bad/Obtainium.apk" ] || die "a mismatched APK was installed"
left=$(find "$tmp/dest-bad" -maxdepth 1 -type f -name '*.??????' -print -quit)
[ -z "$left" ] || die "a temporary file was left after a mismatch: $left"

cat > "$tmp/curl-fail" <<'SH'
#!/usr/bin/env bash
exit 7
SH
chmod +x "$tmp/curl-fail"
set +e
out=$(APPS_PIN="$tmp/pin" CURL="$tmp/curl-fail" FIXTURE_DIR="$tmp/fixtures" bash -c '
    set -euo pipefail
    source "$1"
    fetch_apps "$2"
' -- "$fetch" "$tmp/dest-fail" 2>&1)
rc=$?
set -e
(( rc != 0 )) || die "a download failure was ignored"
[[ $out == *"cannot download"* ]] || die "the download failure is not reported: $out"
[ ! -e "$tmp/dest-fail/Obtainium.apk" ] || die "a failed download installed an APK"

# App list: hands the pack to Obtainium as an ordinary app.
importer=$apps/importer
src=$importer/src/org/astraloid/applist
command -v javac >/dev/null || die "a JDK (javac) is required for the app list tests"
javac -d "$tmp/classes" "$src/Plan.java" "$root/tests/apps/PlanTest.java"
java -cp "$tmp/classes" org.astraloid.applist.PlanTest "$pin"

has "$frag" 'AstraloidAppList' "overlay/apps/product.mk"
for unwanted in 'certificate:' 'privileged: true' 'platform_apis: true'; do
    lacks "$importer/Android.bp" "$unwanted" "app list Android.bp (ordinary app)"
done
permissions=$(sed -n 's/.*<uses-permission android:name="android\.permission\.\([A-Z_]*\)".*/\1/p' \
    "$importer/AndroidManifest.xml" | sort | tr '\n' ' ')
[ "$permissions" = 'ACCESS_NETWORK_STATE INTERNET POST_NOTIFICATIONS RECEIVE_BOOT_COMPLETED ' ] \
    || die "unexpected app list permissions: $permissions"
lacks "$importer/AndroidManifest.xml" 'sharedUserId' "app list manifest"
if grep -RInwE 'su|installMethod|installRoot|rootPretend' "$importer"; then
    die "the app list must use no root and set no Obtainium preference"
fi
for module in AstraloidAppList obtainium-emulation-pack obtainium-pack-source \
    default-permissions-astraloid-applist; do
    records=$(python3 -I "$root/scripts/module-info.py" "$root" "$module")
    grep -Fq '/product/' <<< "$records" || die "$module is not installed on product"
done
for resource in obtainium-emulation-pack.json obtainium.pin; do
    has "$importer/res/values/strings.xml" "/product/etc/obtainium/$resource" "app list paths"
done

echo "apps tests passed"
