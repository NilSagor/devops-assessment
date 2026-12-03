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
| 2. CI/CD Pipeline | ⏳ pending |
| 3. Infrastructure as Code | ⏳ pending |
| 4. Kubernetes Deployment | ⏳ pending |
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

## Repository Layout

.
├── src/
│   ├── app.js
│   ├── config.js
│   ├── logger.js
│   ├── metrics.js
│   └── server.js
├── __tests__/
│   └── app.test.js
├── Dockerfile
├── .dockerignore
├── docker-compose.yml
├── package.json
└── README.md

