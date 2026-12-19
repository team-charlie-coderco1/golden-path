variable "cluster_name" {
  description = "The name of the EKS cluster"
  type        = string
}

variable "namespace" {
  description = "The Kubernetes namespace"
  type        = string
}

variable "service_account" {
  description = "The Kubernetes service account"
  type        = string
}

variable "role_name" {
  description = "The name of the IAM role to create"
  type        = string
}

variable "policy_arns" {
  description = "The list of IAM policy ARNs to attach to the workload role"
  type        = list(string)
  default     = []
}

variable "eks_cluster_arn" {
  description = "The ARN of the EKS cluster"
  type        = string
}

variable "default_tags" {
  description = "Tags to apply to the IAM role"
  type        = map(string)
  default     = {}
}

variable "permissions_boundary_arn" {
  description = "The ARN of the permissions boundary to apply to the IAM role"
  type        = string
  default     = null
}

variable "named_policy_arns" {
  description = "IAM policy ARNs indexed by stable names known during planning"
  type        = map(string)
  default     = {}
}

variable "inline_policy_json" {
  description = "Optional inline IAM policy (JSON) for this workload role"
  type        = string
  default     = null
}
