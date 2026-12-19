variable "vpc_name" {
  description = "The name of the VPC"
  type        = string
}

variable "vpc_cidr" {
  description = "The CIDR block for the VPC"
  type        = string
}

variable "aws_region" {
  description = "The AWS region to deploy resources in"
  type        = string
}

variable "availability_zones" {
  description = "The availability zones for the VPC"
  type        = list(string)
}

variable "public_subnet_cidrs" {
  description = "The CIDR blocks for the public subnets"
  type        = list(string)
}

variable "private_subnet_cidrs" {
  description = "The CIDR blocks for the private subnets"
  type        = list(string)
}

variable "cluster_name" {
  description = "The name of the EKS cluster"
  type        = string
}

variable "cluster_version" {
  description = "The version of the EKS cluster"
  type        = string
}

variable "public_access_cidrs" {
  description = "The CIDR blocks allowed to access the EKS cluster"
  type        = list(string)
  sensitive   = true

  validation {
    condition     = !contains(var.public_access_cidrs, "0.0.0.0/0")
    error_message = "The public_access_cidrs cannot include 0.0.0.0/0."
  }
}

variable "instance_types" {
  description = "The instance types for the EKS nodes"
  type        = list(string)
}

variable "capacity_type" {
  description = "The capacity type for the EKS nodes (e.g., ON_DEMAND or SPOT)"
  type        = string
}

variable "desired_size" {
  description = "The desired number of EKS nodes"
  type        = number
}

variable "max_size" {
  description = "The maximum number of EKS nodes"
  type        = number
}

variable "min_size" {
  description = "The minimum number of EKS nodes"
  type        = number
}

variable "max_unavailable" {
  description = "The maximum number of unavailable nodes during an update"
  type        = number
}

variable "pod_identity_namespace" {
  description = "The namespace for the pod identity"
  type        = string
}

variable "pod_identity_role_name" {
  description = "The name of the IAM role for the pod identity"
  type        = string
}

variable "pod_identity_service_account" {
  description = "The service account for the pod identity"
  type        = string
}

variable "default_tags" {
  description = "Default tags to apply to all resources"
  type        = map(string)

  default = {
    Team        = "platform"
    Service     = "platform"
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

variable "admin_principal_arns" {
  description = "The ARNs of the admin principals for the EKS cluster"
  type        = list(string)
}

variable "route53_zone_id" {
  description = "Hosted zone cert-manager may change records in (DNS-01 challenge)"
  type        = string
  default     = "Z06302521ATROHEMMNL9J"
}
