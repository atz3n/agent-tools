#!/usr/bin/env python3
"""Endpoint whitelist for the tasks server."""

from __future__ import annotations

import re

PathPattern = re.Pattern[str]

ALLOWED_PATHS: list[PathPattern] = [
    re.compile(p)
    for p in [
        r"^/tasks$",
        r"^/tasks/\d+$",
        r"^/projects$",
        r"^/ui$",
        r"^/css/.*$",
        r"^/js/.*$",
    ]
]

ADMIN_PATHS: list[PathPattern] = [
    re.compile(p)
    for p in [
        r"^/admin/tokens$",
        r"^/admin/tokens/[0-9a-f]+$",
        r"^/admin/tokens/[0-9a-f]+/token$",
    ]
]


def is_allowed_endpoint(path: str, auth_enabled: bool = False) -> bool:
    """True when the path is served. The admin face exists only when auth
    is enabled — in open mode its paths are not part of the surface."""
    clean_path = path.split("?")[0]
    if any(p.match(clean_path) for p in ALLOWED_PATHS):
        return True
    return auth_enabled and any(p.match(clean_path) for p in ADMIN_PATHS)
