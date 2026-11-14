#!/usr/bin/env bash
# Fetch each stack branch, create missing local branches, and report worktrees.
#
# Exit codes:
#   0 — every branch has a local ref and a worktree
#   1 — a branch exists neither on origin nor locally
#   5 — some branches have no worktree (listed under "Needs worktree:")

set -uo pipefail

if [ $# -eq 0 ]; then
  echo "Usage: preflight-stack.sh <branch1> <branch2> [...]" >&2
  exit 1
fi

worktree_for_branch() {
  local wt
  wt=$(git worktree list --porcelain | awk -v b="$1" '
    $1 == "worktree" { wt = $2 }
    $1 == "branch"   { if ($2 == "refs/heads/" b && !found) { print wt; found = 1 } }
  ')
  [ -n "$wt" ] && { echo "$wt"; return; }

  # A worktree mid-rebase is detached, so its branch only shows in rebase state.
  local path head_name
  while IFS= read -r path; do
    for dir in rebase-merge rebase-apply; do
      head_name=$(cat "$(git -C "$path" rev-parse --path-format=absolute --git-path "$dir/head-name")" 2>/dev/null) || continue
      if [ "$head_name" = "refs/heads/$1" ]; then
        echo "$path (rebase in progress)"
        return
      fi
    done
  done < <(git worktree list --porcelain | awk '$1 == "worktree" { print $2 }')
}

missing_ref=()
needs_worktree=()

for branch in "$@"; do
  fetched=1
  git fetch -q origin "$branch" 2>/dev/null || fetched=0

  if ! git rev-parse --verify -q "refs/heads/$branch" >/dev/null; then
    if [ "$fetched" -eq 1 ]; then
      git branch -q "$branch" "origin/$branch"
    else
      missing_ref+=("$branch")
      echo "✗ $branch — not on origin and no local branch"
      continue
    fi
  fi

  local_sha=$(git rev-parse --short "refs/heads/$branch")
  if [ "$fetched" -eq 1 ]; then
    origin_sha=$(git rev-parse --short "origin/$branch")
  else
    origin_sha="(not on origin)"
  fi

  wt=$(worktree_for_branch "$branch")
  if [ -z "$wt" ]; then
    needs_worktree+=("$branch")
    wt="NO WORKTREE"
  fi

  sync=""
  [ "$local_sha" != "$origin_sha" ] && sync=" (local differs from origin)"
  echo "$branch | $wt | local=$local_sha origin=$origin_sha$sync"
done

if [ ${#missing_ref[@]} -gt 0 ]; then
  exit 1
fi

if [ ${#needs_worktree[@]} -gt 0 ]; then
  echo
  echo "Needs worktree:"
  printf '  %s\n' "${needs_worktree[@]}"
  exit 5
fi

echo
echo "✓ All branches have a local ref and a worktree"
