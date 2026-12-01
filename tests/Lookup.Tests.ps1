#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    . (Join-Path $script:Root 'src\AD\Lookup.ps1')
    foreach ($name in 'Get-ADUser', 'Get-ADComputer', 'Get-ADPrincipalGroupMembership') {
        Set-Item -Path "function:global:$name" -Value { param($Identity, $Filter, $Properties) }
    }
}
Describe 'Find-ITCoreUser' {
    It 'does not query AD when nothing was typed' {
        Mock Get-ADUser { throw 'must not be called' }
        (Find-ITCoreUser -Text '   ').Status | Should -Be 'Empty'
        (Find-ITCoreUser -Text $null).Status | Should -Be 'Empty'
    }
    It 'reports not found, found and multiple by how many users come back' {
        Mock Get-ADUser { @() }
        (Find-ITCoreUser -Text 'zed').Status | Should -Be 'NotFound'
        Mock Get-ADUser { [pscustomobject]@{ SamAccountName = 'jane'; Name = 'Jane' } }
        $one = Find-ITCoreUser -Text 'jane'
        $one.Status | Should -Be 'Found'
        @($one.Users).Count | Should -Be 1
        Mock Get-ADUser { @([pscustomobject]@{ SamAccountName = 'a' }, [pscustomobject]@{ SamAccountName = 'b' }) }
        $many = Find-ITCoreUser -Text 'a'
        $many.Status | Should -Be 'Multiple'
        @($many.Users).Count | Should -Be 2
    }
    It 'searches for the text between wildcards, trimmed' {
        Mock Get-ADUser { @() }
        Find-ITCoreUser -Text '  jane ' | Out-Null
        Should -Invoke Get-ADUser -Times 1 -ParameterFilter { $Properties -eq '*' }
        (Find-ITCoreUser -Text '  jane ').Pattern | Should -Be 'jane'
    }
    It 'returns an Error result instead of throwing when AD fails' {
        Mock Get-ADUser { throw 'Server down' }
        $r = Find-ITCoreUser -Text 'jane'
        $r.Status | Should -Be 'Error'
        $r.Message | Should -Be 'Server down'
    }
}
Describe 'Find-ITCoreComputer' {
    It 'follows the same rules' {
        (Find-ITCoreComputer -Text '').Status | Should -Be 'Empty'
        Mock Get-ADComputer { @() }
        (Find-ITCoreComputer -Text 'pc').Status | Should -Be 'NotFound'
        Mock Get-ADComputer { [pscustomobject]@{ Name = 'PC1' } }
        (Find-ITCoreComputer -Text 'pc').Status | Should -Be 'Found'
        Mock Get-ADComputer { @([pscustomobject]@{ Name = 'PC1' }, [pscustomobject]@{ Name = 'PC2' }) }
        (Find-ITCoreComputer -Text 'pc').Status | Should -Be 'Multiple'
        Mock Get-ADComputer { throw 'boom' }
        (Find-ITCoreComputer -Text 'pc').Status | Should -Be 'Error'
    }
}
Describe 'Get-ITCoreAccountState' {
    It 'is healthy when enabled, unlocked and the password is valid' {
        $s = Get-ITCoreAccountState -Account ([pscustomobject]@{ Enabled = $true; LockedOut = $false; PasswordExpired = $false })
        $s.Healthy | Should -BeTrue
        $s.Problems.Count | Should -Be 0
    }
    It 'lists every problem, locked first' {
        $s = Get-ITCoreAccountState -Account ([pscustomobject]@{ Enabled = $false; LockedOut = $true; PasswordExpired = $true })
        $s.Healthy | Should -BeFalse
        ($s.Problems -join ',') | Should -Be 'Locked,Disabled,PasswordExpired'
    }
    It 'does not call an account disabled just because the value is missing' {
        $s = Get-ITCoreAccountState -Account ([pscustomobject]@{ Name = 'x' })
        $s.Disabled | Should -BeFalse
        $s.Healthy | Should -BeTrue
    }
}
Describe 'Password expiry' {
    It 'converts a real value and returns nothing for never-expires or empty values' {
        $d = (Get-Date).AddDays(10)
        (ConvertFrom-ITCorePasswordExpiryValue $d.ToFileTime()).Date | Should -Be $d.Date
        ConvertFrom-ITCorePasswordExpiryValue ([int64]::MaxValue) | Should -BeNullOrEmpty
        ConvertFrom-ITCorePasswordExpiryValue 0 | Should -BeNullOrEmpty
        ConvertFrom-ITCorePasswordExpiryValue $null | Should -BeNullOrEmpty
        ConvertFrom-ITCorePasswordExpiryValue 'abc' | Should -BeNullOrEmpty
    }
    It 'Get-ITCorePasswordExpiry never throws, also for accounts that never expire' {
        Mock Get-ADUser { [pscustomobject]@{ 'msDS-UserPasswordExpiryTimeComputed' = [int64]::MaxValue } }
        { Get-ITCorePasswordExpiry -Account 'svc' } | Should -Not -Throw
        Get-ITCorePasswordExpiry -Account 'svc' | Should -BeNullOrEmpty
        Mock Get-ADUser { throw 'not found' }
        Get-ITCorePasswordExpiry -Account 'ghost' | Should -BeNullOrEmpty
    }
}
Describe 'Groups and ping' {
    It 'returns the group names sorted, or nothing when AD fails' {
        Mock Get-ADPrincipalGroupMembership { @([pscustomobject]@{ Name = 'B' }, [pscustomobject]@{ Name = 'A' }) }
        ((Get-ITCoreGroupNames -Identity 'x') -join ',') | Should -Be 'A,B'
        Mock Get-ADPrincipalGroupMembership { throw 'denied' }
        @(Get-ITCoreGroupNames -Identity 'x').Count | Should -Be 0
    }
    It 'answers the local machine and refuses a name that does not exist' {
        Test-ITCoreComputerOnline -Name '127.0.0.1' | Should -BeTrue
        Test-ITCoreComputerOnline -Name 'no-such-host.invalid' -TimeoutMs 500 | Should -BeFalse
    }
}
