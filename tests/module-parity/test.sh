#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# First-boot defaults of the old module: the script runs against stubbed Android
# commands, then the packaging contract.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
work=$(mktemp -d "$TMPDIR/module-parity-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

die() { echo "FAIL: $*" >&2; exit 1; }
d=$root/overlay/module-parity

mkdir "$work/bin" "$work/db"
export STUB_LOG=$work/log STUB_DB=$work/db
cat > "$work/bin/stub" <<'SH'
#!/usr/bin/env bash
name=${0##*/}
case "$name $*" in
"settings get global "*) cat "$STUB_DB/$3" 2>/dev/null || echo null; exit 0 ;;
"settings put global "*) echo "$4" > "$STUB_DB/$3"; exit 0 ;;
"pm list packages") printf 'package:com.android.deskclock\npackage:com.android.music.other\npackage:org.lineageos.twelve\npackage:com.android.calculator2\npackage:org.lineageos.jelly\n'; exit 0 ;;
esac
echo "$name $*" >> "$STUB_LOG"
[ "$name" != "${STUB_FAIL:-}" ]
SH
chmod +x "$work/bin/stub"
for cmd in settings cmd locksettings content pm; do ln -s stub "$work/bin/$cmd"; done
run() { PATH="$work/bin:$PATH" sh "$d/astraloid-parity.sh" "$@"; }

# A failed step is reported and retried; the others are recorded.
: > "$STUB_LOG"
STUB_FAIL=locksettings run user 2>/dev/null && die "a failed step must fail the service"
[ ! -e "$work/db/astraloid_default_no_lockscreen" ] || die "a failed step was recorded"
: > "$STUB_LOG"
run user
[ "$(cat "$STUB_LOG")" = 'locksettings set-disabled true' ] || die "only the failed step runs again: $(cat "$STUB_LOG")"
: > "$STUB_LOG"
run user
[ ! -s "$STUB_LOG" ] || die "a default was applied twice: $(cat "$STUB_LOG")"

rm "$work/db"/*
: > "$STUB_LOG"
run user
run wifi
for want in 'settings put system screen_off_timeout 300000' 'cmd uimode night yes' \
    'locksettings set-disabled true' 'cmd wifi set-scan-throttling-enabled disabled' \
    'pm disable-user --user 0 com.android.deskclock'; do
    grep -Fq -- "$want" "$STUB_LOG" || die "missing command: $want"
done
grep -Fq -- 'pm disable-user --user 0 org.lineageos.twelve' "$STUB_LOG" || die "the LineageOS music player is not disabled"
[ "$(grep -c '^pm disable-user' "$STUB_LOG")" -eq 4 ] || die "an absent package was disabled"
# The list names what LineageOS installs: calendar, recorder and equalizer are its own apps.
for want in org.lineageos.audiofx org.lineageos.etar org.lineageos.recorder; do
    grep -Fq -- "$want" "$d/astraloid-parity.sh" || die "not in the debloat list: $want"
done
for want in com.android.calculator2 org.lineageos.jelly; do
    grep -Fq -- "pm disable-user --user 0 $want" "$STUB_LOG" || die "not disabled: $want"
done
run bogus 2>/dev/null && die "an unknown group must be refused"

grep -Fq 'vendor/extra/module-parity/product.mk' "$root/overlay/product.mk" || die "product wiring"
records=$(python3 "$root/scripts/module-info.py" "$root" astraloid-parity)
grep -Fq /system_ext/bin/astraloid-parity <<< "$records" || die "module-info: wrong install path"

echo "module parity tests passed"
