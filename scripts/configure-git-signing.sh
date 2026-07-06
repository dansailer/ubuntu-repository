#!/usr/bin/env bash
# Configure git and GnuPG to create signed commits in CI.
set -euo pipefail

: "${GIT_SIGNING_KEY:?GIT_SIGNING_KEY is required (armored private key)}"
: "${GIT_SIGNING_KEY_ID:?GIT_SIGNING_KEY_ID is required (key fingerprint or ID)}"

export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-${GIT_COMMITTER_NAME:-github-actions[bot]}}"
export GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-$GIT_AUTHOR_NAME}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-${GIT_COMMITTER_EMAIL:-41898282+github-actions[bot]@users.noreply.github.com}}"
export GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-$GIT_AUTHOR_EMAIL}"

if [[ -z "${GNUPGHOME:-}" ]]; then
  GNUPGHOME="$(mktemp -d)"
  export GNUPGHOME
  chmod 700 "$GNUPGHOME"
fi

export APT_SIGNING_KEY="${GIT_SIGNING_KEY}"
export APT_SIGNING_KEY_ID="${GIT_SIGNING_KEY_ID}"
export APT_SIGNING_PASSPHRASE="${GIT_SIGNING_PASSPHRASE:-}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash "$ROOT_DIR/scripts/setup-gpg.sh"

git config --global user.name "${GIT_AUTHOR_NAME}"
git config --global user.email "${GIT_AUTHOR_EMAIL}"
git config --global user.signingkey "${GIT_SIGNING_KEY_ID}"
git config --global commit.gpgsign true
git config --global tag.gpgsign true
git config --global gpg.program gpg

echo "Configured signed git commits for ${GIT_AUTHOR_NAME} <${GIT_AUTHOR_EMAIL}>"