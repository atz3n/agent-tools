#!/usr/bin/env python3
"""Configuration, logging, and initialization for the tasks server."""

from __future__ import annotations

import logging
import os
import sys
import time

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

PORT = int(os.environ.get("PORT") or "8088")
TASKS_DIR = os.environ.get("TASKS_DIR", "/data/tasks/")
BIND_HOST = os.environ.get("BIND_HOST", "0.0.0.0")

ADMIN_TOKEN = os.environ.get("ADMIN_TOKEN", "").strip()

TOKEN_ENC_KEY = os.environ.get("TOKEN_ENC_KEY", "").strip()

TOKENS_FILE = os.environ.get("TOKENS_FILE", "").strip() or "/data/auth/tokens.json"

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

logger = logging.getLogger("tasks-server")
logger.setLevel(logging.INFO)
_handler = logging.StreamHandler(sys.stderr)
_formatter = logging.Formatter("[proxy] %(asctime)s %(message)s", datefmt="%Y-%m-%dT%H:%M:%SZ")
_formatter.converter = time.gmtime
_handler.setFormatter(_formatter)
logger.addHandler(_handler)


# ---------------------------------------------------------------------------
# Initialization
# ---------------------------------------------------------------------------


def init_tasks_dir(tasks_dir: str | None = None) -> None:
    """Create TASKS_DIR and .counter.json if they don't exist."""
    import json

    target = tasks_dir or TASKS_DIR
    os.makedirs(target, exist_ok=True)

    counter_path = os.path.join(target, ".counter.json")
    if not os.path.exists(counter_path):
        with open(counter_path, "w") as f:
            json.dump({"next_id": 1}, f)


def log_auth_state() -> None:
    """Announce the auth mode and the active seal key source at startup (AC-14)."""
    if ADMIN_TOKEN:
        logger.info("auth enabled — agent tokens loaded from %s", TOKENS_FILE)
        if TOKEN_ENC_KEY:
            logger.info("token sealing: TOKEN_ENC_KEY")
        else:
            logger.info("token sealing: derived from ADMIN_TOKEN (set TOKEN_ENC_KEY to keep "
                        "tokens recoverable across admin-secret rotation)")
    else:
        logger.warning(
            "AUTH DISABLED — no credentials enforced; "
            "set ADMIN_TOKEN before any non-loopback exposure"
        )
