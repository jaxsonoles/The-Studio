# The graph

Two orchestrators, eight nodes, one typed state object. Nodes are subagents that
receive only their own system prompt plus what the orchestrator sends them — they
cannot see the conversation, the issue, or each other. Every node's contract is
therefore **inputs → outputs**, never "read the conversation."

Enforcement is the **tool allowlist**, not the prompt. A reviewer holding only
`Read, Grep, Glob` cannot edit the code it reviews even if it decides it should.
A missing tool is a failed call, which is the intended behavior.

---

## Nodes

| Node | tools | model | Job |
|---|---|---|---|
| `issue-analyst` | Read, Grep, Glob, Bash | opus | Read issue + codebase, draft the spec |
| `spec-critic` | Read | fable | Judge the draft against INVEST + size. Never rewrites |
| `implementer` | Read, Write, Edit, Bash, Grep, Glob | inherit | Build it. Write the tests |
| `reviewer-correctness` | Read, Grep, Glob | opus | Correctness only |
| `reviewer-security` | Read, Grep, Glob | fable | Security only |
| `reviewer-tests` | Read, Grep, Glob | opus | Test quality only |
| `fixer` | Read, Write, Edit, Bash | inherit | Apply Blocking findings only |
| `publisher` | Bash, Read | haiku | Branch, commit, push, open draft PR |

Read the allowlists as a permission lattice:

- Only `implementer` and `fixer` can change code. Neither can reach `gh` for PRs.
- Only `publisher` can push. It cannot edit a file — if the commit is wrong it
  must abort, not repair.
- The three reviewers cannot write, and cannot run anything. `reviewer-tests`
  has no `Bash` specifically so it can never claim it ran the suite.
- `spec-critic` has `Read` alone: it can verify the draft's claims about the
  codebase, and it cannot rewrite the draft it is judging.

---

## Model assignment

The judgment nodes are **pinned**, not inherited. `inherit` resolves to whichever
model the session happens to be running, so an inherited graph silently gets
weaker when you switch your session to a cheaper model — and the place that
shows up is a missed Blocking finding, which is exactly where you would not
notice it.

Pinning also makes runs comparable: a review that got worse tells you something
about the diff, not about what model you had selected that afternoon.

### Where the two strong models sit, and why they differ

**The critic must not share the drafter's blind spots.** `issue-analyst` drafts
on **opus**; `spec-critic` judges on **fable**. A critic running the same model
that wrote the draft tends to find the draft convincing — it reasons the same
way into the same gaps. Splitting them is what makes the PASS/FAIL verdict worth
having.

**The review panel is deliberately not a monoculture.** Three reviewers on one
model fail three times in the same direction, which reads as agreement and is
not. The two highest-stakes lanes are split across models on purpose:

| Reviewer | Model | Why this one |
|---|---|---|
| `reviewer-correctness` | opus | Long chains of boundary and control-flow reasoning across the whole diff |
| `reviewer-security` | fable | Split from correctness on purpose — the two lanes where a missed finding costs most should not share a failure mode |
| `reviewer-tests` | opus | The revert test is per-criterion counterfactual reasoning, the most demanding thing any reviewer does |

### The nodes that stay unpinned, and the one that stays cheap

- `implementer` and `fixer` are **`inherit`** by design: they should track
  whatever you are running, because you are supervising their output directly
  in the session. Pin them to `opus` if you want the graph fully deterministic.
- `publisher` is **haiku** and should stay there. It runs a fixed sequence of
  `git` and `gh` commands and reports what they returned. There is no judgment
  in it, and a larger model buys nothing but latency on the last node before a
  human gate.

### Changing this

One line of frontmatter per agent file. Valid values: `opus`, `fable`,
`sonnet`, `haiku`, `inherit`. If you flatten the graph onto a single model,
delete the diversity rationale above with it — leaving the reasoning in place
next to an assignment that no longer follows it is worse than either choice.

---

## Graph — `spec <N>`

```
                    ┌──────── FAIL, loops.spec < 2 ────────┐
                    ▼                                      │
  START ──▶ issue-analyst ──▶ spec-critic ──┬── PASS ──▶ write spec to issue
                                            │             + stage:needs-approval
                                            │             ──▶ [HUMAN GATE] STOP
                                            └── FAIL, loops.spec = 2
                                                  ──▶ needs:human ──▶ STOP
```

### Edges

| From | Condition | To |
|---|---|---|
| START | issue open, not `stage:ready`, no `needs:human` | `issue-analyst` |
| START | any precondition fails | STOP, name the failed check |
| `issue-analyst` | always | `spec-critic` |
| `spec-critic` | `verdict = FAIL` and `loops.spec < 2` | `issue-analyst` (+ critique verbatim), `loops.spec++` |
| `spec-critic` | `verdict = FAIL` and `loops.spec = 2` | label `needs:human`, STOP |
| `spec-critic` | `verdict = PASS` | write spec + `stage:needs-approval`, STOP |

**The human gate:** `stage:ready` is applied by the human, by hand, and by
nothing else. No node and neither orchestrator may apply it. It is the only
signal `ship` trusts, and it is the single human checkpoint in the graph.

---

## Graph — `ship <N>`

```
  preconditions ──fail──▶ refuse + name the check ──▶ STOP
    │ pass
    ▼
  branch + stage:implementing
    │
    ▼
  implementer ◀───────────────────────────────┐
    │                                         │
    ▼                                         │
  SIZE GATE ──> 400──▶ propose split ─────────┴──▶ STOP (no review)
    │ ≤ 400
    ▼
  fan out ── reviewer-correctness ─┐
            reviewer-security ─────┼──▶ fan in
            reviewer-tests ────────┘      │
                                          ▼
                              any Blocking? ──no──▶ publisher ──▶ [HUMAN GATE] STOP
                                     │ yes
                                     ▼
                            loops.fix < 2 ──yes──▶ fixer ──▶ back to SIZE GATE
                                     │ no
                                     ▼
                            needs:human ──▶ STOP
```

### Edges

| From | Condition | To |
|---|---|---|
| START | all 6 preconditions pass | branch, then `implementer` |
| START | any precondition fails | STOP, name that one check |
| `implementer` | reported `Blocked` criteria | label `needs:human`, STOP |
| `implementer` | otherwise | SIZE GATE |
| SIZE GATE | `lines_changed > 400` | propose a split, label `needs:human`, STOP |
| SIZE GATE | `lines_changed ≤ 400` | fan out — 3 reviewers **in one message** |
| fan in | `blocking_total = 0` | `publisher` |
| fan in | `blocking_total ≥ 1` and `loops.fix < 2` | `fixer`, `loops.fix++` |
| fan in | `blocking_total ≥ 1` and `loops.fix = 2` | label `needs:human`, STOP |
| `fixer` | always | **SIZE GATE** (not straight to review — a fix can cross 400) |
| `publisher` | always | `stage:in-review`, STOP at the human gate |

**The human gate:** the PR is opened `--draft` and stays a draft. `gh pr ready`
and `gh pr merge` are the human's, exclusively.

---

## The state object

One object per issue, at `.claude/state/issue-<N>.json`. Gitignored: it is
runtime state, not source.

The orchestrator owns the file. Nodes never read or write it directly — they
receive it inline in their prompt and return a **state patch**, which the
orchestrator merges and persists **after every node returns, before routing**.
The file is the record; the conversation is not.

```jsonc
{
  "issue": 42,
  "repo": "jaxsonoles/The-Studio",
  "default_branch": "main",
  "title": "Add CSV export to the reports view",
  "node": "reviewer-fanin",          // current position in the graph
  "updated": "2026-07-29T14:22:10Z",

  "spec": {
    "draft": "<full markdown of the spec>",
    "problem": "...",
    "approach": "...",
    "criteria": [
      "Given a report with 0 rows, When the user clicks Export, Then a CSV with only a header row downloads."
    ],
    "out_of_scope": ["XLSX export", "scheduled exports"],
    "files": ["src/reports/export.ts"],
    "test_plan": ["export.test.ts asserts header-only output for the empty case"],
    "size_estimate_lines": 180,
    "open_questions": [],
    "risk": "low",                   // low | high
    "type": "feature"                // feature | bug | chore
  },

  "critique": {
    "verdict": "PASS",               // PASS | FAIL | null (not yet judged)
    "failed_checks": [],             // subset of Independent Negotiable Valuable Estimable Small Testable
    "rejected_criteria": [],         // 1-based indexes into spec.criteria
    "text": "<full critique markdown, passed verbatim back to issue-analyst>"
  },

  "branch": "issue-42-csv-export",

  "diff": {
    "files_changed": 4,
    "insertions": 190,
    "deletions": 22,
    "lines_changed": 212,            // insertions + deletions — what the gate reads
    "excluded": ["package-lock.json"]
  },

  "tests": {
    "ran": true,                     // false means every downstream claim is from reading, not observing
    "command": "npm test -- reports",
    "passed": true,
    "output_tail": "<last ~15 real lines, or null>"
  },

  "findings": {
    "correctness": { "blocking": [], "nit": [], "unmet_criteria": [] },
    "security":    { "blocking": [], "nit": [] },
    "tests":       { "blocking": [], "nit": [], "untested_criteria": [] }
  },

  "loops": { "spec": 0, "fix": 0 },  // hard ceilings: spec ≤ 2, fix ≤ 2

  "pr": { "number": null, "url": null, "draft": true },

  "halt": null                       // null, or { "reason": "size-gate", "detail": "612 lines" }
}
```

### Finding shape

Every entry in a `blocking` or `nit` array:

```jsonc
{
  "file": "src/reports/export.ts",
  "line": 34,
  "summary": "NaN end index returns an empty array instead of raising",
  "evidence": "parseRange('5-') → {start:5,end:NaN}; the !end guard at line 41 is false for NaN",
  "reviewer": "correctness"
}
```

A `blocking` entry without concrete `evidence` — a named failing input, or a
traced path from untrusted source to sink — is not a blocking finding. The
reviewer prompts enforce this; the orchestrator does not second-guess it.

### Loop bounds

| Loop | Ceiling | On exhaustion |
|---|---|---|
| `loops.spec` | 2 revisions | label `needs:human`, comment the draft + critique, stop |
| `loops.fix` | 2 passes | label `needs:human`, comment the surviving findings, stop |

Both ceilings exist for the same reason: a finding that survives two rounds is a
design problem, not a flaky pass. Grinding a third time makes the diff worse and
buries the signal.

### Gate constants

| Constant | Value | Source |
|---|---|---|
| Size ceiling | **400** changed lines | Defect detection peaks at 200-400 changed lines and drops past 400 (SmartBear/Cisco, 2,500 reviews over 3.2M lines) |
| Review session | **60-90 min** | Effectiveness falls off after; the size ceiling is what keeps a review inside it |
| Expected clean rate | **61%** | Share of reviews in that study finding zero defects — why "None." is a normal reviewer result |
| Reviewer pace | **~400 lines/hour** | Reviewers slower than this find more defects |

---

## Invariants

Every one of these holds at every node, in both graphs:

1. No node merges, pushes to the default branch, or marks a PR ready.
2. Reviewers never fix. The fixer never reviews.
3. Evidence is never reported that was not produced. If tests did not run, every
   node downstream says so.
4. `stage:ready` is applied only by the human.
5. Nothing is created or modified under `.github/workflows/`.
6. No API keys, no secrets. All GitHub access is `gh` under the human's own auth.
