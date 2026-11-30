# ShopLite - Team CVE Slayers

**Repository:** <https://github.com/smaseesshah/shoplite>

**Live Domain:** <http://cve-slayers.duckdns.org>

## Team Members

* Syed Muhammad Asees Shah
* Taimor Khan
* Asim Amjad

## About the Project

ShopLite is a lightweight, multi-service e-commerce application built for the DevOps Bootcamp. It demonstrates how to run a secure, containerized architecture using Docker.

The application is split into five distinct containers:
1. **Frontend:** A React UI served by Nginx.
2. **Catalog Service:** A Node.js backend managing products.
3. **Inventory Service:** A Go backend managing stock levels.
4. **Order Service:** A Java (Spring Boot) backend managing customer orders.
5. **Database:** A PostgreSQL database storing all the data.

## Architecture & Security

The core focus of this project is network security through Docker isolation.

* **Two Networks:** The app uses two isolated networks: `frontend-net` and `backend-net`.
* **Private Database:** The PostgreSQL database lives entirely on the internal `backend-net`. It has no internet access and cannot be reached from the outside world.
* **Proxy Routing:** Only the React Frontend is exposed to the public internet (on Port 80). When a user clicks something, the Frontend securely proxies the request to the hidden backend services.

## How to Run Locally

If you want to run this project on your own machine:

1. Clone this repository to your computer.
2. Copy the `.env.example` file and rename the copy to `.env`.
3. Open your terminal in the project folder and build the images:
   ```bash
   docker build -t shop-frontend:1.0.0 ./frontend
   docker build -t shop-catalog:1.0.0 ./catalog-service
   docker build -t shop-inventory:1.0.0 ./inventory-service
   docker build -t shop-orders:1.0.0 ./order-service
   ```
4. Start the application using the provided script:
   ```bash
   ./scripts/up.sh
   ```
5. To stop the application, run:
   ```bash
   ./scripts/down.sh
   ```

## API example

Place an order with:

```bash
curl -X POST http://localhost/api/orders/orders \
  -H "Content-Type: application/json" \
  -d '{"productId": 1, "quantity": 2}'
```

On Windows Command Prompt, use straight double quotes and escape the quotes
inside the JSON body. For example:

```cmd
curl.exe -X POST http://localhost/api/orders/orders -H "Content-Type: application/json" -d "{\"productId\": 1, \"quantity\": 2}"
```

In PowerShell, use `curl.exe` (rather than the `curl` alias) and single-quote
the JSON body:

```powershell
curl.exe -X POST http://localhost/api/orders/orders -H "Content-Type: application/json" -d '{"productId": 1, "quantity": 2}'
```

Do not use typographic/smart quotes; malformed JSON can cause Tomcat to return
`400 Bad Request`.

## Kubernetes deployment (Minikube)

The Kubernetes manifests are in `k8s/` and are intended for the three-node
Minikube profile named `shoplite`, with Calico enforcing the network policies.
Do not commit live credentials or ECR tokens.

### Automated local workflow

From Git Bash or WSL at the repository root, run `scripts/deploy-k8s.sh`.
It requires Git, AWS CLI credentials with ECR image-read access, `jq`, SSH,
and push access to `origin`. The EC2 host must have AWS CLI, Minikube,
`kubectl`, `curl`, and Python 3 installed. The script selects the newest
full-commit-SHA tag in each ECR repository, updates the manifests, checks and
pushes the `k8s-deployment` branch, then checks out that branch on EC2 and
deploys it. It refreshes `ecr-pull`, prompts securely for `shoplite-db` only
when that Secret does not already exist, and saves the real deployment output
to `docs/evidence/k8s-tests.md` before pushing the evidence. It does not build
or push container images: publish all four SHA-tagged images first. If any
image tag is missing, it stops before committing or connecting to EC2. The
local AWS identity needs STS and ECR image-description access; the EC2 identity
needs STS and ECR authorization access.

This convenience workflow pushes directly to `k8s-deployment`; do not use it
when the course's pull-request review requirement applies. In that case, submit
manifest and runner changes through a reviewed PR, then use the EC2 workflow
below for deployment and evidence capture.

Set the connection values before running it; the defaults target the course VM
and `/home/ubuntu/shoplite`:

```bash
export AWS_REGION=YOUR_AWS_REGION
export SSH_TARGET=ubuntu@32.237.100.56
export SSH_KEY_PATH="$HOME/path/to/devops-course-key.pem"
export REMOTE_REPO=/home/ubuntu/shoplite
bash scripts/deploy-k8s.sh
```

The order verification reduces product 1 stock from 20 to 18 on a fresh run.
If a previous run already completed that order, the script reuses the existing
matching order rather than placing a duplicate. It does not reset database
contents or overwrite an existing database password.

### Run directly on EC2

After the runner and deployment manifests have been reviewed and merged into
`k8s-deployment`, if AWS, Minikube, and the repository are configured on EC2,
update the branch and run the EC2 wrapper from the repository root:

```bash
git switch k8s-deployment
git pull --ff-only origin k8s-deployment
bash scripts/deploy-k8s-ec2.sh
```

The wrapper requires a clean checkout, verifies that each manifest image is a
real full-SHA tag in the configured ECR account, then runs the checks and saves
their actual output to `docs/evidence/k8s-tests.md`. It does not commit or push;
submit the evidence through a reviewed PR after the run. It leaves the Minikube
profile running. Keep the local SSH-tunnel terminal open for the browser
screenshot.

To submit the captured evidence, create a branch and open a PR targeting
`k8s-deployment`:

```bash
git switch -c docs/k8s-evidence
git add docs/evidence/k8s-tests.md
git commit -m "Record ShopLite Kubernetes verification"
git push -u origin docs/k8s-evidence
```

### Start the cluster

On the EC2 host, start and select the requested profile:

```bash
minikube start -p shoplite --cni=calico --nodes 3 --kubernetes-version=v1.37.0
kubectl config use-context shoplite
minikube status -p shoplite
kubectl get nodes -o wide
kubectl get pods -n kube-system
```

### Configure namespace and credentials

Apply the namespace and non-secret configuration before creating secrets:

```bash
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/01-config.yaml
```

`docs/secrets.example.yaml` documents the required key names and contains dummy
values only. Do not apply it to a real cluster. Create `shoplite-db` with live
values supplied interactively; `DB_USER`/`DB_PASSWORD` must match
`POSTGRES_USER`/`POSTGRES_PASSWORD`:

```bash
read -r -p "Database user: " DB_USER
read -r -s -p "Database password: " DB_PASSWORD
printf '\n'
kubectl create secret generic shoplite-db -n shoplite \
  --from-literal=POSTGRES_USER="$DB_USER" \
  --from-literal=POSTGRES_PASSWORD="$DB_PASSWORD" \
  --from-literal=POSTGRES_DB=shopdb \
  --from-literal=DB_USER="$DB_USER" \
  --from-literal=DB_PASSWORD="$DB_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -
unset DB_USER DB_PASSWORD
```

Discover the account, region, and published SHA tags on the EC2 host. Set the
four app image references in `k8s/20-catalog.yaml`, `21-inventory.yaml`,
`22-orders.yaml`, and `30-frontend.yaml` to the corresponding ECR URI and
commit-SHA tag. Do not use `latest` or placeholder values:

```bash
AWS_REGION="$(aws configure get region)"
AWS_ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
for repo in catalog inventory orders frontend; do
  aws ecr describe-images --repository-name "shoplite/$repo" \
    --query "sort_by(imageDetails,&imagePushedAt)[-5:].{tags:imageTags,pushedAt:imagePushedAt}" \
    --output table
done
```

Create or refresh `ecr-pull` from a temporary Docker config. ECR login tokens
expire after 12 hours, so refresh this secret before the token expires:

```bash
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/config.json"; rmdir "$tmp"' EXIT
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
aws ecr get-login-password --region "$AWS_REGION" |
  DOCKER_CONFIG="$tmp" docker login --username AWS --password-stdin "$ECR_REGISTRY"
kubectl create secret generic ecr-pull -n shoplite \
  --from-file=.dockerconfigjson="$tmp/config.json" \
  --type=kubernetes.io/dockerconfigjson --dry-run=client -o yaml |
  kubectl apply -f -
```

### Deploy and verify

Once all four image references contain valid ECR SHA tags and both secrets
exist, apply the manifests and wait for the workloads:

```bash
kubectl apply -f k8s/
kubectl get pods,svc,pvc,networkpolicy -n shoplite
kubectl rollout status statefulset/postgres -n shoplite
kubectl rollout status deployment/catalog -n shoplite
kubectl rollout status deployment/inventory -n shoplite
kubectl rollout status deployment/orders -n shoplite
kubectl rollout status deployment/frontend -n shoplite
```

Only the frontend Service is exposed as a NodePort. From the EC2 host:

```bash
FRONTEND="$(minikube ip -p shoplite):30080"
curl -I "http://$FRONTEND"
curl "http://$FRONTEND/api/catalog/products"
```

The Kubernetes frontend uses the Nginx server-name regex `~^.*$` so NodePort
requests addressed by Minikube's IP reach the application server; the
`default_server` continues to reject unmatched hosts.

To access it from a laptop, open an SSH tunnel to the EC2 host, replacing the
placeholders with the Minikube node IP and VM address:

```bash
ssh -N -L 8080:MINIKUBE_IP:30080 YOU@VM_IP
```

Then browse to <http://localhost:8080>. Record the commands and actual outputs
for all twelve policy, persistence, and rollout checks in
`docs/evidence/k8s-tests.md`; do not fill evidence with expected or fabricated
output.

### Teardown

```bash
kubectl delete namespace shoplite
minikube delete -p shoplite
```