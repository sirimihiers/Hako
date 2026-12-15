#!/usr/bin/env python3
"""Local and CI secret scanner for Hako.

Scans only Git snapshots (the staged index with --staged, or a commit tree
with --tree REV). It never reads untracked or unstaged working-tree files,
never uses the network, and never prints matched values.
"""

import argparse
import os
import re
import subprocess
import sys
from typing import Iterator, List, NamedTuple, Optional, Pattern, Tuple


class Finding(NamedTuple):
    path: str
    line: int
    rule: str


FILENAME_RULES: List[Tuple[str, Pattern[str]]] = [
    ("android_signing_properties", re.compile(r"(?:^|/)key\.properties$")),
    (
        "dotenv_file",
        re.compile(r"(?:^|/)\.env(?:\.(?!example$|sample$|template$).+)?$"),
    ),
    (
        "key_material_file",
        re.compile(
            r"\.(?:jks|keystore|p12|pfx|p8|mobileprovision|provisionprofile|ppk)$",
            re.IGNORECASE,
        ),
    ),
    (
        "ssh_private_key_file",
        re.compile(r"(?:^|/)id_(?:rsa|dsa|ecdsa|ed25519)$"),
    ),
]

CONTENT_RULES: List[Tuple[str, Pattern[bytes]]] = [
    (
        "private_key_block",
        re.compile(rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY(?: BLOCK)?-----"),
    ),
    (
        "github_token",
        re.compile(rb"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36}\b"),
    ),
    (
        "github_fine_grained_token",
        re.compile(rb"\bgithub_pat_[A-Za-z0-9_]{20,}\b"),
    ),
    ("aws_access_key_id", re.compile(rb"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
    ("google_api_key", re.compile(rb"AIza[0-9A-Za-z_-]{35}")),
    ("slack_token", re.compile(rb"\bxox[baprs]-[0-9A-Za-z-]{10,}\b")),
    ("stripe_secret_key", re.compile(rb"\b(?:sk|rk)_live_[0-9A-Za-z]{16,}\b")),
    ("anthropic_api_key", re.compile(rb"\bsk-ant-[A-Za-z0-9_-]{20,}\b")),
    (
        "openai_api_key",
        re.compile(rb"\bsk-(?!ant-)(?:proj-|svcacct-|admin-)?[A-Za-z0-9_-]{20,}\b"),
    ),
    ("npm_token", re.compile(rb"\bnpm_[A-Za-z0-9]{36}\b")),
    ("pypi_token", re.compile(rb"\bpypi-[A-Za-z0-9_-]{20,}\b")),
    (
        "sendgrid_api_key",
        re.compile(rb"\bSG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}\b"),
    ),
    ("telegram_bot_token", re.compile(rb"\b[0-9]{8,10}:[A-Za-z0-9_-]{35}\b")),
    (
        "deviantart_client_secret",
        re.compile(
            rb"DEVIANTART_CLIENT_SECRET\s*[:=]\s*[\"']?[A-Za-z0-9_-]{8,}"
        ),
    ),
    (
        "deviantart_client_id",
        re.compile(rb"DEVIANTART_CLIENT_ID\s*[:=]\s*[\"']?[0-9]{4,}"),
    ),
    (
        "generic_secret_assignment",
        re.compile(
            rb"(?i)\b(?:api[_-]?key|api[_-]?secret|client[_-]?secret|"
            rb"access[_-]?token|refresh[_-]?token|private[_-]?key|"
            rb"password|passwd|auth[_-]?token)\b"
            rb"\s*[:=]\s*[\"'][^\"'\s]{16,}[\"']"
        ),
    ),
]

_PLACEHOLDER_MARKERS = (
    b"example",
    b"placeholder",
    b"dummy",
    b"fake",
    b"fixture",
    b"sample",
    b"changeme",
    b"your_",
    b"replace",
    b"redacted",
    b"xxxx",
    b"${{",
)


def _is_placeholder(match: bytes) -> bool:
    lowered = match.lower()
    if any(marker in lowered for marker in _PLACEHOLDER_MARKERS):
        return True
    # A quoted value made of one repeated character is an obvious placeholder.
    quoted = re.search(rb"[\"']([^\"']+)[\"']", match)
    if quoted:
        value = quoted.group(1)
        if len(set(value)) <= 1:
            return True
    return False


def _safe_path(path: str) -> str:
    return path.replace("\n", "\\n").replace("\r", "\\r")


def scan_blob(path: str, data: bytes) -> List[Finding]:
    findings: List[Finding] = []
    safe = _safe_path(path)
    for rule_name, pattern in FILENAME_RULES:
        if pattern.search(path):
            findings.append(Finding(safe, 0, rule_name))

    for rule_name, pattern in CONTENT_RULES:
        for match in pattern.finditer(data):
            if rule_name == "generic_secret_assignment" and _is_placeholder(
                match.group(0)
            ):
                continue
            line = data.count(b"\n", 0, match.start()) + 1
            findings.append(Finding(safe, line, rule_name))

    # Keep one finding per rule and line while preserving deterministic order.
    unique = []
    seen = set()
    for finding in findings:
        key = (finding.path, finding.line, finding.rule)
        if key not in seen:
            seen.add(key)
            unique.append(finding)
    return unique


def _git(args: List[str]) -> bytes:
    completed = subprocess.run(
        ["git", "--no-pager"] + args,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=True,
    )
    return completed.stdout


def iter_staged_files() -> Iterator[Tuple[str, bytes]]:
    raw = _git(
        [
            "diff",
            "--cached",
            "--raw",
            "-z",
            "--no-abbrev",
            "--no-renames",
            "--diff-filter=ACMR",
            "--",
        ]
    )
    parts = raw.split(b"\0")
    if parts and parts[-1] == b"":
        parts.pop()
    if len(parts) % 2 != 0:
        raise ValueError("unexpected git diff output")

    for index in range(0, len(parts), 2):
        meta = parts[index].decode("ascii", "replace")
        path = parts[index + 1]
        if not meta.startswith(":"):
            raise ValueError("unexpected git diff record")
        fields = meta[1:].split()
        if len(fields) < 5:
            raise ValueError("unexpected git diff fields")
        new_mode = fields[1]
        new_sha = fields[3]
        if new_mode == "160000":
            continue
        data = _git(["cat-file", "blob", new_sha])
        yield os.fsdecode(path), data


def iter_tree_files(rev: str) -> Iterator[Tuple[str, bytes]]:
    raw = _git(["ls-tree", "-r", "-z", "--full-tree", rev])
    for record in raw.split(b"\0"):
        if not record:
            continue
        meta, separator, path = record.partition(b"\t")
        if not separator:
            raise ValueError("unexpected git ls-tree record")
        fields = meta.split()
        if len(fields) < 3:
            raise ValueError("unexpected git ls-tree fields")
        mode, object_type, sha = fields[0], fields[1], fields[2]
        if object_type != b"blob" or mode == b"160000":
            continue
        data = _git(["cat-file", "blob", sha.decode("ascii")])
        yield os.fsdecode(path), data


def scan_iter(files: Iterator[Tuple[str, bytes]]) -> Tuple[int, List[Finding]]:
    count = 0
    findings: List[Finding] = []
    for path, data in files:
        count += 1
        findings.extend(scan_blob(path, data))
    return count, findings


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Scan a Git snapshot for secrets without printing values."
    )
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument(
        "--staged",
        action="store_true",
        help="scan only blobs in the staged index (pre-commit hook)",
    )
    source.add_argument(
        "--tree",
        metavar="REV",
        help="scan all blobs in the Git tree at REV (CI committed snapshot)",
    )
    args = parser.parse_args(argv)

    try:
        files = iter_staged_files() if args.staged else iter_tree_files(args.tree)
        count, findings = scan_iter(files)
    except (subprocess.CalledProcessError, ValueError, OSError):
        print("secret scan: git snapshot could not be read", file=sys.stderr)
        return 2

    if findings:
        print(
            "secret scan: blocked %d finding(s); matched values are not printed"
            % len(findings),
            file=sys.stderr,
        )
        for finding in findings:
            location = (
                finding.path
                if finding.line == 0
                else "%s:%d" % (finding.path, finding.line)
            )
            print("%s: %s" % (location, finding.rule), file=sys.stderr)
        return 1

    print("secret scan: OK (%d file(s) checked)" % count)
    return 0


if __name__ == "__main__":
    sys.exit(main())
