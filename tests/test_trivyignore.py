import runpy
import unittest
from pathlib import Path

validate = runpy.run_path(
    str(Path(__file__).resolve().parents[1] / "security/validate-trivyignore.py")
)["validate"]


class TestTrivyIgnore(unittest.TestCase):
    def test_empty_policy_passes(self):
        self.assertEqual(validate("# No exceptions"), 0)

    def test_valid_exception_passes(self):
        self.assertEqual(validate(
            "# date: 2025-01-01 | reason: Documented test exception\n"
            "CVE-2025-1234"
        ), 1)

    def test_missing_metadata_blocks(self):
        with self.assertRaises(ValueError):
            validate("CVE-2025-1234")

    def test_invalid_date_blocks(self):
        with self.assertRaises(ValueError):
            validate("# date: 2025-02-30 | reason: Test\nCVE-2025-1234")

    def test_future_date_blocks(self):
        with self.assertRaises(ValueError):
            validate("# date: 9999-01-01 | reason: Test\nCVE-2025-1234")

    def test_empty_reason_blocks(self):
        with self.assertRaises(ValueError):
            validate("# date: 2025-01-01 | reason: \nCVE-2025-1234")

    def test_wildcard_blocks(self):
        with self.assertRaises(ValueError):
            validate("# date: 2025-01-01 | reason: Test\nCVE-*")

    def test_duplicate_blocks(self):
        entry = "# date: 2025-01-01 | reason: Test\nCVE-2025-1234"
        with self.assertRaises(ValueError):
            validate(entry + "\n" + entry)
