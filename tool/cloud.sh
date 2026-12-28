#!/usr/bin/env bash
set -euo pipefail

workflow=${1:-}
case "$workflow" in
  status|dev|build|ci) shift ;;
  *) echo 'Usage: bash tool/cloud.sh status|dev|build|ci [input=value ...]' >&2; exit 2 ;;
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
commit=$(git rev-parse HEAD)
if [[ "$workflow" == status ]]; then
  printf 'Actions for %s:%s (%s)\n' "$repo" "$branch" "$commit"
  gh run list -R "$repo" --branch "$branch" --commit "$commit" --limit 50 \
    --json workflowName,event,status,conclusion,url \
    --jq 'if length == 0 then "No matching runs." else .[] | [.workflowName, .event, (if .conclusion == "" then .status else .conclusion end), .url] | @tsv end'
  exit 0
fi
status=$(git status --porcelain)
if [[ -n "$status" ]]; then
  echo 'Commit and push your changes first. Actions cannot see local edits.' >&2
  exit 1
fi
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
printf '%s\n' "$url"
# The branch can move between ls-remote and dispatch. Only follow this exact run.
actual=$(gh run view "$run_id" -R "$repo" --json headSha,headBranch,event \
  --jq '[.headSha, .headBranch, .event] | @tsv')
if [[ "$actual" != "$commit"$'\t'"$branch"$'\t'workflow_dispatch ]]; then
  printf 'Unexpected run. Expected dispatch on %s at %s, received %s\n' "$branch" "$commit" "$actual" >&2
  exit 1
fi
printf 'Artifacts: gh run download %s -R %s\n' "$run_id" "$repo"
if ! gh run watch "$run_id" -R "$repo" --exit-status --interval 5; then
  gh run view "$run_id" -R "$repo" --log-failed
  exit 1
fi
