#!/usr/bin/env python3
"""Fail-closed guards for Hako's manual Android release workflow.

This module only talks to the GitHub API when invoked with a token from the
release workflow environment. It never prints tokens or secret values.
"""

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Callable, Dict, List, Optional, Tuple


class GuardError(Exception):
    pass


TAG_RE = re.compile(
    r"^android-v[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?$"
)
SHA_RE = re.compile(r"^[0-9a-f]{40}$")
FINGERPRINT_RE = re.compile(r"^[0-9a-f]{64}$")
REPOSITORY_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")

SOURCE_REF = "refs/heads/main"
RELEASE_ENVIRONMENT = "android-release"


def normalize_fingerprint(value: str) -> str:
    normalized = re.sub(r"[\s:]", "", value.strip().lower())
    if not FINGERPRINT_RE.fullmatch(normalized):
        raise GuardError("expected certificate SHA-256 must be 64 hex characters")
    return normalized


def validate_dispatch(
    event_name: str,
    source_ref: str,
    tag: str,
    tag_sha: str,
    confirm: str,
) -> Tuple[str, str]:
    if event_name != "workflow_dispatch":
        raise GuardError("release must be dispatched manually")
    if source_ref != SOURCE_REF:
        raise GuardError("release workflow must run from refs/heads/main")
    if not TAG_RE.fullmatch(tag or ""):
        raise GuardError("tag must match android-vMAJOR.MINOR.PATCH[-prerelease]")
    if not SHA_RE.fullmatch(tag_sha or ""):
        raise GuardError("tag_sha must be a lowercase 40-character commit SHA")
    if confirm != "RELEASE %s %s" % (tag, tag_sha):
        raise GuardError("confirmation phrase must be exactly RELEASE <tag> <sha>")
    return tag, tag_sha


def validate_tag_push(event_name: str, ref_type: str, source_ref: str, tag: str) -> str:
    if event_name != "push" or ref_type != "tag":
        raise GuardError("tag build must be triggered by a tag push")
    if source_ref != "refs/tags/" + (tag or ""):
        raise GuardError("tag push ref does not match tag name")
    if not TAG_RE.fullmatch(tag or ""):
        raise GuardError("tag must match android-vMAJOR.MINOR.PATCH[-prerelease]")
    return tag


def validate_environment_payload(
    payload: Dict[str, Any], expected_name: str = RELEASE_ENVIRONMENT
) -> str:
    if not isinstance(payload, dict):
        raise GuardError("environment response is not an object")
    name = payload.get("name")
    if not isinstance(name, str) or name.lower() != expected_name.lower():
        raise GuardError("unexpected environment name")

    rules = payload.get("protection_rules")
    reviewers_found = False
    if isinstance(rules, list):
        for rule in rules:
            if not isinstance(rule, dict):
                continue
            if rule.get("type") == "required_reviewers":
                reviewers = rule.get("reviewers")
                if isinstance(reviewers, list) and len(reviewers) > 0:
                    reviewers_found = True
    if not reviewers_found:
        raise GuardError(
            "environment %s has no required reviewers protection" % expected_name
        )

    policy = payload.get("deployment_branch_policy")
    if not isinstance(policy, dict):
        raise GuardError("environment deployment branch policy is not restricted")
    protected = policy.get("protected_branches") is True
    custom = policy.get("custom_branch_policies") is True
    if protected and not custom:
        return "protected"
    if custom and not protected:
        return "custom"
    raise GuardError("environment deployment branch policy is not restricted")


def validate_branch_policies_payload(payload: Dict[str, Any]) -> None:
    if not isinstance(payload, dict):
        raise GuardError("deployment branch policy response is not an object")
    policies = payload.get("branch_policies")
    if not isinstance(policies, list):
        raise GuardError("deployment branch policy list is missing")
    for policy in policies:
        if not isinstance(policy, dict):
            continue
        name = policy.get("name")
        policy_type = policy.get("type", "branch")
        if name in ("main", "refs/heads/main") and policy_type == "branch":
            return
    raise GuardError("environment deployment branch policy must allow main")


def resolve_tag_commit(
    tag: str, repository: str, fetch_json: Callable[[str], Dict[str, Any]]
) -> str:
    encoded = urllib.parse.quote(tag, safe="")
    ref = fetch_json(
        "/repos/%s/git/ref/tags/%s" % (repository, encoded)
    )
    if not isinstance(ref, dict):
        raise GuardError("tag reference response is not an object")
    expected_ref = "refs/tags/" + tag
    if ref.get("ref") not in (None, expected_ref):
        raise GuardError("unexpected tag reference returned by GitHub")
    obj = ref.get("object")
    for _ in range(5):
        if not isinstance(obj, dict):
            raise GuardError("tag reference has no object")
        sha = obj.get("sha")
        obj_type = obj.get("type")
        if not isinstance(sha, str) or not SHA_RE.fullmatch(sha):
            raise GuardError("tag object SHA is invalid")
        if obj_type == "commit":
            return sha
        if obj_type == "tag":
            annotated = fetch_json("/repos/%s/git/tags/%s" % (repository, sha))
            if not isinstance(annotated, dict):
                raise GuardError("annotated tag response is not an object")
            obj = annotated.get("object")
            continue
        raise GuardError("tag does not resolve to a commit")
    raise GuardError("annotated tag nesting is too deep")


def github_request_json(url: str, token: str, timeout: int = 20) -> Dict[str, Any]:
    if not token:
        raise GuardError("GITHUB_TOKEN is required")
    request = urllib.request.Request(
        url,
        headers={
            "Authorization": "Bearer " + token,
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "hako-release-guard",
        },
        method="GET",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            status = response.getcode()
            body = response.read()
    except urllib.error.HTTPError as exc:
        raise GuardError("GitHub API request failed with HTTP %d" % exc.code)
    except (urllib.error.URLError, OSError):
        raise GuardError("GitHub API request failed")
    if status != 200:
        raise GuardError("GitHub API request failed with HTTP %d" % status)
    try:
        decoded = json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        raise GuardError("GitHub API returned invalid JSON")
    if not isinstance(decoded, dict):
        raise GuardError("GitHub API returned unexpected JSON")
    return decoded


def _api_context() -> Tuple[str, str, str]:
    token = os.environ.get("GITHUB_TOKEN", "")
    if not token:
        raise GuardError("GITHUB_TOKEN is required")
    repository = os.environ.get("GITHUB_REPOSITORY", "")
    if not REPOSITORY_RE.fullmatch(repository):
        raise GuardError("GITHUB_REPOSITORY is invalid")
    api_url = os.environ.get("GITHUB_API_URL", "https://api.github.com").rstrip("/")
    if not api_url:
        raise GuardError("GITHUB_API_URL is invalid")
    return token, repository, api_url


def check_environment(token: str, repository: str, api_url: str) -> None:
    def fetch(path: str) -> Dict[str, Any]:
        return github_request_json(api_url + path, token)

    env_path = "/repos/%s/environments/%s" % (
        repository,
        urllib.parse.quote(RELEASE_ENVIRONMENT, safe=""),
    )
    payload = fetch(env_path)
    branch_mode = validate_environment_payload(payload, RELEASE_ENVIRONMENT)
    if branch_mode == "custom":
        policies = fetch(env_path + "/deployment-branch-policies")
        validate_branch_policies_payload(policies)


def run_preflight() -> None:
    tag, tag_sha = validate_dispatch(
        os.environ.get("EVENT_NAME", ""),
        os.environ.get("SOURCE_REF", ""),
        os.environ.get("INPUT_TAG", ""),
        os.environ.get("INPUT_TAG_SHA", ""),
        os.environ.get("INPUT_CONFIRM", ""),
    )
    environment = os.environ.get("RELEASE_ENVIRONMENT", RELEASE_ENVIRONMENT)
    if environment != RELEASE_ENVIRONMENT:
        raise GuardError("release environment must be " + RELEASE_ENVIRONMENT)
    token, repository, api_url = _api_context()
    check_environment(token, repository, api_url)

    def fetch(path: str) -> Dict[str, Any]:
        return github_request_json(api_url + path, token)

    resolved = resolve_tag_commit(tag, repository, fetch)
    if resolved != tag_sha:
        raise GuardError("tag does not resolve to the approved commit SHA")

    output_path = os.environ.get("GITHUB_OUTPUT")
    if output_path:
        with open(output_path, "a", encoding="utf-8") as handle:
            handle.write("tag=%s\ntag_sha=%s\n" % (tag, tag_sha))
    print("release preflight: OK (tag=%s sha=%s)" % (tag, tag_sha))


def run_check_environment() -> None:
    token, repository, api_url = _api_context()
    check_environment(token, repository, api_url)
    print("release environment: OK (%s protected)" % RELEASE_ENVIRONMENT)


def run_check_tag_push() -> None:
    tag = validate_tag_push(
        os.environ.get("EVENT_NAME", ""),
        os.environ.get("REF_TYPE", ""),
        os.environ.get("SOURCE_REF", ""),
        os.environ.get("REF_NAME", ""),
    )
    print("android tag: OK (%s)" % tag)


def verify_signer_output(text: str, expected: str) -> str:
    expected_normalized = normalize_fingerprint(expected)
    if not text or not text.strip():
        raise GuardError("apksigner output is empty")
    if "DOES NOT VERIFY" in text.upper():
        raise GuardError("apk signature does not verify")

    digest_lines = re.findall(
        r"^\s*Signer #(\d+) certificate SHA-256 digest:\s*([0-9A-Fa-f:]+)\s*$",
        text,
        flags=re.MULTILINE,
    )
    if len(digest_lines) != 1 or digest_lines[0][0] != "1":
        raise GuardError("apk must have exactly one signer certificate")
    digest = normalize_fingerprint(digest_lines[0][1])

    dn_lines = re.findall(
        r"^\s*Signer #\d+ certificate DN:\s*(.*)$", text, flags=re.MULTILINE
    )
    for dn in dn_lines:
        if "android debug" in dn.lower():
            raise GuardError("debug signing certificate is not allowed")
    if not dn_lines:
        raise GuardError("apk signer certificate DN is missing")
    if digest != expected_normalized:
        raise GuardError("apk signer certificate fingerprint does not match expected")
    return digest


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Hako Android release guards")
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("preflight")
    subparsers.add_parser("check-environment")
    subparsers.add_parser("check-tag-push")
    signer = subparsers.add_parser("verify-signer")
    signer.add_argument("--expected", required=True)
    fingerprint = subparsers.add_parser("normalize-fingerprint")
    fingerprint.add_argument("value")
    args = parser.parse_args(argv)

    try:
        if args.command == "preflight":
            run_preflight()
        elif args.command == "check-environment":
            run_check_environment()
        elif args.command == "check-tag-push":
            run_check_tag_push()
        elif args.command == "verify-signer":
            verify_signer_output(sys.stdin.read(), args.expected)
            print("apk signer: OK")
        elif args.command == "normalize-fingerprint":
            print(normalize_fingerprint(args.value))
        return 0
    except GuardError as exc:
        print("release guard: %s" % exc, file=sys.stderr)
        return 1
    except Exception:
        print("release guard: unexpected failure", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
