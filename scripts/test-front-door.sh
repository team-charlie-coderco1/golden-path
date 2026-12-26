#!/usr/bin/env bash
# Runs the front door against FAKE GitHub and DynamoDB endpoints (tests/fakes), so anyone can
# reproduce the evidence on a laptop with no AWS or GitHub access. It proves the logic.
# It does NOT prove the real GitHub App, the real ledger or the real cluster.
# Run:  bash scripts/test-front-door.sh        Needs: bash, python3, curl, jq
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD

FAKE_DIR=$(mktemp -d); export FAKE_DIR
mkdir -p "$FAKE_DIR/bin"; cp tests/fakes/aws "$FAKE_DIR/bin/aws"; chmod +x "$FAKE_DIR/bin/aws"
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
python3 tests/fakes/ghfake.py "$PORT" >"$FAKE_DIR/gh.log" 2>&1 &
GHPID=$!
trap 'kill $GHPID 2>/dev/null; rm -rf "$FAKE_DIR"' EXIT
export PATH="$FAKE_DIR/bin:$PATH" GITHUB_API_URL="http://127.0.0.1:$PORT" GH_TOKEN=fake ISSUE_TOKEN=fake
export GITHUB_REPOSITORY=o/r GITHUB_STEP_SUMMARY="$FAKE_DIR/summary.md"
for _ in $(seq 20); do curl -s -o /dev/null "$GITHUB_API_URL/" && break; sleep 0.2; done

fail() { echo "   FAIL: $*"; exit 1; }
ok()   { echo "   ok: $*"; }
state()    { curl -s -H "Authorization: Bearer x" "$GITHUB_API_URL/repos/o/r/_state" | jq -r "$1"; }
comments() { curl -s -H "Authorization: Bearer x" "$GITHUB_API_URL/repos/o/r/_comments" | jq -r ".\"$1\"[]?"; }
fd()    { SERVICE_NAME=$1 TEAM=payments OWNER=me RUN_ID=$2 FAIL_AFTER=${3:-} bash scripts/front-door.sh; }
issue() { ISSUE_NUMBER=$1 RUN_ID=$2 FAIL_AFTER=${3:-} bash scripts/front-door-issue.sh; }
# Like issue(), but keeps what it printed and its exit code, to show them when a check fails.
issue_try() { LAST_OUT=$(issue "$@" 2>&1); LAST_RC=$?; }
show_last() { echo "   --- exit $LAST_RC, it printed:"; sed 's/^/   | /' <<<"$LAST_OUT"; }

echo "1. a bad or reserved name is refused before anything is created"
for n in Traefik x a--b orders_1 traefik; do
  fd "$n" r0 >/dev/null 2>&1 && fail "'$n' was accepted"
done
[ "$(state '.pulls')" = 0 ] && [ "$(state '.branches|length')" = 0 ] || fail "something was created"
ok "5 bad names refused, nothing created"

echo "2. one request creates a branch, a dev file, a prod file and one pull request"
out=$(fd orders r1 2>&1) || fail "first run failed"
[ "$(state '.pulls')" = 1 ] || fail "wanted 1 PR"
grep -q "pull-request: opened PR" <<<"$out" || fail "PR not reported"
[ "$(state '.files|length')" = 2 ] || fail "wanted exactly 2 files"
for e in dev prod; do
  state ".contents[\"front-door/orders:services/orders/$e/values.yaml\"]" | base64 -d | grep -q "^environment: $e$" \
    || fail "services/orders/$e/values.yaml is missing or has the wrong environment"
done
ok "branch, dev and prod files (each with its own environment) and 1 PR created"

echo "3. the same request again creates nothing, and every step is skipped"
out=$(fd orders r2 2>&1) || fail "second run failed"
[ "$(state '.pulls')" = 1 ] || fail "second run opened another PR"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 3 ] || { echo "$out"; fail "wanted 3 skipped steps"; }
ok "still 1 PR, 3 steps reported as skipped (already done)"

echo "4. a service already on main is left alone"
out=$(fd whoami r3 2>&1) || fail "run failed"
grep -q "already on main" <<<"$out" || fail "not reported"
ok "whoami: nothing to create"
out=$(fd halflive r3b 2>&1) || fail "run failed"
grep -q "already on main (dev)" <<<"$out" || fail "a service with only a dev folder on main was not left alone"
[ "$(state '.pulls')" = 1 ] || fail "a PR was opened for a service already on main"
ok "halflive (only dev on main): left alone"

echo "5. a failure resumes from where it stopped"
fd billing r4 folder >/dev/null 2>&1 && fail "forced failure did not fail"
[ "$(state '.pulls')" = 1 ] || fail "PR opened despite the failure"
out=$(fd billing r5 2>&1) || fail "re-run failed"
[ "$(state '.pulls')" = 2 ] || fail "wanted 2 PRs in total"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 2 ] || { echo "$out"; fail "wanted branch and folder skipped"; }
ok "failed after folder; re-run skipped branch and folder, opened the PR"
fd ledgerx r4b dev-file >/dev/null 2>&1 && fail "forced failure did not fail"
[ "$(state '[.files[]|select(startswith("front-door/ledgerx:"))]|length')" = 1 ] || fail "wanted only the dev file after the failure"
out=$(fd ledgerx r5b 2>&1) || fail "re-run failed"
[ "$(state '[.files[]|select(startswith("front-door/ledgerx:"))]|length')" = 2 ] || fail "wanted dev and prod files after the re-run"
grep -q "created prod, reused dev" <<<"$out" || { echo "$out"; fail "wanted only the missing prod file to be created"; }
ok "failed between the two files; re-run kept dev, created only prod"

echo "6. two submits at once: one does the work, the other steps aside"
fd search r6 >"$FAKE_DIR/o6" 2>&1 & P1=$!
fd search r7 >"$FAKE_DIR/o7" 2>&1 & P2=$!
wait "$P1" "$P2"   # not a bare "wait": that would also wait for the fake server
[ "$(state '.pulls')" = 4 ] || fail "wanted exactly 1 new PR (4 in total), got $(state '.pulls')"
[ "$(cat "$FAKE_DIR"/o6 "$FAKE_DIR"/o7 | grep -c 'another run is already handling')" = 1 ] || fail "wanted one run to step aside"
ok "1 PR for 2 simultaneous runs"

echo "7. from the issue form: members only, web services only, progress comments"
issue_try 2 a1; [ "$LAST_RC" = 0 ] || { show_last; fail "a non-member should be ignored quietly (exit 0)"; }
grep -q "not a member" <<<"$LAST_OUT" || { show_last; fail "it was ignored, but not because the author is not a member"; }
[ -z "$(comments 2)" ] || fail "a stranger got a comment"
ok "issue from a non-member: ignored, no comment"
issue_try 5 a2; [ "$LAST_RC" != 0 ] || { show_last; fail "a worker request was accepted"; }
comments 5 | grep -q "only web services" || fail "no explanation on the issue"
ok "worker request refused, explained on the issue"
issue_try 3 a3; [ "$LAST_RC" != 0 ] || { show_last; fail "hostile name accepted"; }
comments 3 | grep -q "everyone" && comments 3 | grep -q '@everyone' && fail "hostile text was echoed"
ok "hostile name refused, not echoed as a mention"
issue_try 1 a4; [ "$LAST_RC" = 0 ] || { show_last; fail "valid issue failed"; }
comments 1 | grep -q "Done. Pull request:" || fail "no final comment"
ok "valid issue: progress comments and the PR link"

echo "8. the issue run again is safe, and resumes after a forced failure"
before=$(comments 1 | grep -c 'skipped (already done)')
issue 1 a5 >/dev/null 2>&1 || fail "re-run failed"
after=$(comments 1 | grep -c 'skipped (already done)')
[ $((after - before)) = 3 ] || fail "wanted 3 new 'skipped' comments from the re-run, got $((after - before))"
[ "$(state '.pulls')" = 4 ] || fail "the re-run opened another PR"
ok "re-run of issue 1: 3 steps skipped, no new PR"
issue 9 b1 folder >/dev/null 2>&1 && fail "forced failure did not fail"
issue 9 b2 >/dev/null 2>&1 || fail "resume failed"
comments 9 | grep -q "Done. Pull request:" || fail "resume did not finish"
ok "issue 9 (its own service name): failed after folder, then resumed and opened the PR"

echo "All front door checks passed (against fakes, not real GitHub or DynamoDB)."
