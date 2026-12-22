# Pia

Containerized [Pi Coding Agent](https://pi.dev) for isolated, interactive operation.

Like talking to an agent in your terminal: several agents run in parallel, each in its own container, with inference through [llm-proxy](../../servers/llm-proxy/) and no provider credentials inside.

[Quick Start](#quick-start) · [Commands](#commands) · [Inference](#inference) · [Service Network](#service-network-pia-network) · [Docker Access](#docker-access) · [Exposing a Port](#exposing-a-port) · [Watching a Container](#watching-a-container) · [Behaviour](#behaviour-worth-knowing) · [Testing](#testing)

## Quick Start

```bash
bash scripts/build-docker.sh     # the agent image (pia) + the nested-daemon image (pia-dind:guard-v<N>)
bash scripts/install-pia.sh      # copy pia into ~/.local/bin (make sure it is on PATH)

pia run myproj -m /path/to/repo  # interactive agent; → pia-myproj
pia ask "Summarize the TODOs"    # one-shot prompt in an ephemeral container
```

`pia` never builds: both images must exist, and `build-docker.sh` (pass `--force` to ignore the layer cache) is the only place they are built.

## Commands

| Command | Description |
|---------|-------------|
| `pia init` | One-time host setup: create `pia-network` on the configured subnet — idempotent; a wrong-subnet network is reported, never rebuilt (`pia doctor fix network` rebuilds it) |
| `pia run [NAME] [OPTIONS]` | Start an agent container; auto-names `pia-XXXXXXXX` if NAME is omitted, starts an existing stopped one otherwise |
| `pia create [NAME] [OPTIONS]` | Create a stopped container without starting it (same options as `run`) |
| `pia ask [NAME] <prompt>` | One-shot non-interactive prompt (`pi --print`). No NAME → ephemeral container removed afterwards; `-m <dir>` gives it a workspace |
| `pia restart [NAME] [OPTIONS]` | Restart continuing the last pi session — unchanged flags resume in place, changed flags recreate and carry the conversation over, `--fresh` recreates with a clean session |
| `pia resume` / `pia rs` | Start the most recently stopped container and jump into its last session |
| `pia stop [NAME]` | Stop a container |
| `pia remove [NAME]` / `pia rm` | Stop **and remove** — the only command that removes a running one |
| `pia list` / `pia ls` | List agent containers (`-a` also shows the throwaway `NAME-dind` daemons) |
| `pia clean` | Remove all stopped containers; never removes kept (`pia-keep-*`) ones |
| `pia exec [NAME] [CMD]` | Run a command in a running container (no CMD → interactive shell) |
| `pia sh [NAME]` / `pia shell` | Interactive bash in a running container |
| `pia monitor [NAME]` | Live view of where requests go plus cpu/mem/net/tokens — charts on a terminal, one line per sample when piped |
| `pia urls [NAME]` | Every destination the container has called **since it was created** (`--all` for every request) |
| `pia dindlog [NAME]` | Nested-container guard refusals of a `--docker` session's daemon |
| `pia keep [NAME] [SUFFIX]` / `pia unkeep [NAME]` | Protect a container from `pia clean` (rename to `pia-keep-*`) / undo it |
| `pia rename [NAME] [NEW]` | Rename a running or stopped container |
| `pia doctor` | Report what is wrong with the setup (network, host exposure, ssh forwards, throwaway daemons, guard policy, docker socket, sandboxed runtime); changes nothing, exits non-zero on a finding |
| `pia doctor fix network` | Rebuild `pia-network` on the configured subnet, moving its containers — nothing stopped or removed |
| `pia doctor fix ssh\|dind\|guard` | Repair the sessions the named area reports — every repair prints what it destroys before touching anything; `docker-socket` and `runtime` are report-only |

Options of `pia run` / `create` / `restart`, placeable before or after the name:

| Option | Description |
|--------|-------------|
| `-m, --mount <dir>` | Mount `<dir>` at `/workspace` |
| `-e, --env <spec>` | Set an env var (repeatable): `NAME=VALUE`, or bare `NAME` to forward the host's value. `pia restart` carries specs over — unchanged resumes, changed recreates with the new value, omitted keeps the container's current one |
| `-p, --publish <[HOSTPORT:]PORT>` | Publish the container's `PORT` on the **host loopback** (repeatable; `HOSTPORT` defaults to `PORT`). The server inside must bind `0.0.0.0`. Fixed at creation — a changed set recreates, an omitted set carries over (see [Exposing a Port](#exposing-a-port)) |
| `-s, --ssh` | Forward the host SSH agent socket. `pia` verifies an agent actually *answers* it before promising SSH — see [SSH agent forwarding](docs/docker.md#ssh-agent-forwarding-is-a-mount-not-a-tunnel) |
| `--docker` | Private throwaway Docker daemon per session (see [Docker Access](#docker-access)) |
| `--docker-mount` | `--docker` plus the `-m` workspace mounted into the daemon at the same path, so nested bind mounts and compose configs resolve (requires `-m`) |
| `--docker-host` | Mount the raw **host** Docker socket — host-root-equivalent by design (one-line warning on every such start; refused by `pia ask`) |

## Inference

`extensions/llm-proxy.ts`, baked into the image at `~/.pi/agent/extensions/`, registers both providers through the proxy — there is **no `models.json`**. Two env vars are the whole configuration:

| Env var | Default | Meaning |
|---|---|---|
| `LLM_PROXY_URL` | `http://llm-proxy:8089` | proxy base URL; the extension appends the route prefixes. The default is the container name agents resolve on `pia-network` |
| `LLM_PROXY_TOKEN` | *(unset → dummy `"none"`)* | optional shared-secret Bearer, set to the proxy's own `LLM_PROXY_TOKEN` to enable its gate |

The extension sends these credentials only **to the proxy**, so containers carry no inference secrets at all — `pia` never reads, exports or forwards a provider key, and `docker inspect` shows none.

```bash
pia init                                              # once per host: creates pia-network
cd ../../servers/llm-proxy && ./scripts/run-docker.sh   # needs secrets/openrouter-api-key.txt
pia run myproj                                          # inside pi: /model → openrouter/… or mlx-serve/…
```

- `openrouter` overrides pi's built-in provider (its curated catalog, thinking levels and Claude dialect stay pi's — never copy a model list into the override); `mlx-serve` is a dynamic provider whose model list is fetched live from `GET /v1/models`, so loading, renaming or requantizing a local model needs no config edit or rebuild.
- **llm-proxy must be up and on `pia-network`.** A container created before that network existed fails with `ENOTFOUND llm-proxy`: recreate it (`pia rm <NAME>` then `pia run <NAME> …`); `pia doctor` lists every one in that state. A proxy running natively on the host is the documented exception — pass `LLM_PROXY_URL=http://host.docker.internal:8089` at creation.
- To make OpenRouter the default instead of the local model, set `defaultProvider`/`defaultModel` in `configs/settings.json` and rebuild — and `defaultModel` must name an id the live catalog actually reports, or pi falls back to its own default.

## Service Network (`pia-network`)

Agent containers and the five service containers share a user-defined bridge network, so an agent reaches `llm-proxy:8089` and the skills reach the other proxies **by container name** — the host's published ports are not a route a container can take. `pia init` creates it (and `pia run`/`create` still ensure it implicitly); the service `run-docker.sh` scripts only assert its existence and never create it — a nested `docker network create` inside a `--docker` session would put a second bridge on the same subnet in the agent's own namespace. The subnet is `10.197.0.0/16` (`PIA_NETWORK_SUBNET`); it is deliberately outside the ranges a nested `dockerd` claims, because the nested fence is a CIDR match, and `pia doctor` and every session touch report a nested network that overlaps it anyway. Network name, subnet reasoning, cut-over and the rootless-Docker checklist: [docs/network.md](docs/network.md).

## Docker Access

The image ships the Docker CLI and Compose plugin (no daemon). `--docker` gives the agent a **private, throwaway daemon** (`NAME-dind`) so it can build, run and test images without ever seeing the host socket. Full reference — architecture, plumbing, the nested-container guard, threat model, troubleshooting: [docs/docker.md](docs/docker.md).

| Mode | What it is | Threat model it survives |
|------|-----------|--------------------------|
| no `--docker` | no Docker at all | hostile workload, fully contained |
| `--docker` | sibling throwaway daemon with a nested-container guard | your own builds: credential isolation, and **with a sandboxed runtime** filesystem isolation too. On plain runc (Docker Desktop!) the daemon is privileged and the guard only blocks the no-exploit escapes — keep it to trusted code |
| `--docker-mount` | same daemon **plus** the `-m` workspace mounted into it | your own dev stacks: adds exactly one bind; the `--docker` caveats apply unchanged |
| `--docker-host` | the raw **host** socket | **nothing — host root by design** |

The danger of the input and the strength of the boundary move together: `--docker-host` sits *below* "no `--docker`", and when in doubt take the lower mode. Every dind daemon runs the guard — baked into `pia-dind:guard-v<N>` and installed as the daemon's own `runc`, fail-closed — which refuses `--privileged`, dangerous `--cap-add`s, host namespace joins and bind tricks that would otherwise reach host disks.

```bash
pia run myproj -m /path/to/project --docker-mount        # bind mounts resolve
docker exec pia-myproj-dind cat /var/log/pia-dind-guard.log   # guard refusals
```

## Exposing a Port

A session publishes nothing on the host by default, so a dev server started inside one has no host face. `-p` publishes it — Docker-style, decided at creation:

```bash
pia run myproj -m . -p 3000          # host curl 127.0.0.1:3000 → the session's server
pia run myproj -m . -p 8080:3000     # ... under a different host port
pia restart myproj -p 3000 -p 8081   # a changed set recreates; an omitted -p keeps the current set
```

Two facts explain every rule below, and both were measured rather than assumed:

- **A publish is frozen at container creation.** Docker cannot add one to a running container, so `pia` recreates when the set changes — which costs the container's writable layer (the pi session and the `-m` workspace survive; `restart` saves and restores the session).
- **A publish dials the container's interface address, never its loopback.** A server bound to `127.0.0.1` inside the session is not reachable through a publish — it gets a connection refusal. Bind `0.0.0.0`: `npm run dev -- --host`, `flask --host 0.0.0.0 run`, `uvicorn main:app --host 0.0.0.0`, `rails s -b 0.0.0.0`, `python -m http.server 3000 --bind 0.0.0.0`. Nothing about the host face widens: it stays `127.0.0.1:<port>`, so the port is reachable by local processes on your machine and never by the LAN — containers on `pia-network` reach the server by container name, not through the publish.

| Mode | Where the publishes are stamped | Cost of changing the set |
|------|--------------------------------|--------------------------|
| no `--docker`, `--docker-host` | the agent container | recreate the session |
| `--docker`, `--docker-mount` | the `NAME-dind` daemon, because a port belongs to a **network namespace** and the agent only borrows that one — the engine refuses `-p` on a borrowed namespace outright | recreate the daemon: running nested containers stop, images and volumes survive (daemon storage is a named volume) |

In `--docker` sessions the same rule reaches the nested tier: a nested container's published port is served inside the shared namespace, so publishing that same port with `-p` makes it reachable from the host. A nested port that was never published is not — there is no container-IP target. `pia ask` takes no `-p`: an ephemeral ask is removed the moment the prompt ends.

A host port already in use fails the session, and the error names the ports the container wanted; the engine allocates host ports at **start**, not at create, so `pia run`/`pia restart` fail immediately and a `pia create`d container meets the same named error at its first start. pi's footer shows what a session holds open — `pia-proj • mount ssh • :3000 :8081` — so the ports are visible from inside the session, not only from `docker port`.

## Watching a Container

`pia monitor` answers *where are its requests going and what is it costing* while you watch; `pia urls` answers *what has it called since it was created*. Both are passive `tshark` captures inside the container, and neither writes anything to disk.

```bash
pia monitor myproj -i 5      # named container, 5-second frames (default 1s; --no-chart for lines)
pia monitor myproj --raw     # destination lines only, streaming
pia urls myproj --all        # every logged request instead of the aggregate
```

- HTTPS exposes only the **hostname (SNI)** — a URL path is inside the encrypted envelope; cleartext HTTP (the local proxies) shows full URLs. Neither tool can see request *contents*, which would need a MITM proxy; deliberately not part of `pia`.
- `pia urls` reads `/var/log/pia-urls.log`, kept by an entrypoint-started logger for the container's whole life: it survives `pia stop` / `run` / `rs` and is lost only with `pia remove`.
- Monitor sparklines are the samples *this* monitor watched and end with it; the container's whole-life history is `pia urls`.
- Stop with `Ctrl-C`; the monitor then leaves nothing running in the container. It ends by itself if the container goes away.
- Requires an image built with `tshark` and the `pia-monitor` helper — containers from an older image get a hint to rebuild and `pia restart`. Internals, column sources and the measured chunk boundary: [docs/monitor.md](docs/monitor.md).

## Behaviour Worth Knowing

- **Naming.** `pia-` is added automatically; `pia list`, `pia clean` and `pia rs` match the prefix **or** the `com.docker.compose.project=pia` label stamped on every instance (plain `docker`, no compose file — see [docs/docker.md](docs/docker.md) §2). Kept containers are `pia-keep-*`.
- `pia rs` selects the container itself and takes no name; `pia clean` takes no arguments at all (`pia clean --help` prints usage rather than removing containers).
- `pia ask` treats its first argument as a `NAME` only if that container exists — otherwise a lone argument is the prompt, and an unknown first argument followed by more words is reported as a missing container. Quote the prompt or lead with a name that exists.
- `pia ask -m <dir>` mounts `<dir>` as `/workspace` in the throwaway container. The agent runs as root, so what it writes there is root-owned on the host. A **named** container's workspace was fixed at creation, so `-m` there is refused — recreate it with `pia restart <NAME> -m <dir>`.
- **`--ssh` forwards a socket file, and a socket file outlives its agent.** If the host agent restarts, the container keeps the dead one and nothing inside can repair it; `pia` therefore knocks (`ssh-add -l`, time-bounded) at creation and before every session, and `pia restart NAME --ssh` re-binds the forward.
- Every pi session and shell gets `PIA_CONTAINER_NAME`, resolved at exec time, so it survives `rename`/`keep`/`unkeep` (a rename *during* a session shows up in the next one). It overrides a creation-time `-e PIA_CONTAINER_NAME`, and pi's footer shows it.
- pi's footer also shows the container's **active run flags** beside the name — `pia-proj · mount ssh docker-host`. `PIA_CONTAINER_FLAGS` is derived at exec time from live Docker state (not from launch labels, so even containers created by an older `pia` report their real flags), in the canonical order `mount ssh docker docker-mount docker-host`; comma-separated in the variable, spaces in the footer, absent entirely when no flag is active. Like the name it is snapshotted when the session starts (`pia restart` changes show in the next session) and overrides a creation-time `-e PIA_CONTAINER_FLAGS`. `--docker-mount` reads as `docker` after a `pia rename` — the dind sibling's parent label keeps the old name.
- The footer's third segment is the session's **published host ports** — `pia-proj • mount ssh • :3000 :8081`. `PIA_CONTAINER_PORTS` is derived at exec time from whichever container carries them (the `NAME-dind` daemon in `--docker` sessions, read off the container's own state rather than the command line), and is absent entirely when nothing is published.
- Sessions live inside the container: deleting the container deletes the session.

## Testing

```bash
cd scripts
bash run-tests.sh                      # everything, including slow real-Docker tests
bash run-tests.sh run stop list        # only these commands
bash run-tests.sh extensions           # node unit tests (also: node --test "extensions/__test__/*.mjs")
```

Test containers (`pia-test-*`) are cleaned up when the runner exits, even on failure or interrupt; real containers are never touched. Each test registers the exact names it creates, so random-named containers are removed by name, with a pattern sweep only as a fallback.

## Documentation

- [docs/docker.md](docs/docker.md) — how pia uses Docker: agent container, dind lifecycle, nested-container guard, threat model, configuration, troubleshooting
- [docs/network.md](docs/network.md) — `pia-network` reasoning, cut-over, rootless verification checklist
- [docs/monitor.md](docs/monitor.md) — monitor/urls internals and measurements
- [../../servers/llm-proxy/README.md](../../servers/llm-proxy/README.md) — the inference proxy
