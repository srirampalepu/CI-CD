# 🏗️ Architecture Deep Dive

---

## 1. Overall System Architecture

```
┌──────────────────────────────────────────────────────────────────────┐
│                        QMaaS Tech Infrastructure                     │
│                                                                      │
│  ┌─────────────┐     ┌─────────────┐     ┌─────────────────────┐   │
│  │   Developer  │     │    Gitea     │     │      Jenkins        │   │
│  │  Workstation │────►│ 10.10.10.116│────►│   (CI Server)       │   │
│  └─────────────┘     └─────────────┘     └──────────┬──────────┘   │
│                              ▲                       │               │
│                              │ update image tag      │ docker push   │
│                              │                       ▼               │
│                       ┌──────┴──────┐     ┌─────────────────────┐   │
│                       │ GitOps Repo │     │ harbor.qmaastech.com│   │
│                       │  (Gitea)    │     │  Container Registry  │   │
│                       └──────┬──────┘     └─────────────────────┘   │
│                              │                                        │
│                              │ watches (3min poll)                    │
│                              ▼                                        │
│                       ┌─────────────┐                                │
│                       │   ArgoCD    │                                │
│                       │  namespace  │                                │
│                       └──────┬──────┘                                │
│                              │ kubectl apply                          │
│              ┌───────────────┼───────────────┐                      │
│              ▼               ▼               ▼                      │
│        ┌──────────┐   ┌──────────┐   ┌──────────┐                  │
│        │  dev ns  │   │staging ns│   │  prod ns │                  │
│        └──────────┘   └──────────┘   └──────────┘                  │
│              │               │               │                      │
│              └───────────────┴───────────────┘                      │
│                              │ metrics                               │
│                              ▼                                        │
│                  ┌────────────────────────┐                         │
│                  │  Prometheus + Grafana  │                         │
│                  │    10.10.10.x          │                         │
│                  └────────────────────────┘                         │
│                                                                      │
│  ┌─────────────────────────────────────────────────────────────┐    │
│  │               Kubernetes Cluster                            │    │
│  │  Master1 (10.10.10.x)   Master2 (10.10.10.x)              │    │
│  │  Worker1  Worker2  Worker3  Worker4                         │    │
│  └─────────────────────────────────────────────────────────────┘    │
└──────────────────────────────────────────────────────────────────────┘
```

---

## 2. GitOps Flow (Step by Step)

### Step 1: Developer Commits Code
```
Developer → git push → Gitea (qmaas/demo-app repo)
```

### Step 2: Jenkins CI Triggered (via Webhook)
```
Gitea webhook → Jenkins
Jenkins executes Jenkinsfile:
  1. Checkout source code
  2. Run tests (mvn test)
  3. Build JAR (mvn package)
  4. Build Docker image
  5. Push to harbor.qmaastech.com
  6. Update GitOps repo (image tag)
```

### Step 3: Jenkins Updates GitOps Repo
```
Jenkins clones qmaas/gitops-repo
Jenkins edits:  overlays/dev/kustomization.yaml
  → changes:    newTag: dev-build-41
  → to:         newTag: dev-build-42
Jenkins commits and pushes
```

### Step 4: ArgoCD Detects Change
```
ArgoCD polls GitOps repo every 3 minutes
OR
Gitea webhook notifies ArgoCD immediately

ArgoCD sees: Git has dev-build-42, Cluster has dev-build-41
ArgoCD status: OutOfSync
```

### Step 5: ArgoCD Syncs
```
ArgoCD runs: kubectl kustomize overlays/dev | kubectl apply -f -
Kubernetes performs rolling update:
  - New pods started with dev-build-42
  - Old pods terminated after new ones are Ready
  - Zero downtime if readinessProbe configured
```

### Step 6: Verification
```
ArgoCD status: Synced + Healthy
Prometheus: scrapes new pods
Grafana: shows updated deployment
```

---

## 3. Multi-Environment Strategy

```
Git Branch / Tag         ArgoCD App              Kubernetes Namespace
─────────────────────────────────────────────────────────────────────
main branch         →    demo-app-dev      →    namespace: dev
                         (auto-sync)
                         
release/* branch    →    demo-app-staging  →    namespace: staging  
                         (auto-sync)
                         
git tag v*.*.*      →    demo-app-prod     →    namespace: prod
                         (MANUAL sync)
```

### Environment Differences (via Kustomize Overlays)

| Setting | Dev | Staging | Prod |
|---------|-----|---------|------|
| Replicas | 1 | 1 | 3 |
| CPU Request | 100m | 250m | 500m |
| Memory Request | 256Mi | 512Mi | 1Gi |
| Spring Profile | dev | staging | prod |
| Log Level | DEBUG | INFO | WARN |
| Auto-Sync | Yes | Yes | No (manual) |
| Self-Heal | Yes | Yes | Yes |

---

## 4. ArgoCD App of Apps Pattern

```
                    ┌──────────────────┐
                    │    root-app      │  ← One ArgoCD app to rule them all
                    │  (ArgoCD App)    │    Watches: apps/ folder in Git
                    └────────┬─────────┘
                             │ manages
          ┌──────────────────┼──────────────────┐
          ▼                  ▼                  ▼
┌──────────────────┐ ┌──────────────┐ ┌──────────────────┐
│ demo-app-dev     │ │user-svc-dev  │ │  mfe-host-dev    │
│  (ArgoCD App)    │ │ (ArgoCD App) │ │   (ArgoCD App)   │
│  path: overlays/ │ │              │ │                  │
│        dev       │ │              │ │                  │
└──────────────────┘ └──────────────┘ └──────────────────┘
```

**Why App of Apps?**
- Add a new microservice = just add 1 YAML file to `apps/dev/`
- No manual ArgoCD CLI commands needed
- All apps tracked in Git — full audit trail

---

## 5. Secret Management Flow (Vault + ArgoCD)

```
Git Repo (NO secrets stored here — only references)
  overlays/dev/deployment.yaml:
    env:
    - name: DB_PASSWORD
      valueFrom:
        secretKeyRef:
          name: demo-app-secrets    ← K8s Secret
          key: db.password

Vault (actual secrets stored here):
  secret/data/demo-app/dev:
    db.password = "actual-password"

External Secrets Operator (syncs Vault → K8s Secret):
  Watches Vault path
  Creates/updates K8s Secret "demo-app-secrets"
  Rotates automatically when Vault secret changes
```

**Rule: NEVER put actual secret values in the GitOps repo.**

---

## 6. Rollback Strategies

### Strategy 1: Git Revert (Recommended)
```bash
# Revert the image tag update commit
git revert HEAD
git push origin main
# ArgoCD auto-syncs the revert → old image restored
```

### Strategy 2: ArgoCD History Rollback
```bash
# List previous syncs
argocd app history demo-app-prod

# Rollback to specific revision
argocd app rollback demo-app-prod 5
```

### Strategy 3: Manual Tag Update
```bash
# Directly edit the kustomization.yaml
sed -i 's/newTag: v1.5.3/newTag: v1.5.2/' overlays/prod/kustomization.yaml
git commit -am "hotfix: rollback to v1.5.2"
git push
```

---

## 7. Security Considerations

| Area | Implementation |
|------|---------------|
| Registry Access | Robot accounts in Harbor, stored as K8s imagePullSecret |
| GitOps Repo Access | Dedicated CI bot account, least-privilege token |
| ArgoCD RBAC | Devs can sync dev/staging, only DevOps can sync prod |
| Secrets | Never in Git, always in Vault via External Secrets Operator |
| Network | ArgoCD communicates with Gitea over internal network only |
| Image Scanning | Harbor + Trivy scans on every push |
