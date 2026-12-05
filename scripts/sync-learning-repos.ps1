[CmdletBinding()]
param(
    [string]$Destination = ".archives"
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $repositoryRoot "resources\archive-manifest.tsv"
$archiveRoot = [System.IO.Path]::GetFullPath((Join-Path $repositoryRoot $Destination))

if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "Manifest not found: $manifestPath"
}

if (-not (Test-Path -LiteralPath $archiveRoot)) {
    New-Item -ItemType Directory -Path $archiveRoot | Out-Null
}

$archiveRoot = (Resolve-Path -LiteralPath $archiveRoot).Path
$entries = Import-Csv -LiteralPath $manifestPath -Delimiter "`t"

foreach ($entry in $entries) {
    if ($entry.archive -ne "clone") {
        Write-Host "[skip] $($entry.repository) ($($entry.archive))"
        continue
    }

    if ($entry.name -notmatch '^[a-z0-9][a-z0-9-]*$') {
        throw "Unsafe archive name in manifest: $($entry.name)"
    }

    $target = [System.IO.Path]::GetFullPath((Join-Path $archiveRoot $entry.name))
    if (-not $target.StartsWith($archiveRoot + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Target escapes archive root: $target"
    }

    $gitDir = Join-Path $target ".git"
    if (Test-Path -LiteralPath $gitDir) {
        Write-Host "[update] $($entry.repository)"
        git -C $target fetch --depth 1 origin $entry.branch
        if ($LASTEXITCODE -ne 0) { throw "Fetch failed: $($entry.repository)" }
        git -C $target checkout --detach FETCH_HEAD
        if ($LASTEXITCODE -ne 0) { throw "Checkout failed: $($entry.repository)" }
    }
    elseif (Test-Path -LiteralPath $target) {
        throw "Target exists but is not a Git repository: $target"
    }
    else {
        Write-Host "[clone] $($entry.repository)"
        git clone --depth 1 --single-branch --branch $entry.branch $entry.url $target
        if ($LASTEXITCODE -ne 0) { throw "Clone failed: $($entry.repository)" }
    }
}

Write-Host "Archive ready: $archiveRoot"
