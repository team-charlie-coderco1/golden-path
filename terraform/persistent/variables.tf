variable "region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-2"
}

variable "default_tags" {
  description = "The four tags every resource carries"
  type        = map(string)
  default = {
    Team        = "platform"
    Service     = "platform"
    Environment = "shared"
    CostCentre  = "engineering"
  }
}

variable "ledger_table_name" {
  description = "Name of the front-door ledger table"
  type        = string
  default     = "linkly-front-door-ledger"
}
