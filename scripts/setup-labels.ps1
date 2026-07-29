#Requires -Version 5.1
<#
.SYNOPSIS
    Creates the label set the agent graph routes on.

.DESCRIPTION
    Idempotent. Safe to re-run: existing labels have their color and description
    updated rather than erroring. Uses your existing `gh` auth - no API keys, no
    secrets, no GitHub Actions.

    Labels are the graph's routing signals. See AGENTS.md for the state machine
    and docs/GRAPH.md for the edges that read them.

.PARAMETER Repo
    Target repo as OWNER/NAME. Defaults to the repo in the current directory.

.PARAMETER WhatIf
    Print what would be created without calling gh.

.EXAMPLE
    powershell -File scripts/setup-labels.ps1

.EXAMPLE
    powershell -File scripts/setup-labels.ps1 -Repo jaxsonoles/The-Studio
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $Repo
)

$ErrorActionPreference = 'Stop'

# --- preflight ---------------------------------------------------------------

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Write-Error "gh CLI not found. Install from https://cli.github.com/ then run: gh auth login"
    exit 1
}

gh auth status *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Error "gh is not authenticated. Run: gh auth login"
    exit 1
}

if (-not $Repo) {
    $Repo = gh repo view --json nameWithOwner -q .nameWithOwner
    if ($LASTEXITCODE -ne 0 -or -not $Repo) {
        Write-Error "Could not resolve the repo. Run from inside a git repo with a GitHub remote, or pass -Repo OWNER/NAME."
        exit 1
    }
}

Write-Host "Repo: $Repo" -ForegroundColor Cyan
Write-Host ""

# --- the label set -----------------------------------------------------------

$Labels = @(
    # stage:* - exactly one at a time. The graph advances these.
    @{ Name = 'stage:needs-approval'; Color = 'FBCA04'; Description = 'Spec written and passed spec-critic. Waiting on you.' }
    @{ Name = 'stage:ready';          Color = '0E8A16'; Description = 'HUMAN-APPLIED ONLY. Approved to build. ship reads this.' }
    @{ Name = 'stage:implementing';   Color = '1D76DB'; Description = 'ship is building it.' }
    @{ Name = 'stage:in-review';      Color = '5319E7'; Description = 'Draft PR open. Waiting on you.' }
    @{ Name = 'stage:done';           Color = 'C5DEF5'; Description = 'Merged.' }

    # halt signal - orthogonal to stage. Both orchestrators refuse to start on it.
    @{ Name = 'needs:human';          Color = 'B60205'; Description = 'Graph halted. A human decision is required. Remove by hand.' }

    # risk - blast radius
    @{ Name = 'risk:low';             Color = 'BFD4F2'; Description = 'Contained change.' }
    @{ Name = 'risk:high';            Color = 'D93F0B'; Description = 'Touches auth, migrations, money, or deletes data.' }

    # type - sets the commit prefix
    @{ Name = 'type:feature';         Color = 'A2EEEF'; Description = 'New capability. Commit prefix: feat' }
    @{ Name = 'type:bug';             Color = 'D73A4A'; Description = 'Something is broken. Commit prefix: fix' }
    @{ Name = 'type:chore';           Color = 'EDEDED'; Description = 'Maintenance, docs, tooling. Commit prefix: chore' }
)

# --- apply -------------------------------------------------------------------

$created = 0
$failed  = 0

foreach ($label in $Labels) {
    $name = $label.Name

    if (-not $PSCmdlet.ShouldProcess($name, "create or update label in $Repo")) {
        Write-Host "  would create  $name" -ForegroundColor DarkGray
        continue
    }

    # --force updates color/description when the label already exists,
    # which is what makes this script safe to re-run.
    $output = gh label create $name `
        --repo $Repo `
        --color $label.Color `
        --description $label.Description `
        --force 2>&1

    if ($LASTEXITCODE -eq 0) {
        Write-Host "  ok            $name" -ForegroundColor Green
        $created++
    }
    else {
        Write-Host "  FAILED        $name" -ForegroundColor Red
        Write-Host "                $output" -ForegroundColor DarkRed
        $failed++
    }
}

# --- report ------------------------------------------------------------------

Write-Host ""
if ($failed -gt 0) {
    Write-Host "$created applied, $failed failed." -ForegroundColor Yellow
    exit 1
}

Write-Host "$created labels applied to $Repo." -ForegroundColor Green
Write-Host ""
Write-Host "Remember: stage:ready is yours to apply, by hand. That is how you approve." -ForegroundColor Cyan
Write-Host "  gh issue edit <N> --add-label `"stage:ready`"" -ForegroundColor Cyan
