#!/usr/bin/env bash
# rollout.sh — deploy the caller workflow to a list of repositories.
# Requires: gh CLI authenticated with repo write access.
#
# Usage: ./rollout.sh repos.txt
#   where repos.txt contains one "owner/repo" per line.

set -euo pipefail

ORG="smallpdf"
BASELINE_REPO="$ORG/security-baseline"
TEMPLATE_PATH="caller-template/secret-scan.yml"
TARGET_PATH=".github/workflows/secret-scan.yml"
BRANCH="security/add-secret-scan-workflow"
REPOS_FILE="${1:-repos.txt}"

if [ ! -f "$REPOS_FILE" ]; then
  echo "Usage: $0 <repos-file>"
  exit 1
fi

# Fetch the template once
TEMPLATE_CONTENT=$(gh api \
  "repos/$BASELINE_REPO/contents/$TEMPLATE_PATH" \
  --jq '.content' | base64 -d)

while IFS= read -r REPO; do
  [ -z "$REPO" ] && continue
  echo "==> Processing $REPO"

  WORKDIR=$(mktemp -d)
  trap 'rm -rf "$WORKDIR"' EXIT

  gh repo clone "$REPO" "$WORKDIR" -- --depth 1 --quiet
  cd "$WORKDIR"

  # Skip if workflow already exists and matches
  if [ -f "$TARGET_PATH" ] && diff -q <(echo "$TEMPLATE_CONTENT") "$TARGET_PATH" > /dev/null; then
    echo "    Already up to date, skipping"
    cd - > /dev/null
    rm -rf "$WORKDIR"
    continue
  fi

  git checkout -b "$BRANCH"
  mkdir -p .github/workflows
  echo "$TEMPLATE_CONTENT" > "$TARGET_PATH"
  git add "$TARGET_PATH"
  git -c user.email=security-bot@your-org.com \
      -c user.name="Security Bot" \
      commit -m "Add organization secret-scanning workflow

This workflow is managed centrally by the security team.
Source: $BASELINE_REPO"

  git push -u origin "$BRANCH"
  gh pr create \
    --repo "$REPO" \
    --title "Add organization secret-scanning workflow" \
    --body "This adds the centrally-managed secret-scanning workflow from \`$BASELINE_REPO\`.

The workflow runs gitleaks and trufflehog on every PR and push to protected branches. Once merged, the \`Secret Scan\` check will become a required status check via the organization ruleset.

Questions? Contact the security team." \
    --label "security,automated"

  cd - > /dev/null
  rm -rf "$WORKDIR"
done < "$REPOS_FILE"

echo "==> Done. Review and merge the opened PRs."