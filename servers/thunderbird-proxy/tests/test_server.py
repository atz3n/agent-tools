#!/usr/bin/env python3
"""Tests for the Thunderbird proxy server."""

from __future__ import annotations

import base64
import hashlib
import hmac
import http.client
import http.server
import importlib
import io
import json
import logging
import os
import threading
import unittest
from contextlib import redirect_stderr
from typing import Any
from unittest.mock import patch

from thunderbird_proxy import config, whitelist
from thunderbird_proxy import server as server_module
from thunderbird_proxy.bridge import Bridge, BridgeError
from thunderbird_proxy.server import ProxyHandler, _shutdown

TEST_TOKEN = "test-token"
TEST_ADDON_TOKEN = "test-addon-token"
TEST_ADDON_SECRET = "test-addon-secret"

# The closed command set, shared with the add-on's node suite (see
# addon/__test__/commands.test.mjs): the proxy table and the dispatcher are
# only equal as long as both are pinned against this list.
COMMAND_SET_PATH = os.path.join(os.path.dirname(__file__), "command-set.json")


def command_set() -> set[str]:
    with open(COMMAND_SET_PATH, encoding="utf-8") as fh:
        return set(json.load(fh))


class _LogCapture(logging.Handler):
    """Captures log records for testing."""

    def __init__(self) -> None:
        super().__init__()
        self.records: list[logging.LogRecord] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.records.append(record)


# ---------------------------------------------------------------------------
# Whitelist / command mapping
# ---------------------------------------------------------------------------


class TestWhitelist(unittest.TestCase):
    def test_agent_endpoints_map_to_commands(self) -> None:
        cases = {
            "GET /accounts": "accounts.list",
            "GET /identities?account=acc1": "identities.list",
            "GET /folders?account=acc1": "folders.list",
            "POST /folders": "folders.create",
            "POST /folders/mark-read": "folders.markRead",
            "PATCH /folders/acc1%2FNews": "folders.update",
            "DELETE /folders/f1": "folders.delete",
            "GET /mail/list?folderId=f1&limit=5": "messages.list",
            "GET /mail/search?subject=hi": "messages.search",
            "GET /mail/1234567890": "message.get",
            "GET /mail/1234567890/attachments/1": "message.attachment",
            "GET /mail/42/attachments/1.2": "message.attachment",
            "POST /mail/send": "message.send",
            "POST /mail/draft": "message.draft",
            "POST /mail/move": "messages.move",
            "POST /mail/mark": "messages.mark",
            "POST /mail/trash": "messages.trash",
            "PATCH /mail/1234567890": "message.update",
            "DELETE /mail/1234567890": "message.delete",
        }
        for spec, command in cases.items():
            method, path = spec.split(" ")
            matched = whitelist.match_endpoint(method, path)
            self.assertIsNotNone(matched, spec)
            assert matched is not None
            self.assertEqual(matched[0].command, command, spec)

    def test_status_is_proxy_local(self) -> None:
        matched = whitelist.match_endpoint("GET", "/status")
        assert matched is not None
        self.assertIsNone(matched[0].command)

    def test_search_query_params_forwarded(self) -> None:
        matched = whitelist.match_endpoint("GET", "/mail/search?unread=true&to=a%40b.c&subject=hi&evil=1")
        assert matched is not None
        self.assertEqual(matched[1], {"unread": "true", "to": "a@b.c", "subject": "hi"})

    def test_search_requires_a_filter(self) -> None:
        params, error = whitelist.validate_search_params({"subject": "hi"})
        self.assertEqual((params, error), ({"subject": "hi"}, ""))
        _, error = whitelist.validate_search_params({"account": "account1", "folder": "INBOX"})
        self.assertEqual(error, "")
        params, error = whitelist.validate_search_params({})
        self.assertIsNone(params)
        self.assertIn("at least one of", error)

    def test_unknown_paths_never_match(self) -> None:
        paths = ("/", "/mail", "/mail/forward/xyz", "/admin", "/addon/poll", "/mail/list/extra")
        paths += ("/folders/acc1/News",)  # raw '/' in a folder id is not routable
        paths += (
            "/mail/123/attachments",
            "/mail/123/attachments/abc",  # part names are dotted digits
            "/mail/123/attachments/1.",
            "/mail/123/attachments/.1",
            "/mail/123/attachments/1/extra",
            "/mail/abc/attachments/1",  # message ids stay numeric
        )
        for path in paths:
            self.assertIsNone(whitelist.match_endpoint("GET", path), path)
        # mark-read is a literal POST route, not a folder id
        self.assertIsNone(whitelist.match_endpoint("POST", "/folders/mark-read/extra"))

    def test_wrong_method_is_known_path(self) -> None:
        self.assertIsNone(whitelist.match_endpoint("POST", "/accounts"))
        self.assertTrue(whitelist.path_known_any_method("/accounts"))
        self.assertFalse(whitelist.path_known_any_method("/nope"))
        # /folders/{id} exists (PATCH/DELETE) — a GET there is a 405, not a 404.
        self.assertIsNone(whitelist.match_endpoint("GET", "/folders/f1"))
        self.assertTrue(whitelist.path_known_any_method("/folders/f1"))
        # A raw '/' in a folder id is not routable — it must be percent-encoded.
        self.assertFalse(whitelist.path_known_any_method("/folders/acc1/News"))
        # The attachment download route exists (GET) — other methods there are 405.
        self.assertIsNone(whitelist.match_endpoint("POST", "/mail/123/attachments/1"))
        self.assertTrue(whitelist.path_known_any_method("/mail/123/attachments/1"))

    def test_head_mirrors_get(self) -> None:
        matched = whitelist.match_endpoint("HEAD", "/accounts")
        self.assertIsNotNone(matched)

    def test_path_param_extracted_and_unquoted(self) -> None:
        matched = whitelist.match_endpoint("GET", "/mail/12345")
        assert matched is not None
        self.assertEqual(matched[1]["message_id"], "12345")

    def test_attachment_route_params(self) -> None:
        matched = whitelist.match_endpoint("GET", "/mail/12345/attachments/1.2")
        assert matched is not None
        self.assertEqual(matched[1], {"message_id": "12345", "part_name": "1.2"})

    def test_static_mail_routes_are_not_shadowed_by_message_id(self) -> None:
        matched = whitelist.match_endpoint("GET", "/mail/send")
        self.assertIsNone(matched)  # send is POST-only...
        self.assertTrue(whitelist.path_known_any_method("/mail/send"))  # ...so: 405, not a message.get
        self.assertIsNone(whitelist.match_endpoint("GET", "/mail/abc"))  # ids are numeric
        self.assertFalse(whitelist.path_known_any_method("/mail/abc"))  # so: 404

    def test_folder_id_path_param_unquoted(self) -> None:
        matched = whitelist.match_endpoint("PATCH", "/folders/acc1%2FNews%5Bx%5D")
        assert matched is not None
        self.assertEqual(matched[1]["folder_id"], "acc1/News[x]")

    def test_only_whitelisted_query_keys_pass(self) -> None:
        matched = whitelist.match_endpoint("GET", "/mail/list?folderId=f1&evil=1")
        assert matched is not None
        self.assertEqual(matched[1], {"folderId": "f1"})

    def test_command_set_is_closed(self) -> None:
        self.assertEqual(whitelist.COMMANDS, command_set())

    def test_addon_face_is_exactly_the_fixed_set(self) -> None:
        self.assertEqual(
            whitelist.ADDON_ENDPOINTS,
            {
                ("POST", "/addon/hello"),
                ("GET", "/addon/poll"),
                ("POST", "/addon/result"),
                ("GET", "/addon/status"),
            },
        )


class TestBodyValidation(unittest.TestCase):
    def test_send_requires_to_subject_body(self) -> None:
        for body, fragment in [
            (b"{}", "to is required"),
            (b'{"to": ["a@b.c"]}', "subject"),
            (b'{"to": ["a@b.c"], "subject": "s"}', "body"),
            (b'{"to": "a@b.c", "subject": "s", "body": "x"}', "to must be"),
            (b'not json', "valid JSON"),
        ]:
            params, error = whitelist.validate_mail_body(body)
            self.assertIsNone(params, body)
            self.assertIn(fragment, error, f"{body}: {error}")

    def test_send_plain_and_html(self) -> None:
        params, error = whitelist.validate_mail_body(b'{"to": ["a@b.c"], "subject": "s", "body": "hi"}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertTrue(params["isPlainText"])
        self.assertEqual(params["plainTextBody"], "hi")
        params, error = whitelist.validate_mail_body(
            b'{"to": ["a@b.c"], "subject": "s", "body": "<b>hi</b>", "html": "<b>hi</b>"}'
        )
        assert params is not None
        self.assertFalse(params["isPlainText"])
        self.assertEqual(params["body"], "<b>hi</b>")

    def test_send_empty_cc_bcc_clears_lists(self) -> None:
        params, error = whitelist.validate_mail_body(
            b'{"to": ["a@b.c"], "subject": "s", "body": "x", "cc": [], "bcc": []}'
        )
        assert params is not None
        self.assertEqual(error, "")
        self.assertEqual(params["cc"], [])
        params, error = whitelist.validate_mail_body(b'{"to": [], "subject": "s", "body": "x"}')
        self.assertIsNone(params)
        self.assertIn("to must be", error)

    def test_send_identity_id(self) -> None:
        params, error = whitelist.validate_mail_body(
            b'{"to": ["a@b.c"], "subject": "s", "body": "x", "identityId": "id2"}'
        )
        assert params is not None
        self.assertEqual(error, "")
        self.assertEqual(params["identityId"], "id2")
        params, error = whitelist.validate_mail_body(
            b'{"to": ["a@b.c"], "subject": "s", "body": "x", "identityId": 7}'
        )
        self.assertIsNone(params)
        self.assertIn("identityId must be a string", error)

    SEND = b'{"to": ["a@b.c"], "subject": "s", "body": "x"'

    def test_send_with_attachments(self) -> None:
        params, error = whitelist.validate_mail_body(
            self.SEND + b', "attachments": [{"name": "note.txt", "contentType": "text/plain", "data": "aGVsbG8="}]}'
        )
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(
            params["attachments"],
            [{"name": "note.txt", "contentType": "text/plain", "data": "aGVsbG8="}],
        )

    def test_send_attachments_without_content_type(self) -> None:
        params, error = whitelist.validate_mail_body(self.SEND + b', "attachments": [{"name": "n", "data": "YQ=="}]}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params["attachments"], [{"name": "n", "data": "YQ=="}])

    def test_send_attachments_line_wrapped_base64_is_stripped_before_dispatch(self) -> None:
        # `base64 <file` wraps at 76 columns; the add-on's atob must not see newlines.
        params, error = whitelist.validate_mail_body(
            self.SEND + b', "attachments": [{"name": "n", "data": "YQ==\\n"}]}'
        )
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params["attachments"][0]["data"], "YQ==")

    def test_send_empty_attachments_is_identical_to_absent(self) -> None:
        params, error = whitelist.validate_mail_body(self.SEND + b', "attachments": []}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertNotIn("attachments", params)

    def test_attachment_validation_errors(self) -> None:
        for attachments, fragment in [
            (b'{}', "attachments must be an array"),
            (b'"x"', "attachments must be an array"),
            (b'["x"]', "attachments[0] must be an object"),
            (b'[{}]', "attachments[0] name is required"),
            (b'[{"name": "  ", "data": "YQ=="}]', "attachments[0] name is required"),
            (b'[{"name": "n"}]', "attachments[0] data is required"),
            (b'[{"name": "n", "data": "  "}]', "attachments[0] data is required"),
            (b'[{"name": "n", "data": "YQ==", "size": 1}]', "unsupported field: size"),
            (b'[{"name": "n", "data": "not base64!"}]', "attachments[0] ('n') data is not valid base64"),
            (b'[{"name": "n", "data": "YQ==", "contentType": ""}]', "contentType must be a non-empty string"),
            (b'[{"name": "a", "data": "YQ=="}, {"name": "b", "data": "!!!"}]', "attachments[1] ('b')"),
            # name/contentType reach the MIME headers of mail sent as the user —
            # control characters there are header injection
            (b'[{"name": "a\\r\\nX-Injected: y.bin", "data": "YQ=="}]', "attachments[0] name must be at most"),
            (b'[{"name": "nul\\u0000name.bin", "data": "YQ=="}]', "attachments[0] name must be at most"),
            (b'[{"name": "' + b"x" * 300 + b'", "data": "YQ=="}]', "attachments[0] name must be at most"),
            (
                b'[{"name": "n", "data": "YQ==", "contentType": "text/plain\\r\\nX-Evil: 1"}]',
                "attachments[0] contentType must be at most",
            ),
        ]:
            params, error = whitelist.validate_mail_body(self.SEND + b', "attachments": ' + attachments + b"}")
            self.assertIsNone(params, attachments)
            self.assertIn(fragment, error, f"{attachments}: {error}")

    def test_attachment_cap_refuses_the_attachment_that_crosses_the_line(self) -> None:
        blob = base64.b64encode(b"x" * 64).decode()
        att = b'{"name": "a.bin", "data": "' + blob.encode() + b'"}'
        one = b"[" + att + b"]"
        two = b"[" + att + b", " + att.replace(b"a.bin", b"b.bin") + b"]"
        with patch.object(config, "ATTACHMENT_MAX_BYTES", 100):
            params, error = whitelist.validate_mail_body(self.SEND + b', "attachments": ' + one + b"}")
            self.assertEqual(error, "")  # one below the cap alone still passes
            assert params is not None
            params, error = whitelist.validate_mail_body(self.SEND + b', "attachments": ' + two + b"}")
            self.assertIsNone(params)
            self.assertIn("attachments[1] ('b.bin')", error)  # names the culprit, not just the total
            self.assertIn("ATTACHMENT_MAX_BYTES", error)

    def test_update_keys(self) -> None:
        params, error = whitelist.validate_update_body(b'{"read": true, "starred": false}')
        assert params is not None
        self.assertTrue(params["read"])
        self.assertFalse(params["flagged"])
        self.assertNotIn("starred", params)
        params, error = whitelist.validate_update_body(b'{"delete": true}')
        self.assertIsNone(params)
        self.assertIn("unsupported field", error)
        params, error = whitelist.validate_update_body(b'{"read": "yes"}')
        self.assertIsNone(params)
        self.assertIn("read must be a boolean", error)
        params, error = whitelist.validate_update_body(b'{"tags": []}')
        assert params is not None
        self.assertEqual(error, "")
        self.assertEqual(params["tags"], [])
        params, error = whitelist.validate_update_body(b'{"tags": ["work", 7]}')
        self.assertIsNone(params)
        self.assertIn("tags must be an array of tag names", error)
        params, error = whitelist.validate_update_body(b'{"junk": true}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"junk": True})
        params, error = whitelist.validate_update_body(b'{"junk": "yes"}')
        self.assertIsNone(params)
        self.assertIn("junk must be a boolean", error)
        params, error = whitelist.validate_update_body(b'{"moveTo": "acc1/INBOX"}')
        self.assertEqual(error, "")
        params, error = whitelist.validate_update_body(b'{"moveTo": ""}')
        self.assertIsNone(params)
        self.assertIn("moveTo must be a non-empty folder id string", error)
        params, error = whitelist.validate_update_body(b'{"moveTo": "  "}')
        self.assertIsNone(params)
        self.assertIn("moveTo must be a non-empty folder id string", error)
        params, error = whitelist.validate_update_body(b'{"junk": true, "moveTo": "acc1/INBOX"}')
        self.assertIsNone(params)
        self.assertIn("moveTo cannot be combined with junk", error)
        params, error = whitelist.validate_update_body(b'{"junk": false, "moveTo": "acc1/INBOX"}')
        self.assertIsNone(params)
        self.assertIn("moveTo cannot be combined with junk", error)

    def test_folder_create_body_parent_variants(self) -> None:
        params, error = whitelist.validate_folder_create_body(b'{"name": "Newsletter", "parentFolderId": "acc1"}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"name": "Newsletter", "folderId": "acc1"})
        params, error = whitelist.validate_folder_create_body(
            b'{"name": "Newsletter", "account": "acc1", "folder": "INBOX"}'
        )
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"name": "Newsletter", "account": "acc1", "folder": "INBOX"})

    def test_folder_create_body_errors(self) -> None:
        for body, fragment in [
            (b"{}", "name is required"),
            (b'{"parentFolderId": "acc1"}', "name is required"),
            (b'{"name": "  ", "parentFolderId": "p"}', "name is required"),
            (b'{"name": "a/b", "parentFolderId": "p"}', "name must not contain"),
            (b'{"name": "n"}', "parentFolderId (or account + folder) is required"),
            (b'{"name": "n", "account": "a"}', "parentFolderId (or account + folder) is required"),
            (b'{"name": "n", "parentFolderId": 3}', "parentFolderId must be a non-empty string"),
            (b'{"name": "n", "parentFolderId": ""}', "parentFolderId must be a non-empty string"),
            (b'{"name": "n", "account": "a", "folder": ""}', "folder must be a non-empty string"),
            (b'{"name": "n", "account": "  ", "folder": "INBOX"}', "account must be a non-empty string"),
            (b'{"name": "n", "parentFolderId": "p", "account": "a", "folder": "f"}', "specify one parent locator"),
            (b'{"name": "n", "parentFolderId": "p", "folder": "f"}', "specify one parent locator"),
            (b'{"name": "n", "parentFolderId": "p", "extra": 1}', "unsupported field"),
            (b"not json", "valid JSON"),
            (b"[]", "must be a JSON object"),
        ]:
            params, error = whitelist.validate_folder_create_body(body)
            self.assertIsNone(params, body)
            self.assertIn(fragment, error, f"{body}: {error}")

    def test_folder_update_body(self) -> None:
        params, error = whitelist.validate_folder_update_body(b'{"name": "Renamed"}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"name": "Renamed"})
        for body, fragment in [
            (b"{}", "name is required"),
            (b'{"name": "a/b"}', "name must not contain"),
            (b'{"name": "n", "id": "x"}', "unsupported field"),
        ]:
            params, error = whitelist.validate_folder_update_body(body)
            self.assertIsNone(params, body)
            self.assertIn(fragment, error, f"{body}: {error}")

    def test_move_body(self) -> None:
        params, error = whitelist.validate_move_body(b'{"ids": [7, "8"], "to": "acc1/News"}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"ids": ["7", "8"], "to": "acc1/News"})
        for body, fragment in [
            (b'{"ids": [], "to": "f"}', "ids must be a non-empty array"),
            (b'{"ids": [1, null], "to": "f"}', "ids must be a non-empty array"),
            (b'{"ids": [true], "to": "f"}', "ids must be a non-empty array"),
            (b'{"ids": [1]}', "to must be a folder id string"),
            (b'{"ids": [1], "to": ""}', "to must be a folder id string"),
            (b'{"ids": [1], "to": "f", "extra": 1}', "unsupported field"),
            (json.dumps({"ids": list(range(whitelist.MAX_MOVE_IDS + 1)), "to": "f"}).encode(), "at most"),
        ]:
            params, error = whitelist.validate_move_body(body)
            self.assertIsNone(params, body)
            self.assertIn(fragment, error, f"{body}: {error}")

    def test_folder_read_body(self) -> None:
        params, error = whitelist.validate_folder_read_body(b'{"folderId": "acc1/INBOX"}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"folderId": "acc1/INBOX"})
        for body, fragment in [
            (b"{}", "folderId (or account + folder) is required"),
            (b'{"account": "a"}', "folderId (or account + folder) is required"),
            (b'{"folderId": 7}', "folderId must be a non-empty string"),
            (b'{"folderId": "f", "account": "a", "folder": "b"}', "not both"),
            (b'{"folderId": "f", "ids": [1]}', "unsupported field"),
        ]:
            params, error = whitelist.validate_folder_read_body(body)
            self.assertIsNone(params, body)
            self.assertIn(fragment, error, f"{body}: {error}")

    def test_mark_body(self) -> None:
        params, error = whitelist.validate_mark_body(b'{"ids": [1, 2], "starred": true}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"ids": ["1", "2"], "flagged": True})
        for body, fragment in [
            (b'{"ids": [1]}', "at least one of read, starred is required"),
            (b'{"ids": [1], "read": "yes"}', "read must be a boolean"),
            (b'{"ids": [1], "tags": ["x"], "read": true}', "unsupported field"),
            (b'{"ids": [1], "folderId": "f", "read": true}', "unsupported field"),
        ]:
            params, error = whitelist.validate_mark_body(body)
            self.assertIsNone(params, body)
            self.assertIn(fragment, error, f"{body}: {error}")

    def test_trash_body(self) -> None:
        params, error = whitelist.validate_trash_body(b'{"ids": [7, "8"]}')
        self.assertEqual(error, "")
        assert params is not None
        self.assertEqual(params, {"ids": ["7", "8"]})
        params, error = whitelist.validate_trash_body(b'{"ids": [1], "read": true}')
        self.assertIsNone(params)
        self.assertIn("unsupported field", error)
        params, error = whitelist.validate_trash_body(b'{"ids": []}')
        self.assertIsNone(params)
        self.assertIn("ids must be a non-empty array", error)

    def test_extract_recipients(self) -> None:
        params, _ = whitelist.validate_mail_body(
            b'{"to": ["A@B.c"], "cc": ["c@d.e"], "subject": "s", "body": "x"}'
        )
        assert params is not None
        self.assertEqual(whitelist.extract_recipients(params), ["a@b.c", "c@d.e"])


# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------


class TestConfig(unittest.TestCase):
    def test_defaults(self) -> None:
        env = {"PROXY_PORT": "", "COMMAND_TIMEOUT": "", "ALLOWED_SENDERS": "", "ATTACHMENT_MAX_BYTES": ""}
        with patch.dict(os.environ, env, clear=False):
            module = importlib.reload(config)
        self.assertEqual(module.PORT, 8090)
        self.assertEqual(module.COMMAND_TIMEOUT, 75)
        self.assertEqual(module.ALLOWED_SENDERS, frozenset())
        self.assertEqual(module.ATTACHMENT_MAX_BYTES, 26214400)

    def test_env_overrides(self) -> None:
        env = {
            "PROXY_PORT": "9999",
            "COMMAND_TIMEOUT": "5",
            "ALLOWED_SENDERS": "a@b.c, d@e.f",
            "ATTACHMENT_MAX_BYTES": "1024",
        }
        with patch.dict(os.environ, env):
            module = importlib.reload(config)
        self.assertEqual(module.PORT, 9999)
        self.assertEqual(module.COMMAND_TIMEOUT, 5)
        self.assertEqual(module.ALLOWED_SENDERS, frozenset({"a@b.c", "d@e.f"}))
        self.assertEqual(module.ATTACHMENT_MAX_BYTES, 1024)

    def test_validate_requires_all_secrets(self) -> None:
        for name in ("THUNDERBIRD_PROXY_TOKEN", "THUNDERBIRD_ADDON_TOKEN", "THUNDERBIRD_ADDON_SECRET"):
            with patch.object(config, name, ""), redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit):
                    config.validate_config()
        with (
            patch.object(config, "THUNDERBIRD_PROXY_TOKEN", "tok"),
            patch.object(config, "THUNDERBIRD_ADDON_TOKEN", "addon"),
            patch.object(config, "THUNDERBIRD_ADDON_SECRET", "secret"),
        ):
            config.validate_config()  # must not raise

    def tearDown(self) -> None:
        importlib.reload(config)


# ---------------------------------------------------------------------------
# Bridge
# ---------------------------------------------------------------------------


class TestBridge(unittest.TestCase):
    def setUp(self) -> None:
        self.bridge = Bridge()

    def test_submit_without_addon_is_504(self) -> None:
        with self.assertRaises(BridgeError) as ctx:
            self.bridge.submit("accounts.list", {})
        self.assertEqual(ctx.exception.status, 504)
        self.assertIn("not connected", ctx.exception.message)

    def test_hello_enables_roundtrip(self) -> None:
        self.bridge.hello({"addonVersion": "1.0"})
        thread = threading.Thread(target=self._serve_one, args=({"ok": True, "data": {"accounts": []}},))
        thread.start()
        result = self.bridge.submit("accounts.list", {})
        thread.join()
        self.assertEqual(result, {"accounts": []})

    def _serve_one(self, reply: dict[str, Any]) -> None:
        command = self.bridge.poll(wait=5)
        assert command is not None
        self.bridge.report(command["id"], reply["ok"], reply.get("data"), reply.get("error"))

    def test_error_result_is_502(self) -> None:
        self.bridge.hello({})
        thread = threading.Thread(target=self._serve_one, args=({"ok": False, "error": "no such folder"},))
        thread.start()
        with self.assertRaises(BridgeError) as ctx:
            self.bridge.submit("message.get", {"message_id": "x"})
        thread.join()
        self.assertEqual(ctx.exception.status, 502)
        self.assertEqual(ctx.exception.message, "no such folder")

    def test_timeout_is_504(self) -> None:
        self.bridge.hello({})
        with patch.object(config, "COMMAND_TIMEOUT", 0.2):
            with self.assertRaises(BridgeError) as ctx:
                self.bridge.submit("accounts.list", {})
        self.assertIn("timed out", ctx.exception.message)

    def test_poll_times_out_to_none(self) -> None:
        self.assertIsNone(self.bridge.poll(wait=0.05))

    def test_report_unknown_id(self) -> None:
        self.assertFalse(self.bridge.report("nope", True, {}, None))

    def test_status_shape(self) -> None:
        status = self.bridge.status()
        self.assertFalse(status["connected"])
        self.assertIsNone(status["lastSeen"])
        self.bridge.hello({"thunderbird": "153.0"})
        status = self.bridge.status()
        self.assertTrue(status["connected"])
        self.assertEqual(status["addon"]["thunderbird"], "153.0")


# ---------------------------------------------------------------------------
# Live HTTP server
# ---------------------------------------------------------------------------


class _FakeAddon(threading.Thread):
    """Minimal stand-in for the Thunderbird add-on: hello, then poll/execute."""

    def __init__(self, port: int, responder: Any = None) -> None:
        super().__init__(daemon=True)
        self.port = port
        self.responder = responder or (lambda command: {"ok": True, "data": {}})
        self.stop = threading.Event()
        self.seen: list[dict[str, Any]] = []

    def _request(self, method: str, path: str, body: Any = None) -> http.client.HTTPResponse:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=35)
        payload = json.dumps(body) if body is not None else None
        conn.request(method, path, body=payload, headers={"Authorization": f"Bearer {TEST_ADDON_TOKEN}"})
        return conn.getresponse()

    def run(self) -> None:
        self._request("POST", "/addon/hello", {"thunderbird": "153.0"}).read()
        while not self.stop.is_set():
            try:
                res = self._request("GET", "/addon/poll")
                payload = res.read()
                if res.status == 204:
                    continue
                if res.status != 200:
                    # A poll racing teardown sees the reverted token/bridge
                    # reject or return nothing — retire the thread quietly.
                    return
                command = json.loads(payload)
            except (OSError, ValueError):
                if self.stop.is_set():
                    return
                raise
            self.seen.append(command)
            reply = self.responder(command)
            self._request("POST", "/addon/result", {"id": command["id"], **reply})


class TestHTTPServer(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), ProxyHandler)
        cls.server.daemon_threads = True
        cls.port = cls.server.server_address[1]
        cls.serve_thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.serve_thread.start()

    @classmethod
    def tearDownClass(cls) -> None:
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self) -> None:
        # Retire the previous test's fake add-on before starting a new one:
        # its long-poll would otherwise race to steal this test's commands.
        if TestHTTPServer.last_addon is not None:
            TestHTTPServer.last_addon.stop.set()
            TestHTTPServer.last_addon.join(2)
        patch.object(config, "THUNDERBIRD_PROXY_TOKEN", TEST_TOKEN).start()
        patch.object(config, "THUNDERBIRD_ADDON_TOKEN", TEST_ADDON_TOKEN).start()
        patch.object(config, "THUNDERBIRD_ADDON_SECRET", TEST_ADDON_SECRET).start()
        patch.object(config, "ADDON_POLL_WAIT", 0.2).start()
        patch.object(server_module, "bridge", Bridge()).start()
        self.addCleanup(patch.stopall)
        self.addon: _FakeAddon | None = None

    last_addon: _FakeAddon | None = None

    def _request(self, method: str, path: str, body: Any = None, token: str | None = TEST_TOKEN) -> tuple[int, Any]:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        headers = {}
        if token is not None:
            headers["Authorization"] = f"Bearer {token}"
        payload = json.dumps(body) if body is not None else None
        if payload is not None:
            headers["Content-Type"] = "application/json"
        conn.request(method, path, body=payload, headers=headers)
        resp = conn.getresponse()
        data = resp.read()
        return resp.status, json.loads(data) if data else None

    def _raw(self, method: str, path: str, headers: dict[str, str] | None = None) -> tuple[int, dict[str, str]]:
        status, resp_headers, _ = self._raw_body(method, path, headers)
        return status, resp_headers

    def _raw_body(
        self, method: str, path: str, headers: dict[str, str] | None = None
    ) -> tuple[int, dict[str, str], str]:
        status, resp_headers, data = self._raw_bytes(method, path, headers)
        return status, resp_headers, data.decode()

    def _raw_bytes(
        self, method: str, path: str, headers: dict[str, str] | None = None
    ) -> tuple[int, dict[str, str], bytes]:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request(method, path, headers=headers or {})
        resp = conn.getresponse()
        return resp.status, dict(resp.headers), resp.read()

    def _start_addon(self, responder: Any = None) -> _FakeAddon:
        self.addon = _FakeAddon(self.port, responder)
        TestHTTPServer.last_addon = self.addon
        self.addon.start()
        self.addCleanup(self.addon.stop.set)
        # Wait until the hello lands so commands are never refused as offline.
        for _ in range(100):
            _, body = self._request("GET", "/status")
            if body and body["connected"]:
                break
            threading.Event().wait(0.02)
        else:
            self.fail("fake add-on did not register within 2s")
        return self.addon

    # -- token gate ---------------------------------------------------------

    def test_missing_token_401(self) -> None:
        status, body = self._request("GET", "/status", token=None)
        self.assertEqual(status, 401)
        self.assertEqual(body, {"error": "unauthorized"})

    def test_wrong_token_401(self) -> None:
        status, _ = self._request("GET", "/status", token="nope")
        self.assertEqual(status, 401)

    def test_addon_face_also_gated(self) -> None:
        status, _ = self._request("GET", "/addon/poll", token=None)
        self.assertEqual(status, 401)

    def test_agent_token_rejected_on_addon_face(self) -> None:
        status, _ = self._raw("GET", "/addon/poll", {"Authorization": f"Bearer {TEST_TOKEN}"})
        self.assertEqual(status, 401)

    def test_addon_token_rejected_on_agent_face(self) -> None:
        status, _ = self._raw("GET", "/status", {"Authorization": f"Bearer {TEST_ADDON_TOKEN}"})
        self.assertEqual(status, 401)

    # -- response signing (proxy -> add-on) -----------------------------------

    def _expected_proof(self, nonce: str, body: str) -> str:
        message = nonce.encode() + b"\n" + body.encode()
        return hmac.new(TEST_ADDON_SECRET.encode(), message, hashlib.sha256).hexdigest()

    def test_addon_status_signed(self) -> None:
        nonce = "abc123"
        status, headers, body = self._raw_body(
            "GET", "/addon/status", {"Authorization": f"Bearer {TEST_ADDON_TOKEN}", "X-Addon-Nonce": nonce}
        )
        self.assertEqual(status, 200)
        self.assertEqual(headers.get("X-Proxy-Proof"), self._expected_proof(nonce, body))

    def test_poll_empty_response_signed(self) -> None:
        nonce = "nonce-42"
        status, headers, _ = self._raw_body(
            "GET", "/addon/poll", {"Authorization": f"Bearer {TEST_ADDON_TOKEN}", "X-Addon-Nonce": nonce}
        )
        self.assertEqual(status, 204)
        self.assertEqual(headers.get("X-Proxy-Proof"), self._expected_proof(nonce, ""))

    def test_agent_face_not_signed(self) -> None:
        status, headers, _ = self._raw_body("GET", "/status", {"Authorization": f"Bearer {TEST_TOKEN}"})
        self.assertEqual(status, 200)
        self.assertNotIn("X-Proxy-Proof", headers)

    # -- CORS on the add-on face --------------------------------------------

    def test_preflight_allowed_on_addon_face(self) -> None:
        status, headers = self._raw("OPTIONS", "/addon/poll", {"Origin": "moz-extension://abc"})
        self.assertEqual(status, 204)
        self.assertEqual(headers["Access-Control-Allow-Origin"], "moz-extension://abc")
        self.assertIn("authorization", headers["Access-Control-Allow-Headers"].lower())
        self.assertIn("x-addon-nonce", headers["Access-Control-Allow-Headers"].lower())

    def test_preflight_refused_for_plain_origin(self) -> None:
        status, _ = self._raw("OPTIONS", "/status", {"Origin": "https://evil.example"})
        self.assertEqual(status, 501)

    def test_preflight_without_origin_501(self) -> None:
        status, _ = self._raw("OPTIONS", "/addon/poll", {})
        self.assertEqual(status, 501)

    def test_addon_responses_echo_moz_extension_origin(self) -> None:
        status, headers = self._raw(
            "GET", "/addon/poll", {"Origin": "moz-extension://abc", "Authorization": f"Bearer {TEST_ADDON_TOKEN}"}
        )
        self.assertEqual(status, 204)
        self.assertEqual(headers["Access-Control-Allow-Origin"], "moz-extension://abc")
        self.assertIn("X-Proxy-Proof", headers["Access-Control-Expose-Headers"])

    def test_moz_extension_origin_echoed_on_agent_face(self) -> None:
        headers = {"Origin": "moz-extension://abc", "Authorization": f"Bearer {TEST_TOKEN}"}
        status, resp_headers = self._raw("GET", "/status", headers)
        self.assertEqual(status, 200)
        self.assertEqual(resp_headers["Access-Control-Allow-Origin"], "moz-extension://abc")

    def test_plain_origin_gets_no_cors(self) -> None:
        headers = {"Origin": "https://evil.example", "Authorization": f"Bearer {TEST_TOKEN}"}
        status, resp_headers = self._raw("GET", "/status", headers)
        self.assertEqual(status, 200)
        self.assertNotIn("Access-Control-Allow-Origin", resp_headers)

    # -- routing ------------------------------------------------------------

    def test_unknown_path_404(self) -> None:
        status, body = self._request("GET", "/mail/nope/extra")
        self.assertEqual(status, 404)
        self.assertEqual(body, {"error": "endpoint not allowed"})

    def test_known_path_wrong_method_405(self) -> None:
        status, _ = self._request("POST", "/accounts")
        self.assertEqual(status, 405)

    def test_head_mirrors_status(self) -> None:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("HEAD", "/status", headers={"Authorization": f"Bearer {TEST_TOKEN}"})
        resp = conn.getresponse()
        self.assertEqual(resp.status, 200)
        self.assertEqual(resp.read(), b"")

    def test_status_reports_disconnected(self) -> None:
        status, body = self._request("GET", "/status")
        self.assertEqual(status, 200)
        assert body is not None
        self.assertFalse(body["connected"])

    def test_command_without_addon_504(self) -> None:
        status, body = self._request("GET", "/accounts")
        self.assertEqual(status, 504)
        assert body is not None
        self.assertIn("not connected", body["error"])

    # -- end-to-end with the fake add-on --------------------------------------

    def test_accounts_roundtrip(self) -> None:
        addon = self._start_addon(lambda c: {"ok": True, "data": {"accounts": [{"id": "acc1"}]}})
        status, body = self._request("GET", "/accounts")
        self.assertEqual(status, 200)
        assert body is not None
        self.assertEqual(body, {"accounts": [{"id": "acc1"}]})
        for _ in range(100):
            if addon.seen:
                break
            threading.Event().wait(0.02)
        self.assertEqual(addon.seen[0]["command"], "accounts.list")

    def test_send_forwards_params(self) -> None:
        addon = self._start_addon(lambda c: {"ok": True, "data": {"sent": True}})
        status, body = self._request(
            "POST", "/mail/send", {"to": ["someone@example.com"], "subject": "hi", "body": "there"}
        )
        self.assertEqual(status, 200)
        assert body is not None
        self.assertTrue(body["sent"])
        for _ in range(100):
            if addon.seen:
                break
            threading.Event().wait(0.02)
        params = addon.seen[0]["params"]
        self.assertEqual(params["to"], ["someone@example.com"])
        self.assertEqual(params["plainTextBody"], "there")

    def test_send_validation_400_names_field(self) -> None:
        self._start_addon()
        status, body = self._request("POST", "/mail/send", {"subject": "hi", "body": "x"})
        self.assertEqual(status, 400)
        assert body is not None
        self.assertIn("to is required", body["error"])

    def test_allowed_senders_403(self) -> None:
        self._start_addon()
        with patch.object(config, "ALLOWED_SENDERS", frozenset({"friend@example.com"})):
            status, body = self._request(
                "POST", "/mail/send", {"to": ["stranger@example.com"], "subject": "s", "body": "b"}
            )
        self.assertEqual(status, 403)
        assert body is not None
        self.assertIn("stranger@example.com", body["error"])

    def test_addon_error_maps_to_502(self) -> None:
        self._start_addon(lambda c: {"ok": False, "error": "no such folder"})
        status, body = self._request("GET", "/mail/123")
        self.assertEqual(status, 502)
        assert body is not None
        self.assertEqual(body["error"], "no such folder")

    def test_result_unknown_id_404(self) -> None:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request(
            "POST", "/addon/result",
            body=json.dumps({"id": "nope", "ok": True}),
            headers={"Authorization": f"Bearer {TEST_ADDON_TOKEN}"},
        )
        self.assertEqual(conn.getresponse().status, 404)

    def test_addon_unknown_path_404(self) -> None:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        conn.request("POST", "/addon/evil", headers={"Authorization": f"Bearer {TEST_ADDON_TOKEN}"})
        self.assertEqual(conn.getresponse().status, 404)

    def test_patch_validation_400(self) -> None:
        self._start_addon()
        status, body = self._request("PATCH", "/mail/123", {"delete": True})
        self.assertEqual(status, 400)
        assert body is not None
        self.assertIn("unsupported field", body["error"])

    def _wait_for_command(self) -> dict[str, Any]:
        assert self.addon is not None
        for _ in range(100):
            if self.addon.seen:
                return self.addon.seen[0]
            threading.Event().wait(0.02)
        self.fail("add-on never received a command")

    def test_folder_create_roundtrip(self) -> None:
        self._start_addon(lambda c: {"ok": True, "data": {"folder": {"id": "acc1/News", "name": "Newsletter"}}})
        status, body = self._request("POST", "/folders", {"name": "Newsletter", "parentFolderId": "acc1"})
        self.assertEqual(status, 200)
        assert body is not None
        self.assertEqual(body["folder"]["name"], "Newsletter")
        command = self._wait_for_command()
        self.assertEqual(command["command"], "folders.create")
        self.assertEqual(command["params"], {"name": "Newsletter", "folderId": "acc1"})

    def test_folder_create_validation_400(self) -> None:
        self._start_addon()
        status, body = self._request("POST", "/folders", {"parentFolderId": "acc1"})
        self.assertEqual(status, 400)
        assert body is not None
        self.assertIn("name is required", body["error"])

    def test_folder_rename_and_delete_roundtrips(self) -> None:
        self._start_addon(lambda c: {"ok": True, "data": {"folder": {"id": "acc1/News"}, "deleted": True}})
        status, _ = self._request("PATCH", "/folders/acc1%2FNews", {"name": "Archive"})
        self.assertEqual(status, 200)
        command = self._wait_for_command()
        self.assertEqual(command["command"], "folders.update")
        self.assertEqual(command["params"], {"folder_id": "acc1/News", "name": "Archive"})
        status, body = self._request("DELETE", "/folders/acc1%2FNews")
        self.assertEqual(status, 200)
        assert body is not None
        self.assertTrue(body["deleted"])
        for _ in range(100):
            if len(self.addon.seen) > 1:  # type: ignore[union-attr]
                break
            threading.Event().wait(0.02)
        else:
            self.fail("add-on never received the delete command")
        delete = self.addon.seen[1]  # type: ignore[index]
        self.assertEqual(delete["command"], "folders.delete")
        self.assertEqual(delete["params"], {"folder_id": "acc1/News"})

    def test_folder_delete_not_empty_is_502(self) -> None:
        self._start_addon(lambda c: {"ok": False, "error": "folder is not empty — move or trash its messages first"})
        status, body = self._request("DELETE", "/folders/acc1%2FNews")
        self.assertEqual(status, 502)
        assert body is not None
        self.assertIn("not empty", body["error"])

    def test_mail_move_roundtrip(self) -> None:
        self._start_addon(lambda c: {"ok": True, "data": {"moved": 2}})
        status, body = self._request("POST", "/mail/move", {"ids": [7, 8], "to": "acc1/News"})
        self.assertEqual(status, 200)
        assert body is not None
        self.assertEqual(body["moved"], 2)
        command = self._wait_for_command()
        self.assertEqual(command["command"], "messages.move")
        self.assertEqual(command["params"], {"ids": ["7", "8"], "to": "acc1/News"})

    def test_mail_move_validation_400(self) -> None:
        self._start_addon()
        status, body = self._request("POST", "/mail/move", {"ids": [], "to": "acc1/News"})
        self.assertEqual(status, 400)
        assert body is not None
        self.assertIn("ids", body["error"])

    def test_search_without_filter_400(self) -> None:
        # The README promises 400 for validation errors — the proxy checks the
        # filter requirement itself instead of letting the add-on's throw
        # surface as 502.
        status, body = self._request("GET", "/mail/search")
        self.assertEqual(status, 400)
        assert body is not None
        self.assertIn("at least one of", body["error"])

    def test_mail_mark_roundtrip(self) -> None:
        self._start_addon(lambda c: {"ok": True, "data": {"updated": 2}})
        status, body = self._request("POST", "/mail/mark", {"ids": [7, 8], "read": True})
        self.assertEqual(status, 200)
        assert body is not None
        self.assertEqual(body["updated"], 2)
        command = self._wait_for_command()
        self.assertEqual(command["command"], "messages.mark")
        self.assertEqual(command["params"], {"ids": ["7", "8"], "read": True})

    def test_mail_trash_roundtrip(self) -> None:
        self._start_addon(lambda c: {"ok": True, "data": {"trashed": 2}})
        status, body = self._request("POST", "/mail/trash", {"ids": [7, 8]})
        self.assertEqual(status, 200)
        assert body is not None
        self.assertEqual(body["trashed"], 2)
        command = self._wait_for_command()
        self.assertEqual(command["command"], "messages.trash")
        self.assertEqual(command["params"], {"ids": ["7", "8"]})

    # -- attachments ----------------------------------------------------------

    _AUTH = {"Authorization": f"Bearer {TEST_TOKEN}"}

    def test_attachment_download_is_raw_bytes(self) -> None:
        payload = bytes(range(256)) * 4
        b64 = base64.b64encode(payload).decode()
        self._start_addon(lambda c: {"ok": True, "data": {"data": b64, "contentType": "application/pdf"}})
        status, headers, data = self._raw_bytes("GET", "/mail/7/attachments/1.2", self._AUTH)
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "application/pdf")
        self.assertEqual(data, payload)  # byte-for-byte, not JSON base64
        command = self._wait_for_command()
        self.assertEqual(command["command"], "message.attachment")
        self.assertEqual(
            command["params"],
            {"message_id": "7", "part_name": "1.2", "maxBytes": config.ATTACHMENT_MAX_BYTES},
        )

    def test_attachment_download_head_dispatches_without_body(self) -> None:
        b64 = base64.b64encode(b"attachment bytes").decode()
        self._start_addon(lambda c: {"ok": True, "data": {"data": b64}})
        status, headers, data = self._raw_bytes("HEAD", "/mail/7/attachments/1", self._AUTH)
        self.assertEqual(status, 200)
        self.assertEqual(data, b"")
        self.assertEqual(headers.get("Content-Length"), str(len(b"attachment bytes")))
        command = self._wait_for_command()  # HEAD mirrors GET — the command ran
        self.assertEqual(command["command"], "message.attachment")

    def test_attachment_download_octet_stream_without_content_type(self) -> None:
        b64 = base64.b64encode(b"x").decode()
        self._start_addon(lambda c: {"ok": True, "data": {"data": b64}})
        status, headers, _ = self._raw_bytes("GET", "/mail/7/attachments/1", self._AUTH)
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "application/octet-stream")

    def test_attachment_download_without_token_401_and_no_dispatch(self) -> None:
        addon = self._start_addon()
        status, _, _ = self._raw_bytes("GET", "/mail/7/attachments/1", {})
        self.assertEqual(status, 401)
        status, _, _ = self._raw_bytes("GET", "/mail/7/attachments/1", {"Authorization": "Bearer wrong"})
        self.assertEqual(status, 401)
        self.assertEqual(addon.seen, [])  # the gate runs before any dispatch

    def test_attachment_download_addon_error_names_the_cap(self) -> None:
        # AC-9: the size of a stored attachment is only knowable add-on-side,
        # so the cap failure is the uniform 502 carrying its message.
        self._start_addon(
            lambda c: {
                "ok": False,
                "error": "attachment 'big.zip' is 40000000 bytes, over the 26214400-byte ATTACHMENT_MAX_BYTES cap",
            }
        )
        status, headers, data = self._raw_bytes("GET", "/mail/7/attachments/1", self._AUTH)
        self.assertEqual(status, 502)
        self.assertEqual(headers["Content-Type"], "application/json")
        self.assertIn("ATTACHMENT_MAX_BYTES", json.loads(data)["error"])

    def test_attachment_download_malformed_result_is_502(self) -> None:
        self._start_addon(lambda c: {"ok": True, "data": {"nothing": True}})
        status, _, data = self._raw_bytes("GET", "/mail/7/attachments/1", self._AUTH)
        self.assertEqual(status, 502)
        self.assertIn("no attachment data", json.loads(data)["error"])

    def test_attachment_download_reflects_only_a_header_safe_content_type(self) -> None:
        # The bridge's contentType is the only value written verbatim into the
        # agent's response headers — CRLF there would inject a whole response.
        payload = b"real body"
        b64 = base64.b64encode(payload).decode()
        self._start_addon(
            lambda c: {"ok": True, "data": {"data": b64, "contentType": "text/plain\r\nX-Injected: 1\r\n\r\nINJECTED"}}
        )
        status, headers, data = self._raw_bytes("GET", "/mail/7/attachments/1", self._AUTH)
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "application/octet-stream")
        self.assertNotIn("X-Injected", headers)
        self.assertEqual(data, payload)  # exactly one header block — nothing injected ahead of the body

    def test_attachment_download_refuses_an_oversized_result_proxy_side(self) -> None:
        # The add-on checks the manifest size; the proxy re-checks its own cap
        # on the decoded bytes, so "bounded by ATTACHMENT_MAX_BYTES" holds even
        # against an add-on that does not cooperate.
        b64 = base64.b64encode(b"x" * 2048).decode()
        self._start_addon(lambda c: {"ok": True, "data": {"data": b64}})
        with patch.object(config, "ATTACHMENT_MAX_BYTES", 1024):
            status, _, data = self._raw_bytes("GET", "/mail/7/attachments/1", self._AUTH)
        self.assertEqual(status, 502)
        assert data is not None
        self.assertIn("ATTACHMENT_MAX_BYTES", json.loads(data)["error"])

    def test_attachment_send_over_cap_refused_before_dispatch(self) -> None:
        addon = self._start_addon(lambda c: {"ok": True, "data": {"sent": True}})
        blob = base64.b64encode(b"x" * 2048).decode()
        att = {"name": "a.bin", "data": blob}
        body = {"to": ["a@b.c"], "subject": "s", "body": "x"}
        with patch.object(config, "ATTACHMENT_MAX_BYTES", 3000):
            status, resp = self._request("POST", "/mail/send", {**body, "attachments": [att, {**att, "name": "b.bin"}]})
            self.assertEqual(status, 400)
            assert resp is not None
            self.assertIn("b.bin", resp["error"])
            self.assertEqual(addon.seen, [])  # nothing entered the queue
            status, _ = self._request("POST", "/mail/send", {**body, "attachments": [att]})
            self.assertEqual(status, 200)  # one below the cap alone still passes
        command = self._wait_for_command()
        self.assertEqual(command["params"]["attachments"], [{"name": "a.bin", "data": blob}])

    def test_attachment_download_serves_every_concurrent_client_byte_identical(self) -> None:
        payload = bytes(range(256)) * 8
        b64 = base64.b64encode(payload).decode()
        self._start_addon(lambda c: {"ok": True, "data": {"data": b64, "contentType": "application/pdf"}})
        results: list[tuple[int, str, bytes]] = []
        lock = threading.Lock()

        def download() -> None:
            status, headers, data = self._raw_bytes("GET", "/mail/7/attachments/1.2", self._AUTH)
            with lock:
                results.append((status, headers.get("Content-Type", ""), data))

        threads = [threading.Thread(target=download) for _ in range(8)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(15)
        self.assertEqual(results, [(200, "application/pdf", payload)] * 8)

    def test_attachment_download_head_mirrors_an_error_status_without_body(self) -> None:
        self._start_addon(lambda c: {"ok": False, "error": "attachment not found: part 9 of message 7"})
        status, headers, data = self._raw_bytes("HEAD", "/mail/7/attachments/9", self._AUTH)
        self.assertEqual(status, 502)
        self.assertEqual(data, b"")
        self.assertEqual(headers["Content-Type"], "application/json")

    def test_attachment_route_serves_only_get_and_head(self) -> None:
        for method in ("POST", "PATCH", "DELETE"):
            status, _ = self._request(method, "/mail/7/attachments/1.2")
            self.assertEqual(status, 405, method)

    def test_attachment_route_refuses_encoded_dots_and_extra_segments(self) -> None:
        for path in (
            "/mail/7/attachments",  # the collection is not a route
            "/mail/7/attachments/",  # a trailing slash is not a part name
            "/mail/7/attachments/1%2e2",  # %2e never becomes a separator or a dot here
            "/mail/7/attachments/1%2E2",
            "/mail/7/attachments/1%252e2",  # double encoding stays one opaque segment
            "/mail/7/attachments/1.",
            "/mail/7/attachments/1..2",
            "/mail/7/attachments/1;2",
            "/mail/7/attachments/-1",
            "/mail/7/attachments/+1.2",
            "/mail/7/attachments/1.2%20",  # a trailing space is not part of a part name
            "/mail/7/attachments/1.2%2f3",  # an encoded slash never reaches the pattern as one
            "/mail/7/attachments/1.2%00",
            "/mail/7/attachments/../../etc/passwd",
            "/mail/7/attachments/1.2/extra",
            "/mail/7/attachments//1.2",
            "/mail/7//attachments/1.2",
            "/mail/7/ATTACHMENTS/1.2",  # the table is case-sensitive
        ):
            status, _ = self._request("GET", path)
            self.assertEqual(status, 404, path)

    def test_attachment_download_takes_its_params_from_the_path_only(self) -> None:
        # The route declares no query parameters, so none are merged: a query
        # cannot retarget a download at another message or part.
        b64 = base64.b64encode(b"bytes").decode()
        self._start_addon(lambda c: {"ok": True, "data": {"data": b64}})
        status, _, _ = self._raw_bytes(
            "GET", "/mail/7/attachments/1.2?message_id=999&part_name=9.9&maxBytes=1", self._AUTH
        )
        self.assertEqual(status, 200)
        command = self._wait_for_command()
        self.assertEqual(
            command["params"], {"message_id": "7", "part_name": "1.2", "maxBytes": config.ATTACHMENT_MAX_BYTES}
        )

    # -- logging ------------------------------------------------------------

    def test_log_line_format(self) -> None:
        capture = _LogCapture()
        config.logger.addHandler(capture)
        try:
            self._request("GET", "/status")
            # The handler logs after the response bytes go out, so the record
            # can land a moment after the client sees the reply.
            lines: list[str] = []
            for _ in range(50):
                lines = [r.getMessage() for r in capture.records]
                if any("GET /status 200 from 127.0.0.1" in line for line in lines):
                    break
                threading.Event().wait(0.02)
        finally:
            config.logger.removeHandler(capture)
        self.assertTrue(any("GET /status 200 from 127.0.0.1" in line for line in lines), lines)

    def test_hello_log_carries_addon_version(self) -> None:
        capture = _LogCapture()
        config.logger.addHandler(capture)
        try:
            self._request("POST", "/addon/hello", {"addonVersion": "9.9"}, token=TEST_ADDON_TOKEN)
            lines: list[str] = []
            for _ in range(50):
                lines = [r.getMessage() for r in capture.records]
                if any("hello version=9.9" in line for line in lines):
                    break
                threading.Event().wait(0.02)
        finally:
            config.logger.removeHandler(capture)
        self.assertTrue(any("hello version=9.9" in line for line in lines), lines)

    def test_shutdown_handler(self) -> None:
        probe = http.server.ThreadingHTTPServer(("127.0.0.1", 0), ProxyHandler)
        serve = threading.Thread(target=probe.serve_forever, daemon=True)
        serve.start()
        done = threading.Event()
        real_shutdown = probe.shutdown

        def wrapped() -> None:
            real_shutdown()
            done.set()

        probe.shutdown = wrapped  # type: ignore[method-assign]
        _shutdown(probe, 15, None)
        self.assertTrue(done.wait(2))
        serve.join(2)
        probe.server_close()


if __name__ == "__main__":  # pragma: no cover
    unittest.main()
