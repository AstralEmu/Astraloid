#!/system/bin/sh
# SPDX-License-Identifier: MPL-2.0
# Copy one JSON per app of the emulation pack into Obtainium's app_data, as the
# old module did (customize.sh, "OBTAINIUM PACK"). Each file is seeded once: an
# app the user edited or removed stays as the user left it, and the entries a
# newer ROM adds still arrive.
# The environment overrides exist for the host test.
set -eu

package=dev.imranr.obtainium
source_dir=${APPLIST_SOURCE:-/product/etc/obtainium/apps}
data_root=${APPLIST_DATA_ROOT:-/data/media/0/Android/data}
packages=${APPLIST_PACKAGES:-/data/system/packages.list}
wait_max=${APPLIST_WAIT:-120}

# stderr reaches the kernel log (stdio_to_kmsg in the init service).
fail() { echo "astraloid-applist: $*" >&2; exit 1; }

uid=
while read -r name id _; do
    if [ "$name" = "$package" ]; then
        uid=$id
        break
    fi
done < "$packages"
# Obtainium uninstalled by the user: nothing to fill.
[ -n "$uid" ] || exit 0

# vold creates Android/data when it mounts the emulated volume
# (system/vold/model/EmulatedVolume.cpp doMount -> PrepareAndroidDirs); nothing orders
# that before the boot_completed + ce_available trigger of the init service, and a
# oneshot service is never retried. Wait for it, bounded.
waited=0
while [ ! -d "$data_root" ]; do
    [ "$waited" -lt "$wait_max" ] || fail "$data_root is missing after ${wait_max}s"
    sleep 1
    waited=$((waited + 1))
done
# The group Android gives app directories on this device.
gid=$(stat -c %g "$data_root")

# Mode first: after chown this process no longer owns the entry.
hand_over() { # <mode> <path>
    chmod "$1" "$2"
    chown "$uid:$gid" "$2"
}

# This process can chown: a link in the path would send the files wherever its owner chose.
no_link() { # <path>
    [ ! -L "$1" ] || fail "$1 is a symlink"
}
# The whole path is checked, the directories above the data root included: the
# wait loop below follows a link, so one there would be copied through silently.
no_link_path() { # <absolute path>
    walk=$1
    while [ -n "$walk" ]; do
        no_link "$walk"
        walk=${walk%/*}
    done
}

no_link_path "$data_root"
dir=$data_root
for part in "$package" files app_data; do
    dir=$dir/$part
    no_link "$dir"
    if [ ! -d "$dir" ]; then
        mkdir "$dir"
        hand_over 2770 "$dir"
    fi
done

seeded=$dir/.astraloid-seeded
for source in "$source_dir"/*.json; do
    [ -f "$source" ] || fail "no app entry in $source_dir"
    file=${source##*/}
    if [ -f "$seeded" ] && grep -qxF -- "$file" "$seeded"; then
        continue
    fi
    no_link "$dir/$file"
    if [ ! -e "$dir/$file" ]; then
        no_link "$dir/.$file.part"
        cp "$source" "$dir/.$file.part"
        hand_over 660 "$dir/.$file.part"
        mv "$dir/.$file.part" "$dir/$file"
    fi
    echo "$file" >> "$seeded"
done
