#!/system/bin/sh
# SPDX-License-Identifier: MPL-2.0
# The settings the old module applied at install time, as first-boot defaults.
# Each step is recorded in a global setting once it succeeded and never runs
# again, so a later choice of the user stays. A factory reset clears the records
# with the settings. A failed step is retried at the next boot.
#
# Usage: astraloid-parity <user|wifi>
set -u

status=0

once() { # <step name> <function>
    key=astraloid_default_$1
    [ "$(settings get global "$key")" = 1 ] && return 0
    if "$2"; then
        settings put global "$key" 1
    else
        echo "astraloid-parity: step $1 failed" >&2
        status=1
    fi
}

# customize.sh "SYSTEM SETTINGS"
screen_off_timeout() { settings put system screen_off_timeout 300000; }
dark_theme() { cmd uimode night yes; }
no_lockscreen() { locksettings set-disabled true; }
wifi_scan_throttle() { cmd wifi set-scan-throttling-enabled disabled; }

# customize.sh "SURGICAL DEBLOAT", without the com.odin packages, which are not
# part of LineageOS. A package this image does not have is skipped.
debloat() {
    installed=$(pm list packages) || return 1
    failed=0
    for pkg in \
        com.android.bips com.android.bookmarkprovider com.android.calculator2 \
        com.android.deskclock \
        com.android.dreams.basic com.android.dreams.phototable \
        com.android.printservice.recommendation com.android.printspooler \
        com.android.providers.calendar com.android.smspush \
        com.android.wallpaper.livepicker org.lineageos.audiofx org.lineageos.etar \
        org.lineageos.jelly org.lineageos.recorder org.lineageos.twelve; do
        printf '%s\n' "$installed" | grep -qxF "package:$pkg" || continue
        pm disable-user --user 0 "$pkg" || failed=1
    done
    return "$failed"
}

case ${1:-} in
user)
    once screen_off_timeout screen_off_timeout
    once dark_theme dark_theme
    once no_lockscreen no_lockscreen
    once debloat debloat
    ;;
wifi)
    once wifi_scan_throttle wifi_scan_throttle
    ;;
*)
    echo "usage: astraloid-parity <user|wifi>" >&2
    exit 2
    ;;
esac
exit "$status"
