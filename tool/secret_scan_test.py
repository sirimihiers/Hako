#!/usr/bin/env python3
"""Secret scanner self-tests using only fictional, runtime-built tokens."""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import secret_scan  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
SCANNER = Path(__file__).resolve().with_name("secret_scan.py")
HOOK = ROOT / ".githooks" / "pre-commit"

FAKE_AWS = "AKIA" + "IOSFODNN7EXAMPLE"
FAKE_GITHUB = "ghp_" + "A" * 36
FAKE_FINE_GRAINED = "github_pat_" + "B" * 30
FAKE_GOOGLE = "AIza" + "C" * 35
FAKE_SLACK = "xoxb-" + "1234567890-abcdefghij"
FAKE_STRIPE = "sk_live_" + "D" * 24
FAKE_OPENAI = "sk-" + "proj-" + "E" * 24
FAKE_ANTHROPIC = "sk-ant-" + "F" * 24
FAKE_NPM = "npm_" + "G" * 36
FAKE_PYPI = "pypi-" + "H" * 24
FAKE_SENDGRID = "SG." + "I" * 20 + "." + "J" * 20
FAKE_TELEGRAM = "1234567890:" + "K" * 35
FAKE_PEM = (
    "-----BEGIN "
    + "RSA PRIVATE KEY-----\n"
    + "MIIBfake\n"
    + "-----END "
    + "RSA PRIVATE KEY-----\n"
)
FAKE_DEVIANTART = "DEVIANTART_CLIENT_SECRET=" + "L" * 16
FAKE_GENERIC = 'client_secret = "' + "M1n2O3p4Q5r6S7t8U9v0W1x2" + '"'


class SecretScanTest(unittest.TestCase):
    def make_repo(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        repo = Path(temp.name)
        self.git(repo, "init", "-q")
        self.git(repo, "config", "user.email", "fixture@example.invalid")
        self.git(repo, "config", "user.name", "Fixture")
        self.git(repo, "config", "commit.gpgsign", "false")
        return repo

    def git(self, repo, *args):
        return subprocess.run(
            ["git"] + list(args),
            cwd=str(repo),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=True,
        )

    def write(self, repo, relative, content):
        target = repo / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(content, bytes):
            target.write_bytes(content)
        else:
            target.write_text(content, encoding="utf-8")

    def run_scan(self, repo, *args):
        return subprocess.run(
            [sys.executable, str(SCANNER)] + list(args),
            cwd=str(repo),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            universal_newlines=True,
            check=False,
        )

    def assert_blocked(self, repo, secret_value, expected_rule):
        result = self.run_scan(repo, "--staged")
        self.assertEqual(result.returncode, 1, result.stderr)
        combined = result.stdout + result.stderr
        self.assertIn(expected_rule, combined)
        self.assertNotIn(secret_value.split("\n")[0], combined)
        self.assertNotIn("BEGIN", combined)

    def test_fictional_provider_tokens_are_blocked_without_printing(self):
        cases = [
            (FAKE_AWS, "aws_access_key_id"),
            (FAKE_GITHUB, "github_token"),
            (FAKE_FINE_GRAINED, "github_fine_grained_token"),
            (FAKE_GOOGLE, "google_api_key"),
            (FAKE_SLACK, "slack_token"),
            (FAKE_STRIPE, "stripe_secret_key"),
            (FAKE_OPENAI, "openai_api_key"),
            (FAKE_ANTHROPIC, "anthropic_api_key"),
            (FAKE_NPM, "npm_token"),
            (FAKE_PYPI, "pypi_token"),
            (FAKE_SENDGRID, "sendgrid_api_key"),
            (FAKE_TELEGRAM, "telegram_bot_token"),
            (FAKE_DEVIANTART, "deviantart_client_secret"),
            (FAKE_GENERIC, "generic_secret_assignment"),
        ]
        for token, rule in cases:
            with self.subTest(rule=rule):
                repo = self.make_repo()
                self.write(repo, "fixture.txt", "value: " + token + "\n")
                self.git(repo, "add", "fixture.txt")
                self.assert_blocked(repo, token, rule)

    def test_fictional_private_key_block_is_blocked_without_printing(self):
        repo = self.make_repo()
        self.write(repo, "fixture.pem", FAKE_PEM)
        self.git(repo, "add", "fixture.pem")
        result = self.run_scan(repo, "--staged")
        self.assertEqual(result.returncode, 1)
        combined = result.stdout + result.stderr
        self.assertIn("private_key_block", combined)
        self.assertNotIn("PRIVATE KEY", combined)
        self.assertNotIn("MIIBfake", combined)

    def test_clean_placeholders_and_public_keys_pass(self):
        repo = self.make_repo()
        self.write(
            repo,
            "fixture.txt",
            "\n".join(
                [
                    "aws_key = " + "AKIA" + "SHORT",
                    "api_key = '<REDACTED>'",
                    "password = 'example-placeholder-value'",
                    "-----BEGIN " + "PUBLIC KEY-----",
                    "-----END " + "PUBLIC KEY-----",
                ]
            )
            + "\n",
        )
        self.git(repo, "add", "fixture.txt")
        result = self.run_scan(repo, "--staged")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("OK", result.stdout)

    def test_sensitive_filenames_are_blocked_but_examples_pass(self):
        cases = [
            "android/key.properties",
            ".env",
            ".env.local",
            "certs/release.jks",
            "certs/upload.p12",
            "certs/key.p8",
            "certs/profile.mobileprovision",
            "ssh/id_ed25519",
        ]
        for path in cases:
            with self.subTest(path=path):
                repo = self.make_repo()
                self.write(repo, path, "not a token\n")
                self.git(repo, "add", path)
                result = self.run_scan(repo, "--staged")
                self.assertEqual(result.returncode, 1, result.stderr)

        repo = self.make_repo()
        self.write(repo, ".env.example", "HAKO_KEYSTORE_PATH=/path/to/example\n")
        self.write(repo, "docs/example.txt", "no secrets here\n")
        self.git(repo, "add", ".")
        result = self.run_scan(repo, "--staged")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_staged_mode_ignores_unstaged_and_untracked_files(self):
        repo = self.make_repo()
        self.write(repo, "clean.txt", "clean\n")
        self.git(repo, "add", "clean.txt")
        self.write(repo, "clean.txt", "clean\n" + FAKE_AWS + "\n")
        self.write(repo, "untracked.txt", FAKE_GITHUB + "\n")
        result = self.run_scan(repo, "--staged")
        self.assertEqual(result.returncode, 0, result.stderr)

        self.git(repo, "add", "clean.txt")
        result = self.run_scan(repo, "--staged")
        self.assertEqual(result.returncode, 1)
        combined = result.stdout + result.stderr
        self.assertIn("aws_access_key_id", combined)
        self.assertNotIn(FAKE_AWS, combined)
        self.assertNotIn(FAKE_GITHUB, combined)

    def test_tree_mode_scans_only_committed_snapshot(self):
        repo = self.make_repo()
        self.write(repo, "clean.txt", "clean\n")
        self.git(repo, "add", "clean.txt")
        self.git(repo, "commit", "-q", "-m", "clean")
        self.write(repo, "clean.txt", "clean\n" + FAKE_AWS + "\n")
        result = self.run_scan(repo, "--tree", "HEAD")
        self.assertEqual(result.returncode, 0, result.stderr)

        self.git(repo, "add", "clean.txt")
        self.git(repo, "commit", "-q", "-m", "add fixture")
        result = self.run_scan(repo, "--tree", "HEAD")
        self.assertEqual(result.returncode, 1)
        combined = result.stdout + result.stderr
        self.assertIn("aws_access_key_id", combined)
        self.assertNotIn(FAKE_AWS, combined)

    def test_pre_commit_hook_blocks_staged_secret_and_allows_clean_commit(self):
        repo = self.make_repo()
        (repo / ".githooks").mkdir()
        (repo / "tool").mkdir()
        shutil.copy2(str(HOOK), str(repo / ".githooks" / "pre-commit"))
        shutil.copy2(str(SCANNER), str(repo / "tool" / "secret_scan.py"))
        os.chmod(str(repo / ".githooks" / "pre-commit"), 0o755)
        self.git(repo, "config", "core.hooksPath", ".githooks")

        self.write(repo, "clean.txt", "clean\n")
        self.git(repo, "add", "clean.txt")
        self.git(repo, "commit", "-q", "-m", "clean commit")

        self.write(repo, "secret.txt", FAKE_AWS + "\n")
        self.git(repo, "add", "secret.txt")
        failed = subprocess.run(
            ["git", "commit", "-q", "-m", "blocked commit"],
            cwd=str(repo),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            universal_newlines=True,
            check=False,
        )
        self.assertNotEqual(failed.returncode, 0)
        combined = failed.stdout + failed.stderr
        self.assertNotIn(FAKE_AWS, combined)

    def test_scanner_source_has_no_network_or_value_logging(self):
        source = SCANNER.read_text(encoding="utf-8")
        for module in ("urllib", "socket", "http.client", "requests", "ftplib"):
            self.assertNotIn(module, source)
        self.assertNotIn("match.group(0))", source)
        self.assertNotIn("print(match", source)


if __name__ == "__main__":
    unittest.main()
