#!/bin/bash
set -euo pipefail
[[ $REPO =~ ^[0-9]{12}\.dkr\.ecr\.us-east-1\.amazonaws\.com/shopkart-demo$ ]]
[[ $INSTANCE =~ ^i-[a-f0-9]+$ ]]
image="$REPO:$(git rev-parse --short HEAD)-$BUILD_NUMBER"
aws ecr get-login-password | docker login --username AWS --password-stdin "${REPO%%/*}"
docker tag shop:$BUILD_NUMBER "$image"
docker push "$image"
cmd=$(aws ssm send-command --document-name AWS-RunShellScript --instance-ids "$INSTANCE" --parameters "commands=[\"/usr/local/bin/release $image\"]" --query Command.CommandId --output text)
for i in {1..60}; do
 sleep 5
 status=$(aws ssm get-command-invocation --command-id "$cmd" --instance-id "$INSTANCE" --query Status --output text || echo Pending)
 case "$status" in
 Success) exit 0 ;;
 Pending|InProgress|Delayed) continue ;;
 *) break ;;
 esac
done
aws ssm get-command-invocation --command-id "$cmd" --instance-id "$INSTANCE"
exit 1
