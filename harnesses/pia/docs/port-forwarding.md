# Port forwarding (`pia expose`)

The interface view is in [../README.md](../README.md) (*Exposing a Dev Server*). This
document is why the forwarder has two hops, how each leg dodges the nested fence, and
what the internal handshake promises.

| Fact | Value |
|---|---|
| Semantics | `pia expose NAME [HOSTPORT:]PORT` makes the session's own `localhost:PORT` reachable at `127.0.0.1:HOSTPORT` on the host. `HOSTPORT` defaults to `PORT` |
| Authoritative state | the `pia.forwards` label on the forwarder container — `HOSTPORT:PORT` pairs joined with `\x1f`. The agent label could not be used: Docker labels are frozen at creation, and forwards arrive after it |
| Forwarder container | `pia-<NAME>-fwd`, labels `pia-role=portfwd` + `pia-parent`, on `pia-network`, every publish bound to `127.0.0.1`, one per session carrying every publish |
| Multiplexer | a process inside the session's network namespace, listening on the constant port `38117`, started on demand by `pia` via `docker exec -d` **into the agent container** — in a `--docker` session the namespace is shared with the dind daemon, and only the pia image guarantees python3 |
| Forwarder script | `docker/pia/portfwd.py`, baked to `/usr/local/bin/pia-portfwd`; the sidecar runs the **session's own image ID**, so both ends of the handshake are byte-identical forever |
| Sidecar dial target | the agent container name, or its `NAME-dind` sibling when the agent shares the daemon's namespace — either name reaches the multiplexer in the shared namespace |

## Why two hops

Docker fixes port publishing at container creation (the very problem this feature
works around), and the engine refuses the shortcut of joining a published container
into the session: `docker run --net container:NAME -p …` fails with *"conflicting
options: port publishing and the container type network mode"* (probed, Docker
29.9.x). So a forward is a chain of two containers, neither of which can be merged
with the other:

```
host 127.0.0.1:H ──engine publish──▶ pia-NAME-fwd ──name + handshake──▶ multiplexer ──▶ 127.0.0.1:P
                   (the only publish a VM-class host routes)             (inside the session's namespace)
```

The outer hop must be published by the engine because on a Docker-VM host (macOS)
container addresses are not routable from the host at all — a host-side forwarder
would have no route to dial. The inner hop must run inside the session's namespace
because the session's `localhost` is unreachable from outside it — which is exactly
where dev servers bind.

## The handshake (internal contract)

The sidecar dials `<upstream>:38117` and sends one line, `"<target-port>\n"`; the
multiplexer dials `127.0.0.1:<target-port>` and pipes both directions. A first line
of `PING` is answered `PONG` and closes — the health probe that lets `pia` tell its
own multiplexer from any other listener squatting the port (a bare
"can-you-connect" probe cannot; a squatter passes it and the forward silently pipes
into the wrong socket). No authentication: the port lives on the session's own
network namespace interface, and anything already inside that namespace can dial its
own `localhost` without asking. Nested containers cannot reach it: their traffic
toward `pia-network` is fence-dropped (probed BLOCKED, 2026-12-17), and they have no
route to the namespace's loopback.

No timeouts, no retries, no keepalives: any dial or handshake failure closes both
ends, and a hung user server hangs exactly one connection, visibly.

## Why the fence never sees this traffic

The nested fence is one rule — `FORWARD -d <pia-network subnet> -j DROP` in the
daemon's namespace — and it only catches traffic *forwarded through* that namespace.
Each leg of the chain is a different, permitted kind:

| Leg | Why the fence does not match |
|---|---|
| sidecar → multiplexer | delivered to the namespace's own `pia-network` address: INPUT, not FORWARD (probed: 200 via the namespace address, 2026-12-17) |
| multiplexer → sidecar replies | OUTPUT of an originating process |
| multiplexer → `127.0.0.1:P` (incl. a nested container's published port) | originator traffic inside the namespace — the same reason the agent itself can always reach its nested tier (probed: 200 to a nested published port, 2026-12-17) |
| nested container → multiplexer replies | stay on the namespace's loopback / bridge; never FORWARD toward the subnet |

A direct dial of a nested published port *from the sidecar* is what the fence kills
(the reply is forwarded toward `pia-network` and drops) — the forwarder exists
precisely to keep every byte on the permitted side. `pia expose` never installs,
removes, or routes around a fence rule; `pia doctor`'s fence area and `expose`
coexist unchanged.

## Lifecycle

| Event | What happens to forwards |
|---|---|
| `expose` | multiplexer probed (PING) and started if dead, then the sidecar is (re)built from the full list; a failed publish rolls back to the previous sidecar; a sidecar that dies within its first seconds counts as a failure and is rolled back |
| `unexpose` | same rebuild minus the entry; last entry removed ⇒ the sidecar is removed |
| session stop | sidecar keeps running, the host port stays allocated and refuses; the multiplexer dies with the namespace |
| session start (`run`/`rs`/`restart`) | every bring-up path re-establishes: sidecar rebuilt if gone, multiplexer started if not answering — a plain `docker start` is not a bring-up path and only serves again after a session starts |
| `rename`/`keep`/`unkeep` | the sidecar is rebuilt under the new name; forwards keep serving |
| `pia rm` | sidecar removed with the session (parent label) |
| `pia clean` | removes sidecars whose agent container is gone; a sidecar of a *stopped* agent is kept — the allocation is the promise |
| `pia doctor` | the `ports` area reports orphaned sidecars, forwards of stopped sessions, a multiplexer not answering in a running session, and label↔publish drift; report-only — every repair is an existing command |

Two accepted rough edges, both from the one-sidecar topology: `expose`/`unexpose`
rebuild the sidecar, so sibling forwards drop their open connections for a second;
and the internal port `38117` is a constant — a user server that binds exactly that
port makes `expose` fail with a named error rather than be steered around.

## Security notes

- Host face is loopback-only: every publish is `127.0.0.1:`-bound (unit-pinned), so
  an exposed port is reachable by local processes on the host and by containers on
  `pia-network` — which could reach the session by name anyway.
- The forwarder grants nothing new inside the namespace (dialing your own loopback
  needs no permission) and nothing outside it (nested: fenced; host LAN: never bound).
- The agent can kill its own multiplexer — by design; it owns that namespace, and
  the forwarder protects nothing from the agent. `expose ls` and `doctor` say so.
- No credentials exist in this path: labels and sidecar args carry only port numbers
  and container names.
