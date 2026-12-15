#!/usr/bin/env python3
"""Endpoint whitelist for the GitHub proxy (PR + issue endpoints)."""

from __future__ import annotations

import re

# ---------------------------------------------------------------------------
# PR endpoint whitelist (compiled regex patterns)
# ---------------------------------------------------------------------------

_PR_PATHS: list[str] = [
    r"^/repos/[^/]+/[^/]+/pulls$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+$",
    r"^/repos/[^/]+/[^/]+/pulls/comments$",
    r"^/repos/[^/]+/[^/]+/pulls/comments/\d+$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/comments$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/comments/\d+/replies$",
    r"^/repos/[^/]+/[^/]+/pulls/comments/\d+/reactions$",
    r"^/repos/[^/]+/[^/]+/pulls/comments/\d+/reactions/\d+$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/reviews$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/reviews/\d+$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/reviews/\d+/comments$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/reviews/\d+/dismissals$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/reviews/\d+/events$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/requested_reviewers$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/commits$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/files$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/merge$",
    r"^/repos/[^/]+/[^/]+/pulls/\d+/update-branch$",
    r"^/repos/[^/]+/[^/]+/commits/[^/]+/pulls$",
    r"^/user$",
]

# ---------------------------------------------------------------------------
# Issue endpoint whitelist
# ---------------------------------------------------------------------------

_ISSUE_PATHS: list[str] = [
    r"^/repos/[^/]+/[^/]+/issues$",
    r"^/repos/[^/]+/[^/]+/issues/\d+$",
    r"^/repos/[^/]+/[^/]+/issues/\d+/comments$",
    r"^/repos/[^/]+/[^/]+/issues/comments$",
    r"^/repos/[^/]+/[^/]+/issues/comments/\d+$",
    r"^/repos/[^/]+/[^/]+/issues/\d+/labels$",
    r"^/repos/[^/]+/[^/]+/issues/\d+/labels/[^/]+$",
    r"^/repos/[^/]+/[^/]+/issues/\d+/assignees$",
    r"^/repos/[^/]+/[^/]+/labels$",
]

ALLOWED_PATHS: list[str] = _PR_PATHS + _ISSUE_PATHS

_ALLOWED_PATTERNS: list[re.Pattern[str]] = [re.compile(p) for p in ALLOWED_PATHS]

# ---------------------------------------------------------------------------
# Path aliases
# ---------------------------------------------------------------------------

_PATH_ALIASES: list[tuple[re.Pattern[str], str]] = [
    (
        re.compile(r"^(?P<prefix>/repos/[^/]+/[^/]+/pulls/\d+)/requested-reviewers$"),
        r"\g<prefix>/requested_reviewers",
    ),
]


def normalize_path(path: str) -> str:
    """Rewrite alias paths to their canonical GitHub route.

    Query parameters are preserved.
    """
    clean_path, sep, query = path.partition("?")
    for pattern, repl in _PATH_ALIASES:
        clean_path = pattern.sub(repl, clean_path)
    return clean_path + (sep + query if sep else "")


def is_allowed_endpoint(path: str) -> bool:
    """Check if path matches any allowed (PR or issue) endpoint pattern.

    Strips query parameters before matching.
    """
    clean_path = path.split("?")[0]
    return any(p.match(clean_path) for p in _ALLOWED_PATTERNS)
