# Incident Report — {system} {what went wrong} for {duration} ({qualifiers})

> Sections marked *(optional)*: include only when there is real content — skip rather than pad.

| | |
|---|---|
| **Service** | `{service}` — {endpoints, replicas, namespace, port} |
| **Manifests** | [`path/to/deploy.yaml`](path/to/deploy.yaml) |
| **Backend** | `{upstream host:port}` — {software + version} |
| **Evidence** | `{app1.log}` (N lines), `{app2.log}` (N lines), `{db.log}` (N lines) |
| **Failure** | **{YYYY-MM-DD HH:MM:SS UTC}** — {how it started} |
| **Still unhealthy at** | {YYYY-MM-DD HH:MM UTC} → **≥ {duration}** *(or: recovered at …)* |
| **Detection** | {how/when found — or "none, found N h later by hand"} |
| **Restarts** | {n} |
| **Severity** | {1/2/3} — {one-line qualifier, e.g. "total ingest outage, zero errors logged, zero automated detection"} |
| **Timezone note** | {all sources verified UTC — how} |

---

## Brief

{Write LAST, from the finished audit. Hard budget: ≤ 30 lines / ≤ 2 KB. Bullets only —
no prose paragraphs, no log excerpts, no commands, no code blocks; reference evidence,
don't quote it. Nothing here may exceed what the Full audit proves.}

**What happened**
- {what broke, for how long — the key numbers embedded}
- {mechanism in one bullet, evidence referenced not quoted}
- {state of backend / data during the window}

**Detection**
- {why it was / wasn't detected — 1–2 bullets}

**Fix** *(as of {date} — dated facts for what was applied, plus what remains uncovered as a
fact; no proposals, no checkboxes, no open items)*
- {applied: what, when, how verified}
- {uncovered: which failure paths nothing catches today}

## Full audit

<details>
<summary><b>Full audit — evidence, timeline, ruled-out, playbook, appendix</b></summary>

## Summary

{≤ 6 sentences: what broke, since when, why (mechanism in one clause), what it cost, whether it
self-healed, the single most important fix. May repeat the Brief but must add the evidence-
adjacent specifics the Brief omits (versions, counts, decisive log strings). No claim the body
doesn't prove.}

---

## 1. Timeline

| When (UTC) | Event |
|---|---|
| {ts} | {deploy/change/anomaly/detection/repair} |

## 2. Evidence A — {source 1}

### 2.1 {What this source shows}

| {bucket} | n | p50 | p95 | max |
|---|---|---|---|---|
| {…} | | | | |

```
{verbatim log excerpt}   <- {annotation of the pivotal line}
```

> **{One-line bold takeaway: what this source proves.}**

## 3. Evidence B — {source 2}

{Same pattern — one section per independent source; correlate them explicitly
("two pods, same second → cause is shared and downstream").}

## 4. Root cause

**Primary ({H1}) — {mechanism}.** {Evidence-backed explanation, with section references (§2.1, §3).}

**Contributing factors**

| # | Factor | Effect |
|---|--------|--------|
| C1 | {e.g. no liveness probes} | {turned a 45 s outage into 17 h} |

**Ruled out:** {hypothesis} ({the observation that falsifies it}); {…}

**Rejected mitigations** *(only if any were considered during the investigation)*: {approach} —
rejected because {falsifying reason}.

## 5. Impact

- Throughput: {X/h → Y/h from {ts}}.
- Data: {known minimum lost} known; real figure {estimate + why it's an estimate}.
- Detection: {where it failed to surface — app logs, DB logs, alerting}.

## 6. Actions taken *(optional — anything already done during/before the report)*

- {What, when, result, side effects — e.g. "Rebooted node3 → node2 → node1, each with a verified snapshot; 0 pending pods after; few-second blip on X".}

## 7. Mitigations & coverage gaps *(facts only — no plan, no "should")*

**Applied** — {what, when, how verified: "drop-in applied fleet-wide {date}, verified via
`systemctl show …`"}

**Coverage gaps** — mechanism limits tied to their evidence: "{existing control} covers {X}
only; {failure mode Y} is caught by nothing; a {probe/check with interval/threshold} would have
fired at {ts on date}".

## 8. Open questions / next diagnostics

1. {Question} — {command or data source that answers it}.

## 9. Diagnosis playbook for this class of problem *(optional — include when the failure pattern is reusable)*

Run in order, read-only, with kubectl/context pointed at the affected system:

1. **{Check name}** — `{exact command}`; {how to read the output; what result means what}.
2. **{Check name}** — `{command}`; {…}. **The decisive check:** {the one observation that names this class of problem}.

## 10. Adjacent findings *(recorded here, tracked elsewhere — file separate issues, never checkboxes)*

- {Adjacent finding found while investigating — e.g. exposed port, dead upstream — with its issue link once filed}

## 11. Gotchas & traps

- {Trap — e.g. "{command} exits 0 even when {service} is dead" — + how to see through it.}
- {Status field / renamed metric that lies while broken.}
- {Log retention, clock, or topology quirk, e.g. "these N DNS names are one machine".}

## Appendix — how this analysis was produced

```bash
{the exact commands used to derive every number above}
```

{Caveats: log timestamp granularity, sampling, anything that limits precision.}

</details>

---

# Short-tier variant (SEV 3 / confirmed single-cause fixes)

```markdown
# {Short title — what is broken}

**Date:** {YYYY-MM-DD/HH}
**Symptom:** {observable failure + verbatim error string + where it appears}
**Status:** {e.g. "root cause confirmed, fix pending approval" / "fixed in <commit>"}
**Related:** {link to related incidents/commits, or omit}

## TLDR

{2–4 sentences: cause, why it surfaced now (crash vs growth cliff), the fix in one clause.}

## Root cause (confirmed {how it was confirmed — where, read-only})

**{One-sentence mechanism.}**

Evidence ({host/context, what was run}):
- `{query/command}` → {result}
- `{EXPLAIN / measurement}` → {numbers}

**Why it broke "suddenly" on {date}:** {growth cliff or trigger, with the threshold that was crossed}.

## Fix

```{sql/sh/yaml}
{exact, executable commands — with run-now caveats like "full scan, run off-peak"}
```

{Expected effect + how it self-heals, if it does.}

## Next steps

1. {Step, with when/where to run it.}

## Debugging notes (for the next session)

- {Non-obvious access path, endpoint, or tool quirk discovered while diagnosing.}
```
