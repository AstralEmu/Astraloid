#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Filesystems Astraloid adds to the Thor kernel (tk-b611d1): the fragment, its
# copy into the kernel configs directory, the TARGET_KERNEL_CONFIG append, and,
# when this host has the synced sources, the merge the build runs, out of tree.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
work=$(mktemp -d "$TMPDIR/kernel-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

fragment=$root/overlay/kernel/astraloid.config
[ -f "$fragment" ] || die "overlay/kernel/astraloid.config is missing"
for want in CONFIG_BTRFS_FS=y CONFIG_BTRFS_FS_POSIX_ACL=y \
        CONFIG_NTFS3_FS=y CONFIG_NTFS3_LZX_XPRESS=y CONFIG_NTFS3_FS_POSIX_ACL=y; do
    has "$fragment" "$want" "astraloid.config"
done
lacks "$fragment" '=m' "astraloid.config (a module would need the vendor_dlkm list)"

# The name, not a path: TARGET_KERNEL_CONFIG resolves it under the kernel configs
# directory, where the build copies the fragment. A path (_EXT) would skip the copy.
has "$root/overlay/BoardConfigExtra.mk" \
    'TARGET_KERNEL_CONFIG += astraloid.config' 'BoardConfigExtra.mk'
lacks "$root/overlay/BoardConfigExtra.mk" 'TARGET_KERNEL_CONFIG_EXT' \
    'BoardConfigExtra.mk (a path skips the copy into the kernel tree)'
# No script hardcodes the kernel tree: the copy takes TARGET_KERNEL_SOURCE.
if grep -Rn --include='*.sh' --include='*.mk' -e 'kernel/ayn/qcs8550/arch' "$root/scripts" "$root/overlay"; then
    die "a script hardcodes the kernel tree path instead of TARGET_KERNEL_SOURCE"
fi
has "$root/scripts/in-container.sh" 'copy_kernel_config /astraloid /tree' 'in-container.sh'
python3 - "$root/scripts/in-container.sh" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()
match = re.search(r"^do_build\(\) \{\n(.*?)^\}", text, re.M | re.S)
if match is None:
    raise SystemExit("in-container.sh: do_build is missing")
body = match.group(1)
breakfast = body.find("breakfast ")
copy = body.find("copy_kernel_config /astraloid /tree")
build = body.find("m -j")
for name, index in (("breakfast", breakfast), ("copy_kernel_config", copy), ("m -j", build)):
    if index < 0:
        raise SystemExit("in-container.sh: do_build lacks %s" % name)
if not breakfast < copy < build:
    raise SystemExit("in-container.sh: the kernel fragment is not copied between breakfast and m")
PY

# The helper installs the fragment where the appended name resolves, for a
# relative and for an absolute TARGET_KERNEL_SOURCE, and refuses a tree without
# the kernel configs directory or a repository without the fragment.
mkdir -p "$work/tree/kernel/arch/arm64/configs" "$work/abs/arch/arm64/configs"
copy_kernel_config "$root" "$work/tree" kernel arm64
cmp "$fragment" "$work/tree/kernel/arch/arm64/configs/astraloid.config"
copy_kernel_config "$root" "$work/tree" "$work/abs" arm64
cmp "$fragment" "$work/abs/arch/arm64/configs/astraloid.config"
mkdir -p "$work/empty/kernel"
if ( copy_kernel_config "$root" "$work/empty" kernel arm64 ) 2>/dev/null; then
    die "copy_kernel_config accepted a kernel source without arch/arm64/configs"
fi
if ( copy_kernel_config "$work/empty" "$work/tree" kernel arm64 ) 2>/dev/null; then
    die "copy_kernel_config accepted a repository without the fragment"
fi

# With the synced sources, replay the merge the build runs: the device's
# TARGET_KERNEL_CONFIG name list, resolved under arch/<arch>/configs, then the
# copied astraloid.config last, each through merge_config.sh and olddefconfig,
# all out of tree (O=) so the synced sources keep no generated file.
astraloid_home=${ASTRALOID_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/astraloid}
tree=$astraloid_home/tree
shopt -s nullglob
merge_scripts=("$tree"/kernel/*/*/scripts/kconfig/merge_config.sh)
boards=("$tree"/device/*/*/BoardConfig*.mk)
shopt -u nullglob
if [ "${#merge_scripts[@]}" -eq 0 ]; then
    echo "kernel sources absent: the merge of the fragment was not replayed"
else
    [ "${#merge_scripts[@]}" -eq 1 ] \
        || die "several kernel sources under $tree/kernel: cannot pick one"
    kernel=${merge_scripts[0]%/scripts/kconfig/merge_config.sh}
    device_boards=()
    for file in "${boards[@]}"; do
        grep -Fq 'TARGET_KERNEL_CONFIG :=' "$file" && device_boards+=("$file")
    done
    [ "${#device_boards[@]}" -eq 1 ] \
        || die "expected one device BoardConfig setting TARGET_KERNEL_CONFIG under $tree/device, found ${#device_boards[@]}"
    readarray -t kernel_configs < <(python3 - "${device_boards[0]}" <<'PY'
import re
import sys

inside = False
buffer = ""
names = []
with open(sys.argv[1], encoding="utf-8") as handle:
    for line in handle.read().splitlines():
        if not inside:
            match = re.match(r"TARGET_KERNEL_CONFIG\s*:?=\s*(.*)$", line)
            if match is None:
                continue
            inside = True
            buffer = match.group(1)
        else:
            buffer += " " + line
        if not buffer.rstrip().endswith("\\"):
            names = buffer.replace("\\", " ").split()
            break
if not names:
    raise SystemExit("%s: no TARGET_KERNEL_CONFIG" % sys.argv[1])
print("\n".join(names))
PY
)
    [ "${#kernel_configs[@]}" -gt 0 ] \
        || die "cannot parse TARGET_KERNEL_CONFIG from ${device_boards[0]}"
    configs_dir=
    configs_dirs=0
    for dir in "$kernel"/arch/*/configs; do
        complete=1
        for name in "${kernel_configs[@]}"; do
            [ -f "$dir/$name" ] || { complete=0; break; }
        done
        [ "$complete" = 1 ] || continue
        configs_dir=$dir
        configs_dirs=$((configs_dirs + 1))
    done
    [ "$configs_dirs" -eq 1 ] \
        || die "expected one arch/*/configs holding every name of TARGET_KERNEL_CONFIG, found $configs_dirs"
    [ -n "$configs_dir" ] || die "the kernel source has no arch/*/configs for TARGET_KERNEL_CONFIG"
    arch=${configs_dir#"$kernel/arch/"}
    arch=${arch%%/*}
    replay=$work/replay/kernel/arch/$arch/configs
    mkdir -p "$replay" "$work/replay/out"
    for name in "${kernel_configs[@]}"; do
        [ -f "$configs_dir/$name" ] \
            || die "TARGET_KERNEL_CONFIG names a missing kernel config: $name"
        mkdir -p "$(dirname "$replay/$name")"
        cp "$configs_dir/$name" "$replay/$name"
    done
    copy_kernel_config "$root" "$work/replay" kernel "$arch"
    out=$work/replay/out
    cp "$replay/${kernel_configs[0]}" "$out/.config"
    make -s -C "$kernel" O="$out" ARCH="$arch" olddefconfig >/dev/null 2>&1 \
        || die "olddefconfig failed on ${kernel_configs[0]}"
    for name in "${kernel_configs[@]:1}" astraloid.config; do
        [ -f "$replay/$name" ] || die "the replayed kernel config $name is missing"
        ( cd "$kernel" && ./scripts/kconfig/merge_config.sh -m -O "$out" "$out/.config" "$replay/$name" >/dev/null ) \
            || die "merge_config.sh refused $name"
        make -s -C "$kernel" O="$out" ARCH="$arch" olddefconfig >/dev/null 2>&1 \
            || die "olddefconfig failed after $name"
    done
    for want in CONFIG_BTRFS_FS=y CONFIG_NTFS3_FS=y CONFIG_NLS=y CONFIG_NLS_UTF8=y; do
        has "$out/.config" "$want" "the merged kernel configuration"
    done
    printf 'merged kernel configuration: %s\n' \
        "$(grep -E '^CONFIG_(BTRFS_FS|NTFS3_FS|NLS|NLS_UTF8)=' "$out/.config" | tr '\n' ' ')"
fi

echo "kernel tests passed"
