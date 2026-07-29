#Requires -Version 5.1
<#
.SYNOPSIS
    Installs the agent graph into ~/.claude so it is available in every project.

.DESCRIPTION
    Copies the eight node prompts to ~/.claude/agents/ and both orchestrators to
    ~/.claude/skills/. The ship orchestrator is installed under the name
    `ship-graph` because ~/.claude/skills/ship already belongs to gstack - this
    script never writes to that path.

    Also stages the per-repo scaffolding used by studio-init.ps1 into
    ~/.claude/studio/: the AGENTS.md, REVIEW.md, and GRAPH.md templates plus
    setup-labels.ps1.

    Idempotent. Re-run it to upgrade an existing install.

    Installing the agents alone is not enough to run the graph in another repo -
    six of the eight nodes read AGENTS.md and REVIEW.md at runtime. Run
    studio-init.ps1 inside each repo you want to use this in.

.PARAMETER ClaudeHome
    Install root. Defaults to ~/.claude.

.PARAMETER WhatIf
    Print what would be written without touching the filesystem.

.EXAMPLE
    powershell -File scripts/install-global.ps1

.EXAMPLE
    powershell -File scripts/install-global.ps1 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $ClaudeHome = (Join-Path $HOME '.claude')
)

$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# --- helpers -----------------------------------------------------------------

function New-Dir {
    param([string] $Path)
    if (-not (Test-Path $Path)) {
        if ($PSCmdlet.ShouldProcess($Path, 'create directory')) {
            New-Item -ItemType Directory -Path $Path -Force | Out-Null
        }
    }
}

# Every rewrite below must actually match. If the source file drifts and a
# pattern stops matching, that is a silent broken install - fail instead.
function Edit-Text {
    param(
        [string] $Text,
        [string] $Pattern,
        [string] $Replacement,
        [string] $Label
    )
    if ($Text -notmatch $Pattern) {
        throw "install-global: rewrite '$Label' matched nothing. The source file changed; update this script."
    }
    return ($Text -replace $Pattern, $Replacement)
}

function Copy-Verbatim {
    param([string] $From, [string] $To, [string] $Label)
    if ($PSCmdlet.ShouldProcess($To, "copy $Label")) {
        Copy-Item -Path $From -Destination $To -Force
    }
    Write-Host "  ok            $Label" -ForegroundColor Green
}

function Write-Text {
    param([string] $Text, [string] $To, [string] $Label)
    if ($PSCmdlet.ShouldProcess($To, "write $Label")) {
        [System.IO.File]::WriteAllText($To, $Text, $Utf8NoBom)
    }
    Write-Host "  ok            $Label" -ForegroundColor Green
}

# --- preflight ---------------------------------------------------------------

foreach ($required in @('AGENTS.md', 'REVIEW.md', 'docs/GRAPH.md',
                        'templates/REVIEW.md', 'scripts/setup-labels.ps1',
                        'scripts/studio-init.ps1', '.claude/agents',
                        '.claude/skills/spec/SKILL.md', '.claude/skills/ship/SKILL.md')) {
    if (-not (Test-Path (Join-Path $RepoRoot $required))) {
        Write-Error "Missing $required. Run this from a checkout of The Studio."
        exit 1
    }
}

$AgentsDir  = Join-Path $ClaudeHome 'agents'
$SkillsDir  = Join-Path $ClaudeHome 'skills'
$StudioDir  = Join-Path $ClaudeHome 'studio'
$TemplateDir = Join-Path $StudioDir 'templates'
$ShipTarget = Join-Path $SkillsDir 'ship-graph'
$GstackShip = Join-Path $SkillsDir 'ship'

if ($ShipTarget -eq $GstackShip) {
    Write-Error "Refusing to install over $GstackShip."
    exit 1
}

Write-Host "Installing to $ClaudeHome" -ForegroundColor Cyan
Write-Host ""

New-Dir $AgentsDir
New-Dir (Join-Path $SkillsDir 'spec')
New-Dir $ShipTarget
New-Dir $TemplateDir

# --- agents ------------------------------------------------------------------

Write-Host "agents/" -ForegroundColor Cyan
$agents = Get-ChildItem (Join-Path $RepoRoot '.claude/agents/*.md')
foreach ($agent in $agents) {
    Copy-Verbatim $agent.FullName (Join-Path $AgentsDir $agent.Name) $agent.Name
}
if ($agents.Count -ne 8) {
    Write-Host "  WARNING: expected 8 agents, found $($agents.Count)" -ForegroundColor Yellow
}

# --- skills ------------------------------------------------------------------

Write-Host ""
Write-Host "skills/" -ForegroundColor Cyan

# spec keeps its name; only its pointers to the ship orchestrator change.
$spec = [System.IO.File]::ReadAllText((Join-Path $RepoRoot '.claude/skills/spec/SKILL.md'))
$spec = Edit-Text $spec 'ship <N>' 'ship-graph <N>' 'spec: hand-off to ship'
Write-Text $spec (Join-Path $SkillsDir 'spec/SKILL.md') 'spec/SKILL.md'

$ship = [System.IO.File]::ReadAllText((Join-Path $RepoRoot '.claude/skills/ship/SKILL.md'))
$ship = Edit-Text $ship '(?m)^name: ship\r?$' 'name: ship-graph' 'ship: frontmatter name'
$ship = Edit-Text $ship '"ship <issue-number>"' '"ship-graph <issue-number>"' 'ship: description trigger'
$ship = Edit-Text $ship 'or asks to implement, build, or ship an approved issue' `
                        'or asks to build an approved issue through the agent graph' `
                        'ship: description tail'
$ship = Edit-Text $ship '(?m)^# ship ' '# ship-graph ' 'ship: title'
$ship = Edit-Text $ship '`ship <N>`' '`ship-graph <N>`' 'ship: invocation'
Write-Text $ship (Join-Path $ShipTarget 'SKILL.md') 'ship-graph/SKILL.md'

if (Test-Path $GstackShip) {
    Write-Host "  untouched     skills/ship (gstack's - left exactly as it was)" -ForegroundColor DarkGray
}

# --- studio: templates + per-repo scripts ------------------------------------

Write-Host ""
Write-Host "studio/" -ForegroundColor Cyan

# AGENTS.md is generated from the canonical one rather than duplicated in the
# repo, so the two cannot drift. Only the setup-labels pointer differs: a target
# repo has no scripts/ directory of ours.
$agentsMd = [System.IO.File]::ReadAllText((Join-Path $RepoRoot 'AGENTS.md'))
$agentsMd = Edit-Text $agentsMd `
    'Create them once: `powershell -File scripts/setup-labels\.ps1`' `
    'Created by `studio-init`. Re-apply with: `& ~/.claude/studio/setup-labels.ps1`' `
    'AGENTS.md: setup-labels pointer'
Write-Text $agentsMd (Join-Path $TemplateDir 'AGENTS.md') 'templates/AGENTS.md'

Copy-Verbatim (Join-Path $RepoRoot 'templates/REVIEW.md') (Join-Path $TemplateDir 'REVIEW.md') 'templates/REVIEW.md'
Copy-Verbatim (Join-Path $RepoRoot 'docs/GRAPH.md') (Join-Path $TemplateDir 'GRAPH.md') 'templates/GRAPH.md'
Copy-Verbatim (Join-Path $RepoRoot 'scripts/setup-labels.ps1') (Join-Path $StudioDir 'setup-labels.ps1') 'setup-labels.ps1'
Copy-Verbatim (Join-Path $RepoRoot 'scripts/studio-init.ps1') (Join-Path $StudioDir 'studio-init.ps1') 'studio-init.ps1'

# --- report ------------------------------------------------------------------

Write-Host ""
Write-Host "Installed." -ForegroundColor Green
Write-Host ""
Write-Host "The agents and both orchestrators now load in every project." -ForegroundColor Cyan
Write-Host "They are not usable in a repo until that repo is scaffolded, because" -ForegroundColor Cyan
Write-Host "six of the eight nodes read AGENTS.md and REVIEW.md at runtime:" -ForegroundColor Cyan
Write-Host ""
Write-Host "  cd <the other project>" -ForegroundColor White
Write-Host '  & ~/.claude/studio/studio-init.ps1' -ForegroundColor White
Write-Host ""
Write-Host "Then, in Claude Code:  spec <issue>  ->  ship-graph <issue>" -ForegroundColor White
Write-Host ""
Write-Host 'ship-graph, not ship - gstack owns the global ship skill.' -ForegroundColor DarkGray
