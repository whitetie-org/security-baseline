# security-baseline

Central repository for whitetie-org's shared security controls. Other repos consume the configuration here to enforce a consistent security posture across the organization.

The current baseline ships **secret scanning** in two layers:

1. **Local pre-commit hook** — blocks secrets before they ever leave a developer's laptop.
2. **Reusable CI workflow** — re-runs the same scanners on every pull request and push, so coverage doesn't rely on developers having the hook installed.

Both layers use the same scanners ([gitleaks](https://github.com/gitleaks/gitleaks) + [trufflehog](https://github.com/trufflesecurity/trufflehog)) and the same shared allowlist, so findings are consistent locally and in CI.

## Repository layout

| Path | Purpose |
| --- | --- |
| [.pre-commit-config.yaml](.pre-commit-config.yaml) | Pinned pre-commit hook definitions (gitleaks + trufflehog) for local installs. |
| [configs/gitleaks.toml](configs/gitleaks.toml) | Org-wide gitleaks config and allowlist. Extends the default ruleset. |
| [.github/workflows/secret-scan.yml](.github/workflows/secret-scan.yml) | Reusable GitHub Actions workflow (`workflow_call`) that performs the scan. |
| [caller-template/secret-scan.yml](caller-template/secret-scan.yml) | Drop-in template that downstream repos copy into their own `.github/workflows/`. |
| [scripts/rollout.sh](scripts/rollout.sh) | Bulk-deploys the caller template to a list of repositories via the `gh` CLI. |

## Layer 1 — Local pre-commit hook

Runs on `git commit` and rejects the commit if either scanner finds a match.

### One-time machine setup

Install `pre-commit` on the developer's machine.

**macOS** (Homebrew):

```bash
brew install pre-commit
```

**Linux:**

```bash
# Debian / Ubuntu
sudo apt-get update && sudo apt-get install -y pre-commit

# Fedora / RHEL
sudo dnf install -y pre-commit

# Distro-independent (recommended if the packaged version is stale)
pipx install pre-commit
```

Verify the install:

```bash
pre-commit --version
```

### Per-repository setup

The baseline repo is **private**, so the shared hook config has to be pulled with authentication — a plain `curl` against `raw.githubusercontent.com` will return `404`.

The recommended path is the `gh` CLI, which fetches the file directly through GitHub's API without cloning anything.

Install the CLI (one-time, per machine):

```bash
# macOS
brew install gh

# Linux (Debian / Ubuntu)
sudo apt-get update && sudo apt-get install -y gh

# Linux (Fedora / RHEL)
sudo dnf install -y gh
```

Authenticate (one-time, per machine):

```bash
gh auth login
```

When prompted, choose:

- **What account do you want to log into?** → `GitHub.com`
- **What is your preferred protocol for Git operations?** → `SSH` (matches the rest of your whitetie-org workflow)
- **Upload your SSH public key?** → whichever applies
- **How would you like to authenticate?** → `Login with a web browser`

Paste the one-time code into the browser window, sign in with your whitetie-org-linked GitHub account, **and authorize the `whitetie-org` organization for SSO when GitHub prompts you** — without this step the API will 404 on private org repos even though SSH `git clone` works.

Confirm the token is good:

```bash
gh auth status
```

You should see `github.com` listed for your work account.

Then, from the root of the repository you want to protect, fetch the hook config and install the hook:

```bash
gh api -H "Accept: application/vnd.github.v3.raw" repos/whitetie-org/security-baseline/contents/.pre-commit-config.yaml > .pre-commit-config.yaml

pre-commit install
```

Commit `.pre-commit-config.yaml` so every contributor picks up the same pinned versions.

If `gh api` returns `404`, your `gh` token needs SAML SSO authorization for the `whitetie-org` org after the fact. Either re-authenticate with `gh auth refresh -h github.com -s read:org` and accept the SSO prompt, or visit `https://github.com/settings/tokens`, find the `gh` token, click **Configure SSO**, and authorize **whitetie-org**. Falling back to the SSH clone below is always a valid option.

**Alternative — SSH clone.** If you'd rather not install `gh`, you can shallow-clone the baseline repo and copy the file out — this uses the same SSH key you already have configured for cloning any other whitetie-org repository:

```bash
git clone --depth=1 git@github.com:whitetie-org/security-baseline.git /tmp/security-baseline
cp /tmp/security-baseline/.pre-commit-config.yaml .
rm -rf /tmp/security-baseline

pre-commit install
```

To sweep existing history before relying on the hook:

```bash
pre-commit run --all-files
```

## Layer 2 — Reusable CI workflow

[`secret-scan.yml`](.github/workflows/secret-scan.yml) is published as a [reusable workflow](https://docs.github.com/en/actions/using-workflows/reusing-workflows). It:

- Checks out the repo with full history.
- Pulls the shared [configs/gitleaks.toml](configs/gitleaks.toml) from this repo at runtime.
- Installs pinned versions of gitleaks and trufflehog.
- Diffs the PR head against its base (or the push range) and runs both scanners.
- Posts a remediation summary to `GITHUB_STEP_SUMMARY` on failure.

### Inputs

| Input | Default | Description |
| --- | --- | --- |
| `gitleaks-version` | `8.21.2` | gitleaks release to download. |
| `trufflehog-version` | `3.83.7` | trufflehog release to download. |
| `fail-on-unverified` | `false` | If `true`, trufflehog also fails on unverified findings (noisier, stricter). |

### Adopting it in a repository

From the root of the target repo, fetch [caller-template/secret-scan.yml](caller-template/secret-scan.yml) straight into its expected destination using the `gh` CLI (install/auth steps are covered in [Layer 1 → Per-repository setup](#per-repository-setup)):

```bash
mkdir -p .github/workflows
gh api -H "Accept: application/vnd.github.v3.raw" \
  repos/whitetie-org/security-baseline/contents/caller-template/secret-scan.yml \
  > .github/workflows/secret-scan.yml
```

Commit the new file and open a PR — once merged, the workflow runs on every PR and push to the protected branches.

For reference, the template's contents look like this:

```yaml
name: Secret Scan

on:
  pull_request:

jobs:
  scan:
    uses: whitetie-org/security-baseline/.github/workflows/secret-scan.yml@v1
```

Pin to a tagged version (`@v1`) rather than `@main` so the security team can roll out changes deliberately.

**Alternative — SSH clone.** If `gh` is unavailable:

```bash
git clone --depth=1 git@github.com:whitetie-org/security-baseline.git /tmp/security-baseline
mkdir -p .github/workflows
cp /tmp/security-baseline/caller-template/secret-scan.yml .github/workflows/secret-scan.yml
rm -rf /tmp/security-baseline
```

### Bulk rollout across many repositories

For onboarding a fleet of repositories at once, use [scripts/rollout.sh](scripts/rollout.sh). It clones each target repo, drops in the caller template, and opens a PR — skipping any repo where the workflow is already up to date.

Prerequisites:

- `gh` CLI authenticated as an identity with write access to the target repos.
  - **macOS:** `brew install gh`
  - **Linux (Debian/Ubuntu):** `sudo apt-get install gh` — see the [official install guide](https://github.com/cli/cli/blob/trunk/docs/install_linux.md) for other distros.
  - Authenticate with `gh auth login` once installed.
- `bash`, `git`, `diff`, and `base64` available on the `PATH` (preinstalled on macOS and any standard Linux distro).
- A file listing target repositories, one `owner/repo` per line:

```text
# repos.txt
whitetie-org/frontend
whitetie-org/api
whitetie-org/mobile
```

Run it from this repo:

```bash
./scripts/rollout.sh repos.txt
```

Each PR is branded as coming from "Security Bot" and labelled `security,automated`. After all PRs are open, review and merge them in the usual way.

## What developers see when a scan fails

Both layers redact the matched secret in their output. The CI workflow additionally posts a step summary with instructions:

1. **Rotate the exposed credential immediately** — treat it as compromised.
2. Remove it from branch history (`git rebase -i` for recent commits, `git filter-repo` for older).
3. Force-push the cleaned branch.
4. Re-run the check.

## Managing false positives

- **Truly org-wide, safe everywhere** → add to [configs/gitleaks.toml](configs/gitleaks.toml) in this repo via PR.
- **Specific to one repository** → add a local `.gitleaks.toml` in that repo; the CI workflow will pick it up alongside the shared config.
- **Never** allowlist a value that is a real secret. Rotate it first, then allowlist only the example/test substitute.

## Maintaining the baseline

- Bump scanner versions in [.pre-commit-config.yaml](.pre-commit-config.yaml) and the workflow input defaults together, so local and CI stay in sync.
- Tag a new release (`v1`, `v2`, …) when the reusable workflow changes in a way callers must opt into.
- New controls (linters, IaC scanners, dependency checks) should land here first, then roll out to downstream repos via the same two-layer pattern.
