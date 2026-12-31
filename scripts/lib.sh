# shellcheck shell=bash
# SPDX-License-Identifier: MPL-2.0
# Functions shared by the build steps; sourced, never executed.

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Free space of the filesystem holding a path, in GiB.
free_space_gib() { # <path>
    local kib
    kib=$(df -Pk "$1" | awk 'NR == 2 { print $4 }')
    case $kib in
        ''|*[!0-9]*) die "cannot read the free space of $1" ;;
    esac
    echo $(( kib / 1048576 ))
}

# Fail before a long sync or build when the disk cannot hold it.
check_disk_space() { # <path> <required GiB>
    local have need
    have=$(free_space_gib "$1")
    need=$2
    case $need in
        ''|*[!0-9]*) die "invalid disk space requirement: $need" ;;
    esac
    if (( have < need )); then
        die "not enough disk space in $1: need ${need} GiB, have ${have} GiB"
    fi
}

# Parallel jobs: one per CPU, capped by memory (RAM + half of swap, 3 GiB per job).
default_jobs() { # <meminfo file> <cpu count>
    local by_mem
    by_mem=$(awk '/^MemTotal:/{r=$2} /^SwapTotal:/{s=$2} END{print int((r + s / 2) / (3 * 1048576))}' "$1")
    (( by_mem < 1 )) && by_mem=1
    echo $(( by_mem < $2 ? by_mem : $2 ))
}

# Proxy variables a container can use: a proxy listening on the host loopback is
# unreachable from inside, so it is not forwarded.
container_proxy_args() {
    local name value
    for name in http_proxy https_proxy no_proxy HTTP_PROXY HTTPS_PROXY NO_PROXY; do
        value=${!name:-}
        [ -n "$value" ] || continue
        case ${name,,} in
            no_proxy) ;;
            *) [[ $value =~ ^([a-z0-9]+://)?([^@/]*@)?(localhost|127\.|\[::1\]) ]] && continue ;;
        esac
        printf '%s\n' -e "$name=$value"
    done
}

# Put the Astraloid files into a LineageOS tree. Copies (Soong ignores symlinked
# directories) and deletes what no longer exists in the repository.
apply_overlay() { # <repository> <tree>
    mkdir -p "$2/.repo/local_manifests" "$2/vendor/extra"
    cp "$1/manifests/astraloid.xml" "$2/.repo/local_manifests/astraloid.xml"
    rsync -a --delete "$1/overlay/" "$2/vendor/extra/"
}

# The kernel config fragment is a file of the repository, but TARGET_KERNEL_CONFIG
# names configs relative to <kernel source>/arch/<arch>/configs, so the build must
# place it there before the kernel configuration is generated. An already present
# copy is overwritten; in the kernel project it stays an untracked file, which
# repo sync leaves alone.
copy_kernel_config() { # <repository> <tree> <kernel source> <arch>
    local source=$1/overlay/kernel/astraloid.config target
    [ -f "$source" ] || die "overlay/kernel/astraloid.config is missing from $1"
    [ -n "$3" ] || die "the kernel source is empty: TARGET_KERNEL_SOURCE is not set"
    [ -n "$4" ] || die "the kernel architecture is empty: KERNEL_ARCH is not set"
    case $3 in
        /*) target=$3/arch/$4/configs ;;
        *) target=$2/$3/arch/$4/configs ;;
    esac
    [ -d "$target" ] || die "$target is missing: the kernel source is not synced"
    install -m 0644 -- "$source" "$target/astraloid.config" \
        || die "cannot install the kernel config fragment in $target"
    cmp -s -- "$source" "$target/astraloid.config" \
        || die "the kernel config fragment copy in $target differs from the repository"
}

# The generator of the upstream boot animation copies TARGET_BOOTANIMATION through its command
# line only: the file is no input of the build rule, so an incremental build never regenerates the
# animation when only its content changed (run 48912463576 shipped the previous one). The
# generated copy is removed when the content of ours differs from the one built last time.
refresh_bootanimation() { # <repository> <tree>
    local source=$1/overlay/branding/bootanimation.zip stamp=$2/out/.astraloid-bootanimation.sha256 sum
    [ -f "$source" ] || die "overlay/branding/bootanimation.zip is missing from $1"
    sum=$(sha256sum -- "$source" | cut -d' ' -f1) || die "cannot hash $source"
    if [ -f "$stamp" ] && [ "$(cat -- "$stamp")" = "$sum" ]; then
        return 0
    fi
    rm -rf -- "$2/out/soong/.intermediates/vendor/lineage/bootanimation" \
        || die "cannot remove the generated boot animation of $2"
    mkdir -p "$2/out" || die "cannot create $2/out"
    printf '%s\n' "$sum" > "$stamp" || die "cannot write $stamp"
}

# Undo the recovery branding: repo sync refuses to update a project with local changes.
restore_recovery() { # <tree>
    if [ -e "$1/hardware/ayn/.git" ]; then
        git -C "$1/hardware/ayn" checkout -q -- services/recovery_rgb \
            || die "cannot restore hardware/ayn/services/recovery_rgb"
    fi
    [ -e "$1/bootable/recovery/.git" ] || return 0
    git -C "$1/bootable/recovery" checkout -q -- . || die "cannot restore bootable/recovery"
}

# The recovery colors are constants of its C++ code and LineageOS offers no overlay for
# them, so this is the one place Astraloid patches upstream sources.
brand_recovery() { # <repository> <tree>
    local art=$1/overlay/branding/recovery rec=$2/bootable/recovery
    [ -e "$rec/.git" ] || die "bootable/recovery is missing from $2: the sync did not complete"
    restore_recovery "$2"
    git -C "$rec" apply "$art/colors.patch" \
        || die "the recovery color patch no longer applies: update overlay/branding/recovery/colors.patch"
    git -C "$2/hardware/ayn" apply "$art/led.patch" \
        || die "the recovery LED patch no longer applies: update overlay/branding/recovery/led.patch"
    python3 "$1/scripts/recovery-images.py" "$art" "$rec" || die "cannot brand the recovery pictures"
}

# Undo the launcher patch, for the same reason as restore_recovery.
restore_launcher() { # <tree>
    [ -e "$1/packages/apps/Launcher3/.git" ] || return 0
    git -C "$1/packages/apps/Launcher3" checkout -q -- . \
        || die "cannot restore packages/apps/Launcher3"
    # Files a patch created are untracked, and checkout leaves them: the next apply would stop.
    git -C "$1/packages/apps/Launcher3" clean -q -f -d \
        || die "cannot remove the files added to packages/apps/Launcher3"
}

# The launcher has no hook to add a menu entry or to hide a component from outside, so its
# sources are patched. Every patch of overlay/branding/launcher is applied in sorted order; one
# that no longer applies stops the build rather than ship a launcher without the change.
# apply_launcher_patches only applies: a linux_modules build puts the module patches on the same
# project first, and an undo here would take them off (scripts/module-engine.sh).
apply_launcher_patches() { # <repository> <tree>
    local tree=$2 launcher=$2/packages/apps/Launcher3 patches=$1/overlay/branding/launcher patch
    [ -e "$launcher/.git" ] || die "packages/apps/Launcher3 is missing from $tree: the sync did not complete"
    set -- "$patches"/*.patch
    [ -e "$1" ] || die "no launcher patch in $patches"
    for patch in "$@"; do
        # The two launchers the build can sync (the LineageOS one and the PC Launcher3 of
        # the linux module, marker src/com/android/launcher3/model/LinuxApps.kt) may
        # diverge inside the region of a patch. A copy under overlay/branding/launcher-fork/
        # with the same name then carries the fork-shaped context and replaces it for the
        # fork; a stale fork copy stops the build like any other patch.
        fork=$patches/../launcher-fork/${patch##*/}
        if [ -e "$fork" ] && [ -f "$launcher/src/com/android/launcher3/model/LinuxApps.kt" ]; then
            git -C "$launcher" apply "$fork" \
                || die "the launcher fork patch $fork no longer applies: regenerate it from the fork tree"
        else
            git -C "$launcher" apply "$patch" \
                || die "the launcher patch $patch no longer applies: regenerate it from the synced tree"
        fi
    done
}

patch_launcher() { # <repository> <tree>
    restore_launcher "$2"
    apply_launcher_patches "$1" "$2"
}

# Undo the Settings patch, for the same reason as restore_recovery.
restore_settings() { # <tree>
    [ -e "$1/packages/apps/Settings/.git" ] || return 0
    git -C "$1/packages/apps/Settings" checkout -q -- . \
        || die "cannot restore packages/apps/Settings"
    git -C "$1/packages/apps/Settings" clean -q -f -d \
        || die "cannot remove the files added to packages/apps/Settings"
}

# Android Settings shows the LineageOS build string as the version; the release of this
# repository is its own (ro.astraloid.release), so the preference is patched. Every patch of
# overlay/branding/settings is applied in sorted order; one that no longer applies stops the
# build rather than ship a version row that lies.
# apply_settings_patches only applies, like apply_launcher_patches: a linux_modules build has the
# module patches on the same project at that point (scripts/module-engine.sh).
apply_settings_patches() { # <repository> <tree>
    local tree=$2 settings=$2/packages/apps/Settings patches=$1/overlay/branding/settings patch
    [ -e "$settings/.git" ] || die "packages/apps/Settings is missing from $tree: the sync did not complete"
    set -- "$patches"/*.patch
    [ -e "$1" ] || die "no Settings patch in $patches"
    for patch in "$@"; do
        git -C "$settings" apply "$patch" \
            || die "the Settings patch $patch no longer applies: regenerate it from the synced tree"
    done
}

patch_settings() { # <repository> <tree>
    restore_settings "$2"
    apply_settings_patches "$1" "$2"
}

# Undo the diagnostics removal, for the same reason as restore_recovery.
restore_diagnostics() { # <tree>
    if [ -e "$1/packages/apps/SetupWizard/.git" ]; then
        git -C "$1/packages/apps/SetupWizard" checkout -q -- . \
            || die "cannot restore packages/apps/SetupWizard"
    fi
    [ -e "$1/vendor/lineage/.git" ] || return 0
    git -C "$1/vendor/lineage" checkout -q -- overlay/common/lineage-sdk \
        || die "cannot restore vendor/lineage/overlay/common/lineage-sdk"
}

# No LineageOS diagnostics: the wizard step that offers them is a hardcoded entry of its script and
# vendor/lineage turns the collection on by default, so both are patched. A patch that no longer
# applies stops the build rather than ship the step again.
remove_diagnostics() { # <repository> <tree>
    local patches=$1/overlay/branding/diagnostics
    restore_diagnostics "$2"
    git -C "$2/packages/apps/SetupWizard" apply "$patches/setupwizard.patch" \
        || die "the setup wizard patch no longer applies: update overlay/branding/diagnostics/setupwizard.patch"
    git -C "$2/vendor/lineage" apply "$patches/vendor-lineage.patch" \
        || die "the diagnostics default patch no longer applies: update overlay/branding/diagnostics/vendor-lineage.patch"
}

# The build names its package after the project. vendor/lineage hardcodes its own name in the
# bacon target, so it is patched: same rules as the framework patches.
restore_package_name() { # <repository> <tree>
    restore_patched_files "$2" "vendor/lineage" "$1"/overlay/branding/package-name/*.patch
}

patch_package_name() { # <repository> <tree>
    local repository=$1 tree=$2 patch=$1/overlay/branding/package-name/vendor-lineage.patch
    [ -e "$tree/vendor/lineage/.git" ] || die "vendor/lineage is missing from $tree: the sync did not complete"
    restore_package_name "$repository" "$tree"
    git -C "$tree/vendor/lineage" apply "$patch" \
        || die "the package name patch no longer applies: update overlay/branding/package-name/vendor-lineage.patch"
    record_patch_targets "$tree" "vendor/lineage" "$patch"
}

# The files a unified diff writes, as paths inside the repository it applies to.
patch_targets() { # <patch>
    sed -n 's|^+++ b/||p' "$1"
}

# Record the target paths of a patch set that just applied, one receipt per project
# under out/: the receipt remembers what this pipeline wrote across the patch
# revisions the tree has seen, so a later restore undoes the leftovers of a dropped
# revision (ROM build 2026-12-31: a stale InputView.java edit still called the
# removed ShellKeyBar.keypadPanelShown() and the build failed with "cannot find
# symbol") while keeping the edits of the project's other patch writers - the
# Linux module integration patches frameworks/base while restore_framework runs
# (scripts/module-engine.sh). Written after the patches applied: a file the set
# created that a later revision drops has no current target to name it.
record_patch_targets() { # <tree> <project> <patch>...
    local tree=$1 project=$2 receipt patch
    shift 2
    receipt=$tree/out/.astraloid-patch-receipts/${project//\//_}
    mkdir -p "$tree/out/.astraloid-patch-receipts" \
        || die "cannot create $tree/out/.astraloid-patch-receipts"
    : > "$receipt" || die "cannot write the patch receipt $receipt"
    for patch in "$@"; do
        [ -e "$patch" ] || continue
        patch_targets "$patch" >> "$receipt" \
            || die "cannot record the targets of $patch in $receipt"
    done
}

# Undo the framework patches, for the same reason as restore_recovery: repo sync refuses to
# update a project with local changes. Only the files this pipeline wrote are restored (the
# current patch targets and the ones the receipt remembers), so the edits of the other patch
# writers of the project - the Linux module integration - are kept.
restore_framework() { # <repository> <tree>
    restore_patched_files "$2" "frameworks/base" "$1"/overlay/branding/framework/*.patch
}

# Restore the files this pipeline wrote in a project: the targets of the given patch
# set, plus the ones the receipt under out/ remembers from the older revisions the
# tree has seen, and only those. The leftovers of a dropped revision are undone (a
# stale edit reaches the build otherwise), while the edits of the project's other
# patch writers - the Linux module integration patches frameworks/base while
# restore_framework runs (module-engine.sh) - are never discarded. A tree older
# than the receipts stays on the pre-receipt behaviour: current targets only.
restore_patched_files() { # <tree> <project> <patch>...
    local tree=$1
    local project=$2
    local base=$tree/$project
    local patch path
    shift 2
    [ -e "$base/.git" ] || return 0
    local receipt=$tree/out/.astraloid-patch-receipts/${project//\//_}
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        if git -C "$base" ls-files --error-unmatch -- "$path" >/dev/null 2>&1; then
            git -C "$base" checkout -q -- "$path" \
                || die "cannot restore $project/$path"
        else
            rm -f "$base/$path" || die "cannot remove $project/$path"
        fi
    done < <(
        if [ -e "$receipt" ]; then cat -- "$receipt"; fi
        for patch in "$@"; do
            [ -e "$patch" ] || continue
            patch_targets "$patch"
        done
    )
}

# The keyboard's pin button: LatinIME has no hook for a button, so its sources are patched, like the
# framework's. Same rules as the framework patches: sorted order, undone before a sync, loud when stale.
restore_latinime() { # <repository> <tree>
    restore_patched_files "$2" "packages/inputmethods/LatinIME" "$1"/overlay/branding/latinime/*.patch
}

patch_latinime() { # <repository> <tree>
    local repository=$1 tree=$2 base=$2/packages/inputmethods/LatinIME patches=$1/overlay/branding/latinime patch
    [ -e "$base/.git" ] || die "packages/inputmethods/LatinIME is missing from $tree: the sync did not complete"
    restore_latinime "$repository" "$tree"
    set -- "$patches"/*.patch
    [ -e "$1" ] || die "no LatinIME patch in $patches"
    for patch in "$@"; do
        git -C "$base" apply "$patch" \
            || die "the LatinIME patch $patch no longer applies: regenerate it from the synced tree"
    done
    record_patch_targets "$tree" "packages/inputmethods/LatinIME" "$@"
}

# Every patch of overlay/branding/framework is applied in sorted order, like the launcher ones.
# The framework has no overlay for these choices, so its sources are patched; one that no longer
# applies stops the build rather than ship a ROM without the change.
patch_framework() { # <repository> <tree>
    local repository=$1 tree=$2 base=$2/frameworks/base patches=$1/overlay/branding/framework patch
    [ -e "$base/.git" ] || die "frameworks/base is missing from $tree: the sync did not complete"
    restore_framework "$repository" "$tree"
    set -- "$patches"/*.patch
    [ -e "$1" ] || die "no framework patch in $patches"
    for patch in "$@"; do
        git -C "$base" apply "$patch" \
            || die "the framework patch $patch no longer applies: regenerate it from the synced tree"
    done
    record_patch_targets "$tree" "frameworks/base" "$@"
}

# The Obtainium list entries and the emulation pack: fetched into
# vendor/extra/apps-ast of the tree by overlay/apps-ast/fetch-apps.sh, after
# apply_overlay (which deletes vendor/extra) and once the build variables are
# read. Obtainium and Shizuku themselves are the lineage-linux apps module,
# declared in .github/workflows/build.yml: not fetched here.
fetch_app_list() { # <tree>
    local root
    root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
    bash "$root/overlay/apps-ast/fetch-apps.sh" "$1/vendor/extra/apps-ast"
}


# Open Obtainium when the first-boot wizard ends. Call after remove_diagnostics, which resets the
# wizard sources first.
open_apps_after_setup() { # <repository> <tree>
    git -C "$2/packages/apps/SetupWizard" apply "$1/overlay/apps-ast/setupwizard.patch" \
        || die "the app list wizard patch no longer applies: update overlay/apps-ast/setupwizard.patch"
}

# Undo the app-data neverallow exemption, for the same reason as restore_recovery:
# repo sync refuses to update a project with local changes.
restore_appdata_neverallows() { # <tree>
    [ -e "$1/system/sepolicy/.git" ] || return 0
    # public/attributes is not touched by the current patch, but a build that ran an
    # older revision of it left the file modified in the persistent tree (ROM run
    # 49026611165 failed se_freeze_test on exactly that leftover). The file_contexts
    # test data carries the two entries its lines need: plat_file_contexts_data_test
    # runs checkfc -t and fails on a file_contexts entry without one (ROM run
    # 49040989135).
    git -C "$1/system/sepolicy" checkout -q -- private/domain.te private/mlstrustedsubject.te \
        private/file_contexts public/attributes contexts/file_contexts_test_data \
        || die "cannot restore the system/sepolicy files the app-data exemption patches"
    # The patch also creates private policy files, which checkout cannot remove.
    git -C "$1/system/sepolicy" clean -q -f -- private/astraloid_applist.te \
        private/astraloid_obtainium_prefs.te \
        || die "cannot remove the system/sepolicy private policy files the app-data exemption creates"
}

# Obtainium's preferences live in app_data_file, which the platform neverallows reserve to app
# domains. The prefs helper runs at Obtainium's UID and creates the file with the data directory's
# own context, so only those neverallows stand in its way. The patch declares the two helper
# domains in the platform private policy, which the frozen public API does not cover, and names
# only the prefs type in the eight app-data neverallows (the app list has no private write). A
# system_ext type cannot be named there, and a new public attribute fails se_freeze_test; the
# relabel neverallow stays untouched, docs/apps.md records the compromise. A patch that no longer
# applies stops the build rather than ship
# a ROM where the helper is denied at runtime.
patch_appdata_neverallows() { # <repository> <tree>
    [ -e "$2/system/sepolicy/.git" ] || die "system/sepolicy is missing from $2: the sync did not complete"
    restore_appdata_neverallows "$2"
    git -C "$2/system/sepolicy" apply "$1/overlay/apps-ast/sepolicy/domain-applist.patch" \
        || die "the app-data neverallow patch no longer applies: update overlay/apps-ast/sepolicy/domain-applist.patch"
}

# Apply the app-list patch on the module-integrated policy. Unlike
# patch_appdata_neverallows, nothing is restored first: the module's own
# neverallow patch shares private/domain.te and private/file_contexts with it,
# and a restore here would compile those exemptions away. The astraloid_applist
# domain must stay in the ROM the build produces.
apply_appdata_list() { # <repository> <tree>
    local sep=$2/system/sepolicy
    [ -e "$sep/.git" ] || die "system/sepolicy is missing from $2: the sync did not complete"
    git -C "$sep" apply "$1/overlay/apps-ast/sepolicy/domain-applist.patch" \
        || die "the app-list patch no longer applies on the module policy: update overlay/apps-ast/sepolicy/domain-applist.patch"
}

# Put system/sepolicy back to upstream before a run touches it: the modules patch it too, so a
# file by file restore of the Astraloid patch would leave theirs half applied.
reset_sepolicy() { # <tree>
    [ -e "$1/system/sepolicy/.git" ] || return 0
    git -C "$1/system/sepolicy" checkout -q -- . || die "cannot restore system/sepolicy"
    git -C "$1/system/sepolicy" clean -q -f -d || die "cannot remove the files added to system/sepolicy"
}

# Undo the vold filesystem patch, for the same reason as restore_recovery:
# repo sync refuses to update a project with local changes.
restore_vold() { # <tree>
    [ -e "$1/system/vold/.git" ] || return 0
    git -C "$1/system/vold" checkout -q -- . || die "cannot restore system/vold"
    # The patch also creates files, which checkout cannot remove.
    git -C "$1/system/vold" clean -q -f -- fs/Btrfs.cpp fs/Btrfs.h \
        || die "cannot remove the system/vold sources the filesystem patch creates"
}

# vold mounts NTFS through the FUSE helper and has no btrfs class; the kernel
# now carries both drivers (tk-b611d1), so its sources are patched to mount
# btrfs and to reach NTFS through ntfs3. A patch that no longer applies stops
# the build rather than ship a ROM where the volumes do not mount.
patch_vold() { # <repository> <tree>
    local vold=$2/system/vold
    [ -e "$vold/.git" ] || die "system/vold is missing from $2: the sync did not complete"
    restore_vold "$2"
    git -C "$vold" apply "$1/overlay/vold/vold-mount-btrfs-ntfs3.patch" \
        || die "the vold filesystem patch no longer applies: regenerate overlay/vold/vold-mount-btrfs-ntfs3.patch from the synced tree"
}

# Undo the Updater patch, for the same reason as restore_recovery: repo sync refuses to
# update a project with local changes. Only the files the patch writes are restored.
restore_updater() { # <repository> <tree>
    restore_patched_files "$2" "packages/apps/Updater" "$1"/overlay/updater/*.patch
}

# The Updater shows the release text of the feed and the Astraloid version instead of the
# LineageOS one, which no overlay can reach inside the code: its sources are patched at build
# time, like the framework's. Undone before a sync; one that no longer applies stops the build.
patch_updater() { # <repository> <tree>
    local repository=$1 tree=$2 base=$2/packages/apps/Updater patches=$1/overlay/updater patch
    [ -e "$base/.git" ] || die "packages/apps/Updater is missing from $tree: the sync did not complete"
    restore_updater "$repository" "$tree"
    set -- "$patches"/*.patch
    [ -e "$1" ] || die "no Updater patch in $patches"
    for patch in "$@"; do
        git -C "$base" apply "$patch" \
            || die "the Updater patch $patch no longer applies: regenerate it from the synced tree"
    done
    record_patch_targets "$tree" "packages/apps/Updater" "$@"
}

# Print name, path and revision of every <project> of a manifest, as TSV.
manifest_projects() { # <manifest.xml>
    python3 - "$1" <<'PY'
import sys
import xml.etree.ElementTree as ET

for project in ET.parse(sys.argv[1]).getroot().iter("project"):
    name = project.get("name", "")
    print(name, project.get("path") or name, project.get("revision", ""), sep="\t")
PY
}

# Upstream includes vendor/extra from vendor/lineage: without that include our
# overlay is silently ignored, so a sync must stop here instead of "succeeding".
verify_overlay_include() { # <tree>
    [ -d "$1/vendor/lineage/config" ] \
        || die "vendor/lineage is missing from $1: the sync did not complete"
    grep -Rqs --include='*.mk' 'vendor/extra/' "$1/vendor/lineage/config" \
        || die "LineageOS no longer includes vendor/extra: the Astraloid overlay would be ignored"
}

# The release version the build bakes into ro.astraloid.release. It is read back from the product
# configuration, never trusted: soong_ui prints the whole PRODUCT_PRODUCT_PROPERTIES list on one
# line (build/soong/cmd/soong_ui/main.go, dumpVar: fmt.Println of the kati value), so the property
# is matched as a word of that list. A whole-line match never finds it (run 49405071803).
verify_release_property() { # <properties dump> <release version>
    local want
    [ -n "$2" ] || die "no release version to look for in PRODUCT_PRODUCT_PROPERTIES"
    want=ro.astraloid.release=$2
    printf '%s\n' "$1" | tr -s '[:space:]' '\n' | grep -Fxq -- "$want" \
        || die "$want is not in PRODUCT_PRODUCT_PROPERTIES"
}

# Every project of the local manifest must exist in the sources.
verify_tree_projects() { # <manifest.xml> <tree>
    local projects name path _
    projects=$(manifest_projects "$1") || die "cannot parse manifest $1"
    while IFS=$'\t' read -r name path _; do
        if [ -n "$name" ] && [ ! -e "$2/$path/.git" ]; then
            die "manifest project $name ($path) is missing from the tree"
        fi
    done <<< "$projects"
}

# A project present in our manifest but absent from repo manifest -r means the
# upstream manifest or the sync dropped it.
verify_synced_manifest() { # <our manifest> <repo manifest -r>
    local ours synced name path _
    local -A present=()
    ours=$(manifest_projects "$1") || die "cannot parse manifest $1"
    synced=$(manifest_projects "$2") || die "cannot parse manifest $2"
    while IFS=$'\t' read -r name _; do
        if [ -n "$name" ]; then present[$name]=1; fi
    done <<< "$synced"
    while IFS=$'\t' read -r name path _; do
        [ -n "$name" ] || continue
        [ -n "${present[$name]:-}" ] \
            || die "manifest project $name ($path) disappeared from repo manifest -r"
    done <<< "$ours"
}

# Run a resumable network command, retrying when it fails. repo sync keeps what it
# already fetched, so an attempt after a dropped connection continues instead of
# restarting; the last failure is fatal, never swallowed.
retry_network() { # <attempts> <delay seconds> <command...>
    local attempts=$1 delay=$2 n=1
    shift 2
    until "$@"; do
        (( n < attempts )) || die "$* failed after $attempts attempts"
        printf 'attempt %d/%d failed, retrying in %ds: %s\n' "$n" "$attempts" "$((delay * n))" "$*" >&2
        (( delay == 0 )) || sleep "$((delay * n))"
        n=$((n + 1))
    done
}

# A repo sync stopped by --fail-fast leaves project git directories that were created but
# never filled, and every later sync then dies with "not a git repository" on a different
# project each time. Remove the ones git does not recognise (they are only a cache of the
# remote, repo recreates and refetches them); a valid one is never touched.
remove_broken_project_gits() { # <tree>
    local dir gitdir
    for dir in "$1/.repo/projects" "$1/.repo/project-objects"; do
        [ -d "$dir" ] || continue
        while IFS= read -r gitdir; do
            if ! git --git-dir="$gitdir" rev-parse --git-dir >/dev/null 2>&1; then
                printf 'removing the unusable project git directory %s\n' "$gitdir" >&2
                rm -rf -- "$gitdir"
            fi
        done < <(find "$dir" -type d -name '*.git' -prune)
    done
}

# A repo sync killed mid-fetch leaves lock files in the project git directories (shallow.lock,
# index.lock, ...) and every later sync then dies with "Unable to create '...': File exists"
# until someone removes them by hand. One process writes the tree (one build step at a time in
# the build container), so a lock found before a sync attempt has no owner: remove it. Never
# called while a sync runs.
remove_stale_locks() { # <tree>
    local dir lock
    for dir in "$1/.repo/projects" "$1/.repo/project-objects"; do
        [ -d "$dir" ] || continue
        while IFS= read -r lock; do
            printf 'removing the stale lock %s\n' "$lock" >&2
            rm -f -- "$lock"
        done < <(find "$dir" -name '*.lock' -type f -print)
    done
}

# Compiler cache: the build image ships ccache and the Android build uses it when USE_CCACHE and
# CCACHE_EXEC are set (build/make/core/ccache.mk). The cache directory persists between runs,
# so a second build recompiles only what changed. An empty size leaves the cache's own limit
# alone: a cache the host already configures (CCACHE_DIR) keeps its settings.
setup_ccache() { # <max size in GiB, or empty>
    local exec
    [[ -z $1 || $1 =~ ^[1-9][0-9]*$ ]] || die "the ccache size must be a positive number of GiB: $1"
    exec=$(command -v ccache) || die "ccache is not installed in the build image"
    export USE_CCACHE=1 CCACHE_EXEC=$exec CCACHE_DIR=${CCACHE_DIR:-$HOME/.ccache}
    [ -z "$1" ] || "$exec" --max-size "${1}G" >/dev/null || die "cannot set the ccache size"
}

# Record the exact revisions of this sync for the build artifact.
write_synced_manifest() { # <tree> <output>
    ( cd "$1" && repo manifest -r -o "$2" ) \
        || die "repo manifest -r failed: cannot record the synced revisions"
}

# docs/ is a symlink to the wiki checkout kept next to the repository. The build
# container mounts only the repository, so that symlink dangles inside it. Print the
# mount arguments that make it resolve there: the target at the path the link names.
docs_mount_args() { # <repository>
    [ -L "$1/docs" ] || return 0
    local target text mount
    target=$(readlink -f "$1/docs") || die "cannot resolve $1/docs"
    [ -d "$target" ] || die "$1/docs points to a missing directory: $target"
    text=$(readlink "$1/docs")
    case $text in
        /*) mount=$text ;;
        *) mount=$(realpath -m "/$text") || die "cannot resolve the container path of $1/docs" ;;
    esac
    printf '%s\n' -v "$target:$mount:ro"
}

# Signing (L5). A release build signs with the private keys of one directory outside the
# repository (ASTRALOID_KEYS_DIR, default $HOME/.android-certs: a lineage-priv keys directory
# with its keys.mk). It is mounted read-only on vendor/lineage-priv/keys, which
# vendor/lineage/config/common.mk includes when present: the keys are never copied. Without
# them the build stops; a build signed with the public AOSP test keys is asked for with
# ASTRALOID_SIGNING=test.
signing_mode() {
    case ${ASTRALOID_SIGNING:-release} in
        release|test) printf '%s\n' "${ASTRALOID_SIGNING:-release}" ;;
        *) die "ASTRALOID_SIGNING must be release or test: $ASTRALOID_SIGNING" ;;
    esac
}

# Fingerprint of the signing material of a build: the mode, and for a release build every
# file of the keys directory. A build tree is reused between runs and ninja records no
# dependency on those files, so an APK signed with a previous key set would be installed as
# is; the build compares this fingerprint with the one it left in the tree and drops the
# intermediates of the signed modules when it changed (refresh_signing_stamp).
signing_fingerprint() { # <mode> [<keys-directory>]
    local mode=$1 dir=${2:-} file
    [ "$mode" = test ] && { printf 'test\n'; return 0; }
    [ -d "$dir" ] || die "no signing keys directory to fingerprint: $dir"
    {
        for file in keys.mk platform.pk8 platform.x509.pem shared.pk8 shared.x509.pem \
            media.pk8 media.x509.pem releasekey.pk8 releasekey.x509.pem; do
            [ -f "$dir/$file" ] || continue
            printf '%s %s\n' "$file" "$(sha256sum < "$dir/$file" | cut -d' ' -f1)"
        done
    } | sha256sum | cut -d' ' -f1
}

# Print the container arguments of the signing mode, one per line.
signing_args() { # <repository> <tree>
    local mode dir repo file
    mode=$(signing_mode) || exit 1
    if [ "$mode" = test ]; then
        printf '%s\n' -e ASTRALOID_SIGNING=test
        return 0
    fi
    dir=${ASTRALOID_KEYS_DIR:-$HOME/.android-certs}
    [[ $dir = /* ]] || die "ASTRALOID_KEYS_DIR must be an absolute path: $dir"
    [ -d "$dir" ] \
        || die "no signing keys at $dir: set ASTRALOID_KEYS_DIR, or ASTRALOID_SIGNING=test for a development build"
    dir=$(realpath -- "$dir") || die "cannot resolve the signing keys directory"
    repo=$(realpath -- "$1") || die "cannot resolve $1"
    [[ $dir/ != "$repo"/* ]] || die "the signing keys must stay outside the repository: $dir"
    [[ $dir != *:* ]] || die "the signing keys path cannot hold a colon: $dir"
    for file in keys.mk releasekey.pk8 releasekey.x509.pem; do
        [ -s "$dir/$file" ] \
            || die "incomplete signing keys: $file is missing or empty in $dir (ASTRALOID_SIGNING=test builds without them)"
    done
    # Created by this user, so the engine does not create the mount point as another one.
    mkdir -p "$2/vendor/lineage-priv/keys" || die "cannot create the keys mount point in $2"
    printf '%s\n' -v "$dir:/tree/vendor/lineage-priv/keys:ro" -e ASTRALOID_SIGNING=release
}

# Release signing, and with it the key directory of the runner, is reserved for the two
# reviewed refs (audit tk-65d43f F12/F13, tk-376a86): refs/heads/main and refs/heads/flow.
# Every other ref builds with the AOSP test keys, and is refused when release was asked
# for: the runner holds the private keys, and any script of any other ref would run
# beside them (the runner takes the workflow file of the ref it runs).
signing_keys_allowed() { # <ref>; exit 0 when the signing keys of the runner may reach the build
    case $1 in
        refs/heads/main|refs/heads/flow) return 0 ;;
    esac
    return 1
}

signing_ref_gate() { # <ref> [<requested mode>]; prints the signing mode the ref may build with
    local ref=$1 mode=${2:-release}
    if signing_keys_allowed "$ref"; then
        printf '%s\n' "$mode"
        return 0
    fi
    if [ "$mode" = test ]; then
        printf 'test\n'
    else
        die "release signing is reserved for refs/heads/main and refs/heads/flow: $ref (ask signing=test for a development build)"
    fi
}

# The product configuration has the last word on the certificate: stop when it does not
# match the mode asked for (keys.mk not included, or keys left in the tree).
verify_signing() { # <mode> <DEFAULT_SYSTEM_DEV_CERTIFICATE>
    case $1:$2 in
        release:vendor/lineage-priv/keys/*) ;;
        release:*) die "release build, but the product signs with '$2' instead of the keys of vendor/lineage-priv/keys" ;;
        test:build/make/target/product/security/testkey) ;;
        test:*) die "test build, but the product signs with '$2' instead of the AOSP test key" ;;
        *) die "unknown signing mode: $1" ;;
    esac
}

# The Thor product. The build entry point and the deploy helper share this
# single default; ASTRALOID_DEVICE overrides it.
default_device() { printf '%s\n' "${ASTRALOID_DEVICE:-odin2thor}"; }

# ASTRALOID_HOME default, shared by the entry point and the deploy helper.
default_astraloid_home() { printf '%s\n' "${ASTRALOID_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/astraloid}"; }

# Product output directory of the configured build.
product_out_dir() { # <astraloid home>
    printf '%s/tree/out/target/product/%s\n' "$1" "$(default_device)"
}

# Name of the build container of one tree: two builds never share a tree, and a
# container left behind by a killed client can be found and removed.
build_container_name() { # <astraloid home>
    local sum
    sum=$(printf '%s' "$1" | sha256sum) || die "cannot hash $1"
    printf 'astraloid-build-%s\n' "${sum:0:12}"
}

# Records of an overlay module: installed files, package, init service.
module_info() { # <repository> <module>
    python3 "$1/scripts/module-info.py" "$1" "$2"
}
