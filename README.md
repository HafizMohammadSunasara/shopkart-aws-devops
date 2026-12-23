# ShopKart on EKS

A disposable training environment in **us-east-1**. Use the `phase-04-eks` branch from Phase 04 onward. The original single-host version is on `main` until a merge. Do not run its standalone deployment or reuse its state. Do not run `publish.sh` on this existing project.

## Architecture

```mermaid
flowchart TD
    G[GitHub] --> J[Existing Jenkins controller]
    J -->|Build and push| E[Private ECR]
    J -->|Patch Deployment| D[EKS API]
    D --> P[ShopKart pods]
    E -->|Workers pull by digest| P
    V[Allowed browser IP] --> A[ALB]
    I[Ingress and Service] -.->|Configure targets| A
    A -->|IP targets on 8000| P
    P --> R[(Private PostgreSQL)]
    P --> C[CloudWatch]
    R --> C
    C --> S[SNS email]
```

* Two public subnets for the ALB and managed workers, two private DB subnets, no NAT. No node SSH rule. The workers have public IPv4 for outbound downloads. The cluster API uses private access for nodes and approved public /32 addresses for the Jenkins controller and CloudShell. No peering with the old controller VPC is required.
* One EKS 1.35 cluster, one fixed managed group of two on-demand t3.medium nodes. Change `node_type` in an untracked tfvars file if needed. A node group spanning two zones does not guarantee one node per zone. Check placement before claiming redundancy.
* Two initial app replicas spread by hostname. CPU HPA targets 65% of requests, with 2–4 replicas and no node autoscaler. Rolling updates allow one extra pod. The disruption budget covers voluntary disruptions. Check capacity and subnet IPs if pods are Pending.
* The AWS Load Balancer Controller creates the ALB using Ingress, after initial release. ALB routes directly to Pod IPs. The Service defines the backing endpoints. No second application EC2, standalone Docker daemon or Nginx proxy is needed on workers.
* EKS, instances, public addresses, storage, RDS, Secrets Manager, logs, metrics and the ALB incur charges. Set a budget, verify quotas and review cleanup **before** provisioning. This is HTTP-only with a single-AZ database. Use fake orders only. Do not submit credentials over the ALB. Production work includes TLS, private workers with controlled egress, resilient DB backups, isolated build agents and restricted application network policies.

## 1. Preflight in AWS CloudShell

Use the intended lab account and the same provisioning identity throughout. The creator receives initial cluster administration. Jenkins must never be this identity. The operator needs permissions for the Terraform resources, IAM role creation and passing, service-linked roles, an S3 state bucket, and read access to the RDS-managed secret for database setup. Confirm remaining on-demand vCPU quota covers the existing controller plus four additional vCPUs.

```bash
export AWS_DEFAULT_REGION=us-east-1
aws sts get-caller-identity
git clone --branch phase-04-eks https://github.com/HafizMohammadSunasara/shopkart-aws-devops.git shopkart-eks-lab
cd shopkart-eks-lab
export PATH="$HOME/.local/bin:$PATH"
export TF_DATA_DIR=$(mktemp -d)
bash scripts/tools.sh admin
```

If the included publisher already cloned shopkart-eks-lab, skip git clone and use that folder. Use a new clone for this state otherwise. If private, authenticate to GitHub with your own read access first. Inspect the scripts before running them. The tools script downloads checksum-checked Linux x86_64 tools. In a new shell, restore PATH, AWS_DEFAULT_REGION and TF_DATA_DIR, then return to the repo root. The large provider cache lives on temporary disk. Repeat bash infra/init.sh if it was cleared. In EC2 console find the current public address of your Jenkins machine. Use the browser network's public IP for the website. Supply plain IPv4 addresses without /32.

```bash
read -rp 'Browser public IPv4: ' VIEWER_IP
read -rp 'Controller public IPv4: ' CONTROLLER_IP
read -rp 'SNS email: ' ALERT_EMAIL
export VIEWER_IP CONTROLLER_IP ALERT_EMAIL
export CONTROLLER_ROLE=ShopKartController
bash scripts/prepare.sh
cat infra/access.auto.tfvars.json
less infra/lbc-policy.json
```

The script checks the role and add-on availability, discovers CloudShell egress and downloads the official controller IAM policy for chart 3.6.3. Press q to exit less. Verify those IPs before applying. If an address changes, refresh the inputs and review a new plan. Never open the Kubernetes API to 0.0.0.0/0. Use a stable approved administration host if CloudShell egress keeps changing.

## 2. Review infrastructure before provisioning

```bash
bash infra/init.sh
terraform -chdir=infra fmt -check -diff
terraform -chdir=infra plan -out=eks.plan
terraform -chdir=infra show -no-color eks.plan
```

init.sh creates or reuses an account-specific bucket, enables versioning and then runs init and validate. State key: eks-lab/terraform.tfstate with S3 locking. Keep state and saved plans private. A formatting diff is separate from validation. Run terraform fmt on a working copy if necessary. Stop on validation errors, a wrong account, unexpected changes or destroys. Avoid running concurrent applies.

**Only after reviewing cost and plan** run the next commands. Confirm the SNS email in your inbox. EKS and RDS creation can take time. If a shell disconnects, check whether an apply is still active before replanning.

```bash
terraform -chdir=infra apply eks.plan
terraform -chdir=infra output
bash scripts/cluster.sh
kubectl get nodes -o wide
kubectl get pods -A
kubectl top nodes
bash scripts/database.sh
```

cluster.sh configures the admin context, namespace and restricted Jenkins RoleBinding, installs the ALB controller via Helm and prints two **export** lines for Jenkins. Metrics may need several minutes. Check two Ready workers, controller readiness and pod identity. database.sh uses a temporary PostgreSQL client pod and streams the RDS owner password through stdin. The app gets a separate login for SELECT and INSERT, and its own generated token. The master password is not added to Jenkins or the app Secret. The runtime Secret persists in the namespace. Anyone able to modify the workload could read its runtime credentials, so protect the release branch and controller.

If setup fails, check `kubectl -n shopkart get events --sort-by=.lastTimestamp` and the DB security group. Verify no leftover init pod before rerunning. Never send secret contents or kubeconfig in screenshots.

## 3. Existing Ubuntu controller via MobaXterm

No reinstall of Jenkins. Leave the Windows tunnel at local 9090 to controller 8080. Confirm this EC2 has the role supplied above. Run from the controller clone, with no uncommitted changes.

```bash
cd ~/projects/shopkart-aws-devops
git status --short
git fetch origin
git switch phase-04-eks
git pull --ff-only
sudo apt-get install -y jq
sudo bash scripts/tools.sh controller
sudo -u jenkins docker ps
sudo -u jenkins aws sts get-caller-identity --region us-east-1
sudo nano /etc/shopkart.conf
```

Paste just the two export lines from cluster.sh for REPO and CLUSTER. Save with Ctrl+O, Enter, Ctrl+X. Remove obsolete INSTANCE settings. Keep the file root-owned, readable by Jenkins.

```bash
sudo chown root:jenkins /etc/shopkart.conf
sudo chmod 640 /etc/shopkart.conf
sudo -u jenkins -H aws eks update-kubeconfig --region us-east-1 --name shopkart-eks
sudo -u jenkins -H kubectl auth can-i patch deployment/shopkart -n shopkart
sudo -u jenkins -H kubectl auth can-i get secrets -n shopkart
```

Expected answers: yes, then no. A timeout suggests an endpoint CIDR or routing problem. Unauthorized suggests the wrong role or access entry. Forbidden suggests namespace RBAC. Never give Jenkins cluster-admin to fix it.

## 4. First release and subsequent builds

Create a Jenkins Pipeline from SCM with the repository URL, Git read credential if necessary, branch `*/phase-04-eks` and Script Path Jenkinsfile. Use only a branch maintained by trusted users. The controller has Docker access. Do not run code from arbitrary pull requests. Jenkins polls Git every minute after the first build.

1. Click Build Now. The Docker build bundles React and tests FastAPI. Jenkins pushes a unique immutable ECR tag. The first run prints IMAGE_TAG and exits after publishing if the Deployment does not exist. A green first run is not yet a live website.
2. In **CloudShell**, at repo root, paste the printed tag at the prompt. This one-time admin step creates ConfigMap, Service, Deployment, HPA, PDB and Ingress using the image digest. It must follow database setup.

```bash
read -rp 'IMAGE_TAG: ' TAG
bash scripts/first-release.sh "$TAG"
kubectl -n shopkart get pods -o wide
kubectl -n shopkart get hpa,pdb,svc
kubectl -n shopkart get ingress -w
```

3. Wait for the hostname, press Ctrl+C and allow time for healthy targets. From the allowed browser visit http://ALB_HOSTNAME/api/health and then the root. Check release, place a test order, and record the ID. For admin access use a secure local port forward. Never send the admin token through the HTTP listener.
4. Change the title in store.js on the trusted branch. Verify Jenkins updated the image and RELEASE together, the rollout completed and the order persisted. Jenkins attempts to restore the previous image and release label if rollout fails and its image is still active. No schema rollback is attempted. Do not run concurrent manual releases.

## 5. Observability after the ALB exists

CloudShell, repo root. The first plan already creates the DB CPU alarm and a dashboard with RDS and Container Insights metrics. The optional second plan adds ALB panels and an alarm for no healthy targets. Refresh if the target group changes.

```bash
bash scripts/monitor.sh
terraform -chdir=infra show monitor.plan
# Apply after review
terraform -chdir=infra apply monitor.plan
kubectl -n shopkart top pods
kubectl -n shopkart describe ingress shopkart
```

Inspect CloudWatch → ShopKart-EKS, Container Insights and application logs. Use a labelled SNS test message to check email. This alone does not test alarm transitions. Check retention and costs.

## 6. Cleanup in dependency order

Disable Jenkins builds first. These commands remove the demo. Export any data you need first. RDS skips the final snapshot and ECR force-deletes images. Confirm account, context and namespace.

```bash
aws sts get-caller-identity
kubectl config current-context
# Detach optional ALB monitoring while the ALB still exists
if test -f infra/alb.auto.tfvars.json; then
  mv infra/alb.auto.tfvars.json infra/alb.disabled.local
  terraform -chdir=infra plan -out=detach.plan
  # Inspect for only the intended alarm and dashboard changes
  terraform -chdir=infra apply detach.plan
fi
kubectl -n shopkart delete ingress shopkart --ignore-not-found --timeout=5m
kubectl delete namespace shopkart --ignore-not-found --timeout=5m
```

Wait for the ALB, target group and controller-managed security groups to disappear in AWS. If deletion stalls, inspect controller logs and keep the controller running until cleanup succeeds. Never bypass finalizers blindly.

```bash
helm uninstall aws-load-balancer-controller -n kube-system
terraform -chdir=infra plan -destroy -out=cleanup.plan
terraform -chdir=infra show cleanup.plan
# Only after verifying all listed resources belong to this disposable lab
terraform -chdir=infra apply cleanup.plan
```

Check the separate controller, S3 bucket and all state versions, CloudWatch log groups, EBS volumes and public addresses. Terraform does not own every service-created resource. Keep the state bucket if other projects still use it. Stopping the controller alone will not stop EKS charges.

## Offline checks and references

Run `python scripts/check.py` with Python 3, PyYAML, Git, Bash and jq in a Git clone. Run `python test_app.py` in the app environment. These mock checks do not verify AWS or provision resources. Use Terraform validate and plan, server-side Kubernetes validation and an actual checkout before relying on this lab.

- [EKS networking](https://docs.aws.amazon.com/eks/latest/userguide/network-reqs.html)
- [AWS Load Balancer Controller](https://docs.aws.amazon.com/eks/latest/userguide/lbc-helm.html)
- [CloudWatch Observability add-on](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/install-CloudWatch-Observability-EKS-addon.html)
- [EKS pricing](https://aws.amazon.com/eks/pricing/)
