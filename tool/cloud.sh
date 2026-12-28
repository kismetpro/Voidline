#!/usr/bin/env bash
set -euo pipefail

workflow=${1:-}
case "$workflow" in
  dev|build|ci) shift ;;
  *) echo 'Usage: bash tool/cloud.sh dev|build|ci [input=value ...]' >&2; exit 2 ;;
esac

branch=$(git branch --show-current)
origin=$(git remote get-url origin)
case "$origin" in
  https://github.com/*) repo=${origin#https://github.com/} ;;
  git@github.com:*) repo=${origin#git@github.com:} ;;
  ssh://git@github.com/*) repo=${origin#ssh://git@github.com/} ;;
  *) echo 'Expected a GitHub origin remote.' >&2; exit 2 ;;
esac
repo=${repo%.git}
if [[ ! "$repo" =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ || -z "$branch" ]]; then
  echo 'Check out a branch with a GitHub origin first.' >&2
  exit 2
fi
status=$(git status --porcelain)
if [[ -n "$status" ]]; then
  echo 'Commit and push your changes first. Actions cannot see local edits.' >&2
  exit 1
fi
commit=$(git rev-parse HEAD)
remote=$(git ls-remote --heads origin "refs/heads/$branch")
if [[ "${remote%%[[:space:]]*}" != "$commit" ]]; then
  echo 'The remote branch is missing or differs from HEAD. Sync it first.' >&2
  exit 1
fi

args=()
for field in "$@"; do
  if [[ ! "$field" =~ ^[a-z_]+=.+$ ]]; then
    echo 'Expected input=value.' >&2
    exit 2
  fi
  args+=(-f "$field")
done
printf 'Running %s on %s:%s (%s)\n' "$workflow" "$repo" "$branch" "$commit"
url=$(GH_PROMPT_DISABLED=1 gh workflow run "$workflow.yml" -R "$repo" --ref "$branch" "${args[@]}" </dev/null)
if [[ ! "$url" =~ /actions/runs/([0-9]+)$ ]]; then
  echo "Dispatched without a run URL. Check gh run list -R $repo --workflow $workflow.yml --commit $commit" >&2
  exit 1
fi
run_id=${BASH_REMATCH[1]}
printf '%s\nArtifacts: gh run download %s -R %s\n' "$url" "$run_id" "$repo"
if ! gh run watch "$run_id" -R "$repo" --exit-status --interval 5; then
  gh run view "$run_id" -R "$repo" --log-failed
  exit 1
fi
