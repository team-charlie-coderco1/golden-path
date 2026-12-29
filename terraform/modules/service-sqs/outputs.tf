output "queue_name" {
  description = "The name of the service queue"
  value       = aws_sqs_queue.main.name
}

output "queue_arn" {
  description = "The ARN of the service queue"
  value       = aws_sqs_queue.main.arn
}

output "queue_url" {
  description = "The URL of the service queue"
  value       = aws_sqs_queue.main.id
}

output "dlq_arn" {
  description = "The ARN of the dead-letter queue"
  value       = aws_sqs_queue.dlq.arn
}

output "policy_arn" {
  description = "The ARN of the scoped SQS access policy"
  value       = aws_iam_policy.main.arn
}
