# 🔧 Troubleshooting Guide

---

## ArgoCD Issues

### App stuck in "Progressing" state

```bash
# Check why pods aren't starting
kubectl describe deployment demo-app -n dev
kubectl get events -n dev --sort-by='.lastTimestamp'

# Common causes:
# 1. Image pull error (Harbor credentials)
kubectl get pods -n dev
kubectl describe pod <pod-name> -n dev | grep -A 10 "Events:"

# Fix: Check imagePullSecret is created
kubectl get secret harbor-pull-secret -n dev

# 2. Resource limits too low
kubectl top pods -n dev
kubectl describe node | grep -A 5 "Allocated resources"
```

### App shows "OutOfSync" but nothing changed

```bash
# Check what's different
argocd app diff demo-app-dev

# Force refresh
argocd app get demo-app-dev --refresh

# If it's a known false positive, hard refresh
argocd app get demo-app-dev --hard-refresh
```

### ArgoCD can't reach Gitea repo

```bash
# Test connectivity from ArgoCD repo server
kubectl exec -n argocd \
  deployment/argocd-repo-server \
  -- curl -v http://10.10.10.116/qmaas/gitops-repo.git/info/refs?service=git-upload-pack

# Re-register the repo
argocd repo rm http://10.10.10.116/qmaas/gitops-repo
argocd repo add http://10.10.10.116/qmaas/gitops-repo \
  --username gitea-user \
  --password gitea-token \
  --insecure-skip-server-verification
```

---

## Kustomize Issues

### "no matches for kind" error

```bash
# Verify kustomize output is valid
kubectl kustomize manifests/overlays/dev

# Apply with verbose output
kubectl apply -k manifests/overlays/dev --dry-run=client
```

### Image tag not updating

```bash
# Verify sed is replacing correctly
grep "newTag" manifests/overlays/dev/kustomization.yaml

# Check the images block name matches exactly
# kustomization.yaml images.name must match deployment.yaml image name exactly
```

---

## Jenkins Issues

### Git push to GitOps repo fails

```bash
# Test credentials manually
git clone http://jenkins-bot:token@10.10.10.116/qmaas/gitops-repo.git /tmp/test-clone

# Check if CI bot has write access in Gitea
# Gitea → gitops-repo → Settings → Collaborators → Verify jenkins-bot is listed
```

### Docker push to Harbor fails

```bash
# Test harbor login manually
docker login harbor.qmaastech.com -u "robot$jenkins" -p <token>

# Check robot account is not expired
# Harbor UI → Project → Robot Accounts → Check expiry date
```

---

## Kubernetes Issues

### Pods in CrashLoopBackOff

```bash
# Get crash reason
kubectl logs <pod-name> -n dev --previous

# Check resource limits
kubectl describe pod <pod-name> -n dev | grep -A 5 "Limits:"
```

### PVC Pending (if using persistent storage)

```bash
kubectl describe pvc <pvc-name> -n dev
# Check StorageClass exists
kubectl get storageclass
```

---

## Quick Health Check Script

```bash
#!/bin/bash
# scripts/health-check.sh
echo "=== ArgoCD Apps ==="
argocd app list

echo ""
echo "=== Kubernetes Pods (dev) ==="
kubectl get pods -n dev

echo ""
echo "=== Kubernetes Pods (prod) ==="
kubectl get pods -n prod

echo ""
echo "=== Recent Events ==="
kubectl get events -n dev --sort-by='.lastTimestamp' | tail -10
```

---

## Common Error Reference

| Error | Cause | Fix |
|-------|-------|-----|
| `ImagePullBackOff` | Can't pull from Harbor | Check imagePullSecret, robot account |
| `OOMKilled` | Memory limit too low | Increase memory limit in overlay |
| `CrashLoopBackOff` | App crashing on start | Check app logs with `--previous` |
| `Pending (Unschedulable)` | No nodes with free resources | Check node capacity |
| `OutOfSync` (ArgoCD) | Git differs from cluster | Run `argocd app sync` |
| `ComparisonError` (ArgoCD) | Can't reach Git repo | Check Gitea connectivity |
| `403 Forbidden` (Harbor) | Wrong robot account | Check Harbor project membership |
