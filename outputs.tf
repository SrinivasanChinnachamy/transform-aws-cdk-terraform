# =============================================================================
# Outputs
# Converted from: CfnOutput constructs in event_driven_stack.py
# =============================================================================

# Maps CDK's CfnOutput("ApiUrl", value=api.api.url)
output "api_url" {
  description = "API Gateway endpoint URL"
  value       = aws_api_gateway_stage.data_api.invoke_url
}

# Maps CDK's CfnOutput("BucketName", value=storage.data_bucket.bucket_name)
output "bucket_name" {
  description = "S3 bucket for results"
  value       = aws_s3_bucket.data_bucket.id
}

# Maps CDK's CfnOutput("TopicArn", value=notification.notification_topic.topic_arn)
output "topic_arn" {
  description = "SNS topic for failure notifications (SRE team)"
  value       = aws_sns_topic.failure_notification_topic.arn
}
