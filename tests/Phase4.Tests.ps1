#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path (Join-Path $Global:ITCoreRoot 'infos') -Force | Out-Null

    foreach ($f in 'Core\Logging.ps1', 'Core\Auth.ps1', 'Core\Config.ps1', 'Core\Version.ps1', 'AD\Actions.ps1', 'AD\Bulk.ps1', 'Reports\Reports.ps1', 'Integrations\Slack.ps1') {
        . (Join-Path $script:Root "src\$f")
    }

    foreach ($name in 'Get-ADUser', 'Search-ADAccount', 'Get-ADPrincipalGroupMembership', 'Get-ADGroupMember', 'Get-ADComputer',
        'Disable-ADAccount', 'Enable-ADAccount', 'Move-ADObject', 'Unlock-ADAccount', 'Set-ADUser', 'Remove-ADGroupMember') {
        Set-Item -Path "function:global:$name" -Value { param($Identity, $Filter, $SearchBase, $Properties, $LockedOut, $UsersOnly, $Credential, $TargetPath, $Clear, $Members, $Confirm) }
    }

    function script:New-Config {
        [pscustomobject]@{
            ou = [pscustomobject]@{ employees = 'OU=E,DC=x'; disabledEmployees = 'OU=D,DC=x'; computers = 'OU=C,DC=x'; disabledComputers = 'OU=DC,DC=x' }
            access = [pscustomobject]@{ protectedGroups = @('Domain Admins') }
            offboarding = [pscustomobject]@{ groupRemovalPattern = '*Employees*' }
            integrations = [pscustomobject]@{ slack = [pscustomobject]@{ enabled = $true; mode = 'scim'; secret = 'slack-token' } }
            updates = [pscustomobject]@{ versionUrl = '' }
        }
    }
}

AfterAll { Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue }


Describe 'Roles' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false; $Global:Config = New-Config
    }
    It 'admin wins over read-only' {
        Get-ITCoreRole -UserSid 'S-1' -AdminSids @('S-1') -ReadOnlySids @('S-1') | Should -Be 'admin'
    }
    It 'returns readonly and none correctly' {
        Get-ITCoreRole -UserSid 'S-2' -AdminSids @('S-1') -ReadOnlySids @('S-2') | Should -Be 'readonly'
        Get-ITCoreRole -UserSid 'S-3' -AdminSids @('S-1') -ReadOnlySids @('S-2') | Should -Be 'none'
    }
    It 'treats a missing role file as read-only' {
        Read-ITCoreRole -UserName 'nobody' | Should -Be 'readonly'
    }
    It 'round-trips the saved role' {
        Save-ITCoreRole -UserName 'ana' -Role admin
        Read-ITCoreRole -UserName 'ana' | Should -Be 'admin'
    }
    It 'rejects role file names that could escape the folder' {
        { Get-ITCoreRoleFilePath -UserName '..\x' } | Should -Throw
    }
    It 'blocks every audited action for a read-only role, even in dry-run' {
        $Global:ITCoreRole = 'readonly'
        Mock Disable-ADAccount {}
        { Unlock-ITCoreAccount -Identity 'jane' } | Should -Throw '*read-only*'
        $Global:ITCoreDryRun = $true
        { Unlock-ITCoreAccount -Identity 'jane' } | Should -Throw '*read-only*'
        Should -Invoke Disable-ADAccount -Times 0 -Exactly
    }
}

Describe 'Reports' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false; $Global:Config = New-Config
    }
    It 'lists inactive users using last logon, or creation date when they never logged on' {
        Mock Get-ADUser {
            @(
                [pscustomobject]@{ SamAccountName = 'old'; Name = 'Old'; Department = 'IT'; Mail = 'o@x'; LastLogonDate = (Get-Date).AddDays(-200); whenCreated = (Get-Date).AddDays(-900) },
                [pscustomobject]@{ SamAccountName = 'recent'; Name = 'Recent'; Department = 'IT'; Mail = 'r@x'; LastLogonDate = (Get-Date).AddDays(-10); whenCreated = (Get-Date).AddDays(-900) },
                [pscustomobject]@{ SamAccountName = 'never_old'; Name = 'NO'; Department = 'IT'; Mail = 'n@x'; LastLogonDate = $null; whenCreated = (Get-Date).AddDays(-400) },
                [pscustomobject]@{ SamAccountName = 'never_new'; Name = 'NN'; Department = 'IT'; Mail = 'm@x'; LastLogonDate = $null; whenCreated = (Get-Date).AddDays(-5) }
            )
        }
        $r = @(Get-ITCoreInactiveUsers -Days 90)
        ($r.Account -join ',') | Should -Be 'never_old,old'
        $r[0].LastLogon | Should -Be 'never'
        $r[1].DaysInactive | Should -BeGreaterOrEqual 199
    }

    It 'lists expiring and expired passwords, ignores never-expiring ones' {
        Mock Get-ADUser {
            @(
                [pscustomobject]@{ SamAccountName = 'soon'; Name = 'S'; Department = ''; Mail = ''; 'msDS-UserPasswordExpiryTimeComputed' = (Get-Date).AddDays(3).ToFileTime() },
                [pscustomobject]@{ SamAccountName = 'later'; Name = 'L'; Department = ''; Mail = ''; 'msDS-UserPasswordExpiryTimeComputed' = (Get-Date).AddDays(40).ToFileTime() },
                [pscustomobject]@{ SamAccountName = 'expired'; Name = 'E'; Department = ''; Mail = ''; 'msDS-UserPasswordExpiryTimeComputed' = (Get-Date).AddDays(-2).ToFileTime() },
                [pscustomobject]@{ SamAccountName = 'never'; Name = 'N'; Department = ''; Mail = ''; 'msDS-UserPasswordExpiryTimeComputed' = [int64]::MaxValue }
            )
        }
        $r = @(Get-ITCoreExpiringPasswords -Days 14)
        ($r.Account -join ',') | Should -Be 'expired,soon'
        $r[0].DaysLeft | Should -BeLessThan 0
    }

    It 'neutralises spreadsheet formulas in exported CSV' {
        $path = Join-Path $Global:ITCoreRoot 'r.csv'
        Export-ITCoreReport -Data @([pscustomobject]@{ Name = '=HYPERLINK("http://evil")'; Mail = '+cmd'; Ok = 'fine' }) -Path $path
        $csv = Import-Csv $path
        $csv.Name | Should -Be '''=HYPERLINK("http://evil")'
        $csv.Mail | Should -Be "'+cmd"
        $csv.Ok | Should -Be 'fine'
    }

    It 'writes an empty file for an empty report' {
        $path = Join-Path $Global:ITCoreRoot 'empty.csv'
        Export-ITCoreReport -Data @() -Path $path
        (Get-Item $path).Length | Should -Be 0
    }
}

Describe 'Bulk CSV' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false; $Global:Config = New-Config
    }
    BeforeAll {
        function script:New-Csv([string]$name, [string[]]$lines) {
            $p = Join-Path $Global:ITCoreRoot $name
            $lines | Set-Content $p -Encoding UTF8
            return $p
        }
    }

    It 'marks valid rows Ready' {
        $p = New-Csv 'ok.csv' @('Action,Identity', 'DisableUser,jane.doe', 'UnlockAccount,john-smith', 'DisableComputer,PC-01$')
        $plan = @(Import-ITCoreBulkCsv -Path $p)
        ($plan.Status | Select-Object -Unique) | Should -Be 'Ready'
        $plan.Count | Should -Be 3
    }

    It 'rejects unknown actions, unsafe identities and duplicates' {
        $p = New-Csv 'bad.csv' @('Action,Identity', 'FormatDisk,jane', 'DisableUser,x; Remove-ADUser *', 'DisableUser,jane', 'disableuser,JANE', 'DisableUser,jane')
        $plan = @(Import-ITCoreBulkCsv -Path $p)
        $plan[0].Status | Should -Be 'Invalid'
        $plan[1].Status | Should -Be 'Invalid'
        $plan[2].Status | Should -Be 'Ready'
        $plan[3].Status | Should -Be 'Invalid'   # 'disableuser' is not an exact action name
        $plan[4].Reason | Should -Match 'Duplicate of row 3'
    }

    It 'requires the Action and Identity columns' {
        $p = New-Csv 'cols.csv' @('Name,Account', 'a,b')
        { Import-ITCoreBulkCsv -Path $p } | Should -Throw '*columns*'
    }

    It 'enforces the row limit' {
        $lines = @('Action,Identity') + (1..($Global:ITCoreBulkMaxRows + 1) | ForEach-Object { "UnlockAccount,user$_" })
        $p = New-Csv 'big.csv' $lines
        { Import-ITCoreBulkCsv -Path $p } | Should -Throw '*limit*'
    }

    It 'applies only Ready rows and keeps going after an error' {
        Mock Initialize-ITCoreAdminCredential {}
        Mock Test-ITCoreProtectedAccount { $false }
        Mock Disable-ITCoreEmployee { if ($User -eq 'boom') { throw 'Access denied' } }
        Mock Unlock-ITCoreAccount {}
        $plan = @(
            [pscustomobject]@{ Row = 1; Action = 'DisableUser'; Identity = 'boom'; Status = 'Ready'; Reason = ''; Result = '' },
            [pscustomobject]@{ Row = 2; Action = 'UnlockAccount'; Identity = 'ok.user'; Status = 'Ready'; Reason = ''; Result = '' },
            [pscustomobject]@{ Row = 3; Action = 'UnlockAccount'; Identity = 'skip'; Status = 'Invalid'; Reason = 'x'; Result = '' }
        )
        $r = Invoke-ITCoreBulk -Plan $plan
        $r[0].Result | Should -Match '^Error: Access denied'
        $r[1].Result | Should -Be 'OK'
        $r[2].Result | Should -Be 'Skipped'
        Should -Invoke Unlock-ITCoreAccount -Times 1 -Exactly
    }

    It 'refuses to disable a member of a protected group' {
        Mock Initialize-ITCoreAdminCredential {}
        Mock Test-ITCoreProtectedAccount { $true }
        Mock Disable-ITCoreEmployee {}
        $plan = @([pscustomobject]@{ Row = 1; Action = 'DisableUser'; Identity = 'admin1'; Status = 'Ready'; Reason = ''; Result = '' })
        $r = Invoke-ITCoreBulk -Plan $plan
        $r[0].Status | Should -Be 'Blocked'
        Should -Invoke Disable-ITCoreEmployee -Times 0 -Exactly
    }

    It 'does not run for a read-only role' {
        $Global:ITCoreRole = 'readonly'
        { Invoke-ITCoreBulk -Plan @([pscustomobject]@{ Row = 1; Action = 'UnlockAccount'; Identity = 'a'; Status = 'Ready'; Reason = ''; Result = '' }) } | Should -Throw '*read-only*'
    }

    It 'reports dry-run rows as not changed' {
        $Global:ITCoreDryRun = $true
        Mock Initialize-ITCoreAdminCredential {}
        Mock Unlock-ADAccount {}
        $plan = @([pscustomobject]@{ Row = 1; Action = 'UnlockAccount'; Identity = 'a'; Status = 'Ready'; Reason = ''; Result = '' })
        $r = Invoke-ITCoreBulk -Plan $plan
        $r[0].Result | Should -Match 'DryRun'
        Should -Invoke Unlock-ADAccount -Times 0 -Exactly
    }
}

Describe 'Slack SCIM' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false; $Global:Config = New-Config
        Mock Get-ITCoreSecret { 'xoxp-test-token' }
        Mock Invoke-RestMethod {}
    }

    It 'deactivates the single matching user' {
        Mock Invoke-RestMethod -ParameterFilter { $Method -eq 'Get' } { [pscustomobject]@{ Resources = @([pscustomobject]@{ id = 'U1A23BC4D'; active = $true }) } }
        Disable-ITCoreSlackUser -Email 'jane@acme.org'
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Delete' -and $Uri -like '*/Users/U1A23BC4D' -and $Headers.Authorization -eq 'Bearer xoxp-test-token' }
    }

    It 'does not delete when no user matches' {
        Mock Invoke-RestMethod -ParameterFilter { $Method -eq 'Get' } { [pscustomobject]@{ Resources = @() } }
        { Disable-ITCoreSlackUser -Email 'ghost@acme.org' } | Should -Throw '*No Slack user*'
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Delete' }
    }

    It 'does not delete when the e-mail matches more than one user' {
        Mock Invoke-RestMethod -ParameterFilter { $Method -eq 'Get' } { [pscustomobject]@{ Resources = @([pscustomobject]@{ id = 'U1'; active = $true }, [pscustomobject]@{ id = 'U2'; active = $true }) } }
        { Disable-ITCoreSlackUser -Email 'dup@acme.org' } | Should -Throw '*More than one*'
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Delete' }
    }

    It 'skips users that are already inactive' {
        Mock Invoke-RestMethod -ParameterFilter { $Method -eq 'Get' } { [pscustomobject]@{ Resources = @([pscustomobject]@{ id = 'U1A23BC4D'; active = $false }) } }
        Disable-ITCoreSlackUser -Email 'jane@acme.org'
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Delete' }
    }

    It 'rejects e-mails that could break the filter' {
        { Disable-ITCoreSlackUser -Email 'a"b@x.org' } | Should -Throw '*Invalid e-mail*'
        { Disable-ITCoreSlackUser -Email 'a b@x.org' } | Should -Throw '*Invalid e-mail*'
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
    }

    It 'fails clearly when the token is missing' {
        Mock Get-ITCoreSecret { $null }
        { Disable-ITCoreSlackUser -Email 'jane@acme.org' } | Should -Throw '*token not found*'
    }

    It 'makes no calls in dry-run or -WhatIf' {
        $Global:ITCoreDryRun = $true
        Disable-ITCoreSlackUser -Email 'jane@acme.org'
        $Global:ITCoreDryRun = $false
        Disable-ITCoreSlackUser -Email 'jane@acme.org' -WhatIf 6>$null
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
    }

    It 'is blocked for a read-only role' {
        $Global:ITCoreRole = 'readonly'
        { Disable-ITCoreSlackUser -Email 'jane@acme.org' } | Should -Throw '*read-only*'
    }
}

Describe 'Update check' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false; $Global:Config = New-Config
    }
    It 'returns $null when not configured' {
        Get-ITCoreUpdateInfo | Should -BeNullOrEmpty
    }
    It 'detects a newer version from a local file' {
        $p = Join-Path $Global:ITCoreRoot 'v.json'
        '{"version":"9.0.0","notes":"big release"}' | Set-Content $p
        $Global:Config.updates.versionUrl = $p
        $i = Get-ITCoreUpdateInfo
        $i.Available | Should -BeTrue
        $i.Latest | Should -Be ([version]'9.0.0')
        $i.Notes | Should -Be 'big release'
    }
    It 'reports no update when the published version is not newer' {
        $p = Join-Path $Global:ITCoreRoot 'v2.json'
        '{"version":"1.0.0"}' | Set-Content $p
        $Global:Config.updates.versionUrl = $p
        (Get-ITCoreUpdateInfo).Available | Should -BeFalse
    }
    It 'returns $null on a broken file or an unsupported location' {
        $p = Join-Path $Global:ITCoreRoot 'v3.json'; 'not json' | Set-Content $p
        $Global:Config.updates.versionUrl = $p
        Get-ITCoreUpdateInfo | Should -BeNullOrEmpty
        $Global:Config.updates.versionUrl = 'ftp://x/y'
        Get-ITCoreUpdateInfo | Should -BeNullOrEmpty
    }
}

Describe 'Config validation for Phase 4' {
    BeforeEach {
        $Global:ITCoreDryRun = $false; $Global:ITCoreRole = 'admin'; $Global:Use_Creds_Status = $false; $Global:Config = New-Config
    }
    It 'accepts Slack in scim mode without robot settings' {
        $c = Get-Content (Join-Path $script:Root 'config\itcore.config.example.json') -Raw | ConvertFrom-Json
        $c.domain.baseDn = 'DC=ad,DC=acme,DC=org'
        foreach ($k in 'employees', 'disabledEmployees', 'computers', 'disabledComputers') { $c.ou.$k = "OU=$k,DC=ad,DC=acme,DC=org" }
        $c.integrations.slack.enabled = $true; $c.integrations.slack.mode = 'scim'; $c.integrations.slack.secret = 'slack-token'
        $c.integrations.slack.robotPath = ''; $c.integrations.slack.adminUser = ''
        (Test-ITCoreConfig $c).Count | Should -Be 0
    }
    It 'rejects an unknown Slack mode and a bad update location' {
        $c = Get-Content (Join-Path $script:Root 'config\itcore.config.example.json') -Raw | ConvertFrom-Json
        $c.domain.baseDn = 'DC=ad,DC=acme,DC=org'
        foreach ($k in 'employees', 'disabledEmployees', 'computers', 'disabledComputers') { $c.ou.$k = "OU=$k,DC=ad,DC=acme,DC=org" }
        $c.integrations.slack.enabled = $true; $c.integrations.slack.mode = 'magic'
        $c | Add-Member -NotePropertyName updates -NotePropertyValue ([pscustomobject]@{ versionUrl = 'ftp://x' }) -Force
        $text = (Test-ITCoreConfig $c) -join ' | '
        $text | Should -Match "slack.mode must be"
        $text | Should -Match 'updates.versionUrl'
    }
}
