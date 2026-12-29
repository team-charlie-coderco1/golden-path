output "repository_url" {
  value = module.service_ecr.repository_url
}

output "publish_role_arn" {
  value = module.service_ecr.publish_role_arn
}
