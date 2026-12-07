#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Runs inside the build container: /astraloid = this repository, /tree = sources.
set -eo pipefail
# shellcheck source=scripts/lib.sh
source /astraloid/scripts/lib.sh

step=${1:?step}
cd /tree

# repo insists on an identity; this one never reaches any commit of ours.
git config --global user.name astraloid-build
git config --global user.email build@localhost
git config --global color.ui false
git lfs install --skip-repo >/dev/null

do_sync() {
    if [ ! -d .repo/manifests ]; then
        repo init -u https://github.com/LineageOS/android.git -b "$ASTRALOID_BRANCH" \
            --git-lfs --depth=1 --no-clone-bundle
    fi
    apply_overlay /astraloid /tree
    repo sync -c --no-clone-bundle --no-tags --optimized-fetch --fail-fast \
        --force-sync -j"$ASTRALOID_SYNC_JOBS"
}

do_build() {
    [ -f build/envsetup.sh ] || die "no sources in the tree: run the sync step first"
    apply_overlay /astraloid /tree
    local jobs=${ASTRALOID_JOBS:-$(default_jobs /proc/meminfo "$ASTRALOID_CPUS")}
    # envsetup.sh reads unset variables and returns non-zero internally.
    set +e
    # shellcheck source=/dev/null
    source build/envsetup.sh
    breakfast "$ASTRALOID_DEVICE" "$ASTRALOID_VARIANT" || die "breakfast failed"
    set -e
    m -j"$jobs" bacon
}

case $step in
    sync) do_sync ;;
    build) do_build ;;
    all) do_sync; do_build ;;
    *) die "unknown step: $step" ;;
esac
