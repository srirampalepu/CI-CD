# 🛠️ Tools Overview — Complete Reference

> Every tool used in this GitOps project explained in depth: what it is, why we use it, how it works, and key concepts.

---

## Table of Contents

1. [ArgoCD](#1-argocd)
2. [Kustomize](#2-kustomize)
3. [Kubernetes](#3-kubernetes)
4. [Jenkins](#4-jenkins)
5. [Gitea](#5-gitea)
6. [Harbor Container Registry](#6-harbor-container-registry)
7. [HashiCorp Vault](#7-hashicorp-vault)
8. [Prometheus](#8-prometheus)
9. [Grafana](#9-grafana)
10. [Docker](#10-docker)

---

## 1. ArgoCD

### What Is It?
ArgoCD is a **declarative, GitOps continuous delivery tool for Kubernetes**. It watches a Git repository and automatically synchronizes the desired state (what's in Git) with the actual state (what's running in Kubernetes).

### Why We Use It
- Eliminates manual `kubectl apply` commands
- Every deployment is traceable to a Git commit
- Self-healing: if someone manually changes the cluster, ArgoCD reverts it
- Built-in rollback using Git history
- Visual UI showing sync status of all apps

### How It Works

```
Git Repo (desired state)
        ↓  (ArgoCD polls every 3 min OR webhook)
ArgoCD compares Git ↔ Cluster
        ↓
If DIFF detected → sync (apply changes)
If NO DIFF       → do nothing (InSync)
If manual change → revert (selfHeal=true)
```

### ArgoCD Internal Components

| Component | Role |
|-----------|------|
| **API Server** | gRPC/REST API, handles UI/CLI requests |
| **Repository Server** | Clones Git repo, generates manifests (Kustomize/Helm) |
| **Application Controller** | Compares desired vs actual state, triggers sync |
| **Dex** | OIDC identity provider (SSO integration) |
| **Redis** | Caches repo state |

### Key Concepts

#### Application
An ArgoCD `Application` is a CRD (Custom Resource Definition) that defines:
- **Source**: Where is the Git repo + path?
- **Destination**: Which cluster + namespace?
- **Sync Policy**: Auto or manual? Self-heal?

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: my-app
  namespace: argocd
spec:
  source:
    repoURL: https://github.com/org/gitops-repo
    targetRevision: main
    path: overlays/dev
  destination:
    server: https://kubernetes.default.svc
    namespace: dev
  syncPolicy:
    automated:
      prune: true      # Delete resources removed from Git
      selfHeal: true   # Revert manual cluster changes
```

#### Sync Status
| Status | Meaning |
|--------|---------|
| **Synced** | Cluster matches Git exactly |
| **OutOfSync** | Cluster differs from Git |
| **Progressing** | Sync in progress |
| **Degraded** | App is unhealthy (pods crashing) |
| **Unknown** | Can't determine status |

#### App of Apps Pattern
One "root" ArgoCD Application manages all other Applications. Adding a new service = just add a YAML file to the `apps/` folder in Git.

```
root-app (ArgoCD App)
    ├── payment-service-dev (ArgoCD App)
    ├── user-service-dev (ArgoCD App)
    ├── mfe-host-dev (ArgoCD App)
    └── ...
```

#### Prune vs Self-Heal
- **Prune**: If you delete a file from Git, ArgoCD deletes the resource from the cluster
- **Self-Heal**: If someone manually `kubectl edit`s something, ArgoCD reverts it

### ArgoCD CLI Commands

```bash
# Login
argocd login <server>:<port> --username admin --password <pass> --insecure

# List all apps
argocd app list

# Check app status
argocd app get payment-service-dev

# Manually sync
argocd app sync payment-service-dev

# View diff (what will change)
argocd app diff payment-service-dev

# Rollback to previous version
argocd app history payment-service-prod
argocd app rollback payment-service-prod <revision-id>

# Force delete stuck app
argocd app delete payment-service-dev --cascade
```

### ArgoCD Sync Waves (Advanced)
Control the order resources are created during sync:
```yaml
metadata:
  annotations:
    argocd.argoproj.io/sync-wave: "1"   # Lower number = created first
```
Useful for: ConfigMaps before Deployments, DB migrations before app.

---

## 2. Kustomize

### What Is It?
Kustomize is a **Kubernetes-native configuration management tool** that lets you customize raw YAML manifests without templating (unlike Helm). It uses a **base + overlays** pattern.

### Why We Use It
- No templating language to learn (it's just YAML)
- Built into `kubectl` (no extra install needed)
- Perfect for environment-specific overrides (dev vs prod)
- ArgoCD has native Kustomize support

### What We Are Using It For
In this project, we use Kustomize to keep one shared base manifest and apply environment-specific overlays for dev, staging, and prod. This makes promoting configuration changes safe, traceable, and easy to audit.

### How It Works

```
base/
  deployment.yaml        ← Shared base manifest
  service.yaml
  kustomization.yaml     ← Declares which files belong to base

overlays/
  dev/
    kustomization.yaml   ← Inherits base, applies dev-specific patches
  prod/
    kustomization.yaml   ← Inherits base, applies prod-specific patches
```

### Base kustomization.yaml

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - deployment.yaml
  - service.yaml
  - configmap.yaml
```

### Overlay kustomization.yaml (Dev)

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: dev

# Which base to extend
bases:
  - ../../base/demo-app

# Change the image tag
images:
  - name: harbor.qmaastech.com/qmaas/demo-app
    newTag: dev-build-42       # Jenkins updates this line

# Patch specific fields
patches:
  - patch: |-
      - op: replace
        path: /spec/replicas
        value: 1
    target:
      kind: Deployment
      name: demo-app
```

### Kustomize Key Operations

| Operation | What It Does |
|-----------|-------------|
| `images` | Override image tags without editing deployment.yaml |
| `patches` (JSON6902) | Modify specific fields using JSON Patch operations |
| `patchesStrategicMerge` | Merge partial YAML into base resources |
| `namePrefix/nameSuffix` | Add prefix/suffix to all resource names |
| `commonLabels` | Add labels to all resources |
| `configMapGenerator` | Generate ConfigMaps from files or literals |
| `secretGenerator` | Generate Secrets (base64 encoded) |

### Test Kustomize Output Locally

```bash
# Preview what manifests will be generated
kubectl kustomize overlays/dev

# Apply directly
kubectl apply -k overlays/dev

# Diff against live cluster
kubectl diff -k overlays/prod
```

---

## 3. Kubernetes

### What Is It?
Kubernetes (K8s) is an open-source **container orchestration platform** that automates deploying, scaling, and managing containerized applications.

### Key Resources Used in This Project

#### Deployment
Manages a set of identical pods. Handles rolling updates and rollbacks.
```yaml
apiVersion: apps/v1
kind: Deployment
spec:
  replicas: 3
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1         # Extra pods during update
      maxUnavailable: 0   # Never take pods down before new ones are ready
```

#### Service
Exposes pods on a stable network address. Pods come and go; Service IP is permanent.
```yaml
apiVersion: v1
kind: Service
spec:
  type: ClusterIP    # Internal only
  selector:
    app: demo-app    # Routes to pods with this label
  ports:
  - port: 80
    targetPort: 8080
```

#### ConfigMap
Store non-secret configuration. Mounted as env vars or files into pods.
```yaml
apiVersion: v1
kind: ConfigMap
data:
  SPRING_PROFILES_ACTIVE: "dev"
  LOG_LEVEL: "INFO"
```

#### Namespace
Logical isolation between environments.
```bash
kubectl create namespace dev
kubectl create namespace staging
kubectl create namespace prod
```

#### Resource Requests & Limits
```yaml
resources:
  requests:            # Minimum guaranteed resources
    cpu: "250m"        # 250 millicores = 0.25 vCPU
    memory: "512Mi"
  limits:              # Maximum allowed
    cpu: "500m"
    memory: "1Gi"
```

### RBAC (Role-Based Access Control)
Controls who can do what in the cluster.

```yaml
# Role — defines permissions
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  namespace: dev
rules:
- apiGroups: ["apps"]
  resources: ["deployments"]
  verbs: ["get", "list", "watch"]

# RoleBinding — assigns role to a user/group
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
subjects:
- kind: User
  name: developer1
roleRef:
  kind: Role
  name: dev-viewer
```

### Health Probes
ArgoCD uses these to determine if your app is healthy:

```yaml
livenessProbe:
  httpGet:
    path: /actuator/health/liveness
    port: 8080
  initialDelaySeconds: 30
  periodSeconds: 10

readinessProbe:
  httpGet:
    path: /actuator/health/readiness
    port: 8080
  initialDelaySeconds: 20
  periodSeconds: 5
```

---

## 4. Jenkins

### What Is It?
Jenkins is an open-source **CI (Continuous Integration) automation server**. In this project, Jenkins handles the **CI side** — building, testing, and pushing Docker images — then triggers the GitOps flow by updating the image tag in the GitOps repo.

### Role in This Project

```
Jenkins Pipeline Stages:
1. Checkout      → Pull source code from Gitea
2. Build         → mvn clean package (Spring Boot) or npm build (Angular MFE)
3. Docker Build  → docker build -t harbor.qmaastech.com/...
4. Docker Push   → docker push to Harbor
5. Update GitOps → Update image tag in GitOps repo → git commit + push
```

### Jenkinsfile Structure (Declarative)

```groovy
pipeline {
  agent { docker { image 'maven:3.9-eclipse-temurin-17' } }

  environment {
    HARBOR_URL  = 'harbor.qmaastech.com'
    IMAGE_NAME  = 'qmaas/demo-app'
    GITOPS_REPO = 'http://10.10.10.116/qmaas/gitops-repo.git'
  }

  stages {
    stage('Build')        { steps { sh 'mvn clean package -DskipTests' } }
    stage('Docker Build') { steps { sh 'docker build -t ${HARBOR_URL}/${IMAGE_NAME}:${BUILD_NUMBER} .' } }
    stage('Docker Push')  { steps { withCredentials([...]) { sh 'docker push ...' } } }
    stage('Update GitOps'){ steps { sh './scripts/update-gitops.sh ${BUILD_NUMBER}' } }
  }
}
```

### Key Jenkins Concepts

| Concept | Description |
|---------|-------------|
| **Pipeline** | Defined in Jenkinsfile, stored in Git |
| **Stage** | A logical phase of the pipeline |
| **Step** | A single action within a stage |
| **Agent** | Where the pipeline runs (Docker container, node) |
| **Credentials** | Securely stored secrets (Harbor password, Git token) |
| **Webhook** | Gitea notifies Jenkins on push → auto trigger |
| **Stash/Unstash** | Pass build artifacts between stages/agents |

### Jenkins → GitOps Integration Script

```bash
#!/bin/bash
# scripts/update-gitops.sh
IMAGE_TAG=$1
GITOPS_DIR="gitops-temp"

git clone http://${GIT_USER}:${GIT_PASS}@10.10.10.116/qmaas/gitops-repo.git ${GITOPS_DIR}
cd ${GITOPS_DIR}

# Update image tag in dev overlay
sed -i "s|newTag:.*|newTag: ${IMAGE_TAG}|" overlays/dev/kustomization.yaml

git config user.email "jenkins@qmaastech.com"
git config user.name "Jenkins CI"
git add overlays/dev/kustomization.yaml
git commit -m "ci: update demo-app image to ${IMAGE_TAG} [skip ci]"
git push origin main

cd ..
rm -rf ${GITOPS_DIR}
```

> **[skip ci]** in the commit message prevents Jenkins from triggering a new build on this commit.

---

## 5. Gitea

### What Is It?
Gitea is a **self-hosted Git service** — like GitHub but running on your own server. In this project it serves two purposes:
1. **Source Code Repository** — application code that Jenkins builds
2. **GitOps Repository** — Kubernetes manifests that ArgoCD watches

### Why Self-Hosted?
- Data stays in your private network
- No dependency on external services
- Free — no per-user cost
- Full API access for automation

### Two Repo Strategy

```
Repo 1: qmaas/demo-app          (Source code)
  └── src/main/java/...
  └── Dockerfile
  └── Jenkinsfile                ← CI pipeline definition

Repo 2: qmaas/gitops-repo       (GitOps manifests)
  └── manifests/
  └── overlays/
  └── apps/
      ← Only ArgoCD and Jenkins CI bot write to this repo
      ← Developers should NOT push directly here
```

### Gitea Webhooks
Configure Gitea to notify Jenkins on every push:
```
Gitea Repo → Settings → Webhooks → Add Webhook
URL: http://jenkins-server:8080/gitea-webhook/post
Secret: <webhook-secret>
Events: Push events
```

### Access Tokens for CI
```
Gitea → User Settings → Applications → Generate Token
Name: jenkins-ci-token
Permissions: repository:write
```

Use this token in Jenkins credentials (not your personal password).

---

## 6. Harbor Container Registry

### What Is It?
Harbor is an **open-source cloud-native container registry** that stores, signs, and scans container images. It's the private Docker registry for the project.

### Why Harbor Over Docker Hub?
- Images stay in your private network
- Built-in vulnerability scanning (Trivy integration)
- Image signing for supply chain security
- RBAC — control who can push/pull which images
- Replication to other registries

### Key Harbor Concepts

| Concept | Description |
|---------|-------------|
| **Project** | Namespace for images (e.g., `qmaas`) |
| **Repository** | Collection of image versions (e.g., `qmaas/demo-app`) |
| **Tag** | Version identifier (e.g., `:1.2.3`, `:dev-build-42`) |
| **Robot Account** | Service account for CI/CD (Jenkins uses this) |
| **Replication** | Mirror images to another registry |
| **Retention Policy** | Auto-delete old images |

### Image Naming Convention

```
harbor.qmaastech.com / qmaas / demo-app : dev-build-42
        ↑                ↑          ↑            ↑
   Registry URL      Project    Repository     Tag
```

### Tag Strategy in This Project

| Environment | Tag Format | Example |
|-------------|-----------|---------|
| Dev | `dev-<build-number>` | `dev-build-142` |
| Staging | `staging-<build-number>` | `staging-build-142` |
| Production | Semantic version | `v1.5.2` |

### Docker Commands with Harbor

```bash
# Login
docker login harbor.qmaastech.com -u robot$jenkins -p <robot-token>

# Build and tag
docker build -t harbor.qmaastech.com/qmaas/demo-app:dev-build-42 .

# Push
docker push harbor.qmaastech.com/qmaas/demo-app:dev-build-42

# Pull
docker pull harbor.qmaastech.com/qmaas/demo-app:dev-build-42
```

### Kubernetes Pull Secret for Harbor

```bash
kubectl create secret docker-registry harbor-pull-secret \
  --docker-server=harbor.qmaastech.com \
  --docker-username=robot\$k8s-puller \
  --docker-password=<robot-token> \
  --namespace=dev
```

Reference in pod spec:
```yaml
spec:
  imagePullSecrets:
  - name: harbor-pull-secret
```

---

## 7. HashiCorp Vault

### What Is It?
Vault is a **secrets management tool** that centrally stores, accesses, and distributes secrets (passwords, tokens, certificates, API keys). In this project it provides secrets to Spring Boot apps running in Kubernetes.

### Why Not Kubernetes Secrets Directly?
| Feature | K8s Secrets | Vault |
|---------|-------------|-------|
| Encryption at rest | Optional (manual) | Always encrypted |
| Access audit log | No | Yes — every access logged |
| Secret rotation | Manual | Automated |
| Dynamic secrets | No | Yes (DB passwords that auto-expire) |
| Fine-grained access | Limited | Full ACL policies |

### Vault in This Project

```
Vault Server: 10.10.10.54:8200

Secret Paths:
  secret/data/demo-app/dev        ← Dev environment secrets
  secret/data/demo-app/staging    ← Staging secrets
  secret/data/demo-app/prod       ← Prod secrets
```

### How Spring Boot Gets Secrets

```
Pod starts
  ↓
Vault Agent Sidecar (injected by Vault Agent Injector)
  ↓
Sidecar authenticates to Vault using K8s Service Account
  ↓
Vault validates the Service Account token
  ↓
Vault returns secrets → written to shared volume
  ↓
Spring Boot reads secrets from files OR env vars
```

### Vault ACL Policy (Wildcard for Spring Profiles)

```hcl
# demo-app-policy.hcl
path "secret/data/demo-app/*" {
  capabilities = ["read"]
}
# Wildcard needed because Spring Cloud Vault appends profile name
# e.g., secret/data/demo-app/dev, secret/data/demo-app/dev_k8s
```

### Key Vault Commands

```bash
# Unseal Vault
vault operator unseal <unseal-key>

# Write a secret
vault kv put secret/demo-app/dev \
  db.password="mysecretpassword" \
  api.key="my-api-key-123"

# Read a secret
vault kv get secret/demo-app/dev

# Enable Kubernetes auth
vault auth enable kubernetes

# Create policy
vault policy write demo-app-policy demo-app-policy.hcl
```

---

## 8. Prometheus

### What Is It?
Prometheus is an **open-source monitoring and alerting system** that collects metrics from your applications and infrastructure by scraping HTTP endpoints.

### What It Monitors in This Project

| Metric Source | What It Tells You |
|---------------|------------------|
| Spring Boot Actuator | JVM heap, GC, HTTP request rate, error rate |
| Kubernetes kube-state-metrics | Pod status, deployment health, restart count |
| Node Exporter | CPU, memory, disk, network per node |
| ArgoCD metrics | Sync status, sync duration, app health |

### ArgoCD Metrics Endpoint

ArgoCD exposes Prometheus metrics at:
```
http://argocd-metrics.argocd.svc:8082/metrics
http://argocd-server-metrics.argocd.svc:8083/metrics
http://argocd-repo-server.argocd.svc:8084/metrics
```

Add to `prometheus.yml`:
```yaml
scrape_configs:
  - job_name: 'argocd'
    static_configs:
      - targets:
        - 'argocd-metrics.argocd.svc:8082'
        - 'argocd-server-metrics.argocd.svc:8083'
    metrics_path: /metrics
```

### Key ArgoCD Metrics

| Metric | Description |
|--------|-------------|
| `argocd_app_info` | App metadata (name, namespace, health status) |
| `argocd_app_sync_total` | Total number of syncs |
| `argocd_app_health_status` | Health: Healthy/Degraded/Missing |
| `argocd_app_sync_status` | Sync: Synced/OutOfSync |

---

## 9. Grafana

### What Is It?
Grafana is an **open-source visualization and analytics platform** that reads from Prometheus and displays beautiful dashboards with charts, alerts, and drill-downs.

### Dashboards for This Project

#### GitOps Operations Dashboard
- App sync status (all environments)
- Last sync time per app
- Failed sync count
- Apps Out-of-Sync alert

#### Deployment Frequency Dashboard
- Deployments per day/week
- Deploy lead time (commit → live)
- Failed deployment rate

#### Application Health Dashboard
- Pod restart count
- HTTP 5xx error rate
- JVM heap usage
- DB connection pool usage

### Sample Grafana Query (ArgoCD App Health)

```promql
# Count apps by health status
count(argocd_app_info{health_status="Healthy"}) by (namespace)

# Apps that are OutOfSync
argocd_app_info{sync_status="OutOfSync"}

# Deployment frequency (syncs per hour)
increase(argocd_app_sync_total[1h])
```

---

## 10. Docker

### What Is It?
Docker is a **container platform** that packages applications and their dependencies into portable container images. Jenkins builds these images; Harbor stores them; Kubernetes runs them.

### Docker in This Project

```
Source Code + Dockerfile
        ↓ (Jenkins: docker build)
Container Image
        ↓ (Jenkins: docker push)
Harbor Registry
        ↓ (Kubernetes: imagePull)
Running Pod
```

### Spring Boot Dockerfile (Optimized for Layer Caching)

```dockerfile
# Stage 1: Build
FROM maven:3.9-eclipse-temurin-17 AS builder
WORKDIR /app
# Copy pom.xml FIRST (so dependency layer is cached separately)
COPY pom.xml .
RUN mvn dependency:go-offline -B
# Now copy source (this layer rebuilds on code changes only)
COPY src ./src
RUN mvn clean package -DskipTests

# Stage 2: Runtime (minimal image)
FROM eclipse-temurin:17-jre-alpine
WORKDIR /app
COPY --from=builder /app/target/*.jar app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]
```

### Why Layer Caching Matters
```
Layer 1: FROM eclipse-temurin   → Never changes (cached forever)
Layer 2: COPY pom.xml           → Only changes when deps change
Layer 3: RUN mvn dependency:... → Cached if pom.xml unchanged
Layer 4: COPY src ./src         → Changes on every code commit
Layer 5: RUN mvn package        → Only rebuilds changed layers

Result: 8 min build → 45 sec build (deps layer cached)
```

### Docker Multi-Stage Build Benefits

| Without Multi-Stage | With Multi-Stage |
|--------------------|-----------------|
| 650MB image (includes Maven, JDK) | 180MB image (JRE only) |
| Build tools in production | Clean runtime only |
| Security vulnerabilities | Minimal attack surface |

---

## 🔄 How All Tools Connect Together

```
┌─────────┐  push code   ┌─────────┐  webhook   ┌─────────┐
│Developer│ ──────────►  │  Gitea  │ ─────────► │ Jenkins │
└─────────┘              │(src repo)│            │  (CI)   │
                         └─────────┘            └────┬────┘
                                                      │
                                          build image │ push image
                                                      ▼
                         ┌─────────┐            ┌─────────┐
                         │  Gitea  │ ◄────────── │ Harbor  │
                         │(gitops  │ update tag  │(Registry)│
                         │  repo)  │             └─────────┘
                         └────┬────┘
                              │ watches (poll/webhook)
                              ▼
                         ┌─────────┐  syncs     ┌─────────┐
                         │ ArgoCD  │ ──────────► │   K8s   │
                         │         │             │ Cluster │
                         └─────────┘             └────┬────┘
                                                      │
                              ┌───────────────────────┤
                              │                       │
                         ┌────▼────┐           ┌──────▼──────┐
                         │  Vault  │           │ Prometheus  │
                         │(Secrets)│           │  + Grafana  │
                         └─────────┘           └─────────────┘
```

---

*Last Updated: 2025 | Project: GitOps with ArgoCD*
