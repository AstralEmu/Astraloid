#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# scripts/backup-device.sh against a fake adb whose "device" is a directory (L33).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
backup=$root/scripts/backup-device.sh
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
expect_failure() { # <label> <expected message> <command...>
    local label=$1 want=$2 out
    shift 2
    if out=$("$@" 2>&1); then die "$label: expected a failure"; fi
    [[ $out == *"$want"* ]] || die "$label: missing '$want' in: $out"
}

dev=$tmp/device
mkdir -p "$dev"
head -c 8192 /dev/urandom > "$dev/boot_a"
head -c 4096 /dev/urandom > "$dev/persist"
head -c 4096 /dev/urandom > "$dev/userdata"
head -c 24576 /dev/urandom > "$dev/sda"

cat > "$tmp/adb" <<'SH'
#!/usr/bin/env bash
cmd=$1
shift
case $cmd in
    get-state) echo "${FAKE_STATE:-device}" ;;
    root | wait-for-device) ;;
    shell)
        case "$1 ${2:-}" in
            "id -u") echo "${FAKE_UID:-0}" ;;
            "ls /dev/block/by-name") printf 'boot_a\npersist\nuserdata\nsda\n' ;;
            "ls /sys/block") printf 'sda\nloop0\n' ;;
            "blockdev --getsize64") stat -c %s "$FAKE_DEV/${3##*/}" ;;
            "sha256sum "*)
                if [ "${2##*/}" = "${FAKE_CORRUPT:-}" ]; then echo "0000  $2"; else sha256sum < "$FAKE_DEV/${2##*/}"; fi ;;
            "getprop ") echo '[ro.product.model]: [Thor]' ;;
            *) echo "unexpected: $*" >&2; exit 1 ;;
        esac ;;
    exec-out)
        path=${1#dd if=}
        path=${path%% *}
        cat "$FAKE_DEV/${path##*/}" ;;
    *) exit 1 ;;
esac
SH
chmod +x "$tmp/adb"
export ADB=$tmp/adb FAKE_DEV=$dev

"$backup" "$tmp/out" > /dev/null
cmp "$dev/boot_a" "$tmp/out/partitions/boot_a.img"
cmp "$dev/persist" "$tmp/out/partitions/persist.img"
cmp "$dev/sda" "$tmp/out/gpt/sda.img"
[ ! -e "$tmp/out/partitions/userdata.img" ] || die "userdata was copied"
[ ! -e "$tmp/out/partitions/sda.img" ] || die "a whole disk was copied"
(cd "$tmp/out" && sha256sum --check --strict --quiet SHA256SUMS)

# The copy holds serial numbers and calibrations: nothing is readable by others, whatever the caller's umask.
(
    umask 022
    "$backup" "$tmp/priv/nested/out" > /dev/null
)
for path in "$tmp/priv/nested/out" "$tmp/priv/nested/out/partitions" "$tmp/priv/nested/out/gpt"; do
    [ "$(stat -c %a "$path")" = 700 ] || die "$path is not mode 700"
done
for path in "$tmp/priv/nested/out/getprop.txt" "$tmp/priv/nested/out/SHA256SUMS" \
    "$tmp/priv/nested/out/partitions/persist.img" "$tmp/priv/nested/out/gpt/sda.img"; do
    [ "$(stat -c %a "$path")" = 600 ] || die "$path is not mode 600"
done

expect_failure "non-empty output" "is not empty" "$backup" "$tmp/out"
expect_failure "no device" "no adb device" env FAKE_STATE=offline "$backup" "$tmp/o2"
expect_failure "not root" "adb is not root" env FAKE_UID=2000 "$backup" "$tmp/o3"
expect_failure "bad copy" "INCOMPLETE, these copies do not match the device: persist" \
    env FAKE_CORRUPT=persist "$backup" "$tmp/o4"
echo "backup tests passed"
