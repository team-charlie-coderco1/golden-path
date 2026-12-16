variable "bucket_name" {
  description = "The globally unique name of the service S3 bucket"
  type        = string

  validation {
    condition = (
      length(var.bucket_name) <= 63 &&
      can(regex("^linkly-svc-[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.bucket_name))
    )
    error_message = "The bucket name must start with linkly-svc-, contain only lowercase letters, numbers and hyphens, end with a letter or number, and not exceed 63 characters."
  }
}
