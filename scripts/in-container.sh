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
    verify_overlay_include /tree
    verify_tree_projects /astraloid/manifests/astraloid.xml /tree
    write_synced_manifest /tree /tree/.repo/astraloid-synced.xml
    verify_synced_manifest /astraloid/manifests/astraloid.xml /tree/.repo/astraloid-synced.xml
}

do_build() {
    [ -f build/envsetup.sh ] || die "no sources in the tree: run the sync step first"
    apply_overlay /astraloid /tree
    verify_overlay_include /tree
    verify_tree_projects /astraloid/manifests/astraloid.xml /tree
    [ -f /tree/.repo/astraloid-synced.xml ] \
        || write_synced_manifest /tree /tree/.repo/astraloid-synced.xml
    verify_synced_manifest /astraloid/manifests/astraloid.xml /tree/.repo/astraloid-synced.xml
    local jobs=${ASTRALOID_JOBS:-$(default_jobs /proc/meminfo "$ASTRALOID_CPUS")}
    # envsetup.sh reads unset variables and returns non-zero internally.
    set +e
    # shellcheck source=/dev/null
    source build/envsetup.sh
    breakfast "$ASTRALOID_DEVICE" "$ASTRALOID_VARIANT" || die "breakfast failed"
    set -e
    # The overlay only matters if the product configuration consumed it.
    product_props=$(get_build_var PRODUCT_PRODUCT_PROPERTIES 2>&1) \
        || die "cannot dump PRODUCT_PRODUCT_PROPERTIES"
    if ! grep -q 'ro\.astraloid\.version' <<< "$product_props"; then
        die "the Astraloid overlay is not applied: ro.astraloid.version is absent from PRODUCT_PRODUCT_PROPERTIES"
    fi
    m -j"$jobs" bacon
}

case $step in
    sync) do_sync ;;
    build) do_build ;;
    all) do_sync; do_build ;;
    *) die "unknown step: $step" ;;
esac
