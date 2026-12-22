terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.100" }
  }
  backend "s3" {}
}
provider "aws" {
  region = "us-east-1"
}
variable "email" { type = string }
variable "viewer_cidr" { type = string }
variable "controller_role" { type = string }
data "aws_availability_zones" "az" { state = "available" }
data "aws_ssm_parameter" "ami" { name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64" }
resource "aws_vpc" "shop" {
  cidr_block = "10.42.0.0/16"
  enable_dns_hostnames = true
}
resource "aws_subnet" "net" {
  count = 4
  vpc_id = aws_vpc.shop.id
  availability_zone = data.aws_availability_zones.az.names[count.index % 2]
  cidr_block = cidrsubnet(aws_vpc.shop.cidr_block,8,count.index)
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
  count = 2
  subnet_id = aws_subnet.net[count.index].id
  route_table_id = aws_route_table.public.id
}
resource "aws_security_group" "sg" {
  for_each = toset(["lb","app","db"])
  vpc_id = aws_vpc.shop.id
  name_prefix = "shop-${each.key}-"
  egress {
    from_port = 0
    to_port = 0
    protocol = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
resource "aws_vpc_security_group_ingress_rule" "viewer" {
  security_group_id = aws_security_group.sg["lb"].id
  cidr_ipv4 = var.viewer_cidr
  ip_protocol = "tcp"
  from_port = 80
  to_port = 80
}
resource "aws_vpc_security_group_ingress_rule" "internal" {
  for_each = {app={src="lb",port=80},db={src="app",port=5432}}
  security_group_id = aws_security_group.sg[each.key].id
  referenced_security_group_id = aws_security_group.sg[each.value.src].id
  ip_protocol = "tcp"
  from_port = each.value.port
  to_port = each.value.port
}
resource "aws_db_subnet_group" "db" { subnet_ids = slice(aws_subnet.net[*].id,2,4) }
resource "aws_db_instance" "db" {
  identifier_prefix = "shopkart-"
  engine = "postgres"
  instance_class = "db.t3.micro"
  allocated_storage = 20
  storage_encrypted = true
  username = "shopowner"
  db_name = "shop"
  manage_master_user_password = true
  db_subnet_group_name = aws_db_subnet_group.db.name
  vpc_security_group_ids = [aws_security_group.sg["db"].id]
  publicly_accessible = false
  skip_final_snapshot = true
}
resource "aws_ecr_repository" "repo" {
  name = "shopkart-demo"
  force_delete = true
}
resource "aws_iam_role" "app" {
  name_prefix = "shop-app-"
  assume_role_policy = jsonencode({Version="2012-10-17",Statement=[{Effect="Allow",Action="sts:AssumeRole",Principal={Service="ec2.amazonaws.com"}}]})
}
resource "aws_iam_role_policy_attachment" "managed" {
  for_each = toset(["AmazonSSMManagedInstanceCore","CloudWatchAgentServerPolicy","AmazonEC2ContainerRegistryReadOnly"])
  role = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}
resource "aws_iam_role_policy" "secret" {
  role = aws_iam_role.app.id
  policy = jsonencode({Version="2012-10-17",Statement=[{Effect="Allow",Action="secretsmanager:GetSecretValue",Resource=aws_db_instance.db.master_user_secret[0].secret_arn}]})
}
resource "aws_iam_instance_profile" "app" { role = aws_iam_role.app.name }
resource "aws_cloudwatch_log_group" "api" {
  name = "/shopkart/demo"
  retention_in_days = 3
}
resource "aws_instance" "app" {
  depends_on = [aws_route_table_association.pub,aws_iam_role_policy_attachment.managed]
  ami = data.aws_ssm_parameter.ami.value
  instance_type = "t3.micro"
  subnet_id = aws_subnet.net[0].id
  associate_public_ip_address = true
  vpc_security_group_ids = [aws_security_group.sg["app"].id]
  iam_instance_profile = aws_iam_instance_profile.app.name
  metadata_options { http_tokens = "required" }
  tags = {Name="ShopKart-App"}
  user_data_replace_on_change = true
  user_data = join("\n",["#!/bin/bash","set -eu","export DBHOST=${aws_db_instance.db.address}","export SECRET=${aws_db_instance.db.master_user_secret[0].secret_arn}",file("${path.module}/boot.sh")])
}
resource "aws_lb" "lb" {
  subnets = slice(aws_subnet.net[*].id,0,2)
  security_groups = [aws_security_group.sg["lb"].id]
  depends_on = [aws_route_table_association.pub]
}
resource "aws_lb_target_group" "api" {
  port = 80
  protocol = "HTTP"
  vpc_id = aws_vpc.shop.id
  health_check {
    path = "/api/health"
    interval = 15
    healthy_threshold = 2
  }
}
resource "aws_lb_target_group_attachment" "api" {
  target_group_arn = aws_lb_target_group.api.arn
  target_id = aws_instance.app.id
}
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.lb.arn
  port = 80
  protocol = "HTTP"
  default_action {
    type = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }
}
resource "aws_iam_role_policy" "jenkins" {
  role = var.controller_role
  name = "shopkart-deploy"
  policy = jsonencode({Version="2012-10-17",Statement=[
    {Effect="Allow",Action=["ecr:GetAuthorizationToken","ssm:GetCommandInvocation"],Resource="*"},
    {Effect="Allow",Action=["ecr:BatchCheckLayerAvailability","ecr:InitiateLayerUpload","ecr:UploadLayerPart","ecr:CompleteLayerUpload","ecr:PutImage","ecr:BatchGetImage"],Resource=aws_ecr_repository.repo.arn},
    {Effect="Allow",Action="ssm:SendCommand",Resource=[aws_instance.app.arn,"arn:aws:ssm:us-east-1::document/AWS-RunShellScript"]}
  ]})
}
output "repo" { value = aws_ecr_repository.repo.repository_url }
output "instance" { value = aws_instance.app.id }
output "website" { value = "http://${aws_lb.lb.dns_name}" }
