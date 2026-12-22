#!/usr/bin/env bash
# Proves the ledger works. Uses the real table, with a throwaway service name.
# Run it as a PERSON (your SSO role):  bash scripts/test-ledger.sh
#
# The front-door role can only UpdateItem, so it cannot delete the test item. The
# clean-up at the end needs your own credentials, and the script refuses to run as the
# front-door role instead of giving that role more permissions.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/ledger.sh

fail() { echo "   FAIL: $*"; exit 1; }

# expect <wanted exit code> <what we are checking> <command...>
expect() {
  local want="$1" what="$2" got
  shift 2
  "$@" >/dev/null 2>&1; got=$?
  [ "$got" = "$want" ] || fail "$what (wanted exit $want, got $got)"
  echo "   ok: $what"
}

# A short lease for the expiry test. Long enough that AWS latency cannot make the
# "still valid" check flaky, short enough that the test does not take long.
TEST_LEASE_SECONDS="${TEST_LEASE_SECONDS:-10}"
take_short() { LEDGER_LEASE_SECONDS="$TEST_LEASE_SECONDS" ledger_take_lease "$@"; }

who=$(aws sts get-caller-identity --query Arn --output text 2>&1) \
  || { echo "Cannot read your AWS identity: $who"; exit 2; }
case "$who" in
  *team-charlie-front-door*)
    echo "This test cleans up with DeleteItem. Run it with your own SSO role, not the front-door role."
    exit 2 ;;
esac

SVC="ledger-test-$(date +%s)"
OUT=$(mktemp -d)
CLEANUP_TRIED=0

cleanup() {
  [ "$CLEANUP_TRIED" = 1 ] && return 0
  CLEANUP_TRIED=1
  if aws dynamodb delete-item --region "$LEDGER_REGION" --table-name "$LEDGER_TABLE" \
       --key "{\"service\":{\"S\":\"$SVC\"}}" >/dev/null 2>"$OUT/delete.err"; then
    return 0
  fi
  echo "   FAIL: could not delete the test item: $(cat "$OUT/delete.err")"
  echo "   Delete it by hand:"
  echo "   aws dynamodb delete-item --region $LEDGER_REGION --table-name $LEDGER_TABLE --key '{\"service\":{\"S\":\"$SVC\"}}'"
  return 1
}
on_exit() { local rc=$?; cleanup || rc=1; rm -rf "$OUT"; exit "$rc"; }
trap on_exit EXIT

echo "1. two runs start together for the same service: exactly one wins, the other is refused"
( ledger_take_lease "$SVC" run-a >"$OUT/a" 2>&1; echo $? >"$OUT/a.rc" ) &
( ledger_take_lease "$SVC" run-b >"$OUT/b" 2>&1; echo $? >"$OUT/b.rc" ) &
wait
rca=$(cat "$OUT/a.rc"); rcb=$(cat "$OUT/b.rc")
if [ "$rca" = 0 ] && [ "$rcb" = 1 ]; then winner=run-a; loser=run-b
elif [ "$rca" = 1 ] && [ "$rcb" = 0 ]; then winner=run-b; loser=run-a
else
  echo "--- run-a (exit $rca):"; cat "$OUT/a"; echo "--- run-b (exit $rcb):"; cat "$OUT/b"
  fail "wanted one run to exit 0 and the other 1"
fi
echo "   ok: $winner won (exit 0), $loser was refused (exit 1)"

echo "2. the same run can take it again (a retry)"
expect 0 "$winner takes its own lease again" ledger_take_lease "$SVC" "$winner"

echo "3. a step is recorded once; a run without the lease cannot record anything"
expect 0 "first time: recorded" ledger_step_done "$SVC" create-repo "$winner"
expect 1 "second time: already done, skipped" ledger_step_done "$SVC" create-repo "$winner"
expect 3 "$loser does not hold the lease, so it is refused" ledger_step_done "$SVC" other-step "$loser"

echo "4. an expired lease can be taken, and the old owner can no longer record steps"
expect 0 "$winner releases its lease" ledger_release "$SVC" "$winner"
expect 0 "run-c takes a ${TEST_LEASE_SECONDS} second lease" take_short "$SVC" run-c
expect 1 "run-d is refused while run-c's lease is still valid" ledger_take_lease "$SVC" run-d
echo "   waiting $((TEST_LEASE_SECONDS + 2)) seconds for the lease to expire"
sleep $((TEST_LEASE_SECONDS + 2))
expect 0 "run-d takes over after the lease expired" ledger_take_lease "$SVC" run-d
expect 3 "run-c (stale) cannot record a step" ledger_step_done "$SVC" late-step run-c
expect 0 "run-d can record a step" ledger_step_done "$SVC" late-step run-d

echo "5. clean up the test item (with your credentials)"
cleanup || exit 1
echo "   ok: test item deleted"

echo "All ledger checks passed."
