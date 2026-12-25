#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The mutable build inputs stay pinned exactly (tk-b62c0a): GitHub actions by
# commit SHA, the container base and the lint images by manifest digest, the
# repo launcher by checksum. A floating tag, a bare ADD of the launcher or an
# unpinned image refuses: a retagged ref would silently change what the build
# runs.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

floating_refs() { # <file>: every action ref that is not a 40-hex commit SHA
    awk '{
        if (match($0, /uses: actions\/[a-z0-9_-]+@[A-Za-z0-9_.+-]+/)) {
            ref = substr($0, RSTART, RLENGTH)
            if (ref !~ /@[0-9a-f]{40}$/) print ref
        }
    }' "$1"
}

for wf in build.yml tk.yml cleanup.yml; do
    f=$root/.github/workflows/$wf
    [ -f "$f" ] || die "$wf is missing"
    floats=$(floating_refs "$f")
    [ -z "$floats" ] || die "$wf runs floating action refs: $floats"
done

cf=$root/container/Containerfile
grep -Eq '^FROM docker.io/library/ubuntu:24\.04@sha256:[0-9a-f]{64}' "$cf" \
    || die 'Containerfile: the ubuntu base is not pinned by digest'
grep -Fq 'https://storage.googleapis.com/git-repo-downloads/repo' "$cf" \
    || die 'Containerfile: the repo launcher fetch is missing'
grep -Eq 'ADD .+https://storage\.googleapis\.com/git-repo-downloads/repo' "$cf" \
    && die 'Containerfile: the repo launcher is ADDed without verification'
grep -Fq 'sha256sum -c' "$cf" \
    || die 'Containerfile: the launcher checksum is not verified at image build'
grep -Eq '[0-9a-f]{64}  ' "$cf" \
    || die 'Containerfile: the repo launcher checksum value is missing'

lint=$root/scripts/lint.sh
for image in koalaman/shellcheck rhysd/actionlint; do
    grep -Eq "docker.io/$image@sha256:[0-9a-f]{64}" "$lint" \
        || die "lint.sh: the $image image is not pinned by digest"
done

# The host tests run the same pinned shellcheck image as the lint (tk-fdb604):
# one digest, or the two jobs drift apart with the host's ambient shellcheck
# (run 51629452959: the hosted shellcheck failed what the pinned lint passes).
grep -Eq 'docker\.io/koalaman/shellcheck@sha256:[0-9a-f]{64}' "$root/tests/test.sh" \
    || die 'tests/test.sh: the shellcheck image is not pinned by digest'
[ "$(grep -ho 'docker\.io/koalaman/shellcheck@sha256:[0-9a-f]\{40,64\}' "$root/scripts/lint.sh" "$root/tests/test.sh" | sort -u | wc -l)" = 1 ] \
    || die 'the pinned shellcheck image differs between lint.sh and tests/test.sh'

# The guard must fail on a floating tag and pass on a pinned SHA (edge cases).
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/pins.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
printf '      - uses: actions/checkout@v7\n' > "$tmp/bad.yml"
out=$(floating_refs "$tmp/bad.yml")
[ -n "$out" ] || die 'the floating-ref check accepts a major tag'
printf '      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7\n' > "$tmp/ok.yml"
out=$(floating_refs "$tmp/ok.yml")
[ -z "$out" ] || die 'the floating-ref check refuses a pinned SHA'
printf 'inputs pinned\n'
