import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


GATE = (
    Path(__file__).resolve().parents[1]
    / "security"
    / "trivy-gate.py"
)

IMAGE_ID = "sha256:" + "a" * 64


class TestTrivyGate(unittest.TestCase):

    def report(self, severities=()):
        return {
            "SchemaVersion": 2,
            "ArtifactType": "container_image",
            "Metadata": {"ImageID": IMAGE_ID},
            "Results": [{
                "Target": "test-image",
                "Vulnerabilities": [
                    {
                        "Severity": severity,
                        "VulnerabilityID": "CVE-TEST",
                        "PkgName": "test-package",
                        "InstalledVersion": "1.0.0",
                        "FixedVersion": "1.0.1",
                    }
                    for severity in severities
                ],
            }],
        }

    def run_gate(self, report):
        with tempfile.TemporaryDirectory() as directory:
            report_path = Path(directory) / "report.json"
            summary_path = Path(directory) / "summary.md"

            report_path.write_text(json.dumps(report))

            result = subprocess.run(
                [
                    sys.executable,
                    "-B",
                    str(GATE),
                    str(report_path),
                    IMAGE_ID,
                    str(summary_path),
                ],
                capture_output=True,
                text=True,
            )

            summary = (
                summary_path.read_text()
                if summary_path.exists()
                else ""
            )

            return result.returncode, summary

    def test_clean_image_passes(self):
        code, summary = self.run_gate(self.report())
        self.assertEqual(code, 0)
        self.assertIn("Gate: PASS", summary)

    def test_critical_blocks(self):
        code, summary = self.run_gate(
            self.report(["CRITICAL"])
        )
        self.assertEqual(code, 1)
        self.assertIn("Gate: FAIL", summary)

    def test_lower_severities_pass(self):
        code, summary = self.run_gate(
            self.report(["HIGH", "MEDIUM", "LOW", "UNKNOWN"])
        )
        self.assertEqual(code, 0)
        self.assertIn("HIGH: 1", summary)

    def test_mixed_severities_block(self):
        code, _ = self.run_gate(
            self.report(["LOW", "CRITICAL", "HIGH"])
        )
        self.assertEqual(code, 1)

    def test_wrong_image_blocks(self):
        report = self.report()
        report["Metadata"]["ImageID"] = "sha256:" + "b" * 64
        code, _ = self.run_gate(report)
        self.assertEqual(code, 1)

    def test_missing_results_blocks(self):
        report = self.report()
        del report["Results"]
        code, _ = self.run_gate(report)
        self.assertEqual(code, 1)

    def test_invalid_schema_blocks(self):
        report = self.report()
        report["SchemaVersion"] = 99
        code, _ = self.run_gate(report)
        self.assertEqual(code, 1)

    def test_invalid_severity_blocks(self):
        code, _ = self.run_gate(self.report(["INVALID"]))
        self.assertEqual(code, 1)

    def test_readable_summary(self):
        code, summary = self.run_gate(self.report(["HIGH"]))
        self.assertEqual(code, 0)
        self.assertIn("test-package", summary)
        self.assertIn("1.0.0", summary)
        self.assertIn("1.0.1", summary)

    def test_unfixed_critical_blocks(self):
        report = self.report(["CRITICAL"])
        report["Results"][0]["Vulnerabilities"][0][
            "FixedVersion"
        ] = ""
        code, summary = self.run_gate(report)
        self.assertEqual(code, 1)
        self.assertIn("Not available", summary)

    def test_invalid_target_blocks(self):
        report = self.report()
        report["Results"] = [{}]
        code, _ = self.run_gate(report)
        self.assertEqual(code, 1)


if __name__ == "__main__":
    unittest.main()
