# DevOps Assessment

Small Node.js web service with structured logging, Prometheus metrics, and
graceful shutdown. Containerized with a multi-stage distroless build.

## Branch Strategy

- `main` — release-only. Protected. Merges come from `dev` via PR.
- `dev` — integration branch. All phase PRs merge here first.

## Status

| Phase | Status |
|-------|--------|
| 1. Application & Containerization | ✅ done |
| 2. CI/CD Pipeline | ✅ done |
| 3. Infrastructure as Code | ✅ done |
| 4. Kubernetes Deployment | ✅ done |
| 5. Observability Stack | ⏳ pending |
| 6. Linux Automation Scripting | ⏳ pending |
| 7. Documentation | ⏳ pending |

## Prerequisites

- Node.js 20+
- Docker 24+ with BuildKit
- Docker Compose v2

## Run Locally

```bash
docker compose up --build
```

## Endpoints

|Path | Purpose|
|-----|--------|
|GET /|	{"message":"Hello from DevOps Task!","status":"running","version":"1.0.0"}|
|GET /health|	Liveness/readiness probe|
|GET /metrics|	Prometheus metrics (request count, error count, latency histogram)|

```bash
curl localhost:8080/
curl localhost:8080/health
curl localhost:8080/metrics
```

## Configuration

All configuration comes from environment variables:

|Variable|Default| Purpose|
|--------|-------|--------|
| PORT|8080|HTTP listen port|
| LOG_LEVEL|info|pino log level|
| APP_ENV|development| Environment name (appears in logs + /health)|
|APP_VERSION| 1.0.0|Reported by GET /|




## Tests

```bash
npm ci
npm test -- --coverage
```
Three endpoint tests cover /, /health, and /metrics.




## Infrastructure (Terraform)

Terraform provisions an EC2 deployment target in the default VPC, with a
scoped IAM instance profile, CloudWatch log shipping, and remote state in
S3 with native lockfile locking.

### Resources

- `aws_instance` — Amazon Linux 2023, `t3.micro` (Free Tier), default VPC subnet
- `aws_security_group` — ingress only on port 8080 (`allowed_cidr` variable)
- `aws_iam_role` + `aws_iam_instance_profile` — ECR pull, CloudWatch Logs
  write, and SSM parameter access scoped to the app's log group and parameter
  prefix
- `aws_cloudwatch_log_group` — `/<env>-app/app` with configurable retention
  (`log_retention_days`)
- `user_data` — installs Docker, runs the container with the `awslogs` driver
- **Remote state:** S3 bucket with `use_lockfile = true` (Terraform ≥ 1.10),
  encryption enabled

### Layout

terraform/
├── backend.tf # S3 backend, use_lockfile
├── main.tf
├── variables.tf
├── outputs.tf
├── userdata.sh.tpl
├── staging.tfvars
├── production.tfvars
└── tests/
└── plan.tftest.hcl # mock_provider — runs without AWS credentials


### Local validation (no AWS account required)

The assignment does not include an AWS account, so the code is validated
offline with a mock provider:

```bash
cd terraform
terraform init -backend=false     # skip S3 backend
terraform fmt -check
terraform validate                # syntax + variable checks
terraform test                    # mock_provider, no AWS calls
```

### Applying to real AWS

```bash

# 1. Create the state bucket once
cd terraform/bootstrap
terraform init && terraform apply

# 2. Configure the backend with the created bucket name
cd .. && terraform init -migrate-state

# 3. Plan and apply per environment
terraform plan  -var-file=staging.tfvars
terraform apply -var-file=staging.tfvars

terraform output instance_id    # set as repo variable EC2_INSTANCE_ID
terraform output public_ip

# 4. Teardown
terraform destroy -var-file=staging.tfvars
```


## Docker Image

- Multi-stage build: node:20.15.1-bookworm-slim → gcr.io/distroless/nodejs20-debian12:nonroot.

- Base image pinned by digest.

- Runs as non-root (UID 65532).

- HEALTHCHECK hits /health.

- OCI labels on the final image.

```bash
docker build -t devops-task-app .
docker images devops-task-app
```

## Kubernetes Deployment

Manifests in `k8s/` deploy to a local cluster (kind, minikube, or k3d). A
managed cluster is not required.

### Files

k8s/
├── deployment.yaml
├── service.yaml
├── ingress.yaml
├── configmap.yaml
├── secret.yaml.example # apply with kubectl create secret, not committed
├── hpa.yaml
└── kustomization.yaml



### Highlights

- **2 replicas** minimum, rolling update with `maxUnavailable: 0`.
- **Liveness + readiness** probes hit `/health`.
- **CPU/memory requests + limits** (100m/64Mi req, 500m/256Mi limit).
- **Security context:** non-root UID 65532, read-only rootfs, all capabilities
  dropped, `seccompProfile: RuntimeDefault`.
- **HPA:** 70% CPU target, min 2 / max 6.

### Run

```bash
kind create cluster --name devops

# Secret is created from env var — nothing committed in plaintext
kubectl create secret generic devops-app-secret \
  --from-literal=API_TOKEN="${API_TOKEN:-replace-me}"

kubectl apply -f k8s/configmap.yaml
kubectl apply -f k8s/deployment.yaml -f k8s/service.yaml \
              -f k8s/ingress.yaml -f k8s/hpa.yaml
kubectl rollout status deploy/devops-app

# No ingress controller? Use port-forward:
kubectl port-forward svc/devops-app 8080:80

```

### Zero-downtime rollout demo
```bash
kubectl set image deploy/devops-app app=devops-task-app:1.0.1
kubectl rollout status deploy/devops-app     # succeeds with 0 downtime

# Rollback
kubectl rollout undo deploy/devops-app
kubectl rollout history deploy/devops-app
```

### Production on EKS — what would change
- Ingress: AWS Load Balancer Controller instead of nginx ingress class.
- Secrets: External Secrets Operator + AWS Secrets Manager, or Sealed Secrets.
- Node autoscaling: Karpenter (or Cluster Autoscaler).
- Pod IAM: IRSA (IAM Roles for Service Accounts) for per-pod AWS permissions.
- Logs: Fluent Bit → CloudWatch Logs (or Loki on EKS).
- Registry pull: ECR with IRSA-based auth.


## Repository Layout
.
├── .github/
│ └── workflows/
│ ├── pr.yml
│ └── release.yml
├── src/
│ ├── app.js
│ ├── config.js
│ ├── logger.js
│ ├── metrics.js
│ └── server.js
├── tests/
│ └── app.test.js
├── terraform/
│ ├── backend.tf
│ ├── main.tf
│ ├── variables.tf
│ ├── outputs.tf
│ ├── userdata.sh.tpl
│ ├── staging.tfvars
│ ├── production.tfvars
│ └── tests/plan.tftest.hcl
├── Dockerfile
├── .dockerignore
├── docker-compose.yml
├── package.json
└── README.md