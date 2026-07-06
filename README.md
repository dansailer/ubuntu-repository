# ubuntu-repository

Enterprise-friendly Ubuntu 24.04 (noble) APT repository managed entirely from GitHub Actions.

This repository replaces manual "sync down, build, reprepro, rsync up" workflows with:

- **Git as source of truth** — package definitions live under `packages/`, published versions in `registry/manifest.yaml`
- **CI-only publishing** — only the `Publish APT repository` workflow deploys to Apache
- **Stateless repository assembly** — every publish rebuilds the repo from manifest + release artifacts
- **Atomic deploys** — rsync to a staging directory, then swap `current` to avoid hash-sum mismatches
- **Verification gates** — metadata checksum and `apt-get update` checks run before and after publish

## Repository layout

```
ubuntu-repository/
├── .github/
│   ├── actions/build-deb/     # composite action for nfpm / debuild
│   └── workflows/
│       ├── build.yml          # build .deb files on package changes
│       └── publish.yml        # assemble, verify, deploy APT repo
├── packages/<name>/           # one directory per package
├── registry/
│   ├── conf/                  # reprepro configuration
│   └── manifest.yaml          # authoritative published versions
├── scripts/
│   ├── assemble-repo.sh
│   ├── verify-repo.sh
│   ├── publish.sh
│   └── post-publish-verify.sh
└── clients/ansible/           # client onboarding role
```

## How it works

```mermaid
sequenceDiagram
  participant Dev as Developer
  participant Build as build.yml
  participant Release as GitHub Release
  participant Manifest as manifest.yaml
  participant Publish as publish.yml
  participant Apache as Apache on K8s

  Dev->>Build: push packages/myapp/*
  Build->>Release: upload myapp_1.2.3_amd64.deb
  Build->>Manifest: commit version bump
  Manifest->>Publish: trigger publish workflow
  Publish->>Release: download all .deb files
  Publish->>Publish: reprepro assemble + verify
  Publish->>Apache: atomic rsync to current/
```

### Package build flow

1. Edit code under `packages/<name>/`
2. Bump `packages/<name>/VERSION`
3. Open a PR — `build.yml` uploads the `.deb` as a workflow artifact
4. Merge to `main` — workflow creates/updates a GitHub Release (`<name>-<version>`) and commits `registry/manifest.yaml`
5. Manifest change triggers `publish.yml`

### Publish flow

1. Download every `.deb` listed in `registry/manifest.yaml`
2. Import the signing key and run `reprepro` from a clean database
3. Verify signatures and `Release` checksum consistency
4. Rsync to `<apt-root>/.staging-<id>` on the repo host
5. Atomically move staging to `<apt-root>/current`
6. Publish `keys/apt-repo.gpg` for clients
7. Verify the live repository URL

## Prerequisites

### Self-hosted runner

Label your noble runner:

```text
[self-hosted, ubuntu, noble]
```

The runner must:

- build `.deb` packages (`nfpm`, `dpkg-buildpackage`)
- reach GitHub Enterprise APIs/releases
- SSH/rsync to the Apache repo host

### Apache / Kubernetes layout

Configure Apache `DocumentRoot` to the `current` symlink target:

```text
/var/www/apt/current/   # dists/, pool/, keys/
/var/www/apt/previous/  # previous publish (rollback)
```

Example Apache snippet:

```apache
DocumentRoot /var/www/apt/current
<Directory /var/www/apt/current>
    Options FollowSymLinks
    AllowOverride None
    Require all granted
</Directory>
```

Do not enable directory listings (`Indexes`) on a package repository.

### GitHub configuration

#### Repository secrets

| Secret | Description |
|---|---|
| `APT_SIGNING_KEY` | Armored GPG private key used to sign the repository |
| `APT_SIGNING_PASSPHRASE` | Private key passphrase |
| `APT_SIGNING_KEY_ID` | Key fingerprint or ID referenced by `registry/conf/distributions` |
| `APT_PUBLISH_TARGET` | SSH publish target, e.g. `apt-repo@repo-host.internal:/var/www/apt` |
| `GIT_SIGNING_KEY` | Armored GPG private key used to sign git commits from CI |
| `GIT_SIGNING_PASSPHRASE` | Passphrase for the git signing key |
| `GIT_SIGNING_KEY_ID` | Key fingerprint or ID for git commit signing |
| `GIT_PUSH_TOKEN` | Optional PAT with `contents: write`; use a machine-user token if GHE requires verified signatures |

#### Repository variables

| Variable | Description |
|---|---|
| `APT_PUBLISH_URL` | Public repo URL, e.g. `https://apt.internal.example.com/` |
| `RUN_APT_UPDATE_TEST` | Optional. Set to `false` to skip Docker-based `apt-get update` during verify |
| `GIT_COMMITTER_NAME` | Optional git author name for manifest commits (default: `github-actions[bot]`) |
| `GIT_COMMITTER_EMAIL` | Optional git author email; should match the GPG key uid and a GHE user |

#### Environment

Create a `production-apt` environment with required reviewers before publish jobs can deploy.

Allow GitHub Actions to push manifest updates to `main` if branch protection is enabled.

#### Signed commits on GitHub Enterprise Server

If `main` requires signed commits, the unsigned `git commit` in CI **will be rejected** on push.

This repository solves that by signing manifest commits with GPG:

1. Create a machine user in GHE (for example `apt-bot`)
2. Generate a GPG key for that user and upload the **public** key to their GHE account
3. Store the private key as `GIT_SIGNING_KEY`, `GIT_SIGNING_PASSPHRASE`, `GIT_SIGNING_KEY_ID`
4. Set repository variables:
   - `GIT_COMMITTER_NAME=apt-bot`
   - `GIT_COMMITTER_EMAIL=apt-bot@yourcompany.com` (must match the GPG key uid)
5. Create a fine-grained or classic PAT for `apt-bot` with `contents: write` and store it as `GIT_PUSH_TOKEN`

The `update-manifest` job then runs:

- `scripts/configure-git-signing.sh` — imports the key and enables `commit.gpgsign`
- `scripts/commit-and-push.sh` — creates `git commit -S` and pushes via `GIT_PUSH_TOKEN`

If GHE also requires **verified** signatures, using `GIT_PUSH_TOKEN` from the machine user (instead of the default `GITHUB_TOKEN`) is important so the commit author and signing key belong to the same trusted account.

Alternative if policy allows it:

- exempt the machine user or `github-actions[bot]` from the signed-commit rule
- or switch the job to open a signed PR for human review and merge

### First-time bootstrap checklist

1. Create and store signing secrets (`APT_SIGNING_KEY`, `APT_SIGNING_PASSPHRASE`, `APT_SIGNING_KEY_ID`)
2. Configure `APT_PUBLISH_TARGET`, `APT_PUBLISH_URL`, and the `production-apt` environment
3. Register a self-hosted noble runner with SSH/rsync access to the repo host
4. Upload existing `.deb` files as GitHub Releases (`<name>-<version>` tags) or use temporary `artifact: file` entries
5. Populate `registry/manifest.yaml`
6. Run `publish.yml` manually via `workflow_dispatch`
7. Configure clients with the Ansible role or deb822 source file

Until the first GitHub Release exists for every entry in `manifest.yaml`, publish will fail by design.

### Create a signing key

```bash
gpg --full-generate-key
gpg --armor --export-secret-keys YOUR_KEY_ID > signing-key.asc
gpg --armor --export YOUR_KEY_ID > signing-key.pub.asc
```

Store the private key and passphrase in GitHub secrets. Set `APT_SIGNING_KEY_ID` to the key ID used in `registry/conf/distributions`:

```text
SignWith: !ENV APT_SIGNING_KEY_ID
```

## Adding a package

### Option A — nfpm (recommended for simple apps)

```bash
mkdir -p packages/myapp/sources
```

Create:

- `packages/myapp/VERSION`
- `packages/myapp/nfpm.yaml`
- application files under `packages/myapp/sources/`

Bump `VERSION`, commit, and merge. CI handles the rest.

### Option B — native Debian packaging

Place a `debian/` directory under `packages/myapp/`. The composite action runs `dpkg-buildpackage -us -uc -b`.

## Local development

Install tooling:

```bash
sudo apt-get install -y nfpm reprepro python3-yaml lintian
```

Build the example package:

```bash
VERSION=1.0.0 nfpm pkg --config packages/example-cli/nfpm.yaml --target dist
```

Assemble a repository locally:

```bash
export APT_SIGNING_KEY_ID=YOUR_KEY_ID
export APT_SIGNING_KEY="$(gpg --armor --export-secret-keys "$APT_SIGNING_KEY_ID")"
export APT_SIGNING_PASSPHRASE='...'
export GITHUB_REPOSITORY=your-org/ubuntu-registry
export GITHUB_TOKEN=...
bash scripts/assemble-repo.sh
bash scripts/verify-repo.sh
```

For migration-only bootstrap, you can temporarily use a `file` artifact in `registry/manifest.yaml`:

```yaml
- name: myapp
  version: "1.0.0"
  artifact: file
  path: dist/myapp_1.0.0_amd64.deb
```

Switch back to `gh-release` after the first automated release exists.

## Client setup

Use the Ansible role in `clients/ansible/roles/apt_registry` or configure hosts manually.

### deb822 source (Ubuntu 24.04)

`/etc/apt/sources.list.d/yourorg.sources`:

```deb822
Types: deb
URIs: https://apt.internal.example.com/
Suites: noble
Components: main
Signed-By: /usr/share/keyrings/yourorg-archive-keyring.gpg
```

Install the key:

```bash
sudo curl -fsSL https://apt.internal.example.com/keys/apt-repo.gpg \
  -o /usr/share/keyrings/yourorg-archive-keyring.gpg
sudo chmod 0644 /usr/share/keyrings/yourorg-archive-keyring.gpg
sudo apt-get update
```

This uses explicit key installation and `apt` sources — no `curl | bash` installers.

## Migration from an existing reprepro repo

1. Inventory the live repo:

   ```bash
   reprepro -C /path/to/conf list noble main
   ```

2. Copy current `.deb` files into GitHub Releases using the tag format `<name>-<version>`
3. Populate `registry/manifest.yaml`
4. Run `publish.yml` via `workflow_dispatch`
5. Point Apache to `/var/www/apt/current`
6. Disable manual rsync access for developers

Keep the old repo read-only for one to two weeks as rollback.

## Troubleshooting

### Hash sum mismatch on clients

Usually caused by non-atomic publishes. This setup avoids that by swapping `current/` only after the full repository is built and verified.

If clients still see stale metadata:

```bash
sudo rm -rf /var/lib/apt/lists/*
sudo apt-get update
```

### Publish failed verification

Check workflow logs for:

- missing GitHub Release assets (`<name>-<version>` tag)
- wrong `APT_SIGNING_KEY_ID`
- SSH/rsync permissions to `APT_PUBLISH_TARGET`

### Package not updated on clients

Confirm:

1. `packages/<name>/VERSION` was bumped
2. `registry/manifest.yaml` contains the new version
3. `publish.yml` completed successfully
4. hosts run `apt-get update`

## Security notes

- Only CI should possess the repository signing private key
- Use the `production-apt` environment approval gate
- The manifest keeps one version per package by default to encourage security updates
- Old packages are not carried forward because publish rebuilds from the manifest only
- Publish jobs use an isolated temporary `GNUPGHOME` so signing keys are not left on shared runners
- `publish.sh` validates `APT_PUBLISH_TARGET`, uses `BatchMode` SSH, and rolls back to `previous/` if live verification fails
- Manifest updates happen in a single post-build job to avoid parallel push races
- Migration `artifact: file` paths must stay inside the repository; traversal paths are rejected

## Stability notes

- `publish.yml` uses a concurrency group so only one publish runs at a time
- Repository assembly is stateless: every publish rebuilds from `manifest.yaml` plus release assets
- Pre-publish and post-publish verification catch signature and checksum problems before clients see them
- If Docker is unavailable on the runner, set `RUN_APT_UPDATE_TEST=false` and rely on metadata verification