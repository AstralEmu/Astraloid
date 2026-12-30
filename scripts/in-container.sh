#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Runs inside the build container: /astraloid = this repository, /tree = sources.
set -eo pipefail
# shellcheck source=scripts/lib.sh
source /astraloid/scripts/lib.sh

phase=${1:?phase}
step=${2:?step}
name=${3:-}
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
    # F1 residual (tk-376a86, audit tk-65d43f): npm and vite run in a scratch copy of
    # the UI sources, on the container's own filesystem and never in /tree, so the
    # dependency code of the lock file cannot write the sources, overlays or assets
    # the compile container builds. Only this function copies the bundles back.
    local scratch
    scratch=$(mktemp -d) || die "cannot create the scratch directory of the UI build"
    rsync -a --exclude node_modules --exclude dist "$ui/" "$scratch/"
    ( cd "$scratch" && npm ci --no-audit --no-fund && npm run build ) \
        || die "Thor Assistant UI build failed"
    [ -s "$scratch/dist/index.html" ] \
        || die "the Thor Assistant UI build produced no dist/index.html"
    mkdir -p "$assets"
    cp "$scratch/dist/index.html" "$assets/assistant.html"
    cp "$scratch/dist/index.html" "$assets/mapping.html"
    # The staleness stamp the compile phase reads, written by this function alone:
    # npm wrote nothing below $ui.
    mkdir -p "$ui/dist" && cp "$scratch/dist/index.html" "$ui/dist/index.html"
    cp /astraloid/docs/thor-assistant-third-party-notices.md "$assets/THIRD_PARTY_NOTICES.txt" \
        || die "the third-party notices are missing from the repository"
    rm -rf -- "$scratch"
}

# The bundles of the prepare phase are built without the signing keys; the
# compile phase must not run npm again. Refuse to start m on missing or stale
# bundles instead of silently shipping an old UI.
verify_built_ui() {
    local app=/tree/vendor/extra/thor-assistant ui assets stamp file stale
    ui=$app/ui
    assets=$app/assets
    stamp=$ui/dist/index.html
    for file in "$stamp" "$assets/assistant.html" "$assets/mapping.html" \
        "$assets/THIRD_PARTY_NOTICES.txt"; do
        [ -s "$file" ] \
            || die "the Thor Assistant UI bundles are missing ($file): the prepare phase builds them"
    done
    stale=$(find "$ui" \( -path "$ui/node_modules" -o -path "$ui/dist" \) -prune -o \
        -type f -newer "$stamp" -print -quit) \
        || die "cannot compare the Thor Assistant UI sources with the bundles"
    [ -z "$stale" ] \
        || die "the Thor Assistant UI bundles are older than $stale: the prepare phase must rebuild them"
}

# One sync attempt: first drop the project git directories a previous aborted attempt left empty.
repo_sync() {
    remove_broken_project_gits /tree
    remove_stale_locks /tree
    restore_recovery /tree
    restore_launcher /tree
restore_settings /tree
    restore_diagnostics /tree
    restore_package_name /astraloid /tree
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

# A build tree is reused between runs (ASTRALOID_HOME persists) and ninja records no
# dependency on the signing material: an APK already built with another key set is installed
# as is, and every signature-only permission of that app is then denied at boot (console
# 156ea02, 2026-12-17: Thor Assistant crashed in a loop). The stamp makes the key set an
# input of the build: when it changes, the intermediates of the signed modules are dropped so
# they are compiled and signed again.
refresh_signing_stamp() { # <repository> <tree> [<module>...]
    local repo=$1 tree=$2 want module stamp
    shift 2
    want=$(signing_fingerprint "${ASTRALOID_SIGNING:?}" "$tree/vendor/lineage-priv/keys") \
        || die "cannot fingerprint the signing keys"
    if [ "$#" -eq 0 ]; then
        # shellcheck disable=SC2046
        set -- $(python3 "$repo/scripts/module-info.py" "$repo" --signed)
    fi
    mkdir -p "$tree/out/.astraloid-signing" || die "cannot create $tree/out/.astraloid-signing"
    # One stamp per module: a module build must not hide a stale module from the next
    # full build, and a full build must not drop the modules it just rebuilt.
    for module in "$@"; do
        stamp=$tree/out/.astraloid-signing/$module.sha256
        [ -f "$stamp" ] && [ "$(cat -- "$stamp")" = "$want" ] && continue
        rm -rf -- "$tree/out/target/common/obj/APPS/${module}_intermediates" \
            "$tree"/out/target/product/*/obj/APPS/"${module}_intermediates" 2>/dev/null || true
        if [ -d "$tree/out/soong/.intermediates/vendor/extra" ]; then
            find "$tree/out/soong/.intermediates/vendor/extra" -type d -name "$module" -prune \
                -exec rm -rf -- {} + 2>/dev/null || true
        fi
        printf '%s\n' "$want" > "$stamp" || die "cannot write $stamp"
    done
}

# A module deployed on a console must carry the same signature as its ROM, so module
# builds follow the same signing mode.
check_signing() {
    local certificate
    certificate=$(get_build_var DEFAULT_SYSTEM_DEV_CERTIFICATE) \
        || die "cannot read DEFAULT_SYSTEM_DEV_CERTIFICATE"
    verify_signing "${ASTRALOID_SIGNING:?}" "$certificate"
}

# Prepare phase (no signing keys, no writable ccache): copy the overlay, apply
# the tree patches and build the UI from the dependency tree. npm and vite run
# only here.
do_prepare_build() {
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
patch_settings /astraloid /tree
    remove_diagnostics /astraloid /tree
    patch_package_name /astraloid /tree
    patch_framework /astraloid /tree
    patch_latinime /astraloid /tree
    open_apps_after_setup /astraloid /tree
    patch_appdata_neverallows /astraloid /tree
    patch_vold /astraloid /tree
    patch_updater /astraloid /tree
    build_ui
}

# Compile phase: the signing keys and a writable ccache are mounted here, and no
# npm code runs. The bundles of the prepare phase are checked, never rebuilt.
do_build() {
    [ -f build/envsetup.sh ] || die "no sources in the tree: run the sync step first"
    verify_built_ui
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
    refresh_signing_stamp /astraloid /tree
    # apply_overlay deleted the fetched files. The two APKs and the Shizuku
    # server libraries are already in the tree (the apps module applied over it
    # before the build); the Obtainium list and the emulation pack are fetched here.
    fetch_app_list /tree || die "cannot fetch the Obtainium list"
    # The overlay only matters if the product configuration consumed it.
    product_props=$(get_build_var PRODUCT_PRODUCT_PROPERTIES 2>&1) \
        || die "cannot dump PRODUCT_PRODUCT_PROPERTIES"
    if ! grep -q 'ro\.astraloid\.version' <<< "$product_props"; then
        die "the Astraloid overlay is not applied: ro.astraloid.version is absent from PRODUCT_PRODUCT_PROPERTIES"
    fi
    # The Updater shows this release version (ro.astraloid.release); the release job refuses to
    # publish a tag other than the one baked here, so a build that lost it stops now.
    if [ -n "${ASTRALOID_RELEASE_VERSION:-}" ]; then
        verify_release_property "$product_props" "$ASTRALOID_RELEASE_VERSION"
    fi
    m -j"$jobs" bacon
}

# Build one overlay module incrementally in the existing tree (m <module>).
# The installed files are derived from the module's Android.bp, so the deploy
# helper on the host uses the same records.
# Prepare phase of a module build: the overlay work of the ROM, and the UI only
# when an overlay module carries one.
do_prepare_module() {
    local module=${1:-}
    [ -n "$module" ] || die "module requires a name"
    [ -f build/envsetup.sh ] || die "no sources in the tree: run the sync step first"
    apply_overlay /astraloid /tree
    verify_overlay_include /tree
    verify_tree_projects /astraloid/manifests/astraloid.xml /tree
    [ -f /tree/.repo/astraloid-synced.xml ] \
        || write_synced_manifest /tree /tree/.repo/astraloid-synced.xml
    verify_synced_manifest /astraloid/manifests/astraloid.xml /tree/.repo/astraloid-synced.xml
    # apply_overlay deletes every generated bundle and Soong re-reads the whole
    # overlay whatever the module: any module build needs the UI bundles back,
    # not only the module that carries them.
    if [ -n "$(python3 /astraloid/scripts/module-info.py /astraloid --with-ui)" ]; then
        build_ui
    fi
}

# Compile phase of a module build: no npm, and no apply_overlay (it would delete
# the bundles built by the prepare phase).
do_module() {
    local module=${1:-} records jobs key mode path
    [ -n "$module" ] || die "module requires a name"
    [ -f build/envsetup.sh ] || die "no sources in the tree: run the sync step first"
    if [ -n "$(python3 /astraloid/scripts/module-info.py /astraloid --with-ui)" ]; then
        verify_built_ui
    fi
    records=$(python3 /astraloid/scripts/module-info.py /astraloid "$module") \
        || die "cannot resolve the overlay module $module"

    setup_ccache "${ASTRALOID_CCACHE_GIB:-}"
    jobs=${ASTRALOID_JOBS:-$(default_jobs /proc/meminfo "$ASTRALOID_CPUS")}
    # envsetup.sh reads unset variables and returns non-zero internally.
    set +e
    # shellcheck source=/dev/null
    source build/envsetup.sh
    breakfast "$ASTRALOID_DEVICE" "$ASTRALOID_VARIANT" || die "breakfast failed"
    set -e
    check_signing
    refresh_signing_stamp /astraloid /tree "$module"
    # apply_overlay removed the fetched files, and Soong reads the whole overlay
    # whatever the module: the list and the pack are fetched again.
    fetch_app_list /tree || die "cannot fetch the Obtainium list"
    m -j"$jobs" "$module" || die "incremental build of $module failed"

    while IFS=$'\t' read -r key mode path; do
        [ "$key" = INSTALL ] || continue
        [ -f "$ANDROID_PRODUCT_OUT/${path#/}" ] \
            || die "the build did not produce ${path#/}: check the install rules of $module"
        printf 'built: %s (mode %s)\n' "$path" "$mode"
    done <<< "$records"
}

do_check() {
    /astraloid/scripts/check-product.sh "/tree/out/target/product/${ASTRALOID_DEVICE:?}" /astraloid
}

case $phase:$step in
    check:check) do_check ;;
    prepare:sync) do_sync ;;
    prepare:build) do_prepare_build ;;
    prepare:all) do_sync; do_prepare_build ;;
    prepare:module) do_prepare_module "$name" ;;
    compile:build|compile:all) do_build ;;
    compile:module) do_module "$name" ;;
    *) die "unknown phase or step: $phase $step" ;;
esac
