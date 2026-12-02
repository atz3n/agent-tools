# agent-tools

A repository of lightweight proxy servers, agent skills, and templates for AI agents. It contains five Dockerized services (GitHub API proxy, Odoo task proxy, tasks server, LLM inference proxy, Thunderbird mail proxy), a wiki template, and agent skills.

---

## Conventions

- KISS, DRY, YAGNI — prefer the smallest elegant solution; no speculative abstractions, no unused knobs.
- Stdlib-only for servers; no external dependencies unless truly necessary.
- Comments are the exception; **the default is none.** Code must be self-documenting. A comment is
  justified only when both hold: (1) the information cannot live anywhere it would be enforced — a
  type, an exhaustive match, a derived list, a test, an error or log message, the commit message;
  and (2) you can name in one sentence what breaks if it is missing. If you cannot name it, it goes;
  "helpful", "clearer" and "explains my change" do not count. Re-check the comments you added at the
  end with the same scepticism you would bring to a stranger's.
  - Information that qualifies — what the code cannot tell the reader: a local invariant, a security
    property, a data or protocol contract (units, NULL-vs-absent, throw conditions), or a fact another
    component owns and this codebase cannot verify (e.g. a value validated on write elsewhere).
  - Comments must stay true, not merely be true today. Do not name things that move: identifiers owned
    elsewhere, counts, timings, other components' internals, tracker ids (`(C1)`), `// temporary`,
    `// remove after X is deployed`. Name the concept, not the identifier. Frozen names are fine on
    purpose — anything the project guarantees won't change (an applied migration, a name pinned by an
    external spec). The test is "can this still be true after the next refactor?", not "is this a
    cross-reference?".
  - When you rename or drop an identifier, grep for it and fix the comments and docs that name it.
  - A fact that crosses a boundary has exactly one home: the project's interface doc or catalog. A code
    comment states the local consequence, never a copy of the contract. Which home is decided by the
    reader's context, not by tidiness: assume whoever edits a file has only that file — a comment is read
    automatically, a doc only if someone thinks to open it. So what breaks if unseen stays beside the
    code; what an agent would merely re-derive expensively (measurements, versions, upstream bug ids,
    observed response shapes) goes to the interface doc, with a pointer naming the file, never a section.
    This decides where a fact lives, never whether it is written: the one-sentence test still names the
    price, and "loses context" is not a price.
  - Structural comments that match a directory's existing style (section banners where every sibling
    has them) stay; do not make one file the odd one out.
  - A file's comment density is the norm for its next edit — prose-heavy files breed prose. Prune the
    file you are in, and never copy a comment's style to a file that has none.

---

## Project Overview

This repo provides **agent-facing tools** — small, focused services that expose a subset of external APIs through a local proxy. Each proxy runs in Docker, enforces an endpoint whitelist, and injects credentials internally so agents never handle secrets directly.

### Components

The catalog — every service, its port, what it does, and the skills and
templates on offer — is [README.md](README.md). What an agent needs to reach a
service is the routing below; what a contributor needs is the directory
structure further down.

### Architecture

```
Agent → curl → localhost:8086 (github-proxy)  → api.github.com
Agent → curl → localhost:8087 (odoo-proxy)    → Odoo instance
Agent → curl → localhost:8088 (tasks-server)  → /data/tasks/ (markdown files)
Agent → curl → localhost:8089 (llm-proxy)     → openrouter.ai / local model server
Agent → curl → localhost:8090 (thunderbird-proxy) → command queue ← long-poll ← Thunderbird add-on
```

All five services use a package-based structure (`github_proxy/`, `odoo_proxy/`, `tasks_server/`, `llm_proxy/`, `thunderbird_proxy/`) with separate `config.py`, `whitelist.py`, and `server.py` modules, `python:3.14-alpine` base images, and run via Docker Compose.

---

## Directory Structure

```
agent-tools/
├── servers/
│   ├── github-proxy/          # GitHub PR/issue proxy
│   │   ├── github_proxy/      # Package: config.py, whitelist.py, server.py
│   │   ├── docker/            # Dockerfile + docker-compose.yml
│   │   ├── scripts/           # build/run/pause/stop/lint/test/clean scripts
│   │   ├── secrets/           # PAT file (gitignored)
│   │   ├── tests/             # unittest test suite
│   │   ├── specs/             # OpenAPI spec (proxy/openapi.yml) + upstream GitHub API spec (github/openapi.yml)
│   │   ├── pyproject.toml     # Python project config
│   │   └── README.md          # Server-specific docs
│   ├── odoo-proxy/            # Odoo task proxy
│   │   ├── odoo_proxy/        # Package: config.py, session.py, whitelist.py, server.py
│   │   ├── docker/            # Dockerfile + docker-compose.yml
│   │   ├── scripts/           # build/run/pause/stop/lint/test/clean scripts
│   │   ├── secrets/           # Credentials (gitignored)
│   │   ├── tests/             # unittest test suite
│   │   ├── specs/             # OpenAPI spec (proxy/openapi.yml) + upstream HTTP captures (odoo/ — login, ticket data, messages)
│   │   ├── pyproject.toml     # Python project config
│   │   └── README.md          # Server-specific docs
│   ├── tasks-server/          # Task management REST API
│   │   ├── tasks_server/      # Package: config.py, server.py, storage.py, whitelist.py
│   │   ├── docker/            # Dockerfile + docker-compose.yml
│   │   ├── scripts/           # build/run/pause/stop/lint/test/clean scripts
│   │   ├── tests/             # unittest test suite
│   │   ├── specs/             # OpenAPI spec (server/openapi.yml)
│   │   ├── ui/                # Zero-dependency web UI (index.html, css/, js/)
│   │   ├── data/              # Task markdown files organized by project (gitignored)
│   │   ├── pyproject.toml     # Python project config
│   │   └── README.md          # Server-specific docs
│   ├── llm-proxy/             # LLM inference proxy (credential injection + route policy)
│   │   ├── llm_proxy/         # Package: config.py, whitelist.py (route table), server.py
│   │   ├── docker/            # Dockerfile + docker-compose.yml
│   │   ├── scripts/           # build/run/pause/stop/lint/test/clean scripts
│   │   ├── secrets/           # OpenRouter key + optional client token (gitignored)
│   │   ├── specs/             # OpenAPI spec (proxy/openapi.yml) + upstream specs (openrouter/, mlx-serve/)
│   │   ├── tests/             # unittest test suite
│   │   ├── pyproject.toml     # Python project config
│   │   └── README.md          # Server-specific docs
│   ├── thunderbird-proxy/     # Mail proxy (command bridge to Thunderbird)
│   │   ├── thunderbird_proxy/ # Package: config.py, whitelist.py (endpoint→command table), bridge.py, server.py
│   │   ├── addon/             # Thunderbird MailExtension (manifest.json, background.js, commands.js, bulk/ = mailBulk experiment API for set-level flags, options/, __test__/ — dev-only node tests, excluded from the xpi)
│   │   ├── docker/            # Dockerfile + docker-compose.yml
│   │   ├── scripts/           # build/run/pause/stop/lint/test/clean scripts + build-addon.sh (zips addon/ into dist/*.xpi, stdlib zipfile)
│   │   ├── secrets/           # Mandatory secrets — agent token, add-on token, signing secret (gitignored)
│   │   ├── specs/             # OpenAPI spec (proxy/openapi.yml) + thunderbird/ (thunderbird-api.md — this repo's record of the Thunderbird add-on APIs: observed shapes, verified vs assumed, open questions)
│   │   ├── tests/             # unittest test suite
│   │   ├── pyproject.toml     # Python project config
│   │   └── README.md          # Server-specific docs
├── skills/                    # Agent skill markdown files (shared)
│   ├── feature/               # Feature workflow (spec → design → implement → qa), repo-agnostic
│   │   ├── feature-spec/      # SKILL.md + template.md — interview → features/{slug}.md
│   │   ├── feature-design/    # SKILL.md — Tech Design into the spec
│   │   ├── feature-implement/ # SKILL.md — code + tests + docs in lockstep
│   │   └── feature-qa/        # SKILL.md + qa-template.md — AC test + security audit
│   ├── git/                   # Git-related skills
│   │   ├── commit/            # Conventional commit workflow
│   │   └── commit-staged/     # Commit only already-staged changes
│   ├── github-proxy/          # GitHub proxy skills
│   │   ├── github-create-pull-request/
│   │   ├── github-manage-issues/
│   │   └── github-review-pull-request/
│   ├── odoo-proxy/            # Odoo proxy skills
│   │   ├── odoo-get-task-data/
│   │   ├── odoo-get-task-messages/
│   │   └── odoo-post-task-message/
│   ├── project/               # Project planning skills
│   │   ├── project-new-project/
│   │   ├── project-write-spec/    # SKILL.md + template.md
│   │   ├── project-architecture/
│   │   ├── project-refine/
│   │   ├── project-implement/
│   │   ├── project-help/
│   │   ├── project-doctor/        # read-only workflow consistency audit
│   │   ├── project-autopilot/     # unattended pipeline orchestration in fresh pi sessions
│   │   └── project-qa/            # SKILL.md + test-template.md
│   ├── tasks-server/          # Tasks server skills
│   │   └── tasks-server/
│   ├── thunderbird-proxy/     # Thunderbird proxy skills
│   │   └── thunderbird-mail/
│   └── misc/                  # Miscellaneous utilities
│       ├── codebase-review/   # Multi-pass review.md auditor
│       ├── codebase-review-autopilot/  # review→fix→review loop in fresh pi sessions until review.md CLOSED (SKILL.md + scripts/)
│       ├── loop-prompt/       # Interviews to define task + criteria, then writes a loop prompt
│       └── incident-report/   # SKILL.md + template.md — evidence-first post-mortems with TLDR/ELI5
├── templates/
│   └── llm-wiki/              # LLM-assisted wiki template
│       ├── README.md
│       ├── spec.md
│       └── wiki.md
├── harnesses/                     # Isolated agent runtimes (harnesses)
│   └── pia/                       # Pi agent container setup and `pia` CLI
│       ├── configs/               # settings.json, cli.config.json (no models.json — the extension registers everything)
│       ├── extensions/            # llm-proxy.ts — single pi provider extension: openrouter endpoint override + dynamic mlx-serve discovery; __test__/ holds its node --test unit tests
│       ├── docker/                # image build inputs, one folder per image
│       │   ├── pia/               #   agent image: Dockerfile, entrypoint.sh, monitor-inside.sh
│       │   └── pia-dind/          #   daemon image: Dockerfile (FROM docker:29-dind), entrypoint.sh, guard.sh
│       ├── docs/                  # docker.md — how pia uses Docker (modes, guard, threat model)
│       ├── scripts/               # build-docker.sh, install-pia.sh, pia.sh, run-tests.sh
├── LICENSE
├── .gitignore
└── README.md
```

---

## Building and Running

### github-proxy

```bash
cd servers/github-proxy

# 1. Set up your PAT
echo "ghp_your_token_here" > secrets/github-personal-access-token.txt

# 2. Build and run
./scripts/build-docker.sh
./scripts/run-docker.sh

# Proxy is now at http://localhost:8086

# Stop
./scripts/stop-docker.sh
```

### odoo-proxy

```bash
cd servers/odoo-proxy

# 1. Set up credentials as files in secrets/
echo "my-db" > secrets/odoo-db.txt
echo "https://my-instance.odoo.com" > secrets/odoo-url.txt
echo "user@example.com" > secrets/odoo-user.txt
echo "password" > secrets/odoo-password.txt

# 2. Build and run
./scripts/build-docker.sh
./scripts/run-docker.sh

# Proxy is now at http://localhost:8087

# Stop
./scripts/stop-docker.sh
```

### llm-proxy

```bash
cd servers/llm-proxy

# 1. Set your OpenRouter key (optional — only the /openrouter route needs it)
echo "sk-or-v1-your-key" > secrets/openrouter-api-key.txt

# 2. Optional: shared-secret gate for all requests
echo "some-random-token" > secrets/llm-proxy-token.txt

# 3. Build and run
./scripts/build-docker.sh
./scripts/run-docker.sh

# Proxy is now at http://localhost:8089
#   POST /openrouter/v1/chat/completions  -> openrouter.ai/api/v1/... (key injected)
#   POST /mlx-serve/v1/chat/completions       -> MLX_SERVE_URL (auth stripped)

# Stop
./scripts/stop-docker.sh
```

### thunderbird-proxy

```bash
cd servers/thunderbird-proxy

# 1. Three secrets are mandatory — the proxy refuses to start without them
openssl rand -hex 32 > secrets/thunderbird-proxy-token.txt   # agent face
openssl rand -hex 32 > secrets/thunderbird-addon-token.txt   # add-on face
openssl rand -hex 32 > secrets/thunderbird-addon-secret.txt  # response signing

# 2. Build and run
./scripts/build-docker.sh
./scripts/run-docker.sh

# Proxy is now at http://localhost:8090
#   agent face: GET /status, /accounts, /folders, /mail/list|search|{id}, POST /mail/send|draft, ...
#   add-on face: POST /addon/hello, GET /addon/poll, POST /addon/result, GET /addon/status (used by the add-on only)

# 3. Install the bridge add-on (addon/) into Thunderbird (>= 153) and set the
#    add-on token and response secret in its options page — see the server
#    README.

# Stop
./scripts/stop-docker.sh
```

### Testing

Each proxy has its own test suite using Python's `unittest`:

```bash
# github-proxy tests
cd servers/github-proxy
python3 -m unittest tests.test_server -v

# odoo-proxy tests
cd servers/odoo-proxy
python3 -m unittest tests.test_server -v

# tasks-server tests
cd servers/tasks-server
python3 -m unittest tests.test_server -v

# llm-proxy tests
cd servers/llm-proxy
python3 -m unittest tests.test_server -v

# thunderbird-proxy tests
cd servers/thunderbird-proxy
python3 -m unittest tests.test_server -v
```

---

## tasks-server

A REST API for tasks stored as markdown files with YAML frontmatter, plus a
zero-dependency web UI. Endpoint table, task-file format, storage layout and UI
features: [servers/tasks-server/README.md](servers/tasks-server/README.md).

```bash
cd servers/tasks-server
./scripts/build-docker.sh
./scripts/run-docker.sh      # API on :8088, UI on http://localhost:8088/ui
./scripts/stop-docker.sh
```

- Routes: `GET|POST /tasks`, `GET|PATCH|DELETE /tasks/{id}`, `GET|POST /projects`,
  `GET /ui` (UI assets under `/css/` and `/js/`). Everything else 404; `HEAD` is
  supported on every GET path and mirrors its status without a body.
- Project names are validated as single safe path segments — anything with `/`,
  `..`, or a leading dot is a 400, so no request can write, move, or read task
  files outside `TASKS_DIR`.

---

## Agent Skills

Skills are markdown files (`SKILL.md`) organized under `skills/<feature>/<name>/`.
They teach agents how to call the proxies via `curl` — no MCP JSON-RPC or SSE
parsing needed. A skill that reaches a proxy must auto-detect whether it runs
inside a container (`.dockerenv` / cgroup checks) and switch between `localhost`
and `host.docker.internal`, so the same file works interactively on the host and
inside a `pia` container. The catalog of what exists is in
[README.md](README.md), "Agent Skills".

To install, from the repository root:

```bash
mkdir -p ~/.pi/agent/skills/<feature>
cp -r skills/<feature>/<name> ~/.pi/agent/skills/<feature>/
```

Keep the feature subfolder — the flat layout risks skill-name shadowing. To run
skills straight from a checkout instead of copying, symlink the whole feature
folder: `ln -s "$(git rev-parse --show-toplevel)/skills/<feature>"
~/.pi/agent/skills/<feature>`. Agents discover installed skills automatically;
verify with `ls ~/.pi/agent/skills/<feature>/<name>/SKILL.md`.

The `feature/*` skills are a stripped-down `project/*` chain for adding
features to an existing codebase — any codebase, this repo included: they
discover conventions from the project's own docs and sibling components rather
than assuming them. No PLAN.md, no roadmap, no refine/help/doctor skills: one
spec file per feature at `features/<slug>.md` carries the spec, Tech Design,
Implementation Notes and QA runs, and its Status line (`Specified → Designed →
Built → Approved`) routes between the four skills.

---

## llm-wiki template

The `templates/llm-wiki/` directory provides a template for LLM-assisted knowledge bases:

- **`wiki.md`** — Karpathy's idea file describing the personal-wiki concept
- **`spec.md`** — Google's OKF specification for a standardized wiki format
- **`README.md`** — initialization prompt and usage instructions

To use: copy the template into a project and run the initialization prompt from its README.

---

## Development Conventions

### Server Implementation

- **Package-based structure**: Each proxy is a Python package (`github_proxy/`, `odoo_proxy/`, `tasks_server/`, `llm_proxy/`, `thunderbird_proxy/`) with separate modules: `config.py` (configuration and logging), `whitelist.py` (endpoint patterns — for llm-proxy a per-route table: prefix → upstream + method/path whitelist), and `server.py` (HTTP handler). The odoo-proxy also has `session.py` for Odoo session management. The tasks-server has `storage.py` for markdown file CRUD operations. The thunderbird-proxy also has `bridge.py` (the in-memory command queue bridging agent requests to the add-on).
- **No external dependencies**: All code uses only Python stdlib (`http.server`, `json`, `re`, `os`, `signal`, `http.client`, `urllib.parse`, etc.).
- **Endpoint whitelisting**: All services match paths against compiled regexes; a non-matching path returns 404 with a uniform `{"error": "..."}` body, and a whitelisted path reached with a method it does not serve returns 405. Which methods each service implements, and where it deviates from those two defaults (a path/method pair it answers 404 for, a method with no handler at all, CORS preflights), is documented per service in its `README.md`.
- **Configuration via env vars**: `PROXY_PORT`, `BIND_HOST` (all five), `GITHUB_PERSONAL_ACCESS_TOKEN` (github-proxy), `ODOO_DB`, `ODOO_URL`, `ODOO_USER`, `ODOO_PASSWORD`, `ODOO_SESSION_TIMEOUT` (odoo-proxy), `TASKS_DIR` (tasks-server), `OPENROUTER_API_KEY`, `MLX_SERVE_URL`, `LLM_PROXY_TOKEN`, `ALLOWED_MODELS`, `LLM_UPSTREAM_TIMEOUT` (llm-proxy), `THUNDERBIRD_PROXY_TOKEN` (mandatory, agent face), `THUNDERBIRD_ADDON_TOKEN` (mandatory, add-on face), `THUNDERBIRD_ADDON_SECRET` (mandatory, signs add-on-face responses), `COMMAND_TIMEOUT`, `ATTACHMENT_MAX_BYTES`, `ALLOWED_SENDERS` (thunderbird-proxy). Credentials are loaded from `secrets/` files by the Docker scripts and passed as env vars.
- **Graceful shutdown**: All servers register SIGTERM/SIGINT handlers; the handler dispatches `server.shutdown()` to a short-lived background thread (calling it on the signal handler's own thread deadlocks against `serve_forever()`), and all five run `ThreadingHTTPServer` with `daemon_threads` so concurrent clients never head-of-line-block and in-flight requests can't block shutdown.
- **Logging**: All requests log to `stderr` in format `[proxy] <ISO-8601> <METHOD> <PATH> <STATUS> from <IP>`.

### Docker

- All five services use `python:3.14-alpine` base images.
- Docker Compose files bind to `127.0.0.1` to avoid exposing ports to the host network.
- Build scripts use `docker compose -p <project-name>` for project-scoped container naming.
- Each server has scripts for: `build-docker.sh`, `run-docker.sh`, `pause-docker.sh` (compose `stop` — stops without removing), `stop-docker.sh`, `lint-project.sh`, `test-project.sh`, `coverage-project.sh`, `clean-project.sh`.

### Tests

- Tests use `unittest` with `unittest.mock` for patching. The thunderbird-proxy add-on additionally has node unit tests (`addon/__test__/`, `node --test`, vm-loaded `commands.js` with a stubbed `browser`), wired into its `test-project.sh`.
- Tests cover each service's whitelist, credential loading and injection, and HTTP-face semantics (status codes, methods, streaming, shutdown); the suites' own test names are the list.
- Tests import the server module directly (tasks-server prepends `sys.path`; the others import through the package directory/cwd) — no actual server is started.

### Code Quality

- All servers use `ruff` for linting (see `pyproject.toml`) and `pyright` for type checking.
- Run `./scripts/lint-project.sh` in each server directory.

### Specs

- Each server keeps its specs under `specs/`, one folder per subject (OpenAPI 3.0.3, no `$ref` to external files; validated with `npx @redocly/cli lint`). The server's own HTTP face is `specs/proxy/openapi.yml` — `specs/server/openapi.yml` for the tasks-server, which is not a proxy. Upstream documents sit beside it in their own subject folder: `specs/github/` (the GitHub v3 REST API document), `specs/odoo/` (live HTTP captures of login, `web_read`, messages, post), `specs/openrouter/` + `specs/mlx-serve/`, and `specs/thunderbird/` (this repo's record of the Thunderbird add-on APIs).

---

## harnesses/pia — Pi Harness

A containerized [Pi Coding Agent](https://pi.dev) for isolated, interactive operation — like talking to an agent in your terminal. Full documentation: [harnesses/pia/README.md](harnesses/pia/README.md).

### Building

```bash
cd harnesses/pia
bash scripts/build-docker.sh
```

The image ships the Pi Coding Agent, Playwright CLI with browser support, and
agent skills, plus `harnesses/pia/extensions/llm-proxy.ts` installed into
`~/.pi/agent/extensions/` — the single extension that registers all inference
wiring through the llm-proxy, so the image carries **no `models.json`**;
`LLM_PROXY_URL` and the optional `LLM_PROXY_TOKEN` are the only config
(harnesses/pia/README.md, "Inference via llm-proxy"). Unit tests:
`node --test harnesses/pia/extensions/__test__/`. The build context is the
repository root, so all `COPY` paths in the Dockerfile are relative to that.

### `pia` CLI — Multi-Instance Manager

The `pia` CLI lets you run multiple Pi agent containers in parallel, each with its own name.

| Command | Description |
|---------|-------------|
| `pia run [NAME]` | Start a new agent container (auto-names if omitted) |
| `pia create [NAME] [OPTIONS]` | Create a stopped container without starting it (same options as `pia run`; for later use with `pia ask`) |
| `pia run -m /path` | Start with `/path` mounted into `/workspace` |
| `pia run --ssh` | Start with host SSH agent socket mounted |
| `pia run --docker` | Start with a private throwaway sibling Docker daemon (`NAME-dind`, no host socket/mounts; sysbox/gVisor runtime auto-detected, privileged fallback on plain runc). The daemon runs the built `pia-dind` image with a nested-container guard (`pia-dind-guard`, baked in and installed as its runc) refusing privileged/capped/container-internal-bind workloads — policy, versioning and threat model in harnesses/pia/docs/docker.md. `--docker-mount` additionally mounts the `-m` workspace into that daemon at the same path, so nested bind mounts and compose configs resolve (one directory only). `--docker-host` mounts the raw host socket instead — host-root-equivalent, loud banner, refused by `pia ask` |
| `pia stop [NAME]` | Stop a named container |
| `pia remove [NAME]` / `pia rm [NAME]` | Stop and remove a named container |
| `pia list` / `pia ls` | List all agent containers |
| `pia clean` | Remove all stopped agent containers (kept `pia-keep-*` containers are never removed) |
| `pia keep [NAME] [SUFFIX]` | Protect a container from `pia clean` (renames it to `pia-keep-*`) |
| `pia unkeep [NAME]` | Remove the keep protection (renames it back to `pia-*`) |
| `pia rename [NAME] [NEW]` | Rename a container (running or stopped) |
| `pia resume` / `pia rs` | Start the latest stopped container and continue its last pi session |
| `pia ask [NAME] <prompt>` | One-shot non-interactive pi prompt (`pi --print`); omit NAME for an ephemeral container |
| `pia restart [NAME] [OPTIONS]` | Restart a named container, continuing its last pi session — unchanged/omitted flags resume in place; changed flags re-create but carry the pi conversation over (`pi --continue`); `--fresh` forces recreate + clean session |
| `pia exec [NAME] [CMD]` | Execute a command in a running container |
| `pia sh [NAME]` / `pia shell [NAME]` | Open an interactive bash shell in a running container (omit NAME if only one runs) |
| `pia monitor [NAME]` | Live view of the container's request destinations (TLS SNI / cleartext HTTP URLs) plus CPU, memory and net I/O — drawn as charts on a terminal (sparklines, a memory gauge, a ranked destination pane), one line per sample when piped. Terminal only, the monitor itself logs nothing (`--raw` streams destinations only, `--no-chart` forces the line view, `--chart` forces the dashboard) |
| `pia urls [NAME]` | Every destination/URL the container has called since its creation, with counts — the entrypoint keeps a `tshark` request log (`/var/log/pia-urls.log`) for the container's whole life; `--all` prints every logged request |
| `pia dindlog [NAME]` | Nested-container guard refusals of the agent's throwaway Docker daemon — the reasons behind opaque `runc did not terminate successfully` errors; works even after a guard kill-switch exit (reads the log from the container layer) |

Containers are grouped under the `pia` Docker project by label stamping (`docker
--label`, never compose), so `docker ps --filter
label=com.docker.compose.project=pia` and Docker Desktop show all agent
instances as one project; names carry the `pia-` prefix, randomized when no `NAME`
is given. Install the CLI globally with `bash
harnesses/pia/scripts/install-pia.sh`. `bash harnesses/pia/scripts/run-tests.sh
[command ...]` filters to specific commands to skip the slow Docker-based ones;
the provider-extension tests (`extensions/__test__/`, node-based, no Docker) run
in every full run and alone with `run-tests.sh extensions`.

---

## Key Technical Details

Each server's own `README.md` is the agent-facing view (endpoints, env vars,
usage, troubleshooting) and `specs/` documents the upstream face it proxies.
Recorded here only what is true across the repo or must not be broken by an
edit.

### github-proxy

- The PAT is the proxy's own: a client `Authorization` header never reaches
  GitHub. Duplicate `Accept` headers are merged, hop-by-hop headers stripped,
  and a fixed `User-Agent` is set — GitHub wants a single merged `Accept`.
- The whitelist in `github_proxy/whitelist.py` is grouped by purpose; the
  README table is its agent-facing view. Paths GitHub does not implement the way
  you would expect (comment-scoped get/update/delete, underscored
  `requested_reviewers`, no GET on issue assignees) are encoded there and listed
  in the README.

### odoo-proxy

- The proxy owns the Odoo web session and refreshes it on expiry; the login
  handshake, the RPC routes and the live captures are in `specs/odoo/`.
- Notes post through Odoo's dedicated mail route, not `call_kw` — `call_kw`
  cannot record-target `message_post`.

### llm-proxy

- One host, one prefix per provider; the prefix is stripped and upstream path
  aliases applied before forwarding. Requests and responses pass through in the
  provider's own dialect — the proxy never translates or picks models.
- Credentials are injected per route, and a route whose credentials are missing
  is disabled (404) rather than failing at startup; client `Authorization` is
  overridden on credentialed routes and stripped on credential-free ones.
- `ALLOWED_MODELS` and `LLM_PROXY_TOKEN` are the optional policy gates.

### thunderbird-proxy

- Not a reverse proxy: the add-on dials out (register → long-poll → result) and
  agent requests block on the in-memory queue in `bridge.py`. Add-on disconnect
  or deadline → 504; an add-on-reported failure → 502.
- The command set is closed and derived from the agent-face route table in
  `whitelist.py`; the add-on's dispatcher refuses everything else, and the
  Python and node suites pin both sides to one shared list.
- Three mandatory secrets and a token per face; every add-on-face response is
  signed, and the add-on refuses to execute a command whose dispatch response it
  cannot verify — a process squatting the port cannot forge work.
- Mail is never destroyed: message delete always moves to Trash, folder delete
  refuses any folder whose own or nested subtree still holds messages (subtree
  derived from folder paths, not from a tree walk), and every dispatched command
  runs under an add-on-side deadline because Thunderbird calls can hang forever.
- Nothing is persisted — commands and results live only in the in-memory queue,
  and no mail content touches disk.
- Observed upstream shapes, verified vs assumed, and open questions:
  `specs/thunderbird/thunderbird-api.md`.

---

## Version Control

- **Do not auto-commit.** Only commit changes when the user explicitly requests it.
- Never push to a remote without an explicit request.

## Security Notes

- The github-proxy PAT is stored as a file in `secrets/` (gitignored) and injected as a Bearer token — agents never see it.
- The odoo-proxy credentials are stored as files in `secrets/` (gitignored) and injected into backend requests internally — agents never see them.
- The tasks-server has no secrets; it writes task files to a local volume (`/data/tasks/`).
- The llm-proxy OpenRouter key is stored as a file in `secrets/` (gitignored) and injected into backend requests internally — agent containers configured against the proxy never hold a provider key. The proxy is intentionally unauthenticated by default (localhost-only publish, single-user host, agents you control); pair it with a dedicated openrouter key carrying a small per-key spend limit, and set `LLM_PROXY_TOKEN` before the host is shared or the port is reachable beyond localhost.
- The thunderbird-proxy's three secrets are stored as files in `secrets/` (gitignored) and are **mandatory**; the add-on's options page holds the add-on token and the response secret (never the agent token). The agent token exposes your mailboxes (read, send as you) to anything that can reach port 8090, so the compose file publishes loopback-only and `ALLOWED_SENDERS` can restrict recipients.
- All proxies reject non-whitelisted endpoints, minimizing the attack surface.
