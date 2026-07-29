# REVIEW.md

Repo-specific review concerns for `{{REPO}}`. The three reviewers load this
before they start; `issue-analyst` and `implementer` read it for conventions.

`AGENTS.md` holds the universal standard — Blocking vs Nit, the evidence bar,
the 400-line ceiling. This file holds what is true about **this** repo only.

> **Status: scaffold.** Written by `studio-init`. The sections below are the
> questions each reviewer should be asking; fill them in with real answers as
> the codebase grows. An empty section means "no repo-specific concern beyond
> the universal standard" — that is a valid state, and better than an invented
> one.

---

## Trust boundaries

Where untrusted data enters this repo. `reviewer-security` traces every entry
point listed here to its sink.

| Entry point | Trusted? | Guarded by |
|---|---|---|
| _none yet_ | | |

List: HTTP handlers and their params, CLI arguments, env vars, file reads,
third-party API responses, and anything crossing a user boundary.

---

## Sensitive paths

Files where a change deserves extra scrutiny regardless of size. Anything
touching these should carry `risk:high`.

- _none yet_ — usual candidates: auth, session handling, data migrations,
  anything touching money, anything that deletes user data, scripts that run on
  a developer's machine, and `.claude/agents/` itself (it changes agent
  permissions).

---

## Secrets

Record how this repo handles credentials, then let `reviewer-security` enforce
it. If the repo genuinely uses none, say so — that turns any credential-shaped
string into an immediate Blocking finding instead of a judgment call.

- Secrets in use: _none yet_
- Where they live: _n/a_

Regardless of the answer, these are always Blocking:

- A hardcoded token, key, or credential in any file.
- A committed `.env`, or a new secret-shaped config value.
- A credential captured into a variable, a file, or a log line.

Check the **failure path specifically** — exception handlers and debug logging
are where credentials and full request bodies escape, not the happy path.

---

## Correctness concerns

Repo-specific things `reviewer-correctness` should check. Delete what does not
apply; these are the defaults for a Windows-first repo driven through `gh`.

- **Shell.** Scripts are PowerShell (`.ps1`). A bash-ism in a `.ps1` is a
  Blocking finding.
- **Windows paths.** Backslashes, drive letters, and spaces in paths must
  survive quoting. A user profile path with a space in it is the usual break.
- **CRLF.** Git converts line endings on Windows. Anything asserting on exact
  file bytes or line-ending-sensitive output must account for it.
- **Native exit codes.** In PowerShell, check `$LASTEXITCODE` after a native
  executable — `$?` is unreliable for them, so a failed `gh` call can read as
  success.
- **`.ps1` files must be pure ASCII.** Windows PowerShell 5.1 reads a script
  without a BOM using the system codepage, not UTF-8. A UTF-8 em dash decodes to
  `â€"` under CP1252, and that last byte is a smart quote — inside a string it
  terminates it early and the file stops parsing. A non-ASCII character in a
  `.ps1` is a Blocking finding. Markdown is unaffected.
- **Launcher.** If PowerShell 7 is not installed, `pwsh` fails; use
  `powershell -File <path>`. `-File` does not expand `~` — use the call operator
  (`& ~/path/to.ps1`) for a home-relative path.

---

## Test concerns

Repo-specific things `reviewer-tests` should check.

- Record the suite command in `AGENTS.md` under **Test command** so nodes stop
  inferring it.
- Tests that shell out to the network or to `gh` must be mocked or skipped
  offline. A test that depends on live remote state is nondeterministic, and a
  flaky test is worse than a missing one.
- Tests must never create, edit, or label real issues on `{{REPO}}`.

---

## Conventions to match

`implementer` and `fixer` follow the existing codebase over any general
preference. Where the codebase is silent:

- **Markdown**: wrap prose near 80 columns. Tables for anything with more than
  two parallel attributes.
- **PowerShell**: `Verb-Noun` function names, `param()` blocks with explicit
  types, `$ErrorActionPreference = 'Stop'` at the top of any script that
  mutates.

---

## Known non-issues

Things that look wrong and are not. Reviewers should **not** report these.

- `.claude/state/*.json` is gitignored on purpose. It is runtime state, not
  source, and it must never be committed.
- Agent files intentionally list narrow `tools:` allowlists. A node that "seems
  to be missing a tool it needs" is almost always correct as written — the
  missing tool is the enforcement mechanism. Check `docs/GRAPH.md` before
  reporting it.
- The reviewers' system prompts overlap heavily in their boilerplate. That
  duplication is deliberate: subagents receive only their own prompt, so each
  must be self-contained.
