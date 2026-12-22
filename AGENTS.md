# agent-tools

A repository of lightweight proxy servers, agent skills, and templates for AI agents. It contains five Dockerized services (GitHub API proxy, Odoo task proxy, tasks server, LLM inference proxy, Thunderbird mail proxy), a wiki template, and agent skills.

The catalog — every service, its port, what it does, and the skills and templates on offer — is [README.md](README.md). Each service's own `README.md` is its agent-facing doc: endpoints, env vars, secrets setup, build/run, testing, troubleshooting.

---

## Conventions

- Stdlib-only for servers. Sole exception: tasks-server pins `cryptography` for agent-token
  sealing (user directive 2026-12-22, features/tasks-server-auth.md D1) — declared in its `pyproject.toml`.
- KISS, DRY, YAGNI — prefer the smallest elegant solution; no speculative abstractions, no unused knobs.
- The smallest change is chosen by a ladder, top rung first: does it need to exist at all → does
  something here already do it → the stdlib or the platform → a dependency already installed → one
  readable line. Stop at the first rung that holds and write the minimum there. A new dependency is
  never a free rung.
- A bug fix is one change in the shared code: grep every caller of what you touch, then fix the root
  cause once there — never patch a caller around a shared defect.
- Code you move or merge keeps its error handling and validation; a refactor that quietly drops them
  is a regression, not a simplification.
- Deletion beats addition, never at a trust boundary: validation of anything the caller controls,
  error handling that prevents data loss, and security checks stay even when they look unused.
- New non-trivial logic — a branch, a loop, a parser, a permission check — leaves one small test
  behind; trivial changes need none.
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

## Architecture

```
Agent → curl → localhost:8086 (github-proxy)  → api.github.com
Agent → curl → localhost:8087 (odoo-proxy)    → Odoo instance
Agent → curl → localhost:8088 (tasks-server)  → /data/tasks/ (markdown files)
Agent → curl → localhost:8089 (llm-proxy)     → openrouter.ai / local model server
Agent → curl → localhost:8090 (thunderbird-proxy) → command queue ← long-poll ← Thunderbird add-on
```

Those are the host's addresses. An agent running in a container — every `pia`
session — is on the `pia-network` network with the services and dials the container name
instead (`http://llm-proxy:8089`, `http://gh-proxy:8086`, …); the host's published
ports are not a route a container can take. `pia doctor` reports the topology.

All five services use a package-based structure (`github_proxy/`, `odoo_proxy/`, `tasks_server/`, `llm_proxy/`, `thunderbird_proxy/`) with separate `config.py`, `whitelist.py`, and `server.py` modules, `python:3.14-alpine` base images, and run via Docker Compose.

---

## Development Conventions

### Server Implementation

- **Package-based structure**: each proxy is a Python package with `config.py` (configuration and logging), `whitelist.py` (endpoint patterns — for llm-proxy a per-route table: prefix → upstream + method/path whitelist), and `server.py` (HTTP handler), plus per-service modules: odoo-proxy's `session.py`, tasks-server's `storage.py` and `auth.py` (hashed token store and project scopes), thunderbird-proxy's `bridge.py` (the in-memory command queue bridging agent requests to the add-on).
- **No external dependencies**: all code uses only the Python stdlib — except tasks-server's
  `auth.py` sealing, which uses the pinned `cryptography` (see its `pyproject.toml`).
- **Endpoint whitelisting**: all services match paths against compiled regexes; a non-matching path returns 404 with a uniform `{"error": "..."}` body, and a whitelisted path reached with a method it does not serve returns 405. Which methods each service implements, and where it deviates from those two defaults (a path/method pair it answers 404 for, a method with no handler at all, CORS preflights), is documented per service in its `README.md`.
- **Configuration via env vars**: `PORT` and `BIND_HOST` on all five, plus per-service vars listed in each server's `README.md`. Credentials are loaded from `secrets/` files by the Docker scripts and passed as env vars.
- **Graceful shutdown**: all servers register SIGTERM/SIGINT handlers; the handler dispatches `server.shutdown()` to a short-lived background thread (calling it on the signal handler's own thread deadlocks against `serve_forever()`), and all five run `ThreadingHTTPServer` with `daemon_threads` so concurrent clients never head-of-line-block and in-flight requests can't block shutdown.
- **Logging**: all requests log to `stderr` in format `[proxy] <ISO-8601> <METHOD> <PATH> <STATUS> from <IP>`.

### Docker

- All five services use `python:3.14-alpine` base images.
- Docker Compose files publish on `127.0.0.1`: that is the host's face. Containers
  reach a service by its `container_name` over the shared `pia-network`, created once
  per host by `pia init` (and ensured by `pia run`); the service `run-docker.sh` scripts
  only assert it exists — creating it inside a `--docker` session puts a colliding
  bridge in the agent's own namespace (compose declares it `external: true`,
  so no project removes it). Subnet `10.197.0.0/16`, override with `PIA_NETWORK_SUBNET`.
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

- A skill that reaches a proxy must auto-detect whether it runs inside a container (`.dockerenv` / cgroup checks) and switch between `localhost` and the service's container name on the `pia-network` network, so the same file works interactively on the host and inside a `pia` container.
- Keep the feature subfolder when installing — the flat layout risks skill-name shadowing:

  ```bash
  mkdir -p ~/.pi/agent/skills/<feature>
  cp -r skills/<feature>/<name> ~/.pi/agent/skills/<feature>/
  ```

  To run skills straight from a checkout instead, symlink the whole feature folder: `ln -s "$(git rev-parse --show-toplevel)/skills/<feature>" ~/.pi/agent/skills/<feature>`.
- The `feature/*` skills are a stripped-down `project/*` chain for adding features to an existing codebase — any codebase, this repo included: they discover conventions from the project's own docs and sibling components rather than assuming them. One spec file per feature at `features/<slug>.md` carries the spec, Tech Design, Implementation Notes and QA runs, and its Status line (`Specified → Designed → Built → Approved`) routes between the four skills.

---

## harnesses/pia — Pi Harness

A containerized [Pi Coding Agent](https://pi.dev) for isolated, interactive operation. The interface docs — the `pia` CLI command table, Docker access modes, inference wiring, monitor — are [harnesses/pia/README.md](harnesses/pia/README.md); its `docs/` folder holds the deep dives (Docker internals, `pia-network`, monitor internals).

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
- The tasks-server writes task files to a local volume (`/data/tasks/`) and its hashed agent-token store to a second volume (`/data/auth/`). Auth is optional: with `ADMIN_TOKEN` unset the server is open by design and logs an `AUTH DISABLED` warning at startup — internet-facing deployments must set it (operator policy; the server cannot detect a fronting TLS proxy). Agent tokens are 256-bit random strings; the store holds a SHA-256 hash (what authenticates) plus an AESGCM-sealed copy of the plaintext keyed by PBKDF2 over the optional `TOKEN_ENC_KEY` (else `ADMIN_TOKEN`) — a store copy without the seal key yields nothing usable. Plaintext is revealed on demand over `GET /admin/tokens/{id}/token` (admin only, 409 when unrecoverable; the request log records reveals by id). Tokens are minted and revoked over `/admin/tokens*` without a restart; both secrets come from `secrets/` (gitignored) via `run-docker.sh`.
- The llm-proxy OpenRouter key is stored as a file in `secrets/` (gitignored) and injected into backend requests internally — agent containers configured against the proxy never hold a provider key. The proxy is intentionally unauthenticated by default (localhost-only publish, single-user host, agents you control); pair it with a dedicated openrouter key carrying a small per-key spend limit, and set `LLM_PROXY_TOKEN` before the host is shared or the port is reachable beyond localhost.
- The thunderbird-proxy's three secrets are stored as files in `secrets/` (gitignored) and are **mandatory**; the add-on's options page holds the add-on token and the response secret (never the agent token). The agent token exposes your mailboxes (read, send as you) to anything that can reach port 8090 — which includes every container on the shared `pia-network`, whatever the publish — so the compose file publishes loopback-only to the host and `ALLOWED_SENDERS` can restrict recipients.
- All proxies reject non-whitelisted endpoints, minimizing the attack surface.
