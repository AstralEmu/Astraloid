#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Resolve the latest upstream release of each preinstalled app from the GitHub
# releases API and write a resolved pin. No version, asset name or checksum is
# written by hand: the tag, the asset name and the digest come from the API.
#
# Usage: resolve-apps.sh <output-pin> [sources-file]
#   The pin file is written atomically; a build logs every resolved version and
#   digest on stdout.
#
# Environment:
#   APPS_SOURCES  sources file (default: apps.sources next to this script)
#   APPS_ABI      Android ABI of the target, for {abi} in an asset pattern
#                 (scripts/in-container.sh passes TARGET_CPU_ABI)
#   CURL          curl binary (default: curl); tests override it with a stub
#   PYTHON        python3 binary (default: python3)
#   GITHUB_TOKEN  token for api.github.com (GH_TOKEN is read when it is unset); sent
#                 only to that host, through a private curl config file, never on a
#                 command line. Without a token the unauthenticated API rate limit applies.
#   APPS_CACHE_DIR  cache of API answers (body and ETag), shared with fetch-apps.sh
#                 (default: $XDG_CACHE_HOME/astraloid/apps, else $HOME/.cache/astraloid/apps;
#                 no cache when neither is set). A request that carries the stored ETag
#                 answers 304 when nothing changed, and the stored body is used.
set -euo pipefail

CURL=${CURL:-curl}
PYTHON=${PYTHON:-python3}
SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

out=${1:-}
if [ -z "$out" ] || [ "$#" -gt 2 ]; then
    printf 'usage: %s <output-pin> [sources-file]\n' "${BASH_SOURCE[0]}" >&2
    exit 2
fi
sources=${APPS_SOURCES:-$SCRIPT_DIR/apps.sources}
if [ "$#" -eq 2 ]; then
    sources=${2:?}
fi
[ -f "$sources" ] || die "sources file is missing: $sources"
# shellcheck disable=SC1090
. "$sources"

check_repo() { # <owner/name>
    local repo=$1 owner name
    case $repo in
        *[!A-Za-z0-9._/-]*|*..*) die "invalid repository: $repo" ;;
    esac
    owner=${repo%%/*}
    name=${repo#*/}
    if [ -z "$owner" ] || [ -z "$name" ] || [ "$name" != "${name%%/*}" ]; then
        die "invalid repository (owner/name expected): $repo"
    fi
}

check_file_path() { # <path inside the repository>
    local path=$1
    case $path in
        ''|/*|*..*|*[!A-Za-z0-9._/-]*) die "invalid file path in apps.sources: $path" ;;
    esac
}

# A URL is written unquoted into the pin and the pin is sourced by fetch-apps.sh: only the
# characters a plain download URL needs are accepted, so a control character or a shell
# metacharacter from a hostile API answer can never become a command there.
check_url() { # <thing> <url>
    local thing=$1 url=$2
    case $url in
        https://*) ;;
        *) die "$thing is not an HTTPS download URL: $url" ;;
    esac
    case $url in
        *[!A-Za-z0-9._~/:#%=@+,-]*)
            die "$thing carries a character a download URL must not have: $url" ;;
    esac
}

for prefix in OBTAINIUM PACK ARGOSY SHIZUKU; do
    for field in REPO ASSET_PATTERN; do
        var=${prefix}_${field}
        [ -n "${!var:-}" ] || die "$sources does not define $var"
    done
done
# The sources whose files are redistributed also name their license.
for prefix in OBTAINIUM PACK SHIZUKU; do
    var=${prefix}_LICENSE_PATH
    [ -n "${!var:-}" ] || die "$sources does not define $var"
done

cache_dir=${APPS_CACHE_DIR:-}
if [ -z "$cache_dir" ] && [ -n "${XDG_CACHE_HOME:-${HOME:-}}" ]; then
    cache_dir=${XDG_CACHE_HOME:-$HOME/.cache}/astraloid/apps
fi
token=${GITHUB_TOKEN:-${GH_TOKEN:-}}
case $token in
    *[[:space:][:cntrl:]\"]*) die "the GitHub token holds a space, a control character or a quote" ;;
esac

mkdir -p -- "$(dirname -- "$out")" || die "cannot create the pin directory"
work=$(mktemp -d "${out}.resolve.XXXXXX") \
    || die "cannot create a temporary directory beside $out"
trap 'rm -rf -- "$work"' EXIT

curl_stdout() { # <curl option>... <url>
    "$CURL" --fail --silent --show-error --location \
        --proto '=https' --proto-redir '=https' --tlsv1.2 \
        --retry 3 --retry-delay 2 --max-time 600 \
        --header 'Accept: application/vnd.github+json' "$@"
}

curl_to() { # <url> <file>
    curl_stdout "$1" > "$2"
}

# The token goes to curl through a config file inside the private work directory.
curl_auth=()
if [ -n "$token" ]; then
    (umask 077 && printf 'header = "Authorization: Bearer %s"\n' "$token" > "$work/curl.auth") \
        || die "cannot write the curl configuration"
    curl_auth=(--config "$work/curl.auth")
fi

# GET an api.github.com URL into <file>. A stored ETag makes the request conditional: a 304
# answer reuses the stored body and costs no API quota of an authenticated client.
api_get() { # <url> <file>
    local url=$1 dest=$2 key='' etag='' new code
    local -a conditional=()
    if [ -n "$cache_dir" ]; then
        key=$(printf '%s' "$url" | sha256sum | awk '{print $1}')
        if [ -s "$cache_dir/api/$key.json" ] && [ -s "$cache_dir/api/$key.etag" ]; then
            etag=$(cat -- "$cache_dir/api/$key.etag")
            conditional=(--header "If-None-Match: $etag")
        fi
    fi
    code=$(curl_stdout "${curl_auth[@]}" "${conditional[@]}" \
        --dump-header "$work/api.headers" --output "$work/api.body" \
        --write-out '%{http_code}' "$url") || return 1
    case $code in
        304)
            [ -n "$etag" ] || return 1
            cp -- "$cache_dir/api/$key.json" "$dest" || return 1
            printf 'not modified (cached): %s\n' "$url" ;;
        200)
            cp -- "$work/api.body" "$dest" || return 1
            [ -n "$cache_dir" ] || return 0
            new=$(tr -d '\r' < "$work/api.headers" \
                | sed -n 's/^[Ee][Tt][Aa][Gg]:[[:space:]]*//p' | tail -n 1)
            if [[ $new =~ ^(W/)?\"[^\"[:cntrl:]]*\"$ ]]; then
                if mkdir -p -- "$cache_dir/api" \
                    && cp -- "$work/api.body" "$cache_dir/api/$key.json.tmp.$$" \
                    && printf '%s\n' "$new" > "$cache_dir/api/$key.etag.tmp.$$" \
                    && mv -f -- "$cache_dir/api/$key.json.tmp.$$" "$cache_dir/api/$key.json" \
                    && mv -f -- "$cache_dir/api/$key.etag.tmp.$$" "$cache_dir/api/$key.etag"; then
                    :
                else
                    rm -f -- "$cache_dir/api/$key.json.tmp.$$" "$cache_dir/api/$key.etag.tmp.$$"
                    printf 'warning: cannot store the API answer in %s\n' "$cache_dir" >&2
                fi
            fi ;;
        *) return 1 ;;
    esac
}

: > "$work/pin"
for prefix in OBTAINIUM PACK ARGOSY SHIZUKU; do
    repo_var=${prefix}_REPO
    repo=${!repo_var}
    pattern_var=${prefix}_ASSET_PATTERN
    pattern=${!pattern_var}
    license_var=${prefix}_LICENSE_PATH
    license=${!license_var:-}
    check_repo "$repo"
    [ -z "$license" ] || check_file_path "$license"

    release_url="https://api.github.com/repos/$repo/releases/latest"
    api_get "$release_url" "$work/release.json" \
        || die "cannot resolve the latest release of $repo from $release_url"

    release=$("$PYTHON" -I - "$work/release.json" "$pattern" "${APPS_ABI:-}" "$repo" <<'PY'
import json
import re
import sys

path, pattern, abi, repo = sys.argv[1:5]
try:
    data = json.load(open(path, encoding="utf-8"))
except (OSError, ValueError) as exc:
    sys.exit("cannot read the release API answer: %s" % exc)
tag = data.get("tag_name")
if not isinstance(tag, str) or not re.fullmatch(r"[A-Za-z0-9._+-]+", tag):
    sys.exit("%s: unexpected tag in the release API: %r" % (repo, tag))
if "{abi}" in pattern and not abi:
    sys.exit("%s: the asset pattern %s needs APPS_ABI (TARGET_CPU_ABI)" % (repo, pattern))
name = pattern.replace("{tag}", tag).replace("{abi}", abi)
assets = [a for a in data.get("assets") or [] if isinstance(a, dict)]
selected = [a for a in assets if a.get("name") == name]
if len(selected) != 1:
    names = ", ".join(sorted(str(a.get("name")) for a in assets)) or "none"
    sys.exit("%s: release %s publishes no single asset %s (assets: %s)"
             % (repo, tag, name, names))
asset = selected[0]
url = asset.get("browser_download_url")
if not isinstance(url, str) or not url.startswith("https://"):
    sys.exit("%s: asset %s has no HTTPS download URL" % (repo, name))
if not re.fullmatch(r"https://[A-Za-z0-9._~/:#%=@+,-]*", url):
    sys.exit("%s: asset %s download URL carries a character a URL must not have: %r"
             % (repo, name, url))
digest = asset.get("digest")
sha = "-"
if digest is not None:
    if not isinstance(digest, str) or not digest.startswith("sha256:"):
        sys.exit("%s: asset %s has an unsupported digest %r" % (repo, name, digest))
    sha = digest[len("sha256:"):]
    if not re.fullmatch(r"[0-9a-f]{64}", sha):
        sys.exit("%s: asset %s has an invalid SHA-256 %r" % (repo, name, sha))
checksum = "-"
if sha == "-":
    by_name = {str(a.get("name")): a for a in assets}
    for candidate in (name + ".sha256", "SHA256SUMS", name + ".sha256sum"):
        hit = by_name.get(candidate)
        if hit is not None:
            address = hit.get("browser_download_url")
            if not isinstance(address, str) or not address.startswith("https://"):
                sys.exit("%s: checksum asset %s has no HTTPS download URL" % (repo, candidate))
            if not re.fullmatch(r"https://[A-Za-z0-9._~/:#%=@+,-]*", address):
                sys.exit("%s: checksum asset %s download URL carries a character a URL must not have: %r"
                         % (repo, candidate, address))
            checksum = address
            break
print("\t".join((tag, name, sha, url, checksum)))
PY
) || die "cannot resolve the release of $repo"

    IFS=$'\t' read -r tag asset digest url checksum <<< "$release"
    check_url "the download URL of $repo $tag" "$url"
    if [ "$digest" = - ]; then
        if [ "$checksum" = - ]; then
            die "release $tag of $repo publishes no digest for $asset and no checksum asset: the owner must decide whether to trust that download"
        fi
        check_url "the checksum file of $repo $tag" "$checksum"
        curl_to "$checksum" "$work/checksum" \
            || die "cannot download the checksum file $checksum"
        digest=$("$PYTHON" -I - "$work/checksum" "$asset" <<'PY'
import re
import sys

path, expected = sys.argv[1:3]
try:
    text = open(path, encoding="utf-8").read()
except OSError as exc:
    sys.exit(str(exc))
fields = text.split()
if not fields:
    sys.exit("the checksum file is empty")
value = fields[0].lower()
if not re.fullmatch(r"[0-9a-f]{64}", value):
    sys.exit("the checksum file holds no SHA-256: %r" % fields[0])
if len(fields) > 1:
    named = fields[1].lstrip("*").rsplit("/", 1)[-1]
    if named != expected:
        sys.exit("the checksum file names %s, not %s" % (named, expected))
print(value)
PY
) || die "cannot use the checksum file $checksum"
    fi

    printf 'resolved %s %s: %s sha256:%s\n' "$repo" "$tag" "$asset" "$digest"
    {
        printf '%s_VERSION=%s\n' "$prefix" "$tag"
        printf '%s_ASSET=%s\n' "$prefix" "$asset"
        printf '%s_SHA256=%s\n' "$prefix" "$digest"
        printf '%s_URL=%s\n' "$prefix" "$url"
    } >> "$work/pin"
    # A source without a license path ships nothing of the repository.
    [ -n "$license" ] || continue

    contents_url="https://api.github.com/repos/$repo/contents/$license?ref=$tag"
    api_get "$contents_url" "$work/license.json" \
        || die "cannot read $license at $tag in $repo from $contents_url"
    licence=$("$PYTHON" -I - "$work/license.json" <<'PY'
import binascii
import hashlib
import json
import re
import sys

try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
except (OSError, ValueError) as exc:
    sys.exit("cannot read the license API answer: %s" % exc)
if data.get("encoding") != "base64":
    sys.exit("the license API returns no base64 content (file too large?)")
try:
    content = binascii.a2b_base64(data.get("content") or "")
except (ValueError, binascii.Error) as exc:
    sys.exit("invalid base64 content: %s" % exc)
blob = hashlib.sha1(b"blob %d\0" % len(content) + content).hexdigest()
if data.get("sha") != blob:
    sys.exit("license blob mismatch: the API announces %s, the content hashes to %s"
             % (data.get("sha"), blob))
url = data.get("download_url")
if not isinstance(url, str) or not url.startswith("https://"):
    sys.exit("the license API returns no HTTPS download URL")
if not re.fullmatch(r"https://[A-Za-z0-9._~/:#%=@+,-]*", url):
    sys.exit("the license download URL carries a character a URL must not have: %r" % (url,))
print("\t".join((hashlib.sha256(content).hexdigest(), url, blob)))
PY
) || die "cannot verify $license at $tag in $repo"
    IFS=$'\t' read -r license_sha license_url license_blob <<< "$licence"
    check_url "the license URL of $repo $tag" "$license_url"

    printf 'resolved %s %s: %s git-blob-sha1:%s sha256:%s\n' \
        "$repo" "$tag" "$license" "$license_blob" "$license_sha"
    {
        printf '%s_LICENSE_URL=%s\n' "$prefix" "$license_url"
        printf '%s_LICENSE_SHA256=%s\n' "$prefix" "$license_sha"
    } >> "$work/pin"
done

{
    printf '# SPDX-License-Identifier: MPL-2.0\n'
    printf '# Generated by resolve-apps.sh from %s. Do not edit.\n' "$(basename -- "$sources")"
    printf '# Asset pattern resolved for APPS_ABI=%s\n' "${APPS_ABI:-unset}"
    cat "$work/pin"
} > "$work/resolved.pin" || die "cannot write the resolved pin"
chmod 0644 -- "$work/resolved.pin"
mv -f -- "$work/resolved.pin" "$out" || die "cannot install $out"
printf 'wrote %s\n' "$out"
