# ITCore - reads the audit log files back (logs\itcore-yyyyMMdd.log) so the Activity log tab can show them.
# Line format written by Write-ITCoreLog:  2026-03-01 14:22:05 [AUDIT] (admin) message
$Global:ITCoreLogLevelGroups = @{
    all      = @()
    actions  = @('AUDIT', 'DRYRUN')
    problems = @('WARN', 'ERROR')
}
function ConvertFrom-ITCoreLogLine {
    <#
    .SYNOPSIS
    One log line as an object, or $null when the line is not in the log format (for example a stray blank line).
    #>
    param([string]$Line)
    if ($Line -notmatch '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) \[([A-Z]+)\] \(([^)]*)\) (.*)$') { return $null }
    [pscustomobject]@{ Time = $Matches[1]; Level = $Matches[2]; Admin = $Matches[3]; Message = $Matches[4] }
}
function Get-ITCoreLogEntries {
    <#
    .SYNOPSIS
    Log entries of the last -Days days (1 = today only), newest first.
    .DESCRIPTION
    -Group is all, actions (AUDIT and DRYRUN) or problems (WARN and ERROR). -Filter keeps lines that contain the text anywhere
    (plain text, no wildcards). At most -Max entries are returned, so a very busy log cannot freeze the window.
    #>
    param(
        [ValidateRange(1, 365)][int]$Days = 7,
        [ValidateSet('all', 'actions', 'problems')][string]$Group = 'all',
        [string]$Filter = '',
        [ValidateRange(1, 100000)][int]$Max = 5000
    )
    $dir = Join-Path $Global:ITCoreRoot 'logs'
    $first = (Get-Date).Date.AddDays(-($Days - 1))
    $levels = $Global:ITCoreLogLevelGroups[$Group]
    $q = $Filter.Trim()
    $sources = if ($Global:ITCoreDemo) { 'Demo' }
    elseif (Test-Path -LiteralPath $dir) {
        Get-ChildItem -LiteralPath $dir -Filter 'itcore-*.log' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^itcore-(\d{8})\.log$' -and ([datetime]::ParseExact($Matches[1], 'yyyyMMdd', $null)) -ge $first } |
            Sort-Object Name -Descending
    }
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($source in $sources) {
        $lines = if ($Global:ITCoreDemo) { $Global:ITCoreDemoLog.ToArray() }
        else { Get-Content -LiteralPath $source.FullName -Encoding UTF8 -ErrorAction SilentlyContinue }
        $lines = @($lines)
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            $e = ConvertFrom-ITCoreLogLine -Line $lines[$i]
            if (-not $e) { continue }
            if ($levels.Count -gt 0 -and $levels -notcontains $e.Level) { continue }
            if ($q -and ($lines[$i].IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -lt 0)) { continue }
            $result.Add($e)
            if ($result.Count -ge $Max) { return $result.ToArray() }
        }
    }
    return $result.ToArray()
}
