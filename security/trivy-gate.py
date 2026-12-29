import html
import json
import re
import sys
from pathlib import Path


SEVERITIES = (
    "CRITICAL",
    "HIGH",
    "MEDIUM",
    "LOW",
    "UNKNOWN",
)


def cell(value):
    return html.escape(
        " ".join(str(value).split())
    ).replace("|", "&#124;")


def evaluate(report_path, expected_image_id, summary_path):
    report = json.loads(Path(report_path).read_text())

    if report.get("SchemaVersion") != 2:
        raise ValueError("Unsupported Trivy report schema")

    if report.get("ArtifactType") != "container_image":
        raise ValueError("Expected a container image report")

    if not re.fullmatch(
        r"sha256:[a-f0-9]{64}", expected_image_id
    ):
        raise ValueError("Invalid expected image ID")

    if report.get("Metadata", {}).get("ImageID") != expected_image_id:
        raise ValueError("Report does not match the built image")

    results = report.get("Results")

    if not isinstance(results, list) or not results:
        raise ValueError("No recognised scan targets")

    findings = []

    for result in results:
        if not isinstance(result, dict) or not result.get("Target"):
            raise ValueError("Invalid scan target")

        vulnerabilities = result.get("Vulnerabilities")

        if vulnerabilities is None:
            continue

        if not isinstance(vulnerabilities, list):
            raise ValueError("Invalid vulnerability results")

        for vulnerability in vulnerabilities:
            if vulnerability.get("Severity") not in SEVERITIES:
                raise ValueError("Invalid vulnerability severity")

            for field in (
                "VulnerabilityID",
                "PkgName",
                "InstalledVersion",
            ):
                if not vulnerability.get(field):
                    raise ValueError(f"Missing finding field: {field}")

            findings.append(vulnerability)

    findings.sort(
        key=lambda item: SEVERITIES.index(item["Severity"])
    )

    counts = {
        severity: sum(
            finding["Severity"] == severity
            for finding in findings
        )
        for severity in SEVERITIES
    }

    lines = [
        "## Container vulnerability scan",
        "",
        f"Image ID: `{expected_image_id}`",
        "",
        *(f"- {severity}: {counts[severity]}"
          for severity in SEVERITIES),
        "",
        "| Severity | Vulnerability | Package | Installed | Fix |",
        "|---|---|---|---|---|",
    ]

    for finding in findings:
        fields = [
            finding["Severity"],
            finding["VulnerabilityID"],
            finding["PkgName"],
            finding["InstalledVersion"],
            finding.get("FixedVersion") or "Not available",
        ]

        lines.append(
            "| " + " | ".join(map(cell, fields)) + " |"
        )

    passed = counts["CRITICAL"] == 0

    lines.extend([
        "",
        "**Gate: " + ("PASS" if passed else "FAIL") + "**",
    ])

    summary = "\n".join(lines) + "\n"

    print(summary)

    with Path(summary_path).open("a") as output:
        output.write(summary)

    return 0 if passed else 1


if __name__ == "__main__":
    try:
        sys.exit(evaluate(*sys.argv[1:]))
    except Exception as exc:
        print(f"::error::Vulnerability gate failed: {exc}")
        sys.exit(1)
