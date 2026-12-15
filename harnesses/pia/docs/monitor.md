# How pia Watches a Container

The interface view is in [../README.md](../README.md) (`pia monitor`, `pia urls`).
This document is the internals: what is on the chart, where every column comes
from, the measured chunk-boundary cost, and the lifecycle of the capture.

## Line view

Each sample prints the destinations seen in that interval, then one resource line:

```
14:03:11  TLS   api.anthropic.com (142.250.72.1)   x3
14:03:13  HTTP  GET localhost:8088/tasks?status=open
14:03:14  TLS   registry.npmjs.org (104.16.0.0)
-- cpu 4.2% of 8 core(s)  mem 300.0MiB/2.0GiB (14.6%)  pids 12  net -12.0KiB +4.0KiB  tok in 262.1k (in 8.2k + cached 254.0k) out 21.5k $0.42  [1s]
```

## The chart dashboard

On a terminal the same sample is **drawn**: one frame per interval, replacing
itself in place rather than scrolling.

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
  in chart mode or out of it. For the whole life of the container there is `pia urls`.
- **The sample itself is machine-readable.** The helper prints one more line per
  cycle (`#stats cpu=… mem=… rx=… tx=… tok_in=… tok_cache=… tok_out=…`) and the host charts
  *that*, rather than parsing numbers back out of the human summary line. An image built before that
  line existed prints a normal cycle, so the monitor notices, says so once, and
  finishes in the line view — rebuild and `pia restart` to get charts.

`--chart` forces a frame even when stdout is not a terminal. That is what the test
suite uses to drive the renderer without a pty; normally you want the automatic
choice, which keeps pipes and log files free of escape codes.

## Column sources

| Column | Source | Notes |
|--------|--------|-------|
| `TLS <host> (<ip>)` | TLS ClientHello SNI | the *hostname only* — the URL path of an `https://` request is inside the encrypted envelope and is never visible to a packet capture |
| `HTTP <method> <url>` | cleartext HTTP | full URL, so the local proxies (`8086`/`8087`/`8088`) show in detail |
| `cpu` | `cpu.stat` usage delta | percent of the container's whole CPU allowance (`cores × interval`) |
| `mem`, `pids` | `memory.current` − `inactive_file`, `pids.current` | the page cache charged to the cgroup is reclaimable, so it is not counted as used — the same rule `docker stats` applies (without it, a download-heavy spell shows as gigabytes 'in use'); container limits shown when set (`unlimited` otherwise). Never compare with the agent's `/proc/meminfo`: inside a container that is the **host's** memory |
| `net` | `/proc/net/dev` delta | bytes received / sent by this container during the interval |

## How the capture works

`docker exec` runs `pia-monitor` inside the container (from
`docker/pia/monitor-inside.sh`), which captures with `tshark` on the container's own
interface and reads CPU/memory/pids from the container's cgroup files plus
`/proc/net/dev`. Repeated hits to the same destination within an interval collapse
to a single line with an `xN` counter.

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
[Request logger](#request-logger-pia-urls).)

Requirements:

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

## Request logger (`pia urls`)

The image's **entrypoint starts `pia-monitor log`** — a small `tshark` logger —
every time an idle (pia-managed) container starts. It appends one line per request
to `/var/log/pia-urls.log` on the container's own filesystem, so the history:

- covers the container from the moment of creation, with no gaps (one
  unbounded capture, restarted only if `tshark` itself dies),
- **survives `pia stop` / `pia run` / `pia rs`** — the log lives in the
  container, like its sessions — and is lost only with `pia remove`,
- is aggregated by `pia urls` into first-seen time + hit count per
  destination; `--all` prints every logged line instead.

Caveats:

- The log is cleared at container start if it has grown past ~8 MiB (tens of
  thousands of requests).
- `tshark` needs a moment after the container starts to attach to the
  interface, so requests in roughly the first second of a container's life
  can fall outside the history.
- Containers that run a command instead of idling (`docker run pia <cmd>`)
  skip the logger — it starts on the pia-managed keep-alive path only.
- If the logger is `SIGKILLed` its capture lingers until the container stops;
  the next container start brings it back. Nothing else restarts it mid-run.
