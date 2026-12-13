# Cuts a dev build from the 'linux' branch: runs the unit tests and type-checks the Linux app, then
# tags the current commit as v<VERSION>-dev.<N> and pushes it, sharing build-release-dev.ps1's
# numbering. The tag starts .github\workflows\release.yml, which builds the Windows downloads and
# the Linux archive (tools\release\package-linux.sh), publishes them as a GitHub prerelease with
# notes from the CHANGELOG's [Unreleased] section and announces it on the dev Discord channel.
#
# Dev-channel users on Windows are offered it too, so it refuses to tag a branch missing any of
# origin/dev's commits. Never changes VERSION or CHANGELOG.md. -SkipTests skips the unit tests and
# the Linux check. -DryRun tags and pushes nothing: it builds and packages the Windows side locally
# and prints what the release would hold; the Linux archive is only built on Linux.

param(
    [switch]$SkipTests,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
Import-Module (Join-Path $PSScriptRoot "tools\release\release.psm1") -Force

try {
    $currentBranch = (git rev-parse --abbrev-ref HEAD).Trim()
    if ($currentBranch -ne "linux") { throw "build-release-linux.ps1 must be run from the 'linux' branch (currently on '$currentBranch')" }

    git fetch origin dev --quiet
    if ($LASTEXITCODE -ne 0) { throw "git fetch origin dev failed" }
    # --cherry-pick counts a commit picked onto 'linux' as present, though its hash differs.
    $missing = @(git rev-list --cherry-pick --right-only HEAD...origin/dev)
    if ($missing.Count -gt 0) { throw "'linux' is missing $($missing.Count) commit(s) from origin/dev; cherry-pick or rebase them first so this build doesn't drop them" }

    # Before anything is tagged, so a failing test leaves nothing behind.
    if (-not $SkipTests) {
        Invoke-UnitTests
        Write-Host "Type-checking the Linux app (zig build check -Dtarget=x86_64-linux-gnu)..." -ForegroundColor Cyan
        Push-Location (Get-RepoRoot)
        try {
            zig build check -Dtarget=x86_64-linux-gnu
            if ($LASTEXITCODE -ne 0) { throw "Linux type-check failed with exit code $LASTEXITCODE" }
        } finally { Pop-Location }
    }

    $tag = Get-NextDevTag (Get-BaseVersion)
    Write-Host "Linux dev build: $tag" -ForegroundColor Green

    if ($DryRun) {
        & (Join-Path (Get-RepoRoot) "tools\release\publish.ps1") -Tag $tag -DryRun
        exit $LASTEXITCODE
    }

    Publish-Tag $tag
    Write-Host "`nPushed $tag. The Release workflow now builds the Windows and Linux downloads and publishes the prerelease; follow it with 'gh run watch' or on the Actions tab." -ForegroundColor Green
    Write-Host "If the Windows job fails, re-run it there; publish.ps1 can't rebuild the Linux archive here." -ForegroundColor Yellow
} catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
