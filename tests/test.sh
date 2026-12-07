#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Host-side tests of the build helpers (no Android sources needed).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

check() { [ "$2" = "$3" ] || die "$1: expected $3, got $2"; }

printf 'MemTotal: %d kB\nSwapTotal: %d kB\n' $((48 * 1048576)) $((24 * 1048576)) > "$tmp/mem"
check "memory bound" "$(default_jobs "$tmp/mem" 64)" 20
check "cpu bound" "$(default_jobs "$tmp/mem" 8)" 8
printf 'MemTotal: 1024 kB\nSwapTotal: 0 kB\n' > "$tmp/mem"
check "at least one job" "$(default_jobs "$tmp/mem" 8)" 1

mkdir -p "$tmp/tree/vendor/extra"
touch "$tmp/tree/vendor/extra/stale"
apply_overlay "$root" "$tmp/tree"
[ ! -e "$tmp/tree/vendor/extra/stale" ] || die "stale overlay file kept"
cmp "$root/overlay/product.mk" "$tmp/tree/vendor/extra/product.mk"
cmp "$root/manifests/astraloid.xml" "$tmp/tree/.repo/local_manifests/astraloid.xml"
python3 -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' "$root/manifests/astraloid.xml"

proxies=$(env -i bash -c 'source "$1"; HTTPS_PROXY=http://127.0.0.1:8899 http_proxy=http://proxy.lan:3128 container_proxy_args' _ "$root/scripts/lib.sh")
check "loopback proxy dropped" "$proxies" $'-e\nhttp_proxy=http://proxy.lan:3128'

for script in "$root/astraloid" "$root"/scripts/*.sh; do bash -n "$script"; done
echo "tests passed"
