output "role_arn" {
  description = "The ARN of the IAM role created for the pod identity"
  value       = aws_iam_role.workload.arn
}

output "association_id" {
  description = "The ID of the EKS pod identity association"
  value       = aws_eks_pod_identity_association.workload.association_id
}