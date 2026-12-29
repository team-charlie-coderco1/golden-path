import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

WORKFLOW = (
    Path(__file__).resolve().parents[1]
    / ".github/workflows/build-and-push.yml"
)

IMAGE_ID = "sha256:" + "a" * 64
OTHER_ID = "sha256:" + "b" * 64


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def extract_step(name):
    match = re.search(
        r"^      - name: " + re.escape(name)
        + r"\n.*?^        run: \|\n"
        + r"((?:^          [^\n]*\n|^\n)+)",
        WORKFLOW.read_text(),
        re.MULTILINE | re.DOTALL,
    )

    if not match:
        raise ValueError(f"Step not found: {name}")

    return "\n".join(
        line[10:] for line in match.group(1).splitlines()
    ) + "\n"


class TestSBOMIntegrity(unittest.TestCase):

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)

        self.root = Path(temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()

        self.output = self.root / "github-output"
        self.response = self.root / "aws-response.json"

        (self.root / "sbom-artifact").mkdir()

        self.sbom = (
            self.root / "sbom-artifact"
            / f"sbom-local-config-{IMAGE_ID.replace(':', '-')}.cdx.json"
        )

        self.sbom.write_text(json.dumps({
            "bomFormat": "CycloneDX",
            "specVersion": "1.6",
            "components": [{"name": "test-package"}],
        }))

        (self.root / "image-artifact").mkdir()
        self.archive = self.root / "image-artifact" / "image.tar"
        self.archive.write_bytes(b"scanned image archive")
        self.archive_sha = sha256(self.archive.read_bytes())
        self.load_marker = self.root / "docker-loaded"

        self.sbom_sha = sha256(self.sbom.read_bytes())
        self.digest = self.registry_response(IMAGE_ID)

        self.mock("docker", """#!/bin/bash
case "$1" in
  load) touch "$MOCK_LOAD_MARKER" ;;
  image) [ "$MOCK_IMAGE_PRESENT" = "1" ] ;;
  *) exit 99 ;;
esac
""")

        self.mock("aws", """#!/bin/bash
if [ "$1 $2" != "ecr batch-get-image" ]; then
    exit 99
fi
if [ "$MOCK_AWS_FAIL" = "1" ]; then
    exit 42
fi
cat "$MOCK_RESPONSE"
""")

        # Portable checksum implementation for macOS/Linux tests.
        self.mock("sha256sum", f"""#!{sys.executable}
import hashlib
import sys
from pathlib import Path
p = Path(sys.argv[1])
print(hashlib.sha256(p.read_bytes()).hexdigest(), p)
""")

    def mock(self, name, content):
        path = self.bin / name
        path.write_text(content)
        path.chmod(0o755)

    def registry_response(
        self, config_id, claimed=None, failures=None
    ):
        manifest = json.dumps({
            "schemaVersion": 2,
            "config": {"digest": config_id},
            "layers": [],
        }, separators=(",", ":"))

        digest = "sha256:" + sha256(manifest.encode())

        self.response.write_text(json.dumps({
            "images": [{
                "imageId": {
                    "imageDigest": claimed or digest,
                },
                "imageManifest": manifest,
            }],
            "failures": failures or [],
        }))

        return digest

    def run_step(self, name, **overrides):
        self.output.write_text("")

        env = {
            **os.environ,
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "EXPECTED_IMAGE_ID": IMAGE_ID,
            "EXPECTED_SBOM_SHA": self.sbom_sha,
            "MOCK_IMAGE_PRESENT": "1",
            "MOCK_LOAD_MARKER": str(self.load_marker),
            "EXPECTED_ARCHIVE_SHA": self.archive_sha,
            "MOCK_AWS_FAIL": "0",
            "MOCK_RESPONSE": str(self.response),
            "DIGEST": self.digest,
            "IMAGE_TAG": "test",
            "AWS_REGION": "eu-west-2",
            "AWS_ACCOUNT_ID": "123456789012",
            "ECR_REPOSITORY": "test-service",
            "GITHUB_OUTPUT": str(self.output),
        }

        env.update(overrides)

        return subprocess.run(
            ["/bin/bash", "-c", extract_step(name)],
            env=env,
            cwd=self.root,
            capture_output=True,
            text=True,
            timeout=10,
        )

    def assert_pass(self, result):
        self.assertEqual(
            result.returncode,
            0,
            result.stdout + result.stderr,
        )

    def assert_blocked(self, result):
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(), "")

    def test_matching_local_image_and_sbom(self):
        self.assert_pass(
            self.run_step("Load container image")
        )

    def test_missing_loaded_tag_blocks(self):
        self.assert_blocked(self.run_step(
            "Load container image",
            MOCK_IMAGE_PRESENT="0",
        ))

    def test_tampered_image_archive_blocks_before_load(self):
        self.archive.write_bytes(b"tampered")
        self.assert_blocked(self.run_step("Load container image"))
        self.assertFalse(self.load_marker.exists())

    def test_missing_image_archive_blocks_before_load(self):
        self.archive.unlink()
        self.assert_blocked(self.run_step("Load container image"))
        self.assertFalse(self.load_marker.exists())

    def test_invalid_archive_checksum_blocks_before_load(self):
        self.assert_blocked(self.run_step(
            "Load container image", EXPECTED_ARCHIVE_SHA="invalid",
        ))
        self.assertFalse(self.load_marker.exists())

    def test_tampered_sbom_blocks(self):
        self.sbom.write_text("modified content")

        self.assert_blocked(
            self.run_step("Load container image")
        )

    def test_missing_sbom_blocks(self):
        self.sbom.unlink()

        self.assert_blocked(
            self.run_step("Load container image")
        )

    def test_invalid_checksum_blocks(self):
        self.assert_blocked(self.run_step(
            "Load container image",
            EXPECTED_SBOM_SHA="invalid",
        ))

    def test_invalid_expected_image_blocks(self):
        self.assert_blocked(self.run_step(
            "Load container image",
            EXPECTED_IMAGE_ID="invalid",
        ))

    def test_matching_registry_manifest(self):
        self.assert_pass(self.run_step(
            "Verify registry image and prepare SBOM"
        ))

        name = f"sbom-{self.digest.replace(':', '-')}.cdx.json"

        self.assertEqual(
            (self.root / name).read_bytes(),
            self.sbom.read_bytes(),
        )

        self.assertIn(name, self.output.read_text())

    def test_wrong_registry_config_blocks(self):
        digest = self.registry_response(OTHER_ID)

        self.assert_blocked(self.run_step(
            "Verify registry image and prepare SBOM",
            DIGEST=digest,
        ))

    def test_tampered_registry_manifest_blocks(self):
        self.registry_response(
            OTHER_ID,
            claimed=self.digest,
        )

        self.assert_blocked(self.run_step(
            "Verify registry image and prepare SBOM"
        ))

    def test_registry_response_failure_blocks(self):
        self.registry_response(
            IMAGE_ID,
            failures=[{"failureCode": "ImageNotFound"}],
        )

        self.assert_blocked(self.run_step(
            "Verify registry image and prepare SBOM"
        ))

    def test_aws_request_failure_blocks(self):
        self.assert_blocked(self.run_step(
            "Verify registry image and prepare SBOM",
            MOCK_AWS_FAIL="1",
        ))

    def test_invalid_registry_digest_blocks(self):
        self.assert_blocked(self.run_step(
            "Verify registry image and prepare SBOM",
            DIGEST="invalid",
        ))


if __name__ == "__main__":
    unittest.main()
