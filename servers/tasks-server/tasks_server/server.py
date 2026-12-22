#!/usr/bin/env python3
"""Tasks server that CRUDs tasks stored as markdown files with YAML frontmatter.

REST endpoints:
  GET    /tasks              — list tasks (optional ?project=, ?status= filters)
  GET    /tasks/{id}         — get a single task by ID
  POST   /tasks              — create a new task
  PATCH  /tasks/{id}         — update a task (partial update)
  DELETE /tasks/{id}         — delete a task
  GET    /projects           — list all projects
  POST   /projects           — create a new project
  GET    /admin/tokens            — list agent token metadata (auth-enabled mode only)
  POST   /admin/tokens            — mint an agent token (admin bearer)
  GET    /admin/tokens/{id}/token — reveal one token's plaintext (admin bearer)
  DELETE /admin/tokens/{id}       — revoke an agent token (admin bearer)

With ADMIN_TOKEN set, every data route additionally requires a Bearer token
scoped to the target project; the UI's static assets load unauthenticated.
"""

from __future__ import annotations

import http.server
import json
import os
import re
import signal
import threading
from datetime import datetime
from urllib.parse import parse_qs, urlparse

from . import auth
from .config import BIND_HOST, PORT, init_tasks_dir, log_auth_state, logger
from .storage import (
    VALID_PRIORITIES,
    VALID_STATUSES,
    create_project,
    create_task,
    delete_task,
    get_task,
    list_projects,
    list_tasks,
    update_task,
    valid_project_name,
)
from .whitelist import is_allowed_endpoint

# ---------------------------------------------------------------------------
# Logging helper
# ---------------------------------------------------------------------------


def _log(method: str, path: str, status: int, client_ip: str = "") -> None:
    msg = f"{method} {path} {status}"
    if client_ip:
        msg = f"{msg} from {client_ip}"
    logger.info(msg)


def _shutdown(server: http.server.HTTPServer, signum: int, frame: object) -> None:
    """Gracefully shut down the HTTP server on SIGTERM/SIGINT.

    ``server.shutdown()`` waits for the ``serve_forever()`` loop to exit, so
    it must not run on the signal handler's own (main) thread — that
    deadlocks. Hand it to a short-lived thread instead.
    """
    threading.Thread(target=server.shutdown, daemon=True).start()


# ---------------------------------------------------------------------------
# Request handler
# ---------------------------------------------------------------------------


_DUE_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}\Z")


def _field_type_error(body: dict) -> str | None:
    """Error message when a request-body field has a type storage can't use.

    Storage would otherwise crash mid-write (e.g. ``title.lower()`` on an
    int), dropping the connection without a response or a log line.
    """
    if "title" in body and (not isinstance(body["title"], str) or not body["title"].strip()):
        return "title must be a non-empty string"
    if "description" in body and not isinstance(body["description"], str):
        return "description must be a string"
    if "due_date" in body and body["due_date"] is not None:
        if not isinstance(body["due_date"], str):
            return "due_date must be a string or null"
        if not _DUE_DATE_RE.match(body["due_date"]):
            return "due_date must be a YYYY-MM-DD string or null"
        try:
            datetime.strptime(body["due_date"], "%Y-%m-%d")
        except ValueError:
            return "due_date must be a YYYY-MM-DD string or null"
    if "tags" in body and (
        not isinstance(body["tags"], list) or not all(isinstance(t, str) for t in body["tags"])
    ):
        return "tags must be a list of strings"
    return None


_TASK_ID_RE = re.compile(r"^/tasks/(\d+)$")
_ADMIN_TOKEN_ID_RE = re.compile(r"^/admin/tokens/([0-9a-f]+)$")
_ADMIN_TOKEN_REVEAL_RE = re.compile(r"^/admin/tokens/([0-9a-f]+)/token$")


def _is_static_path(path: str) -> bool:
    return path == "/ui" or path.startswith(("/css/", "/js/"))


class ProxyHandler(http.server.BaseHTTPRequestHandler):
    """Handle requests to the tasks server endpoints."""

    _token_scope: list[str] | None = None

    def _denied_scope(self, method: str, project: str) -> bool:
        """Log and answer 403 when the request's scope excludes ``project``."""
        scope = self._token_scope
        if scope is not None and not auth.scope_allows(scope, project):
            _log(method, self.path, 403, self.client_address[0])
            self._send_json(403, {"error": f"project out of scope: {project!r}"})
            return True
        return False

    def _send_json(self, status: int, data: dict | list) -> None:
        body = json.dumps(data, indent=2, default=str).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _read_body(self) -> tuple[dict | None, str]:
        """Read and parse a JSON object request body.

        Returns ``(body, error)``. A malformed ``Content-Length``, invalid
        JSON, or a JSON value that is not an object yields ``(None, reason)``
        so every caller answers 400 instead of crashing on ``.get()``.
        """
        try:
            content_length = int(self.headers.get("Content-Length", 0))
        except ValueError:
            return None, "invalid Content-Length header"
        if content_length < 0:
            return None, "invalid Content-Length header"
        raw_body = self.rfile.read(content_length) if content_length > 0 else b"{}"
        try:
            payload = json.loads(raw_body)
        except json.JSONDecodeError:
            return None, "invalid JSON body"
        if not isinstance(payload, dict):
            return None, "body must be a JSON object"
        return payload, ""

    def _handle_tasks_list(self, params: dict) -> None:
        """Handle GET /tasks."""
        project = params.get("project", [None])[0]
        status = params.get("status", [None])[0]
        if project is not None and not valid_project_name(project):
            _log("GET", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": "invalid project filter"})
            return
        if project is not None and self._denied_scope("GET", project):
            return
        tasks = list_tasks(project=project, status=status)
        if self._token_scope is not None:
            tasks = [t for t in tasks if auth.scope_allows(self._token_scope, str(t.get("project", "")))]
        _log("GET", self.path, 200, self.client_address[0])
        self._send_json(200, {"tasks": tasks, "count": len(tasks)})

    def _handle_task_get(self, task_id: int) -> None:
        """Handle GET /tasks/{id}."""
        task = get_task(task_id)
        if task is None:
            _log("GET", self.path, 404, self.client_address[0])
            self._send_json(404, {"error": f"task {task_id} not found"})
            return
        if self._denied_scope("GET", str(task.get("project", ""))):
            return
        _log("GET", self.path, 200, self.client_address[0])
        self._send_json(200, {"task": task})

    def _handle_task_create(self) -> None:
        """Handle POST /tasks."""
        body, body_error = self._read_body()
        if body is None:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": body_error})
            return

        title = body.get("title")
        if not title:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": "missing required field: title"})
            return

        status = body.get("status", "open")
        if not isinstance(status, str) or status not in VALID_STATUSES:
            _log("POST", self.path, 400, self.client_address[0])
            expected = ", ".join(sorted(VALID_STATUSES))
            self._send_json(400, {"error": f"invalid status: {status!r} (expected one of: {expected})"})
            return

        priority = body.get("priority", "medium")
        if not isinstance(priority, str) or priority not in VALID_PRIORITIES:
            _log("POST", self.path, 400, self.client_address[0])
            expected = ", ".join(sorted(VALID_PRIORITIES))
            self._send_json(400, {"error": f"invalid priority: {priority!r} (expected one of: {expected})"})
            return

        project = body.get("project", "default")
        if not valid_project_name(project):
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": f"invalid project name: {project!r}"})
            return

        if self._denied_scope("POST", project):
            return

        type_error = _field_type_error(body)
        if type_error:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": type_error})
            return

        try:
            task = create_task(
                title=title,
                project=project,
                status=status,
                priority=priority,
                due_date=body.get("due_date"),
                tags=body.get("tags"),
                description=body.get("description", ""),
            )
        except ValueError as exc:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": str(exc)})
            return
        _log("POST", self.path, 201, self.client_address[0])
        self._send_json(201, {"task": task})

    def _handle_task_update(self, task_id: int) -> None:
        """Handle PATCH /tasks/{id}."""
        body, body_error = self._read_body()
        if body is None:
            _log("PATCH", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": body_error})
            return

        if "status" in body and (not isinstance(body["status"], str) or body["status"] not in VALID_STATUSES):
            _log("PATCH", self.path, 400, self.client_address[0])
            expected = ", ".join(sorted(VALID_STATUSES))
            self._send_json(400, {"error": f"invalid status: {body['status']!r} (expected one of: {expected})"})
            return

        if "priority" in body and (not isinstance(body["priority"], str) or body["priority"] not in VALID_PRIORITIES):
            _log("PATCH", self.path, 400, self.client_address[0])
            expected = ", ".join(sorted(VALID_PRIORITIES))
            self._send_json(400, {"error": f"invalid priority: {body['priority']!r} (expected one of: {expected})"})
            return

        type_error = _field_type_error(body)
        if type_error:
            _log("PATCH", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": type_error})
            return

        new_project = body.get("project")
        if new_project is not None and (not isinstance(new_project, str) or new_project.strip()):
            if not valid_project_name(new_project):
                _log("PATCH", self.path, 400, self.client_address[0])
                self._send_json(400, {"error": f"invalid project name: {new_project!r}"})
                return

        if self._token_scope is not None:
            existing = get_task(task_id)
            if existing is None:
                _log("PATCH", self.path, 404, self.client_address[0])
                self._send_json(404, {"error": f"task {task_id} not found"})
                return
            if self._denied_scope("PATCH", str(existing.get("project", ""))):
                return
            if isinstance(new_project, str) and new_project.strip():
                if self._denied_scope("PATCH", new_project.strip()):
                    return

        try:
            task = update_task(task_id, body)
        except ValueError as exc:
            _log("PATCH", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": str(exc)})
            return
        if task is None:
            _log("PATCH", self.path, 404, self.client_address[0])
            self._send_json(404, {"error": f"task {task_id} not found"})
            return
        _log("PATCH", self.path, 200, self.client_address[0])
        self._send_json(200, {"task": task})

    def _handle_task_delete(self, task_id: int) -> None:
        """Handle DELETE /tasks/{id}."""
        if self._token_scope is not None:
            existing = get_task(task_id)
            if existing is None:
                _log("DELETE", self.path, 404, self.client_address[0])
                self._send_json(404, {"error": f"task {task_id} not found"})
                return
            if self._denied_scope("DELETE", str(existing.get("project", ""))):
                return
        if not delete_task(task_id):
            _log("DELETE", self.path, 404, self.client_address[0])
            self._send_json(404, {"error": f"task {task_id} not found"})
            return
        _log("DELETE", self.path, 200, self.client_address[0])
        self._send_json(200, {"deleted": True, "id": task_id})

    def _handle_projects_list(self) -> None:
        """Handle GET /projects."""
        projects = list_projects()
        if self._token_scope is not None:
            projects = auth.filter_scoped(self._token_scope, projects)
        _log("GET", self.path, 200, self.client_address[0])
        self._send_json(200, {"projects": projects, "count": len(projects)})

    def _handle_projects_create(self) -> None:
        """Handle POST /projects."""
        body, body_error = self._read_body()
        if body is None:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": body_error})
            return

        name = body.get("name")
        if not name or not isinstance(name, str):
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": "missing required field: name"})
            return

        name = name.strip()
        if not name:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": "project name cannot be empty"})
            return

        if not valid_project_name(name):
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": f"invalid project name: {name!r} "
                                           "(single path segment: alnum, then alnum, spaces, '-', '_', '.')"})
            return

        if self._denied_scope("POST", name):
            return

        try:
            create_project(name)
        except ValueError as exc:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": str(exc)})
            return
        _log("POST", self.path, 201, self.client_address[0])
        self._send_json(201, {"project": name})

    def _handle_admin_tokens_list(self) -> None:
        """Handle GET /admin/tokens."""
        tokens = auth.list_tokens()
        _log("GET", self.path, 200, self.client_address[0])
        self._send_json(200, {"tokens": tokens, "count": len(tokens)})

    def _handle_admin_token_reveal(self, token_id: str) -> None:
        """Handle GET /admin/tokens/{id}/token."""
        found, plaintext = auth.reveal_token(token_id)
        if not found:
            _log("GET", self.path, 404, self.client_address[0])
            self._send_json(404, {"error": f"token {token_id} not found"})
            return
        if plaintext is None:
            _log("GET", self.path, 409, self.client_address[0])
            self._send_json(409, {"error": "token not recoverable"})
            return
        _log("GET", self.path, 200, self.client_address[0])
        self._send_json(200, {"token": plaintext})

    def _handle_admin_tokens_create(self) -> None:
        """Handle POST /admin/tokens."""
        body, body_error = self._read_body()
        if body is None:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": body_error})
            return

        name = body.get("name")
        if not isinstance(name, str) or not name.strip():
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": "name must be a non-empty string"})
            return
        name = name.strip()
        if not valid_project_name(name):
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": f"invalid token name: {name!r}"})
            return

        projects = body.get("projects")
        if not isinstance(projects, list) or not projects or not all(isinstance(p, str) for p in projects):
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": "projects must be a non-empty list of strings"})
            return
        if auth.WILDCARD in projects and len(projects) > 1:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": '"*" cannot be combined with other projects'})
            return
        for project in projects:
            if project != auth.WILDCARD and not valid_project_name(project):
                _log("POST", self.path, 400, self.client_address[0])
                self._send_json(400, {"error": f"invalid project name: {project!r}"})
                return

        try:
            result = auth.mint_token(name, projects)
        except OSError as exc:
            logger.warning("token store write failed (%s)", exc)
            _log("POST", self.path, 500, self.client_address[0])
            self._send_json(500, {"error": "could not write token store"})
            return
        if result is None:
            _log("POST", self.path, 400, self.client_address[0])
            self._send_json(400, {"error": f"token name already exists: {name!r}"})
            return
        record, plaintext = result
        _log("POST", self.path, 201, self.client_address[0])
        self._send_json(201, {**record, "token": plaintext})

    def _handle_admin_token_delete(self, token_id: str) -> None:
        """Handle DELETE /admin/tokens/{id}."""
        try:
            revoked = auth.revoke_token(token_id)
        except OSError as exc:
            logger.warning("token store write failed (%s)", exc)
            _log("DELETE", self.path, 500, self.client_address[0])
            self._send_json(500, {"error": "could not write token store"})
            return
        if not revoked:
            _log("DELETE", self.path, 404, self.client_address[0])
            self._send_json(404, {"error": f"token {token_id} not found"})
            return
        _log("DELETE", self.path, 204, self.client_address[0])
        self.send_response(204)
        self.end_headers()

    def _serve_static(self, path: str, content_type: str) -> None:
        """Serve a static file from the ui/ directory.

        The resolved target must stay inside ui/ — path-traversal attempts
        (``..`` segments smuggled through the /css/ and /js/ prefixes) are
        refused with 404, same as a missing file.
        """
        ui_root = os.path.realpath(os.path.join(os.path.dirname(os.path.dirname(__file__)), "ui"))
        ui_path = os.path.realpath(os.path.join(ui_root, path))
        if not ui_path.startswith(ui_root + os.sep):
            _log("GET", self.path, 404, self.client_address[0])
            self._send_json(404, {"error": "file not found"})
            return
        try:
            with open(ui_path, "rb") as f:
                content = f.read()
        except OSError:
            _log("GET", self.path, 404, self.client_address[0])
            self._send_json(404, {"error": "file not found"})
            return
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)
        _log("GET", self.path, 200, self.client_address[0])

    def _handle_ui(self) -> None:
        """Handle GET /ui — serve the HTML UI."""
        self._serve_static("index.html", "text/html; charset=utf-8")

    def _handle_static(self) -> None:
        """Handle GET /css/* and /js/* — serve static assets.

        The query string is stripped first (cache-busting ``?v=…``), so GET
        opens the same file ``_handle_head``/``_static_status`` stats.
        """
        path = self.path.split("?")[0]
        if path.startswith("/css/"):
            self._serve_static(path.lstrip("/"), "text/css; charset=utf-8")
        else:
            self._serve_static(path.lstrip("/"), "application/javascript")

    def _handle_head(self, path: str) -> None:
        """Handle HEAD — mirror the status GET would return, without a body."""
        scope = self._token_scope
        if path == "/tasks":
            project = parse_qs(urlparse(self.path).query).get("project", [None])[0]
            if project is not None and not valid_project_name(project):
                status, ct = 400, "application/json"
            elif project is not None and scope is not None and not auth.scope_allows(scope, project):
                status, ct = 403, "application/json"
            else:
                status, ct = 200, "application/json"
        elif path == "/projects":
            status, ct = 200, "application/json"
        elif path == "/admin/tokens":
            status, ct = 200, "application/json"
        elif (am := _ADMIN_TOKEN_REVEAL_RE.match(path)):
            found, plaintext = auth.reveal_token(am.group(1))
            status = 200 if (found and plaintext is not None) else (404 if not found else 409)
            ct = "application/json"
        elif path == "/ui":
            status, ct = self._static_status("index.html"), "text/html; charset=utf-8"
        elif path.startswith("/css/"):
            status, ct = self._static_status(path.lstrip("/")), "text/css; charset=utf-8"
        elif path.startswith("/js/"):
            status, ct = self._static_status(path.lstrip("/")), "application/javascript"
        elif (m := _TASK_ID_RE.match(path)):
            task = get_task(int(m.group(1)))
            if task is None:
                status, ct = 404, "application/json"
            elif scope is not None and not auth.scope_allows(scope, str(task.get("project", ""))):
                status, ct = 403, "application/json"
            else:
                status, ct = 200, "application/json"
        else:
            status, ct = 404, ""
        _log("HEAD", self.path, status, self.client_address[0])
        self.send_response(status)
        if ct:
            self.send_header("Content-Type", ct)
        self.end_headers()

    def _static_status(self, rel: str) -> int:
        """200 when the ui/ asset exists as a readable file, else 404."""
        ui_root = os.path.realpath(os.path.join(os.path.dirname(os.path.dirname(__file__)), "ui"))
        ui_path = os.path.realpath(os.path.join(ui_root, rel))
        if not ui_path.startswith(ui_root + os.sep) or not os.path.isfile(ui_path):
            return 404
        return 200

    def _proxy(self, method: str) -> None:
        raw_path = self.path
        path = raw_path.split("?")[0]

        if not is_allowed_endpoint(path, auth.auth_enabled()):
            _log(method, raw_path, 404, self.client_address[0])
            self._send_json(404, {"error": "endpoint not found"})
            return

        self._token_scope = None
        if auth.auth_enabled() and not _is_static_path(path):
            authorization = self.headers.get("authorization", "")
            if path.startswith("/admin/"):
                if not auth.check_admin(authorization):
                    _log(method, raw_path, 401, self.client_address[0])
                    self._send_json(401, {"error": "unauthorized"})
                    return
            elif auth.check_admin(authorization):
                self._token_scope = [auth.WILDCARD]
            else:
                record = auth.lookup_token(authorization)
                if record is None:
                    _log(method, raw_path, 401, self.client_address[0])
                    self._send_json(401, {"error": "unauthorized"})
                    return
                projects = record.get("projects")
                self._token_scope = projects if isinstance(projects, list) else []

        params = parse_qs(urlparse(raw_path).query)

        match method:
            case "HEAD":
                self._handle_head(path)
            case "GET":
                match path:
                    case "/tasks":
                        self._handle_tasks_list(params)
                    case "/projects":
                        self._handle_projects_list()
                    case "/admin/tokens":
                        self._handle_admin_tokens_list()
                    case "/ui":
                        self._handle_ui()
                    case _ if path.startswith(("/css/", "/js/")):
                        self._handle_static()
                    case _:
                        am = _ADMIN_TOKEN_REVEAL_RE.match(path)
                        if am:
                            self._handle_admin_token_reveal(am.group(1))
                            return
                        m = _TASK_ID_RE.match(path)
                        if m:
                            self._handle_task_get(int(m.group(1)))
                        else:
                            _log("GET", raw_path, 404, self.client_address[0])
                            self._send_json(404, {"error": "not found"})
            case "POST":
                match path:
                    case "/tasks":
                        self._handle_task_create()
                    case "/projects":
                        self._handle_projects_create()
                    case "/admin/tokens":
                        self._handle_admin_tokens_create()
                    case _:
                        _log("POST", raw_path, 404, self.client_address[0])
                        self._send_json(404, {"error": "not found"})
            case "PATCH":
                m = _TASK_ID_RE.match(path)
                if m:
                    self._handle_task_update(int(m.group(1)))
                else:
                    _log("PATCH", raw_path, 404, self.client_address[0])
                    self._send_json(404, {"error": "not found"})
            case "DELETE":
                am = _ADMIN_TOKEN_ID_RE.match(path)
                if am:
                    self._handle_admin_token_delete(am.group(1))
                    return
                m = _TASK_ID_RE.match(path)
                if m:
                    self._handle_task_delete(int(m.group(1)))
                else:
                    _log("DELETE", raw_path, 404, self.client_address[0])
                    self._send_json(404, {"error": "not found"})
            case _:
                _log(method, raw_path, 405, self.client_address[0])
                self._send_json(405, {"error": "method not allowed"})

    def do_GET(self) -> None:
        self._proxy("GET")

    def do_HEAD(self) -> None:
        self._proxy("HEAD")

    def do_POST(self) -> None:
        self._proxy("POST")

    def do_PATCH(self) -> None:
        self._proxy("PATCH")

    def do_PUT(self) -> None:
        self._proxy("PUT")

    def do_DELETE(self) -> None:
        self._proxy("DELETE")

    def log_message(self, format: str, *args: object) -> None:
        """Override to silence the default access log (we use _log instead)."""
        pass


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

if __name__ == "__main__":
    init_tasks_dir()
    log_auth_state()

    server = http.server.ThreadingHTTPServer((BIND_HOST, PORT), ProxyHandler)
    server.daemon_threads = True
    logger.info("Tasks server listening on %s:%d", BIND_HOST, PORT)
    logger.info("  GET    /tasks              — list tasks")
    logger.info("  GET    /tasks/{id}         — get a task")
    logger.info("  POST   /tasks              — create a task")
    logger.info("  PATCH  /tasks/{id}         — update a task")
    logger.info("  DELETE /tasks/{id}         — delete a task")
    logger.info("  GET    /projects           — list projects")
    if auth.auth_enabled():
        logger.info("  GET    /admin/tokens       — list agent tokens")
        logger.info("  POST   /admin/tokens       — mint an agent token")
        logger.info("  DELETE /admin/tokens/{id}  — revoke an agent token")

    signal.signal(signal.SIGTERM, lambda s, f: _shutdown(server, s, f))
    signal.signal(signal.SIGINT, lambda s, f: _shutdown(server, s, f))

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    server.server_close()
