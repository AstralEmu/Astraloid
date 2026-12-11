#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Delete the branches and linked worktrees that are fully merged into the base branch.
#   prune-merged.sh [--apply] [--base <ref>]                   local branches and linked worktrees
#   prune-merged.sh [--apply] [--base <ref>] --remote <name>   branches of a remote
# Dry run unless --apply. One line per decision. "Merged" means the branch tip is an ancestor of
# the base (git merge-base --is-ancestor); nothing else is ever deleted.
# Environment: PRUNE_BASE (default origin/flow), PRUNE_PROTECTED (space separated names kept
# whatever happens, default "flow develop main"), PRUNE_REMOTE_PATTERN (ERE a remote branch name
# must match, default "<kind>/<ticket>-<slug>"), PRUNE_TICKET_PATTERN (ERE whose group 1 is the ticket
# id of a branch name; the tip commit of a branch must cite it to count as merged work).
set -euo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

base=${PRUNE_BASE:-origin/flow}
protected=${PRUNE_PROTECTED:-flow develop main}
remote_pattern=${PRUNE_REMOTE_PATTERN:-^[a-z]+/[^/]+-[^/]+$}
apply=0
remote=
while (( $# )); do
    case $1 in
        --apply) apply=1 ;;
        --base) (( $# >= 2 )) || die "--base needs a ref"; base=$2; shift ;;
        --remote) (( $# >= 2 )) || die "--remote needs a remote name"; remote=$2; shift ;;
        -h|--help) sed -n 3,11p "$0"; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done

git rev-parse --git-dir >/dev/null 2>&1 || die "not inside a git repository"
base_sha=$(git rev-parse --verify --quiet "$base^{commit}") || die "base $base does not exist"

verb_delete="would delete"
(( apply )) && verb_delete="deleted"

is_protected() { # <name>
    local p
    for p in $protected; do [ "$1" = "$p" ] && return 0; done
    return 1
}
is_merged() { git merge-base --is-ancestor "$1" "$base_sha"; }
# A branch created from flow and not committed yet is an ancestor of flow too. Merged work always
# ends on a commit that cites its ticket (the commit rule), a fresh branch ends on someone else's.
ticket_pattern=${PRUNE_TICKET_PATTERN:-^[A-Za-z]+/((tk-[0-9a-f]+)|([A-Za-z][0-9]+))(-|$)}
ticket_of() { [[ $1 =~ $ticket_pattern ]] && printf '%s' "${BASH_REMATCH[1]}"; }
keep_reason() { # <ref> <branch name>: why it stays; prints nothing when it can be deleted
    local ticket
    is_merged "$1" || { printf 'not merged into %s' "$base"; return 0; }
    ticket=$(ticket_of "$2") || { printf 'the name carries no ticket id'; return 0; }
    grep -Fqw -- "$ticket" <<<"$(git log -1 --format=%B "$1")" || printf 'no commit of its own citing %s' "$ticket"
}
say() { printf '%s\n' "$*"; }

if [ -n "$remote" ]; then
    git remote get-url "$remote" >/dev/null 2>&1 || die "no remote named $remote"
    git fetch --quiet --prune "$remote"
    while IFS= read -r ref; do
        name=${ref#refs/remotes/"$remote"/}
        [ "$name" = HEAD ] && continue
        if is_protected "$name"; then say "keep remote $name: protected"; continue; fi
        if ! [[ $name =~ $remote_pattern ]]; then say "keep remote $name: name is not <kind>/<ticket>-<slug>"; continue; fi
        reason=$(keep_reason "$ref" "$name")
        if [ -n "$reason" ]; then say "keep remote $name: $reason"; continue; fi
        if (( apply )); then
            git push --quiet "$remote" --delete "$name" || { say "keep remote $name: push --delete failed"; continue; }
        fi
        say "$verb_delete remote $name: merged into $base"
    done < <(git for-each-ref --format='%(refname)' "refs/remotes/$remote/")
    exit 0
fi

top=$(git rev-parse --show-toplevel)
# symbolic-ref exits 1 on a detached HEAD: that is an answer (no current branch), not a failure.
if ! current=$(git symbolic-ref --quiet --short HEAD); then current=; fi
declare -A held=() gone=()      # branch -> worktree path ; branch whose worktree is (to be) removed

worktree_decision() {
    local name=${branch:-}
    [ -n "$name" ] && held[$name]=$path
    if [ "$path" = "$top" ]; then say "keep worktree $path: current worktree"; return; fi
    if [ -n "$prunable" ]; then say "keep worktree $path: directory missing (git worktree prune)"; return; fi
    if [ -n "$locked" ]; then say "keep worktree $path: locked"; return; fi
    if [ -z "$name" ]; then say "keep worktree $path: detached HEAD"; return; fi
    if is_protected "$name"; then say "keep worktree $path: branch $name is protected"; return; fi
    reason=$(keep_reason "refs/heads/$name" "$name")
    if [ -n "$reason" ]; then say "keep worktree $path: branch $name $reason"; return; fi
    if [ -n "$(git -C "$path" status --porcelain 2>/dev/null || echo unreadable)" ]; then
        say "keep worktree $path: uncommitted changes"; return
    fi
    if (( apply )); then
        git worktree remove "$path" || { say "keep worktree $path: git worktree remove refused"; return; }
    fi
    gone[$name]=1
    say "$verb_delete worktree $path: branch $name merged into $base"
}

# Worktrees: the first listed is the primary checkout and is never removed.
first=1 path='' branch='' locked='' prunable=''
flush() {
    [ -n "$path" ] || return 0
    if (( first )); then
        first=0
        [ -n "$branch" ] && held[$branch]=$path
    else
        worktree_decision
    fi
    path='' branch='' locked='' prunable=''
}
while IFS= read -r line || [ -n "$line" ]; do
    case $line in
        "worktree "*) flush; path=${line#worktree } ;;
        "branch "*) branch=${line#branch refs/heads/} ;;
        locked*) locked=1 ;;
        prunable*) prunable=1 ;;
    esac
done < <(git worktree list --porcelain; echo)
flush

# Branches.
while IFS= read -r name; do
    if is_protected "$name"; then say "keep branch $name: protected"; continue; fi
    if [ "$name" = "$current" ]; then say "keep branch $name: current branch"; continue; fi
    if [ -n "${held[$name]:-}" ] && [ -z "${gone[$name]:-}" ]; then
        say "keep branch $name: checked out in ${held[$name]}"; continue
    fi
    sha=$(git rev-parse "refs/heads/$name")
    reason=$(keep_reason "$sha" "$name")
    if [ -n "$reason" ]; then say "keep branch $name: $reason"; continue; fi
    if (( apply )); then
        git update-ref -d "refs/heads/$name" "$sha" || { say "keep branch $name: update-ref refused"; continue; }
    fi
    say "$verb_delete branch $name: merged into $base"
done < <(git for-each-ref --format='%(refname:short)' refs/heads/)
