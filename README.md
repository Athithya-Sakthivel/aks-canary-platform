# Task API Canary Platform

A production-style reference implementation of **progressive delivery on Kubernetes** — canary releases, **automated rollback on validation failure**, full-stack observability, and zero-trust security on Azure.

Two simple apps (**React + Spring Boot**) run on **AKS**, exposed via **Cloudflare Tunnel** with no public IPs on nodes. **Argo Rollouts** drives canary traffic shifting through **Envoy Gateway**, while **k6 (load) and Playwright (UI)** validate every promotion before it reaches stable — if validation fails, the rollout **aborts automatically and reverts to the previous stable SHA**, no manual intervention required.

Built with **Azure DevOps CI/CD**, **OIDC federation** (no long-lived secrets in CI), and **Azure Workload Identity** for runtime secret access via External Secrets Operator → Key Vault.

---

## Table of Contents

- [What This Demonstrates](#what-this-demonstrates)
- [Canary Deployment Lifecycle](#canary-deployment-lifecycle)
- [Architecture](#architecture)
- [Tech Stack](#tech-stack)
- [Security Posture](#security-posture)
- [Repository Layout](#repository-layout)
- [Deployment Guide](#task-api-canary-platform--step-by-step-deployment-guide)
  - [Prerequisites](#prerequisites)
  - [Phase 0 — Local Environment Setup](#phase-0-local-environment-setup)
  - [Phase 1 — Cloud Infrastructure](#phase-1-set-up-all-cloud-infrastructure)
    - [1.1 Cloudflare Tunnel + DNS](#phase-11-set-up-cloudflare-tunnel-for-edge-access-and-dns-docs)
    - [1.2 Azure DevOps Organization](#phase-12-azure-devops-organization-setup-manual-no-api-automation-available)
    - [1.3 Bootstrap (Terraform backend + Azure DevOps)](#phase-13-bootstrap-azure-devops-terraform-remote-backend-and-secrets-docs)
    - [1.4 Main Azure Infrastructure](#phase-14--apply-main-azure-infrastructure-docs)
    - [1.5 Bootstrap Platform Resources in AKS](#phase-15--bootstrap-platform-resources-in-aks)
  - [Phase 2 — Progressive Delivery with Automated Rollback](#phase-2-progressive-delivery-with-automated-rollback)
    - [2.1 Stable Deployments (v1)](#phase-21--trigger-stable-deployments-v1)
    - [2.2 Backend Canary](#phase-22--trigger-backend-canary)
    - [2.3 Frontend Canary](#phase-23--trigger-frontend-canary)
  - [Phase 3 — Simulate Failure & Auto-Rollback](#phase-3--simulate-failure-and-auto-rollback-optional)
  - [Phase 4 — Observability Dashboards](#phase-4-observability-dashboards)
- [Cleanup](#cleanup)

---

![Canary rollout progressing through traffic-shift steps](infra/archive/canary.gif)

---

## What This Demonstrates

| Capability | Implementation |
|-----------|----------------|
| **Progressive delivery** | Argo Rollouts canary with 0% → 10% → 100% traffic shifting |
| **Automated rollback** | Fails fast on bad canary; reverts to previous stable SHA with no manual intervention |
| **Zero-trust CI/CD** | OIDC federation — no long-lived service principal secrets |
| **Zero-trust runtime secrets** | Azure Workload Identity → External Secrets Operator → Kubernetes |
| **Private-by-default networking** | Cloudflare Tunnel ingress, private PostgreSQL endpoint, no public IPs on nodes |
| **Full observability** | Four Azure Monitor Workbooks fed from browser, backend, and cluster telemetry |
| **Reproducible local parity** | Staging environment is supported in local k8s cluster to reduce azure costs |

---

## Canary Deployment Lifecycle

Every canary follows the same safe path. If validation fails at any step, the rollout aborts and the previous stable version continues serving traffic — no manual rollback required.

![alt text](infra/archive/canary_deployment_lifecycle.png)

---

## Architecture

External traffic enters through a Cloudflare Tunnel (outbound-only from the cluster), lands on Envoy Gateway, and is routed to Argo Rollouts-managed stable and canary ReplicaSets. Azure resources — AKS, PostgreSQL, Key Vault, Log Analytics — are provisioned entirely by OpenTofu.

![alt text](infra/archive/system_architecture.png)

---

## Tech Stack

| Layer | Technology |
|-------|------------|
| **Frontend** | React 19, Vite, nginx-unprivileged, Application Insights JS SDK |
| **Backend** | Spring Boot 3.5 (Java 21), Flyway, Micrometer, App Insights Java agent 3.7.9 |
| **Database** | Azure PostgreSQL Flexible Server (private endpoint) |
| **Orchestration** | AKS with Azure CNI Overlay + Cilium dataplane |
| **Ingress** | Cloudflare Tunnel + Envoy Gateway (Gateway API) |
| **Progressive delivery** | Argo Rollouts (Gateway API plugin) + HPA |
| **Secrets** | Azure Key Vault + External Secrets Operator (Workload Identity) |
| **CI/CD** | Azure DevOps Pipelines (OIDC, immutable SHA-tagged images) |
| **IaC** | OpenTofu with AzureRM 5.x |
| **Observability** | Application Insights, Log Analytics, Azure Monitor Workbooks, Burn-Rate Alerts |
| **Testing** | k6 (load), Playwright (UI), Trivy + OpenGrep (security scan) |

---

## Security Posture

| Control | Implementation |
|---------|----------------|
| **Credentialless CI/CD** | OIDC federation — no service principal secrets stored |
| **Credentialless runtime** | Workload Identity Federation for ESO → Key Vault |
| **Private cluster** | AKS API server restricted to `AzureCloud` service tag + engineer allowlist |
| **Private database** | PostgreSQL reachable only through a Private Endpoint |
| **Immutable images** | All deployments reference commit SHAs; mutable tags rejected |
| **Hardened pods** | Non-root users, read-only root filesystems, dropped capabilities |
| **Default-deny networking** | Cilium NetworkPolicies enforce zero-trust pod-to-pod traffic |
| **Least-privilege RBAC** | Separate CI (plan-only) and CD (deploy) identities |

---

## Repository Layout

```
aks-canary-platform/
├── azure-pipelines/        CI/CD pipelines, deploy scripts, k6 + Playwright tests
├── infra/
│   ├── terraform/
│   │   ├── bootstrap/      Azure DevOps project, pipelines, OIDC service connections
│   │   ├── main/           AKS, networking, PostgreSQL, ACR, observability
│   │   └── edge/           Cloudflare Tunnel + DNS
│   └── k8s/                Helm charts: cloudflared, ESO, network policies
├── scripts/
│   ├── aks/                Cluster bootstrap, auth, secret sync helpers
│   └── local/              Kind cluster bootstrap + canary simulation
└── services/
    ├── backend/            Spring Boot API with custom Micrometer metrics
    └── frontend/           React SPA with Application Insights browser SDK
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
export CLOUDFLARE_ACCOUNT_ID=       # Cloudflare dashboard > Account Home > Search and enter "Copy account ID".
export CLOUDFLARE_GLOBAL_API_KEY=   # https://dash.cloudflare.com/profile/api-tokens > API Keys
export CLOUDFLARE_EMAIL=            # example: "athithya651@gmail.com"
export DOMAIN=                      # example: "athithya.site"
bash infra/terraform/edge/run.sh --apply
```

<details>
<summary>▶ Expected outputs</summary>

![alt text](infra/archive/cloudflare_login.png)
---
![alt text](infra/archive/authorize_tunnel.png)
---
![alt text](infra/archive/cloudflare_tf_outputs.png)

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

### PHASE 1.3: Bootstrap Azure DevOps, Terraform remote Backend and secrets. [Docs](infra/terraform/bootstrap/README.md)

This script provisions the Terraform state backend and bootstraps Azure DevOps (project, GitHub service connection, OIDC federation, Key vault, service connections, and security scan pipeline). Upon success, it triggers Terraform CI pipeline and outputs the pipeline URLs. Idempotent.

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

---

![alt text](infra/archive/bootstrap_outputs.png)

</details>

---

### PHASE 1.4 — Apply Main Azure Infrastructure. [Docs](infra/terraform/main/README.md)

> Open the Azure DevOps project page from the bootstrap Terraform outputs. Manually trigger the `aks-canary-platform-terraform-cd` pipeline from the Azure DevOps UI — human approval is required because cloud infrastructure is involved.

**Branch:** `main`

This provisions AKS, PostgreSQL, ACR, VNet, Log Analytics, Application Insights, workbooks, and alerts. 

<details>
<summary>▶ Expected outputs</summary>


![alt text](infra/archive/tf_main_run.png)

---

![alt text](infra/archive/tf_main_outputs.png)

</details>

---

### PHASE 1.5 — Bootstrap Platform Resources in AKS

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

![alt text](infra/archive/user_ip_add.png)

---

![alt text](infra/archive/kube_system_setup.png)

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
git add . && git commit -m "Trigger backend canary" && git push origin main
```

The canary progresses through three steps. If validation fails, the script automatically rolls back to the previous stable image.

1. **0%** — k6 validates the canary pods
2. **10%** — two-minute observation window
3. **100%** — promoted to stable

---

**Wait few minutes for `backend-ci` to complete — it auto-triggers `backend-cd` and then Watch it live:**

```bash
kubectl argo rollouts get rollout backend -n task-api -w
```

<details>
<summary>▶ Expected output</summary>

![alt text](infra/archive/backend_canary_initial.png)

</details>

---

### PHASE 2.3 — Trigger Frontend Canary

```sh
echo "--" >> services/frontend/src/trigger.txt
git add . && git commit -m "Trigger frontend canary" && git push origin main
```

The frontend canary runs **Playwright** and **k6** validation against the canary service before promotion.

**Wait few minutes for `frontend CI` to complete — it auto-triggers `frontend CD`. Watch it live:**

```bash
kubectl argo rollouts get rollout frontend -n task-api -w
```

<details>
<summary>▶ Expected output</summary>

![alt text](infra/archive/frontend_canary_initial.png)
![alt text](infra/archive/frontend_canary_final.png)

</details>

---

## PHASE 3 — Simulate Failure and Auto-Rollback (Optional)

Force a canary failure to demonstrate Argo Rollouts reverting to the previous stable release.

### 1. Build the demo canary image

```bash
ACR="$(tofu -chdir=infra/terraform/main output -raw acr_login_server)"
SHA="$(kubectl get rollout backend -n task-api -o jsonpath='{.spec.template.spec.containers[0].image}' | awk -F: '{print $2}')"

docker build --platform linux/amd64 \
  -t "${ACR}/backend:demo-faulty" services/backend/

az acr login --name "${ACR%%.*}"
docker push "${ACR}/backend:demo-faulty"
```

---

### 2. Inject a fault into the backend Secret

```bash
kubectl patch secret backend-secrets -n task-api --type merge \
  -p '{"stringData":{"DATABASEURL":"jdbc:postgresql://dead-host:5432/taskdb"}}'
```

---

### 3. Deploy the faulty canary

```bash
bash azure-pipelines/scripts/backend-deploy.sh \
  --canary \
  --image "${ACR}/backend:demo-faulty" \
  --qps 5 --p95-threshold 500 --error-threshold 0.01 \
  --duration 15s --observation-duration 10s
```

---

### 4. Watch the auto-rollback to previous stable

```bash
kubectl argo rollouts get rollout backend -n task-api -w
```

Expected sequence: canary fails validation → `on_exit` trap fires → `argo rollouts abort` → previous stable SHA restored → rollout reports `Healthy`.

<details>
<summary>▶ Expected outputs</summary>

![alt text](infra/archive/intentional_error.png)
![alt text](infra/archive/rollback_to_stable.png)

</details>

---

### 5. Restore the Secret and reset the faulty rollout

```bash
kubectl annotate externalsecret backend-secrets -n task-api \
  force-sync="$(date +%s)" --overwrite

kubectl argo rollouts restart backend -n task-api
```

The `force-sync` annotation makes ESO re-read the correct `DATABASEURL` from Key Vault, and the rollout restart propagates it to new pods — returning the cluster to a clean stable state.

---

<details>
<summary>▶ Expected output</summary>

![alt text](infra/archive/latest_revision_final_stable.png)

</details>

---

## PHASE 4: Observability Dashboards

Three telemetry layers feed a single workspace-based Application Insights resource:

```
┌─────────────────────┐  ┌─────────────────────┐  ┌─────────────────────┐
│ Browser (JS SDK)    │  │ Backend (Java agent)│  │ Kubernetes logs     │
│ ───────────────     │  │ ───────────────     │  │ ───────────────     │
│ Page views          │  │ HTTP requests       │  │ AKS control plane   │
│ Fetch / XHR         │  │ JDBC dependencies   │  │ Node metrics        │
│ Browser errors      │  │ Exceptions, metrics │  │ Pod restarts        │
└──────────┬──────────┘  └──────────┬──────────┘  └──────────┬──────────┘
           │                        │                        │
           └────────────┬───────────┴────────────┬───────────┘
                        ▼                        ▼
         ┌───────────────────────────────────────────────────┐
         │      Application Insights + Log Analytics         │
         │ AppRequests · AppDependencies · AppExceptions     │
         │ AppTraces · AppMetrics · AKSControlPlane          │
         │ AzureMetrics · KubePodInventory · PGSQLServerLogs │
         └───────────────────────┬───────────────────────────┘
                                 │
                 ┌───────────────┴───────────────┐
                 ▼                               ▼
     ┌───────────────────────┐       ┌───────────────────────┐
     │ Workbooks             │       │ Burn-Rate Alerts      │
     │ ───────────           │       │ ───────────           │
     │ Application SLO       │       │ Fast: 20× over 5m     │
     │ Infrastructure        │       │ Slow: 5× over 1h      │
     │ Database              │       │ Target: 99.9% SLO     │
     │ Canary Release        │       │                       │
     └───────────────────────┘       └───────────────────────┘
```

| Layer | Instrumentation |
|-------|-----------------|
| **Browser** | Application Insights JS SDK |
| **Backend** | Application Insights Java agent 3.7.9 |
| **Kubernetes** | AKS diagnostic settings + Container Insights |

---

**Access:**

1. Open [Azure Portal](https://portal.azure.com)
2. Go to resource group **`rg-taskapi-stg`**
3. Select a workbook, e.g. **Task API Application SLO**
4. Click **Open Workbook**

<details>
<summary>▶ Expected outputs</summary>

![alt text](infra/archive/app_insights.png)
![alt text](infra/archive/task_api_app_slo_1.png)
![alt text](infra/archive/task_api_app_slo_2.png)
![alt text](infra/archive/alert.png)
</details>

---


## Cleanup

Destroy all infrastructure in reverse order:

```bash
# 1. Cloudflare edge
bash infra/terraform/edge/run.sh --destroy

# 2. Main Azure infrastructure
export TF_BACKEND_AUTH_MODE=cli
bash infra/terraform/main/run.sh --destroy --env staging --yes-delete

# 3. Terraform remote Backend and secrets
bash infra/terraform/bootstrap/bootstrap.sh --delete --force
```

Then manually delete the Azure DevOps organization if no longer needed.

<details>
<summary>▶ Expected output</summary>

![alt text](infra/archive/destroy.png)

</details>

---
