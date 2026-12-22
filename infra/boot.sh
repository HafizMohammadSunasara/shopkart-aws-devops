export AWS_DEFAULT_REGION=us-east-1
dnf install -y docker nginx jq amazon-cloudwatch-agent
systemctl enable --now docker
cat >/etc/nginx/nginx.conf <<'CONF'
events {}
http {
 server {
  listen 80;
  location / { proxy_pass http://127.0.0.1:8000; }
 }
}
CONF
systemctl enable --now nginx
cat >/opt/metrics.json <<'CONF'
{"metrics":{"append_dimensions":{"InstanceId":"${aws:InstanceId}"},"aggregation_dimensions":[["InstanceId"]],"metrics_collected":{"mem":{"measurement":["mem_used_percent"]},"disk":{"measurement":["used_percent"],"resources":["/"]}}}}
CONF
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -c file:/opt/metrics.json -s
umask 077
openssl rand -hex 24 >/root/admin-token
echo "$SECRET" >/root/secret
echo "$DBHOST" >/root/dbhost
cat >/usr/local/bin/release <<'SCRIPT'
#!/bin/bash
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1
image=$1
aws ecr get-login-password | docker login --username AWS --password-stdin "${image%%/*}"
docker pull "$image"
export PGHOST=$(cat /root/dbhost) PGUSER=shopowner PGDATABASE=shop
export ADMIN_TOKEN=$(cat /root/admin-token)
export RELEASE=${image##*:}
PGPASSWORD=$(aws secretsmanager get-secret-value --secret-id "$(cat /root/secret)" --query SecretString --output text | jq -er .password)
export PGPASSWORD
docker rm -f previous 2>/dev/null || true
if docker inspect shop >/dev/null 2>&1; then
 docker stop shop
 docker rename shop previous
fi
rollback(){
 docker rm -f shop || true
 if docker inspect previous >/dev/null 2>&1; then docker rename previous shop; docker start shop; fi
}
trap rollback ERR
docker run -d --name shop --restart unless-stopped -p 127.0.0.1:8000:8000 \
 --log-driver awslogs --log-opt awslogs-region=us-east-1 --log-opt awslogs-group=/shopkart/demo --log-opt awslogs-stream="$RELEASE" \
 -e PGHOST -e PGUSER -e PGPASSWORD -e PGDATABASE -e ADMIN_TOKEN -e RELEASE "$image"
curl -fsS --retry 10 --retry-all-errors --retry-delay 2 http://localhost/api/health | jq -e --arg v "$RELEASE" '.release==$v'
SCRIPT
chmod 700 /usr/local/bin/release
