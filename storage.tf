# =============================================================================
# Storage Layer - S3 Bucket and DynamoDB Table
# Converted from: constructs/storage_construct.py (StorageConstruct)
# =============================================================================

# S3 bucket for storing processing results
# CDK: s3.Bucket with removal_policy=DESTROY and auto_delete_objects=True
# Note: auto_delete_objects is a CDK-only feature (Custom Resource with Lambda);
# force_destroy = true approximates the DESTROY removal policy behavior in Terraform.
resource "aws_s3_bucket" "data_bucket" {
  force_destroy = true
}

# DynamoDB table for request metadata and status tracking
# CDK: dynamodb.Table with partition_key requestId (STRING), PAY_PER_REQUEST billing
resource "aws_dynamodb_table" "metadata_table" {
  name         = "metadata-table"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "requestId"

  attribute {
    name = "requestId"
    type = "S"
  }
}
