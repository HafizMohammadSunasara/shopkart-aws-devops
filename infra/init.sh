#!/bin/bash
set -eu
export AWS_DEFAULT_REGION=us-east-1
bucket=shopkart-state-$(aws sts get-caller-identity --query Account --output text)-use1
aws s3api head-bucket --bucket "$bucket" 2>/dev/null || aws s3api create-bucket --bucket "$bucket"
aws s3api put-bucket-versioning --bucket "$bucket" --versioning-configuration Status=Enabled
terraform init -backend-config="bucket=$bucket" -backend-config=key=demo/terraform.tfstate -backend-config=region=us-east-1 -backend-config=use_lockfile=true
terraform validate
