# WORKFLOW.md

How to use this day to day. Architecture is in `docs/GRAPH.md`; conventions are
in `AGENTS.md`.

You invoke two things. Everything else is a node the orchestrators call.

```
spec <issue>     issue  ──▶ reviewed spec  ──▶ waits for you
ship <issue>     spec   ──▶ code + review  ──▶ draft PR ──▶ waits for you
```

Between them sits **your approval**, and after them sits **your merge**. Those
two gates are the only places a human is required, and no agent can pass either.

---

## One-time setup

### 1. Create the labels

```powershell
powershell -File scripts/setup-labels.ps1
```

Idempotent — re-run it any time. It uses your existing `gh` auth. If `gh` is not
authenticated yet:

```powershell
gh auth login
```

### 2. Confirm the agents are registered

Every `.md` file in `.claude/agents/` is picked up automatically — there is
nothing to install and no wizard to run. What the graph will actually execute is
the frontmatter in those eight files, so read it directly:

```powershell
Get-ChildItem .claude/agents/*.md | ForEach-Object {
  $fm = Get-Content $_.FullName -TotalCount 10
  [pscustomobject]@{
    agent = ($fm | Select-String '^name:').Line  -replace '^name:\s*', ''
    model = ($fm | Select-String '^model:').Line -replace '^model:\s*', ''
    tools = ($fm | Select-String '^tools:').Line -replace '^tools:\s*', ''
  }
} | Format-Table -AutoSize
```

All eight, and this exact assignment:

```
agent                model   tools
-----                -----   -----
fixer                inherit Read, Write, Edit, Bash
implementer          inherit Read, Write, Edit, Bash, Grep, Glob
issue-analyst        opus    Read, Grep, Glob, Bash
publisher            haiku   Bash, Read
reviewer-correctness opus    Read, Grep, Glob
reviewer-security    fable   Read, Grep, Glob
reviewer-tests       opus    Read, Grep, Glob
spec-critic          fable   Read
```

Two columns are worth reading rather than skimming.

**`model`.** The judgment nodes are pinned (`opus` / `fable`) rather than
inherited, so the graph does not quietly get weaker when you switch your session
model. `implementer` and `fixer` stay on `inherit` — they track whatever you are
running. `publisher` stays on `haiku`; it only runs `git` and `gh` and reports
the output.

**`tools`.** This is the enforcement mechanism, not the prompts. The three
reviewers hold `Read, Grep, Glob` and so cannot edit what they review;
`reviewer-tests` has no `Bash` specifically so it can never claim it ran the
suite. If a row here grows a tool, the guarantee in that row is gone.

The `agent` column is the name the orchestrators invoke, and it is what has to
match — a node whose `name:` drifts from what `spec` or `ship` calls fails at
call time, mid-run.

To change any of it: one line of frontmatter per agent file. The rationale for
the current split — and specifically why the critic runs a different model than
the drafter — is in `docs/GRAPH.md` under **Model assignment**.

### 3. Record your test command

Open `AGENTS.md` and fill in the **Test command** section once this repo has a
suite. Until you do, `implementer` and `fixer` will try to infer it from
`package.json` / `pyproject.toml` / `Makefile` / CI config, and will honestly
report `tests not run` when they cannot.

### 4. Note on the skill name `ship`

If you have gstack installed, it also provides a `/ship` skill. The project-level
skill in `.claude/skills/ship/` takes precedence inside this repo. If you ever
want the gstack one here, invoke it explicitly as `/gstack:ship`.

---

## Daily loop

### Write an issue

Two sentences is enough. `issue-analyst` reads the codebase; you do not need to
do its job.

```powershell
gh issue create --title "Add CSV export to the reports view" `
  --body "Users want to pull report data into a spreadsheet. Right now the only way out is copy-paste."
```

### `spec 42`

Runs `issue-analyst` → `spec-critic`, looping up to twice if the critic fails
the draft. On PASS it writes the spec into the issue body between
`<!-- spec:begin -->` markers and applies `stage:needs-approval`.

You get back something like:

```
Issue #42 specced — 5 criteria, ~180 lines estimated.
Labeled stage:needs-approval.
Approve with:  gh issue edit 42 --add-label "stage:ready"
Then:          ship 42
```

If the critic fails it twice, the issue gets `needs:human` and a comment with the
draft and the critique. That usually means the issue is too big or an acceptance
criterion has no yes-or-no answer. Fix the issue, remove the label, run `spec`
again.

### Read the spec. This is the gate.

Open the issue. Read the acceptance criteria specifically — they become the
tests, and they are what all three reviewers check the code against. If a
criterion is wrong, everything downstream is wrong in the same direction.

Approve by applying the label yourself:

```powershell
gh issue edit 42 --add-label "stage:ready"
```

**No agent can apply `stage:ready`.** That is deliberate and it is the whole
approval mechanism. If you ask an orchestrator to apply it, it will refuse and
hand you the command.

### `ship 42`

Checks preconditions, branches, runs `implementer`, gates on diff size, fans out
three reviewers in parallel, loops the `fixer` on Blocking findings up to twice,
then opens a **draft** PR.

```
PR #7 opened as DRAFT: https://github.com/jaxsonoles/The-Studio/pull/7
  212 changed lines · tests: 14 passed
  Blocking: 2 found, 2 fixed over 1 loop
  Nits: 3 left for you in the PR body

Review it, then mark ready yourself:  gh pr ready 7
```

### Review the PR. This is the second gate.

The body carries the spec, each criterion with the code that satisfies it, the
diff stats, the real test output, and every Nit the reviewers raised —
deliberately unfixed, because Nits are your call.

```powershell
gh pr ready 7
gh pr merge 7 --squash
gh issue edit 42 --add-label "stage:done" --remove-label "stage:in-review"
```

No agent merges, marks a PR ready, or pushes to `main`.

---

## When it stops

The graph stops rather than guessing. Every stop names its cause.

| What you see | What happened | What to do |
|---|---|---|
| `not approved; run spec <N>` | No `stage:ready` | Read the spec, apply the label |
| `precondition 5: open questions` | The spec has unresolved questions | Answer them in the issue body, empty the section |
| `precondition 6: working tree not clean` | Uncommitted changes | Commit or stash |
| **Size gate: 612 lines (ceiling 400)** | The diff is too big to review well | Take the proposed split, re-spec each part |
| `needs:human` after 2 revision loops | The critic keeps failing the spec | The issue is too vague or too big. Rewrite it |
| `needs:human` after 2 fix loops | Blocking findings survived two fixes | A design problem. Read the comment — findings the fixer marked `DISPUTED` may be reviewer error |
| `implementer` reported `Blocked` | A criterion was impossible or contradictory | The spec is wrong. Fix it and re-spec |

`needs:human` blocks both orchestrators. Remove it by hand when you have decided:

```powershell
gh issue edit 42 --remove-label "needs:human"
```

### Why it stops instead of pushing through

The size gate refuses to review a diff over 400 lines rather than reviewing it
badly. Defect detection peaks at 200-400 changed lines and drops off past that;
a review of an 800-line diff looks thorough and is not, which is worse than no
review because it carries a signature.

The loop ceilings are 2, both of them. A finding that survives two rounds is a
design problem, not a flaky pass — grinding a third time makes the diff worse
and buries the signal.

---

## What to expect from reviews

**Most reviews will find nothing.** 61% of reviews in the SmartBear/Cisco study
of 2,500 reviews found zero defects. Every reviewer prompt states that finding
nothing is a valid, expected result and that manufacturing findings is a failure
mode. If you start seeing padded findings, that is a prompt regression worth
fixing — noise is what trains you to stop reading reviews.

**Nits are never auto-fixed.** They are carried into the PR body. The `fixer`
is not even shown them, so it cannot drift into polishing.

**Reviewers cannot fix, and the fixer cannot review.** That is enforced by tool
allowlist, not by instruction — the reviewers hold `Read, Grep, Glob` and have
no way to write.

---

## Inspecting a run

State lives at `.claude/state/issue-<N>.json` — gitignored, since it is runtime
state. Read it to see where a run stopped and what each node reported:

```powershell
Get-Content .claude/state/issue-42.json | ConvertFrom-Json | Format-List
```

Useful fields: `node` (where it stopped), `halt` (why), `loops`, `diff`,
`findings`, `tests.ran`.

If `tests.ran` is `false`, every downstream claim about behavior came from
reading code, not from observing a run. Nodes say so explicitly; check for it.

---

## Trying it end to end

```powershell
# 0. from the repo root, one time
powershell -File scripts/setup-labels.ps1

# 1. a small, real issue
gh issue create --title "Add a --version flag to setup-labels.ps1" --body "No way to tell which version of the script is running when debugging a bad label state."

# 2. spec it  (Claude Code)
spec 1

# 3. read the spec on the issue, then approve — by hand, this is the gate
gh issue view 1
gh issue edit 1 --add-label "stage:ready"

# 4. build it  (Claude Code)
ship 1

# 5. read the draft PR, then merge — by hand, this is the gate
gh pr view --web
gh pr ready 1
gh pr merge 1 --squash
gh issue edit 1 --add-label "stage:done" --remove-label "stage:in-review"
```

To watch a gate fire, try an issue you know is too big — "rewrite the reports
module" — and confirm `ship` stops at the size gate with a proposed split
instead of opening a 900-line PR.

---

## Using this in other projects

Two commands: one per machine, one per repo.

### Once per machine

```powershell
powershell -File scripts/install-global.ps1
```

Copies the eight nodes to `~/.claude/agents/` and both orchestrators to
`~/.claude/skills/`, where Claude Code loads them in every project. Re-run it
to upgrade an existing install; it is idempotent.

**The ship orchestrator installs as `ship-graph`, not `ship`.** gstack already
owns `~/.claude/skills/ship`, and installing over it would break `/ship`
everywhere else. The installer refuses that path and leaves it byte-identical.
Inside this repo nothing changes — the project-level `ship` still wins here.

### Once per repo

```powershell
cd <the other project>
& ~/.claude/studio/studio-init.ps1
```

Installing the agents is **not** enough on its own. Six of the eight nodes read
repo files at runtime — `issue-analyst` and `implementer` read `AGENTS.md`, all
three reviewers read `REVIEW.md`, and the state schema lives in
`docs/GRAPH.md`. Without them the nodes do not fail; they run without the
conventions, which is worse, because the run still looks successful.

`studio-init` writes those three files, gitignores `.claude/state/`, and creates
the label set. It keeps any file that already exists unless you pass `-Force`.

Then fill in two things by hand before the first run — the **Test command**
section in `AGENTS.md`, and the trust boundaries in `REVIEW.md`. Both ship as
scaffolds, and the nodes read them literally.

After that the loop is identical, with one name changed:

```
spec <issue>          ->  ship-graph <issue>
```

### What each repo needs

| Requirement | Why |
|---|---|
| A GitHub remote | The graph is issue-driven; `studio-init` refuses without one |
| `gh` authenticated | Every GitHub call runs under your own auth |
| Windows PowerShell 5.1+ | Scripts are `.ps1`. Use `powershell`, not `pwsh` — PowerShell 7 is not installed on this machine |

---

## Constraints this workflow holds to

- **No API keys, no secrets, no GitHub Actions.** Everything runs locally in
  Claude Code. Nothing exists under `.github/workflows/`, and nothing should.
- All GitHub access goes through `gh` under your own auth.
- Scripts are PowerShell (`.ps1`). Windows-first.
- You invoke exactly two things: `spec <issue>` and `ship <issue>`.
