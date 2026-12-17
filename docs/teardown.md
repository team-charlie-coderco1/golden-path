# Teardown runbook

How to remove the cluster at the end of a working session, and how to prove that nothing is still costing money.

**Why:** the cluster is billed by the hour, even when nobody is using it. The control plane alone is about $0.10 an hour, and the NAT gateway and nodes add to that. We have $200 for the whole project, so the cluster comes down at the end of every session.

**Who:** anyone on the team can start it. A second person must approve the destroy, and nobody can approve their own. Tell the team channel before you start, so nobody is mid-demo.

**Time:** about 20 to 30 minutes, most of it waiting for AWS.

**The rule:** Terraform runs only in the pipeline. The destroy is a pipeline run, approved by a second person, and nothing in this runbook runs `terraform apply` or `terraform destroy` from a laptop. The few manual steps below are for things Terraform doesn't manage, they use SSO only, and each one is written in the log.

---

## What this removes, and what it keeps

| Removed (the `platform` state) | Kept on purpose |
|---|---|
| VPC, subnets, NAT gateway, Elastic IPs | State bucket and the budget (`bootstrap`) |
| EKS cluster and nodes | GitHub login roles (`oidc`) |
| Cluster and node IAM roles, Pod Identity role | The front door ledger table (`persistent`, once created) |
| | Domain at Namecheap and the Route 53 hosted zone |
| | The Argo CD deploy key in SSM (`/golden-path/argocd/gitops-deploy-key`) |
| | ECR repositories and their images |
| | Anything created by a service folder (queues, buckets named `linkly-svc-*`) |

Only the `platform` state is destroyed. Never run a destroy in `bootstrap`, `oidc`, `persistent` or a `services/` folder as part of teardown.

---

## The order, and why

Kubernetes creates load balancers and disks that Terraform doesn't know about. If the cluster is destroyed first, they are left behind, keep billing, and stop the VPC from being deleted. So the order is always:

1. Check the state of the account (before evidence).
2. Delete the apps, so Kubernetes removes what it created.
3. Check that those are gone.
4. Destroy the platform through the pipeline.
5. Check that nothing is left (after evidence).
6. Write it down.

---

## Before you start

- [ ] You told the team channel.
- [ ] You have AWS access: `aws sso login --profile team-charlie`, then `export AWS_PROFILE=team-charlie`.
- [ ] No long-lived keys are set: `env | grep AWS_` shows no `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` or `AWS_SESSION_TOKEN`. If it does, `unset` them. (The script refuses to run with a long-lived key.)
- [ ] You can reach the cluster with `kubectl`. If it times out, your IP has probably changed (see `terraform/platform/README.md`, "API access").
- [ ] A second person is ready to approve the destroy.
- [ ] You wrote down the time. It is the stop time for the cost report.

---

## Step 1: Save the "before" evidence

Run the check script while the cluster is still running. It should **fail** (exit code 1). That proves the script can catch a running cluster.

```bash
scripts/verify-clean.sh
```

Copy the output. You will paste it in the log (Step 6). More about the script: [`verify-clean.md`](verify-clean.md).

---

## Step 2: Remove what Kubernetes created

This is a manual step because the pipeline can't reach the cluster API. It is listed in `docs/manual-steps.md`, and every command goes in the log.

1. See what exists:

   ```bash
   kubectl get svc -A | grep LoadBalancer
   kubectl get pvc -A
   ```

2. Delete the root Argo CD app first. Auto-sync would recreate anything you delete by hand. Then delete the ApplicationSets and any apps that are left, so everything Argo installed is removed:

   ```bash
   kubectl get applications,applicationsets -n argocd
   kubectl delete application root -n argocd
   kubectl delete applicationset --all -n argocd
   kubectl delete application --all -n argocd --wait=true --timeout=10m
   ```

3. Delete any volume claims that are left:

   ```bash
   kubectl delete pvc --all -A
   ```

4. Check that nothing that bills is left. **Do not go on to Step 3 until this passes:**

   ```bash
   kubectl get svc -A | grep LoadBalancer        # expect nothing
   kubectl get pvc -A                            # expect "No resources found"
   scripts/verify-clean.sh --only lb,volumes,eni # expect no [LEFT] lines
   ```

   If a load balancer or disk is still listed, wait a few minutes and check again. If it stays, delete the Kubernetes object that owns it (`kubectl delete svc <name> -n <namespace>`), log the command, and check again.

If `kubectl` doesn't work because the cluster is already gone, skip to Step 4 and check for leftovers there.

---

## Step 3: Destroy the platform

The destroy runs in the pipeline. Never run it from a laptop.

1. In GitHub, go to Actions, choose the destroy workflow, and press **Run workflow** on `main`.
2. Read the plan it posts. It should only list resources from the `platform` state (VPC, cluster, nodes, roles). If it lists anything else, **stop** and ask the team.
3. A second person approves the run in the `destroy-platform` environment. The environment allows only `main`, and the person who started the run can't approve it.
4. Wait for it to finish (10 to 20 minutes). Copy the link to the run for the log.

If the run fails, read the error and see "If something goes wrong" below. To try again, start a new run. Don't destroy from a laptop.

---

## Step 4: Prove nothing is left

Run the script again. It should **pass** (exit code 0):

```bash
scripts/verify-clean.sh
```

Copy the output as the "after" evidence.

| Exit code | Meaning |
|---|---|
| 0 | Nothing billable is left. Teardown is done |
| 1 | Something is listed under `[LEFT]`. Go to "If something goes wrong" |
| 2 | A check couldn't run. This is **not a pass**. Fix the login or permission, run again |

Resources that we keep on purpose are shown at the end as "present" or "not found". They are not failures. A `linkly-svc-*` bucket or queue shows as a note.

---

## Step 5: Write it down

Add a row to [`teardown-log.md`](teardown-log.md) and paste the before and after output under it. In "Manual steps", list every command you ran by hand (for example, the `kubectl delete` commands in Step 2), with the time. The log is the proof that we tore down between sessions, and that nothing was changed by hand without a record.

Search both outputs for the first two numbers of the public access address before you paste them. The script doesn't print it, but check anyway.

---

## Step 6: Check the spend the next day

In Cost Explorer, daily spend should fall to the kept resources only (the DNS zone, the state bucket and a few cents of storage). Add a line to the log row with the date you checked. If spend didn't fall, something is still running. Run the script again.

---

## If something goes wrong

Fix Terraform-managed things in code and run the pipeline again. Only things Kubernetes created, which Terraform doesn't know about, are removed by hand. Use your SSO profile, copy each command into the log, and never use long-lived keys.

**The destroy stops on the VPC or a subnet** ("has dependencies").
A load balancer, network interface or security group made by Kubernetes is still there. Terraform doesn't manage these, so remove them by hand.

```bash
aws elbv2 describe-load-balancers --region eu-west-2
aws ec2 describe-network-interfaces --region eu-west-2 \
  --filters Name=description,Values="*ELB*" --query "NetworkInterfaces[].NetworkInterfaceId"
aws ec2 describe-security-groups --region eu-west-2 \
  --query "SecurityGroups[?starts_with(GroupName, 'k8s-')].GroupId"
```

Delete what you find (load balancer first, then the security group), write the commands in the log, then start the destroy workflow again.

**"Error acquiring the state lock".**
A pipeline run may still be going.
1. In GitHub Actions, check for a running or waiting run. Cancel a stuck one and wait a minute. This is usually enough.
2. If the lock is still there and no run is active, ask the team. Only with a second person watching, delete the lock file only, never the state file:

   ```bash
   aws s3 ls s3://golden-path-state-673664038538/platform/
   aws s3 rm s3://golden-path-state-673664038538/platform/terraform.tfstate.tflock
   ```

   Write it in the log, and run the destroy through the pipeline again.

**The script lists something after a successful destroy.**
- If Terraform created it, the destroy didn't remove it, which is a bug in the code. Fix the code in a PR, run the pipeline again, and don't delete it by hand.
- If Kubernetes created it (a load balancer, disk or security group named `k8s-...`), delete it with the CLI, write the command in the log, and add a line on why Argo CD didn't remove it, so we can fix the cause.

**A disk (volume) is still listed.**
The script lists volumes with `status=available`, which no node is using. Check that it belongs to us (it has a `kubernetes.io/cluster` tag) before you delete it with the CLI, and log it.

**Never:**
- run `terraform apply` or `terraform destroy` from a laptop
- delete or edit the state file
- use long-lived AWS keys
- destroy `bootstrap`, `oidc`, `persistent`, a `services/` folder, the hosted zone or the SSM parameter

---

## Rebuilding

To bring the platform back, open a promotion PR from `develop` into `main` that changes something under `terraform/platform`. The apply runs from `main` after the merge. Everything in the "Kept" column is already there, so a rebuild only recreates the VPC, cluster and nodes.

Argo CD is not reinstalled by the pipeline. After the cluster is up:

1. Connect: `aws eks update-kubeconfig --name linkly-platform --region eu-west-2 --profile team-charlie`.
2. Install Argo CD from the pinned chart. The values file and the steps are added to the gitops repo by the Argo CD install ticket (`bootstrap/argocd-values.yaml` and `bootstrap/install.md`). Until that ticket is done, this step is not written down yet, so don't rely on this runbook for a rebuild.
3. Recreate the `gitops-repo` Secret from the SSM parameter. The commands are in the gitops README, under "How Argo CD reads this repo".
4. Apply `bootstrap/root-app.yaml`. Argo CD then installs Traefik, cert-manager and monitoring from Git.

## Related

- Cluster and network: `../terraform/platform/README.md`
- State bucket and budget: `../terraform/bootstrap/README.md`
- The check script: [`verify-clean.md`](verify-clean.md) and `../scripts/verify-clean.sh`
- The log of every teardown: [`teardown-log.md`](teardown-log.md)
- Things done by hand: `manual-steps.md`