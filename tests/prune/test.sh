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
# Merged work ends on a commit that cites its ticket, as every commit of the flow does.
land() { # <branch> <ticket>: a branch with its own commit, fast-forwarded into flow
    git -C "$repo" switch -q -c "$1" flow
    commit "$repo" "work (#$2)"
    git -C "$repo" switch -q flow
    git -C "$repo" merge -q --ff-only "$1"
}
land fix/tk-aaaaaa-merged tk-aaaaaa
land fix/tk-bbbbbb-merged-wt tk-bbbbbb
land fix/tk-cccccc-dirty-wt tk-cccccc
land fix/tk-ffffff-current tk-ffffff
land feature/L1-merged L1
# Fresh branches sit on the flow tip, which is the commit of another ticket: they are ancestors of
# flow but carry no work, so they must never be taken for merged ones.
git -C "$repo" branch fix/tk-a1b2c3-fresh-wt
git -C "$repo" branch fix/tk-d4e5f6-fresh
git -C "$repo" branch fix/tk-dddddd-unmerged
git -C "$repo" branch fix/tk-eeeeee-unmerged-wt
git -C "$repo" worktree add -q "$tmp/wt-merged" fix/tk-bbbbbb-merged-wt
git -C "$repo" worktree add -q "$tmp/wt-dirty" fix/tk-cccccc-dirty-wt
git -C "$repo" worktree add -q "$tmp/wt-unmerged" fix/tk-eeeeee-unmerged-wt
git -C "$repo" worktree add -q "$tmp/wt-fresh" fix/tk-a1b2c3-fresh-wt
git -C "$tmp/wt-unmerged" commit -q --allow-empty -m "unmerged work in a worktree (#tk-eeeeee)"
git -C "$repo" switch -q fix/tk-dddddd-unmerged
commit "$repo" "unmerged work (#tk-dddddd)"
git -C "$repo" switch -q fix/tk-ffffff-current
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

# A branch with no commit of its own is kept, with or without a clean worktree.
has "$out" "keep worktree $tmp/wt-fresh: branch fix/tk-a1b2c3-fresh-wt no commit of its own citing tk-a1b2c3" "fresh worktree"
[ -d "$tmp/wt-fresh" ] || die "the worktree of a fresh branch was removed"
branch_exists fix/tk-a1b2c3-fresh-wt || die "a fresh branch with a worktree was deleted"
has "$out" "keep branch fix/tk-d4e5f6-fresh: no commit of its own citing tk-d4e5f6" "fresh branch"
branch_exists fix/tk-d4e5f6-fresh || die "a fresh branch was deleted"

# The current branch is merged (it sits on the old flow tip) and still stays; so do the protected names.
has "$out" "keep branch fix/tk-ffffff-current: current branch" "current branch"
branch_exists fix/tk-ffffff-current || die "current branch deleted"
for name in flow main develop; do
    has "$out" "keep branch $name: protected" "protected $name"
    branch_exists "$name" || die "protected branch $name deleted"
done
# PRUNE_PROTECTED is read: a landed branch is kept when listed, a plain merged branch when not.
land fix/tk-b0b0b0-env tk-b0b0b0
git -C "$repo" switch -q fix/tk-ffffff-current
out=$(cd "$repo" && PRUNE_BASE=flow PRUNE_PROTECTED="flow fix/tk-b0b0b0-env" "$prune")
has "$out" "keep branch fix/tk-b0b0b0-env: protected" "PRUNE_PROTECTED is read"
out=$(cd "$repo" && PRUNE_BASE=flow PRUNE_PROTECTED="flow" "$prune")
has "$out" "would delete branch fix/tk-b0b0b0-env: merged into flow" "PRUNE_PROTECTED is read"

# A missing base and a bad argument fail.
if (cd "$repo" && "$prune" --base no-such-ref) >/dev/null 2>&1; then die "a missing base was accepted"; fi
if (cd "$repo" && "$prune" --bogus) >/dev/null 2>&1; then die "an unknown argument was accepted"; fi

# Remote mode: merged <kind>/<ticket>-<slug> branches are deleted, the rest stays.
# The local apply above removed feature/L1-merged: land a branch again to push it.
land feature/L1-merged L1
git -C "$repo" push -q origin flow
git -C "$repo" switch -q fix/tk-ffffff-current
git -C "$repo" push -q origin main develop fix/tk-ffffff-current fix/tk-dddddd-unmerged
git -C "$repo" push -q origin feature/L1-merged fix/tk-d4e5f6-fresh flow:refs/heads/oddname
out=$(cd "$repo" && "$prune" --remote origin)
has "$out" "would delete remote feature/L1-merged: merged into origin/flow" "remote dry run"
remote_exists feature/L1-merged || die "the remote dry run deleted a branch"
out=$(cd "$repo" && "$prune" --apply --remote origin)
has "$out" "deleted remote feature/L1-merged: merged into origin/flow" "remote apply"
has "$out" "deleted remote fix/tk-ffffff-current: merged into origin/flow" "remote apply"
has "$out" "keep remote fix/tk-dddddd-unmerged: not merged into origin/flow" "remote unmerged"
has "$out" "keep remote fix/tk-d4e5f6-fresh: no commit of its own citing tk-d4e5f6" "remote fresh branch"
has "$out" "keep remote oddname: name is not <kind>/<ticket>-<slug>" "remote name pattern"
has "$out" "keep remote flow: protected" "remote protected"
remote_exists feature/L1-merged && die "merged remote branch kept"
for name in flow main develop fix/tk-dddddd-unmerged fix/tk-d4e5f6-fresh oddname; do
    remote_exists "$name" || die "remote branch $name deleted"
done

echo "prune tests passed"
