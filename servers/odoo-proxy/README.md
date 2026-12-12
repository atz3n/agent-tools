# Odoo Proxy

A lightweight application server that exposes task (project task) information from an Odoo instance. Manages the Odoo authentication session internally and exposes simple REST endpoints.

## Endpoints

| Method | Path | Description |
|--------|------|-------------|
| GET | `/task/data?id=<task_id>` | Task fields via `project.task.web_read` |
| GET | `/task/messages?id=<id>` | Thread messages via `mail.thread.messages` |
| POST | `/task/message?id=<id>` | Post a note to a thread via Odoo's `/mail/message/post` route |

All other endpoints return **404 Not Found**.

> **Note:** Only the HTTP methods listed in the table above are supported (GET, POST). Other methods — including HEAD — return 405 Method Not Allowed. OPTIONS and TRACE are not implemented and return 501 from the HTTP layer itself.

**Spec:** [`specs/proxy/openapi.yml`](specs/proxy/openapi.yml) is the machine-readable contract for these three endpoints, including the task and message field shapes Odoo returns. The `specs/odoo/*.http` files are the live upstream Odoo captures (login, `web_read`, messages, post) that the spec and the proxy's field lists were aligned against.

## Architecture

```
Client → :8087 (proxy) → Odoo instance
         ↑ session mgmt  exposes task endpoints only
         credentials from secrets/
```

## Getting started

1. Place your Odoo credentials in `./secrets/`:
   - `odoo-db.txt` — database name (e.g. `my-odoo`)
   - `odoo-url.txt` — Odoo.sh URL (e.g. `https://my-odoo.odoo.com`)
   - `odoo-user.txt` — login email
   - `odoo-password.txt` — password

2. Build the proxy image: `./scripts/build-docker.sh`

3. Run the containers: `./scripts/run-docker.sh`

The proxy is reachable at `http://localhost:8087`.

## Docker scripts

| Script | Description |
|--------|-------------|
| `./scripts/build-docker.sh` | Build the proxy image |
| `./scripts/run-docker.sh` | Start the containers (validates secrets exist) |
| `./scripts/pause-docker.sh` | Pause without removing containers |
| `./scripts/stop-docker.sh` | Stop and remove containers |
| `./scripts/lint-project.sh` | Lint with ruff and pyright |
| `./scripts/test-project.sh` | Run the unittest suite |
| `./scripts/coverage-project.sh` | Run tests with coverage (fails below `fail_under`; `--html` for report) |
| `./scripts/clean-project.sh` | Remove caches and build artifacts |

## Credential management

The credentials are stored as individual files in `./secrets/` (`odoo-db.txt`, `odoo-url.txt`, `odoo-user.txt`, `odoo-password.txt`). The `run-docker.sh` script reads these files and passes them as environment variables to the container.

The proxy binds `0.0.0.0` inside Docker (the compose mapping publishes `127.0.0.1` only). When running the server directly on a host, set `BIND_HOST=127.0.0.1` to keep it localhost-only.

**Addressing.** A container reaches this service as `http://odoo-proxy:8087` on the shared `pia-network`; a host caller uses `http://localhost:8087`. The compose `container_name` is the address skills and agents resolve, so renaming it breaks them; the loopback publish is the host face, never the container face. `scripts/run-docker.sh` creates `pia-network` (subnet `10.197.0.0/16`, override with `PIA_NETWORK_SUBNET`) before compose starts.

The proxy manages its Odoo login session internally and refreshes it when it expires. The session lifetime defaults to 45 minutes and can be changed via the `ODOO_SESSION_TIMEOUT` environment variable (seconds).

To rotate credentials:

1. Update the relevant file(s) in `./secrets/`
2. Restart: `./scripts/stop-docker.sh && ./scripts/run-docker.sh`

## Test

### Unit tests

Run the full test suite:

```bash
cd servers/odoo-proxy
python3 -m unittest tests.test_server -v
```

Tests cover:
- **Endpoint whitelist** — `/task/data`, `/task/messages`, `/task/message` allowed, all others rejected
- **Blocked endpoints** — `/web/login`, `/web/dataset/*`, `/mail/thread/*`, `/mail/message/post`, root, health checks, etc.
- **Query parameter handling** — `?id=3807` parsing, empty query strings
- **Configuration** — port (hardcoded in docker-compose.yml), env var overrides
- **Credential loading** — env var reading, missing var handling
- **Logging** — format, timestamp, client IP
- **Session management** — expiry detection, timeout, `Set-Cookie` scan across repeated headers
- **HTTP method handling** — GET, POST, PATCH, PUT, DELETE, HEAD exist (HEAD gets the normal 405 + log line)
- **Upstream errors** — backend failures surface as 502 + flat error + one log line, including non-JSON and non-UTF-8 upstream bodies
- **Graceful shutdown** — signal handlers
- **POST /task/message handler** — success, missing id, invalid id, missing body, invalid JSON, non-object JSON body, non-string fields, invalid Content-Length, 502 errors

### Manual test

```bash
# Get task data (should return 200 with task fields)
curl "http://localhost:8087/task/data?id=3807"

# Get task messages (should return 200 with messages array)
curl "http://localhost:8087/task/messages?id=3807"

# Post a message to a task thread (should return 200 with posted message)
curl -X POST "http://localhost:8087/task/message?id=3807" \
  -H "Content-Type: application/json" \
  -d '{"body": "Hello from curl"}'

# Missing id parameter (should return 400)
curl "http://localhost:8087/task/data"

# Unknown endpoint (should return 404)
curl "http://localhost:8087/unknown"
```

## Agent Skills

[`odoo-get-task-data`](../../skills/odoo-proxy/odoo-get-task-data/SKILL.md), [`odoo-get-task-messages`](../../skills/odoo-proxy/odoo-get-task-messages/SKILL.md), [`odoo-post-task-message`](../../skills/odoo-proxy/odoo-post-task-message/SKILL.md) — each drives this server over `curl` at `localhost:8087`. What each one covers is in its own `SKILL.md`. Install steps, the subfolder rule, and the container-vs-host network rule every skill implements are in the repository `AGENTS.md`, "Agent Skills".

