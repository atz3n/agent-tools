#!/usr/bin/env python3
"""Route table and endpoint whitelist for the LLM proxy.

Each provider is a *route*: a URL prefix, an upstream target, and a
(method, path) whitelist matched against the prefix-stripped path. The wire
format is never translated — requests are passed through untouched, so each
route speaks its provider's native dialect. The only rewriting is the
optional path alias: a route may expose a tidier public prefix than the
upstream's own (all routes use '/v1'; openrouter's real prefix '/api/v1' is
restored before forwarding).

    /openrouter/v1/chat/completions  ->  https://openrouter.ai/api/v1/chat/completions
    /mlx-serve/v1/chat/completions   ->  http://host.docker.internal:11234/v1/chat/completions
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass

from . import config


@dataclass(frozen=True)
class Route:
    """One upstream provider behind the proxy."""

    name: str
    prefix: str
    target: str
    allowed: list[tuple[str, re.Pattern[str]]]
    aliases: tuple[tuple[re.Pattern[str], str], ...] = ()


def _route(
    name: str,
    prefix: str,
    target: str,
    specs: list[tuple[str, str]],
    aliases: list[tuple[str, str]] | None = None,
) -> Route:
    return Route(
        name=name,
        prefix=prefix,
        target=target,
        allowed=[(m, re.compile(p)) for m, p in specs],
        aliases=tuple((re.compile(p), r) for p, r in (aliases or [])),
    )


# ---------------------------------------------------------------------------
# Route table
# ---------------------------------------------------------------------------

OPENROUTER = _route("openrouter", "/openrouter", "https://openrouter.ai", [
    ("POST", r"^/api/v1/chat/completions$"),
    ("POST", r"^/api/v1/messages$"),
    ("GET", r"^/api/v1/models$"),
    ("GET", r"^/api/v1/models/[^/]+$"),
    ("GET", r"^/api/v1/models/[^/]+/[^/]+/endpoints$"),
    ("GET", r"^/api/v1/model/[^/]+/[^/]+$"),
    ("GET", r"^/api/v1/providers$"),
], aliases=[(r"^/v1(/v1)?(?=/|$)", "/api/v1")])

MLX_SERVE = _route("mlx-serve", "/mlx-serve", config.MLX_SERVE_URL, [
    ("POST", r"^/v1/chat/completions$"),
    ("POST", r"^/v1/messages$"),
    ("GET", r"^/v1/models$"),
    ("GET", r"^/health$"),
])

ROUTES: dict[str, Route] = {r.name: r for r in (OPENROUTER, MLX_SERVE)}


# ---------------------------------------------------------------------------
# Route resolution and whitelist matching
# ---------------------------------------------------------------------------


def resolve_route(path: str) -> tuple[str, Route, str] | None:
    """Resolve a request path to (route_name, route, forwarded_path).

    The route prefix is stripped and the route's path aliases are applied
    (e.g. openrouter's public '/v1' -> upstream '/api/v1'); query parameters
    are preserved. Returns None when no route prefix matches.
    """
    clean_path, sep, query = path.partition("?")
    for route in ROUTES.values():
        if clean_path == route.prefix or clean_path.startswith(route.prefix + "/"):
            stripped = clean_path[len(route.prefix):] or "/"
            for pattern, repl in route.aliases:
                stripped = pattern.sub(repl, stripped)
            return route.name, route, stripped + (sep + query if sep else "")
    return None


def is_allowed(route: Route, method: str, path: str) -> bool:
    return any(m == method and p.match(path) for m, p in route.allowed)


def path_allowed_any_method(route: Route, path: str) -> bool:
    """True when the path is whitelisted under some other method (405, not 404)."""
    return any(p.match(path) for _, p in route.allowed)


def route_enabled(name: str) -> bool:
    """A route is enabled when its credentials are present (mlx-serve needs none)."""
    if name == "openrouter":
        return bool(config.OPENROUTER_API_KEY)
    return True


# ---------------------------------------------------------------------------
# Model policy
# ---------------------------------------------------------------------------


def extract_model(body: bytes) -> str | None:
    """Extract the 'model' field from a JSON completion request body."""
    if not body:
        return None
    try:
        payload = json.loads(body)
    except ValueError:
        return None
    if isinstance(payload, dict):
        model = payload.get("model")
        if isinstance(model, str):
            return model
    return None


def is_model_allowed(model: str | None) -> bool:
    """Check the model against the ALLOWED_MODELS list (empty list = any model)."""
    return not config.ALLOWED_MODELS or model is None or model in config.ALLOWED_MODELS
