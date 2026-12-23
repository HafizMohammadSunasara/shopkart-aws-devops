resource "aws_sns_topic" "alerts" { name = "shopkart-eks" }
resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.email
}
resource "aws_cloudwatch_metric_alarm" "db" {
  alarm_name          = "ShopKart-EKS-DB-CPU"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  dimensions          = { DBInstanceIdentifier = aws_db_instance.db.identifier }
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  evaluation_periods  = 2
  period              = 300
  statistic           = "Average"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# Set only after the Kubernetes Ingress has provisioned the ALB.
variable "enable_alb_metrics" {
  type    = bool
  default = false
}
data "aws_lb" "web" {
  count = var.enable_alb_metrics ? 1 : 0
  name  = "shopkart-eks-web"
}
resource "aws_cloudwatch_metric_alarm" "web" {
  count               = var.enable_alb_metrics ? 1 : 0
  alarm_name          = "ShopKart-EKS-NoHealthyTargets"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HealthyHostCount"
  dimensions          = { LoadBalancer = data.aws_lb.web[0].arn_suffix, TargetGroup = var.web_target_suffix }
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  evaluation_periods  = 2
  period              = 60
  statistic           = "Maximum"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
  lifecycle {
    precondition {
      condition     = startswith(var.web_target_suffix, "targetgroup/")
      error_message = "Set web_target_suffix using scripts/monitor.sh after first deployment."
    }
  }
}
variable "web_target_suffix" {
  type    = string
  default = ""
}
locals {
  metrics = concat([
    ["AWS/RDS", "DatabaseConnections", "DBInstanceIdentifier", aws_db_instance.db.identifier],
    ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", aws_db_instance.db.identifier],
    ["ContainerInsights", "cluster_node_count", "ClusterName", local.name],
    ["ContainerInsights", "namespace_number_of_running_pods", "ClusterName", local.name, "Namespace", "shopkart"]
    ], var.enable_alb_metrics ? [
    ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", data.aws_lb.web[0].arn_suffix],
    ["AWS/ApplicationELB", "HealthyHostCount", "LoadBalancer", data.aws_lb.web[0].arn_suffix, "TargetGroup", var.web_target_suffix]
  ] : [])
}
resource "aws_cloudwatch_dashboard" "shop" {
  dashboard_name = "ShopKart-EKS"
  dashboard_body = jsonencode({ widgets = [for i, m in local.metrics : {
    type = "metric", width = 12, height = 6, x = (i % 2) * 12, y = floor(i / 2) * 6
    properties = { region = "us-east-1", title = m[1], metrics = [m], period = 300 }
  }] })
}
