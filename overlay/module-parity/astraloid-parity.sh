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

# configs/acc/acc-config.txt capacity=(... 70 75): LineageOS charging control,
# mode 3 (HealthInterface.MODE_LIMIT). The 70 is the overlay's recharge margin.
lineage_setting() { # <name> <value>
    content insert --uri content://lineagesettings/system \
        --bind "name:s:$1" --bind "value:s:$2"
}
charge_limit() {
    lineage_setting charging_control_mode 3 &&
        lineage_setting charging_control_charging_limit 75 &&
        lineage_setting charging_control_enabled 1
}

# customize.sh "SURGICAL DEBLOAT", without the com.odin packages, which are not
# part of LineageOS. A package this image does not have is skipped.
debloat() {
    installed=$(pm list packages) || return 1
    failed=0
    for pkg in \
        com.android.bips com.android.bookmarkprovider com.android.calendar \
        com.android.deskclock com.android.dreams.basic com.android.dreams.phototable \
        com.android.gallery3d com.android.music com.android.musicfx \
        com.android.printservice.recommendation com.android.printspooler \
        com.android.providers.calendar com.android.providers.partnerbookmarks \
        com.android.smspush com.android.soundrecorder com.android.wallpaper.livepicker \
        com.google.android.apps.wellbeing com.google.android.feedback \
        com.qualcomm.qtil.aptxacu com.qualcomm.qtil.aptxals com.qualcomm.qtil.aptxui; do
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
    once charge_limit charge_limit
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
