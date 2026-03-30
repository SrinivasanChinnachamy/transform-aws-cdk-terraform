# =============================================================================
# Queue Layer - SQS Dead Letter Queue and Processing Queue
# Converted from: constructs/queue_construct.py (QueueConstruct)
# =============================================================================

# Dead letter queue for failed messages
# CDK: sqs.Queue with retention_period=Duration.days(14)
resource "aws_sqs_queue" "dead_letter_queue" {
  name                      = "dead-letter-queue"
  message_retention_seconds = 1209600 # 14 days (14 * 86400)
}

# Main processing queue with DLQ redrive policy
# CDK: sqs.Queue with visibility_timeout=Duration.seconds(300),
#      retention_period=Duration.days(7),
#      dead_letter_queue=sqs.DeadLetterQueue(max_receive_count=3, queue=self.dlq)
resource "aws_sqs_queue" "processing_queue" {
  name                       = "processing-queue"
  visibility_timeout_seconds = 300
  message_retention_seconds  = 604800 # 7 days (7 * 86400)

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter_queue.arn
    maxReceiveCount     = 3
  })
}
