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

## Teardown order

Kubernetes provisions load balancers and persistent volumes outside Terraform
state. These resources must be removed while the cluster and its controllers
are still available.

1. Capture the current infrastructure state.
2. Generate and review the Terraform destruction plan.
3. Obtain independent approval.
4. Remove Kubernetes resources through private AWS CodeBuild.
5. Verify load balancer and storage cleanup.
6. Execute the approved Terraform destruction plan.
7. Verify infrastructure removal and record the results.

---

## Before you start

- [ ] You told the team channel.
- [ ] You have AWS access: `aws sso login --profile team-charlie`, then `export AWS_PROFILE=team-charlie`.
- [ ] No long-lived keys are set: `env | grep AWS_` shows no `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` or `AWS_SESSION_TOKEN`. If it does, `unset` them. (The script refuses to run with a long-lived key.)
- [ ] You can reach the cluster with `kubectl`. If it times out, your IP has probably changed (see [Cluster access](../terraform/platform/README.md)).
- [ ] A second person is ready to approve the destroy.
- [ ] You wrote down the time. It is the stop time for the cost report.

---

## Step 1: Save the "before" evidence

Run the check script while the cluster is still running. It should **fail** (exit code 1). That proves the script can catch a running cluster.

```bash
scripts/verify-clean.sh
```

Copy the output. You will paste it in the log (Step 5). More about the script: [`verify-clean.md`](verify-clean.md).

---

## Step 2: Understand automated Kubernetes cleanup

The Terraform Destroy workflow starts the `linkly-platform-teardown`
CodeBuild project after independent approval and saved-plan verification.

CodeBuild runs inside the platform VPC using private subnets and a
dedicated IAM role. Kubernetes RBAC restricts deletion to the authorised
Argo CD resources and monitoring volume claims.

The teardown project performs the following operations:

- Records monitoring EBS volume identifiers.
- Deletes the Argo CD root Application and remaining services ApplicationSet.
- Checks that managed Applications have been removed.
- Removes remaining Grafana and Prometheus persistent volume claims.
- Waits for Kubernetes load balancer services, PVs and PVCs to disappear.
- Checks that the platform VPC has no remaining AWS load balancers.
- Verifies deletion of the recorded monitoring EBS volumes.

The workflow stops if Kubernetes cleanup fails or times out.

If the EKS cluster has already been removed during an earlier destruction
attempt, the workflow skips CodeBuild and continues with the independent
unused EBS volume check.

The unused volume check covers the entire AWS account in `eu-west-2`.
Unrelated unused volumes must be investigated before continuing.

### Manual recovery

Inspect the CodeBuild execution in CloudWatch:

`/aws/codebuild/linkly-platform-teardown`

If manual intervention is required, connect using an authorised AWS SSO
session and confirm the Kubernetes context before making changes.

```bash
aws eks update-kubeconfig --region eu-west-2 --name linkly-platform

kubectl config current-context
kubectl get applications,applicationsets -n argocd
kubectl get svc -A
kubectl get pvc -A
kubectl get pv

bash scripts/verify-clean.sh --only lb,volumes,eni
```

Investigate remaining resources and their ownership before removal.
Record any manual intervention in the teardown log.

Resolve the underlying failure and generate a fresh destruction plan
through the workflow before retrying.

---

## Step 3: Destroy the platform

The destroy runs in the pipeline. Never run it from a laptop.

1. In GitHub, go to Actions, choose the destroy workflow, and select `main`, choose `platform` and enter `DESTROY` to confirm.
2. Read the plan it posts. It should only list resources from the `platform` state (VPC, cluster, nodes, roles). If it lists anything else, **stop** and ask the team.
3. A second person approves the run in the `destroy-platform` environment. The environment allows only `main`, and the person who started the run can't approve it.
4. Monitor Kubernetes cleanup and Terraform destruction. Copy the workflow link and CodeBuild execution ID into the teardown log.

If the run fails, read the error and see "If something goes wrong" below. If a partial destroy changes state, the saved plan becomes stale. Start a fresh workflow run and review and approve the new plan before execution. Don't destroy from a laptop.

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

Add a row to [`teardown-log.md`](teardown-log.md) and paste the before and after output under it. In "Manual steps", list every command you ran by hand during recovery, with the time. The log is the proof that we tore down between sessions, and that nothing was changed by hand without a record.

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

Confirm ownership and dependencies before removing anything. Allow Kubernetes controllers to finish cleanup where possible. Record any manual recovery in the teardown log before starting a fresh run.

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

Follow the standard Terraform promotion and apply process to recreate
the platform.

After successful provisioning, the `linkly-platform-bootstrap` CodeBuild
project installs Argo CD, configures GitOps access and provisions the
Kubernetes permissions required for automated teardown.

Verify that platform Applications are synchronised and healthy before
using the environment.

## Related

- Cluster and network: `../terraform/platform/README.md`
- State bucket and budget: `../terraform/bootstrap/README.md`
- The check script: [`verify-clean.md`](verify-clean.md) and `../scripts/verify-clean.sh`
- The log of every teardown: [`teardown-log.md`](teardown-log.md)
