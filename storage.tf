# =============================================================================
# Storage Layer - S3 Bucket and DynamoDB Table
# Converted from: constructs/storage_construct.py (StorageConstruct)
# =============================================================================

# S3 bucket for storing processing results
# CDK: s3.Bucket with removal_policy=DESTROY, auto_delete_objects=True
# Terraform: force_destroy=true allows deletion even with objects (matches CDK behavior)
resource "aws_s3_bucket" "data_bucket" {
  force_destroy = true
}

# DynamoDB table for request metadata and status tracking
# CDK: dynamodb.Table with PAY_PER_REQUEST billing and STRING partition key
resource "aws_dynamodb_table" "metadata_table" {
  name         = "metadata-table"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "requestId"

  attribute {
    name = "requestId"
    type = "S"
  }
}
