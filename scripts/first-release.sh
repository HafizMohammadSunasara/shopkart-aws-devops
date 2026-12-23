#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export AWS_DEFAULT_REGION=us-east-1
tag=${1:?Supply the IMAGE_TAG from the first Jenkins build}
[[ $tag =~ ^[a-f0-9]{12}-[0-9]+-[0-9]+$ ]]
tf() { terraform -chdir=infra output -raw "$1"; }
repo=$(tf repo)
aws eks update-kubeconfig --name "$(tf cluster)" --alias shopkart-ops
digest=$(aws ecr describe-images --repository-name "${repo##*/}" --image-ids imageTag="$tag" \
  --query 'imageDetails[0].imageDigest' --output text)
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]
kubectl -n shopkart get secret shopkart-runtime -o name
sed -e "s|__DBHOST__|$(tf db_host)|g" -e "s|__VIEWER__|$(tf viewer)|g" \
  -e "s|__IMAGE__|$repo@$digest|g" -e "s|__TAG__|$tag|g" k8s/app.yaml | kubectl apply -f -
kubectl -n shopkart rollout status deploy/shopkart --timeout=5m
kubectl -n shopkart get pods,svc,hpa,pdb,ingress -o wide
