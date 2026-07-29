#Requires -Version 5.1
<#
.SYNOPSIS
    Scaffolds a repo so the globally installed agent graph can run in it.

.DESCRIPTION
    The agents in ~/.claude/agents/ load in every project, but they are not
    self-contained: issue-analyst and implementer read AGENTS.md, all three
    reviewers read REVIEW.md, and every node's state schema lives in
    docs/GRAPH.md. Without those files the nodes do not fail - they run without
    the conventions, which is worse, because the run still looks successful.

    This drops those three files into the target repo, gitignores the runtime
    state directory, and creates the label set the graph routes on.

    Idempotent. Existing files are left alone unless -Force is passed.

    Run install-global.ps1 from The Studio first; this script reads its
    templates from ~/.claude/studio/templates/.

.PARAMETER Path
    Target repo. Defaults to the current directory.

.PARAMETER Force
    Overwrite AGENTS.md, REVIEW.md, and docs/GRAPH.md if they already exist.

.PARAMETER WhatIf
    Print what would happen without writing anything or calling gh.

.EXAMPLE
    & ~/.claude/studio/studio-init.ps1

.EXAMPLE
    & ~/.claude/studio/studio-init.ps1 -Path C:\code\other-project
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $Path = '.',
    [switch] $Force
)

$ErrorActionPreference = 'Stop'

$TemplateDir = Join-Path $PSScriptRoot 'templates'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# --- preflight ---------------------------------------------------------------

if (-not (Test-Path $TemplateDir)) {
    Write-Error "No templates at $TemplateDir. Run install-global.ps1 from a checkout of The Studio first."
    exit 1
}

foreach ($t in @('AGENTS.md', 'REVIEW.md', 'GRAPH.md')) {
    if (-not (Test-Path (Join-Path $TemplateDir $t))) {
        Write-Error "Template $t is missing from $TemplateDir. Re-run install-global.ps1."
        exit 1
    }
}

if (-not (Test-Path $Path)) {
    Write-Error "No such path: $Path"
    exit 1
}
$Target = (Resolve-Path $Path).Path

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Write-Error "gh CLI not found. Install from https://cli.github.com/ then run: gh auth login"
    exit 1
}

gh auth status *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Error "gh is not authenticated. Run: gh auth login"
    exit 1
}

Push-Location $Target
try {
    $root = git rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $root) {
        Write-Error "$Target is not a git repository."
        exit 1
    }
    $Target = $root -replace '/', [System.IO.Path]::DirectorySeparatorChar

    $repo = gh repo view --json nameWithOwner -q .nameWithOwner
    if ($LASTEXITCODE -ne 0 -or -not $repo) {
        Write-Error "No GitHub remote resolved for $Target. The graph is issue-driven; it needs one."
        exit 1
    }
}
finally {
    Pop-Location
}

# The graph is unusable without the node prompts, but that is a separate install
# step - warn rather than refuse, since the scaffold itself is still valid.
$agentsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'agents'
if (-not (Test-Path (Join-Path $agentsDir 'issue-analyst.md'))) {
    Write-Host "WARNING: no agents found in $agentsDir - run install-global.ps1." -ForegroundColor Yellow
    Write-Host ""
}

Write-Host "Repo:   $repo" -ForegroundColor Cyan
Write-Host "Path:   $Target" -ForegroundColor Cyan
Write-Host ""

# --- scaffold the three files the nodes read ---------------------------------

function Copy-Template {
    param(
        [string] $Template,
        [string] $Destination,
        [string] $Label
    )

    if ((Test-Path $Destination) -and -not $Force) {
        Write-Host "  kept          $Label (already exists - pass -Force to replace)" -ForegroundColor DarkGray
        return
    }

    $text = [System.IO.File]::ReadAllText((Join-Path $TemplateDir $Template))
    $text = $text.Replace('{{REPO}}', $repo)

    if ($PSCmdlet.ShouldProcess($Destination, "write $Label")) {
        $parent = Split-Path -Parent $Destination
        if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [System.IO.File]::WriteAllText($Destination, $text, $Utf8NoBom)
    }
    Write-Host "  wrote         $Label" -ForegroundColor Green
}

Write-Host "Scaffolding:" -ForegroundColor Cyan
Copy-Template 'AGENTS.md' (Join-Path $Target 'AGENTS.md') 'AGENTS.md'
Copy-Template 'REVIEW.md' (Join-Path $Target 'REVIEW.md') 'REVIEW.md'
Copy-Template 'GRAPH.md'  (Join-Path $Target 'docs/GRAPH.md') 'docs/GRAPH.md'

# --- gitignore the runtime state ---------------------------------------------

$gitignore = Join-Path $Target '.gitignore'
$needle = '.claude/state/'
$has = (Test-Path $gitignore) -and ((Get-Content $gitignore) -contains $needle)

if ($has) {
    Write-Host "  kept          .gitignore (already ignores $needle)" -ForegroundColor DarkGray
}
elseif ($PSCmdlet.ShouldProcess($gitignore, "ignore $needle")) {
    $block = "`n# agent graph runtime state - never commit`n$needle`n"
    if (Test-Path $gitignore) {
        Add-Content -Path $gitignore -Value $block -Encoding UTF8
    }
    else {
        [System.IO.File]::WriteAllText($gitignore, $block.TrimStart(), $Utf8NoBom)
    }
    Write-Host "  updated       .gitignore" -ForegroundColor Green
}

# --- labels ------------------------------------------------------------------

Write-Host ""
Write-Host "Labels:" -ForegroundColor Cyan
$labelScript = Join-Path $PSScriptRoot 'setup-labels.ps1'
if (-not (Test-Path $labelScript)) {
    Write-Host "  SKIPPED: setup-labels.ps1 not found next to this script." -ForegroundColor Yellow
}
else {
    & $labelScript -Repo $repo -WhatIf:$WhatIfPreference
}

# --- report ------------------------------------------------------------------

Write-Host ""
Write-Host "$repo is ready." -ForegroundColor Green
Write-Host ""
Write-Host "Before the first run, open AGENTS.md and fill in the Test command" -ForegroundColor Cyan
Write-Host "section, and REVIEW.md's trust boundaries. Both are scaffolds; the" -ForegroundColor Cyan
Write-Host "nodes read them literally." -ForegroundColor Cyan
Write-Host ""
Write-Host "Then, in Claude Code from this repo:" -ForegroundColor Cyan
Write-Host "  spec <issue>          draft + critique a spec, stops for your approval" -ForegroundColor White
Write-Host "  ship-graph <issue>    build, review, open a draft PR" -ForegroundColor White
