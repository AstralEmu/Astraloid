#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The linux_modules pipeline (L31, tk-ef3ed0): scripts/module-engine.sh is a
# passthrough container engine that injects the module integration only after the
# prepare phase of a ROM build, and .github/workflows/build.yml declares
# linux_modules on both trigger maps, pins the shared action to a full
# lineage-linux sha and guards its three module steps. The integration verifies
# the applied module inside its run, before the launcher patches return and
# before the build (tk-71f11d); build.yml keeps its post-build verify step.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/linux-modules.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
tmp=$(realpath "$tmp")

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || die "$3: missing '$2' in $1"; }
hasv() { grep -Fq -- "$2" <<<"$1" || die "$3: missing '$2' in: $1"; }
lacks() { if grep -Fq -- "$2" "$1"; then die "$3: unexpected '$2' in $1"; fi; }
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

wrapper=$root/scripts/module-engine.sh
[ -x "$wrapper" ] || die "scripts/module-engine.sh is not executable"

# The fake base engine records every invocation as one file of arguments
# (BASE_ARGS is the prefix of those files), with BASE_FAIL_AT naming the
# invocation (1-based) that must fail with BASE_FAIL.
base=$tmp/base
cat > "$base" <<'SH'
#!/usr/bin/env bash
n=0
[ ! -f "$BASE_COUNT" ] || read -r n < "$BASE_COUNT"
n=$((n + 1))
printf '%d\n' "$n" > "$BASE_COUNT"
printf '%s\n' "$@" > "$BASE_ARGS.$n"
if [ -n "${BASE_ABI:-}" ]; then printf '%s\n' "${BASE_ABI}"; fi
if [ -n "$BASE_FAIL_AT" ] && [ "$n" = "$BASE_FAIL_AT" ]; then
    exit "$BASE_FAIL"
fi
SH
chmod +x "$base"

args=$tmp/args          # prefix of the argv files of the unit cases
e2e_args=$tmp/base-args # prefix of the argv files of the launcher runs
count=$tmp/count
BASE_ARGS="$args" BASE_COUNT="$count" CONTAINER_ENGINE_BASE=$base
export BASE_ARGS BASE_COUNT CONTAINER_ENGINE_BASE
reset() { printf '0\n' > "$count"; }
runs() { cat "$count"; }
argfile() { # <prefix> <n> - the argv file of the n-th invocation with that prefix
    printf '%s.%s\n' "$1" "$2"
}
same() { diff "$1" "$2" >/dev/null || die "argv differs ($1 vs $2): $(diff "$1" "$2" | head -4)"; }
write_argv() { # <file> <args...>
    printf '%s\n' "${@:2}" > "$1"
}
read_rc() { # <command...>: run it, keep the exit code in rc
    set +e
    "$@" >/dev/null 2>&1
    rc=$?
    set -e
}

prepare_argv=(run --rm --init --name ctr -v /repo:/astraloid:ro -v /tree:/tree
    -e ASTRALOID_DEVICE=dev astraloid-build
    /astraloid/scripts/in-container.sh prepare build)
compile_argv=(run --rm --init --name ctr2 --user 1000:1000 -v /tree:/tree
    astraloid-build /astraloid/scripts/in-container.sh compile build)
# The argv of the integration run: the prepare run unchanged plus the stack
# mount, then the pinned tool with --no-sync. The verification of the applied
# module runs inside that one command (tk-71f11d): before the launcher patches
# go back on and before the build.
expected_injection() { # <stack> <modules> <prepare argv...> -> stdout
    local stack=$1 mods=$2 len
    shift 2
    local -a src=("$@")
    len=${#src[@]}
    {
        printf '%s\n' "${src[0]}"
        printf '%s\n' "${src[@]:1:$(( len - 5 ))}"
        printf '%s\n' -v "$stack:/stack:ro" "${src[$(( len - 4 ))]}"
        printf '%s\n' python3 /stack/tools/use_linux_android.py \
            --tree /tree --stack /stack --engine host --no-sync \
            --modules "$mods"
    }
}

# Passthrough: anything that is not a run reaches the base engine unchanged.
reset
"$wrapper" build -t astraloid-build "$tmp/ctx"
"$wrapper" rm -f ctr
check "passthrough calls" "$(runs)" 2
write_argv "$tmp/want1" build -t astraloid-build "$tmp/ctx"
same "$tmp/want1" "$(argfile "$args" 1)"
write_argv "$tmp/want2" rm -f ctr
same "$tmp/want2" "$(argfile "$args" 2)"

# The prepare run of a ROM build: byte-today first, then the integration run.
mkdir -p "$tmp/stack/tools"
reset
env LINUX_ANDROID_MODULES=linux LINUX_ANDROID_STACK="$tmp/stack" "$wrapper" "${prepare_argv[@]}"
# Four runs: the prepare run, the undo of the Astraloid launcher patches, the module integration
# (restore refuses a project with changes it does not own: ROM run 51012983864), then the
# Astraloid launcher patches on top of the module ones.
# tk-7251da (L66): the platform set owns system/sepolicy now, so this repository's
# app-data patch must sit the integration out and come back for the compile.
check "injected runs" "$(runs)" 4
write_argv "$tmp/want3" "${prepare_argv[@]}"
same "$tmp/want3" "$(argfile "$args" 1)"
expected_injection "$tmp/stack" linux "${prepare_argv[@]}" > "$tmp/expected"
same "$tmp/expected" "$(argfile "$args" 3)"
# tk-71f11d: the opt-out flag of the pinned tool's verification (built here from
# parts, so this file carries no copy-pasteable skip spelling) must not ride the
# integration: with it, a broken module fails only after the whole build.
flag=$(printf '%c%c%s' - - no-verify)
if grep -Fq -- "$flag" "$wrapper"; then
    die 'the integration run skips the verification: a broken module fails after the build'
fi
expected_script() { # <script> <prepare argv...> -> stdout
    local script=$1 len
    shift
    local -a src=("$@")
    len=${#src[@]}
    printf '%s\n' "${src[0]}"
    printf '%s\n' "${src[@]:1:$(( len - 5 ))}"
    printf '%s\n' "${src[$(( len - 4 ))]}" bash -c "$script"
}
expected_script 'source /astraloid/scripts/lib.sh && restore_launcher /tree && restore_framework /astraloid /tree && restore_settings /tree && restore_appdata_neverallows /tree' "${prepare_argv[@]}" > "$tmp/expected-undo"
same "$tmp/expected-undo" "$(argfile "$args" 2)"
expected_script 'source /astraloid/scripts/lib.sh && patch_framework /astraloid /tree && apply_settings_patches /astraloid /tree && apply_launcher_patches /astraloid /tree && apply_appdata_list /astraloid /tree' "${prepare_argv[@]}" > "$tmp/expected-apply"
same "$tmp/expected-apply" "$(argfile "$args" 4)"

# The apps declaration and the module options ride the integration run: the
# wrapper forwards them by env name (the build step declares them).
# The apps integration asks the build for the ABI first (the build's own
# breakfast answers; the value rides the integration run by env name) and the
# options of the caller ride by name too.
reset
env LINUX_ANDROID_MODULES=apps LINUX_ANDROID_STACK="$tmp/stack" \
    LINUX_ANDROID_APPS='{"sources": [], "apps": [], "shizuku": true}' LINUX_ANDROID_OPTIONS='abi=auto' \
    LINUX_ANDROID_REPOSITORY=owner/name \
    BASE_ABI=arm64-v8a \
    "$wrapper" "${prepare_argv[@]}"
check "injected runs (declaration)" "$(runs)" 5
read_abi=$(argfile "$args" 3)
grep -Fq -- 'source build/envsetup.sh' "$read_abi" \
    || die 'the wrapper does not read the build answer for the abi'
grep -Fq -- 'get_build_var TARGET_CPU_ABI' "$read_abi" \
    || die 'the abi read does not ask the build variable'
grep -Fq -- 'breakfast' "$read_abi" \
    || die 'the abi read does not run the breakfast of the build'
got=$(argfile "$args" 4)
grep -Fqx -- '-e' "$got" || die 'the declaration goes in as an environment value'
grep -Fqx -- LINUX_ANDROID_APPS "$got" \
    || die 'the integration run does not carry LINUX_ANDROID_APPS'
grep -Fqx -- LINUX_ANDROID_OPTIONS "$got" \
    || die 'the integration run does not carry LINUX_ANDROID_OPTIONS'
# The stack checkout has no .git in the container: the pc-image module reads its
# release from the repository named here (ROM run 52053113996).
grep -Fqx -- LINUX_ANDROID_REPOSITORY "$got" \
    || die 'the integration run does not carry LINUX_ANDROID_REPOSITORY'
grep -Fqx -- 'TARGET_CPU_ABI=arm64-v8a' "$got" \
    || die 'the integration run does not carry the build abi answer'

# A failed build answer stops the build before the integration, loud.
reset
expect_failure "abi read failure" "cannot read TARGET_CPU_ABI" \
    env BASE_FAIL_AT=3 BASE_FAIL=9 LINUX_ANDROID_MODULES=apps LINUX_ANDROID_STACK="$tmp/stack" \
    LINUX_ANDROID_APPS='{"sources": [], "apps": [], "shizuku": true}' BASE_ABI=arm64-v8a \
    "$wrapper" "${prepare_argv[@]}"
check "abi read failure runs" "$(runs)" 3
expect_failure "empty build abi" "TARGET_CPU_ABI is empty" \
    env LINUX_ANDROID_MODULES=apps LINUX_ANDROID_STACK="$tmp/stack" \
    LINUX_ANDROID_APPS='{"sources": [], "apps": [], "shizuku": true}' \
    "$wrapper" "${prepare_argv[@]}"
reset
expect_failure "failed abi read" "cannot read TARGET_CPU_ABI" \
    env BASE_FAIL_AT=3 BASE_FAIL=9 LINUX_ANDROID_MODULES=apps LINUX_ANDROID_STACK="$tmp/stack" \
    LINUX_ANDROID_APPS='{"sources": [], "apps": [], "shizuku": true}' BASE_ABI=arm64-v8a \
    "$wrapper" "${prepare_argv[@]}"

# Two modules travel as one --modules value.
reset
env LINUX_ANDROID_MODULES='linux filesystems' LINUX_ANDROID_STACK="$tmp/stack" "$wrapper" "${prepare_argv[@]}"
expected_injection "$tmp/stack" 'linux filesystems' "${prepare_argv[@]}" > "$tmp/expected"
same "$tmp/expected" "$(argfile "$args" 3)"

# A failed prepare run stops the build and never starts the integration.
reset
read_rc env BASE_FAIL_AT=1 BASE_FAIL=7 LINUX_ANDROID_MODULES=linux LINUX_ANDROID_STACK="$tmp/stack" \
    "$wrapper" "${prepare_argv[@]}"
check "prepare failure code" "$rc" 7
check "prepare failure runs" "$(runs)" 1

# A failed integration (its inline verification included, tk-71f11d) propagates
# its code after the prepare run: no launcher patch goes back on, no build starts.
reset
read_rc env BASE_FAIL_AT=3 BASE_FAIL=9 LINUX_ANDROID_MODULES=linux LINUX_ANDROID_STACK="$tmp/stack" \
    "$wrapper" "${prepare_argv[@]}"
check "integration failure code" "$rc" 9
check "integration failure runs" "$(runs)" 3

# Without modules: one run, byte-today.
reset
env -u LINUX_ANDROID_MODULES -u LINUX_ANDROID_STACK "$wrapper" "${prepare_argv[@]}"
write_argv "$tmp/want4" "${prepare_argv[@]}"
same "$tmp/want4" "$(argfile "$args" 1)"

# 'none' disables the injection like the workflow guard does.
reset
env LINUX_ANDROID_MODULES=none LINUX_ANDROID_STACK="$tmp/stack" "$wrapper" "${prepare_argv[@]}"
check "none runs" "$(runs)" 1
reset
env LINUX_ANDROID_MODULES=NONE LINUX_ANDROID_STACK="$tmp/stack" "$wrapper" "${prepare_argv[@]}"
check "NONE runs" "$(runs)" 1

# A sync, a module prepare, a module compile, an image check: never intercepted.
reset
LINUX_ANDROID_MODULES=linux LINUX_ANDROID_STACK="$tmp/stack" \
    "$wrapper" run --rm astraloid-build /astraloid/scripts/in-container.sh prepare sync
    "$wrapper" run --rm astraloid-build /astraloid/scripts/in-container.sh prepare module ThorAssistant
    "$wrapper" "${compile_argv[@]}"
    "$wrapper" run --rm astraloid-build /astraloid/scripts/in-container.sh check check
check "non-ROM runs" "$(runs)" 4
write_argv "$tmp/want5" run --rm astraloid-build /astraloid/scripts/in-container.sh prepare sync
same "$tmp/want5" "$(argfile "$args" 1)"
write_argv "$tmp/want6" "${compile_argv[@]}"
same "$tmp/want6" "$(argfile "$args" 3)"

# A linux_modules value without a stack checkout fails before anything runs.
reset
expect_failure "missing stack" "the Linux Android stack checkout is missing" \
    env LINUX_ANDROID_MODULES=linux LINUX_ANDROID_STACK="$tmp/absent" "$wrapper" "${prepare_argv[@]}"
expect_failure "empty stack var" "LINUX_ANDROID_STACK is empty" \
    env LINUX_ANDROID_MODULES=linux CONTAINER_ENGINE_BASE= BASE_ARGS="$args" BASE_COUNT="$count" \
    "$wrapper" "${prepare_argv[@]}"
check "no engine call without a stack" "$(runs)" 0

# The engine under the wrapper is detected like ./astraloid detects it.
mkdir -p "$tmp/minbin" "$tmp/onlybase"
ln -sf "$(command -v env)" "$tmp/minbin/env"
ln -sf "$(command -v bash)" "$tmp/minbin/bash"
ln -sf "$(command -v dirname)" "$tmp/minbin/dirname"
expect_failure "no wrapper engine" "podman or docker is required" \
    env CONTAINER_ENGINE_BASE= PATH="$tmp/minbin" "$wrapper" rm -f ctr

# End to end through the launcher: prepare, integration, compile - in this order.
e2e() { # <module value, empty for off> <expected engine calls>
    local modules=$1 want=$2
    local stack=$tmp/e2e-stack keys=$tmp/e2e-keys home=$tmp/e2e-home
    rm -rf "$home" "$stack" "$tmp/base-count" "$e2e_args".*
    mkdir -p "$home" "$stack/tools" "$keys"
    local f
    for f in keys.mk releasekey.pk8 releasekey.x509.pem; do printf 'placeholder\n' > "$keys/$f"; done
    local -a envs=("ASTRALOID_HOME=$home" ASTRALOID_MIN_DISK_GIB=0 "ASTRALOID_KEYS_DIR=$keys"
        "CONTAINER_ENGINE=$wrapper" "CONTAINER_ENGINE_BASE=$base"
        "BASE_ARGS=$e2e_args" "BASE_COUNT=$tmp/base-count")
    if [ -n "$modules" ]; then
        envs+=("LINUX_ANDROID_MODULES=$modules" "LINUX_ANDROID_STACK=$stack")
        env "${envs[@]}" "$root/astraloid" build >/dev/null
    else
        env -u LINUX_ANDROID_MODULES -u LINUX_ANDROID_STACK "${envs[@]}" "$root/astraloid" build >/dev/null
    fi
    check "launcher runs ($modules on)" "$(cat "$tmp/base-count")" "$want"
    local prep inj comp name_prep name_inj
    if [ -n "$modules" ]; then
        prep=$(argfile "$e2e_args" 4)
        inj=$(argfile "$e2e_args" 6)
        comp=$(argfile "$e2e_args" 8)
        grep -Fqx -- prepare "$prep" || die "entry 4 is not the prepare phase"
        lacks "$prep" 'use_linux_android.py' 'entry 4 passthrough'
        lacks "$prep" ':/stack:ro' 'entry 4 passthrough stack mount'
        grep -Fq -- use_linux_android.py "$inj" \
            || die "entry 6 is not the integration run (lines $(wc -l < "$inj")): $(tail -4 "$inj" | tr '\n' '~')"
        grep -Fq -- ':/stack:ro' "$inj" || die 'entry 6 does not mount the module stack'
        grep -Fqx -- --no-sync "$inj" || die 'entry 6 does not skip the sync'
        if grep -Fqx -- "$flag" "$inj"; then
            die 'entry 6 skips the verification: the check must run inside the integration run (tk-71f11d)'
        fi
        grep -Fqx -- --modules "$inj" || die 'entry 6 does not name the module option'
        grep -Fqx -- "$modules" "$inj" || die 'entry 6 does not name the module value'
        lacks "$inj" 'vendor/lineage-priv/keys' 'the integration run carries the signing keys'
        lacks "$inj" ':/ccache' 'the integration run carries a writable ccache'
        name_prep=$(awk 'prev == "--name" { print; exit } { prev = $0 }' "$prep")
        name_inj=$(awk 'prev == "--name" { print; exit } { prev = $0 }' "$inj")
        [ -n "$name_prep" ] && [ "$name_prep" = "$name_inj" ] \
            || die "the integration run lost the container name ($name_prep vs $name_inj)"
    else
        prep=$(argfile "$e2e_args" 4)
        comp=$(argfile "$e2e_args" 5)
    fi
    grep -Fqx -- /astraloid/scripts/in-container.sh "$prep" \
        || die 'the prepare run does not execute in-container.sh'
    grep -Fqx -- compile "$comp" || die 'the last run is not the compile phase'
    grep -Fq -- 'vendor/lineage-priv/keys:ro' "$comp" \
        || die 'the compile run lost the signing keys'
    grep -Fq -- ':/ccache' "$comp" || die 'the compile run lost the ccache'
}
e2e linux 8
e2e 'linux filesystems' 8
e2e '' 5

# The workflow: both trigger maps, the guarded action step, the two verify steps.
wf=$root/.github/workflows/build.yml
dollar=$(printf '\044')
call=$(sed -n '/^  workflow_call:/,/^  workflow_dispatch:/p' "$wf")
dispatch=$(sed -n '/^  workflow_dispatch:/,/^  schedule:/p' "$wf")
hasv "$call" '      linux_modules:' 'workflow_call input'
hasv "$call" '        type: string' 'workflow_call input type'
hasv "$call" "        default: ''" 'workflow_call input default'
hasv "$dispatch" '      linux_modules:' 'workflow_dispatch input'
hasv "$dispatch" "        default: ''" 'workflow_dispatch input default'

# tk-fdb604: the baseline modules (the functions that left the overlay) are
# installed on every ROM build; linux_modules only adds more. The inputs context
# is empty on push, schedule and a call with no input, so the module steps only
# guard against the explicit opt-out.
guard="inputs.linux_modules != 'none'"
check "linux_modules guard occurrences" "$(grep -Fc -- "$guard" "$wf")" 4
if grep -Fq -- "inputs.linux_modules != '' && inputs.linux_modules != 'none'" "$wf"; then
    die 'a module step still requires a filled linux_modules: the baseline applies on every ROM build'
fi

# The pin carries the full lineage-linux sha, never a moving branch.
grep -Eq '^        uses: AstralEmu/lineage-linux/\.github/actions/linux-android@[0-9a-f]{40}$' "$wf" \
    || die 'the action is not pinned to a full lineage-linux sha'
lacks "$wf" 'linux-android@flow' 'moving branch pin'
# ROM 7ac11c4 (runs 51079133014 and 51101720757) was built with the stack 184151b: it
# installed every Soong app of the Launcher3 fork, the two Go launcher APKs replaced the
# regular Launcher3QuickStep and HOME crash looped (tk-56d5fd). The stack revision that
# consumes the source exclude (lineage-linux L47) is the minimum the pin may name again.
lacks "$wf" 'linux-android@184151b93fea9bd8e2539759167d588a9499ded1' \
    'the module stack that installed the Go launchers (ROM 7ac11c4, tk-56d5fd)'

action=$(sed -n '/name: Prepare the Linux Android modules/,/name: Sync, build and package/p' "$wf")
hasv "$action" 'uses: AstralEmu/lineage-linux/.github/actions/linux-android@' 'the action step'
hasv "$action" "manifest_only: 'true'" 'manifest-only mode'
hasv "$action" "tree: ${dollar}{{ env.ASTRALOID_HOME }}/tree" 'the tree of the runner home'
hasv "$action" "modules: ${dollar}{{ format('apps defaults pixel-shift{0}', inputs.linux_modules != '' && format(' {0}', inputs.linux_modules) || '') }}" \
    'the module list is the baseline plus the input'
hasv "$action" "sync: 'false'" 'the Astraloid sync owns the sync'
hasv "$action" "verify: 'false'" 'the manifest-only pre-sync action verifies nothing (the integration verifies inline, tk-71f11d)'
check "pinned action uses" "$(grep -Fc 'linux-android@' "$wf")" 1 \
    || die 'only the one guarded step may call the pinned action'

# The runner tree persists: a failed build leaves the launcher patches of the previous run applied,
# and the module restore of the action refuses a project with changes it does not own (ROM run
# 51008894267: "changes remain after the restore"). The Astraloid patches are undone first.
undo=$(sed -n '/name: Undo the launcher patches of the previous build/,/name: Prepare the Linux Android modules/p' "$wf")
hasv "$undo" 'restore_launcher' 'the launcher restore step'
hasv "$undo" 'ASTRALOID_HOME' 'the tree of the runner home'
# A failed run leaves the framework and sepolicy patches too (ROM run 52167380591).
hasv "$undo" 'restore_framework' 'the framework restore of the previous build'
hasv "$undo" 'reset_sepolicy' 'the sepolicy reset of the previous build'
# The adaptive-refresh module patches packages/apps/Settings too: the Astraloid Settings patch
# comes off before every module run, or its verify refuses the files it does not own.
hasv "$undo" 'restore_settings' 'the Settings restore of the previous build'
verify=$(sed -n '/name: Undo the Astraloid patches before the final verify/,/name: Verify the Linux Android integration/p' "$wf")
[ -n "$verify" ] || verify=$(grep -B8 'name: Verify the Linux Android integration' "$wf")
hasv "$verify" 'restore_settings' 'the Settings restore before the final verify'
# Both Astraloid and the modules patch system/sepolicy: restoring only the Astraloid files leaves a
# half patched module (ROM run 52185734292: "holds neither side of this patch set"). The whole
# project goes back to upstream; both sets are applied again by the build.
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    sp=$tmp/sepolicy-tree/system/sepolicy
    mkdir -p "$sp/private"
    printf 'upstream\n' > "$sp/private/domain.te"
    printf 'upstream\n' > "$sp/private/module.te"
    git -C "$sp" init -q
    git -C "$sp" add .
    git -C "$sp" -c user.name=t -c user.email=t@localhost commit -qm upstream
    printf 'patched\n' > "$sp/private/domain.te"
    printf 'patched\n' > "$sp/private/module.te"
    printf 'new\n' > "$sp/private/created.te"
    reset_sepolicy "$tmp/sepolicy-tree"
    [ -z "$(git -C "$sp" status --porcelain)" ] || die 'reset_sepolicy left changes behind'
    reset_sepolicy "$tmp/no-such-tree"
)

# The final verify restores the module patches too: the Astraloid launcher patches that the engine
# applied after the integration are undone just before it (ROM run 51079133014).
beforeverify=$(sed -n '/name: Undo the launcher patches before the integration verify/,/name: Verify the Linux Android integration/p' "$wf")
hasv "$beforeverify" 'restore_launcher' 'the launcher restore before the verify'
hasv "$beforeverify" 'ASTRALOID_HOME' 'the tree of the runner home before the verify'
hasv "$beforeverify" 'reset_sepolicy' 'the neverallow patches off the tree before the verify'

syncenv=$(sed -n '/name: Sync, build and package/,/run: .\/astraloid all/p' "$wf")
hasv "$syncenv" 'CONTAINER_ENGINE:' 'the engine wiring'
hasv "$syncenv" 'scripts/module-engine.sh' 'the wrapper path'

# The steps sit where the build needs them.
order() {
    local a b
    a=$(grep -n -- "$1" "$wf" | head -1 | cut -d: -f1)
    b=$(grep -n -- "$2" "$wf" | head -1 | cut -d: -f1)
    [ "$a" -lt "$b" ] || die "$1 must come before $2"
}
order 'name: Check the runner environment' 'name: Prepare the Linux Android modules'
order 'name: Prepare the Linux Android modules' 'name: Sync, build and package'
order 'run: ./astraloid check' 'name: Check the Linux Android module outputs'
order 'name: Check the Linux Android module outputs' 'name: Verify the Linux Android integration'
order 'name: Verify the Linux Android integration' 'name: Collect the outputs'

# The module outputs assert is extractable and valid bash.
checkenv=$tmp/checkenv
awk '
  grab && /^      - name:/ { exit }
  /name: Check the Linux Android module outputs/ { grab = 1 }
  grab && /^        run: \|/ { on = 1; next }
  on { print }
' "$wf" > "$checkenv"
[ -s "$checkenv" ] || die 'the module outputs assert did not extract'
bash -n "$checkenv" || die 'the module outputs assert is not valid bash'

# tk-fdb604: the functions the modules deliver are not copies of the overlay any more.
lacks "$root/overlay/product.mk" 'vendor/extra/apps/product.mk' 'overlay/product.mk (the apps fragment is the module integration)'
lacks "$root/overlay/product.mk" 'vendor/extra/defaults/product.mk' 'overlay/product.mk (the defaults fragment is the module integration)'
lacks "$root/overlay/product.mk" 'vendor/extra/pixel-shift/product.mk' 'overlay/product.mk (the pixel-shift fragment is the module integration)'
[ ! -e "$root/overlay/apps" ] || die 'overlay/apps hard-codes the apps module (tk-fdb604)'
[ ! -e "$root/overlay/pixel-shift" ] || die 'overlay/pixel-shift hard-codes the pixel-shift module (tk-fdb604)'
[ -d "$root/overlay/apps-ast" ] || die 'the Astraloid app remainder is missing'
[ -d "$root/overlay/defaults-rro" ] || die 'the framework defaults RRO remainder is missing'
syncenv=$(sed -n '/name: Sync, build and package/,/run: .\/astraloid all/p' "$wf")
hasv "$syncenv" 'LINUX_ANDROID_APPS:' 'the apps declaration of the build step'
has "$root/scripts/module-engine.sh" 'LINUX_ANDROID_APPS' 'the wrapper forwards the declaration env'
# The repository the build step names is the one the action is pinned from.
action_repo=$(sed -n 's|^ *uses: \([^/]*/[^/]*\)/\.github/actions/linux-android@.*|\1|p' "$wf")
hasv "$syncenv" "LINUX_ANDROID_REPOSITORY: $action_repo" 'the repository of the pinned action'

# The declaration and the module inputs are checked against the pinned module
# itself (ROM run 51881721606: the pinned parser refused the array the build.yml
# carried): the sha of the action pin is read from build.yml, the revision is
# fetched from the action's repository and its tools decide. No module name the
# pinned revision ships may be re-declared by the overlay.
pin=$(awk 'match($0, /linux-android@[0-9a-f]{40}/) {
    print substr($0, RSTART + length("linux-android@"), 40); exit
}' "$wf")
[ -n "$pin" ] || die 'build.yml pins no lineage-linux revision'
if ! git init -q "$tmp/ll-pin" 2>/dev/null; then die "cannot create $tmp/ll-pin"; fi
git -C "$tmp/ll-pin" fetch -q --depth 1 https://github.com/AstralEmu/lineage-linux.git "$pin" \
    || die "cannot fetch the pinned lineage-linux revision $pin"
if ! git -C "$tmp/ll-pin" archive "$pin" tools contract modules | tar -x -C "$tmp/ll-pin"; then
    die "cannot unpack the pinned lineage-linux revision $pin"
fi

# The two sepolicy patches compose whatever the order (ROM run 51922810124:
# the integration applied the module patch, then the build's
# patch_appdata_neverallows could not find its test-data block any more).
seporder=$tmp/sepolicy-order
make_policy() { # <dir> - the upstream fixture tree both patches anchor on
    local d=$1
    rm -rf "$d"
    mkdir -p "$d/private" "$d/public" "$d/contexts"
    cp "$root/tests/apps/fixtures/domain-te-neverallows.te" "$d/private/domain.te"
    cp "$root/tests/apps/fixtures/mlstrustedsubject-te-neverallows.te" "$d/private/mlstrustedsubject.te"
    cp "$root/tests/apps/fixtures/private-file-contexts" "$d/private/file_contexts"
    cp "$root/tests/apps/fixtures/public-attributes" "$d/public/attributes"
    cp "$root/tests/apps/fixtures/file-contexts-test-data" "$d/contexts/file_contexts_test_data"
    git -C "$d" init -q
}
module_patch=$tmp/ll-pin/modules/apps/overlay/sepolicy-neverallows.patch
list_patch=$root/overlay/apps-ast/sepolicy/domain-applist.patch
make_policy "$seporder/side-a"
git -C "$seporder/side-a" apply "$module_patch" \
    || die 'the module patch no longer applies to the upstream fixtures'
git -C "$seporder/side-a" apply "$list_patch" \
    || die 'the app-list patch must still apply after the module patch (ROM run 51922810124)'
make_policy "$seporder/side-b"
git -C "$seporder/side-b" apply "$list_patch" \
    || die 'the app-list patch no longer applies to the upstream fixtures'
git -C "$seporder/side-b" apply "$module_patch" \
    || die 'the module patch must still apply after the app-list patch'
# A tree the build reuses keeps the private policy files any PAST revision of
# either patch created: repo sync leaves untracked files, and the restore of
# each side removes what its own revisions created (ROM run 51925202678
# compiled the duplicate's leftover astraloid_obtainium_prefs.te into the
# neverallow check). After the restore, no private te may write app_data_file
# without its exemption in the applied neverallows.
leftover=$seporder/leftover-tree/system/sepolicy
mkdir -p "$leftover/private" "$leftover/public" "$leftover/contexts"
cp "$root/tests/apps/fixtures/domain-te-neverallows.te" "$leftover/private/domain.te"
cp "$root/tests/apps/fixtures/mlstrustedsubject-te-neverallows.te" "$leftover/private/mlstrustedsubject.te"
cp "$root/tests/apps/fixtures/private-file-contexts" "$leftover/private/file_contexts"
cp "$root/tests/apps/fixtures/public-attributes" "$leftover/public/attributes"
cp "$root/tests/apps/fixtures/file-contexts-test-data" "$leftover/contexts/file_contexts_test_data"
git -C "$leftover" init -q
git -C "$leftover" add -A
git -C "$leftover" -c user.name=t -c user.email=t@localhost commit -qm upstream
# the leftover sits untracked, the way the old patch left it in the real tree
cp "$root/tests/apps/fixtures/astraloid-obtainium-prefs-leftover.te" \
    "$leftover/private/astraloid_obtainium_prefs.te"
(
    # shellcheck source=scripts/lib.sh
    source "$root/scripts/lib.sh"
    restore_appdata_neverallows "$seporder/leftover-tree"
) || die 'the appdata restore refused the leftover tree'
[ ! -e "$leftover/private/astraloid_obtainium_prefs.te" ] \
    || die 'the restore left the duplicate policy file of an older revision'
git -C "$leftover" apply "$module_patch" \
    || die 'the module patch must apply to the restored tree'
git -C "$leftover" apply "$list_patch" \
    || die 'the app-list patch must apply to the restored tree'
python3 - "$leftover" <<'PY'
import re, sys
from pathlib import Path

sep = Path(sys.argv[1])
exempt = (sep / 'private/domain.te').read_text(encoding='utf-8')
for te in sorted((sep / 'private').glob('*.te')):
    if te.name == 'domain.te':
        continue
    text = te.read_text(encoding='utf-8')
    if 'app_data_file' not in text:
        continue
    match = re.search(r'^type (\w+),', text, re.M)
    if match is None:
        continue  # neverallow-only support files declare no domain
    domain = match.group(1)
    if ('-' + domain) not in exempt:
        raise SystemExit('domain %s writes app_data_file and no neverallow exempts it' % domain)
PY




decl=$(sed -n "s/^[[:space:]]*LINUX_ANDROID_APPS: '\(.*\)'/\1/p" "$wf" | tr '\n' ' ')
[ -n "$decl" ] || die 'the LINUX_ANDROID_APPS declaration did not extract'
python3 -I - "$tmp/ll-pin" "$decl" "$root" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
sys.path.insert(0, str(root / "tools"))
import apps_module
import module_registry

# The declaration is an object the pinned parser accepts, with Shizuku on:
# the module ships its two apps and every grant on its own.
try:
    decl = apps_module.parse(sys.argv[2])
except apps_module.AppsError as error:
    raise SystemExit(f"the build.yml declaration is refused by the pinned module: {error}")
if not isinstance(decl, dict) or not decl.get("shizuku"):
    raise SystemExit("the build.yml declaration ships no Shizuku integration")

# Every module the ROM build feeds the integration exists in the pinned
# contract: the baseline plus the linux_modules value the dispatch carries.
declared = module_registry.load(root / "contract/interfaces.json")
for name in ("apps", "defaults", "pixel-shift", "linux"):
    module_registry.get(declared, name)

# The module generates what the declaration used to carry: the builtins plus
# the shizuku flag decide. No network: a synthetic record stands in for the
# acquired apps, whose shape is the lock's.
records = [
    {
        "declared": apps_module.OBTAINIUM,
        "stem": "Obtainium",
        "version": "0",
        "url": "",
        "source": "",
        "sha256": "0" * 64,
        "license_sha256": "1" * 64,
        "skip_checks": False,
    }
]
if decl["shizuku"]:
    records.append(
        {
            "declared": apps_module.SHIZUKU,
            "stem": "Shizuku",
            "version": "0",
            "url": "",
            "source": "",
            "sha256": "2" * 64,
            "license_sha256": "3" * 64,
            "skip_checks": False,
            "libs": [
                {"name": lib, "sha256": "-" * 64} for lib in apps_module.SHIZUKU_LIBS
            ],
        }
    )
generated = apps_module.generated(records, decl)
rendered = " ".join(str(value) for value in generated.values())
for grant in (
    "android.permission.POST_NOTIFICATIONS",
    "moe.shizuku.manager.permission.API_V23",
    "android.permission.WRITE_SECURE_SETTINGS",
):
    if grant not in rendered:
        raise SystemExit(f"the pinned module generates no {grant} grant")
blueprint = generated["Android.bp"]
if "shizuku-libs/libadb.so" not in blueprint:
    raise SystemExit("the pinned module generates no Shizuku server libraries")
service = root / "modules/apps/overlay/shizuku/shizuku-server.rc"
if not service.is_file() or "user shell" not in service.read_text():
    raise SystemExit("the pinned module ships no Shizuku server service")

# The server the service runs is an app_process JVM started from the APK with
# a system linker namespace: ROM run 51902064519 lost the server while the
# module installed the APK on /product. The pinned module must install it on
# the system partition, beside the script that reads it there, and the
# privapp whitelist follows the APK.
def shizuku_block(kind, name):
    at = blueprint.index(f'name: "{name}"')
    return blueprint[blueprint.rfind(kind + " {", 0, at) : blueprint.index("\n}\n", at)]

for kind, module_name in (
    ("android_app_import", "moe.shizuku.privileged.api"),
    ("prebuilt_etc", "privapp-permissions-shizuku"),
):
    if "product_specific" in shizuku_block(kind, module_name):
        raise SystemExit(
            "the pinned module installs Shizuku on the product partition:"
            " the server JVM cannot load the /system libraries from there"
            " (ROM run 51902064519)"
        )
script = root / "modules/apps/overlay/shizuku/shizuku.sh"
if not any(line.startswith("apk=/system/") for line in script.read_text().splitlines()):
    raise SystemExit("the pinned server script no longer reads the APK on /system")


def soong_names(text):
    return set(re.findall(r'name:\s*"([A-Za-z0-9_.-]+)"', str(text)))


pinned = soong_names(blueprint)
for path in sorted((root / "modules/apps/overlay").rglob("Android.bp")):
    pinned |= soong_names(path.read_text())
own = set()
for path in sorted((pathlib.Path(sys.argv[3]) / "overlay/apps-ast").rglob("Android.bp")):
    own |= soong_names(path.read_text())
overlap = sorted(pinned & own)
if overlap:
    raise SystemExit(
        "overlay/apps-ast re-declares Soong names the pinned module owns: "
        + ", ".join(overlap)
    )
PY
has "$root/scripts/module-engine.sh" 'LINUX_ANDROID_OPTIONS' 'the wrapper forwards the options env'
has "$root/scripts/in-container.sh" 'fetch_app_list /tree' "scripts/in-container.sh (list fetch)"
# Nothing of this repository runs the workflow of lineage-linux: the shared code
# is consumed through the pinned composite action, never through its workflows.
if grep -Rn -e 'AstralEmu/lineage-linux/\.github/workflows' "$root/.github/workflows"; then
    die 'a workflow of lineage-linux would run inside Astraloid'
fi
if grep -Rn -e 'repository: AstralEmu/lineage-linux' "$root/.github/workflows"; then
    die 'a workflow checks out the lineage-linux repository'
fi

# pc-image recompresses the published rootfs inside the build container.
for tool in xz-utils zstd; do
    grep -Eq "(^| )$tool( |$)" "$root/container/Containerfile" || die "Containerfile: the build image lacks $tool (modules/pc-image)"
done

# The harness knows this family.
has "$root/tests/test.sh" 'tests/linux-modules/test.sh' 'tests/test.sh registration'
has "$root/scripts/lint.sh" 'tests/linux-modules/test.sh' 'lint.sh registration'

echo 'linux modules tests passed'
