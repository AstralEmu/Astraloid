#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# CONTAINER_ENGINE of a linux_modules build (L31, tk-ef3ed0): every call is passed
# through to the real container engine unchanged. The only intercepted call is the
# prepare run of a ROM build (in-container.sh prepare build or prepare all), which
# is followed by the Linux Android module integration, run once with the prepare
# run's own options (the keyless shape: no signing keys, no writable ccache), the
# module stack mounted read-only at /stack and use_linux_android.py of the pinned
# stack with --no-sync (the Astraloid sync already fetched the projects, whose
# local manifests the workflow action wrote before the build). The pinned tool
# verifies the applied module inside that same run (tk-71f11d): a broken module
# fails the run in minutes, before the Astraloid patches go back on and before
# any compile. The workflow keeps its final verify of the applied module after
# the build.
#
# Without LINUX_ANDROID_MODULES the engine is a plain passthrough: linux_modules
# is off and every run is byte-today. 'none' (lower or upper case) also disables
# the injection, matching the workflow guard. A module deploy, a sync, an image
# check and the stop path are never intercepted.
#
# CONTAINER_ENGINE_BASE names the engine under this wrapper (tests, CI); without
# it the engine is detected as ./astraloid detects it: podman, then docker.
set -euo pipefail
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=scripts/lib.sh
source "$repo_dir/scripts/lib.sh"

base=${CONTAINER_ENGINE_BASE:-}
if [ -z "$base" ]; then
    for candidate in podman docker; do
        command -v "$candidate" >/dev/null && { base=$candidate; break; }
    done
fi
[ -n "$base" ] || die "podman or docker is required for the module engine"

modules=${LINUX_ANDROID_MODULES:-}
case ${modules,,} in
    ''|none) exec "$base" "$@" ;;
esac

args=("$@")
inner=-1
for i in "${!args[@]}"; do
    if [ "${args[i]}" = /astraloid/scripts/in-container.sh ]; then inner=$i; fi
done
inject=0
if [ "${args[0]:-}" = run ] && [ "$inner" -ge 2 ]; then
    phase=${args[$((inner + 1))]:-}
    step=${args[$((inner + 2))]:-}
    case $phase:$step in
        prepare:build|prepare:all) inject=1 ;;
    esac
fi
if [ "$inject" = 0 ]; then
    exec "$base" "$@"
fi

[ -n "${LINUX_ANDROID_STACK:-}" ] \
    || die "LINUX_ANDROID_STACK is empty: the workflow action wrote no stack path"
stack=$LINUX_ANDROID_STACK
[ -d "$stack" ] || die "the Linux Android stack checkout is missing: $stack"
image=${args[inner - 1]:-}
[ -n "$image" ] || die "cannot read the image of the prepare run: $*"

# The apps declaration and the module options ride the integration run by env
# name (tk-fdb604): the build step declares them and 'podman -e NAME' passes the
# value through; unset, the module runs on its own defaults.
env_args=()
if [ -n "${LINUX_ANDROID_APPS:-}" ]; then env_args+=(-e LINUX_ANDROID_APPS); fi
if [ -n "${LINUX_ANDROID_OPTIONS:-}" ]; then env_args+=(-e LINUX_ANDROID_OPTIONS); fi
# /stack is mounted without its .git: modules that read their own releases
# (pc-image) need the repository by name.
if [ -n "${LINUX_ANDROID_REPOSITORY:-}" ]; then env_args+=(-e LINUX_ANDROID_REPOSITORY); fi

# The prepare run passes through byte-identical, then the integration follows.
rc=0
"$base" "$@" || rc=$?
if [ "$rc" -ne 0 ]; then exit "$rc"; fi
# The prepare run applied the Astraloid launcher patches. The module restore refuses a project
# with changes it does not own (ROM run 51012983864: "changes remain after the restore"), and
# the Astraloid patches must sit on the module's own launcher, so the order is: undo them, run
# the module integration, apply them again on top.
# The framework and Settings patches come off too: the integration verifies the tree and refuses a
# change no module patch makes (ROM run 52167380591; Settings since the adaptive-refresh module).
# The app-data patch comes off too: the L66 platform set owns system/sepolicy (0007 relabels
# /dev/dri in private/file_contexts and contexts/file_contexts_test_data), so the restore refuses
# the patch's residue (laptop build build-l66-g.log: build-l66-g/g2/i, tk-7251da).
opts=("${args[@]:1:inner - 2}")
"$base" run "${opts[@]}" "$image" \
    bash -c 'source /astraloid/scripts/lib.sh && restore_launcher /tree && restore_framework /astraloid /tree && restore_settings /tree && restore_appdata_neverallows /tree'
# The apps module resolves the {abi} of its upstream assets, and the build
# itself is the caller that answers: breakfast here runs on the prepared tree
# (whose inherits tolerate the module files the apply has not written yet) and
# its answer rides the integration run by env name. The caller's options must
# not carry it: option arguments reach every module apply, and the modules
# that declare no options refuse them.
abi_args=()
case " $modules " in
    *' apps '*)
        abi=$("$base" run "${opts[@]}" "$image" \
            bash -c 'cd /tree && source build/envsetup.sh >&2 && breakfast "$ASTRALOID_DEVICE" "$ASTRALOID_VARIANT" >&2 && get_build_var TARGET_CPU_ABI') \
            || die "cannot read TARGET_CPU_ABI: the build read failed before the module integration"
        [ -n "$abi" ] \
            || die "TARGET_CPU_ABI is empty: the apps module has no abi to resolve"
        abi_args+=(-e "TARGET_CPU_ABI=$abi")
        ;;
esac
"$base" run "${opts[@]}" "${env_args[@]}" "${abi_args[@]}" -v "$stack:/stack:ro" "$image" \
    python3 /stack/tools/use_linux_android.py --tree /tree --stack /stack \
    --engine host --no-sync --modules "$modules"
# The app-data patch goes back on without the restore of patch_appdata_neverallows: the
# module's own sepolicy patch shares its files, and that restore would compile the module
# exemptions away after the integration has set them.
exec "$base" run "${opts[@]}" "$image" \
    bash -c 'source /astraloid/scripts/lib.sh && patch_framework /astraloid /tree && apply_settings_patches /astraloid /tree && apply_launcher_patches /astraloid /tree && apply_appdata_list /astraloid /tree'
