#requires -Version 5.1
<#
.SYNOPSIS
    Sync this billing-legal plugin source into the claude-for-legal registry fork.

.DESCRIPTION
    The plugin is DEVELOPED here (origin: emtcmca/claude-for-legal-billing) but
    DELIVERED to the registry as a *vendored copy* living at a different path:

        Registry fork : emtcmca/claude-for-legal   (remote alias: registry-fork)
        Branch        : add-billing-legal-plugin   (feeds PR #61 -> anthropics/claude-for-legal)
        Vendored path : external_plugins/billing-legal/

    Because the two repos have different layouts (plugin at repo root here vs. under
    external_plugins/billing-legal/ there), a plain `git push` cannot carry changes
    across. This script bridges them: it snapshots this repo's committed HEAD, replaces
    the vendored copy with that exact tree, then commits and (optionally) pushes to the
    fork branch. Pushing the fork branch auto-updates PR #61.

    DEFAULT RUN IS A DRY RUN: it builds the sync commit in an isolated temp clone, shows
    the staged diff, and stops WITHOUT pushing. Pass -Push to actually publish.

.PARAMETER Push
    Actually push the sync commit to the fork branch (updates PR #61). Without this
    switch the script only shows what WOULD change.

.EXAMPLE
    .\scripts\sync-to-registry.ps1
    Dry run: build the sync commit, print the diff, keep the temp clone for inspection.

.EXAMPLE
    .\scripts\sync-to-registry.ps1 -Push
    Build the sync commit and push it to the fork's add-billing-legal-plugin branch.

.NOTES
    See docs/registry-sync.md for the full two-repo topology and rationale.
#>
[CmdletBinding()]
param(
    [switch]$Push
)

$ErrorActionPreference = 'Stop'

# --- Configuration -----------------------------------------------------------
$ForkUrl    = 'https://github.com/emtcmca/claude-for-legal.git'  # registry fork
$Branch     = 'add-billing-legal-plugin'                         # PR #61 branch
$VendorPath = 'external_plugins/billing-legal'                   # vendored path in the registry
# Paths tracked in this source repo but that must NOT ship into the registry copy:
#   scripts/    internal sync tooling (this script) - not part of the shipped plugin
#   docs/       internal dev docs (registry-sync.md) - not part of the shipped plugin
#   .gitignore  dev-only guard for local billing data / .claude; sibling plugins ship none
$DropPaths  = @('scripts', 'docs', '.gitignore')

# This repo (source of truth) is the parent of the scripts\ folder holding this script.
$SourceRepo = Split-Path -Parent $PSScriptRoot

# --- 1. Source repo must be clean so HEAD == what actually ships -------------
Write-Host "Source repo   : $SourceRepo"
$dirty = git -C $SourceRepo status --porcelain
if ($dirty) {
    Write-Error ("Source repo has uncommitted changes. Commit or stash first - the sync ships " +
                 "committed HEAD, not the working tree.`n$dirty")
}
$sourceHead = (git -C $SourceRepo rev-parse --short HEAD).Trim()
Write-Host "Shipping HEAD : $sourceHead"

# --- 2. Fresh isolated clone of the fork (avoids any stale local state) ------
$work = Join-Path $env:TEMP ("cfl-registry-sync-" + [System.Guid]::NewGuid().ToString('N').Substring(0,8))
Write-Host "Temp clone    : $work"
git clone --quiet $ForkUrl $work
git -C $work checkout $Branch

try {
    $vendorFull = Join-Path $work $VendorPath

    # --- 3. Replace the vendored copy with an exact snapshot of source HEAD ---
    # git archive streams a tar of the *committed* tree (tracked files only, so no
    # .claude/ and no working-tree cruft). We wipe the old copy and extract fresh.
    if (Test-Path $vendorFull) { Remove-Item -Recurse -Force $vendorFull }
    New-Item -ItemType Directory -Force -Path $vendorFull | Out-Null

    $tar = Join-Path $work 'source-head.tar'
    git -C $SourceRepo archive --format=tar -o $tar HEAD
    tar -x -f $tar -C $vendorFull            # Windows ships bsdtar as tar.exe
    Remove-Item $tar

    foreach ($f in $DropPaths) {
        $p = Join-Path $vendorFull $f
        if (Test-Path $p) { Remove-Item -Recurse -Force $p; Write-Host "Excluded from vendored copy: $f" }
    }

    # --- 4. Stage and show what changed --------------------------------------
    git -C $work add -A $VendorPath
    $staged = git -C $work diff --cached --name-status
    if (-not $staged) {
        Write-Host "No changes - vendored copy already matches source HEAD ($sourceHead). Nothing to do."
        return
    }
    Write-Host "`n=== Staged changes ==="
    git -C $work diff --cached --stat

    # --- 5. Commit -----------------------------------------------------------
    $pluginJson = Join-Path $vendorFull '.claude-plugin/plugin.json'
    $version = (Select-String -Path $pluginJson -Pattern '"version"\s*:\s*"([^"]+)"').Matches[0].Groups[1].Value
    $msgFile = Join-Path $work 'sync-msg.txt'
    @"
Sync billing-legal to v$version (from source $sourceHead)

Vendored copy at $VendorPath updated to match the billing-legal source repo
at commit $sourceHead. Generated by scripts/sync-to-registry.ps1.
"@ | Set-Content -Path $msgFile -Encoding utf8
    git -C $work commit -F $msgFile | Out-Null
    Write-Host "Committed sync on branch $Branch (v$version)."

    # --- 6. Push (only with -Push) -------------------------------------------
    if ($Push) {
        Write-Host "Pushing to fork $Branch ..."
        git -C $work push origin ("HEAD:$Branch")   # temp clone's origin == the fork
        Write-Host "Pushed. PR #61 now reflects v$version."
    } else {
        Write-Host "`nDRY RUN - not pushed. Re-run with -Push to publish to the fork branch (updates PR #61)."
    }
}
finally {
    if ($Push) {
        Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
    } else {
        Write-Host "Temp clone kept for inspection: $work"
    }
}
