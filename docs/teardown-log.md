# Teardown log

One entry for every teardown. This is the proof that we tore the cluster down between sessions, in the right order, and that nothing was left billing.

How to tear down: see [`teardown.md`](teardown.md). About the check script: see [`verify-clean.md`](verify-clean.md).

**How to fill it in:**
- Add a new row at the **bottom** of the table. Don't edit old rows.
- *Started by* is who started the destroy. *Approved by* is the second person who approved it in `destroy-platform`.
- *Order followed* is `yes` only if you did the steps in the order in `teardown.md`: before-check, apps deleted, load balancers and disks checked, destroy, after-check.
- *Result* is `CLEAN (exit 0)`, or a short note on what was left and how you removed it.
- Under the table, add a section for that date with the **before** and **after** output of `scripts/verify-clean.sh`. Search both for the first two numbers of the public access address before you paste them.
- List every command you ran by hand (for example, `kubectl delete`) under the entry, with the time and why. Write `none` if there were none.
- Add the spend check line the next day.

| Date | Started by | Approved by | Order followed | Run link | Result |
|---|---|---|---|---|---|
|17/12/2026 |Mohamed |Aamir |Partly: no Argo apps existed (never installed), so the app-deletion step did not apply |https://github.com/team-charlie-coderco1/golden-path/actions/runs/50160768733|`CLEAN (exit 0)`after a second destroy run; the first left 3 Elastic IPs. |
18/12/2026  |Mohamed| Aamir |Partly: before-check at 21:03. Argo apps and the Traefik service were not deleted and waited on first, so the load balancer and its security group were left in the VPC and removed by hand. | https://github.com/team-charlie-coderco1/golden-path/actions/runs/50388261915 | CLEAN (exit 0) after two destroy runs and two manual deletions. Run 1 failed on ec2:DisassociateAddress (destroy role missing the permission; fix in PR #57 and #58. The classic load balancer and its k8s security group were deleted by hand. Run 2 succeeded.
19/12/2026 | Aamir | Mohamed | Yes | https://github.com/team-charlie-coderco1/golden-path/actions/runs/50552885951 | `CLEAN (exit 0)`after a second destroy run; the first left 3 Elastic IPs. | 
20/12/2026 | Aamir | Mohamed | Yes | https://github.com/team-charlie-coderco1/golden-path/actions/runs/50693054222 |  `CLEAN (exit 0)`after a second destroy run; the first left 3 Elastic IPs. |       
---

### 20-12-2026

Stop time: 23:25

Runs:

- 23:11 destroy ran, but left 3 Elastic IPs in state.
- 23:22 destroy re-run: green, state empty

Manual:
None

Before:
```
scripts/verify-clean.sh 
verify-clean  2026-12-20T23:08:45Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[LEFT ] EKS clusters
          linkly-platform
[LEFT ] NAT gateways
          nat-16c166b7c2b481566
[LEFT ] Elastic IP addresses
          eipalloc-084df7ed1099d5a3d
          eipalloc-0b0dae1f9fb5b5a0a
          eipalloc-011cb13833f0413c5
[ OK  ] Load balancers (v2)
[LEFT ] Load balancers (classic)
          a48e8aac5400f47d4aee928e0eb95868
[ OK  ] Unused disks
[LEFT ] EC2 instances
          i-0a5be053652310ee8
          i-045459e10d190763c
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[LEFT ] Platform VPC (unfinished teardown)
          vpc-0a8072c629efe3d8f

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 6 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
```

During the first destroy (23:11)
```
scripts/verify-clean.sh 
verify-clean  2026-12-20T23:21:21Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[LEFT ] Elastic IP addresses
          eipalloc-084df7ed1099d5a3d
          eipalloc-0b0dae1f9fb5b5a0a
          eipalloc-011cb13833f0413c5
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[ OK  ] Platform VPC (unfinished teardown)

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 1 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
```
After the final destroy (expect exit 0):
```
scripts/verify-clean.sh 
verify-clean  2026-12-20T23:29:20Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[ OK  ] Elastic IP addresses
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[ OK  ] Platform VPC (unfinished teardown)

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: CLEAN. Nothing billable is left in eu-west-2. (0 service resource list(s) shown above as notes.)
```
Spend check (next day):


### 19-12-2026

Stop time: 23:38

Runs:

- 23:18 destroy ran, but left 3 Elastic IPs in state.
- 23:35 destroy re-run: green, state empty

Manual:
None

Before:
```
scripts/verify-clean.sh 
verify-clean  2026-12-19T23:12:25Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[LEFT ] EKS clusters
          linkly-platform
[LEFT ] NAT gateways
          nat-17eec049b858b7f5c
[LEFT ] Elastic IP addresses
          eipalloc-0ad48bda1e38496e2
          eipalloc-05df135c8febde11d
          eipalloc-04d2b5810a3fe0c97
[ OK  ] Load balancers (v2)
[LEFT ] Load balancers (classic)
          a82b5c91d0d0645d396771a74b7689cf
[ OK  ] Unused disks
[LEFT ] EC2 instances
          i-0e31174183267e1d2
          i-02ab03c3f78944819
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[LEFT ] Platform VPC (unfinished teardown)
          vpc-02af53f6f3a69d6e8

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 6 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
```
During the first destroy (23:18)
```
scripts/verify-clean.sh 
verify-clean  2026-12-19T23:31:37Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[LEFT ] Elastic IP addresses
          eipalloc-0ad48bda1e38496e2
          eipalloc-05df135c8febde11d
          eipalloc-04d2b5810a3fe0c97
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[ OK  ] Platform VPC (unfinished teardown)

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 1 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
```
After the final destroy:
```
scripts/verify-clean.sh 
verify-clean  2026-12-19T23:38:14Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[ OK  ] Elastic IP addresses
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[ OK  ] Platform VPC (unfinished teardown)

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: CLEAN. Nothing billable is left in eu-west-2. (0 service resource list(s) shown above as notes.)
```
Spend check (next day): $5.73


### 18-12-2026

Stop time: 21:40

Runs:

- 21:05 destroy started. It ran until ~21:29, then failed: ec2:DisassociateAddress UnauthorizedOperation (destroy role missing the permission, fix in PR #57 and #58 ).
- 21:38 destroy re-run: green, state empty

Manual:

- ~21:22 aws elb delete-load-balancer (Traefik classic load balancer, tagged traefik/traefik and Team=platform; created by Kubernetes, so the destroy could not remove it)
- ~21:28 aws ec2 delete-security-group (the k8s-elb-... group made for that load balancer)
- 23:25 aws route53 change-resource-record-sets (DELETE): removed the wildcard A record (*.linkly-platform.click) that still pointed at the deleted load balancer. It was created by hand on 18-12-2026 at ~20:36 and was not removed before the destroy.

Before:
```
scripts/verify-clean.sh; echo "exit $?"      
verify-clean  2026-12-18T21:03:00Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[LEFT ] EKS clusters
          linkly-platform
[LEFT ] NAT gateways
          nat-1e6f8edfe16d70402
[LEFT ] Elastic IP addresses
          eipalloc-058f6f899d98ac5eb
          eipalloc-00d559e34be52f0a6
          eipalloc-02a748b97df97cabe
[ OK  ] Load balancers (v2)
[LEFT ] Load balancers (classic)
          af7d0055dab4d472db15e274976d7daf
[ OK  ] Unused disks
[LEFT ] EC2 instances
          i-09cabda8c35b19f5b
          i-0a70bc932577ebf45
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[LEFT ] Platform VPC (unfinished teardown)
          vpc-01f45bd653165acfe

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 6 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
exit 1

```

During the first destroy (21:21)
```
scripts/verify-clean.sh; echo "exit $?"      
verify-clean  2026-12-18T21:21:13Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[LEFT ] Elastic IP addresses
          eipalloc-058f6f899d98ac5eb
          eipalloc-00d559e34be52f0a6
          eipalloc-02a748b97df97cabe
[ OK  ] Load balancers (v2)
[LEFT ] Load balancers (classic)
          af7d0055dab4d472db15e274976d7daf
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[LEFT ] Platform VPC (unfinished teardown)
          vpc-01f45bd653165acfe

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 3 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
exit 1

```

After the final destroy (expect exit 0):

```
scripts/verify-clean.sh; echo "exit $?"     
verify-clean  2026-12-18T21:40:35Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[ OK  ] Elastic IP addresses
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[ OK  ] Platform VPC (unfinished teardown)

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: CLEAN. Nothing billable is left in eu-west-2. (0 service resource list(s) shown above as notes.)
exit 0

```
Spend check (next day): $2.73

### 17-12-2026

Stop time (for the cost report): 21:40

Runs:
- 21:05 destroy failed: the "Validate inputs" step ran before checkout (fixed in PR #49).
- 21:29 destroy ran, but left 3 Elastic IPs in state. Cause not yet known. Follow-up ticket: find why destroy left the EIPs in state.
- 21:40 destroy re-run: green, state empty

Manual commands:
- none

Before (expect exit 1):
```
 scripts/verify-clean.sh; echo "exit $?"
verify-clean  2026-12-17T20:43:10Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[LEFT ] EKS clusters
          linkly-platform
[LEFT ] NAT gateways
          nat-1689fde06157e339c
[LEFT ] Elastic IP addresses
          eipalloc-05cf9fd275d5242ba
          eipalloc-0a143190fcf4bac8b
          eipalloc-0a267997e2554264f
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[LEFT ] EC2 instances
          i-003d208d31c5bc33e
          i-01c5abefb8bc331ce
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[LEFT ] Platform VPC (unfinished teardown)
          vpc-0517ba05dc6e5d749

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 5 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
exit 1

```

After the first destroy (21:29): exit 1, 3 Elastic IPs left (linkly-nat-eip-1 to 3):
```
scripts/verify-clean.sh
verify-clean  2026-12-17T21:34:25Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[LEFT ] Elastic IP addresses
          eipalloc-05cf9fd275d5242ba
          eipalloc-0a143190fcf4bac8b
          eipalloc-0a267997e2554264f
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[ OK  ] Platform VPC (unfinished teardown)

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: NOT CLEAN. 1 check(s) found leftovers. See [LEFT] above, and 'If something goes wrong' in docs/teardown.md.
```

After the final destroy (expect exit 0):
```
scripts/verify-clean.sh
verify-clean  2026-12-17T21:42:27Z  region=eu-west-2  role=TeamCharlie-Engineer-Permission

== Billable checks ==
[ OK  ] EKS clusters
[ OK  ] NAT gateways
[ OK  ] Elastic IP addresses
[ OK  ] Load balancers (v2)
[ OK  ] Load balancers (classic)
[ OK  ] Unused disks
[ OK  ] EC2 instances
[ OK  ] Unused network interfaces
[ OK  ] EKS log groups
[ OK  ] Platform VPC (unfinished teardown)

== Service resources ==
[ OK  ] Buckets named linkly-svc-*
[ OK  ] Queues named linkly-svc-*

== Kept on purpose (not a failure) ==
  present            State bucket
  present            Route 53 zone
  not found          Ledger table
  present            Deploy key parameter (name only)
  present            GitHub plan role
  present            GitHub apply role
  not found          ECR repositories

RESULT: CLEAN. Nothing billable is left in eu-west-2. (0 service resource list(s) shown above as notes.)
```

Spend check (next day): $1.34 


## Entry template (copy under the table for each teardown)

### DD-MM-YYYY

Stop time (for the cost report): HH:MM

Manual commands:
- HH:MM `kubectl delete application root -n argocd`
- HH:MM `kubectl delete applicationset --all -n argocd`
- HH:MM `kubectl delete application --all -n argocd`

Before (expect exit 1):
```
<paste the output of scripts/verify-clean.sh>
```

After (expect exit 0):
```
<paste the output of scripts/verify-clean.sh>
```

Spend check (next day): <date, what Cost Explorer showed>
