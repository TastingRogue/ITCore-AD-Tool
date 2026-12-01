#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    $script:Logs = Join-Path $Global:ITCoreRoot 'logs'
    New-Item -ItemType Directory -Path $script:Logs -Force | Out-Null
    . (Join-Path $script:Root 'src\Core\Logging.ps1')
    . (Join-Path $script:Root 'src\Core\LogViewer.ps1')
    function script:New-Log([int]$daysAgo, [string[]]$lines) {
        $name = 'itcore-{0}.log' -f (Get-Date).Date.AddDays(-$daysAgo).ToString('yyyyMMdd')
        $lines | Set-Content -LiteralPath (Join-Path $script:Logs $name) -Encoding UTF8
    }
    New-Log 0 @(
        '2026-03-10 09:00:00 [INFO] (ana) Tool started',
        '2026-03-10 09:05:10 [AUDIT] (ana) Disable user : jane.doe : OK',
        '',
        'garbage line',
        '2026-03-10 09:06:00 [WARN] (ana) Slack: 2 matches for jane@x.org',
        '2026-03-10 09:07:30 [ERROR] (bob) Unlock : bob.x : Access denied'
    )
    New-Log 3 @('2026-03-07 16:00:00 [AUDIT] (bob) Enable user : old.user : OK', '2026-03-07 16:01:00 [DRYRUN] (bob) Would delete : x')
    New-Log 40 @('2026-01-29 10:00:00 [AUDIT] (bob) Ancient entry')
}
AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }
Describe 'Log line parser' {
    It 'reads a line written by Write-ITCoreLog' {
        $e = ConvertFrom-ITCoreLogLine '2026-03-10 09:05:10 [AUDIT] (ana) Disable user : jane.doe : OK'
        $e.Time | Should -Be '2026-03-10 09:05:10'
        $e.Level | Should -Be 'AUDIT'
        $e.Admin | Should -Be 'ana'
        $e.Message | Should -Be 'Disable user : jane.doe : OK'
    }
    It 'returns nothing for lines that are not log entries' {
        ConvertFrom-ITCoreLogLine '' | Should -BeNullOrEmpty
        ConvertFrom-ITCoreLogLine 'garbage' | Should -BeNullOrEmpty
    }
    It 'round-trips what Write-ITCoreLog writes' {
        $Global:Admin_User_Name = 'carol'
        Write-ITCoreLog -Level AUDIT -Message 'Reset password : zed : OK'
        $e = @(Get-ITCoreLogEntries -Days 1 -Filter 'zed') | Select-Object -First 1
        $e.Admin | Should -Be 'carol'
        $e.Level | Should -Be 'AUDIT'
        $e.Message | Should -Be 'Reset password : zed : OK'
    }
}
Describe 'Get-ITCoreLogEntries' {
    It 'returns only today with -Days 1, newest first' {
        $r = @(Get-ITCoreLogEntries -Days 1)
        ($r | Where-Object { $_.Message -like '*old.user*' }) | Should -BeNullOrEmpty
        $r[0].Time | Should -Match '^\d{4}'
        ($r | Where-Object { $_.Message -eq 'Tool started' }) | Should -Not -BeNullOrEmpty
    }
    It 'reaches back the requested number of days and no further' {
        $r = @(Get-ITCoreLogEntries -Days 7)
        ($r | Where-Object { $_.Message -like '*old.user*' }) | Should -Not -BeNullOrEmpty
        ($r | Where-Object { $_.Message -like '*Ancient*' }) | Should -BeNullOrEmpty
        $r[-1].Time | Should -Be '2026-03-07 16:00:00'
    }
    It 'groups levels' {
        (@(Get-ITCoreLogEntries -Days 7 -Group actions) | ForEach-Object Level | Sort-Object -Unique) -join ',' | Should -Be 'AUDIT,DRYRUN'
        (@(Get-ITCoreLogEntries -Days 7 -Group problems) | ForEach-Object Level | Sort-Object -Unique) -join ',' | Should -Be 'ERROR,WARN'
    }
    It 'filters by text, ignoring case, as plain text' {
        @(Get-ITCoreLogEntries -Days 7 -Filter 'JANE.DOE').Count | Should -Be 1
        @(Get-ITCoreLogEntries -Days 7 -Filter '*').Count | Should -Be 0
    }
    It 'caps the number of entries' {
        @(Get-ITCoreLogEntries -Days 7 -Max 2).Count | Should -Be 2
    }
    It 'returns nothing when there is no logs folder' {
        $saved = $Global:ITCoreRoot
        try { $Global:ITCoreRoot = Join-Path $env:TEMP 'itcore-no-such-folder'; @(Get-ITCoreLogEntries).Count | Should -Be 0 }
        finally { $Global:ITCoreRoot = $saved }
    }
}
