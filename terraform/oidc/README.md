# terraform/oidc

Lets GitHub Actions log in to our AWS account without any stored keys. It creates the trust between GitHub and AWS, and the two roles the pipeline uses: one that can only **plan**, and one that can **apply**.

This is a **foundational** root. It is applied by a **person** using AWS SSO, never by the pipeline. The pipeline can't create its own login, and it must never be able to change what it is allowed to do.

**Status:** the trust policies in this code match the roles that are live in AWS today, and the pipeline login already works

---

## What this creates

| Resource | Purpose |
|---|---|
| GitHub OIDC provider | Tells AWS to trust tokens from `token.actions.githubusercontent.com` |
| `team-charlie-terraform-plan` | Read-only role for pull requests |
| `team-charlie-terraform-apply` | Role that applies changes after a merge to `main` |
| State policies on both roles | What each role may do in the state bucket |

## Who can assume which role

The trust policy checks the GitHub token's `sub` (subject) claim. For this repo, GitHub puts the **owner ID and repo ID** in it, so that is the format we use. The code builds it once from `local.github_subject`.

| Role | Only trusts | In plain words |
|---|---|---|
| Plan | `repo:yassinsuleiman@211730651/golden-path@1478510907:pull_request` | A workflow running on a pull request in this repo |
| Apply | `repo:yassinsuleiman@211730651/golden-path@1478510907:ref:refs/heads/main` | A workflow running on `main` in this repo |

**Do not switch to the plain format** (`repo:yassinsuleiman/golden-path:...`). It does not match what GitHub sends for this repo, and the pipeline would lose access to both roles. We checked this against the live roles, and the "Verify Terraform Plan Role" check passes against the ID format. The IDs are not secret.

A branch, a fork or another repo cannot assume the apply role. Once branch protection and the apply environment are set, a merge also needs a second person's approval.

**Which branch applies.** The plan role's `sub` is the same for a pull request into any branch. The apply role only trusts `main`, so nothing applies after a merge into `develop`. Infrastructure changes when the change reaches `main`.

## What each role can do

| | Plan role | Apply role |
|---|---|---|
| Read AWS | yes (`ReadOnlyAccess`) | yes |
| Read state | yes | yes |
| Write state (`platform/` and `services/`) | **no** | yes |
| Take and release state locks (`.tflock`) | yes | yes |
| Build the VPC and cluster | no | not yet.|

The plan role runs code from a PR that nobody has reviewed yet, so it can never change real state. It can only lock.

The state policies match on `*.tfstate` patterns, so a new service needs no policy change. Locks (`.tflock` files) don't match those patterns, which is why the plan role can still lock.

## State

- Bucket: `golden-path-state-673664038538` (created by `terraform/bootstrap`)
- Key: `oidc/terraform.tfstate`
- Locking: S3 lock file (`use_lockfile = true`)

## Files

| File | Purpose |
|---|---|
| `main.tf` | Versions, backend, provider and default tags, the OIDC provider, both roles and their policies, outputs |
| `.terraform.lock.hcl` | Locks the provider version. Commit it |

There is no `variables.tf`. The values are fixed in the code on purpose, so the pipeline can't be pointed at something else with a variable.

## Outputs

| Output | Used by |
|---|---|
| `plan_role_arn` | The plan workflow (CI-03) |
| `apply_role_arn` | The apply workflow (CI-04) |
| `oidc_provider_arn` | Roots that need to refer to the provider (none yet) |

## Running it

```bash
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
export AWS_PROFILE=team-charlie
aws sso login --profile team-charlie

cd terraform/oidc
terraform init -reconfigure     # use -reconfigure, NOT -migrate-state
terraform plan
```

Only apply if you have changed this folder and a second person has reviewed the plan. Look for `destroy` lines before you apply. A wrong trust policy can lock the pipeline out.

## Checking the trust

The `verify-oidc.yml` workflow logs in with a real GitHub token: it assumes the plan role on a pull request and the apply role on `main`, and checks that a pull request cannot assume the apply role. To see the live trust policies:

```bash
aws iam get-role --role-name team-charlie-terraform-plan --query Role.AssumeRolePolicyDocument
aws iam get-role --role-name team-charlie-terraform-apply --query Role.AssumeRolePolicyDocument
```

## Rules for this folder

1. A person applies this root, never the pipeline.
2. Two people review every change. A trust-policy mistake either blocks the pipeline or lets the wrong code in.
3. Never use `AdministratorAccess` or `*` on `*` for the apply role. SEC-05 lists the exact actions.
4. No access keys anywhere. If a step seems to need one, stop and ask.
5. Keep the `sub` values exact. Don't widen them to `repo:yassinsuleiman/*`.
6. Never apply a change to a trust policy until you have checked what GitHub sends. A wrong `sub` locks the pipeline out, and only a person with SSO can fix it.

## Known gaps

- **GitHub environments:** if a job uses a GitHub environment, its `sub` becomes `repo:yassinsuleiman@211730651/golden-path@1478510907:environment:<name>`, which neither role trusts. Decide how the apply job is approved before adding an environment.
- **`ReadOnlyAccess` is broad:** it also lets the plan role read the other files in the state bucket. Narrow it later.
- **`verify-oidc.yml` path filter:** it still watches `terraform/modules/oidc/**`, but the code now lives in `terraform/oidc/`. Update it so a change here triggers the check.