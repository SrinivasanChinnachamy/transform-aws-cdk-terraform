terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# =============================================================================
# Storage Layer - S3 and DynamoDB
# =============================================================================

# S3 bucket for storing processing results
resource "aws_s3_bucket" "data_bucket" {
  force_destroy = true
}

# DynamoDB table for request metadata and status tracking
resource "aws_dynamodb_table" "metadata_table" {
  name         = "MetadataTable"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "requestId"

  attribute {
    name = "requestId"
    type = "S"
  }
}
