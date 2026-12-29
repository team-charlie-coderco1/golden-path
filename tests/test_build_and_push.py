import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/build-and-push.yml"

DIGEST = "sha256:" + "a" * 64
COMMIT_SHA = "b" * 40
ACCOUNT_ID = "673664038538"
REPOSITORY = "test-service"

REPOSITORY_URI = (
    f"{ACCOUNT_ID}.dkr.ecr.eu-west-2.amazonaws.com/{REPOSITORY}"
)


def extract_publish_script():
    """Extract the actual publishing step from the workflow."""
    content = WORKFLOW.read_text()

    match = re.search(
        r"^      - name: Push image and retrieve digest\n"
        r".*?^        run: \|\n"
        r"((?:^          [^\n]*\n|^\n)+)",
        content,
        re.MULTILINE | re.DOTALL,
    )

    if not match:
        raise RuntimeError("Publishing script could not be extracted")

    return "\n".join(
        line[10:] for line in match.group(1).splitlines()
    ) + "\n"


AWS_MOCK = r'''#!/bin/bash
set -euo pipefail

echo "aws $*" >> "$MOCK_LOG"

if [[ "$1" != "ecr" || "$2" != "describe-images" ]]; then
    echo "Unexpected AWS command" >&2
    exit 99
fi

case "$TEST_SCENARIO" in
    existing)
        echo "$TEST_DIGEST"
        ;;
    missing|push_failure|digest_mismatch)
        if [[ -f "$MOCK_STATE" ]]; then
            echo "$TEST_DIGEST"
        else
            echo "(ImageNotFoundException)" >&2
            exit 254
        fi
        ;;
    access_denied)
        echo "(AccessDeniedException)" >&2
        exit 254
        ;;
    repository_missing)
        echo "(RepositoryNotFoundException)" >&2
        exit 254
        ;;
    network_failure)
        echo "Could not connect to endpoint URL" >&2
        exit 255
        ;;
    invalid_digest)
        echo "None"
        ;;
    *)
        echo "Unknown test scenario" >&2
        exit 99
        ;;
esac
'''


DOCKER_MOCK = r'''#!/bin/bash
set -euo pipefail

echo "docker $*" >> "$MOCK_LOG"

case "$1" in
    tag)
        exit 0
        ;;
    push)
        if [[ "$TEST_SCENARIO" == "push_failure" ]]; then
            echo "Simulated Docker push failure" >&2
            exit 1
        fi

        touch "$MOCK_STATE"

        if [[ "$TEST_SCENARIO" == "digest_mismatch" ]]; then
            echo "latest: digest: sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc size: 1234"
        else
            echo "latest: digest: $TEST_DIGEST size: 1234"
        fi
        ;;
    *)
        echo "Unexpected Docker command" >&2
        exit 99
        ;;
esac
'''


class TestBuildAndPush(unittest.TestCase):

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)

        self.directory = Path(self.temp.name)
        self.bin = self.directory / "bin"
        self.bin.mkdir()

        self.log = self.directory / "commands.log"
        self.state = self.directory / "image-exists"
        self.output = self.directory / "github-output"
        self.summary = self.directory / "github-summary"

        self.script = self.directory / "publish.sh"
        self.script.write_text(extract_publish_script())

        for name, content in (
            ("aws", AWS_MOCK),
            ("docker", DOCKER_MOCK),
        ):
            executable = self.bin / name
            executable.write_text(content)
            executable.chmod(0o755)

    def run_publish(
        self,
        scenario,
        owner="team-charlie-coderco1",
        account_id=ACCOUNT_ID,
    ):
        self.output.write_text("")
        self.summary.write_text("")

        env = {
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "AWS_REGION": "eu-west-2",
            "AWS_ACCOUNT_ID": account_id,
            "GITHUB_REPOSITORY_OWNER": owner,
            "RUNNER_TEMP": str(self.directory),
            "ECR_REPOSITORY": REPOSITORY,
            "IMAGE_TAG": COMMIT_SHA,
            "GITHUB_OUTPUT": str(self.output),
            "GITHUB_STEP_SUMMARY": str(self.summary),
            "MOCK_LOG": str(self.log),
            "MOCK_STATE": str(self.state),
            "TEST_SCENARIO": scenario,
            "TEST_DIGEST": DIGEST,
        }

        return subprocess.run(
            ["/bin/bash", str(self.script)],
            env=env,
            cwd=self.directory,
            capture_output=True,
            text=True,
            timeout=10,
        )

    def push_count(self):
        return sum(
            line.startswith("docker push ")
            for line in self.log.read_text().splitlines()
        )

    def assert_success(self, result, pushed):
        self.assertEqual(
            result.returncode,
            0,
            result.stdout + result.stderr,
        )

        outputs = dict(
            line.split("=", 1)
            for line in self.output.read_text().splitlines()
        )

        self.assertEqual(
            outputs,
            {
                "pushed": pushed,
                "image-uri": f"{REPOSITORY_URI}:{COMMIT_SHA}",
                "image-digest": DIGEST,
                "image-reference": f"{REPOSITORY_URI}@{DIGEST}",
            },
        )

        self.assertIn(DIGEST, self.summary.read_text())

    def assert_failure(self, result, expected_error):
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(
            expected_error,
            result.stdout + result.stderr,
        )
        self.assertEqual(self.output.read_text(), "")
        self.assertEqual(self.summary.read_text(), "")

    def test_existing_image_skips_push(self):
        result = self.run_publish("existing")

        self.assert_success(result, pushed="false")
        self.assertEqual(self.push_count(), 0)
        self.assertIn("Skipping push", result.stdout)

    def test_missing_image_pushes_once(self):
        result = self.run_publish("missing")

        self.assert_success(result, pushed="true")
        self.assertEqual(self.push_count(), 1)
        self.assertTrue(self.state.exists())

    def test_access_denied_fails_safely(self):
        result = self.run_publish("access_denied")

        self.assert_failure(result, "AccessDeniedException")
        self.assertEqual(self.push_count(), 0)

    def test_missing_repository_fails_safely(self):
        result = self.run_publish("repository_missing")

        self.assert_failure(result, "RepositoryNotFoundException")
        self.assertEqual(self.push_count(), 0)

    def test_network_failure_fails_safely(self):
        result = self.run_publish("network_failure")

        self.assert_failure(result, "Could not connect")
        self.assertEqual(self.push_count(), 0)

    def test_invalid_digest_fails_safely(self):
        result = self.run_publish("invalid_digest")

        self.assert_failure(result, "Invalid image digest")
        self.assertEqual(self.push_count(), 0)

    def test_docker_push_failure(self):
        result = self.run_publish("push_failure")

        self.assert_failure(result, "Simulated Docker push failure")
        self.assertEqual(self.push_count(), 1)
        self.assertFalse(self.state.exists())

    def test_registry_digest_mismatch_blocks(self):
        result = self.run_publish("digest_mismatch")
        self.assert_failure(
            result, "ECR digest differs from Docker push"
        )
        self.assertEqual(self.push_count(), 1)

    def test_wrong_repository_owner_blocks(self):
        result = self.run_publish(
            "missing", owner="untrusted-org"
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(), "")
        self.assertFalse(self.log.exists())

    def test_wrong_aws_account_blocks(self):
        result = self.run_publish(
            "missing", account_id="123456789012"
        )

        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(), "")
        self.assertFalse(self.log.exists())

    def test_repeated_execution_is_idempotent(self):
        first = self.run_publish("missing")
        self.assert_success(first, pushed="true")

        first_outputs = self.output.read_text()

        second = self.run_publish("missing")
        self.assert_success(second, pushed="false")

        self.assertEqual(self.push_count(), 1)
        self.assertEqual(
            self.output.read_text(),
            first_outputs.replace("pushed=true\n", "pushed=false\n", 1),
        )
        self.assertIn("Skipping push", second.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
