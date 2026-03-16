# 🚀 Project 2: GitOps Pipeline with ArgoCD

> **DevOps Project Series** | Stack: Jenkins + Gitea + ArgoCD + Kubernetes + Harbor

---

## 📌 Project Overview

This project implements a **full GitOps continuous delivery pipeline** using ArgoCD as the deployment engine, integrated with Jenkins (CI) and Gitea (source control). The Git repository becomes the **single source of truth** for all Kubernetes deployments.

### 🎯 Core Principle
> *"If it's not in Git, it doesn't exist in the cluster."*

---

## 🏗️ High-Level Architecture

```
Developer → Gitea (Code) → Jenkins (CI: Build + Test + Push)
                                        ↓
                               Harbor Registry (Image)
                                        ↓
                          Jenkins updates GitOps Repo (image tag)
                                        ↓
                          ArgoCD detects Git change
                                        ↓
                          ArgoCD syncs to Kubernetes Cluster
                                        ↓
                          Pods updated → Prometheus → Grafana
```

---

## 📁 Repository Structure

```
gitops-argocd-project/
├── README.md
├── docs/
│   ├── 01-tools-overview.md
│   ├── 02-architecture-deep-dive.md
│   ├── 03-installation-guide.md
│   ├── 04-jenkins-integration.md
│   ├── 05-environment-promotion.md
│   └── 06-troubleshooting.md
├── manifests/
│   ├── base/demo-app/
│   ├── overlays/{dev,staging,prod}/
│   └── apps/{dev,staging,prod}/
├── jenkins/Jenkinsfile
└── scripts/
    ├── install-argocd.sh
    ├── join-repo.sh
    └── promote.sh
```

---

## 🛠️ Tech Stack

| Tool | Role |
|------|------|
| ArgoCD | GitOps CD engine |
| Kubernetes | Container orchestration |
| Kustomize | Manifest templating |
| Jenkins | CI pipeline |
| Gitea | Source + GitOps repo |
| Harbor | Container registry |
| Vault | Secrets management |
| Prometheus + Grafana | Monitoring |

---

## 📚 Documentation Index

| Doc | Description |
|-----|-------------|
| [Tools Overview](docs/01-tools-overview.md) | Deep dive into every tool used |
| [Architecture](docs/02-architecture-deep-dive.md) | System design & flow diagrams |
| [Installation Guide](docs/03-installation-guide.md) | Full step-by-step setup |
| [Jenkins Integration](docs/04-jenkins-integration.md) | CI pipeline configuration |
| [Environment Promotion](docs/05-environment-promotion.md) | Dev → Staging → Prod workflow |
| [Troubleshooting](docs/06-troubleshooting.md) | Fix common issues |

---

## 📝 Resume Bullet Point

> *"Implemented a GitOps delivery pipeline using ArgoCD integrated with Gitea and Jenkins, enabling automated multi-environment deployments with self-healing, drift detection, and one-click rollbacks across dev, staging, and production Kubernetes environments."*
