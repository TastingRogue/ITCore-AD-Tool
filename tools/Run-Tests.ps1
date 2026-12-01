<#
.SYNOPSIS
Runs every automatic check of the project: Pester tests, file encoding and the Spanish translation. Exit code 1 if any fails.
.DESCRIPTION
The tests need no Active Directory. They run in a single-threaded apartment (STA) because some of them build WPF windows;
this script starts itself in STA mode when needed. The same script runs in the continuous integration workflow.
.EXAMPLE
.\tools\Run-Tests.ps1
.\tools\Run-Tests.ps1 -Path .\tests\Reports.Tests.ps1
#>
param([string]$Path)
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $argList = @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    if ($Path) { $argList += @('-Path', $Path) }
    & powershell.exe @argList
    exit $LASTEXITCODE
}
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
Import-Module Pester -MinimumVersion 5.0 -ErrorAction Stop
$failed = $false

Write-Host '== Pester' -ForegroundColor Cyan
$config = New-PesterConfiguration
$config.Run.Path = if ($Path) { $Path } else { Join-Path $root 'tests' }
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Minimal'
$r = Invoke-Pester -Configuration $config
Write-Host ("Passed={0} Failed={1} Skipped={2}" -f $r.PassedCount, $r.FailedCount, $r.SkippedCount)
if ($r.FailedCount -gt 0 -or $r.Result -ne 'Passed') { $failed = $true }

if (-not $Path) {
    Write-Host '== Encoding' -ForegroundColor Cyan
    $enc = @(& (Join-Path $PSScriptRoot 'Test-Encoding.ps1'))
    if ($enc.Count -gt 0) { $failed = $true }

    Write-Host '== Translation (es)' -ForegroundColor Cyan
    $tr = & (Join-Path $PSScriptRoot 'Extract-Strings.ps1') -Check es
    $tr | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -eq 1) { $failed = $true }
}
if ($failed) { Write-Host 'FAILED' -ForegroundColor Red; exit 1 }
Write-Host 'All checks passed.' -ForegroundColor Green
exit 0
