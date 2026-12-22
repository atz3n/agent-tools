# Tasks Server

A lightweight REST API for tasks stored as markdown files with YAML frontmatter, organized in project folders with auto-incrementing IDs — plus a zero-dependency web UI. Optional Bearer-token auth with per-token project scopes and recoverable (sealed) agent tokens — the one component with a pinned dependency (`cryptography`, for sealing) (`ADMIN_TOKEN` unset = open, the pre-auth behavior); writes to local volumes (`/data/tasks/`, `/data/auth/`).

## Quick start

```bash
./scripts/build-docker.sh && ./scripts/run-docker.sh

curl -s http://localhost:8088/tasks                        # 200, []
curl -s -X POST http://localhost:8088/tasks \
  -H "Content-Type: application/json" \
  -d '{"title":"Test task","project":"demo","priority":"medium"}'
curl -s http://localhost:8088/unknown                      # 404, not whitelisted
```

The web UI is at `http://localhost:8088/ui` — a single-file frontend (`ui/index.html`) for listing, filtering, editing and creating tasks (`Ctrl+K` search, `Ctrl+N` new, `Esc` close). With auth enabled the UI prompts for a Bearer token (key icon, top right); the token is kept in browser `localStorage` only.

Host face `http://localhost:8088`; a container dials `http://tasks-server:8088` on the shared `pia-network` (`pia init` creates it; `run-docker.sh` only asserts it). The compose `container_name` **is** the address — renaming it breaks every caller that resolves the name.

## Endpoints

| Method | Path | Description |
|--------|------|-------------|
| GET | `/tasks` | List all tasks (optional `?project=`, `?status=` filters) |
| GET | `/tasks/{id}` | Get a single task by ID |
| POST | `/tasks` | Create a new task |
| PATCH | `/tasks/{id}` | Update a task (partial update; a `project` change moves the task file, the source project directory stays) |
| DELETE | `/tasks/{id}` | Delete a task (the project directory is never removed — an emptied project stays listed) |
| GET | `/projects` | List all projects |
| POST | `/projects` | Create a new project |
| GET | `/admin/tokens` | List agent tokens — **auth-enabled mode only**, admin bearer |
| POST | `/admin/tokens` | Mint an agent token — **auth-enabled mode only**, admin bearer |
| DELETE | `/admin/tokens/{id}` | Revoke an agent token — **auth-enabled mode only**, admin bearer |
| GET | `/admin/tokens/{id}/token` | Reveal one token's plaintext — **auth-enabled mode only**, admin bearer; **409** when the record exists but its seal can't open |
| GET | `/ui` | Serve the web UI (assets from `/css/` and `/js/`) |

Anything else is **404** — including a whitelisted path reached with a method its pair above does not serve (e.g. `PATCH /admin/tokens`, `DELETE /projects`). The only implemented-but-never-served method, **PUT**, is **405** on every whitelisted path; **HEAD** mirrors GET (same status, no body) on every GET path including the assets; OPTIONS and TRACE have no handler and return **501** from the HTTP layer itself, with no log line. When auth is disabled the `/admin/tokens*` paths are not whitelisted and answer **404** like any unknown path.

**Project names** must be a single safe path segment — starting with a letter or digit, then letters, digits, spaces, `-`, `_`, `.`. A value containing `/`, `..`, or a leading dot is **400** everywhere it appears: `POST /projects`, `POST /tasks`, `PATCH /tasks/{id}`, the `?project=` filter, and — as the token name or a project entry — `POST /admin/tokens`.

**Field types** are validated on `POST /tasks` and `PATCH /tasks/{id}`: the body must be a JSON object (a non-object body or a malformed `Content-Length` is **400**), `title` a non-empty string, `priority` one of `low`/`medium`/`high`, `status` one of the five below, `description` a string, `due_date` a `YYYY-MM-DD` string or null, `tags` a list of strings — anything else is **400**.

## Authentication

`ADMIN_TOKEN` is the master switch: **unset** (default) the server behaves exactly as before — open, with a loud `AUTH DISABLED` line in the startup log; **set**, every data route requires `Authorization: Bearer <token>` and the admin face comes alive.

- **Agent tokens** are minted over HTTP — no restart, no host access. They are random 256-bit strings; the mint response shows the plaintext, and `GET /admin/tokens/{id}/token` reveals it again any time you hold the admin secret. The store (`/data/auth/tokens.json`, mode `0600`) never holds plaintext: per token a SHA-256 hash (what every agent request is checked against) plus an AESGCM-sealed copy keyed by PBKDF2 over `TOKEN_ENC_KEY` (or `ADMIN_TOKEN` when no seal key is set). A store copy taken without the seal key yields nothing usable. Each token carries a list of allowed projects, or the single `"*"` for all projects.
- **Rotation:** agent tokens are hash-matched, so rotating `ADMIN_TOKEN` never breaks agent authentication. Recoverability is separate: seals made under `TOKEN_ENC_KEY` survive an admin-secret rotation; seals made under the old `ADMIN_TOKEN` do not — those tokens keep working, but the reveal route answers 409 (the list's `recoverable` flag only checks that the named key is configured, so it can still read True until a reveal proves otherwise; revoke and re-mint to recover). Set `TOKEN_ENC_KEY` wherever admin-secret rotation matters. Losing `TOKEN_ENC_KEY` has the same effect on its records. The admin list exposes only metadata plus a `recoverable` flag; plaintext comes solely from the reveal route, and the request log records reveals by token id — never plaintext.
- **The admin secret** is the static `ADMIN_TOKEN` env var (loaded by `run-docker.sh` from `secrets/admin-token.txt`). It works on the admin face and acts as an all-projects wildcard on the data face. Agent tokens never reach the admin face (**401**).
- **Scope rules**: a request touching a project outside the token's list is **403**. `PATCH` moving a task requires **both** source and destination in scope. Unfiltered `GET /tasks` / `GET /projects` return the in-scope union rather than erroring. Missing or unknown token → **401** (one uniform body for every auth failure); valid token, wrong project → **403**.
- **Static assets** (`/ui`, `/css/`, `/js/`) are served without a token in both modes — they carry code, not data, and the token-entry form must be delivered before any token exists in the browser.

```bash
# mint a project-scoped agent token (plaintext in the response; reveal it again over /admin/tokens/<id>/token)
curl -s -X POST http://localhost:8088/admin/tokens \
  -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' \
  -d '{"name": "app-a", "projects": ["app-a-feedback"]}'

# use it
curl -s http://localhost:8088/tasks -H "Authorization: Bearer <token>"

# list (metadata + recoverable flag, never plaintext) and revoke — live on the next request, no restart
curl -s http://localhost:8088/admin/tokens -H "Authorization: Bearer $ADMIN_TOKEN"
curl -s -X DELETE http://localhost:8088/admin/tokens/<id> -H "Authorization: Bearer $ADMIN_TOKEN"
# reveal a token's plaintext again — the audit log records this by id, never the plaintext
curl -s http://localhost:8088/admin/tokens/<id>/token -H "Authorization: Bearer $ADMIN_TOKEN"
```

## VPS deployment

The server never speaks TLS and always publishes loopback-only (`127.0.0.1:8088`). To expose it on the internet, put a TLS-terminating reverse proxy (e.g. nginx with Let's Encrypt) in front on the same host and proxy 443 → `127.0.0.1:8088`. **An internet-facing instance must set `ADMIN_TOKEN`** — the server cannot detect that a proxy fronts it (loopback bind is the design), so this is operator policy, enforced by the startup warning when auth is off. Abuse controls live at the proxy: `limit_req`, `client_max_body_size`, optionally fail2ban on 401-spam. Generate the admin secret with:

```bash
python3 -c "import secrets; print(secrets.token_urlsafe(32))" > secrets/admin-token.txt
```

## Statuses

```
open → in-progress → done | closed
  ↖      ↕
   on-hold
```

`open` ready to work · `in-progress` started · `on-hold` paused, return to `in-progress` to continue · `done` complete · `closed` rejected or no longer needed. `done` and `closed` are sibling terminal states, both reached from `in-progress`. This vocabulary is the single source of truth shared by `storage.VALID_STATUSES`, `specs/server/openapi.yml` and the web UI; the same write-time gate polices `priority` against `storage.VALID_PRIORITIES`.

## Storage

Tasks live under `/data/tasks/` (`TASKS_DIR`), one directory per project, named `{id:03d}_{title}.md` so files sort by ID and read by hand; `.counter.json` persists the next ID across restarts.

```
/data/tasks/
├── .counter.json               # {"next_id": 5}
├── project-alpha/001_fix-login.md
└── project-beta/002_update-docs.md
```

The auth store is a separate volume (host `data-auth/` → `/data/auth/`), never inside `TASKS_DIR`:

```
/data/auth/tokens.json          # {"tokens": [{id, name, sha256, projects, created_at}]}, mode 0600
```

Each file is frontmatter plus a `## Description` section:

```markdown
---
id: 1
title: "Fix login bug"
status: open
priority: high
due_date: "2026-08-15"
tags: ["bug", "auth"]
created_at: "2026-07-27T10:00:00Z"
updated_at: "2026-07-27T10:00:00Z"
---

## Description

The login form does not submit when the password field is empty.
```

## Configuration

| Variable | Default | Purpose |
|----------|---------|---------|
| `PORT` | `8088` | Listen port |
| `BIND_HOST` | `0.0.0.0` (Docker) | Set `127.0.0.1` when running on a host; inside Docker `0.0.0.0` is required and compose publishes `127.0.0.1` only |
| `TASKS_DIR` | `/data/tasks/` | Where the task files live (a volume in Docker) |
| `ADMIN_TOKEN` | *(unset)* | Auth master switch: unset = open mode (with startup warning); set = every data route requires a Bearer token and the admin face is enabled. Loaded from `secrets/admin-token.txt` by `run-docker.sh` |
| `TOKENS_FILE` | `/data/auth/tokens.json` | Agent-token store (hash + sealed copy, hot-reloaded on change; format v2 — older stores are not read) |
| `TOKEN_ENC_KEY` | *(unset)* | Optional seal key for token recovery. Set = seals survive `ADMIN_TOKEN` rotation; unset = seals derive from `ADMIN_TOKEN`. Loaded from `secrets/token-enc-key.txt` by `run-docker.sh` (generate: `openssl rand -base64 32 \| tr '+/' '-_' \| tr -d '='`) |

## Troubleshooting

- **Every token suddenly 401s after a restart** — the token store is corrupt (a hand-edit, or a filesystem fault mid-write; the server's own writes are atomic). The store is treated as empty and the corruption is logged once; the admin face still works, so re-mint the tokens with `POST /admin/tokens` — the next successful write replaces the file.
- **`AUTH DISABLED` in the startup log** — `ADMIN_TOKEN` is unset and the server enforces nothing. Fine on localhost, wrong anywhere a proxy or network reaches it.
- **Reveal returns **409** "token not recoverable"** — the record predates sealing or its seal key is gone (rotated `ADMIN_TOKEN` for `admin`-sealed records, rotated or lost `TOKEN_ENC_KEY` for `enc` ones). The token still authenticates; revoke and re-mint to get a recoverable one.
- **403 on a route that "should" work** — the token's `projects` list lacks that project (check `GET /admin/tokens`); a task move needs both ends in scope.

## Testing

```bash
pip install cryptography==51.0.1              # the one dependency (sealing) - declared in pyproject.toml
python3 -m unittest tests.test_server -v    # or ./scripts/test-project.sh
python3 -m unittest tests.test_auth -v      # auth store, hot reload, scopes
```

The suite pins the whitelist and blocked paths, frontmatter round-trips (including writer-escaped newlines and hand-written legacy forms), task and project CRUD with traversal refusal at every entry point, query filtering, counter persistence, request validation, odd task files (missing keys backfilled, unreadable files skipped without dropping the request), static-asset containment, UI escaping, method-face semantics, logging and graceful shutdown — plus the auth gate (401/403 faces, admin CRUD, scopes, HEAD mirror, open-mode regression), the token store (hashing, sealing/reveal — roundtrip, wrong key, tampered seal, store never holds plaintext, 0600, hot reload, corrupt/unreadable paths, concurrent mints) and startup auth-state logging. Test names are the list.

**Skill:** [`tasks-server`](../../skills/tasks-server/tasks-server/SKILL.md).
