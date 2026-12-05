# agent-tools

A repository of lightweight proxy servers, agent skills, and templates for AI agents. It contains five Dockerized services (GitHub API proxy, Odoo task proxy, tasks server, LLM inference proxy, Thunderbird mail proxy), a wiki template, and agent skills.

The catalog — every service, its port, what it does, and the skills and templates on offer — is [README.md](README.md). Each service's own `README.md` is its agent-facing doc: endpoints, env vars, secrets setup, build/run, testing, troubleshooting.

---

## Conventions

Read [CONVENTIONS.md](CONVENTIONS.md) before writing anything — it holds the project-agnostic rules
(KISS/DRY/YAGNI, the change ladder, the comment policy) and binds this repo exactly like every other
project that links it. Do not restate those rules here; a second copy is what drifts. What follows is
true only of this repository.

- Stdlib-only for servers.

---

## Architecture

```
Agent → curl → localhost:8086 (github-proxy)  → api.github.com
Agent → curl → localhost:8087 (odoo-proxy)    → Odoo instance
Agent → curl → localhost:8088 (tasks-server)  → /data/tasks/ (markdown files)
Agent → curl → localhost:8089 (llm-proxy)     → openrouter.ai / local model server
Agent → curl → localhost:8090 (thunderbird-proxy) → command queue ← long-poll ← Thunderbird add-on
```

All five services use a package-based structure (`github_proxy/`, `odoo_proxy/`, `tasks_server/`, `llm_proxy/`, `thunderbird_proxy/`) with separate `config.py`, `whitelist.py`, and `server.py` modules, `python:3.14-alpine` base images, and run via Docker Compose.

---

## Development Conventions

### Server Implementation

- **Package-based structure**: each proxy is a Python package with `config.py` (configuration and logging), `whitelist.py` (endpoint patterns — for llm-proxy a per-route table: prefix → upstream + method/path whitelist), and `server.py` (HTTP handler), plus per-service modules: odoo-proxy's `session.py`, tasks-server's `storage.py`, thunderbird-proxy's `bridge.py` (the in-memory command queue bridging agent requests to the add-on).
- **No external dependencies**: all code uses only the Python stdlib.
- **Endpoint whitelisting**: all services match paths against compiled regexes; a non-matching path returns 404 with a uniform `{"error": "..."}` body, and a whitelisted path reached with a method it does not serve returns 405. Which methods each service implements, and where it deviates from those two defaults (a path/method pair it answers 404 for, a method with no handler at all, CORS preflights), is documented per service in its `README.md`.
- **Configuration via env vars**: `PROXY_PORT` and `BIND_HOST` on all five, plus per-service vars listed in each server's `README.md`. Credentials are loaded from `secrets/` files by the Docker scripts and passed as env vars.
- **Graceful shutdown**: all servers register SIGTERM/SIGINT handlers; the handler dispatches `server.shutdown()` to a short-lived background thread (calling it on the signal handler's own thread deadlocks against `serve_forever()`), and all five run `ThreadingHTTPServer` with `daemon_threads` so concurrent clients never head-of-line-block and in-flight requests can't block shutdown.
- **Logging**: all requests log to `stderr` in format `[proxy] <ISO-8601> <METHOD> <PATH> <STATUS> from <IP>`.

### Docker

- All five services use `python:3.14-alpine` base images.
- Docker Compose files bind to `127.0.0.1` to avoid exposing ports to the host network.
- Build scripts use `docker compose -p <project-name>` for project-scoped container naming.
- Each server has scripts for: `build-docker.sh`, `run-docker.sh`, `pause-docker.sh` (compose `stop` — stops without removing), `stop-docker.sh`, `lint-project.sh`, `test-project.sh`, `coverage-project.sh`, `clean-project.sh`.

### Tests

- Tests use `unittest` with `unittest.mock` for patching — `python3 -m unittest tests.test_server -v` from each server directory, or `./scripts/test-project.sh`. The thunderbird-proxy add-on additionally has node unit tests (`addon/__test__/`, `node --test`, vm-loaded `commands.js` with a stubbed `browser`), wired into its `test-project.sh`.
- Tests cover each service's whitelist, credential loading and injection, and HTTP-face semantics (status codes, methods, streaming, shutdown); the suites' own test names are the list.
- Tests import the server module directly (tasks-server prepends `sys.path`; the others import through the package directory/cwd) — no actual server is started.
- One suite lives outside `servers/`: `skills/misc/codebase-review-autopilot/scripts/test_review_status.py` pins the tracker-parsing contract the review autopilot stops on. Stdlib `unittest`, nothing wires it — run it directly with `python3`.

### Code Quality

- All servers use `ruff` for linting (see `pyproject.toml`) and `pyright` for type checking.
- Run `./scripts/lint-project.sh` in each server directory.

### Specs

- Each server keeps its specs under `specs/`, one folder per subject (OpenAPI 3.0.3, no `$ref` to external files; validated with `npx @redocly/cli lint`). The server's own HTTP face is `specs/proxy/openapi.yml` — `specs/server/openapi.yml` for the tasks-server, which is not a proxy. Upstream documents sit beside it in their own subject folder: `specs/github/` (the GitHub v3 REST API document), `specs/odoo/` (live HTTP captures of login, `web_read`, messages, post), `specs/openrouter/` + `specs/mlx-serve/`, and `specs/thunderbird/` (this repo's record of the Thunderbird add-on APIs).

---

## Agent Skills

Skills are markdown files (`SKILL.md`) organized under `skills/<feature>/<name>/`; they teach agents how to call the proxies via `curl`. The catalog of what exists is in [README.md](README.md), "Agent Skills".

- A skill that reaches a proxy must auto-detect whether it runs inside a container (`.dockerenv` / cgroup checks) and switch between `localhost` and `host.docker.internal`, so the same file works interactively on the host and inside a `pia` container.
- Keep the feature subfolder when installing — the flat layout risks skill-name shadowing:

  ```bash
  mkdir -p ~/.pi/agent/skills/<feature>
  cp -r skills/<feature>/<name> ~/.pi/agent/skills/<feature>/
  ```

  To run skills straight from a checkout instead, symlink the whole feature folder: `ln -s "$(git rev-parse --show-toplevel)/skills/<feature>" ~/.pi/agent/skills/<feature>`.
- The `feature/*` skills are a stripped-down `project/*` chain for adding features to an existing codebase — any codebase, this repo included: they discover conventions from the project's own docs and sibling components rather than assuming them. One spec file per feature at `features/<slug>.md` carries the spec, Tech Design, Implementation Notes and QA runs, and its Status line (`Specified → Designed → Built → Approved`) routes between the four skills.

---

## harnesses/pia — Pi Harness

A containerized [Pi Coding Agent](https://pi.dev) for isolated, interactive operation. The full docs — the `pia` CLI command table, Docker access modes and guard, inference wiring, monitor — are [harnesses/pia/README.md](harnesses/pia/README.md).

- Build with `bash scripts/build-docker.sh` from `harnesses/pia/`. The build context is the repository root, so all `COPY` paths in the Dockerfile are relative to that.
- The image registers all inference through `extensions/llm-proxy.ts` — the single pi provider extension — so it carries **no `models.json`**; `LLM_PROXY_URL` and the optional `LLM_PROXY_TOKEN` are the only config.
- Unit tests: `node --test harnesses/pia/extensions/__test__/`, or the full suite with `bash harnesses/pia/scripts/run-tests.sh` (pass command names to filter out the slow Docker-based ones; `run-tests.sh extensions` runs only the node tests).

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
- `CONVENTIONS.md` is published at a public URL and its text is obeyed by agents that have never seen this repo, so nothing host-specific — paths, ports, internal URLs, tokens — may ever enter it.