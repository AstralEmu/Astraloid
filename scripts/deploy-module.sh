#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Push one built overlay module to a connected Thor console and restart it (L27).
# Every device path comes from the module's Android.bp through
# scripts/module-info.py: no path, package or module list is hardcoded here.
set -euo pipefail
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=scripts/lib.sh
source "$repo_dir/scripts/lib.sh"

ADB=${ADB:-adb}

usage() { printf 'usage: %s <module>\n' "${BASH_SOURCE[0]}" >&2; exit 2; }
[ "$#" -eq 1 ] || usage
name=$1

records=$(module_info "$repo_dir" "$name") || die "cannot resolve the overlay module $name"

mtype=
package=
service=
restart=none
oneshot=
modes=()
paths=()
while IFS=$'\t' read -r key first second; do
    case $key in
        TYPE) mtype=$first ;;
        PACKAGE) package=$first ;;
        SERVICE) service=$first ;;
        RESTART) restart=$first ;;
        ONESHOT) oneshot=$first ;;
        INSTALL) modes+=("$first"); paths+=("$second") ;;
    esac
done <<< "$records"

[ "${#paths[@]}" -gt 0 ] \
    || die "module $name installs no device artifact (type ${mtype:-unknown}): nothing to deploy"

home=$(default_astraloid_home)
out=${ANDROID_PRODUCT_OUT:-$(product_out_dir "$home")}
for path in "${paths[@]}"; do
    host=$out/${path#/}
    [ -f "$host" ] \
        || die "artifact not found: $host (run ./astraloid module $name first)"
done

if ! state=$("$ADB" get-state 2>/dev/null) || [ "$state" != device ]; then
    die "no adb device: connect the Thor console with USB debugging enabled (adb get-state: ${state:-no output})"
fi

root_output=$("$ADB" root 2>&1) || die "adb root failed: $root_output"
"$ADB" wait-for-device >/dev/null 2>&1 || die "the device disappeared after adb root"
uid=$("$ADB" shell id -u 2>/dev/null | tr -d '\r')
[ "$uid" = 0 ] \
    || die "adb root refused: the device does not run a debuggable build (uid=$uid; $root_output)"

remount_output=$("$ADB" remount 2>&1) || die "adb remount refused: $remount_output"
case $remount_output in
    *"remount failed"*|*"not permitted"*|*"cannot"*)
        die "adb remount refused: $remount_output (run adb disable-verity, reboot, then retry)" ;;
esac

declare -A partitions=()
for path in "${paths[@]}"; do
    rest=${path#/}
    partitions[${rest%%/*}]=1
done
for partition in "${!partitions[@]}"; do
    if ! writable=$("$ADB" shell "touch /$partition/.astraloid-write-test && rm -f /$partition/.astraloid-write-test && echo writable" 2>/dev/null) \
        || [ "$writable" != writable ]; then
        die "adb remount refused: /$partition is still read-only (run adb disable-verity, reboot, then retry)"
    fi
done

for index in "${!paths[@]}"; do
    path=${paths[$index]}
    mode=${modes[$index]}
    host=$out/${path#/}
    "$ADB" shell mkdir -p "$(dirname "$path")" >/dev/null \
        || die "cannot create $(dirname "$path") on the device"
    "$ADB" push "$host" "$path" >/dev/null \
        || die "adb push failed: $host -> $path"
    "$ADB" shell chmod "$mode" "$path" >/dev/null \
        || die "cannot set mode $mode on $path"
    "$ADB" shell restorecon -RF "$path" >/dev/null 2>&1 \
        || printf 'warning: cannot restore the SELinux context of %s\n' "$path" >&2
    printf 'pushed: %s\n' "$path"
done

restart_app() {
    local pkg=$1 activity pids apk='' path
    if [ -z "$pkg" ]; then
        # A prebuilt APK carries no parsable manifest: ask PackageManager.
        for path in "${paths[@]}"; do
            case $path in
                *.apk) apk=$path; break ;;
            esac
        done
        [ -n "$apk" ] || die "cannot find the installed APK of $name to resolve its package"
        if ! pkg=$("$ADB" shell pm list packages -f 2>/dev/null | tr -d '\r' \
            | awk -F= -v wanted="package:$apk" '$1 == wanted { print $2; exit }') || [ -z "$pkg" ]; then
            die "cannot determine the package installed at $apk"
        fi
    fi
    # resolve-activity fails for a package without a launcher activity: that is a
    # normal answer here (handled by the empty case below), not an error.
    if ! activity=$("$ADB" shell cmd package resolve-activity --brief "$pkg" 2>/dev/null \
        | tr -d '\r' | tail -n 1); then
        activity=
    fi
    case $activity in
        ''|*"No activity found"*|*"Error"*)
            # force-stop marks the package stopped and blocks its receivers; a
            # killed process lets the system restart the sticky services.
            # pidof exits 1 when the process is not running: that is a normal answer.
            if ! pids=$("$ADB" shell pidof "$pkg" 2>/dev/null | tr -d '\r'); then
                pids=
            fi
            if [ -z "$pids" ]; then
                printf 'restarted: %s (not running; the next start loads the new build)\n' "$pkg"
                return
            fi
            "$ADB" shell "kill $pids" >/dev/null \
                || die "cannot restart the app process $pkg"
            now=
            for _ in 1 2 3 4 5; do
                if ! now=$("$ADB" shell pidof "$pkg" 2>/dev/null | tr -d '\r'); then
                    now=
                fi
                [ "$now" != "$pids" ] && break
                sleep 1
            done
            if [ -z "$now" ]; then
                printf 'restarted: %s (process stopped; its next start loads the new build)\n' "$pkg"
            elif [ "$now" != "$pids" ]; then
                printf 'restarted: %s (new process %s)\n' "$pkg" "$now"
            else
                die "the process of $pkg is still running after kill"
            fi
            ;;
        *)
            "$ADB" shell am force-stop "$pkg" >/dev/null || die "cannot stop the app $pkg"
            "$ADB" shell am start -n "$activity" >/dev/null \
                || die "cannot start $activity"
            printf 'restarted: %s (%s)\n' "$pkg" "$activity" ;;
    esac
}

restart_service() {
    local svc=$1 state
    [ -n "$svc" ] || die "module $name installs an init rc but declares no service"
    state=$("$ADB" shell getprop "init.svc.$svc" 2>/dev/null | tr -d '\r')
    [ -n "$state" ] || die "init service $svc is unknown to the device (is $name installed?)"
    if [ "$oneshot" = 1 ]; then
        # A one-shot service exits by design: start it and accept running or the
        # stopped state that follows a successful run.
        "$ADB" shell start "$svc" >/dev/null || die "cannot start one-shot service $svc"
        state=$("$ADB" shell getprop "init.svc.$svc" 2>/dev/null | tr -d '\r')
        case $state in
            running|stopped)
                printf 'restarted: one-shot service %s (ran once)\n' "$svc" ;;
            *)
                die "one-shot service $svc did not run (init.svc.$svc=$state)" ;;
        esac
        return
    fi
    "$ADB" shell stop "$svc" >/dev/null || die "cannot stop service $svc"
    "$ADB" shell start "$svc" >/dev/null || die "cannot start service $svc"
    state=
    for _ in 1 2 3 4 5; do
        state=$("$ADB" shell getprop "init.svc.$svc" 2>/dev/null | tr -d '\r')
        [ "$state" = running ] && break
        sleep 1
    done
    [ "$state" = running ] || die "service $svc did not start (init.svc.$svc=$state)"
    printf 'restarted: service %s\n' "$svc"
}

case $restart in
    app) restart_app "$package" ;;
    service) restart_service "$service" ;;
    none) printf 'note: %s has no app or init service; files were pushed only\n' "$name" ;;
    *) die "unknown restart kind: $restart" ;;
esac
