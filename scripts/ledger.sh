#!/usr/bin/env bash
# Front-door ledger helper. Source it, then call the functions:
#
#   source scripts/ledger.sh
#   ledger_take_lease  orders  "$GITHUB_RUN_ID"                 # 0 you hold it, 1 someone else does
#   ledger_step_done   orders  create-repo  "$GITHUB_RUN_ID"    # 0 recorded, 1 already done, 3 lease lost
#   ledger_release     orders  "$GITHUB_RUN_ID"                 # 0 released, 1 not the owner
#
# Exit codes: 2 always means a real error (bad name, no permission, AWS down). Stop on 2.
# Codes 1 and 3 are normal answers, not crashes. If your script uses set -e, call the
# functions like this so they do not stop it:   ledger_step_done ... || rc=$?
#
# Every write is conditional, so two runs cannot both win the lease, and a step is
# recorded once.
#
# WHAT THIS DOES NOT GUARANTEE (read this before writing a provisioning step):
#   The ledger records that a step is DONE. It cannot make the step itself happen
#   exactly once. If a run creates something and then dies before calling
#   ledger_step_done, the next run will do the step again. So every step that creates
#   something outside the ledger (a branch, a repo, a PR) must first look for it and
#   reuse it if it exists, and only then call ledger_step_done.
#
# Clocks: expiry uses the clock of the machine that takes the lease. Leases are
# minutes long, so a few seconds of drift between runners does not matter.
#
# Needs: aws cli, and dynamodb:UpdateItem on the ledger table only.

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

# Does this owner still hold a lease that has not expired?  0 yes, 1 no, 2 error.
# Used only to explain why a step write was refused. It writes one harmless
# attribute (lease_checked_at), so the front-door role needs nothing but UpdateItem.
_ledger_holds_lease() {
  local service="$1" owner="$2" now out
  now=$(date +%s)
  if out=$(aws dynamodb update-item \
      --region "$LEDGER_REGION" --table-name "$LEDGER_TABLE" \
      --key "{\"service\":{\"S\":\"$service\"}}" \
      --update-expression "SET lease_checked_at = :n" \
      --condition-expression "lease_owner = :o AND lease_expires >= :n" \
      --expression-attribute-values "{\":o\":{\"S\":\"$owner\"},\":n\":{\"N\":\"$now\"}}" 2>&1); then
    return 0
  fi
  grep -q ConditionalCheckFailedException <<<"$out" && return 1
  echo "ledger: error: $out" >&2
  return 2
}

# Mark a step as done. Needs the lease owner, and the lease must still be valid.
#   0 = recorded now (first time)
#   1 = already done earlier, skip it
#   3 = you no longer hold the lease (it expired or another run took it): STOP,
#       do not carry on with later steps
#   2 = real error
ledger_step_done() {
  local service="$1" step="$2" owner="${3:-}" now out held
  _ledger_check_name "$service" || return 2
  _ledger_check_name "$step" || return 2
  [ -n "$owner" ] || { echo "ledger: step_done needs the lease owner" >&2; return 2; }
  now=$(date +%s)

  # One atomic write: you hold a live lease AND the step is not recorded yet.
  if out=$(aws dynamodb update-item \
      --region "$LEDGER_REGION" --table-name "$LEDGER_TABLE" \
      --key "{\"service\":{\"S\":\"$service\"}}" \
      --update-expression "SET #s = :n" \
      --condition-expression "lease_owner = :o AND lease_expires >= :n AND attribute_not_exists(#s)" \
      --expression-attribute-names "{\"#s\":\"step_${step//-/_}\"}" \
      --expression-attribute-values "{\":o\":{\"S\":\"$owner\"},\":n\":{\"N\":\"$now\"}}" 2>&1); then
    echo "ledger: $service step $step recorded"
    return 0
  fi

  if ! grep -q ConditionalCheckFailedException <<<"$out"; then
    echo "ledger: error: $out" >&2
    return 2
  fi

  # The write was refused. Say which reason it was.
  # (if/else so a "no" answer does not stop a caller that runs with set -e)
  if _ledger_holds_lease "$service" "$owner"; then held=0; else held=$?; fi
  case "$held" in
    0) echo "ledger: $service step $step was already done, skipping"; return 1 ;;
    1) echo "ledger: $owner no longer holds the lease for $service, stop" >&2; return 3 ;;
    *) return 2 ;;
  esac
}

# Release the lease. Only the owner can.  0 released, 1 not the owner, 2 error.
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
  if grep -q ConditionalCheckFailedException <<<"$out"; then
    echo "ledger: could not release (not the owner, or already released)" >&2
    return 1
  fi
  echo "ledger: error: $out" >&2
  return 2
}
