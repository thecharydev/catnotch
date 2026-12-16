#!/usr/bin/env python3
"""Filters website, CI, chore, and docs PRs out of GitHub's generated release notes."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys

SKIPPED_TYPES = {"chore", "docs", "ci"}
SKIPPED_SCOPES = {"website"}
SKIPPED_PATH_PREFIXES = ("website/", ".github/")

BULLET_RE = re.compile(r"^([*-])\s+(.*)$")
PREFIX_RE = re.compile(r"^([a-z]+)(?:\(([^)]*)\))?!?: ")
PR_URL_RE = re.compile(r" in (https://github\.com/[^/\s]+/[^/\s]+/pull/(\d+))$")


def is_skipped_prefix(text: str) -> bool:
    match = PREFIX_RE.match(text)
    if not match:
        return False
    commit_type = match.group(1)
    if commit_type in SKIPPED_TYPES:
        return True
    raw_scope = match.group(2)
    if raw_scope is None:
        return False
    scopes = [s.strip().lower() for s in raw_scope.split(",") if s.strip()]
    return bool(scopes) and all(scope in SKIPPED_SCOPES for scope in scopes)


def pr_files_are_non_app(repo: str, pr_number: str) -> bool:
    """Returns True when every file touched by the PR is under website/ or .github/."""
    try:
        out = subprocess.check_output(
            ["gh", "api", f"repos/{repo}/pulls/{pr_number}/files", "--paginate", "--jq", ".[].filename"],
            text=True,
            stderr=subprocess.DEVNULL,
        )
    except (OSError, subprocess.CalledProcessError):
        return False
    files = [line.strip() for line in out.splitlines() if line.strip()]
    return bool(files) and all(f.startswith(SKIPPED_PATH_PREFIXES) for f in files)


def filter_notes(body: str, repo: str | None = None) -> str:
    lines = body.splitlines()
    dropped_pr_urls: set[str] = set()
    kept_lines: list[str] = []

    for line in lines:
        stripped = line.strip()
        bullet = BULLET_RE.match(stripped)
        if not bullet:
            kept_lines.append(line)
            continue

        content = bullet.group(2)
        pr_match = PR_URL_RE.search(content)
        pr_url = pr_match.group(1) if pr_match else None
        pr_number = pr_match.group(2) if pr_match else None

        if content.startswith("@"):
            if pr_url and pr_url in dropped_pr_urls:
                continue
            kept_lines.append(line)
            continue

        if is_skipped_prefix(content) or (repo and pr_number and pr_files_are_non_app(repo, pr_number)):
            if pr_url:
                dropped_pr_urls.add(pr_url)
            continue

        kept_lines.append(line)

    # Drop section headings (e.g. "## What's Changed", "## New Contributors") left with no bullets.
    result: list[str] = []
    i = 0
    while i < len(kept_lines):
        line = kept_lines[i]
        if line.startswith("## "):
            j = i + 1
            while j < len(kept_lines) and not kept_lines[j].strip():
                j += 1
            if j < len(kept_lines) and BULLET_RE.match(kept_lines[j].strip()):
                result.append(line)
            else:
                i = j
                continue
        else:
            if line.strip() or (result and result[-1].strip()):
                result.append(line)
        i += 1

    while result and not result[-1].strip():
        result.pop()
    return ("\n".join(result) + "\n") if result else ""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", help="GitHub owner/repo to check PR changed files via gh api.")
    args = parser.parse_args()
    sys.stdout.write(filter_notes(sys.stdin.read(), repo=args.repo))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
