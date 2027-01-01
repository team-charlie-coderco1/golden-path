# The front door

A developer asks for a service. The front door turns that request into the files and pull requests that make it live on HTTPS. A person reviews every pull request. Nothing reaches the cluster or AWS without one.

## How to ask for a service

1. In this repo, go to **Issues**, **New issue**, and pick **New service** (the form).
2. Fill in the form:
   - **Service name**
   - **Squad**
   - **Language:** Go or Python
   - **Workload:** Web service or Worker
   - **AWS needs:** None, S3 bucket or SQS queue
3. Submit. The label `new-service` is added by the form. Do not add it by hand: a blank issue with a hand-added label is refused, because the front door reads the form's fields.
4. The front door comments on the issue as it goes. When it is done, the last comment has the links.

Service names: 3 to 30 characters, lowercase letters, numbers and hyphens, starting with a letter, no double hyphens. Names that are already in use are refused (`root`, `cert-manager`, `traefik`, `monitoring`, `external-dns`, `argocd`, `default`, `kube-system`, `golden-path`, `golden-path-gitops`, and the template repositories).

![Service created via front door](evidence/fulldemo/fulldemo-01.png)
![Service created via front door](evidence/fulldemo/fulldemo-02.png)

## What it creates

| Step | What happens | When it runs |
|---|---|---|
| `repo` | Creates `<org>/<service>` from the template for the chosen language (`golden-path-go-template` or `golden-path-python-template`). Private. | Only when the repository variable `CREATE_REPO` is `true` |
| `repo-name` | Puts the service name in place of the template's own name in the new repository's files (module name, ignore files, `README.md` title). A file that no longer has the template's name is left alone | Same switch as `repo` |
| `branch` | Creates the branch `front-door/<service>` on the gitops repo | Always |
| `folder` | Adds `services/<service>/dev/values.yaml` and `services/<service>/prod/values.yaml` | Always |
| `pull-request` | Opens one PR on the gitops repo | Always |
| `terraform-shared` | Opens a Terraform PR for the service's shared stack: its image repository (ECR) and the role its build uses to push | Only when `TERRAFORM_PRS` is `true` |
| `terraform-dev`, `terraform-prod` | Opens one Terraform PR per environment for the service's own AWS resource: an S3 bucket or an SQS queue | Only when `TERRAFORM_PRS` is `true` and the form asks for a bucket or a queue |

All Terraform PRs target `develop`. Every new stack gets the state backend and its own state key (`services/<service>/<env>/terraform.tfstate`). If the example has no backend block with the placeholder key, the front door stops and creates nothing for that stack.

A **Worker** gets the same files, but the shared chart deploys only a Deployment and a ServiceAccount. It has no Service, no Ingress, no address and no dashboard.

## From request to a running service

1. **Merge the gitops PR.** Argo CD deploys `<service>-dev` and `<service>-prod`. The first image is a placeholder (`traefik/whoami`), so a web service answers over HTTPS straight away. It answers 200 on `/healthz` and `/readyz`, so the probes pass.
2. **Merge the Terraform PRs to `develop`, then promote.** Nothing is created in AWS until a change reaches `main`, because the apply runs on a push to `main` only. A promotion PR from `develop` to `main` needs a second reader. The pipeline then creates the ECR repository, the publish role and any bucket or queue.



3. **Push to `main` in the service repo.** The build tests, scans, builds and signs the image (Cosign, keyless) and pushes it to ECR. A job then opens a PR on the gitops repo that changes the **dev** digest. A person reviews and merges it.



![Service created via front door](evidence/fulldemo/fulldemo-11.png)
![Service created via front door](evidence/fulldemo/fulldemo-16.png)
![Service created via front door](evidence/fulldemo/fulldemo-18.png)



4. **Promote to prod with a reviewed PR** on the gitops repo that sets the same tag and digest in `services/<service>/prod/values.yaml`. Prod never changes by itself.

![Service created via front door](evidence/fulldemo/fulldemo-21.png)
![Service created via front door](evidence/fulldemo/fulldemo-04.png)
![Service created via front door](evidence/fulldemo/fulldemo-05.png)

The image is deployed by digest. The tag is only there so a person can trace it back to a commit.

## Why a second submit is safe

- **A lease.** Each service has a row in the ledger table (`linkly-front-door-ledger`). A run takes a lease first. If another run holds it, the new run steps aside with "Another run holds the lease for this service".
- **Look first.** Every step checks whether its result already exists (the repo, the branch, each file, each PR) and only creates what is missing. The ledger records that a step is done, but it cannot make a step happen once, so the looking is what prevents duplicates.
- **A stopped run resumes.** If a run is cancelled or fails, run it again (Actions, **Front door (issue)**, **Run workflow**, with the issue number). Steps that are done are skipped.
- **A repository that is not ours is never touched.** If a repository with the service's name exists and was not made from the template, the run stops.
- **A service already on `main`** is left alone.

## Safety

- **Strangers are ignored.** Only issues from members, owners and collaborators are read. The issue text is untrusted: it is only read as data, and every value is checked again before use.
- **No stored AWS keys.** The workflows sign in with OIDC and assume the role `team-charlie-front-door`, which can only update the ledger table. The `AWS_*` values in the logs are short-lived credentials from that sign-in, masked.
- **Short-lived GitHub tokens.** The GitHub App `team-charlie-front-door` makes a token for each run. The everyday token has only Contents write and Pull requests write. The repository-creating token is only made when `CREATE_REPO` is on, and has only Administration write and Contents write. The App has no permission for secrets or variables.
- **Each service can only push to its own image repository.** Its publish role trusts only the service's own repository, on `main`, and is limited by a permissions boundary.
- **Everything is reviewed.** The front door opens pull requests. It never merges.

## Secrets (names only, never values)

| Secret | What it is |
|---|---|
| `FRONT_DOOR_APP_ID` | The ID of the GitHub App `team-charlie-front-door` |
| `FRONT_DOOR_APP_PRIVATE_KEY` | The App's private key. It lives only here, and is never printed |

There are no AWS keys: the workflows sign in with OIDC. The App is installed on this account's repositories only, and every token is made fresh for one run. To check that no token is stored in the repo: `grep -rniE 'BEGIN .*PRIVATE KEY|ghp_|ghs_|github_pat_' .` should print nothing.

The dev image update uses a separate GitHub App (the GitOps Writer). Its ID and key are organisation secrets that the service repository reads through `secrets: inherit`. They are never copied between repositories.

## What each step reports on the issue

Each step comments its result, how long it took, and its start and finish time (UTC). The last comment gives the pull request links, the two addresses a web service will answer at once the gitops PR is merged and Argo has synced (`https://<service>-dev.linkly-platform.click` and `https://<service>-prod.linkly-platform.click`), and the total run time. There is no dashboard link: Grafana is reached with `kubectl port-forward`, not from the internet. When the Terraform step has nothing to do, it says "skipped, no AWS needs".

## The switches

Set under **Settings, Secrets and variables, Actions, Variables**. Both are off until set to `true`.

| Variable | Effect |
|---|---|
| `CREATE_REPO` | Turns on the `repo` step |
| `TERRAFORM_PRS` | Turns on the Terraform PRs. Also adds this repo to the App token |
| `TEMPLATE_REPO` | Name of the template repository. CHECK: confirm the variable names for the Go and Python templates against `front-door.yml` before merging |

## Running the tests

```bash
bash scripts/test-front-door.sh
```

It runs the front door against a fake GitHub and a fake DynamoDB, so it needs no AWS or GitHub access. It proves the logic: names, repeats, resuming, simultaneous runs, the repo and Terraform steps, the state key for each stack and the placeholder probes. It does not prove the real App, the real ledger or the real cluster. The last line should be "All front door checks passed".

To prove a resume on the real thing, run the workflow by hand with `fail_after` set to a step name. It stops with an error after that step. Run it again with `fail_after` set to `none` and it carries on.

## Removing a service

1. Remove `services/<service>` from the gitops repo with a PR. Argo removes the pods and ingresses.
2. A person empties the service's image repository (images and signatures). The pipeline cannot delete images on purpose, and the repository has `force_delete` off.
3. Remove the module from the service's Terraform stack with a PR, and **keep the backend block**. Merge to `develop`, then promote to `main`. The pipeline destroys the resources.
4. Do not delete the stack folder. That leaves the resources in AWS with no code to remove them.
5. Check with `scripts/verify-clean.sh --strict`.
