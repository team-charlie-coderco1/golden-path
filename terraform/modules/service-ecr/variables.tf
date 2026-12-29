variable "service_name" {
  description = "The service name. The repository is linkly-svc-<service_name> and the role is linkly-svc-<service_name>-publish."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,38}[a-z0-9]$", var.service_name))
    error_message = "service_name may only hold lower-case letters, numbers and hyphens, and must be 2 to 40 characters."
  }
}

variable "github_org" {
  description = "The GitHub organisation that owns the service repository"
  type        = string
  default     = "team-charlie-coderco1"
}

variable "github_org_id" {
  description = "The numeric ID of the GitHub organisation, used in the login subject"
  type        = string
  default     = "368237600"
}

variable "github_repo" {
  description = "The service repository name. Leave empty to use the service name."
  type        = string
  default     = ""
}

variable "max_image_count" {
  description = "How many images to keep in the repository"
  type        = number
  default     = 10
}

variable "default_tags" {
  description = "Tags to apply to the IAM role (the provider default_tags cover everything else)"
  type        = map(string)
  default     = {}
}
