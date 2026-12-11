#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Release signing (L5): keys come from a directory outside the repository, mounted
# read-only; without them a release build stops. Only placeholder files are used.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/signing.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
tmp=$(realpath "$tmp")
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
fail() { printf 'signing test: %s\n' "$*" >&2; exit 1; }
expect_failure() { # <label> <expected message> <command...>
    local label=$1 want=$2 out
    shift 2
    if out=$( ("$@") 2>&1 ); then fail "$label: expected a failure"; fi
    [[ $out == *"$want"* ]] || fail "$label: missing '$want' in: $out"
}
unset ASTRALOID_SIGNING ASTRALOID_KEYS_DIR

make_keys() { # <directory>
    local f
    mkdir -p "$1"
    for f in keys.mk releasekey.pk8 releasekey.x509.pem; do echo placeholder > "$1/$f"; done
}

# Release is the default, with the keys of $HOME/.android-certs mounted read-only.
make_keys "$tmp/home/.android-certs"
got=$(HOME="$tmp/home" signing_args "$root" "$tmp/tree")
want=$(printf '%s\n' -v "$tmp/home/.android-certs:/tree/vendor/lineage-priv/keys:ro" \
    -e ASTRALOID_SIGNING=release)
[ "$got" = "$want" ] || fail "default keys: $got"
[ -z "$(ls -A "$tmp/tree/vendor/lineage-priv/keys")" ] || fail "keys were copied into the tree"

HOME="$tmp/empty" expect_failure "no keys" "no signing keys" signing_args "$root" "$tmp/tree"
ASTRALOID_KEYS_DIR=relative expect_failure "relative" "absolute path" signing_args "$root" "$tmp/tree"
make_keys "$tmp/partial"
rm "$tmp/partial/releasekey.pk8"
ASTRALOID_KEYS_DIR="$tmp/partial" expect_failure "partial" "releasekey.pk8 is missing" \
    signing_args "$root" "$tmp/tree"
make_keys "$tmp/repo/keys"
ASTRALOID_KEYS_DIR="$tmp/repo/keys" expect_failure "in repository" "outside the repository" \
    signing_args "$tmp/repo" "$tmp/tree"
ASTRALOID_SIGNING=none expect_failure "mode" "must be release or test" signing_args "$root" "$tmp/tree"

# The development build is explicit and mounts nothing.
got=$(HOME="$tmp/empty" ASTRALOID_SIGNING=test signing_args "$root" "$tmp/tree")
[ "$got" = "$(printf '%s\n' -e ASTRALOID_SIGNING=test)" ] || fail "test mode: $got"

# The entry point stops before any container work when a release has no keys.
HOME="$tmp/empty" ASTRALOID_HOME="$tmp/astraloid" ASTRALOID_MIN_DISK_GIB=0 \
    expect_failure "entry point" "no signing keys" "$root/astraloid" precheck
HOME="$tmp/empty" ASTRALOID_HOME="$tmp/astraloid" ASTRALOID_MIN_DISK_GIB=0 ASTRALOID_SIGNING=test \
    "$root/astraloid" precheck >/dev/null

# The product configuration must agree with the mode.
verify_signing release vendor/lineage-priv/keys/testkey
verify_signing test build/make/target/product/security/testkey
expect_failure "release on test key" "release build" \
    verify_signing release build/make/target/product/security/testkey
expect_failure "test on private keys" "test build" verify_signing test vendor/lineage-priv/keys/testkey

echo "signing tests passed"
