#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copy every partition of the connected console to this computer, byte for byte, over adb root
# (L33). fastboot cannot read partitions, so the running system reads them. Read-only on the device.
# Usage: backup-device.sh <empty output directory>
#   ADB                adb binary (default: adb)
#   BACKUP_SKIP        partitions to leave out, space separated (default: userdata)
# The output holds data unique to your console (calibrations, radio identifiers): keep it private.
set -euo pipefail
# Everything created below is private to the caller, whatever the umask it runs under.
umask 077
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
ADB=${ADB:-adb}
skip=" ${BACKUP_SKIP-userdata} "

[ "$#" -eq 1 ] || die "usage: $0 <empty output directory>"
out=$1
mkdir -p "$out/partitions" "$out/gpt" || die "cannot create $out"
[ -z "$(find "$out/partitions" "$out/gpt" -mindepth 1 -print -quit)" ] || die "$out is not empty"

# adb shell reads standard input: give it none, or it eats the caller's.
device() { "$ADB" shell "$@" < /dev/null | tr -d '\r'; }

state=$("$ADB" get-state 2>/dev/null) || state=
[ "$state" = device ] || die "no adb device: connect the console with USB debugging enabled"
"$ADB" root > /dev/null || die "adb root failed: enable Rooted debugging in the developer options"
"$ADB" wait-for-device
[ "$(device id -u)" = 0 ] || die "adb is not root: enable Rooted debugging in the developer options"

names=$(device ls /dev/block/by-name) || die "cannot list /dev/block/by-name"
[ -n "$names" ] || die "no partition found in /dev/block/by-name"

parts=()
declare -A size
total=0
for name in $names; do
    [[ $name =~ ^[A-Za-z0-9_.-]+$ ]] || die "unexpected partition name: $name"
    [[ $name =~ ^(sd[a-z]|mmcblk[0-9]+)$ ]] && continue # a whole disk, it contains userdata
    [[ $skip == *" $name "* ]] && continue
    bytes=$(device blockdev --getsize64 "/dev/block/by-name/$name") || die "cannot size $name"
    [[ $bytes =~ ^[0-9]+$ ]] || die "cannot size $name: $bytes"
    parts+=("$name")
    size[$name]=$bytes
    total=$(( total + bytes ))
done
need=$(( total / 1073741824 + 1 ))
have=$(free_space_gib "$out")
(( have >= need )) || die "not enough space in $out: ${need} GiB needed, ${have} GiB free"
printf '%d partitions, %d GiB\n' "${#parts[@]}" "$need"

device getprop > "$out/getprop.txt" || die "cannot read the device properties"

# The partition tables: first six 4096-byte blocks of each disk (MBR, GPT header, entries).
disks=$(device ls /sys/block) || die "cannot list the disks"
for disk in $disks; do
    [[ $disk =~ ^sd[a-z]$ ]] || continue
    "$ADB" exec-out "dd if=/dev/block/$disk bs=4096 count=6 2>/dev/null" < /dev/null > "$out/gpt/$disk.img" \
        || die "cannot read the partition table of $disk"
    [ "$(stat -c %s "$out/gpt/$disk.img")" = 24576 ] || die "short partition table for $disk"
done

failed=()
for name in "${parts[@]}"; do
    file=$out/partitions/$name.img
    printf '%s (%d MiB)\n' "$name" "$(( size[$name] / 1048576 ))"
    ok=
    # A partition mounted read-write can change between the copy and the checksum: try twice.
    for _ in 1 2; do
        "$ADB" exec-out "dd if=/dev/block/by-name/$name bs=4M 2>/dev/null" < /dev/null > "$file" \
            || continue
        [ "$(stat -c %s "$file")" = "${size[$name]}" ] || continue
        remote=$(device sha256sum "/dev/block/by-name/$name") || continue
        local_sum=$(sha256sum < "$file")
        [ "${remote%% *}" = "${local_sum%% *}" ] && { ok=1; break; }
    done
    [ -n "$ok" ] || failed+=("$name")
done

(cd "$out" && sha256sum -- getprop.txt gpt/*.img partitions/*.img > SHA256SUMS)
(( ${#failed[@]} == 0 )) || die "backup INCOMPLETE, these copies do not match the device: ${failed[*]}"
printf 'backup complete and verified: %s\n' "$out"
