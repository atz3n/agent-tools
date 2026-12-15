#!/usr/bin/env python3
"""Configuration and logging for the Thunderbird proxy."""

from __future__ import annotations

import logging
import os
import sys
import time

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

PORT = int(os.environ.get("PORT") or "8090")
BIND_HOST = os.environ.get("BIND_HOST", "0.0.0.0")

THUNDERBIRD_PROXY_TOKEN = os.environ.get("THUNDERBIRD_PROXY_TOKEN", "").strip()

THUNDERBIRD_ADDON_TOKEN = os.environ.get("THUNDERBIRD_ADDON_TOKEN", "").strip()

THUNDERBIRD_ADDON_SECRET = os.environ.get("THUNDERBIRD_ADDON_SECRET", "").strip()

COMMAND_TIMEOUT = int(os.environ.get("COMMAND_TIMEOUT") or "75")

ATTACHMENT_MAX_BYTES = int(os.environ.get("ATTACHMENT_MAX_BYTES") or "26214400")

ADDON_POLL_WAIT = 30

ADDON_STALE_AFTER = 90

ALLOWED_SENDERS = frozenset(
    s.strip().lower() for s in os.environ.get("ALLOWED_SENDERS", "").split(",") if s.strip()
)


# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

logger = logging.getLogger("thunderbird-proxy")
logger.setLevel(logging.INFO)
logger.handlers.clear()
_handler = logging.StreamHandler(sys.stderr)
_formatter = logging.Formatter("[proxy] %(asctime)s %(message)s", datefmt="%Y-%m-%dT%H:%M:%SZ")
_formatter.converter = time.gmtime
_handler.setFormatter(_formatter)
logger.addHandler(_handler)


# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------


def validate_config() -> None:
    """Exit unless all three mandatory secrets are configured."""
    missing = [
        name
        for name, value in (
            ("THUNDERBIRD_PROXY_TOKEN", THUNDERBIRD_PROXY_TOKEN),
            ("THUNDERBIRD_ADDON_TOKEN", THUNDERBIRD_ADDON_TOKEN),
            ("THUNDERBIRD_ADDON_SECRET", THUNDERBIRD_ADDON_SECRET),
        )
        if not value
    ]
    if missing:
        print(f"ERROR: {', '.join(missing)} not set — all three secrets are mandatory", file=sys.stderr)
        sys.exit(1)
