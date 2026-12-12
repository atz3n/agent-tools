# Pia

Containerized [Pi Coding Agent](https://pi.dev) for isolated, interactive operation — like talking to an agent in your terminal.

## Quick Start

### Build

```bash
bash scripts/build-docker.sh
```

Builds both images: the agent image (`pia`) and the nested-daemon image
(`pia-dind:guard-v<N>`, built from `docker/pia-dind/` on top of the
upstream `docker:29-dind` — it carries the nested-container guard and its
jq parser). This is the only place either image is built; the `pia` CLI
never builds, it requires both to exist.

To force a completely fresh build that ignores all cached Docker layers, pass
`--force` (alias `--no-cache`):

```bash
bash scripts/build-docker.sh --force
```

## Multi-Instance Manager (`pia`)

The `pia` CLI lets you run multiple pi-agent containers in parallel, each with its own name.

### Usage

| Command | Description |
|---------|-------------|
| `pia run [NAME]` | Start a new agent container (auto-names if omitted) |
| `pia run -m /path` | Start with `/path` mounted into `/workspace` |
| `pia run --ssh` | Start with host SSH agent socket mounted |
| `pia run --docker` | Start with a throwaway sibling Docker daemon (opt-in; no host socket) |
| `pia run --docker-host` | Start with the HOST Docker socket mounted (host-root-equivalent!) |
| `pia run myproj -m . --ssh` | Start with name, mount, and SSH |
| `pia run mail -e THUNDERBIRD_PROXY_TOKEN` | Start with the host's `THUNDERBIRD_PROXY_TOKEN` forwarded into the container |
| `pia create [NAME] [OPTIONS]` | Create a stopped container without starting it (same options as `pia run`) |
| `pia stop [NAME]` | Stop a named container |
| `pia remove [NAME]` / `pia rm [NAME]` | Stop and remove a named container |
| `pia list` / `pia ls` | List all agent containers |
| `pia clean` | Remove all stopped agent containers (kept `pia-keep-*` containers are never removed) |
| `pia resume` / `pia rs` | Start the most recently stopped agent container and jump straight into its last pi session |
| `pia ask [NAME] <prompt>` | One-shot non-interactive pi prompt (`pi --print`); omit NAME for an ephemeral container, `-m <dir>` to give it a workspace |
| `pia restart [NAME] [OPTIONS]` | Restart a named container, continuing its last pi session — unchanged/omitted flags resume in place, changed flags re-create but carry the conversation over, `--fresh` forces a recreate with a clean session |
| `pia exec [NAME] [CMD]` | Execute a command in a running container |
| `pia sh [NAME]` / `pia shell [NAME]` | Open an interactive bash shell in a running container (NAME may be omitted if only one is running) |
| `pia monitor [NAME]` | Live view of where the container's requests go, plus CPU/memory/net — drawn as charts on a terminal, one line per sample when piped (terminal only, the monitor itself logs nothing) |
| `pia urls [NAME]` | Every destination/URL the container has called **since it was created** (aggregated; `--all` for every request) |
| `pia dindlog [NAME]` | Nested-container guard refusals of the agent's throwaway Docker daemon (works even after a kill-switch exit) |
| `pia keep [NAME] [SUFFIX]` | Protect a container from `pia clean` (renames it to `pia-keep-*`) |
| `pia unkeep [NAME]` | Remove the keep protection (renames it back to `pia-*`) |
| `pia rename [NAME] [NEW]` | Rename a container (running or stopped) |
| `pia doctor` | Report what is wrong with the setup (the service network today); changes nothing, exits non-zero when it finds something |
| `pia doctor fix network` | Rebuild the `pia-network` network on the configured subnet, moving its containers — nothing is stopped, recreated or removed |

### Naming

- If no `NAME` is provided, a random name is generated: `pia-XXXXXXXX` (8 random alphanumeric characters)
- You can assign any name: `pia run my-project` (prefix `pia-` is added automatically)
- `pia list` shows all containers matching the `pia-` prefix (or the `pia` project label)
- Kept containers carry the `pia-keep-` prefix — `pia clean` skips them, `pia list` still lists them

### Container Project

Docker has no project concept of its own — a "project" is just a container
label, `com.docker.compose.project`. `pia` stamps it with plain
`docker create/run --label`; compose is never called and no compose file is
involved. All agent instances then group under a single **pia** project, the
same way the `tasks-server` containers group:

```bash
# plain docker filter — the primary way to see the project
docker ps -a --filter label=com.docker.compose.project=pia

# project views also pick it up
docker compose ls
# NAME                STATUS          CONFIG FILES
# pia                 running(2)      N/A
# tasks-server        running(1)      /path/to/agent-tools/servers/tasks-server/docker/docker-compose.yml
```

Each instance additionally carries:

| Label | Value | Why |
|-------|-------|-----|
| `com.docker.compose.project` | `pia` | the project name the views group by |
| `com.docker.compose.service` | container suffix (`pia-backend-api` → `backend-api`) | keeps instances distinguishable inside the project |
| `com.docker.compose.config-hash` | per-container hash | project views ignore containers without it |
| `com.docker.compose.oneoff` | `False` | one-off containers are hidden from project views |

`CONFIG FILES` shows `N/A` for the project because there is no compose file — that is expected, and `docker compose ls` prints one warning line about the missing label. Nothing else consumes it: `pia`, `docker ps`, and Docker Desktop work as usual.

`pia ls`, `pia clean`, and `pia rs` match containers by the `pia-` name prefix **or** this label, so containers started before the labels existed are still listed.

### Examples

```bash
# Start with auto-generated name
pia run
# → pia-k3m9x2p1

# Start with custom name
pia run backend-api
# → pia-backend-api

# Start with mount and SSH
pia run myproj -m /path/to/project --ssh

# Start with Docker access (build/run/test images from inside the agent) —
# a private, throwaway daemon per session; the host socket stays invisible.
# '--docker-mount' also mounts the workspace into that daemon, so bind
# mounts and compose configs resolve (see the Docker Access section).
pia run myproj -m /path/to/project --docker
pia run myproj -m /path/to/project --docker-mount

# Create a stopped container now (name + mount set up), use it later with 'pia ask'
pia create myproj -m /path/to/project
pia ask myproj Summarize the open tasks in /workspace

# List all containers
pia list
# → pia-k3m9x2p1      running    5 minutes ago
# → pia-backend-api   stopped    2 hours ago

# Interact with a running container
pia exec myproj ls /workspace
pia exec myproj        # opens interactive shell
pia sh myproj          # interactive bash shell (same thing, dedicated command)
pia sh                 # shell in the only running container

# Stop and remove
pia stop myproj
pia remove myproj

# Remove all stopped agent containers at once (kept containers are preserved)
pia clean

# Restart keeping the pi conversation: unchanged flags resume in place,
# changed flags re-create the container but restore the session ('pi --continue')
pia restart myproj -m . --ssh

# Force a recreate with a clean pi session
pia restart myproj --fresh

# Resume the latest stopped container and continue its last pi session
pia rs

# One-shot non-interactive prompt (ephemeral container, removed afterwards)
pia ask "Summarize the TODOs in this repo"

# ... about a folder: '-m' mounts it as /workspace in that throwaway container
pia ask -m . "What TODOs are in this repo?"

# One-shot prompt inside a named container (started if stopped, session kept)
pia ask myproj Summarize the open tasks

# Protect a session container from 'pia clean' (renames pia-myproj -> pia-keep-myproj)
pia keep myproj

# Keep under an explicit name (-> pia-keep-my-session)
pia keep myproj my-session

# Remove the protection (-> pia-myproj)
pia unkeep myproj

# Rename a container
pia rename old-name new-name
```

### Options

| Option | Description |
|--------|-------------|
| `-m, --mount <dir>` | Mount the specified directory into `/workspace` |
| `-e, --env <spec>` | Set an environment variable in the container (repeatable). `NAME=VALUE` sets it directly; bare `NAME` forwards the host's value (like `docker run -e NAME`). `pia restart` carries specs over: unchanged → plain resume, changed → recreate with the new value, omitted → keep the container's current user env — on every recreate, including `--fresh`, which resets the pi session, not the environment |
| `-s, --ssh` | Forward the host SSH agent socket into the container (`/tmp/ssh-agent.sock`). `pia` verifies an agent actually *answers* it before promising SSH — see [SSH agent forwarding](docs/docker.md#ssh-agent-forwarding-is-a-mount-not-a-tunnel) |
| `--docker` | Throwaway sibling Docker daemon per session (safe default, see below). Grants the agent root over the session — use it for your own code only |
| `--docker-mount` | `--docker` plus the `-m` workspace mounted into the daemon at the same path (requires `-m`) |
| `--docker-host` | Mount the raw **host** Docker socket — host-root-equivalent by design (loud banner, refused by `pia ask`) |
| `-h, --help` | Display help message |

Monitor options (`pia monitor`):

| Option | Description |
|--------|-------------|
| `-i, --interval <sec>` | Seconds per resource sample (default `1`); with `--raw`, the length of one capture chunk (default `5`). `-i 5` makes for a calmer chart |
| `--raw` | Stream destination lines continuously, without the resource summary |
| `--chart` | Draw the chart dashboard even when stdout is not a terminal (escape codes then go into the pipe too — mostly for testing it) |
| `--no-chart` | One line per sample, even on a terminal |
| `-h, --help` | Display help message |

URL-history options (`pia urls`):

| Option | Description |
|--------|-------------|
| `-a, --all` | Print every logged request in order, without aggregation |
| `-h, --help` | Display help message |

### Notes

- Containers are named with the `pia-` prefix — `pia run` starts an existing stopped container or creates a new one
- `pia create` accepts the same options as `pia run` (`-m`, `-e`, `--ssh`, `--docker`) but only creates the container and leaves it stopped; it fails if a container with that name already exists. Start it later with `pia run <NAME>` or run a one-shot prompt with `pia ask <NAME> <prompt>` (which starts the container, runs the prompt, and stops it again)
- `pia resume` / `pia rs` start the most recently stopped container (by stop time, not creation time) and attach pi with `--continue`, so you land directly in the last session instead of reopening it; `pia run <NAME>` on a stopped container does the same for that container
- `pia resume` selects the container itself and **takes no name** — `pia rs myproj` is rejected with a hint to use `pia run myproj`, rather than silently resuming a different session
- `pia list` takes no arguments except `-a`/`--all` (which also shows the throwaway `NAME-dind` daemon containers, hidden by default); `pia clean` **takes no arguments** — an argument is rejected rather than ignored, so `pia clean --help` prints usage instead of removing containers
- `pia ask` runs `pi --print` through `docker exec` (no TTY needed); in a named container the exchange is saved as a session you can later open with `pia rs`
- **`--ssh` forwards a socket file, and a socket file outlives its agent.** The mount points at the agent's socket *object*, so when the host agent restarts the container keeps the dead one: the file is still there, `ssh-add -l` says `Connection refused`, and nothing inside the container can repair it. `pia` therefore knocks instead of just looking (`ssh-add -l`, time-bounded) — at creation, and again before every session — and `pia restart NAME --ssh` re-binds the forward through the recreate path (pi conversation carried over, container filesystem reset). If the host socket is itself dead, no recreate can help: fix the host agent first
- `pia sh` (alias `pia shell`) opens `/bin/bash` in a *running* container for manual work; it uses a real TTY when you have one, and when `NAME` is omitted it picks the only running agent container (otherwise it asks for a name)
- `pia monitor` reads the same "only running container" fallback as `pia sh`; it ends by itself if the container goes away, and it stops the capture inside the container when it ends — by Ctrl-C or otherwise (the URL logger that backs `pia urls` is deliberately *not* stopped — it runs for the container's whole life). It charts on a terminal and prints lines when piped, so `pia monitor proj > log.txt` stays readable
- `pia urls` reads the request log the container's entrypoint keeps from creation onwards; it works any time, for the container's whole life (see [Request History](#request-history-pia-urls))
- `pia ask` treats its first argument as a container `NAME` only if that container exists. If it doesn't, a lone first argument becomes the prompt of an ephemeral ask, while a first argument followed by more prompt words is reported as a missing container rather than swallowed into the prompt — so quote the prompt (`pia ask "summarize this repo"`) or lead with a name that exists
- `pia ask -m <dir>` (no `NAME`) mounts `<dir>` as `/workspace` and runs the prompt in it — the one-shot way to ask about a folder. The agent runs as root, so anything it writes there is root-owned on the host. A **named** container's workspace was fixed when it was created, so `-m` there is refused rather than ignored; recreate it with `pia restart <NAME> -m <dir>`
- `pia remove` (alias `pia rm`) is the only command that removes a running container; `pia clean` removes only stopped ones, and never removes kept (`pia-keep-*`) containers
- `pia keep` / `pia unkeep` / `pia rename` work on running and stopped containers alike (they only rename, never stop or remove)
- Sessions are stored inside the container — deleting the container deletes the session
- `pia` never forwards provider credentials into containers — inference runs through [llm-proxy](../../servers/llm-proxy/), which injects keys server-side (see [Inference via llm-proxy](#inference-via-llm-proxy))
- Options can be placed before or after the name (e.g., `pia run -m /path myproj` or `pia run myproj -m /path`)
- `--docker-mount` is `--docker` plus exactly one bind: it **requires** `-m`, mounts that directory into the *daemon* at the same path so nested bind mounts resolve, and recreates the daemon when the workspace changes. `pia ask` accepts it only for ephemeral sessions (see [docs/docker.md](docs/docker.md))
- Containers are labelled with the `pia` project (see [Container Project](#container-project)); `pia list`, `pia clean`, and `pia rs` match them by the `pia-` name prefix or by that label

## Watching a Container (`pia monitor`)

`pia monitor` answers two questions about a running agent container: **where do its
network requests go**, and **what is it costing**. It prints to the terminal and
the monitor itself writes nothing — no log file in the container, none on the
host. (The container separately keeps a destination log for `pia urls`; the
monitor neither reads nor writes it.)

```bash
pia monitor                  # the only running container, 1-second samples
pia monitor myproj -i 10     # a named container, 10-second samples
pia monitor myproj --raw     # just the destination lines, streaming
```

Each sample prints the destinations seen in that interval, then one resource line
(this is the **line view** — what a terminal gets is [the dashboard
below](#the-chart-dashboard), and a pipe always gets these lines):

```
14:03:11  TLS   api.anthropic.com (142.250.72.1)   x3
14:03:13  HTTP  GET localhost:8088/tasks?status=open
14:03:14  TLS   registry.npmjs.org (104.16.0.0)
-- cpu 4.2% of 8 core(s)  mem 300.0MiB/2.0GiB (14.6%)  pids 12  net -12.0KiB +4.0KiB  tok in 262.1k (in 8.2k + cached 254.0k) out 21.5k $0.42  [1s]
```

### The chart dashboard

On a terminal that same sample is **drawn** instead of printed: one frame per
interval, replacing itself in place rather than scrolling.

```bash
pia monitor                      # charts, because stdout is a terminal
pia monitor myproj -i 5          # a calmer frame: one redraw every 5 seconds
pia monitor myproj --no-chart    # the line view above, on a terminal too
pia monitor myproj | tee log.txt # the line view: a pipe gets no escape codes
```

```
 pia-k3m9x2p1                up 01:02:05        pids 12   peak cpu 6.8%/mem 813.0MiB
────────────────────────────────────────────────────────────────────────────────
 cpu  4.2% of 8 cores          ▁▇▁▂▇▁▂▇▁▁
 mem  300.0MiB/2.0GiB (14.6%)  ▇▇▇▇░░░░░░░░░░░░░░░░░░░░
 net  ↓12.0KiB ↑4.0KiB         rx ▁▇▁▁▇▁▁▇▁▁ tx ▁▇▁▁▇▁▁▇▁▁
 tok  in 25.2M (in 1.2M + cached 24M)  out 84k  $2.31

destinations  this cycle: 18   total: 197   targets: 5
 x22   HTTP  GET localhost:8088/tasks?status=open
 x151   TLS   api.github.com (20.205.243.168)
 x7    TLS   api.anthropic.com (142.250.72.1)
 x14   TLS   registry.npmjs.org (104.16.0.0)
 x3    HTTP  POST localhost:8086/repos/x/y/pulls

Ctrl-C to stop · every 1s · -i 5 for a calmer chart · --no-chart for the line view
```

What is on it, and why:

| Part | Shows | Notes |
|------|-------|-------|
| header | name, uptime, current `pids` and the run's **peak cpu/memory** | peaks describe the whole session, so they sit next to the uptime; on a narrow terminal the tail is truncated with `~` rather than wrapped |
| `tok` | the agent's **token usage**, cumulative across **all sessions** the container stores, on its own row under `net` — the input **total** with the uncached + cache-read split in parentheses, and output, like pi's own `/usage`, plus cost when the provider reports one | cached reads and fresh prompt tokens are different money, and the cached side dwarfs the other once a session settles — the row leads with the whole and shows the parts, so nobody does token arithmetic mid-glance. Sessions live on the container's filesystem: the total survives stop/start and `pia resume`, and ends with `pia remove`. The row exists because this figure did not survive a squeezed header |
| `cpu` | newest percent + sparkline of the run | scaled to the run's own maximum, so a container that goes busy after an hour of quiet still lights up — but one step below the top: the highest block is never drawn, so a busy container shows a line with a gap above it, and dips stay visible instead of flattening into a wall |
| `mem` | gauge against the limit | with no limit there is no percentage to gauge, so the row prints `unlimited` and shows the history instead — the same call line mode makes; the run's peak is in the header |
| `net` | newest ↓/↑ deltas + two sparklines | rx and tx are separate series: a download and an upload are not the same story |
| destinations | one row per URL, **most recently called first** (the last sample a destination appeared in), its accumulated hits as the tie-break | what the container is talking to NOW sits on top, and a page the agent stopped looking at sinks; counts still add up across samples, so a polled URL keeps one stable, growing row instead of flickering between `x1` and `x0`. No gauge trails the URL: the count is the whole story, and the freed columns show longer URLs in full |

Three properties worth knowing:

- **The frame lives on the alternate screen** (`ESC[?1049h`), so when the monitor
  ends the terminal is exactly as it was — scrollback included. Nothing is left
  behind visually, just as nothing is left behind in the container.
- **The history is in memory and ends with the monitor.** Sparklines are the
  samples *this* monitor watched, not the container's history: no file is written,
  in chart mode or out of it. For the whole life of the container there is
  [`pia urls`](#request-history-pia-urls).
- **The sample itself is machine-readable.** The helper prints one more line per
  cycle (`#stats cpu=… mem=… rx=… tx=… tok_in=… tok_cache=… tok_out=…`) and the host charts
  *that*, rather than parsing numbers back out of the human summary line. An image built before that
  line existed prints a normal cycle, so the monitor notices, says so once, and
  finishes in the line view — rebuild and `pia restart` to get charts.

`--chart` forces a frame even when stdout is not a terminal. That is what the test
suite uses to drive the renderer without a pty; normally you want the automatic
choice, which keeps pipes and log files free of escape codes.

How it works: `docker exec` runs `pia-monitor` inside the container (from
`docker/pia/monitor-inside.sh`), which captures with `tshark` on the container's own
interface and reads CPU/memory/pids from the container's cgroup files plus
`/proc/net/dev`. Repeated hits to the same destination within an interval collapse
to a single line with an `xN` counter. Stop with `Ctrl-C`.

Every pass is a separate `docker exec`, and `--raw` is no exception: it runs the
capture in chunks (`-i`, default 5 seconds). That is what lets the command notice a
container that stopped (one endless `docker exec` would simply hang), and it bounds
what an interrupted monitor can leave behind — which it does not leave anyway,
because `pia monitor` stops `pia-monitor` inside the container on its way out
(`docker exec` without a TTY forwards no signals, so nobody else would; the helper's
own signal handler then stops the `tshark` it owns). Memory prints as
`used/unlimited` when the container has no memory limit — there is no percentage to
show in that case.

**The chunk boundary, measured.** Restarting a capture costs a blind window at every
chunk boundary — `docker exec` setup, the helper's own startup, and tshark's start.
Measured with 100 TLS handshakes at roughly 5 per second, comparing what `--raw`
printed against a gapless reference capture of the same traffic:

| Chunk | Handshakes seen (of 100) |
|-------|--------------------------|
| one long capture (not an option) | 97 — nothing is missed after its own start |
| `-i 10` | 97 — indistinguishable from no chunking |
| `-i 5` (default) | 88 — about 0.5 s blind per boundary |

What a chunk bounds is *not* `Ctrl-C`: the terminal signals the whole foreground
group, so the in-flight `docker exec` dies with it and the monitor is gone in about
**0.3 s** whatever the chunk is (measured at `-i 5` and `-i 10`). A chunk bounds the
quieter cases instead — a signal that reaches only the monitor's shell (`kill <pid>`,
where bash defers its handler until the in-flight exec returns: measured 1.4 s at
`-i 5`, 6.4 s at `-i 10`), the lifetime of an orphaned capture, and how long a wedged
`docker exec` can hang before the loop notices. 5 s sits in the middle of that line;
pass `-i 10` when completeness matters more than those tails.

A single long capture with a host-side liveness watchdog would remove the boundary
entirely — it was rejected for the extra moving parts, since chunking is also what
notices a vanished container.

**No leftovers.** An interrupted monitor leaves nothing running: the host stops the
helper (`pkill -f 'pia-monitor (cycle|raw)'` — deliberately *not* a tshark pattern,
so a tshark the agent runs itself is untouched, and deliberately narrowed to the
monitor's own modes so the long-running `pia-monitor log` URL logger survives), and
the helper kills and **reaps** its own capture.
Stopping is confirmed, not assumed: `pkill` answers as soon as the signal is delivered,
so `pia monitor` probes until the helper is really gone before returning — if something
still refuses to die (a hand-started `pia-monitor` that ignores signals) it says so and
gives the command to stop it, rather than implying the container is clean.
Reaping matters because PID 1 of the agent image is `sleep infinity`, which never
reaps: an unreaped tshark would linger as a `<defunct>` entry and inflate the `pids`
column of every later sample.

The one case the helper cannot handle is being `SIGKILL`ed itself (OOM kill, or a
`kill -9` aimed at it): no handler runs, so the capture is orphaned and keeps running
— but only until its own `-a duration:` expires, which is why the helper is never
started with an unbounded capture. It then lingers as a harmless `<defunct>` entry:
no CPU, no interface held. Bounded chunks are therefore doing double duty — they cap
both how long a *stopped* monitor can take to notice and how long an *orphaned* capture
can run. (The `pia-monitor log` URL logger is the deliberate exception: it owns its
restart loop, runs unbounded by design, and is covered in
[Request History](#request-history-pia-urls).)

| Column | Source | Notes |
|--------|--------|-------|
| `TLS <host> (<ip>)` | TLS ClientHello SNI | the *hostname only* — the URL path of an `https://` request is inside the encrypted envelope and is never visible to a packet capture |
| `HTTP <method> <url>` | cleartext HTTP | full URL, so the local proxies (`8086`/`8087`/`8088`) show in detail |
| `cpu` | `cpu.stat` usage delta | percent of the container's whole CPU allowance (`cores × interval`) |
| `mem`, `pids` | `memory.current` − `inactive_file`, `pids.current` | the page cache charged to the cgroup is reclaimable, so it is not counted as used — the same rule `docker stats` applies (without it, a download-heavy spell shows as gigabytes 'in use'); container limits shown when set (`unlimited` otherwise). Never compare with the agent's `/proc/meminfo`: inside a container that is the **host's** memory |
| `net` | `/proc/net/dev` delta | bytes received / sent by this container during the interval |

Requirements and caveats:

- Capture needs `CAP_NET_RAW`, which Docker grants to every container — no
  `--cap-add`, no `--privileged`.
- The image must be built with `tshark` and the `pia-monitor` helper. Containers
  created from an older image get a hint to rebuild and `pia restart`. The
  capture tools are the bulk of that rebuild (`tshark` and its dissection
  library add roughly 250MB to the image). Charts additionally need the helper's
  `#stats` sample line; an image without it still monitors, in the line view.
- This is a passive listener: it never touches the traffic, and it works on a
  container that was already running. It cannot see request *contents* — for that
  you would need a man-in-the-middle proxy plus trusted CA and proxy settings, which is
  deliberately not part of `pia`.

## Request History (`pia urls`)

`pia monitor` only shows traffic *while you watch*. `pia urls` answers the
retrospective question instead: **which URLs or destinations has this container
called since it was created?**

```bash
pia urls                   # the only running container
pia urls myproj            # a named container
pia urls myproj --all      # every logged request in order, no aggregation
```

Example output:

```
[INFO] 47 request(s) to 5 destination(s) since the container was created (/var/log/pia-urls.log):
2026-11-04 10:12:03  x33   TLS   api.anthropic.com (142.250.72.1)
2026-11-04 10:12:09  x6    TLS   registry.npmjs.org (104.16.0.0)
2026-11-04 10:15:44  x4    HTTP  GET localhost:8088/tasks?status=open
2026-11-04 10:20:01  x2    HTTP  POST localhost:8086/repos/o/r/pulls
2026-11-04 10:31:57  x2    TLS   api.github.com (140.82.112.6)
```

How it works: the image's **entrypoint starts `pia-monitor log`** — a small
`tshark` logger — every time an idle (pia-managed) container starts. It appends
one line per request to `/var/log/pia-urls.log` on the container's own
filesystem, so the history:

- covers the container from the moment of creation, with no gaps (one
  unbounded capture, restarted only if `tshark` itself dies),
- **survives `pia stop` / `pia run` / `pia rs`** — the log lives in the
  container, like its sessions — and is lost only with `pia remove`,
- is aggregated by `pia urls` into first-seen time + hit count per
  destination; `--all` prints every logged line instead.

Caveats:

- Same visibility rule as the monitor: HTTPS exposes only the **hostname
  (SNI)**, never the URL path; cleartext HTTP (the local proxies) is logged as
  full URLs.
- The log is cleared at container start if it has grown past ~8 MiB (tens of
  thousands of requests).
- `tshark` needs a moment after the container starts to attach to the
  interface, so requests in roughly the first second of a container's life
  can fall outside the history.
- Containers created from an image built before this feature have no log;
  `pia urls` says so and points at `build-docker.sh` + `pia restart`.
- Containers that run a command instead of idling (`docker run pia <cmd>`)
  skip the logger — it starts on the pia-managed keep-alive path only.
- If the logger is `SIGKILLed` its capture lingers until the container stops;
  the next container start brings it back. Nothing else restarts it mid-run.

## Inference via llm-proxy (`extensions/llm-proxy.ts`)

All inference goes through the [llm-proxy](../../servers/llm-proxy/) service
(port 8089). One pi provider extension — `extensions/llm-proxy.ts`, baked
into the image at `~/.pi/agent/extensions/` — registers **both** providers;
there is **no `models.json` at all**. Every inference setting lives in that
one file plus two env vars:

| Provider | Registration | Model catalog |
|---|---|---|
| `openrouter` | `baseUrl` **override of pi's built-in provider**, pointed at the proxy's `/openrouter/v1` route | pi's built-in curated catalog — thinking-level maps, `~latest` virtual models, per-key filtering, Anthropic dialect for Claude models. Never copy a model list into the override. |
| `mlx-serve` | native **dynamic** provider on the `/mlx-serve/v1` route | fetched live from mlx-serve's `GET /v1/models` (through the proxy) — loading, renaming or requantizing a local model needs no config edit and no image rebuild; models appear with their real context window, output budget, reasoning and vision flags. |

| Env var (on the container) | Default | Meaning |
|---|---|---|
| `LLM_PROXY_URL` | `http://llm-proxy:8089` | proxy base URL; the extension appends the route prefixes itself. The default is the container name agents resolve on the shared `pia-network` |
| `LLM_PROXY_TOKEN` | *(unset → dummy `"none"`)* | optional shared-secret Bearer sent on every request, both providers — set it to the **same value** as the proxy's `LLM_PROXY_TOKEN` to enable the gate. The proxy validates it, then injects the real OpenRouter key (or strips auth on credential-free routes). |

The extension only ever sends these credentials **to the proxy**, so
**containers carry no inference secrets at all** — `pia` never reads, exports
or forwards any provider key, and `docker inspect` shows none.

```bash
# start the proxy once (needs servers/llm-proxy/secrets/openrouter-api-key.txt)
cd ../../servers/llm-proxy && ./scripts/run-docker.sh

pia run myproj
# inside pi: /model → openrouter → e.g. anthropic/claude-sonnet-4.5,
#            or mlx-serve → a locally loaded model
```

mlx-serve discovery details:

- Only entries with the `chat` capability are listed (FLUX/LTX/TTS models are
  filtered out); ready models sort before unloaded ones — an unloaded model
  still works, mlx-serve loads it on request, the first token just waits for
  the load.
- Refresh timing: the extension fetches once at pi startup (bounded by a 3 s
  timeout, so a down mlx-serve never stalls boot), pi refreshes live catalogs
  at startup and when `/model` searches, and the fetched list is persisted to
  pi's model store — print mode (`pi --print`, used by `pia ask`) never runs
  catalog refreshes itself, so it relies on the persisted list or the
  extension's startup fetch.
- The catalog is live state: `configs/settings.json`'s `defaultModel` must
  name a model id the catalog actually reports (`mlx-serve/<id>`), otherwise
  pi falls back to its own default selection at startup.
- Unit tests: `node --test harnesses/pia/extensions/__test__/` (needs pi
  installed globally; mocks the catalog, no server required).

Caveats:

- **llm-proxy must be up, and on `pia-network`.** A stopped proxy, or one that is not
  attached to the network, means every model fails —
  `servers/llm-proxy/scripts/run-docker.sh` does both.
- **`ENOTFOUND llm-proxy`.** The name resolves only for a container joined to
  `pia-network`, so an agent created before the network existed reports it (the
  extension says so in those words). Recreate the agent: `pia rm <NAME>` then
  `pia run <NAME> …`. `pia doctor` lists every container in that state. If the
  finding is instead that no container named `llm-proxy` is *on* the network, the
  service is detached from it: `docker network connect pia-network llm-proxy`, or
  `servers/llm-proxy/scripts/run-docker.sh`.
- **A host-native proxy** is the documented exception: pass
  `LLM_PROXY_URL=http://host.docker.internal:8089` (or any reachable address)
  at creation. On a rootless Docker Engine that name resolves inside a
  namespace that does not hold the host's published ports, so the address the
  host itself uses is the one that works.
- **Default model**: to make OpenRouter the default instead of the local
  `mlx-serve` model, set `defaultProvider`/`defaultModel` in
  `configs/settings.json` and rebuild the image — or just pick with `/model`
  per session.
- With `pia monitor`/`pia urls` you can verify a session only talks to the
  proxy (cleartext, `llm-proxy:8089`) — never to a provider host
  or with any credential in hand.

## Service Network (`pia-network`)

Agent containers and the five service containers share a user-defined bridge
network named `pia-network`. Containers on it reach each other by name — that is how an
agent reaches `llm-proxy:8089` and how the skills reach the other proxies — and
nothing in the agent path uses a host address. The default bridge has no
resolver, and the host's published ports are not a route a container can take:
under rootless Docker they do not answer from inside the engine's own namespace,
which is the failure this network removes.

| Fact | Value |
|---|---|
| Network name | `pia-network` — fixed, not configurable: it is the contract between the compose projects, the image and the skills |
| Subnet | `10.197.0.0/16`, override with `PIA_NETWORK_SUBNET` (read by `pia` and by every `run-docker.sh`) |
| Who creates it | every `servers/*/scripts/run-docker.sh` and `pia` itself, before anything is created on it; compose declares it `external: true` so no compose project ever removes it |
| Why the subnet is declared | nested `dockerd` claims `172.17`/`172.18` inside a `--docker` daemon's namespace; a network on those ranges would be shadowed there and the nested fence (a CIDR match) would silently stop matching |
| Address of a service | its compose `container_name` (`gh-proxy`, `odoo-proxy`, `tasks-server`, `llm-proxy`, `thunderbird-proxy`) — renaming one breaks every agent that resolves it |

A wrong-subnet network stops a `--docker` session and only warns a plain agent:
names resolve on any subnet, but the fence is only meaningful on the declared
one. `pia doctor fix network` rebuilds it in place — members are disconnected,
the network recreated, the same members reconnected, fences re-applied — with no
container stopped or recreated.

### Cut-over (one time per host)

There is no backward-compatible path: agent containers created before this
network exist are stale artifacts whose inference fails with `ENOTFOUND`.

```bash
pia doctor fix network                 # the network, on the configured subnet
for s in github odoo tasks llm thunderbird; do
    (cd servers/${s}-proxy 2>/dev/null || cd servers/${s}-server) && ./scripts/run-docker.sh
done                              # services restart onto pia-network
bash harnesses/pia/scripts/build-docker.sh    # the image carries the new default
pia rm <NAME> && pia run <NAME> …      # recreate every agent container
```

Services must be on `pia-network` before agents resolve names; that ordering is the only
one the cut-over depends on.

### Rootless Docker

A rootless engine is fully supported by this topology — containers reach each
other by name inside the user's own namespace, and nothing needs a host port.
What does not work there, and is not used: `host.docker.internal` (it resolves
into a namespace without the host's published ports) and publishing on a bridge
gateway address (the bind fails, and the service never starts). The one place a
host address is still needed is llm-proxy's `mlx-serve` route reaching a model
server on the host — see `servers/llm-proxy/README.md`.

#### Verifying a rootless host

The automated suite runs on a rootful or Desktop engine, so these are the
commands for the one topology it cannot reach. Run them in order from the
repository root and keep every line of output beside the `rootless` line from
step 0; each step names the acceptance criterion it settles.

```bash
# 0 — the engine this checklist is about; record this line with the results
docker info -f '{{.SecurityOptions}}'          # must contain: name=rootless

# 1 — AC-1: the network exists on the declared subnet, service attached to both faces
cd servers/llm-proxy && ./scripts/run-docker.sh && cd ../..
docker network inspect pia-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # 10.197.0.0/16, or $PIA_NETWORK_SUBNET
docker container inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' llm-proxy
                                               # llm-proxy_llm-proxy-network pia-network

# 2 — AC-2 and AC-3: a plain agent reaches inference by name, and keeps outbound
harnesses/pia/scripts/pia.sh create qa-rootless
docker start pia-qa-rootless
docker exec pia-qa-rootless curl -s -o /dev/null -w '%{http_code}\n' http://llm-proxy:8089/openrouter/v1/models
                                               # 200 — the route every host with an OpenRouter key serves
docker exec pia-qa-rootless curl -s -o /dev/null -w '%{http_code}\n' http://llm-proxy:8089/mlx-serve/health
                                               # 200 with a local model server, 502 without one; either
                                               # way the proxy answered, which is what is under test
docker exec pia-qa-rootless curl -s -o /dev/null -w '%{http_code}\n' https://example.com
                                               # 200

# 3 — AC-4: a --docker agent has no namespace of its own, so it inherits the daemon's
harnesses/pia/scripts/pia.sh create qa-rootless-dk --docker
docker start pia-qa-rootless-dk-dind && sleep 5 && docker start pia-qa-rootless-dk
docker exec pia-qa-rootless-dk curl -s -o /dev/null -w '%{http_code}\n' http://llm-proxy:8089/openrouter/v1/models
                                               # 200
docker exec pia-qa-rootless-dk-dind docker network inspect bridge \
    -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # must NOT equal the subnet in step 1: a nested
                                               # engine on that range makes the fence meaningless

# 4 — AC-5, and EC-5: a raw docker start is not one of pia's bring-up paths, so the
#     daemon comes up unfenced and the doctor names it; the fixer puts the rule back
harnesses/pia/scripts/pia.sh doctor 2>&1 | grep 'no nested-container fence'
                                               # the line naming this daemon; a daemon pia
                                               # brought up itself would already be fenced
harnesses/pia/scripts/pia.sh doctor fix network
LLM_IP="$(docker container inspect \
    -f '{{with index .NetworkSettings.Networks "pia-network"}}{{.IPAddress}}{{end}}' llm-proxy)"
docker exec pia-qa-rootless-dk-dind iptables -S FORWARD | grep -- '-j DROP'
                                               # -A FORWARD -d 10.197.0.0/16 -j DROP
docker exec pia-qa-rootless-dk-dind docker run --rm alpine:3.22 sh -c \
    "nc -z -w 5 $LLM_IP 8089 && echo 'REACHED: the fence is not cutting' || echo 'blocked, as designed'"
docker exec pia-qa-rootless-dk-dind nc -z -w 5 "$LLM_IP" 8089 \
    && echo 'reached, as designed' || echo 'BLOCKED: the fence cut the daemon too'

# 5 — AC-13: the report. AC-14: the repair that stops nothing
harnesses/pia/scripts/pia.sh doctor; echo "exit=$?"
                                               # healthy: one line, exit 0; otherwise one line
                                               # per finding naming the object and its command
                                               # (a host with pre-rollout agents lists them)
docker container inspect -f '{{.State.StartedAt}}' llm-proxy   # remember this
PIA_NETWORK_SUBNET=10.253.0.0/16 harnesses/pia/scripts/pia.sh doctor fix network
docker network inspect pia-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # 10.253.0.0/16, llm-proxy still Up
harnesses/pia/scripts/pia.sh doctor fix network
docker network inspect pia-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # back to the configured subnet, and the
                                               # StartedAt above unchanged — nothing restarted

# 6 — record the output under the feature's QA Test Results, then clean up
harnesses/pia/scripts/pia.sh rm qa-rootless
harnesses/pia/scripts/pia.sh rm qa-rootless-dk
```

A refusal at step 3 — `Cannot install the nested-container fence` — is the fence
not being installable in that namespace (EC-4): record it as a finding about the
engine, not about the network, and note that step 2 is the part every host must
pass.

## Docker Access (`--docker`)

The pia image ships the **Docker CLI and the Docker Compose plugin** (no daemon).
`pia run --docker` gives the agent a **private, throwaway Docker daemon** so it can
build, run and test images — **without ever seeing the host Docker socket**.

Full reference — architecture diagrams, plumbing, the nested-container guard,
`--docker-mount`, per-host threat model, configuration and troubleshooting:
**[docs/docker.md](docs/docker.md)**.

### Trust ladder (modes)

| Mode | What it is | Threat model it survives |
|------|-----------|--------------------------|
| no `--docker` | no Docker at all | hostile workload, fully contained |
| `--docker` | sibling throwaway daemon `NAME-dind`, one per session, with a nested-container guard | your own builds: credential isolation, and **with sysbox/gVisor** filesystem isolation too. On plain runc (Docker Desktop!) the daemon is privileged and the guard blocks the no-exploit escapes — hostile input still needs kernel/daemon CVEs, so keep it to trusted code |
| `--docker-mount` | same daemon, **plus** the `-m` workspace mounted into it at the same path | your own dev stacks: adds exactly one bind (the workspace); the runtime caveats of `--docker` apply unchanged |
| `--docker-host` | the raw **host** socket mounted | **nothing — host root by design** |

Decision rule: the danger of the input and the strength of the boundary move
together. `--docker-host` sits *below* "no `--docker`"; when in doubt, take
the lower mode. In short:

- `--docker` hands the agent **root inside the session** — the private
  daemon answers over TCP in a shared network namespace; the host socket
  stays invisible and the daemon has no host mounts.
- Every dind daemon runs the **guard**, baked into the
  `pia-dind:guard-v<N>` image and installed by its entrypoint as the
  daemon's own `runc` (spec parsing via jq, fail-closed): refuses
  `--privileged`, dangerous `--cap-add`s, host namespace joins,
  daemon-internal bind mounts and symlink/TOCTOU bind tricks — the routes
  that would otherwise need no exploit to reach host disks or, on Docker
  Desktop, the macOS file-sharing folders.
- **sysbox or gVisor on the host → real boundary** (unprivileged daemon);
  plain runc (Docker Desktop included) → guard + privileged daemon, i.e.
  hostile input now needs a kernel/daemon CVE — untrusted code belongs in a
  session with **no `--docker`** there.
- `--docker-mount` is `--docker` plus exactly one bind: it **requires**
  `-m`, mounts that directory into the *daemon* at the same path so nested
  bind mounts and compose configs resolve, and recreates the daemon when the
  workspace changes. `pia ask` accepts it only for ephemeral sessions.

```bash
pia run myproj -m /path/to/project --docker            # named volumes only
pia run myproj -m /path/to/project --docker-mount   # bind mounts resolve
docker exec pia-myproj-dind cat /var/log/pia-dind-guard.log   # guard refusals
```


## Make Scripts Globally Accessible

Run the install script to copy `pia` into `~/.local/bin/` (without the `.sh` suffix):

```bash
bash scripts/install-pia.sh
```

Make sure `~/.local/bin` is in your `PATH` (it usually is by default). Then you can call `pia` from anywhere.

## Testing

The test suite uses real Docker containers for some commands (`clean`, `resume`), which can be slow. Filter to specific commands to speed up development:

```bash
cd scripts

# Run all tests (includes slow Docker container tests)
bash run-tests.sh

# Run only specific command tests (skips slow Docker tests)
bash run-tests.sh run stop
bash run-tests.sh clean resume
bash run-tests.sh keep unkeep rename

# Run multiple command tests in one pass
bash run-tests.sh run stop remove list restart exec sh clean resume keep unkeep rename
```

No arguments runs all tests. Arguments filter to only those commands — you can pass multiple command names.

Test containers (`pia-test-*`, `pia-keep-test-*`, and friends) are cleaned up automatically when the runner exits — even if a test fails, times out, or the run is interrupted. Real containers (`pia-<name>`, `pia-keep-<name>`) are never touched.

Cleanup is registry-driven: each test registers the exact container names it creates via `register_test_container` (into a per-run file, `/tmp/pia-test-containers-$$`), including auto-generated names parsed from `pia run` output — so even random-named containers are removed by exact name. The name-pattern sweep remains only as a last-resort fallback for unregistered leftovers.
