# =============================================================================
# Outputs - Converted from CfnOutput constructs in event_driven_stack.py
# =============================================================================

# CDK: CfnOutput(self, "ApiUrl", value=api.api.url, description="API Gateway endpoint URL")
output "api_url" {
  value       = aws_api_gateway_stage.prod.invoke_url
  description = "API Gateway endpoint URL"
}

# CDK: CfnOutput(self, "BucketName", value=storage.data_bucket.bucket_name, description="S3 bucket for results")
output "bucket_name" {
  value       = aws_s3_bucket.data_bucket.id
  description = "S3 bucket for results"
}

# CDK: CfnOutput(self, "TopicArn", value=notification.notification_topic.topic_arn, description="SNS topic for failure notifications (SRE team)")
output "topic_arn" {
  value       = aws_sns_topic.failure_notification_topic.arn
  description = "SNS topic for failure notifications (SRE team)"
}
