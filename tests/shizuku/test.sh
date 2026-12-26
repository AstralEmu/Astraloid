#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Shizuku (tk-f9f972, tk-fdb604, ROM run 51881721606 follow-up): the APK, its
# grants, its server service, its server libraries and its license texts are
# the lineage-linux apps module; their contract is read from the pinned
# revision by tests/linux-modules/test.sh and no Soong name of it may be
# re-declared here (Soong refuses the duplicate). What stays Astraloid-side:
# the Settings tile. Nothing runs as root: the module's own shizuku-server
# service runs as the shell user.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
apps=$root/overlay/apps-ast
wf=$root/.github/workflows/build.yml
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/shizuku-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

die() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { if grep -Fq -- "$2" "$1"; then die "$3: unexpected '$2' in $1"; fi; }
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

[ -d "$apps" ] || die "overlay/apps-ast is missing"
[ ! -e "$root/overlay/apps" ] || die "overlay/apps is the app-pack copy: apps-ast is the Astraloid remainder"
[ ! -e "$root/overlay/apps/Android.bp" ] || die "overlay/apps still installs the module's APKs"

# The manager ships as a privileged app and its grants come from the apps module.
has "$wf" 'LINUX_ANDROID_APPS' 'build.yml (the declaration the wrapper forwards)'
has "$wf" '"shizuku": true' 'build.yml (the module shizuku flag)'
lacks "$wf" 'android.permission.WRITE_SECURE_SETTINGS' 'build.yml (no grant: the module generates them)'
lacks "$wf" 'moe.shizuku.manager.permission.API_V23' 'build.yml (no grant: the module generates them)'
lacks "$apps/Android.bp" 'android_app_import' 'overlay/apps-ast/Android.bp (the module installs the two APKs)'
lacks "$apps/Android.bp" 'default-permissions-shizuku' 'Android.bp (the grants are module-declared)'
lacks "$apps/Android.bp" 'privapp-permissions-shizuku' 'Android.bp (the grants are module-declared)'

# The server service, its libraries and the license texts are the module's
# outputs, generated into vendor/extra/apps: the overlay never re-declares
# them (Soong refuses the duplicate module name) and never re-installs them.
for gone in astraloid-shizuku.sh astraloid-shizuku.rc Shizuku-API-LICENSE.txt Shizuku-NOTICE; do
    [ ! -e "$apps/$gone" ] || die "$gone is a module output, not an overlay source"
done
lacks "$apps/Android.bp" 'shizuku_lib' 'Android.bp (the server libraries are module outputs)'
lacks "$apps/Android.bp" 'astraloid-shizuku' 'Android.bp (the server service is the module shizuku-server)'
lacks "$apps/Android.bp" 'Shizuku-API-LICENSE' 'Android.bp (the API license is a module output)'
lacks "$apps/Android.bp" 'Shizuku-NOTICE' 'Android.bp (the notice is a module output)'
lacks "$root/scripts/lib.sh" 'extract_shizuku_libs' 'scripts/lib.sh (the extraction is a module output)'
lacks "$root/scripts/in-container.sh" 'extract_shizuku_libs' 'scripts/in-container.sh (no extraction: the module applied the libraries)'

# The tile stays a source-built settings tile of the ROM.
[ -d "$apps/shizuku-tile" ] || die 'overlay/apps-ast/shizuku-tile is missing'
has "$apps/product.mk" 'AstraloidShizukuTile' 'overlay/apps-ast/product.mk'

echo "shizuku tests passed"
