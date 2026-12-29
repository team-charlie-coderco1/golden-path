variable "queue_name" {
  description = "The name of the service queue. The dead-letter queue is named <queue_name>-dlq"

  type = string

  validation {
    condition = (
      length(var.queue_name) <= 70 &&
      can(regex("^linkly-svc-[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.queue_name))
    )
    error_message = "The queue name must start with linkly-svc-, contain only lowercase letters, numbers and hyphens, end with a letter or number, and not exceed 70 characters."
  }
}

variable "max_receive_count" {
  description = "How many times a message is delivered before it moves to the dead-letter queue"
  type        = number
  default     = 5
}

variable "visibility_timeout_seconds" {
  description = "How long a received message stays hidden from other consumers"
  type        = number
  default     = 30
}
