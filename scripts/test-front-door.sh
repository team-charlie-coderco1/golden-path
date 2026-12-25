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

echo "1. a bad or reserved name is refused before anything is created"
for n in Traefik x a--b orders_1 traefik; do
  fd "$n" r0 >/dev/null 2>&1 && fail "'$n' was accepted"
done
[ "$(state '.pulls')" = 0 ] && [ "$(state '.branches|length')" = 0 ] || fail "something was created"
ok "5 bad names refused, nothing created"

echo "2. one request creates a branch, a file and one pull request"
out=$(fd orders r1 2>&1) || fail "first run failed"
[ "$(state '.pulls')" = 1 ] || fail "wanted 1 PR"
grep -q "pull-request: opened PR" <<<"$out" || fail "PR not reported"
ok "branch, file and 1 PR created"

echo "3. the same request again creates nothing, and every step is skipped"
out=$(fd orders r2 2>&1) || fail "second run failed"
[ "$(state '.pulls')" = 1 ] || fail "second run opened another PR"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 3 ] || { echo "$out"; fail "wanted 3 skipped steps"; }
ok "still 1 PR, 3 steps reported as skipped (already done)"

echo "4. a service already on main is left alone"
out=$(fd whoami r3 2>&1) || fail "run failed"
grep -q "already on main" <<<"$out" || fail "not reported"
ok "whoami: nothing to create"

echo "5. a failure resumes from where it stopped"
fd billing r4 folder >/dev/null 2>&1 && fail "forced failure did not fail"
[ "$(state '.pulls')" = 1 ] || fail "PR opened despite the failure"
out=$(fd billing r5 2>&1) || fail "re-run failed"
[ "$(state '.pulls')" = 2 ] || fail "wanted 2 PRs in total"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 2 ] || { echo "$out"; fail "wanted branch and folder skipped"; }
ok "failed after folder; re-run skipped branch and folder, opened the PR"

echo "6. two submits at once: one does the work, the other steps aside"
fd search r6 >"$FAKE_DIR/o6" 2>&1 & P1=$!
fd search r7 >"$FAKE_DIR/o7" 2>&1 & P2=$!
wait "$P1" "$P2"   # not a bare "wait": that would also wait for the fake server
[ "$(state '.pulls')" = 3 ] || fail "wanted exactly 1 new PR (3 in total), got $(state '.pulls')"
[ "$(cat "$FAKE_DIR"/o6 "$FAKE_DIR"/o7 | grep -c 'another run is already handling')" = 1 ] || fail "wanted one run to step aside"
ok "1 PR for 2 simultaneous runs"

echo "7. from the issue form: members only, web services only, progress comments"
issue 2 a1 >/dev/null 2>&1 || fail "a non-member should be ignored quietly (exit 0)"
[ -z "$(comments 2)" ] || fail "a stranger got a comment"
ok "issue from a non-member: ignored, no comment"
issue 5 a2 && fail "a worker request was accepted"
comments 5 | grep -q "only web services" || fail "no explanation on the issue"
ok "worker request refused, explained on the issue"
issue 3 a3 >/dev/null 2>&1 && fail "hostile name accepted"
comments 3 | grep -q "everyone" && comments 3 | grep -q '@everyone' && fail "hostile text was echoed"
ok "hostile name refused, not echoed as a mention"
issue 1 a4 >/dev/null 2>&1 || fail "valid issue failed"
comments 1 | grep -q "Done. Pull request:" || fail "no final comment"
ok "valid issue: progress comments and the PR link"

echo "8. the issue run again is safe, and resumes after a forced failure"
before=$(comments 1 | grep -c 'skipped (already done)')
issue 1 a5 >/dev/null 2>&1 || fail "re-run failed"
after=$(comments 1 | grep -c 'skipped (already done)')
[ $((after - before)) = 3 ] || fail "wanted 3 new 'skipped' comments from the re-run, got $((after - before))"
[ "$(state '.pulls')" = 3 ] || fail "the re-run opened another PR"
ok "re-run of issue 1: 3 steps skipped, no new PR"
issue 7 b1 folder >/dev/null 2>&1 && fail "forced failure did not fail"
issue 7 b2 >/dev/null 2>&1 || fail "resume failed"
comments 7 | grep -q "Done. Pull request:" || fail "resume did not finish"
ok "issue 7: failed after folder, then resumed and opened the PR"

echo "All front door checks passed (against fakes, not real GitHub or DynamoDB)."
