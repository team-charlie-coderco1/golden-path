output "repository_name" {
  description = "The ECR repository name"
  value       = module.repository.repository_name
}

output "repository_url" {
  description = "The ECR repository URL"
  value       = module.repository.repository_url
}

output "repository_arn" {
  description = "The ECR repository ARN"
  value       = module.repository.repository_arn
}

output "publish_role_arn" {
  description = "The role the service repository's build assumes to push images"
  value       = aws_iam_role.publish.arn
}
