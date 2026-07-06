#!/usr/bin/env bash
# Verify repository metadata and signatures before publishing.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="${REPO_DIR:-$ROOT_DIR/build/repo}"
SUITE="${SUITE:-noble}"
COMPONENT="${COMPONENT:-main}"
ARCH="${ARCH:-amd64}"
RUN_APT_UPDATE_TEST="${RUN_APT_UPDATE_TEST:-true}"

cd "$ROOT_DIR"

if [[ ! -d "$REPO_DIR/dists/$SUITE" ]]; then
  echo "Repository not found at $REPO_DIR/dists/$SUITE" >&2
  exit 1
fi

release="$REPO_DIR/dists/$SUITE/Release"
packages_gz="$REPO_DIR/dists/$SUITE/$COMPONENT/binary-$ARCH/Packages.gz"

for required in "$release" "$packages_gz"; do
  if [[ ! -f "$required" ]]; then
    echo "Missing required repository file: $required" >&2
    exit 1
  fi
done

if [[ -f "$REPO_DIR/dists/$SUITE/InRelease" ]]; then
  echo "Verifying InRelease signature"
  gpg --verify "$REPO_DIR/dists/$SUITE/InRelease"
elif [[ -f "$REPO_DIR/dists/$SUITE/Release.gpg" ]]; then
  echo "Verifying Release.gpg signature"
  gpg --verify "$REPO_DIR/dists/$SUITE/Release.gpg" "$release"
else
  echo "No signature files found; set APT_SIGNING_KEY during assemble" >&2
  exit 1
fi

packages_file="$(mktemp)"
trap 'rm -f "$packages_file"' EXIT
gzip -dc "$packages_gz" >"$packages_file"
actual_sha256="$(sha256sum "$packages_file" | awk '{print $1}')"
expected_sha256="$(awk -v component="${COMPONENT}/binary-${ARCH}/Packages.gz" '
  $1 == "SHA256:" { getline; hash=$1; getline; file=$1; if (file == component) print hash }
' "$release")"

if [[ -z "$expected_sha256" ]]; then
  echo "Could not find Packages.gz checksum in Release" >&2
  exit 1
fi

if [[ "$actual_sha256" != "$expected_sha256" ]]; then
  echo "Checksum mismatch for Packages.gz" >&2
  echo "  expected: $expected_sha256" >&2
  echo "  actual:   $actual_sha256" >&2
  exit 1
fi

echo "Release metadata checksums are consistent"

if [[ "$RUN_APT_UPDATE_TEST" == "true" ]] && command -v docker >/dev/null 2>&1; then
  port="$(python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("", 0))
print(s.getsockname()[1])
s.close()
PY
)"
  keyring_dir="$(mktemp -d)"
  list_file="$(mktemp)"
  trap 'rm -f "$packages_file" "$list_file"; rm -rf "$keyring_dir"; kill "$server_pid" 2>/dev/null || true' EXIT

  if [[ -z "${APT_SIGNING_KEY_ID:-}" ]]; then
    echo "APT_SIGNING_KEY_ID is required for apt-get update verification" >&2
    exit 1
  fi

  gpg --batch --export "${APT_SIGNING_KEY_ID}" | gpg --dearmor >"$keyring_dir/apt-repo.gpg"
  echo "deb [signed-by=/etc/apt/keyrings/apt-repo.gpg] http://127.0.0.1:${port}/ ${SUITE} ${COMPONENT}" >"$list_file"

  python3 -m http.server "$port" --directory "$REPO_DIR" >/tmp/apt-verify-http.log 2>&1 &
  server_pid=$!
  sleep 1

  docker run --rm \
    --network host \
    -v "$list_file:/etc/apt/sources.list.d/local.list:ro" \
    -v "$keyring_dir/apt-repo.gpg:/etc/apt/keyrings/apt-repo.gpg:ro" \
    ubuntu:24.04 \
    bash -euxo pipefail -c 'apt-get update -qq'

  echo "apt-get update succeeded against local repository"
fi

echo "Repository verification passed"