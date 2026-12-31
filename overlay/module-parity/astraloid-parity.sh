#!/system/bin/sh
# SPDX-License-Identifier: MPL-2.0
# The settings the old module applied at install time, as first-boot defaults.
# Each step is recorded in a global setting once it succeeded and never runs
# again, so a later choice of the user stays. A factory reset clears the records
# with the settings. A failed step is retried at the next boot.
#
# Usage: astraloid-parity <user>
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

# Auto-rotate off and the landscape lock on 0 (tk-ddd6df): a console whose settings
# database predates this ROM takes it here, recorded once like the other steps, so a
# user who re-enables auto-rotate is never flipped back at the next boot.
locked_landscape() {
    settings put system accelerometer_rotation 0 &&
        settings put system user_rotation 0
}
no_lockscreen() { locksettings set-disabled true; }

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
    once locked_landscape locked_landscape
    once no_lockscreen no_lockscreen
    once debloat debloat
    ;;
*)
    echo "usage: astraloid-parity <user|wifi>" >&2
    exit 2
    ;;
esac
exit "$status"
