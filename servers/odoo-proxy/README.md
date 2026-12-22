# Odoo Proxy

A lightweight application server that exposes project-task information from an Odoo instance. It owns the Odoo web session — login, expiry, refresh — and injects the credentials internally, so agents never see them.

## Quick start

1. Put the Odoo credentials in `./secrets/` as four files (gitignored): `odoo-db.txt`, `odoo-url.txt` (e.g. `https://my-odoo.odoo.com`), `odoo-user.txt`, `odoo-password.txt`.
2. `./scripts/build-docker.sh && ./scripts/run-docker.sh` — `run-docker.sh` validates the files exist and passes them as `ODOO_DB` / `ODOO_URL` / `ODOO_USER` / `ODOO_PASSWORD`.

```bash
curl -s "http://localhost:8087/task/data?id=3807"          # 200, task fields
curl -s "http://localhost:8087/task/data"                  # 400, missing id
curl -s "http://localhost:8087/unknown"                    # 404, not whitelisted
```

Host face `http://localhost:8087`; a container dials `http://odoo-proxy:8087` on the shared `pia-network` (`pia init` creates it; `run-docker.sh` only asserts it). The compose `container_name` **is** the address — renaming it breaks every caller that resolves the name. To rotate credentials: rewrite the file(s), then `./scripts/stop-docker.sh && ./scripts/run-docker.sh`.

## Endpoints

| Method | Path | Description |
|--------|------|-------------|
| GET | `/task/data?id=<task_id>` | Task fields via `project.task.web_read` |
| GET | `/task/messages?id=<id>` | Thread messages via `mail.thread.messages` |
| POST | `/task/message?id=<id>` | Post a note to a thread via Odoo's `/mail/message/post` route |

```bash
curl -s -X POST "http://localhost:8087/task/message?id=3807" \
  -H "Content-Type: application/json" -d '{"body": "Hello from curl"}'
```

Anything else is **404**. Only GET and POST are served: any other method on a whitelisted path — HEAD included — is **405**, and OPTIONS and TRACE, which the HTTP layer does not implement at all, are **501**.

**Spec:** [`specs/proxy/openapi.yml`](specs/proxy/openapi.yml) — these three endpoints plus the task and message field shapes Odoo returns. The `specs/odoo/*.http` files are the live upstream captures (login, `web_read`, messages, post) the spec and the proxy's field lists were aligned against.

## Configuration

| Variable | Default | Purpose |
|----------|---------|---------|
| `PORT` | `8087` | Listen port |
| `BIND_HOST` | `0.0.0.0` (Docker) | Set `127.0.0.1` when running on a host; inside Docker `0.0.0.0` is required and compose publishes `127.0.0.1` only |
| `ODOO_DB`, `ODOO_URL`, `ODOO_USER`, `ODOO_PASSWORD` | — **required** | Loaded from `secrets/` by `run-docker.sh`; startup fails naming the first missing one |
| `ODOO_SESSION_TIMEOUT` | `2700` (45 min) | Seconds the cached web session is trusted before it is refreshed |

## Testing

```bash
python3 -m unittest tests.test_server -v    # or ./scripts/test-project.sh
```

The suite pins the whitelist and the blocked Odoo routes (`/web/login`, `/web/dataset/*`, …), query parsing, credential loading, session expiry detection and `Set-Cookie` scanning, method-face semantics, upstream error surfacing (including non-JSON and non-UTF-8 bodies), the `POST /task/message` handler, logging and graceful shutdown. Test names are the list.

**Skills:** [`odoo-get-task-data`](../../skills/odoo-proxy/odoo-get-task-data/SKILL.md), [`odoo-get-task-messages`](../../skills/odoo-proxy/odoo-get-task-messages/SKILL.md), [`odoo-post-task-message`](../../skills/odoo-proxy/odoo-post-task-message/SKILL.md).
