#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../infra"
export AWS_DEFAULT_REGION=us-east-1
: "${VIEWER_IP:?Your browser public IPv4}"
: "${CONTROLLER_IP:?Public IPv4 used by Jenkins}"
: "${ALERT_EMAIL:?Your email}"
: "${CONTROLLER_ROLE:=ShopKartController}"
aws sts get-caller-identity
aws iam get-role --role-name "$CONTROLLER_ROLE" --query Role.Arn
for addon in metrics-server eks-pod-identity-agent amazon-cloudwatch-observability; do
  version=$(aws eks describe-addon-versions --addon-name "$addon" --kubernetes-version 1.35 \
    --query 'addons[0].addonVersions[0].addonVersion' --output text)
  echo "$addon: $version"
  [[ "$version" != None && -n "$version" ]]
done
admin=$(curl -fsS https://checkip.amazonaws.com)
echo "CloudShell egress: $admin"
for ip in "$admin" "$VIEWER_IP" "$CONTROLLER_IP"; do
  python3 -c 'import ipaddress,sys; assert ipaddress.IPv4Address(sys.argv[1]).is_global' "$ip"
done
umask 077
jq -n --arg v "$VIEWER_IP/32" --arg a "$admin/32" --arg c "$CONTROLLER_IP/32" \
  --arg email "$ALERT_EMAIL" --arg role "$CONTROLLER_ROLE" \
  '{email:$email,viewer_cidr:$v,api_cidrs:[$a,$c],controller_role:$role}' > access.auto.tfvars.json
base=https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller
curl -fsSL "$base/v3.6.3/docs/install/iam_policy.json" -o lbc-policy.json
jq -e '.Statement | length > 0' lbc-policy.json >/dev/null
echo "Review infra/access.auto.tfvars.json and infra/lbc-policy.json before init."
