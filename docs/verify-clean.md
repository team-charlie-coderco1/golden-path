# Verify the account is clean

`scripts/verify-clean.sh` proves that nothing is still billing after a teardown. Run it at the end of every teardown (see [`teardown.md`](teardown.md)), and any time you want to be sure a cluster isn't running.

**Who:** anyone on the team. It only reads, and changes nothing.
**Time:** about 1 minute.

---

## Run it

```bash
aws sso login --profile team-charlie
export AWS_PROFILE=team-charlie
scripts/verify-clean.sh
```

It refuses to run with a long-lived access key. Unset any stale keys first: `unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN`.

| Exit code | Meaning | What to do |
|---|---|---|
| 0 | Nothing billable is left | Save the output in the teardown log |
| 1 | Something is left. It is listed under `[LEFT]` | Go to "If something goes wrong" in [`teardown.md`](teardown.md) |
| 2 | A check could not run (not logged in, no permission). This includes the kept-on-purpose lines | This is **not a pass**. Fix the login or permission, run again |

Useful options:

- `--only lb,volumes` runs only some checks. Use it in the middle of a teardown.
- `--strict` also fails on leftover `linkly-svc-*` buckets and queues.

---

## What it checks (all in eu-west-2)

| Key | Check | Why it matters |
|---|---|---|
| `eks` | EKS clusters | The control plane charges every hour |
| `nat` | NAT gateways | Charge every hour and for data |
| `eip` | Elastic IP addresses | Every public IPv4 address is billed |
| `lb` | Load balancers (application, network, classic) | Charge every hour |
| `volumes` | Disks that nothing uses | Charge for storage |
| `instances` | EC2 instances that are not terminated | Charge while running |
| `eni` | Network interfaces that nothing uses | Block deleting the VPC |
| `logs` | EKS log groups | Outlive a deleted cluster and charge for stored data |
| `vpc` | The platform VPC | Free alone, but its presence means teardown is unfinished |
| `svc` | `linkly-svc-*` buckets and queues | Kept by service folders. Listed as notes. A failure only with `--strict` |

---

## What is kept on purpose (not a leak)

The script prints these at the end. They are never counted as leftovers, and each one gets one of three answers:

- **present**: the call worked and the resource exists.
- **not found**: the call worked, or AWS said clearly that the resource does not exist.
- **unable to verify**: the call failed for another reason (no permission, session expired). We do not know whether it exists, so this counts as a check that could not run (exit code 2), never as "not found".

Keep this table in step with the one in `teardown.md`.

| Kept | Where it comes from |
|---|---|
| State bucket and the budget | `terraform/bootstrap` |
| GitHub login roles (OIDC provider, plan and apply roles) | `terraform/oidc` |
| Domain and the Route 53 zone (made by hand) | domain ticket |
| Ledger table | `terraform/persistent` |
| Deploy key parameter (the script checks the name only, never the value) | made by hand |
| ECR repositories and their images | `terraform/services/<name>/` |
| `linkly-svc-*` buckets and queues | `terraform/services/<name>/` |

If a check lists something from this table, check that it really belongs there before you ignore it.

---

## Proving the script can fail

A check that has never failed is not proven. The script must fail on a running cluster and pass after teardown. Run it **before** the destroy (expect exit 1) and **after** (expect exit 0), and save both outputs in [`teardown-log.md`](teardown-log.md). To prove a single check, create a 1 GiB disk (`aws ec2 create-volume --region eu-west-2 --availability-zone eu-west-2a --size 1`), run `scripts/verify-clean.sh --only volumes`, see its ID listed, then delete it (`aws ec2 delete-volume --region eu-west-2 --volume-id <ID>`).

---

## Safe to share

The output has resource IDs and names only. It never prints the public access address, an account key, or the value of a parameter. Before pasting it anywhere, still search it for the first two numbers of the address.