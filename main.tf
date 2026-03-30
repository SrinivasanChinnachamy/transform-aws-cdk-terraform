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

# =============================================================================
# Queue Layer - SQS for Async Processing
# Source: constructs/queue_construct.py
# =============================================================================

# Dead letter queue for failed messages
# CDK: sqs.Queue(retention_period=Duration.days(14))
resource "aws_sqs_queue" "dead_letter_queue" {
  message_retention_seconds = 1209600 # 14 days in seconds
}

# Main processing queue
# CDK: sqs.Queue(visibility_timeout=Duration.seconds(300),
#       retention_period=Duration.days(7),
#       dead_letter_queue=sqs.DeadLetterQueue(max_receive_count=3, queue=dlq))
resource "aws_sqs_queue" "processing_queue" {
  visibility_timeout_seconds = 300    # Duration.seconds(300)
  message_retention_seconds  = 604800 # 7 days in seconds

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter_queue.arn
    maxReceiveCount     = 3
  })
}

# =============================================================================
# Notification Layer - SNS for Failure Alerts
# Source: constructs/notification_construct.py
# =============================================================================

# SNS topic for failure notifications to SRE team
# CDK: sns.Topic(display_name="Lambda Failure Notifications")
resource "aws_sns_topic" "failure_notification_topic" {
  display_name = "Lambda Failure Notifications"
}
