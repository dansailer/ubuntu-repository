#!/usr/bin/env bash
# Atomically publish a built repository to the Apache document root.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="${REPO_DIR:-$ROOT_DIR/build/repo}"
SUITE="${SUITE:-noble}"

: "${APT_PUBLISH_TARGET:?APT_PUBLISH_TARGET is required (user@host:/path/to/apt-root)}"
: "${APT_PUBLISH_URL:?APT_PUBLISH_URL is required for post-publish verification (https://apt.example.com/)}"

if [[ ! -d "$REPO_DIR/dists/$SUITE" ]]; then
  echo "Repository not found at $REPO_DIR/dists/$SUITE; run assemble-repo.sh first" >&2
  exit 1
fi

if [[ ! "$APT_PUBLISH_TARGET" =~ ^[A-Za-z0-9._@+-]+:[^[:space:]]+$ ]]; then
  echo "APT_PUBLISH_TARGET must look like user@host:/absolute/path" >&2
  exit 1
fi

target="${APT_PUBLISH_TARGET%/}"
remote_host="${target%%:*}"
remote_root="${target#*:}"

if [[ ! "$remote_root" =~ ^/ ]]; then
  echo "Remote publish path must be absolute: $remote_root" >&2
  exit 1
fi

staging="${remote_root}/.staging-$(date +%s)-$$"
current="${remote_root}/current"
previous="${remote_root}/previous"

echo "Publishing to staging directory: ${remote_host}:${staging}"
rsync -a --delete "${REPO_DIR}/" "${remote_host}:${staging}/"

echo "Activating repository atomically"
ssh -o BatchMode=yes "${remote_host}" \
  "REMOTE_ROOT=$(printf '%q' "$remote_root")" \
  "REMOTE_STAGING=$(printf '%q' "$staging")" \
  "REMOTE_CURRENT=$(printf '%q' "$current")" \
  "REMOTE_PREVIOUS=$(printf '%q' "$previous")" \
  bash -s <<'EOF'
set -euo pipefail
rm -rf "${REMOTE_PREVIOUS}"
if [[ -e "${REMOTE_CURRENT}" ]]; then
  mv "${REMOTE_CURRENT}" "${REMOTE_PREVIOUS}"
fi
mv "${REMOTE_STAGING}" "${REMOTE_CURRENT}"
EOF

if [[ -n "${APT_SIGNING_KEY_ID:-}" ]]; then
  key_dir="${REPO_DIR}/keys"
  mkdir -p "$key_dir"
  gpg --batch --export "${APT_SIGNING_KEY_ID}" | gpg --dearmor >"$key_dir/apt-repo.gpg"
  gpg --batch --export "${APT_SIGNING_KEY_ID}" --armor >"$key_dir/apt-repo.asc"
  rsync -a "$key_dir/" "${remote_host}:${current}/keys/"
fi

if ! "$ROOT_DIR/scripts/post-publish-verify.sh"; then
  echo "Post-publish verification failed; attempting rollback" >&2
  ssh -o BatchMode=yes "${remote_host}" \
    "REMOTE_CURRENT=$(printf '%q' "$current")" \
    "REMOTE_PREVIOUS=$(printf '%q' "$previous")" \
    bash -s <<'EOF' || true
set -euo pipefail
if [[ -e "${REMOTE_PREVIOUS}" ]]; then
  rm -rf "${REMOTE_CURRENT}"
  mv "${REMOTE_PREVIOUS}" "${REMOTE_CURRENT}"
fi
EOF
  exit 1
fi

echo "Published repository to ${remote_host}:${current}"
echo "Clients should use: deb [signed-by=...] ${APT_PUBLISH_URL} ${SUITE} main"