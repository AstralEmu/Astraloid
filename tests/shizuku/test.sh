#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Shizuku (tk-f9f972, tk-fdb604): the APK, its license and its permission grants
# are the lineage-linux apps module (the workflow declares them, tests/linux-modules).
# What stays Astraloid-side: the server boot service as the shell user, the native
# libraries extracted from the module's verified APK, the committed MIT API license
# and NOTICE, and the Settings tile. Nothing runs as root.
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
has "$wf" 'moe.shizuku.privileged.api' 'build.yml (the Shizuku entry)'
has "$wf" 'moe.shizuku.manager.permission.API_V23' 'build.yml (Obtainium entry permissions)'
has "$wf" 'android.permission.WRITE_SECURE_SETTINGS' 'build.yml (Shizuku privapp_permissions)'
lacks "$apps/Android.bp" 'android_app_import' 'overlay/apps-ast/Android.bp (the module installs the two APKs)'
lacks "$apps/Android.bp" 'default-permissions-shizuku' 'Android.bp (the grants are module-declared)'
lacks "$apps/Android.bp" 'privapp-permissions-shizuku' 'Android.bp (the grants are module-declared)'

# The server boots from the init service as the shell user, never root, and the
# APK it takes is the one the apps module installs (product/priv-app; the fork
# derives the manager package from the parent directory of the classpath).
sh=$apps/astraloid-shizuku.sh
for want in '/product/priv-app/moe.shizuku.privileged.api/moe.shizuku.privileged.api.apk' \
    '-Dshizuku.library.path=' '/system/lib64' \
    'exec /system/bin/app_process' \
    'rikka.shizuku.server.ShizukuService'; do
    has "$sh" "$want" 'astraloid-shizuku.sh'
done
lacks "$sh" '/system/priv-app' 'astraloid-shizuku.sh (the module installs the manager in product/priv-app)'
if grep -Eq 'user root|user system' "$apps/astraloid-shizuku.rc"; then
    die 'astraloid-shizuku.rc: the server runs as shell, never root'
fi
has "$apps/astraloid-shizuku.rc" 'user shell' 'astraloid-shizuku.rc'
has "$apps/Android.bp" 'name: "astraloid-shizuku"' 'overlay/apps-ast/Android.bp'
info() { python3 -I "$root/scripts/module-info.py" "$root" "$1"; }
installs_of() { sed -n 's/^INSTALL\t[0-9]*\t//p' <<< "$(info "$1")"; }
has "$apps/product.mk" 'astraloid-shizuku' 'overlay/apps-ast/product.mk'

# The libraries are extracted from the APK the module ships. The extraction is a
# build step of scripts/lib.sh; a fixture proves it, its refusals included. The
# module lock is the pin of this era, written by the same helper name.
rewrite_shizuku_apk() { # <destination> <member>...
    python3 -I - "$1" "${@:2}" <<'PY'
import sys
import zipfile

out, *members = sys.argv[1:]
names = members or ["lib/arm64-v8a/libadb.so", "lib/arm64-v8a/librish.so",
                    "lib/arm64-v8a/libshizuku.so", "classes.dex"]
with zipfile.ZipFile(out, "w") as archive:
    for member in names:
        archive.writestr(member, b"\x7fELF fixture " + member.rsplit("/", 1)[-1].encode())
PY
}
pin_with_shizuku_sha() { # <lock> <apk>
    python3 -I - "$1" "$2" <<'PY'
import hashlib
import json
import sys

out, apk = sys.argv[1:3]
with open(apk, "rb") as handle:
    digest = hashlib.sha256(handle.read()).hexdigest()
lock = {"apps": [{"declared": {"name": "moe.shizuku.privileged.api",
                              "package": "moe.shizuku.privileged.api"}, "sha256": digest}]}
with open(out, "w") as handle:
    json.dump(lock, handle)
PY
}
rewrite_shizuku_apk "$tmp/Shizuku.apk"
pin_with_shizuku_sha "$tmp/lock.json" "$tmp/Shizuku.apk"

mkdir -p "$tmp/tree/vendor/extra/apps" "$tmp/tree/vendor/extra/apps-ast"
cp "$tmp/Shizuku.apk" "$tmp/tree/vendor/extra/apps/moe.shizuku.privileged.api.apk"
cp "$tmp/lock.json" "$tmp/tree/vendor/extra/apps/apps.lock.json"

source "$root/scripts/lib.sh"
extract_shizuku_libs "$tmp/tree" arm64-v8a
for lib in libadb.so librish.so libshizuku.so; do
    cmp -s <(printf '\x7fELF fixture %s' "$lib") "$tmp/tree/vendor/extra/apps-ast/shizuku-libs/$lib" \
        || die "extract_shizuku_libs did not install $lib unchanged"
done
python3 -I - "$tmp/tree/vendor/extra/apps/apps.lock.json" <<'PY'
import hashlib
import json
import sys

# A digest that cannot be the APK's: the lock the module wrote and the APK it
# downloaded must agree, and the extraction refuses anything else.
lock = {"apps": [{"declared": {"name": "moe.shizuku.privileged.api",
                               "package": "moe.shizuku.privileged.api"},
                  "sha256": hashlib.sha256(b"not the Shizuku APK").hexdigest()}]}
with open(sys.argv[1], "w") as handle:
    json.dump(lock, handle)
PY
expect_failure 'lib digest' 'not the SHA-256' extract_shizuku_libs "$tmp/tree" arm64-v8a
python3 -I - "$tmp" <<'PY'
import hashlib
import json
import sys

tmp = sys.argv[1]
with open(tmp + "/Shizuku.apk", "rb") as handle:
    digest = hashlib.sha256(handle.read()).hexdigest()
lock = {"apps": [{"declared": {"name": "moe.shizuku.privileged.api",
                              "package": "moe.shizuku.privileged.api"}, "sha256": digest}]}
with open(tmp + "/lock.json", "w") as handle:
    json.dump(lock, handle)
PY
rm "$tmp/tree/vendor/extra/apps/moe.shizuku.privileged.api.apk"
expect_failure 'absent apk' 'the apps module did not download' extract_shizuku_libs "$tmp/tree" arm64-v8a

# The init script installs where Soong derives it from its Android.bp.
got=$(installs_of astraloid-shizuku | head -n 1)
[ "$got" = /system/bin/astraloid-shizuku ] \
    || die "the boot script installs at '$got'"

# The committed MIT API license and notice stay redistributable artifacts.
[ -f "$apps/Shizuku-API-LICENSE.txt" ] || die 'Shizuku-API-LICENSE.txt is missing'
[ -f "$apps/Shizuku-NOTICE" ] || die 'Shizuku-NOTICE is missing'

# The tile stays a source-built settings tile of the ROM.
[ -d "$apps/shizuku-tile" ] || die 'overlay/apps-ast/shizuku-tile is missing'
has "$apps/product.mk" 'AstraloidShizukuTile' 'overlay/apps-ast/product.mk'

# The native libraries are Soong prebuilts of the extraction: never stripped,
# their sonames kept, 64-bit only.
bpf=$apps/Android.bp
for want in 'name: "shizuku_libadb"' 'stem: "libadb"' 'name: "shizuku_librish"' \
    'name: "shizuku_libshizuku"' 'stem: "librish"' 'stem: "libshizuku"' \
    'compile_multilib: "64"' 'strip: {' 'none: true'; do
    has "$bpf" "$want" 'Android.bp (the extracted server libraries)'
done

echo "shizuku tests passed"
