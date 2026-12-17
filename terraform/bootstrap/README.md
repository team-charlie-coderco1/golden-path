# terraform/bootstrap
 
Creates the things that must exist before anything else can run, and must survive every teardown: the S3 bucket that stores Terraform state, and the $200 budget alert.
 
This is a **foundational** root. It is applied by a **person** using AWS SSO, never by the pipeline. The pipeline needs this bucket before it can run, so it cannot create it. It also must not be able to change its own spending alert.
 
**Status:** the state bucket is applied, and state is stored in it (`bootstrap/terraform.tfstate`). The budget (with its forecast alert) is written and is applied after review (see "Budget" below).
 
---
 
## What this creates
 
- One S3 bucket: `golden-path-state-673664038538`
  - Versioning on, so every old state file can be recovered
  - Encryption on (AES256)
  - All public access blocked
  - ACLs turned off (`BucketOwnerEnforced`)
  - `prevent_destroy`, so `terraform destroy` cannot delete it
- A bucket policy that decides who can read, write and delete state (below)
- One AWS budget, `golden-path-project-budget` (below)
 
It does not create the pipeline login roles. Those live in `terraform/oidc`. It does not create image repositories either. Each service creates its own from `terraform/services/<name>`.
 
## Files
 
| File | Purpose |
|---|---|
| `main.tf` | Versions, backend, provider and default tags, the state bucket and its policy |
| `budget.tf` | The $200 budget, its email alerts, and the `budget_alert_emails` input |
| `terraform.tfvars` | Your real values. **Not committed** (ignored by `.gitignore`) |
| `terraform.tfvars.example` | A template for `terraform.tfvars`. Copy it and fill in real emails |
| `.terraform.lock.hcl` | Locks the provider version. Commit it |
 
## Budget
 
The project has $200 of AWS to spend, so the budget is the first alert that must exist, before any cluster does.
 
| Setting | Value |
|---|---|
| Name | `golden-path-project-budget` |
| Amount | $200 USD, per month |
| Alerts | Email when **actual** spend passes 20%, 40%, 60%, 80% and 100% |
| Forecast alert | Email when AWS **predicts** spend will pass 100% |
| Who is emailed | The addresses in `budget_alert_emails` |
 
Things to know:
 
- **Set your emails first.** Create `terraform.tfvars` in this folder:
```hcl
budget_alert_emails = ["you@example.com", "teammate@example.com"]
```
  It has no default on purpose, so a plan can't run with nobody to warn.
- **The limit is monthly.** If the project crosses two calendar months, each month gets its own $200. Watch the total yourself.
- **Alerts arrive after the spend.** AWS billing data lags by hours, so don't treat the 100% alert as a safety net. Use the teardown and verify scripts to stop spend.
- **The forecast alert may stay quiet at first.** AWS predicts from past usage, and a new account may not have enough history yet. The actual-spend alerts work either way.
- **Permissions.** The SSO role needs `budgets:*` to apply this.
- **It survives teardown.** The teardown script only touches `platform`, so the budget stays.
 
## State layout
 
One bucket. One key per root.
 
| Key | Owner | Applied by |
|---|---|---|
| `bootstrap/terraform.tfstate` | this folder | a person (SSO) |
| `oidc/terraform.tfstate` | `terraform/oidc` | a person (SSO) |
| `platform/terraform.tfstate` | `terraform/platform` | the pipeline |
| `services/<name>/<env>/terraform.tfstate` | one service | the pipeline, via PR |
 
Locking uses an S3 lock file next to each state file (`use_lockfile = true`, Terraform 1.10 or newer). There is no DynamoDB table.
 
## Who can do what
 
| Who | Read state | Write state | Lock files |
|---|---|---|---|
| Your SSO engineer role | yes | yes | yes |
| `team-charlie-terraform-apply` | yes | yes (`platform/` and `services/` only) | yes |
| `team-charlie-terraform-plan` | yes | **no** | yes |
| Everyone else | no | no | no |
 
The plan role can take a lock but can never change real state. This matters because the plan role runs code from a PR that has not been reviewed yet.
 
The rules match on `*.tfstate` patterns. That is on purpose: the `.tflock` files do not match, so the plan role can still lock and unlock. If you change the patterns, check that the plan role can still write `.tflock` files.
 
The SSO role name ends in a random hash. The policy uses a `*` for that part, so rebuilding the permission set does not lock us out.
 
## Running it
 
```bash
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
export AWS_PROFILE=team-charlie
aws sso login --profile team-charlie
 
cd terraform/bootstrap
cp terraform.tfvars.example terraform.tfvars   # first time only, then edit the emails
terraform init -reconfigure
terraform plan
```
 
Expected plan after the move into this folder: **1 to add** (the budget, with its forecast alert), some in-place **tag changes** (the tag values changed to `platform`), and **0 to destroy**. If a plan ever shows a `destroy`, stop and ask.
 
A person applies this one, after a second person has looked at the plan. Apply a saved plan so you apply exactly what was reviewed:
 
```bash
terraform plan -out=bootstrap.tfplan
terraform apply bootstrap.tfplan
rm bootstrap.tfplan
terraform plan     # should say: No changes
```
 
After the apply, AWS emails each address in `budget_alert_emails`. Check the inbox and spam folder.
 
## Rules for this folder
 
1. A mistake here can lock the whole team out of state. Have a second person look at the plan before you apply.
2. Never delete the state bucket or its old versions to "clean up".
3. If `init` says "Backend configuration changed", run `terraform init -reconfigure`. Do **not** use `-migrate-state`: it can copy one root's state into another root's key.
4. If you ever see `409 BucketAlreadyOwnedByYou`, the backend block is missing or commented out and Terraform thinks the state is empty. Fix the backend block. Do not delete state.
5. Do not add service-specific rules here. A new service only needs a new state key, and the patterns already cover it.
6. Never commit `terraform.tfvars`. It holds real email addresses.
7. Only things that must outlive every teardown belong here. If it can be rebuilt by the pipeline, it goes somewhere else.
 
## Starting from nothing (new account only)
 
1. Comment out the `backend "s3"` block.
2. `terraform init` then `terraform apply`. State is saved locally.
3. Uncomment the `backend "s3"` block.
4. `terraform init -migrate-state` and answer `yes`. State is copied into the bucket.
5. Confirm `bootstrap/terraform.tfstate` exists in the bucket, then delete the local `terraform.tfstate` files.
 
This is already done for our account. Do not repeat it.