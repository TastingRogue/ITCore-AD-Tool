# ITCore - requirement checks shown at startup and by the installer.
# Each check returns: Name, Ok, Severity (Error blocks startup, Warning does not), Detail, Fix.

function New-ITCoreCheck {
    param([string]$Name, [bool]$Ok, [string]$Detail, [string]$Fix = '', [ValidateSet('Error', 'Warning')][string]$Severity = 'Error')
    [pscustomobject]@{ Name = $Name; Ok = $Ok; Severity = $Severity; Detail = $Detail; Fix = $Fix }
}

function Get-ITCoreRsatFix {
    $isServer = $false
    try { $isServer = ((Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).ProductType -ne 1) } catch { }
    if ($isServer) { return 'Run as administrator: Install-WindowsFeature RSAT-AD-PowerShell' }
    return 'Run as administrator: Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'
}

function Test-ITCoreRequirements {
    <#
    .SYNOPSIS
    Checks that this computer can run ITCore. Does not change anything.
    #>
    param([switch]$SkipConfig, [switch]$SkipDirectory)

    $checks = New-Object System.Collections.Generic.List[object]

    $psv = $PSVersionTable.PSVersion
    $checks.Add((New-ITCoreCheck 'PowerShell 5.1 or later' ($psv -ge [version]'5.1') "Found $psv" 'Install Windows Management Framework 5.1 or use Windows 10/11.'))

    $osv = [Environment]::OSVersion.Version
    $checks.Add((New-ITCoreCheck 'Windows 10 / Server 2016 or later' ($osv.Major -ge 10) "Found $osv" 'ITCore needs Windows 10 or later (fonts and WPF features).'))

    $apt = [Threading.Thread]::CurrentThread.GetApartmentState()
    $checks.Add((New-ITCoreCheck 'STA apartment (needed by WPF)' ($apt -eq 'STA') "Found $apt" 'Start with: powershell.exe -STA -File ITCore.ps1 (the shortcut made by Install-ITCore.ps1 does this).'))

    if (-not $SkipDirectory) {
        $hasAd = [bool](Get-Module -ListAvailable -Name ActiveDirectory)
        $checks.Add((New-ITCoreCheck 'ActiveDirectory PowerShell module (RSAT)' $hasAd $(if ($hasAd) { 'Installed' } else { 'Not found' }) (Get-ITCoreRsatFix)))
    }

    $fontOk = $false
    try {
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $fontOk = ((New-Object System.Drawing.Text.InstalledFontCollection).Families | Where-Object { $_.Name -eq 'Segoe MDL2 Assets' }).Count -gt 0
    }
    catch { }
    $checks.Add((New-ITCoreCheck 'Icon font "Segoe MDL2 Assets"' $fontOk $(if ($fontOk) { 'Installed' } else { 'Not found' }) 'Included in Windows 10/11. Without it the icons show as empty squares.' 'Warning'))

    if (-not $SkipDirectory) {
        $joined = $false
        try { $joined = [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).PartOfDomain } catch { }
        $checks.Add((New-ITCoreCheck 'Computer joined to a domain' $joined $(if ($joined) { 'Yes' } else { 'No' }) 'ITCore manages Active Directory; run it from a domain-joined computer or one with network access to a domain controller.' 'Warning'))
    }

    # Optional pieces, only checked when the organization turned them on.
    if ($Global:Config -and $Global:Config.integrations.office365.enabled -eq $true -and (Get-Command Test-ITCoreGraphInstalled -ErrorAction SilentlyContinue)) {
        $gOk = Test-ITCoreGraphInstalled
        $checks.Add((New-ITCoreCheck 'Microsoft Graph PowerShell (Microsoft 365)' $gOk $(if ($gOk) { 'Installed' } else { 'Not found' }) (Get-ITCoreGraphInstallHint) 'Warning'))
    }
    if (-not $SkipConfig) {
        try {
            $cfg = Import-ITCoreConfig
            $checks.Add((New-ITCoreCheck 'Configuration file' $true 'Valid'))
            $slack = $cfg.integrations.slack
            if ($slack.enabled -eq $true -and $slack.mode -ne 'scim' -and $slack.robotPath) {
                $robotOk = Test-Path -LiteralPath $slack.robotPath
                $checks.Add((New-ITCoreCheck 'Slack robot executable' $robotOk $(if ($robotOk) { $slack.robotPath } else { "Missing: $($slack.robotPath)" }) 'Set integrations.slack.mode to "scim" (recommended) or restore the robot folder.' 'Warning'))
            }
        }
        catch {
            $checks.Add((New-ITCoreCheck 'Configuration file' $false ($_.Exception.Message -split "`n")[0] 'Run Setup-ITCore.ps1.'))
        }
    }
    return $checks.ToArray()
}

function Format-ITCoreRequirements {
    param([Parameter(Mandatory)][object[]]$Checks, [switch]$OnlyProblems)
    $lines = foreach ($c in $Checks) {
        if ($OnlyProblems -and $c.Ok) { continue }
        $mark = if ($c.Ok) { '[ OK ]' } elseif ($c.Severity -eq 'Warning') { '[WARN]' } else { '[FAIL]' }
        $line = "$mark $($c.Name): $($c.Detail)"
        if (-not $c.Ok -and $c.Fix) { $line += "`n       -> $($c.Fix)" }
        $line
    }
    return ($lines -join "`n")
}
