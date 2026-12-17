#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The auto-merge job holds contents:write: it must run the tk CLI of the base branch, never the
# copy the pushed branch carries. The step is extracted from the workflow and run for real
# against a fixture repository whose branch ships a hostile tk.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The 'run: |' block of the auto-merge step that calls 'tk ci <ref> merge'. The writing job and
# its step are asserted first, then the block is dedented into a standalone script. No YAML
# library is needed: this workflow's block scalars are plain text. An argument names another
# workflow file, so the step of an older revision can be held to the same proof.
wf=${1:-$root/.github/workflows/tk.yml}
python3 -I - "$wf" "$tmp/step.sh" <<'PY'
import re
import sys
import textwrap

path, out = sys.argv[1:]
lines = open(path, encoding="utf-8").read().split("\n")
bounds, job, start = {}, None, None
for i, line in enumerate(lines):
    match = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
    if match:
        if job is not None:
            bounds[job] = (start, i)
        job, start = match.group(1), i
if job is not None:
    bounds[job] = (start, len(lines))
assert "auto-merge" in bounds, "the workflow has no auto-merge job"
first, last = bounds["auto-merge"]
body = lines[first:last]
assert any("contents: write" in line for line in body), "auto-merge no longer the writing job"
blocks = []
for i, line in enumerate(body):
    if re.match(r"^ +run: \|\s*$", line):
        indent = len(line) - len(line.lstrip())
        block = []
        for nxt in body[i + 1:]:
            if nxt.strip() and len(nxt) - len(nxt.lstrip()) <= indent:
                break
            block.append(nxt)
        text = textwrap.dedent("\n".join(block)).strip("\n") + "\n"
        if "merge --sha" in text:
            blocks.append(text)
assert len(blocks) == 1, "expected exactly one auto-merge step calling tk ci merge, got %d" % len(blocks)
open(out, "w", encoding="utf-8").write(blocks[0])
PY

# Fixture: a base branch (flow) with a trusted tk, and a pushed branch whose tk is hostile.
fx=$tmp/fx
git init -q --bare "$tmp/origin.git"
git init -q -b flow "$fx"
git -C "$fx" config user.email t@example.invalid
git -C "$fx" config user.name t
mkdir -p "$fx/.tk/bin" "$fx/.tk/tk"
printf '#!/bin/sh\necho "trusted $*"\n' > "$fx/.tk/bin/tk"
printf '# trusted gate\n' > "$fx/.tk/tk/gate.py"
chmod 755 "$fx/.tk/bin/tk"
git -C "$fx" add -A
git -C "$fx" commit -q -m base
git -C "$fx" remote add origin "$tmp/origin.git"
git -C "$fx" push -q origin flow
git -C "$fx" switch -q -c fix/tk-aaaaaa-x
printf '#!/bin/sh\necho "UNTRUSTED $*"\ntouch "%s/pwned"\n' "$tmp" > "$fx/.tk/bin/tk"
chmod 755 "$fx/.tk/bin/tk"
git -C "$fx" commit -q -am hostile
git -C "$fx" push -q origin fix/tk-aaaaaa-x

run_step() { # [env assignments for the step...]
    rm -rf "$tmp/runner"
    mkdir -p "$tmp/runner"
    (cd "$fx" && env GITHUB_WORKSPACE="$fx" RUNNER_TEMP="$tmp/runner" \
        TK_REF=fix/tk-aaaaaa-x TK_SHA=deadbeef TK_FORGE_TOKEN=unused TK_BIN= "$@" bash "$tmp/step.sh" 2>&1)
}

out=$(run_step) || die "the merge step failed on a fixture with a trusted base: $out"
[[ $out == *"trusted ci fix/tk-aaaaaa-x merge --sha deadbeef"* ]] || die "the base tk was not run: $out"
[[ $out != *UNTRUSTED* && ! -e "$tmp/pwned" ]] || die "the branch's own tk ran with the write token: $out"

# TK_BIN does not lift the rule: the writing job still runs the base copy.
out=$(run_step TK_BIN="$fx/.tk/bin/tk") || die "the merge step failed with TK_BIN set: $out"
[[ $out == *"trusted ci fix/tk-aaaaaa-x"* ]] || die "TK_BIN replaced the base tk: $out"
[[ $out != *UNTRUSTED* && ! -e "$tmp/pwned" ]] || die "TK_BIN ran the branch's tk: $out"

# A base without the vendored tk fails loud instead of falling back to the branch copy.
git -C "$fx" switch -q flow
git -C "$fx" rm -q -r .tk
git -C "$fx" commit -q -m "no vendored tk"
git -C "$fx" push -q origin flow
git -C "$fx" switch -q fix/tk-aaaaaa-x
if out=$(run_step); then die "the step passed without a trusted tk on the base: $out"; fi
[[ $out != *UNTRUSTED* && ! -e "$tmp/pwned" ]] || die "fell back to the branch's tk: $out"

# The manifest records the vendored tool and the files tk installs: a branch that edits
# .tk/bin/tk without running 'tk align --fix tk' fails here.
python3 -I - "$root" <<'PY'
import hashlib
import json
import os
import sys

root = sys.argv[1]
manifest = json.load(open(os.path.join(root, ".tk", "installed.json"), encoding="utf-8"))
for rel in (".tk/bin/tk", ".tk/tk/gate.py", ".github/workflows/tk.yml", "Makefile"):
    assert rel in manifest, ".tk/installed.json does not record %s: run tk align --fix all" % rel
for rel in (".tk/bin/tk", ".tk/tk/gate.py"):
    sha = hashlib.sha256(open(os.path.join(root, rel), "rb").read()).hexdigest()
    assert manifest[rel] == sha, "%s differs from its recorded install: run tk align --fix tk" % rel
PY

echo "ci tests passed"
