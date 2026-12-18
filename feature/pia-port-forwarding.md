# pia: dynamic port forwarding to running sessions

## Status: Built
**Created:** 2026-12-17
**Last Updated:** 2026-12-17
**Archetype:** platform
**Surface:** `harnesses/pia/scripts/pia.sh` (new `expose`/`unexpose` commands, sidecar lifecycle on the bring-up/teardown/restart paths, `ls`/`doctor`/`clean`/`rename` touchpoints), `harnesses/pia/README.md` (command table + docs), `harnesses/pia/docs/` (forwarding internals), `harnesses/pia/scripts/tests/`

## Goal

Let a host port be opened onto a port a **running** pia session is already serving on its own `localhost`, without recreating the container — Docker fixes `-p` at creation, and pia publishes nothing on the host, so a dev server started inside a session (or inside a `--docker` session's nested daemon) is today invisible to the host. Done looks like: `pia expose NAME 3000` and the host can `curl 127.0.0.1:3000`, in every Docker access mode, with the nested-container fence untouched.

Semantics, one sentence: **`pia expose` makes the session's own `localhost:PORT` reachable on a host loopback port.** This covers the agent's own server processes in every mode and nested containers' published ports in `--docker` sessions, because only there does the session's network namespace contain them.

Origin: issue #39.

## Out of Scope

- **Non-loopback publishing.** Host face is `127.0.0.1` only, per the repo-wide convention. LAN exposure of a session's ports is not a feature of this harness.
- **Nested containers in `--docker-host` sessions.** Those are host-daemon containers; their `-p` publishes already land on the host's loopback — there is nothing to forward, and they are not on the agent's loopback, so the session-namespace semantics do not reach them. In that mode the feature exposes the agent's own ports, exactly as in plain mode.
- **Nested containers without a published port** (`docker compose up` with no `-p`): not on the session's `localhost`, so outside the unified semantics. No container-IP target syntax in v1.
- **Fence weakening.** No forward ever adds, removes, or routes around the nested `FORWARD` rule; the documented per-session fence-drop remains the only exception and stays manual.
- **Egress** (session reaching a port elsewhere), **automatic host-port picking**, **TLS/HTTP routing or path routing**, **host iptables/nftables DNAT**, **persistence across host restart**, **Windows hosts**.

## Acceptance Criteria

**Format:** Given [condition] / When [action] / Then [result]

- [x] AC-1: Given a running plain session with a server on its `localhost:3000` (bound to `127.0.0.1`), when `pia expose NAME 3000` succeeds, then the host `curl 127.0.0.1:3000` returns the server's response, and the agent container was not recreated (same container ID before and after). **Verified 2026-12-17 on the host daemon** (real session, baked image, 200 through the chain, same container ID). The final host-loopback hop is asserted by the fwd e2e when the suite runs on the daemon's own machine (structurally unreachable from a container).
- [x] AC-2: Given a `--docker` session with a nested container serving on its published port `3111`, when `pia expose NAME 3111`, then host `curl 127.0.0.1:3111` returns the nested server's response. **Verified 2026-12-17 on the host daemon**: nested `python:3.14-alpine` server → 200 through sidecar → dind-named dial → agent-exec'd multiplexer. (This run caught the pia-dind-has-no-python3 bug; fixed — see Deviations.)
- [x] AC-3: Given a `--docker-host` session with a server on its own `localhost`, when `pia expose NAME <port>`, then host `curl` of that loopback port returns the response — same behavior as AC-1, no mode-specific user steps. **Verified 2026-12-17**: 200, upstream = the agent itself.
- [x] AC-4: `pia expose ls` / `pia expose ls NAME` list session, host port, target port, exit 0; empty listing when none. Verified live (running/stopped agent, running/stopped forwarder states) + unit tests.
- [x] AC-5: `unexpose` releases the port (refused; releasable) and siblings keep serving; `unexpose NAME all` releases everything. Verified live + unit.
- [x] AC-6: Taken host port → clear error naming the port, non-zero exit, nothing created. Verified live both ways: bind-probe caught a container-published port with the old sidecar untouched; engine-side rejection exercises the rollback path.
- [x] AC-7: `docker port` shows only `127.0.0.1:<hostport>`. Verified live on the host daemon + unit-pinned in the run-args builder.
- [x] AC-8: `pia rm NAME` removed agent + sidecar + dind together; `ls -a` shows sidecars, plain `ls` hides them; `pia clean` swept an orphaned sidecar. Verified live.
- [x] AC-9: stop → port stays allocated, refuses; session bring-up re-establishes (real `pia run` path: multiplexer answering PONG 1s into bring-up). `pia restart` with changed flags recreated the container (new ID) and `expose ls` carried the forward over. Verified live on the host daemon.
- [x] AC-10: After a nested `--docker` expose, `FORWARD -d 10.197.0.0/16 -j DROP` still present, nested→`pia-network` BLOCKED, and — new — nested→sidecar address BLOCKED, while the forward serves 200 through the fence. Verified live on the host daemon.
- [x] AC-11: usage errors for bare `expose`/`unexpose`, `abc`, `99999`, out-of-range — change nothing. Verified live + 12 unit assertions.
- [x] AC-12: `pia doctor` named an orphaned forwarder and a stopped session's forwards; `clean`/start cleared them; healthy setup silent; `fix ports` report-only. Verified live.
- [x] AC-13: Full suite on the host daemon: 984/985 with the suite run from inside a container — the single failure is the e2e host-loopback curl hop (see QA); expected 985/985 when run on the host itself.

## Edge Cases

- EC-1: **Nothing listening on the session's localhost** — a host `curl` gets a fast connection refusal/reset, never a hang; `pia expose ls` shows the forward as it is (the forward is declared, not health-checked — or reports upstream state if the design adds it).
- EC-2: **The in-namespace forwarder process dies** (crash, killed by the agent — its namespace is the agent's, so the agent can always kill it) — host connections fail fast; `pia expose ls`/`pia doctor` say so; `pia unexpose` + `pia expose` re-establishes it. The agent killing its own forwarder is not a security boundary — the forward serves the agent's own traffic, and in the safe modes the agent gains nothing it couldn't do with its own ports anyway.
- EC-3: **`--docker` daemon restart** — the shared namespace dies with it, taking the in-namespace forwarder and possibly changing the namespace's `pia-network` address; the bring-up paths (which already re-apply the fence for exactly this reason) re-establish forwards, and the outer forwarder resolves the session by container *name*, so an address change is absorbed.
- EC-4: **Session stopped** — forward stays allocated; host port refuses; nothing to re-establish beyond AC-9's start path.
- EC-5: **`pia rename` / `keep` / `unkeep`** — forwards follow the session: parent linkage and any name-derived identification stay correct after rename, and `pia expose ls`/`unexpose` work under the new name.
- EC-6: **Server bound only to `127.0.0.1` vs bound to `0.0.0.0`** — both work identically (the unified-loopback decision); no bind-address requirement is placed on the user's server in any mode.
- EC-7: **Host port taken by a non-pia process** — AC-6's conflict error; and symmetrically, a pia forward whose host port is later stolen (race after creation) simply errors on connect until freed.
- EC-8: **Two sessions expose the same host port** — the second fails with the conflict error; a host port belongs to at most one forward at a time.
- EC-9: **`--docker-host` session exposing a port whose target is a host-daemon container** — the host-daemon container is not on the session's localhost; forward establishes but upstream refuses (EC-1 semantics). Documented: in that mode, nested servers are reached by their own `-p` publish, not through `expose`.
- EC-10: **Long-lived connection killed mid-stream** (forwarder torn down while the host has an open socket) — host sees connection reset; the outer forwarder must not leak threads/zombie connections per teardown.
- EC-11: **Session never had Docker (plain)** — no special-casing: `expose` never requires Docker access *inside* the session; all orchestration is CLI-side, so the feature is identical in plain, `--docker`, and `--docker-host` sessions (and refused for a stopped session — `expose` needs a running target, matching `pia exec` semantics).
- EC-12: **Malformed/edge port syntax** — `pia expose NAME :`, `pia expose NAME 80:`, `pia expose NAME 80:3000:4000`, port `0` → usage error, nothing created.

## Open Questions

None — all three were closed at design time (2026-12-17):

- [x] Forward list persisted as a `pia.forwards` label (on the sidecar — see Decisions); the set is rebuilt wholesale on every change.
- [x] One sidecar container **per session** carrying every publish, rebuilt on set changes — requester accepted the brief blip on sibling forwards during a rebuild (see Decisions).
- [x] No new images: one python-stdlib script baked into the pia image plays both forwarder roles; the sidecar runs the session's own image (see Decisions).

## Decisions

| Decision | Rationale | Date |
|----------|-----------|------|
| Unified loopback semantics: a forward targets the session namespace's own `localhost:PORT` | Dev servers bind `127.0.0.1` by default (vite, rails, flask, `npm run dev`); a direct dial of the session's `pia-network` address would miss them and would leak a "bind to `0.0.0.0`" rule into the user's workflow. One behavior across plain/`--docker`/`--docker-host` instead of two. Chosen by the requester over per-mode direct publishing. | 2026-12-17 |
| Nested-container servers in `--docker` sessions are in scope, reached via a forwarder **inside** the session namespace | Proven live 2026-12-17: agent→nested (published port and bridge IP) works because originator traffic never crosses the daemon's `FORWARD` fence, while `pia-network`→nested is fence-dropped. An in-namespace forwarder gives the host a path without touching the fence. | 2026-12-17 |
| The fence is never modified by this feature | Its whole point is containment of nested builds; a feature that punches it defeats the harness. The documented manual fence-drop stays the only exception. | 2026-12-17 |
| `--docker-host` nested containers out of scope | They are host-daemon containers: their `-p` publishes already land on the host loopback (nothing to forward) and they are absent from the agent's loopback (nothing to dial). | 2026-12-17 |
| Publishing is engine-mediated (a container with a loopback `-p` on `pia-network`), not a host-side process | The development host is macOS-class (Docker VM): container IPs are not routable from the host, so host-side socat has no route and host-side DNAT has no namespace — publishing through the engine is the only shape that works on the actual host, and it also survives `pia doctor fix network` because the forwarder resolves the session by name. | 2026-12-17 |
| Implementation is CLI-side; no Docker access inside the session is assumed or granted | The feature must work in plain and `--docker` sessions, where the agent holds no Docker API at all; `--docker-host` already proves the design must not depend on socket tricks. | 2026-12-17 |
| Loopback-only host face | Repo-wide convention (all five services publish `127.0.0.1`); LAN exposure is a different product decision. | 2026-12-17 |
| Explicit host ports, default equal to the target port; conflicts are hard errors, no auto-pick | Explicit beats magic; the clash is visible in the error; auto-picking adds allocation machinery and a discovery step for the user. | 2026-12-17 |
| Surface: `pia expose NAME [HOSTPORT:]PORT`, `pia expose ls [NAME]`, `pia unexpose NAME <port>|all`; bare-name forms are usage errors | Requester's call: explicit `ls`/`all` keywords cannot fire by accident; `ls`/`all` are unambiguous because ports are numeric. Follows the `keep`/`unkeep` verb grammar. | 2026-12-17 |
| Forwards carry over `pia restart` (including recreate) | Pia's established philosophy: flags survive restart (`-e` specs resume/recreate with them); a dev workflow interrupted by a flag change should not silently lose its host ports. | 2026-12-17 |
| Host port survives session stop/start (stays allocated, refuses while stopped) | Re-allocation on start could fail after a stop (port stolen), turning a restart into a broken promise; holding the allocation keeps the contract predictable. | 2026-12-17 |
| `pia doctor` gains a `ports` area; `pia clean` sweeps orphaned forwarders | Consistent with the dind sibling machinery (`pia-role`/`pia-parent` labels, doctor areas, clean sweep); a forward whose session is stopped or gone is exactly the kind of silent rot doctor exists to name. | 2026-12-17 |
| In-namespace forwarder is supervisable but not made unkillable by the agent | The agent owns its namespace; the forwarder protects nothing from the agent, and hardening it (init supervision, `chattr`, PID-1 tricks) buys nothing at a trust boundary that does not exist here. Failure is detected and reported, not prevented. | 2026-12-17 |
| Forward declarations live in a `pia.forwards` label on the agent container; sidecars hold no config | Exact donor: `pia.user-env` stores user env specs on the agent and everything derived is rebuilt on bring-up. One source of truth makes restart carry-over (AC-9) fall out of existing machinery instead of a second truth that can disagree with the containers. | 2026-12-17 |
| One sidecar per session (all publishes at once), rebuilt when the set changes | Requester's call over the per-forward alternative: consolidation keeps the container population at ≤1 per session, and a momentary drop of sibling forwards during an expose/unexpose rebuild is accepted dev-harness behavior — per-forward `unexpose` semantics are preserved because the rebuild is generated from the authoritative label. | 2026-12-17 |
| Inner hop is a single per-session multiplexer on one fixed internal port, speaking a first-line port handshake | Per-forward inner listeners need an internal port per forward and collide with the user's server on same-port binds (`0.0.0.0` vs server bind = EADDRINUSE); one target-agnostic listener removes allocation entirely, keeps the inner side rebuild-free, and grants nothing inside the namespace that isn't already reachable there. Nested containers cannot reach it: probed fence-dropped. | 2026-12-17 |
| Internal multiplexer port is a constant, not an env knob | A knob's only effect is letting the two ends disagree; a collision is not tunable around, so the bind failure hard-fails `expose` with the port named instead. | 2026-12-17 |
| One python-stdlib script (`docker/pia/portfwd.py`) baked into the image serves both roles; the sidecar runs the session's own image ID | No new image pulls (repo no-new-dependency ethos; socat can't speak the handshake anyway); baking avoids runtime file copies; running the session's image **ID** makes the two handshake ends byte-identical by construction, eliminating image-rebuild version skew. | 2026-12-17 |
| `expose` writes the label only after the sidecar is up; a failed rebuild re-creates the old sidecar from the saved old list | The label must never claim a forward that isn't serving; engine port-exclusivity forces old-sidecar-before-new, so rollback restores the previous state rather than leaving the session dark. | 2026-12-17 |
| `expose ls` is inspect-only — no active health checks; liveness probing belongs to `doctor` | Listing must stay cheap and always answerable; a dead upstream is EC-1's fast refusal, and the one live probe (multiplexer answering) belongs where the harness already probes: the doctor's exec-probe family. | 2026-12-17 |
| `doctor`'s `ports` area is report-only (no `doctor fix ports`) | Every repair is an existing command (`clean`, start/restart, re-`expose`); a fix verb would re-implement them behind a worse name. Matches the report-only `docker-socket`/`runtime` areas. | 2026-12-17 |
| No timeouts, retries, or keepalives anywhere | Dev harness: a hung user server should hang exactly one connection, visibly; every failure path is a close. | 2026-12-17 |
| Deviation from D2: the authoritative `pia.forwards` label lives on the sidecar container, not the agent | Docker labels are frozen at container creation — a forward added to a running session can never be stamped on the agent. The sidecar is recreated on every set change, so it can carry the list, and it survives stop/recreate, which is what AC-9's carry-over needs; one holder, no drift-prone duplication. | 2026-12-17 |
| Deviation from D7's probe: the multiplexer health probe speaks `PING`/`PONG`, not a bare connect | Verified live against a squatter: a foreign listener on the internal port passes a connect probe and the forward silently pipes into the wrong socket. The handshake gained a health line; the probe now tells pia's own multiplexer from anything else. | 2026-12-17 |
| Added: host-side bind probe before any publish (`portfwd_host_port_free`, SO_REUSEADDR to match Go listeners) | Live probe showed some engines publish a host port a foreign process already listens on and silently keep the old bind — the forward would look alive and never serve. The probe catches bound-before-published conflicts the engine does not; it skips itself when the host lacks python3, leaving the engine's own check. | 2026-12-17 |
| Added: sidecar settle check — a forwarder that dies within its first ~2s fails the operation and rolls back | Live probe: a session image predating the baked script yields a container that exits(2) at once; 'expose' must not report success over a corpse. | 2026-12-17 |
| Engine conflict detail (C2 verification): a duplicate publish prints the container ID, exits 125, and leaves a `created`-state corpse | Probed 2026-12-17 on engine 29.9.3; rebuild checks the exit code, `rm -f`s the corpse, and rolls back — the assumed contract was right about the error, wrong about the cleanliness. | 2026-12-17 |
| `serve_multiplex` takes a bound listener instead of a port | Test-forced: the unit tests pre-bind to get an ephemeral port; binding inside made the thread die with EADDRINUSE. `main` binds, tests pass the socket. | 2026-12-17 |

---
<!-- Sections below are filled by subsequent skills -->

## Tech Design

**Pattern donor:** the dind-sibling machinery in `pia.sh` — labeled helper container per session (`pia-role=dind`/`pia-parent` → `pia-role=portfwd`/`pia-parent`), listed by `ls -a`, swept by `rm`/`clean` through the parent-scoped cleanup, re-checked by `doctor`, re-established on the bring-up paths that already re-apply the fence; `pia.user-env` for label-encoded carry-over state; `keep`/`unkeep` + `doctor fix <area>` for command grammar; `test-env.sh`/`test-name-args.sh` for the docker-shimmed unit pattern. The one-container shortcut (a published container joining the session's netns) was probed dead: the engine rejects `-p` with container-netns mode — hence the two-part shape.

### A) Component tree

```
harnesses/pia/
├── scripts/pia.sh                          MODIFIED — cmd_expose/cmd_unexpose + dispatch + usage;
│                                           pia.forwards label helpers (\x1f join, same as
│                                           pia.user-env); sidecar name + docker-run args
│                                           builders (one-arg-per-line convention); multiplexer
│                                           ensure/probe (exec-probe family of the ssh check);
│                                           lifecycle touchpoints: start / restart-recreate /
│                                           rename / keep / unkeep / rm / clean / ls -a;
│                                           doctor "ports" area
├── docker/pia/portfwd.py                   NEW — stdlib forwarder, two roles: multiplexer
│                                           (in-namespace via docker exec; accepts, reads
│                                           first line = target port, pipes to 127.0.0.1:that)
│                                           and sidecar (published via docker run; listens on
│                                           each host port, dials session-name:multiplexer-port,
│                                           speaks the handshake). Header docstring is the
│                                           handshake's only inline home.
├── docker/pia/Dockerfile                   MODIFIED — bake portfwd.py to its fixed in-image path
├── scripts/tests/test-portfwd.sh           NEW — shell unit, docker shimmed: port-spec grammar
│                                           (incl. all/ls keywords, ranges, malformed forms),
│                                           label round-trip, sidecar name derivation, run-args
│                                           (every publish 127.0.0.1-prefixed), usage errors
├── scripts/tests/test-portfwd-py.py        NEW — stdlib unittest, no Docker: handshake demux
│                                           against loopback sockets (valid/invalid/garbage
│                                           first line, pipe both directions, dial-failure close)
├── scripts/run-tests.sh                    MODIFIED — source both new files; section keyword `fwd`
├── README.md                               MODIFIED — expose/unexpose rows in the command table,
│                                           doctor area list extended, "Port forwarding" blurb,
│                                           Notes bullets (blip-on-rebuild, loopback-only,
│                                           agent-killable multiplexer)
├── docs/port-forwarding.md                 NEW — internals deep dive: two-hop topology and the
│                                           probed engine rejection, per-leg fence reasoning,
│                                           handshake as internal contract, internal-port
│                                           constant, rebuild/rollback semantics, image-ID pinning
└── docs/docker.md                          MODIFIED — one pointer from the fence section
```

### B) Interface face

- `pia expose NAME [HOSTPORT:]PORT` — creates/extends a forward. Requires a **running** session (like `pia exec`); accepts names with or without the `pia-` prefix as elsewhere. Missing port is a usage error, never a listing. Exit 0 on success. Non-zero with a named error on: malformed/out-of-range port spec; session not running; multiplexer bind failure (names the port, nothing written); engine host-port conflict (old sidecar restored, label untouched). `HOSTPORT` defaults to `PORT`.
- `pia expose ls [NAME]` — declared forwards (from the label) plus cheap inspect facts (session running?, sidecar present?); no active probing. Empty output, exit 0 when none.
- `pia unexpose NAME ([HOSTPORT:]PORT | all)` — removes one or all; bare `pia unexpose NAME` is a usage error.
- `pia ls -a` — `pia-<name>-fwd` appears beside `-dind`. `pia doctor` gains a report-only `ports` area: orphan sidecars (fix: `clean`), forwards of stopped sessions (fix: start), multiplexer not answering in a running session (the one live probe; fix: re-`expose`/restart), label↔sidecar drift (fix: re-`expose`).
- No HTTP surface. No existing command's exit codes change. Forwarder container labels: `pia-role=portfwd`, `pia-parent=<agent>`.

### C) Data & state

Authoritative state is the `pia.forwards` label on the sidecar container: `HOSTPORT:PORT` pairs, `\x1f`-joined — the declaration list, rebuilt wholesale into a new sidecar on every set change and re-applied by the bring-up paths (this is AC-9's mechanism). The multiplexer is derived, disposable, and holds no config. Nothing on disk, nothing between invocations. The multiplexer is target-agnostic: it dials whatever port the handshake names; the forward *set* exists only in the label and the sidecar's publish list.

### C2) External contracts

| Contract | Source |
|---|---|
| Engine rejects `-p` with container-netns mode (*"conflicting options: port publishing and the container type network mode"*) | probed 2026-12-17 (engine 29.9.3; host engine same family) |
| In a `--docker` session, the agent namespace reaches nested published ports and bridge IPs; nested → `pia-network` is fence-dropped | probed 2026-12-17 in a live `--docker` session |
| A python forwarder in the session namespace answers on the namespace's `pia-network` address and dials nested targets | probed 2026-12-17 (HTTP 200 via `10.197.0.7:3222` → `127.0.0.1:3111` → nested) |
| `python3` exists in the session image | probed 2026-12-17 |
| Loopback-published ports of a `pia-network` container reach the host's `localhost` on this Docker-VM host class | repo — all five services publish exactly this way |
| Engine refuses a duplicate host-port publish (*"port is already allocated"*) | **assumed** — verify first: two sidecars publishing one port |
| Docker DNS resolves a container name only while it runs → stopped session makes the sidecar fail fast (EC-4) | **assumed** — verify: stop a session, curl the host port |
| `docker exec -d` does not carry the process exit status → hence probe-after-start for the multiplexer (D7) | **assumed** — verify: start multiplexer on a colliding port, confirm the re-probe catches it |

### D) Config & secrets

None. No env vars, no secret files; a forward declaration contains only port numbers and container names, so no credential can appear in a label, sidecar arg, or log line. The internal multiplexer port is a constant in `pia.sh` (obscure, high, recorded in `docs/port-forwarding.md`), not a knob — the two ends must never be able to disagree.

### E) Tech decisions

See the Decisions table — design round adds: label-as-truth on the agent; sidecar-per-session with accepted rebuild blips (requester's call); single multiplexer + first-line handshake; constant internal port with hard-fail collision; single baked stdlib script, sidecar pinned to the session's image ID; label-written-after-sidecar-up with rollback; inspect-only listing; report-only doctor area; no timeouts/retries. No new dependencies at any layer; no image pulls beyond what sessions already run.

### F) Test & verify plan

- First: verify the three **assumed** rows of C2 (duplicate-publish error, stopped-session DNS/fast-fail, `exec -d` status invisibility) — each is load-bearing for B/D7 behavior.
- `bash harnesses/pia/scripts/run-tests.sh` — full suite incl. the new sourced section (`fwd` keyword); `python3 harnesses/pia/scripts/tests/test-portfwd-py.py` standalone for the handshake demux.
- Shell units (docker shimmed): AC-11/EC-12 grammar, label round-trip, sidecar naming, run-args loopback rule (AC-7 enforced where written), usage-error paths.
- Live per-AC (Docker required): AC-1/3 expose→host `curl` (plain, `--docker-host`); AC-2 nested `--docker` server → host `curl`; AC-10 fence re-probe after a nested expose; AC-4/5 ls/unexpose/`all`; AC-6 conflict + old-sidecar rollback; AC-7 `docker port` shows `127.0.0.1:` only; AC-8 `rm`/`clean`/`ls -a`; AC-9 stop/start + recreate carry-over; AC-12 doctor findings and their clearing; AC-13 is the suite itself.
- Not coverable headlessly: the macOS-host browser/`localhost` experience itself — acceptance-time manual check, same exception class as the container-name feature's footer.

### G) Doc impact

`harnesses/pia/README.md` (command rows, doctor areas, blurb, Notes) ↔ `docs/port-forwarding.md` (new deep dive) ↔ `docs/docker.md` (fence-section pointer) ↔ this spec. Root `README.md` and `AGENTS.md` unchanged: no new service, catalog port, or service-level env knob — the same reasoning `pia-container-name` recorded.

**Lockstep set:** `scripts/pia.sh` ↔ `docker/pia/portfwd.py` ↔ `docker/pia/Dockerfile` ↔ `scripts/tests/test-portfwd.sh` ↔ `scripts/tests/test-portfwd-py.py` ↔ `scripts/run-tests.sh` ↔ `harnesses/pia/README.md` ↔ `docs/port-forwarding.md` ↔ this spec.

## Implementation Notes

**Files (the design's lockstep set, one change set):**
- `docker/pia/portfwd.py` — NEW. Stdlib-only, two roles (`multiplex` / `sidecar`), PING/PONG health line, header docstring is the handshake's inline home.
- `docker/pia/Dockerfile` — MODIFIED. Bakes the script to `/usr/local/bin/pia-portfwd` (passed to `python3`, so the exec bit is not load-bearing).
- `scripts/pia.sh` — MODIFIED. Constants (`PORTFWD_*`, mux port 38117); `cmd_expose`/`cmd_unexpose` + dispatch + usage; label helpers (`\x1f` join like `pia.user-env`); `portfwd_sidecar_args` (one-arg-per-line, every publish `127.0.0.1:`-bound, image pinned to the session's image ID, upstream = agent or its `-dind` sibling); `portfwd_rebuild` with rollback + settle check; `portfwd_mux_alive` (PING probe)/`portfwd_mux_ensure` (probe-start-reprobe); host-side bind probe; `ensure_forwards_established` hooked into `start_session`/`attach_session`; `do_rename` → `portfwd_follow_rename`; `cmd_rm` → `remove_portfwd_siblings`; `cmd_clean` orphan-sidecar sweep; `pia_ps` hides sidecars, `ls -a` shows; `doctor_ports` area (orphan / stopped-agent / dead-mux / drift) wired into `doctor`, `fix ports` report-only.
- `scripts/tests/test-portfwd.sh` — NEW (44 assertions: grammar table, label round-trip, sidecar args incl. the loopback rule, usage-error surface, live e2e gated on the `pia` image).
- `scripts/tests/test-portfwd-py.py` — NEW (12 unittests: handshake parse, demux, PING, invalid/dead closes, sidecar handshake+relay, main usage).
- `scripts/run-tests.sh` — MODIFIED (sources `test-portfwd.sh`; runs the python suite, section keyword `fwd`).
- `scripts/tests/test-docker-modes.sh` — MODIFIED (the report-only dispatch test pinned the old error wording; extended for `ports` — lockstep, not regression).
- `README.md`, `docs/port-forwarding.md` (NEW), `docs/docker.md` (fence-section pointer) — per the design's doc impact.

**Deviations:** five, all live-probe-forced, each in the Decisions table: sidecar-held authoritative label (immutable-label platform fact), PING/PONG probe, host-side bind probe, settle-check + rollback on instant death, `serve_multiplex(listener)` shape. None change the interface face.

**Verified on the real surface (2026-12-17, engine 29.9.3, simulated sessions — the nested daemon of a live `--docker` session):** full CLI walk of expose/ls/unexpose/rm/clean/rename/doctor against real containers: 200 through the two-hop chain from the daemon host's loopback; loopback-only publishes; foreign-listener conflict refused with nothing created; mux-port squatter refused (PING probe), serves again once removed; dead-target fast close; stop → refused, restore hook re-establishes; rename rebuilt the sidecar without dropping service; orphan swept by clean; doctor named orphan and stopped-agent. Full suite: 903 run, failure set byte-identical to the pre-change baseline (28 pre-existing "image 'pia' not found" env failures on this engine); 55 new tests pass.

**Run:** `bash harnesses/pia/scripts/run-tests.sh` (filter: `fwd`); python half alone: `python3 harnesses/pia/scripts/tests/test-portfwd-py.py`.

**Host-daemon verification (2026-12-17, engine 29.9.2, rebuilt `pia` image):** every AC walked against real sessions — plain, `--docker` (nested `python:3.14-alpine` server behind a real fence), `--docker-host`. This pass caught and fixed one real bug: the multiplexer was exec'd into the dind container in `--docker` sessions, which has no python3 — it now always execs into the agent container, which shares the daemon's namespace. Also hardened: `test-pia-footer.mjs` now clears ambient `PIA_CONTAINER_NAME/FLAGS` (the suite is routinely run from inside a session that exports both).

## QA Test Results

**2026-12-17, host daemon (engine 29.9.2, linux/arm64), suite run from inside a `--docker-host` session — 984 passed / 985.**

- Unit: 12 python (handshake, demux, PING, invalid/dead closes, sidecar relay, usage) + 44 shell (grammar, label round-trip, sidecar args, loopback rule, usage errors) — all green, on both engines.
- Live ACs: see the ticked list — each names its verification. Highlights: nested expose 200 with the fence installed and nested→sidecar BLOCKED; recreate carried forwards to a new container ID with the mux answering 1s into real bring-up; conflict refused with nothing destroyed.
- The one failure (`host loopback reaches the session's server`) is the e2e asserting `curl 127.0.0.1` on the daemon's own machine while the suite runs inside a container — the container's loopback is not the host's. Running `run-tests.sh` on the host itself is expected to close it; the same chain was proven here via the sidecar's `pia-network` address.
- Full-suite baseline discipline: before the host switch, failure set byte-identical to the pre-change baseline (28 env failures from a missing image on the nested engine; +55 new passing tests).
- Open for the user's own machine: `pia expose` a dev server and `curl 127.0.0.1:<port>` from the macOS host (the last hop, only reachable from there).

**2026-12-17, macOS host, suite run there — 373 failures, one root cause, none of them the feature.**

- BSD/macOS ship no `timeout(1)`, so every bounded call in the suite (the `capture_output` helper plus the live sections of `test-commands.sh`, `test-env.sh`, `test-docker-modes.sh`, `test-portfwd.sh`) died with 127 before `pia` was ever invoked; each section then failed on containers that were never created — including the whole port-forwarding e2e, where the `expose` that should have published 8123 never ran, so the host curl read `000`.
- Fixed in the suite, not the feature: `run-tests.sh` installs a `timeout` shell function when the host has neither `timeout` nor `gtimeout` (watchdog `sleep`+`kill`; `gtimeout` from coreutils is preferred when installed). `test-functions.sh` re-installs it after its own `timeout`/`gtimeout` stubs, and that section now asserts `timeout` bounds a hanging command on the host running the suite.
- Re-verified on the Linux engine after the change: 985 passed / 986 — the +1 is the new assertion, the single failure is still the container-loopback hop above.
- Same run surfaced the suite's 3-second capture bound as too tight: `capture_output` commands that create or start a real container take ~4s on a fast engine and far more on a Docker-VM host, so they were killed mid-flight (`TIMEOUT`, and a SIGKILL'd session leaving `Exited (137)` containers behind for the next assertion to read). `CAPTURE_TIMEOUT` is now 15s, matching the bounds the live sections already use, and the notice names the command that hung — 0 notices over the full suite.
- Re-check on the macOS host after this fix: the dind image-id fingerprint case (`daemon rejected after restoring its image tag`) failed there and passes on the Linux engine, and unlike the rest it does not read as a `timeout` cascade.
