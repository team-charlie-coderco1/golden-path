#!/usr/bin/env bash
# The front door (FD-02 step-runner, FD-03 repo step, FD-04 gitops step, FD-05 Terraform PRs).
#
# Given a service name, it
#   (FD-03, only if CREATE_REPO=1)   creates the service's repository from the template repo
#   (FD-04)                          opens ONE pull request on the gitops repo that adds
#                                    services/<name>/dev/values.yaml  and  services/<name>/prod/values.yaml
#                                    (the layout the services ApplicationSet watches: one Argo app per folder)
#   (FD-05, SVC-02, only if TERRAFORM_PRS=1 and AWS_NEEDS="S3 bucket" or "SQS queue")
#                                    opens one Terraform pull request per environment on this repo
#                                    (one folder per PR: that is what scripts/detect-service.sh accepts)
# Run it twice with the same name and the second run creates nothing new.
#
# How it stays safe to repeat:
#   1. It takes a lease in the ledger, so two runs for the same name cannot work at once.
#   2. Every step LOOKS FIRST (does the repo exist? the branch? the file? the PR?) and only creates
#      what is missing. The ledger then records the step. The ledger cannot make a step
#      happen once, so the looking is what prevents duplicates.
#   3. If the service is already on main, it stops and says so.
#   4. A repository that already has the service's name but was NOT made from our template is never touched.
#
# Needs: curl, jq, the AWS CLI (role: dynamodb:UpdateItem on the ledger only), and
# a GitHub token (GH_TOKEN, from the GitHub App) for the gitops repo, and for this repo when TERRAFORM_PRS=1.
# REPO_TOKEN (a separate token that may create repositories) is only needed when CREATE_REPO=1.
# Tokens are never printed.
#
# Inputs (environment): SERVICE_NAME, TEAM, OWNER, GH_TOKEN
# Optional: RUN_ID (default: GITHUB_RUN_ID)
#   FAIL_AFTER=repo|repo-name|branch|dev-file|folder|terraform-shared|terraform-dev   (test hook: stop with an error after that step)
#   CREATE_REPO=1, LANGUAGE (Go or Python), TEMPLATE_REPO (Go template, default service-template-go),
#   TEMPLATE_REPO_PYTHON (default golden-path-python-template), REPO_TOKEN, NEW_REPO_PRIVATE=true|false
#   TERRAFORM_PRS=1, AWS_NEEDS ("S3 bucket" or "SQS queue"), PLATFORM_REPO (default GITHUB_REPOSITORY),
#   TF_BASE (default develop), AWS_ACCOUNT_ID
#   ISSUE_NUMBER + ISSUE_TOKEN: post each step as a comment on the request issue
#   (the issue is in this repo, GITHUB_REPOSITORY; the token only needs issues: write)
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/ledger.sh

API="${GITHUB_API_URL:-https://api.github.com}"
GITOPS_OWNER="${GITOPS_OWNER:-team-charlie-coderco1}"
GITOPS_REPO="${GITOPS_REPO:-golden-path-gitops}"
REPO="/repos/$GITOPS_OWNER/$GITOPS_REPO"

SERVICE="${SERVICE_NAME:-}"
TEAM="${TEAM:-}"
OWNER="${OWNER:-}"
RUN_ID="${RUN_ID:-${GITHUB_RUN_ID:-manual-$$}}"
FAIL_AFTER="${FAIL_AFTER:-}"
ISSUE_NUMBER="${ISSUE_NUMBER:-}"
BRANCH="front-door/$SERVICE"

# Workload: "Web service" (default) or "Worker" (no address, no probes; runs in the background).
WORKLOAD="${WORKLOAD:-Web service}"

# FD-03: repository from the template.
CREATE_REPO="${CREATE_REPO:-}"
# LANGUAGE picks the template: Go (the default) or Python.
LANGUAGE="${LANGUAGE:-Go}"
case "$LANGUAGE" in
  Python) TEMPLATE_REPO="${TEMPLATE_REPO_PYTHON:-golden-path-python-template}" ;;
  *)      TEMPLATE_REPO="${TEMPLATE_REPO:-service-template-go}" ;;
esac
REPO_TOKEN="${REPO_TOKEN:-${GH_TOKEN:-}}"
NEW_REPO_PRIVATE="${NEW_REPO_PRIVATE:-true}"

# The template's own name appears in a few files. The repo-name step replaces it with the service's name.
# SENTINEL_FILE is a file every copy of the template has: the step waits for it to arrive.
case "$LANGUAGE" in
  Python) PLACEHOLDER_NAME="${PLACEHOLDER_NAME:-service-template-python}"
          NAME_FILES="${NAME_FILES:-README.md app.py test_app.py .gitignore .dockerignore}"
          SENTINEL_FILE=README.md ;;
  *)      PLACEHOLDER_NAME="${PLACEHOLDER_NAME:-service-template-go}"
          NAME_FILES="${NAME_FILES:-go.mod .gitignore .dockerignore README.md}"
          SENTINEL_FILE=go.mod ;;
esac

# FD-05: Terraform PRs for the service's AWS needs.
TERRAFORM_PRS="${TERRAFORM_PRS:-}"
AWS_NEEDS="${AWS_NEEDS:-}"
PLATFORM_REPO="${PLATFORM_REPO:-${GITHUB_REPOSITORY:-$GITOPS_OWNER/golden-path}}"
TF_BASE="${TF_BASE:-develop}"
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-673664038538}"
EXAMPLE_ROOT="terraform/services/_example"
EXAMPLE_DIR="$EXAMPLE_ROOT"        # the bucket example. The queue example is $EXAMPLE_ROOT/sqs
TF_MARK="modules/service-s3"       # the line in main.tf that shows which kind of resource a folder holds
TF_KIND="an S3 bucket"
if [ "$AWS_NEEDS" = "SQS queue" ]; then
  EXAMPLE_DIR="$EXAMPLE_ROOT/sqs"; TF_MARK="modules/service-sqs"; TF_KIND="an SQS queue and its dead-letter queue"
fi

# The first image is a placeholder that is already proven on the cluster (traefik/whoami),
# so the service is live on HTTPS straight away. The service's own build replaces it later.
PLACEHOLDER_REPOSITORY="${PLACEHOLDER_REPOSITORY:-traefik/whoami}"
PLACEHOLDER_TAG="${PLACEHOLDER_TAG:-v1.10.3}"
# Same digest as services/whoami in the gitops repo, which is known to run on the cluster.
PLACEHOLDER_DIGEST="${PLACEHOLDER_DIGEST:-sha256:02d8fe035f170f91cbb5e458a57f4cefab747436f8244a0eb2d66785fe5e565f}"
ENVIRONMENTS="dev prod"

# Names of things that already exist, so a service can never be called one of them.
RESERVED="root cert-manager traefik monitoring external-dns argocd default kube-system golden-path golden-path-gitops golden-path-go-template golden-path-python-template $TEMPLATE_REPO"

TMP=$(mktemp -d)
RUN_START=$(date +%s)
SERVICE_DOMAIN="${SERVICE_DOMAIN:-linkly-platform.click}"
SUMMARY=()      # lines for the summary table
HAVE_LEASE=0
FINAL="failed"
REPO_URL=""
TF_PR_URLS=()

say()  { echo "front-door: $*"; }
# Show untrusted text safely: keep letters, numbers . _ - only, at most 40 characters.
show() { local v="${1//[^A-Za-z0-9._-]/}"; echo "${v:0:40}"; }

# Comment on the request issue, if there is one. Never stops the run if it fails.
notify() {
  [ -n "$ISSUE_NUMBER" ] && [ -n "${ISSUE_TOKEN:-}" ] || return 0
  curl -sS -o /dev/null -X POST \
    -H "Authorization: Bearer $ISSUE_TOKEN" -H "Accept: application/vnd.github+json" \
    "$API/repos/${GITHUB_REPOSITORY:?}/issues/$ISSUE_NUMBER/comments" \
    -d "$(jq -nc --arg b "$1" '{body:$b}')" || true
}

die()  { echo "front-door: ERROR: $*" >&2; notify "Stopped: $*"; exit 1; }

finish() {
  local rc=$?
  [ "$HAVE_LEASE" = 1 ] && ledger_release "$SERVICE" "$RUN_ID" >/dev/null 2>&1
  {
    echo "### Front door: \`${SERVICE:-?}\` ($FINAL)"
    echo
    echo "| Step | Result | Ledger | Seconds |"
    echo "|---|---|---|---|"
    for line in "${SUMMARY[@]:-}"; do [ -n "$line" ] && echo "$line"; done
    [ -n "${REPO_URL:-}" ] && { echo; echo "Repository: $REPO_URL"; }
    [ -n "${PR_URL:-}" ] && { echo; echo "Pull request: $PR_URL"; }
    for u in "${TF_PR_URLS[@]:-}"; do [ -n "$u" ] && echo "Terraform pull request: $u"; done
  } >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
  if [ "$FINAL" = "done" ]; then
    local extra=""
    [ -n "${REPO_URL:-}" ] && extra="$extra Repository: $REPO_URL."
    for u in "${TF_PR_URLS[@]:-}"; do [ -n "$u" ] && extra="$extra Terraform pull request: $u."; done
    local total=$(( $(date +%s) - RUN_START ))
    local where="the service will answer at https://$SERVICE-dev.$SERVICE_DOMAIN and https://$SERVICE-prod.$SERVICE_DOMAIN"
    [ "$WORKLOAD" = "Worker" ] && where="the worker will run in the dev and prod namespaces (it has no web address)"
    notify "Done. Pull request: ${PR_URL:-unknown}.$extra Once the pull request is merged and Argo has synced, $where. Total run time: ${total} s."
  elif [ "$FINAL" = "failed" ]; then notify "The run stopped. Fix the cause and run it again: steps that are already done are skipped."
  else notify "Finished: $FINAL"; fi
  rm -rf "$TMP"
  exit "$rc"
}
trap finish EXIT

# ---- GitHub API helper. Result: $CODE (HTTP status) and $RESP (body). Token never printed.
# API_TOKEN (set for one call) overrides GH_TOKEN, e.g. the repository-creating token.
api() {
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS -o "$TMP/resp" -w '%{http_code}' -X "$method"
    -H "Authorization: Bearer ${API_TOKEN:-${GH_TOKEN:?GH_TOKEN is not set}}"
    -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
  [ -n "$body" ] && args+=(-d "$body")
  CODE=$(curl "${args[@]}" "$API$path") || die "cannot reach GitHub"
  RESP=$(cat "$TMP/resp")
}
api_fail() { die "GitHub answered $CODE for $1: $(jq -r '.message // empty' <<<"$RESP" 2>/dev/null)"; }

# ---- 1. Check the request before anything is touched.
[ -n "$SERVICE" ] || die "SERVICE_NAME is required"
[[ "$SERVICE" =~ ^[a-z][a-z0-9-]{1,28}[a-z0-9]$ ]] \
  || die "bad service name '$(show "$SERVICE")': 3 to 30 characters, lowercase letters, numbers and hyphens, starting with a letter"
[[ "$SERVICE" != *--* ]] || die "bad service name '$(show "$SERVICE")': no double hyphens"
for r in $RESERVED; do [ "$SERVICE" = "$r" ] && die "'$(show "$SERVICE")' is a reserved name"; done
[[ "$TEAM"  =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$ ]] || die "TEAM is required (letters, numbers, - _ .)"
[[ "$OWNER" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$ ]] || die "OWNER is required (letters, numbers, - _ .)"
[[ "$NEW_REPO_PRIVATE" =~ ^(true|false)$ ]] || die "NEW_REPO_PRIVATE must be true or false"
[[ "$TEMPLATE_REPO" =~ ^[A-Za-z0-9._-]+$ ]] || die "TEMPLATE_REPO has characters that are not allowed"
case "$LANGUAGE" in Go|Python) ;; *) die "the language '$(show "$LANGUAGE")' is not supported (Go or Python). Nothing was created." ;; esac
[[ "$AWS_ACCOUNT_ID" =~ ^[0-9]{12}$ ]] || die "AWS_ACCOUNT_ID must be 12 digits"

# ---- 2. Take the lease.
ledger_take_lease "$SERVICE" "$RUN_ID"; rc=$?
case $rc in
  0) HAVE_LEASE=1; notify "Started run $RUN_ID for \`$SERVICE\` (team $TEAM)." ;;
  1) say "another run is already handling $SERVICE, nothing to do"
     FINAL="skipped: another run holds the lease"; trap - EXIT
     notify "Skipped: another run is already handling \`$SERVICE\`."
     { echo "### Front door: \`$SERVICE\` (skipped)"; echo; echo "Another run holds the lease for this service."; } >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
     rm -rf "$TMP"; exit 0 ;;
  *) die "could not take the lease" ;;
esac

# ---- 3. Already on main (any environment)? Then leave it alone, even if only one exists.
for env in $ENVIRONMENTS; do
  api GET "$REPO/contents/services/$SERVICE/$env/values.yaml?ref=main"
  case $CODE in
    200) say "$SERVICE is already on main ($env), nothing to create"
         FINAL="skipped: already on main"
         SUMMARY+=("| (all) | already on main ($env) | - | - |")
         exit 0 ;;
    404) ;;
    *)   api_fail "reading main" ;;
  esac
done

# ---- Steps. Each looks first, creates only what is missing, then the ledger records it.
record() {  # record <step> <what happened> <seconds> <reused: 1 if it already existed>
  local step="$1" result="$2" secs="$3" reused="${4:-0}" led
  ledger_step_done "$SERVICE" "$step" "$RUN_ID" >/dev/null 2>&1; local rc=$?
  case $rc in
    0) led="recorded" ;;
    1) led="already recorded" ;;
    3) die "lost the lease for $SERVICE, stopping before step $step" ;;
    *) die "ledger error at step $step" ;;
  esac
  if [ "$led" = "already recorded" ]; then
    if [ "$reused" = 1 ]; then result="skipped (already done)"
    else result="created again, the ledger said done but it was missing: $result"; fi
  fi
  SUMMARY+=("| $step | $result | $led | $secs |")
  say "$step: $result (ledger: $led)"
  local fin st
  fin=$(date -u +%H:%M:%S); st=$(date -u -d "@$(( $(date +%s) - secs ))" +%H:%M:%S)
  notify "Step \`$step\`: $result (ledger: $led, $secs s, $st to $fin UTC)"
  [ "$FAIL_AFTER" = "$step" ] && die "forced failure after $step (test hook)"
  return 0
}

# FD-03. Create the service's repository from the template. Off unless CREATE_REPO=1.
step_repo() {
  [ "$CREATE_REPO" = 1 ] || return 0
  local t=$SECONDS result reused=0
  local tpl="/repos/$GITOPS_OWNER/$TEMPLATE_REPO" mine="/repos/$GITOPS_OWNER/$SERVICE"

  API_TOKEN="$REPO_TOKEN" api GET "$tpl"
  [ "$CODE" = 200 ] || api_fail "reading the template repository '$(show "$TEMPLATE_REPO")'"
  [ "$(jq -r '.is_template' <<<"$RESP")" = true ] \
    || die "'$(show "$TEMPLATE_REPO")' is not marked as a template repository"

  API_TOKEN="$REPO_TOKEN" api GET "$mine"
  case $CODE in
    200) if [ "$(jq -r '.template_repository.name // empty' <<<"$RESP")" = "$TEMPLATE_REPO" ]; then
           result="reused existing repository"; reused=1
         else
           die "a repository called '$(show "$SERVICE")' already exists and was not made from the template. Not touching it. Choose another name."
         fi ;;
    404) local body
         body=$(jq -nc --arg o "$GITOPS_OWNER" --arg n "$SERVICE" --arg d "Created by the front door for team $TEAM" \
                 --argjson p "$NEW_REPO_PRIVATE" '{owner:$o,name:$n,description:$d,private:$p}')
         API_TOKEN="$REPO_TOKEN" api POST "$tpl/generate" "$body"
         [ "$CODE" = 201 ] || api_fail "creating the repository from the template"
         result="created repository from the template" ;;
    *)   api_fail "looking for the repository" ;;
  esac
  REPO_URL="https://github.com/$GITOPS_OWNER/$SERVICE"
  record repo "$result" $((SECONDS - t)) "$reused"
}

# FD-03. Put the service's name where the template had its own name. Looks first: a file that no
# longer has the template's name is left alone, so a re-run changes nothing.
step_repo_name() {
  [ "$CREATE_REPO" = 1 ] || return 0
  local t=$SECONDS f mine="/repos/$GITOPS_OWNER/$SERVICE" changed="" kept="" tries sha text new arrived=0
  for f in $NAME_FILES; do
    tries=0
    while :; do   # GitHub fills a new repository in a moment after it answers, so wait for the first file
      API_TOKEN="$REPO_TOKEN" api GET "$mine/contents/$f"
      if [ "$CODE" = 404 ] && [ "$arrived" = 0 ] && [ "$tries" -lt 10 ]; then tries=$((tries + 1)); sleep "${REPO_POLL_SLEEP:-3}"; continue; fi
      break
    done
    [ "$CODE" = 200 ] && arrived=1
    case $CODE in
      200) sha=$(jq -r '.sha' <<<"$RESP"); text=$(jq -r '.content' <<<"$RESP" | base64 -d)
           if [[ "$text" == *"$PLACEHOLDER_NAME"* ]]; then
             new="${text//$PLACEHOLDER_NAME/$SERVICE}"
             API_TOKEN="$REPO_TOKEN" api PUT "$mine/contents/$f" \
               "$(jq -nc --arg m "Use the service name in $f (front door)" --arg c "$(printf '%s\n' "$new" | base64 -w0)" --arg s "$sha" '{message:$m,content:$c,sha:$s}')"
             [ "$CODE" = 200 ] || api_fail "updating $f in the new repository"
             changed="$changed $f"
           else kept="$kept $f"; fi ;;
      404) [ "$f" = "$SENTINEL_FILE" ] && die "the new repository has no $SENTINEL_FILE, so the template did not arrive"
           kept="$kept $f" ;;
      *)   api_fail "reading $f in the new repository" ;;
    esac
  done
  local result reused=0
  if [ -z "$changed" ]; then result="already named (${kept# })"; reused=1; else result="named the service in${changed}"; fi
  record repo-name "$result" $((SECONDS - t)) "$reused"
}

step_branch() {
  local t=$SECONDS result reused=0
  api GET "$REPO/git/ref/heads/$BRANCH"
  case $CODE in
    200) result="reused existing branch"; reused=1 ;;
    404) api GET "$REPO/git/ref/heads/main"; [ "$CODE" = 200 ] || api_fail "reading main"
         local sha; sha=$(jq -r '.object.sha' <<<"$RESP")
         api POST "$REPO/git/refs" "$(jq -nc --arg r "refs/heads/$BRANCH" --arg s "$sha" '{ref:$r,sha:$s}')"
         [ "$CODE" = 201 ] || api_fail "creating the branch"
         result="created branch" ;;
    *)   api_fail "looking for the branch" ;;
  esac
  record branch "$result" $((SECONDS - t)) "$reused"
}

values_file() {  # values_file <dev|prod>
  if [ "$WORKLOAD" = "Worker" ]; then
    cat <<YAML
# Created by the front door. A worker has no web address and no health-check path.
# The image below is a placeholder (traefik/whoami) so the pod runs straight away. The service's
# own build replaces it by changing image.repository, image.tag and image.digest in a PR.
workload: worker
team: $TEAM
owner: $OWNER
environment: $1
image:
  repository: $PLACEHOLDER_REPOSITORY
  tag: $PLACEHOLDER_TAG
  digest: $PLACEHOLDER_DIGEST
env:
  WHOAMI_PORT_NUMBER: "8080"
YAML
    return
  fi
  cat <<YAML
# Created by the front door. The image below is a placeholder (traefik/whoami) so the
# service is live straight away. The service's own build replaces it by changing
# image.repository, image.tag and image.digest in a PR.
team: $TEAM
owner: $OWNER
environment: $1
image:
  repository: $PLACEHOLDER_REPOSITORY
  tag: $PLACEHOLDER_TAG
  digest: $PLACEHOLDER_DIGEST
port: 8080
probes:
  liveness:
    path: /healthz
  readiness:
    path: /readyz
env:
  WHOAMI_PORT_NUMBER: "8080"
YAML
}

step_folder() {  # one file per environment; each is looked for first, only missing ones are made
  local t=$SECONDS env made="" kept="" content
  for env in $ENVIRONMENTS; do
    local path="services/$SERVICE/$env/values.yaml"
    api GET "$REPO/contents/$path?ref=$BRANCH"
    case $CODE in
      200) kept="$kept $env" ;;
      404) content=$(values_file "$env" | base64 -w0)
           api PUT "$REPO/contents/$path" \
             "$(jq -nc --arg m "Add $SERVICE $env (front door)" --arg c "$content" --arg b "$BRANCH" '{message:$m,content:$c,branch:$b}')"
           [ "$CODE" = 201 ] || api_fail "creating $path"
           made="$made $env"
           [ "$FAIL_AFTER" = "dev-file" ] && [ "$env" = dev ] && die "forced failure after the dev file (test hook)" ;;
      *)   api_fail "looking for $path" ;;
    esac
  done
  local result reused=0
  if [ -z "$made" ]; then result="reused existing files (${kept# })"; reused=1
  elif [ -z "$kept" ]; then result="created values.yaml in ${made# }"
  else result="created${made}, reused${kept}"; fi
  record folder "$result" $((SECONDS - t)) "$reused"
}

step_pull_request() {
  local t=$SECONDS result reused=0
  api GET "$REPO/pulls?state=open&head=$GITOPS_OWNER:$BRANCH"
  [ "$CODE" = 200 ] || api_fail "looking for the pull request"
  if [ "$(jq 'length' <<<"$RESP")" -gt 0 ]; then
    PR_URL=$(jq -r '.[0].html_url' <<<"$RESP"); result="reused open PR"; reused=1
  else
    local body="Added by the front door for \`$SERVICE\` (team: $TEAM, owner: $OWNER, workload: $WORKLOAD).

This adds services/$SERVICE/dev/values.yaml and services/$SERVICE/prod/values.yaml.
After merge, Argo CD deploys $SERVICE-dev and $SERVICE-prod.
The image is a placeholder (traefik/whoami) until the service's own build replaces it."
    api POST "$REPO/pulls" "$(jq -nc --arg t "Add service $SERVICE" --arg h "$BRANCH" --arg b "$body" '{title:$t,head:$h,base:"main",body:$b}')"
    [ "$CODE" = 201 ] || api_fail "opening the pull request"
    PR_URL=$(jq -r '.html_url' <<<"$RESP"); result="opened PR"
  fi
  record pull-request "$result" $((SECONDS - t)) "$reused"
}

# ---- FD-05. The Terraform for one environment, built from terraform/services/_example.
# Only the three things that belong to this service are changed. If the example stops looking
# the way this expects, the run stops instead of writing something wrong.
tf_main() {  # tf_main <env>  (prints main.tf)
  local env="$1" out
  out=$(sed -E \
    -e "s|^([[:space:]]*namespace[[:space:]]*=[[:space:]]*)\"example\"|\\1\"$env\"|" \
    -e "s|^([[:space:]]*service_account[[:space:]]*=[[:space:]]*)\"example\"|\\1\"$SERVICE-$env\"|" \
    -e "s|^([[:space:]]*role_name[[:space:]]*=[[:space:]]*)\"linkly-svc-example-role\"|\\1\"linkly-svc-$SERVICE-$env-role\"|" \
    -e 's|"\.\./\.\./modules/|"../../../modules/|' \
    "$EXAMPLE_DIR/main.tf") || return 1
  # The example is one folder shallower (services/_example) than <name>/<env>, so its module paths
  # need one more "../". Stop if any module path is not fixed.
  grep -q '"\.\./\.\./modules/' <<<"$out" && return 1
  grep -q '"\.\./\.\./\.\./modules/' <<<"$out" || return 1
  grep -q 'example' <<<"$out" && return 1
  grep -q "namespace[[:space:]]*=[[:space:]]*\"$env\"" <<<"$out" || return 1
  grep -q "service_account[[:space:]]*=[[:space:]]*\"$SERVICE-$env\"" <<<"$out" || return 1
  grep -q "role_name[[:space:]]*=[[:space:]]*\"linkly-svc-$SERVICE-$env-role\"" <<<"$out" || return 1
  printf '%s\n' "$out"
}

tf_main_shared() {  # the image repository example: only the module path needs fixing
  local out
  out=$(sed -E 's|"\.\./\.\./modules/|"../../../modules/|' "$EXAMPLE_ROOT/ecr/main.tf") || return 1
  grep -q '"\.\./\.\./modules/' <<<"$out" && return 1
  grep -q '"\.\./\.\./\.\./modules/service-ecr"' <<<"$out" || return 1
  printf '%s\n' "$out"
}

tf_vars() {  # tf_vars <env>
  if [ "$1" = shared ]; then
    cat <<TFV
# Created by the front door for $SERVICE (shared by dev and prod). No secrets here.
service_name = "$SERVICE"

default_tags = {
  Team        = "$TEAM"
  Service     = "$SERVICE"
  Environment = "shared"
  CostCentre  = "engineering"
}
TFV
    return
  fi
  local res="bucket_name = \"linkly-svc-$SERVICE-$1-$AWS_ACCOUNT_ID\""
  [ "$AWS_NEEDS" = "SQS queue" ] && res="queue_name = \"linkly-svc-$SERVICE-$1\""
  cat <<TFV
# Created by the front door for $SERVICE ($1). No secrets here.
$res

default_tags = {
  Team        = "$TEAM"
  Service     = "$SERVICE"
  Environment = "$1"
  CostCentre  = "engineering"
}
TFV
}

# versions.tf is copied from the example, with the example's placeholder state key replaced by this stack's key.
tf_versions() {
  local out
  out=$(sed "s|services/example-service/example-env/|services/$SERVICE/$1/|" "$EXAMPLE_DIR/versions.tf") || return 1
  grep -q "^    key          = \"services/$SERVICE/$1/terraform.tfstate\"$" <<<"$out" || return 1
  printf '%s\n' "$out"
}

step_terraform() {  # step_terraform <dev|prod>: one branch, four files and one PR for this environment
  local env="$1" step="terraform-$1" t=$SECONDS
  local R="/repos/$PLATFORM_REPO" br="front-door/$SERVICE-tf-$env" dir="terraform/services/$SERVICE/$env"
  local created=0 made_files=0 pr
  # "shared" is the image repository and publish role: one per service, for dev and prod.
  local EXAMPLE_DIR="$EXAMPLE_DIR" TF_MARK="$TF_MARK" TF_KIND="$TF_KIND"
  if [ "$env" = shared ]; then
    EXAMPLE_DIR="$EXAMPLE_ROOT/ecr"; TF_MARK="modules/service-ecr"; TF_KIND="an image repository"
  fi

  # Already on the base branch? Then it was done before. Leave it alone.
  api GET "$R/contents/$dir/main.tf?ref=$TF_BASE"
  case $CODE in
    200) jq -r '.content' <<<"$RESP" | base64 -d | grep -q "$TF_MARK" \
           || die "$dir is already on $TF_BASE for a different kind of AWS resource. Nothing was changed. Add the new resource to it by hand, in a pull request."
         record "$step" "already on $TF_BASE" $((SECONDS - t)) 1; return 0 ;;
    404) ;;
    *)   api_fail "looking for $dir on $TF_BASE" ;;
  esac

  local main_tf
  if [ "$env" = shared ]; then main_tf=$(tf_main_shared); else main_tf=$(tf_main "$env"); fi
  [ -n "$main_tf" ] || die "$EXAMPLE_DIR/main.tf is not in the shape the front door expects. Nothing was created for $env."

  api GET "$R/git/ref/heads/$br"
  case $CODE in
    200) ;;
    404) api GET "$R/git/ref/heads/$TF_BASE"; [ "$CODE" = 200 ] || api_fail "reading $TF_BASE"
         local sha; sha=$(jq -r '.object.sha' <<<"$RESP")
         api POST "$R/git/refs" "$(jq -nc --arg r "refs/heads/$br" --arg s "$sha" '{ref:$r,sha:$s}')"
         [ "$CODE" = 201 ] || api_fail "creating the Terraform branch"
         created=1 ;;
    *)   api_fail "looking for the Terraform branch" ;;
  esac

  local name content path
  # The plan runs "terraform init -lockfile=readonly", so each folder needs the example's lock file.
  local files="main.tf variables.tf versions.tf terraform.tfvars"
  [ -f "$EXAMPLE_ROOT/.terraform.lock.hcl" ] && files="$files .terraform.lock.hcl"
  for name in $files; do
    path="$dir/$name"
    api GET "$R/contents/$path?ref=$br"
    case $CODE in
      200) if [ "$name" = main.tf ]; then
             jq -r '.content' <<<"$RESP" | base64 -d | grep -q "$TF_MARK" \
               || die "$path on $br is for a different kind of AWS resource. Nothing was changed."
           fi ;;
      404) case $name in
             main.tf)          content=$(printf '%s\n' "$main_tf" | base64 -w0) ;;
             terraform.tfvars) content=$(tf_vars "$env" | base64 -w0) ;;
             versions.tf)      vt=$(tf_versions "$env") || die "$EXAMPLE_DIR/versions.tf has no backend block with the placeholder state key. Nothing was created for $env."
                               content=$(printf '%s\n' "$vt" | base64 -w0) ;;
             .terraform.lock.hcl) content=$(base64 -w0 < "$EXAMPLE_ROOT/$name") ;;
             *)                content=$(base64 -w0 < "$EXAMPLE_DIR/$name") ;;
           esac
           api PUT "$R/contents/$path" \
             "$(jq -nc --arg m "Add $SERVICE $env Terraform (front door)" --arg c "$content" --arg b "$br" '{message:$m,content:$c,branch:$b}')"
           [ "$CODE" = 201 ] || api_fail "creating $path"
           created=1 ;;
      *)   api_fail "looking for $path" ;;
    esac
  done

  api GET "$R/pulls?state=open&head=${PLATFORM_REPO%%/*}:$br"
  [ "$CODE" = 200 ] || api_fail "looking for the Terraform pull request"
  if [ "$(jq 'length' <<<"$RESP")" -gt 0 ]; then
    pr=$(jq -r '.[0].html_url' <<<"$RESP")
  else
    local res_line="Bucket: linkly-svc-$SERVICE-$env-$AWS_ACCOUNT_ID"
    [ "$AWS_NEEDS" = "SQS queue" ] && res_line="Queue: linkly-svc-$SERVICE-$env (dead-letter queue: linkly-svc-$SERVICE-$env-dlq)"
    local detail="Role: linkly-svc-$SERVICE-$env-role (inside the service permissions boundary)
Namespace and service account: $env / $SERVICE-$env"
    local intro="$TF_KIND and the role that lets the service use it"
    if [ "$env" = shared ]; then
      res_line="Image repository: linkly-svc-$SERVICE (tags cannot be changed, images are scanned on push)"
      detail="Publish role: linkly-svc-$SERVICE-publish (inside the service permissions boundary).
It can push to that one repository, and only from the main branch of the $SERVICE repository."
      intro="$TF_KIND and the role that lets the service's build push images to it"
    fi
    local body="Added by the front door for \`$SERVICE\` ($env): $intro.

$res_line
$detail

The Terraform Services workflow posts the plan on this PR. Read it before you approve.
Nothing is created in AWS until this reaches main: the apply runs on a push to main."
    api POST "$R/pulls" "$(jq -nc --arg t "Add $SERVICE $env AWS resources" --arg h "$br" --arg b "$body" --arg base "$TF_BASE" '{title:$t,head:$h,base:$base,body:$b}')"
    [ "$CODE" = 201 ] || api_fail "opening the Terraform pull request"
    pr=$(jq -r '.html_url' <<<"$RESP"); created=1
  fi
  TF_PR_URLS+=("$pr")
  if [ "$created" = 1 ]; then record "$step" "opened Terraform PR" $((SECONDS - t)) 0
  else record "$step" "reused open Terraform PR" $((SECONDS - t)) 1; fi
}

step_repo
step_repo_name
step_branch
step_folder
step_pull_request

if [ "$TERRAFORM_PRS" = 1 ]; then
  step_terraform shared   # every service needs somewhere to publish its image
  if [ "$AWS_NEEDS" = "S3 bucket" ] || [ "$AWS_NEEDS" = "SQS queue" ]; then
    for env in $ENVIRONMENTS; do step_terraform "$env"; done
  else
    say "terraform: skipped, no AWS needs"
    notify "Step \`terraform\`: skipped, no AWS needs"
  fi
fi

FINAL="done"
say "done. Pull request: $PR_URL"
