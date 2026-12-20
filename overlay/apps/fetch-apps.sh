#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Fetch the latest Obtainium APK, its GPL-3.0 license, the optional Obtainium
# emulation pack (Unlicense), both license texts, the GPL source offer and the
# Shizuku (Apache-2.0) APK, its license and its three server libraries into a
# build directory.
#
# No version or checksum is committed: resolve-apps.sh asks the GitHub releases
# API for the latest release of each source declared in apps.sources, derives
# the asset name, verifies the digest the API publishes (or a checksum asset of
# the release) and writes resolved.pin beside the downloads. This script then
# downloads every artifact and checks its SHA-256 before moving it into place.
#
# Usage: fetch-apps.sh <destination-directory>
# The build hook calls it after apply_overlay, before Soong runs:
#   bash /astraloid/overlay/apps/fetch-apps.sh /tree/vendor/extra/apps
#
# Environment:
#   APPS_PIN      use an already resolved pin and skip the API (reproducible or
#                 offline rebuilds with cached downloads)
#   APPS_SOURCES  sources file (default: apps.sources next to this script)
#   APPS_ABI      target ABI for {abi} in an asset pattern (TARGET_CPU_ABI)
#   APPS_CACHE_DIR  download cache, shared with resolve-apps.sh (default:
#                 $XDG_CACHE_HOME/astraloid/apps, else $HOME/.cache/astraloid/apps; none
#                 when neither is set). Files are stored under their SHA-256 and checked
#                 again on every use, so an unchanged source is never downloaded twice.
#   CURL          curl binary (default: curl); tests override it with a stub.

CURL=${CURL:-curl}

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

cache_dir=${APPS_CACHE_DIR:-}
if [ -z "$cache_dir" ] && [ -n "${XDG_CACHE_HOME:-${HOME:-}}" ]; then
    cache_dir=${XDG_CACHE_HOME:-$HOME/.cache}/astraloid/apps
fi

sha256_of() { # <file>
    sha256sum -- "$1" | awk '{print $1}'
}

verify_sha256() { # <file> <expected> <label>
    local file=$1 expected=$2 label=$3 actual
    if ! actual=$(sha256_of "$file"); then
        printf 'error: cannot compute the SHA-256 of %s\n' "$file" >&2
        return 1
    fi
    if [ "$actual" != "$expected" ]; then
        printf 'error: checksum mismatch for %s: expected %s, got %s\n' \
            "$label" "$expected" "$actual" >&2
        return 1
    fi
}

download() { # <url> <destination> <sha256> <label>
    local url=$1 dest=$2 expected=$3 label=$4 tmp
    if [ -f "$dest" ] && verify_sha256 "$dest" "$expected" "$label" 2>/dev/null; then
        printf '%s: already pinned\n' "$label"
        return 0
    fi
    # The cache is keyed by the digest, so a hit is the expected content; it is verified again.
    if [ -n "$cache_dir" ] && [ -f "$cache_dir/downloads/$expected" ] \
        && verify_sha256 "$cache_dir/downloads/$expected" "$expected" "$label" 2>/dev/null; then
        tmp=$(mktemp "${dest}.XXXXXX") \
            || { printf 'error: cannot create a temporary file beside %s\n' "$dest" >&2; return 1; }
        if cp -- "$cache_dir/downloads/$expected" "$tmp" && chmod 0644 -- "$tmp" \
            && mv -f -- "$tmp" "$dest"; then
            printf '%s: restored from the download cache\n' "$label"
            return 0
        fi
        rm -f -- "$tmp"
    fi
    command -v "$CURL" >/dev/null 2>&1 \
        || { printf 'error: %s is missing\n' "$CURL" >&2; return 1; }
    tmp=$(mktemp "${dest}.XXXXXX") \
        || { printf 'error: cannot create a temporary file beside %s\n' "$dest" >&2; return 1; }
    if ! "$CURL" --fail --silent --show-error --location \
        --proto '=https' --proto-redir '=https' --tlsv1.2 \
        --retry 3 --retry-delay 2 --max-time 600 \
        --output "$tmp" "$url"; then
        rm -f -- "$tmp"
        printf 'error: cannot download %s from %s\n' "$label" "$url" >&2
        return 1
    fi
    if ! verify_sha256 "$tmp" "$expected" "$label"; then
        rm -f -- "$tmp"
        return 1
    fi
    if [ -n "$cache_dir" ]; then
        if mkdir -p -- "$cache_dir/downloads" \
            && cp -- "$tmp" "$cache_dir/downloads/$expected.$$" \
            && mv -f -- "$cache_dir/downloads/$expected.$$" "$cache_dir/downloads/$expected"; then
            :
        else
            rm -f -- "$cache_dir/downloads/$expected.$$"
            printf 'warning: cannot store %s in the download cache %s\n' "$label" "$cache_dir" >&2
        fi
    fi
    chmod 0644 -- "$tmp"
    mv -f -- "$tmp" "$dest" \
        || { rm -f -- "$tmp"; printf 'error: cannot install %s\n' "$dest" >&2; return 1; }
    printf '%s: fetched and verified\n' "$label"
}

check_pin() { # <pin file>
    local pin=$1 var sha url
    for var in OBTAINIUM_VERSION OBTAINIUM_ASSET OBTAINIUM_SHA256 OBTAINIUM_URL \
        OBTAINIUM_LICENSE_URL OBTAINIUM_LICENSE_SHA256 \
        PACK_VERSION PACK_ASSET PACK_SHA256 PACK_URL \
        PACK_LICENSE_URL PACK_LICENSE_SHA256 \
        ARGOSY_VERSION ARGOSY_ASSET ARGOSY_SHA256 ARGOSY_URL \
        SHIZUKU_VERSION SHIZUKU_ASSET SHIZUKU_SHA256 SHIZUKU_URL \
        SHIZUKU_LICENSE_URL SHIZUKU_LICENSE_SHA256; do
        if [ -z "${!var:-}" ]; then
            printf 'error: %s does not define %s\n' "$pin" "$var" >&2
            return 1
        fi
    done
    for sha in "$OBTAINIUM_SHA256" "$OBTAINIUM_LICENSE_SHA256" \
        "$PACK_SHA256" "$PACK_LICENSE_SHA256" "$ARGOSY_SHA256" \
        "$SHIZUKU_SHA256" "$SHIZUKU_LICENSE_SHA256"; do
        case $sha in
            *[!0-9a-f]*|'') printf 'error: %s is not a lowercase SHA-256: %s\n' "$pin" "$sha" >&2; return 1 ;;
        esac
        if [ "${#sha}" -ne 64 ]; then
            printf 'error: %s is not a 64-character SHA-256: %s\n' "$pin" "$sha" >&2
            return 1
        fi
    done
    for url in "$OBTAINIUM_URL" "$OBTAINIUM_LICENSE_URL" "$PACK_URL" \
        "$PACK_LICENSE_URL" "$ARGOSY_URL" "$SHIZUKU_URL" "$SHIZUKU_LICENSE_URL"; do
        # A reused pin can come from an earlier build: the same character check the
        # resolver applies. A control character or a shell metacharacter would
        # otherwise survive the read of the line this file just sourced.
        case $url in
            https://*) ;;
            *) printf 'error: %s is not an HTTPS URL: %s\n' "$pin" "$url" >&2; return 1 ;;
        esac
        case $url in
            *[!A-Za-z0-9._~/:#%=@+,-]*)
                printf 'error: %s carries a character a URL must not have: %s\n' "$pin" "$url" >&2; return 1 ;;
        esac
    done
}

write_source_offer() { # <destination>
    local dest=$1 template=$SCRIPT_DIR/obtainium-source-offer.txt.in tmp
    if [ ! -f "$template" ]; then
        printf 'error: source offer template is missing: %s\n' "$template" >&2
        return 1
    fi
    tmp=$(mktemp "${dest}/obtainium-source-offer.txt.XXXXXX") \
        || { printf 'error: cannot create the source offer in %s\n' "$dest" >&2; return 1; }
    if ! sed -e "s|@OBTAINIUM_VERSION@|$OBTAINIUM_VERSION|g" \
        -e "s|@OBTAINIUM_URL@|$OBTAINIUM_URL|g" \
        -e "s|@OBTAINIUM_SHA256@|$OBTAINIUM_SHA256|g" \
        "$template" > "$tmp"; then
        rm -f -- "$tmp"
        printf 'error: cannot render the source offer\n' >&2
        return 1
    fi
    chmod 0644 -- "$tmp"
    mv -f -- "$tmp" "$dest/obtainium-source-offer.txt" \
        || { rm -f -- "$tmp"; printf 'error: cannot install the source offer\n' >&2; return 1; }
    printf 'Obtainium source offer: generated for %s\n' "$OBTAINIUM_VERSION"
}

# The Shizuku server runs under a plain app_process class loader whose linker
# namespace only searches /system/lib64 and /system_ext/lib64, so its three
# libraries are installed there; they are taken from the verified APK for the
# target ABI, never committed. A file the server needs but the APK does not ship
# fails the build instead of leaving a server that cannot start.
extract_native_libs() { # <apk> <directory> <abi>
    local apk=$1 dir=$2 abi=$3 tmp lib
    if [ -z "$abi" ]; then
        printf 'error: APPS_ABI is required to extract the Shizuku native libraries\n' >&2
        return 1
    fi
    tmp=${dir}.tmp
    rm -rf -- "$tmp"
    mkdir -p -- "$tmp" \
        || { printf 'error: cannot create %s\n' "$tmp" >&2; return 1; }
    if ! python3 -I - "$apk" "$tmp" "$abi" <<'PY'
import os
import shutil
import sys
import zipfile

apk, out, abi = sys.argv[1:4]
prefix = "lib/%s/" % abi
try:
    archive = zipfile.ZipFile(apk)
except (OSError, zipfile.BadZipFile) as exc:
    sys.exit("cannot read the Shizuku APK: %s" % exc)
with archive:
    members = sorted(name for name in archive.namelist()
                     if name.startswith(prefix) and name.endswith(".so")
                     and "/" not in name[len(prefix):])
    if not members:
        sys.exit("the Shizuku APK ships no native library for ABI %s" % abi)
    for name in members:
        target = os.path.join(out, name[len(prefix):])
        with archive.open(name) as source, open(target, "wb") as destination:
            shutil.copyfileobj(source, destination)
        os.chmod(target, 0o644)
        print("extracted " + name)
PY
    then
        rm -rf -- "$tmp"
        printf 'error: cannot extract the Shizuku native libraries from %s\n' "$apk" >&2
        return 1
    fi
    # shellcheck disable=SC2086
    for lib in ${SHIZUKU_NATIVE_LIBS:-}; do
        if [ ! -f "$tmp/$lib" ]; then
            rm -rf -- "$tmp"
            printf 'error: the Shizuku APK does not ship %s for ABI %s\n' "$lib" "$abi" >&2
            return 1
        fi
    done
    rm -rf -- "$dir"
    mv -- "$tmp" "$dir" \
        || { rm -rf -- "$tmp"; printf 'error: cannot install %s\n' "$dir" >&2; return 1; }
}

fetch_apps() { # <destination-directory>
    local dest=${1:-} pin
    if [ -z "$dest" ]; then
        printf 'usage: %s <destination-directory>\n' "${BASH_SOURCE[0]}" >&2
        return 2
    fi
    mkdir -p -- "$dest" \
        || { printf 'error: cannot create %s\n' "$dest" >&2; return 1; }

    if [ -n "${APPS_PIN:-}" ]; then
        pin=$APPS_PIN
        if [ ! -f "$pin" ]; then
            printf 'error: pin file is missing: %s\n' "$pin" >&2
            return 1
        fi
    else
        pin=$dest/resolved.pin
        if ! bash "$SCRIPT_DIR/resolve-apps.sh" "$pin"; then
            printf 'error: cannot resolve the latest upstream releases; with no network, rerun with APPS_PIN=<a resolved.pin from an earlier build>\n' >&2
            return 1
        fi
    fi
    # shellcheck disable=SC1090
    . "${APPS_SOURCES:-$SCRIPT_DIR/apps.sources}"
    for var in ARGOSY_REPO ARGOSY_APP_ID ARGOSY_APP_NAME ARGOSY_CATEGORY; do
        [ -n "${!var:-}" ] || { printf 'error: apps.sources does not define %s\n' "$var" >&2; return 1; }
    done
    # shellcheck disable=SC1090
    . "$pin"
    check_pin "$pin" || return 1
    # Soong installs the pin that was used, wherever it came from.
    if [ ! "$pin" -ef "$dest/resolved.pin" ]; then
        install -m 0644 -- "$pin" "$dest/resolved.pin" \
            || { printf 'error: cannot record the pin in %s\n' "$dest" >&2; return 1; }
    fi

    printf 'resolved: Obtainium %s sha256:%s\n' "$OBTAINIUM_VERSION" "$OBTAINIUM_SHA256"
    printf 'resolved: emulation pack %s sha256:%s\n' "$PACK_VERSION" "$PACK_SHA256"
    printf 'resolved: %s %s sha256:%s\n' "$ARGOSY_APP_NAME" "$ARGOSY_VERSION" "$ARGOSY_SHA256"
    printf 'resolved: Shizuku %s sha256:%s\n' "$SHIZUKU_VERSION" "$SHIZUKU_SHA256"

    download "$OBTAINIUM_URL" "$dest/Obtainium.apk" \
        "$OBTAINIUM_SHA256" "Obtainium $OBTAINIUM_VERSION" || return 1
    download "$OBTAINIUM_LICENSE_URL" "$dest/Obtainium-LICENSE.txt" \
        "$OBTAINIUM_LICENSE_SHA256" "Obtainium license" || return 1
    download "$PACK_URL" "$dest/obtainium-emulation-pack.json" \
        "$PACK_SHA256" "Obtainium emulation pack $PACK_VERSION" || return 1
    download "$PACK_LICENSE_URL" "$dest/emulation-pack-LICENSE.txt" \
        "$PACK_LICENSE_SHA256" "emulation pack license" || return 1
    download "$SHIZUKU_URL" "$dest/Shizuku.apk" \
        "$SHIZUKU_SHA256" "Shizuku $SHIZUKU_VERSION" || return 1
    download "$SHIZUKU_LICENSE_URL" "$dest/Shizuku-LICENSE.txt" \
        "$SHIZUKU_LICENSE_SHA256" "Shizuku license" || return 1
    extract_native_libs "$dest/Shizuku.apk" "$dest/shizuku-libs" "${APPS_ABI:-}" || return 1
    python3 -I "$SCRIPT_DIR/../../scripts/split-pack.py" \
        "$dest/obtainium-emulation-pack.json" "$dest/apps" || return 1
    # Listed by the ROM whatever the pack holds: Obtainium installs and updates it
    # from the repository's releases, the digest of the resolved one is in the pin.
    python3 -I "$SCRIPT_DIR/../../scripts/list-entry.py" "$dest/apps" \
        "$ARGOSY_APP_ID" "$ARGOSY_REPO" "$ARGOSY_APP_NAME" "$ARGOSY_CATEGORY" || return 1
    local prefix field id url name category filter about track
    for prefix in AURORA_STORE AURORA_DROID MICROG_GMS MICROG_COMPANION; do
        for field in APP_ID URL APP_NAME CATEGORY APK_FILTER; do
            var=${prefix}_${field}
            [ -n "${!var:-}" ] || { printf 'error: apps.sources does not define %s\n' "$var" >&2; return 1; }
        done
        id=${prefix}_APP_ID url=${prefix}_URL name=${prefix}_APP_NAME
        category=${prefix}_CATEGORY filter=${prefix}_APK_FILTER about=${prefix}_ABOUT track=${prefix}_TRACK
        python3 -I "$SCRIPT_DIR/../../scripts/list-entry.py" "$dest/apps" \
            "${!id}" "${!url}" "${!name}" "${!category}" "${!filter}" "${!about:-}" "${!track:-}" || return 1
    done
    write_source_offer "$dest" || return 1
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -euo pipefail
    if [ "$#" -ne 1 ]; then
        printf 'usage: %s <destination-directory>\n' "$0" >&2
        exit 2
    fi
    fetch_apps "$1"
fi
