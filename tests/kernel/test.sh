#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Filesystems Astraloid adds to the Thor kernel (tk-b611d1): the fragment, its
# wiring, and, when this host has the synced sources, the merge the build runs,
# out of tree, to prove the symbols reach the kernel .config.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

frag=$root/overlay/kernel/astraloid.config
[ -f "$frag" ] || die "overlay/kernel/astraloid.config is missing"
for want in CONFIG_BTRFS_FS=y CONFIG_NTFS3_FS=y CONFIG_NTFS3_LZX_XPRESS=y; do
    has "$frag" "$want" "astraloid.config"
done
lacks "$frag" '=m' "astraloid.config (a module would need the vendor_dlkm list)"
# The fragment is merged by path: one wiring line, naming the file under
# vendor/extra, where apply_overlay puts the overlay.
has "$root/overlay/BoardConfigExtra.mk" \
    'TARGET_KERNEL_CONFIG_EXT += vendor/extra/kernel/astraloid.config' 'BoardConfigExtra.mk'
# Nothing of the kernel repository is patched: the kernel is a repo project and
# local changes would make the next sync refuse to update it.
if grep -Rn --include='*.sh' --include='*.mk' -e 'kernel/ayn/qcs8550/arch' "$root/scripts" "$root/overlay"; then
    die "a script writes into the kernel tree: the fragment goes through TARGET_KERNEL_CONFIG_EXT"
fi

# The real check: the build merges the fragment after the device's own. Replay
# it out of tree (O=) so the synced tree keeps no generated file.
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
k=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree/kernel/ayn/qcs8550
if [ -x "$k/scripts/kconfig/merge_config.sh" ]; then
    out=$(mktemp -d "$TMPDIR/kernel-config.XXXXXX")
    trap 'rm -rf "$out"' EXIT
    merged() { # <config file>...
        ( cd "$k" && ./scripts/kconfig/merge_config.sh -m -O "$out" "$out/.config" "$@" >/dev/null ) \
            || die "merge_config.sh refused $*"
        make -s -C "$k" O="$out" ARCH=arm64 olddefconfig >/dev/null 2>&1 \
            || die "olddefconfig failed with $*"
    }
    cp "$k/arch/arm64/configs/gki_defconfig" "$out/.config"
    make -s -C "$k" O="$out" ARCH=arm64 olddefconfig >/dev/null 2>&1 \
        || die "olddefconfig failed on gki_defconfig"
    for f in vendor/kalama_GKI.config vendor/moorechip/kalama_GKI.config vendor/debugfs.config; do
        [ -f "$k/arch/arm64/configs/$f" ] || die "the device fragment $f is gone: update this test"
        merged "$k/arch/arm64/configs/$f"
    done
    merged "$frag"
    for want in CONFIG_BTRFS_FS=y CONFIG_NTFS3_FS=y; do
        has "$out/.config" "$want" "the merged kernel configuration"
    done
    # NTFS3 needs the NLS layer; gki_defconfig enables UTF-8 and the merge keeps it.
    has "$out/.config" CONFIG_NLS=y "the merged kernel configuration (NLS)"
else
    echo "kernel sources absent: the merge of the fragment was not replayed"
fi

echo "kernel tests passed"
