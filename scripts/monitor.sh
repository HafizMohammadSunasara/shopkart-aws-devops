#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../infra"
export AWS_DEFAULT_REGION=us-east-1
alb=$(aws elbv2 describe-load-balancers --names shopkart-eks-web \
  --query 'LoadBalancers[0].LoadBalancerArn' --output text)
arn=$(aws elbv2 describe-target-groups --load-balancer-arn "$alb" \
  --query 'TargetGroups[0].TargetGroupArn' --output text)
[[ $arn == *:targetgroup/* ]]
jq -n --arg suffix "${arn##*:}" '{enable_alb_metrics:true,web_target_suffix:$suffix}' > alb.auto.tfvars.json
terraform plan -out=monitor.plan
