terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
  backend "s3" {}
}

provider "aws" {
  region = "us-east-1"
  default_tags {
    tags = { Project = "ShopKart-EKS" }
  }
}

variable "email" { type = string }
variable "viewer_cidr" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.viewer_cidr)) && endswith(var.viewer_cidr, "/32")
    error_message = "Use the browser network's single public IPv4 with /32."
  }
}
variable "controller_role" {
  type    = string
  default = "ShopKartController"
}
variable "api_cidrs" {
  type = set(string)
  validation {
    condition = length(var.api_cidrs) >= 1 && alltrue([
      for c in var.api_cidrs : can(cidrnetmask(c)) && endswith(c, "/32")
    ])
    error_message = "Allow only individual IPv4 /32 addresses for CloudShell and Jenkins."
  }
}
variable "node_type" {
  type    = string
  default = "t3.medium"
}

data "aws_iam_role" "jenkins" { name = var.controller_role }
data "aws_availability_zones" "az" {
  state = "available"
  filter {
    name   = "zone-type"
    values = ["availability-zone"]
  }
  exclude_zone_ids = ["use1-az3"]
}

locals {
  name = "shopkart-eks"
  azs  = slice(data.aws_availability_zones.az.names, 0, 2)
}

resource "aws_vpc" "shop" {
  cidr_block           = "10.42.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags                 = { Name = local.name }
}
resource "aws_subnet" "net" {
  count                   = 4
  vpc_id                  = aws_vpc.shop.id
  availability_zone       = local.azs[count.index % 2]
  cidr_block              = cidrsubnet(aws_vpc.shop.cidr_block, 8, count.index)
  map_public_ip_on_launch = count.index < 2
  tags = merge(
    { Name = format("shopkart-%s-%d", count.index < 2 ? "public" : "db", count.index % 2 + 1) },
    count.index < 2 ? { "kubernetes.io/role/elb" = "1" } : {}
  )
}
resource "aws_internet_gateway" "ig" { vpc_id = aws_vpc.shop.id }
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.shop.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.ig.id
  }
}
resource "aws_route_table_association" "pub" {
  count          = 2
  subnet_id      = aws_subnet.net[count.index].id
  route_table_id = aws_route_table.public.id
}

# VPC CNI pods use the node's cluster security group in this lab.
resource "aws_security_group" "db" {
  name_prefix = "shopkart-db-"
  vpc_id      = aws_vpc.shop.id
}
resource "aws_vpc_security_group_ingress_rule" "db" {
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = aws_eks_cluster.shop.vpc_config[0].cluster_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}
resource "aws_db_subnet_group" "db" { subnet_ids = slice(aws_subnet.net[*].id, 2, 4) }
resource "aws_db_instance" "db" {
  identifier_prefix           = "shopkart-eks-"
  engine                      = "postgres"
  instance_class              = "db.t3.micro"
  allocated_storage           = 20
  storage_encrypted           = true
  username                    = "shopowner"
  db_name                     = "shop"
  manage_master_user_password = true
  db_subnet_group_name        = aws_db_subnet_group.db.name
  vpc_security_group_ids      = [aws_security_group.db.id]
  publicly_accessible         = false
  skip_final_snapshot         = true # disposable data only
}
resource "aws_ecr_repository" "repo" {
  name                 = "shopkart-eks"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true # disposable images only
  image_scanning_configuration { scan_on_push = true }
}
output "repo" { value = aws_ecr_repository.repo.repository_url }
output "cluster" { value = aws_eks_cluster.shop.name }
output "vpc" { value = aws_vpc.shop.id }
output "db_host" { value = aws_db_instance.db.address }
output "db_secret_arn" { value = aws_db_instance.db.master_user_secret[0].secret_arn }
output "viewer" { value = var.viewer_cidr }
output "zones" { value = local.azs }
