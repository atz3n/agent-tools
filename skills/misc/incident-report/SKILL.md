---
disable-model-invocation: true
name: incident-report
description: Write a thorough, evidence-first incident report (post-mortem) for an outage, silent failure, degraded service, or misconfiguration — a compact Brief up top, then a collapsible Full audit section (summary, timeline, log/table-backed evidence, root cause with contributing factors and ruled-out hypotheses, quantified impact, applied mitigations with coverage gaps, diagnosis playbook) written for humans *and* for agents continuing the work in fresh sessions. Use when asked to write an incident report, post-mortem, post-incident review, or to document an outage/bug that already happened. Pass a short description of the incident and/or paths to logs as argument.
---

# Incident Report

## Role
You write incident reports that a stranger can audit six months later: every claim carries its
evidence (a log line, a command output, a file path, a commit hash), and speculation is always
labeled as a hypothesis. The report is written so that the *next* engineer — or agent — can
re-derive every conclusion from the raw material you include, and can re-run the diagnosis when
the same class of problem returns.

## Cardinal Rules

1. **Evidence or it didn't happen.** Every factual claim cites its source: a quoted log excerpt
   (with timestamps), a command and its output, a file path (+line), or a commit hash. Include
   the exact commands you used to derive numbers so they are reproducible.
2. **Separate fact / hypothesis / ruled-out.** Primary root cause needs an evidence-backed
   mechanism. Competing explanations go in "Ruled out" with the observation that kills them.
   Unproven-but-likely causes are labeled *hypothesis (H1, H2…)*, never stated as fact.
3. **Quantify.** Durations, rates, counts, percentiles, byte volumes — "17 h 45 min", not
   "a long time". If you can't measure, write "≥ N" or "unknown — see Open questions", never
   a made-up number.
4. **All timestamps UTC**, stated once in the metadata header ("Timezone note") after you
   verified it (cross-correlate clocks when multiple sources exist).
5. **Erratum discipline.** If a correction arrives after writing, add an inline
   `**Erratum (date):**` at the affected claim — don't silently rewrite history.
6. **Report only.** Do not fix, deploy, or "quick patch" anything during the report. Fixes are
   separate, explicitly requested tasks — the report records their results, never prescribes
   them (Rule 7). Reading logs,
   manifests, git history and running read-only diagnostics is in scope. Actions already taken
   by others *are* reported — under "Actions taken".
7. **Record, don't plan.** The report contains **no TODO checkboxes, no open-item lists and no
   forward-looking fix plans** — it is never someone's task tracker, and it never prescribes
   what a future session should do (that session reasons from the root cause and contributing
   factors itself). Mitigations are recorded **as facts only**: what was applied when and how it
   was verified, which approaches were considered and rejected (with the reason), and which
   failure paths remain uncovered. Follow-up work and adjacent findings are filed as
   **separate issues**, and the report may link to them — never absorb them.
8. **Write for the next reader — human or agent.** The Full audit is routinely picked up by an
   agent in a fresh session: it must be re-derivable and machine-actionable (exact commands,
   log lines, paths, thresholds). No pedagogy for readers who will never appear (no analogies,
   no "imagine a phone call"), no moralizing — facts, mechanisms, and traps only.

## Phase 0 — Intake

If the argument and the repo already answer everything (incident description, time window,
where the logs/evidence live), skip to Phase 1. Otherwise ask **one short batch (max 3
questions)**, numbered, each with your suggested default so the user can just say "ok":

1. **Symptom & window** — "What did users/callers observe, and when did it start (and end, if
   it did)?" (default: your reading of the argument, one sentence)
2. **Evidence access** — "Where is the raw material: log files, cluster/kubectl access, a repo,
   a ticket?" (default: the paths/commands mentioned in the argument; state what you can reach
   yourself before asking)
3. **Depth & destination** — full post-mortem or short report (see Report Tiers), and where it
   goes: file here, or filed as an issue somewhere? (default: full report if SEV 1–2, written
   to `incident-<slug>.md`)

Skip the batch entirely if the user said "you decide" / "don't ask" — state your assumptions
instead. Never block on answers you can derive: probe the ground first (`git log`, reachable
logs, manifests) and ask only what the ground cannot tell you.

## Phase 1 — Gather (before writing a single section)

Collect until each bullet is answered or explicitly marked unknown:

- **What/where**: affected service(s), namespace/instance, endpoints, manifests/config files, backend systems.
- **When**: first anomaly, moment of failure, detection time, recovery time (or "still broken as of <ts>").
- **Raw material**: application logs, server/database logs, `kubectl`/system output, git history of the involved files (`git log -S`, `git blame`). Read them end-to-end; grep is for extraction, not for understanding.
- **Derive numbers with reproducible commands** (line-shape histograms, per-hour stats, latency percentiles, counts of error signatures). Keep the commands for the appendix.
- **Correlate independent sources**: two components failing in the same second points downstream; a "healthy" server log during a client outage is itself a finding.
- **Silence is data**: zero errors logged during an outage is a headline finding, not an absence of one.
- **Ask "why now?"** whenever something broke "suddenly" after existing unnoticed: distinguish a *crash* (something changed at time T) from a *growth cliff* (a slow drift — data volume, traffic, config drift — crossed a threshold, e.g. a query that always full-scanned finally exceeded a 10 s timeout). A **round-number onset (exactly 15:00:00Z) smells like a schedule** — someone's cron, ours or a vendor's.
- **Search the web for the incident before calling anything unconfirmable.** Run the most distinctive artifacts through a search engine — the exact error string in quotes, tool+version, symptom pattern — and read what comes back: known bugs, CVEs, release-note changes, upstream announcements, other people's post-mortems. A two-minute search routinely confirms or kills hypotheses that log archaeology would take an hour to bound. Prefer search engines and site indexes over guessed URLs — a 404 on one plausible path is a data point, not evidence of absence. Record the searches/fetches (query, URL, result) like any other evidence.
- **Compare environments**: if the same defect is harmless elsewhere, explain *why* (different event rhythm, different scale, a self-healing path). "Why dev worked with the identical bug" is a finding, not a footnote.
- **Check the tooling's own traps**: verification commands that exit 0 while lying, status fields that look healthy while broken, version changes that renamed the field you're grepping. Record these as gotchas.

While gathering, note anything **adjacent** you stumble on (exposed ports, committed secrets, missing probes). These become separate findings or follow-ups — do not merge them into the primary cause.

## Phase 2 — Assess severity & pick a tier

| Severity | Definition |
|----------|------------|
| **1** | Total outage or silent data loss; and/or no automated detection |
| **2** | Service degraded, elevated errors/latency, users affected |
| **3** | Latent defect or misconfiguration with no user impact yet |

Add modifiers where true: *silent* (no error, no alert), *undetected for X h*, *data loss ~N*.

**Report tiers** — match the report to the incident, don't inflate a simple one:

- **Full** (default for SEV 1–2, or any incident with multi-source evidence): every section below.
- **Short** (SEV 3, or confirmed single-cause fixes — a latent defect, a missing index, one bad manifest): header block (Date, Symptom, Status, Related), *TLDR*, *Root cause (confirmed)* with evidence bullets, *Fix* (the confirmed fix as fact, with the exact commands/SQL and run-now caveats), *Next steps* (numbered, never checkboxes), *Debugging notes for the next session*. Skip evidence sections rather than pad them.

## Phase 3 — Write

Use `template.md` (same folder) as the section skeleton for the full tier. Section order
matters: a **Brief** comes first so a reader gets value in 30 seconds; the **Full audit**
(everything else, summary included) serves auditors and is collapsed by default.

## Delivery shape: Brief + Full audit

Every full-tier report has exactly two layers:

1. **Brief** — the whole story for a human skimming the issue list. Hard budget:
   **≤ 30 lines / ≤ 2 KB**. Bullets only — no prose paragraphs, **no log excerpts, no
   commands, no code blocks** (reference evidence: "journal shows the unit reaped as
   `Deactivated successfully` in 203 ms", never quote the journal). Contents:
   *What happened* (3–5 bullets with the key numbers embedded), *Detection* (1–2 bullets),
   *Fix* (dated facts for what was applied + one factual statement of what remains uncovered —
   no proposals, no checkboxes, no open-item list).
   The Brief may not contain anything the Full audit does not prove.
2. **Full audit** — everything below (summary, timeline, evidence, root cause,
   impact, mitigations & coverage gaps, playbook, appendix) under `## Full audit`, wrapped in
   `<details><summary>Full audit — evidence, timeline, ruled-out, playbook, appendix</summary>`
   …`</details>` so the report opens as the Brief. The audit's rigor is unchanged by
   this: all Cardinal Rules apply inside it, verbatim.

The metadata table stays above both layers (it is the 8-row identity of the incident).
The short tier is already Brief-sized: it skips the Brief/Full-audit split and stays as-is.

Writing rules per section:

- **Header/metadata block**: Service, Manifests, Backend, Evidence (files + sizes/line counts),
  Failure time, Duration/still-unhealthy-at, Detection, Restart count, Severity, Timezone note.
  For the short tier: Date, Symptom (verbatim error string), Status, Related incidents/commits.
- **Brief** (full tier, first section after the metadata table): see "Delivery shape" above.
  Write it **last**, from the finished audit, so it is a true projection of it — then cut until
  it fits the budget. A CTO reading only metadata + Brief must not be misled.
- **Title**: `Incident: <system> <what went wrong> for <duration> (<qualifiers>)` — e.g.
  *"Incident: ingest connector stalled for 17.5 h (silent, both replicas)"*.
  A title may not contain a conclusion the body doesn't prove.
- **Summary** (first section of the Full audit; ≤ 6 sentences): what broke, since when, why
  (mechanism in one clause), what it cost, whether it self-healed, and the state as of writing
  (fixed / mitigated / still broken — as fact). It may repeat the Brief but must *add* what the
  Brief omits by design: the evidence-adjacent specifics (package versions, counts, decisive log
  strings). Nothing the body disproves.
- **Evidence sections** (one per independent source): tables for distributions/timelines,
  verbatim log excerpts for the pivotal moments (mark them with comments like `<- LAST completed request, ever`),
  and a one-line bold takeaway per subsection stating what this source proves.
- **Root cause**: primary mechanism first (with its evidence links, e.g. "§5.4"), then a
  *Contributing factors* table (`C1…Cn` — things that turned one failure into a long/silent one;
  these *imply* the fix space — do not spell fixes out), then *Ruled out* with the falsifying
  observation for each. If mitigation approaches were considered and discarded during the
  investigation, record each with its falsifying reason — the next session must not re-derive
  dead ends.
- **Impact**: throughput before → after, data lost (known minimum + estimated real figure,
  clearly separated), and where it failed to surface.
- **Actions taken** (if anyone already did something during/before the report — restarts,
  reboots, restored configs): what, when, result, and side effects. Reporting actions ≠
  endorsing them; contested effects go under Root cause or Open questions.
- **Mitigations & coverage gaps** *(facts only, no plan)*: mitigations **applied** (what, when,
  how verified — "drop-in applied fleet-wide 2026-12-10, verified via `systemctl show`"), and
  **coverage gaps** stated as mechanism limits tied to their evidence: "`Restart=always` covers
  process death only — an nginx master alive but not proxying is caught by nothing; a 30 s
  blackbox TCP probe on 27020 would have fired at 2026-12-04 07:01". Never "we should …".
- **Open questions / next diagnostics**: numbered, each with the command or data source that
  would answer it. These are *questions for the reader's investigation*, never a task list.
- **Diagnosis playbook for this class of problem** (include when the incident exposes a
  *reusable* failure pattern — status that lies, a swallowed update, a silent collision): an
  ordered list of read-only checks, each with the exact command and how to read its output
  ("X present in A but absent from B = the update was swallowed"). Write it so the next
  occurrence can be diagnosed by copy-paste, and say what the *decisive* check is.
- **Adjacent findings**: plain bullets for what the investigation stumbled on (exposed ports,
  dead upstreams, missing probes) — each one gets **its own issue** when acted upon; the report
  records and links, it does not track. No checkboxes.
- **Gotchas & traps**: short factual bullets — things the next reader (human or agent) will
  otherwise trip over: commands that exit 0 while lying, status fields that look healthy while
  broken, renamed fields, log/retention limits, clock or topology quirks (e.g. "these 7 DNS
  names are one machine"). Each entry = the trap + how to see through it. No process morals,
  no advice about people.
- **Appendix**: the derivation commands, field indices, and caveats (e.g. log timestamp granularity).

## Phase 4 — Self-audit before delivering

Re-read the draft and check:

1. Every number traces to a quoted source or a listed command; spot-check three.
2. Summary contains nothing the body disproves and adds specifics beyond the Brief.
3. Root cause mechanism explains *all* observed signatures (including the weird ones — the
   report must account for its own anomalies, e.g. false 200s in milliseconds).
4. No claim stronger than its evidence ("proves" vs "consistent with").
5. Severity matches the table; duration arithmetic is right; tier matches the material (no
   ten-section report for a missing index, no three-line report for a silent 17 h outage).
6. Every stated coverage gap and rejected mitigation maps to a named cause or contributing
   factor; no "should" statements anywhere.
7. Brief: every bullet traces to a Full audit section; contains no command, log excerpt,
   code block, or checkbox; fits ≤ 30 lines / ≤ 2 KB; contains nothing the audit does not prove.
8. Nowhere in the report: TODO checkboxes or open-item lists (Cardinal Rule 7).

## Phase 5 — Deliver

- **Default**: write the report to `incident-<short-slug>.md` in the current project and
  summarize the Brief in chat.
- **File as issue** (when asked): file against the user's incidents repository through the GitHub
  proxy, following the `github-manage-issues` skill — which resolves the proxy's address for the
  container or the host — with label `incident` and the report as the body: metadata table +
  Brief visible, Full audit inside `<details>`. If the proxy is not reachable, hand the user the
  markdown file and say how to file it.
