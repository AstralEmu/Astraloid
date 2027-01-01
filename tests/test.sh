#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Host-side tests of the build helpers (no Android sources needed).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
# Keep test temporaries on the build disk (CI sets the same path).
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

check() { [ "$2" = "$3" ] || die "$1: expected $3, got $2"; }

expect_failure() { # <label> <expected message> <command...>
    local label=$1 want=$2 out rc
    shift 2
    set +e
    out=$("$@" 2>&1)
    rc=$?
    set -e
    (( rc != 0 )) || die "$label: expected a failure"
    [[ $out == *"$want"* ]] || die "$label: missing '$want' in: $out"
}

printf 'MemTotal: %d kB\nSwapTotal: %d kB\n' $((48 * 1048576)) $((24 * 1048576)) > "$tmp/mem"
check "memory bound" "$(default_jobs "$tmp/mem" 64)" 20
check "cpu bound" "$(default_jobs "$tmp/mem" 8)" 8
printf 'MemTotal: 1024 kB\nSwapTotal: 0 kB\n' > "$tmp/mem"
check "at least one job" "$(default_jobs "$tmp/mem" 8)" 1

mkdir -p "$tmp/tree/vendor/extra"
touch "$tmp/tree/vendor/extra/stale"
apply_overlay "$root" "$tmp/tree"
[ ! -e "$tmp/tree/vendor/extra/stale" ] || die "stale overlay file kept"
cmp "$root/overlay/product.mk" "$tmp/tree/vendor/extra/product.mk"
cmp "$root/manifests/astraloid.xml" "$tmp/tree/.repo/local_manifests/astraloid.xml"
python3 -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' "$root/manifests/astraloid.xml"

# Network retries: a command that fails twice then succeeds is retried; a permanent failure is fatal.
cat > "$tmp/flaky.sh" <<'SH'
n=$(cat "$1" 2>/dev/null || echo 0)
echo $((n + 1)) > "$1"
[ "$n" -ge "$2" ]
SH
rm -f "$tmp/count"
retry_network 5 0 bash "$tmp/flaky.sh" "$tmp/count" 2 2>/dev/null
check "attempts used" "$(cat "$tmp/count")" 3
rm -f "$tmp/count"
expect_failure "permanent network failure" "failed after 3 attempts" \
    retry_network 3 0 bash "$tmp/flaky.sh" "$tmp/count" 99
check "attempts bounded" "$(cat "$tmp/count")" 3

# Broken project git directories left by an aborted sync are removed, valid ones are kept.
mkdir -p "$tmp/tree-gits/.repo/projects/prebuilts" "$tmp/tree-gits/.repo/project-objects/prebuilts"
git init -q --bare "$tmp/tree-gits/.repo/projects/prebuilts/good.git"
git init -q --bare "$tmp/tree-gits/.repo/project-objects/prebuilts/good.git"
mkdir "$tmp/tree-gits/.repo/projects/prebuilts/empty.git"
mkdir -p "$tmp/tree-gits/.repo/project-objects/prebuilts/half.git/objects"
remove_broken_project_gits "$tmp/tree-gits" 2>/dev/null
[ ! -e "$tmp/tree-gits/.repo/projects/prebuilts/empty.git" ] || die "an empty project git directory was kept"
[ ! -e "$tmp/tree-gits/.repo/project-objects/prebuilts/half.git" ] || die "a half-created object directory was kept"
[ -f "$tmp/tree-gits/.repo/projects/prebuilts/good.git/HEAD" ] || die "a valid project git directory was removed"
[ -f "$tmp/tree-gits/.repo/project-objects/prebuilts/good.git/HEAD" ] || die "a valid object directory was removed"
remove_broken_project_gits "$tmp/no-such-tree"

# Lock files left by a killed sync are removed before the next attempt; nothing else is touched.
touch "$tmp/tree-gits/.repo/projects/prebuilts/good.git/shallow.lock" \
    "$tmp/tree-gits/.repo/project-objects/prebuilts/good.git/index.lock"
remove_stale_locks "$tmp/tree-gits" 2>/dev/null
[ ! -e "$tmp/tree-gits/.repo/projects/prebuilts/good.git/shallow.lock" ] || die "a stale lock was kept"
[ ! -e "$tmp/tree-gits/.repo/project-objects/prebuilts/good.git/index.lock" ] || die "a stale object lock was kept"
[ -f "$tmp/tree-gits/.repo/projects/prebuilts/good.git/HEAD" ] || die "the lock cleanup removed a valid project git directory"
remove_stale_locks "$tmp/no-such-tree"

# The build container mounts only the repository: the docs/ symlink must be given a
# mount of its target at the path the link names, or the build cannot read the wiki.
mkdir -p "$tmp/wiki-src" "$tmp/repo-with-docs"
ln -s ../wiki-src "$tmp/repo-with-docs/docs"
check "docs mount" "$(docs_mount_args "$tmp/repo-with-docs" | tr '\n' ' ')" "-v $tmp/wiki-src:/wiki-src:ro "
check "no docs mount" "$(docs_mount_args "$tmp")" ""
mkdir -p "$tmp/repo-dangling"; ln -s ../no-such-wiki "$tmp/repo-dangling/docs"
expect_failure "dangling docs symlink" "points to a missing directory" \
    docs_mount_args "$tmp/repo-dangling"

# ccache: enabled with the requested size, refused when absent or when the size is not a number.
mkdir -p "$tmp/ccbin"
cat > "$tmp/ccbin/ccache" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CC_LOG"
SH
chmod +x "$tmp/ccbin/ccache"
cat > "$tmp/cc-enabled.sh" <<'SH'
source "$1"
setup_ccache 7
printf '%s %s %s' "$USE_CCACHE" "$CCACHE_EXEC" "$CCACHE_DIR"
SH
cc_out=$(env -u CCACHE_DIR -u CCACHE_EXEC CC_LOG="$tmp/cc.log" HOME="$tmp/cchome" PATH="$tmp/ccbin:$PATH" bash "$tmp/cc-enabled.sh" "$root/scripts/lib.sh")
check "ccache environment" "$cc_out" "1 $tmp/ccbin/ccache $tmp/cchome/.ccache"
check "ccache size" "$(cat "$tmp/cc.log")" "--max-size 7G"
: > "$tmp/cc.log"
cat > "$tmp/cc-empty.sh" <<'SH'
source "$1"
setup_ccache ""
SH
env -u CCACHE_DIR CC_LOG="$tmp/cc.log" HOME="$tmp/cchome" PATH="$tmp/ccbin:$PATH" bash "$tmp/cc-empty.sh" "$root/scripts/lib.sh"
check "ccache size untouched when empty" "$(wc -c < "$tmp/cc.log")" 0
expect_failure "ccache size not a number" "positive number of GiB" setup_ccache seven
cat > "$tmp/cc-missing.sh" <<'SH'
source "$1"
setup_ccache 7
SH
expect_failure "ccache missing" "ccache is not installed" \
    env PATH="$tmp/no-such-bin" /usr/bin/bash "$tmp/cc-missing.sh" "$root/scripts/lib.sh"

cat > "$tmp/proxy-check.sh" <<'SH'
source "$1"
container_proxy_args
SH
proxies=$(env -i HTTPS_PROXY=http://127.0.0.1:8899 http_proxy=http://proxy.lan:3128 \
    bash "$tmp/proxy-check.sh" "$root/scripts/lib.sh")
check "loopback proxy dropped" "$proxies" $'-e\nhttp_proxy=http://proxy.lan:3128'

# Disk precheck: a passing path, a clear failure, and the CI home policy.
# A release precheck needs signing keys: placeholders, never the real ones.
mkdir -p "$tmp/keys"
for f in keys.mk releasekey.pk8 releasekey.x509.pem; do echo placeholder > "$tmp/keys/$f"; done
ASTRALOID_HOME="$tmp/home" ASTRALOID_MIN_DISK_GIB=0 ASTRALOID_KEYS_DIR="$tmp/keys" \
    "$root/astraloid" precheck >/dev/null
expect_failure "disk precheck" "not enough disk space in $tmp/home" \
    env ASTRALOID_HOME="$tmp/home" ASTRALOID_MIN_DISK_GIB=999999999 "$root/astraloid" precheck
expect_failure "persistent home required" "ASTRALOID_HOME must point to a persistent directory" \
    env -u ASTRALOID_HOME ASTRALOID_REQUIRE_PERSISTENT_HOME=1 "$root/astraloid" precheck
expect_failure "absolute home" "ASTRALOID_HOME must be an absolute path" \
    env ASTRALOID_HOME=relative "$root/astraloid" precheck

# Overlay include: vendor/extra must stay inherited by vendor/lineage.
mkdir -p "$tmp/tree-lineage/vendor/lineage/config"
cat > "$tmp/tree-lineage/vendor/lineage/config/common.mk" <<'MK'
$(call inherit-product-if-exists, vendor/extra/product.mk)
MK
verify_overlay_include "$tmp/tree-lineage"
printf '# no overlay include\n' > "$tmp/tree-lineage/vendor/lineage/config/common.mk"
expect_failure "overlay include" "LineageOS no longer includes vendor/extra" \
    verify_overlay_include "$tmp/tree-lineage"
expect_failure "missing vendor/lineage" "vendor/lineage is missing" \
    verify_overlay_include "$tmp/empty-tree"

# Build container of a tree: "stop" removes it by name, and only when it exists.
cat > "$tmp/engine" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ENGINE_LOG"
[ "$1 $2" != "container inspect" ] || [ -e "$ENGINE_RUNNING" ]
SH
chmod +x "$tmp/engine"
name=$(build_container_name "$tmp/home")
[ "$name" != "$(build_container_name "$tmp/other-home")" ] || die "two trees share a container name"
: > "$tmp/engine.log"
: > "$tmp/running"
ENGINE_LOG=$tmp/engine.log ENGINE_RUNNING=$tmp/running CONTAINER_ENGINE=$tmp/engine ASTRALOID_HOME=$tmp/home \
    "$root/astraloid" stop >/dev/null
grep -qx "rm -f $name" "$tmp/engine.log" || die "stop did not remove the build container"
: > "$tmp/engine.log"
ENGINE_LOG=$tmp/engine.log ENGINE_RUNNING=$tmp/absent CONTAINER_ENGINE=$tmp/engine ASTRALOID_HOME=$tmp/home \
    "$root/astraloid" stop >/dev/null
if grep -q '^rm ' "$tmp/engine.log"; then die "stop removed a container that does not exist"; fi
grep -qF -- "--name \"\$container\"" "$root/astraloid" || die "the build container has no name"

# Container phases (tk-65d43f): npm and vite run in a prepare container that mounts
# neither the release signing keys nor the writable ccache; m runs in a compile
# container that has both. The split is the fix, so assert the argv of each run.
phase_engine=$tmp/phase-engine
cat > "$phase_engine" <<'SH'
#!/usr/bin/env bash
case ${1:-} in
    --version) printf 'fake-engine 0\n' ;;
    run)
        n=0
        [ ! -f "$PHASE_COUNT" ] || read -r n < "$PHASE_COUNT"
        n=$((n + 1))
        printf '%d\n' "$n" > "$PHASE_COUNT"
        printf '%s\n' "$@" > "$PHASE_ARGS.$n"
        ;;
esac
exit 0
SH
chmod +x "$phase_engine"
mkdir -p "$tmp/phases/keys"
for f in keys.mk releasekey.pk8 releasekey.x509.pem; do printf 'placeholder\n' > "$tmp/phases/keys/$f"; done
PHASE_COUNT=$tmp/phases/count PHASE_ARGS=$tmp/phases/args \
    CONTAINER_ENGINE=$phase_engine ASTRALOID_KEYS_DIR=$tmp/phases/keys \
    ASTRALOID_HOME=$tmp/phases/home ASTRALOID_MIN_DISK_GIB=0 \
    "$root/astraloid" build >/dev/null
[ "$(cat "$tmp/phases/count")" = 2 ] \
    || die "build must run a prepare and a compile container, got $(cat "$tmp/phases/count")"
prepare=$tmp/phases/args.1
compile=$tmp/phases/args.2
mapfile -t prepare_args < "$prepare"
if [ "${prepare_args[-2]}" != prepare ] || [ "${prepare_args[-1]}" != build ]; then
    die "the first container run is not the prepare phase of build"
fi
grep -Fqx -- /astraloid/scripts/in-container.sh "$prepare" \
    || die "the prepare run does not execute in-container.sh"
if grep -qF -- 'vendor/lineage-priv/keys' "$prepare"; then
    die "the signing keys are mounted beside npm in the prepare run"
fi
if grep -qF -- ':/ccache' "$prepare"; then
    die "a writable ccache is mounted beside npm in the prepare run"
fi
if grep -qx -- 'ASTRALOID_SIGNING=release' "$prepare"; then
    die "the prepare run carries the signing mode of the compile run"
fi
grep -Fqx -- compile "$compile" || die "the second container run is not the compile phase"
grep -Fqx -- "$tmp/phases/keys:/tree/vendor/lineage-priv/keys:ro" "$compile" \
    || die "the compile run does not mount the signing keys read-only"
grep -Fqx -- "$tmp/phases/home/ccache:/ccache" "$compile" \
    || die "the compile run does not mount the writable ccache"
grep -Fqx -- 'ASTRALOID_SIGNING=release' "$compile" \
    || die "the compile run does not carry the signing mode"
if grep -Fqx -- prepare "$compile"; then die "the compile run still runs the prepare phase"; fi


# PRODUCT_PRODUCT_PROPERTIES is dumped as one line holding every property (soong_ui dumpVar
# prints the kati value with Println), so the baked release version is matched as a word of
# that list, not as a whole line: run 49405071803 stopped the ROM build on a whole-line test.
props='ro.astraloid.version=abc123 ro.astraloid.release=v1.0 lineage.updater.uri=https://example.invalid/feed'
verify_release_property "$props" v1.0
expect_failure "release property missing" "ro.astraloid.release=v1.0 is not in PRODUCT_PRODUCT_PROPERTIES" \
    verify_release_property 'ro.astraloid.version=abc123' v1.0
expect_failure "release property of another version" "ro.astraloid.release=v1.0 is not in PRODUCT_PRODUCT_PROPERTIES" \
    verify_release_property 'ro.astraloid.version=abc123 ro.astraloid.release=v1.2' v1.0
expect_failure "empty release version" "no release version" verify_release_property "$props" ''

# Manifest projects: present in the tree and still present after repo sync.
cat > "$tmp/ours.xml" <<'XML'
<?xml version="1.0"?>
<manifest>
  <project name="LineageOS/one" path="device/one" revision="lineage-24.0" />
  <project name="LineageOS/two" path="device/two" revision="lineage-24.0" />
</manifest>
XML
mkdir -p "$tmp/tree-projects/device/one" "$tmp/tree-projects/device/two"
: > "$tmp/tree-projects/device/one/.git"
: > "$tmp/tree-projects/device/two/.git"
verify_tree_projects "$tmp/ours.xml" "$tmp/tree-projects"
rm -rf "$tmp/tree-projects/device/two"
expect_failure "missing project in tree" "LineageOS/two" \
    verify_tree_projects "$tmp/ours.xml" "$tmp/tree-projects"

cat > "$tmp/synced.xml" <<'XML'
<?xml version="1.0"?>
<manifest>
  <project name="LineageOS/one" path="device/one" revision="0123456789abcdef0123456789abcdef01234567" />
</manifest>
XML
expect_failure "project disappeared" "disappeared from repo manifest -r" \
    verify_synced_manifest "$tmp/ours.xml" "$tmp/synced.xml"
cat > "$tmp/synced.xml" <<'XML'
<?xml version="1.0"?>
<manifest>
  <project name="LineageOS/one" path="device/one" revision="0123456789abcdef0123456789abcdef01234567" />
  <project name="LineageOS/two" path="device/two" revision="0123456789abcdef0123456789abcdef01234567" />
</manifest>
XML
verify_synced_manifest "$tmp/ours.xml" "$tmp/synced.xml"

printf '<manifest>\n' > "$tmp/broken.xml"
expect_failure "invalid manifest" "cannot parse manifest" \
    verify_tree_projects "$tmp/broken.xml" "$tmp/tree-projects"

# repo manifest -r: the artifact is written, and a repo failure is fatal.
mkdir -p "$tmp/bin" "$tmp/fake-tree"
cat > "$tmp/bin/repo" <<'SH'
#!/usr/bin/env bash
[ "$1" = manifest ] && [ "$2" = -r ] && [ "$3" = -o ] || exit 2
printf '<manifest><project name="LineageOS/one" path="device/one" revision="abc"/></manifest>\n' > "$4"
SH
chmod +x "$tmp/bin/repo"
PATH="$tmp/bin:$PATH" write_synced_manifest "$tmp/fake-tree" "$tmp/written.xml"
grep -q 'revision="abc"' "$tmp/written.xml" || die "synced manifest was not written"
cat > "$tmp/bin/repo" <<'SH'
#!/usr/bin/env bash
exit 1
SH
chmod +x "$tmp/bin/repo"
PATH="$tmp/bin:$PATH" expect_failure "repo manifest failure" "repo manifest -r failed" \
    write_synced_manifest "$tmp/fake-tree" "$tmp/written.xml"

# Workflow guard rails: no pull_request trigger, release gated, manifest kept.
if grep -Eq '^[[:space:]]*pull_request:' "$root/.github/workflows/"*.yml; then
    die "a pull_request trigger is forbidden on a public repository with a self-hosted runner"
fi
permissions=$(grep -A1 '^permissions:' "$root/.github/workflows/build.yml") \
    || die "the workflow must declare top-level permissions"
[[ $permissions == *'contents: read'* ]] \
    || die "the workflow must default to read-only permissions"
grep -q 'ASTRALOID_RELEASE_PUBLISH' "$root/.github/workflows/build.yml" \
    || die "the release job is not prepared"
grep -q 'manifest-synced.xml' "$root/.github/workflows/build.yml" \
    || die "the synced manifest is not uploaded"
grep -q 'cron:' "$root/.github/workflows/build.yml" \
    || die "the scheduled upstream follow-up is missing"

# The same workflow runs on its own and, called from another repository (a shared workflow),
# builds this overlay into that repository's CI. A called run carries the caller's git context
# and variables, so every job must name the sources it builds and publish nothing.
wf=$root/.github/workflows/build.yml
dollar=$(printf '\044')
grep -Eq '^  workflow_call:' "$wf" || die "build.yml is not a reusable workflow: no workflow_call"
for want in astraloid_repository astraloid_ref runner_labels astraloid_home astraloid_keys_dir; do
    grep -Eq "^ +$want:" "$wf" || die "workflow_call does not declare the input $want"
done
sources="repository: ${dollar}{{ inputs.astraloid_repository || github.repository }}"
checkouts=$(grep -Fc "$sources" "$wf")
[ "$checkouts" -ge 4 ] || die "only $checkouts checkout(s) name the sources: test, lint, scope and rom build the overlay"
grep -Fq "ref: ${dollar}{{ inputs.astraloid_ref }}" "$wf" \
    || die "the checkout cannot build another ref of the overlay"
grep -Fq 'fromJSON(inputs.runner_labels ||' "$wf" \
    || die "the runner labels cannot be given by the caller"
# A called run publishes nothing: these jobs would act in the caller's repository.
for job in release pages; do
    block=$(sed -n "/^  $job:/,/runs-on/p" "$wf")
    case $block in
        *"github.event_name != 'workflow_call'"*) ;;
        *) die "the $job job does not refuse a workflow_call" ;;
    esac
done

# Auto-merge (owner order 2026-12-24): no pull request at all -- a pull request
# authored by github-actions[bot] leaves its pull_request runs waiting for an
# approval click. The tested sha merges into flow through the merges API inside
# the vendored tk, and tk deletes the merged branch (a token merge starts no cleanup run).
tk_workflow=$root/.github/workflows/tk.yml
grep -q 'TK_AUTO_MERGE' "$tk_workflow" || die "the auto-merge job lost its switch"
grep -q 'no pull request' "$tk_workflow" || die "auto-merge still opens a pull request"
! grep -qF 'pull-requests: write' "$tk_workflow" || die "the merge job still holds pull-requests:write"
grep -q '"/merges"' "$root/.tk/bin/tk" || die "the vendored tk does not merge through the merges API"
grep -q 'commit_message' "$root/.tk/bin/tk" || die "the merge commit does not cite the branch and ticket"
grep -q 'git/refs/heads/' "$root/.tk/bin/tk" || die "the vendored tk never deletes the merged branch"

# No checkout may leave the token in .git/config, where the tests of a branch could read it
# (tk-24b128); cleanup.yml authenticates its deletions with an environment header instead.
for wf in "$root"/.github/workflows/*.yml; do
    awk -v f="$wf" '
        function end_step() { if (inco && !ok) { print f ": checkout at line " ln " lacks persist-credentials: false"; bad=1 } inco=0 }
        /^[[:space:]]*- / { end_step() }
        /uses:[[:space:]]*actions\/checkout@/ { inco=1; ok=0; ln=NR }
        /persist-credentials:[[:space:]]*false/ { ok=1 }
        END { end_step(); exit bad }' "$wf" || die "a checkout keeps the token in .git/config"
done

# The mutable build inputs stay pinned (tk-b62c0a).
bash "$root/tests/pins/test.sh"

for script in "$root/astraloid" "$root"/scripts/*.sh; do bash -n "$script"; done
# The static shell check runs the digest-pinned image of scripts/lint.sh
# (tk-b62c0a): the ambient shellcheck of a host must not decide the verdict
# (run 51629452959: the hosted shellcheck reported 32 SC2031 finds that 0.12.0
# does not emit, and failed this job where the pinned lint job passed).
(
    cd "$root"
    engine=${CONTAINER_ENGINE:-}
    if [ -z "$engine" ]; then
        for engine in podman docker; do
            command -v "$engine" >/dev/null 2>&1 && break
        done
    fi
    command -v "$engine" >/dev/null 2>&1 \
        || die "no container engine: podman or docker runs the pinned shellcheck"
    "$engine" run --rm -v "$root:/mnt:ro" -w /mnt \
        docker.io/koalaman/shellcheck@sha256:58f379f5dc85dd049c9795f66706745f7cf9c8638f5149f4a5b87c0d42de4149 -x \
        astraloid scripts/*.sh tests/test.sh \
        tests/assistant/*.sh tests/input/*.sh \
        tests/media/*.sh tests/defaults/*.sh \
        tests/devloop/*.sh tests/release/*.sh tests/image/*.sh \
        tests/docs/*.sh tests/kernel/*.sh tests/vold/*.sh \
        tests/backup/*.sh \
        tests/branding/*.sh tests/ime-pin/*.sh tests/performance/*.sh \
        tests/pixel-shift/*.sh tests/ota/*.sh tests/signing/*.sh \
        tests/prune/*.sh tests/shizuku/*.sh tests/i18n/*.sh \
        tests/pins/*.sh \
        tests/linux-modules/*.sh
)

# Gamepad mapping engine (L8-L10).
bash "$root/tests/input/run.sh"

# Filesystems added to the Thor kernel (tk-b611d1).
bash "$root/tests/kernel/test.sh"

# vold mounting of btrfs and ntfs3 volumes (tk-dd0d7d).
bash "$root/tests/vold/test.sh"

# Linux Android modules of a dispatch build (L31 / tk-ef3ed0).
bash "$root/tests/linux-modules/test.sh"

# Thor Assistant system app (L11).
bash "$root/tests/assistant/test.sh"

# Thor media apps built from source (L17).
bash "$root/tests/media/test.sh"

# Old module system defaults (L20).
bash "$root/tests/defaults/test.sh"
bash "$root/tests/apps/test.sh"
bash "$root/tests/shizuku/test.sh"

# Incremental module build and adb deploy (L27).
bash "$root/tests/devloop/test.sh"

# Releases: staging, retention of the dated zips, publication, markdown-only pushes (tk-1b942b).
bash "$root/tests/release/test.sh"

# Release signing keys (L5).
bash "$root/tests/signing/test.sh"

# OTA feed the Updater reads (L5).
bash "$root/tests/ota/test.sh"

# Boot animation and launcher icon (L28).
bash "$root/tests/branding/test.sh"
bash "$root/tests/branding/recents.sh"
bash "$root/tests/branding/timezone.sh"

# Keyboard pin button and the framework side (tk-ba0999).
bash "$root/tests/ime-pin/test.sh"

# Shell key bar of the pinned keyboard (tk-9088d9).
bash "$root/tests/ime-pin/shell-keys.sh"

# Touch state machine of a shell key, the real KeyView run on a virtual clock (tk-fb2294).
bash "$root/tests/ime-pin/key-touch.sh"

# The region the pinned keyboard claims counts the shell key bar (tk-fb2294).
bash "$root/tests/ime-pin/insets.sh"

# Every translated string of the project, in every Android locale (tk-fe6926).
bash "$root/tests/i18n/test.sh"

# Built product tree checked against the overlay (L26).
bash "$root/tests/image/test.sh"

# Install guide links and references (L31).
bash "$root/tests/docs/test.sh"

# Full partition backup over adb (L33).
bash "$root/tests/backup/test.sh"

# Performance governor of the old module (L18).
bash "$root/tests/performance/test.sh"

# Pixel shift service (L16).
bash "$root/tests/pixel-shift/test.sh"

# First-boot defaults of the old module.
bash "$root/tests/module-parity/test.sh"

# Cleanup of merged branches and worktrees (tk-61cbb6).
bash "$root/tests/prune/test.sh"

# The auto-merge job runs the base branch's tk, never the pushed branch's.
bash "$root/tests/ci/test.sh"

echo "tests passed"
