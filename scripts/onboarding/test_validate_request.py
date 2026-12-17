import unittest

from validate_request import validate_request


class TestValidateRequest(unittest.TestCase):

    def setUp(self):
        self.teams = {
            "links": {"members": ["test-developer"]},
            "analytics": {"members": ["test-analyst"]},
        }

        self.request = {
            "service_name": "example-api",
            "team": "links",
            "language": "python",
            "service_type": "http",
            "description": "Example service",
            "requester": "test-developer",
            "teams": self.teams,
        }

    def validate(self, **overrides):
        return validate_request(
            **{**self.request, **overrides}
        )

    def test_valid_service_combinations(self):
        for language in ("python", "go"):
            for service_type in ("http", "worker"):
                with self.subTest(
                    language=language,
                    service_type=service_type,
                ):
                    result = self.validate(
                        language=language,
                        service_type=service_type,
                    )

                    self.assertEqual(
                        result["template"],
                        f"{language}-{service_type}",
                    )
                    self.assertEqual(
                        result["ingress_enabled"],
                        service_type == "http",
                    )

    def test_generated_metadata(self):
        result = self.validate()

        self.assertEqual(result["environment"], "dev")
        self.assertEqual(result["repository_name"], "example-api")
        self.assertEqual(result["team"], "links")
        self.assertEqual(result["requester"], "test-developer")

    def test_invalid_service_names(self):
        names = [
            "",
            "ab",
            "a" * 41,
            "Example-API",
            "example api",
            "example_api",
            "1example",
            "example--api",
            "example-",
        ]

        for name in names:
            with self.subTest(name=name):
                with self.assertRaises(ValueError):
                    self.validate(service_name=name)

    def test_reserved_service_names(self):
        names = [
            "argocd",
            "traefik",
            "monitoring",
            "cert-manager",
            "root",
            "default",
            "dev",
            "prod",
            "platform",
            "kube-system",
        ]

        for name in names:
            with self.subTest(name=name):
                with self.assertRaisesRegex(ValueError, "reserved"):
                    self.validate(service_name=name)

    def test_invalid_team(self):
        with self.assertRaisesRegex(ValueError, "Invalid team"):
            self.validate(team="unknown")

    def test_cross_team_request(self):
        with self.assertRaisesRegex(ValueError, "not authorised"):
            self.validate(team="analytics")

    def test_unknown_requester(self):
        with self.assertRaisesRegex(ValueError, "not authorised"):
            self.validate(requester="unknown-user")

    def test_missing_requester(self):
        with self.assertRaisesRegex(ValueError, "not authorised"):
            self.validate(requester="")

    def test_empty_team_membership(self):
        with self.assertRaisesRegex(ValueError, "not authorised"):
            self.validate(teams={"links": {"members": []}})

    def test_case_insensitive_requester(self):
        result = self.validate(requester="TEST-DEVELOPER")
        self.assertEqual(result["requester"], "test-developer")

    def test_invalid_language(self):
        with self.assertRaisesRegex(ValueError, "Language"):
            self.validate(language="java")

    def test_invalid_service_type(self):
        with self.assertRaisesRegex(ValueError, "Service type"):
            self.validate(service_type="database")

    def test_optional_description(self):
        result = self.validate(description="")
        self.assertEqual(result["description"], "")

    def test_description_limit(self):
        with self.assertRaisesRegex(ValueError, "Description"):
            self.validate(description="a" * 351)


if __name__ == "__main__":
    unittest.main()
