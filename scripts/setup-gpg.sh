#!/usr/bin/env bash
# Import the APT signing key for non-interactive reprepro use in CI.
set -euo pipefail

: "${APT_SIGNING_KEY:?APT_SIGNING_KEY is required (armored private key)}"
: "${APT_SIGNING_KEY_ID:?APT_SIGNING_KEY_ID is required (key fingerprint or ID)}"

if [[ -z "${GNUPGHOME:-}" ]]; then
  GNUPGHOME="$(mktemp -d)"
  export GNUPGHOME
  chmod 700 "$GNUPGHOME"
fi
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"

if [[ -n "${APT_SIGNING_PASSPHRASE:-}" ]]; then
  if ! grep -q '^allow-loopback-pinentry$' "$GNUPGHOME/gpg-agent.conf" 2>/dev/null; then
    cat >>"$GNUPGHOME/gpg-agent.conf" <<'EOF'
allow-loopback-pinentry
default-cache-ttl 3600
max-cache-ttl 3600
EOF
  fi
  gpgconf --kill gpg-agent 2>/dev/null || true
  gpgconf --launch gpg-agent
fi

key_file="$(mktemp)"
trap 'rm -f "$key_file"' EXIT
printf '%s' "${APT_SIGNING_KEY}" >"$key_file"

if [[ -n "${APT_SIGNING_PASSPHRASE:-}" ]]; then
  printf '%s' "${APT_SIGNING_PASSPHRASE}" | gpg --batch --pinentry-mode loopback --passphrase-fd 0 \
    --import "$key_file"
  printf '%s' "${APT_SIGNING_PASSPHRASE}" | gpg --batch --pinentry-mode loopback --passphrase-fd 0 \
    --default-key "${APT_SIGNING_KEY_ID}" --clearsign /dev/null >/dev/null 2>&1 || true
else
  gpg --batch --import "$key_file"
fi

gpg --list-secret-keys "${APT_SIGNING_KEY_ID}"