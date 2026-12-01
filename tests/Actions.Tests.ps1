#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $Global:ITCoreRoot = Join-Path $env:TEMP ("itcore-test-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $Global:ITCoreRoot | Out-Null

    . (Join-Path $script:Root 'src\Core\Logging.ps1')
    . (Join-Path $script:Root 'src\Core\Auth.ps1')
    . (Join-Path $script:Root 'src\AD\Actions.ps1')

    # Stubs so the tests run without the ActiveDirectory module (RSAT).
    foreach ($name in 'Get-ADComputer', 'Get-ADUser', 'Disable-ADAccount', 'Enable-ADAccount', 'Move-ADObject',
        'Remove-ADComputer', 'Remove-ADUser', 'Unlock-ADAccount', 'Set-ADAccountPassword', 'Set-ADUser', 'Remove-ADGroupMember') {
        Set-Item -Path "function:global:$name" -Value { param([Parameter(ValueFromPipeline)]$InputObject, $Identity, $TargetPath, $Credential, $NewPassword, [switch]$Reset, $Members, $Properties, $Clear, $Confirm) }
    }
}

AfterAll {
    Remove-Item -LiteralPath $Global:ITCoreRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Disable-ITCoreComputer' {
    BeforeEach {
        $Global:ITCoreDryRun = $false
        $Global:Use_Creds_Status = $false
        $Global:Creds = $null
        $Global:Config = [pscustomobject]@{ ou = [pscustomobject]@{ disabledComputers = 'OU=Off,DC=x'; computers = 'OU=On,DC=x'; disabledEmployees = 'OU=OffU,DC=x'; employees = 'OU=U,DC=x' }
            offboarding = [pscustomobject]@{ groupRemovalPattern = '*Employees*' } }
        Mock Get-ADComputer { 'comp-object' }
        Mock Disable-ADAccount {}
        Mock Move-ADObject {}
    }

    It 'disables and moves to the configured OU without credentials' {
        Disable-ITCoreComputer -Name 'PC01'
        Should -Invoke Disable-ADAccount -Times 1 -Exactly -ParameterFilter { -not $Credential }
        Should -Invoke Move-ADObject -Times 1 -Exactly -ParameterFilter { $TargetPath -eq 'OU=Off,DC=x' -and -not $Credential }
    }

    It 'passes the stored credential when one is loaded' {
        $Global:Use_Creds_Status = $true
        $Global:Creds = New-Object System.Management.Automation.PSCredential 'admin', (ConvertTo-SecureString 'x' -AsPlainText -Force)
        Disable-ITCoreComputer -Name 'PC01'
        Should -Invoke Disable-ADAccount -Times 1 -Exactly -ParameterFilter { $Credential.UserName -eq 'admin' }
        Should -Invoke Move-ADObject -Times 1 -Exactly -ParameterFilter { $Credential.UserName -eq 'admin' }
    }

    It 'makes no changes with -WhatIf' {
        Disable-ITCoreComputer -Name 'PC01' -WhatIf
        Should -Invoke Disable-ADAccount -Times 0 -Exactly
        Should -Invoke Move-ADObject -Times 0 -Exactly
    }

    It 'makes no changes in global dry-run mode and logs it' {
        $Global:ITCoreDryRun = $true
        Disable-ITCoreComputer -Name 'PC02'
        Should -Invoke Disable-ADAccount -Times 0 -Exactly
        (Get-Content (Get-ITCoreLogPath) -Raw) | Should -Match 'DRYRUN.*Disable computer : PC02'
    }

    It 'rethrows AD errors and logs them' {
        Mock Disable-ADAccount { throw 'Access is denied' }
        { Disable-ITCoreComputer -Name 'PC03' } | Should -Throw
        (Get-Content (Get-ITCoreLogPath) -Raw) | Should -Match 'ERROR.*Disable computer : PC03 : Access is denied'
    }
}

Describe 'Disable-ITCoreEmployee' {
    BeforeEach {
        $Global:ITCoreDryRun = $false
        $Global:Use_Creds_Status = $false
        $Global:Creds = $null
        $Global:Config = [pscustomobject]@{ ou = [pscustomobject]@{ disabledEmployees = 'OU=OffU,DC=x' }
            offboarding = [pscustomobject]@{ groupRemovalPattern = '*Employees*' } }
        Mock Disable-ADAccount {}
        Mock Set-ADUser {}
        Mock Move-ADObject {}
        Mock Remove-ADGroupMember {}
        Mock Get-ADUser { [pscustomobject]@{ memberof = @('CN=MX-Employees,DC=x', 'CN=VPN,DC=x', 'CN=UK-Employees,DC=x') } }
    }

    It 'removes only the groups that match the pattern' {
        Disable-ITCoreEmployee -User 'jane.doe'
        Should -Invoke Remove-ADGroupMember -Times 2 -Exactly
        Should -Invoke Remove-ADGroupMember -Times 0 -Exactly -ParameterFilter { $Identity -eq 'CN=VPN,DC=x' }
        Should -Invoke Move-ADObject -Times 1 -Exactly -ParameterFilter { $TargetPath -eq 'OU=OffU,DC=x' }
    }

    It 'clears the company attribute' {
        Disable-ITCoreEmployee -User 'jane.doe'
        Should -Invoke Set-ADUser -Times 1 -Exactly -ParameterFilter { $Clear -eq 'company' }
    }
}

Describe 'Set-ITCorePassword' {
    It 'never writes the password to the log' {
        $Global:ITCoreDryRun = $false
        $Global:Use_Creds_Status = $false
        Mock Get-ADUser { 'u' }
        Mock Set-ADAccountPassword {}
        Set-ITCorePassword -User 'jane.doe' -NewPassword (ConvertTo-SecureString 'S3cret-Value!' -AsPlainText -Force)
        Should -Invoke Set-ADAccountPassword -Times 1 -Exactly
        (Get-Content (Get-ITCoreLogPath) -Raw) | Should -Not -Match 'S3cret-Value'
    }
}

Describe 'Initialize-ITCoreAdminCredential' {
    It 'sets Use_Creds_Status false when the credential files are missing' {
        $Global:File_User = Join-Path $Global:ITCoreRoot 'none.username'
        $Global:File = Join-Path $Global:ITCoreRoot 'none.password'
        $Global:Use_Creds_Status = $true
        Initialize-ITCoreAdminCredential
        $Global:Use_Creds_Status | Should -BeFalse
        $Global:Creds | Should -BeNullOrEmpty
    }

    It 'loads the credential from DPAPI-protected files' {
        $Global:File_User = Join-Path $Global:ITCoreRoot 'a.username'
        $Global:File = Join-Path $Global:ITCoreRoot 'a.password'
        'admin.test' | Set-Content $Global:File_User
        ConvertTo-SecureString 'pw' -AsPlainText -Force | ConvertFrom-SecureString | Set-Content $Global:File
        Initialize-ITCoreAdminCredential
        $Global:Use_Creds_Status | Should -BeTrue
        $Global:Creds.UserName | Should -Be 'admin.test'
    }
}

Describe 'Remove-ITCoreOldLogs' {
    It 'deletes logs older than the retention period and keeps recent ones' {
        $dir = Join-Path $Global:ITCoreRoot 'logs'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $old = New-Item (Join-Path $dir 'itcore-20200101.log') -ItemType File -Force
        $old.LastWriteTime = (Get-Date).AddDays(-90)
        $new = New-Item (Join-Path $dir 'itcore-recent.log') -ItemType File -Force
        Remove-ITCoreOldLogs -KeepDays 30
        Test-Path $old.FullName | Should -BeFalse
        Test-Path $new.FullName | Should -BeTrue
    }
}

