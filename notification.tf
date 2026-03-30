# =============================================================================
# Notification Layer - SNS Topic for Failure Alerts
# Converted from: constructs/notification_construct.py (NotificationConstruct)
# =============================================================================

# SNS topic for failure notifications to SRE team
# CDK: sns.Topic with display_name="Lambda Failure Notifications"
resource "aws_sns_topic" "failure_notification_topic" {
  name         = "failure-notification-topic"
  display_name = "Lambda Failure Notifications"
}
