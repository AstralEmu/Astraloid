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
# the shellcheck image is pinned by manifest digest (v0.12.0, tk-b62c0a): a retagged image cannot run
"$engine" run --rm -v "$PWD:/mnt:ro" -w /mnt docker.io/koalaman/shellcheck@sha256:58f379f5dc85dd049c9795f66706745f7cf9c8638f5149f4a5b87c0d42de4149 -x \
    astraloid scripts/*.sh tests/test.sh tests/ci/test.sh tests/devloop/test.sh tests/release/test.sh \
    tests/kernel/test.sh tests/vold/test.sh \
    tests/ota/test.sh tests/signing/test.sh tests/prune/test.sh tests/i18n/test.sh \
    tests/pins/test.sh \
    tests/linux-modules/test.sh \
    scripts/prune-merged.sh
# actionlint 1.7.12 by manifest digest (tk-b62c0a)
"$engine" run --rm -v "$PWD:/mnt:ro" -w /mnt docker.io/rhysd/actionlint@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667 -color=false
