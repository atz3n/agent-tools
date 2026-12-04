# Conventions

The project-agnostic rules for working on code. A project **links this file or copies it — its own
call**: a link keeps receiving the fixes as they land; a copy freezes the rules at the moment of the
copy and is the project's to maintain from there. A project's own
`AGENTS.md` adds to these rules and wins where they conflict — but only over the rules it names;
every other rule here still applies, and everything here applies wherever the file is read. Nothing
in this file is true only of one repository: no paths, no ports, no hosts, no internal URLs — it is
published, so what enters it is read by strangers and obeyed by their agents.

Canonical location: <https://raw.githubusercontent.com/atz3n/agent-tools/main/CONVENTIONS.md> — the
URL's only home, besides the pointer an adopter reads in the hosting project's own README. Changes
land on the default branch; the file's commit history is its changelog.

- KISS, DRY, YAGNI — prefer the smallest elegant solution; no speculative abstractions, no unused knobs.
- The smallest change is chosen by a ladder, top rung first: does it need to exist at all → does
  something here already do it → the stdlib or the platform → a dependency already installed → one
  readable line. Stop at the first rung that holds and write the minimum there. A new dependency is
  never a free rung.
- A bug fix is one change in the shared code: grep every caller of what you touch, then fix the root
  cause once there — never patch a caller around a shared defect.
- Code you move or merge keeps its error handling and validation; a refactor that quietly drops them
  is a regression, not a simplification.
- Deletion beats addition, never at a trust boundary: validation of anything the caller controls,
  error handling that prevents data loss, and security checks stay even when they look unused.
- New non-trivial logic — a branch, a loop, a parser, a permission check — leaves one small test
  behind; trivial changes need none.
- Comments are the exception; **the default is none.** Code must be self-documenting. A comment is
  justified only when both hold: (1) the information cannot live anywhere it would be enforced — a
  type, an exhaustive match, a derived list, a test, an error or log message, the commit message;
  and (2) you can name in one sentence what breaks if it is missing. If you cannot name it, it goes;
  "helpful", "clearer" and "explains my change" do not count. Re-check the comments you added at the
  end with the same scepticism you would bring to a stranger's.
  - Information that qualifies — what the code cannot tell the reader: a local invariant, a security
    property, a data or protocol contract (units, NULL-vs-absent, throw conditions), or a fact another
    component owns and this codebase cannot verify (e.g. a value validated on write elsewhere).
  - Comments must stay true, not merely be true today. Do not name things that move: identifiers owned
    elsewhere, counts, timings, other components' internals, tracker ids (`(C1)`), `// temporary`,
    `// remove after X is deployed`. Name the concept, not the identifier. Frozen names are fine on
    purpose — anything the project guarantees won't change (an applied migration, a name pinned by an
    external spec). The test is "can this still be true after the next refactor?", not "is this a
    cross-reference?".
  - When you rename or drop an identifier, grep for it and fix the comments and docs that name it.
  - A fact that crosses a boundary has exactly one home: the project's interface doc or catalog. A code
    comment states the local consequence, never a copy of the contract. Which home is decided by the
    reader's context, not by tidiness: assume whoever edits a file has only that file — a comment is read
    automatically, a doc only if someone thinks to open it. So what breaks if unseen stays beside the
    code; what an agent would merely re-derive expensively (measurements, versions, upstream bug ids,
    observed response shapes) goes to the interface doc, with a pointer naming the file, never a section.
    This decides where a fact lives, never whether it is written: the one-sentence test still names the
    price, and "loses context" is not a price.
  - Structural comments that match a directory's existing style (section banners where every sibling
    has them) stay; do not make one file the odd one out.
  - A file's comment density is the norm for its next edit — prose-heavy files breed prose. Prune the
    file you are in, and never copy a comment's style to a file that has none.
