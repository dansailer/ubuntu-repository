#!/usr/bin/env python3
"""Download .deb artifacts listed in registry/manifest.yaml."""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    print("PyYAML is required: apt install python3-yaml", file=sys.stderr)
    sys.exit(1)


def deb_filename(name: str, version: str, arch: str = "amd64") -> str:
    return f"{name}_{version}_{arch}.deb"


def download_gh_release(name: str, version: str, dest: Path) -> Path:
    tag = f"{name}-{version}"
    filename = deb_filename(name, version)
    dest.mkdir(parents=True, exist_ok=True)

    if shutil.which("gh"):
        subprocess.run(
            [
                "gh",
                "release",
                "download",
                tag,
                "--pattern",
                filename,
                "--dir",
                str(dest),
            ],
            check=True,
        )
        return dest / filename

    repo = os.environ.get("GITHUB_REPOSITORY")
    if not repo:
        raise RuntimeError(
            "GITHUB_REPOSITORY is not set and gh CLI is unavailable; "
            "cannot download gh-release artifacts"
        )

    token = os.environ.get("GITHUB_TOKEN", "")
    api_url = os.environ.get("GITHUB_API_URL", "https://api.github.com")
    headers = ["-H", f"Authorization: Bearer {token}", "-H", "Accept: application/vnd.github+json"]
    release_url = f"{api_url}/repos/{repo}/releases/tags/{tag}"

    result = subprocess.run(
        ["curl", "-fsSL", *headers, release_url],
        check=True,
        capture_output=True,
        text=True,
    )
    import json

    release = json.loads(result.stdout)
    asset = next((a for a in release.get("assets", []) if a["name"] == filename), None)
    if asset is None:
        raise RuntimeError(f"Release asset not found: {tag} / {filename}")

    output = dest / filename
    subprocess.run(
        [
            "curl",
            "-fsSL",
            *headers,
            "-L",
            asset["url"],
            "-o",
            str(output),
        ],
        check=True,
    )
    return output


def resolve_repo_path(repo_root: Path, rel: str) -> Path:
    candidate = (repo_root / rel).resolve()
    root = repo_root.resolve()
    try:
        candidate.relative_to(root)
    except ValueError as exc:
        raise RuntimeError(f"file artifact path escapes repository root: {rel}") from exc
    return candidate


def copy_file_artifact(path: Path, name: str, version: str, dest: Path) -> Path:
    if not path.is_file():
        raise FileNotFoundError(f"file artifact not found: {path}")
    dest.mkdir(parents=True, exist_ok=True)
    target = dest / deb_filename(name, version)
    shutil.copy2(path, target)
    return target


def load_manifest(manifest_path: Path) -> dict:
    with manifest_path.open(encoding="utf-8") as handle:
        return yaml.safe_load(handle)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--manifest",
        type=Path,
        default=Path("registry/manifest.yaml"),
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("build/incoming"),
    )
    parser.add_argument(
        "--suite",
        default="noble",
        help="Suite name from manifest.yaml (default: noble)",
    )
    args = parser.parse_args()

    manifest = load_manifest(args.manifest)
    suite = manifest.get("suites", {}).get(args.suite)
    if suite is None:
        raise SystemExit(f"Suite not found in manifest: {args.suite}")

    repo_root = args.manifest.resolve().parent.parent
    downloaded: list[Path] = []

    for entry in suite.get("packages", []):
        name = entry["name"]
        version = str(entry["version"])
        source = entry.get("artifact", "gh-release")

        if source == "gh-release":
            deb = download_gh_release(name, version, args.output)
        elif source == "file":
            rel = entry.get("path")
            if not rel:
                raise RuntimeError(f"file artifact for {name} is missing 'path'")
            deb = copy_file_artifact(
                resolve_repo_path(repo_root, rel), name, version, args.output
            )
        else:
            raise RuntimeError(f"Unsupported artifact source for {name}: {source}")

        if not re.fullmatch(r"[a-z0-9][a-z0-9+.\-]*_\d[\w.\-+~:]*_amd64\.deb", deb.name):
            print(f"warning: unexpected .deb filename: {deb.name}", file=sys.stderr)
        downloaded.append(deb)
        print(f"ready {deb}")

    print(f"downloaded {len(downloaded)} package(s) to {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())