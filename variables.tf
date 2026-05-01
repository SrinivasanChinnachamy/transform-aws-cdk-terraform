variable "aws_region" {
  description = "AWS region for all resources (replaces CDK_DEFAULT_REGION environment variable)"
  type        = string
  default     = "us-east-1"
}
