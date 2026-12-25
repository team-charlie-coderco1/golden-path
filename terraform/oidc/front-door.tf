# The front door's AWS role (FD-01).
#
# The front door workflow runs from main (workflow_dispatch). It needs to write ONE
# thing in AWS: items in the ledger table. So this role can do ONE thing:
# dynamodb:UpdateItem on that one table. No read, no delete, no other service.
#
# The table is created by terraform/persistent (applied by a person). This policy only
# names the table, so it can be applied before the table exists.

data "aws_caller_identity" "front_door" {}

locals {
  # Must match ledger_table_name in terraform/persistent/variables.tf.
  front_door_ledger_table = "linkly-front-door-ledger"
  front_door_ledger_arn   = "arn:aws:dynamodb:eu-west-2:${data.aws_caller_identity.front_door.account_id}:table/${local.front_door_ledger_table}"
}

resource "aws_iam_role" "front_door" {
  name = "team-charlie-front-door"

  # Same trust as the apply role: this repo, main branch only.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = "${local.github_subject}:ref:refs/heads/main"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "front_door_ledger" {
  name = "team-charlie-front-door-ledger"
  role = aws_iam_role.front_door.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "LedgerUpdateItemOnly"
        Effect   = "Allow"
        Action   = ["dynamodb:UpdateItem"]
        Resource = local.front_door_ledger_arn
      }
    ]
  })
}
