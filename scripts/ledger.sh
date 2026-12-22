#!/usr/bin/env bash
# Front-door ledger helper. Source it, then call the functions:
#
#   source scripts/ledger.sh
#   ledger_take_lease  orders  "$GITHUB_RUN_ID"      # 0 = you hold it, 1 = someone else does
#   ledger_step_done   orders  create-repo           # 0 = first time, 1 = already done
#   ledger_release     orders  "$GITHUB_RUN_ID"
#
# Every write is conditional, so a second run cannot create anything twice.
# Needs: aws cli, and permission on the ledger table only.

LEDGER_TABLE="${LEDGER_TABLE:-linkly-front-door-ledger}"
LEDGER_REGION="${LEDGER_REGION:-eu-west-2}"
LEDGER_LEASE_SECONDS="${LEDGER_LEASE_SECONDS:-600}"   # a lease lasts 10 minutes

_ledger_check_name() {
  # Letters, numbers and - only, so a name cannot break the expressions below.
  [[ "$1" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "ledger: bad name: $1" >&2; return 2; }
}

# Take the lease for a service.
# Wins if nobody holds it, the old lease has expired, or you already hold it (a retry).
ledger_take_lease() {
  local service="$1" owner="$2" now expires out
  _ledger_check_name "$service" || return 2
  now=$(date +%s)
  expires=$((now + LEDGER_LEASE_SECONDS))

  if out=$(aws dynamodb update-item \
      --region "$LEDGER_REGION" --table-name "$LEDGER_TABLE" \
      --key "{\"service\":{\"S\":\"$service\"}}" \
      --update-expression "SET lease_owner = :o, lease_expires = :e" \
      --condition-expression "attribute_not_exists(lease_owner) OR lease_expires < :n OR lease_owner = :o" \
      --expression-attribute-values "{\":o\":{\"S\":\"$owner\"},\":e\":{\"N\":\"$expires\"},\":n\":{\"N\":\"$now\"}}" 2>&1); then
    echo "ledger: lease taken for $service by $owner"
    return 0
  fi

  if grep -q ConditionalCheckFailedException <<<"$out"; then
    echo "ledger: $service is being handled by another run" >&2
    return 1
  fi
  echo "ledger: error: $out" >&2
  return 2
}

# Mark a step as done. Succeeds only the first time.
ledger_step_done() {
  local service="$1" step="$2" now out
  _ledger_check_name "$service" || return 2
  _ledger_check_name "$step" || return 2
  now=$(date +%s)

  if out=$(aws dynamodb update-item \
      --region "$LEDGER_REGION" --table-name "$LEDGER_TABLE" \
      --key "{\"service\":{\"S\":\"$service\"}}" \
      --update-expression "SET #s = :t" \
      --condition-expression "attribute_not_exists(#s)" \
      --expression-attribute-names "{\"#s\":\"step_${step//-/_}\"}" \
      --expression-attribute-values "{\":t\":{\"N\":\"$now\"}}" 2>&1); then
    echo "ledger: $service step $step recorded"
    return 0
  fi

  if grep -q ConditionalCheckFailedException <<<"$out"; then
    echo "ledger: $service step $step was already done, skipping"
    return 1
  fi
  echo "ledger: error: $out" >&2
  return 2
}

# Release the lease. Only the owner can.
ledger_release() {
  local service="$1" owner="$2" out
  _ledger_check_name "$service" || return 2

  if out=$(aws dynamodb update-item \
      --region "$LEDGER_REGION" --table-name "$LEDGER_TABLE" \
      --key "{\"service\":{\"S\":\"$service\"}}" \
      --update-expression "REMOVE lease_owner, lease_expires" \
      --condition-expression "lease_owner = :o" \
      --expression-attribute-values "{\":o\":{\"S\":\"$owner\"}}" 2>&1); then
    echo "ledger: lease released for $service"
    return 0
  fi
  echo "ledger: could not release (not the owner, or already expired)" >&2
  return 1
}
