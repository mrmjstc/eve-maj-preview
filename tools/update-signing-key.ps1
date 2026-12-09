# Keeps the key releases are signed with for the app's updater out of the repo, like
# tools\discord-webhook.ps1: saved encrypted to the current Windows account (DPAPI) under
# %LOCALAPPDATA%, and only that account on this PC can read it back.
#
# Make a new key, saving the private half and writing the public half into src\update\signature.zig:
#   .\tools\update-signing-key.ps1 -Generate
# Copy the saved key into the repository secret the Release workflow reads (UPDATE_SIGNING_KEY):
#   .\tools\update-signing-key.ps1 -UploadToGitHub
# Copy it to the clipboard, to back it up in a password manager:
#   .\tools\update-signing-key.ps1 -CopyToClipboard
#
# Losing the key means installed copies can't verify any later release, so back it up.
# tools\release\publish.ps1 dot-sources this file for Get-UpdateSigningKey when run locally.

param(
    [switch]$Generate,
    [switch]$Force,
    [switch]$UploadToGitHub,
    [switch]$CopyToClipboard
)

$script:SecretName = "UPDATE_SIGNING_KEY"

function Get-UpdateSigningKeyPath {
    return Join-Path $env:LOCALAPPDATA "eve-maj-preview\release\update-signing-key.xml"
}

# The saved key as hex, or $null when none is saved or it can't be decrypted (another account or PC).
function Get-UpdateSigningKey {
    $path = Get-UpdateSigningKeyPath
    if (-not (Test-Path $path)) { return $null }
    try {
        $secure = Import-Clixml -Path $path
        return [System.Net.NetworkCredential]::new("", $secure).Password
    } catch {
        Write-Host "WARNING: Failed to read the saved update signing key: $($_.Exception.Message)" -ForegroundColor Yellow
        return $null
    }
}

if (-not ($Generate -or $UploadToGitHub -or $CopyToClipboard)) { return }

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$path = Get-UpdateSigningKeyPath

if ($Generate) {
    if ((Test-Path $path) -and -not $Force) {
        Write-Host "ERROR: a key is already saved at $path; replacing it stops installed copies trusting new releases. Pass -Force to replace it anyway." -ForegroundColor Red
        exit 1
    }
    Push-Location $root
    try { $output = zig build sign-sums -- keygen 2>$null } finally { Pop-Location }
    $line = $output | Where-Object { $_ -match '^[0-9a-f]{64} [0-9a-f]{64}$' } | Select-Object -Last 1
    if ($LASTEXITCODE -ne 0 -or -not $line) {
        Write-Host "ERROR: zig build sign-sums -- keygen failed" -ForegroundColor Red
        exit 1
    }
    $seedHex, $publicHex = $line -split ' '
    New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
    ConvertTo-SecureString -String $seedHex -AsPlainText -Force | Export-Clixml -Path $path

    $sourcePath = Join-Path $root "src\update\signature.zig"
    $source = [IO.File]::ReadAllText($sourcePath)
    $pattern = '(pub const PUBLIC_KEY: [^\r\n]*?, ")[0-9a-f]{64}("\);)'
    if ($source -notmatch $pattern) {
        Write-Host "ERROR: saved the key, but couldn't find PUBLIC_KEY in $sourcePath; set it to $publicHex by hand" -ForegroundColor Red
        exit 1
    }
    [IO.File]::WriteAllText($sourcePath, ($source -replace $pattern, "`${1}$publicHex`${2}"), [Text.UTF8Encoding]::new($false))
    Write-Host "Saved the update signing key to $path (encrypted to this Windows account)" -ForegroundColor Green
    Write-Host "Wrote its public half, $publicHex, into src\update\signature.zig" -ForegroundColor Green
    Write-Host "Back it up with -CopyToClipboard, then upload it with -UploadToGitHub." -ForegroundColor Yellow
    return
}

$key = Get-UpdateSigningKey
if (-not $key) {
    Write-Host "ERROR: no update signing key is saved; make one with -Generate" -ForegroundColor Red
    exit 1
}

if ($CopyToClipboard) {
    Set-Clipboard -Value $key
    Write-Host "Copied the update signing key to the clipboard; clear it once it's stored." -ForegroundColor Green
}

if ($UploadToGitHub) {
    # gh won't guess between origin and the backup remote, so name origin's repo.
    if ((git -C $root remote get-url origin) -notmatch 'github\.com[:/]([^/]+/[^/]+?)(\.git)?$') {
        Write-Host "ERROR: origin isn't a GitHub repository" -ForegroundColor Red
        exit 1
    }
    $repo = $matches[1]
    # Piped in, so the key never appears on a command line.
    $key | gh secret set $script:SecretName --repo $repo
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: gh secret set failed" -ForegroundColor Red
        exit 1
    }
    Write-Host "Saved the update signing key as $repo's repository secret $($script:SecretName)" -ForegroundColor Green
}
