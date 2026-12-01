#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'logs') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'config') -Force | Out-Null
    foreach ($f in 'Core\Logging.ps1', 'Core\Config.ps1', 'Integrations\Custom.ps1', 'AD\Naming.ps1', 'Reports\Reports.ps1', 'Reports\Scheduled.ps1') { . (Join-Path $script:Root "src\$f") }
    foreach ($name in 'Get-ADUser', 'Search-ADAccount') { Set-Item -Path "function:global:$name" -Value { param($Filter, $SearchBase, $Properties, [switch]$LockedOut, [switch]$UsersOnly) } }
    $Global:Config = [pscustomobject]@{ ou = [pscustomobject]@{ employees = 'OU=E,DC=x' }; access = [pscustomobject]@{ protectedGroups = @() } }
    $script:Out = Join-Path $Global:ITCoreRoot 'out'
}
AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Scheduled report file' {
    BeforeEach { Remove-Item $script:Out -Recurse -Force -ErrorAction SilentlyContinue }
    It 'saves the rows as CSV with the report id and the time in the name, asking for every row' {
        Mock Invoke-ITCoreReport { @([pscustomobject]@{ Account = 'a'; Name = 'A' }, [pscustomobject]@{ Account = 'b'; Name = 'B' }) }
        $r = Invoke-ITCoreScheduledReport -Id 'locked-accounts' -OutDir $script:Out
        $r.Rows | Should -Be 2
        $r.Mailed | Should -BeFalse
        (Split-Path $r.Path -Leaf) | Should -Match '^itcore-locked-accounts-\d{8}-\d{4}\.csv$'
        @(Import-Csv $r.Path).Count | Should -Be 2
        Should -Invoke Invoke-ITCoreReport -Times 1 -ParameterFilter { $MaxRows -eq 0 }
    }
    It 'uses the default number of days of the report and refuses one that is too big' {
        Mock Invoke-ITCoreReport { @() }
        Invoke-ITCoreScheduledReport -Id 'inactive-users' -OutDir $script:Out | Out-Null
        Should -Invoke Invoke-ITCoreReport -ParameterFilter { $Days -eq 90 }
        { Invoke-ITCoreScheduledReport -Id 'expiring-passwords' -Days 999 -OutDir $script:Out } | Should -Throw '*between 1 and 365*'
    }
    It 'refuses an unknown report' {
        { Invoke-ITCoreScheduledReport -Id 'nope' -OutDir $script:Out } | Should -Throw '*Unknown report*'
    }
    It 'deletes old files of the same report only' {
        Mock Invoke-ITCoreReport { @() }
        New-Item -ItemType Directory -Path $script:Out -Force | Out-Null
        foreach ($n in 'itcore-locked-accounts-20200101-0700.csv', 'itcore-new-accounts-20200101-0700.csv', 'notes.txt') {
            $f = Join-Path $script:Out $n; Set-Content $f 'x'; (Get-Item $f).LastWriteTime = (Get-Date).AddDays(-100)
        }
        Invoke-ITCoreScheduledReport -Id 'locked-accounts' -OutDir $script:Out -KeepDays 30 | Out-Null
        Test-Path (Join-Path $script:Out 'itcore-locked-accounts-20200101-0700.csv') | Should -BeFalse
        Test-Path (Join-Path $script:Out 'itcore-new-accounts-20200101-0700.csv') | Should -BeTrue
        Test-Path (Join-Path $script:Out 'notes.txt') | Should -BeTrue
    }
    It 'neutralises spreadsheet formulas, as the export in the window does' {
        Mock Invoke-ITCoreReport { @([pscustomobject]@{ Name = '=cmd()' }) }
        $r = Invoke-ITCoreScheduledReport -Id 'locked-accounts' -OutDir $script:Out
        (Import-Csv $r.Path).Name | Should -Be "'=cmd()"
    }
}
Describe 'Scheduled report by e-mail' {
    BeforeEach { Remove-Item $script:Out -Recurse -Force -ErrorAction SilentlyContinue; Mock Send-MailMessage { } }
    It 'mails the file as an attachment' {
        Mock Invoke-ITCoreReport { @([pscustomobject]@{ Name = 'x' }) }
        $r = Invoke-ITCoreScheduledReport -Id 'locked-accounts' -OutDir $script:Out -SmtpServer 'smtp.x' -From 'itcore@x' -To 'a@x', 'b@x'
        $r.Mailed | Should -BeTrue
        Should -Invoke Send-MailMessage -Times 1 -ParameterFilter { $SmtpServer -eq 'smtp.x' -and $From -eq 'itcore@x' -and $To.Count -eq 2 -and $Attachments -eq $r.Path }
    }
    It 'sends nothing for an empty report when asked to skip empty ones, but still saves the file' {
        Mock Invoke-ITCoreReport { @() }
        $r = Invoke-ITCoreScheduledReport -Id 'locked-accounts' -OutDir $script:Out -SmtpServer 's' -From 'f@x' -To 't@x' -SkipEmpty
        $r.Mailed | Should -BeFalse
        Should -Invoke Send-MailMessage -Times 0
        Test-Path $r.Path | Should -BeTrue
    }
    It 'needs a sender and a recipient together with the server' {
        Mock Invoke-ITCoreReport { @() }
        { Invoke-ITCoreScheduledReport -Id 'locked-accounts' -OutDir $script:Out -SmtpServer 'smtp.x' } | Should -Throw '*-From and -To*'
    }
}
Describe 'Scheduled task' {
    It 'builds the command line with quoted paths' {
        $c = Get-ITCoreReportTaskCommand -Root 'C:\Program Files\ITCore' -Id 'inactive-users' -Days 60 -OutDir 'D:\My Reports'
        $c.Execute | Should -Match 'powershell\.exe$'
        $c.Arguments | Should -Match '-File "C:\\Program Files\\ITCore\\tools\\Run-Report\.ps1"'
        $c.Arguments | Should -Match '-Report inactive-users -Days 60 -OutDir "D:\\My Reports"'
    }
    It 'adds the mail options only when there is a server' {
        (Get-ITCoreReportTaskCommand -Root 'C:\ITCore' -Id 'x' -OutDir 'D:\o').Arguments | Should -Not -Match 'Smtp'
        $a = (Get-ITCoreReportTaskCommand -Root 'C:\ITCore' -Id 'x' -OutDir 'D:\o' -SmtpServer 'smtp.x' -From 'f@x' -To 'a@x', 'b@x' -UseSsl -SkipEmpty).Arguments
        $a | Should -Match '-SmtpServer "smtp.x"'
        $a | Should -Match '-To "a@x","b@x"'
        $a | Should -Match '-UseSsl -SkipEmpty'
    }
    It 'refuses values that could break out of the quotes' {
        { Get-ITCoreReportTaskCommand -Root 'C:\ITCore' -Id 'x' -OutDir 'D:\o" -Evil' } | Should -Throw '*not allowed*'
        { Get-ITCoreReportTaskCommand -Root 'C:\ITCore' -Id 'x' -OutDir 'D:\o$(calc)' } | Should -Throw '*not allowed*'
    }
    It 'registers a task named after the report' -Skip:(-not (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue)) {
        Mock Register-ScheduledTask -RemoveParameterType 'Action', 'Trigger' { }
        $name = Register-ITCoreReportTask -Root 'C:\ITCore' -Id 'locked-accounts' -OutDir 'D:\o' -At '07:30' -Frequency Weekly -DayOfWeek Friday
        $name | Should -Be 'ITCore report locked-accounts'
        Should -Invoke Register-ScheduledTask -Times 1 -ParameterFilter { $TaskName -eq 'ITCore report locked-accounts' -and $Action.Arguments -match 'locked-accounts' -and $null -ne $Trigger.DaysOfWeek }
    }
}
Describe 'Row cap' {
    BeforeAll {
        Mock Search-ADAccount { 1..300 | ForEach-Object { [pscustomobject]@{ SamAccountName = "u$_"; Name = "U$_"; LastLogonDate = $null } } }
    }
    It 'cuts a report at reports.maxRows, never below 100' {
        $Global:Config | Add-Member -NotePropertyName reports -NotePropertyValue ([pscustomobject]@{ maxRows = 150 }) -Force
        Get-ITCoreReportMaxRows | Should -Be 150
        @(Invoke-ITCoreReport -Id 'locked-accounts').Count | Should -Be 150
        $Global:Config.reports.maxRows = 10
        Get-ITCoreReportMaxRows | Should -Be 100
        $Global:Config.reports.maxRows = 999999
        Get-ITCoreReportMaxRows | Should -Be 100000
    }
    It 'defaults to 5000 and lets the caller ask for no limit or another limit' {
        $Global:Config.PSObject.Properties.Remove('reports')
        Get-ITCoreReportMaxRows | Should -Be 5000
        @(Invoke-ITCoreReport -Id 'locked-accounts' -MaxRows 0).Count | Should -Be 300
        @(Invoke-ITCoreReport -Id 'locked-accounts' -MaxRows 7).Count | Should -Be 7
    }
    It 'is checked in the configuration file' {
        $path = Join-Path $Global:ITCoreRoot 'config\itcore.config.json'
        $env:ITCORE_CONFIG = $path
        try {
            $cfg = Get-Content (Join-Path $script:Root 'tests\smoke\smoke.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $cfg | Add-Member -NotePropertyName reports -NotePropertyValue ([pscustomobject]@{ maxRows = 20 }) -Force
            $cfg | ConvertTo-Json -Depth 20 | Set-Content $path -Encoding UTF8
            { Import-ITCoreConfig } | Should -Throw '*reports.maxRows*'
            $cfg.reports.maxRows = 2000
            $cfg | ConvertTo-Json -Depth 20 | Set-Content $path -Encoding UTF8
            { Import-ITCoreConfig } | Should -Not -Throw
        }
        finally { Remove-Item Env:\ITCORE_CONFIG -ErrorAction SilentlyContinue }
    }
}
