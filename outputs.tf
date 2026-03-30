# =============================================================================
# Outputs
# Converted from: CfnOutput constructs in event_driven_stack.py
# =============================================================================

output "BucketName" {
  description = "S3 bucket for results"
  value       = aws_s3_bucket.data_bucket.id
}

output "TopicArn" {
  description = "SNS topic for failure notifications (SRE team)"
  value       = aws_sns_topic.failure_notification_topic.arn
}

output "ApiUrl" {
  description = "API Gateway endpoint URL"
  value       = aws_api_gateway_stage.stage.invoke_url
}
