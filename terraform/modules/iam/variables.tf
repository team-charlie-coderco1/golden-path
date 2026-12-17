variable "cluster_name" {
  description = "The name of the EKS cluster"
  type        = string
}

variable "tags" {
  description = "Standard tags to assign to the resources"
  type        = map(string)
  default     = {}
}