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

# =============================================================================
# API Layer - API Gateway and Lambda Handler
# Source: constructs/api_construct.py
# =============================================================================

# IAM Role for API Lambda function
# CDK auto-creates this role; in Terraform it must be explicit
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

# Archive the inline API Lambda code into a zip
# CDK: _lambda.Code.from_inline(...) → data "archive_file" with source_content
data "archive_file" "api_function_code" {
  type             = "zip"
  output_path      = "${path.module}/lambda_api_function.zip"
  source_content   = <<-EOF
import json
import boto3
import uuid
import os
from datetime import datetime

sqs = boto3.client('sqs')
dynamodb = boto3.client('dynamodb')

def handler(event, context):
    try:
        body = json.loads(event.get('body', '{}'))
        request_id = str(uuid.uuid4())

        # Store metadata in DynamoDB
        dynamodb.put_item(
            TableName=os.environ['TABLE_NAME'],
            Item={
                'requestId': {'S': request_id},
                'status': {'S': 'pending'},
                'data': {'S': json.dumps(body)},
                'timestamp': {'S': datetime.now().isoformat()}
            }
        )

        # Send to SQS for async processing
        sqs.send_message(
            QueueUrl=os.environ['QUEUE_URL'],
            MessageBody=json.dumps({
                'requestId': request_id,
                'data': body
            })
        )

        return {
            'statusCode': 202,
            'body': json.dumps({'requestId': request_id, 'status': 'accepted'})
        }
    except Exception as e:
        return {
            'statusCode': 500,
            'body': json.dumps({'error': str(e)})
        }
EOF
  source_content_filename = "index.py"
}

# API Lambda function
# CDK: _lambda.Function(runtime=PYTHON_3_12, handler="index.handler", code=Code.from_inline(...))
resource "aws_lambda_function" "api_function" {
  function_name    = "api-function"
  runtime          = "python3.12"
  handler          = "index.handler"
  role             = aws_iam_role.api_function_role.arn
  filename         = data.archive_file.api_function_code.output_path
  source_code_hash = data.archive_file.api_function_code.output_base64sha256

  environment {
    variables = {
      QUEUE_URL  = aws_sqs_queue.processing_queue.url
      TABLE_NAME = aws_dynamodb_table.metadata_table.name
    }
  }
}

# API Gateway REST API
# CDK: apigw.RestApi(rest_api_name="Data Processing API", description="...")
resource "aws_api_gateway_rest_api" "data_api" {
  name        = "Data Processing API"
  description = "API for submitting data processing requests"
}

# POST method on root resource
# CDK: self.api.root.add_method("POST", apigw.LambdaIntegration(self.api_function))
resource "aws_api_gateway_method" "post_method" {
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  resource_id   = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method   = "POST"
  authorization = "NONE"
}

# Lambda integration (AWS_PROXY)
# CDK: apigw.LambdaIntegration(self.api_function)
resource "aws_api_gateway_integration" "lambda_integration" {
  rest_api_id             = aws_api_gateway_rest_api.data_api.id
  resource_id             = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method             = aws_api_gateway_method.post_method.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.api_function.invoke_arn
}

# API Gateway deployment
resource "aws_api_gateway_deployment" "api_deployment" {
  rest_api_id = aws_api_gateway_rest_api.data_api.id

  depends_on = [
    aws_api_gateway_method.post_method,
    aws_api_gateway_integration.lambda_integration,
  ]

  # Force new deployment when integration changes
  triggers = {
    redeployment = sha1(jsonencode([
      aws_api_gateway_method.post_method.id,
      aws_api_gateway_integration.lambda_integration.id,
    ]))
  }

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

# Lambda permission for API Gateway to invoke the function
resource "aws_lambda_permission" "api_gateway_invoke" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api_function.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.data_api.execution_arn}/*/*"
}

# =============================================================================
# Worker Layer - Processing Lambda with SQS Trigger
# Source: constructs/worker_construct.py
# =============================================================================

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

# Archive the inline Worker Lambda code into a zip
# CDK: _lambda.Code.from_inline(...) → data "archive_file" with source_content
data "archive_file" "worker_function_code" {
  type             = "zip"
  output_path      = "${path.module}/lambda_worker_function.zip"
  source_content   = <<-EOF
import json
import boto3
import os
import time

s3 = boto3.client('s3')
dynamodb = boto3.client('dynamodb')
sns = boto3.client('sns')

def handler(event, context):
    for record in event['Records']:
        try:
            message = json.loads(record['body'])
            request_id = message['requestId']
            data = message['data']

            # Simulate processing
            time.sleep(2)
            result = f"Processed: {json.dumps(data)}"

            # Store result in S3
            s3.put_object(
                Bucket=os.environ['BUCKET_NAME'],
                Key=f"results/{request_id}.json",
                Body=json.dumps({'result': result, 'requestId': request_id})
            )

            # Update status in DynamoDB
            dynamodb.update_item(
                TableName=os.environ['TABLE_NAME'],
                Key={'requestId': {'S': request_id}},
                UpdateExpression='SET #status = :status, #result = :result',
                ExpressionAttributeNames={'#status': 'status', '#result': 'result'},
                ExpressionAttributeValues={
                    ':status': {'S': 'completed'},
                    ':result': {'S': f"s3://{os.environ['BUCKET_NAME']}/results/{request_id}.json"}
                }
            )

        except Exception as e:
            error_msg = f"Error processing request {message.get('requestId', 'unknown')}: {str(e)}"
            print(error_msg)

            # Notify SRE team about failure
            sns.publish(
                TopicArn=os.environ['TOPIC_ARN'],
                Subject='Lambda Processing Failure - Action Required',
                Message=f"Request ID: {message.get('requestId', 'unknown')}\nError: {str(e)}\nMessage: {json.dumps(message)}"
            )
            raise

    return {'statusCode': 200}
EOF
  source_content_filename = "index.py"
}

# Worker Lambda function
# CDK: _lambda.Function(runtime=PYTHON_3_12, handler="index.handler",
#       timeout=Duration.seconds(300), dead_letter_queue=dlq)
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

# SQS event source mapping for Worker Lambda
# CDK: add_event_source(SqsEventSource(processing_queue, batch_size=10))
resource "aws_lambda_event_source_mapping" "worker_sqs_trigger" {
  event_source_arn = aws_sqs_queue.processing_queue.arn
  function_name    = aws_lambda_function.worker_function.arn
  batch_size       = 10
}

# =============================================================================
# IAM Policies - Explicit permissions converted from CDK grant methods
# Source: event_driven_stack.py grant calls
# =============================================================================

# API Lambda function permissions
# CDK: queue.processing_queue.grant_send_messages(api.api_function)
# CDK: storage.metadata_table.grant_write_data(api.api_function)
resource "aws_iam_role_policy" "api_function_policy" {
  name = "api-function-policy"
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
          "dynamodb:DeleteItem",
          "dynamodb:BatchWriteItem"
        ]
        Resource = aws_dynamodb_table.metadata_table.arn
      }
    ]
  })
}

# Worker Lambda function permissions
# CDK: storage.data_bucket.grant_write(worker.worker_function)
# CDK: storage.metadata_table.grant_write_data(worker.worker_function)
# CDK: notification.notification_topic.grant_publish(worker.worker_function)
# Plus: SQS permissions for event source mapping and DLQ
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
          "s3:PutObjectTagging",
          "s3:AbortMultipartUpload",
          "s3:DeleteObject",
          "s3:DeleteObjectVersion"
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
          "dynamodb:DeleteItem",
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
