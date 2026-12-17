variable "repository_name" {
  description = "The name of the ECR repository"
  type        = string
}

variable "max_image_count" {
  description = "The maximum number of images to retain in the ECR repository"
  type        = number
  default     = 10
}