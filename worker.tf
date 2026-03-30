# =============================================================================
# Worker Layer - IAM Role, Lambda Function, SQS Event Source Mapping
# Converted from: constructs/worker_construct.py (WorkerConstruct)
# =============================================================================

# -----------------------------------------------------------------------------
# IAM Role for Worker Lambda Function
# -----------------------------------------------------------------------------

# Lambda execution role
resource "aws_iam_role" "worker_function_role" {
  name = "worker-function-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

# Attach AWSLambdaBasicExecutionRole managed policy
resource "aws_iam_role_policy_attachment" "worker_function_basic_execution" {
  role       = aws_iam_role.worker_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Attach AWSLambdaSQSQueueExecutionRole managed policy
# Needed for SQS event source mapping to poll the queue
resource "aws_iam_role_policy_attachment" "worker_function_sqs_execution" {
  role       = aws_iam_role.worker_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaSQSQueueExecutionRole"
}

# Inline IAM policy for S3, DynamoDB, SNS, and SQS DLQ permissions
# Converted from CDK grant methods:
#   - storage.data_bucket.grant_write(worker.worker_function)
#   - storage.metadata_table.grant_write_data(worker.worker_function)
#   - notification.notification_topic.grant_publish(worker.worker_function)
#   - DLQ send message permission for Lambda dead letter config
resource "aws_iam_role_policy" "worker_function_policy" {
  name = "worker-function-policy"
  role = aws_iam_role.worker_function_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:PutObjectAcl",
          "s3:AbortMultipartUpload"
        ]
        Resource = [
          aws_s3_bucket.data_bucket.arn,
          "${aws_s3_bucket.data_bucket.arn}/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:BatchWriteItem"
        ]
        Resource = aws_dynamodb_table.metadata_table.arn
      },
      {
        Effect = "Allow"
        Action = [
          "sns:Publish"
        ]
        Resource = aws_sns_topic.failure_notification_topic.arn
      },
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage"
        ]
        Resource = aws_sqs_queue.dead_letter_queue.arn
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# Lambda Function - Worker Handler
# -----------------------------------------------------------------------------

# Package the Lambda function code
data "archive_file" "worker_function_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/worker_function/index.py"
  output_path = "${path.module}/lambda/worker_function/index.zip"
}

# Worker Lambda function
# CDK: _lambda.Function with runtime=PYTHON_3_12, handler="index.handler",
#      timeout=Duration.seconds(300), Code.from_inline(...), dead_letter_queue=dlq
resource "aws_lambda_function" "worker_function" {
  function_name    = "worker-function"
  filename         = data.archive_file.worker_function_zip.output_path
  source_code_hash = data.archive_file.worker_function_zip.output_base64sha256
  runtime          = "python3.12"
  handler          = "index.handler"
  timeout          = 300
  role             = aws_iam_role.worker_function_role.arn

  environment {
    variables = {
      BUCKET_NAME = aws_s3_bucket.data_bucket.id
      TABLE_NAME  = aws_dynamodb_table.metadata_table.name
      TOPIC_ARN   = aws_sns_topic.failure_notification_topic.arn
    }
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.dead_letter_queue.arn
  }
}

# -----------------------------------------------------------------------------
# SQS Event Source Mapping
# CDK: lambda_event_sources.SqsEventSource(processing_queue, batch_size=10)
# -----------------------------------------------------------------------------

resource "aws_lambda_event_source_mapping" "worker_sqs_trigger" {
  event_source_arn = aws_sqs_queue.processing_queue.arn
  function_name    = aws_lambda_function.worker_function.arn
  batch_size       = 10
}
