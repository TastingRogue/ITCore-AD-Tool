<#
.SYNOPSIS
Installs, upgrades or removes ITCore for the current Windows user.

.DESCRIPTION
Copies the program files to -InstallPath (default %LOCALAPPDATA%\ITCore), creates a Start Menu shortcut
that starts ITCore with the right switches, and runs Setup-ITCore.ps1 when no configuration exists.
Upgrades replace the program folders (src, resources, docs) but never touch config\, infos\ or logs\.
No administrator rights are needed, except to install RSAT (the ActiveDirectory module) if it is missing.

.EXAMPLE
.\Install-ITCore.ps1

.EXAMPLE
.\Install-ITCore.ps1 -StartWithWindows
.EXAMPLE
.\Install-ITCore.ps1 -Silent                       # no questions: detects the domain, dry-run on, starts ITCore
.\Install-ITCore.ps1 -Silent -ConfigTemplate \\server\share\itcore.config.json -InstallRsat

.EXAMPLE
.\Install-ITCore.ps1 -Uninstall            # removes everything, including your configuration
.\Install-ITCore.ps1 -Uninstall -KeepData  # keeps config\, infos\ and logs\
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$InstallPath = (Join-Path $env:LOCALAPPDATA 'ITCore'),
    [switch]$NoShortcuts,
    [switch]$StartWithWindows,
    [switch]$SkipSetup,
    [switch]$Silent,            # never ask anything: unattended setup, dry-run on, then start ITCore
    [string]$ConfigTemplate,    # with -Silent: a ready-made itcore.config.json to copy (validated)
    [switch]$InstallRsat,       # install the ActiveDirectory module when missing (needs an elevated PowerShell)
    [switch]$NoLaunch,
    [switch]$Uninstall,
    [switch]$KeepData,
    [string]$StartMenuFolder = [Environment]::GetFolderPath('Programs'),
    [string]$StartupFolder = [Environment]::GetFolderPath('Startup')
)

$ErrorActionPreference = 'Stop'
$source = $PSScriptRoot
$shortcutName = 'ITCore.lnk'
$codeFolders = 'src', 'resources', 'docs', 'tools'
$dataFolders = 'config', 'infos', 'logs'

function New-ITCoreShortcut {
    param([string]$Path, [string]$Target)
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Path)
    $lnk.TargetPath = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
    $lnk.Arguments = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + (Join-Path $Target 'ITCore.ps1') + '"'
    $lnk.WorkingDirectory = $Target
    $lnk.IconLocation = (Join-Path $Target 'resources\itcore.ico')
    $lnk.Description = 'ITCore - Active Directory support tool'
    $lnk.Save()
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
}

# ---------------------------------------------------------------- uninstall
if ($Uninstall) {
    if (-not (Test-Path -LiteralPath (Join-Path $InstallPath 'ITCore.ps1'))) {
        throw "Nothing to uninstall: '$InstallPath' does not contain ITCore.ps1. No file was touched."
    }
    foreach ($dir in $StartMenuFolder, $StartupFolder) {
        $lnk = Join-Path $dir $shortcutName
        if (Test-Path -LiteralPath $lnk) { if ($PSCmdlet.ShouldProcess($lnk, 'Remove shortcut')) { Remove-Item -LiteralPath $lnk -Force } }
    }
    if ($KeepData) {
        Get-ChildItem -LiteralPath $InstallPath -Force | Where-Object { $dataFolders -notcontains $_.Name } |
            ForEach-Object { if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove')) { Remove-Item -LiteralPath $_.FullName -Recurse -Force } }
        Write-Host "ITCore removed. Kept: $($dataFolders -join ', ') in $InstallPath"
    }
    else {
        if ($PSCmdlet.ShouldProcess($InstallPath, 'Remove folder')) { Remove-Item -LiteralPath $InstallPath -Recurse -Force }
        Write-Host "ITCore removed from $InstallPath"
    }
    return
}

# ---------------------------------------------------------------- install / upgrade
if (-not (Test-Path -LiteralPath (Join-Path $source 'ITCore.ps1'))) { throw "Run this script from the ITCore package folder (ITCore.ps1 not found in $source)." }

# Requirement report (informational: installing is still allowed when something is missing)
$Global:ITCoreRoot = $source
. (Join-Path $source 'src\Core\Config.ps1')
. (Join-Path $source 'src\Core\Requirements.ps1')
$checks = Test-ITCoreRequirements -SkipConfig
Write-Host (Format-ITCoreRequirements -Checks $checks)
if ($checks | Where-Object { -not $_.Ok -and $_.Severity -eq 'Error' }) {
    Write-Host "`nSome requirements are missing. ITCore will not start until they are fixed (see the lines marked [FAIL])." -ForegroundColor Yellow
}

if ($InstallRsat -and ($checks | Where-Object { -not $_.Ok -and $_.Name -match 'ActiveDirectory|RSAT' })) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { Write-Host '-InstallRsat needs an elevated PowerShell (Run as administrator). RSAT was not installed.' -ForegroundColor Yellow }
    elseif ($PSCmdlet.ShouldProcess('RSAT ActiveDirectory', 'Install')) {
        try {
            if ((Get-CimInstance Win32_OperatingSystem).ProductType -eq 1) { Add-WindowsCapability -Online -Name 'Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0' | Out-Null }
            else { Install-WindowsFeature RSAT-AD-PowerShell | Out-Null }
            Write-Host 'RSAT installed.' -ForegroundColor Green
        }
        catch { Write-Host "RSAT could not be installed: $($_.Exception.Message)" -ForegroundColor Yellow }
    }
}
$sameFolder = ($source.TrimEnd('\') -ieq [IO.Path]::GetFullPath($InstallPath).TrimEnd('\'))
if (-not $sameFolder) {
    if ($PSCmdlet.ShouldProcess($InstallPath, 'Copy ITCore files')) {
        New-Item -ItemType Directory -Path $InstallPath -Force | Out-Null
        foreach ($f in $codeFolders) {
            $dst = Join-Path $InstallPath $f
            if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force }
        }
        foreach ($item in 'ITCore.ps1', 'Setup-ITCore.ps1', 'Install-ITCore.ps1', 'Demo.cmd', 'README.md') {
            if (Test-Path (Join-Path $source $item)) { Copy-Item -LiteralPath (Join-Path $source $item) -Destination $InstallPath -Force }
        }
        foreach ($f in $codeFolders) {
            if (Test-Path (Join-Path $source $f)) { Copy-Item -LiteralPath (Join-Path $source $f) -Destination $InstallPath -Recurse -Force }
        }
        New-Item -ItemType Directory -Path (Join-Path $InstallPath 'config') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $source 'config\itcore.config.example.json') -Destination (Join-Path $InstallPath 'config') -Force
        if (Test-Path (Join-Path $source 'config\integrations')) { Copy-Item -LiteralPath (Join-Path $source 'config\integrations') -Destination (Join-Path $InstallPath 'config') -Recurse -Force }
        # files from a downloaded zip carry the "from the internet" mark
        Get-ChildItem -LiteralPath $InstallPath -Recurse -File -Include *.ps1, *.psm1, *.xaml, *.cs | Unblock-File
    }
}

if (-not $NoShortcuts) {
    if ($PSCmdlet.ShouldProcess((Join-Path $StartMenuFolder $shortcutName), 'Create shortcut')) {
        New-Item -ItemType Directory -Path $StartMenuFolder -Force | Out-Null
        New-ITCoreShortcut -Path (Join-Path $StartMenuFolder $shortcutName) -Target $InstallPath
    }
    if ($StartWithWindows -and $PSCmdlet.ShouldProcess((Join-Path $StartupFolder $shortcutName), 'Create startup shortcut')) {
        New-Item -ItemType Directory -Path $StartupFolder -Force | Out-Null
        New-ITCoreShortcut -Path (Join-Path $StartupFolder $shortcutName) -Target $InstallPath
    }
}

$configPath = Join-Path $InstallPath 'config\itcore.config.json'
if (-not (Test-Path -LiteralPath $configPath) -and -not $SkipSetup -and -not $WhatIfPreference) {
    $setup = Join-Path $InstallPath 'Setup-ITCore.ps1'
    if ($Silent) {
        if ($ConfigTemplate) { & $setup -Unattended -ConfigTemplate $ConfigTemplate } else { & $setup -Unattended }
    }
    elseif ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
        Write-Host "`nNo configuration found. Starting the setup..." -ForegroundColor Cyan
        & $setup
    }
}
Write-Host "`nITCore installed in $InstallPath" -ForegroundColor Green
Write-Host 'Tip: set "safety": { "dryRun": true } in config\itcore.config.json for a first test without changing Active Directory.'
if ($Silent -and -not $NoLaunch -and -not $WhatIfPreference -and (Test-Path -LiteralPath $configPath)) {
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -WorkingDirectory $InstallPath `
        -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', ('"' + (Join-Path $InstallPath 'ITCore.ps1') + '"')
}
