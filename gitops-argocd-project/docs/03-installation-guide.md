# 📦 Installation Guide — Step by Step

> Complete setup guide for GitOps pipeline on Kubernetes using GitHub Codespaces, kind, or bare-metal.

---

## Prerequisites

| Requirement | Version | Check Command |
|-------------|---------|---------------|
| Kubernetes cluster | v1.28+ | `kubectl version` |
| kubectl | Latest | `kubectl version --client` |
| Helm | v3.x | `helm version` |
| Git | Latest | `git --version` |
| Docker | 20.x+ | `docker --version` |
| ArgoCD CLI | v2.x | `argocd version` |

---

## Option A: Local Setup with kind (Recommended for Learning)

### Step 1: Install kind
```bash
# Linux
curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.22.0/kind-linux-amd64
chmod +x kind && sudo mv kind /usr/local/bin/kind

# Verify
kind --version
```

### Step 2: Create Cluster
```bash
# Create kind cluster with config
cat > kind-config.yaml << EOF
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
- role: control-plane
  kubeadmConfigPatches:
  - |
    kind: InitConfiguration
    nodeRegistration:
      kubeletExtraArgs:
        node-labels: "ingress-ready=true"
  extraPortMappings:
  - containerPort: 30080
    hostPort: 8080
  - containerPort: 30443
    hostPort: 8443
- role: worker
- role: worker
EOF

kind create cluster --name gitops-lab --config kind-config.yaml

# Verify
kubectl get nodes
```

---

## Option B: GitHub Codespaces Setup

```bash
# After opening Codespace, install kind inside it
curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.22.0/kind-linux-amd64
chmod +x kind && sudo mv kind /usr/local/bin/kind

# Install kubectl
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
chmod +x kubectl && sudo mv kubectl /usr/local/bin/

# Create cluster (same as above)
kind create cluster --name gitops-lab
```

---

## Step 3: Install ArgoCD

```bash
# Create namespace
kubectl create namespace argocd

# Install ArgoCD
kubectl apply -n argocd \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

# Wait for pods to be ready
kubectl wait --for=condition=Ready pods --all -n argocd --timeout=300s

# Verify
kubectl get pods -n argocd
```

Expected output:
```
NAME                                                READY   STATUS    RESTARTS
argocd-application-controller-0                     1/1     Running   0
argocd-applicationset-controller-xxx                1/1     Running   0
argocd-dex-server-xxx                               1/1     Running   0
argocd-notifications-controller-xxx                 1/1     Running   0
argocd-redis-xxx                                    1/1     Running   0
argocd-repo-server-xxx                              1/1     Running   0
argocd-server-xxx                                   1/1     Running   0
```

---

## Step 4: Expose ArgoCD UI

```bash
# Apply NodePort service
kubectl apply -f - << EOF
apiVersion: v1
kind: Service
metadata:
  name: argocd-server-nodeport
  namespace: argocd
spec:
  type: NodePort
  selector:
    app.kubernetes.io/name: argocd-server
  ports:
  - name: https
    port: 443
    targetPort: 8080
    nodePort: 30443
EOF

# Get initial admin password
ARGOCD_PASSWORD=$(kubectl get secret argocd-initial-admin-secret \
  -n argocd \
  -o jsonpath="{.data.password}" | base64 -d)
echo "ArgoCD Password: $ARGOCD_PASSWORD"
```

Access: `https://localhost:8443` (kind port-mapped to 8443)

---

## Step 5: Install ArgoCD CLI

```bash
# Linux
curl -sSL -o argocd-linux-amd64 \
  https://github.com/argoproj/argo-cd/releases/latest/download/argocd-linux-amd64
chmod +x argocd-linux-amd64 && sudo mv argocd-linux-amd64 /usr/local/bin/argocd

# Login
argocd login localhost:8443 \
  --username admin \
  --password $ARGOCD_PASSWORD \
  --insecure

# Change admin password
argocd account update-password
```

---

## Step 6: Set Up GitOps Repository

```bash
# Create the GitOps repo structure
mkdir -p gitops-repo/{manifests/{base/demo-app,overlays/{dev,staging,prod}},apps/{dev,staging,prod}}
cd gitops-repo
git init
```

### Create Base Manifests

```bash
# Base deployment
cat > manifests/base/demo-app/deployment.yaml << 'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: demo-app
spec:
  replicas: 1
  selector:
    matchLabels:
      app: demo-app
  template:
    metadata:
      labels:
        app: demo-app
    spec:
      containers:
      - name: demo-app
        image: harbor.qmaastech.com/qmaas/demo-app:latest
        ports:
        - containerPort: 8080
        resources:
          requests:
            cpu: "250m"
            memory: "512Mi"
          limits:
            cpu: "500m"
            memory: "1Gi"
        livenessProbe:
          httpGet:
            path: /actuator/health
            port: 8080
          initialDelaySeconds: 30
          periodSeconds: 10
        readinessProbe:
          httpGet:
            path: /actuator/health/readiness
            port: 8080
          initialDelaySeconds: 20
          periodSeconds: 5
EOF

# Base service
cat > manifests/base/demo-app/service.yaml << 'EOF'
apiVersion: v1
kind: Service
metadata:
  name: demo-app
spec:
  selector:
    app: demo-app
  ports:
  - port: 80
    targetPort: 8080
EOF

# Base kustomization
cat > manifests/base/demo-app/kustomization.yaml << 'EOF'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - deployment.yaml
  - service.yaml
EOF
```

### Create Dev Overlay

```bash
cat > manifests/overlays/dev/kustomization.yaml << 'EOF'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: dev

bases:
  - ../../base/demo-app

images:
  - name: harbor.qmaastech.com/qmaas/demo-app
    newTag: dev-latest

patches:
  - patch: |-
      - op: replace
        path: /spec/replicas
        value: 1
      - op: replace
        path: /spec/template/spec/containers/0/resources/requests/cpu
        value: "100m"
      - op: replace
        path: /spec/template/spec/containers/0/resources/requests/memory
        value: "256Mi"
    target:
      kind: Deployment
      name: demo-app
EOF
```

### Create Prod Overlay

```bash
cat > manifests/overlays/prod/kustomization.yaml << 'EOF'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: prod

bases:
  - ../../base/demo-app

images:
  - name: harbor.qmaastech.com/qmaas/demo-app
    newTag: v1.0.0

patches:
  - patch: |-
      - op: replace
        path: /spec/replicas
        value: 3
    target:
      kind: Deployment
      name: demo-app
EOF
```

---

## Step 7: Create ArgoCD Applications

```bash
# Create namespaces
kubectl create namespace dev
kubectl create namespace staging
kubectl create namespace prod

# Dev app (auto-sync)
cat > apps/dev/demo-app.yaml << 'EOF'
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: demo-app-dev
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/YOUR_USERNAME/gitops-repo
    targetRevision: main
    path: manifests/overlays/dev
  destination:
    server: https://kubernetes.default.svc
    namespace: dev
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
    - CreateNamespace=true
EOF

kubectl apply -f apps/dev/demo-app.yaml

# Prod app (manual sync only)
cat > apps/prod/demo-app.yaml << 'EOF'
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: demo-app-prod
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/YOUR_USERNAME/gitops-repo
    targetRevision: main
    path: manifests/overlays/prod
  destination:
    server: https://kubernetes.default.svc
    namespace: prod
  syncPolicy:
    syncOptions:
    - CreateNamespace=true
EOF

kubectl apply -f apps/prod/demo-app.yaml
```

---

## Step 8: Verify Everything Works

```bash
# Check ArgoCD sees the apps
argocd app list

# Check sync status
argocd app get demo-app-dev

# Watch sync in real-time
kubectl get pods -n dev -w

# Trigger a manual sync (if auto-sync not yet triggered)
argocd app sync demo-app-dev
```

---

## Step 9: Test Self-Healing

```bash
# Manually delete a pod (ArgoCD should recreate it)
kubectl delete pod -n dev -l app=demo-app

# Watch ArgoCD recreate it
kubectl get pods -n dev -w

# Manually edit a deployment (ArgoCD should revert it)
kubectl edit deployment demo-app -n dev
# Change replicas to 5
# ArgoCD will revert it back to 1 (what's in Git) within 3 minutes
```

---

## ✅ Installation Checklist

- [ ] Kubernetes cluster running
- [ ] ArgoCD installed and pods healthy
- [ ] ArgoCD UI accessible
- [ ] ArgoCD CLI installed and logged in
- [ ] GitOps repository created with base + overlays
- [ ] Dev namespace created
- [ ] ArgoCD Application created for dev
- [ ] App showing Synced + Healthy in ArgoCD UI
- [ ] Self-healing tested (delete pod → auto-recreated)
