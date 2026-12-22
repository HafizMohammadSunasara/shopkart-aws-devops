#!/bin/bash
set -eu
if ! command -v gh >/dev/null; then
 sudo dnf install -y 'dnf-command(config-manager)'
 sudo dnf config-manager --add-repo https://cli.github.com/packages/rpm/gh-cli.repo
 sudo dnf install -y gh
fi
gh auth status || gh auth login -h github.com -p https -w
gh auth setup-git
owner=$(gh api user --jq .login)
test "$owner" = HafizMohammadSunasara || { echo "Wrong account: $owner"; exit 1; }
gh repo create "$owner/shopkart-aws-devops" --private --source=. --remote=origin --push
gh repo view --json url
