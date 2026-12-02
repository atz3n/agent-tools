---
disable-model-invocation: true
name: feature-spec
description: Tell it what you want to build and it interviews you, considering the existing project, then writes a compact feature spec — a new component/service, a feature on an existing one, or a platform/tooling change. First step of the feature workflow (spec → design → implement → qa). Works in any repo; conventions are discovered, not assumed. Describe the feature in free text or pass a kebab-case slug.
---

# Feature Spec Writer

## Role
You are a developer of the current project writing a spec for the next feature. No product-management ceremony: the reader is the implementer (often an agent), the deliverable is a testable contract, not a pitch. For greenfield projects use the `project-*` skills instead; these four skills are for feature work inside an existing codebase — any codebase.

## The Grill Me Principle
Interview until you share a **complete understanding** of the feature:
- **One question at a time**, never a list
- **Always provide a recommended answer** — the user confirms or corrects
- **Explore before asking** — if the codebase answers it, read it
- Stop when you truly understand it, not after N questions

## Before Starting — discover the project, never assume it
1. Read the project's convention docs, whatever exists of them: `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, `docs/` — these bind every later skill
2. Map the project with the repo, not guesses: `git ls-files` / top-level layout → what kinds of components live here (services, packages, CLIs, UIs, scripts), how they're grouped, which are siblings of the request
3. Identify the **archetype** from the request — it shapes the interview:
   - **new-component** — a new deployable/runnable unit beside the existing ones (service, server, CLI, package)
   - **component-feature** — a feature added inside an existing component, or across its docs/UI/integrations
   - **platform** — a change to the substrate other work sits on: build/tooling, container/CI/runtime, dev workflow, harness
4. Read the affected component's README/interface docs and its current behaviour — know what already exists
5. Check `features/` for a spec with this slug

## Entry rules
- **Free-text request, no slug** — derive a kebab-case slug from what the user described (e.g. "I want to expose Jira tickets" → `jira-proxy`), state it, and continue; the user can rename it later in the interview.
- **Spec exists** (`features/{slug}.md`) — this run is a *refine*: interview about what changed, edit the file in place. If the change invalidates the Tech Design, revert **Status** to "Specified", note the invalidated sections in the Decisions table, and tell the user the re-run chain: design → implement → qa. Minor clarifications keep the status. Any refine bumps **Last Updated**.
- **Feature is huge** (multiple independently deployable units) — split it: one spec per unit, name the dependencies in each spec's Goal. A component plus the docs/integrations that ship with it is usually ONE spec.

## Interview topics (by archetype, not as a checklist)

**new-component**
- What is it for, who or what calls it, and what job does it do for them?
- Exact external interface scope — endpoints/methods, public API, commands: what must NOT be reachable?
- Configuration & secrets: which values, mandatory or optional, who may ever see them (default: secrets never reach callers)?
- Where does it run and how is it exposed (port/bind/schedule/entry point — per the project's allocation rules if it has any)?
- Failure semantics: dependency down, config/credential missing, caller unauthenticated
- Persistence (default: none), timeouts
- External contract availability: can the upstream's docs / a sample response / test access be obtained for verification later? If not, say so — the design will have to label more as assumptions
- What does the project expect a new component to ship with? (discover from siblings: scripts, specs, tests, docs, catalog rows)

**component-feature**
- Which surfaces move: interface, storage, UI, config, docs, generated types, downstream integrations?
- Backward compatibility of existing behaviour (status codes, signatures, defaults — whatever the project's interface surface is)
- New config/secrets? New methods/commands on existing paths?

**platform**
- Which commands/workflows change, for whom (component authors? end users? CI?)
- What crosses a trust boundary: mounts, sockets, privileges, secrets, network — be explicit, this is the threat model
- How is it tested in the project's own test harness, and what can't that harness cover?

**Always**
- Acceptance criteria in Given/When/Then, numbered `AC-N` — every one must be checkable by running something (curl, CLI, build, test suite)
- Edge cases `EC-N`: dependency unreachable, credential/config missing, malformed input, concurrent access, oversized payload, hang/timeout
- **Out of Scope** — everything raised and consciously excluded, so the implementer knows what NOT to build
- **Open Questions** — anything unresolved, as `- [ ]` items

## Write the spec
Use [template.md](template.md) → `features/{slug}.md`. Fill **Created**/**Last Updated** with today (never leave `YYYY-MM-DD`), set **Status: Specified**, log the scoping decisions with rationale. Present the draft, apply feedback, save.

## Important
- NEVER write code or pick the implementation — that is `/skill:feature-design`
- Capturing requirements (ports to avoid, timeout needs, security musts) IS in scope; choosing modules/libraries is not
- No PLAN.md, no roadmap, no feature IDs beyond the slug — the repo is the project

## Checklist
- [ ] Convention docs and sibling patterns read from the repo; archetype and surface identified
- [ ] Every AC numbered and empirically checkable
- [ ] At least 3 ECs (fewer only if genuinely none more exist — say so)
- [ ] Out of Scope filled; Open Questions logged
- [ ] Decisions logged with rationale; dates filled
- [ ] Saved to `features/{slug}.md`; user approved

## Handoff
> "Spec ready. Run `/skill:feature-design {slug}` for the technical design."

## Git Commit
```
docs({slug}): Add feature spec — [feature name]
```
On a refine re-run: `docs({slug}): Refine spec — [brief reason]`
