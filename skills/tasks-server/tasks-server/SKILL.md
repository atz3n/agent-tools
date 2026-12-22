---
disable-model-invocation: true
name: tasks-server
description: Call the tasks server REST API to manage tasks stored as markdown files through the local proxy on port 8088.
---

This skill provides instructions for calling the tasks server directly via REST API. The server runs on `localhost:8088` and manages tasks stored as markdown files with YAML frontmatter. Auth is optional: an open server needs nothing; an auth-enabled server requires a `Bearer` token scoped to your project(s) — your operator supplies one; the admin secret is never yours to hold.

## Network Note

Agents may run inside a Docker container, where `localhost` is the container itself. Such a container shares the `pia-network` network with the services and reaches it by container name:

```bash
if [ -f /.dockerenv ] || grep -qE 'docker|kubepods|lxc' /proc/1/cgroup 2>/dev/null; then
  PROXY="http://tasks-server:8088"
else
  PROXY="http://localhost:8088"
fi
```

## Authentication

Detect the mode and set up the header once per shell:

```bash
if [ "$(curl -s -o /dev/null -w '%{http_code}' $PROXY/tasks)" = "401" ]; then
  AUTH="Authorization: Bearer $TASKS_TOKEN"   # provided by your operator
else
  AUTH=""
fi
```

Send it on every call: `curl -s "$PROXY/tasks" -H "$AUTH"`. A valid token only reaches the projects in its scope — anything else is **403**; a missing or unknown token is **401**. The web UI's token box (key icon at `/ui`) is the human path for the same header.

## Verify Proxy is Running

```bash
curl -s -o /dev/null -w '%{http_code}\n' $PROXY/tasks   # 200 open, 401 auth needed, 000 not running
```

## How to Call the Proxy

The proxy speaks JSON over HTTP. Use `curl` directly:

```bash
curl -s "$PROXY/projects" | jq '.'
```

**Tip:** Save the base URL to avoid repetition:

```bash
PROXY="http://localhost:8088"
```

## List Tasks

Returns all tasks, optionally filtered by `?project=` and `?status=`.

```bash
# List all tasks
curl -s "$PROXY/tasks" | jq '.tasks[]'

# Filter by project
curl -s "$PROXY/tasks?project=demo" | jq '.tasks[]'

# Filter by status
curl -s "$PROXY/tasks?status=open" | jq '.tasks[]'

# Filter by both
curl -s "$PROXY/tasks?project=demo&status=open" | jq '.tasks[]'
```

### Response

Returns a JSON object with `tasks` array and `count`:

```json
{
  "tasks": [
    {
      "id": 1,
      "title": "Fix login bug",
      "status": "open",
      "priority": "high",
      "due_date": "2026-08-15",
      "tags": ["bug", "auth"],
      "created_at": "2026-07-27T10:00:00Z",
      "updated_at": "2026-07-27T10:00:00Z",
      "description": "The login form does not submit...",
      "project": "demo"
    }
  ],
  "count": 1
}
```

## Get Task by ID

```bash
curl -s "$PROXY/tasks/1" | jq '.task'
```

Returns a single task object or 404 if not found.

## Create Task

```bash
curl -s -X POST "$PROXY/tasks" \
  -H "Content-Type: application/json" \
  -d '{
    "title": "New feature",
    "project": "demo",
    "priority": "medium",
    "due_date": "2026-09-01",
    "tags": ["feature", "frontend"],
    "description": "Implement the new dashboard"
  }' | jq '.task'
```

### Default values

When creating a task, use the following defaults unless the user specifies otherwise:

- **priority**: `medium`
- **status**: `open`
- **due_date**: `null` (empty)

Only set these fields to different values when the user explicitly requests it.

### Required fields

- `title` (string) — task title

### Optional fields

- `project` (string) — project folder name (default: "default"); must be a single safe path segment (no `/`, `..`, or leading dots) — otherwise 400
- `status` (string) — one of `open`, `in-progress`, `on-hold`, `done`, `closed` (default: "open"); any other value returns 400
- `priority` (string) — one of `low`, `medium`, `high` (default: "medium"); any other value returns 400
- `due_date` (string) — `YYYY-MM-DD` date or null; anything else returns 400
- `tags` (array) — list of tag strings
- `description` (string) — task description

Returns the created task with auto-assigned `id` and timestamps.

## Update Task (PATCH)

```bash
curl -s -X PATCH "$PROXY/tasks/1" \
  -H "Content-Type: application/json" \
  -d '{"status": "closed"}' | jq '.task'
```

Partial update — only include the fields you want to change. Returns the updated task or 404. An unknown `status` or `priority` value returns 400. Setting `project` moves the task file into the target project folder (create the project first with `POST /projects` if it does not exist yet); an unsafe project name (path separators, `..`) returns 400. The (possibly now-empty) source project directory is left in place.

## Delete Task

```bash
curl -s -X DELETE "$PROXY/tasks/1" | jq '.'
```

Returns `{"deleted": true, "id": 1}` on success, or 404 if not found. Only the task file is removed — deleting a project's last task leaves the (now empty) project listed by `GET /projects`.

## List Projects

```bash
curl -s "$PROXY/projects" | jq '.'
```

Returns all project directories (a directory is a project whether or not it currently holds tasks):

```json
{
  "projects": ["alpha", "beta", "demo"],
  "count": 3
}
```

## Create Project

Create a project folder before assigning tasks to it (tasks can also auto-create their project on POST):

```bash
curl -s -X POST "$PROXY/projects" \
  -H "Content-Type: application/json" \
  -d '{"name": "my-project"}'
```

Returns `{"project": "my-project"}` with status 201. Missing or empty `name` returns 400.

## Error Responses

- `400` — Missing required fields, invalid JSON
- `401` — Auth enabled but no/unknown bearer token (get one from your operator)
- `403` — Valid token, project out of scope (a task move needs both source and destination projects in scope)
- `404` — Task not found, endpoint not found
- `405` — HTTP method not allowed

```bash
# Check for errors
curl -s -w "\nHTTP_CODE: %{http_code}" "$PROXY/tasks"
```
