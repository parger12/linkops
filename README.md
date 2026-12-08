# linkops

[![CI](https://github.com/parger12/linkops/actions/workflows/ci.yml/badge.svg)](https://github.com/parger12/linkops/actions/workflows/ci.yml)

A small URL shortener used as a vehicle for a **production-style DevOps platform**:
containerised services, a CI pipeline with tests, security scanning and SBOM/provenance-attested images,
a Kubernetes cluster provisioned with Terraform, GitOps delivery with Argo CD,
and metrics, logs and alerts with Prometheus, Grafana and Loki.

Everything runs locally on a laptop: one `make cluster-up` and you have a 3-node cluster
with dev and prod environments that deploy themselves from this repository.

## Architecture

```mermaid
flowchart LR
  user((User)) -->|HTTP| traefik[Traefik ingress]
  traefik --> api[api<br/>FastAPI]
  api -->|links| pg[(Postgres<br/>CloudNativePG)]
  api -->|cache + click events| redis[(Redis stream)]
  redis --> worker[worker]
  worker -->|aggregate clicks| pg

  subgraph monitoring
    prom[Prometheus] --> grafana[Grafana]
    loki[Loki] --> grafana
    alloy[Alloy] --> loki
  end
  prom -.scrape /metrics.-> api & worker
  alloy -.pod logs.-> api & worker
```

| Component | What it does |
|---|---|
| `apps/api` | FastAPI service: `POST /api/links` creates a short code, `GET /{code}` redirects (Redis-cached) and publishes a click event, `GET /api/links/{code}` returns stats. Exposes `/healthz`, `/readyz`, `/metrics`. |
| `apps/worker` | Consumes click events from a Redis stream (consumer group, at-least-once), aggregates them in batches into Postgres. Exposes metrics on `:9100`. |
| `charts/linkops` | Helm chart: Deployments with hardened security contexts, HPA + PDB, CloudNativePG `Cluster`, Redis, Ingress, default-deny NetworkPolicies, ServiceMonitors, PrometheusRule alerts, Grafana dashboard, `helm test` smoke pod. |
| `infra/terraform` | kind cluster (1 control plane + 2 workers) and platform add-ons: Traefik, metrics-server, CloudNativePG operator, kube-prometheus-stack, Loki, Alloy, Argo CD + root app. |
| `gitops/` | What Argo CD deploys: an `ApplicationSet` producing `linkops-dev` and `linkops-prod`, plus per-environment values. |
| `.github/workflows/ci.yml` | Lint → test → build → scan → push → e2e → promote. |

## Delivery flow

```mermaid
flowchart LR
  push[git push main] --> ci[CI: lint, tests,<br/>build, Trivy, e2e]
  ci -->|push image sha-…| ghcr[(GHCR)]
  ci -->|commit image.tag| devvals[gitops/envs/dev]
  tag[git tag v1.2.3] --> ci2[CI] -->|commit image.tag| prodvals[gitops/envs/prod]
  devvals & prodvals --> argo[Argo CD] -->|sync| k8s[(kind cluster)]
```

CI never has cluster credentials. It only commits a new image tag to `gitops/envs/<env>/values.yaml`;
Argo CD notices the change and rolls it out (automated sync, prune and self-heal).

- **push to `main`** → images tagged `sha-<commit>` and `latest` → deployed to **dev**
- **tag `vX.Y.Z`** → images tagged `X.Y.Z` / `X.Y` → deployed to **prod**
- **rollback** → `git revert` the promotion commit

### CI pipeline

| Job | Steps |
|---|---|
| Lint | ShellCheck, Hadolint |
| Validate IaC | `terraform fmt`/`validate`, `helm lint --strict`, kubeconform on the chart rendered for each env and on `gitops/` (CRD schemas included) |
| Test, build & scan | ruff + pytest in a Docker `test` stage, runtime image build, Trivy scan (SARIF → GitHub Security, fails on fixable CRITICAL), push to GHCR with SBOM and provenance |
| End-to-end | `docker compose up` + `scripts/smoke-test.sh` (create link → redirect ×3 → worker counted 3 clicks) |
| Promote | bump `image.tag` in `gitops/envs/dev` (main) or `gitops/envs/prod` (tags) |

All third-party actions are pinned to commit SHAs.

## Quick start

Requirements: Docker, Terraform ≥ 1.9, Helm, kubectl, make.

### Local stack (docker compose)

```bash
make up       # api on :8000, worker metrics on :9100
make smoke    # end-to-end check
make test     # lint + unit tests, same as CI
make down
```

```bash
curl -s -X POST localhost:8000/api/links -H 'Content-Type: application/json' \
     -d '{"url":"https://example.com"}'
# {"code":"aB3dE9x","short_url":"http://localhost:8000/aB3dE9x","url":"https://example.com/"}
```

### Single VM (Oracle Cloud or any Ubuntu host)

`deploy/oracle/install.sh` installs Docker, clones the repo to `/opt/linkops`, writes `/opt/linkops/.env`
(public `BASE_URL`, random Postgres password, worker metrics bound to localhost), opens the port in iptables
and runs the compose stack as the `linkops` systemd service, so it comes back after a reboot.

```bash
ssh ubuntu@<vm-ip> 'curl -fsSL https://raw.githubusercontent.com/parger12/linkops/main/deploy/oracle/install.sh | bash'
```

Re-run the same command to update to the latest `main`. Also allow ingress TCP 80 in the VCN security list.
Useful commands on the VM: `systemctl status linkops`, `cd /opt/linkops && sudo docker compose logs -f`.

### Kubernetes (kind + Argo CD)

```bash
make cluster-up       # ~5–10 min on first run
make status           # Argo CD apps + pods
make argocd-password  # login: admin
make cluster-down
```

`*.localtest.me` resolves to `127.0.0.1`, so no `/etc/hosts` edits are needed:

| URL | |
|---|---|
| http://dev.linkops.localtest.me:8080 | app, dev |
| http://linkops.localtest.me:8080 | app, prod |
| http://argocd.localtest.me:8080 | Argo CD (`admin` / `make argocd-password`) |
| http://grafana.localtest.me:8080 | Grafana (`admin` / `linkops`) → dashboard *linkops (linkops-dev)* |
| http://prometheus.localtest.me:8080 | Prometheus → Alerts |

`make deploy-sandbox TAG=<tag>` installs a throwaway copy into `linkops-sandbox` directly with Helm,
outside GitOps, and runs `helm test` and the smoke test against it.

## Observability

- **Metrics**: request rate / status / latency histograms per route, links created, redirects,
  worker throughput, batch errors and stream backlog. Scraped through ServiceMonitors.
- **Logs**: services log JSON; Alloy tails every pod and ships to Loki with `namespace`, `app`
  and `level` labels. Example query: `{namespace="linkops-dev", app="api", level="ERROR"}`.
- **Dashboard**: shipped with the chart as a ConfigMap and loaded by the Grafana sidecar,
  one per environment. It shows RED metrics, the worker and live logs on one screen.
- **Alerts** (`PrometheusRule`): API down, 5xx ratio > 5 %, p95 redirect latency > 250 ms,
  click backlog > 1000, worker flush errors.

## Security

- Non-root, read-only root filesystem, all capabilities dropped, `RuntimeDefault` seccomp
- Default-deny NetworkPolicies; each component only accepts traffic from the components that need it
- Database credentials generated by CloudNativePG and mounted from a Secret, never in Git
- Images scanned with Trivy on every build; SBOM and provenance attached
- Minimal `GITHUB_TOKEN` permissions per job

## Troubleshooting

**Logs in Loki contain `failed to create fsnotify watcher: too many open files`.**
kind nodes share the host's inotify limits, and the defaults are too low for a cluster that also streams every pod's logs.
Raise them on the host:

```bash
sudo sysctl fs.inotify.max_user_instances=512 fs.inotify.max_user_watches=524288
printf 'fs.inotify.max_user_instances=512\nfs.inotify.max_user_watches=524288\n' | sudo tee /etc/sysctl.d/99-kind.conf
```

**Cluster is unreachable after a reboot.** The kind node containers are stopped:
`docker start linkops-control-plane linkops-worker linkops-worker2`.

## Repository layout

```
apps/            api and worker services (Dockerfile with test + runtime stages)
charts/linkops/  Helm chart
gitops/          Argo CD ApplicationSet + per-env values (CI writes image tags here)
infra/terraform/ kind cluster + platform add-ons
scripts/         smoke test
deploy/oracle/   single-VM install script + systemd unit
```
