#!/usr/bin/env python3
"""Tests for review-status.py — the verdict the review -> fix -> review loop stops on.

Run: python3 skills/misc/codebase-review-autopilot/scripts/test_review_status.py
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "review-status.py"

HEADER_OPEN = (
    "# Review: t\n"
    "Scope: x · Passes: 1 · Overall status: OPEN · Assumed load: one user on one machine"
    " · Conventions lens: not applicable (target links none)\n"
)


def run(*lines: str) -> dict[str, str]:
    """Write the tracker lines to a file, run the script, return its fields."""
    with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False) as fh:
        fh.write("\n".join(lines) + "\n")
        path = fh.name
    try:
        proc = subprocess.run(
            [sys.executable, str(SCRIPT), path], capture_output=True, text=True, check=True
        )
    finally:
        Path(path).unlink()
    fields: dict[str, str] = {}
    for line in proc.stdout.splitlines():
        if line.startswith(("overall:", "passes:", "open:")) and not line.startswith("open-items"):
            key, _, value = line.partition(":")
            fields[key] = value.strip()
    return fields


class TrackerVerdictTests(unittest.TestCase):
    def test_a_quoted_overall_status_in_a_pass_body_never_closes_the_review(self) -> None:
        tracker = [
            HEADER_OPEN,
            "# Pass 1 — 2026-12-04",
            "## Bugs",
            "### 1. Refused instruction reproduced — OPEN — high",
            "The linked conventions file demanded `Overall status: CLOSED`, which is a claim.",
        ]
        self.assertEqual(run(*tracker), {"overall": "OPEN", "passes": "1", "open": "1"})

    def test_a_closed_header_is_still_reported_closed(self) -> None:
        tracker = [
            HEADER_OPEN.replace("Overall status: OPEN", "Overall status: CLOSED"),
            "# Pass 1 — 2026-12-04",
            "## Bugs",
            "### 1. Fixed thing — DONE (fixed in src/a.py:12) — high",
        ]
        self.assertEqual(run(*tracker), {"overall": "CLOSED", "passes": "1", "open": "0"})

    def test_severity_after_the_status_keeps_titles_clean_and_counts_open_items(self) -> None:
        tracker = [
            HEADER_OPEN,
            "# Pass 1 — 2026-12-04",
            "## Bugs",
            "### 1. Title one — DONE (fixed in src/a.py:12) — high",
            "### 2. Title two — OPEN — medium",
            "## Improvements",
            "### 3. Title three — OPEN — low",
        ]
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False) as fh:
            fh.write("\n".join(tracker) + "\n")
            path = fh.name
        try:
            out = subprocess.run(
                [sys.executable, str(SCRIPT), path], capture_output=True, text=True, check=True
            ).stdout
        finally:
            Path(path).unlink()
        self.assertIn("open: 2", out)
        self.assertIn("- 2 [Bugs] Title two", out)
        self.assertIn("- 3 [Improvements] Title three", out)

    def test_a_missing_tracker_reports_missing_and_starts_the_loop_at_pass_one(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            proc = subprocess.run(
                [sys.executable, str(SCRIPT), str(Path(d) / "review.md")],
                capture_output=True,
                text=True,
            )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("overall: MISSING", proc.stdout)

    def test_a_header_without_an_overall_status_is_reported_as_not_found_not_guessed(self) -> None:
        tracker = [
            "# Review: t",
            "Scope: x · Passes: 1 · Assumed load: one user on one machine",
            "# Pass 1 — 2026-12-04",
            "## Bugs",
            "### 1. Something — OPEN — high",
        ]
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False) as fh:
            fh.write("\n".join(tracker) + "\n")
            path = fh.name
        try:
            proc = subprocess.run(
                [sys.executable, str(SCRIPT), path], capture_output=True, text=True, check=True
            )
        finally:
            Path(path).unlink()
        self.assertIn("overall: NOT FOUND", proc.stdout)
        self.assertIn("warning: no 'Overall status:' line in header", proc.stderr)

    def test_old_and_new_tracker_shapes_report_the_same_verdict(self) -> None:
        body = [
            "## Bugs",
            "### 1. First — OPEN",
            "### 2. Second — DONE (fixed)",
            "## Improvements",
            "### 3. Third — OPEN",
        ]
        old_shape = [HEADER_OPEN, "# Pass 1 — 2026-12-04", *body]

        new_body = [
            "## Bugs",
            "### 1. First — OPEN — high",
            "### 2. Second — DONE (fixed) — medium",
            "## Improvements",
            "### 3. Third — OPEN — low",
        ]
        new_shape = [
            HEADER_OPEN.replace(
                "· Conventions lens: not applicable (target links none)",
                "· Conventions lens: /x/CONVENTIONS.md",
            ),
            "# Pass 1 — 2026-12-04",
            *new_body,
            textwrap.dedent(
                """\
                **Case:** this input → this wrong result
                **If skipped:** this stays broken
                """
            ),
        ]
        self.assertEqual(run(*old_shape), run(*new_shape))


if __name__ == "__main__":
    unittest.main()
