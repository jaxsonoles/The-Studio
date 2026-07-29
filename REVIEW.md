# REVIEW.md

Repo-specific review concerns. The three reviewers load this before they start;
`issue-analyst` and `implementer` read it for conventions.

`AGENTS.md` holds the universal standard — Blocking vs Nit, the evidence bar,
the 400-line ceiling. This file holds what is true about **this** repo only.

> **Status: scaffold.** The Studio has no application code yet. The sections
> below are the questions each reviewer should be asking; fill them in with real
> answers as the codebase grows. An empty section means "no repo-specific
> concern beyond the universal standard" — that is a valid state, and better
> than an invented one.

---

## Trust boundaries

Where untrusted data enters this repo. `reviewer-security` traces every entry
point listed here to its sink.

| Entry point | Trusted? | Guarded by |
|---|---|---|
| _none yet_ | | |

When code lands, list: HTTP handlers and their params, CLI arguments, env vars,
file reads, third-party API responses, and anything crossing a user boundary.

---

## Sensitive paths

Files where a change deserves extra scrutiny regardless of size. Anything
touching these should carry `risk:high`.

- _none yet_ — candidates as the repo grows: auth, session handling, data
  migrations, anything touching money, anything that deletes user data,
  `scripts/` (runs on the developer's machine), `.claude/agents/` (changes agent
  permissions).

---

## Secrets

This repo uses **no API keys and no secrets**. All GitHub access is `gh` under
the developer's own auth.

`reviewer-security` should therefore treat any of these as an immediate Blocking
finding, since none of them can be legitimate here:

- A hardcoded token, key, or credential in any file.
- A `.env` file committed, or a new secret-shaped config value.
- Anything under `.github/workflows/` — this workflow is local-only by design,
  and a CI file is both out of scope and a secrets surface.
- A `gh auth token` value captured into a variable, a file, or a log line.

Check the **failure path specifically**: exception handlers and debug logging
are where credentials and full request bodies escape, not the happy path.

---

## Correctness concerns

Repo-specific things `reviewer-correctness` should check.

- **PowerShell only.** Scripts are `.ps1`. A `.sh` file or a bash-ism in a
  script is a Blocking finding — this repo is Windows-first.
- **Windows paths.** Backslashes, drive letters, and spaces in paths
  (`C:\The-Studio`) must survive quoting. `C:\Users\Jaxson Oles\` has a space in
  it — unquoted path handling breaks there specifically.
- **CRLF.** Git converts line endings on this machine. Anything asserting on
  exact file bytes or line-ending-sensitive output needs to account for it.
- **`gh` exit codes.** A `gh` command that fails must not be treated as success.
  In PowerShell, check `$LASTEXITCODE` for native executables — `$?` is
  unreliable for them.
- **`.ps1` files must be pure ASCII.** Windows PowerShell 5.1 reads a script
  without a BOM using the system codepage, not UTF-8. A UTF-8 em dash decodes to
  `â€"` under CP1252, and that last byte is a smart quote — inside a string it
  terminates it early and the file stops parsing. A non-ASCII character in a
  `.ps1` is a Blocking finding. Markdown is unaffected; this applies to scripts
  only.
- **`pwsh` does not exist here.** PowerShell 7 is not installed. Scripts must be
  invoked as `powershell -File <path>`, and `-File` does **not** expand `~` —
  use the call operator (`& ~/path/to.ps1`) for a home-relative path.

---

## Test concerns

Repo-specific things `reviewer-tests` should check.

- No suite exists yet. Once one does, record the command in `AGENTS.md` under
  **Test command** so nodes stop inferring it.
- Tests that shell out to `gh` must be mocked or skipped offline — a test suite
  that depends on network access or on live GitHub state is nondeterministic,
  and a flaky test is worse than a missing one.
- Tests must not create, edit, or label real issues on `jaxsonoles/The-Studio`.

---

## Conventions to match

`implementer` and `fixer` follow the existing codebase over any general
preference. Where the codebase is silent:

- **Markdown**: wrap prose near 80 columns. Tables for anything with more than
  two parallel attributes.
- **PowerShell**: `Verb-Noun` function names, `param()` blocks with explicit
  types, `$ErrorActionPreference = 'Stop'` at the top of any script that
  mutates.
- **Agent prompt files**: front-load the single job, state inputs explicitly,
  end with hard rules. Keep each one short enough to hold in your head — a node
  prompt nobody can remember is a node prompt nobody follows.

---

## Known non-issues

Things that look wrong and are not. Reviewers should **not** report these.

- `.claude/state/*.json` is gitignored on purpose. It is runtime state, not
  source, and it must never be committed.
- Agent files intentionally list narrow `tools:` allowlists. A node that "seems
  to be missing a tool it needs" is almost always correct as written — the
  missing tool is the enforcement mechanism. Check `docs/GRAPH.md` before
  reporting it.
- The reviewers' system prompts overlap heavily in their boilerplate (the 61%
  clean-rate framing, Blocking vs Nit). That duplication is deliberate:
  subagents receive only their own prompt, so each must be self-contained.
