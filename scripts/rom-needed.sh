#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Whether a run needs the ROM build: every event does, except a push whose range changes markdown
# files only. Prints rom=true or rom=false. A range that cannot be read (first push of a branch,
# rewritten history) builds.
# Usage: rom-needed.sh <event name> <commit before> <commit after>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

(( $# == 3 )) || die "usage: rom-needed.sh <event name> <commit before> <commit after>"
event=$1 before=$2 after=$3

if [ "$event" != push ] || ! git cat-file -e "$before^{commit}" 2>/dev/null; then
    echo rom=true
    exit 0
fi
changed=$(git diff --name-only --no-renames "$before" "$after") || die "cannot diff $before..$after"
if grep -qv -e '\.md$' -e '^$' <<< "$changed"; then
    echo rom=true
else
    echo rom=false
fi
