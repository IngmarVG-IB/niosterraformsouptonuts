output "sns_topic_arn" {
  description = "SNS topic ARN for NIOS alarms. Subscribe additional endpoints (PagerDuty, Slack, etc.) outside this module."
  value       = aws_sns_topic.alarms.arn
}
