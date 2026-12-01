<#
.SYNOPSIS
Runs the real ITCore.ps1 (windows, XAML, handlers) with fake Active Directory cmdlets and executes a scenario script.

.DESCRIPTION
The main script is copied without its message loop. The standard scenarios skip the AD checks and use
tests\smoke\Stubs.ps1. With -Demo the normal demo startup and its built-in directory are used. The scenario
writes its findings to $env:TEMP\smoke.txt (one line per fact); this tool prints them.
Nothing in Active Directory or on the network is touched. Windows are created off-screen.

.EXAMPLE
.\tools\Smoke-Test.ps1 -Scenario .\tests\smoke\onboarding.ps1
#>
param(
    [Parameter(Mandatory)][string]$Scenario,
    [string]$ConfigPath,   # default: tests\smoke\smoke.config.json (a neutral, valid configuration)
    [int]$TimeoutSec = 90,
    [switch]$Demo
)
$root = Split-Path $PSScriptRoot -Parent
$src = [IO.File]::ReadAllText((Join-Path $root 'ITCore.ps1'))

if (-not $Demo) {
    $m = [regex]::Match($src, '(?s)If \(test-path "C:\\Windows\\System32\\WindowsPowerShell\\v1\.0\\Modules\\ActiveDirectory"\)\s*\{.*?\r?\n\}\r?\nElse\s*\{.*?exit\s*\r?\n\}')
    if (-not $m.Success) { throw 'Could not find the Active Directory check in ITCore.ps1 (the smoke tool needs updating).' }
    $src = $src.Remove($m.Index, $m.Length).Insert($m.Index, '# AD check removed for smoke test')
    if (-not $src.Contains('if ($Global:StartupFailures.Count -gt 0) {')) { throw 'Could not find the requirements gate in ITCore.ps1.' }
    $src = $src.Replace('if ($Global:StartupFailures.Count -gt 0) {', 'if ($false) {')
}
$cut = $src.IndexOf('# Start the application message loop')
if ($cut -lt 0) { throw 'Could not find the end of the script.' }
$src = $src.Substring(0, $cut)

$stubs = if (-not $Demo) { [IO.File]::ReadAllText((Join-Path $root 'tests\smoke\Stubs.ps1')) }
$scenarioText = [IO.File]::ReadAllText((Resolve-Path $Scenario).Path)
$file = Join-Path $root '_smoke.ps1'
[IO.File]::WriteAllText($file, $src + "`r`n" + $stubs + "`r`n" + '$out = @()' + "`r`n" + $scenarioText + "`r`n" + '$out | Set-Content "$env:TEMP\smoke.txt"' + "`r`n" + '$Main_Tool_Icon.Visible = $false' + "`r`nexit 0`r`n", (New-Object System.Text.UTF8Encoding($true)))

$result = Join-Path $env:TEMP 'smoke.txt'; $err = Join-Path $env:TEMP 'smoke_err.txt'
Remove-Item $result, $err -ErrorAction SilentlyContinue
if (-not $ConfigPath) { $ConfigPath = Join-Path $root 'tests\smoke\smoke.config.json' }
$previousConfig = $env:ITCORE_CONFIG
$env:ITCORE_CONFIG = if ($Demo) { "$ConfigPath.missing" } else { (Resolve-Path $ConfigPath).Path }
$launch = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $file + '"'))
if ($Demo) { $launch += '-Demo' }
try {
    $p = Start-Process powershell -ArgumentList $launch -RedirectStandardError $err -PassThru -WindowStyle Hidden -WorkingDirectory $root
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { $p.Kill(); Write-Warning 'The scenario timed out and was stopped.' }
}
finally {
    Remove-Item $file -Force -ErrorAction SilentlyContinue
    $env:ITCORE_CONFIG = $previousConfig
}

if ((Test-Path $err) -and (Get-Item $err).Length -gt 0) { Write-Host '--- errors:'; Get-Content $err -TotalCount 15 }
if (Test-Path $result) { Get-Content $result } else { Write-Warning 'The scenario produced no result file.' }
