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

# =============================================================================
# API Layer - IAM Role, Lambda Function, API Gateway REST API, Lambda Integration
# Converted from: constructs/api_construct.py (ApiConstruct)
# =============================================================================

# Data source to package the API Lambda code into a zip
data "archive_file" "api_function_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/api/index.py"
  output_path = "${path.module}/lambda/api/index.zip"
}

# IAM Role for API Lambda function
# CDK creates this automatically; in Terraform we must be explicit
resource "aws_iam_role" "api_function_role" {
  name = "api-function-role"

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

# Attach basic execution role for CloudWatch Logs
resource "aws_iam_role_policy_attachment" "api_function_basic_execution" {
  role       = aws_iam_role.api_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# API Lambda function
# CDK: _lambda.Function with PYTHON_3_12 runtime, inline code
resource "aws_lambda_function" "api_function" {
  function_name    = "event-driven-api-function"
  role             = aws_iam_role.api_function_role.arn
  runtime          = "python3.12"
  handler          = "index.handler"
  filename         = data.archive_file.api_function_zip.output_path
  source_code_hash = data.archive_file.api_function_zip.output_base64sha256

  environment {
    variables = {
      QUEUE_URL  = aws_sqs_queue.processing_queue.url
      TABLE_NAME = aws_dynamodb_table.metadata_table.name
    }
  }
}

# API Gateway REST API
# CDK: apigw.RestApi with rest_api_name="Data Processing API"
resource "aws_api_gateway_rest_api" "data_api" {
  name        = "Data Processing API"
  description = "API for submitting data processing requests"
}

# API Gateway POST method on root resource
# CDK: self.api.root.add_method("POST", apigw.LambdaIntegration(self.api_function))
resource "aws_api_gateway_method" "post_method" {
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  resource_id   = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method   = "POST"
  authorization = "NONE"
}

# API Gateway Lambda integration (AWS_PROXY)
# CDK: apigw.LambdaIntegration(self.api_function)
resource "aws_api_gateway_integration" "lambda_integration" {
  rest_api_id             = aws_api_gateway_rest_api.data_api.id
  resource_id             = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method             = aws_api_gateway_method.post_method.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.api_function.invoke_arn
}

# Lambda permission for API Gateway to invoke the function
resource "aws_lambda_permission" "api_gateway_invoke" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api_function.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.data_api.execution_arn}/*/*"
}

# API Gateway deployment
# CDK auto-creates deployment; in Terraform it must be explicit
resource "aws_api_gateway_deployment" "api_deployment" {
  rest_api_id = aws_api_gateway_rest_api.data_api.id

  depends_on = [
    aws_api_gateway_method.post_method,
    aws_api_gateway_integration.lambda_integration,
  ]

  lifecycle {
    create_before_destroy = true
  }
}

# API Gateway stage (prod)
resource "aws_api_gateway_stage" "prod" {
  deployment_id = aws_api_gateway_deployment.api_deployment.id
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  stage_name    = "prod"
}

# =============================================================================
# Worker Layer - IAM Role, Worker Lambda Function, SQS Event Source Mapping
# Converted from: constructs/worker_construct.py (WorkerConstruct)
# =============================================================================

# Data source to package the Worker Lambda code into a zip
data "archive_file" "worker_function_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/worker/index.py"
  output_path = "${path.module}/lambda/worker/index.zip"
}

# IAM Role for Worker Lambda function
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

# Attach basic execution role for CloudWatch Logs
resource "aws_iam_role_policy_attachment" "worker_function_basic_execution" {
  role       = aws_iam_role.worker_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Attach SQS execution role for reading from SQS event source
# CDK auto-grants this when using SqsEventSource; in Terraform we must be explicit
resource "aws_iam_role_policy_attachment" "worker_function_sqs_execution" {
  role       = aws_iam_role.worker_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaSQSQueueExecutionRole"
}

# Worker Lambda function
# CDK: _lambda.Function with PYTHON_3_12, timeout=300s, inline code, DLQ
resource "aws_lambda_function" "worker_function" {
  function_name    = "event-driven-worker-function"
  role             = aws_iam_role.worker_function_role.arn
  runtime          = "python3.12"
  handler          = "index.handler"
  timeout          = 300
  filename         = data.archive_file.worker_function_zip.output_path
  source_code_hash = data.archive_file.worker_function_zip.output_base64sha256

  dead_letter_config {
    target_arn = aws_sqs_queue.dead_letter_queue.arn
  }

  environment {
    variables = {
      BUCKET_NAME = aws_s3_bucket.data_bucket.id
      TABLE_NAME  = aws_dynamodb_table.metadata_table.name
      TOPIC_ARN   = aws_sns_topic.failure_notification_topic.arn
    }
  }
}

# SQS Event Source Mapping - triggers Worker Lambda from processing queue
# CDK: self.worker_function.add_event_source(SqsEventSource(processing_queue, batch_size=10))
resource "aws_lambda_event_source_mapping" "worker_sqs_trigger" {
  event_source_arn = aws_sqs_queue.processing_queue.arn
  function_name    = aws_lambda_function.worker_function.arn
  batch_size       = 10
}

# =============================================================================
# IAM Policies - Converted from CDK grant_* methods in event_driven_stack.py
# =============================================================================

# 1. queue.processing_queue.grant_send_messages(api.api_function)
resource "aws_iam_role_policy" "api_function_sqs_send" {
  name = "api-function-sqs-send"
  role = aws_iam_role.api_function_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage"
        ]
        Resource = aws_sqs_queue.processing_queue.arn
      }
    ]
  })
}

# 2. storage.metadata_table.grant_write_data(api.api_function)
resource "aws_iam_role_policy" "api_function_dynamodb_write" {
  name = "api-function-dynamodb-write"
  role = aws_iam_role.api_function_role.id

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

# 3. storage.data_bucket.grant_write(worker.worker_function)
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
          "s3:PutObjectLegalHold",
          "s3:PutObjectRetention",
          "s3:PutObjectTagging",
          "s3:PutObjectVersionTagging",
          "s3:Abort*",
          "s3:DeleteObject*"
        ]
        Resource = [
          aws_s3_bucket.data_bucket.arn,
          "${aws_s3_bucket.data_bucket.arn}/*"
        ]
      }
    ]
  })
}

# 4. storage.metadata_table.grant_write_data(worker.worker_function)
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

# 5. notification.notification_topic.grant_publish(worker.worker_function)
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

# 6. Worker Lambda DLQ send permission (needed for dead_letter_config)
resource "aws_iam_role_policy" "worker_function_dlq_send" {
  name = "worker-function-dlq-send"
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
