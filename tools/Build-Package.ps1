<#
.SYNOPSIS
Builds dist\ITCore-<version>.zip and a SHA-256 checksum file, ready to hand to another organization.

.DESCRIPTION
Includes only code, resources, docs and the example configuration. Never includes
config\itcore.config.json, infos\ (credentials, secrets, roles), logs\, tests, tools, .git or binaries
from the old Slack robot. The staged files are scanned for secret-like text
and the build fails if any is found.

.EXAMPLE
.\tools\Build-Package.ps1
#>
[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path (Split-Path $PSScriptRoot -Parent) 'dist')
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'src\Core\Version.ps1')
$version = $Global:ITCoreVersion.ToString()

$include = @(
    'ITCore.ps1', 'Setup-ITCore.ps1', 'Install-ITCore.ps1', 'Install.cmd', 'Demo.cmd', 'README.md',
    'src', 'resources', 'docs',
    'config\itcore.config.example.json', 'config\integrations',
    'tools\Run-Report.ps1', 'tools\Test-Setup.ps1'
)

$stage = Join-Path ([IO.Path]::GetTempPath()) ("itcore-pkg-" + [guid]::NewGuid())
$pkgRoot = Join-Path $stage "ITCore-$version"
New-Item -ItemType Directory -Path $pkgRoot -Force | Out-Null

try {
    foreach ($item in $include) {
        $src = Join-Path $root $item
        if (-not (Test-Path -LiteralPath $src)) { throw "Missing item for the package: $item" }
        $dst = Join-Path $pkgRoot $item
        New-Item -ItemType Directory -Path (Split-Path $dst -Parent) -Force | Out-Null
        Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
    }

    # Safety net: refuse to ship anything that looks like a secret.
    $patterns = @{
        'Slack token'       = 'xox[abeprs]-[0-9A-Za-z-]{10,}'
        'Private key block' = '-----BEGIN [A-Z ]*PRIVATE KEY-----'
        'Bearer token'      = 'Bearer\s+[A-Za-z0-9\-_\.]{30,}'
    }
    $problems = @()
    Get-ChildItem -LiteralPath $pkgRoot -Recurse -File |
        Where-Object { $_.Extension -in '.ps1', '.psm1', '.json', '.xaml', '.md', '.cs', '.txt', '.config' } |
        ForEach-Object {
            $text = [IO.File]::ReadAllText($_.FullName)
            foreach ($k in $patterns.Keys) { if ($text -match $patterns[$k]) { $problems += "$k in $($_.FullName.Substring($pkgRoot.Length + 1))" } }
        }
    $forbidden = Get-ChildItem -LiteralPath $pkgRoot -Recurse -Force |
        Where-Object { $_.Name -in 'infos', 'logs', '.git', 'itcore.config.json' -or $_.Extension -in '.secret', '.password', '.role' }
    foreach ($f in $forbidden) { $problems += "forbidden item: $($f.FullName.Substring($pkgRoot.Length + 1))" }
    if ($problems.Count) { throw ("Package refused:`n - " + ($problems -join "`n - ")) }

    if (-not (Test-Path $OutputPath)) { New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null }
    $zip = Join-Path $OutputPath "ITCore-$version.zip"
    if (Test-Path $zip) { Remove-Item $zip -Force }
    Compress-Archive -Path $pkgRoot -DestinationPath $zip -CompressionLevel Optimal

    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $(Split-Path $zip -Leaf)" | Set-Content -LiteralPath "$zip.sha256" -Encoding Ascii

    [pscustomobject]@{ Package = $zip; SizeMB = [math]::Round((Get-Item $zip).Length / 1MB, 2); Sha256 = $hash }
}
finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
}
