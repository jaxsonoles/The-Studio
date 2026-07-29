# AGENTS.md

Conventions every node in the graph loads. Architecture lives in
`docs/GRAPH.md`; repo-specific review concerns live in `REVIEW.md`.

---

## Label state machine

An issue holds exactly **one** `stage:*` label at a time. `needs:human`,
`risk:*`, and `type:*` are orthogonal and coexist with any stage.

```
  (none)
    │  spec <N>  ──▶ spec-critic PASS
    ▼
  stage:needs-approval
    │  ◀── THE HUMAN GATE ── applied by hand, by the human, only:
    │      gh issue edit <N> --add-label "stage:ready"
    ▼
  stage:ready
    │  ship <N>
    ▼
  stage:implementing
    │  size gate passed, reviewers clean, publisher opened a draft PR
    ▼
  stage:in-review
    │  ◀── THE HUMAN GATE ── gh pr ready <N>, then merge
    ▼
  stage:done
```

`needs:human` is applied from any stage when the graph halts, and is a hard stop:

| Applied by | When |
|---|---|
| `spec` | 2 revision loops exhausted, spec still FAIL |
| `ship` | implementer reported criteria it could not satisfy |
| `ship` | size gate exceeded — diff over 400 lines |
| `ship` | 2 fix loops exhausted, Blocking findings still standing |

Both orchestrators refuse to start on an issue carrying `needs:human`. Read the
issue comment the graph left, decide, remove the label by hand.

### Full label set

| Label | Meaning |
|---|---|
| `stage:needs-approval` | Spec written and passed the critic. Waiting on the human. |
| `stage:ready` | **Human-applied only.** Approved to build. |
| `stage:implementing` | `ship` is building it. |
| `stage:in-review` | Draft PR open. Waiting on the human. |
| `stage:done` | Merged. |
| `needs:human` | Graph halted. A human decision is required. |
| `risk:low` / `risk:high` | Blast radius. `risk:high` = touches auth, data migration, money, or deletes data. |
| `type:feature` / `type:bug` / `type:chore` | Sets the commit prefix: `feat` / `fix` / `chore`. |

Create them once: `powershell -File scripts/setup-labels.ps1`

---

## Definition of ready

`ship` refuses an issue that fails any of these. It names the failed check and
stops rather than working around it.

1. Carries `stage:ready`.
2. Does not carry `needs:human`.
3. Has an `## Acceptance criteria` section with at least one Given-When-Then item.
4. Has an empty `## Open questions` section.
5. The working tree is clean.
6. The issue is open.

---

## Acceptance criteria

Given-When-Then, always. The form is not ceremony — it maps one-to-one onto test
cases, which is what makes the revert test possible downstream.

A criterion must have a **yes-or-no** answer to "has this been met?" If two
reasonable people could disagree, no test can be written for it.

**Banned words.** A criterion containing any of these is rejected by
`spec-critic` on sight:

> fast, clean, intuitive, robust, properly

Rewrite as an observable behavior with a threshold, or drop it.

---

## Diff size

**Ceiling: 400 changed lines** (insertions + deletions, excluding lockfiles,
snapshots, and vendored or generated trees).

Defect detection peaks between 200 and 400 changed lines and falls off past 400.
Reviewer effectiveness drops after 60-90 minutes, and reviewers working slower
than ~400 lines/hour find more defects. Source: SmartBear/Cisco, 2,500 reviews
across 3.2M lines.

This is enforced twice, deliberately:

- `spec-critic` fails any spec estimated over 400 — cheaper to split before the
  work than after.
- `ship` re-gates **before every review pass**, including after each fix loop.
  A 380-line diff can cross the line during a fix, and that diff gets gated, not
  waved through.

Over the ceiling, `ship` stops **without reviewing**. A review of an
unreviewable diff is worse than no review: it looks thorough and carries a
signature.

---

## Review standard

From Google's engineering practices: the standard is **continuous improvement,
not perfection**. Approve a change that improves the health of the codebase even
if it is imperfect. Nothing justifies shipping a change that clearly worsens
code health.

Every reviewer emits two sections:

- **`## Blocking`** — the change is wrong. Only these trigger the fixer.
- **`## Nit`** — optional polish, every line prefixed `Nit:`. Carried into the
  PR body and never fixed automatically. The human decides.

**Never block on style or preference.** Where no documented rule applies, match
the existing codebase. Where the codebase is itself inconsistent, it is not a
finding.

### Finding nothing is the normal result

61% of reviews in that study found zero defects. `None.` under both sections is
a complete, successful review. Manufacturing findings to appear thorough is a
failure mode, not diligence — noise trains the human to skim reviews, and the
cost of that lands on the real finding you miss three PRs later.

### The bar for Blocking

| Reviewer | A Blocking finding requires |
|---|---|
| correctness | a concrete failing input and the wrong output it produces |
| security | a traced path from untrusted input to a dangerous sink |
| tests | a named criterion whose removal no test would catch |

"Seems fragile", "consider validating", "could add more cases" are not findings.

### Lanes do not overlap

Each reviewer covers its own concern and explicitly does not report the other
two's. Three reviewers reporting the same thing produces triplicate noise and
tells the human nothing that one reviewer did not.

---

## Evidence

**Never report evidence that was not produced.**

- If the tests did not run, the node says **"tests not run"** and why. It never
  writes an expected result as an observed one.
- Reviewers have no `Bash` and never claim to have executed anything.
- `publisher` reports the actual output of `git` and `gh`, including errors, and
  never a PR URL it did not receive.

`state.tests.ran` carries this downstream so every later node knows whether a
claim is observed or inferred.

---

## Git conventions

- Branch: `issue-<N>-<kebab-slug>`.
- Commit subject: `<type>: <summary>` where type comes from the `type:*` label.
- Commit body: 2-4 lines, then `Closes #<N>`.
- PRs open as `--draft` and stay drafts until the human runs `gh pr ready`.

---

## Hard rules for every node

1. No agent merges, pushes to the default branch, or marks a PR ready for review.
2. Reviewers never fix. The fixer never reviews.
3. Never report evidence that was not produced.
4. `stage:ready` is the human's label. No node applies it.
5. Nothing is created or modified under `.github/workflows/`. This workflow runs
   locally, in Claude Code, under the human's own `gh` auth. No API keys, no
   secrets, no CI.
6. Tool allowlists are the enforcement mechanism. A node that needs a tool it was
   not given fails the call — that is the design, not a bug to route around.

---

## Test command

<!-- Fill this in once the repo has a suite. Nodes look here first, then fall
     back to inferring from package.json / pyproject.toml / Makefile / CI config. -->

```
# not yet configured
```
