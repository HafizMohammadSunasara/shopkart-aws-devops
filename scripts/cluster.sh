#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export AWS_DEFAULT_REGION=us-east-1
tf() { terraform -chdir=infra output -raw "$1"; }
cluster=$(tf cluster)
aws eks update-kubeconfig --name "$cluster" --alias shopkart-ops
kubectl wait --for=condition=Ready nodes --all --timeout=5m
kubectl get nodes -L topology.kubernetes.io/zone
kubectl apply -f k8s/access.yaml
helm repo add eks https://aws.github.io/eks-charts --force-update
helm repo update eks
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --version 3.6.3 -n kube-system --wait --timeout 6m \
  --set clusterName="$cluster" --set region=us-east-1 --set vpcId="$(tf vpc)" \
  --set serviceAccount.create=true --set serviceAccount.name=aws-load-balancer-controller
kubectl -n kube-system rollout status deployment/aws-load-balancer-controller --timeout=120s
kubectl -n kube-system rollout status deployment/metrics-server --timeout=120s
printf 'export REPO=%s\nexport CLUSTER=%s\n' "$(tf repo)" "$cluster"
