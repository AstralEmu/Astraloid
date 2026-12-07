# shellcheck shell=bash
# SPDX-License-Identifier: MPL-2.0
# Functions shared by the build steps; sourced, never executed.

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Parallel jobs: one per CPU, capped by memory (RAM + half of swap, 3 GiB per job).
default_jobs() { # <meminfo file> <cpu count>
    local by_mem
    by_mem=$(awk '/^MemTotal:/{r=$2} /^SwapTotal:/{s=$2} END{print int((r + s / 2) / (3 * 1048576))}' "$1")
    (( by_mem < 1 )) && by_mem=1
    echo $(( by_mem < $2 ? by_mem : $2 ))
}

# Put the Astraloid files into a LineageOS tree. Copies (Soong ignores symlinked
# directories) and deletes what no longer exists in the repository.
apply_overlay() { # <repository> <tree>
    mkdir -p "$2/.repo/local_manifests" "$2/vendor/extra"
    cp "$1/manifests/astraloid.xml" "$2/.repo/local_manifests/astraloid.xml"
    rsync -a --delete "$1/overlay/" "$2/vendor/extra/"
}
