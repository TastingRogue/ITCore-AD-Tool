<#
.SYNOPSIS
Takes a picture of every view (tab, login, about) in light and dark themes and at two window widths.
.DESCRIPTION
Uses tools\Render-Xaml.ps1, so no Active Directory is needed. Pictures go to the img folder
(default: <project>\img) named <view>-<theme>-<size>.png. Size "full" is 1060 wide with every
section expanded; size "min" is the smallest window the program allows (900 wide).
.EXAMPLE
.\tools\Capture-Screens.ps1
.\tools\Capture-Screens.ps1 -Theme dark -Size min
#>
[CmdletBinding()]
param(
    [string]$OutDir = (Join-Path (Split-Path $PSScriptRoot -Parent) 'img'),
    [ValidateSet('light', 'dark', 'both')][string]$Theme = 'both',
    [ValidateSet('full', 'min', 'both')][string]$Size = 'both'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$render = Join-Path $PSScriptRoot 'Render-Xaml.ps1'
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$tabs = 'search', 'users', 'computers', 'onboarding', 'offboarding', 'office365', 'reports', 'bulk', 'log', 'lists'
$themes = if ($Theme -eq 'both') { 'light', 'dark' } else { @($Theme) }
$sizes = if ($Size -eq 'both') { 'full', 'min' } else { @($Size) }
$dims = @{ full = @{ W = 1060; H = 1500 }; min = @{ W = 900; H = 640 } }
$jobs = New-Object System.Collections.Generic.List[object]
foreach ($th in $themes) {
    foreach ($sz in $sizes) {
        for ($i = 0; $i -lt $tabs.Count; $i++) {
            $jobs.Add(@{ Xaml = 'resources\MainWindow.xaml'; Name = "$($tabs[$i])-$th-$sz"; Theme = $th; Tab = $i; W = $dims[$sz].W; H = $dims[$sz].H })
        }
    }
    foreach ($w in 'Login', 'About') {
        $jobs.Add(@{ Xaml = "resources\$w.xaml"; Name = "$($w.ToLower())-$th"; Theme = $th; Tab = 0; W = 0; H = 0 })
    }
}
$done = 0
foreach ($j in $jobs) {
    $out = Join-Path $OutDir ($j.Name + '.png')
    $args2 = @('-STA', '-NoProfile', '-File', $render, '-Xaml', (Join-Path $root $j.Xaml), '-Out', $out, '-Theme', $j.Theme, '-Tab', $j.Tab, '-ExpandAll')
    if ($j.W -gt 0) { $args2 += @('-W', $j.W, '-H', $j.H) }
    & powershell.exe @args2 *> $null
    if (Test-Path -LiteralPath $out) { $done++ } else { Write-Warning "No picture for $($j.Name)" }
}
Write-Host "$done of $($jobs.Count) pictures saved in $OutDir"
