# =============================================================================
# API Layer - IAM Role, Lambda Function, API Gateway REST API
# Converted from: constructs/api_construct.py (ApiConstruct)
# =============================================================================

# -----------------------------------------------------------------------------
# IAM Role for API Lambda Function
# -----------------------------------------------------------------------------

# Lambda execution role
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

# Attach AWSLambdaBasicExecutionRole managed policy
resource "aws_iam_role_policy_attachment" "api_function_basic_execution" {
  role       = aws_iam_role.api_function_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Inline IAM policy for SQS and DynamoDB permissions
# Converted from CDK grant methods:
#   - queue.processing_queue.grant_send_messages(api.api_function)
#   - storage.metadata_table.grant_write_data(api.api_function)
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
          "dynamodb:BatchWriteItem"
        ]
        Resource = aws_dynamodb_table.metadata_table.arn
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# Lambda Function - API Handler
# -----------------------------------------------------------------------------

# Package the Lambda function code
data "archive_file" "api_function_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/api_function/index.py"
  output_path = "${path.module}/lambda/api_function/index.zip"
}

# API Lambda function
# CDK: _lambda.Function with runtime=PYTHON_3_12, handler="index.handler", Code.from_inline(...)
resource "aws_lambda_function" "api_function" {
  function_name    = "api-function"
  filename         = data.archive_file.api_function_zip.output_path
  source_code_hash = data.archive_file.api_function_zip.output_base64sha256
  runtime          = "python3.12"
  handler          = "index.handler"
  role             = aws_iam_role.api_function_role.arn

  environment {
    variables = {
      QUEUE_URL  = aws_sqs_queue.processing_queue.url
      TABLE_NAME = aws_dynamodb_table.metadata_table.name
    }
  }
}

# -----------------------------------------------------------------------------
# API Gateway REST API
# CDK: apigw.RestApi with rest_api_name="Data Processing API"
# -----------------------------------------------------------------------------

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

# Lambda proxy integration
resource "aws_api_gateway_integration" "lambda_integration" {
  rest_api_id             = aws_api_gateway_rest_api.data_api.id
  resource_id             = aws_api_gateway_rest_api.data_api.root_resource_id
  http_method             = aws_api_gateway_method.post_method.http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.api_function.invoke_arn
}

# Allow API Gateway to invoke the Lambda function
resource "aws_lambda_permission" "api_gateway" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api_function.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.data_api.execution_arn}/*/*"
}

# API Gateway deployment
resource "aws_api_gateway_deployment" "deployment" {
  rest_api_id = aws_api_gateway_rest_api.data_api.id

  depends_on = [
    aws_api_gateway_integration.lambda_integration
  ]

  # Force redeployment when integration changes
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
resource "aws_api_gateway_stage" "stage" {
  deployment_id = aws_api_gateway_deployment.deployment.id
  rest_api_id   = aws_api_gateway_rest_api.data_api.id
  stage_name    = "prod"
}
