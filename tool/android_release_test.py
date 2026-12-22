#!/usr/bin/env python3
"""Tests for Android release guards, fail-closed build script and workflows."""

import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Dict

sys.path.insert(0, str(Path(__file__).resolve().parent))

import android_release  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = Path(__file__).resolve().with_name("android_release.py")
BUILD_SCRIPT = ROOT / "tool" / "build_signed_apks.sh"

SHA = "a" * 40
OTHER_SHA = "b" * 40
TAG = "v1.2.3"
EXPECTED = "ab" * 32
EXPECTED_COLON = ":".join("ab" for _ in range(32)).upper()


def signer_output(digest: str, dn: str = "CN=Hako Release, O=Hako, C=CN") -> str:
    return (
        "Verifies\n"
        "Verified using v2 scheme (APK Signature Scheme v2): true\n"
        "Signer #1 certificate DN: %s\n"
        "Signer #1 certificate SHA-256 digest: %s\n" % (dn, digest)
    )


class GuardUnitTest(unittest.TestCase):
    def test_normalize_fingerprint(self):
        self.assertEqual(android_release.normalize_fingerprint(EXPECTED_COLON), EXPECTED)
        for bad in ("", "a" * 63, "g" * 64, "a" * 65):
            with self.assertRaises(android_release.GuardError):
                android_release.normalize_fingerprint(bad)

    def test_dispatch_validation(self):
        confirm = "RELEASE %s %s" % (TAG, SHA)
        self.assertEqual(
            android_release.validate_dispatch(
                "workflow_dispatch", "refs/heads/main", TAG, SHA, confirm
            ),
            (TAG, SHA),
        )
        invalid = [
            ("push", "refs/heads/main", TAG, SHA, confirm),
            ("workflow_dispatch", "refs/tags/" + TAG, TAG, SHA, confirm),
            ("workflow_dispatch", "refs/heads/feature", TAG, SHA, confirm),
            ("workflow_dispatch", "refs/heads/main", "android-v1.2.3", SHA, "RELEASE android-v1.2.3 " + SHA),
            ("workflow_dispatch", "refs/heads/main", "v1.2", SHA, "RELEASE v1.2 " + SHA),
            ("workflow_dispatch", "refs/heads/main", TAG + ";id", SHA, confirm),
            ("workflow_dispatch", "refs/heads/main", TAG, SHA.upper(), confirm),
            ("workflow_dispatch", "refs/heads/main", TAG, SHA, "RELEASE " + TAG),
            ("workflow_dispatch", "refs/heads/main", TAG, SHA, confirm + " "),
        ]
        for args in invalid:
            with self.subTest(args=args):
                with self.assertRaises(android_release.GuardError):
                    android_release.validate_dispatch(*args)

    def test_tag_push_validation(self):
        self.assertEqual(
            android_release.validate_tag_push(
                "push", "tag", "refs/tags/" + TAG, TAG
            ),
            TAG,
        )
        for args in [
            ("pull_request", "tag", "refs/tags/" + TAG, TAG),
            ("push", "branch", "refs/heads/main", TAG),
            ("push", "tag", "refs/tags/android-v1.2.3", "android-v1.2.3"),
            ("push", "tag", "refs/tags/" + TAG, TAG + "-x"),
        ]:
            with self.subTest(args=args):
                with self.assertRaises(android_release.GuardError):
                    android_release.validate_tag_push(*args)

    def test_environment_requires_reviewers_and_branch_policy(self):
        good = {
            "name": "android-release",
            "protection_rules": [
                {
                    "type": "required_reviewers",
                    "reviewers": [{"type": "User", "reviewer": {"login": "maintainer"}}],
                }
            ],
            "deployment_branch_policy": {
                "protected_branches": False,
                "custom_branch_policies": True,
            },
        }
        self.assertEqual(android_release.validate_environment_payload(good), "custom")

        protected = dict(good)
        protected["deployment_branch_policy"] = {
            "protected_branches": True,
            "custom_branch_policies": False,
        }
        self.assertEqual(
            android_release.validate_environment_payload(protected), "protected"
        )

        bad_cases = []
        no_rules = dict(good)
        no_rules["protection_rules"] = []
        bad_cases.append(no_rules)
        empty_reviewers = dict(good)
        empty_reviewers["protection_rules"] = [
            {"type": "required_reviewers", "reviewers": []}
        ]
        bad_cases.append(empty_reviewers)
        wait_only = dict(good)
        wait_only["protection_rules"] = [{"type": "wait_timer", "wait_timer": 30}]
        bad_cases.append(wait_only)
        no_policy = dict(good)
        no_policy["deployment_branch_policy"] = None
        bad_cases.append(no_policy)
        open_policy = dict(good)
        open_policy["deployment_branch_policy"] = {
            "protected_branches": False,
            "custom_branch_policies": False,
        }
        bad_cases.append(open_policy)
        wrong_name = dict(good)
        wrong_name["name"] = "other"
        bad_cases.append(wrong_name)
        for payload in bad_cases:
            with self.subTest(payload=payload):
                with self.assertRaises(android_release.GuardError):
                    android_release.validate_environment_payload(payload)

    def test_custom_branch_policy_must_allow_main(self):
        android_release.validate_branch_policies_payload(
            {"branch_policies": [{"name": "main", "type": "branch"}]}
        )
        for payload in (
            {"branch_policies": []},
            {"branch_policies": [{"name": "develop", "type": "branch"}]},
            {"branch_policies": [{"name": "main", "type": "tag"}]},
            {},
        ):
            with self.subTest(payload=payload):
                with self.assertRaises(android_release.GuardError):
                    android_release.validate_branch_policies_payload(payload)

    def test_resolve_tag_commit_lightweight_and_annotated(self):
        calls = []

        def fetch_light(path: str) -> Dict[str, Any]:
            calls.append(path)
            return {
                "ref": "refs/tags/" + TAG,
                "object": {"sha": SHA, "type": "commit"},
            }

        self.assertEqual(
            android_release.resolve_tag_commit(TAG, "o/r", fetch_light), SHA
        )
        self.assertEqual(calls, ["/repos/o/r/git/ref/tags/" + TAG])

        tag_object = "3" * 40

        def fetch_annotated(path: str) -> Dict[str, Any]:
            if path.endswith("/git/ref/tags/" + TAG):
                return {
                    "ref": "refs/tags/" + TAG,
                    "object": {"sha": tag_object, "type": "tag"},
                }
            if path.endswith("/git/tags/" + tag_object):
                return {"object": {"sha": SHA, "type": "commit"}}
            raise AssertionError(path)

        self.assertEqual(
            android_release.resolve_tag_commit(TAG, "o/r", fetch_annotated), SHA
        )

        def fetch_bad(path: str) -> Dict[str, Any]:
            return {
                "ref": "refs/tags/" + TAG,
                "object": {"sha": "4" * 40, "type": "blob"},
            }

        with self.assertRaises(android_release.GuardError):
            android_release.resolve_tag_commit(TAG, "o/r", fetch_bad)

    def test_verify_signer_accepts_matching_release_and_rejects_debug_or_mismatch(self):
        android_release.verify_signer_output(
            signer_output(EXPECTED_COLON), EXPECTED
        )
        with self.assertRaises(android_release.GuardError):
            android_release.verify_signer_output(
                signer_output("cd" * 32), EXPECTED
            )
        with self.assertRaises(android_release.GuardError):
            android_release.verify_signer_output(
                signer_output(EXPECTED, "CN=Android Debug, O=Android, C=US"),
                EXPECTED,
            )
        with self.assertRaises(android_release.GuardError):
            android_release.verify_signer_output(
                signer_output(EXPECTED)
                + "Signer #2 certificate SHA-256 digest: %s\n" % EXPECTED,
                EXPECTED,
            )
        with self.assertRaises(android_release.GuardError):
            android_release.verify_signer_output(
                "Verifies\nSigner #1 certificate DN: CN=Hako Release\n", EXPECTED
            )
        with self.assertRaises(android_release.GuardError):
            android_release.verify_signer_output(
                signer_output(EXPECTED) + "DOES NOT VERIFY\n", EXPECTED
            )


class FakeApiHandler(BaseHTTPRequestHandler):
    routes: Dict[str, Any] = {}
    expected_token = "fixture-token"

    def do_GET(self):
        if self.headers.get("Authorization") != "Bearer " + self.expected_token:
            self.send_response(401)
            self.end_headers()
            return
        payload = self.routes.get(self.path)
        if payload is None:
            self.send_response(404)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"message":"Not Found"}')
            return
        body = json.dumps(payload).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class PreflightCliTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.output = Path(self.temp.name) / "github_output"
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), FakeApiHandler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.base = "http://127.0.0.1:%d" % self.server.server_address[1]

    def base_routes(self):
        return {
            "/repos/o/r/environments/android-release": {
                "name": "android-release",
                "protection_rules": [
                    {
                        "type": "required_reviewers",
                        "reviewers": [
                            {"type": "User", "reviewer": {"login": "maintainer"}}
                        ],
                    }
                ],
                "deployment_branch_policy": {
                    "protected_branches": False,
                    "custom_branch_policies": True,
                },
            },
            "/repos/o/r/environments/android-release/deployment-branch-policies": {
                "branch_policies": [{"name": "main", "type": "branch"}]
            },
            "/repos/o/r/git/ref/tags/" + TAG: {
                "ref": "refs/tags/" + TAG,
                "object": {"sha": SHA, "type": "commit"},
            },
        }

    def run_cli(self, command, routes, overrides=None):
        FakeApiHandler.routes = routes
        env = {
            "PATH": os.environ.get("PATH", ""),
            "NO_PROXY": "127.0.0.1,localhost",
            "no_proxy": "127.0.0.1,localhost",
            "GITHUB_TOKEN": "fixture-token",
            "GITHUB_API_URL": self.base,
            "GITHUB_REPOSITORY": "o/r",
            "EVENT_NAME": "workflow_dispatch",
            "SOURCE_REF": "refs/heads/main",
            "INPUT_TAG": TAG,
            "INPUT_TAG_SHA": SHA,
            "INPUT_CONFIRM": "RELEASE %s %s" % (TAG, SHA),
            "RELEASE_ENVIRONMENT": "android-release",
            "GITHUB_OUTPUT": str(self.output),
        }
        if overrides:
            env.update(overrides)
        return subprocess.run(
            [sys.executable, str(SCRIPT), command],
            cwd=str(ROOT),
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            universal_newlines=True,
            check=False,
        )

    def test_preflight_success_writes_outputs_without_printing_token(self):
        result = self.run_cli("preflight", self.base_routes())
        self.assertEqual(result.returncode, 0, result.stderr)
        combined = result.stdout + result.stderr
        self.assertNotIn("fixture-token", combined)
        output = self.output.read_text(encoding="utf-8")
        self.assertIn("tag=" + TAG, output)
        self.assertIn("tag_sha=" + SHA, output)

    def test_preflight_fails_closed_without_reviewers_or_matching_tag(self):
        routes = self.base_routes()
        routes["/repos/o/r/environments/android-release"]["protection_rules"] = []
        result = self.run_cli("preflight", routes)
        self.assertEqual(result.returncode, 1)
        self.assertIn("required reviewers", result.stderr)
        self.assertFalse(self.output.exists())

        routes = self.base_routes()
        routes["/repos/o/r/git/ref/tags/" + TAG]["object"]["sha"] = OTHER_SHA
        result = self.run_cli("preflight", routes)
        self.assertEqual(result.returncode, 1)
        self.assertIn("approved commit SHA", result.stderr)
        self.assertFalse(self.output.exists())

        result = self.run_cli("preflight", self.base_routes(), {"SOURCE_REF": "refs/heads/feature"})
        self.assertEqual(result.returncode, 1)
        self.assertIn("refs/heads/main", result.stderr)

        result = self.run_cli("preflight", {})
        self.assertEqual(result.returncode, 1)
        self.assertIn("HTTP 404", result.stderr)

    def test_verify_signer_cli_reads_stdin(self):
        result = subprocess.run(
            [
                sys.executable,
                str(SCRIPT),
                "verify-signer",
                "--expected",
                EXPECTED,
            ],
            input=signer_output(EXPECTED_COLON),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            universal_newlines=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("apk signer: OK", result.stdout)


class BuildScriptFailClosedTest(unittest.TestCase):
    def run_build(self, overrides):
        env = {
            "PATH": os.environ.get("PATH", ""),
            "HOME": self.temp.name,
        }
        env.update(overrides)
        return subprocess.run(
            ["bash", str(BUILD_SCRIPT)],
            cwd=str(ROOT),
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            universal_newlines=True,
            check=False,
        )

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)

    def test_missing_configuration_blocks_before_build(self):
        result = self.run_build({})
        self.assertEqual(result.returncode, 1)
        self.assertIn("missing required release configuration", result.stderr)
        self.assertFalse((ROOT / "build" / "app" / "outputs" / "flutter-apk").exists())

    def test_invalid_keystore_base64_blocks_without_printing_values(self):
        secret_password = "fixture-password-value"
        secret_alias = "fixture-alias-value"
        secret_base64 = "not-base64-fixture"
        result = self.run_build(
            {
                "HAKO_KEYSTORE_BASE64": secret_base64,
                "HAKO_KEYSTORE_PASSWORD": secret_password,
                "HAKO_KEY_ALIAS": secret_alias,
                "HAKO_KEY_PASSWORD": secret_password,
                "HAKO_EXPECTED_CERT_SHA256": EXPECTED,
            }
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("HAKO_KEYSTORE_BASE64", result.stderr)
        combined = result.stdout + result.stderr
        for value in (secret_password, secret_alias, secret_base64):
            self.assertNotIn(value, combined)
        self.assertFalse((ROOT / "build" / "app" / "outputs" / "flutter-apk").exists())

    def test_script_never_enables_xtrace_or_passes_private_api_credentials(self):
        source = BUILD_SCRIPT.read_text(encoding="utf-8")
        self.assertNotIn("set -x", source)
        self.assertNotIn("set -o xtrace", source)
        self.assertNotIn("--dart-define=DEVIANTART", source)
        self.assertNotIn("DEVIANTART_CLIENT_ID=", source)
        self.assertNotIn("DEVIANTART_CLIENT_SECRET=", source)
        self.assertIn("unset DEVIANTART_CLIENT_ID DEVIANTART_CLIENT_SECRET", source)
        self.assertIn('make apk HAKO_BUILD_FLAGS="--dart-define=HAKO_CHANNEL=release"', source)


if __name__ == "__main__":
    unittest.main()
