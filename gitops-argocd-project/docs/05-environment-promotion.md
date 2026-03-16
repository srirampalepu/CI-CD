# 🌍 Environment Promotion Guide

> How to promote applications from Dev → Staging → Production safely.

---

## Promotion Flow

```
Code Commit
    │
    ▼
Dev (auto-deploy within minutes)
    │
    │  QA Testing + Smoke Tests Pass
    ▼
Staging (auto-deploy from release branch)
    │
    │  UAT + Performance Tests Pass
    │  Change approval (Jira/ticket)
    ▼
Production (manual ArgoCD sync)
```

---

## Dev → Staging Promotion

```bash
# 1. Create a release branch from main
git checkout main
git pull origin main
git checkout -b release/v1.5.2

# 2. Push release branch
git push origin release/v1.5.2

# 3. Jenkins detects release/* branch → updates staging overlay
# 4. ArgoCD auto-syncs staging

# To verify staging is running correct version
argocd app get demo-app-staging
kubectl get pods -n staging -o jsonpath='{.items[*].spec.containers[*].image}'
```

---

## Staging → Production Promotion

```bash
# 1. Update production overlay with the tested image tag
cd gitops-repo
git checkout main

# 2. Update prod image tag (use the EXACT tag tested in staging)
sed -i 's|newTag:.*|newTag: v1.5.2|' manifests/overlays/prod/kustomization.yaml

# 3. Commit with proper release note
git add manifests/overlays/prod/kustomization.yaml
git commit -m "release: promote demo-app v1.5.2 to production

Tested in staging for 48 hours.
No critical issues found.
Approved by: <your-name>
Ticket: PROJ-123"

git push origin main

# 4. Manually trigger ArgoCD sync for prod
argocd app sync demo-app-prod

# 5. Monitor rollout
kubectl rollout status deployment/demo-app -n prod
argocd app wait demo-app-prod --health
```

---

## Automated Promotion Script

```bash
#!/bin/bash
# scripts/promote.sh
# Usage: ./promote.sh <source-env> <target-env> <image-tag>
# Example: ./promote.sh staging prod v1.5.2

SOURCE=$1
TARGET=$2
IMAGE_TAG=$3

echo "Promoting ${IMAGE_TAG} from ${SOURCE} to ${TARGET}"

# Update target overlay
sed -i "s|newTag:.*|newTag: ${IMAGE_TAG}|" \
  manifests/overlays/${TARGET}/kustomization.yaml

git add manifests/overlays/${TARGET}/kustomization.yaml
git commit -m "release: promote demo-app ${IMAGE_TAG} to ${TARGET}"
git push origin main

# For prod — require manual sync
if [ "${TARGET}" = "prod" ]; then
  echo ""
  echo "⚠️  Production requires manual sync!"
  echo "Run: argocd app sync demo-app-prod"
  echo ""
else
  echo "✅ ${TARGET} will auto-sync via ArgoCD"
fi
```

---

## Production Deployment Checklist

Before promoting to production, verify:

- [ ] All unit tests passing in Jenkins
- [ ] Integration tests passing in staging
- [ ] No CRITICAL vulnerabilities in Trivy scan
- [ ] Staging has been running the build for >24 hours
- [ ] Metrics look healthy in Grafana (staging)
- [ ] Database migrations tested (if applicable)
- [ ] Rollback plan documented
- [ ] Change ticket approved
- [ ] Team notified of deployment window
- [ ] On-call engineer available during deployment

---

## Monitoring During Deployment

```bash
# Watch pod rollout
watch kubectl get pods -n prod

# Stream application logs
kubectl logs -f deployment/demo-app -n prod

# Check HTTP error rate in Grafana
# Dashboard: Application Health → HTTP 5xx Rate

# ArgoCD deployment status
argocd app get demo-app-prod --refresh
```

---

## Rollback Procedure

If production deployment fails:

```bash
# Option 1: Git revert (RECOMMENDED - creates audit trail)
git revert HEAD
git push origin main
argocd app sync demo-app-prod

# Option 2: ArgoCD rollback (fast)
argocd app history demo-app-prod
argocd app rollback demo-app-prod <previous-revision>

# Option 3: Manual tag update (emergency)
sed -i 's|newTag: v1.5.2|newTag: v1.5.1|' manifests/overlays/prod/kustomization.yaml
git commit -am "hotfix: emergency rollback to v1.5.1"
git push origin main
argocd app sync demo-app-prod
```
