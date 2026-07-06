#!/usr/bin/env bash
# Create a signed commit and push it to a branch.
set -euo pipefail

: "${1:?Usage: commit-and-push.sh <commit-message> [path...]}"
message="$1"
shift

if (("$#" > 0)); then
  git add -- "$@"
else
  git add -A
fi

if git diff --cached --quiet; then
  echo "No staged changes to commit"
  exit 0
fi

git commit -S -m "$message"
git log -1 --show-signature

branch="${GIT_PUSH_BRANCH:-main}"
remote="${GIT_PUSH_REMOTE:-origin}"
push_url="${GIT_PUSH_URL:-}"

if [[ -n "${GH_TOKEN:-}" ]] && [[ -z "$push_url" ]]; then
  if [[ -n "${GITHUB_SERVER_URL:-}" ]]; then
    export GH_HOST="${GITHUB_SERVER_URL#https://}"
    GH_HOST="${GH_HOST#http://}"
  fi
  gh auth setup-git
fi

if [[ -n "$push_url" ]]; then
  git push "$push_url" "HEAD:${branch}"
else
  git push "$remote" "HEAD:${branch}"
fi