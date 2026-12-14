# Service Request Validation

## Overview

The Golden Path uses GitHub Actions as the developer front door. Service requests are validated before repository creation, infrastructure provisioning or application deployment begins.

## Supported Inputs

| Input | Required | Permitted values | Default |
|---|---|---|---|
| `service_name` | Yes | Valid service name | None |
| `team` | Yes | links, analytics, accounts, growth, integrations, mobile | None |
| `language` | Yes | python, go | None |
| `service_type` | Yes | http, worker | None |
| `description` | No | Maximum 350 characters | Empty |

## Service Naming Conventions

Service names must:

- Contain between 3 and 40 characters.
- Start with a lowercase letter.
- Contain only lowercase letters, numbers and single hyphens.
- End with a letter or number.
- Avoid consecutive hyphens.

The following names are reserved:

- `argocd`
- `traefik`
- `monitoring`
- `cert-manager`
- `root`
- `default`
- `dev`
- `prod`
- `platform`

Names beginning with `kube-` are also reserved.

## Requester Authorisation

The workflow obtains the requester identity from the authenticated GitHub actor.

Approved team membership is maintained in `scripts/onboarding/teams.json`.

Requests are rejected when:

- The selected team does not exist.
- The requester is unknown.
- The requester is not authorised for the selected team.
- The requester attempts to rerun another user's request.

Membership changes must go through a reviewed pull request.

The workflow requires execution from the `main` branch.

Team membership lists remain empty until approved squad assignments are confirmed. Access is denied by default.

## Generated Configuration

The validator automatically generates the following configuration:

| Field | Value |
|---|---|
| Repository name | Validated service name |
| Requester | Authenticated GitHub username |
| Environment | dev |
| Template identifier | Language and service type |
| Ingress enabled | true for HTTP, false for workers |

Developers cannot override these generated values through the workflow inputs.

## Example Requests

### Python HTTP Service

| Input | Value |
|---|---|
| service_name | customer-api |
| team | accounts |
| language | python |
| service_type | http |
| description | Customer account management API |

### Go Queue Worker

| Input | Value |
|---|---|
| service_name | events-worker |
| team | analytics |
| language | go |
| service_type | worker |
| description | Background event processing |

Both requests require an authorised member of the selected team.

## Failure Handling

Invalid requests produce descriptive error messages and return a non-zero exit code.

Example:

```text
Service request validation failed:
Requester is not authorised to onboard services for the selected team.
Exit code: 1
```

Downstream onboarding jobs must depend on successful validation.

This workflow does not create repositories, provision AWS resources or deploy applications.

## Security

- GitHub provides the authenticated requester identity.
- Team membership is maintained in version-controlled configuration.
- Unknown and unauthorised requesters are rejected by default.
- Workflow inputs are passed through environment variables.
- Third-party GitHub Actions are pinned to commit SHAs.
- The workflow uses read-only repository permissions.
- No AWS credentials are required.

## Local Testing

Run the automated tests:

```bash
python3 -m unittest discover -s scripts/onboarding -v
```

Validate Python syntax:

```bash
python3 -m py_compile scripts/onboarding/validate_request.py
```

Validate the GitHub Actions workflow:

```bash
actionlint .github/workflows/validate-service-request.yml
```

## Validation Results

| Check | Result |
|---|---|
| Python syntax | Passed |
| GitHub Actions syntax | Passed |
| Automated unit tests | 14 passed |
| Python and Go combinations | Passed |
| HTTP and worker combinations | Passed |
| Invalid service names | Rejected |
| Reserved service names | Rejected |
| Unknown teams | Rejected |
| Unauthorised requesters | Rejected |
| Cross-team requests | Rejected |
| Command-line failure exit code | Passed |

Authorisation tests use fictional team membership fixtures.

## Outstanding Integration

- Confirm and populate approved team membership.
- Confirm cost centre mapping.
- Confirm template repository identifiers.
- Confirm proposed naming conventions and description limits.
- Verify effective branch protection.
- Verify live GitHub Actions execution.
- Integrate validation into ONB-04 as a mandatory prerequisite.

## Related Tickets

- ONB-01: Service request validation.
- ONB-02: Standardised service templates.
- ONB-03: Automated service repository provisioning.
- ONB-04: Developer onboarding workflow.
