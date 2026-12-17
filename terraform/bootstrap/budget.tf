locals {
  budget_name       = "golden-path-project-budget"
  budget_amount     = 200
  budget_currency   = "USD"
  budget_thresholds = [20, 40, 60, 80, 100]
}

resource "aws_budgets_budget" "project" {
  name         = local.budget_name
  budget_type  = "COST"
  limit_amount = local.budget_amount
  limit_unit   = local.budget_currency
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = local.budget_thresholds

    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = var.budget_alert_emails
    }
  }

  # Warns when AWS predicts we will pass the limit, before we actually do.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.budget_alert_emails
  }
}


variable "budget_alert_emails" {
  description = "List of email addresses to receive budget alerts"
  type        = list(string)
}

