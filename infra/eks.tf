locals {
  service_principals = {
    cluster = "eks.amazonaws.com"
    workers = "ec2.amazonaws.com"
    alb     = "pods.eks.amazonaws.com"
    logs    = "pods.eks.amazonaws.com"
  }
  managed = {
    control = ["cluster", "AmazonEKSClusterPolicy"]
    worker  = ["workers", "AmazonEKSWorkerNodePolicy"]
    cni     = ["workers", "AmazonEKS_CNI_Policy"]
    pull    = ["workers", "AmazonEC2ContainerRegistryPullOnly"]
    logs    = ["logs", "CloudWatchAgentServerPolicy"]
  }
}
resource "aws_iam_role" "eks" {
  for_each    = local.service_principals
  name_prefix = "shopkart-${each.key}-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = each.value }
      Action    = each.value == "pods.eks.amazonaws.com" ? ["sts:AssumeRole", "sts:TagSession"] : ["sts:AssumeRole"]
    }]
  })
}
resource "aws_iam_role_policy_attachment" "managed" {
  for_each   = local.managed
  role       = aws_iam_role.eks[each.value[0]].name
  policy_arn = "arn:aws:iam::aws:policy/${each.value[1]}"
}
resource "aws_eks_cluster" "shop" {
  name     = local.name
  version  = "1.35"
  role_arn = aws_iam_role.eks["cluster"].arn
  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }
  vpc_config {
    subnet_ids              = slice(aws_subnet.net[*].id, 0, 2)
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = sort(tolist(var.api_cidrs))
  }
  depends_on = [aws_iam_role_policy_attachment.managed, aws_route_table_association.pub]
}

# No SSH key or remote_access block. The nodes use public outbound routing.
resource "aws_launch_template" "workers" {
  name_prefix = "shopkart-workers-"
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_type           = "gp3"
      volume_size           = 30
      encrypted             = true
      delete_on_termination = true
    }
  }
}
resource "aws_eks_node_group" "pool" {
  cluster_name    = aws_eks_cluster.shop.name
  node_group_name = "shopkart-workers"
  node_role_arn   = aws_iam_role.eks["workers"].arn
  subnet_ids      = slice(aws_subnet.net[*].id, 0, 2)
  instance_types  = [var.node_type]
  capacity_type   = "ON_DEMAND"
  ami_type        = "AL2023_x86_64_STANDARD"
  launch_template {
    id      = aws_launch_template.workers.id
    version = tostring(aws_launch_template.workers.latest_version)
  }
  scaling_config {
    min_size     = 2
    desired_size = 2
    max_size     = 2
  }
  update_config { max_unavailable = 1 }
  depends_on = [aws_iam_role_policy_attachment.managed]
}

resource "aws_eks_addon" "identity" {
  cluster_name = aws_eks_cluster.shop.name
  addon_name   = "eks-pod-identity-agent"
  depends_on   = [aws_eks_node_group.pool]
}
resource "aws_eks_addon" "metrics" {
  cluster_name = aws_eks_cluster.shop.name
  addon_name   = "metrics-server"
  depends_on   = [aws_eks_node_group.pool]
}
resource "aws_eks_addon" "logs" {
  cluster_name = aws_eks_cluster.shop.name
  addon_name   = "amazon-cloudwatch-observability"
  pod_identity_association {
    service_account = "cloudwatch-agent"
    role_arn        = aws_iam_role.eks["logs"].arn
  }
  depends_on = [aws_eks_addon.identity, aws_iam_role_policy_attachment.managed]
}
resource "aws_iam_policy" "alb" {
  name_prefix = "shopkart-alb-"
  policy      = file("${path.module}/lbc-policy.json")
}
resource "aws_iam_role_policy_attachment" "alb" {
  role       = aws_iam_role.eks["alb"].name
  policy_arn = aws_iam_policy.alb.arn
}
resource "aws_eks_pod_identity_association" "alb" {
  cluster_name    = aws_eks_cluster.shop.name
  namespace       = "kube-system"
  service_account = "aws-load-balancer-controller"
  role_arn        = aws_iam_role.eks["alb"].arn
  depends_on      = [aws_eks_addon.identity, aws_iam_role_policy_attachment.alb]
}

# This entry maps the existing EC2 role to a namespace RoleBinding.
resource "aws_eks_access_entry" "jenkins" {
  cluster_name      = aws_eks_cluster.shop.name
  principal_arn     = data.aws_iam_role.jenkins.arn
  kubernetes_groups = ["shopkart-release"]
  type              = "STANDARD"
}
resource "aws_iam_role_policy" "jenkins" {
  name = "shopkart-eks-deploy"
  role = data.aws_iam_role.jenkins.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      { Effect = "Allow", Action = "eks:DescribeCluster", Resource = aws_eks_cluster.shop.arn },
      {
        Effect   = "Allow"
        Action   = ["ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:DescribeImages"]
        Resource = aws_ecr_repository.repo.arn
      }
    ]
  })
}
