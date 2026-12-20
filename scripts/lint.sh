#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Static checks (shell and workflow files), run from pinned container images so the result is the same
# on a developer PC and on the CI runner. Uses podman or docker, as ./astraloid does.
set -euo pipefail
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=scripts/lib.sh
source "$repo_dir/scripts/lib.sh"

engine=${CONTAINER_ENGINE:-}
if [ -z "$engine" ]; then
    for candidate in podman docker; do
        command -v "$candidate" >/dev/null && { engine=$candidate; break; }
    done
fi
[ -n "$engine" ] || die "podman or docker is required for the lint"

cd "$repo_dir"
"$engine" run --rm -v "$PWD:/mnt:ro" -w /mnt docker.io/koalaman/shellcheck:v0.12.0 -x \
    astraloid scripts/*.sh tests/test.sh tests/ci/test.sh tests/devloop/test.sh tests/release/test.sh \
    tests/kernel/test.sh tests/vold/test.sh \
    tests/ota/test.sh tests/signing/test.sh tests/prune/test.sh tests/i18n/test.sh \
    tests/linux-modules/test.sh \
    scripts/prune-merged.sh
"$engine" run --rm -v "$PWD:/mnt:ro" -w /mnt docker.io/rhysd/actionlint:1.7.12 -color=false
