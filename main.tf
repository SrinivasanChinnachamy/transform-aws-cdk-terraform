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

# =============================================================================
# API Layer - API Gateway and Lambda handler
# =============================================================================

# Archive the API function code for Lambda deployment
data "archive_file" "api_function_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/api_function/index.py"
  output_path = "${path.module}/lambda/api_function.zip"
}

# IAM role for the API Lambda function
resource "aws_iam_role" "api_function_role" {
  name = "api_function_role"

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

# IAM policy for the API Lambda function (SQS SendMessage + DynamoDB write)
resource "aws_iam_role_policy" "api_function_policy" {
  name = "api_function_policy"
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
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:BatchWriteItem",
          "dynamodb:DeleteItem"
        ]
        Resource = aws_dynamodb_table.metadata_table.arn
      }
    ]
  })
}

# Attach AWSLambdaBasicExecutionRole managed policy
resource "aws_iam_role_policy_attachment" "api_function_basic_execution" {
  role       = aws_iam_role.api_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# API Lambda function
resource "aws_lambda_function" "api_function" {
  function_name    = "ApiFunction"
  role             = aws_iam_role.api_function_role.arn
  handler          = "index.handler"
  runtime          = "python3.12"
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
resource "aws_api_gateway_rest_api" "data_api" {
  name        = "Data Processing API"
  description = "API for submitting data processing requests"
}

# POST method on root resource
resource "aws_api_gateway_method" "post_method" {
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  resource_id   = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method   = "POST"
  authorization = "NONE"
}

# Lambda integration for POST method
resource "aws_api_gateway_integration" "lambda_integration" {
  rest_api_id             = aws_api_gateway_rest_api.data_api.id
  resource_id             = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method             = aws_api_gateway_method.post_method.http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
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
resource "aws_api_gateway_deployment" "api_deployment" {
  rest_api_id = aws_api_gateway_rest_api.data_api.id

  depends_on = [
    aws_api_gateway_integration.lambda_integration
  ]

  lifecycle {
    create_before_destroy = true
  }
}

# API Gateway stage
resource "aws_api_gateway_stage" "api_stage" {
  deployment_id = aws_api_gateway_deployment.api_deployment.id
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  stage_name    = "prod"
}

# =============================================================================
# Worker Layer - Lambda for async processing
# =============================================================================

# Archive the Worker function code for Lambda deployment
data "archive_file" "worker_function_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/worker_function/index.py"
  output_path = "${path.module}/lambda/worker_function.zip"
}

# IAM role for the Worker Lambda function
resource "aws_iam_role" "worker_function_role" {
  name = "worker_function_role"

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

# IAM policy for the Worker Lambda function
resource "aws_iam_role_policy" "worker_function_policy" {
  name = "worker_function_policy"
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
          "dynamodb:BatchWriteItem",
          "dynamodb:DeleteItem"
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
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes"
        ]
        Resource = aws_sqs_queue.processing_queue.arn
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

# Attach AWSLambdaBasicExecutionRole managed policy
resource "aws_iam_role_policy_attachment" "worker_function_basic_execution" {
  role       = aws_iam_role.worker_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Worker Lambda function
resource "aws_lambda_function" "worker_function" {
  function_name    = "WorkerFunction"
  role             = aws_iam_role.worker_function_role.arn
  handler          = "index.handler"
  runtime          = "python3.12"
  timeout          = 300
  filename         = data.archive_file.worker_function_zip.output_path
  source_code_hash = data.archive_file.worker_function_zip.output_base64sha256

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

# SQS event source mapping for the Worker function
resource "aws_lambda_event_source_mapping" "worker_sqs_trigger" {
  event_source_arn = aws_sqs_queue.processing_queue.arn
  function_name    = aws_lambda_function.worker_function.arn
  batch_size       = 10
}
