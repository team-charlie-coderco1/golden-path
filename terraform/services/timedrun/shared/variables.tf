variable "aws_region" {
  description = "The AWS region to deploy resources in"
  type        = string
  default     = "eu-west-2"
}

variable "service_name" {
  description = "The service name (the repository is linkly-svc-<name>)"
  type        = string
}

variable "default_tags" {
  description = "Default tags to apply to all resources"
  type        = map(string)

  default = {
    Team        = "platform"
    Service     = "example"
    Environment = "shared"
    CostCentre  = "engineering"
  }

  validation {
    condition = alltrue([
      for key in ["Team", "Service", "Environment", "CostCentre"] : trimspace(lookup(var.default_tags, key, "")) != ""
    ])
    error_message = "The tags 'Team', 'Service', 'Environment', and 'CostCentre' must all be provided and non-empty."
  }
}
