#!/usr/bin/env python3
"""Configuration and logging for the LLM inference proxy."""

from __future__ import annotations

import logging
import os
import sys
import time

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

PORT = int(os.environ.get("PORT") or "8089")
BIND_HOST = os.environ.get("BIND_HOST", "0.0.0.0")

OPENROUTER_API_KEY = os.environ.get("OPENROUTER_API_KEY", "").strip()

LLM_PROXY_TOKEN = os.environ.get("LLM_PROXY_TOKEN", "").strip()

MLX_SERVE_URL = (os.environ.get("MLX_SERVE_URL") or "http://host.docker.internal:11234").rstrip("/")

UPSTREAM_TIMEOUT = int(os.environ.get("LLM_UPSTREAM_TIMEOUT") or "600")

ALLOWED_MODELS = frozenset(m.strip() for m in os.environ.get("ALLOWED_MODELS", "").split(",") if m.strip())


# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

logger = logging.getLogger("llm-proxy")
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
    """Warn about degraded configuration.

    A missing OpenRouter key disables only the /openrouter route (the proxy
    still serves credential-free routes such as mlx-serve), so this warns
    rather than exiting.
    """
    if not OPENROUTER_API_KEY:
        print(
            "WARNING: OPENROUTER_API_KEY is not set — the /openrouter route is disabled",
            file=sys.stderr,
        )
