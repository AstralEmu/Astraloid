#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Fetch the latest Obtainium APK, its GPL-3.0 license, the optional Obtainium
# emulation pack (Unlicense), both license texts and the GPL source offer into
# a build directory.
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
        ARGOSY_VERSION ARGOSY_ASSET ARGOSY_SHA256 ARGOSY_URL; do
        if [ -z "${!var:-}" ]; then
            printf 'error: %s does not define %s\n' "$pin" "$var" >&2
            return 1
        fi
    done
    for sha in "$OBTAINIUM_SHA256" "$OBTAINIUM_LICENSE_SHA256" \
        "$PACK_SHA256" "$PACK_LICENSE_SHA256" "$ARGOSY_SHA256"; do
        case $sha in
            *[!0-9a-f]*|'') printf 'error: %s is not a lowercase SHA-256: %s\n' "$pin" "$sha" >&2; return 1 ;;
        esac
        if [ "${#sha}" -ne 64 ]; then
            printf 'error: %s is not a 64-character SHA-256: %s\n' "$pin" "$sha" >&2
            return 1
        fi
    done
    for url in "$OBTAINIUM_URL" "$OBTAINIUM_LICENSE_URL" "$PACK_URL" \
        "$PACK_LICENSE_URL" "$ARGOSY_URL"; do
        case $url in
            https://*) ;;
            *) printf 'error: %s is not an HTTPS URL: %s\n' "$pin" "$url" >&2; return 1 ;;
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

    download "$OBTAINIUM_URL" "$dest/Obtainium.apk" \
        "$OBTAINIUM_SHA256" "Obtainium $OBTAINIUM_VERSION" || return 1
    download "$OBTAINIUM_LICENSE_URL" "$dest/Obtainium-LICENSE.txt" \
        "$OBTAINIUM_LICENSE_SHA256" "Obtainium license" || return 1
    download "$PACK_URL" "$dest/obtainium-emulation-pack.json" \
        "$PACK_SHA256" "Obtainium emulation pack $PACK_VERSION" || return 1
    download "$PACK_LICENSE_URL" "$dest/emulation-pack-LICENSE.txt" \
        "$PACK_LICENSE_SHA256" "emulation pack license" || return 1
    python3 -I "$SCRIPT_DIR/../../scripts/split-pack.py" \
        "$dest/obtainium-emulation-pack.json" "$dest/apps" || return 1
    # Listed by the ROM whatever the pack holds: Obtainium installs and updates it
    # from the repository's releases, the digest of the resolved one is in the pin.
    python3 -I "$SCRIPT_DIR/../../scripts/list-entry.py" "$dest/apps" \
        "$ARGOSY_APP_ID" "$ARGOSY_REPO" "$ARGOSY_APP_NAME" "$ARGOSY_CATEGORY" || return 1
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
