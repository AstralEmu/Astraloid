#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# vold mounting btrfs and ntfs3 volumes (tk-dd0d7d): the build-time patch of
# system/vold, the helpers that apply and undo it, and the portable-storage label
# the mounts take instead of a policy of their own.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/vold.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
lacks() { ! grep -Fq -- "$2" "$1" || die "$3: unexpected '$2' in $1"; }

patch=$root/overlay/vold/vold-mount-btrfs-ntfs3.patch
[ -s "$patch" ] || die "overlay/vold/vold-mount-btrfs-ntfs3.patch is missing"
# git apply refuses a patch whose last line has no newline, and editors drop it silently.
[ "$(tail -c 1 "$patch" | od -An -tx1 | tr -d ' \n')" = 0a ] \
    || die "the vold patch has no final newline"

# What the build applies: the btrfs class, the ntfs3 mount, the public volume dispatch
# and the volume detection, in the files upstream vold owns.
for file in fs/Btrfs.cpp fs/Btrfs.h fs/Ntfs.cpp model/PublicVolume.cpp Utils.cpp; do
    grep -Eq "^(---|\+\+\+) [ab]/$file$" "$patch" \
        || die "the vold patch does not touch $file"
done
has "$patch" 'mount(source.c_str(), target.c_str(), "btrfs"' 'patch (btrfs mount)'
has "$patch" 'mount(source.c_str(), target.c_str(), "ntfs3"' 'patch (ntfs3 mount)'
has "$patch" 'ret = btrfs::Mount(mDevPath, mRawPath);' 'patch (PublicVolume dispatch)'
has "$patch" 'supported.append("ntfs\n")' 'patch (ntfs3 answers the ntfs type)'
has "$patch" '"fs/Btrfs.cpp",' 'patch (Android.bp)'
has "$patch" '-static const char* kMountPath' 'patch (the fuse ntfs helper is no longer a mounter)'

# Both mounts take the portable-storage label a portable ext4 volume already takes
# (fs/Ext4.cpp). btrfs needs no rule: platform policy maps it to labeledfs and
# LineageOS's device/lineage/sepolicy/common/private/vold.te grants vold the
# relabels. ntfs3 has no fs_use entry, so its superblock would stay unlabeled and
# the relabel would be denied; the vendor policy gives it a type and that relabel.
[ "$(grep -c 'context=u:object_r:sdcard_posix:s0' "$patch")" = 2 ] \
    || die "both mounts must carry the sdcard_posix label and nothing else"
lacks "$patch" 'defcontext=' 'patch (no policy type of its own)'

te=$root/overlay/sepolicy/vendor/vold_filesystems.te
has "$te" 'type ntfs3, sdcard_type, fs_type, mlstrustedobject;' 'vold_filesystems.te (ntfs3 type)'
has "$te" 'allow vold ntfs3:filesystem relabelfrom;' 'vold_filesystems.te (ntfs3 relabel)'
has "$root/overlay/sepolicy/vendor/genfs_contexts" 'genfscon ntfs3 / u:object_r:ntfs3:s0' \
    'genfs_contexts (ntfs3 label)'
has "$root/overlay/BoardConfigExtra.mk" 'BOARD_VENDOR_SEPOLICY_DIRS += vendor/extra/sepolicy/vendor' \
    'BoardConfigExtra.mk (vendor policy included)'

# The build applies it before m and undoes it before a sync, like every other patch.
has "$root/scripts/in-container.sh" 'patch_vold /astraloid /tree' 'in-container.sh (build)'
has "$root/scripts/in-container.sh" 'restore_vold /tree' 'in-container.sh (sync)'
has "$root/scripts/lib.sh" 'vold-mount-btrfs-ntfs3.patch' 'scripts/lib.sh (patch path)'

# restore_vold puts a tree back: the tracked files the patch changed and the files it
# creates, which git checkout cannot remove. The result is a clean project.
repo=$tmp/restore/system/vold
mkdir -p "$repo/fs"
printf 'upstream\n' > "$repo/fs/Ntfs.cpp"
git -C "$repo" init -q
git -C "$repo" add .
git -C "$repo" -c user.name=t -c user.email=t@localhost commit -qm upstream
printf 'patched\n' > "$repo/fs/Ntfs.cpp"
printf 'new\n' > "$repo/fs/Btrfs.cpp"
printf 'new\n' > "$repo/fs/Btrfs.h"
restore_vold "$tmp/restore"
[ "$(cat "$repo/fs/Ntfs.cpp")" = upstream ] || die "restore_vold kept a patched source"
[ ! -e "$repo/fs/Btrfs.cpp" ] || die "restore_vold kept the created source"
[ ! -e "$repo/fs/Btrfs.h" ] || die "restore_vold kept the created header"
[ -z "$(git -C "$repo" status --porcelain)" ] || die "restore_vold left changes in system/vold"
restore_vold "$tmp/no-such-tree"
if (patch_vold "$root" "$tmp/no-such-tree") >/dev/null 2>&1; then
    die "patch_vold accepted a tree without system/vold"
fi

# The real check: the synced system/vold takes the patch. A tree where the build has
# already applied it proves the same through the reverse check.
vold=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree/system/vold
if [ -e "$vold/.git" ]; then
    if git -C "$vold" apply --check "$patch" 2>/dev/null; then
        :
    elif git -C "$vold" apply --check --reverse "$patch" 2>/dev/null; then
        echo "the vold patch is already applied to $vold"
    else
        die "the vold patch no longer applies to $vold: regenerate it from the synced tree"
    fi
else
    echo "synced sources absent: the vold patch was not checked against them"
fi

echo "vold tests passed"
