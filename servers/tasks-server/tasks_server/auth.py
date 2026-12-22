#!/usr/bin/env python3
"""Bearer-token authentication with per-token project scopes.

Agent tokens live in a JSON file (`TOKENS_FILE`) holding a SHA-256 hash per
token plus an AESGCM-sealed copy of the plaintext, keyed by PBKDF2 over
``TOKEN_ENC_KEY`` (or ``ADMIN_TOKEN`` when no seal key is configured). The
hash answers every agent authentication; the seal serves only the admin
reveal route. The store never holds plaintext; a store copy without the
seal key yields nothing usable. The admin secret lives only in the
``ADMIN_TOKEN`` env var and never in the store.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import secrets
import threading
from datetime import datetime, timezone

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC

from . import config

WILDCARD = "*"

STORE_VERSION = 2
KDF_ITERATIONS = 600_000

_lock = threading.RLock()
_cache_key: tuple[int, int] | None = None
_cache_records: list[dict] = []
_cache_salt: bytes | None = None
_warned_key: tuple[int, int] | None = None


def auth_enabled() -> bool:
    return bool(config.ADMIN_TOKEN)


def check_admin(authorization: str) -> bool:
    return auth_enabled() and hmac.compare_digest(authorization, f"Bearer {config.ADMIN_TOKEN}")


def _token_hash(raw: str) -> str:
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def _store_key() -> tuple[int, int] | None:
    try:
        st = os.stat(config.TOKENS_FILE)
    except OSError:
        return None
    return (st.st_mtime_ns, st.st_size)


def _load_store() -> tuple[bytes, list[dict]]:
    with open(config.TOKENS_FILE, "r") as f:
        data = json.load(f)
    if not isinstance(data, dict) or data.get("version") != STORE_VERSION:
        raise ValueError("store is not version %d and is not read" % STORE_VERSION)
    try:
        salt = base64.b64decode(data["kdf_salt"], validate=True)
    except (KeyError, ValueError) as exc:
        raise ValueError("store has no valid kdf_salt") from exc
    tokens = data.get("tokens")
    if not isinstance(tokens, list):
        raise ValueError("token store has no 'tokens' list")
    return salt, [r for r in tokens if isinstance(r, dict) and isinstance(r.get("sha256"), str)]


def _records() -> list[dict]:
    """Token records, reloaded when the store file's (mtime_ns, size) changes.

    A failed reload keeps the previous records so a transient read error
    never revokes everyone; the corruption is logged once per store version.
    """
    global _cache_key, _cache_records, _cache_salt, _warned_key
    key = _store_key()
    if key == _cache_key:
        return _cache_records
    with _lock:
        key = _store_key()
        if key == _cache_key:
            return _cache_records
        if key is None:
            _cache_key, _cache_records, _cache_salt = None, [], None
            return _cache_records
        try:
            salt, records = _load_store()
        except ValueError as exc:
            if _warned_key != key:
                _warned_key = key
                config.logger.warning("token store corrupt (%s); store treated as empty", exc)
            _cache_key, _cache_records, _cache_salt = key, [], None
            return _cache_records
        except OSError as exc:
            if _warned_key != key:
                _warned_key = key
                config.logger.warning("token store unreadable (%s); previous tokens stay in effect", exc)
            _cache_key = key
            return _cache_records
        _cache_key, _cache_records, _cache_salt = key, records, salt
        return records


def lookup_token(authorization: str) -> dict | None:
    """The record for a ``Bearer <token>`` header value, or None."""
    if not authorization.startswith("Bearer "):
        return None
    raw = authorization[len("Bearer "):].strip()
    if not raw:
        return None
    digest = _token_hash(raw)
    for record in _records():
        if hmac.compare_digest(record["sha256"], digest):
            return record
    return None


def _public(record: dict) -> dict:
    return {
        "id": record.get("id"),
        "name": record.get("name"),
        "projects": record.get("projects", []),
        "created_at": record.get("created_at"),
        "token_sha256": str(record.get("sha256", ""))[:12],
        "recoverable": bool(record.get("sealed")) and _seal_secret_for(record.get("sealed_by")) is not None,
    }


def list_tokens() -> list[dict]:
    return [_public(r) for r in _records()]


def _save(records: list[dict]) -> None:
    global _cache_salt
    path = config.TOKENS_FILE
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if _cache_salt is None:
        _cache_salt = os.urandom(16)
    salt = _cache_salt
    tmp_path = path + ".tmp"
    with open(tmp_path, "w") as f:
        json.dump({"version": STORE_VERSION,
                   "kdf_salt": base64.b64encode(salt).decode("ascii"),
                   "tokens": records}, f, indent=2)
        f.write("\n")
    os.chmod(tmp_path, 0o600)
    os.replace(tmp_path, path)
    global _cache_key, _cache_records
    _cache_key, _cache_records = _store_key(), records


# ---------------------------------------------------------------------------
# Sealing - AESGCM under PBKDF2(secret, store salt); the hash field, not the
# seal, answers agent authentication.
# ---------------------------------------------------------------------------


def _seal_secret_for(source: object) -> str | None:
    if source == "enc":
        return config.TOKEN_ENC_KEY or None
    if source == "admin":
        return config.ADMIN_TOKEN or None
    return None


def _active_seal_secret() -> tuple[str, str] | None:
    if config.TOKEN_ENC_KEY:
        return config.TOKEN_ENC_KEY, "enc"
    if config.ADMIN_TOKEN:
        return config.ADMIN_TOKEN, "admin"
    return None


def _derive_key(secret: str, salt: bytes) -> bytes:
    return PBKDF2HMAC(hashes.SHA256(), length=32, salt=salt,
                      iterations=KDF_ITERATIONS).derive(secret.encode("utf-8"))


def _seal_aad(record: dict) -> bytes:
    return f"{record.get('id')}:{record.get('sealed_by')}".encode("utf-8")


def _seal(plaintext: str, record: dict) -> None:
    """Add sealed/sealed_by fields to ``record`` in place. Caller holds the
    lock and guarantees an active seal secret and salt."""
    secret, source = _active_seal_secret() or ("", "admin")
    nonce = os.urandom(12)
    record["sealed_by"] = source
    record["sealed"] = base64.b64encode(nonce + AESGCM(_derive_key(secret, _cache_salt or b"")).encrypt(
        nonce, plaintext.encode("utf-8"), _seal_aad(record)
    )).decode("ascii")


def reveal_token(token_id: str) -> tuple[bool, str | None]:
    """``(found, plaintext)``. plaintext is None when the record exists but
    its seal is absent, its key is gone, or the AEAD tag fails."""
    for record in _records():
        if record.get("id") != token_id:
            continue
        secret = _seal_secret_for(record.get("sealed_by"))
        blob = record.get("sealed")
        if secret is None or not blob or _cache_salt is None:
            return True, None
        try:
            raw = base64.b64decode(blob, validate=True)
            plaintext = AESGCM(_derive_key(secret, _cache_salt)).decrypt(
                raw[:12], raw[12:], _seal_aad(record))
        except Exception:
            return True, None
        return True, plaintext.decode("utf-8")
    return False, None


def mint_token(name: str, projects: list[str]) -> tuple[dict, str] | None:
    """Create and persist a token. Returns ``(public_record, plaintext)``
    or None when the name is taken. Raises OSError when the store cannot
    be written (the previous store file stays intact)."""
    global _cache_salt
    with _lock:
        if any(r.get("name") == name for r in _records()):
            return None
        plaintext = secrets.token_urlsafe(32)
        record = {
            "id": secrets.token_hex(4),
            "name": name,
            "sha256": _token_hash(plaintext),
            "projects": projects,
            "created_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        }
        records = list(_records())
        if _active_seal_secret() is not None:
            if _cache_salt is None:
                _cache_salt = os.urandom(16)
            _seal(plaintext, record)
        records.append(record)
        _save(records)
        return _public(record), plaintext


def revoke_token(token_id: str) -> bool:
    with _lock:
        records = list(_records())
        remaining = [r for r in records if r.get("id") != token_id]
        if len(remaining) == len(records):
            return False
        _save(remaining)
    return True


def scope_allows(scope: list[str], project: str) -> bool:
    return WILDCARD in scope or project in scope


def filter_scoped(scope: list[str], projects: list[str]) -> list[str]:
    if WILDCARD in scope:
        return projects
    return [p for p in projects if p in scope]
