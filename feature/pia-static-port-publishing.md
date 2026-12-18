# pia: publish session ports on the host loopback (`-p/--publish`)

## Status: Built
**Created:** 2026-12-18
**Last Updated:** 2026-12-18
**Archetype:** platform
**Surface:** `harnesses/pia/scripts/pia.sh` (`-p/--publish` parsing, the publish-argument builders, label read-back and change detection, `exec_port_args`), `harnesses/pia/extensions/pia-footer.ts` (footer's third segment), `harnesses/pia/scripts/tests/test-publish.sh`, `harnesses/pia/README.md`

## Goal

Give a server running inside a pia session a host face. A session publishes nothing on the host by default, so a dev server started inside one — the reason a session exists in half the workflows — is invisible to the machine that launched it. Done looks like: `pia run myproj -m . -p 3000`, and `curl 127.0.0.1:3000` on the host reaches it, in every Docker access mode, with nothing running on the host to hold the port open.

Semantics, one sentence: **`-p` publishes the container's port on the host's loopback, decided at container creation.**

Origin: issue atz3n/agent-tools#39, which asked for *dynamic* forwarding. That design was built, verified live and shelved — roughly seven times the code for the two things only it could do (a port added mid-session, and servers bound to `127.0.0.1`). This is the static half, chosen instead. The decision, the measurements behind it and the shelved design in full are recorded on #39 and on branch `pia-dynamic-port-forwarding`.

## Out of Scope

- **Adding a port without a recreate.** Docker freezes `-p` at creation; changing the set recreates the container. That cost is the whole point of the trade and is documented, not hidden.
- **Dialling a session's `127.0.0.1`.** A publish reaches the container's interface address; a loopback-only bind is refused. Serving loopback-bound servers was the shelved design's job.
- **Non-loopback publishing.** Host face is `127.0.0.1` only, per the repo-wide convention.
- **Host-port allocation, conflict resolution, auto-pick.** A clash is a hard error naming the ports.
- **A `doctor` area, an `ls` column, or a second view of the port set.** `docker port` and `docker inspect` already answer it.
- **Egress, TLS/HTTP routing, persistence across host restart, Windows hosts.**

## Acceptance Criteria

**Format:** Given [condition] / When [action] / Then [result]

- [x] AC-1: Given a session created with `-p 3000`, then the engine's `HostConfig.PortBindings` holds `127.0.0.1:3000 → 3000`, and a server bound `0.0.0.0:3000` answers through the published path. **Verified live** — `create -p 8123`, request to the container's interface address (the address the publish dials) → 200. The final host-loopback hop is the platform's own publish, the same mechanism the five services use; assert it on the host.
- [x] AC-2: Every publish is bound to `127.0.0.1` — unit-pinned on the argument builders and asserted live on a real container. No LAN face, ever.
- [x] AC-3: A server bound only to `127.0.0.1` is **not** reachable through a publish: connection refused. Asserted live, not just documented.
- [x] AC-4: A changed port set recreates (new container id, new bindings); `pia restart` with no `-p` carries the current set over; `--fresh` resets the pi session, not the ports. Verified live.
- [x] AC-5: In `--docker`/`--docker-mount` the publishes are stamped on the `NAME-dind` daemon and the agent carries none — asserted both ways, unit and live.
- [x] AC-6: A host port already in use fails the create and the error names the ports the container wanted.
- [x] AC-7: Usage errors change nothing: malformed specs (`abc`, `0`, `65536`, `1:2:3`, `:80`) are rejected by the parser, a missing value is reported, and `pia ask` refuses `-p` with a reason instead of swallowing it into the prompt.
- [x] AC-8: pi's footer shows the session's published ports (`pia-proj • mount ssh • :3000 :8081`), derived at exec time; absent when nothing is published. Node unit tests plus a live `pia exec printenv PIA_CONTAINER_PORTS`.
- [x] AC-9: Full suite green: 980 passed / 980 before the footer work, 564/564 with the publish section, node 26/26.

## Edge Cases

- EC-1: **Server bound to `127.0.0.1`** → refused, not hung (AC-3). The README names the flag each common dev server needs.
- EC-2: **Nothing listening** on the published port → the host gets a fast refusal; nothing to health-check, nothing to report.
- EC-3: **Host port taken** by any process, pia or not → create fails, the error names the wanted ports, nothing half-created is left.
- EC-4: **A published port disappears** (the label and the container disagree) → `ports_match` compares sets, so a port that went away recreates just like one that never arrived. The set is a promise in both directions.
- EC-5: **`--docker` session, changed set** → the daemon is recreated by the path that already reacts to a changed workspace: running nested containers stop, images and volumes survive (daemon storage is a named volume).
- EC-6: **Nested container whose port was never published** → unreachable; there is no container-IP target.
- EC-7: **`--docker-host` sessions** → the agent publishes as in plain mode; nested containers are host-daemon containers whose own `-p` already lands on host loopback, so nothing to do.
- EC-8: **`pia rename` of a `--docker` session** → the sibling keeps the old name (pre-existing dind behaviour). Measured: a later `pia restart NAME -p …` creates the correctly-named daemon carrying the publishes; the old daemon is left behind exactly as it was before this feature.
- EC-9: **Session with no publishes** → no label, no `-p` args, no footer segment, no variable in the shell. Absent, never empty.
- EC-10: **`-p` on `pia ask`** → refused: an ephemeral ask is removed the moment the prompt ends.

## Open Questions

None. The three that mattered were closed by measurement before design (see External contracts): where a dind publish can go, what address a publish dials, and whether the ownership trick works at all.

## Decisions

| Decision | Rationale | Date |
|----------|-----------|------|
| Static publishing; the dynamic forwarder shelved | ~150 lines of `pia.sh` against ~490 plus a sidecar per session, an in-namespace multiplexer and a private handshake, for two conveniences the requester declined to pay for. Recorded with its measurements on #39 so the return is cheap | 2026-12-18 |
| Flag is `-p/--publish [HOSTPORT:]PORT`, repeatable, `HOSTPORT` defaults to `PORT` | Docker's own ergonomics plus the `-e` shape already in the CLI; a different grammar would teach the user twice | 2026-12-18 |
| Mechanism copies the `-e` / `pia.user-env` donor rather than adding machinery | That path already does parse → stamp → read back → carry over → recreate-on-change. Reusing it makes the feature's life-cycle behaviour identical to behaviour the user already trusts, and removes the question of which of two mechanisms wins | 2026-12-18 |
| In `--docker` modes the **daemon sibling** carries the publishes | A port belongs to a network namespace; the agent only borrows the daemon's, and the engine refuses `-p` on a borrowed namespace outright (measured). The sibling is the container that owns it, and pia already recreates it when its configuration changes | 2026-12-18 |
| `pia.ports` label lives on whichever container carries the publishes | One holder, beside the thing it describes; no second truth to drift. Read back through the same helper the footer and the recreate check use | 2026-12-18 |
| The read-back derives the mode **from the container**, not from the command line | `pia sh NAME` carries no `--docker`, so a mode-from-the-flags read-back would look at the wrong container and report no ports for a `--docker` session | 2026-12-18 |
| Change detection is **set equality**, not containment | `-e` asks "does the container have what I asked for?"; a publish set must also notice a port that disappeared, because a port the user removed is a promise kept only by releasing it | 2026-12-18 |
| No host-side bind probe, no auto-pick, no conflict handling beyond a named error | The engine's own allocation check is the platform's; the dynamic design's extra probe existed because it published out-of-band. YAGNI until it bites | 2026-12-18 |
| No `doctor` area, no `ls` column | `docker port` is already the truth, and the dynamic design's `ports` area existed only to nurse sidecars and a multiplexer back to life. A second view is what needs keeping in sync | 2026-12-18 |
| Footer gets a **third segment** from a separate `PIA_CONTAINER_PORTS`, not a token folded into `PIA_CONTAINER_FLAGS` | Flags are booleans in a pinned canonical order; ports are a list. Folding them would teach every existing flags consumer to parse a shape it does not have, and the rendering (`:3000 :8081`) is not flag-shaped | 2026-12-18 |
| Footer ports are derived at exec time from live state | Same reason the name and flags are: a container's port set can change under a running session (`restart` recreates), and a launch-time snapshot would lie | 2026-12-18 |
| Nested published ports become reachable "for free" in `--docker` | Not a feature added so much as a consequence accepted: the nested proxy listens inside the shared namespace, so publishing that port on the sibling reaches it. No nested-container special case in the code | 2026-12-18 |

## Tech Design

### A) Component tree

```
harnesses/pia/
├── scripts/pia.sh                        MODIFIED — PUBLISH_SPECS/PORT_LABEL constants;
│                                         publish_spec_parse, publish_specs_from_field,
│                                         publish_target_for, publish_args,
│                                         warn_publish_conflict; -p parsing in
│                                         extract_name_and_options (field 10); publish
│                                         args in build_docker_args (agent) and
│                                         dind_create_args (daemon); container_ports and
│                                         ports_match; carry-over and change detection on
│                                         the run/restart/recreate paths; daemon recreate
│                                         on a changed set; exec_port_args injected at
│                                         every session/shell exec site
├── extensions/pia-footer.ts              MODIFIED — third footer segment from
│                                         PIA_CONTAINER_PORTS, each port rendered ":PORT"
├── scripts/tests/test-publish.sh         NEW — grammar, field round trip, per-mode
│                                         target, argument shape, set equality, footer
│                                         variable, exec-site injection guard, live pass
├── scripts/run-tests.sh                  MODIFIED — sources the new module ('publish')
├── scripts/tests/test-{functions,env,docker-modes}.sh
│                                         MODIFIED — eval publish_args, which
│                                         build_docker_args now calls
└── README.md                             MODIFIED — option row, "Exposing a Port"
                                          section, footer bullet
```

### B) Interface face

- `pia run|create|restart [NAME] -p [HOSTPORT:]PORT` (repeatable, before or after the name) — publishes on the host loopback. Non-zero with a named error on a malformed spec or a missing value; a taken host port fails the create and names the wanted ports.
- `pia ask` refuses `-p` and says why.
- `pia restart NAME` with no `-p` keeps the current set; with a different set it recreates and says which flag changed.
- `docker exec` sites inject `PIA_CONTAINER_PORTS=3000,8081` (comma-separated wire format, absent when nothing is published); the footer renders `:3000 :8081` after the flags.
- No existing command's exit codes change. Nothing new in `pia ls`, `pia doctor`, or any env knob.

### C) Data & state

`pia.ports` on the container that carries the publishes — `HOSTPORT:PORT` pairs joined with `\x1f`, the same encoding as `pia.user-env`. It is the declaration, not a cache: the engine's own `HostConfig.PortBindings` is what serves traffic, and the label is what `pia` compares against and carries across a recreate. Nothing on disk, nothing between invocations.

### C2) External contracts

| Contract | Source |
|---|---|
| Engine rejects `-p` with `--net container:X` ("conflicting options: port publishing and the container type network mode") | **probed** 2026-12-18 |
| A port belongs to the namespace: publishing on the owning container reaches a listener in a container that shares it | **probed** (200 via the namespace address; `docker port` on the owner) |
| A publish dials the container's **interface** address; a `127.0.0.1`-bound listener is refused | **probed** (200 vs `Connection refused`) |
| A nested container's published port is served inside the shared namespace | **probed** (nested `docker-proxy` listens there; same path as the agent's own nested access) |
| `HostConfig.PortBindings` is readable on a *created*, never-started container, while `docker port` is not | **probed** — pinned in the tests, which is why they assert bindings rather than `docker port` |
| Loopback-published ports of a `pia-network` container reach the host's loopback on a Docker-VM host | **repo-wide** — all five services publish exactly this way |

### D) Config & secrets

None. A port declaration holds numbers and container names only, so no credential can reach a label, an argument, or the footer.

### E) Test & verify plan

Grammar and defaults as a table; the field-10 round trip; `publish_target_for` per mode; argument builders (every publish `127.0.0.1:`-bound, the agent carrying none in `--docker`, the daemon carrying them); `container_ports`/`ports_match` against a stubbed inspect, with the mode stubbed rather than global; `exec_port_args` plus a grep guard that every exec site injecting flags also injects ports; live pass over create → bindings → interface-address request → loopback-bind refusal → recreate on change → carry-over → `--docker` sibling; node tests for the footer rendering including empty and whitespace-only values.

### F) Doc impact

`README.md` (option row, *Exposing a Port*, footer bullet) ↔ this spec. `docs/docker.md` unchanged: the namespace-ownership fact is stated where it is used (README and the code comment), and the dind deep dive keeps its scope. Root `README.md` and `AGENTS.md` unchanged — no new service, port or knob.

**Lockstep set:** `scripts/pia.sh` ↔ `extensions/pia-footer.ts` ↔ `scripts/tests/test-publish.sh` ↔ `scripts/run-tests.sh` ↔ `scripts/tests/test-{functions,env,docker-modes}.sh` ↔ `harnesses/pia/README.md` ↔ this spec.

## Implementation Notes

Followed the design without deviation. Two things worth recording because they were not obvious while writing it:

- The publish set travels as **field 10** of `extract_name_and_options`, comma-joined, because port specs are digits and a colon only — the multi-line channel `-e` uses exists for values that can contain anything, and this one does not need it.
- The three modules that `eval` `build_docker_args` had to `eval` `publish_args` as well; it is now called from inside the builder, and the affected tests pull functions out of `pia.sh` individually rather than sourcing it. That is the cost of the eval-a-function test style and is worth knowing before adding any builder-called helper.

**Run:** `bash harnesses/pia/scripts/run-tests.sh publish`; node half alone: `node --test harnesses/pia/extensions/__test__/*.mjs`.

## QA Test Results

**2026-12-18, engine 29.9.2 (linux/arm64), suite run from inside a container.**

- Full suite before the footer work: **980 passed / 980**, two environment skips (several containers running; the host-path-sharing check). With the publish section and footer: **564 passed / 564** under the `publish` filter; node **26/26**.
- Live, on a real engine: created with `-p 8123` → bindings `127.0.0.1:8123`; a `0.0.0.0`-bound server answered 200 through the address a publish dials; a `127.0.0.1`-bound server on the same container was refused; a changed set produced a new container id and the new binding; a bare restart carried the set over; `create --docker -p 8131` put the binding on `pia-…-dind` and left the agent with `{}`.
- Not covered here: the last hop, host `127.0.0.1:PORT` on the machine that runs Docker — unreachable from a suite running inside a container. Assert it once on the host with `curl -s 127.0.0.1:8123`.
- Two test bugs found and fixed while writing the suite: an assertion that compared a publish set against the wrong pair list, and a docker stub that recorded the inspected target into a subshell-local variable.
