# ITCore - file logging. Dot-source after setting $Global:ITCoreRoot.
# Logs never include passwords or API keys: callers pass only action names and targets.

function Get-ITCoreLogPath {
    $dir = Join-Path $Global:ITCoreRoot 'logs'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force -WhatIf:$false | Out-Null }
    return (Join-Path $dir ("itcore-{0}.log" -f (Get-Date -Format 'yyyyMMdd')))
}

function Write-ITCoreLog {
    <#
    .SYNOPSIS
    Appends one line to today's log file. Never throws: logging must not break an AD operation.
    #>
    param(
        [ValidateSet('INFO', 'AUDIT', 'DRYRUN', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [Parameter(Mandatory)][string]$Message
    )
    try {
        $admin = if ($Global:Admin_User_Name) { $Global:Admin_User_Name } else { $env:USERNAME }
        $line = "{0} [{1}] ({2}) {3}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $admin, ($Message -replace '[\r\n]+', ' ')
        if ($Global:ITCoreDemo) {
            $Global:ITCoreDemoLog.Enqueue($line)
            while ($Global:ITCoreDemoLog.Count -gt 1000) {
                $discard = ''
                [void]$Global:ITCoreDemoLog.TryDequeue([ref]$discard)
            }
            return
        }
        Add-Content -LiteralPath (Get-ITCoreLogPath) -Value $line -Encoding UTF8 -WhatIf:$false
    }
    catch { }
}

function Remove-ITCoreOldLogs {
    param([int]$KeepDays = 30)
    try {
        $dir = Join-Path $Global:ITCoreRoot 'logs'
        if (Test-Path -LiteralPath $dir) {
            Get-ChildItem -LiteralPath $dir -Filter 'itcore-*.log' |
                Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$KeepDays) } |
                Remove-Item -Force -ErrorAction SilentlyContinue -WhatIf:$false
        }
    }
    catch { }
}

