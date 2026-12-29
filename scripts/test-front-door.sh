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
export REPO_POLL_SLEEP=0 GITHUB_REPOSITORY=o/r GITHUB_STEP_SUMMARY="$FAKE_DIR/summary.md"
for _ in $(seq 20); do curl -s -o /dev/null "$GITHUB_API_URL/" && break; sleep 0.2; done

fail() { echo "   FAIL: $*"; exit 1; }
ok()   { echo "   ok: $*"; }
state()    { curl -s -H "Authorization: Bearer x" "$GITHUB_API_URL/repos/o/r/_state" | jq -r "$1"; }
comments() { curl -s -H "Authorization: Bearer x" "$GITHUB_API_URL/repos/o/r/_comments" | jq -r ".\"$1\"[]?"; }
fd()    { SERVICE_NAME=$1 TEAM=payments OWNER=me RUN_ID=$2 FAIL_AFTER=${3:-} bash scripts/front-door.sh; }
# Like fd(), plus extra settings:  fdx <name> <run id> <fail after or ""> VAR=value ...
fdx()   { local s=$1 r=$2 f=${3:-}; shift 3; env SERVICE_NAME="$s" TEAM=payments OWNER=me RUN_ID="$r" FAIL_AFTER="$f" "$@" bash scripts/front-door.sh; }
issue() { ISSUE_NUMBER=$1 RUN_ID=$2 FAIL_AFTER=${3:-} bash scripts/front-door-issue.sh; }
# Like issue(), but keeps what it printed and its exit code, to show them when a check fails.
issue_try() { LAST_OUT=$(issue "$@" 2>&1); LAST_RC=$?; }
show_last() { echo "   --- exit $LAST_RC, it printed:"; sed 's/^/   | /' <<<"$LAST_OUT"; }

echo "1. a bad or reserved name is refused before anything is created"
for n in Traefik x a--b orders_1 traefik golden-path golden-path-gitops service-template-go golden-path-python-template; do
  fd "$n" r0 >/dev/null 2>&1 && fail "'$n' was accepted"
done
[ "$(state '.pulls')" = 0 ] && [ "$(state '.branches|length')" = 0 ] || fail "something was created"
ok "8 bad names refused (including the names of existing repositories), nothing created"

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
[ "$(state '.repos|keys|length')" = 5 ] || fail "a repository was created although CREATE_REPO is off"
ok "no repository created while CREATE_REPO is off, no Terraform PR while TERRAFORM_PRS is off"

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
comments 5 | grep -q "only web services and workers" || fail "no explanation on the issue"
ok "a workload that is not offered (scheduled job) is refused, explained on the issue"
issue_try 3 a3; [ "$LAST_RC" != 0 ] || { show_last; fail "hostile name accepted"; }
comments 3 | grep -q "everyone" && comments 3 | grep -q '@everyone' && fail "hostile text was echoed"
ok "hostile name refused, not echoed as a mention"
issue_try 1 a4; [ "$LAST_RC" = 0 ] || { show_last; fail "valid issue failed"; }
comments 1 | grep -q "Done. Pull request:" || fail "no final comment"
ok "valid issue: progress comments and the PR link"
comments 1 | grep -q "Step \`branch\`.* UTC)" || fail "step comments do not show a start and finish time"
comments 1 | grep -q "https://orders-dev.linkly-platform.click and https://orders-prod.linkly-platform.click" || fail "the final comment does not give both addresses"
comments 1 | grep -q "Total run time: [0-9]* s" || fail "the final comment does not give the total time"
ok "each step shows its start and finish time (UTC); the final comment gives both addresses and the total time"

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

echo "9. FD-03: the repository is made from the template, reused on a re-run, and never taken over"
P0=$(state '.pulls')
out=$(fdx shop s1 "" CREATE_REPO=1 2>&1) || { echo "$out"; fail "run with CREATE_REPO=1 failed"; }
[ "$(state '.repos.shop.template')" = "service-template-go" ] || fail "repository 'shop' was not made from the template"
[ "$(state '.repos.shop.private')" = true ] || fail "the new repository is not private by default"
grep -q "repo: created repository from the template" <<<"$out" || { echo "$out"; fail "repo step not reported"; }
[ $(( $(state '.pulls') - P0 )) = 1 ] || fail "wanted exactly 1 new PR"
ok "shop: repository created from service-template-go (private), then branch, files and 1 PR"
[ "$(state '.repos.shop.files["go.mod"]')" = "$(printf 'module shop\n\ngo 1.27.4\n')" ] || fail "go.mod does not say 'module shop'"
state '.repos.shop.files | to_entries[] | .value' | grep -q 'service-template-go' && fail "the template's name is still in the new repository"
state '.repos.shop.files[".gitignore"]' | grep -q '^/shop$' || fail ".gitignore does not ignore /shop"
state '.repos.shop.files["README.md"]' | grep -q 'docker build -t shop:local' || fail "README.md does not use the service name"
ok "shop: the template's name is replaced by the service name in go.mod, .gitignore, .dockerignore and README.md (after a first 404 while GitHub filled the repo in)"
G=$(state '[.calls[]|select(endswith("/generate"))]|length')
W=$(state '[.calls[]|select(startswith("PUT ") and contains("/shop/contents/"))]|length')
out=$(fdx shop s2 "" CREATE_REPO=1 2>&1) || { echo "$out"; fail "re-run failed"; }
[ "$(state '[.calls[]|select(endswith("/generate"))]|length')" = "$G" ] || fail "the repository was generated a second time"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 5 ] || { echo "$out"; fail "wanted 5 skipped steps (repo, repo-name, branch, folder, pull request)"; }
[ "$(state '[.calls[]|select(startswith("PUT ") and contains("/shop/contents/"))]|length')" = "$W" ] || fail "the re-run wrote to the new repository again"
[ $(( $(state '.pulls') - P0 )) = 1 ] || fail "the re-run opened another PR"
ok "re-run: repository not generated again, no file written again, 5 steps skipped"
P1=$(state '.pulls')
out=$(fdx foreign f1 "" CREATE_REPO=1 2>&1) && { echo "$out"; fail "a repository that is not from the template was accepted"; }
grep -q "not made from the template" <<<"$out" || { echo "$out"; fail "wrong reason given"; }
[ "$(state '.pulls')" = "$P1" ] && [ "$(state '[.pull_heads[]|select(. == "front-door/foreign")]|length')" = 0 ] || fail "something was created for the foreign repository"
ok "foreign: an existing repository that is not from the template is refused and nothing is created"
fdx ledgerr l1 repo CREATE_REPO=1 >/dev/null 2>&1 && fail "forced failure after repo did not fail"
[ "$(state '[.pull_heads[]|select(. == "front-door/ledgerr")]|length')" = 0 ] || fail "PR opened despite the failure"
out=$(fdx ledgerr l2 "" CREATE_REPO=1 2>&1) || { echo "$out"; fail "resume after repo failed"; }
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 1 ] || { echo "$out"; fail "wanted only the repo step skipped"; }
[ "$(state '[.calls[]|select(endswith("/generate"))]|length')" = $((G + 1)) ] || fail "repository generated more than once for ledgerr"
ok "stopped after the repo step; re-run skipped it and carried on"

echo "10. FD-05: an S3 request opens one Terraform PR per environment, a plain request opens none"
P0=$(state '.pulls')
out=$(fdx vault t1 "" TERRAFORM_PRS=1 AWS_NEEDS="S3 bucket" TF_BASE=develop 2>&1) || { echo "$out"; fail "run with an S3 request failed"; }
[ $(( $(state '.pulls') - P0 )) = 4 ] || fail "wanted 4 new PRs (gitops, Terraform shared, dev, prod)"
WANT_FILES=4; [ -f terraform/services/_example/.terraform.lock.hcl ] && WANT_FILES=5
for e in dev prod; do
  [ "$(state ".pull_bases[\"front-door/vault-tf-$e\"]")" = develop ] || fail "the $e Terraform PR does not target develop"
  [ "$(state "[.files[]|select(startswith(\"front-door/vault-tf-$e:terraform/services/vault/$e/\"))]|length")" = "$WANT_FILES" ] || fail "wanted $WANT_FILES files for $e"
  M=$(state ".contents[\"front-door/vault-tf-$e:terraform/services/vault/$e/main.tf\"]" | base64 -d)
  grep -q "namespace       = \"$e\"" <<<"$M" || fail "$e main.tf has the wrong namespace"
  grep -q "service_account = \"vault-$e\"" <<<"$M" || fail "$e main.tf has the wrong service account"
  grep -q "role_name       = \"linkly-svc-vault-$e-role\"" <<<"$M" || fail "$e main.tf has the wrong role name"
  grep -q example <<<"$M" && fail "$e main.tf still says 'example'"
  if [ -f terraform/services/_example/.terraform.lock.hcl ]; then
    state ".contents[\"front-door/vault-tf-$e:terraform/services/vault/$e/.terraform.lock.hcl\"]" | grep -q . || fail "$e has no .terraform.lock.hcl copied from the example"
  fi
  grep -q 'source *= "../../../modules/service-s3"' <<<"$M" || fail "$e main.tf: service-s3 path is wrong for services/<name>/<env>"
  grep -q 'source *= "../../../modules/pod-identity"' <<<"$M" || fail "$e main.tf: pod-identity path is wrong for services/<name>/<env>"
  grep -q '"\.\./\.\./modules/' <<<"$M" && fail "$e main.tf still has a module path one level too short"
  V=$(state ".contents[\"front-door/vault-tf-$e:terraform/services/vault/$e/terraform.tfvars\"]" | base64 -d)
  grep -q "^bucket_name = \"linkly-svc-vault-$e-673664038538\"$" <<<"$V" || fail "$e tfvars has the wrong bucket name, or is not formatted the way terraform fmt wants"
  grep -q "Service     = \"vault\"" <<<"$V" && grep -q "Environment = \"$e\"" <<<"$V" && grep -q "Team        = \"payments\"" <<<"$V" || fail "$e tfvars has the wrong tags"
  diff <(state ".contents[\"front-door/vault-tf-$e:terraform/services/vault/$e/variables.tf\"]" | base64 -d) "terraform/services/_example/variables.tf" >/dev/null || fail "$e variables.tf differs from the example"
  VT=$(state ".contents[\"front-door/vault-tf-$e:terraform/services/vault/$e/versions.tf\"]" | base64 -d)
  grep -q "^    key          = \"services/vault/$e/terraform.tfstate\"$" <<<"$VT" || fail "$e versions.tf has the wrong state key"
  grep -q 'backend "s3"' <<<"$VT" || fail "$e versions.tf has no backend block"
  grep -q example-service <<<"$VT" && fail "$e versions.tf still has the placeholder key"
  diff <(printf '%s\n' "$VT") <(sed "s|services/example-service/example-env/|services/vault/$e/|" terraform/services/_example/versions.tf) >/dev/null || fail "$e versions.tf differs from the example by more than the key"
done
ok "vault: 2 Terraform PRs to develop, one folder each, the example's files each, names and tags filled in"
S="front-door/vault-tf-shared:terraform/services/vault/shared"
[ "$(state ".pull_bases[\"front-door/vault-tf-shared\"]")" = develop ] || fail "the shared Terraform PR does not target develop"
M=$(state ".contents[\"$S/main.tf\"]" | base64 -d)
grep -q 'source *= "../../../modules/service-ecr"' <<<"$M" || fail "shared main.tf has the wrong module path"
grep -q '"\.\./\.\./modules/' <<<"$M" && fail "shared main.tf has a module path one level too short"
V=$(state ".contents[\"$S/terraform.tfvars\"]" | base64 -d)
grep -q 'service_name = "vault"' <<<"$V" && grep -q 'Environment = "shared"' <<<"$V" || fail "shared tfvars is wrong"
diff <(state ".contents[\"$S/variables.tf\"]" | base64 -d) "terraform/services/_example/ecr/variables.tf" >/dev/null || fail "shared variables.tf differs from the image repository example"
VT=$(state ".contents[\"$S/versions.tf\"]" | base64 -d)
grep -q "^    key          = \"services/vault/shared/terraform.tfstate\"$" <<<"$VT" || fail "shared versions.tf has the wrong state key"
grep -q example-service <<<"$VT" && fail "shared versions.tf still has the placeholder key"
diff <(printf '%s\n' "$VT") <(sed "s|services/example-service/example-env/|services/vault/shared/|" terraform/services/_example/ecr/versions.tf) >/dev/null || fail "shared versions.tf differs from the example by more than the key"
ok "vault: the shared PR holds the image repository (service-ecr), its tfvars and example files"
out=$(fdx vault t2 "" TERRAFORM_PRS=1 AWS_NEEDS="S3 bucket" 2>&1) || { echo "$out"; fail "re-run failed"; }
[ $(( $(state '.pulls') - P0 )) = 4 ] || fail "the re-run opened another PR"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 6 ] || { echo "$out"; fail "wanted 6 skipped steps"; }
ok "re-run: no new PR, 6 steps skipped"
P1=$(state '.pulls')
fdx plain1 p1 "" TERRAFORM_PRS=1 AWS_NEEDS="No AWS resources" >/dev/null 2>&1 || fail "run without an AWS request failed"
[ $(( $(state '.pulls') - P1 )) = 2 ] || fail "wanted the gitops PR and the shared image repository PR for a request with no AWS needs"
fdx plain2 p2 "" AWS_NEEDS="S3 bucket" >/dev/null 2>&1 || fail "run failed"
[ $(( $(state '.pulls') - P1 )) = 3 ] || fail "a Terraform PR was opened although TERRAFORM_PRS is off"
ok "no AWS needs: gitops PR plus the image repository PR only; switch off: only the gitops PR"

echo "11. FD-05: a failure between the two Terraform PRs resumes without a duplicate"
P0=$(state '.pulls')
fdx ledgert t3 terraform-dev TERRAFORM_PRS=1 AWS_NEEDS="S3 bucket" >/dev/null 2>&1 && fail "forced failure did not fail"
[ $(( $(state '.pulls') - P0 )) = 3 ] || fail "wanted the gitops PR, the shared PR and the dev Terraform PR before the failure"
[ "$(state '[.pull_heads[]|select(. == "front-door/ledgert-tf-prod")]|length')" = 0 ] || fail "the prod PR exists already"
out=$(fdx ledgert t4 "" TERRAFORM_PRS=1 AWS_NEEDS="S3 bucket" 2>&1) || { echo "$out"; fail "resume failed"; }
[ $(( $(state '.pulls') - P0 )) = 4 ] || fail "wanted exactly 4 PRs after the resume"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 5 ] || { echo "$out"; fail "wanted 5 skipped steps (branch, folder, pull request, terraform-shared, terraform-dev)"; }
ok "stopped after the dev Terraform PR; re-run skipped it and opened only the prod PR"
P1=$(state '.pulls')
out=$(fdx tfdone d1 "" TERRAFORM_PRS=1 AWS_NEEDS="S3 bucket" 2>&1) || { echo "$out"; fail "run failed"; }
grep -q "already on develop" <<<"$out" || { echo "$out"; fail "an environment already on develop was not left alone"; }
[ "$(state '[.pull_heads[]|select(. == "front-door/tfdone-tf-dev")]|length')" = 0 ] || fail "a Terraform PR was opened for an environment already on develop"
ok "tfdone: dev already on develop is left alone, only prod is opened"

echo "11b. SVC-02: a queue request opens one Terraform PR per environment from the queue example"
P0=$(state '.pulls')
out=$(fdx queued q1 "" TERRAFORM_PRS=1 AWS_NEEDS="SQS queue" 2>&1) || { echo "$out"; fail "queue request failed"; }
[ $(( $(state '.pulls') - P0 )) = 4 ] || fail "wanted 4 new PRs (gitops, Terraform shared, dev, prod)"
for e in dev prod; do
  B="front-door/queued-tf-$e:terraform/services/queued/$e"
  M=$(state ".contents[\"$B/main.tf\"]" | base64 -d)
  grep -q 'source *= "../../../modules/service-sqs"' <<<"$M" || fail "$e main.tf has the wrong queue module path"
  grep -q "service-s3" <<<"$M" && fail "$e main.tf still has the bucket module"
  grep -q example <<<"$M" && fail "$e main.tf still says 'example'"
  grep -q "namespace       = \"$e\"" <<<"$M" || fail "$e main.tf has the wrong namespace"
  grep -q "service_account = \"queued-$e\"" <<<"$M" || fail "$e main.tf has the wrong service account"
  grep -q "role_name       = \"linkly-svc-queued-$e-role\"" <<<"$M" || fail "$e main.tf has the wrong role name"
  grep -q "sqs *= module.service_sqs.policy_arn" <<<"$M" || fail "$e main.tf does not attach the queue policy"
  V=$(state ".contents[\"$B/terraform.tfvars\"]" | base64 -d)
  grep -q "^queue_name = \"linkly-svc-queued-$e\"$" <<<"$V" || fail "$e terraform.tfvars has the wrong queue name, or is not formatted the way terraform fmt wants (one space before =)"
  grep -q "bucket_name" <<<"$V" && fail "$e terraform.tfvars has a bucket name"
  diff <(state ".contents[\"$B/variables.tf\"]" | base64 -d) "terraform/services/_example/sqs/variables.tf" >/dev/null || fail "$e variables.tf differs from the queue example"
  VT=$(state ".contents[\"$B/versions.tf\"]" | base64 -d)
  grep -q "^    key          = \"services/queued/$e/terraform.tfstate\"$" <<<"$VT" || fail "$e versions.tf has the wrong state key"
  grep -q example-service <<<"$VT" && fail "$e versions.tf still has the placeholder key"
  diff <(printf '%s\n' "$VT") <(sed "s|services/example-service/example-env/|services/queued/$e/|" terraform/services/_example/sqs/versions.tf) >/dev/null || fail "$e versions.tf differs from the queue example by more than the key"
  if [ -f terraform/services/_example/.terraform.lock.hcl ]; then
    state ".contents[\"$B/.terraform.lock.hcl\"]" | grep -q . || fail "$e has no lock file"
  fi
done
ok "queued: 2 Terraform PRs to develop from the queue example, names, module paths and tags filled in"
out=$(fdx queued q2 "" TERRAFORM_PRS=1 AWS_NEEDS="SQS queue" 2>&1) || { echo "$out"; fail "queue re-run failed"; }
[ $(( $(state '.pulls') - P0 )) = 4 ] || fail "the queue re-run opened another PR"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 6 ] || { echo "$out"; fail "wanted 6 skipped steps"; }
ok "queue re-run: no new PR, 6 steps skipped"
out=$(fdx vault k1 "" TERRAFORM_PRS=1 AWS_NEEDS="SQS queue" 2>&1) && { echo "$out"; fail "a queue request was accepted for a service that has a bucket PR open"; }
grep -q "different kind of AWS resource" <<<"$out" || { echo "$out"; fail "wanted a clear message for the mixed request"; }
out=$(fdx tfdone k2 "" TERRAFORM_PRS=1 AWS_NEEDS="SQS queue" 2>&1) && { echo "$out"; fail "a queue request was accepted for a service that has a bucket on develop"; }
grep -q "different kind of AWS resource" <<<"$out" || { echo "$out"; fail "wanted a clear message for the mixed request on develop"; }
ok "a queue request for a service that already has a bucket (open PR or on develop) is refused with a clear message"

echo "11c. Python: the Python template is used and its name is replaced"
P0=$(state '.pulls')
out=$(fdx pyshop y1 "" CREATE_REPO=1 LANGUAGE=Python 2>&1) || { echo "$out"; fail "Python run failed"; }
[ "$(state '.repos.pyshop.template')" = "golden-path-python-template" ] || fail "pyshop was not made from the Python template"
[ "$(state '.repos.pyshop.private')" = true ] || fail "the Python repository is not private"
state '.repos.pyshop.files | to_entries[] | .value' | grep -q 'service-template-python' && fail "the Python template's name is still in the new repository"
state '.repos.pyshop.files["README.md"]' | grep -q 'docker build -t pyshop:local' || fail "README.md does not use the service name"
state '.repos.pyshop.files["app.py"]' | grep -q '# pyshop' || fail "app.py does not use the service name"
[ "$(state '.repos.pyshop.files[".gitignore"]')" = "__pycache__/" ] || fail ".gitignore should be left alone"
[ $(( $(state '.pulls') - P0 )) = 1 ] || fail "wanted exactly 1 new PR for pyshop"
ok "pyshop: made from the Python template (private), the name is replaced in README.md and app.py, other files left alone, 1 PR"
W=$(state '[.calls[]|select(startswith("PUT ") and contains("/pyshop/contents/"))]|length')
out=$(fdx pyshop y2 "" CREATE_REPO=1 LANGUAGE=Python 2>&1) || { echo "$out"; fail "Python re-run failed"; }
[ "$(state '[.calls[]|select(startswith("PUT ") and contains("/pyshop/contents/"))]|length')" = "$W" ] || fail "the Python re-run wrote to the repository again"
[ "$(grep -c 'skipped (already done)' <<<"$out")" = 5 ] || { echo "$out"; fail "wanted 5 skipped steps for the Python re-run"; }
ok "Python re-run: nothing written again, 5 steps skipped"
P1=$(state '.pulls')
out=$(fdx rustshop y3 "" CREATE_REPO=1 LANGUAGE=Rust 2>&1) && { echo "$out"; fail "an unsupported language was accepted"; }
grep -q "not supported" <<<"$out" || { echo "$out"; fail "wanted a clear message for an unsupported language"; }
[ "$(state '.pulls')" = "$P1" ] || fail "something was created for an unsupported language"
[ "$(state '.repos.rustshop // "none"')" = '"none"' ] || [ "$(state '.repos.rustshop // "none"')" = none ] || fail "a repository was created for an unsupported language"
ok "an unsupported language is refused before anything is created"

echo "12. the issue form drives all of it"
issue_try 10 i1; [ "$LAST_RC" = 0 ] || { show_last; fail "issue 10 failed"; }
comments 10 | grep -q "AWS resources are not created yet" || fail "wanted the old note while TERRAFORM_PRS is off"
ok "issue 10 (S3 bucket) with TERRAFORM_PRS off: told that no AWS resources are created yet"
P0=$(state '.pulls')
issue_try 6 i2 >/dev/null 2>&1
ISSUE_TOKEN=fake TERRAFORM_PRS=1 ISSUE_NUMBER=6 RUN_ID=i3 FAIL_AFTER= bash scripts/front-door-issue.sh >"$FAKE_DIR/o12" 2>&1 || { sed 's/^/   | /' "$FAKE_DIR/o12"; fail "issue 6 with TERRAFORM_PRS on failed"; }
comments 6 | grep -q "Terraform pull requests for the bucket" || fail "no explanation of the Terraform PRs on the issue"
comments 6 | grep -q "Terraform pull request: https://" || fail "the Terraform PR links are missing from the issue"
ok "issue 6 (S3 bucket) with TERRAFORM_PRS on: explained, and the PR links are posted on the issue"
P1=$(state '.pulls')
ISSUE_TOKEN=fake TERRAFORM_PRS=1 ISSUE_NUMBER=11 RUN_ID=i4 FAIL_AFTER= bash scripts/front-door-issue.sh >/dev/null 2>&1 || fail "issue 11 failed"
[ $(( $(state '.pulls') - P1 )) = 2 ] || fail "issue 11 (no AWS resources) should open the gitops PR and the shared image repository PR"
ok "issue 11 (No AWS resources): the gitops PR and the shared image repository PR"
comments 11 | grep -q "skipped, no AWS needs" || fail "issue 11: the issue does not say the Terraform step was skipped"
ok "issue 11: the issue says 'skipped, no AWS needs'"

CREATE_REPO=1 issue_try 12 pyi1; [ "$LAST_RC" = 0 ] || { show_last; fail "the Python issue failed"; }
[ "$(state '.repos.pyplain.template')" = "golden-path-python-template" ] || fail "issue 12 (Python) did not use the Python template"
ok "issue 12 (Python) through the form: made from the Python template"
issue_try 13 rsti1; [ "$LAST_RC" != 0 ] || fail "issue 13 (Rust) was accepted"
comments 13 | grep -q "only Go and Python" || fail "no clear message on issue 13"
[ "$(state '.repos.rustplain // "none"')" = none ] || [ "$(state '.repos.rustplain // "none"')" = '"none"' ] || fail "a repository was created for an unsupported language"
ok "issue 13 (Rust): refused with a clear message, nothing created"

echo "13. Worker: no port, no probes, no web address"
out=$(fdx wrk w1 "" WORKLOAD=Worker 2>&1) || { echo "$out"; fail "the worker run failed"; }
for e in dev prod; do
  v=$(state ".contents[\"front-door/wrk:services/wrk/$e/values.yaml\"]" | base64 -d)
  grep -q "^workload: worker$" <<<"$v" || fail "wrk/$e: the file does not say workload: worker"
  grep -q "^environment: $e$" <<<"$v" || fail "wrk/$e: wrong environment"
  grep -q "^probes:" <<<"$v" && fail "wrk/$e: a worker must not have probes"
  grep -q "^port:" <<<"$v" && fail "wrk/$e: a worker must not have a port"
done
ok "worker: both files say workload: worker, with no probes and no port"
out2=$(fdx wrk w2 "" WORKLOAD=Worker 2>&1) || { echo "$out2"; fail "the worker re-run failed"; }
[ "$(grep -c 'skipped (already done)' <<<"$out2")" = 3 ] || { echo "$out2"; fail "wanted 3 skipped steps on the worker re-run"; }
ok "worker re-run: all steps skipped"
v=$(state '.contents["front-door/orders:services/orders/dev/values.yaml"]' | base64 -d)
grep -q "^probes:" <<<"$v" && ! grep -q "^workload:" <<<"$v" || fail "a web service's values changed"
grep -q "^    path: /healthz$" <<<"$v" && grep -q "^    path: /readyz$" <<<"$v" || fail "a web service's probes are not /healthz and /readyz"
grep -q "path: /health$" <<<"$v" && fail "a web service still has the old /health probe path"
ok "a web service's values are unchanged (probes, no workload line)"
CREATE_REPO=1 issue_try 14 wkr1; [ "$LAST_RC" = 0 ] || { show_last; fail "the worker issue failed"; }
comments 14 | grep -q "no web address" || fail "the issue comment for a worker should say it has no web address"
comments 14 | grep -q "https://bgjob-dev" && fail "a worker's comment must not give a web address"
ok "issue 14 (Worker) through the form: done, and the comment says there is no web address"

echo "All front door checks passed (against fakes, not real GitHub or DynamoDB)."
