#!/usr/bin/env bash
# Proves the ledger works. Uses the real table, with a throwaway service name.
# Run:  bash scripts/test-ledger.sh
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/ledger.sh

SVC="ledger-test-$(date +%s)"
OUT=$(mktemp -d); trap 'rm -rf "$OUT"' EXIT

echo "1. two runs start together for the same service: exactly one wins"
( ledger_take_lease "$SVC" run-a >"$OUT/a" 2>&1; echo $? >"$OUT/a.rc" ) &
( ledger_take_lease "$SVC" run-b >"$OUT/b" 2>&1; echo $? >"$OUT/b.rc" ) &
wait
wins=0
for r in a b; do [ "$(cat "$OUT/$r.rc")" = 0 ] && wins=$((wins + 1)); done
[ "$wins" = 1 ] && echo "   ok (one winner)" || { echo "   FAIL: $wins winners"; exit 1; }

winner=run-a; [ "$(cat "$OUT/b.rc")" = 0 ] && winner=run-b

echo "2. the same run can take it again (a retry)"
ledger_take_lease "$SVC" "$winner" >/dev/null && echo "   ok" || { echo "   FAIL"; exit 1; }

echo "3. a step is recorded once, and the second time it is skipped"
ledger_step_done "$SVC" create-repo >/dev/null && echo "   first time: ok" || { echo "   FAIL first"; exit 1; }
ledger_step_done "$SVC" create-repo >/dev/null; rc=$?
[ "$rc" = 1 ] && echo "   second time: skipped, ok" || { echo "   FAIL: second time returned $rc"; exit 1; }

echo "4. an expired lease can be taken by the next run"
ledger_release "$SVC" "$winner" >/dev/null 2>&1 || true
LEDGER_LEASE_SECONDS=1 ledger_take_lease "$SVC" run-c >/dev/null && sleep 3
ledger_take_lease "$SVC" run-d >/dev/null && echo "   ok" || { echo "   FAIL"; exit 1; }

echo "5. clean up the test item"
aws dynamodb delete-item --region "$LEDGER_REGION" --table-name "$LEDGER_TABLE" \
  --key "{\"service\":{\"S\":\"$SVC\"}}" && echo "   ok"
echo "All ledger checks passed."
