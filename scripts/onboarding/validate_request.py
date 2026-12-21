import argparse
import json
import re
import sys
from pathlib import Path


CONFIG_PATH = Path(__file__).with_name("teams.json")

SUPPORTED_LANGUAGES = {"python", "go"}
SUPPORTED_SERVICE_TYPES = {"http", "worker"}

RESERVED_NAMES = {
    "argocd",
    "traefik",
    "monitoring",
    "cert-manager",
    "root",
    "default",
    "dev",
    "prod",
    "platform",
}

SERVICE_NAME_PATTERN = re.compile(
    r"[a-z][a-z0-9]*(?:-[a-z0-9]+)*"
)


def validate_request(
    service_name,
    team,
    language,
    service_type,
    description,
    requester,
    teams,
):
    errors = []

    if not 3 <= len(service_name) <= 40:
        errors.append(
            "Service name must contain between 3 and 40 characters."
        )

    if not SERVICE_NAME_PATTERN.fullmatch(service_name):
        errors.append(
            "Service name must start with a lowercase letter "
            "and contain only lowercase letters, numbers "
            "and single hyphens."
        )

    if service_name in RESERVED_NAMES or service_name.startswith("kube-"):
        errors.append("Service name is reserved by the platform.")

    if team not in teams:
        errors.append(
            f"Invalid team. Permitted teams: {', '.join(sorted(teams))}."
        )
    elif not requester or requester.lower() not in {
        member.lower() for member in teams[team]["members"]
    }:
        errors.append(
            "Requester is not authorised to onboard services "
            "for the selected team."
        )

    if language not in SUPPORTED_LANGUAGES:
        errors.append("Language must be python or go.")

    if service_type not in SUPPORTED_SERVICE_TYPES:
        errors.append("Service type must be http or worker.")

    if len(description) > 350:
        errors.append(
            "Description must not exceed 350 characters."
        )

    if errors:
        raise ValueError("\n".join(errors))

    return {
        "service_name": service_name,
        "repository_name": service_name,
        "team": team,
        "language": language,
        "service_type": service_type,
        "description": description,
        "requester": requester.lower(),
        "environment": "dev",
        "template": f"{language}-{service_type}",
        "ingress_enabled": service_type == "http",
    }


def main():
    parser = argparse.ArgumentParser(
        description="Validate Golden Path service requests."
    )

    parser.add_argument("--service-name", required=True)
    parser.add_argument("--team", required=True)
    parser.add_argument("--language", required=True)
    parser.add_argument("--service-type", required=True)
    parser.add_argument("--description", default="")
    parser.add_argument("--requester", required=True)

    args = parser.parse_args()

    try:
        teams = json.loads(
            CONFIG_PATH.read_text(encoding="utf-8")
        )

        result = validate_request(
            service_name=args.service_name,
            team=args.team,
            language=args.language,
            service_type=args.service_type,
            description=args.description,
            requester=args.requester,
            teams=teams,
        )

    except (OSError, ValueError, KeyError, TypeError) as error:
        print(
            f"Service request validation failed:\n{error}",
            file=sys.stderr,
        )
        return 1

    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
