#!/usr/bin/env bash
# Build a complete APT repository from registry/manifest.yaml and .deb artifacts.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="${MANIFEST:-$ROOT_DIR/registry/manifest.yaml}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build}"
INCOMING_DIR="${INCOMING_DIR:-$BUILD_DIR/incoming}"
REPO_DIR="${REPO_DIR:-$BUILD_DIR/repo}"
CONF_DIR="${CONF_DIR:-$ROOT_DIR/registry/conf}"
SUITE="${SUITE:-noble}"

cd "$ROOT_DIR"

rm -rf "$BUILD_DIR/repo" "$BUILD_DIR/db" "$BUILD_DIR/logs"
mkdir -p "$INCOMING_DIR" "$REPO_DIR"

python3 "$ROOT_DIR/scripts/download-packages.py" \
  --manifest "$MANIFEST" \
  --output "$INCOMING_DIR" \
  --suite "$SUITE"

if [[ -n "${APT_SIGNING_KEY:-}" ]]; then
  bash "$ROOT_DIR/scripts/setup-gpg.sh"
  export APT_SIGNING_KEY_ID
fi

shopt -s nullglob
debs=("$INCOMING_DIR"/*.deb)
if ((${#debs[@]} == 0)); then
  echo "No .deb files found in $INCOMING_DIR" >&2
  exit 1
fi

export REPREPRO_BASE_DIR="$REPO_DIR"
mkdir -p "$REPO_DIR/db" "$REPO_DIR/logs"

for deb in "${debs[@]}"; do
  echo "Including $deb into $SUITE"
  reprepro -Vb "$REPO_DIR" -C "$CONF_DIR" includedeb "$SUITE" "$deb"
done

reprepro -Vb "$REPO_DIR" -C "$CONF_DIR" export "$SUITE"

if [[ ! -d "$REPO_DIR/dists/$SUITE" ]]; then
  echo "Expected repository metadata at $REPO_DIR/dists/$SUITE" >&2
  exit 1
fi

if [[ -n "${APT_SIGNING_KEY:-}" ]]; then
  if [[ ! -f "$REPO_DIR/dists/$SUITE/InRelease" && ! -f "$REPO_DIR/dists/$SUITE/Release.gpg" ]]; then
    echo "Repository signing failed: neither InRelease nor Release.gpg was created" >&2
    exit 1
  fi
  echo "Repository signed successfully"
fi

echo "Assembled repository at $REPO_DIR"