#!/usr/bin/env bash
set -euo pipefail

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

record() {
  local title="$1"
  local display="$2"
  shift 2
  local status=0

  printf '\n## %s\n\n```sh\n%s\n```\n\n```text\n' "$title" "$display"
  if "$@" 2>&1; then
    status=0
  else
    status=$?
  fi
  printf '\n[exit=%s]\n```\n' "$status"
  [[ "$status" == 0 ]]
}

expect_blocked() {
  local title="$1"
  local display="$2"
  shift 2
  local output status

  printf '\n## %s (expected to be blocked)\n\n```sh\n%s\n```\n\n```text\n' "$title" "$display"
  if output="$("$@" 2>&1)"; then
    status=0
  else
    status=$?
  fi
  printf '%s\n[exit=%s]\n```\n' "$output" "$status"
  [[ "$status" -ne 0 ]] || die "$title unexpectedly succeeded."
  printf '%s' "$output" | grep -q 'wget_exit=1' ||
    die "$title failed for a reason other than the expected wget connection failure."
}

FRONTEND_MANIFEST_BACKUP=""
FRONTEND_ROLLOUT_CHANGED=0

restore_frontend_manifest() {
  local restore_status=0

  if [[ -n "$FRONTEND_MANIFEST_BACKUP" && -f "$FRONTEND_MANIFEST_BACKUP" ]]; then
    if cp "$FRONTEND_MANIFEST_BACKUP" "$REPO_ROOT/k8s/30-frontend.yaml"; then
      rm -f "$FRONTEND_MANIFEST_BACKUP"
      FRONTEND_MANIFEST_BACKUP=""
    else
      printf 'ERROR: Could not restore k8s/30-frontend.yaml from its backup.\n' >&2
      restore_status=1
    fi
  fi

  if [[ "$FRONTEND_ROLLOUT_CHANGED" == 1 ]]; then
    printf 'Attempting to roll back the frontend deployment after an interrupted test.\n' >&2
    if kubectl rollout undo deployment/frontend -n "$NAMESPACE"; then
      FRONTEND_ROLLOUT_CHANGED=0
      if ! kubectl rollout status deployment/frontend -n "$NAMESPACE" --timeout=300s; then
        printf 'ERROR: Frontend rollback did not become ready.\n' >&2
        restore_status=1
      fi
    else
      printf 'ERROR: Could not roll back the frontend deployment.\n' >&2
      restore_status=1
    fi
  fi

  return "$restore_status"
}

on_exit() {
  local status=$?
  if [[ -n "$FRONTEND_MANIFEST_BACKUP" || "$FRONTEND_ROLLOUT_CHANGED" == 1 ]]; then
    restore_frontend_manifest || status=1
  fi
  if [[ "$status" -ne 0 ]]; then
    printf '\nREMOTE DEPLOYMENT FAILED (exit=%s)\n' "$status"
  fi
  return "$status"
}
trap on_exit EXIT

AWS_REGION="${1:-${AWS_REGION:-}}"
EXPECTED_ACCOUNT_ID="${2:-${AWS_ACCOUNT_ID:-}}"
NAMESPACE=shoplite
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"
[[ "$(git branch --show-current)" == k8s-deployment ]] ||
  die "The EC2 working copy is not on k8s-deployment."
[[ -z "$(git status --porcelain --untracked-files=no)" ]] ||
  die "The EC2 working copy has tracked changes; refusing to deploy a dirty checkout."

for command in aws minikube kubectl curl python3 base64 tr grep awk git sed tail mktemp cp rm; do
  command -v "$command" >/dev/null 2>&1 || die "Required EC2 command not found: $command"
done

AWS_REGION="${AWS_REGION:-$(aws configure get region 2>/dev/null | tr -d '\r\n' || true)}"
[[ -n "$AWS_REGION" ]] || die "Set AWS_REGION or configure a default AWS CLI region."
EXPECTED_ACCOUNT_ID="${EXPECTED_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text | tr -d '\r\n')}"
[[ "$EXPECTED_ACCOUNT_ID" =~ ^[0-9]{12}$ ]] || die "AWS STS returned an invalid account ID."

printf '# Deployment and verification output\n\n'
printf 'Branch: %s\nRegion: %s\n' "$(git branch --show-current)" "$AWS_REGION"

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text | tr -d '\r\n')"
[[ "$ACCOUNT_ID" == "$EXPECTED_ACCOUNT_ID" ]] ||
  die "EC2 AWS account does not match the account used to resolve the ECR images."

for repository in catalog inventory orders frontend; do
  case "$repository" in
    catalog) manifest=k8s/20-catalog.yaml ;;
    inventory) manifest=k8s/21-inventory.yaml ;;
    orders) manifest=k8s/22-orders.yaml ;;
    frontend) manifest=k8s/30-frontend.yaml ;;
  esac
  image_line="$(grep -E "^[[:space:]]*image:.*shoplite/${repository}:" "$manifest" || true)"
  [[ -n "$image_line" ]] || die "No ECR image reference found for shoplite/$repository in $manifest."
  image="${image_line#*image: }"
  image_prefix="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/shoplite/${repository}:"
  [[ "$image" == "$image_prefix"* ]] ||
    die "$manifest must use the current account's ECR image URI for shoplite/$repository."
  image_tag="${image#"$image_prefix"}"
  [[ "$image_tag" =~ ^[0-9a-fA-F]{40}$ ]] ||
    die "$manifest must use a full commit-SHA tag for shoplite/$repository."
  if ! aws ecr describe-images \
    --region "$AWS_REGION" \
    --repository-name "shoplite/$repository" \
    --image-ids "imageTag=$image_tag" >/dev/null; then
    die "ECR tag $image_tag was not found or is not readable in shoplite/$repository."
  fi
done

status="$(minikube status -p shoplite 2>/dev/null || true)"
if ! printf '%s\n' "$status" | grep -q '^host: Running$' ||
   ! printf '%s\n' "$status" | grep -q '^apiserver: Running$'; then
  record "Start Minikube with Calico" \
    "minikube start -p shoplite --cni=calico --nodes 3 --kubernetes-version=v1.37.0" \
    minikube start -p shoplite --cni=calico --nodes 3 --kubernetes-version=v1.37.0
fi

record "Select Minikube context" \
  "kubectl config use-context shoplite" kubectl config use-context shoplite
record "Wait for all nodes" \
  "kubectl wait --for=condition=Ready node --all --timeout=300s" \
  kubectl wait --for=condition=Ready node --all --timeout=300s

node_count="$(kubectl get nodes --no-headers | awk 'END { print NR + 0 }')"
[[ "$node_count" == 3 ]] || die "Expected 3 Minikube nodes; found $node_count."
server_version="$(kubectl version -o jsonpath='{.serverVersion.gitVersion}')"
[[ "$server_version" == v1.37.0* ]] ||
  die "Expected Kubernetes v1.37.0; found $server_version."
calico_ready="$(kubectl get pods -A --no-headers |
  awk '$2 ~ /^calico-node-/ && $3 == "1/1" && $4 == "Running" { n++ } END { print n + 0 }')"
[[ "$calico_ready" == 3 ]] ||
  die "Expected 3 ready calico-node Pods; found $calico_ready."

record "Cluster nodes" "kubectl get nodes -o wide" kubectl get nodes -o wide
record "Kube-system Pods" "kubectl get pods -n kube-system -o wide" \
  kubectl get pods -n kube-system -o wide

record "Apply namespace" "kubectl apply -f k8s/00-namespace.yaml" \
  kubectl apply -f k8s/00-namespace.yaml
record "Apply application ConfigMap" "kubectl apply -f k8s/01-config.yaml" \
  kubectl apply -f k8s/01-config.yaml

if kubectl get secret shoplite-db -n "$NAMESPACE" >/dev/null 2>&1; then
  postgres_user="$(kubectl get secret shoplite-db -n "$NAMESPACE" -o jsonpath='{.data.POSTGRES_USER}')"
  postgres_password="$(kubectl get secret shoplite-db -n "$NAMESPACE" -o jsonpath='{.data.POSTGRES_PASSWORD}')"
  postgres_db="$(kubectl get secret shoplite-db -n "$NAMESPACE" -o jsonpath='{.data.POSTGRES_DB}')"
  [[ -n "$postgres_user" && -n "$postgres_password" && -n "$postgres_db" ]] ||
    die "Existing shoplite-db Secret lacks a required POSTGRES_* key; repair it without changing the persistent database credentials."

  db_user="$(kubectl get secret shoplite-db -n "$NAMESPACE" -o jsonpath='{.data.DB_USER}')"
  db_password="$(kubectl get secret shoplite-db -n "$NAMESPACE" -o jsonpath='{.data.DB_PASSWORD}')"
  [[ -z "$db_user" || "$db_user" == "$postgres_user" ]] ||
    die "DB_USER differs from POSTGRES_USER in shoplite-db."
  [[ -z "$db_password" || "$db_password" == "$postgres_password" ]] ||
    die "DB_PASSWORD differs from POSTGRES_PASSWORD in shoplite-db."
  [[ "$(printf '%s' "$postgres_db" | base64 -d)" == shopdb ]] ||
    die "Existing shoplite-db Secret does not target shopdb."
  [[ "$(printf '%s' "$postgres_user" | base64 -d)" != dummy-user ]] ||
    die "shoplite-db still contains the example dummy username."
  [[ "$(printf '%s' "$postgres_password" | base64 -d)" != dummy-password ]] ||
    die "shoplite-db still contains the example dummy password."

  if [[ -z "$db_user" || -z "$db_password" ]]; then
    db_user="${db_user:-$postgres_user}"
    db_password="${db_password:-$postgres_password}"
    cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: shoplite-db
  namespace: ${NAMESPACE}
type: Opaque
data:
  POSTGRES_USER: ${postgres_user}
  POSTGRES_PASSWORD: ${postgres_password}
  POSTGRES_DB: ${postgres_db}
  DB_USER: ${db_user}
  DB_PASSWORD: ${db_password}
EOF
  fi
else
  if kubectl get pvc pgdata-postgres-0 -n "$NAMESPACE" >/dev/null 2>&1; then
    pvc_phase="$(kubectl get pvc pgdata-postgres-0 -n "$NAMESPACE" -o jsonpath='{.status.phase}')"
    [[ "$pvc_phase" != Bound ]] ||
      die "A bound PostgreSQL PVC exists but shoplite-db is missing; restore the original credentials rather than guessing."
  fi
  read -r -p "PostgreSQL user [shop]: " db_user
  db_user="${db_user:-shop}"
  read -r -s -p "PostgreSQL password: " db_password
  printf '\n'
  [[ -n "$db_password" ]] || die "A non-empty PostgreSQL password is required."
  read -r -s -p "Confirm PostgreSQL password: " db_password_confirm
  printf '\n'
  [[ "$db_password" == "$db_password_confirm" ]] || die "Passwords did not match."

  postgres_user="$(printf '%s' "$db_user" | base64 | tr -d '\n')"
  postgres_password="$(printf '%s' "$db_password" | base64 | tr -d '\n')"
  postgres_db="$(printf '%s' shopdb | base64 | tr -d '\n')"
  cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: shoplite-db
  namespace: ${NAMESPACE}
type: Opaque
data:
  POSTGRES_USER: ${postgres_user}
  POSTGRES_PASSWORD: ${postgres_password}
  POSTGRES_DB: ${postgres_db}
  DB_USER: ${postgres_user}
  DB_PASSWORD: ${postgres_password}
EOF
  unset db_password db_password_confirm
fi

ECR_REGISTRY="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
ecr_password="$(aws ecr get-login-password --region "$AWS_REGION")"
ecr_auth="$(printf 'AWS:%s' "$ecr_password" | base64 | tr -d '\n')"
docker_config="$(printf '{"auths":{"%s":{"username":"AWS","password":"%s","auth":"%s"}}}' \
  "$ECR_REGISTRY" "$ecr_password" "$ecr_auth")"
docker_config_b64="$(printf '%s' "$docker_config" | base64 | tr -d '\n')"
cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: ecr-pull
  namespace: ${NAMESPACE}
type: kubernetes.io/dockerconfigjson
data:
  .dockerconfigjson: ${docker_config_b64}
EOF
unset ecr_password ecr_auth docker_config docker_config_b64

record "Apply Kubernetes manifests" "kubectl apply -f k8s/" kubectl apply -f k8s/
record "Wait for PostgreSQL" "kubectl rollout status statefulset/postgres -n shoplite --timeout=300s" \
  kubectl rollout status statefulset/postgres -n "$NAMESPACE" --timeout=300s
record "Wait for catalog" "kubectl rollout status deployment/catalog -n shoplite --timeout=300s" \
  kubectl rollout status deployment/catalog -n "$NAMESPACE" --timeout=300s
record "Wait for inventory" "kubectl rollout status deployment/inventory -n shoplite --timeout=300s" \
  kubectl rollout status deployment/inventory -n "$NAMESPACE" --timeout=300s
record "Wait for orders" "kubectl rollout status deployment/orders -n shoplite --timeout=300s" \
  kubectl rollout status deployment/orders -n "$NAMESPACE" --timeout=300s
record "Wait for frontend" "kubectl rollout status deployment/frontend -n shoplite --timeout=300s" \
  kubectl rollout status deployment/frontend -n "$NAMESPACE" --timeout=300s
record "Wait for persistent volume claim" \
  "kubectl wait --for=jsonpath={.status.phase}=Bound pvc/pgdata-postgres-0 -n shoplite --timeout=180s" \
  kubectl wait --for=jsonpath='{.status.phase}=Bound' pvc/pgdata-postgres-0 \
    -n "$NAMESPACE" --timeout=180s

ready_pods="$(kubectl get pods -n "$NAMESPACE" --no-headers |
  awk '$2 == "1/1" && $3 == "Running" { n++ } END { print n + 0 }')"
[[ "$ready_pods" == 9 ]] || die "Expected 9 ready 1/1 Pods; found $ready_pods."

FRONTEND="$(minikube ip -p shoplite):30080"
order_id=""
record "1. Resources and policies" "kubectl get pods,svc,pvc,networkpolicy -n shoplite" \
  kubectl get pods,svc,pvc,networkpolicy -n "$NAMESPACE"
record "2. Frontend HTTP response" "curl -fI http://\$FRONTEND" \
  curl -fI "http://$FRONTEND"
record "3. Catalog API" "curl http://\$FRONTEND/api/catalog/products" \
  curl -fsS "http://$FRONTEND/api/catalog/products"

printf '\n## 4. Order creation and stock decrement\n\n'
printf '```text\n'
stock_before_json="$(curl -fsS "http://$FRONTEND/api/inventory/stock/1")"
printf 'Command: `curl http://$FRONTEND/api/inventory/stock/1`\nStock before: %s\n' "$stock_before_json"
stock_before="$(printf '%s' "$stock_before_json" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["quantity"])')"
if [[ "$stock_before" == 20 ]]; then
  printf '\nCommand: `curl -X POST http://%s/api/orders/orders -H "Content-Type: application/json" -d '\''{"productId":1,"quantity":2}'\''`\n' "$FRONTEND"
  order_json="$(curl -fsS -X POST "http://$FRONTEND/api/orders/orders" \
    -H 'Content-Type: application/json' \
    -d '{"productId":1,"quantity":2}')"
  printf 'Order response: %s\n' "$order_json"
  order_id="$(printf '%s' "$order_json" |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
elif [[ "$stock_before" == 18 ]]; then
  existing_orders="$(curl -fsS "http://$FRONTEND/api/orders/orders")"
  order_id="$(printf '%s' "$existing_orders" |
    python3 -c 'import json,sys; orders=json.load(sys.stdin); matches=[o for o in orders if o.get("productId")==1 and o.get("quantity")==2]; print(max(matches, key=lambda o: int(o["id"]))["id"] if matches else "")')"
  [[ -n "$order_id" ]] ||
    die "Product 1 is already at 18 but no matching verification order exists; refusing to guess or place another order."
  printf 'Reusing existing verification order %s; no duplicate POST was sent.\n' "$order_id"
else
  die "Expected product 1 stock 20 (fresh) or 18 (already verified); found $stock_before."
fi
stock_after_json="$(curl -fsS "http://$FRONTEND/api/inventory/stock/1")"
printf '\nCommand: `curl http://$FRONTEND/api/inventory/stock/1`\nStock after: %s\n' "$stock_after_json"
stock_after="$(printf '%s' "$stock_after_json" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["quantity"])')"
[[ "$stock_after" == 18 ]] || die "Expected stock 18 after order; found $stock_after."
printf '\n[exit=0]\n```\n'

nodeport_output="$(kubectl get svc -A | grep NodePort)"
printf '\n## 5. NodePort exposure\n\n```sh\nkubectl get svc -A | grep NodePort\n```\n\n```text\n%s\n```\n' "$nodeport_output"
nodeport_count="$(printf '%s\n' "$nodeport_output" | grep -c .)"
[[ "$nodeport_count" == 1 ]] ||
  die "Expected exactly one NodePort Service; found $nodeport_count."
printf '%s\n' "$nodeport_output" | grep -qE 'shoplite[[:space:]]+frontend[[:space:]].*80:30080/TCP' ||
  die "The only NodePort Service is not shoplite/frontend on 30080."

expect_blocked "6. Isolated Pod cannot reach catalog" \
  "kubectl run policy-denied -n shoplite --image=busybox:1.37 --restart=Never --rm -i --attach --labels=app=isolated --override-type=strategic --overrides='{\"apiVersion\":\"v1\",\"spec\":{\"securityContext\":{\"runAsNonRoot\":true,\"runAsUser\":1000},\"containers\":[{\"name\":\"policy-denied\",\"securityContext\":{\"allowPrivilegeEscalation\":false},\"resources\":{\"requests\":{\"cpu\":\"10m\",\"memory\":\"16Mi\"},\"limits\":{\"cpu\":\"50m\",\"memory\":\"32Mi\"}}}]}}' --command -- sh -c 'nslookup catalog || exit 20; wget -T 3 -qO- http://catalog:3000/health; rc=\$?; echo wget_exit=\$rc; exit \$rc'" \
  kubectl run policy-denied -n "$NAMESPACE" --image=busybox:1.37 \
    --restart=Never --rm -i --attach --labels=app=isolated \
    --override-type=strategic \
    --overrides='{"apiVersion":"v1","spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":1000},"containers":[{"name":"policy-denied","securityContext":{"allowPrivilegeEscalation":false},"resources":{"requests":{"cpu":"10m","memory":"16Mi"},"limits":{"cpu":"50m","memory":"32Mi"}}}]}}' \
    --command -- \
    sh -c 'nslookup catalog || exit 20; wget -T 3 -qO- http://catalog:3000/health; rc=$?; echo wget_exit=$rc; exit $rc'

record "7. Frontend Pod can reach catalog" \
  "kubectl exec -n shoplite deployment/frontend -- wget -qO- http://catalog:3000/health" \
  kubectl exec -n "$NAMESPACE" deployment/frontend -- wget -qO- http://catalog:3000/health

expect_blocked "8. Frontend Pod cannot reach PostgreSQL" \
  "kubectl exec -n shoplite deployment/frontend -- sh -c 'wget -T 3 -qO- http://postgres:5432; rc=\$?; echo wget_exit=\$rc; exit \$rc'" \
  kubectl exec -n "$NAMESPACE" deployment/frontend -- sh -c \
    'wget -T 3 -qO- http://postgres:5432; rc=$?; echo wget_exit=$rc; exit $rc'

expect_blocked "9. PostgreSQL has no internet egress" \
  "kubectl exec -n shoplite postgres-0 -- sh -c 'wget -T 5 -qO- https://example.com; rc=\$?; echo wget_exit=\$rc; exit \$rc'" \
  kubectl exec -n "$NAMESPACE" postgres-0 -- sh -c \
    'wget -T 5 -qO- https://example.com; rc=$?; echo wget_exit=$rc; exit $rc'

record "10a. Delete catalog Pods" "kubectl delete pods -n shoplite -l app=catalog" \
  kubectl delete pods -n "$NAMESPACE" -l app=catalog
record "10b. Wait for catalog Pods" \
  "kubectl wait -n shoplite --for=condition=Ready pod -l app=catalog --timeout=180s" \
  kubectl wait -n "$NAMESPACE" --for=condition=Ready pod -l app=catalog --timeout=180s
record "10c. Retest catalog API" "curl http://\$FRONTEND/api/catalog/products" \
  curl -fsS "http://$FRONTEND/api/catalog/products"

record "11a. Delete PostgreSQL Pod" "kubectl delete pod postgres-0 -n shoplite" \
  kubectl delete pod postgres-0 -n "$NAMESPACE"
record "11b. Wait for PostgreSQL Pod" \
  "kubectl wait --for=condition=Ready pod/postgres-0 -n shoplite --timeout=300s" \
  kubectl wait --for=condition=Ready pod/postgres-0 -n "$NAMESPACE" --timeout=300s
orders_json="$(curl -fsS "http://$FRONTEND/api/orders/orders")"
printf '\n## 11c. Orders persisted after PostgreSQL Pod recreation\n\n'
printf 'Command: `curl http://$FRONTEND/api/orders/orders`\n\n```json\n%s\n```\n' "$orders_json"
printf '%s' "$orders_json" |
  python3 -c 'import json,sys; wanted=int(sys.argv[1]); orders=json.load(sys.stdin); sys.exit(0 if any(int(item["id"]) == wanted for item in orders) else 1)' "$order_id" ||
  die "Order $order_id did not persist after PostgreSQL Pod recreation."

frontend_manifest="k8s/30-frontend.yaml"
frontend_image_before="$(kubectl get deployment frontend -n "$NAMESPACE" \
  -o jsonpath='{.spec.template.spec.containers[0].image}')"
frontend_manifest_image="$(grep -E '^[[:space:]]*image:.*shoplite/frontend:' "$frontend_manifest" |
  sed -E 's/^[[:space:]]*image:[[:space:]]*//')"
[[ "$frontend_manifest_image" == "$frontend_image_before" ]] ||
  die "The frontend Deployment image differs from $frontend_manifest; refusing the rollback test."
frontend_image_prefix="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/shoplite/frontend:"
frontend_current_tag="${frontend_image_before#"$frontend_image_prefix"}"
frontend_image_tags="$(aws ecr describe-images \
  --region "$AWS_REGION" \
  --repository-name shoplite/frontend \
  --query 'sort_by(imageDetails[?imageTags!=null], &imagePushedAt)[].imageTags[]' \
  --output text)"
frontend_alternate_tag="$(printf '%s\n' "$frontend_image_tags" |
  tr '\t' '\n' |
  grep -E '^[0-9a-fA-F]{40}$' |
  grep -Fvx -- "$frontend_current_tag" |
  tail -n 1 || true)"
[[ -n "$frontend_alternate_tag" ]] ||
  die "The rollback test needs a second full-SHA image tag in shoplite/frontend ECR."
frontend_alternate_image="${frontend_image_prefix}${frontend_alternate_tag}"
printf '\nFrontend image before rollout: %s\n' "$frontend_image_before"
printf 'Frontend image for rollout test: %s\n' "$frontend_alternate_image"

frontend_manifest_backup="$(mktemp)"
if ! cp "$frontend_manifest" "$frontend_manifest_backup"; then
  rm -f "$frontend_manifest_backup"
  die "Could not back up $frontend_manifest before the rollback test."
fi
FRONTEND_MANIFEST_BACKUP="$frontend_manifest_backup"
sed -i -E \
  "s|^([[:space:]]*image:[[:space:]]*).*shoplite/frontend:[^[:space:]]+|\\1${frontend_alternate_image}|" \
  "$frontend_manifest"
grep -Fq "$frontend_alternate_image" "$frontend_manifest" ||
  die "Could not update $frontend_manifest to the verified alternate ECR image."

record "12a. Apply alternate frontend image from manifest" \
  "kubectl apply -f k8s/30-frontend.yaml" \
  kubectl apply -f "$frontend_manifest"
FRONTEND_ROLLOUT_CHANGED=1
record "12b. Wait for alternate frontend rollout" \
  "kubectl rollout status deployment/frontend -n shoplite --timeout=300s" \
  kubectl rollout status deployment/frontend -n "$NAMESPACE" --timeout=300s
record "12c. Roll back frontend rollout" \
  "kubectl rollout undo deployment/frontend -n shoplite" \
  kubectl rollout undo deployment/frontend -n "$NAMESPACE"
FRONTEND_ROLLOUT_CHANGED=0
record "12d. Wait for rollback" \
  "kubectl rollout status deployment/frontend -n shoplite --timeout=300s" \
  kubectl rollout status deployment/frontend -n "$NAMESPACE" --timeout=300s
frontend_image_after="$(kubectl get deployment frontend -n "$NAMESPACE" \
  -o jsonpath='{.spec.template.spec.containers[0].image}')"
printf 'Frontend image after rollback: %s\n' "$frontend_image_after"
[[ "$frontend_image_after" == "$frontend_image_before" ]] ||
  die "Frontend rollback did not restore the pre-rollout image."
restore_frontend_manifest
[[ -z "$(git status --porcelain --untracked-files=no)" ]] ||
  die "The frontend manifest did not return to a clean Git state after the rollback test."

record "Final Pods, Services, PVC, and policies" \
  "kubectl get pods,svc,pvc,networkpolicy -n shoplite" \
  kubectl get pods,svc,pvc,networkpolicy -n "$NAMESPACE"
printf '\nAll 12 verification tests completed. The order from test 4 remains in PostgreSQL.\n'
printf 'MINIKUBE_IP=%s\n' "$(minikube ip -p shoplite)"
printf 'SSH tunnel: ssh -N -L 8080:%s:30080 YOU@VM_IP\n' "$(minikube ip -p shoplite)"
