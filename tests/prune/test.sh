#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# scripts/prune-merged.sh on a throwaway repository: merged things go, everything else stays.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
prune=$root/scripts/prune-merged.sh
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

has() { grep -Fxq -- "$2" <<<"$1" || die "$3: missing line '$2' in: $1"; }
branch_exists() { git -C "$repo" show-ref --verify --quiet "refs/heads/$1"; }
remote_exists() { git --git-dir="$origin" show-ref --verify --quiet "refs/heads/$1"; }
commit() { git -C "$1" commit -q --allow-empty -m "$2"; }

origin=$tmp/origin.git
repo=$tmp/repo
git init -q --bare -b flow "$origin"
git init -q -b flow "$repo"
git -C "$repo" remote add origin "$origin"
commit "$repo" base
git -C "$repo" branch main
git -C "$repo" branch develop
git -C "$repo" branch fix/tk-aaaaaa-merged
git -C "$repo" branch fix/tk-bbbbbb-merged-wt
git -C "$repo" branch fix/tk-cccccc-dirty-wt
git -C "$repo" branch fix/tk-dddddd-unmerged
git -C "$repo" branch fix/tk-eeeeee-unmerged-wt
git -C "$repo" worktree add -q "$tmp/wt-merged" fix/tk-bbbbbb-merged-wt
git -C "$repo" worktree add -q "$tmp/wt-dirty" fix/tk-cccccc-dirty-wt
git -C "$repo" worktree add -q "$tmp/wt-unmerged" fix/tk-eeeeee-unmerged-wt
git -C "$repo" switch -q fix/tk-dddddd-unmerged
commit "$repo" "unmerged work"
git -C "$tmp/wt-unmerged" commit -q --allow-empty -m "unmerged work in a worktree"
git -C "$repo" switch -q -c fix/tk-ffffff-current flow
printf 'x' > "$tmp/wt-dirty/untracked"
# flow moves on: the merged branches are now behind it.
git -C "$repo" switch -q flow
commit "$repo" "flow moves on"
git -C "$repo" switch -q fix/tk-ffffff-current
git -C "$repo" push -q origin flow
git -C "$repo" fetch -q origin

export PRUNE_BASE=origin/flow
before=$(git -C "$repo" for-each-ref --format='%(refname) %(objectname)' refs/heads; git -C "$repo" worktree list)

# Dry run: the decisions are printed and nothing changes.
out=$(cd "$repo" && "$prune")
has "$out" "would delete branch fix/tk-aaaaaa-merged: merged into origin/flow" "dry run"
has "$out" "would delete worktree $tmp/wt-merged: branch fix/tk-bbbbbb-merged-wt merged into origin/flow" "dry run"
after=$(git -C "$repo" for-each-ref --format='%(refname) %(objectname)' refs/heads; git -C "$repo" worktree list)
[ "$before" = "$after" ] || die "the dry run changed the repository"
[ -d "$tmp/wt-merged" ] || die "the dry run removed a worktree"

# Apply.
out=$(cd "$repo" && "$prune" --apply)
has "$out" "deleted branch fix/tk-aaaaaa-merged: merged into origin/flow" "apply"
has "$out" "deleted worktree $tmp/wt-merged: branch fix/tk-bbbbbb-merged-wt merged into origin/flow" "apply"
branch_exists fix/tk-aaaaaa-merged && die "merged branch kept"
branch_exists fix/tk-bbbbbb-merged-wt && die "merged branch of a clean worktree kept"
[ ! -e "$tmp/wt-merged" ] || die "merged worktree kept"

has "$out" "keep worktree $tmp/wt-dirty: uncommitted changes" "dirty worktree"
branch_exists fix/tk-cccccc-dirty-wt || die "branch of a dirty worktree deleted"
[ -f "$tmp/wt-dirty/untracked" ] || die "dirty worktree touched"
has "$out" "keep branch fix/tk-cccccc-dirty-wt: checked out in $tmp/wt-dirty" "dirty worktree branch"

has "$out" "keep branch fix/tk-dddddd-unmerged: not merged into origin/flow" "unmerged"
branch_exists fix/tk-dddddd-unmerged || die "unmerged branch deleted"
has "$out" "keep worktree $tmp/wt-unmerged: branch fix/tk-eeeeee-unmerged-wt not merged into origin/flow" "unmerged worktree"
[ -d "$tmp/wt-unmerged" ] || die "unmerged worktree removed"
branch_exists fix/tk-eeeeee-unmerged-wt || die "unmerged worktree branch deleted"

# The current branch is merged (it sits on the old flow tip) and still stays; so do the protected names.
has "$out" "keep branch fix/tk-ffffff-current: current branch" "current branch"
branch_exists fix/tk-ffffff-current || die "current branch deleted"
for name in flow main develop; do
    has "$out" "keep branch $name: protected" "protected $name"
    branch_exists "$name" || die "protected branch $name deleted"
done
# PRUNE_PROTECTED is read: with a shorter list, main is a plain merged branch.
out=$(cd "$repo" && PRUNE_BASE=flow PRUNE_PROTECTED="flow" "$prune")
has "$out" "would delete branch main: merged into flow" "PRUNE_PROTECTED is read"

# A missing base and a bad argument fail.
if (cd "$repo" && "$prune" --base no-such-ref) >/dev/null 2>&1; then die "a missing base was accepted"; fi
if (cd "$repo" && "$prune" --bogus) >/dev/null 2>&1; then die "an unknown argument was accepted"; fi

# Remote mode: merged <kind>/<ticket>-<slug> branches are deleted, the rest stays.
git -C "$repo" push -q origin main develop fix/tk-ffffff-current fix/tk-dddddd-unmerged
git -C "$repo" push -q origin flow:refs/heads/feature/L1-merged flow:refs/heads/oddname
out=$(cd "$repo" && "$prune" --remote origin)
has "$out" "would delete remote feature/L1-merged: merged into origin/flow" "remote dry run"
remote_exists feature/L1-merged || die "the remote dry run deleted a branch"
out=$(cd "$repo" && "$prune" --apply --remote origin)
has "$out" "deleted remote feature/L1-merged: merged into origin/flow" "remote apply"
has "$out" "deleted remote fix/tk-ffffff-current: merged into origin/flow" "remote apply"
has "$out" "keep remote fix/tk-dddddd-unmerged: not merged into origin/flow" "remote unmerged"
has "$out" "keep remote oddname: name is not <kind>/<ticket>-<slug>" "remote name pattern"
has "$out" "keep remote flow: protected" "remote protected"
remote_exists feature/L1-merged && die "merged remote branch kept"
for name in flow main develop fix/tk-dddddd-unmerged oddname; do
    remote_exists "$name" || die "remote branch $name deleted"
done

echo "prune tests passed"
