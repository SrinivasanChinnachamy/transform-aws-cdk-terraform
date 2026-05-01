# =============================================================================
# Worker Layer - Worker Lambda, SQS Event Source, and IAM Policies
# Converted from: constructs/worker_construct.py (WorkerConstruct)
# =============================================================================

# -----------------------------------------------------------------------------
# IAM Role for Worker Lambda
# CDK creates this implicitly when creating a Lambda Function
# -----------------------------------------------------------------------------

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

resource "aws_iam_role_policy_attachment" "worker_function_basic_execution" {
  role       = aws_iam_role.worker_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# -----------------------------------------------------------------------------
# Worker Lambda Function
# CDK: _lambda.Function with inline code, PYTHON_3_12, timeout=300s,
#      dead_letter_queue=dlq, environment variables for BUCKET_NAME,
#      TABLE_NAME, TOPIC_ARN
# -----------------------------------------------------------------------------

data "archive_file" "worker_function_code" {
  type        = "zip"
  source_file = "${path.module}/lambda/worker_function/index.py"
  output_path = "${path.module}/lambda/worker_function/index.zip"
}

resource "aws_lambda_function" "worker_function" {
  function_name    = "worker-function"
  runtime          = "python3.12"
  handler          = "index.handler"
  timeout          = 300
  role             = aws_iam_role.worker_function_role.arn
  filename         = data.archive_file.worker_function_code.output_path
  source_code_hash = data.archive_file.worker_function_code.output_base64sha256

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
# CDK: worker_function.add_event_source(SqsEventSource(processing_queue, batch_size=10))
# -----------------------------------------------------------------------------

resource "aws_lambda_event_source_mapping" "worker_sqs_trigger" {
  event_source_arn = aws_sqs_queue.processing_queue.arn
  function_name    = aws_lambda_function.worker_function.arn
  batch_size       = 10
}

# -----------------------------------------------------------------------------
# IAM Policies for grant methods (from stack-level grants)
# -----------------------------------------------------------------------------

# Policy for SQS event source mapping - consume messages from processing queue
# Needed for aws_lambda_event_source_mapping to work
resource "aws_iam_role_policy" "worker_function_sqs_consume" {
  name = "worker-function-sqs-consume"
  role = aws_iam_role.worker_function_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes"
        ]
        Resource = aws_sqs_queue.processing_queue.arn
      }
    ]
  })
}

# Policy for Lambda DLQ - send failed invocation records to DLQ
resource "aws_iam_role_policy" "worker_function_sqs_dlq" {
  name = "worker-function-sqs-dlq"
  role = aws_iam_role.worker_function_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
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

# Maps CDK's storage.data_bucket.grant_write(worker.worker_function)
resource "aws_iam_role_policy" "worker_function_s3_write" {
  name = "worker-function-s3-write"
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
        Resource = "${aws_s3_bucket.data_bucket.arn}/*"
      }
    ]
  })
}

# Maps CDK's storage.metadata_table.grant_write_data(worker.worker_function)
resource "aws_iam_role_policy" "worker_function_dynamodb_write" {
  name = "worker-function-dynamodb-write"
  role = aws_iam_role.worker_function_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:DeleteItem",
          "dynamodb:BatchWriteItem"
        ]
        Resource = aws_dynamodb_table.metadata_table.arn
      }
    ]
  })
}

# Maps CDK's notification.notification_topic.grant_publish(worker.worker_function)
resource "aws_iam_role_policy" "worker_function_sns_publish" {
  name = "worker-function-sns-publish"
  role = aws_iam_role.worker_function_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sns:Publish"
        ]
        Resource = aws_sns_topic.failure_notification_topic.arn
      }
    ]
  })
}
