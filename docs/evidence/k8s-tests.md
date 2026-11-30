# ShopLite Kubernetes verification record

**Status: NOT EXECUTED.** The EC2 SSH connection timed out during SSH banner
exchange, so the cluster and ECR could not be inspected from this session.
There are no cluster command outputs to report; do not treat this file as
completed deployment evidence.

The local runner also has no active kubectl context, Minikube, AWS CLI, or
running Docker daemon. An SSH attempt to `32.237.100.56:22` returned
`Connection timed out during banner exchange`.

Run the following on the EC2 host after SSH access is restored. Capture the
actual command output for each test in this file before submission.

Set the endpoint:

```bash
FRONTEND="$(minikube ip -p shoplite):30080"
```

## 1. Resources and policies

```bash
kubectl get pods,svc,pvc,networkpolicy -n shoplite
```

Actual output: **Not captured; test not run.**

## 2. Frontend HTTP response

```bash
curl -I "http://$FRONTEND"
```

Actual output: **Not captured; test not run.**

## 3. Catalog API through the frontend

```bash
curl "http://$FRONTEND/api/catalog/products"
```

Actual output: **Not captured; test not run.**

## 4. Order creation and stock decrement

```bash
curl "http://$FRONTEND/api/inventory/stock/1"
curl -X POST "http://$FRONTEND/api/orders/orders" \
  -H "Content-Type: application/json" \
  -d '{"productId": 1, "quantity": 2}'
curl "http://$FRONTEND/api/inventory/stock/1"
```

Expected behavior: product 1 stock decreases from 20 to 18.

Actual output: **Not captured; test not run.**

## 5. NodePort exposure

```bash
kubectl get svc -A | grep NodePort
```

Expected: only the `shoplite/frontend` Service on `80:30080/TCP`.

Actual output: **Not captured; test not run.**

## 6. Untrusted Pod is blocked from catalog

Run the isolated Pod in `shoplite` so in-namespace service DNS resolves while
the default-deny ingress policy blocks its request:

```bash
kubectl run policy-denied -n shoplite --image=busybox:1.37 \
  --labels=app=isolated --restart=Never --rm -i --command -- \
  wget -T 3 -qO- http://catalog:3000/health
```

Expected: the request times out or is denied.

Actual output: **Not captured; test not run.**

## 7. Frontend Pod can reach catalog

```bash
kubectl exec -n shoplite deployment/frontend -- \
  wget -T 3 -qO- http://catalog:3000/health
```

Expected: HTTP health response with `{"status":"ok"}`.

Actual output: **Not captured; test not run.**

## 8. Frontend Pod cannot reach PostgreSQL

```bash
kubectl exec -n shoplite deployment/frontend -- \
  wget -T 3 -qO- http://postgres:5432
```

Expected: request times out or is denied.

Actual output: **Not captured; test not run.**

## 9. PostgreSQL has no egress

```bash
kubectl exec -n shoplite postgres-0 -- \
  wget -T 5 -qO- https://example.com
```

Expected: the request fails because PostgreSQL egress is denied.

Actual output: **Not captured; test not run.**

## 10. Catalog recovers after Pod deletion

```bash
kubectl delete pods -n shoplite -l app=catalog
kubectl wait -n shoplite --for=condition=Ready pod -l app=catalog --timeout=180s
curl "http://$FRONTEND/api/catalog/products"
```

Actual output: **Not captured; test not run.**

## 11. Orders persist after PostgreSQL Pod recreation

```bash
kubectl delete pod postgres-0 -n shoplite
kubectl wait -n shoplite --for=condition=Ready pod/postgres-0 --timeout=180s
curl "http://$FRONTEND/api/orders/orders"
```

Expected: the order from test 4 remains in the response.

Actual output: **Not captured; test not run.**

## 12. Frontend rollout and rollback

```bash
kubectl rollout restart deployment/frontend -n shoplite
kubectl rollout status deployment/frontend -n shoplite
kubectl rollout undo deployment/frontend -n shoplite
kubectl rollout status deployment/frontend -n shoplite
```

Actual output: **Not captured; test not run.**
