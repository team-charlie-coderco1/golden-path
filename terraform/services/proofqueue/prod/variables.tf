variable "aws_region" {
  description = "The AWS region to deploy resources in"
  type        = string
  default     = "eu-west-2"
}

variable "queue_name" {
  description = "The name of the service SQS queue (the dead-letter queue adds -dlq)"
  type        = string
}

variable "default_tags" {
  description = "Default tags to apply to all resources"
  type        = map(string)

  default = {
    Team        = "platform"
    Service     = "example"
    Environment = "dev"
    CostCentre  = "engineering"
  }

  validation {
    condition = alltrue([
      for key in ["Team", "Service", "Environment", "CostCentre"] : trimspace(lookup(var.default_tags, key, "")) != ""
    ])
    error_message = "The tags 'Team', 'Service', 'Environment', and 'CostCentre' must all be provided and non-empty."
  }
}
