# Manual steps

Things a person does by hand, and why. Nothing secret goes in this file.
The repo is public, so no personal email addresses and no logins either.

## Domain registrar
- Domain: linkly-platform.click
- Registrar: Namecheap (outside AWS)
- Why not Route 53: registering the domain in Route 53 failed twice.
- Bought by Aamir on 14/12/2026.
- Price: $2.40 per year. It is counted in the $200 budget.
- Why this step is manual: Namecheap has no way to be driven from our pipeline,
  and the purchase needs a card.
- Account owner: Aamir. Two-factor and auto-renew are on.
- Only the name servers are set at Namecheap (the four Route 53 servers).
  All DNS records are in Route 53.
- Check the name servers match the zone:
  `aws route53 get-hosted-zone --id Z06302521ATROHEMMNL9J --query 'DelegationSet.NameServers'`
- The domain is never part of teardown. `terraform destroy` on `platform` cannot remove it,
  because it is not in Terraform. See "Teardown: kept and removed by hand" below.

## Route 53 hosted zone
- Zone ID: Z06302521ATROHEMMNL9J, created by hand and tagged with the four tags.
- Kept at teardown. Terraform only reads it, so the name servers never change.

## Wildcard DNS record (every build)
- After each build, a person creates the alias record `*.linkly-platform.click`
  that points at the Traefik load balancer. It is created by hand because the load
  balancer is created by Kubernetes, not Terraform.
- Before each teardown, a person DELETES this record by hand.
  `scripts/verify-clean.sh` does not check Route 53, so a forgotten record is not caught.

## Argo CD deploy key
- The private key is stored in SSM as /golden-path/argocd/gitops-deploy-key (eu-west-2),
  created by hand and kept at teardown.
- The matching public key is on the gitops repo as a read-only deploy key
  (`argocd-read-only`). It was re-added as read-only on 18-12 after the repo moved into
  the organisation, because the old key had been disabled. Argo CD only reads.
- After every rebuild, recreate the gitops-repo Secret in the argocd namespace from it.
- Delete the temporary copy (`/tmp/argocd-key`) straight after use. Never print the Secret.

## Cost allocation tags
- The four tags (Team, Service, Environment, CostCentre) were activated as cost
  allocation tags in Billing by Aamir on 17/12/2026.

## Traefik load balancer
- Traefik uses a classic load balancer. The account refused to create network load
  balancers on 18-12 (`OperationNotPermitted`, `CreateLoadBalancer`).
- AWS Support case: [number / not raised].
- It is created by Kubernetes, so Terraform does not know about it. It and its
  `k8s-elb-*` security group must be deleted before the destroy.

## Teardown: kept and removed by hand
Kept (never deleted by teardown): the domain, the Route 53 hosted zone, the state
bucket, the SSM deploy key, the OIDC provider and the `team-charlie-terraform-*` roles.

Removed by hand, in this order, before running the destroy:
1. Delete the Traefik service (`kubectl -n traefik delete svc traefik`).
2. Wait until `aws elb describe-load-balancers` shows no load balancer.
3. Delete the wildcard DNS record.
Then run the destroy from the pipeline, and finish with `scripts/verify-clean.sh`.

## Applied by a person after a second person reads the plan
- terraform/bootstrap and terraform/oidc (and terraform/persistent, once it exists).

## Installed by hand after each cluster build
- Argo CD (the pipeline cannot reach the cluster API). Steps are in the gitops repo,
  bootstrap/install.md.

## Set up by hand in the GitHub organisation
- GitHub environments (apply, destroy-platform), secrets, branch protection and the
  front door GitHub App.