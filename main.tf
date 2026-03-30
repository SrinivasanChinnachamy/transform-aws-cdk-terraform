# =============================================================================
# Terraform Configuration - Converted from AWS CDK Python Application
# Source: EventDrivenStack (event_driven_stack.py)
# =============================================================================

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# =============================================================================
# Storage Layer - S3 and DynamoDB
# Source: constructs/storage_construct.py
# =============================================================================

# S3 bucket for storing processing results
# CDK: s3.Bucket(removal_policy=DESTROY, auto_delete_objects=True)
resource "aws_s3_bucket" "data_bucket" {
  force_destroy = true
}

# DynamoDB table for request metadata and status tracking
# CDK: dynamodb.Table(partition_key=Attribute(name="requestId", type=STRING),
#       billing_mode=PAY_PER_REQUEST, removal_policy=DESTROY)
resource "aws_dynamodb_table" "metadata_table" {
  name         = "MetadataTable"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "requestId"

  attribute {
    name = "requestId"
    type = "S"
  }
}
