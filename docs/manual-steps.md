# Manual steps

Things a person does by hand, and why. Nothing secret goes in this file.

## Domain registrar
- Domain: linkly-platform.click, registered at Namecheap because registering in Route 53 failed twice.
- Account owner: Aamir. Two-factor and auto-renew are on.
- Registrant email: aamirt@hotmail.co.uk
- Only the name servers are set at Namecheap (the four Route 53 servers). All DNS records are in Route 53.

## Route 53 hosted zone
- Zone ID: Z06302521ATROHEMMNL9J, created by hand and tagged with the four tags.
- Kept at teardown. Terraform only reads it, so the name servers never change.

## Argo CD deploy key
- The private key is stored in SSM as /golden-path/argocd/gitops-deploy-key (eu-west-2), created by hand and kept at teardown.
- After every rebuild, recreate the gitops-repo Secret in the argocd namespace from it.

## Applied by a person after a second person reads the plan
- terraform/bootstrap and terraform/oidc (and terraform/persistent, once it exists).

## Installed by hand after each cluster build
- Argo CD (the pipeline cannot reach the cluster API). Steps are in the gitops repo, bootstrap/install.md.

## Set up by in the GitHub organisation
- GitHub environments (apply, destroy-platform), secrets, branch protection and the front door GitHub App.