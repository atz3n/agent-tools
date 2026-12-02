# QA Run Template

Fill this block into the spec's existing **QA Test Results** section in `features/{slug}.md` — replace the placeholder on the first run; on a re-run append the block at the end of the section with the heading renumbered `### QA Run N — YYYY-MM-DD` (next N). Never a second `## QA Test Results` section, never bare run content under the `##` heading — "the latest QA run" is the `### QA Run N` block with the highest N, spanning to the next `### QA Run` heading or end of section. The new run must account for every bug that was `Open` in the previous run: re-test each; `Fixed (Run N)` only when verified fixed, still `Open` when broken, `Deferred` when the user chose not to fix it.

```markdown
### QA Run 1 — YYYY-MM-DD

**Tested:** YYYY-MM-DD
**How exercised:** <exact commands/URLs used to reach the real surface>
**Tester:** QA Engineer (AI)

### Acceptance Criteria Status

#### AC-1: [criterion]
- [x] passed
- [ ] BUG: [what failed — expected vs actual]

### Edge Cases Status

#### EC-1: [edge case]
- [x] handled correctly
- [ ] BUG: [expected vs actual]

### Security Audit
<!-- Adapt to the project's attack surface; drop what doesn't apply -->
- [x] Guard/whitelist/schema bypass attempts blocked (un-allowed paths, `%2e`/double encoding, case, trailing slash, query smuggling, unsupported methods)
- [x] Auth: missing/bad credentials → designed status, never a hang; auth faces separated (each credential works only on its own face); injected credentials cannot be overridden by client input
- [x] No secrets or sensitive data in logs, error bodies, responses, git, or built artefacts (image/bundle/package); new secret paths gitignored
- [x] No path traversal or escape outside designed locations via any path-like input; no writes the design didn't authorize
- [x] Dependency unreachable / slow → designed failure (error status/timeout), no hang or stack trace
- [x] Abuse limits: oversized payloads, rapid repeats, concurrent clients handled
- [x] Exposure matches the design (bind addresses/published ports; for sandboxed runtimes: no new mount/socket/capability/privilege)
- [ ] BUG: [finding]

### Automated Regression Tests
- **Suite:** `<the project's test command>` — all pass / N failures
- **Lint:** `<the project's lint command>` — clean / findings
- **New tests:** <paths — gaps only; extend the implementer's per-AC tests, never a parallel suite>

### Bugs Found

#### BUG-1: [title]
- **Severity:** Critical | High | Medium | Low
- **Status:** Open | Fixed (verified in Run N) | Deferred (user decision — <when/where>, <date>)
- **Steps:** 1. [entry point] 2. [action] 3. Expected: […] 4. Actual: […]
- **Evidence:** [log excerpt / request-response]
- **Automated coverage:** [`file::test_name` | NOT covered — verify manually after fix]

### Summary
- **Acceptance Criteria:** X/Y passed
- **Bugs:** N (C/H/M/L)
- **Security:** pass / findings
- **Production Ready:** YES / NO
```
