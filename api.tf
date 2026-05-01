# =============================================================================
# API Layer - Lambda Function, IAM Role, and API Gateway REST API
# Converted from: constructs/api_construct.py (ApiConstruct)
# =============================================================================

# -----------------------------------------------------------------------------
# IAM Role for API Lambda
# CDK creates this implicitly when creating a Lambda Function
# -----------------------------------------------------------------------------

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

resource "aws_iam_role_policy_attachment" "api_function_basic_execution" {
  role       = aws_iam_role.api_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# -----------------------------------------------------------------------------
# API Lambda Function
# CDK: _lambda.Function with inline code, PYTHON_3_12, handler="index.handler"
# -----------------------------------------------------------------------------

data "archive_file" "api_function_code" {
  type        = "zip"
  source_file = "${path.module}/lambda/api_function/index.py"
  output_path = "${path.module}/lambda/api_function/index.zip"
}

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

# -----------------------------------------------------------------------------
# API Gateway REST API
# CDK: apigw.RestApi with POST method on root resource and Lambda integration
# -----------------------------------------------------------------------------

resource "aws_api_gateway_rest_api" "data_api" {
  name        = "Data Processing API"
  description = "API for submitting data processing requests"
}

resource "aws_api_gateway_method" "root_post" {
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  resource_id   = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "root_post_lambda" {
  rest_api_id             = aws_api_gateway_rest_api.data_api.id
  resource_id             = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method             = aws_api_gateway_method.root_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.api_function.invoke_arn
}

resource "aws_api_gateway_deployment" "data_api" {
  rest_api_id = aws_api_gateway_rest_api.data_api.id

  depends_on = [
    aws_api_gateway_method.root_post,
    aws_api_gateway_integration.root_post_lambda,
  ]
}

resource "aws_api_gateway_stage" "data_api" {
  deployment_id = aws_api_gateway_deployment.data_api.id
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  stage_name    = "prod"
}

# Allow API Gateway to invoke the Lambda function
resource "aws_lambda_permission" "api_gateway_invoke" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api_function.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.data_api.execution_arn}/*/*"
}

# -----------------------------------------------------------------------------
# IAM Policies for grant methods (from stack-level grants)
# CDK: queue.grant_send_messages(api.api_function)
# CDK: table.grant_write_data(api.api_function)
# -----------------------------------------------------------------------------

# Maps CDK's queue.processing_queue.grant_send_messages(api.api_function)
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

# Maps CDK's storage.metadata_table.grant_write_data(api.api_function)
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
