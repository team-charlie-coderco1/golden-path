# Golden Path: a self-service platform for developers

Turn "raise a ticket and wait two weeks" into "new service live in 30 minutes".

---

## The situation

You've joined the platform team at Linkly, a scale-up with six product squads. Every new service takes about two weeks of tickets and waiting between teams.

The CTO has set one goal for the quarter: **a developer asks for a new service and, within 30 minutes, it's live on HTTPS with a dashboard. Any AWS resources it needs come through a reviewed pull request. No tickets, no clicking in the console.**

You build that paved road.

---

## Your job

**Monday: design it yourselves.** Research the problem, read [linkly/company.md](linkly/company.md) and [linkly/interviews.md](linkly/interviews.md), and design your own architecture. Think about *why* you need each piece, not just which tool to use. Submit your architecture diagram and your reasoning by **3pm on Tuesday**.

**Wednesday: we review it together.** At Wednesday's standup we give you feedback on your design and share our target architecture. From then on, every team builds on the target architecture, so all teams are marked on the same footing. Where your design was better, make the case.

**We need to see your decisions.** Every significant choice must be written down in your repo, with the options you considered and why you chose what you did. How you record them is up to you.

---

## Must have

- **The cluster:** EKS on AWS across 3 availability zones, a VPC with one NAT gateway, all built with Terraform using your own modules and remote state
- **Pipelines:** GitHub Actions with OIDC, built from reusable workflows released with version tags
- **One shared Helm chart** that every service uses, with values per service
- **GitOps:** Argo CD ApplicationSets deploy every service from a GitOps repo. Nothing is deployed by hand
- **HTTPS** on your own domain, with Traefik and cert-manager
- **Per-service AWS permissions** with Pod Identity, scoped to that service's own resources
- **Self-service AWS resources:** a developer asks for a queue or bucket in a pull request, the Terraform plan is posted on the PR, someone else approves, and merging applies it. The pipeline's permissions boundary stops it creating anything more powerful than itself
- **A front door** developers use to create a new service themselves. What it is and how it works is your choice
- **Package promotion:** each image is built once, then the same image is promoted from `dev` to `prod`. No rebuilding per environment
- **Tagging:** every AWS resource is tagged with its team, service, environment and cost centre, so you can show what each team spends
- **Supply chain security:** images are scanned and a critical vulnerability blocks the deploy, each image has an SBOM (a list of everything inside it), and third-party actions are pinned. Be ready to explain how you would add image signing
- **Observability:** a Grafana dashboard and alerts for every service. *Optional:* application performance monitoring (APM) with tracing, for example OpenTelemetry, so you can follow a single request through your services
- **Tear-down:** a script that removes everything between sessions and proves nothing is still billing

---

## Container image security (CI-09)

- Trivy scans every built service image before ECR publication.
- CRITICAL findings block publishing and deployment.
- HIGH and lower findings are reported but do not block.
- Scanner failures and artifact integrity mismatches fail closed.
- Successful builds generate a CycloneDX SBOM.
- Published-image SBOMs are named using the registry digest.
- Vulnerability exceptions require a date, reason and peer review.

### Local validation — 29 December 2026

| Measurement | Result |
|---|---|
| Go warm-cache scan | 0.730 seconds |
| Go critical findings | 0 - PASS |
| Debian critical findings | 17 - BLOCKED |
| Vulnerability database unavailable | BLOCKED |
| Go SBOM components | 3 |
| Debian SBOM OS packages | 84 |
| Automated regression tests | 45/45 passed |

The local warm-cache scan meets the two-minute scan target.
GitHub Actions scan overhead and live publishing remain to be verified.

See [container build and push documentation](docs/build-and-push.md).

## The rules

- 4 weeks, a team of 5, **$200 of AWS** per team
- AWS and Kubernetes
- Everything in code, deployed by a pipeline. Nothing built by hand in the console
- No long-lived AWS credentials
- Tear down between work sessions
- Architecture submitted by **3pm on Tuesday of week 1**
- Working product on **Tuesday of week 4**, code freeze on **Sunday of week 4**

---

## What we mark

- **Your design.** The architecture you submit on Tuesday, and how well you justify it
- **It works.** Live, a new service goes from request to HTTPS in 30 minutes or less, with nothing done by hand
- **Your front door is reliable.** Run it again and it doesn't create anything twice. A failed step retries, and a failed request picks up where it stopped. It keeps track of what it has already done
- **It's safe.** A developer can't break other teams' services, run up the bill, or give themselves more access than they should have
- **You delivered the must-haves.**
- **You can defend it.** You can explain any decision and any file we point at

---

## Showcase

On the platform rebuilt from frozen code, a team member creates a new service live and the room times it. Commits made by the live demo itself are exempt from the code freeze.

---

## Found a bug?

If you spot a real bug in anything CoderCo provided, open a PR with screenshots of the bug, your fix, and the same scenario working after the fix. Good fixes stand out at grading time.

Everything else is on you. Good luck.
