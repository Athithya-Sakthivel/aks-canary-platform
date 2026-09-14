# Task API Canary Platform

A production-style, end-to-end platform demonstrating **progressive delivery (canary deployments)** on Azure Kubernetes Service with full **observability**, **GitOps-driven CI/CD**, and **zero-trust secret management**.

The system deploys a React frontend and Spring Boot backend on AKS, routes external traffic through a Cloudflare Tunnel (no public IPs on nodes), and uses Argo Rollouts with Envoy Gateway to perform canary releases with automated validation and rollback.

---
# Canary deployment lifecycle of a service

![alt text](infra/archive/canary_deployment_lifecycle.png)

---

# Architecture

![alt text](infra/archive/system_architecture.png)

---

# Tech Stack

| Layer                   | Technology                                                                     |
| ----------------------- | ------------------------------------------------------------------------------ |
| Frontend                | React 19, Vite, nginx-unprivileged, Application Insights browser SDK           |
| Backend                 | Spring Boot 3.5 (Java 21), Flyway, Micrometer, App Insights Java agent         |
| Database                | Azure Database for PostgreSQL Flexible Server (private endpoint)               |
| Container Orchestration | AKS with Azure CNI Overlay + Cilium dataplane                                  |
| Ingress                 | Cloudflare Tunnel + Envoy Gateway (Gateway API)                                |
| Progressive Delivery    | Argo Rollouts (Gateway API plugin) + HPA                                       |
| Secrets                 | Azure Key Vault + External Secrets Operator (Workload Identity)                |
| CI/CD                   | Azure DevOps Pipelines (OIDC, SHA-tagged images)                               |
| IaC                     | OpenTofu (Terraform-compatible) with AzureRM 5.x                               |
| Observability           | Application Insights, Log Analytics, Azure Monitor Workbooks, Burn-Rate Alerts |
| Testing                 | Playwright (UI), k6 (load), Trivy & OpenGrep (security scan)                   |

---

## Repository Structure

```sh
aks-canary-platform/
├── azure-pipelines/           # CI/CD pipelines + deploy scripts + tests
│   ├── ci/                    # ci-backend, ci-frontend, ci-terraform, security scan
│   ├── cd/                    # cd-backend, cd-frontend, cd-terraform
│   ├── scripts/               # backend-deploy.sh, frontend-deploy.sh, trivy_report.py
│   └── tests/                 # k6 load tests, Playwright UI tests
├── infra/
│   ├── terraform/
│   │   ├── bootstrap/         # Azure DevOps project, pipelines, service connections
│   │   ├── main/              # AKS, networking, PostgreSQL, ACR, observability
│   │   └── edge/              # Cloudflare Tunnel + DNS
│   └── k8s/
│       ├── cloudflared/       # Cloudflared Helm chart
│       ├── externalsecrets/   # ESO ClusterSecretStore + ExternalSecrets
│       ├── cilium/            # NetworkPolicies (kind parity)
│       └── generated/         # Rollouts, services, configmaps (from deploy scripts)
├── scripts/
│   ├── aks/                   # cluster_bootstrap, auth, force-sync-secrets
│   └── local/                 # staging kind cluster bootstrap + canary simulation
└── services/
    ├── backend/               # Spring Boot (Java 21) + custom metrics
    └── frontend/              # React 19 + Application Insights browser SDK
```

---

# Task API Canary Platform – Step-by-Step Deployment Guide

## Prerequisites

1. **Docker installed and running _without_ sudo access. Non root required for devcontainer stability. Run `sudo usermod -aG docker $USER && newgrp docker` if not already**
2. **Visual Studio Code with the Dev Containers extension installed (for a deterministic environment): [devcontainers](https://code.visualstudio.com/docs/devcontainers/containers)**
3. **An Azure subscription(Temporary resources, free tier or azure for students is sufficient)** with permissions to create:
   - **Azure Kubernetes Service (AKS)** (Compute cluster)
   - **Azure Monitor** (Application Insights & Log Analytics Workspace)
   - **Azure Storage Account** (Terraform State Backend + ACR)
   - **Key Vault** (Secrets Management)
   - **Identity & Access** (Microsoft Entra ID, SAMI, Workload Identity Federation, RBAC)
   - **Azure PostgreSQL for flexible server** (Postgres database for the application)
   - **Azure DevOps Organization** (CI/CD Orchestration)
4. **A Cloudflare account with a registered domain, with permissions to manage DNS records and create Cloudflare Tunnels (cloudflared)**

---

### PHASE 0: Local Environment Setup

#### 0.1 — Clone and open in Dev Container

```sh
cd $HOME && rm -rf aks-canary-platform
git clone https://github.com/Athithya-Sakthivel/aks-canary-platform.git
cd aks-canary-platform
code .
```

In VS Code: `Ctrl+Shift+P` → **Dev Containers: Rebuild Container Without Cache**

> First-time build takes **5-15 minutes depending on network speed**. You may create a [github codespace](https://docs.github.com/en/codespaces/developing-in-a-codespace/creating-a-codespace-for-a-repository#about-creating-a-codespace-for-a-repository) instead if network is slow

#### 0.2 — Configure Git and GitHub CLI

```sh
git config --global user.name "Your Name"
git config --global user.email you@example.com
gh auth login
```

Choose:

- Account: **GitHub.com**
- Protocol: **SSH**
- SSH key: **No** (reuse existing)
- Authentication: **Login with a web browser**

#### 0.3 — Create your private repo

```sh
export REPO_NAME="aks-canary-platform" # or any name
git remote remove origin 2>/dev/null || true
gh repo create "$REPO_NAME" --private >/dev/null 2>&1
REMOTE_URL="https://github.com/$(gh api user | jq -r .login)/$REPO_NAME.git"
git remote add origin "$REMOTE_URL" 2>/dev/null || true
git branch -M main 2>/dev/null || true
git push -u origin main
git pull
git remote -v
echo "[INFO] A private repo '$REPO_NAME' created and pushed. Only visible from your account."
```

#### 0.4 — Log in to Azure and select your subscription id

```bash
az login
```


<details>
<summary>▶ Expected output</summary>

![](infra/archive/azure_login_success.png)

</details>


---

## PHASE 1: Set Up All Cloud Infrastructure

### PHASE 1.1: Set Up Cloudflare Tunnel for Edge Access and DNS. [Docs](infra/terraform/edge/README.md)

Creates DNS records and a Cloudflare Tunnel that securely routes traffic to the cluster — no load balancers or public IPs needed. A Global API Key is required once for simplified automation. The script waits for you to authorize the Cloudflare Tunnel with your domain.

```sh
export CLOUDFLARE_ACCOUNT_ID=   # https://dash.cloudflare.com/profile/api-tokens > API Keys
export CLOUDFLARE_GLOBAL_API_KEY= # Cloudflare dashboard > Account Home > Search and enter "Copy account ID".
export CLOUDFLARE_EMAIL=       # example: "athithya651@gmail.com"
export DOMAIN=                 # example: "athithya.site"
bash infra/terraform/edge/run.sh --apply
```

<details>
<summary>▶ Expected outputs</summary>

![alt text](infra/archive/cloudflare_login.png)
---
![alt text](infra/archive/authorize_tunnel.png)
---
![alt text](infra/archive/cloudflare_tf_outputs.png)
---

</details>

---

### PHASE 1.2: Azure DevOps Organization Setup (Manual, No API Automation Available). 

If you do not already have an Azure DevOps organization, create one via the [official guide](https://learn.microsoft.com/en-in/azure/devops/organizations/accounts/create-organization?view=azure-devops#create-an-organization-1). Automated organization creation is unsupported; all organizations must be created manually through the web portal.

Microsoft recommends using GitHub as the primary repository and source of truth for source code instead of Azure Repos, with Azure DevOps focused on CI/CD orchestration. This guide follows that recommended approach.

<details>
<summary>▶ Expected output</summary>

![alt text](infra/archive/azure_devops_org_creation.png)
</details>

---

### PHASE 1.2: Bootstrap Azure DevOps, Terraform remote Backend and secrets. [Docs](infra/terraform/bootstrap/README.md)

This script provisions the Terraform state backend and bootstraps Azure DevOps (project, GitHub service connection, OIDC federation, Key vault, service connections, and security scan pipeline). Upon success, it trigger Terraform CI pipeline and outputs the pipeline URLs. Idempotent.

This phase provisions Workload Identity Federation (WIF) so the downstream CI/CD pipelines authenticate via OIDC — no stored secrets, no certificates, no rotation. 

```bash
# One time secrets
export TF_VAR_AZDO_ORG_SERVICE_URL="https://dev.azure.com/<organization_name>"
export TF_VAR_AZDO_GITHUB_SERVICE_CONNECTION_PAT="<github-pat>" # Generate at https://github.com/settings/tokens/new

# AZDO variable group entries
export TF_VAR_location=centralindia          # AzureCloud service tags for Azure DevOps and AKS authentication verified available in centralindia
export TF_VAR_alert_email_address=           # example athithya651@gmail.com
export TF_VAR_DOMAIN=                        # example athithya.site
export TF_VAR_owner=                         # give any username for tags

# key vault secrets (non derivables)
export TF_VAR_AZDO_PERSONAL_ACCESS_TOKEN="<azure-devops-pat>"   # Generate at https://dev.azure.com/<organization_name>/_usersSettings/tokens


bash infra/terraform/bootstrap/bootstrap.sh --create
sleep 5
git add . && git commit -m "bootstrap complete" && git push origin main
```

<details>
<summary>▶ Expected outputs</summary>

![alt text](infra/archive/azdo_pat_create.png)

![alt text](infra/archive/bootstrap.png)

![alt text](infra/archive/bootstrap_outputs.png)
</details>

---

### PHASE 1.3 — Apply Main Azure Infrastructure. [Docs](infra/terraform/main/README.md)

> Open the Azure DevOps project page from the bootstrap Terraform outputs. Manually trigger the `aks-canary-platform-terraform-cd` pipeline from the Azure DevOps UI — human approval is required because cloud infrastructure is involved.

**Branch:** `main`

This provisions AKS, PostgreSQL, ACR, VNet, Log Analytics, Application Insights, workbooks, and alerts. 

<details>
<summary>▶ Expected outputs</summary>


![alt text](infra/archive/tf_main_run.png)

![alt text](infra/archive/tf_main_outputs.png)

</details>

---

### PHASE 1.4 — Bootstrap Platform Resources in AKS

Installs the platform layer on the provisioned cluster — Envoy Gateway, Argo Rollouts, External Secrets Operator, and Cloudflared — enabling Gateway API routing, canary deployments, Key Vault secret sync, and outbound-only access. Also adds your IP address to the AKS allowlist.

```sh
bash scripts/aks/cluster_bootstrap.sh

kubectl get pods -A | grep -E 'envoy|argo|external-secrets|cloudflared'
kubectl get gatewayclass eg
kubectl get gateway -n gateway
kubectl get clustersecretstore azure-keyvault
```

<details>
<summary>▶ Expected outputs</summary>

![alt text](infra/archive/user_id_add.png)

![alt text](infra/archive/aks_platform_setup.png)

</details>

---

## PHASE 2: Progressive Delivery with Automated Rollback

### PHASE 2.1 — Trigger Stable Deployments (v1)

Modify both the frontend and backend services to trigger their CI pipelines:

```sh
echo "--" >> services/backend/src/trigger.txt
echo "--" >> services/frontend/src/trigger.txt
git add services && git commit -m "Trigger stable deployments" && git push origin main
```

CI builds the images, pushes them to ACR with a SHA tag, and auto triggers CD pipelines to deploy the stable Rollouts. This deploys a demo application that is accessible at `https://app.<DOMAIN>`.

<details>
<summary>▶ Expected outputs</summary>

![alt text](infra/archive/cd_triggered.png)
![alt text](infra/archive/app_demo.png)

</details>

---


### PHASE 2.2 — Trigger Backend Canary

```sh
echo "--" >> services/backend/src/trigger.txt
git add . && git commit -m "Triggering backend canary" && git push origin main
```

Watch live from the terminal:

```bash
kubectl argo rollouts get rollout backend -n task-api -w
```

The canary progresses through:

1. **0%** → k6 validation against canary pods
2. **10%** → 2-minute observation
3. **100%** → promoted to stable

If validation fails, the script auto-rolls back to the previous stable image.

<details>
<summary>▶ Expected output</summary>

<!-- Insert screenshot: Argo Rollouts canary progression -->

</details>

#### 2.3 — Trigger Frontend Canary

```sh
echo "--" >> services/frontend/src/trigger.txt
git add . && git commit -m "Trigger frontend canary" && git push origin main
```

Watch:

```bash
kubectl argo rollouts get rollout frontend -n task-api -w
```

Frontend canary runs **Playwright** + **k6** validation against the canary service before promotion.

<details>
<summary>▶ Expected output</summary>

<!-- Insert screenshot: frontend canary progression -->

</details>

---

### PHASE 3: Validation

#### 3.1 — Observability Dashboards

Four Azure Monitor Workbooks are deployed automatically by Terraform:

| Workbook            | Focus                                                                            |
| ------------------- | -------------------------------------------------------------------------------- |
| **Application SLO** | Availability, P95 latency, request count, error rate, business metrics, JVM heap |
| **Infrastructure**  | AKS API errors, node CPU/memory/disk, pod restarts                               |
| **Database**        | PostgreSQL connections, CPU, storage                                             |
| **Canary Release**  | Stable vs canary traffic split, error rate, P95 latency, exceptions              |

**Access:**

1. Open [Azure Portal](https://portal.azure.com)
2. Go to resource group **`rg-taskapi-stg`**
3. Select a workbook, e.g. **Task API Canary Release**
4. Click **Open Workbook**

<details>
<summary>▶ Expected output</summary>

<!-- Insert screenshot: workbook dashboards -->

</details>

#### 3.2 — End-to-End User Flow

Open `https://app.<your-domain>` in a browser:

1. Click **Register** → create a new user
2. Log in
3. Create a task
4. Refresh the page — the task should persist

<details>
<summary>▶ Expected output</summary>

<!-- Insert screenshot: working app -->

</details>

---

## Observability

The platform emits telemetry from **three layers** into a single Application Insights resource (workspace-based):

```
Browser (JS SDK)     Backend (Java agent)     Kubernetes (diagnostic logs)
      │                     │                          │
      ▼                     ▼                          ▼
┌─────────────────────────────────────────────────────────┐
│        Application Insights + Log Analytics             │
│  AppRequests · AppDependencies · AppExceptions          │
│  AppTraces · AppMetrics · AKSControlPlane               │
│  AzureMetrics · KubePodInventory · PGSQLServerLogs      │
└─────────────────────────────────────────────────────────┘
      │                                    │
      ▼                                    ▼
  Workbooks                          Burn-Rate Alerts
  (4 dashboards)                     (99.9% SLO)
```

### Key Signals

| Signal                     | Source               | Used by                 |
| -------------------------- | -------------------- | ----------------------- |
| Request volume & latency   | Browser + backend    | Application SLO         |
| Error rate                 | Both                 | Application SLO, Canary |
| Custom business metrics    | `MetricsConfig.java` | Application SLO         |
| Dependency calls           | JDBC + fetch         | Canary                  |
| Exceptions                 | Both                 | Canary                  |
| Node CPU/memory/disk       | AzureMetrics         | Infrastructure          |
| Pod restarts               | KubePodInventory     | Infrastructure          |
| DB connections/CPU/storage | AzureMetrics         | Database                |
| API server errors          | AKSControlPlane      | Infrastructure          |

### SLO and Burn-Rate Alerts

| Parameter        | Value                                |
| ---------------- | ------------------------------------ |
| Availability SLO | 99.9%                                |
| Error budget     | 0.1%                                 |
| Fast burn alert  | 20× (2.0% error over 5 min)          |
| Slow burn alert  | 5× (0.5% error over 1 hour)          |
| Alert target     | Email via Azure Monitor Action Group |

All alerts fire on **burn rate**, not raw thresholds, minimizing false positives while catching real SLO erosion.

---

## Local Development with Kind

You can simulate the entire platform locally (without Azure) using a **kind** cluster. The local setup mirrors the AKS configuration: Cilium + Gateway API + Argo Rollouts + ESO.

```bash
# 1. Bootstrap kind cluster with Cilium, Gateway API, Argo Rollouts, ESO
bash scripts/local/cluster_bootstrap.sh

# 2. Install Helm charts (ESO config, cloudflared, cilium)
bash scripts/local/setup_charts.sh

# 3. Deploy apps + PostgreSQL
bash scripts/local/setup_apps.sh
bash scripts/local/deploy-postgres.sh

# 4. Deploy stable rollouts
bash azure-pipelines/scripts/backend-deploy.sh --stable --stable-tag v1
bash azure-pipelines/scripts/frontend-deploy.sh --stable --stable-tag v1

# 5. Simulate full canary lifecycle with auto-rollback
bash scripts/local/simulate_canary_lifecycle.sh
```

Local canary uses tuned thresholds for single-node kind (QPS=2, P95=20s) to avoid resource contention.

---

## Cleanup

Destroy all infrastructure in reverse order:

```bash
# 1. Cloudflare edge
bash infra/terraform/edge/run.sh --destroy

# 2. Main Azure infrastructure
export TF_BACKEND_AUTH_MODE=cli
bash infra/terraform/main/run.sh --destroy --env staging --yes-delete

# 3. Bootstrap resources + Azure DevOps
bash infra/terraform/bootstrap/bootstrap.sh --delete --force
```

Then manually delete the Azure DevOps organization if no longer needed.

---

## Security Notes

- **No long-lived credentials**: OIDC for Azure DevOps, Workload Identity for ESO → Key Vault.
- **Private AKS**: No public IPs; API server restricted to `AzureCloud` service tag + engineer IPs.
- **Private PostgreSQL**: Only reachable via Private Endpoint.
- **Non-root containers**: All pods run as non-root with read-only root filesystems where supported.
- **Immutable image tags**: Deployments reference commit SHAs, never mutable tags.
- **Network policies**: Cilium NetworkPolicies enforce default-deny within the cluster.

---

## Troubleshooting

| Symptom                           | Likely cause                          | Fix                                                       |
| --------------------------------- | ------------------------------------- | --------------------------------------------------------- |
| `kubectl` timeout to AKS API      | Your IP not in authorized ranges      | Add via `az aks update --api-server-authorized-ip-ranges` |
| Backend `CrashLoopBackOff`        | Wrong DB credentials in Key Vault     | Verify `DatabaseUsername` = `taskuser`                    |
| Canary stuck at `Paused`          | Pause step hit, waiting for promotion | `kubectl argo rollouts promote <rollout> -n task-api`     |
| `UNVERSIONED` in canary dashboard | `AppVersion` not set on pods          | Verify `OTEL_RESOURCE_ATTRIBUTES` env in rollout          |
| `ImagePullBackOff`                | ACR auth missing                      | Verify kubelet identity has `AcrPull` on ACR              |

---
