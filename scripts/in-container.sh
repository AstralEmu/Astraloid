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

# Build the React UI that the app loads from its assets. The bundles are
# generated, never committed: apply_overlay deletes them, so rebuild them here
# before m reads asset_dirs. Node.js >= 22.12 is required (Vite 8).
build_ui() {
    local app=/tree/vendor/extra/thor-assistant
    local ui=$app/ui
    local assets=$app/assets
    local version major minor
    if [ ! -f "$ui/package.json" ] || [ ! -f "$ui/package-lock.json" ]; then
        die "Thor Assistant UI sources are missing from $ui"
    fi
    command -v node >/dev/null 2>&1 || die "node is missing from the build image"
    command -v npm >/dev/null 2>&1 || die "npm is missing from the build image"
    version=$(node -p 'process.versions.node') \
        || die "cannot read the Node.js version"
    major=${version%%.*}
    minor=${version#*.}
    minor=${minor%%.*}
    if (( major < 22 || (major == 22 && minor < 12) )); then
        die "Node.js >= 22.12 is required to build the Thor Assistant UI, found $version"
    fi
    ( cd "$ui" && npm ci --no-audit --no-fund && npm run build ) \
        || die "Thor Assistant UI build failed"
    [ -s "$ui/dist/index.html" ] \
        || die "the Thor Assistant UI build produced no dist/index.html"
    mkdir -p "$assets"
    cp "$ui/dist/index.html" "$assets/assistant.html"
    cp "$ui/dist/index.html" "$assets/mapping.html"
    cp /astraloid/docs/thor-assistant-third-party-notices.md "$assets/THIRD_PARTY_NOTICES.txt" \
        || die "the third-party notices are missing from the repository"
}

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
    # Downloads pinned by SHA-256; apply_overlay deletes them, so fetch afterwards.
    bash /astraloid/overlay/apps/fetch-apps.sh /tree/vendor/extra/apps \
        || die "cannot fetch the preinstalled apps"
    build_ui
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
