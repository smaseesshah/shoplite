#!/usr/bin/env bash
set -euo pipefail

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"
BRANCH=k8s-deployment

[[ "$(git branch --show-current)" == "$BRANCH" ]] ||
  die "Check out $BRANCH before running this script."

git fetch origin "$BRANCH"
git merge-base --is-ancestor "origin/$BRANCH" HEAD ||
  die "The EC2 branch is behind or diverged; run git pull --ff-only first."
[[ -z "$(git status --porcelain --untracked-files=all)" ]] ||
  die "The EC2 working copy is not clean; commit changes through a reviewed PR before deployment."

REPORT="$(mktemp)"
trap 'rm -f "$REPORT"' EXIT

set +e
bash "$SCRIPT_DIR/deploy-k8s-remote.sh" 2>&1 | tee "$REPORT"
DEPLOY_STATUS="${PIPESTATUS[0]}"
set -e

mkdir -p docs/evidence
{
  printf '# ShopLite Kubernetes verification\n\n'
  if [[ "$DEPLOY_STATUS" == 0 ]]; then
    printf '**Status: deployment and verification completed.**\n\n'
  else
    printf '**Status: deployment or verification failed (exit %s).**\n\n' "$DEPLOY_STATUS"
  fi
  cat "$REPORT"
  printf '\n'
} > docs/evidence/k8s-tests.md

[[ "$DEPLOY_STATUS" == 0 ]] ||
  die "Deployment failed. Review docs/evidence/k8s-tests.md for captured output."

printf '\nDeployment is complete. Evidence is ready in docs/evidence/k8s-tests.md for a reviewed PR.\n'
printf 'Keep this terminal open for interactive cluster commands.\n'
