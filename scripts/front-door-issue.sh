#!/usr/bin/env bash
# Reads a "New service" issue and hands the request to scripts/front-door.sh.
#
# Needs: ISSUE_NUMBER, ISSUE_TOKEN (this repo, issues: read and write), GH_TOKEN (gitops repo).
# The issue text is untrusted. It is only ever read as data here, and front-door.sh checks
# every value again with strict patterns before anything is created.
set -uo pipefail
cd "$(dirname "$0")/.."

API="${GITHUB_API_URL:-https://api.github.com}"
ISSUE_NUMBER="${ISSUE_NUMBER:?ISSUE_NUMBER is required}"
[[ "$ISSUE_NUMBER" =~ ^[0-9]+$ ]] || { echo "front-door-issue: bad issue number" >&2; exit 1; }
export ISSUE_NUMBER

# Keep the reply in a variable (no temp file). The last line of curl's output is the HTTP status.
REPLY=$(curl -sS -w '\n%{http_code}' \
  -H "Authorization: Bearer ${ISSUE_TOKEN:?ISSUE_TOKEN is required}" -H "Accept: application/vnd.github+json" \
  "$API/repos/${GITHUB_REPOSITORY:?}/issues/$ISSUE_NUMBER") || { echo "front-door-issue: cannot reach GitHub" >&2; exit 1; }
CODE="${REPLY##*$'\n'}"
ISSUE_JSON="${REPLY%$'\n'*}"
[ "$CODE" = 200 ] || { echo "front-door-issue: GitHub answered $CODE for the issue" >&2; exit 1; }
[ -n "$ISSUE_JSON" ] && jq -e . >/dev/null 2>&1 <<<"$ISSUE_JSON" || { echo "front-door-issue: GitHub sent no usable issue" >&2; exit 1; }

reply() {  # comment on the issue (the issue number was checked above)
  curl -sS -o /dev/null -X POST -H "Authorization: Bearer $ISSUE_TOKEN" -H "Accept: application/vnd.github+json" \
    "$API/repos/$GITHUB_REPOSITORY/issues/$ISSUE_NUMBER/comments" -d "$(jq -nc --arg b "$1" '{body:$b}')" || true
}

# ---- Who and what may start the front door. Silent for strangers: no comment, no run.
assoc=$(jq -r '.author_association' <<<"$ISSUE_JSON")
case "$assoc" in OWNER|MEMBER|COLLABORATOR) ;; *) echo "front-door-issue: author is '$assoc', not a member. Ignoring."; exit 0 ;; esac
jq -e '.pull_request == null' <<<"$ISSUE_JSON" >/dev/null || { echo "front-door-issue: this is a pull request, ignoring"; exit 0; }
jq -e '[.labels[].name] | index("new-service")' <<<"$ISSUE_JSON" >/dev/null || { echo "front-door-issue: no new-service label, ignoring"; exit 0; }
[ "$(jq -r '.state' <<<"$ISSUE_JSON")" = open ] || { echo "front-door-issue: issue is closed, ignoring"; exit 0; }

# ---- Read the form. Each answer is the first non-empty line under its "### " heading.
BODY=$(jq -r '.body // ""' <<<"$ISSUE_JSON" | tr -d '\r')
show() { local v="${1//[^A-Za-z0-9._ -]/}"; echo "${v:0:40}"; }
field() { awk -v h="### $1" '$0==h{f=1;next} f&&NF{print;exit}' <<<"$BODY"; }

name=$(field "Service name"); squad=$(field "Squad"); lang=$(field "Language")
workload=$(field "Workload type"); aws_needs=$(field "AWS needs")
author=$(jq -r '.user.login' <<<"$ISSUE_JSON")

if [ "$workload" != "Web service" ] && [ "$workload" != "Worker" ]; then reply "Stopped: only web services and workers are supported. Nothing was created."; exit 1; fi
if [ "$lang" != "Go" ] && [ "$lang" != "Python" ]; then reply "Stopped: only Go and Python are supported. Nothing was created."; exit 1; fi

note=""
if [ "$aws_needs" = "S3 bucket" ] || [ "$aws_needs" = "SQS queue" ]; then
  thing=bucket; [ "$aws_needs" = "SQS queue" ] && thing=queue
  if [ "${TERRAFORM_PRS:-}" = 1 ]; then
    note="Terraform pull requests for the $thing (dev and prod) and the image repository will be opened for review. Nothing is created in AWS until they reach main."
  else
    note="AWS resources are not created yet, so this request only creates the service."
  fi
fi
if [ -z "$note" ] && [ "${TERRAFORM_PRS:-}" = 1 ]; then
  note="A Terraform pull request for the image repository and publish role will be opened for review. Nothing is created in AWS until it reaches main."
fi
reply "Request read: service \`$(show "$name")\`, squad \`$(show "$squad")\`, owner @$(show "$author"), AWS needs: $(show "${aws_needs:-none}"). $note"

export SERVICE_NAME="$name" TEAM="$squad" OWNER="$author" AWS_NEEDS="$aws_needs" LANGUAGE="$lang" WORKLOAD="$workload"
exec bash scripts/front-door.sh
