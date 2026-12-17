# terraform/platform

The shared infrastructure that every Linkly service runs on: the network (VPC), the EKS cluster, the IAM roles, and the Pod Identity setup.

**Who applies it:** the pipeline, never a person. A person opens a PR, the pipeline posts the plan, a second person approves, and the pipeline applies on merge.

**Status:** plan works (38 resources to add). Not applied yet. The cluster is applied only through the pipeline, after the teardown script, the verify script, and the budget alert exist.

---

## What this creates

| Part | Module | What you get |
|---|---|---|
| Network | `../modules/vpc` | One VPC, 3 public and 3 private subnets across 3 AZs, an internet gateway, and a NAT gateway for outbound traffic |
| IAM | `../modules/iam` | Cluster role and node role (including the VPC CNI policy) |
| Cluster | `../modules/eks` | EKS cluster, managed node group, the Pod Identity agent add-on, and admin access entries |
| Pod Identity | `../modules/pod-identity` | A reusable role for a service account, inside a permissions boundary |

The modules have no state of their own. This folder is the only place their state lives.

## Files

| File | Purpose |
|---|---|
| `provider.tf` | Terraform and provider versions, the S3 backend, default tags, the allowed account |
| `main.tf` | Calls the four modules and connects them |
| `variables.tf` | Every input and what it means, including the mandatory tags |
| `terraform.tfvars` | The values for this deployment (committed, no secrets) |
| `local.auto.tfvars` | **Not committed** (ignored by `.gitignore`). Holds `public_access_cidrs`. Create it yourself, see "API access" below |
| `outputs.tf` | Values other things need (cluster name, endpoint, subnet and VPC IDs) |
| `.terraform.lock.hcl` | Locks the provider versions. Commit it |

## Versions

- Terraform `>= 1.15.0`
- AWS provider `~> 6.75.0`. The lock file pins the exact version, so everyone gets the same one.

These match `bootstrap` and `oidc`. Change all three together, never one.

## State

- Bucket: `golden-path-state-673664038538` (created by `terraform/bootstrap`)
- Key: `platform/terraform.tfstate`
- Locking: S3 lock file (`use_lockfile = true`). There is no DynamoDB table.
- Dev and prod share this one cluster, so there is one state key and no `dev/` or `prod/` folder here.

## Tags

Every resource gets four tags from the `default_tags` variable: `Team`, `Service`, `Environment` and `CostCentre`. The current values are `platform`, `platform`, `shared` and `engineering`.

**Where the values live.** Each root (`bootstrap`, `oidc`, `platform`) defines the tags once, in its own provider settings, with identical values. They can't share one definition, because each root is a separate Terraform project with its own state. The modules never hard-code a tag: they get them from the root's provider.

**Keeping them in step.**
- If you change a value, change it in all three roots in the same PR.
- A validation rule stops a plan if any of the four is empty.

See `docs/TAGGING.md` for what each tag means and who owns it.

## API access (who can reach the Kubernetes API)

The cluster's API endpoint is public, but only the addresses in `public_access_cidrs` can reach it. `0.0.0.0/0` is blocked by a validation rule, so a plan fails if anyone tries it.

**The list is not in Git.** It holds personal addresses, so it is supplied from outside the repo:

- **Locally:** from `terraform/platform/local.auto.tfvars`. Terraform loads it automatically, and `.gitignore` keeps it out of Git.
- **In the pipeline:** from the `PUBLIC_ACCESS_CIDRS` GitHub secret, passed as `TF_VAR_public_access_cidrs`.

Both must list the same addresses, or a local plan shows a change to the setting.

**Set it up (first time):**

```bash
curl -4 https://checkip.amazonaws.com      # your public IPv4 address

cat > terraform/platform/local.auto.tfvars <<'EOF'
public_access_cidrs = ["<your-ip>/32"]
EOF

git status --short     # local.auto.tfvars must NOT appear
```

**Add a teammate:**

1. They run `curl -4 https://checkip.amazonaws.com` and send you the result privately (not in a PR or channel).
2. Add `"<their-ip>/32"` to the shared list, update the `PUBLIC_ACCESS_CIDRS` secret, and re-run the apply.
3. Everyone updates their own `local.auto.tfvars`.

If `kubectl` suddenly times out, your home address has probably changed. Check it with the same `curl` command and update the list.

Only people who need `kubectl` should be on the list. Deploys go through Argo CD from Git, so most developers never need the API. How the pipeline itself reaches the API is still open (SEC-08).

## Running it

Everything below is for **plan only** on your laptop. Do not apply from here.

```bash
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
export AWS_PROFILE=team-charlie
aws sso login --profile team-charlie

cd terraform/platform
terraform init -reconfigure   # use -reconfigure, NOT -migrate-state
terraform validate
terraform plan
```

You need `local.auto.tfvars` first (see "API access"), or the plan stops and asks for `public_access_cidrs`.

Expected result today: `Plan: 38 to add, 0 to change, 0 to destroy.`

If the number is different, one of your `terraform.tfvars` values doesn't match what the team agreed. Check it before you go further.

## Main inputs

These are the variables you are most likely to edit. Defaults for everything else are in `variables.tf`.

| Variable | What it does |
|---|---|
| `cluster_name` | Must be `linkly-platform`. Do not change it (see the note below the table) |
| `admin_principal_arns` | Who gets cluster admin. Use the SSO role ARN **without** the `aws-reserved/sso.amazonaws.com/eu-west-2/` part |
| `public_access_cidrs` | Who can reach the Kubernetes API from the internet. Marked sensitive, kept out of Git, and `0.0.0.0/0` is blocked. See "API access" |
| `instance_types`, `capacity_type`, `desired_size`, `min_size`, `max_size` | Node size, on-demand or spot, and how many. These drive most of the bill |
| `cluster_version` | Kubernetes version. Check that it is still in standard support before you change it |
| `default_tags` | The four mandatory tags. All four must be non-empty |

> **Do not change `cluster_name`.** It must be `linkly-platform`. It names the cluster, the node group and the IAM roles.
> The Pod Identity trust policy only lets roles be assumed from this cluster name.
> Changing it makes Terraform destroy and recreate the cluster and its roles.

## Rules for this folder

1. Never `terraform apply` from a laptop. Open a PR.
2. Keep PRs small. Don't mix a `terraform.tfvars` change with unrelated work.
3. No secrets in any file here. The pipeline logs in with OIDC, so there are no keys to store.
4. Tag values live in `default_tags` only. Don't hard-code a tag in a module.
5. Never commit `local.auto.tfvars` or put anyone's IP address in a committed file.

## Teardown

The teardown script and verify script are not built yet. Until both exist, nothing here should be applied.