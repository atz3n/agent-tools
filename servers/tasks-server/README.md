# Tasks Server

A lightweight REST API for tasks stored as markdown files with YAML frontmatter, organized in project folders with auto-incrementing IDs — plus a zero-dependency web UI. No credentials: it writes to a local volume (`/data/tasks/`).

## Quick start

```bash
./scripts/build-docker.sh && ./scripts/run-docker.sh

curl -s http://localhost:8088/tasks                        # 200, []
curl -s -X POST http://localhost:8088/tasks \
  -H "Content-Type: application/json" \
  -d '{"title":"Test task","project":"demo","priority":"medium"}'
curl -s http://localhost:8088/unknown                      # 404, not whitelisted
```

The web UI is at `http://localhost:8088/ui` — a single-file frontend (`ui/index.html`) for listing, filtering, editing and creating tasks (`Ctrl+K` search, `Ctrl+N` new, `Esc` close).

Host face `http://localhost:8088`; a container dials `http://tasks-server:8088` on the shared `pia-network` (`run-docker.sh` creates it). The compose `container_name` **is** the address — renaming it breaks every caller that resolves the name.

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
| GET | `/ui` | Serve the web UI (assets from `/css/` and `/js/`) |

Anything else is **404**. Only the methods above are served — anything else is **405**, except **HEAD**, which mirrors GET (same status, no body) on every GET path including the assets; OPTIONS and TRACE are not implemented and return **501** from the HTTP layer itself, with no log line.

**Project names** must be a single safe path segment — starting with a letter or digit, then letters, digits, spaces, `-`, `_`, `.`. A value containing `/`, `..`, or a leading dot is **400** everywhere it appears: `POST /projects`, `POST /tasks`, `PATCH /tasks/{id}`, and the `?project=` filter.

**Field types** are validated on `POST /tasks` and `PATCH /tasks/{id}`: the body must be a JSON object (a non-object body or a malformed `Content-Length` is **400**), `title` a non-empty string, `priority` one of `low`/`medium`/`high`, `status` one of the five below, `description` a string, `due_date` a `YYYY-MM-DD` string or null, `tags` a list of strings — anything else is **400**.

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

## Testing

```bash
python3 -m unittest tests.test_server -v    # or ./scripts/test-project.sh
```

The suite pins the whitelist and blocked paths, frontmatter round-trips (including writer-escaped newlines and hand-written legacy forms), task and project CRUD with traversal refusal at every entry point, query filtering, counter persistence, request validation, odd task files (missing keys backfilled, unreadable files skipped without dropping the request), static-asset containment, UI escaping, method-face semantics, logging and graceful shutdown. Test names are the list.

**Skill:** [`tasks-server`](../../skills/tasks-server/tasks-server/SKILL.md).
