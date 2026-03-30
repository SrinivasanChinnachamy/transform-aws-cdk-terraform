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

# =============================================================================
# Queue Layer - SQS for async processing
# =============================================================================

# Dead letter queue for failed messages
resource "aws_sqs_queue" "dead_letter_queue" {
  name                      = "DeadLetterQueue"
  message_retention_seconds = 1209600 # 14 days
}

# Main processing queue
resource "aws_sqs_queue" "processing_queue" {
  name                       = "ProcessingQueue"
  visibility_timeout_seconds = 300     # Duration.seconds(300)
  message_retention_seconds  = 604800  # 7 days

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter_queue.arn
    maxReceiveCount     = 3
  })
}

# =============================================================================
# Notification Layer - SNS for failure alerts
# =============================================================================

# SNS topic for failure notifications to SRE team
resource "aws_sns_topic" "failure_notification_topic" {
  name         = "FailureNotificationTopic"
  display_name = "Lambda Failure Notifications"
}
