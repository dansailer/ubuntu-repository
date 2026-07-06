#!/usr/bin/env bash
# Resolve the GitHub App bot identity used for signed git commits.
set -euo pipefail

: "${APP_SLUG:?APP_SLUG is required}"
: "${GH_TOKEN:?GH_TOKEN is required (GitHub App installation token)}"

api_url="${GITHUB_API_URL:-https://api.github.com}"
api_url="${api_url%/}"
bot_login="${APP_SLUG}[bot]"

if command -v gh >/dev/null 2>&1; then
  if [[ -n "${GITHUB_SERVER_URL:-}" ]]; then
    export GH_HOST="${GITHUB_SERVER_URL#https://}"
    GH_HOST="${GH_HOST#http://}"
  fi
  user_json="$(GH_TOKEN="${GH_TOKEN}" gh api "/users/${bot_login}")"
else
  encoded_login="$(python3 -c "import urllib.parse, sys; print(urllib.parse.quote(sys.argv[1], safe=''))" "${bot_login}")"
  user_json="$(curl -fsSL \
    -H "Authorization: Bearer ${GH_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    "${api_url}/users/${encoded_login}")"
fi

user_id="$(python3 -c "import json, sys; print(json.loads(sys.argv[1])['id'])" "${user_json}")"
user_name="$(python3 -c "import json, sys; print(json.loads(sys.argv[1])['login'])" "${user_json}")"
email="${user_id}+${user_name}@users.noreply.github.com"

export GIT_AUTHOR_NAME="${user_name}"
export GIT_AUTHOR_EMAIL="${email}"
export GIT_COMMITTER_NAME="${user_name}"
export GIT_COMMITTER_EMAIL="${email}"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "name=${user_name}"
    echo "email=${email}"
  } >>"${GITHUB_OUTPUT}"
fi

echo "GitHub App committer: ${user_name} <${email}>"