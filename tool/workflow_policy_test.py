#!/usr/bin/env python3
"""Static policy checks for Hako GitHub Actions workflows."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"
PINNED_USE = re.compile(r"uses:\s+[^@\s]+@[0-9a-f]{40}(?:\s+#.*)?$")


def read(name: str) -> str:
    return (WORKFLOWS / name).read_text(encoding="utf-8")


class WorkflowPolicyTest(unittest.TestCase):
    def test_all_actions_are_pinned_to_commit_shas_and_no_privileged_triggers(self):
        files = sorted(WORKFLOWS.glob("*.yml"))
        self.assertEqual(
            {path.name for path in files},
            {"ci.yml", "android-tag-build.yml", "android-release.yml"},
        )
        for path in files:
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("pull_request_target", text)
            self.assertNotIn("workflow_run", text)
            self.assertNotIn("write-all", text)
            for line in text.splitlines():
                stripped = line.strip()
                if stripped.startswith("uses:"):
                    self.assertRegex(
                        stripped,
                        PINNED_USE,
                        "unpinned action in %s: %s" % (path.name, stripped),
                    )

    def test_ci_supports_fork_pr_read_only_without_secrets(self):
        text = read("ci.yml")
        self.assertIn("  pull_request:", text)
        self.assertIn("permissions:\n  contents: read", text)
        self.assertIn("persist-credentials: false", text)
        self.assertNotIn("head.repo.full_name", text)
        self.assertNotIn("secrets.", text)
        self.assertNotIn("pull_request_target", text)
        self.assertIn("python3 tool/secret_scan.py --tree HEAD", text)
        self.assertIn("flutter --suppress-analytics pub get --enforce-lockfile", text)
        self.assertIn("flutter analyze --no-pub --fatal-infos", text)
        self.assertIn("flutter test --no-pub", text)
        self.assertIn("make -n apk", text)
        self.assertIn("--branch 3.50.1", text)
        self.assertIn("ae9b586f34a8443573f82ef57c3bf914a908cbf7", text)
        self.assertIn(
            "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1", text
        )
        self.assertIn(
            "actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02",
            text,
        )
        self.assertIn("path: test/**/failures/*.png", text)
        self.assertIn("retention-days: 3", text)

    def test_android_tag_build_has_no_publish_or_artifact_upload(self):
        text = read("android-tag-build.yml")
        self.assertIn("'android-v*'", text)
        self.assertIn("permissions:\n  contents: read", text)
        self.assertNotIn("workflow_dispatch", text)
        self.assertNotIn("pull_request", text)
        self.assertNotIn("upload-artifact", text)
        self.assertNotIn("gh release", text)
        self.assertNotIn("secrets.GITHUB_TOKEN", text)
        self.assertIn("persist-credentials: false", text)
        self.assertIn("python3 tool/android_release.py check-tag-push", text)
        self.assertIn("bash tool/build_signed_apks.sh", text)
        self.assertIn("HAKO_EXPECTED_CERT_SHA256: ${{ vars.HAKO_ANDROID_CERT_SHA256 }}", text)
        self.assertNotIn("DEVIANTART", text)

    def test_manual_release_is_dispatch_only_and_gated(self):
        text = read("android-release.yml")
        self.assertIn("  workflow_dispatch:", text)
        self.assertNotIn("\n  push:", text)
        self.assertNotIn("\n  pull_request:", text)
        self.assertIn("environment: android-release", text)
        self.assertIn("if: github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main'", text)
        self.assertIn("python3 tool/android_release.py preflight", text)
        self.assertIn("python3 tool/android_release.py check-environment", text)
        self.assertIn("bash tool/build_signed_apks.sh", text)
        self.assertIn("gh release create", text)
        self.assertIn("--draft", text)
        self.assertIn("gh release edit", text)
        self.assertNotIn("upload-artifact", text)
        self.assertNotIn("DEVIANTART", text)
        self.assertIn("INPUT_CONFIRM: ${{ inputs.confirm }}", text)
        self.assertIn("INPUT_TAG_SHA: ${{ inputs.tag_sha }}", text)
        self.assertIn("persist-credentials: false", text)


if __name__ == "__main__":
    unittest.main()
