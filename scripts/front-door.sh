#!/usr/bin/env bash
# The front door (FD-02 step-runner, FD-04 gitops step).
#
# Given a service name, it opens ONE pull request on the gitops repo that adds
#   services/<name>/dev/values.yaml  and  services/<name>/prod/values.yaml
# (the layout the services ApplicationSet watches: one Argo app per folder).
# Run it twice with the same name and the second run creates nothing new.
#
# How it stays safe to repeat:
#   1. It takes a lease in the ledger, so two runs for the same name cannot work at once.
#   2. Every step LOOKS FIRST (does the branch exist? the file? the PR?) and only creates
#      what is missing. The ledger then records the step. The ledger cannot make a step
#      happen once, so the looking is what prevents duplicates.
#   3. If the service is already on main, it stops and says so.
#
# Needs: curl, jq, the AWS CLI (role: dynamodb:UpdateItem on the ledger only), and
# a GitHub token for the gitops repo (GH_TOKEN, from the GitHub App). The token is never printed.
#
# Inputs (environment): SERVICE_NAME, TEAM, OWNER, GH_TOKEN
# Optional: RUN_ID (default: GITHUB_RUN_ID), FAIL_AFTER=branch|dev-file|folder (test hook for FD-07)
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

# The first image is a placeholder that is already proven on the cluster (traefik/whoami),
# so the service is live on HTTPS straight away. The service's own build replaces it later.
PLACEHOLDER_REPOSITORY="${PLACEHOLDER_REPOSITORY:-traefik/whoami}"
PLACEHOLDER_TAG="${PLACEHOLDER_TAG:-v1.10.3}"
# Same digest as services/whoami in the gitops repo, which is known to run on the cluster.
PLACEHOLDER_DIGEST="${PLACEHOLDER_DIGEST:-sha256:02d8fe035f170f91cbb5e458a57f4cefab747436f8244a0eb2d66785fe5e565f}"
ENVIRONMENTS="dev prod"

RESERVED="root cert-manager traefik monitoring external-dns argocd default kube-system"

TMP=$(mktemp -d)
SUMMARY=()      # lines for the summary table
HAVE_LEASE=0
FINAL="failed"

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
    [ -n "${PR_URL:-}" ] && { echo; echo "Pull request: $PR_URL"; }
  } >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
  if [ "$FINAL" = "done" ]; then notify "Done. Pull request: ${PR_URL:-unknown}"
  elif [ "$FINAL" = "failed" ]; then notify "The run stopped. Fix the cause and run it again: steps that are already done are skipped."
  else notify "Finished: $FINAL"; fi
  rm -rf "$TMP"
  exit "$rc"
}
trap finish EXIT

# ---- GitHub API helper. Result: $CODE (HTTP status) and $RESP (body). Token never printed.
api() {
  local method="$1" path="$2" body="${3:-}"
  local args=(-sS -o "$TMP/resp" -w '%{http_code}' -X "$method"
    -H "Authorization: Bearer ${GH_TOKEN:?GH_TOKEN is not set}"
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
  notify "Step \`$step\`: $result (ledger: $led, $secs s)"
  [ "$FAIL_AFTER" = "$step" ] && die "forced failure after $step (test hook)"
  return 0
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
    path: /health
  readiness:
    path: /health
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
    local body="Added by the front door for \`$SERVICE\` (team: $TEAM, owner: $OWNER).

This adds services/$SERVICE/dev/values.yaml and services/$SERVICE/prod/values.yaml.
After merge, Argo CD deploys $SERVICE-dev and $SERVICE-prod.
The image is a placeholder (traefik/whoami) until the service's own build replaces it."
    api POST "$REPO/pulls" "$(jq -nc --arg t "Add service $SERVICE" --arg h "$BRANCH" --arg b "$body" '{title:$t,head:$h,base:"main",body:$b}')"
    [ "$CODE" = 201 ] || api_fail "opening the pull request"
    PR_URL=$(jq -r '.html_url' <<<"$RESP"); result="opened PR"
  fi
  record pull-request "$result" $((SECONDS - t)) "$reused"
}

step_branch
step_folder
step_pull_request

FINAL="done"
say "done. Pull request: $PR_URL"
