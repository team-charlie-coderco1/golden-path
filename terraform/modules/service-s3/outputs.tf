output "bucket_name" {
  description = "The name of the service S3 bucket"
  value       = aws_s3_bucket.main.bucket
}

output "bucket_arn" {
  description = "The ARN of the service S3 bucket"
  value       = aws_s3_bucket.main.arn
}

output "policy_arn" {
  description = "The ARN of the scoped S3 access policy"
  value       = aws_iam_policy.main.arn
}
