output "BucketName" {
  description = "S3 bucket for results"
  value       = aws_s3_bucket.data_bucket.id
}
