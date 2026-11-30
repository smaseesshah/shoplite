#!/usr/bin/env bash
set -euo pipefail

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

BRANCH=k8s-deployment
SSH_TARGET="${SSH_TARGET:-ubuntu@32.237.100.56}"
REMOTE_REPO="${REMOTE_REPO:-/home/ubuntu/shoplite}"
SSH_KEY_PATH="${SSH_KEY_PATH:-$(cd "$REPO_ROOT/.." && pwd)/devops-course-key.pem}"

for command in git aws jq ssh sed grep tr; do
  require_command "$command"
done

[[ "$(git branch --show-current)" == "$BRANCH" ]] ||
  die "Check out $BRANCH before running this script."
[[ -f "$SSH_KEY_PATH" ]] || die "SSH key not found: $SSH_KEY_PATH"
[[ -z "$(git diff --cached --name-only)" ]] ||
  die "Unrelated staged changes exist; commit or unstage them first."

git fetch origin "$BRANCH"
git merge-base --is-ancestor "origin/$BRANCH" HEAD ||
  die "Local branch is behind or diverged from origin/$BRANCH; reconcile it first."

AWS_REGION="${AWS_REGION:-$(aws configure get region 2>/dev/null | tr -d '\r\n' || true)}"
[[ -n "$AWS_REGION" ]] || die "Set AWS_REGION or configure an AWS CLI default region."
AWS_ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text | tr -d '\r\n')"
[[ "$AWS_ACCOUNT_ID" =~ ^[0-9]{12}$ ]] || die "AWS STS returned an invalid account ID."
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"

latest_sha_tag() {
  local repository="$1"
  aws ecr describe-images \
    --region "$AWS_REGION" \
    --repository-name "shoplite/$repository" \
    --output json |
    jq -r '
      [
        .imageDetails[]?
        | select(.imagePushedAt != null) as $image
        | ($image.imageTags // [])[]
        | select(test("^[0-9a-fA-F]{40}$"))
        | {tag: ., pushedAt: $image.imagePushedAt}
      ]
      | sort_by(.pushedAt)
      | last
      | .tag // empty
    '
}

replace_image() {
  local repository="$1"
  local file="$2"
  local tag="$3"
  local image="${ECR_REGISTRY}/shoplite/${repository}:${tag}"
  local count

  count="$(grep -cE "^[[:space:]]*image:.*shoplite/${repository}:" "$file" || true)"
  [[ "$count" == 1 ]] || die "Expected one shoplite/$repository image in $file; found $count."
  sed -i -E \
    "s|^([[:space:]]*image:[[:space:]]*).*shoplite/${repository}:[^[:space:]]+|\\1${image}|" \
    "$file"
  grep -Fq -- "$image" "$file" || die "Failed to write the ECR image into $file."
  printf 'Selected shoplite/%s:%s\n' "$repository" "$tag"
}

for repository in catalog inventory orders frontend; do
  tag="$(latest_sha_tag "$repository" | tr -d '\r\n')"
  [[ "$tag" =~ ^[0-9a-fA-F]{40}$ ]] ||
    die "No full commit-SHA tag found in ECR repository shoplite/$repository."
  case "$repository" in
    catalog) file=k8s/20-catalog.yaml ;;
    inventory) file=k8s/21-inventory.yaml ;;
    orders) file=k8s/22-orders.yaml ;;
    frontend) file=k8s/30-frontend.yaml ;;
  esac
  replace_image "$repository" "$file" "$tag"
done

if grep -R -nE 'YOUR_AWS_ACCOUNT_ID|YOUR_REGION|YOUR_COMMIT_SHA|image:.*:latest' k8s; then
  die "Unresolved image placeholders or :latest tags remain under k8s/."
fi

git diff --check
git add \
  .gitattributes \
  .gitignore \
  README.md \
  docs/evidence/k8s-tests.md \
  k8s/10-postgres.yaml \
  k8s/20-catalog.yaml \
  k8s/21-inventory.yaml \
  k8s/22-orders.yaml \
  k8s/30-frontend.yaml \
  k8s/50-network-policies.yaml \
  scripts/deploy-k8s.sh \
  scripts/deploy-k8s-remote.sh
git diff --cached --check

if ! git diff --cached --quiet; then
  git commit \
    -m "Prepare ShopLite Kubernetes deployment" \
    -m "Co-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>"
fi
git push origin "$BRANCH"

REMOTE_LOG="$(mktemp)"
trap 'rm -f "$REMOTE_LOG"' EXIT
printf -v REMOTE_COMMAND \
  'cd %q && git fetch origin k8s-deployment && if git show-ref --verify --quiet refs/heads/k8s-deployment; then git checkout k8s-deployment; else git checkout -b k8s-deployment --track origin/k8s-deployment; fi && test -z "$(git status --porcelain --untracked-files=all)" && git pull --ff-only origin k8s-deployment && test "$(git rev-parse HEAD)" = "$(git rev-parse origin/k8s-deployment)" && bash scripts/deploy-k8s-remote.sh %q %q' \
  "$REMOTE_REPO" "$AWS_REGION" "$AWS_ACCOUNT_ID"

printf '\nCode is pushed. Connecting to %s for deployment and verification...\n' "$SSH_TARGET"
set +e
ssh -tt \
  -i "$SSH_KEY_PATH" \
  -o BatchMode=yes \
  -o StrictHostKeyChecking=accept-new \
  -o ConnectTimeout=10 \
  "$SSH_TARGET" "$REMOTE_COMMAND" 2>&1 | tee "$REMOTE_LOG"
REMOTE_STATUS="${PIPESTATUS[0]}"
set -e

{
  printf '# ShopLite Kubernetes verification\n\n'
  if [[ "$REMOTE_STATUS" == 0 ]]; then
    printf '**Status: deployment and verification completed.**\n\n'
  else
    printf '**Status: deployment or verification failed (exit %s).**\n\n' "$REMOTE_STATUS"
  fi
  printf 'Captured output from the EC2 deployment run follows.\n\n'
  cat "$REMOTE_LOG"
  printf '\n'
} > docs/evidence/k8s-tests.md

git add docs/evidence/k8s-tests.md
if ! git diff --cached --quiet; then
  git commit \
    -m "Record ShopLite Kubernetes verification" \
    -m "Co-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>"
  git push origin "$BRANCH"
fi

if [[ "$REMOTE_STATUS" == 0 ]]; then
  printf -v SYNC_COMMAND 'cd %q && git pull --ff-only origin k8s-deployment' "$REMOTE_REPO"
  printf '\nSynchronizing the evidence commit to the EC2 working copy...\n'
  ssh \
    -i "$SSH_KEY_PATH" \
    -o BatchMode=yes \
    -o StrictHostKeyChecking=accept-new \
    -o ConnectTimeout=10 \
    "$SSH_TARGET" "$SYNC_COMMAND"
fi

[[ "$REMOTE_STATUS" == 0 ]] ||
  die "Remote deployment failed. Captured output is in docs/evidence/k8s-tests.md."

printf '\nDeployment and verification completed. Review docs/evidence/k8s-tests.md.\n'
