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
| 5. Observability Stack | ✅ done |
| 6. Linux Automation Scripting | ✅ done |
| 7. Documentation | ✅ done |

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

## Observability Stack

Six components run locally via `monitoring/docker-compose.monitoring.yml`:
**Prometheus, Grafana, Loki, Grafana Alloy, Node Exporter, cAdvisor**.

Only Grafana is exposed on the host (`:3000`). All other components
communicate over an internal `obs` bridge network.

### Run

```bash
# From repo root — .env must exist with GF_ADMIN_PASSWORD set
echo "GF_ADMIN_PASSWORD=changeme" > .env
docker compose -f monitoring/docker-compose.monitoring.yml up -d
open http://localhost:3000
```

Grafana credentials: `admin` / value of `GF_ADMIN_PASSWORD`.

### Components

| Service | Image | Purpose | Retention |
|---|---|---|---|
| Prometheus | `prom/prometheus:v2.54.1` | Metrics scrape + storage | 15d (`--storage.tsdb.retention.time=15d`) |
| Loki | `grafana/loki:3.1.1` | Log storage | 168h / 7d (`limits_config.retention_period`) |
| Alloy | `grafana/alloy:v1.9.2` | Docker log discovery → JSON parse → Loki | — |
| Node Exporter | `prom/node-exporter:v1.8.2` | Host metrics | — |
| cAdvisor | `gcr.io/cadvisor/cadvisor:v0.49.1` | Per-container metrics | — |
| Grafana | `grafana/grafana:11.1.4` | Dashboards + alerting UI | — |

### Metrics collection

Prometheus scrapes three targets (`monitoring/prometheus/prometheus.yml`):

- `app:8080` — the Node service's `/metrics` endpoint
- `node-exporter:9100` — host CPU, memory, disk, network
- `cadvisor:8080` — per-container CPU and memory

Verify all targets are up:

```bash
curl -s http://localhost:9090/api/v1/targets \
  | jq -r '.data.activeTargets[] | "\(.labels.job): \(.health)"'
```

Expected output: `app: up`, `node: up`, `cadvisor: up`.

### Log pipeline

Docker container logs → **Alloy** → JSON parse (`level`, `path`) → **Loki** →
**Grafana**.

Alloy config (`monitoring/alloy/config.alloy`) uses:

- `discovery.docker` to find containers
- `loki.source.docker` to tail logs
- `loki.process` with a `stage.json` block to extract `level` and `path`
- `stage.labels` to promote those two fields to Loki labels

**Label cardinality rationale:** `level` has ~5 distinct values and `path`
has ~5 endpoints. Both are bounded and safe as labels. `status` and `method`
remain in the log body — promoting them would create thousands of series as
traffic patterns vary.

### Dashboards (provisioned as code)

All three dashboards are JSON files committed under
`monitoring/grafana/dashboards/` and auto-loaded by Grafana at startup:

| File | Panels |
|---|---|
| `monitoring/grafana/dashboards/application.json` | Request rate (...) |
| `monitoring/grafana/dashboards/host.json` | CPU, memory, disk, network ... |
| `monitoring/grafana/dashboards/containers.json` | Per-container CPU and memory ... |

Data sources are also provisioned from
`monitoring/grafana/provisioning/datasources/datasource.yml` — no manual UI
configuration is required.

Screenshots: 
![Dashboard Screenshot](./docs/evidence/dashboards/dashboard.png).


### Alerting (4 rules in `monitoring/prometheus/rules.yml`)

| Alert | Expression | `for` | Reasoning |
|---|---|---|---|
| `AppInstanceDown` | `up{job="app"} == 0` | 2m | Avoids flapping on brief restarts |
| `HighErrorRate` | `sum(rate(http_requests_total{status=~"5.."}[5m])) / sum(rate(http_requests_total[5m])) > 0.05` | 5m | >5% 5xx indicates SLO burn; 5m smooths single blips |
| `HostDiskHigh` | `(1 - node_filesystem_avail_bytes{fstype!~"tmpfs\|overlay"} / node_filesystem_size_bytes{fstype!~"tmpfs\|overlay"}) > 0.80` | 10m | Leaves ~20% headroom before writes fail |
| `ContainerMemoryNearLimit` | `container_memory_usage_bytes{name!=""} / container_spec_memory_limit_bytes{name!=""} > 0.9` | 10m | Warns before OOMKill fires at 100% |

Validate rule syntax:

```bash
docker run --rm --entrypoint /bin/promtool \
  -v $(pwd)/monitoring/prometheus:/etc/prometheus \
  prom/prometheus:v2.54.1 check rules /etc/prometheus/rules.yml
```

Expected output: `SUCCESS: 4 rules found`.

### Host access and privileges

| Component | Mounts / privileges | Why |
|---|---|---|
| cAdvisor | `privileged: true`, `/dev/kmsg`, `/sys:ro`, `/var/lib/docker:ro`, `/var/run:ro`, `/dev/disk:ro` | Required to read cgroup metrics and Docker container metadata |
| Node Exporter | `pid: host`, `/:/host:ro` | Required to report **host** metrics, not container-level metrics |

**macOS note:** Node Exporter mounts `/:/host:ro` without the `rslave`
propagation flag because Docker Desktop for Mac does not support mount
propagation. On Linux hosts, `rslave` can be added for correct mount event
propagation.

### Hygiene and security

- `GF_SECURITY_ADMIN_PASSWORD` is required via `.env` (no hardcoded default).
- Only Grafana is bound to a host port; all other services are internal.
- Every image is pinned to a specific tag.
- All provisioning (datasources, dashboards, Prometheus rules, Alloy pipeline,
  Loki config) lives in the repository.

### Troubleshooting: "An error spike appears on the Application dashboard"

1. The **Application dashboard** shows `Error rate` rising and p95 latency
   spiking in the same time range.
2. The **Loki logs panel on the same dashboard** is filtered to
   `{level="error"}`. Click the panel → inspect the `path` label to see which
   endpoint is failing.
3. Cross-check the **Containers dashboard**: is the affected container near
   its memory limit? CPU throttled?
4. Cross-check the **Host dashboard**: is the host under memory pressure or
   is disk full?
5. Correlate with the latest deploy: check the `release` workflow run on
   GitHub Actions or `kubectl rollout history deploy/devops-app`.
6. If the error correlates with a new release, roll back using the SSM
   rollback (Phase 2) or `kubectl rollout undo` (Phase 4).

## Linux Automation Script

`scripts/system_health.sh` collects CPU, memory, disk usage for all mounted
filesystems, load average, and the top 5 processes by memory. It appends a
timestamped entry to `health_log.txt` and exits with a meaningful code so
cron or a systemd timer can alert on it.

### Usage

```bash
./scripts/system_health.sh                  # human-readable
./scripts/system_health.sh --json           # JSON output
./scripts/system_health.sh --disk 80 --cpu 90 --mem 85   # custom thresholds
./scripts/system_health.sh --help
```

| Flag | Default | Meaning |
|---|---|---|
| `--json` | off | Emit JSON only (also appended to log) |
| `--disk N` | 80 | Warn when any filesystem usage exceeds N% |
| `--cpu N` | 90 | Warn when CPU usage exceeds N% |
| `--mem N` | 85 | Warn when memory usage exceeds N% |
| `--help` | — | Print usage and exit 0 |

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Healthy — no threshold exceeded |
| 1 | Warning — one or more thresholds exceeded |
| 2 | Critical — three or more thresholds exceeded simultaneously |

These are intended for monitoring tools: a non-zero exit triggers an alert.

### Log rotation

When `health_log.txt` exceeds 5 MB, it is rotated to `health_log.txt.1`
(single generation, sufficient for a monitoring helper). The path and limit
are defined at the top of the script.

### ShellCheck

The script passes `shellcheck` with no warnings:

```bash
shellcheck scripts/system_health.sh   # no output = pass
```

It uses `set -euo pipefail`, validates arguments, and provides `--help`.

### systemd timer

`systemd/devops-health.service` and `systemd/devops-health.timer` run the
script every 5 minutes on a Linux host:

```bash
sudo cp scripts/system_health.sh /usr/local/bin/
sudo cp systemd/devops-health.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now devops-health.timer
systemctl list-timers | grep devops-health
```

The timer uses `OnBootSec=2min` to avoid a burst of checks at boot, then
`OnUnitActiveSec=5min` for the recurring schedule.

### Cron alternative

```cron
*/5 * * * * /usr/local/bin/system_health.sh --json >> /var/log/devops-health/cron.log 2>&1
```

## Architecture

```mermaid
flowchart LR
  subgraph Dev[Developer]
    C[Commit to feature branch] --> PR[Pull Request → dev]
  end
  PR --> CI{CI gate<br/>lint · test · hadolint · shellcheck · Trivy}
  CI -- fail --> Blocked[Blocked]
  CI -- pass --> MergeDev[merge → dev]
  MergeDev --> ReleasePR[PR dev → main]
  ReleasePR --> Build[buildx multi-arch<br/>SHA + semver tags]
  Build --> Scan{Trivy CRITICAL?}
  Scan -- fail --> Blocked
  Scan -- pass --> Push[(GHCR)]
  Push --> OIDC[GitHub OIDC → IAM role]
  OIDC --> SSM[SSM RunCommand]
  SSM --> EC2[EC2 container]
  EC2 --> Health{/health ok?}
  Health -- fail --> Rollback[Rollback to previous tag]
  Health -- pass --> Released[Released]

  subgraph K8s[Kubernetes flow]
    Ingress --> Svc --> Deploy[Deployment 2+ replicas<br/>read-only rootfs · HPA]
    HPA --> Deploy
  end

  subgraph Obs[Observability]
    App[/metrics/] --> Prom[Prometheus]
    NE[Node Exporter] --> Prom
    CA[cAdvisor] --> Prom
    DockerLogs[Docker logs] --> Alloy --> Loki
    Prom --> Grafana
    Loki --> Grafana
  end
```

Two flows run side by side:

1. **EC2 flow (production target):** commit → PR gate → merge → multi-arch build → scan → push to GHCR → OIDC → SSM RunCommand → container runs on EC2 → `/health` smoke test → auto-rollback on failure.
2. **Kubernetes flow (local validation):** `kind` cluster → ingress → service → deployment (2+ replicas, HPA, read-only rootfs) → `kubectl rollout status` / `kubectl rollout undo` for zero-downtime releases.

Both feed the observability stack: `/metrics` is scraped by Prometheus alongside Node Exporter (host) and cAdvisor (containers); container logs flow through Alloy into Loki; Grafana visualizes both.

## Design Decisions

### Distroless over Alpine

The runtime image is `gcr.io/distroless/nodejs20-debian12:nonroot`. Distroless images have no shell, no package manager, and no utilities beyond what the runtime needs — a smaller attack surface than Alpine, which ships `apk` and `busybox`. The final image is roughly 60 MB, comparable to Alpine-based builds but with a stricter base. The trade-off is no `docker exec sh` debugging; operational debugging goes through logs and metrics, which is the right discipline for a production workload.

### EC2 over ECS or EKS

The assessment explicitly targets EC2 with IaC. `t3.micro` under the Free Tier is the cheapest option, and EC2 is the simplest target to demonstrate end-to-end — SSM RunCommand covers deployment without needing a cluster control plane. EKS would add ~$73/month for the control plane alone; ECS would require a task-definition pipeline. For a small service, EC2 + SSM keeps the moving parts to a minimum.

### GHCR over ECR

GitHub Container Registry uses the built-in `GITHUB_TOKEN` — no additional secrets to provision, rotate, or leak. The swap to ECR is a single `docker/login-action` change plus an `ECR_REGISTRY` variable. For an assessment that emphasises "no secrets hardcoded", GHCR is the lowest-risk default.

### OIDC over static AWS keys

GitHub Actions mints a short-lived JWT that AWS exchanges for temporary credentials via `sts:AssumeRoleWithWebIdentity`. No long-lived access key exists anywhere. The trust policy is scoped to `repo:<org>/<repo>:ref:refs/heads/main`, so even a compromised fork cannot assume the role.

### SSM over SSH

Deploys go through AWS Systems Manager RunCommand. No inbound SSH port is opened, no SSH keys are stored, and every command run is logged in CloudTrail. The security group exposes only port 8080.

### Tagging strategy: SHA + semver, never `latest`

Every release produces two tags: `:<git-sha>` (traceable to a commit) and `:<semver>` (readable by humans). The deploy step uses the SHA tag, so a rollback re-runs an exact previous build. `latest` is never used as a deploy target — it hides what is actually running.

### Loki label cardinality

Only `level` (~5 values) and `path` (~5 endpoints) are promoted to Loki labels. `status` and `method` remain in the log body. Promoting high-cardinality fields to labels creates thousands of time series and degrades Loki's query performance — the opposite of what log storage is for. The two promoted fields are enough to answer "which endpoint is failing, and at what severity".

### Rollback state in SSM Parameter Store

The previous image tag is stored in `/devops-app/current-tag`. The rollback step reads it and re-runs the previous container. No extra database or config file is needed; SSM is already the access boundary for the instance.

### K8s secrets via `kubectl create secret`

`k8s/secret.yaml.example` shows the shape of the secret but contains no real values. The real secret is created with `kubectl create secret generic devops-app-secret --from-literal=...` and never committed. For production on EKS, this would move to External Secrets Operator backed by AWS Secrets Manager.

### HPA at 70% CPU

Target of 70% leaves headroom so scale-out happens before request latency degrades. `min: 2` keeps the service highly available across node failures; `max: 6` caps cost for a low-traffic service.

## Deployment & Rollback Strategy

### Release path

1. **Commit** on a feature branch → PR to `dev`.
2. **CI gate** on the PR: ESLint, Jest with coverage, hadolint, shellcheck, Docker build, Trivy scan. CRITICAL vulnerabilities block merge.
3. **Merge to `dev`** after approval and green checks.
4. **Release PR** `dev → main` — the only path to production.
5. **`release` workflow** on merge to `main`:
   - Build `linux/amd64` + `linux/arm64` with GHA layer cache.
   - Tag with commit SHA and semver.
   - Trivy scan — blocks push if CRITICAL found.
   - Push to GHCR.
   - OIDC assume role, SSM RunCommand on the EC2 instance: pull, replace container, `sleep 10`, `curl /health`.
   - On success: write the new SHA to `/devops-app/current-tag`.
   - On failure: re-run the previous tag from SSM.

### Rollback

**EC2:** the `Rollback on failure` step in `release.yml` re-deploys the previous tag automatically. Manual rollback is the same SSM RunCommand with an earlier tag.

**Kubernetes:** `kubectl rollout undo deploy/devops-app` reverts to the previous ReplicaSet. Because the Deployment uses `maxUnavailable: 0`, traffic stays served during rollback.

**Registry:** both the failing and the previous image remain in GHCR, so rollback never depends on a rebuild.

## Security Considerations

| Area | Approach |
|---|---|
| Secrets | OIDC for AWS (no static keys); Grafana admin password from `.env`; K8s secrets via `kubectl create secret` — nothing committed |
| Image scanning | Trivy blocks CRITICAL in both `pr.yml` and `release.yml`; unfixed vulnerabilities excluded to avoid noise |
| IAM | Instance profile limited to ECR pull, one CloudWatch log group, and `/devops-app/*` SSM parameters |
| Container runtime | Non-root UID 65532, read-only rootfs, all Linux capabilities dropped, `seccompProfile: RuntimeDefault` |
| Network | Security group exposes only 8080 with a restricted `allowed_cidr`; observability stack exposes only Grafana; all other services on the internal `obs` network |
| Logs | JSON structured logs; no PII in labels; CloudWatch retention enforced |
| Supply chain | Base images pinned by digest/tag; every image in the observability stack pinned to a specific version |
| Branch protection | `main` requires PR + 1 approval + passing `pr-checks`; no force-push |

## Cost Estimate (AWS, low traffic)

| Item | Staging (Free Tier) | Production |
|---|---|---|
| EC2 `t3.micro` | $0 | ~$8/mo |
| EBS 8 GiB gp3 | $0 | ~$1/mo |
| CloudWatch Logs (<5 GB) | $0 | ~$2/mo |
| Data transfer | ~$0 | ~$1/mo |
| GHCR | $0 (public) | $0 (public) |
| **Total** | **~$0/mo** | **~$12–15/mo** |

Observability runs locally via Docker Compose — zero AWS cost. For a production version of the same stack, Grafana Cloud's free tier or a small EC2 dedicated to monitoring would add ~$10–15/mo.

## What I Would Improve With More Time

- **Alertmanager** routing to Slack/Discord (the optional bonus item). Prometheus rules exist, but nothing currently notifies outside Grafana's UI.
- **Prometheus persistent storage on EC2** — the current observability stack is local-only. A production version would run Prometheus on the EC2 instance or use Grafana Cloud.
- **External Secrets Operator on EKS** — the K8s secret flow is manual; ESO + AWS Secrets Manager would be the production path.
- **Terraform module refactor** — split `terraform/main.tf` into `modules/network`, `modules/compute`, `modules/logging` for reuse across environments.
- **k6 load test in the release workflow** — a 30-second smoke test against a staging deploy before promoting to production.
- **SLO burn-rate alerts** — replace the single `HighErrorRate` rule with multi-window burn-rate alerts following the Google SRE workbook pattern.
- **Pre-commit hooks** — `hadolint`, `shellcheck`, `gitleaks`, `terraform fmt` so local commits catch what CI would catch.
- **Dependabot** for base image and npm dependency updates.
- **Test coverage threshold** — fail CI below 80% so coverage cannot regress silently.

## AI Usage Note

AI tools were used to draft boilerplate (Dockerfile scaffolding, Terraform resource skeletons, Kubernetes manifests, Grafana provisioning YAML) and to review the README structure. Every line was reviewed and adapted to this project, and every design decision in the Design Decisions section is one I can defend and explain in detail. Where AI drafts conflicted with the assessment requirements (for example, an early Dockerfile used a nonexistent base image), the conflict was identified and corrected during local testing.



## Repository Layout

```
.
├── .github/
│   └── workflows/
│       ├── pr.yml
│       └── release.yml
├── src/
│   ├── app.js
│   ├── config.js
│   ├── logger.js
│   ├── metrics.js
│   └── server.js
├── __tests__/
│   └── app.test.js
├── terraform/
│   ├── backend.tf
│   ├── main.tf
│   ├── variables.tf
│   ├── outputs.tf
│   ├── userdata.sh.tpl
│   ├── staging.tfvars
│   ├── production.tfvars
│   └── tests/plan.tftest.hcl
├── k8s/
│   ├── deployment.yaml
│   ├── service.yaml
│   ├── ingress.yaml
│   ├── configmap.yaml
│   ├── secret.yaml.example
│   ├── hpa.yaml
│   └── kustomization.yaml
├── monitoring/
│   ├── docker-compose.monitoring.yml
│   ├── prometheus/{prometheus.yml,rules.yml}
│   ├── loki/loki.yml
│   ├── alloy/config.alloy
│   └── grafana/
│       ├── provisioning/datasources/datasource.yml
│       └── dashboards/{application,host,containers}.json
├── scripts/system_health.sh
├── systemd/{devops-health.service,devops-health.timer}
├── docs/
│   ├── CI_SECRETS.md
│   └── evidence/dashboards/dashboard.png
├── Dockerfile
├── .dockerignore
├── docker-compose.yml
├── package.json
└── README.md
```