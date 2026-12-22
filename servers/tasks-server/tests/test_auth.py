#!/usr/bin/env python3
"""Tests for the auth module: token store, hot reload, scopes."""

from __future__ import annotations

import json
import logging
import os
import shutil
import stat
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from tasks_server import auth, config


class _LogCapture(logging.Handler):
    def __init__(self) -> None:
        super().__init__()
        self.records: list[logging.LogRecord] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.records.append(record)


class AuthTestCase(unittest.TestCase):
    """Base: isolated store file and admin secret per test."""

    def setUp(self) -> None:
        self.tmpdir = tempfile.mkdtemp()
        self._patches = [
            patch.object(config, "ADMIN_TOKEN", "admin-secret"),
            patch.object(config, "TOKEN_ENC_KEY", ""),
            patch.object(config, "TOKENS_FILE", os.path.join(self.tmpdir, "auth", "tokens.json")),
        ]
        for p in self._patches:
            p.start()
        self.addCleanup(self.stopPatches)
        self.addCleanup(shutil.rmtree, self.tmpdir, True)

    def stopPatches(self) -> None:
        for p in self._patches:
            p.stop()

    def mint(self, name: str, projects: list[str]) -> tuple[dict, str]:
        result = auth.mint_token(name, projects)
        assert result is not None
        return result


class TestAuthEnabled(AuthTestCase):
    def test_enabled_with_admin_token(self) -> None:
        self.assertTrue(auth.auth_enabled())

    def test_disabled_without_admin_token(self) -> None:
        with patch.object(config, "ADMIN_TOKEN", ""):
            self.assertFalse(auth.auth_enabled())

    def test_check_admin(self) -> None:
        self.assertTrue(auth.check_admin("Bearer admin-secret"))
        self.assertFalse(auth.check_admin("Bearer wrong"))
        self.assertFalse(auth.check_admin(""))
        self.assertFalse(auth.check_admin("admin-secret"))


class TestTokenStore(AuthTestCase):
    def test_mint_returns_plaintext_once_and_persists_hash(self) -> None:
        record, plaintext = self.mint("app-a", ["proj-a"])
        self.assertEqual(record["name"], "app-a")
        self.assertEqual(record["projects"], ["proj-a"])
        self.assertNotIn("token", record)
        self.assertNotIn("sha256", record)
        self.assertEqual(len(record["id"]), 8)
        with open(config.TOKENS_FILE) as f:
            raw = f.read()
        stored = json.loads(raw)["tokens"][0]
        self.assertNotIn(plaintext, raw)
        self.assertEqual(len(stored["sha256"]), 64)

    def test_store_file_mode_is_0600(self) -> None:
        self.mint("app-a", ["p"])
        mode = stat.S_IMODE(os.stat(config.TOKENS_FILE).st_mode)
        self.assertEqual(mode, 0o600)

    def test_lookup_token_roundtrip(self) -> None:
        _, plaintext = self.mint("app-a", ["proj-a"])
        record = auth.lookup_token(f"Bearer {plaintext}")
        self.assertIsNotNone(record)
        assert record is not None
        self.assertEqual(record["name"], "app-a")

    def test_lookup_rejects_missing_prefix_and_unknown(self) -> None:
        self.assertIsNone(auth.lookup_token("plaintext-token"))
        self.assertIsNone(auth.lookup_token("Bearer nope"))
        self.assertIsNone(auth.lookup_token("Bearer "))

    def test_mint_duplicate_name_rejected(self) -> None:
        self.mint("app-a", ["p"])
        self.assertIsNone(auth.mint_token("app-a", ["q"]))

    def test_list_masks_token(self) -> None:
        _, plaintext = self.mint("app-a", ["p"])
        listing = auth.list_tokens()
        self.assertEqual(len(listing), 1)
        self.assertNotIn(plaintext, json.dumps(listing))
        self.assertNotIn("sha256", listing[0])
        self.assertEqual(len(listing[0]["token_sha256"]), 12)

    def test_revoke_removes_token(self) -> None:
        record, plaintext = self.mint("app-a", ["p"])
        self.assertTrue(auth.revoke_token(record["id"]))
        self.assertIsNone(auth.lookup_token(f"Bearer {plaintext}"))

    def test_revoke_unknown_id(self) -> None:
        self.assertFalse(auth.revoke_token("deadbeef"))

    def test_concurrent_mints_keep_both(self) -> None:
        results: list[tuple | None] = []
        threads = [
            threading.Thread(target=lambda: results.append(auth.mint_token("a", ["p"]))),
            threading.Thread(target=lambda: results.append(auth.mint_token("b", ["p"]))),
        ]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        self.assertNotIn(None, results)
        self.assertEqual({r["name"] for r in auth.list_tokens()}, {"a", "b"})


class TestHotReload(AuthTestCase):
    def test_external_rewrite_is_picked_up_without_restart(self) -> None:
        _, first = self.mint("app-a", ["p"])
        second = "x" * 40
        import base64
        import hashlib
        with open(config.TOKENS_FILE, "w") as f:
            json.dump({"version": auth.STORE_VERSION,
                       "kdf_salt": base64.b64encode(os.urandom(16)).decode(),
                       "tokens": [{
                           "id": "abcd1234", "name": "replaced",
                           "sha256": hashlib.sha256(second.encode()).hexdigest(),
                           "projects": ["q"], "created_at": "now",
                       }]}, f)
        self.assertIsNone(auth.lookup_token(f"Bearer {first}"))
        found = auth.lookup_token(f"Bearer {second}")
        self.assertIsNotNone(found)

    def test_corrupt_store_treated_as_empty_and_logged_once(self) -> None:
        _, plaintext = self.mint("app-a", ["p"])
        with open(config.TOKENS_FILE, "w") as f:
            f.write("}{ not json")
        capture = _LogCapture()
        config.logger.addHandler(capture)
        try:
            self.assertIsNone(auth.lookup_token(f"Bearer {plaintext}"))
            self.assertEqual(auth.list_tokens(), [])
            self.assertIsNone(auth.lookup_token("Bearer whatever"))
        finally:
            config.logger.removeHandler(capture)
        warnings = [r for r in capture.records if "corrupt" in r.getMessage()]
        self.assertEqual(len(warnings), 1)

    def test_mint_after_corruption_replaces_store(self) -> None:
        self.mint("old", ["p"])
        with open(config.TOKENS_FILE, "w") as f:
            f.write("garbage")
        record, plaintext = self.mint("fresh", ["q"])
        self.assertEqual(auth.list_tokens(), [record])
        self.assertIsNotNone(auth.lookup_token(f"Bearer {plaintext}"))

    def test_unreadable_store_keeps_previous_records(self) -> None:
        _, plaintext = self.mint("app-a", ["p"])
        auth.lookup_token(f"Bearer {plaintext}")  # warm the cache
        os.remove(config.TOKENS_FILE)
        os.mkdir(config.TOKENS_FILE)  # open() raises IsADirectoryError
        found = auth.lookup_token(f"Bearer {plaintext}")
        self.assertIsNotNone(found)

    def test_missing_store_is_empty_not_an_error(self) -> None:
        self.assertEqual(auth.list_tokens(), [])
        record, _ = self.mint("first", ["p"])  # parent dir auto-created
        self.assertEqual(len(record["id"]), 8)


class TestScopes(AuthTestCase):
    def test_scope_allows_membership_and_wildcard(self) -> None:
        self.assertTrue(auth.scope_allows(["a", "b"], "a"))
        self.assertFalse(auth.scope_allows(["a"], "b"))
        self.assertTrue(auth.scope_allows(["*"], "anything"))

    def test_filter_scoped(self) -> None:
        self.assertEqual(auth.filter_scoped(["a", "c"], ["a", "b", "c"]), ["a", "c"])
        projects = ["a", "b"]
        self.assertIs(auth.filter_scoped(["*"], projects), projects)


if __name__ == "__main__":
    unittest.main()
