<#
.SYNOPSIS
Runs every smoke scenario (tests\smoke\*.ps1) on the real window with a fake Active Directory and prints their results.
.DESCRIPTION
The scenarios that save the configuration (lists) run on a temporary copy, never on tests\smoke\smoke.config.json.
Each scenario writes lines like "user found: account=jane"; read them to see what the program did. Nothing is judged automatically.
.EXAMPLE
.\tools\Run-Smoke.ps1
.\tools\Run-Smoke.ps1 -Only lookup, reports
#>
param([string[]]$Only)
$root = Split-Path $PSScriptRoot -Parent
$smoke = Join-Path $PSScriptRoot 'Smoke-Test.ps1'
$results = Join-Path $env:TEMP 'smoke.txt'
$scenarios = Get-ChildItem -LiteralPath (Join-Path $root 'tests\smoke') -Filter '*.ps1' | Where-Object { $_.Name -ne 'Stubs.ps1' } | Sort-Object Name
if ($Only) { $scenarios = $scenarios | Where-Object { $Only -contains $_.BaseName } }
foreach ($s in $scenarios) {
    Remove-Item -LiteralPath $results -ErrorAction SilentlyContinue
    $args2 = @{ Scenario = $s.FullName }
    $copyDir = $null
    if ($s.BaseName -eq 'lists') {
        $copyDir = Join-Path $env:TEMP ('itcore-smoke-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $copyDir | Out-Null
        Copy-Item (Join-Path $root 'tests\smoke\smoke.config.json') (Join-Path $copyDir 'itcore.config.json')
        $args2['ConfigPath'] = Join-Path $copyDir 'itcore.config.json'
    }
    elseif ($s.BaseName -eq 'spanish') { $args2['ConfigPath'] = Join-Path $root 'tests\smoke\smoke.es.config.json' }
    elseif ($s.BaseName -eq 'demo') { $args2['Demo'] = $true }
    Write-Host "== $($s.BaseName)" -ForegroundColor Cyan
    & $smoke @args2 *> $null
    if (Test-Path -LiteralPath $results) { Get-Content -LiteralPath $results -Encoding UTF8 } else { Write-Host '  (no output: the scenario failed to run)' -ForegroundColor Red }
    if ($copyDir) { Remove-Item -LiteralPath $copyDir -Recurse -Force -ErrorAction SilentlyContinue }
}
