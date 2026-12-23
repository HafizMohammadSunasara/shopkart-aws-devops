#!/usr/bin/env bash
# Run only as the cluster creator, before handing off to Jenkins.
set -euo pipefail
set +x
cd "$(dirname "$0")/.."
export AWS_DEFAULT_REGION=us-east-1
tf() { terraform -chdir=infra output -raw "$1"; }
aws eks update-kubeconfig --name "$(tf cluster)" --alias shopkart-ops
k() { kubectl --context shopkart-ops -n shopkart "$@"; }
host=$(tf db_host)
name=shopkart-runtime
existing=$(k get secret "$name" --ignore-not-found -o name)
if [[ -z $existing ]]; then
  openssl rand -hex 48 | jq -Rce '{apiVersion:"v1",kind:"Secret",metadata:{name:"shopkart-runtime"},stringData:{PGPASSWORD:.[0:48],ADMIN_TOKEN:.[48:]}}' |
    k create -f -
fi
app_pass=$(k get secret "$name" -o jsonpath='{.data.PGPASSWORD}' | base64 -d)
[[ $app_pass =~ ^[0-9a-f]{48}$ ]]
k create -f k8s/init-db.yaml
trap 'k delete pod shopkart-db-init --ignore-not-found --wait=false' EXIT
k wait --for=condition=Ready pod/shopkart-db-init --timeout=150s
# Stream credentials over kubectl stdin. No password in argv, Pod spec or Terraform.
{
  aws secretsmanager get-secret-value --secret-id "$(tf db_secret_arn)" \
    --query SecretString --output text | jq -er '.password'
  printf '%s\n' "$app_pass"
  cat <<'SQL'
\getenv apppass SHOP_PASSWORD
BEGIN;
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'shop_app') THEN
    CREATE ROLE shop_app LOGIN;
  END IF;
END $$;
ALTER ROLE shop_app PASSWORD :'apppass';
CREATE TABLE IF NOT EXISTS public.orders (
  id TEXT PRIMARY KEY, items TEXT NOT NULL, total INTEGER NOT NULL,
  created TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO shop_app;
GRANT SELECT, INSERT ON public.orders TO shop_app;
COMMIT;
SQL
} | k exec -i shopkart-db-init -- sh -ec '
  IFS= read -r PGPASSWORD
  IFS= read -r SHOP_PASSWORD
  export PGPASSWORD SHOP_PASSWORD PGSSLMODE=require PGCONNECT_TIMEOUT=10
  exec psql -X -v ON_ERROR_STOP=1 -h "$1" -U shopowner -d shop
' sh "$host"
