resource "aws_sns_topic" "alerts" { name = "shopkart-demo" }
resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol = "email"
  endpoint = var.email
}
locals {
  ec2 = aws_instance.app.id
  lb = aws_lb.lb.arn_suffix
  tg = aws_lb_target_group.api.arn_suffix
}
resource "aws_cloudwatch_metric_alarm" "down" {
  alarm_name = "ShopKart-Unhealthy"
  namespace = "AWS/ApplicationELB"
  metric_name = "UnHealthyHostCount"
  dimensions = {LoadBalancer=local.lb,TargetGroup=local.tg}
  comparison_operator = "GreaterThanThreshold"
  threshold = 0
  evaluation_periods = 1
  period = 60
  statistic = "Maximum"
  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions = [aws_sns_topic.alerts.arn]
}
resource "aws_cloudwatch_dashboard" "shop" {
  dashboard_name = "ShopKart"
  dashboard_body = jsonencode({widgets=[for i,m in [
    ["AWS/EC2","CPUUtilization","InstanceId",local.ec2],
    ["AWS/RDS","DatabaseConnections","DBInstanceIdentifier",aws_db_instance.db.identifier],
    ["AWS/ApplicationELB","TargetResponseTime","LoadBalancer",local.lb],
    ["AWS/ApplicationELB","HealthyHostCount","LoadBalancer",local.lb,"TargetGroup",local.tg],
    ["CWAgent","mem_used_percent","InstanceId",local.ec2],
    ["CWAgent","disk_used_percent","InstanceId",local.ec2]
  ] : {type="metric",width=12,height=6,x=(i%2)*12,y=floor(i/2)*6,properties={region="us-east-1",title=m[1],metrics=[m],period=300}}]})
}
