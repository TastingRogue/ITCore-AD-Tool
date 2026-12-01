#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'infos') -Force | Out-Null
    foreach ($f in 'Core\Logging.ps1', 'Reports\Reports.ps1') { . (Join-Path $script:Root "src\$f") }
    foreach ($name in 'Get-ADUser', 'Get-ADComputer', 'Get-ADGroupMember', 'Search-ADAccount') {
        Set-Item -Path "function:global:$name" -Value { param($Identity, $Filter, $SearchBase, $Properties, [switch]$Recursive, [switch]$LockedOut, [switch]$UsersOnly) }
    }
    $Global:Config = [pscustomobject]@{
        ou = [pscustomobject]@{ employees = 'OU=E,DC=x'; disabledEmployees = 'OU=D,DC=x'; computers = 'OU=C,DC=x'; disabledComputers = 'OU=DC,DC=x' }
        access = [pscustomobject]@{ protectedGroups = @('Domain Admins', 'Ghost Group') }
    }
}
AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }

Describe 'Report catalog' {
    It 'lists the reports in a stable order, each with a function that exists' {
        $cat = @(Get-ITCoreReportCatalog)
        $cat.Count | Should -BeGreaterOrEqual 8
        $cat[0].Id | Should -Be 'inactive-users'
        $cat[1].Id | Should -Be 'expiring-passwords'
        $cat[2].Id | Should -Be 'locked-accounts'
        foreach ($d in $cat) {
            Get-Command $d.Function -ErrorAction Stop | Should -Not -BeNullOrEmpty
            $d.Description | Should -Not -BeNullOrEmpty
            $d.Kind | Should -BeIn 'User', 'Computer'
            if ($d.ParamLabel) { $d.Default | Should -BeGreaterThan 0; $d.Max | Should -BeGreaterOrEqual $d.Default }
        }
        ($cat.Id | Select-Object -Unique).Count | Should -Be $cat.Count
    }
    It 'has an entry in the Reports tab for every report, with the same id' {
        $xaml = [IO.File]::ReadAllText((Join-Path $script:Root 'resources\MainWindow.xaml'), [Text.Encoding]::UTF8)
        foreach ($d in Get-ITCoreReportCatalog) { $xaml | Should -Match ('Uid="' + [regex]::Escape($d.Id) + '"') }
    }
    It 'refuses an unknown report' {
        { Invoke-ITCoreReport -Id 'nope' } | Should -Throw '*Unknown report*'
    }
}
Describe 'New reports' {
    It 'finds inactive computers, with never-logged-on ones by creation date' {
        Mock Get-ADComputer {
            @(
                [pscustomobject]@{ Name = 'OLD-PC'; OperatingSystem = 'Windows 10'; LastLogonDate = (Get-Date).AddDays(-300); whenCreated = (Get-Date).AddDays(-900) },
                [pscustomobject]@{ Name = 'NEW-PC'; OperatingSystem = 'Windows 11'; LastLogonDate = (Get-Date).AddDays(-2); whenCreated = (Get-Date).AddDays(-900) },
                [pscustomobject]@{ Name = 'GHOST'; OperatingSystem = $null; LastLogonDate = $null; whenCreated = (Get-Date).AddDays(-500) }
            )
        }
        $r = @(Invoke-ITCoreReport -Id 'inactive-computers' -Days 90)
        ($r.Account -join ',') | Should -Be 'GHOST,OLD-PC'
        $r[0].LastLogon | Should -Be 'never'
    }
    It 'lists users whose password never expires' {
        Mock Get-ADUser {
            @(
                [pscustomobject]@{ SamAccountName = 'svc'; Name = 'Service'; Department = 'IT'; Mail = ''; PasswordLastSet = (Get-Date).AddDays(-100) },
                [pscustomobject]@{ SamAccountName = 'anna'; Name = 'Anna'; Department = 'HR'; Mail = 'a@x'; PasswordLastSet = $null }
            )
        }
        $r = @(Invoke-ITCoreReport -Id 'password-never-expires')
        ($r.Account -join ',') | Should -Be 'anna,svc'
        $r[0].PasswordLastSet | Should -Be 'never'
    }
    It 'lists new accounts newest first and drops older ones' {
        Mock Get-ADUser {
            @(
                [pscustomobject]@{ SamAccountName = 'b'; Name = 'B'; Department = ''; Mail = ''; whenCreated = (Get-Date).AddDays(-20) },
                [pscustomobject]@{ SamAccountName = 'a'; Name = 'A'; Department = ''; Mail = ''; whenCreated = (Get-Date).AddDays(-2) },
                [pscustomobject]@{ SamAccountName = 'old'; Name = 'O'; Department = ''; Mail = ''; whenCreated = (Get-Date).AddDays(-90) }
            )
        }
        $r = @(Invoke-ITCoreReport -Id 'new-accounts' -Days 30)
        ($r.Account -join ',') | Should -Be 'a,b'
    }
    It 'lists disabled users still in the employees OU' {
        Mock Get-ADUser { @([pscustomobject]@{ SamAccountName = 'gone'; Name = 'Gone'; Department = ''; Mail = ''; whenChanged = (Get-Date) }) }
        $r = @(Invoke-ITCoreReport -Id 'disabled-not-moved')
        $r.Account | Should -Be 'gone'
        $r[0].Changed | Should -Match '^\d{4}-\d{2}-\d{2}$'
    }
    It 'lists members of protected groups and flags a group that does not exist' {
        Mock Get-ADGroupMember {
            if ($Identity -eq 'Domain Admins') { @([pscustomobject]@{ SamAccountName = 'root'; Name = 'Root'; objectClass = 'user' }) }
            else { throw 'not found' }
        }
        $r = @(Invoke-ITCoreReport -Id 'privileged-members')
        $r.Count | Should -Be 2
        $r[0].Account | Should -Be 'root'
        $r[0].Group | Should -Be 'Domain Admins'
        $r[1].Name | Should -Be '(group not found)'
    }
    It 'does not pass -Days to reports that take none' {
        Mock Search-ADAccount { @() }
        { Invoke-ITCoreReport -Id 'locked-accounts' -Days 5 } | Should -Not -Throw
    }
}
Describe 'Report filter' {
    BeforeAll {
        $script:Rows = @(
            [pscustomobject]@{ Account = 'anna'; Name = 'Anna Lopez'; Mail = 'anna@x.org' },
            [pscustomobject]@{ Account = 'bob'; Name = 'Bob Ray'; Mail = 'bob@x.org' }
        )
    }
    It 'returns every row when the filter is empty' {
        @(Select-ITCoreReportRows -Data $script:Rows -Filter '  ').Count | Should -Be 2
    }
    It 'matches any column, ignoring case' {
        (@(Select-ITCoreReportRows -Data $script:Rows -Filter 'LOPEZ')).Account | Should -Be 'anna'
        (@(Select-ITCoreReportRows -Data $script:Rows -Filter 'bob@')).Account | Should -Be 'bob'
    }
    It 'treats wildcard characters as plain text' {
        @(Select-ITCoreReportRows -Data $script:Rows -Filter '*').Count | Should -Be 0
    }
    It 'accepts no data' {
        @(Select-ITCoreReportRows -Data @() -Filter 'x').Count | Should -Be 0
    }
}
