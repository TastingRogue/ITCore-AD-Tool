<#
.SYNOPSIS
Runs an ITCore report without the window, saves it as CSV and can mail it or schedule it.
.DESCRIPTION
Uses the signed-in Windows user's rights, so the account needs read access to Active Directory (any domain user has it).
Nothing is changed in the directory. The Reports tab cap does not apply, except for domain account activity.
.EXAMPLE
.\tools\Run-Report.ps1 -List
.\tools\Run-Report.ps1 -Report inactive-users -Days 90 -OutDir D:\Reports
.\tools\Run-Report.ps1 -Report locked-accounts -SmtpServer smtp.corp.example.com -From itcore@corp.example.com -To it@corp.example.com -SkipEmpty
.\tools\Run-Report.ps1 -Report privileged-members -Register -Frequency Weekly -DayOfWeek Monday -At 07:30 -OutDir D:\Reports
.\tools\Run-Report.ps1 -Report privileged-members -Unregister
#>
[CmdletBinding()]
param(
    [string]$Report,
    [int]$Days = 0,
    [string]$OutDir,
    [int]$KeepDays = 30,
    [string]$SmtpServer = '', [int]$Port = 25, [switch]$UseSsl, [string]$From = '', [string[]]$To = @(), [switch]$SkipEmpty,
    [switch]$List,
    [switch]$Register, [switch]$Unregister,
    [string]$At = '07:00', [ValidateSet('Daily', 'Weekly')][string]$Frequency = 'Daily', [string]$DayOfWeek = 'Monday'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$Global:ITCoreRoot = $root
. (Join-Path $root 'src\Core\Logging.ps1')
. (Join-Path $root 'src\Core\Config.ps1')
. (Join-Path $root 'src\Core\Auth.ps1')
. (Join-Path $root 'src\AD\Actions.ps1')
. (Join-Path $root 'src\Reports\Reports.ps1')
. (Join-Path $root 'src\Reports\Scheduled.ps1')
$To = @($To | ForEach-Object { $_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if (-not $OutDir) { $OutDir = Join-Path $root 'exports' }
try {
    if ($List) {
        Get-ITCoreReportCatalog | ForEach-Object {
            '{0,-24} {1}{2}' -f $_.Id, $_.Description, $(if ($_.ParamLabel) { "  [-Days, default $($_.Default), max $($_.Max)]" } else { '' })
        }
        return
    }
    if (-not $Report) { throw 'Give -Report <id>. Use -List to see them.' }
    if ($Unregister) {
        Unregister-ScheduledTask -TaskName "ITCore report $Report" -Confirm:$false
        Write-Host "Scheduled task 'ITCore report $Report' removed."
        return
    }
    if ($Register) {
        $name = Register-ITCoreReportTask -Root $root -Id $Report -Days $Days -OutDir $OutDir -At $At -Frequency $Frequency -DayOfWeek $DayOfWeek `
            -SmtpServer $SmtpServer -Port $Port -UseSsl:$UseSsl -From $From -To $To -SkipEmpty:$SkipEmpty
        Write-Host "Scheduled task '$name' created ($Frequency at $At). It runs as $env:USERDOMAIN\$env:USERNAME while that user is signed in."
        return
    }
    $Global:Config = Import-ITCoreConfig
    Import-Module ActiveDirectory -ErrorAction Stop
    $r = Invoke-ITCoreScheduledReport -Id $Report -Days $Days -OutDir $OutDir -KeepDays $KeepDays -SmtpServer $SmtpServer -Port $Port -UseSsl:$UseSsl -From $From -To $To -SkipEmpty:$SkipEmpty
    Write-Host ("{0}: {1} rows saved to {2}{3}" -f $r.Report, $r.Rows, $r.Path, $(if ($r.Mailed) { ' and mailed' } else { '' }))
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    try { Write-ITCoreLog -Level ERROR -Message "Run-Report failed : $($_.Exception.Message)" } catch { }
    exit 1
}
