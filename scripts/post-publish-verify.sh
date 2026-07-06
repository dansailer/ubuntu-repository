#!/usr/bin/env bash
# Verify the live published repository is consistent and usable by apt clients.
set -euo pipefail

: "${APT_PUBLISH_URL:?APT_PUBLISH_URL is required (https://apt.example.com/)}"

SUITE="${SUITE:-noble}"
COMPONENT="${COMPONENT:-main}"
ARCH="${ARCH:-amd64}"

base_url="${APT_PUBLISH_URL%/}/"
release_url="${base_url}dists/${SUITE}/Release"
inrelease_url="${base_url}dists/${SUITE}/InRelease"
packages_url="${base_url}dists/${SUITE}/${COMPONENT}/binary-${ARCH}/Packages.gz"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

curl -fsSL "$release_url" -o "$tmpdir/Release"
curl -fsSL "$packages_url" -o "$tmpdir/Packages.gz"

if curl -fsSL "$inrelease_url" -o "$tmpdir/InRelease" 2>/dev/null; then
  gpg --verify "$tmpdir/InRelease"
elif curl -fsSL "${base_url}dists/${SUITE}/Release.gpg" -o "$tmpdir/Release.gpg"; then
  gpg --verify "$tmpdir/Release.gpg" "$tmpdir/Release"
else
  echo "Could not fetch a signature for the live repository" >&2
  exit 1
fi

packages_file="$tmpdir/Packages"
gzip -dc "$tmpdir/Packages.gz" >"$packages_file"
actual_sha256="$(sha256sum "$packages_file" | awk '{print $1}')"
expected_sha256="$(awk -v component="${COMPONENT}/binary-${ARCH}/Packages.gz" '
  $1 == "SHA256:" { getline; hash=$1; getline; file=$1; if (file == component) print hash }
' "$tmpdir/Release")"

if [[ -z "$expected_sha256" ]]; then
  echo "Could not find Packages.gz checksum in live Release" >&2
  exit 1
fi

if [[ "$actual_sha256" != "$expected_sha256" ]]; then
  echo "Live repository checksum mismatch for Packages.gz" >&2
  exit 1
fi

if command -v docker >/dev/null 2>&1 && [[ -n "${APT_SIGNING_KEY_ID:-}" ]]; then
  keyring_dir="$(mktemp -d)"
  list_file="$(mktemp)"
  gpg --batch --export "${APT_SIGNING_KEY_ID}" | gpg --dearmor >"$keyring_dir/apt-repo.gpg"
  echo "deb [signed-by=/etc/apt/keyrings/apt-repo.gpg] ${base_url} ${SUITE} ${COMPONENT}" >"$list_file"

  docker run --rm \
    -v "$list_file:/etc/apt/sources.list.d/local.list:ro" \
    -v "$keyring_dir/apt-repo.gpg:/etc/apt/keyrings/apt-repo.gpg:ro" \
    ubuntu:24.04 \
    bash -euxo pipefail -c 'apt-get update -qq'

  rm -rf "$keyring_dir"
  rm -f "$list_file"
  echo "apt-get update succeeded against live repository"
fi

echo "Live repository verification passed"