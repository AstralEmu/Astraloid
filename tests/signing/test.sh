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

# The fingerprint makes the key set an input of the build (refresh_signing_stamp): the same
# keys give the same value, a changed key changes it, and a test build never depends on it.
[ "$(signing_fingerprint test "$tmp/absent")" = test ] || fail "a test build must not read the keys"
make_keys "$tmp/fp1"
cp -a "$tmp/fp1" "$tmp/fp2"
[ "$(signing_fingerprint release "$tmp/fp1")" = "$(signing_fingerprint release "$tmp/fp1")" ] \
    || fail "the fingerprint of the same keys changed"
printf 'other private key\n' > "$tmp/fp2/releasekey.pk8"
[ "$(signing_fingerprint release "$tmp/fp1")" != "$(signing_fingerprint release "$tmp/fp2")" ] \
    || fail "the fingerprint ignores the key material"
expect_failure "no keys directory" "no signing keys directory" signing_fingerprint release "$tmp/absent"


# tk-376a86 (audit tk-65d43f F12/F13 and F1 residual): release signing, and with it
# the key directory of the runner, is reserved for refs/heads/main and refs/heads/flow;
# any other ref builds with the AOSP test keys or is refused when release was asked
# for. The UI build runs npm in a scratch copy of its sources, outside the tree the
# compile container builds, and only the bundles come back.
expect_mode() { # <ref> <requested> <mode>
    local got
    got=$(signing_ref_gate "$1" "$2") || fail "$1/$2: the gate failed"
    [ "$got" = "$3" ] || fail "$1/$2: expected $3, got $got"
}
expect_mode refs/heads/main release release
expect_mode refs/heads/flow release release
expect_mode refs/heads/main test test
expect_mode refs/heads/fix/signing-gate test test
expect_failure "release on a working branch" \
    "release signing is reserved for refs/heads/main and refs/heads/flow" \
    signing_ref_gate refs/heads/fix/signing-gate release
expect_failure "release on a tag" \
    "release signing is reserved for refs/heads/main and refs/heads/flow" \
    signing_ref_gate refs/tags/v1.0 release
expect_failure "release on a commit" \
    "release signing is reserved for refs/heads/main and refs/heads/flow" \
    signing_ref_gate 3a1b2c3d release
expect_failure "a missing mode defaults to release and is refused off main and flow" \
    "release signing is reserved for refs/heads/main and refs/heads/flow" \
    signing_ref_gate refs/heads/fix/signing-gate
signing_keys_allowed refs/heads/main || fail "main may use the signing keys"
signing_keys_allowed refs/heads/flow || fail "flow may use the signing keys"
if signing_keys_allowed refs/heads/fix/signing-gate; then
    fail "a working branch must not use the signing keys"
fi
if signing_keys_allowed refs/tags/v1.0; then
    fail "a tag must not use the signing keys"
fi

wf=$root/.github/workflows/build.yml
has_line() { grep -Fq -- "$2" "$1" || fail "$3: missing '$2' in $1"; }
lacks_line() { if grep -Fq -- "$2" "$1"; then fail "$3: forbidden line '$2' in $1"; fi; }

has_line "$wf" "signing_keys_allowed \"\$BUILT_REF\" \\" 'build.yml (keys dir off an unallowed ref)'
has_line "$wf" "echo \"ASTRALOID_KEYS_DIR=\" >> \"\$GITHUB_ENV\"" 'build.yml (keys dir off an unallowed ref)'
has_line "$wf" "signing_ref_gate \"\$BUILT_REF\" \"\$REQUESTED_SIGNING\"" 'build.yml (signing gate step)'
has_line "$wf" "REQUESTED_SIGNING: \${{ inputs.signing || 'release' }}" 'build.yml (release stays the default)'
has_line "$wf" "BUILT_REF: \${{ inputs.astraloid_ref || github.ref }}" 'build.yml (the gate reads the built ref)'
lacks_line "$wf" "ASTRALOID_SIGNING: \${{ inputs.signing || 'release' }}" \
    'build.yml (no unconditional release hand-off to rom)'
has_line "$wf" 'environment: rom-release' 'build.yml (the keys runner is a deployment target)'

ic=$root/scripts/in-container.sh
has_line "$ic" "scratch=\$(mktemp -d)" "in-container.sh (UI scratch copy)"
has_line "$ic" "rsync -a --exclude node_modules --exclude dist \"\$ui/\" \"\$scratch/\"" \
    'in-container.sh (the scratch copy)'
has_line "$ic" "( cd \"\$scratch\" && npm ci --no-audit --no-fund && npm run build )" \
    "in-container.sh (npm runs in the scratch copy)"
lacks_line "$ic" "( cd \"\$ui\" && npm ci" "in-container.sh (npm never writes the shared tree)"
has_line "$ic" "cp \"\$scratch/dist/index.html\" \"\$assets/assistant.html\"" \
    "in-container.sh (only the bundles come back)"
has_line "$ic" "cp \"\$scratch/dist/index.html\" \"\$ui/dist/index.html\"" \
    "in-container.sh (the staleness stamp is written by this function)"
has_line "$ic" "rm -rf -- \"\$scratch\"" "in-container.sh (the scratch copy is removed)"

echo "signing tests passed"
