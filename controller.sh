#!/bin/bash
# Ubuntu 24.04 x86_64, run as root
set -eu
apt-get update
apt-get install -y docker.io jq git unzip curl fontconfig openjdk-21-jre
dir=$(mktemp -d)
cd "$dir"
curl -fsSLo aws.zip https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip
unzip -q aws.zip
./aws/install --update
curl -fsSLo /etc/apt/keyrings/jenkins.asc https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key
echo 'deb [signed-by=/etc/apt/keyrings/jenkins.asc] https://pkg.jenkins.io/debian-stable binary/' >/etc/apt/sources.list.d/jenkins.list
apt-get update
apt-get install -y jenkins
usermod -aG docker jenkins
systemctl enable --now docker jenkins
systemctl restart jenkins
