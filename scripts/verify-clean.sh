#!/usr/bin/env bash
# verify-clean.sh: prove that nothing billable is left after a teardown.
#
# READ-ONLY. It only runs describe, list, get and head calls. It changes nothing.
#
# HOW TO RUN
#   aws sso login --profile team-charlie
#   export AWS_PROFILE=team-charlie
#   scripts/verify-clean.sh                 # all checks
#   scripts/verify-clean.sh --only lb,volumes   # a few checks (for example, before the destroy)
#   scripts/verify-clean.sh --strict        # also fail on leftover service buckets and queues
#
# EXIT CODE
#   0  nothing billable is left
#   1  something is left (the list is printed)
#   2  a check could not run (not logged in, no permission). This is NOT a pass.
#      This includes the kept-on-purpose lines: "unable to verify" is not the same as "not found".
#
# WHAT IT CHECKS (in eu-west-2), key in brackets for --only
#   [eks]       EKS clusters
#   [nat]       NAT gateways (pending or available)
#   [eip]       Elastic IP addresses (every public IPv4 address is billed)
#   [lb]        Load balancers (application, network and classic)
#   [volumes]   Disks that nothing uses
#   [instances] EC2 instances (anything not terminated)
#   [eni]       Network interfaces that nothing uses
#   [logs]      EKS log groups left behind (they charge for stored data)
#   [vpc]       The platform VPC (does not bill on its own, but means teardown is unfinished)
#   [svc]       linkly-svc-* buckets and queues. Listed always. Counted as a failure only with --strict,
#               because service folders keep them on purpose (see docs/teardown.md).
#
# KEPT ON PURPOSE (printed at the end, never a failure)
#   State bucket, Route 53 zone, ledger table, deploy key parameter (name only, never the value),
#   GitHub login roles, ECR repositories.
#
# The output has no secrets: it prints resource IDs and names, never the public access address,
# never account keys, and never the value of any parameter.

set -uo pipefail

REGION="${REGION:-eu-west-2}"
STATE_BUCKET="${STATE_BUCKET:-golden-path-state-673664038538}"
ZONE_ID="${ZONE_ID:-Z06302521ATROHEMMNL9J}"
LEDGER_TABLE="${LEDGER_TABLE:-golden-path-ledger}"          # CONFIRM: the table name in terraform/persistent
DEPLOY_KEY_PARAM="${DEPLOY_KEY_PARAM:-/golden-path/argocd/gitops-deploy-key}"
VPC_TEAM_TAG="${VPC_TEAM_TAG:-platform}"

STRICT=0
ONLY=""
while (( $# > 0 )); do
  case "$1" in
    --strict) STRICT=1 ;;
    --only)   shift; ONLY="${1:-}" ;;
    -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

want() { [[ -z "$ONLY" ]] || [[ ",$ONLY," == *",$1,"* ]]; }

# --- No long-lived keys. Temporary keys (with a session token) are fine. ---
if [[ -n "${AWS_ACCESS_KEY_ID:-}" && -z "${AWS_SESSION_TOKEN:-}" ]]; then
  echo "Refusing to run: AWS_ACCESS_KEY_ID is set without a session token (a long-lived key)." >&2
  echo "Unset it and log in with SSO: unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY" >&2
  exit 2
fi

# --- Make sure we are logged in. Print the role name only, not the account. ---
who=$(aws sts get-caller-identity --query Arn --output text 2>/dev/null) || {
  echo "Not logged in. Run: aws sso login --profile team-charlie, then export AWS_PROFILE=team-charlie" >&2
  exit 2
}
echo "verify-clean  $(date -u +%Y-%m-%dT%H:%M:%SZ)  region=$REGION  role=$(basename "$(dirname "$who")" 2>/dev/null | sed 's/AWSReservedSSO_//;s/_[0-9a-f]\{16\}$//')"
echo

LEFT=0   # things left that count as failures
ERR=0    # checks that could not run
NOTES=0  # service resources listed but not counted

clean_list() { tr '\t' '\n' | sed '/^$/d;/^None$/d'; }

# check <key> <label> <kind: billing|service> <command...>
check() {
  local key="$1" label="$2" kind="$3"; shift 3
  want "$key" || return 0
  local out rc
  out=$("$@" 2>&1); rc=$?
  if (( rc != 0 )); then
    local why="command failed"
    grep -qiE "AccessDenied|not authorized|UnauthorizedOperation" <<<"$out" && why="access denied"
    grep -qiE "token|expired|Unable to locate credentials" <<<"$out" && why="not logged in or session expired"
    printf '[ERROR] %-34s could not check (%s)\n' "$label" "$why"
    ERR=$((ERR+1))
    return 0
  fi
  out=$(clean_list <<<"$out")
  if [[ -z "$out" ]]; then
    printf '[ OK  ] %s\n' "$label"
    return 0
  fi
  if [[ "$kind" == "service" && $STRICT -eq 0 ]]; then
    printf '[NOTE ] %s (kept by service folders, not a failure)\n' "$label"
    NOTES=$((NOTES+1))
  else
    printf '[LEFT ] %s\n' "$label"
    LEFT=$((LEFT+1))
  fi
  sed 's/^/          /' <<<"$out"
}

echo "== Billable checks =="
check eks       "EKS clusters"                 billing aws eks list-clusters --region "$REGION" --query 'clusters[]' --output text
check nat       "NAT gateways"                 billing aws ec2 describe-nat-gateways --region "$REGION" \
                  --filter Name=state,Values=pending,available --query 'NatGateways[].NatGatewayId' --output text
check eip       "Elastic IP addresses"         billing aws ec2 describe-addresses --region "$REGION" \
                  --query 'Addresses[].AllocationId' --output text
check lb        "Load balancers (v2)"          billing aws elbv2 describe-load-balancers --region "$REGION" \
                  --query 'LoadBalancers[].LoadBalancerName' --output text
check lb        "Load balancers (classic)"     billing aws elb describe-load-balancers --region "$REGION" \
                  --query 'LoadBalancerDescriptions[].LoadBalancerName' --output text
check volumes   "Unused disks"                 billing aws ec2 describe-volumes --region "$REGION" \
                  --filters Name=status,Values=available --query 'Volumes[].VolumeId' --output text
check instances "EC2 instances"                billing aws ec2 describe-instances --region "$REGION" \
                  --filters Name=instance-state-name,Values=pending,running,stopping,stopped \
                  --query 'Reservations[].Instances[].InstanceId' --output text
check eni       "Unused network interfaces"    billing aws ec2 describe-network-interfaces --region "$REGION" \
                  --filters Name=status,Values=available --query 'NetworkInterfaces[].NetworkInterfaceId' --output text
check logs      "EKS log groups"               billing aws logs describe-log-groups --region "$REGION" \
                  --log-group-name-prefix /aws/eks --query 'logGroups[].logGroupName' --output text
check vpc       "Platform VPC (unfinished teardown)" billing aws ec2 describe-vpcs --region "$REGION" \
                  --filters Name=isDefault,Values=false "Name=tag:Team,Values=$VPC_TEAM_TAG" \
                  --query 'Vpcs[].VpcId' --output text

want svc && { echo; echo "== Service resources =="; }
check svc "Buckets named linkly-svc-*" service aws s3api list-buckets \
                  --query "Buckets[?starts_with(Name, 'linkly-svc-')].Name" --output text
check svc "Queues named linkly-svc-*"  service aws sqs list-queues --region "$REGION" \
                  --queue-name-prefix linkly-svc- --query 'QueueUrls[]' --output text

# --- Kept on purpose: shown for the record, never a failure. ---
# Three answers: present, not found, or unable to verify.
# "Unable to verify" means the call failed for another reason (no permission, session expired),
# so we do NOT know whether the resource exists. It counts as an error, like any other check.
kept() {
  local label="$1"; shift
  local out rc
  out=$("$@" 2>&1); rc=$?
  if (( rc != 0 )); then
    if grep -qiE "AccessDenied|not authorized|UnauthorizedOperation|Forbidden|\(403\)" <<<"$out"; then
      printf '  unable to verify   %s (access denied)\n' "$label"; ERR=$((ERR+1))
    elif grep -qiE "token|expired|Unable to locate credentials" <<<"$out"; then
      printf '  unable to verify   %s (not logged in or session expired)\n' "$label"; ERR=$((ERR+1))
    elif grep -qiE "NoSuchBucket|NoSuchHostedZone|ResourceNotFoundException|NoSuchEntity|RepositoryNotFoundException|\(404\)|Not Found" <<<"$out"; then
      printf '  not found          %s\n' "$label"
    else
      printf '  unable to verify   %s (command failed)\n' "$label"; ERR=$((ERR+1))
    fi
    return 0
  fi
  out=$(clean_list <<<"$out")
  if [[ -n "$out" ]] || [[ "${KEPT_EMPTY_OK:-0}" == 1 ]]; then
    printf '  present            %s\n' "$label"
  else
    printf '  not found          %s\n' "$label"
  fi
}

if [[ -z "$ONLY" ]]; then
  echo
  echo "== Kept on purpose (not a failure) =="
  KEPT_EMPTY_OK=1 kept "State bucket"                aws s3api head-bucket --bucket "$STATE_BUCKET"
  KEPT_EMPTY_OK=0 kept "Route 53 zone"               aws route53 get-hosted-zone --id "$ZONE_ID" --query 'HostedZone.Name' --output text
  KEPT_EMPTY_OK=0 kept "Ledger table"                aws dynamodb describe-table --region "$REGION" --table-name "$LEDGER_TABLE" --query 'Table.TableName' --output text
  KEPT_EMPTY_OK=0 kept "Deploy key parameter (name only)" \
                    aws ssm describe-parameters --region "$REGION" \
                      --parameter-filters "Key=Name,Option=Equals,Values=$DEPLOY_KEY_PARAM" --query 'Parameters[0].Name' --output text
  KEPT_EMPTY_OK=0 kept "GitHub plan role"            aws iam get-role --role-name team-charlie-terraform-plan --query 'Role.RoleName' --output text
  KEPT_EMPTY_OK=0 kept "GitHub apply role"           aws iam get-role --role-name team-charlie-terraform-apply --query 'Role.RoleName' --output text
  KEPT_EMPTY_OK=0 kept "ECR repositories"            aws ecr describe-repositories --region "$REGION" --query 'repositories[].repositoryName' --output text
fi

echo
if (( LEFT > 0 )); then
  echo "RESULT: NOT CLEAN. $LEFT check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md."
  exit 1
fi
if (( ERR > 0 )); then
  echo "RESULT: UNKNOWN. $ERR check(s) could not run, so this is not a pass. Fix the login or permission and run again."
  exit 2
fi
echo "RESULT: CLEAN. Nothing billable is left in $REGION. ($NOTES service resource list(s) shown above as notes.)"
exit 0