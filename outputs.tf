# =============================================================================
# Outputs
# Source: CfnOutput definitions in event_driven_stack.py
# =============================================================================

output "bucket_name" {
  value       = aws_s3_bucket.data_bucket.id
  description = "S3 bucket for results"
}
