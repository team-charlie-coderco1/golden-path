# The front door

A developer asks for a service. The front door turns that request into the files and pull requests that make it live on HTTPS. A person reviews every pull request. Nothing reaches the cluster or AWS without one.

## How to ask for a service

1. In this repo, go to **Issues**, **New issue**, and pick **New service** (the form).
2. Fill in the service name, squad, language (Go), workload (Web service) and AWS needs.
3. Submit. The label `new-service` is added by the form. Do not add it by hand: a blank issue with a hand-added label is refused, because the front door reads the form's fields.
4. The front door comments on the issue as it goes. When it is done, the last comment has the links.

Service names: 3 to 30 characters, lowercase letters, numbers and hyphens, starting with a letter, no double hyphens. Names that are already in use are refused (`root`, `cert-manager`, `traefik`, `monitoring`, `external-dns`, `argocd`, `default`, `kube-system`, `golden-path`, `golden-path-gitops`, and the template repository).

## What it creates

| Step | What happens | When it runs |
|---|---|---|
| `repo` (FD-03) | Creates `<org>/<service>` from the template repository `golden-path-go-template`. Private. | Only when the repository variable `CREATE_REPO` is `true` |
| `branch` | Creates the branch `front-door/<service>` on the gitops repo | Always |
| `folder` | Adds `services/<service>/dev/values.yaml` and `services/<service>/prod/values.yaml` | Always |
| `pull-request` | Opens one PR on the gitops repo | Always |
| `terraform-dev`, `terraform-prod` (FD-05) | Opens one Terraform PR per environment on this repo, targeting `develop`, with a bucket and a role for the service | Only when `TERRAFORM_PRS` is `true` and the form says `S3 bucket` |

When the gitops PR is merged, Argo CD deploys `<service>-dev` and `<service>-prod`. The first image is a placeholder (`traefik/whoami`), so the service answers over HTTPS straight away. Replacing it with the service's own image is a separate step that is not built yet.

The Terraform PRs are opened for review. The pipeline posts the plan on each one. Nothing is created in AWS until a PR reaches `main`, because the apply runs on a push to `main`.

## Why a second submit is safe

- **A lease.** Each service has a row in the ledger table (`linkly-front-door-ledger`). A run takes a lease first. If another run holds it, the new run steps aside with "Another run holds the lease for this service".
- **Look first.** Every step checks whether its result already exists (the repo, the branch, each file, the PR) and only creates what is missing. The ledger records that a step is done, but it cannot make a step happen once, so the looking is what prevents duplicates.
- **A stopped run resumes.** If a run is cancelled or fails, run it again (Actions, **Front door (issue)**, **Run workflow**, with the issue number). Steps that are done are skipped.
- **A repository that is not ours is never touched.** If a repository with the service's name exists and was not made from the template, the run stops.
- **A service already on `main`** is left alone.

## Safety

- **Strangers are ignored.** Only issues from members, owners and collaborators are read. The issue text is untrusted: it is only read as data, and every value is checked again before use.
- **No stored AWS keys.** The workflows sign in with OIDC and assume the role `team-charlie-front-door`, which can only update the ledger table. The `AWS_*` values in the logs are short-lived credentials from that sign-in, masked.
- **Short-lived GitHub tokens.** The GitHub App `team-charlie-front-door` makes a token for each run. The everyday token has only Contents write and Pull requests write. The repository-creating token is only made when `CREATE_REPO` is on, and has only Administration write and Contents read.
- **Everything is reviewed.** The front door opens pull requests. It never merges.

## The two switches

Set under **Settings, Secrets and variables, Actions, Variables**. Both are off until set to `true`.

| Variable | Effect |
|---|---|
| `CREATE_REPO` | Turns on the `repo` step |
| `TERRAFORM_PRS` | Turns on the Terraform PRs for S3 requests. Also adds this repo to the App token |
| `TEMPLATE_REPO` | Name of the template repository (default `service-template-go`; set it to `golden-path-go-template`) |

## Running the tests

```bash
bash scripts/test-front-door.sh
```

It runs the front door against a fake GitHub and a fake DynamoDB, so it needs no AWS or GitHub access. It proves the logic: names, repeats, resuming, simultaneous runs, the repo and Terraform steps. It does not prove the real App, the real ledger or the real cluster. The last line should be "All front door checks passed".

To prove a resume on the real thing, run the workflow by hand with `fail_after` set to a step name. It stops with an error after that step. Run it again with `fail_after` set to `none` and it carries on.

## Known limits

- Only Go web services are supported.
- The first image is a placeholder. The service's own build replaces it later, by a PR that changes `image.repository`, `image.tag` and `image.digest`.
- A Terraform PR that reaches `main` creates a real bucket and role. The destroy workflow does not remove service stacks yet, so destroy them through the pipeline before a teardown, and check with `scripts/verify-clean.sh --strict`.
- The Terraform folder is built from `terraform/services/_example`. If that example changes shape, the front door stops instead of writing something wrong.

## Status

| Part | Status |
|---|---|
| Form, gitops PR, re-run, resume after a cancelled run, double submit | Built and proven on the live cluster |
| `repo` step (FD-03) | Built and tested against fakes. Live proof pending |
| Terraform PRs (FD-05) | Built and tested against fakes. Live proof pending |
| Timed run: form to both URLs answering (FD-07) | Pending |
