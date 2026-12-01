# ITCore - reports without the window: save a report to a CSV file, optionally mail it, and schedule that to run by itself.
# Used by tools\Run-Report.ps1. Needs src\Reports\Reports.ps1 and src\Core\Logging.ps1 loaded first.
function Invoke-ITCoreScheduledReport {
    <#
    .SYNOPSIS
    Runs one report and saves it as itcore-<report>-yyyyMMdd-HHmm.csv in -OutDir. Files of the same report older than -KeepDays are deleted.
    .DESCRIPTION
    With -SmtpServer, -From and -To the file is also mailed as an attachment (-SkipEmpty mails only when there are rows).
    The Reports tab cap does not apply here. Domain account activity still limits the event query.
    #>
    param(
        [Parameter(Mandatory)][string]$Id,
        [int]$Days = 0,
        [Parameter(Mandatory)][string]$OutDir,
        [ValidateRange(1, 3650)][int]$KeepDays = 30,
        [string]$SmtpServer = '', [int]$Port = 25, [switch]$UseSsl,
        [string]$From = '', [string[]]$To = @(), [switch]$SkipEmpty
    )
    $def = Get-ITCoreReportCatalog | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $def) { throw "Unknown report '$Id'. Use -List to see the available reports." }
    if ($def.ParamLabel) {
        if ($Days -le 0) { $Days = [int]$def.Default }
        if ($Days -gt $def.Max) { throw "Days must be between 1 and $($def.Max) for this report." }
    }
    if ($SmtpServer -and (-not $From -or $To.Count -eq 0)) { throw 'To send the report by e-mail give -SmtpServer, -From and -To.' }
    $rows = @(Invoke-ITCoreReport -Id $Id -Days $Days -MaxRows 0)
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
    $path = Join-Path $OutDir ('itcore-{0}-{1}.csv' -f $Id, (Get-Date -Format 'yyyyMMdd-HHmm'))
    Export-ITCoreReport -Data $rows -Path $path
    Get-ChildItem -LiteralPath $OutDir -Filter "itcore-$Id-*.csv" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$KeepDays) } | Remove-Item -Force -ErrorAction SilentlyContinue
    $mailed = $false
    if ($SmtpServer -and -not ($SkipEmpty -and $rows.Count -eq 0)) {
        $mail = @{
            SmtpServer = $SmtpServer; Port = $Port; From = $From; To = $To; UseSsl = [bool]$UseSsl
            Subject = ('ITCore report: {0} ({1} rows)' -f $Id, $rows.Count)
            Body = ('The report "{0}" has {1} rows. The CSV file is attached.' -f $Id, $rows.Count)
        }
        if ($rows.Count -gt 0) { $mail['Attachments'] = $path }
        Send-MailMessage @mail
        $mailed = $true
    }
    Write-ITCoreLog -Level AUDIT -Message "Scheduled report : $Id : $($rows.Count) rows : $(Split-Path $path -Leaf)$(if ($mailed) { ' : mailed' })"
    [pscustomobject]@{ Report = $Id; Rows = $rows.Count; Path = $path; Mailed = $mailed }
}
function Get-ITCoreReportTaskCommand {
    <#
    .SYNOPSIS
    The program and arguments a Windows scheduled task runs to produce a report: powershell.exe running tools\Run-Report.ps1.
    #>
    param(
        [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Id, [int]$Days = 0, [Parameter(Mandatory)][string]$OutDir,
        [string]$SmtpServer = '', [string]$From = '', [string[]]$To = @(), [int]$Port = 25, [switch]$UseSsl, [switch]$SkipEmpty
    )
    # values go inside double quotes in a command line: a quote inside them would break out
    foreach ($v in $Root, $Id, $OutDir, $SmtpServer, $From, ($To -join ',')) {
        if ($v -match '["`$]') { throw "The value '$v' has a character that is not allowed in a scheduled task (quote, backtick or dollar)." }
    }
    $script = Join-Path $Root 'tools\Run-Report.ps1'
    $a = New-Object System.Collections.Generic.List[string]
    foreach ($x in '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $script), '-Report', $Id) { $a.Add($x) }
    if ($Days -gt 0) { $a.Add('-Days'); $a.Add([string]$Days) }
    $a.Add('-OutDir'); $a.Add(('"{0}"' -f $OutDir))
    if ($SmtpServer) {
        $a.Add('-SmtpServer'); $a.Add(('"{0}"' -f $SmtpServer)); $a.Add('-Port'); $a.Add([string]$Port)
        $a.Add('-From'); $a.Add(('"{0}"' -f $From)); $a.Add('-To'); $a.Add(('"{0}"' -f ($To -join '","')))
        if ($UseSsl) { $a.Add('-UseSsl') }
        if ($SkipEmpty) { $a.Add('-SkipEmpty') }
    }
    [pscustomobject]@{ Execute = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'); Arguments = ($a -join ' ') }
}
function Register-ITCoreReportTask {
    <#
    .SYNOPSIS
    Creates (or replaces) a Windows scheduled task that runs a report every day or every week. It runs as the current user, only while
    that user is signed in, so no password is stored anywhere.
    #>
    param(
        [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Id, [int]$Days = 0, [Parameter(Mandatory)][string]$OutDir,
        [ValidatePattern('^\d{1,2}:\d{2}$')][string]$At = '07:00', [ValidateSet('Daily', 'Weekly')][string]$Frequency = 'Daily',
        [ValidateSet('Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday')][string]$DayOfWeek = 'Monday',
        [string]$SmtpServer = '', [int]$Port = 25, [switch]$UseSsl, [string]$From = '', [string[]]$To = @(), [switch]$SkipEmpty
    )
    $cmd = Get-ITCoreReportTaskCommand -Root $Root -Id $Id -Days $Days -OutDir $OutDir -SmtpServer $SmtpServer -Port $Port -UseSsl:$UseSsl -From $From -To $To -SkipEmpty:$SkipEmpty
    $time = [datetime]::ParseExact($At, 'H:mm', $null)
    $trigger = if ($Frequency -eq 'Weekly') { New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $time } else { New-ScheduledTaskTrigger -Daily -At $time }
    $action = New-ScheduledTaskAction -Execute $cmd.Execute -Argument $cmd.Arguments -WorkingDirectory $Root
    $name = "ITCore report $Id"
    Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Description "ITCore: saves the report '$Id' as CSV" -Force | Out-Null
    Write-ITCoreLog -Level AUDIT -Message "Scheduled task created : $name : $Frequency at $At"
    return $name
}
