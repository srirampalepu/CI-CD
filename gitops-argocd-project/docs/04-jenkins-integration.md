# 🔧 Jenkins CI Integration

> How Jenkins handles the CI side and feeds into the GitOps workflow.

---

## CI vs CD Split

```
Jenkins (CI)                    ArgoCD (CD)
────────────────────            ────────────────────
✅ Build source code            ✅ Watch Git for changes
✅ Run unit tests               ✅ Compare Git vs Cluster
✅ Build Docker image           ✅ Apply Kubernetes manifests
✅ Scan image (Trivy)           ✅ Health monitoring
✅ Push to Harbor               ✅ Self-healing / rollback
✅ Update GitOps repo           ✅ Sync status + history
❌ Deploy to Kubernetes         ❌ Build code
```

Jenkins hands off to ArgoCD by **updating the image tag in the GitOps repo**. It never runs `kubectl` directly.

---

## Complete Jenkinsfile

```groovy
pipeline {

  agent none  // Per-stage agents

  environment {
    HARBOR_URL     = 'harbor.qmaastech.com'
    HARBOR_PROJECT = 'qmaas'
    APP_NAME       = 'demo-app'
    GITOPS_REPO    = 'http://10.10.10.116/qmaas/gitops-repo.git'
    GITOPS_BRANCH  = 'main'
  }

  stages {

    // ─────────────────────────────────────────────
    // STAGE 1: Checkout
    // ─────────────────────────────────────────────
    stage('Checkout') {
      agent { label 'master' }
      steps {
        checkout scm
        script {
          // Generate a clean image tag
          env.GIT_SHORT_SHA = sh(
            script: 'git rev-parse --short HEAD',
            returnStdout: true
          ).trim()
          env.IMAGE_TAG = "${env.GIT_BRANCH}-build-${env.BUILD_NUMBER}-${env.GIT_SHORT_SHA}"
          env.FULL_IMAGE = "${HARBOR_URL}/${HARBOR_PROJECT}/${APP_NAME}:${env.IMAGE_TAG}"
        }
        echo "Building image: ${env.FULL_IMAGE}"
      }
    }

    // ─────────────────────────────────────────────
    // STAGE 2: Build & Test
    // ─────────────────────────────────────────────
    stage('Build & Test') {
      agent {
        docker {
          image 'maven:3.9-eclipse-temurin-17-alpine'
          args '-v $HOME/.m2:/root/.m2'  // Cache Maven deps
        }
      }
      steps {
        sh 'mvn clean package -B'
        stash name: 'jar-artifact', includes: 'target/*.jar'
      }
      post {
        always {
          junit 'target/surefire-reports/*.xml'
        }
      }
    }

    // ─────────────────────────────────────────────
    // STAGE 3: Build Docker Image
    // ─────────────────────────────────────────────
    stage('Build Docker Image') {
      agent { label 'master' }
      steps {
        unstash 'jar-artifact'
        sh "docker build -t ${env.FULL_IMAGE} ."
      }
    }

    // ─────────────────────────────────────────────
    // STAGE 4: Image Security Scan
    // ─────────────────────────────────────────────
    stage('Security Scan') {
      agent { label 'master' }
      steps {
        sh """
          docker run --rm \
            -v /var/run/docker.sock:/var/run/docker.sock \
            aquasec/trivy image \
            --exit-code 0 \
            --severity HIGH,CRITICAL \
            --format table \
            ${env.FULL_IMAGE}
        """
      }
    }

    // ─────────────────────────────────────────────
    // STAGE 5: Push to Harbor
    // ─────────────────────────────────────────────
    stage('Push to Harbor') {
      agent { label 'master' }
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'harbor-robot-credentials',
          usernameVariable: 'HARBOR_USER',
          passwordVariable: 'HARBOR_PASS'
        )]) {
          sh """
            echo "$HARBOR_PASS" | docker login ${HARBOR_URL} -u "$HARBOR_USER" --password-stdin
            docker push ${env.FULL_IMAGE}
            docker logout ${HARBOR_URL}
          """
        }
      }
    }

    // ─────────────────────────────────────────────
    // STAGE 6: Update GitOps Repo (KEY STAGE)
    // ─────────────────────────────────────────────
    stage('Update GitOps Repo') {
      agent { label 'master' }
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'gitea-ci-bot-credentials',
          usernameVariable: 'GIT_USER',
          passwordVariable: 'GIT_PASS'
        )]) {
          sh """
            # Clone GitOps repo
            rm -rf gitops-temp
            git clone http://${GIT_USER}:${GIT_PASS}@10.10.10.116/qmaas/gitops-repo.git gitops-temp
            cd gitops-temp

            # Determine which overlay to update based on branch
            if [ "${env.GIT_BRANCH}" = "main" ]; then
              OVERLAY="dev"
            elif echo "${env.GIT_BRANCH}" | grep -q "^release/"; then
              OVERLAY="staging"
            else
              echo "Branch ${env.GIT_BRANCH} — no auto-deploy configured"
              exit 0
            fi

            # Update the image tag
            sed -i "s|newTag:.*|newTag: ${env.IMAGE_TAG}|" manifests/overlays/\${OVERLAY}/kustomization.yaml

            # Configure git
            git config user.email "jenkins@qmaastech.com"
            git config user.name "Jenkins CI Bot"

            # Commit and push
            git add manifests/overlays/\${OVERLAY}/kustomization.yaml
            git commit -m "ci: update ${APP_NAME} to ${env.IMAGE_TAG} in \${OVERLAY} [skip ci]"
            git push origin ${GITOPS_BRANCH}

            cd ..
            rm -rf gitops-temp
          """
        }
      }
    }

  }

  post {
    success {
      echo "✅ Pipeline succeeded! ArgoCD will deploy ${env.IMAGE_TAG} shortly."
    }
    failure {
      echo "❌ Pipeline failed. Check logs above."
    }
    always {
      sh "docker rmi ${env.FULL_IMAGE} || true"  // Cleanup local image
    }
  }

}
```

---

## Jenkins Credentials Setup

Configure these in Jenkins → Manage Jenkins → Credentials:

| ID | Type | Description |
|----|------|-------------|
| `harbor-robot-credentials` | Username/Password | Harbor robot account |
| `gitea-ci-bot-credentials` | Username/Password | Gitea CI bot token |
| `vault-approle-credentials` | Secret text | Vault AppRole Secret ID |

---

## GitOps Update Script (Standalone)

```bash
#!/bin/bash
# scripts/update-gitops-image.sh
# Usage: ./update-gitops-image.sh <image-tag> <overlay>

set -e

IMAGE_TAG=$1
OVERLAY=${2:-dev}
GITOPS_REPO="http://${GIT_USER}:${GIT_PASS}@10.10.10.116/qmaas/gitops-repo.git"
WORK_DIR="gitops-update-$$"

echo "Updating ${OVERLAY} overlay with tag: ${IMAGE_TAG}"

# Clone
git clone "${GITOPS_REPO}" "${WORK_DIR}"
cd "${WORK_DIR}"

# Update image tag
sed -i "s|newTag:.*|newTag: ${IMAGE_TAG}|" \
  manifests/overlays/${OVERLAY}/kustomization.yaml

# Verify the change
echo "Updated kustomization.yaml:"
grep "newTag" manifests/overlays/${OVERLAY}/kustomization.yaml

# Commit and push
git config user.email "jenkins@qmaastech.com"
git config user.name "Jenkins CI Bot"
git add .
git commit -m "ci: update demo-app to ${IMAGE_TAG} in ${OVERLAY} [skip ci]"
git push origin main

# Cleanup
cd ..
rm -rf "${WORK_DIR}"

echo "GitOps repo updated. ArgoCD will sync within 3 minutes."
```

---

## Webhook Configuration (Gitea → Jenkins)

### In Gitea
```
Repository → Settings → Webhooks → Add Webhook → Gitea

Payload URL: http://jenkins-server:8080/gitea-webhook/post
Content-Type: application/json
Secret: <your-webhook-secret>
Events: ✅ Push Events, ✅ Pull Request Events
Active: ✅
```

### In Jenkins
Install **Gitea plugin** then:
```
Pipeline Job → Build Triggers → ✅ Build when a change is pushed to Gitea
```

---

## Branch-to-Environment Mapping

| Git Branch | Triggers | Updates Overlay | ArgoCD Sync |
|-----------|----------|----------------|-------------|
| `main` | Any push | `overlays/dev` | Auto |
| `release/*` | Any push | `overlays/staging` | Auto |
| Git tag `v*.*.*` | Manual | `overlays/prod` | Manual |
| `feature/*` | PR only | None | N/A |

---

## Rollback via Jenkins (Optional)

Add a parameterized pipeline for manual rollbacks:

```groovy
// Rollback Jenkinsfile
pipeline {
  agent any
  parameters {
    string(name: 'ROLLBACK_TAG', description: 'Image tag to rollback to')
    choice(name: 'ENVIRONMENT', choices: ['dev', 'staging', 'prod'])
  }
  stages {
    stage('Rollback') {
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'gitea-ci-bot-credentials',
          usernameVariable: 'GIT_USER',
          passwordVariable: 'GIT_PASS'
        )]) {
          sh """
            bash scripts/update-gitops-image.sh \
              ${params.ROLLBACK_TAG} \
              ${params.ENVIRONMENT}
          """
        }
      }
    }
  }
}
```
