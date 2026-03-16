#!/bin/bash
set -e

echo "Installing ArgoCD..."
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl wait --for=condition=Ready pods --all -n argocd --timeout=300s

# Expose via NodePort
kubectl apply -f - << SVCEOF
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
SVCEOF

PASSWORD=$(kubectl get secret argocd-initial-admin-secret -n argocd -o jsonpath="{.data.password}" | base64 -d)
echo ""
echo "✅ ArgoCD installed successfully!"
echo "UI:       https://$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[0].address}'):30443"
echo "Username: admin"
echo "Password: ${PASSWORD}"
