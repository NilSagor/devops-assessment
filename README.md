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
- `loki.process` with `stage.json` to extract `level` and `path`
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
| `application.json` | Request rate (`sum(rate(http_requests_total[5m]))`), error rate (5xx ratio), latency p50/p95/p99 (`histogram_quantile`), **Loki logs panel filtered to `{level="error"}`** |
| `host.json` | CPU, memory, disk, network from Node Exporter |
| `containers.json` | Per-container CPU and memory usage vs. configured limit from cAdvisor (`container_memory_usage_bytes / container_spec_memory_limit_bytes`) |

Data sources are also provisioned from
`monitoring/grafana/provisioning/datasources/datasources.yml` — no manual UI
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