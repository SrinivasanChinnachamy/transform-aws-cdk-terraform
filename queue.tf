# =============================================================================
# Queue Layer - SQS Dead Letter Queue and Processing Queue
# Converted from: constructs/queue_construct.py (QueueConstruct)
# =============================================================================

# Dead letter queue for failed messages
# CDK: sqs.Queue with retention_period=Duration.days(14)
resource "aws_sqs_queue" "dead_letter_queue" {
  name                      = "dead-letter-queue"
  message_retention_seconds = 1209600 # 14 days in seconds (Duration.days(14))
}

# Main processing queue
# CDK: sqs.Queue with visibility_timeout=Duration.seconds(300),
#      retention_period=Duration.days(7), dead_letter_queue config
resource "aws_sqs_queue" "processing_queue" {
  name                       = "processing-queue"
  visibility_timeout_seconds = 300    # Duration.seconds(300)
  message_retention_seconds  = 604800 # 7 days in seconds (Duration.days(7))

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter_queue.arn
    maxReceiveCount     = 3
  })
}
