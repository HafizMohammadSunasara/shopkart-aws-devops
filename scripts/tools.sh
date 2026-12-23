#!/usr/bin/env bash
# x86_64 Linux only. Use on the EC2 controller with "sudo bash scripts/tools.sh controller"
# or in CloudShell as "bash scripts/tools.sh admin".
set -euo pipefail
[[ $(uname -m) == x86_64 ]]
case "${1:-}" in
  controller) dest=/usr/local/bin ;;
  admin) dest="$HOME/.local/bin" ;;
  *) echo 'Choose controller or admin' >&2; exit 2 ;;
esac
mkdir -p "$dest"
export PATH="$dest:$PATH"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
minor=v1.35
version=$(curl -fsSL "https://dl.k8s.io/release/stable-${minor#v}.txt")
[[ $version == "$minor".* ]]
url=https://dl.k8s.io/release/$version/bin/linux/amd64/kubectl
curl -fsSLo kubectl "$url"
curl -fsSLo kubectl.sha256 "$url.sha256"
echo "$(cat kubectl.sha256)  kubectl" | sha256sum -c -
install -m 0755 kubectl "$dest/kubectl"
"$dest/kubectl" version --client
if [[ $1 == admin ]]; then
  v=1.11.4
  base=https://releases.hashicorp.com/terraform/$v
  file=terraform_${v}_linux_amd64.zip
  curl -fsSLO "$base/$file"
  curl -fsSLo checks "$base/terraform_${v}_SHA256SUMS"
  grep " $file$" checks | sha256sum -c -
  unzip -q "$file" terraform
  install -m 0755 terraform "$dest/terraform"
  "$dest/terraform" version
  if ! command -v helm >/dev/null; then
    file=helm-v3.18.6-linux-amd64.tar.gz
    curl -fsSLO "https://get.helm.sh/$file"
    curl -fsSLo checksum "https://get.helm.sh/$file.sha256sum"
    sha256sum -c checksum
    tar -xzf "$file" linux-amd64/helm
    install -m 0755 linux-amd64/helm "$dest/helm"
  fi
  helm version
fi
