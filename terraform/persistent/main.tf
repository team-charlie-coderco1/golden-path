# The front-door ledger. One item per service name.
#
# An item holds:
#   service        the service name (the key)
#   lease_owner    who is working on it now (the run ID)
#   lease_expires  when that lease ends (seconds since 1970)
#   step_<name>    one attribute per finished step, with the time it finished
#
# The helper scripts/ledger.sh uses conditional writes, so two runs for the
# same service cannot both hold the lease, and a step is recorded as done once.
# It does not make a step run exactly once: each step must look for what already
# exists before it creates anything.

resource "aws_dynamodb_table" "ledger" {
  name         = var.ledger_table_name
  billing_mode = "PAY_PER_REQUEST" # no idle cost, cents at our size
  hash_key     = "service"

  attribute {
    name = "service"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true
  }

  # The ledger is the memory of what exists. Losing it by accident is costly.
  deletion_protection_enabled = true

  lifecycle {
    prevent_destroy = true
  }
}
