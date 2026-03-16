#!/bin/bash
# Usage: ./promote.sh <source-env> <target-env> <image-tag>
SOURCE=$1
TARGET=$2
IMAGE_TAG=$3

if [ -z "$SOURCE" ] || [ -z "$TARGET" ] || [ -z "$IMAGE_TAG" ]; then
  echo "Usage: ./promote.sh <source-env> <target-env> <image-tag>"
  echo "Example: ./promote.sh staging prod v1.5.2"
  exit 1
fi

echo "Promoting ${IMAGE_TAG} from ${SOURCE} to ${TARGET}..."
sed -i "s|newTag:.*|newTag: ${IMAGE_TAG}|" manifests/overlays/${TARGET}/kustomization.yaml
git add manifests/overlays/${TARGET}/kustomization.yaml
git commit -m "release: promote demo-app ${IMAGE_TAG} to ${TARGET}"
git push origin main

if [ "${TARGET}" = "prod" ]; then
  echo "⚠️  Run manually: argocd app sync demo-app-prod"
else
  echo "✅ ArgoCD will auto-sync ${TARGET} shortly."
fi
