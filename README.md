# agent-tools

Run [Pi Coding Agent](https://pi.dev) instances safely in Docker — and give those agents something safe to talk to.

The centerpiece is **`pia`**, a CLI that runs multiple isolated pi agents in parallel, each in its own container with its own workspace and session, with full visibility into where their network requests actually go. Around it sits a set of tiny proxy servers that expose narrow, whitelisted APIs with credentials injected internally — so an agent can open a PR or read a ticket without ever seeing a token — plus the agent skills and templates that tie it all together.

Everything is deliberately minimal: **Python-stdlib-only** servers (no pip installs — the sole exception is tasks-server's pinned `cryptography` for token sealing), each running as a **single Docker container**, each rejecting every endpoint it doesn't explicitly know.

[Harnesses](#harnesses-harnesses) · [Proxies](#proxies-servers--what-agents-talk-to) · [Skills](#agent-skills-skills) · [Templates](#templates-templates) · [Quick Start](#quick-start) · [Development](#development) · [Security](#security-notes)

## Harnesses (`harnesses/`)

Isolated agent runtimes — containers that an agent works inside of, with you in control of what it can touch. Currently one: **`pia`**, a harness for the Pi Coding Agent. More may follow.

### `pia` — run pi agents in isolated containers

Like talking to an agent in your terminal — except it can't touch your machine.

- **Isolation** — the agent works on a mounted directory inside its own container; your home directory, dotfiles, and credentials stay out of reach (opt-in mounts only).
- **Many agents at once** — `pia run backend-api -m ~/backend --ssh` and `pia run frontend -m ~/frontend` in parallel, each with its own name, workspace, and pi session you can `pia rs` back into.
- **One-shot agents** — `pia ask "…"` runs a single prompt in an ephemeral container; `pia create` + `pia ask myproj …` reuses a prepared one.
- **Full network visibility** — `pia monitor` and `pia urls` show exactly where an agent's requests go (see below).
- **Convenience flags** — `--ssh` forwards your SSH agent (private keys never mount), `--docker` gives the agent its own throwaway Docker daemon for building and testing images (strictly opt-in; root inside the session).

```bash
pia run myproj -m /path/to/repo --ssh   # interactive agent on a repo
pia ask "Summarize the TODOs in this repo"  # one-shot, ephemeral container
pia list                                # all agent instances
pia stop myproj && pia rs               # stop, then resume the last session
```

**Watching an agent (`pia monitor`, `pia urls`).** A passive `tshark` capture inside each container shows *where the agent's requests actually go* — live with `pia monitor` (destinations plus CPU/memory/net per sample), retrospectively with `pia urls`, which reports every destination called since the container was created and survives stop/start cycles. HTTPS exposes the hostname (SNI); cleartext HTTP — your traffic to the local proxies — shows full URLs. The monitor itself logs nothing.

The rest of the `pia` surface is routine lifecycle management: `create`, `start/run`, `stop`, `remove`, `restart`, `exec`, `sh`, `clean`, plus `keep`/`unkeep`/`rename` to protect a session container from cleanup. Full command reference: [harnesses/pia/README.md](harnesses/pia/README.md); monitor internals and Docker-socket caveats: [harnesses/pia/docs](harnesses/pia/docs).

## Proxies (`servers/`) — what agents talk to

Handing an agent a GitHub token or an Odoo login is risky and noisy: the credential ends up in context windows, logs, and shell history, and the agent can call far more than it needs. These proxies flip that around:

- **Least API surface** — every path outside a small regex whitelist is refused (404/405, uniform `{"error": …}` body). The github-proxy, for example, only speaks PR and review endpoints.
- **Credentials never leave the container** — PATs and logins live in gitignored `secrets/` files, are injected server-side, and agents authenticate by talking to `localhost`.
- **Zero dependencies** — stdlib-only Python, so images are tiny, audits are trivial, and nothing rots (one waiver: tasks-server pins `cryptography` to seal agent tokens).
- **Agent-ready** — each service ships matching `SKILL.md` files so any agent can learn the API by reading one markdown file and calling it with `curl`.

| Server | Port | What it does |
|--------|------|--------------|
| [github-proxy](servers/github-proxy/) | 8086 | Reverse proxy for the GitHub REST API, restricted to pull requests, reviews, review comments, and issues. Injects a PAT as a Bearer token. |
| [odoo-proxy](servers/odoo-proxy/) | 8087 | Application server over Odoo: manages the login session internally and exposes `/task/data`, `/task/messages`, and `/task/message` for project tasks. |
| [tasks-server](servers/tasks-server/) | 8088 | REST API + zero-dependency web UI for tasks stored as markdown files with YAML frontmatter, organized per project with auto-incrementing IDs. Optional Bearer-token auth with per-token project scopes; agent tokens minted/revoked over HTTP, no restart, recoverable via an admin-only reveal route. |
| [llm-proxy](servers/llm-proxy/) | 8089 | Credential-injecting reverse proxy for LLM inference. One host:port, one path prefix per provider — `/openrouter` → openrouter.ai, `/mlx-serve` → a local OpenAI-compatible server — per-route endpoint whitelist, optional model allowlist, unbuffered SSE passthrough. |
| [thunderbird-proxy](servers/thunderbird-proxy/) | 8090 | Mail for agents. REST calls become commands from a closed set, executed by a bundled Thunderbird add-on that long-polls the proxy (an add-on can't be called over HTTP, so the bridge dials out) — read, search, flag, move, delete, draft, and send through your Thunderbird identity, attachment manifests, raw-byte downloads, and attach-on-send/draft, plus folder create/rename/delete. |

Each server's README carries its endpoints, setup, secrets and configuration. The
routing diagram — request path, port, upstream for every service — is in
[AGENTS.md](AGENTS.md), "Architecture".

## Agent Skills (`skills/`)

`SKILL.md` files that teach an agent how to use each tool — plain markdown, `curl`-based, no MCP or JSON-RPC needed, and container-aware (`localhost` on the host, the service's container name inside a container).

| Feature | Skills |
|---------|--------|
| feature | `feature-spec`, `feature-design`, `feature-implement`, `feature-qa` |
| git | `commit`, `commit-staged` |
| github-proxy | `github-create-pull-request`, `github-review-pull-request`, `github-manage-issues` |
| odoo-proxy | `odoo-get-task-data`, `odoo-get-task-messages`, `odoo-post-task-message` |
| project | `project-new-project`, `project-write-spec`, `project-architecture`, `project-implement`, `project-refine`, `project-qa`, `project-doctor`, `project-help`, `project-autopilot` |
| tasks-server | `tasks-server` |
| thunderbird-proxy | `thunderbird-mail` |
| misc | `codebase-review`, `codebase-review-autopilot`, `loop-prompt`, `incident-report` |

Install into `~/.pi/agent/skills/<feature>/<skill>/` — the exact commands, the subfolder rule and the symlink variant are in [AGENTS.md](AGENTS.md), "Agent Skills".

## Templates (`templates/`)

- [llm-wiki](templates/llm-wiki/) — a template for LLM-assisted knowledge bases: an idea file you hand to any coding agent, plus the wiki spec and conventions it should maintain.
- [conventions.md](templates/misc/conventions.md) — the project-agnostic coding rules (the change ladder, the comment policy) as a standalone file, ready to link or copy into your own project's `AGENTS.md`.

## Quick Start

**Run an agent** (Docker required):

```bash
bash harnesses/pia/scripts/build-docker.sh
bash harnesses/pia/scripts/install-pia.sh
pia run myproject -m /path/to/repo
```

**Run the proxies** it talks to — each with its own scripts:

The `localhost` URLs are the host's face. A container — every `pia` agent — reaches
the same services by name on the shared `pia-network`: `http://gh-proxy:8086`,
`http://odoo-proxy:8087`, `http://tasks-server:8088`, `http://llm-proxy:8089`,
`http://thunderbird-proxy:8090`.

```bash
# once per host — the shared pia-network every service joins:
pia init

# github-proxy — needs a PAT in secrets/ first:
#   echo "ghp_..." > secrets/github-personal-access-token.txt
cd servers/github-proxy && ./scripts/build-docker.sh && ./scripts/run-docker.sh
curl -s http://localhost:8086/user

# tasks-server — open by default (UI included); auth is opt-in:
#   python3 -c "import secrets; print(secrets.token_urlsafe(32))" > secrets/admin-token.txt
cd servers/tasks-server && ./scripts/build-docker.sh && ./scripts/run-docker.sh
open http://localhost:8088/ui

# llm-proxy — OpenRouter key optional (only the /openrouter route needs it):
#   echo "sk-or-..." > secrets/openrouter-api-key.txt
cd servers/llm-proxy && ./scripts/build-docker.sh && ./scripts/run-docker.sh
curl -s http://localhost:8089/openrouter/v1/models

# thunderbird-proxy — three mandatory secrets; Thunderbird + bridge add-on must be running:
#   openssl rand -hex 32 > secrets/thunderbird-proxy-token.txt
#   openssl rand -hex 32 > secrets/thunderbird-addon-token.txt
#   openssl rand -hex 32 > secrets/thunderbird-addon-secret.txt
cd servers/thunderbird-proxy && ./scripts/build-docker.sh && ./scripts/run-docker.sh
curl -s -H "Authorization: Bearer $(cat secrets/thunderbird-proxy-token.txt)" http://localhost:8090/status

# stop any service
./scripts/stop-docker.sh
```

odoo-proxy works the same way but needs four credential files in `secrets/` (`odoo-db`, `odoo-url`, `odoo-user`, `odoo-password`) — see its README. thunderbird-proxy additionally ships a MailExtension add-on (`servers/thunderbird-proxy/addon/`) that you install into Thunderbird once — see its README.

## Development

The `pia` CLI has its own test suite (`harnesses/pia/scripts/run-tests.sh`, filterable by command — see the harness README). Each server ships scripts for its whole lifecycle (build/run/pause/stop for Docker, lint/test/coverage/clean for Python — listed in [AGENTS.md](AGENTS.md), "Development Conventions"). Server tests are plain `unittest` and import the server module directly; no server needs to be running:

```bash
cd servers/github-proxy && python3 -m unittest tests.test_server -v
```

## Documentation

[AGENTS.md](AGENTS.md) is the full project reference — architecture, development conventions (the project-agnostic rules live there too; a standalone copy is available at [templates/misc/conventions.md](templates/misc/conventions.md)), per-server technical details, repo-specific rules, and security notes. [harnesses/pia/README.md](harnesses/pia/README.md) covers the harness in depth. Both are written to be read by humans and agents alike.

## Security Notes

- All credentials live in `secrets/` directories, which are gitignored; only `.gitkeep` files are committed.
- Every proxy rejects non-whitelisted endpoints by default.
- Docker Compose binds all proxy ports to `127.0.0.1` — nothing is exposed to the network.
- `pia` containers mount nothing by default; `--ssh` forwards the agent socket (keys never mount), and `--docker` is strictly opt-in because socket access is root-equivalent on the host.

## License

Released under the [MIT License](LICENSE).