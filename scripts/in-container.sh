#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Runs inside the build container: /astraloid = this repository, /tree = sources.
set -eo pipefail
# shellcheck source=scripts/lib.sh
source /astraloid/scripts/lib.sh

step=${1:?step}
name=${2:-}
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

# One sync attempt: first drop the project git directories a previous aborted attempt left empty.
repo_sync() {
    remove_broken_project_gits /tree
    remove_stale_locks /tree
    restore_recovery /tree
    restore_launcher /tree
    restore_diagnostics /tree
    restore_framework /astraloid /tree
    restore_latinime /astraloid /tree
    restore_appdata_neverallows /tree
    restore_vold /tree
    restore_updater /astraloid /tree
    repo sync -c --no-clone-bundle --no-tags --optimized-fetch --fail-fast \
        --retry-fetches=3 --force-sync -j"$ASTRALOID_SYNC_JOBS"
}

do_sync() {
    if [ ! -d .repo/manifests ]; then
        repo init -u https://github.com/LineageOS/android.git -b "$ASTRALOID_BRANCH" \
            --git-lfs --depth=1 --no-clone-bundle
    fi
    apply_overlay /astraloid /tree
    retry_network "${ASTRALOID_SYNC_ATTEMPTS:-8}" "${ASTRALOID_SYNC_RETRY_DELAY:-60}" repo_sync
    verify_overlay_include /tree
    verify_tree_projects /astraloid/manifests/astraloid.xml /tree
    write_synced_manifest /tree /tree/.repo/astraloid-synced.xml
    verify_synced_manifest /astraloid/manifests/astraloid.xml /tree/.repo/astraloid-synced.xml
}

# Fetch the preinstalled app artifacts for the current product. apply_overlay
# deletes vendor/extra, so this must run after it; the target ABI selects the
# upstream Obtainium asset and only breakfast knows it.
fetch_prebuilt_apps() {
    local abi
    abi=$(get_build_var TARGET_CPU_ABI) \
        || die "cannot read TARGET_CPU_ABI for the preinstalled apps"
    [ -n "$abi" ] \
        || die "TARGET_CPU_ABI is empty: cannot select the Obtainium APK"
    APPS_ABI=$abi bash /astraloid/overlay/apps/fetch-apps.sh /tree/vendor/extra/apps \
        || die "cannot fetch the preinstalled apps"
}

# A module deployed on a console must carry the same signature as its ROM, so module
# builds follow the same signing mode.
check_signing() {
    local certificate
    certificate=$(get_build_var DEFAULT_SYSTEM_DEV_CERTIFICATE) \
        || die "cannot read DEFAULT_SYSTEM_DEV_CERTIFICATE"
    verify_signing "${ASTRALOID_SIGNING:?}" "$certificate"
}

do_build() {
    [ -f build/envsetup.sh ] || die "no sources in the tree: run the sync step first"
    apply_overlay /astraloid /tree
    verify_overlay_include /tree
    verify_tree_projects /astraloid/manifests/astraloid.xml /tree
    [ -f /tree/.repo/astraloid-synced.xml ] \
        || write_synced_manifest /tree /tree/.repo/astraloid-synced.xml
    verify_synced_manifest /astraloid/manifests/astraloid.xml /tree/.repo/astraloid-synced.xml
    brand_recovery /astraloid /tree
    refresh_bootanimation /astraloid /tree
    patch_launcher /astraloid /tree
    remove_diagnostics /astraloid /tree
    patch_framework /astraloid /tree
    patch_latinime /astraloid /tree
    open_apps_after_setup /astraloid /tree
    patch_appdata_neverallows /astraloid /tree
    patch_vold /astraloid /tree
    patch_updater /astraloid /tree
    build_ui
    setup_ccache "${ASTRALOID_CCACHE_GIB:-}"
    local jobs=${ASTRALOID_JOBS:-$(default_jobs /proc/meminfo "$ASTRALOID_CPUS")}
    # envsetup.sh reads unset variables and returns non-zero internally.
    set +e
    # shellcheck source=/dev/null
    source build/envsetup.sh
    breakfast "$ASTRALOID_DEVICE" "$ASTRALOID_VARIANT" || die "breakfast failed"
    set -e
    # TARGET_KERNEL_CONFIG names the fragment relative to the kernel configs
    # directory, so it is copied there after breakfast (the paths are build
    # variables) and before m generates the kernel configuration. The append
    # lives in overlay/BoardConfigExtra.mk; a build that lost it stops here
    # instead of shipping a kernel without btrfs and ntfs3.
    kernel_source=$(get_build_var TARGET_KERNEL_SOURCE) \
        || die "cannot read TARGET_KERNEL_SOURCE"
    kernel_arch=$(get_build_var KERNEL_ARCH) || die "cannot read KERNEL_ARCH"
    copy_kernel_config /astraloid /tree "$kernel_source" "$kernel_arch"
    kernel_configs=$(get_build_var TARGET_KERNEL_CONFIG | tr -s '[:space:]' ' ') \
        || die "cannot read TARGET_KERNEL_CONFIG"
    case " $kernel_configs " in
        *" astraloid.config "*) ;;
        *) die "TARGET_KERNEL_CONFIG does not name astraloid.config: the kernel fragment would be ignored" ;;
    esac
    check_signing
    # apply_overlay deleted the fetched apps; the target ABI selects the asset.
    fetch_prebuilt_apps
    # The overlay only matters if the product configuration consumed it.
    product_props=$(get_build_var PRODUCT_PRODUCT_PROPERTIES 2>&1) \
        || die "cannot dump PRODUCT_PRODUCT_PROPERTIES"
    if ! grep -q 'ro\.astraloid\.version' <<< "$product_props"; then
        die "the Astraloid overlay is not applied: ro.astraloid.version is absent from PRODUCT_PRODUCT_PROPERTIES"
    fi
    # The Updater shows this release version (ro.astraloid.release); the release job refuses to
    # publish a tag other than the one baked here, so a build that lost it stops now.
    if [ -n "${ASTRALOID_RELEASE_VERSION:-}" ] \
        && ! grep -qx "ro\.astraloid\.release=$ASTRALOID_RELEASE_VERSION" <<< "$product_props"; then
        die "ro.astraloid.release is not $ASTRALOID_RELEASE_VERSION in PRODUCT_PRODUCT_PROPERTIES"
    fi
    m -j"$jobs" bacon
}

# Build one overlay module incrementally in the existing tree (m <module>).
# The installed files are derived from the module's Android.bp, so the deploy
# helper on the host uses the same records.
do_module() {
    local module=${1:-} records jobs key mode path
    [ -n "$module" ] || die "module requires a name"
    [ -f build/envsetup.sh ] || die "no sources in the tree: run the sync step first"
    apply_overlay /astraloid /tree
    verify_overlay_include /tree
    verify_tree_projects /astraloid/manifests/astraloid.xml /tree
    [ -f /tree/.repo/astraloid-synced.xml ] \
        || write_synced_manifest /tree /tree/.repo/astraloid-synced.xml
    verify_synced_manifest /astraloid/manifests/astraloid.xml /tree/.repo/astraloid-synced.xml

    records=$(python3 /astraloid/scripts/module-info.py /astraloid "$module") \
        || die "cannot resolve the overlay module $module"
    # A module whose directory holds a ui/package.json needs the generated UI.
    if printf '%s\n' "$records" | awk -F '\t' '$1 == "UI" { found = 1 } END { exit !found }'; then
        build_ui
    fi

    setup_ccache "${ASTRALOID_CCACHE_GIB:-}"
    jobs=${ASTRALOID_JOBS:-$(default_jobs /proc/meminfo "$ASTRALOID_CPUS")}
    # envsetup.sh reads unset variables and returns non-zero internally.
    set +e
    # shellcheck source=/dev/null
    source build/envsetup.sh
    breakfast "$ASTRALOID_DEVICE" "$ASTRALOID_VARIANT" || die "breakfast failed"
    set -e
    check_signing
    # apply_overlay removed every downloaded prebuilt, and Soong reads the whole
    # overlay whatever the module: all of them are fetched again, once the target
    # ABI is known.
    fetch_prebuilt_apps
    m -j"$jobs" "$module" || die "incremental build of $module failed"

    while IFS=$'\t' read -r key mode path; do
        [ "$key" = INSTALL ] || continue
        [ -f "$ANDROID_PRODUCT_OUT/${path#/}" ] \
            || die "the build did not produce ${path#/}: check the install rules of $module"
        printf 'built: %s (mode %s)\n' "$path" "$mode"
    done <<< "$records"
}

case $step in
    sync) do_sync ;;
    build) do_build ;;
    module) do_module "$name" ;;
    all) do_sync; do_build ;;
    *) die "unknown step: $step" ;;
esac
