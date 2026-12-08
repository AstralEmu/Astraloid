#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Fetch the pinned Obtainium APK, its GPL-3.0 license, and the optional
# Obtainium emulation pack (Unlicense) into a build directory.
#
# The files are not committed: overlay/apps/obtainium.pin holds the version,
# the asset names and the SHA-256 of every download. The script is idempotent
# and atomic: an existing file with the pinned hash is kept, a download goes
# to a temporary file and is moved into place only after its hash matches.
#
# Usage: fetch-apps.sh <destination-directory>
# The build hook calls it after apply_overlay, before Soong runs:
#   bash /astraloid/overlay/apps/fetch-apps.sh /tree/vendor/extra/apps
#
# Environment:
#   APPS_PIN  pin file (default: obtainium.pin next to this script)
#   CURL      curl binary (default: curl); tests override it with a stub.

CURL=${CURL:-curl}

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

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
    chmod 0644 -- "$tmp"
    mv -f -- "$tmp" "$dest" \
        || { rm -f -- "$tmp"; printf 'error: cannot install %s\n' "$dest" >&2; return 1; }
    printf '%s: fetched and verified\n' "$label"
}

fetch_apps() { # <destination-directory>
    local dest=${1:-} pin
    if [ -z "$dest" ]; then
        printf 'usage: %s <destination-directory>\n' "${BASH_SOURCE[0]}" >&2
        return 2
    fi
    pin=${APPS_PIN:-$SCRIPT_DIR/obtainium.pin}
    if [ ! -f "$pin" ]; then
        printf 'error: pin file is missing: %s\n' "$pin" >&2
        return 1
    fi
    # shellcheck disable=SC1090
    . "$pin"
    mkdir -p -- "$dest" \
        || { printf 'error: cannot create %s\n' "$dest" >&2; return 1; }
    download "$OBTAINIUM_URL" "$dest/Obtainium.apk" \
        "$OBTAINIUM_SHA256" "Obtainium $OBTAINIUM_VERSION" || return 1
    download "$OBTAINIUM_LICENSE_URL" "$dest/Obtainium-LICENSE.txt" \
        "$OBTAINIUM_LICENSE_SHA256" "Obtainium license" || return 1
    download "$PACK_URL" "$dest/obtainium-emulation-pack.json" \
        "$PACK_SHA256" "Obtainium emulation pack $PACK_VERSION" || return 1
    download "$PACK_LICENSE_URL" "$dest/emulation-pack-LICENSE.txt" \
        "$PACK_LICENSE_SHA256" "emulation pack license" || return 1
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -euo pipefail
    if [ "$#" -ne 1 ]; then
        printf 'usage: %s <destination-directory>\n' "$0" >&2
        exit 2
    fi
    fetch_apps "$1"
fi
