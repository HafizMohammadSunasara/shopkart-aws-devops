#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export AWS_DEFAULT_REGION=us-east-1
account=$(aws sts get-caller-identity --query Account --output text)
bucket=shopkart-state-$account-use1
if ! aws s3api head-bucket --bucket "$bucket" --expected-bucket-owner "$account" 2>/dev/null; then
  aws s3api create-bucket --bucket "$bucket"
fi
aws s3api put-bucket-versioning --bucket "$bucket" --expected-bucket-owner "$account" \
  --versioning-configuration Status=Enabled
terraform init -backend-config="bucket=$bucket" -backend-config=key=eks-lab/terraform.tfstate \
  -backend-config=region=us-east-1 -backend-config=use_lockfile=true
terraform validate
