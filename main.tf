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
# Storage Layer - S3 Bucket and DynamoDB Table
# Converted from: constructs/storage_construct.py (StorageConstruct)
# =============================================================================

# S3 bucket for storing processing results
# CDK: s3.Bucket with removal_policy=DESTROY, auto_delete_objects=True
# force_destroy = true approximates CDK's auto_delete_objects behavior
resource "aws_s3_bucket" "data_bucket" {
  force_destroy = true
}

# DynamoDB table for request metadata and status tracking
# CDK: dynamodb.Table with partition_key=requestId (STRING), PAY_PER_REQUEST billing
resource "aws_dynamodb_table" "metadata_table" {
  name         = "event-driven-metadata-table"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "requestId"

  attribute {
    name = "requestId"
    type = "S"
  }
}

# =============================================================================
# Queue Layer - SQS Processing Queue and Dead Letter Queue
# Converted from: constructs/queue_construct.py (QueueConstruct)
# =============================================================================

# Dead letter queue for failed messages
# CDK: sqs.Queue with retention_period=Duration.days(14)
resource "aws_sqs_queue" "dead_letter_queue" {
  message_retention_seconds = 1209600 # 14 days
}

# Main processing queue with DLQ redrive policy
# CDK: sqs.Queue with visibility_timeout=Duration.seconds(300),
#       retention_period=Duration.days(7), dead_letter_queue max_receive_count=3
resource "aws_sqs_queue" "processing_queue" {
  visibility_timeout_seconds = 300
  message_retention_seconds  = 604800 # 7 days

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter_queue.arn
    maxReceiveCount     = 3
  })
}

# =============================================================================
# Notification Layer - SNS Topic
# Converted from: constructs/notification_construct.py (NotificationConstruct)
# =============================================================================

# SNS topic for failure notifications to SRE team
# CDK: sns.Topic with display_name="Lambda Failure Notifications"
resource "aws_sns_topic" "failure_notification_topic" {
  display_name = "Lambda Failure Notifications"
}
