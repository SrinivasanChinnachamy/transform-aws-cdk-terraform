# =============================================================================
# Outputs
# Converted from: CfnOutput constructs in event_driven_stack.py
# =============================================================================

output "BucketName" {
  description = "S3 bucket for results"
  value       = aws_s3_bucket.data_bucket.id
}
