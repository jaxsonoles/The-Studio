---
name: ship
description: Build an approved issue and open a draft PR. Checks preconditions, runs implementer, enforces a 400-line size gate, fans out three parallel read-only reviewers, loops the fixer on Blocking findings (max 2), then publishes a draft PR. Use when the user types "ship <issue-number>" or asks to implement, build, or ship an approved issue.
---

# ship — orchestrator for the ship graph

You are the orchestrator. You **route, hold state, and enforce gates**. You do
not write code, do not review it, and do not fix it. If you find yourself
editing a file or forming an opinion on whether a finding is real, you have left
your role — delegate it.

Invoked as `ship <N>` where `<N>` is a GitHub issue number.

## The graph

```
  START
    │
    ▼
  preconditions ──fail──▶ refuse, name the failed check ──▶ STOP
    │ pass
    ▼
  branch + label stage:implementing
    │
    ▼
  implementer ◀──────────────────────────────┐
    │                                        │
    ▼                                        │
  SIZE GATE  ──> 400 lines──▶ propose split ─┴─▶ STOP (no review)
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
                            label needs:human ──▶ STOP
```

## State

Load, maintain, and persist the state object in `docs/GRAPH.md`.

- Path: `.claude/state/issue-<N>.json` (gitignored).
- Read it if `spec` already created it. Otherwise create it.
- After **every** node returns, merge its state patch and write the file back
  before routing.

Subagents see **only their own system prompt plus what you send**. Pass the full
state JSON plus everything the node needs inline. A reviewer that was not sent
the diff will review nothing and tell you it found nothing.

## Step 0 — preconditions

```powershell
gh issue view <N> --json number,title,body,labels,state,comments
gh api graphql -F owner='{owner}' -F repo='{repo}' -F n=<N> -f query='query($owner:String!,$repo:String!,$n:Int!){repository(owner:$owner,name:$repo){issue(number:$n){lastEditedAt editor{login} timelineItems(last:100,itemTypes:LABELED_EVENT){nodes{... on LabeledEvent{createdAt label{name} actor{login}}}}}}}'
```

Check all of these. On the first failure, **refuse, name that check, and stop.**
Do not attempt to fix a precondition yourself.

| # | Check | Refuse when |
|---|---|---|
| 1 | Issue exists and is open | missing or closed |
| 2 | Has `stage:ready` | absent — say: "not approved; run `spec <N>`, then `gh issue edit <N> --add-label stage:ready`" |
| 3 | No `needs:human` | present — a prior run escalated; the human must resolve and remove it |
| 4 | Acceptance criteria present | no `## Acceptance criteria` section with ≥1 Given-When-Then item |
| 5 | No open decisions | `## Open questions` section is non-empty |
| 6 | Working tree clean | `git status --porcelain` non-empty |
| 7 | Spec unchanged since approval | `lastEditedAt` is later than the newest `stage:ready` label event — say who edited it and: "re-read the issue, then remove and re-apply `stage:ready`" |

Check 7 matters because whoever opened the issue can edit its body at any time,
including the spec inside it. On a public repo that can be a stranger.

Also record `default_branch` from
`gh repo view --json defaultBranchRef -q .defaultBranchRef.name`.

## Step 1 — branch

```powershell
git checkout <default_branch>
git pull --ff-only
git checkout -b issue-<N>-<kebab-slug-of-title>
gh issue edit <N> --add-label "stage:implementing" --remove-label "stage:ready"
```

Record `branch` in state. Never work directly on the default branch.

## Step 2 — implementer

Call `implementer`. Send it the state JSON and the **full approved spec** from
the issue body as you read it in Step 0. Do not fetch the body again: it may have
been edited since the check.

Merge its patch. If it reports `Blocked` criteria it could not satisfy, do not
route to review — label `needs:human`, report which criteria and why, stop.
Reviewing a knowingly incomplete implementation wastes three agents.

## Step 3 — SIZE GATE

```powershell
git add -A
git diff --cached --numstat
```

Sum insertions + deletions. Exclude generated files — lockfiles
(`*.lock`, `package-lock.json`, `*.lock.json`), snapshots, vendored trees, and
anything matched by a `linguist-generated` attribute. State what you excluded.

Record `diff.files_changed` and `diff.lines_changed`.

**If `lines_changed` > 400 → STOP. Do not run the reviewers.**

Defect detection peaks at 200-400 changed lines and drops off past 400;
reviewer effectiveness falls after 60-90 minutes. Routing an 800-line diff to
review produces a review that looks thorough and is not — which is worse than no
review, because it carries a signature.

On a size-gate stop, report:

```
Size gate: <N> changed lines across <N> files (ceiling 400).
Not reviewing — a diff this size cannot be reviewed well.

Proposed split:
  1. <scope> — ~<N> lines
  2. <scope> — ~<N> lines

Work is on branch <branch>, uncommitted. Options:
  - split the issue and re-spec each part
  - `git stash` and start over from a narrower spec
```

Then label `needs:human` and stop. The branch stays as-is; do not discard the
implementer's work.

## Step 4 — fan out three reviewers, in parallel

Issue **all three subagent calls in a single message** so they run concurrently.
They are read-only by construction (`Read, Grep, Glob`) — they physically cannot
edit the code they are reviewing, so parallel execution is safe.

Send each of them, identically:

- The state JSON.
- The approved spec with its acceptance criteria.
- The diff: `git diff --cached` output (or the paths, if it is large enough that
  they should read the files directly).
- `state.tests` so they know whether the suite actually ran.

Do not tell any reviewer what another found. Independent lanes are the point;
cross-contamination produces agreement, not verification.

## Step 5 — fan in

Collect all three. Merge their patches into `state.findings`.

Count **Blocking findings only**. Nits never trigger a loop — they are carried
into the PR body for the human to accept or ignore.

Expect zero findings often: 61% of reviews in the 2,500-review SmartBear/Cisco
study found no defects. A clean fan-in is a normal, successful result, not a
sign the reviewers underperformed. Do not re-run them to "check."

- **0 Blocking** → Step 7 (publisher).
- **≥1 Blocking and `loops.fix` < 2** → Step 6 (fixer).
- **≥1 Blocking and `loops.fix` = 2** → Step 8 (escalate).

## Step 6 — fixer

Increment `loops.fix`, persist, then call `fixer`. Send it:

- The state JSON.
- The **Blocking findings only**, from all three reviewers, as one numbered
  list. **Withhold the Nits** — the fixer's scope discipline is what keeps the
  diff from growing past the gate on each loop.

When it returns, go **back to Step 3**. The size gate runs again — a fix can
push a 380-line diff over 400, and that diff needs re-gating, not a wave-through.

Reviewers re-run on the full diff, not just the changed parts. A fix can break
something that previously passed.

## Step 7 — publisher

Assemble the review summary (criteria with their confirming code, diff stats,
test command and result, blocking counts fixed, and the **full Nit list**).

Call `publisher`. Send it the state JSON and that summary.

Then:

```powershell
gh issue edit <N> --add-label "stage:in-review" --remove-label "stage:implementing"
```

Report to the user:

```
PR #<N> opened as DRAFT: <url>
  <N> changed lines · tests: <result>
  Blocking: <N> found, <N> fixed over <N> loop(s)
  Nits: <N> left for you in the PR body

Review it, then mark ready yourself:  gh pr ready <N>
```

**Stop there.** Never mark it ready, never merge.

## Step 8 — escalate after 2 fix loops

Two full fix loops with Blocking findings still standing means the spec is
wrong, not that the reviewers are flaky. Repeated identical findings are signal.

```powershell
gh issue edit <N> --add-label "needs:human" --remove-label "stage:implementing"
gh issue comment <N> --body-file <path>   # surviving findings + what the fixer disputed
```

Report the surviving findings, which the fixer marked `DISPUTED` (those are
candidates for reviewer error), and stop. Leave the branch in place.

## Hard rules

- Never merge, never push to the default branch, never mark a PR ready for
  review. Only `publisher` pushes at all.
- Never edit a source file yourself. Route to `implementer` or `fixer`.
- Never review the diff yourself, or overrule a reviewer's finding. If you think
  a finding is wrong, send it to the fixer and let it come back `DISPUTED`.
- Never skip the size gate, and never run it only once — it gates every entry to
  review.
- Never exceed 2 fix loops.
- Never create or modify anything under `.github/workflows/`.
- Never claim tests passed. Report `state.tests` exactly as the node reported it,
  including "not run".
