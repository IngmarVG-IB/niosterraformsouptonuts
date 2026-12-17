terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = ">= 6.0.0, < 7.0.0" }
  }
}

locals {
  common_tags = merge(var.tags, { "nios:pop" = var.pop_name, "nios:module" = "monitoring" })
}

resource "aws_sns_topic" "alarms" {
  name = "${var.pop_name}-nios-alarms"
  tags = local.common_tags
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alarm_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  for_each            = var.instance_ids
  alarm_name          = "${var.pop_name}-${each.key}-cpu-high"
  alarm_description   = "NIOS node ${each.key} CPU above ${var.cpu_threshold_pct}% for 15 min."
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = var.cpu_threshold_pct
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions = {
    InstanceId = each.value
  }
  alarm_actions = [aws_sns_topic.alarms.arn]
  ok_actions    = [aws_sns_topic.alarms.arn]
  tags          = local.common_tags
}

resource "aws_cloudwatch_metric_alarm" "status_check" {
  for_each            = var.instance_ids
  alarm_name          = "${var.pop_name}-${each.key}-status-check-failed"
  alarm_description   = "NIOS node ${each.key} instance/system status check failed."
  metric_name         = "StatusCheckFailed"
  namespace           = "AWS/EC2"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "breaching"
  dimensions = {
    InstanceId = each.value
  }
  alarm_actions = [aws_sns_topic.alarms.arn]
  tags          = local.common_tags
}
