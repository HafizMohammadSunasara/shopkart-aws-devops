#!/usr/bin/env bash
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1
[[ $REPO =~ ^[0-9]{12}\.dkr\.ecr\.us-east-1\.amazonaws\.com/shopkart-eks$ ]]
[[ $CLUSTER == shopkart-eks && $BUILD_NUMBER =~ ^[0-9]+$ ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export DOCKER_CONFIG="$work/docker" KUBECONFIG="$work/kubeconfig"
mkdir -p "$DOCKER_CONFIG"
tag="$(git rev-parse HEAD | cut -c1-12)-$BUILD_NUMBER-$(date +%s)"
image="$REPO:$tag"
aws ecr get-login-password | docker login --username AWS --password-stdin "${REPO%%/*}"
docker tag "shop:$BUILD_NUMBER" "$image"
docker push "$image"
echo "IMAGE_TAG=$tag"
digest=$(aws ecr describe-images --repository-name "${REPO##*/}" --image-ids imageTag="$tag" \
  --query 'imageDetails[0].imageDigest' --output text)
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]
aws eks update-kubeconfig --name "$CLUSTER" --kubeconfig "$KUBECONFIG"
k() { kubectl -n shopkart "$@"; }
current=$(k get deployment shopkart --ignore-not-found -o json)
if [[ -z "$current" ]] || jq -e '.kind=="List" and (.items|length)==0' <<<"$current" >/dev/null; then
  echo "Image published only. Cluster owner: bash scripts/first-release.sh $tag"
  exit 0
fi
old=$(jq -er '.spec.template.spec.containers[]|select(.name=="shopkart")|.image' <<<"$current")
release=$(jq -er '.spec.template.spec.containers[]|select(.name=="shopkart")|.env[]|select(.name=="RELEASE")|.value' <<<"$current")
patch_release() {
  local patch
  patch=$(jq -cn --arg img "$1" --arg tag "$2" \
    '{spec:{template:{spec:{containers:[{name:"shopkart",image:$img,env:[{name:"RELEASE",value:$tag}]}]}}}}')
  k patch deployment shopkart --type strategic -p "$patch"
}
patch_release "$REPO@$digest" "$tag"
if ! k rollout status deployment/shopkart --timeout=5m; then
  echo "Rollout failed. Checking the current release before rollback."
  active=$(k get deployment shopkart -o jsonpath='{.spec.template.spec.containers[0].image}')
  if [[ $active == "$REPO@$digest" ]]; then
    patch_release "$old" "$release"
    k rollout status deployment/shopkart --timeout=5m
  fi
  exit 1
fi
